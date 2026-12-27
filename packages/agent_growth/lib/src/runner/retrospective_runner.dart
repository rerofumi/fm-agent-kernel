import 'dart:async';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;

import '../distiller/trajectory_distiller.dart';
import '../drivers/skill_mutation_driver.dart';
import '../growth_job_models.dart';
import '../growth_prompts.dart';
import '../retro_workspace_naming.dart';
import 'retro_vcs_integrator.dart';

/// Outcome returned by [RetrospectiveRunner.runJob] ([D-811], [D-814]).
class RetrospectiveRunResult {
  RetrospectiveRunResult({
    required this.status,
    this.action,
    List<String> mutatedSkills = const <String>[],
    this.journalAppended = false,
    this.integratedChangeId,
    this.conflictedChangeId,
    this.conflictedCommitId,
    List<String> conflictedFiles = const <String>[],
    this.noopReason,
    this.errorMessage,
    this.workspaceCleanedUp = true,
    List<SkillManifest> learnedSkillManifests = const <SkillManifest>[],
  })  : mutatedSkills = List<String>.unmodifiable(mutatedSkills),
        conflictedFiles = List<String>.unmodifiable(conflictedFiles),
        learnedSkillManifests =
            List<SkillManifest>.unmodifiable(learnedSkillManifests);

  final BackgroundJobStatus status;
  final String? action;
  final List<String> mutatedSkills;
  final bool journalAppended;
  final String? integratedChangeId;
  final String? conflictedChangeId;
  final String? conflictedCommitId;
  final List<String> conflictedFiles;
  final String? noopReason;
  final String? errorMessage;
  final bool workspaceCleanedUp;
  final List<SkillManifest> learnedSkillManifests;

  GrowthJobResult toJobResult() => GrowthJobResult(
        action: action,
        mutatedSkills: mutatedSkills,
        journalAppended: journalAppended,
        integratedChangeId: integratedChangeId,
        conflictedChangeId: conflictedChangeId,
        conflictedCommitId: conflictedCommitId,
        conflictedFiles: conflictedFiles,
        noopReason: noopReason,
        errorMessage: errorMessage,
      );
}

/// Abstract executor contract for retrospective jobs (injectable for testing & production; [D-811]).
abstract interface class RetrospectiveJobExecutor {
  Future<RetrospectiveRunResult> runJob(
    BackgroundJobRecord job, {
    CancellationToken? cancelToken,
  });
}

/// Isolated `ws-retro-<jobId>` retrospective runner with `CapRight.skillGrow`,
/// non-polluting `[growth:<personaId>]` mainline integration, and First-Class Conflict
/// `conflict_pending` preservation ([D-811], [D-814], [D-1919]).
///
/// Strictly enforces the `[D-801]` §4.2 non-deadlock lock hierarchy:
/// - Never holds `JjRepositoryLockRegistry` mutex while awaiting `ProviderExecutionQueue` / LLM inference.
/// - Never holds `ProviderExecutionQueue` lease while acquiring `JjRepositoryLockRegistry`.
class RetrospectiveRunner implements RetrospectiveJobExecutor {
  RetrospectiveRunner({
    required this.repoLockRegistry,
    required this.providerQueue,
    this.llmDrivers,
    this.llmRouter,
    this.envLoader,
    this.redactor,
    this.modelPolicy,
    this.startupModel,
    this.startupFallbackModel,
    this.localOllamaBaseUrl,
    this.ollamaCloudBaseUrl,
    this.openRouterBaseUrl,
    this.openAiBaseUrl,
    this.geminiBaseUrl,
    this.nousPortalBaseUrl,
    this.openCodeGoBaseUrl,
    this.openAiCompatBaseUrl,
    this.providerBaseUrls = const <String, String>{},
    this.contextWindowSource,
    this.ollamaMetadataClient,
    this.keepAlive = '15m',
    this.jjExecutable = 'jj',
    this.maxStepsPerTurn = 12,
    this.requestTimeout = const Duration(seconds: 120),
    DateTime Function()? clock,
  })  : _clock = clock ?? DateTime.now,
        _vcsIntegrator = RetroVcsIntegrator(
          jjCliRunner: JjCliRunner(jjExecutable: jjExecutable),
        );

