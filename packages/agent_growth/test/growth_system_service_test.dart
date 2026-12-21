import 'dart:async';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_growth/agent_growth.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/growth_test_support.dart';

class _FakeCoreHost implements ServiceHostCore {
  _FakeCoreHost({
    required this.eventBus,
    this.activeAgentHomeDir,
    this.activeWorkspaceCwd,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;

  @override
  final DateTime Function() clock;

  @override
  bool isDisposed = false;

  @override
  String? activeWorkspaceCwd;

  @override
  String? activeAgentHomeDir;

  @override
  final SystemEventPort eventBus;

  final List<({String method, Map<String, dynamic> params})> notifications =
      <({String method, Map<String, dynamic> params})>[];

  @override
  void sendNotification(String method, Map<String, dynamic> params) {
    notifications.add((method: method, params: params));
  }
}

class _FakeWorkspaceHost implements ServiceHostWorkspace {
  _FakeWorkspaceHost({
    required this.repoLockRegistry,
    Set<String>? knownAgentHomeDirs,
  })  : jjExecutable = 'jj',
        knownAgentHomeDirs = knownAgentHomeDirs ?? <String>{};

  @override
  final JjRepositoryLockRegistry repoLockRegistry;

  @override
  final String jjExecutable;

  @override
  final Set<String> knownAgentHomeDirs;

  @override
  Future<String?> resolveOptionalAgentHomeDir(
    Map<String, dynamic> params,
  ) async =>
      params['agentHomeDir'] as String?;

  @override
  String? resolveActiveWorkspaceCwd(Map<String, dynamic> params) =>
      params['cwd'] as String?;
}

class _FakeRuntimeHost implements ServiceHostRuntime {
  _FakeRuntimeHost({
    required this.actorManager,
    required this.backgroundJobs,
    required this.providerQueue,
    required this.modelCatalogService,
    required this.personaInspectionService,
    required this.processSignalDispatcher,
  });

  @override
  final ActorSessionManager actorManager;

  @override
  final BackgroundJobPort backgroundJobs;

  @override
  final ProviderExecutionQueue providerQueue;

  @override
  final ModelCatalogService modelCatalogService;

  @override
  final PersonaInspectionService personaInspectionService;

  @override
  final ProcessSignalDispatcher processSignalDispatcher;

  @override
  ActorBootstrapFactory? get bootstrapFactory => null;

  @override
  int get chatMaxStepsPerTurn => 8;

  @override
  int get autonomousMaxStepsPerTurn => 16;

  @override
  ManagedActorSession requireActiveSession(Map<String, dynamic> params) =>
      throw UnimplementedError();

  @override
  Future<ManagedActorSession> requireOrReloadManagedSession(
    Map<String, dynamic> params,
  ) =>
      throw UnimplementedError();

  @override
  ModelPolicy resolvePolicyForScope({
    required String? agentHomeDir,
    required String cwd,
  }) =>
      throw UnimplementedError();

  @override
  KernelBootstrapConfig customizeAuxiliaryBootstrapConfig(
    KernelBootstrapConfig base,
  ) =>
      base;

  @override
  void emitTeamEvent(TeamEvent event, {String? sessionId}) {}

  @override
  void emitChatTaskNotification(ChatTimelineEntry entry) {}
}

class _MapRpcRegistrar implements ServiceRpcRegistrar {
  final Map<String, ServiceRpcRequestHandler> requests =
      <String, ServiceRpcRequestHandler>{};
  final Map<String, ServiceRpcNotificationHandler> notifications =
      <String, ServiceRpcNotificationHandler>{};

  @override
  void registerRequest(String method, ServiceRpcRequestHandler handler) {
    requests[method] = handler;
  }

  @override
  void registerNotification(
    String method,
    ServiceRpcNotificationHandler handler,
  ) {
    notifications[method] = handler;
  }
}

class _ControllableExecutor implements RetrospectiveJobExecutor {
  _ControllableExecutor({this.onRun});

  final Future<RetrospectiveRunResult> Function(
    BackgroundJobRecord job,
    CancellationToken? cancelToken,
  )? onRun;
  final List<BackgroundJobRecord> executedJobs = <BackgroundJobRecord>[];

  @override
  Future<RetrospectiveRunResult> runJob(
    BackgroundJobRecord job, {
    CancellationToken? cancelToken,
  }) async {
    executedJobs.add(job);
    if (onRun != null) {
      return onRun!(job, cancelToken);
    }
    return RetrospectiveRunResult(
      status: BackgroundJobStatus.noop,
      action: 'noop',
      noopReason: 'test noop',
    );
  }
}

void main() {
  group('GrowthSystemService ([D-2508], [D-2509], [D-2510])', () {
    late Directory tempRoot;
    late String botHome;
    late SystemEventBus bus;
    late BackgroundJobEngine jobEngine;
    late JjRepositoryLockRegistry repoLocks;
    late ProviderExecutionQueue providerQueue;
    late ActorSessionManager actorManager;
    late _FakeCoreHost coreHost;
    late _FakeWorkspaceHost workspaceHost;
    late _FakeRuntimeHost runtimeHost;

    setUp(() {
      tempRoot = createTempTestDir('wp2b_growth_svc_test_');
      botHome = p.join(tempRoot.path, 'bot_home');
      initBotHomeAt(botHome, personas: const <String>['implementer']);

      bus = SystemEventBus();
      jobEngine = BackgroundJobEngine();
      repoLocks = JjRepositoryLockRegistry();
      providerQueue = ProviderExecutionQueue();
      actorManager = ActorSessionManager(
        providerQueue: providerQueue,
        repoLockRegistry: repoLocks,
        bootstrapFactory: (config) => KernelBootstrap.create(config),
        eventBus: bus,
        backgroundJobEngine: jobEngine,
      );
      coreHost = _FakeCoreHost(
        eventBus: bus.scopeFor(GrowthJobTypes.serviceId),
        activeAgentHomeDir: botHome,
        activeWorkspaceCwd: botHome,
      );
      workspaceHost = _FakeWorkspaceHost(repoLockRegistry: repoLocks);
      runtimeHost = _FakeRuntimeHost(
        actorManager: actorManager,
        backgroundJobs: jobEngine.scopeFor(GrowthJobTypes.serviceId),
        providerQueue: providerQueue,
        modelCatalogService: ModelCatalogService(),
        personaInspectionService: PersonaInspectionService(),
        processSignalDispatcher: ProcessSignalDispatcher(
          actorManager: actorManager,
        ),
      );
    });

    tearDown(() async {
      await bus.dispose();
      await jobEngine.dispose();
      await actorManager.dispose();
    });

    test(
      'manifest declares hidden service with 0 LLM commands, ws-retro-, 5 RPCs, and growth_event notification',
      () {
        final service = GrowthSystemService();
        final manifest = service.manifest;
        expect(manifest.serviceId, 'growth');
        expect(manifest.commands, isEmpty);
        expect(manifest.ownedWorkspacePrefixes, equals(<String>{'ws-retro-'}));
        expect(manifest.ownedSessionKeyPrefixes, equals(<String>{'retro:'}));
        expect(
          manifest.rpcMethods,
          equals(<String>{
            AcpMethods.reflect,
            AcpMethods.growthStatus,
            AcpMethods.growthTimeline,
            AcpMethods.growthRevert,
            AcpMethods.skillPromoteShared,
          }),
        );
        expect(
          manifest.rpcNotifications,
          equals(<String>{AcpNotifications.growthEvent}),
        );
        expect(
          service.contributeToSession(
            ServiceSessionCompilationContext(
              roots: ExecutionRoots(
                targetWorkspaceDir: botHome,
                agentHomeDir: botHome,
                personaId: 'default',
                personaDir: botHome,
                isTargetDerivedFromAgentHome: true,
              ),
              stage: 3,
              isGroupChatSession: false,
              isConsultSession: false,
            ),
          ),
          same(ServiceSessionContribution.empty),
        );
      },
    );

    test(
      'mountWith subscribes to all 6 topics including kanban.learning_confirmed via SystemEventBus.scopeFor("kanban")',
      () async {
        final executor = _ControllableExecutor();
        final service = GrowthSystemService(
          executor: executor,
          retrospectiveIdleDelay: const Duration(milliseconds: 500),
        );
        service.mountWith(
          core: coreHost,
          workspace: workspaceHost,
          runtime: runtimeHost,
        );
        addTearDown(service.dispose);

        final registrar = _MapRpcRegistrar();
        service.registerRpcRoutes(registrar);
        expect(registrar.requests.keys, equals(GrowthSystemService.kRpcMethods));

        // Create a tentative personal skill for implementer.
        final skillFile = File(
          p.join(botHome, 'profiles', 'implementer', 'skills', 'k-skill', 'SKILL.md'),
        )..parent.createSync(recursive: true);
        skillFile.writeAsStringSync(
          SkillFrontmatterCodec.encode(
            name: 'k-skill',
            description: 'Tentative skill used on kanban card',
            bodyMarkdown: '# Body\nCheck invariants.',
            maturity: SkillMaturity.tentative,
            version: 1,
            stats: const SkillTelemetryStats(),
          ),
        );

        // 1. kernel.session.persona_bootstrapped -> synchronous growth_event.
        bus.publishKernel('kernel.session.persona_bootstrapped', <String, dynamic>{
          'agentHomeDir': botHome,
          'personaId': 'implementer',
          'sessionId': 'sess_boot',
          'contextId': 'chat:main',
          'runPhase': 'task',
        });
        expect(
          coreHost.notifications.any(
            (n) =>
                n.method == AcpNotifications.growthEvent &&
                n.params['kind'] == 'persona_bootstrapped' &&
                n.params['jobId'] == 'bootstrap_sess_boot',
          ),
          isTrue,
        );

        // 2. kernel.session.turn_settled -> accumulates buffer + starts idle timer.
        bus.publishKernel('kernel.session.turn_settled', <String, dynamic>{
          'agentHomeDir': botHome,
          'personaId': 'implementer',
          'sessionId': 'sess_1',
          'contextId': 'chat:main',
          'turnIndex': 1,
          'userInput': 'Implement feature',
          'finalResponse': 'Done.',
          'succeeded': true,
          'suspended': false,
          'toolCallsExecuted': 3,
          'mutatingOrExecCount': 2,
          'activatedSkills': const <Map<String, dynamic>>[],
          'frictionEvents': const <Map<String, dynamic>>[],
          'editedFiles': const <String>['lib/a.dart'],
          'jjDiffStat': '1 file changed',
        });
        await jobEngine.drainTrackedTasks();
        expect(service.coordinator!.hasPendingIdleTimer('sess_1'), isTrue);

        // 3. kernel.session.prompt_started -> cancels idle timer to coalesce turns.
        bus.publishKernel('kernel.session.prompt_started', <String, dynamic>{
          'sessionId': 'sess_1',
          'personaId': 'implementer',
          'agentHomeDir': botHome,
          'contextId': 'chat:main',
        });
        expect(service.coordinator!.hasPendingIdleTimer('sess_1'), isFalse);

        // 4. kernel.session.evicted -> flushes pending buffer immediately.
        bus.publishKernel('kernel.session.evicted', <String, dynamic>{
          'sessionId': 'sess_1',
          'personaId': 'implementer',
          'agentHomeDir': botHome,
          'reason': 'chat_reset',
        });
        await jobEngine.drainTrackedTasks();
        await service.coordinator!.waitForAllInFlight();
        expect(
          executor.executedJobs
              .any((j) => GrowthJobRecordCodec.triggerReasonOf(j) == 'session_evicted'),
          isTrue,
        );

        // 5. kernel.session.rollback_completed -> zero-delay rollback job.
        bus.publishKernel('kernel.session.rollback_completed', <String, dynamic>{
          'agentHomeDir': botHome,
          'personaId': 'implementer',
          'sessionId': 'sess_rb',
          'restoredOpId': 'op_123',
        });
        await jobEngine.drainTrackedTasks();
        await service.coordinator!.waitForAllInFlight();
        expect(
          executor.executedJobs
              .any((j) => GrowthJobRecordCodec.triggerReasonOf(j) == 'rollback'),
          isTrue,
        );

        // 6. kanban.learning_confirmed via SystemEventBus.scopeFor('kanban') (zero agent_kanban dep).
        final kanbanBus = bus.scopeFor('kanban');
        kanbanBus.publish('kanban.learning_confirmed', <String, dynamic>{
          'agentHomeDir': botHome,
          'cardId': 'C-101',
          'cardTitle': 'Harden EventBus',
          'acceptanceCriteria': 'All tests pass',
          'personaId': 'implementer',
          'originSessionId': 'card:C-101',
          'outcomeKind': 'card_rework',
          'succeeded': false,
          'hasImplementerHistory': true,
          'reviewComment': 'Check tentative skill assumption',
          'firstTurnIndex': 1,
          'lastTurnIndex': 2,
          'finalResponseSummary': 'Attempted fix',
          'activatedSkills': <Map<String, dynamic>>[
            const ActivatedSkillRecord(
              name: 'k-skill',
              version: 1,
              sha256: 'deadbeef',
              maturity: SkillMaturity.tentative,
              scope: SkillScope.persona,
              activatedAtUtc: '2026-12-21T00:00:00Z',
            ).toJson(),
          ],
          'frictionEvents': const <Map<String, dynamic>>[],
          'editedFiles': const <String>['lib/bus.dart'],
          'jjDiffStat': '1 file changed',
        });
        await jobEngine.drainTrackedTasks();
        await service.coordinator!.waitForAllInFlight();

        final reworkJob = executor.executedJobs.firstWhere(
          (j) => GrowthJobRecordCodec.triggerReasonOf(j) == 'card_rework',
        );
        final reworkTraj = DistilledTrajectory.fromJson(
          GrowthJobRecordCodec.trajectoryOf(reworkJob),
        );
        expect(reworkTraj.suspectTentativeSkills, contains('k-skill'));
        expect(
          reworkTraj.renderPromptMarkdown(),
          contains('[Suspect Tentative Skill: k-skill]'),
        );
        final parsedSkill =
            SkillFrontmatterCodec.parse(skillFile.readAsStringSync());
        expect(parsedSkill.document!.stats.reworkCount, 1);

        // Compact status contribution exposes growth metrics.
        final status = service.contributeStatus();
        expect(status['serviceStatus'], isA<Map<String, dynamic>>());
        expect(
          (status['serviceStatus'] as Map<String, dynamic>)['growth'],
          isA<Map<String, dynamic>>(),
        );
      },
    );

    test(
      'applies learned skills to active sessions, reports hasActiveBotHomeJobs, and disposes cleanly reverting active job to pending',
      () async {
        final started = Completer<void>();
        final liveSkillDir = p.join(botHome, 'skills', 'live-skill');
        final learnedManifest = SkillManifest(
          name: 'live-skill',
          description: 'Live overlay skill',
          scope: SkillScope.persona,
          sourceRootPath: p.join(botHome, 'skills'),
          hostDirectoryPath: liveSkillDir,
          hostFilePath: p.join(liveSkillDir, 'SKILL.md'),
          virtualPath: '/skills/live-skill/SKILL.md',
          maturity: SkillMaturity.tentative,
          version: 1,
        );

        var runCount = 0;
        final executor = _ControllableExecutor(
          onRun: (job, cancelToken) async {
            runCount += 1;
            if (runCount == 1) {
              return RetrospectiveRunResult(
                status: BackgroundJobStatus.completed,
                action: 'create',
                mutatedSkills: const <String>['live-skill'],
                integratedChangeId: 'chg_live_1',
                learnedSkillManifests: <SkillManifest>[learnedManifest],
              );
            }
            if (!started.isCompleted) {
              started.complete();
            }
            await cancelToken!.onCancel;
            return RetrospectiveRunResult(
              status: BackgroundJobStatus.cancelled,
            );
          },
        );

        final sessionOpened = await actorManager.openOrRestoreSession(
          cwd: botHome,
          agentHomeDir: botHome,
          personaId: 'default',
          contextId: 'chat:main',
          customizeConfig: (base) => base.copyWith(
            llmDrivers: <LlmProviderId, LlmDriver>{
              LlmProviderId.localOllama: ScriptedFakeLlmDriver(),
            },
            contextWindowSource: const FixedContextWindowSource(),
          ),
        );
        expect(sessionOpened.ok, isTrue);
        final activeSession = sessionOpened.value!.session;

        final service = GrowthSystemService(executor: executor);
        service.mountWith(
          core: coreHost,
          workspace: workspaceHost,
          runtime: runtimeHost,
        );

        // 1. Completing a retrospective overlays learned skill onto active session.
        final completed = await service.coordinator!.triggerReflectNow(
          agentHomeDir: botHome,
          personaId: 'default',
          originSessionId: activeSession.sessionId,
          wait: true,
        );
        expect(completed.status, BackgroundJobStatus.completed);
        expect(
          activeSession.bootstrap.namespace.skillsMount?.lookup('live-skill'),
          isNotNull,
        );

        // 2. While second job is executing, hasActiveBotHomeJobs returns true.
        final slowJob = await service.coordinator!.triggerReflectNow(
          agentHomeDir: botHome,
          personaId: 'default',
          originSessionId: activeSession.sessionId,
          wait: false,
        );
        await started.future.timeout(const Duration(seconds: 5));
        expect(await service.hasActiveBotHomeJobs(botHome), isTrue);

        // 3. dispose() cancels active job and atomically reverts it to pending.
        await service.dispose();
        // Idempotent second dispose call succeeds.
        await service.dispose();

        final reloaded =
            await BackgroundJobStore(agentHomeDir: botHome).load(slowJob.jobId);
        expect(reloaded.ok, isTrue);
        expect(reloaded.value!.status, BackgroundJobStatus.pending);

        // Post-dispose events are ignored without throwing or sending notifications.
        final notifCountBefore = coreHost.notifications.length;
        bus.publishKernel('kernel.session.persona_bootstrapped', <String, dynamic>{
          'agentHomeDir': botHome,
          'personaId': 'default',
          'sessionId': 'sess_after_dispose',
          'contextId': 'chat:main',
          'runPhase': 'task',
        });
        expect(coreHost.notifications.length, notifCountBefore);
      },
    );

    test(
      'growth_revert RPC rejects non-growth job with NOT_A_GROWTH_JOB without modifying the file',
      () async {
        final service = GrowthSystemService(executor: _ControllableExecutor());
        service.mountWith(
          core: coreHost,
          workspace: workspaceHost,
          runtime: runtimeHost,
        );
        addTearDown(service.dispose);

        final registrar = _MapRpcRegistrar();
        service.registerRpcRoutes(registrar);

        final store = BackgroundJobStore(agentHomeDir: botHome);
        await store.save(
          BackgroundJobRecord(
            jobId: 'other_svc_job_1',
            serviceId: 'mock_worker',
            jobType: 'cleanup',
            scopeKey: 'repo:main',
            status: BackgroundJobStatus.conflictPending,
            agentHomeDir: botHome,
            createdAtUtc: '2026-12-21T00:00:00Z',
            updatedAtUtc: '2026-12-21T00:00:00Z',
          ),
        );
        final before =
            File(store.jobFilePath('other_svc_job_1')).readAsStringSync();

        await expectLater(
          () async => await registrar.requests[AcpMethods.growthRevert]!(
            <String, dynamic>{
              'agentHomeDir': botHome,
              'jobId': 'other_svc_job_1',
            },
          ),
          throwsA(
            isA<JsonRpcException>()
                .having((e) => e.code, 'code', JsonRpcErrorCodes.serverError)
                .having(
                  (e) => (e.data as Map<String, dynamic>?)?['reason'],
                  'data.reason',
                  equals('NOT_A_GROWTH_JOB'),
                )
                .having(
                  (e) => (e.data as Map<String, dynamic>?)?['code'],
                  'data.code',
                  equals('EPERM'),
                ),
          ),
        );
        expect(
          File(store.jobFilePath('other_svc_job_1')).readAsStringSync(),
          equals(before),
        );
      },
    );
  });
}
