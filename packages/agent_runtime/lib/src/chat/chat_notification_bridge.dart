import 'dart:async';
import 'dart:math';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';

/// Bridges confirmed [WorkspaceTaskLedger] card state transitions to persistent
/// chat timeline `task_notification` records and real-time subscribers ([D-1406]).
class ChatNotificationBridge {
  ChatNotificationBridge({
    required this.isBotMode,
    required this.stateRootDirProvider,
    SecretRedactor? redactor,
    DateTime Function()? clock,
    this.onNotificationAppended,
  })  : _redactor = redactor ?? SecretRedactor(),
        _clock = clock ?? DateTime.now;

  /// States that emit an inline structured `task_notification` card back into
  /// the originating chat stream ([D-1406]).
  static const Set<BoardCardState> notifiableStates = <BoardCardState>{
    BoardCardState.review,
    BoardCardState.done,
    BoardCardState.needsInput,
    BoardCardState.blocked,
    BoardCardState.conflict,
    BoardCardState.failed,
  };

  final bool isBotMode;
  final String Function(BoardCard card) stateRootDirProvider;
  final SecretRedactor _redactor;
  final DateTime Function() _clock;

  /// Optional synchronous listener notified immediately after persistence succeeds.
  void Function(ChatTimelineEntry entry)? onNotificationAppended;

  final StreamController<ChatTimelineEntry> _controller =
      StreamController<ChatTimelineEntry>.broadcast();
  final Set<Future<void>> _inFlight = <Future<void>>{};
  int _seq = 0;
  bool _disposed = false;

  /// Broadcast stream of persisted `task_notification` entries.
  Stream<ChatTimelineEntry> get notifications => _controller.stream;

  /// Computes deterministic next-action identifiers for [state] ([D-1406]).
  static List<String> availableActionsForState(BoardCardState state) {
    return switch (state) {
      BoardCardState.review => const <String>[
          'view_diff',
          'approve_done',
          'request_rework',
        ],
      BoardCardState.done => const <String>[
          'view_diff',
          'start_next_ready',
        ],
      BoardCardState.needsInput => const <String>[
          'answer_resume',
          'view_diff',
        ],
      BoardCardState.blocked ||
      BoardCardState.conflict ||
      BoardCardState.failed =>
        const <String>[
          'view_diff',
          'open_card_editor',
        ],
      _ => const <String>[],
    };
  }

  /// Synchronous hook suitable for `WorkspaceTaskLedger.onCardStateChanged`.
  ///
  /// Launches asynchronous persistence without blocking the caller; awaiting
  /// [waitForIdle] drains all queued notifications deterministically.
  void onCardStateChanged(BoardCard previous, BoardCard updated) {
    if (_disposed) {
      return;
    }
    final task = handleCardStateChanged(previous, updated).then<void>((_) {});
    _inFlight.add(task);
    task.whenComplete(() => _inFlight.remove(task));
    unawaited(task);
  }

  /// Persists a `task_notification` [ChatTimelineEntry] when [updated] transitions
  /// into one of [notifiableStates] and carries a valid chat [BoardCard.originChatContextId].
  ///
  /// Returns the persisted [ChatTimelineEntry], or `null` if no notification applies.
  Future<ChatTimelineEntry?> handleCardStateChanged(
    BoardCard previous,
    BoardCard updated,
  ) async {
    if (_disposed || previous.state == updated.state) {
      return null;
    }
    if (!notifiableStates.contains(updated.state)) {
      return null;
    }

    final rawOrigin = updated.originChatContextId?.trim();
    if (rawOrigin == null || rawOrigin.isEmpty) {
      return null;
    }

    final effectivePersona =
        (updated.originPersonaId?.trim().isNotEmpty ?? false)
            ? updated.originPersonaId!.trim()
            : (updated.assigneePersonaId?.trim().isNotEmpty ?? false)
                ? updated.assigneePersonaId!.trim()
                : (isBotMode ? 'default' : 'mode_a');

    final streamContextId = ChatTimelineStore.resolveStreamContextId(
      isBotMode: isBotMode,
      personaId: effectivePersona,
      contextId: rawOrigin,
    );
    if (streamContextId == null) {
      return null;
    }

    final stateRootDir = stateRootDirProvider(updated).trim();
    if (stateRootDir.isEmpty) {
      return null;
    }

    final nowUtc = _clock().toUtc().toIso8601String();
    final availableActions = availableActionsForState(updated.state);
    final metadata = <String, dynamic>{
      'cardId': updated.cardId,
      'cardTitle': updated.title,
      'fromState': previous.state.wireValue,
      'toState': updated.state.wireValue,
      'column': updated.resolveColumn().wireValue,
      'assigneePersonaId': updated.assigneePersonaId,
      'reviewerPersonaId': updated.reviewerPersonaId,
      'implementedByPersonaIds':
          List<String>.from(updated.implementedByPersonaIds),
      'targetWorkspaceDir': updated.targetWorkspaceDir,
      'workingChangeId': updated.workingChangeId,
      'pendingInput': updated.pendingInput?.toJson(),
      'diagnosticReason': updated.diagnosticReason,
      'availableActions': availableActions,
    };

    final entry = ChatTimelineEntry(
      entryId: _nextEntryId(),
      streamContextId: streamContextId,
      kind: ChatTimelineEntryKind.taskNotification,
      timestampUtc: nowUtc,
      personaId: updated.assigneePersonaId ?? updated.originPersonaId,
      displayName: updated.title,
      text: _formatNotificationText(previous, updated),
      cwd: updated.targetWorkspaceDir,
      metadata: metadata,
    );

    final store = ChatTimelineStore(
      stateRootDir: stateRootDir,
      redactor: _redactor,
    );
    final saved = await store.append(entry);
    if (!_disposed && !_controller.isClosed) {
      _controller.add(saved);
    }
    if (!_disposed) {
      onNotificationAppended?.call(saved);
    }
    return saved;
  }

  /// Waits until all in-flight asynchronous notification appends finish.
  Future<void> waitForIdle() async {
    while (_inFlight.isNotEmpty) {
      await Future.wait<void>(List<Future<void>>.from(_inFlight));
    }
  }

  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    await waitForIdle();
    await _controller.close();
  }

  String _nextEntryId() {
    _seq += 1;
    final millis = _clock().toUtc().millisecondsSinceEpoch;
    final rand = Random.secure()
        .nextInt(0xFFFF)
        .toRadixString(16)
        .padLeft(4, '0');
    return 'notif_${millis}_${_seq}_$rand';
  }

  static String _formatNotificationText(BoardCard previous, BoardCard updated) {
    final buf = StringBuffer(
      'Card "${updated.title}" (${updated.cardId}) moved '
      '${previous.state.wireValue} -> ${updated.state.wireValue}.',
    );
    if (updated.state == BoardCardState.needsInput &&
        updated.pendingInput != null &&
        updated.pendingInput!.question.trim().isNotEmpty) {
      buf.write(' ${updated.pendingInput!.question.trim()}');
    } else if (updated.diagnosticReason != null &&
        updated.diagnosticReason!.trim().isNotEmpty) {
      buf.write(' (${updated.diagnosticReason!.trim()})');
    }
    return buf.toString();
  }
}
