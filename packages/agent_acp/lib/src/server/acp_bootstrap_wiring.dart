import 'dart:async';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';

import '../acp_approval_handler.dart';
import '../acp_event_mapper.dart';
import '../json_rpc_peer.dart';
import 'acp_notification_broadcaster.dart';
import 'acp_rpc_params.dart';
import 'acp_runtime_container.dart';
import 'acp_workspace_scope_state.dart';

/// Manages ACP session registry, `KernelBootstrap` wiring (`AcpEventMapper`,
/// `AcpApprovalHandler`, `AcpSyscallObserverHook.lazy`), and idle-evicted session reload ([D-1920]).
class AcpBootstrapWiring {
  AcpBootstrapWiring({
    required JsonRpcPeer peer,
    required this.config,
    required AcpRuntimeContainer container,
    required AcpWorkspaceScopeState scopeState,
    required AcpNotificationBroadcaster broadcaster,
    required List<AcpModelOption> defaultModelCatalog,
    required ServiceRegistry Function() serviceRegistryProvider,
    ApprovalInterceptor? Function()? approvalInterceptorProvider,
  })  : _peer = peer,
        _container = container,
        _scopeState = scopeState,
        _broadcaster = broadcaster,
        _defaultModelCatalog = defaultModelCatalog,
        _serviceRegistryProvider = serviceRegistryProvider,
        _approvalInterceptorProvider = approvalInterceptorProvider;

  final JsonRpcPeer _peer;
  final AcpServerConfig config;
  final AcpRuntimeContainer _container;
  final AcpWorkspaceScopeState _scopeState;
  final AcpNotificationBroadcaster _broadcaster;
  final List<AcpModelOption> _defaultModelCatalog;
  final ServiceRegistry Function() _serviceRegistryProvider;
  final ApprovalInterceptor? Function()? _approvalInterceptorProvider;

  final Map<String, AcpSessionEntry> _sessions = <String, AcpSessionEntry>{};
  final Map<String, AcpEventBinding> _pendingBindingsBySessionId =
      <String, AcpEventBinding>{};
  final Map<String, AcpEventBinding> _materializedBindingsBySessionId =
      <String, AcpEventBinding>{};

  Iterable<String> get sessionIds => _sessions.keys;

  AcpSessionEntry? lookupSession(String sessionId) => _sessions[sessionId];

  Future<void> removeSessionEntry(String sessionId) async {
    final removed = _sessions.remove(sessionId);
    if (removed != null) {
      await removed.eventSubscription.cancel();
    }
  }

  void cancelSessionTurn(String sessionId, String reason) {
    _container.actorManager.cancelPrompt(sessionId, reason);
    final session = _sessions[sessionId];
    session?.bootstrap.processRunner.cancelActiveTurn(reason);
  }

  void cancelActiveTurns(String reason) {
    for (final session in _sessions.values) {
      _container.actorManager.cancelPrompt(session.sessionId, reason);
      session.bootstrap.processRunner.cancelActiveTurn(reason);
    }
  }

  Future<void> disposeSessions() async {
    final sessions = _sessions.values.toList(growable: false);
    _sessions.clear();
    for (final session in sessions) {
      await session.eventSubscription.cancel();
    }
  }

  KernelBootstrapConfig customizeDecompositionBootstrapConfig(
    KernelBootstrapConfig base,
  ) {
    final effectivePolicy = base.modelPolicy ?? resolvePolicyForConfig(base);
    return base.copyWith(
      startupModel: config.startupModel ?? base.startupModel,
      startupFallbackModel:
          config.startupFallbackModel ?? base.startupFallbackModel,
      startupReasoningEffort:
          config.startupReasoningEffort ?? base.startupReasoningEffort,
      localOllamaBaseUrl: config.localOllamaBaseUrl,
      ollamaCloudBaseUrl: config.ollamaCloudBaseUrl,
      openRouterBaseUrl: config.openRouterBaseUrl,
      openAiBaseUrl: config.openAiBaseUrl,
      geminiBaseUrl: config.geminiBaseUrl,
      nousPortalBaseUrl: config.nousPortalBaseUrl,
      openCodeGoBaseUrl: config.openCodeGoBaseUrl,
      openAiCompatBaseUrl: config.openAiCompatBaseUrl,
      providerBaseUrls: config.effectiveProviderBaseUrls,
      modelPolicy: effectivePolicy,
      modelCatalogService:
          base.modelCatalogService ?? _container.modelCatalogService,
      fallbackConfigDir: config.fallbackCwd ?? base.fallbackConfigDir,
      jjExecutable: config.jjExecutable,
      skillsDirs: config.skillsDirs,
      skillsDirEnv: config.skillsDirEnv,
      repoLockRegistry: base.repoLockRegistry ?? _container.repoLockRegistry,
      providerExecutionQueue:
          base.providerExecutionQueue ?? _container.providerQueue,
      eventBus: base.eventBus ?? _container.eventBus,
      clock: base.clock ?? config.clock,
    );
  }

