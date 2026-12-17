import 'dart:convert';

import 'package:agent_domain/agent_domain.dart';

/// Formatting rule for a YAML frontmatter field in `card.md` ([D-1912]).
enum FrontmatterValueStyle {
  /// Always `jsonEncode` double-quoted string.
  quotedString,

  /// Bare enum wire token (`state` and `integrationStatus` ONLY).
  unquotedWireToken,

  /// `null` literal or `jsonEncode` double-quoted string.
  nullableQuotedString,

  /// Unquoted integer or boolean literal.
  scalarIntOrBool,

  /// Inline `key: []` when empty, or block `  - "..."` list.
  stringList,

  /// Always emitted 6-key indented `budget:` map.
  nestedBudgetMap,

  /// `pendingInput: null` or 6-key indented `pendingInput:` map.
  nestedPendingInputOrNull,
}

/// Declarative mapping between a [BoardCard.toJson] key and its `card.md`
/// YAML frontmatter representation ([D-1912]).
final class BoardCardFrontmatterFieldSpec {
  const BoardCardFrontmatterFieldSpec({
    required this.jsonKey,
    String? yamlKey,
    required this.style,
    this.redactSecretText = false,
  }) : yamlKey = yamlKey ?? jsonKey;

  final String jsonKey;
  final String yamlKey;
  final FrontmatterValueStyle style;
  final bool redactSecretText;
}

