import 'dart:convert';

import 'package:agent_domain/agent_domain.dart';
import 'package:agent_kernel/agent_kernel.dart';

import '../common/yaml_frontmatter_parser.dart';

/// Reversible YAML Frontmatter + Markdown codec for Mode B/C `card.md` files ([D-903]).
///
/// Guarantees:
/// - Deterministic YAML Frontmatter emission parseable by `package:yaml`.
/// - Exact round-trip of multi-line Markdown sections (including embedded headings)
///   via `<!-- fm-section:... -->` boundary markers, with heading-level fallback
///   when humans manually strip HTML comment markers.
/// - Automatic [SecretRedactor] scrubbing on all text fields during encoding.
final class BoardCardMarkdownCodec {
  const BoardCardMarkdownCodec._();

  static const int currentSchemaVersion = 1;

  static const String _descStart = '<!-- fm-section:description -->';
  static const String _descEnd = '<!-- /fm-section:description -->';
  static const String _acStart = '<!-- fm-section:acceptance_criteria -->';
  static const String _acEnd = '<!-- /fm-section:acceptance_criteria -->';
  static const String _logStart = '<!-- fm-section:discussion_log -->';
  static const String _logEnd = '<!-- /fm-section:discussion_log -->';

  static final RegExp _discussionLineFullPattern = RegExp(
    r'^-\s+`\[([^\]]+)\]`\s+\*\*\[([^:\]]+):([^|\]]+?)\s*\|\s*([^|\]]+?)\s*\|\s*(.*?)\s*->\s*(.*?)\]\*\*(?:\s(.*))?$',
  );
  static final RegExp _discussionLineToOnlyPattern = RegExp(
    r'^-\s+`\[([^\]]+)\]`\s+\*\*\[([^:\]]+):([^|\]]+?)\s*\|\s*([^>\]]+?)\s*->\s*(.*?)\]\*\*(?:\s(.*))?$',
  );
  static final RegExp _discussionLineEventOnlyPattern = RegExp(
    r'^-\s+`\[([^\]]+)\]`\s+\*\*\[([^:\]]+):([^|\]]+?)\s*\|\s*([^\]]+?)\]\*\*(?:\s(.*))?$',
  );

  /// Returns a deep-copied [BoardCard] with all human-readable text fields
  /// scrubbed by [redactor] ([D-903] §2.2).
  static BoardCard redactCard(
    BoardCard card, {
    SecretRedactor? redactor,
  }) {
    final effectiveRedactor = redactor ?? SecretRedactor();
    final redactedPending = card.pendingInput == null
        ? null
        : PendingInputPrompt(
            question: effectiveRedactor.redactString(card.pendingInput!.question),
            options: card.pendingInput!.options
                .map(effectiveRedactor.redactString)
                .toList(growable: false),
            contextSummary: effectiveRedactor.redactString(
              card.pendingInput!.contextSummary,
            ),
            sessionKey: card.pendingInput!.sessionKey,
            escalationReason: card.pendingInput!.escalationReason,
            requestedAtUtc: card.pendingInput!.requestedAtUtc,
          );

    final redactedLog = card.discussionLog
        .map(
          (entry) => BoardDiscussionEntry(
            timestampUtc: entry.timestampUtc,
            actorType: entry.actorType,
            actorId: entry.actorId,
            eventKind: entry.eventKind,
            fromState: entry.fromState,
            toState: entry.toState,
            message: effectiveRedactor.redactString(entry.message),
          ),
        )
        .toList(growable: false);

    return card.copyWith(
      title: effectiveRedactor.redactString(card.title),
      pendingInput: redactedPending,
      clearPendingInput: redactedPending == null,
      diagnosticReason: card.diagnosticReason == null
          ? null
          : effectiveRedactor.redactString(card.diagnosticReason!),
      clearDiagnosticReason: card.diagnosticReason == null,
      description: effectiveRedactor.redactString(card.description),
      acceptanceCriteria: effectiveRedactor.redactString(
        card.acceptanceCriteria,
      ),
      discussionLog: redactedLog,
      originChatContextId: card.originChatContextId == null
          ? null
          : effectiveRedactor.redactString(card.originChatContextId!),
      clearOriginChatContextId: card.originChatContextId == null,
      originPersonaId: card.originPersonaId == null
          ? null
          : effectiveRedactor.redactString(card.originPersonaId!),
      clearOriginPersonaId: card.originPersonaId == null,
      decomposedFromCardId: card.decomposedFromCardId == null
          ? null
          : effectiveRedactor.redactString(card.decomposedFromCardId!),
      clearDecomposedFromCardId: card.decomposedFromCardId == null,
      integratedBy: card.integratedBy == null
          ? null
          : effectiveRedactor.redactString(card.integratedBy!),
      clearIntegratedBy: card.integratedBy == null,
    );
  }

