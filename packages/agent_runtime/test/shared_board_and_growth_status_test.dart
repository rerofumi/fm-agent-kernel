import 'dart:async';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/runtime_test_support.dart';

void _runJjSync(String dirPath, List<String> args) {
  final res = Process.runSync(
    'jj',
    <String>['--no-pager', ...args],
    workingDirectory: dirPath,
    runInShell: false,
    environment: JjDriver.buildNonInteractiveEnvironment(),
  );
  if (res.exitCode != 0) {
    throw StateError(
      'jj ${args.join(' ')} failed in $dirPath (${res.exitCode}): ${res.stderr}',
    );
  }
}

void _initJjRepo(String dirPath, {String initialFile = 'README.md'}) {
  Directory(dirPath).createSync(recursive: true);
  _runJjSync(dirPath, const <String>['git', 'init', '--colocate', '.']);
  _runJjSync(
    dirPath,
    const <String>['config', 'set', '--repo', 'user.name', 'WP2 Test'],
  );
  _runJjSync(
    dirPath,
    const <String>['config', 'set', '--repo', 'user.email', 'wp2@example.com'],
  );
  File(p.join(dirPath, initialFile)).writeAsStringSync('# Initial\n');
  _runJjSync(dirPath, const <String>['commit', '-m', 'initial commit']);
}

void _initBotHome(String botHomePath) {
  _initJjRepo(botHomePath, initialFile: 'WORKSPACE.md');
  File(p.join(botHomePath, 'WORKSPACE.md')).writeAsStringSync('# Workspace\n');
  File(p.join(botHomePath, 'SOUL.md')).writeAsStringSync('# Soul\nRoot bot.\n');
  File(p.join(botHomePath, 'AGENTS.md')).writeAsStringSync('# Agents\nLead\n');
  File(p.join(botHomePath, 'MEMORY.md')).writeAsStringSync('# Memory\n');
  File(p.join(botHomePath, 'profile.yaml')).writeAsStringSync(
    'display_name: "Lead Bot"\nicon: "preset:lead"\n',
  );

  for (final name in <String>['architect', 'implementer', 'reviewer']) {
    final dir = Directory(p.join(botHomePath, 'profiles', name))
      ..createSync(recursive: true);
    File(p.join(dir.path, 'SOUL.md')).writeAsStringSync('# Soul\n$name\n');
    File(p.join(dir.path, 'AGENTS.md')).writeAsStringSync('# Agents\n$name\n');
    File(p.join(dir.path, 'profile.yaml')).writeAsStringSync(
      'display_name: "$name"\nicon: "preset:$name"\n',
    );
  }
  _runJjSync(
    botHomePath,
    const <String>['commit', '-m', '[genesis:default] init'],
  );
}

/// Controllable [RetrospectiveJobExecutor] for testing lock-free `inspectGrowthStatus`
/// and `GrowthEvent` extensions ([D-1410]).
class _ControllableRetroExecutor implements RetrospectiveJobExecutor {
  _ControllableRetroExecutor({
    this.startedCompleter,
    this.gateCompleter,
    required this.resultBuilder,
  });

  final Completer<String>? startedCompleter;
  final Completer<void>? gateCompleter;
  final RetrospectiveRunResult Function(BackgroundJobRecord job) resultBuilder;

  @override
  Future<RetrospectiveRunResult> runJob(
    BackgroundJobRecord job, {
    CancellationToken? cancelToken,
  }) async {
    if (startedCompleter != null && !startedCompleter!.isCompleted) {
      startedCompleter!.complete(job.jobId);
    }
    if (gateCompleter != null) {
      await gateCompleter!.future;
    }
    return resultBuilder(job);
  }
}

