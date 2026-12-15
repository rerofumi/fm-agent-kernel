import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import 'board/board_coordinator.dart';
import 'board/persona_board_syscalls.dart';
import 'board/shared_board_coordinator.dart';
import 'board/shared_board_syscalls.dart';
import 'bootstrap/bootstrap_config.dart';
import 'bootstrap/llm_runtime_factory.dart';
import 'bootstrap/session_context_compiler.dart';
import 'process_runner.dart';
import 'process_syscalls.dart';
import 'prompts/agent_prompts.dart';
import 'skill_usage_tracker_hook.dart';
import 'stacked_task_manager.dart';
import 'structured_stop_syscalls.dart';
import 'sub_agent_worker.dart';
import 'worker/isolate_worker_host.dart';

export 'bootstrap/bootstrap_config.dart';
export 'bootstrap/llm_runtime_factory.dart';
export 'bootstrap/session_context_compiler.dart';

/// Structured exception thrown when [KernelBootstrap.create] fails validation (e.g., invalid roots or persona manifest).
class KernelBootstrapException implements Exception {
  const KernelBootstrapException(this.error);

  final SyscallError error;

  @override
  String toString() =>
      'KernelBootstrapException(${error.code.codeName}: ${error.reason}): ${error.message}';
}

/// Compile-time assembly wiring Stage 1..3 kernel, drivers, hooks, multi-persona context, and [LeadAgent] ([D-001], [D-022], [D-802]..[D-818]).
class KernelBootstrap {
  KernelBootstrap._({
    required this.sessionId,
    required this.executionRoots,
    required SessionRunPhase runPhase,
    required PersonaManifest? personaManifest,
    required CompiledContextSnapshot contextSnapshot,
    required this.redactor,
    required this.envLoader,
    required VfsNamespace namespace,
    required this.processTable,
    required this.pcb,
    required this.capHandle,
    required this.approvalGate,
    required this.ioCapper,
    required this.auditLogger,
    required this.hostFsDriver,
    required this.jjDriver,
    required this.win32JobExecDriver,
    required SkillRegistry skillRegistry,
    required this.skillUsageTracker,
    required this.webSearchBackend,
    required this.webFetchDriver,
    required this.llmRouter,
    required this.ollamaMetadataClient,
    required this.mediaBlobStore,
    required this.visionCapabilityResolver,
    required this.contextWindowSource,
    required this.pageFreshnessChecker,
    required this.contextPager,
    required this.syscallGate,
    required this.modelResolver,
    required this.reasoningEffortResolver,
    required this.leadAgent,
    required this.processRunner,
    required this.quotaLedger,
    required this.modelPolicy,
    required this.modelPolicySourcePath,
    required this.execPolicy,
    required this.clock,
    required this.contextReloadIdleThreshold,
    required int stage,
    required List<String> skillsDirs,
    required String? skillsDirEnv,
    required String? customSystemInstruction,
    required bool rawEnableStructuredStopSyscalls,
    required bool effectiveEnableStructuredStop,
    required List<SyscallToolSchema> extraToolSchemas,
    this.bootstrapCommitDriver,
    this.workerHost,
    this.dirtySwapBackend,
    this.mcpServerManager,
    this.stackedTaskManager,
    this.boardCoordinator,
    this.sharedBoardCoordinator,
    bool isConsultSession = false,
    bool isGroupChatSession = false,
    bool ownsStackedTaskManager = true,
    List<McpServerSpec> initialMcpServers = const <McpServerSpec>[],
    required List<FutureOr<void> Function()> ownedClosers,
  })  : _runPhase = runPhase,
        _personaManifest = personaManifest,
        _contextSnapshot = contextSnapshot,
        _namespace = namespace,
        _skillRegistry = skillRegistry,
        _stage = stage,
        _skillsDirs = List<String>.unmodifiable(skillsDirs),
        _skillsDirEnv = skillsDirEnv,
        _customSystemInstruction = customSystemInstruction,
        _rawEnableStructuredStopSyscalls = rawEnableStructuredStopSyscalls,
        _effectiveEnableStructuredStop = effectiveEnableStructuredStop,
        _isConsultSession = isConsultSession,
        _isGroupChatSession = isGroupChatSession,
        _extraToolSchemas =
            List<SyscallToolSchema>.unmodifiable(extraToolSchemas),
        _ownsStackedTaskManager = ownsStackedTaskManager,
        _initialMcpServers = initialMcpServers,
        _ownedClosers = ownedClosers;

  /// Default immutable Segment 0 instruction for Stage 1 Step 1-1/1-2 execution ([D-007]).
  static const String defaultStep1Instruction =
      AgentPrompts.leadStep1Instruction;

  /// Default immutable Segment 0 instruction for Stage 2 multi-process execution ([D-007], [D-211], [D-218], [D-219]).
  static const String defaultStage2Instruction =
      AgentPrompts.leadStage2Instruction;

  /// Default immutable Segment 0 instruction for Stage 3 team, signal, dirty-swap, MCP, and stacked-task execution ([D-301], [D-311], [D-312], [D-319]).
  static const String defaultStage3Instruction =
      AgentPrompts.leadStage3Instruction;

  final String sessionId;
  final ExecutionRoots executionRoots;
  final SecretRedactor redactor;
  final LlmEnvLoader envLoader;
  final KernelProcessTable processTable;
  final ProcessControlBlock pcb;
  final CapHandle capHandle;
  final ApprovalGate approvalGate;
  final IoPayloadCapper ioCapper;
  final AuditLogger auditLogger;
  final HostFsDriver hostFsDriver;
  final JjDriver jjDriver;
  final Win32JobExecDriver win32JobExecDriver;
  final SkillUsageTrackerHook skillUsageTracker;
  final BootstrapCommitDriver? bootstrapCommitDriver;
  final WebSearchBackend webSearchBackend;
  final WebFetchDriver webFetchDriver;
  final LlmRouter llmRouter;
  final OllamaMetadataClient ollamaMetadataClient;
  final MediaBlobStore mediaBlobStore;
  final VisionCapabilityResolver visionCapabilityResolver;
  final ContextWindowSource contextWindowSource;
  final PageFreshnessChecker pageFreshnessChecker;
  final ContextPager contextPager;
  final SyscallGate syscallGate;
  final ModelResolver modelResolver;
  final ReasoningEffortResolver reasoningEffortResolver;
  final LeadAgent leadAgent;
  final GreenTaskProcessRunner processRunner;
  final QuotaLedger quotaLedger;
  final ModelPolicy modelPolicy;
  final String? modelPolicySourcePath;
  final ExecPolicyConfig execPolicy;
  final DateTime Function() clock;
  final Duration contextReloadIdleThreshold;
  final IsolateWorkerHost? workerHost;
  final DirtySwapBackend? dirtySwapBackend;
  final McpServerManager? mcpServerManager;
  final StackedTaskManager? stackedTaskManager;
  final BoardCoordinator? boardCoordinator;
  final SharedBoardCoordinator? sharedBoardCoordinator;