  final RetroVcsIntegrator _vcsIntegrator;

  final JjRepositoryLockRegistry repoLockRegistry;
  final ProviderExecutionQueue providerQueue;
  final Map<LlmProviderId, LlmDriver>? llmDrivers;
  final LlmRouter? llmRouter;
  final LlmEnvLoader? envLoader;
  final SecretRedactor? redactor;
  final ModelPolicy? modelPolicy;
  final String? startupModel;
  final String? startupFallbackModel;
  final String? localOllamaBaseUrl;
  final String? ollamaCloudBaseUrl;
  final String? openRouterBaseUrl;
  final String? openAiBaseUrl;
  final String? geminiBaseUrl;
  final String? nousPortalBaseUrl;
  final String? openCodeGoBaseUrl;
  final String? openAiCompatBaseUrl;
  final Map<String, String> providerBaseUrls;
  final ContextWindowSource? contextWindowSource;
  final OllamaMetadataClient? ollamaMetadataClient;
  final String keepAlive;
  final String jjExecutable;
  final int maxStepsPerTurn;
  final Duration requestTimeout;
  final DateTime Function() _clock;

  /// Derives a retrospective-scoped [KernelBootstrapConfig] via
  /// [KernelBootstrapConfig.deriveChildSession] (`DerivedSessionKind.retrospective`),
  /// preserving all 7 provider URLs, resolvers, and shared daemon registries ([D-1917], [D-1919]).
  KernelBootstrapConfig buildDerivedRetroConfig({
    required String agentHomeDir,
    required String wsRoot,
    required ExecutionRoots retroRoots,
    required SessionRunPhase runPhase,
    required String retroSessionId,
    required CapabilityTable retroCspace,
    required SecretRedactor effectiveRedactor,
  }) {
    final baseConfig = KernelBootstrapConfig(
      workspaceHostRoot: agentHomeDir,
      agentHomeDir: agentHomeDir,
      startupModel: startupModel,
      startupFallbackModel: startupFallbackModel,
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
      modelPolicy: modelPolicy,
      llmDrivers: llmDrivers,
      llmRouter: llmRouter,
      envLoader: envLoader,
      redactor: effectiveRedactor,
      contextWindowSource: contextWindowSource,
      ollamaMetadataClient: ollamaMetadataClient,
      repoLockRegistry: repoLockRegistry,
      providerExecutionQueue: providerQueue,
      jjExecutable: jjExecutable,
      clock: _clock,
    );
    return baseConfig.deriveChildSession(
      kind: DerivedSessionKind.retrospective,
      workspaceHostRoot: wsRoot,
      agentHomeDir: wsRoot,
      personaId: retroRoots.personaId,
      executionRoots: retroRoots,
      runPhaseOverride: runPhase,
      sessionId: retroSessionId,
      quota: ResourceQuota.stage1Default,
      maxStepsPerTurn: maxStepsPerTurn,
      executionPriority: ExecutionPriority.low,
      leadCspace: retroCspace,
    );
  }

