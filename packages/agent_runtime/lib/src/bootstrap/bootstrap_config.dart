import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
// ignore: depend_on_referenced_packages
import 'package:meta/meta.dart';

import '../kernel_bootstrap.dart';
import '../persona/persona_directory_router.dart';
import '../services/service_registry.dart';
import '../services/system_event_bus.dart';
import '../sub_agent_worker.dart';
import '../syscalls/syscall_catalog.dart';

/// Working-copy cascade sync hook contributed by a Ring 1 `SystemService`
/// ([D-2008]; wired through `BootstrapDriverWiring` into host/exec drivers).
typedef CustomWorkingCopySyncHandler =
    Future<SyscallResult<JjAuditInfo>> Function(
  ProcessControlBlock pcb,
  JjDriver jjDriver,
);

/// Session derivation kind controlling which runtime settings are inherited
/// vs isolated when calling [KernelBootstrapConfig.deriveChildSession] ([D-1917]).
enum DerivedSessionKind {
  /// `sys_ask_persona`: read-only CSpace, PersonaConsultBudget, Stage 1 single-process,
  /// `ExecutionPriority.high`, and `startupReasoningEffort` cleared so the consulted
  /// persona's own `preferredReasoningEffort` takes precedence ([D-1007]).
  personaConsult,

  /// `RetrospectiveRunner`: isolated `ws-retro-*`, skill-growth CSpace, `ExecutionPriority.low`, Stage 1.
  retrospective,

  /// Autonomous task execution / review session binding ([D-2007]): inherits
  /// service contributions (see `KernelBootstrapConfig.deriveChildSession` matrix).
  autonomousTaskExecution,

  /// Snapshot rehydration / workspace rebind inheriting daemon-shared infrastructure.
  rehydratedActor,
}

/// Immutable workspace, persona root, session identity, and Jujutsu binding settings ([D-1303]).
class WorkspaceRootsConfig {
  const WorkspaceRootsConfig({
    required this.workspaceHostRoot,
    this.agentHomeDir,
    this.personaId,
    this.executionRoots,
    this.runPhaseOverride,
    this.sessionId,
    this.sessionUuid,
    this.jjWorkspaceName,
    this.jjWorkspaceRoot,
    this.initialJjTxContext,
    this.jjExecutable = 'jj',
  });

  final String workspaceHostRoot;

  /// Optional Bot Home jj repository root for Mode B / Mode C ([D-802]).
  final String? agentHomeDir;

  /// Optional persona identifier (`'default'` for Mode B, `<id>` for Mode C; [D-802]).
  final String? personaId;

  /// Optional pre-resolved [ExecutionRoots] bypassing re-resolution ([D-802]).
  final ExecutionRoots? executionRoots;

  /// Optional explicit [SessionRunPhase] override (e.g., for testing or RetrospectiveRunner).
  final SessionRunPhase? runPhaseOverride;

  final String? sessionId;
  final String? sessionUuid;

  /// Optional isolated Jujutsu workspace name bound to the LeadAgent PCB (e.g. `ws-card-<cardId>`; [D-905]).
  final String? jjWorkspaceName;

  /// Optional isolated Jujutsu workspace host directory bound to the LeadAgent PCB ([D-905]).
  final String? jjWorkspaceRoot;

  /// Optional initial [JjTxContext] seed for isolated card/task sessions ([D-905]).
  final JjTxContext? initialJjTxContext;

  final String jjExecutable;

  WorkspaceRootsConfig copyWith({
    String? workspaceHostRoot,
    String? agentHomeDir,
    String? personaId,
    ExecutionRoots? executionRoots,
    SessionRunPhase? runPhaseOverride,
    String? sessionId,
    String? sessionUuid,
    String? jjWorkspaceName,
    String? jjWorkspaceRoot,
    JjTxContext? initialJjTxContext,
    String? jjExecutable,
  }) {
    return WorkspaceRootsConfig(
      workspaceHostRoot: workspaceHostRoot ?? this.workspaceHostRoot,
      agentHomeDir: agentHomeDir ?? this.agentHomeDir,
      personaId: personaId ?? this.personaId,
      executionRoots: executionRoots ?? this.executionRoots,
      runPhaseOverride: runPhaseOverride ?? this.runPhaseOverride,
      sessionId: sessionId ?? this.sessionId,
      sessionUuid: sessionUuid ?? this.sessionUuid,
      jjWorkspaceName: jjWorkspaceName ?? this.jjWorkspaceName,
      jjWorkspaceRoot: jjWorkspaceRoot ?? this.jjWorkspaceRoot,
      initialJjTxContext: initialJjTxContext ?? this.initialJjTxContext,
      jjExecutable: jjExecutable ?? this.jjExecutable,
    );
  }
}

/// Immutable LLM provider endpoints, model/reasoning defaults, policy, paging, and
/// context window configuration ([D-1303]).
class ModelRuntimeConfig {
  const ModelRuntimeConfig({
    this.startupModel,
    this.startupFallbackModel,
    this.startupReasoningEffort,
    this.localOllamaBaseUrl,
    this.ollamaCloudBaseUrl,
    this.openRouterBaseUrl,
    this.openAiBaseUrl,
    this.geminiBaseUrl,
    this.nousPortalBaseUrl,
    this.openCodeGoBaseUrl,
    this.openAiCompatBaseUrl,
    this.providerBaseUrls = const <String, String>{},
    this.keepAlive = '15m',
    this.requestTimeout = const Duration(seconds: 120),
    this.maxContextTokens,
    this.modelPolicy,
    this.llmDrivers,
    this.llmRouter,
    this.envLoader,
    this.redactor,
    this.projector = const CanonicalIrProjector(),
    this.contextWindowSource,
    this.contextWindowConfig = const ContextWindowConfig(),
    this.pagerWatermarkConfig = const PagerWatermarkConfig(),
    this.pageFreshnessChecker,
    this.dirtySwapBackend,
    this.ollamaMetadataClient,
    this.llmRetryPolicy = const LlmRetryPolicy(),
    this.mediaBlobStore,
    this.modelCatalogService,
    this.visionCapabilityResolver,
    this.fallbackConfigDir,
  });

  /// Explicit CLI `--model` override (Priority 3 in 6-stage [ModelResolver]).
  final String? startupModel;

  /// Daemon `--default-model` fallback (Priority 5 in 6-stage [ModelResolver], [D-807]).
  final String? startupFallbackModel;

  /// Explicit CLI `--reasoning-effort` override (Priority 3 in 6-stage [ReasoningEffortResolver], [D-1007]).
  final String? startupReasoningEffort;

  final String? localOllamaBaseUrl;
  final String? ollamaCloudBaseUrl;
  final String? openRouterBaseUrl;
  final String? openAiBaseUrl;
  final String? geminiBaseUrl;
  final String? nousPortalBaseUrl;
  final String? openCodeGoBaseUrl;
  final String? openAiCompatBaseUrl;
  final Map<String, String> providerBaseUrls;
  final String keepAlive;
  final Duration requestTimeout;
  final int? maxContextTokens;
  final ModelPolicy? modelPolicy;
  final Map<LlmProviderId, LlmDriver>? llmDrivers;
  final LlmRouter? llmRouter;
  final LlmEnvLoader? envLoader;
  final SecretRedactor? redactor;
  final CanonicalIrProjector projector;
  final ContextWindowSource? contextWindowSource;
  final ContextWindowConfig contextWindowConfig;
  final PagerWatermarkConfig pagerWatermarkConfig;
  final PageFreshnessChecker? pageFreshnessChecker;
  final DirtySwapBackend? dirtySwapBackend;
  final OllamaMetadataClient? ollamaMetadataClient;
  final LlmRetryPolicy llmRetryPolicy;
  final MediaBlobStore? mediaBlobStore;
  final ModelCatalogService? modelCatalogService;
  final VisionCapabilityResolver? visionCapabilityResolver;

  /// Optional lower-priority directory for `.agent_os/{.env,models.json}` fallback (e.g. `--fallback-cwd`).
  final String? fallbackConfigDir;

  /// Convenience aliases matching `[D-1303]` naming.
  String? get ollamaBaseUrl => localOllamaBaseUrl;
  String get ollamaKeepAlive => keepAlive;
  ContextWindowSource? get contextWindowResolver => contextWindowSource;

