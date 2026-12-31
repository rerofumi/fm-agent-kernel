import '../domain/board_card.dart';

/// Kanban card implementation / review and task-decomposition prompts ([D-2014] §3).
///
/// Extracted verbatim from `AgentPrompts` in `agent_runtime` (the core
/// originals remain unchanged until the WP-3 purge); every method below
/// preserves the exact signatures and wording of the source originals.
abstract final class KanbanPrompts {
  /// Builds a conflict-resolution notice when a card workspace contains
  /// unresolved Jujutsu First-Class Conflicts after mainline rebase ([D-001]).
  static String buildRebaseConflictNotice(BoardCard card) {
    if (!card.hasConflicts) {
      return '';
    }
    final buf = StringBuffer()
      ..writeln('## Unresolved Rebase Conflicts (Action Required)')
      ..writeln(
        'This card workspace was rebased onto the latest mainline base and currently has unresolved Jujutsu First-Class Conflicts.',
      );
    if (card.conflictedFiles.isNotEmpty) {
      buf.writeln('Conflicted files:');
      for (final file in card.conflictedFiles) {
        buf.writeln('- `$file`');
      }
    }
    buf.writeln(
      'Inspect and resolve all Jujutsu conflict markers (`<<<<<<<`, `%%%%%%%`, `+++++++`, `>>>>>>>`) in the workspace, '
      'verify the build and tests pass cleanly, and then finish your turn.',
    );
    return buf.toString().trimRight();
  }

  /// Builds the structured initial/rework prompt injected into an automated `card:<cardId>` implementation turn ([D-910]).
  static String buildCardImplementationPrompt({
    required BoardCard card,
    String? latestReworkComment,
    bool isExternalRepo = false,
  }) {
    final buf = StringBuffer()
      ..writeln('# Assigned Board Card: ${card.cardId}')
      ..writeln('Title: ${card.title}')
      ..writeln();
    if (card.description.trim().isNotEmpty) {
      buf
        ..writeln('## Description')
        ..writeln(card.description.trim())
        ..writeln();
    }
    if (card.acceptanceCriteria.trim().isNotEmpty) {
      buf
        ..writeln('## Acceptance Criteria')
        ..writeln(card.acceptanceCriteria.trim())
        ..writeln();
    }
    if (isExternalRepo) {
      buf
        ..writeln('## Workspace Instructions')
        ..writeln(
          'You are operating inside an isolated Jujutsu workspace for target repository `${card.targetWorkspaceDir}` mounted at `/workspace`. '
          'Implement the required changes and verify them with tests.',
        )
        ..writeln();
    } else {
      buf
        ..writeln('## Workspace & Artifacts Instructions')
        ..writeln(
          'You are operating inside an isolated Jujutsu workspace mounted at `/workspace`. '
          'You may store optional non-code artifacts under `/workspace/board/cards/${card.cardId}/artifacts/`. '
          'Do NOT attempt to edit `card.md` directly (protected by kernel VFS ACL).',
        )
        ..writeln();
    }
    if (card.hasConflicts) {
      buf
        ..writeln(buildRebaseConflictNotice(card))
        ..writeln();
    }
    if (latestReworkComment != null && latestReworkComment.trim().isNotEmpty) {
      buf
        ..writeln('## Rework Feedback (Attempt ${card.reworkCount}/${card.maxReworks})')
        ..writeln(latestReworkComment.trim())
        ..writeln()
        ..writeln(
          'Address all rework feedback thoroughly before finishing. '
          'Do NOT call `kanban_board_transition` to mark this card `done` (or `review`) and do NOT use `sys_request_input` to ask a reviewer to approve it; '
          'finish with a concise summary of verified changes so the system automatically advances the card to `review` for independent review.',
        );
    } else {
      buf.writeln(
        'Complete the implementation cleanly. If you require a user decision, call `sys_request_input`. '
        'If blocked, call `sys_report_blocked`. Otherwise finish with a concise summary of verified changes — '
        'do NOT call `kanban_board_transition` to mark this card `done` (or `review`) and do NOT use `sys_request_input` to ask a reviewer to approve it; '
        'ending your turn automatically advances the card to `review` for independent review.',
      );
    }
    return buf.toString().trimRight();
  }

  /// Builds the structured prompt injected into an automated independent `card:<cardId>:review` turn ([D-910]).
  static String buildCardReviewPrompt({
    required BoardCard card,
    String diffSummary = '',
  }) {
    final implementers = card.implementedByPersonaIds.isEmpty
        ? 'none recorded'
        : card.implementedByPersonaIds.join(', ');
    final buf = StringBuffer()
      ..writeln('# Independent Review Request: ${card.cardId}')
      ..writeln('Title: ${card.title}')
      ..writeln('Implemented by: $implementers')
      ..writeln();
    if (card.description.trim().isNotEmpty) {
      buf
        ..writeln('## Description')
        ..writeln(card.description.trim())
        ..writeln();
    }
    if (card.acceptanceCriteria.trim().isNotEmpty) {
      buf
        ..writeln('## Acceptance Criteria')
        ..writeln(card.acceptanceCriteria.trim())
        ..writeln();
    }
    if (diffSummary.trim().isNotEmpty) {
      buf
        ..writeln('## Workspace Diff Summary')
        ..writeln('```')
        ..writeln(diffSummary.trim())
        ..writeln('```')
        ..writeln();
    }
    buf.writeln(
      'Review the workspace changes carefully against the acceptance criteria without directly modifying source files. '
      'Do NOT finish with text-only findings: before ending your turn, you MUST call `kanban_board_transition` once — '
      'either `kanban_board_transition(cardId: "${card.cardId}", toState: "done", comment: "<approval summary and verified evidence>")` if all acceptance criteria are satisfied, '
      'or `kanban_board_transition(cardId: "${card.cardId}", toState: "in_progress", comment: "<concrete rework instructions>")` if changes are required.',
    );
    return buf.toString().trimRight();
  }

