import 'dart:math';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';

import '../json_rpc_peer.dart';
import 'acp_rpc_params.dart';

/// Handles persistent Kanban board RPC methods ([D-912], [D-1311], [D-1314], [D-1412], [D-1818]).
///
/// Covers: `_fm_agent_os/board_list`, `_fm_agent_os/board_create`,
/// `_fm_agent_os/board_update`, `_fm_agent_os/board_reorder`,
/// `_fm_agent_os/board_decompose_preview`, `_fm_agent_os/board_batch_create`,
/// `_fm_agent_os/board_transition`, `_fm_agent_os/board_answer_input`,
/// `_fm_agent_os/board_run_review`, `_fm_agent_os/board_retry_integrate`,
/// `_fm_agent_os/board_archive`, `_fm_agent_os/board_delete`, and
/// `_fm_agent_os/board_plan_squash`.
class BoardRpcHandlers {
  const BoardRpcHandlers(this.host);

  final AcpServerHost host;

  static Map<String, dynamic> _cardJson(
    BoardCoordinator coordinator,
    BoardCard card,
  ) {
    return <String, dynamic>{
      ...card.toJson(),
      'unmetDependencyCardIds':
          coordinator.ledger.unmetDependencyCardIds(card.cardId),
    };
  }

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
        !acpPathsEqual(resolved.cwd!, coordinator.agentHomeDir!)) {
      mode = 'mode_c';
    } else {
      mode = 'mode_b';
    }

    final filtered = targetWorkspaceDirFilter == null
        ? List<BoardCard>.from(coordinator.cards)
        : coordinator.cards
            .where(
              (c) => acpPathsEqual(
                c.targetWorkspaceDir,
                targetWorkspaceDirFilter,
              ),
            )
            .toList(growable: false);
    filtered.sort(BoardCard.comparePriority);

    return <String, dynamic>{
      'mode': mode,
      'cards': filtered
          .map((c) => _cardJson(coordinator, c))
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

    String? canonicalAssignee = assigneePersonaId;
    String? canonicalReviewer = reviewerPersonaId;
    if (coordinator.isBotMode && coordinator.agentHomeDir != null) {
      if (assigneePersonaId != null) {
        canonicalAssignee = resolveExistingPersonaIdInBotHome(
          coordinator.agentHomeDir!,
          assigneePersonaId,
        );
        if (canonicalAssignee == null) {
          throw JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            'ENOENT: PERSONA_NOT_FOUND: Assignee persona "$assigneePersonaId" does not exist.',
            data: const <String, dynamic>{
              'code': 'ENOENT',
              'reason': 'PERSONA_NOT_FOUND',
            },
          );
        }
      }
      if (reviewerPersonaId != null) {
        canonicalReviewer = resolveExistingPersonaIdInBotHome(
          coordinator.agentHomeDir!,
          reviewerPersonaId,
        );
        if (canonicalReviewer == null) {
          throw JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            'ENOENT: PERSONA_NOT_FOUND: Reviewer persona "$reviewerPersonaId" does not exist.',
            data: const <String, dynamic>{
              'code': 'ENOENT',
              'reason': 'PERSONA_NOT_FOUND',
            },
          );
        }
      }
    }

    if (assignedModel != null) {
      final parsedModel = ModelIdentifier.parse(assignedModel);
      if (!parsedModel.ok) {
        throwSyscallRpcError(
          parsedModel.error!,
          mapEnoentToInvalidParams: true,
        );
      }
      final policy = host.resolvePolicyForBoardScope(
        agentHomeDir: coordinator.agentHomeDir,
        cwd: targetWorkspaceDir ?? coordinator.defaultTargetWorkspaceDir,
      );
      final policyErr = policy.validateModel(parsedModel.value!);
      if (policyErr != null) {
        throwSyscallRpcError(
          policyErr,
          mapEnoentToInvalidParams: true,
        );
      }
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
      'card': _cardJson(coordinator, card),
      'autoStarted': autoStart &&
          (card.assigneePersonaId != null || !coordinator.isBotMode),
    };
  }

  /// Transitions a Kanban board card through the kernel Segregation-of-Duties gate ([D-906], [D-912] §4.2, [D-1412]).
  Future<Map<String, dynamic>> onBoardTransition(
    Map<String, dynamic> params,
  ) async {
    final resolved = await host.resolveAndRestoreBoardCoordinator(params);
    final coordinator = resolved.coordinator;
    final reader = AcpRpcParams(params);

    final dispatchNextReady = reader.optionalBool(
      'dispatchNextReady',
      defaultValue: false,
    );
    final originChatContextId =
        reader.optionalNonEmptyString('originChatContextId');
    final originPersonaId = reader.optionalNonEmptyString('originPersonaId');
    final targetWorkspaceDirFilter =
        reader.optionalNonEmptyString('targetWorkspaceDirFilter');

    final cardId = reader.optionalNonEmptyString('cardId') ??
        reader.optionalNonEmptyString('taskId');
    if (cardId == null) {
      if (dispatchNextReady) {
        final nextRes = await coordinator.dispatchNextReadyCard(
          targetWorkspaceDirFilter: targetWorkspaceDirFilter,
          originChatContextId: originChatContextId,
          originPersonaId: originPersonaId,
        );
        if (!nextRes.ok) {
          throwSyscallRpcError(
            nextRes.error!,
            mapEnoentToInvalidParams: true,
          );
        }
        final card = nextRes.value!;
        return <String, dynamic>{
          'card': card.toJson(),
          'dispatchedNextReady': true,
        };
      }
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: cardId must be a non-empty string.',
      );
    }

    final rawToState = reader.requireString('toState');
    final toState = BoardCardState.tryParse(rawToState);
    if (toState == null) {
      throw JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'EINVAL: INVALID_CARD_STATE: Unknown BoardCardState "$rawToState".',
        data: const <String, dynamic>{
          'code': 'EINVAL',
          'reason': 'INVALID_CARD_STATE',
        },
      );
    }

    final actorType = reader.optionalEnum<BoardActorType>(
      'actorType',
      BoardActorType.values,
      (v) => v.name,
      defaultValue: BoardActorType.human,
      emptyAsNull: true,
      message:
          'Invalid params: unsupported actorType "${params['actorType']}". Expected "human", "bot", or "system".',
    )!;

    final actorPersonaId = reader.optionalNonEmptyString('actorPersonaId');
    final comment = reader.optionalString('comment');

    if (originChatContextId != null &&
        (toState == BoardCardState.ready ||
            toState == BoardCardState.inProgress)) {
      final existing = coordinator.getCard(cardId);
      if (existing != null &&
          (existing.originChatContextId == null ||
              existing.originChatContextId!.trim().isEmpty)) {
        await coordinator.updateCard(
          cardId: cardId,
          originChatContextId: originChatContextId,
          originPersonaId: originPersonaId ?? existing.originPersonaId,
          actorType: actorType,
          actorId: actorPersonaId ?? 'human',
        );
      }
    }

    final res = await coordinator.transitionCard(
      cardId: cardId,
      toState: toState,
      actorType: actorType,
      actorPersonaId: actorPersonaId,
      comment: comment,
    );
    if (!res.ok) {
      throwSyscallRpcError(
        res.error!,
        mapEnoentToInvalidParams: true,
      );
    }

    final outcome = res.value!;
    if (!coordinator.isBotMode &&
        outcome.card.assigneePersonaId == null &&
        (outcome.toState == BoardCardState.ready ||
            (outcome.fromState == BoardCardState.paused &&
                outcome.toState == BoardCardState.inProgress))) {
      coordinator.enqueueAutoDispatch(outcome.card.cardId);
    }

    BoardCard? nextDispatched;
    if (dispatchNextReady) {
      final nextRes = await coordinator.dispatchNextReadyCard(
        targetWorkspaceDirFilter: targetWorkspaceDirFilter,
        originChatContextId: originChatContextId,
        originPersonaId: originPersonaId,
      );
      if (nextRes.ok) {
        nextDispatched = nextRes.value;
      }
    }

    return <String, dynamic>{
      'card': outcome.card.toJson(),
      'fromState': outcome.fromState.wireValue,
      'toState': outcome.toState.wireValue,
      'wasRework': outcome.wasRework,
      'wasEscalatedToNeedsInput': outcome.wasEscalatedToNeedsInput,
      if (outcome.escalationReason != null)
        'escalationReason': outcome.escalationReason,
      if (nextDispatched != null) 'nextDispatchedCard': nextDispatched.toJson(),
    };
  }

  /// Continuously updates a Kanban card's metadata across all 10 states ([D-1402], [D-1412]).
  Future<Map<String, dynamic>> onBoardUpdate(
    Map<String, dynamic> params,
  ) async {
    final resolved = await host.resolveAndRestoreBoardCoordinator(params);
    final coordinator = resolved.coordinator;
    final reader = AcpRpcParams(params);

    final cardId = reader.optionalNonEmptyString('cardId') ??
        reader.optionalNonEmptyString('taskId');
    if (cardId == null) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: cardId must be a non-empty string.',
      );
    }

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
      if (rawAssignee != null &&
          coordinator.isBotMode &&
          coordinator.agentHomeDir != null) {
        final canonical = resolveExistingPersonaIdInBotHome(
          coordinator.agentHomeDir!,
          rawAssignee,
        );
        if (canonical == null) {
          throw JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            'ENOENT: PERSONA_NOT_FOUND: Assignee persona "$rawAssignee" does not exist.',
            data: const <String, dynamic>{
              'code': 'ENOENT',
              'reason': 'PERSONA_NOT_FOUND',
            },
          );
        }
        assigneeArg = canonical;
      } else {
        assigneeArg = rawAssignee;
      }
    }

    Object? reviewerArg = WorkspaceTaskLedger.unset;
    if (params.containsKey('reviewerPersonaId')) {
      final rawReviewer = reader.optionalNonEmptyString('reviewerPersonaId');
      if (rawReviewer != null &&
          coordinator.isBotMode &&
          coordinator.agentHomeDir != null) {
        final canonical = resolveExistingPersonaIdInBotHome(
          coordinator.agentHomeDir!,
          rawReviewer,
        );
        if (canonical == null) {
          throw JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            'ENOENT: PERSONA_NOT_FOUND: Reviewer persona "$rawReviewer" does not exist.',
            data: const <String, dynamic>{
              'code': 'ENOENT',
              'reason': 'PERSONA_NOT_FOUND',
            },
          );
        }
        reviewerArg = canonical;
      } else {
        reviewerArg = rawReviewer;
      }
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
        final parsedModel = ModelIdentifier.parse(rawModel);
        if (!parsedModel.ok) {
          throwSyscallRpcError(
            parsedModel.error!,
            mapEnoentToInvalidParams: true,
          );
        }
        final existingCard = coordinator.getCard(cardId);
        final scopeCwd = targetWorkspaceDir ??
            existingCard?.targetWorkspaceDir ??
            coordinator.defaultTargetWorkspaceDir;
        final policy = host.resolvePolicyForBoardScope(
          agentHomeDir: coordinator.agentHomeDir,
          cwd: scopeCwd,
        );
        final policyErr = policy.validateModel(parsedModel.value!);
        if (policyErr != null) {
          throwSyscallRpcError(policyErr, mapEnoentToInvalidParams: true);
        }
        modelArg = parsedModel.value!.canonicalId;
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
      'card': _cardJson(coordinator, res.value!),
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

  /// Generates a zero-side-effect structured subtask decomposition preview (`U-02`, [D-1408], [D-1412]).
  Future<Map<String, dynamic>> onBoardDecomposePreview(
    Map<String, dynamic> params,
  ) async {
    final resolved = await host.resolveAndRestoreBoardCoordinator(params);
    final coordinator = resolved.coordinator;
    final reader = AcpRpcParams(params);

    final sourceCardId = reader.optionalNonEmptyString('sourceCardId');
    final requirementText = reader.optionalString('requirementText');
    final analyzerPersonaId =
        reader.optionalNonEmptyString('analyzerPersonaId');
    final originChatContextId =
        reader.optionalNonEmptyString('originChatContextId');
    final modelOverride = reader.optionalModelId(
      'modelOverride',
      rejectEmpty: true,
    );
    final parsedEffort = reader.optionalReasoningEffort(
      'reasoningEffortOverride',
      emptyAsNull: true,
      fieldName: 'reasoningEffortOverride',
    );
    final reasoningEffortOverride = parsedEffort?.effort?.wireValue;
    final targetCwd = resolved.cwd ??
        host.activeWorkspaceCwd ??
        coordinator.defaultTargetWorkspaceDir;

    final res = await host.taskDecompositionService.generateDecompositionPreview(
      sourceCardId: sourceCardId,
      requirementText: requirementText,
      targetWorkspaceDir: targetCwd,
      agentHomeDir: coordinator.agentHomeDir,
      analyzerPersonaId: analyzerPersonaId,
      originChatContextId: originChatContextId,
      boardCoordinator: coordinator,
      modelOverride: modelOverride,
      reasoningEffortOverride: reasoningEffortOverride,
    );
    if (!res.ok) {
      throwSyscallRpcError(res.error!, mapEnoentToInvalidParams: true);
    }

    final nowMs = (host.config.clock ?? DateTime.now)()
        .toUtc()
        .millisecondsSinceEpoch;
    final rand = Random.secure()
        .nextInt(0xFFFF)
        .toRadixString(16)
        .padLeft(4, '0');
    final previewId = 'dec_${nowMs}_$rand';

    return <String, dynamic>{
      'preview': <String, dynamic>{
        'previewId': previewId,
        ...res.value!.toJson(),
      },
    };
  }

  /// Atomically validates and creates confirmed decomposition subtasks (`U-02`, [D-1408], [D-1412]).
  Future<Map<String, dynamic>> onBoardBatchCreate(
    Map<String, dynamic> params,
  ) async {
    final resolved = await host.resolveAndRestoreBoardCoordinator(params);
    final coordinator = resolved.coordinator;
    final reader = AcpRpcParams(params);

    final rawItems = reader.requireList('items');
    if (rawItems.isEmpty) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'EINVAL: EMPTY_DECOMPOSITION_COMMIT: items must contain at least one card.',
        data: <String, dynamic>{
          'code': 'EINVAL',
          'reason': 'EMPTY_DECOMPOSITION_COMMIT',
        },
      );
    }

    final sourceCardId = reader.optionalNonEmptyString('sourceCardId');
    final linkSourceAsParent = reader.optionalBool(
      'linkSourceAsParent',
      defaultValue: false,
    );
    final originChatContextId =
        reader.optionalNonEmptyString('originChatContextId');
    final originPersonaId = reader.optionalNonEmptyString('originPersonaId');
    final autoStartFirst = reader.optionalBool(
      'autoStartFirst',
      defaultValue: false,
    );

    final items = <BatchCreateCardItem>[];
    for (var i = 0; i < rawItems.length; i++) {
      final raw = rawItems[i];
      if (raw is! Map) {
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: items[$i] must be an object.',
        );
      }
      final itemMap = raw.map<String, dynamic>(
        (Object? k, Object? v) => MapEntry<String, dynamic>(k.toString(), v),
      );
      final ir = AcpRpcParams(
        itemMap,
        fieldFormatter: (k) => 'items[$i].$k',
      );
      final title = ir.requireString('title');
      final tempId = ir.optionalNonEmptyString('tempId');
      final description = ir.optionalString('description') ?? '';
      final acceptanceCriteria = ir.optionalString('acceptanceCriteria') ?? '';
      var assignee = ir.optionalNonEmptyString('assigneePersonaId');
      var reviewer = ir.optionalNonEmptyString('reviewerPersonaId');
      if (coordinator.isBotMode && coordinator.agentHomeDir != null) {
        if (assignee != null) {
          assignee = resolveExistingPersonaIdInBotHome(
                coordinator.agentHomeDir!,
                assignee,
              ) ??
              assignee;
        }
        if (reviewer != null) {
          reviewer = resolveExistingPersonaIdInBotHome(
                coordinator.agentHomeDir!,
                reviewer,
              ) ??
              reviewer;
        }
      }
      final targetWs = ir.optionalNonEmptyString('targetWorkspaceDir');
      final parentTaskId = ir.optionalNonEmptyString('parentTaskId');
      final stackOnTempId = ir.optionalNonEmptyString('stackOnTempId');
      final dependsOnCardIds = ir.optionalStringList(
            'dependsOnCardIds',
            trimItems: true,
            allowEmptyItems: false,
          ) ??
          const <String>[];
      final dependsOnTempIds = ir.optionalStringList(
            'dependsOnTempIds',
            trimItems: true,
            allowEmptyItems: false,
          ) ??
          const <String>[];
      final assignedModel = ir.optionalNonEmptyString('assignedModel');
      final parsedEffort = ir.optionalReasoningEffort(
        'assignedReasoningEffort',
        emptyAsNull: true,
        fieldName: 'items[$i].assignedReasoningEffort',
      );
      final maxReworks = ir.optionalInt('maxReworks');
      final maxReplans = ir.optionalInt('maxReplans');
      final budget = ir.optionalCardBudget('budget') ?? const CardBudget();
      final sortOrder = ir.optionalInt('sortOrder');
      final rawInitialState = ir.optionalNonEmptyString('initialState');
      BoardCardState? initialState;
      if (rawInitialState != null) {
        initialState = BoardCardState.tryParse(rawInitialState);
        if (initialState == null) {
          throw JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            'EINVAL: INVALID_CARD_STATE: Unknown BoardCardState "$rawInitialState" in items[$i].',
            data: const <String, dynamic>{
              'code': 'EINVAL',
              'reason': 'INVALID_CARD_STATE',
            },
          );
        }
      }

      items.add(
        BatchCreateCardItem(
          tempId: tempId,
          title: title,
          description: description,
          acceptanceCriteria: acceptanceCriteria,
          assigneePersonaId: assignee,
          reviewerPersonaId: reviewer,
          targetWorkspaceDir: targetWs,
          parentTaskId: parentTaskId,
          stackOnTempId: stackOnTempId,
          dependsOnCardIds: dependsOnCardIds,
          dependsOnTempIds: dependsOnTempIds,
          assignedModel: assignedModel,
          assignedReasoningEffort: parsedEffort?.effort?.wireValue,
          maxReworks: maxReworks ?? BoardCard.defaultMaxReworks,
          maxReplans: maxReplans ?? BoardCard.defaultMaxReplans,
          budget: budget,
          sortOrder: sortOrder,
          initialState: initialState,
        ),
      );
    }

    final policy = host.resolvePolicyForBoardScope(
      agentHomeDir: coordinator.agentHomeDir,
      cwd: resolved.cwd ?? coordinator.defaultTargetWorkspaceDir,
    );

    final res = await coordinator.batchCreateCards(
      items: items,
      sourceCardId: sourceCardId,
      linkSourceAsParent: linkSourceAsParent,
      originChatContextId: originChatContextId,
      originPersonaId: originPersonaId,
      autoStartFirst: autoStartFirst,
      defaultTargetWorkspaceDirOverride: resolved.cwd,
      modelPolicy: policy,
      personaExistsCheck: coordinator.isBotMode &&
              coordinator.agentHomeDir != null
          ? (id) =>
              resolveExistingPersonaIdInBotHome(
                coordinator.agentHomeDir!,
                id,
              ) !=
              null
          : null,
      actorType: BoardActorType.human,
      actorId: 'human',
    );
    if (!res.ok) {
      throwSyscallRpcError(res.error!, mapEnoentToInvalidParams: true);
    }

    final created = res.value!;
    String? autoStartedCardId;
    if (autoStartFirst && created.isNotEmpty) {
      final first = created.first;
      if (first.state == BoardCardState.ready &&
          !coordinator.isBotMode &&
          first.assigneePersonaId == null) {
        coordinator.enqueueAutoDispatch(first.cardId);
        autoStartedCardId = first.cardId;
      } else if (first.state == BoardCardState.ready &&
          first.assigneePersonaId != null) {
        autoStartedCardId = first.cardId;
      }
    }

    return <String, dynamic>{
      'cards': created
          .map((c) => _cardJson(coordinator, c))
          .toList(growable: false),
      'autoStartedCardId': autoStartedCardId,
    };
  }

  /// Answers a `needs_input` card prompt and resumes the underlying session across daemon restarts ([D-912] §4.2).
  Future<Map<String, dynamic>> onBoardAnswerInput(
    Map<String, dynamic> params,
  ) async {
    final resolved = await host.resolveAndRestoreBoardCoordinator(params);
    final coordinator = resolved.coordinator;
    final reader = AcpRpcParams(params);

    final cardId = reader.optionalNonEmptyString('cardId') ??
        reader.optionalNonEmptyString('taskId');
    if (cardId == null) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: cardId must be a non-empty string.',
      );
    }
    final answerText = reader.optionalString('answerText') ?? '';
    final selectedOption = reader.optionalNonEmptyString('selectedOption');
    final updatedBudget = reader.optionalCardBudget('updatedBudget');
    final continueRun = reader.optionalBool('continueRun', defaultValue: false);
    final wait = reader.optionalBool('wait', defaultValue: false);

    final res = await coordinator.answerCardInput(
      cardId: cardId,
      answerText: answerText,
      selectedOption: selectedOption,
      updatedBudget: updatedBudget,
      continueRun: continueRun,
      wait: wait,
    );
    if (!res.ok) {
      throwSyscallRpcError(
        res.error!,
        mapEnoentToInvalidParams: true,
      );
    }

    return <String, dynamic>{
      'card': res.value!.toJson(),
      'resumed': true,
      'waited': wait,
    };
  }

  /// Manually triggers or re-triggers automated review on a `review` card ([D-1511], [D-1513]).
  Future<Map<String, dynamic>> onBoardRunReview(
    Map<String, dynamic> params,
  ) async {
    final resolved = await host.resolveAndRestoreBoardCoordinator(params);
    final coordinator = resolved.coordinator;
    final reader = AcpRpcParams(params);

    final cardId = reader.optionalNonEmptyString('cardId') ??
        reader.optionalNonEmptyString('taskId');
    if (cardId == null) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: cardId must be a non-empty string.',
      );
    }
    final reviewerPersonaId = reader.optionalNonEmptyString('reviewerPersonaId');
    final wait = reader.optionalBool('wait', defaultValue: false);

    final res = await coordinator.triggerCardReview(
      cardId: cardId,
      reviewerPersonaId: reviewerPersonaId,
      wait: wait,
    );
    if (!res.ok) {
      throwSyscallRpcError(
        res.error!,
        mapEnoentToInvalidParams: true,
      );
    }

    return <String, dynamic>{
      'ok': true,
      'card': res.value!.toJson(),
      'waited': wait,
    };
  }

  /// Retries mainline integration for an escalated (`conflict` / `needs_input` / `blocked`)
  /// or unintegrated `done` card ([D-1810], [D-1818]).
  Future<Map<String, dynamic>> onBoardRetryIntegrate(
    Map<String, dynamic> params,
  ) async {
    final resolved = await host.resolveAndRestoreBoardCoordinator(params);
    final coordinator = resolved.coordinator;
    final reader = AcpRpcParams(params);
    final cardId = reader.requireCardId();
    final actorId = reader.optionalNonEmptyString('actorId') ?? 'user';

    final res = await coordinator.retryIntegrateCard(
      cardId: cardId,
      actorType: BoardActorType.human,
      actorId: actorId,
    );
    if (!res.ok) {
      throwSyscallRpcError(
        res.error!,
        mapEnoentToInvalidParams: true,
      );
    }

    return <String, dynamic>{
      'card': _cardJson(coordinator, res.value!),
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
      'card': _cardJson(coordinator, outcome.card),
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

  /// Squashes all integrated commits of a finalized plan into a single mainline commit
  /// with `ApprovalGate` (`session/request_permission`) confirmation and `AuditLogger` recording ([D-1815], [D-1818]).
  Future<Map<String, dynamic>> onBoardPlanSquash(
    Map<String, dynamic> params,
  ) async {
    final reader = AcpRpcParams(params);
    reader.requireString(
      'sessionId',
      message: 'Invalid params: sessionId is required.',
    );
    final planDir = reader.optionalNonEmptyString('planDir');
    final cardId = reader.optionalNonEmptyString('cardId') ??
        reader.optionalNonEmptyString('taskId');
    if (planDir == null && cardId == null) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: either planDir or cardId is required.',
      );
    }
    final message = reader.optionalString('message');

    final session = await host.requireOrReloadSession(params);
    final resolved = await host.resolveAndRestoreBoardCoordinator(params);
    final coordinator = resolved.coordinator;

    final res = await coordinator.squashPlanCommits(
      planDir: planDir,
      cardId: cardId,
      message: message,
      approvalGate: session.bootstrap.approvalGate,
      auditLogger: session.bootstrap.auditLogger,
      sessionId: session.sessionId,
      pid: session.bootstrap.pcb.pid,
    );
    if (!res.ok) {
      throwSyscallRpcError(
        res.error!,
        mapEnoentToInvalidParams: true,
      );
    }
    return res.value!.toJson();
  }
}
