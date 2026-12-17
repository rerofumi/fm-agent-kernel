import 'dart:math';

import '../core_deps.dart';
import '../domain/board_card.dart';
import '../ledger/board_coordinator.dart';
import '../ledger/board_ledger_models.dart';
import 'board_rpc_common.dart';
import 'kanban_rpc_params.dart';

/// Handles Kanban board decomposition preview, atomic batch creation, and plan squash RPCs ([D-1921]):
/// `board_decompose_preview`, `board_batch_create`, and `board_plan_squash`.
class BoardDecomposeSquashRpcHandlers {
  const BoardDecomposeSquashRpcHandlers({
    required this.systemHost,
    required this.service,
  });

  /// Daemon host services (session/policy/clock resolution).
  final SystemServiceHost systemHost;

  /// Board-scope resolution provided by `KanbanSystemService` ([D-2014]).
  final KanbanRpcServiceHost service;

  /// Board-scope host surface used by the handler bodies below.
  KanbanRpcServiceHost get host => service;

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
        systemHost.activeWorkspaceCwd ??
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

    final nowMs = systemHost.clock().toUtc().millisecondsSinceEpoch;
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
          .map((c) => BoardRpcCommon.cardJson(coordinator, c))
          .toList(growable: false),
      'autoStartedCardId': autoStartedCardId,
    };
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

    final session = await systemHost.requireOrReloadManagedSession(params);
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
