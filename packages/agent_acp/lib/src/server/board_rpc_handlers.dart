import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';

import '../json_rpc_peer.dart';
import 'acp_rpc_params.dart';

/// Handles persistent Kanban board RPC methods ([D-912], [D-1311], [D-1314]).
///
/// Covers: `_fm_agent_os/board_list`, `_fm_agent_os/board_create`,
/// `_fm_agent_os/board_transition`, and `_fm_agent_os/board_answer_input`.
class BoardRpcHandlers {
  const BoardRpcHandlers(this.host);

  final AcpServerHost host;

  /// Lists all persistent Kanban board cards, automatically restoring & reconciling on first access ([D-912] §4.2).
  Future<Map<String, dynamic>> onBoardList(Map<String, dynamic> params) async {
    final resolved = await host.resolveAndRestoreBoardCoordinator(params);
    final coordinator = resolved.coordinator;
    final String mode;
    if (!coordinator.isBotMode) {
      mode = 'mode_a';
    } else if (resolved.cwd != null &&
        !acpPathsEqual(resolved.cwd!, coordinator.agentHomeDir!)) {
      mode = 'mode_c';
    } else {
      mode = 'mode_b';
    }

    return <String, dynamic>{
      'mode': mode,
      'cards': coordinator.cards.map((c) => c.toJson()).toList(growable: false),
      'isIdle': coordinator.isIdle,
      'activeCardRuns': coordinator.activeCardRunCount,
      'queuedCardEvents': coordinator.queuedCardEventCount,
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
      'card': card.toJson(),
      'autoStarted': autoStart &&
          (card.assigneePersonaId != null || !coordinator.isBotMode),
    };
  }

  /// Transitions a Kanban board card through the kernel Segregation-of-Duties gate ([D-906], [D-912] §4.2).
  Future<Map<String, dynamic>> onBoardTransition(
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

    return <String, dynamic>{
      'card': outcome.card.toJson(),
      'fromState': outcome.fromState.wireValue,
      'toState': outcome.toState.wireValue,
      'wasRework': outcome.wasRework,
      'wasEscalatedToNeedsInput': outcome.wasEscalatedToNeedsInput,
      if (outcome.escalationReason != null)
        'escalationReason': outcome.escalationReason,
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
    final wait = reader.optionalBool('wait', defaultValue: false);

    final res = await coordinator.answerCardInput(
      cardId: cardId,
      answerText: answerText,
      selectedOption: selectedOption,
      updatedBudget: updatedBudget,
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
}
