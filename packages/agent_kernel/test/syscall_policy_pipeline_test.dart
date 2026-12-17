import 'dart:async';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

class _RewriteArgsHook extends BaseSyscallHook {
  _RewriteArgsHook(this.rewrittenArgs);

  final Map<String, dynamic> rewrittenArgs;

  @override
  String get name => 'rewrite_args_hook';

  @override
  Future<HookBeforeResult> beforeSyscall(SyscallHookContext context) async {
    return HookModifyArgs(rewrittenArgs);
  }
}

class _DelayedApprovalHandler implements ApprovalHandler {
  _DelayedApprovalHandler(this._completer);

  final Completer<ApprovalDecision> _completer;

  @override
  Future<ApprovalDecision> requestApproval(
    ApprovalRequest request, {
    CancellationToken? cancelToken,
  }) {
    return _completer.future;
  }
}

class _AllowOnceApprovalHandler implements ApprovalHandler {
  @override
  Future<ApprovalDecision> requestApproval(
    ApprovalRequest request, {
    CancellationToken? cancelToken,
  }) async {
    return const ApprovalDecision.allowOnce();
  }
}

({
  KernelProcessTable processTable,
  ProcessControlBlock pcb,
  SyscallContext context,
  ApprovalGate approvalGate,
  SecretRedactor redactor,
})
_buildHarness({
  ApprovalHandler? approvalHandler,
  Set<CapRight> rights = const <CapRight>{
    CapRight.read,
    CapRight.requestApproval,
  },
}) {
  final redactor = SecretRedactor();
  final processTable = KernelProcessTable.stage2();
  const capHandle = CapHandle('cap_ws');
  final cspace = CapabilityTable(
    initialEntries: <CapabilityEntry>[
      CapabilityEntry(
        handle: capHandle,
        resourceScope: '/workspace',
        rights: rights,
      ),
    ],
  );
  final memory = VirtualContextMemory(
    sessionId: 'sess-pipe-1',
    systemInstruction: PinnedSystemInstruction(
      instruction: 'System.',
      tools: const <SyscallToolSchema>[],
    ),
  );
  final pcb = ProcessControlBlock(
    pid: 1,
    name: 'lead',
    ring: ProtectionRing.ring1,
    namespace: const VfsNamespace.empty(),
    cspace: cspace,
    memory: memory,
    quota: const ResourceQuota(
      maxChildProcesses: 2,
      maxSyscallCountPerTurn: 10,
      maxTotalTokens: 1000,
      maxUncachedPromptTokens: 500,
      maxCostMicroUsd: 200,
    ),
    state: ProcessState.running,
  );
  processTable.registerProcess(pcb);

  final approvalGate = ApprovalGate(
    handler: approvalHandler ?? _AllowOnceApprovalHandler(),
  );
  const context = SyscallContext(
    pid: 1,
    capHandle: capHandle,
    sessionId: 'sess-pipe-1',
  );
  return (
    processTable: processTable,
    pcb: pcb,
    context: context,
    approvalGate: approvalGate,
    redactor: redactor,
  );
}

