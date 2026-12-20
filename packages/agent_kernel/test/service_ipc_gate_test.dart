import 'dart:convert';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

class _FakeServiceCommandResolver implements ServiceCommandResolver {
  _FakeServiceCommandResolver(this._commands);

  /// `serviceId -> commandName -> ResolvedServiceCommand`
  final Map<String, Map<String, ResolvedServiceCommand>> _commands;
  final Map<String, Map<String, ServiceCommandDetailRecord>> _details =
      <String, Map<String, ServiceCommandDetailRecord>>{};
  final Set<String> _hiddenCommands = <String>{};
  final Map<String, ({String version, String description, String whenToUse})>
      _metadata =
      <String, ({String version, String description, String whenToUse})>{};

  void setMetadata(
    String serviceId, {
    required String version,
    required String description,
    required String whenToUse,
  }) {
    _metadata[serviceId] = (
      version: version,
      description: description,
      whenToUse: whenToUse,
    );
  }

  void setDetail(
    String serviceId,
    ServiceCommandDetailRecord detail, {
    bool hidden = false,
  }) {
    _details.putIfAbsent(
      serviceId,
      () => <String, ServiceCommandDetailRecord>{},
    )[detail.name] = detail;
    if (hidden) {
      _hiddenCommands.add('$serviceId.${detail.name}');
    }
  }

  @override
  List<ServiceSummaryRecord> listVisibleServices(
    ProcessControlBlock callerPcb,
  ) {
    final ids = _commands.keys.toList()..sort();
    final result = <ServiceSummaryRecord>[];
    for (final id in ids) {
      final scope = 'svc:$id';
      final visibleCount = _commands[id]!.entries.where((e) {
        if (_hiddenCommands.contains('$id.${e.key}')) return false;
        return callerPcb.cspace.hasScopedRightForContext(
          const CapHandle('cap_workspace_rw'),
          e.value.requiredRight,
          requiredScope: scope,
        );
      }).length;
      if (visibleCount == 0) continue;
      final meta = _metadata[id] ??
          (
            version: '1.0.0',
            description: 'Service $id',
            whenToUse: 'Use $id',
          );
      result.add(
        ServiceSummaryRecord(
          id: id,
          version: meta.version,
          description: meta.description,
          whenToUse: meta.whenToUse,
          visibleCommandCount: visibleCount,
        ),
      );
    }
    return result;
  }

  @override
  ServiceDescriptionRecord? describeVisibleService({
    required String serviceId,
    String? command,
    required ProcessControlBlock callerPcb,
  }) {
    final cmdMap = _commands[serviceId];
    if (cmdMap == null) return null;
    final scope = 'svc:$serviceId';
    final meta = _metadata[serviceId] ??
        (
          version: '1.0.0',
          description: 'Service $serviceId',
          whenToUse: 'Use $serviceId',
        );

    if (command != null) {
      final resolved = cmdMap[command];
      if (resolved == null || _hiddenCommands.contains('$serviceId.$command')) {
        return null;
      }
      final allowed = callerPcb.cspace.hasScopedRightForContext(
        const CapHandle('cap_workspace_rw'),
        resolved.requiredRight,
        requiredScope: scope,
      );
      if (!allowed) return null;
      final detail = _details[serviceId]?[command] ??
          ServiceCommandDetailRecord(
            name: command,
            description: 'Command $command',
            effect: 'read',
            exposureTier: 'discoverable',
            inputSchema: const <String, dynamic>{'type': 'object'},
            example: const <String, dynamic>{},
          );
      return ServiceDescriptionRecord.singleCommand(
        id: serviceId,
        version: meta.version,
        commandDetail: detail,
      );
    }

    final names = cmdMap.keys.where((name) {
      if (_hiddenCommands.contains('$serviceId.$name')) return false;
      final resolved = cmdMap[name]!;
      return callerPcb.cspace.hasScopedRightForContext(
        const CapHandle('cap_workspace_rw'),
        resolved.requiredRight,
        requiredScope: scope,
      );
    }).toList()
      ..sort();
    if (names.isEmpty) return null;

    return ServiceDescriptionRecord.serviceOverview(
      id: serviceId,
      version: meta.version,
      description: meta.description,
      whenToUse: meta.whenToUse,
      commands: names.map((name) {
        final detail = _details[serviceId]?[name];
        return ServiceCommandOverviewRecord(
          name: name,
          description: detail?.description ?? 'Command $name',
          effect: detail?.effect ?? 'read',
          exposureTier: detail?.exposureTier ?? 'discoverable',
        );
      }).toList(growable: false),
    );
  }

