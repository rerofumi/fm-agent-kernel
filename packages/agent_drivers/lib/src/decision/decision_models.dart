import 'dart:math' as math;
import 'dart:typed_data';

import 'package:agent_kernel/agent_kernel.dart';

import '../llm/models_config.dart';

/// Valid question identifier pattern (`1..64` ASCII identifier chars) ([D-3003]).
final RegExp kDecisionQuestionIdPattern = RegExp(r'^[A-Za-z0-9_.:-]{1,64}$');

/// Single ordinal level definition for [DecisionScoreQuestion] ([D-3003]).
final class DecisionScoreLevel {
  const DecisionScoreLevel({
    required this.label,
    this.description,
  });

  final String label;
  final String? description;
}

/// Canonical provider-agnostic Decision question primitive ([D-3003]).
sealed class DecisionQuestion {
  const DecisionQuestion({
    required this.id,
    required this.instructions,
  });

  final String id;
  final String instructions;

  String get kind;
}

/// Binary truth-probability question (`noul` / `predicate`) ([D-3003]).
final class DecisionPredicateQuestion extends DecisionQuestion {
  const DecisionPredicateQuestion({
    required super.id,
    required super.instructions,
    this.trueDescription,
    this.falseDescription,
  });

  final String? trueDescription;
  final String? falseDescription;

  @override
  String get kind => 'predicate';
}

/// Multi-class single-selection question (`choice`) ([D-3003]).
final class DecisionChoiceQuestion extends DecisionQuestion {
  DecisionChoiceQuestion({
    required super.id,
    required super.instructions,
    required Map<String, String?> options,
  }) : options = Map<String, String?>.unmodifiable(
          Map<String, String?>.from(options),
        );

  /// Insertion-ordered map of `optionKey -> optionalDescription` (`2..255` keys).
  final Map<String, String?> options;

  @override
  String get kind => 'choice';
}

/// Ordinal rubric scoring question (`score`, `0`-based `0..levels.length-1`) ([D-3003]).
final class DecisionScoreQuestion extends DecisionQuestion {
  DecisionScoreQuestion({
    required super.id,
    required super.instructions,
    required List<DecisionScoreLevel> levels,
  }) : levels = List<DecisionScoreLevel>.unmodifiable(levels);

  /// Ordered rubric levels (`2..255` levels, ascending `0..levels.length-1`).
  final List<DecisionScoreLevel> levels;

  int get scaleMax => levels.length - 1;

  @override
  String get kind => 'score';
}

/// Sanitized still-image input (`image/png`, `image/jpeg`, `image/webp` only) ([D-3003]).
final class DecisionImageInput {
  const DecisionImageInput({
    required this.mimeType,
    required this.bytes,
    required this.sourceLabel,
  });

  final String mimeType;
  final Uint8List bytes;
  final String sourceLabel;
}

/// Canonical Decision request passed to [DecisionDriver.evaluate] ([D-3003]).
final class DecisionRequest {
  DecisionRequest({
    required this.model,
    this.stateText,
    this.stateJson,
    List<DecisionImageInput> images = const <DecisionImageInput>[],
    required List<DecisionQuestion> questions,
    this.decisionConfig,
    this.priority = ExecutionPriority.normal,
    this.cancelToken,
    this.timeout,
    this.beforeChunkQuotaCheck,
  })  : images = List<DecisionImageInput>.unmodifiable(images),
        questions = List<DecisionQuestion>.unmodifiable(questions);

  final ModelIdentifier model;
  final String? stateText;
  final Object? stateJson;
  final List<DecisionImageInput> images;
  final List<DecisionQuestion> questions;
  final DecisionModelConfig? decisionConfig;
  final ExecutionPriority priority;
  final CancellationToken? cancelToken;
  final Duration? timeout;

  /// Optional callback invoked before each HTTP chunk dispatch to enforce
  /// remaining quota Fail-Closed ([D-3005], [D-3009]).
  final SyscallError? Function(DecisionUsage accumulatedUsage)?
      beforeChunkQuotaCheck;
}

/// Normalized Decision answer with zero free-form model text ([D-3003]).
sealed class DecisionAnswer {
  const DecisionAnswer({
    required this.id,
    this.confidence,
  });

  final String id;
  final double? confidence;

  String get type;

  Map<String, dynamic> toJson();
}

/// Normalized binary predicate answer (`probability` in `[0.0, 1.0]`) ([D-3003]).
final class DecisionPredicateAnswer extends DecisionAnswer {
  const DecisionPredicateAnswer({
    required super.id,
    required this.probability,
    super.confidence,
  });

  final double probability;

  @override
  String get type => 'predicate';

  @override
  Map<String, dynamic> toJson() => <String, dynamic>{
        'type': type,
        'probability': probability,
        if (confidence != null) 'confidence': confidence,
      };
}

/// Normalized multi-choice answer (`choice` validated against requested option keys) ([D-3003]).
final class DecisionChoiceAnswer extends DecisionAnswer {
  DecisionChoiceAnswer({
    required super.id,
    required this.choice,
    required Map<String, double> probabilities,
    super.confidence,
  }) : probabilities = Map<String, double>.unmodifiable(
          Map<String, double>.from(probabilities),
        );

  final String choice;
  final Map<String, double> probabilities;

