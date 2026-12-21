import 'dart:async';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_growth/agent_growth.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/growth_test_support.dart';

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
  group(
    'GrowthStatusInspector & GrowthCoordinator.inspectGrowthStatus ([D-1410], [D-2509])',
    () {
      late Directory tempRoot;
      late String botHome;

      setUp(() {
        tempRoot = createTempTestDir('wp2b_growth_status_test_');
        botHome = p.join(tempRoot.path, 'bot_home');
        initBotHomeAt(
          botHome,
          personas: const <String>['architect', 'implementer', 'reviewer'],
          extraFiles: <String, String>{
            'profile.yaml': 'display_name: "Lead Bot"\nicon: "preset:lead"\n',
            p.join('profiles', 'architect', 'profile.yaml'):
                'display_name: "architect"\nicon: "preset:architect"\n',
            p.join('profiles', 'implementer', 'profile.yaml'):
                'display_name: "implementer"\nicon: "preset:implementer"\n',
            p.join('profiles', 'reviewer', 'profile.yaml'):
                'display_name: "reviewer"\nicon: "preset:reviewer"\n',
          },
        );
      });

      test(
        'inspectGrowthStatus is lock-free during active job, matches persona:* running key, exposes buffer/timer, and emits extended GrowthEvents',
        () async {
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

          final engine = BackgroundJobEngine();
          final coordinator = GrowthCoordinator(
            jobPort: engine.scopeFor(GrowthJobTypes.serviceId),
            repoLockRegistry: JjRepositoryLockRegistry(),
            providerQueue: ProviderExecutionQueue(),
            executor: executor,
            retrospectiveIdleDelay: const Duration(seconds: 120),
            onGrowthEvent: growthEvents.add,
          );
          addTearDown(coordinator.dispose);

          // 1. Substantive turn populates pendingBuffer + idleTimer.
          await coordinator.onTurnCompleted(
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

          final beforeRun = await coordinator.inspectGrowthStatus(botHome);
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
            (implBefore['pendingBuffer']
                as Map<String, dynamic>)['bufferedTurnCount'],
            1,
          );
          expect(
            (implBefore['idleTimer'] as Map<String, dynamic>)['active'],
            isTrue,
          );
          expect(
            (implBefore['idleTimer'] as Map<String, dynamic>)['remainingMs']
                as int,
            greaterThan(0),
          );

          // 2. triggerReflectForPersona consumes the pending buffer and starts running.
          final jobFuture = coordinator.triggerReflectForPersona(
            agentHomeDir: botHome,
            personaId: 'implementer',
            wait: true,
          );
          final runningJobId = await started.future;

          // While executor is blocked on `gate`, inspectGrowthStatus MUST NOT block
          // and MUST match `'$normHomeKey::persona:implementer'`!
          final duringRun = await coordinator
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

          // 3. Offline persona triggerReflectForPersona -> failed event with errorMessage.
          final failedJob = await coordinator.triggerReflectForPersona(
            agentHomeDir: botHome,
            personaId: 'reviewer',
            wait: true,
          );
          expect(
            GrowthJobRecordCodec.originSessionIdOf(failedJob),
            'manual:reviewer',
          );
          expect(failedJob.status, BackgroundJobStatus.failed);
          expect(
            growthEvents.any(
              (e) =>
                  e.kind == 'job_failed' &&
                  e.errorMessage == 'Simulated LLM outage.',
            ),
            isTrue,
          );

          final afterAll = await coordinator.inspectGrowthStatus(botHome);
          final afterPersonas = (afterAll['personas'] as List<dynamic>)
              .cast<Map<String, dynamic>>();
          final implAfter =
              afterPersonas.firstWhere((p) => p['personaId'] == 'implementer');
          expect(implAfter['isReflecting'], isFalse);
          final lastTerm =
              implAfter['lastCompletedOrTerminalJob'] as Map<String, dynamic>;
          expect(lastTerm['status'], 'noop');
          expect(
            lastTerm['noopReason'],
            'Existing skill already covers workflow.',
          );
          expect((afterAll['recentJobs'] as List<dynamic>).length, 2);
        },
      );

      test(
        'isolates growth timeline, status counts, and inspectGrowthStatus strictly to serviceId: "growth" when foreign jobs coexist',
        () async {
          final store = BackgroundJobStore(agentHomeDir: botHome);
          await store.save(
            BackgroundJobRecord(
              jobId: 'foreign_conflict_1',
              serviceId: 'mock_worker',
              jobType: 'index_sync',
              scopeKey: 'repo:main',
              status: BackgroundJobStatus.conflictPending,
              agentHomeDir: botHome,
              createdAtUtc: '2026-12-21T00:00:00Z',
              updatedAtUtc: '2026-12-21T00:00:00Z',
              payload: const <String, dynamic>{'note': 'not a growth job'},
            ),
          );
          await store.save(
            GrowthJobRecordCodec.createRecord(
              jobId: 'growth_conflict_1',
              agentHomeDir: botHome,
              personaId: 'implementer',
              originSessionId: 'sess_g1',
              triggerReason: 'card_done',
              trajectory: const <String, dynamic>{},
              status: BackgroundJobStatus.conflictPending,
              nowUtc: '2026-12-21T00:01:00Z',
            ),
          );

          final engine = BackgroundJobEngine();
          final coordinator = GrowthCoordinator(
            jobPort: engine.scopeFor(GrowthJobTypes.serviceId),
            repoLockRegistry: JjRepositoryLockRegistry(),
            providerQueue: ProviderExecutionQueue(),
          );
          addTearDown(coordinator.dispose);

          final timeline = await coordinator.growthTimeline(botHome);
          expect(
            timeline.conflictPendingJobs.map((j) => j.jobId),
            equals(<String>['growth_conflict_1']),
          );
          final timelineJson = timeline.toJson();
          final wireConflict =
              (timelineJson['conflictPendingJobs'] as List<dynamic>).single
                  as Map<String, dynamic>;
          expect(wireConflict['personaId'], 'implementer');
          expect(wireConflict['kind'], 'retrospective');
          expect(wireConflict['serviceId'], 'growth');

          final counts = await coordinator.statusCountsForAgentHome(botHome);
          expect(counts['conflictPending'], 1);

          final status = await coordinator.inspectGrowthStatus(botHome);
          final recentJobs = (status['recentJobs'] as List<dynamic>)
              .cast<Map<String, dynamic>>();
          expect(
            recentJobs.map((j) => j['jobId']),
            equals(<String>['growth_conflict_1']),
          );
        },
      );
    },
  );
}
