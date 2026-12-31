import 'dart:async';
import 'dart:io';

import 'package:agent_auto_approval/agent_auto_approval.dart'
    show AutoApprovalSystemService;
import 'package:agent_conference/agent_conference.dart'
    show ConferenceSystemService;
import 'package:agent_decision/agent_decision.dart' show DecisionSystemService;
import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_growth/agent_growth.dart' show GrowthSystemService;
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_kanban/agent_kanban.dart' show KanbanSystemService;
import 'package:agent_mcp_hub/agent_mcp_hub.dart' show McpHubSystemService;
import 'package:agent_observer/agent_observer.dart' show ObserverSystemService;
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_shared_board/agent_shared_board.dart'
    show SharedBoardSystemService;
import 'package:agent_tool_assist/agent_tool_assist.dart'
    show ToolAssistManifestSnapshots, ToolAssistSystemService;
import 'package:agent_verification/agent_verification.dart'
    show VerificationSystemService;
import 'package:agent_wire/agent_wire.dart' show AcpMetaKeys, AcpNotifications;

import 'json_rpc_peer.dart';
import 'server/acp_bootstrap_wiring.dart';
import 'server/acp_notification_broadcaster.dart';
import 'server/acp_rpc_params.dart';
import 'server/acp_rpc_router.dart';
import 'server/acp_runtime_container.dart';
import 'server/acp_workspace_scope_state.dart';
import 'server/chat_rpc_handlers.dart';
import 'server/context_growth_rpc_handlers.dart';
import 'server/session_rpc_handlers.dart';
import 'server/vcs_rpc_handlers.dart';
import 'server/workspace_rpc_handlers.dart';

export 'server/acp_host_interfaces.dart';
export 'server/acp_rpc_params.dart'
    show
        AcpBootstrapFactory,
        AcpModelOption,
        AcpRpcParams,
        AcpServerConfig,
        throwConferenceServiceNotMountedError,
        throwSyscallRpcError,
        throwTaskServiceNotMountedError;
export 'server/acp_rpc_router.dart'
    show
        AcpRpcModule,
        AcpRpcNotificationHandler,
        AcpRpcRequestHandler,
        AcpRpcRouter;

