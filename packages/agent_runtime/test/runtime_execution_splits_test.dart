import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_runtime/src/process_runner.dart' as direct_runner;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('LeadingPassStreamGate ([D-1919])', () {
    test('recognizes strict [PASS] / PASS tokens and valid prefixes', () {
      expect(LeadingPassStreamGate.isPassToken('[PASS]'), isTrue);
      expect(LeadingPassStreamGate.isPassToken('  pass \n'), isTrue);
      expect(LeadingPassStreamGate.isPassToken('[PASS] extra'), isFalse);
      expect(LeadingPassStreamGate.isPassToken('Hello'), isFalse);

      expect(LeadingPassStreamGate.couldStillBePassPrefix(''), isTrue);
      expect(LeadingPassStreamGate.couldStillBePassPrefix('  [PA'), isTrue);
      expect(LeadingPassStreamGate.couldStillBePassPrefix('PA'), isTrue);
      expect(LeadingPassStreamGate.couldStillBePassPrefix('[PASS]'), isTrue);
      expect(LeadingPassStreamGate.couldStillBePassPrefix('Hello'), isFalse);
      expect(
        LeadingPassStreamGate.couldStillBePassPrefix('[PASS] more'),
        isFalse,
      );
    });

    test('buffers [PASS] chunks and suppresses downstream emission on pass', () {
      final gate = LeadingPassStreamGate();
      final dispatched = <LlmStreamEvent>[];
      void dispatch(
        int turnIndex,
        LlmStreamEvent event,
        void Function(LlmStreamEvent event)? externalSink,
      ) {
        dispatched.add(event);
        externalSink?.call(event);
      }

      gate.beginTurn(suppressLeadingPassStream: true);
      gate.handleStreamEvent(
        turnIndex: 1,
        event: const LlmTextDelta('[PA'),
        dispatch: dispatch,
      );
      gate.handleStreamEvent(
        turnIndex: 1,
        event: const LlmTextDelta('SS]'),
        dispatch: dispatch,
      );

      expect(dispatched, isEmpty);
      expect(gate.bufferedEventCount, 2);
      expect(gate.shouldSuppressFinalText('[PASS]'), isTrue);

      gate.discardBuffered();
      expect(gate.bufferedEventCount, 0);
      expect(dispatched, isEmpty);
    });

    test('flushes buffered chunks in FIFO order when text diverges from [PASS]', () {
      final gate = LeadingPassStreamGate();
      final dispatchedTexts = <String>[];
      void dispatch(
        int turnIndex,
        LlmStreamEvent event,
        void Function(LlmStreamEvent event)? externalSink,
      ) {
        if (event is LlmTextDelta) {
          dispatchedTexts.add(event.text);
        }
      }

      gate.beginTurn(suppressLeadingPassStream: true);
      gate.handleStreamEvent(
        turnIndex: 1,
        event: const LlmTextDelta('PA'),
        dispatch: dispatch,
      );
      expect(dispatchedTexts, isEmpty);

      gate.handleStreamEvent(
        turnIndex: 1,
        event: const LlmTextDelta('RTIAL update'),
        dispatch: dispatch,
      );
      expect(gate.isReleased, isTrue);
      expect(dispatchedTexts, <String>['PA', 'RTIAL update']);
      expect(gate.shouldSuppressFinalText('PARTIAL update'), isFalse);
    });

    test(
      'immediately opens gate and disables suppression when mutating board tool is called',
      () {
        expect(
          direct_runner.LeadAgent.passGateMutatingBoardTools,
          equals(SyscallCatalog.passGateMutatingBoardToolNames),
        );

        final gate = LeadingPassStreamGate();
        final dispatched = <LlmStreamEvent>[];
        void dispatch(
          int turnIndex,
          LlmStreamEvent event,
          void Function(LlmStreamEvent event)? externalSink,
        ) {
          dispatched.add(event);
        }

        gate.beginTurn(suppressLeadingPassStream: true);
        gate.handleStreamEvent(
          turnIndex: 1,
          event: const LlmTextDelta('['),
          dispatch: dispatch,
        );
        expect(dispatched, isEmpty);

        gate.handleStreamEvent(
          turnIndex: 1,
          event: LlmToolCallEvent(
            LlmToolCallSpec(
              id: 'call_1',
              name: 'sys_board_update',
              arguments: const <String, dynamic>{'cardId': 'C-1'},
            ),
          ),
          dispatch: dispatch,
        );
        expect(gate.isReleased, isTrue);
        expect(gate.mutatingToolCalled, isTrue);
        expect(dispatched.length, 2);
        expect(gate.shouldSuppressFinalText('[PASS]'), isFalse);
      },
    );
  });

  group('RetryBudgetPolicy ([D-1919])', () {
    ProcessControlBlock buildParentPcb({
      ResourceQuota quota = const ResourceQuota(
        maxTotalTokens: 10000,
        maxUncachedPromptTokens: 5000,
        maxCostMicroUsd: 1000,
      ),
    }) {
      return ProcessControlBlock(
        pid: 1,
        name: 'parent',
        ring: ProtectionRing.ring2,
        cspace: CapabilityTable(),
        quota: quota,
        namespace: const VfsNamespace.empty(),
        memory: VirtualContextMemory(
          sessionId: 'sess_retry',
          systemInstruction: PinnedSystemInstruction(
            instruction: '',
            tools: const <SyscallToolSchema>[],
          ),
        ),
      );
    }

    test('classifies non-retryable vs retryable failure reasons', () {
      expect(
        RetryBudgetPolicy.isNonRetryableFailure(reason: 'KILLED_BY_SIGNAL'),
        isTrue,
      );
      expect(
        RetryBudgetPolicy.isNonRetryableFailure(reason: 'TOKEN_QUOTA_EXCEEDED'),
        isTrue,
      );
      expect(
        RetryBudgetPolicy.isNonRetryableFailure(reason: 'COST_QUOTA_EXCEEDED'),
        isTrue,
      );
      expect(
        RetryBudgetPolicy.isNonRetryableFailure(reason: 'HEARTBEAT_TIMEOUT'),
        isFalse,
      );
      expect(
        RetryBudgetPolicy.isNonRetryableFailure(reason: 'WORKER_CRASHED'),
        isFalse,
      );
    });

    test('computes remaining retry budget and denies exhausted budgets', () {
      final parent = buildParentPcb();

      final allowDecision = RetryBudgetPolicy.evaluateRetryBudget(
        initialTaskMaxTokens: 4000,
        cumulativeConsumedTokens: 1000,
        initialTaskMaxUncachedPromptTokens: 2000,
        cumulativeConsumedUncachedPromptTokens: 500,
        initialTaskMaxCostMicroUsd: 500,
        cumulativeConsumedCostMicroUsd: 100,
        parent: parent,
      );
      expect(allowDecision.canRetry, isTrue);
      expect(allowDecision.remainingTokens, 3000);
      expect(allowDecision.remainingUncachedTokens, 1500);
      expect(allowDecision.remainingCostMicroUsd, 400);

      final lowTokenDecision = RetryBudgetPolicy.evaluateRetryBudget(
        initialTaskMaxTokens: 1000,
        cumulativeConsumedTokens:
            1000 - (SupervisionPolicy.minRetryTokenReserve - 1),
        initialTaskMaxUncachedPromptTokens: 1000,
        cumulativeConsumedUncachedPromptTokens: 100,
        initialTaskMaxCostMicroUsd: 500,
        cumulativeConsumedCostMicroUsd: 100,
        parent: parent,
      );
      expect(lowTokenDecision.canRetry, isFalse);
      expect(lowTokenDecision.denyReason, 'RETRY_BUDGET_EXHAUSTED');

      final zeroCostDecision = RetryBudgetPolicy.evaluateRetryBudget(
        initialTaskMaxTokens: 4000,
        cumulativeConsumedTokens: 500,
        initialTaskMaxUncachedPromptTokens: 2000,
        cumulativeConsumedUncachedPromptTokens: 500,
        initialTaskMaxCostMicroUsd: 500,
        cumulativeConsumedCostMicroUsd: 500,
        parent: parent,
      );
      expect(zeroCostDecision.canRetry, isFalse);
      expect(zeroCostDecision.denyReason, 'COST_QUOTA_EXCEEDED');
    });

    test('checkPostUsageQuota detects token, uncached, and cost ceilings', () {
      final pcb = buildParentPcb(
        quota: const ResourceQuota(
          maxTotalTokens: 100,
          maxUncachedPromptTokens: 80,
          maxCostMicroUsd: 50,
        ),
      );
      expect(RetryBudgetPolicy.checkPostUsageQuota(pcb), isNull);

      pcb.quotaUsage.recordUsage(tokens: 100);
      final tokenErr = RetryBudgetPolicy.checkPostUsageQuota(pcb);
      expect(tokenErr?.reason, 'TOKEN_QUOTA_EXCEEDED');
    });
  });

  group('TurnUsageAggregator ([D-1919])', () {
    test('aggregates multi-step usage telemetry and paging summary', () {
      final agg = TurnUsageAggregator()
        ..absorbUsageMap(const <String, dynamic>{
          'promptTokens': 100,
          'completionTokens': 25,
          'cachedTokens': 40,
          'costMicroUsd': 12,
          'ttftMs': 180,
          'durationMs': 400,
        })
        ..absorbUsageMap(const <String, dynamic>{
          'promptTokens': 150,
          'completionTokens': 35,
          'cacheWriteTokens': 20,
          'costMicroUsd': 18,
          'ttftMs': 250,
          'durationMs': 600,
        })
        ..absorbPagingMap(const <String, dynamic>{'evicted': 2});

      final telemetry = agg.buildTelemetry();
      expect(telemetry.promptTokens, 250);
      expect(telemetry.completionTokens, 60);
      expect(telemetry.cachedTokens, 40);
      expect(telemetry.cacheWriteTokens, 20);
      expect(telemetry.costMicroUsd, 30);
      expect(telemetry.ttftMs, 180);
      expect(telemetry.durationMs, 1000);
      expect(agg.lastPagingSummary, const <String, dynamic>{'evicted': 2});
    });
  });

  group('SessionSnapshotMapper ([D-1918])', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp(
        'runtime_splits_snapshot_mapper_',
      );
    });

    tearDown(() async {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('round-trips session counters, model state, quota, and suspendState', () async {
      final now = DateTime.utc(2026, 12, 17, 10, 0, 0);
      final mapper = SessionSnapshotMapper(clock: () => now);
      final repoLocks = JjRepositoryLockRegistry();
      final providerQueue = ProviderExecutionQueue();

      final bootstrap = KernelBootstrap.create(
        KernelBootstrapConfig(
          workspaceHostRoot: tempDir.path,
          sessionId: 'sess_roundtrip_1',
          sessionUuid: '11111111-1111-4111-8111-111111111111',
          repoLockRegistry: repoLocks,
          providerExecutionQueue: providerQueue,
          clock: () => now,
        ),
      );

      bootstrap.leadAgent.restoreCounters(
        turnCounter: 4,
        canonicalCallSeq: 9,
      );
      bootstrap.syscallGate.restoreSeqCounter(15);
      final setModelRes =
          bootstrap.modelResolver.setSessionModel('local-ollama/qwen3:8b');
      expect(setModelRes.ok, isTrue, reason: setModelRes.error?.message);
      bootstrap.reasoningEffortResolver.setSessionReasoningEffort('high');
      bootstrap.pcb.quotaUsage.recordUsage(
        tokens: 777,
        uncachedPromptTokens: 333,
        costMicroUsd: 42,
      );
      bootstrap.pcb.jjContext.workingChangeId = 'chg_abc123';
      bootstrap.markPendingContextUpdates(
        growthNotice: '[Growth Notice] test notice',
      );
      bootstrap.pcb.memory.appendUserTurn('Hello snapshot roundtrip');

      final session = ManagedActorSession(
        sessionId: bootstrap.sessionId,
        sessionUuid: bootstrap.leadAgent.sessionUuid,
        sessionKey: SessionKey(
          personaId: 'mode_a',
          contextId: 'chat:direct:mode_a',
        ),
        bootstrap: bootstrap,
        trajectoryCollector: TrajectoryCollectorHook(),
        lastActiveAt: now,
        modeId: 'plan',
        suspendState: const SessionSuspendState(
          suspended: true,
          stopReasonDetail: StopReason.needsInput,
        ),
      );

      final snapshot = mapper.buildSnapshotFromSession(session);
      expect(snapshot.header.sessionId, 'sess_roundtrip_1');
      expect(snapshot.header.counters.leadTurnCounter, 4);
      expect(snapshot.header.counters.canonicalCallSeq, 9);
      expect(snapshot.header.counters.syscallGateSeqCounter, 15);
      expect(
        snapshot.header.modelState.sessionSelectedModel,
        'local-ollama/qwen3:8b',
      );
      expect(snapshot.header.modelState.sessionSelectedReasoningEffort, 'high');
      expect(snapshot.header.jjTxContext.workingChangeId, 'chg_abc123');
      expect(snapshot.header.quotaUsage.totalTokensUsed, 777);
      expect(snapshot.header.suspendState.suspended, isTrue);
      expect(snapshot.turns.length, 1);

      await bootstrap.dispose();

      final restoredRes = await mapper.materializeFromSnapshot(
        snapshot: snapshot,
        requireJjWorkspace: false,
        repoLockRegistry: repoLocks,
        providerQueue: providerQueue,
        snapshotIdleReloadThreshold: const Duration(minutes: 15),
        jjExecutable: 'jj',
        applyCustomizeConfig: (base) => base,
      );
      expect(restoredRes.ok, isTrue, reason: restoredRes.error?.message);
      final restored = restoredRes.value!;
      try {
        expect(restored.sessionId, 'sess_roundtrip_1');
        expect(restored.modeId, 'plan');
        expect(restored.isSuspended, isTrue);
        expect(restored.bootstrap.leadAgent.turnCounter, 4);
        expect(restored.bootstrap.leadAgent.canonicalCallSeq, 9);
        expect(restored.bootstrap.syscallGate.seqCounter, 15);
        expect(
          restored.bootstrap.modelResolver.sessionSelectedModel,
          'local-ollama/qwen3:8b',
        );
        expect(
          restored
              .bootstrap.reasoningEffortResolver.sessionSelectedReasoningEffort,
          ReasoningEffort.high,
        );
        expect(restored.bootstrap.pcb.quotaUsage.totalTokensUsed, 777);
        expect(restored.bootstrap.pcb.jjContext.workingChangeId, 'chg_abc123');
        expect(restored.bootstrap.pcb.memory.historySegment.turns.length, 1);
      } finally {
        await restored.bootstrap.dispose();
      }
    });

    test('validateResumeWorkspace fails closed when directory or .jj is missing', () {
      final mapper = SessionSnapshotMapper(clock: DateTime.now);
      final missingErr = mapper.validateResumeWorkspace(
        p.join(tempDir.path, 'does_not_exist'),
        requireJjWorkspace: false,
      );
      expect(missingErr?.reason, 'WORKSPACE_MISSING_ON_RESUME');

      final missingJjErr = mapper.validateResumeWorkspace(
        tempDir.path,
        requireJjWorkspace: true,
      );
      expect(missingJjErr?.reason, 'WORKSPACE_MISSING_ON_RESUME');
    });
  });
}
