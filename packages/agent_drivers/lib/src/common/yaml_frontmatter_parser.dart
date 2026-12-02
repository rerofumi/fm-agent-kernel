import 'dart:convert';

import 'package:yaml/yaml.dart';

/// Result of splitting a Markdown document into optional YAML frontmatter and body ([D-1208]).
final class YamlFrontmatterSplit {
  const YamlFrontmatterSplit({
    required this.hasFrontmatter,
    this.yamlSource,
    required this.bodyMarkdown,
  });

  final bool hasFrontmatter;
  final String? yamlSource;
  final String bodyMarkdown;
}

/// Shared YAML frontmatter splitter, unwrapper, and parser ([D-1208]).
final class YamlFrontmatterParser {
  const YamlFrontmatterParser._();

  /// Removes a leading UTF-8 BOM (`\uFEFF`) and normalizes `\r\n` / `\r` line endings to `\n`.
  static String stripBomAndNormalizeNewlines(String raw) {
    var text = raw;
    if (text.startsWith('\uFEFF')) {
      text = text.substring(1);
    }
    return text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  }

  /// Splits [rawContent] into optional YAML frontmatter (`---` ... `---`/`...`) and body.
  ///
  /// Throws [FormatException] when an opening fence is present without a closing fence.
  static YamlFrontmatterSplit split(
    String rawContent, {
    bool trimFenceLines = false,
  }) {
    final normalized = stripBomAndNormalizeNewlines(rawContent);
    final lines = const LineSplitter().convert(normalized);
    if (lines.isEmpty) {
      return YamlFrontmatterSplit(
        hasFrontmatter: false,
        bodyMarkdown: normalized,
      );
    }

    final firstLine =
        trimFenceLines ? lines.first.trim() : lines.first.trimRight();
    if (firstLine != '---') {
      return YamlFrontmatterSplit(
        hasFrontmatter: false,
        bodyMarkdown: normalized,
      );
    }

    var closingIndex = -1;
    for (var i = 1; i < lines.length; i++) {
      final line = trimFenceLines ? lines[i].trim() : lines[i].trimRight();
      if (line == '---' || line == '...') {
        closingIndex = i;
        break;
      }
    }
    if (closingIndex < 0) {
      throw const FormatException('Unterminated YAML frontmatter block.');
    }

    final yamlSource = lines.sublist(1, closingIndex).join('\n');
    final body = lines.sublist(closingIndex + 1).join('\n');
    return YamlFrontmatterSplit(
      hasFrontmatter: true,
      yamlSource: yamlSource,
      bodyMarkdown: body,
    );
  }

  /// Iteratively strips one or more leading YAML frontmatter blocks (`---` ... `---`/`...`).
  static String stripAllLeadingFrontmatter(String rawMarkdown) {
    var text = stripBomAndNormalizeNewlines(rawMarkdown);

    while (true) {
      final leadingTrimmed = text.trimLeft();
      if (!leadingTrimmed.startsWith('---')) {
        break;
      }
      final lines = const LineSplitter().convert(leadingTrimmed);
      if (lines.isEmpty || lines.first.trimRight() != '---') {
        break;
      }
      var closingIndex = -1;
      for (var i = 1; i < lines.length; i++) {
        final line = lines[i].trimRight();
        if (line == '---' || line == '...') {
          closingIndex = i;
          break;
        }
      }
      if (closingIndex < 0) {
        // Unterminated forged fence: stop without stripping body content.
        break;
      }
      text = lines.sublist(closingIndex + 1).join('\n');
    }

    return text.replaceFirst(RegExp(r'^\n+'), '');
  }

  /// Recursively unwraps `package:yaml` [YamlMap] / [YamlList] nodes into plain
  /// Dart `Map<String, dynamic>` / `List<dynamic>` safe for JSON & Isolate transfer ([D-219]).
  static dynamic unwrapYamlValue(dynamic value) {
    if (value is YamlMap) {
      final out = <String, dynamic>{};
      for (final entry in value.entries) {
        out[entry.key.toString()] = unwrapYamlValue(entry.value);
      }
      return out;
    }
    if (value is Map) {
      final out = <String, dynamic>{};
      for (final entry in value.entries) {
        out[entry.key.toString()] = unwrapYamlValue(entry.value);
      }
      return out;
    }
    if (value is YamlList) {
      return value.map<dynamic>(unwrapYamlValue).toList(growable: false);
    }
    if (value is List) {
      return value.map<dynamic>(unwrapYamlValue).toList(growable: false);
    }
    if (value == null || value is String || value is num || value is bool) {
      return value;
    }
    return value.toString();
  }

  /// Parses [yamlSource] into a plain Dart `Map<String, dynamic>`.
  ///
  /// Throws [FormatException] on empty YAML (unless [allowEmpty] is `true`),
  /// YAML syntax errors, or non-mapping roots.
  static Map<String, dynamic> parseYamlMap(
    String yamlSource, {
    bool allowEmpty = false,
  }) {
    final cleaned = stripBomAndNormalizeNewlines(yamlSource);
    if (cleaned.trim().isEmpty) {
      if (allowEmpty) {
        return <String, dynamic>{};
      }
      throw const FormatException('Empty YAML frontmatter.');
    }

    final dynamic parsed;
    try {
      parsed = loadYaml(cleaned);
    } on YamlException catch (e) {
      throw FormatException('Invalid YAML frontmatter: ${e.message}');
    } on Object catch (e) {
      throw FormatException('Failed to parse YAML frontmatter: $e');
    }

    if (parsed == null) {
      if (allowEmpty) {
        return <String, dynamic>{};
      }
      throw const FormatException('Empty YAML frontmatter.');
    }

    final unwrapped = unwrapYamlValue(parsed);
    if (unwrapped is! Map<String, dynamic>) {
      throw const FormatException(
        'YAML frontmatter root must be a mapping/object.',
      );
    }
    return unwrapped;
  }
}
