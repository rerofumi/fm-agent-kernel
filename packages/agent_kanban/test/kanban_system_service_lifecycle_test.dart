import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kanban/agent_kanban.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/runtime_test_support.dart';

/// Minimal in-memory [SystemServiceHost] capturing registrations made by
/// [KanbanSystemService.onMount] without booting an ACP server.
class _MockSystemServiceHost implements SystemServiceHost {
  _MockSystemServiceHost({
    required this.actorManager,
    required this.backgroundJobs,
    required this.repoLockRegistry,
    required this.providerQueue,
    required this.processSignalDispatcher,
  });

  @override
  final ActorSessionManager actorManager;
  @override
  final BackgroundJobPort backgroundJobs;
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
  final SystemEventPort eventBus = SystemEventBus().scopeFor('kanban');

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

  RuntimeDecisionEvaluationPort? _decisionEvaluationPort;

  @override
  RuntimeDecisionEvaluationPort? get decisionEvaluationPort =>
      _decisionEvaluationPort;

  @override
  void setDecisionEvaluationPort(RuntimeDecisionEvaluationPort? port) {
    _decisionEvaluationPort = port;
  }

  @override
  void registerPersonaUsageGuard(PersonaUsageGuard guard) {
    guards.add(guard);
  }

  @override
  void registerTaskBoundRpcDelegate(TaskBoundRpcDelegate delegate) {
    this.delegate = delegate;
  }

  @override
  void registerGroupChatRpcDelegate(GroupChatRpcDelegate delegate) {}

  @override
  void registerApprovalInterceptor(ApprovalInterceptor interceptor) {}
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

