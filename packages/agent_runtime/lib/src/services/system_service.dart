import 'dart:async';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';

import '../actor_session_manager.dart';
import '../persona/persona_directory_router.dart';
import '../kernel_bootstrap.dart';
import '../persona_inspection_service.dart';
import '../persona_management_service.dart';
import '../process_signal_dispatcher.dart';
import '../session/session_lifecycle_policy.dart';
import 'approval_interceptor.dart';
import 'background_job_engine.dart';
import 'decision_evaluation_port.dart';
import 'service_manifest.dart';
import 'system_event_bus.dart';

/// Formats a human-readable tool title for ACP `tool_call.title` ([D-2010]; matches `AcpToolTitleFormatter`).
typedef ServiceToolTitleFormatter = String Function(Map<String, dynamic> args);

/// Builds specialized ACP `tool_call_update.content` blocks ([D-2010]; matches `AcpToolResultContentBuilder`).
typedef ServiceToolResultContentBuilder = List<Map<String, dynamic>>? Function({
  required Map<String, dynamic> args,
  required Map<String, dynamic>? resultValue,
  required List<Map<String, dynamic>> approvalContent,
  required String? Function(String? virtualPath) resolveHostForwardSlash,
  required SecretRedactor redactor,
});

/// Session compilation context passed to [SystemService.contributeToSession]
/// during both live `KernelBootstrap` creation/reload and offline `ContextInspectionService.inspect` ([D-2010]).
class ServiceSessionCompilationContext {
  const ServiceSessionCompilationContext({
    required this.roots,
    required this.stage,
    required this.isGroupChatSession,
    required this.isConsultSession,
    this.sessionId,
    this.sessionKey,
    this.jjWorkspaceName,
    this.isOfflineInspection = false,
    this.sessionMcpServers = const <McpServerSpec>[],
    this.environment,
    this.envLoader,
    this.modelsConfig,
    this.runPhaseOverride,
  });

  final ExecutionRoots roots;
  final int stage;
  final bool isGroupChatSession;
  final bool isConsultSession;
  final String? sessionId;
  final SessionKey? sessionKey;
  final String? jjWorkspaceName;
  final bool isOfflineInspection;
  final List<McpServerSpec> sessionMcpServers;
  final Map<String, String>? environment;
  final LlmEnvLoader? envLoader;
  final ModelsConfig? modelsConfig;
  final SessionRunPhase? runPhaseOverride;
}

/// Bundle of capabilities, ACLs, lifecycle policy, hooks, and prompt hints
/// contributed by a [SystemService] to a Ring 2 session ([D-2010], [D-2207], [D-2908]).
class ServiceSessionContribution {
  const ServiceSessionContribution({
    this.lifecyclePolicy,
    this.extraServiceCapabilities = const <CapabilityEntry>[],
    this.extraBotHomeReadOnlySubpaths = const <String>[],
    this.extraBotHomeWritableExceptionSubpaths = const <String>[],
    this.customWorkingCopySyncForPcb,
    this.extraStage3ToolBullets = const <String>[],
    this.customPostWorkerHint,
    this.extraGroupChatActionHints = const <String>[],
    this.suppressDefaultTeamEventForwarding = false,
    this.extraSyscallHooks = const <SyscallHook>[],
    this.extraTxHooks = const <TxHook>[],
    this.extraLlmHooks = const <LlmHook>[],
  });

  static const ServiceSessionContribution empty = ServiceSessionContribution();

  final SessionLifecyclePolicy? lifecyclePolicy;
  final List<CapabilityEntry> extraServiceCapabilities;
  final List<String> extraBotHomeReadOnlySubpaths;
  final List<String> extraBotHomeWritableExceptionSubpaths;

  final CustomWorkingCopySyncHandler? customWorkingCopySyncForPcb;

