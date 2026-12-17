import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';

import '../actor_session_manager.dart';
import '../process_runner.dart';
import '../prompts/agent_prompts.dart';
import 'board_card_session_binder.dart';
import 'board_coordinator.dart';
import 'board_review_runner.dart';

/// Executes `implement` and `resumeAnswer` card dispatches, settles post-turn state
/// transitions, and chains automatic independent review when configured ([D-910], [D-1915]).
class BoardImplementationRunner {
  const BoardImplementationRunner({
    required this.coordinator,
    required this.ledger,
    required this.sessionBinder,
    required this.reviewRunner,
    required this.actorSessionManagerProvider,
    required this.isDisposed,
    required this.onEmitEvent,
    required this.onEnqueueReviewDispatch,
  });

  final BoardCoordinator coordinator;
  final WorkspaceTaskLedger ledger;
  final BoardCardSessionBinder sessionBinder;
  final BoardReviewRunner reviewRunner;
  final ActorSessionManager? Function() actorSessionManagerProvider;
  final bool Function() isDisposed;
  final void Function(BoardEvent event) onEmitEvent;
  final void Function(String cardId) onEnqueueReviewDispatch;

  /// Executes an implementation dispatch for [cardId].
  Future<void> executeImplementation({
    required String cardId,
    String? reworkComment,
    CancellationToken? cancelToken,
  }) async {
    final actorManager = actorSessionManagerProvider();
    if (actorManager == null || isDisposed()) {
      return;
    }

    // Step 1: Transition `ready -> in_progress` under brief Level 1 lock, then release BEFORE LLM run.
    final initialCard = await ledger.markCardInProgressForDispatch(cardId);
    if (initialCard == null || isDisposed()) {
      return;
    }

    // Step 1.5: Rebase unstarted root cards onto the latest committed mainline base ([D-1813]).
    var card = initialCard;
    if (card.parentTaskId == null &&
        card.reworkCount == 0 &&
        card.implementedByPersonaIds.isEmpty &&
        !card.workspaceArchived) {
      final catchUpRes = await ledger.catchUpUnstartedRootCardToMainline(
        card.cardId,
      );
      if (!catchUpRes.ok) {
        await ledger.recordRunFailure(
          cardId: card.cardId,
          personaId: card.assigneePersonaId ??
              (coordinator.isBotMode ? 'default' : 'mode_a'),
          contextId: 'card:${card.cardId}',
          error: catchUpRes.error!,
        );
        return;
      }
      if (catchUpRes.value != null) {
        card = catchUpRes.value!;
      }
    }

    final personaId =
        card.assigneePersonaId ?? (coordinator.isBotMode ? 'default' : 'mode_a');
    final contextId = 'card:${card.cardId}';
    onEmitEvent(
      BoardEvent(
        kind: BoardEventKind.cardRunStarted,
        cardId: card.cardId,
        card: card,
        toState: card.state,
        personaId: personaId,
        contextId: contextId,
        runPhase: 'task',
        timestampUtc: ledger.clock().toUtc().toIso8601String(),
      ),
    );

    await sessionBinder.ensureCardWorkspaceUpToDate(card);

    final openRes = await actorManager.openOrRestoreSession(
      cwd: card.workspaceRoot,
      agentHomeDir: ledger.agentHomeDir,
      personaId: coordinator.isBotMode ? personaId : null,
      contextId: contextId,
      customizeConfig: (base) => sessionBinder.attachCardRuntimeToConfig(
        base,
        card: card,
        personaId: personaId,
      ),
    );
    if (!openRes.ok) {
      await ledger.recordRunFailure(
        cardId: card.cardId,
        personaId: personaId,
        contextId: contextId,
        error: openRes.error!,
      );
      return;
    }

    final session = openRes.value!.session;
    sessionBinder.bindCardWorkspaceToSession(session, card);
    final isExternalRepo = coordinator.isBotMode &&
        ledger.agentHomeDir != null &&
        !HostPathUtils.pathsEqual(
          card.targetWorkspaceDir,
          ledger.agentHomeDir!,
          makeAbsolute: true,
        );
    final prompt = AgentPrompts.buildCardImplementationPrompt(
      card: card,
      latestReworkComment: reworkComment,
      isExternalRepo: isExternalRepo,
    );

    final runRes = await BoardExecutionRunner.runSessionPrompt(
      coordinator: coordinator,
      actorManager: actorManager,
      session: session,
      cardId: card.cardId,
      userInput: prompt,
      explicitPriority: ExecutionPriority.normal,
      modelOverride: card.assignedModel,
      reasoningEffortOverride: card.assignedReasoningEffort?.wireValue,
      hasReasoningEffortOverride: card.assignedReasoningEffort != null,
      cancelToken: cancelToken,
    );

    await _finalizeImplementationOutcome(
      cardId: card.cardId,
      session: session,
      personaId: personaId,
      contextId: contextId,
      runRes: runRes,
    );
  }