/// Single source of truth synchronizing [BoardCard.toJson] keys with `card.md`
/// YAML frontmatter emission and redaction ([D-1912]).
abstract final class BoardCardFrontmatterSchema {
  /// Ordered descriptors matching the exact existing `card.md` frontmatter line
  /// order (all 43 persistent frontmatter keys emitted right after
  /// `schemaVersion: 1`).
  static const List<BoardCardFrontmatterFieldSpec> orderedFields =
      <BoardCardFrontmatterFieldSpec>[
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'cardId',
      style: FrontmatterValueStyle.quotedString,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'title',
      style: FrontmatterValueStyle.quotedString,
      redactSecretText: true,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'state',
      style: FrontmatterValueStyle.unquotedWireToken,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'sortOrder',
      style: FrontmatterValueStyle.scalarIntOrBool,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'originChatContextId',
      style: FrontmatterValueStyle.nullableQuotedString,
      redactSecretText: true,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'originPersonaId',
      style: FrontmatterValueStyle.nullableQuotedString,
      redactSecretText: true,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'decomposedFromCardId',
      style: FrontmatterValueStyle.nullableQuotedString,
      redactSecretText: true,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'parentTaskId',
      style: FrontmatterValueStyle.nullableQuotedString,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'targetWorkspaceDir',
      style: FrontmatterValueStyle.quotedString,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'workspaceName',
      style: FrontmatterValueStyle.quotedString,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'workspaceRoot',
      style: FrontmatterValueStyle.quotedString,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'baseChangeId',
      style: FrontmatterValueStyle.quotedString,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'workingChangeId',
      style: FrontmatterValueStyle.quotedString,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'commitId',
      style: FrontmatterValueStyle.quotedString,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'lastSyncedOpId',
      style: FrontmatterValueStyle.nullableQuotedString,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'hasConflicts',
      style: FrontmatterValueStyle.scalarIntOrBool,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'conflictedFiles',
      style: FrontmatterValueStyle.stringList,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'assigneePersonaId',
      style: FrontmatterValueStyle.nullableQuotedString,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'reviewerPersonaId',
      style: FrontmatterValueStyle.nullableQuotedString,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'implementedByPersonaIds',
      style: FrontmatterValueStyle.stringList,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'assignedModel',
      style: FrontmatterValueStyle.nullableQuotedString,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'assignedReasoningEffort',
      yamlKey: 'assigned_reasoning_effort',
      style: FrontmatterValueStyle.nullableQuotedString,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'reworkCount',
      style: FrontmatterValueStyle.scalarIntOrBool,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'maxReworks',
      style: FrontmatterValueStyle.scalarIntOrBool,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'replanCount',
      style: FrontmatterValueStyle.scalarIntOrBool,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'maxReplans',
      style: FrontmatterValueStyle.scalarIntOrBool,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'budget',
      style: FrontmatterValueStyle.nestedBudgetMap,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'pendingInput',
      style: FrontmatterValueStyle.nestedPendingInputOrNull,
      redactSecretText: true,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'diagnosticReason',
      style: FrontmatterValueStyle.nullableQuotedString,
      redactSecretText: true,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'dependsOnCardIds',
      style: FrontmatterValueStyle.stringList,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'integrationStatus',
      style: FrontmatterValueStyle.unquotedWireToken,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'integratedCommitId',
      style: FrontmatterValueStyle.nullableQuotedString,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'integrationMergeChangeId',
      style: FrontmatterValueStyle.nullableQuotedString,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'finalizerChangeId',
      style: FrontmatterValueStyle.nullableQuotedString,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'finalizerCommitId',
      style: FrontmatterValueStyle.nullableQuotedString,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'squashedChangeId',
      style: FrontmatterValueStyle.nullableQuotedString,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'squashedCommitId',
      style: FrontmatterValueStyle.nullableQuotedString,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'integratedAtUtc',
      style: FrontmatterValueStyle.nullableQuotedString,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'integratedBy',
      style: FrontmatterValueStyle.nullableQuotedString,
      redactSecretText: true,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'integrationOpId',
      style: FrontmatterValueStyle.nullableQuotedString,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'workspaceArchived',
      style: FrontmatterValueStyle.scalarIntOrBool,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'createdAtUtc',
      style: FrontmatterValueStyle.quotedString,
    ),
    BoardCardFrontmatterFieldSpec(
      jsonKey: 'updatedAtUtc',
      style: FrontmatterValueStyle.quotedString,
    ),
  ];

  /// Keys that may be omitted from [BoardCard.toJson] when their value is `null`.
  static const Set<String> optionalWhenNullJsonKeys = <String>{
    'assignedReasoningEffort',
  };

  static final Set<String> mappedJsonKeys = Set<String>.unmodifiable(
    orderedFields.map((spec) => spec.jsonKey),
  );

  static final Set<String> redactedFrontmatterJsonKeys =
      Set<String>.unmodifiable(
    orderedFields
        .where((spec) => spec.redactSecretText)
        .map((spec) => spec.jsonKey),
  );

  /// Verifies that every key in [cardJson] is accounted for by exactly one of:
  /// - [BoardCard.derivedJsonKeys],
  /// - [BoardCard.markdownBodyJsonKeys], or
  /// - [orderedFields] (`jsonKey`).
  ///
  /// Also verifies that no duplicate `jsonKey` or `yamlKey` exists in
  /// [orderedFields] and that every non-optional field in [orderedFields] is
  /// present in [cardJson].
  ///
  /// Throws [StateError] on any coverage mismatch.
  static void assertCompleteSchemaCoverage(Map<String, dynamic> cardJson) {
    final seenJsonKeys = <String>{};
    final seenYamlKeys = <String>{};
    for (final spec in orderedFields) {
      if (!seenJsonKeys.add(spec.jsonKey)) {
        throw StateError(
          'Duplicate jsonKey "${spec.jsonKey}" in BoardCardFrontmatterSchema.',
        );
      }
      if (!seenYamlKeys.add(spec.yamlKey)) {
        throw StateError(
          'Duplicate yamlKey "${spec.yamlKey}" in BoardCardFrontmatterSchema.',
        );
      }
      if (BoardCard.derivedJsonKeys.contains(spec.jsonKey) ||
          BoardCard.markdownBodyJsonKeys.contains(spec.jsonKey)) {
        throw StateError(
          'Field "${spec.jsonKey}" overlaps with BoardCard.derivedJsonKeys or '
          'BoardCard.markdownBodyJsonKeys.',
        );
      }
    }

    final unmappedKeys = <String>[];
    for (final key in cardJson.keys) {
      if (BoardCard.derivedJsonKeys.contains(key) ||
          BoardCard.markdownBodyJsonKeys.contains(key) ||
          seenJsonKeys.contains(key)) {
        continue;
      }
      unmappedKeys.add(key);
    }
    if (unmappedKeys.isNotEmpty) {
      unmappedKeys.sort();
      throw StateError(
        'Unmapped BoardCard.toJson() keys not registered in '
        'BoardCardFrontmatterSchema.orderedFields: ${unmappedKeys.join(', ')}',
      );
    }

    final missingKeys = <String>[];
    for (final spec in orderedFields) {
      if (optionalWhenNullJsonKeys.contains(spec.jsonKey)) {
        continue;
      }
      if (!cardJson.containsKey(spec.jsonKey)) {
        missingKeys.add(spec.jsonKey);
      }
    }
    if (missingKeys.isNotEmpty) {
      throw StateError(
        'BoardCardFrontmatterSchema.orderedFields keys missing from '
        'BoardCard.toJson(): ${missingKeys.join(', ')}',
      );
    }
  }

  /// Writes a single schema-described frontmatter field into [buf].
  static void writeField(
    StringBuffer buf,
    BoardCardFrontmatterFieldSpec spec,
    Object? value,
  ) {
    switch (spec.style) {
      case FrontmatterValueStyle.quotedString:
        buf.writeln('${spec.yamlKey}: ${yamlScalar(value as String)}');
      case FrontmatterValueStyle.unquotedWireToken:
        buf.writeln('${spec.yamlKey}: ${value as String}');
      case FrontmatterValueStyle.nullableQuotedString:
        buf.writeln(
          '${spec.yamlKey}: ${yamlNullableScalar(value as String?)}',
        );
      case FrontmatterValueStyle.scalarIntOrBool:
        buf.writeln('${spec.yamlKey}: $value');
      case FrontmatterValueStyle.stringList:
        final list = (value as List<dynamic>).cast<String>();
        writeStringList(buf, spec.yamlKey, list, indent: 0);
      case FrontmatterValueStyle.nestedBudgetMap:
        final budget = Map<String, dynamic>.from(value! as Map);
        buf
          ..writeln('${spec.yamlKey}:')
          ..writeln(
            '  maxTotalTokens: ${yamlNullableInt(budget['maxTotalTokens'] as int?)}',
          )
          ..writeln(
            '  maxUncachedPromptTokens: ${yamlNullableInt(budget['maxUncachedPromptTokens'] as int?)}',
          )
          ..writeln(
            '  maxCostMicroUsd: ${yamlNullableInt(budget['maxCostMicroUsd'] as int?)}',
          )
          ..writeln(
            '  consumedTotalTokens: ${budget['consumedTotalTokens']}',
          )
          ..writeln(
            '  consumedUncachedPromptTokens: ${budget['consumedUncachedPromptTokens']}',
          )
          ..writeln(
            '  consumedCostMicroUsd: ${budget['consumedCostMicroUsd']}',
          );
      case FrontmatterValueStyle.nestedPendingInputOrNull:
        if (value == null) {
          buf.writeln('${spec.yamlKey}: null');
        } else {
          final pending = Map<String, dynamic>.from(value as Map);
          final options =
              (pending['options'] as List<dynamic>).cast<String>();
          buf
            ..writeln('${spec.yamlKey}:')
            ..writeln(
              '  question: ${yamlScalar(pending['question'] as String)}',
            );
          writeStringList(buf, 'options', options, indent: 2);
          buf
            ..writeln(
              '  contextSummary: ${yamlScalar(pending['contextSummary'] as String)}',
            )
            ..writeln(
              '  sessionKey: ${yamlNullableScalar(pending['sessionKey'] as String?)}',
            )
            ..writeln(
              '  escalationReason: ${yamlNullableScalar(pending['escalationReason'] as String?)}',
            )
            ..writeln(
              '  requestedAtUtc: ${yamlScalar(pending['requestedAtUtc'] as String)}',
            );
        }
    }
  }

  /// Writes any unmapped extra key deterministically at the end of frontmatter
  /// so a newly added `BoardCard` field can never be silently dropped.
  static void writeGenericExtraField(
    StringBuffer buf,
    String key,
    Object? value, {
    int indent = 0,
  }) {
    final pad = ' ' * indent;
    if (value == null) {
      buf.writeln('$pad$key: null');
    } else if (value is String) {
      buf.writeln('$pad$key: ${yamlScalar(value)}');
    } else if (value is num || value is bool) {
      buf.writeln('$pad$key: $value');
    } else if (value is List) {
      if (value.isEmpty) {
        buf.writeln('$pad$key: []');
      } else {
        buf.writeln('$pad$key:');
        for (final item in value) {
          if (item == null) {
            buf.writeln('$pad  - null');
          } else if (item is String) {
            buf.writeln('$pad  - ${yamlScalar(item)}');
          } else if (item is num || item is bool) {
            buf.writeln('$pad  - $item');
          } else {
            buf.writeln('$pad  - ${jsonEncode(item)}');
          }
        }
      }
    } else if (value is Map) {
      final entries = value.entries.toList()
        ..sort((a, b) => a.key.toString().compareTo(b.key.toString()));
      if (entries.isEmpty) {
        buf.writeln('$pad$key: {}');
      } else {
        buf.writeln('$pad$key:');
        for (final entry in entries) {
          writeGenericExtraField(
            buf,
            entry.key.toString(),
            entry.value,
            indent: indent + 2,
          );
        }
      }
    } else {
      buf.writeln('$pad$key: ${yamlScalar(value.toString())}');
    }
  }

  /// Normalizes YAML frontmatter keys whose `yamlKey` differs from `jsonKey`
  /// (e.g., `assigned_reasoning_effort` -> `assignedReasoningEffort`).
  static Map<String, dynamic> normalizeYamlKeysToJson(
    Map<String, dynamic> rawFrontmatter,
  ) {
    final normalized = Map<String, dynamic>.from(rawFrontmatter);
    for (final spec in orderedFields) {
      if (spec.yamlKey != spec.jsonKey &&
          normalized.containsKey(spec.yamlKey) &&
          !normalized.containsKey(spec.jsonKey)) {
        normalized[spec.jsonKey] = normalized[spec.yamlKey];
      }
    }
    return normalized;
  }

  static void writeStringList(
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
      buf.writeln('$pad  - ${yamlScalar(v)}');
    }
  }

  static String yamlScalar(String value) => jsonEncode(value);

  static String yamlNullableScalar(String? value) =>
      value == null ? 'null' : jsonEncode(value);

  static String yamlNullableInt(int? value) =>
      value == null ? 'null' : value.toString();
}
