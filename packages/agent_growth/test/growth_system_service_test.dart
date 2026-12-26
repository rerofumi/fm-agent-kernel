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

  RuntimeDecisionEvaluationPort? _decisionEvaluationPort;

  @override
  RuntimeDecisionEvaluationPort? get decisionEvaluationPort =>
      _decisionEvaluationPort;

  @override
  void setDecisionEvaluationPort(RuntimeDecisionEvaluationPort? port) {
    _decisionEvaluationPort = port;
  }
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

class _FakeDecisionEvaluationPort implements RuntimeDecisionEvaluationPort {
  _FakeDecisionEvaluationPort({
    this.available = true,
    this.outcome,
    this.onEvaluate,
  });

  bool available;
  RuntimeDecisionPredicateOutcome? outcome;
  Future<RuntimeDecisionPredicateOutcome?> Function(
    RuntimeDecisionPredicateQuery query,
  )? onEvaluate;

  int availabilityChecks = 0;
  final List<RuntimeDecisionPredicateQuery> queries =
      <RuntimeDecisionPredicateQuery>[];

  @override
  bool isAvailableForScope({
    required String cwd,
    String? agentHomeDir,
  }) {
    availabilityChecks += 1;
    return available;
  }

  @override
  Future<RuntimeDecisionPredicateOutcome?> evaluatePredicateOrNull(
    RuntimeDecisionPredicateQuery query,
  ) async {
    queries.add(query);
    if (onEvaluate != null) {
      return onEvaluate!(query);
    }
    return outcome;
  }
}

class _SuspectTentativeInjectingDistiller extends TrajectoryDistiller {
  const _SuspectTentativeInjectingDistiller(this.suspectSkillName);

  final String suspectSkillName;

