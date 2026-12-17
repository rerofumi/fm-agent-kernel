import 'dart:convert';
import 'dart:io';

import 'package:agent_wire/agent_wire.dart';
import 'package:path/path.dart' as p;

import 'cli_mode_and_session_state.dart';

/// Result of attempting to consume a value-bearing flag from [CliArgsCursor].
typedef CliFlagValueResult = ({
  bool matched,
  String? value,
  bool missingValue,
});

/// Result of reading a strict UTF-8 file via [CliIoHelpers.readStrictUtf8File].
typedef CliUtf8FileReadResult = ({
  String resolvedPath,
  String? text,
  String? errorCode,
  String? errorReason,
  String? errorMessage,
});

/// Declarative cursor for parsing CLI slash-command token sequences ([D-1922]).
class CliArgsCursor {
  CliArgsCursor(Iterable<String> tokens)
      : _tokens = List<String>.unmodifiable(tokens);

  /// Splits [line] with [splitWireCommandArgs] and wraps the tokens in a cursor.
  factory CliArgsCursor.parseLine(String line) {
    return CliArgsCursor(splitWireCommandArgs(line));
  }

  final List<String> _tokens;
  int _index = 0;

  /// All tokens supplied to this cursor.
  List<String> get tokens => _tokens;

  /// Current zero-based token offset.
  int get index => _index;

  /// Whether all tokens have been consumed.
  bool get isDone => _index >= _tokens.length;

  /// Whether at least one unconsumed token remains.
  bool get hasMore => _index < _tokens.length;

  /// Number of unconsumed tokens remaining.
  int get remainingCount => _tokens.length - _index;

  /// Current token without advancing, or `null` when [isDone].
  String? get peek => hasMore ? _tokens[_index] : null;

  /// Consumes and returns the current token, or `null` when [isDone].
  String? takeNext() {
    if (!hasMore) {
      return null;
    }
    return _tokens[_index++];
  }

  /// Non-mutating check for whether [flag] (or any of [aliases]) appears in
  /// the remaining tokens.
  bool hasFlag(String flag, {List<String> aliases = const <String>[]}) {
    for (var i = _index; i < _tokens.length; i++) {
      final tok = _tokens[i];
      if (tok == flag || aliases.contains(tok)) {
        return true;
      }
    }
    return false;
  }

  /// Consumes the current token if it matches [flag] (or any of [aliases]).
  bool takeFlag(String flag, {List<String> aliases = const <String>[]}) {
    final current = peek;
    if (current == null) {
      return false;
    }
    if (current == flag || aliases.contains(current)) {
      _index += 1;
      return true;
    }
    return false;
  }

  /// Attempts to consume a flag-with-value at the current cursor position.
  ///
  /// Supports both `--flag <value>` and (when [allowEquals] is `true`)
  /// `--flag=<value>`. When [requireNonEmpty] is `true`, whitespace-only
  /// values are reported as `missingValue: true`.
  CliFlagValueResult takeFlagValue(
    String flag, {
    List<String> aliases = const <String>[],
    bool allowEquals = true,
    bool requireNonEmpty = false,
  }) {
    final current = peek;
    if (current == null) {
      return const (matched: false, value: null, missingValue: false);
    }

    final names = <String>[flag, ...aliases];
    for (final name in names) {
      if (current == name) {
        _index += 1;
        if (!hasMore) {
          return const (matched: true, value: null, missingValue: true);
        }
        final next = _tokens[_index];
        if (requireNonEmpty && next.trim().isEmpty) {
          return const (matched: true, value: null, missingValue: true);
        }
        _index += 1;
        return (matched: true, value: next, missingValue: false);
      }
      if (allowEquals) {
        final prefix = '$name=';
        if (current.startsWith(prefix)) {
          _index += 1;
          final rawVal = current.substring(prefix.length);
          if (requireNonEmpty && rawVal.trim().isEmpty) {
            return const (matched: true, value: null, missingValue: true);
          }
          return (matched: true, value: rawVal, missingValue: false);
        }
      }
    }

    return const (matched: false, value: null, missingValue: false);
  }

  /// All unconsumed tokens from the current position onward.
  List<String> get remainingTokens => hasMore
      ? List<String>.unmodifiable(_tokens.sublist(_index))
      : const <String>[];

  /// All unconsumed non-option tokens (not starting with `-`) from the current
  /// position onward.
  List<String> get remainingPositionals => hasMore
      ? List<String>.unmodifiable(
          _tokens.sublist(_index).where((t) => !t.startsWith('-')),
        )
      : const <String>[];
}

/// Shared CLI file I/O and JSON-RPC error formatting helpers ([D-1922]).
abstract final class CliIoHelpers {
  /// Reads [filePath] as strict UTF-8 (`allowMalformed: false`) without
  /// modifying or trimming file contents.
  ///
  /// Never includes raw file bytes or content fragments in error messages.
  static CliUtf8FileReadResult readStrictUtf8File(String filePath) {
    final resolvedPath = p.normalize(p.absolute(filePath));
    if (FileSystemEntity.typeSync(resolvedPath) != FileSystemEntityType.file) {
      return (
        resolvedPath: resolvedPath,
        text: null,
        errorCode: 'ENOENT',
        errorReason: 'FILE_NOT_FOUND',
        errorMessage: 'File does not exist: $resolvedPath',
      );
    }
    try {
      final bytes = File(resolvedPath).readAsBytesSync();
      final decoded = const Utf8Decoder(allowMalformed: false).convert(bytes);
      return (
        resolvedPath: resolvedPath,
        text: decoded,
        errorCode: null,
        errorReason: null,
        errorMessage: null,
      );
    } on FormatException {
      return (
        resolvedPath: resolvedPath,
        text: null,
        errorCode: 'EINVAL',
        errorReason: 'INVALID_UTF8',
        errorMessage: 'File is not valid UTF-8: $resolvedPath',
      );
    } on FileSystemException catch (e) {
      return (
        resolvedPath: resolvedPath,
        text: null,
        errorCode: 'EIO',
        errorReason: 'FILE_READ_ERROR',
        errorMessage: e.message,
      );
    }
  }

  /// Formats `JsonRpcException` numeric code together with optional structured
  /// `data.code` and `data.reason` fields.
  static String formatRpcErrorCode(JsonRpcException e) {
    final data = cliAsStringMap(e.data);
    final code = (data['code'] as String?)?.trim();
    final reason = (data['reason'] as String?)?.trim();
    final buf = StringBuffer('${e.code}');
    if (code != null && code.isNotEmpty) {
      buf.write(' $code');
    }
    if (reason != null && reason.isNotEmpty) {
      buf.write(':$reason');
    }
    return buf.toString();
  }

  /// Writes a formatted JSON-RPC error line to [out].
  static void formatRpcError(
    StringSink out,
    String prefix,
    JsonRpcException e, {
    bool includeDataDetails = true,
  }) {
    final codeSummary =
        includeDataDetails ? formatRpcErrorCode(e) : '${e.code}';
    out.writeln('$prefix ($codeSummary) ${e.message}');
  }
}
