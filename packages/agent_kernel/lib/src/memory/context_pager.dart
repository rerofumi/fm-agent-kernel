import 'dart:math' as math;

import '../audit_logger.dart';
import '../context_memory.dart';
import '../llm_driver.dart';
import '../pcb.dart';
import '../syscall_error.dart';
import 'dirty_page_swapper.dart';

/// Abstract Ring 0 interface for resolving model context window sizes ([D-209]).
abstract interface class ContextWindowSource {
  Future<ContextWindowSpec> resolve(
    ModelIdentifier model, {
    bool forceRefreshPs = false,
  });
}

/// Abstract Ring 0 interface for checking Clean Page freshness without side effects ([D-208], [D-308], [D-316], [D-1315]).
abstract interface class PageFreshnessChecker {
  /// Returns updated [PageFreshnessStatus] keyed by `pageId` for the given Clean Pages,
  /// optionally scoped to [pcb]'s isolated workspace.
  Future<Map<String, PageFreshnessStatus>> checkFreshness(
    Iterable<ContextPage> cleanPages, {
    ProcessControlBlock? pcb,
  });
}

/// Result summary emitted by [ContextPager] before an LLM inference step ([D-207], [D-215], [D-305]).
class ContextPagingReport {
  ContextPagingReport({
    required this.effectiveWindowTokens,
    required this.effectiveInputBudget,
    required this.estimatedTokensBefore,
    required this.estimatedTokensAfter,
    required this.evictedPagesInStep,
    required List<String> evictedPageIds,
    required this.residentCleanPages,
    required this.evictedCleanPages,
    required this.stalePagesCount,
    this.swappedDirtyPagesInStep = 0,
    this.swappedDirtyPagesTotal = 0,
    this.swappedTurnGroupsInStep = 0,
  }) : evictedPageIds = List<String>.unmodifiable(evictedPageIds);

  final int effectiveWindowTokens;
  final int effectiveInputBudget;
  final int estimatedTokensBefore;
  final int estimatedTokensAfter;
  final int evictedPagesInStep;
  final List<String> evictedPageIds;
  final int residentCleanPages;
  final int evictedCleanPages;
  final int stalePagesCount;
  final int swappedDirtyPagesInStep;
  final int swappedDirtyPagesTotal;
  final int swappedTurnGroupsInStep;

  bool get didEvict => evictedPagesInStep > 0;
  bool get didSwapDirty => swappedDirtyPagesInStep > 0;
}

/// Batch Clean Page eviction and Dirty Page Turn Group Swap engine ([D-207], [D-208], [D-209], [D-316], [D-317], [D-1309], [D-1315]).
class ContextPager {
  const ContextPager({
    this.config = const PagerWatermarkConfig(),
    this.estimator = const TokenEstimator(),
    this.dirtySwapBackend,
    this.dirtyPageSummarizer = const DeterministicDirtyPageSummarizer(),
  });

  final PagerWatermarkConfig config;
  final TokenEstimator estimator;
  final DirtySwapBackend? dirtySwapBackend;
  final DirtyPageSummarizer dirtyPageSummarizer;

  /// Minimum working headroom above Segment 0 + output reservation for `--max-context-tokens` ([D-303], [D-316]).
  static const int minWorkingHeadroomTokens = 512;