  ModelRuntimeConfig copyWith({
    String? startupModel,
    String? startupFallbackModel,
    String? startupReasoningEffort,
    bool clearStartupReasoningEffort = false,
    String? localOllamaBaseUrl,
    String? ollamaCloudBaseUrl,
    String? openRouterBaseUrl,
    String? openAiBaseUrl,
    String? geminiBaseUrl,
    String? nousPortalBaseUrl,
    String? openCodeGoBaseUrl,
    String? openAiCompatBaseUrl,
    Map<String, String>? providerBaseUrls,
    String? keepAlive,
    Duration? requestTimeout,
    int? maxContextTokens,
    ModelPolicy? modelPolicy,
    Map<LlmProviderId, LlmDriver>? llmDrivers,
    LlmRouter? llmRouter,
    LlmEnvLoader? envLoader,
    SecretRedactor? redactor,
    CanonicalIrProjector? projector,
    ContextWindowSource? contextWindowSource,
    ContextWindowConfig? contextWindowConfig,
    PagerWatermarkConfig? pagerWatermarkConfig,
    PageFreshnessChecker? pageFreshnessChecker,
    DirtySwapBackend? dirtySwapBackend,
    OllamaMetadataClient? ollamaMetadataClient,
    LlmRetryPolicy? llmRetryPolicy,
    MediaBlobStore? mediaBlobStore,
    ModelCatalogService? modelCatalogService,
    VisionCapabilityResolver? visionCapabilityResolver,
    String? fallbackConfigDir,
  }) {
    return ModelRuntimeConfig(
      startupModel: startupModel ?? this.startupModel,
      startupFallbackModel: startupFallbackModel ?? this.startupFallbackModel,
      startupReasoningEffort: clearStartupReasoningEffort
          ? null
          : (startupReasoningEffort ?? this.startupReasoningEffort),
      localOllamaBaseUrl: localOllamaBaseUrl ?? this.localOllamaBaseUrl,
      ollamaCloudBaseUrl: ollamaCloudBaseUrl ?? this.ollamaCloudBaseUrl,
      openRouterBaseUrl: openRouterBaseUrl ?? this.openRouterBaseUrl,
      openAiBaseUrl: openAiBaseUrl ?? this.openAiBaseUrl,
      geminiBaseUrl: geminiBaseUrl ?? this.geminiBaseUrl,
      nousPortalBaseUrl: nousPortalBaseUrl ?? this.nousPortalBaseUrl,
      openCodeGoBaseUrl: openCodeGoBaseUrl ?? this.openCodeGoBaseUrl,
      openAiCompatBaseUrl: openAiCompatBaseUrl ?? this.openAiCompatBaseUrl,
      providerBaseUrls: providerBaseUrls ?? this.providerBaseUrls,
      keepAlive: keepAlive ?? this.keepAlive,
      requestTimeout: requestTimeout ?? this.requestTimeout,
      maxContextTokens: maxContextTokens ?? this.maxContextTokens,
      modelPolicy: modelPolicy ?? this.modelPolicy,
      llmDrivers: llmDrivers ?? this.llmDrivers,
      llmRouter: llmRouter ?? this.llmRouter,
      envLoader: envLoader ?? this.envLoader,
      redactor: redactor ?? this.redactor,
      projector: projector ?? this.projector,
      contextWindowSource: contextWindowSource ?? this.contextWindowSource,
      contextWindowConfig: contextWindowConfig ?? this.contextWindowConfig,
      pagerWatermarkConfig: pagerWatermarkConfig ?? this.pagerWatermarkConfig,
      pageFreshnessChecker: pageFreshnessChecker ?? this.pageFreshnessChecker,
      dirtySwapBackend: dirtySwapBackend ?? this.dirtySwapBackend,
      ollamaMetadataClient: ollamaMetadataClient ?? this.ollamaMetadataClient,
      llmRetryPolicy: llmRetryPolicy ?? this.llmRetryPolicy,
      mediaBlobStore: mediaBlobStore ?? this.mediaBlobStore,
      modelCatalogService: modelCatalogService ?? this.modelCatalogService,
      visionCapabilityResolver:
          visionCapabilityResolver ?? this.visionCapabilityResolver,
      fallbackConfigDir: fallbackConfigDir ?? this.fallbackConfigDir,
    );
  }
}

/// Immutable stage, quota, step budget, and idle reload settings ([D-1303]).
class QuotaAndStepConfig {
  const QuotaAndStepConfig({
    this.enableStage2Multiprocess = false,
    this.enableStage3Team = false,
    this.quota = ResourceQuota.stage1Default,
    this.quotaLedger,
    this.maxStepsPerTurn = 64,
    this.maxStepsPerTurnProvider,
    this.maxActiveProcesses,
    this.ioCapConfig = const IoCapConfig(),
    this.contextReloadIdleThreshold = const Duration(minutes: 15),
    this.executionPriority = ExecutionPriority.normal,
    this.consultBudget,
  });

  final bool enableStage2Multiprocess;
  final bool enableStage3Team;
  final ResourceQuota quota;
  final QuotaLedger? quotaLedger;
  final int maxStepsPerTurn;
  final int Function()? maxStepsPerTurnProvider;
  final int? maxActiveProcesses;
  final IoCapConfig ioCapConfig;

  /// Idle duration threshold before pending context updates trigger a Segment 0 generation reload ([D-805]).
  final Duration contextReloadIdleThreshold;

  /// Initial [ExecutionPriority] assigned to the LeadAgent PCB ([D-816]).
  final ExecutionPriority executionPriority;

  /// Optional consultation mini-bucket budget override ([D-908] §7.2).
  final PersonaConsultBudget? consultBudget;

  /// Effective runtime stage (`1`, `2`, or `3`).
  int get stage {
    if (enableStage3Team) {
      return 3;
    }
    if (enableStage2Multiprocess || quota.maxChildProcesses > 0) {
      return 2;
    }
    return 1;
  }

  int get maxSyscallsPerTurn => quota.maxSyscallCountPerTurn;
  int? get maxTotalTokens => quota.maxTotalTokens;
  int? get maxWallTimeMs => quota.maxWallTimeMs;
  int get maxChildProcesses => quota.maxChildProcesses;

  QuotaAndStepConfig copyWith({
    bool? enableStage2Multiprocess,
    bool? enableStage3Team,
    ResourceQuota? quota,
    QuotaLedger? quotaLedger,
    int? maxStepsPerTurn,
    int Function()? maxStepsPerTurnProvider,
    int? maxActiveProcesses,
    IoCapConfig? ioCapConfig,
    Duration? contextReloadIdleThreshold,
    ExecutionPriority? executionPriority,
    PersonaConsultBudget? consultBudget,
  }) {
    return QuotaAndStepConfig(
      enableStage2Multiprocess:
          enableStage2Multiprocess ?? this.enableStage2Multiprocess,
      enableStage3Team: enableStage3Team ?? this.enableStage3Team,
      quota: quota ?? this.quota,
      quotaLedger: quotaLedger ?? this.quotaLedger,
      maxStepsPerTurn: maxStepsPerTurn ?? this.maxStepsPerTurn,
      maxStepsPerTurnProvider:
          maxStepsPerTurnProvider ?? this.maxStepsPerTurnProvider,
      maxActiveProcesses: maxActiveProcesses ?? this.maxActiveProcesses,
      ioCapConfig: ioCapConfig ?? this.ioCapConfig,
      contextReloadIdleThreshold:
          contextReloadIdleThreshold ?? this.contextReloadIdleThreshold,
      executionPriority: executionPriority ?? this.executionPriority,
      consultBudget: consultBudget ?? this.consultBudget,
    );
  }
}

/// Immutable skills, MCP, execution policy, and syscall extension settings ([D-1303]).
class McpAndSkillsConfig {
  const McpAndSkillsConfig({
    this.skillsDirs = const <String>[],
    this.skillsDirEnv,
    this.mcpServers = const <McpServerSpec>[],
    this.execPolicy,
    this.onExecPolicyWarning,
    this.systemInstruction,
    this.enableAntiGitHabitGuard = true,
    this.leadCspace,
    this.extraSyscalls = const <SyscallDefinition>[],
    this.extraToolSchemas = const <SyscallToolSchema>[],
    this.extraServiceCapabilities = const <CapabilityEntry>[],
    this.extensionCatalogEntries = const <SyscallCatalogEntry>[],
    this.extraBotHomeReadOnlySubpaths = const <String>[],
    this.extraBotHomeWritableExceptionSubpaths = const <String>[],
    this.extraStage3ToolBullets = const <String>[],
    this.customPostWorkerHint,
    this.extraGroupChatActionHints = const <String>[],
    this.serviceRegistry,
    this.appliedServiceIds = const <String>{},
  });

  /// Repeatable `--skills-dir <path>` directories in priority order ([D-203], [D-219], [D-806]).
  final List<String> skillsDirs;

  /// Optional override for `AGENT_OS_SKILLS_DIR` environment value ([D-203], [D-219], [D-806]).
  final String? skillsDirEnv;

  final List<McpServerSpec> mcpServers;
  final ExecPolicyConfig? execPolicy;
  final void Function(String message)? onExecPolicyWarning;
  final String? systemInstruction;
  final bool enableAntiGitHabitGuard;
  final CapabilityTable? leadCspace;
  final List<SyscallDefinition> extraSyscalls;
  final List<SyscallToolSchema> extraToolSchemas;

  /// Ring 1 service `svc:*` capabilities granted in Task Phase ([D-2003], [D-2007]).
  final List<CapabilityEntry> extraServiceCapabilities;

  /// Ring 1 service catalog extensions composed with core entries ([D-2003]).
  final List<SyscallCatalogEntry> extensionCatalogEntries;

  /// Extra Bot Home read-only VFS subpaths contributed by a service ([D-2008]).
  final List<String> extraBotHomeReadOnlySubpaths;

