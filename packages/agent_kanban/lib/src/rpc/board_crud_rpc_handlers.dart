import '../core_deps.dart';
import '../domain/board_card.dart';
import '../ledger/board_coordinator.dart';
import '../ledger/workspace_task_ledger.dart';
import 'board_rpc_common.dart';
import 'kanban_rpc_params.dart';

/// Handles Kanban board CRUD, reorder, archive, and delete RPCs ([D-1921]):
/// `board_list`, `board_create`, `board_update`, `board_reorder`, `board_archive`,
/// `board_delete`, and `board_batch_delete`.
class BoardCrudRpcHandlers {
  const BoardCrudRpcHandlers({
    required this.systemHost,
    required this.service,
  });

  /// Daemon host services (session/policy/clock resolution).
  final SystemServiceHost systemHost;

  /// Board-scope resolution provided by `KanbanSystemService` ([D-2014]).
  final KanbanRpcServiceHost service;

  /// Board-scope host surface used by the handler bodies below.
  KanbanRpcServiceHost get host => service;

  /// Lists all persistent Kanban board cards sorted by [BoardCard.comparePriority],
  /// automatically restoring & reconciling on first access ([D-912] §4.2, [D-1412]).
  Future<Map<String, dynamic>> onBoardList(Map<String, dynamic> params) async {
    final resolved = await host.resolveAndRestoreBoardCoordinator(params);
    final coordinator = resolved.coordinator;
    final reader = AcpRpcParams(params);
    final targetWorkspaceDirFilter =
        reader.optionalNonEmptyString('targetWorkspaceDirFilter');
    final String mode;
    if (!coordinator.isBotMode) {
      mode = 'mode_a';
    } else if (resolved.cwd != null &&
        !kanbanPathsEqual(resolved.cwd!, coordinator.agentHomeDir!)) {
      mode = 'mode_c';
    } else {
      mode = 'mode_b';
    }

    final filtered = targetWorkspaceDirFilter == null
        ? List<BoardCard>.from(coordinator.cards)
        : coordinator.cards
            .where(
              (c) => kanbanPathsEqual(
                c.targetWorkspaceDir,
                targetWorkspaceDirFilter,
              ),
            )
            .toList(growable: false);
    filtered.sort(BoardCard.comparePriority);

    return <String, dynamic>{
      'mode': mode,
      'cards': filtered
          .map((c) => BoardRpcCommon.cardJson(coordinator, c))
          .toList(growable: false),
      'isIdle': coordinator.isIdle,
      'activeCardRuns': coordinator.activeCardRunCount,
      'queuedCardEvents': coordinator.queuedCardEventCount,
      'integratingCardCount': coordinator.integratingCardCount,
    };
  }

