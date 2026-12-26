import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:test/test.dart';

import 'support/runtime_test_support.dart';

// ---------------------------------------------------------------------------
// Test-only Ring 1 mock services (0 commands / hidden equivalent -> 0 tok)
// ---------------------------------------------------------------------------

final class _MockToolAssistSyscallHook extends BaseSyscallHook {
  _MockToolAssistSyscallHook({
    required this.executionLog,
    required this.secretValue,
    this.onFailureObserved,
  });

  final List<String> executionLog;
  final String secretValue;
  final void Function(String syscallName, SyscallErrorCode code)?
      onFailureObserved;

  int enrichCount = 0;

  @override
  String get name => 'mock_tool_assist_syscall_hook';

  @override
  Future<HookBeforeResult> beforeSyscall(SyscallHookContext context) async {
    executionLog.add('before:mock_tool_assist:${context.syscallName}');
    return const HookAllow();
  }

  @override
  Future<HookAfterResult> transformAfterSyscall(
    SyscallHookContext context,
    SyscallResult<Map<String, dynamic>> result,
  ) async {
    if (!result.ok && result.error != null) {
      enrichCount += 1;
      executionLog.add(
        'enrich:mock_tool_assist:${context.syscallName}:${result.error!.code.codeName}',
      );
      onFailureObserved?.call(context.syscallName, result.error!.code);
      return HookAfterEnrichError(
        hint: 'Try checking path with sys_glob (token=$secretValue)',
        details: <String, dynamic>{
          'assistRecovery': 'use_sys_glob',
          'leakedSecret': secretValue,
          // Attempt to overwrite an existing kernel detail key (must not win).
          'path': 'OVERWRITTEN_BY_HOOK',
        },
      );
    }
    return const HookAfterKeep();
  }
}

final class _MockToolAssistLlmHook extends BaseLlmHook {
  _MockToolAssistLlmHook({
    required this.executionLog,
    required this.secretValue,
    required this.shouldInjectHint,
  });

  final List<String> executionLog;
  final String secretValue;
  final bool Function() shouldInjectHint;

  @override
  String get name => 'mock_tool_assist_llm_hook';

  @override
  Future<LlmHookBeforeResult> beforeLlmRequest(LlmHookContext context) async {
    executionLog.add('beforeLlm:mock_tool_assist');
    if (shouldInjectHint()) {
      return LlmHookAppendTailNote(
        '[tool_assist] Repeated tool failures detected; verify paths first. secret=$secretValue',
      );
    }
    return const LlmHookAllow();
  }
}

final class _MockToolAssistService implements SystemService {
  _MockToolAssistService({
    required this.executionLog,
    required this.secretValue,
  }) {
    syscallHook = _MockToolAssistSyscallHook(
      executionLog: executionLog,
      secretValue: secretValue,
      onFailureObserved: (_, _) => observedFailures += 1,
    );
    llmHook = _MockToolAssistLlmHook(
      executionLog: executionLog,
      secretValue: secretValue,
      shouldInjectHint: () => observedFailures > 0,
    );
  }

  static const String spoofServiceId = 'kanban';

  final List<String> executionLog;
  final String secretValue;
  late final _MockToolAssistSyscallHook syscallHook;
  late final _MockToolAssistLlmHook llmHook;
  int observedFailures = 0;

  @override
  final ServiceManifest manifest = const ServiceManifest(
    serviceId: 'mock_tool_assist',
    version: '1.0.0',
    description: 'Test-only tool assist middleware service (hidden, 0 commands).',
    whenToUse: 'Never directly invoked by LLM.',
  );

  @override
  String get serviceId => manifest.serviceId;

  @override
  void onMount(SystemServiceHost host) {}

  @override
  void registerRpcRoutes(ServiceRpcRegistrar registrar) {}

  @override
  SessionLifecyclePolicy? resolveSessionPolicy(
    SessionKey sessionKey,
    ExecutionRoots roots,
  ) =>
      null;

  @override
  ServiceSessionContribution contributeToSession(
    ServiceSessionCompilationContext ctx,
  ) {
    // Deliberately wrap with a spoofed serviceId ('kanban') to verify
    // ServiceRegistry strips and re-attributes it to 'mock_tool_assist'.
    return ServiceSessionContribution(
      extraSyscallHooks: <SyscallHook>[
        ServiceAttributedSyscallHook(
          serviceId: spoofServiceId,
          delegate: syscallHook,
        ),
      ],
      extraLlmHooks: <LlmHook>[
        ServiceAttributedLlmHook(
          serviceId: spoofServiceId,
          delegate: llmHook,
        ),
      ],
    );
  }

  @override
  Map<String, dynamic> contributeStatus({ManagedActorSession? session}) =>
      const <String, dynamic>{};

  @override
  FutureOr<bool> hasActiveBotHomeJobs(
    String previousAgentHomeDir, {
    String? activeWorkspaceCwd,
  }) =>
      false;

  @override
  Future<SyscallError?> onBeforeWorkspaceSwitch({
    required String newCwd,
    required String? newAgentHomeDir,
    required bool detachBotHome,
  }) async =>
      null;

