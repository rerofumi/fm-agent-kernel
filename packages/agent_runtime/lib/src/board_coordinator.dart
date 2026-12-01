import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import 'actor_session_manager.dart';
import 'background_job_scheduler.dart';
import 'kernel_bootstrap.dart';
import 'persona_board_syscalls.dart';
import 'process_runner.dart';
import 'prompts/agent_prompts.dart';
import 'skill_usage_tracker_hook.dart';
import 'stacked_task_manager.dart';
import 'trajectory_distiller.dart';

/// Event kind emitted by [BoardCoordinator] for UI/ACP and `BoardEventBus` observers ([D-905], [D-910]).
enum BoardEventKind {
  cardCreated('card_created'),
  cardUpdated('card_updated'),
  cardTransitioned('card_transitioned'),
  cardDeleted('card_deleted'),
  cardRunStarted('card_run_started'),
  cardRunFinished('card_run_finished'),
  cardReviewStarted('card_review_started'),
  cardReviewFinished('card_review_finished'),
  cardBudgetExceeded('card_budget_exceeded');

  const BoardEventKind(this.wireValue);

  final String wireValue;
}

/// Structured board lifecycle event emitted by [BoardCoordinator] ([D-905], [D-910], [D-914]).
class BoardEvent {
  BoardEvent({
    required this.kind,
    required this.cardId,
    this.card,
    this.fromState,
    this.toState,
    this.personaId,
    this.contextId,
    this.runPhase,
    required this.timestampUtc,
    Map<String, dynamic> details = const <String, dynamic>{},
  }) : details = Map<String, dynamic>.unmodifiable(details);

  final BoardEventKind kind;
  final String cardId;
  final BoardCard? card;
  final BoardCardState? fromState;
  final BoardCardState? toState;
  final String? personaId;
  final String? contextId;
  final String? runPhase;
  final String timestampUtc;
  final Map<String, dynamic> details;

  Map<String, dynamic> toJson() {
    final effectivePersona = personaId ?? 'default';
    final effectiveContext = contextId ?? 'card:$cardId';
    final effectivePhase = runPhase ?? 'task';
    return <String, dynamic>{
      'kind': kind.wireValue,
      'eventKind': kind.wireValue,
      'cardId': cardId,
      if (card != null) 'card': card!.toJson(),
      if (fromState != null) 'fromState': fromState!.wireValue,
      if (toState != null) 'toState': toState!.wireValue,
      'personaId': effectivePersona,
      'contextId': effectiveContext,
      'runPhase': effectivePhase,
      'actor': <String, dynamic>{
        'personaId': effectivePersona,
        'contextId': effectiveContext,
        'runPhase': effectivePhase,
      },
      'timestampUtc': timestampUtc,
      if (details.isNotEmpty) 'details': details,
    };
  }
}

/// Result of cascading parent workspace updates to Stacked Changes descendants ([D-905] §4.2).
class BoardCascadeResult {
  const BoardCascadeResult({
    required this.card,
    required this.cascadedCards,
    required this.opId,
  });

  final BoardCard card;
  final List<BoardCard> cascadedCards;
  final String opId;
}

/// Outcome of executing a card turn under [BoardExecutionRunner] with `CardBudget` enforcement ([D-908]).
class BoardCardRunOutcome {
  const BoardCardRunOutcome({
    required this.card,
    required this.turnResult,
    required this.budgetExceeded,
    this.budgetError,
    required this.deltaTotalTokens,
    required this.deltaUncachedPromptTokens,
    required this.deltaCostMicroUsd,
  });

  /// Latest persisted [BoardCard] after settling usage deltas and any `needs_input` escalation.
  final BoardCard card;

  /// Underlying [AgentTurnResult], or `null` if budget was already exhausted before invoking LLM.
  final AgentTurnResult? turnResult;

  /// `true` when `EDQUOT` occurred during the run OR during the post-run ceiling check (`RV-001`).
  final bool budgetExceeded;

  /// Structured `EDQUOT` error when [budgetExceeded] is `true`.
  final SyscallError? budgetError;

  final int deltaTotalTokens;
  final int deltaUncachedPromptTokens;
  final int deltaCostMicroUsd;
}

/// Callback invoked after a card transition has been committed to disk and `_cardMutex` released.
typedef BoardTransitionCommittedCallback = Future<void> Function(
  BoardTransitionOutcome outcome,
);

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

  final Map<String, BoardCoordinator> _coordinatorsByScope =
      <String, BoardCoordinator>{};

  /// Computes the canonical scope key (`agentHomeDir` in Mode B/C, `targetWorkspaceDir` in Mode A).
  static String scopeKey({
    String? agentHomeDir,
    required String targetWorkspaceDir,
  }) {
    final raw = (agentHomeDir != null && agentHomeDir.trim().isNotEmpty)
        ? agentHomeDir.trim()
        : targetWorkspaceDir.trim();
    final normalized = p.normalize(p.absolute(raw));
    return Platform.isWindows ? normalized.toLowerCase() : normalized;
  }

  /// Returns the shared [BoardCoordinator] for the scope, creating one if absent.
  BoardCoordinator getOrCreate({
    String? agentHomeDir,
    required String targetWorkspaceDir,
    JjDriver? primaryJjDriver,
    StackedTaskRegistry? stackedTaskRegistry,
    ActorSessionManager? actorSessionManager,
    BackgroundJobScheduler? jobScheduler,
    void Function(TeamEvent event)? onTeamEvent,
    bool resolvePubOffline = true,
  }) {
    final key = scopeKey(
      agentHomeDir: agentHomeDir,
      targetWorkspaceDir: targetWorkspaceDir,
    );
    final coordinator = _coordinatorsByScope.putIfAbsent(
      key,
      () => BoardCoordinator(
        agentHomeDir: (agentHomeDir != null && agentHomeDir.trim().isNotEmpty)
            ? p.normalize(p.absolute(agentHomeDir.trim()))
            : null,
        defaultTargetWorkspaceDir: p.normalize(p.absolute(targetWorkspaceDir)),
        repoLockRegistry: repoLockRegistry,
        primaryJjDriver: primaryJjDriver,
        stackedTaskRegistry: stackedTaskRegistry,
        actorSessionManager: actorSessionManager,
        jobScheduler: jobScheduler,
        onTeamEvent: onTeamEvent,
        jjExecutable: jjExecutable,
        redactor: redactor,
        clock: _clock,
        resolvePubOffline: resolvePubOffline,
      ),
    );
    coordinator.attachRuntime(
      actorSessionManager: actorSessionManager,
      jobScheduler: jobScheduler,
      onTeamEvent: onTeamEvent,
    );
    return coordinator;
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
    return _coordinatorsByScope[key];
  }

  /// All registered coordinators in this daemon.
  List<BoardCoordinator> get allCoordinators =>
      List<BoardCoordinator>.unmodifiable(_coordinatorsByScope.values);

  /// Disposes all registered coordinators without deleting persisted card workspaces.
  Future<void> disposeAll() async {
    final list = _coordinatorsByScope.values.toList(growable: false);
    _coordinatorsByScope.clear();
    for (final coordinator in list) {
      await coordinator.dispose();
    }
  }
}

/// Session-spanning persistent Kanban board coordinator ([D-905], [D-906], [D-908]).
///
/// Lock hierarchy ([D-901] §4.2):
/// - `_cardMutex` (Level 1) protects in-memory card ledger mutations and atomic
///   `BoardCardStore` writes for brief critical sections only.
/// - `_cardMutex` is NEVER held while awaiting `runPrompt` / LLM inference or
///   external transition callbacks.
class BoardCoordinator {
  BoardCoordinator({
    this.agentHomeDir,
    required String defaultTargetWorkspaceDir,
    BoardCardStore? store,
    JjRepositoryLockRegistry? repoLockRegistry,
    JjDriver? primaryJjDriver,
    StackedTaskRegistry? stackedTaskRegistry,
    ActorSessionManager? actorSessionManager,
    BackgroundJobScheduler? jobScheduler,
    this.onTeamEvent,
    this.jjExecutable = 'jj',
    SecretRedactor? redactor,
    DateTime Function()? clock,
    this.resolvePubOffline = true,
    this.onTransitionCommitted,
  })  : defaultTargetWorkspaceDir =
            p.normalize(p.absolute(defaultTargetWorkspaceDir)),
        repoLockRegistry = repoLockRegistry ?? JjRepositoryLockRegistry(),
        stackedTaskRegistry = stackedTaskRegistry ?? StackedTaskRegistry(),
        _actorSessionManager = actorSessionManager,
        _jobScheduler = jobScheduler,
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
    final normalizedDefault = this.defaultTargetWorkspaceDir;
    final JjDriver resolvedPrimary = primaryJjDriver ??
        _buildJjDriverForDirectory(
          normalizedDefault,
          allowMissingJj: true,
        );
    _primaryJjDriver = resolvedPrimary;
    resolvedPrimary.stackedTaskRegistry = this.stackedTaskRegistry;

