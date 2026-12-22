import 'dart:async';

import 'package:path/path.dart' as p;

import '../chat/chat_notification_bridge.dart';
import '../core_deps.dart';
import '../domain/board_card.dart';
import '../integration/audited_approval_executor.dart';
import '../integration/board_mainline_integrator.dart';
import '../integration/plan_status_mainline_finalizer.dart';
import '../learning/board_learning_hooks.dart';
import '../runner/board_event_bus_runner.dart';
import '../store/board_card_store.dart';
import 'board_transition_pipeline.dart';
import 'stacked_task_manager.dart';
import 'workspace_task_ledger.dart';

export '../integration/audited_approval_executor.dart';
export '../integration/board_mainline_integrator.dart';
export '../integration/plan_status_mainline_finalizer.dart';
export '../learning/board_learning_hooks.dart';
export '../runner/board_event_bus_runner.dart';
export 'board_transition_pipeline.dart';
export 'workspace_task_ledger.dart';

/// Result returned by [BoardCoordinator.dispatchCard] ([D-2102]).
class BoardCardDispatchOutcome {
  const BoardCardDispatchOutcome({
    required this.card,
    required this.dispatched,
    required this.alreadyActive,
  });

  final BoardCard card;
  final bool dispatched;
  final bool alreadyActive;
}

/// Result returned by [BoardCoordinator.squashPlanCommits] ([D-1815]).
class PlanSquashExecutionResult {
  const PlanSquashExecutionResult({
    required this.planDir,
    required this.squashedChangeId,
    required this.squashedCommitId,
    required this.squashedCardIds,
    required this.opId,
    required this.statusMdUpdated,
    required this.updatedCards,
  });

  final String planDir;
  final String squashedChangeId;
  final String squashedCommitId;
  final List<String> squashedCardIds;
  final String opId;
  final bool statusMdUpdated;
  final List<BoardCard> updatedCards;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'planDir': planDir,
        'squashedChangeId': squashedChangeId,
        'squashedCommitId': squashedCommitId,
        'squashedCardIds': List<String>.from(squashedCardIds),
        'opId': opId,
        'statusMdUpdated': statusMdUpdated,
      };
}

/// Daemon-wide registry sharing a single [BoardCoordinator] per Bot Home (Mode B/C)
/// or per target repository (Mode A) across all sessions ([D-905] §4.1).
class BoardCoordinatorRegistry {
  BoardCoordinatorRegistry({
    JjRepositoryLockRegistry? repoLockRegistry,
    this.jjExecutable = 'jj',
    SecretRedactor? redactor,
    DateTime Function()? clock,
  })  : repoLockRegistry = repoLockRegistry ?? JjRepositoryLockRegistry(),
        redactor = redactor ?? SecretRedactor(),
        _clock = clock ?? DateTime.now;

  final JjRepositoryLockRegistry repoLockRegistry;
  final String jjExecutable;
  final SecretRedactor redactor;
  final DateTime Function() _clock;

  final WorkspaceScopedRegistry<BoardCoordinator> _registry =
      WorkspaceScopedRegistry<BoardCoordinator>();

  /// Computes the canonical scope key (`bot:<agentHomeDir>` in Mode B/C,
  /// `mode_a:<targetWorkspaceDir>` in Mode A) so Mode A and Mode B/C coordinators
  /// never collide when the same directory is opened in Mode A before attaching
  /// it as a Bot Home.
  static String scopeKey({
    String? agentHomeDir,
    required String targetWorkspaceDir,
  }) {
    final hasBotHome = agentHomeDir != null && agentHomeDir.trim().isNotEmpty;
    final raw = hasBotHome ? agentHomeDir.trim() : targetWorkspaceDir.trim();
    return WorkspaceScopedRegistry.scopedKey(
      raw,
      prefix: hasBotHome ? 'bot' : 'mode_a',
    );
  }

  /// Returns the shared [BoardCoordinator] for the scope, creating one if absent.
  BoardCoordinator getOrCreate({
    String? agentHomeDir,
    required String targetWorkspaceDir,
    JjDriver? primaryJjDriver,
    ActorSessionManager? actorSessionManager,
    BoardLearningEventPublisher? onLearningEvent,
    void Function(TeamEvent event)? onTeamEvent,
    void Function(ChatTimelineEntry entry)? onChatNotification,
    bool resolvePubOffline = true,
    bool autoIntegrateOnDone = true,
    bool autoArchiveOnIntegrated = true,
  }) {
    final key = scopeKey(
      agentHomeDir: agentHomeDir,
      targetWorkspaceDir: targetWorkspaceDir,
    );
    return _registry.getOrCreate(
      key,
      () => BoardCoordinator(
        agentHomeDir: (agentHomeDir != null && agentHomeDir.trim().isNotEmpty)
            ? p.normalize(p.absolute(agentHomeDir.trim()))
            : null,
        defaultTargetWorkspaceDir: p.normalize(p.absolute(targetWorkspaceDir)),
        repoLockRegistry: repoLockRegistry,
        primaryJjDriver: primaryJjDriver,
        actorSessionManager: actorSessionManager,
        onLearningEvent: onLearningEvent,
        onTeamEvent: onTeamEvent,
        onChatNotification: onChatNotification,
        jjExecutable: jjExecutable,
        redactor: redactor,
        clock: _clock,
        resolvePubOffline: resolvePubOffline,
        autoIntegrateOnDone: autoIntegrateOnDone,
        autoArchiveOnIntegrated: autoArchiveOnIntegrated,
      ),
      onAccess: (coordinator) => coordinator.attachRuntime(
        actorSessionManager: actorSessionManager,
        onLearningEvent: onLearningEvent,
        onTeamEvent: onTeamEvent,
        onChatNotification: onChatNotification,
      ),
    );
  }

  /// Returns an existing [BoardCoordinator] for the scope, or `null` if not registered.
  BoardCoordinator? getExisting({
    String? agentHomeDir,
    required String targetWorkspaceDir,
  }) {
    final key = scopeKey(
      agentHomeDir: agentHomeDir,
      targetWorkspaceDir: targetWorkspaceDir,
    );
    return _registry.getExisting(key);
  }

  /// All registered coordinators in this daemon.
  List<BoardCoordinator> get allCoordinators => _registry.values;

  /// Disposes all registered coordinators without deleting persisted card workspaces.
  Future<void> disposeAll() =>
      _registry.disposeAll((coordinator) => coordinator.dispose());
}

