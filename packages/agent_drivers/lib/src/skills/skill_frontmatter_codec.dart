import 'dart:convert';

import 'package:agent_kernel/agent_kernel.dart';

import '../common/yaml_frontmatter_parser.dart';

/// Parsed YAML frontmatter and body of a `SKILL.md` document ([D-806], [D-810]).
class ParsedSkillDocument {
  const ParsedSkillDocument({
    required this.metadata,
    required this.bodyMarkdown,
    required this.maturity,
    required this.version,
    required this.stats,
  });

  /// Unwrapped plain Dart map of all frontmatter keys.
  final Map<String, dynamic> metadata;

  /// Markdown body with any leading YAML frontmatter fence removed.
  final String bodyMarkdown;

  /// Parsed maturity (defaults to [SkillMaturity.verified] for manual skills).
  final SkillMaturity maturity;

  /// Parsed monotonic version (defaults to `1`).
  final int version;

  /// Parsed kernel telemetry stats.
  final SkillTelemetryStats stats;
}

/// Result of parsing a `SKILL.md` document's YAML frontmatter.
class SkillFrontmatterParseResult {
  const SkillFrontmatterParseResult.success(ParsedSkillDocument this.document)
      : ok = true,
        errorMessage = null;

  const SkillFrontmatterParseResult.failure(String this.errorMessage)
      : ok = false,
        document = null;

  final bool ok;
  final ParsedSkillDocument? document;
  final String? errorMessage;
}

/// Deterministic YAML frontmatter codec for `SKILL.md` files ([D-806], [D-810], [D-811]).
///
/// Guarantees:
/// - Strips any LLM-injected leading frontmatter blocks before serialization.
/// - Serializes kernel-controlled fields (`maturity`, `version`, `stats`) deterministically
///   so `package:yaml` always parses them back identically.
final class SkillFrontmatterCodec {
  const SkillFrontmatterCodec._();

  /// Strips one or more leading YAML frontmatter blocks (`---` ... `---`/`...`) from [rawMarkdown].
  ///
  /// Also removes a leading UTF-8 BOM and normalizes line endings to `\n`.
  static String stripLeadingFrontmatter(String rawMarkdown) =>
      YamlFrontmatterParser.stripAllLeadingFrontmatter(rawMarkdown);

  /// Parses YAML frontmatter and body from [rawContent].
  ///
  /// Frontmatter is optional; when omitted, [defaultMaturity] (`verified`) and
  /// empty metadata are returned.
  static SkillFrontmatterParseResult parse(
    String rawContent, {
    SkillMaturity defaultMaturity = SkillMaturity.verified,
  }) {
    final YamlFrontmatterSplit split;
    try {
      split = YamlFrontmatterParser.split(rawContent);
    } on FormatException {
      return const SkillFrontmatterParseResult.failure(
        'Unterminated YAML frontmatter block (missing closing "---").',
      );
    }

    if (!split.hasFrontmatter) {
      return SkillFrontmatterParseResult.success(
        ParsedSkillDocument(
          metadata: const <String, dynamic>{},
          bodyMarkdown: split.bodyMarkdown,
          maturity: defaultMaturity,
          version: 1,
          stats: const SkillTelemetryStats(),
        ),
      );
    }

    final yamlSource = split.yamlSource ?? '';
    final body = split.bodyMarkdown.replaceFirst(RegExp(r'^\n+'), '');

    final Map<String, dynamic> unwrapped;
    try {
      unwrapped = YamlFrontmatterParser.parseYamlMap(
        yamlSource,
        allowEmpty: true,
      );
    } on FormatException catch (e) {
      return SkillFrontmatterParseResult.failure(e.message);
    }

    if (unwrapped.isEmpty) {
      return SkillFrontmatterParseResult.success(
        ParsedSkillDocument(
          metadata: const <String, dynamic>{},
          bodyMarkdown: body,
          maturity: defaultMaturity,
          version: 1,
          stats: const SkillTelemetryStats(),
        ),
      );
    }

    final rawMaturity = unwrapped['maturity'];
    final maturity = rawMaturity is String
        ? (SkillMaturity.tryParse(rawMaturity) ?? defaultMaturity)
        : defaultMaturity;

    final rawVersion = unwrapped['version'];
    final version = rawVersion is num && rawVersion.toInt() >= 1
        ? rawVersion.toInt()
        : 1;

    final rawStats = unwrapped['stats'];
    final stats = rawStats is Map<String, dynamic>
        ? SkillTelemetryStats.fromJson(rawStats)
        : const SkillTelemetryStats();

    return SkillFrontmatterParseResult.success(
      ParsedSkillDocument(
        metadata: unwrapped,
        bodyMarkdown: body,
        maturity: maturity,
        version: version,
        stats: stats,
      ),
    );
  }

  /// Encodes a kernel-controlled `SKILL.md` file with deterministic YAML frontmatter.
  ///
  /// Any leading frontmatter injected inside [bodyMarkdown] is forcibly stripped.
  static String encode({
    required String name,
    required String description,
    required String bodyMarkdown,
    Set<CapRight> requiredCapabilities = const <CapRight>{},
    SkillMaturity maturity = SkillMaturity.tentative,
    int version = 1,
    SkillTelemetryStats stats = const SkillTelemetryStats(),
  }) {
    final cleanBody = stripLeadingFrontmatter(bodyMarkdown).trimRight();
    final sortedCaps = requiredCapabilities.map((c) => c.name).toList()..sort();

    final buf = StringBuffer()
      ..writeln('---')
      ..writeln('name: ${_yamlScalar(name.trim())}')
      ..writeln('description: ${_yamlScalar(description.trim())}')
      ..writeln('maturity: ${maturity.wireValue}')
      ..writeln('version: ${version < 1 ? 1 : version}');

    if (sortedCaps.isNotEmpty) {
      buf.writeln('required_capabilities:');
      for (final cap in sortedCaps) {
        buf.writeln('  - ${_yamlScalar(cap)}');
      }
    }

    buf
      ..writeln('stats:')
      ..writeln('  activated_count: ${stats.activatedCount}')
      ..writeln('  success_count: ${stats.successCount}')
      ..writeln('  rework_count: ${stats.reworkCount}');
    if (stats.lastUsedAtUtc != null && stats.lastUsedAtUtc!.trim().isNotEmpty) {
      buf.writeln('  last_used_at: ${_yamlScalar(stats.lastUsedAtUtc!)}');
    }
    if (stats.lastUpdatedAtUtc != null &&
        stats.lastUpdatedAtUtc!.trim().isNotEmpty) {
      buf.writeln('  last_updated_at: ${_yamlScalar(stats.lastUpdatedAtUtc!)}');
    }
    buf
      ..writeln('---')
      ..writeln()
      ..writeln(cleanBody);

    return buf.toString();
  }

  /// Recursively unwraps `package:yaml` [YamlMap] / [YamlList] nodes into plain
  /// Dart `Map<String, dynamic>` / `List<dynamic>` safe for JSON & Isolate transfer ([D-219]).
  static dynamic unwrapYamlValue(dynamic value) =>
      YamlFrontmatterParser.unwrapYamlValue(value);

  static String _yamlScalar(String value) {
    // Double-quoted JSON string syntax is a strict subset of YAML 1.2 scalars.
    return jsonEncode(value);
  }
}
