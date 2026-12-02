/// Pure-Dart wire validator and normalizer for `reasoningEffort` tokens ([D-1002], [D-1012], [D-1317]).
///
/// Strictly uses only Dart standard library primitives:
/// - ZERO external package or engine imports (`E3-1`, `E3-4`).
/// - ZERO `stdout` references (`E3-3`).
library;

/// Reserved wire token representing an explicit reset / clear to unspecified.
const String wireReasoningEffortDefaultToken = 'default';

/// Ordered provider-agnostic reasoning effort levels matching `[D-1002]`.
const List<String> wireReasoningEffortLevels = <String>[
  'off',
  'minimal',
  'low',
  'medium',
  'high',
  'xhigh',
  'max',
];

/// Allowed wire tokens for `reasoningEffort` inputs (`default` plus 7 ordered levels).
const Set<String> wireReasoningEffortAllowedTokens = <String>{
  wireReasoningEffortDefaultToken,
  'off',
  'minimal',
  'low',
  'medium',
  'high',
  'xhigh',
  'max',
};

/// Returns `true` if [raw] trims and lowercases to a valid wire reasoning effort token.
bool isValidWireReasoningEffort(String? raw) {
  if (raw == null) {
    return false;
  }
  return wireReasoningEffortAllowedTokens.contains(raw.trim().toLowerCase());
}

/// Validates and normalizes an optional wire reasoning effort token.
///
/// Returns `null` if [raw] is `null` or whitespace-only.
/// Returns the normalized lowercase token (`'default'` or `'off'..'max'`) when valid.
/// Throws [FormatException] for any unknown token.
String? normalizeWireReasoningEffort(String? raw) {
  if (raw == null) {
    return null;
  }
  final normalized = raw.trim().toLowerCase();
  if (normalized.isEmpty) {
    return null;
  }
  if (!wireReasoningEffortAllowedTokens.contains(normalized)) {
    throw FormatException(
      'Invalid reasoning effort "$raw". '
      'Expected one of: default, off, minimal, low, medium, high, xhigh, max.',
    );
  }
  return normalized;
}

/// Validates and normalizes a required wire reasoning effort value.
///
/// Throws [FormatException] if [raw] is not a non-empty valid token string.
String requireValidWireReasoningEffort(Object? raw) {
  if (raw is! String) {
    throw const FormatException(
      'Reasoning effort must be a string '
      '(default|off|minimal|low|medium|high|xhigh|max).',
    );
  }
  final normalized = raw.trim().toLowerCase();
  if (!wireReasoningEffortAllowedTokens.contains(normalized)) {
    throw FormatException(
      'Invalid reasoning effort "$raw". '
      'Expected one of: default, off, minimal, low, medium, high, xhigh, max.',
    );
  }
  return normalized;
}