  @override
  Future<RetrospectiveRunResult> runJob(
    BackgroundJobRecord job, {
    CancellationToken? cancelToken,
  }) async {
    final agentHomeDir = p.normalize(p.absolute(job.agentHomeDir));
    final personaId = GrowthJobRecordCodec.personaIdOf(job);
    final wsName = RetroWorkspaceNaming.retroWorkspaceName(job.jobId);
    final wsRoot =
        RetroWorkspaceNaming.retroWorkspaceRoot(agentHomeDir, job.jobId);
    final repoMutex = repoLockRegistry.mutexForWorkspace(agentHomeDir);

    var workspaceCreated = false;
    var keepRetroChange = false;
    String? retroChangeId;
    final ownedClosers = <FutureOr<void> Function()>[];

    try {
      if (cancelToken?.isCancelled ?? false) {
        return RetrospectiveRunResult(
          status: BackgroundJobStatus.cancelled,
          workspaceCleanedUp: true,
        );
      }

      // -----------------------------------------------------------------------
      // Phase 1 (short JjRepositoryLockRegistry critical section):
      // Allocate isolated ws-retro-<jobId> from mainline committed head.
      // -----------------------------------------------------------------------
      final allocRes = await _vcsIntegrator.allocateRetroWorkspace(
        agentHomeDir: agentHomeDir,
        wsName: wsName,
        wsRoot: wsRoot,
        repoMutex: repoMutex,
      );
      if (!allocRes.ok) {
        return RetrospectiveRunResult(
          status: BackgroundJobStatus.failed,
          errorMessage: allocRes.error!.message,
          workspaceCleanedUp: !Directory(wsRoot).existsSync(),
        );
      }
      workspaceCreated = true;
      retroChangeId = allocRes.value!;

      if (cancelToken?.isCancelled ?? false) {
        return RetrospectiveRunResult(
          status: BackgroundJobStatus.cancelled,
          workspaceCleanedUp: true,
        );
      }

      // -----------------------------------------------------------------------
      // Phase 2 (NO JjRepositoryLockRegistry held during LLM inference!):
      // Execute dedicated Ring 2 CapRight.skillGrow LeadAgent inside ws-retro.
      // -----------------------------------------------------------------------
      final retroRoots = ExecutionRoots(
        targetWorkspaceDir: wsRoot,
        agentHomeDir: wsRoot,
        personaId: personaId,
        personaDir: personaId == 'default'
            ? wsRoot
            : p.normalize(p.join(wsRoot, 'profiles', personaId)),
        isTargetDerivedFromAgentHome: true,
      );
      final runPhase = job.jobType == GrowthJobTypes.memoryConsolidate
          ? SessionRunPhase.memoryConsolidate
          : SessionRunPhase.retrospective;

      final personaBundleRes = const PersonaContextLoader().load(retroRoots);
      final personaBundle = personaBundleRes.ok
          ? personaBundleRes.value!
          : const PersonaContextBundle();

      final skillLoader = SkillDirectoryLoader(
        onWarning: (msg) => stderr.writeln('[agent_os_retro_skills] $msg'),
      );
      final skillRegistry = skillLoader.loadForExecutionRoots(
        executionRoots: retroRoots,
        captureSnapshot: true,
      );

      final aclPolicy = VfsAclPolicyBuilder.build(
        roots: retroRoots,
        phase: runPhase,
        manifest: personaBundle.manifest,
      );
      final retroNamespace = VfsNamespace(
        workspaceHostRoot: wsRoot,
        skillsMount: skillRegistry,
        deniedSubpaths: aclPolicy.deniedSubpaths,
        readOnlySubpaths: aclPolicy.readOnlySubpaths,
        allowedWorkspaceSubpaths: aclPolicy.allowedWorkspaceSubpaths,
      );

      const capHandle = CapHandle('cap_retro_grow');
      final retroCspace = CapabilityTable();
      retroCspace.grant(
        CapabilityEntry(
          handle: capHandle,
          resourceScope: '/workspace',
          rights: const <CapRight>{
            CapRight.read,
            CapRight.vcsRead,
            CapRight.llmInfer,
            CapRight.memManage,
            CapRight.skillGrow,
          },
        ),
      );

      final retroSessionId = 'retro_${job.jobId}';
      final effectiveRedactor =
          redactor ?? envLoader?.redactor ?? SecretRedactor();
      final derivedConfig = buildDerivedRetroConfig(
        agentHomeDir: agentHomeDir,
        wsRoot: wsRoot,
        retroRoots: retroRoots,
        runPhase: runPhase,
        retroSessionId: retroSessionId,
        retroCspace: retroCspace,
        effectiveRedactor: effectiveRedactor,
      );

      // Compute persona's normal Task Phase capability ceiling (never includes skillGrow/admin).
      final defaultTaskCspace = CapabilityTable.stage3LeadAgent();
      final taskCeiling = Set<CapRight>.from(
        defaultTaskCspace.lookup(const CapHandle('cap_workspace_rw'))?.rights ??
            const <CapRight>{CapRight.read, CapRight.writeCow, CapRight.vcsRead},
      )
        ..remove(CapRight.skillGrow)
        ..remove(CapRight.admin);

      final mutationDriver = SkillMutationDriver(
        workspaceRoot: wsRoot,
        personaId: personaId,
        personaAllowedCapabilitiesCeiling: taskCeiling,
        allowMemoryConsolidate:
            job.jobType == GrowthJobTypes.memoryConsolidate,
        clock: _clock,
      );

      final accessibleSkills = skillRegistry.listAccessibleBy(
        defaultTaskCspace,
        retroNamespace,
      );
      final skillCatalogText = ContextAssembler.formatSkillCatalog(
        accessibleSkills,
      );

      final compiledSnapshot = const ContextAssembler().assemble(
        kernelBaseInstruction: GrowthPrompts.retrospectiveInstruction,
        personaIdentity: personaBundle.personaIdentity,
        personaRole: personaBundle.personaRole,
        skillCatalog: skillCatalogText.isEmpty
            ? null
            : ContextSlotInput(
                content: skillCatalogText,
                alreadyPreprocessed: true,
              ),
      );

      final retroToolSchemas = <SyscallToolSchema>[
        ...HostFsDriver.allToolSchemas().where(
          (s) =>
              s.name == 'sys_read_lines' ||
              s.name == 'sys_glob' ||
              s.name == 'sys_grep',
        ),
        ...JjDriver.readToolSchemas(),
        ...SkillSyscallDriver.toolSchemas(),
        buildMemPageinToolSchema(),
        ...SkillMutationDriver.toolSchemas(
          includeMemoryConsolidate:
              job.jobType == GrowthJobTypes.memoryConsolidate,
        ),
      ];

      final pcb = ProcessControlBlock(
        pid: 1,
        name: 'retrospective-runner',
        ring: ProtectionRing.ring2,
        cspace: derivedConfig.leadCspace ?? retroCspace,
        quota: derivedConfig.quota,
        namespace: retroNamespace,
        memory: VirtualContextMemory(
          sessionId: retroSessionId,
          systemInstruction: PinnedSystemInstruction(
            instruction: compiledSnapshot.compiledInstruction,
            tools: retroToolSchemas,
          ),
        ),
        executionPriority: derivedConfig.executionPriority,
      );

      final processTable = KernelProcessTable();
      processTable.registerProcess(pcb);

      final llmBundle = _buildLlmRuntimeBundleFromConfig(
        agentHomeDir: agentHomeDir,
        config: derivedConfig,
      );
      ownedClosers.add(llmBundle.dispose);

      ensureAgentOsGitignoreSync(agentHomeDir);
      final auditLogger = AuditLogger(
        workspaceHostRoot: agentHomeDir,
        sessionId: retroSessionId,
        redactor: effectiveRedactor,
        personaId: personaId,
        targetWorkspaceDir: wsRoot,
        sink: FileAuditLogSink(workspaceHostRoot: agentHomeDir),
      );
      final ioCapper = IoPayloadCapper(
        config: const IoCapConfig(),
        workspaceHostRoot: agentHomeDir,
        spillBackend: FilePayloadSpillBackend(workspaceHostRoot: agentHomeDir),
      );
      final approvalGate = ApprovalGate(
        handler: PolicyApprovalHandler.alwaysAllow(),
      );

      final retroJjDriver = JjDriver(
        namespace: retroNamespace,
        jjExecutable: derivedConfig.jjExecutable,
        sharedMutex: repoMutex,
      );
      final hostFsDriver = HostFsDriver(
        namespace: retroNamespace,
        currentCommitIdProvider: retroJjDriver.getCurrentCommitIdNonDestructive,
        currentCommitIdForPcbProvider: retroJjDriver.getCurrentCommitIdForPcb,
      );
      const skillSyscallDriver = SkillSyscallDriver();

      final freshnessChecker = WorkspacePageFreshnessChecker(
        namespace: retroNamespace,
        jjDriver: retroJjDriver,
        jjExecutable: derivedConfig.jjExecutable,
      );

      final syscallGate = SyscallGate(
        processTable: processTable,
        approvalGate: approvalGate,
        ioCapper: ioCapper,
        auditLogger: auditLogger,
        redactor: effectiveRedactor,
        jjAuditInfoProvider: ({pcb}) =>
            retroJjDriver.getAuditInfoForProcess(pcb),
      );

      hostFsDriver.registerAllSyscalls(syscallGate);
      retroJjDriver.registerReadSyscalls(syscallGate);
      skillSyscallDriver.registerSyscalls(syscallGate);
      mutationDriver.registerSyscalls(syscallGate);
      syscallGate.registerSyscall(
        buildMemPageinSyscallDefinition(
          hostFsDriver: hostFsDriver,
          jjDriver: retroJjDriver,
          freshnessChecker: freshnessChecker,
          redactor: effectiveRedactor,
          skillSyscallDriver: skillSyscallDriver,
        ),
      );
      syscallGate.registerSyscall(
        buildLlmChatSyscallDefinition(
          router: llmBundle.router,
          auditLogger: auditLogger,
          projector: const CanonicalIrProjector(),
          contextWindowSource: llmBundle.contextWindowResolver,
          freshnessChecker: freshnessChecker,
          contextPager: ContextPager(),
          executionQueue: providerQueue,
        ),
      );

      final modelResolver = ModelResolver(
        cliExplicitModel: derivedConfig.startupModel,
        personaPreferredModel: personaBundle.manifest?.preferredModel,
        personaFallbackModel: personaBundle.manifest?.fallbackModel,
        startupFallbackModel: derivedConfig.startupFallbackModel,
        modelValidator: derivedConfig.modelPolicy?.validateModel,
      );
      final reasoningEffortResolver = ReasoningEffortResolver(
        personaPreferredReasoningEffort:
            personaBundle.manifest?.preferredReasoningEffort?.wireValue,
      );

      final leadAgent = LeadAgent(
        pcb: pcb,
        syscallGate: syscallGate,
        capHandle: capHandle,
        modelResolver: modelResolver,
        reasoningEffortResolver: reasoningEffortResolver,
        maxStepsPerTurn: derivedConfig.maxStepsPerTurn,
      );

      final trajectory = DistilledTrajectory.fromJson(
        GrowthJobRecordCodec.trajectoryOf(job),
      );
      final userPrompt = trajectory.renderPromptMarkdown();

      final turn1 = await leadAgent.runTurn(
        userInput: userPrompt.isEmpty
            ? 'Review the recent session for persona "$personaId" and invoke a growth syscall or sys_skill_noop.'
            : userPrompt,
        cancelToken: cancelToken,
        executionPriority: ExecutionPriority.low,
      );

      if (cancelToken?.isCancelled ?? false) {
        await auditLogger.flush();
        await leadAgent.dispose();
        return RetrospectiveRunResult(
          status: BackgroundJobStatus.cancelled,
          workspaceCleanedUp: true,
        );
      }

      // Completion contract: require at least one growth syscall; send 1 reminder if omitted ([D-811] §4.1).
      if (turn1.ok &&
          !mutationDriver.hasMutations &&
          mutationDriver.noopReason == null) {
        await leadAgent.runTurn(
          userInput:
              'You completed without invoking any growth syscall. '
              'Please call one of `sys_skill_create`, `sys_skill_patch`, '
              '`sys_skill_consolidate`, `sys_skill_propose_shared`, '
              '`sys_memory_journal_append`, or `sys_skill_noop` now.',
          cancelToken: cancelToken,
          executionPriority: ExecutionPriority.low,
        );
      }

      await auditLogger.flush();
      await leadAgent.dispose();

      if (cancelToken?.isCancelled ?? false) {
        return RetrospectiveRunResult(
          status: BackgroundJobStatus.cancelled,
          workspaceCleanedUp: true,
        );
      }

      if (!turn1.ok && !mutationDriver.hasMutations) {
        return RetrospectiveRunResult(
          status: BackgroundJobStatus.failed,
          errorMessage:
              turn1.error?.message ?? 'Retrospective LLM turn failed.',
          workspaceCleanedUp: true,
        );
      }

      // -----------------------------------------------------------------------
      // Phase 3 (short JjRepositoryLockRegistry critical section):
      // Integrate changes onto mainline non-destructively or preserve conflict_pending.
      // -----------------------------------------------------------------------
      if (!mutationDriver.hasMutations) {
        return RetrospectiveRunResult(
          status: BackgroundJobStatus.noop,
          action: 'noop',
          noopReason: mutationDriver.noopReason ??
              'No skill or memory mutations were recorded.',
          workspaceCleanedUp: true,
        );
      }

      final integrationOutcome = await _vcsIntegrator.integrateRetroChanges(
        agentHomeDir: agentHomeDir,
        personaId: personaId,
        wsRoot: wsRoot,
        job: job,
        mutationDriver: mutationDriver,
        repoMutex: repoMutex,
      );
      if (integrationOutcome.retroChangeId != null) {
        retroChangeId = integrationOutcome.retroChangeId;
      }
      keepRetroChange = integrationOutcome.keepRetroChange;
      return integrationOutcome.result;
    } on Object catch (e) {
      return RetrospectiveRunResult(
        status: BackgroundJobStatus.failed,
        errorMessage: 'RetrospectiveRunner failed: $e',
      );
    } finally {
      // Guaranteed 100% ws-retro-<jobId> cleanup on all paths ([D-811] §4.1).
      await _vcsIntegrator.cleanupRetroWorkspace(
        agentHomeDir: agentHomeDir,
        wsName: wsName,
        wsRoot: wsRoot,
        workspaceCreated: workspaceCreated,
        keepRetroChange: keepRetroChange,
        retroChangeId: retroChangeId,
        repoMutex: repoMutex,
      );
      for (final closer in ownedClosers) {
        try {
          await closer();
        } catch (_) {
          // Best-effort cleanup.
        }
      }
    }
  }

