import 'dart:collection';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../core_deps.dart';
import '../domain/board_card.dart';
import '../domain/stacked_task.dart';
import '../jj/kanban_workspace_paths.dart';
import 'board_dag_inspector.dart';
import 'board_events.dart';
import 'board_ledger_models.dart';
import 'card_deletion_archive_service.dart';
import 'card_validation_policy.dart';
import 'ledger_state_store.dart';
import 'stacked_cascade_service.dart';

/// Card CRUD, priority reordering, and atomic batch creation service ([D-1914]).
class CardCrudService {
  const CardCrudService({
    required LedgerStateStore stateStore,
    required BoardDagInspector dagInspector,
    required StackedCascadeService stackedCascadeService,
    required CardDeletionArchiveService deletionArchiveService,
  })  : _stateStore = stateStore,
        _dagInspector = dagInspector,
        _stackedCascadeService = stackedCascadeService,
        _deletionArchiveService = deletionArchiveService;

  final LedgerStateStore _stateStore;
  final BoardDagInspector _dagInspector;
  final StackedCascadeService _stackedCascadeService;
  final CardDeletionArchiveService _deletionArchiveService;

  /// Dynamically updates `defaultTargetWorkspaceDir` and `primaryJjDriver` to a validated
  /// `.jj` repository without interrupting or mutating existing cards ([D-1409]).
  Future<SyscallResult<String>> updateDefaultTargetWorkspaceDir(String newDir) {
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
    return _stateStore.runTransaction((tx) async {
      final nextDriver = _stateStore.jjDriverForRepo(identity);
      _stateStore.defaultTargetWorkspaceDir = identity.workspaceRoot;
      _stateStore.primaryJjDriver = nextDriver;
      return SyscallResult<String>.success(
        _stateStore.defaultTargetWorkspaceDir,
      );
    });
  }

