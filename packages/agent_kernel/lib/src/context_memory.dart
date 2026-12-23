import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';

import 'llm_driver.dart';
import 'memory/media_types.dart';
import 'memory/page_types.dart';
import 'memory/token_estimator.dart';

export 'memory/context_page_directory_formatter.dart';
export 'memory/media_types.dart';
export 'memory/page_types.dart';
export 'memory/token_estimator.dart';

/// Prefix-preserving 3-segment Canonical IR context store with [PageTable] and token anchor ([D-007], [D-204], [D-206], [D-805], [D-817], [D-1309]).
class VirtualContextMemory implements ContextMemorySegments {
  VirtualContextMemory({
    required this.sessionId,
    required PinnedSystemInstruction systemInstruction,
    TokenEstimator estimator = const TokenEstimator(),
  })  : _systemSegment = SystemPinnedSegment(pinned: systemInstruction),
        historySegment = AppendOnlyHistorySegment(),
        ephemeralSegment = EphemeralTailSegment(),
        pageTable = PageTable(),
        _estimator = estimator {
    pageTable.registerSystemPinnedPage(
      estimatedTokens: _estimator.estimateSystemSegmentTokens(systemInstruction),
    );
  }

  final String sessionId;
  SystemPinnedSegment _systemSegment;
  @override
  final AppendOnlyHistorySegment historySegment;
  @override
  final EphemeralTailSegment ephemeralSegment;
  final PageTable pageTable;
  final TokenEstimator _estimator;

  /// Segment 0 pinned system instruction (only updated at explicit generation boundaries).
  @override
  SystemPinnedSegment get systemSegment => _systemSegment;

  /// Updates Segment 0 at a turn/generation boundary (`/reload`, Bootstrap transition, or idle reload) ([D-805]).
  ///
  /// Recalculates `pg_0000` estimated tokens and invalidates the prompt token anchor.
  void updateSystemInstructionAtGenerationBoundary(
    PinnedSystemInstruction nextInstruction,
  ) {
    _systemSegment = SystemPinnedSegment(pinned: nextInstruction);
    pageTable.registerSystemPinnedPage(
      estimatedTokens: _estimator.estimateSystemSegmentTokens(nextInstruction),
    );
    invalidateTokenAnchor();
  }

  /// Restores Segment 1 turns, [PageTable] history entries, and monotonic counters from a snapshot ([D-817]).
  ///
  /// Segment 0 (`pg_0000`) is preserved from this memory's current `systemSegment`.
  void restoreFromSnapshot({
    required int currentTurnNumber,
    required Iterable<CanonicalTurn> turns,
    required Iterable<ContextPage> historyPages,
    required int nextHistorySeq,
    required int nextSwapSeq,
    required int swappedDirtyPagesTotal,
  }) {
    if (currentTurnNumber < 0) {
      throw ArgumentError.value(
        currentTurnNumber,
        'currentTurnNumber',
        'VirtualContextMemory.currentTurnNumber must be non-negative.',
      );
    }
    _currentTurnNumber = currentTurnNumber;
    historySegment.replaceAllTurns(turns);
    pageTable.restoreHistorySnapshot(
      pages: historyPages,
      nextHistorySeq: nextHistorySeq,
      nextSwapSeq: nextSwapSeq,
      swappedDirtyPagesTotal: swappedDirtyPagesTotal,
    );
    _notifiedPageDirectoryStates.clear();
    invalidateTokenAnchor();
  }

  int _currentTurnNumber = 0;
  ModelIdentifier? _lastAnchoredModel;
  int? _lastActualPromptTokens;
  int? _anchorEstimatedBaselineTokens;
  final Map<String, ({bool resident, PageFreshnessStatus freshness})>
  _notifiedPageDirectoryStates =
      <String, ({bool resident, PageFreshnessStatus freshness})>{};

  /// Non-persistent map of Clean Page states already notified to the model ([D-1101]).
  UnmodifiableMapView<String, ({bool resident, PageFreshnessStatus freshness})>
  get notifiedPageDirectoryStates =>
      UnmodifiableMapView<
        String,
        ({bool resident, PageFreshnessStatus freshness})
      >(_notifiedPageDirectoryStates);

