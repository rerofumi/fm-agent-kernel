import '../core_deps.dart';
import '../domain/board_card.dart';
import 'board_rpc_common.dart';
import 'kanban_rpc_params.dart';

/// Handles Kanban board workflow transition, human input answer, review, and integration retry RPCs ([D-1921]):
/// `board_transition`, `board_answer_input`, `board_run_review`, and `board_retry_integrate`.
class BoardWorkflowRpcHandlers {
  const BoardWorkflowRpcHandlers({
    required this.systemHost,
    required this.service,
  });

  /// Daemon host services (session/policy/clock resolution).
  final SystemServiceHost systemHost;

  /// Board-scope resolution provided by `KanbanSystemService` ([D-2014]).
  final KanbanRpcServiceHost service;

  /// Board-scope host surface used by the handler bodies below.
  KanbanRpcServiceHost get host => service;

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

  /// Explicitly dispatches a `ready` card via `board_dispatch` ([D-2101], [D-2102]).
  Future<Map<String, dynamic>> onBoardDispatch(
    Map<String, dynamic> params,
  ) async {
    final resolved = await host.resolveAndRestoreBoardCoordinator(params);
    final coordinator = resolved.coordinator;
    final reader = AcpRpcParams(params);
    final cardId = reader.optionalNonEmptyString('cardId') ??
        reader.optionalNonEmptyString('taskId');
    if (cardId == null || cardId.trim().isEmpty) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: cardId must be a non-empty string.',
      );
    }
    final originChatContextId =
        reader.optionalNonEmptyString('originChatContextId');
    final originPersonaId = reader.optionalNonEmptyString('originPersonaId');

    final res = await coordinator.dispatchCard(
      cardId: cardId.trim(),
      originChatContextId: originChatContextId,
      originPersonaId: originPersonaId,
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
      'dispatched': outcome.dispatched,
      'alreadyActive': outcome.alreadyActive,
    };
  }

  /// Answers a `needs_input` card prompt and resumes the underlying session across daemon restarts ([D-912] §4.2).
  Future<Map<String, dynamic>> onBoardAnswerInput(
    Map<String, dynamic> params,
  ) async {
    final resolved = await host.resolveAndRestoreBoardCoordinator(params);
    final coordinator = resolved.coordinator;
    final reader = AcpRpcParams(params);

    final cardId = reader.requireCardId();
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

    final cardId = reader.requireCardId();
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
      'card': BoardRpcCommon.cardJson(coordinator, res.value!),
    };
  }
}
