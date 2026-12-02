import 'package:agent_wire/agent_wire.dart'
    show wireReasoningEffortDefaultToken, wireReasoningEffortLevels;

import 'syscall_error.dart';

/// Provider-agnostic reasoning effort scale ordered from [off] (0) to [max] (6) ([D-1002]).
enum ReasoningEffort {
  off(0, 'off'),
  minimal(1, 'minimal'),
  low(2, 'low'),
  medium(3, 'medium'),
  high(4, 'high'),
  xhigh(5, 'xhigh'),
  max(6, 'max');

  const ReasoningEffort(this.rank, this.wireValue);

  /// Total order rank from 0 ([off]) to 6 ([max]).
  final int rank;

  /// Canonical wire / JSON / CLI / ACP string within FM Agent OS.
  final String wireValue;

  /// Reserved token representing an explicit reset / clear to unspecified.
  static const String defaultToken = wireReasoningEffortDefaultToken;

  /// Canonical wire values of all 7 levels in ascending order.
  static const List<String> allowedWireValues = wireReasoningEffortLevels;

  /// Wire representation for OpenAI / OpenRouter / OpenAI-Compat (`off` -> `"none"`).
  String get openAiWireValue =>
      this == ReasoningEffort.off ? 'none' : wireValue;

  /// Ordinal distance `|rank - other.rank|` between two effort levels.
  int distanceTo(ReasoningEffort other) => (rank - other.rank).abs();

  /// Parses [raw] (trimmed, case-insensitive) into a [ReasoningEffort], or returns `null`
  /// for `null`, empty strings, `"default"`, `"none"`, or any unknown token.
  static ReasoningEffort? tryParse(String? raw) {
    if (raw == null) {
      return null;
    }
    final normalized = raw.trim().toLowerCase();
    for (final value in ReasoningEffort.values) {
      if (value.wireValue == normalized) {
        return value;
      }
    }
    return null;
  }

  /// Parses an optional raw input distinguishing omitted (`null` / `""`),
  /// explicit `"default"`, and a concrete [ReasoningEffort] value ([D-1002]).
  ///
  /// Non-string values or unrecognized tokens fail closed with
  /// `SyscallErrorCode.einval` (`INVALID_REASONING_EFFORT`).
  static SyscallResult<ReasoningEffortParseResult> parseOptional(
    Object? raw, {
    String fieldName = 'reasoningEffort',
  }) {
    if (raw == null) {
      return const SyscallResult<ReasoningEffortParseResult>.success(
        ReasoningEffortParseResult.omitted(),
      );
    }
    if (raw is! String) {
      return SyscallResult<ReasoningEffortParseResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_REASONING_EFFORT',
          message:
              '$fieldName must be a string or null (got ${raw.runtimeType}).',
          recoverable: true,
          hint:
              'Use one of: off, minimal, low, medium, high, xhigh, max, default.',
        ),
      );
    }

    final normalized = raw.trim().toLowerCase();
    if (normalized.isEmpty) {
      return const SyscallResult<ReasoningEffortParseResult>.success(
        ReasoningEffortParseResult.omitted(),
      );
    }
    if (normalized == defaultToken) {
      return const SyscallResult<ReasoningEffortParseResult>.success(
        ReasoningEffortParseResult.explicitDefault(),
      );
    }

    final parsed = tryParse(normalized);
    if (parsed != null) {
      return SyscallResult<ReasoningEffortParseResult>.success(
        ReasoningEffortParseResult.value(parsed),
      );
    }

    return SyscallResult<ReasoningEffortParseResult>.failure(
      SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_REASONING_EFFORT',
        message: 'Invalid $fieldName "$raw".',
        recoverable: true,
        hint:
            'Use one of: off, minimal, low, medium, high, xhigh, max, default.',
      ),
    );
  }

  /// Strict wrapper around [parseOptional] returning the resolved [ReasoningEffort?] directly.
  ///
  /// When [allowDefault] is `false`, an explicit `"default"` token is rejected with
  /// `SyscallErrorCode.einval` (`INVALID_REASONING_EFFORT`).
  static SyscallResult<ReasoningEffort?> parseStrict(
    Object? raw, {
    String fieldName = 'reasoningEffort',
    bool allowDefault = true,
  }) {
    final parsed = parseOptional(raw, fieldName: fieldName);
    if (parsed.isFailure) {
      return SyscallResult<ReasoningEffort?>.failure(parsed.error!);
    }
    final result = parsed.value!;
    if (!allowDefault && result.isExplicitDefault) {
      return SyscallResult<ReasoningEffort?>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_REASONING_EFFORT',
          message: '$fieldName does not allow "$defaultToken".',
          recoverable: true,
          hint: 'Use one of: off, minimal, low, medium, high, xhigh, max.',
        ),
      );
    }
    return SyscallResult<ReasoningEffort?>.success(result.effort);
  }

  /// Deterministically shifts this effort level to the nearest candidate in [supported] ([D-1002], B-02).
  ///
  /// Minimizes `|candidate.rank - rank|`. Ties are deterministically broken toward
  /// the lower rank (`candidate.rank < best.rank`) to avoid unexpected latency/cost spikes.
  /// Throws [ArgumentError] when [supported] is empty.
  ReasoningEffortShiftResult shiftToNearest(
    Iterable<ReasoningEffort> supported,
  ) {
    ReasoningEffort? best;
    var bestDistance = 0;
    for (final candidate in supported) {
      final distance = distanceTo(candidate);
      if (best == null ||
          distance < bestDistance ||
          (distance == bestDistance && candidate.rank < best.rank)) {
        best = candidate;
        bestDistance = distance;
      }
    }
    if (best == null) {
      throw ArgumentError.value(
        supported,
        'supported',
        'Supported ReasoningEffort set must not be empty.',
      );
    }
    return ReasoningEffortShiftResult(
      requested: this,
      effective: best,
    );
  }
}

