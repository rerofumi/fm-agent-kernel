import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart';

/// Broadcasts ACP extension notifications (`_fm_agent_os/*`) to the peer.
///
/// Board-event forwarding moved to the mounted Ring 1 Kanban service, which
/// sends `KanbanRpcNotifications.boardEvent` via
/// `SystemServiceHost.sendNotification` ([D-2010], [D-2012]).
class AcpNotificationBroadcaster {
  AcpNotificationBroadcaster({
    required JsonRpcPeer peer,
    required bool Function() isDisposed,
  })  : _peer = peer,
        _isDisposed = isDisposed;

  final JsonRpcPeer _peer;
  final bool Function() _isDisposed;

  /// Sends an arbitrary extension notification (`method`, `params`) unless disposed.
  void sendNotification(String method, Map<String, dynamic> params) {
    if (_isDisposed()) {
      return;
    }
    _peer.sendNotification(method, params);
  }

  void emitTeamEventNotification(TeamEvent event) {
    if (_isDisposed()) {
      return;
    }
    _peer.sendNotification(AcpNotifications.teamEvent, event.toJson());
  }

  void emitGrowthEventNotification(GrowthEvent event) {
    if (_isDisposed()) {
      return;
    }
    _peer.sendNotification(AcpNotifications.growthEvent, event.toJson());
  }

  void emitWorkspaceEventNotification(Map<String, dynamic> payload) {
    if (_isDisposed()) {
      return;
    }
    _peer.sendNotification(AcpNotifications.workspaceEvent, payload);
  }

  void emitSharedBoardEventNotification(SharedBoardEvent event) {
    if (_isDisposed()) {
      return;
    }
    _peer.sendNotification(AcpNotifications.sharedBoardEvent, event.toJson());
  }

  void emitPersonaEventNotification(PersonaEvent event) {
    if (_isDisposed()) {
      return;
    }
    _peer.sendNotification(AcpNotifications.personaEvent, event.toJson());
  }

  void emitChatEventNotification(Map<String, dynamic> payload) {
    if (_isDisposed()) {
      return;
    }
    _peer.sendNotification(AcpNotifications.chatEvent, payload);
  }

  void emitGroupChatEventNotification(GroupChatEvent event) {
    emitChatEventNotification(event.toJson());
  }

  void emitChatTaskNotification(ChatTimelineEntry entry) {
    emitChatEventNotification(<String, dynamic>{
      'eventKind': 'task_notification',
      'streamContextId': entry.streamContextId,
      'personaId': entry.personaId,
      'entry': entry.toJson(),
      'timestampUtc': entry.timestampUtc,
    });
  }
}
