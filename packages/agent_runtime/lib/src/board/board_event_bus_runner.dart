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

/// Outcome of executing a card turn under [BoardExecutionRunner] with `CardBudget` enforcement ([D-908]).
class BoardCardRunOutcome {
  const BoardCardRunOutcome({
    required this.card,
    required this.turnResult,
    required this.budgetExceeded,
    this.budgetError,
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
  final List<Completer<void>> _idleWaiters = <Completer<void>>[];
  int _activeCardRunCount = 0;
  bool _drainingQueue = false;

  int get activeCardRunCount => _activeCardRunCount;
  int get queuedCardEventCount => _queuedCardEvents.length;

  /// Returns `true` when [cardId] currently has an active implementation, review,
  /// or resume execution running on this event bus ([D-1402]).
  bool isCardActive(String cardId) => _activeCardIds.contains(cardId);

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
  void enqueueReviewDispatch(String cardId) {
    if (isDisposed() || actorSessionManagerProvider() == null) {
      return;
    }
    _queuedCardEvents.add(
      _BoardDispatchTask(
        kind: _BoardDispatchKind.review,
        cardId: cardId,
      ),
    );
    unawaited(_pumpEventBus());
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

  void dispose() {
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
    _activeCardRunCount += 1;

    Future<void> runner() async {
      try {
        switch (task.kind) {
          case _BoardDispatchKind.implement:
            await _executeCardImplementation(task);
          case _BoardDispatchKind.review:
            await _executeCardReview(task);
          case _BoardDispatchKind.resumeAnswer:
            await _executeResumeAfterAnswer(task);
        }
      } on Object catch (e) {
        stderr.writeln(
          '[board_event_bus] Unhandled error for card "${task.cardId}": $e',
        );
      } finally {
        _activeCardRunCount -= 1;
        _activeCardIds.remove(task.cardId);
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

  Future<void> _executeCardImplementation(_BoardDispatchTask task) async {
    final actorManager = actorSessionManagerProvider();
    if (actorManager == null || isDisposed()) {
      return;
    }

    // Step 1: Transition `ready -> in_progress` under brief Level 1 lock, then release BEFORE LLM run.
    final card = await ledger.markCardInProgressForDispatch(task.cardId);
    if (card == null || isDisposed()) {
      return;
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
    );

    await _finalizeImplementationOutcome(
      cardId: card.cardId,
      session: session,
      personaId: personaId,
      contextId: contextId,
      runRes: runRes,
    );
  }

  Future<void> _executeResumeAfterAnswer(_BoardDispatchTask task) async {
    final actorManager = actorSessionManagerProvider();
    final target = task.resumeTarget;
    if (actorManager == null || target == null || isDisposed()) {
      return;
    }

    final card = ledger.getCard(task.cardId);
    if (card == null) {
      return;
    }

    onEmitEvent(
      BoardEvent(
        kind: BoardEventKind.cardRunStarted,
        cardId: card.cardId,
        card: card,
        toState: card.state,
        personaId: target.personaId,
        contextId: target.contextId,
        runPhase: 'task',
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
      ),
    );
    if (!openRes.ok) {
      await ledger.recordRunFailure(
        cardId: card.cardId,
        personaId: target.personaId,
        contextId: target.contextId,
        error: openRes.error!,
      );
      return;
    }

    final session = openRes.value!.session;
    _bindCardWorkspaceToSession(session, card);
    final answerText = task.answerText ?? '';
    final selectedOption = task.selectedOption;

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
            modelOverride: card.assignedModel,
            reasoningEffortOverride: card.assignedReasoningEffort?.wireValue,
            hasReasoningEffortOverride: card.assignedReasoningEffort != null,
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
      if (execRes.ok && dispatchErr != null && !execRes.value!.budgetExceeded) {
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
        modelOverride: card.assignedModel,
        reasoningEffortOverride: card.assignedReasoningEffort?.wireValue,
        hasReasoningEffortOverride: card.assignedReasoningEffort != null,
      );
    }

    await _finalizeImplementationOutcome(
      cardId: card.cardId,
      session: session,
      personaId: target.personaId,
      contextId: target.contextId,
      runRes: runRes,
    );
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
      // Already saved as `needs_input`; never advance to `review`.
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
          if (turnResult != null) 'stopReason': turnResult.stopReason.wireName,
        },
      ),
    );
  }

  Future<void> _executeCardReview(_BoardDispatchTask task) async {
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
        runPhase: 'task',
        timestampUtc: ledger.clock().toUtc().toIso8601String(),
      ),
    );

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
      ),
    );
    if (!openRes.ok) {
      onEmitEvent(
        BoardEvent(
          kind: BoardEventKind.cardReviewFinished,
          cardId: card.cardId,
          card: ledger.getCard(card.cardId),
          toState: ledger.getCard(card.cardId)?.state,
          personaId: reviewerId,
          contextId: contextId,
          runPhase: 'task',
          timestampUtc: ledger.clock().toUtc().toIso8601String(),
          details: <String, dynamic>{'error': openRes.error!.reason},
        ),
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

    await BoardExecutionRunner.runSessionPrompt(
      coordinator: coordinator,
      actorManager: actorManager,
      session: session,
      cardId: card.cardId,
      userInput: prompt,
      explicitPriority: ExecutionPriority.normal,
      modelOverride: card.assignedModel,
      reasoningEffortOverride: card.assignedReasoningEffort?.wireValue,
      hasReasoningEffortOverride: card.assignedReasoningEffort != null,
    );

    final finalCard = ledger.getCard(card.cardId);
    onEmitEvent(
      BoardEvent(
        kind: BoardEventKind.cardReviewFinished,
        cardId: card.cardId,
        card: finalCard,
        toState: finalCard?.state,
        personaId: reviewerId,
        contextId: contextId,
        runPhase: 'task',
        timestampUtc: ledger.clock().toUtc().toIso8601String(),
      ),
    );
  }

  KernelBootstrapConfig _attachCardRuntimeToConfig(
    KernelBootstrapConfig base, {
    required BoardCard card,
    required String personaId,
  }) {
    final alreadyTracked = base.hooks.any(
      (h) =>
          h is CardImplementationTrackerHook &&
          h.cardId == card.cardId &&
          h.personaId.toLowerCase() == personaId.toLowerCase(),
    );
    final hooks = alreadyTracked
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

      if (turnResult != null &&
          (turnResult.stopReason == StopReason.quotaExceeded ||
              turnResult.error?.code == SyscallErrorCode.edquot)) {
        quotaError = turnResult.error ?? cardBudgetErr ?? pcbPostRunErr;
      } else {
        quotaError = cardBudgetErr ?? pcbPostRunErr;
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
    if (promptDispatchError != null && !runRes.value!.budgetExceeded) {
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
