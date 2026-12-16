import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../actor_session_manager.dart';
import '../kernel_bootstrap.dart';
import '../process_runner.dart';
import '../prompts/agent_prompts.dart';
import 'board_coordinator.dart';

/// Turn error reasons indicating a recoverable per-turn step or syscall checkpoint
/// pause rather than a fatal error or card token/cost budget exhaustion ([D-1507]).
const Set<String> kTurnStepLimitReasons = <String>{
  'MAX_STEPS_EXCEEDED',
  'SYSCALL_QUOTA_EXCEEDED',
};

/// Outcome of executing a card turn under [BoardExecutionRunner] with `CardBudget` enforcement ([D-908], [D-1507]).
class BoardCardRunOutcome {
  const BoardCardRunOutcome({
    required this.card,
    required this.turnResult,
    required this.budgetExceeded,
    this.budgetError,
    this.stepLimitReached = false,
    this.stepLimitError,
    required this.deltaTotalTokens,
    required this.deltaUncachedPromptTokens,
    required this.deltaCostMicroUsd,
  });

  /// Latest persisted [BoardCard] after settling usage deltas and any `needs_input` escalation.
  final BoardCard card;

  /// Underlying [AgentTurnResult], or `null` if budget was already exhausted before invoking LLM.
  final AgentTurnResult? turnResult;

  /// `true` when `EDQUOT` occurred during the run OR during the post-run ceiling check (`RV-001`).
  final bool budgetExceeded;

  /// Structured `EDQUOT` error when [budgetExceeded] is `true`.
  final SyscallError? budgetError;

  /// `true` when the turn hit `MAX_STEPS_EXCEEDED` or `SYSCALL_QUOTA_EXCEEDED`
  /// without exceeding the card's cumulative [CardBudget] ([D-1507]).
  final bool stepLimitReached;

  /// Structured step/syscall limit error when [stepLimitReached] is `true`.
  final SyscallError? stepLimitError;

  final int deltaTotalTokens;
  final int deltaUncachedPromptTokens;
  final int deltaCostMicroUsd;
}

/// Asynchronous `BoardEventBus` dispatch queue and autonomous card execution pipeline
/// (`implement`, `review`, `resumeAnswer`) separated from the Level 1 ledger ([D-910], [D-1312]).
///
/// Lock hierarchy ([D-901] §4.2, [D-1323]): never holds `WorkspaceTaskLedger._cardMutex` while
/// awaiting `ActorSessionManager.runPrompt` / LLM inference.
class BoardEventBusRunner {
  BoardEventBusRunner({
    required this.coordinator,
    required this.ledger,
    required this.actorSessionManagerProvider,
    required this.isDisposed,
    required this.onEmitEvent,
  });

  final BoardCoordinator coordinator;
  final WorkspaceTaskLedger ledger;
  final ActorSessionManager? Function() actorSessionManagerProvider;
  final bool Function() isDisposed;
  final void Function(BoardEvent event) onEmitEvent;

  final Queue<_BoardDispatchTask> _queuedCardEvents =
      Queue<_BoardDispatchTask>();
  final Set<String> _activeCardIds = <String>{};
  final Set<String> _activeImplementationCardIds = <String>{};
  final Set<String> _activeReviewCardIds = <String>{};
  final Map<String, CancellationTokenSource> _activeCancelSources =
      <String, CancellationTokenSource>{};
  final List<Completer<void>> _idleWaiters = <Completer<void>>[];
  int _activeCardRunCount = 0;
  bool _drainingQueue = false;

  int get activeCardRunCount => _activeCardRunCount;
  int get queuedCardEventCount => _queuedCardEvents.length;

  /// Unmodifiable view of all card IDs currently executing (implementation, review, or resume) ([D-1511]).
  Set<String> get activeCardIds => Set<String>.unmodifiable(_activeCardIds);

  /// Unmodifiable view of card IDs currently executing an automated review session ([D-1511]).
  Set<String> get activeReviewCardIds =>
      Set<String>.unmodifiable(_activeReviewCardIds);

  /// Returns `true` when [cardId] currently has an active implementation, review,
  /// or resume execution running on this event bus ([D-1402]).
  bool isCardActive(String cardId) => _activeCardIds.contains(cardId);

  /// Returns `true` when [cardId] currently has an active automated review running ([D-1511]).
  bool isCardReviewActive(String cardId) =>
      _activeReviewCardIds.contains(cardId);

  /// Returns `true` when [cardId] currently has an active implementation run ([D-1511]).
  bool isCardImplementationActive(String cardId) =>
      _activeImplementationCardIds.contains(cardId);

  /// Returns `true` when at least one card execution is currently active ([D-1402], [D-1409]).
  bool get hasActiveRuns => _activeCardRunCount > 0;

