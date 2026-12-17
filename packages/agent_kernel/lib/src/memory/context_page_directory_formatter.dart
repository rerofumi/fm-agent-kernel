import '../context_memory.dart';

/// Pure text formatter and delta tracker for `[PageOut ...]`,
/// `[Context Page Directory]`, and `[Context Page Directory Update]` ([D-207], [D-208], [D-1101], [D-1904]).
final class ContextPageDirectoryFormatter {
  const ContextPageDirectoryFormatter._();

  /// Builds the immutable 1-line mechanical Page Stub replacing an evicted Clean Page ([D-207]).
  static String buildPageStub(ContextPage page) {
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
  static String? renderPageDirectorySummary(PageTable pageTable) {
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
  static void pruneRecoveredNotifiedPageStates(VirtualContextMemory memory) {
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
  /// Does not mutate `memory.notifiedPageDirectoryStates` so callers can roll back cleanly on LLM failure.
  /// Returns `null` when no unnotified evicted/stale/deleted Clean Pages exist.
  static ({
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
  static void commitNotifiedPageDirectoryStates(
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