void main() {
  // SharedBoardCoordinator & shared_board_* tests moved to packages/agent_shared_board/test/ ([D-2301]).

  group('WP-2 [D-1405] PersonaInspectionService icon & [D-1410] BackgroundJobScheduler.inspectGrowthStatus', () {
    late Directory tempRoot;
    late String botHome;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('wp2_growth_persona_test_');
      botHome = p.join(tempRoot.path, 'bot_home');
      _initBotHome(botHome);
    });

    tearDown(() async {
      await safeDeleteDir(tempRoot);
    });

    test('PersonaInspectionService outputs icon in listPersonas and inspectPersona', () async {
      const service = PersonaInspectionService();
      final listed = service.listPersonas(agentHomeDir: botHome);
      final personas =
          (listed['personas'] as List<dynamic>).cast<Map<String, dynamic>>();
      final lead = personas.firstWhere((e) => e['personaId'] == 'default');
      final arch = personas.firstWhere((e) => e['personaId'] == 'architect');
      expect(lead['icon'], 'preset:lead');
      expect(arch['icon'], 'preset:architect');

      final inspected = await service.inspectPersona(
        agentHomeDir: botHome,
        personaId: 'architect',
      );
      expect(inspected.ok, isTrue);
      expect(inspected.value!['icon'], 'preset:architect');
    });

    test('inspectGrowthStatus is lock-free during active job, exposes buffer/timer, and emits extended GrowthEvents', () async {
      final started = Completer<String>();
      final gate = Completer<void>();
      final growthEvents = <GrowthEvent>[];
      var callCount = 0;

      final executor = _ControllableRetroExecutor(
        startedCompleter: started,
        gateCompleter: gate,
        resultBuilder: (job) {
          callCount += 1;
          if (callCount == 1) {
            return RetrospectiveRunResult(
              status: BackgroundJobStatus.noop,
              action: 'noop',
              noopReason: 'Existing skill already covers workflow.',
            );
          }
          return RetrospectiveRunResult(
            status: BackgroundJobStatus.failed,
            errorMessage: 'Simulated LLM outage.',
          );
        },
      );

      final scheduler = BackgroundJobScheduler(
        repoLockRegistry: JjRepositoryLockRegistry(),
        providerQueue: ProviderExecutionQueue(),
        executor: executor,
        retrospectiveIdleDelay: const Duration(seconds: 120),
        onGrowthEvent: growthEvents.add,
      );
      addTearDown(scheduler.dispose);

      // 1. Substantive turn populates pendingBuffer + idleTimer.
      await scheduler.onTurnCompleted(
        agentHomeDir: botHome,
        personaId: 'implementer',
        sessionId: 'sess_impl',
        turnIndex: 1,
        userInput: 'Fix auth bug',
        finalResponse: 'Fixed.',
        succeeded: true,
        suspended: false,
        toolCallsExecuted: 3,
        mutatingOrExecCount: 2,
        editedFiles: const <String>['/workspace/lib/auth.dart'],
      );

      final beforeRun = await scheduler.inspectGrowthStatus(botHome);
      final beforePersonas = (beforeRun['personas'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final implBefore =
          beforePersonas.firstWhere((p) => p['personaId'] == 'implementer');
      expect(implBefore['isReflecting'], isFalse);
      expect(
        (implBefore['pendingBuffer'] as Map<String, dynamic>)['hasBuffer'],
        isTrue,
      );
      expect(
        (implBefore['pendingBuffer'] as Map<String, dynamic>)['bufferedTurnCount'],
        1,
      );
      expect(
        (implBefore['idleTimer'] as Map<String, dynamic>)['active'],
        isTrue,
      );
      expect(
        (implBefore['idleTimer'] as Map<String, dynamic>)['remainingMs'] as int,
        greaterThan(0),
      );

      // 2. triggerReflectForPersona consumes the pending buffer and starts running.
      final jobFuture = scheduler.triggerReflectForPersona(
        agentHomeDir: botHome,
        personaId: 'implementer',
        wait: true,
      );
      final runningJobId = await started.future;

      // While executor is blocked on `gate`, inspectGrowthStatus MUST NOT block!
      final duringRun = await scheduler
          .inspectGrowthStatus(botHome)
          .timeout(const Duration(seconds: 2));
      final duringPersonas = (duringRun['personas'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final implDuring =
          duringPersonas.firstWhere((p) => p['personaId'] == 'implementer');
      expect(implDuring['isReflecting'], isTrue);
      expect(implDuring['activeRunningJobId'], runningJobId);
      expect(growthEvents.any((e) => e.kind == 'job_started'), isTrue);

      // Release gate -> completes as noop with noopReason.
      gate.complete();
      final finishedJob = await jobFuture;
      expect(finishedJob.status, BackgroundJobStatus.noop);
      expect(
        growthEvents.any(
          (e) =>
              e.kind == 'noop' &&
              e.noopReason == 'Existing skill already covers workflow.',
        ),
        isTrue,
      );

      // 3. Offline persona triggerReflectForPersona (no buffer/session) -> failed event with errorMessage.
      final failedJob = await scheduler.triggerReflectForPersona(
        agentHomeDir: botHome,
        personaId: 'reviewer',
        wait: true,
      );
      expect(failedJob.originSessionId, 'manual:reviewer');
      expect(failedJob.status, BackgroundJobStatus.failed);
      expect(
        growthEvents.any(
          (e) =>
              e.kind == 'job_failed' &&
              e.errorMessage == 'Simulated LLM outage.',
        ),
        isTrue,
      );

      final afterAll = await scheduler.inspectGrowthStatus(botHome);
      final afterPersonas = (afterAll['personas'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final implAfter =
          afterPersonas.firstWhere((p) => p['personaId'] == 'implementer');
      expect(implAfter['isReflecting'], isFalse);
      final lastTerm =
          implAfter['lastCompletedOrTerminalJob'] as Map<String, dynamic>;
      expect(lastTerm['status'], 'noop');
      expect(lastTerm['noopReason'], 'Existing skill already covers workflow.');
      expect((afterAll['recentJobs'] as List<dynamic>).length, 2);
    });
  });
}
