import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kanban/agent_kanban.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/runtime_test_support.dart';

ProcessControlBlock _makePcb({
  required String workspaceHostRoot,
}) {
  final cspace = CapabilityTable()
    ..grant(
      CapabilityEntry(
        handle: const CapHandle('cap_workspace_rw'),
        resourceScope: '/workspace',
        rights: const <CapRight>{
          CapRight.read,
          CapRight.writeCow,
          CapRight.vcsRead,
          CapRight.vcsTx,
          CapRight.llmInfer,
          CapRight.memManage,
        },
      ),
    );
  return ProcessControlBlock(
    pid: 1,
    name: 'lead',
    ring: ProtectionRing.ring2,
    cspace: cspace,
    quota: const ResourceQuota(),
    namespace: VfsNamespace(workspaceHostRoot: workspaceHostRoot),
    memory: VirtualContextMemory(
      sessionId: 'sess_regression',
      systemInstruction: PinnedSystemInstruction(
        instruction: 'test',
        tools: const <SyscallToolSchema>[],
      ),
    ),
  );
}

SyscallExecutionContext _makeExec({
  required String name,
  required Map<String, dynamic> args,
  required ProcessControlBlock pcb,
}) {
  return SyscallExecutionContext(
    pcb: pcb,
    context: SyscallContext(
      pid: pcb.pid,
      capHandle: const CapHandle('cap_workspace_rw'),
      sessionId: 'sess_regression',
    ),
    syscallName: name,
    args: args,
    syscallSeq: 1,
  );
}

