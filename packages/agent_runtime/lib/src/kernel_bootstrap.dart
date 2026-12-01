import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
// ignore: depend_on_referenced_packages
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import 'board_coordinator.dart';
import 'isolate_worker_host.dart';
import 'persona_board_syscalls.dart';
import 'process_runner.dart';
import 'process_syscalls.dart';
import 'prompts/agent_prompts.dart';
import 'skill_usage_tracker_hook.dart';
import 'stacked_task_manager.dart';
import 'structured_stop_syscalls.dart';
import 'sub_agent_worker.dart';

/// Structured exception thrown when [KernelBootstrap.create] fails validation (e.g., invalid roots or persona manifest).
class KernelBootstrapException implements Exception {
  const KernelBootstrapException(this.error);

  final SyscallError error;

  @override
  String toString() =>
      'KernelBootstrapException(${error.code.codeName}: ${error.reason}): ${error.message}';
}

/// Phase-aware VFS ACL policy computed for a session's [ExecutionRoots] and [SessionRunPhase] ([D-804] §3.2, [D-904]).
class VfsAclPolicy {
  VfsAclPolicy({
    List<String> deniedSubpaths = const <String>[],
    List<String> readOnlySubpaths = const <String>[],
    List<String> readOnlyExceptionSubpaths = const <String>[],
    List<String>? allowedWorkspaceSubpaths,
  })  : deniedSubpaths = List<String>.unmodifiable(deniedSubpaths),
        readOnlySubpaths = List<String>.unmodifiable(readOnlySubpaths),
        readOnlyExceptionSubpaths =
            List<String>.unmodifiable(readOnlyExceptionSubpaths),
        allowedWorkspaceSubpaths = allowedWorkspaceSubpaths == null
            ? null
            : List<String>.unmodifiable(allowedWorkspaceSubpaths);

  final List<String> deniedSubpaths;
  final List<String> readOnlySubpaths;
  final List<String> readOnlyExceptionSubpaths;
  final List<String>? allowedWorkspaceSubpaths;
}

/// Deterministic builder for phase-specific `VfsNamespace` multi-layer ACL boundaries ([D-804] §3.2, [D-904]).
final class VfsAclPolicyBuilder {
  const VfsAclPolicyBuilder._();

  /// Read-only Bot Home paths protected during Task Phase when working inside Bot Home (`isTargetDerivedFromAgentHome == true`).
  static const List<String> botHomeTaskReadOnlySubpaths = <String>[
    '/workspace/WORKSPACE.md',
    '/workspace/SOUL.md',
    '/workspace/AGENTS.md',
    '/workspace/MEMORY.md',
    '/workspace/journal',
    '/workspace/skills',
    '/workspace/shared/skills',
    '/workspace/profiles',
    '/workspace/board',
  ];

  /// Writable subpath patterns exempted from [botHomeTaskReadOnlySubpaths] during Task Phase ([D-904] §3.2).
  static const List<String> botHomeTaskReadOnlyExceptionSubpaths = <String>[
    '/workspace/board/cards/*/artifacts',
  ];

  /// Builds the [VfsAclPolicy] for [roots], [phase], and optional [manifest].
  static VfsAclPolicy build({
    required ExecutionRoots roots,
    required SessionRunPhase phase,
    PersonaManifest? manifest,
    bool isConsultSession = false,
  }) {
    // Mode A: no persona ACL restrictions.
    if (!roots.isBotMode) {
      return VfsAclPolicy();
    }

    // Bootstrap Phase: entire /workspace is read-only; only sys_persona_bootstrap_commit writes.
    if (phase == SessionRunPhase.bootstrap) {
      return VfsAclPolicy(
        readOnlySubpaths: const <String>['/workspace'],
      );
    }

    final agentHomeDir = roots.agentHomeDir!;
    final currentPersonaId = roots.personaId ?? 'default';

    // Short-lived `sys_ask_persona` consultation session: strictly read-only `/workspace`
    // (including zero write exceptions) while preserving cross-persona privacy boundaries ([D-909]).
    if (isConsultSession) {
      final denied = <String>[];
      if (roots.isTargetDerivedFromAgentHome) {
        for (final other in _discoverOtherPersonaIds(
          agentHomeDir: agentHomeDir,
          currentPersonaId: currentPersonaId,
        )) {
          denied.add('/workspace/profiles/$other/MEMORY.md');
          denied.add('/workspace/profiles/$other/journal');
        }
      }
      return VfsAclPolicy(
        deniedSubpaths: denied,
        readOnlySubpaths: const <String>['/workspace'],
      );
    }

    // Retrospective / Memory Consolidate Phase: isolate from other personas and block direct writes.
    if (phase == SessionRunPhase.retrospective ||
        phase == SessionRunPhase.memoryConsolidate) {
      final denied = <String>[];
      for (final other in _discoverOtherPersonaIds(
        agentHomeDir: agentHomeDir,
        currentPersonaId: currentPersonaId,
      )) {
        denied.add('/workspace/profiles/$other');
      }
      if (roots.mode == ExecutionMode.modeC) {
        denied.addAll(const <String>[
          '/workspace/MEMORY.md',
          '/workspace/journal',
          '/workspace/skills',
        ]);
      }
      return VfsAclPolicy(
        deniedSubpaths: denied,
        readOnlySubpaths: const <String>['/workspace'],
      );
    }

    // Task Phase
    final allowedSubpaths = _normalizeWritableSubpaths(
      manifest?.writableSubpaths,
    );

    if (!roots.isTargetDerivedFromAgentHome) {
      // External repository: no Bot Home files in /workspace; apply writableSubpaths attenuation if any.
      return VfsAclPolicy(
        allowedWorkspaceSubpaths: allowedSubpaths,
      );
    }

    // Bot Home (or derived .agent_os/ws/*): deny other personas' MEMORY.md & journal, protect Bot Home control files.
    final denied = <String>[];
    for (final other in _discoverOtherPersonaIds(
      agentHomeDir: agentHomeDir,
      currentPersonaId: currentPersonaId,
    )) {
      denied.add('/workspace/profiles/$other/MEMORY.md');
      denied.add('/workspace/profiles/$other/journal');
    }

    return VfsAclPolicy(
      deniedSubpaths: denied,
      readOnlySubpaths: botHomeTaskReadOnlySubpaths,
      readOnlyExceptionSubpaths: botHomeTaskReadOnlyExceptionSubpaths,
      allowedWorkspaceSubpaths: allowedSubpaths,
    );
  }

