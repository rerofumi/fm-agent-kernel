import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;

import 'audit_logger.dart';
import 'context_memory.dart';
import 'dirty_swap.dart';
import 'llm_driver.dart';
import 'pcb.dart';
import 'syscall_error.dart';

/// Classification of a page tracked in [PageTable] ([D-206]).
enum PageKind {
  /// Segment 0 pinned system instruction and tool schemas (non-evictable).
  systemPinned,

  /// User or assistant turn in Segment 1 (Dirty Page, non-evictable in Stage 2).
  conversation,

  /// Successful file view from `sys_read_lines` or `sys_skill_read` (Clean Page).
  fileView,

  /// Successful VCS/search snapshot from `sys_jj_*`, `sys_glob`, `sys_grep` (Clean Page).
  vcsView,

  /// Side-effecting, non-deterministic, or error tool output (Dirty Page).
  toolOutput,
}

/// Source kind of a Clean Page used for freshness verification ([D-206], [D-208]).
enum CleanSourceKind {
  /// Workspace file verified by SHA-256 and FileStat.
  workspaceFile,

  /// Read-only `/skills` file verified by SHA-256 and FileStat.
  skillFile,

  /// VCS/repository snapshot verified by `jj @` `commit_id`.
  vcsSnapshot,
}

/// Freshness state of a Clean Page relative to the backing workspace/VCS ([D-208]).
enum PageFreshnessStatus {
  fresh,
  stale,
  deleted,
}

/// Immutable origin metadata attached to a Clean Page for `[STALE]` detection and `sys_mem_pagein` ([D-206], [D-208]).
class CleanPageSourceMeta {
  CleanPageSourceMeta({
    required this.sourceKind,
    required this.syscallName,
    required Map<String, dynamic> replayArgs,
    this.virtualPath,
    this.startLine,
    this.endLine,
    this.readSha256,
    this.readModifiedUtc,
    this.readByteLength,
    this.readChangeId,
    this.readCommitId,
    this.readOpId,
  }) : replayArgs = Map<String, dynamic>.unmodifiable(replayArgs);

  final CleanSourceKind sourceKind;
  final String syscallName;
  final Map<String, dynamic> replayArgs;
  final String? virtualPath;
  final int? startLine;
  final int? endLine;
  final String? readSha256;
  final DateTime? readModifiedUtc;
  final int? readByteLength;
  final String? readChangeId;
  final String? readCommitId;
  final String? readOpId;

  /// Returns true if this metadata satisfies the mandatory Clean Page invariants ([D-206]).
  bool get isValidCleanMeta {
    switch (sourceKind) {
      case CleanSourceKind.workspaceFile:
      case CleanSourceKind.skillFile:
        return readSha256 != null && readSha256!.trim().isNotEmpty;
      case CleanSourceKind.vcsSnapshot:
        return readCommitId != null && readCommitId!.trim().isNotEmpty;
    }
  }

  /// Creates a copy with updated freshness/snapshot fields (e.g. after `sys_mem_pagein`).
  CleanPageSourceMeta copyWith({
    CleanSourceKind? sourceKind,
    String? syscallName,
    Map<String, dynamic>? replayArgs,
    String? virtualPath,
    int? startLine,
    int? endLine,
    String? readSha256,
    DateTime? readModifiedUtc,
    int? readByteLength,
    String? readChangeId,
    String? readCommitId,
    String? readOpId,
  }) {
    return CleanPageSourceMeta(
      sourceKind: sourceKind ?? this.sourceKind,
      syscallName: syscallName ?? this.syscallName,
      replayArgs: replayArgs ?? this.replayArgs,
      virtualPath: virtualPath ?? this.virtualPath,
      startLine: startLine ?? this.startLine,
      endLine: endLine ?? this.endLine,
      readSha256: readSha256 ?? this.readSha256,
      readModifiedUtc: readModifiedUtc ?? this.readModifiedUtc,
      readByteLength: readByteLength ?? this.readByteLength,
      readChangeId: readChangeId ?? this.readChangeId,
      readCommitId: readCommitId ?? this.readCommitId,
      readOpId: readOpId ?? this.readOpId,
    );
  }

  /// Serializes this Clean Page source metadata for persistent Suspend / Resume ([D-817]).
  Map<String, dynamic> toJson() => <String, dynamic>{
        'sourceKind': sourceKind.name,
        'syscallName': syscallName,
        'replayArgs': replayArgs,
        'virtualPath': virtualPath,
        'startLine': startLine,
        'endLine': endLine,
        'readSha256': readSha256,
        'readModifiedUtc': readModifiedUtc?.toUtc().toIso8601String(),
        'readByteLength': readByteLength,
        'readChangeId': readChangeId,
        'readCommitId': readCommitId,
        'readOpId': readOpId,
      };

