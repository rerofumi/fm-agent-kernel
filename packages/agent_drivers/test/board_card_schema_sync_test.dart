import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

void main() {
  group('BoardCardFrontmatterSchema & BoardCardMarkdownCodec sync ([D-1912])', () {
    BoardCard buildFullyPopulatedCard({
      ReasoningEffort? assignedReasoningEffort = ReasoningEffort.high,
    }) {
      return BoardCard(
        cardId: 'card_sync_01',
        title: 'Sync schema verification',
        state: BoardCardState.review,
        sortOrder: 7,
        originChatContextId: 'chat_ctx_01',
        originPersonaId: 'lead',
        decomposedFromCardId: 'card_epic_00',
        parentTaskId: 'card_parent_00',
        targetWorkspaceDir: 'C:/repo',
        workspaceName: 'ws-card-card_sync_01',
        workspaceRoot: 'C:/repo/.agent_os/workspaces/ws-card-card_sync_01',
        baseChangeId: 'kkkkkkkkkkkk',
        workingChangeId: 'llllllllllll',
        commitId: '1234567890abcdef1234567890abcdef12345678',
        lastSyncedOpId: 'op_0001',
        hasConflicts: true,
        conflictedFiles: const <String>['lib/a.dart', 'lib/b.dart'],
        assigneePersonaId: 'implementer',
        reviewerPersonaId: 'reviewer',
        implementedByPersonaIds: const <String>['implementer', 'helper'],
        assignedModel: 'openai/gpt-5',
        assignedReasoningEffort: assignedReasoningEffort,
        reworkCount: 1,
        maxReworks: 3,
        replanCount: 1,
        maxReplans: 2,
        budget: const CardBudget(
          maxTotalTokens: 100000,
          maxUncachedPromptTokens: 50000,
          maxCostMicroUsd: 250000,
          consumedTotalTokens: 1234,
          consumedUncachedPromptTokens: 567,
          consumedCostMicroUsd: 890,
        ),
        pendingInput: PendingInputPrompt(
          question: 'Proceed with release?',
          options: <String>['Yes', 'No'],
          contextSummary: 'All checks green',
          sessionKey: 'card:card_sync_01',
          escalationReason: 'MANUAL_GATE',
          requestedAtUtc: '2026-12-17T01:02:03Z',
        ),
        diagnosticReason: 'AUTO_REVIEW_PENDING',
        dependsOnCardIds: const <String>['card_dep_1', 'card_dep_2'],
        integrationStatus: BoardIntegrationStatus.integrated,
        integratedCommitId: 'abcdef1234567890abcdef1234567890abcdef12',
        integrationMergeChangeId: 'mmmmmmmmmmmm',
        finalizerChangeId: 'nnnnnnnnnnnn',
        finalizerCommitId: 'fedcba0987654321fedcba0987654321fedcba09',
        squashedChangeId: 'oooooooooooo',
        squashedCommitId: '00112233445566778899aabbccddeeff00112233',
        integratedAtUtc: '2026-12-17T02:00:00Z',
        integratedBy: 'integrator',
        integrationOpId: 'op_0002',
        workspaceArchived: true,
        description: 'Line 1\n## Subheading\nLine 2',
        acceptanceCriteria: '- Criterion A\n- Criterion B',
        discussionLog: const <BoardDiscussionEntry>[
          BoardDiscussionEntry(
            timestampUtc: '2026-12-17T01:00:00Z',
            actorType: 'persona',
            actorId: 'implementer',
            eventKind: 'transition',
            fromState: 'in_progress',
            toState: 'in_review',
            message: 'Ready for review\nDetails line 2',
          ),
        ],
        createdAtUtc: '2026-12-17T00:00:00Z',
        updatedAtUtc: '2026-12-17T02:00:00Z',
      );
    }

    test('assertCompleteSchemaCoverage covers 100% of BoardCard.toJson() keys (non-null and null effort)', () {
      expect(BoardCardFrontmatterSchema.orderedFields.length, 43);

      final fullJson = buildFullyPopulatedCard().toJson();
      expect(
        () => BoardCardFrontmatterSchema.assertCompleteSchemaCoverage(fullJson),
        returnsNormally,
      );

      final nullEffortJson =
          buildFullyPopulatedCard(assignedReasoningEffort: null).toJson();
      expect(
        () => BoardCardFrontmatterSchema.assertCompleteSchemaCoverage(
          nullEffortJson,
        ),
        returnsNormally,
      );

      // Contract guard: any newly added unmapped field in BoardCard.toJson() must fail immediately.
      final withUnmapped = Map<String, dynamic>.from(fullJson)
        ..['unregisteredFutureField'] = 'value';
      expect(
        () => BoardCardFrontmatterSchema.assertCompleteSchemaCoverage(
          withUnmapped,
        ),
        throwsStateError,
      );
    });

    test('encode emits exact byte-for-byte frontmatter order, styles, and Discussion Timeline, and round-trips losslessly', () {
      final card = buildFullyPopulatedCard(
        assignedReasoningEffort: ReasoningEffort.high,
      );
      final encoded = BoardCardMarkdownCodec.encode(card);

      const expected = '''---
schemaVersion: 1
cardId: "card_sync_01"
title: "Sync schema verification"
state: review
sortOrder: 7
originChatContextId: "chat_ctx_01"
originPersonaId: "lead"
decomposedFromCardId: "card_epic_00"
parentTaskId: "card_parent_00"
targetWorkspaceDir: "C:/repo"
workspaceName: "ws-card-card_sync_01"
workspaceRoot: "C:/repo/.agent_os/workspaces/ws-card-card_sync_01"
baseChangeId: "kkkkkkkkkkkk"
workingChangeId: "llllllllllll"
commitId: "1234567890abcdef1234567890abcdef12345678"
lastSyncedOpId: "op_0001"
hasConflicts: true
conflictedFiles:
  - "lib/a.dart"
  - "lib/b.dart"
assigneePersonaId: "implementer"
reviewerPersonaId: "reviewer"
implementedByPersonaIds:
  - "implementer"
  - "helper"
assignedModel: "openai/gpt-5"
assigned_reasoning_effort: "high"
reworkCount: 1
maxReworks: 3
replanCount: 1
maxReplans: 2
budget:
  maxTotalTokens: 100000
  maxUncachedPromptTokens: 50000
  maxCostMicroUsd: 250000
  consumedTotalTokens: 1234
  consumedUncachedPromptTokens: 567
  consumedCostMicroUsd: 890
pendingInput:
  question: "Proceed with release?"
  options:
    - "Yes"
    - "No"
  contextSummary: "All checks green"
  sessionKey: "card:card_sync_01"
  escalationReason: "MANUAL_GATE"
  requestedAtUtc: "2026-12-17T01:02:03Z"
diagnosticReason: "AUTO_REVIEW_PENDING"
dependsOnCardIds:
  - "card_dep_1"
  - "card_dep_2"
integrationStatus: integrated
integratedCommitId: "abcdef1234567890abcdef1234567890abcdef12"
integrationMergeChangeId: "mmmmmmmmmmmm"
finalizerChangeId: "nnnnnnnnnnnn"
finalizerCommitId: "fedcba0987654321fedcba0987654321fedcba09"
squashedChangeId: "oooooooooooo"
squashedCommitId: "00112233445566778899aabbccddeeff00112233"
integratedAtUtc: "2026-12-17T02:00:00Z"
integratedBy: "integrator"
integrationOpId: "op_0002"
workspaceArchived: true
createdAtUtc: "2026-12-17T00:00:00Z"
updatedAtUtc: "2026-12-17T02:00:00Z"
---
## Description

<!-- fm-section:description -->
Line 1
## Subheading
Line 2
<!-- /fm-section:description -->

## Acceptance Criteria

<!-- fm-section:acceptance_criteria -->
- Criterion A
- Criterion B
<!-- /fm-section:acceptance_criteria -->

## Discussion Timeline

<!-- fm-section:discussion_log -->
- `[2026-12-17T01:00:00Z]` **[persona:implementer | transition | in_progress -> in_review]** Ready for review
  Details line 2
<!-- /fm-section:discussion_log -->
''';

      expect(encoded, equals(expected));

      final decoded = BoardCardMarkdownCodec.decode(encoded);
      expect(decoded.toJson(), equals(card.toJson()));

      final nullEffortCard = buildFullyPopulatedCard(
        assignedReasoningEffort: null,
      );
      final encodedNullEffort = BoardCardMarkdownCodec.encode(nullEffortCard);
      expect(encodedNullEffort, contains('assigned_reasoning_effort: null\n'));
      final decodedNullEffort = BoardCardMarkdownCodec.decode(encodedNullEffort);
      expect(decodedNullEffort.assignedReasoningEffort, isNull);
    });

    test('redactCard scrubs all 10 secret-bearing fields (7 frontmatter + 3 body)', () {
      const secret = 'sk-proj-1234567890abcdef1234567890abcdef';
      final card = buildFullyPopulatedCard().copyWith(
        title: 'Title $secret',
        originChatContextId: 'ctx_$secret',
        originPersonaId: 'persona_$secret',
        decomposedFromCardId: 'card_$secret',
        diagnosticReason: 'diag $secret',
        integratedBy: 'user_$secret',
        pendingInput: PendingInputPrompt(
          question: 'Q $secret',
          options: <String>['Opt $secret'],
          contextSummary: 'Sum $secret',
          sessionKey: 'card:card_sync_01',
          escalationReason: 'GATE',
          requestedAtUtc: '2026-12-17T01:02:03Z',
        ),
        description: 'Desc $secret',
        acceptanceCriteria: 'AC $secret',
        discussionLog: const <BoardDiscussionEntry>[
          BoardDiscussionEntry(
            timestampUtc: '2026-12-17T01:00:00Z',
            actorType: 'human',
            actorId: 'user',
            eventKind: 'comment',
            message: 'Msg $secret',
          ),
        ],
      );

      final redacted = BoardCardMarkdownCodec.redactCard(
        card,
        redactor: SecretRedactor(),
      );

      expect(redacted.title, isNot(contains(secret)));
      expect(redacted.originChatContextId, isNot(contains(secret)));
      expect(redacted.originPersonaId, isNot(contains(secret)));
      expect(redacted.decomposedFromCardId, isNot(contains(secret)));
      expect(redacted.diagnosticReason, isNot(contains(secret)));
      expect(redacted.integratedBy, isNot(contains(secret)));
      expect(redacted.pendingInput!.question, isNot(contains(secret)));
      expect(redacted.pendingInput!.options.first, isNot(contains(secret)));
      expect(redacted.pendingInput!.contextSummary, isNot(contains(secret)));
      expect(redacted.description, isNot(contains(secret)));
      expect(redacted.acceptanceCriteria, isNot(contains(secret)));
      expect(redacted.discussionLog.first.message, isNot(contains(secret)));

      expect(
        BoardCardFrontmatterSchema.redactedFrontmatterJsonKeys,
        equals(<String>{
          'title',
          'originChatContextId',
          'originPersonaId',
          'decomposedFromCardId',
          'pendingInput',
          'diagnosticReason',
          'integratedBy',
        }),
      );
    });
  });
}
