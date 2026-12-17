import 'package:agent_kernel/agent_kernel.dart';
import 'package:meta/meta.dart';

/// Card-scoped execution budget limits and cumulative consumption ([D-902], [D-908]).
@immutable
class CardBudget {
  const CardBudget({
    this.maxTotalTokens,
    this.maxUncachedPromptTokens,
    this.maxCostMicroUsd,
    this.consumedTotalTokens = 0,
    this.consumedUncachedPromptTokens = 0,
    this.consumedCostMicroUsd = 0,
  });

  final int? maxTotalTokens;
  final int? maxUncachedPromptTokens;
  final int? maxCostMicroUsd;
  final int consumedTotalTokens;
  final int consumedUncachedPromptTokens;
  final int consumedCostMicroUsd;

  /// Remaining total token budget, or `null` if unlimited.
  int? get remainingTotalTokens =>
      maxTotalTokens == null ? null : maxTotalTokens! - consumedTotalTokens;

  /// Remaining uncached prompt token budget, or `null` if unlimited.
  int? get remainingUncachedPromptTokens => maxUncachedPromptTokens == null
      ? null
      : maxUncachedPromptTokens! - consumedUncachedPromptTokens;

  /// Remaining cost budget in micro-USD, or `null` if unlimited.
  int? get remainingCostMicroUsd =>
      maxCostMicroUsd == null ? null : maxCostMicroUsd! - consumedCostMicroUsd;

