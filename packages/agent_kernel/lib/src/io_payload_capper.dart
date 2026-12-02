import 'dart:convert';
import 'dart:math' as math;

final RegExp _unsafeAgentOsSegmentChars = RegExp(r'[^a-zA-Z0-9_.-]');
final RegExp _onlyDotsPattern = RegExp(r'^\.+$');
final RegExp _trailingDotsPattern = RegExp(r'\.+$');

/// Sanitizes a single path segment under `.agent_os/` so `.` / `..` / empty /
/// trailing-dot / control-character inputs cannot escape parent directories ([D-1204], [D-1321]).
String sanitizeSinglePathSegment(
  String raw, {
  String fallback = '_',
}) {
  var cleaned = raw.trim().replaceAll(_unsafeAgentOsSegmentChars, '_');
  if (cleaned.isEmpty ||
      cleaned == '.' ||
      cleaned == '..' ||
      _onlyDotsPattern.hasMatch(cleaned)) {
    return fallback;
  }
  cleaned = cleaned
      .replaceAll('..', '_')
      .replaceAll(_trailingDotsPattern, '_');
  if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') {
    return fallback;
  }
  return cleaned;
}

/// Backward-compatible alias of [sanitizeSinglePathSegment] ([D-1204]).
String sanitizeAgentOsPathSegment(
  String raw, {
  String fallback = '_',
}) =>
    sanitizeSinglePathSegment(raw, fallback: fallback);

/// Abstract overflow spill destination separating Ring 0 [IoPayloadCapper] from host I/O ([D-1321]).
abstract interface class PayloadSpillBackend {
  /// Persists truncated overflow [content] and returns its virtual spill path
  /// (e.g. `/workspace/.agent_os/io_spill/<session>/<seq>_<syscall>.txt`), or
  /// `null` if spilling is disabled or unavailable.
  ///
  /// [IoPayloadCapper] pre-sanitizes [sessionId], [syscallName], and
  /// [fieldSuffix] via [sanitizeSinglePathSegment].
  String? writeSpillSync({
    required String syscallName,
    required String fieldSuffix,
    required String content,
    String sessionId = '_',
    int syscallSeq = 0,
  });
}

/// No-op [PayloadSpillBackend] that discards overflow payloads without host I/O ([D-1321]).
final class NoopPayloadSpillBackend implements PayloadSpillBackend {
  const NoopPayloadSpillBackend();

  @override
  String? writeSpillSync({
    required String syscallName,
    required String fieldSuffix,
    required String content,
    String sessionId = '_',
    int syscallSeq = 0,
  }) =>
      null;
}

/// Pure in-memory [PayloadSpillBackend] for Ring 0 unit tests ([D-1321]).
final class InMemoryPayloadSpillBackend implements PayloadSpillBackend {
  final Map<String, String> _spilledFiles = <String, String>{};

  /// Virtual spill path -> full spilled content.
  Map<String, String> get spilledFiles =>
      Map<String, String>.unmodifiable(_spilledFiles);

  void clear() => _spilledFiles.clear();

  @override
  String? writeSpillSync({
    required String syscallName,
    required String fieldSuffix,
    required String content,
    String sessionId = '_',
    int syscallSeq = 0,
  }) {
    final safeSession = sanitizeSinglePathSegment(sessionId, fallback: '_');
    final safeSyscall =
        sanitizeSinglePathSegment(syscallName, fallback: 'syscall');
    final safeSuffix = fieldSuffix.trim().isEmpty
        ? ''
        : '_${sanitizeSinglePathSegment(fieldSuffix, fallback: 'field')}';
    final fileName = '${syscallSeq}_$safeSyscall$safeSuffix.txt';
    final virtualSpillPath = '/workspace/.agent_os/io_spill/$safeSession/$fileName';
    _spilledFiles[virtualSpillPath] = content;
    return virtualSpillPath;
  }
}

/// Configuration thresholds for [IoPayloadCapper] ([D-006]).
class IoCapConfig {
  const IoCapConfig({
    this.maxLines = 200,
    int? headLines,
    int? tailLines,
    this.maxUtf8Bytes = 16384,
    int? headUtf8Bytes,
    int? tailUtf8Bytes,
  })  : headLines = headLines ?? (maxLines == 200 ? 140 : (maxLines * 7) ~/ 10),
        tailLines = tailLines ??
            (maxLines == 200
                ? 60
                : maxLines - ((maxLines * 7) ~/ 10)),
        headUtf8Bytes = headUtf8Bytes ??
            (maxUtf8Bytes == 16384 ? 11264 : (maxUtf8Bytes * 11) ~/ 16),
        tailUtf8Bytes = tailUtf8Bytes ??
            (maxUtf8Bytes == 16384
                ? 4096
                : maxUtf8Bytes - ((maxUtf8Bytes * 11) ~/ 16)),
        assert(maxLines >= 2),
        assert(maxUtf8Bytes >= 64);

