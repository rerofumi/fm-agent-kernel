import 'package:agent_domain/agent_domain.dart';
import 'package:agent_kernel/agent_kernel.dart';

import '../actor_session_manager.dart';
import '../prompts/agent_prompts.dart';
import 'board_card_session_binder.dart';
import 'board_coordinator.dart';

/// Executes independent `:review` sessions and evaluates post-turn review fallback
/// reminders & attention notifications ([D-1507], [D-1510], [D-1915]).
class BoardReviewRunner {
  const BoardReviewRunner({
    required this.coordinator,
    required this.ledger,
    required this.sessionBinder,
    required this.actorSessionManagerProvider,
    required this.isDisposed,
    required this.onEmitEvent,
    required this.activeCancelTokenForCard,
  });

  final BoardCoordinator coordinator;
  final WorkspaceTaskLedger ledger;
  final BoardCardSessionBinder sessionBinder;
  final ActorSessionManager? Function() actorSessionManagerProvider;
  final bool Function() isDisposed;
  final void Function(BoardEvent event) onEmitEvent;
  final CancellationToken? Function(String cardId) activeCancelTokenForCard;

  /// Executes an automated independent review turn for [cardId].
  Future<void> executeReview({
    required String cardId,
    CancellationToken? cancelToken,
  }) async {
    final actorManager = actorSessionManagerProvider();
    if (actorManager == null || isDisposed()) {
      return;
    }
    final card = ledger.getCard(cardId);
    if (card == null ||
        card.state != BoardCardState.review ||
        card.reviewerPersonaId == null ||
        card.reviewerPersonaId!.trim().isEmpty) {
      return;
    }

    final reviewerId = card.reviewerPersonaId!.trim();
    final contextId = 'card:${card.cardId}:review';
    onEmitEvent(
      BoardEvent(
        kind: BoardEventKind.cardReviewStarted,
        cardId: card.cardId,
        card: card,
        toState: card.state,
        personaId: reviewerId,
        contextId: contextId,
        runPhase: 'review',
        timestampUtc: ledger.clock().toUtc().toIso8601String(),
      ),
    );

    String? reviewFinishErrorReason;
    try {
      await sessionBinder.ensureCardWorkspaceUpToDate(card);

      final openRes = await actorManager.openOrRestoreSession(
        cwd: card.workspaceRoot,
        agentHomeDir: ledger.agentHomeDir,
        personaId: coordinator.isBotMode ? reviewerId : null,
        contextId: contextId,
        customizeConfig: (base) => sessionBinder.attachCardRuntimeToConfig(
          base,
          card: card,
          personaId: reviewerId,
          isReviewSession: true,
        ),
      );
      if (!openRes.ok) {
        reviewFinishErrorReason = openRes.error!.reason;
        await recordReviewErrorFallback(
          cardId: card.cardId,
          reviewerId: reviewerId,
          reason: openRes.error!.reason,
          message:
              '自動レビューセッションの起動に失敗しました（${openRes.error!.reason}）: ${openRes.error!.message}',
        );
        return;
      }

      final session = openRes.value!.session;
      sessionBinder.bindCardWorkspaceToSession(session, card);
      final diffSummary = await sessionBinder.readWorkspaceDiffStatSafe(card);
      final prompt = AgentPrompts.buildCardReviewPrompt(
        card: card,
        diffSummary: diffSummary,
      );

      // Turn 1: Reviewers resolve their own persona model hierarchy without inheriting
      // card.assignedModel / card.assignedReasoningEffort ([D-1503]).
      final runRes = await BoardExecutionRunner.runSessionPrompt(
        coordinator: coordinator,
        actorManager: actorManager,
        session: session,
        cardId: card.cardId,
        userInput: prompt,
        explicitPriority: ExecutionPriority.normal,
        modelOverride: null,
        reasoningEffortOverride: null,
        hasReasoningEffortOverride: false,
        cancelToken: cancelToken,
      );

      await finalizeReviewOutcome(
        cardId: card.cardId,
        actorManager: actorManager,
        session: session,
        reviewerId: reviewerId,
        contextId: contextId,
        runRes: runRes,
      );
    } finally {
      final finalCard = ledger.getCard(card.cardId);
      onEmitEvent(
        BoardEvent(
          kind: BoardEventKind.cardReviewFinished,
          cardId: card.cardId,
          card: finalCard,
          toState: finalCard?.state,
          personaId: reviewerId,
          contextId: contextId,
          runPhase: 'review',
          timestampUtc: ledger.clock().toUtc().toIso8601String(),
          details: <String, dynamic>{
            'error': ?reviewFinishErrorReason,
          },
        ),
      );
    }
  }