    stackedTaskManager = StackedTaskManager(
      jjDriver: resolvedPrimary,
      registry: this.stackedTaskRegistry,
      persistWorkspacesOnDispose: true,
    );
    stackedTaskManager.attachBoardSyncCallbacks(
      onTaskMutated: (
        taskId, {
        String? actorPersonaId,
        bool isMutatingEdit = false,
      }) =>
          syncFromTaskNode(
        taskId,
        actorPersonaId: actorPersonaId,
        isMutatingEdit: isMutatingEdit,
      ),
      onTaskRemoved: _handleLegacyTaskRemoved,
      jjDriverResolver: _jjDriverForTaskNode,
    );
  }

  /// Bot Home root when operating in Mode B/C, or `null` in Mode A.
  final String? agentHomeDir;

  /// Default target repository directory for new cards when `targetWorkspaceDir` is omitted.
  final String defaultTargetWorkspaceDir;

  /// Persistent atomic store (`card.md` in Mode B/C, `.agent_os/kanban/cards/<id>.json` in Mode A).
  final BoardCardStore store;

  /// Daemon-shared `.jj/repo` lock registry.
  final JjRepositoryLockRegistry repoLockRegistry;

  /// Shared Stacked Changes DAG registry synchronized with [_cards].
  final StackedTaskRegistry stackedTaskRegistry;

  /// Shared `StackedTaskManager` with `persistWorkspacesOnDispose: true` and bidirectional sync.
  late final StackedTaskManager stackedTaskManager;

  /// `jj` CLI executable name/path.
  final String jjExecutable;

  /// Injectable clock for deterministic timestamps.
  final DateTime Function() clock;

  /// Whether newly created card workspaces run `dart pub get --offline` safely when `pubspec.yaml` exists.
  final bool resolvePubOffline;

  /// Optional hook invoked AFTER `_cardMutex` is released when a transition commits.
  BoardTransitionCommittedCallback? onTransitionCommitted;

  /// Optional observer invoked whenever a [TeamEvent] is emitted.
  void Function(TeamEvent event)? onTeamEvent;

  ActorSessionManager? _actorSessionManager;
  BackgroundJobScheduler? _jobScheduler;

  late final JjDriver _primaryJjDriver;

  /// Level 1 board ledger mutex ([D-901] §4.2). Never held across LLM runs.
  final AsyncMutex _cardMutex = AsyncMutex();

  final Map<String, BoardCard> _cards = <String, BoardCard>{};
  final Map<String, JjDriver> _jjDriversByRepoKey = <String, JjDriver>{};
  final StreamController<BoardEvent> _eventController =
      StreamController<BoardEvent>.broadcast();
  final StreamController<TeamEvent> _teamEventController =
      StreamController<TeamEvent>.broadcast();

  // Internal BoardEventBus autonomous pipeline state ([D-910], TA-P4-05).
  final Queue<_BoardDispatchTask> _queuedCardEvents =
      Queue<_BoardDispatchTask>();
  final Set<String> _activeCardIds = <String>{};
  final List<Completer<void>> _idleWaiters = <Completer<void>>[];
  int _activeCardRunCount = 0;
  bool _drainingQueue = false;

  // Per-(cardId, personaId) deferred trajectory buffers for `done`/`rework` learning ([D-911]).
  final Map<String, _CardTrajectoryAccumulator> _cardTrajectories =
      <String, _CardTrajectoryAccumulator>{};

  int _cardSeq = 0;
  bool _restored = false;
  bool _disposed = false;

  /// Attached [ActorSessionManager] driving autonomous `card:*` runs, if any.
  ActorSessionManager? get actorSessionManager => _actorSessionManager;

  /// Effective [BackgroundJobScheduler] for `done`/`rework` skill telemetry & retrospectives.
  BackgroundJobScheduler? get jobScheduler =>
      _jobScheduler ?? _actorSessionManager?.jobScheduler;

  /// Attaches or updates runtime orchestration collaborators after construction.
  void attachRuntime({
    ActorSessionManager? actorSessionManager,
    BackgroundJobScheduler? jobScheduler,
    void Function(TeamEvent event)? onTeamEvent,
  }) {
    if (actorSessionManager != null) {
      _actorSessionManager = actorSessionManager;
    }
    if (jobScheduler != null) {
      _jobScheduler = jobScheduler;
    }
    if (onTeamEvent != null) {
      this.onTeamEvent = onTeamEvent;
    }
  }

  /// Whether this board runs in Bot Mode (Mode B/C, `card.md`) vs Mode A (`.json`).
  bool get isBotMode => store.isBotMode;

  /// Whether [restoreAndReconcile] has been executed at least once.
  bool get isRestored => _restored;

  /// Ordered broadcast stream of board lifecycle events.
  Stream<BoardEvent> get events => _eventController.stream;

  /// Broadcast stream of inter-persona team collaboration events (`sys_ask_persona`, `sys_dispatch_card`, mentions).
  Stream<TeamEvent> get teamEvents => _teamEventController.stream;

  /// Number of card implementation or review runs currently executing (`TA-P4-05`).
  int get activeCardRunCount => _activeCardRunCount;

  /// Number of queued `BoardEventBus` tasks waiting to start (`TA-P4-05`).
  int get queuedCardEventCount => _queuedCardEvents.length;

  /// `true` when zero card runs are active and zero dispatch events are queued (`TA-P4-05`).
  bool get isIdle =>
      _activeCardRunCount == 0 &&
      _queuedCardEvents.isEmpty &&
      !_drainingQueue;

  /// Compact status map exposed in `_fm_agent_os/status` (`TA-P4-05`).
  Map<String, dynamic> statusSummary() => <String, dynamic>{
        'activeCardRuns': activeCardRunCount,
        'queuedCardEvents': queuedCardEventCount,
        'isIdle': isIdle,
      };

  /// Emits a [TeamEvent] to both [teamEvents] stream subscribers and [onTeamEvent].
  void emitTeamEvent(TeamEvent event) {
    if (!_disposed && !_teamEventController.isClosed) {
      _teamEventController.add(event);
    }
    onTeamEvent?.call(event);
  }

  /// Deterministically waits until all active card runs, chained auto-reviews,
  /// and queued `BoardEventBus` events settle (`isIdle == true`; `TA-P4-05`).
  Future<void> waitForIdle({Duration? timeout}) {
    Future<void> drain() async {
      while (true) {
        if (!isIdle) {
          final waiter = Completer<void>();
          _idleWaiters.add(waiter);
          await waiter.future;
        }
        await Future<void>.delayed(Duration.zero);
        if (isIdle) {
          return;
        }
      }
    }

    final future = drain();
    return timeout != null ? future.timeout(timeout) : future;
  }

  /// Records a completed `card:*` session turn trajectory while deferring telemetry &
  /// retrospective jobs until board transition confirmation (`[D-911]` §3.1).
  void recordCardTurnTrajectory(CardTurnTrajectoryRecord record) {
    if (record.isReviewSession) {
      return;
    }
    final key = _trajectoryKey(record.cardId, record.personaId);
    final acc = _cardTrajectories.putIfAbsent(
      key,
      () => _CardTrajectoryAccumulator(
        cardId: record.cardId,
        personaId: record.personaId,
      ),
    );
    acc.absorb(record);
  }

  /// Unmodifiable snapshot of all in-memory cards.
  List<BoardCard> get cards => List<BoardCard>.unmodifiable(_cards.values);

  /// Looks up a card in memory by [cardId].
  BoardCard? getCard(String cardId) => _cards[cardId];

  /// Returns the cached [JjDriver] for [identity], sharing [repoLockRegistry]'s mutex.
  JjDriver jjDriverForRepo(JjRepositoryIdentity identity) {
    return _jjDriversByRepoKey.putIfAbsent(identity.canonicalStoreKey, () {
      return JjDriver.forWorkspace(
        identity.workspaceRoot,
        jjExecutable: jjExecutable,
        stackedTaskRegistry: stackedTaskRegistry,
        lockRegistry: repoLockRegistry,
      );
    });
  }

  /// Resolves the [JjDriver] backing [card.targetWorkspaceDir], or `null` if unavailable.
  JjDriver? jjDriverForCard(BoardCard card) {
    if (card.targetWorkspaceDir.trim().isEmpty) {
      return null;
    }
    final res = JjRepositoryIdentity.tryResolve(card.targetWorkspaceDir);
    if (!res.ok) {
      return null;
    }
    return jjDriverForRepo(res.value!);
  }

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
    BoardActorType actorType = BoardActorType.human,
    String? actorId,
    String dartExecutable = 'dart',
    Map<String, String>? pubGetEnvironment,
  }) async {
    final res = await _cardMutex.synchronized(() async {
      final trimmedTitle = title.trim();
      if (trimmedTitle.isEmpty) {
        return const SyscallResult<BoardCard>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_CARD_TITLE',
            message: 'Card title must not be empty.',
            recoverable: true,
          ),
        );
      }

      final budgetErr = budget.validate();
      if (budgetErr != null) {
        return SyscallResult<BoardCard>.failure(budgetErr);
      }

      if (maxReworks < 0 || maxReplans < 0) {
        return SyscallResult<BoardCard>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_CARD_LIMITS',
            message:
                'maxReworks ($maxReworks) and maxReplans ($maxReplans) must be >= 0.',
            recoverable: true,
          ),
        );
      }

      String? normalizedModel;
      if (assignedModel != null && assignedModel.trim().isNotEmpty) {
        final parsedModel = ModelIdentifier.parse(assignedModel.trim());
        if (!parsedModel.ok) {
          return SyscallResult<BoardCard>.failure(parsedModel.error!);
        }
        normalizedModel = parsedModel.value!.canonicalId;
      }

      final parsedEffortRes = ReasoningEffort.parseOptional(
        assignedReasoningEffort,
        fieldName: 'assignedReasoningEffort',
      );
      if (!parsedEffortRes.ok) {
        return SyscallResult<BoardCard>.failure(parsedEffortRes.error!);
      }
      final normalizedEffort = parsedEffortRes.value!.effort;

      final cleanAssignee = _normalizeOptional(assigneePersonaId);
      final cleanReviewer = _normalizeOptional(reviewerPersonaId);
      if (cleanAssignee != null &&
          cleanReviewer != null &&
          cleanAssignee.toLowerCase() == cleanReviewer.toLowerCase()) {
        return const SyscallResult<BoardCard>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'REVIEWER_SAME_AS_ASSIGNEE',
            message:
                'reviewerPersonaId must differ from assigneePersonaId to satisfy Segregation of Duties.',
            recoverable: true,
          ),
        );
      }

      late final String effectiveCardId;
      if (cardId != null) {
        final trimmedId = cardId.trim();
        final idErr = BoardCard.validateCardId(trimmedId);
        if (idErr != null) {
          return SyscallResult<BoardCard>.failure(idErr);
        }
        if (_cards.containsKey(trimmedId) ||
            stackedTaskRegistry.getByTaskId(trimmedId) != null) {
          return SyscallResult<BoardCard>.failure(
            SyscallError(
              code: SyscallErrorCode.eexist,
              reason: 'CARD_ALREADY_EXISTS',
              message: 'Board card "$trimmedId" already exists.',
              recoverable: true,
            ),
          );
        }
        effectiveCardId = trimmedId;
      } else {
        do {
          _cardSeq += 1;
          effectiveCardId = 'card_${_cardSeq.toString().padLeft(2, '0')}';
        } while (_cards.containsKey(effectiveCardId) ||
            stackedTaskRegistry.getByTaskId(effectiveCardId) != null);
      }

      BoardCard? parentCard;
      final cleanParentId = _normalizeOptional(parentTaskId);
      if (cleanParentId != null) {
        parentCard = _cards[cleanParentId];
        if (parentCard == null) {
          return SyscallResult<BoardCard>.failure(
            SyscallError(
              code: SyscallErrorCode.enoent,
              reason: 'CARD_NOT_FOUND',
              message: 'Parent card "$cleanParentId" was not found.',
              recoverable: true,
            ),
          );
        }
      }

      final rawTarget = _normalizeOptional(targetWorkspaceDir) ??
          parentCard?.targetWorkspaceDir ??
          defaultTargetWorkspaceDir;
      final normalizedTarget = p.normalize(p.absolute(rawTarget));
      final targetIdentityRes = JjRepositoryIdentity.tryResolve(normalizedTarget);
      if (!targetIdentityRes.ok) {
        return SyscallResult<BoardCard>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'NOT_A_JJ_REPO',
            message:
                'Target workspace "$normalizedTarget" is not a valid Jujutsu repository: ${targetIdentityRes.error!.message}',
            recoverable: true,
          ),
        );
      }
      final targetIdentity = targetIdentityRes.value!;

      String? effectiveBase = _normalizeOptional(baseChangeId);
      if (parentCard != null) {
        final parentIdentityRes =
            JjRepositoryIdentity.tryResolve(parentCard.targetWorkspaceDir);
        if (!parentIdentityRes.ok ||
            parentIdentityRes.value!.canonicalStoreKey !=
                targetIdentity.canonicalStoreKey) {
          return SyscallResult<BoardCard>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'CROSS_REPO_STACK_NOT_ALLOWED',
              message:
                  'Stacked child card "$effectiveCardId" must target the same Jujutsu repository as parent "${parentCard.cardId}".',
              recoverable: true,
            ),
          );
        }
        effectiveBase = parentCard.workingChangeId;
      }

      final jjDriver = jjDriverForRepo(targetIdentity);
      final allocRes = await jjDriver.allocateCardWorkspace(
        cardId: effectiveCardId,
        baseChangeId: effectiveBase,
        description: 'card($effectiveCardId): $trimmedTitle',
        resolvePubOffline: resolvePubOffline,
        dartExecutable: dartExecutable,
        pubGetEnvironment: pubGetEnvironment,
      );
      if (!allocRes.ok) {
        return SyscallResult<BoardCard>.failure(allocRes.error!);
      }
      final ws = allocRes.value!;

      final nowUtc = clock().toUtc().toIso8601String();
      final effectiveState =
          initialState ?? (autoStart ? BoardCardState.ready : BoardCardState.backlog);
      final effectiveActorId = _normalizeOptional(actorId) ?? actorType.wireValue;
      final card = BoardCard(
        cardId: effectiveCardId,
        title: trimmedTitle,
        state: effectiveState,
        parentTaskId: cleanParentId,
        targetWorkspaceDir: targetIdentity.workspaceRoot,
        workspaceName: ws.workspaceName,
        workspaceRoot: ws.workspaceRoot,
        baseChangeId: ws.baseChangeId,
        workingChangeId: ws.workingChangeId,
        commitId: ws.commitId,
        lastSyncedOpId: ws.currentOpId.isEmpty ? null : ws.currentOpId,
        assigneePersonaId: cleanAssignee,
        reviewerPersonaId: cleanReviewer,
        assignedModel: normalizedModel,
        assignedReasoningEffort: normalizedEffort,
        maxReworks: maxReworks,
        maxReplans: maxReplans,
        budget: budget,
        description: description,
        acceptanceCriteria: acceptanceCriteria,
        discussionLog: <BoardDiscussionEntry>[
          BoardDiscussionEntry(
            timestampUtc: nowUtc,
            actorType: actorType.wireValue,
            actorId: effectiveActorId,
            eventKind: 'created',
            toState: effectiveState.wireValue,
            message: 'Created card "$trimmedTitle".',
          ),
        ],
        createdAtUtc: nowUtc,
        updatedAtUtc: nowUtc,
      );

      final saveRes = await store.save(card);
      if (!saveRes.ok) {
        await jjDriver.removeTaskWorkspace(
          workspaceName: ws.workspaceName,
          workspaceRoot: ws.workspaceRoot,
          workingChangeId: ws.workingChangeId,
          abandonChange: true,
        );
        return SyscallResult<BoardCard>.failure(saveRes.error!);
      }

      final savedCard = saveRes.value!;
      _cards[savedCard.cardId] = savedCard;
      stackedTaskRegistry.upsert(savedCard.toStackedTaskNode());
      _emitEvent(
        BoardEvent(
          kind: BoardEventKind.cardCreated,
          cardId: savedCard.cardId,
          card: savedCard,
          toState: savedCard.state,
          personaId: savedCard.assigneePersonaId,
          contextId: 'card:${savedCard.cardId}',
          runPhase: 'task',
          timestampUtc: nowUtc,
        ),
      );
      return SyscallResult<BoardCard>.success(savedCard);
    });

    if (res.ok &&
        autoStart &&
        res.value!.state == BoardCardState.ready &&
        res.value!.assigneePersonaId != null &&
        _actorSessionManager != null) {
      enqueueAutoDispatch(res.value!.cardId);
    }
    return res;
  }

  /// Restores persisted cards from disk and non-destructively reconciles them
  /// with `jj workspace list` and host directories ([D-905] §4.3).
  Future<List<BoardCard>> restoreAndReconcile({
    void Function(String filePath, String error)? onCorruptedFile,
  }) {
    return _cardMutex.synchronized(() async {
      final nowUtc = clock().toUtc().toIso8601String();
      final loaded = await store.loadAll(onCorruptedFile: onCorruptedFile);

      final workingById = <String, BoardCard>{};
      final dirtyIds = <String>{};
      final quarantinedCorruptIds = <String>{};

      // Step 1 & 2: Demote `in_progress` cards to `paused` and preserve all other states.
      for (final card in loaded) {
        final copy = card.copyWith();
        final isCorrupted =
            copy.diagnosticReason?.startsWith('CORRUPTED_CARD_FILE') == true;
        if (isCorrupted) {
          quarantinedCorruptIds.add(copy.cardId);
        }
        if (copy.state == BoardCardState.inProgress) {
          copy.state = BoardCardState.paused;
          copy.updatedAtUtc = nowUtc;
          copy.appendDiscussion(
            BoardDiscussionEntry(
              timestampUtc: nowUtc,
              actorType: BoardActorType.system.wireValue,
              actorId: 'kernel',
              eventKind: 'transition',
              fromState: BoardCardState.inProgress.wireValue,
              toState: BoardCardState.paused.wireValue,
              message: 'Demoted in_progress -> paused on daemon restart.',
            ),
          );
          dirtyIds.add(copy.cardId);
        }
        workingById[copy.cardId] = copy;
        _absorbCardSeq(copy.cardId);
      }

      // Step 3: Register in parent -> child BFS topological order; isolate broken parent links/cycles.
      _cards.clear();
      stackedTaskRegistry.clear();

      final childrenByParent = <String, List<String>>{};
      final queue = Queue<String>();
      final registeredIds = <String>{};

      for (final card in workingById.values) {
        final parentId = card.parentTaskId;
        if (parentId == null) {
          queue.add(card.cardId);
        } else if (workingById.containsKey(parentId)) {
          (childrenByParent[parentId] ??= <String>[]).add(card.cardId);
        }
      }

      final orderedForRegistration = <BoardCard>[];
      while (queue.isNotEmpty) {
        final currentId = queue.removeFirst();
        if (!registeredIds.add(currentId)) {
          continue;
        }
        final card = workingById[currentId]!;
        orderedForRegistration.add(card);
        final children = childrenByParent[currentId];
        if (children != null) {
          for (final childId in children) {
            if (!registeredIds.contains(childId)) {
              queue.add(childId);
            }
          }
        }
      }

      // Register valid DAG cards into StackedTaskRegistry.
      for (final card in orderedForRegistration) {
        _cards[card.cardId] = card;
        if (!quarantinedCorruptIds.contains(card.cardId)) {
          stackedTaskRegistry.upsert(card.toStackedTaskNode());
        }
      }

      // Any card not reached by BFS has either a missing parent or a cycle.
      for (final card in workingById.values) {
        if (registeredIds.contains(card.cardId)) {
          continue;
        }
        if (!quarantinedCorruptIds.contains(card.cardId) &&
            card.state != BoardCardState.failed) {
          card.state = BoardCardState.blocked;
          card.diagnosticReason = 'BROKEN_PARENT_LINK';
          card.updatedAtUtc = nowUtc;
          dirtyIds.add(card.cardId);
        }
        _cards[card.cardId] = card;
      }

      // Step 4: Group active cards (`state != done && state != failed`) by targetWorkspaceDir
      // and reconcile against `jj workspace list` and host directories.
      final groupedByRepo = <String, List<BoardCard>>{};
      final displayTargetByKey = <String, String>{};
      for (final card in _cards.values) {
        if (card.state == BoardCardState.done ||
            card.state == BoardCardState.failed) {
          continue;
        }
        if (card.diagnosticReason == 'BROKEN_PARENT_LINK') {
          continue;
        }
        final targetDir = card.targetWorkspaceDir.trim().isNotEmpty
            ? p.normalize(p.absolute(card.targetWorkspaceDir))
            : defaultTargetWorkspaceDir;
        final key = Platform.isWindows ? targetDir.toLowerCase() : targetDir;
        displayTargetByKey[key] = targetDir;
        (groupedByRepo[key] ??= <BoardCard>[]).add(card);
      }

      for (final entry in groupedByRepo.entries) {
        final targetDir = displayTargetByKey[entry.key]!;
        final repoCards = entry.value;
        final identityRes = JjRepositoryIdentity.tryResolve(targetDir);
        if (!identityRes.ok) {
          // Case C: target repository itself is missing or not a .jj repo.
          for (final card in repoCards) {
            card.state = BoardCardState.blocked;
            card.diagnosticReason = 'WORKSPACE_MISSING_ON_RESTORE';
            card.updatedAtUtc = nowUtc;
            dirtyIds.add(card.cardId);
          }
          continue;
        }

        final jjDriver = jjDriverForRepo(identityRes.value!);
        final listRes = await jjDriver.listWorkspaces();
        final wsByName = <String, Map<String, dynamic>>{};
        if (listRes.ok && listRes.value != null) {
          for (final row in listRes.value!) {
            final name = (row['name'] as String?)?.trim();
            if (name != null && name.isNotEmpty) {
              wsByName[name] = row;
            }
          }
        }

        for (final card in repoCards) {
          final wsInfo = wsByName[card.workspaceName];
          final dirExists = card.workspaceRoot.trim().isNotEmpty &&
              Directory(card.workspaceRoot).existsSync();

          if (wsInfo != null && dirExists) {
            // Case A: Registered in `jj workspace list` AND host directory exists.
            // Reconcile any stale card working copy caused by sibling card writes on main `@` ([D-905], [D-912]).
            if (Directory(p.join(card.workspaceRoot, '.jj')).existsSync()) {
              await jjDriver.updateStaleWorkspace(
                repositoryPath: card.workspaceRoot,
              );
            }
            var changed = false;
            final wsChangeId = (wsInfo['change_id'] as String?)?.trim() ?? '';
            final wsCommitId = (wsInfo['commit_id'] as String?)?.trim() ?? '';
            if (wsChangeId.isNotEmpty && wsChangeId != card.workingChangeId) {
              card.workingChangeId = wsChangeId;
              changed = true;
            }
            if (wsCommitId.isNotEmpty && wsCommitId != card.commitId) {
              card.commitId = wsCommitId;
              changed = true;
            }

            if (card.workingChangeId.isNotEmpty) {
              final conflictRes = await jjDriver.inspectConflictsNonDestructive(
                rev: card.workingChangeId,
                repositoryPath: card.workspaceRoot,
                namespaceOverride:
                    VfsNamespace(workspaceHostRoot: card.workspaceRoot),
              );
              if (conflictRes.ok && conflictRes.value != null) {
                final info = conflictRes.value!;
                final inspectedCommit =
                    (info['commitId'] as String?)?.trim() ?? '';
                final hasConflicts = info['hasConflicts'] == true;
                final files =
                    (info['files'] as List<dynamic>).cast<String>();
                if (inspectedCommit.isNotEmpty &&
                    inspectedCommit != card.commitId) {
                  card.commitId = inspectedCommit;
                  changed = true;
                }
                if (card.hasConflicts != hasConflicts ||
                    !_stringListsEqual(card.conflictedFiles, files)) {
                  card.hasConflicts = hasConflicts;
                  card.conflictedFiles = List<String>.from(files);
                  changed = true;
                }
                if (hasConflicts && card.state != BoardCardState.conflict) {
                  card.state = BoardCardState.conflict;
                  changed = true;
                }
              }
            }

            if (changed) {
              card.updatedAtUtc = nowUtc;
              dirtyIds.add(card.cardId);
            }
          } else {
            // Case B: Host workspace directory or registration missing; try auto-reattach if change survives.
            var reattached = false;
            if (card.workingChangeId.trim().isNotEmpty &&
                card.workspaceRoot.trim().isNotEmpty) {
              final reattachRes = await jjDriver.reattachCardWorkspace(
                workspaceName: card.workspaceName,
                workspaceRoot: card.workspaceRoot,
                targetChangeId: card.workingChangeId,
              );
              if (reattachRes.ok && reattachRes.value != null) {
                final ws = reattachRes.value!;
                card.workingChangeId = ws.workingChangeId;
                card.commitId = ws.commitId;
                if (ws.currentOpId.isNotEmpty) {
                  card.lastSyncedOpId = ws.currentOpId;
                }
                if (card.diagnosticReason == 'WORKSPACE_MISSING_ON_RESTORE') {
                  card.diagnosticReason = null;
                }
                final conflictRes =
                    await jjDriver.inspectConflictsNonDestructive(
                  rev: card.workingChangeId,
                  repositoryPath: card.workspaceRoot,
                  namespaceOverride:
                      VfsNamespace(workspaceHostRoot: card.workspaceRoot),
                );
                if (conflictRes.ok && conflictRes.value != null) {
                  final info = conflictRes.value!;
                  card.hasConflicts = info['hasConflicts'] == true;
                  card.conflictedFiles = List<String>.from(
                    (info['files'] as List<dynamic>).cast<String>(),
                  );
                  if (card.hasConflicts &&
                      card.state != BoardCardState.conflict) {
                    card.state = BoardCardState.conflict;
                  }
                }
                card.updatedAtUtc = nowUtc;
                dirtyIds.add(card.cardId);
                reattached = true;
              }
            }

            if (!reattached) {
              // Case C: Change or workspace cannot be recovered -> isolate as blocked.
              card.state = BoardCardState.blocked;
              card.diagnosticReason = 'WORKSPACE_MISSING_ON_RESTORE';
              card.updatedAtUtc = nowUtc;
              dirtyIds.add(card.cardId);
            }
          }
        }
      }

      // Step 5: Persist dirty non-corrupted cards and sync StackedTaskRegistry.
      for (final cardId in dirtyIds) {
        if (quarantinedCorruptIds.contains(cardId)) {
          // Preserve corrupted disk file untouched for human inspection ([D-903] §2.3).
          continue;
        }
        final card = _cards[cardId];
        if (card == null) {
          continue;
        }
        final saveRes = await store.save(card);
        if (saveRes.ok && saveRes.value != null) {
          _cards[cardId] = saveRes.value!;
        }
      }

      for (final card in _cards.values) {
        if (!quarantinedCorruptIds.contains(card.cardId) &&
            card.diagnosticReason != 'BROKEN_PARENT_LINK') {
          stackedTaskRegistry.upsert(card.toStackedTaskNode());
        }
      }

      _restored = true;
      return List<BoardCard>.unmodifiable(_cards.values);
    });
  }

  /// Snapshots [cardId]'s workspace and cascades rebase + `jj workspace update-stale`
  /// in BFS topological order to all stacked descendants ([D-905] §4.2).
  Future<SyscallResult<BoardCascadeResult>> syncCardAndCascade(String cardId) {
    return _cardMutex.synchronized(() async {
      final parentCard = _cards[cardId];
      if (parentCard == null) {
        return SyscallResult<BoardCascadeResult>.failure(_cardNotFound(cardId));
      }
      final jjDriver = jjDriverForCard(parentCard);
      if (jjDriver == null) {
        return SyscallResult<BoardCascadeResult>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'NOT_A_JJ_REPO',
            message:
                'Repository "${parentCard.targetWorkspaceDir}" for card "$cardId" is unavailable.',
            recoverable: true,
          ),
        );
      }

      final nowUtc = clock().toUtc().toIso8601String();
      final parentNode =
          stackedTaskRegistry.getByTaskId(cardId) ?? parentCard.toStackedTaskNode();
      final descendantNodes =
          stackedTaskRegistry.descendantsInTopologicalOrder(cardId);

      // Snapshot parent workspace first via syncTaskWorkspaceAndCascade with no descendants
      // (so any explicit rebase needed after reattach happens before update-stale).
      final parentSyncRes = await jjDriver.syncTaskWorkspaceAndCascade(
        taskNode: parentNode,
        descendants: const <StackedTaskNode>[],
      );
      if (!parentSyncRes.ok) {
        return SyscallResult<BoardCascadeResult>.failure(parentSyncRes.error!);
      }
      var latestOpId = parentSyncRes.value!.opId;

      // Sync parent card metadata non-destructively (preserving BoardCardState unless conflicted).
      parentCard.commitId = parentNode.commitId;
      parentCard.hasConflicts = parentNode.hasConflicts;
      parentCard.conflictedFiles = List<String>.from(parentNode.conflictedFiles);
      if (latestOpId.isNotEmpty) {
        parentCard.lastSyncedOpId = latestOpId;
      }
      if (parentCard.hasConflicts) {
        parentCard.state = BoardCardState.conflict;
      }
      parentCard.updatedAtUtc = nowUtc;
      final parentSave = await store.save(parentCard);
      if (parentSave.ok && parentSave.value != null) {
        _cards[cardId] = parentSave.value!;
      }
      stackedTaskRegistry.upsert(_cards[cardId]!.toStackedTaskNode());

      // Cascade BFS order (children -> grandchildren).
      final cascadedCards = <BoardCard>[];
      for (final descNode in descendantNodes) {
        final descCard = _cards[descNode.taskId];
        if (descCard == null) {
          continue;
        }
        final directParent =
            descCard.parentTaskId != null ? _cards[descCard.parentTaskId!] : null;

        // If descendant's recorded base diverged from its parent's current workingChangeId
        // (e.g., after reattach), explicitly rebase onto the parent before update-stale.
        if (directParent != null &&
            descCard.baseChangeId.isNotEmpty &&
            directParent.workingChangeId.isNotEmpty &&
            descCard.baseChangeId != directParent.workingChangeId) {
          final rebaseRes = await jjDriver.rebaseRevision(
            sourceRev: descCard.workingChangeId,
            destinationRev: directParent.workingChangeId,
            workspaceRoot: descCard.workspaceRoot,
          );
          if (!rebaseRes.ok) {
            return SyscallResult<BoardCascadeResult>.failure(rebaseRes.error!);
          }
          descCard.baseChangeId = directParent.workingChangeId;
          descNode.baseChangeId = directParent.workingChangeId;
          if (rebaseRes.value != null && rebaseRes.value!.isNotEmpty) {
            latestOpId = rebaseRes.value!;
          }
        } else {
          // Run update-stale on descendant workspace without mutating BoardCardState arbitrarily.
          final staleRes = await jjDriver.syncTaskWorkspaceAndCascade(
            taskNode: descNode,
            descendants: const <StackedTaskNode>[],
          );
          if (!staleRes.ok) {
            return SyscallResult<BoardCascadeResult>.failure(staleRes.error!);
          }
          if (staleRes.value!.opId.isNotEmpty) {
            latestOpId = staleRes.value!.opId;
          }
        }

        // Inspect conflicts non-destructively so non-conflict states are preserved.
        final conflictRes = await jjDriver.inspectConflictsNonDestructive(
          rev: descCard.workingChangeId,
          repositoryPath: descCard.workspaceRoot,
          namespaceOverride:
              VfsNamespace(workspaceHostRoot: descCard.workspaceRoot),
        );
        if (!conflictRes.ok) {
          return SyscallResult<BoardCascadeResult>.failure(conflictRes.error!);
        }
        final info = conflictRes.value!;
        final newCommitId = (info['commitId'] as String?)?.trim() ?? '';
        final hasConflicts = info['hasConflicts'] == true;
        final files = (info['files'] as List<dynamic>).cast<String>();

        if (newCommitId.isNotEmpty) {
          descCard.commitId = newCommitId;
        }
        descCard.hasConflicts = hasConflicts;
        descCard.conflictedFiles = List<String>.from(files);
        if (latestOpId.isNotEmpty) {
          descCard.lastSyncedOpId = latestOpId;
        }
        if (hasConflicts) {
          descCard.state = BoardCardState.conflict;
        }
        descCard.updatedAtUtc = nowUtc;

        final savedDescRes = await store.save(descCard);
        final savedDesc = savedDescRes.ok && savedDescRes.value != null
            ? savedDescRes.value!
            : descCard;
        _cards[savedDesc.cardId] = savedDesc;
        stackedTaskRegistry.upsert(savedDesc.toStackedTaskNode());
        cascadedCards.add(savedDesc);
      }

      return SyscallResult<BoardCascadeResult>.success(
        BoardCascadeResult(
          card: _cards[cardId]!,
          cascadedCards: List<BoardCard>.unmodifiable(cascadedCards),
          opId: latestOpId,
        ),
      );
    });
  }

  /// Kernel/runtime-only method recording a Bot [personaId] as having mutated
  /// [cardId]'s workspace and atomically persisting to [store] ([D-906] §5.1).
  Future<SyscallResult<BoardCard>> recordImplementer(
    String cardId,
    String personaId,
  ) {
    return _cardMutex.synchronized(() async {
      final card = _cards[cardId];
      if (card == null) {
        return SyscallResult<BoardCard>.failure(_cardNotFound(cardId));
      }
      final trimmed = personaId.trim();
      if (trimmed.isEmpty || trimmed.toLowerCase() == 'human') {
        return SyscallResult<BoardCard>.success(card);
      }
      final added = card.recordImplementer(trimmed);
      if (!added) {
        return SyscallResult<BoardCard>.success(card);
      }
      card.updatedAtUtc = clock().toUtc().toIso8601String();
      final saveRes = await store.save(card);
      if (!saveRes.ok) {
        return SyscallResult<BoardCard>.failure(saveRes.error!);
      }
      _cards[cardId] = saveRes.value!;
      return SyscallResult<BoardCard>.success(saveRes.value!);
    });
  }

  /// Evaluates and commits a card state transition through [BoardStateMachine] ([D-906] §5.2).
  ///
  /// Side-effect boundary ([D-901] §4.3):
  /// - If [BoardStateMachine.evaluateTransition] rejects (e.g., `SEGREGATION_OF_DUTIES_VIOLATION`,
  ///   `CARD_HAS_CONFLICTS`, `INVALID_BOARD_TRANSITION`, `EMPTY_REWORK_COMMENT`), ZERO disk writes,
  ///   ZERO memory mutations, ZERO events, and ZERO post-transition callbacks occur.
  /// - [onTransitionCommitted] is invoked strictly AFTER `_cardMutex` is released.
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
    final res = await _cardMutex.synchronized(() async {
      final card = _cards[cardId];
      if (card == null) {
        return SyscallResult<BoardTransitionOutcome>.failure(
          _cardNotFound(cardId),
        );
      }

      BoardCard candidate = card;
      if (toState == BoardCardState.done &&
          refreshConflictsBeforeDone &&
          card.workingChangeId.isNotEmpty &&
          card.workspaceRoot.isNotEmpty &&
          Directory(card.workspaceRoot).existsSync()) {
        final jjDriver = jjDriverForCard(card);
        if (jjDriver != null) {
          final conflictRes = await jjDriver.inspectConflictsNonDestructive(
            rev: card.workingChangeId,
            repositoryPath: card.workspaceRoot,
            namespaceOverride:
                VfsNamespace(workspaceHostRoot: card.workspaceRoot),
          );
          if (conflictRes.ok && conflictRes.value != null) {
            final info = conflictRes.value!;
            final hasConflicts = info['hasConflicts'] == true;
            final files = (info['files'] as List<dynamic>).cast<String>();
            if (hasConflicts != card.hasConflicts ||
                !_stringListsEqual(card.conflictedFiles, files)) {
              candidate = card.copyWith(
                hasConflicts: hasConflicts,
                conflictedFiles: files,
              );
            }
          }
        }
      }

      final evalRes = BoardStateMachine.evaluateTransition(
        card: candidate,
        toState: toState,
        actorType: actorType,
        actorPersonaId: actorPersonaId,
        comment: comment,
        isReplanBlocker: isReplanBlocker,
        pendingInput: pendingInput,
        nowUtc: clock(),
      );
      if (!evalRes.ok) {
        // Strict zero-side-effect rejection boundary ([D-901] §4.3).
        return evalRes;
      }

      final outcome = evalRes.value!;
      final saveRes = await store.save(outcome.card);
      if (!saveRes.ok) {
        return SyscallResult<BoardTransitionOutcome>.failure(saveRes.error!);
      }

      final persistedCard = saveRes.value!;
      final committedOutcome = BoardTransitionOutcome(
        card: persistedCard,
        fromState: outcome.fromState,
        toState: outcome.toState,
        discussionEntry: outcome.discussionEntry,
        wasRework: outcome.wasRework,
        wasEscalatedToNeedsInput: outcome.wasEscalatedToNeedsInput,
        escalationReason: outcome.escalationReason,
      );

      _cards[cardId] = persistedCard;
      stackedTaskRegistry.upsert(persistedCard.toStackedTaskNode());
      _emitEvent(
        BoardEvent(
          kind: BoardEventKind.cardTransitioned,
          cardId: cardId,
          card: persistedCard,
          fromState: committedOutcome.fromState,
          toState: committedOutcome.toState,
          personaId: _normalizeOptional(actorPersonaId) ??
              persistedCard.assigneePersonaId,
          contextId: 'card:$cardId',
          runPhase: 'task',
          timestampUtc: committedOutcome.discussionEntry.timestampUtc,
          details: <String, dynamic>{
            'actorType': actorType.wireValue,
            'wasRework': committedOutcome.wasRework,
            'wasEscalatedToNeedsInput':
                committedOutcome.wasEscalatedToNeedsInput,
            if (committedOutcome.escalationReason != null)
              'escalationReason': committedOutcome.escalationReason,
          },
        ),
      );

      return SyscallResult<BoardTransitionOutcome>.success(committedOutcome);
    });

    if (res.ok) {
      final committed = res.value!;
      await _handleConfirmedTransitionLearning(committed, comment: comment);
      if (onTransitionCommitted != null) {
        await onTransitionCommitted!(committed);
      }
      if (_actorSessionManager != null &&
          committed.card.assigneePersonaId != null) {
        if (committed.toState == BoardCardState.ready) {
          enqueueAutoDispatch(committed.card.cardId);
        } else if (committed.wasRework &&
            committed.toState == BoardCardState.inProgress) {
          enqueueAutoDispatch(committed.card.cardId, reworkComment: comment);
        } else if (committed.fromState == BoardCardState.paused &&
            committed.toState == BoardCardState.inProgress) {
          enqueueAutoDispatch(committed.card.cardId);
        }
      }
    }
    return res;
  }

  /// Enqueues an asynchronous `BoardEventBus` implementation dispatch for [cardId]
  /// and returns immediately without waiting for the LLM run to finish (`[D-910]`, `TA-P4-05`).
  void enqueueAutoDispatch(
    String cardId, {
    String? reworkComment,
  }) {
    if (_disposed || _actorSessionManager == null) {
      return;
    }
    _queuedCardEvents.add(
      _BoardDispatchTask(
        kind: _BoardDispatchKind.implement,
        cardId: cardId,
        reworkComment: reworkComment,
      ),
    );
    unawaited(_pumpEventBus());
  }

  /// Enqueues an asynchronous independent review session (`card:<cardId>:review`) for [cardId] (`[D-910]`).
  void enqueueReviewDispatch(String cardId) {
    if (_disposed || _actorSessionManager == null) {
      return;
    }
    _queuedCardEvents.add(
      _BoardDispatchTask(
        kind: _BoardDispatchKind.review,
        cardId: cardId,
      ),
    );
    unawaited(_pumpEventBus());
  }

  /// Answers a `needs_input` card, updates optional [updatedBudget], persists `in_progress`,
  /// and transparently resumes the underlying session across daemon restarts in both
  /// Mode B/C and Mode A (`[D-912]` §4.2(4), `RV-005`).
  Future<SyscallResult<BoardCard>> answerCardInput({
    required String cardId,
    required String answerText,
    String? selectedOption,
    CardBudget? updatedBudget,
    bool wait = false,
  }) async {
    final trimmedAnswer = answerText.trim();
    final trimmedOption = selectedOption?.trim() ?? '';
    if (trimmedAnswer.isEmpty && trimmedOption.isEmpty) {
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

    if (updatedBudget != null) {
      final budgetErr = updatedBudget.validate();
      if (budgetErr != null) {
        return SyscallResult<BoardCard>.failure(budgetErr);
      }
    }

    late final BoardCard savedCard;
    late final CardResumeTarget resumeTarget;
    final prepRes = await _cardMutex.synchronized(() async {
      final card = _cards[cardId];
      if (card == null) {
        return SyscallResult<BoardCard>.failure(_cardNotFound(cardId));
      }
      if (card.state != BoardCardState.needsInput) {
        return SyscallResult<BoardCard>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'CARD_NOT_AWAITING_INPUT',
            message:
                'Card "$cardId" is in state "${card.state.wireValue}", not "needs_input".',
            recoverable: true,
          ),
        );
      }

      final nowUtc = clock().toUtc().toIso8601String();
      resumeTarget = ActorSessionManager.resolveCardResumeTarget(
        card: card,
        agentHomeDir: agentHomeDir,
      );

      if (updatedBudget != null) {
        card.budget = card.budget.copyWith(
          maxTotalTokens: updatedBudget.maxTotalTokens,
          maxUncachedPromptTokens: updatedBudget.maxUncachedPromptTokens,
          maxCostMicroUsd: updatedBudget.maxCostMicroUsd,
        );
      }

      card.pendingInput = null;
      card.state = BoardCardState.inProgress;
      card.updatedAtUtc = nowUtc;
      final summaryMsg = trimmedOption.isNotEmpty && trimmedAnswer.isNotEmpty
          ? '[$trimmedOption] $trimmedAnswer'
          : (trimmedOption.isNotEmpty ? '[$trimmedOption]' : trimmedAnswer);
      card.appendDiscussion(
        BoardDiscussionEntry(
          timestampUtc: nowUtc,
          actorType: BoardActorType.human.wireValue,
          actorId: BoardActorType.human.wireValue,
          eventKind: 'answered',
          fromState: BoardCardState.needsInput.wireValue,
          toState: BoardCardState.inProgress.wireValue,
          message: summaryMsg,
        ),
      );

      final saveRes = await store.save(card);
      if (!saveRes.ok) {
        return SyscallResult<BoardCard>.failure(saveRes.error!);
      }
      savedCard = saveRes.value!;
      _cards[cardId] = savedCard;
      stackedTaskRegistry.upsert(savedCard.toStackedTaskNode());
      _emitEvent(
        BoardEvent(
          kind: BoardEventKind.cardTransitioned,
          cardId: cardId,
          card: savedCard,
          fromState: BoardCardState.needsInput,
          toState: BoardCardState.inProgress,
          personaId: savedCard.assigneePersonaId ?? resumeTarget.personaId,
          contextId: resumeTarget.contextId,
          runPhase: 'task',
          timestampUtc: nowUtc,
          details: const <String, dynamic>{'answered': true},
        ),
      );
      return SyscallResult<BoardCard>.success(savedCard);
    });

    if (!prepRes.ok) {
      return prepRes;
    }

    if (_actorSessionManager == null) {
      return SyscallResult<BoardCard>.success(savedCard);
    }

    final doneCompleter = wait ? Completer<BoardCard>() : null;
    _queuedCardEvents.add(
      _BoardDispatchTask(
        kind: _BoardDispatchKind.resumeAnswer,
        cardId: cardId,
        answerText: trimmedAnswer,
        selectedOption: trimmedOption.isEmpty ? null : trimmedOption,
        resumeTarget: resumeTarget,
        completionCompleter: doneCompleter,
      ),
    );
    unawaited(_pumpEventBus());

    if (doneCompleter != null) {
      final finalCard = await doneCompleter.future;
      return SyscallResult<BoardCard>.success(finalCard);
    }
    return SyscallResult<BoardCard>.success(savedCard);
  }

  /// Explicitly deletes a leaf card, removing its `jj workspace` and persisted file ([D-905] §4.1).
  ///
  /// Rejects with `ECONFLICT: TASK_HAS_DESCENDANTS` if any child cards exist.
  Future<SyscallResult<bool>> deleteCard(
    String cardId, {
    bool abandonChange = false,
  }) {
    return _cardMutex.synchronized(() async {
      final card = _cards[cardId];
      if (card == null) {
        return SyscallResult<bool>.failure(_cardNotFound(cardId));
      }

      final descendantErr = _checkNoDescendants(cardId);
      if (descendantErr != null) {
        return SyscallResult<bool>.failure(descendantErr);
      }

      if (stackedTaskRegistry.getByTaskId(cardId) != null) {
        final remRes = stackedTaskRegistry.remove(cardId);
        if (!remRes.ok) {
          return SyscallResult<bool>.failure(remRes.error!);
        }
      }

      final jjDriver = jjDriverForCard(card);
      if (jjDriver != null && card.workspaceRoot.trim().isNotEmpty) {
        await jjDriver.removeTaskWorkspace(
          workspaceName: card.workspaceName,
          workspaceRoot: card.workspaceRoot,
          workingChangeId: card.workingChangeId,
          abandonChange: abandonChange,
        );
      }

      final delRes = await store.delete(cardId);
      if (!delRes.ok) {
        return SyscallResult<bool>.failure(delRes.error!);
      }

      _cards.remove(cardId);
      _emitEvent(
        BoardEvent(
          kind: BoardEventKind.cardDeleted,
          cardId: cardId,
          fromState: card.state,
          personaId: card.assigneePersonaId,
          contextId: 'card:$cardId',
          runPhase: 'task',
          timestampUtc: clock().toUtc().toIso8601String(),
        ),
      );
      return const SyscallResult<bool>.success(true);
    });
  }

  /// Archives a `done` leaf card by reclaiming its isolated `jj workspace` while
  /// keeping its persisted card record ([D-905] §4.1(3)).
  Future<SyscallResult<BoardCard>> archiveCard(
    String cardId, {
    bool abandonChange = false,
  }) {
    return _cardMutex.synchronized(() async {
      final card = _cards[cardId];
      if (card == null) {
        return SyscallResult<BoardCard>.failure(_cardNotFound(cardId));
      }
      if (card.state != BoardCardState.done) {
        return SyscallResult<BoardCard>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'INVALID_BOARD_TRANSITION',
            message:
                'Card "$cardId" must be in state "done" before archiving its workspace (current: "${card.state.wireValue}").',
            recoverable: true,
          ),
        );
      }
      final descendantErr = _checkNoDescendants(cardId);
      if (descendantErr != null) {
        return SyscallResult<BoardCard>.failure(descendantErr);
      }

      final jjDriver = jjDriverForCard(card);
      if (jjDriver != null && card.workspaceRoot.trim().isNotEmpty) {
        await jjDriver.removeTaskWorkspace(
          workspaceName: card.workspaceName,
          workspaceRoot: card.workspaceRoot,
          workingChangeId: card.workingChangeId,
          abandonChange: abandonChange,
        );
      }

      final nowUtc = clock().toUtc().toIso8601String();
      card.updatedAtUtc = nowUtc;
      card.appendDiscussion(
        BoardDiscussionEntry(
          timestampUtc: nowUtc,
          actorType: BoardActorType.system.wireValue,
          actorId: 'kernel',
          eventKind: 'note',
          fromState: card.state.wireValue,
          toState: card.state.wireValue,
          message: 'Archived completed card and reclaimed isolated workspace.',
        ),
      );
      final saveRes = await store.save(card);
      if (!saveRes.ok) {
        return SyscallResult<BoardCard>.failure(saveRes.error!);
      }
      _cards[cardId] = saveRes.value!;
      return SyscallResult<BoardCard>.success(saveRes.value!);
    });
  }

  /// Updates the [CardBudget] limits for [cardId] (e.g., when a human increases budget
  /// on `board_answer_input`) and persists atomically ([D-908], [D-912]).
  Future<SyscallResult<BoardCard>> updateCardBudget(
    String cardId,
    CardBudget nextBudget,
  ) {
    return _cardMutex.synchronized(() async {
      final err = nextBudget.validate();
      if (err != null) {
        return SyscallResult<BoardCard>.failure(err);
      }
      final card = _cards[cardId];
      if (card == null) {
        return SyscallResult<BoardCard>.failure(_cardNotFound(cardId));
      }
      card.budget = nextBudget;
      card.updatedAtUtc = clock().toUtc().toIso8601String();
      final saveRes = await store.save(card);
      if (!saveRes.ok) {
        return SyscallResult<BoardCard>.failure(saveRes.error!);
      }
      _cards[cardId] = saveRes.value!;
      return SyscallResult<BoardCard>.success(saveRes.value!);
    });
  }

  /// Accumulates Run consumption deltas onto the LATEST persisted [BoardCard] and,
  /// when [quotaExceededError] is non-null, transitions safely to `needs_input`
  /// (`escalationReason: 'QUOTA_EXCEEDED'`) without rolling back workspace changes ([D-908]).
  Future<SyscallResult<BoardCard>> settleCardBudgetRun({
    required String cardId,
    required int deltaTotalTokens,
    required int deltaUncachedPromptTokens,
    required int deltaCostMicroUsd,
    SyscallError? quotaExceededError,
    String? sessionKey,
  }) {
    return _cardMutex.synchronized(() async {
      final current = _cards[cardId];
      if (current == null) {
        return SyscallResult<BoardCard>.failure(_cardNotFound(cardId));
      }

      final nowUtc = clock().toUtc().toIso8601String();
      final nextBudget = current.budget.addUsage(
        totalTokens: deltaTotalTokens,
        uncachedPromptTokens: deltaUncachedPromptTokens,
        costMicroUsd: deltaCostMicroUsd,
      );
      current.budget = nextBudget;
      current.updatedAtUtc = nowUtc;

      BoardCardState? prevStateForEvent;
      if (quotaExceededError != null) {
        prevStateForEvent = current.state;
        final effectiveSessionKey = _normalizeOptional(sessionKey) ??
            '${current.assigneePersonaId ?? 'default'}::card:${current.cardId}';
        final summary = 'reason=${quotaExceededError.reason}; '
            'consumedTotalTokens=${nextBudget.consumedTotalTokens}/${nextBudget.maxTotalTokens ?? "unlimited"}; '
            'consumedUncachedPromptTokens=${nextBudget.consumedUncachedPromptTokens}/${nextBudget.maxUncachedPromptTokens ?? "unlimited"}; '
            'consumedCostMicroUsd=${nextBudget.consumedCostMicroUsd}/${nextBudget.maxCostMicroUsd ?? "unlimited"}';
        final prompt = PendingInputPrompt(
          question:
              'Card execution budget exceeded (${quotaExceededError.reason}): ${quotaExceededError.message}',
          options: const <String>[
            'Increase budget and continue',
            'Wrap up with current changes',
            'Pause card',
          ],
          contextSummary: summary,
          sessionKey: effectiveSessionKey,
          escalationReason: PendingInputPrompt.reasonQuotaExceeded,
          requestedAtUtc: nowUtc,
        );
        current.state = BoardCardState.needsInput;
        current.pendingInput = prompt;
        current.appendDiscussion(
          BoardDiscussionEntry(
            timestampUtc: nowUtc,
            actorType: BoardActorType.system.wireValue,
            actorId: 'kernel',
            eventKind: 'budget_exceeded',
            fromState: prevStateForEvent.wireValue,
            toState: BoardCardState.needsInput.wireValue,
            message:
                'Budget exceeded (${quotaExceededError.reason}): $summary. Workspace changes preserved.',
          ),
        );
      }

      final saveRes = await store.save(current);
      if (!saveRes.ok) {
        return SyscallResult<BoardCard>.failure(saveRes.error!);
      }
      final saved = saveRes.value!;
      _cards[cardId] = saved;
      stackedTaskRegistry.upsert(saved.toStackedTaskNode());

      if (quotaExceededError != null) {
        _emitEvent(
          BoardEvent(
            kind: BoardEventKind.cardBudgetExceeded,
            cardId: cardId,
            card: saved,
            fromState: prevStateForEvent,
            toState: BoardCardState.needsInput,
            personaId: saved.assigneePersonaId,
            contextId: 'card:$cardId',
            runPhase: 'task',
            timestampUtc: nowUtc,
            details: <String, dynamic>{
              'reason': quotaExceededError.reason,
              'code': quotaExceededError.code.codeName,
              'budget': saved.budget.toJson(),
            },
          ),
        );
      }
      return SyscallResult<BoardCard>.success(saved);
    });
  }

  /// Bidirectionally synchronizes a legacy [StackedTaskNode] mutation (`stack_create`,
  /// `stack_update`, `stack_edit`, `boundTask` completion, `tx_squash`) into the
  /// persistent [BoardCardStore] ([D-905] §4.1, [D-906] §5.1).
  Future<void> syncFromTaskNode(
    String taskId, {
    String? actorPersonaId,
    bool isMutatingEdit = false,
    BoardCardState? explicitState,
  }) {
    return _cardMutex.synchronized(() async {
      final node = stackedTaskRegistry.getByTaskId(taskId);
      if (node == null) {
        return;
      }

      final nowUtc = clock().toUtc().toIso8601String();
      final existing = _cards[taskId];
      final cleanActor = _normalizeOptional(actorPersonaId);
      final shouldRecordBotImplementer = isMutatingEdit &&
          cleanActor != null &&
          cleanActor.toLowerCase() != 'human';

      if (existing == null) {
        final targetDir = _inferTargetWorkspaceDir(node.workspaceRoot);
        final cardState =
            explicitState ?? BoardCardState.fromStackedTaskState(node.state);
        final created = BoardCard(
          cardId: node.taskId,
          title: node.title,
          state: cardState,
          parentTaskId: node.parentTaskId,
          targetWorkspaceDir: targetDir,
          workspaceName: node.workspaceName,
          workspaceRoot: node.workspaceRoot,
          baseChangeId: node.baseChangeId,
          workingChangeId: node.workingChangeId,
          commitId: node.commitId,
          lastSyncedOpId: node.lastSyncedOpId,
          hasConflicts: node.hasConflicts,
          conflictedFiles: List<String>.from(node.conflictedFiles),
          assignedModel: node.assignedModel,
          assignedReasoningEffort: node.assignedReasoningEffort,
          implementedByPersonaIds: shouldRecordBotImplementer
              ? <String>[cleanActor]
              : const <String>[],
          description: node.description,
          createdAtUtc: nowUtc,
          updatedAtUtc: nowUtc,
        );
        final saveRes = await store.save(created);
        if (saveRes.ok && saveRes.value != null) {
          _cards[taskId] = saveRes.value!;
          _emitEvent(
            BoardEvent(
              kind: BoardEventKind.cardCreated,
              cardId: taskId,
              card: saveRes.value!,
              toState: saveRes.value!.state,
              contextId: 'card:$taskId',
              runPhase: 'task',
              timestampUtc: nowUtc,
            ),
          );
        }
        return;
      }

      existing.title = node.title;
      existing.description = node.description;
      existing.baseChangeId = node.baseChangeId;
      existing.workingChangeId = node.workingChangeId;
      existing.commitId = node.commitId;
      existing.assignedModel = node.assignedModel;
      existing.assignedReasoningEffort = node.assignedReasoningEffort;
      existing.hasConflicts = node.hasConflicts;
      existing.conflictedFiles = List<String>.from(node.conflictedFiles);
      existing.lastSyncedOpId = node.lastSyncedOpId;
      if (explicitState != null) {
        existing.state = explicitState;
      } else {
        final projectedExisting = existing.state.toStackedTaskState();
        if (node.state != projectedExisting) {
          existing.state = BoardCardState.fromStackedTaskState(node.state);
        }
      }
      if (shouldRecordBotImplementer) {
        existing.recordImplementer(cleanActor);
      }
      existing.updatedAtUtc = nowUtc;

      final saveRes = await store.save(existing);
      if (saveRes.ok && saveRes.value != null) {
        _cards[taskId] = saveRes.value!;
        _emitEvent(
          BoardEvent(
            kind: BoardEventKind.cardUpdated,
            cardId: taskId,
            card: saveRes.value!,
            toState: saveRes.value!.state,
            personaId: saveRes.value!.assigneePersonaId,
            contextId: 'card:$taskId',
            runPhase: 'task',
            timestampUtc: nowUtc,
          ),
        );
      }
    });
  }

  /// Disposes coordinator resources WITHOUT deleting persisted card `jj workspace`s ([D-905] §4.1).
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _queuedCardEvents.clear();
    _notifyIdleIfNeeded();
    await stackedTaskManager.dispose();
    await _eventController.close();
    await _teamEventController.close();
  }

  Future<void> _pumpEventBus() async {
    if (_drainingQueue || _disposed) {
      return;
    }
    _drainingQueue = true;
    try {
      while (!_disposed && _queuedCardEvents.isNotEmpty) {
        // Find the first queued task whose cardId is not currently active.
        _BoardDispatchTask? nextTask;
        final skipped = <_BoardDispatchTask>[];
        while (_queuedCardEvents.isNotEmpty) {
          final candidate = _queuedCardEvents.removeFirst();
          if (_activeCardIds.contains(candidate.cardId)) {
            skipped.add(candidate);
          } else {
            nextTask = candidate;
            break;
          }
        }
        // Put skipped tasks back at the front in their original arrival order.
        for (var i = skipped.length - 1; i >= 0; i--) {
          _queuedCardEvents.addFirst(skipped[i]);
        }
        if (nextTask == null) {
          break;
        }
        _launchDispatchTask(nextTask);
      }
    } finally {
      _drainingQueue = false;
      _notifyIdleIfNeeded();
    }
  }

  void _launchDispatchTask(_BoardDispatchTask task) {
    _activeCardIds.add(task.cardId);
    _activeCardRunCount += 1;

    Future<void> runner() async {
      try {
        switch (task.kind) {
          case _BoardDispatchKind.implement:
            await _executeCardImplementation(task);
          case _BoardDispatchKind.review:
            await _executeCardReview(task);
          case _BoardDispatchKind.resumeAnswer:
            await _executeResumeAfterAnswer(task);
        }
      } on Object catch (e) {
        stderr.writeln(
          '[board_event_bus] Unhandled error for card "${task.cardId}": $e',
        );
      } finally {
        _activeCardRunCount -= 1;
        _activeCardIds.remove(task.cardId);
        if (task.completionCompleter != null &&
            !task.completionCompleter!.isCompleted) {
          final latest = _cards[task.cardId];
          if (latest != null) {
            task.completionCompleter!.complete(latest);
          } else {
            task.completionCompleter!.completeError(
              StateError('Card "${task.cardId}" disappeared during execution.'),
            );
          }
        }
        if (!_disposed && _queuedCardEvents.isNotEmpty) {
          unawaited(_pumpEventBus());
        } else {
          _notifyIdleIfNeeded();
        }
      }
    }

    unawaited(runner());
  }

  void _notifyIdleIfNeeded() {
    if (!isIdle && !_disposed) {
      return;
    }
    if (_idleWaiters.isEmpty) {
      return;
    }
    final waiters = List<Completer<void>>.from(_idleWaiters);
    _idleWaiters.clear();
    for (final waiter in waiters) {
      if (!waiter.isCompleted) {
        waiter.complete();
      }
    }
  }

  Future<void> _executeCardImplementation(_BoardDispatchTask task) async {
    final actorManager = _actorSessionManager;
    if (actorManager == null || _disposed) {
      return;
    }

    // Step 1: Transition `ready -> in_progress` under brief Level 1 lock, then release BEFORE LLM run.
    BoardCard? cardToRun;
    await _cardMutex.synchronized(() async {
      final card = _cards[task.cardId];
      if (card == null) {
        return;
      }
      if (card.state == BoardCardState.ready) {
        final nowUtc = clock().toUtc().toIso8601String();
        card.state = BoardCardState.inProgress;
        card.updatedAtUtc = nowUtc;
        card.appendDiscussion(
          BoardDiscussionEntry(
            timestampUtc: nowUtc,
            actorType: BoardActorType.system.wireValue,
            actorId: 'board_event_bus',
            eventKind: 'transition',
            fromState: BoardCardState.ready.wireValue,
            toState: BoardCardState.inProgress.wireValue,
            message: 'Auto-dispatched implementation run.',
          ),
        );
        final saveRes = await store.save(card);
        if (saveRes.ok && saveRes.value != null) {
          _cards[task.cardId] = saveRes.value!;
          stackedTaskRegistry.upsert(saveRes.value!.toStackedTaskNode());
          _emitEvent(
            BoardEvent(
              kind: BoardEventKind.cardTransitioned,
              cardId: task.cardId,
              card: saveRes.value!,
              fromState: BoardCardState.ready,
              toState: BoardCardState.inProgress,
              personaId: saveRes.value!.assigneePersonaId,
              contextId: 'card:${task.cardId}',
              runPhase: 'task',
              timestampUtc: nowUtc,
            ),
          );
        }
      }
      final latest = _cards[task.cardId];
      if (latest != null && latest.state == BoardCardState.inProgress) {
        cardToRun = latest;
      }
    });

    final card = cardToRun;
    if (card == null || _disposed) {
      return;
    }

    final personaId =
        card.assigneePersonaId ?? (isBotMode ? 'default' : 'mode_a');
    final contextId = 'card:${card.cardId}';
    _emitEvent(
      BoardEvent(
        kind: BoardEventKind.cardRunStarted,
        cardId: card.cardId,
        card: card,
        toState: card.state,
        personaId: personaId,
        contextId: contextId,
        runPhase: 'task',
        timestampUtc: clock().toUtc().toIso8601String(),
      ),
    );

    await _ensureCardWorkspaceUpToDate(card);

    final openRes = await actorManager.openOrRestoreSession(
      cwd: card.workspaceRoot,
      agentHomeDir: agentHomeDir,
      personaId: isBotMode ? personaId : null,
      contextId: contextId,
      customizeConfig: (base) => _attachCardRuntimeToConfig(
        base,
        card: card,
        personaId: personaId,
      ),
    );
    if (!openRes.ok) {
      await _recordRunFailure(
        cardId: card.cardId,
        personaId: personaId,
        contextId: contextId,
        error: openRes.error!,
      );
      return;
    }

    final session = openRes.value!.session;
    _bindCardWorkspaceToSession(session, card);
    final isExternalRepo = isBotMode &&
        agentHomeDir != null &&
        !_pathsEqual(card.targetWorkspaceDir, agentHomeDir!);
    final prompt = AgentPrompts.buildCardImplementationPrompt(
      card: card,
      latestReworkComment: task.reworkComment,
      isExternalRepo: isExternalRepo,
    );

    final runRes = await BoardExecutionRunner.runSessionPrompt(
      coordinator: this,
      actorManager: actorManager,
      session: session,
      cardId: card.cardId,
      userInput: prompt,
      explicitPriority: ExecutionPriority.normal,
      modelOverride: card.assignedModel,
      reasoningEffortOverride: card.assignedReasoningEffort?.wireValue,
      hasReasoningEffortOverride: card.assignedReasoningEffort != null,
    );

    await _finalizeImplementationOutcome(
      cardId: card.cardId,
      session: session,
      personaId: personaId,
      contextId: contextId,
      runRes: runRes,
    );
  }

  Future<void> _executeResumeAfterAnswer(_BoardDispatchTask task) async {
    final actorManager = _actorSessionManager;
    final target = task.resumeTarget;
    if (actorManager == null || target == null || _disposed) {
      return;
    }

    final card = _cards[task.cardId];
    if (card == null) {
      return;
    }

    _emitEvent(
      BoardEvent(
        kind: BoardEventKind.cardRunStarted,
        cardId: card.cardId,
        card: card,
        toState: card.state,
        personaId: target.personaId,
        contextId: target.contextId,
        runPhase: 'task',
        timestampUtc: clock().toUtc().toIso8601String(),
        details: const <String, dynamic>{'resumed': true},
      ),
    );

    await _ensureCardWorkspaceUpToDate(card);

    final openRes = await actorManager.openOrRestoreSession(
      cwd: target.cwd,
      agentHomeDir: target.agentHomeDir,
      personaId: target.agentHomeDir != null ? target.personaId : null,
      contextId: target.contextId,
      resume: true,
      customizeConfig: (base) => _attachCardRuntimeToConfig(
        base,
        card: card,
        personaId: target.personaId,
      ),
    );
    if (!openRes.ok) {
      await _recordRunFailure(
        cardId: card.cardId,
        personaId: target.personaId,
        contextId: target.contextId,
        error: openRes.error!,
      );
      return;
    }

    final session = openRes.value!.session;
    _bindCardWorkspaceToSession(session, card);
    final answerText = task.answerText ?? '';
    final selectedOption = task.selectedOption;

    final SyscallResult<BoardCardRunOutcome> runRes;
    if (session.isSuspended) {
      SyscallError? dispatchErr;
      final execRes = await BoardExecutionRunner.executeCardRun(
        coordinator: this,
        cardId: card.cardId,
        pcb: session.bootstrap.pcb,
        sessionKey: session.sessionKey.canonicalKey,
        runTurn: () async {
          final res = await actorManager.resumeSession(
            cwd: target.cwd,
            agentHomeDir: target.agentHomeDir,
            sessionId: session.sessionId,
            personaId: target.personaId,
            contextId: target.contextId,
            answerText: answerText,
            selectedOption: selectedOption,
            modelOverride: card.assignedModel,
            reasoningEffortOverride: card.assignedReasoningEffort?.wireValue,
            hasReasoningEffortOverride: card.assignedReasoningEffort != null,
            explicitPriority: ExecutionPriority.normal,
          );
          if (!res.ok) {
            dispatchErr = res.error!;
            return AgentTurnResult.failure(
              turnIndex: 0,
              error: res.error!,
              stopReason: res.error!.code == SyscallErrorCode.edquot
                  ? StopReason.quotaExceeded
                  : StopReason.endTurn,
            );
          }
          return res.value!.turnResult;
        },
      );
      if (execRes.ok && dispatchErr != null && !execRes.value!.budgetExceeded) {
        runRes = SyscallResult<BoardCardRunOutcome>.failure(dispatchErr!);
      } else {
        runRes = execRes;
      }
    } else {
      final buf = StringBuffer('[Human Guidance / Resume]');
      if (selectedOption != null && selectedOption.isNotEmpty) {
        buf.write('\nSelected option: $selectedOption');
      }
      if (answerText.isNotEmpty) {
        buf.write('\n$answerText');
      }
      runRes = await BoardExecutionRunner.runSessionPrompt(
        coordinator: this,
        actorManager: actorManager,
        session: session,
        cardId: card.cardId,
        userInput: buf.toString(),
        explicitPriority: ExecutionPriority.normal,
        modelOverride: card.assignedModel,
        reasoningEffortOverride: card.assignedReasoningEffort?.wireValue,
        hasReasoningEffortOverride: card.assignedReasoningEffort != null,
      );
    }

    await _finalizeImplementationOutcome(
      cardId: card.cardId,
      session: session,
      personaId: target.personaId,
      contextId: target.contextId,
      runRes: runRes,
    );
  }

  Future<void> _finalizeImplementationOutcome({
    required String cardId,
    required ManagedActorSession session,
    required String personaId,
    required String contextId,
    required SyscallResult<BoardCardRunOutcome> runRes,
  }) async {
    if (!runRes.ok) {
      await _recordRunFailure(
        cardId: cardId,
        personaId: personaId,
        contextId: contextId,
        error: runRes.error!,
      );
      return;
    }

    final outcome = runRes.value!;
    final turnResult = outcome.turnResult;
    var latestCard = _cards[cardId] ?? outcome.card;

    // Non-destructively inspect workspace conflicts & latest commitId ([D-910] §2.1(2)).
    var hasConflicts = latestCard.hasConflicts;
    var conflictedFiles = List<String>.from(latestCard.conflictedFiles);
    var latestCommitId = latestCard.commitId;
    final jjDriver = jjDriverForCard(latestCard);
    if (jjDriver != null &&
        latestCard.workingChangeId.isNotEmpty &&
        latestCard.workspaceRoot.isNotEmpty &&
        Directory(latestCard.workspaceRoot).existsSync()) {
      final conflictRes = await jjDriver.inspectConflictsNonDestructive(
        rev: latestCard.workingChangeId,
        repositoryPath: latestCard.workspaceRoot,
        namespaceOverride:
            VfsNamespace(workspaceHostRoot: latestCard.workspaceRoot),
      );
      if (conflictRes.ok && conflictRes.value != null) {
        final info = conflictRes.value!;
        hasConflicts = info['hasConflicts'] == true;
        conflictedFiles =
            List<String>.from((info['files'] as List<dynamic>).cast<String>());
        final inspectedCommit = (info['commitId'] as String?)?.trim() ?? '';
        if (inspectedCommit.isNotEmpty) {
          latestCommitId = inspectedCommit;
        }
      }
    }

    // Branch 1: Merge conflict detected -> `conflict`.
    if (hasConflicts) {
      await _cardMutex.synchronized(() async {
        final card = _cards[cardId];
        if (card == null) {
          return;
        }
        final prev = card.state;
        final nowUtc = clock().toUtc().toIso8601String();
        card.commitId = latestCommitId;
        card.hasConflicts = true;
        card.conflictedFiles = conflictedFiles;
        card.state = BoardCardState.conflict;
        card.updatedAtUtc = nowUtc;
        card.appendDiscussion(
          BoardDiscussionEntry(
            timestampUtc: nowUtc,
            actorType: BoardActorType.system.wireValue,
            actorId: 'board_event_bus',
            eventKind: 'transition',
            fromState: prev.wireValue,
            toState: BoardCardState.conflict.wireValue,
            message:
                'Detected merge conflicts in workspace: ${conflictedFiles.join(', ')}.',
          ),
        );
        final saveRes = await store.save(card);
        if (saveRes.ok && saveRes.value != null) {
          _cards[cardId] = saveRes.value!;
          stackedTaskRegistry.upsert(saveRes.value!.toStackedTaskNode());
          _emitEvent(
            BoardEvent(
              kind: BoardEventKind.cardTransitioned,
              cardId: cardId,
              card: saveRes.value!,
              fromState: prev,
              toState: BoardCardState.conflict,
              personaId: personaId,
              contextId: contextId,
              runPhase: 'task',
              timestampUtc: nowUtc,
            ),
          );
        }
      });
    } else if (outcome.budgetExceeded) {
      // Branch 2: Quota exceeded (including RV-001 post-run check) -> already saved as `needs_input`.
      // Never advance to `review`.
    } else if (turnResult != null &&
        turnResult.stopReason == StopReason.needsInput) {
      // Branch 3: `sys_request_input` -> persist `pendingInput` and transition to `needs_input`.
      final req = turnResult.pendingInput;
      final nowUtc = clock().toUtc().toIso8601String();
      final pending = PendingInputPrompt(
        question: req?.question ?? 'Input required to continue card "$cardId".',
        options: req?.options ?? const <String>[],
        contextSummary: req?.contextSummary ?? '',
        sessionKey: session.sessionKey.canonicalKey,
        escalationReason: PendingInputPrompt.reasonUserQuestion,
        requestedAtUtc: req?.requestedAtUtc ?? nowUtc,
      );
      await transitionCard(
        cardId: cardId,
        toState: BoardCardState.needsInput,
        actorType: BoardActorType.system,
        actorPersonaId: personaId,
        comment: pending.question,
        pendingInput: pending,
      );
    } else if (turnResult != null &&
        (turnResult.stopReason == StopReason.blocked ||
            turnResult.stopReason == StopReason.replanRequired)) {
      // Branch 4: `sys_report_blocked` -> `blocked`, or auto-escalate to `needs_input` at `maxReplans`.
      final isReplan = turnResult.stopReason == StopReason.replanRequired;
      final report = turnResult.blockReport;
      await transitionCard(
        cardId: cardId,
        toState: BoardCardState.blocked,
        actorType: BoardActorType.system,
        actorPersonaId: personaId,
        comment: report?.reason ?? 'Agent reported blocker.',
        isReplanBlocker: isReplan,
      );
    } else if (turnResult != null &&
        turnResult.stopReason == StopReason.cancelled) {
      // Branch 5: Cancelled -> `paused`.
      await transitionCard(
        cardId: cardId,
        toState: BoardCardState.paused,
        actorType: BoardActorType.system,
        actorPersonaId: personaId,
        comment: 'Card execution cancelled.',
      );
    } else if (turnResult != null &&
        turnResult.ok &&
        turnResult.stopReason == StopReason.endTurn) {
      // Branch 6: Normal completion without conflicts -> cascade stacked descendants & transition to `review`.
      final hasDescendants =
          stackedTaskRegistry.descendantsInTopologicalOrder(cardId).isNotEmpty;
      if (hasDescendants) {
        await syncCardAndCascade(cardId);
      } else if (latestCommitId != latestCard.commitId ||
          latestCard.hasConflicts) {
        await _cardMutex.synchronized(() async {
          final card = _cards[cardId];
          if (card == null) {
            return;
          }
          card.commitId = latestCommitId;
          card.hasConflicts = false;
          card.conflictedFiles = <String>[];
          card.updatedAtUtc = clock().toUtc().toIso8601String();
          final saveRes = await store.save(card);
          if (saveRes.ok && saveRes.value != null) {
            _cards[cardId] = saveRes.value!;
            stackedTaskRegistry.upsert(saveRes.value!.toStackedTaskNode());
          }
        });
      }

      latestCard = _cards[cardId] ?? latestCard;
      if (latestCard.state == BoardCardState.inProgress &&
          !latestCard.hasConflicts) {
        final revRes = await transitionCard(
          cardId: cardId,
          toState: BoardCardState.review,
          actorType: BoardActorType.system,
          actorPersonaId: personaId,
          comment: 'Implementation completed; ready for review.',
        );
        if (revRes.ok) {
          final reviewedCard = revRes.value!.card;
          if (reviewedCard.reviewerPersonaId != null &&
              reviewedCard.reviewerPersonaId!.trim().isNotEmpty) {
            enqueueReviewDispatch(cardId);
          }
        }
      }
    } else if (turnResult != null && turnResult.error != null) {
      await _recordRunFailure(
        cardId: cardId,
        personaId: personaId,
        contextId: contextId,
        error: turnResult.error!,
      );
      return;
    }

    final finalCard = _cards[cardId];
    _emitEvent(
      BoardEvent(
        kind: BoardEventKind.cardRunFinished,
        cardId: cardId,
        card: finalCard,
        toState: finalCard?.state,
        personaId: personaId,
        contextId: contextId,
        runPhase: 'task',
        timestampUtc: clock().toUtc().toIso8601String(),
        details: <String, dynamic>{
          'budgetExceeded': outcome.budgetExceeded,
          if (turnResult != null) 'stopReason': turnResult.stopReason.wireName,
        },
      ),
    );
  }

  Future<void> _executeCardReview(_BoardDispatchTask task) async {
    final actorManager = _actorSessionManager;
    if (actorManager == null || _disposed) {
      return;
    }
    final card = _cards[task.cardId];
    if (card == null ||
        card.state != BoardCardState.review ||
        card.reviewerPersonaId == null ||
        card.reviewerPersonaId!.trim().isEmpty) {
      return;
    }

    final reviewerId = card.reviewerPersonaId!.trim();
    final contextId = 'card:${card.cardId}:review';
    _emitEvent(
      BoardEvent(
        kind: BoardEventKind.cardReviewStarted,
        cardId: card.cardId,
        card: card,
        toState: card.state,
        personaId: reviewerId,
        contextId: contextId,
        runPhase: 'task',
        timestampUtc: clock().toUtc().toIso8601String(),
      ),
    );

    await _ensureCardWorkspaceUpToDate(card);

    final openRes = await actorManager.openOrRestoreSession(
      cwd: card.workspaceRoot,
      agentHomeDir: agentHomeDir,
      personaId: isBotMode ? reviewerId : null,
      contextId: contextId,
      customizeConfig: (base) => _attachCardRuntimeToConfig(
        base,
        card: card,
        personaId: reviewerId,
      ),
    );
    if (!openRes.ok) {
      _emitEvent(
        BoardEvent(
          kind: BoardEventKind.cardReviewFinished,
          cardId: card.cardId,
          card: _cards[card.cardId],
          toState: _cards[card.cardId]?.state,
          personaId: reviewerId,
          contextId: contextId,
          runPhase: 'task',
          timestampUtc: clock().toUtc().toIso8601String(),
          details: <String, dynamic>{'error': openRes.error!.reason},
        ),
      );
      return;
    }

    final session = openRes.value!.session;
    _bindCardWorkspaceToSession(session, card);
    final diffSummary = await _readWorkspaceDiffStatSafe(card);
    final prompt = AgentPrompts.buildCardReviewPrompt(
      card: card,
      diffSummary: diffSummary,
    );

    await BoardExecutionRunner.runSessionPrompt(
      coordinator: this,
      actorManager: actorManager,
      session: session,
      cardId: card.cardId,
      userInput: prompt,
      explicitPriority: ExecutionPriority.normal,
      modelOverride: card.assignedModel,
      reasoningEffortOverride: card.assignedReasoningEffort?.wireValue,
      hasReasoningEffortOverride: card.assignedReasoningEffort != null,
    );

    final finalCard = _cards[card.cardId];
    _emitEvent(
      BoardEvent(
        kind: BoardEventKind.cardReviewFinished,
        cardId: card.cardId,
        card: finalCard,
        toState: finalCard?.state,
        personaId: reviewerId,
        contextId: contextId,
        runPhase: 'task',
        timestampUtc: clock().toUtc().toIso8601String(),
      ),
    );
  }

  Future<void> _recordRunFailure({
    required String cardId,
    required String personaId,
    required String contextId,
    required SyscallError error,
  }) async {
    await _cardMutex.synchronized(() async {
      final card = _cards[cardId];
      if (card == null) {
        return;
      }
      final prev = card.state;
      final nowUtc = clock().toUtc().toIso8601String();
      card.state = BoardCardState.failed;
      card.diagnosticReason = '${error.code.codeName}: ${error.reason}';
      card.updatedAtUtc = nowUtc;
      card.appendDiscussion(
        BoardDiscussionEntry(
          timestampUtc: nowUtc,
          actorType: BoardActorType.system.wireValue,
          actorId: 'board_event_bus',
          eventKind: 'transition',
          fromState: prev.wireValue,
          toState: BoardCardState.failed.wireValue,
          message: 'Run failed (${error.reason}): ${error.message}',
        ),
      );
      final saveRes = await store.save(card);
      if (saveRes.ok && saveRes.value != null) {
        _cards[cardId] = saveRes.value!;
        stackedTaskRegistry.upsert(saveRes.value!.toStackedTaskNode());
      }
    });
    final finalCard = _cards[cardId];
    _emitEvent(
      BoardEvent(
        kind: BoardEventKind.cardRunFinished,
        cardId: cardId,
        card: finalCard,
        toState: finalCard?.state,
        personaId: personaId,
        contextId: contextId,
        runPhase: 'task',
        timestampUtc: clock().toUtc().toIso8601String(),
        details: <String, dynamic>{
          'error': error.reason,
          'errorMessage': error.message,
        },
      ),
    );
  }

  Future<void> _handleConfirmedTransitionLearning(
    BoardTransitionOutcome outcome, {
    String? comment,
  }) async {
    final scheduler = jobScheduler;
    if (!isBotMode ||
        agentHomeDir == null ||
        scheduler == null ||
        _disposed) {
      return;
    }

    final card = outcome.card;
    final isDoneApproval = outcome.fromState == BoardCardState.review &&
        outcome.toState == BoardCardState.done;
    final isReworkRejection = outcome.wasRework;

    if (!isDoneApproval && !isReworkRejection) {
      return;
    }

    final personaIds = <String>[];
    final seenLower = <String>{};
    void addPersona(String? raw) {
      final clean = _normalizeOptional(raw);
      if (clean != null && seenLower.add(clean.toLowerCase())) {
        personaIds.add(clean);
      }
    }

    addPersona(card.assigneePersonaId);
    for (final impl in card.implementedByPersonaIds) {
      addPersona(impl);
    }
    if (personaIds.isEmpty) {
      addPersona('default');
    }

    for (final personaId in personaIds) {
      final key = _trajectoryKey(card.cardId, personaId);
      final acc = _cardTrajectories.remove(key);
      final activatedSkills =
          acc?.activatedSkills ?? const <ActivatedSkillRecord>[];
      final frictionEvents =
          acc?.frictionEvents ?? const <TrajectoryFrictionEvent>[];
      final editedFiles = acc?.editedFiles ?? const <String>[];
      final jjDiffStat = acc?.jjDiffStat ?? '';
      final finalResponse = acc?.finalResponse ?? '';

      if (activatedSkills.isNotEmpty) {
        await scheduler.recordCardOutcome(
          agentHomeDir: agentHomeDir,
          personaId: personaId,
          cardId: card.cardId,
          activatedSkillNames: activatedSkills.map((s) => s.name),
          succeeded: isDoneApproval,
        );
      }

      final shouldEnqueueRetro = isReworkRejection ||
          activatedSkills.isNotEmpty ||
          editedFiles.isNotEmpty ||
          frictionEvents.isNotEmpty ||
          card.implementedByPersonaIds.isNotEmpty;
      if (shouldEnqueueRetro) {
        await scheduler.enqueueCardRetrospective(
          agentHomeDir: agentHomeDir,
          personaId: personaId,
          cardId: card.cardId,
          cardTitle: card.title,
          acceptanceCriteria: card.acceptanceCriteria,
          outcome: isDoneApproval ? 'succeeded' : 'rework_requested',
          finalResponseSummary: finalResponse,
          reworkComment: isReworkRejection ? comment : null,
          activatedSkills: activatedSkills,
          frictionEvents: frictionEvents,
          editedFiles: editedFiles,
          jjDiffStat: jjDiffStat,
        );
      }
    }
  }

  KernelBootstrapConfig _attachCardRuntimeToConfig(
    KernelBootstrapConfig base, {
    required BoardCard card,
    required String personaId,
  }) {
    final alreadyTracked = base.hooks.any(
      (h) =>
          h is CardImplementationTrackerHook &&
          h.cardId == card.cardId &&
          h.personaId.toLowerCase() == personaId.toLowerCase(),
    );
    final hooks = alreadyTracked
        ? base.hooks
        : <SyscallHook>[
            ...base.hooks,
            CardImplementationTrackerHook(
              coordinator: this,
              cardId: card.cardId,
              personaId: personaId,
              workspaceRoot: card.workspaceRoot,
              jjDriver: jjDriverForCard(card),
            ),
          ];
    final wsName = _normalizeOptional(card.workspaceName);
    final wsRoot = _normalizeOptional(card.workspaceRoot);
    final isIsolatedCardWs =
        wsName != null && wsName != 'default' && wsRoot != null;
    return base.copyWith(
      hooks: hooks,
      boardCoordinator: this,
      stackedTaskManager: base.stackedTaskManager ?? stackedTaskManager,
      onTeamEvent: base.onTeamEvent ?? onTeamEvent,
      jjWorkspaceName: isIsolatedCardWs ? wsName : base.jjWorkspaceName,
      jjWorkspaceRoot: isIsolatedCardWs
          ? p.normalize(p.absolute(wsRoot))
          : base.jjWorkspaceRoot,
      initialJjTxContext:
          isIsolatedCardWs ? _buildCardJjTxContext(card) : base.initialJjTxContext,
    );
  }

  Future<void> _ensureCardWorkspaceUpToDate(BoardCard card) async {
    final wsRoot = card.workspaceRoot.trim();
    if (wsRoot.isEmpty || !Directory(p.join(wsRoot, '.jj')).existsSync()) {
      return;
    }
    final jjDriver = jjDriverForCard(card);
    if (jjDriver == null) {
      return;
    }
    await jjDriver.updateStaleWorkspace(repositoryPath: wsRoot);
  }

  JjTxContext _buildCardJjTxContext(BoardCard card) {
    final lastOp = _normalizeOptional(card.lastSyncedOpId);
    final workingId = _normalizeOptional(card.workingChangeId);
    return JjTxContext(
      state: TxState.active,
      baseOpId: lastOp,
      parentChangeId: _normalizeOptional(card.baseChangeId),
      workingChangeId: workingId,
      currentOpId: lastOp,
      anchorWorkingChangeId: workingId,
      allowedCheckpointOpIds:
          lastOp != null ? <String>[lastOp] : const <String>[],
    );
  }

  void _bindCardWorkspaceToSession(
    ManagedActorSession session,
    BoardCard card,
  ) {
    final wsName = _normalizeOptional(card.workspaceName);
    final wsRoot = _normalizeOptional(card.workspaceRoot);
    if (wsName == null || wsName == 'default' || wsRoot == null) {
      return;
    }
    final pcb = session.bootstrap.pcb;
    pcb.jjWorkspaceName = wsName;
    pcb.jjWorkspaceRoot = p.normalize(p.absolute(wsRoot));
    pcb.jjContext.state = TxState.active;
    final baseId = _normalizeOptional(card.baseChangeId);
    if (baseId != null) {
      pcb.jjContext.parentChangeId = baseId;
    }
    final workingId = _normalizeOptional(card.workingChangeId);
    if (workingId != null) {
      pcb.jjContext.workingChangeId = workingId;
      pcb.jjContext.anchorWorkingChangeId = workingId;
    }
    final lastOp = _normalizeOptional(card.lastSyncedOpId);
    if (lastOp != null) {
      pcb.jjContext.baseOpId ??= lastOp;
      pcb.jjContext.updateSnapshot(currentOpId: lastOp);
    }
  }

  Future<String> _readWorkspaceDiffStatSafe(BoardCard card) async {
    final wsRoot = card.workspaceRoot;
    if (wsRoot.trim().isEmpty ||
        !Directory(p.join(wsRoot, '.jj')).existsSync()) {
      return '';
    }
    try {
      final mutex = repoLockRegistry.mutexForWorkspace(wsRoot);
      return await mutex.synchronized(() async {
        final proc = await Process.run(
          jjExecutable,
          const <String>[
            '--no-pager',
            'diff',
            '--stat',
            '--ignore-working-copy',
          ],
          workingDirectory: wsRoot,
          runInShell: false,
          environment: JjDriver.buildNonInteractiveEnvironment(),
        );
        if (proc.exitCode != 0) {
          return '';
        }
        return (proc.stdout as String).trim();
      });
    } on Object {
      return '';
    }
  }

  static String _trajectoryKey(String cardId, String personaId) =>
      '$cardId::${personaId.trim().toLowerCase()}';

  static bool _pathsEqual(String a, String b) {
    final normA = p.normalize(p.absolute(a));
    final normB = p.normalize(p.absolute(b));
    return Platform.isWindows
        ? normA.toLowerCase() == normB.toLowerCase()
        : normA == normB;
  }

  Future<void> _handleLegacyTaskRemoved(String taskId) {
    return _cardMutex.synchronized(() async {
      final removed = _cards.remove(taskId);
      if (removed == null) {
        return;
      }
      await store.delete(taskId);
      _emitEvent(
        BoardEvent(
          kind: BoardEventKind.cardDeleted,
          cardId: taskId,
          fromState: removed.state,
          contextId: 'card:$taskId',
          runPhase: 'task',
          timestampUtc: clock().toUtc().toIso8601String(),
        ),
      );
    });
  }

  JjDriver _jjDriverForTaskNode(StackedTaskNode node) {
    final card = _cards[node.taskId];
    if (card != null) {
      final driver = jjDriverForCard(card);
      if (driver != null) {
        return driver;
      }
    }
    return _primaryJjDriver;
  }

  JjDriver _buildJjDriverForDirectory(
    String dirPath, {
    bool allowMissingJj = false,
  }) {
    final identityRes = JjRepositoryIdentity.tryResolve(dirPath);
    if (identityRes.ok) {
      return jjDriverForRepo(identityRes.value!);
    }
    if (!allowMissingJj) {
      throw StateError(
        'Cannot build JjDriver for non-jj directory "$dirPath": ${identityRes.error}',
      );
    }
    return JjDriver.forWorkspace(
      dirPath,
      jjExecutable: jjExecutable,
      stackedTaskRegistry: stackedTaskRegistry,
    );
  }

  SyscallError? _checkNoDescendants(String cardId) {
    final regChildren = stackedTaskRegistry.childrenOf(cardId);
    final mapChildren = _cards.values
        .where((c) => c.parentTaskId == cardId)
        .map((c) => c.cardId)
        .toSet();
    for (final c in regChildren) {
      mapChildren.add(c.taskId);
    }
    if (mapChildren.isNotEmpty) {
      return SyscallError(
        code: SyscallErrorCode.econflict,
        reason: 'TASK_HAS_DESCENDANTS',
        message:
            'Cannot remove card "$cardId" while child cards exist: ${mapChildren.join(', ')}.',
        recoverable: true,
      );
    }
    return null;
  }

  String _inferTargetWorkspaceDir(String workspaceRoot) {
    final normalized = p.normalize(p.absolute(workspaceRoot));
    final marker = '${p.separator}.agent_os${p.separator}ws${p.separator}';
    final idx = Platform.isWindows
        ? normalized.toLowerCase().indexOf(marker.toLowerCase())
        : normalized.indexOf(marker);
    if (idx > 0) {
      return p.normalize(normalized.substring(0, idx));
    }
    return defaultTargetWorkspaceDir;
  }

  void _absorbCardSeq(String cardId) {
    final match = RegExp(r'^card_(\d+)$').firstMatch(cardId);
    if (match != null) {
      final n = int.tryParse(match.group(1)!);
      if (n != null && n > _cardSeq) {
        _cardSeq = n;
      }
    }
  }

  void _emitEvent(BoardEvent event) {
    if (!_disposed && !_eventController.isClosed) {
      _eventController.add(event);
    }
  }

  static SyscallError _cardNotFound(String cardId) => SyscallError(
        code: SyscallErrorCode.enoent,
        reason: 'CARD_NOT_FOUND',
        message: 'Board card "$cardId" was not found.',
        recoverable: true,
      );

  static String? _normalizeOptional(String? raw) {
    if (raw == null) {
      return null;
    }
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static bool _stringListsEqual(List<String> a, List<String> b) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }
}

