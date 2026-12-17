import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';

import 'board_dag_inspector.dart';
import 'board_events.dart';
import 'board_ledger_models.dart';
import 'card_validation_policy.dart';
import 'ledger_state_store.dart';

/// Card governance transitions, resume-input preparation, step-limit pausing,
/// review fallback notes, budget settlement, and dispatch state updates ([D-1914]).
class CardGovernanceService {
  const CardGovernanceService({
    required LedgerStateStore stateStore,
    required BoardDagInspector dagInspector,
  })  : _stateStore = stateStore,
        _dagInspector = dagInspector;

  final LedgerStateStore _stateStore;
  final BoardDagInspector _dagInspector;

  /// Kernel/runtime-only method recording a Bot [personaId] as having mutated
  /// [cardId]'s workspace and atomically persisting to `store` ([D-906] §5.1).
  Future<SyscallResult<BoardCard>> recordImplementer(
    String cardId,
    String personaId,
  ) {
    return _stateStore.runTransaction((tx) async {
      final card = _stateStore.getCard(cardId);
      if (card == null) {
        return SyscallResult<BoardCard>.failure(
          CardMutationValidator.cardNotFound(cardId),
        );
      }
      final trimmed = personaId.trim();
      if (trimmed.isEmpty || trimmed.toLowerCase() == 'human') {
        return SyscallResult<BoardCard>.success(card);
      }
      final rec = card.withRecordedImplementer(
        trimmed,
        updatedAtUtc: _stateStore.clock().toUtc().toIso8601String(),
      );
      if (!rec.changed) {
        return SyscallResult<BoardCard>.success(card);
      }
      return tx.saveCard(rec.card);
    });
  }