  /// Resumes a `needs_input` card after human answer (either implementation or `:review` session).
  Future<void> executeResumeAfterAnswer({
    required String cardId,
    required String? answerText,
    String? selectedOption,
    required CardResumeTarget resumeTarget,
    CancellationToken? cancelToken,
  }) async {
    final actorManager = actorSessionManagerProvider();
    if (actorManager == null || isDisposed()) {
      return;
    }

    final card = ledger.getCard(cardId);
    if (card == null) {
      return;
    }

    final isReviewResume = resumeTarget.contextId.endsWith(':review');

    onEmitEvent(
      BoardEvent(
        kind: isReviewResume
            ? BoardEventKind.cardReviewStarted
            : BoardEventKind.cardRunStarted,
        cardId: card.cardId,
        card: card,
        toState: card.state,
        personaId: resumeTarget.personaId,
        contextId: resumeTarget.contextId,
        runPhase: isReviewResume ? 'review' : 'task',
        timestampUtc: ledger.clock().toUtc().toIso8601String(),
        details: const <String, dynamic>{'resumed': true},
      ),
    );

    await sessionBinder.ensureCardWorkspaceUpToDate(card);

    final openRes = await actorManager.openOrRestoreSession(
      cwd: resumeTarget.cwd,
      agentHomeDir: resumeTarget.agentHomeDir,
      personaId:
          resumeTarget.agentHomeDir != null ? resumeTarget.personaId : null,
      contextId: resumeTarget.contextId,
      resume: true,
      customizeConfig: (base) => sessionBinder.attachCardRuntimeToConfig(
        base,
        card: card,
        personaId: resumeTarget.personaId,
        isReviewSession: isReviewResume,
      ),
    );
    if (!openRes.ok) {
      if (isReviewResume) {
        await reviewRunner.recordReviewErrorFallback(
          cardId: card.cardId,
          reviewerId: resumeTarget.personaId,
          reason: openRes.error!.reason,
          message:
              '自動レビュー再開セッションの起動に失敗しました（${openRes.error!.reason}）: ${openRes.error!.message}',
        );
        final latest = ledger.getCard(card.cardId);
        onEmitEvent(
          BoardEvent(
            kind: BoardEventKind.cardReviewFinished,
            cardId: card.cardId,
            card: latest,
            toState: latest?.state,
            personaId: resumeTarget.personaId,
            contextId: resumeTarget.contextId,
            runPhase: 'review',
            timestampUtc: ledger.clock().toUtc().toIso8601String(),
            details: <String, dynamic>{'error': openRes.error!.reason},
          ),
        );
      } else {
        await ledger.recordRunFailure(
          cardId: card.cardId,
          personaId: resumeTarget.personaId,
          contextId: resumeTarget.contextId,
          error: openRes.error!,
        );
      }
      return;
    }

    final session = openRes.value!.session;
    sessionBinder.bindCardWorkspaceToSession(session, card);
    final effectiveAnswerText = answerText ?? '';
    // Reviewers never inherit card.assignedModel / card.assignedReasoningEffort ([D-1503], [D-1508]).
    final effectiveModelOverride = isReviewResume ? null : card.assignedModel;
    final effectiveEffortOverride =
        isReviewResume ? null : card.assignedReasoningEffort?.wireValue;
    final effectiveHasEffortOverride =
        !isReviewResume && card.assignedReasoningEffort != null;

    final SyscallResult<BoardCardRunOutcome> runRes;
    if (session.isSuspended) {
      SyscallError? dispatchErr;
      final execRes = await BoardExecutionRunner.executeCardRun(
        coordinator: coordinator,
        cardId: card.cardId,
        pcb: session.bootstrap.pcb,
        sessionKey: session.sessionKey.canonicalKey,
        runTurn: () async {
          final res = await actorManager.resumeSession(
            cwd: resumeTarget.cwd,
            agentHomeDir: resumeTarget.agentHomeDir,
            sessionId: session.sessionId,
            personaId: resumeTarget.personaId,
            contextId: resumeTarget.contextId,
            answerText: effectiveAnswerText,
            selectedOption: selectedOption,
            modelOverride: effectiveModelOverride,
            reasoningEffortOverride: effectiveEffortOverride,
            hasReasoningEffortOverride: effectiveHasEffortOverride,
            explicitPriority: ExecutionPriority.normal,
          );
          if (!res.ok) {
            dispatchErr = res.error!;
            return AgentTurnResult.failure(
              turnIndex: 0,
              error: res.error!,
              stopReason: res.error!.code == SyscallErrorCode.edquot
                  ? StopReason.quotaExceeded
                  : StopReason.endTurn,
            );
          }
          return res.value!.turnResult;
        },
      );
      if (execRes.ok &&
          dispatchErr != null &&
          !execRes.value!.budgetExceeded &&
          !execRes.value!.stepLimitReached) {
        runRes = SyscallResult<BoardCardRunOutcome>.failure(dispatchErr!);
      } else {
        runRes = execRes;
      }
    } else {
      final buf = StringBuffer('[Human Guidance / Resume]');
      if (selectedOption != null && selectedOption.isNotEmpty) {
        buf.write('\nSelected option: $selectedOption');
      }
      if (effectiveAnswerText.isNotEmpty) {
        buf.write('\n$effectiveAnswerText');
      }
      runRes = await BoardExecutionRunner.runSessionPrompt(
        coordinator: coordinator,
        actorManager: actorManager,
        session: session,
        cardId: card.cardId,
        userInput: buf.toString(),
        explicitPriority: ExecutionPriority.normal,
        modelOverride: effectiveModelOverride,
        reasoningEffortOverride: effectiveEffortOverride,
        hasReasoningEffortOverride: effectiveHasEffortOverride,
        cancelToken: cancelToken,
      );
    }

    if (isReviewResume) {
      try {
        await reviewRunner.finalizeReviewOutcome(
          cardId: card.cardId,
          actorManager: actorManager,
          session: session,
          reviewerId: resumeTarget.personaId,
          contextId: resumeTarget.contextId,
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
            personaId: resumeTarget.personaId,
            contextId: resumeTarget.contextId,
            runPhase: 'review',
            timestampUtc: ledger.clock().toUtc().toIso8601String(),
          ),
        );
      }
    } else {
      await _finalizeImplementationOutcome(
        cardId: card.cardId,
        session: session,
        personaId: resumeTarget.personaId,
        contextId: resumeTarget.contextId,
        runRes: runRes,
      );
    }
  }

  Future<void> _finalizeImplementationOutcome({
    required String cardId,
    required ManagedActorSession session,
    required String personaId,
    required String contextId,
    required SyscallResult<BoardCardRunOutcome> runRes,
  }) async {
    if (!runRes.ok) {
      await ledger.recordRunFailure(
        cardId: cardId,
        personaId: personaId,
        contextId: contextId,
        error: runRes.error!,
      );
      return;
    }

    final outcome = runRes.value!;
    final turnResult = outcome.turnResult;
    var latestCard = ledger.getCard(cardId) ?? outcome.card;

    // Non-destructively inspect workspace conflicts & latest commitId ([D-910] §2.1(2)).
    var hasConflicts = latestCard.hasConflicts;
    var conflictedFiles = List<String>.from(latestCard.conflictedFiles);
    var latestCommitId = latestCard.commitId;
    final jjDriver = ledger.jjDriverForCard(latestCard);
    if (jjDriver != null &&
        latestCard.workingChangeId.isNotEmpty &&
        latestCard.workspaceRoot.isNotEmpty &&
        Directory(latestCard.workspaceRoot).existsSync()) {
      final conflictRes = await jjDriver.inspectConflictsNonDestructive(
        rev: latestCard.workingChangeId,
        repositoryPath: latestCard.workspaceRoot,
        namespaceOverride:
            VfsNamespace(workspaceHostRoot: latestCard.workspaceRoot),
      );
      if (conflictRes.ok && conflictRes.value != null) {
        final info = conflictRes.value!;
        hasConflicts = info['hasConflicts'] == true;
        conflictedFiles =
            List<String>.from((info['files'] as List<dynamic>).cast<String>());
        final inspectedCommit = (info['commitId'] as String?)?.trim() ?? '';
        if (inspectedCommit.isNotEmpty) {
          latestCommitId = inspectedCommit;
        }
      }
    }

    if (hasConflicts) {
      await ledger.markCardConflict(
        cardId: cardId,
        latestCommitId: latestCommitId,
        conflictedFiles: conflictedFiles,
        personaId: personaId,
        contextId: contextId,
      );
    } else if (outcome.budgetExceeded) {
      // Already saved as `needs_input` (`QUOTA_EXCEEDED`); never advance to `review`.
    } else if (outcome.stepLimitReached) {
      // Non-destructive checkpoint pause preserving workspace files & session history ([D-1507]).
      await ledger.pauseCardAtStepLimit(
        cardId: cardId,
        personaId: personaId,
        sessionKey: session.sessionKey.canonicalKey,
        stepLimitError: outcome.stepLimitError ?? turnResult?.error,
      );
    } else if (turnResult != null &&
        turnResult.stopReason == StopReason.needsInput) {
      final req = turnResult.pendingInput;
      final nowUtc = ledger.clock().toUtc().toIso8601String();
      final pending = PendingInputPrompt(
        question: req?.question ?? 'Input required to continue card "$cardId".',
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
        actorPersonaId: personaId,
        comment: pending.question,
        pendingInput: pending,
      );
    } else if (turnResult != null &&
        (turnResult.stopReason == StopReason.blocked ||
            turnResult.stopReason == StopReason.replanRequired)) {
      final isReplan = turnResult.stopReason == StopReason.replanRequired;
      final report = turnResult.blockReport;
      await coordinator.transitionCard(
        cardId: cardId,
        toState: BoardCardState.blocked,
        actorType: BoardActorType.system,
        actorPersonaId: personaId,
        comment: report?.reason ?? 'Agent reported blocker.',
        isReplanBlocker: isReplan,
      );
    } else if (turnResult != null &&
        turnResult.stopReason == StopReason.cancelled) {
      await coordinator.transitionCard(
        cardId: cardId,
        toState: BoardCardState.paused,
        actorType: BoardActorType.system,
        actorPersonaId: personaId,
        comment: 'Card execution cancelled.',
      );
    } else if (turnResult != null &&
        turnResult.ok &&
        turnResult.stopReason == StopReason.endTurn) {
      final hasDescendants = ledger.hasDescendants(cardId);
      if (hasDescendants) {
        await ledger.syncCardAndCascade(cardId);
      } else if (latestCommitId != latestCard.commitId ||
          latestCard.hasConflicts) {
        await ledger.updateCardCommitClean(
          cardId: cardId,
          latestCommitId: latestCommitId,
        );
      }

      latestCard = ledger.getCard(cardId) ?? latestCard;
      if (latestCard.state == BoardCardState.inProgress &&
          !latestCard.hasConflicts) {
        final revRes = await coordinator.transitionCard(
          cardId: cardId,
          toState: BoardCardState.review,
          actorType: BoardActorType.system,
          actorPersonaId: personaId,
          comment: 'Implementation completed; ready for review.',
        );
        if (revRes.ok) {
          final reviewedCard = revRes.value!.card;
          if (reviewedCard.reviewerPersonaId != null &&
              reviewedCard.reviewerPersonaId!.trim().isNotEmpty) {
            onEnqueueReviewDispatch(cardId);
          }
        }
      }
    } else if (turnResult != null && turnResult.error != null) {
      await ledger.recordRunFailure(
        cardId: cardId,
        personaId: personaId,
        contextId: contextId,
        error: turnResult.error!,
      );
      return;
    }

    final finalCard = ledger.getCard(cardId);
    onEmitEvent(
      BoardEvent(
        kind: BoardEventKind.cardRunFinished,
        cardId: cardId,
        card: finalCard,
        toState: finalCard?.state,
        personaId: personaId,
        contextId: contextId,
        runPhase: 'task',
        timestampUtc: ledger.clock().toUtc().toIso8601String(),
        details: <String, dynamic>{
          'budgetExceeded': outcome.budgetExceeded,
          'stepLimitReached': outcome.stepLimitReached,
          if (turnResult != null) 'stopReason': turnResult.stopReason.wireName,
        },
      ),
    );
  }
}