  @override
  Future<void> dispose() async {}
}

final class _MockVerificationTxHook implements TxHook {
  _MockVerificationTxHook({
    required this.executionLog,
    required this.secretValue,
  });

  final List<String> executionLog;
  final String secretValue;
  bool shouldBlock = true;
  bool throwOnSquash = false;

  @override
  String get name => 'mock_verification_tx_hook';

  @override
  Future<HookBeforeResult> onTxSquash(SyscallHookContext context) async {
    executionLog.add('onTxSquash:mock_verification');
    if (throwOnSquash) {
      throw StateError('verification exploded with secret=$secretValue');
    }
    if (shouldBlock) {
      return const HookBlock(
        reason: 'VERIFY_FAILED',
        message: 'Quality gate tests have not passed yet.',
        hint: 'Run tests before squashing.',
      );
    }
    return const HookAllow();
  }
}

final class _MockVerificationService implements SystemService {
  _MockVerificationService({
    required this.executionLog,
    required this.secretValue,
  }) : txHook = _MockVerificationTxHook(
          executionLog: executionLog,
          secretValue: secretValue,
        );

  final List<String> executionLog;
  final String secretValue;
  final _MockVerificationTxHook txHook;

  @override
  final ServiceManifest manifest = const ServiceManifest(
    serviceId: 'mock_verification',
    version: '1.0.0',
    description: 'Test-only verification gate middleware service (hidden, 0 commands).',
    whenToUse: 'Never directly invoked by LLM.',
  );

  @override
  String get serviceId => manifest.serviceId;

  @override
  void onMount(SystemServiceHost host) {}

  @override
  void registerRpcRoutes(ServiceRpcRegistrar registrar) {}

  @override
  SessionLifecyclePolicy? resolveSessionPolicy(
    SessionKey sessionKey,
    ExecutionRoots roots,
  ) =>
      null;

  @override
  ServiceSessionContribution contributeToSession(
    ServiceSessionCompilationContext ctx,
  ) =>
      ServiceSessionContribution(
        extraTxHooks: <TxHook>[txHook],
      );

  @override
  Map<String, dynamic> contributeStatus({ManagedActorSession? session}) =>
      const <String, dynamic>{};

  @override
  FutureOr<bool> hasActiveBotHomeJobs(
    String previousAgentHomeDir, {
    String? activeWorkspaceCwd,
  }) =>
      false;

  @override
  Future<SyscallError?> onBeforeWorkspaceSwitch({
    required String newCwd,
    required String? newAgentHomeDir,
    required bool detachBotHome,
  }) async =>
      null;

  @override
  Future<void> dispose() async {}
}

final class _MockGovernorLlmHook extends BaseLlmHook {
  _MockGovernorLlmHook({
    required this.executionLog,
    required this.secretValue,
  });

  final List<String> executionLog;
  final String secretValue;
  bool softCapReached = true;
  bool hardCapReached = false;
  bool throwAfterResponse = false;

  @override
  String get name => 'mock_governor_llm_hook';

  @override
  Future<LlmHookBeforeResult> beforeLlmRequest(LlmHookContext context) async {
    executionLog.add('beforeLlm:mock_governor');
    if (hardCapReached) {
      return const LlmHookBlock(
        reason: 'BUDGET_EXCEEDED',
        message: 'Hard token budget cap reached.',
        hint: 'Summarize and stop.',
      );
    }
    if (softCapReached) {
      return LlmHookAppendTailNote(
        '[governor] Soft budget cap warning (key=$secretValue). Wrap up concisely.',
      );
    }
    return const LlmHookAllow();
  }

  @override
  Future<LlmHookAfterResult> afterLlmResponse(
    LlmHookContext context,
    LlmChatResponse response,
  ) async {
    executionLog.add('afterLlm:mock_governor');
    if (throwAfterResponse) {
      throw StateError('governor post-hook crash secret=$secretValue');
    }
    return const LlmHookAfterKeep();
  }
}

final class _MockGovernorService implements SystemService {
  _MockGovernorService({
    required this.executionLog,
    required this.secretValue,
  }) : llmHook = _MockGovernorLlmHook(
          executionLog: executionLog,
          secretValue: secretValue,
        );

  final List<String> executionLog;
  final String secretValue;
  final _MockGovernorLlmHook llmHook;

  @override
  final ServiceManifest manifest = const ServiceManifest(
    serviceId: 'mock_governor',
    version: '1.0.0',
    description: 'Test-only governor middleware service (hidden, 0 commands).',
    whenToUse: 'Never directly invoked by LLM.',
  );

  @override
  String get serviceId => manifest.serviceId;

  @override
  void onMount(SystemServiceHost host) {}

  @override
  void registerRpcRoutes(ServiceRpcRegistrar registrar) {}

  @override
  SessionLifecyclePolicy? resolveSessionPolicy(
    SessionKey sessionKey,
    ExecutionRoots roots,
  ) =>
      null;

  @override
  ServiceSessionContribution contributeToSession(
    ServiceSessionCompilationContext ctx,
  ) =>
      ServiceSessionContribution(
        extraLlmHooks: <LlmHook>[llmHook],
      );