  /// Deserializes [CleanPageSourceMeta] from a snapshot JSON map ([D-817]).
  factory CleanPageSourceMeta.fromJson(Map<String, dynamic> json) {
    final rawKind = json['sourceKind'];
    final sourceKind = CleanSourceKind.values.cast<CleanSourceKind?>().firstWhere(
          (k) => k?.name == rawKind,
          orElse: () => null,
        );
    if (sourceKind == null) {
      throw FormatException('Unknown CleanSourceKind "$rawKind".');
    }
    final syscallName = json['syscallName'];
    if (syscallName is! String || syscallName.isEmpty) {
      throw const FormatException(
        'CleanPageSourceMeta.syscallName must be a non-empty string.',
      );
    }
    final rawReplay = json['replayArgs'];
    final replayArgs = rawReplay is Map
        ? rawReplay.map<String, dynamic>(
            (Object? k, Object? v) => MapEntry<String, dynamic>(k.toString(), v),
          )
        : const <String, dynamic>{};
    final rawMod = json['readModifiedUtc'];
    final readModifiedUtc = rawMod is String && rawMod.trim().isNotEmpty
        ? DateTime.parse(rawMod).toUtc()
        : null;

    return CleanPageSourceMeta(
      sourceKind: sourceKind,
      syscallName: syscallName,
      replayArgs: replayArgs,
      virtualPath: json['virtualPath'] as String?,
      startLine: (json['startLine'] as num?)?.toInt(),
      endLine: (json['endLine'] as num?)?.toInt(),
      readSha256: json['readSha256'] as String?,
      readModifiedUtc: readModifiedUtc,
      readByteLength: (json['readByteLength'] as num?)?.toInt(),
      readChangeId: json['readChangeId'] as String?,
      readCommitId: json['readCommitId'] as String?,
      readOpId: json['readOpId'] as String?,
    );
  }
}

/// Page Table Entry (PTE) representing a single context element in Segment 0 or 1 ([D-206], [D-817]).
class ContextPage {
  ContextPage({
    required this.pageId,
    required this.kind,
    required this.segmentIndex,
    this.historyTurnIndex,
    required this.createdAtTurn,
    required this.lastReferencedTurn,
    this.referenceCount = 1,
    required this.dirty,
    this.pinned = false,
    this.resident = true,
    required this.estimatedTokens,
    this.originalTokens,
    this.cleanSource,
    this.freshness = PageFreshnessStatus.fresh,
    this.swapMeta,
  });

  factory ContextPage.fromJson(Map<String, dynamic> json) {
    final pageId = json['pageId'];
    if (pageId is! String || pageId.isEmpty) {
      throw const FormatException('ContextPage.pageId must be a non-empty string.');
    }
    final rawKind = json['kind'];
    final kind = PageKind.values.cast<PageKind?>().firstWhere(
          (k) => k?.name == rawKind,
          orElse: () => null,
        );
    if (kind == null) {
      throw FormatException('Unknown PageKind "$rawKind".');
    }
    final rawFreshness = json['freshness'];
    final freshness =
        PageFreshnessStatus.values.cast<PageFreshnessStatus?>().firstWhere(
              (f) => f?.name == rawFreshness,
              orElse: () => null,
            ) ??
            PageFreshnessStatus.fresh;

    final rawClean = json['cleanSource'];
    final cleanSource = rawClean is Map
        ? CleanPageSourceMeta.fromJson(
            rawClean.map<String, dynamic>(
              (Object? k, Object? v) =>
                  MapEntry<String, dynamic>(k.toString(), v),
            ),
          )
        : null;

    final rawSwap = json['swapMeta'];
    DirtySwapMeta? swapMeta;
    if (rawSwap is Map) {
      final swapBatchId = rawSwap['swapBatchId'];
      final summaryPageId = rawSwap['summaryPageId'];
      final pid = rawSwap['pid'];
      if (swapBatchId is! String || summaryPageId is! String || pid is! num) {
        throw const FormatException(
          'DirtySwapMeta requires swapBatchId, summaryPageId, and pid.',
        );
      }
      swapMeta = DirtySwapMeta(
        swapBatchId: swapBatchId,
        summaryPageId: summaryPageId,
        pid: pid.toInt(),
      );
    }

    return ContextPage(
      pageId: pageId,
      kind: kind,
      segmentIndex: (json['segmentIndex'] as num).toInt(),
      historyTurnIndex: (json['historyTurnIndex'] as num?)?.toInt(),
      createdAtTurn: (json['createdAtTurn'] as num).toInt(),
      lastReferencedTurn: (json['lastReferencedTurn'] as num).toInt(),
      referenceCount: (json['referenceCount'] as num?)?.toInt() ?? 1,
      dirty: json['dirty'] as bool,
      pinned: (json['pinned'] as bool?) ?? false,
      resident: (json['resident'] as bool?) ?? true,
      estimatedTokens: (json['estimatedTokens'] as num).toInt(),
      originalTokens: (json['originalTokens'] as num?)?.toInt(),
      cleanSource: cleanSource,
      freshness: freshness,
      swapMeta: swapMeta,
    );
  }