  bool get isIdle =>
      _activeCardRunCount == 0 &&
      _queuedCardEvents.isEmpty &&
      !_drainingQueue;

  Map<String, dynamic> statusSummary() => <String, dynamic>{
        'activeCardRuns': activeCardRunCount,
        'queuedCardEvents': queuedCardEventCount,
        'isIdle': isIdle,
        'activeCardIds': _activeCardIds.toList(growable: false),
        'activeReviewCardIds': _activeReviewCardIds.toList(growable: false),
      };

  /// Deterministically waits until all active card runs, chained auto-reviews,
  /// and queued `BoardEventBus` events settle (`isIdle == true`; `TA-P4-05`).
  Future<void> waitForIdle({Duration? timeout}) {
    Future<void> drain() async {
      while (true) {
        if (!isIdle) {
          final waiter = Completer<void>();
          _idleWaiters.add(waiter);
          await waiter.future;
        }
        await Future<void>.delayed(Duration.zero);
        if (isIdle) {
          return;
        }
      }
    }

    final future = drain();
    return timeout != null ? future.timeout(timeout) : future;
  }

  /// Enqueues an asynchronous implementation dispatch for [cardId].
  void enqueueAutoDispatch(
    String cardId, {
    String? reworkComment,
  }) {
    if (isDisposed() || actorSessionManagerProvider() == null) {
      return;
    }
    _queuedCardEvents.add(
      _BoardDispatchTask(
        kind: _BoardDispatchKind.implement,
        cardId: cardId,
        reworkComment: reworkComment,
      ),
    );
    unawaited(_pumpEventBus());
  }

  /// Enqueues an asynchronous independent review session (`card:<cardId>:review`) for [cardId].
  ///
  /// When [wait] is `true`, awaits completion and returns the latest persisted [BoardCard] ([D-1511]).
  Future<BoardCard?> enqueueReviewDispatch(
    String cardId, {
    bool wait = false,
  }) async {
    if (isDisposed() || actorSessionManagerProvider() == null) {
      return null;
    }
    final doneCompleter = wait ? Completer<BoardCard>() : null;
    _queuedCardEvents.add(
      _BoardDispatchTask(
        kind: _BoardDispatchKind.review,
        cardId: cardId,
        completionCompleter: doneCompleter,
      ),
    );
    unawaited(_pumpEventBus());
    if (doneCompleter != null) {
      return doneCompleter.future;
    }
    return null;
  }

  /// Enqueues resumption of a `needs_input` card after human answer.
  Future<BoardCard?> enqueueResumeAfterAnswer({
    required String cardId,
    required String answerText,
    String? selectedOption,
    required CardResumeTarget resumeTarget,
    required bool wait,
  }) async {
    final doneCompleter = wait ? Completer<BoardCard>() : null;
    _queuedCardEvents.add(
      _BoardDispatchTask(
        kind: _BoardDispatchKind.resumeAnswer,
        cardId: cardId,
        answerText: answerText,
        selectedOption: selectedOption,
        resumeTarget: resumeTarget,
        completionCompleter: doneCompleter,
      ),
    );
    unawaited(_pumpEventBus());
    if (doneCompleter != null) {
      return doneCompleter.future;
    }
    return null;
  }

  /// Cancels any queued or currently active execution for [cardId].
  /// Returns `true` if at least one queued task was removed or an active run
  /// was signalled to cancel.
  bool cancelCardRun(String cardId) {
    var cancelled = false;
    if (_queuedCardEvents.isNotEmpty) {
      final kept = <_BoardDispatchTask>[];
      while (_queuedCardEvents.isNotEmpty) {
        final task = _queuedCardEvents.removeFirst();
        if (task.cardId == cardId) {
          cancelled = true;
          if (task.completionCompleter != null &&
              !task.completionCompleter!.isCompleted) {
            task.completionCompleter!.completeError(
              StateError('Card "$cardId" was cancelled before execution.'),
            );
          }
        } else {
          kept.add(task);
        }
      }
      for (final task in kept) {
        _queuedCardEvents.addLast(task);
      }
    }
    final activeSource = _activeCancelSources[cardId];
    if (activeSource != null && !activeSource.token.isCancelled) {
      activeSource.cancel('Card deleted');
      cancelled = true;
    }
    if (cancelled) {
      _notifyIdleIfNeeded();
    }
    return cancelled;
  }

  void dispose() {
    for (final source in _activeCancelSources.values) {
      if (!source.token.isCancelled) {
        source.cancel('BoardEventBusRunner disposed');
      }
    }
    _activeCancelSources.clear();
    _queuedCardEvents.clear();
    _notifyIdleIfNeeded();
  }