  final int _stage;
  final List<String> _skillsDirs;
  final String? _skillsDirEnv;
  final String? _customSystemInstruction;
  final bool _rawEnableStructuredStopSyscalls;
  bool _effectiveEnableStructuredStop;
  final bool _isConsultSession;
  final bool _isGroupChatSession;
  final List<SyscallToolSchema> _extraToolSchemas;
  final bool _ownsStackedTaskManager;
  final List<McpServerSpec> _initialMcpServers;
  final List<FutureOr<void> Function()> _ownedClosers;

  /// Whether this bootstrap represents a short-lived read-only `sys_ask_persona` session.
  bool get isConsultSession => _isConsultSession;

  /// Whether this bootstrap represents a group-chat discussion session (`chat:group`; [D-1407]).
  bool get isGroupChatSession => _isGroupChatSession;

  /// Whether `sys_request_input` / `sys_report_blocked` structured stop syscalls are enabled.
  bool get enableStructuredStopSyscalls => _effectiveEnableStructuredStop;

  SessionRunPhase _runPhase;
  PersonaManifest? _personaManifest;
  CompiledContextSnapshot _contextSnapshot;
  VfsNamespace _namespace;
  SkillRegistry _skillRegistry;

  bool _pendingBootstrapTransition = false;
  bool _hasPendingContextUpdates = false;
  bool _truncationNoticeDeliveredForGeneration = false;
  DateTime? _lastTurnEndedAt;
  final List<String> _pendingGrowthNotices = <String>[];

  ContextPagingReport? _lastPagingReport;

  /// Current execution phase (`task`, `bootstrap`, `retrospective`, `memoryConsolidate`).
  SessionRunPhase get runPhase => _runPhase;

  /// Loaded [PersonaManifest] for Mode B / Mode C, or `null` in Mode A.
  PersonaManifest? get personaManifest => _personaManifest;

  /// Active immutable Segment 0 [CompiledContextSnapshot] for the current generation ([D-805]).
  CompiledContextSnapshot get contextSnapshot => _contextSnapshot;

  /// Current Segment 0 snapshot generation counter (starts at `1`; [D-805]).
  int get snapshotGeneration => _contextSnapshot.generation;

  /// Active [VfsNamespace] mounted on the LeadAgent PCB.
  VfsNamespace get namespace => _namespace;

  /// Active [SkillRegistry] mounted under `/skills`.
  SkillRegistry get skillRegistry => _skillRegistry;

  /// Whether a Bootstrap commit completed and Mode B transition is queued for the next turn boundary (`TA-07`).
  bool get hasPendingBootstrapTransition => _pendingBootstrapTransition;

  /// Whether background updates are waiting for `/reload` or idle generation boundary ([D-805]).
  bool get hasPendingContextUpdates => _hasPendingContextUpdates;

  /// Pending `[Growth Notice]` messages queued for the next turn's Segment 2.
  List<String> get pendingGrowthNotices =>
      List<String>.unmodifiable(_pendingGrowthNotices);

  /// Latest [ContextPagingReport] emitted for `pid == 1` (`LeadAgent`), if any.
  ContextPagingReport? get lastPagingReport => _lastPagingReport;

  bool _disposed = false;

  /// Canonical host path mapped to `/workspace`.
  String get workspaceHostRoot => _namespace.workspaceHostRoot!;

  /// Resolved `/api/chat` endpoint for `local-ollama` when an [OllamaDriver] is registered.
  Uri? get localOllamaEndpoint {
    final driver = llmRouter.driverFor(LlmProviderId.localOllama);
    return driver is OllamaDriver ? driver.resolveEndpoint() : null;
  }