  final List<String> extraStage3ToolBullets;
  final String? customPostWorkerHint;
  final List<String> extraGroupChatActionHints;
  final bool suppressDefaultTeamEventForwarding;
  final List<SyscallHook> extraSyscallHooks;
  final List<TxHook> extraTxHooks;
  final List<LlmHook> extraLlmHooks;
}

typedef ServiceRpcRequestHandler = FutureOr<Object?> Function(
  Map<String, dynamic> params,
);

typedef ServiceRpcNotificationHandler = FutureOr<void> Function(
  Map<String, dynamic> params,
);

/// Adapter over `AcpRpcRouter` passed to [SystemService.registerRpcRoutes] ([D-2010]).
abstract interface class ServiceRpcRegistrar {
  /// Registers a JSON-RPC request route; throws [StateError] on duplicate method name.
  void registerRequest(String method, ServiceRpcRequestHandler handler);

  /// Registers a JSON-RPC notification route; throws [StateError] on duplicate method name.
  void registerNotification(
    String method,
    ServiceRpcNotificationHandler handler,
  );
}

/// Outcome returned by [TaskBoundRpcDelegate.runTaskBoundPromptTurn] to `SessionPromptRpcHandlers` ([D-2010]).
class TaskBoundPromptTurnOutcome {
  const TaskBoundPromptTurnOutcome({
    required this.execution,
    required this.phaseBefore,
  });

  final ActorTurnExecutionResult execution;
  final SessionRunPhase phaseBefore;
}

/// Optional delegate registered by a task-capable Ring 1 [SystemService] (`KanbanSystemService`)
/// to handle `taskId`-scoped operations on core RPC endpoints ([D-2010]).
abstract interface class TaskBoundRpcDelegate {
  /// Executes a `session/prompt` turn when `_meta["fm_agent_os/taskId"]` is non-null.
  Future<SyscallResult<TaskBoundPromptTurnOutcome>> runTaskBoundPromptTurn({
    required ManagedActorSession session,
    required String taskId,
    required String userInput,
    required List<ImageAttachmentRef> userImages,
    required String executionMode,
    ExecutionPriority? explicitPriority,
    String? modelOverride,
    String? reasoningEffortOverride,
    required bool hasReasoningEffortOverride,
    required bool hasExplicitReasoningEffortOverride,
    required void Function(Map<String, dynamic> teamEventPayload) emitSessionTeamEvent,
  });

  /// Handles `_fm_agent_os/jj_diff` when `params["taskId"]` is non-null.
  Future<SyscallResult<Map<String, dynamic>>> handleTaskDiff({
    required ManagedActorSession session,
    required String taskId,
  });

  /// Handles `_fm_agent_os/tx_squash` when `params["taskId"]` is non-null.
  Future<SyscallResult<Map<String, dynamic>>> handleTaskSquash({
    required ManagedActorSession session,
    required String taskId,
    String? message,
    required void Function(Map<String, dynamic> teamEventPayload) emitSessionTeamEvent,
  });

  /// Handles `_fm_agent_os/signal` when `params["taskId"]` is non-null.
  Future<SyscallResult<ProcessSignalDispatchResult>> handleTaskSignal({
    required ManagedActorSession session,
    required ProcessSignalKind signal,
    required String taskId,
    int? explicitPid,
    String? constraintMessage,
    required bool cascadeChildren,
  });
}

/// Optional narrow RPC delegate registered by a mounted group-discussion Ring 1
/// [SystemService] (`ConferenceSystemService`) to coordinate core `chat_history`
/// and `chat_new_session` endpoints ([D-2703]).
abstract interface class GroupChatRpcDelegate {
  /// Returns `true` if a human-facing `chat:group` discussion round is currently
  /// active for [agentHomeDir].
  bool isGroupDiscussionActive(String agentHomeDir);

  /// Hook invoked after `chat_new_session(mode: 'group')` resets group sessions
  /// and clears the `chat:group` timeline for [agentHomeDir].
  FutureOr<void> onGroupChatSessionReset(String agentHomeDir) {}
}