  /// Records a notified Clean Page state for delta deduplication ([D-1101]).
  void setNotifiedPageDirectoryState(
    String pageId, {
    required bool resident,
    required PageFreshnessStatus freshness,
  }) {
    _notifiedPageDirectoryStates[pageId] = (
      resident: resident,
      freshness: freshness,
    );
  }

  /// Removes a Clean Page entry from the notified state map ([D-1101]).
  void removeNotifiedPageDirectoryState(String pageId) {
    _notifiedPageDirectoryStates.remove(pageId);
  }

  /// Clears all notified Clean Page state entries ([D-1101]).
  void clearNotifiedPageDirectoryStates() {
    _notifiedPageDirectoryStates.clear();
  }

  /// Current logical turn counter (incremented on each user turn).
  int get currentTurnNumber => _currentTurnNumber;

  /// Model for which the actual prompt token anchor was last recorded.
  ModelIdentifier? get lastAnchoredModel => _lastAnchoredModel;

  /// Last observed `usage.promptTokens` from a completed LLM inference.
  int? get lastActualPromptTokens => _lastActualPromptTokens;

  /// Heuristic token total at the moment [_lastActualPromptTokens] was recorded.
  int? get anchorEstimatedBaselineTokens => _anchorEstimatedBaselineTokens;

  /// Records an actual `usage.promptTokens` anchor after a successful `sys_llm_chat` ([D-206]).
  void recordActualPromptTokensAnchor({
    required ModelIdentifier model,
    required int actualPromptTokens,
    int? estimatedBaselineTokens,
  }) {
    if (actualPromptTokens <= 0) {
      return;
    }
    _lastAnchoredModel = model;
    _lastActualPromptTokens = actualPromptTokens;
    _anchorEstimatedBaselineTokens =
        estimatedBaselineTokens ??
        _estimator.estimateMemoryHeuristicTotal(this, targetModel: model);
  }

  /// Invalidates the actual token anchor on model switch or Clean Page eviction ([D-204]).
  void invalidateTokenAnchor() {
    _lastAnchoredModel = null;
    _lastActualPromptTokens = null;
    _anchorEstimatedBaselineTokens = null;
  }

  /// Estimates current prompt tokens using UTF-8 heuristic + actual promptTokens anchor delta ([D-206]).
  int estimateCurrentPromptTokens(
    ModelIdentifier targetModel, {
    TokenEstimator? estimator,
  }) {
    final est = estimator ?? _estimator;
    final currentHeuristicTotal = est.estimateMemoryHeuristicTotal(
      this,
      targetModel: targetModel,
    );
    if (_lastAnchoredModel == targetModel &&
        _lastActualPromptTokens != null &&
        _anchorEstimatedBaselineTokens != null) {
      final delta = currentHeuristicTotal - _anchorEstimatedBaselineTokens!;
      final segment0Tokens = est.estimateSystemSegmentTokens(
        systemSegment.pinned,
      );
      return math.max(segment0Tokens, _lastActualPromptTokens! + delta);
    }
    return currentHeuristicTotal;
  }

  /// Appends a user turn to Segment 1 and registers a Dirty [ContextPage] ([D-007], [D-1701]).
  void appendUserTurn(
    String text, {
    List<ImageAttachmentRef> images = const <ImageAttachmentRef>[],
  }) {
    _currentTurnNumber += 1;
    final turn = images.isEmpty
        ? CanonicalUserTurn(text: text)
        : CanonicalUserTurn.withImages(text: text, images: images);
    final turnIndex = historySegment.turns.length;
    historySegment.append(turn);
    pageTable.registerHistoryPage(
      kind: PageKind.conversation,
      historyTurnIndex: turnIndex,
      currentTurn: _currentTurnNumber,
      dirty: true,
      estimatedTokens: _estimator.estimateTurnTokens(turn),
    );
  }