  static List<String> _discoverOtherPersonaIds({
    required String agentHomeDir,
    required String currentPersonaId,
  }) {
    final profilesDir = Directory(p.join(agentHomeDir, 'profiles'));
    if (!profilesDir.existsSync()) {
      return const <String>[];
    }
    final others = <String>[];
    try {
      for (final entity in profilesDir.listSync(followLinks: false)) {
        if (entity is! Directory && entity is! Link) {
          continue;
        }
        final name = p.basename(entity.path);
        if (name.isEmpty ||
            name == '.' ||
            name == '..' ||
            name.toLowerCase() == currentPersonaId.toLowerCase()) {
          continue;
        }
        if (ExecutionRoots.isValidPersonaId(name)) {
          others.add(name);
        }
      }
    } on FileSystemException {
      return const <String>[];
    }
    others.sort();
    return others;
  }

  static List<String>? _normalizeWritableSubpaths(List<String>? raw) {
    if (raw == null || raw.isEmpty) {
      return null;
    }
    final normalized = <String>[];
    for (final item in raw) {
      var trimmed = item.trim().replaceAll(r'\', '/');
      if (trimmed.isEmpty) {
        continue;
      }
      if (!trimmed.startsWith('/workspace')) {
        while (trimmed.startsWith('/')) {
          trimmed = trimmed.substring(1);
        }
        trimmed = trimmed.isEmpty ? '/workspace' : '/workspace/$trimmed';
      }
      normalized.add(trimmed);
    }
    return normalized.isEmpty ? null : normalized;
  }
}

/// Configuration options for [KernelBootstrap.create] ([D-001], [D-022], [D-802]..[D-818]).
class KernelBootstrapConfig {
  const KernelBootstrapConfig({
    required this.workspaceHostRoot,
    this.agentHomeDir,
    this.personaId,
    this.executionRoots,
    this.runPhaseOverride,
    this.sessionId,
    this.sessionUuid,
    this.startupModel,
    this.startupFallbackModel,
    this.startupReasoningEffort,
    this.systemInstruction,
    this.approvalHandler,
    this.hooks = const <SyscallHook>[],
    this.enableAntiGitHabitGuard = true,
    this.llmDrivers,
    this.llmRouter,
    this.envLoader,
    this.redactor,
    this.localOllamaBaseUrl,
    this.ollamaCloudBaseUrl,
    this.openRouterBaseUrl,
    this.openAiBaseUrl,
    this.geminiBaseUrl,
    this.nousPortalBaseUrl,
    this.openAiCompatBaseUrl,
    this.modelPolicy,
    this.execPolicy,
    this.onExecPolicyWarning,
    this.keepAlive = '15m',
    this.requestTimeout = const Duration(seconds: 120),
    this.ioCapConfig = const IoCapConfig(),
    this.quota = ResourceQuota.stage1Default,
    this.maxStepsPerTurn = 64,
    this.jjExecutable = 'jj',
    this.projector = const CanonicalIrProjector(),
    this.extraSyscalls = const <SyscallDefinition>[],
    this.extraToolSchemas = const <SyscallToolSchema>[],
    this.onLlmStreamEvent,
    this.onProcessLlmStreamEvent,
    this.contextWindowSource,
    this.contextWindowConfig = const ContextWindowConfig(),
    this.pagerWatermarkConfig = const PagerWatermarkConfig(),
    this.pageFreshnessChecker,
    this.onPagingReport,
    this.enableStage2Multiprocess = false,
    this.enableStage3Team = false,
    this.maxContextTokens,
    this.dirtySwapBackend,
    this.mcpServers = const <McpServerSpec>[],
    this.mcpServerManager,
    this.stackedTaskManager,
    this.childWorkerBackend,
    this.quotaLedger,
    this.leadCspace,
    this.maxActiveProcesses,
    this.skillsDirs = const <String>[],
    this.skillsDirEnv,
    this.llmHooks = const <LlmHook>[],
    this.txHooks = const <TxHook>[],
    this.webSearchBackend,
    this.repoLockRegistry,
    this.providerExecutionQueue,
    this.clock,
    this.contextReloadIdleThreshold = const Duration(minutes: 15),
    this.enableStructuredStopSyscalls = false,
    this.executionPriority = ExecutionPriority.normal,
    this.boardCoordinator,
    this.isConsultSession = false,
    this.consultBudget,
    this.onTeamEvent,
    this.jjWorkspaceName,
    this.jjWorkspaceRoot,
    this.initialJjTxContext,
    @visibleForTesting this.webFetchTransport,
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

  /// Explicit CLI `--model` override (Priority 3 in 6-stage [ModelResolver]).
  final String? startupModel;

  /// Daemon `--default-model` fallback (Priority 5 in 6-stage [ModelResolver], [D-807]).
  final String? startupFallbackModel;

  /// Explicit CLI `--reasoning-effort` override (Priority 3 in 6-stage [ReasoningEffortResolver], [D-1007]).
  final String? startupReasoningEffort;

  final String? systemInstruction;
  final ApprovalHandler? approvalHandler;
  final List<SyscallHook> hooks;
  final bool enableAntiGitHabitGuard;
  final Map<LlmProviderId, LlmDriver>? llmDrivers;
  final LlmRouter? llmRouter;
  final LlmEnvLoader? envLoader;
  final SecretRedactor? redactor;
  final String? localOllamaBaseUrl;
  final String? ollamaCloudBaseUrl;
  final String? openRouterBaseUrl;
  final String? openAiBaseUrl;
  final String? geminiBaseUrl;
  final String? nousPortalBaseUrl;
  final String? openAiCompatBaseUrl;
  final ModelPolicy? modelPolicy;
  final ExecPolicyConfig? execPolicy;
  final void Function(String message)? onExecPolicyWarning;
  final String keepAlive;
  final Duration requestTimeout;
  final IoCapConfig ioCapConfig;
  final ResourceQuota quota;
  final int maxStepsPerTurn;
  final String jjExecutable;
  final CanonicalIrProjector projector;
  final List<SyscallDefinition> extraSyscalls;
  final List<SyscallToolSchema> extraToolSchemas;
  final LlmStreamObserver? onLlmStreamEvent;
  final LlmPidStreamObserver? onProcessLlmStreamEvent;
  final ContextWindowSource? contextWindowSource;
  final ContextWindowConfig contextWindowConfig;
  final PagerWatermarkConfig pagerWatermarkConfig;
  final PageFreshnessChecker? pageFreshnessChecker;
  final PagingReportObserver? onPagingReport;
  final bool enableStage2Multiprocess;
  final bool enableStage3Team;
  final int? maxContextTokens;
  final DirtySwapBackend? dirtySwapBackend;
  final List<McpServerSpec> mcpServers;
  final McpServerManager? mcpServerManager;
  final StackedTaskManager? stackedTaskManager;
  final ChildWorkerBackend? childWorkerBackend;
  final QuotaLedger? quotaLedger;
  final CapabilityTable? leadCspace;
  final int? maxActiveProcesses;

  /// Repeatable `--skills-dir <path>` directories in priority order ([D-203], [D-219], [D-806]).
  final List<String> skillsDirs;

  /// Optional override for `AGENT_OS_SKILLS_DIR` environment value ([D-203], [D-219], [D-806]).
  final String? skillsDirEnv;

  /// Pre/Post LLM hooks invoked in FIFO order around `sys_llm_chat` ([D-203], [D-220]).
  final List<LlmHook> llmHooks;

  /// Stage 3.5 transaction hooks invoked in FIFO order before `sys_tx_squash` approval ([D-202], [D-220]).
  final List<TxHook> txHooks;

  /// Optional custom [WebSearchBackend] (defaults to [OllamaWebSearchBackend], [D-216]).
  final WebSearchBackend? webSearchBackend;

  /// Daemon-shared `.jj/repo` lock registry ([D-813]).
  final JjRepositoryLockRegistry? repoLockRegistry;

  /// Daemon-shared provider priority execution queue ([D-816], `TA-01`).
  final ProviderExecutionQueue? providerExecutionQueue;

  /// Injectable clock for deterministic generation reload & structured stop timestamps (`TA-03`).
  final DateTime Function()? clock;

  /// Idle duration threshold before pending context updates trigger a Segment 0 generation reload ([D-805]).
  final Duration contextReloadIdleThreshold;

  /// Explicitly enables `sys_request_input` / `sys_report_blocked` even in Mode A ([D-817]).
  final bool enableStructuredStopSyscalls;

  /// Initial [ExecutionPriority] assigned to the LeadAgent PCB ([D-816]).
  final ExecutionPriority executionPriority;

  /// Optional daemon-shared [BoardCoordinator] backing `sys_dispatch_card`, `sys_board_transition`,
  /// and `card:*` trajectory capture ([D-905], [D-909], [D-911]).
  final BoardCoordinator? boardCoordinator;

  /// When `true`, constructs a strictly read-only short-lived `sys_ask_persona` consultation session ([D-909]).
  final bool isConsultSession;

  /// Optional consultation mini-bucket budget override ([D-908] §7.2).
  final PersonaConsultBudget? consultBudget;

  /// Optional callback notified on `sys_ask_persona` / `sys_dispatch_card` team collaboration events ([D-914]).
  final void Function(TeamEvent event)? onTeamEvent;

  /// Optional isolated Jujutsu workspace name bound to the LeadAgent PCB (e.g. `ws-card-<cardId>`; [D-905]).
  final String? jjWorkspaceName;

  /// Optional isolated Jujutsu workspace host directory bound to the LeadAgent PCB ([D-905]).
  final String? jjWorkspaceRoot;

  /// Optional initial [JjTxContext] seed for isolated card/task sessions ([D-905]).
  final JjTxContext? initialJjTxContext;

  /// Test-only [WebFetchTransport] DI hook for Layer B injection tests ([D-205]).
  ///
  /// Production callers MUST leave this `null` so [PinnedHttpWebFetchTransport] is always used.
  final WebFetchTransport? webFetchTransport;

  /// Returns a copy of this config with selected fields overridden.
  KernelBootstrapConfig copyWith({
    String? workspaceHostRoot,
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
    List<SyscallHook>? hooks,
    bool? enableStage2Multiprocess,
    bool? enableStage3Team,
    StackedTaskManager? stackedTaskManager,
    BoardCoordinator? boardCoordinator,
    bool? isConsultSession,
    PersonaConsultBudget? consultBudget,
    void Function(TeamEvent event)? onTeamEvent,
    String? jjWorkspaceName,
    String? jjWorkspaceRoot,
    JjTxContext? initialJjTxContext,
    ResourceQuota? quota,
    int? maxStepsPerTurn,
    ExecutionPriority? executionPriority,
    bool? enableStructuredStopSyscalls,
  }) {
    return KernelBootstrapConfig(
      workspaceHostRoot: workspaceHostRoot ?? this.workspaceHostRoot,
      agentHomeDir: agentHomeDir ?? this.agentHomeDir,
      personaId: personaId ?? this.personaId,
      executionRoots: executionRoots ?? this.executionRoots,
      runPhaseOverride: runPhaseOverride ?? this.runPhaseOverride,
      sessionId: sessionId ?? this.sessionId,
      sessionUuid: sessionUuid ?? this.sessionUuid,
      startupModel: startupModel ?? this.startupModel,
      startupFallbackModel: startupFallbackModel ?? this.startupFallbackModel,
      startupReasoningEffort:
          startupReasoningEffort ?? this.startupReasoningEffort,
      systemInstruction: systemInstruction ?? this.systemInstruction,
      approvalHandler: approvalHandler ?? this.approvalHandler,
      hooks: hooks ?? this.hooks,
      enableAntiGitHabitGuard: enableAntiGitHabitGuard,
      llmDrivers: llmDrivers,
      llmRouter: llmRouter,
      envLoader: envLoader,
      redactor: redactor,
      localOllamaBaseUrl: localOllamaBaseUrl,
      ollamaCloudBaseUrl: ollamaCloudBaseUrl,
      openRouterBaseUrl: openRouterBaseUrl,
      openAiBaseUrl: openAiBaseUrl,
      geminiBaseUrl: geminiBaseUrl,
      nousPortalBaseUrl: nousPortalBaseUrl,
      openAiCompatBaseUrl: openAiCompatBaseUrl,
      modelPolicy: modelPolicy,
      execPolicy: execPolicy,
      onExecPolicyWarning: onExecPolicyWarning,
      keepAlive: keepAlive,
      requestTimeout: requestTimeout,
      ioCapConfig: ioCapConfig,
      quota: quota ?? this.quota,
      maxStepsPerTurn: maxStepsPerTurn ?? this.maxStepsPerTurn,
      jjExecutable: jjExecutable,
      projector: projector,
      extraSyscalls: extraSyscalls,
      extraToolSchemas: extraToolSchemas,
      onLlmStreamEvent: onLlmStreamEvent,
      onProcessLlmStreamEvent: onProcessLlmStreamEvent,
      contextWindowSource: contextWindowSource,
      contextWindowConfig: contextWindowConfig,
      pagerWatermarkConfig: pagerWatermarkConfig,
      pageFreshnessChecker: pageFreshnessChecker,
      onPagingReport: onPagingReport,
      enableStage2Multiprocess:
          enableStage2Multiprocess ?? this.enableStage2Multiprocess,
      enableStage3Team: enableStage3Team ?? this.enableStage3Team,
      maxContextTokens: maxContextTokens,
      dirtySwapBackend: dirtySwapBackend,
      mcpServers: mcpServers,
      mcpServerManager: mcpServerManager,
      stackedTaskManager: stackedTaskManager ?? this.stackedTaskManager,
      childWorkerBackend: childWorkerBackend,
      quotaLedger: quotaLedger,
      leadCspace: leadCspace,
      maxActiveProcesses: maxActiveProcesses,
      skillsDirs: skillsDirs,
      skillsDirEnv: skillsDirEnv,
      llmHooks: llmHooks,
      txHooks: txHooks,
      webSearchBackend: webSearchBackend,
      repoLockRegistry: repoLockRegistry,
      providerExecutionQueue: providerExecutionQueue,
      clock: clock,
      contextReloadIdleThreshold: contextReloadIdleThreshold,
      enableStructuredStopSyscalls:
          enableStructuredStopSyscalls ?? this.enableStructuredStopSyscalls,
      executionPriority: executionPriority ?? this.executionPriority,
      boardCoordinator: boardCoordinator ?? this.boardCoordinator,
      isConsultSession: isConsultSession ?? this.isConsultSession,
      consultBudget: consultBudget ?? this.consultBudget,
      onTeamEvent: onTeamEvent ?? this.onTeamEvent,
      jjWorkspaceName: jjWorkspaceName ?? this.jjWorkspaceName,
      jjWorkspaceRoot: jjWorkspaceRoot ?? this.jjWorkspaceRoot,
      initialJjTxContext: initialJjTxContext ?? this.initialJjTxContext,
      webFetchTransport: webFetchTransport,
    );
  }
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
    required List<String> execRuleSummaries,
    required List<String> subprocessApprovalProfileNames,
    required List<String> skillsDirs,
    required String? skillsDirEnv,
    required String? customSystemInstruction,
    required bool isStage2Multiprocess,
    required bool isStage3Team,
    required bool enableStructuredStopSyscalls,
    required List<SyscallToolSchema> extraToolSchemas,
    this.bootstrapCommitDriver,
    this.workerHost,
    this.dirtySwapBackend,
    this.mcpServerManager,
    this.stackedTaskManager,
    this.boardCoordinator,
    bool isConsultSession = false,
    bool ownsStackedTaskManager = true,
    List<McpServerSpec> initialMcpServers = const <McpServerSpec>[],
    required List<FutureOr<void> Function()> ownedClosers,
  })  : _runPhase = runPhase,
        _personaManifest = personaManifest,
        _contextSnapshot = contextSnapshot,
        _namespace = namespace,
        _skillRegistry = skillRegistry,
        _stage = stage,
        _execRuleSummaries = List<String>.unmodifiable(execRuleSummaries),
        _subprocessApprovalProfileNames =
            List<String>.unmodifiable(subprocessApprovalProfileNames),
        _skillsDirs = List<String>.unmodifiable(skillsDirs),
        _skillsDirEnv = skillsDirEnv,
        _customSystemInstruction = customSystemInstruction,
        _isStage2Multiprocess = isStage2Multiprocess,
        _isStage3Team = isStage3Team,
        _enableStructuredStopSyscalls = enableStructuredStopSyscalls,
        _isConsultSession = isConsultSession,
        _extraToolSchemas = List<SyscallToolSchema>.unmodifiable(extraToolSchemas),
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

