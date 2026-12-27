import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import 'persona/persona_consult_runner.dart';
import 'persona/persona_directory_router.dart';
import 'bootstrap/bootstrap_config.dart';
import 'bootstrap/bootstrap_driver_wiring.dart';
import 'bootstrap/session_context_compiler.dart';
import 'process_runner.dart';
import 'process_syscalls.dart';
import 'prompts/agent_prompts.dart';
import 'services/service_manifest.dart';
import 'services/service_registry.dart';
import 'services/system_service.dart';
import 'services/tool_call_normalizer.dart';
import 'skill_usage_tracker_hook.dart';
import 'structured_stop_syscalls.dart';
import 'sub_agent_worker.dart';
import 'syscalls/service_ipc_syscall_descriptors.dart';
import 'syscalls/syscall_catalog.dart';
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

/// Compile-time assembly wiring Stage 1..3 kernel, drivers, hooks, multi-persona context, and [LeadAgent] ([D-001], [D-022], [D-802]..[D-818], [D-1919]).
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
    ServiceRegistry? serviceRegistry,
    this.toolCallNormalizer,
    bool isConsultSession = false,
    bool isGroupChatSession = false,
    bool hasExplicitCustomLeadCspace = false,
    List<CapabilityEntry> extraServiceCapabilities =
        const <CapabilityEntry>[],
    List<SyscallCatalogEntry> extensionCatalogEntries =
        const <SyscallCatalogEntry>[],
    List<String> extraBotHomeReadOnlySubpaths = const <String>[],
    List<String> extraBotHomeWritableExceptionSubpaths = const <String>[],
    List<String> extraStage3ToolBullets = const <String>[],
    String? customPostWorkerHint,
    List<String> extraGroupChatActionHints = const <String>[],
    List<McpServerSpec> initialMcpServers = const <McpServerSpec>[],
    required List<FutureOr<void> Function()> ownedClosers,
    required KernelBootstrapConfig Function({
      required ExecutionRoots childRoots,
      required String childSessionId,
      required String childContextId,
      required ResourceQuota quota,
      required int maxStepsPerTurn,
      String? systemInstruction,
      bool isGroupChatSession,
    }) isolatedReadOnlyChildConfigFactory,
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
        _serviceRegistry = serviceRegistry,
        _isGroupChatSession = isGroupChatSession,
        _hasExplicitCustomLeadCspace = hasExplicitCustomLeadCspace,
        _extraServiceCapabilities =
            List<CapabilityEntry>.unmodifiable(extraServiceCapabilities),
        _extensionCatalogEntries =
            List<SyscallCatalogEntry>.unmodifiable(extensionCatalogEntries),
        _extraBotHomeReadOnlySubpaths =
            List<String>.unmodifiable(extraBotHomeReadOnlySubpaths),
        _extraBotHomeWritableExceptionSubpaths = List<String>.unmodifiable(
            extraBotHomeWritableExceptionSubpaths),
        _extraStage3ToolBullets =
            List<String>.unmodifiable(extraStage3ToolBullets),
        _customPostWorkerHint = customPostWorkerHint,
        _extraGroupChatActionHints =
            List<String>.unmodifiable(extraGroupChatActionHints),
        _extraToolSchemas =
            List<SyscallToolSchema>.unmodifiable(extraToolSchemas),
        _initialMcpServers = List<McpServerSpec>.unmodifiable(initialMcpServers),
        _ownedClosers = ownedClosers,
        _isolatedReadOnlyChildConfigFactory =
            isolatedReadOnlyChildConfigFactory;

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
  final ServiceRegistry? _serviceRegistry;
  final ToolCallNormalizer? toolCallNormalizer;

  /// Active [ServiceRegistry] mounted on this session, if any ([D-2212]).
  ServiceRegistry? get serviceRegistry => _serviceRegistry;

  /// Effective kernel stage (1..3).
  int get stage => _stage;

  /// CLI `--skills-dir` roots configured for this session ([D-3102]).
  List<String> get skillsDirs => _skillsDirs;

  /// Explicit `AGENT_OS_SKILLS_DIR` override configured for this session, if any ([D-3102]).
  String? get skillsDirEnv => _skillsDirEnv;

  final int _stage;
  final List<String> _skillsDirs;
  final String? _skillsDirEnv;
  final String? _customSystemInstruction;
  final bool _rawEnableStructuredStopSyscalls;
  bool _effectiveEnableStructuredStop;
  final bool _isConsultSession;
  final bool _isGroupChatSession;
  final bool _hasExplicitCustomLeadCspace;
  final List<CapabilityEntry> _extraServiceCapabilities;
  final List<SyscallCatalogEntry> _extensionCatalogEntries;
  final List<String> _extraBotHomeReadOnlySubpaths;
  final List<String> _extraBotHomeWritableExceptionSubpaths;
  final List<String> _extraStage3ToolBullets;
  final String? _customPostWorkerHint;
  final List<String> _extraGroupChatActionHints;
  final List<SyscallToolSchema> _extraToolSchemas;

  bool get hasExplicitCustomLeadCspace => _hasExplicitCustomLeadCspace;
  List<CapabilityEntry> get extraServiceCapabilities =>
      _extraServiceCapabilities;
  List<SyscallCatalogEntry> get extensionCatalogEntries =>
      _extensionCatalogEntries;
  List<String> get extraBotHomeReadOnlySubpaths =>
      _extraBotHomeReadOnlySubpaths;
  List<String> get extraBotHomeWritableExceptionSubpaths =>
      _extraBotHomeWritableExceptionSubpaths;
  List<String> get extraStage3ToolBullets => _extraStage3ToolBullets;
  String? get customPostWorkerHint => _customPostWorkerHint;
  List<String> get extraGroupChatActionHints => _extraGroupChatActionHints;
  List<McpServerSpec> get initialMcpServers => _initialMcpServers;
  final List<McpServerSpec> _initialMcpServers;
  final List<FutureOr<void> Function()> _ownedClosers;
  final KernelBootstrapConfig Function({
    required ExecutionRoots childRoots,
    required String childSessionId,
    required String childContextId,
    required ResourceQuota quota,
    required int maxStepsPerTurn,
    String? systemInstruction,
    bool isGroupChatSession,
  }) _isolatedReadOnlyChildConfigFactory;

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
      mcpSpec.registerSecrets(effectiveRedactor);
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

    final effectiveServiceRegistry = config.serviceRegistry;
    final effectiveToolCallNormalizer = effectiveServiceRegistry != null
        ? ToolCallNormalizer.fromRegistry(effectiveServiceRegistry)
        : null;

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
      enableStructuredStopSyscalls: config.enableStructuredStopSyscalls,
      isConsultSession: config.isConsultSession,
      isGroupChatSession: config.isGroupChatSession,
      extraToolSchemas: config.extraToolSchemas,
      extraServiceCapabilities: config.extraServiceCapabilities,
      extensionCatalogEntries: config.extensionCatalogEntries,
      extraBotHomeReadOnlySubpaths: config.extraBotHomeReadOnlySubpaths,
      extraBotHomeWritableExceptionSubpaths:
          config.extraBotHomeWritableExceptionSubpaths,
      extraStage3ToolBullets: config.extraStage3ToolBullets,
      customPostWorkerHint: config.customPostWorkerHint,
      extraGroupChatActionHints: config.extraGroupChatActionHints,
      serviceRegistry: effectiveServiceRegistry,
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

    // 4. Construct root PCB & ProcessTable.
    const defaultCapHandle = SessionContextCompiler.defaultWorkspaceCapHandle;

    final jjContext = config.initialJjTxContext != null
        ? JjTxContext.fromJson(config.initialJjTxContext!.toJson())
        : JjTxContext();
    final trimmedWsName = _normalizeNonEmpty(config.jjWorkspaceName);
    final trimmedWsRoot = _normalizeNonEmpty(config.jjWorkspaceRoot);
    final hasIsolatedWsConfig = trimmedWsName != null &&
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

    // 5. Wire drivers, storage, LLM router, media, freshness, and pager ([D-1919]).
    final drivers = BootstrapDriverWiring.wire(
      config: config,
      roots: roots,
      namespace: namespace,
      jjContext: jjContext,
      execPolicy: effectiveExecPolicy,
      redactor: effectiveRedactor,
      sessionId: effectiveSessionId,
      isStage3Team: isStage3Team,
      clock: effectiveClock,
    );

    // 6. Register SkillUsageTrackerHook & SyscallGate ([D-806] §5.4).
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
      ...config.serviceSyscallHooks,
    ];
    final effectiveTxHooks = <TxHook>[
      ...config.txHooks,
      ...config.serviceTxHooks,
    ];
    final effectiveLlmHooks = <LlmHook>[
      ...config.llmHooks,
      ...config.serviceLlmHooks,
    ];

    void onHookError({
      required String hookName,
      String? serviceId,
      required String hookPoint,
      required bool failClosed,
      required Object error,
      required StackTrace stackTrace,
    }) {
      final owner = serviceId != null ? ' service=$serviceId' : '';
      final mode = failClosed ? 'fail_closed' : 'fail_open';
      final safeErr = effectiveRedactor.redactString(error.toString());
      stderr.writeln(
        '[hook_error][$mode] hook=$hookName$owner point=$hookPoint: $safeErr',
      );
    }

    late final KernelBootstrap bootstrap;
    final boundServiceResolver = effectiveServiceRegistry?.bindSession(
      () {
        final rawContextId = config.sessionContextIdProvider?.call()?.trim();
        final sessionKey = (rawContextId != null && rawContextId.isNotEmpty)
            ? SessionKey(
                personaId: roots.personaId ?? 'default',
                contextId: rawContextId,
              )
            : null;
        return ServiceCommandBindingContext(
          bootstrap: bootstrap,
          sessionId: effectiveSessionId,
          sessionKey: sessionKey,
        );
      },
    );

    final syscallGate = SyscallGate(
      processTable: processTable,
      approvalGate: drivers.approvalGate,
      ioCapper: drivers.ioCapper,
      auditLogger: drivers.auditLogger,
      redactor: effectiveRedactor,
      hooks: effectiveHooks,
      txHooks: effectiveTxHooks,
      onHookError: onHookError,
      jjAuditInfoProvider: ({pcb}) =>
          drivers.jjDriver.getAuditInfoForProcess(pcb),
      serviceCommandResolver: boundServiceResolver,
      approvalTargetNormalizer: effectiveToolCallNormalizer?.normalize,
    );

    // 7. 7-stage ModelResolver ([D-1501], [D-1503]) and ReasoningEffortResolver ([D-1007]).
    final modelResolver = ModelResolver(
      cliExplicitModel: config.startupModel,
      personaPreferredModel: personaBundle.manifest?.preferredModel,
      personaFallbackModel: personaBundle.manifest?.fallbackModel,
      startupFallbackModel: config.startupFallbackModel,
      modelValidator: drivers.modelPolicy.validateModel,
    );
    final reasoningEffortResolver = ReasoningEffortResolver(
      cliExplicitReasoningEffort: config.startupReasoningEffort,
      personaPreferredReasoningEffort:
          personaBundle.manifest?.preferredReasoningEffort?.wireValue,
    );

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
          isConsultSession: config.isConsultSession,
          isGroupChatSession: config.isGroupChatSession,
          extraToolSchemas: config.extraToolSchemas,
          extensionCatalogEntries: config.extensionCatalogEntries,
          serviceRegistry: effectiveServiceRegistry,
          pcb: childPcb,
        ),
        parentCurrentModelProvider: () =>
            leadAgent.activeTurnModel?.canonicalId ??
            modelResolver.effectiveModelString(),
        parentCurrentReasoningEffortProvider: () =>
            leadAgent.activeTurnReasoningEffort ??
            reasoningEffortResolver.resolveDetailed().value?.effort,
        jjDriver: drivers.jjDriver,
        backend: config.childWorkerBackend ?? const IsolateChildWorkerBackend(),
        toolCallNormalizer: effectiveToolCallNormalizer,
        additionalExecRuleSummaries: execRuleSummaries,
        subprocessApprovalProfiles: subprocessApprovalProfiles,
        childServiceCapabilitiesProvider: effectiveServiceRegistry == null ||
                effectiveServiceRegistry.isEmpty
            ? null
            : (parent, profile) =>
                effectiveServiceRegistry.deriveAttenuatedChildServiceCapabilities(
                  parent: parent,
                  profile: profile,
                ),
        childServiceIndexProvider: effectiveServiceRegistry == null ||
                effectiveServiceRegistry.isEmpty
            ? null
            : (childPcb) => effectiveServiceRegistry.buildServiceIndexBlock(
                  schemaContext: SyscallSchemaBuildContext(
                    roots: roots,
                    phase: bootstrap.runPhase,
                    isStage2Multiprocess: isStage2Multiprocess,
                    isStage3Team: isStage3Team,
                    execPolicy: effectiveExecPolicy,
                    skillRegistry: bootstrap.skillRegistry,
                    enableStructuredStop: config.enableStructuredStopSyscalls,
                    isConsultSession: config.isConsultSession,
                    isGroupChatSession: config.isGroupChatSession,
                    extraToolSchemas: config.extraToolSchemas,
                    extensionEntries: config.extensionCatalogEntries,
                  ),
                  cspace: childPcb.cspace,
                ),
      );
    }

    final passGateOpeningTools =
        SyscallCatalog.passGateOpeningToolNames(config.extensionCatalogEntries);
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
      onTurnCompleted: (result) {
        bootstrap._lastTurnEndedAt = effectiveClock();
        final eventBus = config.eventBus;
        if (eventBus != null && !eventBus.isDisposed) {
          try {
            eventBus.publishKernel(
              'kernel.turn.completed',
              <String, dynamic>{
                'sessionId': bootstrap.sessionId,
                'personaId':
                    roots.isBotMode ? (roots.personaId ?? 'default') : 'mode_a',
                'turnIndex': result.turnIndex,
                'ok': result.ok,
                'model': result.model?.canonicalId,
                'steps': result.steps,
                'toolCallsExecuted': result.toolCallsExecuted,
                'stopReason': result.stopReason.wireName,
                'suppressedPass': result.suppressedPass,
                'errorCode': result.error?.code.codeName,
                if (result.usage != null)
                  'usage': <String, dynamic>{
                    'promptTokens': result.usage!.promptTokens,
                    'completionTokens': result.usage!.completionTokens,
                    'totalTokens': result.usage!.totalTokens,
                    'cachedTokens': result.usage!.cachedTokens,
                    'cacheWriteTokens': result.usage!.cacheWriteTokens,
                    'cacheHitRate': result.usage!.cacheHitRate,
                    'durationMs': result.usage!.durationMs,
                  },
              },
            );
          } on Object catch (error) {
            stderr.writeln(
              '[kernel_bootstrap] failed to emit kernel.turn.completed: $error',
            );
          }
        }
      },
      passGateOpeningTools: passGateOpeningTools,
      opensPassGatePredicate: effectiveToolCallNormalizer == null
          ? null
          : (toolName, toolArgs) {
              final target = effectiveToolCallNormalizer
                  .inspectServiceTarget(toolName, toolArgs);
              return target?.spec.opensPassGateOnMutation ?? false;
            },
      toolCallNormalizer: effectiveToolCallNormalizer,
    );

    // 8. Register all active syscalls via single-source SyscallCatalog ([D-1916], [D-1919]).
    final activeDefinitions = <SyscallDefinition>[
      ...drivers.hostFsDriver.buildAllSyscallDefinitions(),
      ...drivers.jjDriver.buildAllSyscallDefinitions(),
      drivers.win32JobExecDriver.buildSyscallDefinition(),
      ...drivers.skillSyscallDriver.buildSyscallDefinitions(),
      buildWebSearchSyscallDefinition(backend: drivers.webSearchBackend),
      buildWebFetchSyscallDefinition(driver: drivers.webFetchDriver),
      buildMemPageinSyscallDefinition(
        hostFsDriver: drivers.hostFsDriver,
        jjDriver: drivers.jjDriver,
        freshnessChecker: drivers.pageFreshnessChecker,
        dirtySwapBackend: drivers.dirtySwapBackend,
        redactor: effectiveRedactor,
        skillSyscallDriver: drivers.skillSyscallDriver,
        mediaBlobStore: drivers.mediaBlobStore,
        contextIdProvider: drivers.contextIdProvider,
      ),
      if (enableStructuredStop)
        ...buildStructuredStopSyscallDefinitions(clock: effectiveClock),
    ];

    BootstrapCommitDriver? bootstrapCommitDriver;
    if (roots.isBotMode && !config.isGroupChatSession) {
      bootstrapCommitDriver = BootstrapCommitDriver(
        agentHomeDir: roots.agentHomeDir!,
        personaId: roots.personaId ?? 'default',
        jjDriver: drivers.jjDriver,
        onCommitted: () {
          bootstrap._pendingBootstrapTransition = true;
        },
      );
      activeDefinitions.add(bootstrapCommitDriver.buildSyscallDefinition());
    }

    if (workerHost != null) {
      activeDefinitions.addAll(
        buildProcessSyscallDefinitions(
          host: workerHost,
          processTable: processTable,
        ),
      );
    }

    activeDefinitions.add(
      buildLlmChatSyscallDefinition(
        router: drivers.llmRouter,
        auditLogger: drivers.auditLogger,
        projector: config.projector,
        contextWindowSource: drivers.contextWindowSource,
        freshnessChecker: drivers.pageFreshnessChecker,
        contextPager: drivers.contextPager,
        llmHooks: effectiveLlmHooks,
        onHookError: onHookError,
        executionQueue: config.providerExecutionQueue,
        retryPolicy: config.llmRetryPolicy,
        onRetry: config.onLlmRetry,
        mediaBlobStore: drivers.mediaBlobStore,
        contextIdProvider: drivers.contextIdProvider,
        visionCapabilityResolver: drivers.visionCapabilityResolver,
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

    final consultRunner = PersonaConsultRunner(
      executionRoots: roots,
      runPhaseProvider: () => bootstrap.runPhase,
      workspaceHostRootProvider: () => bootstrap.workspaceHostRoot,
      isConsultSession: config.isConsultSession,
      isGroupChatSession: config.isGroupChatSession,
      consultBudget: config.consultBudget ?? const PersonaConsultBudget(),
      onTeamEvent: config.onTeamEvent,
      consultConfigCustomizer: (baseConsult) {
        final derived = config
            .deriveChildSession(
              kind: DerivedSessionKind.personaConsult,
              workspaceHostRoot: baseConsult.workspaceHostRoot,
              agentHomeDir: baseConsult.agentHomeDir,
              personaId: baseConsult.personaId,
              executionRoots: baseConsult.executionRoots,
              runPhaseOverride: baseConsult.runPhaseOverride,
              sessionId: baseConsult.sessionId,
              systemInstruction: baseConsult.systemInstruction,
              leadCspace: baseConsult.leadCspace,
              quota: baseConsult.quota,
              maxStepsPerTurn: baseConsult.maxStepsPerTurn,
            )
            .copyWith(
              llmRouter: drivers.llmRouter,
              envLoader: drivers.envLoader,
              redactor: effectiveRedactor,
              execPolicy: effectiveExecPolicy,
              ollamaMetadataClient: drivers.ollamaMetadataClient,
              contextWindowSource: drivers.contextWindowSource,
              consultBudget: baseConsult.consultBudget,
              onTeamEvent: config.onTeamEvent,
              clock: effectiveClock,
            );
        if (effectiveServiceRegistry == null ||
            effectiveServiceRegistry.isEmpty) {
          return derived;
        }
        final consultRoots = derived.executionRoots ??
            ExecutionRoots(
              targetWorkspaceDir: derived.workspaceHostRoot,
              agentHomeDir: derived.agentHomeDir,
              personaId: derived.personaId,
              isTargetDerivedFromAgentHome: roots.isTargetDerivedFromAgentHome,
            );
        return effectiveServiceRegistry.applyReadOnlyIsolatedSessionContributions(
          derived,
          ServiceSessionCompilationContext(
            roots: consultRoots,
            stage: 1,
            isGroupChatSession: false,
            isConsultSession: true,
            sessionId: derived.sessionId,
            envLoader: drivers.envLoader,
            modelsConfig: drivers.modelPolicy.config,
            runPhaseOverride: derived.runPhaseOverride,
          ),
        );
      },
      clock: effectiveClock,
    );
    activeDefinitions.add(consultRunner.buildSyscallDefinition());
    activeDefinitions.addAll(
      buildServiceIpcSyscallDefinitions(
        resolverProvider: () => boundServiceResolver,
      ),
    );

    final definitionsByName = <String, SyscallDefinition>{
      for (final def in activeDefinitions) def.name: def,
    };
    SyscallCatalog.registerDefinitionsToGate(
      gate: syscallGate,
      ctx: SyscallRuntimeBindContext(
        isGroupChatSession: config.isGroupChatSession,
        definitions: activeDefinitions,
        definitionsByName: definitionsByName,
        extensionEntries: config.extensionCatalogEntries,
      ),
      extraSyscalls: config.extraSyscalls,
    );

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
      envLoader: drivers.envLoader,
      namespace: namespace,
      processTable: processTable,
      pcb: pcb,
      capHandle: defaultCapHandle,
      approvalGate: drivers.approvalGate,
      ioCapper: drivers.ioCapper,
      auditLogger: drivers.auditLogger,
      hostFsDriver: drivers.hostFsDriver,
      jjDriver: drivers.jjDriver,
      win32JobExecDriver: drivers.win32JobExecDriver,
      skillRegistry: skillRegistry,
      skillUsageTracker: skillUsageTracker,
      bootstrapCommitDriver: bootstrapCommitDriver,
      webSearchBackend: drivers.webSearchBackend,
      webFetchDriver: drivers.webFetchDriver,
      llmRouter: drivers.llmRouter,
      ollamaMetadataClient: drivers.ollamaMetadataClient,
      mediaBlobStore: drivers.mediaBlobStore,
      visionCapabilityResolver: drivers.visionCapabilityResolver,
      contextWindowSource: drivers.contextWindowSource,
      pageFreshnessChecker: drivers.pageFreshnessChecker,
      contextPager: drivers.contextPager,
      syscallGate: syscallGate,
      modelResolver: modelResolver,
      reasoningEffortResolver: reasoningEffortResolver,
      leadAgent: leadAgent,
      processRunner: processRunner,
      quotaLedger: effectiveQuotaLedger,
      modelPolicy: drivers.modelPolicy,
      modelPolicySourcePath: drivers.modelPolicySourcePath,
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
      dirtySwapBackend: drivers.dirtySwapBackend,
      serviceRegistry: effectiveServiceRegistry,
      toolCallNormalizer: effectiveToolCallNormalizer,
      isConsultSession: config.isConsultSession,
      isGroupChatSession: config.isGroupChatSession,
      hasExplicitCustomLeadCspace: config.leadCspace != null,
      extraServiceCapabilities: config.extraServiceCapabilities,
      extensionCatalogEntries: config.extensionCatalogEntries,
      extraBotHomeReadOnlySubpaths: config.extraBotHomeReadOnlySubpaths,
      extraBotHomeWritableExceptionSubpaths:
          config.extraBotHomeWritableExceptionSubpaths,
      extraStage3ToolBullets: config.extraStage3ToolBullets,
      customPostWorkerHint: config.customPostWorkerHint,
      extraGroupChatActionHints: config.extraGroupChatActionHints,
      initialMcpServers: config.mcpServers,
      ownedClosers: drivers.ownedClosers,
      isolatedReadOnlyChildConfigFactory: ({
        required ExecutionRoots childRoots,
        required String childSessionId,
        required String childContextId,
        required ResourceQuota quota,
        required int maxStepsPerTurn,
        String? systemInstruction,
        bool isGroupChatSession = true,
      }) {
        const readOnlyCapHandle = CapHandle('cap_workspace_rw');
        final readOnlyCspace = CapabilityTable()
          ..grant(
            CapabilityEntry(
              handle: readOnlyCapHandle,
              resourceScope: '/workspace',
              rights: const <CapRight>{
                CapRight.read,
                CapRight.vcsRead,
                CapRight.llmInfer,
                CapRight.memManage,
              },
            ),
          );
        final derived = config
            .deriveChildSession(
              kind: DerivedSessionKind.personaConsult,
              workspaceHostRoot: childRoots.targetWorkspaceDir,
              agentHomeDir: childRoots.agentHomeDir,
              personaId: childRoots.personaId,
              executionRoots: childRoots,
              runPhaseOverride: SessionRunPhase.task,
              sessionId: childSessionId,
              systemInstruction: systemInstruction,
              leadCspace: readOnlyCspace,
              quota: quota,
              maxStepsPerTurn: maxStepsPerTurn,
              clearStartupReasoningEffort: true,
              sessionContextIdProvider: () => childContextId,
            )
            .copyWith(
              isGroupChatSession: isGroupChatSession,
              llmRouter: drivers.llmRouter,
              envLoader: drivers.envLoader,
              redactor: effectiveRedactor,
              execPolicy: effectiveExecPolicy,
              ollamaMetadataClient: drivers.ollamaMetadataClient,
              contextWindowSource: drivers.contextWindowSource,
              clock: effectiveClock,
            );
        if (effectiveServiceRegistry == null ||
            effectiveServiceRegistry.isEmpty) {
          return derived;
        }
        return effectiveServiceRegistry.applyReadOnlyIsolatedSessionContributions(
          derived,
          ServiceSessionCompilationContext(
            roots: childRoots,
            stage: 1,
            isGroupChatSession: isGroupChatSession,
            isConsultSession: true,
            sessionId: childSessionId,
            sessionKey: SessionKey(
              personaId: childRoots.personaId ?? 'default',
              contextId: childContextId,
            ),
            envLoader: drivers.envLoader,
            modelsConfig: drivers.modelPolicy.config,
            runPhaseOverride: SessionRunPhase.task,
          ),
        );
      },
    );

    // Runtime syscall builders are evaluated only after construction completes
    // ([D-2007], RV-003): duplicate live registrations fail closed.
    final registeredRuntimeNames = <String>{
      SyscallGate.requestApprovalSyscallName,
      for (final def in activeDefinitions) def.name,
      for (final def in config.extraSyscalls) def.name,
    };
    final extensionEntryByName = <String, SyscallCatalogEntry>{
      for (final entry in config.extensionCatalogEntries) entry.name: entry,
    };
    for (final builder in config.runtimeSyscallBuilders) {
      for (final def in builder(bootstrap)) {
        final extensionEntry = extensionEntryByName[def.name];
        if (config.isGroupChatSession &&
            extensionEntry != null &&
            !extensionEntry.exposure.allowedInGroupChat) {
          continue;
        }
        if (!registeredRuntimeNames.add(def.name)) {
          throw StateError(
            'Duplicate runtime syscall registration: "${def.name}".',
          );
        }
        bootstrap.syscallGate.registerSyscall(def);
      }
    }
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
      enableStructuredStopSyscalls: _rawEnableStructuredStopSyscalls,
      isConsultSession: _isConsultSession,
      isGroupChatSession: _isGroupChatSession,
      extraToolSchemas: _extraToolSchemas,
      extraServiceCapabilities: _extraServiceCapabilities,
      extensionCatalogEntries: _extensionCatalogEntries,
      extraBotHomeReadOnlySubpaths: _extraBotHomeReadOnlySubpaths,
      extraBotHomeWritableExceptionSubpaths:
          _extraBotHomeWritableExceptionSubpaths,
      extraStage3ToolBullets: _extraStage3ToolBullets,
      customPostWorkerHint: _customPostWorkerHint,
      extraGroupChatActionHints: _extraGroupChatActionHints,
      promoteServiceCapabilitiesOnCustomCspace:
          !_hasExplicitCustomLeadCspace,
      serviceRegistry: _serviceRegistry,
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

  /// Derives a strictly isolated, read-only child [KernelBootstrapConfig] that
  /// inherits this session's LLM router, `ProviderExecutionQueue`, `JjRepositoryLockRegistry`,
  /// model/exec policies, redactor, skills directories, and clock while clearing
  /// Ring 1 service registrations/capabilities and enforcing `isConsultSession: true`
  /// plus [isGroupChatSession] (defaults to `true`; [D-2709]).
  KernelBootstrapConfig deriveIsolatedReadOnlyChildConfig({
    required ExecutionRoots childRoots,
    required String childSessionId,
    required String childContextId,
    required ResourceQuota quota,
    required int maxStepsPerTurn,
    String? systemInstruction,
    bool isGroupChatSession = true,
  }) =>
      _isolatedReadOnlyChildConfigFactory(
        childRoots: childRoots,
        childSessionId: childSessionId,
        childContextId: childContextId,
        quota: quota,
        maxStepsPerTurn: maxStepsPerTurn,
        systemInstruction: systemInstruction,
        isGroupChatSession: isGroupChatSession,
      );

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