void main() {
  group('SyscallPolicyPipeline [D-1905]', () {
    test('awaitCooperativeSuspendBarrier pauses until resumed, cancels cleanly, and skips sys_exit', () async {
      final h = _buildHarness();
      final pipeline = SyscallPolicyPipeline(
        processTable: h.processTable,
        approvalGate: h.approvalGate,
        redactor: h.redactor,
        definitions: <String, SyscallDefinition>{},
        hooks: <SyscallHook>[],
        txHooks: <TxHook>[],
      );

      // Suspend process; sys_exit must never deadlock.
      h.pcb.suspendController.requestStop();
      expect(
        await pipeline.awaitCooperativeSuspendBarrier(
          pcb: h.pcb,
          syscallName: 'sys_exit',
        ),
        isNull,
      );

      // Normal syscall blocks until resume.
      var completed = false;
      final waitFuture = pipeline
          .awaitCooperativeSuspendBarrier(
            pcb: h.pcb,
            syscallName: 'sys_read_lines',
          )
          .then((err) {
            completed = true;
            return err;
          });
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(completed, isFalse);

      h.pcb.suspendController.requestContinue();
      expect(await waitFuture, isNull);
      expect(completed, isTrue);

      // Cancellation while suspended returns ECANCELLED.
      final cancelSource = CancellationTokenSource();
      h.pcb.suspendController.requestStop();
      final cancelFuture = pipeline.awaitCooperativeSuspendBarrier(
        pcb: h.pcb,
        syscallName: 'sys_read_lines',
        cancelToken: cancelSource.token,
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      cancelSource.cancel();
      final cancelErr = await cancelFuture;
      expect(cancelErr, isNotNull);
      expect(cancelErr!.code, SyscallErrorCode.ecancelled);
      expect(cancelErr.reason, 'CANCELLED');
    });

    test('evaluateStages1To4 revalidates args and preconditions after HookModifyArgs', () async {
      final h = _buildHarness();
      final definitions = <String, SyscallDefinition>{
        'sys_read_lines': SyscallDefinition(
          name: 'sys_read_lines',
          requiredRight: CapRight.read,
          kind: 'read',
          validateArgs: (args) {
            final path = args['path'];
            if (path is! String || !path.startsWith('/workspace/')) {
              return const SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_PATH',
                message: 'path must start with /workspace/.',
              );
            }
            return null;
          },
          checkPreconditions: (pcb, args) async {
            if (args['path'] == '/workspace/forbidden.txt') {
              return const SyscallError(
                code: SyscallErrorCode.eacces,
                reason: 'FORBIDDEN_PRECONDITION',
                message: 'forbidden path',
              );
            }
            return null;
          },
          handler: (_) async => const SyscallResult<Map<String, dynamic>>.success(
            <String, dynamic>{},
          ),
        ),
      };

      // Case 1: Hook rewrites path to invalid format -> caught by Stage 1 validateArgs revalidation.
      final badFormatPipeline = SyscallPolicyPipeline(
        processTable: h.processTable,
        approvalGate: h.approvalGate,
        redactor: h.redactor,
        definitions: definitions,
        hooks: <SyscallHook>[
          _RewriteArgsHook(const <String, dynamic>{'path': '/etc/passwd'}),
        ],
        txHooks: <TxHook>[],
      );
      final badFormatRes = await badFormatPipeline.evaluateStages1To4(
        pcb: h.pcb,
        context: h.context,
        syscallName: 'sys_read_lines',
        rawArgs: const <String, dynamic>{'path': '/workspace/ok.txt'},
        isApprovalPrecheck: false,
        checkQuotaAndRecord: true,
      );
      expect(badFormatRes.ok, isFalse);
      expect(badFormatRes.error?.reason, 'INVALID_PATH');
      expect(badFormatRes.errorDecision, AuditDecision.invalidArgs);

      // Case 2: Hook rewrites path to valid format but fails checkPreconditions -> caught by Stage 2 revalidation.
      final badPrecondPipeline = SyscallPolicyPipeline(
        processTable: h.processTable,
        approvalGate: h.approvalGate,
        redactor: h.redactor,
        definitions: definitions,
        hooks: <SyscallHook>[
          _RewriteArgsHook(
            const <String, dynamic>{'path': '/workspace/forbidden.txt'},
          ),
        ],
        txHooks: <TxHook>[],
      );
      final badPrecondRes = await badPrecondPipeline.evaluateStages1To4(
        pcb: h.pcb,
        context: h.context,
        syscallName: 'sys_read_lines',
        rawArgs: const <String, dynamic>{'path': '/workspace/ok.txt'},
        isApprovalPrecheck: false,
        checkQuotaAndRecord: false,
      );
      expect(badPrecondRes.ok, isFalse);
      expect(badPrecondRes.error?.reason, 'FORBIDDEN_PRECONDITION');
      expect(badPrecondRes.errorDecision, AuditDecision.deniedByPolicy);
    });

    test('awaitApprovalWithLifecycle transitions waitingApproval and preserves stopped state when suspended mid-wait', () async {
      final completer = Completer<ApprovalDecision>();
      final h = _buildHarness(
        approvalHandler: _DelayedApprovalHandler(completer),
      );
      final pipeline = SyscallPolicyPipeline(
        processTable: h.processTable,
        approvalGate: h.approvalGate,
        redactor: h.redactor,
        definitions: <String, SyscallDefinition>{},
        hooks: <SyscallHook>[],
        txHooks: <TxHook>[],
      );

      final req = ApprovalRequest(
        requestId: 'apr_1',
        sessionId: 'sess-pipe-1',
        pid: h.pcb.pid,
        syscallName: 'sys_exec',
        title: 'Run cmd',
        kind: 'execute',
        argsSummary: const <String, dynamic>{},
      );

      final pending = pipeline.awaitApprovalWithLifecycle(
        pcb: h.pcb,
        request: req,
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(h.pcb.state, ProcessState.waitingApproval);

      // Simulate suspension arriving while waiting for approval.
      h.pcb.suspendController.requestStop();
      completer.complete(const ApprovalDecision.allowOnce());

      final decision = await pending;
      expect(decision.isAllowed, isTrue);
      expect(h.pcb.state, ProcessState.stopped);
    });
  });

  group('QuotaLedger 3-dimension boundary & atomicity [D-1903]', () {
    test('allows requestedCostMicroUsd: 0, rejects 0 for tokens/uncached, and preserves All-or-Nothing on later dimension failure', () {
      final h = _buildHarness();
      final ledger = QuotaLedger();

      // requestedTokens: 0 -> INVALID_QUOTA_ARG
      final zeroTokens = ledger.donateToChild(
        parent: h.pcb,
        childPid: 2,
        requestedTokens: 0,
      );
      expect(zeroTokens.ok, isFalse);
      expect(zeroTokens.error?.reason, 'INVALID_QUOTA_ARG');

      // requestedUncachedPromptTokens: 0 -> INVALID_QUOTA_ARG
      final zeroUncached = ledger.donateToChild(
        parent: h.pcb,
        childPid: 2,
        requestedUncachedPromptTokens: 0,
      );
      expect(zeroUncached.ok, isFalse);
      expect(zeroUncached.error?.reason, 'INVALID_QUOTA_ARG');

      // All-or-Nothing: token + uncached succeed, but cost exceeds parent available (200) -> no leaked reservations.
      final costFail = ledger.donateToChild(
        parent: h.pcb,
        childPid: 2,
        requestedTokens: 400,
        requestedUncachedPromptTokens: 200,
        requestedCostMicroUsd: 999,
      );
      expect(costFail.ok, isFalse);
      expect(costFail.error?.reason, 'INSUFFICIENT_PARENT_COST_QUOTA');
      expect(h.pcb.quotaUsage.donatedTokensOut, 0);
      expect(h.pcb.quotaUsage.donatedUncachedPromptTokensOut, 0);
      expect(h.pcb.quotaUsage.donatedCostMicroUsdOut, 0);
      expect(h.pcb.quotaUsage.activeChildProcesses, 0);

      // requestedCostMicroUsd: 0 is allowed!
      final zeroCost = ledger.donateToChild(
        parent: h.pcb,
        childPid: 2,
        requestedTokens: 300,
        requestedUncachedPromptTokens: 150,
        requestedCostMicroUsd: 0,
      );
      expect(zeroCost.ok, isTrue);
      expect(zeroCost.value!.donatedCostMicroUsd, 0);
      expect(h.pcb.quotaUsage.donatedTokensOut, 300);
      expect(h.pcb.quotaUsage.donatedUncachedPromptTokensOut, 150);
      expect(h.pcb.quotaUsage.donatedCostMicroUsdOut, 0);
    });
  });
}
