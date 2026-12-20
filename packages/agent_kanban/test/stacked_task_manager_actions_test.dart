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
  group('StackedTaskManager & kanban_task_stack 7 Actions ([D-311], [D-2214])', () {
    late Directory tempDir;
    late String repoRoot;
    late JjDriver jjDriver;
    late StackedTaskManager manager;
    late KernelBootstrap bootstrap;
    late SyscallGate gate;
    late SyscallContext leadCtx;
    late ServiceRegistry registry;
    late ToolCallNormalizer normalizer;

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

      final config = KanbanSystemService.applyContributionToConfig(
        KernelBootstrapConfig(
          workspaceHostRoot: repoRoot,
          sessionId: 'stack_7',
          enableStage3Team: true,
          approvalHandler: _AlwaysAllowApprovalHandler(),
        ),
        boardCoordinatorProvider: () => null,
        stackedTaskManagerProvider: () => manager,
      );
      bootstrap = KernelBootstrap.create(config);
      registry = config.serviceRegistry!;
      normalizer = bootstrap.toolCallNormalizer!;
      gate = bootstrap.syscallGate;
      leadCtx = SyscallContext(
        pid: bootstrap.pcb.pid,
        capHandle: bootstrap.pcb.cspace.entries.first.handle,
        sessionId: 'stack_7',
      );
    });

    tearDown(() async {
      await bootstrap.dispose();
      await manager.dispose();
      await safeDeleteDir(tempDir);
    });

    Future<SyscallResult<Map<String, dynamic>>> invokeStack(
      Map<String, dynamic> args, {
      String toolName = 'kanban_task_stack',
    }) {
      return gate.invoke(leadCtx, normalizer.normalize(toolName, args));
    }

    test('executes all 7 task_stack actions via ServiceRegistry/sys_service_call and excludes from Ring 3', () async {
      // Ring 3 exposure check via ServiceCommandSpec / ServiceRegistry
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
      final taskStackSpec =
          registry.lookupCommand('kanban', 'task_stack')!.spec;
      expect(taskStackSpec.requiredRight, CapRight.writeCow);
      expect(taskStackSpec.exposureTier, ServiceExposureTier.direct);
      expect(taskStackSpec.legacyAliases, contains('sys_task_stack'));
      expect(
        registry.isCommandExecutableForPcb(
          serviceId: 'kanban',
          spec: taskStackSpec,
          callerPcb: childPcb,
        ),
        isFalse,
      );

      final filtered = filterToolSchemasForPcb(
        pcb: childPcb,
        allSchemas: buildProcessToolSchemas(),
      );
      expect(filtered.any((s) => s.name == 'sys_kill'), isFalse);

      // 1. create c_A -> c_B -> c_C
      final cARes = await invokeStack(<String, dynamic>{
        'action': 'create',
        'taskId': 'card_a',
        'title': 'Task A',
      });
      expect(cARes.ok, isTrue, reason: cARes.error?.message);

      final cBRes = await invokeStack(
        <String, dynamic>{
          'action': 'create',
          'taskId': 'card_b',
          'title': 'Task B',
          'parentTaskId': 'card_a',
        },
        toolName: 'sys_task_stack', // legacy alias compatibility check
      );
      expect(cBRes.ok, isTrue, reason: cBRes.error?.message);

      final cCRes = await gate.invoke(
        leadCtx,
        SyscallRequest(
          name: kSysServiceCallName,
          args: const <String, dynamic>{
            'service': 'kanban',
            'command': 'task_stack',
            'args': <String, dynamic>{
              'action': 'create',
              'taskId': 'card_c',
              'title': 'Task C',
              'parentTaskId': 'card_b',
            },
          },
        ),
      );
      expect(cCRes.ok, isTrue, reason: cCRes.error?.message);

      // 2. edit card_a -> cascades to card_b and card_c
      final editARes = await invokeStack(<String, dynamic>{
        'action': 'edit',
        'taskId': 'card_a',
        'relativePath': 'a.dart',
        'content': 'int a() => 42;\n',
      });
      expect(editARes.ok, isTrue, reason: editARes.error?.message);
      expect((editARes.value!['cascadedTasks'] as List).length, 2);
      final wsBRoot = manager.getTask('card_b')!.workspaceRoot;
      final wsCRoot = manager.getTask('card_c')!.workspaceRoot;
      expect(
        await File(p.join(wsBRoot, 'a.dart')).readAsString(),
        'int a() => 42;\n',
      );
      expect(
        await File(p.join(wsCRoot, 'a.dart')).readAsString(),
        'int a() => 42;\n',
      );

      // 3. focus
      final focusRes = await invokeStack(<String, dynamic>{
        'action': 'focus',
        'taskId': 'card_a',
        'state': 'review',
      });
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

      final intRes = await invokeStack(<String, dynamic>{
        'action': 'integrate_worker',
        'taskId': 'card_a',
        'workerChangeIds': <String>[wsWorker.value!.workingChangeId],
      });
      expect(intRes.ok, isTrue, reason: intRes.error?.message);
      expect(intRes.value!['hasConflicts'], isFalse);
      expect(
        await File(p.join(wsCRoot, 'w.dart')).readAsString(),
        'int w() => 7;\n',
      );

      // 5. list & 6. sync
      final listRes = await invokeStack(<String, dynamic>{'action': 'list'});
      expect(listRes.ok, isTrue);
      expect((listRes.value!['tasks'] as List).length, 3);

      final syncRes = await invokeStack(<String, dynamic>{'action': 'sync'});
      expect(syncRes.ok, isTrue);

      // 7. remove (non-leaf rejected, leaf accepted)
      final badRemove = await invokeStack(<String, dynamic>{
        'action': 'remove',
        'taskId': 'card_a',
      });
      expect(badRemove.ok, isFalse);
      expect(badRemove.error!.code, SyscallErrorCode.econflict);

      for (final id in <String>['card_c', 'card_b', 'card_a']) {
        final rem = await invokeStack(<String, dynamic>{
          'action': 'remove',
          'taskId': id,
        });
        expect(rem.ok, isTrue, reason: rem.error?.message);
        expect(rem.value!['workspaceCleanedUp'], isTrue);
      }
    });
  });
}