  /// Extra Bot Home writable exception subpaths contributed by a service ([D-2008]).
  final List<String> extraBotHomeWritableExceptionSubpaths;

  /// Extra Stage 3 tool bullets contributed by a service ([D-2008]).
  final List<String> extraStage3ToolBullets;

  /// Optional custom post-worker hint replacing the core default text ([D-2008]).
  final String? customPostWorkerHint;

  /// Extra group-chat action hints contributed by a service ([D-2008]).
  final List<String> extraGroupChatActionHints;

  /// Optional mounted Ring 1 [ServiceRegistry] governing `ServiceManifest`-based
  /// discovery, execution, and exposure control ([D-2212]).
  final ServiceRegistry? serviceRegistry;

  /// Set of `serviceId`s whose contributions have already been applied to this config
  /// (replaces marker heuristics; [D-2212]).
  final Set<String> appliedServiceIds;

  McpAndSkillsConfig copyWith({
    List<String>? skillsDirs,
    String? skillsDirEnv,
    List<McpServerSpec>? mcpServers,
    ExecPolicyConfig? execPolicy,
    void Function(String message)? onExecPolicyWarning,
    String? systemInstruction,
    bool? enableAntiGitHabitGuard,
    CapabilityTable? leadCspace,
    List<SyscallDefinition>? extraSyscalls,
    List<SyscallToolSchema>? extraToolSchemas,
    List<CapabilityEntry>? extraServiceCapabilities,
    List<SyscallCatalogEntry>? extensionCatalogEntries,
    List<String>? extraBotHomeReadOnlySubpaths,
    List<String>? extraBotHomeWritableExceptionSubpaths,
    List<String>? extraStage3ToolBullets,
    String? customPostWorkerHint,
    bool clearCustomPostWorkerHint = false,
    List<String>? extraGroupChatActionHints,
    ServiceRegistry? serviceRegistry,
    bool clearServiceRegistry = false,
    Set<String>? appliedServiceIds,
  }) {
    return McpAndSkillsConfig(
      skillsDirs: skillsDirs ?? this.skillsDirs,
      skillsDirEnv: skillsDirEnv ?? this.skillsDirEnv,
      mcpServers: mcpServers ?? this.mcpServers,
      execPolicy: execPolicy ?? this.execPolicy,
      onExecPolicyWarning: onExecPolicyWarning ?? this.onExecPolicyWarning,
      systemInstruction: systemInstruction ?? this.systemInstruction,
      enableAntiGitHabitGuard:
          enableAntiGitHabitGuard ?? this.enableAntiGitHabitGuard,
      leadCspace: leadCspace ?? this.leadCspace,
      extraSyscalls: extraSyscalls ?? this.extraSyscalls,
      extraToolSchemas: extraToolSchemas ?? this.extraToolSchemas,
      extraServiceCapabilities:
          extraServiceCapabilities ?? this.extraServiceCapabilities,
      extensionCatalogEntries:
          extensionCatalogEntries ?? this.extensionCatalogEntries,
      extraBotHomeReadOnlySubpaths:
          extraBotHomeReadOnlySubpaths ?? this.extraBotHomeReadOnlySubpaths,
      extraBotHomeWritableExceptionSubpaths:
          extraBotHomeWritableExceptionSubpaths ??
              this.extraBotHomeWritableExceptionSubpaths,
      extraStage3ToolBullets:
          extraStage3ToolBullets ?? this.extraStage3ToolBullets,
      customPostWorkerHint: clearCustomPostWorkerHint
          ? null
          : (customPostWorkerHint ?? this.customPostWorkerHint),
      extraGroupChatActionHints:
          extraGroupChatActionHints ?? this.extraGroupChatActionHints,
      serviceRegistry: clearServiceRegistry
          ? null
          : (serviceRegistry ?? this.serviceRegistry),
      appliedServiceIds: appliedServiceIds ?? this.appliedServiceIds,
    );
  }
}

/// Immutable daemon collaborators, hooks, approval handlers, and event observers ([D-1303]).
class RuntimeCollaboratorsConfig {
  const RuntimeCollaboratorsConfig({
    this.repoLockRegistry,
    this.providerExecutionQueue,
    this.childWorkerBackend,
    this.hooks = const <SyscallHook>[],
    this.llmHooks = const <LlmHook>[],
    this.txHooks = const <TxHook>[],
    this.serviceSyscallHooks = const <SyscallHook>[],
    this.serviceTxHooks = const <TxHook>[],
    this.serviceLlmHooks = const <LlmHook>[],
    this.approvalHandler,
    this.webSearchBackend,
    @visibleForTesting this.webFetchTransport,
    this.enableStructuredStopSyscalls = false,
    this.isConsultSession = false,
    this.isGroupChatSession = false,
    this.sessionContextIdProvider,
    this.onLlmStreamEvent,
    this.onProcessLlmStreamEvent,
    this.onLlmRetry,
    this.onPagingReport,
    this.onTeamEvent,
    this.eventBus,
    this.clock,
    this.runtimeSyscallBuilders =
        const <List<SyscallDefinition> Function(KernelBootstrap)>[],
    this.customWorkingCopySyncForPcb,
  });

  /// Daemon-shared `.jj/repo` lock registry ([D-813]).
  final JjRepositoryLockRegistry? repoLockRegistry;

  /// Daemon-shared provider priority execution queue ([D-816], `TA-01`).
  final ProviderExecutionQueue? providerExecutionQueue;

  final ChildWorkerBackend? childWorkerBackend;
  final List<SyscallHook> hooks;

  /// Pre/Post LLM hooks invoked in FIFO order around `sys_llm_chat` ([D-203], [D-220]).
  final List<LlmHook> llmHooks;

  /// Stage 3.5 transaction hooks invoked in FIFO order before `sys_tx_squash` approval ([D-202], [D-220]).
  final List<TxHook> txHooks;

  /// Service-contributed syscall hooks synthesized in deterministic `serviceId` ascending order ([D-2909]).
  final List<SyscallHook> serviceSyscallHooks;

  /// Service-contributed Stage 3.5 transaction hooks synthesized in `serviceId` ascending order ([D-2909]).
  final List<TxHook> serviceTxHooks;

  /// Service-contributed pre/post LLM hooks synthesized in `serviceId` ascending order ([D-2909]).
  final List<LlmHook> serviceLlmHooks;

  final ApprovalHandler? approvalHandler;

  /// Optional custom [WebSearchBackend] (defaults to [OllamaWebSearchBackend], [D-216]).
  final WebSearchBackend? webSearchBackend;

  /// Test-only [WebFetchTransport] DI hook for Layer B injection tests ([D-205]).
  final WebFetchTransport? webFetchTransport;

  /// Explicitly enables `sys_request_input` / `sys_report_blocked` even in Mode A ([D-817]).
  final bool enableStructuredStopSyscalls;

  /// When `true`, constructs a strictly read-only short-lived `sys_ask_persona` consultation session ([D-909]).
  final bool isConsultSession;

  /// When `true`, constructs a group-chat discussion session (`contextId == 'chat:group'`) with
  /// read-only `/workspace` VFS ACL and scoped core/shared-board syscalls,
  /// and strict exclusion of [groupChatDeniedSyscalls] ([D-1407]).
  final bool isGroupChatSession;

  /// Optional provider returning the owning session's logical `contextId` (e.g., `'chat:direct:architect'`,
  /// `'chat:group'`) for automatic `originChatContextId` attribution on board syscalls ([D-1403]).
  final String? Function()? sessionContextIdProvider;

  final LlmStreamObserver? onLlmStreamEvent;
  final LlmPidStreamObserver? onProcessLlmStreamEvent;
  final LlmRetryObserver? onLlmRetry;
  final PagingReportObserver? onPagingReport;

  /// Optional callback notified on `sys_ask_persona` / `sys_dispatch_card` team collaboration events ([D-914]).
  final void Function(TeamEvent event)? onTeamEvent;

  /// Optional daemon-shared Plane 3 [SystemEventBus] receiving `kernel.*` lifecycle & audit events ([D-2404]).
  final SystemEventBus? eventBus;

  /// Injectable clock for deterministic generation reload & structured stop timestamps (`TA-03`).
  final DateTime Function()? clock;

  /// Runtime syscall builders evaluated after `KernelBootstrap._(...)`
  /// construction completes ([D-2007], RV-003).
  final List<List<SyscallDefinition> Function(KernelBootstrap bootstrap)>
      runtimeSyscallBuilders;

  /// Optional working-copy cascade sync hook contributed by a service ([D-2008]).
  final CustomWorkingCopySyncHandler? customWorkingCopySyncForPcb;