  /// Atomically evaluates and commits a card state transition under `_cardMutex` ([D-906] §5.2, [D-1323]).
  Future<SyscallResult<BoardTransitionOutcome>> transitionCard({
    required String cardId,
    required BoardCardState toState,
    BoardActorType actorType = BoardActorType.human,
    String? actorPersonaId,
    String? comment,
    bool isReplanBlocker = false,
    PendingInputPrompt? pendingInput,
    bool refreshConflictsBeforeDone = true,
  }) {
    return _stateStore.runTransaction((tx) async {
      final card = _stateStore.getCard(cardId);
      if (card == null) {
        return SyscallResult<BoardTransitionOutcome>.failure(
          CardMutationValidator.cardNotFound(cardId),
        );
      }

      BoardCard candidate = card;
      if (toState == BoardCardState.done &&
          refreshConflictsBeforeDone &&
          card.workingChangeId.isNotEmpty &&
          card.workspaceRoot.isNotEmpty &&
          Directory(card.workspaceRoot).existsSync()) {
        final jjDriver = _stateStore.jjDriverForCard(card);
        if (jjDriver != null) {
          final conflictRes = await jjDriver.inspectConflictsNonDestructive(
            rev: card.workingChangeId,
            repositoryPath: card.workspaceRoot,
            namespaceOverride:
                VfsNamespace(workspaceHostRoot: card.workspaceRoot),
          );
          if (conflictRes.ok && conflictRes.value != null) {
            final info = conflictRes.value!;
            final hasConflicts = info['hasConflicts'] == true;
            final files = (info['files'] as List<dynamic>).cast<String>();
            if (hasConflicts != card.hasConflicts ||
                !CardMutationValidator.stringListsEqual(
                  card.conflictedFiles,
                  files,
                )) {
              candidate = card.copyWith(
                hasConflicts: hasConflicts,
                conflictedFiles: files,
              );
            }
          }
        }
      }

      final evalRes = BoardStateMachine.evaluateTransition(
        card: candidate,
        toState: toState,
        actorType: actorType,
        actorPersonaId: actorPersonaId,
        comment: comment,
        isReplanBlocker: isReplanBlocker,
        pendingInput: pendingInput,
        nowUtc: _stateStore.clock(),
      );
      if (!evalRes.ok) {
        // Strict zero-side-effect rejection boundary ([D-901] §4.3).
        return evalRes;
      }

      if (toState == BoardCardState.ready ||
          toState == BoardCardState.inProgress) {
        final unmet = _dagInspector.unmetDependencyCardIdsLocked(candidate);
        if (unmet.isNotEmpty) {
          return SyscallResult<BoardTransitionOutcome>.failure(
            SyscallError(
              code: SyscallErrorCode.econflict,
              reason: 'UNMET_CARD_DEPENDENCIES',
              message:
                  'Card "${card.cardId}" cannot transition to "${toState.wireValue}" while dependencies remain incomplete/unintegrated: ${unmet.join(', ')}.',
              recoverable: true,
              details: <String, dynamic>{
                'cardId': card.cardId,
                'unmetDependencyCardIds': unmet,
              },
            ),
          );
        }
      }

      final outcome = evalRes.value!;
      final saveRes = await tx.saveCard(
        outcome.card,
        buildEventOnCommit: (persistedCard) => BoardEvent(
          kind: BoardEventKind.cardTransitioned,
          cardId: cardId,
          card: persistedCard,
          fromState: outcome.fromState,
          toState: outcome.toState,
          personaId: CardMutationValidator.normalizeOptional(actorPersonaId) ??
              persistedCard.assigneePersonaId,
          contextId: 'card:$cardId',
          runPhase: 'task',
          timestampUtc: outcome.discussionEntry.timestampUtc,
          details: <String, dynamic>{
            'actorType': actorType.wireValue,
            'wasRework': outcome.wasRework,
            'wasEscalatedToNeedsInput': outcome.wasEscalatedToNeedsInput,
            if (outcome.escalationReason != null)
              'escalationReason': outcome.escalationReason,
          },
        ),
      );
      if (!saveRes.ok) {
        return SyscallResult<BoardTransitionOutcome>.failure(saveRes.error!);
      }

      final persistedCard = saveRes.value!;
      final committedOutcome = BoardTransitionOutcome(
        card: persistedCard,
        fromState: outcome.fromState,
        toState: outcome.toState,
        discussionEntry: outcome.discussionEntry,
        wasRework: outcome.wasRework,
        wasEscalatedToNeedsInput: outcome.wasEscalatedToNeedsInput,
        escalationReason: outcome.escalationReason,
      );
      return SyscallResult<BoardTransitionOutcome>.success(committedOutcome);
    });
  }