  /// Deterministic page identifier: `"pg_0000"` for Segment 0, `"pg_0001"`+ for Segment 1.
  final String pageId;
  final PageKind kind;

  /// Segment index (`0` = pinned system, `1` = append-only history).
  final int segmentIndex;

  /// Zero-based index inside [AppendOnlyHistorySegment.turns] when [segmentIndex] == 1.
  int? historyTurnIndex;
  final int createdAtTurn;
  int lastReferencedTurn;
  int referenceCount;
  final bool dirty;
  bool pinned;

  /// `true` when full payload is resident; `false` after mechanical stub eviction or Dirty Swap.
  bool resident;
  int estimatedTokens;
  final int? originalTokens;
  CleanPageSourceMeta? cleanSource;
  PageFreshnessStatus freshness;
  DirtySwapMeta? swapMeta;

  /// Returns true if this page is a valid Clean Page backed by reproducible source metadata.
  bool get isClean => !dirty && cleanSource != null;

  /// Returns true if this page is currently eligible for mechanical stub eviction.
  bool get isEvictable =>
      segmentIndex == 1 &&
      !dirty &&
      resident &&
      !pinned &&
      cleanSource != null &&
      historyTurnIndex != null;

  /// Serializes this Page Table Entry for persistent Suspend / Resume ([D-817]).
  Map<String, dynamic> toJson() => <String, dynamic>{
        'pageId': pageId,
        'kind': kind.name,
        'segmentIndex': segmentIndex,
        'historyTurnIndex': historyTurnIndex,
        'createdAtTurn': createdAtTurn,
        'lastReferencedTurn': lastReferencedTurn,
        'referenceCount': referenceCount,
        'dirty': dirty,
        'pinned': pinned,
        'resident': resident,
        'estimatedTokens': estimatedTokens,
        'originalTokens': originalTokens,
        'cleanSource': cleanSource?.toJson(),
        'freshness': freshness.name,
        'swapMeta': swapMeta?.toJson(),
      };
}

/// Tracks all Segment 0 and Segment 1 pages for a [VirtualContextMemory] ([D-206], [D-817]).
class PageTable {
  final List<ContextPage> _pages = <ContextPage>[];
  final Map<String, ContextPage> _byId = <String, ContextPage>{};
  final Map<int, ContextPage> _byHistoryIndex = <int, ContextPage>{};
  int _nextHistorySeq = 1;
  int _nextSwapSeq = 1;
  int _swappedDirtyPagesTotal = 0;

  /// Next monotonic history page sequence number (`pg_XXXX`) ([D-817]).
  int get nextHistorySeq => _nextHistorySeq;

  /// Next monotonic Dirty Swap batch sequence number (`swap_XXXX`) ([D-817]).
  int get nextSwapSeq => _nextSwapSeq;

  /// Cumulative count of Dirty Pages evicted to Swap Store in this session ([D-305]).
  int get swappedDirtyPagesTotal => _swappedDirtyPagesTotal;

  /// Serializes Segment 1 pages (excluding `pg_0000`) and monotonic counters ([D-817]).
  Map<String, dynamic> toSnapshotJson() => <String, dynamic>{
        'nextHistorySeq': _nextHistorySeq,
        'nextSwapSeq': _nextSwapSeq,
        'swappedDirtyPagesTotal': _swappedDirtyPagesTotal,
        'pages': _pages
            .where((p) => p.pageId != 'pg_0000')
            .map((p) => p.toJson())
            .toList(growable: false),
      };