  RuntimeCollaboratorsConfig copyWith({
    JjRepositoryLockRegistry? repoLockRegistry,
    ProviderExecutionQueue? providerExecutionQueue,
    ChildWorkerBackend? childWorkerBackend,
    List<SyscallHook>? hooks,
    List<LlmHook>? llmHooks,
    List<TxHook>? txHooks,
    List<SyscallHook>? serviceSyscallHooks,
    List<TxHook>? serviceTxHooks,
    List<LlmHook>? serviceLlmHooks,
    ApprovalHandler? approvalHandler,
    WebSearchBackend? webSearchBackend,
    WebFetchTransport? webFetchTransport,
    bool? enableStructuredStopSyscalls,
    bool? isConsultSession,
    bool? isGroupChatSession,
    String? Function()? sessionContextIdProvider,
    LlmStreamObserver? onLlmStreamEvent,
    LlmPidStreamObserver? onProcessLlmStreamEvent,
    LlmRetryObserver? onLlmRetry,
    PagingReportObserver? onPagingReport,
    void Function(TeamEvent event)? onTeamEvent,
    bool clearOnTeamEvent = false,
    SystemEventBus? eventBus,
    bool clearEventBus = false,
    DateTime Function()? clock,
    List<List<SyscallDefinition> Function(KernelBootstrap bootstrap)>?
        runtimeSyscallBuilders,
    CustomWorkingCopySyncHandler? customWorkingCopySyncForPcb,
    bool clearCustomWorkingCopySyncForPcb = false,
  }) {
    return RuntimeCollaboratorsConfig(
      repoLockRegistry: repoLockRegistry ?? this.repoLockRegistry,
      providerExecutionQueue:
          providerExecutionQueue ?? this.providerExecutionQueue,
      childWorkerBackend: childWorkerBackend ?? this.childWorkerBackend,
      hooks: hooks ?? this.hooks,
      llmHooks: llmHooks ?? this.llmHooks,
      txHooks: txHooks ?? this.txHooks,
      serviceSyscallHooks: serviceSyscallHooks ?? this.serviceSyscallHooks,
      serviceTxHooks: serviceTxHooks ?? this.serviceTxHooks,
      serviceLlmHooks: serviceLlmHooks ?? this.serviceLlmHooks,
      approvalHandler: approvalHandler ?? this.approvalHandler,
      webSearchBackend: webSearchBackend ?? this.webSearchBackend,
      // ignore: invalid_use_of_visible_for_testing_member
      webFetchTransport: webFetchTransport ?? this.webFetchTransport,
      enableStructuredStopSyscalls:
          enableStructuredStopSyscalls ?? this.enableStructuredStopSyscalls,
      isConsultSession: isConsultSession ?? this.isConsultSession,
      isGroupChatSession: isGroupChatSession ?? this.isGroupChatSession,
      sessionContextIdProvider:
          sessionContextIdProvider ?? this.sessionContextIdProvider,
      onLlmStreamEvent: onLlmStreamEvent ?? this.onLlmStreamEvent,
      onProcessLlmStreamEvent:
          onProcessLlmStreamEvent ?? this.onProcessLlmStreamEvent,
      onLlmRetry: onLlmRetry ?? this.onLlmRetry,
      onPagingReport: onPagingReport ?? this.onPagingReport,
      onTeamEvent: clearOnTeamEvent ? null : (onTeamEvent ?? this.onTeamEvent),
      eventBus: clearEventBus ? null : (eventBus ?? this.eventBus),
      clock: clock ?? this.clock,
      runtimeSyscallBuilders:
          runtimeSyscallBuilders ?? this.runtimeSyscallBuilders,
      customWorkingCopySyncForPcb: clearCustomWorkingCopySyncForPcb
          ? null
          : (customWorkingCopySyncForPcb ??
              this.customWorkingCopySyncForPcb),
    );
  }
}

/// Configuration options for [KernelBootstrap.create] structured into 5 concern-oriented
/// immutable value objects while preserving 100% flat constructor/getter compatibility
/// and providing an exhaustive single [copyWith] ([D-001], [D-022], [D-802]..[D-818], [D-1303]).
class KernelBootstrapConfig {
  KernelBootstrapConfig({
    required String workspaceHostRoot,
    String? agentHomeDir,
    String? personaId,
    ExecutionRoots? executionRoots,
    SessionRunPhase? runPhaseOverride,
    String? sessionId,
    String? sessionUuid,
    String? startupModel,
    String? startupFallbackModel,
    String? startupReasoningEffort,
    String? systemInstruction,
    ApprovalHandler? approvalHandler,
    List<SyscallHook> hooks = const <SyscallHook>[],
    bool enableAntiGitHabitGuard = true,
    Map<LlmProviderId, LlmDriver>? llmDrivers,
    LlmRouter? llmRouter,
    LlmEnvLoader? envLoader,
    SecretRedactor? redactor,
    String? localOllamaBaseUrl,
    String? ollamaCloudBaseUrl,
    String? openRouterBaseUrl,
    String? openAiBaseUrl,
    String? geminiBaseUrl,
    String? nousPortalBaseUrl,
    String? openCodeGoBaseUrl,
    String? openAiCompatBaseUrl,
    Map<String, String> providerBaseUrls = const <String, String>{},
    ModelPolicy? modelPolicy,
    ExecPolicyConfig? execPolicy,
    void Function(String message)? onExecPolicyWarning,
    String keepAlive = '15m',
    Duration requestTimeout = const Duration(seconds: 120),
    IoCapConfig ioCapConfig = const IoCapConfig(),
    ResourceQuota quota = ResourceQuota.stage1Default,
    int maxStepsPerTurn = 64,
    int Function()? maxStepsPerTurnProvider,
    String jjExecutable = 'jj',
    CanonicalIrProjector projector = const CanonicalIrProjector(),
    List<SyscallDefinition> extraSyscalls = const <SyscallDefinition>[],
    List<SyscallToolSchema> extraToolSchemas = const <SyscallToolSchema>[],
    LlmStreamObserver? onLlmStreamEvent,
    LlmPidStreamObserver? onProcessLlmStreamEvent,
    LlmRetryObserver? onLlmRetry,
    ContextWindowSource? contextWindowSource,
    ContextWindowConfig contextWindowConfig = const ContextWindowConfig(),
    PagerWatermarkConfig pagerWatermarkConfig = const PagerWatermarkConfig(),
    PageFreshnessChecker? pageFreshnessChecker,
    PagingReportObserver? onPagingReport,
    bool enableStage2Multiprocess = false,
    bool enableStage3Team = false,
    int? maxContextTokens,
    DirtySwapBackend? dirtySwapBackend,
    OllamaMetadataClient? ollamaMetadataClient,
    LlmRetryPolicy llmRetryPolicy = const LlmRetryPolicy(),
    MediaBlobStore? mediaBlobStore,
    ModelCatalogService? modelCatalogService,
    VisionCapabilityResolver? visionCapabilityResolver,
    String? fallbackConfigDir,
    List<McpServerSpec> mcpServers = const <McpServerSpec>[],
    ChildWorkerBackend? childWorkerBackend,
    QuotaLedger? quotaLedger,
    CapabilityTable? leadCspace,
    int? maxActiveProcesses,
    List<String> skillsDirs = const <String>[],
    String? skillsDirEnv,
    List<LlmHook> llmHooks = const <LlmHook>[],
    List<TxHook> txHooks = const <TxHook>[],
    List<SyscallHook> serviceSyscallHooks = const <SyscallHook>[],
    List<TxHook> serviceTxHooks = const <TxHook>[],
    List<LlmHook> serviceLlmHooks = const <LlmHook>[],
    WebSearchBackend? webSearchBackend,
    JjRepositoryLockRegistry? repoLockRegistry,
    ProviderExecutionQueue? providerExecutionQueue,
    DateTime Function()? clock,
    Duration contextReloadIdleThreshold = const Duration(minutes: 15),
    bool enableStructuredStopSyscalls = false,
    ExecutionPriority executionPriority = ExecutionPriority.normal,
    bool isConsultSession = false,
    bool isGroupChatSession = false,
    String? Function()? sessionContextIdProvider,
    PersonaConsultBudget? consultBudget,
    void Function(TeamEvent event)? onTeamEvent,
    SystemEventBus? eventBus,
    String? jjWorkspaceName,
    String? jjWorkspaceRoot,
    JjTxContext? initialJjTxContext,
    @visibleForTesting WebFetchTransport? webFetchTransport,
    List<CapabilityEntry> extraServiceCapabilities =
        const <CapabilityEntry>[],
    List<SyscallCatalogEntry> extensionCatalogEntries =
        const <SyscallCatalogEntry>[],
    List<String> extraBotHomeReadOnlySubpaths = const <String>[],
    List<String> extraBotHomeWritableExceptionSubpaths = const <String>[],
    List<String> extraStage3ToolBullets = const <String>[],
    String? customPostWorkerHint,
    List<String> extraGroupChatActionHints = const <String>[],
    List<List<SyscallDefinition> Function(KernelBootstrap bootstrap)>
        runtimeSyscallBuilders =
        const <List<SyscallDefinition> Function(KernelBootstrap)>[],
    CustomWorkingCopySyncHandler? customWorkingCopySyncForPcb,
    ServiceRegistry? serviceRegistry,
    Set<String> appliedServiceIds = const <String>{},
  })  : workspaceRoots = WorkspaceRootsConfig(
          workspaceHostRoot: workspaceHostRoot,
          agentHomeDir: agentHomeDir,
          personaId: personaId,
          executionRoots: executionRoots,
          runPhaseOverride: runPhaseOverride,
          sessionId: sessionId,
          sessionUuid: sessionUuid,
          jjWorkspaceName: jjWorkspaceName,
          jjWorkspaceRoot: jjWorkspaceRoot,
          initialJjTxContext: initialJjTxContext,
          jjExecutable: jjExecutable,
        ),
        modelRuntime = ModelRuntimeConfig(
          startupModel: startupModel,
          startupFallbackModel: startupFallbackModel,
          startupReasoningEffort: startupReasoningEffort,
          localOllamaBaseUrl: localOllamaBaseUrl,
          ollamaCloudBaseUrl: ollamaCloudBaseUrl,
          openRouterBaseUrl: openRouterBaseUrl,
          openAiBaseUrl: openAiBaseUrl,
          geminiBaseUrl: geminiBaseUrl,
          nousPortalBaseUrl: nousPortalBaseUrl,
          openCodeGoBaseUrl: openCodeGoBaseUrl,
          openAiCompatBaseUrl: openAiCompatBaseUrl,
          providerBaseUrls: providerBaseUrls,
          keepAlive: keepAlive,
          requestTimeout: requestTimeout,
          maxContextTokens: maxContextTokens,
          modelPolicy: modelPolicy,
          llmDrivers: llmDrivers,
          llmRouter: llmRouter,
          envLoader: envLoader,
          redactor: redactor,
          projector: projector,
          contextWindowSource: contextWindowSource,
          contextWindowConfig: contextWindowConfig,
          pagerWatermarkConfig: pagerWatermarkConfig,
          pageFreshnessChecker: pageFreshnessChecker,
          dirtySwapBackend: dirtySwapBackend,
          ollamaMetadataClient: ollamaMetadataClient,
          llmRetryPolicy: llmRetryPolicy,
          mediaBlobStore: mediaBlobStore,
          modelCatalogService: modelCatalogService,
          visionCapabilityResolver: visionCapabilityResolver,
          fallbackConfigDir: fallbackConfigDir,
        ),
        quotaAndSteps = QuotaAndStepConfig(
          enableStage2Multiprocess: enableStage2Multiprocess,
          enableStage3Team: enableStage3Team,
          quota: quota,
          quotaLedger: quotaLedger,
          maxStepsPerTurn: maxStepsPerTurn,
          maxStepsPerTurnProvider: maxStepsPerTurnProvider,
          maxActiveProcesses: maxActiveProcesses,
          ioCapConfig: ioCapConfig,
          contextReloadIdleThreshold: contextReloadIdleThreshold,
          executionPriority: executionPriority,
          consultBudget: consultBudget,
        ),
        mcpAndSkills = McpAndSkillsConfig(
          skillsDirs: skillsDirs,
          skillsDirEnv: skillsDirEnv,
          mcpServers: mcpServers,
          execPolicy: execPolicy,
          onExecPolicyWarning: onExecPolicyWarning,
          systemInstruction: systemInstruction,
          enableAntiGitHabitGuard: enableAntiGitHabitGuard,
          leadCspace: leadCspace,
          extraSyscalls: extraSyscalls,
          extraToolSchemas: extraToolSchemas,
          extraServiceCapabilities: extraServiceCapabilities,
          extensionCatalogEntries: extensionCatalogEntries,
          extraBotHomeReadOnlySubpaths: extraBotHomeReadOnlySubpaths,
          extraBotHomeWritableExceptionSubpaths:
              extraBotHomeWritableExceptionSubpaths,
          extraStage3ToolBullets: extraStage3ToolBullets,
          customPostWorkerHint: customPostWorkerHint,
          extraGroupChatActionHints: extraGroupChatActionHints,
          serviceRegistry: serviceRegistry,
          appliedServiceIds: appliedServiceIds,
        ),
        collaborators = RuntimeCollaboratorsConfig(
          repoLockRegistry: repoLockRegistry,
          providerExecutionQueue: providerExecutionQueue,
          childWorkerBackend: childWorkerBackend,
          hooks: hooks,
          llmHooks: llmHooks,
          txHooks: txHooks,
          serviceSyscallHooks: serviceSyscallHooks,
          serviceTxHooks: serviceTxHooks,
          serviceLlmHooks: serviceLlmHooks,
          approvalHandler: approvalHandler,
          webSearchBackend: webSearchBackend,
          // ignore: invalid_use_of_visible_for_testing_member
          webFetchTransport: webFetchTransport,
          enableStructuredStopSyscalls: enableStructuredStopSyscalls,
          isConsultSession: isConsultSession,
          isGroupChatSession: isGroupChatSession,
          sessionContextIdProvider: sessionContextIdProvider,
          onLlmStreamEvent: onLlmStreamEvent,
          onProcessLlmStreamEvent: onProcessLlmStreamEvent,
          onLlmRetry: onLlmRetry,
          onPagingReport: onPagingReport,
          onTeamEvent: onTeamEvent,
          eventBus: eventBus,
          clock: clock,
          runtimeSyscallBuilders: runtimeSyscallBuilders,
          customWorkingCopySyncForPcb: customWorkingCopySyncForPcb,
        );