  /// Creates and wires a complete Stage 1..3 + Phase 1..3 runtime from [config].
  factory KernelBootstrap.create(KernelBootstrapConfig config) {
    final effectiveSessionId =
        _normalizeNonEmpty(config.sessionId) ?? _generateSessionId();
    final effectiveClock = config.clock ?? DateTime.now;

    final effectiveRedactor = config.redactor ??
        config.envLoader?.redactor ??
        SecretRedactor();
    effectiveRedactor.registerFromEnvironment(Platform.environment);
    for (final mcpSpec in config.mcpServers) {
      for (final envVar in mcpSpec.env) {
        effectiveRedactor.registerSecret(envVar.value);
      }
    }

    // 1. Resolve ExecutionRoots (Mode A / B / C) ([D-802]).
    final ExecutionRoots roots;
    if (config.executionRoots != null) {
      roots = config.executionRoots!;
    } else if (_normalizeNonEmpty(config.agentHomeDir) != null ||
        _normalizeNonEmpty(config.personaId) != null) {
      final rootsRes = ExecutionRootsResolver.resolve(
        cwd: config.workspaceHostRoot,
        agentHomeDir: config.agentHomeDir,
        personaId: config.personaId,
      );
      if (!rootsRes.ok) {
        throw KernelBootstrapException(rootsRes.error!);
      }
      roots = rootsRes.value!;
    } else {
      // Mode A backward compatibility: allow plain non-jj directories used by legacy unit tests.
      roots = ExecutionRoots(
        targetWorkspaceDir: config.workspaceHostRoot,
        isTargetDerivedFromAgentHome: false,
      );
    }

    final normalizedTargetRoot =
        p.normalize(p.absolute(roots.targetWorkspaceDir));

    // 2. Load ExecPolicy & resolve stage / quota flags.
    final ExecPolicyConfig effectiveExecPolicy;
    if (config.execPolicy != null) {
      effectiveExecPolicy = config.execPolicy!;
    } else {
      final execPolicyLoadResult = ExecPolicyConfigLoader(
        sessionCwd: normalizedTargetRoot,
        agentHomeDir: roots.agentHomeDir,
        isTargetDerivedFromAgentHome: roots.isTargetDerivedFromAgentHome,
      ).load();
      final warnSink = config.onExecPolicyWarning ??
          ((String msg) => stderr.writeln('[exec_policy] $msg'));
      for (final warning in execPolicyLoadResult.warnings) {
        warnSink(effectiveRedactor.redactString(warning));
      }
      effectiveExecPolicy = execPolicyLoadResult.config;
    }
    final execRuleSummaries = effectiveExecPolicy.toPromptRuleSummaries();
    final subprocessApprovalProfiles =
        effectiveExecPolicy.subprocessApprovalProfiles;

    final isStage3Team = config.enableStage3Team;
    final isStage2Multiprocess = config.enableStage2Multiprocess ||
        isStage3Team ||
        config.quota.maxChildProcesses > 0;
    final stage = isStage3Team ? 3 : (isStage2Multiprocess ? 2 : 1);
    final effectiveQuota =
        (isStage2Multiprocess && config.quota.maxChildProcesses == 0)
            ? ResourceQuota.stage2Default
            : config.quota;
    final effectiveQuotaLedger = config.quotaLedger ?? QuotaLedger();

    final willHaveMcpManager = config.mcpServerManager != null ||
        isStage3Team ||
        config.mcpServers.isNotEmpty;

    // 3. Compile offline Segment 0, 5-tier skills, VFS ACL, Lead CSpace, and tool schemas ([D-1302]).
    const contextCompiler = SessionContextCompiler();
    final compiledRes = contextCompiler.compile(
      roots: roots,
      stage: stage,
      execPolicy: effectiveExecPolicy,
      runPhaseOverride: config.runPhaseOverride,
      customSystemInstruction: config.systemInstruction,
      skillsDirs: config.skillsDirs,
      skillsDirEnv: config.skillsDirEnv,
      leadCspace: config.leadCspace,
      hasMcpManager: willHaveMcpManager,
      hasStackedTaskManager: config.stackedTaskManager != null,
      enableStructuredStopSyscalls: config.enableStructuredStopSyscalls,
      isConsultSession: config.isConsultSession,
      isGroupChatSession: config.isGroupChatSession,
      extraToolSchemas: config.extraToolSchemas,
      generation: 1,
      onSkillWarning: (msg) => stderr.writeln('[agent_os_skills] $msg'),
    );
    if (!compiledRes.ok) {
      throw KernelBootstrapException(compiledRes.error!);
    }
    final compiled = compiledRes.value!;
    final personaBundle = compiled.personaBundle;
    final initialRunPhase = compiled.runPhase;
    final skillRegistry = compiled.skillRegistry;
    final namespace = compiled.namespace;
    final baseCspace = compiled.cspace;
    final initialSnapshot = compiled.contextSnapshot;
    final pinnedSystem = compiled.pinnedSystemInstruction;
    final enableStructuredStop = compiled.enableStructuredStop;

    // Validate maxContextTokens before allocating network resources ([D-316]).
    if (config.maxContextTokens != null) {
      final tokenErr = ContextPager.validateMaxContextTokens(
        maxContextTokens: config.maxContextTokens,
        systemInstruction: pinnedSystem,
      );
      if (tokenErr != null) {
        throw ArgumentError.value(
          config.maxContextTokens,
          'maxContextTokens',
          '${tokenErr.reason}: ${tokenErr.message}',
        );
      }
    }

    // 4. Unify stateRootDir (Bot Home in Mode B/C, targetWorkspaceDir in Mode A; [D-803] §2.2).
    final stateRootDir =
        roots.isBotMode ? roots.stateRootDir : namespace.workspaceHostRoot!;

    // Ensure `.agent_os/.gitignore` exists before any `jj` command ([D-003], [D-803], [D-1321]).
    ensureAgentOsGitignoreSync(stateRootDir);
    final auditLogger = AuditLogger(
      workspaceHostRoot: stateRootDir,
      sessionId: effectiveSessionId,
      redactor: effectiveRedactor,
      personaId: roots.isBotMode ? roots.personaId : null,
      targetWorkspaceDir: roots.isBotMode ? roots.targetWorkspaceDir : null,
      sink: FileAuditLogSink(workspaceHostRoot: stateRootDir),
    );

    final ioCapper = IoPayloadCapper(
      config: config.ioCapConfig,
      workspaceHostRoot: stateRootDir,
      spillBackend: FilePayloadSpillBackend(workspaceHostRoot: stateRootDir),
    );

    final approvalGate = ApprovalGate(
      handler: config.approvalHandler ?? PolicyApprovalHandler.alwaysAllow(),
    );

    final McpServerManager? effectiveMcpManager = config.mcpServerManager ??
        ((isStage3Team || config.mcpServers.isNotEmpty)
            ? McpServerManager(
                workspaceHostRoot: namespace.workspaceHostRoot!,
                redactor: effectiveRedactor,
              )
            : null);

    final DirtySwapBackend? effectiveDirtySwapBackend =
        config.dirtySwapBackend ??
            (isStage3Team
                ? JsonlDirtySwapStore(
                    workspaceHostRoot: stateRootDir,
                    redactor: effectiveRedactor,
                  )
                : null);

    const defaultCapHandle = SessionContextCompiler.defaultWorkspaceCapHandle;

    final jjContext = config.initialJjTxContext != null
        ? JjTxContext.fromJson(config.initialJjTxContext!.toJson())
        : JjTxContext();
    final trimmedWsName = _normalizeNonEmpty(config.jjWorkspaceName);
    final trimmedWsRoot = _normalizeNonEmpty(config.jjWorkspaceRoot);
    final bool hasIsolatedWsConfig = trimmedWsName != null &&
        trimmedWsName != 'default' &&
        trimmedWsRoot != null;
    final boundWsName = hasIsolatedWsConfig ? trimmedWsName : null;
    final boundWsRoot =
        hasIsolatedWsConfig ? p.normalize(p.absolute(trimmedWsRoot)) : null;

    final pcb = ProcessControlBlock(
      pid: 1,
      name: 'lead-agent',
      ring: ProtectionRing.ring2,
      cspace: baseCspace,
      quota: effectiveQuota,
      namespace: namespace,
      jjContext: jjContext,
      jjWorkspaceName: boundWsName,
      jjWorkspaceRoot: boundWsRoot,
      memory: VirtualContextMemory(
        sessionId: effectiveSessionId,
        systemInstruction: pinnedSystem,
      ),
      executionPriority: config.executionPriority,
    );

    final processTable = isStage2Multiprocess
        ? KernelProcessTable.stage2(
            maxActiveProcesses: config.maxActiveProcesses ??
                KernelProcessTable.stage2DefaultMaxActiveProcesses,
          )
        : KernelProcessTable();
    final registerRes = processTable.registerProcess(pcb);
    if (!registerRes.ok) {
      throw StateError(
        'Failed to register LeadAgent PCB: ${registerRes.error}',
      );
    }

    // 5. Wire shared JjRepositoryLockRegistry mutex ([D-813]).
    AsyncMutex? sharedJjMutex;
    if (config.repoLockRegistry != null) {
      final wsRoot = namespace.workspaceHostRoot!;
      if (Directory(p.join(wsRoot, '.jj')).existsSync()) {
        sharedJjMutex = config.repoLockRegistry!.mutexForWorkspace(wsRoot);
      }
    }

    final jjDriver = JjDriver(
      namespace: namespace,
      txContext: jjContext,
      jjExecutable: config.jjExecutable,
      sharedMutex: sharedJjMutex,
    );

    final StackedTaskManager? effectiveStackedManager =
        config.stackedTaskManager ??
            (isStage3Team
                ? (config.boardCoordinator?.stackedTaskManager ??
                    StackedTaskManager(jjDriver: jjDriver))
                : null);
    final WorkspaceTaskLedger? effectiveLedger =
        config.boardCoordinator?.ledger ?? effectiveStackedManager?.ledger;
    final Future<SyscallResult<JjAuditInfo>> Function(ProcessControlBlock pcb)
        syncSnapshotForPcb = effectiveLedger != null
            ? (ProcessControlBlock targetPcb) =>
                effectiveLedger.syncWorkingCopyAndCascadeForPcb(
                  targetPcb,
                  jjDriver,
                )
            : jjDriver.syncWorkingCopySnapshotForPcb;

    final hostFsDriver = HostFsDriver(
      namespace: namespace,
      ensureActiveTransaction: jjDriver.ensureActiveTransaction,
      syncWorkingCopySnapshot: jjDriver.syncWorkingCopySnapshot,
      currentCommitIdProvider: jjDriver.getCurrentCommitIdNonDestructive,
      ensureActiveTransactionForPcb: jjDriver.ensureActiveTransactionForPcb,
      syncWorkingCopySnapshotForPcb: syncSnapshotForPcb,
      currentCommitIdForPcbProvider: jjDriver.getCurrentCommitIdForPcb,
    );
    final win32JobExecDriver = Win32JobExecDriver(
      namespace: namespace,
      ensureActiveTransaction: jjDriver.ensureActiveTransaction,
      syncWorkingCopySnapshot: jjDriver.syncWorkingCopySnapshot,
      ensureActiveTransactionForPcb: jjDriver.ensureActiveTransactionForPcb,
      syncWorkingCopySnapshotForPcb: syncSnapshotForPcb,
      ioCapper: ioCapper,
      classifier: SysExecClassifier(
        namespace: namespace,
        policy: effectiveExecPolicy,
      ),
    );

    // 6. Build unified 7-provider LLM runtime bundle via LlmRuntimeFactory ([D-1301], [D-1305]).
    final effectiveWindowConfig = config.maxContextTokens != null
        ? ContextWindowConfig(
            modelOverrides: config.contextWindowConfig.modelOverrides,
            maxContextTokens: config.maxContextTokens,
            defaultLocalUnloadedCap:
                config.contextWindowConfig.defaultLocalUnloadedCap,
            defaultLocalFallback:
                config.contextWindowConfig.defaultLocalFallback,
            defaultCloudFallback:
                config.contextWindowConfig.defaultCloudFallback,
            defaultOpenRouterFallback:
                config.contextWindowConfig.defaultOpenRouterFallback,
            defaultOpenAiFallback:
                config.contextWindowConfig.defaultOpenAiFallback,
            defaultGeminiFallback:
                config.contextWindowConfig.defaultGeminiFallback,
            defaultNousPortalFallback:
                config.contextWindowConfig.defaultNousPortalFallback,
            defaultOpenAiCompatFallback:
                config.contextWindowConfig.defaultOpenAiCompatFallback,
            localProbeTimeout: config.contextWindowConfig.localProbeTimeout,
            remoteProbeTimeout: config.contextWindowConfig.remoteProbeTimeout,
          )
        : config.contextWindowConfig;

    final ownedClosers = <FutureOr<void> Function()>[];
    final llmBundle = LlmRuntimeFactory.build(
      workspaceHostRoot: namespace.workspaceHostRoot!,
      agentHomeDir: roots.agentHomeDir,
      redactor: effectiveRedactor,
      envLoader: config.envLoader,
      modelPolicy: config.modelPolicy,
      llmRouter: config.llmRouter,
      llmDrivers: config.llmDrivers,
      contextWindowSource: config.contextWindowSource,
      contextWindowConfig: effectiveWindowConfig,
      ollamaMetadataClient: config.ollamaMetadataClient,
      executionQueue: config.providerExecutionQueue,
      localOllamaBaseUrl: config.localOllamaBaseUrl,
      ollamaCloudBaseUrl: config.ollamaCloudBaseUrl,
      openRouterBaseUrl: config.openRouterBaseUrl,
      openAiBaseUrl: config.openAiBaseUrl,
      geminiBaseUrl: config.geminiBaseUrl,
      nousPortalBaseUrl: config.nousPortalBaseUrl,
      openAiCompatBaseUrl: config.openAiCompatBaseUrl,
      keepAlive: config.keepAlive,
      requestTimeout: config.requestTimeout,
      clock: effectiveClock,
    );
    ownedClosers.add(llmBundle.dispose);

    final effectiveEnvLoader = llmBundle.envLoader;
    final effectiveModelPolicy = llmBundle.modelPolicy;
    final modelPolicySourcePath = llmBundle.modelPolicySourcePath;
    final effectiveRouter = llmBundle.router;
    final effectiveWindowSource = llmBundle.contextWindowResolver;
    final effectiveOllamaMetadataClient = llmBundle.ollamaMetadataClient;

    // Context-scoped MediaBlobStore & 2-stage VisionCapabilityResolver ([D-1702], [D-1712]).
    // Intentionally never passed to child IsolateWorkerHost / WebResearcher ([D-1702] §1.3).
    final MediaBlobStore effectiveMediaBlobStore =
        config.mediaBlobStore ?? FileMediaBlobStore(stateRootDir: stateRootDir);
    String effectiveContextIdProvider() {
      final provided = config.sessionContextIdProvider?.call()?.trim();
      return (provided != null && provided.isNotEmpty)
          ? provided
          : 'session:$effectiveSessionId';
    }

    final VisionCapabilityResolver effectiveVisionCapabilityResolver =
        config.visionCapabilityResolver ??
            VisionCapabilityResolver(
              modelCatalogService: config.modelCatalogService,
              router: effectiveRouter,
              ollamaMetadataClient: effectiveOllamaMetadataClient,
            );

    // 7. Register SkillUsageTrackerHook ([D-806] §5.4).
    final existingTracker =
        config.hooks.whereType<SkillUsageTrackerHook>().firstOrNull;
    final skillUsageTracker =
        existingTracker ?? SkillUsageTrackerHook(clock: effectiveClock);

    final effectiveHooks = <SyscallHook>[
      if (config.enableAntiGitHabitGuard &&
          !config.hooks.any((h) => h is AntiGitHabitGuardHook))
        AntiGitHabitGuardHook(),
      if (existingTracker == null) skillUsageTracker,
      ...config.hooks,
    ];

    final syscallGate = SyscallGate(
      processTable: processTable,
      approvalGate: approvalGate,
      ioCapper: ioCapper,
      auditLogger: auditLogger,
      redactor: effectiveRedactor,
      hooks: effectiveHooks,
      txHooks: config.txHooks,
      jjAuditInfoProvider: ({pcb}) => jjDriver.getAuditInfoForProcess(pcb),
    );

    // 8. 7-stage ModelResolver ([D-1501], [D-1503]) and ReasoningEffortResolver ([D-1007]).
    final modelResolver = ModelResolver(
      cliExplicitModel: config.startupModel,
      personaPreferredModel: personaBundle.manifest?.preferredModel,
      personaFallbackModel: personaBundle.manifest?.fallbackModel,
      startupFallbackModel: config.startupFallbackModel,
      modelValidator: effectiveModelPolicy.validateModel,
    );
    final reasoningEffortResolver = ReasoningEffortResolver(
      cliExplicitReasoningEffort: config.startupReasoningEffort,
      personaPreferredReasoningEffort:
          personaBundle.manifest?.preferredReasoningEffort?.wireValue,
    );

    late final KernelBootstrap bootstrap;
    late final LeadAgent leadAgent;
    IsolateWorkerHost? workerHost;
    if (isStage2Multiprocess) {
      workerHost = IsolateWorkerHost(
        processTable: processTable,
        syscallGate: syscallGate,
        quotaLedger: effectiveQuotaLedger,
        toolSchemaProvider: (childPcb) =>
            SessionContextCompiler.buildLeadToolSchemas(
          roots: roots,
          phase: bootstrap.runPhase,
          stage: stage,
          cspace: childPcb.cspace,
          namespace: childPcb.namespace,
          execPolicy: effectiveExecPolicy,
          skillRegistry: bootstrap.skillRegistry,
          enableStructuredStopSyscalls: config.enableStructuredStopSyscalls,
          hasMcpManager: effectiveMcpManager != null,
          hasStackedTaskManager: config.stackedTaskManager != null,
          isConsultSession: config.isConsultSession,
          isGroupChatSession: config.isGroupChatSession,
          extraToolSchemas: config.extraToolSchemas,
          pcb: childPcb,
        ),
        parentCurrentModelProvider: () =>
            leadAgent.activeTurnModel?.canonicalId ??
            modelResolver.effectiveModelString(),
        parentCurrentReasoningEffortProvider: () =>
            leadAgent.activeTurnReasoningEffort ??
            reasoningEffortResolver.resolveDetailed().value?.effort,
        jjDriver: jjDriver,
        backend: config.childWorkerBackend ?? const IsolateChildWorkerBackend(),
        additionalExecRuleSummaries: execRuleSummaries,
        subprocessApprovalProfiles: subprocessApprovalProfiles,
      );
    }

    leadAgent = LeadAgent(
      pcb: pcb,
      syscallGate: syscallGate,
      capHandle: defaultCapHandle,
      modelResolver: modelResolver,
      reasoningEffortResolver: reasoningEffortResolver,
      sessionUuid: config.sessionUuid,
      maxStepsPerTurn: config.maxStepsPerTurn,
      maxStepsPerTurnProvider: config.maxStepsPerTurnProvider,
      onTurnExitCleanup: workerHost == null
          ? null
          : () => workerHost!.terminateActiveChildrenForParent(pcb.pid),
      onBeforeTurnStart: () async {
        bootstrap._handleBeforeTurnStart();
      },
      dynamicContextNoticeProvider: () =>
          bootstrap._consumeOneShotDynamicNotices(),
      onTurnCompleted: (_) {
        bootstrap._lastTurnEndedAt = effectiveClock();
      },
    );

    final effectiveFreshnessChecker = config.pageFreshnessChecker ??
        WorkspacePageFreshnessChecker(
          namespace: namespace,
          jjDriver: jjDriver,
          jjExecutable: config.jjExecutable,
        );

    final effectiveContextPager = ContextPager(
      config: config.pagerWatermarkConfig,
      dirtySwapBackend: effectiveDirtySwapBackend,
    );

    final WebSearchBackend effectiveWebSearchBackend;
    if (config.webSearchBackend != null) {
      effectiveWebSearchBackend = config.webSearchBackend!;
    } else {
      final ollamaSearch = OllamaWebSearchBackend(
        envLoader: effectiveEnvLoader,
        redactor: effectiveRedactor,
      );
      ownedClosers.add(ollamaSearch.close);
      effectiveWebSearchBackend = ollamaSearch;
    }

    final webFetchDriver = WebFetchDriver(
      // ignore: invalid_use_of_visible_for_testing_member
      transport: config.webFetchTransport,
    );
    const skillSyscallDriver = SkillSyscallDriver();

    // Register Step 1-1..3 + Phase 1..3 + Renewal syscalls, strictly excluding
    // `groupChatDeniedSyscalls` when `config.isGroupChatSession` is true ([D-1407]).
    void registerIfAllowed(SyscallDefinition def) {
      if (config.isGroupChatSession &&
          groupChatDeniedSyscalls.contains(def.name)) {
        return;
      }
      syscallGate.registerSyscall(def);
    }

    for (final def in hostFsDriver.buildAllSyscallDefinitions()) {
      registerIfAllowed(def);
    }
    for (final def in jjDriver.buildAllSyscallDefinitions()) {
      registerIfAllowed(def);
    }
    if (!config.isGroupChatSession) {
      win32JobExecDriver.registerSyscalls(syscallGate);
    }
    skillSyscallDriver.registerSyscalls(syscallGate);
    registerIfAllowed(
      buildWebSearchSyscallDefinition(backend: effectiveWebSearchBackend),
    );
    registerIfAllowed(
      buildWebFetchSyscallDefinition(driver: webFetchDriver),
    );
    registerIfAllowed(
      buildMemPageinSyscallDefinition(
        hostFsDriver: hostFsDriver,
        jjDriver: jjDriver,
        freshnessChecker: effectiveFreshnessChecker,
        dirtySwapBackend: effectiveDirtySwapBackend,
        redactor: effectiveRedactor,
        skillSyscallDriver: skillSyscallDriver,
        mediaBlobStore: effectiveMediaBlobStore,
        contextIdProvider: effectiveContextIdProvider,
      ),
    );
    if (enableStructuredStop) {
      for (final def in buildStructuredStopSyscallDefinitions(
        clock: effectiveClock,
      )) {
        registerIfAllowed(def);
      }
    }

    BootstrapCommitDriver? bootstrapCommitDriver;
    if (roots.isBotMode && !config.isGroupChatSession) {
      bootstrapCommitDriver = BootstrapCommitDriver(
        agentHomeDir: roots.agentHomeDir!,
        personaId: roots.personaId ?? 'default',
        jjDriver: jjDriver,
        onCommitted: () {
          bootstrap._pendingBootstrapTransition = true;
        },
      );
      bootstrapCommitDriver.registerSyscall(syscallGate);
    }

    if (effectiveMcpManager != null) {
      for (final def in buildMcpSyscallDefinitions(
        manager: effectiveMcpManager,
        redactor: effectiveRedactor,
      )) {
        registerIfAllowed(def);
      }
    }
    if (effectiveStackedManager != null && !config.isGroupChatSession) {
      registerIfAllowed(
        effectiveStackedManager.buildSyscallDefinition(
          defaultActorPersonaId:
              roots.isBotMode ? (roots.personaId ?? 'default') : null,
        ),
      );
    }
    if (workerHost != null) {
      for (final def in buildProcessSyscallDefinitions(
        host: workerHost,
        processTable: processTable,
      )) {
        registerIfAllowed(def);
      }
    }

    registerIfAllowed(
      buildLlmChatSyscallDefinition(
        router: effectiveRouter,
        auditLogger: auditLogger,
        projector: config.projector,
        contextWindowSource: effectiveWindowSource,
        freshnessChecker: effectiveFreshnessChecker,
        contextPager: effectiveContextPager,
        llmHooks: config.llmHooks,
        executionQueue: config.providerExecutionQueue,
        retryPolicy: config.llmRetryPolicy,
        onRetry: config.onLlmRetry,
        mediaBlobStore: effectiveMediaBlobStore,
        contextIdProvider: effectiveContextIdProvider,
        visionCapabilityResolver: effectiveVisionCapabilityResolver,
        onPagingReport: (report, {Pid pid = 1}) {
          if (pid == 1) {
            bootstrap._lastPagingReport = report;
          }
          config.onPagingReport?.call(report, pid: pid);
        },
        onProcessStreamEvent: (sid, turnIndex, event, {Pid pid = 1}) {
          if (pid == 1) {
            leadAgent.forwardLlmStreamEvent(
              turnIndex,
              event,
              onExternalStreamEvent: (forwarded) {
                config.onProcessLlmStreamEvent?.call(
                  sid,
                  turnIndex,
                  forwarded,
                  pid: pid,
                );
                config.onLlmStreamEvent?.call(sid, turnIndex, forwarded);
              },
            );
          } else {
            config.onProcessLlmStreamEvent?.call(
              sid,
              turnIndex,
              event,
              pid: pid,
            );
          }
        },
      ),
    );

    for (final def in buildPersonaBoardSyscallDefinitions(
      executionRoots: roots,
      runPhaseProvider: () => bootstrap.runPhase,
      workspaceHostRootProvider: () => bootstrap.workspaceHostRoot,
      isConsultSession: config.isConsultSession,
      sessionContextIdProvider: config.sessionContextIdProvider,
      consultBudget: config.consultBudget ?? const PersonaConsultBudget(),
      boardCoordinatorProvider: () => bootstrap.boardCoordinator,
      onTeamEvent: config.onTeamEvent,
      modelPolicy: config.modelPolicy,
      consultConfigCustomizer: (baseConsult) => baseConsult.copyWith(
        startupModel: config.startupModel,
        startupFallbackModel: config.startupFallbackModel,
        // Intentionally omit startupReasoningEffort ([D-1007], 40_specification.md §3.1(C))
        // so consultation sessions resolve the consulted persona's preferredReasoningEffort.
        enableStage2Multiprocess: false,
        enableStage3Team: false,
        enableStructuredStopSyscalls: false,
        executionPriority: ExecutionPriority.high,
        isConsultSession: true,
        isGroupChatSession: false,
        llmRouter: effectiveRouter,
        envLoader: effectiveEnvLoader,
        redactor: effectiveRedactor,
        modelPolicy: config.modelPolicy,
        execPolicy: effectiveExecPolicy,
        localOllamaBaseUrl: config.localOllamaBaseUrl,
        ollamaCloudBaseUrl: config.ollamaCloudBaseUrl,
        openRouterBaseUrl: config.openRouterBaseUrl,
        openAiBaseUrl: config.openAiBaseUrl,
        geminiBaseUrl: config.geminiBaseUrl,
        nousPortalBaseUrl: config.nousPortalBaseUrl,
        openAiCompatBaseUrl: config.openAiCompatBaseUrl,
        keepAlive: config.keepAlive,
        requestTimeout: config.requestTimeout,
        ollamaMetadataClient: effectiveOllamaMetadataClient,
        modelCatalogService: config.modelCatalogService,
        contextWindowSource: effectiveWindowSource,
        contextWindowConfig: config.contextWindowConfig,
        repoLockRegistry: config.repoLockRegistry,
        providerExecutionQueue: config.providerExecutionQueue,
        jjExecutable: config.jjExecutable,
        clock: effectiveClock,
        skillsDirs: config.skillsDirs,
        skillsDirEnv: config.skillsDirEnv,
        onTeamEvent: config.onTeamEvent,
        boardCoordinator: config.boardCoordinator,
        sharedBoardCoordinator: config.sharedBoardCoordinator,
      ),
      clock: effectiveClock,
    )) {
      registerIfAllowed(def);
    }

    for (final def in buildSharedBoardSyscallDefinitions(
      executionRoots: roots,
      runPhaseProvider: () => bootstrap.runPhase,
      isConsultSession: config.isConsultSession,
      sharedBoardCoordinatorProvider: () => bootstrap.sharedBoardCoordinator,
      clock: effectiveClock,
    )) {
      registerIfAllowed(def);
    }

    for (final extra in config.extraSyscalls) {
      registerIfAllowed(extra);
    }

    final processRunner = GreenTaskProcessRunner(
      leadAgent: leadAgent,
      onKillTree: workerHost == null
          ? null
          : (reason) => workerHost!.killProcessTree(1, reason: reason),
    );

    bootstrap = KernelBootstrap._(
      sessionId: effectiveSessionId,
      executionRoots: roots,
      runPhase: initialRunPhase,
      personaManifest: personaBundle.manifest,
      contextSnapshot: initialSnapshot,
      redactor: effectiveRedactor,
      envLoader: effectiveEnvLoader,
      namespace: namespace,
      processTable: processTable,
      pcb: pcb,
      capHandle: defaultCapHandle,
      approvalGate: approvalGate,
      ioCapper: ioCapper,
      auditLogger: auditLogger,
      hostFsDriver: hostFsDriver,
      jjDriver: jjDriver,
      win32JobExecDriver: win32JobExecDriver,
      skillRegistry: skillRegistry,
      skillUsageTracker: skillUsageTracker,
      bootstrapCommitDriver: bootstrapCommitDriver,
      webSearchBackend: effectiveWebSearchBackend,
      webFetchDriver: webFetchDriver,
      llmRouter: effectiveRouter,
      ollamaMetadataClient: effectiveOllamaMetadataClient,
      mediaBlobStore: effectiveMediaBlobStore,
      visionCapabilityResolver: effectiveVisionCapabilityResolver,
      contextWindowSource: effectiveWindowSource,
      pageFreshnessChecker: effectiveFreshnessChecker,
      contextPager: effectiveContextPager,
      syscallGate: syscallGate,
      modelResolver: modelResolver,
      reasoningEffortResolver: reasoningEffortResolver,
      leadAgent: leadAgent,
      processRunner: processRunner,
      quotaLedger: effectiveQuotaLedger,
      modelPolicy: effectiveModelPolicy,
      modelPolicySourcePath: modelPolicySourcePath,
      execPolicy: effectiveExecPolicy,
      clock: effectiveClock,
      contextReloadIdleThreshold: config.contextReloadIdleThreshold,
      stage: stage,
      skillsDirs: config.skillsDirs,
      skillsDirEnv: config.skillsDirEnv,
      customSystemInstruction: config.systemInstruction,
      rawEnableStructuredStopSyscalls: config.enableStructuredStopSyscalls,
      effectiveEnableStructuredStop: enableStructuredStop,
      extraToolSchemas: config.extraToolSchemas,
      workerHost: workerHost,
      dirtySwapBackend: effectiveDirtySwapBackend,
      mcpServerManager: effectiveMcpManager,
      stackedTaskManager: effectiveStackedManager,
      boardCoordinator: config.boardCoordinator,
      sharedBoardCoordinator: config.sharedBoardCoordinator,
      isConsultSession: config.isConsultSession,
      isGroupChatSession: config.isGroupChatSession,
      ownsStackedTaskManager:
          config.stackedTaskManager == null && config.boardCoordinator == null,
      initialMcpServers: config.mcpServers,
      ownedClosers: ownedClosers,
    );
    return bootstrap;
  }