/// Core host capabilities required by every mounted Ring 1 [SystemService] ([D-2307], [D-2402]).
abstract interface class ServiceHostCore {
  DateTime Function() get clock;
  bool get isDisposed;
  String? get activeWorkspaceCwd;
  String? get activeAgentHomeDir;

  /// Service-scoped Plane 3 event bus port enforcing `<serviceId>.*` publish ownership ([D-2402]).
  SystemEventPort get eventBus;

  /// Emits a JSON-RPC notification (`method`, `params`) to the connected ACP peer.
  void sendNotification(String method, Map<String, dynamic> params);
}

/// Optional workspace and Bot Home resolution capabilities for Ring 1 [SystemService]s ([D-2307]).
abstract interface class ServiceHostWorkspace {
  JjRepositoryLockRegistry get repoLockRegistry;
  String get jjExecutable;
  Set<String> get knownAgentHomeDirs;

  /// Resolves optional `agentHomeDir` from `params`, `sessionId`, or active scope.
  Future<String?> resolveOptionalAgentHomeDir(Map<String, dynamic> params);

  /// Resolves active workspace `cwd` from `params`, `sessionId`, or active scope.
  String? resolveActiveWorkspaceCwd(Map<String, dynamic> params);
}

/// Optional runtime execution, session, and event capabilities for Ring 1 [SystemService]s ([D-2307]).
abstract interface class ServiceHostRuntime {
  ActorSessionManager get actorManager;
  BackgroundJobPort get backgroundJobs;
  ProviderExecutionQueue get providerQueue;
  ModelCatalogService get modelCatalogService;
  PersonaInspectionService get personaInspectionService;
  ProcessSignalDispatcher get processSignalDispatcher;
  ActorBootstrapFactory? get bootstrapFactory;
  int get chatMaxStepsPerTurn;
  int get autonomousMaxStepsPerTurn;

  /// Resolves an active in-memory [ManagedActorSession] by `params["sessionId"]`
  /// (throws `-32602` / `-32000` JsonRpcException matching `AcpServerHost.requireSession`).
  ManagedActorSession requireActiveSession(Map<String, dynamic> params);

  /// Resolves or reloads a [ManagedActorSession] by `params["sessionId"]`.
  Future<ManagedActorSession> requireOrReloadManagedSession(
    Map<String, dynamic> params,
  );

  /// Resolves `ModelPolicy` for `(agentHomeDir, cwd)`.
  ModelPolicy resolvePolicyForScope({
    required String? agentHomeDir,
    required String cwd,
  });

  /// Customizes a base [KernelBootstrapConfig] for auxiliary read-only analysis sessions
  /// (e.g. `TaskDecompositionService`).
  KernelBootstrapConfig customizeAuxiliaryBootstrapConfig(
    KernelBootstrapConfig base,
  );

  /// Emits `_fm_agent_os/team_event` (or session-scoped team event when [sessionId] is known).
  void emitTeamEvent(TeamEvent event, {String? sessionId});

  /// Emits `_fm_agent_os/chat_event` (`eventKind: 'task_notification'`) for [entry].
  void emitChatTaskNotification(ChatTimelineEntry entry);

  /// Optional decoupled internal Decision evaluation port ([D-3012]).
  RuntimeDecisionEvaluationPort? get decisionEvaluationPort;

  /// Registers or clears (`null`) the optional decoupled internal Decision evaluation port ([D-3012]).
  void setDecisionEvaluationPort(RuntimeDecisionEvaluationPort? port);
}

/// Optional extension registration hooks for Ring 1 [SystemService]s ([D-2307], [D-2703]).
abstract interface class ServiceHostExtensions {
  /// Registers a [PersonaUsageGuard] onto `PersonaManagementService`.
  void registerPersonaUsageGuard(PersonaUsageGuard guard);