  /// Creates a persistent Kanban board card with an isolated `ws-card-<cardId>` workspace ([D-912] §4.2).
  Future<Map<String, dynamic>> onBoardCreate(
    Map<String, dynamic> params,
  ) async {
    final resolved = await host.resolveAndRestoreBoardCoordinator(params);
    final coordinator = resolved.coordinator;
    final reader = AcpRpcParams(params);

    final title = reader.requireString('title');
    final cardId = reader.optionalNonEmptyString('cardId') ??
        reader.optionalNonEmptyString('taskId');
    final description = reader.optionalString('description') ?? '';
    final acceptanceCriteria = reader.optionalString('acceptanceCriteria') ?? '';
    final assigneePersonaId = reader.optionalNonEmptyString('assigneePersonaId');
    final reviewerPersonaId = reader.optionalNonEmptyString('reviewerPersonaId');
    final targetWorkspaceDir =
        reader.optionalNonEmptyString('targetWorkspaceDir');
    final parentTaskId = reader.optionalNonEmptyString('parentTaskId');
    final assignedModel = reader.optionalNonEmptyString('assignedModel') ??
        reader.optionalNonEmptyString('model');

    final effortKey = reader.containsKey('assignedReasoningEffort')
        ? 'assignedReasoningEffort'
        : 'reasoningEffort';
    final parsedEffort = reader.optionalReasoningEffort(
      effortKey,
      fieldName: 'assignedReasoningEffort',
      typeErrorMessage:
          'Invalid params: assignedReasoningEffort must be a string.',
    );
    final assignedReasoningEffort = parsedEffort?.effort?.wireValue;

    final autoStart = reader.optionalBool('autoStart', defaultValue: false);
    final maxReworks = reader.optionalInt('maxReworks');
    final maxReplans = reader.optionalInt('maxReplans');
    final budget = reader.optionalCardBudget('budget') ?? const CardBudget();
    final sortOrder = reader.optionalInt('sortOrder');
    final position = reader.optionalNonEmptyString('position');
    final originChatContextId =
        reader.optionalNonEmptyString('originChatContextId');
    final originPersonaId = reader.optionalNonEmptyString('originPersonaId');
    final decomposedFromCardId =
        reader.optionalNonEmptyString('decomposedFromCardId');
    final dependsOnCardIds = reader.optionalStringList(
          'dependsOnCardIds',
          trimItems: true,
          allowEmptyItems: false,
        ) ??
        const <String>[];

    final canonicalAssignee = BoardRpcCommon.validateOptionalPersonaOrThrow(
      coordinator: coordinator,
      rawPersonaId: assigneePersonaId,
      roleLabel: 'Assignee persona',
    );
    final canonicalReviewer = BoardRpcCommon.validateOptionalPersonaOrThrow(
      coordinator: coordinator,
      rawPersonaId: reviewerPersonaId,
      roleLabel: 'Reviewer persona',
    );

    if (assignedModel != null) {
      BoardRpcCommon.validateOptionalModelOrThrow(
        host: host,
        coordinator: coordinator,
        rawModel: assignedModel,
        scopeCwd: targetWorkspaceDir ?? coordinator.defaultTargetWorkspaceDir,
      );
    }

    final res = await coordinator.createCard(
      cardId: cardId,
      title: title,
      description: description,
      acceptanceCriteria: acceptanceCriteria,
      parentTaskId: parentTaskId,
      targetWorkspaceDir: targetWorkspaceDir,
      assigneePersonaId: canonicalAssignee,
      reviewerPersonaId: canonicalReviewer,
      assignedModel: assignedModel,
      assignedReasoningEffort: assignedReasoningEffort,
      autoStart: autoStart,
      maxReworks: maxReworks ?? BoardCard.defaultMaxReworks,
      maxReplans: maxReplans ?? BoardCard.defaultMaxReplans,
      budget: budget,
      sortOrder: sortOrder,
      position: position,
      originChatContextId: originChatContextId,
      originPersonaId: originPersonaId,
      decomposedFromCardId: decomposedFromCardId,
      dependsOnCardIds: dependsOnCardIds,
      actorType: BoardActorType.human,
      actorId: 'human',
    );
    if (!res.ok) {
      throwSyscallRpcError(
        res.error!,
        mapEnoentToInvalidParams: true,
      );
    }

    final card = res.value!;
    final autoStartedInModeA =
        autoStart && !coordinator.isBotMode && card.assigneePersonaId == null;
    if (autoStartedInModeA && card.state == BoardCardState.ready) {
      coordinator.enqueueAutoDispatch(card.cardId);
    }

    return <String, dynamic>{
      'card': BoardRpcCommon.cardJson(coordinator, card),
      'autoStarted': autoStart &&
          (card.assigneePersonaId != null || !coordinator.isBotMode),
    };
  }