  Future<void> _pumpEventBus() async {
    if (_drainingQueue || isDisposed()) {
      return;
    }
    _drainingQueue = true;
    try {
      while (!isDisposed() && _queuedCardEvents.isNotEmpty) {
        _BoardDispatchTask? nextTask;
        final skipped = <_BoardDispatchTask>[];
        while (_queuedCardEvents.isNotEmpty) {
          final candidate = _queuedCardEvents.removeFirst();
          if (_activeCardIds.contains(candidate.cardId)) {
            skipped.add(candidate);
          } else {
            nextTask = candidate;
            break;
          }
        }
        for (var i = skipped.length - 1; i >= 0; i--) {
          _queuedCardEvents.addFirst(skipped[i]);
        }
        if (nextTask == null) {
          break;
        }
        _launchDispatchTask(nextTask);
      }
    } finally {
      _drainingQueue = false;
      _notifyIdleIfNeeded();
    }
  }

  void _launchDispatchTask(_BoardDispatchTask task) {
    _activeCardIds.add(task.cardId);
    final cancelSource = CancellationTokenSource();
    final cancelToken = cancelSource.token;
    _activeCancelSources[task.cardId] = cancelSource;
    final isReviewTask = task.kind == _BoardDispatchKind.review ||
        (task.kind == _BoardDispatchKind.resumeAnswer &&
            (task.resumeTarget?.contextId.endsWith(':review') ?? false));
    if (isReviewTask) {
      _activeReviewCardIds.add(task.cardId);
    } else {
      _activeImplementationCardIds.add(task.cardId);
    }
    _activeCardRunCount += 1;

    Future<void> runner() async {
      try {
        switch (task.kind) {
          case _BoardDispatchKind.implement:
            await _executeCardImplementation(task, cancelToken: cancelToken);
          case _BoardDispatchKind.review:
            await _executeCardReview(task, cancelToken: cancelToken);
          case _BoardDispatchKind.resumeAnswer:
            await _executeResumeAfterAnswer(task, cancelToken: cancelToken);
        }
      } on Object catch (e) {
        stderr.writeln(
          '[board_event_bus] Unhandled error for card "${task.cardId}": $e',
        );
      } finally {
        _activeCardIds.remove(task.cardId);
        if (identical(_activeCancelSources[task.cardId], cancelSource)) {
          _activeCancelSources.remove(task.cardId);
        }
        if (isReviewTask) {
          _activeReviewCardIds.remove(task.cardId);
        } else {
          _activeImplementationCardIds.remove(task.cardId);
        }
        try {
          if (!isDisposed() && coordinator.autoArchiveOnIntegrated) {
            final postCard = ledger.getCard(task.cardId);
            if (postCard != null &&
                !postCard.workspaceArchived &&
                postCard.state == BoardCardState.done &&
                postCard.integrationStatus.isSatisfiedForDependency) {
              await ledger.tryAutoArchiveCompletedCard(task.cardId);
            }
          }
        } on Object catch (e) {
          stderr.writeln(
            '[board_event_bus] Post-run auto-archive failed for "${task.cardId}": $e',
          );
        }
        _activeCardRunCount -= 1;
        if (task.completionCompleter != null &&
            !task.completionCompleter!.isCompleted) {
          final latest = ledger.getCard(task.cardId);
          if (latest != null) {
            task.completionCompleter!.complete(latest);
          } else {
            task.completionCompleter!.completeError(
              StateError('Card "${task.cardId}" disappeared during execution.'),
            );
          }
        }
        if (!isDisposed() && _queuedCardEvents.isNotEmpty) {
          unawaited(_pumpEventBus());
        } else {
          _notifyIdleIfNeeded();
        }
      }
    }

    unawaited(runner());
  }

  void _notifyIdleIfNeeded() {
    if (!isIdle && !isDisposed()) {
      return;
    }
    if (_idleWaiters.isEmpty) {
      return;
    }
    final waiters = List<Completer<void>>.from(_idleWaiters);
    _idleWaiters.clear();
    for (final waiter in waiters) {
      if (!waiter.isCompleted) {
        waiter.complete();
      }
    }
  }