  /// Builds the single structured follow-up reminder injected when an automated
  /// reviewer ended its turn with text findings without calling `kanban_board_transition` ([D-1510], [D-2216]).
  static String buildCardReviewDecisionReminderPrompt({
    required String cardId,
  }) {
    return '直前のターンでレビュー所見が出力されましたが、`kanban_board_transition` が呼ばれていないため '
        'カード "$cardId" が `review` に留まっています。'
        '今すぐ `kanban_board_transition`（`cardId: "$cardId"`, `toState: "done"` または `"in_progress"`, '
        '`comment: "<判定要約と根拠>"`）を 1 回呼び出して判定を確定してください。';
  }

  /// Immutable Segment 0 instruction for short-lived read-only task decomposition sessions ([D-1408]).
  static const String taskDecompositionSystemInstruction = '''
You are performing a short-lived, strictly read-only requirement analysis and task decomposition inside FM Agent OS.
You have read-only access to `/workspace` (`sys_glob`, `sys_grep`, `sys_read_lines`, `sys_jj_status`, `sys_jj_log`, `sys_jj_diff`).
You CANNOT modify files, run shell commands, spawn sub-agents, or create/mutate Kanban cards directly.
Inspect only the relevant files needed to understand the codebase architecture, then output ONLY a valid JSON object matching the requested schema (no prose outside the JSON block).
''';

  /// Builds the structured user prompt for task decomposition preview generation ([D-1408]).
  static String buildTaskDecompositionPrompt({
    String? requirementText,
    BoardCard? sourceCard,
    required List<Map<String, dynamic>> availablePersonas,
    required bool isBotMode,
  }) {
    final buf = StringBuffer()
      ..writeln('# Task Decomposition Analysis Request')
      ..writeln();

    if (sourceCard != null) {
      buf
        ..writeln('## Source Card (${sourceCard.cardId})')
        ..writeln('Title: ${sourceCard.title}');
      if (sourceCard.description.trim().isNotEmpty) {
        buf
          ..writeln('Description:')
          ..writeln(sourceCard.description.trim());
      }
      if (sourceCard.acceptanceCriteria.trim().isNotEmpty) {
        buf
          ..writeln('Acceptance Criteria:')
          ..writeln(sourceCard.acceptanceCriteria.trim());
      }
      buf.writeln();
    }

    if (requirementText != null && requirementText.trim().isNotEmpty) {
      buf
        ..writeln('## Requirement / Goal')
        ..writeln(requirementText.trim())
        ..writeln();
    }

    if (isBotMode && availablePersonas.isNotEmpty) {
      buf.writeln('## Available Team Personas');
      for (final persona in availablePersonas) {
        final id = persona['personaId'] ?? 'default';
        final name = persona['displayName'] ?? id;
        final role = (persona['roleDescription'] as String?)?.trim() ?? '';
        buf.writeln('- `$id` ($name)${role.isEmpty ? '' : ': $role'}');
      }
      buf
        ..writeln(
          'Assign `assigneePersonaId` and an independent `reviewerPersonaId` (MUST differ from `assigneePersonaId`, or `null` for human review).',
        )
        ..writeln();
    } else {
      buf
        ..writeln(
          'Mode A (single-agent mode): set `assigneePersonaId` and `reviewerPersonaId` to `null`.',
        )
        ..writeln();
    }

    buf.writeln('''
## Required Output Format
Inspect the relevant `/workspace` files first using read-only syscalls, then respond with a single JSON object matching this exact schema:
```json
{
  "analysisSummary": "Concise summary of codebase findings and decomposition rationale.",
  "subtasks": [
    {
      "tempId": "sub_1",
      "title": "Concise actionable subtask title",
      "description": "Concrete implementation details grounded in observed files",
      "acceptanceCriteria": "Verifiable completion criteria",
      "assigneePersonaId": "implementer",
      "reviewerPersonaId": "reviewer",
      "stackOnTempId": null
    }
  ]
}
```
Rules:
1. `subtasks` must be a non-empty ordered list (execution order from first to last).
2. `tempId` must be unique within `subtasks`; `stackOnTempId` must either be `null` or reference an earlier `tempId` (no cycles).
3. `reviewerPersonaId` MUST NOT equal `assigneePersonaId`.
4. Return valid JSON only.
''');
    return buf.toString().trimRight();
  }
}