  /// Builds the unified 7-provider [LlmRuntimeBundle] via [LlmRuntimeFactory] so
  /// `.agent_os/models.json` `openai-compat.baseUrl`, Ollama `keepAlive`, and the
  /// shared [OllamaMetadataClient] stay identical to [KernelBootstrap] ([D-1301], [D-1305]).
  LlmRuntimeBundle buildLlmRuntimeBundle({
    required String agentHomeDir,
    SecretRedactor? effectiveRedactor,
  }) {
    final derived = KernelBootstrapConfig(
      workspaceHostRoot: agentHomeDir,
      agentHomeDir: agentHomeDir,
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
      modelPolicy: modelPolicy,
      llmDrivers: llmDrivers,
      llmRouter: llmRouter,
      envLoader: envLoader,
      redactor: effectiveRedactor ?? redactor ?? envLoader?.redactor,
      contextWindowSource: contextWindowSource,
      ollamaMetadataClient: ollamaMetadataClient,
      providerExecutionQueue: providerQueue,
      clock: _clock,
    ).deriveChildSession(
      kind: DerivedSessionKind.retrospective,
      workspaceHostRoot: agentHomeDir,
      agentHomeDir: agentHomeDir,
    );
    return _buildLlmRuntimeBundleFromConfig(
      agentHomeDir: agentHomeDir,
      config: derived,
    );
  }