/// Session-spanning persistent Kanban board coordinator facade ([D-905], [D-906], [D-908], [D-1312]).
///
/// Delegates Level 1 mutex-guarded ledger & DAG persistence to [ledger],
/// asynchronous `BoardEventBus` dispatch & card execution to [eventBus],
/// and deferred trajectory / retrospective learning to [learningHooks].
class BoardCoordinator {
  BoardCoordinator({
    this.agentHomeDir,
    required String defaultTargetWorkspaceDir,
    BoardCardStore? store,
    JjRepositoryLockRegistry? repoLockRegistry,
    JjDriver? primaryJjDriver,
    ActorSessionManager? actorSessionManager,
    BoardLearningEventPublisher? onLearningEvent,
    this.onTeamEvent,
    void Function(ChatTimelineEntry entry)? onChatNotification,
    this.jjExecutable = 'jj',
    SecretRedactor? redactor,
    DateTime Function()? clock,
    this.resolvePubOffline = true,
    bool? autoIntegrateOnDone,
    bool? autoArchiveOnIntegrated,
    this.onTransitionCommitted,
  })  : repoLockRegistry = repoLockRegistry ?? JjRepositoryLockRegistry(),
        _actorSessionManager = actorSessionManager,
        clock = clock ?? DateTime.now,
        store = store ??
            BoardCardStore(
              agentHomeDir:
                  (agentHomeDir != null && agentHomeDir.trim().isNotEmpty)
                      ? p.normalize(p.absolute(agentHomeDir.trim()))
                      : null,
              targetWorkspaceDir:
                  p.normalize(p.absolute(defaultTargetWorkspaceDir)),
              redactor: redactor,
              clock: clock,
            ) {
    this.autoIntegrateOnDone = autoIntegrateOnDone ?? this.store.isBotMode;
    this.autoArchiveOnIntegrated = autoArchiveOnIntegrated ?? true;
    final initialTarget = p.normalize(p.absolute(defaultTargetWorkspaceDir));
    ledger = WorkspaceTaskLedger(
      agentHomeDir: agentHomeDir,
      defaultTargetWorkspaceDir: initialTarget,
      store: this.store,
      repoLockRegistry: this.repoLockRegistry,
      jjExecutable: jjExecutable,
      clock: this.clock,
      resolvePubOffline: resolvePubOffline,
      onEmitEvent: _emitEvent,
      primaryJjDriver: primaryJjDriver,
      autoIntegrateOnDone: this.autoIntegrateOnDone,
      autoArchiveOnIntegrated: this.autoArchiveOnIntegrated,
    );
    eventBus = BoardEventBusRunner(
      coordinator: this,
      ledger: ledger,
      actorSessionManagerProvider: () => _actorSessionManager,
      isDisposed: () => _disposed,
      onEmitEvent: _emitEvent,
    );
    ledger.isCardActiveProbe = eventBus.isCardActive;
    finalizer = PlanStatusMainlineFinalizer(clock: this.clock);
    integrator = BoardMainlineIntegrator(
      ledger: ledger,
      finalizer: finalizer,
      isDisposed: () => _disposed,
      autoArchiveEnabled: () => this.autoArchiveOnIntegrated,
      onEmitEvent: _emitEvent,
      onAutoDispatchPromotedCard: (promotedId) {
        if (!_disposed && _actorSessionManager != null) {
          enqueueAutoDispatch(promotedId);
        }
      },
    );
    chatNotificationBridge = ChatNotificationBridge(
      isBotMode: this.store.isBotMode,
      stateRootDirProvider: (card) =>
          (agentHomeDir != null && agentHomeDir!.trim().isNotEmpty)
              ? agentHomeDir!
              : (card.targetWorkspaceDir.trim().isNotEmpty
                  ? card.targetWorkspaceDir
                  : ledger.defaultTargetWorkspaceDir),
      redactor: redactor ?? this.store.redactor,
      clock: this.clock,
      onNotificationAppended: onChatNotification,
    );
    ledger.onCardStateChanged = chatNotificationBridge.onCardStateChanged;
    learningHooks = BoardLearningHooks(
      isBotMode: this.store.isBotMode,
      agentHomeDir: agentHomeDir,
      onLearningEvent: onLearningEvent,
      isDisposed: () => _disposed,
    );
    approvalExecutor = AuditedApprovalExecutor(clock: this.clock);
    transitionPipeline = BoardTransitionPipeline(
      <BoardTransitionSubscriber>[
        LearningTransitionSubscriber(learningHooks: learningHooks),
        CallbackTransitionSubscriber(
          callbackProvider: () => onTransitionCommitted,
        ),
        MainlineIntegrationTransitionSubscriber(
          integrator: integrator,
          autoIntegrateEnabled: () => this.autoIntegrateOnDone,
          isDisposed: () => _disposed,
        ),
        AutoDispatchTransitionSubscriber(
          hasActorSessionManager: () => _actorSessionManager != null,
          enqueueAutoDispatch: enqueueAutoDispatch,
          enqueueReviewDispatch: (cardId) =>
              unawaited(eventBus.enqueueReviewDispatch(cardId)),
          isCardReviewActive: eventBus.isCardReviewActive,
          isCardQueued: eventBus.isCardQueued,
        ),
      ],
    );
  }

  /// Default continuation prompt automatically supplied when resuming a
  /// `STEP_LIMIT_REACHED` (or `continueRun: true`) card with empty answer text ([D-1508]).
  static const String defaultContinuationPrompt =
      '前回の作業状態（ワークスペース内の変更とこれまでの調査・実行履歴）を引き継ぎ、残りの作業をそのまま継続して完了させてください。';

  /// Bot Home root when operating in Mode B/C, or `null` in Mode A.
  final String? agentHomeDir;

  /// Current default target repository directory for new cards when `targetWorkspaceDir` is omitted ([D-1409]).
  String get defaultTargetWorkspaceDir => ledger.defaultTargetWorkspaceDir;

  /// Dynamically updates [defaultTargetWorkspaceDir] to a validated `.jj` repository
  /// without interrupting existing or active cards ([D-1409]).
  Future<SyscallResult<String>> updateDefaultTargetWorkspaceDir(
    String newDir,
  ) =>
      ledger.updateDefaultTargetWorkspaceDir(newDir);

  /// Persistent atomic store (`card.md` in Mode B/C, `.agent_os/kanban/cards/<id>.json` in Mode A).
  final BoardCardStore store;

  /// Daemon-shared `.jj/repo` lock registry.
  final JjRepositoryLockRegistry repoLockRegistry;

  /// `jj` CLI executable name/path.
  final String jjExecutable;

  /// Injectable clock for deterministic timestamps.
  final DateTime Function() clock;

  /// Whether newly created card workspaces run `dart pub get --offline` safely when `pubspec.yaml` exists.
  final bool resolvePubOffline;

  /// Whether `transitionCard(toState: done)` automatically triggers asynchronous mainline integration ([D-1809]).
  late final bool autoIntegrateOnDone;

  /// Whether completed cards meeting all 6 conditions automatically archive `ws-card-*` ([D-1816]).
  late final bool autoArchiveOnIntegrated;

  /// Optional hook invoked AFTER `_cardMutex` is released when a transition commits.
  BoardTransitionCommittedCallback? onTransitionCommitted;

  /// Optional observer invoked whenever a [TeamEvent] is emitted.
  void Function(TeamEvent event)? onTeamEvent;

  /// Level 1 mutex-guarded single-SSOT ledger & Stacked Changes DAG ([D-1323]).
  late final WorkspaceTaskLedger ledger;