  /// Restores Segment 1 pages and monotonic counters while preserving `pg_0000` ([D-817]).
  void restoreHistorySnapshot({
    required Iterable<ContextPage> pages,
    required int nextHistorySeq,
    required int nextSwapSeq,
    required int swappedDirtyPagesTotal,
  }) {
    if (nextHistorySeq < 1) {
      throw ArgumentError.value(
        nextHistorySeq,
        'nextHistorySeq',
        'PageTable.nextHistorySeq must be >= 1.',
      );
    }
    if (nextSwapSeq < 1) {
      throw ArgumentError.value(
        nextSwapSeq,
        'nextSwapSeq',
        'PageTable.nextSwapSeq must be >= 1.',
      );
    }
    if (swappedDirtyPagesTotal < 0) {
      throw ArgumentError.value(
        swappedDirtyPagesTotal,
        'swappedDirtyPagesTotal',
        'PageTable.swappedDirtyPagesTotal must be >= 0.',
      );
    }

    final systemPage = _byId['pg_0000'];
    _pages.clear();
    _byId.clear();
    _byHistoryIndex.clear();

    if (systemPage != null) {
      _pages.add(systemPage);
      _byId[systemPage.pageId] = systemPage;
    }

    for (final page in pages) {
      if (page.pageId == 'pg_0000') {
        continue;
      }
      _pages.add(page);
      _byId[page.pageId] = page;
      final idx = page.historyTurnIndex;
      if (page.segmentIndex == 1 && idx != null) {
        _byHistoryIndex[idx] = page;
      }
    }

    _nextHistorySeq = nextHistorySeq;
    _nextSwapSeq = nextSwapSeq;
    _swappedDirtyPagesTotal = swappedDirtyPagesTotal;
  }

  /// Allocates the next monotonically increasing history page ID (`pg_XXXX`).
  String allocateNextPageId() {
    final pageId = 'pg_${_nextHistorySeq.toString().padLeft(4, '0')}';
    _nextHistorySeq += 1;
    return pageId;
  }

  /// Allocates the next monotonically increasing Dirty Swap batch ID (`swap_XXXX`).
  String allocateNextSwapBatchId() {
    final batchId = 'swap_${_nextSwapSeq.toString().padLeft(4, '0')}';
    _nextSwapSeq += 1;
    return batchId;
  }

  /// Unmodifiable chronological list of all tracked pages.
  UnmodifiableListView<ContextPage> get pages =>
      UnmodifiableListView<ContextPage>(_pages);

  /// Looks up a page by its [pageId].
  ContextPage? lookup(String pageId) => _byId[pageId];

  /// Looks up the page corresponding to [historyTurnIndex] in Segment 1.
  ContextPage? findByHistoryTurnIndex(int historyTurnIndex) =>
      _byHistoryIndex[historyTurnIndex];

  /// Registers Segment 0 as pinned page `"pg_0000"`.
  ContextPage registerSystemPinnedPage({required int estimatedTokens}) {
    final existing = _byId['pg_0000'];
    if (existing != null) {
      existing.estimatedTokens = estimatedTokens;
      return existing;
    }
    final page = ContextPage(
      pageId: 'pg_0000',
      kind: PageKind.systemPinned,
      segmentIndex: 0,
      historyTurnIndex: null,
      createdAtTurn: 0,
      lastReferencedTurn: 0,
      dirty: false,
      pinned: true,
      resident: true,
      estimatedTokens: estimatedTokens,
      originalTokens: estimatedTokens,
      cleanSource: null,
      freshness: PageFreshnessStatus.fresh,
    );
    _pages.add(page);
    _byId[page.pageId] = page;
    return page;
  }

  /// Registers a new Segment 1 history turn page with a monotonically increasing ID.
  ContextPage registerHistoryPage({
    required PageKind kind,
    required int historyTurnIndex,
    required int currentTurn,
    required bool dirty,
    required int estimatedTokens,
    bool pinned = false,
    CleanPageSourceMeta? cleanSource,
  }) {
    final pageId = 'pg_${_nextHistorySeq.toString().padLeft(4, '0')}';
    _nextHistorySeq += 1;
    final page = ContextPage(
      pageId: pageId,
      kind: kind,
      segmentIndex: 1,
      historyTurnIndex: historyTurnIndex,
      createdAtTurn: currentTurn,
      lastReferencedTurn: currentTurn,
      dirty: dirty,
      pinned: pinned,
      resident: true,
      estimatedTokens: estimatedTokens,
      originalTokens: estimatedTokens,
      cleanSource: dirty ? null : cleanSource,
      freshness: PageFreshnessStatus.fresh,
    );
    _pages.add(page);
    _byId[pageId] = page;
    _byHistoryIndex[historyTurnIndex] = page;
    return page;
  }