  final int _stage;
  final List<String> _execRuleSummaries;
  final List<String> _subprocessApprovalProfileNames;
  final List<String> _skillsDirs;
  final String? _skillsDirEnv;
  final String? _customSystemInstruction;
  final bool _isStage2Multiprocess;
  final bool _isStage3Team;
  final bool _enableStructuredStopSyscalls;
  final bool _isConsultSession;
  final List<SyscallToolSchema> _extraToolSchemas;
  final bool _ownsStackedTaskManager;
  final List<McpServerSpec> _initialMcpServers;
  final List<FutureOr<void> Function()> _ownedClosers;

  /// Whether this bootstrap represents a short-lived read-only `sys_ask_persona` session.
  bool get isConsultSession => _isConsultSession;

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

    // 2. Load PersonaContext & ProjectRules ([D-805], [D-812]).
    final PersonaContextBundle personaBundle;
    if (roots.isBotMode) {
      final bundleRes = const PersonaContextLoader().load(roots);
      if (!bundleRes.ok) {
        throw KernelBootstrapException(bundleRes.error!);
      }
      personaBundle = bundleRes.value!;
    } else {
      personaBundle = const PersonaContextBundle();
    }

    final SessionRunPhase initialRunPhase;
    if (config.runPhaseOverride != null) {
      initialRunPhase = config.runPhaseOverride!;
    } else if (roots.mode == ExecutionMode.modeB && !personaBundle.hasSoulMd) {
      initialRunPhase = SessionRunPhase.bootstrap;
    } else {
      initialRunPhase = SessionRunPhase.task;
    }