  /// Resolves a secondary isolated card/task workspace identity back to its
  /// parent mainline repository so child cards never nest `.agent_os/ws/card_*`
  /// inside another card's isolated workspace.
  JjRepositoryIdentity _resolveCanonicalTargetIdentity(
    JjRepositoryIdentity targetIdentity,
  ) {
    if (!targetIdentity.isSecondaryWorkspace) {
      return targetIdentity;
    }
    for (final existing in _stateStore.cards) {
      final wsRoot = existing.workspaceRoot.trim();
      final cardTarget = existing.targetWorkspaceDir.trim();
      if (wsRoot.isEmpty || cardTarget.isEmpty) {
        continue;
      }
      if (HostPathUtils.pathsEqual(
        wsRoot,
        targetIdentity.workspaceRoot,
        makeAbsolute: true,
      )) {
        final parentRes = JjRepositoryIdentity.tryResolve(cardTarget);
        if (parentRes.ok &&
            parentRes.value!.canonicalStoreKey ==
                targetIdentity.canonicalStoreKey &&
            !parentRes.value!.isSecondaryWorkspace) {
          return parentRes.value!;
        }
      }
    }
    if (!KanbanWorkspacePaths.isManagedWorkspacePath(
      targetIdentity.workspaceRoot,
    )) {
      return targetIdentity;
    }
    // `storePath` points to `<mainRepo>/.jj/repo`; its grandparent is `<mainRepo>`.
    final jjDir = p.dirname(targetIdentity.storePath);
    if (p.basename(jjDir).toLowerCase() != '.jj') {
      return targetIdentity;
    }
    final mainRepoRoot = p.dirname(jjDir);
    final mainRes = JjRepositoryIdentity.tryResolve(mainRepoRoot);
    if (mainRes.ok &&
        mainRes.value!.canonicalStoreKey == targetIdentity.canonicalStoreKey &&
        !mainRes.value!.isSecondaryWorkspace) {
      return mainRes.value!;
    }
    return targetIdentity;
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

  /// Unified card / stacked-task creation writing to the single `store` and `_cards` DAG,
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
  }) {
    final isLegacyTask = allocationMode == WorkspaceAllocationMode.legacyTask;

    return _stateStore.runTransaction((tx) async {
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

      final limitsErr = CardMutationValidator.validateLimitsAndBudget(
        maxReworks: maxReworks,
        maxReplans: maxReplans,
        budget: budget,
      );
      if (limitsErr != null) {
        return SyscallResult<({BoardCard card, String jjOpId})>.failure(
          limitsErr,
        );
      }

      final modelEffortRes = CardMutationValidator.validateModelAndEffortPatch(
        rawModelOrUnset: assignedModel,
        rawEffortOrUnset: assignedReasoningEffort,
        reasoningEffortFieldName: reasoningEffortFieldName,
      );
      if (!modelEffortRes.ok) {
        return SyscallResult<({BoardCard card, String jjOpId})>.failure(
          modelEffortRes.error!,
        );
      }
      final normalizedModel = modelEffortRes.value!.canonicalModel as String?;
      final normalizedEffort =
          modelEffortRes.value!.canonicalEffort as ReasoningEffort?;

      final cleanAssignee =
          CardMutationValidator.normalizeOptional(assigneePersonaId);
      final cleanReviewer =
          CardMutationValidator.normalizeOptional(reviewerPersonaId);
      final sodErr = CardMutationValidator.validateSegregationOfDuties(
        cardId: cardId ?? '',
        assigneePersonaId: cleanAssignee,
        reviewerPersonaId: cleanReviewer,
      );
      if (sodErr != null) {
        return SyscallResult<({BoardCard card, String jjOpId})>.failure(sodErr);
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
        if (_stateStore.containsCard(trimmedId)) {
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
        effectiveCardId = _stateStore.nextLegacyTaskId();
      } else {
        effectiveCardId = _stateStore.nextCardId();
      }

      BoardCard? parentCard;
      final cleanParentId =
          CardMutationValidator.normalizeOptional(parentTaskId);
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
        parentCard = _stateStore.getCard(cleanParentId);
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
        if (_dagInspector.wouldCreateParentCycle(
          effectiveCardId,
          cleanParentId,
        )) {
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
      final depsRes = CardMutationValidator.validateDependencyGraph(
        subjectCardId: effectiveCardId,
        rawDependsOnIds: dependsOnCardIds,
        existingDepsByCardId: const <String, List<String>>{},
        cardExists: _stateStore.containsCard,
      );
      if (!depsRes.ok) {
        return SyscallResult<({BoardCard card, String jjOpId})>.failure(
          depsRes.error!,
        );
      }
      final normalizedDeps = depsRes.value!;

      final effectiveState = initialState ??
          (autoStart ? BoardCardState.ready : BoardCardState.backlog);
      if (effectiveState == BoardCardState.ready ||
          effectiveState == BoardCardState.inProgress) {
        final unmet = <String>[
          for (final depId in normalizedDeps)
            if (!_dagInspector.isDependencySatisfiedLocked(
              _stateStore.getCard(depId)!,
            ))
              depId,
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

      // Bot-mode creation guard: never leave a newly created `ready` card
      // without an assignee (silent stagnation). Placed AFTER the existing
      // unmet-dependency check so UNMET_CARD_DEPENDENCIES keeps priority, and
      // BEFORE target resolution / workspace allocation so rejection is
      // zero-side-effect ([D-2106]).
      if (!isLegacyTask &&
          _stateStore.store.isBotMode &&
          autoStart &&
          effectiveState == BoardCardState.ready &&
          (cleanAssignee == null || cleanAssignee.isEmpty)) {
        return SyscallResult<({BoardCard card, String jjOpId})>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'MISSING_ASSIGNEE_PERSONA',
            message:
                'Bot mode cards cannot be created in "ready" without assigneePersonaId. Specify an assignee or create in "backlog".',
            recoverable: true,
          ),
        );
      }

      final rawTarget =
          CardMutationValidator.normalizeOptional(targetWorkspaceDir) ??
              parentCard?.targetWorkspaceDir ??
              _stateStore.defaultTargetWorkspaceDir;
      final normalizedTarget = p.normalize(p.absolute(rawTarget));

      final JjDriver jjDriver;
      final String resolvedTargetWorkspaceDir;
      String? effectiveBase =
          CardMutationValidator.normalizeOptional(baseChangeId);

      if (isLegacyTask) {
        final targetIdentityRes =
            JjRepositoryIdentity.tryResolve(normalizedTarget);
        if (parentCard != null) {
          effectiveBase = parentCard.workingChangeId;
          jjDriver = _stateStore.jjDriverForCardOrPrimary(parentCard);
          resolvedTargetWorkspaceDir = parentCard.targetWorkspaceDir.isNotEmpty
              ? parentCard.targetWorkspaceDir
              : (targetIdentityRes.ok
                  ? targetIdentityRes.value!.workspaceRoot
                  : normalizedTarget);
        } else if (targetIdentityRes.ok) {
          jjDriver = _stateStore.jjDriverForRepo(targetIdentityRes.value!);
          resolvedTargetWorkspaceDir = targetIdentityRes.value!.workspaceRoot;
        } else {
          jjDriver = _stateStore.primaryJjDriver;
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
        final targetIdentity =
            _resolveCanonicalTargetIdentity(targetIdentityRes.value!);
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
        jjDriver = _stateStore.jjDriverForRepo(targetIdentity);
        resolvedTargetWorkspaceDir = targetIdentity.workspaceRoot;
      }

      final SyscallResult<AllocatedWorkspace> allocRes;
      if (isLegacyTask) {
        allocRes = await jjDriver.allocateNamedWorkspace(
          workspaceName:
              KanbanWorkspacePaths.taskWorkspaceName(effectiveCardId),
          workspaceRoot: KanbanWorkspacePaths.taskWorkspaceRoot(
            jjDriver.workspaceHostRoot,
            effectiveCardId,
          ),
          baseChangeId: effectiveBase,
          defaultBaseStrategy:
              JjDefaultBaseStrategy.activeTransactionWorkingChange,
          description: 'task($effectiveCardId): $trimmedTitle',
        );
      } else {
        allocRes = await jjDriver.allocateNamedWorkspace(
          workspaceName:
              KanbanWorkspacePaths.cardWorkspaceName(effectiveCardId),
          workspaceRoot: KanbanWorkspacePaths.cardWorkspaceRoot(
            jjDriver.workspaceHostRoot,
            effectiveCardId,
          ),
          baseChangeId: effectiveBase,
          defaultBaseStrategy:
              JjDefaultBaseStrategy.latestCommittedMainline,
          description: 'card($effectiveCardId): $trimmedTitle',
          resolvePubOffline: _stateStore.resolvePubOffline,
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

      if (isLegacyTask && _stateStore.resolvePubOffline) {
        final pubRes = await JjWorkspaceOps.runDartPubGetOfflineSafe(
          workspaceRoot: ws.workspaceRoot,
          dartExecutable: dartExecutable,
          environment: pubGetEnvironment,
        );
        if (!pubRes.ok) {
          await jjDriver.removeNamedWorkspace(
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

      final nowUtc = _stateStore.clock().toUtc().toIso8601String();
      final effectiveActorId =
          CardMutationValidator.normalizeOptional(actorId) ??
              actorType.wireValue;
      final effectiveSortOrder = sortOrder ??
          _stateStore.computeInitialSortOrderLocked(position: position);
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
        originChatContextId:
            CardMutationValidator.normalizeOptional(originChatContextId),
        originPersonaId:
            CardMutationValidator.normalizeOptional(originPersonaId),
        decomposedFromCardId:
            CardMutationValidator.normalizeOptional(decomposedFromCardId),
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

      final saveRes = await tx.saveCard(
        card,
        buildEventOnCommit: (saved) => BoardEvent(
          kind: BoardEventKind.cardCreated,
          cardId: saved.cardId,
          card: saved,
          toState: saved.state,
          personaId: saved.assigneePersonaId,
          contextId: 'card:${saved.cardId}',
          runPhase: 'task',
          timestampUtc: nowUtc,
        ),
      );
      if (!saveRes.ok) {
        // Compensation rollback on store write failure (40_specification.md §4.1 #3).
        await jjDriver.removeNamedWorkspace(
          workspaceName: ws.workspaceName,
          workspaceRoot: ws.workspaceRoot,
          workingChangeId: ws.workingChangeId,
          abandonChange: true,
        );
        return SyscallResult<({BoardCard card, String jjOpId})>.failure(
          saveRes.error!,
        );
      }

      return SyscallResult<({BoardCard card, String jjOpId})>.success(
        (card: saveRes.value!, jjOpId: ws.currentOpId),
      );
    });
  }

  /// Continuously updates card fields across all 10 states while preserving
  /// Segregation of Duties (`implementedByPersonaIds` immutability), cumulative
  /// `CardBudget` counters, and active-workspace isolation ([D-1402]).
  Future<SyscallResult<BoardCard>> updateCard({
    required String cardId,
    String? title,
    String? description,
    String? acceptanceCriteria,
    Object? assigneePersonaId = CardMutationValidator.unset,
    Object? reviewerPersonaId = CardMutationValidator.unset,
    String? targetWorkspaceDir,
    Object? parentTaskId = CardMutationValidator.unset,
    Object? assignedModel = CardMutationValidator.unset,
    Object? assignedReasoningEffort = CardMutationValidator.unset,
    int? maxReworks,
    int? maxReplans,
    CardBudget? budgetLimits,
    int? sortOrder,
    Object? originChatContextId = CardMutationValidator.unset,
    Object? originPersonaId = CardMutationValidator.unset,
    List<String>? dependsOnCardIds,
    Map<String, dynamic>? rawPatchForGuardCheck,
    BoardActorType actorType = BoardActorType.human,
    String? actorId,
    String dartExecutable = 'dart',
    Map<String, String>? pubGetEnvironment,
    Object unsetSentinel = CardMutationValidator.unset,
  }) {
    return _stateStore.runTransaction((tx) async {
      final existing = _stateStore.getCard(cardId);
      if (existing == null) {
        return SyscallResult<BoardCard>.failure(
          CardMutationValidator.cardNotFound(cardId),
        );
      }

      // 1. Governance immutability guard.
      final guardErr = CardMutationValidator.validateBotPatchGuard(
        actorType: actorType,
        actorId: actorId,
        existingCard: existing,
        rawPatch: rawPatchForGuardCheck,
      );
      if (guardErr != null) {
        return SyscallResult<BoardCard>.failure(guardErr);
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

      final modelEffortRes = CardMutationValidator.validateModelAndEffortPatch(
        rawModelOrUnset: assignedModel,
        rawEffortOrUnset: assignedReasoningEffort,
        unsetSentinel: unsetSentinel,
      );
      if (!modelEffortRes.ok) {
        return SyscallResult<BoardCard>.failure(modelEffortRes.error!);
      }
      final nextModel =
          identical(modelEffortRes.value!.canonicalModel, unsetSentinel)
              ? existing.assignedModel
              : modelEffortRes.value!.canonicalModel as String?;
      final nextEffort =
          identical(modelEffortRes.value!.canonicalEffort, unsetSentinel)
              ? existing.assignedReasoningEffort
              : modelEffortRes.value!.canonicalEffort as ReasoningEffort?;

      final String? nextAssignee = identical(assigneePersonaId, unsetSentinel)
          ? existing.assigneePersonaId
          : CardMutationValidator.normalizeOptional(
              assigneePersonaId as String?,
            );
      final String? nextReviewer = identical(reviewerPersonaId, unsetSentinel)
          ? existing.reviewerPersonaId
          : CardMutationValidator.normalizeOptional(
              reviewerPersonaId as String?,
            );

      final sodErr = CardMutationValidator.validateSegregationOfDuties(
        cardId: cardId,
        assigneePersonaId: nextAssignee,
        reviewerPersonaId: nextReviewer,
        implementedByPersonaIds: existing.implementedByPersonaIds,
      );
      if (sodErr != null) {
        return SyscallResult<BoardCard>.failure(sodErr);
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

      final String? nextParentId = identical(parentTaskId, unsetSentinel)
          ? existing.parentTaskId
          : CardMutationValidator.normalizeOptional(parentTaskId as String?);
      final parentChanged = nextParentId != existing.parentTaskId;

      final cleanTargetDir =
          CardMutationValidator.normalizeOptional(targetWorkspaceDir);
      final normalizedTargetInput = cleanTargetDir == null
          ? null
          : p.normalize(p.absolute(cleanTargetDir));
      var targetChanged = normalizedTargetInput != null &&
          !HostPathUtils.pathsEqual(
            normalizedTargetInput,
            existing.targetWorkspaceDir,
            makeAbsolute: true,
          );

      // 3. Active / done card structural retarget protection.
      final isActiveOrDone = existing.state == BoardCardState.inProgress ||
          existing.state == BoardCardState.done ||
          _stateStore.isCardActive(cardId);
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
        final resolvedIdentity = _resolveCanonicalTargetIdentity(idRes.value!);
        if (HostPathUtils.pathsEqual(
          resolvedIdentity.workspaceRoot,
          existing.targetWorkspaceDir,
          makeAbsolute: true,
        )) {
          targetChanged = false;
        } else {
          newTargetIdentity = resolvedIdentity;
          if (_dagInspector.hasDescendants(cardId)) {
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
      }

      BoardCard? newParentCard;
      if (nextParentId != null && (parentChanged || targetChanged)) {
        if (nextParentId == cardId ||
            _dagInspector.wouldCreateParentCycle(cardId, nextParentId)) {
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
        newParentCard = _stateStore.getCard(nextParentId);
        if (newParentCard == null) {
          return SyscallResult<BoardCard>.failure(
            CardMutationValidator.cardNotFound(nextParentId),
          );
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
        final existingAdjacency = <String, List<String>>{
          for (final c in _stateStore.cards)
            c.cardId: <String>[
              ...c.dependsOnCardIds,
              if (c.parentTaskId != null) c.parentTaskId!,
            ],
        };
        final depsRes = CardMutationValidator.validateDependencyGraph(
          subjectCardId: cardId,
          rawDependsOnIds: dependsOnCardIds,
          existingDepsByCardId: existingAdjacency,
          cardExists: _stateStore.containsCard,
          subjectParentTaskId: nextParentId,
        );
        if (!depsRes.ok) {
          return SyscallResult<BoardCard>.failure(depsRes.error!);
        }
        normalizedDeps = depsRes.value!;

        if (existing.state == BoardCardState.ready ||
            existing.state == BoardCardState.inProgress) {
          final unmet = <String>[
            for (final depId in normalizedDeps)
              if (!_dagInspector.isDependencySatisfiedLocked(
                _stateStore.getCard(depId)!,
              ))
                depId,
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
        final oldDriver = _stateStore.jjDriverForCard(existing);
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

        final newDriver = _stateStore.jjDriverForRepo(newTargetIdentity);
        final allocRes = await newDriver.allocateNamedWorkspace(
          workspaceName: KanbanWorkspacePaths.cardWorkspaceName(cardId),
          workspaceRoot: KanbanWorkspacePaths.cardWorkspaceRoot(
            newDriver.workspaceHostRoot,
            cardId,
          ),
          baseChangeId: newParentCard?.workingChangeId,
          defaultBaseStrategy:
              JjDefaultBaseStrategy.latestCommittedMainline,
          description: 'card($cardId): ${nextTitle ?? existing.title}',
          resolvePubOffline: _stateStore.resolvePubOffline,
          dartExecutable: dartExecutable,
          pubGetEnvironment: pubGetEnvironment,
        );
        if (!allocRes.ok) {
          return SyscallResult<BoardCard>.failure(allocRes.error!);
        }
        final ws = allocRes.value!;

        if (oldDriver != null && existing.workspaceRoot.trim().isNotEmpty) {
          await oldDriver.removeNamedWorkspace(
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
        final driver = _stateStore.jjDriverForCard(existing);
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
            shouldCascadeAfterSave = _dagInspector.hasDescendants(cardId);
          }
        }
      }

      final String? nextOriginChat =
          identical(originChatContextId, unsetSentinel)
              ? existing.originChatContextId
              : CardMutationValidator.normalizeOptional(
                  originChatContextId as String?,
                );
      final String? nextOriginPersona =
          identical(originPersonaId, unsetSentinel)
              ? existing.originPersonaId
              : CardMutationValidator.normalizeOptional(
                  originPersonaId as String?,
                );

      final nowUtc = _stateStore.clock().toUtc().toIso8601String();
      final effectiveActorId =
          CardMutationValidator.normalizeOptional(actorId) ??
              actorType.wireValue;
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

      final saveRes = await tx.saveCard(
        updated,
        buildEventOnCommit: (saved) => BoardEvent(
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
      if (!saveRes.ok) {
        return SyscallResult<BoardCard>.failure(saveRes.error!);
      }

      if (shouldCascadeAfterSave) {
        await _stackedCascadeService.syncCardAndCascadeLocked(
          tx,
          cardId,
          requireCardRepo: false,
        );
      }

      return SyscallResult<BoardCard>.success(_stateStore.getCard(cardId)!);
    });
  }

  /// Reorders cards either by explicit [orderedCardIds] or by moving a single
  /// [cardId] (`top` / `bottom` / `up` / `down` / [targetIndex]) within its lane ([D-1402]).
  Future<SyscallResult<List<BoardCard>>> reorderCards({
    List<String>? orderedCardIds,
    String? cardId,
    String? position,
    int? targetIndex,
    BoardColumnKind? scopeColumn,
    String? targetWorkspaceDirFilter,
  }) {
    return _stateStore.runTransaction((tx) async {
      final allSorted = _stateStore.cards.toList(growable: true)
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
          final card = _stateStore.getCard(id);
          if (card == null) {
            return SyscallResult<List<BoardCard>>.failure(
              CardMutationValidator.cardNotFound(id),
            );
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
        final target = _stateStore.getCard(id);
        if (target == null) {
          return SyscallResult<List<BoardCard>>.failure(
            CardMutationValidator.cardNotFound(id),
          );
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
        final cleanWsFilter =
            CardMutationValidator.normalizeOptional(targetWorkspaceDirFilter);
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
      final nowUtc = _stateStore.clock().toUtc().toIso8601String();
      for (var i = 0; i < nextOrder.length; i++) {
        final desiredOrder = (i + 1) * 10;
        final c = nextOrder[i];
        if (c.sortOrder != desiredOrder) {
          final updated = c.copyWith(
            sortOrder: desiredOrder,
            updatedAtUtc: nowUtc,
          );
          final saveRes = await tx.saveCard(updated);
          if (!saveRes.ok) {
            return SyscallResult<List<BoardCard>>.failure(saveRes.error!);
          }
        }
      }

      final sortedResult = _stateStore.cards.toList(growable: false)
        ..sort(BoardCard.comparePriority);
      tx.emit(
        BoardEvent(
          kind: BoardEventKind.cardsReordered,
          cardId: primaryEventCardId,
          timestampUtc: nowUtc,
          details: <String, dynamic>{
            'orderedCardIds':
                sortedResult.map((c) => c.cardId).toList(growable: false),
          },
        ),
      );
      return SyscallResult<List<BoardCard>>.success(
        List<BoardCard>.unmodifiable(sortedResult),
      );
    });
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

    // Phase 1: Complete upfront validation (ZERO side effects before first jj ws).
    final cleanSourceId = CardMutationValidator.normalizeOptional(sourceCardId);
    BoardCard? sourceCard;
    if (cleanSourceId != null) {
      sourceCard = _stateStore.getCard(cleanSourceId);
      if (sourceCard == null) {
        return SyscallResult<List<BoardCard>>.failure(
          CardMutationValidator.cardNotFound(cleanSourceId),
        );
      }
    }

    final effectiveDefaultTarget = CardMutationValidator.normalizeOptional(
          defaultTargetWorkspaceDirOverride,
        ) ??
        sourceCard?.targetWorkspaceDir ??
        _stateStore.defaultTargetWorkspaceDir;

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

      final cleanAssignee =
          CardMutationValidator.normalizeOptional(item.assigneePersonaId);
      final cleanReviewer =
          CardMutationValidator.normalizeOptional(item.reviewerPersonaId);
      final sodErr = CardMutationValidator.validateSegregationOfDuties(
        cardId: item.tempId ?? '#$i',
        assigneePersonaId: cleanAssignee,
        reviewerPersonaId: cleanReviewer,
      );
      if (sodErr != null) {
        return SyscallResult<List<BoardCard>>.failure(sodErr);
      }

      bool checkPersona(String id) {
        if (personaExistsCheck != null) {
          return personaExistsCheck(id);
        }
        final home = _stateStore.agentHomeDir;
        if (home != null && home.trim().isNotEmpty) {
          return resolveExistingPersonaIdInBotHome(home, id) != null;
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

      final modelEffortRes = CardMutationValidator.validateModelAndEffortPatch(
        rawModelOrUnset: item.assignedModel,
        rawEffortOrUnset: item.assignedReasoningEffort,
        modelPolicy: modelPolicy,
      );
      if (!modelEffortRes.ok) {
        return SyscallResult<List<BoardCard>>.failure(modelEffortRes.error!);
      }

      final cleanTempId = CardMutationValidator.normalizeOptional(item.tempId);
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
                message:
                    'Invalid dependency cardId "$depRef" in batch item #$i.',
                recoverable: true,
              ),
            );
          }
          if (!_stateStore.containsCard(depRef)) {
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

      final cleanStackTemp =
          CardMutationValidator.normalizeOptional(item.stackOnTempId);
      final cleanParentId =
          CardMutationValidator.normalizeOptional(item.parentTaskId) ??
              (linkSourceAsParent && cleanStackTemp == null
                  ? cleanSourceId
                  : null);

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
        existingParent = _stateStore.getCard(cleanParentId);
        if (existingParent == null) {
          return SyscallResult<List<BoardCard>>.failure(
            CardMutationValidator.cardNotFound(cleanParentId),
          );
        }
      }

      final rawTarget =
          CardMutationValidator.normalizeOptional(item.targetWorkspaceDir) ??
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
      final cleanStackTemp =
          CardMutationValidator.normalizeOptional(items[i].stackOnTempId);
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
        CardMutationValidator.normalizeOptional(items[idx].tempId) ??
        '__batch_item_$idx';

    final virtualAdjacency = <String, List<String>>{
      for (final c in _stateStore.cards)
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
      final cleanStackTemp =
          CardMutationValidator.normalizeOptional(items[i].stackOnTempId);
      final cleanParentId =
          CardMutationValidator.normalizeOptional(items[i].parentTaskId) ??
              (linkSourceAsParent && cleanStackTemp == null
                  ? cleanSourceId
                  : null);
      if (cleanStackTemp != null) {
        edges.add(batchNodeId(tempIdToIndex[cleanStackTemp]!));
      } else if (cleanParentId != null) {
        edges.add(cleanParentId);
      }
      virtualAdjacency[nodeKey] = edges;
    }

    final depCycleErr = BoardDagInspector.detectDependencyCycle(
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
            final dep = _stateStore.getCard(depRef);
            if (dep == null || !_dagInspector.isDependencySatisfiedLocked(dep)) {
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
          message: 'Batch card dependency references contain a cycle.',
          recoverable: true,
        ),
      );
    }

    // Phase 2: Sequential topological creation with full compensation rollback.
    final createdCards = <BoardCard>[];
    final tempIdToCardId = <String, String>{};
    final createdByOriginalIndex = <int, BoardCard>{};
    var startedFirst = false;

    for (var step = 0; step < topoOrder.length; step++) {
      final idx = topoOrder[step];
      final item = items[idx];
      final cleanStackTemp =
          CardMutationValidator.normalizeOptional(item.stackOnTempId);
      final resolvedParentId = cleanStackTemp != null
          ? tempIdToCardId[cleanStackTemp]
          : (CardMutationValidator.normalizeOptional(item.parentTaskId) ??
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
        final dep = _stateStore.getCard(depId);
        return dep != null && _dagInspector.isDependencySatisfiedLocked(dep);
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
            CardMutationValidator.normalizeOptional(item.targetWorkspaceDir) ??
                effectiveDefaultTarget,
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
          await _deletionArchiveService.deleteCard(
            createdCards[j].cardId,
            abandonChange: true,
          );
        }
        return SyscallResult<List<BoardCard>>.failure(createRes.error!);
      }

      final created = createRes.value!;
      createdCards.add(created);
      createdByOriginalIndex[idx] = created;
      final cleanTempId = CardMutationValidator.normalizeOptional(item.tempId);
      if (cleanTempId != null) {
        tempIdToCardId[cleanTempId] = created.cardId;
      }
    }

    // Phase 3: Append decomposition log entry onto sourceCard if provided.
    if (cleanSourceId != null) {
      await _stateStore.runTransaction((tx) async {
        final latestSource = _stateStore.getCard(cleanSourceId);
        if (latestSource == null) {
          return;
        }
        final nowUtc = _stateStore.clock().toUtc().toIso8601String();
        final childIds = createdCards.map((c) => c.cardId).join(', ');
        final updatedSource = latestSource.withAppendedDiscussion(
          BoardDiscussionEntry(
            timestampUtc: nowUtc,
            actorType: actorType.wireValue,
            actorId: CardMutationValidator.normalizeOptional(actorId) ??
                actorType.wireValue,
            eventKind: 'decomposed',
            fromState: latestSource.state.wireValue,
            toState: latestSource.state.wireValue,
            message: 'Decomposed into subtasks: $childIds',
          ),
          updatedAtUtc: nowUtc,
        );
        await tx.saveCard(
          updatedSource,
          buildEventOnCommit: (saved) => BoardEvent(
            kind: BoardEventKind.cardUpdated,
            cardId: cleanSourceId,
            card: saved,
            toState: saved.state,
            personaId: saved.assigneePersonaId,
            contextId: 'card:$cleanSourceId',
            runPhase: 'task',
            timestampUtc: nowUtc,
          ),
        );
      });
    }

    final orderedOutput = <BoardCard>[
      for (var i = 0; i < items.length; i++) createdByOriginalIndex[i]!,
    ];
    return SyscallResult<List<BoardCard>>.success(
      List<BoardCard>.unmodifiable(orderedOutput),
    );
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
}