  /// Overlays a newly learned or updated skill into the active session's [SkillRegistry]
  /// without mutating Segment 0, and queues a one-shot Segment 2 `[Growth Notice]` ([D-805], [D-806], `TA-06`).
  void applyLiveLearnedSkill(SkillManifest skill) {
    _skillRegistry = _skillRegistry.withLiveLearnedSkill(skill);
    final nextNs = pcb.namespace.withSkillsMount(_skillRegistry);
    pcb.namespace = nextNs;
    _namespace = nextNs;
    _hasPendingContextUpdates = true;
    _pendingGrowthNotices.add(
      '[Growth Notice] Newly learned skill available via sys_skill_read: ${skill.name} (v${skill.version})',
    );
  }

  /// Marks that disk context/skills changed and should reload at the next `/reload` or idle boundary ([D-805]).
  void markPendingContextUpdates({String? growthNotice}) {
    _hasPendingContextUpdates = true;
    if (growthNotice != null && growthNotice.trim().isNotEmpty) {
      _pendingGrowthNotices.add(growthNotice.trim());
    }
  }

  /// Explicitly recompiles Segment 0 and `/skills` from disk, advancing [snapshotGeneration] by +1 ([D-805], [D-812], [D-1302]).
  SyscallResult<CompiledContextSnapshot> reloadContext() {
    const contextCompiler = SessionContextCompiler();
    final compiledRes = contextCompiler.compile(
      roots: executionRoots,
      stage: _stage,
      execPolicy: execPolicy,
      previousRunPhase: _runPhase,
      customSystemInstruction: _customSystemInstruction,
      skillsDirs: _skillsDirs,
      skillsDirEnv: _skillsDirEnv,
      leadCspace: pcb.cspace,
      hasMcpManager: mcpServerManager != null,
      hasStackedTaskManager: stackedTaskManager != null,
      enableStructuredStopSyscalls: _rawEnableStructuredStopSyscalls,
      isConsultSession: _isConsultSession,
      isGroupChatSession: _isGroupChatSession,
      extraToolSchemas: _extraToolSchemas,
      generation: _contextSnapshot.generation + 1,
      onSkillWarning: (msg) => stderr.writeln('[agent_os_skills] $msg'),
    );
    if (!compiledRes.ok) {
      return SyscallResult<CompiledContextSnapshot>.failure(compiledRes.error!);
    }
    final compiled = compiledRes.value!;

    pcb.namespace = compiled.namespace;
    _namespace = compiled.namespace;
    _skillRegistry = compiled.skillRegistry;
    _runPhase = compiled.runPhase;
    _personaManifest = compiled.personaBundle.manifest;
    _contextSnapshot = compiled.contextSnapshot;
    _effectiveEnableStructuredStop = compiled.enableStructuredStop;
    _pendingBootstrapTransition = false;
    _hasPendingContextUpdates = false;
    _truncationNoticeDeliveredForGeneration = false;
    _pendingGrowthNotices.clear();

    modelResolver.updatePersonaModels(
      preferredModel: compiled.personaBundle.manifest?.preferredModel,
      fallbackModel: compiled.personaBundle.manifest?.fallbackModel,
    );
    reasoningEffortResolver.updatePersonaReasoningEffort(
      compiled.personaBundle.manifest?.preferredReasoningEffort,
    );

    pcb.memory.updateSystemInstructionAtGenerationBoundary(
      compiled.pinnedSystemInstruction,
    );

    return SyscallResult<CompiledContextSnapshot>.success(
      compiled.contextSnapshot,
    );
  }

