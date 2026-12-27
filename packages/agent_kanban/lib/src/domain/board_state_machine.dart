import 'package:meta/meta.dart';

import '../core_deps.dart';
import 'board_card_model.dart';
import 'board_discussion_and_prompt.dart';
import 'board_enums.dart';

/// Pure output of a permitted [BoardStateMachine.evaluateTransition] ([D-906]).
@immutable
class BoardTransitionOutcome {
  const BoardTransitionOutcome({
    required this.card,
    required this.fromState,
    required this.toState,
    required this.discussionEntry,
    this.wasRework = false,
    this.wasEscalatedToNeedsInput = false,
    this.escalationReason,
  });

  /// Updated deep-copied card reflecting the transition.
  final BoardCard card;

  /// Previous state before transition.
  final BoardCardState fromState;

  /// Resulting effective state (may be `needs_input` on rework/replan escalation).
  final BoardCardState toState;

  /// Timeline entry appended to [card].
  final BoardDiscussionEntry discussionEntry;

  /// Whether this transition was a `review -> in_progress` rework request
  /// (including when escalated to `needs_input` at `maxReworks`).
  final bool wasRework;

  /// Whether rework or replan limits triggered automatic escalation to `needs_input`.
  final bool wasEscalatedToNeedsInput;

  /// Escalation reason code if [wasEscalatedToNeedsInput] is `true`.
  final String? escalationReason;
}

/// Normalized context passed through the ordered [BoardStateMachine] guard pipeline ([D-1906]).
final class _TransitionEvalContext {
  const _TransitionEvalContext({
    required this.card,
    required this.fromState,
    required this.toState,
    required this.actorType,
    required this.trimmedPersona,
    required this.effectiveActorId,
    required this.trimmedComment,
    required this.isReplanBlocker,
    required this.pendingInput,
    required this.timestampUtc,
  });

  final BoardCard card;
  final BoardCardState fromState;
  final BoardCardState toState;
  final BoardActorType actorType;
  final String? trimmedPersona;
  final String effectiveActorId;
  final String trimmedComment;
  final bool isReplanBlocker;
  final PendingInputPrompt? pendingInput;
  final String timestampUtc;

  String get defaultSessionKey =>
      '${card.assigneePersonaId ?? 'default'}::card:${card.cardId}';
}

/// Pure Ring 0 Kanban board state machine enforcing Segregation of Duties,
/// conflict guards, transition integrity, and rework/replan escalation ([D-906] §5.2, [D-1906]).
class BoardStateMachine {
  const BoardStateMachine._();

