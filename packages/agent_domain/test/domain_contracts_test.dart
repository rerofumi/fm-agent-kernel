import 'package:agent_domain/agent_domain.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

void main() {
  group('ExecutionRoots ([D-802], [D-1320], REQ-08)', () {
    test('mode resolution, stateRootDir, personaId validation, and JSON round-trip',
        () {
      const modeA = ExecutionRoots(
        targetWorkspaceDir: '/repo/app',
        isTargetDerivedFromAgentHome: false,
      );
      expect(modeA.mode, ExecutionMode.modeA);
      expect(modeA.isBotMode, isFalse);
      expect(modeA.stateRootDir, '/repo/app');

      const modeB = ExecutionRoots(
        agentHomeDir: '/bots/main',
        personaId: 'default',
        personaDir: '/bots/main',
        targetWorkspaceDir: '/bots/main',
        isTargetDerivedFromAgentHome: true,
      );
      expect(modeB.mode, ExecutionMode.modeB);
      expect(modeB.isBotMode, isTrue);
      expect(modeB.stateRootDir, '/bots/main');

      const modeC = ExecutionRoots(
        agentHomeDir: '/bots/main',
        personaId: 'reviewer',
        personaDir: '/bots/main/profiles/reviewer',
        targetWorkspaceDir: '/repo/external',
        isTargetDerivedFromAgentHome: false,
      );
      expect(modeC.mode, ExecutionMode.modeC);
      expect(modeC.stateRootDir, '/bots/main');
      expect(ExecutionRoots.fromJson(modeC.toJson()), equals(modeC));

      expect(ExecutionRoots.isValidPersonaId('default'), isTrue);
      expect(ExecutionRoots.isValidPersonaId('rev_01-a'), isTrue);
      expect(ExecutionRoots.isValidPersonaId(''), isFalse);
      expect(ExecutionRoots.isValidPersonaId('.'), isFalse);
      expect(ExecutionRoots.isValidPersonaId('..'), isFalse);
      expect(ExecutionRoots.isValidPersonaId('../escape'), isFalse);
      expect(ExecutionRoots.isValidPersonaId(r'a\b'), isFalse);
      expect(ExecutionRoots.isValidPersonaId('a/b'), isFalse);
      expect(ExecutionRoots.isValidPersonaId('a' * 65), isFalse);
    });
  });

  group('SkillMaturityEvaluator ([D-811], [D-1320], REQ-08)', () {
    test('shouldPromoteTentativeToVerified enforces 2->3 and 66.7% vs 75.0% boundaries',
        () {
      // 2/2 -> stays tentative (successCount < 3)
      expect(
        SkillMaturityEvaluator.shouldPromoteTentativeToVerified(
          currentMaturity: SkillMaturity.tentative,
          stats: const SkillTelemetryStats(
            activatedCount: 2,
            successCount: 2,
            reworkCount: 0,
          ),
        ),
        isFalse,
      );

      // 3/3 (100%) -> promotes to verified
      expect(
        SkillMaturityEvaluator.shouldPromoteTentativeToVerified(
          currentMaturity: SkillMaturity.tentative,
          stats: const SkillTelemetryStats(
            activatedCount: 3,
            successCount: 3,
            reworkCount: 0,
          ),
        ),
        isTrue,
      );

      // 3/4 (75.0%) -> promotes to verified
      expect(
        SkillMaturityEvaluator.shouldPromoteTentativeToVerified(
          currentMaturity: SkillMaturity.tentative,
          stats: const SkillTelemetryStats(
            activatedCount: 4,
            successCount: 3,
            reworkCount: 1,
          ),
        ),
        isTrue,
      );

      // 4/6 (66.7%) -> stays tentative
      expect(
        SkillMaturityEvaluator.shouldPromoteTentativeToVerified(
          currentMaturity: SkillMaturity.tentative,
          stats: const SkillTelemetryStats(
            activatedCount: 6,
            successCount: 4,
            reworkCount: 2,
          ),
        ),
        isFalse,
      );

      // 2/3 (66.7%) -> stays tentative
      expect(
        SkillMaturityEvaluator.shouldPromoteTentativeToVerified(
          currentMaturity: SkillMaturity.tentative,
          stats: const SkillTelemetryStats(
            activatedCount: 3,
            successCount: 2,
            reworkCount: 1,
          ),
        ),
        isFalse,
      );

      // Already verified/core -> false
      expect(
        SkillMaturityEvaluator.shouldPromoteTentativeToVerified(
          currentMaturity: SkillMaturity.verified,
          stats: const SkillTelemetryStats(
            activatedCount: 5,
            successCount: 5,
            reworkCount: 0,
          ),
        ),
        isFalse,
      );
    });
  });

  group('SessionKey & StopReason ([D-815], [D-817], [D-1320])', () {
    test('SessionKey canonicalKey, encodedFileStem, and validation', () {
      final keyA = SessionKey(personaId: 'reviewer', contextId: 'card:01');
      final keyB = SessionKey(personaId: 'reviewer', contextId: 'card:02');
      final keyDefault = SessionKey(personaId: '  ', contextId: 'chat:main');

      expect(keyA.canonicalKey, 'reviewer::card:01');
      expect(keyDefault.personaId, 'default');
      expect(keyA.encodedFileStem, isNot(equals(keyB.encodedFileStem)));
      expect(
        keyA.encodedFileStem,
        matches(RegExp(r'^[a-zA-Z0-9_-]+__[a-zA-Z0-9_-]+__[0-9a-f]{12}$')),
      );
      expect(SessionKey.fromJson(keyA.toJson()), equals(keyA));
      expect(
        () => SessionKey(personaId: 'default', contextId: '   '),
        throwsArgumentError,
      );
    });

    test('StopReason, PendingInputRequest, and BlockReport round-trip', () {
      expect(StopReason.needsInput.acpStopReason, 'end_turn');
      expect(StopReason.needsInput.isSuspended, isTrue);
      expect(StopReason.blocked.isSuspended, isTrue);
      expect(StopReason.replanRequired.isSuspended, isTrue);
      expect(StopReason.endTurn.isSuspended, isFalse);
      expect(StopReason.tryParse('needs_input'), StopReason.needsInput);

      final pending = PendingInputRequest(
        requestId: 'req_0001',
        question: 'Choose TTL?',
        options: const <String>['15m', '60m'],
        contextSummary: 'JWT implementation',
        targetActor: 'user',
        requestedAtUtc: '2026-11-29T08:00:00.000Z',
      );
      final pendingRestored = PendingInputRequest.fromJson(pending.toJson());
      expect(pendingRestored.requestId, 'req_0001');
      expect(pendingRestored.options, <String>['15m', '60m']);

      const block = BlockReport(
        reportId: 'blk_0002',
        reason: 'Spec conflict',
        blockerType: 'replan_required',
        details: 'Missing schema',
        reportedAtUtc: '2026-11-29T08:01:00.000Z',
      );
      final blockRestored = BlockReport.fromJson(block.toJson());
      expect(blockRestored.blockerType, 'replan_required');
      expect(blockRestored.details, 'Missing schema');
    });
  });

  group('StackedTaskRegistry ([D-311], [D-1320])', () {
    test('orders descendants topologically and rejects cycles/duplicates/parent removal',
        () {
      final reg = StackedTaskRegistry();
      StackedTaskNode mk(String id, {String? parent}) => StackedTaskNode(
            taskId: id,
            title: 'Task $id',
            parentTaskId: parent,
            baseChangeId: 'base',
            workingChangeId: 'chg_$id',
            commitId: 'commit_$id',
            workspaceName: 'ws-task-$id',
            workspaceRoot: '/repo/.agent_os/ws/task_$id',
          );

      expect(reg.register(mk('a')).ok, isTrue);
      expect(reg.register(mk('b', parent: 'a')).ok, isTrue);
      expect(reg.register(mk('c', parent: 'a')).ok, isTrue);
      expect(reg.register(mk('d', parent: 'b')).ok, isTrue);

      final desc = reg.descendantsInTopologicalOrder('a');
      expect(desc.map((n) => n.taskId).toList(), <String>['b', 'c', 'd']);

      final remFail = reg.remove('a');
      expect(remFail.ok, isFalse);
      expect(remFail.error!.code, SyscallErrorCode.econflict);

      final dup = reg.register(mk('d'));
      expect(dup.ok, isFalse);
      expect(dup.error!.code, SyscallErrorCode.eexist);
    });
  });

  group('Domain ReasoningEffort serialization contracts ([D-1003], [D-1320])', () {
    test('PersonaManifest omits null key, round-trips non-null, and fails closed on invalid JSON',
        () {
      final legacyManifest = PersonaManifest(personaId: 'coder');
      final legacyJson = legacyManifest.toJson();
      expect(legacyJson.containsKey('preferredReasoningEffort'), isFalse);

      final restoredLegacy = PersonaManifest.fromJson(<String, dynamic>{
        'personaId': 'coder',
        'displayName': 'Coder',
      });
      expect(restoredLegacy.preferredReasoningEffort, isNull);

      final manifest = PersonaManifest(
        personaId: 'architect',
        preferredReasoningEffort: ReasoningEffort.xhigh,
        fieldSources: const <String, String>{
          'preferredReasoningEffort': 'profile.yaml',
        },
      );
      final json = manifest.toJson();
      expect(json['preferredReasoningEffort'], 'xhigh');
      expect(
        (json['fieldSources'] as Map<String, String>)['preferredReasoningEffort'],
        'profile.yaml',
      );

      final roundTripped = PersonaManifest.fromJson(json);
      expect(roundTripped.preferredReasoningEffort, ReasoningEffort.xhigh);
      expect(
        roundTripped.fieldSources['preferredReasoningEffort'],
        'profile.yaml',
      );

      final defaultJson = PersonaManifest.fromJson(<String, dynamic>{
        'personaId': 'architect',
        'preferredReasoningEffort': 'default',
      });
      expect(defaultJson.preferredReasoningEffort, isNull);

      expect(
        () => PersonaManifest.fromJson(<String, dynamic>{
          'personaId': 'architect',
          'preferredReasoningEffort': 'turbo',
        }),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('INVALID_REASONING_EFFORT'),
          ),
        ),
      );
      expect(
        () => PersonaManifest.fromJson(<String, dynamic>{
          'personaId': 'architect',
          'preferredReasoningEffort': 42,
        }),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('INVALID_REASONING_EFFORT'),
          ),
        ),
      );
    });

    test('StackedTaskNode omits null key, serializes non-null, and syncs via StackedTaskRegistry.upsert',
        () {
      final nodeNull = StackedTaskNode(
        taskId: 'task-1',
        title: 'Task 1',
        baseChangeId: 'b1',
        workingChangeId: 'w1',
        commitId: 'c1',
        workspaceName: 'ws-1',
        workspaceRoot: '/tmp/ws-1',
      );
      expect(nodeNull.assignedReasoningEffort, isNull);
      expect(nodeNull.toJson().containsKey('assignedReasoningEffort'), isFalse);

      final registry = StackedTaskRegistry();
      expect(registry.register(nodeNull).isSuccess, isTrue);

      final updated = StackedTaskNode(
        taskId: 'task-1',
        title: 'Task 1 Updated',
        baseChangeId: 'b1',
        workingChangeId: 'w1',
        commitId: 'c1',
        workspaceName: 'ws-1',
        workspaceRoot: '/tmp/ws-1',
        assignedReasoningEffort: ReasoningEffort.xhigh,
      );
      final upserted = registry.upsert(updated);
      expect(upserted.isSuccess, isTrue);
      expect(upserted.value!.assignedReasoningEffort, ReasoningEffort.xhigh);
      expect(upserted.value!.toJson()['assignedReasoningEffort'], 'xhigh');

      final cleared = StackedTaskNode(
        taskId: 'task-1',
        title: 'Task 1 Cleared',
        baseChangeId: 'b1',
        workingChangeId: 'w1',
        commitId: 'c1',
        workspaceName: 'ws-1',
        workspaceRoot: '/tmp/ws-1',
        assignedReasoningEffort: null,
      );
      final upsertedClear = registry.upsert(cleared);
      expect(upsertedClear.isSuccess, isTrue);
      expect(upsertedClear.value!.assignedReasoningEffort, isNull);
      expect(
        upsertedClear.value!.toJson().containsKey('assignedReasoningEffort'),
        isFalse,
      );
    });

    test('BoardCard supports JSON round-trip, snake_case, legacy missing key, copyWith clear, and toStackedTaskNode',
        () {
      final cardLegacy = BoardCard(
        cardId: 'card-1',
        title: 'Legacy Card',
        targetWorkspaceDir: '/repo',
        workspaceRoot: '/repo/.agent_os/ws/card-1',
        createdAtUtc: '2026-12-01T00:00:00Z',
      );
      final legacyJson = cardLegacy.toJson();
      expect(legacyJson.containsKey('assignedReasoningEffort'), isFalse);

      final restoredLegacy = BoardCard.fromJson(legacyJson);
      expect(restoredLegacy.assignedReasoningEffort, isNull);

      final cardWithEffort = cardLegacy.copyWith(
        assignedReasoningEffort: ReasoningEffort.max,
      );
      expect(cardWithEffort.assignedReasoningEffort, ReasoningEffort.max);
      expect(cardWithEffort.toJson()['assignedReasoningEffort'], 'max');

      final roundTripped = BoardCard.fromJson(cardWithEffort.toJson());
      expect(roundTripped.assignedReasoningEffort, ReasoningEffort.max);

      final stacked = cardWithEffort.toStackedTaskNode();
      expect(stacked.assignedReasoningEffort, ReasoningEffort.max);

      final clearedCard = cardWithEffort.copyWith(
        clearAssignedReasoningEffort: true,
      );
      expect(clearedCard.assignedReasoningEffort, isNull);
      expect(clearedCard.toJson().containsKey('assignedReasoningEffort'), isFalse);

      final clearedViaSentinel = cardWithEffort.copyWith(
        assignedReasoningEffort: null,
      );
      expect(clearedViaSentinel.assignedReasoningEffort, isNull);

      // snake_case & default/empty compatibility
      final snakeJson = Map<String, dynamic>.from(legacyJson)
        ..['assigned_reasoning_effort'] = 'minimal';
      expect(
        BoardCard.fromJson(snakeJson).assignedReasoningEffort,
        ReasoningEffort.minimal,
      );

      final defaultJson = Map<String, dynamic>.from(legacyJson)
        ..['assignedReasoningEffort'] = 'default';
      expect(BoardCard.fromJson(defaultJson).assignedReasoningEffort, isNull);

      final emptyJson = Map<String, dynamic>.from(legacyJson)
        ..['assigned_reasoning_effort'] = '';
      expect(BoardCard.fromJson(emptyJson).assignedReasoningEffort, isNull);

      final invalidJson = Map<String, dynamic>.from(legacyJson)
        ..['assignedReasoningEffort'] = 'none';
      expect(
        () => BoardCard.fromJson(invalidJson),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('INVALID_REASONING_EFFORT'),
          ),
        ),
      );
    });
  });
}
