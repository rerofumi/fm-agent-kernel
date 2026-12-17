import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';

import 'acp_rpc_params.dart'
    show AcpEventBinding, AcpModelOption, AcpServerConfig, AcpSessionEntry;

/// Role-segregated host interface exposing daemon-wide runtime services and configuration ([D-1920]).
abstract interface class AcpRuntimeServicesHost {
  int get acpProtocolVersion;
  AcpServerConfig get config;
  ModelCatalogService get modelCatalogService;
  ProviderExecutionQueue get providerQueue;
  JjRepositoryLockRegistry get repoLockRegistry;
  BackgroundJobScheduler get jobScheduler;
  ActorSessionManager get actorManager;
  BoardCoordinatorRegistry get boardRegistry;
  SharedBoardCoordinatorRegistry get sharedBoardRegistry;
  PersonaInspectionService get personaInspectionService;
  PersonaManagementService get personaManagementService;
  GroupChatOrchestrator get groupChatOrchestrator;
  TaskDecompositionService get taskDecompositionService;
  TaskBoundTurnRunner get taskBoundTurnRunner;
  ProcessSignalDispatcher get processSignalDispatcher;
  bool get isDisposed;
}

/// Role-segregated host interface exposing active workspace / Bot Home scope and runtime settings ([D-1920]).
abstract interface class AcpWorkspaceScopeHost {
  Set<String> get knownAgentHomeDirs;

  /// Active dynamically-switched workspace `cwd`, or initial session `cwd` if known ([D-1411]).
  String? get activeWorkspaceCwd;

  /// Active dynamically-switched or default Bot Home directory (`null` in Mode A; [D-1411]).
  String? get activeAgentHomeDir;

  /// Records an initial active workspace scope from `session/new` when unset.
  void recordActiveWorkspaceFromSession({
    required String cwd,
    String? agentHomeDir,
  });

  /// Updates the mutable active workspace `cwd` and `agentHomeDir` scope ([D-1411]).
  void setActiveWorkspaceScope({
    required String cwd,
    String? agentHomeDir,
    bool detachBotHome = false,
  });

  /// Obtains or creates a [BoardCoordinator] with ACP event & chat notification wiring.
  BoardCoordinator getOrCreateBoardCoordinatorForScope({
    String? agentHomeDir,
    required String targetWorkspaceDir,
  });

  /// Obtains or creates a [SharedBoardCoordinator] with ACP event wiring ([D-1413]).
  SharedBoardCoordinator getOrCreateSharedBoardCoordinator(String agentHomeDir);

  Future<String?> resolveOptionalAgentHomeDir(Map<String, dynamic> params);

  Future<String> resolveRequiredAgentHomeDir(
    Map<String, dynamic> params, {
    required String missingReason,
  });

  Future<({BoardCoordinator coordinator, String? cwd})>
      resolveAndRestoreBoardCoordinator(Map<String, dynamic> params);

  Map<String, dynamic> buildBoardStatusSummary({
    BoardCoordinator? coordinator,
  });

  /// Resolves the active workspace `cwd` for diagnostics (`_fm_agent_os/persona_list` etc.; [D-1504], [D-1513]).
  String? resolveActiveWorkspaceCwd(Map<String, dynamic> params);

  /// Returns current runtime execution limits and startup model configuration ([D-1505], [D-1513]).
  Map<String, dynamic> getRuntimeSettingsJson();

  /// Atomically updates runtime chat/kanban step limits and resynchronizes all resident sessions ([D-1505], [D-1513]).
  Map<String, dynamic> updateRuntimeSettings({
    int? chatMaxStepsPerTurn,
    int? kanbanMaxStepsPerTurn,
  });
}

/// Role-segregated host interface exposing ACP session lookup, reload, bootstrap wiring, and policy resolution ([D-1920]).
abstract interface class AcpSessionRegistryHost {
  AcpSessionEntry requireSession(Map<String, dynamic> params);
  Future<AcpSessionEntry> requireOrReloadSession(Map<String, dynamic> params);

  /// Cancels and removes a stale/evicted [AcpSessionEntry] from the server registry ([D-1411]).
  Future<void> removeSessionEntry(String sessionId);

  /// Cooperatively cancels any active turn for [sessionId] (used by `session/cancel`).
  void cancelSessionTurn(String sessionId, String reason);

  AcpSessionEntry ensureAcpSession(
    ManagedActorSession managed, {
    required AcpEventBinding binding,
    List<AcpModelOption> initialCatalog = const <AcpModelOption>[],
    ModelPolicy? modelPolicy,
  });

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
  });

  KernelBootstrapConfig customizeBootstrapConfig({
    required KernelBootstrapConfig base,
    required ModelPolicy effectivePolicy,
    required int? effectiveMaxContextTokens,
    required List<McpServerSpec> mergedMcpServers,
    required AcpEventBinding binding,
    BoardCoordinator? boardCoordinator,
    StackedTaskManager? stackedTaskManager,
  });

  ModelPolicy resolvePolicyForConfig(KernelBootstrapConfig base);

  ModelPolicy resolvePolicyForBoardScope({
    required String? agentHomeDir,
    required String cwd,
  });

  StackedTaskManager requireStackedTaskManager(AcpSessionEntry session);
}

/// Role-segregated host interface exposing ACP extension event notifications ([D-1920]).
abstract interface class AcpEventNotificationHost {
  void emitTeamEventNotification(TeamEvent event);
  void emitGrowthEventNotification(GrowthEvent event);
  void emitWorkspaceEventNotification(Map<String, dynamic> payload);
  void emitSharedBoardEventNotification(SharedBoardEvent event);
  void emitPersonaEventNotification(PersonaEvent event);
  void emitChatEventNotification(Map<String, dynamic> payload);
}

/// Composite host contract implemented by `AcpServer`, preserving full backward compatibility
/// while allowing split handlers to depend on narrow role interfaces ([D-1311], [D-1920]).
abstract interface class AcpServerHost
    implements
        AcpRuntimeServicesHost,
        AcpWorkspaceScopeHost,
        AcpSessionRegistryHost,
        AcpEventNotificationHost {}