  /// Constructs a [KernelBootstrapConfig] directly from its 5 concern-oriented sub-configs ([D-1303]).
  const KernelBootstrapConfig.fromSections({
    required this.workspaceRoots,
    this.modelRuntime = const ModelRuntimeConfig(),
    this.quotaAndSteps = const QuotaAndStepConfig(),
    this.mcpAndSkills = const McpAndSkillsConfig(),
    this.collaborators = const RuntimeCollaboratorsConfig(),
  });

  final WorkspaceRootsConfig workspaceRoots;
  final ModelRuntimeConfig modelRuntime;
  final QuotaAndStepConfig quotaAndSteps;
  final McpAndSkillsConfig mcpAndSkills;
  final RuntimeCollaboratorsConfig collaborators;

  // --- WorkspaceRootsConfig compatibility getters ---
  String get workspaceHostRoot => workspaceRoots.workspaceHostRoot;
  String? get agentHomeDir => workspaceRoots.agentHomeDir;
  String? get personaId => workspaceRoots.personaId;
  ExecutionRoots? get executionRoots => workspaceRoots.executionRoots;
  SessionRunPhase? get runPhaseOverride => workspaceRoots.runPhaseOverride;
  String? get sessionId => workspaceRoots.sessionId;
  String? get sessionUuid => workspaceRoots.sessionUuid;
  String? get jjWorkspaceName => workspaceRoots.jjWorkspaceName;
  String? get jjWorkspaceRoot => workspaceRoots.jjWorkspaceRoot;
  JjTxContext? get initialJjTxContext => workspaceRoots.initialJjTxContext;
  String get jjExecutable => workspaceRoots.jjExecutable;

  // --- ModelRuntimeConfig compatibility getters ---
  String? get startupModel => modelRuntime.startupModel;
  String? get startupFallbackModel => modelRuntime.startupFallbackModel;
  String? get startupReasoningEffort => modelRuntime.startupReasoningEffort;
  String? get localOllamaBaseUrl => modelRuntime.localOllamaBaseUrl;
  String? get ollamaCloudBaseUrl => modelRuntime.ollamaCloudBaseUrl;
  String? get openRouterBaseUrl => modelRuntime.openRouterBaseUrl;
  String? get openAiBaseUrl => modelRuntime.openAiBaseUrl;
  String? get geminiBaseUrl => modelRuntime.geminiBaseUrl;
  String? get nousPortalBaseUrl => modelRuntime.nousPortalBaseUrl;
  String? get openCodeGoBaseUrl => modelRuntime.openCodeGoBaseUrl;
  String? get openAiCompatBaseUrl => modelRuntime.openAiCompatBaseUrl;
  Map<String, String> get providerBaseUrls => modelRuntime.providerBaseUrls;
  String get keepAlive => modelRuntime.keepAlive;
  Duration get requestTimeout => modelRuntime.requestTimeout;
  int? get maxContextTokens => modelRuntime.maxContextTokens;
  ModelPolicy? get modelPolicy => modelRuntime.modelPolicy;
  Map<LlmProviderId, LlmDriver>? get llmDrivers => modelRuntime.llmDrivers;
  LlmRouter? get llmRouter => modelRuntime.llmRouter;
  LlmEnvLoader? get envLoader => modelRuntime.envLoader;
  SecretRedactor? get redactor => modelRuntime.redactor;
  CanonicalIrProjector get projector => modelRuntime.projector;
  ContextWindowSource? get contextWindowSource =>
      modelRuntime.contextWindowSource;
  ContextWindowConfig get contextWindowConfig =>
      modelRuntime.contextWindowConfig;
  PagerWatermarkConfig get pagerWatermarkConfig =>
      modelRuntime.pagerWatermarkConfig;
  PageFreshnessChecker? get pageFreshnessChecker =>
      modelRuntime.pageFreshnessChecker;
  DirtySwapBackend? get dirtySwapBackend => modelRuntime.dirtySwapBackend;
  OllamaMetadataClient? get ollamaMetadataClient =>
      modelRuntime.ollamaMetadataClient;
  LlmRetryPolicy get llmRetryPolicy => modelRuntime.llmRetryPolicy;
  MediaBlobStore? get mediaBlobStore => modelRuntime.mediaBlobStore;
  ModelCatalogService? get modelCatalogService =>
      modelRuntime.modelCatalogService;
  VisionCapabilityResolver? get visionCapabilityResolver =>
      modelRuntime.visionCapabilityResolver;
  String? get fallbackConfigDir => modelRuntime.fallbackConfigDir;

