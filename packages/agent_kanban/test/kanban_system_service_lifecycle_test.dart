import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart' hide BoardActorType, BoardCard, BoardCardState, BoardCardStore, BoardDiscussionEntry, BoardIntegrationStatus, BoardTransitionOutcome, CardBudget, PendingInputPrompt;
import 'package:agent_kanban/agent_kanban.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart' hide BoardActorType, BoardCard, BoardCardState, BoardCoordinator, BoardDiscussionEntry, BoardIntegrationStatus, BoardLearningHooks, BoardTransitionOutcome, CardBudget, PendingInputPrompt, StackedTaskManager, sysBoardListName;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/runtime_test_support.dart';

/// Counting [BackgroundJobScheduler] that records supervised-skill outcomes
/// instead of writing telemetry, so deferred learning can be observed.
class _CountingScheduler extends BackgroundJobScheduler {
  _CountingScheduler({required super.repoLockRegistry, required super.providerQueue});

  final List<({String personaId, String originSessionId, List<String> skills, bool succeeded})> outcomes =
      <({String personaId, String originSessionId, List<String> skills, bool succeeded})>[];
  int retrospectiveEnqueues = 0;

  @override
  Future<SkillTelemetryUpdateResult?> recordSupervisedSkillOutcome({
    required String agentHomeDir,
    required String personaId,
    required String originSessionId,
    required Iterable<String> activatedSkillNames,
    required bool succeeded,
    bool rollbackCorrection = false,
  }) async {
    outcomes.add((
      personaId: personaId,
      originSessionId: originSessionId,
      skills: activatedSkillNames.toList(growable: false),
      succeeded: succeeded,
    ));
    return null;
  }

  @override
  Future<BackgroundJobRecord?> enqueueSupervisedRetrospective({
    required String agentHomeDir,
    required String personaId,
    required String originSessionId,
    required String triggerReason,
    required TrajectoryDistillInput distillInput,
    String? outcomeOverride,
    List<int> originTurnRange = const <int>[],
    bool wait = false,
  }) async {
    retrospectiveEnqueues += 1;
    return null;
  }
}

/// Minimal in-memory [SystemServiceHost] capturing registrations made by
/// [KanbanSystemService.onMount] without booting an ACP server.
class _MockSystemServiceHost implements SystemServiceHost {
  _MockSystemServiceHost({
    required this.actorManager,
    required this.jobScheduler,
    required this.repoLockRegistry,
    required this.providerQueue,
    required this.processSignalDispatcher,
  });

  @override
  final ActorSessionManager actorManager;
  @override
  final BackgroundJobScheduler jobScheduler;
  @override
  final JjRepositoryLockRegistry repoLockRegistry;
  @override
  final ProviderExecutionQueue providerQueue;
  @override
  final ProcessSignalDispatcher processSignalDispatcher;

  @override
  ModelCatalogService get modelCatalogService => _modelCatalogService;
  final ModelCatalogService _modelCatalogService = ModelCatalogService();

  @override
  PersonaInspectionService get personaInspectionService =>
      const PersonaInspectionService();

  @override
  ActorBootstrapFactory? get bootstrapFactory => null;

  @override
  String get jjExecutable => 'jj';

  @override
  DateTime Function() get clock => DateTime.now;

  bool disposed = false;
  @override
  bool get isDisposed => disposed;

  @override
  Set<String> get knownAgentHomeDirs => const <String>{};

  @override
  String? get activeWorkspaceCwd => null;

  @override
  String? get activeAgentHomeDir => null;

  @override
  int get chatMaxStepsPerTurn => 64;

  @override
  int get autonomousMaxStepsPerTurn => 64;

  final List<PersonaUsageGuard> guards = <PersonaUsageGuard>[];
  TaskBoundRpcDelegate? delegate;
  final List<({String method, Map<String, dynamic> params})> notifications =
      <({String method, Map<String, dynamic> params})>[];

  @override
  ManagedActorSession requireActiveSession(Map<String, dynamic> params) =>
      throw UnimplementedError('not used by lifecycle tests');

