import 'dart:async';

import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart';

/// Broadcasts ACP extension notifications (`_fm_agent_os/*`) and manages
/// [BoardCoordinator.events] stream subscriptions ([D-1920]).
class AcpNotificationBroadcaster {
  AcpNotificationBroadcaster({
    required JsonRpcPeer peer,
    required bool Function() isDisposed,
  })  : _peer = peer,
        _isDisposed = isDisposed;

  final JsonRpcPeer _peer;
  final bool Function() _isDisposed;
  final Map<BoardCoordinator, StreamSubscription<BoardEvent>> _boardEventSubs =
      <BoardCoordinator, StreamSubscription<BoardEvent>>{};

  /// Subscribes to [coordinator.events] once per coordinator instance.
  void ensureSubscribedToBoard(BoardCoordinator coordinator) {
    _boardEventSubs.putIfAbsent(
      coordinator,
      () => coordinator.events.listen(emitBoardEventNotification),
    );
  }

  void emitBoardEventNotification(BoardEvent event) {
    if (_isDisposed()) {
      return;
    }
    final payload = event.toJson();
    final effectiveState = event.toState ?? event.card?.state;
    if (!payload.containsKey('state') && effectiveState != null) {
      payload['state'] = effectiveState.wireValue;
    }
    if (!payload.containsKey('message')) {
      final detailMsg = event.details['message'];
      if (detailMsg is String && detailMsg.isNotEmpty) {
        payload['message'] = detailMsg;
      } else if (event.card != null && event.card!.discussionLog.isNotEmpty) {
        payload['message'] = event.card!.discussionLog.last.message;
      }
    }
    _peer.sendNotification(AcpNotifications.boardEvent, payload);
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

  /// Cancels all active board event subscriptions.
  Future<void> cancelBoardSubscriptions() async {
    final boardSubs = _boardEventSubs.values.toList(growable: false);
    _boardEventSubs.clear();
    for (final sub in boardSubs) {
      await sub.cancel();
    }
  }
}
