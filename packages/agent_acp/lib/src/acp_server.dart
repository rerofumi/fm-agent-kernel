import 'dart:async';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';

import 'json_rpc_peer.dart';
import 'server/acp_bootstrap_wiring.dart';
import 'server/acp_notification_broadcaster.dart';
import 'server/acp_rpc_params.dart';
import 'server/acp_rpc_router.dart';
import 'server/acp_runtime_container.dart';
import 'server/acp_workspace_scope_state.dart';
import 'server/board_rpc_handlers.dart';
import 'server/chat_rpc_handlers.dart';
import 'server/context_growth_rpc_handlers.dart';
import 'server/session_rpc_handlers.dart';
import 'server/shared_board_rpc_handlers.dart';
import 'server/vcs_stack_rpc_handlers.dart';
import 'server/workspace_rpc_handlers.dart';

export 'server/acp_host_interfaces.dart';
export 'server/acp_rpc_params.dart'
    show
        AcpBootstrapFactory,
        AcpModelOption,
        AcpRpcParams,
        AcpServerConfig,
        throwSyscallRpcError;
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
class AcpServer implements AcpServerHost {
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
      broadcaster: _broadcaster,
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
      customizeDecompositionConfig: (base) =>
          _wiring.customizeDecompositionBootstrapConfig(base),
    );
    _wiring = AcpBootstrapWiring(
      peer: _peer,
      config: config,
      container: _container,
      scopeState: _scopeState,
      broadcaster: _broadcaster,
      defaultModelCatalog: defaultModelCatalog,
    );
    _scopeState.attach(
      container: _container,
      lookupSession: _wiring.lookupSession,
      requireOrReloadSession: _wiring.requireOrReloadSession,
    );

    final modules = <AcpRpcModule>[
      SessionRpcHandlers(this),
      VcsStackRpcHandlers(this),
      ContextGrowthRpcHandlers(this),
      BoardRpcHandlers(this),
      WorkspaceRpcHandlers(this),
      SharedBoardRpcHandlers(this),
      ChatRpcHandlers(this),
    ];
    for (final module in modules) {
      _router.registerModule(module);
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

  bool _disposed = false;

  /// Self-registering RPC router backing this server ([D-1920]).
  AcpRpcRouter get rpcRouter => _router;

  @override
  final AcpServerConfig config;

  @override
  ModelCatalogService get modelCatalogService => _container.modelCatalogService;

  @override
  ProviderExecutionQueue get providerQueue => _container.providerQueue;

  @override
  JjRepositoryLockRegistry get repoLockRegistry => _container.repoLockRegistry;

  @override
  BackgroundJobScheduler get jobScheduler => _container.jobScheduler;

  @override
  ActorSessionManager get actorManager => _container.actorManager;

  @override
  BoardCoordinatorRegistry get boardRegistry => _container.boardRegistry;

  @override
  SharedBoardCoordinatorRegistry get sharedBoardRegistry =>
      _container.sharedBoardRegistry;

  @override
  PersonaInspectionService get personaInspectionService =>
      _container.personaInspectionService;

  @override
  PersonaManagementService get personaManagementService =>
      _container.personaManagementService;

  @override
  GroupChatOrchestrator get groupChatOrchestrator =>
      _container.groupChatOrchestrator;

  @override
  TaskDecompositionService get taskDecompositionService =>
      _container.taskDecompositionService;

  @override
  TaskBoundTurnRunner get taskBoundTurnRunner => _container.taskBoundTurnRunner;

  @override
  ProcessSignalDispatcher get processSignalDispatcher =>
      _container.processSignalDispatcher;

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

  /// Current dynamic ReAct step limit for chat sessions ([D-1505]).
  int get chatMaxStepsPerTurn => _scopeState.chatMaxStepsPerTurn;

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

  /// Cancels active turns, cleanly stops background jobs (`TA-03`), persists & disposes
  /// all actor sessions, and flushes audit logs without deleting persisted card workspaces ([D-905]).
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    cancelActiveTurns('AcpServer.dispose');
    await _container.dispose(
      cancelBoardSubscriptions: _broadcaster.cancelBoardSubscriptions,
      disposeSessions: _wiring.disposeSessions,
    );
  }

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
  }) =>
      _scopeState.recordActiveWorkspaceFromSession(
        cwd: cwd,
        agentHomeDir: agentHomeDir,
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
  SharedBoardCoordinator getOrCreateSharedBoardCoordinator(
    String agentHomeDir,
  ) =>
      _scopeState.getOrCreateSharedBoardCoordinator(agentHomeDir);

  @override
  BoardCoordinator getOrCreateBoardCoordinatorForScope({
    String? agentHomeDir,
    required String targetWorkspaceDir,
  }) =>
      _scopeState.getOrCreateBoardCoordinatorForScope(
        agentHomeDir: agentHomeDir,
        targetWorkspaceDir: targetWorkspaceDir,
      );

  @override
  Map<String, dynamic> buildBoardStatusSummary({
    BoardCoordinator? coordinator,
  }) =>
      _scopeState.buildBoardStatusSummary(coordinator: coordinator);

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
  Future<({BoardCoordinator coordinator, String? cwd})>
      resolveAndRestoreBoardCoordinator(Map<String, dynamic> params) =>
          _scopeState.resolveAndRestoreBoardCoordinator(params);

  @override
  void emitTeamEventNotification(TeamEvent event) =>
      _broadcaster.emitTeamEventNotification(event);

  @override
  void emitGrowthEventNotification(GrowthEvent event) =>
      _broadcaster.emitGrowthEventNotification(event);

  @override
  void emitWorkspaceEventNotification(Map<String, dynamic> payload) =>
      _broadcaster.emitWorkspaceEventNotification(payload);

  @override
  void emitSharedBoardEventNotification(SharedBoardEvent event) =>
      _broadcaster.emitSharedBoardEventNotification(event);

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
    BoardCoordinator? boardCoordinator,
    StackedTaskManager? stackedTaskManager,
  }) =>
      _wiring.customizeBootstrapConfig(
        base: base,
        effectivePolicy: effectivePolicy,
        effectiveMaxContextTokens: effectiveMaxContextTokens,
        mergedMcpServers: mergedMcpServers,
        binding: binding,
        boardCoordinator: boardCoordinator,
        stackedTaskManager: stackedTaskManager,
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
  StackedTaskManager requireStackedTaskManager(AcpSessionEntry session) =>
      _wiring.requireStackedTaskManager(session);

  @override
  AcpSessionEntry requireSession(Map<String, dynamic> params) =>
      _wiring.requireSession(params);
}