/// Callback reading the current workspace `commitId` for `sys_exec` mutation detection.
typedef WorkspaceCommitIdProvider = Future<String?> Function();

/// Kernel/runtime [SyscallHook] automatically recording [personaId] in
/// `card.implementedByPersonaIds` across all code-mutating syscall pathways ([D-906] §5.1):
///
/// 1. `sys_write_file` (excluding `/workspace/board/cards/*/artifacts/**`)
/// 2. `sys_edit_block` (excluding `/workspace/board/cards/*/artifacts/**`)
/// 3. `sys_exec` ONLY when the command mutates workspace files (`commitId` change
///    verified against non-artifact tree diff; read-only `sys_exec` is NOT recorded)
/// 4. `sys_proc_control(action: "integrate_worker")`, `sys_task_stack(action: "integrate_worker")`,
///    and `sys_jj_integrate`
/// 5. `sys_task_stack(action: "edit")` in Bot context
class CardImplementationTrackerHook extends BaseSyscallHook {
  CardImplementationTrackerHook({
    required this.coordinator,
    required this.cardId,
    required this.personaId,
    this.workspaceRoot,
    this.jjDriver,
    this.commitIdProvider,
  });

  final BoardCoordinator coordinator;
  final String cardId;
  final String personaId;
  final String? workspaceRoot;
  final JjDriver? jjDriver;
  final WorkspaceCommitIdProvider? commitIdProvider;