  // --- QuotaAndStepConfig compatibility getters ---
  bool get enableStage2Multiprocess => quotaAndSteps.enableStage2Multiprocess;
  bool get enableStage3Team => quotaAndSteps.enableStage3Team;
  ResourceQuota get quota => quotaAndSteps.quota;
  QuotaLedger? get quotaLedger => quotaAndSteps.quotaLedger;
  int get maxStepsPerTurn => quotaAndSteps.maxStepsPerTurn;
  int Function()? get maxStepsPerTurnProvider =>
      quotaAndSteps.maxStepsPerTurnProvider;
  int? get maxActiveProcesses => quotaAndSteps.maxActiveProcesses;
  IoCapConfig get ioCapConfig => quotaAndSteps.ioCapConfig;
  Duration get contextReloadIdleThreshold =>
      quotaAndSteps.contextReloadIdleThreshold;
  ExecutionPriority get executionPriority => quotaAndSteps.executionPriority;
  PersonaConsultBudget? get consultBudget => quotaAndSteps.consultBudget;

  // --- McpAndSkillsConfig compatibility getters ---
  List<String> get skillsDirs => mcpAndSkills.skillsDirs;
  String? get skillsDirEnv => mcpAndSkills.skillsDirEnv;
  List<McpServerSpec> get mcpServers => mcpAndSkills.mcpServers;
  ExecPolicyConfig? get execPolicy => mcpAndSkills.execPolicy;
  void Function(String message)? get onExecPolicyWarning =>
      mcpAndSkills.onExecPolicyWarning;
  String? get systemInstruction => mcpAndSkills.systemInstruction;
  bool get enableAntiGitHabitGuard => mcpAndSkills.enableAntiGitHabitGuard;
  CapabilityTable? get leadCspace => mcpAndSkills.leadCspace;
  List<SyscallDefinition> get extraSyscalls => mcpAndSkills.extraSyscalls;
  List<SyscallToolSchema> get extraToolSchemas => mcpAndSkills.extraToolSchemas;
  List<CapabilityEntry> get extraServiceCapabilities =>
      mcpAndSkills.extraServiceCapabilities;
  List<SyscallCatalogEntry> get extensionCatalogEntries =>
      mcpAndSkills.extensionCatalogEntries;
  List<String> get extraBotHomeReadOnlySubpaths =>
      mcpAndSkills.extraBotHomeReadOnlySubpaths;
  List<String> get extraBotHomeWritableExceptionSubpaths =>
      mcpAndSkills.extraBotHomeWritableExceptionSubpaths;
  List<String> get extraStage3ToolBullets =>
      mcpAndSkills.extraStage3ToolBullets;
  String? get customPostWorkerHint => mcpAndSkills.customPostWorkerHint;
  List<String> get extraGroupChatActionHints =>
      mcpAndSkills.extraGroupChatActionHints;
  ServiceRegistry? get serviceRegistry => mcpAndSkills.serviceRegistry;
  Set<String> get appliedServiceIds => mcpAndSkills.appliedServiceIds;

  // --- RuntimeCollaboratorsConfig compatibility getters ---
  JjRepositoryLockRegistry? get repoLockRegistry =>
      collaborators.repoLockRegistry;
  ProviderExecutionQueue? get providerExecutionQueue =>
      collaborators.providerExecutionQueue;
  ChildWorkerBackend? get childWorkerBackend =>
      collaborators.childWorkerBackend;
  List<SyscallHook> get hooks => collaborators.hooks;
  List<LlmHook> get llmHooks => collaborators.llmHooks;
  List<TxHook> get txHooks => collaborators.txHooks;
  List<SyscallHook> get serviceSyscallHooks =>
      collaborators.serviceSyscallHooks;
  List<TxHook> get serviceTxHooks => collaborators.serviceTxHooks;
  List<LlmHook> get serviceLlmHooks => collaborators.serviceLlmHooks;
  ApprovalHandler? get approvalHandler => collaborators.approvalHandler;
  WebSearchBackend? get webSearchBackend => collaborators.webSearchBackend;
  @visibleForTesting
  WebFetchTransport? get webFetchTransport => collaborators.webFetchTransport;
  bool get enableStructuredStopSyscalls =>
      collaborators.enableStructuredStopSyscalls;
  bool get isConsultSession => collaborators.isConsultSession;
  bool get isGroupChatSession => collaborators.isGroupChatSession;
  String? Function()? get sessionContextIdProvider =>
      collaborators.sessionContextIdProvider;
  LlmStreamObserver? get onLlmStreamEvent => collaborators.onLlmStreamEvent;
  LlmPidStreamObserver? get onProcessLlmStreamEvent =>
      collaborators.onProcessLlmStreamEvent;
  LlmRetryObserver? get onLlmRetry => collaborators.onLlmRetry;
  PagingReportObserver? get onPagingReport => collaborators.onPagingReport;
  void Function(TeamEvent event)? get onTeamEvent => collaborators.onTeamEvent;
  SystemEventBus? get eventBus => collaborators.eventBus;
  DateTime Function()? get clock => collaborators.clock;
  List<List<SyscallDefinition> Function(KernelBootstrap bootstrap)>
      get runtimeSyscallBuilders => collaborators.runtimeSyscallBuilders;
  CustomWorkingCopySyncHandler? get customWorkingCopySyncForPcb =>
      collaborators.customWorkingCopySyncForPcb;

