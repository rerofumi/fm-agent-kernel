import 'dart:collection';

import '../json_map_reader.dart';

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

/// Metadata linking a swapped Dirty Page or its Summary Page to the Swap Store ([D-317]).
class DirtySwapMeta {
  const DirtySwapMeta({
    required this.swapBatchId,
    required this.summaryPageId,
    required this.pid,
  });

  final String swapBatchId;
  final String summaryPageId;
  final int pid;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'swapBatchId': swapBatchId,
      'summaryPageId': summaryPageId,
      'pid': pid,
    };
  }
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
    final reader = JsonMapReader(json);
    final rawKind = json['sourceKind'];
    final sourceKind = tryParseEnumByWire<CleanSourceKind>(
      CleanSourceKind.values,
      rawKind is String ? rawKind : null,
      (k) => k.name,
      caseSensitive: true,
    );
    if (sourceKind == null) {
      throw FormatException('Unknown CleanSourceKind "$rawKind".');
    }
    final syscallName = reader.optionalString('syscallName');
    if (syscallName == null || syscallName.isEmpty) {
      throw const FormatException(
        'CleanPageSourceMeta.syscallName must be a non-empty string.',
      );
    }
    final rawMod = reader.optionalString(
      'readModifiedUtc',
      trim: true,
      emptyAsNull: true,
    );
    final readModifiedUtc =
        rawMod == null ? null : DateTime.parse(rawMod).toUtc();

    return CleanPageSourceMeta(
      sourceKind: sourceKind,
      syscallName: syscallName,
      replayArgs: reader.mapOrEmpty('replayArgs'),
      virtualPath: reader.optionalString('virtualPath'),
      startLine: reader.optionalInt('startLine'),
      endLine: reader.optionalInt('endLine'),
      readSha256: reader.optionalString('readSha256'),
      readModifiedUtc: readModifiedUtc,
      readByteLength: reader.optionalInt('readByteLength'),
      readChangeId: reader.optionalString('readChangeId'),
      readCommitId: reader.optionalString('readCommitId'),
      readOpId: reader.optionalString('readOpId'),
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
    final reader = JsonMapReader(json);
    final pageId = reader.optionalString('pageId');
    if (pageId == null || pageId.isEmpty) {
      throw const FormatException(
        'ContextPage.pageId must be a non-empty string.',
      );
    }
    final rawKind = json['kind'];
    final kind = tryParseEnumByWire<PageKind>(
      PageKind.values,
      rawKind is String ? rawKind : null,
      (k) => k.name,
      caseSensitive: true,
    );
    if (kind == null) {
      throw FormatException('Unknown PageKind "$rawKind".');
    }
    final freshness = reader.enumOr<PageFreshnessStatus>(
      'freshness',
      PageFreshnessStatus.values,
      (f) => f.name,
      fallback: PageFreshnessStatus.fresh,
      caseSensitive: true,
    );

    final rawClean = reader.optionalMap('cleanSource');
    final cleanSource =
        rawClean == null ? null : CleanPageSourceMeta.fromJson(rawClean);

    final rawSwap = reader.optionalMap('swapMeta');
    DirtySwapMeta? swapMeta;
    if (rawSwap != null) {
      final swapReader = JsonMapReader(rawSwap);
      final swapBatchId = swapReader.optionalString('swapBatchId');
      final summaryPageId = swapReader.optionalString('summaryPageId');
      final pid = swapReader.optionalInt('pid');
      if (swapBatchId == null || summaryPageId == null || pid == null) {
        throw const FormatException(
          'DirtySwapMeta requires swapBatchId, summaryPageId, and pid.',
        );
      }
      swapMeta = DirtySwapMeta(
        swapBatchId: swapBatchId,
        summaryPageId: summaryPageId,
        pid: pid,
      );
    }

    return ContextPage(
      pageId: pageId,
      kind: kind,
      segmentIndex: reader.requireInt('segmentIndex'),
      historyTurnIndex: reader.optionalInt('historyTurnIndex'),
      createdAtTurn: reader.requireInt('createdAtTurn'),
      lastReferencedTurn: reader.requireInt('lastReferencedTurn'),
      referenceCount: reader.intOr('referenceCount', 1),
      dirty: reader.requireBool('dirty'),
      pinned: reader.boolOr('pinned', false),
      resident: reader.boolOr('resident', true),
      estimatedTokens: reader.requireInt('estimatedTokens'),
      originalTokens: reader.optionalInt('originalTokens'),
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

  /// Zero-based index inside `AppendOnlyHistorySegment.turns` when [segmentIndex] == 1.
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

/// Tracks all Segment 0 and Segment 1 pages for a `VirtualContextMemory` ([D-206], [D-817]).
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
    required int pid,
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
