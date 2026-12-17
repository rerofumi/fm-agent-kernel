import 'package:agent_kanban/agent_kanban.dart';
import 'package:agent_kanban/src/domain/board_card.dart' as board_card_barrel;
import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

BoardCard _buildFullPopulatedCard({
  String cardId = 'card_full_46',
  BoardCardState state = BoardCardState.review,
  bool hasConflicts = false,
  List<String> conflictedFiles = const <String>[],
  BoardIntegrationStatus integrationStatus = BoardIntegrationStatus.integrated,
  String? diagnosticReason = 'AUTO_REVIEW_DECISION_PENDING',
  int reworkCount = 1,
  int maxReworks = 3,
  int replanCount = 0,
  int maxReplans = 2,
}) {
  return BoardCard(
    cardId: cardId,
    title: 'Implement full 46-field card',
    state: state,
    parentTaskId: 'parent_card_01',
    targetWorkspaceDir: 'E:/repo/workspace',
    workspaceName: 'ws-card-custom',
    workspaceRoot: 'E:/repo/.agent_os/ws-card-custom',
    baseChangeId: 'basechg00001',
    workingChangeId: 'workchg00002',
    commitId: '0123456789abcdef0123456789abcdef01234567',
    lastSyncedOpId: 'op_sync_001',
    hasConflicts: hasConflicts,
    conflictedFiles: conflictedFiles,
    assigneePersonaId: 'developer',
    reviewerPersonaId: 'reviewer',
    implementedByPersonaIds: const <String>['developer', 'architect'],
    assignedModel: 'openai/gpt-5.4',
    assignedReasoningEffort: ReasoningEffort.high,
    reworkCount: reworkCount,
    maxReworks: maxReworks,
    replanCount: replanCount,
    maxReplans: maxReplans,
    budget: const CardBudget(
      maxTotalTokens: 200000,
      maxUncachedPromptTokens: 120000,
      maxCostMicroUsd: 5000000,
      consumedTotalTokens: 15000,
      consumedUncachedPromptTokens: 9000,
      consumedCostMicroUsd: 250000,
    ),
    pendingInput: PendingInputPrompt(
      question: 'Proceed with release?',
      options: const <String>['Yes', 'No'],
      contextSummary: 'All checks green.',
      sessionKey: 'developer::card:$cardId',
      escalationReason: PendingInputPrompt.reasonUserQuestion,
      requestedAtUtc: '2026-12-17T00:00:00.000Z',
    ),
    diagnosticReason: diagnosticReason,
    description: 'Plan: docs/plan_20261217_lib_refactoring | Kind: wp\nBody.',
    acceptanceCriteria: 'All tests pass.',
    discussionLog: const <BoardDiscussionEntry>[
      BoardDiscussionEntry(
        timestampUtc: '2026-12-17T00:01:00.000Z',
        actorType: 'bot',
        actorId: 'developer',
        eventKind: 'transition',
        fromState: 'in_progress',
        toState: 'review',
        message: 'Ready for review.',
      ),
    ],
    sortOrder: 42,
    originChatContextId: 'chat:direct:developer',
    originPersonaId: 'developer',
    decomposedFromCardId: 'epic_card_00',
    dependsOnCardIds: const <String>['dep_card_a', 'dep_card_b'],
    integrationStatus: integrationStatus,
    integratedCommitId: 'fedcba9876543210fedcba9876543210fedcba98',
    integrationMergeChangeId: 'mergechg0003',
    finalizerChangeId: 'finalchg0004',
    finalizerCommitId: '1111111111111111111111111111111111111111',
    squashedChangeId: 'squashch0005',
    squashedCommitId: '2222222222222222222222222222222222222222',
    integratedAtUtc: '2026-12-17T00:05:00.000Z',
    integratedBy: 'system',
    integrationOpId: 'op_integrate_002',
    workspaceArchived: true,
    createdAtUtc: '2026-12-17T00:00:00.000Z',
    updatedAtUtc: '2026-12-17T00:06:00.000Z',
  );
}