    final projectRulesSlot = const ProjectRulesLoader().load(roots);

    // 3. Load 5-tier SKILL.md manifests with Run-local snapshot capture ([D-806]).
    final skillLoader = SkillDirectoryLoader(
      onWarning: (msg) => stderr.writeln('[agent_os_skills] $msg'),
    );
    final skillRegistry = skillLoader.loadForExecutionRoots(
      executionRoots: roots,
      cliSkillsDirs: config.skillsDirs,
      envSkillsDir: config.skillsDirEnv,
      captureSnapshot: true,
    );

    // 4. Build phase-specific VfsNamespace multi-layer ACL ([D-804], [D-904], [D-909]).
    final aclPolicy = VfsAclPolicyBuilder.build(
      roots: roots,
      phase: initialRunPhase,
      manifest: personaBundle.manifest,
      isConsultSession: config.isConsultSession,
    );
    final namespace = VfsNamespace(
      workspaceHostRoot: roots.targetWorkspaceDir,
      skillsMount: skillRegistry,
      deniedSubpaths: aclPolicy.deniedSubpaths,
      readOnlySubpaths: aclPolicy.readOnlySubpaths,
      readOnlyExceptionSubpaths: aclPolicy.readOnlyExceptionSubpaths,
      allowedWorkspaceSubpaths: aclPolicy.allowedWorkspaceSubpaths,
    );

    // 5. Unify stateRootDir (Bot Home in Mode B/C, targetWorkspaceDir in Mode A; [D-803] §2.2).
    final stateRootDir = roots.isBotMode
        ? roots.stateRootDir
        : namespace.workspaceHostRoot!;

    // Initialize AuditLogger early so `.agent_os/.gitignore` exists before any `jj` command ([D-003], [D-803]).
    final auditLogger = AuditLogger(
      workspaceHostRoot: stateRootDir,
      sessionId: effectiveSessionId,
      redactor: effectiveRedactor,
      personaId: roots.isBotMode ? roots.personaId : null,
      targetWorkspaceDir: roots.isBotMode ? roots.targetWorkspaceDir : null,
    );

    final effectiveEnvLoader = config.envLoader ??
        LlmEnvLoader(
          sessionCwd: namespace.workspaceHostRoot,
          agentHomeDir: roots.agentHomeDir,
          redactor: effectiveRedactor,
        );

