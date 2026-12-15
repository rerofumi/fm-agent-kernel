import 'dart:collection';

import '../json_map_reader.dart';
import '../syscall_error.dart';
import 'media_types.dart';

/// Tool schema registered in Segment 0 of `VirtualContextMemory` ([D-007]).
class SyscallToolSchema {
  SyscallToolSchema({
    required this.name,
    required this.description,
    required Map<String, dynamic> parametersJsonSchema,
  }) : parametersJsonSchema =
            Map<String, dynamic>.unmodifiable(parametersJsonSchema);

  final String name;
  final String description;
  final Map<String, dynamic> parametersJsonSchema;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'type': 'function',
      'function': <String, dynamic>{
        'name': name,
        'description': description,
        'parameters': parametersJsonSchema,
      },
    };
  }
}

/// Pinned system instruction and sorted tool schemas forming Segment 0 ([D-007]).
class PinnedSystemInstruction {
  PinnedSystemInstruction({
    required this.instruction,
    required List<SyscallToolSchema> tools,
  }) : tools = List<SyscallToolSchema>.unmodifiable(
          (List<SyscallToolSchema>.from(tools)
            ..sort((a, b) => a.name.compareTo(b.name))),
        );

  final String instruction;
  final List<SyscallToolSchema> tools;
}

/// Segment 0 of `VirtualContextMemory`; immutable throughout a session ([D-007]).
class SystemPinnedSegment {
  const SystemPinnedSegment({required this.pinned});

  final PinnedSystemInstruction pinned;
}

/// Canonical tool call emitted by an assistant turn ([D-007]).
class CanonicalToolCall {
  CanonicalToolCall({
    required this.canonicalCallId,
    required this.name,
    required Map<String, dynamic> arguments,
  }) : arguments = Map<String, dynamic>.unmodifiable(arguments);

  factory CanonicalToolCall.fromJson(Map<String, dynamic> json) {
    final reader = JsonMapReader(json);
    final canonicalCallId = reader.optionalString('canonicalCallId');
    final name = reader.optionalString('name');
    if (canonicalCallId == null || name == null) {
      throw const FormatException(
        'CanonicalToolCall requires string canonicalCallId and name.',
      );
    }
    return CanonicalToolCall(
      canonicalCallId: canonicalCallId,
      name: name,
      arguments: reader.mapOrEmpty('arguments'),
    );
  }

  final String canonicalCallId;
  final String name;
  final Map<String, dynamic> arguments;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'canonicalCallId': canonicalCallId,
        'name': name,
        'arguments': arguments,
      };
}

/// Base class for append-only conversation turns in Segment 1 ([D-007], [D-817]).
sealed class CanonicalTurn {
  const CanonicalTurn();

  /// Serializes this turn with its discriminant `turnType` tag (`user`, `assistant`, `tool_result`, `summary`).
  Map<String, dynamic> toJson();

  /// Deserializes any of the 4 [CanonicalTurn] subclasses from a snapshot JSON map ([D-817]).
  static CanonicalTurn fromJson(Map<String, dynamic> json) {
    final turnType = json['turnType'];
    return switch (turnType) {
      'user' => CanonicalUserTurn.fromJson(json),
      'assistant' => CanonicalAssistantTurn.fromJson(json),
      'tool_result' => CanonicalToolResultTurn.fromJson(json),
      'summary' => CanonicalSummaryTurn.fromJson(json),
      _ => throw FormatException('Unknown CanonicalTurn.turnType "$turnType".'),
    };
  }
}

/// User prompt turn recorded in Segment 1 ([D-007], [D-817], [D-1701], [D-1708]).
class CanonicalUserTurn extends CanonicalTurn {
  const CanonicalUserTurn({required this.text})
      : images = const <ImageAttachmentRef>[];

  CanonicalUserTurn.withImages({
    required this.text,
    List<ImageAttachmentRef> images = const <ImageAttachmentRef>[],
  }) : images = List<ImageAttachmentRef>.unmodifiable(images);

