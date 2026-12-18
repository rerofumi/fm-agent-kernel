import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kanban/agent_kanban.dart';
import 'package:agent_kernel/agent_kernel.dart';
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
  group('WP-1B sys_board_get [D-2109][D-2110][D-2111]', () {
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

        final roots = ExecutionRootsResolver.resolve(
          cwd: repo.path,
          agentHomeDir: botHome,
          personaId: 'implementer',
        ).value!;
        final defs = buildPersonaBoardSyscallDefinitions(
          executionRoots: roots,
          runPhaseProvider: () => SessionRunPhase.task,
          workspaceHostRootProvider: () => repo.path,
          isConsultSession: false,
          boardCoordinatorProvider: () => coordinator,
        );
        final def = defs.firstWhere((d) => d.name == sysBoardGetName);
        expect(def.requiredRight, CapRight.llmInfer);
        expect(def.requiredScope, 'svc:kanban');
        expect(def.kind, 'read');
        expect(def.applyIoCap, isTrue);
        expect(
          def.cappedTextFields,
          containsAll(<String>[
            'description',
            'acceptanceCriteria',
            'discussionLog',
          ]),
        );

        final res = await def.handler(
          _makeExec(
            name: sysBoardGetName,
            args: const <String, dynamic>{
              'cardId': 'card_get',
              'discussionLimit': 5,
            },
          ),
        );
        expect(res.ok, isTrue, reason: '${res.error}');
        final v = res.value!;
        expect(v['cardId'], 'card_get');
        expect(v['acceptanceCriteria'], 'AC1');
        expect(v['description'], contains('<REDACTED>'));
        expect((v['discussionLog'] as List<dynamic>).length, 5);
        expect(v['discussionTotalCount'], greaterThanOrEqualTo(12));
        expect(v['discussionTruncated'], isTrue);
        expect(v['unmetDependencyCardIds'], isEmpty);

        final missing = await def.handler(
          _makeExec(
            name: sysBoardGetName,
            args: const <String, dynamic>{'cardId': 'missing'},
          ),
        );
        expect(missing.ok, isFalse);
        expect(missing.error!.code, SyscallErrorCode.enoent);
        expect(missing.error!.reason, 'CARD_NOT_FOUND');

        final badLimit = def.validateArgs!(
          const <String, dynamic>{'cardId': 'card_get', 'discussionLimit': 0},
        );
        expect(badLimit?.code, SyscallErrorCode.einval);
        expect(badLimit?.reason, 'INVALID_DISCUSSION_LIMIT');

        final ring3 = await def.handler(
          _makeExec(
            name: sysBoardGetName,
            args: const <String, dynamic>{'cardId': 'card_get'},
            pcb: _makePcb(ring: ProtectionRing.ring3),
          ),
        );
        expect(ring3.ok, isFalse);
        expect(ring3.error!.reason, 'RING3_SYSCALL_DENIED');

        final consultDefs = buildPersonaBoardSyscallDefinitions(
          executionRoots: roots,
          runPhaseProvider: () => SessionRunPhase.task,
          workspaceHostRootProvider: () => repo.path,
          isConsultSession: true,
          boardCoordinatorProvider: () => coordinator,
        );
        final consultDef =
            consultDefs.firstWhere((d) => d.name == sysBoardGetName);
        final consult = await consultDef.handler(
          _makeExec(
            name: sysBoardGetName,
            args: const <String, dynamic>{'cardId': 'card_get'},
          ),
        );
        expect(consult.ok, isFalse);
        expect(consult.error!.reason, 'CONSULT_MUTATION_DENIED');
      },
    );
  });
}