/// ACP v1 JSON-RPC 2.0 `stdio` server composing 4 internal components
/// (`AcpRuntimeContainer`, `AcpWorkspaceScopeState`, `AcpBootstrapWiring`,
/// `AcpNotificationBroadcaster`) and a self-registering [AcpRpcRouter]
/// ([D-018]..[D-020], [D-801]..[D-818], [D-1311], [D-1920]).
///
/// Also implements the Ring 1 [SystemServiceHost] contract: mounted
/// [SystemService]s (the Kanban service by default) are synchronously
/// mounted, contribute RPC routes and syscall display descriptors, and are
/// disposed in reverse order ([D-2010], [D-2011]).
class AcpServer implements AcpServerHost, SystemServiceHost {
  AcpServer({
    required JsonRpcPeer peer,
    this.config = const AcpServerConfig(),
  }) : _peer = peer {
    _broadcaster = AcpNotificationBroadcaster(
      peer: _peer,
      isDisposed: () => _disposed,
    );
    _scopeState = AcpWorkspaceScopeState(
      config: config,
    );
    _container = AcpRuntimeContainer(
      config: config,
      broadcaster: _broadcaster,
      scopeState: _scopeState,
      bootstrapFactory: (cfg) => _wiring.createManagedBootstrap(cfg),
      defaultCustomizeConfig: (base) =>
          _wiring.defaultCustomizeBootstrapConfig(base),
      onSessionMaterialized: (managed, {required restored}) =>
          _wiring.onSessionMaterialized(managed, restored: restored),
      sessionPolicyResolver: (sessionKey, roots) =>
          _serviceRegistry.resolveSessionPolicy(sessionKey, roots) ??
          SessionLifecyclePolicy.interactiveDefault,
    );
    _wiring = AcpBootstrapWiring(
      peer: _peer,
      config: config,
      container: _container,
      scopeState: _scopeState,
      broadcaster: _broadcaster,
      defaultModelCatalog: defaultModelCatalog,
      serviceRegistryProvider: () => _serviceRegistry,
      approvalInterceptorProvider: () => _approvalInterceptor,
    );
    _scopeState.attach(
      container: _container,
      lookupSession: _wiring.lookupSession,
      requireOrReloadSession: _wiring.requireOrReloadSession,
    );

    final modules = <AcpRpcModule>[
      SessionRpcHandlers(this),
      VcsRpcHandlers(this),
      ContextGrowthRpcHandlers(this),
      WorkspaceRpcHandlers(this),
      ChatRpcHandlers(this),
    ];
    for (final module in modules) {
      _router.registerModule(module);
    }

    // Synchronous Ring 1 mount via ServiceRegistry ([D-2010], [D-2208], [D-2306], [D-2309]):
    // Priority:
    //   1. `config.services != null` -> mount exactly `config.services!`.
    //   2. `config.enabledServiceIds != null` -> mount selected built-ins
    //      (also honoring `enableKanban: false`), followed by `extraServices`.
    //   3. Both `null` -> default built-ins (Kanban if `enableKanban`, plus
    //      SharedBoard), followed by `extraServices`.
    final List<SystemService> resolvedServices;
    if (config.services != null) {
      resolvedServices = config.services!;
    } else if (config.enabledServiceIds != null) {
      final ids = Set<String>.from(config.enabledServiceIds!);
      if (!config.enableKanban) {
        ids.remove('kanban');
      }
      resolvedServices = <SystemService>[
        if (ids.contains('kanban'))
          KanbanSystemService(
            jjExecutable: config.jjExecutable,
            clock: config.clock,
          ),
        if (ids.contains('shared_board'))
          SharedBoardSystemService(
            clock: config.clock,
          ),
        if (ids.contains('observer')) ObserverSystemService(),
        if (ids.contains('growth')) _createBuiltinGrowthService(config),
        if (ids.contains('conference'))
          ConferenceSystemService(clock: config.clock),
        if (ids.contains('mcp_hub'))
          McpHubSystemService(
            clock: config.clock,
            cliMcpServers: config.mcpServers,
          ),
        if (ids.contains('decision'))
          DecisionSystemService(
            clock: config.clock,
            providerBaseUrls: config.effectiveProviderBaseUrls,
          ),
        if (ids.contains('tool_assist')) ToolAssistSystemService(),
        if (ids.contains('auto_approval'))
          AutoApprovalSystemService(
            initialMode: config.initialApprovalMode,
            fallbackConfigDir: config.fallbackCwd,
          ),
        if (ids.contains('verification'))
          VerificationSystemService(clock: config.clock),
        ...config.extraServices,
      ];
    } else {
      resolvedServices = <SystemService>[
        if (config.enableKanban)
          KanbanSystemService(
            jjExecutable: config.jjExecutable,
            clock: config.clock,
          ),
        SharedBoardSystemService(
          clock: config.clock,
        ),
        ObserverSystemService(),
        _createBuiltinGrowthService(config),
        ConferenceSystemService(clock: config.clock),
        McpHubSystemService(
          clock: config.clock,
          cliMcpServers: config.mcpServers,
        ),
        DecisionSystemService(
          clock: config.clock,
          providerBaseUrls: config.effectiveProviderBaseUrls,
        ),
        ToolAssistSystemService(),
        AutoApprovalSystemService(
          initialMode: config.initialApprovalMode,
          fallbackConfigDir: config.fallbackCwd,
        ),
        VerificationSystemService(clock: config.clock),
        ...config.extraServices,
      ];
    }
    _serviceRegistry = ServiceRegistry(
      resolvedServices,
      reservedCoreRpcMethods: _router.registeredRequestMethods.toSet(),
      reservedCoreRpcNotifications: _router.registeredNotificationMethods.toSet(),
    );
    final toolAssist = findService<ToolAssistSystemService>();
    if (toolAssist != null) {
      final manifestSnapshot =
          ToolAssistManifestSnapshots.fromRegistry(_serviceRegistry);
      toolAssist.setManifestSnapshotProvider(() => manifestSnapshot);
    }
    for (final service in _serviceRegistry.mountOrderServices) {
      final scopedBus = _container.eventBus.scopeFor(service.serviceId);
      final scopedJobs =
          _container.backgroundJobEngine.scopeFor(service.serviceId);
      _eventBusScopes[service.serviceId] = scopedBus;
      _jobPortScopes[service.serviceId] = scopedJobs;
      service.onMount(_ScopedSystemServiceHost(this, scopedBus, scopedJobs));
      final registrar = _AcpServiceRpcRegistrar(
        _router,
        serviceId: service.serviceId,
        declaredMethods: service.manifest.rpcMethods,
        declaredNotifications: service.manifest.rpcNotifications,
      );
      service.registerRpcRoutes(registrar);
    }

    _peer.onRequest = _router.dispatchRequest;
    _peer.onNotification = _router.dispatchNotification;
  }

