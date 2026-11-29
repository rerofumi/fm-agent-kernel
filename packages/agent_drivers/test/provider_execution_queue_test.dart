import 'dart:async';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

class _ControlledFakeLlmDriver implements LlmDriver {
  final List<({String sessionId, Completer<void> gate})> calls =
      <({String sessionId, Completer<void> gate})>[];
  final List<String> startedOrder = <String>[];
  int activeCount = 0;
  int maxObservedActive = 0;

  @override
  LlmProviderId get providerId => LlmProviderId.localOllama;

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    activeCount++;
    if (activeCount > maxObservedActive) {
      maxObservedActive = activeCount;
    }
    startedOrder.add(request.sessionId);
    final gate = Completer<void>();
    calls.add((sessionId: request.sessionId, gate: gate));
    try {
      await gate.future;
      yield LlmDoneEvent(
        LlmChatResponse(
          content: 'ok:${request.sessionId}',
          usage: const LlmUsageTelemetry(
            promptTokens: 10,
            completionTokens: 5,
            totalTokens: 15,
            durationMs: 1,
          ),
          finishReason: 'stop',
        ),
      );
    } finally {
      activeCount--;
    }
  }
}

void main() {
  group('ProviderExecutionQueue ([D-816])', () {
    test('orders waiters strictly by (priority DESC, arrivalSeq ASC) under concurrency=1', () async {
      final queue = ProviderExecutionQueue(
        configuredMaxConcurrency: const <String, int>{'local-ollama': 1},
      );

      final holder = await queue.acquire(
        providerId: 'local-ollama',
        priority: ExecutionPriority.normal,
      );

      final acquiredOrder = <String>[];

      final fLow1 = queue
          .acquire(providerId: 'local-ollama', priority: ExecutionPriority.low)
          .then((lease) {
        acquiredOrder.add('low1');
        lease.release();
      });
      final fNormal1 = queue
          .acquire(providerId: 'local-ollama', priority: ExecutionPriority.normal)
          .then((lease) {
        acquiredOrder.add('normal1');
        lease.release();
      });
      final fHigh1 = queue
          .acquire(providerId: 'local-ollama', priority: ExecutionPriority.high)
          .then((lease) {
        acquiredOrder.add('high1');
        lease.release();
      });
      final fHigh2 = queue
          .acquire(providerId: 'local-ollama', priority: ExecutionPriority.high)
          .then((lease) {
        acquiredOrder.add('high2');
        lease.release();
      });
      final fLow2 = queue
          .acquire(providerId: 'local-ollama', priority: ExecutionPriority.low)
          .then((lease) {
        acquiredOrder.add('low2');
        lease.release();
      });

      final midStatus = queue.snapshotStatus()['local-ollama']!;
      expect(midStatus.maxConcurrent, equals(1));
      expect(midStatus.inFlightCount, equals(1));
      expect(midStatus.maxObservedInFlight, equals(1));
      expect(midStatus.queuedHigh, equals(2));
      expect(midStatus.queuedNormal, equals(1));
      expect(midStatus.queuedLow, equals(2));

      holder.release();
      await Future.wait<void>(<Future<void>>[fLow1, fNormal1, fHigh1, fHigh2, fLow2]);

      expect(
        acquiredOrder,
        equals(<String>['high1', 'high2', 'normal1', 'low1', 'low2']),
      );
      final endStatus = queue.snapshotStatus()['local-ollama']!;
      expect(endStatus.inFlightCount, equals(0));
      expect(endStatus.totalQueued, equals(0));
      expect(endStatus.maxObservedInFlight, equals(1));
      expect(endStatus.completedStepsTotal, equals(6));
    });

    test('cancelling a queued waiter immediately throws ECANCELLED without consuming a slot', () async {
      final queue = ProviderExecutionQueue(
        configuredMaxConcurrency: const <String, int>{'local-ollama': 1},
      );

      final holder = await queue.acquire(
        providerId: 'local-ollama',
        priority: ExecutionPriority.normal,
      );

      final cancelSource = CancellationTokenSource();
      final cancelledFuture = queue.acquire(
        providerId: 'local-ollama',
        priority: ExecutionPriority.high,
        cancelToken: cancelSource.token,
      );
      final survivorFuture = queue.acquire(
        providerId: 'local-ollama',
        priority: ExecutionPriority.low,
      );

      expect(queue.snapshotStatus()['local-ollama']!.queuedHigh, equals(1));
      cancelSource.cancel();

      await expectLater(
        cancelledFuture,
        throwsA(
          isA<LlmDriverException>().having(
            (e) => e.error.code,
            'error.code',
            equals(SyscallErrorCode.ecancelled),
          ),
        ),
      );
      expect(queue.snapshotStatus()['local-ollama']!.queuedHigh, equals(0));
      expect(queue.snapshotStatus()['local-ollama']!.inFlightCount, equals(1));

      holder.release();
      final survivorLease = await survivorFuture;
      expect(survivorLease.priority, equals(ExecutionPriority.low));
      survivorLease.release();

      final finalStatus = queue.snapshotStatus()['local-ollama']!;
      expect(finalStatus.inFlightCount, equals(0));
      expect(finalStatus.completedStepsTotal, equals(2));

      // Pre-cancelled token fails immediately without touching inFlightCount.
      final preCancelled = CancellationTokenSource()..cancel();
      await expectLater(
        queue.acquire(
          providerId: 'local-ollama',
          priority: ExecutionPriority.high,
          cancelToken: preCancelled.token,
        ),
        throwsA(
          isA<LlmDriverException>().having(
            (e) => e.error.code,
            'error.code',
            equals(SyscallErrorCode.ecancelled),
          ),
        ),
      );
      expect(queue.snapshotStatus()['local-ollama']!.inFlightCount, equals(0));
    });

    test('falls back to safe defaults on non-positive configured concurrency and supports applyModelsConfig', () {
      final queue = ProviderExecutionQueue(
        configuredMaxConcurrency: const <String, int>{
          'local-ollama': 0,
          'openrouter': -5,
        },
      );
      expect(queue.snapshotStatus()['local-ollama']!.maxConcurrent, equals(1));
      expect(queue.snapshotStatus()['openrouter']!.maxConcurrent, equals(4));

      final parsed = ModelsConfig.parseJsonString('''
{
  "providers": {
    "local-ollama": { "maxConcurrentRequests": 2 },
    "openai-compat": { "maxConcurrentRequests": 0 }
  }
}
''');
      queue.applyModelsConfig(parsed.config);
      expect(queue.snapshotStatus()['local-ollama']!.maxConcurrent, equals(2));
      expect(queue.snapshotStatus()['openai-compat']!.maxConcurrent, equals(1));
      expect(queue.snapshotStatus()['openai']!.maxConcurrent, equals(4));
    });

    test('buildLlmChatSyscallDefinition arbitrates 1-step calls via shared ProviderExecutionQueue', () async {
      final tempDir = Directory.systemTemp.createTempSync('fm_wp2_queue_llm_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      final fakeDriver = _ControlledFakeLlmDriver();
      final queue = ProviderExecutionQueue(
        configuredMaxConcurrency: const <String, int>{'local-ollama': 1},
      );
      final router = LlmRouter(
        drivers: <LlmProviderId, LlmDriver>{
          LlmProviderId.localOllama: fakeDriver,
        },
        executionQueue: queue,
      );
      const capHandle = CapHandle('cap_llm');
      final processTable = KernelProcessTable(maxActiveProcesses: 4);
      final gate = SyscallGate(
        processTable: processTable,
        approvalGate: ApprovalGate(
          handler: PolicyApprovalHandler(
            (_, _) async => const ApprovalDecision.rejectOnce(),
          ),
        ),
        ioCapper: IoPayloadCapper(workspaceHostRoot: tempDir.path),
        auditLogger: AuditLogger(
          workspaceHostRoot: tempDir.path,
          sessionId: 'queue_test_sess',
        ),
      );
      gate.registerSyscall(
        buildLlmChatSyscallDefinition(
          router: router,
          auditLogger: gate.auditLogger,
        ),
      );

      ProcessControlBlock makePcb(
        int pid,
        String sessionId,
        ExecutionPriority priority,
      ) {
        final pcb = ProcessControlBlock(
          pid: pid,
          name: 'proc_$pid',
          ring: ProtectionRing.ring2,
          state: ProcessState.running,
          cspace: CapabilityTable.stage1LeadAgent(handle: capHandle),
          quota: ResourceQuota.stage1Default,
          namespace: VfsNamespace(workspaceHostRoot: tempDir.path),
          memory: VirtualContextMemory(
            sessionId: sessionId,
            systemInstruction: PinnedSystemInstruction(
              instruction: 'sys',
              tools: const <SyscallToolSchema>[],
            ),
          ),
          executionPriority: priority,
        );
        processTable.registerProcess(pcb);
        return pcb;
      }

      makePcb(1, 'sess_bg_running', ExecutionPriority.normal);
      makePcb(2, 'sess_retro_low', ExecutionPriority.low);
      makePcb(3, 'sess_chat_high', ExecutionPriority.high);

      final req1 = gate.invoke(
        const SyscallContext(
          pid: 1,
          capHandle: capHandle,
          sessionId: 'sess_bg_running',
        ),
        SyscallRequest(
          name: 'sys_llm_chat',
          args: const <String, dynamic>{'model': 'local-ollama/gemma4:12b'},
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(fakeDriver.startedOrder, equals(<String>['sess_bg_running']));

      // Enqueue low first, then high while slot 1 is busy.
      final req2 = gate.invoke(
        const SyscallContext(
          pid: 2,
          capHandle: capHandle,
          sessionId: 'sess_retro_low',
        ),
        SyscallRequest(
          name: 'sys_llm_chat',
          args: const <String, dynamic>{'model': 'local-ollama/gemma4:12b'},
        ),
      );
      final req3 = gate.invoke(
        const SyscallContext(
          pid: 3,
          capHandle: capHandle,
          sessionId: 'sess_chat_high',
        ),
        SyscallRequest(
          name: 'sys_llm_chat',
          args: const <String, dynamic>{'model': 'local-ollama/gemma4:12b'},
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final statusBusy = queue.snapshotStatus()['local-ollama']!;
      expect(statusBusy.inFlightCount, equals(1), reason: '${statusBusy.toJson()}');
      expect(statusBusy.queuedHigh, equals(1), reason: '${statusBusy.toJson()}');
      expect(statusBusy.queuedLow, equals(1), reason: '${statusBusy.toJson()}');

      // Release Step 1 -> high MUST preempt low at the step boundary.
      fakeDriver.calls[0].gate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        fakeDriver.startedOrder,
        equals(<String>['sess_bg_running', 'sess_chat_high']),
      );

      fakeDriver.calls[1].gate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        fakeDriver.startedOrder,
        equals(<String>['sess_bg_running', 'sess_chat_high', 'sess_retro_low']),
      );

      fakeDriver.calls[2].gate.complete();
      final results = await Future.wait([req1, req2, req3]);
      expect(results.every((r) => r.ok), isTrue);
      expect(fakeDriver.maxObservedActive, equals(1));
      expect(queue.snapshotStatus()['local-ollama']!.maxObservedInFlight, equals(1));
      expect(queue.snapshotStatus()['local-ollama']!.completedStepsTotal, equals(3));
    });
  });
}
