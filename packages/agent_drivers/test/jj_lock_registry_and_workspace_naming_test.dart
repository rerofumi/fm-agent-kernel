import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

Future<void> _runJj(String cwd, List<String> args) async {
  final res = await Process.run(
    'jj',
    <String>['--no-pager', ...args],
    workingDirectory: cwd,
    runInShell: false,
    environment: JjDriver.buildNonInteractiveEnvironment(),
  );
  if (res.exitCode != 0) {
    fail(
      'jj ${args.join(' ')} failed (exit=${res.exitCode}): '
      'stdout=${res.stdout} stderr=${res.stderr}',
    );
  }
}

void main() {
  late Directory tempRoot;

  setUp(() {
    tempRoot = Directory.systemTemp.createTempSync('fm_wp2_jj_lock_test_');
  });

  tearDown(() {
    if (tempRoot.existsSync()) {
      tempRoot.deleteSync(recursive: true);
    }
  });

  group('JjRepositoryLockRegistry ([D-813])', () {
    test('returns identical AsyncMutex for main repo and derived workspaces, distinct for other repo', () async {
      final repoA = Directory(p.join(tempRoot.path, 'repo_a'))..createSync();
      final repoB = Directory(p.join(tempRoot.path, 'repo_b'))..createSync();
      await _runJj(repoA.path, <String>['git', 'init', '--colocate']);
      await _runJj(repoB.path, <String>['git', 'init', '--colocate']);

      final wsParent = Directory(p.join(repoA.path, '.agent_os', 'ws'))
        ..createSync(recursive: true);
      final wsNested = p.join(wsParent.path, 'derived_1');
      final wsSibling = p.join(tempRoot.path, 'derived_sibling');

      await _runJj(repoA.path, <String>[
        'workspace',
        'add',
        '--no-colocate',
        wsNested,
        '--name',
        'ws-derived-1',
      ]);
      await _runJj(repoA.path, <String>[
        'workspace',
        'add',
        '--no-colocate',
        wsSibling,
        '--name',
        'ws-derived-sibling',
      ]);

      final registry = JjRepositoryLockRegistry();
      final mMain = registry.mutexForWorkspace(repoA.path);
      final mNested = registry.mutexForWorkspace(wsNested);
      final mSibling = registry.mutexForWorkspace(wsSibling);
      final mOther = registry.mutexForWorkspace(repoB.path);

      expect(identical(mMain, mNested), isTrue);
      expect(identical(mMain, mSibling), isTrue);
      expect(identical(mMain, mOther), isFalse);
      expect(registry.registeredRepositoryCount, equals(2));
    });

    test('serializes 20 concurrent jj reads/writes across main + 2 derived workspaces with zero errors', () async {
      final repo = Directory(p.join(tempRoot.path, 'bot_repo'))..createSync();
      await _runJj(repo.path, <String>['git', 'init', '--colocate']);
      File(p.join(repo.path, 'README.md')).writeAsStringSync('init\n');
      await _runJj(repo.path, <String>['commit', '-m', 'init']);

      final wsParent = Directory(p.join(repo.path, '.agent_os', 'ws'))
        ..createSync(recursive: true);
      final ws1 = p.join(wsParent.path, 'ws_one');
      final ws2 = p.join(wsParent.path, 'ws_two');
      await _runJj(repo.path, <String>[
        'workspace',
        'add',
        '--no-colocate',
        ws1,
        '--name',
        'ws-one',
      ]);
      await _runJj(repo.path, <String>[
        'workspace',
        'add',
        '--no-colocate',
        ws2,
        '--name',
        'ws-two',
      ]);

      final registry = JjRepositoryLockRegistry();
      final driverMain = JjDriver.forWorkspace(repo.path, lockRegistry: registry);
      final driverWs1 = JjDriver.forWorkspace(ws1, lockRegistry: registry);
      final driverWs2 = JjDriver.forWorkspace(ws2, lockRegistry: registry);
      expect(registry.registeredRepositoryCount, equals(1));

      final futures = <Future<bool>>[];
      for (var i = 0; i < 20; i++) {
        final idx = i;
        if (idx % 3 == 0) {
          futures.add(() async {
            final res = await driverMain.log(limit: 5);
            return res.ok;
          }());
        } else if (idx % 3 == 1) {
          futures.add(() async {
            File(p.join(ws1, 'f_$idx.txt')).writeAsStringSync('ws1-$idx\n');
            final res = await driverWs1.syncWorkingCopySnapshot();
            return res.ok;
          }());
        } else {
          futures.add(() async {
            File(p.join(ws2, 'g_$idx.txt')).writeAsStringSync('ws2-$idx\n');
            final res = await driverWs2.syncWorkingCopySnapshot();
            return res.ok;
          }());
        }
      }

      final outcomes = await Future.wait<bool>(futures);
      expect(outcomes.every((ok) => ok), isTrue);
    });
  });

  group('JjWorkspaceOps unique naming & legacy compatibility ([D-813])', () {
    test('sessionShortId is deterministic 8-char [a-z0-9]{8} and avoids collisions', () {
      final a = JjWorkspaceOps.sessionShortId('sess_1');
      final b = JjWorkspaceOps.sessionShortId('sess_2');
      final pattern = RegExp(r'^[a-z0-9]{8}$');

      expect(pattern.hasMatch(a), isTrue);
      expect(pattern.hasMatch(b), isTrue);
      expect(a, isNot(equals(b)));
      expect(JjWorkspaceOps.sessionShortId('sess_1'), equals(a));

      // Legacy compatibility when sessionShortId is omitted
      expect(JjWorkspaceOps.workspaceNameForPid(2), equals('ws-2'));
      expect(
        JjWorkspaceOps.workspaceNameForPid(2, sessionShortId: a),
        equals('ws-$a-p2'),
      );
      expect(
        JjWorkspaceOps.retroWorkspaceName('job/01:test'),
        equals('ws-retro-job_01_test'),
      );
      expect(
        JjWorkspaceOps.cardWorkspaceName('card-42'),
        equals('ws-card-card-42'),
      );
    });

    test('two concurrent sessions allocate pid=2 workspaces without collision', () async {
      final repo = Directory(p.join(tempRoot.path, 'multi_sess_repo'))..createSync();
      await _runJj(repo.path, <String>['git', 'init', '--colocate']);
      File(p.join(repo.path, 'main.txt')).writeAsStringSync('hello\n');
      await _runJj(repo.path, <String>['commit', '-m', 'base']);

      final registry = JjRepositoryLockRegistry();
      final driverA = JjDriver.forWorkspace(repo.path, lockRegistry: registry);
      final driverB = JjDriver.forWorkspace(repo.path, lockRegistry: registry);

      final shortA = JjWorkspaceOps.sessionShortId('sess_alpha');
      final shortB = JjWorkspaceOps.sessionShortId('sess_beta');

      final results = await Future.wait([
        driverA.allocateWorkerWorkspace(
          pid: 2,
          sessionShortId: shortA,
          baseChangeId: '@-',
        ),
        driverB.allocateWorkerWorkspace(
          pid: 2,
          sessionShortId: shortB,
          baseChangeId: '@-',
        ),
      ]);

      expect(results[0].ok, isTrue, reason: '${results[0].error?.message}');
      expect(results[1].ok, isTrue, reason: '${results[1].error?.message}');
      final wsA = results[0].value!;
      final wsB = results[1].value!;

      expect(wsA.workspaceName, equals('ws-$shortA-p2'));
      expect(wsB.workspaceName, equals('ws-$shortB-p2'));
      expect(wsA.workspaceRoot, isNot(equals(wsB.workspaceRoot)));
      expect(Directory(wsA.workspaceRoot).existsSync(), isTrue);
      expect(Directory(wsB.workspaceRoot).existsSync(), isTrue);

      await driverA.cleanupWorkerWorkspace(
        workspaceName: wsA.workspaceName,
        workspaceRoot: wsA.workspaceRoot,
        workingChangeId: wsA.workingChangeId,
        baseChangeId: wsA.baseChangeId,
        abandonChange: true,
      );
      await driverB.cleanupWorkerWorkspace(
        workspaceName: wsB.workspaceName,
        workspaceRoot: wsB.workspaceRoot,
        workingChangeId: wsB.workingChangeId,
        baseChangeId: wsB.baseChangeId,
        abandonChange: true,
      );
    });
  });
}