  /// Continuously updates a Kanban card's metadata across all 10 states ([D-1402], [D-1412]).
  Future<Map<String, dynamic>> onBoardUpdate(
    Map<String, dynamic> params,
  ) async {
    final resolved = await host.resolveAndRestoreBoardCoordinator(params);
    final coordinator = resolved.coordinator;
    final reader = AcpRpcParams(params);

    final cardId = reader.requireCardId();

    final title = reader.optionalString('title');
    final description = reader.optionalString('description');
    final acceptanceCriteria = reader.optionalString('acceptanceCriteria');
    final targetWorkspaceDir =
        reader.optionalNonEmptyString('targetWorkspaceDir');
    final maxReworks = reader.optionalInt('maxReworks');
    final maxReplans = reader.optionalInt('maxReplans');
    final sortOrder = reader.optionalInt('sortOrder');
    final budgetLimits = reader.optionalCardBudget('budget');

    Object? assigneeArg = WorkspaceTaskLedger.unset;
    if (params.containsKey('assigneePersonaId')) {
      final rawAssignee = reader.optionalNonEmptyString('assigneePersonaId');
      assigneeArg = BoardRpcCommon.validateOptionalPersonaOrThrow(
        coordinator: coordinator,
        rawPersonaId: rawAssignee,
        roleLabel: 'Assignee persona',
      );
    }

    Object? reviewerArg = WorkspaceTaskLedger.unset;
    if (params.containsKey('reviewerPersonaId')) {
      final rawReviewer = reader.optionalNonEmptyString('reviewerPersonaId');
      reviewerArg = BoardRpcCommon.validateOptionalPersonaOrThrow(
        coordinator: coordinator,
        rawPersonaId: rawReviewer,
        roleLabel: 'Reviewer persona',
      );
    }

    Object? parentArg = WorkspaceTaskLedger.unset;
    if (params.containsKey('parentTaskId')) {
      parentArg = reader.optionalNonEmptyString('parentTaskId');
    }

    Object? modelArg = WorkspaceTaskLedger.unset;
    if (params.containsKey('assignedModel') || params.containsKey('model')) {
      final modelKey =
          params.containsKey('assignedModel') ? 'assignedModel' : 'model';
      final rawModel = reader.optionalNonEmptyString(modelKey);
      if (rawModel != null) {
        final existingCard = coordinator.getCard(cardId);
        final scopeCwd = targetWorkspaceDir ??
            existingCard?.targetWorkspaceDir ??
            coordinator.defaultTargetWorkspaceDir;
        modelArg = BoardRpcCommon.validateOptionalModelOrThrow(
          host: host,
          coordinator: coordinator,
          rawModel: rawModel,
          scopeCwd: scopeCwd,
        );
      } else {
        modelArg = null;
      }
    }

    Object? effortArg = WorkspaceTaskLedger.unset;
    if (params.containsKey('assignedReasoningEffort') ||
        params.containsKey('reasoningEffort')) {
      final effortKey = params.containsKey('assignedReasoningEffort')
          ? 'assignedReasoningEffort'
          : 'reasoningEffort';
      if (params[effortKey] == null) {
        effortArg = null;
      } else {
        final parsedEffort = reader.optionalReasoningEffort(
          effortKey,
          emptyAsNull: true,
          fieldName: 'assignedReasoningEffort',
          typeErrorMessage:
              'Invalid params: assignedReasoningEffort must be a string.',
        );
        effortArg = parsedEffort?.effort?.wireValue;
      }
    }

    Object? originCtxArg = WorkspaceTaskLedger.unset;
    if (params.containsKey('originChatContextId')) {
      originCtxArg = reader.optionalNonEmptyString('originChatContextId');
    }

    Object? originPersonaArg = WorkspaceTaskLedger.unset;
    if (params.containsKey('originPersonaId')) {
      originPersonaArg = reader.optionalNonEmptyString('originPersonaId');
    }

    List<String>? dependsOnCardIds;
    if (params.containsKey('dependsOnCardIds')) {
      dependsOnCardIds = reader.optionalStringList(
            'dependsOnCardIds',
            trimItems: true,
            allowEmptyItems: false,
          ) ??
          const <String>[];
    }

    final res = await coordinator.updateCard(
      cardId: cardId,
      title: title,
      description: description,
      acceptanceCriteria: acceptanceCriteria,
      assigneePersonaId: assigneeArg,
      reviewerPersonaId: reviewerArg,
      targetWorkspaceDir: targetWorkspaceDir,
      parentTaskId: parentArg,
      assignedModel: modelArg,
      assignedReasoningEffort: effortArg,
      maxReworks: maxReworks,
      maxReplans: maxReplans,
      budgetLimits: budgetLimits,
      sortOrder: sortOrder,
      originChatContextId: originCtxArg,
      originPersonaId: originPersonaArg,
      dependsOnCardIds: dependsOnCardIds,
      rawPatchForGuardCheck: params,
      actorType: BoardActorType.human,
      actorId: 'human',
    );
    if (!res.ok) {
      throwSyscallRpcError(res.error!, mapEnoentToInvalidParams: true);
    }

    return <String, dynamic>{
      'card': BoardRpcCommon.cardJson(coordinator, res.value!),
    };
  }