  /// Encodes [card] into deterministic YAML Frontmatter + Markdown (`card.md`).
  static String encode(
    BoardCard card, {
    SecretRedactor? redactor,
  }) {
    final safe = redactCard(card, redactor: redactor);
    final buf = StringBuffer()
      ..writeln('---')
      ..writeln('schemaVersion: $currentSchemaVersion')
      ..writeln('cardId: ${_yamlScalar(safe.cardId)}')
      ..writeln('title: ${_yamlScalar(safe.title)}')
      ..writeln('state: ${safe.state.wireValue}')
      ..writeln('sortOrder: ${safe.sortOrder}')
      ..writeln(
        'originChatContextId: ${_yamlNullableScalar(safe.originChatContextId)}',
      )
      ..writeln(
        'originPersonaId: ${_yamlNullableScalar(safe.originPersonaId)}',
      )
      ..writeln(
        'decomposedFromCardId: ${_yamlNullableScalar(safe.decomposedFromCardId)}',
      )
      ..writeln('parentTaskId: ${_yamlNullableScalar(safe.parentTaskId)}')
      ..writeln(
        'targetWorkspaceDir: ${_yamlScalar(safe.targetWorkspaceDir)}',
      )
      ..writeln('workspaceName: ${_yamlScalar(safe.workspaceName)}')
      ..writeln('workspaceRoot: ${_yamlScalar(safe.workspaceRoot)}')
      ..writeln('baseChangeId: ${_yamlScalar(safe.baseChangeId)}')
      ..writeln('workingChangeId: ${_yamlScalar(safe.workingChangeId)}')
      ..writeln('commitId: ${_yamlScalar(safe.commitId)}')
      ..writeln('lastSyncedOpId: ${_yamlNullableScalar(safe.lastSyncedOpId)}')
      ..writeln('hasConflicts: ${safe.hasConflicts}');

    _writeStringList(buf, 'conflictedFiles', safe.conflictedFiles, indent: 0);

    buf
      ..writeln(
        'assigneePersonaId: ${_yamlNullableScalar(safe.assigneePersonaId)}',
      )
      ..writeln(
        'reviewerPersonaId: ${_yamlNullableScalar(safe.reviewerPersonaId)}',
      );

    _writeStringList(
      buf,
      'implementedByPersonaIds',
      safe.implementedByPersonaIds,
      indent: 0,
    );

    buf
      ..writeln('assignedModel: ${_yamlNullableScalar(safe.assignedModel)}')
      ..writeln(
        'assigned_reasoning_effort: ${_yamlNullableScalar(safe.assignedReasoningEffort?.wireValue)}',
      )
      ..writeln('reworkCount: ${safe.reworkCount}')
      ..writeln('maxReworks: ${safe.maxReworks}')
      ..writeln('replanCount: ${safe.replanCount}')
      ..writeln('maxReplans: ${safe.maxReplans}')
      ..writeln('budget:')
      ..writeln(
        '  maxTotalTokens: ${_yamlNullableInt(safe.budget.maxTotalTokens)}',
      )
      ..writeln(
        '  maxUncachedPromptTokens: ${_yamlNullableInt(safe.budget.maxUncachedPromptTokens)}',
      )
      ..writeln(
        '  maxCostMicroUsd: ${_yamlNullableInt(safe.budget.maxCostMicroUsd)}',
      )
      ..writeln('  consumedTotalTokens: ${safe.budget.consumedTotalTokens}')
      ..writeln(
        '  consumedUncachedPromptTokens: ${safe.budget.consumedUncachedPromptTokens}',
      )
      ..writeln('  consumedCostMicroUsd: ${safe.budget.consumedCostMicroUsd}');

    final pending = safe.pendingInput;
    if (pending == null) {
      buf.writeln('pendingInput: null');
    } else {
      buf
        ..writeln('pendingInput:')
        ..writeln('  question: ${_yamlScalar(pending.question)}');
      _writeStringList(buf, 'options', pending.options, indent: 2);
      buf
        ..writeln('  contextSummary: ${_yamlScalar(pending.contextSummary)}')
        ..writeln('  sessionKey: ${_yamlNullableScalar(pending.sessionKey)}')
        ..writeln(
          '  escalationReason: ${_yamlNullableScalar(pending.escalationReason)}',
        )
        ..writeln('  requestedAtUtc: ${_yamlScalar(pending.requestedAtUtc)}');
    }

    buf.writeln(
      'diagnosticReason: ${_yamlNullableScalar(safe.diagnosticReason)}',
    );
    _writeStringList(
      buf,
      'dependsOnCardIds',
      safe.dependsOnCardIds,
      indent: 0,
    );
    buf
      ..writeln('integrationStatus: ${safe.integrationStatus.wireValue}')
      ..writeln(
        'integratedCommitId: ${_yamlNullableScalar(safe.integratedCommitId)}',
      )
      ..writeln(
        'integrationMergeChangeId: ${_yamlNullableScalar(safe.integrationMergeChangeId)}',
      )
      ..writeln(
        'finalizerChangeId: ${_yamlNullableScalar(safe.finalizerChangeId)}',
      )
      ..writeln(
        'finalizerCommitId: ${_yamlNullableScalar(safe.finalizerCommitId)}',
      )
      ..writeln(
        'squashedChangeId: ${_yamlNullableScalar(safe.squashedChangeId)}',
      )
      ..writeln(
        'squashedCommitId: ${_yamlNullableScalar(safe.squashedCommitId)}',
      )
      ..writeln(
        'integratedAtUtc: ${_yamlNullableScalar(safe.integratedAtUtc)}',
      )
      ..writeln('integratedBy: ${_yamlNullableScalar(safe.integratedBy)}')
      ..writeln(
        'integrationOpId: ${_yamlNullableScalar(safe.integrationOpId)}',
      )
      ..writeln('workspaceArchived: ${safe.workspaceArchived}')
      ..writeln('createdAtUtc: ${_yamlScalar(safe.createdAtUtc)}')
      ..writeln('updatedAtUtc: ${_yamlScalar(safe.updatedAtUtc)}')
      ..writeln('---')
      ..writeln('## Description')
      ..writeln()
      ..writeln(_descStart);

    final normDesc = _normalizeNewlines(safe.description);
    if (normDesc.isNotEmpty) {
      buf.writeln(normDesc);
    }
    buf
      ..writeln(_descEnd)
      ..writeln()
      ..writeln('## Acceptance Criteria')
      ..writeln()
      ..writeln(_acStart);

    final normAc = _normalizeNewlines(safe.acceptanceCriteria);
    if (normAc.isNotEmpty) {
      buf.writeln(normAc);
    }
    buf
      ..writeln(_acEnd)
      ..writeln()
      ..writeln('## Discussion Timeline')
      ..writeln()
      ..writeln(_logStart);

    for (final entry in safe.discussionLog) {
      buf.writeln(_formatDiscussionEntry(entry));
    }
    buf.writeln(_logEnd);

    return buf.toString();
  }