  /// Validates that all non-null limits are strictly positive (`> 0`) and
  /// all consumed counters are non-negative (`>= 0`).
  SyscallError? validate() {
    if (maxTotalTokens != null && maxTotalTokens! <= 0) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_CARD_BUDGET',
        message:
            'CardBudget.maxTotalTokens must be > 0 (got $maxTotalTokens).',
        recoverable: true,
      );
    }
    if (maxUncachedPromptTokens != null && maxUncachedPromptTokens! <= 0) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_CARD_BUDGET',
        message:
            'CardBudget.maxUncachedPromptTokens must be > 0 (got $maxUncachedPromptTokens).',
        recoverable: true,
      );
    }
    if (maxCostMicroUsd != null && maxCostMicroUsd! <= 0) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_CARD_BUDGET',
        message:
            'CardBudget.maxCostMicroUsd must be > 0 (got $maxCostMicroUsd).',
        recoverable: true,
      );
    }
    if (consumedTotalTokens < 0 ||
        consumedUncachedPromptTokens < 0 ||
        consumedCostMicroUsd < 0) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_CARD_BUDGET',
        message:
            'CardBudget consumed counters must be non-negative (total=$consumedTotalTokens, uncached=$consumedUncachedPromptTokens, cost=$consumedCostMicroUsd).',
        recoverable: true,
      );
    }
    return null;
  }

  /// Checks whether any configured budget ceiling has been reached or exceeded ([D-908]).
  SyscallError? checkExceeded() {
    if (maxTotalTokens != null && consumedTotalTokens >= maxTotalTokens!) {
      return SyscallError(
        code: SyscallErrorCode.edquot,
        reason: 'TOKEN_QUOTA_EXCEEDED',
        message:
            'Card total token budget exceeded ($consumedTotalTokens/$maxTotalTokens).',
        recoverable: false,
        details: <String, dynamic>{
          'consumedTotalTokens': consumedTotalTokens,
          'maxTotalTokens': maxTotalTokens,
        },
      );
    }
    if (maxUncachedPromptTokens != null &&
        consumedUncachedPromptTokens >= maxUncachedPromptTokens!) {
      return SyscallError(
        code: SyscallErrorCode.edquot,
        reason: 'UNCACHED_TOKEN_QUOTA_EXCEEDED',
        message:
            'Card uncached prompt token budget exceeded ($consumedUncachedPromptTokens/$maxUncachedPromptTokens).',
        recoverable: false,
        details: <String, dynamic>{
          'consumedUncachedPromptTokens': consumedUncachedPromptTokens,
          'maxUncachedPromptTokens': maxUncachedPromptTokens,
        },
      );
    }
    if (maxCostMicroUsd != null && consumedCostMicroUsd >= maxCostMicroUsd!) {
      return SyscallError(
        code: SyscallErrorCode.edquot,
        reason: 'COST_QUOTA_EXCEEDED',
        message:
            'Card cost budget exceeded ($consumedCostMicroUsd/$maxCostMicroUsd micro-USD).',
        recoverable: false,
        details: <String, dynamic>{
          'consumedCostMicroUsd': consumedCostMicroUsd,
          'maxCostMicroUsd': maxCostMicroUsd,
        },
      );
    }
    return null;
  }

  /// Whether any configured ceiling has been reached or exceeded.
  bool get isExceeded => checkExceeded() != null;

  /// Returns an immutable copy with non-negative usage deltas accumulated.
  CardBudget addUsage({
    int totalTokens = 0,
    int uncachedPromptTokens = 0,
    int costMicroUsd = 0,
  }) {
    final safeTotal = totalTokens > 0 ? totalTokens : 0;
    final safeUncached = uncachedPromptTokens > 0 ? uncachedPromptTokens : 0;
    final safeCost = costMicroUsd > 0 ? costMicroUsd : 0;
    return CardBudget(
      maxTotalTokens: maxTotalTokens,
      maxUncachedPromptTokens: maxUncachedPromptTokens,
      maxCostMicroUsd: maxCostMicroUsd,
      consumedTotalTokens: consumedTotalTokens + safeTotal,
      consumedUncachedPromptTokens:
          consumedUncachedPromptTokens + safeUncached,
      consumedCostMicroUsd: consumedCostMicroUsd + safeCost,
    );
  }

  /// Returns a copy with selectively replaced limits or consumed values.
  CardBudget copyWith({
    int? maxTotalTokens,
    bool clearMaxTotalTokens = false,
    int? maxUncachedPromptTokens,
    bool clearMaxUncachedPromptTokens = false,
    int? maxCostMicroUsd,
    bool clearMaxCostMicroUsd = false,
    int? consumedTotalTokens,
    int? consumedUncachedPromptTokens,
    int? consumedCostMicroUsd,
  }) {
    return CardBudget(
      maxTotalTokens:
          clearMaxTotalTokens ? null : (maxTotalTokens ?? this.maxTotalTokens),
      maxUncachedPromptTokens: clearMaxUncachedPromptTokens
          ? null
          : (maxUncachedPromptTokens ?? this.maxUncachedPromptTokens),
      maxCostMicroUsd: clearMaxCostMicroUsd
          ? null
          : (maxCostMicroUsd ?? this.maxCostMicroUsd),
      consumedTotalTokens: consumedTotalTokens ?? this.consumedTotalTokens,
      consumedUncachedPromptTokens:
          consumedUncachedPromptTokens ?? this.consumedUncachedPromptTokens,
      consumedCostMicroUsd: consumedCostMicroUsd ?? this.consumedCostMicroUsd,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'maxTotalTokens': maxTotalTokens,
      'maxUncachedPromptTokens': maxUncachedPromptTokens,
      'maxCostMicroUsd': maxCostMicroUsd,
      'consumedTotalTokens': consumedTotalTokens,
      'consumedUncachedPromptTokens': consumedUncachedPromptTokens,
      'consumedCostMicroUsd': consumedCostMicroUsd,
    };
  }

  factory CardBudget.fromJson(Map<String, dynamic> json) {
    final reader = JsonMapReader(json);

    int? readNullableExactInt(String key) {
      final raw = reader.raw[key];
      if (raw == null) {
        return null;
      }
      if (raw is int) {
        return raw;
      }
      if (raw is num && raw == raw.toInt()) {
        return raw.toInt();
      }
      throw FormatException('CardBudget.$key must be an integer or null.');
    }

    int readExactIntOrZero(String key) {
      final raw = reader.raw[key];
      if (raw == null) {
        return 0;
      }
      if (raw is int) {
        return raw;
      }
      if (raw is num && raw == raw.toInt()) {
        return raw.toInt();
      }
      throw FormatException('CardBudget.$key must be an integer.');
    }

    return CardBudget(
      maxTotalTokens: readNullableExactInt('maxTotalTokens'),
      maxUncachedPromptTokens: readNullableExactInt('maxUncachedPromptTokens'),
      maxCostMicroUsd: readNullableExactInt('maxCostMicroUsd'),
      consumedTotalTokens: readExactIntOrZero('consumedTotalTokens'),
      consumedUncachedPromptTokens: readExactIntOrZero(
        'consumedUncachedPromptTokens',
      ),
      consumedCostMicroUsd: readExactIntOrZero('consumedCostMicroUsd'),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is CardBudget &&
        other.maxTotalTokens == maxTotalTokens &&
        other.maxUncachedPromptTokens == maxUncachedPromptTokens &&
        other.maxCostMicroUsd == maxCostMicroUsd &&
        other.consumedTotalTokens == consumedTotalTokens &&
        other.consumedUncachedPromptTokens == consumedUncachedPromptTokens &&
        other.consumedCostMicroUsd == consumedCostMicroUsd;
  }

  @override
  int get hashCode => Object.hash(
        maxTotalTokens,
        maxUncachedPromptTokens,
        maxCostMicroUsd,
        consumedTotalTokens,
        consumedUncachedPromptTokens,
        consumedCostMicroUsd,
      );
}
