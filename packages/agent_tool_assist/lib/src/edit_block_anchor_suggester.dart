import 'dart:convert';
import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';

/// Deterministic fuzzy anchor match returned by [EditBlockAnchorSuggester] ([D-4102]).
final class EditBlockAnchorSuggestion {
  const EditBlockAnchorSuggestion({
    required this.virtualPath,
    required this.startLine,
    required this.endLine,
    required this.score,
    required this.redactedExcerpt,
    required this.hint,
    required this.details,
  });

  final String virtualPath;
  final int startLine;
  final int endLine;
  final double score;
  final String redactedExcerpt;
  final String hint;
  final Map<String, dynamic> details;
}

/// Pillar 1: Fuzzy nearby anchor suggester for `sys_edit_block` `oldBlock` misses ([D-4102]).
///
/// Strictly enforces caller [VfsNamespace.resolveVirtualPath] read boundaries,
/// size/binary caps, and [SecretRedactor] masking before returning any excerpt.
final class EditBlockAnchorSuggester {
  EditBlockAnchorSuggester({SecretRedactor? redactor})
    : _redactor = redactor ?? SecretRedactor();

  static const String targetSyscallName = 'sys_edit_block';
  static const String targetErrorReason = 'TARGET_BLOCK_NOT_FOUND';
  static const int maxFileBytes = 256 * 1024;
  static const int maxNeedleLines = 40;
  static const double minSimilarityScore = 0.45;
  static const int contextPaddingLines = 2;
  static const int maxExcerptLines = 20;
  static const int maxExcerptChars = 900;
  static const String _truncationSuffix = '...[truncated]';

  static final RegExp _whitespaceRun = RegExp(r'\s+');
  static final RegExp _wordTokenPattern = RegExp(r'[A-Za-z0-9_]+');

  final SecretRedactor _redactor;

  /// Attempts to locate the closest fuzzy match for a failed `sys_edit_block` call.
  ///
  /// Returns `null` when activation preconditions, VFS read permissions, size/binary
  /// limits, or similarity thresholds are not satisfied.
  Future<EditBlockAnchorSuggestion?> suggest(
    SyscallHookContext context,
    SyscallResult<Map<String, dynamic>> result,
  ) async {
    if (result.ok || result.error == null) {
      return null;
    }
    if (context.syscallName != targetSyscallName) {
      return null;
    }
    final error = result.error!;
    if (error.code != SyscallErrorCode.econflict ||
        error.reason != targetErrorReason) {
      return null;
    }
    final namespace = context.namespace;
    if (namespace == null || !namespace.isWorkspaceMounted) {
      return null;
    }

    final rawPath = context.args['path'];
    final rawOldBlock = context.args['oldBlock'];
    if (rawPath is! String ||
        rawPath.trim().isEmpty ||
        rawOldBlock is! String ||
        rawOldBlock.isEmpty) {
      return null;
    }

    final resolved = namespace.resolveVirtualPath(
      rawPath,
      allowRoot: false,
      checkProtected: true,
      checkSymlinks: true,
      forWrite: false,
    );
    if (!resolved.ok || resolved.value == null) {
      return null;
    }

    final resolution = resolved.value!;
    final file = File(resolution.hostPath);
    if (!await file.exists()) {
      return null;
    }
    final stat = await file.stat();
    if (stat.type != FileSystemEntityType.file ||
        stat.size <= 0 ||
        stat.size > maxFileBytes) {
      return null;
    }

    final bytes = await file.readAsBytes();
    if (bytes.isEmpty || bytes.length > maxFileBytes) {
      return null;
    }
    for (final byte in bytes) {
      if (byte == 0) {
        return null;
      }
    }

    final content = utf8.decode(bytes, allowMalformed: true);
    return _findBestAnchor(
      virtualPath: resolution.virtualPath,
      fileContent: content,
      oldBlock: rawOldBlock,
    );
  }