  void _handleBeforeTurnStart() {
    if (_pendingBootstrapTransition) {
      reloadContext();
      return;
    }
    if (_hasPendingContextUpdates && _lastTurnEndedAt != null) {
      final elapsed = clock().difference(_lastTurnEndedAt!);
      if (elapsed >= contextReloadIdleThreshold) {
        reloadContext();
      }
    }
  }

  String? _consumeOneShotDynamicNotices() {
    final parts = <String>[];
    if (!_truncationNoticeDeliveredForGeneration &&
        _contextSnapshot.truncationNotice != null) {
      parts.add(_contextSnapshot.truncationNotice!);
      _truncationNoticeDeliveredForGeneration = true;
    }
    if (_pendingGrowthNotices.isNotEmpty) {
      parts.addAll(_pendingGrowthNotices);
      _pendingGrowthNotices.clear();
    }
    return parts.isEmpty ? null : parts.join('\n\n');
  }

  /// Connects configured or supplied `stdio` MCP servers ([D-318], [D-320]).
  Future<SyscallResult<void>> connectMcpServers([
    List<McpServerSpec>? specs,
  ]) async {
    final manager = mcpServerManager;
    final targetSpecs = specs ?? _initialMcpServers;
    if (manager == null || targetSpecs.isEmpty) {
      return const SyscallResult<void>.success(null);
    }
    return manager.registerAndConnectAll(targetSpecs);
  }