  /// Reorders Kanban board cards by explicit ID list or single-card move ([D-1402], [D-1412]).
  Future<Map<String, dynamic>> onBoardReorder(
    Map<String, dynamic> params,
  ) async {
    final resolved = await host.resolveAndRestoreBoardCoordinator(params);
    final coordinator = resolved.coordinator;
    final reader = AcpRpcParams(params);

    final orderedCardIds = reader.optionalStringList(
      'orderedCardIds',
      trimItems: true,
      allowEmptyItems: false,
    );
    final cardId = reader.optionalNonEmptyString('cardId');
    final position = reader.optionalNonEmptyString('position');
    final targetIndex = reader.optionalInt('targetIndex');
    final targetWorkspaceDirFilter =
        reader.optionalNonEmptyString('targetWorkspaceDirFilter');
    final scopeColumn = reader.optionalEnum<BoardColumnKind>(
      'column',
      BoardColumnKind.values,
      (v) => v.wireValue,
      emptyAsNull: true,
    );

    final res = await coordinator.reorderCards(
      orderedCardIds: orderedCardIds,
      cardId: cardId,
      position: position,
      targetIndex: targetIndex,
      scopeColumn: scopeColumn,
      targetWorkspaceDirFilter: targetWorkspaceDirFilter,
    );
    if (!res.ok) {
      throwSyscallRpcError(res.error!, mapEnoentToInvalidParams: true);
    }

    return <String, dynamic>{
      'cards': res.value!.map((c) => c.toJson()).toList(growable: false),
    };
  }

  /// Archives a `done` card's isolated workspace and chains bottom-up ancestor archiving ([D-1816], [D-1818]).
  Future<Map<String, dynamic>> onBoardArchive(
    Map<String, dynamic> params,
  ) async {
    final resolved = await host.resolveAndRestoreBoardCoordinator(params);
    final coordinator = resolved.coordinator;
    final reader = AcpRpcParams(params);
    final cardId = reader.requireCardId();
    final abandonChange = reader.optionalBool(
      'abandonChange',
      defaultValue: false,
    );

    final res = await coordinator.archiveCardWithCascade(
      cardId,
      abandonChange: abandonChange,
    );
    if (!res.ok) {
      throwSyscallRpcError(
        res.error!,
        mapEnoentToInvalidParams: true,
      );
    }
    final outcome = res.value!;
    return <String, dynamic>{
      'card': BoardRpcCommon.cardJson(coordinator, outcome.card),
      'archivedCardIds': outcome.archivedCardIds,
      'alreadyArchived': outcome.alreadyArchived,
    };
  }