  Future<void> _executeCardImplementation(
    _BoardDispatchTask task, {
    CancellationToken? cancelToken,
  }) async {
    final actorManager = actorSessionManagerProvider();
    if (actorManager == null || isDisposed()) {
      return;
    }

    // Step 1: Transition `ready -> in_progress` under brief Level 1 lock, then release BEFORE LLM run.
    final initialCard = await ledger.markCardInProgressForDispatch(task.cardId);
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

    await _ensureCardWorkspaceUpToDate(card);

    final openRes = await actorManager.openOrRestoreSession(
      cwd: card.workspaceRoot,
      agentHomeDir: ledger.agentHomeDir,
      personaId: coordinator.isBotMode ? personaId : null,
      contextId: contextId,
      customizeConfig: (base) => _attachCardRuntimeToConfig(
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
    _bindCardWorkspaceToSession(session, card);
    final isExternalRepo = coordinator.isBotMode &&
        ledger.agentHomeDir != null &&
        !HostPathUtils.pathsEqual(
          card.targetWorkspaceDir,
          ledger.agentHomeDir!,
          makeAbsolute: true,
        );
    final prompt = AgentPrompts.buildCardImplementationPrompt(
      card: card,
      latestReworkComment: task.reworkComment,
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

  Future<void> _executeResumeAfterAnswer(
    _BoardDispatchTask task, {
    CancellationToken? cancelToken,
  }) async {
    final actorManager = actorSessionManagerProvider();
    final target = task.resumeTarget;
    if (actorManager == null || target == null || isDisposed()) {
      return;
    }

    final card = ledger.getCard(task.cardId);
    if (card == null) {
      return;
    }

    final isReviewResume = target.contextId.endsWith(':review');

    onEmitEvent(
      BoardEvent(
        kind: isReviewResume
            ? BoardEventKind.cardReviewStarted
            : BoardEventKind.cardRunStarted,
        cardId: card.cardId,
        card: card,
        toState: card.state,
        personaId: target.personaId,
        contextId: target.contextId,
        runPhase: isReviewResume ? 'review' : 'task',
        timestampUtc: ledger.clock().toUtc().toIso8601String(),
        details: const <String, dynamic>{'resumed': true},
      ),
    );

    await _ensureCardWorkspaceUpToDate(card);

    final openRes = await actorManager.openOrRestoreSession(
      cwd: target.cwd,
      agentHomeDir: target.agentHomeDir,
      personaId: target.agentHomeDir != null ? target.personaId : null,
      contextId: target.contextId,
      resume: true,
      customizeConfig: (base) => _attachCardRuntimeToConfig(
        base,
        card: card,
        personaId: target.personaId,
        isReviewSession: isReviewResume,
      ),
    );
    if (!openRes.ok) {
      if (isReviewResume) {
        await _recordReviewErrorFallback(
          cardId: card.cardId,
          reviewerId: target.personaId,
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
            personaId: target.personaId,
            contextId: target.contextId,
            runPhase: 'review',
            timestampUtc: ledger.clock().toUtc().toIso8601String(),
            details: <String, dynamic>{'error': openRes.error!.reason},
          ),
        );
      } else {
        await ledger.recordRunFailure(
          cardId: card.cardId,
          personaId: target.personaId,
          contextId: target.contextId,
          error: openRes.error!,
        );
      }
      return;
    }

    final session = openRes.value!.session;
    _bindCardWorkspaceToSession(session, card);
    final answerText = task.answerText ?? '';
    final selectedOption = task.selectedOption;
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
            cwd: target.cwd,
            agentHomeDir: target.agentHomeDir,
            sessionId: session.sessionId,
            personaId: target.personaId,
            contextId: target.contextId,
            answerText: answerText,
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
      if (answerText.isNotEmpty) {
        buf.write('\n$answerText');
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
        await _finalizeReviewOutcome(
          cardId: card.cardId,
          actorManager: actorManager,
          session: session,
          reviewerId: target.personaId,
          contextId: target.contextId,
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
            personaId: target.personaId,
            contextId: target.contextId,
            runPhase: 'review',
            timestampUtc: ledger.clock().toUtc().toIso8601String(),
          ),
        );
      }
    } else {
      await _finalizeImplementationOutcome(
        cardId: card.cardId,
        session: session,
        personaId: target.personaId,
        contextId: target.contextId,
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
            enqueueReviewDispatch(cardId);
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

  Future<void> _executeCardReview(
    _BoardDispatchTask task, {
    CancellationToken? cancelToken,
  }) async {
    final actorManager = actorSessionManagerProvider();
    if (actorManager == null || isDisposed()) {
      return;
    }
    final card = ledger.getCard(task.cardId);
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
      await _ensureCardWorkspaceUpToDate(card);

      final openRes = await actorManager.openOrRestoreSession(
        cwd: card.workspaceRoot,
        agentHomeDir: ledger.agentHomeDir,
        personaId: coordinator.isBotMode ? reviewerId : null,
        contextId: contextId,
        customizeConfig: (base) => _attachCardRuntimeToConfig(
          base,
          card: card,
          personaId: reviewerId,
          isReviewSession: true,
        ),
      );
      if (!openRes.ok) {
        reviewFinishErrorReason = openRes.error!.reason;
        await _recordReviewErrorFallback(
          cardId: card.cardId,
          reviewerId: reviewerId,
          reason: openRes.error!.reason,
          message:
              '自動レビューセッションの起動に失敗しました（${openRes.error!.reason}）: ${openRes.error!.message}',
        );
        return;
      }

      final session = openRes.value!.session;
      _bindCardWorkspaceToSession(session, card);
      final diffSummary = await _readWorkspaceDiffStatSafe(card);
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

      await _finalizeReviewOutcome(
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
  Future<void> _finalizeReviewOutcome({
    required String cardId,
    required ActorSessionManager actorManager,
    required ManagedActorSession session,
    required String reviewerId,
    required String contextId,
    required SyscallResult<BoardCardRunOutcome> runRes,
  }) async {
    if (!runRes.ok) {
      await _recordReviewErrorFallback(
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
      await _recordReviewErrorFallback(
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
        cancelToken: _activeCancelSources[cardId]?.token,
      );

      if (!reminderRes.ok) {
        final combined = initialReviewText.isNotEmpty
            ? '$initialReviewText\n\n[Review Reminder Error: ${reminderRes.error!.reason}] ${reminderRes.error!.message}'
            : '自動レビュー判定リマインドが失敗しました（${reminderRes.error!.reason}）: ${reminderRes.error!.message}';
        await _recordReviewErrorFallback(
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
        await _recordReviewErrorFallback(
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
          await _recordReviewErrorFallback(
            cardId: cardId,
            reviewerId: reviewerId,
            reason: 'SEGREGATION_OF_DUTIES_VIOLATION',
            message: combinedText,
          );
        } else {
          await _recordReviewPendingFallback(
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
    await _recordReviewPendingFallback(
      cardId: cardId,
      reviewerId: reviewerId,
      message: fallbackMsg,
    );
  }

  Future<void> _recordReviewPendingFallback({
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

  Future<void> _recordReviewErrorFallback({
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

  KernelBootstrapConfig _attachCardRuntimeToConfig(
    KernelBootstrapConfig base, {
    required BoardCard card,
    required String personaId,
    bool isReviewSession = false,
  }) {
    final List<SyscallHook> hooks;
    if (isReviewSession) {
      // Automated review sessions NEVER install CardImplementationTrackerHook so
      // verification `sys_exec` runs cannot pollute `implementedByPersonaIds` ([D-1509]).
      final filtered = base.hooks
          .where((h) => h is! CardImplementationTrackerHook)
          .toList(growable: true);
      final alreadyGuarded = filtered.any(
        (h) =>
            h is ReviewSessionSourceWriteGuardHook &&
            h.cardId == card.cardId &&
            h.personaId.toLowerCase() == personaId.toLowerCase(),
      );
      if (!alreadyGuarded) {
        filtered.add(
          ReviewSessionSourceWriteGuardHook(
            cardId: card.cardId,
            personaId: personaId,
          ),
        );
      }
      hooks = filtered;
    } else {
      final alreadyTracked = base.hooks.any(
        (h) =>
            h is CardImplementationTrackerHook &&
            h.cardId == card.cardId &&
            h.personaId.toLowerCase() == personaId.toLowerCase(),
      );
      hooks = alreadyTracked
          ? base.hooks
          : <SyscallHook>[
              ...base.hooks,
              CardImplementationTrackerHook(
                coordinator: coordinator,
                cardId: card.cardId,
                personaId: personaId,
                workspaceRoot: card.workspaceRoot,
                jjDriver: ledger.jjDriverForCard(card),
              ),
            ];
    }
    final wsName = WorkspaceTaskLedger.normalizeOptional(card.workspaceName);
    final wsRoot = WorkspaceTaskLedger.normalizeOptional(card.workspaceRoot);
    final isIsolatedCardWs =
        wsName != null && wsName != 'default' && wsRoot != null;
    return base.copyWith(
      hooks: hooks,
      boardCoordinator: coordinator,
      stackedTaskManager: base.stackedTaskManager ?? ledger.stackedTaskManager,
      onTeamEvent: base.onTeamEvent ?? coordinator.onTeamEvent,
      jjWorkspaceName: isIsolatedCardWs ? wsName : base.jjWorkspaceName,
      jjWorkspaceRoot: isIsolatedCardWs
          ? p.normalize(p.absolute(wsRoot))
          : base.jjWorkspaceRoot,
      initialJjTxContext: isIsolatedCardWs
          ? _buildCardJjTxContext(card)
          : base.initialJjTxContext,
    );
  }

  Future<void> _ensureCardWorkspaceUpToDate(BoardCard card) async {
    final wsRoot = card.workspaceRoot.trim();
    if (wsRoot.isEmpty || !Directory(p.join(wsRoot, '.jj')).existsSync()) {
      return;
    }
    final jjDriver = ledger.jjDriverForCard(card);
    if (jjDriver == null) {
      return;
    }
    await jjDriver.updateStaleWorkspace(repositoryPath: wsRoot);
  }

  JjTxContext _buildCardJjTxContext(BoardCard card) {
    final lastOp = WorkspaceTaskLedger.normalizeOptional(card.lastSyncedOpId);
    final workingId = WorkspaceTaskLedger.normalizeOptional(card.workingChangeId);
    return JjTxContext(
      state: TxState.active,
      baseOpId: lastOp,
      parentChangeId: WorkspaceTaskLedger.normalizeOptional(card.baseChangeId),
      workingChangeId: workingId,
      currentOpId: lastOp,
      anchorWorkingChangeId: workingId,
      allowedCheckpointOpIds:
          lastOp != null ? <String>[lastOp] : const <String>[],
    );
  }

  void _bindCardWorkspaceToSession(
    ManagedActorSession session,
    BoardCard card,
  ) {
    final wsName = WorkspaceTaskLedger.normalizeOptional(card.workspaceName);
    final wsRoot = WorkspaceTaskLedger.normalizeOptional(card.workspaceRoot);
    if (wsName == null || wsName == 'default' || wsRoot == null) {
      return;
    }
    final pcb = session.bootstrap.pcb;
    pcb.jjWorkspaceName = wsName;
    pcb.jjWorkspaceRoot = p.normalize(p.absolute(wsRoot));
    pcb.jjContext.state = TxState.active;
    final baseId = WorkspaceTaskLedger.normalizeOptional(card.baseChangeId);
    if (baseId != null) {
      pcb.jjContext.parentChangeId = baseId;
    }
    final workingId = WorkspaceTaskLedger.normalizeOptional(card.workingChangeId);
    if (workingId != null) {
      pcb.jjContext.workingChangeId = workingId;
      pcb.jjContext.anchorWorkingChangeId = workingId;
    }
    final lastOp = WorkspaceTaskLedger.normalizeOptional(card.lastSyncedOpId);
    if (lastOp != null) {
      pcb.jjContext.baseOpId ??= lastOp;
      pcb.jjContext.updateSnapshot(currentOpId: lastOp);
    }
  }

  /// Reads non-destructive `jj diff --stat` for review prompts via [JjDriver.diffStatSnapshot] ([D-1307]).
  Future<String> _readWorkspaceDiffStatSafe(BoardCard card) async {
    final wsRoot = card.workspaceRoot;
    if (wsRoot.trim().isEmpty ||
        !Directory(p.join(wsRoot, '.jj')).existsSync()) {
      return '';
    }
    try {
      final driver = ledger.jjDriverForCard(card);
      if (driver != null) {
        final res = await driver.diffStatSnapshot(
          workspaceRoot: wsRoot,
          ignoreWorkingCopy: true,
        );
        return res.ok ? res.value! : '';
      }
      final mutex = ledger.repoLockRegistry.mutexForWorkspace(wsRoot);
      final runner = JjCliRunner(jjExecutable: ledger.jjExecutable);
      return await mutex.synchronized(() async {
        final res = await runner.diffStat(
          workingDirectory: wsRoot,
          ignoreWorkingCopy: true,
        );
        return res.ok ? res.value! : '';
      });
    } on Object {
      return '';
    }
  }
}

/// Executes a card turn with two-tier `CardBudget` ceiling injection, `try / finally`
/// delta settlement, and `RV-001` post-run budget overrun inspection ([D-907], [D-908]).
///
/// Lock hierarchy ([D-901] §4.2, [D-1323]): never holds `WorkspaceTaskLedger._cardMutex` during LLM execution.
class BoardExecutionRunner {
  const BoardExecutionRunner._();

  static const Set<String> _postRunExceededReasons = <String>{
    'TOKEN_QUOTA_EXCEEDED',
    'UNCACHED_TOKEN_QUOTA_EXCEEDED',
    'COST_QUOTA_EXCEEDED',
    'WALL_TIME_QUOTA_EXCEEDED',
  };

  /// Injects remaining [CardBudget] ceilings into [pcb] via `pcb.updateQuota(...)`,
  /// invokes [runTurn] outside `_cardMutex`, settles exact usage deltas, performs
  /// the `RV-001` post-run ceiling check even on `StopReason.endTurn`, restores
  /// `pcb.quota`, and transitions to `needs_input` (`QUOTA_EXCEEDED`) while
  /// preserving workspace files if exceeded.
  static Future<SyscallResult<BoardCardRunOutcome>> executeCardRun({
    required BoardCoordinator coordinator,
    required String cardId,
    required ProcessControlBlock pcb,
    required Future<AgentTurnResult> Function() runTurn,
    String? sessionKey,
    bool transitionToNeedsInputOnQuotaExceeded = true,
  }) async {
    final initialCard = coordinator.getCard(cardId);
    if (initialCard == null) {
      return SyscallResult<BoardCardRunOutcome>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'CARD_NOT_FOUND',
          message: 'Board card "$cardId" was not found.',
          recoverable: true,
        ),
      );
    }

    // 1. Pre-run check: if remaining CardBudget is already <= 0, stop before calling LLM.
    final preExceeded = initialCard.budget.checkExceeded();
    if (preExceeded != null) {
      var updatedCard = initialCard;
      if (transitionToNeedsInputOnQuotaExceeded) {
        final settleRes = await coordinator.settleCardBudgetRun(
          cardId: cardId,
          deltaTotalTokens: 0,
          deltaUncachedPromptTokens: 0,
          deltaCostMicroUsd: 0,
          quotaExceededError: preExceeded,
          sessionKey: sessionKey,
        );
        if (settleRes.ok && settleRes.value != null) {
          updatedCard = settleRes.value!;
        }
      }
      return SyscallResult<BoardCardRunOutcome>.success(
        BoardCardRunOutcome(
          card: updatedCard,
          turnResult: null,
          budgetExceeded: true,
          budgetError: preExceeded,
          deltaTotalTokens: 0,
          deltaUncachedPromptTokens: 0,
          deltaCostMicroUsd: 0,
        ),
      );
    }

    // 2. Inject effective ceiling `min(baseQuota, before + remaining)` without resetting session usage.
    final baseQuota = pcb.quota;
    final beforeTotal = pcb.quotaUsage.totalTokensUsed;
    final beforeUncached = pcb.quotaUsage.uncachedPromptTokensUsed;
    final beforeCost = pcb.quotaUsage.costMicroUsdUsed;

    final remTotal = initialCard.budget.remainingTotalTokens;
    final remUncached = initialCard.budget.remainingUncachedPromptTokens;
    final remCost = initialCard.budget.remainingCostMicroUsd;

    final effectiveMaxTotal = _minNullable(
      baseQuota.maxTotalTokens,
      remTotal != null ? beforeTotal + remTotal : null,
    );
    final effectiveMaxUncached = _minNullable(
      baseQuota.maxUncachedPromptTokens,
      remUncached != null ? beforeUncached + remUncached : null,
    );
    final effectiveMaxCost = _minNullable(
      baseQuota.maxCostMicroUsd,
      remCost != null ? beforeCost + remCost : null,
    );

    final effectiveQuota = ResourceQuota(
      maxChildProcesses: baseQuota.maxChildProcesses,
      maxSyscallCountPerTurn: baseQuota.maxSyscallCountPerTurn,
      maxTotalSyscalls: baseQuota.maxTotalSyscalls,
      maxTotalTokens: effectiveMaxTotal,
      maxUncachedPromptTokens: effectiveMaxUncached,
      maxCostMicroUsd: effectiveMaxCost,
      maxWallTimeMs: baseQuota.maxWallTimeMs,
    );

    pcb.updateQuota(effectiveQuota);

    AgentTurnResult? turnResult;
    SyscallError? quotaError;
    var stepLimitReached = false;
    SyscallError? stepLimitError;
    var deltaTotal = 0;
    var deltaUncached = 0;
    var deltaCost = 0;
    BoardCard latestCard = initialCard;
    Object? uncaughtError;
    StackTrace? uncaughtStack;

    try {
      turnResult = await runTurn();
    } catch (e, st) {
      uncaughtError = e;
      uncaughtStack = st;
    } finally {
      final rawDeltaTotal = pcb.quotaUsage.totalTokensUsed - beforeTotal;
      final rawDeltaUncached =
          pcb.quotaUsage.uncachedPromptTokensUsed - beforeUncached;
      final rawDeltaCost = pcb.quotaUsage.costMicroUsdUsed - beforeCost;
      deltaTotal = rawDeltaTotal > 0 ? rawDeltaTotal : 0;
      deltaUncached = rawDeltaUncached > 0 ? rawDeltaUncached : 0;
      deltaCost = rawDeltaCost > 0 ? rawDeltaCost : 0;

      // RV-001 Post-Run Budget Overrun Inspection BEFORE restoring baseQuota.
      final currentSnapshot = coordinator.getCard(cardId) ?? initialCard;
      final projectedBudget = currentSnapshot.budget.addUsage(
        totalTokens: deltaTotal,
        uncachedPromptTokens: deltaUncached,
        costMicroUsd: deltaCost,
      );
      final cardBudgetErr = projectedBudget.checkExceeded();
      final pcbCheck = pcb.quotaUsage.checkBeforeSyscall(pcb.quota);
      final pcbPostRunErr =
          (pcbCheck != null && _postRunExceededReasons.contains(pcbCheck.reason))
              ? pcbCheck
              : null;

      // Exclude per-turn step/syscall limits from CardBudget `QUOTA_EXCEEDED`
      // unless a true token/cost/wall-time budget ceiling was also exceeded ([D-1507], RV-007).
      final isStepLimitStop = turnResult != null &&
          kTurnStepLimitReasons.contains(turnResult.error?.reason);
      if (cardBudgetErr != null || pcbPostRunErr != null) {
        quotaError = cardBudgetErr ?? pcbPostRunErr;
      } else if (!isStepLimitStop &&
          turnResult != null &&
          (turnResult.stopReason == StopReason.quotaExceeded ||
              turnResult.error?.code == SyscallErrorCode.edquot)) {
        quotaError = turnResult.error;
      } else {
        quotaError = null;
      }
      if (isStepLimitStop && quotaError == null) {
        stepLimitReached = true;
        stepLimitError = turnResult.error;
      }

      pcb.updateQuota(baseQuota);

      if (deltaTotal > 0 ||
          deltaUncached > 0 ||
          deltaCost > 0 ||
          quotaError != null) {
        final settleRes = await coordinator.settleCardBudgetRun(
          cardId: cardId,
          deltaTotalTokens: deltaTotal,
          deltaUncachedPromptTokens: deltaUncached,
          deltaCostMicroUsd: deltaCost,
          quotaExceededError:
              transitionToNeedsInputOnQuotaExceeded ? quotaError : null,
          sessionKey: sessionKey,
        );
        if (settleRes.ok && settleRes.value != null) {
          latestCard = settleRes.value!;
        }
      } else {
        latestCard = coordinator.getCard(cardId) ?? initialCard;
      }
    }

    if (uncaughtError != null) {
      Error.throwWithStackTrace(uncaughtError, uncaughtStack!);
    }

    return SyscallResult<BoardCardRunOutcome>.success(
      BoardCardRunOutcome(
        card: latestCard,
        turnResult: turnResult,
        budgetExceeded: quotaError != null,
        budgetError: quotaError,
        stepLimitReached: stepLimitReached,
        stepLimitError: stepLimitError,
        deltaTotalTokens: deltaTotal,
        deltaUncachedPromptTokens: deltaUncached,
        deltaCostMicroUsd: deltaCost,
      ),
    );
  }

  /// Convenience wrapper running a prompt through [ActorSessionManager.runPrompt]
  /// under [executeCardRun]'s `CardBudget` ceiling and post-run inspection ([D-908]).
  static Future<SyscallResult<BoardCardRunOutcome>> runSessionPrompt({
    required BoardCoordinator coordinator,
    required ActorSessionManager actorManager,
    required ManagedActorSession session,
    required String cardId,
    required String userInput,
    ExecutionPriority? explicitPriority,
    String? modelOverride,
    String? reasoningEffortOverride,
    bool hasReasoningEffortOverride = false,
    String? dynamicContextSummary,
    CancellationToken? cancelToken,
    bool transitionToNeedsInputOnQuotaExceeded = true,
  }) async {
    SyscallError? promptDispatchError;
    final runRes = await executeCardRun(
      coordinator: coordinator,
      cardId: cardId,
      pcb: session.bootstrap.pcb,
      sessionKey: session.sessionKey.canonicalKey,
      transitionToNeedsInputOnQuotaExceeded:
          transitionToNeedsInputOnQuotaExceeded,
      runTurn: () async {
        final res = await actorManager.runPrompt(
          sessionId: session.sessionId,
          userInput: userInput,
          explicitPriority: explicitPriority ?? ExecutionPriority.normal,
          hasBoundTask: true,
          modelOverride: modelOverride,
          reasoningEffortOverride: reasoningEffortOverride,
          hasReasoningEffortOverride: hasReasoningEffortOverride,
          dynamicContextSummary: dynamicContextSummary,
          cancelToken: cancelToken,
        );
        if (!res.ok) {
          promptDispatchError = res.error!;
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
    if (!runRes.ok) {
      return runRes;
    }
    if (promptDispatchError != null &&
        !runRes.value!.budgetExceeded &&
        !runRes.value!.stepLimitReached) {
      return SyscallResult<BoardCardRunOutcome>.failure(promptDispatchError!);
    }
    return runRes;
  }

  static int? _minNullable(int? a, int? b) {
    if (a == null) {
      return b;
    }
    if (b == null) {
      return a;
    }
    return a < b ? a : b;
  }
}

enum _BoardDispatchKind {
  implement,
  review,
  resumeAnswer,
}

class _BoardDispatchTask {
  const _BoardDispatchTask({
    required this.kind,
    required this.cardId,
    this.reworkComment,
    this.answerText,
    this.selectedOption,
    this.resumeTarget,
    this.completionCompleter,
  });

  final _BoardDispatchKind kind;
  final String cardId;
  final String? reworkComment;
  final String? answerText;
  final String? selectedOption;
  final CardResumeTarget? resumeTarget;
  final Completer<BoardCard>? completionCompleter;
}
