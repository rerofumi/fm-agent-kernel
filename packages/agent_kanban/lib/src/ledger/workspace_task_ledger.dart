import '../core_deps.dart';
import '../domain/board_card.dart';
import '../domain/stacked_task.dart';
import '../integration/card_mainline_integration_service.dart';
import '../integration/plan_squash_service.dart';
import '../integration/plan_status_mainline_finalizer.dart';
import '../jj/jj_plan_squash_ops.dart';
import '../jj/kanban_workspace_paths.dart';
import '../store/board_card_store.dart';
import 'board_dag_inspector.dart';
import 'board_events.dart';
import 'board_ledger_models.dart';
import 'board_restore_reconciler.dart';
import 'card_crud_service.dart';
import 'card_deletion_archive_service.dart';
import 'card_governance_service.dart';
import 'card_validation_policy.dart';
import 'ledger_state_store.dart';
import 'stacked_cascade_service.dart';
import 'stacked_task_manager.dart';

export 'board_events.dart';
export 'board_ledger_models.dart';
export 'card_validation_policy.dart';
export 'in_memory_board_card_store.dart';

/// Single Source of Truth (SSOT) workspace task & Kanban card DAG ledger ([D-905], [D-906], [D-1323], [D-1914]).
///
/// Thin Facade delegating all operations to [LedgerStateStore] (`[D-1913]`) and
/// the 9 single-responsibility services (`[D-1914]`):
/// - [BoardDagInspector]
/// - [CardCrudService]
/// - [BoardRestoreReconciler]
/// - [StackedCascadeService]
/// - [CardGovernanceService]
/// - [CardDeletionArchiveService]
/// - [CardMainlineIntegrationService]
/// - [PlanSquashService]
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
  }) {
    _stateStore = LedgerStateStore(
      agentHomeDir: agentHomeDir,
      initialDefaultTargetWorkspaceDir: defaultTargetWorkspaceDir,
      store: store,
      repoLockRegistry: repoLockRegistry,
      jjExecutable: jjExecutable,
      clock: clock,
      onEmitEvent: onEmitEvent,
      onCardStateChangedProvider: () => onCardStateChanged,
      isCardActiveProbeProvider: () => isCardActiveProbe,
      resolvePubOffline: resolvePubOffline,
      persistWorkspacesOnDispose: persistWorkspacesOnDispose,
      autoIntegrateOnDone: autoIntegrateOnDone,
      autoArchiveOnIntegrated: autoArchiveOnIntegrated,
      primaryJjDriver: primaryJjDriver,
    );
    _dagInspector = BoardDagInspector(_stateStore);
    _stackedCascadeService = StackedCascadeService(
      stateStore: _stateStore,
      dagInspector: _dagInspector,
    );
    _deletionArchiveService = CardDeletionArchiveService(
      stateStore: _stateStore,
      dagInspector: _dagInspector,
    );
    _crudService = CardCrudService(
      stateStore: _stateStore,
      dagInspector: _dagInspector,
      stackedCascadeService: _stackedCascadeService,
      deletionArchiveService: _deletionArchiveService,
    );
    _restoreReconciler = BoardRestoreReconciler(
      stateStore: _stateStore,
      deletionArchiveService: _deletionArchiveService,
    );
    _governanceService = CardGovernanceService(
      stateStore: _stateStore,
      dagInspector: _dagInspector,
    );
    _mainlineIntegrationService = CardMainlineIntegrationService(
      stateStore: _stateStore,
      dagInspector: _dagInspector,
      stackedCascadeService: _stackedCascadeService,
      deletionArchiveService: _deletionArchiveService,
    );
    _planSquashService = PlanSquashService(
      stateStore: _stateStore,
    );
  }

  /// Sentinel distinguishing omitted optional nullable parameters from explicit `null` clearing.
  static const Object unset = CardMutationValidator.unset;

  /// Trims [raw] and returns `null` when empty or `null`.
  static String? normalizeOptional(String? raw) =>
      CardMutationValidator.normalizeOptional(raw);

  final String? agentHomeDir;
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

  late final LedgerStateStore _stateStore;
  late final BoardDagInspector _dagInspector;
  late final StackedCascadeService _stackedCascadeService;
  late final CardDeletionArchiveService _deletionArchiveService;
  late final CardCrudService _crudService;
  late final BoardRestoreReconciler _restoreReconciler;
  late final CardGovernanceService _governanceService;
  late final CardMainlineIntegrationService _mainlineIntegrationService;
  late final PlanSquashService _planSquashService;

  /// Plan squash service backed by this ledger's state store ([D-2013]).
  PlanSquashService get planSquashService => _planSquashService;

  /// Thin `sys_task_stack` / `stack_*` facade backed directly by this single ledger ([D-1323]).
  late final StackedTaskManager stackedTaskManager = StackedTaskManager(
    jjDriver: _stateStore.primaryJjDriver,
    ledger: this,
    persistWorkspacesOnDispose: persistWorkspacesOnDispose,
  );

  // ---------------------------------------------------------------------------
  // Public Getters (7)
  // ---------------------------------------------------------------------------

  /// Current default target repository directory for newly created cards ([D-1409]).
  String get defaultTargetWorkspaceDir => _stateStore.defaultTargetWorkspaceDir;

  /// Whether [restoreAndReconcile] has completed at least once.
  bool get isRestored => _stateStore.isRestored;

  /// Primary [JjDriver] bound to [defaultTargetWorkspaceDir].
  JjDriver get primaryJjDriver => _stateStore.primaryJjDriver;

  /// Unmodifiable snapshot of all in-memory cards.
  List<BoardCard> get cards => _stateStore.cards;

  /// Top-level cards with no [BoardCard.parentTaskId].
  List<BoardCard> get rootCards => _stateStore.rootCards;

  /// All registered cards projected as [StackedTaskNode]s in insertion order.
  List<StackedTaskNode> get allTaskNodes => _stackedCascadeService.allTaskNodes;

  /// All root cards projected as [StackedTaskNode]s.
  List<StackedTaskNode> get rootTaskNodes =>
      _stackedCascadeService.rootTaskNodes;

  // ---------------------------------------------------------------------------
  // Public Synchronous Methods (14)
  // ---------------------------------------------------------------------------

  /// Looks up a card in memory by [cardId].
  BoardCard? getCard(String cardId) => _stateStore.getCard(cardId);

  /// Looks up a card by its current `jj` [workingChangeId].
  BoardCard? findCardByWorkingChangeId(String changeId) =>
      _stateStore.findCardByWorkingChangeId(changeId);

  /// Projects [card] into a [StackedTaskNode] snapshot preserving transient `activePid`.
  StackedTaskNode toTaskNode(BoardCard card) =>
      _stackedCascadeService.toTaskNode(card);

  /// Projects the card identified by [taskId] to a [StackedTaskNode], or `null` if absent.
  StackedTaskNode? getTaskNode(String taskId) =>
      _stackedCascadeService.getTaskNode(taskId);

  /// Direct child cards of [parentCardId].
  List<BoardCard> childrenOf(String parentCardId) =>
      _dagInspector.childrenOf(parentCardId);

  /// Returns `true` when [cardId] has any direct children in the DAG.
  bool hasDescendants(String cardId) => _dagInspector.hasDescendants(cardId);

  /// Returns `true` when [cardId] has any descendant whose isolated workspace
  /// is still unarchived (or whose state is not yet `done`) ([D-1816]).
  bool hasUnarchivedDescendantsLocked(String cardId) =>
      _dagInspector.hasUnarchivedDescendantsLocked(cardId);

  /// Returns whether [dep] has satisfied all completion & mainline integration
  /// criteria required before downstream dependent cards may start ([D-1812]).
  bool isDependencySatisfiedLocked(BoardCard dep) =>
      _dagInspector.isDependencySatisfiedLocked(dep);

  /// Returns unmet dependency card IDs for [cardId] in deterministic order ([D-1812]).
  List<String> unmetDependencyCardIds(String cardId) =>
      _dagInspector.unmetDependencyCardIds(cardId);

  /// Returns unmet dependency card IDs for [card] ([D-1812]).
  List<String> unmetDependencyCardIdsLocked(BoardCard card) =>
      _dagInspector.unmetDependencyCardIdsLocked(card);

  /// Returns all descendant cards of [rootCardId] in BFS topological order.
  List<BoardCard> descendantsInTopologicalOrder(String rootCardId) =>
      _dagInspector.descendantsInTopologicalOrder(rootCardId);

  /// Returns the cached [JjDriver] for [identity], sharing [repoLockRegistry]'s mutex.
  JjDriver jjDriverForRepo(JjRepositoryIdentity identity) =>
      _stateStore.jjDriverForRepo(identity);

  /// Resolves the [JjDriver] backing [card.targetWorkspaceDir], or `null` if unavailable.
  JjDriver? jjDriverForCard(BoardCard card) =>
      _stateStore.jjDriverForCard(card);

  /// Clears transient `activePid` for [taskId] without modifying card state.
  void clearActivePid(String taskId) =>
      _stackedCascadeService.clearActivePid(taskId);

  // ---------------------------------------------------------------------------
  // Public Asynchronous Methods (44)
  // ---------------------------------------------------------------------------

  Future<SyscallResult<String>> updateDefaultTargetWorkspaceDir(
    String newDir,
  ) =>
      _crudService.updateDefaultTargetWorkspaceDir(newDir);

  Future<SyscallResult<JjAuditInfo>> syncWorkingCopyAndCascadeForPcb(
    ProcessControlBlock pcb,
    JjDriver jjDriver,
  ) =>
      _stackedCascadeService.syncWorkingCopyAndCascadeForPcb(pcb, jjDriver);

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
  }) =>
      _crudService.createCard(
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
  }) =>
      _crudService.createTaskOrCard(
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
        reasoningEffortFieldName: reasoningEffortFieldName,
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
        allocationMode: allocationMode,
        dartExecutable: dartExecutable,
        pubGetEnvironment: pubGetEnvironment,
      );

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
  }) =>
      _crudService.updateCard(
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
        unsetSentinel: unset,
      );

  Future<SyscallResult<List<BoardCard>>> reorderCards({
    List<String>? orderedCardIds,
    String? cardId,
    String? position,
    int? targetIndex,
    BoardColumnKind? scopeColumn,
    String? targetWorkspaceDirFilter,
  }) =>
      _crudService.reorderCards(
        orderedCardIds: orderedCardIds,
        cardId: cardId,
        position: position,
        targetIndex: targetIndex,
        scopeColumn: scopeColumn,
        targetWorkspaceDirFilter: targetWorkspaceDirFilter,
      );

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
  }) =>
      _crudService.batchCreateCards(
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

  Future<List<BoardCard>> restoreAndReconcile({
    void Function(String filePath, String error)? onCorruptedFile,
  }) =>
      _restoreReconciler.restoreAndReconcile(onCorruptedFile: onCorruptedFile);

  Future<SyscallResult<List<StackedTaskNode>>> listTasksRefreshed() =>
      _stackedCascadeService.listTasksRefreshed();

  Future<SyscallResult<({StackedTaskNode task, String diff})>> focusTask({
    required String taskId,
    String? state,
    String? model,
    String? reasoningEffort,
    bool hasReasoningEffort = false,
  }) =>
      _stackedCascadeService.focusTask(
        taskId: taskId,
        state: state,
        model: model,
        reasoningEffort: reasoningEffort,
        hasReasoningEffort: hasReasoningEffort,
      );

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
  }) =>
      _stackedCascadeService.updateTaskMetadata(
        taskId: taskId,
        title: title,
        description: description,
        assignedModel: assignedModel,
        hasReasoningEffort: hasReasoningEffort,
        assignedReasoningEffort: assignedReasoningEffort,
        stackedState: stackedState,
        explicitBoardState: explicitBoardState,
        workingChangeId: workingChangeId,
        activePid: activePid,
        clearActivePid: clearActivePid,
        actorPersonaId: actorPersonaId,
        isMutatingEdit: isMutatingEdit,
      );

  Future<SyscallResult<StackedTaskNode>> beginBoundTaskTurn({
    required String taskId,
    required Pid activePid,
  }) =>
      _stackedCascadeService.beginBoundTaskTurn(
        taskId: taskId,
        activePid: activePid,
      );

  Future<SyscallResult<StackedTaskNode>> finishBoundTaskTurn({
    required String taskId,
    BoardCardState? nextBoardState,
    String? actorPersonaId,
  }) =>
      _stackedCascadeService.finishBoundTaskTurn(
        taskId: taskId,
        nextBoardState: nextBoardState,
        actorPersonaId: actorPersonaId,
      );

  Future<SyscallResult<TaskCascadeOutcome>> squashTaskAndCascade({
    required String taskId,
    String? message,
  }) =>
      _stackedCascadeService.squashTaskAndCascade(
        taskId: taskId,
        message: message,
      );

  Future<SyscallResult<TaskCascadeOutcome>> editTaskFileAndCascade({
    required String taskId,
    required String relativePath,
    required String content,
    String? expectedSha256,
    String? actorPersonaId,
  }) =>
      _stackedCascadeService.editTaskFileAndCascade(
        taskId: taskId,
        relativePath: relativePath,
        content: content,
        expectedSha256: expectedSha256,
        actorPersonaId: actorPersonaId,
      );

  Future<SyscallResult<TaskCascadeOutcome>> integrateWorkers({
    required String taskId,
    required List<String> workerChangeIds,
    bool abandonWorkerChanges = true,
    String? actorPersonaId,
  }) =>
      _stackedCascadeService.integrateWorkers(
        taskId: taskId,
        workerChangeIds: workerChangeIds,
        abandonWorkerChanges: abandonWorkerChanges,
        actorPersonaId: actorPersonaId,
      );

  Future<SyscallResult<BoardCascadeResult>> syncCardAndCascade(
    String cardId,
  ) =>
      _stackedCascadeService.syncCardAndCascade(cardId);

  Future<
      SyscallResult<
          ({
            List<StackedTaskNode> tasks,
            List<StackedCascadeTaskResult> cascaded,
            String opId,
          })>> syncAndCascade({String? taskId}) =>
      _stackedCascadeService.syncAndCascade(taskId: taskId);

  Future<SyscallResult<BoardCard>> recordImplementer(
    String cardId,
    String personaId,
  ) =>
      _governanceService.recordImplementer(cardId, personaId);

  Future<SyscallResult<BoardTransitionOutcome>> transitionCard({
    required String cardId,
    required BoardCardState toState,
    BoardActorType actorType = BoardActorType.human,
    String? actorPersonaId,
    String? comment,
    bool isReplanBlocker = false,
    PendingInputPrompt? pendingInput,
    bool refreshConflictsBeforeDone = true,
  }) =>
      _governanceService.transitionCard(
        cardId: cardId,
        toState: toState,
        actorType: actorType,
        actorPersonaId: actorPersonaId,
        comment: comment,
        isReplanBlocker: isReplanBlocker,
        pendingInput: pendingInput,
        refreshConflictsBeforeDone: refreshConflictsBeforeDone,
      );

  Future<SyscallResult<PreparedCardAnswer>> prepareAnswerCardInput({
    required String cardId,
    required String trimmedAnswer,
    required String trimmedOption,
    CardBudget? updatedBudget,
    String eventKind = 'answered',
  }) =>
      _governanceService.prepareAnswerCardInput(
        cardId: cardId,
        trimmedAnswer: trimmedAnswer,
        trimmedOption: trimmedOption,
        updatedBudget: updatedBudget,
        eventKind: eventKind,
      );

  Future<SyscallResult<BoardCard>> pauseCardAtStepLimit({
    required String cardId,
    required String personaId,
    required String sessionKey,
    SyscallError? stepLimitError,
  }) =>
      _governanceService.pauseCardAtStepLimit(
        cardId: cardId,
        personaId: personaId,
        sessionKey: sessionKey,
        stepLimitError: stepLimitError,
      );

  Future<SyscallResult<BoardCard>> recordReviewFallbackNote({
    required String cardId,
    required String reviewerPersonaId,
    required String message,
    required String eventKind,
    required String diagnosticReason,
  }) =>
      _governanceService.recordReviewFallbackNote(
        cardId: cardId,
        reviewerPersonaId: reviewerPersonaId,
        message: message,
        eventKind: eventKind,
        diagnosticReason: diagnosticReason,
      );

  Future<SyscallResult<BoardCard>> prepareTriggerCardReview({
    required String cardId,
    required String reviewerPersonaId,
  }) =>
      _governanceService.prepareTriggerCardReview(
        cardId: cardId,
        reviewerPersonaId: reviewerPersonaId,
      );

  Future<SyscallResult<bool>> deleteCard(
    String cardId, {
    bool abandonChange = false,
    bool force = false,
  }) =>
      _deletionArchiveService.deleteCard(
        cardId,
        abandonChange: abandonChange,
        force: force,
      );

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
  }) =>
      _deletionArchiveService.deleteCardWithCascade(
        cardId,
        abandonChange: abandonChange,
        force: force,
      );

  Future<SyscallResult<BoardBatchDeleteResult>> batchDeleteCards({
    List<String>? cardIds,
    List<BoardCardState>? states,
    bool abandonChange = true,
    bool force = false,
  }) =>
      _deletionArchiveService.batchDeleteCards(
        cardIds: cardIds,
        states: states,
        abandonChange: abandonChange,
        force: force,
      );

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
  }) =>
      _deletionArchiveService.deleteLeafTask(
        taskId,
        abandonChange: abandonChange,
        force: force,
        useLegacyTaskErrors: useLegacyTaskErrors,
      );

  Future<SyscallResult<BoardCard>> archiveCard(
    String cardId, {
    bool abandonChange = false,
  }) =>
      _deletionArchiveService.archiveCard(
        cardId,
        abandonChange: abandonChange,
      );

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
      _deletionArchiveService.archiveCardWithCascade(
        cardId,
        abandonChange: abandonChange,
      );

  Future<void> tryAutoArchiveCompletedCard(String cardId) =>
      _deletionArchiveService.tryAutoArchiveCompletedCard(cardId);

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
  }) =>
      _mainlineIntegrationService.beginCardIntegration(
        cardId,
        triggeredBy: triggeredBy,
        autoArchiveOnIntegrated: autoArchiveOnIntegrated,
      );

  Future<
      ({
        SyscallResult<BoardCard> result,
        List<String> promotedCardIdsForDispatch,
      })> performCardMainlineIntegration(
    String cardId, {
    required String triggeredBy,
    required PlanStatusMainlineFinalizer finalizer,
    required bool autoArchiveOnIntegrated,
  }) =>
      _mainlineIntegrationService.performCardMainlineIntegration(
        cardId,
        triggeredBy: triggeredBy,
        finalizer: finalizer,
        autoArchiveOnIntegrated: autoArchiveOnIntegrated,
      );

  Future<SyscallResult<({BoardCard card, bool needsIntegration})>>
      prepareRetryIntegrateCard({
    required String cardId,
    required BoardActorType actorType,
    String? actorId,
  }) =>
      _mainlineIntegrationService.prepareRetryIntegrateCard(
        cardId: cardId,
        actorType: actorType,
        actorId: actorId,
      );

  Future<SyscallResult<BoardCard>> catchUpRootCardToMainline(
    String cardId, {
    bool allowNonEmpty = true,
    String dartExecutable = 'dart',
    Map<String, String>? pubGetEnvironment,
  }) =>
      _mainlineIntegrationService.catchUpRootCardToMainline(
        cardId,
        allowNonEmpty: allowNonEmpty,
        dartExecutable: dartExecutable,
        pubGetEnvironment: pubGetEnvironment,
      );

  Future<SyscallResult<BoardCard>> catchUpUnstartedRootCardToMainline(
    String cardId, {
    String dartExecutable = 'dart',
    Map<String, String>? pubGetEnvironment,
  }) =>
      _mainlineIntegrationService.catchUpUnstartedRootCardToMainline(
        cardId,
        dartExecutable: dartExecutable,
        pubGetEnvironment: pubGetEnvironment,
      );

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
  }) =>
      _planSquashService.readPlanSquashInputs(
        planDir: planDir,
        cardId: cardId,
      );

  Future<SyscallResult<List<BoardCard>>> recordPlanSquashed({
    required String normPlanDir,
    required List<String> planCardIds,
    required PlanSquashResult squashResult,
  }) =>
      _planSquashService.recordPlanSquashed(
        normPlanDir: normPlanDir,
        planCardIds: planCardIds,
        squashResult: squashResult,
      );

  Future<SyscallResult<BoardCard>> updateCardBudget(
    String cardId,
    CardBudget nextBudget,
  ) =>
      _governanceService.updateCardBudget(cardId, nextBudget);

  Future<SyscallResult<BoardCard>> settleCardBudgetRun({
    required String cardId,
    required int deltaTotalTokens,
    required int deltaUncachedPromptTokens,
    required int deltaCostMicroUsd,
    SyscallError? quotaExceededError,
    String? sessionKey,
  }) =>
      _governanceService.settleCardBudgetRun(
        cardId: cardId,
        deltaTotalTokens: deltaTotalTokens,
        deltaUncachedPromptTokens: deltaUncachedPromptTokens,
        deltaCostMicroUsd: deltaCostMicroUsd,
        quotaExceededError: quotaExceededError,
        sessionKey: sessionKey,
      );

  Future<BoardCard?> markCardInProgressForDispatch(String cardId) =>
      _governanceService.markCardInProgressForDispatch(cardId);

  Future<void> markCardConflict({
    required String cardId,
    required String latestCommitId,
    required List<String> conflictedFiles,
    required String personaId,
    required String contextId,
  }) =>
      _governanceService.markCardConflict(
        cardId: cardId,
        latestCommitId: latestCommitId,
        conflictedFiles: conflictedFiles,
        personaId: personaId,
        contextId: contextId,
      );

  Future<void> updateCardCommitClean({
    required String cardId,
    required String latestCommitId,
  }) =>
      _governanceService.updateCardCommitClean(
        cardId: cardId,
        latestCommitId: latestCommitId,
      );

  Future<void> recordRunFailure({
    required String cardId,
    required String personaId,
    required String contextId,
    required SyscallError error,
  }) =>
      _governanceService.recordRunFailure(
        cardId: cardId,
        personaId: personaId,
        contextId: contextId,
        error: error,
      );

  Future<void> disposeWorkspaces() =>
      _deletionArchiveService.disposeWorkspaces();

  Future<void> dispose() => _deletionArchiveService.dispose();
}