  @override
  Future<ManagedActorSession> requireOrReloadManagedSession(
    Map<String, dynamic> params,
  ) =>
      throw UnimplementedError('not used by lifecycle tests');

  @override
  Future<String?> resolveOptionalAgentHomeDir(
    Map<String, dynamic> params,
  ) async =>
      null;

  @override
  String? resolveActiveWorkspaceCwd(Map<String, dynamic> params) => null;

  @override
  ModelPolicy resolvePolicyForScope({
    required String? agentHomeDir,
    required String cwd,
  }) =>
      throw UnimplementedError('not used by lifecycle tests');

  @override
  KernelBootstrapConfig customizeAuxiliaryBootstrapConfig(
    KernelBootstrapConfig base,
  ) =>
      base;

  @override
  void sendNotification(String method, Map<String, dynamic> params) {
    notifications.add((method: method, params: params));
  }

  @override
  void emitTeamEvent(TeamEvent event, {String? sessionId}) {}

  @override
  void emitChatTaskNotification(ChatTimelineEntry entry) {}

  @override
  void registerPersonaUsageGuard(PersonaUsageGuard guard) {
    guards.add(guard);
  }

  @override
  void registerTaskBoundRpcDelegate(TaskBoundRpcDelegate delegate) {
    this.delegate = delegate;
  }
}

BoardCard _sampleCard({
  required String cardId,
  required String workspaceDir,
  String? assigneePersonaId,
  String? reviewerPersonaId,
  BoardCardState state = BoardCardState.backlog,
}) {
  return BoardCard(
    cardId: cardId,
    title: 'Lifecycle Card $cardId',
    state: state,
    targetWorkspaceDir: workspaceDir,
    workspaceRoot: p.join(workspaceDir, '.agent_os', 'ws', 'card_$cardId'),
    assigneePersonaId: assigneePersonaId,
    reviewerPersonaId: reviewerPersonaId,
    createdAtUtc: '2026-12-17T00:00:00.000Z',
  );
}

ExecutionRoots _roots({String? agentHomeDir, required String target}) {
  return ExecutionRoots(
    agentHomeDir: agentHomeDir,
    targetWorkspaceDir: target,
    isTargetDerivedFromAgentHome: agentHomeDir != null,
  );
}

ServiceSessionCompilationContext _ctx({
  required ExecutionRoots roots,
  required int stage,
  bool isGroupChatSession = false,
  bool isConsultSession = false,
}) {
  return ServiceSessionCompilationContext(
    roots: roots,
    stage: stage,
    isGroupChatSession: isGroupChatSession,
    isConsultSession: isConsultSession,
  );
}

