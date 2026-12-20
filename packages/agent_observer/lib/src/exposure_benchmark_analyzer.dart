import 'dart:convert';

/// Computed metrics for a single `direct` or `discoverable` tool exposure benchmark run ([D-2410]).
final class ExposureBenchmarkMetrics {
  const ExposureBenchmarkMetrics({
    required this.mode,
    required this.taskSucceeded,
    required this.reactSteps,
    required this.segment0EstimatedTokens,
    required this.promptTokens,
    required this.completionTokens,
    required this.cachedTokens,
    required this.avgCacheHitRate,
    required this.syscallTotal,
    required this.invalidArgsCount,
    required this.invalidArgsRate,
    required this.serviceDescribeCalls,
    required this.serviceCallCalls,
    required this.legacyAliasCalls,
  });

  final String mode;
  final bool taskSucceeded;
  final int reactSteps;
  final int segment0EstimatedTokens;
  final int promptTokens;
  final int completionTokens;
  final int cachedTokens;
  final double? avgCacheHitRate;
  final int syscallTotal;
  final int invalidArgsCount;
  final double invalidArgsRate;
  final int serviceDescribeCalls;
  final int serviceCallCalls;
  final int legacyAliasCalls;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'mode': mode,
        'taskSucceeded': taskSucceeded,
        'reactSteps': reactSteps,
        'segment0EstimatedTokens': segment0EstimatedTokens,
        'promptTokens': promptTokens,
        'completionTokens': completionTokens,
        'cachedTokens': cachedTokens,
        'avgCacheHitRate': avgCacheHitRate,
        'syscallTotal': syscallTotal,
        'invalidArgsCount': invalidArgsCount,
        'invalidArgsRate': invalidArgsRate,
        'serviceDescribeCalls': serviceDescribeCalls,
        'serviceCallCalls': serviceCallCalls,
        'legacyAliasCalls': legacyAliasCalls,
      };
}

/// Delta comparison between `direct` and `discoverable` benchmark runs ([D-2410]).
final class ExposureBenchmarkComparison {
  const ExposureBenchmarkComparison({
    required this.direct,
    required this.discoverable,
    required this.stepDelta,
    required this.segment0TokenDelta,
    required this.cacheHitRateDelta,
    required this.invalidArgsRateDelta,
  });

  final ExposureBenchmarkMetrics direct;
  final ExposureBenchmarkMetrics discoverable;

  /// `discoverable.reactSteps - direct.reactSteps`.
  final int stepDelta;

  /// `discoverable.segment0EstimatedTokens - direct.segment0EstimatedTokens`.
  final int segment0TokenDelta;

  /// `discoverable.avgCacheHitRate - direct.avgCacheHitRate`, or `null` if either is `null`.
  final double? cacheHitRateDelta;

  /// `discoverable.invalidArgsRate - direct.invalidArgsRate`.
  final double invalidArgsRateDelta;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'direct': direct.toJson(),
        'discoverable': discoverable.toJson(),
        'stepDelta': stepDelta,
        'segment0TokenDelta': segment0TokenDelta,
        'cacheHitRateDelta': cacheHitRateDelta,
        'invalidArgsRateDelta': invalidArgsRateDelta,
      };
}

/// Deterministic pure-Dart analyzer comparing `direct` vs `discoverable` Ring 1 tool exposure ([D-2410]).
final class ExposureBenchmarkAnalyzer {
  const ExposureBenchmarkAnalyzer();