  LlmRuntimeBundle _buildLlmRuntimeBundleFromConfig({
    required String agentHomeDir,
    required KernelBootstrapConfig config,
  }) {
    return LlmRuntimeFactory.build(
      workspaceHostRoot: agentHomeDir,
      agentHomeDir: agentHomeDir,
      redactor: config.redactor,
      envLoader: config.envLoader,
      modelPolicy: config.modelPolicy,
      llmRouter: config.llmRouter,
      llmDrivers: config.llmDrivers,
      contextWindowSource: config.contextWindowSource,
      ollamaMetadataClient: config.ollamaMetadataClient,
      executionQueue: config.providerExecutionQueue ?? providerQueue,
      localOllamaBaseUrl: config.localOllamaBaseUrl,
      ollamaCloudBaseUrl: config.ollamaCloudBaseUrl,
      openRouterBaseUrl: config.openRouterBaseUrl,
      openAiBaseUrl: config.openAiBaseUrl,
      geminiBaseUrl: config.geminiBaseUrl,
      nousPortalBaseUrl: config.nousPortalBaseUrl,
      openCodeGoBaseUrl: config.openCodeGoBaseUrl,
      openAiCompatBaseUrl: config.openAiCompatBaseUrl,
      providerBaseUrls: config.providerBaseUrls,
      keepAlive: config.keepAlive,
      requestTimeout: config.requestTimeout,
      clock: config.clock ?? _clock,
    );
  }
}