  static const int protocolVersion = 1;

  static const List<AcpModelOption> defaultModelCatalog = <AcpModelOption>[
    AcpModelOption(
      value: 'local-ollama/gemma4:12b',
      name: 'Local Ollama: gemma4:12b',
      description: 'Local Ollama default model',
    ),
    AcpModelOption(
      value: 'local-ollama/qwen3.8:27b',
      name: 'Local Ollama: qwen3.8:27b',
      description: 'Local Ollama 27B tool-calling model',
    ),
    AcpModelOption(
      value: 'local-ollama/ministral-3:14b',
      name: 'Local Ollama: ministral-3:14b',
      description: 'Local Ollama 14B model',
    ),
    AcpModelOption(
      value: 'ollama-cloud/gpt-oss:120b',
      name: 'Ollama Cloud: gpt-oss:120b',
      description: 'Ollama Cloud model (requires OLLAMA_API_KEY)',
    ),
    AcpModelOption(
      value: 'openrouter/anthropic/claude-sonnet-4',
      name: 'OpenRouter: Claude Sonnet 4',
      description: 'OpenRouter Anthropic Claude (requires OPENROUTER_API_KEY)',
    ),
    AcpModelOption(
      value: 'openrouter/openai/gpt-4.1',
      name: 'OpenRouter: GPT-4.1',
      description: 'OpenRouter OpenAI GPT-4.1 (requires OPENROUTER_API_KEY)',
    ),
  ];

  final JsonRpcPeer _peer;
  final AcpRpcRouter _router = AcpRpcRouter();

  late final AcpNotificationBroadcaster _broadcaster;
  late final AcpWorkspaceScopeState _scopeState;
  late final AcpRuntimeContainer _container;
  late final AcpBootstrapWiring _wiring;

  static GrowthSystemService _createBuiltinGrowthService(
    AcpServerConfig config,
  ) =>
      GrowthSystemService(
        executor: config.retrospectiveExecutor,
        retrospectiveIdleDelay: config.retrospectiveIdleDelay,
        modelPolicy: config.modelPolicy,
        startupModel: config.startupModel,
        startupFallbackModel: config.startupFallbackModel,
        localOllamaBaseUrl: config.localOllamaBaseUrl,
        ollamaCloudBaseUrl: config.ollamaCloudBaseUrl,
        openRouterBaseUrl: config.openRouterBaseUrl,
        openAiBaseUrl: config.openAiBaseUrl,
        geminiBaseUrl: config.geminiBaseUrl,
        nousPortalBaseUrl: config.nousPortalBaseUrl,
        openCodeGoBaseUrl: config.openCodeGoBaseUrl,
        openAiCompatBaseUrl: config.openAiCompatBaseUrl,
        providerBaseUrls: config.effectiveProviderBaseUrls,
        jjExecutable: config.jjExecutable,
        clock: config.clock,
      );

