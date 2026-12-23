import 'package:agent_kernel/agent_kernel.dart';

import 'context_window_resolver.dart';

/// Callback notified of pre-inference [ContextPagingReport] telemetry (`[D-207]`, `[D-209]`).
typedef PagingReportObserver = void Function(
  ContextPagingReport report, {
  Pid pid,
});

/// Snapshot of paging telemetry captured for `LlmIoAuditRecord` ([D-1909]).
final class LlmPagingTelemetrySnapshot {
  const LlmPagingTelemetrySnapshot({
    required this.effectiveWindowTokens,
    required this.evictedPagesInStep,
    required this.residentCleanPages,
    required this.evictedCleanPages,
    required this.stalePagesCount,
    required this.swappedDirtyPagesInStep,
    required this.swappedDirtyPagesTotal,
    required this.swappedTurnGroupsInStep,
    this.dirtySwapSkippedReason,
  });

  factory LlmPagingTelemetrySnapshot.fromState({
    required VirtualContextMemory memory,
    ContextWindowSpec? windowSpec,
    ContextPagingReport? pagingReport,
  }) {
    return LlmPagingTelemetrySnapshot(
      effectiveWindowTokens:
          pagingReport?.effectiveWindowTokens ?? windowSpec?.contextWindowTokens,
      evictedPagesInStep: pagingReport?.evictedPagesInStep ?? 0,
      residentCleanPages: pagingReport?.residentCleanPages ??
          memory.pageTable.residentCleanPagesCount,
      evictedCleanPages: pagingReport?.evictedCleanPages ??
          memory.pageTable.evictedCleanPagesCount,
      stalePagesCount:
          pagingReport?.stalePagesCount ?? memory.pageTable.stalePagesCount,
      swappedDirtyPagesInStep: pagingReport?.swappedDirtyPagesInStep ?? 0,
      swappedDirtyPagesTotal: pagingReport?.swappedDirtyPagesTotal ??
          memory.pageTable.swappedDirtyPagesTotal,
      swappedTurnGroupsInStep: pagingReport?.swappedTurnGroupsInStep ?? 0,
      dirtySwapSkippedReason: pagingReport?.dirtySwapSkippedReason,
    );
  }

  final int? effectiveWindowTokens;
  final int evictedPagesInStep;
  final int residentCleanPages;
  final int evictedCleanPages;
  final int stalePagesCount;
  final int swappedDirtyPagesInStep;
  final int swappedDirtyPagesTotal;
  final int swappedTurnGroupsInStep;
  final String? dirtySwapSkippedReason;
}

/// Transactional guard for Case A Step-1 Segment 2 dynamic context summary delta injection ([D-1101], [D-1909]).
///
/// If [commit] is not called before [disposeRollbackIfUncommitted], reliably restores
/// `memory.ephemeralSegment.dynamicContextSummary` without polluting `notifiedPageDirectoryStates`.
final class CaseAPageDeltaTransaction {
  CaseAPageDeltaTransaction({
    required this.memory,
    required this.pager,
    required this.prevDynamicContextSummary,
    required this.pendingNextStates,
  }) : _mutated = true;

  final VirtualContextMemory memory;
  final ContextPager pager;
  final String? prevDynamicContextSummary;
  final Map<String, ({bool resident, PageFreshnessStatus freshness})>
      pendingNextStates;
  bool _mutated;

  bool get isCommitted => !_mutated;

  /// Idempotently rolls back the temporary Segment 2 mutation if not yet committed.
  void rollback() {
    if (_mutated) {
      memory.ephemeralSegment.dynamicContextSummary = prevDynamicContextSummary;
      _mutated = false;
    }
  }

  /// Idempotent `finally`-safe rollback hook.
  void disposeRollbackIfUncommitted() => rollback();

  /// Commits the notified page directory states after inference succeeds.
  void commit() {
    if (!_mutated) {
      return;
    }
    pager.commitNotifiedPageDirectoryStates(memory, pendingNextStates);
    _mutated = false;
  }
}

/// Result returned by [LlmContextFramePreparer.prepareFrame] ([D-1909]).
final class PreparedLlmFrame {
  const PreparedLlmFrame({
    this.error,
    this.pagingReport,
    this.caseATx,
    this.baselineEstimatedTokens = 0,
    this.projected,
  });

  final SyscallError? error;
  final ContextPagingReport? pagingReport;
  final CaseAPageDeltaTransaction? caseATx;
  final int baselineEstimatedTokens;
  final ProjectedPrompt? projected;

  bool get ok => error == null;
}

/// Coordinates context window validation/resolution, freshness checks, Dynamic Frame Resizing,
/// Dirty Swap, Case A/B page-directory delta injection, and prompt projection ([D-1909]).
class LlmContextFramePreparer {
  LlmContextFramePreparer({
    required this.projector,
    required this.pager,
    this.contextWindowSource,
    this.freshnessChecker,
    this.onPagingReport,
  });

  final CanonicalIrProjector projector;
  final ContextPager pager;
  final ContextWindowSource? contextWindowSource;
  final PageFreshnessChecker? freshnessChecker;
  final PagingReportObserver? onPagingReport;

  final Map<Pid, ModelIdentifier> _lastModelByPid = <Pid, ModelIdentifier>{};
  final Map<Pid, ContextWindowSpec> _lastWindowSpecByPid =
      <Pid, ContextWindowSpec>{};

  /// Returns whether switching to [model] for [pid] constitutes a model switch.
  bool isModelSwitch(Pid pid, ModelIdentifier model) {
    final prev = _lastModelByPid[pid];
    return prev != null && prev != model;
  }