  /// Atomically validates `needs_input`, updates optional [updatedBudget],
  /// transitions `needs_input -> in_progress` (or `needs_input -> review` when resuming
  /// a paused `:review` session; [D-1508]), and persists under `_cardMutex`.
  Future<SyscallResult<PreparedCardAnswer>> prepareAnswerCardInput({
    required String cardId,
    required String trimmedAnswer,
    required String trimmedOption,
    CardBudget? updatedBudget,
    String eventKind = 'answered',
  }) {
    return _stateStore.runTransaction((tx) async {
      final card = _stateStore.getCard(cardId);
      if (card == null) {
        return SyscallResult<PreparedCardAnswer>.failure(
          CardMutationValidator.cardNotFound(cardId),
        );
      }
      if (card.state != BoardCardState.needsInput) {
        return SyscallResult<PreparedCardAnswer>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'CARD_NOT_AWAITING_INPUT',
            message:
                'Card "$cardId" is in state "${card.state.wireValue}", not "needs_input".',
            recoverable: true,
          ),
        );
      }

      final nowUtc = _stateStore.clock().toUtc().toIso8601String();
      final resumeTarget = resolveCardResumeTarget(
        card: card,
        agentHomeDir: _stateStore.agentHomeDir,
      );
      final isReviewResume = resumeTarget.contextId.endsWith(':review');
      final nextState =
          isReviewResume ? BoardCardState.review : BoardCardState.inProgress;

      final nextBudget = updatedBudget != null
          ? card.budget.copyWith(
              maxTotalTokens: updatedBudget.maxTotalTokens,
              maxUncachedPromptTokens: updatedBudget.maxUncachedPromptTokens,
              maxCostMicroUsd: updatedBudget.maxCostMicroUsd,
            )
          : card.budget;

      final summaryMsg = trimmedOption.isNotEmpty && trimmedAnswer.isNotEmpty
          ? '[$trimmedOption] $trimmedAnswer'
          : (trimmedOption.isNotEmpty ? '[$trimmedOption]' : trimmedAnswer);
      final shouldClearDiagnostic =
          card.diagnosticReason == 'MAX_STEPS_EXCEEDED' ||
              card.diagnosticReason == 'SYSCALL_QUOTA_EXCEEDED' ||
              BoardCard.isAutoReviewDiagnosticReason(card.diagnosticReason);
      final updatedCard = card
          .copyWith(
            budget: nextBudget,
            clearPendingInput: true,
            clearDiagnosticReason: shouldClearDiagnostic,
            state: nextState,
            updatedAtUtc: nowUtc,
          )
          .withAppendedDiscussion(
            BoardDiscussionEntry(
              timestampUtc: nowUtc,
              actorType: BoardActorType.human.wireValue,
              actorId: BoardActorType.human.wireValue,
              eventKind: eventKind,
              fromState: BoardCardState.needsInput.wireValue,
              toState: nextState.wireValue,
              message: summaryMsg,
            ),
          );

      final saveRes = await tx.saveCard(
        updatedCard,
        buildEventOnCommit: (savedCard) => BoardEvent(
          kind: BoardEventKind.cardTransitioned,
          cardId: cardId,
          card: savedCard,
          fromState: BoardCardState.needsInput,
          toState: nextState,
          personaId: isReviewResume
              ? resumeTarget.personaId
              : (savedCard.assigneePersonaId ?? resumeTarget.personaId),
          contextId: resumeTarget.contextId,
          runPhase: isReviewResume ? 'review' : 'task',
          timestampUtc: nowUtc,
          details: <String, dynamic>{
            'answered': true,
            if (eventKind == BoardDiscussionEntry.eventKindResumedContinue)
              'continued': true,
          },
        ),
      );
      if (!saveRes.ok) {
        return SyscallResult<PreparedCardAnswer>.failure(saveRes.error!);
      }
      return SyscallResult<PreparedCardAnswer>.success(
        PreparedCardAnswer(card: saveRes.value!, resumeTarget: resumeTarget),
      );
    });
  }

  /// Atomically transitions [cardId] to resumable `needs_input` with
  /// `escalationReason: STEP_LIMIT_REACHED` without discarding workspace files ([D-1507]).
  Future<SyscallResult<BoardCard>> pauseCardAtStepLimit({
    required String cardId,
    required String personaId,
    required String sessionKey,
    SyscallError? stepLimitError,
  }) {
    return _stateStore.runTransaction((tx) async {
      final current = _stateStore.getCard(cardId);
      if (current == null) {
        return SyscallResult<BoardCard>.failure(
          CardMutationValidator.cardNotFound(cardId),
        );
      }
      _stateStore.activePidByTaskId.remove(cardId);
      final prevState = current.state;
      final nowUtc = _stateStore.clock().toUtc().toIso8601String();
      final reasonCode = stepLimitError?.reason ?? 'MAX_STEPS_EXCEEDED';
      final detailMsg = stepLimitError?.message.trim() ?? '';
      final isReviewSession = sessionKey.endsWith(':review');

      final pending = PendingInputPrompt(
        question:
            'エージェントループ上限に到達したため一時停止しました（途中成果物は保持されています）。確認後「続けて」で再開できます。',
        options: const <String>['続けて'],
        contextSummary: detailMsg,
        sessionKey: sessionKey,
        escalationReason: PendingInputPrompt.reasonStepLimitReached,
        requestedAtUtc: nowUtc,
      );
      final discussionMsg = detailMsg.isNotEmpty
          ? 'エージェントループ上限に到達したため一時停止しました（$reasonCode）: $detailMsg'
          : 'エージェントループ上限に到達したため一時停止しました（$reasonCode）。';
      final updatedCard = current
          .copyWith(
            state: BoardCardState.needsInput,
            diagnosticReason: reasonCode,
            pendingInput: pending,
            updatedAtUtc: nowUtc,
          )
          .withAppendedDiscussion(
            BoardDiscussionEntry(
              timestampUtc: nowUtc,
              actorType: BoardActorType.system.wireValue,
              actorId: personaId,
              eventKind: BoardDiscussionEntry.eventKindStepLimitPaused,
              fromState: prevState.wireValue,
              toState: BoardCardState.needsInput.wireValue,
              message: discussionMsg,
            ),
          );

      return tx.saveCard(
        updatedCard,
        buildEventOnCommit: (saved) => BoardEvent(
          kind: BoardEventKind.cardInputRequested,
          cardId: cardId,
          card: saved,
          fromState: prevState,
          toState: BoardCardState.needsInput,
          personaId: personaId,
          contextId: isReviewSession ? 'card:$cardId:review' : 'card:$cardId',
          runPhase: isReviewSession ? 'review' : 'task',
          timestampUtc: nowUtc,
          details: <String, dynamic>{
            'escalationReason': PendingInputPrompt.reasonStepLimitReached,
            'reason': reasonCode,
          },
        ),
      );
    });
  }

  /// Atomically appends an automated review fallback entry (`review_findings_pending`
  /// or `review_error`) and updates `diagnosticReason` (`AUTO_REVIEW_*`) while keeping
  /// the card in `review` for human attention ([D-1510]).
  Future<SyscallResult<BoardCard>> recordReviewFallbackNote({
    required String cardId,
    required String reviewerPersonaId,
    required String message,
    required String eventKind,
    required String diagnosticReason,
  }) {
    return _stateStore.runTransaction((tx) async {
      final current = _stateStore.getCard(cardId);
      if (current == null) {
        return SyscallResult<BoardCard>.failure(
          CardMutationValidator.cardNotFound(cardId),
        );
      }
      final nowUtc = _stateStore.clock().toUtc().toIso8601String();
      final updatedCard = current
          .copyWith(
            diagnosticReason: diagnosticReason,
            updatedAtUtc: nowUtc,
          )
          .withAppendedDiscussion(
            BoardDiscussionEntry(
              timestampUtc: nowUtc,
              actorType: BoardActorType.bot.wireValue,
              actorId: reviewerPersonaId,
              eventKind: eventKind,
              fromState: current.state.wireValue,
              toState: current.state.wireValue,
              message: message,
            ),
          );
      return tx.saveCard(
        updatedCard,
        buildEventOnCommit: (saved) => BoardEvent(
          kind: BoardEventKind.cardReviewAttentionRequired,
          cardId: cardId,
          card: saved,
          fromState: saved.state,
          toState: saved.state,
          personaId: reviewerPersonaId,
          contextId: 'card:$cardId:review',
          runPhase: 'review',
          timestampUtc: nowUtc,
          details: <String, dynamic>{
            'eventKind': eventKind,
            'diagnosticReason': diagnosticReason,
          },
        ),
      );
    });
  }

  /// Atomically saves an updated [reviewerPersonaId] (if changed), clears stale
  /// `AUTO_REVIEW_*` diagnostic markers, and appends a `review_retriggered` entry
  /// before manual automated review dispatch ([D-1511]).
  Future<SyscallResult<BoardCard>> prepareTriggerCardReview({
    required String cardId,
    required String reviewerPersonaId,
  }) {
    return _stateStore.runTransaction((tx) async {
      final current = _stateStore.getCard(cardId);
      if (current == null) {
        return SyscallResult<BoardCard>.failure(
          CardMutationValidator.cardNotFound(cardId),
        );
      }
      final nowUtc = _stateStore.clock().toUtc().toIso8601String();
      final updatedCard = current
          .copyWith(
            reviewerPersonaId: reviewerPersonaId,
            clearDiagnosticReason:
                BoardCard.isAutoReviewDiagnosticReason(current.diagnosticReason),
            updatedAtUtc: nowUtc,
          )
          .withAppendedDiscussion(
            BoardDiscussionEntry(
              timestampUtc: nowUtc,
              actorType: BoardActorType.human.wireValue,
              actorId: BoardActorType.human.wireValue,
              eventKind: BoardDiscussionEntry.eventKindReviewRetriggered,
              fromState: current.state.wireValue,
              toState: current.state.wireValue,
              message:
                  'Manual automated review triggered for @$reviewerPersonaId.',
            ),
          );
      return tx.saveCard(
        updatedCard,
        buildEventOnCommit: (saved) => BoardEvent(
          kind: BoardEventKind.cardUpdated,
          cardId: cardId,
          card: saved,
          fromState: saved.state,
          toState: saved.state,
          personaId: reviewerPersonaId,
          contextId: 'card:$cardId:review',
          runPhase: 'review',
          timestampUtc: nowUtc,
          details: const <String, dynamic>{'reviewRetriggered': true},
        ),
      );
    });
  }

  /// Updates the [CardBudget] limits for [cardId] and persists atomically ([D-908], [D-912]).
  Future<SyscallResult<BoardCard>> updateCardBudget(
    String cardId,
    CardBudget nextBudget,
  ) {
    return _stateStore.runTransaction((tx) async {
      final err = nextBudget.validate();
      if (err != null) {
        return SyscallResult<BoardCard>.failure(err);
      }
      final card = _stateStore.getCard(cardId);
      if (card == null) {
        return SyscallResult<BoardCard>.failure(
          CardMutationValidator.cardNotFound(cardId),
        );
      }
      final updatedCard = card.copyWith(
        budget: nextBudget,
        updatedAtUtc: _stateStore.clock().toUtc().toIso8601String(),
      );
      return tx.saveCard(updatedCard);
    });
  }

  /// Accumulates Run consumption deltas onto the LATEST persisted [BoardCard] and,
  /// when [quotaExceededError] is non-null, transitions safely to `needs_input`
  /// (`escalationReason: 'QUOTA_EXCEEDED'`) without rolling back workspace changes ([D-908]).
  Future<SyscallResult<BoardCard>> settleCardBudgetRun({
    required String cardId,
    required int deltaTotalTokens,
    required int deltaUncachedPromptTokens,
    required int deltaCostMicroUsd,
    SyscallError? quotaExceededError,
    String? sessionKey,
  }) {
    return _stateStore.runTransaction((tx) async {
      final current = _stateStore.getCard(cardId);
      if (current == null) {
        return SyscallResult<BoardCard>.failure(
          CardMutationValidator.cardNotFound(cardId),
        );
      }

      final nowUtc = _stateStore.clock().toUtc().toIso8601String();
      final nextBudget = current.budget.addUsage(
        totalTokens: deltaTotalTokens,
        uncachedPromptTokens: deltaUncachedPromptTokens,
        costMicroUsd: deltaCostMicroUsd,
      );
      var updatedCard = current.copyWith(
        budget: nextBudget,
        updatedAtUtc: nowUtc,
      );

      BoardCardState? prevStateForEvent;
      if (quotaExceededError != null) {
        prevStateForEvent = current.state;
        final effectiveSessionKey =
            CardMutationValidator.normalizeOptional(sessionKey) ??
                '${current.assigneePersonaId ?? 'default'}::card:${current.cardId}';
        final summary = 'reason=${quotaExceededError.reason}; '
            'consumedTotalTokens=${nextBudget.consumedTotalTokens}/${nextBudget.maxTotalTokens ?? "unlimited"}; '
            'consumedUncachedPromptTokens=${nextBudget.consumedUncachedPromptTokens}/${nextBudget.maxUncachedPromptTokens ?? "unlimited"}; '
            'consumedCostMicroUsd=${nextBudget.consumedCostMicroUsd}/${nextBudget.maxCostMicroUsd ?? "unlimited"}';
        final prompt = PendingInputPrompt(
          question:
              'Card execution budget exceeded (${quotaExceededError.reason}): ${quotaExceededError.message}',
          options: const <String>[
            'Increase budget and continue',
            'Wrap up with current changes',
            'Pause card',
          ],
          contextSummary: summary,
          sessionKey: effectiveSessionKey,
          escalationReason: PendingInputPrompt.reasonQuotaExceeded,
          requestedAtUtc: nowUtc,
        );
        updatedCard = updatedCard
            .copyWith(
              state: BoardCardState.needsInput,
              pendingInput: prompt,
            )
            .withAppendedDiscussion(
              BoardDiscussionEntry(
                timestampUtc: nowUtc,
                actorType: BoardActorType.system.wireValue,
                actorId: 'kernel',
                eventKind: 'budget_exceeded',
                fromState: prevStateForEvent.wireValue,
                toState: BoardCardState.needsInput.wireValue,
                message:
                    'Budget exceeded (${quotaExceededError.reason}): $summary. Workspace changes preserved.',
              ),
            );
      }

      return tx.saveCard(
        updatedCard,
        buildEventOnCommit: quotaExceededError == null
            ? null
            : (saved) => BoardEvent(
                  kind: BoardEventKind.cardBudgetExceeded,
                  cardId: cardId,
                  card: saved,
                  fromState: prevStateForEvent,
                  toState: BoardCardState.needsInput,
                  personaId: saved.assigneePersonaId,
                  contextId: 'card:$cardId',
                  runPhase: 'task',
                  timestampUtc: nowUtc,
                  details: <String, dynamic>{
                    'reason': quotaExceededError.reason,
                    'code': quotaExceededError.code.codeName,
                    'budget': saved.budget.toJson(),
                  },
                ),
      );
    });
  }

  /// Brief Level 1 lock transitioning `ready -> in_progress` for auto-dispatch and returning
  /// the latest card if it is runnable (`in_progress`).
  Future<BoardCard?> markCardInProgressForDispatch(String cardId) {
    return _stateStore.runTransaction((tx) async {
      final card = _stateStore.getCard(cardId);
      if (card == null) {
        return null;
      }
      if (card.state == BoardCardState.ready) {
        if (_dagInspector.unmetDependencyCardIdsLocked(card).isNotEmpty) {
          return null;
        }
        final nowUtc = _stateStore.clock().toUtc().toIso8601String();
        final updatedCard = card
            .copyWith(
              state: BoardCardState.inProgress,
              updatedAtUtc: nowUtc,
            )
            .withAppendedDiscussion(
              BoardDiscussionEntry(
                timestampUtc: nowUtc,
                actorType: BoardActorType.system.wireValue,
                actorId: 'board_event_bus',
                eventKind: 'transition',
                fromState: BoardCardState.ready.wireValue,
                toState: BoardCardState.inProgress.wireValue,
                message: 'Auto-dispatched implementation run.',
              ),
            );
        await tx.saveCard(
          updatedCard,
          buildEventOnCommit: (saved) => BoardEvent(
            kind: BoardEventKind.cardTransitioned,
            cardId: cardId,
            card: saved,
            fromState: BoardCardState.ready,
            toState: BoardCardState.inProgress,
            personaId: saved.assigneePersonaId,
            contextId: 'card:$cardId',
            runPhase: 'task',
            timestampUtc: nowUtc,
          ),
        );
      }
      final latest = _stateStore.getCard(cardId);
      if (latest != null && latest.state == BoardCardState.inProgress) {
        return latest;
      }
      return null;
    });
  }

  /// Brief Level 1 lock recording detected workspace merge conflicts on [cardId].
  Future<void> markCardConflict({
    required String cardId,
    required String latestCommitId,
    required List<String> conflictedFiles,
    required String personaId,
    required String contextId,
  }) {
    return _stateStore.runTransaction((tx) async {
      final card = _stateStore.getCard(cardId);
      if (card == null) {
        return;
      }
      final prev = card.state;
      final nowUtc = _stateStore.clock().toUtc().toIso8601String();
      final updatedCard = card
          .copyWith(
            commitId: latestCommitId,
            hasConflicts: true,
            conflictedFiles: conflictedFiles,
            state: BoardCardState.conflict,
            updatedAtUtc: nowUtc,
          )
          .withAppendedDiscussion(
            BoardDiscussionEntry(
              timestampUtc: nowUtc,
              actorType: BoardActorType.system.wireValue,
              actorId: 'board_event_bus',
              eventKind: 'transition',
              fromState: prev.wireValue,
              toState: BoardCardState.conflict.wireValue,
              message:
                  'Detected merge conflicts in workspace: ${conflictedFiles.join(', ')}.',
            ),
          );
      await tx.saveCard(
        updatedCard,
        buildEventOnCommit: (saved) => BoardEvent(
          kind: BoardEventKind.cardTransitioned,
          cardId: cardId,
          card: saved,
          fromState: prev,
          toState: BoardCardState.conflict,
          personaId: personaId,
          contextId: contextId,
          runPhase: 'task',
          timestampUtc: nowUtc,
        ),
      );
    });
  }

  /// Brief Level 1 lock updating [cardId]'s clean commit ID after implementation completion.
  Future<void> updateCardCommitClean({
    required String cardId,
    required String latestCommitId,
  }) {
    return _stateStore.runTransaction((tx) async {
      final card = _stateStore.getCard(cardId);
      if (card == null) {
        return;
      }
      final updatedCard = card.copyWith(
        commitId: latestCommitId,
        hasConflicts: false,
        conflictedFiles: const <String>[],
        updatedAtUtc: _stateStore.clock().toUtc().toIso8601String(),
      );
      await tx.saveCard(updatedCard);
    });
  }

  /// Brief Level 1 lock recording a fatal run failure on [cardId].
  Future<void> recordRunFailure({
    required String cardId,
    required String personaId,
    required String contextId,
    required SyscallError error,
  }) {
    return _stateStore.runTransaction((tx) async {
      final card = _stateStore.getCard(cardId);
      BoardCard? finalCard;
      if (card != null) {
        final prev = card.state;
        final nowUtc = _stateStore.clock().toUtc().toIso8601String();
        final updatedCard = card
            .copyWith(
              state: BoardCardState.failed,
              diagnosticReason: '${error.code.codeName}: ${error.reason}',
              updatedAtUtc: nowUtc,
            )
            .withAppendedDiscussion(
              BoardDiscussionEntry(
                timestampUtc: nowUtc,
                actorType: BoardActorType.system.wireValue,
                actorId: 'board_event_bus',
                eventKind: 'transition',
                fromState: prev.wireValue,
                toState: BoardCardState.failed.wireValue,
                message: 'Run failed (${error.reason}): ${error.message}',
              ),
            );
        await tx.saveCard(updatedCard);
        finalCard = _stateStore.getCard(cardId);
      }
      tx.emit(
        BoardEvent(
          kind: BoardEventKind.cardRunFinished,
          cardId: cardId,
          card: finalCard,
          toState: finalCard?.state,
          personaId: personaId,
          contextId: contextId,
          runPhase: 'task',
          timestampUtc: _stateStore.clock().toUtc().toIso8601String(),
          details: <String, dynamic>{
            'error': error.reason,
            'errorMessage': error.message,
          },
        ),
      );
    });
  }
}