  KernelBootstrapConfig defaultCustomizeBootstrapConfig(
    KernelBootstrapConfig base,
  ) {
    final binding = base.sessionId != null
        ? _pendingBindingsBySessionId.putIfAbsent(
            base.sessionId!,
            AcpEventBinding.new,
          )
        : AcpEventBinding();
    final effectivePolicy = base.modelPolicy ?? resolvePolicyForConfig(base);
    return customizeBootstrapConfig(
      base: base,
      effectivePolicy: effectivePolicy,
      effectiveMaxContextTokens:
          base.maxContextTokens ?? config.maxContextTokens,
      mergedMcpServers: base.mcpServers,
      binding: binding,
    );
  }

  void onSessionMaterialized(
    ManagedActorSession managed, {
    required bool restored,
  }) {
    final binding =
        _materializedBindingsBySessionId.remove(managed.sessionId) ??
            _pendingBindingsBySessionId.remove(managed.sessionId) ??
            AcpEventBinding();
    ensureAcpSession(
      managed,
      binding: binding,
      modelPolicy: config.modelPolicy ?? managed.bootstrap.modelPolicy,
    );
  }

  KernelBootstrap createManagedBootstrap(KernelBootstrapConfig cfg) {
    final bootstrap = config.bootstrapFactory != null
        ? config.bootstrapFactory!(cfg)
        : KernelBootstrap.create(cfg);

    final binding = _pendingBindingsBySessionId.remove(bootstrap.sessionId) ??
        (cfg.sessionId != null
            ? _pendingBindingsBySessionId.remove(cfg.sessionId!)
            : null);
    if (binding != null) {
      final roots = bootstrap.executionRoots;
      final mapper = AcpEventMapper(
        sessionId: bootstrap.sessionId,
        peer: _peer,
        namespace: bootstrap.namespace,
        jjContext: bootstrap.pcb.jjContext,
        redactor: bootstrap.redactor,
        toolCallNormalizer: bootstrap.toolCallNormalizer,
        contextWindowSize: cfg.maxContextTokens ??
            bootstrap.pcb.quota.maxTotalTokens ??
            32768,
        actor: AcpActorDescriptor(
          personaId:
              roots.isBotMode ? (roots.personaId ?? 'default') : 'mode_a',
          contextId: 'session:${bootstrap.sessionId}',
          runPhase: bootstrap.runPhase.wireValue,
        ),
      );
      binding.mapper = mapper;
      bootstrap.approvalGate.onGrantConsumed = mapper.recordGrantConsumed;
      binding.eventSubscription =
          bootstrap.processRunner.events.listen(mapper.onAgentLoopEvent);
      _materializedBindingsBySessionId[bootstrap.sessionId] = binding;
    }
    return bootstrap;
  }