  /// Evaluates automated review turn outcome, sends at most one structured
  /// `sys_board_transition` reminder if the reviewer returned text findings without
  /// transitioning out of `review`, and persists findings/error fallback notes + chat
  /// notifications so review results are never silently lost ([D-1507], [D-1510]).
  Future<void> finalizeReviewOutcome({
    required String cardId,
    required ActorSessionManager actorManager,
    required ManagedActorSession session,
    required String reviewerId,
    required String contextId,
    required SyscallResult<BoardCardRunOutcome> runRes,
  }) async {
    if (!runRes.ok) {
      await recordReviewErrorFallback(
        cardId: cardId,
        reviewerId: reviewerId,
        reason: runRes.error!.reason,
        message:
            '自動レビュー実行に失敗しました（${runRes.error!.reason}）: ${runRes.error!.message}',
      );
      return;
    }

    final outcome = runRes.value!;
    final turnResult = outcome.turnResult;

    if (outcome.budgetExceeded) {
      // Already transitioned to `needs_input` (`QUOTA_EXCEEDED`).
      return;
    }
    if (outcome.stepLimitReached) {
      await ledger.pauseCardAtStepLimit(
        cardId: cardId,
        personaId: reviewerId,
        sessionKey: session.sessionKey.canonicalKey,
        stepLimitError: outcome.stepLimitError ?? turnResult?.error,
      );
      return;
    }

    var latestCard = ledger.getCard(cardId) ?? outcome.card;
    if (latestCard.state != BoardCardState.review) {
      // Transition succeeded (`done`, `in_progress` rework, `needs_input`, etc.).
      return;
    }

    if (turnResult != null && turnResult.stopReason == StopReason.needsInput) {
      final req = turnResult.pendingInput;
      final nowUtc = ledger.clock().toUtc().toIso8601String();
      final pending = PendingInputPrompt(
        question: req?.question ??
            'Reviewer requires input to complete review of card "$cardId".',
        options: req?.options ?? const <String>[],
        contextSummary: req?.contextSummary ?? '',
        sessionKey: session.sessionKey.canonicalKey,
        escalationReason: PendingInputPrompt.reasonUserQuestion,
        requestedAtUtc: req?.requestedAtUtc ?? nowUtc,
      );
      await coordinator.transitionCard(
        cardId: cardId,
        toState: BoardCardState.needsInput,
        actorType: BoardActorType.system,
        actorPersonaId: reviewerId,
        comment: pending.question,
        pendingInput: pending,
      );
      return;
    }

    if (turnResult == null || !turnResult.ok) {
      final err = turnResult?.error;
      final errReason = err?.reason ?? 'REVIEW_TURN_FAILED';
      final errMsg = err?.message ?? 'Review turn did not succeed.';
      final partialText = turnResult?.finalText.trim() ?? '';
      final combined = partialText.isNotEmpty
          ? '$partialText\n\n[Review Error: $errReason] $errMsg'
          : '自動レビューがエラーで終了しました（$errReason）: $errMsg';
      await recordReviewErrorFallback(
        cardId: cardId,
        reviewerId: reviewerId,
        reason: errReason,
        message: combined,
      );
      return;
    }

    // Card is still in `review` after a clean `endTurn`: preserve Turn 1 findings
    // and send at most one structured decision reminder in the same review session.
    final initialReviewText = turnResult.finalText.trim();
    if (turnResult.stopReason == StopReason.endTurn) {
      final reminderPrompt =
          AgentPrompts.buildCardReviewDecisionReminderPrompt(cardId: cardId);
      final reminderRes = await BoardExecutionRunner.runSessionPrompt(
        coordinator: coordinator,
        actorManager: actorManager,
        session: session,
        cardId: cardId,
        userInput: reminderPrompt,
        explicitPriority: ExecutionPriority.normal,
        modelOverride: null,
        reasoningEffortOverride: null,
        hasReasoningEffortOverride: false,
        cancelToken: activeCancelTokenForCard(cardId),
      );

      if (!reminderRes.ok) {
        final combined = initialReviewText.isNotEmpty
            ? '$initialReviewText\n\n[Review Reminder Error: ${reminderRes.error!.reason}] ${reminderRes.error!.message}'
            : '自動レビュー判定リマインドが失敗しました（${reminderRes.error!.reason}）: ${reminderRes.error!.message}';
        await recordReviewErrorFallback(
          cardId: cardId,
          reviewerId: reviewerId,
          reason: reminderRes.error!.reason,
          message: combined,
        );
        return;
      }

      final reminderOutcome = reminderRes.value!;
      if (reminderOutcome.budgetExceeded) {
        return;
      }
      if (reminderOutcome.stepLimitReached) {
        await ledger.pauseCardAtStepLimit(
          cardId: cardId,
          personaId: reviewerId,
          sessionKey: session.sessionKey.canonicalKey,
          stepLimitError: reminderOutcome.stepLimitError ??
              reminderOutcome.turnResult?.error,
        );
        return;
      }

      latestCard = ledger.getCard(cardId) ?? reminderOutcome.card;
      if (latestCard.state != BoardCardState.review) {
        // Turn 2 successfully transitioned the card (`done` / `in_progress` / `needs_input`).
        return;
      }

      final reminderTurn = reminderOutcome.turnResult;
      final reminderText = reminderTurn?.finalText.trim() ?? '';
      final reminderErr = reminderTurn?.error;
      final parts = <String>[
        if (initialReviewText.isNotEmpty) initialReviewText,
        if (reminderText.isNotEmpty && reminderText != initialReviewText)
          reminderText,
        if (reminderErr != null)
          '[Review Error: ${reminderErr.reason}] ${reminderErr.message}',
      ];
      final combinedText = parts.isNotEmpty
          ? parts.join('\n\n')
          : '自動レビューが遷移未確定で終了しました（理由: sys_board_transition 未呼出）。';

      if (reminderErr != null ||
          (reminderTurn != null && !reminderTurn.ok)) {
        await recordReviewErrorFallback(
          cardId: cardId,
          reviewerId: reviewerId,
          reason: reminderErr?.reason ?? 'REVIEW_DECISION_FAILED',
          message: combinedText,
        );
      } else {
        final isSodDetected = combinedText.contains(
          'SEGREGATION_OF_DUTIES_VIOLATION',
        );
        if (isSodDetected) {
          await recordReviewErrorFallback(
            cardId: cardId,
            reviewerId: reviewerId,
            reason: 'SEGREGATION_OF_DUTIES_VIOLATION',
            message: combinedText,
          );
        } else {
          await recordReviewPendingFallback(
            cardId: cardId,
            reviewerId: reviewerId,
            message: combinedText,
          );
        }
      }
      return;
    }

    // Non-endTurn stop (e.g., cancelled/blocked) while still in `review`.
    final fallbackMsg = initialReviewText.isNotEmpty
        ? initialReviewText
        : '自動レビューが遷移未確定で終了しました（stopReason: ${turnResult.stopReason.wireName}）。';
    await recordReviewPendingFallback(
      cardId: cardId,
      reviewerId: reviewerId,
      message: fallbackMsg,
    );
  }

