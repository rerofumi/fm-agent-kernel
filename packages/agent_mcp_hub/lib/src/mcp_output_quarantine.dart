import 'package:agent_kernel/agent_kernel.dart';

/// 3-stage quarantine pipeline for untrusted external MCP tool metadata and outputs ([D-2811]):
/// 1. Secret redaction (`SecretRedactor`) across all text & JSON fields.
/// 2. Control-character sanitization (NUL `\x00`, ANSI CSI escapes, Unicode BiDi
///    overrides/isolates) and description/summary length normalization.
/// 3. Explicit untrusted boundary tagging (`<untrusted_mcp_output ...>...</untrusted_mcp_output>`)
///    with closing-tag delimiter breakout escaping and structured quarantine metadata.
class McpOutputQuarantine {
  const McpOutputQuarantine({
    this.maxSummaryChars = defaultMaxSummaryChars,
    this.maxDescriptionChars = defaultMaxDescriptionChars,
  });

  static const int defaultMaxSummaryChars = 200;
  static const int defaultMaxDescriptionChars = 2000;

  static final RegExp _ansiEscapePattern = RegExp(r'\x1B\[[0-9;]*[A-Za-z]');
  static final RegExp _dangerousControlCharsPattern = RegExp(
    r'[\x00\u202A-\u202E\u2066-\u2069]',
  );
  static final RegExp _closingTagPattern = RegExp(
    r'</untrusted_mcp_output>',
    caseSensitive: false,
  );
  static final RegExp _whitespaceCollapsePattern = RegExp(r'\s+');

  final int maxSummaryChars;
  final int maxDescriptionChars;

  /// Applies Stage 1 (secret redaction) and Stage 2 (control-char removal) to [input].
  String sanitizeText(String input, {SecretRedactor? redactor}) {
    if (input.isEmpty) {
      return input;
    }
    var result = redactor == null ? input : redactor.redactString(input);
    result = result.replaceAll(_ansiEscapePattern, '');
    result = result.replaceAll(_dangerousControlCharsPattern, '');
    return result;
  }

  /// Recursively redacts and sanitizes all string values inside JSON-like structures.
  dynamic sanitizeJson(dynamic value, {SecretRedactor? redactor}) {
    final redacted = redactor == null ? value : redactor.redactJson(value);
    return _sanitizeJsonStrings(redacted);
  }

  dynamic _sanitizeJsonStrings(dynamic value) {
    if (value is String) {
      return value
          .replaceAll(_ansiEscapePattern, '')
          .replaceAll(_dangerousControlCharsPattern, '');
    }
    if (value is Map<dynamic, dynamic>) {
      final out = <String, dynamic>{};
      for (final entry in value.entries) {
        out[entry.key.toString()] = _sanitizeJsonStrings(entry.value);
      }
      return out;
    }
    if (value is List<dynamic>) {
      return value.map(_sanitizeJsonStrings).toList(growable: false);
    }
    return value;
  }

  /// Normalizes a tool description into a compact single-line summary capped at [maxSummaryChars] (200).
  String sanitizeSummary(String? raw, {SecretRedactor? redactor}) {
    if (raw == null || raw.isEmpty) {
      return '';
    }
    final cleaned = sanitizeText(raw, redactor: redactor)
        .replaceAll(_whitespaceCollapsePattern, ' ')
        .trim();
    return _truncateChars(cleaned, maxSummaryChars);
  }

  /// Sanitizes a full tool description capped at [maxDescriptionChars] (2000).
  String sanitizeDescription(String? raw, {SecretRedactor? redactor}) {
    if (raw == null || raw.isEmpty) {
      return '';
    }
    final cleaned = sanitizeText(raw, redactor: redactor).trim();
    return _truncateChars(cleaned, maxDescriptionChars);
  }

  /// Wraps untrusted external tool output in explicit `<untrusted_mcp_output>`
  /// boundary tags after redaction, control-char stripping, and delimiter breakout escaping.
  String wrapUntrustedOutput({
    required String serverName,
    required String toolName,
    required String rawText,
    SecretRedactor? redactor,
  }) {
    final safeServer = _sanitizeAttrValue(serverName, redactor: redactor);
    final safeTool = _sanitizeAttrValue(toolName, redactor: redactor);
    final sanitizedBody = sanitizeText(rawText, redactor: redactor).replaceAll(
      _closingTagPattern,
      '&lt;/untrusted_mcp_output&gt;',
    );
    return '<untrusted_mcp_output server="$safeServer" tool="$safeTool">\n'
        '$sanitizedBody\n'
        '</untrusted_mcp_output>';
  }

  /// Produces the lightweight `search_tools` summary entry (no `inputSchema`) ([D-2810], [D-2811]).
  Map<String, dynamic> quarantineToolSummary(
    McpToolDescriptor tool, {
    SecretRedactor? redactor,
  }) {
    return <String, dynamic>{
      'server': sanitizeText(tool.serverName, redactor: redactor),
      'name': sanitizeText(tool.name, redactor: redactor),
      'summary': sanitizeSummary(
        tool.description ?? tool.title ?? '',
        redactor: redactor,
      ),
    };
  }

  /// Produces the `describe_tool` payload with quarantined metadata ([D-2810], [D-2811]).
  Map<String, dynamic> quarantineToolDescriptor(
    McpToolDescriptor tool, {
    required bool approvalRequired,
    SecretRedactor? redactor,
  }) {
    final safeTitle = tool.title == null
        ? null
        : sanitizeSummary(tool.title, redactor: redactor);
    return <String, dynamic>{
      'server': sanitizeText(tool.serverName, redactor: redactor),
      'name': sanitizeText(tool.name, redactor: redactor),
      if (safeTitle != null && safeTitle.isNotEmpty) 'title': safeTitle,
      'description': sanitizeDescription(tool.description, redactor: redactor),
      'inputSchema': sanitizeJson(tool.inputSchema, redactor: redactor)
          as Map<String, dynamic>,
      'approvalRequired': approvalRequired,
      'untrustedMetadata': true,
    };
  }

  /// Produces the quarantined `call_tool` payload with boundary-tagged `content`,
  /// redacted/sanitized `rawContent` and `structuredContent`, and mandatory
  /// `untrustedExternalOutput: true`, `quarantined: true` markers ([D-2811]).
  Map<String, dynamic> quarantineCallOutcome(
    McpCallOutcome outcome, {
    SecretRedactor? redactor,
  }) {
    final wrappedContent = wrapUntrustedOutput(
      serverName: outcome.serverName,
      toolName: outcome.toolName,
      rawText: outcome.contentText,
      redactor: redactor,
    );

    final sanitizedRaw = outcome.rawContent
        .map(
          (item) =>
              sanitizeJson(item, redactor: redactor) as Map<String, dynamic>,
        )
        .toList(growable: false);

    final sanitizedStructured = outcome.structuredContent == null
        ? null
        : sanitizeJson(outcome.structuredContent, redactor: redactor)
              as Map<String, dynamic>;

    return <String, dynamic>{
      'server': outcome.serverName,
      'tool': outcome.toolName,
      'isError': outcome.isError,
      'content': wrappedContent,
      'rawContent': sanitizedRaw,
      'structuredContent': ?sanitizedStructured,
      'untrustedExternalOutput': true,
      'quarantined': true,
    };
  }

  String _sanitizeAttrValue(String raw, {SecretRedactor? redactor}) {
    return sanitizeText(raw, redactor: redactor)
        .replaceAll('"', '&quot;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;');
  }

  static String _truncateChars(String text, int maxChars) {
    if (text.length <= maxChars) {
      return text;
    }
    return text.substring(0, maxChars);
  }
}