  Future<SyscallResult<OpenActorSessionResult>> openOrRestoreWithAcpWiring({
    required String cwd,
    String? agentHomeDir,
    String? personaId,
    String? contextId,
    required bool resume,
    required ModelPolicy effectivePolicy,
    required int? effectiveMaxContextTokens,
    required List<McpServerSpec> mergedMcpServers,
    required AcpEventBinding binding,
  }) async {
    try {
      return await _container.actorManager.openOrRestoreSession(
        cwd: cwd,
        agentHomeDir: agentHomeDir,
        personaId: personaId,
        contextId: contextId,
        resume: resume,
        modeId: 'default',
        customizeConfig: (base) => customizeBootstrapConfig(
          base: base,
          effectivePolicy: effectivePolicy,
          effectiveMaxContextTokens: effectiveMaxContextTokens,
          mergedMcpServers: mergedMcpServers,
          binding: binding,
        ),
      );
    } on ArgumentError catch (e) {
      throw JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        e.message?.toString() ?? 'Invalid session configuration.',
        data: const <String, dynamic>{
          'code': 'EINVAL',
          'reason': 'MAX_CONTEXT_TOKENS_TOO_SMALL',
        },
      );
    }
  }

  KernelBootstrapConfig customizeBootstrapConfig({
    required KernelBootstrapConfig base,
    required ModelPolicy effectivePolicy,
    required int? effectiveMaxContextTokens,
    required List<McpServerSpec> mergedMcpServers,
    required AcpEventBinding binding,
  }) {
    final effectiveBinding = base.sessionId != null
        ? _pendingBindingsBySessionId.putIfAbsent(
            base.sessionId!,
            () => binding,
          )
        : binding;

    final ApprovalHandler approvalHandler;
    if (base.approvalHandler != null) {
      approvalHandler = base.approvalHandler!;
    } else {
      void recordDecision(ApprovalRequest req, ApprovalDecision decision) =>
          effectiveBinding.mapper?.recordApprovalResolution(req, decision);
      final acpHandler = AcpApprovalHandler(
        peer: _peer,
        activeToolCallIdProvider: () =>
            effectiveBinding.mapper?.activeToolCallId,
        onDecision: recordDecision,
      );
      final interceptorProvider = _approvalInterceptorProvider;
      approvalHandler = interceptorProvider != null
          ? InterceptingApprovalHandler(
              delegate: acpHandler,
              interceptorProvider: interceptorProvider,
              cwdProvider: () => base.workspaceHostRoot,
              agentHomeDirProvider: () => base.agentHomeDir,
              onDecision: recordDecision,
            )
          : acpHandler;
    }
    final hasObserverHook =
        base.hooks.any((h) => h is AcpSyscallObserverHook);
    final observerHook =
        AcpSyscallObserverHook.lazy(() => effectiveBinding.mapper);
    final mergedHooks = hasObserverHook
        ? base.hooks
        : <SyscallHook>[...base.hooks, observerHook];

    final serviceRegistry = _serviceRegistryProvider();
    final isAutonomousWorkspace =
        serviceRegistry.usesAutonomousMaxStepsForWorkspace(base.jjWorkspaceName);
    final initialMaxSteps = isAutonomousWorkspace
        ? _scopeState.kanbanMaxStepsPerTurn
        : _scopeState.chatMaxStepsPerTurn;
    final effectiveMaxSyscalls =
        _scopeState.computeSyscallLimitForSteps(initialMaxSteps);
    final leadQuota = ResourceQuota(
      maxChildProcesses: ResourceQuota.stage2Default.maxChildProcesses,
      maxSyscallCountPerTurn: effectiveMaxSyscalls,
    );

    // Ring 1 service contributions via ServiceRegistry ([D-2010], [D-2212]):
    // synthesized deterministically in `serviceId` ascending order and guarded
    // per service by `base.appliedServiceIds` (zero marker heuristics).
    final roots = base.executionRoots ??
        ExecutionRoots(
          agentHomeDir: base.agentHomeDir,
          personaId: base.personaId,
          targetWorkspaceDir: base.workspaceHostRoot,
          isTargetDerivedFromAgentHome: base.agentHomeDir != null &&
              acpPathsEqual(base.workspaceHostRoot, base.agentHomeDir!),
        );
    final rawContextId = base.sessionContextIdProvider?.call();
    final sessionKey =
        (rawContextId != null && rawContextId.trim().isNotEmpty)
            ? SessionKey(
                personaId: roots.personaId ??
                    base.personaId ??
                    (roots.isBotMode ? 'default' : 'mode_a'),
                contextId: rawContextId.trim(),
              )
            : null;
    final baseWithDefaults = base.copyWith(
      startupModel: config.startupModel ?? base.startupModel,
      startupFallbackModel:
          config.startupFallbackModel ?? base.startupFallbackModel,
      startupReasoningEffort:
          config.startupReasoningEffort ?? base.startupReasoningEffort,
      systemInstruction: config.systemInstruction,
      approvalHandler: approvalHandler,
      hooks: mergedHooks,
      localOllamaBaseUrl: config.localOllamaBaseUrl,
      ollamaCloudBaseUrl: config.ollamaCloudBaseUrl,
      openRouterBaseUrl: config.openRouterBaseUrl,
      openAiBaseUrl: config.openAiBaseUrl,
      geminiBaseUrl: config.geminiBaseUrl,
      nousPortalBaseUrl: config.nousPortalBaseUrl,
      openCodeGoBaseUrl: config.openCodeGoBaseUrl,
      openAiCompatBaseUrl: config.openAiCompatBaseUrl,
      providerBaseUrls: config.effectiveProviderBaseUrls,
      modelPolicy: effectivePolicy,
      modelCatalogService:
          base.modelCatalogService ?? _container.modelCatalogService,
      fallbackConfigDir: config.fallbackCwd ?? base.fallbackConfigDir,
      execPolicy: config.execPolicy,
      quota: leadQuota,
      enableStage2Multiprocess: true,
      enableStage3Team: true,
      maxContextTokens: effectiveMaxContextTokens,
      mcpServers: mergedMcpServers,
      onTeamEvent: base.onTeamEvent ?? _broadcaster.emitTeamEventNotification,
      maxStepsPerTurn: initialMaxSteps,
      jjExecutable: config.jjExecutable,
      skillsDirs: config.skillsDirs,
      skillsDirEnv: config.skillsDirEnv,
      repoLockRegistry: base.repoLockRegistry ?? _container.repoLockRegistry,
      providerExecutionQueue:
          base.providerExecutionQueue ?? _container.providerQueue,
      eventBus: base.eventBus ?? _container.eventBus,
      clock: base.clock ?? config.clock,
      onPagingReport: (report, {Pid pid = 1}) {
        if (pid == 1) {
          effectiveBinding.mapper?.recordPagingReport(report);
        }
      },
      onLlmStreamEvent: (sid, turnIndex, event) {
        effectiveBinding.mapper
            ?.onLlmStreamEvent(sid, turnIndex, event, pid: 1);
      },
    );
    final compilationCtx = ServiceSessionCompilationContext(
      roots: roots,
      // Daemon sessions are always customized to Stage 3 team below.
      stage: 3,
      isGroupChatSession: base.isGroupChatSession,
      isConsultSession: base.isConsultSession,
      sessionId: base.sessionId,
      sessionKey: sessionKey,
      jjWorkspaceName: base.jjWorkspaceName,
      sessionMcpServers: mergedMcpServers,
      envLoader: effectivePolicy.envLoader,
      modelsConfig: effectivePolicy.config,
      runPhaseOverride: base.runPhaseOverride,
    );
    // When `defaultCustomizeBootstrapConfig` already ran before this per-call
    // `customizeBootstrapConfig`, `'mcp_hub'` is already in `appliedServiceIds`
    // with an empty `sessionMcpServers` list. Propagate the session-scoped
    // `mcpServers` without duplicating capabilities ([D-2813]).
    if (mergedMcpServers.isNotEmpty &&
        baseWithDefaults.appliedServiceIds.contains('mcp_hub')) {
      for (final svc in serviceRegistry.mountOrderServices) {
        if (svc.serviceId == 'mcp_hub') {
          svc.contributeToSession(compilationCtx);
          break;
        }
      }
    }
    return serviceRegistry.applyContributionsToConfig(
      baseWithDefaults,
      compilationCtx,
    );
  }

  AcpSessionEntry ensureAcpSession(
    ManagedActorSession managed, {
    required AcpEventBinding binding,
    List<AcpModelOption> initialCatalog = const <AcpModelOption>[],
    ModelPolicy? modelPolicy,
  }) {
    AcpActorDescriptor buildLiveActor() => AcpActorDescriptor(
          personaId: managed.sessionKey.personaId,
          contextId: managed.sessionKey.contextId,
          runPhase: managed.bootstrap.runPhase.wireValue,
        );

    final existing = _sessions[managed.sessionId];
    if (existing != null && identical(existing.managed, managed)) {
      existing.mapper.actorProvider = buildLiveActor;
      if (initialCatalog.isNotEmpty) {
        existing.mergeModelOptions(initialCatalog);
      }
      return existing;
    }

    // Cancel stale eventSubscription when replacing a re-bootstrapped session entry
    // under the same sessionId (e.g. dynamic workspace_switch rebind; [D-1411]).
    if (existing != null) {
      unawaited(existing.eventSubscription.cancel());
    }

    final bootstrap = managed.bootstrap;
    final mapper = binding.mapper ??
        AcpEventMapper(
          sessionId: managed.sessionId,
          peer: _peer,
          namespace: bootstrap.namespace,
          jjContext: bootstrap.pcb.jjContext,
          redactor: bootstrap.redactor,
          toolCallNormalizer: bootstrap.toolCallNormalizer,
          contextWindowSize: config.maxContextTokens ??
              bootstrap.pcb.quota.maxTotalTokens ??
              32768,
          actorProvider: buildLiveActor,
        );
    mapper.actorProvider = buildLiveActor;
    final eventSubscription = binding.eventSubscription ??
        bootstrap.processRunner.events.listen(mapper.onAgentLoopEvent);
    bootstrap.approvalGate.onGrantConsumed = mapper.recordGrantConsumed;

    final session = AcpSessionEntry(
      managed: managed,
      mapper: mapper,
      eventSubscription: eventSubscription,
      initialCatalog: initialCatalog,
      modelPolicy: modelPolicy ?? bootstrap.modelPolicy,
    );
    _sessions[managed.sessionId] = session;
    return session;
  }

  ModelPolicy resolvePolicyForBoardScope({
    required String? agentHomeDir,
    required String cwd,
  }) {
    if (config.modelPolicy != null) {
      return config.modelPolicy!;
    }
    final loadResult = ModelsConfigLoader(
      sessionCwd: cwd,
      agentHomeDir: agentHomeDir,
      fallbackConfigDir: config.fallbackCwd,
    ).load();
    _container.providerQueue.applyModelsConfig(loadResult.config);
    return ModelPolicy(
      config: loadResult.config,
      envLoader: LlmEnvLoader(
        sessionCwd: cwd,
        agentHomeDir: agentHomeDir,
        fallbackConfigDir: config.fallbackCwd,
      ),
      explicitOpenAiCompatBaseUrl: config.openAiCompatBaseUrl,
      providerBaseUrls: config.effectiveProviderBaseUrls,
    );
  }

  ModelPolicy resolvePolicyForConfig(KernelBootstrapConfig base) {
    if (config.modelPolicy != null) {
      return config.modelPolicy!;
    }
    final loadResult = ModelsConfigLoader(
      sessionCwd: base.workspaceHostRoot,
      agentHomeDir: base.agentHomeDir,
      fallbackConfigDir: config.fallbackCwd ?? base.fallbackConfigDir,
    ).load();
    _container.providerQueue.applyModelsConfig(loadResult.config);
    return ModelPolicy(
      config: loadResult.config,
      envLoader: LlmEnvLoader(
        sessionCwd: base.workspaceHostRoot,
        agentHomeDir: base.agentHomeDir,
        fallbackConfigDir: config.fallbackCwd ?? base.fallbackConfigDir,
      ),
      explicitOpenAiCompatBaseUrl: config.openAiCompatBaseUrl,
      providerBaseUrls: config.effectiveProviderBaseUrls,
    );
  }

  Future<AcpSessionEntry> requireOrReloadSession(
    Map<String, dynamic> params,
  ) async {
    final reader = AcpRpcParams(params);
    final trimmed = reader.requireString(
      'sessionId',
      message: 'Invalid params: sessionId is required.',
    );
    final existing = _sessions[trimmed];
    if (existing != null &&
        _container.actorManager.getActiveById(trimmed) != null) {
      return existing;
    }

    final hintHome = reader.optionalNonEmptyString('agentHomeDir') ??
        _scopeState.activeAgentHomeDir ??
        (!_scopeState.hasDetachedBotHome ? config.defaultAgentHomeDir : null);
    final hintCwd =
        reader.optionalNonEmptyString('cwd') ?? _scopeState.activeWorkspaceCwd;
    final hintStateRootDir =
        (hintHome != null && hintHome.trim().isNotEmpty) ? hintHome : hintCwd;

    final binding = AcpEventBinding();
    final reloadRes = await _container.actorManager.getOrReloadBySessionId(
      trimmed,
      hintStateRootDir: hintStateRootDir,
      customizeConfig: (base) {
        final effectivePolicy = resolvePolicyForConfig(base);
        return customizeBootstrapConfig(
          base: base,
          effectivePolicy: effectivePolicy,
          effectiveMaxContextTokens: config.maxContextTokens,
          mergedMcpServers: base.mcpServers,
          binding: binding,
        );
      },
    );
    if (!reloadRes.ok) {
      throw JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Unknown sessionId: "$trimmed".',
        data: reloadRes.error!.toJson(),
      );
    }
    final managed = reloadRes.value!;
    final roots = managed.bootstrap.executionRoots;
    _scopeState.recordActiveWorkspaceFromSession(
      cwd: roots.targetWorkspaceDir,
      agentHomeDir: roots.agentHomeDir,
    );
    final session = ensureAcpSession(
      managed,
      binding: binding,
      initialCatalog: _defaultModelCatalog,
      modelPolicy: managed.bootstrap.modelPolicy,
    );
    session.ensureModelInOptions(
      managed.bootstrap.modelResolver.effectiveModelString(),
    );
    return session;
  }

  AcpSessionEntry requireSession(Map<String, dynamic> params) {
    final sessionId = AcpRpcParams(params).requireString(
      'sessionId',
      trim: false,
      message: 'Invalid params: sessionId is required.',
    );
    if (sessionId.trim().isEmpty) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: sessionId is required.',
      );
    }
    final session = _sessions[sessionId];
    if (session == null) {
      throw JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Unknown sessionId: "$sessionId".',
      );
    }
    return session;
  }
}
