import 'dart:collection';

import '../syscall_error.dart';
import 'canonical_turns.dart';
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
  }) : _currentUserImages =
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
