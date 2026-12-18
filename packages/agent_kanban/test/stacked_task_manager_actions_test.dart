import 'dart:async';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kanban/agent_kanban.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/runtime_test_support.dart';

class _AlwaysAllowApprovalHandler implements ApprovalHandler {
  @override
  Future<ApprovalDecision> requestApproval(
    ApprovalRequest request, {
    CancellationToken? cancelToken,
  }) async {
    return const ApprovalDecision.allowOnce();
  }
}

Future<ProcessResult> _runCmd(
  String exe,
  List<String> args,
  String workingDir,
) async {
  final res = await Process.run(
    exe,
    args,
    workingDirectory: workingDir,
    runInShell: false,
    environment: JjDriver.buildNonInteractiveEnvironment(),
  );
  if (res.exitCode != 0) {
    throw StateError(
      '$exe ${args.join(' ')} failed (${res.exitCode}): ${res.stderr}',
    );
  }
  return res;
}

void main() {
  group('StackedTaskManager & sys_task_stack 7 Actions ([D-311])', () {
    late Directory tempDir;
    late String repoRoot;
    late JjDriver jjDriver;
    late StackedTaskManager manager;
    late SyscallGate gate;
    late SyscallContext leadCtx;
    late ProcessControlBlock leadPcb;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('fm_wp5_stack_');
      repoRoot = p.normalize(tempDir.path);
      await _runCmd('jj', <String>['git', 'init', '--colocate', '.'], repoRoot);
      await _runCmd(
        'jj',
        <String>['config', 'set', '--repo', 'user.name', 'Test User'],
        repoRoot,
      );
      await _runCmd(
        'jj',
        <String>['config', 'set', '--repo', 'user.email', 'test@example.com'],
        repoRoot,
      );
      await File(p.join(repoRoot, '.gitignore')).writeAsString('.agent_os/\n');
      await File(p.join(repoRoot, 'lib.dart')).writeAsString('int v() => 1;\n');
      await _runCmd('jj', <String>['commit', '-m', 'initial'], repoRoot);

      jjDriver = JjDriver.forWorkspace(repoRoot);
      manager = StackedTaskManager(jjDriver: jjDriver);

      final processTable = KernelProcessTable.stage2();
      final cspace = CapabilityTable.stage3LeadAgent();
      leadPcb = ProcessControlBlock(
        pid: 1,
        name: 'lead',
        ring: ProtectionRing.ring2,
        cspace: cspace,
        quota: ResourceQuota.stage2Default,
        namespace: VfsNamespace(workspaceHostRoot: repoRoot),
        memory: VirtualContextMemory(
          sessionId: 'stack_7',
          systemInstruction: PinnedSystemInstruction(
            instruction: 'System',
            tools: const <SyscallToolSchema>[],
          ),
        ),
      );
      processTable.registerProcess(leadPcb);
      leadCtx = SyscallContext(
        pid: 1,
        capHandle: cspace.entries.first.handle,
        sessionId: 'stack_7',
      );
      gate = SyscallGate(
        processTable: processTable,
        approvalGate: ApprovalGate(
          handler: _AlwaysAllowApprovalHandler(),
        ),
        ioCapper: IoPayloadCapper(),
        auditLogger: AuditLogger(
          sessionId: 'stack_7',
          workspaceHostRoot: repoRoot,
          redactor: SecretRedactor(),
        ),
      );
      gate.registerSyscall(manager.buildSyscallDefinition());
    });

    tearDown(() async {
      await manager.dispose();
      await safeDeleteDir(tempDir);
    });

    test('executes all 7 sys_task_stack actions and excludes sys_kill/sys_task_stack from Ring 3', () async {
      // Ring 3 schema filtering check
      final childPcb = ProcessControlBlock(
        pid: 2,
        parentPid: 1,
        name: 'wsw',
        ring: ProtectionRing.ring3,
        profile: ProcessProfileId.workspaceWorker,
        cspace: CapabilityTable.stage3LeadAgent()
            .deriveForProfile(ProcessProfileId.workspaceWorker)
            .value!,
        quota: const ResourceQuota(),
        namespace: VfsNamespace(workspaceHostRoot: repoRoot),
        memory: VirtualContextMemory(
          sessionId: 'stack_7',
          systemInstruction: PinnedSystemInstruction(
            instruction: '',
            tools: const <SyscallToolSchema>[],
          ),
        ),
      );
      final filtered = filterToolSchemasForPcb(
        pcb: childPcb,
        allSchemas: <SyscallToolSchema>[
          ...buildProcessToolSchemas(),
          StackedTaskManager.buildToolSchema(),
        ],
        extensionEntries: <SyscallCatalogEntry>[
          SyscallCatalogEntry(
            name: 'sys_task_stack',
            requiredRight: CapRight.writeCow,
            requiredScope: 'svc:kanban',
            exposure: const SyscallExposurePolicy(
              minStage: 3,
              allowedInRing3: false,
              allowedInGroupChat: false,
            ),
          ),
        ],
      );
      expect(filtered.any((s) => s.name == 'sys_kill'), isFalse);
      expect(filtered.any((s) => s.name == 'sys_task_stack'), isFalse);

      // 1. create c_A -> c_B -> c_C
      final cARes = await gate.invoke(
        leadCtx,
        SyscallRequest(
          name: 'sys_task_stack',
          args: <String, dynamic>{
            'action': 'create',
            'taskId': 'card_a',
            'title': 'Task A',
          },
        ),
      );
      expect(cARes.ok, isTrue, reason: cARes.error?.message);

      final cBRes = await gate.invoke(
        leadCtx,
        SyscallRequest(
          name: 'sys_task_stack',
          args: <String, dynamic>{
            'action': 'create',
            'taskId': 'card_b',
            'title': 'Task B',
            'parentTaskId': 'card_a',
          },
        ),
      );
      expect(cBRes.ok, isTrue, reason: cBRes.error?.message);

      final cCRes = await gate.invoke(
        leadCtx,
        SyscallRequest(
          name: 'sys_task_stack',
          args: <String, dynamic>{
            'action': 'create',
            'taskId': 'card_c',
            'title': 'Task C',
            'parentTaskId': 'card_b',
          },
        ),
      );
      expect(cCRes.ok, isTrue, reason: cCRes.error?.message);

      // 2. edit card_a -> cascades to card_b and card_c
      final editARes = await gate.invoke(
        leadCtx,
        SyscallRequest(
          name: 'sys_task_stack',
          args: <String, dynamic>{
            'action': 'edit',
            'taskId': 'card_a',
            'relativePath': 'a.dart',
            'content': 'int a() => 42;\n',
          },
        ),
      );
      expect(editARes.ok, isTrue, reason: editARes.error?.message);
      expect((editARes.value!['cascadedTasks'] as List).length, 2);
      final wsBRoot = manager.getTask('card_b')!.workspaceRoot;
      final wsCRoot = manager.getTask('card_c')!.workspaceRoot;
      expect(await File(p.join(wsBRoot, 'a.dart')).readAsString(), 'int a() => 42;\n');
      expect(await File(p.join(wsCRoot, 'a.dart')).readAsString(), 'int a() => 42;\n');

      // 3. focus
      final focusRes = await gate.invoke(
        leadCtx,
        SyscallRequest(
          name: 'sys_task_stack',
          args: <String, dynamic>{
            'action': 'focus',
            'taskId': 'card_a',
            'state': 'review',
          },
        ),
      );
      expect(focusRes.ok, isTrue);
      expect((focusRes.value!['task'] as Map)['state'], 'review');
      expect(focusRes.value!['diff'], contains('42'));

      // 4. integrate_worker: allocate a worker off card_a, edit it, and integrate into card_a
      final wsWorker = await jjDriver.allocateWorkerWorkspace(
        pid: 99,
        baseChangeId: manager.getTask('card_a')!.workingChangeId,
      );
      await File(p.join(wsWorker.value!.workspaceRoot, 'w.dart'))
          .writeAsString('int w() => 7;\n');
      final workerCleanup = await jjDriver.cleanupWorkerWorkspace(
        workspaceName: wsWorker.value!.workspaceName,
        workspaceRoot: wsWorker.value!.workspaceRoot,
        workingChangeId: wsWorker.value!.workingChangeId,
        baseChangeId: wsWorker.value!.baseChangeId,
        abandonChange: false,
      );
      expect(workerCleanup.cleanedUp, isTrue);

      final intRes = await gate.invoke(
        leadCtx,
        SyscallRequest(
          name: 'sys_task_stack',
          args: <String, dynamic>{
            'action': 'integrate_worker',
            'taskId': 'card_a',
            'workerChangeIds': <String>[wsWorker.value!.workingChangeId],
          },
        ),
      );
      expect(intRes.ok, isTrue, reason: intRes.error?.message);
      expect(intRes.value!['hasConflicts'], isFalse);
      expect(await File(p.join(wsCRoot, 'w.dart')).readAsString(), 'int w() => 7;\n');

      // 5. list & 6. sync
      final listRes = await gate.invoke(
        leadCtx,
        SyscallRequest(
          name: 'sys_task_stack',
          args: <String, dynamic>{'action': 'list'},
        ),
      );
      expect(listRes.ok, isTrue);
      expect((listRes.value!['tasks'] as List).length, 3);

      final syncRes = await gate.invoke(
        leadCtx,
        SyscallRequest(
          name: 'sys_task_stack',
          args: <String, dynamic>{'action': 'sync'},
        ),
      );
      expect(syncRes.ok, isTrue);

      // 7. remove (non-leaf rejected, leaf accepted)
      final badRemove = await gate.invoke(
        leadCtx,
        SyscallRequest(
          name: 'sys_task_stack',
          args: <String, dynamic>{'action': 'remove', 'taskId': 'card_a'},
        ),
      );
      expect(badRemove.ok, isFalse);
      expect(badRemove.error!.code, SyscallErrorCode.econflict);

      for (final id in <String>['card_c', 'card_b', 'card_a']) {
        final rem = await gate.invoke(
          leadCtx,
          SyscallRequest(
            name: 'sys_task_stack',
            args: <String, dynamic>{'action': 'remove', 'taskId': id},
          ),
        );
        expect(rem.ok, isTrue, reason: rem.error?.message);
        expect(rem.value!['workspaceCleanedUp'], isTrue);
      }
    });
  });
}