  /// Updates reference metadata when a page is accessed (e.g. via `sys_mem_pagein`).
  void touchPage(String pageId, int currentTurn) {
    final page = _byId[pageId];
    if (page == null) {
      return;
    }
    page.lastReferencedTurn = currentTurn;
    page.referenceCount += 1;
  }

  /// All Clean Pages currently tracked in this table.
  Iterable<ContextPage> get cleanPages => _pages.where((p) => p.isClean);

  /// Count of resident Clean Pages.
  int get residentCleanPagesCount =>
      _pages.where((p) => p.isClean && p.resident).length;

  /// Count of evicted (stubbed) Clean Pages.
  int get evictedCleanPagesCount =>
      _pages.where((p) => p.isClean && !p.resident).length;

  /// Count of Clean Pages whose freshness is not [PageFreshnessStatus.fresh].
  int get stalePagesCount => _pages
      .where((p) => p.isClean && p.freshness != PageFreshnessStatus.fresh)
      .length;

  /// Sum of current [ContextPage.estimatedTokens] across Segment 0 and Segment 1.
  int get totalEstimatedTokens =>
      _pages.fold<int>(0, (sum, p) => sum + p.estimatedTokens);

  /// Returns evictable Clean Pages sorted by `(lastReferencedTurn ASC, createdAtTurn ASC, pageId ASC)` ([D-207]).
  List<ContextPage> sortedEvictableCleanPages({
    int? maxHistoryTurnIndexExclusive,
  }) {
    final candidates = _pages.where((p) {
      if (!p.isEvictable) {
        return false;
      }
      if (maxHistoryTurnIndexExclusive != null &&
          p.historyTurnIndex! >= maxHistoryTurnIndexExclusive) {
        return false;
      }
      return true;
    }).toList(growable: false);

    candidates.sort((a, b) {
      final refCmp = a.lastReferencedTurn.compareTo(b.lastReferencedTurn);
      if (refCmp != 0) {
        return refCmp;
      }
      final createdCmp = a.createdAtTurn.compareTo(b.createdAtTurn);
      if (createdCmp != 0) {
        return createdCmp;
      }
      return a.pageId.compareTo(b.pageId);
    });
    return candidates;
  }

  /// Synchronizes [PageTable] after collapsing `[startTurnIndex .. endTurnIndexInclusive]`
  /// into a single `SummaryPage` ([D-317]).
  ContextPage applyDirtySwapSummary({
    required int startTurnIndex,
    required int endTurnIndexInclusive,
    required int currentTurn,
    required String swapBatchId,
    required String summaryPageId,
    required Pid pid,
    required int summaryEstimatedTokens,
  }) {
    final removedCount = endTurnIndexInclusive - startTurnIndex;
    final swapMeta = DirtySwapMeta(
      swapBatchId: swapBatchId,
      summaryPageId: summaryPageId,
      pid: pid,
    );
    var swappedInBatch = 0;

    for (final page in _pages) {
      final idx = page.historyTurnIndex;
      if (page.segmentIndex != 1 || idx == null) {
        continue;
      }
      if (idx >= startTurnIndex && idx <= endTurnIndexInclusive) {
        page.resident = false;
        page.estimatedTokens = 0;
        page.historyTurnIndex = null;
        page.swapMeta = swapMeta;
        swappedInBatch += 1;
      } else if (idx > endTurnIndexInclusive) {
        page.historyTurnIndex = idx - removedCount;
      }
    }

    _swappedDirtyPagesTotal += swappedInBatch;

    final summaryPage = ContextPage(
      pageId: summaryPageId,
      kind: PageKind.conversation,
      segmentIndex: 1,
      historyTurnIndex: startTurnIndex,
      createdAtTurn: currentTurn,
      lastReferencedTurn: currentTurn,
      dirty: true,
      pinned: false,
      resident: true,
      estimatedTokens: summaryEstimatedTokens,
      originalTokens: summaryEstimatedTokens,
      cleanSource: null,
      freshness: PageFreshnessStatus.fresh,
      swapMeta: swapMeta,
    );
    _pages.add(summaryPage);
    _byId[summaryPageId] = summaryPage;

    _byHistoryIndex.clear();
    for (final page in _pages) {
      final idx = page.historyTurnIndex;
      if (page.segmentIndex == 1 && idx != null) {
        _byHistoryIndex[idx] = page;
      }
    }
    return summaryPage;
  }
}

