import 'syscall_error.dart';

/// Resolves an enum or value from [values] matching its wire token [raw] ([D-1314]).
///
/// Returns `null` when [raw] is `null`, blank, or does not match any element's wire value.
T? tryParseEnumByWire<T>(
  Iterable<T> values,
  String? raw,
  String Function(T value) wireOf, {
  bool caseSensitive = false,
}) {
  if (raw == null) {
    return null;
  }
  final needle = raw.trim();
  if (needle.isEmpty) {
    return null;
  }
  if (caseSensitive) {
    for (final value in values) {
      if (wireOf(value) == needle) {
        return value;
      }
    }
    return null;
  }
  final lowerNeedle = needle.toLowerCase();
  for (final value in values) {
    if (wireOf(value).toLowerCase() == lowerNeedle) {
      return value;
    }
  }
  return null;
}

/// Resolves an enum or value from [values] by wire token [raw], returning [fallback] or throwing [FormatException] ([D-1314]).
T parseEnumByWire<T>(
  Iterable<T> values,
  String? raw,
  String Function(T value) wireOf, {
  T? fallback,
  bool caseSensitive = false,
  String? fieldName,
}) {
  final parsed = tryParseEnumByWire<T>(
    values,
    raw,
    wireOf,
    caseSensitive: caseSensitive,
  );
  if (parsed != null) {
    return parsed;
  }
  if (fallback != null) {
    return fallback;
  }
  final label = fieldName ?? '$T';
  throw FormatException('Unknown $label "$raw".');
}

/// Lightweight validation exception thrown by [SyscallArgsReader] and converted to `SyscallErrorCode.einval` ([D-1314]).
class SyscallArgValidationException implements Exception {
  const SyscallArgValidationException(this.error);

  final SyscallError error;

  @override
  String toString() =>
      'SyscallArgValidationException(${error.code.codeName}:${error.reason}: ${error.message})';
}

/// Type-safe argument reader for Ring 0/1/2 syscall `validateArgs` and `handler` implementations ([D-1314]).
///
/// Throws [SyscallArgValidationException] carrying `SyscallErrorCode.einval` on type mismatch,
/// missing required fields, or out-of-range numeric values.
class SyscallArgsReader {
  const SyscallArgsReader(this.raw);

  final Map<String, dynamic> raw;

  /// Runs [validateFn] and returns the resulting [SyscallError], or `null` when valid.
  static SyscallError? validate(
    Map<String, dynamic> args,
    void Function(SyscallArgsReader reader) validateFn,
  ) {
    try {
      validateFn(SyscallArgsReader(args));
      return null;
    } on SyscallArgValidationException catch (e) {
      return e.error;
    }
  }

  /// Runs an async syscall [handlerFn] and converts [SyscallArgValidationException] to `SyscallResult.failure`.
  static Future<SyscallResult<T>> runHandler<T>(
    Map<String, dynamic> args,
    Future<SyscallResult<T>> Function(SyscallArgsReader reader) handlerFn,
  ) async {
    try {
      return await handlerFn(SyscallArgsReader(args));
    } on SyscallArgValidationException catch (e) {
      return SyscallResult<T>.failure(e.error);
    }
  }

  /// Runs a synchronous [fn] and converts [SyscallArgValidationException] to `SyscallResult.failure`.
  static SyscallResult<T> runSync<T>(
    Map<String, dynamic> args,
    SyscallResult<T> Function(SyscallArgsReader reader) fn,
  ) {
    try {
      return fn(SyscallArgsReader(args));
    } on SyscallArgValidationException catch (e) {
      return SyscallResult<T>.failure(e.error);
    }
  }

  bool containsKey(String key) => raw.containsKey(key);

  Never _fail(String message, {String? reason, String? hint}) {
    throw SyscallArgValidationException(
      SyscallError(
        code: SyscallErrorCode.einval,
        reason: reason ?? 'INVALID_ARGS',
        message: message,
        recoverable: true,
        hint: hint,
      ),
    );
  }

  /// Reads a required string field [key].
  String requireString(
    String key, {
    bool trim = true,
    bool allowEmpty = false,
    String? reason,
    String? message,
    String? hint,
  }) {
    final value = raw[key];
    if (value is! String) {
      _fail(
        message ??
            (allowEmpty
                ? 'Field "$key" must be a string.'
                : 'Field "$key" must be a non-empty string.'),
        reason: reason,
        hint: hint,
      );
    }
    final result = trim ? value.trim() : value;
    if (!allowEmpty && result.isEmpty) {
      _fail(
        message ?? 'Field "$key" must be a non-empty string.',
        reason: reason,
        hint: hint,
      );
    }
    return result;
  }