  /// Appends a system/context notice user turn to Segment 1 without incrementing [currentTurnNumber] ([D-1101]).
  void appendContextNoticeTurn(String text) {
    final turn = CanonicalUserTurn(text: text);
    final turnIndex = historySegment.turns.length;
    historySegment.append(turn);
    pageTable.registerHistoryPage(
      kind: PageKind.conversation,
      historyTurnIndex: turnIndex,
      currentTurn: _currentTurnNumber,
      dirty: true,
      estimatedTokens: _estimator.estimateTurnTokens(turn),
    );
  }

  /// Appends an assistant turn to Segment 1 and registers a Dirty [ContextPage].
  void appendAssistantTurn(CanonicalAssistantTurn turn) {
    final turnIndex = historySegment.turns.length;
    historySegment.append(turn);
    pageTable.registerHistoryPage(
      kind: PageKind.conversation,
      historyTurnIndex: turnIndex,
      currentTurn: _currentTurnNumber,
      dirty: true,
      estimatedTokens: _estimator.estimateTurnTokens(turn),
    );
  }

  /// Appends a tool result turn to Segment 1 and registers either a Clean or Dirty [ContextPage] ([D-206]).
  ContextPage appendToolResultTurn(
    CanonicalToolResultTurn turn, {
    CleanPageSourceMeta? cleanSource,
  }) {
    final turnIndex = historySegment.turns.length;
    historySegment.append(turn);
    final isClean =
        !turn.isError && cleanSource != null && cleanSource.isValidCleanMeta;
    final kind = isClean
        ? (cleanSource.sourceKind == CleanSourceKind.vcsSnapshot
              ? PageKind.vcsView
              : PageKind.fileView)
        : PageKind.toolOutput;
    return pageTable.registerHistoryPage(
      kind: kind,
      historyTurnIndex: turnIndex,
      currentTurn: _currentTurnNumber,
      dirty: !isClean,
      estimatedTokens: _estimator.estimateTurnTokens(turn),
      cleanSource: isClean ? cleanSource : null,
    );
  }
}

/// Normalized tool call inside a [ProjectedMessage] ready for provider wire encoding.
class ProjectedToolCall {
  const ProjectedToolCall({
    required this.id,
    required this.name,
    required this.arguments,
  });

  /// Deterministic 9-character Base62 ID matching `[a-zA-Z0-9]{9}`.
  final String id;
  final String name;
  final Map<String, dynamic> arguments;
}

/// Role of a projected message ([D-007]).
enum ProjectedRole {
  system,
  user,
  assistant,
  tool,
}

/// Provider-neutral projected message produced by [CanonicalIrProjector] ([D-007], [D-1701]).
class ProjectedMessage {
  ProjectedMessage({
    required this.role,
    required this.content,
    this.thoughtText,
    this.rawReasoningDetails,
    List<ProjectedToolCall> toolCalls = const <ProjectedToolCall>[],
    this.toolCallId,
    this.toolName,
    List<ImageAttachmentRef> images = const <ImageAttachmentRef>[],
    this.segmentIndex = 1,
  })  : toolCalls = List<ProjectedToolCall>.unmodifiable(toolCalls),
        images = List<ImageAttachmentRef>.unmodifiable(images);

  final ProjectedRole role;
  final String content;
  final String? thoughtText;
  final Object? rawReasoningDetails;
  final List<ProjectedToolCall> toolCalls;
  final String? toolCallId;
  final String? toolName;

  /// Images projected with this message (non-empty only for Segment 2 user messages; [D-1701], [D-1703]).
  final List<ImageAttachmentRef> images;

  /// Source segment index (`0` = system, `1` = append-only history, `2` = ephemeral tail).
  final int segmentIndex;
}

/// Projected prompt structure consumed by `LlmDriver` adapters ([D-007]).
class ProjectedPrompt {
  ProjectedPrompt({
    required List<ProjectedMessage> messages,
    required List<SyscallToolSchema> tools,
  })  : messages = List<ProjectedMessage>.unmodifiable(messages),
        tools = List<SyscallToolSchema>.unmodifiable(tools);

  final List<ProjectedMessage> messages;
  final List<SyscallToolSchema> tools;
}

/// Deterministic projector transforming [VirtualContextMemory] into [ProjectedPrompt] ([D-007]).
class CanonicalIrProjector {
  const CanonicalIrProjector();