/// UTF-8 byte-based token estimator avoiding CJK/JSON underestimation ([D-206], `OM-202`).
class TokenEstimator {
  const TokenEstimator();

  /// Per-message chat template structural overhead.
  static const int messageOverheadTokens = 6;

  /// Per-tool schema structural overhead.
  static const int toolSchemaOverheadTokens = 4;

  /// Estimates tokens for a plain string as `ceil(utf8Bytes / 3.0)`.
  int estimateTextTokens(String text) {
    if (text.isEmpty) {
      return 0;
    }
    return (utf8.encode(text).length / 3.0).ceil();
  }

  /// Estimates fixed tokens for Segment 0 (system instruction + tool schemas) ([D-206]).
  int estimateSystemSegmentTokens(PinnedSystemInstruction pinned) {
    var total = estimateTextTokens(pinned.instruction) + messageOverheadTokens;
    for (final tool in pinned.tools) {
      total +=
          estimateTextTokens(jsonEncode(tool.toJson())) +
          toolSchemaOverheadTokens;
    }
    return total;
  }

  /// Estimates tokens for a single Segment 1 [CanonicalTurn].
  int estimateTurnTokens(CanonicalTurn turn) {
    switch (turn) {
      case CanonicalUserTurn(:final text):
        return estimateTextTokens(text) + messageOverheadTokens;
      case CanonicalAssistantTurn():
        var total = estimateTextTokens(turn.content) + messageOverheadTokens;
        if (turn.thoughtText != null && turn.thoughtText!.isNotEmpty) {
          total += estimateTextTokens(turn.thoughtText!);
        }
        for (final tc in turn.toolCalls) {
          total +=
              estimateTextTokens(tc.name) +
              estimateTextTokens(jsonEncode(tc.arguments)) +
              toolSchemaOverheadTokens;
        }
        return total;
      case CanonicalToolResultTurn():
        return estimateTextTokens(turn.content) +
            estimateTextTokens(turn.toolName) +
            messageOverheadTokens;
      case CanonicalSummaryTurn(:final text):
        return estimateTextTokens(text) + messageOverheadTokens;
    }
  }

  /// Estimates tokens for Segment 2 [EphemeralTailSegment].
  int estimateEphemeralSegmentTokens(EphemeralTailSegment ephemeral) {
    final tail = ephemeral.renderTailContent();
    if (tail == null || tail.isEmpty) {
      return 0;
    }
    return estimateTextTokens(tail) + messageOverheadTokens;
  }

  /// Estimates total heuristic prompt tokens across Segments 0, 1, and 2.
  int estimateMemoryHeuristicTotal(VirtualContextMemory memory) {
    var total = estimateSystemSegmentTokens(memory.systemSegment.pinned);
    for (final turn in memory.historySegment.turns) {
      total += estimateTurnTokens(turn);
    }
    total += estimateEphemeralSegmentTokens(memory.ephemeralSegment);
    return total;
  }
}

/// High/Low watermark configuration governing batch Clean Page eviction ([D-207], `OM-202`).
class PagerWatermarkConfig {
  const PagerWatermarkConfig({
    this.highWatermarkRatio = 0.85,
    this.lowWatermarkRatio = 0.55,
    this.minKeepRecentTurns = 1,
  }) : assert(
         lowWatermarkRatio > 0 && lowWatermarkRatio <= highWatermarkRatio,
         'lowWatermarkRatio must be in (0, highWatermarkRatio]',
       ),
       assert(
         highWatermarkRatio <= 1.0,
         'highWatermarkRatio must be <= 1.0',
       ),
       assert(
         minKeepRecentTurns >= 0,
         'minKeepRecentTurns must be >= 0',
       );

  final double highWatermarkRatio;
  final double lowWatermarkRatio;
  final int minKeepRecentTurns;

  int highWatermarkTokens(int effectiveInputBudget) =>
      (effectiveInputBudget * highWatermarkRatio).floor();

  int lowWatermarkTokens(int effectiveInputBudget) =>
      (effectiveInputBudget * lowWatermarkRatio).floor();
}

/// Resolved effective context window specification for a target model ([D-203], [D-209]).
class ContextWindowSpec {
  const ContextWindowSpec({
    required this.contextWindowTokens,
    this.maxCompletionTokens,
    this.isLoadedExact = false,
    this.source = 'fallback',
  });