  @override
  DistilledTrajectory distill(
    TrajectoryDistillInput input, {
    SecretRedactor? redactor,
  }) {
    final base = super.distill(input, redactor: redactor);
    return DistilledTrajectory(
      initialUserPrompt: base.initialUserPrompt,
      finalResponseSummary: base.finalResponseSummary,
      outcome: base.outcome,
      activatedSkills: base.activatedSkills,
      suspectTentativeSkills: <String>[
        ...base.suspectTentativeSkills,
        suspectSkillName,
      ],
      frictionEvents: base.frictionEvents,
      editedFiles: base.editedFiles,
      jjDiffStat: base.jjDiffStat,
      estimatedTokens: base.estimatedTokens,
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

    group('retrospective triage via RuntimeDecisionEvaluationPort ([D-3012], [D-3014])', () {
      test(
        'low probability skips auto retrospective (idle/evict and card_done) while preserving non-LLM skill telemetry & tentative->verified auto-promotion, and resolves port dynamically after mount',
        () async {
          final executor = _ControllableExecutor();
          final service = GrowthSystemService(
            executor: executor,
            retrospectiveIdleDelay: const Duration(milliseconds: 50),
          );
          // Mount BEFORE decision port is attached (mount-order independence).
          service.mountWith(
            core: coreHost,
            workspace: workspaceHost,
            runtime: runtimeHost,
          );
          addTearDown(service.dispose);

          final fakePort = _FakeDecisionEvaluationPort(
            available: true,
            outcome: const RuntimeDecisionPredicateOutcome(
              probability: 0.12,
              confidence: 0.91,
              resolvedModel: 'local-ollama/d3:4b',
              promptTokens: 120,
            ),
          );
          runtimeHost.setDecisionEvaluationPort(fakePort);

          // Seed a tentative skill one successful use away from verified promotion.
          final promoSkillFile = File(
            p.join(
              botHome,
              'profiles',
              'implementer',
              'skills',
              'auto-promo-skill',
              'SKILL.md',
            ),
          )..parent.createSync(recursive: true);
          promoSkillFile.writeAsStringSync(
            SkillFrontmatterCodec.encode(
              name: 'auto-promo-skill',
              description: 'Skill ready for promotion',
              bodyMarkdown: '# Body\nCheck routine step.',
              maturity: SkillMaturity.tentative,
              version: 1,
              stats: const SkillTelemetryStats(
                activatedCount: 2,
                successCount: 2,
              ),
            ),
          );

          const activatedSkill = ActivatedSkillRecord(
            name: 'auto-promo-skill',
            version: 1,
            sha256: 'abc123',
            maturity: SkillMaturity.tentative,
            scope: SkillScope.persona,
            activatedAtUtc: '2026-12-26T00:00:00Z',
          );

          // 1. Substantive routine turn settled -> telemetry updates + auto-promotes,
          //    then eviction flush is skipped by low-probability triage.
          final telemetry = await service.coordinator!.onTurnCompleted(
            agentHomeDir: botHome,
            personaId: 'implementer',
            sessionId: 'sess_trivial_1',
            turnIndex: 1,
            userInput: 'Rename local variable foo to bar',
            finalResponse: 'Renamed foo to bar.',
            succeeded: true,
            suspended: false,
            toolCallsExecuted: 2,
            mutatingOrExecCount: 1,
            activatedSkills: const <ActivatedSkillRecord>[activatedSkill],
            editedFiles: const <String>['lib/foo.dart'],
            jjDiffStat: '1 file changed',
          );
          expect(telemetry, isNotNull);
          expect(telemetry!.updatedSkills, contains('auto-promo-skill'));
          expect(telemetry.promotedSkills, contains('auto-promo-skill'));

          final promotedParsed = SkillFrontmatterCodec.parse(
            promoSkillFile.readAsStringSync(),
          );
          expect(promotedParsed.document!.maturity, SkillMaturity.verified);
          expect(promotedParsed.document!.stats.activatedCount, 3);
          expect(promotedParsed.document!.stats.successCount, 3);

          final evictedJob = await service.coordinator!
              .onSessionEndedOrEvicted('sess_trivial_1');
          await service.coordinator!.waitForAllInFlight();
          expect(evictedJob, isNull);
          expect(executor.executedJobs, isEmpty);
          expect(fakePort.queries, hasLength(1));
          expect(
            fakePort.queries.single.callerTag,
            equals('growth.retrospective_triage'),
          );
          expect(
            fakePort.queries.single.questionId,
            equals('has_reusable_learning'),
          );
          expect(
            fakePort.queries.single.priority,
            equals(ExecutionPriority.low),
          );
          expect(
            fakePort.queries.single.stateText,
            contains('Rename local variable foo to bar'),
          );
          expect(service.coordinator!.triageSkippedCount, equals(1));

          // 2. kanban.learning_confirmed (card_done) also skips retrospective on low score
          //    while still running non-LLM skill telemetry.
          final cardDoneJob = await service.coordinator!
              .handleKanbanLearningConfirmedEvent(<String, dynamic>{
            'agentHomeDir': botHome,
            'cardId': 'C-202',
            'cardTitle': 'Routine doc typo fix',
            'personaId': 'implementer',
            'originSessionId': 'card:C-202',
            'outcomeKind': 'card_done',
            'succeeded': true,
            'hasImplementerHistory': true,
            'finalResponseSummary': 'Fixed typo.',
            'activatedSkills': <Map<String, dynamic>>[
              activatedSkill.toJson(),
            ],
            'editedFiles': const <String>['README.md'],
          });
          await service.coordinator!.waitForAllInFlight();
          expect(cardDoneJob, isNull);
          expect(executor.executedJobs, isEmpty);
          expect(fakePort.queries, hasLength(2));
          expect(service.coordinator!.triageSkippedCount, equals(2));

          final afterCardDone = SkillFrontmatterCodec.parse(
            promoSkillFile.readAsStringSync(),
          );
          expect(afterCardDone.document!.stats.activatedCount, 4);
          expect(afterCardDone.document!.stats.successCount, 4);

          final status = service.contributeStatus();
          final growthStatus = (status['serviceStatus']
              as Map<String, dynamic>)['growth'] as Map<String, dynamic>;
          expect(growthStatus['triageSkippedCount'], equals(2));
        },
      );

      test(
        'probability >= threshold (including exact boundary 0.35) enqueues automatic retrospective normally',
        () async {
          final executor = _ControllableExecutor();
          final service = GrowthSystemService(executor: executor);
          service.mountWith(
            core: coreHost,
            workspace: workspaceHost,
            runtime: runtimeHost,
          );
          addTearDown(service.dispose);

          final fakePort = _FakeDecisionEvaluationPort(
            available: true,
            outcome: const RuntimeDecisionPredicateOutcome(
              probability: GrowthCoordinator.defaultRetrospectiveTriageThreshold,
              resolvedModel: 'local-ollama/d3:4b',
              promptTokens: 150,
            ),
          );
          runtimeHost.setDecisionEvaluationPort(fakePort);

          await service.coordinator!.onTurnCompleted(
            agentHomeDir: botHome,
            personaId: 'implementer',
            sessionId: 'sess_boundary',
            turnIndex: 1,
            userInput: 'Resolve race condition in lock registry',
            finalResponse: 'Fixed deadlock.',
            succeeded: true,
            suspended: false,
            toolCallsExecuted: 4,
            mutatingOrExecCount: 2,
          );
          final job = await service.coordinator!
              .onSessionEndedOrEvicted('sess_boundary');
          await service.coordinator!.waitForAllInFlight();

          expect(job, isNotNull);
          expect(fakePort.queries, hasLength(1));
          expect(executor.executedJobs, hasLength(1));
          expect(service.coordinator!.triageSkippedCount, equals(0));
        },
      );

      test(
        'mandatory 3 bypass paths (manual reflect & memory_consolidate, rollback & suspectTentativeSkills, card_rework) never invoke triage and always execute',
        () async {
          final executor = _ControllableExecutor();
          final service = GrowthSystemService(
            executor: executor,
            distiller: const _SuspectTentativeInjectingDistiller('suspect-x'),
          );
          service.mountWith(
            core: coreHost,
            workspace: workspaceHost,
            runtime: runtimeHost,
          );
          addTearDown(service.dispose);

          final fakePort = _FakeDecisionEvaluationPort(
            available: true,
            outcome: const RuntimeDecisionPredicateOutcome(
              probability: 0.01,
              resolvedModel: 'local-ollama/d3:4b',
              promptTokens: 50,
            ),
          );
          runtimeHost.setDecisionEvaluationPort(fakePort);

          // (a1) Explicit triggerReflectNow (manual_reflect)
          await service.coordinator!.triggerReflectNow(
            agentHomeDir: botHome,
            personaId: 'implementer',
            originSessionId: 'sess_manual_1',
            wait: true,
          );

          // (a2) Explicit triggerReflectForPersona with memory_consolidate
          await service.coordinator!.triggerReflectForPersona(
            agentHomeDir: botHome,
            personaId: 'implementer',
            originSessionId: 'sess_consolidate_1',
            jobType: GrowthJobTypes.memoryConsolidate,
            wait: true,
          );

          // (b1) Rollback trigger
          await service.coordinator!.onRollbackTriggered(
            agentHomeDir: botHome,
            personaId: 'implementer',
            sessionId: 'sess_rollback_1',
            rollbackReason: 'Reverted bad patch',
          );

          // (b2) Automatic flush with non-empty suspectTentativeSkills
          await service.coordinator!.onTurnCompleted(
            agentHomeDir: botHome,
            personaId: 'implementer',
            sessionId: 'sess_suspect_1',
            turnIndex: 1,
            userInput: 'Run failing migration',
            finalResponse: 'Migration failed.',
            succeeded: false,
            suspended: false,
            toolCallsExecuted: 3,
            mutatingOrExecCount: 1,
          );
          await service.coordinator!.onSessionEndedOrEvicted('sess_suspect_1');

          // (c) kanban.learning_confirmed with card_rework
          await service.coordinator!
              .handleKanbanLearningConfirmedEvent(<String, dynamic>{
            'agentHomeDir': botHome,
            'cardId': 'C-303',
            'cardTitle': 'Fix auth bug',
            'personaId': 'implementer',
            'originSessionId': 'card:C-303',
            'outcomeKind': 'card_rework',
            'succeeded': false,
            'hasImplementerHistory': true,
            'reviewComment': 'Missed edge case',
          });

          await service.coordinator!.waitForAllInFlight();

          // Triage must have been called 0 times across all mandatory paths.
          expect(fakePort.queries, isEmpty);
          expect(service.coordinator!.triageSkippedCount, equals(0));
          expect(executor.executedJobs, hasLength(5));
          expect(
            executor.executedJobs
                .map((j) => GrowthJobRecordCodec.triggerReasonOf(j))
                .toList(),
            containsAll(<String>[
              'manual_reflect',
              'rollback',
              'session_evicted',
              'card_rework',
            ]),
          );
          expect(
            executor.executedJobs.any(
              (j) => j.jobType == GrowthJobTypes.memoryConsolidate,
            ),
            isTrue,
          );
        },
      );

      test(
        'unmounted port (null) and unavailable scope perform 0 evaluation calls and execute retrospective normally',
        () async {
          final executor = _ControllableExecutor();
          final service = GrowthSystemService(executor: executor);
          service.mountWith(
            core: coreHost,
            workspace: workspaceHost,
            runtime: runtimeHost,
          );
          addTearDown(service.dispose);

          // 1. Port is null (decision service unmounted).
          expect(runtimeHost.decisionEvaluationPort, isNull);
          await service.coordinator!.onTurnCompleted(
            agentHomeDir: botHome,
            personaId: 'implementer',
            sessionId: 'sess_unmounted',
            turnIndex: 1,
            userInput: 'Task without decision service',
            finalResponse: 'Done.',
            succeeded: true,
            suspended: false,
            toolCallsExecuted: 2,
            mutatingOrExecCount: 1,
          );
          await service.coordinator!.onSessionEndedOrEvicted('sess_unmounted');
          await service.coordinator!.waitForAllInFlight();
          expect(executor.executedJobs, hasLength(1));

          // 2. Port mounted but unavailable for scope (models.json unconfigured).
          final unavailablePort = _FakeDecisionEvaluationPort(
            available: false,
            outcome: const RuntimeDecisionPredicateOutcome(
              probability: 0.0,
              resolvedModel: 'unused',
              promptTokens: 0,
            ),
          );
          runtimeHost.setDecisionEvaluationPort(unavailablePort);

          await service.coordinator!.onTurnCompleted(
            agentHomeDir: botHome,
            personaId: 'implementer',
            sessionId: 'sess_unconfigured',
            turnIndex: 1,
            userInput: 'Task without decision config',
            finalResponse: 'Done.',
            succeeded: true,
            suspended: false,
            toolCallsExecuted: 2,
            mutatingOrExecCount: 1,
          );
          await service.coordinator!
              .onSessionEndedOrEvicted('sess_unconfigured');
          await service.coordinator!.waitForAllInFlight();

          expect(unavailablePort.availabilityChecks, equals(1));
          expect(unavailablePort.queries, isEmpty);
          expect(executor.executedJobs, hasLength(2));
          expect(service.coordinator!.triageSkippedCount, equals(0));
        },
      );

      test(
        'Fail-Open: null outcome (timeout/HTTP error) and thrown exception both enqueue retrospective without throwing',
        () async {
          final executor = _ControllableExecutor();
          final service = GrowthSystemService(executor: executor);
          service.mountWith(
            core: coreHost,
            workspace: workspaceHost,
            runtime: runtimeHost,
          );
          addTearDown(service.dispose);

          // 1. Port returns null (timeout / HTTP 500 Fail-Open).
          final nullPort = _FakeDecisionEvaluationPort(
            available: true,
            outcome: null,
          );
          runtimeHost.setDecisionEvaluationPort(nullPort);

          await service.coordinator!.onTurnCompleted(
            agentHomeDir: botHome,
            personaId: 'implementer',
            sessionId: 'sess_timeout',
            turnIndex: 1,
            userInput: 'Task hitting decision timeout',
            finalResponse: 'Done.',
            succeeded: true,
            suspended: false,
            toolCallsExecuted: 2,
            mutatingOrExecCount: 1,
          );
          final timeoutJob = await service.coordinator!
              .onSessionEndedOrEvicted('sess_timeout');
          await service.coordinator!.waitForAllInFlight();
          expect(timeoutJob, isNotNull);
          expect(nullPort.queries, hasLength(1));
          expect(executor.executedJobs, hasLength(1));

          // 2. Port throws an unexpected exception (Fail-Open).
          final throwingPort = _FakeDecisionEvaluationPort(
            available: true,
            onEvaluate: (_) async => throw StateError('simulated transport error'),
          );
          runtimeHost.setDecisionEvaluationPort(throwingPort);

          final cardDoneJob = await service.coordinator!
              .handleKanbanLearningConfirmedEvent(<String, dynamic>{
            'agentHomeDir': botHome,
            'cardId': 'C-404',
            'cardTitle': 'Task hitting decision exception',
            'personaId': 'implementer',
            'originSessionId': 'card:C-404',
            'outcomeKind': 'card_done',
            'succeeded': true,
            'hasImplementerHistory': true,
          });
          await service.coordinator!.waitForAllInFlight();
          expect(cardDoneJob, isNotNull);
          expect(throwingPort.queries, hasLength(1));
          expect(executor.executedJobs, hasLength(2));
          expect(service.coordinator!.triageSkippedCount, equals(0));
        },
      );
    });
  });
}
