import 'dart:io';

import 'package:agent_kanban/agent_kanban.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:test/test.dart';

import 'support/runtime_test_support.dart';

ProcessControlBlock _makePcb({
  ProtectionRing ring = ProtectionRing.ring2,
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
          CapRight.memManage,
        },
      ),
    )
    ..grant(
      CapabilityEntry(
        handle: KanbanSystemService.kCapabilityHandle,
        resourceScope: KanbanSystemService.kCapabilityScope,
        rights: const <CapRight>{CapRight.read, CapRight.writeCow},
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
      sessionId: 'sess_board_get',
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
      sessionId: 'sess_board_get',
    ),
    syscallName: name,
    args: args,
    syscallSeq: 1,
  );
}

void main() {
  group('WP-1B kanban_board_get / sys_board_get [D-2109][D-2214]', () {
    test(
      'returns description/acceptanceCriteria/discussionLog with limits, redaction, guards, and IO cap metadata',
      () async {
        final botHome =
            initTempBotHome(personas: const <String>['implementer']).path;
        final repo = initTempJjRepo(
          initialFiles: const <String, String>{'README.md': '# board get\n'},
          initialCommit: true,
        );
        final coordinator = BoardCoordinator(
          agentHomeDir: botHome,
          defaultTargetWorkspaceDir: repo.path,
          autoIntegrateOnDone: false,
          resolvePubOffline: false,
        );
        addTearDown(coordinator.dispose);
        coordinator.store.redactor.registerSecret('supersecretvalue');

        final created = await coordinator.createCard(
          cardId: 'card_get',
          title: 'Get Card',
          description: 'Body supersecretvalue end',
          acceptanceCriteria: 'AC1',
          assigneePersonaId: 'implementer',
        );
        expect(created.ok, isTrue, reason: '${created.error}');
        for (var i = 0; i < 12; i++) {
          await coordinator.transitionCard(
            cardId: 'card_get',
            toState: i.isEven ? BoardCardState.ready : BoardCardState.backlog,
            actorType: BoardActorType.human,
          );
        }

        final config = KanbanSystemService.applyContributionToConfig(
          KernelBootstrapConfig(
            workspaceHostRoot: repo.path,
            agentHomeDir: botHome,
            personaId: 'implementer',
            sessionId: 'sess_board_get',
          ),
          boardCoordinatorProvider: () => coordinator,
        );
        final bootstrap = KernelBootstrap.create(config);
        addTearDown(bootstrap.dispose);
        final ctx = ServiceCommandBindingContext(
          bootstrap: bootstrap,
          sessionId: 'sess_board_get',
        );

        final specs = buildKanbanCommandSpecs(
          boardCoordinatorProvider: (_) => coordinator,
        );
        final spec = specs.firstWhere((s) => s.name == 'board_get');
        expect(spec.directToolNameFor('kanban'), 'kanban_board_get');
        expect(spec.legacyAliases, contains(sysBoardGetName));
        expect(spec.effect, ServiceCommandEffect.read);
        expect(spec.requiredRight, CapRight.read);
        expect(spec.opensPassGateOnMutation, isFalse);
        expect(spec.displayKind, 'read');
        expect(spec.applyIoCap, isTrue);
        expect(
          spec.cappedTextFields,
          containsAll(<String>[
            'description',
            'acceptanceCriteria',
            'discussionLog',
          ]),
        );

        // Execute via both canonical direct name and legacy alias through ToolCallNormalizer + SyscallGate
        final leadCtx = SyscallContext(
          pid: bootstrap.pcb.pid,
          capHandle: bootstrap.pcb.cspace.entries.first.handle,
          sessionId: 'sess_board_get',
        );
        for (final toolName in <String>['kanban_board_get', sysBoardGetName]) {
          final req = bootstrap.toolCallNormalizer!.normalize(
            toolName,
            const <String, dynamic>{
              'cardId': 'card_get',
              'discussionLimit': 5,
            },
          );
          final res = await bootstrap.syscallGate.invoke(leadCtx, req);
          expect(res.ok, isTrue, reason: '$toolName: ${res.error}');
          final v = res.value!;
          expect(v['cardId'], 'card_get');
          expect(v['acceptanceCriteria'], 'AC1');
          expect(v['description'], contains('<REDACTED>'));
          expect((v['discussionLog'] as List<dynamic>).length, 5);
          expect(v['discussionTotalCount'], greaterThanOrEqualTo(12));
          expect(v['discussionTruncated'], isTrue);
          expect(v['unmetDependencyCardIds'], isEmpty);
        }

        final missing = await spec.handler(
          ctx,
          _makeExec(
            name: 'board_get',
            args: const <String, dynamic>{'cardId': 'missing'},
          ),
        );
        expect(missing.ok, isFalse);
        expect(missing.error!.code, SyscallErrorCode.enoent);
        expect(missing.error!.reason, 'CARD_NOT_FOUND');

        final badLimit = spec.validateArgs!(
          const <String, dynamic>{'cardId': 'card_get', 'discussionLimit': 0},
        );
        expect(badLimit?.code, SyscallErrorCode.einval);
        expect(badLimit?.reason, 'INVALID_DISCUSSION_LIMIT');

        final ring3Err = await spec.checkPreconditions!(
          ctx,
          _makePcb(ring: ProtectionRing.ring3),
          const <String, dynamic>{'cardId': 'card_get'},
        );
        expect(ring3Err, isNotNull);
        expect(ring3Err!.reason, 'RING3_SYSCALL_DENIED');

        final consultBootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: repo.path,
            agentHomeDir: botHome,
            personaId: 'implementer',
            isConsultSession: true,
          ),
        );
        addTearDown(consultBootstrap.dispose);
        final consultErr = await spec.checkPreconditions!(
          ServiceCommandBindingContext(bootstrap: consultBootstrap),
          _makePcb(),
          const <String, dynamic>{'cardId': 'card_get'},
        );
        expect(consultErr, isNotNull);
        expect(consultErr!.reason, 'CONSULT_MUTATION_DENIED');
      },
    );
  });
}
