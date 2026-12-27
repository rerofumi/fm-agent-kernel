import 'package:agent_kanban/agent_kanban.dart';
import 'package:test/test.dart';

BoardCard _sampleCard({
  String cardId = 'card_01',
  List<String> implementedByPersonaIds = const <String>['implementer'],
  int reworkCount = 0,
  int maxReworks = 3,
}) {
  return BoardCard(
    cardId: cardId,
    title: 'Sample Card',
    state: BoardCardState.inProgress,
    targetWorkspaceDir: r'C:\repo',
    workspaceRoot: r'C:\repo\.agent_os\ws\card_01',
    description: 'Sample description',
    acceptanceCriteria: '- Must pass tests',
    implementedByPersonaIds: implementedByPersonaIds,
    reworkCount: reworkCount,
    maxReworks: maxReworks,
    createdAtUtc: '2026-12-08T01:00:00.000Z',
  );
}

void main() {
  group('KanbanPrompts ([D-910], [D-1408], [D-1510])', () {
    test('buildCardImplementationPrompt includes card, workspace instructions, and completion guidance', () {
      final prompt = KanbanPrompts.buildCardImplementationPrompt(
        card: _sampleCard(),
      );
      expect(prompt, contains('# Assigned Board Card: card_01'));
      expect(prompt, contains('Title: Sample Card'));
      expect(prompt, contains('## Description'));
      expect(prompt, contains('Sample description'));
      expect(prompt, contains('## Acceptance Criteria'));
      expect(prompt, contains('/workspace/board/cards/card_01/artifacts/'));
      expect(prompt, contains('sys_request_input'));
      expect(prompt, contains('sys_report_blocked'));
      expect(prompt, contains('do NOT call `kanban_board_transition`'));
    });

    test('buildCardImplementationPrompt external repo and rework feedback branches', () {
      final external = KanbanPrompts.buildCardImplementationPrompt(
        card: _sampleCard(),
        isExternalRepo: true,
      );
      expect(external, contains('## Workspace Instructions'));
      expect(external, contains(r'C:\repo'));

      final rework = KanbanPrompts.buildCardImplementationPrompt(
        card: _sampleCard(reworkCount: 1, maxReworks: 3),
        latestReworkComment: 'Fix the failing test',
      );
      expect(rework, contains('## Rework Feedback (Attempt 1/3)'));
      expect(rework, contains('Fix the failing test'));
      expect(rework, contains('Address all rework feedback thoroughly'));
      expect(rework, contains('Do NOT call `kanban_board_transition`'));
    });

    test('buildCardReviewPrompt includes implementers, diff summary, and mandatory kanban_board_transition', () {
      final card = _sampleCard();
      final prompt = KanbanPrompts.buildCardReviewPrompt(
        card: card,
        diffSummary: 'lib/main.dart | 10 +++++++++-',
      );
      expect(prompt, contains('# Independent Review Request: card_01'));
      expect(prompt, contains('Implemented by: implementer'));
      expect(prompt, contains('## Workspace Diff Summary'));
      expect(prompt, contains('lib/main.dart'));
      expect(prompt, contains('kanban_board_transition'));
      expect(prompt, contains('toState: "done"'));
      expect(prompt, contains('toState: "in_progress"'));

      final anonymous = KanbanPrompts.buildCardReviewPrompt(
        card: _sampleCard(implementedByPersonaIds: const <String>[]),
      );
      expect(anonymous, contains('Implemented by: none recorded'));
    });

    test('buildCardReviewDecisionReminderPrompt names the card and kanban_board_transition', () {
      final prompt = KanbanPrompts.buildCardReviewDecisionReminderPrompt(
        cardId: 'card_42',
      );
      expect(prompt, contains('card_42'));
      expect(prompt, contains('kanban_board_transition'));
      expect(prompt, contains('review'));
    });

    test('buildTaskDecompositionPrompt and taskDecompositionSystemInstruction cover bot and single-agent modes', () {
      expect(
        KanbanPrompts.taskDecompositionSystemInstruction,
        contains('strictly read-only'),
      );
      expect(
        KanbanPrompts.taskDecompositionSystemInstruction,
        contains('CANNOT modify files'),
      );

      final botPrompt = KanbanPrompts.buildTaskDecompositionPrompt(
        requirementText: 'Split the epic',
        sourceCard: _sampleCard(),
        availablePersonas: const <Map<String, dynamic>>[
          <String, dynamic>{
            'personaId': 'implementer',
            'displayName': 'Implementer',
            'roleDescription': 'Writes code',
          },
        ],
        isBotMode: true,
      );
      expect(botPrompt, contains('# Task Decomposition Analysis Request'));
      expect(botPrompt, contains('## Source Card (card_01)'));
      expect(botPrompt, contains('## Requirement / Goal'));
      expect(botPrompt, contains('Split the epic'));
      expect(botPrompt, contains('## Available Team Personas'));
      expect(botPrompt, contains('`implementer` (Implementer): Writes code'));
      expect(botPrompt, contains('"analysisSummary"'));
      expect(botPrompt, contains('"subtasks"'));

      final singlePrompt = KanbanPrompts.buildTaskDecompositionPrompt(
        availablePersonas: const <Map<String, dynamic>>[],
        isBotMode: false,
      );
      expect(singlePrompt, contains('Mode A (single-agent mode)'));
      expect(singlePrompt, contains('`assigneePersonaId` and `reviewerPersonaId` to `null`'));
    });
  });
}