    final ExecPolicyConfig effectiveExecPolicy;
    if (config.execPolicy != null) {
      effectiveExecPolicy = config.execPolicy!;
    } else {
      final execPolicyLoadResult = ExecPolicyConfigLoader(
        sessionCwd: namespace.workspaceHostRoot,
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
    final subprocessApprovalProfileNames = subprocessApprovalProfiles
        .map((profile) => profile.wireValue)
        .toList(growable: false)
      ..sort();

    final ioCapper = IoPayloadCapper(
      config: config.ioCapConfig,
      workspaceHostRoot: stateRootDir,
    );

    final approvalGate = ApprovalGate(
      handler: config.approvalHandler ?? PolicyApprovalHandler.alwaysAllow(),
    );

    final isStage3Team = config.enableStage3Team;
    final isStage2Multiprocess = config.enableStage2Multiprocess ||
        isStage3Team ||
        config.quota.maxChildProcesses > 0;
    final stage = isStage3Team ? 3 : (isStage2Multiprocess ? 2 : 1);
    final effectiveQuota = (isStage2Multiprocess &&
            config.quota.maxChildProcesses == 0)
        ? ResourceQuota.stage2Default
        : config.quota;
    final effectiveQuotaLedger = config.quotaLedger ?? QuotaLedger();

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

    const defaultCapHandle = CapHandle('cap_workspace_rw');
    final CapabilityTable baseCspace;
    if (config.leadCspace != null) {
      baseCspace = config.leadCspace!;
    } else if (isStage3Team) {
      baseCspace = CapabilityTable.stage3LeadAgent(
        workspaceHandle: defaultCapHandle,
      );
    } else if (isStage2Multiprocess) {
      baseCspace = CapabilityTable.stage2LeadAgent(
        workspaceHandle: defaultCapHandle,
      );
    } else {
      baseCspace = CapabilityTable.stage1LeadAgent(handle: defaultCapHandle);
      final baseEntry = baseCspace.lookup(defaultCapHandle)!;
      baseCspace.grant(
        CapabilityEntry(
          handle: defaultCapHandle,
          resourceScope: baseEntry.resourceScope,
          rights: <CapRight>{
            ...baseEntry.rights,
            CapRight.memManage,
          },
        ),
      );
    }

    final enableStructuredStop = !config.isConsultSession &&
        (config.enableStructuredStopSyscalls ||
            (roots.isBotMode &&
                (initialRunPhase == SessionRunPhase.task ||
                    initialRunPhase == SessionRunPhase.bootstrap)));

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

    final tempPcbForFilter = ProcessControlBlock(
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
        systemInstruction: PinnedSystemInstruction(
          instruction: '',
          tools: const <SyscallToolSchema>[],
        ),
      ),
      executionPriority: config.executionPriority,
    );

    final allToolSchemas = _buildAllToolSchemasForPhase(
      roots: roots,
      phase: initialRunPhase,
      isStage2Multiprocess: isStage2Multiprocess,
      isStage3Team: isStage3Team,
      hasMcpManager: effectiveMcpManager != null,
      hasStackedTaskManager: config.stackedTaskManager != null,
      execPolicy: effectiveExecPolicy,
      skillRegistry: skillRegistry,
      enableStructuredStop: enableStructuredStop,
      isConsultSession: config.isConsultSession,
      extraToolSchemas: config.extraToolSchemas,
    );

    final alwaysExposeSkills =
        roots.isBotMode && initialRunPhase == SessionRunPhase.task;
    final leadToolSchemas = (isStage2Multiprocess ||
            initialRunPhase == SessionRunPhase.bootstrap ||
            config.isConsultSession)
        ? filterToolSchemasForPcb(
            pcb: tempPcbForFilter,
            allSchemas: allToolSchemas,
            alwaysExposeSkillReadTools: alwaysExposeSkills,
            isConsultSession: config.isConsultSession,
          )
        : allToolSchemas;

    // 6. Compile Segment 0 with 6-slot ContextAssembler ([D-805], [D-818]).
    final initialSnapshot = _assembleContextSnapshot(
      roots: roots,
      phase: initialRunPhase,
      stage: stage,
      customSystemInstruction: config.systemInstruction,
      execRuleSummaries: execRuleSummaries,
      subprocessApprovalProfileNames: subprocessApprovalProfileNames,
      personaBundle: personaBundle,
      projectRulesSlot: projectRulesSlot,
      skillRegistry: skillRegistry,
      cspace: baseCspace,
      namespace: namespace,
      generation: 1,
    );

    final pinnedSystem = PinnedSystemInstruction(
      instruction: initialSnapshot.compiledInstruction,
      tools: leadToolSchemas,
    );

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

    // 7. Wire shared JjRepositoryLockRegistry mutex ([D-813]).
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
    final hostFsDriver = HostFsDriver(
      namespace: namespace,
      ensureActiveTransaction: jjDriver.ensureActiveTransaction,
      syncWorkingCopySnapshot: jjDriver.syncWorkingCopySnapshot,
      currentCommitIdProvider: jjDriver.getCurrentCommitIdNonDestructive,
      ensureActiveTransactionForPcb: jjDriver.ensureActiveTransactionForPcb,
      syncWorkingCopySnapshotForPcb: jjDriver.syncWorkingCopySnapshotForPcb,
      currentCommitIdForPcbProvider: jjDriver.getCurrentCommitIdForPcb,
    );
    final win32JobExecDriver = Win32JobExecDriver(
      namespace: namespace,
      ensureActiveTransaction: jjDriver.ensureActiveTransaction,
      syncWorkingCopySnapshot: jjDriver.syncWorkingCopySnapshot,
      ensureActiveTransactionForPcb: jjDriver.ensureActiveTransactionForPcb,
      syncWorkingCopySnapshotForPcb: jjDriver.syncWorkingCopySnapshotForPcb,
      ioCapper: ioCapper,
      classifier: SysExecClassifier(
        namespace: namespace,
        policy: effectiveExecPolicy,
      ),
    );

    // 8. Load 2-layer ModelPolicy ([D-803], [D-807]).
    final ModelsConfigLoadResult? loadedModelsConfig =
        config.modelPolicy == null
            ? ModelsConfigLoader(
                sessionCwd: namespace.workspaceHostRoot,
                agentHomeDir: roots.agentHomeDir,
              ).load()
            : null;
    final effectiveModelPolicy = config.modelPolicy ??
        ModelPolicy(
          config: loadedModelsConfig!.config,
          envLoader: effectiveEnvLoader,
          explicitOpenAiCompatBaseUrl: config.openAiCompatBaseUrl,
        );
    final modelPolicySourcePath = loadedModelsConfig?.sourcePath;
    final resolvedOpenAiCompatBaseUrl =
        _normalizeNonEmpty(config.openAiCompatBaseUrl) ??
            effectiveModelPolicy.resolveOpenAiCompatBaseUrl();

    final ownedClosers = <FutureOr<void> Function()>[];
    final LlmRouter effectiveRouter;
    if (config.llmRouter != null) {
      effectiveRouter = config.llmRouter!;
    } else {
      final drivers = <LlmProviderId, LlmDriver>{};

      void registerDefaultDriver(
        LlmProviderId id,
        LlmDriver Function() buildDefault,
      ) {
        final injected = config.llmDrivers?[id];
        if (injected != null) {
          drivers[id] = injected;
          return;
        }
        final created = buildDefault();
        drivers[id] = created;
        if (created is OllamaDriver) {
          ownedClosers.add(created.close);
        } else if (created is OpenAiCompatDriver) {
          ownedClosers.add(created.close);
        } else if (created is OpenAiDriver) {
          ownedClosers.add(created.close);
        } else if (created is GeminiDriver) {
          ownedClosers.add(created.dispose);
        }
      }

      registerDefaultDriver(
        LlmProviderId.localOllama,
        () => OllamaDriver.local(
          baseUrl: config.localOllamaBaseUrl,
          envLoader: effectiveEnvLoader,
          redactor: effectiveRedactor,
          keepAlive: config.keepAlive,
          requestTimeout: config.requestTimeout,
        ),
      );
      registerDefaultDriver(
        LlmProviderId.ollamaCloud,
        () => OllamaDriver.cloud(
          baseUrl: config.ollamaCloudBaseUrl,
          envLoader: effectiveEnvLoader,
          redactor: effectiveRedactor,
          keepAlive: config.keepAlive,
          requestTimeout: config.requestTimeout,
        ),
      );
      registerDefaultDriver(
        LlmProviderId.openRouter,
        () => OpenRouterDriver(
          baseUrl: config.openRouterBaseUrl,
          envLoader: effectiveEnvLoader,
          redactor: effectiveRedactor,
          requestTimeout: config.requestTimeout,
        ),
      );
      registerDefaultDriver(
        LlmProviderId.openai,
        () => OpenAiDriver(
          baseUrl: config.openAiBaseUrl,
          envLoader: effectiveEnvLoader,
          redactor: effectiveRedactor,
          requestTimeout: config.requestTimeout,
        ),
      );
      registerDefaultDriver(
        LlmProviderId.gemini,
        () => GeminiDriver(
          baseUrl: config.geminiBaseUrl,
          envLoader: effectiveEnvLoader,
          redactor: effectiveRedactor,
          requestTimeout: config.requestTimeout,
        ),
      );
      registerDefaultDriver(
        LlmProviderId.nousPortal,
        () => NousPortalDriver(
          baseUrl: config.nousPortalBaseUrl,
          envLoader: effectiveEnvLoader,
          redactor: effectiveRedactor,
          requestTimeout: config.requestTimeout,
        ),
      );
      registerDefaultDriver(
        LlmProviderId.openaiCompat,
        () => LocalOpenAiCompatDriver(
          baseUrl: resolvedOpenAiCompatBaseUrl,
          envLoader: effectiveEnvLoader,
          redactor: effectiveRedactor,
          requestTimeout: config.requestTimeout,
        ),
      );

      effectiveRouter = LlmRouter(
        drivers: drivers,
        executionQueue: config.providerExecutionQueue,
      );
    }

    // 9. Register SkillUsageTrackerHook ([D-806] §5.4).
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
      jjAuditInfoProvider: jjDriver.getAuditInfo,
      jjProcessAuditInfoProvider: jjDriver.getAuditInfoForProcess,
    );