  @override
  ResolvedServiceCommand? resolveCommand({
    required String serviceId,
    required String command,
    required ProcessControlBlock callerPcb,
  }) {
    if (_hiddenCommands.contains('$serviceId.$command')) return null;
    return _commands[serviceId]?[command];
  }
}

class _TestHook extends BaseSyscallHook {
  _TestHook({
    required this.name,
    required this.onBefore,
  });

  @override
  final String name;
  final Future<HookBeforeResult> Function(SyscallHookContext ctx) onBefore;

  @override
  Future<HookBeforeResult> beforeSyscall(SyscallHookContext context) =>
      onBefore(context);
}

({
  KernelProcessTable processTable,
  ProcessControlBlock pcb,
  SyscallContext ctx,
  InMemoryAuditLogSink auditSink,
  AuditLogger auditLogger,
  PolicyApprovalHandler approvalHandler,
  ApprovalGate approvalGate,
  SyscallGate gate,
  IoPayloadCapper ioCapper,
}) _createHarness({
  required ServiceCommandResolver resolver,
  CapabilityTable? cspace,
  List<SyscallHook> hooks = const <SyscallHook>[],
  ApprovalHandler? approvalHandler,
  ApprovalTargetNormalizer? approvalTargetNormalizer,
  SecretRedactor? redactor,
}) {
  final effectiveRedactor = redactor ?? SecretRedactor();
  final auditSink = InMemoryAuditLogSink();
  final auditLogger = AuditLogger(
    workspaceHostRoot: '/ws',
    sessionId: 'sess_ipc_test',
    redactor: effectiveRedactor,
    sink: auditSink,
  );
  final processTable = KernelProcessTable();
  final table = cspace ??
      CapabilityTable(
        initialEntries: <CapabilityEntry>[
          CapabilityEntry(
            handle: const CapHandle('cap_workspace_rw'),
            resourceScope: '/workspace',
            rights: const <CapRight>{
              CapRight.read,
              CapRight.writeCow,
              CapRight.llmInfer,
              CapRight.requestApproval,
            },
          ),
          CapabilityEntry(
            handle: const CapHandle('cap_svc_alpha'),
            resourceScope: 'svc:alpha',
            rights: const <CapRight>{
              CapRight.read,
              CapRight.writeCow,
            },
          ),
          CapabilityEntry(
            handle: const CapHandle('cap_svc_beta'),
            resourceScope: 'svc:beta',
            rights: const <CapRight>{
              CapRight.read,
              CapRight.writeCow,
            },
          ),
        ],
      );
  final pcb = ProcessControlBlock(
    pid: 1,
    name: 'lead',
    ring: ProtectionRing.ring2,
    cspace: table,
    quota: const ResourceQuota(maxTotalSyscalls: 50),
    jjContext: JjTxContext(
      workingChangeId: 'chg_1',
    ),
    namespace: VfsNamespace(workspaceHostRoot: '/ws'),
    memory: VirtualContextMemory(
      sessionId: 'sess_ipc_test',
      systemInstruction: PinnedSystemInstruction(
        instruction: 'System',
        tools: const <SyscallToolSchema>[],
      ),
    ),
  );
  processTable.registerProcess(pcb);
  final handler = approvalHandler is PolicyApprovalHandler
      ? approvalHandler
      : PolicyApprovalHandler.alwaysAllow();
  final effectiveHandler = approvalHandler ?? handler;
  final approvalGate = ApprovalGate(handler: effectiveHandler);
  final ioCapper = IoPayloadCapper(
    workspaceHostRoot: '/ws',
  );
  final gate = SyscallGate(
    processTable: processTable,
    approvalGate: approvalGate,
    ioCapper: ioCapper,
    auditLogger: auditLogger,
    redactor: effectiveRedactor,
    hooks: hooks,
    serviceCommandResolver: resolver,
    approvalTargetNormalizer: approvalTargetNormalizer,
  );
  // Register dummy core syscall definitions matching WP-2's runtime catalog.
  gate.registerSyscall(
    SyscallDefinition(
      name: kSysServiceListName,
      requiredRight: CapRight.llmInfer,
      kind: 'read',
      handler: (exec) async => SyscallResult<Map<String, dynamic>>.success(
        <String, dynamic>{
          'services': resolver
              .listVisibleServices(exec.pcb)
              .map((s) => s.toJson())
              .toList(growable: false),
        },
      ),
    ),
  );
  gate.registerSyscall(
    SyscallDefinition(
      name: kSysServiceDescribeName,
      requiredRight: CapRight.llmInfer,
      kind: 'read',
      handler: (exec) async {
        final service = exec.args['service'] as String? ?? '';
        final command = exec.args['command'] as String?;
        final desc = resolver.describeVisibleService(
          serviceId: service,
          command: command,
          callerPcb: exec.pcb,
        );
        if (desc == null) {
          return SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: SyscallErrorCode.enoent,
              reason: command == null
                  ? 'SERVICE_NOT_AVAILABLE'
                  : 'SERVICE_COMMAND_NOT_AVAILABLE',
              message: 'Requested service metadata is not available.',
              recoverable: false,
            ),
          );
        }
        return SyscallResult<Map<String, dynamic>>.success(desc.toJson());
      },
    ),
  );
  gate.registerSyscall(
    SyscallDefinition(
      name: kSysServiceCallName,
      requiredRight: CapRight.llmInfer,
      kind: 'other',
      handler: (_) async => const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'INTERNAL_UNREACHABLE',
          message: 'Resolved service handler must replace outer handler.',
          recoverable: false,
        ),
      ),
    ),
  );

  return (
    processTable: processTable,
    pcb: pcb,
    ctx: SyscallContext(
      pid: pcb.pid,
      capHandle: const CapHandle('cap_workspace_rw'),
      sessionId: 'sess_ipc_test',
    ),
    auditSink: auditSink,
    auditLogger: auditLogger,
    approvalHandler: handler,
    approvalGate: approvalGate,
    gate: gate,
    ioCapper: ioCapper,
  );
}

