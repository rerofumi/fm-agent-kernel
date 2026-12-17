import 'dart:convert';

import 'package:agent_kanban/agent_kanban.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

void main() {
  group('BoardCardState & StackedTaskState compatibility ([D-902])', () {
    test('parses all 10 canonical states plus legacy todo/running aliases', () {
      expect(BoardCardState.values, hasLength(10));
      for (final state in BoardCardState.values) {
        expect(BoardCardState.tryParse(state.wireValue), equals(state));
        expect(
          BoardCardState.tryParse('  ${state.wireValue.toUpperCase()}  '),
          equals(state),
        );
      }

      // Legacy Stage 3 aliases
      expect(BoardCardState.tryParse('todo'), equals(BoardCardState.backlog));
      expect(BoardCardState.tryParse('TODO'), equals(BoardCardState.backlog));
      expect(
        BoardCardState.tryParse('running'),
        equals(BoardCardState.inProgress),
      );
      expect(
        BoardCardState.tryParse('  RUNNING '),
        equals(BoardCardState.inProgress),
      );

      // Unknown returns null and BoardStateMachine.parseStateOrError returns EINVAL
      expect(BoardCardState.tryParse('unknown_lane'), isNull);
      final errRes = BoardStateMachine.parseStateOrError('unknown_lane');
      expect(errRes.ok, isFalse);
      expect(errRes.error!.code, equals(SyscallErrorCode.einval));
      expect(errRes.error!.reason, equals('INVALID_CARD_STATE'));
    });

    test('projects bidirectionally between BoardCardState and StackedTaskState',
        () {
      expect(
        BoardCardState.backlog.toStackedTaskState(),
        equals(StackedTaskState.todo),
      );
      expect(
        BoardCardState.backlog.toLegacyTaskState(),
        equals(StackedTaskState.todo),
      );
      expect(
        BoardCardState.ready.toStackedTaskState(),
        equals(StackedTaskState.todo),
      );
      expect(
        BoardCardState.inProgress.toStackedTaskState(),
        equals(StackedTaskState.running),
      );
      expect(
        BoardCardState.paused.toStackedTaskState(),
        equals(StackedTaskState.paused),
      );
      expect(
        BoardCardState.needsInput.toStackedTaskState(),
        equals(StackedTaskState.paused),
      );
      expect(
        BoardCardState.blocked.toStackedTaskState(),
        equals(StackedTaskState.paused),
      );
      expect(
        BoardCardState.conflict.toStackedTaskState(),
        equals(StackedTaskState.conflict),
      );
      expect(
        BoardCardState.review.toStackedTaskState(),
        equals(StackedTaskState.review),
      );
      expect(
        BoardCardState.done.toStackedTaskState(),
        equals(StackedTaskState.done),
      );
      expect(
        BoardCardState.failed.toStackedTaskState(),
        equals(StackedTaskState.failed),
      );

      expect(
        BoardCardState.fromStackedTaskState(StackedTaskState.todo),
        equals(BoardCardState.backlog),
      );
      expect(
        BoardCardState.fromStackedTaskState(StackedTaskState.running),
        equals(BoardCardState.inProgress),
      );

      // StackedTaskState.tryParse accepts extended BoardCardState wire values
      expect(StackedTaskState.tryParse('backlog'), equals(StackedTaskState.todo));
      expect(StackedTaskState.tryParse('ready'), equals(StackedTaskState.todo));
      expect(
        StackedTaskState.tryParse('in_progress'),
        equals(StackedTaskState.running),
      );
      expect(
        StackedTaskState.tryParse('needs_input'),
        equals(StackedTaskState.paused),
      );
      expect(
        StackedTaskState.tryParse('blocked'),
        equals(StackedTaskState.paused),
      );
      expect(StackedTaskState.tryParse('bogus'), isNull);
    });
  });

  group('CardBudget validation, arithmetic & JSON round-trip ([D-902], [D-908])',
      () {
    test('rejects <= 0 limits and negative consumed counters with EINVAL: INVALID_CARD_BUDGET',
        () {
      const invalidBudgets = <CardBudget>[
        CardBudget(maxTotalTokens: 0),
        CardBudget(maxTotalTokens: -1),
        CardBudget(maxUncachedPromptTokens: 0),
        CardBudget(maxUncachedPromptTokens: -10),
        CardBudget(maxCostMicroUsd: 0),
        CardBudget(maxCostMicroUsd: -5),
        CardBudget(consumedTotalTokens: -1),
        CardBudget(consumedUncachedPromptTokens: -1),
        CardBudget(consumedCostMicroUsd: -1),
      ];

      for (final b in invalidBudgets) {
        final err = b.validate();
        expect(err, isNotNull);
        expect(err!.code, equals(SyscallErrorCode.einval));
        expect(err.reason, equals('INVALID_CARD_BUDGET'));
      }

      const valid = CardBudget(
        maxTotalTokens: 10000,
        maxUncachedPromptTokens: 4000,
        maxCostMicroUsd: 50000,
      );
      expect(valid.validate(), isNull);
    });

    test('computes remaining budgets, clamps negative usage deltas, and checks exceeded',
        () {
      const initial = CardBudget(
        maxTotalTokens: 5000,
        maxUncachedPromptTokens: 1500,
        maxCostMicroUsd: 10000,
      );
      expect(initial.remainingTotalTokens, equals(5000));
      expect(initial.remainingUncachedPromptTokens, equals(1500));
      expect(initial.remainingCostMicroUsd, equals(10000));
      expect(initial.checkExceeded(), isNull);

      final step1 = initial.addUsage(
        totalTokens: 2500,
        uncachedPromptTokens: 800,
        costMicroUsd: 3000,
      );
      expect(step1.consumedTotalTokens, equals(2500));
      expect(step1.consumedUncachedPromptTokens, equals(800));
      expect(step1.consumedCostMicroUsd, equals(3000));
      expect(step1.remainingTotalTokens, equals(2500));
      expect(step1.remainingUncachedPromptTokens, equals(700));
      expect(step1.remainingCostMicroUsd, equals(7000));
      expect(step1.checkExceeded(), isNull);

      // Negative deltas are clamped to 0 (never reduce consumed counters)
      final afterNegative = step1.addUsage(
        totalTokens: -500,
        uncachedPromptTokens: -200,
        costMicroUsd: -100,
      );
      expect(afterNegative, equals(step1));

      // Step 2 pushes uncached to 1600 >= 1500 -> EDQUOT: UNCACHED_TOKEN_QUOTA_EXCEEDED
      final step2 = step1.addUsage(
        totalTokens: 1000,
        uncachedPromptTokens: 800,
        costMicroUsd: 2000,
      );
      expect(step2.isExceeded, isTrue);
      final exceeded = step2.checkExceeded();
      expect(exceeded, isNotNull);
      expect(exceeded!.code, equals(SyscallErrorCode.edquot));
      expect(exceeded.reason, equals('UNCACHED_TOKEN_QUOTA_EXCEEDED'));

      // JSON round-trip
      final restored = CardBudget.fromJson(
        jsonDecode(jsonEncode(step2.toJson())) as Map<String, dynamic>,
      );
      expect(restored, equals(step2));
    });
  });

  group('BoardCard validation, implementer tracking & JSON round-trip ([D-902])',
      () {
    BoardCard makeCard({
      String cardId = 'card_01',
      String title = 'Implement feature',
      BoardCardState state = BoardCardState.review,
      String? parentTaskId,
      bool hasConflicts = false,
      List<String> conflictedFiles = const <String>[],
      List<String> implementedBy = const <String>[],
      int reworkCount = 0,
      int maxReworks = 3,
      int replanCount = 0,
      int maxReplans = 2,
      CardBudget budget = const CardBudget(),
    }) {
      return BoardCard(
        cardId: cardId,
        title: title,
        state: state,
        parentTaskId: parentTaskId,
        targetWorkspaceDir: '/repo/target',
        workspaceRoot: '/repo/target/.agent_os/ws/card_$cardId',
        baseChangeId: 'base123',
        workingChangeId: 'work456',
        commitId: 'commit789',
        hasConflicts: hasConflicts,
        conflictedFiles: conflictedFiles,
        assigneePersonaId: 'implementer',
        reviewerPersonaId: 'reviewer',
        implementedByPersonaIds: implementedBy,
        reworkCount: reworkCount,
        maxReworks: maxReworks,
        replanCount: replanCount,
        maxReplans: maxReplans,
        budget: budget,
        description: 'Detailed spec',
        acceptanceCriteria: 'All tests pass',
        createdAtUtc: '2026-11-29T12:00:00.000Z',
      );
    }

    test('rejects invalid cardId (path traversal, slashes, empty, >48 chars) with EINVAL: INVALID_CARD_ID',
        () {
      final invalidIds = <String>[
        '',
        '../evil',
        '..',
        'a/b',
        r'a\b',
        'card with space',
        'a' * 49,
      ];
      for (final badId in invalidIds) {
        final err = BoardCard.validateCardId(badId);
        expect(err, isNotNull, reason: 'Expected rejection for "$badId"');
        expect(err!.code, equals(SyscallErrorCode.einval));
        expect(err.reason, equals('INVALID_CARD_ID'));

        final cardErr = makeCard(cardId: badId).validate();
        expect(cardErr, isNotNull);
        expect(cardErr!.code, equals(SyscallErrorCode.einval));
        expect(cardErr.reason, equals('INVALID_CARD_ID'));
      }

      expect(BoardCard.validateCardId('card_01-AZ_9'), isNull);
      expect(BoardCard.validateCardId('a' * 48), isNull);
    });

    test('withRecordedImplementer deduplicates case-insensitively and preserves immutability ([D-1322])',
        () {
      final original = makeCard();
      final r1 = original.withRecordedImplementer('implementer');
      expect(r1.changed, isTrue);
      expect(original.implementedByPersonaIds, isEmpty);

      final r2 = r1.card.withRecordedImplementer('IMPLEMENTER');
      expect(r2.changed, isFalse);
      expect(identical(r2.card, r1.card), isTrue);

      final r3 = r1.card.withRecordedImplementer('   ');
      expect(r3.changed, isFalse);

      final r4 = r1.card.withRecordedImplementer('default');
      expect(r4.changed, isTrue);

      expect(
        r4.card.implementedByPersonaIds,
        equals(<String>['implementer', 'default']),
      );
      expect(r4.card.hasImplementer('implementer'), isTrue);
      expect(r4.card.hasImplementer('DEFAULT'), isTrue);
      expect(r4.card.hasImplementer('reviewer'), isFalse);

      expect(
        () => r4.card.implementedByPersonaIds.add('tampered'),
        throwsUnsupportedError,
      );
      expect(
        () => r4.card.implementedByPersonaIds.clear(),
        throwsUnsupportedError,
      );
    });

    test('enforces full immutability on all collections and sentinel null clearing in copyWith ([D-1322])',
        () {
      final sourceConflicts = <String>['lib/a.dart'];
      final sourceImplementers = <String>['impl_a'];
      final sourceDiscussion = <BoardDiscussionEntry>[
        const BoardDiscussionEntry(
          timestampUtc: '2026-12-02T00:00:00.000Z',
          actorType: 'human',
          actorId: 'human',
          eventKind: 'created',
          message: 'Initial',
        ),
      ];

      final card = BoardCard(
        cardId: 'card_imm_01',
        title: 'Immutable card',
        state: BoardCardState.needsInput,
        targetWorkspaceDir: '/repo/app',
        workspaceRoot: '/repo/app/.agent_os/ws/card_imm_01',
        lastSyncedOpId: 'op_123',
        hasConflicts: true,
        conflictedFiles: sourceConflicts,
        assigneePersonaId: 'impl_a',
        reviewerPersonaId: 'rev_a',
        implementedByPersonaIds: sourceImplementers,
        assignedModel: 'openai/gpt-5.4',
        assignedReasoningEffort: ReasoningEffort.high,
        pendingInput: PendingInputPrompt(
          question: 'Proceed?',
          requestedAtUtc: '2026-12-02T00:01:00.000Z',
        ),
        diagnosticReason: 'SOME_DIAG',
        discussionLog: sourceDiscussion,
        createdAtUtc: '2026-12-02T00:00:00.000Z',
      );

      // Mutating caller input lists does not affect the card.
      sourceConflicts.add('lib/b.dart');
      sourceImplementers.add('impl_b');
      sourceDiscussion.clear();
      expect(card.conflictedFiles, equals(<String>['lib/a.dart']));
      expect(card.implementedByPersonaIds, equals(<String>['impl_a']));
      expect(card.discussionLog, hasLength(1));

      // All 3 exposed collection fields reject mutation with UnsupportedError.
      expect(() => card.conflictedFiles.add('x'), throwsUnsupportedError);
      expect(() => card.conflictedFiles.clear(), throwsUnsupportedError);
      expect(() => card.implementedByPersonaIds.add('x'), throwsUnsupportedError);
      expect(() => card.implementedByPersonaIds.clear(), throwsUnsupportedError);
      expect(
        () => card.discussionLog.add(
          const BoardDiscussionEntry(
            timestampUtc: '2026-12-02T00:02:00.000Z',
            actorType: 'system',
            actorId: 'kernel',
            eventKind: 'note',
            message: 'tamper',
          ),
        ),
        throwsUnsupportedError,
      );
      expect(() => card.discussionLog.clear(), throwsUnsupportedError);

      // copyWith omitting nullable fields preserves existing values.
      final titleUpdated = card.copyWith(title: 'Renamed');
      expect(titleUpdated.title, equals('Renamed'));
      expect(titleUpdated.lastSyncedOpId, equals('op_123'));
      expect(titleUpdated.assigneePersonaId, equals('impl_a'));
      expect(titleUpdated.reviewerPersonaId, equals('rev_a'));
      expect(titleUpdated.assignedModel, equals('openai/gpt-5.4'));
      expect(titleUpdated.assignedReasoningEffort, equals(ReasoningEffort.high));
      expect(titleUpdated.pendingInput, isNotNull);
      expect(titleUpdated.diagnosticReason, equals('SOME_DIAG'));

      // copyWith passing explicit null clears each nullable field without mutating original.
      final cleared = card.copyWith(
        lastSyncedOpId: null,
        assigneePersonaId: null,
        reviewerPersonaId: null,
        assignedModel: null,
        assignedReasoningEffort: null,
        pendingInput: null,
        diagnosticReason: null,
      );
      expect(cleared.lastSyncedOpId, isNull);
      expect(cleared.assigneePersonaId, isNull);
      expect(cleared.reviewerPersonaId, isNull);
      expect(cleared.assignedModel, isNull);
      expect(cleared.assignedReasoningEffort, isNull);
      expect(cleared.pendingInput, isNull);
      expect(cleared.diagnosticReason, isNull);
      // Original card remains completely untouched.
      expect(card.pendingInput, isNotNull);
      expect(card.diagnosticReason, equals('SOME_DIAG'));

      // withAppendedDiscussion returns a new card without mutating original.
      final withNote = card.withAppendedDiscussion(
        const BoardDiscussionEntry(
          timestampUtc: '2026-12-02T00:03:00.000Z',
          actorType: 'bot',
          actorId: 'impl_a',
          eventKind: 'note',
          message: 'Progress note',
        ),
        updatedAtUtc: '2026-12-02T00:03:00.000Z',
      );
      expect(card.discussionLog, hasLength(1));
      expect(withNote.discussionLog, hasLength(2));
      expect(withNote.updatedAtUtc, equals('2026-12-02T00:03:00.000Z'));
      expect(() => withNote.discussionLog.clear(), throwsUnsupportedError);
    });

    test('serializes with backward-compatible keys and round-trips through JSON including legacy aliases',
        () {
      final card = makeCard(
        state: BoardCardState.needsInput,
        implementedBy: const <String>['implementer'],
        budget: const CardBudget(
          maxTotalTokens: 200000,
          maxUncachedPromptTokens: 80000,
          maxCostMicroUsd: 500000,
          consumedTotalTokens: 1200,
          consumedUncachedPromptTokens: 400,
          consumedCostMicroUsd: 900,
        ),
      )
          .copyWith(
            pendingInput: PendingInputPrompt(
              question: 'Select strategy?',
              options: const <String>['Option A', 'Option B'],
              contextSummary: 'Blocked on design choice',
              sessionKey: 'implementer::card:card_01',
              escalationReason: PendingInputPrompt.reasonUserQuestion,
              requestedAtUtc: '2026-11-29T12:10:00.000Z',
            ),
          )
          .withAppendedDiscussion(
            const BoardDiscussionEntry(
              timestampUtc: '2026-11-29T12:00:00.000Z',
              actorType: 'bot',
              actorId: 'default',
              eventKind: 'created',
              toState: 'ready',
              message: 'Dispatched card',
            ),
          );

      final encoded = jsonDecode(jsonEncode(card.toJson())) as Map<String, dynamic>;
      expect(encoded['cardId'], equals('card_01'));
      expect(encoded['taskId'], equals('card_01'));
      expect(encoded['state'], equals('needs_input'));
      expect(encoded['legacyState'], equals('paused'));

      final restored = BoardCard.fromJson(encoded);
      expect(restored.cardId, equals('card_01'));
      expect(restored.state, equals(BoardCardState.needsInput));
      expect(restored.implementedByPersonaIds, equals(<String>['implementer']));
      expect(restored.budget, equals(card.budget));
      expect(restored.pendingInput, equals(card.pendingInput));
      expect(restored.discussionLog, equals(card.discussionLog));

      // Legacy alias deserialization (`taskId` + `state: 'running'`)
      final legacyJson = <String, dynamic>{
        'taskId': 'legacy_01',
        'title': 'Legacy task',
        'state': 'running',
        'targetWorkspaceDir': '/repo/legacy',
        'workspaceRoot': '/repo/legacy/.agent_os/ws/task_legacy_01',
      };
      final legacyCard = BoardCard.fromJson(legacyJson);
      expect(legacyCard.cardId, equals('legacy_01'));
      expect(legacyCard.state, equals(BoardCardState.inProgress));
      expect(legacyCard.workspaceName, equals('ws-card-legacy_01'));
    });

    test('StackedTaskRegistry.upsert syncs BoardCard projection without losing DAG edges',
        () {
      final registry = StackedTaskRegistry();
      final parent = makeCard(cardId: 'p1', state: BoardCardState.inProgress);
      final child = makeCard(
        cardId: 'c1',
        parentTaskId: 'p1',
        state: BoardCardState.ready,
      );

      expect(registry.upsert(parent.toStackedTaskNode()).ok, isTrue);
      expect(registry.upsert(child.toStackedTaskNode()).ok, isTrue);
      expect(registry.getByTaskId('p1')!.state, equals(StackedTaskState.running));
      expect(registry.getByTaskId('c1')!.state, equals(StackedTaskState.todo));

      final updatedParent = parent.copyWith(
        state: BoardCardState.review,
        workingChangeId: 'work_updated',
      );
      expect(registry.upsert(updatedParent.toStackedTaskNode()).ok, isTrue);
      expect(registry.getByTaskId('p1')!.state, equals(StackedTaskState.review));
      expect(registry.getByTaskId('p1')!.workingChangeId, equals('work_updated'));
      expect(
        registry.descendantsInTopologicalOrder('p1').map((n) => n.taskId),
        equals(<String>['c1']),
      );
    });
  });

  group('BoardStateMachine SoD, conflict guard & escalation ([D-906])', () {
    BoardCard makeCard({
      BoardCardState state = BoardCardState.review,
      bool hasConflicts = false,
      List<String> conflictedFiles = const <String>[],
      List<String> implementedBy = const <String>['implementer'],
      int reworkCount = 0,
      int maxReworks = 3,
      int replanCount = 0,
      int maxReplans = 2,
    }) {
      return BoardCard(
        cardId: 'card_sod_01',
        title: 'SoD verified card',
        state: state,
        targetWorkspaceDir: '/repo/app',
        workspaceRoot: '/repo/app/.agent_os/ws/card_card_sod_01',
        hasConflicts: hasConflicts,
        conflictedFiles: conflictedFiles,
        assigneePersonaId: 'implementer',
        reviewerPersonaId: 'reviewer',
        implementedByPersonaIds: implementedBy,
        reworkCount: reworkCount,
        maxReworks: maxReworks,
        replanCount: replanCount,
        maxReplans: maxReplans,
        createdAtUtc: '2026-11-29T12:00:00.000Z',
      );
    }

    test('returns ENOENT: CARD_NOT_FOUND when card is null', () {
      final res = BoardStateMachine.evaluateTransition(
        card: null,
        toState: BoardCardState.done,
        actorType: BoardActorType.human,
      );
      expect(res.ok, isFalse);
      expect(res.error!.code, equals(SyscallErrorCode.enoent));
      expect(res.error!.reason, equals('CARD_NOT_FOUND'));
    });

    test('blocks self-approval by implementing bot (including default) with EPERM: SEGREGATION_OF_DUTIES_VIOLATION',
        () {
      // 1. Implementing sub-bot attempts review -> done
      final card = makeCard(
        state: BoardCardState.review,
        implementedBy: const <String>['implementer'],
      );
      final selfApprove = BoardStateMachine.evaluateTransition(
        card: card,
        toState: BoardCardState.done,
        actorType: BoardActorType.bot,
        actorPersonaId: 'implementer',
        comment: 'Looks good to me',
      );
      expect(selfApprove.ok, isFalse);
      expect(selfApprove.error!.code, equals(SyscallErrorCode.eperm));
      expect(selfApprove.error!.reason, equals('SEGREGATION_OF_DUTIES_VIOLATION'));
      expect(selfApprove.error!.recoverable, isFalse);
      // Input card is strictly unmutated
      expect(card.state, equals(BoardCardState.review));
      expect(card.discussionLog, isEmpty);

      // Case-insensitive match also blocked
      final upperSelfApprove = BoardStateMachine.evaluateTransition(
        card: card,
        toState: BoardCardState.done,
        actorType: BoardActorType.bot,
        actorPersonaId: 'IMPLEMENTER',
      );
      expect(upperSelfApprove.ok, isFalse);
      expect(
        upperSelfApprove.error!.reason,
        equals('SEGREGATION_OF_DUTIES_VIOLATION'),
      );

      // 2. Root 'default' bot that participated in implementation is ALSO blocked
      final defaultImplementedCard = makeCard(
        state: BoardCardState.review,
        implementedBy: const <String>['default'],
      );
      final defaultSelfApprove = BoardStateMachine.evaluateTransition(
        card: defaultImplementedCard,
        toState: BoardCardState.done,
        actorType: BoardActorType.bot,
        actorPersonaId: 'default',
      );
      expect(defaultSelfApprove.ok, isFalse);
      expect(defaultSelfApprove.error!.code, equals(SyscallErrorCode.eperm));
      expect(
        defaultSelfApprove.error!.reason,
        equals('SEGREGATION_OF_DUTIES_VIOLATION'),
      );
    });

    test('allows review -> done for independent reviewer bot, non-implementing default bot, and human',
        () {
      final card = makeCard(
        state: BoardCardState.review,
        implementedBy: const <String>['implementer'],
      );

      final reviewerRes = BoardStateMachine.evaluateTransition(
        card: card,
        toState: BoardCardState.done,
        actorType: BoardActorType.bot,
        actorPersonaId: 'reviewer',
        comment: 'Reviewed and verified.',
      );
      expect(reviewerRes.ok, isTrue);
      expect(reviewerRes.value!.toState, equals(BoardCardState.done));
      expect(reviewerRes.value!.card.state, equals(BoardCardState.done));

      final defaultRes = BoardStateMachine.evaluateTransition(
        card: card,
        toState: BoardCardState.done,
        actorType: BoardActorType.bot,
        actorPersonaId: 'default',
        comment: 'Approved by non-implementing coordinator.',
      );
      expect(defaultRes.ok, isTrue);
      expect(defaultRes.value!.toState, equals(BoardCardState.done));

      final humanRes = BoardStateMachine.evaluateTransition(
        card: card,
        toState: BoardCardState.done,
        actorType: BoardActorType.human,
        comment: 'Human approval.',
      );
      expect(humanRes.ok, isTrue);
      expect(humanRes.value!.toState, equals(BoardCardState.done));
    });

    test('blocks state shortcutting to done and rejects unresolved conflicts with ECONFLICT',
        () {
      // Bot cannot shortcut from any non-review state to done
      for (final nonReview in <BoardCardState>[
        BoardCardState.backlog,
        BoardCardState.ready,
        BoardCardState.inProgress,
        BoardCardState.needsInput,
        BoardCardState.blocked,
        BoardCardState.conflict,
        BoardCardState.paused,
        BoardCardState.failed,
      ]) {
        final card = makeCard(state: nonReview, implementedBy: const <String>[]);
        final res = BoardStateMachine.evaluateTransition(
          card: card,
          toState: BoardCardState.done,
          actorType: BoardActorType.bot,
          actorPersonaId: 'reviewer',
        );
        expect(res.ok, isFalse, reason: 'Bot shortcut from ${nonReview.wireValue}');
        expect(res.error!.code, equals(SyscallErrorCode.econflict));
        expect(res.error!.reason, equals('INVALID_BOARD_TRANSITION'));
      }

      // Human cannot shortcut from backlog/ready/blocked/conflict/failed to done
      for (final forbiddenForHuman in <BoardCardState>[
        BoardCardState.backlog,
        BoardCardState.ready,
        BoardCardState.blocked,
        BoardCardState.conflict,
        BoardCardState.failed,
      ]) {
        final card = makeCard(state: forbiddenForHuman);
        final res = BoardStateMachine.evaluateTransition(
          card: card,
          toState: BoardCardState.done,
          actorType: BoardActorType.human,
        );
        expect(res.ok, isFalse);
        expect(res.error!.code, equals(SyscallErrorCode.econflict));
        expect(res.error!.reason, equals('INVALID_BOARD_TRANSITION'));
      }

      // Human CAN explicitly complete from in_progress / paused / needs_input when clean
      for (final allowedForHuman in <BoardCardState>[
        BoardCardState.inProgress,
        BoardCardState.paused,
        BoardCardState.needsInput,
      ]) {
        final card = makeCard(state: allowedForHuman);
        final res = BoardStateMachine.evaluateTransition(
          card: card,
          toState: BoardCardState.done,
          actorType: BoardActorType.human,
        );
        expect(res.ok, isTrue, reason: 'Human done from ${allowedForHuman.wireValue}');
      }

      // Unresolved conflicts block done for both bot and human
      final conflictCard = makeCard(
        state: BoardCardState.review,
        hasConflicts: true,
        conflictedFiles: const <String>['lib/a.dart'],
      );
      for (final actor in <BoardActorType>[
        BoardActorType.bot,
        BoardActorType.human,
      ]) {
        final res = BoardStateMachine.evaluateTransition(
          card: conflictCard,
          toState: BoardCardState.done,
          actorType: actor,
          actorPersonaId: actor == BoardActorType.bot ? 'reviewer' : 'human',
        );
        expect(res.ok, isFalse);
        expect(res.error!.code, equals(SyscallErrorCode.econflict));
        expect(res.error!.reason, equals('CARD_HAS_CONFLICTS'));
      }

      // Done is terminal
      final doneCard = makeCard(state: BoardCardState.done);
      final reopen = BoardStateMachine.evaluateTransition(
        card: doneCard,
        toState: BoardCardState.inProgress,
        actorType: BoardActorType.human,
      );
      expect(reopen.ok, isFalse);
      expect(reopen.error!.code, equals(SyscallErrorCode.econflict));
      expect(reopen.error!.reason, equals('INVALID_BOARD_TRANSITION'));
    });

    test('enforces empty rework comment rejection and maxReworks = 3 / 0 auto-escalation to needs_input',
        () {
      var card = makeCard(state: BoardCardState.review, maxReworks: 3);

      // Empty comment rejected with EINVAL: EMPTY_REWORK_COMMENT
      final emptyComment = BoardStateMachine.evaluateTransition(
        card: card,
        toState: BoardCardState.inProgress,
        actorType: BoardActorType.bot,
        actorPersonaId: 'reviewer',
        comment: '   ',
      );
      expect(emptyComment.ok, isFalse);
      expect(emptyComment.error!.code, equals(SyscallErrorCode.einval));
      expect(emptyComment.error!.reason, equals('EMPTY_REWORK_COMMENT'));

      // Rework #1 (1 < 3) -> in_progress
      final r1 = BoardStateMachine.evaluateTransition(
        card: card,
        toState: BoardCardState.inProgress,
        actorType: BoardActorType.bot,
        actorPersonaId: 'reviewer',
        comment: 'Fix missing null check',
      );
      expect(r1.ok, isTrue);
      expect(r1.value!.toState, equals(BoardCardState.inProgress));
      expect(r1.value!.wasRework, isTrue);
      expect(r1.value!.wasEscalatedToNeedsInput, isFalse);
      expect(r1.value!.card.reworkCount, equals(1));

      // Back to review, Rework #2 (2 < 3) -> in_progress
      card = r1.value!.card.copyWith(state: BoardCardState.review);
      final r2 = BoardStateMachine.evaluateTransition(
        card: card,
        toState: BoardCardState.inProgress,
        actorType: BoardActorType.bot,
        actorPersonaId: 'reviewer',
        comment: 'Edge case test still missing',
      );
      expect(r2.ok, isTrue);
      expect(r2.value!.toState, equals(BoardCardState.inProgress));
      expect(r2.value!.wasEscalatedToNeedsInput, isFalse);
      expect(r2.value!.card.reworkCount, equals(2));

      // Back to review, Rework #3 (3 >= 3) -> auto-escalated to needs_input!
      card = r2.value!.card.copyWith(state: BoardCardState.review);
      final r3 = BoardStateMachine.evaluateTransition(
        card: card,
        toState: BoardCardState.inProgress,
        actorType: BoardActorType.bot,
        actorPersonaId: 'reviewer',
        comment: 'Third failure on same contract',
      );
      expect(r3.ok, isTrue);
      expect(r3.value!.toState, equals(BoardCardState.needsInput));
      expect(r3.value!.card.state, equals(BoardCardState.needsInput));
      expect(r3.value!.wasRework, isTrue);
      expect(r3.value!.wasEscalatedToNeedsInput, isTrue);
      expect(
        r3.value!.escalationReason,
        equals(PendingInputPrompt.reasonMaxReworksExceeded),
      );
      expect(r3.value!.card.reworkCount, equals(3));
      expect(r3.value!.card.pendingInput, isNotNull);
      expect(
        r3.value!.card.pendingInput!.escalationReason,
        equals(PendingInputPrompt.reasonMaxReworksExceeded),
      );
      expect(
        r3.value!.card.pendingInput!.contextSummary,
        equals('Third failure on same contract'),
      );
      expect(
        r3.value!.card.pendingInput!.sessionKey,
        equals('implementer::card:card_sod_01'),
      );

      // maxReworks == 0 boundary -> immediate escalation on 1st rework
      final zeroLimitCard = makeCard(state: BoardCardState.review, maxReworks: 0);
      final rZero = BoardStateMachine.evaluateTransition(
        card: zeroLimitCard,
        toState: BoardCardState.inProgress,
        actorType: BoardActorType.bot,
        actorPersonaId: 'reviewer',
        comment: 'Needs human review immediately',
      );
      expect(rZero.ok, isTrue);
      expect(rZero.value!.toState, equals(BoardCardState.needsInput));
      expect(rZero.value!.wasEscalatedToNeedsInput, isTrue);
      expect(rZero.value!.card.reworkCount, equals(1));
    });

    test('enforces maxReplans = 2 / 0 escalation to needs_input on replan_required blockers',
        () {
      var card = makeCard(state: BoardCardState.inProgress, maxReplans: 2);

      // Replan #1 (1 < 2) -> blocked
      final p1 = BoardStateMachine.evaluateTransition(
        card: card,
        toState: BoardCardState.blocked,
        actorType: BoardActorType.bot,
        actorPersonaId: 'implementer',
        comment: 'Upstream API mismatch',
        isReplanBlocker: true,
      );
      expect(p1.ok, isTrue);
      expect(p1.value!.toState, equals(BoardCardState.blocked));
      expect(p1.value!.wasEscalatedToNeedsInput, isFalse);
      expect(p1.value!.card.replanCount, equals(1));

      // Resume -> Replan #2 (2 >= 2) -> needs_input (MAX_REPLANS_EXCEEDED)
      card = p1.value!.card.copyWith(state: BoardCardState.inProgress);
      final p2 = BoardStateMachine.evaluateTransition(
        card: card,
        toState: BoardCardState.blocked,
        actorType: BoardActorType.bot,
        actorPersonaId: 'implementer',
        comment: 'Second replan needed',
        isReplanBlocker: true,
      );
      expect(p2.ok, isTrue);
      expect(p2.value!.toState, equals(BoardCardState.needsInput));
      expect(p2.value!.wasEscalatedToNeedsInput, isTrue);
      expect(
        p2.value!.escalationReason,
        equals(PendingInputPrompt.reasonMaxReplansExceeded),
      );
      expect(p2.value!.card.replanCount, equals(2));
      expect(
        p2.value!.card.pendingInput!.escalationReason,
        equals(PendingInputPrompt.reasonMaxReplansExceeded),
      );

      // maxReplans == 0 boundary -> immediate escalation on 1st replan
      final zeroReplanCard =
          makeCard(state: BoardCardState.inProgress, maxReplans: 0);
      final pZero = BoardStateMachine.evaluateTransition(
        card: zeroReplanCard,
        toState: BoardCardState.blocked,
        actorType: BoardActorType.bot,
        actorPersonaId: 'implementer',
        comment: 'Immediate escalation',
        isReplanBlocker: true,
      );
      expect(pZero.ok, isTrue);
      expect(pZero.value!.toState, equals(BoardCardState.needsInput));
      expect(pZero.value!.wasEscalatedToNeedsInput, isTrue);
    });

    test('PendingInputPrompt.isStepLimitPause, new discussion eventKinds, and AUTO_REVIEW_* diagnosticReason clearing ([D-1506])',
        () {
      final stepPrompt = PendingInputPrompt(
        question: 'Step limit reached.',
        options: const <String>['続けて'],
        contextSummary: 'LeadAgent exceeded maxStepsPerTurn (3).',
        sessionKey: 'implementer::card:card_01',
        escalationReason: PendingInputPrompt.reasonStepLimitReached,
        requestedAtUtc: '2026-12-10T09:00:00.000Z',
      );
      expect(stepPrompt.isStepLimitPause, isTrue);
      final restoredPrompt = PendingInputPrompt.fromJson(stepPrompt.toJson());
      expect(restoredPrompt.isStepLimitPause, isTrue);
      expect(
        restoredPrompt.escalationReason,
        equals(PendingInputPrompt.reasonStepLimitReached),
      );

      final questionPrompt = PendingInputPrompt(
        question: 'Clarify API shape?',
        escalationReason: PendingInputPrompt.reasonUserQuestion,
        requestedAtUtc: '2026-12-10T09:00:00.000Z',
      );
      expect(questionPrompt.isStepLimitPause, isFalse);

      expect(
        BoardDiscussionEntry.eventKindStepLimitPaused,
        equals('step_limit_paused'),
      );
      expect(
        BoardDiscussionEntry.eventKindResumedContinue,
        equals('resumed_continue'),
      );
      expect(
        BoardDiscussionEntry.eventKindReviewFindingsPending,
        equals('review_findings_pending'),
      );
      expect(BoardDiscussionEntry.eventKindReviewError, equals('review_error'));
      expect(
        BoardDiscussionEntry.eventKindReviewRetriggered,
        equals('review_retriggered'),
      );

      expect(
        BoardCard.isAutoReviewDiagnosticReason(
          BoardCard.diagnosticAutoReviewDecisionPending,
        ),
        isTrue,
      );
      expect(
        BoardCard.isAutoReviewDiagnosticReason(
          '${BoardCard.diagnosticAutoReviewFailedPrefix}MODEL_NOT_ALLOWED_BY_POLICY',
        ),
        isTrue,
      );
      expect(BoardCard.isAutoReviewDiagnosticReason('MAX_STEPS_EXCEEDED'), isFalse);
      expect(BoardCard.isAutoReviewDiagnosticReason(null), isFalse);

      // AUTO_REVIEW_* diagnosticReason clears upon valid review -> done and review -> in_progress transitions.
      final pendingReviewCard = makeCard(
        state: BoardCardState.review,
        implementedBy: const <String>['implementer'],
      ).copyWith(
        diagnosticReason: BoardCard.diagnosticAutoReviewDecisionPending,
      );
      final approved = BoardStateMachine.evaluateTransition(
        card: pendingReviewCard,
        toState: BoardCardState.done,
        actorType: BoardActorType.bot,
        actorPersonaId: 'reviewer',
        comment: 'All checks passed.',
      );
      expect(approved.ok, isTrue);
      expect(approved.value!.card.diagnosticReason, isNull);

      final reworked = BoardStateMachine.evaluateTransition(
        card: pendingReviewCard,
        toState: BoardCardState.inProgress,
        actorType: BoardActorType.bot,
        actorPersonaId: 'reviewer',
        comment: 'Please add edge case coverage.',
      );
      expect(reworked.ok, isTrue);
      expect(reworked.value!.card.diagnosticReason, isNull);
    });
  });

  group('Mainline integration model, AoDevCardHeader & system state machine ([D-1801], [D-1802])',
      () {
    BoardCard makeCard({
      String cardId = 'card_ml_01',
      BoardCardState state = BoardCardState.done,
      BoardIntegrationStatus integrationStatus =
          BoardIntegrationStatus.notIntegrated,
      bool hasConflicts = false,
      List<String> conflictedFiles = const <String>[],
      List<String> implementedBy = const <String>['implementer'],
      List<String> dependsOnCardIds = const <String>[],
      String? diagnosticReason,
      PendingInputPrompt? pendingInput,
      String description = '',
      String acceptanceCriteria = '',
      String? squashedChangeId,
      String? squashedCommitId,
      String? integratedCommitId,
    }) {
      return BoardCard(
        cardId: cardId,
        title: 'Mainline integration test card',
        state: state,
        targetWorkspaceDir: '/repo/app',
        workspaceRoot: '/repo/app/.agent_os/ws/card_$cardId',
        baseChangeId: 'kkkkkkkkkkkk',
        workingChangeId: 'llllllllllll',
        commitId: '1111111111111111111111111111111111111111',
        hasConflicts: hasConflicts,
        conflictedFiles: conflictedFiles,
        assigneePersonaId: 'implementer',
        reviewerPersonaId: 'reviewer',
        implementedByPersonaIds: implementedBy,
        dependsOnCardIds: dependsOnCardIds,
        integrationStatus: integrationStatus,
        integratedCommitId: integratedCommitId,
        squashedChangeId: squashedChangeId,
        squashedCommitId: squashedCommitId,
        diagnosticReason: diagnosticReason,
        pendingInput: pendingInput,
        description: description,
        acceptanceCriteria: acceptanceCriteria,
        createdAtUtc: '2026-12-16T00:00:00.000Z',
      );
    }

    test('BoardIntegrationStatus wire values, tryParse, and isSatisfiedForDependency',
        () {
      expect(BoardIntegrationStatus.values, hasLength(6));
      for (final s in BoardIntegrationStatus.values) {
        expect(BoardIntegrationStatus.tryParse(s.wireValue), equals(s));
        expect(
          BoardIntegrationStatus.tryParse('  ${s.wireValue.toUpperCase()}  '),
          equals(s),
        );
      }
      expect(BoardIntegrationStatus.tryParse(null), isNull);
      expect(BoardIntegrationStatus.tryParse('unknown_status'), isNull);

      expect(BoardIntegrationStatus.integrated.isSatisfiedForDependency, isTrue);
      expect(
        BoardIntegrationStatus.skippedEmpty.isSatisfiedForDependency,
        isTrue,
      );
      expect(
        BoardIntegrationStatus.notIntegrated.isSatisfiedForDependency,
        isFalse,
      );
      expect(
        BoardIntegrationStatus.integrating.isSatisfiedForDependency,
        isFalse,
      );
      expect(BoardIntegrationStatus.conflict.isSatisfiedForDependency, isFalse);
      expect(BoardIntegrationStatus.failed.isSatisfiedForDependency, isFalse);
    });

    test('BoardCard new 12 fields: defaults, dedup, immutability, copyWith, validate, JSON, toStackedTaskNode',
        () {
      final card = makeCard(
        dependsOnCardIds: const <String>['dep_b', 'dep_a', 'dep_b', '  dep_c '],
        integrationStatus: BoardIntegrationStatus.integrated,
        integratedCommitId: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
        squashedChangeId: 'mmmmmmmmmmmm',
        squashedCommitId: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
      ).copyWith(
        integrationMergeChangeId: 'nnnnnnnnnnnn',
        finalizerChangeId: 'oooooooooooo',
        finalizerCommitId: 'cccccccccccccccccccccccccccccccccccccccc',
        integratedAtUtc: '2026-12-16T01:00:00.000Z',
        integratedBy: 'system:auto_integrator',
        integrationOpId: 'op_999',
        workspaceArchived: true,
      );

      expect(card.dependsOnCardIds, equals(const <String>['dep_b', 'dep_a', 'dep_c']));
      expect(() => card.dependsOnCardIds.add('x'), throwsUnsupportedError);
      expect(card.validate(), isNull);
      expect(card.workspaceArchived, isTrue);

      // toStackedTaskNode projects squashedChangeId / squashedCommitId transparently
      final node = card.toStackedTaskNode();
      expect(node.workingChangeId, equals('mmmmmmmmmmmm'));
      expect(
        node.commitId,
        equals('bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'),
      );

      // Sentinel null clearing via copyWith
      final cleared = card.copyWith(
        integratedCommitId: null,
        integrationMergeChangeId: null,
        finalizerChangeId: null,
        finalizerCommitId: null,
        squashedChangeId: null,
        squashedCommitId: null,
        integratedAtUtc: null,
        integratedBy: null,
        integrationOpId: null,
        workspaceArchived: false,
      );
      expect(cleared.integratedCommitId, isNull);
      expect(cleared.integrationMergeChangeId, isNull);
      expect(cleared.finalizerChangeId, isNull);
      expect(cleared.finalizerCommitId, isNull);
      expect(cleared.squashedChangeId, isNull);
      expect(cleared.squashedCommitId, isNull);
      expect(cleared.integratedAtUtc, isNull);
      expect(cleared.integratedBy, isNull);
      expect(cleared.integrationOpId, isNull);
      expect(cleared.workspaceArchived, isFalse);

      // Self-dependency rejected
      final selfDep = makeCard(
        cardId: 'card_self',
        dependsOnCardIds: const <String>['card_self'],
      );
      final selfErr = selfDep.validate();
      expect(selfErr, isNotNull);
      expect(selfErr!.code, equals(SyscallErrorCode.einval));
      expect(selfErr.reason, equals('DEPENDENCY_CYCLE_DETECTED'));
      expect(() => BoardCard.fromJson(selfDep.toJson()), throwsFormatException);

      // Invalid dependency card ID rejected
      final badDep = makeCard(dependsOnCardIds: const <String>['../bad']);
      final badErr = badDep.validate();
      expect(badErr, isNotNull);
      expect(badErr!.code, equals(SyscallErrorCode.einval));
      expect(badErr.reason, equals('INVALID_DEPENDENCY_CARD_ID'));

      // JSON round-trip and legacy fallback
      final roundTripped = BoardCard.fromJson(
        jsonDecode(jsonEncode(card.toJson())) as Map<String, dynamic>,
      );
      expect(roundTripped.dependsOnCardIds, equals(card.dependsOnCardIds));
      expect(roundTripped.integrationStatus, equals(BoardIntegrationStatus.integrated));
      expect(roundTripped.squashedChangeId, equals('mmmmmmmmmmmm'));
      expect(roundTripped.workspaceArchived, isTrue);

      final legacy = BoardCard.fromJson(<String, dynamic>{
        'cardId': 'legacy_ml',
        'title': 'Legacy card',
        'state': 'backlog',
        'targetWorkspaceDir': '/repo/app',
        'workspaceRoot': '/repo/app/.agent_os/ws/card_legacy_ml',
        'integrationStatus': 'future_unknown_status',
      });
      expect(legacy.dependsOnCardIds, isEmpty);
      expect(legacy.integrationStatus, equals(BoardIntegrationStatus.notIntegrated));
      expect(legacy.workspaceArchived, isFalse);
      expect(legacy.squashedCommitId, isNull);
    });

    test('parseAoDevHeader normalizes planDir and rejects traversal or drive letters',
        () {
      final fromAc = makeCard(
        acceptanceCriteria:
            '\n  Plan: /workspace/docs/plan_20261216_test/ | Kind: Acceptance  \n- check',
        description: 'Plan: docs/ignored | Kind: wp',
      ).parseAoDevHeader();
      expect(fromAc, isNotNull);
      expect(fromAc!.planDir, equals('docs/plan_20261216_test'));
      expect(fromAc.kind, equals('acceptance'));
      expect(fromAc.isAcceptance, isTrue);

      final fromDesc = makeCard(
        acceptanceCriteria: '   \n\nNo header here',
        description: r'Plan: .\docs\plan_win\ | Kind: WP',
      ).parseAoDevHeader();
      expect(fromDesc, isNotNull);
      expect(fromDesc!.planDir, equals('docs/plan_win'));
      expect(fromDesc.kind, equals('wp'));

      // Rejects .., drive letters, and non-/workspace absolute paths
      expect(
        parseAoDevHeader(
          acceptanceCriteria: 'Plan: docs/../secret | Kind: plan',
        ),
        isNull,
      );
      expect(
        parseAoDevHeader(
          acceptanceCriteria: r'Plan: C:\repo\docs\plan_x | Kind: plan',
        ),
        isNull,
      );
      expect(
        parseAoDevHeader(
          acceptanceCriteria: 'Plan: /etc/passwd | Kind: replan',
        ),
        isNull,
      );
    });

    test('BoardStateMachine: system-only done -> conflict/needsInput/blocked and SoD-safe recovery',
        () {
      final doneCard = makeCard(state: BoardCardState.done);

      // Human and Bot are still strictly blocked from transitioning out of done
      for (final actor in <BoardActorType>[
        BoardActorType.human,
        BoardActorType.bot,
      ]) {
        for (final target in <BoardCardState>[
          BoardCardState.conflict,
          BoardCardState.needsInput,
          BoardCardState.blocked,
          BoardCardState.inProgress,
        ]) {
          final res = BoardStateMachine.evaluateTransition(
            card: doneCard,
            toState: target,
            actorType: actor,
            actorPersonaId: actor == BoardActorType.bot ? 'reviewer' : 'human',
          );
          expect(res.ok, isFalse);
          expect(res.error!.code, equals(SyscallErrorCode.econflict));
          expect(res.error!.reason, equals('INVALID_BOARD_TRANSITION'));
        }
      }

      // System can escalate done -> conflict | needsInput | blocked
      for (final target in <BoardCardState>[
        BoardCardState.conflict,
        BoardCardState.needsInput,
        BoardCardState.blocked,
      ]) {
        final res = BoardStateMachine.evaluateTransition(
          card: doneCard,
          toState: target,
          actorType: BoardActorType.system,
          actorPersonaId: 'auto_integrator',
          comment: 'Escalated by auto integrator',
          pendingInput: target == BoardCardState.needsInput
              ? PendingInputPrompt(
                  question: 'Resolve mainline WIP conflict',
                  escalationReason:
                      PendingInputPrompt.reasonMainlineWorkingCopyConflict,
                  requestedAtUtc: '2026-12-16T01:00:00.000Z',
                )
              : null,
        );
        expect(res.ok, isTrue, reason: 'system done -> ${target.wireValue}');
        expect(res.value!.toState, equals(target));
      }

      expect(
        BoardDiscussionEntry.eventKindIntegrationStarted,
        equals('integration_started'),
      );
      expect(
        BoardDiscussionEntry.eventKindPlanSquashed,
        equals('plan_squashed'),
      );
      expect(
        PendingInputPrompt.reasonPlanFinalizerFailed,
        equals('PLAN_FINALIZER_FAILED'),
      );

      // System cannot move done -> ready/in_progress
      final illegalSystem = BoardStateMachine.evaluateTransition(
        card: doneCard,
        toState: BoardCardState.ready,
        actorType: BoardActorType.system,
      );
      expect(illegalSystem.ok, isFalse);
      expect(illegalSystem.error!.reason, equals('INVALID_BOARD_TRANSITION'));

      // Post-approval escalation recovery to done succeeds for system/human when clean,
      // and clears diagnosticReason + pendingInput.
      final escalatedConflict = makeCard(
        state: BoardCardState.conflict,
        integrationStatus: BoardIntegrationStatus.conflict,
        diagnosticReason: BoardCard.diagnosticMainlineMergeConflict,
        pendingInput: PendingInputPrompt(
          question: 'Stale prompt',
          requestedAtUtc: '2026-12-16T01:00:00.000Z',
        ),
      );
      expect(escalatedConflict.isPostApprovalIntegrationEscalation, isTrue);

      final sysRecover = BoardStateMachine.evaluateTransition(
        card: escalatedConflict,
        toState: BoardCardState.done,
        actorType: BoardActorType.system,
        actorPersonaId: 'auto_integrator',
        comment: 'Conflicts resolved, retrying mainline merge',
      );
      expect(sysRecover.ok, isTrue);
      expect(sysRecover.value!.card.state, equals(BoardCardState.done));
      expect(sysRecover.value!.card.diagnosticReason, isNull);
      expect(sysRecover.value!.card.pendingInput, isNull);
      expect(sysRecover.value!.card.hasConflicts, isFalse);
      expect(sysRecover.value!.card.conflictedFiles, isEmpty);

      // Unapproved regular conflict/blocked cards MUST NOT bypass review -> done (SoD preserved!)
      final unapprovedConflict = makeCard(
        state: BoardCardState.conflict,
        integrationStatus: BoardIntegrationStatus.notIntegrated,
      );
      expect(unapprovedConflict.isPostApprovalIntegrationEscalation, isFalse);
      for (final actor in <BoardActorType>[
        BoardActorType.human,
        BoardActorType.system,
        BoardActorType.bot,
      ]) {
        final denied = BoardStateMachine.evaluateTransition(
          card: unapprovedConflict,
          toState: BoardCardState.done,
          actorType: actor,
          actorPersonaId: 'reviewer',
        );
        expect(denied.ok, isFalse);
        expect(denied.error!.code, equals(SyscallErrorCode.econflict));
        expect(denied.error!.reason, equals('INVALID_BOARD_TRANSITION'));
      }
    });
  });
}
