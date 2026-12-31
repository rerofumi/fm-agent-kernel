import 'dart:async';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

class _NoOpSyscallHook extends BaseSyscallHook {
  _NoOpSyscallHook([this.name = 'noop_test_hook']);

  @override
  final String name;
}

class _NoOpTxHook implements TxHook {
  _NoOpTxHook([this.name = 'noop_tx_hook']);

  @override
  final String name;

  @override
  Future<HookBeforeResult> onTxSquash(SyscallHookContext context) async =>
      const HookAllow();
}

class _NoOpLlmHook extends BaseLlmHook {
  _NoOpLlmHook([this.name = 'noop_llm_hook']);

  @override
  final String name;
}

final class _HookContributingService implements SystemService {
  _HookContributingService({
    required String serviceId,
    required this.contribution,
  }) : manifest = ServiceManifest(
          serviceId: serviceId,
          version: '1.0.0',
          description: 'Test hook-contributing service $serviceId',
          whenToUse: 'Unit tests only.',
        );

  @override
  final ServiceManifest manifest;

  final ServiceSessionContribution contribution;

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
      contribution;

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

void main() {
  group('KernelBootstrapConfig.deriveChildSession ([D-1917])', () {
    KernelBootstrapConfig buildRichParentConfig() {
      final repoLockRegistry = JjRepositoryLockRegistry();
      final queue = ProviderExecutionQueue();
      final modelPolicy = ModelPolicy(
        config: ModelsConfig(),
        envLoader: LlmEnvLoader(
          processEnvironment: const <String, String>{},
          currentDirectoryPath: '/tmp/parent_ws',
        ),
      );
      final execPolicy = ExecPolicyConfig();
      DateTime fakeClock() => DateTime.utc(2026, 12, 17, 12, 0, 0);

      return KernelBootstrapConfig(
        workspaceHostRoot: '/tmp/parent_ws',
        agentHomeDir: '/tmp/bot_home',
        personaId: 'lead',
        sessionId: 'parent-session-1',
        sessionUuid: 'uuid-parent-1',
        jjWorkspaceName: 'ws-parent',
        jjWorkspaceRoot: '/tmp/parent_ws_jj',
        jjExecutable: 'jj-custom',
        startupModel: 'openai/gpt-5.4',
        startupFallbackModel: 'gemini/gemini-2.5-pro',
        startupReasoningEffort: 'high',
        localOllamaBaseUrl: 'http://127.0.0.1:11434',
        ollamaCloudBaseUrl: 'https://ollama-cloud.example',
        openRouterBaseUrl: 'https://openrouter.example',
        openAiBaseUrl: 'https://openai.example',
        geminiBaseUrl: 'https://gemini.example',
        nousPortalBaseUrl: 'https://nous.example',
        openAiCompatBaseUrl: 'https://compat.example',
        keepAlive: '30m',
        requestTimeout: const Duration(seconds: 90),
        modelPolicy: modelPolicy,
        execPolicy: execPolicy,
        enableStage2Multiprocess: true,
        enableStage3Team: true,
        enableStructuredStopSyscalls: true,
        isGroupChatSession: true,
        executionPriority: ExecutionPriority.normal,
        maxStepsPerTurn: 120,
        maxStepsPerTurnProvider: () => 120,
        skillsDirs: const <String>['/tmp/skills_a', '/tmp/skills_b'],
        skillsDirEnv: '/tmp/skills_env',
        mcpServers: <McpServerSpec>[
          McpServerSpec(name: 'demo', command: 'echo'),
        ],
        repoLockRegistry: repoLockRegistry,
        providerExecutionQueue: queue,
        hooks: <SyscallHook>[_NoOpSyscallHook()],
        onLlmStreamEvent: (_, _, _) {},
        onProcessLlmStreamEvent: (_, _, _, {pid = 1}) {},
        onPagingReport: (_, {pid = 1}) {},
        clock: fakeClock,
      );
    }

    test('personaConsult inherits all 7 provider URLs & runtime infra while clearing startupReasoningEffort and parent hooks', () {
      final parent = buildRichParentConfig();
      final consult = parent.deriveChildSession(
        kind: DerivedSessionKind.personaConsult,
        personaId: 'security_expert',
        quota: const ResourceQuota(
          maxTotalTokens: 16000,
          maxSyscallCountPerTurn: 12,
        ),
        maxStepsPerTurn: 6,
      );

      // All 7 provider URLs and modelRuntime infra inherited automatically.
      expect(consult.localOllamaBaseUrl, parent.localOllamaBaseUrl);
      expect(consult.ollamaCloudBaseUrl, parent.ollamaCloudBaseUrl);
      expect(consult.openRouterBaseUrl, parent.openRouterBaseUrl);
      expect(consult.openAiBaseUrl, parent.openAiBaseUrl);
      expect(consult.geminiBaseUrl, parent.geminiBaseUrl);
      expect(consult.nousPortalBaseUrl, parent.nousPortalBaseUrl);
      expect(consult.openAiCompatBaseUrl, parent.openAiCompatBaseUrl);
      expect(consult.startupModel, parent.startupModel);
      expect(consult.startupFallbackModel, parent.startupFallbackModel);
      expect(consult.keepAlive, parent.keepAlive);
      expect(consult.requestTimeout, parent.requestTimeout);
      expect(consult.modelPolicy, same(parent.modelPolicy));

      // [D-1007] special rule: startupReasoningEffort MUST be cleared for personaConsult.
      expect(consult.startupReasoningEffort, isNull);

      // Shared daemon infra inherited.
      expect(consult.repoLockRegistry, same(parent.repoLockRegistry));
      expect(
        consult.providerExecutionQueue,
        same(parent.providerExecutionQueue),
      );
      expect(consult.jjExecutable, parent.jjExecutable);
      expect(consult.skillsDirs, parent.skillsDirs);
      expect(consult.skillsDirEnv, parent.skillsDirEnv);
      expect(consult.execPolicy, same(parent.execPolicy));
      expect(consult.clock, same(parent.clock));

      // Consult-specific isolation & enforced policies.
      expect(consult.personaId, 'security_expert');
      expect(consult.isConsultSession, isTrue);
      expect(consult.isGroupChatSession, isFalse);
      expect(consult.enableStage2Multiprocess, isFalse);
      expect(consult.enableStage3Team, isFalse);
      expect(consult.enableStructuredStopSyscalls, isFalse);
      expect(consult.executionPriority, ExecutionPriority.high);
      expect(consult.maxStepsPerTurn, 6);
      expect(consult.maxStepsPerTurnProvider, isNull);
      expect(consult.mcpServers, isEmpty);

      // Parent mutable session state cleanly reset.
      expect(consult.sessionId, isNull);
      expect(consult.sessionUuid, isNull);
      expect(consult.jjWorkspaceName, isNull);
      expect(consult.jjWorkspaceRoot, isNull);
      expect(consult.initialJjTxContext, isNull);
      expect(consult.hooks, isEmpty);
      expect(consult.llmHooks, isEmpty);
      expect(consult.txHooks, isEmpty);
      expect(consult.onLlmStreamEvent, isNull);
      expect(consult.onProcessLlmStreamEvent, isNull);
      expect(consult.onPagingReport, isNull);
    });

    test('retrospective inherits all 7 provider URLs, sets low priority and Stage 1, and isolates hooks/MCP', () {
      final parent = buildRichParentConfig();
      final retro = parent.deriveChildSession(
        kind: DerivedSessionKind.retrospective,
        workspaceHostRoot: '/tmp/ws-retro-1',
        jjWorkspaceName: 'ws-retro-1',
        jjWorkspaceRoot: '/tmp/ws-retro-1',
      );

      expect(retro.openAiBaseUrl, parent.openAiBaseUrl);
      expect(retro.geminiBaseUrl, parent.geminiBaseUrl);
      expect(retro.nousPortalBaseUrl, parent.nousPortalBaseUrl);
      expect(retro.startupReasoningEffort, 'high');
      expect(retro.runPhaseOverride, SessionRunPhase.retrospective);
      expect(retro.executionPriority, ExecutionPriority.low);
      expect(retro.enableStage2Multiprocess, isFalse);
      expect(retro.enableStage3Team, isFalse);
      expect(retro.isConsultSession, isFalse);
      expect(retro.isGroupChatSession, isFalse);
      expect(retro.hooks, isEmpty);
      expect(retro.mcpServers, isEmpty);
      expect(retro.jjWorkspaceName, 'ws-retro-1');
    });

    test('autonomousTaskExecution inherits stage/MCP/runtime URLs while applying task overrides and resetting hooks', () {
      final parent = buildRichParentConfig();
      final cardCfg = parent.deriveChildSession(
        kind: DerivedSessionKind.autonomousTaskExecution,
        personaId: 'coder',
        jjWorkspaceName: 'ws-card-01',
        jjWorkspaceRoot: '/tmp/ws-card-01',
        maxStepsPerTurn: 200,
      );

      expect(cardCfg.openRouterBaseUrl, parent.openRouterBaseUrl);
      expect(cardCfg.openAiCompatBaseUrl, parent.openAiCompatBaseUrl);
      expect(cardCfg.startupReasoningEffort, 'high');
      expect(cardCfg.enableStage2Multiprocess, isTrue);
      expect(cardCfg.enableStage3Team, isTrue);
      expect(cardCfg.mcpServers, hasLength(1));
      expect(cardCfg.executionPriority, ExecutionPriority.normal);
      expect(cardCfg.maxStepsPerTurn, 200);
      expect(cardCfg.maxStepsPerTurnProvider, isNull);
      expect(cardCfg.hooks, isEmpty);
      expect(cardCfg.onLlmStreamEvent, isNull);
    });

    test(
      'full 4x3 DerivedSessionKind matrix inherits service hooks on autonomousTaskExecution/rehydratedActor, isolates them on personaConsult/retrospective, and resets session hooks on all 4 ([D-2910], RV-003)',
      () {
        final sessionSyscall = _NoOpSyscallHook('session_syscall');
        final sessionTx = _NoOpTxHook('session_tx');
        final sessionLlm = _NoOpLlmHook('session_llm');
        final svcSyscall = ServiceAttributedSyscallHook(
          serviceId: 'mock_tool_assist',
          delegate: _NoOpSyscallHook('svc_syscall'),
        );
        final svcTx = ServiceAttributedTxHook(
          serviceId: 'mock_verification',
          delegate: _NoOpTxHook('svc_tx'),
        );
        final svcLlm = ServiceAttributedLlmHook(
          serviceId: 'mock_governor',
          delegate: _NoOpLlmHook('svc_llm'),
        );

        // Pass mutable lists intentionally to verify deriveChildSession
        // always maintains List.unmodifiable (RV-003).
        final parent = buildRichParentConfig().copyWith(
          hooks: <SyscallHook>[sessionSyscall],
          txHooks: <TxHook>[sessionTx],
          llmHooks: <LlmHook>[sessionLlm],
          serviceSyscallHooks: <SyscallHook>[svcSyscall],
          serviceTxHooks: <TxHook>[svcTx],
          serviceLlmHooks: <LlmHook>[svcLlm],
        );

        for (final kind in DerivedSessionKind.values) {
          final derived = parent.deriveChildSession(kind: kind);

          // Session-specific hooks are reset across all 4 kinds.
          expect(derived.hooks, isEmpty, reason: 'kind=$kind hooks');
          expect(derived.txHooks, isEmpty, reason: 'kind=$kind txHooks');
          expect(derived.llmHooks, isEmpty, reason: 'kind=$kind llmHooks');

          final shouldInherit = kind ==
                  DerivedSessionKind.autonomousTaskExecution ||
              kind == DerivedSessionKind.rehydratedActor;
          if (shouldInherit) {
            expect(
              derived.serviceSyscallHooks,
              equals(<SyscallHook>[svcSyscall]),
              reason: 'kind=$kind serviceSyscallHooks',
            );
            expect(
              derived.serviceTxHooks,
              equals(<TxHook>[svcTx]),
              reason: 'kind=$kind serviceTxHooks',
            );
            expect(
              derived.serviceLlmHooks,
              equals(<LlmHook>[svcLlm]),
              reason: 'kind=$kind serviceLlmHooks',
            );
          } else {
            expect(
              derived.serviceSyscallHooks,
              isEmpty,
              reason: 'kind=$kind serviceSyscallHooks',
            );
            expect(
              derived.serviceTxHooks,
              isEmpty,
              reason: 'kind=$kind serviceTxHooks',
            );
            expect(
              derived.serviceLlmHooks,
              isEmpty,
              reason: 'kind=$kind serviceLlmHooks',
            );
          }

          // RV-003: derived service hook lists must be unmodifiable.
          expect(
            () => derived.serviceSyscallHooks.add(_NoOpSyscallHook()),
            throwsUnsupportedError,
            reason: 'kind=$kind serviceSyscallHooks unmodifiable',
          );
          expect(
            () => derived.serviceTxHooks.add(_NoOpTxHook()),
            throwsUnsupportedError,
            reason: 'kind=$kind serviceTxHooks unmodifiable',
          );
          expect(
            () => derived.serviceLlmHooks.add(_NoOpLlmHook()),
            throwsUnsupportedError,
            reason: 'kind=$kind serviceLlmHooks unmodifiable',
          );
        }

        // Explicit hooks argument is honored while service hooks follow the matrix.
        final explicitHook = _NoOpSyscallHook('explicit_child_hook');
        final explicitChild = parent.deriveChildSession(
          kind: DerivedSessionKind.autonomousTaskExecution,
          hooks: <SyscallHook>[explicitHook],
        );
        expect(explicitChild.hooks, equals(<SyscallHook>[explicitHook]));
        expect(explicitChild.txHooks, isEmpty);
        expect(explicitChild.llmHooks, isEmpty);
        expect(
          explicitChild.serviceSyscallHooks,
          equals(<SyscallHook>[svcSyscall]),
        );
      },
    );
  });

  group('ServiceRegistry.applyContributionsToConfig Hook V2 synthesis ([D-2908], RV-003)', () {
    test('synthesizes hooks in serviceId ascending order, strips spoofed attribution, is idempotent, and returns unmodifiable lists', () {
      final spoofedSyscall = ServiceAttributedSyscallHook(
        serviceId: 'kanban',
        delegate: _NoOpSyscallHook('zeta_syscall'),
      );
      final spoofedTx = ServiceAttributedTxHook(
        serviceId: 'kanban',
        delegate: _NoOpTxHook('zeta_tx'),
      );
      final spoofedLlm = ServiceAttributedLlmHook(
        serviceId: 'kanban',
        delegate: _NoOpLlmHook('zeta_llm'),
      );

      final zetaService = _HookContributingService(
        serviceId: 'zeta_svc',
        contribution: ServiceSessionContribution(
          extraSyscallHooks: <SyscallHook>[spoofedSyscall],
          extraTxHooks: <TxHook>[spoofedTx],
          extraLlmHooks: <LlmHook>[spoofedLlm],
        ),
      );
      final alphaService = _HookContributingService(
        serviceId: 'alpha_svc',
        contribution: ServiceSessionContribution(
          extraSyscallHooks: <SyscallHook>[_NoOpSyscallHook('alpha_syscall')],
          extraTxHooks: <TxHook>[_NoOpTxHook('alpha_tx')],
          extraLlmHooks: <LlmHook>[_NoOpLlmHook('alpha_llm')],
        ),
      );

      // Intentionally mount in reverse order (zeta_svc before alpha_svc).
      final registry = ServiceRegistry(<SystemService>[
        zetaService,
        alphaService,
      ]);
      final base = KernelBootstrapConfig(workspaceHostRoot: '/tmp/ws');
      final ctx = ServiceSessionCompilationContext(
        roots: const ExecutionRoots(
          targetWorkspaceDir: '/tmp/ws',
          isTargetDerivedFromAgentHome: false,
        ),
        stage: 3,
        isGroupChatSession: false,
        isConsultSession: false,
      );

      final applied = registry.applyContributionsToConfig(base, ctx);

      // Deterministic serviceId ascending order: alpha_svc -> zeta_svc.
      expect(
        applied.serviceSyscallHooks.map((h) => h.name).toList(),
        equals(<String>['alpha_syscall', 'zeta_syscall']),
      );
      expect(
        applied.serviceSyscallHooks.map(resolveHookServiceId).toList(),
        equals(<String?>['alpha_svc', 'zeta_svc']),
      );
      expect(
        applied.serviceTxHooks.map((h) => h.name).toList(),
        equals(<String>['alpha_tx', 'zeta_tx']),
      );
      expect(
        applied.serviceTxHooks.map(resolveHookServiceId).toList(),
        equals(<String?>['alpha_svc', 'zeta_svc']),
      );
      expect(
        applied.serviceLlmHooks.map((h) => h.name).toList(),
        equals(<String>['alpha_llm', 'zeta_llm']),
      );
      expect(
        applied.serviceLlmHooks.map(resolveHookServiceId).toList(),
        equals(<String?>['alpha_svc', 'zeta_svc']),
      );

      // Spoofed inner wrapper must be stripped (single authoritative wrapper only).
      final zetaWrappedSyscall =
          applied.serviceSyscallHooks[1] as ServiceAttributedSyscallHook;
      expect(zetaWrappedSyscall.delegate, isNot(isA<ServiceAttributedSyscallHook>()));
      final zetaWrappedTx =
          applied.serviceTxHooks[1] as ServiceAttributedTxHook;
      expect(zetaWrappedTx.delegate, isNot(isA<ServiceAttributedTxHook>()));
      final zetaWrappedLlm =
          applied.serviceLlmHooks[1] as ServiceAttributedLlmHook;
      expect(zetaWrappedLlm.delegate, isNot(isA<ServiceAttributedLlmHook>()));

      // RV-003: returned lists are unmodifiable.
      expect(
        () => applied.serviceSyscallHooks.add(_NoOpSyscallHook()),
        throwsUnsupportedError,
      );
      expect(
        () => applied.serviceTxHooks.add(_NoOpTxHook()),
        throwsUnsupportedError,
      );
      expect(
        () => applied.serviceLlmHooks.add(_NoOpLlmHook()),
        throwsUnsupportedError,
      );

      // Idempotency via appliedServiceIds: re-applying does not duplicate hooks.
      final reapplied = registry.applyContributionsToConfig(applied, ctx);
      expect(reapplied.serviceSyscallHooks, hasLength(2));
      expect(reapplied.serviceTxHooks, hasLength(2));
      expect(reapplied.serviceLlmHooks, hasLength(2));
    });
  });

  group('WorkspaceScopedRegistry ([D-1917])', () {
    test('normalizes mixed slashes and Windows case consistently', () {
      final tempDir = Directory.systemTemp.createTempSync('ws_scoped_reg_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final subA = p.join(tempDir.path, 'SubDir', 'Repo');
      final subB = '${tempDir.path}/SubDir//Repo/.';
      final keyA = WorkspaceScopedRegistry.normalizePathKey(subA);
      final keyB = WorkspaceScopedRegistry.normalizePathKey(subB);
      expect(keyA, equals(keyB));

      if (Platform.isWindows) {
        final upperKey =
            WorkspaceScopedRegistry.normalizePathKey(subA.toUpperCase());
        final lowerKey =
            WorkspaceScopedRegistry.normalizePathKey(subA.toLowerCase());
        expect(upperKey, equals(lowerKey));
      }
    });

    test('resolveJjCanonicalStore falls back safely for missing/non-jj paths and supports getOrCreate/disposeAll', () async {
      final missingPath = p.join(
        Directory.systemTemp.path,
        'non_existent_jj_repo_1917_test',
      );
      final fallbackKey = WorkspaceScopedRegistry.normalizePathKey(
        missingPath,
        resolveJjCanonicalStore: true,
      );
      expect(
        fallbackKey,
        equals(WorkspaceScopedRegistry.normalizePathKey(missingPath)),
      );

      final registry = WorkspaceScopedRegistry<String>();
      var accessCount = 0;
      var createCount = 0;
      final v1 = registry.getOrCreate(
        fallbackKey,
        () {
          createCount += 1;
          return 'instance-1';
        },
        onAccess: (_) => accessCount += 1,
      );
      final v2 = registry.getOrCreate(
        fallbackKey,
        () {
          createCount += 1;
          return 'instance-2';
        },
        onAccess: (_) => accessCount += 1,
      );

      expect(v1, 'instance-1');
      expect(v2, 'instance-1');
      expect(createCount, 1);
      expect(accessCount, 1);
      expect(registry.values, equals(<String>['instance-1']));

      final disposed = <String>[];
      await registry.disposeAll((value) {
        disposed.add(value);
      });
      expect(disposed, equals(<String>['instance-1']));
      expect(registry.isEmpty, isTrue);
    });
  });

  group('DrainableAsyncQueue & IdleWaiterGroup ([D-1917])', () {
    test('serializes tasks within the same lane, runs distinct lanes concurrently, and waits for chained enqueues', () async {
      final queue = DrainableAsyncQueue();
      final order = <String>[];
      final laneAGate = Completer<void>();
      final laneBStarted = Completer<void>();

      final f1 = queue.enqueueInLane<void>('laneA', () async {
        order.add('A1-start');
        await laneAGate.future;
        order.add('A1-end');
        // Enqueue a chained follow-up task during completion.
        unawaited(
          queue.enqueueInLane<void>('laneA', () async {
            order.add('A3-chained');
          }),
        );
      });
      final f2 = queue.enqueueInLane<void>('laneA', () async {
        order.add('A2');
      });
      final fB = queue.enqueueInLane<void>('laneB', () async {
        order.add('B1');
        laneBStarted.complete();
      });

      // laneB executes concurrently while laneA is blocked on laneAGate.
      await laneBStarted.future.timeout(const Duration(seconds: 2));
      expect(order, contains('B1'));
      expect(order, isNot(contains('A2')));

      final idleFuture = queue.waitForIdle(timeout: const Duration(seconds: 5));
      laneAGate.complete();
      await Future.wait<void>(<Future<void>>[f1, f2, fB, idleFuture]);

      expect(queue.isIdle, isTrue);
      expect(
        order.where((e) => e.startsWith('A')).toList(),
        equals(<String>['A1-start', 'A1-end', 'A2', 'A3-chained']),
      );
    });

    test('waitForIdle timeout removes waiter (zero leak) and closeAllWaiters unblocks shutdown', () async {
      final queue = DrainableAsyncQueue();
      final blocker = Completer<void>();

      unawaited(
        queue.enqueueInLane<void>('blocked', () => blocker.future),
      );
      await Future<void>.delayed(Duration.zero);
      expect(queue.isIdle, isFalse);

      await expectLater(
        queue.waitForIdle(timeout: const Duration(milliseconds: 30)),
        throwsA(isA<TimeoutException>()),
      );
      // Waiter must be cleaned up on timeout (zero memory leak).
      expect(queue.pendingWaiterCount, 0);

      // closeAllWaiters immediately unblocks pending waitForIdle.
      final shutdownWait = queue.waitForIdle(timeout: const Duration(seconds: 2));
      await Future<void>.delayed(Duration.zero);
      expect(queue.pendingWaiterCount, 1);
      queue.closeAllWaiters();
      await shutdownWait;
      expect(queue.pendingWaiterCount, 0);

      blocker.complete();
    });
  });

  group('Generic Ring 3 & isolated consult/conference read-only service attenuation ([D-3010])', () {
    ServiceCommandSpec buildSpec({
      required String name,
      required bool allowedInRing3,
      required bool allowedInConsultSession,
      bool allowedInGroupChat = true,
      bool allowedInWebResearcher = false,
      ServiceCommandEffect effect = ServiceCommandEffect.read,
      CapRight requiredRight = CapRight.read,
    }) {
      return ServiceCommandSpec(
        name: name,
        description: 'Command $name',
        effect: effect,
        requiredRight: requiredRight,
        displayKind: 'read',
        formatDisplayTitle: (_) => name,
        exposureTier: ServiceExposureTier.discoverable,
        exposurePolicy: SyscallExposurePolicy(
          minStage: 1,
          allowedInBootstrapPhase: false,
          allowedInRing2: true,
          allowedInRing3: allowedInRing3,
          allowedInWebResearcher: allowedInWebResearcher,
          allowedInConsultSession: allowedInConsultSession,
          allowedInGroupChat: allowedInGroupChat,
          opensPassGateOnMutation: false,
        ),
        inputSchema: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{},
          'additionalProperties': false,
        },
        example: const <String, dynamic>{},
        handler: (_, _) async => const SyscallResult<Map<String, dynamic>>.success(
          <String, dynamic>{'ok': true},
        ),
      );
    }

    SystemService buildService({
      required String serviceId,
      required List<ServiceCommandSpec> commands,
      required ServiceSessionContribution contribution,
    }) {
      return _ManifestContributingService(
        manifest: ServiceManifest(
          serviceId: serviceId,
          version: '1.0.0',
          description: 'Generic test service $serviceId',
          whenToUse: 'Testing attenuation.',
          commands: commands,
        ),
        contribution: contribution,
      );
    }

    test('deriveAttenuatedChildServiceCapabilities grants read-only Ring 3 capabilities to non-WebResearcher children only and never leaks Ring 2-only services', () {
      final readOnlySvc = buildService(
        serviceId: 'alpha_eval',
        commands: <ServiceCommandSpec>[
          buildSpec(
            name: 'score',
            allowedInRing3: true,
            allowedInConsultSession: true,
            allowedInWebResearcher: false,
          ),
        ],
        contribution: ServiceSessionContribution.empty,
      );
      final ring2OnlySvc = buildService(
        serviceId: 'beta_board',
        commands: <ServiceCommandSpec>[
          buildSpec(
            name: 'list',
            allowedInRing3: false,
            allowedInConsultSession: false,
          ),
        ],
        contribution: ServiceSessionContribution.empty,
      );
      final registry = ServiceRegistry(<SystemService>[readOnlySvc, ring2OnlySvc]);

      final parentCspace = CapabilityTable.stage3LeadAgent()
        ..grant(
          CapabilityEntry(
            handle: const CapHandle('cap_svc_alpha'),
            resourceScope: 'svc:alpha_eval',
            rights: const <CapRight>{CapRight.read, CapRight.writeCow},
          ),
        )
        ..grant(
          CapabilityEntry(
            handle: const CapHandle('cap_svc_beta'),
            resourceScope: 'svc:beta_board',
            rights: const <CapRight>{CapRight.read},
          ),
        );
      final parentPcb = ProcessControlBlock(
        pid: 1,
        name: 'lead',
        ring: ProtectionRing.ring2,
        cspace: parentCspace,
        quota: ResourceQuota.stage2Default,
        namespace: const VfsNamespace.empty(),
        memory: VirtualContextMemory(
          sessionId: 's_parent',
          systemInstruction: PinnedSystemInstruction(
            instruction: '',
            tools: const <SyscallToolSchema>[],
          ),
        ),
      );

      for (final profile in const <ProcessProfileId>[
        ProcessProfileId.explorer,
        ProcessProfileId.workspaceWorker,
        ProcessProfileId.conflictResolver,
      ]) {
        final derived = registry.deriveAttenuatedChildServiceCapabilities(
          parent: parentPcb,
          profile: profile,
        );
        expect(derived, hasLength(1), reason: 'profile=$profile');
        expect(derived.single.resourceScope, equals('svc:alpha_eval'));
        expect(derived.single.rights, equals(const <CapRight>{CapRight.read}));
      }

      // WebResearcher is strictly excluded.
      final webDerived = registry.deriveAttenuatedChildServiceCapabilities(
        parent: parentPcb,
        profile: ProcessProfileId.webResearcher,
      );
      expect(webDerived, isEmpty);
    });

    test('applyReadOnlyIsolatedSessionContributions grants strictly CapRight.read for consult/conference while preserving Hook V2 [D-2910] isolation', () {
      final consultReadSvc = buildService(
        serviceId: 'alpha_eval',
        commands: <ServiceCommandSpec>[
          buildSpec(
            name: 'score',
            allowedInRing3: true,
            allowedInConsultSession: true,
            allowedInGroupChat: true,
          ),
        ],
        contribution: ServiceSessionContribution(
          extraServiceCapabilities: <CapabilityEntry>[
            CapabilityEntry(
              handle: const CapHandle('cap_svc_alpha'),
              resourceScope: 'svc:alpha_eval',
              rights: const <CapRight>{CapRight.read, CapRight.writeCow},
            ),
          ],
          extraSyscallHooks: <SyscallHook>[_NoOpSyscallHook('alpha_hook')],
          extraTxHooks: <TxHook>[_NoOpTxHook('alpha_tx')],
          extraLlmHooks: <LlmHook>[_NoOpLlmHook('alpha_llm')],
        ),
      );
      final nonConsultSvc = buildService(
        serviceId: 'beta_board',
        commands: <ServiceCommandSpec>[
          buildSpec(
            name: 'list',
            allowedInRing3: false,
            allowedInConsultSession: false,
          ),
        ],
        contribution: ServiceSessionContribution(
          extraServiceCapabilities: <CapabilityEntry>[
            CapabilityEntry(
              handle: const CapHandle('cap_svc_beta'),
              resourceScope: 'svc:beta_board',
              rights: const <CapRight>{CapRight.read},
            ),
          ],
        ),
      );
      final registry = ServiceRegistry(<SystemService>[
        consultReadSvc,
        nonConsultSvc,
      ]);

      final leadCspace = CapabilityTable(
        initialEntries: <CapabilityEntry>[
          CapabilityEntry(
            handle: const CapHandle('cap_workspace_rw'),
            resourceScope: '/workspace',
            rights: const <CapRight>{CapRight.read, CapRight.llmInfer},
          ),
        ],
      );
      final base = KernelBootstrapConfig(
        workspaceHostRoot: '/tmp/ws',
        isConsultSession: true,
        isGroupChatSession: true,
        leadCspace: leadCspace,
      );
      final ctx = const ServiceSessionCompilationContext(
        roots: ExecutionRoots(
          targetWorkspaceDir: '/tmp/ws',
          isTargetDerivedFromAgentHome: false,
        ),
        stage: 1,
        isGroupChatSession: true,
        isConsultSession: true,
      );

      final updated =
          registry.applyReadOnlyIsolatedSessionContributions(base, ctx);
      expect(updated.serviceRegistry, same(registry));
      expect(updated.extraServiceCapabilities, hasLength(1));
      expect(
        updated.extraServiceCapabilities.single.resourceScope,
        equals('svc:alpha_eval'),
      );
      expect(
        updated.extraServiceCapabilities.single.rights,
        equals(const <CapRight>{CapRight.read}),
      );
      expect(
        leadCspace.allowsScopedRight(
          CapRight.read,
          requiredScope: 'svc:alpha_eval',
        ),
        isTrue,
      );
      expect(
        leadCspace.allowsScopedRight(
          CapRight.writeCow,
          requiredScope: 'svc:alpha_eval',
        ),
        isFalse,
      );
      expect(
        leadCspace.allowsScopedRight(
          CapRight.read,
          requiredScope: 'svc:beta_board',
        ),
        isFalse,
      );
      // Hook V2 [D-2910] isolation: zero service hooks attached.
      expect(updated.serviceSyscallHooks, isEmpty);
      expect(updated.serviceTxHooks, isEmpty);
      expect(updated.serviceLlmHooks, isEmpty);

      // When no service qualifies, base is returned untouched (serviceRegistry remains null).
      final onlyNonConsult = ServiceRegistry(<SystemService>[nonConsultSvc]);
      final untouched =
          onlyNonConsult.applyReadOnlyIsolatedSessionContributions(base, ctx);
      expect(untouched.serviceRegistry, isNull);
    });

    test('SessionContextCompiler appends serviceIndexBlock to custom consult instruction when read-only service capability is granted', () {
      final tmp = Directory.systemTemp.createTempSync('consult_svc_idx_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      Directory(p.join(tmp.path, '.jj', 'repo', 'store'))
          .createSync(recursive: true);

      final consultReadSvc = buildService(
        serviceId: 'alpha_eval',
        commands: <ServiceCommandSpec>[
          buildSpec(
            name: 'score',
            allowedInRing3: true,
            allowedInConsultSession: true,
          ),
        ],
        contribution: ServiceSessionContribution.empty,
      );
      final registry = ServiceRegistry(<SystemService>[consultReadSvc]);
      const compiler = SessionContextCompiler();
      final roots = ExecutionRoots(
        targetWorkspaceDir: tmp.path,
        isTargetDerivedFromAgentHome: false,
      );

      final withCap = compiler.compile(
        roots: roots,
        stage: 1,
        execPolicy: ExecPolicyConfig(),
        customSystemInstruction: 'Custom consult prompt.',
        isConsultSession: true,
        extraServiceCapabilities: <CapabilityEntry>[
          CapabilityEntry(
            handle: const CapHandle('cap_svc_alpha_ro'),
            resourceScope: 'svc:alpha_eval',
            rights: const <CapRight>{CapRight.read, CapRight.writeCow},
          ),
        ],
        serviceRegistry: registry,
      );
      expect(withCap.ok, isTrue, reason: withCap.error?.message);
      expect(
        withCap.value!.cspace.allowsScopedRight(
          CapRight.read,
          requiredScope: 'svc:alpha_eval',
        ),
        isTrue,
      );
      expect(
        withCap.value!.cspace.allowsScopedRight(
          CapRight.writeCow,
          requiredScope: 'svc:alpha_eval',
        ),
        isFalse,
      );
      expect(
        withCap.value!.pinnedSystemInstruction.instruction,
        contains('[Available System Services]'),
      );
      expect(
        withCap.value!.pinnedSystemInstruction.instruction,
        contains('- alpha_eval:'),
      );

      final withoutCap = compiler.compile(
        roots: roots,
        stage: 1,
        execPolicy: ExecPolicyConfig(),
        customSystemInstruction: 'Custom consult prompt.',
        isConsultSession: true,
        serviceRegistry: registry,
      );
      expect(withoutCap.ok, isTrue, reason: withoutCap.error?.message);
      expect(
        withoutCap.value!.pinnedSystemInstruction.instruction,
        isNot(contains('[Available System Services]')),
      );
    });
  });
}

final class _ManifestContributingService implements SystemService {
  const _ManifestContributingService({
    required this.manifest,
    required this.contribution,
  });

  @override
  final ServiceManifest manifest;

  final ServiceSessionContribution contribution;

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
      contribution;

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
