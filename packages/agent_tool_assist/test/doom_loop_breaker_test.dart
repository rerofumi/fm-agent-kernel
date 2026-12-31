import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_tool_assist/agent_tool_assist.dart';
import 'package:test/test.dart';

final class _FakeHostCore implements ServiceHostCore {
  _FakeHostCore(this.eventBus);

  @override
  DateTime Function() get clock => DateTime.now;

  @override
  bool get isDisposed => false;

  @override
  String? get activeWorkspaceCwd => null;

  @override
  String? get activeAgentHomeDir => null;

  @override
  final SystemEventPort eventBus;

  @override
  void sendNotification(String method, Map<String, dynamic> params) {}
}

void main() {
  group('Pillar 3: Two-stage DoomLoopBreaker (REQ-06, D-4104)', () {
    const projector = CanonicalIrProjector();

    LlmHookContext buildLlmContext({
      required String sessionId,
      required Pid pid,
      required VirtualContextMemory memory,
    }) {
      return LlmHookContext(
        pid: pid,
        ring: ProtectionRing.ring2,
        sessionId: sessionId,
        turnIndex: 1,
        model: const ModelIdentifier(
          provider: LlmProviderId.localOllama,
          modelName: 'test-model',
        ),
        prompt: projector.project(
          memory,
          targetProvider: LlmProviderId.localOllama.id,
          targetModel: 'test-model',
        ),
      );
    }

    test('soft warning via LlmHookAppendTailNote at threshold 2 (Segment 0/1 immutable) -> hard HookBlock at threshold 4 before Stage 4/5 -> reset on different args or success', () async {
      final bus = SystemEventBus();
      addTearDown(bus.dispose);
      final events = <SystemEvent>[];
      bus.subscribe('tool_assist.*', events.add);

      final service = ToolAssistSystemService(
        softWarnThreshold: 2,
        hardBlockThreshold: 4,
      );
      service.mountWith(core: _FakeHostCore(bus.scopeFor('tool_assist')));

      final contribution = service.contributeToSession(
        ServiceSessionCompilationContext(
          roots: ExecutionRoots(
            targetWorkspaceDir: Directory.current.path,
            isTargetDerivedFromAgentHome: false,
          ),
          stage: 3,
          isGroupChatSession: false,
          isConsultSession: false,
          sessionId: 'sess-doom',
        ),
      );
      final syscallHook = contribution.extraSyscallHooks.single;
      final llmHook = contribution.extraLlmHooks.single;

      final memory = VirtualContextMemory(
        sessionId: 'sess-doom',
        systemInstruction: PinnedSystemInstruction(
          instruction: 'Pinned Segment 0',
          tools: const <SyscallToolSchema>[],
        ),
      );
      memory.historySegment.append(
        const CanonicalUserTurn(text: 'Original user turn'),
      );
      final seg0Before = memory.systemSegment.pinned.instruction;
      final seg1CountBefore = memory.historySegment.turns.length;

      final processTable = KernelProcessTable();
      const cap = CapHandle('cap_all');
      final pcb = ProcessControlBlock(
        pid: processTable.allocateNextPid(),
        name: 'lead',
        ring: ProtectionRing.ring2,
        cspace: CapabilityTable(
          initialEntries: <CapabilityEntry>[
            CapabilityEntry(
              handle: cap,
              resourceScope: '/workspace',
              rights: const <CapRight>{
                CapRight.read,
                CapRight.writeCow,
                CapRight.requestApproval,
              },
            ),
          ],
        ),
        quota: ResourceQuota.stage1Default,
        namespace: VfsNamespace(workspaceHostRoot: Directory.current.path),
        memory: memory,
      );
      processTable.registerProcess(pcb);

      var driverExecutions = 0;
      var shouldFail = true;
      final approvalHandler = PolicyApprovalHandler.alwaysAllow();

      final gate = SyscallGate(
        processTable: processTable,
        approvalGate: ApprovalGate(handler: approvalHandler),
        ioCapper: IoPayloadCapper(),
        auditLogger: AuditLogger(
          workspaceHostRoot: Directory.current.path,
          sessionId: 'sess-doom',
          sink: const NoopAuditLogSink(),
        ),
        hooks: <SyscallHook>[
          ServiceAttributedSyscallHook(
            serviceId: 'tool_assist',
            delegate: syscallHook,
          ),
        ],
      );
      gate.registerSyscall(
        SyscallDefinition(
          name: 'sys_read_lines',
          requiredRight: CapRight.read,
          kind: 'read',
          evaluatePolicy: (_, _) async => RingDecision.askUser,
          handler: (_) async {
            driverExecutions += 1;
            if (shouldFail) {
              return const SyscallResult<Map<String, dynamic>>.failure(
                SyscallError(
                  code: SyscallErrorCode.enoent,
                  reason: 'FILE_NOT_FOUND',
                  message: 'Missing file',
                  recoverable: true,
                ),
              );
            }
            return const SyscallResult<Map<String, dynamic>>.success(
              <String, dynamic>{'lines': <String>['ok']},
            );
          },
        ),
      );

      final ctx = SyscallContext(
        pid: pcb.pid,
        capHandle: cap,
        sessionId: 'sess-doom',
      );
      final failingReq = SyscallRequest(
        name: 'sys_read_lines',
        args: const <String, dynamic>{
          'path': '/workspace/missing.txt',
          'startLine': 1,
        },
      );

      // Failure #1 -> below softWarnThreshold (2)
      final r1 = await gate.invoke(ctx, failingReq);
      expect(r1.ok, isFalse);
      expect(driverExecutions, equals(1));
      final llm1 = await llmHook.beforeLlmRequest(
        buildLlmContext(sessionId: 'sess-doom', pid: pcb.pid, memory: memory),
      );
      expect(llm1, isA<LlmHookAllow>());

      // Failure #2 -> reaches softWarnThreshold (2) -> LlmHookAppendTailNote
      final r2 = await gate.invoke(ctx, failingReq);
      expect(r2.ok, isFalse);
      expect(driverExecutions, equals(2));
      final llm2 = await llmHook.beforeLlmRequest(
        buildLlmContext(sessionId: 'sess-doom', pid: pcb.pid, memory: memory),
      );
      expect(llm2, isA<LlmHookAppendTailNote>());
      expect(
        (llm2 as LlmHookAppendTailNote).note,
        contains('Doom-Loop Warning'),
      );
      expect(llm2.note, contains('sys_read_lines'));
      expect(llm2.note, contains('sys_report_blocked'));
      expect(
        events.where((e) => e.topic == DoomLoopBreaker.warnedEventTopic),
        hasLength(1),
      );
      // Segment 0 and Segment 1 remain byte-for-byte unchanged.
      expect(memory.systemSegment.pinned.instruction, equals(seg0Before));
      expect(memory.historySegment.turns.length, equals(seg1CountBefore));

      // Subsequent beforeLlmRequest for the same fingerprint does not duplicate warning.
      final llm2Again = await llmHook.beforeLlmRequest(
        buildLlmContext(sessionId: 'sess-doom', pid: pcb.pid, memory: memory),
      );
      expect(llm2Again, isA<LlmHookAllow>());

      // Failures #3 and #4 -> still executed before reaching hard block on 5th call
      await gate.invoke(ctx, failingReq);
      await gate.invoke(ctx, failingReq);
      expect(driverExecutions, equals(4));
      final approvalsBeforeBlock = approvalHandler.recordedRequests.length;

      // Call #5 with identical args (even with different key order) -> HookBlock before Stage 4 & Stage 5
      final reorderedReq = SyscallRequest(
        name: 'sys_read_lines',
        args: const <String, dynamic>{
          'startLine': 1,
          'path': '/workspace/missing.txt',
        },
      );
      final r5 = await gate.invoke(ctx, reorderedReq);
      expect(r5.ok, isFalse);
      expect(r5.error!.code, equals(SyscallErrorCode.eperm));
      expect(r5.error!.reason, equals('HOOK_BLOCKED'));
      expect(r5.error!.details?['blockReason'], equals('DOOM_LOOP_BLOCKED'));
      expect(driverExecutions, equals(4));
      expect(
        approvalHandler.recordedRequests.length,
        equals(approvalsBeforeBlock),
      );
      expect(
        events.where((e) => e.topic == DoomLoopBreaker.blockedEventTopic),
        hasLength(1),
      );

      // Different arguments are NOT blocked, and succeeding resets the counter.
      shouldFail = false;
      final diffReq = SyscallRequest(
        name: 'sys_read_lines',
        args: const <String, dynamic>{
          'path': '/workspace/existing.txt',
          'startLine': 1,
        },
      );
      final rDiff = await gate.invoke(ctx, diffReq);
      expect(rDiff.ok, isTrue);
      expect(driverExecutions, equals(5));

      // Now even the original failingReq is allowed again because counter was reset.
      shouldFail = true;
      final rAfterReset = await gate.invoke(ctx, failingReq);
      expect(rAfterReset.ok, isFalse);
      expect(rAfterReset.error!.reason, equals('FILE_NOT_FOUND'));
      expect(driverExecutions, equals(6));
    });

    test('isolates failure counters per (sessionId, pid), skips approval precheck and ECANCELLED, and enforces LRU cap', () {
      final state = ToolAssistSessionState(maxTrackedActors: 2);
      final breaker = DoomLoopBreaker(
        state: state,
        softWarnThreshold: 2,
        hardBlockThreshold: 2,
      );

      SyscallHookContext makeCtx({
        required String sessionId,
        required Pid pid,
        bool isApprovalPrecheck = false,
      }) {
        return SyscallHookContext(
          pid: pid,
          ring: ProtectionRing.ring2,
          sessionId: sessionId,
          syscallName: 'sys_exec',
          args: const <String, dynamic>{'command': 'false'},
          jjContext: JjTxContext(),
          isApprovalPrecheck: isApprovalPrecheck,
        );
      }

      const failResult = SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'NONZERO_EXIT',
          message: 'failed',
        ),
      );
      const cancelResult = SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.ecancelled,
          reason: 'CANCELLED',
          message: 'cancelled',
        ),
      );

      breaker.recordAfterSyscall(
        makeCtx(sessionId: 's1', pid: 1),
        cancelResult,
      );
      expect(state.peek(sessionId: 's1', pid: 1), isNull);

      breaker.recordAfterSyscall(makeCtx(sessionId: 's1', pid: 1), failResult);
      breaker.recordAfterSyscall(makeCtx(sessionId: 's1', pid: 1), failResult);
      expect(
        breaker.evaluateBeforeSyscall(makeCtx(sessionId: 's1', pid: 1)),
        isA<HookBlock>(),
      );

      expect(
        breaker.evaluateBeforeSyscall(
          makeCtx(sessionId: 's1', pid: 1, isApprovalPrecheck: true),
        ),
        isA<HookAllow>(),
      );

      expect(
        breaker.evaluateBeforeSyscall(makeCtx(sessionId: 's1', pid: 2)),
        isA<HookAllow>(),
      );
      expect(
        breaker.evaluateBeforeSyscall(makeCtx(sessionId: 's2', pid: 1)),
        isA<HookAllow>(),
      );

      breaker.recordAfterSyscall(makeCtx(sessionId: 's1', pid: 2), failResult);
      breaker.recordAfterSyscall(makeCtx(sessionId: 's2', pid: 1), failResult);
      expect(state.trackedActorCount, equals(2));
      expect(state.peek(sessionId: 's1', pid: 1), isNull);
    });
  });
}