  @override
  String get type => 'choice';

  @override
  Map<String, dynamic> toJson() => <String, dynamic>{
        'type': type,
        'choice': choice,
        'probabilities': probabilities,
        if (confidence != null) 'confidence': confidence,
      };
}

/// Normalized ordinal score answer without any free-text `legend` strings ([D-3003]).
final class DecisionScoreAnswer extends DecisionAnswer {
  DecisionScoreAnswer({
    required super.id,
    required this.score,
    required this.normalizedScore,
    required this.scaleMax,
    required Map<String, double> probabilities,
    super.confidence,
  }) : probabilities = Map<String, double>.unmodifiable(
          Map<String, double>.from(probabilities),
        );

  final double score;
  final double normalizedScore;
  final int scaleMax;

  /// Keys are stringified `0`-based indices `'0'..'$scaleMax'` only.
  final Map<String, double> probabilities;

  @override
  String get type => 'score';

  @override
  Map<String, dynamic> toJson() => <String, dynamic>{
        'type': type,
        'score': score,
        'normalizedScore': normalizedScore,
        'scaleMax': scaleMax,
        'probabilities': probabilities,
        if (confidence != null) 'confidence': confidence,
      };
}

/// Normalized provider token and cost usage for Decision calls ([D-3003]).
final class DecisionUsage {
  const DecisionUsage({
    this.promptTokens = 0,
    this.completionTokens = 0,
    this.totalTokens = 0,
    this.cachedTokens = 0,
    this.uncachedPromptTokens = 0,
    this.costMicroUsd = 0,
  });

  factory DecisionUsage.fromRaw({
    int promptTokens = 0,
    int completionTokens = 0,
    int? totalTokens,
    int cachedTokens = 0,
    double? costUsd,
    int? costMicroUsd,
  }) {
    final safePrompt = math.max(0, promptTokens);
    final safeCompletion = math.max(0, completionTokens);
    final safeCached = math.max(0, cachedTokens);
    final uncached = math.max(0, safePrompt - safeCached);
    final safeTotal = math.max(0, totalTokens ?? (safePrompt + safeCompletion));
    final microUsd = costMicroUsd != null
        ? math.max(0, costMicroUsd)
        : (costUsd != null && costUsd.isFinite && costUsd >= 0
            ? (costUsd * 1000000).round()
            : 0);
    return DecisionUsage(
      promptTokens: safePrompt,
      completionTokens: safeCompletion,
      totalTokens: safeTotal,
      cachedTokens: safeCached,
      uncachedPromptTokens: uncached,
      costMicroUsd: microUsd,
    );
  }

  static const DecisionUsage zero = DecisionUsage();

  final int promptTokens;
  final int completionTokens;
  final int totalTokens;
  final int cachedTokens;
  final int uncachedPromptTokens;
  final int costMicroUsd;

  bool get hasAnyConsumption =>
      totalTokens > 0 ||
      promptTokens > 0 ||
      completionTokens > 0 ||
      uncachedPromptTokens > 0 ||
      costMicroUsd > 0;

  DecisionUsage operator +(DecisionUsage other) {
    return DecisionUsage(
      promptTokens: promptTokens + other.promptTokens,
      completionTokens: completionTokens + other.completionTokens,
      totalTokens: totalTokens + other.totalTokens,
      cachedTokens: cachedTokens + other.cachedTokens,
      uncachedPromptTokens: uncachedPromptTokens + other.uncachedPromptTokens,
      costMicroUsd: costMicroUsd + other.costMicroUsd,
    );
  }

  Map<String, dynamic> toJson({int? httpRequests}) => <String, dynamic>{
        'promptTokens': promptTokens,
        'completionTokens': completionTokens,
        'totalTokens': totalTokens,
        'cachedTokens': cachedTokens,
        'uncachedPromptTokens': uncachedPromptTokens,
        'costMicroUsd': costMicroUsd,
        'httpRequests': ?httpRequests,
      };
}

/// Successful multi-chunk aggregated Decision response ([D-3003]).
final class DecisionResponse {
  DecisionResponse({
    required this.model,
    required Map<String, DecisionAnswer> answers,
    required this.usage,
    required this.httpRequests,
  }) : answers = Map<String, DecisionAnswer>.unmodifiable(
          Map<String, DecisionAnswer>.from(answers),
        );

  final ModelIdentifier model;
  final Map<String, DecisionAnswer> answers;
  final DecisionUsage usage;
  final int httpRequests;
}

/// Result of [DecisionDriver.evaluate] that always preserves [accumulatedUsage]
/// from completed HTTP chunks even on Fail-Closed partial chunk failure ([D-3005], [D-3009]).
final class DecisionExecutionResult {
  DecisionExecutionResult.success(DecisionResponse response)
      : ok = true,
        response = response,
        error = null,
        accumulatedUsage = response.usage,
        httpRequests = response.httpRequests;

  const DecisionExecutionResult.failure(
    SyscallError this.error, {
    this.accumulatedUsage = DecisionUsage.zero,
    this.httpRequests = 0,
  })  : ok = false,
        response = null;

  final bool ok;
  final DecisionResponse? response;
  final SyscallError? error;
  final DecisionUsage accumulatedUsage;
  final int httpRequests;
}
