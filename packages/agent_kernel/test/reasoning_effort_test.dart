import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

void main() {
  group('ReasoningEffort enum & ordering ([D-1002])', () {
    test('defines 7 ascending levels off < minimal < low < medium < high < xhigh < max', () {
      expect(ReasoningEffort.values, <ReasoningEffort>[
        ReasoningEffort.off,
        ReasoningEffort.minimal,
        ReasoningEffort.low,
        ReasoningEffort.medium,
        ReasoningEffort.high,
        ReasoningEffort.xhigh,
        ReasoningEffort.max,
      ]);

      expect(
        ReasoningEffort.values.map((e) => e.rank).toList(),
        <int>[0, 1, 2, 3, 4, 5, 6],
      );
      expect(
        ReasoningEffort.values.map((e) => e.wireValue).toList(),
        ReasoningEffort.allowedWireValues,
      );
      expect(ReasoningEffort.defaultToken, 'default');
    });

    test('openAiWireValue maps off -> "none" and preserves other 6 wire values', () {
      expect(ReasoningEffort.off.openAiWireValue, 'none');
      expect(ReasoningEffort.minimal.openAiWireValue, 'minimal');
      expect(ReasoningEffort.low.openAiWireValue, 'low');
      expect(ReasoningEffort.medium.openAiWireValue, 'medium');
      expect(ReasoningEffort.high.openAiWireValue, 'high');
      expect(ReasoningEffort.xhigh.openAiWireValue, 'xhigh');
      expect(ReasoningEffort.max.openAiWireValue, 'max');
    });

    test('distanceTo computes symmetric absolute rank distance', () {
      expect(ReasoningEffort.off.distanceTo(ReasoningEffort.max), 6);
      expect(ReasoningEffort.max.distanceTo(ReasoningEffort.off), 6);
      expect(ReasoningEffort.medium.distanceTo(ReasoningEffort.low), 1);
      expect(ReasoningEffort.medium.distanceTo(ReasoningEffort.high), 1);
      expect(ReasoningEffort.high.distanceTo(ReasoningEffort.high), 0);
    });
  });

  group('ReasoningEffort parsing ([D-1002])', () {
    test('tryParse normalizes case and whitespace and rejects default/none/unknown', () {
      for (final level in ReasoningEffort.values) {
        expect(ReasoningEffort.tryParse(level.wireValue), level);
        expect(
          ReasoningEffort.tryParse('  ${level.wireValue.toUpperCase()} \t'),
          level,
        );
      }
      expect(ReasoningEffort.tryParse(null), isNull);
      expect(ReasoningEffort.tryParse(''), isNull);
      expect(ReasoningEffort.tryParse('   '), isNull);
      expect(ReasoningEffort.tryParse('default'), isNull);
      expect(ReasoningEffort.tryParse('DEFAULT'), isNull);
      expect(ReasoningEffort.tryParse('none'), isNull);
      expect(ReasoningEffort.tryParse('turbo'), isNull);
    });

    test('parseOptional distinguishes omitted, explicitDefault, concrete value, and EINVAL', () {
      final nullRes = ReasoningEffort.parseOptional(null);
      expect(nullRes.isSuccess, isTrue);
      expect(nullRes.value!.kind, ReasoningEffortParseKind.omitted);
      expect(nullRes.value!.isOmitted, isTrue);
      expect(nullRes.value!.isExplicitDefault, isFalse);
      expect(nullRes.value!.effort, isNull);

      final blankRes = ReasoningEffort.parseOptional('   ');
      expect(blankRes.isSuccess, isTrue);
      expect(blankRes.value!.isOmitted, isTrue);
      expect(blankRes.value!.effort, isNull);

      final defaultRes = ReasoningEffort.parseOptional('  DeFaUlT ');
      expect(defaultRes.isSuccess, isTrue);
      expect(defaultRes.value!.kind, ReasoningEffortParseKind.explicitDefault);
      expect(defaultRes.value!.isOmitted, isFalse);
      expect(defaultRes.value!.isExplicitDefault, isTrue);
      expect(defaultRes.value!.effort, isNull);

      final valueRes = ReasoningEffort.parseOptional(' XHIGH ');
      expect(valueRes.isSuccess, isTrue);
      expect(valueRes.value!.kind, ReasoningEffortParseKind.value);
      expect(valueRes.value!.isOmitted, isFalse);
      expect(valueRes.value!.isExplicitDefault, isFalse);
      expect(valueRes.value!.effort, ReasoningEffort.xhigh);

      for (final bad in <Object>['none', 'turbo', 'ultra', 123, true, <String>[]]) {
        final errRes = ReasoningEffort.parseOptional(bad, fieldName: 'effort');
        expect(errRes.isFailure, isTrue, reason: 'Expected EINVAL for $bad');
        expect(errRes.error!.code, SyscallErrorCode.einval);
        expect(errRes.error!.reason, 'INVALID_REASONING_EFFORT');
        expect(errRes.error!.recoverable, isTrue);
        expect(errRes.error!.hint, isNotNull);
      }
    });

    test('parseStrict respects allowDefault flag', () {
      final allowedDefault = ReasoningEffort.parseStrict(
        'default',
        allowDefault: true,
      );
      expect(allowedDefault.isSuccess, isTrue);
      expect(allowedDefault.value, isNull);

      final disallowedDefault = ReasoningEffort.parseStrict(
        'default',
        allowDefault: false,
      );
      expect(disallowedDefault.isFailure, isTrue);
      expect(disallowedDefault.error!.code, SyscallErrorCode.einval);
      expect(disallowedDefault.error!.reason, 'INVALID_REASONING_EFFORT');

      final omittedWhenDisallowed = ReasoningEffort.parseStrict(
        null,
        allowDefault: false,
      );
      expect(omittedWhenDisallowed.isSuccess, isTrue);
      expect(omittedWhenDisallowed.value, isNull);

      final valid = ReasoningEffort.parseStrict('low', allowDefault: false);
      expect(valid.isSuccess, isTrue);
      expect(valid.value, ReasoningEffort.low);

      final invalid = ReasoningEffort.parseStrict('none');
      expect(invalid.isFailure, isTrue);
      expect(invalid.error!.code, SyscallErrorCode.einval);
      expect(invalid.error!.reason, 'INVALID_REASONING_EFFORT');
    });
  });

  group('ReasoningEffort.shiftToNearest ([D-1002], B-02)', () {
    test('throws ArgumentError on empty supported iterable', () {
      expect(
        () => ReasoningEffort.medium.shiftToNearest(const <ReasoningEffort>[]),
        throwsArgumentError,
      );
    });

    test('returns unshifted result when requested level is supported', () {
      final res = ReasoningEffort.high.shiftToNearest(const <ReasoningEffort>[
        ReasoningEffort.low,
        ReasoningEffort.medium,
        ReasoningEffort.high,
      ]);
      expect(res.requested, ReasoningEffort.high);
      expect(res.effective, ReasoningEffort.high);
      expect(res.shifted, isFalse);
    });

    test('shifts to nearest supported level when unsupported', () {
      final offToMin = ReasoningEffort.off.shiftToNearest(
        const <ReasoningEffort>[ReasoningEffort.minimal, ReasoningEffort.low],
      );
      expect(offToMin.requested, ReasoningEffort.off);
      expect(offToMin.effective, ReasoningEffort.minimal);
      expect(offToMin.shifted, isTrue);

      final maxToHigh = ReasoningEffort.max.shiftToNearest(
        const <ReasoningEffort>[
          ReasoningEffort.low,
          ReasoningEffort.medium,
          ReasoningEffort.high,
        ],
      );
      expect(maxToHigh.requested, ReasoningEffort.max);
      expect(maxToHigh.effective, ReasoningEffort.high);
      expect(maxToHigh.shifted, isTrue);

      final offToMedium = ReasoningEffort.off.shiftToNearest(
        const <ReasoningEffort>[
          ReasoningEffort.medium,
          ReasoningEffort.high,
          ReasoningEffort.xhigh,
        ],
      );
      expect(offToMedium.effective, ReasoningEffort.medium);
      expect(offToMedium.shifted, isTrue);
    });

    test('breaks equidistant ties deterministically toward the lower rank regardless of input order', () {
      // medium(3) -> {low(2), high(4)} => low(2)
      final medLowFirst = ReasoningEffort.medium.shiftToNearest(
        const <ReasoningEffort>[ReasoningEffort.low, ReasoningEffort.high],
      );
      final medHighFirst = ReasoningEffort.medium.shiftToNearest(
        const <ReasoningEffort>[ReasoningEffort.high, ReasoningEffort.low],
      );
      expect(medLowFirst.effective, ReasoningEffort.low);
      expect(medLowFirst.shifted, isTrue);
      expect(medHighFirst.effective, ReasoningEffort.low);
      expect(medHighFirst.shifted, isTrue);

      // minimal(1) -> {off(0), low(2)} => off(0)
      final minHighFirst = ReasoningEffort.minimal.shiftToNearest(
        const <ReasoningEffort>[ReasoningEffort.low, ReasoningEffort.off],
      );
      expect(minHighFirst.effective, ReasoningEffort.off);
      expect(minHighFirst.shifted, isTrue);

      // high(4) -> {medium(3), xhigh(5)} => medium(3)
      final highUpperFirst = ReasoningEffort.high.shiftToNearest(
        const <ReasoningEffort>[ReasoningEffort.xhigh, ReasoningEffort.medium],
      );
      expect(highUpperFirst.effective, ReasoningEffort.medium);
      expect(highUpperFirst.shifted, isTrue);

      // xhigh(5) -> {high(4), max(6)} => high(4)
      final xhighMaxFirst = ReasoningEffort.xhigh.shiftToNearest(
        const <ReasoningEffort>[ReasoningEffort.max, ReasoningEffort.high],
      );
      expect(xhighMaxFirst.effective, ReasoningEffort.high);
      expect(xhighMaxFirst.shifted, isTrue);
    });
  });

  group('agent_kernel 8 contract models extension ([D-1003], B-01)', () {
    ProjectedPrompt makeDummyPrompt() {
      return ProjectedPrompt(
        messages: const <ProjectedMessage>[],
        tools: const <SyscallToolSchema>[],
      );
    }

    test('1. LlmChatRequest defaults reasoningEffort to null and preserves explicit value', () {
      const model = ModelIdentifier(
        provider: LlmProviderId.openai,
        modelName: 'gpt-5.4',
      );
      final reqDefault = LlmChatRequest(
        sessionId: 's1',
        sessionUuid: 'u1',
        model: model,
        prompt: makeDummyPrompt(),
      );
      expect(reqDefault.reasoningEffort, isNull);

      final reqExplicit = LlmChatRequest(
        sessionId: 's1',
        sessionUuid: 'u1',
        model: model,
        prompt: makeDummyPrompt(),
        reasoningEffort: ReasoningEffort.high,
      );
      expect(reqExplicit.reasoningEffort, ReasoningEffort.high);
    });

    test('2. PersonaManifest omits null key, round-trips non-null, and fails closed on invalid JSON', () {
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

    test('3. SpawnSpec distinguishes omitted vs explicit value vs explicit default and asserts mutual exclusion', () {
      final omitted = SpawnSpec(
        profile: ProcessProfileId.explorer,
        taskPrompt: 'inspect repo',
      );
      expect(omitted.reasoningEffort, isNull);
      expect(omitted.reasoningEffortExplicitDefault, isFalse);
      expect(omitted.hasExplicitReasoningEffort, isFalse);
      expect(omitted.toJson().containsKey('reasoningEffort'), isFalse);

      final explicitValue = SpawnSpec(
        profile: ProcessProfileId.workspaceWorker,
        taskPrompt: 'implement fix',
        reasoningEffort: ReasoningEffort.low,
      );
      expect(explicitValue.reasoningEffort, ReasoningEffort.low);
      expect(explicitValue.reasoningEffortExplicitDefault, isFalse);
      expect(explicitValue.hasExplicitReasoningEffort, isTrue);
      expect(explicitValue.toJson()['reasoningEffort'], 'low');

      final explicitDefault = SpawnSpec(
        profile: ProcessProfileId.explorer,
        taskPrompt: 'quick scan',
        reasoningEffortExplicitDefault: true,
      );
      expect(explicitDefault.reasoningEffort, isNull);
      expect(explicitDefault.reasoningEffortExplicitDefault, isTrue);
      expect(explicitDefault.hasExplicitReasoningEffort, isTrue);
      expect(explicitDefault.toJson()['reasoningEffort'], 'default');

      expect(
        () => SpawnSpec(
          profile: ProcessProfileId.explorer,
          taskPrompt: 'contradiction',
          reasoningEffort: ReasoningEffort.high,
          reasoningEffortExplicitDefault: true,
        ),
        throwsA(isA<AssertionError>()),
      );
    });

    test('4. ChildRunningSnapshot omits null reasoningEffort and serializes non-null value', () {
      const snapNull = ChildRunningSnapshot(
        pid: 2,
        logicalTaskId: 't-1',
        name: 'worker',
        profile: ProcessProfileId.explorer,
        state: 'running',
        model: 'openai/gpt-5.4',
        attemptIndex: 0,
        maxWallTimeMs: 60000,
        consumedTokens: 100,
        consumedCostMicroUsd: 10,
      );
      expect(snapNull.reasoningEffort, isNull);
      expect(snapNull.toJson().containsKey('reasoningEffort'), isFalse);

      const snapSet = ChildRunningSnapshot(
        pid: 3,
        logicalTaskId: 't-2',
        name: 'worker-2',
        profile: ProcessProfileId.workspaceWorker,
        state: 'running',
        model: 'openai/gpt-5.4',
        reasoningEffort: 'high',
        attemptIndex: 1,
        maxWallTimeMs: 60000,
        consumedTokens: 200,
        consumedCostMicroUsd: 20,
      );
      expect(snapSet.reasoningEffort, 'high');
      expect(snapSet.toJson()['reasoningEffort'], 'high');
    });

    test('5. StackedTaskNode omits null key, serializes non-null, and syncs via StackedTaskRegistry.upsert', () {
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

    test('6. BoardCard supports JSON round-trip, snake_case, legacy missing key, copyWith clear, and toStackedTaskNode', () {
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

    test('7. LlmHookContext defaults reasoningEffort to null and propagates explicit value', () {
      const model = ModelIdentifier(
        provider: LlmProviderId.gemini,
        modelName: 'gemini-3-pro-preview',
      );
      final ctxNull = LlmHookContext(
        pid: 1,
        ring: ProtectionRing.ring2,
        sessionId: 's1',
        turnIndex: 0,
        model: model,
        prompt: makeDummyPrompt(),
      );
      expect(ctxNull.reasoningEffort, isNull);

      final ctxSet = LlmHookContext(
        pid: 1,
        ring: ProtectionRing.ring2,
        sessionId: 's1',
        turnIndex: 1,
        model: model,
        prompt: makeDummyPrompt(),
        reasoningEffort: ReasoningEffort.medium,
      );
      expect(ctxSet.reasoningEffort, ReasoningEffort.medium);
    });

    test('8. LlmIoAuditRecord omits all 3 keys when unspecified and emits them when specified', () {
      final now = DateTime.utc(2026, 12, 1, 6, 0, 0);
      final unspecified = LlmIoAuditRecord(
        seq: 1,
        turnIndex: 0,
        timestamp: now,
        sessionId: 's1',
        provider: 'openai',
        model: 'gpt-5.4',
        ok: true,
        promptTokens: 10,
        completionTokens: 5,
        totalTokens: 15,
        durationMs: 100,
        toolCallsCount: 0,
      );
      final unspecJson = unspecified.toJson();
      expect(unspecJson.containsKey('requestedReasoningEffort'), isFalse);
      expect(unspecJson.containsKey('effectiveReasoningEffort'), isFalse);
      expect(unspecJson.containsKey('reasoningEffortShifted'), isFalse);

      final shiftedRecord = LlmIoAuditRecord(
        seq: 2,
        turnIndex: 1,
        timestamp: now,
        sessionId: 's1',
        provider: 'openai',
        model: 'o3',
        ok: true,
        promptTokens: 10,
        completionTokens: 5,
        totalTokens: 15,
        durationMs: 120,
        toolCallsCount: 0,
        requestedReasoningEffort: 'off',
        effectiveReasoningEffort: 'low',
        reasoningEffortShifted: true,
      );
      final shiftedJson = shiftedRecord.toJson();
      expect(shiftedJson['requestedReasoningEffort'], 'off');
      expect(shiftedJson['effectiveReasoningEffort'], 'low');
      expect(shiftedJson['reasoningEffortShifted'], isTrue);

      final omittedModelRecord = LlmIoAuditRecord(
        seq: 3,
        turnIndex: 2,
        timestamp: now,
        sessionId: 's1',
        provider: 'openai',
        model: 'gpt-4o',
        ok: true,
        promptTokens: 10,
        completionTokens: 5,
        totalTokens: 15,
        durationMs: 90,
        toolCallsCount: 0,
        requestedReasoningEffort: 'high',
        effectiveReasoningEffort: 'omitted',
        reasoningEffortShifted: true,
      );
      final omittedJson = omittedModelRecord.toJson();
      expect(omittedJson['requestedReasoningEffort'], 'high');
      expect(omittedJson['effectiveReasoningEffort'], 'omitted');
      expect(omittedJson['reasoningEffortShifted'], isTrue);
    });
  });
}