  factory CanonicalUserTurn.fromJson(Map<String, dynamic> json) {
    final text = json['text'];
    if (text is! String) {
      throw const FormatException('CanonicalUserTurn.text must be a string.');
    }
    final rawImages = json['images'];
    if (rawImages == null) {
      return CanonicalUserTurn(text: text);
    }
    if (rawImages is! List) {
      throw const FormatException(
        'CanonicalUserTurn.images must be a list when present.',
      );
    }
    if (rawImages.isEmpty) {
      return CanonicalUserTurn(text: text);
    }
    final parsedImages = <ImageAttachmentRef>[];
    for (final entry in rawImages) {
      if (entry is! Map) {
        throw const FormatException(
          'CanonicalUserTurn.images entries must be JSON objects.',
        );
      }
      parsedImages.add(
        ImageAttachmentRef.fromJson(Map<String, dynamic>.from(entry)),
      );
    }
    return CanonicalUserTurn.withImages(text: text, images: parsedImages);
  }

  final String text;
  final List<ImageAttachmentRef> images;

  /// Renders the Segment 1 text content with deterministic `[ImageRef ...]` stubs ([D-1703]).
  String renderProjectedContent() {
    if (images.isEmpty) {
      return text;
    }
    final stubs = images.map(formatImageAttachmentStub).join('\n');
    if (text.isEmpty) {
      return stubs;
    }
    return '$text\n\n$stubs';
  }

  @override
  Map<String, dynamic> toJson() => <String, dynamic>{
        'turnType': 'user',
        'text': text,
        if (images.isNotEmpty)
          'images': images.map((img) => img.toJson()).toList(growable: false),
      };
}

/// Assistant response turn recorded in Segment 1 with origin metadata for State Spill prevention ([D-007]).
class CanonicalAssistantTurn extends CanonicalTurn {
  CanonicalAssistantTurn({
    required this.originProvider,
    required this.originModel,
    String? content,
    this.thoughtText,
    this.rawReasoningDetails,
    List<CanonicalToolCall> toolCalls = const <CanonicalToolCall>[],
  })  : content = content ?? '',
        toolCalls = List<CanonicalToolCall>.unmodifiable(toolCalls);

  factory CanonicalAssistantTurn.fromJson(Map<String, dynamic> json) {
    final reader = JsonMapReader(json);
    final originProvider = reader.optionalString('originProvider');
    final originModel = reader.optionalString('originModel');
    if (originProvider == null || originModel == null) {
      throw const FormatException(
        'CanonicalAssistantTurn requires string originProvider and originModel.',
      );
    }
    final calls = reader
        .mapList('toolCalls')
        .map(CanonicalToolCall.fromJson)
        .toList(growable: false);
    return CanonicalAssistantTurn(
      originProvider: originProvider,
      originModel: originModel,
      content: reader.optionalString('content'),
      thoughtText: reader.optionalString('thoughtText'),
      rawReasoningDetails: json['rawReasoningDetails'],
      toolCalls: calls,
    );
  }

  final String originProvider;
  final String originModel;

  /// Normalized text content (`""` when empty on tool-call-only turns).
  final String content;
  final String? thoughtText;

  /// Provider-specific encrypted reasoning signatures (`reasoning_details` / `thought_signature`).
  final Object? rawReasoningDetails;
  final List<CanonicalToolCall> toolCalls;

  @override
  Map<String, dynamic> toJson() => <String, dynamic>{
        'turnType': 'assistant',
        'originProvider': originProvider,
        'originModel': originModel,
        'content': content,
        'thoughtText': thoughtText,
        'rawReasoningDetails': rawReasoningDetails,
        'toolCalls': toolCalls.map((c) => c.toJson()).toList(growable: false),
      };
}

/// Syscall tool execution result turn recorded in Segment 1.
class CanonicalToolResultTurn extends CanonicalTurn {
  const CanonicalToolResultTurn({
    required this.canonicalCallId,
    required this.toolName,
    required this.content,
    this.isError = false,
  });

