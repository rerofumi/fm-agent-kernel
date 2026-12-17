import 'dart:async';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../board/workspace_task_ledger.dart';
import '../stacked_task_manager.dart';
import 'bootstrap_config.dart';
import 'llm_runtime_factory.dart';

/// Assembled Stage 1..3 driver, storage, LLM, media, and paging bundle wired
/// during `KernelBootstrap.create` ([D-1919]).
class BootstrapDriverBundle {
  const BootstrapDriverBundle({
    required this.stateRootDir,
    required this.auditLogger,
    required this.ioCapper,
    required this.approvalGate,
    required this.mcpServerManager,
    required this.dirtySwapBackend,
    required this.jjDriver,
    required this.stackedTaskManager,
    required this.hostFsDriver,
    required this.win32JobExecDriver,
    required this.envLoader,
    required this.modelPolicy,
    required this.modelPolicySourcePath,
    required this.llmRouter,
    required this.contextWindowSource,
    required this.ollamaMetadataClient,
    required this.mediaBlobStore,
    required this.contextIdProvider,
    required this.visionCapabilityResolver,
    required this.pageFreshnessChecker,
    required this.contextPager,
    required this.webSearchBackend,
    required this.webFetchDriver,
    required this.skillSyscallDriver,
    required this.ownedClosers,
  });

  final String stateRootDir;
  final AuditLogger auditLogger;
  final IoPayloadCapper ioCapper;
  final ApprovalGate approvalGate;
  final McpServerManager? mcpServerManager;
  final DirtySwapBackend? dirtySwapBackend;
  final JjDriver jjDriver;
  final StackedTaskManager? stackedTaskManager;
  final HostFsDriver hostFsDriver;
  final Win32JobExecDriver win32JobExecDriver;
  final LlmEnvLoader envLoader;
  final ModelPolicy modelPolicy;
  final String? modelPolicySourcePath;
  final LlmRouter llmRouter;
  final ContextWindowSource contextWindowSource;
  final OllamaMetadataClient ollamaMetadataClient;
  final MediaBlobStore mediaBlobStore;
  final String Function() contextIdProvider;
  final VisionCapabilityResolver visionCapabilityResolver;
  final PageFreshnessChecker pageFreshnessChecker;
  final ContextPager contextPager;
  final WebSearchBackend webSearchBackend;
  final WebFetchDriver webFetchDriver;
  final SkillSyscallDriver skillSyscallDriver;
  final List<FutureOr<void> Function()> ownedClosers;
}

/// Wires audit, spill, HostFS, Jujutsu, Exec, LLM, Web, Media, Freshness, and
/// ContextPager drivers for `KernelBootstrap.create` ([D-1919]).
final class BootstrapDriverWiring {
  const BootstrapDriverWiring._();

  static BootstrapDriverBundle wire({
    required KernelBootstrapConfig config,
    required ExecutionRoots roots,
    required VfsNamespace namespace,
    required JjTxContext jjContext,
    required ExecPolicyConfig execPolicy,
    required SecretRedactor redactor,
    required String sessionId,
    required bool isStage3Team,
    required DateTime Function() clock,
  }) {
    // Unify stateRootDir (Bot Home in Mode B/C, targetWorkspaceDir in Mode A; [D-803] §2.2).
    final stateRootDir =
        roots.isBotMode ? roots.stateRootDir : namespace.workspaceHostRoot!;

    // Ensure `.agent_os/.gitignore` exists before any `jj` command ([D-003], [D-803], [D-1321]).
    ensureAgentOsGitignoreSync(stateRootDir);
    final auditLogger = AuditLogger(
      workspaceHostRoot: stateRootDir,
      sessionId: sessionId,
      redactor: redactor,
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
                redactor: redactor,
              )
            : null);

    final DirtySwapBackend? effectiveDirtySwapBackend =
        config.dirtySwapBackend ??
            (isStage3Team
                ? JsonlDirtySwapStore(
                    workspaceHostRoot: stateRootDir,
                    redactor: redactor,
                  )
                : null);

    // Wire shared JjRepositoryLockRegistry mutex ([D-813]).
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
        syncSnapshotForPcb = config.customWorkingCopySyncForPcb != null
            ? (ProcessControlBlock targetPcb) =>
                config.customWorkingCopySyncForPcb!(targetPcb, jjDriver)
            : effectiveLedger != null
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
        policy: execPolicy,
      ),
    );

    // Build unified 7-provider LLM runtime bundle via LlmRuntimeFactory ([D-1301], [D-1305]).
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
      redactor: redactor,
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
      clock: clock,
    );
    ownedClosers.add(llmBundle.dispose);

    // Context-scoped MediaBlobStore & 2-stage VisionCapabilityResolver ([D-1702], [D-1712]).
    // Intentionally never passed to child IsolateWorkerHost / WebResearcher ([D-1702] §1.3).
    final MediaBlobStore effectiveMediaBlobStore =
        config.mediaBlobStore ?? FileMediaBlobStore(stateRootDir: stateRootDir);
    String effectiveContextIdProvider() {
      final provided = config.sessionContextIdProvider?.call()?.trim();
      return (provided != null && provided.isNotEmpty)
          ? provided
          : 'session:$sessionId';
    }

    final VisionCapabilityResolver effectiveVisionCapabilityResolver =
        config.visionCapabilityResolver ??
            VisionCapabilityResolver(
              modelCatalogService: config.modelCatalogService,
              router: llmBundle.router,
              ollamaMetadataClient: llmBundle.ollamaMetadataClient,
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
        envLoader: llmBundle.envLoader,
        redactor: redactor,
      );
      ownedClosers.add(ollamaSearch.close);
      effectiveWebSearchBackend = ollamaSearch;
    }

    final webFetchDriver = WebFetchDriver(
      // ignore: invalid_use_of_visible_for_testing_member
      transport: config.webFetchTransport,
    );
    const skillSyscallDriver = SkillSyscallDriver();

    return BootstrapDriverBundle(
      stateRootDir: stateRootDir,
      auditLogger: auditLogger,
      ioCapper: ioCapper,
      approvalGate: approvalGate,
      mcpServerManager: effectiveMcpManager,
      dirtySwapBackend: effectiveDirtySwapBackend,
      jjDriver: jjDriver,
      stackedTaskManager: effectiveStackedManager,
      hostFsDriver: hostFsDriver,
      win32JobExecDriver: win32JobExecDriver,
      envLoader: llmBundle.envLoader,
      modelPolicy: llmBundle.modelPolicy,
      modelPolicySourcePath: llmBundle.modelPolicySourcePath,
      llmRouter: llmBundle.router,
      contextWindowSource: llmBundle.contextWindowResolver,
      ollamaMetadataClient: llmBundle.ollamaMetadataClient,
      mediaBlobStore: effectiveMediaBlobStore,
      contextIdProvider: effectiveContextIdProvider,
      visionCapabilityResolver: effectiveVisionCapabilityResolver,
      pageFreshnessChecker: effectiveFreshnessChecker,
      contextPager: effectiveContextPager,
      webSearchBackend: effectiveWebSearchBackend,
      webFetchDriver: webFetchDriver,
      skillSyscallDriver: skillSyscallDriver,
      ownedClosers: ownedClosers,
    );
  }
}
