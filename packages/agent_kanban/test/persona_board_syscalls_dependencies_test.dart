import 'dart:io';

import 'package:agent_kanban/agent_kanban.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/runtime_test_support.dart';

ProcessControlBlock _makePcb({
  ProtectionRing ring = ProtectionRing.ring2,
  Set<CapRight>? rights,
}) {
  final cspace = CapabilityTable()
    ..grant(
      CapabilityEntry(
        handle: const CapHandle('cap_workspace_rw'),
        resourceScope: '/workspace',
        rights: rights ??
            const <CapRight>{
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
    pid: ring == ProtectionRing.ring3 ? 2 : 1,
    name: ring == ProtectionRing.ring3 ? 'worker' : 'lead',
    ring: ring,
    cspace: cspace,
    quota: const ResourceQuota(),
    namespace: VfsNamespace(workspaceHostRoot: Directory.systemTemp.path),
    memory: VirtualContextMemory(
      sessionId: 'sess_syscall_deps',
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
  ProcessControlBlock? pcb,
}) {
  final targetPcb = pcb ?? _makePcb();
  return SyscallExecutionContext(
    pcb: targetPcb,
    context: SyscallContext(
      pid: targetPcb.pid,
      capHandle: const CapHandle('cap_workspace_rw'),
      sessionId: 'sess_syscall_deps',
    ),
    syscallName: name,
    args: args,
    syscallSeq: 1,
  );
}

void main() {
  group('WP-3 [D-1817] Bot Board Syscalls Dependency & Mainline Metadata', () {
    test(
      'manifest exposes dependsOnCardIds on dispatch_card/board_update without adding board_plan_squash command',
      () {
        final manifest = KanbanSystemService().manifest;
        final byName = <String, ServiceCommandSpec>{
          for (final c in manifest.commands) c.name: c,
        };
        expect(byName.containsKey('board_plan_squash'), isFalse);
        expect(byName.containsKey('sys_board_plan_squash'), isFalse);

        final dispatchProps =
            byName['dispatch_card']!.inputSchema['properties']
                as Map<String, dynamic>;
        expect(dispatchProps.containsKey('dependsOnCardIds'), isTrue);

        final updateProps =
            byName['board_update']!.inputSchema['properties']
                as Map<String, dynamic>;
        expect(updateProps.containsKey('dependsOnCardIds'), isTrue);

        // Security invariant: groupChatDeniedSyscalls remains intact.
        expect(
          groupChatDeniedSyscalls,
          containsAll(<String>['sys_write_file', 'sys_exec', 'sys_spawn']),
        );
      },
    );

    test(
      'sys_dispatch_card defers unmet autoStart to backlog, dispatches satisfied deps as ready, and validates invalid args',
      () async {
        final repo = initTempJjRepo(
          initialFiles: const <String, String>{'README.md': '# Syscall Deps\n'},
          initialCommit: true,
        );
        final botHome = initTempBotHome(
          personas: const <String>['architect', 'implementer', 'reviewer'],
        );

        final coordinator = BoardCoordinator(
          agentHomeDir: botHome.path,
          defaultTargetWorkspaceDir: repo.path,
          autoIntegrateOnDone: true,
          autoArchiveOnIntegrated: true,
          resolvePubOffline: false,
        );
        addTearDown(() async {
          await coordinator.waitForIdle(timeout: const Duration(seconds: 20));
          await coordinator.dispose();
        });

        final bootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: repo.path,
            agentHomeDir: botHome.path,
            personaId: 'architect',
            sessionContextIdProvider: () => 'chat:direct:architect',
          ),
        );
        addTearDown(bootstrap.dispose);
        final ctx = ServiceCommandBindingContext(bootstrap: bootstrap);

        final teamEvents = <TeamEvent>[];
        final specs = buildKanbanCommandSpecs(
          boardCoordinatorProvider: (_) => coordinator,
          sessionContextIdProvider: (_) => 'chat:direct:architect',
          onTeamEvent: teamEvents.add,
        );
        final byName = <String, ServiceCommandSpec>{
          for (final s in specs) s.name: s,
        };

        // 1. Non-string element in dependsOnCardIds -> EINVAL: INVALID_ARGS.
        final badTypeErr = byName['dispatch_card']!.validateArgs!(
          const <String, dynamic>{
            'title': 'Bad deps',
            'description': 'Spec',
            'acceptanceCriteria': 'Pass',
            'assigneePersonaId': 'implementer',
            'dependsOnCardIds': <dynamic>[123],
          },
        );
        expect(badTypeErr, isNotNull);
        expect(badTypeErr!.code, SyscallErrorCode.einval);
        expect(badTypeErr.reason, 'INVALID_ARGS');

        // 2. Unknown dependency card -> EINVAL: DEPENDENCY_CARD_NOT_FOUND.
        final missingRes = await byName['dispatch_card']!.handler(
          ctx,
          _makeExec(
            name: 'dispatch_card',
            args: const <String, dynamic>{
              'title': 'Missing dep',
              'description': 'Spec',
              'acceptanceCriteria': 'Pass',
              'assigneePersonaId': 'implementer',
              'dependsOnCardIds': <String>['no_such_card'],
              'autoStart': true,
            },
          ),
        );
        expect(missingRes.ok, isFalse);
        expect(missingRes.error!.code, SyscallErrorCode.einval);
        expect(missingRes.error!.reason, 'DEPENDENCY_CARD_NOT_FOUND');

        // 3. Create upstream card WP-1.
        final wp1Res = await byName['dispatch_card']!.handler(
          ctx,
          _makeExec(
            name: 'dispatch_card',
            args: const <String, dynamic>{
              'cardId': 'wp_1',
              'title': 'Upstream WP-1',
              'description': 'Build base',
              'acceptanceCriteria': 'Pass',
              'assigneePersonaId': 'implementer',
              'reviewerPersonaId': 'reviewer',
              'autoStart': false,
            },
          ),
        );
        expect(wp1Res.ok, isTrue, reason: '${wp1Res.error}');
        final wp1CardJson = wp1Res.value!['card'] as Map<String, dynamic>;
        expect(wp1CardJson['integrationStatus'], 'not_integrated');
        expect(wp1CardJson['unmetDependencyCardIds'], isEmpty);

        // 4. Create WP-2 with autoStart: true & unmet dependency wp_1 -> forced to backlog with deferred flag!
        final wp2Res = await byName['dispatch_card']!.handler(
          ctx,
          _makeExec(
            name: 'dispatch_card',
            args: const <String, dynamic>{
              'cardId': 'wp_2',
              'title': 'Downstream WP-2',
              'description': 'Depends on WP-1',
              'acceptanceCriteria': 'Pass',
              'assigneePersonaId': 'implementer',
              'reviewerPersonaId': 'reviewer',
              'dependsOnCardIds': <String>['wp_1'],
              'autoStart': true,
            },
          ),
        );
        expect(wp2Res.ok, isTrue, reason: '${wp2Res.error}');
        expect(wp2Res.value!['autoStarted'], isFalse);
        expect(wp2Res.value!['deferredUntilDependenciesIntegrated'], isTrue);
        expect(wp2Res.value!['unmetDependencyCardIds'], equals(<String>['wp_1']));
        final wp2CardJson = wp2Res.value!['card'] as Map<String, dynamic>;
        expect(wp2CardJson['state'], 'backlog');
        expect(wp2CardJson['dependsOnCardIds'], equals(<String>['wp_1']));
        expect(wp2CardJson['unmetDependencyCardIds'], equals(<String>['wp_1']));
        expect(wp2CardJson.containsKey('workspaceArchived'), isTrue);
        expect(wp2CardJson.containsKey('conflictedFiles'), isTrue);

        // 5. Direct sys_board_transition(toState: 'ready') on wp_2 fails with ECONFLICT: UNMET_CARD_DEPENDENCIES.
        final blockedTransition = await byName['board_transition']!.handler(
          ctx,
          _makeExec(
            name: 'board_transition',
            args: const <String, dynamic>{
              'cardId': 'wp_2',
              'toState': 'ready',
            },
          ),
        );
        expect(blockedTransition.ok, isFalse);
        expect(blockedTransition.error!.code, SyscallErrorCode.econflict);
        expect(blockedTransition.error!.reason, 'UNMET_CARD_DEPENDENCIES');
        expect(
          blockedTransition.error!.details?['unmetDependencyCardIds'],
          equals(<String>['wp_1']),
        );

        // 6. Complete wp_1 via implement -> review -> done & integrate into mainline.
        await coordinator.transitionCard(
          cardId: 'wp_1',
          toState: BoardCardState.ready,
          actorType: BoardActorType.human,
        );
        await coordinator.transitionCard(
          cardId: 'wp_1',
          toState: BoardCardState.inProgress,
          actorType: BoardActorType.bot,
          actorPersonaId: 'implementer',
        );
        final wp1Ws = coordinator.getCard('wp_1')!.workspaceRoot;
        File(p.join(wp1Ws, 'wp1.txt')).writeAsStringSync('wp1 ok\n');
        await coordinator.syncCardAndCascade('wp_1');
        await coordinator.transitionCard(
          cardId: 'wp_1',
          toState: BoardCardState.review,
          actorType: BoardActorType.bot,
          actorPersonaId: 'implementer',
        );
        await coordinator.transitionCard(
          cardId: 'wp_1',
          toState: BoardCardState.done,
          actorType: BoardActorType.bot,
          actorPersonaId: 'reviewer',
        );
        await coordinator.waitForIdle(timeout: const Duration(seconds: 20));

        final wp1Done = coordinator.getCard('wp_1')!;
        expect(wp1Done.integrationStatus, BoardIntegrationStatus.integrated);
        expect(wp1Done.integratedCommitId, isNotNull);
        expect(wp1Done.workspaceArchived, isTrue);

        // wp_2 was auto-promoted to ready once wp_1 integrated!
        expect(coordinator.getCard('wp_2')!.state, BoardCardState.ready);

        // 7. Dispatching WP-3 with satisfied dependency wp_1 and autoStart: true starts immediately as ready.
        final wp3Res = await byName['dispatch_card']!.handler(
          ctx,
          _makeExec(
            name: 'dispatch_card',
            args: const <String, dynamic>{
              'cardId': 'wp_3',
              'title': 'Ready WP-3',
              'description': 'Satisfied dep',
              'acceptanceCriteria': 'Pass',
              'assigneePersonaId': 'implementer',
              'dependsOnCardIds': <String>['wp_1'],
              'autoStart': true,
            },
          ),
        );
        expect(wp3Res.ok, isTrue, reason: '${wp3Res.error}');
        expect(wp3Res.value!['autoStarted'], isTrue);
        expect(
          wp3Res.value!.containsKey('deferredUntilDependenciesIntegrated'),
          isFalse,
        );
        final wp3CardJson = wp3Res.value!['card'] as Map<String, dynamic>;
        expect(wp3CardJson['state'], 'ready');
        expect(wp3CardJson['unmetDependencyCardIds'], isEmpty);

        // 8. sys_board_list returns full dependency, integration, archive, and conflict fields.
        final listRes = await byName['board_list']!.handler(
          ctx,
          _makeExec(name: 'board_list', args: const <String, dynamic>{}),
        );
        expect(listRes.ok, isTrue);
        final listed = (listRes.value!['cards'] as List<dynamic>)
            .cast<Map<String, dynamic>>();
        final listedWp1 = listed.firstWhere((c) => c['cardId'] == 'wp_1');
        expect(listedWp1['integrationStatus'], 'integrated');
        expect(listedWp1['integratedCommitId'], isNotNull);
        expect(listedWp1['workspaceArchived'], isTrue);
        expect(listedWp1['dependsOnCardIds'], isEmpty);
        expect(listedWp1['unmetDependencyCardIds'], isEmpty);
        expect(listedWp1['conflictedFiles'], isEmpty);
        expect(listedWp1.containsKey('integrationMergeChangeId'), isTrue);
        expect(listedWp1.containsKey('finalizerCommitId'), isTrue);
        expect(listedWp1.containsKey('squashedChangeId'), isTrue);
        expect(listedWp1.containsKey('squashedCommitId'), isTrue);
      },
    );

    test(
      'sys_board_update updates/clears dependsOnCardIds, enforces UNMET_CARD_DEPENDENCIES/cycles/SoD, and maintains Ring3/consult guards',
      () async {
        final repo = initTempJjRepo(
          initialFiles: const <String, String>{'README.md': '# Update Deps\n'},
          initialCommit: true,
        );
        final botHome = initTempBotHome(
          personas: const <String>['architect', 'implementer', 'reviewer'],
        );

        final coordinator = BoardCoordinator(
          agentHomeDir: botHome.path,
          defaultTargetWorkspaceDir: repo.path,
          autoIntegrateOnDone: true,
          resolvePubOffline: false,
        );
        addTearDown(() async {
          await coordinator.waitForIdle(timeout: const Duration(seconds: 20));
          await coordinator.dispose();
        });

        final bootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: repo.path,
            agentHomeDir: botHome.path,
            personaId: 'architect',
          ),
        );
        addTearDown(bootstrap.dispose);
        final ctx = ServiceCommandBindingContext(bootstrap: bootstrap);

        final specs = buildKanbanCommandSpecs(
          boardCoordinatorProvider: (_) => coordinator,
        );
        final byName = <String, ServiceCommandSpec>{
          for (final s in specs) s.name: s,
        };

        await coordinator.createCard(
          cardId: 'card_u1',
          title: 'U1',
          initialState: BoardCardState.backlog,
        );
        await coordinator.createCard(
          cardId: 'card_u2',
          title: 'U2',
          initialState: BoardCardState.ready,
        );
        await coordinator.createCard(
          cardId: 'card_u3',
          title: 'U3',
          initialState: BoardCardState.backlog,
        );

        // Non-string element in board_update -> EINVAL: INVALID_ARGS.
        final badUpdArgs = byName['board_update']!.validateArgs!(
          const <String, dynamic>{
            'cardId': 'card_u3',
            'dependsOnCardIds': <dynamic>[true],
          },
        );
        expect(badUpdArgs, isNotNull);
        expect(badUpdArgs!.code, SyscallErrorCode.einval);
        expect(badUpdArgs.reason, 'INVALID_ARGS');

        // Ready card adding unmet dependency -> ECONFLICT: UNMET_CARD_DEPENDENCIES.
        final readyUnmet = await byName['board_update']!.handler(
          ctx,
          _makeExec(
            name: 'board_update',
            args: const <String, dynamic>{
              'cardId': 'card_u2',
              'dependsOnCardIds': <String>['card_u1'],
            },
          ),
        );
        expect(readyUnmet.ok, isFalse);
        expect(readyUnmet.error!.code, SyscallErrorCode.econflict);
        expect(readyUnmet.error!.reason, 'UNMET_CARD_DEPENDENCIES');
        expect(
          readyUnmet.error!.details?['unmetDependencyCardIds'],
          equals(<String>['card_u1']),
        );

        // Backlog card sets dependency and clears with [].
        final setDep = await byName['board_update']!.handler(
          ctx,
          _makeExec(
            name: 'board_update',
            args: const <String, dynamic>{
              'cardId': 'card_u3',
              'dependsOnCardIds': <String>['card_u1'],
            },
          ),
        );
        expect(setDep.ok, isTrue);
        final setCard = setDep.value!['card'] as Map<String, dynamic>;
        expect(setCard['dependsOnCardIds'], equals(<String>['card_u1']));
        expect(setCard['unmetDependencyCardIds'], equals(<String>['card_u1']));

        // Cycle U1 -> U3 rejected.
        final cycleErr = await byName['board_update']!.handler(
          ctx,
          _makeExec(
            name: 'board_update',
            args: const <String, dynamic>{
              'cardId': 'card_u1',
              'dependsOnCardIds': <String>['card_u3'],
            },
          ),
        );
        expect(cycleErr.ok, isFalse);
        expect(cycleErr.error!.code, SyscallErrorCode.einval);
        expect(cycleErr.error!.reason, 'DEPENDENCY_CYCLE_DETECTED');

        // Clear with [].
        final clearDep = await byName['board_update']!.handler(
          ctx,
          _makeExec(
            name: 'board_update',
            args: const <String, dynamic>{
              'cardId': 'card_u3',
              'dependsOnCardIds': <String>[],
            },
          ),
        );
        expect(clearDep.ok, isTrue);
        final clearedCard = clearDep.value!['card'] as Map<String, dynamic>;
        expect(clearedCard['dependsOnCardIds'], isEmpty);
        expect(clearedCard['unmetDependencyCardIds'], isEmpty);

        // Bot cannot rewind a done card via board_transition.
        await coordinator.transitionCard(
          cardId: 'card_u1',
          toState: BoardCardState.ready,
          actorType: BoardActorType.human,
        );
        await coordinator.transitionCard(
          cardId: 'card_u1',
          toState: BoardCardState.inProgress,
          actorType: BoardActorType.bot,
          actorPersonaId: 'implementer',
        );
        await coordinator.transitionCard(
          cardId: 'card_u1',
          toState: BoardCardState.review,
          actorType: BoardActorType.bot,
          actorPersonaId: 'implementer',
        );
        await coordinator.transitionCard(
          cardId: 'card_u1',
          toState: BoardCardState.done,
          actorType: BoardActorType.bot,
          actorPersonaId: 'reviewer',
        );
        await coordinator.waitForIdle(timeout: const Duration(seconds: 20));

        final rewindRes = await byName['board_transition']!.handler(
          ctx,
          _makeExec(
            name: 'board_transition',
            args: const <String, dynamic>{
              'cardId': 'card_u1',
              'toState': 'backlog',
            },
          ),
        );
        expect(rewindRes.ok, isFalse);
        expect(rewindRes.error!.code, SyscallErrorCode.econflict);
        expect(rewindRes.error!.reason, 'INVALID_BOARD_TRANSITION');

        // Ring 3 & consult guards remain strictly enforced via checkPreconditions.
        final ring3Pcb = _makePcb(ring: ProtectionRing.ring3);
        final r3Err = await byName['dispatch_card']!.checkPreconditions!(
          ctx,
          ring3Pcb,
          const <String, dynamic>{
            'title': 'Denied',
            'description': 'Spec',
            'acceptanceCriteria': 'Pass',
            'assigneePersonaId': 'implementer',
          },
        );
        expect(r3Err, isNotNull);
        expect(r3Err!.code, SyscallErrorCode.eperm);
        expect(r3Err.reason, 'RING3_SYSCALL_DENIED');

        final consultBootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: repo.path,
            agentHomeDir: botHome.path,
            personaId: 'architect',
            isConsultSession: true,
          ),
        );
        addTearDown(consultBootstrap.dispose);
        final consultErr = await byName['dispatch_card']!.checkPreconditions!(
          ServiceCommandBindingContext(bootstrap: consultBootstrap),
          _makePcb(),
          const <String, dynamic>{
            'title': 'Denied',
            'description': 'Spec',
            'acceptanceCriteria': 'Pass',
            'assigneePersonaId': 'implementer',
          },
        );
        expect(consultErr, isNotNull);
        expect(consultErr!.code, SyscallErrorCode.eperm);
      },
    );
  });
}
