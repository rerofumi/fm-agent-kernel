import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/driver_test_support.dart';

Future<List<String>> _logDescriptions(JjDriver driver) async {
  final res = await driver.log(revset: 'all()', limit: 100);
  if (!res.ok) {
    fail('jj log failed: ${res.error?.message}');
  }
  final commits = res.value!['commits'] as List<dynamic>;
  return commits
      .map(
        (c) => ((c as Map<String, dynamic>)['description'] as String? ?? '')
            .trim(),
      )
      .toList();
}

void main() {
  group('JjTransactionSession & runAtomicOps op restore ([D-2006])', () {
    test('runSerializedSession exposes lock-free primitives while holding _mutex',
        () async {
      final repo = initTempJjRepo(
        prefix: 'fm_jj_tx_session_',
        initialFiles: <String, String>{'README.md': 'base\n'},
        initialCommit: true,
      );
      final driver = JjDriver.forWorkspace(repo.path);

      final opId = await driver.runSerializedSession<String>((tx) async {
        expect(tx.workspaceHostRoot, isNotEmpty);
        final opRes = await tx.cliRunner.readCurrentOpId();
        expect(opRes.ok, isTrue, reason: opRes.error?.message);
        final listRes = await tx.workspaceManager.listWorkspacesLocked();
        expect(listRes.ok, isTrue, reason: listRes.error?.message);
        return opRes.value!;
      });

      expect(opId, isNotEmpty);
    });

    test('runAtomicOps rolls back partial jj mutations via op restore on failure result',
        () async {
      final repo = initTempJjRepo(
        prefix: 'fm_jj_atomic_fail_',
        initialFiles: <String, String>{'README.md': 'base\n'},
        initialCommit: true,
      );
      final driver = JjDriver.forWorkspace(repo.path);
      final beforeCommitId = await driver.getCurrentCommitIdNonDestructive();
      final beforeDescriptions = await _logDescriptions(driver);

      String? capturedPreOpId;
      final result = await driver.runAtomicOps<String>(
        action: (tx, preOpId) async {
          capturedPreOpId = preOpId;
          final mutate = await tx.cliRunner.run(
            <String>['new', '-m', 'partial-failure-mutation'],
          );
          expect(mutate.ok, isTrue, reason: mutate.error?.message);
          return SyscallResult<String>.failure(
            const SyscallError(
              code: SyscallErrorCode.eio,
              reason: 'INJECTED_FAILURE',
              message: 'injected atomic failure',
              recoverable: true,
            ),
          );
        },
      );

      expect(capturedPreOpId, isNotNull);
      expect(capturedPreOpId, isNotEmpty);
      expect(result.ok, isFalse);
      expect(result.error?.reason, equals('INJECTED_FAILURE'));

      final afterCommitId = await driver.getCurrentCommitIdNonDestructive();
      expect(afterCommitId, equals(beforeCommitId));
      final afterDescriptions = await _logDescriptions(driver);
      expect(afterDescriptions.any((d) => d.contains('partial-failure-mutation')),
          isFalse);
      expect(afterDescriptions, equals(beforeDescriptions));
    });

    test('runAtomicOps rolls back partial jj mutations and rethrows on exception',
        () async {
      final repo = initTempJjRepo(
        prefix: 'fm_jj_atomic_throw_',
        initialFiles: <String, String>{'README.md': 'base\n'},
        initialCommit: true,
      );
      final driver = JjDriver.forWorkspace(repo.path);
      final beforeCommitId = await driver.getCurrentCommitIdNonDestructive();

      await expectLater(
        driver.runAtomicOps<String>(
          action: (tx, preOpId) async {
            final mutate = await tx.cliRunner.run(
              <String>['new', '-m', 'exception-mutation'],
            );
            expect(mutate.ok, isTrue, reason: mutate.error?.message);
            throw StateError('injected action exception');
          },
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            equals('injected action exception'),
          ),
        ),
      );

      final afterCommitId = await driver.getCurrentCommitIdNonDestructive();
      expect(afterCommitId, equals(beforeCommitId));
      final afterDescriptions = await _logDescriptions(driver);
      expect(afterDescriptions.any((d) => d.contains('exception-mutation')),
          isFalse);
    });

    test('runAtomicOps refreshes listed workspaces after rollback (best-effort)',
        () async {
      final repo = initTempJjRepo(
        prefix: 'fm_jj_atomic_refresh_',
        initialFiles: <String, String>{'README.md': 'base\n'},
        initialCommit: true,
      );
      final driver = JjDriver.forWorkspace(repo.path);
      final wsRoot = p.normalize(
        p.absolute(p.join(repo.path, '.agent_os', 'ws', 'refresh_1')),
      );

      final allocRes = await driver.allocateNamedWorkspace(
        workspaceName: 'ws-refresh-1',
        workspaceRoot: wsRoot,
      );
      expect(allocRes.ok, isTrue, reason: allocRes.error?.message);
      final ws = allocRes.value!;
      final beforeCommitId = await driver.getCurrentCommitIdNonDestructive();

      final result = await driver.runAtomicOps<String>(
        refreshWorkspacesOnRollback: <String>[ws.workspaceRoot],
        action: (tx, preOpId) async {
          final mutate = await tx.cliRunner.run(
            <String>['new', '-m', 'refresh-rollback-mutation'],
          );
          expect(mutate.ok, isTrue, reason: mutate.error?.message);
          return SyscallResult<String>.failure(
            const SyscallError(
              code: SyscallErrorCode.eio,
              reason: 'INJECTED_REFRESH_FAILURE',
              message: 'injected refresh failure',
              recoverable: true,
            ),
          );
        },
      );

      expect(result.ok, isFalse);
      expect(result.error?.reason, equals('INJECTED_REFRESH_FAILURE'));
      expect(
        await driver.getCurrentCommitIdNonDestructive(),
        equals(beforeCommitId),
      );
      final afterDescriptions = await _logDescriptions(driver);
      expect(
        afterDescriptions.any((d) => d.contains('refresh-rollback-mutation')),
        isFalse,
      );

      final updateRes = await driver.updateStaleWorkspace(
        repositoryPath: ws.workspaceRoot,
      );
      expect(updateRes.ok, isTrue, reason: updateRes.error?.message);

      final cleanup = await driver.removeNamedWorkspace(
        workspaceName: ws.workspaceName,
        workspaceRoot: ws.workspaceRoot,
        workingChangeId: ws.workingChangeId,
        abandonChange: true,
      );
      expect(cleanup.cleanedUp, isTrue);
    });

    test('nested JjDriver call inside runSerializedSession fails immediately with JJ_DRIVER_LOCK_REENTRY_FORBIDDEN',
        () async {
      final repo = initTempJjRepo(
        prefix: 'fm_jj_reentry_session_',
        initialFiles: <String, String>{'README.md': 'base\n'},
        initialCommit: true,
      );
      final driver = JjDriver.forWorkspace(repo.path);

      final stopwatch = Stopwatch()..start();
      await expectLater(
        driver.runSerializedSession<void>((tx) async {
          expect(tx.workspaceHostRoot, isNotEmpty);
          await driver.log(limit: 1);
        }).timeout(const Duration(seconds: 10)),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            startsWith('JJ_DRIVER_LOCK_REENTRY_FORBIDDEN'),
          ),
        ),
      );
      stopwatch.stop();
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 5)));
    });

    test('nested JjDriver call inside runAtomicOps triggers reentry error and rolls back',
        () async {
      final repo = initTempJjRepo(
        prefix: 'fm_jj_reentry_atomic_',
        initialFiles: <String, String>{'README.md': 'base\n'},
        initialCommit: true,
      );
      final driver = JjDriver.forWorkspace(repo.path);
      final beforeCommitId = await driver.getCurrentCommitIdNonDestructive();

      await expectLater(
        driver.runAtomicOps<String>(
          action: (tx, preOpId) async {
            final mutate = await tx.cliRunner.run(
              <String>['new', '-m', 'reentry-mutation'],
            );
            expect(mutate.ok, isTrue, reason: mutate.error?.message);
            await driver.status();
            return const SyscallResult<String>.success('unreachable');
          },
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            startsWith('JJ_DRIVER_LOCK_REENTRY_FORBIDDEN'),
          ),
        ),
      );

      expect(
        await driver.getCurrentCommitIdNonDestructive(),
        equals(beforeCommitId),
      );
      final afterDescriptions = await _logDescriptions(driver);
      expect(afterDescriptions.any((d) => d.contains('reentry-mutation')),
          isFalse);
    });
  });

  group('Named workspace validation ([D-2004])', () {
    test('rejects invalid workspace names and main-root workspace root', () async {
      final repo = initTempJjRepo(
        prefix: 'fm_jj_named_validation_',
        initialFiles: <String, String>{'README.md': 'base\n'},
        initialCommit: true,
      );
      final driver = JjDriver.forWorkspace(repo.path);

      expect(JjDriver.validWorkspaceNamePattern.hasMatch('ws_valid-1'), isTrue);
      expect(JjDriver.validWorkspaceNamePattern.hasMatch('-bad'), isFalse);

      final badName = await driver.allocateNamedWorkspace(
        workspaceName: '-invalid',
        workspaceRoot: p.join(repo.path, '.agent_os', 'ws', 'x'),
      );
      expect(badName.ok, isFalse);
      expect(badName.error?.reason, equals('INVALID_WORKSPACE_NAME'));

      final sameRoot = await driver.allocateNamedWorkspace(
        workspaceName: 'ws-same-root',
        workspaceRoot: repo.path,
      );
      expect(sameRoot.ok, isFalse);
      expect(sameRoot.error?.reason, equals('INVALID_WORKSPACE_ROOT'));

      final emptyRoot = await driver.allocateNamedWorkspace(
        workspaceName: 'ws-empty-root',
        workspaceRoot: '   ',
      );
      expect(emptyRoot.ok, isFalse);
      expect(emptyRoot.error?.reason, equals('INVALID_WORKSPACE_ROOT'));
    });
  });
}