  EditBlockAnchorSuggestion? _findBestAnchor({
    required String virtualPath,
    required String fileContent,
    required String oldBlock,
  }) {
    final lines = _splitLines(fileContent);
    final rawNeedleLines = _splitLines(oldBlock);
    if (lines.isEmpty || rawNeedleLines.isEmpty) {
      return null;
    }

    final needleLines = rawNeedleLines.length > maxNeedleLines
        ? rawNeedleLines.sublist(0, maxNeedleLines)
        : rawNeedleLines;

    final normalizedFileLines = lines
        .map(_normalizeLine)
        .toList(growable: false);
    final normalizedNeedleLines = needleLines
        .map(_normalizeLine)
        .toList(growable: false);
    final needleTokens = _extractTokens(normalizedNeedleLines);

    final windowWidth = needleLines.length.clamp(1, maxNeedleLines);
    final effectiveWidth = windowWidth > lines.length
        ? lines.length
        : windowWidth;

    var bestScore = -1.0;
    var bestStartIdx = -1;

    final maxStart = lines.length - effectiveWidth;
    for (var startIdx = 0; startIdx <= maxStart; startIdx++) {
      var exactNormalizedMatches = 0;
      for (var i = 0; i < effectiveWidth; i++) {
        if (normalizedFileLines[startIdx + i] == normalizedNeedleLines[i]) {
          exactNormalizedMatches += 1;
        }
      }
      final lineMatchRate = exactNormalizedMatches / needleLines.length;

      final windowTokens = _extractTokens(
        normalizedFileLines.sublist(startIdx, startIdx + effectiveWidth),
      );
      final tokenJaccard = _jaccardSimilarity(needleTokens, windowTokens);

      final score = (lineMatchRate * 0.5) + (tokenJaccard * 0.5);
      // Strictly greater so ties prefer the smaller line number.
      if (score > bestScore) {
        bestScore = score;
        bestStartIdx = startIdx;
      }
    }

    if (bestStartIdx < 0 || bestScore < minSimilarityScore) {
      return null;
    }

    final matchStartLine = bestStartIdx + 1;
    final matchEndLine = bestStartIdx + effectiveWidth;
    final excerptStart = (matchStartLine - contextPaddingLines).clamp(
      1,
      lines.length,
    );
    var excerptEnd = (matchEndLine + contextPaddingLines).clamp(
      1,
      lines.length,
    );
    if (excerptEnd - excerptStart + 1 > maxExcerptLines) {
      excerptEnd = excerptStart + maxExcerptLines - 1;
    }

    final excerptBuffer = StringBuffer();
    for (var lineNo = excerptStart; lineNo <= excerptEnd; lineNo++) {
      if (lineNo > excerptStart) {
        excerptBuffer.writeln();
      }
      excerptBuffer.write('$lineNo: ${lines[lineNo - 1]}');
    }

    var rawExcerpt = excerptBuffer.toString();
    if (rawExcerpt.length > maxExcerptChars) {
      final keep = maxExcerptChars - _truncationSuffix.length;
      rawExcerpt = '${rawExcerpt.substring(0, keep)}$_truncationSuffix';
    }

    final redactedExcerpt = _redactor.redactString(rawExcerpt);
    final roundedScore = double.parse(bestScore.toStringAsFixed(2));
    final rawHint =
        'Closest match in $virtualPath around lines $excerptStart-$excerptEnd '
        '(score=${roundedScore.toStringAsFixed(2)}). '
        'Re-check indentation/whitespace and retry sys_edit_block:\n'
        '$redactedExcerpt';
    final redactedHint = _redactor.redactString(rawHint);

    return EditBlockAnchorSuggestion(
      virtualPath: virtualPath,
      startLine: excerptStart,
      endLine: excerptEnd,
      score: roundedScore,
      redactedExcerpt: redactedExcerpt,
      hint: redactedHint,
      details: Map<String, dynamic>.unmodifiable(<String, dynamic>{
        'toolAssist': Map<String, dynamic>.unmodifiable(<String, dynamic>{
          'kind': 'edit_block_fuzzy_anchor',
          'path': virtualPath,
          'startLine': excerptStart,
          'endLine': excerptEnd,
          'score': roundedScore,
        }),
      }),
    );
  }

  static List<String> _splitLines(String text) {
    final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    return normalized.split('\n');
  }

  static String _normalizeLine(String line) {
    return line.trim().replaceAll(_whitespaceRun, ' ');
  }

  static Set<String> _extractTokens(List<String> normalizedLines) {
    final tokens = <String>{};
    for (final line in normalizedLines) {
      if (line.isEmpty) {
        continue;
      }
      var matchedAny = false;
      for (final match in _wordTokenPattern.allMatches(line)) {
        final token = match.group(0);
        if (token != null && token.isNotEmpty) {
          tokens.add(token);
          matchedAny = true;
        }
      }
      if (!matchedAny) {
        for (final part in line.split(' ')) {
          if (part.isNotEmpty) {
            tokens.add(part);
          }
        }
      }
    }
    return tokens;
  }

  static double _jaccardSimilarity(Set<String> a, Set<String> b) {
    if (a.isEmpty && b.isEmpty) {
      return 1.0;
    }
    if (a.isEmpty || b.isEmpty) {
      return 0.0;
    }
    var intersection = 0;
    for (final item in a) {
      if (b.contains(item)) {
        intersection += 1;
      }
    }
    final union = a.length + b.length - intersection;
    return union == 0 ? 0.0 : intersection / union;
  }
}