  /// Reads an optional string field [key]; returns `null` when absent or `null`.
  String? optionalString(
    String key, {
    bool trim = true,
    bool emptyAsNull = false,
    String? reason,
    String? message,
    String? hint,
  }) {
    if (!raw.containsKey(key) || raw[key] == null) {
      return null;
    }
    final value = raw[key];
    if (value is! String) {
      _fail(
        message ?? 'Field "$key" must be a string when provided.',
        reason: reason,
        hint: hint,
      );
    }
    final result = trim ? value.trim() : value;
    if (emptyAsNull && result.isEmpty) {
      return null;
    }
    return result;
  }

  /// Reads a required integer field [key] with optional inclusive [min] / [max] bounds.
  int requireInt(
    String key, {
    int? min,
    int? max,
    String? reason,
    String? message,
    String? hint,
  }) {
    final value = raw[key];
    if (value is! int) {
      _fail(
        message ?? 'Field "$key" must be an integer.',
        reason: reason,
        hint: hint,
      );
    }
    if (min != null && value < min) {
      _fail(
        message ?? 'Field "$key" must be >= $min (got $value).',
        reason: reason,
        hint: hint,
      );
    }
    if (max != null && value > max) {
      _fail(
        message ?? 'Field "$key" must be <= $max (got $value).',
        reason: reason,
        hint: hint,
      );
    }
    return value;
  }

  /// Reads an optional integer field [key] with optional inclusive [min] / [max] bounds.
  int? optionalInt(
    String key, {
    int? min,
    int? max,
    int? defaultValue,
    String? reason,
    String? message,
    String? hint,
  }) {
    if (!raw.containsKey(key) || raw[key] == null) {
      return defaultValue;
    }
    return requireInt(
      key,
      min: min,
      max: max,
      reason: reason,
      message: message,
      hint: hint,
    );
  }

  /// Reads a required boolean field [key].
  bool requireBool(
    String key, {
    String? reason,
    String? message,
    String? hint,
  }) {
    final value = raw[key];
    if (value is! bool) {
      _fail(
        message ?? 'Field "$key" must be a boolean.',
        reason: reason,
        hint: hint,
      );
    }
    return value;
  }

  /// Reads an optional boolean field [key], defaulting to [defaultValue] when absent or `null`.
  bool optionalBool(
    String key, {
    bool defaultValue = false,
    String? reason,
    String? message,
    String? hint,
  }) {
    if (!raw.containsKey(key) || raw[key] == null) {
      return defaultValue;
    }
    final value = raw[key];
    if (value is! bool) {
      _fail(
        message ?? 'Field "$key" must be a boolean when provided.',
        reason: reason,
        hint: hint,
      );
    }
    return value;
  }

  /// Reads an optional list of strings for [key]; returns `null` when absent or `null`.
  List<String>? optionalStringList(
    String key, {
    bool trimItems = false,
    bool allowEmptyItems = true,
    String? reason,
    String? message,
    String? hint,
  }) {
    if (!raw.containsKey(key) || raw[key] == null) {
      return null;
    }
    final value = raw[key];
    if (value is! List) {
      _fail(
        message ?? 'Field "$key" must be a list of strings when provided.',
        reason: reason,
        hint: hint,
      );
    }
    final result = <String>[];
    for (var i = 0; i < value.length; i++) {
      final item = value[i];
      if (item is! String) {
        _fail(
          message ?? 'Field "$key[$i]" must be a string.',
          reason: reason,
          hint: hint,
        );
      }
      final normalized = trimItems ? item.trim() : item;
      if (!allowEmptyItems && normalized.isEmpty) {
        _fail(
          message ?? 'Field "$key[$i]" must not be empty.',
          reason: reason,
          hint: hint,
        );
      }
      result.add(normalized);
    }
    return List<String>.unmodifiable(result);
  }

