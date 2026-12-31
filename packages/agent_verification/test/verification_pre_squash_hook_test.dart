import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_verification/agent_verification.dart';
import 'package:test/test.dart';

import 'verification_test_support.dart';

void main() {
  group('REQ-12 / D-4303: Mode A TxHook.onTxSquash Pre-Squash Gate', () {
    late Directory repoDir;
    late FakeVerificationServiceHost host;
    late VerificationSystemService service;
    late PolicyApprovalHandler approvalHandler;
    late SyscallGate gate;
    late Pid pid;
    late bool squashHandlerInvoked;

    Future<void> initGate() async {
      repoDir = await createTempVerificationJjRepo();
      host = FakeVerificationServiceHost(activeWorkspaceCwd: repoDir.path);
      service = VerificationSystemService()
        ..mountWith(core: host, workspace: host, runtime: host);

      final contribution = service.contributeToSession(
        ServiceSessionCompilationContext(
          roots: ExecutionRoots(
            targetWorkspaceDir: repoDir.path,
            isTargetDerivedFromAgentHome: false,
          ),
          stage: 3,
          isGroupChatSession: false,
          isConsultSession: false,
          isOfflineInspection: false,
        ),
      );
      expect(contribution.extraTxHooks, hasLength(1));

      approvalHandler = PolicyApprovalHandler(
        (_, _) async => const ApprovalDecision.allowOnce(),
      );
      final processTable = KernelProcessTable();
      final ns = VfsNamespace(workspaceHostRoot: repoDir.path);
      final cspace = CapabilityTable()
        ..grant(
          CapabilityEntry(
            handle: const CapHandle('cap_vcs'),
            resourceScope: '/workspace',
            rights: const <CapRight>{
              CapRight.read,
              CapRight.vcsTx,
              CapRight.requestApproval,
            },
          ),
        );
      final pcb = ProcessControlBlock(
        pid: 1,
        name: 'lead',
        ring: ProtectionRing.ring2,
        namespace: ns,
        cspace: cspace,
        quota: const ResourceQuota(),
        memory: VirtualContextMemory(
          sessionId: 'sess-pre-squash',
          systemInstruction: PinnedSystemInstruction(
            instruction: '',
            tools: const <SyscallToolSchema>[],
          ),
        ),
      );
      processTable.registerProcess(pcb);
      pid = pcb.pid;

      squashHandlerInvoked = false;
      gate = SyscallGate(
        processTable: processTable,
        approvalGate: ApprovalGate(handler: approvalHandler),
        ioCapper: IoPayloadCapper(workspaceHostRoot: repoDir.path),
        auditLogger: AuditLogger(
          sink: InMemoryAuditLogSink(),
          sessionId: 'sess-pre-squash',
          workspaceHostRoot: repoDir.path,
        ),
        txHooks: contribution.extraTxHooks,
      );

      gate.registerSyscall(
        SyscallDefinition(
          name: 'sys_tx_squash',
          requiredRight: CapRight.vcsTx,
          kind: 'vcs',
          evaluatePolicy: (_, _) async => RingDecision.askUser,
          handler: (_) async {
            squashHandlerInvoked = true;
            return const SyscallResult<Map<String, dynamic>>.success(
              <String, dynamic>{'squashed': true},
            );
          },
        ),
      );
    }

    tearDown(() async {
      await service.dispose();
      await host.disposeHost();
      await safeDeleteTempDir(repoDir);
    });

    test('blocks sys_tx_squash with HookBlock (0 approval calls) when fast suite fails', () async {
      await initGate();
      writeSuitesJson(repoDir, <String, dynamic>{
        'version': 1,
        'suites': <String, dynamic>{
          'fast': <String, dynamic>{
            'steps': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': 'unit_fail',
                'executable': testDartExecutable,
                'args': <String>['scripts/fail.dart'],
              },
            ],
          },
        },
      });

      final res = await gate.invoke(
        SyscallContext(
          pid: pid,
          capHandle: const CapHandle('cap_vcs'),
          sessionId: 'sess-pre-squash-fail',
        ),
        SyscallRequest(name: 'sys_tx_squash', args: const <String, dynamic>{}),
      );

      expect(res.ok, isFalse);
      expect(res.error!.code, equals(SyscallErrorCode.eperm));
      expect(res.error!.reason, equals('HOOK_BLOCKED'));
      expect(res.error!.message, contains('unit_fail'));
      expect(res.error!.hint, isNotNull);
      expect(res.error!.hint, contains('Fix the errors and retry sys_tx_squash'));
      // Must NOT invoke Stage 4 ApprovalHandler or Stage 5 squash handler.
      expect(approvalHandler.recordedRequests, isEmpty);
      expect(squashHandlerInvoked, isFalse);
      expect(await listVerifyWorkspaces(repoDir), isEmpty);
    });

    test('blocks sys_request_approval precheck for sys_tx_squash when fast suite fails (0 approval calls)', () async {
      await initGate();
      writeSuitesJson(repoDir, <String, dynamic>{
        'version': 1,
        'suites': <String, dynamic>{
          'fast': <String, dynamic>{
            'steps': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': 'precheck_fail',
                'executable': testDartExecutable,
                'args': <String>['scripts/fail.dart'],
              },
            ],
          },
        },
      });

      final res = await gate.invoke(
        SyscallContext(
          pid: pid,
          capHandle: const CapHandle('cap_vcs'),
          sessionId: 'sess-precheck-fail',
        ),
        SyscallRequest(
          name: 'sys_request_approval',
          args: const <String, dynamic>{
            'syscall': 'sys_tx_squash',
            'args': <String, dynamic>{},
            'reason': 'Ready to squash changes',
          },
        ),
      );

      expect(res.ok, isFalse);
      expect(res.error!.code, equals(SyscallErrorCode.eperm));
      expect(res.error!.reason, equals('HOOK_BLOCKED'));
      expect(approvalHandler.recordedRequests, isEmpty);
    });

    test('allows sys_tx_squash to reach Stage 4 approval when fast suite passes', () async {
      await initGate();
      writeSuitesJson(repoDir, <String, dynamic>{
        'version': 1,
        'suites': <String, dynamic>{
          'fast': <String, dynamic>{
            'steps': <Map<String, dynamic>>[
              <String, dynamic>{
                'name': 'quick_pass',
                'executable': testDartExecutable,
                'args': <String>['scripts/pass.dart'],
              },
            ],
          },
        },
      });

      final res = await gate.invoke(
        SyscallContext(
          pid: pid,
          capHandle: const CapHandle('cap_vcs'),
          sessionId: 'sess-pre-squash-pass',
        ),
        SyscallRequest(name: 'sys_tx_squash', args: const <String, dynamic>{}),
      );

      expect(res.ok, isTrue);
      expect(approvalHandler.recordedRequests, hasLength(1));
      expect(squashHandlerInvoked, isTrue);
      expect(await listVerifyWorkspaces(repoDir), isEmpty);
    });

    test('auto-skips with HookAllow and publishes verification.skipped when suites.json is absent', () async {
      await initGate();
      final events = <SystemEvent>[];
      final sub = host.rootBus.subscribe('verification.*', events.add);
      addTearDown(sub.cancel);

      final res = await gate.invoke(
        SyscallContext(
          pid: pid,
          capHandle: const CapHandle('cap_vcs'),
          sessionId: 'sess-pre-squash-skip',
        ),
        SyscallRequest(name: 'sys_tx_squash', args: const <String, dynamic>{}),
      );

      expect(res.ok, isTrue);
      expect(approvalHandler.recordedRequests, hasLength(1));
      expect(squashHandlerInvoked, isTrue);
      expect(
        events.any(
          (e) =>
              e.topic == 'verification.skipped' &&
              e.payload['reason'] == 'SUITES_NOT_CONFIGURED',
        ),
        isTrue,
      );
    });

    test('offline inspection does not contribute TxHook', () async {
      await initGate();
      final offlineContribution = service.contributeToSession(
        ServiceSessionCompilationContext(
          roots: ExecutionRoots(
            targetWorkspaceDir: repoDir.path,
            isTargetDerivedFromAgentHome: false,
          ),
          stage: 3,
          isGroupChatSession: false,
          isConsultSession: false,
          isOfflineInspection: true,
        ),
      );
      expect(offlineContribution.extraTxHooks, isEmpty);
    });
  });
}