  /// Asynchronous `BoardEventBus` dispatch queue & autonomous execution runner ([D-1312]).
  late final BoardEventBusRunner eventBus;

  /// Deterministic `Kind: acceptance` plan status & index finalizer ([D-1814]).
  late final PlanStatusMainlineFinalizer finalizer;

  /// Asynchronous per-repository priority FIFO mainline integration orchestrator ([D-1809]).
  late final BoardMainlineIntegrator integrator;

  /// Bridge persisting `task_notification` chat timeline entries on card state changes ([D-1406]).
  late final ChatNotificationBridge chatNotificationBridge;

  /// Deferred trajectory accumulator & confirmed-transition learning hooks ([D-1312]).
  late final BoardLearningHooks learningHooks;

  /// Ordered post-commit transition subscriber pipeline ([D-1915]).
  late final BoardTransitionPipeline transitionPipeline;

  /// Single template executor for Ring 2 approval-gated audited operations ([D-1915]).
  late final AuditedApprovalExecutor approvalExecutor;

  ActorSessionManager? _actorSessionManager;

  final StreamController<BoardEvent> _eventController =
      StreamController<BoardEvent>.broadcast();
  final StreamController<TeamEvent> _teamEventController =
      StreamController<TeamEvent>.broadcast();

  bool _disposed = false;

  /// Shared `StackedTaskManager` facade backed directly by [ledger] with `persistWorkspacesOnDispose: true` ([D-1323]).
  StackedTaskManager get stackedTaskManager => ledger.stackedTaskManager;

  /// Attached [ActorSessionManager] driving autonomous `card:*` runs, if any.
  ActorSessionManager? get actorSessionManager => _actorSessionManager;

  /// Effective [BoardLearningEventPublisher] for confirmed `done`/`rework` learning events ([D-2505]).
  BoardLearningEventPublisher? get onLearningEvent =>
      learningHooks.onLearningEvent;

  /// Attaches or updates runtime orchestration collaborators after construction.
  void attachRuntime({
    ActorSessionManager? actorSessionManager,
    BoardLearningEventPublisher? onLearningEvent,
    void Function(TeamEvent event)? onTeamEvent,
    void Function(ChatTimelineEntry entry)? onChatNotification,
  }) {
    if (actorSessionManager != null) {
      _actorSessionManager = actorSessionManager;
    }
    if (onLearningEvent != null) {
      learningHooks.onLearningEvent = onLearningEvent;
    }
    if (onTeamEvent != null) {
      this.onTeamEvent = onTeamEvent;
    }
    if (onChatNotification != null) {
      chatNotificationBridge.onNotificationAppended = onChatNotification;
    }
  }

  /// Whether this board runs in Bot Mode (Mode B/C, `card.md`) vs Mode A (`.json`).
  bool get isBotMode => store.isBotMode;

  /// Whether [restoreAndReconcile] has been executed at least once.
  bool get isRestored => ledger.isRestored;

  /// Ordered broadcast stream of board lifecycle events.
  Stream<BoardEvent> get events => _eventController.stream;

  /// Broadcast stream of inter-persona team collaboration events.
  Stream<TeamEvent> get teamEvents => _teamEventController.stream;

  /// Broadcast stream of persisted chat task notification entries ([D-1406]).
  Stream<ChatTimelineEntry> get chatNotifications =>
      chatNotificationBridge.notifications;

  /// Number of card implementation or review runs currently executing (`TA-P4-05`).
  int get activeCardRunCount => eventBus.activeCardRunCount;

  /// Number of queued `BoardEventBus` tasks waiting to start (`TA-P4-05`).
  int get queuedCardEventCount => eventBus.queuedCardEventCount;

  /// Unmodifiable set of card IDs currently executing on the board event bus ([D-1511]).
  Set<String> get activeCardIds => eventBus.activeCardIds;

  /// Unmodifiable set of card IDs currently undergoing automated review ([D-1511]).
  Set<String> get activeReviewCardIds => eventBus.activeReviewCardIds;

  /// Returns `true` when [cardId] has an active implementation, review, or resume run ([D-1508], [D-1511]).
  bool isCardRunActive(String cardId) => eventBus.isCardActive(cardId);

  /// Returns `true` when [cardId] has an active automated review run ([D-1511]).
  bool isCardReviewActive(String cardId) => eventBus.isCardReviewActive(cardId);

  /// Returns `true` when [cardId] has an active implementation run ([D-1511]).
  bool isCardImplementationActive(String cardId) =>
      eventBus.isCardImplementationActive(cardId);

  /// Number of repositories currently executing asynchronous mainline integration ([D-1809]).
  int get integratingCardCount => integrator.activeCount;

  /// Number of cards queued for asynchronous mainline integration ([D-1809]).
  int get queuedIntegrationCount => integrator.queuedCount;

  /// `true` when zero card runs and zero mainline integrations are active or queued (`TA-P4-05`, [D-1809]).
  bool get isIdle => eventBus.isIdle && integrator.isIdle;

  /// Compact status map exposed in `_fm_agent_os/status` (`TA-P4-05`, [D-1511], [D-1809]).
  Map<String, dynamic> statusSummary() => <String, dynamic>{
        ...eventBus.statusSummary(),
        'isIdle': isIdle,
        'integratorIdle': integrator.isIdle,
        'integratingCardCount': integrator.activeCount,
        'queuedIntegrationCount': integrator.queuedCount,
      };

  /// Emits a [TeamEvent] to both [teamEvents] stream subscribers and [onTeamEvent].
  void emitTeamEvent(TeamEvent event) {
    if (!_disposed && !_teamEventController.isClosed) {
      _teamEventController.add(event);
    }
    onTeamEvent?.call(event);
  }

  /// Deterministically waits until all active card runs, chained auto-reviews,
  /// queued `BoardEventBus` events, asynchronous mainline integrations (plus
  /// chained dependency promotions), and chat notifications settle (`isIdle == true`;
  /// `TA-P4-05`, [D-1809]).
  Future<void> waitForIdle({Duration? timeout}) async {
    final stopwatch = timeout != null ? (Stopwatch()..start()) : null;
    Duration? remainingTimeout() {
      if (timeout == null || stopwatch == null) {
        return null;
      }
      final rem = timeout - stopwatch.elapsed;
      if (rem <= Duration.zero) {
        throw TimeoutException(
          'Timed out waiting for BoardCoordinator to become idle.',
          timeout,
        );
      }
      return rem;
    }

    while (!isIdle) {
      if (!eventBus.isIdle) {
        await eventBus.waitForIdle(timeout: remainingTimeout());
      }
      if (!integrator.isIdle) {
        await integrator.waitForIdle(timeout: remainingTimeout());
      }
      await Future<void>.delayed(Duration.zero);
    }

    final rem = remainingTimeout();
    final notifFuture = chatNotificationBridge.waitForIdle();
    if (rem != null) {
      await notifFuture.timeout(rem);
    } else {
      await notifFuture;
    }
  }