void main() {
  group('KanbanSystemService lifecycle ([D-2013], [D-2014])', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('kanban_lifecycle_');
    });

    tearDown(() => safeDeleteDir(tempDir));

    test("'svc:kanban' capability is granted only at the documented boundaries", () {
      final service = KanbanSystemService();
      final modeARoots = _roots(target: tempDir.path);

      // Stage 3 single-agent Mode A: granted, six scoped catalog entries.
      final stage3 = service.contributeToSession(
        _ctx(roots: modeARoots, stage: 3),
      );
      expect(
        stage3.extraServiceCapabilities.map((e) => e.resourceScope),
        equals(<String>['svc:kanban']),
      );
      expect(
        stage3.extraServiceCapabilities.single.rights,
        equals(<CapRight>{CapRight.read, CapRight.writeCow}),
      );
      expect(stage3.catalogEntries, hasLength(6));
      expect(
        stage3.catalogEntries.every((e) => e.requiredScope == 'svc:kanban'),
        isTrue,
      );
      expect(
        stage3.catalogEntries
            .singleWhere((e) => e.name == sysBoardListName)
            .requiredRight,
        CapRight.read,
      );
      expect(
        stage3.catalogEntries
            .where((e) => e.name != sysBoardListName)
            .every((e) => e.requiredRight == CapRight.writeCow),
        isTrue,
      );
      expect(stage3.buildRuntimeSyscalls, isNotNull);
      expect(stage3.extraStage3ToolBullets,
          equals(<String>[KanbanSystemService.kStage3TaskStackBullet]));
      expect(stage3.customPostWorkerHint,
          equals(KanbanSystemService.kPostWorkerHint));

      // Stage 1/2 Mode A: not granted.
      for (final stage in <int>[1, 2]) {
        final early = service.contributeToSession(
          _ctx(roots: modeARoots, stage: stage),
        );
        expect(early.extraServiceCapabilities, isEmpty, reason: 'stage $stage');
        expect(early.buildRuntimeSyscalls, isNull);
        expect(early.customPostWorkerHint, isNull);
      }

      // Group chat Mode A: not granted (no stage-3 bullet either).
      final groupModeA = service.contributeToSession(
        _ctx(roots: modeARoots, stage: 3, isGroupChatSession: true),
      );
      expect(groupModeA.extraServiceCapabilities, isEmpty);
      expect(groupModeA.extraStage3ToolBullets, isEmpty);

      // Consult session: never granted, even at Stage 3.
      final consult = service.contributeToSession(
        _ctx(roots: modeARoots, stage: 3, isConsultSession: true),
      );
      expect(consult.extraServiceCapabilities, isEmpty);
      expect(consult.buildRuntimeSyscalls, isNull);
      expect(consult.customPostWorkerHint, isNull);

      // Bot Mode group chat: granted via Bot Mode, with group hints and
      // Bot Home VFS subpaths, but without the Stage 3 bullet.
      final botRoots = _roots(agentHomeDir: tempDir.path, target: tempDir.path);
      final botGroup = service.contributeToSession(
        _ctx(roots: botRoots, stage: 1, isGroupChatSession: true),
      );
      expect(
        botGroup.extraServiceCapabilities.map((e) => e.resourceScope),
        equals(<String>['svc:kanban']),
      );
      expect(botGroup.extraStage3ToolBullets, isEmpty);
      expect(botGroup.extraGroupChatActionHints,
          equals(<String>[KanbanSystemService.kGroupChatHint]));
      expect(botGroup.extraBotHomeReadOnlySubpaths,
          equals(<String>[KanbanSystemService.kBotHomeReadOnlySubpath]));
      expect(
        botGroup.extraBotHomeWritableExceptionSubpaths,
        equals(<String>[KanbanSystemService.kBotHomeWritableExceptionSubpath]),
      );
    });

    test('applyContributionToConfig merges svc:kanban once and consult configs are unchanged', () {
      final base = KernelBootstrapConfig(workspaceHostRoot: tempDir.path);
      final merged = KanbanSystemService.applyContributionToConfig(
        base,
        boardCoordinatorProvider: () => null,
      );
      expect(
        merged.extraServiceCapabilities
            .where((e) => e.resourceScope == 'svc:kanban'),
        hasLength(1),
      );
      expect(
        merged.extensionCatalogEntries.map((e) => e.name),
        containsAll(KanbanSystemService.buildCatalogEntries().map((e) => e.name)),
      );
      expect(merged.runtimeSyscallBuilders, isNotEmpty);

      // Idempotent: applying again does not duplicate the capability.
      final remerged = KanbanSystemService.applyContributionToConfig(
        merged,
        boardCoordinatorProvider: () => null,
      );
      expect(
        remerged.extraServiceCapabilities
            .where((e) => e.resourceScope == 'svc:kanban'),
        hasLength(1),
      );

      // Consult configurations are returned unchanged (never granted).
      final consultBase = KernelBootstrapConfig(
        workspaceHostRoot: tempDir.path,
        isConsultSession: true,
      );
      final consultMerged = KanbanSystemService.applyContributionToConfig(
        consultBase,
        boardCoordinatorProvider: () => null,
      );
      expect(identical(consultMerged, consultBase), isTrue);
      expect(consultMerged.extraServiceCapabilities, isEmpty);
    });

    test('recordSupervisedSkillOutcome is deferred until a confirmed transition', () async {
      final repoLocks = JjRepositoryLockRegistry();
      final providerQueue = ProviderExecutionQueue();
      final scheduler = _CountingScheduler(
        repoLockRegistry: repoLocks,
        providerQueue: providerQueue,
      );
      addTearDown(scheduler.dispose);

      final hooks = BoardLearningHooks(
        isBotMode: true,
        agentHomeDir: tempDir.path,
        jobSchedulerProvider: () => scheduler,
        isDisposed: () => false,
      );

      final card = _sampleCard(
        cardId: 'card_learn_1',
        workspaceDir: tempDir.path,
        assigneePersonaId: 'implementer',
      );

      // Recording a turn only buffers the trajectory: no learning yet.
      hooks.recordCardTurnTrajectory(
        CardTurnTrajectoryRecord(
          cardId: card.cardId,
          personaId: 'implementer',
          isReviewSession: false,
          sessionId: 'sess_learn_1',
          turnIndex: 1,
          userInput: 'Implement the card',
          finalResponse: 'Done',
          succeeded: true,
          suspended: false,
          activatedSkills: const <ActivatedSkillRecord>[
            ActivatedSkillRecord(
              name: 'ao-dev-worker',
              version: 1,
              sha256: 'abc123',
              maturity: SkillMaturity.tentative,
              scope: SkillScope.persona,
              activatedAtUtc: '2026-12-17T00:00:00.000Z',
            ),
          ],
          editedFiles: const <String>['lib/main.dart'],
        ),
      );
      // Review-session trajectories never feed implementation learning.
      hooks.recordCardTurnTrajectory(
        CardTurnTrajectoryRecord(
          cardId: 'card_learn_review',
          personaId: 'reviewer',
          isReviewSession: true,
          sessionId: 'sess_learn_2',
          turnIndex: 1,
          userInput: 'Review it',
          finalResponse: 'Approved',
          succeeded: true,
          suspended: false,
          activatedSkills: const <ActivatedSkillRecord>[
            ActivatedSkillRecord(
              name: 'ao-dev-worker',
              version: 1,
              sha256: 'abc123',
              maturity: SkillMaturity.tentative,
              scope: SkillScope.persona,
              activatedAtUtc: '2026-12-17T00:00:00.000Z',
            ),
          ],
        ),
      );
      expect(scheduler.outcomes, isEmpty);
      expect(scheduler.retrospectiveEnqueues, 0);

      // The lifecycle policy for card sessions defers immediate learning.
      final resolver = KanbanSystemService.buildSessionPolicyResolver();
      final policy = resolver(
        SessionKey(personaId: 'implementer', contextId: 'card:${card.cardId}'),
        _roots(target: tempDir.path),
      );
      expect(policy.deferImmediateTurnLearning, isTrue);
      expect(policy.preserveOnWorkspaceSwitch, isTrue);
      expect(policy.forcePersistSnapshotOnTurnEnd, isTrue);
      expect(policy.executionCategory, SessionExecutionCategory.autonomousTask);

      final reviewPolicy = resolver(
        SessionKey(personaId: 'reviewer', contextId: 'card:${card.cardId}:review'),
        _roots(target: tempDir.path),
      );
      expect(reviewPolicy.deferImmediateTurnLearning, isTrue);

      // Non-card sessions fall back to the interactive default.
      final interactive = resolver(
        SessionKey(personaId: 'architect', contextId: 'chat:direct:architect'),
        _roots(target: tempDir.path),
      );
      expect(identical(interactive, SessionLifecyclePolicy.interactiveDefault), isTrue);

      // A confirmed review -> done transition flushes the buffered outcome
      // through recordSupervisedSkillOutcome exactly once.
      final outcome = BoardTransitionOutcome(
        card: card,
        fromState: BoardCardState.review,
        toState: BoardCardState.done,
        discussionEntry: const BoardDiscussionEntry(
          timestampUtc: '2026-12-17T01:00:00.000Z',
          actorType: 'bot',
          actorId: 'reviewer',
          eventKind: 'transition',
          fromState: 'review',
          toState: 'done',
          message: 'Approved',
        ),
      );
      await hooks.handleConfirmedTransitionLearning(outcome);
      expect(scheduler.outcomes, hasLength(1));
      expect(scheduler.outcomes.single.personaId, 'implementer');
      expect(scheduler.outcomes.single.originSessionId, 'card:card_learn_1');
      expect(scheduler.outcomes.single.skills, equals(<String>['ao-dev-worker']));
      expect(scheduler.outcomes.single.succeeded, isTrue);
      expect(scheduler.retrospectiveEnqueues, greaterThan(0));

      // The buffer was consumed: a second confirmation records nothing new.
      await hooks.handleConfirmedTransitionLearning(outcome);
      expect(scheduler.outcomes, hasLength(1));
    });

    test('onMount registers the PersonaUsageGuard and task-bound delegate; dispose() is idempotent', () async {
      final botHome = tempDir.path;
      final store = BoardCardStore(
        agentHomeDir: botHome,
        targetWorkspaceDir: botHome,
      );
      final active = _sampleCard(
        cardId: 'card_guard_1',
        workspaceDir: botHome,
        assigneePersonaId: 'implementer',
        reviewerPersonaId: 'reviewer',
      );
      final finished = _sampleCard(
        cardId: 'card_guard_2',
        workspaceDir: botHome,
        assigneePersonaId: 'implementer',
        state: BoardCardState.done,
      );
      expect((await store.save(active)).ok, isTrue);
      expect((await store.save(finished)).ok, isTrue);

      final repoLocks = JjRepositoryLockRegistry();
      final providerQueue = ProviderExecutionQueue();
      final scheduler = BackgroundJobScheduler(
        repoLockRegistry: repoLocks,
        providerQueue: providerQueue,
      );
      final actorManager = ActorSessionManager(
        repoLockRegistry: repoLocks,
        providerQueue: providerQueue,
        jobScheduler: scheduler,
      );
      final host = _MockSystemServiceHost(
        actorManager: actorManager,
        jobScheduler: scheduler,
        repoLockRegistry: repoLocks,
        providerQueue: providerQueue,
        processSignalDispatcher:
            ProcessSignalDispatcher(actorManager: actorManager),
      );

      final service = KanbanSystemService(customCardStore: store);
      addTearDown(() async {
        await service.dispose();
        await actorManager.dispose();
      });

      expect(service.serviceId, 'kanban');
      service.onMount(host);
      expect(identical(host.delegate, service), isTrue);
      expect(host.guards, hasLength(1));
      expect(service.boardRegistry, isNotNull);
      expect(service.decompositionService, isNotNull);
      expect(service.taskBoundTurnRunner, isNotNull);

      // PersonaUsageGuard: unfinished assignee/reviewer personas are in use;
      // terminal cards and unrelated personas are not.
      final guard = host.guards.single;
      final blocked = await guard(
        agentHomeDir: botHome,
        canonicalPersonaId: 'implementer',
      );
      expect(blocked, isNotNull);
      expect(blocked!.code, SyscallErrorCode.econflict);
      expect(blocked.reason, 'PERSONA_IN_USE');

      final blockedReviewer = await guard(
        agentHomeDir: botHome,
        canonicalPersonaId: 'reviewer',
      );
      expect(blockedReviewer?.reason, 'PERSONA_IN_USE');

      final free = await guard(
        agentHomeDir: botHome,
        canonicalPersonaId: 'architect',
      );
      expect(free, isNull);

      // dispose() releases the mount; a second dispose is a no-op and
      // workspace-switch preparation short-circuits afterwards.
      await service.dispose();
      expect(() => service.boardRegistry, throwsA(isA<TypeError>()));
      await service.dispose();
      final switchErr = await service.onBeforeWorkspaceSwitch(
        newCwd: botHome,
        newAgentHomeDir: botHome,
        detachBotHome: false,
      );
      expect(switchErr, isNull);
    });
  });
}