  /// Reads a required list of strings for [key].
  List<String> requireStringList(
    String key, {
    bool allowEmpty = false,
    bool trimItems = false,
    bool allowEmptyItems = true,
    String? reason,
    String? message,
    String? hint,
  }) {
    final list = optionalStringList(
      key,
      trimItems: trimItems,
      allowEmptyItems: allowEmptyItems,
      reason: reason,
      message: message,
      hint: hint,
    );
    if (list == null) {
      _fail(
        message ?? 'Field "$key" must be a list of strings.',
        reason: reason,
        hint: hint,
      );
    }
    if (!allowEmpty && list.isEmpty) {
      _fail(
        message ?? 'Field "$key" must be a non-empty list of strings.',
        reason: reason,
        hint: hint,
      );
    }
    return list;
  }

  /// Reads an optional JSON object map for [key]; returns `null` when absent or `null`.
  Map<String, dynamic>? optionalMap(
    String key, {
    String? reason,
    String? message,
    String? hint,
  }) {
    if (!raw.containsKey(key) || raw[key] == null) {
      return null;
    }
    final value = raw[key];
    if (value is! Map) {
      _fail(
        message ?? 'Field "$key" must be a JSON object when provided.',
        reason: reason,
        hint: hint,
      );
    }
    return value.map<String, dynamic>(
      (Object? k, Object? v) => MapEntry<String, dynamic>(k.toString(), v),
    );
  }

  /// Reads a required JSON object map for [key].
  Map<String, dynamic> requireMap(
    String key, {
    String? reason,
    String? message,
    String? hint,
  }) {
    final map = optionalMap(
      key,
      reason: reason,
      message: message,
      hint: hint,
    );
    if (map == null) {
      _fail(
        message ?? 'Field "$key" must be a JSON object.',
        reason: reason,
        hint: hint,
      );
    }
    return map;
  }

  /// Reads a required enum field [key] matched against [values] using [wireOf].
  T requireEnum<T extends Enum>(
    String key,
    Iterable<T> values,
    String Function(T value) wireOf, {
    bool caseSensitive = false,
    String? reason,
    String? message,
    String? hint,
  }) {
    final rawStr = requireString(
      key,
      trim: true,
      allowEmpty: false,
      reason: reason,
      message: message,
      hint: hint,
    );
    final parsed = tryParseEnumByWire<T>(
      values,
      rawStr,
      wireOf,
      caseSensitive: caseSensitive,
    );
    if (parsed == null) {
      final allowed = values.map(wireOf).join(', ');
      _fail(
        message ?? 'Field "$key" must be one of [$allowed] (got "$rawStr").',
        reason: reason,
        hint: hint,
      );
    }
    return parsed;
  }

  /// Reads an optional enum field [key], returning [defaultValue] when absent or `null`.
  T? optionalEnum<T extends Enum>(
    String key,
    Iterable<T> values,
    String Function(T value) wireOf, {
    T? defaultValue,
    bool caseSensitive = false,
    String? reason,
    String? message,
    String? hint,
  }) {
    if (!raw.containsKey(key) || raw[key] == null) {
      return defaultValue;
    }
    return requireEnum<T>(
      key,
      values,
      wireOf,
      caseSensitive: caseSensitive,
      reason: reason,
      message: message,
      hint: hint,
    );
  }
}

/// Safe type-checked reader for persisted JSON and configuration maps ([D-1314]).
class JsonMapReader {
  const JsonMapReader(this.raw);

  final Map<dynamic, dynamic> raw;

  bool containsKey(String key) => raw.containsKey(key);

  /// Reads a required string field [key], throwing [FormatException] if missing or wrong type.
  String requireString(
    String key, {
    bool trim = false,
    bool allowEmpty = true,
  }) {
    final value = raw[key];
    if (value is! String) {
      throw FormatException('JSON field "$key" must be a string.');
    }
    final result = trim ? value.trim() : value;
    if (!allowEmpty && result.isEmpty) {
      throw FormatException('JSON field "$key" must be a non-empty string.');
    }
    return result;
  }

  /// Reads an optional string field [key], returning `null` if absent or non-string.
  String? optionalString(
    String key, {
    bool trim = false,
    bool emptyAsNull = false,
  }) {
    final value = raw[key];
    if (value is! String) {
      return null;
    }
    final result = trim ? value.trim() : value;
    if (emptyAsNull && result.isEmpty) {
      return null;
    }
    return result;
  }

  /// Reads a string field [key] or returns [fallback] if absent or non-string.
  String stringOr(String key, String fallback, {bool trim = false}) =>
      optionalString(key, trim: trim) ?? fallback;