    // 10. 6-stage ModelResolver ([D-807]) and ReasoningEffortResolver ([D-1007]).
    final modelResolver = ModelResolver(
      cliExplicitModel: config.startupModel,
      personaPreferredModel: personaBundle.manifest?.preferredModel,
      personaFallbackModel: personaBundle.manifest?.fallbackModel,
      startupFallbackModel: config.startupFallbackModel,
      modelValidator: config.modelPolicy?.validateModel,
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
        toolSchemaProvider: (childPcb) => filterToolSchemasForPcb(
          pcb: childPcb,
          allSchemas: _buildAllToolSchemasForPhase(
            roots: roots,
            phase: bootstrap.runPhase,
            isStage2Multiprocess: isStage2Multiprocess,
            isStage3Team: isStage3Team,
            hasMcpManager: effectiveMcpManager != null,
            hasStackedTaskManager: config.stackedTaskManager != null,
            execPolicy: effectiveExecPolicy,
            skillRegistry: bootstrap.skillRegistry,
            enableStructuredStop: enableStructuredStop,
            isConsultSession: config.isConsultSession,
            extraToolSchemas: config.extraToolSchemas,
          ),
          alwaysExposeSkillReadTools:
              roots.isBotMode && bootstrap.runPhase == SessionRunPhase.task,
          isConsultSession: config.isConsultSession,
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
            localProbeTimeout: config.contextWindowConfig.localProbeTimeout,
            remoteProbeTimeout: config.contextWindowConfig.remoteProbeTimeout,
          )
        : config.contextWindowConfig;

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

    final ContextWindowSource effectiveWindowSource;
    if (config.contextWindowSource != null) {
      effectiveWindowSource = config.contextWindowSource!;
    } else {
      final resolver = ContextWindowResolver(
        config: effectiveWindowConfig,
        localOllamaBaseUrl: config.localOllamaBaseUrl,
        ollamaCloudBaseUrl: config.ollamaCloudBaseUrl,
        openRouterBaseUrl: config.openRouterBaseUrl,
        openAiBaseUrl: config.openAiBaseUrl,
        geminiBaseUrl: config.geminiBaseUrl,
        nousPortalBaseUrl: config.nousPortalBaseUrl,
        openAiCompatBaseUrl: resolvedOpenAiCompatBaseUrl,
        envLoader: effectiveEnvLoader,
        redactor: effectiveRedactor,
      );
      ownedClosers.add(resolver.close);
      effectiveWindowSource = resolver;
    }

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

    final StackedTaskManager? effectiveStackedManager =
        config.stackedTaskManager ??
            (isStage3Team ? StackedTaskManager(jjDriver: jjDriver) : null);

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

    // Register Step 1-1..3 + Phase 1..3 syscalls.
    hostFsDriver.registerAllSyscalls(syscallGate);
    jjDriver.registerAllSyscalls(syscallGate);
    win32JobExecDriver.registerSyscalls(syscallGate);
    skillSyscallDriver.registerSyscalls(syscallGate);
    syscallGate.registerSyscall(
      buildWebSearchSyscallDefinition(backend: effectiveWebSearchBackend),
    );
    syscallGate.registerSyscall(
      buildWebFetchSyscallDefinition(driver: webFetchDriver),
    );
    syscallGate.registerSyscall(
      buildMemPageinSyscallDefinition(
        hostFsDriver: hostFsDriver,
        jjDriver: jjDriver,
        freshnessChecker: effectiveFreshnessChecker,
        dirtySwapBackend: effectiveDirtySwapBackend,
        redactor: effectiveRedactor,
        skillSyscallDriver: skillSyscallDriver,
      ),
    );
    if (enableStructuredStop) {
      for (final def in buildStructuredStopSyscallDefinitions(
        clock: effectiveClock,
      )) {
        syscallGate.registerSyscall(def);
      }
    }

    BootstrapCommitDriver? bootstrapCommitDriver;
    if (roots.isBotMode) {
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
        syscallGate.registerSyscall(def);
      }
    }
    if (effectiveStackedManager != null) {
      syscallGate.registerSyscall(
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
        syscallGate.registerSyscall(def);
      }
    }