  /// Records a completed `card:*` session turn trajectory while deferring telemetry &
  /// retrospective jobs until board transition confirmation (`[D-911]` §3.1).
  void recordCardTurnTrajectory(CardTurnTrajectoryRecord record) =>
      learningHooks.recordCardTurnTrajectory(record);

  /// Unmodifiable snapshot of all in-memory cards.
  List<BoardCard> get cards => ledger.cards;

  /// Looks up a card in memory by [cardId].
  BoardCard? getCard(String cardId) => ledger.getCard(cardId);

  /// Returns the cached [JjDriver] for [identity], sharing [repoLockRegistry]'s mutex.
  JjDriver jjDriverForRepo(JjRepositoryIdentity identity) =>
      ledger.jjDriverForRepo(identity);

  /// Resolves the [JjDriver] backing [card.targetWorkspaceDir], or `null` if unavailable.
  JjDriver? jjDriverForCard(BoardCard card) => ledger.jjDriverForCard(card);

  /// Creates a new persistent [BoardCard] and its isolated `ws-card-<cardId>` workspace
  /// without advancing the main repository's `@` ([D-905] §4.2).
  Future<SyscallResult<BoardCard>> createCard({
    String? cardId,
    required String title,
    String description = '',
    String acceptanceCriteria = '',
    String? parentTaskId,
    String? targetWorkspaceDir,
    String? baseChangeId,
    String? assigneePersonaId,
    String? reviewerPersonaId,
    String? assignedModel,
    String? assignedReasoningEffort,
    BoardCardState? initialState,
    bool autoStart = false,
    int maxReworks = BoardCard.defaultMaxReworks,
    int maxReplans = BoardCard.defaultMaxReplans,
    CardBudget budget = const CardBudget(),
    int? sortOrder,
    String? position,
    String? originChatContextId,
    String? originPersonaId,
    String? decomposedFromCardId,
    List<String> dependsOnCardIds = const <String>[],
    BoardActorType actorType = BoardActorType.human,
    String? actorId,
    String dartExecutable = 'dart',
    Map<String, String>? pubGetEnvironment,
  }) async {
    final res = await ledger.createCard(
      cardId: cardId,
      title: title,
      description: description,
      acceptanceCriteria: acceptanceCriteria,
      parentTaskId: parentTaskId,
      targetWorkspaceDir: targetWorkspaceDir,
      baseChangeId: baseChangeId,
      assigneePersonaId: assigneePersonaId,
      reviewerPersonaId: reviewerPersonaId,
      assignedModel: assignedModel,
      assignedReasoningEffort: assignedReasoningEffort,
      initialState: initialState,
      autoStart: autoStart,
      maxReworks: maxReworks,
      maxReplans: maxReplans,
      budget: budget,
      sortOrder: sortOrder,
      position: position,
      originChatContextId: originChatContextId,
      originPersonaId: originPersonaId,
      decomposedFromCardId: decomposedFromCardId,
      dependsOnCardIds: dependsOnCardIds,
      actorType: actorType,
      actorId: actorId,
      dartExecutable: dartExecutable,
      pubGetEnvironment: pubGetEnvironment,
    );

    if (res.ok &&
        autoStart &&
        res.value!.state == BoardCardState.ready &&
        res.value!.assigneePersonaId != null &&
        _actorSessionManager != null) {
      enqueueAutoDispatch(res.value!.cardId);
    }
    return res;
  }

  /// Continuously updates card metadata across all 10 states ([D-1402]).
  Future<SyscallResult<BoardCard>> updateCard({
    required String cardId,
    String? title,
    String? description,
    String? acceptanceCriteria,
    Object? assigneePersonaId = WorkspaceTaskLedger.unset,
    Object? reviewerPersonaId = WorkspaceTaskLedger.unset,
    String? targetWorkspaceDir,
    Object? parentTaskId = WorkspaceTaskLedger.unset,
    Object? assignedModel = WorkspaceTaskLedger.unset,
    Object? assignedReasoningEffort = WorkspaceTaskLedger.unset,
    int? maxReworks,
    int? maxReplans,
    CardBudget? budgetLimits,
    int? sortOrder,
    Object? originChatContextId = WorkspaceTaskLedger.unset,
    Object? originPersonaId = WorkspaceTaskLedger.unset,
    List<String>? dependsOnCardIds,
    Map<String, dynamic>? rawPatchForGuardCheck,
    BoardActorType actorType = BoardActorType.human,
    String? actorId,
    String dartExecutable = 'dart',
    Map<String, String>? pubGetEnvironment,
  }) =>
      ledger.updateCard(
        cardId: cardId,
        title: title,
        description: description,
        acceptanceCriteria: acceptanceCriteria,
        assigneePersonaId: assigneePersonaId,
        reviewerPersonaId: reviewerPersonaId,
        targetWorkspaceDir: targetWorkspaceDir,
        parentTaskId: parentTaskId,
        assignedModel: assignedModel,
        assignedReasoningEffort: assignedReasoningEffort,
        maxReworks: maxReworks,
        maxReplans: maxReplans,
        budgetLimits: budgetLimits,
        sortOrder: sortOrder,
        originChatContextId: originChatContextId,
        originPersonaId: originPersonaId,
        dependsOnCardIds: dependsOnCardIds,
        rawPatchForGuardCheck: rawPatchForGuardCheck,
        actorType: actorType,
        actorId: actorId,
        dartExecutable: dartExecutable,
        pubGetEnvironment: pubGetEnvironment,
      );

  /// Reorders cards by explicit [orderedCardIds] or single-card move ([D-1402]).
  Future<SyscallResult<List<BoardCard>>> reorderCards({
    List<String>? orderedCardIds,
    String? cardId,
    String? position,
    int? targetIndex,
    BoardColumnKind? scopeColumn,
    String? targetWorkspaceDirFilter,
  }) =>
      ledger.reorderCards(
        orderedCardIds: orderedCardIds,
        cardId: cardId,
        position: position,
        targetIndex: targetIndex,
        scopeColumn: scopeColumn,
        targetWorkspaceDirFilter: targetWorkspaceDirFilter,
      );

  /// Atomically validates and creates a batch of subtask cards ([D-1408]).
  Future<SyscallResult<List<BoardCard>>> batchCreateCards({
    required List<BatchCreateCardItem> items,
    String? sourceCardId,
    bool linkSourceAsParent = false,
    String? originChatContextId,
    String? originPersonaId,
    bool autoStartFirst = false,
    String? defaultTargetWorkspaceDirOverride,
    ModelPolicy? modelPolicy,
    bool Function(String personaId)? personaExistsCheck,
    BoardActorType actorType = BoardActorType.human,
    String? actorId,
    String dartExecutable = 'dart',
    Map<String, String>? pubGetEnvironment,
  }) async {
    final res = await ledger.batchCreateCards(
      items: items,
      sourceCardId: sourceCardId,
      linkSourceAsParent: linkSourceAsParent,
      originChatContextId: originChatContextId,
      originPersonaId: originPersonaId,
      autoStartFirst: autoStartFirst,
      defaultTargetWorkspaceDirOverride: defaultTargetWorkspaceDirOverride,
      modelPolicy: modelPolicy,
      personaExistsCheck: personaExistsCheck,
      actorType: actorType,
      actorId: actorId,
      dartExecutable: dartExecutable,
      pubGetEnvironment: pubGetEnvironment,
    );
    if (res.ok && autoStartFirst && res.value!.isNotEmpty && _actorSessionManager != null) {
      for (final created in res.value!) {
        if (created.state == BoardCardState.ready &&
            created.assigneePersonaId != null) {
          enqueueAutoDispatch(created.cardId);
          break;
        }
      }
    }
    return res;
  }