  /// Validates a `--max-context-tokens` cap against Segment 0 + output reservation + 512 headroom ([D-316]).
  static SyscallError? validateMaxContextTokens({
    required int? maxContextTokens,
    required PinnedSystemInstruction systemInstruction,
    TokenEstimator estimator = const TokenEstimator(),
    int reservedOutputTokens = 512,
    int minWorkingHeadroom = minWorkingHeadroomTokens,
  }) {
    if (maxContextTokens == null) {
      return null;
    }
    final segment0Tokens = estimator.estimateSystemSegmentTokens(
      systemInstruction,
    );
    final minRequiredWindow =
        segment0Tokens + reservedOutputTokens + minWorkingHeadroom;
    if (maxContextTokens <= 0 || maxContextTokens < minRequiredWindow) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'MAX_CONTEXT_TOKENS_TOO_SMALL',
        message:
            'maxContextTokens ($maxContextTokens) is smaller than minimum required window ($minRequiredWindow = segment0:$segment0Tokens + reservedOut:$reservedOutputTokens + headroom:$minWorkingHeadroom).',
        recoverable: false,
        details: <String, dynamic>{
          'maxContextTokens': maxContextTokens,
          'minRequiredWindow': minRequiredWindow,
          'segment0Tokens': segment0Tokens,
        },
      );
    }
    return null;
  }

  /// Splits Segment 1 [turns] into atomic [TurnGroupRange]s preserving `assistant(toolCalls) + tool*` pairing ([D-316]).
  static List<TurnGroupRange> splitIntoTurnGroups(List<CanonicalTurn> turns) =>
      DirtyPageSwapper.splitIntoTurnGroups(turns);

  /// Builds the immutable 1-line mechanical Page Stub replacing an evicted Clean Page ([D-207]).
  String buildPageStub(ContextPage page) {
    final meta = page.cleanSource;
    final origTokens = page.originalTokens ?? page.estimatedTokens;
    if (meta == null) {
      return '[PageOut ${page.pageId}: orig: $origTokens tokens — Evicted clean page.]';
    }

    switch (meta.sourceKind) {
      case CleanSourceKind.workspaceFile:
      case CleanSourceKind.skillFile:
        final pathLabel = meta.virtualPath ?? meta.syscallName;
        final rangePart = (meta.startLine != null && meta.endLine != null)
            ? 'L${meta.startLine}-${meta.endLine}, '
            : '';
        final shortSha = _shortHash(meta.readSha256);
        return '[PageOut ${page.pageId}: $pathLabel (${rangePart}sha256: $shortSha, orig: $origTokens tokens) '
            '— Evicted clean page. Call sys_mem_pagein({"pageId":"${page.pageId}"}) or ${meta.syscallName} to reload.]';
      case CleanSourceKind.vcsSnapshot:
        final argsStr = _formatReplayArgs(meta.replayArgs);
        final argsPart = argsStr.isEmpty ? '' : '$argsStr, ';
        final shortCommit = _shortHash(meta.readCommitId);
        return '[PageOut ${page.pageId}: ${meta.syscallName}(${argsPart}commit: $shortCommit, orig: $origTokens tokens) '
            '— Evicted clean page. Call sys_mem_pagein({"pageId":"${page.pageId}"}) or re-run syscall to reload.]';
    }
  }

  /// Renders Segment 2 `[Context Page Directory]` only when evicted or non-fresh Clean Pages exist ([D-208]).
  String? renderPageDirectorySummary(PageTable pageTable) {
    final entries = pageTable.cleanPages
        .where((p) => !p.resident || p.freshness != PageFreshnessStatus.fresh)
        .toList(growable: false);
    if (entries.isEmpty) {
      return null;
    }

    final lines = <String>['[Context Page Directory]'];
    for (final page in entries) {
      final meta = page.cleanSource!;
      final label = _formatPageDirectoryLabel(meta);
      final status = _formatPageDirectoryStatus(page, meta);
      lines.add('- ${page.pageId}: $label $status');
    }
    return lines.join('\n');
  }

  /// Removes recovered or disappeared Clean Page entries from [VirtualContextMemory.notifiedPageDirectoryStates] ([D-1101], RV-001).
  void pruneRecoveredNotifiedPageStates(VirtualContextMemory memory) {
    final trackedPageIds = memory.notifiedPageDirectoryStates.keys.toList(
      growable: false,
    );
    for (final pageId in trackedPageIds) {
      final page = memory.pageTable.lookup(pageId);
      if (page == null ||
          !page.isClean ||
          (page.resident && page.freshness == PageFreshnessStatus.fresh)) {
        memory.removeNotifiedPageDirectoryState(pageId);
      }
    }
  }

  /// Builds a one-shot delta notice for Clean Pages whose `(resident, freshness)` state has not yet been notified ([D-1101]).
  ///
  /// Returns `null` when no unnotified evicted/stale/deleted Clean Pages exist.
  ({
    String text,
    Map<String, ({bool resident, PageFreshnessStatus freshness})> nextStates,
  })?
  buildPendingPageDirectoryDelta(VirtualContextMemory memory) {
    final notified = memory.notifiedPageDirectoryStates;
    final pendingEntries = <ContextPage>[];
    for (final page in memory.pageTable.cleanPages) {
      if (page.resident && page.freshness == PageFreshnessStatus.fresh) {
        continue;
      }
      final currentState = (resident: page.resident, freshness: page.freshness);
      if (notified[page.pageId] == currentState) {
        continue;
      }
      pendingEntries.add(page);
    }

    if (pendingEntries.isEmpty) {
      return null;
    }

    final lines = <String>['[Context Page Directory Update]'];
    final nextStates =
        <String, ({bool resident, PageFreshnessStatus freshness})>{};
    for (final page in pendingEntries) {
      final meta = page.cleanSource!;
      final label = _formatPageDirectoryLabel(meta);
      final status = _formatPageDirectoryStatus(page, meta);
      lines.add('- ${page.pageId}: $label $status');
      nextStates[page.pageId] = (
        resident: page.resident,
        freshness: page.freshness,
      );
    }

    return (text: lines.join('\n'), nextStates: nextStates);
  }

  /// Commits notified Clean Page states into [memory] and prunes recovered entries ([D-1101]).
  void commitNotifiedPageDirectoryStates(
    VirtualContextMemory memory,
    Map<String, ({bool resident, PageFreshnessStatus freshness})> nextStates,
  ) {
    for (final entry in nextStates.entries) {
      memory.setNotifiedPageDirectoryState(
        entry.key,
        resident: entry.value.resident,
        freshness: entry.value.freshness,
      );
    }
    pruneRecoveredNotifiedPageStates(memory);
  }

  /// Refreshes Clean Page freshness via [freshnessChecker] (if provided) and updates Segment 2 summary ([D-208], [D-316], [D-1315]).
  Future<void> refreshFreshness(
    VirtualContextMemory memory, {
    PageFreshnessChecker? freshnessChecker,
    ProcessControlBlock? pcb,
  }) async {
    if (freshnessChecker != null) {
      final clean = memory.pageTable.cleanPages.toList(growable: false);
      if (clean.isNotEmpty) {
        final updates = await freshnessChecker.checkFreshness(clean, pcb: pcb);
        for (final entry in updates.entries) {
          final page = memory.pageTable.lookup(entry.key);
          if (page != null && page.isClean) {
            page.freshness = entry.value;
          }
        }
      }
    }
    memory.ephemeralSegment.pageDirectorySummary = renderPageDirectorySummary(
      memory.pageTable,
    );
  }

  /// Asynchronous frame preparation with 3-pass intervention:
  /// Pass 1 Clean Page eviction -> Pass 2 Dirty Page Turn Group Swap -> Pass 3 budget check ([D-316], [D-317], [D-1315]).
  ///
  /// When [estimatedTokens] stays at or below high watermark and input budget,
  /// Segment 0 and Segment 1 are not modified by a single byte.
  Future<SyscallResult<ContextPagingReport>> prepareFrameForModelAsync({
    required VirtualContextMemory memory,
    required ModelIdentifier targetModel,
    required ContextWindowSpec windowSpec,
    int? requestedMaxTokens,
    bool isModelSwitch = false,
    ProcessControlBlock? pcb,
    Pid pid = 1,
    String? sessionId,
    SecretRedactor? redactor,
  }) async {
    final effectiveInputBudget = windowSpec.effectiveInputBudget(
      requestedMaxTokens: requestedMaxTokens,
    );
    final highWatermark = config.highWatermarkTokens(effectiveInputBudget);
    final lowWatermark = config.lowWatermarkTokens(effectiveInputBudget);

    final modelChanged =
        isModelSwitch ||
        (memory.lastAnchoredModel != null &&
            memory.lastAnchoredModel != targetModel);
    if (modelChanged) {
      memory.invalidateTokenAnchor();
    }

    final estimatedBefore = memory.estimateCurrentPromptTokens(
      targetModel,
      estimator: estimator,
    );

    final needsIntervention =
        estimatedBefore > highWatermark ||
        estimatedBefore > effectiveInputBudget;

    if (!needsIntervention) {
      return SyscallResult<ContextPagingReport>.success(
        ContextPagingReport(
          effectiveWindowTokens: windowSpec.contextWindowTokens,
          effectiveInputBudget: effectiveInputBudget,
          estimatedTokensBefore: estimatedBefore,
          estimatedTokensAfter: estimatedBefore,
          evictedPagesInStep: 0,
          evictedPageIds: const <String>[],
          residentCleanPages: memory.pageTable.residentCleanPagesCount,
          evictedCleanPages: memory.pageTable.evictedCleanPagesCount,
          stalePagesCount: memory.pageTable.stalePagesCount,
          swappedDirtyPagesInStep: 0,
          swappedDirtyPagesTotal: memory.pageTable.swappedDirtyPagesTotal,
          swappedTurnGroupsInStep: 0,
        ),
      );
    }

    // Pass 1: Clean Page batch eviction (zero degradation).
    final evictedIds = <String>[];
    var currentTokens = estimatedBefore;

    void evictCleanCandidates(List<ContextPage> candidates, int targetTokens) {
      for (final page in candidates) {
        if (currentTokens <= targetTokens) {
          break;
        }
        final turnIdx = page.historyTurnIndex;
        if (turnIdx == null || !page.isEvictable) {
          continue;
        }
        final stubText = buildPageStub(page);
        memory.historySegment.replaceToolResultContentWithStub(
          turnIdx,
          stubText,
        );
        final updatedTurn = memory.historySegment.turns[turnIdx];
        final stubTokens = estimator.estimateTurnTokens(updatedTurn);
        final saved = page.estimatedTokens - stubTokens;
        page.resident = false;
        page.estimatedTokens = stubTokens;
        evictedIds.add(page.pageId);
        if (saved > 0) {
          currentTokens -= saved;
        }
      }
    }

    final totalTurns = memory.historySegment.turns.length;
    final protectTailInFirstPass =
        !modelChanged &&
        estimatedBefore <= effectiveInputBudget &&
        config.minKeepRecentTurns > 0;

    if (protectTailInFirstPass) {
      final maxIdxExclusive = math.max(
        0,
        totalTurns - config.minKeepRecentTurns,
      );
      final firstPassCandidates = memory.pageTable.sortedEvictableCleanPages(
        maxHistoryTurnIndexExclusive: maxIdxExclusive,
      );
      evictCleanCandidates(firstPassCandidates, lowWatermark);
    } else {
      final allCandidates = memory.pageTable.sortedEvictableCleanPages();
      evictCleanCandidates(allCandidates, lowWatermark);
    }

    if (evictedIds.isNotEmpty) {
      memory.invalidateTokenAnchor();
      memory.ephemeralSegment.pageDirectorySummary = renderPageDirectorySummary(
        memory.pageTable,
      );
    }

    var estimatedAfter = memory.estimateCurrentPromptTokens(
      targetModel,
      estimator: estimator,
    );

    // Pass 1b: Evict remaining tail Clean Pages if still over effectiveInputBudget.
    if (estimatedAfter > effectiveInputBudget) {
      final remaining = memory.pageTable.sortedEvictableCleanPages();
      if (remaining.isNotEmpty) {
        currentTokens = estimatedAfter;
        evictCleanCandidates(remaining, lowWatermark);
        if (evictedIds.isNotEmpty) {
          memory.invalidateTokenAnchor();
          memory.ephemeralSegment.pageDirectorySummary =
              renderPageDirectorySummary(memory.pageTable);
        }
        estimatedAfter = memory.estimateCurrentPromptTokens(
          targetModel,
          estimator: estimator,
        );
      }
    }

    var swappedDirtyPagesInStep = 0;
    var swappedTurnGroupsInStep = 0;

    // Pass 2: Dirty Page Turn Group Swap (only if still exceeding watermark/budget after Pass 1).
    if (dirtySwapBackend != null &&
        (estimatedAfter > highWatermark ||
            estimatedAfter > effectiveInputBudget)) {
      final swapOutcome = await _runDirtySwapPass(
        memory: memory,
        targetModel: targetModel,
        estimatedAfterCleanPass: estimatedAfter,
        lowWatermark: lowWatermark,
        pcb: pcb,
        pid: pid,
        sessionId: sessionId,
        redactor: redactor,
      );
      if (!swapOutcome.ok) {
        return SyscallResult<ContextPagingReport>.failure(swapOutcome.error!);
      }
      final swapStats = swapOutcome.value!;
      swappedDirtyPagesInStep = swapStats.swappedDirtyPages;
      swappedTurnGroupsInStep = swapStats.swappedTurnGroups;
      estimatedAfter = swapStats.estimatedTokensAfter;
    }

    // Pass 3: Final frame boundary check.
    if (estimatedAfter > effectiveInputBudget) {
      return SyscallResult<ContextPagingReport>.failure(
        SyscallError(
          code: SyscallErrorCode.edquot,
          reason: 'CONTEXT_FRAME_EXCEEDED',
          message:
              'Non-evictable context ($estimatedAfter tokens) exceeds effective input budget '
              '($effectiveInputBudget tokens) for ${targetModel.canonicalId}.',
          recoverable: true,
          hint:
              'Target model input budget ($effectiveInputBudget tokens) is smaller than '
              'non-evictable conversation history ($estimatedAfter tokens). '
              'Switch to a larger-context model via /model or start a new session.',
          details: <String, dynamic>{
            'model': targetModel.canonicalId,
            'contextWindow': windowSpec.contextWindowTokens,
            'effectiveInputBudget': effectiveInputBudget,
            'estimatedTokens': estimatedAfter,
            'evictedCleanPages': memory.pageTable.evictedCleanPagesCount,
            'swappedDirtyPagesTotal': memory.pageTable.swappedDirtyPagesTotal,
          },
        ),
      );
    }

    return SyscallResult<ContextPagingReport>.success(
      ContextPagingReport(
        effectiveWindowTokens: windowSpec.contextWindowTokens,
        effectiveInputBudget: effectiveInputBudget,
        estimatedTokensBefore: estimatedBefore,
        estimatedTokensAfter: estimatedAfter,
        evictedPagesInStep: evictedIds.length,
        evictedPageIds: evictedIds,
        residentCleanPages: memory.pageTable.residentCleanPagesCount,
        evictedCleanPages: memory.pageTable.evictedCleanPagesCount,
        stalePagesCount: memory.pageTable.stalePagesCount,
        swappedDirtyPagesInStep: swappedDirtyPagesInStep,
        swappedDirtyPagesTotal: memory.pageTable.swappedDirtyPagesTotal,
        swappedTurnGroupsInStep: swappedTurnGroupsInStep,
      ),
    );
  }

  Future<
    SyscallResult<
      ({
        int swappedDirtyPages,
        int swappedTurnGroups,
        int estimatedTokensAfter,
      })
    >
  >
  _runDirtySwapPass({
    required VirtualContextMemory memory,
    required ModelIdentifier targetModel,
    required int estimatedAfterCleanPass,
    required int lowWatermark,
    ProcessControlBlock? pcb,
    required Pid pid,
    String? sessionId,
    SecretRedactor? redactor,
  }) async {
    final turns = memory.historySegment.turns;
    final groups = splitIntoTurnGroups(turns);
    if (groups.length <= 1) {
      return SyscallResult.success((
        swappedDirtyPages: 0,
        swappedTurnGroups: 0,
        estimatedTokensAfter: estimatedAfterCleanPass,
      ));
    }

    final lastUserIdx = turns.lastIndexWhere((t) => t is CanonicalUserTurn);
    final protectedGroupCount =
        groups.length > 2 ? math.max(2, config.minKeepRecentTurns) : 1;
    final maxEligibleGroupIndex = groups.length - protectedGroupCount;

    final eligibleGroups = <TurnGroupRange>[];
    for (var gIdx = 0; gIdx < maxEligibleGroupIndex; gIdx++) {
      final group = groups[gIdx];
      if (lastUserIdx >= 0 && group.endTurnIndexInclusive >= lastUserIdx) {
        break;
      }
      if (group.length == 1 &&
          turns[group.startTurnIndex] is CanonicalSummaryTurn) {
        continue;
      }
      eligibleGroups.add(group);
    }

    if (eligibleGroups.isEmpty) {
      return SyscallResult.success((
        swappedDirtyPages: 0,
        swappedTurnGroups: 0,
        estimatedTokensAfter: estimatedAfterCleanPass,
      ));
    }

    var projectedTokens = estimatedAfterCleanPass;
    final selectedGroups = <TurnGroupRange>[];
    for (final group in eligibleGroups) {
      if (projectedTokens <= lowWatermark && selectedGroups.isNotEmpty) {
        break;
      }
      selectedGroups.add(group);
      var groupTokens = 0;
      for (
        var tIdx = group.startTurnIndex;
        tIdx <= group.endTurnIndexInclusive;
        tIdx++
      ) {
        groupTokens += estimator.estimateTurnTokens(turns[tIdx]);
      }
      projectedTokens -= math.max(0, groupTokens - 120);
    }

    if (selectedGroups.isEmpty) {
      return SyscallResult.success((
        swappedDirtyPages: 0,
        swappedTurnGroups: 0,
        estimatedTokensAfter: estimatedAfterCleanPass,
      ));
    }

    final startTurnIdx = selectedGroups.first.startTurnIndex;
    final endTurnIdx = selectedGroups.last.endTurnIndexInclusive;
    final swapBatchId = memory.pageTable.allocateNextSwapBatchId();
    final summaryPageId = memory.pageTable.allocateNextPageId();
    final effectivePid = pcb?.pid ?? pid;
    final effectiveSessionId = sessionId ?? memory.sessionId;
    final nowUtc = DateTime.now().toUtc();

    final swappedTurns = <CanonicalTurn>[];
    final evictedPageIds = <String>[];
    final records = <DirtySwapRecord>[];
    var totalOriginalTokens = 0;

    for (var tIdx = startTurnIdx; tIdx <= endTurnIdx; tIdx++) {
      final turn = turns[tIdx];
      swappedTurns.add(turn);
      final page = memory.pageTable.findByHistoryTurnIndex(tIdx);
      final pageId = page?.pageId ?? 'pg_turn_$tIdx';
      evictedPageIds.add(pageId);
      final origTokens =
          page?.originalTokens ??
          page?.estimatedTokens ??
          estimator.estimateTurnTokens(turn);
      totalOriginalTokens += origTokens;

      records.add(
        DirtyPageSwapper.buildDirtySwapRecord(
          turn: turn,
          swapBatchId: swapBatchId,
          summaryPageId: summaryPageId,
          pageId: pageId,
          sessionId: effectiveSessionId,
          pid: effectivePid,
          createdAtTurn: page?.createdAtTurn ?? 0,
          originalTokens: origTokens,
          swappedAtUtc: nowUtc,
        ),
      );
    }

    final summaryText = await dirtyPageSummarizer.summarize(
      summaryPageId: summaryPageId,
      swapBatchId: swapBatchId,
      evictedPageIds: evictedPageIds,
      originalTokens: totalOriginalTokens,
      turns: swappedTurns,
      redactor: redactor,
    );

    final writeResult = await dirtySwapBackend!.writeBackTurnGroups(
      sessionId: effectiveSessionId,
      pid: effectivePid,
      pcb: pcb,
      swapBatchId: swapBatchId,
      summaryPageId: summaryPageId,
      records: records,
    );

    if (!writeResult.ok) {
      return SyscallResult.failure(writeResult.error!);
    }

    final summaryTurn = CanonicalSummaryTurn(
      summaryPageId: summaryPageId,
      swapBatchId: swapBatchId,
      text: summaryText,
    );
    memory.historySegment.replaceTurnRangeWithSummary(
      startTurnIdx,
      endTurnIdx,
      summaryTurn,
    );
    memory.pageTable.applyDirtySwapSummary(
      startTurnIndex: startTurnIdx,
      endTurnIndexInclusive: endTurnIdx,
      currentTurn: memory.currentTurnNumber,
      swapBatchId: swapBatchId,
      summaryPageId: summaryPageId,
      pid: effectivePid,
      summaryEstimatedTokens: estimator.estimateTurnTokens(summaryTurn),
    );
    memory.invalidateTokenAnchor();
    final estimatedAfter = memory.estimateCurrentPromptTokens(
      targetModel,
      estimator: estimator,
    );
    return SyscallResult.success((
      swappedDirtyPages: records.length,
      swappedTurnGroups: selectedGroups.length,
      estimatedTokensAfter: estimatedAfter,
    ));
  }

  /// Convenience helper combining freshness refresh and frame preparation before `sys_llm_chat` ([D-316]).
  Future<SyscallResult<ContextPagingReport>> refreshAndPrepareFrame({
    required VirtualContextMemory memory,
    required ModelIdentifier targetModel,
    required ContextWindowSpec windowSpec,
    PageFreshnessChecker? freshnessChecker,
    int? requestedMaxTokens,
    bool isModelSwitch = false,
    ProcessControlBlock? pcb,
    Pid pid = 1,
    String? sessionId,
    SecretRedactor? redactor,
  }) async {
    await refreshFreshness(
      memory,
      freshnessChecker: freshnessChecker,
      pcb: pcb,
    );
    return prepareFrameForModelAsync(
      memory: memory,
      targetModel: targetModel,
      windowSpec: windowSpec,
      requestedMaxTokens: requestedMaxTokens,
      isModelSwitch: isModelSwitch,
      pcb: pcb,
      pid: pid,
      sessionId: sessionId,
      redactor: redactor,
    );
  }

  static String _shortHash(String? hash) {
    if (hash == null || hash.isEmpty) {
      return 'unknown';
    }
    return hash.length <= 12 ? hash : hash.substring(0, 12);
  }

  static String _formatReplayArgs(Map<String, dynamic> replayArgs) {
    if (replayArgs.isEmpty) {
      return '';
    }
    final keys = replayArgs.keys.toList(growable: false)..sort();
    final parts = <String>[];
    for (final k in keys) {
      final v = replayArgs[k];
      if (v == null) {
        continue;
      }
      if (v is String) {
        parts.add('$k="$v"');
      } else {
        parts.add('$k=$v');
      }
    }
    return parts.join(', ');
  }

  static String _formatPageDirectoryLabel(CleanPageSourceMeta meta) {
    switch (meta.sourceKind) {
      case CleanSourceKind.workspaceFile:
      case CleanSourceKind.skillFile:
        final pathLabel = meta.virtualPath ?? meta.syscallName;
        if (meta.startLine != null && meta.endLine != null) {
          return '$pathLabel (L${meta.startLine}-${meta.endLine})';
        }
        return pathLabel;
      case CleanSourceKind.vcsSnapshot:
        final argsStr = _formatReplayArgs(meta.replayArgs);
        return '${meta.syscallName}($argsStr)';
    }
  }

  static String _formatPageDirectoryStatus(
    ContextPage page,
    CleanPageSourceMeta meta,
  ) {
    final residence = page.resident ? 'RESIDENT' : 'EVICTED';
    switch (page.freshness) {
      case PageFreshnessStatus.fresh:
        return '[$residence | FRESH — reload with sys_mem_pagein({"pageId":"${page.pageId}"})]';
      case PageFreshnessStatus.stale:
        if (page.resident) {
          return '[$residence | STALE: modified since read — re-read latest before editing]';
        }
        return '[$residence | STALE: modified since read — reload with sys_mem_pagein({"pageId":"${page.pageId}"}) or ${meta.syscallName}]';
      case PageFreshnessStatus.deleted:
        return '[$residence | STALE: DELETED — source no longer exists]';
    }
  }
}
