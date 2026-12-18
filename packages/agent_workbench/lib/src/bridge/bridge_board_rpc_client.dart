import 'dart:async';

import 'package:agent_wire/agent_wire.dart';

import '../kanban_wire_constants.dart';
import 'bridge_run_queue.dart';
import 'bridge_transport_state.dart';

/// Board, Stack, Diff, Squash, and Mainline Integration RPC sub-client ([D-1923]).
class BridgeBoardRpcClient {
  BridgeBoardRpcClient({
    required BridgeTransportState state,
    required BridgeRunQueue runQueue,
  })  : _state = state,
        _runQueue = runQueue;

  final BridgeTransportState _state;
  final BridgeRunQueue _runQueue;

  /// Creates a Kanban card via `_fm_agent_os/stack_create` (Mode A) or `_fm_agent_os/board_create`
  /// (Bot mode, with `-32601` fallback) and optionally enqueues execution ([D-916], [D-917]).
  Future<Map<String, dynamic>> createCard({
    String? taskId,
    required String title,
    String? description,
    String? parentTaskId,
    String? baseChangeId,
    String? model,
    String? reasoningEffort,
    String executionMode = 'single',
    bool autoStart = false,
    String? prompt,
  }) async {
    final normalizedEffort =
        _state.validateOptionalReasoningEffort(reasoningEffort);
    if (_state.isBotMode && _state.supportsBoardRpc) {
      return createBoardCard(
        cardId: taskId,
        title: title,
        description: description ?? prompt ?? title,
        acceptanceCriteria: description ?? prompt ?? title,
        parentTaskId: parentTaskId,
        assignedModel: model,
        assignedReasoningEffort: normalizedEffort,
        autoStart: autoStart,
      );
    }

    final sid = _state.requireSessionId();
    final raw = await _state.peer.sendRequest(
      WorkbenchKanbanMethods.stackCreate,
      <String, dynamic>{
        'sessionId': sid,
        if (taskId != null && taskId.isNotEmpty) 'taskId': taskId,
        'title': title,
        'description': ?description,
        if (parentTaskId != null && parentTaskId.isNotEmpty)
          'parentTaskId': parentTaskId,
        if (baseChangeId != null && baseChangeId.isNotEmpty)
          'baseChangeId': baseChangeId,
        if (model != null && model.isNotEmpty) 'model': model,
        'reasoningEffort': ?normalizedEffort,
      },
    );

    final result = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'task': raw};
    final createdTask = result['task'] is Map
        ? Map<String, dynamic>.from(result['task'] as Map)
        : result;
    final createdId = (createdTask['taskId'] as String?) ?? taskId ?? '';

    if (autoStart && createdId.isNotEmpty) {
      final runFuture = _runQueue.enqueueRun(
        taskId: createdId,
        prompt: (prompt != null && prompt.trim().isNotEmpty)
            ? prompt.trim()
            : (description != null && description.trim().isNotEmpty
                ? description.trim()
                : title),
        model: model,
        reasoningEffort: normalizedEffort,
        executionMode: executionMode,
      );
      unawaited(runFuture.catchError((_) => <String, dynamic>{}));
    }