  /// Returns a copy of this config preserving ALL fields unless explicitly overridden ([D-1303]).
  KernelBootstrapConfig copyWith({
    // Optional whole-section overrides
    WorkspaceRootsConfig? workspaceRoots,
    ModelRuntimeConfig? modelRuntime,
    QuotaAndStepConfig? quotaAndSteps,
    McpAndSkillsConfig? mcpAndSkills,
    RuntimeCollaboratorsConfig? collaborators,
    // WorkspaceRootsConfig fields
    String? workspaceHostRoot,
    String? agentHomeDir,
    String? personaId,
    ExecutionRoots? executionRoots,
    SessionRunPhase? runPhaseOverride,
    String? sessionId,
    String? sessionUuid,
    String? jjWorkspaceName,
    String? jjWorkspaceRoot,
    JjTxContext? initialJjTxContext,
    String? jjExecutable,
    // ModelRuntimeConfig fields
    String? startupModel,
    String? startupFallbackModel,
    String? startupReasoningEffort,
    String? localOllamaBaseUrl,
    String? ollamaCloudBaseUrl,
    String? openRouterBaseUrl,
    String? openAiBaseUrl,
    String? geminiBaseUrl,
    String? nousPortalBaseUrl,
    String? openCodeGoBaseUrl,
    String? openAiCompatBaseUrl,
    Map<String, String>? providerBaseUrls,
    String? keepAlive,
    Duration? requestTimeout,
    int? maxContextTokens,
    ModelPolicy? modelPolicy,
    Map<LlmProviderId, LlmDriver>? llmDrivers,
    LlmRouter? llmRouter,
    LlmEnvLoader? envLoader,
    SecretRedactor? redactor,
    CanonicalIrProjector? projector,
    ContextWindowSource? contextWindowSource,
    ContextWindowConfig? contextWindowConfig,
    PagerWatermarkConfig? pagerWatermarkConfig,
    PageFreshnessChecker? pageFreshnessChecker,
    DirtySwapBackend? dirtySwapBackend,
    OllamaMetadataClient? ollamaMetadataClient,
    LlmRetryPolicy? llmRetryPolicy,
    MediaBlobStore? mediaBlobStore,
    ModelCatalogService? modelCatalogService,
    VisionCapabilityResolver? visionCapabilityResolver,
    String? fallbackConfigDir,
    // QuotaAndStepConfig fields
    bool? enableStage2Multiprocess,
    bool? enableStage3Team,
    ResourceQuota? quota,
    QuotaLedger? quotaLedger,
    int? maxStepsPerTurn,
    int Function()? maxStepsPerTurnProvider,
    int? maxActiveProcesses,
    IoCapConfig? ioCapConfig,
    Duration? contextReloadIdleThreshold,
    ExecutionPriority? executionPriority,
    PersonaConsultBudget? consultBudget,
    // McpAndSkillsConfig fields
    List<String>? skillsDirs,
    String? skillsDirEnv,
    List<McpServerSpec>? mcpServers,
    ExecPolicyConfig? execPolicy,
    void Function(String message)? onExecPolicyWarning,
    String? systemInstruction,
    bool? enableAntiGitHabitGuard,
    CapabilityTable? leadCspace,
    List<SyscallDefinition>? extraSyscalls,
    List<SyscallToolSchema>? extraToolSchemas,
    List<CapabilityEntry>? extraServiceCapabilities,
    List<SyscallCatalogEntry>? extensionCatalogEntries,
    List<String>? extraBotHomeReadOnlySubpaths,
    List<String>? extraBotHomeWritableExceptionSubpaths,
    List<String>? extraStage3ToolBullets,
    String? customPostWorkerHint,
    bool clearCustomPostWorkerHint = false,
    List<String>? extraGroupChatActionHints,
    ServiceRegistry? serviceRegistry,
    bool clearServiceRegistry = false,
    Set<String>? appliedServiceIds,
    // RuntimeCollaboratorsConfig fields
    JjRepositoryLockRegistry? repoLockRegistry,
    ProviderExecutionQueue? providerExecutionQueue,
    ChildWorkerBackend? childWorkerBackend,
    List<SyscallHook>? hooks,
    List<LlmHook>? llmHooks,
    List<TxHook>? txHooks,
    List<SyscallHook>? serviceSyscallHooks,
    List<TxHook>? serviceTxHooks,
    List<LlmHook>? serviceLlmHooks,
    ApprovalHandler? approvalHandler,
    WebSearchBackend? webSearchBackend,
    @visibleForTesting WebFetchTransport? webFetchTransport,
    bool? enableStructuredStopSyscalls,
    bool? isConsultSession,
    bool? isGroupChatSession,
    String? Function()? sessionContextIdProvider,
    LlmStreamObserver? onLlmStreamEvent,
    LlmPidStreamObserver? onProcessLlmStreamEvent,
    LlmRetryObserver? onLlmRetry,
    PagingReportObserver? onPagingReport,
    void Function(TeamEvent event)? onTeamEvent,
    bool clearOnTeamEvent = false,
    SystemEventBus? eventBus,
    bool clearEventBus = false,
    DateTime Function()? clock,
    List<List<SyscallDefinition> Function(KernelBootstrap bootstrap)>?
        runtimeSyscallBuilders,
    CustomWorkingCopySyncHandler? customWorkingCopySyncForPcb,
    bool clearCustomWorkingCopySyncForPcb = false,
  }) {
    final baseRoots = workspaceRoots ?? this.workspaceRoots;
    final baseModel = modelRuntime ?? this.modelRuntime;
    final baseQuota = quotaAndSteps ?? this.quotaAndSteps;
    final baseMcpSkills = mcpAndSkills ?? this.mcpAndSkills;
    final baseCollab = collaborators ?? this.collaborators;

    return KernelBootstrapConfig.fromSections(
      workspaceRoots: baseRoots.copyWith(
        workspaceHostRoot: workspaceHostRoot,
        agentHomeDir: agentHomeDir,
        personaId: personaId,
        executionRoots: executionRoots,
        runPhaseOverride: runPhaseOverride,
        sessionId: sessionId,
        sessionUuid: sessionUuid,
        jjWorkspaceName: jjWorkspaceName,
        jjWorkspaceRoot: jjWorkspaceRoot,
        initialJjTxContext: initialJjTxContext,
        jjExecutable: jjExecutable,
      ),
      modelRuntime: baseModel.copyWith(
        startupModel: startupModel,
        startupFallbackModel: startupFallbackModel,
        startupReasoningEffort: startupReasoningEffort,
        localOllamaBaseUrl: localOllamaBaseUrl,
        ollamaCloudBaseUrl: ollamaCloudBaseUrl,
        openRouterBaseUrl: openRouterBaseUrl,
        openAiBaseUrl: openAiBaseUrl,
        geminiBaseUrl: geminiBaseUrl,
        nousPortalBaseUrl: nousPortalBaseUrl,
        openCodeGoBaseUrl: openCodeGoBaseUrl,
        openAiCompatBaseUrl: openAiCompatBaseUrl,
        providerBaseUrls: providerBaseUrls,
        keepAlive: keepAlive,
        requestTimeout: requestTimeout,
        maxContextTokens: maxContextTokens,
        modelPolicy: modelPolicy,
        llmDrivers: llmDrivers,
        llmRouter: llmRouter,
        envLoader: envLoader,
        redactor: redactor,
        projector: projector,
        contextWindowSource: contextWindowSource,
        contextWindowConfig: contextWindowConfig,
        pagerWatermarkConfig: pagerWatermarkConfig,
        pageFreshnessChecker: pageFreshnessChecker,
        dirtySwapBackend: dirtySwapBackend,
        ollamaMetadataClient: ollamaMetadataClient,
        llmRetryPolicy: llmRetryPolicy,
        mediaBlobStore: mediaBlobStore,
        modelCatalogService: modelCatalogService,
        visionCapabilityResolver: visionCapabilityResolver,
        fallbackConfigDir: fallbackConfigDir,
      ),
      quotaAndSteps: baseQuota.copyWith(
        enableStage2Multiprocess: enableStage2Multiprocess,
        enableStage3Team: enableStage3Team,
        quota: quota,
        quotaLedger: quotaLedger,
        maxStepsPerTurn: maxStepsPerTurn,
        maxStepsPerTurnProvider: maxStepsPerTurnProvider,
        maxActiveProcesses: maxActiveProcesses,
        ioCapConfig: ioCapConfig,
        contextReloadIdleThreshold: contextReloadIdleThreshold,
        executionPriority: executionPriority,
        consultBudget: consultBudget,
      ),
      mcpAndSkills: baseMcpSkills.copyWith(
        skillsDirs: skillsDirs,
        skillsDirEnv: skillsDirEnv,
        mcpServers: mcpServers,
        execPolicy: execPolicy,
        onExecPolicyWarning: onExecPolicyWarning,
        systemInstruction: systemInstruction,
        enableAntiGitHabitGuard: enableAntiGitHabitGuard,
        leadCspace: leadCspace,
        extraSyscalls: extraSyscalls,
        extraToolSchemas: extraToolSchemas,
        extraServiceCapabilities: extraServiceCapabilities,
        extensionCatalogEntries: extensionCatalogEntries,
        extraBotHomeReadOnlySubpaths: extraBotHomeReadOnlySubpaths,
        extraBotHomeWritableExceptionSubpaths:
            extraBotHomeWritableExceptionSubpaths,
        extraStage3ToolBullets: extraStage3ToolBullets,
        customPostWorkerHint: customPostWorkerHint,
        clearCustomPostWorkerHint: clearCustomPostWorkerHint,
        extraGroupChatActionHints: extraGroupChatActionHints,
        serviceRegistry: serviceRegistry,
        clearServiceRegistry: clearServiceRegistry,
        appliedServiceIds: appliedServiceIds,
      ),
      collaborators: baseCollab.copyWith(
        repoLockRegistry: repoLockRegistry,
        providerExecutionQueue: providerExecutionQueue,
        childWorkerBackend: childWorkerBackend,
        hooks: hooks,
        llmHooks: llmHooks,
        txHooks: txHooks,
        serviceSyscallHooks: serviceSyscallHooks,
        serviceTxHooks: serviceTxHooks,
        serviceLlmHooks: serviceLlmHooks,
        approvalHandler: approvalHandler,
        webSearchBackend: webSearchBackend,
        webFetchTransport: webFetchTransport,
        enableStructuredStopSyscalls: enableStructuredStopSyscalls,
        isConsultSession: isConsultSession,
        isGroupChatSession: isGroupChatSession,
        sessionContextIdProvider: sessionContextIdProvider,
        onLlmStreamEvent: onLlmStreamEvent,
        onProcessLlmStreamEvent: onProcessLlmStreamEvent,
        onLlmRetry: onLlmRetry,
        onPagingReport: onPagingReport,
        onTeamEvent: onTeamEvent,
        clearOnTeamEvent: clearOnTeamEvent,
        eventBus: eventBus,
        clearEventBus: clearEventBus,
        clock: clock,
        runtimeSyscallBuilders: runtimeSyscallBuilders,
        customWorkingCopySyncForPcb: customWorkingCopySyncForPcb,
        clearCustomWorkingCopySyncForPcb: clearCustomWorkingCopySyncForPcb,
      ),
    );
  }

  static const Object _unset = Object();