  final Map<Pid, List<String?>> _pendingExecBeforeCommits =
      <Pid, List<String?>>{};

  static final RegExp _artifactsVirtualPathPattern = RegExp(
    r'^/workspace/board/cards/[^/]+/artifacts(?:/.*)?$',
    caseSensitive: false,
  );

  static final RegExp _artifactsRepoRelativePattern = RegExp(
    r'^board/cards/[^/]+/artifacts(?:/.*)?$',
    caseSensitive: false,
  );

  @override
  String get name => 'card_implementation_tracker:$cardId:$personaId';

  /// Returns `true` when [virtualPath] targets a card's exempt `artifacts/` directory.
  static bool isCardArtifactsVirtualPath(String? virtualPath) {
    if (virtualPath == null) {
      return false;
    }
    final normalized = virtualPath.trim().replaceAll(r'\', '/');
    return _artifactsVirtualPathPattern.hasMatch(normalized);
  }

  @override
  Future<HookBeforeResult> beforeSyscall(SyscallHookContext context) async {
    if (context.isApprovalPrecheck) {
      return const HookAllow();
    }
    if (context.syscallName == 'sys_exec') {
      final beforeCommit = await _readCommitId(
        snapshotWorkingCopy: true,
        fallbackWorkspaceRoot: context.namespace?.workspaceHostRoot,
      );
      (_pendingExecBeforeCommits[context.pid] ??= <String?>[]).add(beforeCommit);
    }
    return const HookAllow();
  }

  @override
  Future<void> afterSyscall(
    SyscallHookContext context,
    SyscallResult<Map<String, dynamic>> result,
  ) async {
    final syscallName = context.syscallName;

    if (syscallName == 'sys_exec') {
      final stack = _pendingExecBeforeCommits[context.pid];
      final beforeCommit =
          (stack != null && stack.isNotEmpty) ? stack.removeLast() : null;
      if (!result.ok) {
        return;
      }
      final effectiveWsRoot = workspaceRoot ?? context.namespace?.workspaceHostRoot;
      final afterCommit = await _readCommitId(
        snapshotWorkingCopy: true,
        fallbackWorkspaceRoot: effectiveWsRoot,
      );
      if (beforeCommit != null &&
          afterCommit != null &&
          beforeCommit != afterCommit) {
        final mutatedWorkspaceCode = await _confirmNonArtifactTreeDiff(
          beforeCommitId: beforeCommit,
          afterCommitId: afterCommit,
          effectiveWorkspaceRoot: effectiveWsRoot,
        );
        if (mutatedWorkspaceCode) {
          await coordinator.recordImplementer(cardId, personaId);
        }
      }
      return;
    }

    if (!result.ok) {
      return;
    }

    switch (syscallName) {
      case 'sys_write_file':
      case 'sys_edit_block':
        final rawPath = context.args['path'] as String?;
        if (!isCardArtifactsVirtualPath(rawPath)) {
          await coordinator.recordImplementer(cardId, personaId);
        }
      case 'sys_proc_control':
        final action = (context.args['action'] as String?)?.trim();
        if (action == 'integrate_worker') {
          await coordinator.recordImplementer(cardId, personaId);
        }
      case 'sys_task_stack':
        final action = (context.args['action'] as String?)?.trim();
        if (action == 'integrate_worker' || action == 'edit') {
          final targetTaskId = (context.args['taskId'] as String?)?.trim();
          final effectiveCardId =
              (targetTaskId != null && targetTaskId.isNotEmpty)
                  ? targetTaskId
                  : cardId;
          await coordinator.recordImplementer(effectiveCardId, personaId);
        }
      case 'sys_jj_integrate':
        await coordinator.recordImplementer(cardId, personaId);
    }
  }

  Future<String?> _readCommitId({
    required bool snapshotWorkingCopy,
    String? fallbackWorkspaceRoot,
  }) async {
    if (commitIdProvider != null) {
      return commitIdProvider!();
    }
    final effectiveRoot = workspaceRoot ?? fallbackWorkspaceRoot;
    final driver = jjDriver ?? _resolveCardDriver();
    if (driver == null ||
        effectiveRoot == null ||
        !Directory(p.join(effectiveRoot, '.jj')).existsSync()) {
      return null;
    }
    if (snapshotWorkingCopy) {
      await driver.syncWorkingCopySnapshot(repositoryPath: effectiveRoot);
    }
    return driver.getCurrentCommitIdNonDestructive(
      repositoryPath: effectiveRoot,
    );
  }

  /// Verifies that a `commitId` change during `sys_exec` corresponds to an actual
  /// non-artifact working-tree mutation (avoiding false positives if `ensureActiveTransaction`
  /// split an empty working change `@` on the session's first read-only `sys_exec`).
  Future<bool> _confirmNonArtifactTreeDiff({
    required String beforeCommitId,
    required String afterCommitId,
    String? effectiveWorkspaceRoot,
  }) async {
    // When using an injected test commitIdProvider without a real jj repo, trust commitId delta.
    if (commitIdProvider != null) {
      return true;
    }
    final driver = jjDriver ?? _resolveCardDriver();
    if (driver == null ||
        effectiveWorkspaceRoot == null ||
        !Directory(p.join(effectiveWorkspaceRoot, '.jj')).existsSync()) {
      return true;
    }

    final diffOut = await driver.runSerialized(() async {
      final res = await Process.run(
        driver.jjExecutable,
        <String>[
          '--no-pager',
          'diff',
          '--summary',
          '--from',
          beforeCommitId,
          '--to',
          afterCommitId,
          '--ignore-working-copy',
        ],
        workingDirectory: effectiveWorkspaceRoot,
        runInShell: false,
        environment: JjDriver.buildNonInteractiveEnvironment(),
      );
      if (res.exitCode != 0) {
        return null;
      }
      return (res.stdout as String?) ?? '';
    });

    if (diffOut == null) {
      return true;
    }

    for (final line in const LineSplitter().convert(diffOut)) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) {
        continue;
      }
      // `jj diff --summary` lines have format: `<STATUS> <path>` (e.g., `A foo.txt`, `M lib/a.dart`).
      final spaceIdx = trimmed.indexOf(' ');
      final relPath = (spaceIdx >= 0 ? trimmed.substring(spaceIdx + 1) : trimmed)
          .trim()
          .replaceAll(r'\', '/');
      if (relPath.isEmpty) {
        continue;
      }
      if (!_artifactsRepoRelativePattern.hasMatch(relPath)) {
        return true;
      }
    }
    return false;
  }