void main() {
  group('WP-1C [D-1906] barrel compatibility & schema constants', () {
    test('re-exports all public board symbols from board_card.dart and agent_domain.dart', () {
      expect(
        board_card_barrel.BoardIntegrationStatus.integrated,
        equals(BoardIntegrationStatus.integrated),
      );
      expect(
        board_card_barrel.BoardCardState.inProgress,
        equals(BoardCardState.inProgress),
      );
      expect(
        board_card_barrel.BoardActorType.human,
        equals(BoardActorType.human),
      );
      expect(
        board_card_barrel.BoardColumnKind.review,
        equals(BoardColumnKind.review),
      );
      expect(
        board_card_barrel.parseAoDevHeader(
          description: 'Plan: docs/plan_20261217_lib_refactoring | Kind: wp',
        ),
        equals(
          const AoDevCardHeader(
            planDir: 'docs/plan_20261217_lib_refactoring',
            kind: 'wp',
          ),
        ),
      );
      expect(
        BoardCard.derivedJsonKeys,
        equals(const <String>{'taskId', 'column', 'legacyState'}),
      );
      expect(
        BoardCard.markdownBodyJsonKeys,
        equals(const <String>{'description', 'acceptanceCriteria', 'discussionLog'}),
      );
    });

    test('full 46-field JSON round-trip preserves all persistent fields', () {
      final original = _buildFullPopulatedCard(
        hasConflicts: true,
        conflictedFiles: const <String>['lib/a.dart', 'lib/b.dart'],
      );
      final json = original.toJson();

      // Verify derived keys and markdown body keys are present in toJson().
      for (final key in BoardCard.derivedJsonKeys) {
        expect(json.containsKey(key), isTrue, reason: 'missing derived key $key');
      }
      for (final key in BoardCard.markdownBodyJsonKeys) {
        expect(json.containsKey(key), isTrue, reason: 'missing body key $key');
      }
      // 46 persistent fields + 3 derived keys = 49 keys when assignedReasoningEffort is non-null.
      expect(json.length, equals(49));

      final restored = BoardCard.fromJson(json);
      expect(restored.toJson(), equals(json));
      expect(restored.budget, equals(original.budget));
      expect(restored.pendingInput, equals(original.pendingInput));
      expect(restored.discussionLog, equals(original.discussionLog));
      expect(restored.assignedReasoningEffort, equals(ReasoningEffort.high));
      expect(restored.workspaceArchived, isTrue);

      // Unmodifiable collection views are preserved.
      expect(
        () => restored.conflictedFiles.add('x'),
        throwsUnsupportedError,
      );
      expect(
        () => restored.implementedByPersonaIds.add('x'),
        throwsUnsupportedError,
      );
      expect(
        () => restored.dependsOnCardIds.add('x'),
        throwsUnsupportedError,
      );
      expect(
        () => restored.discussionLog.add(original.discussionLog.first),
        throwsUnsupportedError,
      );
      expect(
        () => restored.pendingInput!.options.add('Maybe'),
        throwsUnsupportedError,
      );
    });

    test('fromJson accepts legacy aliases (taskId, todo/running, assigned_reasoning_effort)', () {
      final card = BoardCard.fromJson(<String, dynamic>{
        'taskId': 'legacy_01',
        'title': 'Legacy card',
        'state': 'running',
        'targetWorkspaceDir': '/ws',
        'workspaceRoot': '/ws/.agent_os/ws-card-legacy_01',
        'assigned_reasoning_effort': 'medium',
        'integrationStatus': 'unknown_future_value',
      });
      expect(card.cardId, equals('legacy_01'));
      expect(card.state, equals(BoardCardState.inProgress));
      expect(card.assignedReasoningEffort, equals(ReasoningEffort.medium));
      expect(
        card.integrationStatus,
        equals(BoardIntegrationStatus.notIntegrated),
      );
    });
  });

  group('WP-1C [D-1906] BoardCard.copyWith all 20 clear* flags & sentinel nulls', () {
    test('omitting nullable fields preserves all 20 values', () {
      final original = _buildFullPopulatedCard();
      final copied = original.copyWith(title: 'Updated title');

      expect(copied.title, equals('Updated title'));
      expect(copied.parentTaskId, equals(original.parentTaskId));
      expect(copied.lastSyncedOpId, equals(original.lastSyncedOpId));
      expect(copied.assigneePersonaId, equals(original.assigneePersonaId));
      expect(copied.reviewerPersonaId, equals(original.reviewerPersonaId));
      expect(copied.assignedModel, equals(original.assignedModel));
      expect(
        copied.assignedReasoningEffort,
        equals(original.assignedReasoningEffort),
      );
      expect(copied.pendingInput, equals(original.pendingInput));
      expect(copied.diagnosticReason, equals(original.diagnosticReason));
      expect(copied.originChatContextId, equals(original.originChatContextId));
      expect(copied.originPersonaId, equals(original.originPersonaId));
      expect(
        copied.decomposedFromCardId,
        equals(original.decomposedFromCardId),
      );
      expect(copied.integratedCommitId, equals(original.integratedCommitId));
      expect(
        copied.integrationMergeChangeId,
        equals(original.integrationMergeChangeId),
      );
      expect(copied.finalizerChangeId, equals(original.finalizerChangeId));
      expect(copied.finalizerCommitId, equals(original.finalizerCommitId));
      expect(copied.squashedChangeId, equals(original.squashedChangeId));
      expect(copied.squashedCommitId, equals(original.squashedCommitId));
      expect(copied.integratedAtUtc, equals(original.integratedAtUtc));
      expect(copied.integratedBy, equals(original.integratedBy));
      expect(copied.integrationOpId, equals(original.integrationOpId));
    });

    test('all 20 clear* flags clear corresponding nullable fields', () {
      final original = _buildFullPopulatedCard();
      final cleared = original.copyWith(
        clearParentTaskId: true,
        clearLastSyncedOpId: true,
        clearAssigneePersonaId: true,
        clearReviewerPersonaId: true,
        clearAssignedModel: true,
        clearAssignedReasoningEffort: true,
        clearPendingInput: true,
        clearDiagnosticReason: true,
        clearOriginChatContextId: true,
        clearOriginPersonaId: true,
        clearDecomposedFromCardId: true,
        clearIntegratedCommitId: true,
        clearIntegrationMergeChangeId: true,
        clearFinalizerChangeId: true,
        clearFinalizerCommitId: true,
        clearSquashedChangeId: true,
        clearSquashedCommitId: true,
        clearIntegratedAtUtc: true,
        clearIntegratedBy: true,
        clearIntegrationOpId: true,
      );

      expect(cleared.parentTaskId, isNull);
      expect(cleared.lastSyncedOpId, isNull);
      expect(cleared.assigneePersonaId, isNull);
      expect(cleared.reviewerPersonaId, isNull);
      expect(cleared.assignedModel, isNull);
      expect(cleared.assignedReasoningEffort, isNull);
      expect(cleared.pendingInput, isNull);
      expect(cleared.diagnosticReason, isNull);
      expect(cleared.originChatContextId, isNull);
      expect(cleared.originPersonaId, isNull);
      expect(cleared.decomposedFromCardId, isNull);
      expect(cleared.integratedCommitId, isNull);
      expect(cleared.integrationMergeChangeId, isNull);
      expect(cleared.finalizerChangeId, isNull);
      expect(cleared.finalizerCommitId, isNull);
      expect(cleared.squashedChangeId, isNull);
      expect(cleared.squashedCommitId, isNull);
      expect(cleared.integratedAtUtc, isNull);
      expect(cleared.integratedBy, isNull);
      expect(cleared.integrationOpId, isNull);
    });

    test('explicit null sentinel clears all 20 nullable fields without clear* flags', () {
      final original = _buildFullPopulatedCard();
      final cleared = original.copyWith(
        parentTaskId: null,
        lastSyncedOpId: null,
        assigneePersonaId: null,
        reviewerPersonaId: null,
        assignedModel: null,
        assignedReasoningEffort: null,
        pendingInput: null,
        diagnosticReason: null,
        originChatContextId: null,
        originPersonaId: null,
        decomposedFromCardId: null,
        integratedCommitId: null,
        integrationMergeChangeId: null,
        finalizerChangeId: null,
        finalizerCommitId: null,
        squashedChangeId: null,
        squashedCommitId: null,
        integratedAtUtc: null,
        integratedBy: null,
        integrationOpId: null,
      );

      expect(cleared.parentTaskId, isNull);
      expect(cleared.lastSyncedOpId, isNull);
      expect(cleared.assigneePersonaId, isNull);
      expect(cleared.reviewerPersonaId, isNull);
      expect(cleared.assignedModel, isNull);
      expect(cleared.assignedReasoningEffort, isNull);
      expect(cleared.pendingInput, isNull);
      expect(cleared.diagnosticReason, isNull);
      expect(cleared.originChatContextId, isNull);
      expect(cleared.originPersonaId, isNull);
      expect(cleared.decomposedFromCardId, isNull);
      expect(cleared.integratedCommitId, isNull);
      expect(cleared.integrationMergeChangeId, isNull);
      expect(cleared.finalizerChangeId, isNull);
      expect(cleared.finalizerCommitId, isNull);
      expect(cleared.squashedChangeId, isNull);
      expect(cleared.squashedCommitId, isNull);
      expect(cleared.integratedAtUtc, isNull);
      expect(cleared.integratedBy, isNull);
      expect(cleared.integrationOpId, isNull);
    });
  });

  group('WP-1C [D-1906] BoardStateMachine 6-stage guard pipeline', () {
    final fixedNow = DateTime.utc(2026, 12, 17, 12, 0, 0);

    test('Stage 1: rejects missing card and self-transition', () {
      final missing = BoardStateMachine.evaluateTransition(
        card: null,
        toState: BoardCardState.ready,
        actorType: BoardActorType.human,
        nowUtc: fixedNow,
      );
      expect(missing.isFailure, isTrue);
      expect(missing.error!.code, equals(SyscallErrorCode.enoent));
      expect(missing.error!.reason, equals('CARD_NOT_FOUND'));

      final card = _buildFullPopulatedCard(state: BoardCardState.ready);
      final selfTx = BoardStateMachine.evaluateTransition(
        card: card,
        toState: BoardCardState.ready,
        actorType: BoardActorType.human,
        nowUtc: fixedNow,
      );
      expect(selfTx.isFailure, isTrue);
      expect(selfTx.error!.code, equals(SyscallErrorCode.econflict));
      expect(selfTx.error!.reason, equals('INVALID_BOARD_TRANSITION'));
    });

    test('Stage 2: enforces SoD for implementer bot, permits independent reviewer bot, and supports post-approval recovery', () {
      final reviewCard = _buildFullPopulatedCard(state: BoardCardState.review);

      // Implementer bot self-approval -> EPERM: SEGREGATION_OF_DUTIES_VIOLATION
      final sodDenied = BoardStateMachine.evaluateTransition(
        card: reviewCard,
        toState: BoardCardState.done,
        actorType: BoardActorType.bot,
        actorPersonaId: 'Developer',
        nowUtc: fixedNow,
      );
      expect(sodDenied.isFailure, isTrue);
      expect(sodDenied.error!.code, equals(SyscallErrorCode.eperm));
      expect(
        sodDenied.error!.reason,
        equals('SEGREGATION_OF_DUTIES_VIOLATION'),
      );
      expect(sodDenied.error!.recoverable, isFalse);

      // Independent reviewer bot -> permitted
      final approved = BoardStateMachine.evaluateTransition(
        card: reviewCard,
        toState: BoardCardState.done,
        actorType: BoardActorType.bot,
        actorPersonaId: 'reviewer',
        comment: 'LGTM',
        nowUtc: fixedNow,
      );
      expect(approved.isSuccess, isTrue);
      expect(approved.value!.toState, equals(BoardCardState.done));
      expect(approved.value!.card.pendingInput, isNull);
      expect(approved.value!.card.diagnosticReason, isNull);

      // Unresolved conflict guard -> ECONFLICT: CARD_HAS_CONFLICTS
      final conflicted = reviewCard.copyWith(
        hasConflicts: true,
        conflictedFiles: const <String>['lib/conflict.dart'],
      );
      final conflictDenied = BoardStateMachine.evaluateTransition(
        card: conflicted,
        toState: BoardCardState.done,
        actorType: BoardActorType.human,
        nowUtc: fixedNow,
      );
      expect(conflictDenied.isFailure, isTrue);
      expect(conflictDenied.error!.reason, equals('CARD_HAS_CONFLICTS'));

      // Post-approval integration escalation recovery -> done by system
      final escalated = _buildFullPopulatedCard(
        state: BoardCardState.blocked,
        integrationStatus: BoardIntegrationStatus.failed,
        diagnosticReason: PendingInputPrompt.reasonMainlineIntegrationFailed,
      );
      expect(escalated.isPostApprovalIntegrationEscalation, isTrue);
      final recovered = BoardStateMachine.evaluateTransition(
        card: escalated,
        toState: BoardCardState.done,
        actorType: BoardActorType.system,
        comment: 'Retry integrate succeeded.',
        nowUtc: fixedNow,
      );
      expect(recovered.isSuccess, isTrue);
      expect(recovered.value!.toState, equals(BoardCardState.done));
      expect(recovered.value!.card.diagnosticReason, isNull);
    });

    test('Stage 3: rework requires comment and escalates to needs_input at maxReworks', () {
      final reviewCard = _buildFullPopulatedCard(
        state: BoardCardState.review,
        reworkCount: 2,
        maxReworks: 3,
      );

      final emptyComment = BoardStateMachine.evaluateTransition(
        card: reviewCard,
        toState: BoardCardState.inProgress,
        actorType: BoardActorType.bot,
        actorPersonaId: 'reviewer',
        comment: '   ',
        nowUtc: fixedNow,
      );
      expect(emptyComment.isFailure, isTrue);
      expect(emptyComment.error!.reason, equals('EMPTY_REWORK_COMMENT'));

      final escalated = BoardStateMachine.evaluateTransition(
        card: reviewCard,
        toState: BoardCardState.inProgress,
        actorType: BoardActorType.bot,
        actorPersonaId: 'reviewer',
        comment: 'Still missing edge-case coverage.',
        nowUtc: fixedNow,
      );
      expect(escalated.isSuccess, isTrue);
      expect(escalated.value!.toState, equals(BoardCardState.needsInput));
      expect(escalated.value!.wasRework, isTrue);
      expect(escalated.value!.wasEscalatedToNeedsInput, isTrue);
      expect(
        escalated.value!.escalationReason,
        equals(PendingInputPrompt.reasonMaxReworksExceeded),
      );
      expect(escalated.value!.card.reworkCount, equals(3));
      expect(
        escalated.value!.card.pendingInput?.escalationReason,
        equals(PendingInputPrompt.reasonMaxReworksExceeded),
      );
    });

    test('Stage 4 & 5: replan blocker escalates to needs_input at maxReplans and system post-done escalation is permitted', () {
      final inProgressCard = _buildFullPopulatedCard(
        state: BoardCardState.inProgress,
        replanCount: 1,
        maxReplans: 2,
      );
      final escalated = BoardStateMachine.evaluateTransition(
        card: inProgressCard,
        toState: BoardCardState.blocked,
        actorType: BoardActorType.bot,
        actorPersonaId: 'developer',
        comment: 'Dependency contract changed.',
        isReplanBlocker: true,
        nowUtc: fixedNow,
      );
      expect(escalated.isSuccess, isTrue);
      expect(escalated.value!.toState, equals(BoardCardState.needsInput));
      expect(escalated.value!.wasEscalatedToNeedsInput, isTrue);
      expect(
        escalated.value!.escalationReason,
        equals(PendingInputPrompt.reasonMaxReplansExceeded),
      );
      expect(escalated.value!.card.replanCount, equals(2));

      // System post-done escalation to conflict is allowed, human post-done is rejected.
      final doneCard = _buildFullPopulatedCard(state: BoardCardState.done);
      final sysEsc = BoardStateMachine.evaluateTransition(
        card: doneCard,
        toState: BoardCardState.conflict,
        actorType: BoardActorType.system,
        comment: 'Mainline merge conflict.',
        nowUtc: fixedNow,
      );
      expect(sysEsc.isSuccess, isTrue);
      expect(sysEsc.value!.toState, equals(BoardCardState.conflict));

      final humanEsc = BoardStateMachine.evaluateTransition(
        card: doneCard,
        toState: BoardCardState.conflict,
        actorType: BoardActorType.human,
        nowUtc: fixedNow,
      );
      expect(humanEsc.isFailure, isTrue);
      expect(humanEsc.error!.reason, equals('INVALID_BOARD_TRANSITION'));
    });

    test('Stage 6 & parseStateOrError: general transition and state parser', () {
      final parsedTodo = BoardStateMachine.parseStateOrError('todo');
      expect(parsedTodo.isSuccess, isTrue);
      expect(parsedTodo.value, equals(BoardCardState.backlog));

      final parsedInvalid = BoardStateMachine.parseStateOrError('bogus');
      expect(parsedInvalid.isFailure, isTrue);
      expect(parsedInvalid.error!.reason, equals('INVALID_CARD_STATE'));

      final card = _buildFullPopulatedCard(state: BoardCardState.inProgress);
      final quotaEsc = BoardStateMachine.evaluateTransition(
        card: card,
        toState: BoardCardState.needsInput,
        actorType: BoardActorType.system,
        pendingInput: PendingInputPrompt(
          question: 'Budget exhausted.',
          escalationReason: PendingInputPrompt.reasonQuotaExceeded,
          requestedAtUtc: fixedNow.toIso8601String(),
        ),
        nowUtc: fixedNow,
      );
      expect(quotaEsc.isSuccess, isTrue);
      expect(quotaEsc.value!.discussionEntry.eventKind, equals('budget_exceeded'));
    });
  });
}
