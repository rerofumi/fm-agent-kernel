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

  /// Maximum length of discussion comment excerpt embedded in chat notification metadata/text ([D-1512]).
  static const int maxCommentExcerptLength = 1200;

  /// Persists a `task_notification` [ChatTimelineEntry] when [updated] transitions
  /// into one of [notifiableStates] (or undergoes a `review -> in_progress` rework)
  /// and carries a valid chat [BoardCard.originChatContextId].
  ///
  /// Returns the persisted [ChatTimelineEntry], or `null` if no notification applies.
  Future<ChatTimelineEntry?> handleCardStateChanged(
    BoardCard previous,
    BoardCard updated,
  ) async {
    if (_disposed || previous.state == updated.state) {
      return null;
    }
    final isRework = previous.state == BoardCardState.review &&
        updated.state == BoardCardState.inProgress;
    if (!notifiableStates.contains(updated.state) && !isRework) {
      return null;
    }

    final target = _resolveChatStreamTarget(updated);
    if (target == null) {
      return null;
    }

    final latestEntry =
        updated.discussionLog.isNotEmpty ? updated.discussionLog.last : null;
    final latestComment = _trimCommentExcerpt(latestEntry?.message);
    final latestEventKind = latestEntry?.eventKind;
    final latestActorId = latestEntry?.actorId;

    final nowUtc = _clock().toUtc().toIso8601String();
    final availableActions = updated.isPostApprovalIntegrationEscalation
        ? switch (updated.state) {
            BoardCardState.needsInput => const <String>[
                'retry_integrate',
                'answer_resume',
                'view_diff',
              ],
            _ => const <String>[
                'retry_integrate',
                'view_diff',
                'open_card_editor',
              ],
          }
        : availableActionsForState(updated.state);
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
      'integrationStatus': updated.integrationStatus.wireValue,
      if (updated.conflictedFiles.isNotEmpty)
        'conflictedFiles': List<String>.from(updated.conflictedFiles),
      'pendingInput': updated.pendingInput?.toJson(),
      'escalationReason': updated.pendingInput?.escalationReason,
      'reviewComment': ?latestComment,
      'latestDiscussionEventKind': ?latestEventKind,
      'latestDiscussionActorId': ?latestActorId,
      'diagnosticReason': updated.diagnosticReason,
      'availableActions': availableActions,
    };

    final entry = ChatTimelineEntry(
      entryId: _nextEntryId(),
      streamContextId: target.streamContextId,
      kind: ChatTimelineEntryKind.taskNotification,
      timestampUtc: nowUtc,
      personaId: updated.assigneePersonaId ?? updated.originPersonaId,
      displayName: updated.title,
      text: _formatNotificationText(
        previous,
        updated,
        latestComment: latestComment,
      ),
      cwd: updated.targetWorkspaceDir,
      metadata: metadata,
    );

    return _persistAndBroadcast(entry, stateRootDir: target.stateRootDir);
  }

  /// Persists and broadcasts a `task_notification` when mainline integration fails
  /// without a state transition (e.g. repeated retry failure while already escalated) ([D-1810]).
  Future<ChatTimelineEntry?> notifyIntegrationEscalation({
    required BoardCard card,
    required String message,
  }) async {
    if (_disposed) {
      return null;
    }
    final target = _resolveChatStreamTarget(card);
    if (target == null) {
      return null;
    }
    final nowUtc = _clock().toUtc().toIso8601String();
    final availableActions = card.isPostApprovalIntegrationEscalation
        ? switch (card.state) {
            BoardCardState.needsInput => const <String>[
                'retry_integrate',
                'answer_resume',
                'view_diff',
              ],
            _ => const <String>[
                'retry_integrate',
                'view_diff',
                'open_card_editor',
              ],
          }
        : availableActionsForState(card.state);
    final entry = ChatTimelineEntry(
      entryId: _nextEntryId(),
      streamContextId: target.streamContextId,
      kind: ChatTimelineEntryKind.taskNotification,
      timestampUtc: nowUtc,
      personaId: card.assigneePersonaId ?? card.originPersonaId,
      displayName: card.title,
      text: _formatIntegrationEscalationText(card, message: message),
      cwd: card.targetWorkspaceDir,
      metadata: <String, dynamic>{
        'cardId': card.cardId,
        'cardTitle': card.title,
        'fromState': card.state.wireValue,
        'toState': card.state.wireValue,
        'column': card.resolveColumn().wireValue,
        'assigneePersonaId': card.assigneePersonaId,
        'reviewerPersonaId': card.reviewerPersonaId,
        'implementedByPersonaIds':
            List<String>.from(card.implementedByPersonaIds),
        'targetWorkspaceDir': card.targetWorkspaceDir,
        'workingChangeId': card.workingChangeId,
        'integrationStatus': card.integrationStatus.wireValue,
        if (card.conflictedFiles.isNotEmpty)
          'conflictedFiles': List<String>.from(card.conflictedFiles),
        'pendingInput': card.pendingInput?.toJson(),
        'escalationReason': card.pendingInput?.escalationReason,
        'diagnosticReason': card.diagnosticReason,
        'availableActions': availableActions,
      },
    );
    return _persistAndBroadcast(entry, stateRootDir: target.stateRootDir);
  }

  /// Persists and broadcasts a `task_notification` entry when automated review
  /// finishes without transitioning out of `review` (e.g., text-only findings or
  /// runtime/policy/segregation error) so findings are never silently dropped ([D-1510], [D-1512]).
  Future<ChatTimelineEntry?> notifyReviewAttentionRequired({
    required BoardCard card,
    required String reviewerPersonaId,
    required String findingsText,
    bool isError = false,
  }) async {
    if (_disposed) {
      return null;
    }
    final target = _resolveChatStreamTarget(card);
    if (target == null) {
      return null;
    }

    final cleanReviewer = reviewerPersonaId.trim().isNotEmpty
        ? reviewerPersonaId.trim()
        : (card.reviewerPersonaId?.trim().isNotEmpty ?? false)
            ? card.reviewerPersonaId!.trim()
            : 'reviewer';
    final excerpt = _trimCommentExcerpt(findingsText) ??
        (isError
            ? '自動レビュー実行中にエラーが発生しました。'
            : '自動レビューが遷移未確定で終了しました。');
    final statusLabel =
        isError ? '自動レビューエラー・確認待ち' : '自動レビュー所見あり・確認待ち';
    final eventKind = isError
        ? BoardDiscussionEntry.eventKindReviewError
        : BoardDiscussionEntry.eventKindReviewFindingsPending;
    final nowUtc = _clock().toUtc().toIso8601String();

    final entry = ChatTimelineEntry(
      entryId: _nextEntryId(),
      streamContextId: target.streamContextId,
      kind: ChatTimelineEntryKind.taskNotification,
      timestampUtc: nowUtc,
      personaId: cleanReviewer,
      displayName: card.title,
      text: '[Task ${card.cardId}] ${card.title} -> REVIEW ($statusLabel)\n'
          'Reviewer (@$cleanReviewer): $excerpt',
      cwd: card.targetWorkspaceDir,
      metadata: <String, dynamic>{
        'cardId': card.cardId,
        'cardTitle': card.title,
        'fromState': card.state.wireValue,
        'toState': card.state.wireValue,
        'column': card.resolveColumn().wireValue,
        'assigneePersonaId': card.assigneePersonaId,
        'reviewerPersonaId': cleanReviewer,
        'implementedByPersonaIds':
            List<String>.from(card.implementedByPersonaIds),
        'targetWorkspaceDir': card.targetWorkspaceDir,
        'workingChangeId': card.workingChangeId,
        'pendingInput': card.pendingInput?.toJson(),
        'escalationReason': card.pendingInput?.escalationReason,
        'reviewComment': excerpt,
        'latestDiscussionEventKind': eventKind,
        'latestDiscussionActorId': cleanReviewer,
        'diagnosticReason': card.diagnosticReason,
        'availableActions': availableActionsForState(card.state),
      },
    );

    return _persistAndBroadcast(entry, stateRootDir: target.stateRootDir);
  }

  ({String streamContextId, String stateRootDir})? _resolveChatStreamTarget(
    BoardCard card,
  ) {
    final rawOrigin = card.originChatContextId?.trim();
    if (rawOrigin == null || rawOrigin.isEmpty) {
      return null;
    }

    final effectivePersona =
        (card.originPersonaId?.trim().isNotEmpty ?? false)
            ? card.originPersonaId!.trim()
            : (card.assigneePersonaId?.trim().isNotEmpty ?? false)
                ? card.assigneePersonaId!.trim()
                : (isBotMode ? 'default' : 'mode_a');

    final streamContextId = ChatTimelineStore.resolveStreamContextId(
      isBotMode: isBotMode,
      personaId: effectivePersona,
      contextId: rawOrigin,
    );
    if (streamContextId == null) {
      return null;
    }

    final stateRootDir = stateRootDirProvider(card).trim();
    if (stateRootDir.isEmpty) {
      return null;
    }
    return (streamContextId: streamContextId, stateRootDir: stateRootDir);
  }

  Future<ChatTimelineEntry> _persistAndBroadcast(
    ChatTimelineEntry entry, {
    required String stateRootDir,
  }) async {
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

  static String? _trimCommentExcerpt(String? raw) {
    if (raw == null) {
      return null;
    }
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    if (trimmed.length <= maxCommentExcerptLength) {
      return trimmed;
    }
    return '${trimmed.substring(0, maxCommentExcerptLength)}…';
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

  static String _formatNotificationText(
    BoardCard previous,
    BoardCard updated, {
    String? latestComment,
  }) {
    final buf = StringBuffer(
      'Card "${updated.title}" (${updated.cardId}) moved '
      '${previous.state.wireValue} -> ${updated.state.wireValue}.',
    );
    if (updated.isPostApprovalIntegrationEscalation) {
      if (updated.state == BoardCardState.needsInput &&
          updated.pendingInput != null &&
          updated.pendingInput!.question.trim().isNotEmpty) {
        buf.write(' ${updated.pendingInput!.question.trim()}');
      }
      if (updated.conflictedFiles.isNotEmpty) {
        buf.write('\nConflicted files: ${updated.conflictedFiles.join(', ')}');
      }
      if (latestComment != null && latestComment.isNotEmpty) {
        buf.write('\n$latestComment');
      }
      buf.write(
        '\nAction required: resolve the issue and run retry_integrate (or re-implement).',
      );
      return buf.toString();
    }
    if (updated.state == BoardCardState.needsInput &&
        updated.pendingInput != null &&
        updated.pendingInput!.question.trim().isNotEmpty) {
      buf.write(' ${updated.pendingInput!.question.trim()}');
    } else if (updated.state == BoardCardState.done &&
        latestComment != null &&
        latestComment.isNotEmpty) {
      buf.write('\n$latestComment');
    } else if (previous.state == BoardCardState.review &&
        updated.state == BoardCardState.inProgress &&
        latestComment != null &&
        latestComment.isNotEmpty) {
      buf.write('\nRework feedback: $latestComment');
    } else if (updated.diagnosticReason != null &&
        updated.diagnosticReason!.trim().isNotEmpty) {
      buf.write(' (${updated.diagnosticReason!.trim()})');
    }
    return buf.toString();
  }

  static String _formatIntegrationEscalationText(
    BoardCard card, {
    required String message,
  }) {
    final buf = StringBuffer(
      'Card "${card.title}" (${card.cardId}) mainline integration escalation '
      '(${card.state.wireValue}): $message',
    );
    if (card.conflictedFiles.isNotEmpty) {
      buf.write('\nConflicted files: ${card.conflictedFiles.join(', ')}');
    }
    buf.write(
      '\nAction required: resolve the issue and run retry_integrate (or re-implement).',
    );
    return buf.toString();
  }
}
