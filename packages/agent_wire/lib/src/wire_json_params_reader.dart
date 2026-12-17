import 'json_rpc_peer.dart';

/// Builds the domain-specific exception thrown when a wire parameter fails validation ([D-1902]).
typedef InvalidParamExceptionFactory = Exception Function(
  String message, {
  Object? data,
});

/// Typed JSON parameter reader shared by JSON-RPC (`AcpRpcParams`) and HTTP REST (`KanbanServer`) ([D-1902]).
class WireJsonParamsReader {
  const WireJsonParamsReader(
    this.raw, {
    required InvalidParamExceptionFactory exceptionFactory,
    this.fieldFormatter,
    this.errorPrefix = 'Invalid params: ',
  }) : _exceptionFactory = exceptionFactory;

  /// Preset throwing `JsonRpcException(JsonRpcErrorCodes.invalidParams, message, data: data)` (`-32602`).
  factory WireJsonParamsReader.jsonRpc(
    Map<String, dynamic> raw, {
    String Function(String key)? fieldFormatter,
  }) =>
      WireJsonParamsReader(
        raw,
        fieldFormatter: fieldFormatter,
        exceptionFactory: (message, {data}) => JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          message,
          data: data,
        ),
      );

  /// Preset throwing `FormatException(message)` for HTTP 400 handlers.
  factory WireJsonParamsReader.formatException(
    Map<String, dynamic> raw, {
    String Function(String key)? fieldFormatter,
    String errorPrefix = 'Invalid params: ',
  }) =>
      WireJsonParamsReader(
        raw,
        fieldFormatter: fieldFormatter,
        errorPrefix: errorPrefix,
        exceptionFactory: (message, {data}) => FormatException(message),
      );

  final Map<String, dynamic> raw;
  final InvalidParamExceptionFactory _exceptionFactory;

  /// Optional formatter applied to field names in default error messages
  /// (e.g. `(k) => '_meta["$k"]'` or `(k) => 'budget.$k'`).
  final String Function(String key)? fieldFormatter;
  final String errorPrefix;

  String labelOf(String key) =>
      fieldFormatter != null ? fieldFormatter!(key) : key;

  Never fail(String message, {Object? data}) =>
      throw _exceptionFactory(message, data: data);

  bool containsKey(String key) => raw.containsKey(key);
  dynamic operator [](String key) => raw[key];

  /// Trims by default (`trim = true`) and rejects missing, non-string, and (when `!allowEmpty`) empty/blank strings.
  String requireString(
    String key, {
    bool trim = true,
    bool allowEmpty = false,
    String? message,
    Object? data,
  }) {
    final value = raw[key];
    final label = labelOf(key);
    if (value is! String) {
      fail(
        message ??
            (allowEmpty
                ? '$errorPrefix$label must be a string.'
                : '$errorPrefix$label must be a non-empty string.'),
        data: data,
      );
    }
    final result = trim ? value.trim() : value;
    if (!allowEmpty && result.isEmpty) {
      fail(
        message ?? '$errorPrefix$label must be a non-empty string.',
        data: data,
      );
    }
    return result;
  }

  /// Returns `null` when absent or `null`; throws on non-string; enforces `rejectEmpty` / `emptyAsNull` after optional `trim`.
  String? optionalString(
    String key, {
    bool trim = false,
    bool emptyAsNull = false,
    bool rejectEmpty = false,
    String? message,
    Object? data,
  }) {
    if (!raw.containsKey(key) || raw[key] == null) {
      return null;
    }
    final value = raw[key];
    final label = labelOf(key);
    if (value is! String) {
      fail(
        message ??
            (rejectEmpty
                ? '$errorPrefix$label must be a non-empty string.'
                : '$errorPrefix$label must be a string.'),
        data: data,
      );
    }
    final result = trim ? value.trim() : value;
    if (rejectEmpty && result.isEmpty) {
      fail(
        message ?? '$errorPrefix$label must be a non-empty string.',
        data: data,
      );
    }
    if (emptyAsNull && result.isEmpty) {
      return null;
    }
    return result;
  }

  /// Trims whitespace and converts empty/blank strings to `null` WITHOUT throwing (`optionalString(key, trim: true, emptyAsNull: true)`).
  /// Throws ONLY when a non-null value is not a `String`.
  String? optionalNonEmptyString(
    String key, {
    String? message,
    Object? data,
  }) {
    return optionalString(
      key,
      trim: true,
      emptyAsNull: true,
      message: message,
      data: data,
    );
  }

  int requireInt(
    String key, {
    int? min,
    int? max,
    String? message,
    Object? data,
  }) {
    final value = raw[key];
    final label = labelOf(key);
    if (value is! int) {
      fail(
        message ?? '$errorPrefix$label must be an integer.',
        data: data,
      );
    }
    if (min != null && value < min) {
      fail(
        message ??
            (min == 1
                ? '$errorPrefix$label must be a positive integer.'
                : '$errorPrefix$label must be >= $min.'),
        data: data,
      );
    }
    if (max != null && value > max) {
      fail(
        message ?? '$errorPrefix$label must be <= $max.',
        data: data,
      );
    }
    return value;
  }

  int? optionalInt(
    String key, {
    int? min,
    int? max,
    int? defaultValue,
    String? message,
    Object? data,
  }) {
    if (!raw.containsKey(key) || raw[key] == null) {
      return defaultValue;
    }
    return requireInt(
      key,
      min: min,
      max: max,
      message: message,
      data: data,
    );
  }

  double? optionalDouble(
    String key, {
    double? min,
    double? max,
    String? message,
    Object? data,
  }) {
    if (!raw.containsKey(key) || raw[key] == null) {
      return null;
    }
    final value = raw[key];
    final label = labelOf(key);
    if (value is! num) {
      fail(
        message ?? '$errorPrefix$label must be a number.',
        data: data,
      );
    }
    final result = value.toDouble();
    if (!result.isFinite) {
      fail(
        message ?? '$errorPrefix$label must be a finite number.',
        data: data,
      );
    }
    if (min != null && result < min) {
      fail(
        message ?? '$errorPrefix$label must be >= $min.',
        data: data,
      );
    }
    if (max != null && result > max) {
      fail(
        message ?? '$errorPrefix$label must be <= $max.',
        data: data,
      );
    }
    return result;
  }

  bool requireBool(
    String key, {
    String? message,
    Object? data,
  }) {
    final value = raw[key];
    final label = labelOf(key);
    if (value is! bool) {
      fail(
        message ?? '$errorPrefix$label must be a boolean.',
        data: data,
      );
    }
    return value;
  }

  /// Non-nullable optional boolean matching `AcpRpcParams.optionalBool` (`defaultValue = false` when absent or `null`).
  bool optionalBool(
    String key, {
    bool defaultValue = false,
    String? message,
    Object? data,
  }) {
    if (!raw.containsKey(key) || raw[key] == null) {
      return defaultValue;
    }
    final value = raw[key];
    final label = labelOf(key);
    if (value is! bool) {
      fail(
        message ?? '$errorPrefix$label must be a boolean.',
        data: data,
      );
    }
    return value;
  }

  /// Nullable optional boolean for patch/HTTP handlers where omitted vs `false` must be distinguished.
  bool? optionalNullableBool(
    String key, {
    String? message,
    Object? data,
  }) {
    if (!raw.containsKey(key) || raw[key] == null) {
      return null;
    }
    final value = raw[key];
    final label = labelOf(key);
    if (value is! bool) {
      fail(
        message ?? '$errorPrefix$label must be a boolean.',
        data: data,
      );
    }
    return value;
  }

  List<dynamic>? optionalList(
    String key, {
    String? message,
    Object? data,
  }) {
    if (!raw.containsKey(key) || raw[key] == null) {
      return null;
    }
    final value = raw[key];
    final label = labelOf(key);
    if (value is! List) {
      fail(
        message ?? '$errorPrefix$label must be a list.',
        data: data,
      );
    }
    return value;
  }

  List<dynamic> requireList(
    String key, {
    String? message,
    Object? data,
  }) {
    final list = optionalList(key, message: message, data: data);
    if (list == null) {
      final label = labelOf(key);
      fail(
        message ?? '$errorPrefix$label must be a list.',
        data: data,
      );
    }
    return list;
  }

  List<String>? optionalStringList(
    String key, {
    bool trimItems = false,
    bool allowEmptyItems = true,
    String? message,
    Object? data,
  }) {
    final list = optionalList(key, message: message, data: data);
    if (list == null) {
      return null;
    }
    final label = labelOf(key);
    final result = <String>[];
    for (var i = 0; i < list.length; i++) {
      final item = list[i];
      if (item is! String) {
        fail(
          message ?? '$errorPrefix$label[$i] must be a string.',
          data: data,
        );
      }
      final normalized = trimItems ? item.trim() : item;
      if (!allowEmptyItems && normalized.isEmpty) {
        fail(
          message ?? '$errorPrefix$label[$i] must not be empty.',
          data: data,
        );
      }
      result.add(normalized);
    }
    return List<String>.unmodifiable(result);
  }

  List<String> requireStringList(
    String key, {
    bool allowEmpty = false,
    bool trimItems = false,
    bool allowEmptyItems = true,
    String? message,
    Object? data,
  }) {
    final list = optionalStringList(
      key,
      trimItems: trimItems,
      allowEmptyItems: allowEmptyItems,
      message: message,
      data: data,
    );
    final label = labelOf(key);
    if (list == null) {
      fail(
        message ?? '$errorPrefix$label must be a list of strings.',
        data: data,
      );
    }
    if (!allowEmpty && list.isEmpty) {
      fail(
        message ?? '$errorPrefix$label must not be empty.',
        data: data,
      );
    }
    return list;
  }

  /// Reads a required non-empty string from [primaryKey], falling back to
  /// [fallbackKey] when [primaryKey] is absent or blank.
  String requirePrimaryOrFallbackString({
    required String primaryKey,
    required String fallbackKey,
    String? message,
    Object? data,
  }) {
    final resolved =
        optionalNonEmptyString(primaryKey, message: message, data: data) ??
            optionalNonEmptyString(fallbackKey, message: message, data: data);
    if (resolved == null) {
      fail(
        message ?? '$errorPrefix${labelOf(primaryKey)} must be a non-empty string.',
        data: data,
      );
    }
    return resolved;
  }

  /// Reads a required non-empty card identifier from [primaryKey] (`'cardId'`) or [fallbackKey] (`'taskId'`).
  ///
  /// Backward-compatible alias delegating to [requirePrimaryOrFallbackString].
  String requireCardId({
    String primaryKey = 'cardId',
    String fallbackKey = 'taskId',
    String? message,
    Object? data,
  }) => requirePrimaryOrFallbackString(
    primaryKey: primaryKey,
    fallbackKey: fallbackKey,
    message: message,
    data: data,
  );

  /// Reads an optional JSON object map; throws when non-null value is not a `Map` (`rejectNonMap = true` by default).
  Map<String, dynamic>? optionalMap(
    String key, {
    bool rejectNonMap = true,
    String? message,
    Object? data,
  }) {
    if (!raw.containsKey(key) || raw[key] == null) {
      return null;
    }
    final value = raw[key];
    final label = labelOf(key);
    if (value is! Map) {
      if (!rejectNonMap) {
        return null;
      }
      fail(
        message ?? '$errorPrefix$label must be an object.',
        data: data,
      );
    }
    return value.map<String, dynamic>(
      (Object? k, Object? v) => MapEntry<String, dynamic>(k.toString(), v),
    );
  }

  Map<String, dynamic> requireMap(
    String key, {
    String? message,
    Object? data,
  }) {
    final map = optionalMap(
      key,
      rejectNonMap: true,
      message: message,
      data: data,
    );
    if (map == null) {
      final label = labelOf(key);
      fail(
        message ?? '$errorPrefix$label must be an object.',
        data: data,
      );
    }
    return map;
  }

  /// Wraps a nested JSON object map in a child `WireJsonParamsReader`.
  WireJsonParamsReader? optionalObject(
    String key, {
    String Function(String childKey)? fieldFormatter,
    bool rejectNonMap = true,
    String? message,
    Object? data,
  }) {
    final map = optionalMap(
      key,
      rejectNonMap: rejectNonMap,
      message: message,
      data: data,
    );
    if (map == null) {
      return null;
    }
    return WireJsonParamsReader(
      map,
      exceptionFactory: _exceptionFactory,
      fieldFormatter: fieldFormatter,
      errorPrefix: errorPrefix,
    );
  }

  /// Matches wire tokens against [values] via [wireOf] in pure Dart (case-insensitive by default).
  T requireEnum<T>(
    String key,
    Iterable<T> values,
    String Function(T value) wireOf, {
    bool caseSensitive = false,
    String? message,
    Object? data,
  }) {
    final rawStr = requireString(
      key,
      trim: true,
      allowEmpty: false,
      message: message,
      data: data,
    );
    final parsed = _matchEnumByWire<T>(
      values,
      rawStr,
      wireOf,
      caseSensitive: caseSensitive,
    );
    if (parsed == null) {
      final label = labelOf(key);
      final allowed = values.map(wireOf).join(', ');
      fail(
        message ??
            '${errorPrefix}unsupported $label "$rawStr". Expected one of [$allowed].',
        data: data,
      );
    }
    return parsed;
  }

  T? optionalEnum<T>(
    String key,
    Iterable<T> values,
    String Function(T value) wireOf, {
    T? defaultValue,
    bool caseSensitive = false,
    bool emptyAsNull = false,
    String? message,
    Object? data,
  }) {
    if (!raw.containsKey(key) || raw[key] == null) {
      return defaultValue;
    }
    final rawStr = optionalString(
      key,
      trim: true,
      emptyAsNull: emptyAsNull,
      rejectEmpty: !emptyAsNull,
      message: message,
      data: data,
    );
    if (rawStr == null) {
      return defaultValue;
    }
    final parsed = _matchEnumByWire<T>(
      values,
      rawStr,
      wireOf,
      caseSensitive: caseSensitive,
    );
    if (parsed == null) {
      final label = labelOf(key);
      final allowed = values.map(wireOf).join(', ');
      fail(
        message ??
            '${errorPrefix}unsupported $label "$rawStr". Expected one of [$allowed].',
        data: data,
      );
    }
    return parsed;
  }

  static T? _matchEnumByWire<T>(
    Iterable<T> values,
    String raw,
    String Function(T value) wireOf, {
    required bool caseSensitive,
  }) {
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
}
