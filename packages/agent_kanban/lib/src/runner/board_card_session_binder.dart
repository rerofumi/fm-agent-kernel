import 'dart:io';

import 'package:path/path.dart' as p;

import '../core_deps.dart';
import '../domain/board_card.dart';
import '../kanban_system_service.dart';
import '../ledger/board_coordinator.dart';

/// Binds isolated card Jujutsu workspaces, `JjTxContext`, and implementation/review
/// tracking hooks to [KernelBootstrapConfig] and [ManagedActorSession] ([D-1915]).
class BoardCardSessionBinder {
  const BoardCardSessionBinder({
    required this.coordinator,
    required this.ledger,
  });

  final BoardCoordinator coordinator;
  final WorkspaceTaskLedger ledger;

  /// Attaches card-scoped hooks, coordinator, stacked task manager, and isolated `jj`
  /// workspace metadata to [base].
  KernelBootstrapConfig attachCardRuntimeToConfig(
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
    // Apply the kanban service contribution idempotently before deriving
    // the child session: `autonomousTaskExecution` inherits the service
    // fields (capability, catalog entries, builders, VFS subpaths, hints)
    // from the receiver, and the guard in `applyContributionToConfig`
    // prevents duplication on already-contributed sessions.
    final contributedBase = KanbanSystemService.applyContributionToConfig(
      base,
      boardCoordinatorProvider: () => coordinator,
      stackedTaskManagerProvider: () => ledger.stackedTaskManager,
    );
    return contributedBase
        .deriveChildSession(
          kind: DerivedSessionKind.autonomousTaskExecution,
          workspaceHostRoot: base.workspaceHostRoot,
          agentHomeDir: base.agentHomeDir,
          personaId: base.personaId,
          executionRoots: base.executionRoots,
          runPhaseOverride: base.runPhaseOverride,
          sessionId: base.sessionId,
          sessionUuid: base.sessionUuid,
          jjWorkspaceName: isIsolatedCardWs ? wsName : base.jjWorkspaceName,
          jjWorkspaceRoot: isIsolatedCardWs
              ? p.normalize(p.absolute(wsRoot))
              : base.jjWorkspaceRoot,
          initialJjTxContext: isIsolatedCardWs
              ? buildCardJjTxContext(card)
              : base.initialJjTxContext,
          quota: base.quota,
          maxStepsPerTurn: base.maxStepsPerTurn,
          maxStepsPerTurnProvider: base.maxStepsPerTurnProvider,
          executionPriority: base.executionPriority,
          leadCspace: base.leadCspace,
          systemInstruction: base.systemInstruction,
          extraSyscalls: base.extraSyscalls,
          extraToolSchemas: base.extraToolSchemas,
          hooks: hooks,
          approvalHandler: base.approvalHandler,
          sessionContextIdProvider: base.sessionContextIdProvider,
          isGroupChatSession: base.isGroupChatSession,
        )
        // NOTE(WP-2A transitional): `KernelBootstrapConfig.boardCoordinator` /
        // `stackedTaskManager` are still typed with the old runtime
        // (`agent_runtime`) classes, so the kanban [coordinator] /
        // `ledger.stackedTaskManager` must NOT be assigned here. They remain
        // reachable via this binder's/coordinator's kanban-typed fields
        // (the hooks above capture [coordinator] directly), and the syscalls
        // themselves are supplied via the kanban contribution applied above
        // (`applyContributionToConfig`, inherited by `deriveChildSession`).
        .copyWith(
          quotaLedger: base.quotaLedger,
          onTeamEvent: base.onTeamEvent ?? coordinator.onTeamEvent,
          llmHooks: base.llmHooks,
          txHooks: base.txHooks,
          onLlmStreamEvent: base.onLlmStreamEvent,
          onProcessLlmStreamEvent: base.onProcessLlmStreamEvent,
          onLlmRetry: base.onLlmRetry,
          onPagingReport: base.onPagingReport,
        );
  }

  /// Runs `jj workspace update-stale` on [card]'s isolated workspace when present.
  Future<void> ensureCardWorkspaceUpToDate(BoardCard card) async {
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

  /// Constructs an active [JjTxContext] seeded from [card]'s persisted change/op IDs.
  JjTxContext buildCardJjTxContext(BoardCard card) {
    final lastOp = WorkspaceTaskLedger.normalizeOptional(card.lastSyncedOpId);
    final workingId =
        WorkspaceTaskLedger.normalizeOptional(card.workingChangeId);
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

  /// Binds [card]'s isolated workspace metadata onto [session]'s live PCB.
  void bindCardWorkspaceToSession(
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
    final workingId =
        WorkspaceTaskLedger.normalizeOptional(card.workingChangeId);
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
  Future<String> readWorkspaceDiffStatSafe(BoardCard card) async {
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
/// delta settlement, and `RV-001` post-run budget overrun inspection ([D-907], [D-908], [D-1915]).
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
