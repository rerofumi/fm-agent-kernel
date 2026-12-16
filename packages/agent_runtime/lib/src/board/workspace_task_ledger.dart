import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../actor_session_manager.dart';
import '../stacked_task_manager.dart';
import 'persona_board_syscalls.dart' show resolveExistingPersonaIdInBotHome;
import 'plan_status_mainline_finalizer.dart';

/// Event kind emitted by [WorkspaceTaskLedger] / `BoardCoordinator` for UI/ACP
/// and `BoardEventBus` observers ([D-905], [D-910], [D-1323]).
enum BoardEventKind {
  cardCreated('card_created'),
  cardUpdated('card_updated'),
  cardsReordered('cards_reordered'),
  cardTransitioned('card_transitioned'),
  cardDeleted('card_deleted'),
  cardRunStarted('card_run_started'),
  cardRunFinished('card_run_finished'),
  cardReviewStarted('card_review_started'),
  cardReviewFinished('card_review_finished'),
  cardReviewAttentionRequired('card_review_attention_required'),
  cardInputRequested('card_input_requested'),
  cardBudgetExceeded('card_budget_exceeded'),
  cardIntegrationStarted('card_integration_started'),
  cardIntegrated('card_integrated'),
  cardIntegrationFailed('card_integration_failed'),
  cardWorkspaceArchived('card_workspace_archived'),
  planSquashed('plan_squashed');

  const BoardEventKind(this.wireValue);

  final String wireValue;
}

/// Structured board lifecycle event emitted strictly after persistence succeeds
/// and `WorkspaceTaskLedger._cardMutex` is released ([D-905], [D-910], [D-914], [D-1323]).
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

/// Result of cascading parent workspace updates to Stacked Changes descendants ([D-905] §4.2, [D-1323]).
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

/// Result of a Stacked Changes operation projected as [StackedTaskNode] + immutable descendant results ([D-1323]).
class TaskCascadeOutcome {
  TaskCascadeOutcome({
    required this.task,
    required List<StackedCascadeTaskResult> cascaded,
    required this.opId,
  }) : cascaded = List<StackedCascadeTaskResult>.unmodifiable(cascaded);

  final StackedTaskNode task;
  final List<StackedCascadeTaskResult> cascaded;
  final String opId;
}

/// Callback invoked after a card transition has been committed to disk and `_cardMutex` released.
typedef BoardTransitionCommittedCallback = Future<void> Function(
  BoardTransitionOutcome outcome,
);

/// Prepared result returned by [WorkspaceTaskLedger.prepareAnswerCardInput].
class PreparedCardAnswer {
  const PreparedCardAnswer({
    required this.card,
    required this.resumeTarget,
  });

  final BoardCard card;
  final CardResumeTarget resumeTarget;
}

/// Single failure item returned by [WorkspaceTaskLedger.batchDeleteCards].
class BoardBatchDeleteFailure {
  const BoardBatchDeleteFailure({
    required this.cardId,
    required this.code,
    required this.reason,
    required this.message,
  });

  final String cardId;
  final String code;
  final String reason;
  final String message;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'cardId': cardId,
        'code': code,
        'reason': reason,
        'message': message,
      };
}

/// Aggregated result returned by [WorkspaceTaskLedger.batchDeleteCards].
class BoardBatchDeleteResult {
  BoardBatchDeleteResult({
    required List<String> deletedCardIds,
    required List<BoardBatchDeleteFailure> failedCards,
    List<String> cascadedArchivedCardIds = const <String>[],
    List<String> clearedDependencyCardIds = const <String>[],
    List<String> detachedChildCardIds = const <String>[],
  })  : deletedCardIds = List<String>.unmodifiable(deletedCardIds),
        failedCards = List<BoardBatchDeleteFailure>.unmodifiable(failedCards),
        cascadedArchivedCardIds =
            List<String>.unmodifiable(cascadedArchivedCardIds),
        clearedDependencyCardIds =
            List<String>.unmodifiable(clearedDependencyCardIds),
        detachedChildCardIds = List<String>.unmodifiable(detachedChildCardIds);

  final List<String> deletedCardIds;
  final List<BoardBatchDeleteFailure> failedCards;
  final List<String> cascadedArchivedCardIds;
  final List<String> clearedDependencyCardIds;
  final List<String> detachedChildCardIds;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'deletedCardIds': deletedCardIds,
        'deletedCount': deletedCardIds.length,
        'failedCards': failedCards.map((f) => f.toJson()).toList(),
        'failedCount': failedCards.length,
        'cascadedArchivedCardIds': cascadedArchivedCardIds,
        if (clearedDependencyCardIds.isNotEmpty)
          'clearedDependencyCardIds': clearedDependencyCardIds,
        if (detachedChildCardIds.isNotEmpty)
          'detachedChildCardIds': detachedChildCardIds,
      };
}

/// Single confirmed subtask item submitted to [WorkspaceTaskLedger.batchCreateCards] ([D-1408]).
class BatchCreateCardItem {
  const BatchCreateCardItem({
    this.tempId,
    required this.title,
    this.description = '',
    this.acceptanceCriteria = '',
    this.assigneePersonaId,
    this.reviewerPersonaId,
    this.targetWorkspaceDir,
    this.parentTaskId,
    this.stackOnTempId,
    this.dependsOnCardIds = const <String>[],
    this.dependsOnTempIds = const <String>[],
    this.assignedModel,
    this.assignedReasoningEffort,
    this.maxReworks = BoardCard.defaultMaxReworks,
    this.maxReplans = BoardCard.defaultMaxReplans,
    this.budget = const CardBudget(),
    this.sortOrder,
    this.initialState,
  });

  final String? tempId;
  final String title;
  final String description;
  final String acceptanceCriteria;
  final String? assigneePersonaId;
  final String? reviewerPersonaId;
  final String? targetWorkspaceDir;
  final String? parentTaskId;
  final String? stackOnTempId;
  final List<String> dependsOnCardIds;
  final List<String> dependsOnTempIds;
  final String? assignedModel;
  final String? assignedReasoningEffort;
  final int maxReworks;
  final int maxReplans;
  final CardBudget budget;
  final int? sortOrder;
  final BoardCardState? initialState;
}

/// Workspace allocation style for [WorkspaceTaskLedger.createTaskOrCard] ([D-1323]).
enum WorkspaceAllocationMode {
  /// Kanban card workspace (`ws-card-<id>`, non-destructive base without advancing main `@`).
  card,

  /// Legacy Stacked Changes task workspace (`ws-task-<id>`, activates main tx when `baseChangeId` is omitted).
  legacyTask,
}

/// Pure in-memory [BoardCardStore] backend for standalone Mode A `StackedTaskManager`
/// sessions and tests that do not persist card files to disk ([D-1323]).
class InMemoryBoardCardStore implements BoardCardStore {
  InMemoryBoardCardStore({
    this.targetWorkspaceDir,
    SecretRedactor? redactor,
  }) : redactor = redactor ?? SecretRedactor();

  @override
  final String? agentHomeDir = null;

  @override
  final String? targetWorkspaceDir;

  @override
  final SecretRedactor redactor;

  final Map<String, BoardCard> _cards = <String, BoardCard>{};

  @override
  bool get isBotMode => false;

  @override
  String get cardsRootDir => targetWorkspaceDir == null
      ? ''
      : p.normalize(
          p.join(targetWorkspaceDir!.trim(), '.agent_os', 'kanban', 'cards'),
        );

  @override
  String cardFilePath(String cardId) {
    final err = BoardCard.validateCardId(cardId);
    if (err != null) {
      throw ArgumentError.value(cardId, 'cardId', err.message);
    }
    return p.normalize(p.join(cardsRootDir, '$cardId.json'));
  }

  @override
  String? cardArtifactsDirPath(String cardId) {
    final err = BoardCard.validateCardId(cardId);
    if (err != null) {
      throw ArgumentError.value(cardId, 'cardId', err.message);
    }
    return null;
  }

  @override
  Future<SyscallResult<BoardCard>> save(BoardCard card) async {
    final idErr = BoardCard.validateCardId(card.cardId);
    if (idErr != null) {
      return SyscallResult<BoardCard>.failure(idErr);
    }
    final validationErr = card.validate();
    if (validationErr != null) {
      return SyscallResult<BoardCard>.failure(validationErr);
    }
    final redacted = BoardCardMarkdownCodec.redactCard(
      card,
      redactor: redactor,
    );
    _cards[redacted.cardId] = redacted;
    return SyscallResult<BoardCard>.success(redacted);
  }

  @override
  Future<SyscallResult<BoardCard>> load(String cardId) async {
    final idErr = BoardCard.validateCardId(cardId);
    if (idErr != null) {
      return SyscallResult<BoardCard>.failure(idErr);
    }
    final card = _cards[cardId];
    if (card == null) {
      return SyscallResult<BoardCard>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'CARD_NOT_FOUND',
          message: 'Card "$cardId" was not found in memory store.',
          recoverable: true,
        ),
      );
    }
    return SyscallResult<BoardCard>.success(card);
  }

  @override
  Future<List<BoardCard>> loadAll({
    void Function(String filePath, String error)? onCorruptedFile,
  }) async {
    final list = _cards.values.toList(growable: false)
      ..sort(BoardCard.comparePriority);
    return list;
  }

  @override
  Future<SyscallResult<bool>> delete(String cardId) async {
    final idErr = BoardCard.validateCardId(cardId);
    if (idErr != null) {
      return SyscallResult<bool>.failure(idErr);
    }
    return SyscallResult<bool>.success(_cards.remove(cardId) != null);
  }
}

/// Single Source of Truth (SSOT) workspace task & Kanban card DAG ledger ([D-905], [D-906], [D-1323]).
///
/// Maintains:
/// - A single immutable `Map<String, BoardCard> _cards` and parent->children adjacency index.
/// - Strict unidirectional lock hierarchy: Level 1 (`_cardMutex`) -> Level 2 (`JjDriver._mutex`) -> Level 3 (`JjCliRunner`).
/// - Strict persistence-before-swap and post-unlock event emission (`40_specification.md` §4.1 #3).
/// - Both `BoardCoordinator` (Mode B/C & Mode A Kanban) and `StackedTaskManager` (`sys_task_stack` / `stack_*` RPC)
///   operate directly over this single ledger with zero bidirectional synchronization callbacks.
class WorkspaceTaskLedger {
  WorkspaceTaskLedger({
    required this.agentHomeDir,
    required String defaultTargetWorkspaceDir,
    required this.store,
    required this.repoLockRegistry,
    required this.jjExecutable,
    required this.clock,
    required this.resolvePubOffline,
    required this.onEmitEvent,
    JjDriver? primaryJjDriver,
    this.persistWorkspacesOnDispose = true,
    this.autoIntegrateOnDone = false,
    this.autoArchiveOnIntegrated = true,
    this.isCardActiveProbe,
    this.onCardStateChanged,
  }) : _defaultTargetWorkspaceDir =
            p.normalize(p.absolute(defaultTargetWorkspaceDir)) {
    final JjDriver resolvedPrimary = primaryJjDriver ??
        _buildJjDriverForDirectory(
          _defaultTargetWorkspaceDir,
          allowMissingJj: true,
        );
    _primaryJjDriver = resolvedPrimary;

    final primaryIdRes =
        JjRepositoryIdentity.tryResolve(resolvedPrimary.workspaceHostRoot);
    if (primaryIdRes.ok) {
      _jjDriversByRepoKey.putIfAbsent(
        primaryIdRes.value!.canonicalStoreKey,
        () => resolvedPrimary,
      );
    }
  }

  /// Sentinel distinguishing omitted optional nullable parameters from explicit `null` clearing.
  static const Object unset = Object();

  final String? agentHomeDir;
  String _defaultTargetWorkspaceDir;
  final BoardCardStore store;
  final JjRepositoryLockRegistry repoLockRegistry;
  final String jjExecutable;
  final DateTime Function() clock;
  final bool resolvePubOffline;
  final void Function(BoardEvent event) onEmitEvent;
  final bool persistWorkspacesOnDispose;
  final bool autoIntegrateOnDone;
  final bool autoArchiveOnIntegrated;

  /// Optional runtime probe returning `true` when [cardId] has an active run on `BoardEventBusRunner` ([D-1402]).
  bool Function(String cardId)? isCardActiveProbe;

  /// Single unified callback invoked AFTER `store.save` succeeds and Level 1 `_cardMutex`
  /// is released whenever a card's `state` changes (excluding startup `in_progress -> paused` demotion) ([D-1406]).
  void Function(BoardCard previous, BoardCard updated)? onCardStateChanged;

  /// Thin `sys_task_stack` / `stack_*` facade backed directly by this single ledger ([D-1323]).
  late final StackedTaskManager stackedTaskManager = StackedTaskManager(
    jjDriver: _primaryJjDriver,
    ledger: this,
    persistWorkspacesOnDispose: persistWorkspacesOnDispose,
  );
  late JjDriver _primaryJjDriver;

  /// Current default target repository directory for newly created cards ([D-1409]).
  String get defaultTargetWorkspaceDir => _defaultTargetWorkspaceDir;

