import 'package:agent_wire/agent_wire.dart';

import '../kanban_wire_constants.dart';
import 'bridge_actor_session_pool.dart';
import 'bridge_permission_broker.dart';
import 'bridge_transport_state.dart';

/// Declarative daemon notification dispatcher keyed by [AcpNotifications] ([D-1923]).
class BridgeNotificationRouter {
  BridgeNotificationRouter({
    required BridgeTransportState state,
    required BridgeActorSessionPool sessionPool,
    required BridgePermissionBroker permissionBroker,
    required String? Function() activeTaskIdProvider,
  })  : _state = state,
        _sessionPool = sessionPool,
        _permissionBroker = permissionBroker,
        _activeTaskIdProvider = activeTaskIdProvider {
    _handlers = <String, void Function(Map<String, dynamic> params)>{
      AcpNotifications.permissionCancelled: _handlePermissionCancelled,
      WorkbenchKanbanNotifications.boardEvent: _handleBoardEvent,
      AcpNotifications.teamEvent: _handleTeamEvent,
      AcpNotifications.growthEvent: _handleGrowthEvent,
      AcpNotifications.chatEvent: _handleChatEvent,
      AcpNotifications.sharedBoardEvent: _handleSharedBoardEvent,
      AcpNotifications.personaEvent: _handlePersonaEvent,
      AcpNotifications.workspaceEvent: _handleWorkspaceEvent,
      AcpNotifications.sessionUpdate: _handleSessionUpdate,
    };
  }

  final BridgeTransportState _state;
  final BridgeActorSessionPool _sessionPool;
  final BridgePermissionBroker _permissionBroker;
  final String? Function() _activeTaskIdProvider;

  late final Map<String, void Function(Map<String, dynamic> params)> _handlers;

  Iterable<String> get registeredNotifications => _handlers.keys;

  bool hasHandler(String method) => _handlers.containsKey(method);

  void dispatch(String method, Map<String, dynamic> params) {
    final handler = _handlers[method];
    if (handler != null) {
      handler(params);
      return;
    }
    _emitSessionUpdateFallback(method, params, actor: null);
  }

  void _handlePermissionCancelled(Map<String, dynamic> params) {
    _permissionBroker.handlePermissionCancelled(params);
  }

  void _handleBoardEvent(Map<String, dynamic> params) {
    final normalizedParams = Map<String, dynamic>.from(params);
    if (normalizedParams['card'] is Map) {
      normalizedParams['card'] = BridgeTransportState.normalizeCard(
        Map<String, dynamic>.from(normalizedParams['card'] as Map),
      );
    }
    if (normalizedParams['cards'] is List) {
      normalizedParams['cards'] = (normalizedParams['cards'] as List)
          .whereType<Map<dynamic, dynamic>>()
          .map(
            (e) =>
                BridgeTransportState.normalizeCard(Map<String, dynamic>.from(e)),
          )
          .toList(growable: false);
    }
    _state.emitEvent(<String, dynamic>{
      ...normalizedParams,
      'type': 'board_event',
      'method': WorkbenchKanbanNotifications.boardEvent,
      'params': normalizedParams,
    });
  }

  void _handleTeamEvent(Map<String, dynamic> params) {
    _state.emitEvent(<String, dynamic>{
      ...params,
      'type': 'team_event',
      'method': AcpNotifications.teamEvent,
      'params': params,
    });
  }

  void _handleGrowthEvent(Map<String, dynamic> params) {
    if (params['kind'] == 'persona_bootstrapped') {
      _state.needsBootstrap = false;
    }
    _state.emitEvent(<String, dynamic>{
      ...params,
      'type': 'growth_event',
      'method': AcpNotifications.growthEvent,
      'params': params,
    });
  }

  void _handleChatEvent(Map<String, dynamic> params) {
    final eventKind = params['eventKind'];
    final streamCtx =
        (params['streamContextId'] ?? params['contextId']) as String?;
    final activity = (params['activity'] ?? params['state']) as String?;
    if (eventKind == 'group_round_finished' ||
        (eventKind == 'speaking_state' &&
            streamCtx == 'chat:group' &&
            activity == 'idle' &&
            params['personaId'] == null)) {
      _state.isGroupChatActive = false;
    } else if (eventKind == 'speaking_state' &&
        streamCtx == 'chat:group' &&
        activity != 'idle') {
      _state.isGroupChatActive = true;
    }
    _state.emitEvent(<String, dynamic>{
      ...params,
      'type': 'chat_event',
      'method': AcpNotifications.chatEvent,
      'params': params,
    });
  }