  /// Decodes a `card.md` document into a validated [BoardCard].
  ///
  /// Throws [FormatException] when frontmatter is missing/invalid or required
  /// fields fail validation.
  static BoardCard decode(String rawContent) {
    final YamlFrontmatterSplit split;
    try {
      split = YamlFrontmatterParser.split(rawContent);
    } on FormatException {
      throw const FormatException(
        'Unterminated YAML frontmatter block in card.md.',
      );
    }

    if (!split.hasFrontmatter) {
      throw const FormatException(
        'Missing YAML frontmatter opening fence ("---") in card.md.',
      );
    }

    final yamlSource = split.yamlSource ?? '';
    if (yamlSource.trim().isEmpty) {
      throw const FormatException('Empty YAML frontmatter in card.md.');
    }

    final Map<String, dynamic> unwrapped;
    try {
      unwrapped = YamlFrontmatterParser.parseYamlMap(yamlSource);
    } on FormatException catch (e) {
      throw FormatException('Invalid YAML frontmatter in card.md: ${e.message}');
    }

    final rawSchema = unwrapped['schemaVersion'];
    if (rawSchema != null) {
      final schemaInt = rawSchema is int
          ? rawSchema
          : (rawSchema is num && rawSchema == rawSchema.toInt()
              ? rawSchema.toInt()
              : null);
      if (schemaInt == null || schemaInt < 1 || schemaInt > currentSchemaVersion) {
        throw FormatException(
          'Unsupported card.md schemaVersion: $rawSchema.',
        );
      }
    }

    final body = split.bodyMarkdown;

    final description = _extractSection(
          body,
          startMarker: _descStart,
          endMarker: _descEnd,
        ) ??
        _extractHeadingFallback(body, 'Description') ??
        (unwrapped['description'] is String
            ? unwrapped['description'] as String
            : '');

    final acceptanceCriteria = _extractSection(
          body,
          startMarker: _acStart,
          endMarker: _acEnd,
        ) ??
        _extractHeadingFallback(body, 'Acceptance Criteria') ??
        (unwrapped['acceptanceCriteria'] is String
            ? unwrapped['acceptanceCriteria'] as String
            : '');

    final rawLogSection = _extractSection(
          body,
          startMarker: _logStart,
          endMarker: _logEnd,
        ) ??
        _extractHeadingFallback(body, 'Discussion Timeline');

    final fallbackTs = (unwrapped['updatedAtUtc'] is String &&
            (unwrapped['updatedAtUtc'] as String).trim().isNotEmpty)
        ? unwrapped['updatedAtUtc'] as String
        : (unwrapped['createdAtUtc'] is String &&
                (unwrapped['createdAtUtc'] as String).trim().isNotEmpty)
            ? unwrapped['createdAtUtc'] as String
            : DateTime.now().toUtc().toIso8601String();

    final List<Map<String, dynamic>> discussionLogJson;
    if (rawLogSection != null) {
      discussionLogJson = _parseDiscussionSection(
        rawLogSection,
        fallbackTimestampUtc: fallbackTs,
      ).map((e) => e.toJson()).toList(growable: false);
    } else if (unwrapped['discussionLog'] is List) {
      discussionLogJson = (unwrapped['discussionLog'] as List<dynamic>)
          .whereType<Map<dynamic, dynamic>>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList(growable: false);
    } else {
      discussionLogJson = const <Map<String, dynamic>>[];
    }

    final merged = Map<String, dynamic>.from(unwrapped)
      ..['description'] = description
      ..['acceptanceCriteria'] = acceptanceCriteria
      ..['discussionLog'] = discussionLogJson;

    return BoardCard.fromJson(merged);
  }