  /// Reads a required integer field [key] (accepts any JSON `num`), throwing [FormatException] if missing or non-numeric.
  int requireInt(String key) {
    final value = raw[key];
    if (value is! num) {
      throw FormatException('JSON field "$key" must be a number.');
    }
    return value.toInt();
  }

  /// Reads an optional integer field [key], returning `null` if absent or non-numeric.
  int? optionalInt(String key) {
    final value = raw[key];
    return value is num ? value.toInt() : null;
  }

  /// Reads an integer field [key] or returns [fallback] if absent or non-numeric.
  int intOr(String key, int fallback) => optionalInt(key) ?? fallback;

  /// Reads an optional double field [key], returning `null` if absent or non-numeric.
  double? optionalDouble(String key) {
    final value = raw[key];
    return value is num ? value.toDouble() : null;
  }

  /// Reads a required boolean field [key], throwing [FormatException] if missing or non-boolean.
  bool requireBool(String key) {
    final value = raw[key];
    if (value is! bool) {
      throw FormatException('JSON field "$key" must be a boolean.');
    }
    return value;
  }

  /// Reads an optional boolean field [key], returning `null` if absent or non-boolean.
  bool? optionalBool(String key) {
    final value = raw[key];
    return value is bool ? value : null;
  }

  /// Reads a boolean field [key] or returns [fallback] if absent or non-boolean.
  bool boolOr(String key, bool fallback) => optionalBool(key) ?? fallback;

  /// Parses an optional ISO-8601 UTC [DateTime] field [key].
  DateTime? optionalUtcDateTime(String key) {
    final str = optionalString(key, trim: true, emptyAsNull: true);
    if (str == null) {
      return null;
    }
    return DateTime.tryParse(str)?.toUtc();
  }

  /// Parses a required ISO-8601 UTC [DateTime] field [key], throwing [FormatException] if invalid.
  DateTime requireUtcDateTime(String key) {
    final str = requireString(key, trim: true, allowEmpty: false);
    return DateTime.parse(str).toUtc();
  }

  /// Reads an optional JSON map for [key], returning `null` if absent or not a [Map].
  Map<String, dynamic>? optionalMap(String key) {
    final value = raw[key];
    if (value is! Map) {
      return null;
    }
    return value.map<String, dynamic>(
      (Object? k, Object? v) => MapEntry<String, dynamic>(k.toString(), v),
    );
  }

  /// Reads a JSON map for [key] or returns an empty map if absent or not a [Map].
  Map<String, dynamic> mapOrEmpty(String key) =>
      optionalMap(key) ?? const <String, dynamic>{};

  /// Reads a list of JSON maps for [key], skipping non-map entries.
  List<Map<String, dynamic>> mapList(String key) {
    final value = raw[key];
    if (value is! List) {
      return const <Map<String, dynamic>>[];
    }
    return value
        .whereType<Map<dynamic, dynamic>>()
        .map(
          (m) => m.map<String, dynamic>(
            (Object? k, Object? v) => MapEntry<String, dynamic>(k.toString(), v),
          ),
        )
        .toList(growable: false);
  }

  /// Reads a list of strings for [key], skipping non-string entries.
  List<String> stringList(String key) {
    final value = raw[key];
    if (value is! List) {
      return const <String>[];
    }
    return value.whereType<String>().toList(growable: false);
  }

  /// Reads an optional enum value for [key] matched via [wireOf].
  T? optionalEnum<T>(
    String key,
    Iterable<T> values,
    String Function(T value) wireOf, {
    bool caseSensitive = false,
  }) {
    return tryParseEnumByWire<T>(
      values,
      optionalString(key),
      wireOf,
      caseSensitive: caseSensitive,
    );
  }

  /// Reads an enum value for [key] matched via [wireOf], returning [fallback] if absent or unmatched.
  T enumOr<T>(
    String key,
    Iterable<T> values,
    String Function(T value) wireOf, {
    required T fallback,
    bool caseSensitive = false,
  }) {
    return optionalEnum<T>(
          key,
          values,
          wireOf,
          caseSensitive: caseSensitive,
        ) ??
        fallback;
  }

  /// Reads a required enum value for [key] matched via [wireOf], throwing [FormatException] if missing or unmatched.
  T requireEnum<T>(
    String key,
    Iterable<T> values,
    String Function(T value) wireOf, {
    bool caseSensitive = false,
  }) {
    return parseEnumByWire<T>(
      values,
      optionalString(key),
      wireOf,
      caseSensitive: caseSensitive,
      fieldName: key,
    );
  }
}