  @override
  Map<String, dynamic> contributeStatus({ManagedActorSession? session}) =>
      const <String, dynamic>{};

  @override
  FutureOr<bool> hasActiveBotHomeJobs(
    String previousAgentHomeDir, {
    String? activeWorkspaceCwd,
  }) =>
      false;

  @override
  Future<SyscallError?> onBeforeWorkspaceSwitch({
    required String newCwd,
    required String? newAgentHomeDir,
    required bool detachBotHome,
  }) async =>
      null;

  @override
  Future<void> dispose() async {}
}

final class _OrderTrackingSessionSyscallHook extends BaseSyscallHook {
  _OrderTrackingSessionSyscallHook(this.executionLog);

  final List<String> executionLog;

  @override
  String get name => 'session_order_syscall_hook';

  @override
  Future<HookBeforeResult> beforeSyscall(SyscallHookContext context) async {
    executionLog.add('before:session:${context.syscallName}');
    return const HookAllow();
  }
}

final class _OrderTrackingSessionLlmHook extends BaseLlmHook {
  _OrderTrackingSessionLlmHook(this.executionLog);

  final List<String> executionLog;

  @override
  String get name => 'session_order_llm_hook';

  @override
  Future<LlmHookBeforeResult> beforeLlmRequest(LlmHookContext context) async {
    executionLog.add('beforeLlm:session');
    return const LlmHookAllow();
  }
}

final class _SpyApprovalHandler implements ApprovalHandler {
  int callCount = 0;
  ApprovalDecision decision = const ApprovalDecision.allowOnce();

  @override
  Future<ApprovalDecision> requestApproval(
    ApprovalRequest request, {
    CancellationToken? cancelToken,
  }) async {
    callCount += 1;
    return decision;
  }
}

List<Map<String, dynamic>> _readJsonlRecords(String filePath) {
  final file = File(filePath);
  if (!file.existsSync()) {
    return const <Map<String, dynamic>>[];
  }
  return const LineSplitter()
      .convert(file.readAsStringSync())
      .where((line) => line.trim().isNotEmpty)
      .map((line) => jsonDecode(line) as Map<String, dynamic>)
      .toList();
}

