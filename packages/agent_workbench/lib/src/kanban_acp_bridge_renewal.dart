part of 'kanban_acp_bridge.dart';

/// Renewal Pure-Wire RPC methods on [KanbanAcpBridge] ([D-1416]).
extension KanbanAcpBridgeRenewalRpc on KanbanAcpBridge {
  /// Browses local host directories via `_fm_agent_os/workspace_browse` ([D-1411], [D-1416]).
  Future<Map<String, dynamic>> browseWorkspace({String? path}) async {
    final sid = _requireSessionId();
    final trimmedPath = path?.trim();
    final raw = await _peer.sendRequest(
      '_fm_agent_os/workspace_browse',
      <String, dynamic>{
        'sessionId': sid,
        if (trimmedPath != null && trimmedPath.isNotEmpty) 'path': trimmedPath,
      },
    );
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'entries': const <Map<String, dynamic>>[]};
  }

  /// Dynamically switches active `cwd` and/or `botHome` via `_fm_agent_os/workspace_switch`
  /// without restarting the daemon ([D-1411], [D-1416]).
  ///
  /// On RPC failure, `_cwd`, `_botHome`, and `_sessionsByActorKey` remain untouched.
  Future<Map<String, dynamic>> switchWorkspace({
    String? cwd,
    String? botHome,
    bool initJjIfMissing = false,
    bool detachBotHome = false,
    bool cancelActiveChat = true,
  }) async {
    final sid = _requireSessionId();
    final params = <String, dynamic>{
      'sessionId': sid,
      if (cwd != null && cwd.trim().isNotEmpty) 'cwd': cwd.trim(),
      if (botHome != null) 'agentHomeDir': botHome.trim(),
      if (detachBotHome) 'detachBotHome': true,
      'initJjIfMissing': initJjIfMissing,
      'cancelActiveChat': cancelActiveChat,
    };

    final raw = await _peer.sendRequest('_fm_agent_os/workspace_switch', params);
    final res = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'ok': true};

    final wasBotMode = isBotMode;
    final nextCwd = res['cwd'];
    if (nextCwd is String && nextCwd.trim().isNotEmpty) {
      _cwd = nextCwd.trim();
    }
    if (res.containsKey('agentHomeDir')) {
      final nextHome = res['agentHomeDir'];
      _botHome = (nextHome is String && nextHome.trim().isNotEmpty)
          ? nextHome.trim()
          : null;
    }
    if (res['jjChangeId'] is String) {
      _jjChangeId = res['jjChangeId'] as String;
    }
    if (res['jjOpId'] is String) {
      _jjOpId = res['jjOpId'] as String;
    }
    if (res['needsBootstrap'] is bool) {
      _needsBootstrap = res['needsBootstrap'] as bool;
      _primaryRunPhase = _needsBootstrap ? 'bootstrap' : 'task';
    }
    _recordRecentWorkspace(_cwd);
    _isGroupChatActive = false;

    // Clear idle non-primary actor session caches so subsequent chats bind to the new scope.
    _sessionsByActorKey.clear();
    _actorBySessionId.clear();

    if (wasBotMode != isBotMode) {
      _knownPersonaIds
        ..clear()
        ..add('default');
      await _reopenPrimarySessionAfterModeSwitch();
    } else if (_sessionId != null && _sessionId!.isNotEmpty) {
      if (isBotMode) {
        _sessionsByActorKey[KanbanAcpBridge._actorKey('default', _primaryContextId)] =
            _sessionId!;
        _actorBySessionId[_sessionId!] = <String, String>{
          'personaId': 'default',
          'contextId': _primaryContextId,
          'runPhase': _primaryRunPhase ?? (_needsBootstrap ? 'bootstrap' : 'task'),
        };
      } else {
        _actorBySessionId[_sessionId!] = <String, String>{
          'personaId': 'mode_a',
          'contextId': 'chat:direct:mode_a',
          'runPhase': 'task',
        };
      }
    }

    _emitEvent(<String, dynamic>{
      ...res,
      'type': 'workspace_switched',
    });
    return res;
  }

  /// Fetches persisted single or group chat timeline history via `_fm_agent_os/chat_history` ([D-1415], [D-1416]).
  Future<Map<String, dynamic>> getChatHistory({
    required String mode,
    String? personaId,
    int limit = 200,
  }) async {
    final sid = _requireSessionId();
    final trimmedPersona = personaId?.trim();
    final raw = await _peer.sendRequest(
      '_fm_agent_os/chat_history',
      <String, dynamic>{
        'sessionId': sid,
        if (isBotMode) 'agentHomeDir': _botHome,
        'cwd': _cwd,
        'mode': mode,
        if (trimmedPersona != null && trimmedPersona.isNotEmpty)
          'personaId': trimmedPersona,
        'limit': limit,
      },
    );
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{
            'mode': mode,
            'entries': const <Map<String, dynamic>>[],
          };
  }

  /// Sends a group chat turn via `_fm_agent_os/group_chat_send` ([D-1415], [D-1416]).
  Future<Map<String, dynamic>> sendGroupChat({
    required String message,
    List<Map<String, dynamic>> images = const <Map<String, dynamic>>[],
    int maxBotTurns = 6,
    String? defaultResponderPersonaId,
    bool interrupt = false,
  }) async {
    final sid = _requireSessionId();
    final trimmedMessage = message.trim();
    if (trimmedMessage.isEmpty && images.isEmpty) {
      throw const WireJsonRpcException(
        WireJsonRpcErrorCodes.invalidParams,
        'Group chat message must not be empty.',
      );
    }
    final trimmedDefaultResponder = defaultResponderPersonaId?.trim();
    _isGroupChatActive = true;
    try {
      final raw = await _peer.sendRequest(
        '_fm_agent_os/group_chat_send',
        <String, dynamic>{
          'sessionId': sid,
          if (isBotMode) 'agentHomeDir': _botHome,
          'cwd': _cwd,
          'message': trimmedMessage,
          if (images.isNotEmpty)
            'images': <Map<String, dynamic>>[
              for (final img in images)
                <String, dynamic>{
                  'mimeType': img['mimeType'] as String,
                  'data': img['data'] as String,
                },
            ],
          'maxBotTurns': maxBotTurns,
          if (trimmedDefaultResponder != null &&
              trimmedDefaultResponder.isNotEmpty)
            'defaultResponderPersonaId': trimmedDefaultResponder,
          'interrupt': interrupt,
        },
      );
      return raw is Map
          ? Map<String, dynamic>.from(raw)
          : <String, dynamic>{'ok': true};
    } finally {
      _isGroupChatActive = false;
    }
  }

  /// Cancels an active group chat round via `_fm_agent_os/group_chat_cancel` ([D-1415], [D-1416]).
  Future<Map<String, dynamic>> cancelGroupChat() async {
    final sid = _requireSessionId();
    final raw = await _peer.sendRequest(
      '_fm_agent_os/group_chat_cancel',
      <String, dynamic>{
        'sessionId': sid,
        if (isBotMode) 'agentHomeDir': _botHome,
      },
    );
    _isGroupChatActive = false;
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'ok': true, 'cancelled': true};
  }

  static List<String> _validateStringList(
    Object? raw, {
    required String fieldName,
  }) {
    if (raw is! List) {
      throw FormatException('Field "$fieldName" must be an array of strings.');
    }
    final result = <String>[];
    final seen = <String>{};
    for (final entry in raw) {
      if (entry is! String) {
        throw FormatException(
          'Each entry of "$fieldName" must be a string.',
        );
      }
      final trimmed = entry.trim();
      if (trimmed.isNotEmpty && seen.add(trimmed)) {
        result.add(trimmed);
      }
    }
    return result;
  }

  /// Updates an existing board card via `_fm_agent_os/board_update` ([D-1412], [D-1416], [D-1820]).
  Future<Map<String, dynamic>> updateBoardCard(
    Map<String, dynamic> patch,
  ) async {
    final sid = _requireSessionId();
    final payload = Map<String, dynamic>.from(patch);
    payload.putIfAbsent('sessionId', () => sid);
    if (isBotMode) {
      payload.putIfAbsent('agentHomeDir', () => _botHome);
    }
    payload.putIfAbsent('cwd', () => _cwd);
    if ((payload['cardId'] == null ||
            (payload['cardId'] is String &&
                (payload['cardId'] as String).trim().isEmpty)) &&
        payload['taskId'] is String &&
        (payload['taskId'] as String).trim().isNotEmpty) {
      payload['cardId'] = (payload['taskId'] as String).trim();
    }
    if (payload.containsKey('dependsOnCardIds') &&
        payload['dependsOnCardIds'] != null) {
      payload['dependsOnCardIds'] = _validateStringList(
        payload['dependsOnCardIds'],
        fieldName: 'dependsOnCardIds',
      );
    }

    final raw = await _peer.sendRequest('_fm_agent_os/board_update', payload);
    final result = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'ok': true};
    if (result['card'] is Map) {
      result['card'] = KanbanAcpBridge._normalizeCard(
        Map<String, dynamic>.from(result['card'] as Map),
      );
    }
    return result;
  }

  /// Reorders board cards via `_fm_agent_os/board_reorder` ([D-1412], [D-1416]).
  Future<Map<String, dynamic>> reorderBoardCards(
    Map<String, dynamic> params,
  ) async {
    final sid = _requireSessionId();
    final payload = Map<String, dynamic>.from(params);
    payload.putIfAbsent('sessionId', () => sid);
    if (isBotMode) {
      payload.putIfAbsent('agentHomeDir', () => _botHome);
    }
    payload.putIfAbsent('cwd', () => _cwd);

    final raw = await _peer.sendRequest('_fm_agent_os/board_reorder', payload);
    final result = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'cards': const <Map<String, dynamic>>[]};
    if (result['cards'] is List) {
      result['cards'] = (result['cards'] as List)
          .whereType<Map<dynamic, dynamic>>()
          .map((e) => KanbanAcpBridge._normalizeCard(Map<String, dynamic>.from(e)))
          .toList(growable: false);
    }
    return result;
  }

  /// Generates a read-only task decomposition preview via `_fm_agent_os/board_decompose_preview` ([D-1412], [D-1416]).
  Future<Map<String, dynamic>> decomposeBoardPreview(
    Map<String, dynamic> params,
  ) async {
    final sid = _requireSessionId();
    final payload = Map<String, dynamic>.from(params);
    payload.putIfAbsent('sessionId', () => sid);
    if (isBotMode) {
      payload.putIfAbsent('agentHomeDir', () => _botHome);
    }
    payload.putIfAbsent('cwd', () => _cwd);

    final raw = await _peer.sendRequest(
      '_fm_agent_os/board_decompose_preview',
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
    final sid = _requireSessionId();
    final payload = Map<String, dynamic>.from(params);
    payload.putIfAbsent('sessionId', () => sid);
    if (isBotMode) {
      payload.putIfAbsent('agentHomeDir', () => _botHome);
    }
    payload.putIfAbsent('cwd', () => _cwd);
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
          item['dependsOnCardIds'] = _validateStringList(
            item['dependsOnCardIds'],
            fieldName: 'items[].dependsOnCardIds',
          );
        }
        normalizedItems.add(item);
      }
      payload['items'] = normalizedItems;
    }

    final raw = await _peer.sendRequest(
      '_fm_agent_os/board_batch_create',
      payload,
    );
    final result = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'cards': const <Map<String, dynamic>>[]};
    if (result['cards'] is List) {
      result['cards'] = (result['cards'] as List)
          .whereType<Map<dynamic, dynamic>>()
          .map((e) => KanbanAcpBridge._normalizeCard(Map<String, dynamic>.from(e)))
          .toList(growable: false);
    }
    return result;
  }

  /// Lists shared text boards via `_fm_agent_os/shared_board_list` ([D-1413], [D-1416]).
  Future<Map<String, dynamic>> listSharedBoards() async {
    final sid = _requireSessionId();
    final raw = await _peer.sendRequest(
      '_fm_agent_os/shared_board_list',
      <String, dynamic>{
        'sessionId': sid,
        if (isBotMode) 'agentHomeDir': _botHome,
      },
    );
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{
            'activeBoardId': null,
            'boards': const <Map<String, dynamic>>[],
          };
  }

  /// Fetches a shared text board document via `_fm_agent_os/shared_board_get` ([D-1413], [D-1416]).
  Future<Map<String, dynamic>> getSharedBoard({String? boardId}) async {
    final sid = _requireSessionId();
    final trimmedId = boardId?.trim();
    final raw = await _peer.sendRequest(
      '_fm_agent_os/shared_board_get',
      <String, dynamic>{
        'sessionId': sid,
        if (isBotMode) 'agentHomeDir': _botHome,
        if (trimmedId != null && trimmedId.isNotEmpty) 'boardId': trimmedId,
      },
    );
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'activeBoardId': null, 'board': null};
  }

  /// Saves/creates/clears a shared text board via `_fm_agent_os/shared_board_save` ([D-1413], [D-1416]).
  Future<Map<String, dynamic>> saveSharedBoard(
    Map<String, dynamic> params,
  ) async {
    final sid = _requireSessionId();
    final payload = Map<String, dynamic>.from(params);
    payload.putIfAbsent('sessionId', () => sid);
    if (isBotMode) {
      payload.putIfAbsent('agentHomeDir', () => _botHome);
    }
    final raw = await _peer.sendRequest(
      '_fm_agent_os/shared_board_save',
      payload,
    );
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'ok': true};
  }

  /// Activates a shared text board via `_fm_agent_os/shared_board_set_active` ([D-1413], [D-1416]).
  Future<Map<String, dynamic>> activateSharedBoard({
    required String boardId,
  }) async {
    final sid = _requireSessionId();
    final raw = await _peer.sendRequest(
      '_fm_agent_os/shared_board_set_active',
      <String, dynamic>{
        'sessionId': sid,
        if (isBotMode) 'agentHomeDir': _botHome,
        'boardId': boardId.trim(),
      },
    );
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'activeBoardId': boardId.trim()};
  }

  /// Deletes a shared text board via `_fm_agent_os/shared_board_delete` ([D-1413], [D-1416]).
  Future<Map<String, dynamic>> deleteSharedBoard({
    required String boardId,
  }) async {
    final sid = _requireSessionId();
    final raw = await _peer.sendRequest(
      '_fm_agent_os/shared_board_delete',
      <String, dynamic>{
        'sessionId': sid,
        if (isBotMode) 'agentHomeDir': _botHome,
        'boardId': boardId.trim(),
      },
    );
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'deleted': true, 'boardId': boardId.trim()};
  }

  /// Creates a persona profile via `_fm_agent_os/persona_create` ([D-1414], [D-1416]).
  Future<Map<String, dynamic>> createPersona(
    Map<String, dynamic> params,
  ) async {
    final sid = _requireSessionId();
    final payload = Map<String, dynamic>.from(params);
    payload.putIfAbsent('sessionId', () => sid);
    if (isBotMode) {
      payload.putIfAbsent('agentHomeDir', () => _botHome);
    }
    payload.putIfAbsent('cwd', () => _cwd);

    final raw = await _peer.sendRequest('_fm_agent_os/persona_create', payload);
    final result = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'created': true};
    final createdId = payload['personaId'];
    if (createdId is String && createdId.trim().isNotEmpty) {
      _knownPersonaIds.add(createdId.trim());
    }
    return result;
  }

  /// Updates a persona profile via `_fm_agent_os/persona_update` ([D-1414], [D-1416]).
  Future<Map<String, dynamic>> updatePersona(
    Map<String, dynamic> params,
  ) async {
    final sid = _requireSessionId();
    final payload = Map<String, dynamic>.from(params);
    payload.putIfAbsent('sessionId', () => sid);
    if (isBotMode) {
      payload.putIfAbsent('agentHomeDir', () => _botHome);
    }
    payload.putIfAbsent('cwd', () => _cwd);

    final raw = await _peer.sendRequest('_fm_agent_os/persona_update', payload);
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'ok': true};
  }

  /// Archives/deletes a persona profile via `_fm_agent_os/persona_delete` ([D-1414], [D-1416]).
  Future<Map<String, dynamic>> deletePersona({
    required String personaId,
  }) async {
    final sid = _requireSessionId();
    final trimmed = personaId.trim();
    final raw = await _peer.sendRequest(
      '_fm_agent_os/persona_delete',
      <String, dynamic>{
        'sessionId': sid,
        if (isBotMode) 'agentHomeDir': _botHome,
        'personaId': trimmed,
      },
    );
    _knownPersonaIds.remove(trimmed);
    _sessionsByActorKey.removeWhere((k, _) => k.startsWith('$trimmed::'));
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'deleted': true, 'personaId': trimmed};
  }

  /// Fetches real-time non-blocking growth progress diagnostics via `_fm_agent_os/growth_status` ([D-1415], [D-1416]).
  Future<Map<String, dynamic>> getGrowthStatus({
    int recentJobLimit = 30,
  }) async {
    final sid = _requireSessionId();
    final raw = await _peer.sendRequest(
      '_fm_agent_os/growth_status',
      <String, dynamic>{
        'sessionId': sid,
        if (isBotMode) 'agentHomeDir': _botHome,
        'recentJobLimit': recentJobLimit,
      },
    );
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{
            'personas': const <Map<String, dynamic>>[],
            'recentJobs': const <Map<String, dynamic>>[],
          };
  }

  /// Triggers manual retrospective reflection via `_fm_agent_os/reflect` ([D-1415], [D-1416]).
  Future<Map<String, dynamic>> triggerReflect({
    String? personaId,
    bool wait = false,
  }) async {
    final sid = _requireSessionId();
    final trimmedPersona = personaId?.trim();
    final params = <String, dynamic>{
      if (trimmedPersona == null || trimmedPersona.isEmpty) 'sessionId': sid,
      if (isBotMode) 'agentHomeDir': _botHome,
      if (trimmedPersona != null && trimmedPersona.isNotEmpty)
        'personaId': trimmedPersona,
      'wait': wait,
    };
    final raw = await _peer.sendRequest('_fm_agent_os/reflect', params);
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'ok': true};
  }

  /// Fetches daemon runtime step-limit settings via `_fm_agent_os/runtime_settings_get` ([D-1513], [D-1514]).
  Future<Map<String, dynamic>> getRuntimeSettings() async {
    final sid = _requireSessionId();
    try {
      final raw = await _peer.sendRequest(
        '_fm_agent_os/runtime_settings_get',
        <String, dynamic>{'sessionId': sid},
      );
      if (raw is Map) {
        final result = Map<String, dynamic>.from(raw);
        _cachedRuntimeSettings = result;
        return result;
      }
      return _cachedRuntimeSettings ?? KanbanAcpBridge._defaultRuntimeSettings();
    } on WireJsonRpcException catch (e) {
      if (e.code == WireJsonRpcErrorCodes.methodNotFound) {
        return _cachedRuntimeSettings ??
            KanbanAcpBridge._defaultRuntimeSettings();
      }
      rethrow;
    }
  }

  /// Updates daemon runtime step-limit settings via `_fm_agent_os/runtime_settings_set` ([D-1513], [D-1514]).
  Future<Map<String, dynamic>> updateRuntimeSettings({
    int? chatMaxStepsPerTurn,
    int? kanbanMaxStepsPerTurn,
  }) async {
    if (chatMaxStepsPerTurn == null && kanbanMaxStepsPerTurn == null) {
      throw const FormatException(
        'Requires at least one of "chatMaxStepsPerTurn" or "kanbanMaxStepsPerTurn".',
      );
    }
    if (chatMaxStepsPerTurn != null &&
        (chatMaxStepsPerTurn < 1 || chatMaxStepsPerTurn > 1000)) {
      throw const FormatException(
        'Field "chatMaxStepsPerTurn" must be an integer between 1 and 1000.',
      );
    }
    if (kanbanMaxStepsPerTurn != null &&
        (kanbanMaxStepsPerTurn < 1 || kanbanMaxStepsPerTurn > 1000)) {
      throw const FormatException(
        'Field "kanbanMaxStepsPerTurn" must be an integer between 1 and 1000.',
      );
    }

    final sid = _requireSessionId();
    final raw = await _peer.sendRequest(
      '_fm_agent_os/runtime_settings_set',
      <String, dynamic>{
        'sessionId': sid,
        'chatMaxStepsPerTurn': ?chatMaxStepsPerTurn,
        'kanbanMaxStepsPerTurn': ?kanbanMaxStepsPerTurn,
      },
    );
    final result = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{
            ...(_cachedRuntimeSettings ??
                KanbanAcpBridge._defaultRuntimeSettings()),
            'chatMaxStepsPerTurn': ?chatMaxStepsPerTurn,
            'kanbanMaxStepsPerTurn': ?kanbanMaxStepsPerTurn,
          };
    _cachedRuntimeSettings = result;
    _emitEvent(<String, dynamic>{
      'type': 'runtime_settings_updated',
      'runtimeSettings': result,
    });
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
    final sid = _requireSessionId();
    final trimmedReviewer = reviewerPersonaId?.trim();
    final raw = await _peer.sendRequest(
      '_fm_agent_os/board_run_review',
      <String, dynamic>{
        'sessionId': sid,
        if (isBotMode) 'agentHomeDir': _botHome,
        'cwd': _cwd,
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
      result['card'] = KanbanAcpBridge._normalizeCard(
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
    final sid = _requireSessionId();
    final trimmedActorId = actorId.trim();
    final raw = await _peer.sendRequest(
      '_fm_agent_os/board_retry_integrate',
      <String, dynamic>{
        'sessionId': sid,
        if (isBotMode) 'agentHomeDir': _botHome,
        'cwd': _cwd,
        'cardId': trimmedCardId,
        'actorId': trimmedActorId.isNotEmpty ? trimmedActorId : 'user',
      },
    );
    final result = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'ok': true};
    if (result['card'] is Map) {
      result['card'] = KanbanAcpBridge._normalizeCard(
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
    final sid = _requireSessionId();
    final raw = await _peer.sendRequest(
      '_fm_agent_os/board_archive',
      <String, dynamic>{
        'sessionId': sid,
        if (isBotMode) 'agentHomeDir': _botHome,
        'cwd': _cwd,
        'cardId': trimmedCardId,
        'abandonChange': abandonChange,
      },
    );
    final result = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'ok': true};
    if (result['card'] is Map) {
      result['card'] = KanbanAcpBridge._normalizeCard(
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
    final sid = _requireSessionId();
    final raw = await _peer.sendRequest(
      '_fm_agent_os/board_delete',
      <String, dynamic>{
        'sessionId': sid,
        if (isBotMode) 'agentHomeDir': _botHome,
        'cwd': _cwd,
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
    final sid = _requireSessionId();
    final raw = await _peer.sendRequest(
      '_fm_agent_os/board_batch_delete',
      <String, dynamic>{
        'sessionId': sid,
        if (isBotMode) 'agentHomeDir': _botHome,
        'cwd': _cwd,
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
    final sid = _requireSessionId();
    final raw = await _peer.sendRequest(
      '_fm_agent_os/board_plan_squash',
      <String, dynamic>{
        'sessionId': sid,
        if (isBotMode) 'agentHomeDir': _botHome,
        'cwd': _cwd,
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
