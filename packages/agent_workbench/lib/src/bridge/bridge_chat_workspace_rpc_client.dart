import 'package:agent_wire/agent_wire.dart';

import 'bridge_actor_session_pool.dart';
import 'bridge_transport_state.dart';

/// Chat, Group Chat, Workspace, and Shared Board RPC sub-client ([D-1923]).
class BridgeChatWorkspaceRpcClient {
  BridgeChatWorkspaceRpcClient({
    required BridgeTransportState state,
    required BridgeActorSessionPool sessionPool,
    required Future<Map<String, dynamic>> Function() listPersonas,
  })  : _state = state,
        _sessionPool = sessionPool,
        _listPersonas = listPersonas;

  static final RegExp _mentionPattern = RegExp(
    r'^@([a-zA-Z0-9_-]{1,48})(?:\s+|$)(.*)$',
    dotAll: true,
  );

  final BridgeTransportState _state;
  final BridgeActorSessionPool _sessionPool;
  final Future<Map<String, dynamic>> Function() _listPersonas;

  /// Sends a high-priority chat prompt WITHOUT going through the Mode A FIFO queue,
  /// guaranteeing real-time chat is never blocked by background card execution ([D-916] §2.2).
  Future<Map<String, dynamic>> sendChatPrompt({
    required String message,
    List<Map<String, dynamic>> images = const <Map<String, dynamic>>[],
    String? targetPersonaId,
    String contextId = 'chat:main',
    String? modelOverride,
    String? reasoningEffortOverride,
  }) async {
    _state.requireSessionId();
    final trimmedMessage = message.trim();
    if (trimmedMessage.isEmpty && images.isEmpty) {
      throw const WireJsonRpcException(
        WireJsonRpcErrorCodes.invalidParams,
        'Chat message must not be empty.',
      );
    }

    final normalizedEffort =
        _state.validateOptionalReasoningEffort(reasoningEffortOverride);

    final rawContextId = contextId.trim();
    final isDirectContext = rawContextId.startsWith('chat:direct:');
    final explicitTarget = targetPersonaId?.trim();
    final hasExplicitTarget =
        explicitTarget != null && explicitTarget.isNotEmpty;

    String resolvedPersonaId = _state.isBotMode ? 'default' : 'mode_a';
    String effectiveContextId;
    var pinSinglePersonaTarget = false;

    if (_state.isBotMode) {
      if (hasExplicitTarget || isDirectContext) {
        pinSinglePersonaTarget = true;
        if (hasExplicitTarget) {
          resolvedPersonaId = explicitTarget;
        } else {
          final fromContext =
              rawContextId.substring('chat:direct:'.length).trim();
          resolvedPersonaId = fromContext.isEmpty ? 'default' : fromContext;
        }
        effectiveContextId = _state.needsBootstrap
            ? 'chat:direct:default'
            : 'chat:direct:$resolvedPersonaId';
      } else {
        effectiveContextId = rawContextId.isEmpty ? 'chat:main' : rawContextId;
        final mentionMatch = _mentionPattern.firstMatch(trimmedMessage);
        if (mentionMatch != null) {
          final candidate = mentionMatch.group(1)!;
          if (_sessionPool.knownPersonaIds.length <= 1) {
            try {
              await _listPersonas();
            } catch (_) {
              // Best-effort refresh for mention resolution.
            }
          }
          if (_sessionPool.knownPersonaIds.contains(candidate)) {
            resolvedPersonaId = candidate;
          }
        }
      }
    } else {
      resolvedPersonaId = 'mode_a';
      effectiveContextId = 'chat:direct:mode_a';
    }

    final chatSid = _state.isBotMode
        ? await _sessionPool.ensureActorSession(
            personaId: resolvedPersonaId,
            contextId: effectiveContextId,
          )
        : _state.requireSessionId();

    final meta = <String, dynamic>{
      AcpMetaKeys.priority: 'high',
      if (_state.isBotMode) ...<String, dynamic>{
        AcpMetaKeys.agentHomeDir: _state.botHome,
        AcpMetaKeys.personaId: resolvedPersonaId,
        AcpMetaKeys.contextId: effectiveContextId,
        if (pinSinglePersonaTarget)
          AcpMetaKeys.targetPersonaId: resolvedPersonaId,
      } else ...<String, dynamic>{
        AcpMetaKeys.contextId: effectiveContextId,
      },
      if (modelOverride != null && modelOverride.trim().isNotEmpty)
        AcpMetaKeys.modelOverride: modelOverride.trim(),
      AcpMetaKeys.reasoningEffortOverride: ?normalizedEffort,
    };

    final raw = await _state.peer.sendRequest(
      AcpMethods.sessionPrompt,
      <String, dynamic>{
        'sessionId': chatSid,
        'prompt': <Map<String, dynamic>>[
          if (trimmedMessage.isNotEmpty)
            <String, dynamic>{'type': 'text', 'text': trimmedMessage},
          for (final img in images)
            <String, dynamic>{
              'type': 'image',
              'mimeType': img['mimeType'] as String,
              'data': img['data'] as String,
            },
        ],
        '_meta': meta,
      },
    );

    final resultMap = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'result': raw};