  final int maxLines;
  final int headLines;
  final int tailLines;
  final int maxUtf8Bytes;
  final int headUtf8Bytes;
  final int tailUtf8Bytes;
}

/// Result of applying [IoPayloadCapper] to a text payload ([D-006]).
class IoCapResult {
  const IoCapResult({
    required this.text,
    required this.truncated,
    required this.originalLines,
    required this.originalBytes,
    required this.omittedLines,
    required this.omittedBytes,
    this.spillPath,
  });

  final String text;
  final bool truncated;
  final int originalLines;
  final int originalBytes;
  final int omittedLines;
  final int omittedBytes;

  /// Virtual path (`/workspace/.agent_os/io_spill/...`) where the full payload was saved when truncated.
  final String? spillPath;
}

/// Deterministic kernel I/O output size capper preventing single-turn context overflow ([D-006], [D-1321]).
class IoPayloadCapper {
  IoPayloadCapper({
    this.config = const IoCapConfig(),
    this.workspaceHostRoot,
    PayloadSpillBackend? spillBackend,
    this.onSpillError,
  }) : _spillBackend = spillBackend ?? const NoopPayloadSpillBackend();

  final IoCapConfig config;
  final String? workspaceHostRoot;
  final PayloadSpillBackend _spillBackend;

  /// Optional observer invoked when [spillBackend] throws; exceptions from both
  /// the backend and this observer are isolated so syscall results are never broken.
  final void Function(Object error, StackTrace stackTrace)? onSpillError;

  /// Active spill backend receiving truncated payloads.
  PayloadSpillBackend get spillBackend => _spillBackend;

  /// Applies line and UTF-8 byte limits to [text], spilling full content on overflow ([D-006]).
  Future<IoCapResult> capText({
    required String text,
    required String sessionId,
    required int syscallSeq,
    required String syscallName,
    String fieldSuffix = '',
  }) async {
    final lines = text.isEmpty ? const <String>[] : const LineSplitter().convert(text);
    final originalLines = lines.length;
    final originalBytes = utf8.encode(text).length;

    if (originalLines <= config.maxLines && originalBytes <= config.maxUtf8Bytes) {
      return IoCapResult(
        text: text,
        truncated: false,
        originalLines: originalLines,
        originalBytes: originalBytes,
        omittedLines: 0,
        omittedBytes: 0,
        spillPath: null,
      );
    }

    final spillPath = await _writeSpillFile(
      text: text,
      sessionId: sessionId,
      syscallSeq: syscallSeq,
      syscallName: syscallName,
      fieldSuffix: fieldSuffix,
    );

    String headText;
    String tailText;
    int keptLines;

    if (originalLines > config.maxLines) {
      final safeHeadCount = math.min(config.headLines, originalLines);
      final safeTailCount =
          math.min(config.tailLines, math.max(0, originalLines - safeHeadCount));
      headText = lines.take(safeHeadCount).join('\n');
      tailText = safeTailCount > 0
          ? lines.skip(originalLines - safeTailCount).join('\n')
          : '';
      keptLines = safeHeadCount + safeTailCount;

      final combinedBytes =
          utf8.encode(headText).length + utf8.encode(tailText).length;
      if (combinedBytes > config.maxUtf8Bytes) {
        headText = _sliceUtf8Head(headText, config.headUtf8Bytes);
        tailText = _sliceUtf8Tail(tailText, config.tailUtf8Bytes);
        keptLines = _countLines(headText) + _countLines(tailText);
      }
    } else {
      // Single-line or few-line payload exceeding UTF-8 byte cap.
      headText = _sliceUtf8Head(text, config.headUtf8Bytes);
      tailText = _sliceUtf8Tail(text, config.tailUtf8Bytes);
      keptLines = originalLines <= 1
          ? originalLines
          : math.min(originalLines, _countLines(headText) + _countLines(tailText));
    }

    final keptBytes = utf8.encode(headText).length + utf8.encode(tailText).length;
    final omittedLines = math.max(0, originalLines - keptLines);
    final omittedBytes = math.max(0, originalBytes - keptBytes);

    final notice =
        '... [KERNEL I/O CAP: omitted $omittedLines lines ($omittedBytes bytes) '
        'out of $originalLines lines ($originalBytes bytes). '
        'Narrow range with sys_read_lines(startLine, endLine) or refine pattern.] ...';

    final buffer = StringBuffer();
    if (headText.isNotEmpty) {
      buffer.write(headText);
      buffer.write('\n');
    }
    buffer.write(notice);
    if (tailText.isNotEmpty) {
      buffer.write('\n');
      buffer.write(tailText);
    }

    return IoCapResult(
      text: buffer.toString(),
      truncated: true,
      originalLines: originalLines,
      originalBytes: originalBytes,
      omittedLines: omittedLines,
      omittedBytes: omittedBytes,
      spillPath: spillPath,
    );
  }