  /// Renders a lightweight Segment 2 dynamic context summary (e.g., connected MCP servers) ([D-319]).
  String renderDynamicContextSummary() {
    return mcpServerManager?.renderDynamicContextSummary() ?? '';
  }

  /// Computes the per-turn syscall quota floor for [effectiveSteps] ([D-1505]).
  static int computeSyscallLimitForSteps(
    int effectiveSteps, {
    int minSyscallsPerTurn = 256,
  }) {
    final floorLimit = max(256, minSyscallsPerTurn);
    return max(floorLimit, effectiveSteps * 8);
  }

  /// Synchronizes [leadAgent.maxStepsPerTurn] and [pcb.quota.maxSyscallCountPerTurn]
  /// before a turn starts so dynamic step-limit updates apply immediately without
  /// tripping stale syscall quotas ([D-1505]).
  void syncTurnExecutionLimits({
    required int effectiveMaxSteps,
    int? minSyscallsPerTurn,
  }) {
    leadAgent.maxStepsPerTurn = effectiveMaxSteps;
    final targetSyscalls = computeSyscallLimitForSteps(
      effectiveMaxSteps,
      minSyscallsPerTurn: minSyscallsPerTurn ?? 256,
    );
    final current = pcb.quota;
    if (current.maxSyscallCountPerTurn != targetSyscalls) {
      pcb.updateQuota(
        ResourceQuota(
          maxChildProcesses: current.maxChildProcesses,
          maxSyscallCountPerTurn: targetSyscalls,
          maxTotalSyscalls: current.maxTotalSyscalls,
          maxTotalTokens: current.maxTotalTokens,
          maxUncachedPromptTokens: current.maxUncachedPromptTokens,
          maxCostMicroUsd: current.maxCostMicroUsd,
          maxWallTimeMs: current.maxWallTimeMs,
        ),
      );
    }
  }

