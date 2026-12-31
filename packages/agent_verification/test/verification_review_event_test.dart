import 'dart:convert';
import 'dart:io';

import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_verification/agent_verification.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'verification_test_support.dart';

void main() {
  group('REQ-13 / D-4304: Mode B kanban.card_transitioned -> BackgroundJobPort async review', () {
    test('runs standard suite asynchronously via BackgroundJobEngine, saves report, and publishes events', () async {
      final repoDir = await createTempVerificationJjRepo();
      final botHomeDir = await Directory.systemTemp.createTemp('verify_bot_home_');
      final host = FakeVerificationServiceHost(
        activeWorkspaceCwd: repoDir.path,
        activeAgentHomeDir: botHomeDir.path,
      );
      final service = VerificationSystemService()
        ..mountWith(core: host, workspace: host, runtime: host);

      final events = <SystemEvent>[];
      final sub = host.rootBus.subscribe('verification.*', events.add);

      try {
        writeSuitesJson(repoDir, <String, dynamic>{
          'version': 1,
          'suites': <String, dynamic>{
            'standard': <String, dynamic>{
              'steps': <Map<String, dynamic>>[
                <String, dynamic>{
                  'name': 'review_check',
                  'executable': testDartExecutable,
                  'args': <String>['scripts/pass.dart'],
                },
              ],
            },
          },
        });

        // Simulate kanban publishing kanban.card_transitioned without importing agent_kanban.
        final kanbanBus = host.rootBus.scopeFor('kanban');
        kanbanBus.publish('kanban.card_transitioned', <String, dynamic>{
          'cardId': 'card-42',
          'state': 'review',
          'cwd': repoDir.path,
          'agentHomeDir': botHomeDir.path,
        });

        // Wait for tracked enqueue task and background job execution to complete.
        await host.backgroundJobs.drainTrackedTasks();
        await host.backgroundJobs.waitForIdle(timeout: const Duration(seconds: 30));

        expect(
          events.any(
            (e) =>
                e.topic == 'verification.started' &&
                e.payload['cardId'] == 'card-42' &&
                e.payload['suite'] == 'standard',
          ),
          isTrue,
        );
        final completed = events.firstWhere(
          (e) =>
              e.topic == 'verification.completed' &&
              e.payload['cardId'] == 'card-42',
        );
        expect(completed.payload['status'], equals('passed'));

        // Verify persisted report and latest.json under Bot Home services/verification/reports.
        final latestFile = File(
          p.join(botHomeDir.path, 'services', 'verification', 'reports', 'latest.json'),
        );
        expect(latestFile.existsSync(), isTrue);
        final latestJson =
            jsonDecode(latestFile.readAsStringSync()) as Map<String, dynamic>;
        expect(latestJson['latestStatus'], equals('passed'));
        expect(latestJson['suite'], equals('standard'));

        final runId = latestJson['latestRunId'] as String;
        final reportFile = File(
          p.join(botHomeDir.path, 'services', 'verification', 'reports', '$runId.json'),
        );
        expect(reportFile.existsSync(), isTrue);

        // Verify zero ws-verify-* leftovers.
        expect(await listVerifyWorkspaces(repoDir), isEmpty);
      } finally {
        sub.cancel();
        await service.dispose();
        await host.disposeHost();
        await safeDeleteTempDir(repoDir);
        await safeDeleteTempDir(botHomeDir);
      }
    });

    test('skips non-review transitions and missing suites.json with 0 executions', () async {
      final repoDir = await createTempVerificationJjRepo();
      final botHomeDir = await Directory.systemTemp.createTemp('verify_bot_home_skip_');
      final host = FakeVerificationServiceHost(
        activeWorkspaceCwd: repoDir.path,
        activeAgentHomeDir: botHomeDir.path,
      );
      final service = VerificationSystemService()
        ..mountWith(core: host, workspace: host, runtime: host);

      final events = <SystemEvent>[];
      final sub = host.rootBus.subscribe('verification.*', events.add);

      try {
        final kanbanBus = host.rootBus.scopeFor('kanban');

        // 1. Non-review state is ignored silently.
        kanbanBus.publish('kanban.card_transitioned', <String, dynamic>{
          'cardId': 'card-1',
          'state': 'in_progress',
          'cwd': repoDir.path,
        });
        expect(events, isEmpty);

        // 2. Review state without suites.json emits verification.skipped and enqueues 0 jobs.
        kanbanBus.publish('kanban.card_transitioned', <String, dynamic>{
          'cardId': 'card-2',
          'state': 'review',
          'cwd': repoDir.path,
          'agentHomeDir': botHomeDir.path,
        });
        await host.backgroundJobs.drainTrackedTasks();
        await host.backgroundJobs.waitForIdle(timeout: const Duration(seconds: 5));

        expect(events, hasLength(1));
        expect(events.single.topic, equals('verification.skipped'));
        expect(events.single.payload['reason'], equals('SUITES_NOT_CONFIGURED'));
        final jobs = await host.backgroundJobs.listJobs(botHomeDir.path);
        expect(jobs, isEmpty);
      } finally {
        sub.cancel();
        await service.dispose();
        await host.disposeHost();
        await safeDeleteTempDir(repoDir);
        await safeDeleteTempDir(botHomeDir);
      }
    });

    test('E3-6 & E3-3 static boundary: zero Ring 1 peer imports and zero stdout references in lib/', () {
      final libDir = Directory(p.join(Directory.current.path, 'lib'));
      final fallbackLibDir = Directory(
        p.join(Directory.current.path, 'packages', 'agent_verification', 'lib'),
      );
      final effectiveLibDir = libDir.existsSync() ? libDir : fallbackLibDir;
      expect(effectiveLibDir.existsSync(), isTrue);

      const forbiddenPackages = <String>[
        'package:agent_kanban/',
        'package:agent_shared_board/',
        'package:agent_observer/',
        'package:agent_growth/',
        'package:agent_conference/',
        'package:agent_mcp_hub/',
        'package:agent_decision/',
        'package:agent_tool_assist/',
        'package:agent_auto_approval/',
      ];

      final dartFiles = effectiveLibDir
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'));
      expect(dartFiles, isNotEmpty);

      for (final file in dartFiles) {
        final content = file.readAsStringSync();
        for (final forbidden in forbiddenPackages) {
          expect(
            content.contains(forbidden),
            isFalse,
            reason: '${file.path} must not import $forbidden (E3-6)',
          );
        }
        expect(
          RegExp(r'(?<!\.)\bstdout\.(write|writeln|add|flush|nonBlocking)').hasMatch(content),
          isFalse,
          reason: '${file.path} must not directly access dart:io stdout (E3-3)',
        );
      }
    });
  });
}