/// Classification of an optional [ReasoningEffort] input ([D-1002]).
enum ReasoningEffortParseKind {
  /// Input was `null` or empty/whitespace-only string.
  omitted,

  /// Input was `"default"` (after trim and lowercase normalization).
  explicitDefault,

  /// Input was one of the 7 concrete [ReasoningEffort] levels (`off`..`max`).
  value,
}

/// Result of [ReasoningEffort.parseOptional] distinguishing omitted vs explicit `"default"` ([D-1002]).
final class ReasoningEffortParseResult {
  const ReasoningEffortParseResult._({required this.kind, this.effort});

  const ReasoningEffortParseResult.omitted()
      : this._(kind: ReasoningEffortParseKind.omitted);

  const ReasoningEffortParseResult.explicitDefault()
      : this._(kind: ReasoningEffortParseKind.explicitDefault);

  const ReasoningEffortParseResult.value(ReasoningEffort effort)
      : this._(kind: ReasoningEffortParseKind.value, effort: effort);

  final ReasoningEffortParseKind kind;
  final ReasoningEffort? effort;

  bool get isOmitted => kind == ReasoningEffortParseKind.omitted;
  bool get isExplicitDefault =>
      kind == ReasoningEffortParseKind.explicitDefault;

  @override
  bool operator ==(Object other) {
    return other is ReasoningEffortParseResult &&
        other.kind == kind &&
        other.effort == effort;
  }

  @override
  int get hashCode => Object.hash(kind, effort);

  @override
  String toString() => 'ReasoningEffortParseResult(kind: $kind, effort: $effort)';
}

/// Result of [ReasoningEffort.shiftToNearest] recording both requested and effective levels ([D-1002]).
final class ReasoningEffortShiftResult {
  const ReasoningEffortShiftResult({
    required this.requested,
    required this.effective,
  });

  final ReasoningEffort requested;
  final ReasoningEffort effective;

  /// Whether [effective] differs from [requested].
  bool get shifted => requested != effective;

  @override
  bool operator ==(Object other) {
    return other is ReasoningEffortShiftResult &&
        other.requested == requested &&
        other.effective == effective;
  }

  @override
  int get hashCode => Object.hash(requested, effective);

  @override
  String toString() =>
      'ReasoningEffortShiftResult(requested: ${requested.wireValue}, effective: ${effective.wireValue}, shifted: $shifted)';
}