  static String _formatDiscussionEntry(BoardDiscussionEntry entry) {
    final normMsg = _normalizeNewlines(entry.message);
    final msgLines = const LineSplitter().convert(normMsg);
    final firstLine = msgLines.isEmpty ? '' : msgLines.first;

    final String headerMeta;
    if (entry.fromState != null && entry.toState != null) {
      headerMeta =
          '${entry.actorType}:${entry.actorId} | ${entry.eventKind} | ${entry.fromState} -> ${entry.toState}';
    } else if (entry.fromState != null) {
      headerMeta =
          '${entry.actorType}:${entry.actorId} | ${entry.eventKind} | ${entry.fromState} -> ';
    } else if (entry.toState != null) {
      headerMeta =
          '${entry.actorType}:${entry.actorId} | ${entry.eventKind} -> ${entry.toState}';
    } else {
      headerMeta = '${entry.actorType}:${entry.actorId} | ${entry.eventKind}';
    }

    final buf = StringBuffer()
      ..write('- `[${entry.timestampUtc}]` **[$headerMeta]**');
    if (firstLine.isNotEmpty) {
      buf.write(' $firstLine');
    }
    for (var i = 1; i < msgLines.length; i++) {
      buf
        ..writeln()
        ..write('  ${msgLines[i]}');
    }
    return buf.toString();
  }

