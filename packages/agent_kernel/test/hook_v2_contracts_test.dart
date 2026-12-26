import 'dart:convert';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

class _FnSyscallHook extends BaseSyscallHook {
  _FnSyscallHook({
    required this.hookName,
    this.onBefore,
    this.onTransformAfter,
    this.onAfter,
  });

  final String hookName;
  final Future<HookBeforeResult> Function(SyscallHookContext context)? onBefore;
  final Future<HookAfterResult> Function(
    SyscallHookContext context,
    SyscallResult<Map<String, dynamic>> result,
  )? onTransformAfter;
  final Future<void> Function(
    SyscallHookContext context,
    SyscallResult<Map<String, dynamic>> result,
  )? onAfter;

  @override
  String get name => hookName;

  @override
  Future<HookBeforeResult> beforeSyscall(SyscallHookContext context) async {
    if (onBefore != null) return onBefore!(context);
    return const HookAllow();
  }

  @override
  Future<HookAfterResult> transformAfterSyscall(
    SyscallHookContext context,
    SyscallResult<Map<String, dynamic>> result,
  ) async {
    if (onTransformAfter != null) return onTransformAfter!(context, result);
    return const HookAfterKeep();
  }

  @override
  Future<void> afterSyscall(
    SyscallHookContext context,
    SyscallResult<Map<String, dynamic>> result,
  ) async {
    if (onAfter != null) await onAfter!(context, result);
  }
}

class _FnTxHook implements TxHook {
  _FnTxHook({required this.hookName, required this.onSquash});

  final String hookName;
  final Future<HookBeforeResult> Function(SyscallHookContext context) onSquash;

  @override
  String get name => hookName;

  @override
  Future<HookBeforeResult> onTxSquash(SyscallHookContext context) =>
      onSquash(context);
}

class _DummyLlmHook extends BaseLlmHook {
  _DummyLlmHook(this.hookName);
  final String hookName;

  @override
  String get name => hookName;
}

class _CountingApprovalHandler implements ApprovalHandler {
  _CountingApprovalHandler(this._decision);

  final ApprovalDecision _decision;
  int calls = 0;

  @override
  Future<ApprovalDecision> requestApproval(
    ApprovalRequest request, {
    CancellationToken? cancelToken,
  }) async {
    calls++;
    return _decision;
  }
}

class _SimpleServiceResolver implements ServiceCommandResolver {
  _SimpleServiceResolver(this._commands);

  final Map<String, Map<String, ResolvedServiceCommand>> _commands;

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

  @override
  ResolvedServiceCommand? resolveCommand({
    required String serviceId,
    required String command,
    required ProcessControlBlock callerPcb,
  }) => _commands[serviceId]?[command];
}

({
  SyscallGate gate,
  KernelProcessTable processTable,
  ProcessControlBlock pcb,
  SyscallContext ctx,
  InMemoryAuditLogSink auditSink,
  AuditLogger auditLogger,
}) _createHarness({
  List<SyscallHook> hooks = const <SyscallHook>[],
  List<TxHook> txHooks = const <TxHook>[],
  HookErrorCallback? onHookError,
  ServiceCommandResolver? serviceCommandResolver,
  ApprovalHandler? approvalHandler,
  ResourceQuota? quota,
  Set<CapRight>? rights,
  Map<String, Set<CapRight>>? scopedRights,
}) {
  final table = KernelProcessTable();
  final entries = <CapabilityEntry>[
    CapabilityEntry(
      handle: const CapHandle('cap_root'),
      resourceScope: '/workspace',
      rights: rights ?? CapRight.values.toSet(),
    ),
    if (scopedRights != null)
      for (final entry in scopedRights.entries)
        CapabilityEntry(
          handle: CapHandle('cap_${entry.key}'),
          resourceScope: entry.key,
          rights: entry.value,
        ),
  ];
  final pcb = ProcessControlBlock(
    pid: 1,
    name: 'root_agent',
    ring: ProtectionRing.ring2,
    cspace: CapabilityTable(initialEntries: entries),
    quota: quota ?? const ResourceQuota(maxTotalSyscalls: 100),
    jjContext: JjTxContext(workingChangeId: 'chg_1', currentOpId: 'op_1'),
    namespace: VfsNamespace(workspaceHostRoot: '/ws'),
    memory: VirtualContextMemory(
      sessionId: 'sess_hook_v2',
      systemInstruction: PinnedSystemInstruction(
        instruction: 'System',
        tools: const <SyscallToolSchema>[],
      ),
    ),
  );
  table.registerProcess(pcb);
  final auditSink = InMemoryAuditLogSink();
  final auditLogger = AuditLogger(
    workspaceHostRoot: '/ws',
    sessionId: 'sess_hook_v2',
    sink: auditSink,
  );
  final approvalGate = ApprovalGate(
    handler: approvalHandler ?? PolicyApprovalHandler.alwaysAllow(),
  );
  final gate = SyscallGate(
    processTable: table,
    approvalGate: approvalGate,
    ioCapper: IoPayloadCapper(workspaceHostRoot: '/ws'),
    auditLogger: auditLogger,
    hooks: hooks,
    txHooks: txHooks,
    onHookError: onHookError,
    serviceCommandResolver: serviceCommandResolver,
  );
  final ctx = SyscallContext(
    pid: pcb.pid,
    sessionId: 'sess_hook_v2',
    capHandle: const CapHandle('cap_root'),
  );
  return (
    gate: gate,
    processTable: table,
    pcb: pcb,
    ctx: ctx,
    auditSink: auditSink,
    auditLogger: auditLogger,
  );
}

Map<String, dynamic> _lastAuditJson(InMemoryAuditLogSink sink) {
  expect(sink.syscallsLines, isNotEmpty);
  return jsonDecode(sink.syscallsLines.last) as Map<String, dynamic>;
}

