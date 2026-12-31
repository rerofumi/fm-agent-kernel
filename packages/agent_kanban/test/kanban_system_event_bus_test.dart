import 'dart:async';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kanban/agent_kanban.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/runtime_test_support.dart';

class _CapturingSystemServiceHost implements SystemServiceHost {
  _CapturingSystemServiceHost({
    required this.actorManager,
    required this.backgroundJobs,
    required this.repoLockRegistry,
    required this.providerQueue,
    required this.processSignalDispatcher,
    required this.eventBus,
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
  final SystemEventPort eventBus;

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

  final List<({String method, Map<String, dynamic> params})> notifications =
      <({String method, Map<String, dynamic> params})>[];

  @override
  ManagedActorSession requireActiveSession(Map<String, dynamic> params) =>
      throw UnimplementedError('not used');

  @override
  Future<ManagedActorSession> requireOrReloadManagedSession(
    Map<String, dynamic> params,
  ) =>
      throw UnimplementedError('not used');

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
      throw UnimplementedError('not used');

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
  void registerPersonaUsageGuard(PersonaUsageGuard guard) {}

  @override
  void registerTaskBoundRpcDelegate(TaskBoundRpcDelegate delegate) {}

  @override
  void registerGroupChatRpcDelegate(GroupChatRpcDelegate delegate) {}

  @override
  void registerApprovalInterceptor(ApprovalInterceptor interceptor) {}
}

void main() {
  group('KanbanSystemService SystemEventBus publishing ([D-2405])', () {
    late Directory botHome;
    late Directory repoDir;
    late SystemEventBus bus;
    late ScopedEventBus kanbanScope;
    late JjRepositoryLockRegistry repoLocks;
    late ProviderExecutionQueue providerQueue;
    late BackgroundJobEngine jobEngine;
    late ScopedBackgroundJobPort kanbanJobs;
    late ActorSessionManager actorManager;
    late _CapturingSystemServiceHost host;
    late KanbanSystemService service;

    setUp(() {
      botHome = initTempBotHome(personas: const <String>['implementer', 'reviewer']);
      repoDir = initTempJjRepo(
        initialFiles: const <String, String>{'README.md': '# bus\n'},
        initialCommit: true,
      );
      bus = SystemEventBus();
      kanbanScope = bus.scopeFor('kanban');
      repoLocks = JjRepositoryLockRegistry();
      providerQueue = ProviderExecutionQueue();
      jobEngine = BackgroundJobEngine();
      kanbanJobs = jobEngine.scopeFor('kanban');
      actorManager = ActorSessionManager(
        repoLockRegistry: repoLocks,
        providerQueue: providerQueue,
        eventBus: bus,
        backgroundJobEngine: jobEngine,
      );
      host = _CapturingSystemServiceHost(
        actorManager: actorManager,
        backgroundJobs: kanbanJobs,
        repoLockRegistry: repoLocks,
        providerQueue: providerQueue,
        processSignalDispatcher: ProcessSignalDispatcher(
          actorManager: actorManager,
        ),
        eventBus: kanbanScope,
      );
      service = KanbanSystemService();
      service.onMount(host);
    });

    tearDown(() async {
      await service.dispose();
      await bus.dispose();
      await actorManager.dispose();
      await kanbanJobs.dispose();
      await jobEngine.dispose();
    });

    test('all 17 BoardEventKind wireValues form valid kanban.* topics', () {
      expect(BoardEventKind.values, hasLength(17));
      for (final kind in BoardEventKind.values) {
        final topic = 'kanban.${kind.wireValue}';
        expect(
          SystemEventBus.topicPattern.hasMatch(topic),
          isTrue,
          reason: 'Topic "$topic" must match SystemEventBus.topicPattern',
        );
      }
    });

    test(
      'publishes kanban.* events with ACP notification compatibility and persistence-before-emit',
      () async {
        final received = <SystemEvent>[];
        final persistedOnEmit = <String, bool>{};
        final store = BoardCardStore(
          agentHomeDir: botHome.path,
          targetWorkspaceDir: repoDir.path,
        );
        final sub = bus.subscribe('kanban.*', (event) {
          received.add(event);
          if (event.topic == 'kanban.card_created' &&
              event.payload['cardId'] == 'card_bus_1') {
            final cardFile = File(
              p.join(store.cardsRootDir, 'card_bus_1', 'card.md'),
            );
            persistedOnEmit[event.topic] = cardFile.existsSync();
          }
        });
        addTearDown(sub.cancel);

        final coordinator = service.getOrCreateBoardCoordinator(
          agentHomeDir: botHome.path,
          targetWorkspaceDir: repoDir.path,
        );

        final created = await coordinator.createCard(
          cardId: 'card_bus_1',
          title: 'First card',
          assigneePersonaId: 'implementer',
          reviewerPersonaId: 'reviewer',
        );
        expect(created.ok, isTrue, reason: '${created.error}');

        final updated = await coordinator.updateCard(
          cardId: 'card_bus_1',
          title: 'First card updated',
        );
        expect(updated.ok, isTrue, reason: '${updated.error}');

        final second = await coordinator.createCard(
          cardId: 'card_bus_2',
          title: 'Second card',
          assigneePersonaId: 'implementer',
        );
        expect(second.ok, isTrue, reason: '${second.error}');

        final reordered = await coordinator.reorderCards(
          orderedCardIds: const <String>['card_bus_2', 'card_bus_1'],
        );
        expect(reordered.ok, isTrue, reason: '${reordered.error}');

        final transitioned = await coordinator.transitionCard(
          cardId: 'card_bus_1',
          toState: BoardCardState.ready,
          actorType: BoardActorType.human,
          comment: 'Ready for work',
        );
        expect(transitioned.ok, isTrue, reason: '${transitioned.error}');

        // Allow broadcast stream microtasks to deliver all BoardEvents.
        await Future<void>.delayed(Duration.zero);

        final topics = received.map((e) => e.topic).toList(growable: false);
        expect(
          topics,
          containsAllInOrder(<String>[
            'kanban.card_created',
            'kanban.card_updated',
            'kanban.card_created',
            'kanban.cards_reordered',
            'kanban.card_transitioned',
          ]),
        );

        for (final event in received) {
          expect(event.sourceServiceId, 'kanban');
          expect(event.payload['kind'], isA<String>());
          expect(event.topic, 'kanban.${event.payload['kind']}');
          expect(event.toJson()['sourceServiceId'], 'kanban');
        }

        // Transition event carries state and message populated by _forwardBoardEvent.
        final transitionEvent =
            received.lastWhere((e) => e.topic == 'kanban.card_transitioned');
        expect(transitionEvent.payload['cardId'], 'card_bus_1');
        expect(transitionEvent.payload['state'], 'ready');
        expect(transitionEvent.payload['message'], 'Ready for work');

        // Persistence-before-emit: card_bus_1 was already on disk when event fired.
        expect(persistedOnEmit['kanban.card_created'], isTrue);

        // ACP notification compatibility: every boardEvent notification matches.
        final acpBoardNotifications = host.notifications
            .where((n) => n.method == KanbanRpcNotifications.boardEvent)
            .toList(growable: false);
        expect(acpBoardNotifications, hasLength(received.length));
        for (var i = 0; i < received.length; i++) {
          expect(
            acpBoardNotifications[i].params['kind'],
            received[i].payload['kind'],
          );
          expect(
            acpBoardNotifications[i].params['cardId'],
            received[i].payload['cardId'],
          );
        }
      },
    );

    test(
      'suppresses kanban.* and ACP notifications after dispose()',
      () async {
        final received = <SystemEvent>[];
        final sub = bus.subscribe('kanban.*', received.add);
        addTearDown(sub.cancel);

        final coordinator = service.getOrCreateBoardCoordinator(
          agentHomeDir: botHome.path,
          targetWorkspaceDir: repoDir.path,
        );
        final c1 = await coordinator.createCard(
          cardId: 'card_before_dispose',
          title: 'Before dispose',
        );
        expect(c1.ok, isTrue);
        await Future<void>.delayed(Duration.zero);
        expect(received, hasLength(1));

        await service.dispose();
        final notifCountAfterDispose = host.notifications.length;

        // Coordinator is disposed by service.dispose(); also verify host disposed guard
        // on a fresh event bus subscription.
        kanbanScope.dispose();
        final c2 = await coordinator.createCard(
          cardId: 'card_after_dispose',
          title: 'After dispose',
        );
        await Future<void>.delayed(Duration.zero);
        // Even if coordinator allows/rejects, no extra kanban.* event or ACP notification is emitted.
        expect(c2.ok || !c2.ok, isTrue);
        expect(received, hasLength(1));
        expect(host.notifications, hasLength(notifCountAfterDispose));
      },
    );

    test(
      'works without observer mounted and tolerates disposed eventBus scope',
      () async {
        final received = <SystemEvent>[];
        final sub = bus.subscribe('kanban.*', received.add);
        addTearDown(sub.cancel);

        final coordinator = service.getOrCreateBoardCoordinator(
          agentHomeDir: botHome.path,
          targetWorkspaceDir: repoDir.path,
        );

        kanbanScope.dispose();
        final created = await coordinator.createCard(
          cardId: 'card_no_observer',
          title: 'No observer mounted',
        );
        expect(created.ok, isTrue, reason: '${created.error}');
        await Future<void>.delayed(Duration.zero);

        // ACP notification still delivered; bus event is suppressed by disposed scope.
        expect(
          host.notifications.where(
            (n) =>
                n.method == KanbanRpcNotifications.boardEvent &&
                n.params['cardId'] == 'card_no_observer',
          ),
          hasLength(1),
        );
        expect(received, isEmpty);
      },
    );

    test(
      'publishes kanban.learning_confirmed on review->done and rework after persistence, excluding review sessions, without growth mounted ([D-2505])',
      () async {
        final learningEvents = <SystemEvent>[];
        final persistedStateOnEmit = <String>[];
        final store = BoardCardStore(
          agentHomeDir: botHome.path,
          targetWorkspaceDir: repoDir.path,
        );
        var asyncReactionCompleted = false;
        final sub = bus.subscribe('kanban.learning_confirmed', (event) {
          learningEvents.add(event);
          final loaded = File(
            p.join(store.cardsRootDir, event.payload['cardId'] as String, 'card.md'),
          ).readAsStringSync();
          persistedStateOnEmit.add(loaded);
          kanbanJobs.trackTask(
            Future<void>.delayed(Duration.zero).then((_) {
              asyncReactionCompleted = true;
            }),
          );
        });
        addTearDown(sub.cancel);

        final coordinator = service.getOrCreateBoardCoordinator(
          agentHomeDir: botHome.path,
          targetWorkspaceDir: repoDir.path,
        );

        final created = await coordinator.createCard(
          cardId: 'card_lrn_done',
          title: 'Learning done card',
          acceptanceCriteria: 'Feature works',
          assigneePersonaId: 'implementer',
          reviewerPersonaId: 'reviewer',
          initialState: BoardCardState.ready,
        );
        expect(created.ok, isTrue, reason: '${created.error}');
        expect(
          (await coordinator.transitionCard(
            cardId: 'card_lrn_done',
            toState: BoardCardState.inProgress,
            actorType: BoardActorType.bot,
            actorPersonaId: 'implementer',
          ))
              .ok,
          isTrue,
        );
        coordinator.recordCardTurnTrajectory(
          CardTurnTrajectoryRecord(
            cardId: 'card_lrn_done',
            personaId: 'implementer',
            isReviewSession: false,
            sessionId: 'sess_impl_1',
            turnIndex: 1,
            userInput: 'Implement feature',
            finalResponse: 'Implemented cleanly',
            succeeded: true,
            suspended: false,
            activatedSkills: const <ActivatedSkillRecord>[
              ActivatedSkillRecord(
                name: 'skill-a',
                version: 1,
                sha256: 'sha-a',
                maturity: SkillMaturity.tentative,
                scope: SkillScope.persona,
                activatedAtUtc: '2026-12-21T00:00:00.000Z',
              ),
            ],
            editedFiles: const <String>['lib/a.dart'],
            jjDiffStat: 'lib/a.dart | 2 ++',
          ),
        );
        coordinator.recordCardTurnTrajectory(
          CardTurnTrajectoryRecord(
            cardId: 'card_lrn_done',
            personaId: 'reviewer',
            isReviewSession: true,
            sessionId: 'sess_rev_1',
            turnIndex: 2,
            userInput: 'Review feature',
            finalResponse: 'Looks good',
            succeeded: true,
            suspended: false,
            activatedSkills: const <ActivatedSkillRecord>[
              ActivatedSkillRecord(
                name: 'review-only-skill',
                version: 1,
                sha256: 'sha-r',
                maturity: SkillMaturity.verified,
                scope: SkillScope.persona,
                activatedAtUtc: '2026-12-21T00:01:00.000Z',
              ),
            ],
          ),
        );
        expect(
          (await coordinator.transitionCard(
            cardId: 'card_lrn_done',
            toState: BoardCardState.review,
            actorType: BoardActorType.bot,
            actorPersonaId: 'implementer',
          ))
              .ok,
          isTrue,
        );
        expect(learningEvents, isEmpty);

        final approved = await coordinator.transitionCard(
          cardId: 'card_lrn_done',
          toState: BoardCardState.done,
          actorType: BoardActorType.bot,
          actorPersonaId: 'reviewer',
          comment: 'LGTM',
        );
        expect(approved.ok, isTrue, reason: '${approved.error}');
        expect(asyncReactionCompleted, isTrue);
        expect(learningEvents, hasLength(1));

        final doneEvt = learningEvents.single;
        expect(doneEvt.sourceServiceId, 'kanban');
        expect(doneEvt.payload['agentHomeDir'], p.normalize(p.absolute(botHome.path)));
        expect(doneEvt.payload['cardId'], 'card_lrn_done');
        expect(doneEvt.payload['cardTitle'], 'Learning done card');
        expect(doneEvt.payload['acceptanceCriteria'], 'Feature works');
        expect(doneEvt.payload['personaId'], 'implementer');
        expect(doneEvt.payload['originSessionId'], 'card:card_lrn_done');
        expect(doneEvt.payload['outcomeKind'], 'card_done');
        expect(doneEvt.payload['succeeded'], isTrue);
        expect(doneEvt.payload['reviewComment'], 'LGTM');
        expect(doneEvt.payload['firstTurnIndex'], 1);
        expect(doneEvt.payload['lastTurnIndex'], 1);
        expect(doneEvt.payload['finalResponseSummary'], 'Implemented cleanly');
        expect(doneEvt.payload['editedFiles'], equals(<String>['lib/a.dart']));
        expect(doneEvt.payload['jjDiffStat'], 'lib/a.dart | 2 ++');
        final doneSkills = (doneEvt.payload['activatedSkills'] as List<dynamic>)
            .cast<Map<String, dynamic>>();
        expect(doneSkills, hasLength(1));
        expect(doneSkills.single['name'], 'skill-a');
        expect(doneSkills.single['maturity'], 'tentative');
        expect(persistedStateOnEmit.single, contains('state: done'));

        // Rework transition publishes outcomeKind: 'card_rework' with reviewComment.
        final c2 = await coordinator.createCard(
          cardId: 'card_lrn_rework',
          title: 'Learning rework card',
          assigneePersonaId: 'implementer',
          reviewerPersonaId: 'reviewer',
          initialState: BoardCardState.ready,
        );
        expect(c2.ok, isTrue, reason: '${c2.error}');
        expect(
          (await coordinator.transitionCard(
            cardId: 'card_lrn_rework',
            toState: BoardCardState.inProgress,
            actorType: BoardActorType.bot,
            actorPersonaId: 'implementer',
          ))
              .ok,
          isTrue,
        );
        expect(
          (await coordinator.transitionCard(
            cardId: 'card_lrn_rework',
            toState: BoardCardState.review,
            actorType: BoardActorType.bot,
            actorPersonaId: 'implementer',
          ))
              .ok,
          isTrue,
        );
        final reworkRes = await coordinator.transitionCard(
          cardId: 'card_lrn_rework',
          toState: BoardCardState.inProgress,
          actorType: BoardActorType.bot,
          actorPersonaId: 'reviewer',
          comment: 'Fix edge case',
        );
        expect(reworkRes.ok, isTrue, reason: '${reworkRes.error}');
        expect(learningEvents, hasLength(2));
        final reworkEvt = learningEvents.last;
        expect(reworkEvt.payload['cardId'], 'card_lrn_rework');
        expect(reworkEvt.payload['outcomeKind'], 'card_rework');
        expect(reworkEvt.payload['succeeded'], isFalse);
        expect(reworkEvt.payload['reviewComment'], 'Fix edge case');
        expect(persistedStateOnEmit.last, contains('state: in_progress'));
      },
    );
  });
}