  factory CanonicalToolResultTurn.fromJson(Map<String, dynamic> json) {
    final reader = JsonMapReader(json);
    final canonicalCallId = reader.optionalString('canonicalCallId');
    final toolName = reader.optionalString('toolName');
    final content = reader.optionalString('content');
    if (canonicalCallId == null || toolName == null || content == null) {
      throw const FormatException(
        'CanonicalToolResultTurn requires string canonicalCallId, toolName, and content.',
      );
    }
    return CanonicalToolResultTurn(
      canonicalCallId: canonicalCallId,
      toolName: toolName,
      content: content,
      isError: reader.boolOr('isError', false),
    );
  }

  final String canonicalCallId;
  final String toolName;
  final String content;
  final bool isError;

  @override
  Map<String, dynamic> toJson() => <String, dynamic>{
        'turnType': 'tool_result',
        'canonicalCallId': canonicalCallId,
        'toolName': toolName,
        'content': content,
        'isError': isError,
      };
}

/// Deterministic structured summary turn replacing swapped-out Dirty Page Turn Groups ([D-317]).
class CanonicalSummaryTurn extends CanonicalTurn {
  const CanonicalSummaryTurn({
    required this.summaryPageId,
    required this.swapBatchId,
    required this.text,
  });

  factory CanonicalSummaryTurn.fromJson(Map<String, dynamic> json) {
    final reader = JsonMapReader(json);
    final summaryPageId = reader.optionalString('summaryPageId');
    final swapBatchId = reader.optionalString('swapBatchId');
    final text = reader.optionalString('text');
    if (summaryPageId == null || swapBatchId == null || text == null) {
      throw const FormatException(
        'CanonicalSummaryTurn requires string summaryPageId, swapBatchId, and text.',
      );
    }
    return CanonicalSummaryTurn(
      summaryPageId: summaryPageId,
      swapBatchId: swapBatchId,
      text: text,
    );
  }

  final String summaryPageId;
  final String swapBatchId;
  final String text;

  @override
  Map<String, dynamic> toJson() => <String, dynamic>{
        'turnType': 'summary',
        'summaryPageId': summaryPageId,
        'swapBatchId': swapBatchId,
        'text': text,
      };
}

/// Segment 1 of `VirtualContextMemory`: strictly append-only turn log with in-place Clean Page stub replacement ([D-007], [D-207]).
class AppendOnlyHistorySegment {
  final List<CanonicalTurn> _turns = <CanonicalTurn>[];

  /// Read-only view of committed turns in chronological order.
  UnmodifiableListView<CanonicalTurn> get turns =>
      UnmodifiableListView<CanonicalTurn>(_turns);

  /// Appends a completed turn to the tail of Segment 1.
  void append(CanonicalTurn turn) {
    _turns.add(turn);
  }

  /// Replaces only the `content` of a [CanonicalToolResultTurn] at [turnIndex] with a Page Stub
  /// while preserving its index, `canonicalCallId`, `toolName`, and `isError` ([D-207]).
  void replaceToolResultContentWithStub(int turnIndex, String stubContent) {
    RangeError.checkValidIndex(turnIndex, _turns, 'turnIndex');
    final existing = _turns[turnIndex];
    if (existing is! CanonicalToolResultTurn) {
      throw StateError(
        'Cannot replace turn at index $turnIndex with Page Stub: '
        'expected CanonicalToolResultTurn but found ${existing.runtimeType}.',
      );
    }
    _turns[turnIndex] = CanonicalToolResultTurn(
      canonicalCallId: existing.canonicalCallId,
      toolName: existing.toolName,
      content: stubContent,
      isError: existing.isError,
    );
  }

  /// Collapses an inclusive range `[startIndex .. endIndexInclusive]` of Segment 1 turns
  /// into a single [CanonicalSummaryTurn] after Dirty Page Swap write-back succeeds ([D-317]).
  void replaceTurnRangeWithSummary(
    int startIndex,
    int endIndexInclusive,
    CanonicalSummaryTurn summaryTurn,
  ) {
    RangeError.checkValidRange(
      startIndex,
      endIndexInclusive + 1,
      _turns.length,
      'startIndex',
      'endIndexInclusive',
    );
    _turns.replaceRange(
      startIndex,
      endIndexInclusive + 1,
      <CanonicalTurn>[summaryTurn],
    );
  }