    if (_state.isBotMode && _state.needsBootstrap) {
      try {
        await _listPersonas();
      } catch (_) {}
    }

    final actor = _sessionPool.lookupActor(chatSid);
    final runPhase =
        (actor?['runPhase']) ?? (_state.needsBootstrap ? 'bootstrap' : 'task');

    return <String, dynamic>{
      'ok': true,
      'sessionId': chatSid,
      'personaId': resolvedPersonaId,
      'contextId': effectiveContextId,
      'runPhase': runPhase,
      'needsBootstrap': _state.needsBootstrap,
      'turnSummary': resultMap,
      if (resultMap['stopReason'] != null)
        'stopReason': resultMap['stopReason'],
    };
  }

  /// Starts a new chat session via `_fm_agent_os/chat_new_session` ([D-2116]).
  Future<Map<String, dynamic>> newChatSession({
    required String mode,
    String? personaId,
  }) async {
    final sid = _state.requireSessionId();
    final normalizedMode = mode.trim().toLowerCase();
    if (normalizedMode != 'single' && normalizedMode != 'group') {
      throw const WireJsonRpcException(
        WireJsonRpcErrorCodes.invalidParams,
        'Unsupported chat session mode.',
      );
    }

    if (normalizedMode == 'group') {
      if (!_state.isBotMode) {
        throw const WireJsonRpcException(
          WireJsonRpcErrorCodes.invalidParams,
          'EINVAL: GROUP_CHAT_REQUIRES_BOT_HOME: Group chat requires Bot Mode.',
          data: <String, dynamic>{
            'code': 'EINVAL',
            'reason': 'GROUP_CHAT_REQUIRES_BOT_HOME',
          },
        );
      }
      final raw = await _state.peer.sendRequest(
        AcpMethods.chatNewSession,
        <String, dynamic>{
          'sessionId': sid,
          'agentHomeDir': _state.botHome,
          'cwd': _state.cwd,
          'mode': 'group',
        },
      );
      _sessionPool.evictActorSessionsByContext('chat:group');
      _state.isGroupChatActive = false;
      return raw is Map
          ? Map<String, dynamic>.from(raw)
          : <String, dynamic>{'ok': true};
    }

    if (_state.isBotMode) {
      final normalizedPersona =
          (personaId != null && personaId.trim().isNotEmpty)
              ? personaId.trim()
              : 'default';
      final raw = await _state.peer.sendRequest(
        AcpMethods.chatNewSession,
        <String, dynamic>{
          'sessionId': sid,
          'agentHomeDir': _state.botHome,
          'cwd': _state.cwd,
          'mode': 'single',
          'personaId': normalizedPersona,
        },
      );
      _sessionPool.evictActorSession(
        normalizedPersona,
        'chat:direct:$normalizedPersona',
      );
      return raw is Map
          ? Map<String, dynamic>.from(raw)
          : <String, dynamic>{'ok': true};
    }

    // Mode A single chat.
    final raw = await _state.peer.sendRequest(
      AcpMethods.chatNewSession,
      <String, dynamic>{
        'sessionId': sid,
        'cwd': _state.cwd,
        'mode': 'single',
      },
    );
    final result = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'ok': true};
    if (result['requiresPrimaryReopen'] == true) {
      final newSid = await _sessionPool.reopenPrimarySessionForNewSession();
      if (newSid != null && newSid.isNotEmpty) {
        result['sessionId'] = newSid;
      }
    }
    return result;
  }

  /// Cancels an active chat prompt on the target actor session.
  Future<Map<String, dynamic>> cancelChatPrompt({
    String? personaId,
    String contextId = 'chat:main',
  }) async {
    final normalizedPersona =
        (personaId != null && personaId.trim().isNotEmpty)
            ? personaId.trim()
            : (_state.isBotMode ? 'default' : 'mode_a');
    final normalizedContext =
        contextId.trim().isEmpty ? 'chat:main' : contextId.trim();
    final targetSid = _state.isBotMode
        ? (_sessionPool.lookupSessionId(normalizedPersona, normalizedContext) ??
            _state.requireSessionId())
        : _state.requireSessionId();

    _state.peer.sendNotification(
      AcpNotifications.sessionCancel,
      <String, dynamic>{'sessionId': targetSid},
    );

    return <String, dynamic>{
      'ok': true,
      'cancelled': true,
      'sessionId': targetSid,
      'personaId': normalizedPersona,
      'contextId': normalizedContext,
    };
  }

  /// Fetches persisted single or group chat timeline history via `_fm_agent_os/chat_history` ([D-1415], [D-1416]).
  Future<Map<String, dynamic>> getChatHistory({
    required String mode,
    String? personaId,
    int limit = 200,
  }) async {
    final sid = _state.requireSessionId();
    final trimmedPersona = personaId?.trim();
    final raw = await _state.peer.sendRequest(
      AcpMethods.chatHistory,
      <String, dynamic>{
        'sessionId': sid,
        if (_state.isBotMode) 'agentHomeDir': _state.botHome,
        'cwd': _state.cwd,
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

  /// Sends a group chat turn via `_fm_agent_os/group_chat_send` ([D-1415], [D-1416], [D-2712]).
  Future<Map<String, dynamic>> sendGroupChat({
    required String message,
    List<Map<String, dynamic>> images = const <Map<String, dynamic>>[],
    String protocol = 'brainstorm',
    int maxBotTurns = 6,
    String? defaultResponderPersonaId,
    bool interrupt = false,
  }) async {
    final sid = _state.requireSessionId();
    final trimmedMessage = message.trim();
    if (trimmedMessage.isEmpty && images.isEmpty) {
      throw const WireJsonRpcException(
        WireJsonRpcErrorCodes.invalidParams,
        'Group chat message must not be empty.',
      );
    }
    final trimmedDefaultResponder = defaultResponderPersonaId?.trim();
    _state.isGroupChatActive = true;
    try {
      final raw = await _state.peer.sendRequest(
        AcpMethods.groupChatSend,
        <String, dynamic>{
          'sessionId': sid,
          if (_state.isBotMode) 'agentHomeDir': _state.botHome,
          'cwd': _state.cwd,
          'message': trimmedMessage,
          'protocol': protocol,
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
      _state.isGroupChatActive = false;
    }
  }

  /// Cancels an active group chat round via `_fm_agent_os/group_chat_cancel` ([D-1415], [D-1416]).
  Future<Map<String, dynamic>> cancelGroupChat() async {
    final sid = _state.requireSessionId();
    final raw = await _state.peer.sendRequest(
      AcpMethods.groupChatCancel,
      <String, dynamic>{
        'sessionId': sid,
        if (_state.isBotMode) 'agentHomeDir': _state.botHome,
      },
    );
    _state.isGroupChatActive = false;
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'ok': true, 'cancelled': true};
  }

  /// Browses local host directories via `_fm_agent_os/workspace_browse` ([D-1411], [D-1416]).
  Future<Map<String, dynamic>> browseWorkspace({String? path}) async {
    final sid = _state.requireSessionId();
    final trimmedPath = path?.trim();
    final raw = await _state.peer.sendRequest(
      AcpMethods.workspaceBrowse,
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
  /// without restarting the daemon ([D-1411], [D-1416], [D-1923]).
  ///
  /// On RPC failure, `cwd`, `botHome`, and actor session caches remain untouched.
  Future<Map<String, dynamic>> switchWorkspace({
    String? cwd,
    String? botHome,
    bool initJjIfMissing = false,
    bool detachBotHome = false,
    bool cancelActiveChat = true,
  }) async {
    final sid = _state.requireSessionId();
    final params = <String, dynamic>{
      'sessionId': sid,
      if (cwd != null && cwd.trim().isNotEmpty) 'cwd': cwd.trim(),
      if (botHome != null) 'agentHomeDir': botHome.trim(),
      if (detachBotHome) 'detachBotHome': true,
      'initJjIfMissing': initJjIfMissing,
      'cancelActiveChat': cancelActiveChat,
    };

    final raw = await _state.peer.sendRequest(AcpMethods.workspaceSwitch, params);
    final res = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'ok': true};

    final wasBotMode = _state.isBotMode;
    final nextCwd = res['cwd'];
    if (nextCwd is String && nextCwd.trim().isNotEmpty) {
      _state.cwd = nextCwd.trim();
    }
    if (res.containsKey('agentHomeDir')) {
      final nextHome = res['agentHomeDir'];
      _state.botHome = (nextHome is String && nextHome.trim().isNotEmpty)
          ? nextHome.trim()
          : null;
    }
    if (res['jjChangeId'] is String) {
      _state.jjChangeId = res['jjChangeId'] as String;
    }
    if (res['jjOpId'] is String) {
      _state.jjOpId = res['jjOpId'] as String;
    }
    if (res['needsBootstrap'] is bool) {
      _state.needsBootstrap = res['needsBootstrap'] as bool;
      _state.primaryRunPhase = _state.needsBootstrap ? 'bootstrap' : 'task';
    }
    _state.recordRecentWorkspace(_state.cwd);
    _state.isGroupChatActive = false;
    _state.cachedRuntimeSettings = null;

    await _sessionPool.clearForWorkspaceSwitch(
      modeChanged: wasBotMode != _state.isBotMode,
    );

    _state.emitEvent(<String, dynamic>{
      ...res,
      'type': 'workspace_switched',
    });
    return res;
  }

  /// Lists shared text boards via `_fm_agent_os/shared_board_list` ([D-1413], [D-1416]).
  Future<Map<String, dynamic>> listSharedBoards() async {
    final sid = _state.requireSessionId();
    final raw = await _state.peer.sendRequest(
      AcpMethods.sharedBoardList,
      <String, dynamic>{
        'sessionId': sid,
        if (_state.isBotMode) 'agentHomeDir': _state.botHome,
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
    final sid = _state.requireSessionId();
    final trimmedId = boardId?.trim();
    final raw = await _state.peer.sendRequest(
      AcpMethods.sharedBoardGet,
      <String, dynamic>{
        'sessionId': sid,
        if (_state.isBotMode) 'agentHomeDir': _state.botHome,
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
    final sid = _state.requireSessionId();
    final payload = Map<String, dynamic>.from(params);
    payload.putIfAbsent('sessionId', () => sid);
    if (_state.isBotMode) {
      payload.putIfAbsent('agentHomeDir', () => _state.botHome);
    }
    final raw = await _state.peer.sendRequest(
      AcpMethods.sharedBoardSave,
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
    final sid = _state.requireSessionId();
    final raw = await _state.peer.sendRequest(
      AcpMethods.sharedBoardSetActive,
      <String, dynamic>{
        'sessionId': sid,
        if (_state.isBotMode) 'agentHomeDir': _state.botHome,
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
    final sid = _state.requireSessionId();
    final raw = await _state.peer.sendRequest(
      AcpMethods.sharedBoardDelete,
      <String, dynamic>{
        'sessionId': sid,
        if (_state.isBotMode) 'agentHomeDir': _state.botHome,
        'boardId': boardId.trim(),
      },
    );
    return raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{'deleted': true, 'boardId': boardId.trim()};
  }
}
