import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

class _RevokeAndModifyArgsHook extends BaseSyscallHook {
  _RevokeAndModifyArgsHook({
    required this.cspace,
    required this.revokeHandle,
    this.grantEntry,
    required this.rewrittenArgs,
  });

  final CapabilityTable cspace;
  final CapHandle revokeHandle;
  final CapabilityEntry? grantEntry;
  final Map<String, dynamic> rewrittenArgs;
  var invoked = 0;

  @override
  String get name => 'revoke_and_modify_args_hook';

  @override
  Future<HookBeforeResult> beforeSyscall(SyscallHookContext context) async {
    invoked++;
    cspace.revoke(revokeHandle);
    final granted = grantEntry;
    if (granted != null) {
      cspace.grant(granted);
    }
    return HookModifyArgs(rewrittenArgs);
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
  required CapabilityTable cspace,
  required CapHandle capHandle,
}) {
  final redactor = SecretRedactor();
  final processTable = KernelProcessTable.stage2();
  final memory = VirtualContextMemory(
    sessionId: 'sess-scope-1',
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

  final approvalGate = ApprovalGate(handler: _AllowOnceApprovalHandler());
  final context = SyscallContext(
    pid: 1,
    capHandle: capHandle,
    sessionId: 'sess-scope-1',
  );
  return (
    processTable: processTable,
    pcb: pcb,
    context: context,
    approvalGate: approvalGate,
    redactor: redactor,
  );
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

SyscallDefinition _definition({
  required String name,
  required CapRight requiredRight,
  String? requiredScope,
  void Function()? onHandler,
}) {
  return SyscallDefinition(
    name: name,
    requiredRight: requiredRight,
    requiredScope: requiredScope,
    kind: 'read',
    handler: (_) async {
      onHandler?.call();
      return const SyscallResult<Map<String, dynamic>>.success(
        <String, dynamic>{},
      );
    },
  );
}

void main() {
  group('Ring 0 resourceScope isolation [D-2002]', () {
    test(
      "'svc:*' entries never satisfy ambient (requiredScope: null) checks or escalate to /workspace write",
      () {
        const svcHandle = CapHandle('cap_svc_kanban');
        const wsHandle = CapHandle('cap_ws_readonly');
        final cspace = CapabilityTable(
          initialEntries: <CapabilityEntry>[
            CapabilityEntry(
              handle: wsHandle,
              resourceScope: '/workspace',
              rights: const <CapRight>{CapRight.read},
            ),
            CapabilityEntry(
              handle: svcHandle,
              resourceScope: 'svc:kanban',
              rights: const <CapRight>{CapRight.read, CapRight.writeCow},
            ),
          ],
        );

        // S-1: even the service handle itself cannot satisfy an ambient check.
        expect(
          cspace.hasRightForContext(svcHandle, CapRight.writeCow),
          isFalse,
        );
        expect(
          cspace.hasScopedRightForContext(svcHandle, CapRight.writeCow),
          isFalse,
        );
        // Ambient read is supplied by the non-service `/workspace` entry;
        // the `svc:*` entry itself contributes no ambient right.
        expect(
          cspace.hasScopedRightForContext(
            svcHandle,
            CapRight.read,
            requiredScope: null,
          ),
          isTrue,
        );

        // The ambient workspace handle must not inherit svc:kanban writeCow.
        expect(cspace.hasRightForContext(wsHandle, CapRight.writeCow), isFalse);
        expect(cspace.hasRightForContext(wsHandle, CapRight.read), isTrue);

        // nonServiceRights excludes svc:* rights; allRights still sees both.
        expect(cspace.nonServiceRights.contains(CapRight.writeCow), isFalse);
        expect(cspace.nonServiceRights.contains(CapRight.read), isTrue);
        expect(cspace.allowsScopedRight(CapRight.writeCow), isFalse);
        expect(cspace.allRights.contains(CapRight.writeCow), isTrue);

        // Service-scoped checks still resolve via exact scope match.
        expect(
          cspace.hasScopedRightForContext(
            svcHandle,
            CapRight.writeCow,
            requiredScope: 'svc:kanban',
          ),
          isTrue,
        );
        expect(
          cspace.allowsScopedRight(
            CapRight.writeCow,
            requiredScope: 'svc:kanban',
          ),
          isTrue,
        );
      },
    );

    test('different service scopes are strictly isolated from each other', () {
      const kanbanHandle = CapHandle('cap_svc_kanban');
      final cspace = CapabilityTable(
        initialEntries: <CapabilityEntry>[
          CapabilityEntry(
            handle: kanbanHandle,
            resourceScope: 'svc:kanban',
            rights: const <CapRight>{CapRight.read, CapRight.writeCow},
          ),
        ],
      );

      expect(
        cspace.hasScopedRightForContext(
          kanbanHandle,
          CapRight.read,
          requiredScope: 'svc:kanban',
        ),
        isTrue,
      );
      expect(
        cspace.hasScopedRightForContext(
          kanbanHandle,
          CapRight.read,
          requiredScope: 'svc:shared_board',
        ),
        isFalse,
      );
      expect(
        cspace.hasScopedRightForContext(
          kanbanHandle,
          CapRight.read,
          requiredScope: 'svc:echo_test',
        ),
        isFalse,
      );
      expect(cspace.rightsForScope('svc:shared_board'), isEmpty);
      expect(
        cspace.rightsForScope('svc:kanban'),
        equals(<CapRight>{CapRight.read, CapRight.writeCow}),
      );

      // Unknown handle is rejected regardless of requiredScope.
      const unknownHandle = CapHandle('cap_missing');
      expect(
        cspace.hasScopedRightForContext(
          unknownHandle,
          CapRight.read,
          requiredScope: 'svc:kanban',
        ),
        isFalse,
      );
      expect(cspace.hasScopedRightForContext(unknownHandle, CapRight.read), isFalse);
    });

    test('deriveForChild isolates non-service vs service parent ceilings', () {
      final parent = CapabilityTable(
        initialEntries: <CapabilityEntry>[
          CapabilityEntry(
            handle: const CapHandle('cap_ws'),
            resourceScope: '/workspace',
            rights: const <CapRight>{CapRight.read},
          ),
          CapabilityEntry(
            handle: const CapHandle('cap_svc_kanban'),
            resourceScope: 'svc:kanban',
            rights: const <CapRight>{CapRight.read, CapRight.writeCow},
          ),
        ],
      );

      // Ambient /workspace child must not derive writeCow held only by svc:kanban.
      final ambientEscalation = parent.deriveForChild(
        requestedRights: const <CapRight>{CapRight.writeCow},
        resourceScope: '/workspace',
        enforceStage2ReadOnlyChildLock: false,
      );
      expect(ambientEscalation.ok, isFalse);
      expect(
        ambientEscalation.error?.reason,
        'CAPABILITY_ATTENUATION_VIOLATION',
      );
      expect(
        ambientEscalation.error?.details?['missingParentRights'],
        equals(<String>['writeCow']),
      );

      // Service-scoped child may derive rights granted for its exact scope.
      final serviceChild = parent.deriveForChild(
        requestedRights: const <CapRight>{CapRight.writeCow},
        resourceScope: 'svc:kanban',
        enforceStage2ReadOnlyChildLock: false,
      );
      expect(serviceChild.ok, isTrue);
      expect(
        serviceChild.value!.rightsForScope('svc:kanban'),
        equals(<CapRight>{CapRight.writeCow}),
      );

      // Service-scoped child cannot derive rights absent from its own scope.
      final crossService = parent.deriveForChild(
        requestedRights: const <CapRight>{CapRight.writeCow},
        resourceScope: 'svc:shared_board',
        enforceStage2ReadOnlyChildLock: false,
      );
      expect(crossService.ok, isFalse);
      expect(crossService.error?.reason, 'CAPABILITY_ATTENUATION_VIOLATION');

      final serviceExec = parent.deriveForChild(
        requestedRights: const <CapRight>{CapRight.exec},
        resourceScope: 'svc:kanban',
        enforceStage2ReadOnlyChildLock: false,
      );
      expect(serviceExec.ok, isFalse);
      expect(serviceExec.error?.reason, 'CAPABILITY_ATTENUATION_VIOLATION');

      // Stage 2 read-only child lock remains enforced unconditionally.
      final stage2Lock = parent.deriveForChild(
        requestedRights: const <CapRight>{CapRight.writeCow},
        resourceScope: '/workspace',
      );
      expect(stage2Lock.ok, isFalse);
      expect(stage2Lock.error?.reason, 'STAGE2_READONLY_CHILD_LOCK');
    });

    test(
      'Stage 2 initial check rejects ambient escalation and missing service scope with EPERM: CAPABILITY_DENIED / deniedByPolicy',
      () async {
        const svcHandle = CapHandle('cap_svc_kanban');
        final cspace = CapabilityTable(
          initialEntries: <CapabilityEntry>[
            CapabilityEntry(
              handle: svcHandle,
              resourceScope: 'svc:kanban',
              rights: const <CapRight>{CapRight.read, CapRight.writeCow},
            ),
          ],
        );
        final h = _buildHarness(cspace: cspace, capHandle: svcHandle);

        var ambientHandlerCalled = false;
        final ambientPipeline = SyscallPolicyPipeline(
          processTable: h.processTable,
          approvalGate: h.approvalGate,
          redactor: h.redactor,
          definitions: <String, SyscallDefinition>{
            'sys_write_file': _definition(
              name: 'sys_write_file',
              requiredRight: CapRight.writeCow,
              onHandler: () => ambientHandlerCalled = true,
            ),
          },
          hooks: <SyscallHook>[],
          txHooks: <TxHook>[],
        );

        final ambientRes = await ambientPipeline.evaluateStages1To4(
          pcb: h.pcb,
          context: h.context,
          syscallName: 'sys_write_file',
          rawArgs: const <String, dynamic>{},
          isApprovalPrecheck: false,
          checkQuotaAndRecord: true,
        );
        expect(ambientRes.ok, isFalse);
        expect(ambientRes.error?.code, SyscallErrorCode.eperm);
        expect(ambientRes.error?.reason, 'CAPABILITY_DENIED');
        expect(ambientRes.errorDecision, AuditDecision.deniedByPolicy);
        expect(ambientRes.error?.details, isNull);
        expect(ambientHandlerCalled, isFalse);

        var serviceHandlerCalled = false;
        final servicePipeline = SyscallPolicyPipeline(
          processTable: h.processTable,
          approvalGate: h.approvalGate,
          redactor: h.redactor,
          definitions: <String, SyscallDefinition>{
            'sys_board_list': _definition(
              name: 'sys_board_list',
              requiredRight: CapRight.read,
              requiredScope: 'svc:shared_board',
              onHandler: () => serviceHandlerCalled = true,
            ),
          },
          hooks: <SyscallHook>[],
          txHooks: <TxHook>[],
        );

        final serviceRes = await servicePipeline.evaluateStages1To4(
          pcb: h.pcb,
          context: h.context,
          syscallName: 'sys_board_list',
          rawArgs: const <String, dynamic>{},
          isApprovalPrecheck: false,
          checkQuotaAndRecord: false,
        );
        expect(serviceRes.ok, isFalse);
        expect(serviceRes.error?.code, SyscallErrorCode.eperm);
        expect(serviceRes.error?.reason, 'CAPABILITY_DENIED');
        expect(serviceRes.errorDecision, AuditDecision.deniedByPolicy);
        expect(serviceRes.error?.details?['syscall'], 'sys_board_list');
        expect(serviceRes.error?.details?['requiredRight'], 'read');
        expect(
          serviceRes.error?.details?['requiredScope'],
          'svc:shared_board',
        );
        expect(serviceHandlerCalled, isFalse);
      },
    );

    test(
      'HookModifyArgs revalidation re-enforces service scope and rejects revoke/grant swap with EPERM: CAPABILITY_DENIED / deniedByPolicy',
      () async {
        // Case 1: service scope is revoked by the hook before HookModifyArgs returns.
        const svcHandle = CapHandle('cap_svc_kanban');
        final serviceCspace = CapabilityTable(
          initialEntries: <CapabilityEntry>[
            CapabilityEntry(
              handle: svcHandle,
              resourceScope: 'svc:kanban',
              rights: const <CapRight>{CapRight.read},
            ),
          ],
        );
        final serviceHarness = _buildHarness(
          cspace: serviceCspace,
          capHandle: svcHandle,
        );
        final serviceHook = _RevokeAndModifyArgsHook(
          cspace: serviceCspace,
          revokeHandle: svcHandle,
          rewrittenArgs: const <String, dynamic>{'updated': true},
        );
        final servicePipeline = SyscallPolicyPipeline(
          processTable: serviceHarness.processTable,
          approvalGate: serviceHarness.approvalGate,
          redactor: serviceHarness.redactor,
          definitions: <String, SyscallDefinition>{
            'sys_board_list': _definition(
              name: 'sys_board_list',
              requiredRight: CapRight.read,
              requiredScope: 'svc:kanban',
            ),
          },
          hooks: <SyscallHook>[serviceHook],
          txHooks: <TxHook>[],
        );

        final serviceRes = await servicePipeline.evaluateStages1To4(
          pcb: serviceHarness.pcb,
          context: serviceHarness.context,
          syscallName: 'sys_board_list',
          rawArgs: const <String, dynamic>{},
          isApprovalPrecheck: false,
          checkQuotaAndRecord: false,
        );
        expect(serviceHook.invoked, 1);
        expect(serviceRes.ok, isFalse);
        expect(serviceRes.error?.code, SyscallErrorCode.eperm);
        expect(serviceRes.error?.reason, 'CAPABILITY_DENIED');
        expect(serviceRes.errorDecision, AuditDecision.deniedByPolicy);
        expect(serviceRes.error?.details?['requiredScope'], 'svc:kanban');
        expect(serviceRes.normalizedArgs?['updated'], isTrue);

        // Case 2: hook swaps ambient /workspace cap for a svc:* cap -> ambient check must still fail.
        const wsHandle = CapHandle('cap_ws');
        final ambientCspace = CapabilityTable(
          initialEntries: <CapabilityEntry>[
            CapabilityEntry(
              handle: wsHandle,
              resourceScope: '/workspace',
              rights: const <CapRight>{CapRight.read},
            ),
          ],
        );
        final ambientHarness = _buildHarness(
          cspace: ambientCspace,
          capHandle: wsHandle,
        );
        final ambientHook = _RevokeAndModifyArgsHook(
          cspace: ambientCspace,
          revokeHandle: wsHandle,
          grantEntry: CapabilityEntry(
            handle: const CapHandle('cap_svc_shared_board'),
            resourceScope: 'svc:shared_board',
            rights: const <CapRight>{CapRight.read},
          ),
          rewrittenArgs: const <String, dynamic>{'updated': true},
        );
        final ambientPipeline = SyscallPolicyPipeline(
          processTable: ambientHarness.processTable,
          approvalGate: ambientHarness.approvalGate,
          redactor: ambientHarness.redactor,
          definitions: <String, SyscallDefinition>{
            'sys_read_lines': _definition(
              name: 'sys_read_lines',
              requiredRight: CapRight.read,
            ),
          },
          hooks: <SyscallHook>[ambientHook],
          txHooks: <TxHook>[],
        );

        final ambientRes = await ambientPipeline.evaluateStages1To4(
          pcb: ambientHarness.pcb,
          context: ambientHarness.context,
          syscallName: 'sys_read_lines',
          rawArgs: const <String, dynamic>{},
          isApprovalPrecheck: false,
          checkQuotaAndRecord: false,
        );
        expect(ambientHook.invoked, 1);
        expect(ambientRes.ok, isFalse);
        expect(ambientRes.error?.code, SyscallErrorCode.eperm);
        expect(ambientRes.error?.reason, 'CAPABILITY_DENIED');
        expect(ambientRes.errorDecision, AuditDecision.deniedByPolicy);
        expect(ambientRes.normalizedArgs?['updated'], isTrue);
      },
    );
  });
}