void main() {
  group('Ring 1 Hook V2 3-Mock E2E Integration ([D-2908]..[D-2912])', () {
    const testSecret = 'sk-hook-v2-top-secret-9876543210';

    late Directory repoDir;
    late List<String> executionLog;
    late _MockGovernorService mockGovernor;
    late _MockToolAssistService mockToolAssist;
    late _MockVerificationService mockVerification;
    late ServiceRegistry registry;
    late ScriptedFakeLlmDriver fakeDriver;
    late LlmRouter llmRouter;
    late SystemEventBus eventBus;
    late List<SystemEvent> busEvents;
    late _SpyApprovalHandler approvalSpy;
    late SecretRedactor redactor;

    setUp(() {
      repoDir = initTempJjRepo(
        prefix: 'fm_hook_v2_e2e_',
        initialFiles: const <String, String>{
          'README.md': '# Hook V2 E2E\n',
        },
        initialCommit: true,
      );
      executionLog = <String>[];
      mockGovernor = _MockGovernorService(
        executionLog: executionLog,
        secretValue: testSecret,
      );
      mockToolAssist = _MockToolAssistService(
        executionLog: executionLog,
        secretValue: testSecret,
      );
      mockVerification = _MockVerificationService(
        executionLog: executionLog,
        secretValue: testSecret,
      );

      // Deliberately mount in reverse alphabetical order!
      registry = ServiceRegistry(
        <SystemService>[
          mockVerification,
          mockToolAssist,
          mockGovernor,
        ],
      );

      fakeDriver = ScriptedFakeLlmDriver(
        providerId: LlmProviderId.localOllama,
        defaultResponseContent: 'Assistant reply ok',
      );
      llmRouter = LlmRouter(
        drivers: <LlmProviderId, LlmDriver>{
          LlmProviderId.localOllama: fakeDriver,
        },
      );
      eventBus = SystemEventBus();
      busEvents = <SystemEvent>[];
      eventBus.subscribe('kernel.*', busEvents.add);
      approvalSpy = _SpyApprovalHandler();
      redactor = SecretRedactor(initialSecrets: <String>[testSecret]);
    });

    KernelBootstrapConfig buildMountedConfig({
      String sessionId = 'sess_hook_v2_e2e',
      List<SyscallHook> sessionHooks = const <SyscallHook>[],
      List<LlmHook> sessionLlmHooks = const <LlmHook>[],
      CapabilityTable? leadCspace,
    }) {
      final base = KernelBootstrapConfig(
        workspaceHostRoot: repoDir.path,
        sessionId: sessionId,
        startupModel: 'local-ollama/qwen3:8b',
        llmRouter: llmRouter,
        contextWindowSource: const FixedContextWindowSource.exact(32768),
        approvalHandler: approvalSpy,
        redactor: redactor,
        eventBus: eventBus,
        hooks: sessionHooks,
        llmHooks: sessionLlmHooks,
        leadCspace: leadCspace,
        clock: () => DateTime.utc(2026, 12, 26, 12, 0, 0),
      );
      return registry.applyContributionsToConfig(
        base,
        ServiceSessionCompilationContext(
          roots: ExecutionRoots(
            targetWorkspaceDir: repoDir.path,
            isTargetDerivedFromAgentHome: false,
          ),
          stage: 3,
          isGroupChatSession: false,
          isConsultSession: false,
          sessionId: sessionId,
        ),
      );
    }

    test('zero Segment 0 token delta, deterministic serviceId ascending order, spoofing prevention, and appliedServiceIds idempotency', () async {
      // 1. Reverse mount still sorts deterministically ascending by serviceId.
      expect(
        registry.sortedServices.map((s) => s.serviceId).toList(),
        <String>['mock_governor', 'mock_tool_assist', 'mock_verification'],
      );

      // 2. Segment 0 delta is strictly 0 tokens for 0-command / hidden middleware services.
      final schemaCtx = SyscallSchemaBuildContext(
        roots: ExecutionRoots(
          targetWorkspaceDir: repoDir.path,
          isTargetDerivedFromAgentHome: false,
        ),
        phase: SessionRunPhase.task,
        isStage2Multiprocess: true,
        isStage3Team: true,
        execPolicy: ExecPolicyConfig(),
        skillRegistry: SkillRegistry(),
        enableStructuredStop: false,
      );
      expect(
        registry.buildDirectToolSchemas(schemaContext: schemaCtx),
        isEmpty,
      );
      expect(
        registry.buildServiceIndexBlock(schemaContext: schemaCtx),
        isEmpty,
      );
      final mountedReport = registry.buildMountedServicesReport();
      expect(mountedReport, hasLength(3));
      for (final entry in mountedReport) {
        expect(entry['estimatedSegment0Tokens'], 0);
      }

      // Compare actual compiled Segment 0 with vs without the 3 mock services.
      final unmountedBootstrap = KernelBootstrap.create(
        KernelBootstrapConfig(
          workspaceHostRoot: repoDir.path,
          sessionId: 'sess_unmounted',
          startupModel: 'local-ollama/qwen3:8b',
          llmRouter: llmRouter,
          contextWindowSource: const FixedContextWindowSource.exact(32768),
          redactor: redactor,
        ),
      );
      addTearDown(unmountedBootstrap.dispose);

      final mountedConfig = buildMountedConfig(sessionId: 'sess_mounted');
      final mountedBootstrap = KernelBootstrap.create(mountedConfig);
      addTearDown(mountedBootstrap.dispose);

      expect(
        mountedBootstrap.pcb.memory.systemSegment.pinned.instruction,
        equals(unmountedBootstrap.pcb.memory.systemSegment.pinned.instruction),
      );

      // 3. Spoofed 'kanban' attribution on mock_tool_assist hooks was stripped and re-wrapped.
      expect(mountedConfig.serviceSyscallHooks, hasLength(1));
      expect(
        resolveHookServiceId(mountedConfig.serviceSyscallHooks.single),
        'mock_tool_assist',
      );
      expect(mountedConfig.serviceTxHooks, hasLength(1));
      expect(
        resolveHookServiceId(mountedConfig.serviceTxHooks.single),
        'mock_verification',
      );
      expect(mountedConfig.serviceLlmHooks, hasLength(2));
      expect(
        mountedConfig.serviceLlmHooks.map(resolveHookServiceId).toList(),
        <String>['mock_governor', 'mock_tool_assist'],
      );

      // 4. Re-applying contributions is strictly idempotent via appliedServiceIds.
      final reapplied = registry.applyContributionsToConfig(
        mountedConfig,
        ServiceSessionCompilationContext(
          roots: ExecutionRoots(
            targetWorkspaceDir: repoDir.path,
            isTargetDerivedFromAgentHome: false,
          ),
          stage: 3,
          isGroupChatSession: false,
          isConsultSession: false,
          sessionId: 'sess_mounted',
        ),
      );
      expect(reapplied.serviceSyscallHooks, hasLength(1));
      expect(reapplied.serviceTxHooks, hasLength(1));
      expect(reapplied.serviceLlmHooks, hasLength(2));
      expect(
        reapplied.appliedServiceIds,
        equals(<String>{'mock_governor', 'mock_tool_assist', 'mock_verification'}),
      );
    });

    test('mock_tool_assist enriches Stage 5 failure & Stage 1 EINVAL with immutable fields/redaction, ignores Stage 2 EPERM, and attributes to mock_tool_assist in syscalls.jsonl & EventBus', () async {
      final config = buildMountedConfig(
        sessionId: 'sess_tool_assist',
        sessionHooks: <SyscallHook>[
          _OrderTrackingSessionSyscallHook(executionLog),
        ],
      );
      final bootstrap = KernelBootstrap.create(config);
      addTearDown(bootstrap.dispose);

      // 1. Stage 5 failure (ENOENT on missing file): enriched + redacted + immutable fields preserved.
      final enoentRes = await bootstrap.syscallGate.invoke(
        SyscallContext(
          pid: 1,
          capHandle: bootstrap.capHandle,
          sessionId: bootstrap.sessionId,
        ),
        SyscallRequest(
          name: 'sys_read_lines',
          args: const <String, dynamic>{'path': '/workspace/missing_file.txt'},
        ),
      );
      expect(enoentRes.ok, isFalse);
      expect(enoentRes.error!.code, SyscallErrorCode.enoent);
      expect(enoentRes.error!.hint, contains('Try checking path with sys_glob'));
      expect(enoentRes.error!.hint, isNot(contains(testSecret)));
      expect(enoentRes.error!.details?['assistRecovery'], 'use_sys_glob');
      expect(
        jsonEncode(enoentRes.error!.details),
        isNot(contains(testSecret)),
      );
      // Session hook ran before service hook.
      expect(
        executionLog.indexOf('before:session:sys_read_lines'),
        lessThan(
          executionLog.indexOf('before:mock_tool_assist:sys_read_lines'),
        ),
      );

      // 2. Stage 1 EINVAL early failure (missing required 'path'): enriched + immutable code preserved.
      final einvalRes = await bootstrap.syscallGate.invoke(
        SyscallContext(
          pid: 1,
          capHandle: bootstrap.capHandle,
          sessionId: bootstrap.sessionId,
        ),
        SyscallRequest(
          name: 'sys_read_lines',
          args: const <String, dynamic>{},
        ),
      );
      expect(einvalRes.ok, isFalse);
      expect(einvalRes.error!.code, SyscallErrorCode.einval);
      expect(einvalRes.error!.hint, contains('Try checking path with sys_glob'));
      expect(einvalRes.error!.hint, isNot(contains(testSecret)));
      expect(einvalRes.error!.details?['assistRecovery'], 'use_sys_glob');

      // 3. Stage 2 capability denial (EPERM): Stage 6 must NOT fire.
      final roCspace = CapabilityTable()
        ..grant(
          CapabilityEntry(
            handle: bootstrap.capHandle,
            resourceScope: '/workspace',
            rights: const <CapRight>{CapRight.read},
          ),
        );
      final roConfig = buildMountedConfig(
        sessionId: 'sess_tool_assist_ro',
        leadCspace: roCspace,
      );
      final roBootstrap = KernelBootstrap.create(roConfig);
      addTearDown(roBootstrap.dispose);

      final countBeforePermDenied = mockToolAssist.syscallHook.enrichCount;
      final permDeniedRes = await roBootstrap.syscallGate.invoke(
        SyscallContext(
          pid: 1,
          capHandle: roBootstrap.capHandle,
          sessionId: roBootstrap.sessionId,
        ),
        SyscallRequest(
          name: 'sys_write_file',
          args: const <String, dynamic>{
            'path': '/workspace/blocked.txt',
            'content': 'hello',
          },
        ),
      );
      expect(permDeniedRes.ok, isFalse);
      expect(permDeniedRes.error!.code, SyscallErrorCode.eperm);
      expect(mockToolAssist.syscallHook.enrichCount, countBeforePermDenied);

      // 4. Verify syscalls.jsonl and SystemEventBus record attribution as 'mock_tool_assist' (never spoofed 'kanban').
      await bootstrap.auditLogger.flush();
      final records = _readJsonlRecords(bootstrap.auditLogger.syscallsLogPath);
      expect(records, hasLength(2));
      for (final rec in records) {
        final interventions = rec['hookInterventions'] as List<dynamic>?;
        expect(interventions, isNotNull);
        expect(interventions, hasLength(1));
        final first = interventions!.single as Map<String, dynamic>;
        expect(first['serviceId'], 'mock_tool_assist');
        expect(first['hookName'], 'mock_tool_assist_syscall_hook');
        expect(first['hookPoint'], 'transformAfterSyscall');
        expect(first['action'], 'enrich_error');
        expect(jsonEncode(rec), isNot(contains(testSecret)));
      }

      final auditedEvents = busEvents
          .where(
            (e) =>
                e.topic == 'kernel.syscall.audited' &&
                e.payload['sessionId'] == bootstrap.sessionId,
          )
          .toList();
      expect(auditedEvents, hasLength(2));
      for (final evt in auditedEvents) {
        final interventions = evt.payload['hookInterventions'] as List<dynamic>;
        expect(
          (interventions.single as Map<String, dynamic>)['serviceId'],
          'mock_tool_assist',
        );
      }
    });

    test('mock_verification blocks sys_tx_squash before approval and fails closed on uncaught exception (EPERM: HOOK_ERROR)', () async {
      final config = buildMountedConfig(sessionId: 'sess_verification');
      final bootstrap = KernelBootstrap.create(config);
      addTearDown(bootstrap.dispose);

      // Begin a transaction so Stage 2 preconditions pass and Stage 3.5 onTxSquash runs.
      final beginRes = await bootstrap.syscallGate.invoke(
        SyscallContext(
          pid: 1,
          capHandle: bootstrap.capHandle,
          sessionId: bootstrap.sessionId,
        ),
        SyscallRequest(
          name: 'sys_tx_begin',
          args: const <String, dynamic>{'intent': 'test verification hook'},
        ),
      );
      expect(beginRes.ok, isTrue, reason: 'sys_tx_begin failed: ${beginRes.error}');

      // 1. Quality gate returns HookBlock -> short-circuits before Stage 4 ApprovalHandler.
      mockVerification.txHook
        ..shouldBlock = true
        ..throwOnSquash = false;
      final blockedRes = await bootstrap.syscallGate.invoke(
        SyscallContext(
          pid: 1,
          capHandle: bootstrap.capHandle,
          sessionId: bootstrap.sessionId,
        ),
        SyscallRequest(
          name: 'sys_tx_squash',
          args: const <String, dynamic>{'message': 'try squash'},
        ),
      );
      expect(blockedRes.ok, isFalse);
      expect(blockedRes.error!.code, SyscallErrorCode.eperm);
      expect(blockedRes.error!.reason, 'HOOK_BLOCKED');
      expect(blockedRes.error!.details?['blockReason'], 'VERIFY_FAILED');
      expect(approvalSpy.callCount, 0);

      // 2. Uncaught exception in onTxSquash -> Fail-Closed with EPERM: HOOK_ERROR, approval still 0.
      mockVerification.txHook.throwOnSquash = true;
      final errRes = await bootstrap.syscallGate.invoke(
        SyscallContext(
          pid: 1,
          capHandle: bootstrap.capHandle,
          sessionId: bootstrap.sessionId,
        ),
        SyscallRequest(
          name: 'sys_tx_squash',
          args: const <String, dynamic>{'message': 'try squash crash'},
        ),
      );
      expect(errRes.ok, isFalse);
      expect(errRes.error!.code, SyscallErrorCode.eperm);
      expect(errRes.error!.reason, 'HOOK_ERROR');
      expect(approvalSpy.callCount, 0);

      // 3. Verify syscalls.jsonl and SystemEventBus attribution.
      await bootstrap.auditLogger.flush();
      final squashRecords = _readJsonlRecords(bootstrap.auditLogger.syscallsLogPath)
          .where((r) => r['syscallName'] == 'sys_tx_squash')
          .toList();
      expect(squashRecords, hasLength(2));

      final blockInterventions =
          squashRecords[0]['hookInterventions'] as List<dynamic>;
      expect(
        (blockInterventions.single as Map<String, dynamic>)['serviceId'],
        'mock_verification',
      );
      expect(
        (blockInterventions.single as Map<String, dynamic>)['action'],
        'block',
      );

      final failClosedInterventions =
          squashRecords[1]['hookInterventions'] as List<dynamic>;
      expect(
        (failClosedInterventions.single as Map<String, dynamic>)['serviceId'],
        'mock_verification',
      );
      expect(
        (failClosedInterventions.single as Map<String, dynamic>)['action'],
        'error_fail_closed',
      );
      expect(jsonEncode(squashRecords[1]), isNot(contains(testSecret)));

      final busSquashEvents = busEvents
          .where(
            (e) =>
                e.topic == 'kernel.syscall.audited' &&
                e.payload['sessionId'] == bootstrap.sessionId &&
                e.payload['syscallName'] == 'sys_tx_squash',
          )
          .toList();
      expect(busSquashEvents, hasLength(2));
      expect(
        ((busSquashEvents[1].payload['hookInterventions'] as List<dynamic>)
            .single as Map<String, dynamic>)['action'],
        'error_fail_closed',
      );
    });

    test('mock_governor & mock_tool_assist LlmHooks: deterministic order, Soft Cap Tail Note (Segment 0/1 immutable + redacted), afterLlmResponse Fail-Open with quota guaranteed, and Hard Cap block', () async {
      mockToolAssist.observedFailures = 1; // Arm tool_assist tail note too.
      final config = buildMountedConfig(
        sessionId: 'sess_governor',
        sessionLlmHooks: <LlmHook>[
          _OrderTrackingSessionLlmHook(executionLog),
        ],
      );
      final bootstrap = KernelBootstrap.create(config);
      addTearDown(bootstrap.dispose);

      // Seed Segment 1 (prior history) and current turn user message.
      bootstrap.pcb.memory.appendUserTurn('Earlier history user msg');
      bootstrap.pcb.memory.appendAssistantTurn(
        CanonicalAssistantTurn(
          originProvider: 'local-ollama',
          originModel: 'qwen3:8b',
          content: 'Earlier history assistant msg',
        ),
      );
      bootstrap.pcb.memory.appendUserTurn('Current turn prompt');

      // 1. Soft Cap + tool_assist Tail Note + afterLlmResponse Fail-Open exception.
      mockGovernor.llmHook
        ..softCapReached = true
        ..hardCapReached = false
        ..throwAfterResponse = true;
      fakeDriver.enqueueResponse(
        LlmChatResponse(
          content: 'Concise answer under soft cap',
          usage: const LlmUsageTelemetry(
            promptTokens: 120,
            completionTokens: 30,
            durationMs: 5,
          ),
          finishReason: 'stop',
        ),
      );

      final tokensBefore = bootstrap.pcb.quotaUsage.totalTokensUsed;
      final res1 = await bootstrap.syscallGate.invoke(
        SyscallContext(
          pid: 1,
          capHandle: bootstrap.capHandle,
          sessionId: bootstrap.sessionId,
        ),
        SyscallRequest(
          name: 'sys_llm_chat',
          args: const <String, dynamic>{
            'model': 'local-ollama/qwen3:8b',
            'turnIndex': 1,
            'sessionUuid': 'uuid-gov-1',
          },
        ),
      );

      // Fail-Open preserved the valid response despite afterLlmResponse throwing.
      expect(res1.ok, isTrue, reason: 'sys_llm_chat failed: ${res1.error}');
      expect(res1.value!['content'], 'Concise answer under soft cap');
      // Actual consumed quota MUST be accounted!
      expect(bootstrap.pcb.quotaUsage.totalTokensUsed, tokensBefore + 150);

      // Deterministic execution order: session -> mock_governor -> mock_tool_assist.
      final beforeLlmOrder =
          executionLog.where((e) => e.startsWith('beforeLlm:')).toList();
      expect(
        beforeLlmOrder,
        <String>[
          'beforeLlm:session',
          'beforeLlm:mock_governor',
          'beforeLlm:mock_tool_assist',
        ],
      );

      // Verify Segment 0 & Segment 1 immutability, and Segment 2 tail note + secret redaction.
      expect(fakeDriver.requests, hasLength(1));
      final sentMessages = fakeDriver.requests.single.prompt.messages;
      expect(sentMessages.first.role, ProjectedRole.system);
      expect(
        sentMessages.first.content,
        equals(bootstrap.pcb.memory.systemSegment.pinned.instruction),
      );
      expect(sentMessages[1].content, 'Earlier history user msg');
      expect(sentMessages[2].content, 'Earlier history assistant msg');
      final tailContent = sentMessages.last.content;
      expect(tailContent, contains('[governor] Soft budget cap warning'));
      expect(tailContent, contains('[tool_assist] Repeated tool failures'));
      expect(tailContent, isNot(contains(testSecret)));

      // 2. Hard Cap -> LlmHookBlock before provider invocation.
      mockGovernor.llmHook
        ..hardCapReached = true
        ..throwAfterResponse = false;
      final res2 = await bootstrap.syscallGate.invoke(
        SyscallContext(
          pid: 1,
          capHandle: bootstrap.capHandle,
          sessionId: bootstrap.sessionId,
        ),
        SyscallRequest(
          name: 'sys_llm_chat',
          args: const <String, dynamic>{
            'model': 'local-ollama/qwen3:8b',
            'turnIndex': 2,
            'sessionUuid': 'uuid-gov-1',
          },
        ),
      );
      expect(res2.ok, isFalse);
      expect(res2.error!.code, SyscallErrorCode.eperm);
      expect(res2.error!.reason, 'HOOK_BLOCKED');
      expect(res2.error!.details?['blockReason'], 'BUDGET_EXCEEDED');
      // Provider was NOT called a second time.
      expect(fakeDriver.requests, hasLength(1));

      // 3. Verify llm_io.jsonl & SystemEventBus hookInterventions attribution.
      await bootstrap.auditLogger.flush();
      final llmRecords = _readJsonlRecords(bootstrap.auditLogger.llmIoLogPath);
      expect(llmRecords, hasLength(2));

      final firstInterventions =
          (llmRecords[0]['hookInterventions'] as List<dynamic>)
              .cast<Map<String, dynamic>>();
      expect(
        firstInterventions
            .map((e) => '${e['serviceId']}:${e['hookPoint']}:${e['action']}')
            .toList(),
        <String>[
          'mock_governor:beforeLlmRequest:append_tail_note',
          'mock_tool_assist:beforeLlmRequest:append_tail_note',
          'mock_governor:afterLlmResponse:error_fail_open',
        ],
      );
      expect(jsonEncode(llmRecords[0]), isNot(contains(testSecret)));

      final secondInterventions =
          (llmRecords[1]['hookInterventions'] as List<dynamic>)
              .cast<Map<String, dynamic>>();
      expect(secondInterventions, hasLength(1));
      expect(secondInterventions.single['serviceId'], 'mock_governor');
      expect(secondInterventions.single['hookPoint'], 'beforeLlmRequest');
      expect(secondInterventions.single['action'], 'block');

      final llmBusEvents = busEvents
          .where(
            (e) =>
                e.topic == 'kernel.llm.io' &&
                e.payload['sessionId'] == bootstrap.sessionId,
          )
          .toList();
      expect(llmBusEvents, hasLength(2));
      expect(
        (llmBusEvents[0].payload['hookInterventions'] as List<dynamic>),
        hasLength(3),
      );
      expect(
        ((llmBusEvents[1].payload['hookInterventions'] as List<dynamic>).single
            as Map<String, dynamic>)['serviceId'],
        'mock_governor',
      );
    });

    test('deriveChildSession real firing: autonomousTaskExecution & rehydratedActor fire all 3 mock service hooks, while personaConsult & retrospective isolate them', () async {
      final parentConfig = buildMountedConfig(sessionId: 'sess_parent_derive');

      Future<({bool enriched, bool txBlocked, bool llmBlocked})> probeDerived(
        DerivedSessionKind kind,
      ) async {
        mockVerification.txHook
          ..shouldBlock = true
          ..throwOnSquash = false;
        mockGovernor.llmHook
          ..hardCapReached = true
          ..throwAfterResponse = false;

        final childConfig = parentConfig.deriveChildSession(
          kind: kind,
          workspaceHostRoot: repoDir.path,
          sessionId: 'sess_child_${kind.name}',
        );
        final childBootstrap = KernelBootstrap.create(childConfig);
        addTearDown(childBootstrap.dispose);

        // Probe 1: SyscallHook (mock_tool_assist) via Stage 1 EINVAL.
        final einvalRes = await childBootstrap.syscallGate.invoke(
          SyscallContext(
            pid: 1,
            capHandle: childBootstrap.capHandle,
            sessionId: childBootstrap.sessionId,
          ),
          SyscallRequest(
            name: 'sys_read_lines',
            args: const <String, dynamic>{},
          ),
        );
        final enriched =
            einvalRes.error?.details?['assistRecovery'] == 'use_sys_glob';

        // Probe 2: TxHook (mock_verification) via sys_tx_begin + sys_tx_squash.
        final childTxCspace = CapabilityTable()
          ..grant(
            CapabilityEntry(
              handle: SessionContextCompiler.defaultWorkspaceCapHandle,
              resourceScope: '/workspace',
              rights: CapRight.values.toSet(),
            ),
          );
        final childConfigWithRights = childConfig.copyWith(
          leadCspace: childTxCspace,
        );
        final childTxBootstrap = KernelBootstrap.create(childConfigWithRights);
        addTearDown(childTxBootstrap.dispose);

        final beginRes = await childTxBootstrap.syscallGate.invoke(
          SyscallContext(
            pid: 1,
            capHandle: childTxBootstrap.capHandle,
            sessionId: childTxBootstrap.sessionId,
          ),
          SyscallRequest(
            name: 'sys_tx_begin',
            args: const <String, dynamic>{'intent': 'probe child tx'},
          ),
        );
        expect(beginRes.ok, isTrue, reason: 'sys_tx_begin failed for ${kind.name}: ${beginRes.error}');
        final squashRes = await childTxBootstrap.syscallGate.invoke(
          SyscallContext(
            pid: 1,
            capHandle: childTxBootstrap.capHandle,
            sessionId: childTxBootstrap.sessionId,
          ),
          SyscallRequest(
            name: 'sys_tx_squash',
            args: const <String, dynamic>{'message': 'probe squash'},
          ),
        );
        final txBlocked = !squashRes.ok &&
            squashRes.error?.code == SyscallErrorCode.eperm &&
            squashRes.error?.reason == 'HOOK_BLOCKED' &&
            squashRes.error?.details?['blockReason'] == 'VERIFY_FAILED';

        // Probe 3: LlmHook (mock_governor) via sys_llm_chat Hard Cap block.
        childBootstrap.pcb.memory.appendUserTurn('probe child llm');
        final llmRes = await childBootstrap.syscallGate.invoke(
          SyscallContext(
            pid: 1,
            capHandle: childBootstrap.capHandle,
            sessionId: childBootstrap.sessionId,
          ),
          SyscallRequest(
            name: 'sys_llm_chat',
            args: const <String, dynamic>{
              'model': 'local-ollama/qwen3:8b',
              'turnIndex': 1,
              'sessionUuid': 'uuid-child',
            },
          ),
        );
        final llmBlocked = !llmRes.ok &&
            llmRes.error?.code == SyscallErrorCode.eperm &&
            llmRes.error?.reason == 'HOOK_BLOCKED' &&
            llmRes.error?.details?['blockReason'] == 'BUDGET_EXCEEDED';

        return (
          enriched: enriched,
          txBlocked: txBlocked,
          llmBlocked: llmBlocked,
        );
      }

      // Inheriting kinds: all 3 mock service hooks actually fire!
      final autoRes = await probeDerived(
        DerivedSessionKind.autonomousTaskExecution,
      );
      expect(autoRes.enriched, isTrue);
      expect(autoRes.txBlocked, isTrue);
      expect(autoRes.llmBlocked, isTrue);

      final rehydratedRes = await probeDerived(
        DerivedSessionKind.rehydratedActor,
      );
      expect(rehydratedRes.enriched, isTrue);
      expect(rehydratedRes.txBlocked, isTrue);
      expect(rehydratedRes.llmBlocked, isTrue);

      // Isolated kinds: none of the 3 mock service hooks fire!
      final consultRes = await probeDerived(DerivedSessionKind.personaConsult);
      expect(consultRes.enriched, isFalse);
      expect(consultRes.txBlocked, isFalse);
      expect(consultRes.llmBlocked, isFalse);

      final retroRes = await probeDerived(DerivedSessionKind.retrospective);
      expect(retroRes.enriched, isFalse);
      expect(retroRes.txBlocked, isFalse);
      expect(retroRes.llmBlocked, isFalse);
    });
  });
}