  /// Caps only designated [textFields] inside a structured syscall output map, preserving metadata ([D-006]).
  Future<({Map<String, dynamic> payload, bool truncated})> capStructuredPayload({
    required Map<String, dynamic> payload,
    required List<String> textFields,
    required String sessionId,
    required int syscallSeq,
    required String syscallName,
  }) async {
    if (textFields.isEmpty) {
      return (payload: payload, truncated: false);
    }

    final updated = Map<String, dynamic>.from(payload);
    var anyTruncated = false;

    for (final field in textFields) {
      final rawValue = updated[field];
      if (rawValue is String) {
        final suffix = textFields.length > 1 ? field : '';
        final capped = await capText(
          text: rawValue,
          sessionId: sessionId,
          syscallSeq: syscallSeq,
          syscallName: syscallName,
          fieldSuffix: suffix,
        );
        updated[field] = capped.text;
        if (field == 'stdout') {
          updated['truncatedStdout'] = capped.truncated;
        } else if (field == 'stderr') {
          updated['truncatedStderr'] = capped.truncated;
        }
        if (capped.truncated) {
          anyTruncated = true;
          updated['truncated'] = true;
          updated['originalLines'] = capped.originalLines;
          updated['originalBytes'] = capped.originalBytes;
          updated['omittedLines'] = capped.omittedLines;
          updated['omittedBytes'] = capped.omittedBytes;
          if (capped.spillPath != null) {
            updated['spillPath'] = capped.spillPath;
          }
        }
      } else if (rawValue is List<dynamic>) {
        final lineStrings = rawValue
            .map((e) => e is String ? e : jsonEncode(e))
            .toList(growable: false);
        final joined = lineStrings.join('\n');
        final suffix = textFields.length > 1 ? field : '';
        final capped = await capText(
          text: joined,
          sessionId: sessionId,
          syscallSeq: syscallSeq,
          syscallName: syscallName,
          fieldSuffix: suffix,
        );
        if (capped.truncated) {
          anyTruncated = true;
          final keptHead = math.min(config.headLines, rawValue.length);
          final keptTail = math.min(
            config.tailLines,
            math.max(0, rawValue.length - keptHead),
          );
          final candidateItems = <dynamic>[
            ...rawValue.take(keptHead),
            if (keptTail > 0) ...rawValue.skip(rawValue.length - keptTail),
          ];

          // Step A: Bound oversized String fields/elements within each candidate item.
          final perItemFieldBudget = math.max(
            64,
            config.maxUtf8Bytes ~/
                math.max(1, math.min(candidateItems.length, 4)),
          );
          final normalizedItems = candidateItems
              .map((item) => _capListItemForBudget(item, perItemFieldBudget))
              .toList(growable: false);

          // Step B: Accumulate UTF-8 JSON bytes and keep at least 1 truncated item.
          final sliced = <dynamic>[];
          var accumulatedBytes = 2; // JSON array `[]`
          for (final item in normalizedItems) {
            final itemBytes = utf8.encode(jsonEncode(item)).length;
            final commaBytes = sliced.isEmpty ? 0 : 1;
            if (sliced.isNotEmpty &&
                accumulatedBytes + commaBytes + itemBytes >
                    config.maxUtf8Bytes) {
              break;
            }
            sliced.add(item);
            accumulatedBytes += commaBytes + itemBytes;
          }

          final originalJsonBytes = utf8.encode(jsonEncode(rawValue)).length;
          final retainedJsonBytes = utf8.encode(jsonEncode(sliced)).length;
          final omittedCount = math.max(0, rawValue.length - sliced.length);
          final omittedBytes =
              math.max(0, originalJsonBytes - retainedJsonBytes);

          updated[field] = sliced;
          updated['truncated'] = true;
          updated['originalCount'] = rawValue.length;
          updated['omittedCount'] = omittedCount;
          updated['originalBytes'] = originalJsonBytes;
          updated['omittedBytes'] = omittedBytes;
          updated['capNotice'] =
              '... [KERNEL I/O CAP: omitted $omittedCount items '
              '($omittedBytes bytes) out of ${rawValue.length} items.] ...';
          if (capped.spillPath != null) {
            updated['spillPath'] = capped.spillPath;
          }
        }
      }
    }

    if (!anyTruncated && !updated.containsKey('truncated')) {
      updated['truncated'] = false;
    }

    return (payload: updated, truncated: anyTruncated);
  }