  /// Replaces all turns when restoring a persisted session snapshot ([D-817]).
  void replaceAllTurns(Iterable<CanonicalTurn> turns) {
    _turns
      ..clear()
      ..addAll(turns);
  }
}

/// Segment 2 of `VirtualContextMemory`: per-turn dynamic tail context ([D-007], [D-208], [D-1101], [D-1701], [D-1703]).
class EphemeralTailSegment {
  EphemeralTailSegment({
    this.dynamicContextSummary,
    this.pageDirectorySummary,
    this.currentUserInput,
    List<ImageAttachmentRef> currentUserImages = const <ImageAttachmentRef>[],
    List<ImageAttachmentRef> pagedInImages = const <ImageAttachmentRef>[],
  })  : _currentUserImages =
            List<ImageAttachmentRef>.unmodifiable(currentUserImages),
        _pagedInImages = List<ImageAttachmentRef>.unmodifiable(pagedInImages);

  /// Maximum number of images projected in Segment 2 for any single LLM step ([D-1701], [D-1703]).
  static const int maxProjectedImagesPerStep = 4;

  String? dynamicContextSummary;

  /// Latest diagnostic snapshot of `[Context Page Directory]` listing evicted or stale Clean Pages ([D-208], [D-1101]).
  ///
  /// Kept for inspection/diagnostics only and intentionally excluded from [renderTailContent] so Segment 2
  /// does not inject per-step disposable user messages that break prompt cache prefixes.
  String? pageDirectorySummary;
  String? currentUserInput;

  List<ImageAttachmentRef> _currentUserImages;
  List<ImageAttachmentRef> _pagedInImages;

  /// Slot 1: images newly attached to the current turn's initial user prompt (Step 1 only; [D-1701]).
  List<ImageAttachmentRef> get currentUserImages => _currentUserImages;

  set currentUserImages(List<ImageAttachmentRef> value) {
    _currentUserImages = List<ImageAttachmentRef>.unmodifiable(value);
  }

  /// Slot 2: historical images scheduled via `sys_mem_pagein` for the next 1 LLM step only ([D-1701], [D-1711]).
  List<ImageAttachmentRef> get pagedInImages => _pagedInImages;

  set pagedInImages(List<ImageAttachmentRef> value) {
    _pagedInImages = List<ImageAttachmentRef>.unmodifiable(value);
  }

  /// True while the initial user prompt (text or image-only) has not yet been committed to Segment 1 ([D-1701], [D-1703]).
  bool get hasInitialUserTurnPending =>
      currentUserInput != null || _currentUserImages.isNotEmpty;

  /// Deduplicated immutable list of images to project in Segment 2 for the current step (capped at 4; [D-1701]).
  List<ImageAttachmentRef> get activeProjectedImages {
    if (_currentUserImages.isEmpty && _pagedInImages.isEmpty) {
      return const <ImageAttachmentRef>[];
    }
    final seen = <String>{};
    final merged = <ImageAttachmentRef>[];
    for (final img in _currentUserImages) {
      if (merged.length >= maxProjectedImagesPerStep) {
        break;
      }
      if (seen.add(img.mediaId)) {
        merged.add(img);
      }
    }
    for (final img in _pagedInImages) {
      if (merged.length >= maxProjectedImagesPerStep) {
        break;
      }
      if (seen.add(img.mediaId)) {
        merged.add(img);
      }
    }
    return List<ImageAttachmentRef>.unmodifiable(merged);
  }

  /// Schedules [ref] for 1-step Segment 2 re-projection via `sys_mem_pagein` ([D-1701], [D-1711]).
  ///
  /// Idempotent for duplicate `mediaId` within the same step; returns `EDQUOT: STEP_IMAGE_LIMIT_EXCEEDED`
  /// when adding [ref] would exceed [maxProjectedImagesPerStep].
  SyscallResult<void> enqueuePagedInImage(ImageAttachmentRef ref) {
    if (_pagedInImages.any((img) => img.mediaId == ref.mediaId)) {
      return const SyscallResult<void>.success(null);
    }
    final active = activeProjectedImages;
    final alreadyActive = active.any((img) => img.mediaId == ref.mediaId);
    if (!alreadyActive && active.length >= maxProjectedImagesPerStep) {
      return const SyscallResult<void>.failure(
        SyscallError(
          code: SyscallErrorCode.edquot,
          reason: 'STEP_IMAGE_LIMIT_EXCEEDED',
          message: 'At most 4 images can be projected in a single LLM step.',
          recoverable: true,
        ),
      );
    }
    _pagedInImages = List<ImageAttachmentRef>.unmodifiable(
      <ImageAttachmentRef>[..._pagedInImages, ref],
    );
    return const SyscallResult<void>.success(null);
  }