void main() {
  group('Worker self-close guard (CardImplementationTrackerHook)', () {
    test(
      'blocks self-close toState=done via kanban_board_transition, sys_board_transition, and sys_service_call while allowing other transitions',
      () async {
        final repo = initTempJjRepo(
          initialFiles: const <String, String>{'README.md': '# Self Close\n'},
          initialCommit: true,
        );
        final botHome = initTempBotHome(
          personas: const <String>['implementer', 'reviewer'],
        );
        final coordinator = BoardCoordinator(
          agentHomeDir: botHome.path,
          defaultTargetWorkspaceDir: repo.path,
          resolvePubOffline: false,
        );
        addTearDown(() async {
          await coordinator.dispose();
        });

        final hook = CardImplementationTrackerHook(
          coordinator: coordinator,
          cardId: 'card-self',
          personaId: 'implementer',
        );

        SyscallHookContext makeHookCtx({
          required String syscallName,
          required Map<String, dynamic> args,
          String? serviceId,
          String? serviceCommand,
        }) =>
            SyscallHookContext(
              pid: 1,
              ring: ProtectionRing.ring2,
              sessionId: 'sess_regression',
              syscallName: syscallName,
              args: args,
              jjContext: JjTxContext(),
              serviceId: serviceId,
              serviceCommand: serviceCommand,
            );

        // 1. Direct kanban_board_transition(cardId: self, toState: done) -> blocked.
        final blockDirect = await hook.beforeSyscall(
          makeHookCtx(
            syscallName: 'kanban_board_transition',
            args: const <String, dynamic>{
              'cardId': 'card-self',
              'toState': 'done',
            },
          ),
        );
        expect(blockDirect, isA<HookBlock>());
        final directReason = (blockDirect as HookBlock).reason;
        expect(directReason, 'WORKER_SELF_CLOSE_DENIED');
        expect(blockDirect.message, contains('finish your turn'));

        // 2. Legacy alias sys_board_transition(cardId: self, toState: done) -> blocked.
        final blockLegacy = await hook.beforeSyscall(
          makeHookCtx(
            syscallName: 'sys_board_transition',
            args: const <String, dynamic>{
              'cardId': 'card-self',
              'toState': 'DONE',
            },
          ),
        );
        expect(blockLegacy, isA<HookBlock>());
        expect((blockLegacy as HookBlock).reason, 'WORKER_SELF_CLOSE_DENIED');

        // 3. Routed sys_service_call(kanban/board_transition) -> blocked.
        final blockRouted = await hook.beforeSyscall(
          makeHookCtx(
            syscallName: kSysServiceCallName,
            args: const <String, dynamic>{
              'service': 'kanban',
              'command': 'board_transition',
              'args': <String, dynamic>{
                'cardId': 'card-self',
                'toState': 'done',
              },
            },
            serviceId: 'kanban',
            serviceCommand: 'board_transition',
          ),
        );
        expect(blockRouted, isA<HookBlock>());
        expect((blockRouted as HookBlock).reason, 'WORKER_SELF_CLOSE_DENIED');

        // 4. Non-done transition on self card -> allowed by this hook.
        final allowBlocked = await hook.beforeSyscall(
          makeHookCtx(
            syscallName: 'kanban_board_transition',
            args: const <String, dynamic>{
              'cardId': 'card-self',
              'toState': 'blocked',
            },
          ),
        );
        expect(allowBlocked, isA<HookAllow>());

        // 5. Transition on a different card -> allowed by this hook.
        final allowOtherCard = await hook.beforeSyscall(
          makeHookCtx(
            syscallName: 'kanban_board_transition',
            args: const <String, dynamic>{
              'cardId': 'other-card',
              'toState': 'done',
            },
          ),
        );
        expect(allowOtherCard, isA<HookAllow>());
      },
    );
  });

  group('Child card targetWorkspaceDir inheritance & nested workspace guard', () {
    test(
      'dispatch_card inside an isolated card workspace inherits parent targetWorkspaceDir and never nests .agent_os/ws',
      () async {
        final repo = initTempJjRepo(
          initialFiles: const <String, String>{'README.md': '# Parent Repo\n'},
          initialCommit: true,
        );
        final botHome = initTempBotHome(
          personas: const <String>['planner', 'implementer', 'reviewer'],
        );
        final coordinator = BoardCoordinator(
          agentHomeDir: botHome.path,
          defaultTargetWorkspaceDir: repo.path,
          resolvePubOffline: false,
        );
        addTearDown(() async {
          await coordinator.waitForIdle(timeout: const Duration(seconds: 20));
          await coordinator.dispose();
        });

        final parentRes = await coordinator.createCard(
          cardId: 'parent-plan',
          title: 'Parent plan card',
          description: 'Plan work',
          acceptanceCriteria: 'Plan docs created',
          targetWorkspaceDir: repo.path,
          assigneePersonaId: 'planner',
          reviewerPersonaId: 'reviewer',
          originChatContextId: 'chat:group',
          originPersonaId: 'group',
          initialState: BoardCardState.inProgress,
        );
        expect(parentRes.ok, isTrue, reason: '${parentRes.error}');
        final parentCard = parentRes.value!;
        expect(
          HostPathUtils.pathsEqual(
            parentCard.targetWorkspaceDir,
            repo.path,
            makeAbsolute: true,
          ),
          isTrue,
        );
        expect(
          KanbanWorkspacePaths.isManagedWorkspacePath(parentCard.workspaceRoot),
          isTrue,
        );

        // Simulate a card implementation session opened with cwd = parentCard.workspaceRoot.
        final bootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: parentCard.workspaceRoot,
            agentHomeDir: botHome.path,
            personaId: 'planner',
          ),
        );
        addTearDown(bootstrap.dispose);
        final sessionContext = ServiceCommandBindingContext(
          bootstrap: bootstrap,
          sessionKey: SessionKey(
            personaId: 'planner',
            contextId: 'card:parent-plan',
          ),
        );
        final specs = buildBoardCommandSpecs(
          boardCoordinatorProvider: (_) => coordinator,
          sessionContextIdProvider: (ctx) => ctx.sessionKey?.contextId,
        );
        final byName = <String, ServiceCommandSpec>{
          for (final s in specs) s.name: s,
        };
        final pcb = _makePcb(workspaceHostRoot: parentCard.workspaceRoot);

        // Case 1: Omit targetWorkspaceDir -> inherits parentCard.targetWorkspaceDir (main repo).
        final child1Res = await byName['dispatch_card']!.handler(
          sessionContext,
          _makeExec(
            name: 'dispatch_card',
            pcb: pcb,
            args: const <String, dynamic>{
              'cardId': 'child-wp1',
              'title': 'Child WP 1',
              'description': 'Detailed work',
              'acceptanceCriteria': 'Tests pass',
              'assigneePersonaId': 'implementer',
              'reviewerPersonaId': 'reviewer',
              'autoStart': false,
            },
          ),
        );
        expect(child1Res.ok, isTrue, reason: '${child1Res.error}');
        final child1 = coordinator.getCard('child-wp1')!;
        expect(
          HostPathUtils.pathsEqual(
            child1.targetWorkspaceDir,
            parentCard.targetWorkspaceDir,
            makeAbsolute: true,
          ),
          isTrue,
          reason:
              'Expected child targetWorkspaceDir to match parent mainline repo, got ${child1.targetWorkspaceDir}',
        );
        expect(
          HostPathUtils.pathsEqual(
            child1.workspaceRoot,
            KanbanWorkspacePaths.cardWorkspaceRoot(
              parentCard.targetWorkspaceDir,
              'child-wp1',
            ),
            makeAbsolute: true,
          ),
          isTrue,
        );
        expect(child1.originChatContextId, 'chat:group');
        expect(child1.originPersonaId, 'group');

        // Case 2: Virtual "/workspace" passed explicitly -> resolves to parent targetWorkspaceDir.
        final child2Res = await byName['dispatch_card']!.handler(
          sessionContext,
          _makeExec(
            name: 'dispatch_card',
            pcb: pcb,
            args: const <String, dynamic>{
              'cardId': 'child-wp2',
              'title': 'Child WP 2',
              'description': 'Detailed work 2',
              'acceptanceCriteria': 'Tests pass',
              'assigneePersonaId': 'implementer',
              'reviewerPersonaId': 'reviewer',
              'targetWorkspaceDir': '/workspace',
              'autoStart': false,
            },
          ),
        );
        expect(child2Res.ok, isTrue, reason: '${child2Res.error}');
        final child2 = coordinator.getCard('child-wp2')!;
        expect(
          HostPathUtils.pathsEqual(
            child2.targetWorkspaceDir,
            parentCard.targetWorkspaceDir,
            makeAbsolute: true,
          ),
          isTrue,
        );

        // Case 3: Isolated card workspace path passed explicitly -> canonicalized to mainline repo.
        final child3Res = await byName['dispatch_card']!.handler(
          sessionContext,
          _makeExec(
            name: 'dispatch_card',
            pcb: pcb,
            args: <String, dynamic>{
              'cardId': 'child-wp3',
              'title': 'Child WP 3',
              'description': 'Detailed work 3',
              'acceptanceCriteria': 'Tests pass',
              'assigneePersonaId': 'implementer',
              'reviewerPersonaId': 'reviewer',
              'targetWorkspaceDir': parentCard.workspaceRoot,
              'autoStart': false,
            },
          ),
        );
        expect(child3Res.ok, isTrue, reason: '${child3Res.error}');
        final child3 = coordinator.getCard('child-wp3')!;
        expect(
          HostPathUtils.pathsEqual(
            child3.targetWorkspaceDir,
            parentCard.targetWorkspaceDir,
            makeAbsolute: true,
          ),
          isTrue,
        );
        expect(
          child3.workspaceRoot.contains(p.join('.agent_os', 'ws', 'card_parent-plan')),
          isFalse,
        );

        // Case 4: board_list(onlyCurrentWorkspace: true) inside card session matches mainline cards.
        final listRes = await byName['board_list']!.handler(
          sessionContext,
          _makeExec(
            name: 'board_list',
            pcb: pcb,
            args: const <String, dynamic>{'onlyCurrentWorkspace': true},
          ),
        );
        expect(listRes.ok, isTrue, reason: '${listRes.error}');
        final listedIds = (listRes.value!['cards'] as List<dynamic>)
            .cast<Map<String, dynamic>>()
            .map((c) => c['cardId'] as String)
            .toSet();
        expect(
          listedIds,
          containsAll(<String>['parent-plan', 'child-wp1', 'child-wp2', 'child-wp3']),
        );

        // Case 5: Direct CardCrudService.createCard with isolated workspaceRoot also canonicalizes to mainline.
        final directRes = await coordinator.createCard(
          cardId: 'child-direct',
          title: 'Direct child',
          targetWorkspaceDir: parentCard.workspaceRoot,
          assigneePersonaId: 'implementer',
          initialState: BoardCardState.backlog,
        );
        expect(directRes.ok, isTrue, reason: '${directRes.error}');
        expect(
          HostPathUtils.pathsEqual(
            directRes.value!.targetWorkspaceDir,
            parentCard.targetWorkspaceDir,
            makeAbsolute: true,
          ),
          isTrue,
        );
      },
    );
  });
}