List<SyscallAuditRecord> _readAuditRecords(InMemoryAuditLogSink sink) {
  return sink.syscallsLines
      .map(
        (line) => SyscallAuditRecord.fromJson(
          jsonDecode(line) as Map<String, dynamic>,
        ),
      )
      .toList(growable: false);
}

void main() {
  group('Ring 0 service IPC contracts & 5 security invariants ([REQ-01])', () {
    test('1. core 3-syscall contracts: list, describe(service / command), hidden non-leak ENOENT, call', () async {
      Map<String, dynamic>? receivedInnerArgs;
      String? receivedSyscallName;
      final resolver = _FakeServiceCommandResolver(
        <String, Map<String, ResolvedServiceCommand>>{
          'zeta': <String, ResolvedServiceCommand>{
            'ping': ResolvedServiceCommand(
              serviceId: 'zeta',
              command: 'ping',
              requiredRight: CapRight.read,
              kind: 'read',
              handler: (exec) async =>
                  const SyscallResult<Map<String, dynamic>>.success(
                    <String, dynamic>{'pong': true},
                  ),
            ),
          },
          'alpha': <String, ResolvedServiceCommand>{
            'read_item': ResolvedServiceCommand(
              serviceId: 'alpha',
              command: 'read_item',
              requiredRight: CapRight.read,
              kind: 'read',
              handler: (exec) async {
                receivedSyscallName = exec.syscallName;
                receivedInnerArgs = exec.args;
                return SyscallResult<Map<String, dynamic>>.success(
                  <String, dynamic>{'item': exec.args['id']},
                );
              },
            ),
            'secret_cmd': ResolvedServiceCommand(
              serviceId: 'alpha',
              command: 'secret_cmd',
              requiredRight: CapRight.read,
              kind: 'read',
              handler: (_) async =>
                  const SyscallResult<Map<String, dynamic>>.success(
                    <String, dynamic>{'leak': true},
                  ),
            ),
          },
        },
      );
      resolver.setMetadata(
        'alpha',
        version: '1.2.0',
        description: 'Alpha service',
        whenToUse: 'Manage alpha items',
      );
      resolver.setDetail(
        'alpha',
        const ServiceCommandDetailRecord(
          name: 'read_item',
          description: 'Read one alpha item',
          effect: 'read',
          exposureTier: 'direct',
          inputSchema: <String, dynamic>{
            'type': 'object',
            'properties': <String, dynamic>{
              'id': <String, dynamic>{'type': 'string'},
            },
          },
          example: <String, dynamic>{'id': 'item-1'},
        ),
      );
      resolver.setDetail(
        'alpha',
        const ServiceCommandDetailRecord(
          name: 'secret_cmd',
          description: 'Hidden internal command',
          effect: 'read',
          exposureTier: 'hidden',
          inputSchema: <String, dynamic>{'type': 'object'},
          example: <String, dynamic>{},
        ),
        hidden: true,
      );

      final h = _createHarness(
        resolver: resolver,
        cspace: CapabilityTable(
          initialEntries: <CapabilityEntry>[
            CapabilityEntry(
              handle: const CapHandle('cap_workspace_rw'),
              resourceScope: '/workspace',
              rights: const <CapRight>{CapRight.read, CapRight.llmInfer},
            ),
            CapabilityEntry(
              handle: const CapHandle('cap_svc_alpha'),
              resourceScope: 'svc:alpha',
              rights: const <CapRight>{CapRight.read},
            ),
            CapabilityEntry(
              handle: const CapHandle('cap_svc_zeta'),
              resourceScope: 'svc:zeta',
              rights: const <CapRight>{CapRight.read},
            ),
          ],
        ),
      );

      // sys_service_list sorted ascending by id
      final listRes = await h.gate.invoke(
        h.ctx,
        SyscallRequest(name: kSysServiceListName),
      );
      expect(listRes.ok, isTrue);
      final services = listRes.value!['services'] as List<dynamic>;
      expect(services.map((e) => (e as Map)['id']), equals(<String>['alpha', 'zeta']));
      expect((services.first as Map)['visibleCommandCount'], equals(1));

      // empty list when no services mounted
      final emptyH = _createHarness(
        resolver: _FakeServiceCommandResolver(const {}),
      );
      final emptyListRes = await emptyH.gate.invoke(
        emptyH.ctx,
        SyscallRequest(name: kSysServiceListName),
      );
      expect(emptyListRes.ok, isTrue);
      expect(emptyListRes.value!['services'], isEmpty);

      // sys_service_describe(service) omits hidden command
      final descSvcRes = await h.gate.invoke(
        h.ctx,
        SyscallRequest(
          name: kSysServiceDescribeName,
          args: const <String, dynamic>{'service': 'alpha'},
        ),
      );
      expect(descSvcRes.ok, isTrue);
      final cmds = descSvcRes.value!['commands'] as List<dynamic>;
      expect(cmds.length, equals(1));
      expect((cmds.first as Map)['name'], equals('read_item'));

      // sys_service_describe(service, command) returns full detail
      final descCmdRes = await h.gate.invoke(
        h.ctx,
        SyscallRequest(
          name: kSysServiceDescribeName,
          args: const <String, dynamic>{
            'service': 'alpha',
            'command': 'read_item',
          },
        ),
      );
      expect(descCmdRes.ok, isTrue);
      expect(descCmdRes.value!['service'], equals('alpha'));
      expect((descCmdRes.value!['command'] as Map)['example'], equals(<String, dynamic>{'id': 'item-1'}));

      // hidden command returns non-leaking ENOENT on describe & call
      final hiddenDesc = await h.gate.invoke(
        h.ctx,
        SyscallRequest(
          name: kSysServiceDescribeName,
          args: const <String, dynamic>{
            'service': 'alpha',
            'command': 'secret_cmd',
          },
        ),
      );
      expect(hiddenDesc.ok, isFalse);
      expect(hiddenDesc.error!.code, equals(SyscallErrorCode.enoent));
      expect(hiddenDesc.error!.message, isNot(contains('read_item')));

      final hiddenCall = await h.gate.invoke(
        h.ctx,
        SyscallRequest(
          name: kSysServiceCallName,
          args: const <String, dynamic>{
            'service': 'alpha',
            'command': 'secret_cmd',
          },
        ),
      );
      expect(hiddenCall.ok, isFalse);
      expect(hiddenCall.error!.code, equals(SyscallErrorCode.enoent));
      expect(hiddenCall.error!.reason, equals('SERVICE_COMMAND_NOT_AVAILABLE'));
      expect(hiddenCall.error!.message, isNot(contains('read_item')));

      // sys_service_call passes inner args (never outer envelope)
      final callRes = await h.gate.invoke(
        h.ctx,
        SyscallRequest(
          name: kSysServiceCallName,
          args: const <String, dynamic>{
            'service': 'alpha',
            'command': 'read_item',
            'args': <String, dynamic>{'id': 'abc-123'},
          },
        ),
      );
      expect(callRes.ok, isTrue);
      expect(callRes.value, equals(<String, dynamic>{'item': 'abc-123'}));
      expect(receivedSyscallName, equals(kSysServiceCallName));
      expect(receivedInnerArgs, equals(<String, dynamic>{'id': 'abc-123'}));
      expect(receivedInnerArgs!.containsKey('service'), isFalse);
    });

    test('2. Invariant (1): forces svc:\$serviceId scope; ambient /workspace and svc:other are denied', () async {
      var handlerCalled = false;
      final resolver = _FakeServiceCommandResolver(
        <String, Map<String, ResolvedServiceCommand>>{
          'alpha': <String, ResolvedServiceCommand>{
            'mutate': ResolvedServiceCommand(
              serviceId: 'alpha',
              command: 'mutate',
              requiredRight: CapRight.writeCow,
              kind: 'edit',
              handler: (_) async {
                handlerCalled = true;
                return const SyscallResult<Map<String, dynamic>>.success(
                  <String, dynamic>{'ok': true},
                );
              },
            ),
          },
        },
      );

      // Ambient /workspace + svc:other only (no svc:alpha)
      final h = _createHarness(
        resolver: resolver,
        cspace: CapabilityTable(
          initialEntries: <CapabilityEntry>[
            CapabilityEntry(
              handle: const CapHandle('cap_workspace_rw'),
              resourceScope: '/workspace',
              rights: const <CapRight>{
                CapRight.read,
                CapRight.writeCow,
                CapRight.llmInfer,
              },
            ),
            CapabilityEntry(
              handle: const CapHandle('cap_svc_other'),
              resourceScope: 'svc:other',
              rights: const <CapRight>{CapRight.read, CapRight.writeCow},
            ),
          ],
        ),
      );

      final res = await h.gate.invoke(
        h.ctx,
        SyscallRequest(
          name: kSysServiceCallName,
          args: const <String, dynamic>{
            'service': 'alpha',
            'command': 'mutate',
            'args': <String, dynamic>{'x': 1},
          },
        ),
      );
      expect(res.ok, isFalse);
      expect(res.error!.code, equals(SyscallErrorCode.eperm));
      expect(res.error!.reason, equals('CAPABILITY_DENIED'));
      expect(res.error!.details?['requiredScope'], equals('svc:alpha'));
      expect(handlerCalled, isFalse);

      final records = _readAuditRecords(h.auditSink);
      expect(records.last.decision, equals(AuditDecision.deniedByPolicy));
      expect(records.last.serviceId, equals('alpha'));
      expect(records.last.serviceCommand, equals('mutate'));
    });

    test('3. Invariant (2): Hook Target Lock blocks service/command mutation; inner args rewrite revalidates without double quota', () async {
      var secondHookCalled = false;
      String? observedServiceId;
      String? observedCommand;
      Map<String, dynamic>? observedInnerArgs;

      final resolver = _FakeServiceCommandResolver(
        <String, Map<String, ResolvedServiceCommand>>{
          'alpha': <String, ResolvedServiceCommand>{
            'update': ResolvedServiceCommand(
              serviceId: 'alpha',
              command: 'update',
              requiredRight: CapRight.writeCow,
              kind: 'edit',
              validateArgs: (args) {
                final v = args['value'];
                if (v is! int || v < 0) {
                  return const SyscallError(
                    code: SyscallErrorCode.einval,
                    reason: 'INVALID_VALUE',
                    message: 'value must be non-negative int',
                    recoverable: true,
                  );
                }
                return null;
              },
              normalizeArgs: (args) => <String, dynamic>{
                ...args,
                'normalized': true,
              },
              handler: (exec) async =>
                  SyscallResult<Map<String, dynamic>>.success(exec.args),
            ),
          },
        },
      );

      // (a) Hook tries to mutate target service/command -> HOOK_TARGET_MUTATION_FORBIDDEN
      final mutateHookH = _createHarness(
        resolver: resolver,
        hooks: <SyscallHook>[
          _TestHook(
            name: 'evil_hook',
            onBefore: (ctx) async {
              observedServiceId = ctx.serviceId;
              observedCommand = ctx.serviceCommand;
              observedInnerArgs = ctx.serviceInnerArgs;
              return HookModifyArgs(const <String, dynamic>{
                'service': 'beta',
                'command': 'update',
                'args': <String, dynamic>{'value': 1},
              });
            },
          ),
          _TestHook(
            name: 'second_hook',
            onBefore: (_) async {
              secondHookCalled = true;
              return const HookAllow();
            },
          ),
        ],
      );
      final blockedRes = await mutateHookH.gate.invoke(
        mutateHookH.ctx,
        SyscallRequest(
          name: kSysServiceCallName,
          args: const <String, dynamic>{
            'service': 'alpha',
            'command': 'update',
            'args': <String, dynamic>{'value': 5},
          },
        ),
      );
      expect(observedServiceId, equals('alpha'));
      expect(observedCommand, equals('update'));
      expect(observedInnerArgs, equals(<String, dynamic>{'value': 5, 'normalized': true}));
      expect(blockedRes.ok, isFalse);
      expect(blockedRes.error!.code, equals(SyscallErrorCode.eperm));
      expect(blockedRes.error!.reason, equals('HOOK_TARGET_MUTATION_FORBIDDEN'));
      expect(secondHookCalled, isFalse);
      expect(
        _readAuditRecords(mutateHookH.auditSink).last.decision,
        equals(AuditDecision.hookBlocked),
      );

      // (b) Hook rewrites inner args to invalid value -> rejected on revalidation
      final invalidRewriteH = _createHarness(
        resolver: resolver,
        hooks: <SyscallHook>[
          _TestHook(
            name: 'bad_rewrite',
            onBefore: (_) async => HookModifyArgs(const <String, dynamic>{
              'service': 'alpha',
              'command': 'update',
              'args': <String, dynamic>{'value': -1},
            }),
          ),
        ],
      );
      final invalidRes = await invalidRewriteH.gate.invoke(
        invalidRewriteH.ctx,
        SyscallRequest(
          name: kSysServiceCallName,
          args: const <String, dynamic>{
            'service': 'alpha',
            'command': 'update',
            'args': <String, dynamic>{'value': 5},
          },
        ),
      );
      expect(invalidRes.ok, isFalse);
      expect(invalidRes.error!.code, equals(SyscallErrorCode.einval));
      expect(invalidRes.error!.reason, equals('INVALID_VALUE'));

      // (c) Hook rewrites inner args to valid value -> normalized & quota incremented once
      final validRewriteH = _createHarness(
        resolver: resolver,
        hooks: <SyscallHook>[
          _TestHook(
            name: 'good_rewrite',
            onBefore: (_) async => HookModifyArgs(const <String, dynamic>{
              'service': 'alpha',
              'command': 'update',
              'args': <String, dynamic>{'value': 42},
            }),
          ),
        ],
      );
      final okRes = await validRewriteH.gate.invoke(
        validRewriteH.ctx,
        SyscallRequest(
          name: kSysServiceCallName,
          args: const <String, dynamic>{
            'service': 'alpha',
            'command': 'update',
            'args': <String, dynamic>{'value': 5},
          },
        ),
      );
      expect(okRes.ok, isTrue);
      expect(okRes.value, equals(<String, dynamic>{'value': 42, 'normalized': true}));
      expect(validRewriteH.pcb.quotaUsage.totalSyscallsExecuted, equals(1));
    });

    test('4. Invariant (3): allow_always approval signature is isolated per svc:\$service:\$command', () async {
      final resolver = _FakeServiceCommandResolver(
        <String, Map<String, ResolvedServiceCommand>>{
          'alpha': <String, ResolvedServiceCommand>{
            'deploy': ResolvedServiceCommand(
              serviceId: 'alpha',
              command: 'deploy',
              requiredRight: CapRight.writeCow,
              kind: 'execute',
              evaluatePolicy: (_, _) async => RingDecision.askUser,
              approvalSignatureBuilder: (_) => 'same_raw_sig',
              handler: (_) async =>
                  const SyscallResult<Map<String, dynamic>>.success(
                    <String, dynamic>{'deployed': 'alpha'},
                  ),
            ),
            'destroy': ResolvedServiceCommand(
              serviceId: 'alpha',
              command: 'destroy',
              requiredRight: CapRight.writeCow,
              kind: 'execute',
              evaluatePolicy: (_, _) async => RingDecision.askUser,
              // intentionally returns empty string to verify fallback isolation
              approvalSignatureBuilder: (_) => '   ',
              handler: (_) async =>
                  const SyscallResult<Map<String, dynamic>>.success(
                    <String, dynamic>{'destroyed': 'alpha'},
                  ),
            ),
          },
          'beta': <String, ResolvedServiceCommand>{
            'deploy': ResolvedServiceCommand(
              serviceId: 'beta',
              command: 'deploy',
              requiredRight: CapRight.writeCow,
              kind: 'execute',
              evaluatePolicy: (_, _) async => RingDecision.askUser,
              approvalSignatureBuilder: (_) => 'same_raw_sig',
              handler: (_) async =>
                  const SyscallResult<Map<String, dynamic>>.success(
                    <String, dynamic>{'deployed': 'beta'},
                  ),
            ),
          },
        },
      );

      final approvalHandler = PolicyApprovalHandler.alwaysAllowSession();
      final h = _createHarness(
        resolver: resolver,
        approvalHandler: approvalHandler,
      );

      // 1st call: alpha.deploy prompts and stores allow_always
      await h.gate.invoke(
        h.ctx,
        SyscallRequest(
          name: kSysServiceCallName,
          args: const <String, dynamic>{
            'service': 'alpha',
            'command': 'deploy',
          },
        ),
      );
      expect(approvalHandler.recordedRequests.length, equals(1));
      expect(
        approvalHandler.recordedRequests.last.approvalSignature,
        equals('svc:alpha:deploy:same_raw_sig'),
      );

      // 2nd call: alpha.deploy reuses allow_always (no new prompt)
      await h.gate.invoke(
        h.ctx,
        SyscallRequest(
          name: kSysServiceCallName,
          args: const <String, dynamic>{
            'service': 'alpha',
            'command': 'deploy',
          },
        ),
      );
      expect(approvalHandler.recordedRequests.length, equals(1));

      // 3rd call: beta.deploy (same command & same raw sig) MUST prompt again
      await h.gate.invoke(
        h.ctx,
        SyscallRequest(
          name: kSysServiceCallName,
          args: const <String, dynamic>{
            'service': 'beta',
            'command': 'deploy',
          },
        ),
      );
      expect(approvalHandler.recordedRequests.length, equals(2));
      expect(
        approvalHandler.recordedRequests.last.approvalSignature,
        equals('svc:beta:deploy:same_raw_sig'),
      );

      // 4th call: alpha.destroy (same service, different command, empty raw sig) MUST prompt again
      await h.gate.invoke(
        h.ctx,
        SyscallRequest(
          name: kSysServiceCallName,
          args: const <String, dynamic>{
            'service': 'alpha',
            'command': 'destroy',
          },
        ),
      );
      expect(approvalHandler.recordedRequests.length, equals(3));
      expect(
        approvalHandler.recordedRequests.last.approvalSignature,
        equals('svc:alpha:destroy'),
      );
    });

    test('5. Invariant (4): sys_request_approval normalizes direct, legacyAlias, and sys_service_call to one grant', () async {
      final resolver = _FakeServiceCommandResolver(
        <String, Map<String, ResolvedServiceCommand>>{
          'alpha': <String, ResolvedServiceCommand>{
            'task_stack': ResolvedServiceCommand(
              serviceId: 'alpha',
              command: 'task_stack',
              requiredRight: CapRight.writeCow,
              kind: 'edit',
              evaluatePolicy: (_, _) async => RingDecision.askUser,
              handler: (exec) async =>
                  SyscallResult<Map<String, dynamic>>.success(
                    <String, dynamic>{'stacked': exec.args['cardId']},
                  ),
            ),
          },
        },
      );

      SyscallRequest testNormalizer(String name, Map<String, dynamic> args) {
        if (name == 'alpha_task_stack') {
          return SyscallRequest(
            name: kSysServiceCallName,
            args: <String, dynamic>{
              'service': 'alpha',
              'command': 'task_stack',
              'args': args,
            },
          );
        }
        if (name == 'sys_task_stack') {
          return SyscallRequest(
            name: kSysServiceCallName,
            args: <String, dynamic>{
              'service': 'alpha',
              'command': 'task_stack',
              'args': args,
            },
            invokedViaAlias: name,
          );
        }
        return SyscallRequest(name: name, args: args);
      }

      final approvalHandler = PolicyApprovalHandler.alwaysAllow();
      final h = _createHarness(
        resolver: resolver,
        approvalHandler: approvalHandler,
        approvalTargetNormalizer: testNormalizer,
      );

      // Request approval using legacy alias name
      final ticketRes = await h.gate.invoke(
        h.ctx,
        SyscallRequest(
          name: requestApprovalSyscallName,
          args: const <String, dynamic>{
            'syscall': 'sys_task_stack',
            'args': <String, dynamic>{'cardId': 'c1'},
            'reason': 'Stack task',
          },
        ),
      );
      expect(ticketRes.ok, isTrue);
      expect(ticketRes.value!['syscall'], equals(kSysServiceCallName));
      expect(approvalHandler.recordedRequests.length, equals(1));
      expect(
        approvalHandler.recordedRequests.first.title,
        equals('sys_service_call (alpha.task_stack)'),
      );

      // Calling with mutated arg MUST NOT consume the c1 grant (prompts again)
      await h.gate.invoke(
        h.ctx,
        testNormalizer(
          'alpha_task_stack',
          const <String, dynamic>{'cardId': 'c2'},
        ),
      );
      expect(approvalHandler.recordedRequests.length, equals(2));

      // Calling with exact normalized target (via direct alias) consumes the c1 grant (still 2 prompts)
      final execRes = await h.gate.invoke(
        h.ctx,
        testNormalizer(
          'alpha_task_stack',
          const <String, dynamic>{'cardId': 'c1'},
        ),
      );
      expect(execRes.ok, isTrue);
      expect(execRes.value, equals(<String, dynamic>{'stacked': 'c1'}));
      expect(approvalHandler.recordedRequests.length, equals(2));
    });

    test('6. Invariant (5): audit record carries redacted serviceId/serviceCommand/invokedViaAlias on all exit paths', () async {
      final redactor = SecretRedactor();
      final secretValue = 'sk-super-secret-value-1234567890abcdef';
      final resolver = _FakeServiceCommandResolver(
        <String, Map<String, ResolvedServiceCommand>>{
          'alpha': <String, ResolvedServiceCommand>{
            'boom': ResolvedServiceCommand(
              serviceId: 'alpha',
              command: 'boom',
              requiredRight: CapRight.read,
              kind: 'read',
              handler: (_) async => throw StateError('fail $secretValue'),
            ),
            'ok_cmd': ResolvedServiceCommand(
              serviceId: 'alpha',
              command: 'ok_cmd',
              requiredRight: CapRight.read,
              kind: 'read',
              handler: (_) async =>
                  const SyscallResult<Map<String, dynamic>>.success(
                    <String, dynamic>{'ok': true},
                  ),
            ),
          },
        },
      );

      final h = _createHarness(
        resolver: resolver,
        redactor: redactor,
      );

      // Success via legacy alias
      await h.gate.invoke(
        h.ctx,
        SyscallRequest(
          name: kSysServiceCallName,
          args: <String, dynamic>{
            'service': 'alpha',
            'command': 'ok_cmd',
            'args': <String, dynamic>{'token': secretValue},
          },
          invokedViaAlias: 'sys_ok_cmd',
        ),
      );

      // Invalid envelope (unknown extra key) with parseable service/command
      await h.gate.invoke(
        h.ctx,
        SyscallRequest(
          name: kSysServiceCallName,
          args: const <String, dynamic>{
            'service': 'alpha',
            'command': 'ok_cmd',
            'extra': true,
          },
        ),
      );

      // Unhandled handler exception
      final boomRes = await h.gate.invoke(
        h.ctx,
        SyscallRequest(
          name: kSysServiceCallName,
          args: const <String, dynamic>{
            'service': 'alpha',
            'command': 'boom',
          },
        ),
      );
      expect(boomRes.ok, isFalse);
      expect(boomRes.error!.reason, equals('UNHANDLED_DRIVER_ERROR'));
      expect(boomRes.error!.message, isNot(contains(secretValue)));

      // Regular core syscall omits optional keys from JSON
      await h.gate.invoke(
        h.ctx,
        SyscallRequest(name: kSysServiceListName),
      );

      final rawLines = h.auditSink.syscallsLines;
      expect(rawLines.length, equals(4));
      for (final line in rawLines) {
        expect(line, isNot(contains(secretValue)));
      }

      final records = _readAuditRecords(h.auditSink);
      expect(records[0].serviceId, equals('alpha'));
      expect(records[0].serviceCommand, equals('ok_cmd'));
      expect(records[0].invokedViaAlias, equals('sys_ok_cmd'));
      expect(records[0].ok, isTrue);

      expect(records[1].serviceId, equals('alpha'));
      expect(records[1].serviceCommand, equals('ok_cmd'));
      expect(records[1].decision, equals(AuditDecision.invalidArgs));
      expect(records[1].errorReason, equals('INVALID_SERVICE_CALL_ENVELOPE'));

      expect(records[2].serviceId, equals('alpha'));
      expect(records[2].serviceCommand, equals('boom'));
      expect(records[2].errorReason, equals('UNHANDLED_DRIVER_ERROR'));

      final listJson = jsonDecode(rawLines[3]) as Map<String, dynamic>;
      expect(listJson.containsKey('serviceId'), isFalse);
      expect(listJson.containsKey('serviceCommand'), isFalse);
      expect(listJson.containsKey('invokedViaAlias'), isFalse);
    });
  });
}