  /// Registers the single optional [TaskBoundRpcDelegate] (throws [StateError] on duplicate).
  void registerTaskBoundRpcDelegate(TaskBoundRpcDelegate delegate);

  /// Registers the single optional [GroupChatRpcDelegate] (throws [StateError] on duplicate).
  void registerGroupChatRpcDelegate(GroupChatRpcDelegate delegate);

  /// Registers the single optional [ApprovalInterceptor] (throws [StateError] on duplicate; [D-4201]).
  void registerApprovalInterceptor(ApprovalInterceptor interceptor);
}

/// Role-scoped facade bundle for services that only need a subset of host capabilities ([D-2307]).
class ServiceHostContext {
  const ServiceHostContext({
    required this.core,
    this.workspace,
    this.runtime,
    this.extensions,
  });

  factory ServiceHostContext.fromHost(SystemServiceHost host) =>
      ServiceHostContext(
        core: host,
        workspace: host,
        runtime: host,
        extensions: host,
      );

  final ServiceHostCore core;
  final ServiceHostWorkspace? workspace;
  final ServiceHostRuntime? runtime;
  final ServiceHostExtensions? extensions;
}

/// Full Ring 1 host surface implemented by `AcpServer` (composed of the 4 narrow facades; [D-2010], [D-2307]).
abstract interface class SystemServiceHost
    implements
        ServiceHostCore,
        ServiceHostWorkspace,
        ServiceHostRuntime,
        ServiceHostExtensions {}

/// Pluggable Ring 1 system service contract ([D-2010], [D-2207]).
abstract interface class SystemService {
  /// Single-source declarative manifest defining service metadata, commands,
  /// exposure tiers, display formatters, owned prefixes, and RPC declarations.
  ServiceManifest get manifest;

  /// Unique identifier derived from [manifest] (e.g. `'kanban'`, `'notes'`).
  String get serviceId => manifest.serviceId;

  /// Synchronously binds to [host] during `AcpServer` construction.
  void onMount(SystemServiceHost host);

  /// Synchronously registers extension JSON-RPC methods onto [registrar].
  void registerRpcRoutes(ServiceRpcRegistrar registrar);

  /// Resolves [SessionLifecyclePolicy] for [sessionKey] (used on both fresh creation and snapshot reload).
  SessionLifecyclePolicy? resolveSessionPolicy(
    SessionKey sessionKey,
    ExecutionRoots roots,
  ) =>
      null;

  /// Contributes capabilities, VFS ACLs, catalog entries, live syscalls, and prompt hints to a session.
  ServiceSessionContribution contributeToSession(
    ServiceSessionCompilationContext ctx,
  ) =>
      ServiceSessionContribution.empty;

  /// Contributes top-level status fields into `_fm_agent_os/status` (both daemon-wide and per-session).
  Map<String, dynamic> contributeStatus({ManagedActorSession? session}) =>
      const <String, dynamic>{};

  /// Pre-flight check invoked BEFORE `_fm_agent_os/workspace_switch` detaches [previousAgentHomeDir].
  /// Returning `true` causes `workspace_switch` to fail closed with `ECONFLICT: BOT_JOBS_ACTIVE`.
  FutureOr<bool> hasActiveBotHomeJobs(
    String previousAgentHomeDir, {
    String? activeWorkspaceCwd,
  }) =>
      false;

  /// Hook invoked during `_fm_agent_os/workspace_switch` after `cwd`/`agentHomeDir` pre-validation
  /// and before chat session rebind. Returning a non-null [SyscallError] aborts the switch fail-closed.
  Future<SyscallError?> onBeforeWorkspaceSwitch({
    required String newCwd,
    required String? newAgentHomeDir,
    required bool detachBotHome,
  }) async =>
      null;

  /// Asynchronously releases subscriptions, timers, and registries in reverse mount order during `AcpServer.dispose()`.
  Future<void> dispose();
}