  Future<String?> _writeSpillFile({
    required String text,
    required String sessionId,
    required int syscallSeq,
    required String syscallName,
    required String fieldSuffix,
  }) async {
    final safeSession = sanitizeSinglePathSegment(sessionId, fallback: '_');
    final safeSyscall =
        sanitizeSinglePathSegment(syscallName, fallback: 'syscall');
    final safeFieldSuffix = fieldSuffix.trim().isEmpty
        ? ''
        : sanitizeSinglePathSegment(fieldSuffix, fallback: 'field');
    try {
      return _spillBackend.writeSpillSync(
        sessionId: safeSession,
        syscallSeq: syscallSeq,
        syscallName: safeSyscall,
        fieldSuffix: safeFieldSuffix,
        content: text,
      );
    } on Object catch (error, stackTrace) {
      try {
        onSpillError?.call(error, stackTrace);
      } on Object {
        // Never allow observer errors to break syscall execution.
      }
      return null;
    }
  }

  static int _countLines(String text) {
    if (text.isEmpty) {
      return 0;
    }
    return const LineSplitter().convert(text).length;
  }

  /// Decodes up to [maxBytes] from the start of [text] without splitting a UTF-8 code point.
  static String _sliceUtf8Head(String text, int maxBytes) {
    if (maxBytes <= 0 || text.isEmpty) {
      return '';
    }
    final bytes = utf8.encode(text);
    if (bytes.length <= maxBytes) {
      return text;
    }
    var end = maxBytes;
    // Step back across any UTF-8 continuation bytes (`10xxxxxx`) or partial multi-byte leader.
    while (end > 0 && (bytes[end] & 0xC0) == 0x80) {
      end--;
    }
    return utf8.decode(bytes.sublist(0, end), allowMalformed: false);
  }

  /// Decodes up to [maxBytes] from the end of [text] without splitting a UTF-8 code point.
  static String _sliceUtf8Tail(String text, int maxBytes) {
    if (maxBytes <= 0 || text.isEmpty) {
      return '';
    }
    final bytes = utf8.encode(text);
    if (bytes.length <= maxBytes) {
      return text;
    }
    var start = bytes.length - maxBytes;
    // Advance forward past any UTF-8 continuation bytes (`10xxxxxx`) so start aligns to a rune boundary.
    while (start < bytes.length && (bytes[start] & 0xC0) == 0x80) {
      start++;
    }
    return utf8.decode(bytes.sublist(start), allowMalformed: false);
  }

  static dynamic _capListItemForBudget(dynamic item, int maxFieldBytes) {
    if (item is String) {
      return _truncateStringUtf8(item, maxFieldBytes);
    }
    if (item is Map<dynamic, dynamic>) {
      final result = <String, dynamic>{};
      for (final entry in item.entries) {
        final key = entry.key.toString();
        final value = entry.value;
        if (value is String) {
          result[key] = _truncateStringUtf8(value, maxFieldBytes);
        } else if (value is Map<dynamic, dynamic> || value is List<dynamic>) {
          final encoded = jsonEncode(value);
          if (utf8.encode(encoded).length > maxFieldBytes) {
            result[key] = _truncateStringUtf8(encoded, maxFieldBytes);
          } else {
            result[key] = value;
          }
        } else {
          result[key] = value;
        }
      }
      return result;
    }
    return item;
  }

  static String _truncateStringUtf8(String text, int maxBytes) {
    if (utf8.encode(text).length <= maxBytes) {
      return text;
    }
    const suffix = '... [truncated]';
    final suffixBytes = utf8.encode(suffix).length;
    final headBudget = math.max(0, maxBytes - suffixBytes);
    if (headBudget == 0) {
      return _sliceUtf8Head(text, maxBytes);
    }
    return '${_sliceUtf8Head(text, headBudget)}$suffix';
  }
}