  /// Selects the highest-priority `ready` card (by [BoardCard.comparePriority]),
  /// optionally binds [originChatContextId] if unset, and dispatches it ([D-1402]).
  Future<SyscallResult<BoardCard>> dispatchNextReadyCard({
    String? targetWorkspaceDirFilter,
    String? originChatContextId,
    String? originPersonaId,
  }) async {
    final cleanFilter = WorkspaceTaskLedger.normalizeOptional(
      targetWorkspaceDirFilter,
    );
    final readyCards = ledger.cards
        .where(
          (c) =>
              c.state == BoardCardState.ready &&
              (cleanFilter == null ||
                  HostPathUtils.pathsEqual(
                    c.targetWorkspaceDir,
                    cleanFilter,
                    makeAbsolute: true,
                  )),
        )
        .toList(growable: false)
      ..sort(BoardCard.comparePriority);

    if (readyCards.isEmpty) {
      return const SyscallResult<BoardCard>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'NO_READY_CARDS',
          message: 'No ready cards are available to dispatch.',
          recoverable: true,
        ),
      );
    }

    var topCard = readyCards.first;
    final cleanOrigin = WorkspaceTaskLedger.normalizeOptional(
      originChatContextId,
    );
    if (cleanOrigin != null && topCard.originChatContextId == null) {
      final bindRes = await ledger.updateCard(
        cardId: topCard.cardId,
        originChatContextId: cleanOrigin,
        originPersonaId: originPersonaId ?? topCard.originPersonaId,
        actorType: BoardActorType.system,
        actorId: 'board_coordinator',
      );
      if (bindRes.ok && bindRes.value != null) {
        topCard = bindRes.value!;
      }
    }

    enqueueAutoDispatch(topCard.cardId);
    return SyscallResult<BoardCard>.success(topCard);
  }

  /// Restores persisted cards from disk and non-destructively reconciles them
  /// with `jj workspace list` and host directories ([D-905] §4.3), then
  /// re-enqueues eligible `ready` cards after a restart ([D-2108]).
  Future<List<BoardCard>> restoreAndReconcile({
    void Function(String filePath, String error)? onCorruptedFile,
  }) async {
    final cards = await ledger.restoreAndReconcile(
      onCorruptedFile: onCorruptedFile,
    );
    if (!_disposed && _actorSessionManager != null && isBotMode) {
      final candidates = ledger.cards
          .where(
            (c) =>
                c.state == BoardCardState.ready &&
                (c.assigneePersonaId != null &&
                    c.assigneePersonaId!.trim().isNotEmpty) &&
                !c.hasConflicts &&
                !(c.diagnosticReason?.startsWith('CORRUPTED_CARD_FILE') ??
                    false) &&
                ledger.unmetDependencyCardIds(c.cardId).isEmpty &&
                !eventBus.isCardActive(c.cardId) &&
                !eventBus.isCardReviewActive(c.cardId) &&
                !eventBus.isCardQueued(c.cardId),
          )
          .toList(growable: false)
        ..sort(BoardCard.comparePriority);
      for (final card in candidates) {
        eventBus.enqueueAutoDispatch(card.cardId);
      }
    }
    return cards;
  }

  /// Snapshots [cardId]'s workspace and cascades rebase + `jj workspace update-stale`
  /// in BFS topological order to all stacked descendants ([D-905] §4.2).
  Future<SyscallResult<BoardCascadeResult>> syncCardAndCascade(String cardId) =>
      ledger.syncCardAndCascade(cardId);

  /// Kernel/runtime-only method recording a Bot [personaId] as having mutated
  /// [cardId]'s workspace and atomically persisting to [store] ([D-906] §5.1).
  Future<SyscallResult<BoardCard>> recordImplementer(
    String cardId,
    String personaId,
  ) =>
      ledger.recordImplementer(cardId, personaId);

  /// Evaluates and commits a card state transition through [BoardStateMachine] ([D-906] §5.2).
  Future<SyscallResult<BoardTransitionOutcome>> transitionCard({
    required String cardId,
    required BoardCardState toState,
    BoardActorType actorType = BoardActorType.human,
    String? actorPersonaId,
    String? comment,
    bool isReplanBlocker = false,
    PendingInputPrompt? pendingInput,
    bool refreshConflictsBeforeDone = true,
  }) async {
    final res = await ledger.transitionCard(
      cardId: cardId,
      toState: toState,
      actorType: actorType,
      actorPersonaId: actorPersonaId,
      comment: comment,
      isReplanBlocker: isReplanBlocker,
      pendingInput: pendingInput,
      refreshConflictsBeforeDone: refreshConflictsBeforeDone,
    );

    if (res.ok) {
      await transitionPipeline.dispatch(
        BoardTransitionContext(
          outcome: res.value!,
          actorType: actorType,
          actorPersonaId: actorPersonaId,
          comment: comment,
        ),
      );
    }
    return res;
  }

  /// Explicitly dispatches a `ready` card through [BoardEventBusRunner] without
  /// relaxing the state machine's self-transition guard ([D-2101], [D-2102]).
  Future<SyscallResult<BoardCardDispatchOutcome>> dispatchCard({
    required String cardId,
    String? originChatContextId,
    String? originPersonaId,
  }) async {
    final card = ledger.getCard(cardId);
    if (card == null) {
      return SyscallResult<BoardCardDispatchOutcome>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'CARD_NOT_FOUND',
          message: 'Board card "$cardId" was not found.',
          recoverable: true,
        ),
      );
    }

    final alreadyActive = eventBus.isCardActive(cardId) ||
        eventBus.isCardReviewActive(cardId) ||
        eventBus.isCardQueued(cardId) ||
        card.state == BoardCardState.inProgress;
    if (alreadyActive) {
      return SyscallResult<BoardCardDispatchOutcome>.success(
        BoardCardDispatchOutcome(
          card: card,
          dispatched: false,
          alreadyActive: true,
        ),
      );
    }

    if (card.state != BoardCardState.ready) {
      return SyscallResult<BoardCardDispatchOutcome>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'CARD_NOT_READY',
          message:
              'Card "$cardId" is in state "${card.state.wireValue}", not "ready".',
          recoverable: true,
        ),
      );
    }

    final assignee = card.assigneePersonaId?.trim() ?? '';
    if (isBotMode && assignee.isEmpty) {
      return const SyscallResult<BoardCardDispatchOutcome>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'MISSING_ASSIGNEE_PERSONA',
          message:
              'A ready card in Bot mode requires an assigneePersonaId before dispatch.',
          recoverable: true,
        ),
      );
    }

    final unmet = ledger.unmetDependencyCardIds(cardId);
    if (unmet.isNotEmpty) {
      return SyscallResult<BoardCardDispatchOutcome>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'UNMET_CARD_DEPENDENCIES',
          message:
              'Card "$cardId" cannot be dispatched while dependencies remain incomplete/unintegrated: ${unmet.join(', ')}.',
          recoverable: true,
          details: <String, dynamic>{
            'cardId': cardId,
            'unmetDependencyCardIds': unmet,
          },
        ),
      );
    }

    if (card.hasConflicts) {
      return SyscallResult<BoardCardDispatchOutcome>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'CARD_HAS_CONFLICTS',
          message: 'Card "$cardId" has unresolved conflicts.',
          recoverable: true,
          details: <String, dynamic>{
            'cardId': cardId,
            'conflictedFiles': List<String>.from(card.conflictedFiles),
          },
        ),
      );
    }

    if (_actorSessionManager == null) {
      return const SyscallResult<BoardCardDispatchOutcome>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'BOARD_COORDINATOR_UNAVAILABLE',
          message: 'No ActorSessionManager is attached to this BoardCoordinator.',
          recoverable: false,
        ),
      );
    }

    var effectiveCard = card;
    final cleanOrigin = WorkspaceTaskLedger.normalizeOptional(
      originChatContextId,
    );
    final existingOrigin = effectiveCard.originChatContextId?.trim() ?? '';
    if (cleanOrigin != null && existingOrigin.isEmpty) {
      final bindRes = await ledger.updateCard(
        cardId: cardId,
        originChatContextId: cleanOrigin,
        originPersonaId: originPersonaId ?? effectiveCard.originPersonaId,
        actorType: BoardActorType.system,
        actorId: 'board_coordinator',
      );
      if (bindRes.ok && bindRes.value != null) {
        effectiveCard = bindRes.value!;
      }
    }

    eventBus.enqueueAutoDispatch(cardId);
    return SyscallResult<BoardCardDispatchOutcome>.success(
      BoardCardDispatchOutcome(
        card: effectiveCard,
        dispatched: true,
        alreadyActive: false,
      ),
    );
  }

  /// Enqueues an asynchronous `BoardEventBus` implementation dispatch for [cardId].
  void enqueueAutoDispatch(
    String cardId, {
    String? reworkComment,
  }) =>
      eventBus.enqueueAutoDispatch(cardId, reworkComment: reworkComment);

  /// Enqueues an asynchronous independent review session (`card:<cardId>:review`) for [cardId].
  Future<BoardCard?> enqueueReviewDispatch(
    String cardId, {
    bool wait = false,
  }) =>
      eventBus.enqueueReviewDispatch(cardId, wait: wait);

  /// Manually triggers (or re-triggers) automated independent review for a `review`
  /// card after validating state, concurrency, reviewer persona existence, and
  /// segregation of duties ([D-1511]).
  Future<SyscallResult<BoardCard>> triggerCardReview({
    required String cardId,
    String? reviewerPersonaId,
    bool wait = false,
  }) async {
    final card = ledger.getCard(cardId);
    if (card == null) {
      return SyscallResult<BoardCard>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'CARD_NOT_FOUND',
          message: 'Board card "$cardId" was not found.',
          recoverable: true,
        ),
      );
    }
    if (card.state != BoardCardState.review) {
      return SyscallResult<BoardCard>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'CARD_NOT_IN_REVIEW',
          message:
              'Card "$cardId" is in state "${card.state.wireValue}", not "review".',
          recoverable: true,
        ),
      );
    }
    if (eventBus.isCardReviewActive(cardId) || eventBus.isCardActive(cardId)) {
      return SyscallResult<BoardCard>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'CARD_REVIEW_ALREADY_ACTIVE',
          message: 'Card "$cardId" already has an active run in progress.',
          recoverable: true,
        ),
      );
    }

    final rawReviewer = (reviewerPersonaId != null &&
            reviewerPersonaId.trim().isNotEmpty)
        ? reviewerPersonaId.trim()
        : (card.reviewerPersonaId?.trim() ?? '');
    if (rawReviewer.isEmpty) {
      return const SyscallResult<BoardCard>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'MISSING_REVIEWER_PERSONA',
          message:
              'A reviewerPersonaId must be configured or supplied to trigger automated review.',
          recoverable: true,
        ),
      );
    }

    final reviewerRes = CardMutationValidator.validateOptionalPersona(
      rawPersonaId: rawReviewer,
      agentHomeDir: agentHomeDir,
      isBotMode: isBotMode,
      roleLabel: 'Reviewer persona',
    );
    if (!reviewerRes.ok) {
      return SyscallResult<BoardCard>.failure(reviewerRes.error!);
    }
    final effectiveReviewer = reviewerRes.value ?? rawReviewer;

    if (card.hasImplementer(effectiveReviewer)) {
      return SyscallResult<BoardCard>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'SEGREGATION_OF_DUTIES_VIOLATION',
          message:
              'Persona "$effectiveReviewer" implemented card "$cardId" and cannot run independent review. Select a different reviewer persona.',
          recoverable: true,
          details: <String, dynamic>{
            'cardId': cardId,
            'reviewerPersonaId': effectiveReviewer,
            'implementedByPersonaIds': card.implementedByPersonaIds,
          },
        ),
      );
    }

    final prepRes = await ledger.prepareTriggerCardReview(
      cardId: cardId,
      reviewerPersonaId: effectiveReviewer,
    );
    if (!prepRes.ok) {
      return SyscallResult<BoardCard>.failure(prepRes.error!);
    }
    final preparedCard = prepRes.value!;

    if (_actorSessionManager == null) {
      return SyscallResult<BoardCard>.success(preparedCard);
    }

    final finalCard = await eventBus.enqueueReviewDispatch(
      cardId,
      wait: wait,
    );
    return SyscallResult<BoardCard>.success(finalCard ?? preparedCard);
  }

  /// Answers or continues a `needs_input` card, updates optional [updatedBudget],
  /// restores the card to `in_progress` (or `review` for `:review` sessions), and
  /// transparently resumes the underlying session across daemon restarts ([D-1508]).
  Future<SyscallResult<BoardCard>> answerCardInput({
    required String cardId,
    String answerText = '',
    String? selectedOption,
    CardBudget? updatedBudget,
    bool continueRun = false,
    bool wait = false,
  }) async {
    final existing = ledger.getCard(cardId);
    if (existing == null) {
      return SyscallResult<BoardCard>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'CARD_NOT_FOUND',
          message: 'Board card "$cardId" was not found.',
          recoverable: true,
        ),
      );
    }
    if (existing.state != BoardCardState.needsInput ||
        isCardRunActive(cardId)) {
      return SyscallResult<BoardCard>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'CARD_NOT_AWAITING_INPUT',
          message: isCardRunActive(cardId)
              ? 'Card "$cardId" already has an active run in progress.'
              : 'Card "$cardId" is in state "${existing.state.wireValue}", not "needs_input".',
          recoverable: true,
        ),
      );
    }

    var effectiveAnswer = answerText.trim();
    final trimmedOption = selectedOption?.trim() ?? '';
    final isStepLimitPause = existing.pendingInput?.escalationReason ==
        PendingInputPrompt.reasonStepLimitReached;
    final isQuotaPauseWithBudgetUpdate =
        existing.pendingInput?.escalationReason ==
                PendingInputPrompt.reasonQuotaExceeded &&
            updatedBudget != null;

    var discussionEventKind = 'answered';
    if (effectiveAnswer.isEmpty && trimmedOption.isEmpty) {
      if (continueRun || isStepLimitPause || isQuotaPauseWithBudgetUpdate) {
        effectiveAnswer = defaultContinuationPrompt;
        discussionEventKind = BoardDiscussionEntry.eventKindResumedContinue;
      } else {
        return const SyscallResult<BoardCard>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'EMPTY_ANSWER',
            message:
                'board_answer_input requires a non-empty answerText or selectedOption.',
            recoverable: true,
          ),
        );
      }
    } else if (continueRun || isStepLimitPause) {
      discussionEventKind = BoardDiscussionEntry.eventKindResumedContinue;
    }

    if (updatedBudget != null) {
      final budgetErr = updatedBudget.validate();
      if (budgetErr != null) {
        return SyscallResult<BoardCard>.failure(budgetErr);
      }
    }

    final prepRes = await ledger.prepareAnswerCardInput(
      cardId: cardId,
      trimmedAnswer: effectiveAnswer,
      trimmedOption: trimmedOption,
      updatedBudget: updatedBudget,
      eventKind: discussionEventKind,
    );
    if (!prepRes.ok) {
      return SyscallResult<BoardCard>.failure(prepRes.error!);
    }
    final prepared = prepRes.value!;

    if (_actorSessionManager == null) {
      return SyscallResult<BoardCard>.success(prepared.card);
    }

    final finalCard = await eventBus.enqueueResumeAfterAnswer(
      cardId: cardId,
      answerText: effectiveAnswer,
      selectedOption: trimmedOption.isEmpty ? null : trimmedOption,
      resumeTarget: prepared.resumeTarget,
      wait: wait,
    );
    return SyscallResult<BoardCard>.success(finalCard ?? prepared.card);
  }

  /// Cancels any queued or currently active execution for [cardId].
  bool cancelCardRun(String cardId) => eventBus.cancelCardRun(cardId);

  /// Explicitly deletes a card, removing its `jj workspace` and persisted file.
  /// When [force] is `true`, cancels any active/queued run for [cardId] first,
  /// detaches children, clears dependency references, and ignores workspace cleanup errors.
  Future<SyscallResult<bool>> deleteCard(
    String cardId, {
    bool abandonChange = false,
    bool force = false,
  }) {
    if (force) {
      eventBus.cancelCardRun(cardId);
    }
    return ledger.deleteCard(
      cardId,
      abandonChange: abandonChange,
      force: force,
    );
  }

  /// Explicitly deletes a card and triggers bottom-up ancestor auto-archive ([D-1816]).
  Future<
      SyscallResult<
          ({
            bool deleted,
            List<String> cascadedArchivedCardIds,
            List<String> clearedDependencyCardIds,
            List<String> detachedChildCardIds,
          })>> deleteCardWithCascade(
    String cardId, {
    bool abandonChange = false,
    bool force = false,
  }) {
    if (force) {
      eventBus.cancelCardRun(cardId);
    }
    return ledger.deleteCardWithCascade(
      cardId,
      abandonChange: abandonChange,
      force: force,
    );
  }

  /// Batch-deletes cards specified by [cardIds] and/or matching [states].
  /// When [force] is `true`, cancels any active/queued runs for target cards before deletion.
  Future<SyscallResult<BoardBatchDeleteResult>> batchDeleteCards({
    List<String>? cardIds,
    List<BoardCardState>? states,
    bool abandonChange = true,
    bool force = false,
  }) {
    if (force) {
      final idsToCancel = <String>{
        ...?cardIds?.map((id) => id.trim()).where((id) => id.isNotEmpty),
      };
      if (states != null && states.isNotEmpty) {
        final stateSet = states.toSet();
        for (final card in cards) {
          if (stateSet.contains(card.state)) {
            idsToCancel.add(card.cardId);
          }
        }
      }
      for (final id in idsToCancel) {
        eventBus.cancelCardRun(id);
      }
    }
    return ledger.batchDeleteCards(
      cardIds: cardIds,
      states: states,
      abandonChange: abandonChange,
      force: force,
    );
  }

  /// Archives a `done` leaf card by reclaiming its isolated `jj workspace`.
  Future<SyscallResult<BoardCard>> archiveCard(
    String cardId, {
    bool abandonChange = false,
  }) =>
      ledger.archiveCard(cardId, abandonChange: abandonChange);

  /// Archives a `done` card and chains bottom-up ancestor auto-archiving ([D-1816]).
  Future<
      SyscallResult<
          ({
            BoardCard card,
            List<String> archivedCardIds,
            bool alreadyArchived,
          })>> archiveCardWithCascade(
    String cardId, {
    bool abandonChange = false,
  }) =>
      ledger.archiveCardWithCascade(cardId, abandonChange: abandonChange);

  /// Recovers a post-approval integration escalation (or re-runs a `done` card)
  /// and awaits asynchronous mainline integration ([D-1810]).
  Future<SyscallResult<BoardCard>> retryIntegrateCard({
    required String cardId,
    BoardActorType actorType = BoardActorType.human,
    String? actorId,
  }) async {
    final prep = await ledger.prepareRetryIntegrateCard(
      cardId: cardId,
      actorType: actorType,
      actorId: actorId,
    );
    if (!prep.ok) {
      return SyscallResult<BoardCard>.failure(prep.error!);
    }
    final info = prep.value!;
    if (!info.needsIntegration) {
      return SyscallResult<BoardCard>.success(info.card);
    }
    final actor =
        '${actorType.wireValue}:${WorkspaceTaskLedger.normalizeOptional(actorId) ?? actorType.wireValue}';
    return integrator.enqueueAndWait(cardId, triggeredBy: actor);
  }

  /// Safely validates, requests human approval via [approvalGate] (`RingDecision.askUser`),
  /// audits via [auditLogger], and squashes all integrated commits of a finalized plan
  /// into a single mainline commit ([D-1815]).
  Future<SyscallResult<PlanSquashExecutionResult>> squashPlanCommits({
    String? planDir,
    String? cardId,
    String? message,
    required ApprovalGate? approvalGate,
    AuditLogger? auditLogger,
    required String sessionId,
    Pid pid = 1,
    CancellationToken? cancelToken,
  }) async {
    final inputsRes = await ledger.readPlanSquashInputs(
      planDir: planDir,
      cardId: cardId,
    );
    if (!inputsRes.ok) {
      return SyscallResult<PlanSquashExecutionResult>.failure(inputsRes.error!);
    }
    final inputs = inputsRes.value!;
    final normPlanDir = inputs.normPlanDir;
    final planFolderName = p.posix.basename(normPlanDir);
    final jjDriver = inputs.jjDriver;

    final preflightRes = await ledger.planSquashService.preflightPlanSquash(
      jjDriver: jjDriver,
      planChangeIds: inputs.planChangeIds,
    );
    if (!preflightRes.ok) {
      return SyscallResult<PlanSquashExecutionResult>.failure(
        preflightRes.error!,
      );
    }
    final preflight = preflightRes.value!;
    final commitMessage = (message != null && message.trim().isNotEmpty)
        ? message.trim()
        : 'feat($planFolderName): squash ${preflight.commitCount} plan commits';

    final argsSummary = <String, dynamic>{
      'planDir': normPlanDir,
      'baseCommitId': preflight.shortBaseCommitId,
      'planTipChangeId': preflight.planTipChangeId,
      'commitCount': preflight.commitCount,
    };

    return approvalExecutor.execute<PlanSquashExecutionResult>(
      syscallName: 'board_plan_squash',
      sessionId: sessionId,
      pid: pid,
      argsSummary: argsSummary,
      approvalGate: approvalGate,
      auditLogger: auditLogger,
      targetWorkspaceDir: jjDriver.workspaceHostRoot,
      cancelToken: cancelToken,
      missingGateMessage:
          'An ApprovalGate is required to authorize board_plan_squash.',
      deniedMessage: 'Plan squash was denied by user.',
      cancelledMessage: 'Plan squash approval was cancelled.',
      buildApprovalRequest: () => ApprovalRequest(
        requestId: 'sq_${clock().toUtc().microsecondsSinceEpoch}_$pid',
        sessionId: sessionId,
        pid: pid,
        syscallName: 'board_plan_squash',
        title:
            'Squash plan commits ($planFolderName: ${preflight.commitCount} commits -> 1)',
        kind: 'edit',
        argsSummary: argsSummary,
        content: <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'content',
            'content': <String, dynamic>{
              'type': 'text',
              'text': preflight.diffPreview,
            },
          },
        ],
        metadata: <String, dynamic>{
          'planDir': normPlanDir,
          'commitCount': preflight.commitCount,
          'planChangeIds': inputs.planChangeIds,
        },
      ),
      revalidateAfterApproval: () async {
        final reInputsRes = await ledger.readPlanSquashInputs(
          planDir: normPlanDir,
          cardId: cardId,
        );
        if (!reInputsRes.ok ||
            !_unorderedEqual(
              reInputsRes.value!.planCards.map((c) => c.cardId).toList(),
              inputs.planCards.map((c) => c.cardId).toList(),
            ) ||
            !_unorderedEqual(
              reInputsRes.value!.planChangeIds,
              inputs.planChangeIds,
            )) {
          return SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'PLAN_SQUASH_STALE_STATE',
            message:
                'Plan cards for "$normPlanDir" changed while awaiting approval.',
            recoverable: true,
            details: !reInputsRes.ok
                ? reInputsRes.error!.details
                : const <String, dynamic>{},
          );
        }
        return null;
      },
      executeApproved: (_) async {
        final execRes =
            await ledger.planSquashService.executePlanSquashAtomically(
          jjDriver: jjDriver,
          planChangeIds: inputs.planChangeIds,
          expectedPreflight: preflight,
          commitMessage: commitMessage,
          relStatusMdPath: '$normPlanDir/90_status.md',
          statusMdUpdater:
              PlanStatusMainlineFinalizer.updateStatusMdForPlanSquash,
        );
        if (!execRes.ok) {
          return SyscallResult<
              AuditedExecutionOutcome<PlanSquashExecutionResult>>.failure(
            execRes.error!,
          );
        }

        final sq = execRes.value!;
        final planCardIds =
            inputs.planCards.map((c) => c.cardId).toList(growable: false);
        final saveCardsRes = await ledger.recordPlanSquashed(
          normPlanDir: normPlanDir,
          planCardIds: planCardIds,
          squashResult: sq,
        );
        if (!saveCardsRes.ok) {
          return SyscallResult<
              AuditedExecutionOutcome<PlanSquashExecutionResult>>.failure(
            saveCardsRes.error!,
          );
        }

        return SyscallResult<
            AuditedExecutionOutcome<PlanSquashExecutionResult>>.success(
          AuditedExecutionOutcome<PlanSquashExecutionResult>(
            value: PlanSquashExecutionResult(
              planDir: normPlanDir,
              squashedChangeId: sq.squashedChangeId,
              squashedCommitId: sq.squashedCommitId,
              squashedCardIds: planCardIds,
              opId: sq.opId,
              statusMdUpdated: sq.statusMdUpdated,
              updatedCards: saveCardsRes.value!,
            ),
            jjChangeId: sq.squashedChangeId,
            jjOpId: sq.opId,
            resultSummary: <String, dynamic>{
              'squashedChangeId': sq.squashedChangeId,
              'squashedCommitId': sq.squashedCommitId,
              'squashedCardIds': planCardIds,
            },
          ),
        );
      },
    );
  }

  /// Updates the [CardBudget] limits for [cardId] and persists atomically.
  Future<SyscallResult<BoardCard>> updateCardBudget(
    String cardId,
    CardBudget nextBudget,
  ) =>
      ledger.updateCardBudget(cardId, nextBudget);

  /// Accumulates Run consumption deltas onto the LATEST persisted [BoardCard] and
  /// transitions safely to `needs_input` on `quotaExceededError`.
  Future<SyscallResult<BoardCard>> settleCardBudgetRun({
    required String cardId,
    required int deltaTotalTokens,
    required int deltaUncachedPromptTokens,
    required int deltaCostMicroUsd,
    SyscallError? quotaExceededError,
    String? sessionKey,
  }) =>
      ledger.settleCardBudgetRun(
        cardId: cardId,
        deltaTotalTokens: deltaTotalTokens,
        deltaUncachedPromptTokens: deltaUncachedPromptTokens,
        deltaCostMicroUsd: deltaCostMicroUsd,
        quotaExceededError: quotaExceededError,
        sessionKey: sessionKey,
      );

  /// Disposes coordinator resources WITHOUT deleting persisted card `jj workspace`s.
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    eventBus.dispose();
    await integrator.dispose();
    await chatNotificationBridge.dispose();
    await ledger.dispose();
    await _eventController.close();
    await _teamEventController.close();
  }

  void _emitEvent(BoardEvent event) {
    if (!_disposed && !_eventController.isClosed) {
      _eventController.add(event);
    }
  }

  static bool _unorderedEqual(List<String> a, List<String> b) {
    final setA = a.toSet();
    final setB = b.toSet();
    return setA.length == setB.length && setA.containsAll(setB);
  }
}