  /// Registers a Stage 3/6 hook on [syscallGate] ([D-220]).
  void addHook(SyscallHook hook) => syscallGate.addHook(hook);

  /// Registers a Stage 3.5 `sys_tx_squash` hook on [syscallGate] ([D-220]).
  void addTxHook(TxHook hook) => syscallGate.addTxHook(hook);

  /// Registers an additional syscall definition on [syscallGate].
  void registerSyscall(SyscallDefinition definition) =>
      syscallGate.registerSyscall(definition);

  /// Flushes audit logs, disposes the process runner, terminates active children, and closes owned HTTP clients.
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    await processRunner.dispose();
    await workerHost?.dispose();
    if (_ownsStackedTaskManager) {
      await stackedTaskManager?.dispose();
    }
    await mcpServerManager?.dispose();
    await auditLogger.flush();
    for (final closer in _ownedClosers) {
      try {
        await closer();
      } catch (_) {
        // Best-effort resource cleanup on shutdown.
      }
    }
  }

  static String? _normalizeNonEmpty(String? raw) {
    if (raw == null) {
      return null;
    }
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static String _generateSessionId() {
    final now = DateTime.now().toUtc();
    final y = now.year.toString().padLeft(4, '0');
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    final ss = now.second.toString().padLeft(2, '0');
    final rand = Random.secure()
        .nextInt(0xFFFF)
        .toRadixString(16)
        .padLeft(4, '0');
    return 's_$y$m${d}_$hh$mm${ss}_$rand';
  }
}
