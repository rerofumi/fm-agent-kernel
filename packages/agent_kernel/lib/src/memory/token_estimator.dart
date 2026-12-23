import 'dart:convert';
import 'dart:math' as math;

import '../llm_driver.dart';
import 'media_types.dart';
import 'page_types.dart';

/// UTF-8 byte-based token estimator avoiding CJK/JSON underestimation ([D-206], `OM-202`, [D-1309]).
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

  /// Conservatively estimates visual prompt tokens for [image] using the 512px tile ceiling
  /// (`255..2805` tokens per image; [D-1703]).
  int estimateImageTokens(ImageAttachmentRef image) {
    var scaledW = image.width.toDouble();
    var scaledH = image.height.toDouble();
    final maxSide = math.max(scaledW, scaledH);
    if (maxSide > 2048.0) {
      final scale = 2048.0 / maxSide;
      scaledW *= scale;
      scaledH *= scale;
    }
    final tilesX = math.max(1, (scaledW / 512.0).ceil());
    final tilesY = math.max(1, (scaledH / 512.0).ceil());
    return 85 + 170 * (tilesX * tilesY);
  }

  /// Returns whether [targetModel] replays [CanonicalAssistantTurn.thoughtText]
  /// verbatim on the wire (currently only native Ollama drivers emit `thinking`).
  static bool _shouldCountThoughtTextForModel(
    CanonicalAssistantTurn turn,
    ModelIdentifier? targetModel,
  ) {
    if (turn.thoughtText == null || turn.thoughtText!.isEmpty) {
      return false;
    }
    if (targetModel == null) {
      return true;
    }
    final sameOrigin =
        turn.originProvider == targetModel.provider.id &&
        turn.originModel == targetModel.modelName;
    if (!sameOrigin) {
      return false;
    }
    return targetModel.provider == LlmProviderId.localOllama ||
        targetModel.provider == LlmProviderId.ollamaCloud;
  }

  /// Estimates tokens for a single Segment 1 [CanonicalTurn].
  ///
  /// When [targetModel] is provided, [CanonicalAssistantTurn.thoughtText] is only
  /// counted if the target provider/model actually replays `thoughtText` on the wire.
  int estimateTurnTokens(
    CanonicalTurn turn, {
    ModelIdentifier? targetModel,
  }) {
    switch (turn) {
      case CanonicalUserTurn():
        return estimateTextTokens(turn.renderProjectedContent()) +
            messageOverheadTokens;
      case CanonicalAssistantTurn():
        var total = estimateTextTokens(turn.content) + messageOverheadTokens;
        if (_shouldCountThoughtTextForModel(turn, targetModel)) {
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

  /// Estimates tokens for Segment 2 [EphemeralTailSegment] including active single-step projected images ([D-1703]).
  int estimateEphemeralSegmentTokens(EphemeralTailSegment ephemeral) {
    final tailText = ephemeral.renderProjectedTailText();
    final tailImages = ephemeral.activeProjectedImages;
    if ((tailText == null || tailText.isEmpty) && tailImages.isEmpty) {
      return 0;
    }
    var total = estimateTextTokens(tailText ?? '') + messageOverheadTokens;
    for (final image in tailImages) {
      total += estimateImageTokens(image);
    }
    return total;
  }

  /// Estimates total heuristic prompt tokens across Segments 0, 1, and 2.
  int estimateMemoryHeuristicTotal(
    ContextMemorySegments memory, {
    ModelIdentifier? targetModel,
  }) {
    var total = estimateSystemSegmentTokens(memory.systemSegment.pinned);
    for (final turn in memory.historySegment.turns) {
      total += estimateTurnTokens(turn, targetModel: targetModel);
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