  static const String _base62Alphabet =
      '0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ';

  /// Produces a deterministic 9-character Base62 (`[a-zA-Z0-9]{9}`) ID from `SHA-256("$sessionId:$canonicalCallId")`.
  static String normalizeToolCallId(String sessionId, String canonicalCallId) {
    final digest = sha256.convert(utf8.encode('$sessionId:$canonicalCallId'));
    final bytes = digest.bytes;
    var value = BigInt.zero;
    for (var i = 0; i < 8; i++) {
      value = (value << 8) | BigInt.from(bytes[i]);
    }
    final radix = BigInt.from(62);
    final chars = List<String>.filled(9, '0');
    for (var i = 8; i >= 0; i--) {
      final rem = (value % radix).toInt();
      chars[i] = _base62Alphabet[rem];
      value = value ~/ radix;
    }
    return chars.join();
  }

  /// Formats the deterministic `[ImageRef ...]` history stub for [ref] ([D-1703]).
  static String formatImageRefStub(ImageAttachmentRef ref) =>
      formatImageAttachmentStub(ref);

  /// Renders Segment 1 text for [turn] without mutating [turn.text] ([D-1703]).
  static String renderUserTurnContent(CanonicalUserTurn turn) =>
      turn.renderProjectedContent();

  /// Projects all 3 segments for [targetProvider] and [targetModel] while preventing State Spill ([D-007], [D-1703]).
  ProjectedPrompt project(
    VirtualContextMemory memory, {
    required String targetProvider,
    required String targetModel,
  }) {
    final messages = <ProjectedMessage>[];

    // Segment 0: single pinned system message at index 0, never inserted mid-history.
    messages.add(
      ProjectedMessage(
        role: ProjectedRole.system,
        content: memory.systemSegment.pinned.instruction,
        segmentIndex: 0,
      ),
    );

    // Segment 1: append-only history with deterministic 9-char tool IDs and signature stripping.
    for (final turn in memory.historySegment.turns) {
      switch (turn) {
        case CanonicalUserTurn():
          messages.add(
            ProjectedMessage(
              role: ProjectedRole.user,
              content: renderUserTurnContent(turn),
              segmentIndex: 1,
            ),
          );
        case CanonicalAssistantTurn():
          final sameOrigin = turn.originProvider == targetProvider &&
              turn.originModel == targetModel;
          final projectedCalls = turn.toolCalls
              .map(
                (tc) => ProjectedToolCall(
                  id: normalizeToolCallId(memory.sessionId, tc.canonicalCallId),
                  name: tc.name,
                  arguments: tc.arguments,
                ),
              )
              .toList(growable: false);
          messages.add(
            ProjectedMessage(
              role: ProjectedRole.assistant,
              content: turn.content,
              thoughtText: sameOrigin ? turn.thoughtText : null,
              rawReasoningDetails: sameOrigin ? turn.rawReasoningDetails : null,
              toolCalls: projectedCalls,
              segmentIndex: 1,
            ),
          );
        case CanonicalToolResultTurn():
          messages.add(
            ProjectedMessage(
              role: ProjectedRole.tool,
              content: turn.content,
              toolCallId: normalizeToolCallId(
                memory.sessionId,
                turn.canonicalCallId,
              ),
              toolName: turn.toolName,
              segmentIndex: 1,
            ),
          );
        case CanonicalSummaryTurn(:final text):
          messages.add(
            ProjectedMessage(
              role: ProjectedRole.user,
              content: text,
              segmentIndex: 1,
            ),
          );
      }
    }

    // Segment 2: ephemeral dynamic context, current input, and single-step projected images strictly at tail.
    final tailText = memory.ephemeralSegment.renderProjectedTailText();
    final tailImages = memory.ephemeralSegment.activeProjectedImages;
    if (tailText != null || tailImages.isNotEmpty) {
      messages.add(
        ProjectedMessage(
          role: ProjectedRole.user,
          content: tailText ?? '',
          images: tailImages,
          segmentIndex: 2,
        ),
      );
    }

    return ProjectedPrompt(
      messages: messages,
      tools: memory.systemSegment.pinned.tools,
    );
  }
}