    syscallGate.registerSyscall(
      buildLlmChatSyscallDefinition(
        router: effectiveRouter,
        auditLogger: auditLogger,
        projector: config.projector,
        contextWindowSource: effectiveWindowSource,
        freshnessChecker: effectiveFreshnessChecker,
        contextPager: effectiveContextPager,
        llmHooks: config.llmHooks,
        executionQueue: config.providerExecutionQueue,
        onPagingReport: (report, {Pid pid = 1}) {
          if (pid == 1) {
            bootstrap._lastPagingReport = report;
          }
          config.onPagingReport?.call(report, pid: pid);
        },
        onProcessStreamEvent: (sid, turnIndex, event, {Pid pid = 1}) {
          config.onProcessLlmStreamEvent?.call(sid, turnIndex, event, pid: pid);
          if (pid == 1) {
            leadAgent.forwardLlmStreamEvent(turnIndex, event);
            config.onLlmStreamEvent?.call(sid, turnIndex, event);
          }
        },
      ),
    );

    for (final def in buildPersonaBoardSyscallDefinitions(
      executionRoots: roots,
      runPhaseProvider: () => bootstrap.runPhase,
      workspaceHostRootProvider: () => bootstrap.workspaceHostRoot,
      isConsultSession: config.isConsultSession,
      consultBudget: config.consultBudget ?? const PersonaConsultBudget(),
      boardCoordinatorProvider: () => bootstrap.boardCoordinator,
      onTeamEvent: config.onTeamEvent,
      modelPolicy: config.modelPolicy,
      consultConfigCustomizer: (baseConsult) => KernelBootstrapConfig(
        workspaceHostRoot: baseConsult.workspaceHostRoot,
        agentHomeDir: baseConsult.agentHomeDir,
        personaId: baseConsult.personaId,
        executionRoots: baseConsult.executionRoots,
        runPhaseOverride: baseConsult.runPhaseOverride,
        sessionId: baseConsult.sessionId,
        startupModel: config.startupModel,
        startupFallbackModel: config.startupFallbackModel,
        // Intentionally omit startupReasoningEffort ([D-1007], 40_specification.md §3.1(C))
        // so consultation sessions resolve the consulted persona's preferredReasoningEffort.
        systemInstruction: baseConsult.systemInstruction,
        leadCspace: baseConsult.leadCspace,
        quota: baseConsult.quota,
        maxStepsPerTurn: baseConsult.maxStepsPerTurn,
        enableStage2Multiprocess: false,
        enableStage3Team: false,
        enableStructuredStopSyscalls: false,
        executionPriority: ExecutionPriority.high,
        isConsultSession: true,
        consultBudget: baseConsult.consultBudget,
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
      ),
      clock: effectiveClock,
    )) {
      syscallGate.registerSyscall(def);
    }