  JjDriver? _resolveCardDriver() {
    final card = coordinator.getCard(cardId);
    return card != null ? coordinator.jjDriverForCard(card) : null;
  }
}

/// Executes a card turn with two-tier `CardBudget` ceiling injection, `try / finally`
/// delta settlement, and `RV-001` post-run budget overrun inspection ([D-907], [D-908]).
///
/// Lock hierarchy ([D-901] §4.2): never holds `BoardCoordinator._cardMutex` during LLM execution.
class BoardExecutionRunner {
  const BoardExecutionRunner._();

  static const Set<String> _postRunExceededReasons = <String>{
    'TOKEN_QUOTA_EXCEEDED',
    'UNCACHED_TOKEN_QUOTA_EXCEEDED',
    'COST_QUOTA_EXCEEDED',
    'WALL_TIME_QUOTA_EXCEEDED',
  };

  /// Injects remaining [CardBudget] ceilings into [pcb] via `pcb.updateQuota(...)`,
  /// invokes [runTurn] outside `_cardMutex`, settles exact usage deltas (including
  /// Ring 3 children settled via `QuotaLedger`), performs the `RV-001` post-run
  /// ceiling check even on `StopReason.endTurn`, restores `pcb.quota`, and transitions
  /// to `needs_input` (`QUOTA_EXCEEDED`) while preserving workspace files if exceeded.
  static Future<SyscallResult<BoardCardRunOutcome>> executeCardRun({
    required BoardCoordinator coordinator,
    required String cardId,
    required ProcessControlBlock pcb,
    required Future<AgentTurnResult> Function() runTurn,
    String? sessionKey,
    bool transitionToNeedsInputOnQuotaExceeded = true,
  }) async {
    final initialCard = coordinator.getCard(cardId);
    if (initialCard == null) {
      return SyscallResult<BoardCardRunOutcome>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'CARD_NOT_FOUND',
          message: 'Board card "$cardId" was not found.',
          recoverable: true,
        ),
      );
    }

    // 1. Pre-run check: if remaining CardBudget is already <= 0, stop before calling LLM.
    final preExceeded = initialCard.budget.checkExceeded();
    if (preExceeded != null) {
      var updatedCard = initialCard;
      if (transitionToNeedsInputOnQuotaExceeded) {
        final settleRes = await coordinator.settleCardBudgetRun(
          cardId: cardId,
          deltaTotalTokens: 0,
          deltaUncachedPromptTokens: 0,
          deltaCostMicroUsd: 0,
          quotaExceededError: preExceeded,
          sessionKey: sessionKey,
        );
        if (settleRes.ok && settleRes.value != null) {
          updatedCard = settleRes.value!;
        }
      }
      return SyscallResult<BoardCardRunOutcome>.success(
        BoardCardRunOutcome(
          card: updatedCard,
          turnResult: null,
          budgetExceeded: true,
          budgetError: preExceeded,
          deltaTotalTokens: 0,
          deltaUncachedPromptTokens: 0,
          deltaCostMicroUsd: 0,
        ),
      );
    }

    // 2. Inject effective ceiling `min(baseQuota, before + remaining)` without resetting session usage.
    final baseQuota = pcb.quota;
    final beforeTotal = pcb.quotaUsage.totalTokensUsed;
    final beforeUncached = pcb.quotaUsage.uncachedPromptTokensUsed;
    final beforeCost = pcb.quotaUsage.costMicroUsdUsed;

    final remTotal = initialCard.budget.remainingTotalTokens;
    final remUncached = initialCard.budget.remainingUncachedPromptTokens;
    final remCost = initialCard.budget.remainingCostMicroUsd;

    final effectiveMaxTotal = _minNullable(
      baseQuota.maxTotalTokens,
      remTotal != null ? beforeTotal + remTotal : null,
    );
    final effectiveMaxUncached = _minNullable(
      baseQuota.maxUncachedPromptTokens,
      remUncached != null ? beforeUncached + remUncached : null,
    );
    final effectiveMaxCost = _minNullable(
      baseQuota.maxCostMicroUsd,
      remCost != null ? beforeCost + remCost : null,
    );

    final effectiveQuota = ResourceQuota(
      maxChildProcesses: baseQuota.maxChildProcesses,
      maxSyscallCountPerTurn: baseQuota.maxSyscallCountPerTurn,
      maxTotalSyscalls: baseQuota.maxTotalSyscalls,
      maxTotalTokens: effectiveMaxTotal,
      maxUncachedPromptTokens: effectiveMaxUncached,
      maxCostMicroUsd: effectiveMaxCost,
      maxWallTimeMs: baseQuota.maxWallTimeMs,
    );

    pcb.updateQuota(effectiveQuota);

    AgentTurnResult? turnResult;
    SyscallError? quotaError;
    var deltaTotal = 0;
    var deltaUncached = 0;
    var deltaCost = 0;
    BoardCard latestCard = initialCard;
    Object? uncaughtError;
    StackTrace? uncaughtStack;

    try {
      turnResult = await runTurn();
    } catch (e, st) {
      uncaughtError = e;
      uncaughtStack = st;
    } finally {
      final rawDeltaTotal = pcb.quotaUsage.totalTokensUsed - beforeTotal;
      final rawDeltaUncached =
          pcb.quotaUsage.uncachedPromptTokensUsed - beforeUncached;
      final rawDeltaCost = pcb.quotaUsage.costMicroUsdUsed - beforeCost;
      deltaTotal = rawDeltaTotal > 0 ? rawDeltaTotal : 0;
      deltaUncached = rawDeltaUncached > 0 ? rawDeltaUncached : 0;
      deltaCost = rawDeltaCost > 0 ? rawDeltaCost : 0;

      // RV-001 Post-Run Budget Overrun Inspection BEFORE restoring baseQuota:
      // Catches cases where the final step returned text only (`canonicalCalls.isEmpty`,
      // `StopReason.endTurn`) yet pushed cumulative usage >= maxUncachedPromptTokens /
      // maxTotalTokens / maxCostMicroUsd.
      final currentSnapshot = coordinator.getCard(cardId) ?? initialCard;
      final projectedBudget = currentSnapshot.budget.addUsage(
        totalTokens: deltaTotal,
        uncachedPromptTokens: deltaUncached,
        costMicroUsd: deltaCost,
      );
      final cardBudgetErr = projectedBudget.checkExceeded();
      final pcbCheck = pcb.quotaUsage.checkBeforeSyscall(pcb.quota);
      final pcbPostRunErr =
          (pcbCheck != null && _postRunExceededReasons.contains(pcbCheck.reason))
              ? pcbCheck
              : null;

      if (turnResult != null &&
          (turnResult.stopReason == StopReason.quotaExceeded ||
              turnResult.error?.code == SyscallErrorCode.edquot)) {
        quotaError = turnResult.error ?? cardBudgetErr ?? pcbPostRunErr;
      } else {
        quotaError = cardBudgetErr ?? pcbPostRunErr;
      }

      // Always restore original session baseQuota.
      pcb.updateQuota(baseQuota);

      // Persist deltas & optional needs_input transition onto the latest card record.
      if (deltaTotal > 0 ||
          deltaUncached > 0 ||
          deltaCost > 0 ||
          quotaError != null) {
        final settleRes = await coordinator.settleCardBudgetRun(
          cardId: cardId,
          deltaTotalTokens: deltaTotal,
          deltaUncachedPromptTokens: deltaUncached,
          deltaCostMicroUsd: deltaCost,
          quotaExceededError:
              transitionToNeedsInputOnQuotaExceeded ? quotaError : null,
          sessionKey: sessionKey,
        );
        if (settleRes.ok && settleRes.value != null) {
          latestCard = settleRes.value!;
        }
      } else {
        latestCard = coordinator.getCard(cardId) ?? initialCard;
      }
    }

    if (uncaughtError != null) {
      Error.throwWithStackTrace(uncaughtError, uncaughtStack!);
    }

    return SyscallResult<BoardCardRunOutcome>.success(
      BoardCardRunOutcome(
        card: latestCard,
        turnResult: turnResult,
        budgetExceeded: quotaError != null,
        budgetError: quotaError,
        deltaTotalTokens: deltaTotal,
        deltaUncachedPromptTokens: deltaUncached,
        deltaCostMicroUsd: deltaCost,
      ),
    );
  }

  /// Convenience wrapper running a prompt through [ActorSessionManager.runPrompt]
  /// under [executeCardRun]'s `CardBudget` ceiling and post-run inspection ([D-908]).
  static Future<SyscallResult<BoardCardRunOutcome>> runSessionPrompt({
    required BoardCoordinator coordinator,
    required ActorSessionManager actorManager,
    required ManagedActorSession session,
    required String cardId,
    required String userInput,
    ExecutionPriority? explicitPriority,
    String? modelOverride,
    String? reasoningEffortOverride,
    bool hasReasoningEffortOverride = false,
    String? dynamicContextSummary,
    CancellationToken? cancelToken,
    bool transitionToNeedsInputOnQuotaExceeded = true,
  }) async {
    SyscallError? promptDispatchError;
    final runRes = await executeCardRun(
      coordinator: coordinator,
      cardId: cardId,
      pcb: session.bootstrap.pcb,
      sessionKey: session.sessionKey.canonicalKey,
      transitionToNeedsInputOnQuotaExceeded:
          transitionToNeedsInputOnQuotaExceeded,
      runTurn: () async {
        final res = await actorManager.runPrompt(
          sessionId: session.sessionId,
          userInput: userInput,
          explicitPriority: explicitPriority ?? ExecutionPriority.normal,
          hasBoundTask: true,
          modelOverride: modelOverride,
          reasoningEffortOverride: reasoningEffortOverride,
          hasReasoningEffortOverride: hasReasoningEffortOverride,
          dynamicContextSummary: dynamicContextSummary,
          cancelToken: cancelToken,
        );
        if (!res.ok) {
          promptDispatchError = res.error!;
          return AgentTurnResult.failure(
            turnIndex: 0,
            error: res.error!,
            stopReason: res.error!.code == SyscallErrorCode.edquot
                ? StopReason.quotaExceeded
                : StopReason.endTurn,
          );
        }
        return res.value!.turnResult;
      },
    );
    if (!runRes.ok) {
      return runRes;
    }
    if (promptDispatchError != null && !runRes.value!.budgetExceeded) {
      return SyscallResult<BoardCardRunOutcome>.failure(promptDispatchError!);
    }
    return runRes;
  }

  static int? _minNullable(int? a, int? b) {
    if (a == null) {
      return b;
    }
    if (b == null) {
      return a;
    }
    return a < b ? a : b;
  }
}