  /// Persists review findings when the reviewer ended without calling `sys_board_transition`.
  Future<void> recordReviewPendingFallback({
    required String cardId,
    required String reviewerId,
    required String message,
  }) async {
    final saveRes = await ledger.recordReviewFallbackNote(
      cardId: cardId,
      reviewerPersonaId: reviewerId,
      message: message,
      eventKind: BoardDiscussionEntry.eventKindReviewFindingsPending,
      diagnosticReason: BoardCard.diagnosticAutoReviewDecisionPending,
    );
    final savedCard = saveRes.ok ? saveRes.value : ledger.getCard(cardId);
    if (savedCard != null) {
      await coordinator.chatNotificationBridge.notifyReviewAttentionRequired(
        card: savedCard,
        reviewerPersonaId: reviewerId,
        findingsText: message,
        isError: false,
      );
    }
  }

  /// Persists a structured review failure diagnostic and dispatches a chat attention notice.
  Future<void> recordReviewErrorFallback({
    required String cardId,
    required String reviewerId,
    required String reason,
    required String message,
  }) async {
    final saveRes = await ledger.recordReviewFallbackNote(
      cardId: cardId,
      reviewerPersonaId: reviewerId,
      message: message,
      eventKind: BoardDiscussionEntry.eventKindReviewError,
      diagnosticReason: '${BoardCard.diagnosticAutoReviewFailedPrefix}$reason',
    );
    final savedCard = saveRes.ok ? saveRes.value : ledger.getCard(cardId);
    if (savedCard != null) {
      await coordinator.chatNotificationBridge.notifyReviewAttentionRequired(
        card: savedCard,
        reviewerPersonaId: reviewerId,
        findingsText: message,
        isError: true,
      );
    }
  }
}