    for (final extra in config.extraSyscalls) {
      syscallGate.registerSyscall(extra);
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
      execRuleSummaries: execRuleSummaries,
      subprocessApprovalProfileNames: subprocessApprovalProfileNames,
      skillsDirs: config.skillsDirs,
      skillsDirEnv: config.skillsDirEnv,
      customSystemInstruction: config.systemInstruction,
      isStage2Multiprocess: isStage2Multiprocess,
      isStage3Team: isStage3Team,
      enableStructuredStopSyscalls: enableStructuredStop,
      extraToolSchemas: config.extraToolSchemas,
      workerHost: workerHost,
      dirtySwapBackend: effectiveDirtySwapBackend,
      mcpServerManager: effectiveMcpManager,
      stackedTaskManager: effectiveStackedManager,
      boardCoordinator: config.boardCoordinator,
      isConsultSession: config.isConsultSession,
      ownsStackedTaskManager: config.stackedTaskManager == null,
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

  /// Explicitly recompiles Segment 0 and `/skills` from disk, advancing [snapshotGeneration] by +1 ([D-805], [D-812]).
  SyscallResult<CompiledContextSnapshot> reloadContext() {
    final PersonaContextBundle personaBundle;
    if (executionRoots.isBotMode) {
      final bundleRes = const PersonaContextLoader().load(executionRoots);
      if (!bundleRes.ok) {
        return SyscallResult<CompiledContextSnapshot>.failure(bundleRes.error!);
      }
      personaBundle = bundleRes.value!;
    } else {
      personaBundle = const PersonaContextBundle();
    }

    var nextPhase = _runPhase;
    if (_runPhase == SessionRunPhase.bootstrap && personaBundle.hasSoulMd) {
      nextPhase = SessionRunPhase.task;
    }

    final projectRulesSlot = const ProjectRulesLoader().load(executionRoots);
    final skillLoader = SkillDirectoryLoader(
      onWarning: (msg) => stderr.writeln('[agent_os_skills] $msg'),
    );
    final nextSkillRegistry = skillLoader.loadForExecutionRoots(
      executionRoots: executionRoots,
      cliSkillsDirs: _skillsDirs,
      envSkillsDir: _skillsDirEnv,
      captureSnapshot: true,
    );

    final aclPolicy = VfsAclPolicyBuilder.build(
      roots: executionRoots,
      phase: nextPhase,
      manifest: personaBundle.manifest,
      isConsultSession: _isConsultSession,
    );
    final nextNamespace = VfsNamespace(
      workspaceHostRoot: executionRoots.targetWorkspaceDir,
      skillsMount: nextSkillRegistry,
      deniedSubpaths: aclPolicy.deniedSubpaths,
      readOnlySubpaths: aclPolicy.readOnlySubpaths,
      readOnlyExceptionSubpaths: aclPolicy.readOnlyExceptionSubpaths,
      allowedWorkspaceSubpaths: aclPolicy.allowedWorkspaceSubpaths,
    );

    final nextGeneration = _contextSnapshot.generation + 1;
    final nextSnapshot = _assembleContextSnapshot(
      roots: executionRoots,
      phase: nextPhase,
      stage: _stage,
      customSystemInstruction: _customSystemInstruction,
      execRuleSummaries: _execRuleSummaries,
      subprocessApprovalProfileNames: _subprocessApprovalProfileNames,
      personaBundle: personaBundle,
      projectRulesSlot: projectRulesSlot,
      skillRegistry: nextSkillRegistry,
      cspace: pcb.cspace,
      namespace: nextNamespace,
      generation: nextGeneration,
    );

    final nextAllSchemas = _buildAllToolSchemasForPhase(
      roots: executionRoots,
      phase: nextPhase,
      isStage2Multiprocess: _isStage2Multiprocess,
      isStage3Team: _isStage3Team,
      hasMcpManager: mcpServerManager != null,
      hasStackedTaskManager: stackedTaskManager != null,
      execPolicy: execPolicy,
      skillRegistry: nextSkillRegistry,
      enableStructuredStop: _enableStructuredStopSyscalls,
      isConsultSession: _isConsultSession,
      extraToolSchemas: _extraToolSchemas,
    );

    pcb.namespace = nextNamespace;
    _namespace = nextNamespace;
    _skillRegistry = nextSkillRegistry;
    _runPhase = nextPhase;
    _personaManifest = personaBundle.manifest;
    _contextSnapshot = nextSnapshot;
    _pendingBootstrapTransition = false;
    _hasPendingContextUpdates = false;
    _truncationNoticeDeliveredForGeneration = false;
    _pendingGrowthNotices.clear();

    final alwaysExposeSkills =
        executionRoots.isBotMode && nextPhase == SessionRunPhase.task;
    final nextLeadTools = (_isStage2Multiprocess ||
            nextPhase == SessionRunPhase.bootstrap ||
            _isConsultSession)
        ? filterToolSchemasForPcb(
            pcb: pcb,
            allSchemas: nextAllSchemas,
            alwaysExposeSkillReadTools: alwaysExposeSkills,
            isConsultSession: _isConsultSession,
          )
        : nextAllSchemas;

    modelResolver.updatePersonaModels(
      preferredModel: personaBundle.manifest?.preferredModel,
      fallbackModel: personaBundle.manifest?.fallbackModel,
    );
    reasoningEffortResolver.updatePersonaReasoningEffort(
      personaBundle.manifest?.preferredReasoningEffort,
    );

    pcb.memory.updateSystemInstructionAtGenerationBoundary(
      PinnedSystemInstruction(
        instruction: nextSnapshot.compiledInstruction,
        tools: nextLeadTools,
      ),
    );

    return SyscallResult<CompiledContextSnapshot>.success(nextSnapshot);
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

  static List<SyscallToolSchema> _buildAllToolSchemasForPhase({
    required ExecutionRoots roots,
    required SessionRunPhase phase,
    required bool isStage2Multiprocess,
    required bool isStage3Team,
    required bool hasMcpManager,
    required bool hasStackedTaskManager,
    required ExecPolicyConfig execPolicy,
    required SkillRegistry skillRegistry,
    required bool enableStructuredStop,
    bool isConsultSession = false,
    required List<SyscallToolSchema> extraToolSchemas,
  }) {
    if (phase == SessionRunPhase.bootstrap) {
      // Bootstrap Phase: read-only inspection + sys_request_input + sys_persona_bootstrap_commit ONLY ([D-812]).
      const bootstrapReadTools = <String>{
        'sys_read_lines',
        'sys_glob',
        'sys_grep',
        'sys_jj_status',
        'sys_jj_log',
        'sys_jj_diff',
      };
      return <SyscallToolSchema>[
        ...HostFsDriver.allToolSchemas()
            .where((s) => bootstrapReadTools.contains(s.name)),
        ...JjDriver.allToolSchemas()
            .where((s) => bootstrapReadTools.contains(s.name)),
        BootstrapCommitDriver.toolSchema(),
        ...buildStructuredStopToolSchemas()
            .where((s) => s.name == sysRequestInputName),
        ...extraToolSchemas,
      ];
    }

    final jjSchemas = isStage2Multiprocess
        ? JjDriver.allToolSchemas()
        : JjDriver.allToolSchemas()
            .where(
              (s) =>
                  s.name != 'sys_jj_merge' &&
                  s.name != 'sys_jj_conflicts' &&
                  s.name != 'sys_jj_integrate',
            )
            .toList(growable: false);

    final includeSkillSchemas = roots.isBotMode || skillRegistry.isNotEmpty;

    return <SyscallToolSchema>[
      ...HostFsDriver.allToolSchemas(),
      ...jjSchemas,
      ...Win32JobExecDriver.toolSchemas(policy: execPolicy),
      buildMemPageinToolSchema(),
      if (isStage2Multiprocess) ...buildProcessToolSchemas(),
      if (isStage2Multiprocess) buildWebSearchToolSchema(),
      if (isStage2Multiprocess) buildWebFetchToolSchema(),
      if (isStage3Team || hasMcpManager) ...buildMcpToolSchemas(),
      if (isStage3Team || hasStackedTaskManager)
        StackedTaskManager.buildToolSchema(),
      if (includeSkillSchemas) ...SkillSyscallDriver.toolSchemas(),
      if (enableStructuredStop) ...buildStructuredStopToolSchemas(),
      if (roots.isBotMode &&
          phase == SessionRunPhase.task &&
          !isConsultSession)
        ...buildPersonaBoardToolSchemas(),
      ...extraToolSchemas,
    ];
  }

  static CompiledContextSnapshot _assembleContextSnapshot({
    required ExecutionRoots roots,
    required SessionRunPhase phase,
    required int stage,
    required String? customSystemInstruction,
    required List<String> execRuleSummaries,
    required List<String> subprocessApprovalProfileNames,
    required PersonaContextBundle personaBundle,
    required ContextSlotInput projectRulesSlot,
    required SkillRegistry skillRegistry,
    required CapabilityTable cspace,
    required VfsNamespace namespace,
    required int generation,
  }) {
    final kernelBaseInstruction = customSystemInstruction ??
        (phase == SessionRunPhase.bootstrap
            ? AgentPrompts.bootstrapGenesisInstruction
            : AgentPrompts.buildLeadInstruction(
                stage: stage,
                additionalExecRuleSummaries: execRuleSummaries,
                subprocessApprovalProfileNames: subprocessApprovalProfileNames,
              ));

    if (phase == SessionRunPhase.bootstrap) {
      return const ContextAssembler().assemble(
        kernelBaseInstruction: kernelBaseInstruction,
        generation: generation,
      );
    }

    final accessibleSkills = skillRegistry.listAccessibleBy(cspace, namespace);
    final skillCatalogText = ContextAssembler.formatSkillCatalog(
      accessibleSkills,
    );

    return const ContextAssembler().assemble(
      kernelBaseInstruction: kernelBaseInstruction,
      workspaceCommon: personaBundle.workspaceCommon,
      personaIdentity: personaBundle.personaIdentity,
      personaRole: personaBundle.personaRole,
      projectRules: projectRulesSlot,
      skillCatalog: skillCatalogText.isEmpty
          ? null
          : ContextSlotInput(
              content: skillCatalogText,
              alreadyPreprocessed: true,
            ),
      episodicMemory: personaBundle.episodicMemory,
      generation: generation,
    );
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
