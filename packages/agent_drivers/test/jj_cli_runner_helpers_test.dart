import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/driver_test_support.dart';

void main() {
  group('JjCliRunner shared helpers & validator splits ([D-1910])', () {
    late Directory tempRoot;
    late String repoDir;
    late JjCliRunner cli;

    setUp(() async {
      tempRoot = createTempTestDir('fm_wp2b_jj_helpers_');
      repoDir = p.join(tempRoot.path, 'repo');
      Directory(repoDir).createSync(recursive: true);
      cli = JjCliRunner(defaultWorkingDirectory: repoDir);

      final initRes = await cli.gitInitColocated(workingDirectory: repoDir);
      expect(initRes.ok, isTrue, reason: initRes.error?.message);

      File(p.join(repoDir, 'base.txt')).writeAsStringSync('base\n');
      final commitRes = await cli.commitPaths(
        message: 'base commit',
        workingDirectory: repoDir,
      );
      expect(commitRes.ok, isTrue, reason: commitRes.error?.message);
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test(
      'resolveSingleShortChangeId handles single, missing, ambiguous, and flag revisions',
      () async {
        final single = await cli.resolveSingleShortChangeId(rev: '@-');
        expect(single.ok, isTrue, reason: single.error?.message);
        expect(
          JjCliRunner.validJjChangeIdPattern.hasMatch(single.value!),
          isTrue,
        );

        final flagErr = await cli.resolveSingleShortChangeId(rev: '--bad');
        expect(flagErr.ok, isFalse);
        expect(flagErr.error!.code, SyscallErrorCode.einval);
        expect(flagErr.error!.reason, 'INVALID_REVISION');

        final missing = await cli.resolveSingleShortChangeId(
          rev: 'change_id(zzzzzzzzzzzz) ~ root()',
        );
        expect(missing.ok, isFalse);
        expect(missing.error!.code, SyscallErrorCode.enoent);
        expect(missing.error!.reason, 'JJ_TARGET_NOT_FOUND');

        final ambiguous = await cli.resolveSingleShortChangeId(
          rev: '@ | @-',
        );
        expect(ambiguous.ok, isFalse);
        expect(ambiguous.error!.code, SyscallErrorCode.einval);
        expect(ambiguous.error!.reason, 'AMBIGUOUS_REVISION');
      },
    );

    test(
      'runAndDiscoverNewChildChangeId locates newly created child revision by set difference',
      () async {
        final baseRes = await cli.resolveSingleShortChangeId(rev: '@-');
        expect(baseRes.ok, isTrue);
        final baseId = baseRes.value!;

        final wcId = await cli.readShortChangeId(rev: '@');
        expect(wcId, isNotNull);

        final discovered = await cli.runAndDiscoverNewChildChangeId(
          parentRevset: baseId,
          excludeChangeIds: <String>{wcId!},
          commandArgs: <String>[
            'new',
            '--no-edit',
            '-m',
            'side branch child',
            baseId,
          ],
        );
        expect(discovered.ok, isTrue, reason: discovered.error?.message);
        expect(discovered.value, isNot(equals(wcId)));
        expect(
          JjCliRunner.validJjChangeIdPattern.hasMatch(discovered.value!),
          isTrue,
        );
      },
    );

    test(
      'withOpRestoreRollback restores preOpId on failure and exception, preserves on success',
      () async {
        final preOpRes = await cli.readCurrentOpId(ignoreWorkingCopy: false);
        expect(preOpRes.ok, isTrue);
        final preOpId = preOpRes.value!;

        final baseBefore = await cli.resolveSingleShortChangeId(rev: '@-');
        expect(baseBefore.ok, isTrue);

        // Failure triggers automatic op restore.
        final failRes = await cli.withOpRestoreRollback<String>(
          preOpId: preOpId,
          action: () async {
            final newRes = await cli.newRevision(
              parentRevs: <String>[baseBefore.value!],
              message: 'should be rolled back',
              noEdit: true,
            );
            expect(newRes.ok, isTrue);
            return const SyscallResult<String>.failure(
              SyscallError(
                code: SyscallErrorCode.econflict,
                reason: 'TEST_FORCE_ROLLBACK',
                message: 'forced failure',
                recoverable: true,
              ),
            );
          },
        );
        expect(failRes.ok, isFalse);
        expect(failRes.error!.reason, 'TEST_FORCE_ROLLBACK');

        final childrenAfterFail = await cli.logLines(
          revset: 'children(${baseBefore.value!})',
          template: r'change_id.short(12) ++ "\n"',
        );
        expect(childrenAfterFail.ok, isTrue);
        expect(childrenAfterFail.value!.length, 1);

        // Thrown exception also triggers automatic op restore.
        final preThrowOp = (await cli.readCurrentOpId()).value!;
        await expectLater(
          () => cli.withOpRestoreRollback<String>(
            preOpId: preThrowOp,
            action: () async {
              await cli.newRevision(
                parentRevs: <String>[baseBefore.value!],
                message: 'should be rolled back on throw',
                noEdit: true,
              );
              throw StateError('boom');
            },
          ),
          throwsStateError,
        );
        final childrenAfterThrow = await cli.logLines(
          revset: 'children(${baseBefore.value!})',
          template: r'change_id.short(12) ++ "\n"',
        );
        expect(childrenAfterThrow.ok, isTrue);
        expect(childrenAfterThrow.value!.length, 1);

        // Success does NOT roll back.
        final preOkOp = (await cli.readCurrentOpId()).value!;
        final okRes = await cli.withOpRestoreRollback<String>(
          preOpId: preOkOp,
          action: () async {
            final childRes = await cli.runAndDiscoverNewChildChangeId(
              parentRevset: baseBefore.value!,
              commandArgs: <String>[
                'new',
                '--no-edit',
                '-m',
                'kept child',
                baseBefore.value!,
              ],
            );
            return childRes;
          },
        );
        expect(okRes.ok, isTrue);
        final childrenAfterOk = await cli.logLines(
          revset: 'children(${baseBefore.value!})',
          template: r'change_id.short(12) ++ "\n"',
        );
        expect(childrenAfterOk.ok, isTrue);
        expect(childrenAfterOk.value!, contains(okRes.value!));
      },
    );

    test(
      'readConflictedFiles projects paths via projectToNamespace and static validators guard invalid inputs',
      () async {
        final ns = VfsNamespace(workspaceHostRoot: repoDir);
        final cleanRes = await cli.readConflictedFiles(
          rev: '@',
          projectToNamespace: ns,
        );
        expect(cleanRes.ok, isTrue);
        expect(cleanRes.value!.hasConflicts, isFalse);
        expect(cleanRes.value!.conflictedFiles, isEmpty);

        // Delegated Manager/Ops static validators ([D-1910]).
        expect(
          JjTxManager.validateLogArgs(revset: '-bad', limit: 10).ok,
          isFalse,
        );
        expect(
          JjTxManager.validateLogArgs(revset: '@', limit: 0).ok,
          isFalse,
        );
        expect(
          JjTxManager.validateDiffArgs(rev: '-bad', namespace: ns).ok,
          isFalse,
        );
        expect(JjTxManager.validateTxDescribeArgs('   '), isNotNull);
        expect(
          JjWorkspaceManager.validateReattachTargetRev('-flag').ok,
          isFalse,
        );
        expect(
          JjStackedMergeOps.validateInspectConflictsRev('').ok,
          isFalse,
        );
        expect(
          JjStackedMergeOps.validateRebaseRevisionArgs(
            sourceRev: '@',
            destinationRev: '-d',
          ).ok,
          isFalse,
        );
        expect(
          JjStackedMergeOps.validateIntegrateWorkerChangeIds(const <String>[]),
          isNotNull,
        );
      },
    );
  });
}