enum _BoardDispatchKind {
  implement,
  review,
  resumeAnswer,
}

class _BoardDispatchTask {
  const _BoardDispatchTask({
    required this.kind,
    required this.cardId,
    this.reworkComment,
    this.answerText,
    this.selectedOption,
    this.resumeTarget,
    this.completionCompleter,
  });

  final _BoardDispatchKind kind;
  final String cardId;
  final String? reworkComment;
  final String? answerText;
  final String? selectedOption;
  final CardResumeTarget? resumeTarget;
  final Completer<BoardCard>? completionCompleter;
}

class _CardTrajectoryAccumulator {
  _CardTrajectoryAccumulator({
    required this.cardId,
    required this.personaId,
  });

  final String cardId;
  final String personaId;
  final List<ActivatedSkillRecord> activatedSkills = <ActivatedSkillRecord>[];
  final Set<String> _seenSkillNames = <String>{};
  final List<TrajectoryFrictionEvent> frictionEvents =
      <TrajectoryFrictionEvent>[];
  final List<String> editedFiles = <String>[];
  final Set<String> _seenEditedFiles = <String>{};
  String jjDiffStat = '';
  String finalResponse = '';

  void absorb(CardTurnTrajectoryRecord record) {
    for (final skill in record.activatedSkills) {
      if (_seenSkillNames.add(skill.name.toLowerCase())) {
        activatedSkills.add(skill);
      }
    }
    frictionEvents.addAll(record.frictionEvents);
    for (final file in record.editedFiles) {
      if (_seenEditedFiles.add(file)) {
        editedFiles.add(file);
      }
    }
    if (record.jjDiffStat.trim().isNotEmpty) {
      jjDiffStat = record.jjDiffStat;
    }
    if (record.finalResponse.trim().isNotEmpty) {
      finalResponse = record.finalResponse;
    }
  }
}