  /// Analyzes `llm_io.jsonl` and `syscalls.jsonl` lines for a single benchmark run.
  ///
  /// Blank or malformed lines are skipped without throwing. All rate calculations
  /// are division-by-zero safe.
  ExposureBenchmarkMetrics analyzeJsonLines({
    required Iterable<String> llmIoLines,
    required Iterable<String> syscallLines,
    required String mode,
    required int segment0EstimatedTokens,
    required bool taskSucceeded,
  }) {
    if (mode != 'direct' && mode != 'discoverable') {
      throw ArgumentError.value(
        mode,
        'mode',
        'Benchmark mode must be "direct" or "discoverable".',
      );
    }

    var reactSteps = 0;
    var promptTokens = 0;
    var completionTokens = 0;
    var cachedTokens = 0;
    var cacheHitRateSum = 0.0;
    var cacheHitRateSamples = 0;

    for (final line in llmIoLines) {
      final record = _tryDecodeObject(line);
      if (record == null) {
        continue;
      }
      reactSteps += 1;
      promptTokens += _asInt(record['promptTokens']) ?? 0;
      completionTokens += _asInt(record['completionTokens']) ?? 0;
      cachedTokens += _asInt(record['cachedTokens']) ?? 0;
      final hitRate = _asFiniteDouble(record['cacheHitRate']);
      if (hitRate != null) {
        cacheHitRateSum += hitRate;
        cacheHitRateSamples += 1;
      }
    }

    var syscallTotal = 0;
    var invalidArgsCount = 0;
    var serviceDescribeCalls = 0;
    var serviceCallCalls = 0;
    var legacyAliasCalls = 0;

    for (final line in syscallLines) {
      final record = _tryDecodeObject(line);
      if (record == null) {
        continue;
      }
      syscallTotal += 1;
      final errorCode = _asNonEmptyString(record['errorCode']);
      final errorReason = _asNonEmptyString(record['errorReason']);
      if (errorCode == 'INVALID_ARGS' || errorReason == 'INVALID_ARGS') {
        invalidArgsCount += 1;
      }
      final syscallName = _asNonEmptyString(record['syscallName']);
      if (syscallName == 'sys_service_describe') {
        serviceDescribeCalls += 1;
      } else if (syscallName == 'sys_service_call') {
        serviceCallCalls += 1;
      }
      if (record['invokedViaAlias'] == true) {
        legacyAliasCalls += 1;
      }
    }

    final avgCacheHitRate = cacheHitRateSamples == 0
        ? null
        : cacheHitRateSum / cacheHitRateSamples;
    final invalidArgsRate =
        syscallTotal == 0 ? 0.0 : invalidArgsCount / syscallTotal;

    return ExposureBenchmarkMetrics(
      mode: mode,
      taskSucceeded: taskSucceeded,
      reactSteps: reactSteps,
      segment0EstimatedTokens: segment0EstimatedTokens,
      promptTokens: promptTokens,
      completionTokens: completionTokens,
      cachedTokens: cachedTokens,
      avgCacheHitRate: avgCacheHitRate,
      syscallTotal: syscallTotal,
      invalidArgsCount: invalidArgsCount,
      invalidArgsRate: invalidArgsRate,
      serviceDescribeCalls: serviceDescribeCalls,
      serviceCallCalls: serviceCallCalls,
      legacyAliasCalls: legacyAliasCalls,
    );
  }

  /// Computes deltas between [direct] and [discoverable] metrics.
  ExposureBenchmarkComparison compare({
    required ExposureBenchmarkMetrics direct,
    required ExposureBenchmarkMetrics discoverable,
  }) {
    final directHit = direct.avgCacheHitRate;
    final discHit = discoverable.avgCacheHitRate;
    return ExposureBenchmarkComparison(
      direct: direct,
      discoverable: discoverable,
      stepDelta: discoverable.reactSteps - direct.reactSteps,
      segment0TokenDelta:
          discoverable.segment0EstimatedTokens - direct.segment0EstimatedTokens,
      cacheHitRateDelta:
          (directHit != null && discHit != null) ? discHit - directHit : null,
      invalidArgsRateDelta:
          discoverable.invalidArgsRate - direct.invalidArgsRate,
    );
  }
}

Map<String, dynamic>? _tryDecodeObject(String line) {
  final trimmed = line.trim();
  if (trimmed.isEmpty) {
    return null;
  }
  try {
    final decoded = jsonDecode(trimmed);
    return decoded is Map<String, dynamic> ? decoded : null;
  } on FormatException {
    return null;
  }
}

String? _asNonEmptyString(Object? value) =>
    value is String && value.isNotEmpty ? value : null;

int? _asInt(Object? value) {
  if (value is int) {
    return value;
  }
  if (value is double && value.isFinite) {
    return value.toInt();
  }
  return null;
}

double? _asFiniteDouble(Object? value) {
  if (value is num) {
    final d = value.toDouble();
    return d.isFinite ? d : null;
  }
  return null;
}