  /// Parses [rawState] into a [BoardCardState] or returns `EINVAL: INVALID_CARD_STATE`.
  static SyscallResult<BoardCardState> parseStateOrError(String rawState) {
    final parsed = BoardCardState.tryParse(rawState);
    if (parsed == null) {
      return SyscallResult<BoardCardState>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_CARD_STATE',
          message: 'Unknown board card state "$rawState".',
          recoverable: true,
        ),
      );
    }
    return SyscallResult<BoardCardState>.success(parsed);
  }

  /// Evaluates a requested transition without mutating the input [card].
  ///
  /// Enforces all [D-906] §5.2 invariants via an ordered 6-stage guard pipeline:
  /// 1. Presence & self-transition guard (`ENOENT: CARD_NOT_FOUND`, `ECONFLICT: INVALID_BOARD_TRANSITION`).
  /// 2. `toState == done` rule (allowed source states / post-approval recovery,
  ///    unresolved conflict guard `CARD_HAS_CONFLICTS`, and Segregation of Duties
  ///    `EPERM: SEGREGATION_OF_DUTIES_VIOLATION`).
  /// 3. `review -> in_progress` rework rule (`EINVAL: EMPTY_REWORK_COMMENT`,
  ///    `reworkCount + 1 >= maxReworks` escalation to `needs_input` with `MAX_REWORKS_EXCEEDED`).
  /// 4. Non-done edge legality guard (`_allowedNonDoneTransitions` and system post-done escalation).
  /// 5. Replan blocker rule (`replanCount + 1 >= maxReplans` escalation to `needs_input`
  ///    with `MAX_REPLANS_EXCEEDED`).
  /// 6. General permitted transition builder.
  static SyscallResult<BoardTransitionOutcome> evaluateTransition({
    required BoardCard? card,
    required BoardCardState toState,
    required BoardActorType actorType,
    String? actorPersonaId,
    String? comment,
    bool isReplanBlocker = false,
    PendingInputPrompt? pendingInput,
    DateTime? nowUtc,
  }) {
    // Stage 1: Card presence and self-transition guard.
    final presenceError = _guardCardPresenceAndSelfTransition(
      card: card,
      toState: toState,
    );
    if (presenceError != null) {
      return presenceError;
    }

    final resolvedCard = card!;
    final trimmedPersona = actorPersonaId?.trim();
    final ctx = _TransitionEvalContext(
      card: resolvedCard,
      fromState: resolvedCard.state,
      toState: toState,
      actorType: actorType,
      trimmedPersona: trimmedPersona,
      effectiveActorId: (trimmedPersona != null && trimmedPersona.isNotEmpty)
          ? trimmedPersona
          : actorType.wireValue,
      trimmedComment: comment?.trim() ?? '',
      isReplanBlocker: isReplanBlocker,
      pendingInput: pendingInput,
      timestampUtc: (nowUtc ?? DateTime.now()).toUtc().toIso8601String(),
    );

    // Stage 2: Strict guard for transitions to `done`.
    if (ctx.toState == BoardCardState.done) {
      return _evaluateDoneTransitionRule(ctx);
    }

    // Stage 3: Rework (`review -> in_progress`) with mandatory comment and limit escalation.
    if (ctx.fromState == BoardCardState.review &&
        ctx.toState == BoardCardState.inProgress) {
      return _evaluateReviewReworkRule(ctx);
    }

    // Stage 4: Validate non-done transition edge legality.
    final edgeError = _guardNonDoneEdgeLegality(ctx);
    if (edgeError != null) {
      return edgeError;
    }

    // Stage 5: Replan blocker limit escalation (`replanCount + 1 >= maxReplans`).
    if (ctx.isReplanBlocker && ctx.toState == BoardCardState.blocked) {
      return _evaluateReplanBlockerRule(ctx);
    }

    // Stage 6: General permitted transition.
    return _buildGeneralTransitionResult(ctx);
  }

  static SyscallResult<BoardTransitionOutcome>?
      _guardCardPresenceAndSelfTransition({
    required BoardCard? card,
    required BoardCardState toState,
  }) {
    if (card == null) {
      return const SyscallResult<BoardTransitionOutcome>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'CARD_NOT_FOUND',
          message: 'Board card was not found.',
          recoverable: true,
        ),
      );
    }
    if (card.state == toState) {
      return SyscallResult<BoardTransitionOutcome>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'INVALID_BOARD_TRANSITION',
          message:
              'Card "${card.cardId}" is already in state "${card.state.wireValue}".',
          recoverable: true,
          details: <String, dynamic>{
            'cardId': card.cardId,
            'fromState': card.state.wireValue,
            'toState': toState.wireValue,
          },
        ),
      );
    }
    return null;
  }

  static SyscallResult<BoardTransitionOutcome> _evaluateDoneTransitionRule(
    _TransitionEvalContext ctx,
  ) {
    final card = ctx.card;
    final fromState = ctx.fromState;
    final allowedForDone = ctx.actorType == BoardActorType.human
        ? _humanAllowedDoneSourceStates
        : const <BoardCardState>{BoardCardState.review};
    final isPostApprovalRecovery = card.isPostApprovalIntegrationEscalation &&
        (ctx.actorType == BoardActorType.human ||
            ctx.actorType == BoardActorType.system);
    if (!allowedForDone.contains(fromState) && !isPostApprovalRecovery) {
      return SyscallResult<BoardTransitionOutcome>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'INVALID_BOARD_TRANSITION',
          message:
              '${ctx.actorType.wireValue} cannot transition card "${card.cardId}" directly from "${fromState.wireValue}" to "done".',
          recoverable: true,
          details: <String, dynamic>{
            'cardId': card.cardId,
            'actorType': ctx.actorType.wireValue,
            'fromState': fromState.wireValue,
            'toState': ctx.toState.wireValue,
          },
        ),
      );
    }

    if (card.hasConflicts || card.conflictedFiles.isNotEmpty) {
      return SyscallResult<BoardTransitionOutcome>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'CARD_HAS_CONFLICTS',
          message:
              'Cannot mark card "${card.cardId}" as done while unresolved conflicts exist.',
          recoverable: true,
          details: <String, dynamic>{
            'cardId': card.cardId,
            'conflictedFiles': List<String>.from(card.conflictedFiles),
          },
        ),
      );
    }

    if (ctx.actorType == BoardActorType.bot) {
      final botPersonaId =
          (ctx.trimmedPersona == null || ctx.trimmedPersona!.isEmpty)
              ? 'default'
              : ctx.trimmedPersona!;
      if (card.hasImplementer(botPersonaId)) {
        return SyscallResult<BoardTransitionOutcome>.failure(
          SyscallError(
            code: SyscallErrorCode.eperm,
            reason: 'SEGREGATION_OF_DUTIES_VIOLATION',
            message:
                'Self-approval denied: persona "$botPersonaId" participated in implementing card "${card.cardId}" and cannot approve review -> done.',
            recoverable: false,
            hint:
                'Do not close this card yourself or call sys_request_input to ask a reviewer; end your turn so an independent reviewer persona or a human can approve this card.',
            details: <String, dynamic>{
              'cardId': card.cardId,
              'actorPersonaId': botPersonaId,
              'implementedByPersonaIds': card.implementedByPersonaIds,
            },
          ),
        );
      }
    }

    final entry = BoardDiscussionEntry(
      timestampUtc: ctx.timestampUtc,
      actorType: ctx.actorType.wireValue,
      actorId: ctx.effectiveActorId,
      eventKind: 'transition',
      fromState: fromState.wireValue,
      toState: BoardCardState.done.wireValue,
      message: ctx.trimmedComment.isNotEmpty
          ? ctx.trimmedComment
          : 'Approved and transitioned to done.',
    );
    final updated = card.copyWith(
      state: BoardCardState.done,
      hasConflicts: false,
      conflictedFiles: const <String>[],
      clearPendingInput: true,
      clearDiagnosticReason:
          BoardCard.isAutoReviewDiagnosticReason(card.diagnosticReason) ||
              BoardCard.isIntegrationDiagnosticReason(card.diagnosticReason) ||
              card.isPostApprovalIntegrationEscalation,
      updatedAtUtc: ctx.timestampUtc,
      discussionLog: <BoardDiscussionEntry>[...card.discussionLog, entry],
    );
    return SyscallResult<BoardTransitionOutcome>.success(
      BoardTransitionOutcome(
        card: updated,
        fromState: fromState,
        toState: BoardCardState.done,
        discussionEntry: entry,
      ),
    );
  }

  static SyscallResult<BoardTransitionOutcome> _evaluateReviewReworkRule(
    _TransitionEvalContext ctx,
  ) {
    final card = ctx.card;
    final fromState = ctx.fromState;
    if (ctx.trimmedComment.isEmpty) {
      return const SyscallResult<BoardTransitionOutcome>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'EMPTY_REWORK_COMMENT',
          message:
              'A non-empty rework comment is required when sending a card from review back to in_progress.',
          recoverable: true,
        ),
      );
    }

    final nextReworkCount = card.reworkCount + 1;
    if (nextReworkCount >= card.maxReworks) {
      final escalationPrompt = ctx.pendingInput ??
          PendingInputPrompt(
            question:
                'Rework limit reached ($nextReworkCount/${card.maxReworks}). Please advise how to proceed.',
            options: const <String>[
              'Continue with guidance',
              'Reassign / Adjust scope',
              'Pause card',
            ],
            contextSummary: ctx.trimmedComment,
            sessionKey: ctx.defaultSessionKey,
            escalationReason: PendingInputPrompt.reasonMaxReworksExceeded,
            requestedAtUtc: ctx.timestampUtc,
          );
      final entry = BoardDiscussionEntry(
        timestampUtc: ctx.timestampUtc,
        actorType: ctx.actorType.wireValue,
        actorId: ctx.effectiveActorId,
        eventKind: 'escalation',
        fromState: fromState.wireValue,
        toState: BoardCardState.needsInput.wireValue,
        message:
            'Rework limit reached ($nextReworkCount/${card.maxReworks}): ${ctx.trimmedComment}',
      );
      final updated = card.copyWith(
        state: BoardCardState.needsInput,
        reworkCount: nextReworkCount,
        pendingInput: escalationPrompt,
        clearDiagnosticReason:
            BoardCard.isAutoReviewDiagnosticReason(card.diagnosticReason),
        updatedAtUtc: ctx.timestampUtc,
        discussionLog: <BoardDiscussionEntry>[...card.discussionLog, entry],
      );
      return SyscallResult<BoardTransitionOutcome>.success(
        BoardTransitionOutcome(
          card: updated,
          fromState: fromState,
          toState: BoardCardState.needsInput,
          discussionEntry: entry,
          wasRework: true,
          wasEscalatedToNeedsInput: true,
          escalationReason: PendingInputPrompt.reasonMaxReworksExceeded,
        ),
      );
    }

    final entry = BoardDiscussionEntry(
      timestampUtc: ctx.timestampUtc,
      actorType: ctx.actorType.wireValue,
      actorId: ctx.effectiveActorId,
      eventKind: 'rework',
      fromState: fromState.wireValue,
      toState: BoardCardState.inProgress.wireValue,
      message: ctx.trimmedComment,
    );
    final updated = card.copyWith(
      state: BoardCardState.inProgress,
      reworkCount: nextReworkCount,
      clearPendingInput: true,
      clearDiagnosticReason:
          BoardCard.isAutoReviewDiagnosticReason(card.diagnosticReason),
      updatedAtUtc: ctx.timestampUtc,
      discussionLog: <BoardDiscussionEntry>[...card.discussionLog, entry],
    );
    return SyscallResult<BoardTransitionOutcome>.success(
      BoardTransitionOutcome(
        card: updated,
        fromState: fromState,
        toState: BoardCardState.inProgress,
        discussionEntry: entry,
        wasRework: true,
      ),
    );
  }

  static SyscallResult<BoardTransitionOutcome>? _guardNonDoneEdgeLegality(
    _TransitionEvalContext ctx,
  ) {
    final isSystemPostDoneEscalation = ctx.fromState == BoardCardState.done &&
        ctx.actorType == BoardActorType.system &&
        _systemAllowedPostDoneTargets.contains(ctx.toState);
    final allowedTargets = _allowedNonDoneTransitions[ctx.fromState];
    if (!isSystemPostDoneEscalation &&
        (allowedTargets == null || !allowedTargets.contains(ctx.toState))) {
      return SyscallResult<BoardTransitionOutcome>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'INVALID_BOARD_TRANSITION',
          message: ctx.fromState == BoardCardState.done
              ? 'Card "${ctx.card.cardId}" is already in terminal state "done".'
              : 'Transition "${ctx.fromState.wireValue}" -> "${ctx.toState.wireValue}" is not permitted for card "${ctx.card.cardId}".',
          recoverable: true,
          details: <String, dynamic>{
            'cardId': ctx.card.cardId,
            'fromState': ctx.fromState.wireValue,
            'toState': ctx.toState.wireValue,
          },
        ),
      );
    }
    return null;
  }

  static SyscallResult<BoardTransitionOutcome> _evaluateReplanBlockerRule(
    _TransitionEvalContext ctx,
  ) {
    final card = ctx.card;
    final fromState = ctx.fromState;
    final nextReplanCount = card.replanCount + 1;
    if (nextReplanCount >= card.maxReplans) {
      final escalationPrompt = ctx.pendingInput ??
          PendingInputPrompt(
            question:
                'Replan limit reached ($nextReplanCount/${card.maxReplans}). Please advise how to proceed.',
            options: const <String>[
              'Approve revised plan',
              'Adjust scope',
              'Pause card',
            ],
            contextSummary: ctx.trimmedComment.isNotEmpty
                ? ctx.trimmedComment
                : 'Replan requested.',
            sessionKey: ctx.defaultSessionKey,
            escalationReason: PendingInputPrompt.reasonMaxReplansExceeded,
            requestedAtUtc: ctx.timestampUtc,
          );
      final entry = BoardDiscussionEntry(
        timestampUtc: ctx.timestampUtc,
        actorType: ctx.actorType.wireValue,
        actorId: ctx.effectiveActorId,
        eventKind: 'escalation',
        fromState: fromState.wireValue,
        toState: BoardCardState.needsInput.wireValue,
        message:
            'Replan limit reached ($nextReplanCount/${card.maxReplans})${ctx.trimmedComment.isNotEmpty ? ': ${ctx.trimmedComment}' : ''}',
      );
      final updated = card.copyWith(
        state: BoardCardState.needsInput,
        replanCount: nextReplanCount,
        pendingInput: escalationPrompt,
        updatedAtUtc: ctx.timestampUtc,
        discussionLog: <BoardDiscussionEntry>[...card.discussionLog, entry],
      );
      return SyscallResult<BoardTransitionOutcome>.success(
        BoardTransitionOutcome(
          card: updated,
          fromState: fromState,
          toState: BoardCardState.needsInput,
          discussionEntry: entry,
          wasEscalatedToNeedsInput: true,
          escalationReason: PendingInputPrompt.reasonMaxReplansExceeded,
        ),
      );
    }

    final entry = BoardDiscussionEntry(
      timestampUtc: ctx.timestampUtc,
      actorType: ctx.actorType.wireValue,
      actorId: ctx.effectiveActorId,
      eventKind: 'transition',
      fromState: fromState.wireValue,
      toState: BoardCardState.blocked.wireValue,
      message: ctx.trimmedComment.isNotEmpty
          ? ctx.trimmedComment
          : 'Blocked pending replan ($nextReplanCount/${card.maxReplans}).',
    );
    final updated = card.copyWith(
      state: BoardCardState.blocked,
      replanCount: nextReplanCount,
      clearPendingInput: true,
      updatedAtUtc: ctx.timestampUtc,
      discussionLog: <BoardDiscussionEntry>[...card.discussionLog, entry],
    );
    return SyscallResult<BoardTransitionOutcome>.success(
      BoardTransitionOutcome(
        card: updated,
        fromState: fromState,
        toState: BoardCardState.blocked,
        discussionEntry: entry,
      ),
    );
  }

  static SyscallResult<BoardTransitionOutcome> _buildGeneralTransitionResult(
    _TransitionEvalContext ctx,
  ) {
    final card = ctx.card;
    final fromState = ctx.fromState;
    final toState = ctx.toState;
    final isNeedsInput = toState == BoardCardState.needsInput;
    final effectivePendingInput = isNeedsInput
        ? (ctx.pendingInput ??
            card.pendingInput ??
            (ctx.trimmedComment.isNotEmpty
                ? PendingInputPrompt(
                    question: ctx.trimmedComment,
                    contextSummary: ctx.trimmedComment,
                    sessionKey: ctx.defaultSessionKey,
                    escalationReason: PendingInputPrompt.reasonUserQuestion,
                    requestedAtUtc: ctx.timestampUtc,
                  )
                : null))
        : null;

    final eventKind = isNeedsInput
        ? (effectivePendingInput?.escalationReason ==
                PendingInputPrompt.reasonQuotaExceeded
            ? 'budget_exceeded'
            : 'needs_input')
        : 'transition';

    final entry = BoardDiscussionEntry(
      timestampUtc: ctx.timestampUtc,
      actorType: ctx.actorType.wireValue,
      actorId: ctx.effectiveActorId,
      eventKind: eventKind,
      fromState: fromState.wireValue,
      toState: toState.wireValue,
      message: ctx.trimmedComment.isNotEmpty
          ? ctx.trimmedComment
          : 'Transitioned ${fromState.wireValue} -> ${toState.wireValue}.',
    );
    final updated = card.copyWith(
      state: toState,
      pendingInput: effectivePendingInput,
      clearPendingInput: !isNeedsInput,
      updatedAtUtc: ctx.timestampUtc,
      discussionLog: <BoardDiscussionEntry>[...card.discussionLog, entry],
    );
    return SyscallResult<BoardTransitionOutcome>.success(
      BoardTransitionOutcome(
        card: updated,
        fromState: fromState,
        toState: toState,
        discussionEntry: entry,
      ),
    );
  }

  static const Set<BoardCardState> _systemAllowedPostDoneTargets =
      <BoardCardState>{
    BoardCardState.conflict,
    BoardCardState.needsInput,
    BoardCardState.blocked,
  };

  static const Set<BoardCardState> _humanAllowedDoneSourceStates =
      <BoardCardState>{
    BoardCardState.review,
    BoardCardState.inProgress,
    BoardCardState.paused,
    BoardCardState.needsInput,
  };

  static const Map<BoardCardState, Set<BoardCardState>>
      _allowedNonDoneTransitions = <BoardCardState, Set<BoardCardState>>{
    BoardCardState.backlog: <BoardCardState>{
      BoardCardState.ready,
      BoardCardState.inProgress,
      BoardCardState.paused,
      BoardCardState.blocked,
      BoardCardState.failed,
    },
    BoardCardState.ready: <BoardCardState>{
      BoardCardState.backlog,
      BoardCardState.inProgress,
      BoardCardState.paused,
      BoardCardState.blocked,
      BoardCardState.needsInput,
      BoardCardState.failed,
    },
    BoardCardState.inProgress: <BoardCardState>{
      BoardCardState.ready,
      BoardCardState.review,
      BoardCardState.needsInput,
      BoardCardState.blocked,
      BoardCardState.conflict,
      BoardCardState.paused,
      BoardCardState.failed,
    },
    BoardCardState.review: <BoardCardState>{
      BoardCardState.needsInput,
      BoardCardState.conflict,
      BoardCardState.paused,
      BoardCardState.blocked,
      BoardCardState.failed,
    },
    BoardCardState.needsInput: <BoardCardState>{
      BoardCardState.inProgress,
      BoardCardState.ready,
      BoardCardState.paused,
      BoardCardState.blocked,
      BoardCardState.failed,
    },
    BoardCardState.paused: <BoardCardState>{
      BoardCardState.backlog,
      BoardCardState.ready,
      BoardCardState.inProgress,
      BoardCardState.blocked,
      BoardCardState.needsInput,
      BoardCardState.failed,
    },
    BoardCardState.blocked: <BoardCardState>{
      BoardCardState.backlog,
      BoardCardState.ready,
      BoardCardState.inProgress,
      BoardCardState.needsInput,
      BoardCardState.paused,
      BoardCardState.failed,
    },
    BoardCardState.conflict: <BoardCardState>{
      BoardCardState.inProgress,
      BoardCardState.paused,
      BoardCardState.blocked,
      BoardCardState.needsInput,
      BoardCardState.failed,
    },
    BoardCardState.failed: <BoardCardState>{
      BoardCardState.backlog,
      BoardCardState.ready,
      BoardCardState.paused,
    },
    BoardCardState.done: <BoardCardState>{},
  };
}