  static List<BoardDiscussionEntry> _parseDiscussionSection(
    String rawSection, {
    required String fallbackTimestampUtc,
  }) {
    if (rawSection.trim().isEmpty) {
      return const <BoardDiscussionEntry>[];
    }

    final lines = const LineSplitter().convert(rawSection);
    final entries = <BoardDiscussionEntry>[];

    String? curTs;
    String? curActorType;
    String? curActorId;
    String? curEventKind;
    String? curFromState;
    String? curToState;
    final curMessageLines = <String>[];

    void flushCurrent() {
      if (curTs == null) {
        return;
      }
      entries.add(
        BoardDiscussionEntry(
          timestampUtc: curTs!,
          actorType: curActorType!,
          actorId: curActorId!,
          eventKind: curEventKind!,
          fromState: curFromState,
          toState: curToState,
          message: curMessageLines.join('\n'),
        ),
      );
      curTs = null;
      curActorType = null;
      curActorId = null;
      curEventKind = null;
      curFromState = null;
      curToState = null;
      curMessageLines.clear();
    }

    for (final line in lines) {
      final fullMatch = _discussionLineFullPattern.firstMatch(line);
      if (fullMatch != null) {
        flushCurrent();
        curTs = fullMatch.group(1)!.trim();
        curActorType = fullMatch.group(2)!.trim();
        curActorId = fullMatch.group(3)!.trim();
        curEventKind = fullMatch.group(4)!.trim();
        final rawFrom = fullMatch.group(5)!.trim();
        final rawTo = fullMatch.group(6)!.trim();
        curFromState = rawFrom.isEmpty ? null : rawFrom;
        curToState = rawTo.isEmpty ? null : rawTo;
        curMessageLines.add(fullMatch.group(7) ?? '');
        continue;
      }

      final toOnlyMatch = _discussionLineToOnlyPattern.firstMatch(line);
      if (toOnlyMatch != null) {
        flushCurrent();
        curTs = toOnlyMatch.group(1)!.trim();
        curActorType = toOnlyMatch.group(2)!.trim();
        curActorId = toOnlyMatch.group(3)!.trim();
        curEventKind = toOnlyMatch.group(4)!.trim();
        curFromState = null;
        final rawTo = toOnlyMatch.group(5)!.trim();
        curToState = rawTo.isEmpty ? null : rawTo;
        curMessageLines.add(toOnlyMatch.group(6) ?? '');
        continue;
      }

      final eventOnlyMatch = _discussionLineEventOnlyPattern.firstMatch(line);
      if (eventOnlyMatch != null) {
        flushCurrent();
        curTs = eventOnlyMatch.group(1)!.trim();
        curActorType = eventOnlyMatch.group(2)!.trim();
        curActorId = eventOnlyMatch.group(3)!.trim();
        curEventKind = eventOnlyMatch.group(4)!.trim();
        curFromState = null;
        curToState = null;
        curMessageLines.add(eventOnlyMatch.group(5) ?? '');
        continue;
      }

      if (curTs != null && line.startsWith('  ')) {
        curMessageLines.add(line.substring(2));
        continue;
      }

      final trimmed = line.trim();
      if (trimmed.isEmpty) {
        continue;
      }
      if (trimmed.startsWith('- ')) {
        flushCurrent();
        curTs = fallbackTimestampUtc;
        curActorType = 'human';
        curActorId = 'human';
        curEventKind = 'note';
        curFromState = null;
        curToState = null;
        curMessageLines.add(trimmed.substring(2).trim());
        continue;
      }
      if (curTs != null) {
        curMessageLines.add(line);
      }
    }

    flushCurrent();
    return entries;
  }

  static String? _extractSection(
    String body, {
    required String startMarker,
    required String endMarker,
  }) {
    final startIdx = body.indexOf(startMarker);
    if (startIdx < 0) {
      return null;
    }
    final contentStart = startIdx + startMarker.length;
    final endIdx = body.indexOf(endMarker, contentStart);
    if (endIdx < 0) {
      return null;
    }
    var inner = body.substring(contentStart, endIdx);
    if (inner.startsWith('\n')) {
      inner = inner.substring(1);
    }
    if (inner.endsWith('\n')) {
      inner = inner.substring(0, inner.length - 1);
    }
    return inner;
  }

  static String? _extractHeadingFallback(String body, String headingTitle) {
    final lines = const LineSplitter().convert(body);
    final targetHeading = '## $headingTitle';
    final knownHeadings = const <String>{
      '## Description',
      '## Acceptance Criteria',
      '## Discussion Timeline',
    };

    var startLine = -1;
    for (var i = 0; i < lines.length; i++) {
      if (lines[i].trim() == targetHeading) {
        startLine = i + 1;
        break;
      }
    }
    if (startLine < 0) {
      return null;
    }

    var endLine = lines.length;
    for (var i = startLine; i < lines.length; i++) {
      if (knownHeadings.contains(lines[i].trim())) {
        endLine = i;
        break;
      }
    }

    var slice = lines.sublist(startLine, endLine);
    while (slice.isNotEmpty && slice.first.trim().isEmpty) {
      slice = slice.sublist(1);
    }
    while (slice.isNotEmpty && slice.last.trim().isEmpty) {
      slice = slice.sublist(0, slice.length - 1);
    }
    return slice.join('\n');
  }

  static void _writeStringList(
    StringBuffer buf,
    String key,
    List<String> values, {
    required int indent,
  }) {
    final pad = ' ' * indent;
    if (values.isEmpty) {
      buf.writeln('$pad$key: []');
      return;
    }
    buf.writeln('$pad$key:');
    for (final v in values) {
      buf.writeln('$pad  - ${_yamlScalar(v)}');
    }
  }

  static String _yamlScalar(String value) => jsonEncode(value);

  static String _yamlNullableScalar(String? value) =>
      value == null ? 'null' : jsonEncode(value);

  static String _yamlNullableInt(int? value) =>
      value == null ? 'null' : value.toString();

  static String _normalizeNewlines(String text) =>
      text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
}