      // Stage 3 single-agent Mode A: granted, seven scoped catalog entries.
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
      final manifest = service.manifest;
      expect(manifest.commands, hasLength(7));
      const readEntries = <String>{'board_list', 'board_get'};
      for (final name in readEntries) {
        final cmd = manifest.commands.singleWhere((c) => c.name == name);
        expect(cmd.effect, ServiceCommandEffect.read);
        expect(cmd.requiredRight, CapRight.read, reason: '$name must be read-only');
        expect(cmd.opensPassGateOnMutation, isFalse);
      }
      expect(
        manifest.commands
            .where((c) => !readEntries.contains(c.name))
            .every((c) => c.requiredRight == CapRight.writeCow),
        isTrue,
      );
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
      expect(
        KanbanSystemService.kGroupChatHint,
        allOf(
          contains('kanban_dispatch_card'),
          contains('web_researcher'),
          contains('kanban_board_get(cardId)'),
        ),
      );
      expect(botGroup.extraBotHomeReadOnlySubpaths,
          equals(<String>[KanbanSystemService.kBotHomeReadOnlySubpath]));
      expect(
        botGroup.extraBotHomeWritableExceptionSubpaths,
        equals(<String>[KanbanSystemService.kBotHomeWritableExceptionSubpath]),
      );
    });

    test('applyContributionToConfig merges svc:kanban once via appliedServiceIds and consult configs are unchanged', () {
      final base = KernelBootstrapConfig(
        workspaceHostRoot: tempDir.path,
        enableStage3Team: true,
      );
      final merged = KanbanSystemService.applyContributionToConfig(
        base,
        boardCoordinatorProvider: () => null,
      );
      expect(merged.serviceRegistry, isNotNull);
      expect(merged.appliedServiceIds, contains('kanban'));
      expect(
        merged.extraServiceCapabilities
            .where((e) => e.resourceScope == 'svc:kanban'),
        hasLength(1),
      );
      expect(
        merged.serviceRegistry!.manifestFor('kanban')!.commands.map((c) => c.name),
        containsAll(kanbanCommandNames),
      );
      expect(
        merged.extensionCatalogEntries,
        isEmpty,
        reason: 'Manifest commands are served via ServiceRegistry, not flat catalogEntries.',
      );

      // Idempotent: applying again does not duplicate the capability or overwrite serviceRegistry.
      final remerged = KanbanSystemService.applyContributionToConfig(
        merged,
        boardCoordinatorProvider: () => null,
      );
      expect(identical(remerged.serviceRegistry, merged.serviceRegistry), isTrue);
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

    test('kanban.learning_confirmed event is deferred until a confirmed transition', () async {
      final emitted = <({String topic, Map<String, dynamic> payload})>[];

      final hooks = BoardLearningHooks(
        isBotMode: true,
        agentHomeDir: tempDir.path,
        onLearningEvent: (topic, payload) {
          emitted.add((topic: topic, payload: payload));
        },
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
      expect(emitted, isEmpty);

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

      // A confirmed review -> done transition publishes kanban.learning_confirmed
      // with the buffered trajectory payload.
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
      await hooks.handleConfirmedTransitionLearning(outcome, comment: 'Approved');
      expect(emitted, hasLength(1));
      expect(emitted.single.topic, 'kanban.learning_confirmed');
      final payload = emitted.single.payload;
      expect(payload['personaId'], 'implementer');
      expect(payload['originSessionId'], 'card:card_learn_1');
      expect(payload['outcomeKind'], 'card_done');
      expect(payload['succeeded'], isTrue);
      expect(payload['reviewComment'], 'Approved');
      expect(payload['editedFiles'], equals(<String>['lib/main.dart']));
      expect(
        (payload['activatedSkills'] as List<dynamic>)
            .cast<Map<String, dynamic>>()
            .map((s) => s['name']),
        equals(<String>['ao-dev-worker']),
      );
      // Verify strict JSON roundtrip compatibility.
      expect(jsonDecode(jsonEncode(payload)), isA<Map<String, dynamic>>());

      // The buffer was consumed: a second confirmation emits empty trajectory data.
      await hooks.handleConfirmedTransitionLearning(outcome);
      expect(emitted, hasLength(2));
      expect(emitted.last.payload['activatedSkills'], isEmpty);
      expect(emitted.last.payload['editedFiles'], isEmpty);
      expect(emitted.last.payload['firstTurnIndex'], 0);

      // Rework transition publishes outcomeKind: 'card_rework' with succeeded: false.
      final reworkOutcome = BoardTransitionOutcome(
        card: _sampleCard(
          cardId: 'card_learn_review',
          workspaceDir: tempDir.path,
          assigneePersonaId: 'reviewer',
        ),
        fromState: BoardCardState.review,
        toState: BoardCardState.inProgress,
        wasRework: true,
        discussionEntry: const BoardDiscussionEntry(
          timestampUtc: '2026-12-17T02:00:00.000Z',
          actorType: 'bot',
          actorId: 'architect',
          eventKind: 'transition',
          fromState: 'review',
          toState: 'in_progress',
          message: 'Needs fix',
        ),
      );
      await hooks.handleConfirmedTransitionLearning(
        reworkOutcome,
        comment: 'Needs fix',
      );
      expect(emitted, hasLength(3));
      expect(emitted.last.payload['outcomeKind'], 'card_rework');
      expect(emitted.last.payload['succeeded'], isFalse);
      expect(emitted.last.payload['reviewComment'], 'Needs fix');
      // Review-session trajectory was excluded, so activatedSkills stays empty.
      expect(emitted.last.payload['activatedSkills'], isEmpty);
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
      final jobEngine = BackgroundJobEngine();
      final kanbanJobs = jobEngine.scopeFor('kanban');
      final actorManager = ActorSessionManager(
        repoLockRegistry: repoLocks,
        providerQueue: providerQueue,
        backgroundJobEngine: jobEngine,
      );
      final host = _MockSystemServiceHost(
        actorManager: actorManager,
        backgroundJobs: kanbanJobs,
        repoLockRegistry: repoLocks,
        providerQueue: providerQueue,
        processSignalDispatcher:
            ProcessSignalDispatcher(actorManager: actorManager),
      );

      final service = KanbanSystemService(customCardStore: store);
      addTearDown(() async {
        await service.dispose();
        await actorManager.dispose();
        await kanbanJobs.dispose();
        await jobEngine.dispose();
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

    test(
      'ServiceManifest exposes 6 direct + board_reorder discoverable + 7 legacyAliases, supports describe->call, and logs invokedViaAlias',
      () async {
        final botHome =
            initTempBotHome(personas: const <String>['implementer']).path;
        final repo = initTempJjRepo(
          initialFiles: const <String, String>{'README.md': '# manifest\n'},
          initialCommit: true,
        );
        final coordinator = BoardCoordinator(
          agentHomeDir: botHome,
          defaultTargetWorkspaceDir: repo.path,
          autoIntegrateOnDone: false,
          resolvePubOffline: false,
        );
        addTearDown(coordinator.dispose);

        final c1 = (await coordinator.createCard(
          cardId: 'card_1',
          title: 'First',
          assigneePersonaId: 'implementer',
        ))
            .value!;
        final c2 = (await coordinator.createCard(
          cardId: 'card_2',
          title: 'Second',
          assigneePersonaId: 'implementer',
        ))
            .value!;

        final config = KanbanSystemService.applyContributionToConfig(
          KernelBootstrapConfig(
            workspaceHostRoot: repo.path,
            agentHomeDir: botHome,
            personaId: 'implementer',
            sessionId: 'sess_manifest_7',
            enableStage3Team: true,
            runPhaseOverride: SessionRunPhase.task,
          ),
          boardCoordinatorProvider: () => coordinator,
        );
        final bootstrap = KernelBootstrap.create(config);
        addTearDown(bootstrap.dispose);
        final leadCtx = SyscallContext(
          pid: bootstrap.pcb.pid,
          capHandle: bootstrap.pcb.cspace.entries.first.handle,
          sessionId: 'sess_manifest_7',
        );

        // Segment 0 promotes 6 direct tools and omits board_reorder & legacyAliases.
        final toolNames = bootstrap.pcb.memory.systemSegment.pinned.tools
            .map((t) => t.name)
            .toSet();
        expect(
          toolNames,
          containsAll(<String>[
            'kanban_board_get',
            'kanban_board_list',
            'kanban_board_transition',
            'kanban_board_update',
            'kanban_dispatch_card',
            'kanban_task_stack',
          ]),
        );
        expect(toolNames.contains('kanban_board_reorder'), isFalse);
        expect(toolNames.contains('sys_board_reorder'), isFalse);
        expect(toolNames.contains('sys_board_get'), isFalse);

        // Discover board_reorder via sys_service_describe and invoke via sys_service_call.
        final describeRes = await bootstrap.syscallGate.invoke(
          leadCtx,
          SyscallRequest(
            name: kSysServiceDescribeName,
            args: const <String, dynamic>{
              'service': 'kanban',
              'command': 'board_reorder',
            },
          ),
        );
        expect(describeRes.ok, isTrue, reason: '${describeRes.error}');
        final cmdDetail =
            describeRes.value!['command'] as Map<String, dynamic>;
        expect(cmdDetail['name'], 'board_reorder');
        expect(cmdDetail['exposureTier'], 'discoverable');
        expect(cmdDetail['example'], isA<Map<String, dynamic>>());

        final reorderRes = await bootstrap.syscallGate.invoke(
          leadCtx,
          SyscallRequest(
            name: kSysServiceCallName,
            args: <String, dynamic>{
              'service': 'kanban',
              'command': 'board_reorder',
              'args': <String, dynamic>{
                'orderedCardIds': <String>[c2.cardId, c1.cardId],
              },
            },
          ),
        );
        expect(reorderRes.ok, isTrue, reason: '${reorderRes.error}');
        final reordered = (reorderRes.value!['cards'] as List<dynamic>)
            .cast<Map<String, dynamic>>();
        expect(
          reordered.map((c) => c['cardId']).toList(),
          equals(<String>[c2.cardId, c1.cardId]),
        );

        // Legacy alias sys_board_get works via ToolCallNormalizer and records invokedViaAlias in audit.
        final aliasReq = bootstrap.toolCallNormalizer!.normalize(
          sysBoardGetName,
          <String, dynamic>{'cardId': c1.cardId},
        );
        expect(aliasReq.invokedViaAlias, sysBoardGetName);
        final getRes = await bootstrap.syscallGate.invoke(leadCtx, aliasReq);
        expect(getRes.ok, isTrue, reason: '${getRes.error}');

        await bootstrap.auditLogger.flush();
        final auditFile = File(bootstrap.auditLogger.syscallsLogPath);
        final lines = auditFile
            .readAsLinesSync()
            .where((l) => l.trim().isNotEmpty)
            .map((l) => jsonDecode(l) as Map<String, dynamic>)
            .toList(growable: false);
        expect(
          lines.any(
            (r) =>
                r['syscallName'] == kSysServiceCallName &&
                r['serviceId'] == 'kanban' &&
                r['serviceCommand'] == 'board_get' &&
                r['invokedViaAlias'] == sysBoardGetName &&
                r['ok'] == true,
          ),
          isTrue,
          reason: 'Expected structured audit record with invokedViaAlias',
        );
      },
    );

    test(
      'applyContributionToConfig preserves existing co-mounted ServiceRegistry ([D-2212] §7.1)',
      () {
        final kanban = KanbanSystemService();
        final other = _CoMountedNotesService();
        final existingRegistry = ServiceRegistry(<SystemService>[other, kanban]);
        final base = KernelBootstrapConfig(
          workspaceHostRoot: tempDir.path,
          serviceRegistry: existingRegistry,
        );

        final merged = KanbanSystemService.applyContributionToConfig(
          base,
          boardCoordinatorProvider: () => null,
        );
        expect(identical(merged.serviceRegistry, existingRegistry), isTrue);
        expect(merged.appliedServiceIds, containsAll(<String>['kanban', 'notes']));
      },
    );

    test(
      'single-package extension: adding one command to derived Kanban ServiceManifest works end-to-end ([REQ-05.4])',
      () async {
        final baseService = KanbanSystemService();
        final baseManifest = baseService.manifest;
        final extendedService = _ExtendedKanbanService(
          baseService,
          ServiceManifest(
            serviceId: baseManifest.serviceId,
            version: baseManifest.version,
            displayName: baseManifest.displayName,
            description: baseManifest.description,
            whenToUse: baseManifest.whenToUse,
            rpcMethods: baseManifest.rpcMethods,
            rpcNotifications: baseManifest.rpcNotifications,
            ownedSessionKeyPrefixes: baseManifest.ownedSessionKeyPrefixes,
            ownedWorkspacePrefixes: baseManifest.ownedWorkspacePrefixes,
            botHomeReadOnlySubpaths: baseManifest.botHomeReadOnlySubpaths,
            botHomeWritableExceptions: baseManifest.botHomeWritableExceptions,
            usesServiceMaxStepsForOwnedWorkspaces:
                baseManifest.usesServiceMaxStepsForOwnedWorkspaces,
            commands: <ServiceCommandSpec>[
              ...baseManifest.commands,
              ServiceCommandSpec(
                name: 'board_ping',
                description: 'Read-only health probe added solely in package manifest.',
                inputSchema: const <String, dynamic>{
                  'type': 'object',
                  'properties': <String, dynamic>{},
                },
                example: const <String, dynamic>{},
                effect: ServiceCommandEffect.read,
                requiredRight: CapRight.read,
                exposureTier: ServiceExposureTier.discoverable,
                exposurePolicy: const SyscallExposurePolicy(
                  allowedInRing3: false,
                  allowedInConsultSession: false,
                  allowedInGroupChat: true,
                ),
                displayKind: 'read',
                formatDisplayTitle: (_) => 'Ping kanban service',
                handler: (_, _) async =>
                    const SyscallResult<Map<String, dynamic>>.success(
                  <String, dynamic>{'pong': true},
                ),
              ),
            ],
          ),
        );
        final registry = ServiceRegistry(<SystemService>[extendedService]);
        final config = registry.applyContributionsToConfig(
          KernelBootstrapConfig(
            workspaceHostRoot: tempDir.path,
            sessionId: 'sess_ext_ping',
          ),
          ServiceSessionCompilationContext(
            roots: ExecutionRoots(
              targetWorkspaceDir: tempDir.path,
              isTargetDerivedFromAgentHome: false,
            ),
            stage: 3,
            isGroupChatSession: false,
            isConsultSession: false,
          ),
        );
        final bootstrap = KernelBootstrap.create(config);
        addTearDown(bootstrap.dispose);
        final leadCtx = SyscallContext(
          pid: bootstrap.pcb.pid,
          capHandle: bootstrap.pcb.cspace.entries.first.handle,
          sessionId: 'sess_ext_ping',
        );

        final describeRes = await bootstrap.syscallGate.invoke(
          leadCtx,
          SyscallRequest(
            name: kSysServiceDescribeName,
            args: const <String, dynamic>{
              'service': 'kanban',
              'command': 'board_ping',
            },
          ),
        );
        expect(describeRes.ok, isTrue, reason: '${describeRes.error}');

        final callRes = await bootstrap.syscallGate.invoke(
          leadCtx,
          SyscallRequest(
            name: kSysServiceCallName,
            args: const <String, dynamic>{
              'service': 'kanban',
              'command': 'board_ping',
              'args': <String, dynamic>{},
            },
          ),
        );
        expect(callRes.ok, isTrue, reason: '${callRes.error}');
        expect(callRes.value!['pong'], isTrue);
      },
    );
  });
}

class _CoMountedNotesService implements SystemService {
  @override
  ServiceManifest get manifest => const ServiceManifest(
        serviceId: 'notes',
        version: '1.0.0',
        description: 'Co-mounted notes mock service.',
        whenToUse: 'Storing test notes.',
      );

  @override
  String get serviceId => 'notes';

  @override
  void onMount(SystemServiceHost host) {}

  @override
  void registerRpcRoutes(ServiceRpcRegistrar registrar) {}

  @override
  SessionLifecyclePolicy? resolveSessionPolicy(
    SessionKey sessionKey,
    ExecutionRoots roots,
  ) =>
      null;

  @override
  ServiceSessionContribution contributeToSession(
    ServiceSessionCompilationContext ctx,
  ) =>
      ServiceSessionContribution.empty;

  @override
  Map<String, dynamic> contributeStatus({ManagedActorSession? session}) =>
      const <String, dynamic>{};

  @override
  bool hasActiveBotHomeJobs(
    String previousAgentHomeDir, {
    String? activeWorkspaceCwd,
  }) =>
      false;

  @override
  Future<SyscallError?> onBeforeWorkspaceSwitch({
    required String newCwd,
    required String? newAgentHomeDir,
    required bool detachBotHome,
  }) async =>
      null;

  @override
  Future<void> dispose() async {}
}

class _ExtendedKanbanService implements SystemService {
  const _ExtendedKanbanService(this._delegate, this._manifest);

  final KanbanSystemService _delegate;
  final ServiceManifest _manifest;

  @override
  ServiceManifest get manifest => _manifest;

  @override
  String get serviceId => _manifest.serviceId;

  @override
  void onMount(SystemServiceHost host) => _delegate.onMount(host);

  @override
  void registerRpcRoutes(ServiceRpcRegistrar registrar) =>
      _delegate.registerRpcRoutes(registrar);

  @override
  SessionLifecyclePolicy? resolveSessionPolicy(
    SessionKey sessionKey,
    ExecutionRoots roots,
  ) =>
      _delegate.resolveSessionPolicy(sessionKey, roots);

  @override
  ServiceSessionContribution contributeToSession(
    ServiceSessionCompilationContext ctx,
  ) =>
      _delegate.contributeToSession(ctx);

  @override
  Map<String, dynamic> contributeStatus({ManagedActorSession? session}) =>
      _delegate.contributeStatus(session: session);

  @override
  Future<bool> hasActiveBotHomeJobs(
    String previousAgentHomeDir, {
    String? activeWorkspaceCwd,
  }) async =>
      await _delegate.hasActiveBotHomeJobs(
        previousAgentHomeDir,
        activeWorkspaceCwd: activeWorkspaceCwd,
      );

  @override
  Future<SyscallError?> onBeforeWorkspaceSwitch({
    required String newCwd,
    required String? newAgentHomeDir,
    required bool detachBotHome,
  }) =>
      _delegate.onBeforeWorkspaceSwitch(
        newCwd: newCwd,
        newAgentHomeDir: newAgentHomeDir,
        detachBotHome: detachBotHome,
      );

  @override
  Future<void> dispose() => _delegate.dispose();
}