  /// Deletes a card (enforcing `TASK_HAS_DESCENDANTS` / `REFERENCED_BY_DEPENDENT_CARDS` /
  /// `CARD_ACTIVE` unless `force: true`) and cascades bottom-up ancestor archiving ([D-1816], [D-1818]).
  Future<Map<String, dynamic>> onBoardDelete(
    Map<String, dynamic> params,
  ) async {
    final resolved = await host.resolveAndRestoreBoardCoordinator(params);
    final coordinator = resolved.coordinator;
    final reader = AcpRpcParams(params);
    final cardId = reader.requireCardId();
    final bool? explicitAbandon =
        params.containsKey('abandonChange') && params['abandonChange'] != null
            ? reader.requireBool('abandonChange')
            : null;
    final bool force = params.containsKey('force') && params['force'] != null
        ? reader.requireBool('force')
        : false;
    final existing = coordinator.getCard(cardId);
    final bool effectiveAbandon =
        (existing != null && existing.state == BoardCardState.done)
            ? false
            : (explicitAbandon ?? true);

    final res = await coordinator.deleteCardWithCascade(
      cardId,
      abandonChange: effectiveAbandon,
      force: force,
    );
    if (!res.ok) {
      throwSyscallRpcError(
        res.error!,
        mapEnoentToInvalidParams: true,
      );
    }
    final value = res.value!;
    return <String, dynamic>{
      'deletedCardId': cardId,
      'cascadedArchivedCardIds': value.cascadedArchivedCardIds,
      if (value.clearedDependencyCardIds.isNotEmpty)
        'clearedDependencyCardIds': value.clearedDependencyCardIds,
      if (value.detachedChildCardIds.isNotEmpty)
        'detachedChildCardIds': value.detachedChildCardIds,
    };
  }

  /// Batch-deletes cards specified by `cardIds` and/or matching `states` (e.g. `["done"]`).
  Future<Map<String, dynamic>> onBoardBatchDelete(
    Map<String, dynamic> params,
  ) async {
    final resolved = await host.resolveAndRestoreBoardCoordinator(params);
    final coordinator = resolved.coordinator;
    final reader = AcpRpcParams(params);

    List<String>? cardIds;
    if (params.containsKey('cardIds') && params['cardIds'] != null) {
      final raw = params['cardIds'];
      if (raw is! List) {
        throw const JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: cardIds must be an array of strings.',
        );
      }
      cardIds = <String>[];
      for (final item in raw) {
        if (item is! String || item.trim().isEmpty) {
          throw const JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            'Invalid params: cardIds entries must be non-empty strings.',
          );
        }
        cardIds.add(item.trim());
      }
    }

    List<BoardCardState>? states;
    if (params.containsKey('states') && params['states'] != null) {
      final raw = params['states'];
      if (raw is! List) {
        throw const JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: states must be an array of state strings.',
        );
      }
      states = <BoardCardState>[];
      for (final item in raw) {
        if (item is! String || item.trim().isEmpty) {
          throw const JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            'Invalid params: states entries must be non-empty strings.',
          );
        }
        final parsed = BoardCardState.tryParse(item.trim());
        if (parsed == null) {
          throw JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            'EINVAL: INVALID_CARD_STATE: Unknown BoardCardState "$item".',
            data: const <String, dynamic>{
              'code': 'EINVAL',
              'reason': 'INVALID_CARD_STATE',
            },
          );
        }
        states.add(parsed);
      }
    }

    if ((cardIds == null || cardIds.isEmpty) &&
        (states == null || states.isEmpty)) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: either non-empty cardIds or states is required.',
      );
    }

    final bool abandonChange =
        params.containsKey('abandonChange') && params['abandonChange'] != null
            ? reader.requireBool('abandonChange')
            : true;
    final bool force = params.containsKey('force') && params['force'] != null
        ? reader.requireBool('force')
        : false;

    final res = await coordinator.batchDeleteCards(
      cardIds: cardIds,
      states: states,
      abandonChange: abandonChange,
      force: force,
    );
    if (!res.ok) {
      throwSyscallRpcError(res.error!);
    }
    return res.value!.toJson();
  }
}