  late final ServiceRegistry _serviceRegistry;
  final Map<String, ScopedEventBus> _eventBusScopes =
      <String, ScopedEventBus>{};
  final Map<String, ScopedBackgroundJobPort> _jobPortScopes =
      <String, ScopedBackgroundJobPort>{};
  bool _hostJobPortCreated = false;
  TaskBoundRpcDelegate? _taskBoundRpcDelegate;
  GroupChatRpcDelegate? _groupChatRpcDelegate;
  ApprovalInterceptor? _approvalInterceptor;
  RuntimeDecisionEvaluationPort? _decisionEvaluationPort;

  bool _disposed = false;

  /// Self-registering RPC router backing this server ([D-1920]).
  AcpRpcRouter get rpcRouter => _router;

  @override
  final AcpServerConfig config;

  /// Registry owning all mounted Ring 1 services ([D-2208]).
  @override
  ServiceRegistry get serviceRegistry => _serviceRegistry;

  /// Returns `true` when the Ring 1 service with [serviceId] is mounted ([D-2813]).
  @override
  bool isServiceMounted(String serviceId) =>
      _serviceRegistry.mountOrderServices.any((s) => s.serviceId == serviceId);

  /// Ring 1 services mounted on this server, in mount order ([D-2010]).
  @override
  List<SystemService> get mountedServices =>
      _serviceRegistry.mountOrderServices;

  /// The registered `taskId`-bound delegate, if any ([D-2010] §6.3).
  @override
  TaskBoundRpcDelegate? get taskBoundRpcDelegate => _taskBoundRpcDelegate;

  /// The registered group-chat delegate, if any ([D-2703]).
  @override
  GroupChatRpcDelegate? get groupChatRpcDelegate => _groupChatRpcDelegate;

  /// The registered approval interceptor, if any ([D-4201]).
  ApprovalInterceptor? get approvalInterceptor => _approvalInterceptor;

  /// Typed accessor for a mounted [SystemService] (e.g.
  /// `findService<KanbanSystemService>()`; [D-2010]).
  T? findService<T>() {
    for (final service in _serviceRegistry.mountOrderServices) {
      if (service is T) {
        return service as T;
      }
    }
    return null;
  }

  @override
  ModelCatalogService get modelCatalogService => _container.modelCatalogService;

  @override
  ProviderExecutionQueue get providerQueue => _container.providerQueue;

  @override
  JjRepositoryLockRegistry get repoLockRegistry => _container.repoLockRegistry;

  @override
  BackgroundJobEngine get backgroundJobEngine =>
      _container.backgroundJobEngine;

  @override
  SystemEventBus get systemEventBus => _container.eventBus;

  late final ScopedBackgroundJobPort _hostJobPort = () {
    _hostJobPortCreated = true;
    return _container.backgroundJobEngine.scopeFor('acp_host');
  }();

  @override
  BackgroundJobPort get backgroundJobs => _hostJobPort;

  @override
  ActorSessionManager get actorManager => _container.actorManager;

  @override
  PersonaInspectionService get personaInspectionService =>
      _container.personaInspectionService;

  @override
  PersonaManagementService get personaManagementService =>
      _container.personaManagementService;

  @override
  ProcessSignalDispatcher get processSignalDispatcher =>
      _container.processSignalDispatcher;

  @override
  ActorBootstrapFactory? get bootstrapFactory => config.bootstrapFactory;

  @override
  String get jjExecutable => config.jjExecutable;

  @override
  DateTime Function() get clock => config.clock ?? DateTime.now;

  @override
  Set<String> get knownAgentHomeDirs => _scopeState.knownAgentHomeDirs;

  @override
  int get acpProtocolVersion => protocolVersion;

  @override
  bool get isDisposed => _disposed;

  @override
  String? get activeWorkspaceCwd => _scopeState.activeWorkspaceCwd;

  @override
  String? get activeAgentHomeDir => _scopeState.activeAgentHomeDir;

  late final SystemEventPort _hostEventBus =
      _container.eventBus.scopeFor('acp_host');

  @override
  SystemEventPort get eventBus => _hostEventBus;

  /// Current dynamic ReAct step limit for chat sessions ([D-1505]).
  @override
  int get chatMaxStepsPerTurn => _scopeState.chatMaxStepsPerTurn;