    _state.emitEvent(<String, dynamic>{
      'type': 'card_created',
      'taskId': createdId,
    });
    return result;
  }

  /// Edits a file inside a card's workspace and cascades `update-stale` via `_fm_agent_os/stack_edit`.
  Future<Map<String, dynamic>> editCard({
    required String taskId,
    required String relativePath,
    required String content,
  }) async {
    final sid = _state.requireSessionId();
    final raw = await _state.peer.sendRequest(
      WorkbenchKanbanMethods.stackEdit,
      <String, dynamic>{
        'sessionId': sid,
        'taskId': taskId,
        'relativePath': relativePath,
        'content': content,
      },
    );
    _state.emitEvent(<String, dynamic>{
      'type': 'card_edited',
      'taskId': taskId,
    });
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'result': raw};
  }

  /// Triggers `_fm_agent_os/tx_squash` for the session or a specific card.
  Future<Map<String, dynamic>> squash({String? taskId, String? message}) async {
    final sid = _state.requireSessionId();
    final raw = await _state.peer.sendRequest(
      AcpMethods.txSquash,
      <String, dynamic>{
        'sessionId': sid,
        if (taskId != null && taskId.isNotEmpty) 'taskId': taskId,
        if (message != null && message.isNotEmpty) 'message': message,
      },
    );
    _state.emitEvent(<String, dynamic>{
      'type': 'squash_completed',
      'taskId': ?taskId,
    });
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'result': raw};
  }

  /// Triggers `_fm_agent_os/stack_sync`.
  Future<Map<String, dynamic>> syncStack({String? taskId}) async {
    final sid = _state.requireSessionId();
    final raw = await _state.peer.sendRequest(
      WorkbenchKanbanMethods.stackSync,
      <String, dynamic>{
        'sessionId': sid,
        if (taskId != null && taskId.isNotEmpty) 'taskId': taskId,
      },
    );
    _state.emitEvent(<String, dynamic>{'type': 'stack_synced'});
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'result': raw};
  }

  /// Fetches non-destructive `jj diff` and `conflictedFiles` via `_fm_agent_os/jj_diff`.
  Future<Map<String, dynamic>> getDiff({String? rev, String? taskId}) async {
    final sid = _state.requireSessionId();
    final raw = await _state.peer.sendRequest(
      AcpMethods.jjDiff,
      <String, dynamic>{
        'sessionId': sid,
        if (rev != null && rev.isNotEmpty) 'rev': rev,
        if (taskId != null && taskId.isNotEmpty) 'taskId': taskId,
      },
    );
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'diff': ''};
  }

  /// Creates a persistent board card via `_fm_agent_os/board_create`
  /// with transparent `-32601` fallback to `_fm_agent_os/stack_create` ([D-916] §2.3).
  Future<Map<String, dynamic>> createBoardCard({
    String? cardId,
    required String title,
    String? description,
    String? acceptanceCriteria,
    String? assigneePersonaId,
    String? reviewerPersonaId,
    String? targetWorkspaceDir,
    String? parentTaskId,
    List<String>? dependsOnCardIds,
    String? assignedModel,
    String? assignedReasoningEffort,
    bool autoStart = false,
    int? maxReworks,
    int? maxReplans,
    Map<String, dynamic>? budget,
    int? sortOrder,
    String? position,
    String? originChatContextId,
    String? originPersonaId,
  }) async {
    final sid = _state.requireSessionId();
    final normalizedEffort =
        _state.validateOptionalReasoningEffort(assignedReasoningEffort);
    final normalizedDeps = dependsOnCardIds
        ?.map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList(growable: false);
    if (!_state.supportsBoardRpc) {
      return createCard(
        taskId: cardId,
        title: title,
        description: description,
        parentTaskId: parentTaskId,
        model: assignedModel,
        reasoningEffort: normalizedEffort,
        autoStart: autoStart,
      );
    }

    try {
      final raw = await _state.peer.sendRequest(
        WorkbenchKanbanMethods.boardCreate,
        <String, dynamic>{
          'sessionId': sid,
          if (_state.isBotMode) 'agentHomeDir': _state.botHome,
          'cwd': _state.cwd,
          if (cardId != null && cardId.trim().isNotEmpty)
            'cardId': cardId.trim(),
          'title': title,
          'description': description ?? title,
          'acceptanceCriteria':
              (acceptanceCriteria != null && acceptanceCriteria.trim().isNotEmpty)
                  ? acceptanceCriteria.trim()
                  : (description != null && description.trim().isNotEmpty
                      ? description.trim()
                      : title),
          if (assigneePersonaId != null && assigneePersonaId.trim().isNotEmpty)
            'assigneePersonaId': assigneePersonaId.trim(),
          if (reviewerPersonaId != null && reviewerPersonaId.trim().isNotEmpty)
            'reviewerPersonaId': reviewerPersonaId.trim(),
          if (targetWorkspaceDir != null &&
              targetWorkspaceDir.trim().isNotEmpty)
            'targetWorkspaceDir': targetWorkspaceDir.trim(),
          if (parentTaskId != null && parentTaskId.trim().isNotEmpty)
            'parentTaskId': parentTaskId.trim(),
          'dependsOnCardIds': ?normalizedDeps,
          if (assignedModel != null && assignedModel.trim().isNotEmpty)
            'assignedModel': assignedModel.trim(),
          'assignedReasoningEffort': ?normalizedEffort,
          'autoStart': autoStart,
          'maxReworks': ?maxReworks,
          'maxReplans': ?maxReplans,
          'budget': ?budget,
          'sortOrder': ?sortOrder,
          if (position != null && position.trim().isNotEmpty)
            'position': position.trim(),
          if (originChatContextId != null &&
              originChatContextId.trim().isNotEmpty)
            'originChatContextId': originChatContextId.trim(),
          if (originPersonaId != null && originPersonaId.trim().isNotEmpty)
            'originPersonaId': originPersonaId.trim(),
        },
      );
      final result = raw is Map
          ? Map<String, dynamic>.from(raw)
          : <String, dynamic>{'card': raw};
      if (result['card'] is Map) {
        final normalized = BridgeTransportState.normalizeCard(
          Map<String, dynamic>.from(result['card'] as Map),
        );
        result['card'] = normalized;
        result.putIfAbsent('task', () => normalized);
      }
      final createdId = (result['card'] is Map
              ? ((result['card'] as Map)['cardId'] as String?)
              : null) ??
          cardId ??
          '';
      _state.emitEvent(<String, dynamic>{
        'type': 'card_created',
        'taskId': createdId,
        'cardId': createdId,
      });
      return result;
    } on WireJsonRpcException catch (e) {
      if (e.code == WireJsonRpcErrorCodes.methodNotFound) {
        _state.supportsBoardRpc = false;
        return createCard(
          taskId: cardId,
          title: title,
          description: description,
          parentTaskId: parentTaskId,
          model: assignedModel,
          reasoningEffort: normalizedEffort,
          autoStart: autoStart,
        );
      }
      rethrow;
    }
  }

  /// Updates an existing board card via `_fm_agent_os/board_update` ([D-1412], [D-1416], [D-1820]).
  Future<Map<String, dynamic>> updateBoardCard(
    Map<String, dynamic> patch,
  ) async {
    final sid = _state.requireSessionId();
    final payload = Map<String, dynamic>.from(patch);
    payload.putIfAbsent('sessionId', () => sid);
    if (_state.isBotMode) {
      payload.putIfAbsent('agentHomeDir', () => _state.botHome);
    }
    payload.putIfAbsent('cwd', () => _state.cwd);
    if ((payload['cardId'] == null ||
            (payload['cardId'] is String &&
                (payload['cardId'] as String).trim().isEmpty)) &&
        payload['taskId'] is String &&
        (payload['taskId'] as String).trim().isNotEmpty) {
      payload['cardId'] = (payload['taskId'] as String).trim();
    }
    if (payload.containsKey('dependsOnCardIds') &&
        payload['dependsOnCardIds'] != null) {
      payload['dependsOnCardIds'] = BridgeTransportState.validateStringList(
        payload['dependsOnCardIds'],
        fieldName: 'dependsOnCardIds',
      );
    }

    final raw = await _state.peer.sendRequest(
      WorkbenchKanbanMethods.boardUpdate,
      payload,
    );
    final result = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'ok': true};
    if (result['card'] is Map) {
      result['card'] = BridgeTransportState.normalizeCard(
        Map<String, dynamic>.from(result['card'] as Map),
      );
    }
    return result;
  }

  /// Reorders board cards via `_fm_agent_os/board_reorder` ([D-1412], [D-1416]).
  Future<Map<String, dynamic>> reorderBoardCards(
    Map<String, dynamic> params,
  ) async {
    final sid = _state.requireSessionId();
    final payload = Map<String, dynamic>.from(params);
    payload.putIfAbsent('sessionId', () => sid);
    if (_state.isBotMode) {
      payload.putIfAbsent('agentHomeDir', () => _state.botHome);
    }
    payload.putIfAbsent('cwd', () => _state.cwd);

    final raw = await _state.peer.sendRequest(
      WorkbenchKanbanMethods.boardReorder,
      payload,
    );
    final result = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'cards': const <Map<String, dynamic>>[]};
    if (result['cards'] is List) {
      result['cards'] = (result['cards'] as List)
          .whereType<Map<dynamic, dynamic>>()
          .map(
            (e) =>
                BridgeTransportState.normalizeCard(Map<String, dynamic>.from(e)),
          )
          .toList(growable: false);
    }
    return result;
  }

  /// Generates a read-only task decomposition preview via `_fm_agent_os/board_decompose_preview` ([D-1412], [D-1416]).
  Future<Map<String, dynamic>> decomposeBoardPreview(
    Map<String, dynamic> params,
  ) async {
    final sid = _state.requireSessionId();
    final payload = Map<String, dynamic>.from(params);
    payload.putIfAbsent('sessionId', () => sid);
    if (_state.isBotMode) {
      payload.putIfAbsent('agentHomeDir', () => _state.botHome);
    }
    payload.putIfAbsent('cwd', () => _state.cwd);

    final raw = await _state.peer.sendRequest(
      WorkbenchKanbanMethods.boardDecomposePreview,
      payload,
    );
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'preview': const <String, dynamic>{}};
  }

  /// Batch-creates board cards from a confirmed decomposition preview via `_fm_agent_os/board_batch_create` ([D-1412], [D-1416], [D-1820]).
  Future<Map<String, dynamic>> batchCreateBoardCards(
    Map<String, dynamic> params,
  ) async {
    final sid = _state.requireSessionId();
    final payload = Map<String, dynamic>.from(params);
    payload.putIfAbsent('sessionId', () => sid);
    if (_state.isBotMode) {
      payload.putIfAbsent('agentHomeDir', () => _state.botHome);
    }
    payload.putIfAbsent('cwd', () => _state.cwd);
    if (payload['items'] is List) {
      final normalizedItems = <Object?>[];
      for (final rawItem in (payload['items'] as List)) {
        if (rawItem is! Map) {
          normalizedItems.add(rawItem);
          continue;
        }
        final item = Map<String, dynamic>.from(rawItem);
        if (item.containsKey('dependsOnCardIds') &&
            item['dependsOnCardIds'] != null) {
          item['dependsOnCardIds'] = BridgeTransportState.validateStringList(
            item['dependsOnCardIds'],
            fieldName: 'items[].dependsOnCardIds',
          );
        }
        normalizedItems.add(item);
      }
      payload['items'] = normalizedItems;
    }

    final raw = await _state.peer.sendRequest(
      WorkbenchKanbanMethods.boardBatchCreate,
      payload,
    );
    final result = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'cards': const <Map<String, dynamic>>[]};
    if (result['cards'] is List) {
      result['cards'] = (result['cards'] as List)
          .whereType<Map<dynamic, dynamic>>()
          .map(
            (e) =>
                BridgeTransportState.normalizeCard(Map<String, dynamic>.from(e)),
          )
          .toList(growable: false);
    }
    return result;
  }

  /// Transitions a card state via `_fm_agent_os/board_transition` ([D-912]).
  Future<Map<String, dynamic>> transitionBoardCard({
    required String cardId,
    required String toState,
    String? comment,
    String actorType = 'human',
    String? actorPersonaId,
    String? originChatContextId,
    String? originPersonaId,
    bool? dispatchNextReady,
  }) async {
    final sid = _state.requireSessionId();
    final raw = await _state.peer.sendRequest(
      WorkbenchKanbanMethods.boardTransition,
      <String, dynamic>{
        'sessionId': sid,
        if (_state.isBotMode) 'agentHomeDir': _state.botHome,
        'cwd': _state.cwd,
        'cardId': cardId,
        'toState': toState,
        'comment': ?comment,
        'actorType': actorType,
        if (actorPersonaId != null && actorPersonaId.trim().isNotEmpty)
          'actorPersonaId': actorPersonaId.trim(),
        if (originChatContextId != null &&
            originChatContextId.trim().isNotEmpty)
          'originChatContextId': originChatContextId.trim(),
        if (originPersonaId != null && originPersonaId.trim().isNotEmpty)
          'originPersonaId': originPersonaId.trim(),
        'dispatchNextReady': ?dispatchNextReady,
      },
    );
    final result = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'ok': true};
    if (result['card'] is Map) {
      result['card'] = BridgeTransportState.normalizeCard(
        Map<String, dynamic>.from(result['card'] as Map),
      );
    }
    return result;
  }

  /// Explicitly dispatches a `ready` card via `_fm_agent_os/board_dispatch` ([D-2101]).
  Future<Map<String, dynamic>> dispatchBoardCard({
    required String cardId,
    String? originChatContextId,
    String? originPersonaId,
  }) async {
    final trimmedCardId = cardId.trim();
    if (trimmedCardId.isEmpty) {
      throw const FormatException('Missing required "cardId".');
    }
    final sid = _state.requireSessionId();
    final raw = await _state.peer.sendRequest(
      WorkbenchKanbanMethods.boardDispatch,
      <String, dynamic>{
        'sessionId': sid,
        if (_state.isBotMode) 'agentHomeDir': _state.botHome,
        'cwd': _state.cwd,
        'cardId': trimmedCardId,
        if (originChatContextId != null &&
            originChatContextId.trim().isNotEmpty)
          'originChatContextId': originChatContextId.trim(),
        if (originPersonaId != null && originPersonaId.trim().isNotEmpty)
          'originPersonaId': originPersonaId.trim(),
      },
    );
    final result = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'ok': true};
    if (result['card'] is Map) {
      result['card'] = BridgeTransportState.normalizeCard(
        Map<String, dynamic>.from(result['card'] as Map),
      );
    }
    return result;
  }

  /// Answers a `needs_input` card prompt and resumes its session via `_fm_agent_os/board_answer_input` ([D-912], [D-1514]).
  Future<Map<String, dynamic>> answerBoardInput({
    required String cardId,
    String answerText = '',
    String? selectedOption,
    Map<String, dynamic>? updatedBudget,
    bool continueRun = false,
    bool wait = false,
  }) async {
    final sid = _state.requireSessionId();
    final raw = await _state.peer.sendRequest(
      WorkbenchKanbanMethods.boardAnswerInput,
      <String, dynamic>{
        'sessionId': sid,
        if (_state.isBotMode) 'agentHomeDir': _state.botHome,
        'cwd': _state.cwd,
        'cardId': cardId,
        'answerText': answerText,
        if (selectedOption != null && selectedOption.trim().isNotEmpty)
          'selectedOption': selectedOption.trim(),
        'updatedBudget': ?updatedBudget,
        'continueRun': continueRun,
        'wait': wait,
      },
    );
    final result = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'ok': true};
    if (result['card'] is Map) {
      result['card'] = BridgeTransportState.normalizeCard(
        Map<String, dynamic>.from(result['card'] as Map),
      );
    }
    return result;
  }

  /// Triggers or re-triggers automated review on a `Review` card via `_fm_agent_os/board_run_review` ([D-1513], [D-1514]).
  Future<Map<String, dynamic>> triggerBoardReview({
    required String cardId,
    String? reviewerPersonaId,
    bool wait = false,
  }) async {
    final trimmedCardId = cardId.trim();
    if (trimmedCardId.isEmpty) {
      throw const FormatException('Missing required "cardId".');
    }
    final sid = _state.requireSessionId();
    final trimmedReviewer = reviewerPersonaId?.trim();
    final raw = await _state.peer.sendRequest(
      WorkbenchKanbanMethods.boardRunReview,
      <String, dynamic>{
        'sessionId': sid,
        if (_state.isBotMode) 'agentHomeDir': _state.botHome,
        'cwd': _state.cwd,
        'cardId': trimmedCardId,
        if (trimmedReviewer != null && trimmedReviewer.isNotEmpty)
          'reviewerPersonaId': trimmedReviewer,
        'wait': wait,
      },
    );
    final result = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'ok': true, 'waited': wait};
    if (result['card'] is Map) {
      result['card'] = BridgeTransportState.normalizeCard(
        Map<String, dynamic>.from(result['card'] as Map),
      );
    }
    return result;
  }

  /// Retries mainline integration for a resolved post-approval escalated or done card
  /// via `_fm_agent_os/board_retry_integrate` ([D-1820]).
  Future<Map<String, dynamic>> boardRetryIntegrate({
    required String cardId,
    String actorId = 'user',
  }) async {
    final trimmedCardId = cardId.trim();
    if (trimmedCardId.isEmpty) {
      throw const FormatException('Missing required "cardId".');
    }
    final sid = _state.requireSessionId();
    final trimmedActorId = actorId.trim();
    final raw = await _state.peer.sendRequest(
      WorkbenchKanbanMethods.boardRetryIntegrate,
      <String, dynamic>{
        'sessionId': sid,
        if (_state.isBotMode) 'agentHomeDir': _state.botHome,
        'cwd': _state.cwd,
        'cardId': trimmedCardId,
        'actorId': trimmedActorId.isNotEmpty ? trimmedActorId : 'user',
      },
    );
    final result = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'ok': true};
    if (result['card'] is Map) {
      result['card'] = BridgeTransportState.normalizeCard(
        Map<String, dynamic>.from(result['card'] as Map),
      );
    }
    return result;
  }

  /// Archives a card's isolated Jujutsu workspace via `_fm_agent_os/board_archive` ([D-1820]).
  Future<Map<String, dynamic>> boardArchive({
    required String cardId,
    bool abandonChange = false,
  }) async {
    final trimmedCardId = cardId.trim();
    if (trimmedCardId.isEmpty) {
      throw const FormatException('Missing required "cardId".');
    }
    final sid = _state.requireSessionId();
    final raw = await _state.peer.sendRequest(
      WorkbenchKanbanMethods.boardArchive,
      <String, dynamic>{
        'sessionId': sid,
        if (_state.isBotMode) 'agentHomeDir': _state.botHome,
        'cwd': _state.cwd,
        'cardId': trimmedCardId,
        'abandonChange': abandonChange,
      },
    );
    final result = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'ok': true};
    if (result['card'] is Map) {
      result['card'] = BridgeTransportState.normalizeCard(
        Map<String, dynamic>.from(result['card'] as Map),
      );
    }
    return result;
  }

  /// Deletes a board card via `_fm_agent_os/board_delete` ([D-1820]).
  Future<Map<String, dynamic>> boardDelete({
    required String cardId,
    bool? abandonChange,
    bool? force,
  }) async {
    final trimmedCardId = cardId.trim();
    if (trimmedCardId.isEmpty) {
      throw const FormatException('Missing required "cardId".');
    }
    final sid = _state.requireSessionId();
    final raw = await _state.peer.sendRequest(
      WorkbenchKanbanMethods.boardDelete,
      <String, dynamic>{
        'sessionId': sid,
        if (_state.isBotMode) 'agentHomeDir': _state.botHome,
        'cwd': _state.cwd,
        'cardId': trimmedCardId,
        'abandonChange': ?abandonChange,
        'force': ?force,
      },
    );
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{
            'deletedCardId': trimmedCardId,
            'cascadedArchivedCardIds': const <String>[],
          };
  }

  /// Batch-deletes board cards by `cardIds` and/or `states` via `_fm_agent_os/board_batch_delete`.
  Future<Map<String, dynamic>> boardBatchDelete({
    List<String>? cardIds,
    List<String>? states,
    bool? abandonChange,
    bool? force,
  }) async {
    final trimmedIds = cardIds
        ?.map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toList(growable: false);
    final trimmedStates = states
        ?.map((st) => st.trim())
        .where((st) => st.isNotEmpty)
        .toList(growable: false);
    if ((trimmedIds == null || trimmedIds.isEmpty) &&
        (trimmedStates == null || trimmedStates.isEmpty)) {
      throw const FormatException(
        'Requires at least one of non-empty "cardIds" or "states".',
      );
    }
    final sid = _state.requireSessionId();
    final raw = await _state.peer.sendRequest(
      WorkbenchKanbanMethods.boardBatchDelete,
      <String, dynamic>{
        'sessionId': sid,
        if (_state.isBotMode) 'agentHomeDir': _state.botHome,
        'cwd': _state.cwd,
        if (trimmedIds != null && trimmedIds.isNotEmpty) 'cardIds': trimmedIds,
        if (trimmedStates != null && trimmedStates.isNotEmpty)
          'states': trimmedStates,
        'abandonChange': ?abandonChange,
        'force': ?force,
      },
    );
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{
            'deletedCardIds': const <String>[],
            'deletedCount': 0,
            'failedCards': const <Map<String, dynamic>>[],
            'failedCount': 0,
            'cascadedArchivedCardIds': const <String>[],
          };
  }

  /// Squashes all integrated commits of a plan into a single mainline commit
  /// with human `ApprovalGate` confirmation via `_fm_agent_os/board_plan_squash` ([D-1820]).
  Future<Map<String, dynamic>> boardPlanSquash({
    String? planDir,
    String? cardId,
    String? message,
  }) async {
    final trimmedPlanDir = planDir?.trim();
    final trimmedCardId = cardId?.trim();
    final trimmedMessage = message?.trim();
    if ((trimmedPlanDir == null || trimmedPlanDir.isEmpty) &&
        (trimmedCardId == null || trimmedCardId.isEmpty)) {
      throw const FormatException(
        'Requires at least one of "planDir" or "cardId".',
      );
    }
    final sid = _state.requireSessionId();
    final raw = await _state.peer.sendRequest(
      WorkbenchKanbanMethods.boardPlanSquash,
      <String, dynamic>{
        'sessionId': sid,
        if (_state.isBotMode) 'agentHomeDir': _state.botHome,
        'cwd': _state.cwd,
        if (trimmedPlanDir != null && trimmedPlanDir.isNotEmpty)
          'planDir': trimmedPlanDir,
        if (trimmedCardId != null && trimmedCardId.isNotEmpty)
          'cardId': trimmedCardId,
        if (trimmedMessage != null && trimmedMessage.isNotEmpty)
          'message': trimmedMessage,
      },
    );
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'ok': true};
  }
}
