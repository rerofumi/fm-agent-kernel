import 'llm_driver.dart';
import 'pcb.dart';

/// Structured warning emitted when a large-context prompt repeatedly hits 0 cached tokens ([D-1102]).
class PromptCacheMissWarning {
  const PromptCacheMissWarning({
    required this.provider,
    required this.model,
    required this.promptTokens,
    required this.consecutiveMisses,
    required this.minPromptTokensThreshold,
    required this.consecutiveThreshold,
    this.cacheWriteTokens,
  });

  static const String warningCode = 'CONSECUTIVE_PROMPT_CACHE_MISS';

  final String provider;
  final String model;
  final int promptTokens;
  final int consecutiveMisses;
  final int minPromptTokensThreshold;
  final int consecutiveThreshold;
  final int? cacheWriteTokens;

  /// Human-readable warning message suitable for CLI and audit logs.
  String get message =>
      'Prompt cache miss streak ($consecutiveMisses consecutive steps with 0 cached tokens '
      'at $promptTokens prompt tokens >= $minPromptTokensThreshold) on $provider/$model.';

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'code': warningCode,
      'provider': provider,
      'model': model,
      'promptTokens': promptTokens,
      'consecutiveMisses': consecutiveMisses,
      'minPromptTokensThreshold': minPromptTokensThreshold,
      'consecutiveThreshold': consecutiveThreshold,
      if (cacheWriteTokens != null) 'cacheWriteTokens': cacheWriteTokens,
      'message': message,
    };
  }
}

/// Stateful detector for consecutive large-context prompt cache misses per `(sessionId, pid)` ([D-1102]).
class PromptCacheMissMonitor {
  PromptCacheMissMonitor({
    this.minPromptTokens = defaultMinPromptTokens,
    this.consecutiveThreshold = defaultConsecutiveThreshold,
    this.repeatInterval = defaultRepeatInterval,
  }) : assert(minPromptTokens >= 1, 'minPromptTokens must be >= 1'),
       assert(consecutiveThreshold >= 1, 'consecutiveThreshold must be >= 1'),
       assert(repeatInterval >= 1, 'repeatInterval must be >= 1');

  static const int defaultMinPromptTokens = 16384;
  static const int defaultConsecutiveThreshold = 3;
  static const int defaultRepeatInterval = 5;

  final int minPromptTokens;
  final int consecutiveThreshold;
  final int repeatInterval;

  final Map<(String, Pid), ({ModelIdentifier lastModel, int consecutiveMisses})>
  _states =
      <(String, Pid), ({ModelIdentifier lastModel, int consecutiveMisses})>{};

  /// Observes a completed LLM inference step and returns a [PromptCacheMissWarning] when firing.
  PromptCacheMissWarning? observe({
    required String sessionId,
    required Pid pid,
    required ModelIdentifier model,
    required LlmUsageTelemetry usage,
  }) {
    final key = (sessionId, pid);
    final existing = _states[key];
    var misses = (existing != null && existing.lastModel == model)
        ? existing.consecutiveMisses
        : 0;

    final cachedTokens = usage.cachedTokens;
    if (cachedTokens == null || cachedTokens < 0) {
      _states[key] = (lastModel: model, consecutiveMisses: 0);
      return null;
    }

    if (cachedTokens > 0) {
      _states[key] = (lastModel: model, consecutiveMisses: 0);
      return null;
    }

    if (usage.promptTokens < minPromptTokens) {
      _states[key] = (lastModel: model, consecutiveMisses: 0);
      return null;
    }

    // Large context with cachedTokens == 0 (including steps with cacheWriteTokens > 0).
    misses += 1;
    _states[key] = (lastModel: model, consecutiveMisses: misses);

    final shouldFire =
        misses >= consecutiveThreshold &&
        (misses == consecutiveThreshold ||
            (misses - consecutiveThreshold) % repeatInterval == 0);
    if (!shouldFire) {
      return null;
    }

    return PromptCacheMissWarning(
      provider: model.provider.id,
      model: model.modelName,
      promptTokens: usage.promptTokens,
      consecutiveMisses: misses,
      minPromptTokensThreshold: minPromptTokens,
      consecutiveThreshold: consecutiveThreshold,
      cacheWriteTokens: usage.cacheWriteTokens,
    );
  }
}