  /// Current dynamic ReAct step limit for autonomous task sessions.
  @override
  int get autonomousMaxStepsPerTurn => _scopeState.autonomousMaxStepsPerTurn;

  /// Current dynamic ReAct step limit for Kanban task/review sessions ([D-1505]).
  int get kanbanMaxStepsPerTurn => _scopeState.kanbanMaxStepsPerTurn;

  /// Resolves the effective ReAct step limit for [session] ([D-1505]).
  int effectiveMaxStepsForSession(
    ManagedActorSession session, {
    bool hasBoundTask = false,
  }) =>
      _scopeState.effectiveMaxStepsForSession(
        session,
        hasBoundTask: hasBoundTask,
      );

  /// Computes the minimum per-turn syscall quota for [effectiveSteps] ([D-1505]).
  int computeSyscallLimitForSteps(int effectiveSteps) =>
      _scopeState.computeSyscallLimitForSteps(effectiveSteps);

  /// Active session IDs currently registered in this server.
  Iterable<String> get sessionIds => _wiring.sessionIds;

  /// Requests cooperative cancellation of any currently active turns across sessions.
  void cancelActiveTurns([String reason = 'Server shutting down']) =>
      _wiring.cancelActiveTurns(reason);

  /// Disposes mounted Ring 1 services in reverse mount order, then cancels
  /// active turns, stops background jobs, persists & disposes all actor
  /// sessions, and flushes audit logs ([D-2011] §6.4).
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    cancelActiveTurns('AcpServer.dispose');
    try {
      await _serviceRegistry.disposeAll();
    } catch (e) {
      stderr.writeln('[service_registry] disposeAll error: $e');
    }
    for (final jobPort in _jobPortScopes.values) {
      await jobPort.dispose();
    }
    _jobPortScopes.clear();
    if (_hostJobPortCreated) {
      await _hostJobPort.dispose();
    }
    for (final scope in _eventBusScopes.values) {
      scope.dispose();
    }
    _eventBusScopes.clear();
    await _container.dispose(
      disposeSessions: _wiring.disposeSessions,
    );
  }

  // ---------------------------------------------------------------------------
  // SystemServiceHost ([D-2010])
  // ---------------------------------------------------------------------------

  @override
  ManagedActorSession requireActiveSession(Map<String, dynamic> params) =>
      requireSession(params).managed;

  @override
  Future<ManagedActorSession> requireOrReloadManagedSession(
    Map<String, dynamic> params,
  ) async =>
      (await requireOrReloadSession(params)).managed;

  @override
  ModelPolicy resolvePolicyForScope({
    required String? agentHomeDir,
    required String cwd,
  }) =>
      _wiring.resolvePolicyForBoardScope(
        agentHomeDir: agentHomeDir,
        cwd: cwd,
      );

  @override
  KernelBootstrapConfig customizeAuxiliaryBootstrapConfig(
    KernelBootstrapConfig base,
  ) =>
      _wiring.customizeDecompositionBootstrapConfig(base);

  @override
  void sendNotification(String method, Map<String, dynamic> params) =>
      _broadcaster.sendNotification(method, params);

  @override
  void emitTeamEvent(TeamEvent event, {String? sessionId}) {
    if (sessionId != null && sessionId.isNotEmpty) {
      sendNotification(AcpNotifications.sessionUpdate, <String, dynamic>{
        'sessionId': sessionId,
        'update': <String, dynamic>{
          'sessionUpdate': 'plan',
          'entries': const <Object>[],
          '_meta': <String, dynamic>{
            AcpMetaKeys.teamEvent: event.toJson(),
          },
        },
      });
      return;
    }
    _broadcaster.emitTeamEventNotification(event);
  }

  @override
  void emitChatTaskNotification(ChatTimelineEntry entry) =>
      _broadcaster.emitChatTaskNotification(entry);

  @override
  RuntimeDecisionEvaluationPort? get decisionEvaluationPort =>
      _decisionEvaluationPort;

  @override
  void setDecisionEvaluationPort(RuntimeDecisionEvaluationPort? port) {
    _decisionEvaluationPort = port;
  }

  @override
  void registerPersonaUsageGuard(PersonaUsageGuard guard) =>
      _container.personaManagementService.addUsageGuard(guard);

  @override
  void registerTaskBoundRpcDelegate(TaskBoundRpcDelegate delegate) {
    if (_taskBoundRpcDelegate != null) {
      throw StateError(
        'A TaskBoundRpcDelegate is already registered on this AcpServer.',
      );
    }
    _taskBoundRpcDelegate = delegate;
  }

  @override
  void registerGroupChatRpcDelegate(GroupChatRpcDelegate delegate) {
    if (_groupChatRpcDelegate != null) {
      throw StateError(
        'A GroupChatRpcDelegate is already registered on this AcpServer.',
      );
    }
    _groupChatRpcDelegate = delegate;
  }

  @override
  void registerApprovalInterceptor(ApprovalInterceptor interceptor) {
    if (_approvalInterceptor != null) {
      throw StateError(
        'An ApprovalInterceptor is already registered on this AcpServer.',
      );
    }
    _approvalInterceptor = interceptor;
  }

  // ---------------------------------------------------------------------------
  // AcpServerHost delegation (workspace scope / sessions / events)
  // ---------------------------------------------------------------------------

  @override
  String? resolveActiveWorkspaceCwd(Map<String, dynamic> params) =>
      _scopeState.resolveActiveWorkspaceCwd(params);

  @override
  Map<String, dynamic> getRuntimeSettingsJson() =>
      _scopeState.getRuntimeSettingsJson();

  @override
  Map<String, dynamic> updateRuntimeSettings({
    int? chatMaxStepsPerTurn,
    int? kanbanMaxStepsPerTurn,
  }) =>
      _scopeState.updateRuntimeSettings(
        chatMaxStepsPerTurn: chatMaxStepsPerTurn,
        kanbanMaxStepsPerTurn: kanbanMaxStepsPerTurn,
      );

  @override
  void recordActiveWorkspaceFromSession({
    required String cwd,
    String? agentHomeDir,
    bool isFallback = false,
  }) =>
      _scopeState.recordActiveWorkspaceFromSession(
        cwd: cwd,
        agentHomeDir: agentHomeDir,
        isFallback: isFallback,
      );

  @override
  void setActiveWorkspaceScope({
    required String cwd,
    String? agentHomeDir,
    bool detachBotHome = false,
  }) =>
      _scopeState.setActiveWorkspaceScope(
        cwd: cwd,
        agentHomeDir: agentHomeDir,
        detachBotHome: detachBotHome,
      );

  @override
  Future<String?> resolveOptionalAgentHomeDir(Map<String, dynamic> params) =>
      _scopeState.resolveOptionalAgentHomeDir(params);

  @override
  Future<String> resolveRequiredAgentHomeDir(
    Map<String, dynamic> params, {
    required String missingReason,
  }) =>
      _scopeState.resolveRequiredAgentHomeDir(
        params,
        missingReason: missingReason,
      );

  @override
  void emitTeamEventNotification(TeamEvent event) =>
      _broadcaster.emitTeamEventNotification(event);

  @override
  void emitWorkspaceEventNotification(Map<String, dynamic> payload) =>
      _broadcaster.emitWorkspaceEventNotification(payload);

  @override
  void emitPersonaEventNotification(PersonaEvent event) =>
      _broadcaster.emitPersonaEventNotification(event);

  @override
  void emitChatEventNotification(Map<String, dynamic> payload) =>
      _broadcaster.emitChatEventNotification(payload);

  @override
  Future<void> removeSessionEntry(String sessionId) =>
      _wiring.removeSessionEntry(sessionId);

  @override
  void cancelSessionTurn(String sessionId, String reason) =>
      _wiring.cancelSessionTurn(sessionId, reason);

  @override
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
  }) =>
      _wiring.openOrRestoreWithAcpWiring(
        cwd: cwd,
        agentHomeDir: agentHomeDir,
        personaId: personaId,
        contextId: contextId,
        resume: resume,
        effectivePolicy: effectivePolicy,
        effectiveMaxContextTokens: effectiveMaxContextTokens,
        mergedMcpServers: mergedMcpServers,
        binding: binding,
      );

  @override
  KernelBootstrapConfig customizeBootstrapConfig({
    required KernelBootstrapConfig base,
    required ModelPolicy effectivePolicy,
    required int? effectiveMaxContextTokens,
    required List<McpServerSpec> mergedMcpServers,
    required AcpEventBinding binding,
  }) =>
      _wiring.customizeBootstrapConfig(
        base: base,
        effectivePolicy: effectivePolicy,
        effectiveMaxContextTokens: effectiveMaxContextTokens,
        mergedMcpServers: mergedMcpServers,
        binding: binding,
      );

  @override
  AcpSessionEntry ensureAcpSession(
    ManagedActorSession managed, {
    required AcpEventBinding binding,
    List<AcpModelOption> initialCatalog = const <AcpModelOption>[],
    ModelPolicy? modelPolicy,
  }) =>
      _wiring.ensureAcpSession(
        managed,
        binding: binding,
        initialCatalog: initialCatalog,
        modelPolicy: modelPolicy,
      );

  @override
  ModelPolicy resolvePolicyForBoardScope({
    required String? agentHomeDir,
    required String cwd,
  }) =>
      _wiring.resolvePolicyForBoardScope(
        agentHomeDir: agentHomeDir,
        cwd: cwd,
      );

  @override
  ModelPolicy resolvePolicyForConfig(KernelBootstrapConfig base) =>
      _wiring.resolvePolicyForConfig(base);

  @override
  Future<AcpSessionEntry> requireOrReloadSession(
    Map<String, dynamic> params,
  ) =>
      _wiring.requireOrReloadSession(params);

  @override
  AcpSessionEntry requireSession(Map<String, dynamic> params) =>
      _wiring.requireSession(params);
}