  final int contextWindowTokens;
  final int? maxCompletionTokens;
  final bool isLoadedExact;
  final String source;

  /// Computes output headroom reservation per `[D-203]` §3.1(2)(4).
  int reservedOutputTokens({int? requestedMaxTokens}) {
    if (requestedMaxTokens != null && requestedMaxTokens > 0) {
      return requestedMaxTokens;
    }
    if (contextWindowTokens <= 2048) {
      return math.max(128, contextWindowTokens ~/ 4);
    }
    final pct = (contextWindowTokens * 0.15).round();
    return pct.clamp(512, 8192);
  }

  /// Computes `effectiveInputBudget = max(256, contextWindow - reservedOutputTokens)` ([D-203]).
  int effectiveInputBudget({int? requestedMaxTokens}) {
    final reserved = reservedOutputTokens(
      requestedMaxTokens: requestedMaxTokens,
    );
    return math.max(256, contextWindowTokens - reserved);
  }
}

/// Abstract Ring 0 interface for resolving model context window sizes ([D-209]).
abstract interface class ContextWindowSource {
  Future<ContextWindowSpec> resolve(
    ModelIdentifier model, {
    bool forceRefreshPs = false,
  });
}

/// Abstract Ring 0 interface for checking Clean Page freshness without side effects ([D-208]).
abstract interface class PageFreshnessChecker {
  /// Returns updated [PageFreshnessStatus] keyed by `pageId` for the given Clean Pages.
  Future<Map<String, PageFreshnessStatus>> checkFreshness(
    Iterable<ContextPage> cleanPages,
  );
}