  /// Derives a child / specialized [KernelBootstrapConfig] from this parent config
  /// by inheriting `modelRuntime` (all 7 provider URLs, router, envLoader, redactor,
  /// modelPolicy, catalog/vision/window resolvers, timeouts) and daemon-shared
  /// infrastructure (`repoLockRegistry`, `providerExecutionQueue`, `jjExecutable`,
  /// `clock`, `skillsDirs`, `skillsDirEnv`, `execPolicy`), while resetting
  /// parent-session-specific mutable state (`sessionId`, `sessionUuid`, `jjWorkspace*`,
  /// `initialJjTxContext`, `hooks`, `llmHooks`, `txHooks`, stream/paging observers)
  /// to clean defaults ([D-1917]).
  ///
  /// When [kind] is [DerivedSessionKind.personaConsult], automatically enforces:
  /// - `startupReasoningEffort` cleared to `null` (consulted persona's own preference wins; [D-1007])
  /// - `enableStage2Multiprocess: false`, `enableStage3Team: false`
  /// - `enableStructuredStopSyscalls: false`, `isConsultSession: true`, `isGroupChatSession: false`
  /// - `executionPriority: ExecutionPriority.high`
  KernelBootstrapConfig deriveChildSession({
    required DerivedSessionKind kind,
    String? workspaceHostRoot,
    String? agentHomeDir,
    Object? personaId = _unset,
    ExecutionRoots? executionRoots,
    SessionRunPhase? runPhaseOverride,
    String? sessionId,
    String? sessionUuid,
    String? jjWorkspaceName,
    String? jjWorkspaceRoot,
    JjTxContext? initialJjTxContext,
    bool clearStartupReasoningEffort = false,
    ResourceQuota? quota,
    int? maxStepsPerTurn,
    int Function()? maxStepsPerTurnProvider,
    ExecutionPriority? executionPriority,
    CapabilityTable? leadCspace,
    String? systemInstruction,
    List<SyscallDefinition>? extraSyscalls,
    List<SyscallToolSchema>? extraToolSchemas,
    List<SyscallHook>? hooks,
    ApprovalHandler? approvalHandler,
    String? Function()? sessionContextIdProvider,
    bool? isGroupChatSession,
  }) {
    final isConsult = kind == DerivedSessionKind.personaConsult;
    final isRetro = kind == DerivedSessionKind.retrospective;
    final isRehydrated = kind == DerivedSessionKind.rehydratedActor;
    final isIsolatedStage1 = isConsult || isRetro;
    // Service-contribution inheritance matrix ([D-2007], §5.1(3)): autonomous
    // task execution and rehydrated actors inherit service contributions;
    // personaConsult and retrospective are isolated (except read-only Bot Home subpaths).
    final inheritsServiceContributions = isIsolatedStage1 ? false : true;

    final String? effectivePersonaId = identical(personaId, _unset)
        ? workspaceRoots.personaId
        : personaId as String?;

    final derivedWorkspaceRoots = WorkspaceRootsConfig(
      workspaceHostRoot: workspaceHostRoot ?? workspaceRoots.workspaceHostRoot,
      agentHomeDir: agentHomeDir ?? workspaceRoots.agentHomeDir,
      personaId: effectivePersonaId,
      executionRoots: executionRoots,
      runPhaseOverride: runPhaseOverride ??
          (isRetro ? SessionRunPhase.retrospective : null),
      sessionId: sessionId,
      sessionUuid: sessionUuid,
      jjWorkspaceName: jjWorkspaceName,
      jjWorkspaceRoot: jjWorkspaceRoot,
      initialJjTxContext: initialJjTxContext,
      jjExecutable: workspaceRoots.jjExecutable,
    );

    final derivedModelRuntime = modelRuntime.copyWith(
      clearStartupReasoningEffort: clearStartupReasoningEffort || isConsult,
    );

    final bool effectiveStage2 =
        isIsolatedStage1 ? false : quotaAndSteps.enableStage2Multiprocess;
    final bool effectiveStage3 =
        isIsolatedStage1 ? false : quotaAndSteps.enableStage3Team;
    final ExecutionPriority effectivePriority = isConsult
        ? ExecutionPriority.high
        : (executionPriority ??
            (isRetro
                ? ExecutionPriority.low
                : (kind == DerivedSessionKind.autonomousTaskExecution
                    ? ExecutionPriority.normal
                    : quotaAndSteps.executionPriority)));
    final int Function()? effectiveMaxStepsProvider =
        maxStepsPerTurnProvider ??
            (isIsolatedStage1 || maxStepsPerTurn != null
                ? null
                : quotaAndSteps.maxStepsPerTurnProvider);

    final derivedQuotaAndSteps = QuotaAndStepConfig(
      enableStage2Multiprocess: effectiveStage2,
      enableStage3Team: effectiveStage3,
      quota: quota ?? quotaAndSteps.quota,
      quotaLedger: null,
      maxStepsPerTurn: maxStepsPerTurn ?? quotaAndSteps.maxStepsPerTurn,
      maxStepsPerTurnProvider: effectiveMaxStepsProvider,
      maxActiveProcesses: quotaAndSteps.maxActiveProcesses,
      ioCapConfig: quotaAndSteps.ioCapConfig,
      contextReloadIdleThreshold: quotaAndSteps.contextReloadIdleThreshold,
      executionPriority: effectivePriority,
      consultBudget: quotaAndSteps.consultBudget,
    );

    final derivedMcpAndSkills = McpAndSkillsConfig(
      skillsDirs: mcpAndSkills.skillsDirs,
      skillsDirEnv: mcpAndSkills.skillsDirEnv,
      mcpServers:
          isIsolatedStage1 ? const <McpServerSpec>[] : mcpAndSkills.mcpServers,
      execPolicy: mcpAndSkills.execPolicy,
      onExecPolicyWarning: mcpAndSkills.onExecPolicyWarning,
      systemInstruction:
          systemInstruction ?? (isRehydrated ? mcpAndSkills.systemInstruction : null),
      enableAntiGitHabitGuard: mcpAndSkills.enableAntiGitHabitGuard,
      leadCspace: leadCspace ?? (isRehydrated ? mcpAndSkills.leadCspace : null),
      extraSyscalls: extraSyscalls ??
          (isRehydrated
              ? mcpAndSkills.extraSyscalls
              : const <SyscallDefinition>[]),
      extraToolSchemas: extraToolSchemas ??
          (isRehydrated
              ? mcpAndSkills.extraToolSchemas
              : const <SyscallToolSchema>[]),
      extraServiceCapabilities: inheritsServiceContributions
          ? mcpAndSkills.extraServiceCapabilities
          : const <CapabilityEntry>[],
      extensionCatalogEntries: inheritsServiceContributions
          ? mcpAndSkills.extensionCatalogEntries
          : const <SyscallCatalogEntry>[],
      extraBotHomeReadOnlySubpaths:
          mcpAndSkills.extraBotHomeReadOnlySubpaths,
      extraBotHomeWritableExceptionSubpaths: inheritsServiceContributions
          ? mcpAndSkills.extraBotHomeWritableExceptionSubpaths
          : const <String>[],
      extraStage3ToolBullets: inheritsServiceContributions
          ? mcpAndSkills.extraStage3ToolBullets
          : const <String>[],
      customPostWorkerHint:
          inheritsServiceContributions ? mcpAndSkills.customPostWorkerHint : null,
      extraGroupChatActionHints: inheritsServiceContributions
          ? mcpAndSkills.extraGroupChatActionHints
          : const <String>[],
      serviceRegistry:
          inheritsServiceContributions ? mcpAndSkills.serviceRegistry : null,
      appliedServiceIds: inheritsServiceContributions
          ? mcpAndSkills.appliedServiceIds
          : const <String>{},
    );

    final derivedCollaborators = RuntimeCollaboratorsConfig(
      repoLockRegistry: collaborators.repoLockRegistry,
      providerExecutionQueue: collaborators.providerExecutionQueue,
      childWorkerBackend:
          isIsolatedStage1 ? null : collaborators.childWorkerBackend,
      hooks: hooks ?? const <SyscallHook>[],
      llmHooks: const <LlmHook>[],
      txHooks: const <TxHook>[],
      serviceSyscallHooks: inheritsServiceContributions
          ? List<SyscallHook>.unmodifiable(collaborators.serviceSyscallHooks)
          : const <SyscallHook>[],
      serviceTxHooks: inheritsServiceContributions
          ? List<TxHook>.unmodifiable(collaborators.serviceTxHooks)
          : const <TxHook>[],
      serviceLlmHooks: inheritsServiceContributions
          ? List<LlmHook>.unmodifiable(collaborators.serviceLlmHooks)
          : const <LlmHook>[],
      approvalHandler: approvalHandler ??
          (isIsolatedStage1 ? null : collaborators.approvalHandler),
      webSearchBackend: collaborators.webSearchBackend,
      // ignore: invalid_use_of_visible_for_testing_member
      webFetchTransport: collaborators.webFetchTransport,
      enableStructuredStopSyscalls:
          isIsolatedStage1 ? false : collaborators.enableStructuredStopSyscalls,
      isConsultSession: isConsult,
      isGroupChatSession: isIsolatedStage1
          ? false
          : (isGroupChatSession ??
              (isRehydrated ? collaborators.isGroupChatSession : false)),
      sessionContextIdProvider: sessionContextIdProvider,
      onLlmStreamEvent: null,
      onProcessLlmStreamEvent: null,
      onLlmRetry: null,
      onPagingReport: null,
      onTeamEvent: collaborators.onTeamEvent,
      eventBus: collaborators.eventBus,
      clock: collaborators.clock,
      runtimeSyscallBuilders: inheritsServiceContributions
          ? collaborators.runtimeSyscallBuilders
          : const <List<SyscallDefinition> Function(KernelBootstrap)>[],
      customWorkingCopySyncForPcb: inheritsServiceContributions
          ? collaborators.customWorkingCopySyncForPcb
          : null,
    );

    return KernelBootstrapConfig.fromSections(
      workspaceRoots: derivedWorkspaceRoots,
      modelRuntime: derivedModelRuntime,
      quotaAndSteps: derivedQuotaAndSteps,
      mcpAndSkills: derivedMcpAndSkills,
      collaborators: derivedCollaborators,
    );
  }
}