  /// Clears Slot 1 (`currentUserImages`).
  void clearCurrentUserImages() {
    _currentUserImages = const <ImageAttachmentRef>[];
  }

  /// Clears Slot 2 (`pagedInImages`).
  void clearPagedInImages() {
    _pagedInImages = const <ImageAttachmentRef>[];
  }

  /// Unconditionally clears all 4 ephemeral fields ([D-1701], [D-1703] Guard 4).
  void clearAllEphemeral() {
    dynamicContextSummary = null;
    currentUserInput = null;
    _currentUserImages = const <ImageAttachmentRef>[];
    _pagedInImages = const <ImageAttachmentRef>[];
  }

  /// Renders the dynamic context and user prompt into a single tail message, or null if empty ([D-1101]).
  String? renderTailContent() {
    final parts = <String>[];
    if (dynamicContextSummary != null &&
        dynamicContextSummary!.trim().isNotEmpty) {
      parts.add(dynamicContextSummary!.trim());
    }
    if (currentUserInput != null && currentUserInput!.isNotEmpty) {
      parts.add(currentUserInput!);
    }
    if (parts.isEmpty) {
      return null;
    }
    return parts.join('\n\n');
  }

  /// Renders [renderTailContent] plus deterministic `[PagedInImage ...]` and `[ImageNote ...]` lines for Segment 2 projection ([D-1701], [D-1703]).
  String? renderProjectedTailText() {
    final parts = <String>[];
    final base = renderTailContent();
    if (base != null && base.isNotEmpty) {
      parts.add(base);
    }
    if (_pagedInImages.isNotEmpty) {
      final pagedLines = _pagedInImages
          .map(
            (img) =>
                '[PagedInImage ${img.mediaId}: ${img.mimeType} ${img.width}x${img.height} '
                '— Re-projected for this step only via sys_mem_pagein; inspect visual content now.]',
          )
          .join('\n');
      parts.add(pagedLines);
    }
    final orientationNotes = activeProjectedImages
        .where((img) => img.exifOrientation != null)
        .map(
          (img) =>
              '[ImageNote ${img.mediaId}: EXIF Orientation=${img.exifOrientation} was stripped; pixels are stored unrotated.]',
        )
        .toList(growable: false);
    if (orientationNotes.isNotEmpty) {
      parts.add(orientationNotes.join('\n'));
    }
    if (parts.isEmpty) {
      return null;
    }
    return parts.join('\n\n');
  }
}

/// Read-only view of the 3 context memory segments, decoupling `TokenEstimator` from `VirtualContextMemory` ([D-1309]).
abstract interface class ContextMemorySegments {
  SystemPinnedSegment get systemSegment;
  AppendOnlyHistorySegment get historySegment;
  EphemeralTailSegment get ephemeralSegment;
}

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

/// Atomic range of Segment 1 turns that must be swapped together to preserve `tool_call_id` pairing ([D-316]).
class TurnGroupRange {
  const TurnGroupRange({
    required this.startTurnIndex,
    required this.endTurnIndexInclusive,
    required this.isToolStep,
  }) : assert(startTurnIndex >= 0),
       assert(endTurnIndexInclusive >= startTurnIndex);

  final int startTurnIndex;
  final int endTurnIndexInclusive;
  final bool isToolStep;

  int get length => endTurnIndexInclusive - startTurnIndex + 1;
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
    final rawMod = reader.optionalString('readModifiedUtc', trim: true, emptyAsNull: true);
    final readModifiedUtc = rawMod == null ? null : DateTime.parse(rawMod).toUtc();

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
      throw const FormatException('ContextPage.pageId must be a non-empty string.');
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
