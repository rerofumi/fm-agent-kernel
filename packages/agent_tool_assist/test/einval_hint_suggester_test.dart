import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_tool_assist/agent_tool_assist.dart';
import 'package:test/test.dart';

final class _StubServiceResolver implements ServiceCommandResolver {
  _StubServiceResolver(this._commands);

  final Map<String, ResolvedServiceCommand> _commands;

  @override
  ResolvedServiceCommand? resolveCommand({
    required String serviceId,
    required String command,
    required ProcessControlBlock callerPcb,
  }) {
    return _commands['$serviceId.$command'];
  }

  @override
  List<ServiceSummaryRecord> listVisibleServices(
    ProcessControlBlock callerPcb,
  ) => const <ServiceSummaryRecord>[];

  @override
  ServiceDescriptionRecord? describeVisibleService({
    required String serviceId,
    String? command,
    required ProcessControlBlock callerPcb,
  }) => null;
}

void main() {
  group('Pillar 2: EinvalHintSuggester & SyscallGate integration (REQ-05, D-4103)', () {
    late Map<String, PublicServiceManifestSummary> snapshots;

    setUp(() {
      final sampleManifests = <ServiceManifest>[
        ServiceManifest(
          serviceId: 'kanban',
          version: '1.0.0',
          description: 'Kanban task board.',
          whenToUse: 'Manage tasks.',
          commands: <ServiceCommandSpec>[
            ServiceCommandSpec(
              name: 'card_create',
              description: 'Create a card.',
              inputSchema: const <String, dynamic>{
                'type': 'object',
                'properties': <String, dynamic>{
                  'title': <String, dynamic>{'type': 'string'},
                  'description': <String, dynamic>{'type': 'string'},
                },
                'required': <String>['title'],
              },
              example: const <String, dynamic>{'title': 'Fix bug'},
              effect: ServiceCommandEffect.write,
              requiredRight: CapRight.writeCow,
              exposureTier: ServiceExposureTier.discoverable,
              exposurePolicy: const SyscallExposurePolicy(),
              displayKind: 'other',
              formatDisplayTitle: (_) => 'kanban.card_create',
              handler: (_, _) async =>
                  const SyscallResult<Map<String, dynamic>>.success(
                    <String, dynamic>{},
                  ),
            ),
            ServiceCommandSpec(
              name: 'secret_internal_cmd',
              description: 'Hidden internal command.',
              inputSchema: const <String, dynamic>{'type': 'object'},
              effect: ServiceCommandEffect.admin,
              requiredRight: CapRight.admin,
              exposureTier: ServiceExposureTier.hidden,
              exposurePolicy: const SyscallExposurePolicy(),
              displayKind: 'other',
              formatDisplayTitle: (_) => 'hidden',
              handler: (_, _) async =>
                  const SyscallResult<Map<String, dynamic>>.success(
                    <String, dynamic>{},
                  ),
            ),
          ],
        ),
        const ServiceManifest(
          serviceId: 'tool_assist',
          version: '1.0.0',
          description: 'Hidden service.',
          whenToUse: 'Hooks only.',
          commands: <ServiceCommandSpec>[],
        ),
      ];
      snapshots = ToolAssistManifestSnapshots.fromManifests(sampleManifests);
    });

    test('ToolAssistManifestSnapshots strips hidden commands and hidden-only services', () {
      expect(snapshots.keys, equals(<String>['kanban']));
      expect(
        snapshots['kanban']!.commands.keys,
        equals(<String>['card_create']),
      );
      expect(
        snapshots['kanban']!.commands.containsKey('secret_internal_cmd'),
        isFalse,
      );
    });

    test('suggests nearest public service and command on sys_service_call ENOENT/EINVAL without leaking hidden commands', () {
      final suggester = EinvalHintSuggester(
        manifestSnapshotProvider: () => snapshots,
      );

      final svcTypo = suggester.suggest(
        SyscallHookContext(
          pid: 1,
          ring: ProtectionRing.ring2,
          sessionId: 's1',
          syscallName: kSysServiceCallName,
          args: const <String, dynamic>{
            'service': 'kanbn',
            'command': 'card_create',
          },
          jjContext: JjTxContext(),
          serviceId: 'kanbn',
          serviceCommand: 'card_create',
        ),
        const SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'SERVICE_COMMAND_NOT_AVAILABLE',
            message: 'Service not available',
          ),
        ),
      );
      expect(svcTypo, isNotNull);
      expect(svcTypo!.hint, contains('kanban'));
      expect(svcTypo.hint, contains('sys_service_list'));

      final cmdTypo = suggester.suggest(
        SyscallHookContext(
          pid: 1,
          ring: ProtectionRing.ring2,
          sessionId: 's1',
          syscallName: kSysServiceCallName,
          args: const <String, dynamic>{
            'service': 'kanban',
            'command': 'card_creat',
          },
          jjContext: JjTxContext(),
          serviceId: 'kanban',
          serviceCommand: 'card_creat',
        ),
        const SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'SERVICE_COMMAND_NOT_AVAILABLE',
            message: 'Command not available',
          ),
        ),
      );
      expect(cmdTypo, isNotNull);
      expect(cmdTypo!.hint, contains('card_create'));
      expect(cmdTypo.hint, contains('sys_service_describe'));

      final hiddenProbe = suggester.suggest(
        SyscallHookContext(
          pid: 1,
          ring: ProtectionRing.ring2,
          sessionId: 's1',
          syscallName: kSysServiceCallName,
          args: const <String, dynamic>{
            'service': 'kanban',
            'command': 'secret_internal_cm',
          },
          jjContext: JjTxContext(),
          serviceId: 'kanban',
          serviceCommand: 'secret_internal_cm',
        ),
        const SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'SERVICE_COMMAND_NOT_AVAILABLE',
            message: 'Command not available',
          ),
        ),
      );
      expect(hiddenProbe, isNotNull);
      expect(hiddenProbe!.hint, isNot(contains('secret_internal_cmd')));
    });

    test('SyscallGate integration: enriches Stage 1 EINVAL for core syscall, unknown syscall, and sys_service_call while staying silent on EPERM/EACCES', () async {
      final service = ToolAssistSystemService(
        manifestSnapshotProvider: () => snapshots,
      );
      final contribution = service.contributeToSession(
        ServiceSessionCompilationContext(
          roots: ExecutionRoots(
            targetWorkspaceDir: Directory.current.path,
            isTargetDerivedFromAgentHome: false,
          ),
          stage: 3,
          isGroupChatSession: false,
          isConsultSession: false,
        ),
      );

      final processTable = KernelProcessTable();
      const capWithReadWrite = CapHandle('cap_rw');
      const capServiceKanban = CapHandle('cap_svc_kanban');
      const capReadOnly = CapHandle('cap_ro');
      final pcb = ProcessControlBlock(
        pid: processTable.allocateNextPid(),
        name: 'lead',
        ring: ProtectionRing.ring2,
        cspace: CapabilityTable(
          initialEntries: <CapabilityEntry>[
            CapabilityEntry(
              handle: capWithReadWrite,
              resourceScope: '/workspace',
              rights: const <CapRight>{
                CapRight.read,
                CapRight.writeCow,
                CapRight.requestApproval,
              },
            ),
            CapabilityEntry(
              handle: capServiceKanban,
              resourceScope: 'svc:kanban',
              rights: const <CapRight>{CapRight.read, CapRight.writeCow},
            ),
            CapabilityEntry(
              handle: capReadOnly,
              resourceScope: '/workspace',
              rights: const <CapRight>{CapRight.read},
            ),
          ],
        ),
        quota: ResourceQuota.stage1Default,
        namespace: VfsNamespace(workspaceHostRoot: Directory.current.path),
        memory: VirtualContextMemory(
          sessionId: 'sess-einval',
          systemInstruction: PinnedSystemInstruction(
            instruction: 'sys',
            tools: const <SyscallToolSchema>[],
          ),
        ),
      );
      processTable.registerProcess(pcb);

      final resolver = _StubServiceResolver(<String, ResolvedServiceCommand>{
        'kanban.card_create': ResolvedServiceCommand(
          serviceId: 'kanban',
          command: 'card_create',
          requiredRight: CapRight.writeCow,
          kind: 'other',
          validateArgs: (args) {
            final title = args['title'];
            if (title is! String || title.trim().isEmpty) {
              return const SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'MISSING_TITLE',
                message: 'Field "title" is required.',
                recoverable: true,
              );
            }
            return null;
          },
          handler: (_) async =>
              const SyscallResult<Map<String, dynamic>>.success(
                <String, dynamic>{},
              ),
        ),
      });

      final gate = SyscallGate(
        processTable: processTable,
        approvalGate: ApprovalGate(
          handler: PolicyApprovalHandler.alwaysReject(),
        ),
        ioCapper: IoPayloadCapper(),
        auditLogger: AuditLogger(
          workspaceHostRoot: Directory.current.path,
          sessionId: 'sess-einval',
          sink: const NoopAuditLogSink(),
        ),
        serviceCommandResolver: resolver,
        hooks: <SyscallHook>[
          ServiceAttributedSyscallHook(
            serviceId: 'tool_assist',
            delegate: contribution.extraSyscallHooks.single,
          ),
        ],
      );

      gate.registerSyscall(
        SyscallDefinition(
          name: 'sys_edit_block',
          requiredRight: CapRight.writeCow,
          kind: 'edit',
          validateArgs: (args) {
            if (args['path'] is! String ||
                args['oldBlock'] is! String ||
                args['newBlock'] is! String) {
              return const SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_EDIT_ARGS',
                message: 'path, oldBlock, and newBlock are required.',
                recoverable: true,
              );
            }
            return null;
          },
          evaluatePolicy: (_, _) async => RingDecision.askUser,
          handler: (_) async =>
              const SyscallResult<Map<String, dynamic>>.success(
                <String, dynamic>{},
              ),
        ),
      );
      gate.registerSyscall(
        SyscallDefinition(
          name: kSysServiceCallName,
          requiredRight: CapRight.read,
          kind: 'other',
          handler: (_) async =>
              const SyscallResult<Map<String, dynamic>>.success(
                <String, dynamic>{},
              ),
        ),
      );

      // 1. Core syscall Stage 1 EINVAL -> enriched with required fields, TCB fields preserved
      final coreEinval = await gate.invoke(
        SyscallContext(
          pid: pcb.pid,
          capHandle: capWithReadWrite,
          sessionId: 'sess-einval',
        ),
        SyscallRequest(
          name: 'sys_edit_block',
          args: const <String, dynamic>{'path': '/workspace/a.dart'},
        ),
      );
      expect(coreEinval.ok, isFalse);
      expect(coreEinval.error!.code, equals(SyscallErrorCode.einval));
      expect(coreEinval.error!.reason, equals('INVALID_EDIT_ARGS'));
      expect(
        coreEinval.error!.message,
        equals('path, oldBlock, and newBlock are required.'),
      );
      expect(coreEinval.error!.recoverable, isTrue);
      expect(coreEinval.error!.hint, contains('oldBlock'));
      expect(coreEinval.error!.hint, contains('newBlock'));

      // 2. Unknown core syscall typo -> suggests sys_edit_block
      final unknownCore = await gate.invoke(
        SyscallContext(
          pid: pcb.pid,
          capHandle: capWithReadWrite,
          sessionId: 'sess-einval',
        ),
        SyscallRequest(name: 'sys_edit_blok'),
      );
      expect(unknownCore.ok, isFalse);
      expect(unknownCore.error!.code, equals(SyscallErrorCode.einval));
      expect(unknownCore.error!.reason, equals('UNKNOWN_SYSCALL'));
      expect(unknownCore.error!.hint, contains('sys_edit_block'));

      // 3. sys_service_call inner Stage 1 EINVAL -> enriched with example & required field
      final svcEinval = await gate.invoke(
        SyscallContext(
          pid: pcb.pid,
          capHandle: capServiceKanban,
          sessionId: 'sess-einval',
        ),
        SyscallRequest(
          name: kSysServiceCallName,
          args: const <String, dynamic>{
            'service': 'kanban',
            'command': 'card_create',
            'args': <String, dynamic>{},
          },
        ),
      );
      expect(svcEinval.ok, isFalse);
      expect(svcEinval.error!.code, equals(SyscallErrorCode.einval));
      expect(svcEinval.error!.reason, equals('MISSING_TITLE'));
      expect(svcEinval.error!.hint, contains('title'));
      expect(svcEinval.error!.hint, contains('Fix bug'));

      // 4. Stage 2 capability denial (EPERM) -> NO intervention
      final epermRes = await gate.invoke(
        SyscallContext(
          pid: pcb.pid,
          capHandle: capReadOnly,
          sessionId: 'sess-einval',
        ),
        SyscallRequest(
          name: 'sys_edit_block',
          args: const <String, dynamic>{
            'path': '/workspace/a.dart',
            'oldBlock': 'a',
            'newBlock': 'b',
          },
        ),
      );
      expect(epermRes.ok, isFalse);
      expect(epermRes.error!.code, equals(SyscallErrorCode.eperm));
      expect(epermRes.error!.hint, isNull);
      expect(
        epermRes.error!.details?.containsKey('toolAssist') ?? false,
        isFalse,
      );

      // 5. Stage 4 user rejection (EACCES) -> NO intervention
      final eaccesRes = await gate.invoke(
        SyscallContext(
          pid: pcb.pid,
          capHandle: capWithReadWrite,
          sessionId: 'sess-einval',
        ),
        SyscallRequest(
          name: 'sys_edit_block',
          args: const <String, dynamic>{
            'path': '/workspace/a.dart',
            'oldBlock': 'a',
            'newBlock': 'b',
          },
        ),
      );
      expect(eaccesRes.ok, isFalse);
      expect(eaccesRes.error!.code, equals(SyscallErrorCode.eacces));
      expect(eaccesRes.error!.reason, equals('DENIED_BY_USER'));
      expect(
        eaccesRes.error!.hint ?? '',
        isNot(contains('Invalid arguments')),
      );
      expect(
        eaccesRes.error!.details?.containsKey('toolAssist') ?? false,
        isFalse,
      );
    });
  });
}