/// Process-aware Clean Page freshness checker supporting isolated child workspaces ([D-308], [D-316]).
abstract interface class ProcessAwarePageFreshnessChecker
    implements PageFreshnessChecker {
  /// Returns updated [PageFreshnessStatus] keyed by `pageId` for the given [pcb] workspace.
  Future<Map<String, PageFreshnessStatus>> checkFreshnessForProcess(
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

/// Batch Clean Page eviction and Dirty Page Turn Group Swap engine ([D-207], [D-208], [D-209], [D-316], [D-317]).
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
  static List<TurnGroupRange> splitIntoTurnGroups(List<CanonicalTurn> turns) {
    final groups = <TurnGroupRange>[];
    var i = 0;
    while (i < turns.length) {
      final turn = turns[i];
      if (turn is CanonicalAssistantTurn && turn.toolCalls.isNotEmpty) {
        var end = i;
        while (end + 1 < turns.length &&
            turns[end + 1] is CanonicalToolResultTurn) {
          end += 1;
        }
        groups.add(
          TurnGroupRange(
            startTurnIndex: i,
            endTurnIndexInclusive: end,
            isToolStep: true,
          ),
        );
        i = end + 1;
      } else {
        groups.add(
          TurnGroupRange(
            startTurnIndex: i,
            endTurnIndexInclusive: i,
            isToolStep: false,
          ),
        );
        i += 1;
      }
    }
    return groups;
  }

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

  /// Refreshes Clean Page freshness via [freshnessChecker] (if provided) and updates Segment 2 summary ([D-208], [D-316]).
  Future<void> refreshFreshness(
    VirtualContextMemory memory, {
    PageFreshnessChecker? freshnessChecker,
    ProcessControlBlock? pcb,
  }) async {
    if (freshnessChecker != null) {
      final clean = memory.pageTable.cleanPages.toList(growable: false);
      if (clean.isNotEmpty) {
        final updates = freshnessChecker is ProcessAwarePageFreshnessChecker
            ? await freshnessChecker.checkFreshnessForProcess(clean, pcb: pcb)
            : await freshnessChecker.checkFreshness(clean);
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

  /// Checks frame budget and performs batch Clean Page stub eviction when exceeding watermark or input budget ([D-207], [D-209]).
  ///
  /// When [estimatedTokens] stays at or below high watermark and input budget,
  /// Segment 0 and Segment 1 are not modified by a single byte.
  SyscallResult<ContextPagingReport> prepareFrameForModel({
    required VirtualContextMemory memory,
    required ModelIdentifier targetModel,
    required ContextWindowSpec windowSpec,
    int? requestedMaxTokens,
    bool isModelSwitch = false,
  }) {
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

    final needsEviction =
        estimatedBefore > highWatermark ||
        estimatedBefore > effectiveInputBudget;

    if (!needsEviction) {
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
        ),
      );
    }

    final evictedIds = <String>[];
    var currentTokens = estimatedBefore;

    void evictCandidates(List<ContextPage> candidates, int targetTokens) {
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
      evictCandidates(firstPassCandidates, lowWatermark);
    } else {
      final allCandidates = memory.pageTable.sortedEvictableCleanPages();
      evictCandidates(allCandidates, lowWatermark);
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

    // Second pass: if still over effectiveInputBudget (e.g. tail-protected page or directory overhead),
    // evict any remaining evictable Clean Pages including recent tail pages.
    if (estimatedAfter > effectiveInputBudget) {
      final remaining = memory.pageTable.sortedEvictableCleanPages();
      if (remaining.isNotEmpty) {
        currentTokens = estimatedAfter;
        evictCandidates(remaining, lowWatermark);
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
      ),
    );
  }

  /// Asynchronous frame preparation with 3-pass intervention:
  /// Pass 1 Clean Page eviction -> Pass 2 Dirty Page Turn Group Swap -> Pass 3 budget check ([D-316], [D-317]).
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
      final turns = memory.historySegment.turns;
      final groups = splitIntoTurnGroups(turns);
      if (groups.length > 1) {
        final lastUserIdx = turns.lastIndexWhere(
          (t) => t is CanonicalUserTurn,
        );
        final protectedGroupCount = groups.length > 2
            ? math.max(2, config.minKeepRecentTurns)
            : 1;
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

        if (eligibleGroups.isNotEmpty) {
          var projectedTokens = estimatedAfter;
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

          if (selectedGroups.isNotEmpty) {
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
                _buildDirtySwapRecord(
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
              return SyscallResult<ContextPagingReport>.failure(
                writeResult.error!,
              );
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
            swappedDirtyPagesInStep = records.length;
            swappedTurnGroupsInStep = selectedGroups.length;
            estimatedAfter = memory.estimateCurrentPromptTokens(
              targetModel,
              estimator: estimator,
            );
          }
        }
      }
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

  static DirtySwapRecord _buildDirtySwapRecord({
    required CanonicalTurn turn,
    required String swapBatchId,
    required String summaryPageId,
    required String pageId,
    required String sessionId,
    required Pid pid,
    required int createdAtTurn,
    required int originalTokens,
    required DateTime swappedAtUtc,
  }) {
    switch (turn) {
      case CanonicalUserTurn(:final text):
        return DirtySwapRecord(
          swapBatchId: swapBatchId,
          summaryPageId: summaryPageId,
          pageId: pageId,
          sessionId: sessionId,
          pid: pid,
          createdAtTurn: createdAtTurn,
          turnType: 'user',
          content: text,
          originalTokens: originalTokens,
          swappedAtUtc: swappedAtUtc,
        );
      case CanonicalAssistantTurn():
        return DirtySwapRecord(
          swapBatchId: swapBatchId,
          summaryPageId: summaryPageId,
          pageId: pageId,
          sessionId: sessionId,
          pid: pid,
          createdAtTurn: createdAtTurn,
          turnType: 'assistant',
          originProvider: turn.originProvider,
          originModel: turn.originModel,
          content: turn.content,
          thoughtText: turn.thoughtText,
          toolCalls: turn.toolCalls
              .map(
                (tc) => <String, dynamic>{
                  'canonicalCallId': tc.canonicalCallId,
                  'name': tc.name,
                  'arguments': tc.arguments,
                },
              )
              .toList(growable: false),
          originalTokens: originalTokens,
          swappedAtUtc: swappedAtUtc,
        );
      case CanonicalToolResultTurn():
        return DirtySwapRecord(
          swapBatchId: swapBatchId,
          summaryPageId: summaryPageId,
          pageId: pageId,
          sessionId: sessionId,
          pid: pid,
          createdAtTurn: createdAtTurn,
          turnType: 'tool',
          content: turn.content,
          canonicalCallId: turn.canonicalCallId,
          toolName: turn.toolName,
          isError: turn.isError,
          originalTokens: originalTokens,
          swappedAtUtc: swappedAtUtc,
        );
      case CanonicalSummaryTurn(:final text):
        return DirtySwapRecord(
          swapBatchId: swapBatchId,
          summaryPageId: summaryPageId,
          pageId: pageId,
          sessionId: sessionId,
          pid: pid,
          createdAtTurn: createdAtTurn,
          turnType: 'summary',
          content: text,
          originalTokens: originalTokens,
          swappedAtUtc: swappedAtUtc,
        );
    }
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
