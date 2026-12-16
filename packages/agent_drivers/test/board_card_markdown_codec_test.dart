import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

void main() {
  group('BoardCardMarkdownCodec mainline extensions ([D-1801], [D-1803])', () {
    test('maintains currentSchemaVersion == 1 and round-trips all 12 new fields',
        () {
      expect(BoardCardMarkdownCodec.currentSchemaVersion, equals(1));

      final card = BoardCard(
        cardId: 'card_codec_01',
        title: 'Implement mainline merge',
        state: BoardCardState.done,
        targetWorkspaceDir: '/repo/target',
        workspaceRoot: '/repo/target/.agent_os/ws/card_card_codec_01',
        baseChangeId: 'kkkkkkkkkkkk',
        workingChangeId: 'llllllllllll',
        commitId: '1111111111111111111111111111111111111111',
        dependsOnCardIds: const <String>['card_plan', 'card_dep_1', 'card_plan'],
        integrationStatus: BoardIntegrationStatus.integrated,
        integratedCommitId: '2222222222222222222222222222222222222222',
        integrationMergeChangeId: 'mmmmmmmmmmmm',
        finalizerChangeId: 'nnnnnnnnnnnn',
        finalizerCommitId: '3333333333333333333333333333333333333333',
        squashedChangeId: 'oooooooooooo',
        squashedCommitId: '4444444444444444444444444444444444444444',
        integratedAtUtc: '2026-12-16T02:00:00.000Z',
        integratedBy: 'system:auto_integrator',
        integrationOpId: 'op_123456',
        workspaceArchived: true,
        description: 'Plan: docs/plan_20261216_test | Kind: wp\nBody details',
        acceptanceCriteria: 'Plan: docs/plan_20261216_test | Kind: wp\nAll pass',
        createdAtUtc: '2026-12-16T00:00:00.000Z',
        updatedAtUtc: '2026-12-16T02:00:00.000Z',
      );

      final encoded = BoardCardMarkdownCodec.encode(card);
      expect(encoded, contains('schemaVersion: 1'));
      expect(encoded, contains('integrationStatus: integrated'));
      expect(encoded, contains('workspaceArchived: true'));

      final decoded = BoardCardMarkdownCodec.decode(encoded);
      expect(decoded.cardId, equals('card_codec_01'));
      expect(
        decoded.dependsOnCardIds,
        equals(const <String>['card_plan', 'card_dep_1']),
      );
      expect(
        decoded.integrationStatus,
        equals(BoardIntegrationStatus.integrated),
      );
      expect(
        decoded.integratedCommitId,
        equals('2222222222222222222222222222222222222222'),
      );
      expect(decoded.integrationMergeChangeId, equals('mmmmmmmmmmmm'));
      expect(decoded.finalizerChangeId, equals('nnnnnnnnnnnn'));
      expect(
        decoded.finalizerCommitId,
        equals('3333333333333333333333333333333333333333'),
      );
      expect(decoded.squashedChangeId, equals('oooooooooooo'));
      expect(
        decoded.squashedCommitId,
        equals('4444444444444444444444444444444444444444'),
      );
      expect(decoded.integratedAtUtc, equals('2026-12-16T02:00:00.000Z'));
      expect(decoded.integratedBy, equals('system:auto_integrator'));
      expect(decoded.integrationOpId, equals('op_123456'));
      expect(decoded.workspaceArchived, isTrue);

      final header = decoded.parseAoDevHeader();
      expect(header, isNotNull);
      expect(header!.planDir, equals('docs/plan_20261216_test'));
      expect(header.kind, equals('wp'));
    });

    test('backward-compatibly decodes legacy card.md missing all 12 new keys',
        () {
      const legacyMarkdown = '''---
schemaVersion: 1
cardId: "legacy_card_01"
title: "Legacy Card"
state: done
targetWorkspaceDir: "/repo/legacy"
workspaceName: "ws-card-legacy_card_01"
workspaceRoot: "/repo/legacy/.agent_os/ws/card_legacy_card_01"
baseChangeId: "kkkkkkkkkkkk"
workingChangeId: "llllllllllll"
commitId: "1111111111111111111111111111111111111111"
hasConflicts: false
conflictedFiles: []
createdAtUtc: "2026-11-01T00:00:00.000Z"
updatedAtUtc: "2026-11-01T01:00:00.000Z"
---
## Description

<!-- fm-section:description -->
Legacy description
<!-- /fm-section:description -->

## Acceptance Criteria

<!-- fm-section:acceptance_criteria -->
Legacy AC
<!-- /fm-section:acceptance_criteria -->

## Discussion Timeline

<!-- fm-section:discussion_log -->
<!-- /fm-section:discussion_log -->
''';

      final decoded = BoardCardMarkdownCodec.decode(legacyMarkdown);
      expect(decoded.cardId, equals('legacy_card_01'));
      expect(decoded.state, equals(BoardCardState.done));
      expect(decoded.dependsOnCardIds, isEmpty);
      expect(
        decoded.integrationStatus,
        equals(BoardIntegrationStatus.notIntegrated),
      );
      expect(decoded.integratedCommitId, isNull);
      expect(decoded.integrationMergeChangeId, isNull);
      expect(decoded.finalizerChangeId, isNull);
      expect(decoded.finalizerCommitId, isNull);
      expect(decoded.squashedChangeId, isNull);
      expect(decoded.squashedCommitId, isNull);
      expect(decoded.integratedAtUtc, isNull);
      expect(decoded.integratedBy, isNull);
      expect(decoded.integrationOpId, isNull);
      expect(decoded.workspaceArchived, isFalse);
    });

    test('decode rejects self-dependency and invalid dependency IDs', () {
      const selfDepYaml = '''---
schemaVersion: 1
cardId: "card_self"
title: "Self dependent"
state: backlog
targetWorkspaceDir: "/repo/app"
workspaceRoot: "/repo/app/.agent_os/ws/card_card_self"
dependsOnCardIds:
  - "card_self"
createdAtUtc: "2026-12-16T00:00:00.000Z"
---
## Description
''';
      expect(
        () => BoardCardMarkdownCodec.decode(selfDepYaml),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('DEPENDENCY_CYCLE_DETECTED'),
          ),
        ),
      );

      const badDepIdYaml = '''---
schemaVersion: 1
cardId: "card_ok"
title: "Bad dep ID"
state: backlog
targetWorkspaceDir: "/repo/app"
workspaceRoot: "/repo/app/.agent_os/ws/card_card_ok"
dependsOnCardIds:
  - "../escape"
createdAtUtc: "2026-12-16T00:00:00.000Z"
---
## Description
''';
      expect(
        () => BoardCardMarkdownCodec.decode(badDepIdYaml),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('INVALID_DEPENDENCY_CARD_ID'),
          ),
        ),
      );
    });

    test('redactCard scrubs secrets in integratedBy while preserving commit/change IDs',
        () {
      final redactor = SecretRedactor(
        initialSecrets: const <String>['secret-actor-token-999'],
      );
      final card = BoardCard(
        cardId: 'card_redact_ml',
        title: 'Redact test',
        state: BoardCardState.done,
        targetWorkspaceDir: '/repo/app',
        workspaceRoot: '/repo/app/.agent_os/ws/card_card_redact_ml',
        workingChangeId: 'llllllllllll',
        integrationStatus: BoardIntegrationStatus.integrated,
        integratedCommitId: '2222222222222222222222222222222222222222',
        squashedChangeId: 'oooooooooooo',
        integratedBy: 'human:secret-actor-token-999 sk-or-v1-abcdefgh12345678',
        integrationOpId: 'op_9876543210',
        createdAtUtc: '2026-12-16T00:00:00.000Z',
      );

      final redacted = BoardCardMarkdownCodec.redactCard(card, redactor: redactor);
      expect(redacted.integratedBy, isNotNull);
      expect(redacted.integratedBy, isNot(contains('secret-actor-token-999')));
      expect(redacted.integratedBy, isNot(contains('sk-or-v1-abcdefgh12345678')));
      expect(redacted.integratedBy, contains(SecretRedactor.redactedToken));
      expect(
        redacted.integratedCommitId,
        equals('2222222222222222222222222222222222222222'),
      );
      expect(redacted.squashedChangeId, equals('oooooooooooo'));
      expect(redacted.integrationOpId, equals('op_9876543210'));
    });
  });
}