/// [ServiceRpcRegistrar] adapter over [AcpRpcRouter] enforcing manifest RPC declarations ([D-2010], [D-2208]).
final class _AcpServiceRpcRegistrar implements ServiceRpcRegistrar {
  const _AcpServiceRpcRegistrar(
    this._router, {
    required this.serviceId,
    required this.declaredMethods,
    required this.declaredNotifications,
  });

  final AcpRpcRouter _router;
  final String serviceId;
  final Set<String> declaredMethods;
  final Set<String> declaredNotifications;

  @override
  void registerRequest(String method, ServiceRpcRequestHandler handler) {
    if (!declaredMethods.contains(method)) {
      throw ServiceRegistrationError(
        reason: 'RPC_METHOD_COLLISION',
        message:
            'Service "$serviceId" attempted to register undeclared RPC request method "$method".',
      );
    }
    _router.registerRequest(method, handler);
  }

  @override
  void registerNotification(
    String method,
    ServiceRpcNotificationHandler handler,
  ) {
    if (!declaredNotifications.contains(method)) {
      throw ServiceRegistrationError(
        reason: 'RPC_METHOD_COLLISION',
        message:
            'Service "$serviceId" attempted to register undeclared RPC notification "$method".',
      );
    }
    _router.registerNotification(method, handler);
  }
}