  /// Step 2: Validates `maxContextTokens` cap and resolves effective context window.
  Future<SyscallResult<ContextWindowSpec?>> resolveContextWindow({
    required ProcessControlBlock pcb,
    required ModelIdentifier model,
    required int? maxTokens,
    required bool isModelSwitch,
  }) async {
    final source = contextWindowSource;
    if (source is ContextWindowResolver &&
        source.config.maxContextTokens != null) {
      final capErr = source.validateMaxContextTokens(
        systemInstruction: pcb.memory.systemSegment.pinned,
        estimator: pager.estimator,
        reservedOutputTokens: maxTokens ?? 512,
      );
      if (capErr != null) {
        return SyscallResult<ContextWindowSpec?>.failure(capErr);
      }
    }

    if (source == null) {
      return const SyscallResult<ContextWindowSpec?>.success(null);
    }

    final prevWindowSpec = _lastWindowSpecByPid[pcb.pid];
    final forceRefreshPs =
        isModelSwitch || (prevWindowSpec != null && !prevWindowSpec.isLoadedExact);
    final windowSpec = await source.resolve(
      model,
      forceRefreshPs: forceRefreshPs,
    );
    _lastModelByPid[pcb.pid] = model;
    _lastWindowSpecByPid[pcb.pid] = windowSpec;
    return SyscallResult<ContextWindowSpec?>.success(windowSpec);
  }

  /// Step 3: Refreshes freshness, performs Dynamic Frame Resizing + Dirty Swap, and projects prompt.
  Future<PreparedLlmFrame> prepareFrame({
    required SyscallExecutionContext execContext,
    required ModelIdentifier model,
    required ContextWindowSpec? windowSpec,
    required int? maxTokens,
    required bool isModelSwitch,
  }) async {
    final pcb = execContext.pcb;
    final pid = pcb.pid;

    ContextPagingReport? pagingReport;
    if (windowSpec != null) {
      final pagingRes = await pager.refreshAndPrepareFrame(
        memory: pcb.memory,
        targetModel: model,
        windowSpec: windowSpec,
        freshnessChecker: freshnessChecker,
        requestedMaxTokens: maxTokens,
        isModelSwitch: isModelSwitch,
        pcb: pcb,
        pid: pid,
        sessionId: execContext.context.sessionId,
      );
      final error = pagingRes.error;
      pagingReport = error is ContextFrameExceededError
          ? error.report
          : pagingRes.value;
      if (pagingReport != null) {
        onPagingReport?.call(pagingReport, pid: pid);
      }
      if (error != null) {
        return PreparedLlmFrame(error: error, pagingReport: pagingReport);
      }
    } else if (freshnessChecker != null) {
      await pager.refreshFreshness(
        pcb.memory,
        freshnessChecker: freshnessChecker!,
        pcb: pcb,
      );
    }

    // Prune recovered notified Clean Page states and apply one-shot delta notice ([D-1101]).
    pager.pruneRecoveredNotifiedPageStates(pcb.memory);
    final pendingPageDelta = pager.buildPendingPageDirectoryDelta(pcb.memory);
    CaseAPageDeltaTransaction? caseATx;

    if (pendingPageDelta != null) {
      if (pcb.memory.ephemeralSegment.hasInitialUserTurnPending) {
        // Case A (Step 1, including image-only turns): append into Segment 2 dynamicContextSummary ([D-1703] Guard 2).
        final prevSummary = pcb.memory.ephemeralSegment.dynamicContextSummary;
        final existingSummary = prevSummary?.trim();
        pcb.memory.ephemeralSegment.dynamicContextSummary =
            (existingSummary != null && existingSummary.isNotEmpty)
                ? '$existingSummary\n\n${pendingPageDelta.text}'
                : pendingPageDelta.text;
        caseATx = CaseAPageDeltaTransaction(
          memory: pcb.memory,
          pager: pager,
          prevDynamicContextSummary: prevSummary,
          pendingNextStates: pendingPageDelta.nextStates,
        );
      } else {
        // Case B (Step 2+): commit directly to Segment 1 tail for strictly monotonic prefix growth.
        pcb.memory.appendContextNoticeTurn(pendingPageDelta.text);
        pager.commitNotifiedPageDirectoryStates(
          pcb.memory,
          pendingPageDelta.nextStates,
        );
      }
    }

    final baselineEstimatedTokens =
        pager.estimator.estimateMemoryHeuristicTotal(
          pcb.memory,
          targetModel: model,
        );
    final projected = projector.project(
      pcb.memory,
      targetProvider: model.provider.id,
      targetModel: model.modelName,
    );

    return PreparedLlmFrame(
      pagingReport: pagingReport,
      caseATx: caseATx,
      baselineEstimatedTokens: baselineEstimatedTokens,
      projected: projected,
    );
  }

  /// Best-effort sync of loaded Ollama `/api/ps` context window after cold inference
  /// for `local-ollama` and Ollama-backed `openai-compat` endpoints.
  Future<void> syncPostLoadLocalOllamaWindow({
    required Pid pid,
    required ModelIdentifier model,
    required ContextWindowSpec? windowSpec,
  }) async {
    final source = contextWindowSource;
    if (source == null ||
        (model.provider != LlmProviderId.localOllama &&
            model.provider != LlmProviderId.openaiCompat) ||
        windowSpec == null ||
        windowSpec.isLoadedExact) {
      return;
    }
    try {
      final refreshed = await source.resolve(
        model,
        forceRefreshPs: true,
      );
      if (refreshed.isLoadedExact) {
        _lastWindowSpecByPid[pid] = refreshed;
      }
    } catch (_) {
      // Best-effort post-load synchronization.
    }
  }
}