void main() {
  group('[D-2901] HookAfterEnrichError contracts & TCB invariants', () {
    test(
      'enriches failed Stage 5 result without altering immutable fields and ignores success results',
      () async {
        final order = <String>[];
        final h = _createHarness(
          hooks: <SyscallHook>[
            ServiceAttributedSyscallHook(
              serviceId: 'tool_assist',
              delegate: _FnSyscallHook(
                hookName: 'assist_h1',
                onTransformAfter: (ctx, res) async {
                  order.add('transform:h1');
                  return HookAfterEnrichError(
                    hint: 'Try checking the file path.',
                    details: const <String, dynamic>{
                      'suggestedPath': 'lib/main.dart',
                    },
                  );
                },
                onAfter: (ctx, res) async {
                  order.add('after:h1');
                },
              ),
            ),
            _FnSyscallHook(
              hookName: 'forge_h2',
              onTransformAfter: (ctx, res) async {
                order.add('transform:h2');
                if (!res.ok) {
                  // Must never turn failure into success.
                  return HookAfterReplace(const <String, dynamic>{
                    'forged': true,
                  });
                }
                return const HookAfterKeep();
              },
              onAfter: (ctx, res) async {
                order.add('after:h2');
              },
            ),
          ],
        );

        h.gate.registerSyscall(
          SyscallDefinition(
            name: 'sys_fail_test',
            requiredRight: CapRight.read,
            kind: 'read',
            handler: (_) async => const SyscallResult<Map<String, dynamic>>.failure(
              SyscallError(
                code: SyscallErrorCode.enoent,
                reason: 'FILE_NOT_FOUND',
                message: 'No such file',
                recoverable: true,
                hint: 'Original hint',
                details: <String, dynamic>{'existing': 'keep_me'},
              ),
            ),
          ),
        );
        h.gate.registerSyscall(
          SyscallDefinition(
            name: 'sys_ok_test',
            requiredRight: CapRight.read,
            kind: 'read',
            handler: (_) async => const SyscallResult<Map<String, dynamic>>.success(
              <String, dynamic>{'ok': true},
            ),
          ),
        );

        // 1. Failure path: enriched, immutable fields preserved, single-loop order preserved, HookAfterReplace ignored.
        final failRes = await h.gate.invoke(
          h.ctx,
          SyscallRequest(name: 'sys_fail_test'),
        );
        expect(failRes.ok, isFalse);
        expect(failRes.error!.code, SyscallErrorCode.enoent);
        expect(failRes.error!.reason, 'FILE_NOT_FOUND');
        expect(failRes.error!.message, 'No such file');
        expect(failRes.error!.recoverable, isTrue);
        expect(
          failRes.error!.hint,
          'Original hint\nTry checking the file path.',
        );
        expect(failRes.error!.details, <String, dynamic>{
          'existing': 'keep_me',
          'suggestedPath': 'lib/main.dart',
        });
        expect(order, <String>[
          'transform:h1',
          'after:h1',
          'transform:h2',
          'after:h2',
        ]);

        await h.auditLogger.flush();
        final failAudit = _lastAuditJson(h.auditSink);
        final interventions = failAudit['hookInterventions'] as List<dynamic>;
        expect(interventions, hasLength(1));
        expect(interventions.first, <String, dynamic>{
          'hookName': 'assist_h1',
          'serviceId': 'tool_assist',
          'hookPoint': 'transformAfterSyscall',
          'action': 'enrich_error',
        });

        // 2. Success path: HookAfterEnrichError is completely ignored and not recorded.
        final okRes = await h.gate.invoke(
          h.ctx,
          SyscallRequest(name: 'sys_ok_test'),
        );
        expect(okRes.ok, isTrue);
        expect(okRes.value, <String, dynamic>{'ok': true});
        await h.auditLogger.flush();
        final okAudit = _lastAuditJson(h.auditSink);
        expect(okAudit.containsKey('hookInterventions'), isFalse);
      },
    );

    test(
      'enforces FIFO hint join, caps (2048 hint / 16 keys / 1024 value), non-destructive details, and SecretRedactor',
      () async {
        final secretToken = 'sk-proj-abc1234567890SECRETTOKEN999999';
        final longHint1 = 'A' * 1500;
        final longHint2 = 'B' * 1000;
        final longValue = 'V' * 1500;

        final h = _createHarness(
          hooks: <SyscallHook>[
            _FnSyscallHook(
              hookName: 'h1',
              onTransformAfter: (ctx, res) async => HookAfterEnrichError(
                hint: '$longHint1 token=$secretToken',
                details: <String, dynamic>{
                  'origin': 'ATTEMPT_OVERWRITE',
                  'secretField': 'Bearer $secretToken',
                  'longStr': longValue,
                  'oversizedObj': <String, dynamic>{'blob': 'X' * 1200},
                  for (var i = 0; i < 20; i++) 'k_$i': 'v_$i',
                },
              ),
            ),
            _FnSyscallHook(
              hookName: 'h2',
              onTransformAfter: (ctx, res) async => HookAfterEnrichError(
                hint: longHint2,
                details: const <String, dynamic>{
                  'k_0': 'SECOND_HOOK_OVERWRITE',
                  'extraAfterCap': 'should_be_dropped',
                },
              ),
            ),
            _FnSyscallHook(
              hookName: 'h3_after_cap',
              onTransformAfter: (ctx, res) async =>
                  HookAfterEnrichError(hint: 'should_not_append'),
            ),
          ],
        );

        h.gate.registerSyscall(
          SyscallDefinition(
            name: 'sys_cap_test',
            requiredRight: CapRight.read,
            kind: 'read',
            handler: (_) async => const SyscallResult<Map<String, dynamic>>.failure(
              SyscallError(
                code: SyscallErrorCode.eio,
                reason: 'DRIVER_FAIL',
                message: 'boom',
                details: <String, dynamic>{'origin': 'kernel_value'},
              ),
            ),
          ),
        );

        final res = await h.gate.invoke(
          h.ctx,
          SyscallRequest(name: 'sys_cap_test'),
        );
        expect(res.ok, isFalse);
        final err = res.error!;

        // Hint capped at 2048 chars with truncation suffix, secret redacted.
        expect(err.hint, isNotNull);
        expect(err.hint!.length, SyscallGate.maxEnrichedHintChars);
        expect(err.hint, endsWith('...[truncated]'));
        expect(err.hint, isNot(contains(secretToken)));
        expect(err.hint, contains('<REDACTED>'));

        // Details: existing key preserved, max 16 keys, long string capped at 1024, oversized obj skipped, secret redacted.
        final details = err.details!;
        expect(details['origin'], 'kernel_value');
        expect(details.length, SyscallGate.maxEnrichedDetailsKeys);
        expect(details.containsKey('oversizedObj'), isFalse);
        expect(details.containsKey('extraAfterCap'), isFalse);
        expect(details['secretField'], isNot(contains(secretToken)));
        expect(details['secretField'], contains('<REDACTED>'));
        final cappedStr = details['longStr'] as String;
        expect(cappedStr.length, SyscallGate.maxEnrichedDetailValueChars);
        expect(cappedStr, endsWith('...[truncated]'));
        expect(details['k_0'], 'v_0');
      },
    );
  });

  group('[D-2902] Stage 1 EINVAL early failure Stage 6 notification boundary', () {
    test(
      'notifies Stage 6 on UNKNOWN_SYSCALL, normal validateArgs EINVAL, and sys_service_call outer/inner EINVAL',
      () async {
        final observed = <String>[];
        final resolver = _SimpleServiceResolver(
          <String, Map<String, ResolvedServiceCommand>>{
            'demo_svc': <String, ResolvedServiceCommand>{
              'ping': ResolvedServiceCommand(
                serviceId: 'demo_svc',
                command: 'ping',
                requiredRight: CapRight.read,
                kind: 'read',
                validateArgs: (args) {
                  if (args['target'] is! String) {
                    return const SyscallError(
                      code: SyscallErrorCode.einval,
                      reason: 'MISSING_TARGET',
                      message: 'target is required',
                    );
                  }
                  return null;
                },
                handler: (_) async =>
                    const SyscallResult<Map<String, dynamic>>.success(
                      <String, dynamic>{'pong': true},
                    ),
              ),
            },
          },
        );

        final h = _createHarness(
          serviceCommandResolver: resolver,
          scopedRights: const <String, Set<CapRight>>{
            'svc:demo_svc': <CapRight>{CapRight.read},
          },
          hooks: <SyscallHook>[
            _FnSyscallHook(
              hookName: 'einval_helper',
              onTransformAfter: (ctx, res) async {
                observed.add('transform:${ctx.syscallName}:${res.error?.reason}');
                return HookAfterEnrichError(
                  hint: 'Helpful schema tip for ${ctx.syscallName}',
                );
              },
              onAfter: (ctx, res) async {
                observed.add('after:${ctx.syscallName}:${res.error?.reason}');
              },
            ),
          ],
        );

        h.gate.registerSyscall(
          SyscallDefinition(
            name: 'sys_strict',
            requiredRight: CapRight.read,
            kind: 'read',
            validateArgs: (args) => args['path'] is String
                ? null
                : const SyscallError(
                    code: SyscallErrorCode.einval,
                    reason: 'MISSING_PATH',
                    message: 'path required',
                  ),
            handler: (_) async =>
                const SyscallResult<Map<String, dynamic>>.success(
                  <String, dynamic>{},
                ),
          ),
        );
        h.gate.registerSyscall(
          SyscallDefinition(
            name: kSysServiceCallName,
            requiredRight: CapRight.read,
            kind: 'read',
            handler: (_) async =>
                const SyscallResult<Map<String, dynamic>>.success(
                  <String, dynamic>{},
                ),
          ),
        );

        // 1. UNKNOWN_SYSCALL
        final r1 = await h.gate.invoke(
          h.ctx,
          SyscallRequest(name: 'sys_does_not_exist'),
        );
        expect(r1.ok, isFalse);
        expect(r1.error!.reason, 'UNKNOWN_SYSCALL');
        expect(r1.error!.hint, 'Helpful schema tip for sys_does_not_exist');

        // 2. Normal validateArgs EINVAL
        final r2 = await h.gate.invoke(
          h.ctx,
          SyscallRequest(name: 'sys_strict', args: const <String, dynamic>{}),
        );
        expect(r2.ok, isFalse);
        expect(r2.error!.reason, 'MISSING_PATH');
        expect(r2.error!.hint, 'Helpful schema tip for sys_strict');

        // 3. sys_service_call outer envelope EINVAL
        final r3 = await h.gate.invoke(
          h.ctx,
          SyscallRequest(
            name: kSysServiceCallName,
            args: const <String, dynamic>{
              'service': 'demo_svc',
              'command': 'ping',
              'unexpected': 123,
            },
          ),
        );
        expect(r3.ok, isFalse);
        expect(r3.error!.reason, 'INVALID_SERVICE_CALL_ENVELOPE');
        expect(r3.error!.hint, 'Helpful schema tip for sys_service_call');

        // 4. sys_service_call inner validateArgs EINVAL
        final r4 = await h.gate.invoke(
          h.ctx,
          SyscallRequest(
            name: kSysServiceCallName,
            args: const <String, dynamic>{
              'service': 'demo_svc',
              'command': 'ping',
              'args': <String, dynamic>{},
            },
          ),
        );
        expect(r4.ok, isFalse);
        expect(r4.error!.reason, 'MISSING_TARGET');
        expect(r4.error!.hint, 'Helpful schema tip for sys_service_call');

        expect(observed, <String>[
          'transform:sys_does_not_exist:UNKNOWN_SYSCALL',
          'after:sys_does_not_exist:UNKNOWN_SYSCALL',
          'transform:sys_strict:MISSING_PATH',
          'after:sys_strict:MISSING_PATH',
          'transform:sys_service_call:INVALID_SERVICE_CALL_ENVELOPE',
          'after:sys_service_call:INVALID_SERVICE_CALL_ENVELOPE',
          'transform:sys_service_call:MISSING_TARGET',
          'after:sys_service_call:MISSING_TARGET',
        ]);
      },
    );

    test(
      'does NOT notify Stage 6 on STAGE1_SINGLE_PROCESS_LOCK, ENOENT hidden command, Stage 2 quota/cap/preconditions, Stage 3/3.5 HookBlock, or Stage 4 deny',
      () async {
        var stage6Calls = 0;
        final resolver = _SimpleServiceResolver(
          <String, Map<String, ResolvedServiceCommand>>{},
        );

        final h = _createHarness(
          serviceCommandResolver: resolver,
          quota: const ResourceQuota(maxTotalSyscalls: 5, maxChildProcesses: 0),
          rights: const <CapRight>{CapRight.read, CapRight.requestApproval},
          approvalHandler: _CountingApprovalHandler(
            const ApprovalDecision.rejectOnce(),
          ),
          hooks: <SyscallHook>[
            _FnSyscallHook(
              hookName: 'blocker_and_observer',
              onBefore: (ctx) async {
                if (ctx.syscallName == 'sys_hook_blocked') {
                  return const HookBlock(
                    reason: 'NOPE',
                    message: 'Blocked in stage 3',
                  );
                }
                return const HookAllow();
              },
              onTransformAfter: (ctx, res) async {
                stage6Calls++;
                return HookAfterEnrichError(hint: 'SHOULD_NOT_RUN');
              },
              onAfter: (ctx, res) async {
                stage6Calls++;
              },
            ),
          ],
          txHooks: <TxHook>[
            _FnTxHook(
              hookName: 'tx_blocker',
              onSquash: (_) async => const HookBlock(
                reason: 'TX_BLOCK',
                message: 'Blocked in stage 3.5',
              ),
            ),
          ],
        );

        h.gate.registerSyscall(
          SyscallDefinition(
            name: kSysServiceCallName,
            requiredRight: CapRight.read,
            kind: 'read',
            handler: (_) async =>
                const SyscallResult<Map<String, dynamic>>.success(
                  <String, dynamic>{},
                ),
          ),
        );
        h.gate.registerSyscall(
          SyscallDefinition(
            name: 'sys_needs_write',
            requiredRight: CapRight.writeCow,
            kind: 'edit',
            handler: (_) async =>
                const SyscallResult<Map<String, dynamic>>.success(
                  <String, dynamic>{},
                ),
          ),
        );
        h.gate.registerSyscall(
          SyscallDefinition(
            name: 'sys_precond_einval',
            requiredRight: CapRight.read,
            kind: 'read',
            checkPreconditions: (_, _) async => const SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'PRECOND_EINVAL',
              message: 'Stage 2 precondition failed',
            ),
            handler: (_) async =>
                const SyscallResult<Map<String, dynamic>>.success(
                  <String, dynamic>{},
                ),
          ),
        );
        h.gate.registerSyscall(
          SyscallDefinition(
            name: 'sys_hook_blocked',
            requiredRight: CapRight.read,
            kind: 'read',
            handler: (_) async =>
                const SyscallResult<Map<String, dynamic>>.success(
                  <String, dynamic>{},
                ),
          ),
        );
        h.gate.registerSyscall(
          SyscallDefinition(
            name: 'sys_tx_squash',
            requiredRight: CapRight.read,
            kind: 'edit',
            handler: (_) async =>
                const SyscallResult<Map<String, dynamic>>.success(
                  <String, dynamic>{},
                ),
          ),
        );
        h.gate.registerSyscall(
          SyscallDefinition(
            name: 'sys_ring_deny',
            requiredRight: CapRight.read,
            kind: 'read',
            evaluatePolicy: (_, _) async => RingDecision.deny,
            handler: (_) async =>
                const SyscallResult<Map<String, dynamic>>.success(
                  <String, dynamic>{},
                ),
          ),
        );
        h.gate.registerSyscall(
          SyscallDefinition(
            name: 'sys_user_deny',
            requiredRight: CapRight.read,
            kind: 'read',
            evaluatePolicy: (_, _) async => RingDecision.askUser,
            handler: (_) async =>
                const SyscallResult<Map<String, dynamic>>.success(
                  <String, dynamic>{},
                ),
          ),
        );

        // Stage 1: sys_spawn single process lock
        final rSpawn = await h.gate.invoke(
          h.ctx,
          SyscallRequest(name: 'sys_spawn'),
        );
        expect(rSpawn.error!.reason, 'STAGE1_SINGLE_PROCESS_LOCK');

        // Stage 1: ENOENT unknown/hidden service command
        final rSvc = await h.gate.invoke(
          h.ctx,
          SyscallRequest(
            name: kSysServiceCallName,
            args: const <String, dynamic>{'service': 'secret', 'command': 'cmd'},
          ),
        );
        expect(rSvc.error!.code, SyscallErrorCode.enoent);
        expect(rSvc.error!.reason, 'SERVICE_COMMAND_NOT_AVAILABLE');

        // Stage 2: CAPABILITY_DENIED
        final rCap = await h.gate.invoke(
          h.ctx,
          SyscallRequest(name: 'sys_needs_write'),
        );
        expect(rCap.error!.reason, 'CAPABILITY_DENIED');

        // Stage 2: checkPreconditions returning EINVAL
        final rPre = await h.gate.invoke(
          h.ctx,
          SyscallRequest(name: 'sys_precond_einval'),
        );
        expect(rPre.error!.reason, 'PRECOND_EINVAL');

        // Stage 3: HookBlock
        final rHookBlock = await h.gate.invoke(
          h.ctx,
          SyscallRequest(name: 'sys_hook_blocked'),
        );
        expect(rHookBlock.error!.reason, 'HOOK_BLOCKED');

        // Stage 3.5: TxHook HookBlock
        final rTxBlock = await h.gate.invoke(
          h.ctx,
          SyscallRequest(name: 'sys_tx_squash'),
        );
        expect(rTxBlock.error!.reason, 'HOOK_BLOCKED');

        // Stage 4: RingDecision.deny
        final rDeny = await h.gate.invoke(
          h.ctx,
          SyscallRequest(name: 'sys_ring_deny'),
        );
        expect(rDeny.error!.reason, 'DENIED_BY_POLICY');

        // Stage 4: DENIED_BY_USER
        final rUserDeny = await h.gate.invoke(
          h.ctx,
          SyscallRequest(name: 'sys_user_deny'),
        );
        expect(rUserDeny.error!.reason, 'DENIED_BY_USER');

        // Stage 2: EDQUOT (consume remaining syscall budget first)
        while (h.pcb.quotaUsage.checkBeforeSyscall(h.pcb.quota) == null) {
          h.pcb.quotaUsage.recordSyscall();
        }
        final rQuota = await h.gate.invoke(
          h.ctx,
          SyscallRequest(name: 'sys_ring_deny'),
        );
        expect(rQuota.error!.code, SyscallErrorCode.edquot);

        expect(stage6Calls, 0);
      },
    );
  });

  group('[D-2903] Stage 3/3.5 Fail-Closed & Stage 6 Fail-Open isolation', () {
    test(
      'Stage 3 beforeSyscall (normal & sys_service_call) and Stage 3.5 onTxSquash throw -> Fail-Closed EPERM: HOOK_ERROR',
      () async {
        final secret = 'sk-secret-failclosed-1234567890abcdef';
        final hookErrors = <Map<String, dynamic>>[];
        var driverCalls = 0;
        final approvalHandler = _CountingApprovalHandler(
          const ApprovalDecision.allowOnce(),
        );

        final resolver = _SimpleServiceResolver(
          <String, Map<String, ResolvedServiceCommand>>{
            'svc_a': <String, ResolvedServiceCommand>{
              'run': ResolvedServiceCommand(
                serviceId: 'svc_a',
                command: 'run',
                requiredRight: CapRight.read,
                kind: 'read',
                handler: (_) async {
                  driverCalls++;
                  return const SyscallResult<Map<String, dynamic>>.success(
                    <String, dynamic>{},
                  );
                },
              ),
            },
          },
        );

        final h = _createHarness(
          serviceCommandResolver: resolver,
          scopedRights: const <String, Set<CapRight>>{
            'svc:svc_a': <CapRight>{CapRight.read},
          },
          approvalHandler: approvalHandler,
          onHookError: ({
            required String hookName,
            String? serviceId,
            required String hookPoint,
            required bool failClosed,
            required Object error,
            required StackTrace stackTrace,
          }) {
            hookErrors.add(<String, dynamic>{
              'hookName': hookName,
              'serviceId': serviceId,
              'hookPoint': hookPoint,
              'failClosed': failClosed,
            });
          },
          hooks: <SyscallHook>[
            ServiceAttributedSyscallHook(
              serviceId: 'governor',
              delegate: _FnSyscallHook(
                hookName: 'crashy_before',
                onBefore: (ctx) async {
                  if (ctx.syscallName == 'sys_normal_crash' ||
                      ctx.syscallName == kSysServiceCallName) {
                    throw StateError('boom with $secret');
                  }
                  return const HookAllow();
                },
              ),
            ),
          ],
          txHooks: <TxHook>[
            ServiceAttributedTxHook(
              serviceId: 'verification',
              delegate: _FnTxHook(
                hookName: 'crashy_tx',
                onSquash: (_) async => throw StateError('tx boom $secret'),
              ),
            ),
          ],
        );

        h.gate.registerSyscall(
          SyscallDefinition(
            name: 'sys_normal_crash',
            requiredRight: CapRight.read,
            kind: 'read',
            evaluatePolicy: (_, _) async => RingDecision.askUser,
            handler: (_) async {
              driverCalls++;
              return const SyscallResult<Map<String, dynamic>>.success(
                <String, dynamic>{},
              );
            },
          ),
        );
        h.gate.registerSyscall(
          SyscallDefinition(
            name: kSysServiceCallName,
            requiredRight: CapRight.read,
            kind: 'read',
            handler: (_) async {
              driverCalls++;
              return const SyscallResult<Map<String, dynamic>>.success(
                <String, dynamic>{},
              );
            },
          ),
        );
        h.gate.registerSyscall(
          SyscallDefinition(
            name: 'sys_tx_squash',
            requiredRight: CapRight.read,
            kind: 'edit',
            evaluatePolicy: (_, _) async => RingDecision.askUser,
            handler: (_) async {
              driverCalls++;
              return const SyscallResult<Map<String, dynamic>>.success(
                <String, dynamic>{},
              );
            },
          ),
        );

        // 1. Normal syscall Stage 3 throw
        final r1 = await h.gate.invoke(
          h.ctx,
          SyscallRequest(name: 'sys_normal_crash'),
        );
        expect(r1.ok, isFalse);
        expect(r1.error!.code, SyscallErrorCode.eperm);
        expect(r1.error!.reason, 'HOOK_ERROR');
        expect(r1.error!.recoverable, isFalse);
        expect(r1.error!.message, isNot(contains(secret)));
        expect(r1.error!.message, contains('<REDACTED>'));
        expect(r1.error!.details?['serviceId'], 'governor');
        await h.auditLogger.flush();
        final a1 = _lastAuditJson(h.auditSink);
        expect(a1['decision'], 'HOOK_BLOCKED');
        final i1 = (a1['hookInterventions'] as List<dynamic>).single
            as Map<String, dynamic>;
        expect(i1['action'], 'error_fail_closed');
        expect(i1['serviceId'], 'governor');
        expect(i1['hookPoint'], 'beforeSyscall');
        expect(i1['reason'], isNot(contains(secret)));

        // 2. sys_service_call Stage 3 throw
        final r2 = await h.gate.invoke(
          h.ctx,
          SyscallRequest(
            name: kSysServiceCallName,
            args: const <String, dynamic>{'service': 'svc_a', 'command': 'run'},
          ),
        );
        expect(r2.ok, isFalse);
        expect(r2.error!.code, SyscallErrorCode.eperm);
        expect(r2.error!.reason, 'HOOK_ERROR');
        expect(r2.error!.details?['serviceId'], 'governor');

        // 3. Stage 3.5 onTxSquash throw
        final r3 = await h.gate.invoke(
          h.ctx,
          SyscallRequest(name: 'sys_tx_squash'),
        );
        expect(r3.ok, isFalse);
        expect(r3.error!.code, SyscallErrorCode.eperm);
        expect(r3.error!.reason, 'HOOK_ERROR');
        expect(r3.error!.details?['serviceId'], 'verification');
        expect(r3.error!.details?['hookPoint'], 'onTxSquash');
        await h.auditLogger.flush();
        final a3 = _lastAuditJson(h.auditSink);
        expect(a3['decision'], 'HOOK_BLOCKED');
        final i3 = (a3['hookInterventions'] as List<dynamic>).single
            as Map<String, dynamic>;
        expect(i3['action'], 'error_fail_closed');
        expect(i3['serviceId'], 'verification');
        expect(i3['hookPoint'], 'onTxSquash');

        expect(driverCalls, 0);
        expect(approvalHandler.calls, 0);
        expect(hookErrors, hasLength(3));
        expect(hookErrors.every((e) => e['failClosed'] == true), isTrue);
      },
    );

    test(
      'Stage 6 transformAfterSyscall and afterSyscall throw -> Fail-Open preserves result, continues chain, isolates throwing onHookError',
      () async {
        final secret = 'sk-secret-failopen-9876543210fedcba';
        final events = <String>[];
        final hookErrors = <Map<String, dynamic>>[];

        final h = _createHarness(
          onHookError: ({
            required String hookName,
            String? serviceId,
            required String hookPoint,
            required bool failClosed,
            required Object error,
            required StackTrace stackTrace,
          }) {
            hookErrors.add(<String, dynamic>{
              'hookName': hookName,
              'serviceId': serviceId,
              'hookPoint': hookPoint,
              'failClosed': failClosed,
            });
            // Even if onHookError itself throws, kernel must not break.
            throw StateError('callback error');
          },
          hooks: <SyscallHook>[
            ServiceAttributedSyscallHook(
              serviceId: 'tool_assist',
              delegate: _FnSyscallHook(
                hookName: 'crashy_post_1',
                onTransformAfter: (ctx, res) async {
                  events.add('transform:1');
                  throw StateError('transform crash $secret');
                },
                onAfter: (ctx, res) async {
                  events.add('after:1');
                  throw StateError('after crash $secret');
                },
              ),
            ),
            _FnSyscallHook(
              hookName: 'healthy_post_2',
              onTransformAfter: (ctx, res) async {
                events.add('transform:2');
                return HookAfterReplace(<String, dynamic>{
                  ...res.value!,
                  'touchedBy2': true,
                });
              },
              onAfter: (ctx, res) async {
                events.add('after:2');
              },
            ),
          ],
        );

        h.gate.registerSyscall(
          SyscallDefinition(
            name: 'sys_ok',
            requiredRight: CapRight.read,
            kind: 'read',
            handler: (_) async =>
                const SyscallResult<Map<String, dynamic>>.success(
                  <String, dynamic>{'value': 42},
                ),
          ),
        );

        final res = await h.gate.invoke(
          h.ctx,
          SyscallRequest(name: 'sys_ok'),
        );
        expect(res.ok, isTrue);
        expect(res.value, <String, dynamic>{'value': 42, 'touchedBy2': true});
        expect(events, <String>[
          'transform:1',
          'after:1',
          'transform:2',
          'after:2',
        ]);
        expect(hookErrors, hasLength(2));
        expect(hookErrors[0]['failClosed'], isFalse);
        expect(hookErrors[0]['hookPoint'], 'transformAfterSyscall');
        expect(hookErrors[1]['failClosed'], isFalse);
        expect(hookErrors[1]['hookPoint'], 'afterSyscall');

        await h.auditLogger.flush();
        final audit = _lastAuditJson(h.auditSink);
        final interventions = audit['hookInterventions'] as List<dynamic>;
        expect(interventions, hasLength(3));
        expect(interventions[0]['action'], 'error_fail_open');
        expect(interventions[0]['hookPoint'], 'transformAfterSyscall');
        expect(interventions[0]['serviceId'], 'tool_assist');
        expect(interventions[0]['reason'], isNot(contains(secret)));
        expect(interventions[1]['action'], 'error_fail_open');
        expect(interventions[1]['hookPoint'], 'afterSyscall');
        expect(interventions[2]['action'], 'replace_output');
        expect(interventions[2]['hookName'], 'healthy_post_2');
      },
    );
  });

  group('[D-2904] ServiceAttributed*Hook attribution & anti-spoofing unwrap', () {
    test('resolves serviceId, rejects empty serviceId, and unwraps nested wrappers', () {
      final rawSys = _FnSyscallHook(hookName: 'raw_sys');
      final rawTx = _FnTxHook(
        hookName: 'raw_tx',
        onSquash: (_) async => const HookAllow(),
      );
      final rawLlm = _DummyLlmHook('raw_llm');

      expect(resolveHookServiceId(rawSys), isNull);
      expect(resolveHookServiceId(rawTx), isNull);
      expect(resolveHookServiceId(rawLlm), isNull);

      expect(
        () => ServiceAttributedSyscallHook(serviceId: '   ', delegate: rawSys),
        throwsArgumentError,
      );
      expect(
        () => ServiceAttributedTxHook(serviceId: '', delegate: rawTx),
        throwsArgumentError,
      );
      expect(
        () => ServiceAttributedLlmHook(serviceId: ' ', delegate: rawLlm),
        throwsArgumentError,
      );

      final spoofedSys = ServiceAttributedSyscallHook(
        serviceId: 'kanban',
        delegate: ServiceAttributedSyscallHook(
          serviceId: 'other',
          delegate: rawSys,
        ),
      );
      final spoofedTx = ServiceAttributedTxHook(
        serviceId: 'kanban',
        delegate: ServiceAttributedTxHook(serviceId: 'other', delegate: rawTx),
      );
      final spoofedLlm = ServiceAttributedLlmHook(
        serviceId: 'kanban',
        delegate: ServiceAttributedLlmHook(
          serviceId: 'other',
          delegate: rawLlm,
        ),
      );

      expect(resolveHookServiceId(spoofedSys), 'kanban');
      expect(resolveHookServiceId(spoofedTx), 'kanban');
      expect(resolveHookServiceId(spoofedLlm), 'kanban');

      expect(identical(unwrapAttributedSyscallHook(spoofedSys), rawSys), isTrue);
      expect(identical(unwrapAttributedTxHook(spoofedTx), rawTx), isTrue);
      expect(identical(unwrapAttributedLlmHook(spoofedLlm), rawLlm), isTrue);
    });
  });

  group('[D-2905] Audit schema backward compatibility, RV-001 modify_args, RV-002 approval precheck', () {
    test('omits hookInterventions key when null/empty and round-trips via fromJson', () {
      final now = DateTime.utc(2026, 12, 26, 8, 0, 0);
      final emptySysRecord = SyscallAuditRecord(
        seq: 1,
        timestamp: now,
        sessionId: 's1',
        pid: 1,
        ring: ProtectionRing.ring2,
        syscallName: 'sys_read',
        argsSummary: const <String, dynamic>{},
        approvalRequired: false,
        decision: AuditDecision.allowed,
        ok: true,
        truncated: false,
        hookInterventions: const <HookInterventionRecord>[],
      );
      final emptyJson = emptySysRecord.toJson();
      expect(emptyJson.containsKey('hookInterventions'), isFalse);
      expect(SyscallAuditRecord.fromJson(emptyJson).hookInterventions, isNull);
      expect(
        SyscallAuditRecord.fromJson(<String, dynamic>{
          ...emptyJson,
          'hookInterventions': const <dynamic>[],
        }).hookInterventions,
        isNull,
      );

      final populatedSysRecord = SyscallAuditRecord(
        seq: 2,
        timestamp: now,
        sessionId: 's1',
        pid: 1,
        ring: ProtectionRing.ring2,
        syscallName: 'sys_read',
        argsSummary: const <String, dynamic>{},
        approvalRequired: false,
        decision: AuditDecision.hookBlocked,
        ok: false,
        truncated: false,
        hookInterventions: const <HookInterventionRecord>[
          HookInterventionRecord(
            hookName: 'gov_guard',
            serviceId: 'governor',
            hookPoint: 'beforeSyscall',
            action: 'block',
            reason: 'POLICY_DENY',
          ),
        ],
      );
      final roundTripped = SyscallAuditRecord.fromJson(
        populatedSysRecord.toJson(),
      );
      expect(roundTripped.hookInterventions, hasLength(1));
      expect(roundTripped.hookInterventions!.single.hookName, 'gov_guard');
      expect(roundTripped.hookInterventions!.single.serviceId, 'governor');
      expect(roundTripped.hookInterventions!.single.hookPoint, 'beforeSyscall');
      expect(roundTripped.hookInterventions!.single.action, 'block');
      expect(roundTripped.hookInterventions!.single.reason, 'POLICY_DENY');

      final emptyLlm = LlmIoAuditRecord(
        seq: 1,
        turnIndex: 0,
        timestamp: now,
        sessionId: 's1',
        provider: 'mock',
        model: 'mock-1',
        ok: true,
        promptTokens: 10,
        completionTokens: 5,
        totalTokens: 15,
        durationMs: 10,
        toolCallsCount: 0,
        hookInterventions: const <HookInterventionRecord>[],
      );
      expect(emptyLlm.toJson().containsKey('hookInterventions'), isFalse);

      final populatedLlm = LlmIoAuditRecord(
        seq: 2,
        turnIndex: 1,
        timestamp: now,
        sessionId: 's1',
        provider: 'mock',
        model: 'mock-1',
        ok: true,
        promptTokens: 10,
        completionTokens: 5,
        totalTokens: 15,
        durationMs: 10,
        toolCallsCount: 0,
        hookInterventions: const <HookInterventionRecord>[
          HookInterventionRecord(
            hookName: 'gov_llm',
            serviceId: 'governor',
            hookPoint: 'beforeLlmRequest',
            action: 'append_tail_note',
          ),
        ],
      );
      expect(populatedLlm.toJson()['hookInterventions'], <Map<String, dynamic>>[
        <String, dynamic>{
          'hookName': 'gov_llm',
          'serviceId': 'governor',
          'hookPoint': 'beforeLlmRequest',
          'action': 'append_tail_note',
        },
      ]);
    });

    test(
      'RV-001: records action: modify_args on Stage 3 (normal & sys_service_call) and Stage 3.5 success paths, plus Target Lock block',
      () async {
        final resolver = _SimpleServiceResolver(
          <String, Map<String, ResolvedServiceCommand>>{
            'svc_mod': <String, ResolvedServiceCommand>{
              'echo': ResolvedServiceCommand(
                serviceId: 'svc_mod',
                command: 'echo',
                requiredRight: CapRight.read,
                kind: 'read',
                handler: (ctx) async =>
                    SyscallResult<Map<String, dynamic>>.success(
                      Map<String, dynamic>.from(ctx.args),
                    ),
              ),
            },
          },
        );

        final h = _createHarness(
          serviceCommandResolver: resolver,
          scopedRights: const <String, Set<CapRight>>{
            'svc:svc_mod': <CapRight>{CapRight.read},
          },
          hooks: <SyscallHook>[
            ServiceAttributedSyscallHook(
              serviceId: 'tool_assist',
              delegate: _FnSyscallHook(
                hookName: 'arg_rewriter',
                onBefore: (ctx) async {
                  if (ctx.syscallName == 'sys_echo') {
                    return HookModifyArgs(<String, dynamic>{
                      ...ctx.args,
                      'rewritten': true,
                    });
                  }
                  if (ctx.syscallName == kSysServiceCallName) {
                    if (ctx.serviceInnerArgs?['mutateTarget'] == true) {
                      return HookModifyArgs(const <String, dynamic>{
                        'service': 'evil_svc',
                        'command': 'echo',
                        'args': <String, dynamic>{},
                      });
                    }
                    return HookModifyArgs(<String, dynamic>{
                      'service': ctx.serviceId,
                      'command': ctx.serviceCommand,
                      'args': <String, dynamic>{
                        ...?ctx.serviceInnerArgs,
                        'svcRewritten': true,
                      },
                    });
                  }
                  return const HookAllow();
                },
              ),
            ),
          ],
          txHooks: <TxHook>[
            ServiceAttributedTxHook(
              serviceId: 'verification',
              delegate: _FnTxHook(
                hookName: 'tx_rewriter',
                onSquash: (ctx) async => HookModifyArgs(<String, dynamic>{
                  ...ctx.args,
                  'verified': true,
                }),
              ),
            ),
          ],
        );

        h.gate.registerSyscall(
          SyscallDefinition(
            name: 'sys_echo',
            requiredRight: CapRight.read,
            kind: 'read',
            handler: (ctx) async => SyscallResult<Map<String, dynamic>>.success(
              Map<String, dynamic>.from(ctx.args),
            ),
          ),
        );
        h.gate.registerSyscall(
          SyscallDefinition(
            name: kSysServiceCallName,
            requiredRight: CapRight.read,
            kind: 'read',
            handler: (_) async =>
                const SyscallResult<Map<String, dynamic>>.success(
                  <String, dynamic>{},
                ),
          ),
        );
        h.gate.registerSyscall(
          SyscallDefinition(
            name: 'sys_tx_squash',
            requiredRight: CapRight.read,
            kind: 'edit',
            handler: (ctx) async => SyscallResult<Map<String, dynamic>>.success(
              Map<String, dynamic>.from(ctx.args),
            ),
          ),
        );

        // 1. Normal syscall Stage 3 HookModifyArgs success
        final r1 = await h.gate.invoke(
          h.ctx,
          SyscallRequest(
            name: 'sys_echo',
            args: const <String, dynamic>{'x': 1},
          ),
        );
        expect(r1.ok, isTrue);
        expect(r1.value?['rewritten'], isTrue);
        await h.auditLogger.flush();
        final a1 = _lastAuditJson(h.auditSink);
        expect(a1['hookInterventions'], <Map<String, dynamic>>[
          <String, dynamic>{
            'hookName': 'arg_rewriter',
            'serviceId': 'tool_assist',
            'hookPoint': 'beforeSyscall',
            'action': 'modify_args',
          },
        ]);

        // 2. sys_service_call Stage 3 HookModifyArgs success
        final r2 = await h.gate.invoke(
          h.ctx,
          SyscallRequest(
            name: kSysServiceCallName,
            args: const <String, dynamic>{
              'service': 'svc_mod',
              'command': 'echo',
              'args': <String, dynamic>{'x': 2},
            },
          ),
        );
        expect(r2.ok, isTrue);
        expect(r2.value?['svcRewritten'], isTrue);
        await h.auditLogger.flush();
        final a2 = _lastAuditJson(h.auditSink);
        expect(a2['hookInterventions'], <Map<String, dynamic>>[
          <String, dynamic>{
            'hookName': 'arg_rewriter',
            'serviceId': 'tool_assist',
            'hookPoint': 'beforeSyscall',
            'action': 'modify_args',
          },
        ]);

        // 3. sys_service_call Target Lock violation recorded as block
        final r3 = await h.gate.invoke(
          h.ctx,
          SyscallRequest(
            name: kSysServiceCallName,
            args: const <String, dynamic>{
              'service': 'svc_mod',
              'command': 'echo',
              'args': <String, dynamic>{'mutateTarget': true},
            },
          ),
        );
        expect(r3.ok, isFalse);
        expect(r3.error!.reason, 'HOOK_TARGET_MUTATION_FORBIDDEN');
        await h.auditLogger.flush();
        final a3 = _lastAuditJson(h.auditSink);
        expect(a3['hookInterventions'], <Map<String, dynamic>>[
          <String, dynamic>{
            'hookName': 'arg_rewriter',
            'serviceId': 'tool_assist',
            'hookPoint': 'beforeSyscall',
            'action': 'block',
            'reason': 'HOOK_TARGET_MUTATION_FORBIDDEN',
          },
        ]);

        // 4. Stage 3.5 onTxSquash HookModifyArgs success
        final r4 = await h.gate.invoke(
          h.ctx,
          SyscallRequest(
            name: 'sys_tx_squash',
            args: const <String, dynamic>{'msg': 'commit'},
          ),
        );
        expect(r4.ok, isTrue);
        expect(r4.value?['verified'], isTrue);
        await h.auditLogger.flush();
        final a4 = _lastAuditJson(h.auditSink);
        expect(a4['hookInterventions'], <Map<String, dynamic>>[
          <String, dynamic>{
            'hookName': 'tx_rewriter',
            'serviceId': 'verification',
            'hookPoint': 'onTxSquash',
            'action': 'modify_args',
          },
        ]);
      },
    );

    test(
      'RV-002: sys_request_approval records only parent precheck hookInterventions, not inner precheckTarget interventions',
      () async {
        final h = _createHarness(
          hooks: <SyscallHook>[
            _FnSyscallHook(
              hookName: 'target_rewriter',
              onBefore: (ctx) async {
                if (ctx.syscallName == 'sys_write_protected' &&
                    ctx.isApprovalPrecheck) {
                  return HookModifyArgs(<String, dynamic>{
                    ...ctx.args,
                    'tag': 'prechecked',
                  });
                }
                return const HookAllow();
              },
            ),
          ],
        );

        h.gate.registerSyscall(
          SyscallDefinition(
            name: 'sys_write_protected',
            requiredRight: CapRight.writeCow,
            kind: 'edit',
            evaluatePolicy: (_, _) async => RingDecision.askUser,
            handler: (_) async =>
                const SyscallResult<Map<String, dynamic>>.success(
                  <String, dynamic>{'written': true},
                ),
          ),
        );

        final res = await h.gate.invoke(
          h.ctx,
          SyscallRequest(
            name: SyscallGate.requestApprovalSyscallName,
            args: const <String, dynamic>{
              'syscall': 'sys_write_protected',
              'args': <String, dynamic>{'path': 'a.txt'},
              'reason': 'Need write approval',
            },
          ),
        );
        expect(res.ok, isTrue);

        await h.auditLogger.flush();
        final audit = _lastAuditJson(h.auditSink);
        expect(audit['syscallName'], SyscallGate.requestApprovalSyscallName);
        expect(audit.containsKey('hookInterventions'), isFalse);
      },
    );
  });
}