/// Per-service [SystemServiceHost] wrapper injecting service-scoped
/// [ScopedEventBus] and [ScopedBackgroundJobPort] so topic ownership
/// (`<serviceId>.*`), job ownership, and disposal cleanup are enforced
/// structurally without breaking `onMount` signatures ([D-2402], [D-2503]).
final class _ScopedSystemServiceHost implements SystemServiceHost {
  const _ScopedSystemServiceHost(
    this._delegate,
    this._scopedEventBus,
    this._scopedJobPort,
  );

  final AcpServer _delegate;
  final ScopedEventBus _scopedEventBus;
  final ScopedBackgroundJobPort _scopedJobPort;

  @override
  SystemEventPort get eventBus => _scopedEventBus;

  // ServiceHostCore
  @override
  DateTime Function() get clock => _delegate.clock;

  @override
  bool get isDisposed => _delegate.isDisposed;

  @override
  String? get activeWorkspaceCwd => _delegate.activeWorkspaceCwd;

  @override
  String? get activeAgentHomeDir => _delegate.activeAgentHomeDir;

  @override
  void sendNotification(String method, Map<String, dynamic> params) =>
      _delegate.sendNotification(method, params);

  // ServiceHostWorkspace
  @override
  JjRepositoryLockRegistry get repoLockRegistry => _delegate.repoLockRegistry;