  /// Dynamically updates [defaultTargetWorkspaceDir] and [primaryJjDriver] to a validated
  /// `.jj` repository without interrupting or mutating existing cards ([D-1409]).
  Future<SyscallResult<String>> updateDefaultTargetWorkspaceDir(
    String newDir,
  ) {
    final trimmed = newDir.trim();
    if (trimmed.isEmpty) {
      return Future<SyscallResult<String>>.value(
        const SyscallResult<String>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'NOT_A_JJ_REPO',
            message: 'Target workspace directory must not be empty.',
            recoverable: true,
          ),
        ),
      );
    }
    final normalized = p.normalize(p.absolute(trimmed));
    final identityRes = JjRepositoryIdentity.tryResolve(normalized);
    if (!identityRes.ok) {
      return Future<SyscallResult<String>>.value(
        SyscallResult<String>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'NOT_A_JJ_REPO',
            message:
                'Target workspace "$normalized" is not a valid Jujutsu repository: ${identityRes.error!.message}',
            recoverable: true,
          ),
        ),
      );
    }
    final identity = identityRes.value!;
    return _cardMutex.synchronized(() async {
      final nextDriver = jjDriverForRepo(identity);
      _defaultTargetWorkspaceDir = identity.workspaceRoot;
      _primaryJjDriver = nextDriver;
      return SyscallResult<String>.success(_defaultTargetWorkspaceDir);
    });
  }

  /// Level 1 ledger mutex ([D-901] §4.2, [D-1323]). Never held across LLM runs.
  final AsyncMutex _cardMutex = AsyncMutex();

  /// Single in-memory SSOT of immutable [BoardCard] records keyed by `cardId`.
  final Map<String, BoardCard> _cards = <String, BoardCard>{};

  /// Parent -> ordered direct child IDs adjacency index kept strictly synchronized with [_cards].
  final Map<String, List<String>> _childrenByParent = <String, List<String>>{};

  /// Transient runtime active PID per task/card for `StackedTaskNode.activePid` projection.
  final Map<String, Pid> _activePidByTaskId = <String, Pid>{};

  final Map<String, JjDriver> _jjDriversByRepoKey = <String, JjDriver>{};

  int _cardSeq = 0;
  int _taskSeq = 0;
  bool _restored = false;

  bool get isRestored => _restored;

  /// Primary [JjDriver] bound to [defaultTargetWorkspaceDir].
  JjDriver get primaryJjDriver => _primaryJjDriver;

  /// Unmodifiable snapshot of all in-memory cards.
  List<BoardCard> get cards => List<BoardCard>.unmodifiable(_cards.values);

  /// Top-level cards with no [BoardCard.parentTaskId].
  List<BoardCard> get rootCards => _cards.values
      .where((c) => c.parentTaskId == null)
      .toList(growable: false);

  /// Looks up a card in memory by [cardId].
  BoardCard? getCard(String cardId) => _cards[cardId];

  /// Looks up a card by its current `jj` [workingChangeId].
  BoardCard? findCardByWorkingChangeId(String changeId) {
    if (changeId.isEmpty) {
      return null;
    }
    for (final card in _cards.values) {
      if (card.workingChangeId == changeId) {
        return card;
      }
    }
    return null;
  }

  /// Projects [card] into a [StackedTaskNode] snapshot preserving transient `activePid`.
  StackedTaskNode toTaskNode(BoardCard card) =>
      card.toStackedTaskNode(activePid: _activePidByTaskId[card.cardId]);

  /// Projects the card identified by [taskId] to a [StackedTaskNode], or `null` if absent.
  StackedTaskNode? getTaskNode(String taskId) {
    final card = _cards[taskId];
    return card == null ? null : toTaskNode(card);
  }

  /// All registered cards projected as [StackedTaskNode]s in insertion order.
  List<StackedTaskNode> get allTaskNodes =>
      _cards.values.map(toTaskNode).toList(growable: false);

  /// All root cards projected as [StackedTaskNode]s.
  List<StackedTaskNode> get rootTaskNodes =>
      rootCards.map(toTaskNode).toList(growable: false);

  /// Direct child cards of [parentCardId].
  List<BoardCard> childrenOf(String parentCardId) {
    final ids = _childrenByParent[parentCardId];
    if (ids == null || ids.isEmpty) {
      return const <BoardCard>[];
    }
    return ids
        .map((id) => _cards[id])
        .whereType<BoardCard>()
        .toList(growable: false);
  }

  /// Returns `true` when [cardId] has any direct children in the DAG.
  bool hasDescendants(String cardId) {
    final ids = _childrenByParent[cardId];
    if (ids != null && ids.isNotEmpty) {
      return true;
    }
    return _cards.values.any((c) => c.parentTaskId == cardId);
  }

  /// Returns `true` when [cardId] has any descendant whose isolated workspace
  /// is still unarchived (or whose state is not yet `done`) ([D-1816]).
  bool hasUnarchivedDescendantsLocked(String cardId) {
    final visited = <String>{cardId};
    final queue = Queue<String>()..add(cardId);
    while (queue.isNotEmpty) {
      final current = queue.removeFirst();
      final childIds = <String>{
        ...?_childrenByParent[current],
        for (final c in _cards.values)
          if (c.parentTaskId == current) c.cardId,
      };
      for (final childId in childIds) {
        if (!visited.add(childId)) {
          continue;
        }
        final child = _cards[childId];
        if (child == null) {
          continue;
        }
        if (!child.workspaceArchived || child.state != BoardCardState.done) {
          return true;
        }
        queue.add(childId);
      }
    }
    return false;
  }

  /// Returns whether [dep] has satisfied all completion & mainline integration
  /// criteria required before downstream dependent cards may start ([D-1812]).
  bool isDependencySatisfiedLocked(BoardCard dep) {
    if (dep.state != BoardCardState.done) {
      return false;
    }
    if (autoIntegrateOnDone) {
      if (!dep.integrationStatus.isSatisfiedForDependency) {
        return false;
      }
      final header = dep.parseAoDevHeader();
      if (header != null &&
          header.isAcceptance &&
          (dep.finalizerCommitId == null ||
              dep.finalizerCommitId!.trim().isEmpty)) {
        return false;
      }
    }
    return true;
  }

  /// Returns unmet dependency card IDs for [cardId] in deterministic order ([D-1812]).
  List<String> unmetDependencyCardIds(String cardId) {
    final card = _cards[cardId];
    if (card == null) {
      return const <String>[];
    }
    return unmetDependencyCardIdsLocked(card);
  }

  /// Returns unmet dependency card IDs for [card] ([D-1812]).
  List<String> unmetDependencyCardIdsLocked(BoardCard card) {
    if (card.dependsOnCardIds.isEmpty) {
      return const <String>[];
    }
    final unmet = <String>[];
    for (final depId in card.dependsOnCardIds) {
      final dep = _cards[depId];
      if (dep == null || !isDependencySatisfiedLocked(dep)) {
        unmet.add(depId);
      }
    }
    return List<String>.unmodifiable(unmet);
  }

  /// Returns all descendant cards of [rootCardId] in BFS topological order
  /// (children -> grandchildren -> ...).
  List<BoardCard> descendantsInTopologicalOrder(String rootCardId) {
    if (!_cards.containsKey(rootCardId)) {
      return const <BoardCard>[];
    }
    final result = <BoardCard>[];
    final visited = <String>{rootCardId};
    final queue = Queue<String>()..add(rootCardId);

    while (queue.isNotEmpty) {
      final currentId = queue.removeFirst();
      final childIds = _childrenByParent[currentId];
      if (childIds == null) {
        continue;
      }
      for (final childId in childIds) {
        if (visited.add(childId)) {
          final childCard = _cards[childId];
          if (childCard != null) {
            result.add(childCard);
            queue.add(childId);
          }
        }
      }
    }
    return List<BoardCard>.unmodifiable(result);
  }

  /// Returns the cached [JjDriver] for [identity], sharing [repoLockRegistry]'s mutex.
  JjDriver jjDriverForRepo(JjRepositoryIdentity identity) {
    return _jjDriversByRepoKey.putIfAbsent(identity.canonicalStoreKey, () {
      return JjDriver.forWorkspace(
        identity.workspaceRoot,
        jjExecutable: jjExecutable,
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

  JjDriver _jjDriverForCardOrPrimary(BoardCard card) {
    return jjDriverForCard(card) ?? _primaryJjDriver;
  }

  /// Forward-locked working-copy snapshot + automatic stacked descendant cascade for
  /// `HostFsDriver` / `Win32JobExecDriver` ([D-1323] §2).
  ///
  /// Strictly acquires Level 1 (`_cardMutex`) BEFORE invoking Level 2 (`jjDriver`),
  /// guaranteeing zero reverse dependency and deadlock-free automatic cascade on file writes.
  Future<SyscallResult<JjAuditInfo>> syncWorkingCopyAndCascadeForPcb(
    ProcessControlBlock pcb,
    JjDriver jjDriver,
  ) async {
    final pendingEvents = <BoardEvent>[];
    final result = await _cardMutex.synchronized(() async {
      final snapRes = await jjDriver.syncWorkingCopySnapshotForPcb(pcb);
      if (!snapRes.ok) {
        return snapRes;
      }
      final auditInfo = snapRes.value!;
      final changeId = auditInfo.jjChangeId ?? '';
      if (changeId.isNotEmpty) {
        final card = findCardByWorkingChangeId(changeId);
        if (card != null &&
            card.diagnosticReason != 'BROKEN_PARENT_LINK' &&
            card.diagnosticReason?.startsWith('CORRUPTED_CARD_FILE') != true) {
          await _syncCardAndCascadeLocked(
            card.cardId,
            alreadySnapshottedOpId: auditInfo.jjOpId ?? '',
            overrideDriver: jjDriver,
            requireCardRepo: false,
            pendingEvents: pendingEvents,
          );
        }
      }
      return SyscallResult<JjAuditInfo>.success(auditInfo);
    });
    _emitAll(pendingEvents);
    return result;
  }

  /// Creates a new persistent [BoardCard] and its isolated `ws-card-<cardId>` workspace
  /// without advancing the main repository's `@` ([D-905] §4.2, [D-1323], [D-1402]).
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
    final res = await createTaskOrCard(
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
      reasoningEffortFieldName: 'assignedReasoningEffort',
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
      allocationMode: WorkspaceAllocationMode.card,
      dartExecutable: dartExecutable,
      pubGetEnvironment: pubGetEnvironment,
    );
    if (!res.ok) {
      return SyscallResult<BoardCard>.failure(res.error!);
    }
    return SyscallResult<BoardCard>.success(res.value!.card);
  }

  /// Unified card / stacked-task creation writing to the single [store] and [_cards] DAG,
  /// with compensation workspace cleanup on persistence failure ([D-905], [D-1323], [D-1402]).
  Future<SyscallResult<({BoardCard card, String jjOpId})>> createTaskOrCard({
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
    String reasoningEffortFieldName = 'assignedReasoningEffort',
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
    WorkspaceAllocationMode allocationMode = WorkspaceAllocationMode.card,
    String dartExecutable = 'dart',
    Map<String, String>? pubGetEnvironment,
  }) async {
    final isLegacyTask = allocationMode == WorkspaceAllocationMode.legacyTask;
    BoardEvent? pendingEvent;

    final result = await _cardMutex.synchronized(() async {
      final trimmedTitle = title.trim();
      if (trimmedTitle.isEmpty) {
        return SyscallResult<({BoardCard card, String jjOpId})>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: isLegacyTask ? 'INVALID_ARGS' : 'INVALID_CARD_TITLE',
            message: isLegacyTask
                ? 'Argument "title" must be a non-empty string.'
                : 'Card title must not be empty.',
            recoverable: true,
          ),
        );
      }

      final budgetErr = budget.validate();
      if (budgetErr != null) {
        return SyscallResult<({BoardCard card, String jjOpId})>.failure(
          budgetErr,
        );
      }

      if (maxReworks < 0 || maxReplans < 0) {
        return SyscallResult<({BoardCard card, String jjOpId})>.failure(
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
          return SyscallResult<({BoardCard card, String jjOpId})>.failure(
            parsedModel.error!,
          );
        }
        normalizedModel = parsedModel.value!.canonicalId;
      }

      final parsedEffortRes = ReasoningEffort.parseOptional(
        assignedReasoningEffort,
        fieldName: reasoningEffortFieldName,
      );
      if (!parsedEffortRes.ok) {
        return SyscallResult<({BoardCard card, String jjOpId})>.failure(
          parsedEffortRes.error!,
        );
      }
      final normalizedEffort = parsedEffortRes.value!.effort;

      final cleanAssignee = normalizeOptional(assigneePersonaId);
      final cleanReviewer = normalizeOptional(reviewerPersonaId);
      if (cleanAssignee != null &&
          cleanReviewer != null &&
          cleanAssignee.toLowerCase() == cleanReviewer.toLowerCase()) {
        return const SyscallResult<({BoardCard card, String jjOpId})>.failure(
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
      if (cardId != null && cardId.trim().isNotEmpty) {
        final trimmedId = cardId.trim();
        if (!StackedTaskRegistry.isValidTaskId(trimmedId)) {
          return SyscallResult<({BoardCard card, String jjOpId})>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: isLegacyTask ? 'INVALID_TASK_ID' : 'INVALID_CARD_ID',
              message: isLegacyTask
                  ? 'Invalid taskId "$trimmedId": must match [a-zA-Z0-9_-]{1,48}.'
                  : 'Invalid cardId "$trimmedId": must match [a-zA-Z0-9_-]{1,48}.',
              recoverable: true,
            ),
          );
        }
        if (_cards.containsKey(trimmedId)) {
          return SyscallResult<({BoardCard card, String jjOpId})>.failure(
            SyscallError(
              code: SyscallErrorCode.eexist,
              reason:
                  isLegacyTask ? 'TASK_ALREADY_EXISTS' : 'CARD_ALREADY_EXISTS',
              message: isLegacyTask
                  ? 'Task "$trimmedId" is already registered.'
                  : 'Board card "$trimmedId" already exists.',
              recoverable: true,
            ),
          );
        }
        effectiveCardId = trimmedId;
      } else if (cardId != null && !isLegacyTask) {
        // Explicit empty string cardId on createCard -> INVALID_CARD_ID.
        return SyscallResult<({BoardCard card, String jjOpId})>.failure(
          BoardCard.validateCardId(cardId.trim())!,
        );
      } else if (isLegacyTask) {
        do {
          _taskSeq += 1;
          effectiveCardId = 'task_${_taskSeq.toString().padLeft(2, '0')}';
        } while (_cards.containsKey(effectiveCardId));
      } else {
        do {
          _cardSeq += 1;
          effectiveCardId = 'card_${_cardSeq.toString().padLeft(2, '0')}';
        } while (_cards.containsKey(effectiveCardId));
      }

      BoardCard? parentCard;
      final cleanParentId = normalizeOptional(parentTaskId);
      if (cleanParentId != null) {
        if (cleanParentId == effectiveCardId) {
          return const SyscallResult<({BoardCard card, String jjOpId})>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'STACK_CYCLE_DETECTED',
              message: 'A stacked task cannot be its own parent.',
              recoverable: true,
            ),
          );
        }
        parentCard = _cards[cleanParentId];
        if (parentCard == null) {
          return SyscallResult<({BoardCard card, String jjOpId})>.failure(
            SyscallError(
              code: SyscallErrorCode.enoent,
              reason: isLegacyTask ? 'TASK_NOT_FOUND' : 'CARD_NOT_FOUND',
              message: isLegacyTask
                  ? 'Parent task "$cleanParentId" was not found.'
                  : 'Parent card "$cleanParentId" was not found.',
              recoverable: true,
            ),
          );
        }
        if (_wouldCreateCycle(effectiveCardId, cleanParentId)) {
          return SyscallResult<({BoardCard card, String jjOpId})>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'STACK_CYCLE_DETECTED',
              message:
                  'Registering "$effectiveCardId" under "$cleanParentId" would create a dependency cycle.',
              recoverable: true,
            ),
          );
        }
      }

      // Zero-side-effect dependency validation & transition gate BEFORE workspace allocation ([D-1811], [D-1812]).
      final normDepsRes = _normalizeDependencyIds(dependsOnCardIds);
      if (!normDepsRes.ok) {
        return SyscallResult<({BoardCard card, String jjOpId})>.failure(
          normDepsRes.error!,
        );
      }
      final normalizedDeps = normDepsRes.value!;
      for (final depId in normalizedDeps) {
        if (depId == effectiveCardId) {
          return SyscallResult<({BoardCard card, String jjOpId})>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'DEPENDENCY_CYCLE_DETECTED',
              message: 'Card "$effectiveCardId" cannot depend on itself.',
              recoverable: true,
              details: <String, dynamic>{
                'cyclePath': <String>[effectiveCardId, effectiveCardId],
              },
            ),
          );
        }
        if (!_cards.containsKey(depId)) {
          return SyscallResult<({BoardCard card, String jjOpId})>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'DEPENDENCY_CARD_NOT_FOUND',
              message:
                  'Dependency card "$depId" referenced by "$effectiveCardId" does not exist.',
              recoverable: true,
              details: <String, dynamic>{'dependencyCardId': depId},
            ),
          );
        }
      }

      final effectiveState = initialState ??
          (autoStart ? BoardCardState.ready : BoardCardState.backlog);
      if (effectiveState == BoardCardState.ready ||
          effectiveState == BoardCardState.inProgress) {
        final unmet = <String>[
          for (final depId in normalizedDeps)
            if (!isDependencySatisfiedLocked(_cards[depId]!)) depId,
        ];
        if (unmet.isNotEmpty) {
          return SyscallResult<({BoardCard card, String jjOpId})>.failure(
            SyscallError(
              code: SyscallErrorCode.econflict,
              reason: 'UNMET_CARD_DEPENDENCIES',
              message:
                  'Card "$effectiveCardId" cannot start in "${effectiveState.wireValue}" while dependencies remain incomplete/unintegrated: ${unmet.join(', ')}.',
              recoverable: true,
              details: <String, dynamic>{
                'cardId': effectiveCardId,
                'unmetDependencyCardIds': unmet,
              },
            ),
          );
        }
      }

      final rawTarget = normalizeOptional(targetWorkspaceDir) ??
          parentCard?.targetWorkspaceDir ??
          defaultTargetWorkspaceDir;
      final normalizedTarget = p.normalize(p.absolute(rawTarget));

      final JjDriver jjDriver;
      final String resolvedTargetWorkspaceDir;
      String? effectiveBase = normalizeOptional(baseChangeId);

      if (isLegacyTask) {
        final targetIdentityRes =
            JjRepositoryIdentity.tryResolve(normalizedTarget);
        if (parentCard != null) {
          effectiveBase = parentCard.workingChangeId;
          jjDriver = _jjDriverForCardOrPrimary(parentCard);
          resolvedTargetWorkspaceDir = parentCard.targetWorkspaceDir.isNotEmpty
              ? parentCard.targetWorkspaceDir
              : (targetIdentityRes.ok
                  ? targetIdentityRes.value!.workspaceRoot
                  : normalizedTarget);
        } else if (targetIdentityRes.ok) {
          jjDriver = jjDriverForRepo(targetIdentityRes.value!);
          resolvedTargetWorkspaceDir = targetIdentityRes.value!.workspaceRoot;
        } else {
          jjDriver = _primaryJjDriver;
          resolvedTargetWorkspaceDir = normalizedTarget;
        }
      } else {
        final targetIdentityRes =
            JjRepositoryIdentity.tryResolve(normalizedTarget);
        if (!targetIdentityRes.ok) {
          return SyscallResult<({BoardCard card, String jjOpId})>.failure(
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
        if (parentCard != null) {
          final parentIdentityRes =
              JjRepositoryIdentity.tryResolve(parentCard.targetWorkspaceDir);
          if (!parentIdentityRes.ok ||
              parentIdentityRes.value!.canonicalStoreKey !=
                  targetIdentity.canonicalStoreKey) {
            return SyscallResult<({BoardCard card, String jjOpId})>.failure(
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
        jjDriver = jjDriverForRepo(targetIdentity);
        resolvedTargetWorkspaceDir = targetIdentity.workspaceRoot;
      }

      final SyscallResult<AllocatedWorkspace> allocRes;
      if (isLegacyTask) {
        allocRes = await jjDriver.allocateTaskWorkspace(
          taskId: effectiveCardId,
          baseChangeId: effectiveBase,
          description: 'task($effectiveCardId): $trimmedTitle',
        );
      } else {
        allocRes = await jjDriver.allocateCardWorkspace(
          cardId: effectiveCardId,
          baseChangeId: effectiveBase,
          description: 'card($effectiveCardId): $trimmedTitle',
          resolvePubOffline: resolvePubOffline,
          dartExecutable: dartExecutable,
          pubGetEnvironment: pubGetEnvironment,
        );
      }
      if (!allocRes.ok) {
        return SyscallResult<({BoardCard card, String jjOpId})>.failure(
          allocRes.error!,
        );
      }
      final ws = allocRes.value!;

      if (isLegacyTask && resolvePubOffline) {
        final pubRes = await JjWorkspaceOps.runDartPubGetOfflineSafe(
          workspaceRoot: ws.workspaceRoot,
          dartExecutable: dartExecutable,
          environment: pubGetEnvironment,
        );
        if (!pubRes.ok) {
          await jjDriver.removeTaskWorkspace(
            workspaceName: ws.workspaceName,
            workspaceRoot: ws.workspaceRoot,
            workingChangeId: ws.workingChangeId,
            abandonChange: true,
          );
          return SyscallResult<({BoardCard card, String jjOpId})>.failure(
            pubRes.error!,
          );
        }
      }

      final nowUtc = clock().toUtc().toIso8601String();
      final effectiveActorId =
          normalizeOptional(actorId) ?? actorType.wireValue;
      final effectiveSortOrder = sortOrder ??
          _computeInitialSortOrderLocked(position: position);
      final card = BoardCard(
        cardId: effectiveCardId,
        title: trimmedTitle,
        state: effectiveState,
        parentTaskId: cleanParentId,
        targetWorkspaceDir: resolvedTargetWorkspaceDir,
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
        sortOrder: effectiveSortOrder,
        originChatContextId: normalizeOptional(originChatContextId),
        originPersonaId: normalizeOptional(originPersonaId),
        decomposedFromCardId: normalizeOptional(decomposedFromCardId),
        dependsOnCardIds: normalizedDeps,
        discussionLog: isLegacyTask
            ? const <BoardDiscussionEntry>[]
            : <BoardDiscussionEntry>[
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
        // Compensation rollback on store write failure (40_specification.md §4.1 #3).
        await jjDriver.removeTaskWorkspace(
          workspaceName: ws.workspaceName,
          workspaceRoot: ws.workspaceRoot,
          workingChangeId: ws.workingChangeId,
          abandonChange: true,
        );
        return SyscallResult<({BoardCard card, String jjOpId})>.failure(
          saveRes.error!,
        );
      }

      final savedCard = saveRes.value!;
      _putCard(savedCard);
      pendingEvent = BoardEvent(
        kind: BoardEventKind.cardCreated,
        cardId: savedCard.cardId,
        card: savedCard,
        toState: savedCard.state,
        personaId: savedCard.assigneePersonaId,
        contextId: 'card:${savedCard.cardId}',
        runPhase: 'task',
        timestampUtc: nowUtc,
      );
      return SyscallResult<({BoardCard card, String jjOpId})>.success(
        (card: savedCard, jjOpId: ws.currentOpId),
      );
    });

    if (pendingEvent != null) {
      onEmitEvent(pendingEvent!);
    }
    return result;
  }

  /// Continuously updates card fields across all 10 states while preserving
  /// Segregation of Duties (`implementedByPersonaIds` immutability), cumulative
  /// `CardBudget` counters, and active-workspace isolation ([D-1402]).
  Future<SyscallResult<BoardCard>> updateCard({
    required String cardId,
    String? title,
    String? description,
    String? acceptanceCriteria,
    Object? assigneePersonaId = unset,
    Object? reviewerPersonaId = unset,
    String? targetWorkspaceDir,
    Object? parentTaskId = unset,
    Object? assignedModel = unset,
    Object? assignedReasoningEffort = unset,
    int? maxReworks,
    int? maxReplans,
    CardBudget? budgetLimits,
    int? sortOrder,
    Object? originChatContextId = unset,
    Object? originPersonaId = unset,
    List<String>? dependsOnCardIds,
    Map<String, dynamic>? rawPatchForGuardCheck,
    BoardActorType actorType = BoardActorType.human,
    String? actorId,
    String dartExecutable = 'dart',
    Map<String, String>? pubGetEnvironment,
  }) async {
    final pendingEvents = <BoardEvent>[];
    final result = await _cardMutex.synchronized(() async {
      final existing = _cards[cardId];
      if (existing == null) {
        return SyscallResult<BoardCard>.failure(_cardNotFound(cardId));
      }

      // 1. Governance immutability guard: reject any attempt to alter implementedByPersonaIds.
      if (rawPatchForGuardCheck != null &&
          rawPatchForGuardCheck.containsKey('implementedByPersonaIds')) {
        final rawImpl = rawPatchForGuardCheck['implementedByPersonaIds'];
        var matchesExisting = false;
        if (rawImpl is List &&
            rawImpl.length == existing.implementedByPersonaIds.length) {
          matchesExisting = true;
          for (var i = 0; i < rawImpl.length; i++) {
            if (rawImpl[i] is! String ||
                (rawImpl[i] as String) !=
                    existing.implementedByPersonaIds[i]) {
              matchesExisting = false;
              break;
            }
          }
        }
        if (!matchesExisting) {
          return const SyscallResult<BoardCard>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'IMMUTABLE_GOVERNANCE_FIELD',
              message:
                  'Field "implementedByPersonaIds" is kernel-managed and cannot be modified.',
              recoverable: true,
            ),
          );
        }
      }

      // 2. Pure field validations (Zero-Side-Effect Rejection).
      String? nextTitle;
      if (title != null) {
        final trimmed = title.trim();
        if (trimmed.isEmpty) {
          return const SyscallResult<BoardCard>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_CARD_TITLE',
              message: 'Card title must not be empty.',
              recoverable: true,
            ),
          );
        }
        nextTitle = trimmed;
      }

      if ((maxReworks != null && maxReworks < 0) ||
          (maxReplans != null && maxReplans < 0)) {
        return SyscallResult<BoardCard>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_CARD_LIMITS',
            message:
                'maxReworks (${maxReworks ?? existing.maxReworks}) and maxReplans (${maxReplans ?? existing.maxReplans}) must be >= 0.',
            recoverable: true,
          ),
        );
      }

      final hasModelUpdate = !identical(assignedModel, unset);
      String? nextModel = existing.assignedModel;
      if (hasModelUpdate) {
        final rawModel = assignedModel as String?;
        final clean = normalizeOptional(rawModel);
        if (clean == null) {
          nextModel = null;
        } else {
          final parsed = ModelIdentifier.parse(clean);
          if (!parsed.ok) {
            return SyscallResult<BoardCard>.failure(parsed.error!);
          }
          nextModel = parsed.value!.canonicalId;
        }
      }

      final hasEffortUpdate = !identical(assignedReasoningEffort, unset);
      ReasoningEffort? nextEffort = existing.assignedReasoningEffort;
      if (hasEffortUpdate) {
        if (assignedReasoningEffort == null) {
          nextEffort = null;
        } else if (assignedReasoningEffort is ReasoningEffort) {
          nextEffort = assignedReasoningEffort;
        } else {
          final parsed = ReasoningEffort.parseOptional(
            assignedReasoningEffort,
            fieldName: 'assignedReasoningEffort',
          );
          if (!parsed.ok) {
            return SyscallResult<BoardCard>.failure(parsed.error!);
          }
          nextEffort = parsed.value!.effort;
        }
      }

      final String? nextAssignee = identical(assigneePersonaId, unset)
          ? existing.assigneePersonaId
          : normalizeOptional(assigneePersonaId as String?);
      final String? nextReviewer = identical(reviewerPersonaId, unset)
          ? existing.reviewerPersonaId
          : normalizeOptional(reviewerPersonaId as String?);

      if (nextAssignee != null &&
          nextReviewer != null &&
          nextAssignee.toLowerCase() == nextReviewer.toLowerCase()) {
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

      if (nextReviewer != null && existing.hasImplementer(nextReviewer)) {
        return SyscallResult<BoardCard>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'REVIEWER_ALREADY_IMPLEMENTER',
            message:
                'Persona "$nextReviewer" already implemented card "$cardId" and cannot be assigned as reviewer.',
            recoverable: true,
          ),
        );
      }

      // Preserve cumulative consumption counters when updating budget limits.
      CardBudget nextBudget = existing.budget;
      if (budgetLimits != null) {
        nextBudget = CardBudget(
          maxTotalTokens: budgetLimits.maxTotalTokens,
          maxUncachedPromptTokens: budgetLimits.maxUncachedPromptTokens,
          maxCostMicroUsd: budgetLimits.maxCostMicroUsd,
          consumedTotalTokens: existing.budget.consumedTotalTokens,
          consumedUncachedPromptTokens:
              existing.budget.consumedUncachedPromptTokens,
          consumedCostMicroUsd: existing.budget.consumedCostMicroUsd,
        );
        final budgetErr = nextBudget.validate();
        if (budgetErr != null) {
          return SyscallResult<BoardCard>.failure(budgetErr);
        }
      }

      final String? nextParentId = identical(parentTaskId, unset)
          ? existing.parentTaskId
          : normalizeOptional(parentTaskId as String?);
      final parentChanged = nextParentId != existing.parentTaskId;

      final cleanTargetDir = normalizeOptional(targetWorkspaceDir);
      final normalizedTargetInput = cleanTargetDir == null
          ? null
          : p.normalize(p.absolute(cleanTargetDir));
      final targetChanged = normalizedTargetInput != null &&
          !HostPathUtils.pathsEqual(
            normalizedTargetInput,
            existing.targetWorkspaceDir,
            makeAbsolute: true,
          );

      // 3. Active / done card structural retarget protection.
      final isActiveOrDone = existing.state == BoardCardState.inProgress ||
          existing.state == BoardCardState.done ||
          (isCardActiveProbe?.call(cardId) == true);
      if (isActiveOrDone && (parentChanged || targetChanged)) {
        return SyscallResult<BoardCard>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'CANNOT_RETARGET_ACTIVE_CARD',
            message:
                'Cannot change targetWorkspaceDir or parentTaskId while card "$cardId" is active or done (state=${existing.state.wireValue}).',
            recoverable: true,
          ),
        );
      }

      // 4. Validate parentTaskId / targetWorkspaceDir changes on inactive cards.
      JjRepositoryIdentity? newTargetIdentity;
      if (targetChanged) {
        final idRes = JjRepositoryIdentity.tryResolve(normalizedTargetInput);
        if (!idRes.ok) {
          return SyscallResult<BoardCard>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'NOT_A_JJ_REPO',
              message:
                  'Target workspace "$normalizedTargetInput" is not a valid Jujutsu repository: ${idRes.error!.message}',
              recoverable: true,
            ),
          );
        }
        newTargetIdentity = idRes.value!;
        if (hasDescendants(cardId)) {
          return SyscallResult<BoardCard>.failure(
            SyscallError(
              code: SyscallErrorCode.econflict,
              reason: 'WORKSPACE_HAS_CHANGES',
              message:
                  'Cannot retarget card "$cardId" to another repository while descendant cards exist.',
              recoverable: true,
            ),
          );
        }
      }

      BoardCard? newParentCard;
      if (nextParentId != null && (parentChanged || targetChanged)) {
        if (nextParentId == cardId || _wouldCreateCycle(cardId, nextParentId)) {
          return SyscallResult<BoardCard>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'STACK_CYCLE_DETECTED',
              message:
                  'Setting parentTaskId="$nextParentId" on "$cardId" would create a dependency cycle.',
              recoverable: true,
            ),
          );
        }
        newParentCard = _cards[nextParentId];
        if (newParentCard == null) {
          return SyscallResult<BoardCard>.failure(_cardNotFound(nextParentId));
        }
        final effectiveRepoPath =
            newTargetIdentity?.workspaceRoot ?? existing.targetWorkspaceDir;
        final cardRepoRes = JjRepositoryIdentity.tryResolve(effectiveRepoPath);
        final parentRepoRes =
            JjRepositoryIdentity.tryResolve(newParentCard.targetWorkspaceDir);
        if (!cardRepoRes.ok ||
            !parentRepoRes.ok ||
            cardRepoRes.value!.canonicalStoreKey !=
                parentRepoRes.value!.canonicalStoreKey) {
          return SyscallResult<BoardCard>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'CROSS_REPO_STACK_NOT_ALLOWED',
              message:
                  'Card "$cardId" must target the same Jujutsu repository as parent "$nextParentId".',
              recoverable: true,
            ),
          );
        }
      }

      // Validate updated dependsOnCardIds (existence, self-dep, 3-color DFS cycle, unmet gate)
      // strictly before any VCS adjustment or store.save ([D-1811], [D-1812]).
      List<String>? normalizedDeps;
      if (dependsOnCardIds != null) {
        final normDepsRes = _normalizeDependencyIds(dependsOnCardIds);
        if (!normDepsRes.ok) {
          return SyscallResult<BoardCard>.failure(normDepsRes.error!);
        }
        normalizedDeps = normDepsRes.value!;
        for (final depId in normalizedDeps) {
          if (depId == cardId) {
            return SyscallResult<BoardCard>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'DEPENDENCY_CYCLE_DETECTED',
                message: 'Card "$cardId" cannot depend on itself.',
                recoverable: true,
                details: <String, dynamic>{
                  'cyclePath': <String>[cardId, cardId],
                },
              ),
            );
          }
          if (!_cards.containsKey(depId)) {
            return SyscallResult<BoardCard>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'DEPENDENCY_CARD_NOT_FOUND',
                message:
                    'Dependency card "$depId" referenced by "$cardId" does not exist.',
                recoverable: true,
                details: <String, dynamic>{'dependencyCardId': depId},
              ),
            );
          }
        }

        final virtualAdjacency = <String, List<String>>{
          for (final c in _cards.values)
            c.cardId: <String>[
              ...(c.cardId == cardId ? normalizedDeps : c.dependsOnCardIds),
              if ((c.cardId == cardId ? nextParentId : c.parentTaskId) != null)
                (c.cardId == cardId ? nextParentId : c.parentTaskId)!,
            ],
        };
        final cycleErr = _detectDependencyCycle(
          adjacency: virtualAdjacency,
          rootIds: virtualAdjacency.keys,
        );
        if (cycleErr != null) {
          return SyscallResult<BoardCard>.failure(cycleErr);
        }

        if (existing.state == BoardCardState.ready ||
            existing.state == BoardCardState.inProgress) {
          final unmet = <String>[
            for (final depId in normalizedDeps)
              if (!isDependencySatisfiedLocked(_cards[depId]!)) depId,
          ];
          if (unmet.isNotEmpty) {
            return SyscallResult<BoardCard>.failure(
              SyscallError(
                code: SyscallErrorCode.econflict,
                reason: 'UNMET_CARD_DEPENDENCIES',
                message:
                    'Card "$cardId" in state "${existing.state.wireValue}" cannot add unmet dependencies: ${unmet.join(', ')}.',
                recoverable: true,
                details: <String, dynamic>{
                  'cardId': cardId,
                  'unmetDependencyCardIds': unmet,
                },
              ),
            );
          }
        }
      }

      // 5. Execute VCS adjustments for targetWorkspaceDir or parentTaskId changes.
      var nextTargetDir = existing.targetWorkspaceDir;
      var nextWorkspaceName = existing.workspaceName;
      var nextWorkspaceRoot = existing.workspaceRoot;
      var nextBaseChangeId = existing.baseChangeId;
      var nextWorkingChangeId = existing.workingChangeId;
      var nextCommitId = existing.commitId;
      var nextLastSyncedOpId = existing.lastSyncedOpId;
      var shouldCascadeAfterSave = false;

      if (targetChanged && newTargetIdentity != null) {
        final oldDriver = jjDriverForCard(existing);
        if (oldDriver != null &&
            existing.workspaceRoot.trim().isNotEmpty &&
            Directory(existing.workspaceRoot).existsSync()) {
          final isClean = await _isCardWorkspaceEmptyForRetarget(
            oldDriver,
            existing,
          );
          if (!isClean) {
            return SyscallResult<BoardCard>.failure(
              SyscallError(
                code: SyscallErrorCode.econflict,
                reason: 'WORKSPACE_HAS_CHANGES',
                message:
                    'Cannot retarget card "$cardId" because its existing workspace has uncommitted or recorded changes.',
                recoverable: true,
              ),
            );
          }
        }

        final newDriver = jjDriverForRepo(newTargetIdentity);
        final allocRes = await newDriver.allocateCardWorkspace(
          cardId: cardId,
          baseChangeId: newParentCard?.workingChangeId,
          description: 'card($cardId): ${nextTitle ?? existing.title}',
          resolvePubOffline: resolvePubOffline,
          dartExecutable: dartExecutable,
          pubGetEnvironment: pubGetEnvironment,
        );
        if (!allocRes.ok) {
          return SyscallResult<BoardCard>.failure(allocRes.error!);
        }
        final ws = allocRes.value!;

        if (oldDriver != null && existing.workspaceRoot.trim().isNotEmpty) {
          await oldDriver.removeTaskWorkspace(
            workspaceName: existing.workspaceName,
            workspaceRoot: existing.workspaceRoot,
            workingChangeId: existing.workingChangeId,
            abandonChange: true,
          );
        }

        nextTargetDir = newTargetIdentity.workspaceRoot;
        nextWorkspaceName = ws.workspaceName;
        nextWorkspaceRoot = ws.workspaceRoot;
        nextBaseChangeId = ws.baseChangeId;
        nextWorkingChangeId = ws.workingChangeId;
        nextCommitId = ws.commitId;
        nextLastSyncedOpId = ws.currentOpId.isEmpty ? null : ws.currentOpId;
      } else if (parentChanged) {
        final driver = jjDriverForCard(existing);
        if (driver != null && existing.workingChangeId.isNotEmpty) {
          String? destRev;
          if (newParentCard != null &&
              newParentCard.workingChangeId.isNotEmpty) {
            destRev = newParentCard.workingChangeId;
          } else {
            destRev = await _resolveMainlineBaseChangeId(driver);
          }
          if (destRev != null &&
              destRev.isNotEmpty &&
              destRev != existing.baseChangeId) {
            final rebaseRes = await driver.rebaseRevision(
              sourceRev: existing.workingChangeId,
              destinationRev: destRev,
              workspaceRoot: existing.workspaceRoot,
            );
            if (!rebaseRes.ok) {
              return SyscallResult<BoardCard>.failure(rebaseRes.error!);
            }
            nextBaseChangeId = destRev;
            if (rebaseRes.value != null && rebaseRes.value!.isNotEmpty) {
              nextLastSyncedOpId = rebaseRes.value!;
            }
            shouldCascadeAfterSave = hasDescendants(cardId);
          }
        }
      }

      final String? nextOriginChat = identical(originChatContextId, unset)
          ? existing.originChatContextId
          : normalizeOptional(originChatContextId as String?);
      final String? nextOriginPersona = identical(originPersonaId, unset)
          ? existing.originPersonaId
          : normalizeOptional(originPersonaId as String?);

      final nowUtc = clock().toUtc().toIso8601String();
      final effectiveActorId =
          normalizeOptional(actorId) ?? actorType.wireValue;
      final updated = existing
          .copyWith(
            title: nextTitle ?? existing.title,
            description: description ?? existing.description,
            acceptanceCriteria:
                acceptanceCriteria ?? existing.acceptanceCriteria,
            assigneePersonaId: nextAssignee,
            reviewerPersonaId: nextReviewer,
            targetWorkspaceDir: nextTargetDir,
            parentTaskId: nextParentId,
            workspaceName: nextWorkspaceName,
            workspaceRoot: nextWorkspaceRoot,
            baseChangeId: nextBaseChangeId,
            workingChangeId: nextWorkingChangeId,
            commitId: nextCommitId,
            lastSyncedOpId: nextLastSyncedOpId,
            assignedModel: nextModel,
            assignedReasoningEffort: nextEffort,
            maxReworks: maxReworks ?? existing.maxReworks,
            maxReplans: maxReplans ?? existing.maxReplans,
            budget: nextBudget,
            sortOrder: sortOrder ?? existing.sortOrder,
            originChatContextId: nextOriginChat,
            originPersonaId: nextOriginPersona,
            dependsOnCardIds: normalizedDeps ?? existing.dependsOnCardIds,
            updatedAtUtc: nowUtc,
          )
          .withAppendedDiscussion(
            BoardDiscussionEntry(
              timestampUtc: nowUtc,
              actorType: actorType.wireValue,
              actorId: effectiveActorId,
              eventKind: 'updated',
              fromState: existing.state.wireValue,
              toState: existing.state.wireValue,
              message: 'Updated card "$cardId" metadata.',
            ),
            updatedAtUtc: nowUtc,
          );

      final saveRes = await store.save(updated);
      if (!saveRes.ok) {
        return SyscallResult<BoardCard>.failure(saveRes.error!);
      }
      final saved = saveRes.value!;

      // Update adjacency index atomically after persistence succeeds.
      if (parentChanged) {
        if (existing.parentTaskId != null) {
          _childrenByParent[existing.parentTaskId!]?.remove(cardId);
        }
        if (saved.parentTaskId != null) {
          final children =
              _childrenByParent[saved.parentTaskId!] ??= <String>[];
          if (!children.contains(cardId)) {
            children.add(cardId);
          }
        }
      }
      _cards[cardId] = saved;
      pendingEvents.add(
        BoardEvent(
          kind: BoardEventKind.cardUpdated,
          cardId: cardId,
          card: saved,
          toState: saved.state,
          personaId: saved.assigneePersonaId,
          contextId: 'card:$cardId',
          runPhase: 'task',
          timestampUtc: nowUtc,
        ),
      );

      if (shouldCascadeAfterSave) {
        await _syncCardAndCascadeLocked(
          cardId,
          requireCardRepo: false,
          pendingEvents: pendingEvents,
        );
      }

      return SyscallResult<BoardCard>.success(_cards[cardId]!);
    });

    _emitAll(pendingEvents);
    return result;
  }

  /// Reorders cards either by explicit [orderedCardIds] or by moving a single
  /// [cardId] (`top` / `bottom` / `up` / `down` / [targetIndex]) within its lane,
  /// persisting normalized `sortOrder` (`10, 20, 30, ...`) and emitting one
  /// [BoardEventKind.cardsReordered] event after unlocking ([D-1402]).
  Future<SyscallResult<List<BoardCard>>> reorderCards({
    List<String>? orderedCardIds,
    String? cardId,
    String? position,
    int? targetIndex,
    BoardColumnKind? scopeColumn,
    String? targetWorkspaceDirFilter,
  }) async {
    BoardEvent? pendingEvent;
    final result = await _cardMutex.synchronized(() async {
      final allSorted = _cards.values.toList(growable: true)
        ..sort(BoardCard.comparePriority);

      late final List<BoardCard> nextOrder;
      String? primaryEventCardId;

      if (orderedCardIds != null) {
        final seen = <String>{};
        final explicitList = <BoardCard>[];
        for (final rawId in orderedCardIds) {
          final id = rawId.trim();
          if (!seen.add(id)) {
            return SyscallResult<List<BoardCard>>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'DUPLICATE_CARD_ID_IN_ORDER',
                message: 'Duplicate cardId "$id" in orderedCardIds.',
                recoverable: true,
              ),
            );
          }
          final card = _cards[id];
          if (card == null) {
            return SyscallResult<List<BoardCard>>.failure(_cardNotFound(id));
          }
          explicitList.add(card);
        }
        final remaining =
            allSorted.where((c) => !seen.contains(c.cardId)).toList();
        nextOrder = <BoardCard>[...explicitList, ...remaining];
        primaryEventCardId =
            explicitList.isNotEmpty ? explicitList.first.cardId : '';
      } else if (cardId != null && cardId.trim().isNotEmpty) {
        final id = cardId.trim();
        final target = _cards[id];
        if (target == null) {
          return SyscallResult<List<BoardCard>>.failure(_cardNotFound(id));
        }

        final normPos = position?.trim().toLowerCase();
        const validPositions = <String>{'top', 'bottom', 'up', 'down'};
        if (normPos != null &&
            normPos.isNotEmpty &&
            !validPositions.contains(normPos)) {
          return SyscallResult<List<BoardCard>>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_REORDER_POSITION',
              message:
                  'Invalid reorder position "$position". Expected one of: top, bottom, up, down.',
              recoverable: true,
            ),
          );
        }
        if ((normPos == null || normPos.isEmpty) && targetIndex == null) {
          return const SyscallResult<List<BoardCard>>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_REORDER_ARGS',
              message:
                  'reorderCards with cardId requires either "position" or "targetIndex".',
              recoverable: true,
            ),
          );
        }

        final effectiveCol = scopeColumn ?? target.resolveColumn();
        final cleanWsFilter = normalizeOptional(targetWorkspaceDirFilter);
        final scopedIndices = <int>[];
        final scopedCards = <BoardCard>[];
        for (var i = 0; i < allSorted.length; i++) {
          final c = allSorted[i];
          if (c.resolveColumn() != effectiveCol) {
            continue;
          }
          if (cleanWsFilter != null &&
              !HostPathUtils.pathsEqual(
                c.targetWorkspaceDir,
                cleanWsFilter,
                makeAbsolute: true,
              )) {
            continue;
          }
          scopedIndices.add(i);
          scopedCards.add(c);
        }

        final currentIdx = scopedCards.indexWhere((c) => c.cardId == id);
        if (currentIdx < 0) {
          nextOrder = allSorted;
        } else {
          final len = scopedCards.length;
          int desiredIdx;
          if (targetIndex != null) {
            desiredIdx = targetIndex.clamp(0, len - 1);
          } else {
            desiredIdx = switch (normPos) {
              'top' => 0,
              'bottom' => len - 1,
              'up' => currentIdx > 0 ? currentIdx - 1 : 0,
              'down' => currentIdx < len - 1 ? currentIdx + 1 : len - 1,
              _ => currentIdx,
            };
          }
          final moved = scopedCards.removeAt(currentIdx);
          scopedCards.insert(desiredIdx, moved);

          nextOrder = List<BoardCard>.from(allSorted);
          for (var j = 0; j < scopedIndices.length; j++) {
            nextOrder[scopedIndices[j]] = scopedCards[j];
          }
        }
        primaryEventCardId = id;
      } else {
        return const SyscallResult<List<BoardCard>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_REORDER_ARGS',
            message:
                'reorderCards requires either "orderedCardIds" or "cardId".',
            recoverable: true,
          ),
        );
      }

      // Assign normalized sortOrder (10, 20, 30, ...) and persist changed cards.
      final nowUtc = clock().toUtc().toIso8601String();
      final savedById = <String, BoardCard>{};
      for (var i = 0; i < nextOrder.length; i++) {
        final desiredOrder = (i + 1) * 10;
        final c = nextOrder[i];
        if (c.sortOrder != desiredOrder) {
          final updated = c.copyWith(
            sortOrder: desiredOrder,
            updatedAtUtc: nowUtc,
          );
          final saveRes = await store.save(updated);
          if (!saveRes.ok) {
            return SyscallResult<List<BoardCard>>.failure(saveRes.error!);
          }
          savedById[c.cardId] = saveRes.value!;
        }
      }

      for (final entry in savedById.entries) {
        _cards[entry.key] = entry.value;
      }

      final sortedResult = _cards.values.toList(growable: false)
        ..sort(BoardCard.comparePriority);
      pendingEvent = BoardEvent(
        kind: BoardEventKind.cardsReordered,
        cardId: primaryEventCardId,
        timestampUtc: nowUtc,
        details: <String, dynamic>{
          'orderedCardIds':
              sortedResult.map((c) => c.cardId).toList(growable: false),
        },
      );
      return SyscallResult<List<BoardCard>>.success(
        List<BoardCard>.unmodifiable(sortedResult),
      );
    });

    if (pendingEvent != null) {
      onEmitEvent(pendingEvent!);
    }
    return result;
  }

  /// Atomically validates an entire batch of subtask cards (Zero-Side-Effect Rejection)
  /// before creating them in topological order with compensation rollback on failure ([D-1408]).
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
    if (items.isEmpty) {
      return const SyscallResult<List<BoardCard>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'EMPTY_DECOMPOSITION_COMMIT',
          message:
              'batchCreateCards requires at least one subtask item to create.',
          recoverable: true,
        ),
      );
    }

    // -------------------------------------------------------------------------
    // Phase 1: Complete upfront validation (ZERO side effects before first jj ws).
    // -------------------------------------------------------------------------
    final cleanSourceId = normalizeOptional(sourceCardId);
    BoardCard? sourceCard;
    if (cleanSourceId != null) {
      sourceCard = _cards[cleanSourceId];
      if (sourceCard == null) {
        return SyscallResult<List<BoardCard>>.failure(
          _cardNotFound(cleanSourceId),
        );
      }
    }

    final effectiveDefaultTarget =
        normalizeOptional(defaultTargetWorkspaceDirOverride) ??
            sourceCard?.targetWorkspaceDir ??
            _defaultTargetWorkspaceDir;

    final tempIdToIndex = <String, int>{};
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      if (item.title.trim().isEmpty) {
        return SyscallResult<List<BoardCard>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_CARD_TITLE',
            message: 'Subtask item #$i has an empty title.',
            recoverable: true,
          ),
        );
      }
      if (item.maxReworks < 0 || item.maxReplans < 0) {
        return SyscallResult<List<BoardCard>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_CARD_LIMITS',
            message: 'Subtask item #$i has negative rework/replan limits.',
            recoverable: true,
          ),
        );
      }
      final budgetErr = item.budget.validate();
      if (budgetErr != null) {
        return SyscallResult<List<BoardCard>>.failure(budgetErr);
      }

      final cleanAssignee = normalizeOptional(item.assigneePersonaId);
      final cleanReviewer = normalizeOptional(item.reviewerPersonaId);
      if (cleanAssignee != null &&
          cleanReviewer != null &&
          cleanAssignee.toLowerCase() == cleanReviewer.toLowerCase()) {
        return const SyscallResult<List<BoardCard>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'REVIEWER_SAME_AS_ASSIGNEE',
            message:
                'reviewerPersonaId must differ from assigneePersonaId to satisfy Segregation of Duties.',
            recoverable: true,
          ),
        );
      }

      bool checkPersona(String id) {
        if (personaExistsCheck != null) {
          return personaExistsCheck(id);
        }
        if (agentHomeDir != null && agentHomeDir!.trim().isNotEmpty) {
          return resolveExistingPersonaIdInBotHome(agentHomeDir!, id) != null;
        }
        return true;
      }

      if (cleanAssignee != null && !checkPersona(cleanAssignee)) {
        return SyscallResult<List<BoardCard>>.failure(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'PERSONA_NOT_FOUND',
            message: 'Assignee persona "$cleanAssignee" does not exist.',
            recoverable: true,
          ),
        );
      }
      if (cleanReviewer != null && !checkPersona(cleanReviewer)) {
        return SyscallResult<List<BoardCard>>.failure(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'PERSONA_NOT_FOUND',
            message: 'Reviewer persona "$cleanReviewer" does not exist.',
            recoverable: true,
          ),
        );
      }

      final cleanModel = normalizeOptional(item.assignedModel);
      if (cleanModel != null) {
        final parsed = ModelIdentifier.parse(cleanModel);
        if (!parsed.ok) {
          return SyscallResult<List<BoardCard>>.failure(parsed.error!);
        }
        final policyErr = modelPolicy?.validateModel(parsed.value!);
        if (policyErr != null) {
          return SyscallResult<List<BoardCard>>.failure(policyErr);
        }
      }

      final parsedEffort = ReasoningEffort.parseOptional(
        item.assignedReasoningEffort,
        fieldName: 'assignedReasoningEffort',
      );
      if (!parsedEffort.ok) {
        return SyscallResult<List<BoardCard>>.failure(parsedEffort.error!);
      }

      final cleanTempId = normalizeOptional(item.tempId);
      if (cleanTempId != null) {
        if (tempIdToIndex.containsKey(cleanTempId)) {
          return SyscallResult<List<BoardCard>>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'DUPLICATE_TEMP_ID',
              message: 'Duplicate tempId "$cleanTempId" in batchCreateCards.',
              recoverable: true,
            ),
          );
        }
        tempIdToIndex[cleanTempId] = i;
      }
    }

    // Validate parentTaskId / stackOnTempId / dependsOnCardIds references, repos, and topological acyclicity.
    final inDegree = List<int>.filled(items.length, 0);
    final dependents = List<List<int>>.generate(items.length, (_) => <int>[]);
    final addedEdgePairs = <(int, int)>{};
    final resolvedRepoKeyByIndex = List<String>.filled(items.length, '');
    final mergedRawDepsByIndex = List<List<String>>.filled(
      items.length,
      const <String>[],
    );

    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final rawMergedDeps = <String>[
        ...item.dependsOnCardIds,
        ...item.dependsOnTempIds,
      ];
      final seenRaw = <String>{};
      final cleanedRaw = <String>[];
      for (final rawDep in rawMergedDeps) {
        final trimmed = rawDep.trim();
        if (trimmed.isEmpty) {
          return SyscallResult<List<BoardCard>>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_DEPENDENCY_CARD_ID',
              message: 'Batch item #$i contains an empty dependency ID.',
              recoverable: true,
            ),
          );
        }
        if (seenRaw.add(trimmed)) {
          cleanedRaw.add(trimmed);
        }
      }
      mergedRawDepsByIndex[i] = cleanedRaw;

      for (final depRef in cleanedRaw) {
        final depIdx = tempIdToIndex[depRef];
        if (depIdx != null) {
          if (depIdx == i) {
            return SyscallResult<List<BoardCard>>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'DEPENDENCY_CYCLE_DETECTED',
                message: 'Batch item #$i ("$depRef") cannot depend on itself.',
                recoverable: true,
                details: <String, dynamic>{
                  'cyclePath': <String>[depRef, depRef],
                },
              ),
            );
          }
        } else {
          final idErr = BoardCard.validateCardId(depRef);
          if (idErr != null) {
            return SyscallResult<List<BoardCard>>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_DEPENDENCY_CARD_ID',
                message: 'Invalid dependency cardId "$depRef" in batch item #$i.',
                recoverable: true,
              ),
            );
          }
          if (!_cards.containsKey(depRef)) {
            return SyscallResult<List<BoardCard>>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'DEPENDENCY_CARD_NOT_FOUND',
                message:
                    'Dependency card "$depRef" referenced by batch item #$i does not exist.',
                recoverable: true,
                details: <String, dynamic>{'dependencyCardId': depRef},
              ),
            );
          }
        }
      }

      final cleanStackTemp = normalizeOptional(item.stackOnTempId);
      final cleanParentId = normalizeOptional(item.parentTaskId) ??
          (linkSourceAsParent && cleanStackTemp == null ? cleanSourceId : null);

      BoardCard? existingParent;
      if (cleanStackTemp != null) {
        final parentIdx = tempIdToIndex[cleanStackTemp];
        if (parentIdx == null) {
          return SyscallResult<List<BoardCard>>.failure(
            SyscallError(
              code: SyscallErrorCode.enoent,
              reason: 'CARD_NOT_FOUND',
              message:
                  'stackOnTempId "$cleanStackTemp" does not match any item in batch.',
              recoverable: true,
            ),
          );
        }
        if (parentIdx == i) {
          return const SyscallResult<List<BoardCard>>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'STACK_CYCLE_DETECTED',
              message: 'A batch card cannot stack on itself.',
              recoverable: true,
            ),
          );
        }
        if (addedEdgePairs.add((parentIdx, i))) {
          dependents[parentIdx].add(i);
          inDegree[i] += 1;
        }
      } else if (cleanParentId != null) {
        existingParent = _cards[cleanParentId];
        if (existingParent == null) {
          return SyscallResult<List<BoardCard>>.failure(
            _cardNotFound(cleanParentId),
          );
        }
      }

      final rawTarget = normalizeOptional(item.targetWorkspaceDir) ??
          existingParent?.targetWorkspaceDir ??
          effectiveDefaultTarget;
      final normTarget = p.normalize(p.absolute(rawTarget));
      final repoRes = JjRepositoryIdentity.tryResolve(normTarget);
      if (!repoRes.ok) {
        return SyscallResult<List<BoardCard>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'NOT_A_JJ_REPO',
            message:
                'Target workspace "$normTarget" is not a valid Jujutsu repository: ${repoRes.error!.message}',
            recoverable: true,
          ),
        );
      }
      resolvedRepoKeyByIndex[i] = repoRes.value!.canonicalStoreKey;

      if (existingParent != null) {
        final parentRepoRes =
            JjRepositoryIdentity.tryResolve(existingParent.targetWorkspaceDir);
        if (!parentRepoRes.ok ||
            parentRepoRes.value!.canonicalStoreKey !=
                resolvedRepoKeyByIndex[i]) {
          return SyscallResult<List<BoardCard>>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'CROSS_REPO_STACK_NOT_ALLOWED',
              message:
                  'Batch item #$i must target the same Jujutsu repository as parent "${existingParent.cardId}".',
              recoverable: true,
            ),
          );
        }
      }
    }

    // Verify cross-repo compatibility for stackOnTempId edges.
    for (var i = 0; i < items.length; i++) {
      final cleanStackTemp = normalizeOptional(items[i].stackOnTempId);
      if (cleanStackTemp != null) {
        final parentIdx = tempIdToIndex[cleanStackTemp]!;
        if (resolvedRepoKeyByIndex[i] != resolvedRepoKeyByIndex[parentIdx]) {
          return SyscallResult<List<BoardCard>>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'CROSS_REPO_STACK_NOT_ALLOWED',
              message:
                  'Batch item #$i must target the same Jujutsu repository as stackOnTempId "$cleanStackTemp".',
              recoverable: true,
            ),
          );
        }
      }
    }

    // Check stackOnTempId acyclicity first so stack cycles preserve STACK_CYCLE_DETECTED.
    {
      final stackInDeg = List<int>.from(inDegree);
      final stackQueue = Queue<int>();
      for (var i = 0; i < items.length; i++) {
        if (stackInDeg[i] == 0) {
          stackQueue.add(i);
        }
      }
      var visitedCount = 0;
      while (stackQueue.isNotEmpty) {
        final idx = stackQueue.removeFirst();
        visitedCount += 1;
        for (final dep in dependents[idx]) {
          stackInDeg[dep] -= 1;
          if (stackInDeg[dep] == 0) {
            stackQueue.add(dep);
          }
        }
      }
      if (visitedCount != items.length) {
        return const SyscallResult<List<BoardCard>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'STACK_CYCLE_DETECTED',
            message:
                'Batch card stackOnTempId references contain a dependency cycle.',
            recoverable: true,
          ),
        );
      }
    }

    // Add dependsOnCardIds / dependsOnTempIds edges into topological order & check 3-color DFS cycle.
    String batchNodeId(int idx) =>
        normalizeOptional(items[idx].tempId) ?? '__batch_item_$idx';

    final virtualAdjacency = <String, List<String>>{
      for (final c in _cards.values)
        c.cardId: <String>[
          ...c.dependsOnCardIds,
          if (c.parentTaskId != null) c.parentTaskId!,
        ],
    };
    for (var i = 0; i < items.length; i++) {
      final nodeKey = batchNodeId(i);
      final edges = <String>[];
      for (final depRef in mergedRawDepsByIndex[i]) {
        final depIdx = tempIdToIndex[depRef];
        if (depIdx != null) {
          edges.add(batchNodeId(depIdx));
          if (addedEdgePairs.add((depIdx, i))) {
            dependents[depIdx].add(i);
            inDegree[i] += 1;
          }
        } else {
          edges.add(depRef);
        }
      }
      final cleanStackTemp = normalizeOptional(items[i].stackOnTempId);
      final cleanParentId = normalizeOptional(items[i].parentTaskId) ??
          (linkSourceAsParent && cleanStackTemp == null ? cleanSourceId : null);
      if (cleanStackTemp != null) {
        edges.add(batchNodeId(tempIdToIndex[cleanStackTemp]!));
      } else if (cleanParentId != null) {
        edges.add(cleanParentId);
      }
      virtualAdjacency[nodeKey] = edges;
    }

    final depCycleErr = _detectDependencyCycle(
      adjacency: virtualAdjacency,
      rootIds: virtualAdjacency.keys,
    );
    if (depCycleErr != null) {
      return SyscallResult<List<BoardCard>>.failure(depCycleErr);
    }

    // Phase 1 transition-gate check for items explicitly requesting `ready` / `in_progress`.
    for (var i = 0; i < items.length; i++) {
      final explicitState = items[i].initialState;
      if (explicitState == BoardCardState.ready ||
          explicitState == BoardCardState.inProgress) {
        final unmet = <String>[];
        for (final depRef in mergedRawDepsByIndex[i]) {
          if (tempIdToIndex.containsKey(depRef)) {
            unmet.add(depRef);
          } else {
            final dep = _cards[depRef];
            if (dep == null || !isDependencySatisfiedLocked(dep)) {
              unmet.add(depRef);
            }
          }
        }
        if (unmet.isNotEmpty) {
          return SyscallResult<List<BoardCard>>.failure(
            SyscallError(
              code: SyscallErrorCode.econflict,
              reason: 'UNMET_CARD_DEPENDENCIES',
              message:
                  'Batch item #$i cannot start in "${explicitState!.wireValue}" while dependencies remain incomplete/unintegrated: ${unmet.join(', ')}.',
              recoverable: true,
              details: <String, dynamic>{
                'batchIndex': i,
                'unmetDependencyCardIds': unmet,
              },
            ),
          );
        }
      }
    }

    final topoQueue = Queue<int>();
    for (var i = 0; i < items.length; i++) {
      if (inDegree[i] == 0) {
        topoQueue.add(i);
      }
    }
    final topoOrder = <int>[];
    while (topoQueue.isNotEmpty) {
      final idx = topoQueue.removeFirst();
      topoOrder.add(idx);
      for (final dep in dependents[idx]) {
        inDegree[dep] -= 1;
        if (inDegree[dep] == 0) {
          topoQueue.add(dep);
        }
      }
    }
    if (topoOrder.length != items.length) {
      return const SyscallResult<List<BoardCard>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'DEPENDENCY_CYCLE_DETECTED',
          message:
              'Batch card dependency references contain a cycle.',
          recoverable: true,
        ),
      );
    }

    // -------------------------------------------------------------------------
    // Phase 2: Sequential topological creation with full compensation rollback.
    // -------------------------------------------------------------------------
    final createdCards = <BoardCard>[];
    final tempIdToCardId = <String, String>{};
    final createdByOriginalIndex = <int, BoardCard>{};
    var startedFirst = false;

    for (var step = 0; step < topoOrder.length; step++) {
      final idx = topoOrder[step];
      final item = items[idx];
      final cleanStackTemp = normalizeOptional(item.stackOnTempId);
      final resolvedParentId = cleanStackTemp != null
          ? tempIdToCardId[cleanStackTemp]
          : (normalizeOptional(item.parentTaskId) ??
              (linkSourceAsParent ? cleanSourceId : null));

      final resolvedDeps = <String>[];
      final seenResolvedDeps = <String>{};
      for (final depRef in mergedRawDepsByIndex[idx]) {
        final actualId = tempIdToCardId[depRef] ?? depRef;
        if (seenResolvedDeps.add(actualId)) {
          resolvedDeps.add(actualId);
        }
      }
      final allDepsSatisfied = resolvedDeps.every((depId) {
        final dep = _cards[depId];
        return dep != null && isDependencySatisfiedLocked(dep);
      });

      final BoardCardState effectiveState;
      final bool shouldAutoStart;
      if (item.initialState != null) {
        effectiveState = item.initialState!;
        shouldAutoStart = autoStartFirst &&
            !startedFirst &&
            effectiveState == BoardCardState.ready &&
            allDepsSatisfied;
        if (shouldAutoStart) {
          startedFirst = true;
        }
      } else if (autoStartFirst && !startedFirst && allDepsSatisfied) {
        effectiveState = BoardCardState.ready;
        shouldAutoStart = true;
        startedFirst = true;
      } else {
        effectiveState = BoardCardState.backlog;
        shouldAutoStart = false;
      }

      final createRes = await createCard(
        title: item.title,
        description: item.description,
        acceptanceCriteria: item.acceptanceCriteria,
        parentTaskId: resolvedParentId,
        targetWorkspaceDir:
            normalizeOptional(item.targetWorkspaceDir) ?? effectiveDefaultTarget,
        assigneePersonaId: item.assigneePersonaId,
        reviewerPersonaId: item.reviewerPersonaId,
        assignedModel: item.assignedModel,
        assignedReasoningEffort: item.assignedReasoningEffort,
        initialState: effectiveState,
        autoStart: shouldAutoStart,
        maxReworks: item.maxReworks,
        maxReplans: item.maxReplans,
        budget: item.budget,
        sortOrder: item.sortOrder,
        originChatContextId: originChatContextId,
        originPersonaId: originPersonaId,
        decomposedFromCardId: cleanSourceId,
        dependsOnCardIds: resolvedDeps,
        actorType: actorType,
        actorId: actorId,
        dartExecutable: dartExecutable,
        pubGetEnvironment: pubGetEnvironment,
      );

      if (!createRes.ok) {
        // Compensate in reverse creation order (children before parents).
        for (var j = createdCards.length - 1; j >= 0; j--) {
          await deleteCard(createdCards[j].cardId, abandonChange: true);
        }
        return SyscallResult<List<BoardCard>>.failure(createRes.error!);
      }

      final created = createRes.value!;
      createdCards.add(created);
      createdByOriginalIndex[idx] = created;
      final cleanTempId = normalizeOptional(item.tempId);
      if (cleanTempId != null) {
        tempIdToCardId[cleanTempId] = created.cardId;
      }
    }

    // Phase 3: Append decomposition log entry onto sourceCard if provided.
    if (cleanSourceId != null) {
      BoardEvent? sourceEvent;
      await _cardMutex.synchronized(() async {
        final latestSource = _cards[cleanSourceId];
        if (latestSource == null) {
          return;
        }
        final nowUtc = clock().toUtc().toIso8601String();
        final childIds = createdCards.map((c) => c.cardId).join(', ');
        final updatedSource = latestSource.withAppendedDiscussion(
          BoardDiscussionEntry(
            timestampUtc: nowUtc,
            actorType: actorType.wireValue,
            actorId: normalizeOptional(actorId) ?? actorType.wireValue,
            eventKind: 'decomposed',
            fromState: latestSource.state.wireValue,
            toState: latestSource.state.wireValue,
            message: 'Decomposed into subtasks: $childIds',
          ),
          updatedAtUtc: nowUtc,
        );
        final saveRes = await store.save(updatedSource);
        if (saveRes.ok && saveRes.value != null) {
          _cards[cleanSourceId] = saveRes.value!;
          sourceEvent = BoardEvent(
            kind: BoardEventKind.cardUpdated,
            cardId: cleanSourceId,
            card: saveRes.value!,
            toState: saveRes.value!.state,
            personaId: saveRes.value!.assigneePersonaId,
            contextId: 'card:$cleanSourceId',
            runPhase: 'task',
            timestampUtc: nowUtc,
          );
        }
      });
      if (sourceEvent != null) {
        onEmitEvent(sourceEvent!);
      }
    }

    final orderedOutput = <BoardCard>[
      for (var i = 0; i < items.length; i++) createdByOriginalIndex[i]!,
    ];
    return SyscallResult<List<BoardCard>>.success(
      List<BoardCard>.unmodifiable(orderedOutput),
    );
  }

  int _computeInitialSortOrderLocked({String? position}) {
    if (_cards.isEmpty) {
      return 10;
    }
    final normPos = position?.trim().toLowerCase();
    if (normPos == 'top') {
      var minOrder = _cards.values.first.sortOrder;
      for (final c in _cards.values) {
        if (c.sortOrder < minOrder) {
          minOrder = c.sortOrder;
        }
      }
      return minOrder - 10;
    }
    var maxOrder = _cards.values.first.sortOrder;
    for (final c in _cards.values) {
      if (c.sortOrder > maxOrder) {
        maxOrder = c.sortOrder;
      }
    }
    return maxOrder + 10;
  }

  Future<bool> _isCardWorkspaceEmptyForRetarget(
    JjDriver driver,
    BoardCard card,
  ) async {
    final snapRes = await driver.syncWorkingCopySnapshot(
      repositoryPath: card.workspaceRoot,
    );
    if (!snapRes.ok) {
      return false;
    }
    final diffRes = await driver.diffSummarySnapshot(
      workspaceRoot: card.workspaceRoot,
      rev: card.workingChangeId.isNotEmpty ? card.workingChangeId : '@',
      ignoreWorkingCopy: true,
    );
    if (!diffRes.ok) {
      return false;
    }
    return (diffRes.value ?? '').trim().isEmpty;
  }

  Future<String?> _resolveMainlineBaseChangeId(JjDriver driver) async {
    return driver.runSerialized(() async {
      final wcRes = await driver.cliRunner.logJson(
        revset: '@',
        ignoreWorkingCopy: true,
      );
      if (!wcRes.ok || wcRes.value == null || wcRes.value!.isEmpty) {
        return null;
      }
      final wc = wcRes.value!.first;
      final wcChangeId = (wc['change_id'] as String?)?.trim() ?? '';
      if (wc['empty'] == true) {
        final parentRes = await driver.cliRunner.logLines(
          revset: '@- & ~root()',
          template: r'change_id.short(12) ++ "\n"',
        );
        if (parentRes.ok &&
            parentRes.value != null &&
            parentRes.value!.isNotEmpty) {
          return parentRes.value!.first;
        }
      }
      return wcChangeId.isEmpty ? null : wcChangeId;
    });
  }

  /// Restores persisted cards from disk and non-destructively reconciles them
  /// with `jj workspace list` and host directories ([D-905] §4.3, [D-1323] §5).
  Future<List<BoardCard>> restoreAndReconcile({
    void Function(String filePath, String error)? onCorruptedFile,
  }) {
    return _cardMutex.synchronized(() async {
      final nowUtc = clock().toUtc().toIso8601String();
      final loaded = await store.loadAll(onCorruptedFile: onCorruptedFile);

      final workingById = <String, BoardCard>{};
      final dirtyIds = <String>{};
      final quarantinedCorruptIds = <String>{};

      // Step 1: Demote `in_progress` cards to `paused` and preserve all other states.
      for (final card in loaded) {
        var copy = card;
        final isCorrupted =
            copy.diagnosticReason?.startsWith('CORRUPTED_CARD_FILE') == true;
        if (isCorrupted) {
          quarantinedCorruptIds.add(copy.cardId);
        }
        if (copy.state == BoardCardState.inProgress) {
          copy = copy
              .copyWith(
                state: BoardCardState.paused,
                updatedAtUtc: nowUtc,
              )
              .withAppendedDiscussion(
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

      // Step 2: Register in parent -> child BFS topological order; isolate broken parent links/cycles.
      _clearIndex();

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

      // Register valid DAG cards into the single `_cards` + `_childrenByParent` index.
      for (final card in orderedForRegistration) {
        _putCard(
          card,
          indexParentEdge: !quarantinedCorruptIds.contains(card.cardId),
        );
      }

      // Any card not reached by BFS has either a missing parent or a cycle.
      for (final card in workingById.values) {
        if (registeredIds.contains(card.cardId)) {
          continue;
        }
        var updated = card;
        if (!quarantinedCorruptIds.contains(card.cardId) &&
            card.state != BoardCardState.failed) {
          updated = card.copyWith(
            state: BoardCardState.blocked,
            diagnosticReason: 'BROKEN_PARENT_LINK',
            updatedAtUtc: nowUtc,
          );
          dirtyIds.add(card.cardId);
        }
        _putCard(updated, indexParentEdge: false);
      }

      // Step 3: Group active cards (`state != done && state != failed`) by targetWorkspaceDir
      // and reconcile against `jj workspace list` and host directories.
      final groupedByRepo = <String, List<BoardCard>>{};
      final displayTargetByKey = <String, String>{};
      for (final card in _cards.values) {
        if (card.workspaceArchived ||
            card.state == BoardCardState.done ||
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
            _cards[card.cardId] = card.copyWith(
              state: BoardCardState.blocked,
              diagnosticReason: 'WORKSPACE_MISSING_ON_RESTORE',
              updatedAtUtc: nowUtc,
            );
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
            if (Directory(p.join(card.workspaceRoot, '.jj')).existsSync()) {
              await jjDriver.updateStaleWorkspace(
                repositoryPath: card.workspaceRoot,
              );
            }
            var updated = card;
            var changed = false;
            final wsChangeId = (wsInfo['change_id'] as String?)?.trim() ?? '';
            final wsCommitId = (wsInfo['commit_id'] as String?)?.trim() ?? '';
            if (wsChangeId.isNotEmpty && wsChangeId != updated.workingChangeId) {
              updated = updated.copyWith(workingChangeId: wsChangeId);
              changed = true;
            }
            if (wsCommitId.isNotEmpty && wsCommitId != updated.commitId) {
              updated = updated.copyWith(commitId: wsCommitId);
              changed = true;
            }

            if (updated.workingChangeId.isNotEmpty) {
              final conflictRes = await jjDriver.inspectConflictsNonDestructive(
                rev: updated.workingChangeId,
                repositoryPath: updated.workspaceRoot,
                namespaceOverride:
                    VfsNamespace(workspaceHostRoot: updated.workspaceRoot),
              );
              if (conflictRes.ok && conflictRes.value != null) {
                final info = conflictRes.value!;
                final inspectedCommit =
                    (info['commitId'] as String?)?.trim() ?? '';
                final hasConflicts = info['hasConflicts'] == true;
                final files =
                    (info['files'] as List<dynamic>).cast<String>();
                if (inspectedCommit.isNotEmpty &&
                    inspectedCommit != updated.commitId) {
                  updated = updated.copyWith(commitId: inspectedCommit);
                  changed = true;
                }
                if (updated.hasConflicts != hasConflicts ||
                    !_stringListsEqual(updated.conflictedFiles, files)) {
                  updated = updated.copyWith(
                    hasConflicts: hasConflicts,
                    conflictedFiles: List<String>.from(files),
                  );
                  changed = true;
                }
                if (hasConflicts && updated.state != BoardCardState.conflict) {
                  updated = updated.copyWith(state: BoardCardState.conflict);
                  changed = true;
                }
              }
            }

            if (changed) {
              _cards[card.cardId] = updated.copyWith(updatedAtUtc: nowUtc);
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
                var updated = card.copyWith(
                  workingChangeId: ws.workingChangeId,
                  commitId: ws.commitId,
                  lastSyncedOpId: ws.currentOpId.isNotEmpty
                      ? ws.currentOpId
                      : card.lastSyncedOpId,
                  diagnosticReason:
                      card.diagnosticReason == 'WORKSPACE_MISSING_ON_RESTORE'
                          ? null
                          : card.diagnosticReason,
                );
                final conflictRes =
                    await jjDriver.inspectConflictsNonDestructive(
                  rev: updated.workingChangeId,
                  repositoryPath: updated.workspaceRoot,
                  namespaceOverride:
                      VfsNamespace(workspaceHostRoot: updated.workspaceRoot),
                );
                if (conflictRes.ok && conflictRes.value != null) {
                  final info = conflictRes.value!;
                  final hasConflicts = info['hasConflicts'] == true;
                  final files = List<String>.from(
                    (info['files'] as List<dynamic>).cast<String>(),
                  );
                  updated = updated.copyWith(
                    hasConflicts: hasConflicts,
                    conflictedFiles: files,
                    state: (hasConflicts &&
                            updated.state != BoardCardState.conflict)
                        ? BoardCardState.conflict
                        : updated.state,
                  );
                }
                _cards[card.cardId] = updated.copyWith(updatedAtUtc: nowUtc);
                dirtyIds.add(card.cardId);
                reattached = true;
              }
            }

            if (!reattached) {
              // Case C: Change or workspace cannot be recovered -> isolate as blocked.
              _cards[card.cardId] = card.copyWith(
                state: BoardCardState.blocked,
                diagnosticReason: 'WORKSPACE_MISSING_ON_RESTORE',
                updatedAtUtc: nowUtc,
              );
              dirtyIds.add(card.cardId);
            }
          }
        }
      }

      // Step 3.5: Reconcile interrupted `integrating` or legacy `not_integrated` `done` cards
      // without automatically re-running mainline merge ([D-1812], [D-1816]).
      final recoveredIntegratedCardIds = <String>[];
      final doneSnapshot = _cards.values.toList(growable: false);
      for (final card in doneSnapshot) {
        if (card.workspaceArchived || card.state != BoardCardState.done) {
          continue;
        }
        if (card.integrationStatus != BoardIntegrationStatus.integrating &&
            card.integrationStatus != BoardIntegrationStatus.notIntegrated) {
          continue;
        }
        final jjDriver = jjDriverForCard(card);
        if (jjDriver == null) {
          continue;
        }

        final isIntegrating =
            card.integrationStatus == BoardIntegrationStatus.integrating;
        String? mainlineHitCommit;
        if (card.workingChangeId.trim().isNotEmpty &&
            JjCliRunner.validJjChangeIdPattern
                .hasMatch(card.workingChangeId.trim())) {
          final wc = card.workingChangeId.trim();
          final reachRes = await jjDriver.runSerialized(() async {
            final cli = jjDriver.cliRunner;
            final anc = await cli.logJson(
              revset: '(::@- ~ root()) & (change_id($wc) ~ root())',
              limit: 1,
              ignoreWorkingCopy: true,
            );
            if (anc.ok && anc.value!.isNotEmpty) {
              return (anc.value!.first['commit_id'] as String?)?.trim();
            }
            final head = await cli.logJson(
              revset: '@',
              limit: 1,
              ignoreWorkingCopy: true,
            );
            final parents = (head.ok && head.value!.isNotEmpty)
                ? (head.value!.first['parents'] as List? ?? const <Object?>[])
                : const <Object?>[];
            if (parents.length >= 2) {
              final mergeAnc = await cli.logJson(
                revset: '(::@ ~ root()) & (change_id($wc) ~ root())',
                limit: 1,
                ignoreWorkingCopy: true,
              );
              if (mergeAnc.ok && mergeAnc.value!.isNotEmpty) {
                return (mergeAnc.value!.first['commit_id'] as String?)?.trim();
              }
            }
            return null;
          });
          mainlineHitCommit = reachRes;
        }

        if (isIntegrating) {
          final header = card.parseAoDevHeader();
          var acceptanceFinalized = true;
          if (header != null && header.isAcceptance) {
            final statusFile = File(
              p.joinAll(<String>[
                jjDriver.workspaceHostRoot,
                ...header.planDir.split('/'),
                '90_status.md',
              ]),
            );
            final statusDoneOnDisk = statusFile.existsSync() &&
                RegExp(r'^(?:-\s*)?state:\s*done\b', multiLine: true)
                    .hasMatch(await statusFile.readAsString());
            acceptanceFinalized = statusDoneOnDisk &&
                (card.finalizerCommitId != null &&
                    card.finalizerCommitId!.trim().isNotEmpty);
          }

          if (mainlineHitCommit != null &&
              mainlineHitCommit.isNotEmpty &&
              acceptanceFinalized) {
            final converged = card
                .copyWith(
                  integrationStatus: BoardIntegrationStatus.integrated,
                  integratedCommitId: mainlineHitCommit,
                  integratedAtUtc: card.integratedAtUtc ?? nowUtc,
                  integratedBy: card.integratedBy ?? 'system:restore_reconcile',
                  updatedAtUtc: nowUtc,
                )
                .withAppendedDiscussion(
                  BoardDiscussionEntry(
                    timestampUtc: nowUtc,
                    actorType: BoardActorType.system.wireValue,
                    actorId: 'kernel',
                    eventKind: BoardDiscussionEntry.eventKindIntegrated,
                    fromState: card.state.wireValue,
                    toState: card.state.wireValue,
                    message:
                        'Converged interrupted integration on restart (commit=$mainlineHitCommit).',
                  ),
                  updatedAtUtc: nowUtc,
                );
            _cards[card.cardId] = converged;
            dirtyIds.add(card.cardId);
            recoveredIntegratedCardIds.add(card.cardId);
          } else {
            final prompt = PendingInputPrompt(
              question:
                  '本流統合処理がデーモン再起動により中断されました。状態を確認のうえ再統合 (retry_integrate) を実行してください。',
              options: const <String>['再統合を実行する'],
              contextSummary:
                  'Card "${card.cardId}" was in integration_status=integrating on restart.',
              escalationReason:
                  PendingInputPrompt.reasonIntegrationInterruptedOnRestart,
              requestedAtUtc: nowUtc,
            );
            final evalRes = BoardStateMachine.evaluateTransition(
              card: card,
              toState: BoardCardState.needsInput,
              actorType: BoardActorType.system,
              actorPersonaId: 'kernel',
              comment:
                  'Mainline integration was interrupted by daemon restart.',
              pendingInput: prompt,
              nowUtc: clock(),
            );
            if (evalRes.ok) {
              final escalated = evalRes.value!.card.copyWith(
                integrationStatus: BoardIntegrationStatus.failed,
                diagnosticReason:
                    PendingInputPrompt.reasonIntegrationInterruptedOnRestart,
                updatedAtUtc: nowUtc,
              );
              _cards[card.cardId] = escalated;
              dirtyIds.add(card.cardId);
            }
          }
        } else if (mainlineHitCommit != null && mainlineHitCommit.isNotEmpty) {
          // Legacy `done` card whose working change is already in mainline history.
          final converged = card.copyWith(
            integrationStatus: BoardIntegrationStatus.integrated,
            integratedCommitId: mainlineHitCommit,
            integratedAtUtc: card.integratedAtUtc ?? nowUtc,
            integratedBy: card.integratedBy ?? 'system:restore_reconcile',
            updatedAtUtc: nowUtc,
          );
          _cards[card.cardId] = converged;
          dirtyIds.add(card.cardId);
        }
      }

      // Step 4: Persist dirty non-corrupted cards.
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

      if (autoArchiveOnIntegrated && recoveredIntegratedCardIds.isNotEmpty) {
        final archiveEvents = <BoardEvent>[];
        for (final recId in recoveredIntegratedCardIds) {
          await _tryAutoArchiveCardAndAncestorsLocked(
            recId,
            pendingEvents: archiveEvents,
          );
        }
      }

      _restored = true;
      return List<BoardCard>.unmodifiable(_cards.values);
    });
  }

  /// Refreshes commit/conflict metadata non-destructively across all active tasks
  /// and returns their [StackedTaskNode] projections (`stack_list` / `sys_task_stack(action: "list")`).
  Future<SyscallResult<List<StackedTaskNode>>> listTasksRefreshed() async {
    final pendingEvents = <BoardEvent>[];
    final result = await _cardMutex.synchronized(() async {
      final nowUtc = clock().toUtc().toIso8601String();
      final ids = _cards.keys.toList(growable: false);
      for (final id in ids) {
        final card = _cards[id];
        if (card == null ||
            card.workspaceArchived ||
            card.workingChangeId.isEmpty ||
            card.diagnosticReason == 'BROKEN_PARENT_LINK' ||
            card.diagnosticReason?.startsWith('CORRUPTED_CARD_FILE') == true) {
          continue;
        }
        final driver = _jjDriverForCardOrPrimary(card);
        final metaRes = await driver.inspectTaskNodeMetadata(
          taskNode: toTaskNode(card),
        );
        if (!metaRes.ok) {
          return SyscallResult<List<StackedTaskNode>>.failure(metaRes.error!);
        }
        final meta = metaRes.value!;
        final updated = _applyCascadeMetaToCard(
          card: card,
          meta: meta,
          nowUtc: nowUtc,
        );
        if (updated != null) {
          final saveRes = await store.save(updated);
          if (!saveRes.ok) {
            return SyscallResult<List<StackedTaskNode>>.failure(saveRes.error!);
          }
          _cards[id] = saveRes.value!;
          pendingEvents.add(
            BoardEvent(
              kind: BoardEventKind.cardUpdated,
              cardId: id,
              card: saveRes.value!,
              toState: saveRes.value!.state,
              personaId: saveRes.value!.assigneePersonaId,
              contextId: 'card:$id',
              runPhase: 'task',
              timestampUtc: nowUtc,
            ),
          );
        }
      }
      return SyscallResult<List<StackedTaskNode>>.success(allTaskNodes);
    });
    _emitAll(pendingEvents);
    return result;
  }

  /// Focuses a task, optionally updating `state`, `assignedModel`, or `assignedReasoningEffort`,
  /// refreshes commit/conflict metadata, persists to [store], and returns its diff (`action: "focus"`).
  Future<SyscallResult<({StackedTaskNode task, String diff})>> focusTask({
    required String taskId,
    String? state,
    String? model,
    String? reasoningEffort,
    bool hasReasoningEffort = false,
  }) async {
    BoardEvent? pendingEvent;
    BoardCard? prevCardForHook;
    BoardCard? nextCardForHook;
    final result = await _cardMutex.synchronized(() async {
      final existing = _cards[taskId];
      if (existing == null) {
        return SyscallResult<({StackedTaskNode task, String diff})>.failure(
          _taskNotFound(taskId),
        );
      }

      // Strict zero-side-effect parameter validation before any mutation or VCS call.
      StackedTaskState? parsedState;
      if (state != null && state.trim().isNotEmpty) {
        parsedState = StackedTaskState.tryParse(state);
        if (parsedState == null) {
          return SyscallResult<({StackedTaskNode task, String diff})>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_TASK_STATE',
              message: 'Unknown StackedTaskState "$state".',
              recoverable: true,
            ),
          );
        }
      }

      String? normalizedModel;
      if (model != null && model.trim().isNotEmpty) {
        final parsedModel = ModelIdentifier.parse(model.trim());
        if (!parsedModel.ok) {
          return SyscallResult<({StackedTaskNode task, String diff})>.failure(
            parsedModel.error!,
          );
        }
        normalizedModel = parsedModel.value!.canonicalId;
      }

      final shouldUpdateEffort = hasReasoningEffort || reasoningEffort != null;
      ReasoningEffort? nextEffort;
      if (shouldUpdateEffort) {
        final parsedEffort = ReasoningEffort.parseOptional(
          reasoningEffort,
          fieldName: 'reasoningEffort',
        );
        if (!parsedEffort.ok) {
          return SyscallResult<({StackedTaskNode task, String diff})>.failure(
            parsedEffort.error!,
          );
        }
        nextEffort = parsedEffort.value!.effort;
      }

      final driver = _jjDriverForCardOrPrimary(existing);
      final nowUtc = clock().toUtc().toIso8601String();
      var candidate = existing;
      var mutated = false;

      if (parsedState != null) {
        final nextBoardState = _resolveBoardStateFromLegacy(
          existing.state,
          parsedState,
        );
        candidate = candidate.copyWith(state: nextBoardState);
        mutated = true;
      }
      if (normalizedModel != null) {
        candidate = candidate.copyWith(assignedModel: normalizedModel);
        mutated = true;
      }
      if (shouldUpdateEffort) {
        candidate = candidate.copyWith(assignedReasoningEffort: nextEffort);
        mutated = true;
      }

      if (!candidate.workspaceArchived &&
          candidate.workspaceRoot.trim().isNotEmpty &&
          Directory(candidate.workspaceRoot).existsSync()) {
        final metaRes = await driver.inspectTaskNodeMetadata(
          taskNode: toTaskNode(candidate),
        );
        if (!metaRes.ok) {
          return SyscallResult<({StackedTaskNode task, String diff})>.failure(
            metaRes.error!,
          );
        }
        final withMeta = _applyCascadeMetaToCard(
          card: candidate,
          meta: metaRes.value!,
          nowUtc: nowUtc,
        );
        if (withMeta != null) {
          candidate = withMeta;
          mutated = true;
        } else if (mutated) {
          candidate = candidate.copyWith(updatedAtUtc: nowUtc);
        }
      } else if (mutated) {
        candidate = candidate.copyWith(updatedAtUtc: nowUtc);
      }

      if (mutated) {
        final saveRes = await store.save(candidate);
        if (!saveRes.ok) {
          return SyscallResult<({StackedTaskNode task, String diff})>.failure(
            saveRes.error!,
          );
        }
        _cards[taskId] = saveRes.value!;
        prevCardForHook = existing;
        nextCardForHook = saveRes.value!;
        pendingEvent = BoardEvent(
          kind: BoardEventKind.cardUpdated,
          cardId: taskId,
          card: saveRes.value!,
          toState: saveRes.value!.state,
          personaId: saveRes.value!.assigneePersonaId,
          contextId: 'card:$taskId',
          runPhase: 'task',
          timestampUtc: nowUtc,
        );
      }

      final latestNode = toTaskNode(_cards[taskId]!);
      final diffRes = await driver.diffForTask(taskNode: latestNode);
      if (!diffRes.ok) {
        return SyscallResult<({StackedTaskNode task, String diff})>.failure(
          diffRes.error!,
        );
      }

      return SyscallResult<({StackedTaskNode task, String diff})>.success(
        (task: latestNode, diff: diffRes.value!),
      );
    });

    if (pendingEvent != null) {
      onEmitEvent(pendingEvent!);
    }
    _notifyStateChangeIfChanged(prevCardForHook, nextCardForHook);
    return result;
  }

  /// Atomically validates and updates card/task metadata on the single ledger,
  /// persisting to [store] BEFORE replacing `_cards[taskId]` and emitting events
  /// strictly AFTER releasing `_cardMutex` ([D-1323]).
  Future<SyscallResult<BoardCard>> updateTaskMetadata({
    required String taskId,
    String? title,
    String? description,
    String? assignedModel,
    bool hasReasoningEffort = false,
    ReasoningEffort? assignedReasoningEffort,
    StackedTaskState? stackedState,
    BoardCardState? explicitBoardState,
    String? workingChangeId,
    Pid? activePid,
    bool clearActivePid = false,
    String? actorPersonaId,
    bool isMutatingEdit = false,
  }) async {
    BoardEvent? pendingEvent;
    BoardCard? prevCardForHook;
    BoardCard? nextCardForHook;
    final result = await _cardMutex.synchronized(() async {
      final existing = _cards[taskId];
      if (existing == null) {
        return SyscallResult<BoardCard>.failure(_taskNotFound(taskId));
      }

      String? nextTitle;
      if (title != null) {
        final trimmed = title.trim();
        if (trimmed.isNotEmpty) {
          nextTitle = trimmed;
        }
      }

      String? normalizedModel;
      if (assignedModel != null) {
        final parsed = ModelIdentifier.parse(assignedModel.trim());
        if (!parsed.ok) {
          return SyscallResult<BoardCard>.failure(parsed.error!);
        }
        normalizedModel = parsed.value!.canonicalId;
      }

      final BoardCardState nextState;
      if (explicitBoardState != null) {
        nextState = explicitBoardState;
      } else if (stackedState != null) {
        nextState = _resolveBoardStateFromLegacy(existing.state, stackedState);
      } else {
        nextState = existing.state;
      }

      final nowUtc = clock().toUtc().toIso8601String();
      var updated = existing.copyWith(
        title: nextTitle ?? existing.title,
        description: description ?? existing.description,
        workingChangeId:
            (workingChangeId != null && workingChangeId.trim().isNotEmpty)
                ? workingChangeId.trim()
                : existing.workingChangeId,
        assignedModel: normalizedModel ?? existing.assignedModel,
        assignedReasoningEffort: hasReasoningEffort
            ? assignedReasoningEffort
            : existing.assignedReasoningEffort,
        state: nextState,
        updatedAtUtc: nowUtc,
      );

      final cleanActor = normalizeOptional(actorPersonaId);
      if (isMutatingEdit &&
          cleanActor != null &&
          cleanActor.toLowerCase() != 'human') {
        updated = updated.withRecordedImplementer(
          cleanActor,
          updatedAtUtc: nowUtc,
        ).card;
      }

      final saveRes = await store.save(updated);
      if (!saveRes.ok) {
        return SyscallResult<BoardCard>.failure(saveRes.error!);
      }
      final saved = saveRes.value!;
      _cards[taskId] = saved;
      prevCardForHook = existing;
      nextCardForHook = saved;
      if (clearActivePid) {
        _activePidByTaskId.remove(taskId);
      } else if (activePid != null) {
        _activePidByTaskId[taskId] = activePid;
      }
      pendingEvent = BoardEvent(
        kind: BoardEventKind.cardUpdated,
        cardId: taskId,
        card: saved,
        toState: saved.state,
        personaId: saved.assigneePersonaId,
        contextId: 'card:$taskId',
        runPhase: 'task',
        timestampUtc: nowUtc,
      );
      return SyscallResult<BoardCard>.success(saved);
    });

    if (pendingEvent != null) {
      onEmitEvent(pendingEvent!);
    }
    _notifyStateChangeIfChanged(prevCardForHook, nextCardForHook);
    return result;
  }

  /// Marks [taskId] as running under [activePid] at the start of a `boundTask` turn ([D-1323]).
  Future<SyscallResult<StackedTaskNode>> beginBoundTaskTurn({
    required String taskId,
    required Pid activePid,
  }) async {
    final res = await updateTaskMetadata(
      taskId: taskId,
      explicitBoardState: BoardCardState.inProgress,
      activePid: activePid,
    );
    if (!res.ok) {
      return SyscallResult<StackedTaskNode>.failure(res.error!);
    }
    return SyscallResult<StackedTaskNode>.success(toTaskNode(res.value!));
  }

  /// Finalizes a `boundTask` turn by clearing transient `activePid` and persisting the
  /// resulting state on the single ledger ([D-1323]).
  Future<SyscallResult<StackedTaskNode>> finishBoundTaskTurn({
    required String taskId,
    BoardCardState? nextBoardState,
    String? actorPersonaId,
  }) async {
    final res = await updateTaskMetadata(
      taskId: taskId,
      explicitBoardState: nextBoardState,
      clearActivePid: true,
      actorPersonaId: actorPersonaId,
    );
    if (!res.ok) {
      return SyscallResult<StackedTaskNode>.failure(res.error!);
    }
    return SyscallResult<StackedTaskNode>.success(toTaskNode(res.value!));
  }

  /// Clears transient `activePid` for [taskId] without modifying card state.
  void clearActivePid(String taskId) {
    _activePidByTaskId.remove(taskId);
  }

  /// Edits a file inside [taskId]'s workspace with VFS boundary + optional CAS check,
  /// then atomically snapshots, persists, and cascades `rebase`/`update-stale` in BFS order ([D-311], [D-1323]).
  Future<SyscallResult<TaskCascadeOutcome>> editTaskFileAndCascade({
    required String taskId,
    required String relativePath,
    required String content,
    String? expectedSha256,
    String? actorPersonaId,
  }) async {
    final cleanRel = relativePath.replaceAll('\\', '/').trim();
    if (cleanRel.isEmpty) {
      return const SyscallResult<TaskCascadeOutcome>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_ARGS',
          message: 'Argument "relativePath" must be a non-empty path.',
          recoverable: true,
        ),
      );
    }

    final pendingEvents = <BoardEvent>[];
    final result = await _cardMutex.synchronized(() async {
      final card = _cards[taskId];
      if (card == null) {
        return SyscallResult<TaskCascadeOutcome>.failure(_taskNotFound(taskId));
      }

      final virtualPath =
          cleanRel.startsWith('/workspace/') ? cleanRel : '/workspace/$cleanRel';
      final taskNs = VfsNamespace(workspaceHostRoot: card.workspaceRoot);
      final fsDriver = HostFsDriver(namespace: taskNs);
      final writeRes = await fsDriver.writeFile(
        path: virtualPath,
        content: content,
        expectedSha256: expectedSha256,
        namespaceOverride: taskNs,
      );
      if (!writeRes.ok) {
        return SyscallResult<TaskCascadeOutcome>.failure(writeRes.error!);
      }

      final cascadeRes = await _syncCardAndCascadeLocked(
        taskId,
        actorPersonaId: actorPersonaId,
        isMutatingEdit: true,
        requireCardRepo: false,
        pendingEvents: pendingEvents,
      );
      if (!cascadeRes.ok) {
        return SyscallResult<TaskCascadeOutcome>.failure(cascadeRes.error!);
      }
      final boardCascade = cascadeRes.value!;
      return SyscallResult<TaskCascadeOutcome>.success(
        TaskCascadeOutcome(
          task: toTaskNode(boardCascade.card),
          cascaded: boardCascade.cascadedCards
              .map(_cardToCascadeResult)
              .toList(growable: false),
          opId: boardCascade.opId,
        ),
      );
    });

    _emitAll(pendingEvents);
    return result;
  }

  /// Integrates completed worker Change IDs into [taskId]'s change, cascades `update-stale`,
  /// and atomically updates all affected immutable [BoardCard] records ([D-311], [D-1323]).
  Future<SyscallResult<TaskCascadeOutcome>> integrateWorkers({
    required String taskId,
    required List<String> workerChangeIds,
    bool abandonWorkerChanges = true,
    String? actorPersonaId,
  }) async {
    final pendingEvents = <BoardEvent>[];
    final result = await _cardMutex.synchronized(() async {
      final card = _cards[taskId];
      if (card == null) {
        return SyscallResult<TaskCascadeOutcome>.failure(_taskNotFound(taskId));
      }
      final driver = _jjDriverForCardOrPrimary(card);
      final descendants = descendantsInTopologicalOrder(taskId);
      final descendantNodes =
          descendants.map(toTaskNode).toList(growable: false);

      final intRes = await driver.integrateWorkerChangesIntoTask(
        taskNode: toTaskNode(card),
        workerChangeIds: workerChangeIds,
        abandonWorkerChanges: abandonWorkerChanges,
        descendants: descendantNodes,
      );
      if (!intRes.ok) {
        return SyscallResult<TaskCascadeOutcome>.failure(intRes.error!);
      }

      final payload = intRes.value!;
      final nowUtc = clock().toUtc().toIso8601String();
      final cleanActor = normalizeOptional(actorPersonaId);
      final shouldRecordBot =
          cleanActor != null && cleanActor.toLowerCase() != 'human';

      var updatedParent = _applyCascadeMetaToCard(
            card: card,
            meta: payload.task,
            opId: payload.opId,
            nowUtc: nowUtc,
            forceUpdate: true,
          ) ??
          card.copyWith(updatedAtUtc: nowUtc);
      if (shouldRecordBot) {
        updatedParent = updatedParent
            .withRecordedImplementer(cleanActor, updatedAtUtc: nowUtc)
            .card;
      }

      final parentSave = await store.save(updatedParent);
      if (!parentSave.ok) {
        return SyscallResult<TaskCascadeOutcome>.failure(parentSave.error!);
      }
      final savedParent = parentSave.value!;
      _cards[taskId] = savedParent;
      pendingEvents.add(
        BoardEvent(
          kind: BoardEventKind.cardUpdated,
          cardId: taskId,
          card: savedParent,
          toState: savedParent.state,
          personaId: savedParent.assigneePersonaId,
          contextId: 'card:$taskId',
          runPhase: 'task',
          timestampUtc: nowUtc,
        ),
      );

      final cascadedResults = <StackedCascadeTaskResult>[];
      for (final cMeta in payload.cascaded) {
        final descCard = _cards[cMeta.taskId];
        if (descCard == null) {
          cascadedResults.add(cMeta);
          continue;
        }
        final updatedDesc = _applyCascadeMetaToCard(
              card: descCard,
              meta: cMeta,
              opId: payload.opId,
              nowUtc: nowUtc,
              forceUpdate: true,
            ) ??
            descCard;
        final descSave = await store.save(updatedDesc);
        if (!descSave.ok) {
          return SyscallResult<TaskCascadeOutcome>.failure(descSave.error!);
        }
        final savedDesc = descSave.value!;
        _cards[savedDesc.cardId] = savedDesc;
        cascadedResults.add(_cardToCascadeResult(savedDesc));
        pendingEvents.add(
          BoardEvent(
            kind: BoardEventKind.cardUpdated,
            cardId: savedDesc.cardId,
            card: savedDesc,
            toState: savedDesc.state,
            personaId: savedDesc.assigneePersonaId,
            contextId: 'card:${savedDesc.cardId}',
            runPhase: 'task',
            timestampUtc: nowUtc,
          ),
        );
      }

      return SyscallResult<TaskCascadeOutcome>.success(
        TaskCascadeOutcome(
          task: toTaskNode(savedParent),
          cascaded: cascadedResults,
          opId: payload.opId,
        ),
      );
    });

    _emitAll(pendingEvents);
    return result;
  }

  /// Snapshots [cardId]'s workspace and cascades rebase + `jj workspace update-stale`
  /// in BFS topological order to all stacked descendants ([D-905] §4.2, [D-1323] §5).
  Future<SyscallResult<BoardCascadeResult>> syncCardAndCascade(
    String cardId,
  ) async {
    final pendingEvents = <BoardEvent>[];
    final result = await _cardMutex.synchronized(
      () => _syncCardAndCascadeLocked(
        cardId,
        requireCardRepo: true,
        pendingEvents: pendingEvents,
      ),
    );
    _emitAll(pendingEvents);
    return result;
  }

  /// Snapshots [taskId] (or all root tasks when omitted) and cascades `rebase` / `update-stale`
  /// in BFS topological order (`stack_sync` / `sys_task_stack(action: "sync")`) ([D-1323]).
  Future<
      SyscallResult<
          ({
            List<StackedTaskNode> tasks,
            List<StackedCascadeTaskResult> cascaded,
            String opId,
          })>> syncAndCascade({String? taskId}) async {
    final pendingEvents = <BoardEvent>[];
    final result = await _cardMutex.synchronized(() async {
      final allCascaded = <StackedCascadeTaskResult>[];
      var latestOpId = '';

      if (taskId != null && taskId.trim().isNotEmpty) {
        final id = taskId.trim();
        if (!_cards.containsKey(id)) {
          return SyscallResult<
              ({
                List<StackedTaskNode> tasks,
                List<StackedCascadeTaskResult> cascaded,
                String opId,
              })>.failure(
            _taskNotFound(id),
          );
        }
        final res = await _syncCardAndCascadeLocked(
          id,
          requireCardRepo: false,
          pendingEvents: pendingEvents,
        );
        if (!res.ok) {
          return SyscallResult<
              ({
                List<StackedTaskNode> tasks,
                List<StackedCascadeTaskResult> cascaded,
                String opId,
              })>.failure(
            res.error!,
          );
        }
        allCascaded.addAll(res.value!.cascadedCards.map(_cardToCascadeResult));
        latestOpId = res.value!.opId;
      } else {
        final roots = rootCards;
        for (final root in roots) {
          if (root.workingChangeId.isEmpty ||
              root.diagnosticReason == 'BROKEN_PARENT_LINK' ||
              root.diagnosticReason?.startsWith('CORRUPTED_CARD_FILE') ==
                  true) {
            continue;
          }
          final res = await _syncCardAndCascadeLocked(
            root.cardId,
            requireCardRepo: false,
            pendingEvents: pendingEvents,
          );
          if (!res.ok) {
            return SyscallResult<
                ({
                  List<StackedTaskNode> tasks,
                  List<StackedCascadeTaskResult> cascaded,
                  String opId,
                })>.failure(
              res.error!,
            );
          }
          allCascaded.addAll(res.value!.cascadedCards.map(_cardToCascadeResult));
          if (res.value!.opId.isNotEmpty) {
            latestOpId = res.value!.opId;
          }
        }
      }

      return SyscallResult<
          ({
            List<StackedTaskNode> tasks,
            List<StackedCascadeTaskResult> cascaded,
            String opId,
          })>.success(
        (
          tasks: allTaskNodes,
          cascaded: List<StackedCascadeTaskResult>.unmodifiable(allCascaded),
          opId: latestOpId,
        ),
      );
    });

    _emitAll(pendingEvents);
    return result;
  }

  /// Core locked cascade routine preserving already-committed parent & upper descendants
  /// while marking failed descendant `D` and downstream nodes with `diagnosticReason`
  /// on command error ([D-1323] §5).
  Future<SyscallResult<BoardCascadeResult>> _syncCardAndCascadeLocked(
    String cardId, {
    String? alreadySnapshottedOpId,
    JjDriver? overrideDriver,
    String? actorPersonaId,
    bool isMutatingEdit = false,
    required bool requireCardRepo,
    required List<BoardEvent> pendingEvents,
  }) async {
    final parentCard = _cards[cardId];
    if (parentCard == null) {
      return SyscallResult<BoardCascadeResult>.failure(_cardNotFound(cardId));
    }

    final JjDriver? resolvedDriver =
        overrideDriver ?? jjDriverForCard(parentCard);
    if (resolvedDriver == null && requireCardRepo) {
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
    final jjDriver = resolvedDriver ?? _primaryJjDriver;

    final nowUtc = clock().toUtc().toIso8601String();
    final parentNode = toTaskNode(parentCard);
    final descendantCards = descendantsInTopologicalOrder(cardId);

    // 1. Snapshot and inspect parent first (skip when archived).
    var latestOpId = alreadySnapshottedOpId ?? '';
    if (!parentCard.workspaceArchived) {
      final parentSyncRes = await jjDriver.syncTaskWorkspaceAndCascade(
        taskNode: parentNode,
        descendants: const <StackedTaskNode>[],
        alreadySnapshottedOpId: alreadySnapshottedOpId,
      );
      if (!parentSyncRes.ok) {
        return SyscallResult<BoardCascadeResult>.failure(parentSyncRes.error!);
      }
      latestOpId = parentSyncRes.value!.opId;
      final parentMeta = parentSyncRes.value!.task;

      var updatedParent = _applyCascadeMetaToCard(
            card: parentCard,
            meta: parentMeta,
            opId: latestOpId,
            nowUtc: nowUtc,
            forceUpdate: true,
            clearCascadeDiagnostic: true,
          ) ??
          parentCard.copyWith(updatedAtUtc: nowUtc);

      final cleanActor = normalizeOptional(actorPersonaId);
      if (isMutatingEdit &&
          cleanActor != null &&
          cleanActor.toLowerCase() != 'human') {
        updatedParent = updatedParent
            .withRecordedImplementer(cleanActor, updatedAtUtc: nowUtc)
            .card;
      }

      final parentSave = await store.save(updatedParent);
      if (!parentSave.ok) {
        return SyscallResult<BoardCascadeResult>.failure(parentSave.error!);
      }
      final savedParent = parentSave.value!;
      _cards[cardId] = savedParent;
      pendingEvents.add(
        BoardEvent(
          kind: BoardEventKind.cardUpdated,
          cardId: cardId,
          card: savedParent,
          toState: savedParent.state,
          personaId: savedParent.assigneePersonaId,
          contextId: 'card:$cardId',
          runPhase: 'task',
          timestampUtc: nowUtc,
        ),
      );
    }

    // 2. Cascade BFS topological order (children -> grandchildren -> ...).
    final cascadedCards = <BoardCard>[];
    for (var i = 0; i < descendantCards.length; i++) {
      final descCard = _cards[descendantCards[i].cardId];
      if (descCard == null || descCard.workspaceArchived) {
        continue;
      }
      final directParent =
          descCard.parentTaskId != null ? _cards[descCard.parentTaskId!] : null;
      var nextBaseChangeId = descCard.baseChangeId;
      SyscallError? stepError;
      StackedCascadeTaskResult? stepMeta;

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
          stepError = rebaseRes.error!;
        } else {
          nextBaseChangeId = directParent.workingChangeId;
          if (rebaseRes.value != null && rebaseRes.value!.isNotEmpty) {
            latestOpId = rebaseRes.value!;
          }
          final metaRes = await jjDriver.inspectTaskNodeMetadata(
            taskNode: toTaskNode(descCard),
          );
          if (!metaRes.ok) {
            stepError = metaRes.error!;
          } else {
            stepMeta = metaRes.value!;
          }
        }
      } else {
        if (descCard.workspaceRoot.trim().isNotEmpty) {
          final updateRes = await jjDriver.updateStaleWorkspace(
            repositoryPath: descCard.workspaceRoot,
          );
          if (!updateRes.ok) {
            stepError = updateRes.error!;
          } else if (updateRes.value != null && updateRes.value!.isNotEmpty) {
            latestOpId = updateRes.value!;
          }
        }
        if (stepError == null) {
          final metaRes = await jjDriver.inspectTaskNodeMetadata(
            taskNode: toTaskNode(descCard),
          );
          if (!metaRes.ok) {
            stepError = metaRes.error!;
          } else {
            stepMeta = metaRes.value!;
          }
        }
      }

      if (stepError != null) {
        // [D-1323] §5: Preserve already-committed parent & upper descendants,
        // and invalidate failed `D` and all remaining descendants with `diagnosticReason`.
        final failedDiag =
            'CASCADE_SYNC_FAILED: ${stepError.reason}: ${stepError.message}';
        final invalidatedIds = <String>[descCard.cardId];
        final markedFailed = descCard.copyWith(
          diagnosticReason: failedDiag,
          updatedAtUtc: nowUtc,
        );
        final failedSave = await store.save(markedFailed);
        final persistedFailed = failedSave.ok && failedSave.value != null
            ? failedSave.value!
            : markedFailed;
        _cards[descCard.cardId] = persistedFailed;
        pendingEvents.add(
          BoardEvent(
            kind: BoardEventKind.cardUpdated,
            cardId: descCard.cardId,
            card: persistedFailed,
            toState: persistedFailed.state,
            personaId: persistedFailed.assigneePersonaId,
            contextId: 'card:${descCard.cardId}',
            runPhase: 'task',
            timestampUtc: nowUtc,
            details: <String, dynamic>{'diagnosticReason': failedDiag},
          ),
        );

        for (var j = i + 1; j < descendantCards.length; j++) {
          final downstream = _cards[descendantCards[j].cardId];
          if (downstream == null) {
            continue;
          }
          final downstreamDiag =
              'CASCADE_ANCESTOR_SYNC_FAILED: ${descCard.cardId}: ${stepError.reason}';
          invalidatedIds.add(downstream.cardId);
          final markedDownstream = downstream.copyWith(
            diagnosticReason: downstreamDiag,
            updatedAtUtc: nowUtc,
          );
          final downSave = await store.save(markedDownstream);
          final persistedDown = downSave.ok && downSave.value != null
              ? downSave.value!
              : markedDownstream;
          _cards[downstream.cardId] = persistedDown;
          pendingEvents.add(
            BoardEvent(
              kind: BoardEventKind.cardUpdated,
              cardId: downstream.cardId,
              card: persistedDown,
              toState: persistedDown.state,
              personaId: persistedDown.assigneePersonaId,
              contextId: 'card:${downstream.cardId}',
              runPhase: 'task',
              timestampUtc: nowUtc,
              details: <String, dynamic>{'diagnosticReason': downstreamDiag},
            ),
          );
        }

        return SyscallResult<BoardCascadeResult>.failure(
          SyscallError(
            code: stepError.code,
            reason: stepError.reason,
            message: stepError.message,
            recoverable: stepError.recoverable,
            hint: stepError.hint,
            details: <String, dynamic>{
              ...?stepError.details,
              'failedTaskId': descCard.cardId,
              'diagnosticReason': failedDiag,
              'succeededCascadedTaskIds':
                  cascadedCards.map((c) => c.cardId).toList(growable: false),
              'invalidatedTaskIds': invalidatedIds,
            },
          ),
        );
      }

      final updatedDesc = _applyCascadeMetaToCard(
            card: descCard.copyWith(baseChangeId: nextBaseChangeId),
            meta: stepMeta!,
            opId: latestOpId,
            nowUtc: nowUtc,
            forceUpdate: true,
            clearCascadeDiagnostic: true,
          ) ??
          descCard.copyWith(
            baseChangeId: nextBaseChangeId,
            updatedAtUtc: nowUtc,
          );

      final savedDescRes = await store.save(updatedDesc);
      if (!savedDescRes.ok) {
        return SyscallResult<BoardCascadeResult>.failure(savedDescRes.error!);
      }
      final savedDesc = savedDescRes.value!;
      _cards[savedDesc.cardId] = savedDesc;
      cascadedCards.add(savedDesc);
      pendingEvents.add(
        BoardEvent(
          kind: BoardEventKind.cardUpdated,
          cardId: savedDesc.cardId,
          card: savedDesc,
          toState: savedDesc.state,
          personaId: savedDesc.assigneePersonaId,
          contextId: 'card:${savedDesc.cardId}',
          runPhase: 'task',
          timestampUtc: nowUtc,
        ),
      );
    }

    return SyscallResult<BoardCascadeResult>.success(
      BoardCascadeResult(
        card: _cards[cardId]!,
        cascadedCards: List<BoardCard>.unmodifiable(cascadedCards),
        opId: latestOpId,
      ),
    );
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
      final rec = card.withRecordedImplementer(
        trimmed,
        updatedAtUtc: clock().toUtc().toIso8601String(),
      );
      if (!rec.changed) {
        return SyscallResult<BoardCard>.success(card);
      }
      final saveRes = await store.save(rec.card);
      if (!saveRes.ok) {
        return SyscallResult<BoardCard>.failure(saveRes.error!);
      }
      _cards[cardId] = saveRes.value!;
      return SyscallResult<BoardCard>.success(saveRes.value!);
    });
  }

  /// Atomically evaluates and commits a card state transition under `_cardMutex` ([D-906] §5.2, [D-1323]).
  ///
  /// Both `BoardEvent` emission and caller post-commit hooks (`onTransitionCommitted`,
  /// `BoardEventBus` auto-dispatch) execute strictly AFTER `_cardMutex` is released.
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
    BoardEvent? pendingEvent;
    BoardCard? prevCardForHook;
    BoardCard? nextCardForHook;
    final result = await _cardMutex.synchronized(() async {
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

      if (toState == BoardCardState.ready ||
          toState == BoardCardState.inProgress) {
        final unmet = unmetDependencyCardIdsLocked(candidate);
        if (unmet.isNotEmpty) {
          return SyscallResult<BoardTransitionOutcome>.failure(
            SyscallError(
              code: SyscallErrorCode.econflict,
              reason: 'UNMET_CARD_DEPENDENCIES',
              message:
                  'Card "${card.cardId}" cannot transition to "${toState.wireValue}" while dependencies remain incomplete/unintegrated: ${unmet.join(', ')}.',
              recoverable: true,
              details: <String, dynamic>{
                'cardId': card.cardId,
                'unmetDependencyCardIds': unmet,
              },
            ),
          );
        }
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
      prevCardForHook = card;
      nextCardForHook = persistedCard;
      pendingEvent = BoardEvent(
        kind: BoardEventKind.cardTransitioned,
        cardId: cardId,
        card: persistedCard,
        fromState: committedOutcome.fromState,
        toState: committedOutcome.toState,
        personaId: normalizeOptional(actorPersonaId) ??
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
      );

      return SyscallResult<BoardTransitionOutcome>.success(committedOutcome);
    });

    if (pendingEvent != null) {
      onEmitEvent(pendingEvent!);
    }
    _notifyStateChangeIfChanged(prevCardForHook, nextCardForHook);
    return result;
  }

  /// Atomically validates `needs_input`, updates optional [updatedBudget],
  /// transitions `needs_input -> in_progress` (or `needs_input -> review` when resuming
  /// a paused `:review` session; [D-1508]), and persists under `_cardMutex`.
  Future<SyscallResult<PreparedCardAnswer>> prepareAnswerCardInput({
    required String cardId,
    required String trimmedAnswer,
    required String trimmedOption,
    CardBudget? updatedBudget,
    String eventKind = 'answered',
  }) async {
    BoardEvent? pendingEvent;
    BoardCard? prevCardForHook;
    BoardCard? nextCardForHook;
    final result = await _cardMutex.synchronized(() async {
      final card = _cards[cardId];
      if (card == null) {
        return SyscallResult<PreparedCardAnswer>.failure(_cardNotFound(cardId));
      }
      if (card.state != BoardCardState.needsInput) {
        return SyscallResult<PreparedCardAnswer>.failure(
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
      final resumeTarget = ActorSessionManager.resolveCardResumeTarget(
        card: card,
        agentHomeDir: agentHomeDir,
      );
      final isReviewResume = resumeTarget.contextId.endsWith(':review');
      final nextState =
          isReviewResume ? BoardCardState.review : BoardCardState.inProgress;

      final nextBudget = updatedBudget != null
          ? card.budget.copyWith(
              maxTotalTokens: updatedBudget.maxTotalTokens,
              maxUncachedPromptTokens: updatedBudget.maxUncachedPromptTokens,
              maxCostMicroUsd: updatedBudget.maxCostMicroUsd,
            )
          : card.budget;

      final summaryMsg = trimmedOption.isNotEmpty && trimmedAnswer.isNotEmpty
          ? '[$trimmedOption] $trimmedAnswer'
          : (trimmedOption.isNotEmpty ? '[$trimmedOption]' : trimmedAnswer);
      final shouldClearDiagnostic =
          card.diagnosticReason == 'MAX_STEPS_EXCEEDED' ||
              card.diagnosticReason == 'SYSCALL_QUOTA_EXCEEDED' ||
              BoardCard.isAutoReviewDiagnosticReason(card.diagnosticReason);
      final updatedCard = card
          .copyWith(
            budget: nextBudget,
            clearPendingInput: true,
            clearDiagnosticReason: shouldClearDiagnostic,
            state: nextState,
            updatedAtUtc: nowUtc,
          )
          .withAppendedDiscussion(
            BoardDiscussionEntry(
              timestampUtc: nowUtc,
              actorType: BoardActorType.human.wireValue,
              actorId: BoardActorType.human.wireValue,
              eventKind: eventKind,
              fromState: BoardCardState.needsInput.wireValue,
              toState: nextState.wireValue,
              message: summaryMsg,
            ),
          );

      final saveRes = await store.save(updatedCard);
      if (!saveRes.ok) {
        return SyscallResult<PreparedCardAnswer>.failure(saveRes.error!);
      }
      final savedCard = saveRes.value!;
      _cards[cardId] = savedCard;
      prevCardForHook = card;
      nextCardForHook = savedCard;
      pendingEvent = BoardEvent(
        kind: BoardEventKind.cardTransitioned,
        cardId: cardId,
        card: savedCard,
        fromState: BoardCardState.needsInput,
        toState: nextState,
        personaId: isReviewResume
            ? resumeTarget.personaId
            : (savedCard.assigneePersonaId ?? resumeTarget.personaId),
        contextId: resumeTarget.contextId,
        runPhase: isReviewResume ? 'review' : 'task',
        timestampUtc: nowUtc,
        details: <String, dynamic>{
          'answered': true,
          if (eventKind == BoardDiscussionEntry.eventKindResumedContinue)
            'continued': true,
        },
      );
      return SyscallResult<PreparedCardAnswer>.success(
        PreparedCardAnswer(card: savedCard, resumeTarget: resumeTarget),
      );
    });

    if (pendingEvent != null) {
      onEmitEvent(pendingEvent!);
    }
    _notifyStateChangeIfChanged(prevCardForHook, nextCardForHook);
    return result;
  }

  /// Atomically transitions [cardId] to resumable `needs_input` with
  /// `escalationReason: STEP_LIMIT_REACHED` without discarding workspace files ([D-1507]).
  Future<SyscallResult<BoardCard>> pauseCardAtStepLimit({
    required String cardId,
    required String personaId,
    required String sessionKey,
    SyscallError? stepLimitError,
  }) async {
    BoardEvent? pendingEvent;
    BoardCard? prevCardForHook;
    BoardCard? nextCardForHook;
    final result = await _cardMutex.synchronized(() async {
      final current = _cards[cardId];
      if (current == null) {
        return SyscallResult<BoardCard>.failure(_cardNotFound(cardId));
      }
      _activePidByTaskId.remove(cardId);
      final prevState = current.state;
      final nowUtc = clock().toUtc().toIso8601String();
      final reasonCode = stepLimitError?.reason ?? 'MAX_STEPS_EXCEEDED';
      final detailMsg = stepLimitError?.message.trim() ?? '';
      final isReviewSession = sessionKey.endsWith(':review');

      final pending = PendingInputPrompt(
        question:
            'エージェントループ上限に到達したため一時停止しました（途中成果物は保持されています）。確認後「続けて」で再開できます。',
        options: const <String>['続けて'],
        contextSummary: detailMsg,
        sessionKey: sessionKey,
        escalationReason: PendingInputPrompt.reasonStepLimitReached,
        requestedAtUtc: nowUtc,
      );
      final discussionMsg = detailMsg.isNotEmpty
          ? 'エージェントループ上限に到達したため一時停止しました（$reasonCode）: $detailMsg'
          : 'エージェントループ上限に到達したため一時停止しました（$reasonCode）。';
      final updatedCard = current
          .copyWith(
            state: BoardCardState.needsInput,
            diagnosticReason: reasonCode,
            pendingInput: pending,
            updatedAtUtc: nowUtc,
          )
          .withAppendedDiscussion(
            BoardDiscussionEntry(
              timestampUtc: nowUtc,
              actorType: BoardActorType.system.wireValue,
              actorId: personaId,
              eventKind: BoardDiscussionEntry.eventKindStepLimitPaused,
              fromState: prevState.wireValue,
              toState: BoardCardState.needsInput.wireValue,
              message: discussionMsg,
            ),
          );

      final saveRes = await store.save(updatedCard);
      if (!saveRes.ok) {
        return SyscallResult<BoardCard>.failure(saveRes.error!);
      }
      final saved = saveRes.value!;
      _cards[cardId] = saved;
      prevCardForHook = current;
      nextCardForHook = saved;
      pendingEvent = BoardEvent(
        kind: BoardEventKind.cardInputRequested,
        cardId: cardId,
        card: saved,
        fromState: prevState,
        toState: BoardCardState.needsInput,
        personaId: personaId,
        contextId: isReviewSession ? 'card:$cardId:review' : 'card:$cardId',
        runPhase: isReviewSession ? 'review' : 'task',
        timestampUtc: nowUtc,
        details: <String, dynamic>{
          'escalationReason': PendingInputPrompt.reasonStepLimitReached,
          'reason': reasonCode,
        },
      );
      return SyscallResult<BoardCard>.success(saved);
    });

    if (pendingEvent != null) {
      onEmitEvent(pendingEvent!);
    }
    _notifyStateChangeIfChanged(prevCardForHook, nextCardForHook);
    return result;
  }

  /// Atomically appends an automated review fallback entry (`review_findings_pending`
  /// or `review_error`) and updates `diagnosticReason` (`AUTO_REVIEW_*`) while keeping
  /// the card in `review` for human attention ([D-1510]).
  Future<SyscallResult<BoardCard>> recordReviewFallbackNote({
    required String cardId,
    required String reviewerPersonaId,
    required String message,
    required String eventKind,
    required String diagnosticReason,
  }) async {
    BoardEvent? pendingEvent;
    final result = await _cardMutex.synchronized(() async {
      final current = _cards[cardId];
      if (current == null) {
        return SyscallResult<BoardCard>.failure(_cardNotFound(cardId));
      }
      final nowUtc = clock().toUtc().toIso8601String();
      final updatedCard = current
          .copyWith(
            diagnosticReason: diagnosticReason,
            updatedAtUtc: nowUtc,
          )
          .withAppendedDiscussion(
            BoardDiscussionEntry(
              timestampUtc: nowUtc,
              actorType: BoardActorType.bot.wireValue,
              actorId: reviewerPersonaId,
              eventKind: eventKind,
              fromState: current.state.wireValue,
              toState: current.state.wireValue,
              message: message,
            ),
          );
      final saveRes = await store.save(updatedCard);
      if (!saveRes.ok) {
        return SyscallResult<BoardCard>.failure(saveRes.error!);
      }
      final saved = saveRes.value!;
      _cards[cardId] = saved;
      pendingEvent = BoardEvent(
        kind: BoardEventKind.cardReviewAttentionRequired,
        cardId: cardId,
        card: saved,
        fromState: saved.state,
        toState: saved.state,
        personaId: reviewerPersonaId,
        contextId: 'card:$cardId:review',
        runPhase: 'review',
        timestampUtc: nowUtc,
        details: <String, dynamic>{
          'eventKind': eventKind,
          'diagnosticReason': diagnosticReason,
        },
      );
      return SyscallResult<BoardCard>.success(saved);
    });

    if (pendingEvent != null) {
      onEmitEvent(pendingEvent!);
    }
    return result;
  }

  /// Atomically saves an updated [reviewerPersonaId] (if changed), clears stale
  /// `AUTO_REVIEW_*` diagnostic markers, and appends a `review_retriggered` entry
  /// before manual automated review dispatch ([D-1511]).
  Future<SyscallResult<BoardCard>> prepareTriggerCardReview({
    required String cardId,
    required String reviewerPersonaId,
  }) async {
    BoardEvent? pendingEvent;
    final result = await _cardMutex.synchronized(() async {
      final current = _cards[cardId];
      if (current == null) {
        return SyscallResult<BoardCard>.failure(_cardNotFound(cardId));
      }
      final nowUtc = clock().toUtc().toIso8601String();
      final updatedCard = current
          .copyWith(
            reviewerPersonaId: reviewerPersonaId,
            clearDiagnosticReason:
                BoardCard.isAutoReviewDiagnosticReason(current.diagnosticReason),
            updatedAtUtc: nowUtc,
          )
          .withAppendedDiscussion(
            BoardDiscussionEntry(
              timestampUtc: nowUtc,
              actorType: BoardActorType.human.wireValue,
              actorId: BoardActorType.human.wireValue,
              eventKind: BoardDiscussionEntry.eventKindReviewRetriggered,
              fromState: current.state.wireValue,
              toState: current.state.wireValue,
              message:
                  'Manual automated review triggered for @$reviewerPersonaId.',
            ),
          );
      final saveRes = await store.save(updatedCard);
      if (!saveRes.ok) {
        return SyscallResult<BoardCard>.failure(saveRes.error!);
      }
      final saved = saveRes.value!;
      _cards[cardId] = saved;
      pendingEvent = BoardEvent(
        kind: BoardEventKind.cardUpdated,
        cardId: cardId,
        card: saved,
        fromState: saved.state,
        toState: saved.state,
        personaId: reviewerPersonaId,
        contextId: 'card:$cardId:review',
        runPhase: 'review',
        timestampUtc: nowUtc,
        details: const <String, dynamic>{'reviewRetriggered': true},
      );
      return SyscallResult<BoardCard>.success(saved);
    });

    if (pendingEvent != null) {
      onEmitEvent(pendingEvent!);
    }
    return result;
  }

  /// Explicitly deletes a card, removing its `jj workspace` and persisted file ([D-905] §4.1).
  /// When [force] is `true`, detaches direct children, removes dependency references from
  /// surviving cards, bypasses active-run rejection, and ignores workspace cleanup errors.
  Future<SyscallResult<bool>> deleteCard(
    String cardId, {
    bool abandonChange = false,
    bool force = false,
  }) async {
    final res = await deleteLeafTask(
      cardId,
      abandonChange: abandonChange,
      force: force,
      useLegacyTaskErrors: false,
    );
    if (!res.ok) {
      return SyscallResult<bool>.failure(res.error!);
    }
    return const SyscallResult<bool>.success(true);
  }

  /// Explicitly deletes a card and triggers bottom-up ancestor auto-archive
  /// when the deleted card was the last unarchived child of a `done` parent ([D-1816]).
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
  }) async {
    final res = await deleteLeafTask(
      cardId,
      abandonChange: abandonChange,
      force: force,
      useLegacyTaskErrors: false,
    );
    if (!res.ok) {
      return SyscallResult<
          ({
            bool deleted,
            List<String> cascadedArchivedCardIds,
            List<String> clearedDependencyCardIds,
            List<String> detachedChildCardIds,
          })>.failure(
        res.error!,
      );
    }
    return SyscallResult<
        ({
          bool deleted,
          List<String> cascadedArchivedCardIds,
          List<String> clearedDependencyCardIds,
          List<String> detachedChildCardIds,
        })>.success(
      (
        deleted: true,
        cascadedArchivedCardIds: res.value!.cascadedArchivedCardIds,
        clearedDependencyCardIds: res.value!.clearedDependencyCardIds,
        detachedChildCardIds: res.value!.detachedChildCardIds,
      ),
    );
  }

  /// Batch-deletes cards specified by [cardIds] and/or matching [states] (e.g. `[BoardCardState.done]`).
  ///
  /// Deletes in bottom-up dependency/parent order (children and dependents first, parents and
  /// prerequisites last) so related cards within the same batch are cleanly removed.
  /// Done cards never abandon their integrated mainline commits regardless of [abandonChange].
  Future<SyscallResult<BoardBatchDeleteResult>> batchDeleteCards({
    List<String>? cardIds,
    List<BoardCardState>? states,
    bool abandonChange = true,
    bool force = false,
  }) async {
    final targetIds = <String>[];
    final seen = <String>{};

    if (cardIds != null) {
      for (final rawId in cardIds) {
        final trimmed = rawId.trim();
        if (trimmed.isNotEmpty && seen.add(trimmed)) {
          targetIds.add(trimmed);
        }
      }
    }
    if (states != null && states.isNotEmpty) {
      final stateSet = states.toSet();
      final snapshot = await _cardMutex.synchronized(() async {
        return _cards.values
            .where((c) => stateSet.contains(c.state))
            .map((c) => c.cardId)
            .toList(growable: false);
      });
      for (final id in snapshot) {
        if (seen.add(id)) {
          targetIds.add(id);
        }
      }
    }

    if (targetIds.isEmpty) {
      return SyscallResult<BoardBatchDeleteResult>.success(
        BoardBatchDeleteResult(
          deletedCardIds: const <String>[],
          failedCards: const <BoardBatchDeleteFailure>[],
        ),
      );
    }

    // Order targets so children and dependents are deleted before their parents/prerequisites.
    final orderedIds = await _cardMutex.synchronized(() async {
      return _orderCardIdsForBatchDeletion(targetIds);
    });

    final deletedIds = <String>[];
    final failedCards = <BoardBatchDeleteFailure>[];
    final cascadedArchived = <String>{};
    final clearedDeps = <String>{};
    final detachedChildren = <String>{};

    for (final id in orderedIds) {
      final existing = _cards[id];
      final effectiveAbandon =
          (existing != null && existing.state == BoardCardState.done)
              ? false
              : abandonChange;
      final res = await deleteLeafTask(
        id,
        abandonChange: effectiveAbandon,
        force: force,
        useLegacyTaskErrors: false,
      );
      if (res.ok) {
        deletedIds.add(id);
        cascadedArchived.addAll(res.value!.cascadedArchivedCardIds);
        clearedDeps.addAll(res.value!.clearedDependencyCardIds);
        detachedChildren.addAll(res.value!.detachedChildCardIds);
      } else {
        final err = res.error!;
        failedCards.add(
          BoardBatchDeleteFailure(
            cardId: id,
            code: err.code.codeName,
            reason: err.reason,
            message: err.message,
          ),
        );
      }
    }

    // Exclude already-deleted cards from auxiliary update sets.
    final deletedSet = deletedIds.toSet();
    clearedDeps.removeAll(deletedSet);
    detachedChildren.removeAll(deletedSet);

    return SyscallResult<BoardBatchDeleteResult>.success(
      BoardBatchDeleteResult(
        deletedCardIds: deletedIds,
        failedCards: failedCards,
        cascadedArchivedCardIds: cascadedArchived.toList(growable: false),
        clearedDependencyCardIds: clearedDeps.toList(growable: false),
        detachedChildCardIds: detachedChildren.toList(growable: false),
      ),
    );
  }

  /// Orders [targetIds] so that within the batch, child cards and dependent cards come
  /// before their parent cards and prerequisite cards.
  List<String> _orderCardIdsForBatchDeletion(List<String> targetIds) {
    final targetSet = targetIds.toSet();
    final visited = <String>{};
    final visiting = <String>{};
    final ordered = <String>[];

    // Edges: prereq/parent -> child/dependent (we want child/dependent deleted first).
    final mustDeleteBefore = <String, List<String>>{
      for (final id in targetIds) id: <String>[],
    };
    for (final id in targetIds) {
      final card = _cards[id];
      if (card == null) continue;
      final parentId = card.parentTaskId;
      if (parentId != null && targetSet.contains(parentId) && parentId != id) {
        mustDeleteBefore[parentId]!.add(id);
      }
      for (final depId in card.dependsOnCardIds) {
        if (targetSet.contains(depId) && depId != id) {
          mustDeleteBefore[depId]!.add(id);
        }
      }
    }

    void dfs(String id) {
      if (visited.contains(id) || visiting.contains(id)) {
        return;
      }
      visiting.add(id);
      for (final childOrDependent in mustDeleteBefore[id] ?? const <String>[]) {
        dfs(childOrDependent);
      }
      visiting.remove(id);
      visited.add(id);
      ordered.add(id);
    }

    for (final id in targetIds) {
      dfs(id);
    }
    return ordered;
  }

  /// Removes a leaf task/card, cleans up its isolated `jj workspace`, deletes its persisted
  /// record, and emits `BoardEventKind.cardDeleted` after releasing `_cardMutex` ([D-311], [D-905], [D-1323]).
  Future<
      SyscallResult<
          ({
            bool cleanedUp,
            String opId,
            List<String> cascadedArchivedCardIds,
            List<String> clearedDependencyCardIds,
            List<String> detachedChildCardIds,
          })>> deleteLeafTask(
    String taskId, {
    bool abandonChange = false,
    bool force = false,
    bool useLegacyTaskErrors = true,
  }) async {
    final pendingEvents = <BoardEvent>[];
    final result = await _cardMutex.synchronized(() async {
      final card = _cards[taskId];
      if (card == null) {
        return SyscallResult<
            ({
              bool cleanedUp,
              String opId,
              List<String> cascadedArchivedCardIds,
              List<String> clearedDependencyCardIds,
              List<String> detachedChildCardIds,
            })>.failure(
          useLegacyTaskErrors ? _taskNotFound(taskId) : _cardNotFound(taskId),
        );
      }

      if (!force) {
        final descendantErr = _checkNoDescendants(taskId);
        if (descendantErr != null) {
          return SyscallResult<
              ({
                bool cleanedUp,
                String opId,
                List<String> cascadedArchivedCardIds,
                List<String> clearedDependencyCardIds,
                List<String> detachedChildCardIds,
              })>.failure(
            descendantErr,
          );
        }

        // Reject deletion when any active (non-terminal) card depends on this card ([D-1816]).
        final referencingCards = <String>[
          for (final other in _cards.values)
            if (other.cardId != taskId &&
                !other.state.isTerminal &&
                other.dependsOnCardIds.contains(taskId))
              other.cardId,
        ];
        if (referencingCards.isNotEmpty) {
          return SyscallResult<
              ({
                bool cleanedUp,
                String opId,
                List<String> cascadedArchivedCardIds,
                List<String> clearedDependencyCardIds,
                List<String> detachedChildCardIds,
              })>.failure(
            SyscallError(
              code: SyscallErrorCode.econflict,
              reason: 'REFERENCED_BY_DEPENDENT_CARDS',
              message:
                  'Cannot delete card "$taskId" while dependent card(s) still reference it: ${referencingCards.join(', ')}.',
              recoverable: true,
              details: <String, dynamic>{
                'cardId': taskId,
                'referencingCardIds': referencingCards,
              },
            ),
          );
        }

        if (isCardActiveProbe?.call(taskId) == true) {
          return SyscallResult<
              ({
                bool cleanedUp,
                String opId,
                List<String> cascadedArchivedCardIds,
                List<String> clearedDependencyCardIds,
                List<String> detachedChildCardIds,
              })>.failure(
            SyscallError(
              code: SyscallErrorCode.econflict,
              reason: 'CARD_ACTIVE',
              message: 'Cannot delete card "$taskId" while a run is active.',
              recoverable: true,
            ),
          );
        }
      }

      final nowUtc = clock().toUtc().toIso8601String();
      final detachedChildIds = <String>[];
      final clearedDepIds = <String>[];

      if (force) {
        // Detach direct children and clear dependency references on surviving cards so
        // graph invariants remain valid after force deletion.
        final affectedIds = <String>{
          for (final other in _cards.values)
            if (other.cardId != taskId &&
                (other.parentTaskId == taskId ||
                    other.dependsOnCardIds.contains(taskId)))
              other.cardId,
        };
        for (final otherId in affectedIds) {
          final other = _cards[otherId];
          if (other == null) continue;
          final hadParent = other.parentTaskId == taskId;
          final hadDep = other.dependsOnCardIds.contains(taskId);
          final updatedOther = other.copyWith(
            clearParentTaskId: hadParent,
            dependsOnCardIds: hadDep
                ? other.dependsOnCardIds.where((d) => d != taskId)
                : null,
            updatedAtUtc: nowUtc,
          );
          final saveRes = await store.save(updatedOther);
          if (saveRes.ok && saveRes.value != null) {
            final saved = saveRes.value!;
            _cards[otherId] = saved;
            if (hadParent) detachedChildIds.add(otherId);
            if (hadDep) clearedDepIds.add(otherId);
            pendingEvents.add(
              BoardEvent(
                kind: BoardEventKind.cardUpdated,
                cardId: otherId,
                card: saved,
                fromState: other.state,
                toState: saved.state,
                personaId: saved.assigneePersonaId,
                contextId: 'card:$otherId',
                runPhase: 'task',
                timestampUtc: nowUtc,
              ),
            );
          }
        }
      }

      // Never abandon an already-integrated mainline commit when deleting a done card.
      final effectiveAbandon = (card.state == BoardCardState.done &&
              card.integrationStatus.isSatisfiedForDependency)
          ? false
          : abandonChange;

      var cleanedUp = true;
      var opId = '';
      final jjDriver = useLegacyTaskErrors
          ? _jjDriverForCardOrPrimary(card)
          : jjDriverForCard(card);
      if (!card.workspaceArchived &&
          jjDriver != null &&
          card.workspaceRoot.trim().isNotEmpty) {
        try {
          final cleanup = await jjDriver.removeTaskWorkspace(
            workspaceName: card.workspaceName,
            workspaceRoot: card.workspaceRoot,
            workingChangeId: card.workingChangeId,
            abandonChange: effectiveAbandon,
          );
          cleanedUp = cleanup.cleanedUp;
          opId = cleanup.opId;
        } on Object catch (e) {
          if (!force) rethrow;
          cleanedUp = false;
          stderr.writeln(
            '[workspace_task_ledger] Force-delete ignored workspace cleanup error for "$taskId": $e',
          );
        }
      }

      final delRes = await store.delete(taskId);
      if (!delRes.ok) {
        return SyscallResult<
            ({
              bool cleanedUp,
              String opId,
              List<String> cascadedArchivedCardIds,
              List<String> clearedDependencyCardIds,
              List<String> detachedChildCardIds,
            })>.failure(
          delRes.error!,
        );
      }

      _removeCardFromIndex(taskId);
      pendingEvents.add(
        BoardEvent(
          kind: BoardEventKind.cardDeleted,
          cardId: taskId,
          fromState: card.state,
          personaId: card.assigneePersonaId,
          contextId: 'card:$taskId',
          runPhase: 'task',
          timestampUtc: nowUtc,
        ),
      );

      final cascadedArchivedIds = <String>[];
      if (!useLegacyTaskErrors &&
          autoArchiveOnIntegrated &&
          card.parentTaskId != null) {
        await _tryAutoArchiveCardAndAncestorsLocked(
          card.parentTaskId!,
          pendingEvents: pendingEvents,
          archivedIdsOut: cascadedArchivedIds,
        );
      }

      return SyscallResult<
          ({
            bool cleanedUp,
            String opId,
            List<String> cascadedArchivedCardIds,
            List<String> clearedDependencyCardIds,
            List<String> detachedChildCardIds,
          })>.success(
        (
          cleanedUp: cleanedUp,
          opId: opId,
          cascadedArchivedCardIds:
              List<String>.unmodifiable(cascadedArchivedIds),
          clearedDependencyCardIds: List<String>.unmodifiable(clearedDepIds),
          detachedChildCardIds: List<String>.unmodifiable(detachedChildIds),
        ),
      );
    });

    _emitAll(pendingEvents);
    return result;
  }

  /// Archives a `done` card by reclaiming its isolated `jj workspace` while
  /// keeping its persisted card record ([D-905] §4.1(3), [D-1816]).
  Future<SyscallResult<BoardCard>> archiveCard(
    String cardId, {
    bool abandonChange = false,
  }) async {
    final res = await archiveCardWithCascade(
      cardId,
      abandonChange: abandonChange,
    );
    if (!res.ok) {
      return SyscallResult<BoardCard>.failure(res.error!);
    }
    return SyscallResult<BoardCard>.success(res.value!.card);
  }

  /// Archives a `done` card (when all descendants are already archived/deleted)
  /// and chains bottom-up ancestor auto-archiving ([D-1816]).
  Future<
      SyscallResult<
          ({
            BoardCard card,
            List<String> archivedCardIds,
            bool alreadyArchived,
          })>> archiveCardWithCascade(
    String cardId, {
    bool abandonChange = false,
  }) async {
    final pendingEvents = <BoardEvent>[];
    final result = await _cardMutex.synchronized(() async {
      final card = _cards[cardId];
      if (card == null) {
        return SyscallResult<
            ({
              BoardCard card,
              List<String> archivedCardIds,
              bool alreadyArchived,
            })>.failure(_cardNotFound(cardId));
      }
      if (card.state != BoardCardState.done) {
        return SyscallResult<
            ({
              BoardCard card,
              List<String> archivedCardIds,
              bool alreadyArchived,
            })>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'INVALID_BOARD_TRANSITION',
            message:
                'Card "$cardId" must be in state "done" before archiving its workspace (current: "${card.state.wireValue}").',
            recoverable: true,
          ),
        );
      }
      if (abandonChange) {
        return SyscallResult<
            ({
              BoardCard card,
              List<String> archivedCardIds,
              bool alreadyArchived,
            })>.failure(
          const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'CANNOT_ABANDON_INTEGRATED_CHANGE',
            message:
                'Cannot set abandonChange=true when archiving a done card; mainline commits must be preserved.',
            recoverable: true,
          ),
        );
      }
      if (isCardActiveProbe?.call(cardId) == true) {
        return SyscallResult<
            ({
              BoardCard card,
              List<String> archivedCardIds,
              bool alreadyArchived,
            })>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'CARD_ACTIVE',
            message: 'Cannot archive card "$cardId" while a run is active.',
            recoverable: true,
          ),
        );
      }

      if (card.workspaceArchived) {
        final jjDriver = jjDriverForCard(card);
        if (jjDriver != null &&
            card.workspaceRoot.trim().isNotEmpty &&
            Directory(card.workspaceRoot).existsSync()) {
          await jjDriver.removeTaskWorkspace(
            workspaceName: card.workspaceName,
            workspaceRoot: card.workspaceRoot,
            workingChangeId: card.workingChangeId,
            abandonChange: false,
          );
        }
        final cascaded = <String>[];
        if (card.parentTaskId != null) {
          await _tryAutoArchiveCardAndAncestorsLocked(
            card.parentTaskId!,
            pendingEvents: pendingEvents,
            archivedIdsOut: cascaded,
          );
        }
        return SyscallResult<
            ({
              BoardCard card,
              List<String> archivedCardIds,
              bool alreadyArchived,
            })>.success(
          (
            card: _cards[cardId]!,
            archivedCardIds: List<String>.unmodifiable(cascaded),
            alreadyArchived: true,
          ),
        );
      }

      if (hasUnarchivedDescendantsLocked(cardId)) {
        return SyscallResult<
            ({
              BoardCard card,
              List<String> archivedCardIds,
              bool alreadyArchived,
            })>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'HAS_UNARCHIVED_DESCENDANT_WORKSPACES',
            message:
                'Cannot archive card "$cardId" while unarchived descendant workspaces remain.',
            recoverable: true,
          ),
        );
      }

      final archiveRes = await _archiveCardLocked(
        card,
        actorType: BoardActorType.human,
        actorId: 'human',
        pendingEvents: pendingEvents,
      );
      if (!archiveRes.ok) {
        return SyscallResult<
            ({
              BoardCard card,
              List<String> archivedCardIds,
              bool alreadyArchived,
            })>.failure(archiveRes.error!);
      }

      final archivedIds = <String>[cardId];
      if (card.parentTaskId != null) {
        await _tryAutoArchiveCardAndAncestorsLocked(
          card.parentTaskId!,
          pendingEvents: pendingEvents,
          archivedIdsOut: archivedIds,
        );
      }

      return SyscallResult<
          ({
            BoardCard card,
            List<String> archivedCardIds,
            bool alreadyArchived,
          })>.success(
        (
          card: _cards[cardId]!,
          archivedCardIds: List<String>.unmodifiable(archivedIds),
          alreadyArchived: false,
        ),
      );
    });

    _emitAll(pendingEvents);
    return result;
  }

  Future<SyscallResult<BoardCard>> _archiveCardLocked(
    BoardCard card, {
    required BoardActorType actorType,
    required String actorId,
    required List<BoardEvent> pendingEvents,
    JjDriver? overrideDriver,
  }) async {
    final jjDriver = overrideDriver ?? jjDriverForCard(card);
    var latestOpId = card.lastSyncedOpId;
    if (jjDriver != null && card.workspaceRoot.trim().isNotEmpty) {
      final cleanup = await jjDriver.removeTaskWorkspace(
        workspaceName: card.workspaceName,
        workspaceRoot: card.workspaceRoot,
        workingChangeId: card.workingChangeId,
        abandonChange: false,
      );
      if (cleanup.opId.isNotEmpty) {
        latestOpId = cleanup.opId;
      }
    }

    final nowUtc = clock().toUtc().toIso8601String();
    final updatedCard = card
        .copyWith(
          workspaceArchived: true,
          lastSyncedOpId: latestOpId,
          updatedAtUtc: nowUtc,
        )
        .withAppendedDiscussion(
          BoardDiscussionEntry(
            timestampUtc: nowUtc,
            actorType: actorType.wireValue,
            actorId: actorId,
            eventKind: BoardDiscussionEntry.eventKindWorkspaceArchived,
            fromState: card.state.wireValue,
            toState: card.state.wireValue,
            message:
                'Archived completed card workspace "${card.workspaceName}" (abandonChange=false).',
          ),
          updatedAtUtc: nowUtc,
        );
    final saveRes = await store.save(updatedCard);
    if (!saveRes.ok) {
      return SyscallResult<BoardCard>.failure(saveRes.error!);
    }
    final saved = saveRes.value!;
    _cards[card.cardId] = saved;
    pendingEvents.add(
      BoardEvent(
        kind: BoardEventKind.cardWorkspaceArchived,
        cardId: card.cardId,
        card: saved,
        fromState: saved.state,
        toState: saved.state,
        personaId: saved.assigneePersonaId,
        contextId: 'card:${card.cardId}',
        runPhase: 'task',
        timestampUtc: nowUtc,
        details: <String, dynamic>{'workspaceName': saved.workspaceName},
      ),
    );
    return SyscallResult<BoardCard>.success(saved);
  }

  /// Re-evaluates the 6-condition auto-archive gate for a completed card (for
  /// example after an active review/implementation run finishes, freeing [isCardActiveProbe]).
  Future<void> tryAutoArchiveCompletedCard(String cardId) async {
    final pendingEvents = <BoardEvent>[];
    await _cardMutex.synchronized(() async {
      await _tryAutoArchiveCardAndAncestorsLocked(
        cardId,
        pendingEvents: pendingEvents,
      );
    });
    _emitAll(pendingEvents);
  }

  Future<void> _tryAutoArchiveCardAndAncestorsLocked(
    String startCardId, {
    required List<BoardEvent> pendingEvents,
    List<String>? archivedIdsOut,
    JjDriver? overrideDriver,
  }) async {
    String? cursor = startCardId;
    final visited = <String>{};
    while (cursor != null && visited.add(cursor)) {
      final c = _cards[cursor];
      if (c == null) {
        break;
      }
      // 6-condition AND gate ([D-1816]):
      // 1. !workspaceArchived && state == done
      if (c.workspaceArchived || c.state != BoardCardState.done) {
        break;
      }
      // 2. integrationStatus == integrated || skippedEmpty
      if (!c.integrationStatus.isSatisfiedForDependency) {
        break;
      }
      // 4. Kind: acceptance requires finalizerCommitId != null
      final header = c.parseAoDevHeader();
      if (header != null &&
          header.isAcceptance &&
          (c.finalizerCommitId == null || c.finalizerCommitId!.trim().isEmpty)) {
        break;
      }
      // 5. !hasUnarchivedDescendantsLocked(c.cardId)
      if (hasUnarchivedDescendantsLocked(c.cardId)) {
        break;
      }
      // 6. !isCardActive(c.cardId)
      if (isCardActiveProbe?.call(c.cardId) == true) {
        break;
      }
      // 3. skippedEmpty OR workingChangeId/squashedChangeId present in mainline history
      if (c.integrationStatus != BoardIntegrationStatus.skippedEmpty) {
        final driver = overrideDriver ?? jjDriverForCard(c);
        if (driver == null) {
          break;
        }
        final effectiveChangeId =
            (c.squashedChangeId != null && c.squashedChangeId!.trim().isNotEmpty)
                ? c.squashedChangeId!.trim()
                : c.workingChangeId.trim();
        if (!JjCliRunner.validJjChangeIdPattern.hasMatch(effectiveChangeId)) {
          break;
        }
        final reached = await driver.runSerialized(() async {
          final res = await driver.cliRunner.logJson(
            revset:
                '((::@- ~ root()) | (::@ ~ root())) & (change_id($effectiveChangeId) ~ root())',
            limit: 1,
            ignoreWorkingCopy: true,
          );
          return res.ok && res.value!.isNotEmpty;
        });
        if (!reached) {
          break;
        }
      }

      final archiveRes = await _archiveCardLocked(
        c,
        actorType: BoardActorType.system,
        actorId: 'auto_integrator',
        pendingEvents: pendingEvents,
        overrideDriver: overrideDriver,
      );
      if (!archiveRes.ok) {
        break;
      }
      archivedIdsOut?.add(c.cardId);
      cursor = c.parentTaskId;
    }
  }

  /// Phase 1 of [BoardMainlineIntegrator]: validates Layer 2 idempotency and marks
  /// the card `integrationStatus = integrating` under `_cardMutex` ([D-1809]).
  Future<
      ({
        bool shouldIntegrate,
        bool alreadySatisfied,
        BoardCard? card,
        List<BoardEvent> events,
      })> beginCardIntegration(
    String cardId, {
    required String triggeredBy,
    required bool autoArchiveOnIntegrated,
  }) {
    return _cardMutex.synchronized(() async {
      final events = <BoardEvent>[];
      final card = _cards[cardId];
      if (card == null || card.state != BoardCardState.done) {
        return (
          shouldIntegrate: false,
          alreadySatisfied: false,
          card: card,
          events: events,
        );
      }

      final isAcceptance = card.parseAoDevHeader()?.isAcceptance == true;
      final alreadyDone = card.integrationStatus ==
              BoardIntegrationStatus.skippedEmpty ||
          (card.integrationStatus == BoardIntegrationStatus.integrated &&
              (!isAcceptance ||
                  (card.finalizerCommitId != null &&
                      card.finalizerCommitId!.trim().isNotEmpty)));
      if (alreadyDone) {
        if (autoArchiveOnIntegrated && !card.workspaceArchived) {
          await _tryAutoArchiveCardAndAncestorsLocked(
            cardId,
            pendingEvents: events,
          );
        }
        return (
          shouldIntegrate: false,
          alreadySatisfied: true,
          card: _cards[cardId],
          events: events,
        );
      }

      final nowUtc = clock().toUtc().toIso8601String();
      final updated = card
          .copyWith(
            integrationStatus: BoardIntegrationStatus.integrating,
            updatedAtUtc: nowUtc,
          )
          .withAppendedDiscussion(
            BoardDiscussionEntry(
              timestampUtc: nowUtc,
              actorType: BoardActorType.system.wireValue,
              actorId: triggeredBy,
              eventKind: BoardDiscussionEntry.eventKindIntegrationStarted,
              fromState: card.state.wireValue,
              toState: card.state.wireValue,
              message: 'Started asynchronous mainline integration.',
            ),
            updatedAtUtc: nowUtc,
          );
      final saveRes = await store.save(updated);
      if (!saveRes.ok) {
        return (
          shouldIntegrate: false,
          alreadySatisfied: false,
          card: card,
          events: events,
        );
      }
      final saved = saveRes.value!;
      _cards[cardId] = saved;
      events.add(
        BoardEvent(
          kind: BoardEventKind.cardIntegrationStarted,
          cardId: cardId,
          card: saved,
          fromState: saved.state,
          toState: saved.state,
          personaId: saved.assigneePersonaId,
          contextId: 'card:$cardId',
          runPhase: 'task',
          timestampUtc: nowUtc,
        ),
      );
      return (
        shouldIntegrate: true,
        alreadySatisfied: false,
        card: saved,
        events: events,
      );
    });
  }

  /// Phase 2 of [BoardMainlineIntegrator]: performs atomic mainline merge, stacked cascade,
  /// `Kind: acceptance` finalization, dependency `backlog -> ready` promotion, and 6-condition
  /// auto-archiving while strictly observing Level 1 -> Level 2 -> Level 3 lock order ([D-1809]..[D-1816]).
  Future<
      ({
        SyscallResult<BoardCard> result,
        List<String> promotedCardIdsForDispatch,
      })> performCardMainlineIntegration(
    String cardId, {
    required String triggeredBy,
    required PlanStatusMainlineFinalizer finalizer,
    required bool autoArchiveOnIntegrated,
  }) async {
    final pendingEvents = <BoardEvent>[];
    final stateTransitions = <(BoardCard, BoardCard)>[];
    final promotedForDispatch = <String>[];

    final result = await _cardMutex.synchronized(() async {
      final card = _cards[cardId];
      if (card == null) {
        return SyscallResult<BoardCard>.failure(_cardNotFound(cardId));
      }
      if (card.state != BoardCardState.done) {
        return SyscallResult<BoardCard>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'CARD_NOT_DONE',
            message:
                'Card "$cardId" is in state "${card.state.wireValue}", not "done".',
            recoverable: true,
          ),
        );
      }

      final jjDriver = jjDriverForCard(card);
      if (jjDriver == null) {
        return _escalateIntegrationFailureLocked(
          card: card,
          toState: BoardCardState.blocked,
          integrationStatus: BoardIntegrationStatus.failed,
          diagnosticReason: PendingInputPrompt.reasonMainlineIntegrationFailed,
          error: SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'NOT_A_JJ_REPO',
            message:
                'Target repository "${card.targetWorkspaceDir}" for card "$cardId" is unavailable.',
            recoverable: true,
          ),
          triggeredBy: triggeredBy,
          pendingEvents: pendingEvents,
          stateTransitions: stateTransitions,
        );
      }

      final mergeRes = await jjDriver.integrateCardIntoMainline(
        cardId: card.cardId,
        cardTitle: card.title,
        workingChangeId: card.workingChangeId,
        cardWorkspaceRoot: card.workspaceRoot,
      );

      if (!mergeRes.ok) {
        final err = mergeRes.error!;
        final needsHuman =
            err.reason == 'MAINLINE_ALREADY_HAS_CONFLICTS' ||
                err.reason == PendingInputPrompt.reasonMainlineWorkingCopyConflict;
        return _escalateIntegrationFailureLocked(
          card: card,
          toState:
              needsHuman ? BoardCardState.needsInput : BoardCardState.blocked,
          integrationStatus: BoardIntegrationStatus.failed,
          diagnosticReason: PendingInputPrompt.reasonMainlineIntegrationFailed,
          error: err,
          triggeredBy: triggeredBy,
          pendingEvents: pendingEvents,
          stateTransitions: stateTransitions,
          pendingInput: needsHuman
              ? PendingInputPrompt(
                  question:
                      '本流統合に失敗しました（${err.reason}）: ${err.message}',
                  options: const <String>['本流を整理後に再統合する'],
                  contextSummary: err.message,
                  escalationReason:
                      PendingInputPrompt.reasonMainlineIntegrationFailed,
                  requestedAtUtc: clock().toUtc().toIso8601String(),
                )
              : null,
        );
      }

      final merge = mergeRes.value!;
      final nowUtc = clock().toUtc().toIso8601String();

      // Branch B: Card base conflict (Pattern B-1 isolated inside ws-card-*).
      if (merge.outcome == MainlineMergeOutcomeKind.cardBaseConflict) {
        var workingCard = card;
        if (hasDescendants(cardId)) {
          await _syncCardAndCascadeLocked(
            cardId,
            overrideDriver: jjDriver,
            requireCardRepo: false,
            pendingEvents: pendingEvents,
          );
          workingCard = _cards[cardId] ?? workingCard;
        }
        final err = SyscallError(
          code: SyscallErrorCode.econflict,
          reason: BoardCard.diagnosticMainlineMergeConflict,
          message:
              'Card "${card.cardId}" conflicted with mainline base (${merge.conflictedFiles.join(', ')}). Isolated in ${card.workspaceName}.',
          recoverable: true,
          details: <String, dynamic>{
            'cardId': card.cardId,
            'conflictedFiles': merge.conflictedFiles,
          },
        );
        return _escalateIntegrationFailureLocked(
          card: workingCard.copyWith(
            baseChangeId: merge.newCardBaseChangeId ?? workingCard.baseChangeId,
            commitId: merge.latestCardCommitId ?? workingCard.commitId,
            lastSyncedOpId: merge.opId.isNotEmpty
                ? merge.opId
                : workingCard.lastSyncedOpId,
            hasConflicts: true,
            conflictedFiles: merge.conflictedFiles,
          ),
          toState: BoardCardState.conflict,
          integrationStatus: BoardIntegrationStatus.conflict,
          diagnosticReason: BoardCard.diagnosticMainlineMergeConflict,
          error: err,
          triggeredBy: triggeredBy,
          eventKind: BoardDiscussionEntry.eventKindIntegrationConflict,
          pendingEvents: pendingEvents,
          stateTransitions: stateTransitions,
        );
      }

      // Branch C: Conflict solely against human uncommitted `@` (`H`).
      if (merge.outcome ==
          MainlineMergeOutcomeKind.mainlineWorkingCopyConflict) {
        final prompt = PendingInputPrompt(
          question:
              '本流の未確定作業コピー (@) と競合しました。本流の変更を commit / stash / 整理した後に再統合を実行してください。',
          options: const <String>['本流を整理したので再統合する'],
          contextSummary: merge.conflictedFiles.join(', '),
          escalationReason:
              PendingInputPrompt.reasonMainlineWorkingCopyConflict,
          requestedAtUtc: nowUtc,
        );
        final err = SyscallError(
          code: SyscallErrorCode.econflict,
          reason: PendingInputPrompt.reasonMainlineWorkingCopyConflict,
          message:
              'Card "${card.cardId}" conflicted with uncommitted mainline working copy @ (${merge.conflictedFiles.join(', ')}).',
          recoverable: true,
          details: <String, dynamic>{
            'cardId': card.cardId,
            'conflictedFiles': merge.conflictedFiles,
          },
        );
        return _escalateIntegrationFailureLocked(
          card: card.copyWith(
            conflictedFiles: merge.conflictedFiles,
          ),
          toState: BoardCardState.needsInput,
          integrationStatus: BoardIntegrationStatus.conflict,
          diagnosticReason:
              PendingInputPrompt.reasonMainlineWorkingCopyConflict,
          error: err,
          triggeredBy: triggeredBy,
          eventKind: BoardDiscussionEntry.eventKindIntegrationConflict,
          pendingEvents: pendingEvents,
          stateTransitions: stateTransitions,
          pendingInput: prompt,
        );
      }

      // Branch A: `integrated` / `alreadyIntegrated` / `skippedEmpty`.
      final isSkippedEmpty =
          merge.outcome == MainlineMergeOutcomeKind.skippedEmpty;
      final nextIntegrationStatus = isSkippedEmpty
          ? BoardIntegrationStatus.skippedEmpty
          : BoardIntegrationStatus.integrated;
      var updatedCard = card
          .copyWith(
            integrationStatus: nextIntegrationStatus,
            integratedCommitId: merge.integratedCommitId ?? card.integratedCommitId,
            integrationMergeChangeId:
                merge.mergeChangeId ?? card.integrationMergeChangeId,
            commitId: merge.latestCardCommitId ?? card.commitId,
            integratedAtUtc: nowUtc,
            integratedBy: triggeredBy,
            integrationOpId:
                merge.opId.isNotEmpty ? merge.opId : card.integrationOpId,
            lastSyncedOpId:
                merge.opId.isNotEmpty ? merge.opId : card.lastSyncedOpId,
            hasConflicts: false,
            conflictedFiles: const <String>[],
            clearDiagnosticReason: true,
            clearPendingInput: true,
            updatedAtUtc: nowUtc,
          )
          .withAppendedDiscussion(
            BoardDiscussionEntry(
              timestampUtc: nowUtc,
              actorType: BoardActorType.system.wireValue,
              actorId: triggeredBy,
              eventKind: isSkippedEmpty
                  ? BoardDiscussionEntry.eventKindIntegrationSkippedEmpty
                  : BoardDiscussionEntry.eventKindIntegrated,
              fromState: card.state.wireValue,
              toState: card.state.wireValue,
              message: isSkippedEmpty
                  ? 'Skipped empty card change without polluting mainline.'
                  : 'Integrated card into mainline (commit=${merge.integratedCommitId ?? card.commitId}).',
            ),
            updatedAtUtc: nowUtc,
          );

      final saveRes = await store.save(updatedCard);
      if (!saveRes.ok) {
        return SyscallResult<BoardCard>.failure(saveRes.error!);
      }
      var saved = saveRes.value!;
      _cards[cardId] = saved;

      // Cascade to any unarchived stacked descendants.
      if (hasDescendants(cardId)) {
        final hasUnarchived = descendantsInTopologicalOrder(cardId)
            .any((d) => !d.workspaceArchived);
        if (hasUnarchived) {
          await _syncCardAndCascadeLocked(
            cardId,
            overrideDriver: jjDriver,
            requireCardRepo: false,
            pendingEvents: pendingEvents,
          );
          saved = _cards[cardId] ?? saved;
        }
      }

      // Deterministic Kind: acceptance finalization ([D-1814]).
      final header = saved.parseAoDevHeader();
      if (header != null &&
          header.isAcceptance &&
          (saved.finalizerCommitId == null ||
              saved.finalizerCommitId!.trim().isEmpty)) {
        final finRes = await finalizer.finalize(
          acceptanceCard: saved,
          header: header,
          allCards: _cards.values.toList(growable: false),
          jjDriver: jjDriver,
        );
        if (!finRes.ok) {
          final finErr = finRes.error!;
          final prompt = PendingInputPrompt(
            question:
                'PlanStatusMainlineFinalizer の事前検証に失敗しました: ${finErr.message}',
            options: const <String>['90_status.md / plan_index.md を修正後に再統合する'],
            contextSummary: finErr.reason,
            escalationReason: PendingInputPrompt.reasonPlanFinalizerFailed,
            requestedAtUtc: nowUtc,
          );
          return _escalateIntegrationFailureLocked(
            card: saved,
            toState: BoardCardState.needsInput,
            integrationStatus: saved.integrationStatus,
            diagnosticReason: PendingInputPrompt.reasonPlanFinalizerFailed,
            error: finErr,
            triggeredBy: triggeredBy,
            eventKind: BoardDiscussionEntry.eventKindPlanFinalizerFailed,
            pendingEvents: pendingEvents,
            stateTransitions: stateTransitions,
            pendingInput: prompt,
          );
        }

        final fin = finRes.value!;
        final finalizedCard = saved
            .copyWith(
              finalizerChangeId: fin.finalizerChangeId,
              finalizerCommitId: fin.finalizerCommitId,
              integrationOpId:
                  fin.opId.isNotEmpty ? fin.opId : saved.integrationOpId,
              updatedAtUtc: nowUtc,
            )
            .withAppendedDiscussion(
              BoardDiscussionEntry(
                timestampUtc: nowUtc,
                actorType: BoardActorType.system.wireValue,
                actorId: triggeredBy,
                eventKind: BoardDiscussionEntry.eventKindPlanFinalized,
                fromState: saved.state.wireValue,
                toState: saved.state.wireValue,
                message:
                    'Finalized ${header.planDir}/90_status.md and docs/plan_index.md (commit=${fin.finalizerCommitId}).',
              ),
              updatedAtUtc: nowUtc,
            );
        final finSaveRes = await store.save(finalizedCard);
        if (!finSaveRes.ok) {
          return SyscallResult<BoardCard>.failure(finSaveRes.error!);
        }
        saved = finSaveRes.value!;
        _cards[cardId] = saved;
      }

      pendingEvents.add(
        BoardEvent(
          kind: BoardEventKind.cardIntegrated,
          cardId: cardId,
          card: saved,
          fromState: saved.state,
          toState: saved.state,
          personaId: saved.assigneePersonaId,
          contextId: 'card:$cardId',
          runPhase: 'task',
          timestampUtc: nowUtc,
          details: <String, dynamic>{
            'integrationStatus': saved.integrationStatus.wireValue,
            if (saved.integratedCommitId != null)
              'integratedCommitId': saved.integratedCommitId,
            if (saved.integrationMergeChangeId != null)
              'integrationMergeChangeId': saved.integrationMergeChangeId,
            if (saved.finalizerCommitId != null)
              'finalizerCommitId': saved.finalizerCommitId,
          },
        ),
      );

      // Auto-promote dependent `backlog` cards whose dependencies are now satisfied ([D-1812]).
      final sortedAll = _cards.values.toList(growable: false)
        ..sort(BoardCard.comparePriority);
      for (final candidate in sortedAll) {
        if (candidate.state != BoardCardState.backlog ||
            candidate.dependsOnCardIds.isEmpty) {
          continue;
        }
        if (unmetDependencyCardIdsLocked(candidate).isNotEmpty) {
          continue;
        }
        final promoEval = BoardStateMachine.evaluateTransition(
          card: candidate,
          toState: BoardCardState.ready,
          actorType: BoardActorType.system,
          actorPersonaId: 'auto_integrator',
          comment:
              'All upstream dependencies (${candidate.dependsOnCardIds.join(', ')}) are done and integrated into mainline.',
          nowUtc: clock(),
        );
        if (!promoEval.ok) {
          continue;
        }
        final promoEntries = List<BoardDiscussionEntry>.from(
          promoEval.value!.card.discussionLog,
        );
        if (promoEntries.isNotEmpty) {
          final last = promoEntries.removeLast();
          promoEntries.add(
            BoardDiscussionEntry(
              timestampUtc: last.timestampUtc,
              actorType: last.actorType,
              actorId: last.actorId,
              eventKind: BoardDiscussionEntry.eventKindDependencyReadyPromoted,
              fromState: last.fromState,
              toState: last.toState,
              message: last.message,
            ),
          );
        }
        final promotedCard = promoEval.value!.card.copyWith(
          discussionLog: promoEntries,
        );
        final promoSave = await store.save(promotedCard);
        if (!promoSave.ok) {
          continue;
        }
        final savedPromo = promoSave.value!;
        _cards[savedPromo.cardId] = savedPromo;
        stateTransitions.add((candidate, savedPromo));
        pendingEvents.add(
          BoardEvent(
            kind: BoardEventKind.cardTransitioned,
            cardId: savedPromo.cardId,
            card: savedPromo,
            fromState: BoardCardState.backlog,
            toState: BoardCardState.ready,
            personaId: savedPromo.assigneePersonaId,
            contextId: 'card:${savedPromo.cardId}',
            runPhase: 'task',
            timestampUtc: nowUtc,
            details: const <String, dynamic>{
              'actorType': 'system',
              'dependencyReadyPromoted': true,
            },
          ),
        );
        if (savedPromo.assigneePersonaId != null || !store.isBotMode) {
          promotedForDispatch.add(savedPromo.cardId);
        }
      }

      // 6-condition AND auto-archive + bottom-up parent chain ([D-1816]).
      if (autoArchiveOnIntegrated) {
        await _tryAutoArchiveCardAndAncestorsLocked(
          cardId,
          pendingEvents: pendingEvents,
          overrideDriver: jjDriver,
        );
      }

      return SyscallResult<BoardCard>.success(_cards[cardId]!);
    });

    _emitAll(pendingEvents);
    for (final (prev, next) in stateTransitions) {
      _notifyStateChangeIfChanged(prev, next);
    }
    return (
      result: result,
      promotedCardIdsForDispatch: List<String>.unmodifiable(promotedForDispatch),
    );
  }

  Future<SyscallResult<BoardCard>> _escalateIntegrationFailureLocked({
    required BoardCard card,
    required BoardCardState toState,
    required BoardIntegrationStatus integrationStatus,
    required String diagnosticReason,
    required SyscallError error,
    required String triggeredBy,
    String eventKind = BoardDiscussionEntry.eventKindIntegrationFailed,
    required List<BoardEvent> pendingEvents,
    required List<(BoardCard, BoardCard)> stateTransitions,
    PendingInputPrompt? pendingInput,
  }) async {
    final nowUtc = clock().toUtc().toIso8601String();
    final evalRes = BoardStateMachine.evaluateTransition(
      card: card,
      toState: toState,
      actorType: BoardActorType.system,
      actorPersonaId: 'auto_integrator',
      comment: error.message,
      pendingInput: pendingInput,
      nowUtc: clock(),
    );
    if (!evalRes.ok) {
      return SyscallResult<BoardCard>.failure(evalRes.error!);
    }

    final baseEscalated = evalRes.value!.card;
    final entries = List<BoardDiscussionEntry>.from(baseEscalated.discussionLog);
    if (entries.isNotEmpty) {
      final last = entries.removeLast();
      entries.add(
        BoardDiscussionEntry(
          timestampUtc: last.timestampUtc,
          actorType: last.actorType,
          actorId: last.actorId,
          eventKind: eventKind,
          fromState: last.fromState,
          toState: last.toState,
          message: last.message,
        ),
      );
    }
    final updated = baseEscalated.copyWith(
      integrationStatus: integrationStatus,
      diagnosticReason: diagnosticReason,
      discussionLog: entries,
      updatedAtUtc: nowUtc,
    );

    final saveRes = await store.save(updated);
    if (!saveRes.ok) {
      return SyscallResult<BoardCard>.failure(saveRes.error!);
    }
    final saved = saveRes.value!;
    _cards[card.cardId] = saved;
    stateTransitions.add((card, saved));
    pendingEvents.add(
      BoardEvent(
        kind: BoardEventKind.cardTransitioned,
        cardId: card.cardId,
        card: saved,
        fromState: card.state,
        toState: saved.state,
        personaId: saved.assigneePersonaId,
        contextId: 'card:${card.cardId}',
        runPhase: 'task',
        timestampUtc: nowUtc,
        details: <String, dynamic>{
          'actorType': BoardActorType.system.wireValue,
          'reason': error.reason,
        },
      ),
    );
    pendingEvents.add(
      BoardEvent(
        kind: BoardEventKind.cardIntegrationFailed,
        cardId: card.cardId,
        card: saved,
        fromState: card.state,
        toState: saved.state,
        personaId: saved.assigneePersonaId,
        contextId: 'card:${card.cardId}',
        runPhase: 'task',
        timestampUtc: nowUtc,
        details: <String, dynamic>{
          'reason': error.reason,
          'message': error.message,
          'integrationStatus': saved.integrationStatus.wireValue,
          if (saved.conflictedFiles.isNotEmpty)
            'conflictedFiles': saved.conflictedFiles,
        },
      ),
    );
    return SyscallResult<BoardCard>.failure(error);
  }

  /// Validates eligibility & conflict resolution for `retryIntegrateCard` ([D-1810]),
  /// transitioning post-approval escalation states (`conflict` / `needs_input` / `blocked`)
  /// back to `done` before `BoardMainlineIntegrator` re-runs.
  Future<
      SyscallResult<({BoardCard card, bool needsIntegration})>>
      prepareRetryIntegrateCard({
    required String cardId,
    required BoardActorType actorType,
    String? actorId,
  }) async {
    final pendingEvents = <BoardEvent>[];
    final stateTransitions = <(BoardCard, BoardCard)>[];

    final result = await _cardMutex.synchronized(() async {
      final card = _cards[cardId];
      if (card == null) {
        return SyscallResult<({BoardCard card, bool needsIntegration})>.failure(
          _cardNotFound(cardId),
        );
      }

      if (card.state == BoardCardState.done) {
        final isAcceptance = card.parseAoDevHeader()?.isAcceptance == true;
        final alreadySatisfied =
            card.integrationStatus == BoardIntegrationStatus.skippedEmpty ||
                (card.integrationStatus == BoardIntegrationStatus.integrated &&
                    (!isAcceptance ||
                        (card.finalizerCommitId != null &&
                            card.finalizerCommitId!.trim().isNotEmpty)));
        return SyscallResult<({BoardCard card, bool needsIntegration})>.success(
          (card: card, needsIntegration: !alreadySatisfied),
        );
      }

      // Enforce Segregation of Duties: cards that never passed independent approval
      // cannot skip review via retry_integrate ([D-1802], [D-1810]).
      if (!card.isPostApprovalIntegrationEscalation) {
        return SyscallResult<({BoardCard card, bool needsIntegration})>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'INVALID_BOARD_TRANSITION',
            message:
                'Card "$cardId" in state "${card.state.wireValue}" has not passed independent approval and cannot use retry_integrate.',
            recoverable: true,
            details: <String, dynamic>{
              'cardId': cardId,
              'state': card.state.wireValue,
            },
          ),
        );
      }

      // Inspect workspace conflicts on disk before allowing recovery to `done`.
      var candidate = card;
      final jjDriver = jjDriverForCard(card);
      if (!card.workspaceArchived &&
          jjDriver != null &&
          card.workingChangeId.trim().isNotEmpty &&
          card.workspaceRoot.trim().isNotEmpty &&
          Directory(card.workspaceRoot).existsSync()) {
        final conflictRes = await jjDriver.inspectConflictsNonDestructive(
          rev: card.workingChangeId,
          repositoryPath: card.workspaceRoot,
          namespaceOverride: VfsNamespace(workspaceHostRoot: card.workspaceRoot),
        );
        if (!conflictRes.ok) {
          return SyscallResult<({BoardCard card, bool needsIntegration})>.failure(
            conflictRes.error!,
          );
        }
        final info = conflictRes.value!;
        final hasConflicts = info['hasConflicts'] == true;
        final files = List<String>.from(
          (info['files'] as List<dynamic>).cast<String>(),
        );
        final latestCommit = (info['commitId'] as String?)?.trim() ?? '';
        if (hasConflicts) {
          final updatedWithConflicts = card.copyWith(
            hasConflicts: true,
            conflictedFiles: files,
            commitId: latestCommit.isNotEmpty ? latestCommit : card.commitId,
            updatedAtUtc: clock().toUtc().toIso8601String(),
          );
          final saveRes = await store.save(updatedWithConflicts);
          if (saveRes.ok && saveRes.value != null) {
            _cards[cardId] = saveRes.value!;
          }
          return SyscallResult<({BoardCard card, bool needsIntegration})>.failure(
            SyscallError(
              code: SyscallErrorCode.econflict,
              reason: 'CARD_STILL_HAS_CONFLICTS',
              message:
                  'Card "$cardId" still has unresolved conflicts in its workspace: ${files.join(', ')}.',
              recoverable: true,
              details: <String, dynamic>{
                'cardId': cardId,
                'conflictedFiles': files,
              },
            ),
          );
        }

        candidate = candidate.copyWith(
          hasConflicts: false,
          conflictedFiles: const <String>[],
          commitId: latestCommit.isNotEmpty ? latestCommit : card.commitId,
        );
      } else {
        candidate = candidate.copyWith(
          hasConflicts: false,
          conflictedFiles: const <String>[],
        );
      }

      final evalRes = BoardStateMachine.evaluateTransition(
        card: candidate,
        toState: BoardCardState.done,
        actorType: actorType,
        actorPersonaId: actorId,
        comment: 'Recovered from integration escalation; retrying mainline integration.',
        nowUtc: clock(),
      );
      if (!evalRes.ok) {
        return SyscallResult<({BoardCard card, bool needsIntegration})>.failure(
          evalRes.error!,
        );
      }

      var recovered = evalRes.value!.card;
      if (recovered.integrationStatus == BoardIntegrationStatus.conflict ||
          recovered.integrationStatus == BoardIntegrationStatus.failed) {
        recovered = recovered.copyWith(
          integrationStatus: BoardIntegrationStatus.notIntegrated,
        );
      }
      final saveRes = await store.save(recovered);
      if (!saveRes.ok) {
        return SyscallResult<({BoardCard card, bool needsIntegration})>.failure(
          saveRes.error!,
        );
      }
      final saved = saveRes.value!;
      _cards[cardId] = saved;
      stateTransitions.add((card, saved));
      pendingEvents.add(
        BoardEvent(
          kind: BoardEventKind.cardTransitioned,
          cardId: cardId,
          card: saved,
          fromState: card.state,
          toState: saved.state,
          personaId: normalizeOptional(actorId) ?? saved.assigneePersonaId,
          contextId: 'card:$cardId',
          runPhase: 'task',
          timestampUtc: saved.updatedAtUtc,
          details: <String, dynamic>{
            'actorType': actorType.wireValue,
            'retryIntegrate': true,
          },
        ),
      );
      return SyscallResult<({BoardCard card, bool needsIntegration})>.success(
        (card: saved, needsIntegration: true),
      );
    });

    _emitAll(pendingEvents);
    for (final (prev, next) in stateTransitions) {
      _notifyStateChangeIfChanged(prev, next);
    }
    return result;
  }

  /// Rebases an unstarted root card onto the latest committed mainline base at execution
  /// start, then runs offline `dart pub get` outside `_cardMutex` if `pubspec.*` changed ([D-1813]).
  Future<SyscallResult<BoardCard>> catchUpUnstartedRootCardToMainline(
    String cardId, {
    String dartExecutable = 'dart',
    Map<String, String>? pubGetEnvironment,
  }) async {
    BoardEvent? pendingEvent;
    var shouldRunPubGet = false;
    String? wsRootForPubGet;

    final result = await _cardMutex.synchronized(() async {
      final card = _cards[cardId];
      if (card == null) {
        return SyscallResult<BoardCard>.failure(_cardNotFound(cardId));
      }
      if (card.workspaceArchived ||
          card.parentTaskId != null ||
          card.reworkCount != 0 ||
          card.implementedByPersonaIds.isNotEmpty ||
          card.workingChangeId.trim().isEmpty ||
          card.workspaceRoot.trim().isEmpty ||
          !Directory(p.join(card.workspaceRoot, '.jj')).existsSync()) {
        return SyscallResult<BoardCard>.success(card);
      }
      final jjDriver = jjDriverForCard(card);
      if (jjDriver == null) {
        return SyscallResult<BoardCard>.success(card);
      }

      final rebaseRes = await jjDriver.rebaseUnstartedCardToLatestMainline(
        workingChangeId: card.workingChangeId,
        currentBaseChangeId: card.baseChangeId,
        cardWorkspaceRoot: card.workspaceRoot,
      );
      if (!rebaseRes.ok) {
        return SyscallResult<BoardCard>.failure(rebaseRes.error!);
      }
      final r = rebaseRes.value!;
      if (!r.rebased) {
        return SyscallResult<BoardCard>.success(card);
      }

      final nowUtc = clock().toUtc().toIso8601String();
      final updated = card.copyWith(
        baseChangeId: r.baseChangeId,
        commitId: r.commitId.isNotEmpty ? r.commitId : card.commitId,
        lastSyncedOpId: r.opId.isNotEmpty ? r.opId : card.lastSyncedOpId,
        updatedAtUtc: nowUtc,
      );
      final saveRes = await store.save(updated);
      if (!saveRes.ok) {
        return SyscallResult<BoardCard>.failure(saveRes.error!);
      }
      final saved = saveRes.value!;
      _cards[cardId] = saved;
      shouldRunPubGet = r.pubspecChanged && resolvePubOffline;
      wsRootForPubGet = saved.workspaceRoot;
      pendingEvent = BoardEvent(
        kind: BoardEventKind.cardUpdated,
        cardId: cardId,
        card: saved,
        toState: saved.state,
        personaId: saved.assigneePersonaId,
        contextId: 'card:$cardId',
        runPhase: 'task',
        timestampUtc: nowUtc,
        details: <String, dynamic>{
          'rebasedToMainlineBase': r.baseChangeId,
          'pubspecChanged': r.pubspecChanged,
        },
      );
      return SyscallResult<BoardCard>.success(saved);
    });

    if (pendingEvent != null) {
      onEmitEvent(pendingEvent!);
    }
    if (result.ok && shouldRunPubGet && wsRootForPubGet != null) {
      await JjWorkspaceOps.runDartPubGetOfflineSafe(
        workspaceRoot: wsRootForPubGet!,
        dartExecutable: dartExecutable,
        environment: pubGetEnvironment,
      );
    }
    return result;
  }

  /// Reads and validates plan-squash membership & pre-conditions under a brief Level 1 lock ([D-1815]).
  Future<
      SyscallResult<
          ({
            String normPlanDir,
            List<BoardCard> planCards,
            List<String> planChangeIds,
            JjDriver jjDriver,
          })>> readPlanSquashInputs({
    String? planDir,
    String? cardId,
  }) {
    return _cardMutex.synchronized(() async {
      final String? normPlanDir;
      if (planDir != null && planDir.trim().isNotEmpty) {
        normPlanDir = AoDevCardHeader.normalizePlanDir(planDir);
        if (normPlanDir == null || !normPlanDir.startsWith('docs/plan_')) {
          return SyscallResult<
              ({
                String normPlanDir,
                List<BoardCard> planCards,
                List<String> planChangeIds,
                JjDriver jjDriver,
              })>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_PLAN_DIR',
              message: 'Invalid planDir "$planDir".',
              recoverable: true,
            ),
          );
        }
      } else if (cardId != null && cardId.trim().isNotEmpty) {
        final target = _cards[cardId.trim()];
        if (target == null) {
          return SyscallResult<
              ({
                String normPlanDir,
                List<BoardCard> planCards,
                List<String> planChangeIds,
                JjDriver jjDriver,
              })>.failure(_cardNotFound(cardId.trim()));
        }
        final header = target.parseAoDevHeader();
        if (header == null) {
          return SyscallResult<
              ({
                String normPlanDir,
                List<BoardCard> planCards,
                List<String> planChangeIds,
                JjDriver jjDriver,
              })>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'MISSING_PLAN_HEADER',
              message:
                  'Card "$cardId" does not carry a valid "Plan: <dir> | Kind: <kind>" header.',
              recoverable: true,
            ),
          );
        }
        normPlanDir = header.planDir;
      } else {
        return const SyscallResult<
            ({
              String normPlanDir,
              List<BoardCard> planCards,
              List<String> planChangeIds,
              JjDriver jjDriver,
            })>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message: 'Either planDir or cardId is required for board_plan_squash.',
            recoverable: true,
          ),
        );
      }

      final planCards = _cards.values
          .where((c) => c.parseAoDevHeader()?.planDir == normPlanDir)
          .toList(growable: false)
        ..sort(BoardCard.comparePriority);
      if (planCards.isEmpty) {
        return SyscallResult<
            ({
              String normPlanDir,
              List<BoardCard> planCards,
              List<String> planChangeIds,
              JjDriver jjDriver,
            })>.failure(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'PLAN_CARDS_NOT_FOUND',
            message: 'No board cards found for plan "$normPlanDir".',
            recoverable: true,
          ),
        );
      }

      for (final c in planCards) {
        final h = c.parseAoDevHeader();
        final finReady = h?.isAcceptance != true ||
            (c.finalizerCommitId != null &&
                c.finalizerCommitId!.trim().isNotEmpty);
        if (c.state != BoardCardState.done ||
            !c.integrationStatus.isSatisfiedForDependency ||
            !finReady) {
          return SyscallResult<
              ({
                String normPlanDir,
                List<BoardCard> planCards,
                List<String> planChangeIds,
                JjDriver jjDriver,
              })>.failure(
            SyscallError(
              code: SyscallErrorCode.econflict,
              reason: 'PLAN_NOT_FULLY_INTEGRATED',
              message:
                  'Cannot squash plan "$normPlanDir" because card "${c.cardId}" is not done, integrated, and finalized (state=${c.state.wireValue}, integrationStatus=${c.integrationStatus.wireValue}).',
              recoverable: true,
            ),
          );
        }
      }

      if (planCards.every(
        (c) => c.squashedCommitId != null && c.squashedCommitId!.trim().isNotEmpty,
      )) {
        return SyscallResult<
            ({
              String normPlanDir,
              List<BoardCard> planCards,
              List<String> planChangeIds,
              JjDriver jjDriver,
            })>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'PLAN_ALREADY_SQUASHED',
            message: 'Plan "$normPlanDir" has already been squashed.',
            recoverable: true,
          ),
        );
      }

      final driver = jjDriverForCard(planCards.first);
      if (driver == null) {
        return SyscallResult<
            ({
              String normPlanDir,
              List<BoardCard> planCards,
              List<String> planChangeIds,
              JjDriver jjDriver,
            })>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'NOT_A_JJ_REPO',
            message:
                'Target repository for plan "$normPlanDir" is unavailable.',
            recoverable: true,
          ),
        );
      }
      final expectedRepoKey =
          JjRepositoryIdentity.tryResolve(driver.workspaceHostRoot)
              .value
              ?.canonicalStoreKey;

      final planChangeIds = <String>[];
      final seenIds = <String>{};
      void addChangeId(String? raw) {
        if (raw == null) {
          return;
        }
        final trimmed = raw.trim();
        if (JjCliRunner.validJjChangeIdPattern.hasMatch(trimmed) &&
            seenIds.add(trimmed)) {
          planChangeIds.add(trimmed);
        }
      }

      for (final c in planCards) {
        final cRepoKey = JjRepositoryIdentity.tryResolve(c.targetWorkspaceDir)
            .value
            ?.canonicalStoreKey;
        if (expectedRepoKey != null &&
            cRepoKey != null &&
            cRepoKey != expectedRepoKey) {
          return SyscallResult<
              ({
                String normPlanDir,
                List<BoardCard> planCards,
                List<String> planChangeIds,
                JjDriver jjDriver,
              })>.failure(
            SyscallError(
              code: SyscallErrorCode.econflict,
              reason: 'PLAN_SQUASH_UNSAFE_RANGE',
              message:
                  'Plan "$normPlanDir" spans multiple repositories and cannot be squashed as one commit.',
              recoverable: true,
            ),
          );
        }
        if (c.integrationStatus == BoardIntegrationStatus.integrated) {
          addChangeId(c.workingChangeId);
        }
        addChangeId(c.integrationMergeChangeId);
        addChangeId(c.finalizerChangeId);
      }

      return SyscallResult<
          ({
            String normPlanDir,
            List<BoardCard> planCards,
            List<String> planChangeIds,
            JjDriver jjDriver,
          })>.success(
        (
          normPlanDir: normPlanDir,
          planCards: List<BoardCard>.unmodifiable(planCards),
          planChangeIds: List<String>.unmodifiable(planChangeIds),
          jjDriver: driver,
        ),
      );
    });
  }

  /// Persists `squashedChangeId` / `squashedCommitId` onto all cards of [planCardIds]
  /// under `_cardMutex` and emits [BoardEventKind.planSquashed] after unlock ([D-1815]).
  Future<SyscallResult<List<BoardCard>>> recordPlanSquashed({
    required String normPlanDir,
    required List<String> planCardIds,
    required PlanSquashResult squashResult,
  }) async {
    final pendingEvents = <BoardEvent>[];
    final result = await _cardMutex.synchronized(() async {
      final nowUtc = clock().toUtc().toIso8601String();
      final updatedCards = <BoardCard>[];
      for (final id in planCardIds) {
        final card = _cards[id];
        if (card == null) {
          continue;
        }
        final updated = card
            .copyWith(
              squashedChangeId: squashResult.squashedChangeId,
              squashedCommitId: squashResult.squashedCommitId,
              integratedCommitId: squashResult.squashedCommitId,
              commitId: squashResult.squashedCommitId,
              integrationOpId: squashResult.opId,
              updatedAtUtc: nowUtc,
            )
            .withAppendedDiscussion(
              BoardDiscussionEntry(
                timestampUtc: nowUtc,
                actorType: BoardActorType.system.wireValue,
                actorId: 'board_plan_squash',
                eventKind: BoardDiscussionEntry.eventKindPlanSquashed,
                fromState: card.state.wireValue,
                toState: card.state.wireValue,
                message:
                    'Plan squashed into 1 commit: squashedChangeId=${squashResult.squashedChangeId}, squashedCommitId=${squashResult.squashedCommitId}.',
              ),
              updatedAtUtc: nowUtc,
            );
        final saveRes = await store.save(updated);
        if (!saveRes.ok) {
          return SyscallResult<List<BoardCard>>.failure(saveRes.error!);
        }
        final saved = saveRes.value!;
        _cards[id] = saved;
        updatedCards.add(saved);
      }

      final primaryCardId =
          updatedCards.isNotEmpty ? updatedCards.last.cardId : '';
      pendingEvents.add(
        BoardEvent(
          kind: BoardEventKind.planSquashed,
          cardId: primaryCardId,
          card: updatedCards.isNotEmpty ? updatedCards.last : null,
          toState: BoardCardState.done,
          timestampUtc: nowUtc,
          details: <String, dynamic>{
            'planDir': normPlanDir,
            'squashedChangeId': squashResult.squashedChangeId,
            'squashedCommitId': squashResult.squashedCommitId,
            'squashedCardIds':
                updatedCards.map((c) => c.cardId).toList(growable: false),
            'opId': squashResult.opId,
          },
        ),
      );
      return SyscallResult<List<BoardCard>>.success(
        List<BoardCard>.unmodifiable(updatedCards),
      );
    });

    _emitAll(pendingEvents);
    return result;
  }

  /// Updates the [CardBudget] limits for [cardId] and persists atomically ([D-908], [D-912]).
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
      final updatedCard = card.copyWith(
        budget: nextBudget,
        updatedAtUtc: clock().toUtc().toIso8601String(),
      );
      final saveRes = await store.save(updatedCard);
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
  }) async {
    BoardEvent? pendingEvent;
    BoardCard? prevCardForHook;
    BoardCard? nextCardForHook;
    final result = await _cardMutex.synchronized(() async {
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
      var updatedCard = current.copyWith(
        budget: nextBudget,
        updatedAtUtc: nowUtc,
      );

      BoardCardState? prevStateForEvent;
      if (quotaExceededError != null) {
        prevStateForEvent = current.state;
        final effectiveSessionKey = normalizeOptional(sessionKey) ??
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
        updatedCard = updatedCard
            .copyWith(
              state: BoardCardState.needsInput,
              pendingInput: prompt,
            )
            .withAppendedDiscussion(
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

      final saveRes = await store.save(updatedCard);
      if (!saveRes.ok) {
        return SyscallResult<BoardCard>.failure(saveRes.error!);
      }
      final saved = saveRes.value!;
      _cards[cardId] = saved;
      prevCardForHook = current;
      nextCardForHook = saved;

      if (quotaExceededError != null) {
        pendingEvent = BoardEvent(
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
        );
      }
      return SyscallResult<BoardCard>.success(saved);
    });

    if (pendingEvent != null) {
      onEmitEvent(pendingEvent!);
    }
    _notifyStateChangeIfChanged(prevCardForHook, nextCardForHook);
    return result;
  }

  /// Brief Level 1 lock transitioning `ready -> in_progress` for auto-dispatch and returning
  /// the latest card if it is runnable (`in_progress`).
  Future<BoardCard?> markCardInProgressForDispatch(String cardId) async {
    BoardEvent? pendingEvent;
    BoardCard? prevCardForHook;
    BoardCard? nextCardForHook;
    final result = await _cardMutex.synchronized(() async {
      final card = _cards[cardId];
      if (card == null) {
        return null;
      }
      if (card.state == BoardCardState.ready) {
        if (unmetDependencyCardIdsLocked(card).isNotEmpty) {
          return null;
        }
        final nowUtc = clock().toUtc().toIso8601String();
        final updatedCard = card
            .copyWith(
              state: BoardCardState.inProgress,
              updatedAtUtc: nowUtc,
            )
            .withAppendedDiscussion(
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
        final saveRes = await store.save(updatedCard);
        if (saveRes.ok && saveRes.value != null) {
          _cards[cardId] = saveRes.value!;
          prevCardForHook = card;
          nextCardForHook = saveRes.value!;
          pendingEvent = BoardEvent(
            kind: BoardEventKind.cardTransitioned,
            cardId: cardId,
            card: saveRes.value!,
            fromState: BoardCardState.ready,
            toState: BoardCardState.inProgress,
            personaId: saveRes.value!.assigneePersonaId,
            contextId: 'card:$cardId',
            runPhase: 'task',
            timestampUtc: nowUtc,
          );
        }
      }
      final latest = _cards[cardId];
      if (latest != null && latest.state == BoardCardState.inProgress) {
        return latest;
      }
      return null;
    });

    if (pendingEvent != null) {
      onEmitEvent(pendingEvent!);
    }
    _notifyStateChangeIfChanged(prevCardForHook, nextCardForHook);
    return result;
  }

  /// Brief Level 1 lock recording detected workspace merge conflicts on [cardId].
  Future<void> markCardConflict({
    required String cardId,
    required String latestCommitId,
    required List<String> conflictedFiles,
    required String personaId,
    required String contextId,
  }) async {
    BoardEvent? pendingEvent;
    BoardCard? prevCardForHook;
    BoardCard? nextCardForHook;
    await _cardMutex.synchronized(() async {
      final card = _cards[cardId];
      if (card == null) {
        return;
      }
      final prev = card.state;
      final nowUtc = clock().toUtc().toIso8601String();
      final updatedCard = card
          .copyWith(
            commitId: latestCommitId,
            hasConflicts: true,
            conflictedFiles: conflictedFiles,
            state: BoardCardState.conflict,
            updatedAtUtc: nowUtc,
          )
          .withAppendedDiscussion(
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
      final saveRes = await store.save(updatedCard);
      if (saveRes.ok && saveRes.value != null) {
        _cards[cardId] = saveRes.value!;
        prevCardForHook = card;
        nextCardForHook = saveRes.value!;
        pendingEvent = BoardEvent(
          kind: BoardEventKind.cardTransitioned,
          cardId: cardId,
          card: saveRes.value!,
          fromState: prev,
          toState: BoardCardState.conflict,
          personaId: personaId,
          contextId: contextId,
          runPhase: 'task',
          timestampUtc: nowUtc,
        );
      }
    });

    if (pendingEvent != null) {
      onEmitEvent(pendingEvent!);
    }
    _notifyStateChangeIfChanged(prevCardForHook, nextCardForHook);
  }

  /// Brief Level 1 lock updating [cardId]'s clean commit ID after implementation completion.
  Future<void> updateCardCommitClean({
    required String cardId,
    required String latestCommitId,
  }) {
    return _cardMutex.synchronized(() async {
      final card = _cards[cardId];
      if (card == null) {
        return;
      }
      final updatedCard = card.copyWith(
        commitId: latestCommitId,
        hasConflicts: false,
        conflictedFiles: const <String>[],
        updatedAtUtc: clock().toUtc().toIso8601String(),
      );
      final saveRes = await store.save(updatedCard);
      if (saveRes.ok && saveRes.value != null) {
        _cards[cardId] = saveRes.value!;
      }
    });
  }

  /// Brief Level 1 lock recording a fatal run failure on [cardId].
  Future<void> recordRunFailure({
    required String cardId,
    required String personaId,
    required String contextId,
    required SyscallError error,
  }) async {
    BoardCard? finalCard;
    BoardCard? prevCardForHook;
    BoardCard? nextCardForHook;
    await _cardMutex.synchronized(() async {
      final card = _cards[cardId];
      if (card == null) {
        return;
      }
      final prev = card.state;
      final nowUtc = clock().toUtc().toIso8601String();
      final updatedCard = card
          .copyWith(
            state: BoardCardState.failed,
            diagnosticReason: '${error.code.codeName}: ${error.reason}',
            updatedAtUtc: nowUtc,
          )
          .withAppendedDiscussion(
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
      final saveRes = await store.save(updatedCard);
      if (saveRes.ok && saveRes.value != null) {
        _cards[cardId] = saveRes.value!;
        prevCardForHook = card;
        nextCardForHook = saveRes.value!;
      }
      finalCard = _cards[cardId];
    });
    onEmitEvent(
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
    _notifyStateChangeIfChanged(prevCardForHook, nextCardForHook);
  }

  /// Cleans up all registered workspaces in reverse insertion order (used by ephemeral
  /// Mode A `StackedTaskManager` instances when `persistWorkspacesOnDispose == false`).
  Future<void> disposeWorkspaces() {
    return _cardMutex.synchronized(() async {
      final reversedCards = _cards.values.toList(growable: false).reversed;
      for (final card in reversedCards) {
        if (card.workspaceArchived || card.workspaceRoot.trim().isEmpty) {
          continue;
        }
        final driver = _jjDriverForCardOrPrimary(card);
        await driver.removeTaskWorkspace(
          workspaceName: card.workspaceName,
          workspaceRoot: card.workspaceRoot,
          workingChangeId: card.workingChangeId,
          abandonChange: false,
        );
      }
    });
  }

  Future<void> dispose() async {
    if (persistWorkspacesOnDispose) {
      return;
    }
    await disposeWorkspaces();
  }

  void _emitAll(List<BoardEvent> events) {
    for (final event in events) {
      onEmitEvent(event);
    }
  }

  void _notifyStateChangeIfChanged(BoardCard? previous, BoardCard? updated) {
    if (previous != null &&
        updated != null &&
        previous.state != updated.state) {
      onCardStateChanged?.call(previous, updated);
    }
  }

  void _putCard(BoardCard card, {bool indexParentEdge = true}) {
    final existed = _cards.containsKey(card.cardId);
    _cards[card.cardId] = card;
    if (!existed && indexParentEdge && card.parentTaskId != null) {
      final children = _childrenByParent[card.parentTaskId!] ??= <String>[];
      if (!children.contains(card.cardId)) {
        children.add(card.cardId);
      }
    }
  }

  void _removeCardFromIndex(String cardId) {
    final removed = _cards.remove(cardId);
    _childrenByParent.remove(cardId);
    _activePidByTaskId.remove(cardId);
    if (removed != null && removed.parentTaskId != null) {
      _childrenByParent[removed.parentTaskId!]?.remove(cardId);
    }
  }

  void _clearIndex() {
    _cards.clear();
    _childrenByParent.clear();
    _activePidByTaskId.clear();
  }

  bool _wouldCreateCycle(String candidateId, String parentId) {
    String? cursor = parentId;
    final visited = <String>{};
    while (cursor != null) {
      if (cursor == candidateId) {
        return true;
      }
      if (!visited.add(cursor)) {
        return true;
      }
      cursor = _cards[cursor]?.parentTaskId;
    }
    return false;
  }

  static SyscallResult<List<String>> _normalizeDependencyIds(
    Iterable<String> rawIds,
  ) {
    final result = <String>[];
    final seen = <String>{};
    for (final raw in rawIds) {
      final trimmed = raw.trim();
      final err = BoardCard.validateCardId(trimmed);
      if (err != null) {
        return SyscallResult<List<String>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_DEPENDENCY_CARD_ID',
            message:
                'Invalid dependency cardId "$raw": must match [a-zA-Z0-9_-]{1,48}.',
            recoverable: true,
          ),
        );
      }
      if (seen.add(trimmed)) {
        result.add(trimmed);
      }
    }
    return SyscallResult<List<String>>.success(result);
  }

  /// 3-color DFS (`0` unvisited / `1` visiting / `2` visited) cycle detector ([D-1811]).
  static SyscallError? _detectDependencyCycle({
    required Map<String, List<String>> adjacency,
    required Iterable<String> rootIds,
  }) {
    final color = <String, int>{};
    final stack = <String>[];

    SyscallError? dfs(String node) {
      color[node] = 1;
      stack.add(node);
      final neighbors = adjacency[node] ?? const <String>[];
      for (final next in neighbors) {
        final c = color[next] ?? 0;
        if (c == 1) {
          final startIdx = stack.indexOf(next);
          final cyclePath = <String>[
            ...(startIdx >= 0 ? stack.sublist(startIdx) : stack),
            next,
          ];
          return SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'DEPENDENCY_CYCLE_DETECTED',
            message:
                'Dependency cycle detected: ${cyclePath.join(' -> ')}.',
            recoverable: true,
            details: <String, dynamic>{'cyclePath': cyclePath},
          );
        }
        if (c == 0) {
          final err = dfs(next);
          if (err != null) {
            return err;
          }
        }
      }
      stack.removeLast();
      color[node] = 2;
      return null;
    }

    for (final id in rootIds) {
      if ((color[id] ?? 0) == 0) {
        final err = dfs(id);
        if (err != null) {
          return err;
        }
      }
    }
    return null;
  }

  BoardCard? _applyCascadeMetaToCard({
    required BoardCard card,
    required StackedCascadeTaskResult meta,
    String? opId,
    required String nowUtc,
    bool forceUpdate = false,
    bool clearCascadeDiagnostic = false,
  }) {
    final nextCommitId =
        meta.commitId.isNotEmpty ? meta.commitId : card.commitId;
    final nextOpId =
        (opId != null && opId.isNotEmpty) ? opId : card.lastSyncedOpId;
    final BoardCardState nextState;
    if (meta.hasConflicts) {
      nextState = BoardCardState.conflict;
    } else if (card.state == BoardCardState.conflict &&
        !card.isPostApprovalIntegrationEscalation) {
      nextState = BoardCardState.backlog;
    } else {
      nextState = card.state;
    }

    final shouldClearDiag = clearCascadeDiagnostic &&
        card.diagnosticReason?.startsWith('CASCADE_') == true;
    final changed = forceUpdate ||
        nextCommitId != card.commitId ||
        meta.hasConflicts != card.hasConflicts ||
        !_stringListsEqual(meta.conflictedFiles, card.conflictedFiles) ||
        nextOpId != card.lastSyncedOpId ||
        nextState != card.state ||
        shouldClearDiag;
    if (!changed) {
      return null;
    }
    return card.copyWith(
      commitId: nextCommitId,
      hasConflicts: meta.hasConflicts,
      conflictedFiles: List<String>.from(meta.conflictedFiles),
      lastSyncedOpId: nextOpId,
      state: nextState,
      diagnosticReason: shouldClearDiag ? null : card.diagnosticReason,
      updatedAtUtc: nowUtc,
    );
  }

  StackedCascadeTaskResult _cardToCascadeResult(BoardCard card) {
    return StackedCascadeTaskResult(
      taskId: card.cardId,
      workingChangeId: card.workingChangeId,
      commitId: card.commitId,
      hasConflicts: card.hasConflicts,
      conflictedFiles: List<String>.from(card.conflictedFiles),
      state: card.state.toStackedTaskState().wireValue,
    );
  }

  static BoardCardState _resolveBoardStateFromLegacy(
    BoardCardState existing,
    StackedTaskState targetLegacy,
  ) {
    final projectedExisting = existing.toStackedTaskState();
    return targetLegacy != projectedExisting
        ? BoardCardState.fromStackedTaskState(targetLegacy)
        : existing;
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
    );
  }

  SyscallError? _checkNoDescendants(String cardId) {
    final childIds = <String>{
      ...?_childrenByParent[cardId],
      for (final c in _cards.values)
        if (c.parentTaskId == cardId) c.cardId,
    };
    if (childIds.isNotEmpty) {
      return SyscallError(
        code: SyscallErrorCode.econflict,
        reason: 'TASK_HAS_DESCENDANTS',
        message:
            'Cannot remove card "$cardId" while child cards exist: ${childIds.join(', ')}.',
        recoverable: true,
      );
    }
    return null;
  }

  void _absorbCardSeq(String cardId) {
    final cardMatch = RegExp(r'^card_(\d+)$').firstMatch(cardId);
    if (cardMatch != null) {
      final n = int.tryParse(cardMatch.group(1)!);
      if (n != null && n > _cardSeq) {
        _cardSeq = n;
      }
    }
    final taskMatch = RegExp(r'^task_(\d+)$').firstMatch(cardId);
    if (taskMatch != null) {
      final n = int.tryParse(taskMatch.group(1)!);
      if (n != null && n > _taskSeq) {
        _taskSeq = n;
      }
    }
  }

  static SyscallError _cardNotFound(String cardId) => SyscallError(
        code: SyscallErrorCode.enoent,
        reason: 'CARD_NOT_FOUND',
        message: 'Board card "$cardId" was not found.',
        recoverable: true,
      );

  static SyscallError _taskNotFound(String taskId) => SyscallError(
        code: SyscallErrorCode.enoent,
        reason: 'TASK_NOT_FOUND',
        message: 'Task "$taskId" was not found.',
        recoverable: true,
      );

  static String? normalizeOptional(String? raw) {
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