  void _handleSharedBoardEvent(Map<String, dynamic> params) {
    _state.emitEvent(<String, dynamic>{
      ...params,
      'type': 'shared_board_event',
      'method': AcpNotifications.sharedBoardEvent,
      'params': params,
    });
  }

  void _handlePersonaEvent(Map<String, dynamic> params) {
    _state.emitEvent(<String, dynamic>{
      ...params,
      'type': 'persona_event',
      'method': AcpNotifications.personaEvent,
      'params': params,
    });
  }

  void _handleWorkspaceEvent(Map<String, dynamic> params) {
    final nextCwd = params['cwd'];
    if (nextCwd is String && nextCwd.trim().isNotEmpty) {
      _state.cwd = nextCwd.trim();
      _state.recordRecentWorkspace(_state.cwd);
    }
    if (params.containsKey('agentHomeDir')) {
      final nextHome = params['agentHomeDir'];
      _state.botHome = (nextHome is String && nextHome.trim().isNotEmpty)
          ? nextHome.trim()
          : null;
    }
    if (params['jjChangeId'] is String) {
      _state.jjChangeId = params['jjChangeId'] as String;
    }
    if (params['jjOpId'] is String) {
      _state.jjOpId = params['jjOpId'] as String;
    }
    if (params['needsBootstrap'] is bool) {
      _state.needsBootstrap = params['needsBootstrap'] as bool;
    }
    _state.emitEvent(<String, dynamic>{
      ...params,
      'type': 'workspace_event',
      'method': AcpNotifications.workspaceEvent,
      'params': params,
    });
  }

  void _handleSessionUpdate(Map<String, dynamic> params) {
    Map<String, dynamic>? actor;
    final sid = params['sessionId'] as String?;
    final update = params['update'];
    if (update is Map) {
      if (update['sessionUpdate'] == 'config_option_update' &&
          (sid == null || sid == _state.sessionId)) {
        _state.applyConfigOptions(update['configOptions']);
      }
      final meta = update['_meta'];
      if (meta is Map) {
        final telemetry = meta[AcpMetaKeys.llmTelemetry];
        if (telemetry is Map) {
          final swapped = telemetry['swappedDirtyPagesTotal'];
          if (swapped is int) {
            _state.swappedDirtyPagesTotal = swapped;
          }
        }
        final rawActor = meta[AcpMetaKeys.actor];
        if (rawActor is Map) {
          actor = Map<String, dynamic>.from(rawActor);
          if (sid != null && sid.isNotEmpty) {
            _sessionPool.recordActor(sid, <String, String>{
              if (actor['personaId'] is String)
                'personaId': actor['personaId'] as String,
              if (actor['contextId'] is String)
                'contextId': actor['contextId'] as String,
              if (actor['runPhase'] is String)
                'runPhase': actor['runPhase'] as String,
            });
          }
        }
      }
    }
    actor ??= sid != null ? _sessionPool.lookupActor(sid) : null;
    if (actor != null &&
        actor['personaId'] == 'default' &&
        actor['runPhase'] == 'task' &&
        _state.needsBootstrap) {
      _state.needsBootstrap = false;
    }

    _emitSessionUpdateFallback(
      AcpNotifications.sessionUpdate,
      params,
      actor: actor,
    );
  }

  void _emitSessionUpdateFallback(
    String method,
    Map<String, dynamic> params, {
    required Map<String, dynamic>? actor,
  }) {
    final contextId = actor?['contextId'] as String?;
    final resolvedTaskId =
        BridgeTransportState.extractCardIdFromContextId(contextId) ??
            _activeTaskIdProvider();

    _state.emitEvent(<String, dynamic>{
      'type': 'session_update',
      'method': method,
      'params': params,
      'actor': ?actor,
      if (actor?['personaId'] != null) 'personaId': actor!['personaId'],
      'contextId': ?contextId,
      if (actor?['runPhase'] != null) 'runPhase': actor!['runPhase'],
      'taskId': ?resolvedTaskId,
    });
  }
}