  @override
  String get jjExecutable => _delegate.jjExecutable;

  @override
  Set<String> get knownAgentHomeDirs => _delegate.knownAgentHomeDirs;

  @override
  Future<String?> resolveOptionalAgentHomeDir(Map<String, dynamic> params) =>
      _delegate.resolveOptionalAgentHomeDir(params);

  @override
  String? resolveActiveWorkspaceCwd(Map<String, dynamic> params) =>
      _delegate.resolveActiveWorkspaceCwd(params);

  // ServiceHostRuntime
  @override
  ActorSessionManager get actorManager => _delegate.actorManager;

  @override
  BackgroundJobPort get backgroundJobs => _scopedJobPort;

  @override
  ProviderExecutionQueue get providerQueue => _delegate.providerQueue;

  @override
  ModelCatalogService get modelCatalogService => _delegate.modelCatalogService;

  @override
  PersonaInspectionService get personaInspectionService =>
      _delegate.personaInspectionService;

  @override
  ProcessSignalDispatcher get processSignalDispatcher =>
      _delegate.processSignalDispatcher;

  @override
  ActorBootstrapFactory? get bootstrapFactory => _delegate.bootstrapFactory;

  @override
  int get chatMaxStepsPerTurn => _delegate.chatMaxStepsPerTurn;

  @override
  int get autonomousMaxStepsPerTurn => _delegate.autonomousMaxStepsPerTurn;

  @override
  ManagedActorSession requireActiveSession(Map<String, dynamic> params) =>
      _delegate.requireActiveSession(params);

  @override
  Future<ManagedActorSession> requireOrReloadManagedSession(
    Map<String, dynamic> params,
  ) =>
      _delegate.requireOrReloadManagedSession(params);

  @override
  ModelPolicy resolvePolicyForScope({
    required String? agentHomeDir,
    required String cwd,
  }) =>
      _delegate.resolvePolicyForScope(
        agentHomeDir: agentHomeDir,
        cwd: cwd,
      );

  @override
  KernelBootstrapConfig customizeAuxiliaryBootstrapConfig(
    KernelBootstrapConfig base,
  ) =>
      _delegate.customizeAuxiliaryBootstrapConfig(base);

  @override
  void emitTeamEvent(TeamEvent event, {String? sessionId}) =>
      _delegate.emitTeamEvent(event, sessionId: sessionId);

  @override
  void emitChatTaskNotification(ChatTimelineEntry entry) =>
      _delegate.emitChatTaskNotification(entry);

  @override
  RuntimeDecisionEvaluationPort? get decisionEvaluationPort =>
      _delegate.decisionEvaluationPort;

  @override
  void setDecisionEvaluationPort(RuntimeDecisionEvaluationPort? port) =>
      _delegate.setDecisionEvaluationPort(port);

  // ServiceHostExtensions
  @override
  void registerPersonaUsageGuard(PersonaUsageGuard guard) =>
      _delegate.registerPersonaUsageGuard(guard);

  @override
  void registerTaskBoundRpcDelegate(TaskBoundRpcDelegate delegate) =>
      _delegate.registerTaskBoundRpcDelegate(delegate);

  @override
  void registerGroupChatRpcDelegate(GroupChatRpcDelegate delegate) =>
      _delegate.registerGroupChatRpcDelegate(delegate);

  @override
  void registerApprovalInterceptor(ApprovalInterceptor interceptor) =>
      _delegate.registerApprovalInterceptor(interceptor);
}
