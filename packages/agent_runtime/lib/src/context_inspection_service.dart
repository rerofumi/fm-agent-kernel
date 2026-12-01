import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';

import 'kernel_bootstrap.dart';
import 'persona_board_syscalls.dart';
import 'process_runner.dart';
import 'process_syscalls.dart';
import 'prompts/agent_prompts.dart';
import 'stacked_task_manager.dart';
import 'structured_stop_syscalls.dart';

/// Input parameters for zero-HTTP offline context inspection ([D-807] §6.3, `TA-05`).
class ContextInspectionRequest {
  const ContextInspectionRequest({
    this.cwd,
    this.agentHomeDir,
    this.personaId,
    this.modelOverride,
    this.cliExplicitModel,
    this.sessionSelectedModel,
    this.startupFallbackModel,
    this.reasoningEffortOverride,
    this.hasReasoningEffortOverride = false,
    this.cliExplicitReasoningEffort,
    this.sessionSelectedReasoningEffort,
    this.daemonDefaultReasoningEffort,
    this.skillsDirs = const <String>[],
    this.skillsDirEnv,
    this.environment,
    this.stage = 3,
    this.snapshotGeneration = 1,
    this.leadCspace,
    this.explicitOpenAiCompatBaseUrl,
  });

  final String? cwd;
  final String? agentHomeDir;
  final String? personaId;
  final String? modelOverride;
  final String? cliExplicitModel;
  final String? sessionSelectedModel;
  final String? startupFallbackModel;
  final String? reasoningEffortOverride;
  final bool hasReasoningEffortOverride;
  final String? cliExplicitReasoningEffort;
  final String? sessionSelectedReasoningEffort;
  final String? daemonDefaultReasoningEffort;
  final List<String> skillsDirs;
  final String? skillsDirEnv;
  final Map<String, String>? environment;
  final int stage;
  final int snapshotGeneration;
  final CapabilityTable? leadCspace;
  final String? explicitOpenAiCompatBaseUrl;
}

/// Structured offline diagnostic report matching `_fm_agent_os/context_inspect` JSON schema ([D-807] §6.3).
class ContextInspectionReport {
  ContextInspectionReport({
    required this.executionRoots,
    required this.runPhase,
    required this.snapshotGeneration,
    required this.personaManifest,
    required this.contextSnapshot,
    required List<String> skillSearchRoots,
    required List<Map<String, dynamic>> accessibleSkills,
    required List<Map<String, dynamic>> hiddenByCapabilities,
    required List<Map<String, dynamic>> skippedSkills,
    required this.effectiveModel,
    required this.selectedModelLayer,
    required this.policySourcePath,
    this.requestedReasoningEffort,
    this.selectedReasoningEffortLayer =
        ReasoningEffortResolutionLayer.unspecified,
    this.predictedReasoningEffortWire =
        const ReasoningEffortWireResolution.notRequested(),
    this.reasoningEffortStaticPrediction = true,
    required this.estimatedInstructionTokens,
    required this.estimatedToolSchemaTokens,
    required this.providerMinCacheTokens,
  })  : skillSearchRoots = List<String>.unmodifiable(skillSearchRoots),
        accessibleSkills =
            List<Map<String, dynamic>>.unmodifiable(accessibleSkills),
        hiddenByCapabilities =
            List<Map<String, dynamic>>.unmodifiable(hiddenByCapabilities),
        skippedSkills = List<Map<String, dynamic>>.unmodifiable(skippedSkills);

  final ExecutionRoots executionRoots;
  final SessionRunPhase runPhase;
  final int snapshotGeneration;
  final PersonaManifest? personaManifest;
  final CompiledContextSnapshot contextSnapshot;
  final List<String> skillSearchRoots;
  final List<Map<String, dynamic>> accessibleSkills;
  final List<Map<String, dynamic>> hiddenByCapabilities;
  final List<Map<String, dynamic>> skippedSkills;
  final ModelIdentifier effectiveModel;
  final ModelResolutionLayer selectedModelLayer;
  final String? policySourcePath;
  final ReasoningEffort? requestedReasoningEffort;
  final ReasoningEffortResolutionLayer selectedReasoningEffortLayer;
  final ReasoningEffortWireResolution predictedReasoningEffortWire;
  final bool reasoningEffortStaticPrediction;
  final int estimatedInstructionTokens;
  final int estimatedToolSchemaTokens;
  final int providerMinCacheTokens;

  int get estimatedSegment0TotalTokens =>
      estimatedInstructionTokens + estimatedToolSchemaTokens;

  bool get meetsMinCacheThreshold =>
      estimatedSegment0TotalTokens >= providerMinCacheTokens;

  Map<String, dynamic> get reasoningEffortResolution => <String, dynamic>{
        'requestedEffort': requestedReasoningEffort?.wireValue,
        'selectedLayer': selectedReasoningEffortLayer.wireValue,
        'effectiveModel': effectiveModel.canonicalId,
        'predictedEffectiveEffort':
            predictedReasoningEffortWire.effectiveEffort?.wireValue,
        'predictedWireField': predictedReasoningEffortWire.wireField,
        'predictedWireValue': predictedReasoningEffortWire.wireValue,
        'shifted': predictedReasoningEffortWire.shifted,
        'staticPrediction': reasoningEffortStaticPrediction,
      };

  Map<String, dynamic> toJson() => <String, dynamic>{
        'executionRoots': executionRoots.toJson(),
        'runPhase': runPhase.wireValue,
        'snapshotGeneration': snapshotGeneration,
        'personaManifest': personaManifest?.toJson(),
        'slots': contextSnapshot.slots
            .map((s) => s.toJson())
            .toList(growable: false),
        'truncationNotice': contextSnapshot.truncationNotice,
        'skills': <String, dynamic>{
          'searchRoots': skillSearchRoots,
          'accessible': accessibleSkills,
          'hiddenByCapabilities': hiddenByCapabilities,
          'skipped': skippedSkills,
        },
        'modelResolution': <String, dynamic>{
          'effectiveModel': effectiveModel.canonicalId,
          'provider': effectiveModel.provider.id,
          'modelName': effectiveModel.modelName,
          'selectedLayer': selectedModelLayer.wireValue,
          'policySourcePath': policySourcePath,
        },
        'reasoningEffortResolution': reasoningEffortResolution,
        'cacheEligibility': <String, dynamic>{
          'estimatedInstructionTokens': estimatedInstructionTokens,
          'estimatedToolSchemaTokens': estimatedToolSchemaTokens,
          'estimatedSegment0TotalTokens': estimatedSegment0TotalTokens,
          'providerMinCacheTokens': providerMinCacheTokens,
          'meetsMinCacheThreshold': meetsMinCacheThreshold,
        },
      };
}

/// Offline diagnostic service computing exact Segment 0 context, skills, model resolution,
/// and prompt cache eligibility with strictly ZERO HTTP calls ([D-807] §6.3, `TA-05`).
class ContextInspectionService {
  const ContextInspectionService({
    this.rootsResolver = const ExecutionRootsResolver(),
    this.personaLoader = const PersonaContextLoader(),
    this.projectRulesLoader = const ProjectRulesLoader(),
    this.contextAssembler = const ContextAssembler(),
    this.tokenEstimator = const TokenEstimator(),
  });

  final ExecutionRootsResolver rootsResolver;
  final PersonaContextLoader personaLoader;
  final ProjectRulesLoader projectRulesLoader;
  final ContextAssembler contextAssembler;
  final TokenEstimator tokenEstimator;

  /// Static provider minimum cache threshold table ([D-807] §6.3; zero network calls).
  static int providerMinCacheTokens(ModelIdentifier model) {
    final lowerName = model.modelName.toLowerCase();
    return switch (model.provider) {
      LlmProviderId.localOllama ||
      LlmProviderId.ollamaCloud ||
      LlmProviderId.openaiCompat =>
        0,
      LlmProviderId.openai => 1024,
      LlmProviderId.gemini => lowerName.contains('pro') ? 2048 : 1024,
      LlmProviderId.openRouter ||
      LlmProviderId.nousPortal =>
        lowerName.contains('haiku') ? 2048 : 1024,
    };
  }

  /// Runs a full offline inspection using the exact same loaders & rules as [KernelBootstrap] (`TA-05`).
  SyscallResult<ContextInspectionReport> inspect(
    ContextInspectionRequest request,
  ) {
    // 1. Resolve ExecutionRoots (validates paths, .jj/repo, personaId, derived identity).
    final rootsRes = rootsResolver.resolveRoots(
      cwd: request.cwd,
      agentHomeDir: request.agentHomeDir,
      personaId: request.personaId,
    );
    if (!rootsRes.ok) {
      return SyscallResult<ContextInspectionReport>.failure(rootsRes.error!);
    }
    final roots = rootsRes.value!;

    // 2. Load PersonaContext & ProjectRules.
    final PersonaContextBundle personaBundle;
    if (roots.isBotMode) {
      final personaRes = personaLoader.load(roots);
      if (!personaRes.ok) {
        return SyscallResult<ContextInspectionReport>.failure(
          personaRes.error!,
        );
      }
      personaBundle = personaRes.value!;
    } else {
      personaBundle = const PersonaContextBundle();
    }

    final runPhase =
        (roots.mode == ExecutionMode.modeB && !personaBundle.hasSoulMd)
            ? SessionRunPhase.bootstrap
            : SessionRunPhase.task;

    final projectRulesSlot = projectRulesLoader.load(roots);

    // 3. Load 5-tier skills with snapshot capture.
    final skillLoader = const SkillDirectoryLoader();
    final scopedRoots = SkillDirectoryLoader.resolveSearchRootsForExecutionRoots(
      executionRoots: roots,
      cliSkillsDirs: request.skillsDirs,
      envSkillsDir: request.skillsDirEnv,
      environment: request.environment,
    );
    final skillRegistry = skillLoader.loadFromScopedRoots(
      scopedRoots,
      captureSnapshot: true,
    );

    // 4. Build VfsNamespace ACL & CSpace.
    final aclPolicy = VfsAclPolicyBuilder.build(
      roots: roots,
      phase: runPhase,
      manifest: personaBundle.manifest,
    );
    final namespace = VfsNamespace(
      workspaceHostRoot: roots.targetWorkspaceDir,
      skillsMount: skillRegistry,
      deniedSubpaths: aclPolicy.deniedSubpaths,
      readOnlySubpaths: aclPolicy.readOnlySubpaths,
      readOnlyExceptionSubpaths: aclPolicy.readOnlyExceptionSubpaths,
      allowedWorkspaceSubpaths: aclPolicy.allowedWorkspaceSubpaths,
    );

    const defaultCapHandle = CapHandle('cap_workspace_rw');
    final cspace = request.leadCspace ??
        switch (request.stage) {
          1 => CapabilityTable.stage1LeadAgent(handle: defaultCapHandle),
          2 => CapabilityTable.stage2LeadAgent(
              workspaceHandle: defaultCapHandle,
            ),
          _ => CapabilityTable.stage3LeadAgent(
              workspaceHandle: defaultCapHandle,
            ),
        };

    // 5. Load exec_policy & assemble Segment 0 + tool schemas (zero HTTP calls).
    final execPolicyLoad = ExecPolicyConfigLoader(
      sessionCwd: roots.targetWorkspaceDir,
      agentHomeDir: roots.agentHomeDir,
      isTargetDerivedFromAgentHome: roots.isTargetDerivedFromAgentHome,
    ).load();
    final execPolicy = execPolicyLoad.config;
    final execRuleSummaries = execPolicy.toPromptRuleSummaries();
    final approvalProfileNames = execPolicy.subprocessApprovalProfiles
        .map((p) => p.wireValue)
        .toList(growable: false)
      ..sort();

    final accessible = skillRegistry.listAccessibleBy(cspace, namespace);
    final accessibleNames = accessible.map((s) => s.name.toLowerCase()).toSet();
    final hiddenByCap = <Map<String, dynamic>>[];
    for (final skill in skillRegistry.allSkills) {
      if (!accessibleNames.contains(skill.name.toLowerCase())) {
        final accessErr = skillRegistry.checkAccess(cspace, namespace, skill);
        hiddenByCap.add(<String, dynamic>{
          'name': skill.name,
          'scope': skill.scope.wireValue,
          'requiredCapabilities': skill.requiredCapabilities
              .map((c) => c.name)
              .toList(growable: false),
          'reason': accessErr?.reason ?? 'SKILL_CAPABILITY_DENIED',
        });
      }
    }

    final kernelBaseInstruction = runPhase == SessionRunPhase.bootstrap
        ? AgentPrompts.bootstrapGenesisInstruction
        : AgentPrompts.buildLeadInstruction(
            stage: request.stage,
            additionalExecRuleSummaries: execRuleSummaries,
            subprocessApprovalProfileNames: approvalProfileNames,
          );

    final skillCatalogText = ContextAssembler.formatSkillCatalog(accessible);
    final snapshot = runPhase == SessionRunPhase.bootstrap
        ? contextAssembler.assemble(
            kernelBaseInstruction: kernelBaseInstruction,
            generation: request.snapshotGeneration,
            estimator: tokenEstimator,
          )
        : contextAssembler.assemble(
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
            generation: request.snapshotGeneration,
            estimator: tokenEstimator,
          );

    // 6. Estimate Segment 0 tool schema tokens identically to KernelBootstrap.
    final isStage2 = request.stage >= 2;
    final isStage3 = request.stage >= 3;
    final allSchemas = _buildSchemasForInspection(
      roots: roots,
      phase: runPhase,
      isStage2: isStage2,
      isStage3: isStage3,
      execPolicy: execPolicy,
      skillRegistry: skillRegistry,
    );
    final tempPcb = ProcessControlBlock(
      pid: 1,
      name: 'lead-agent',
      ring: ProtectionRing.ring2,
      cspace: cspace,
      quota: ResourceQuota.stage2Default,
      namespace: namespace,
      memory: VirtualContextMemory(
        sessionId: 'context_inspect',
        systemInstruction: PinnedSystemInstruction(
          instruction: '',
          tools: const <SyscallToolSchema>[],
        ),
      ),
    );
    final leadTools = (isStage2 || runPhase == SessionRunPhase.bootstrap)
        ? filterToolSchemasForPcb(
            pcb: tempPcb,
            allSchemas: allSchemas,
            alwaysExposeSkillReadTools:
                roots.isBotMode && runPhase == SessionRunPhase.task,
          )
        : allSchemas;

    final pinnedForEstimate = PinnedSystemInstruction(
      instruction: snapshot.compiledInstruction,
      tools: leadTools,
    );
    final totalSegment0Tokens =
        tokenEstimator.estimateSystemSegmentTokens(pinnedForEstimate);
    final instructionTokens = snapshot.estimatedInstructionTokens;
    final toolSchemaTokens = totalSegment0Tokens >= instructionTokens
        ? totalSegment0Tokens - instructionTokens
        : 0;

    // 7. Resolve effective model via 6-stage ModelResolver & 2-layer ModelPolicy (zero HTTP calls).
    final envLoader = LlmEnvLoader(
      sessionCwd: roots.targetWorkspaceDir,
      agentHomeDir: roots.agentHomeDir,
      processEnvironment: request.environment,
    );
    final modelsLoad = ModelsConfigLoader(
      sessionCwd: roots.targetWorkspaceDir,
      agentHomeDir: roots.agentHomeDir,
    ).load();
    final modelPolicy = ModelPolicy(
      config: modelsLoad.config,
      envLoader: envLoader,
      explicitOpenAiCompatBaseUrl: request.explicitOpenAiCompatBaseUrl,
    );
    final resolver = ModelResolver(
      cliExplicitModel: request.cliExplicitModel,
      sessionSelectedModel: request.sessionSelectedModel,
      personaPreferredModel: personaBundle.manifest?.preferredModel,
      personaFallbackModel: personaBundle.manifest?.fallbackModel,
      startupFallbackModel: request.startupFallbackModel,
      modelValidator: modelPolicy.validateModel,
    );
    final modelRes = resolver.resolveDetailed(
      turnOverride: request.modelOverride,
    );
    if (!modelRes.ok) {
      return SyscallResult<ContextInspectionReport>.failure(modelRes.error!);
    }
    final detail = modelRes.value!;

    // 8. Resolve effective reasoning effort and static wire prediction (strictly zero HTTP; [D-1007]).
    final effortResolver = ReasoningEffortResolver(
      cliExplicitReasoningEffort: request.cliExplicitReasoningEffort,
      sessionSelectedReasoningEffort: request.sessionSelectedReasoningEffort,
      personaPreferredReasoningEffort:
          personaBundle.manifest?.preferredReasoningEffort?.wireValue,
      daemonDefaultReasoningEffort: request.daemonDefaultReasoningEffort,
    );
    final effortRes = effortResolver.resolveDetailed(
      turnOverride: request.reasoningEffortOverride,
      hasTurnOverride: request.hasReasoningEffortOverride,
    );
    if (!effortRes.ok) {
      return SyscallResult<ContextInspectionReport>.failure(effortRes.error!);
    }
    final effortDetail = effortRes.value!;
    final predictedWire = ReasoningEffortMapper.resolveStatic(
      detail.model,
      effortDetail.effort,
    );

    return SyscallResult<ContextInspectionReport>.success(
      ContextInspectionReport(
        executionRoots: roots,
        runPhase: runPhase,
        snapshotGeneration: request.snapshotGeneration,
        personaManifest: personaBundle.manifest,
        contextSnapshot: snapshot,
        skillSearchRoots:
            scopedRoots.map((r) => r.rootPath).toList(growable: false),
        accessibleSkills: accessible
            .map(
              (s) => <String, dynamic>{
                'name': s.name,
                'description': s.description,
                'maturity': s.maturity.wireValue,
                'scope': s.scope.wireValue,
                'version': s.version,
                'sourcePath': s.hostFilePath,
                'snapshotSha256': s.snapshotSha256,
                'requiredCapabilities': s.requiredCapabilities
                    .map((c) => c.name)
                    .toList(growable: false),
              },
            )
            .toList(growable: false),
        hiddenByCapabilities: hiddenByCap,
        skippedSkills: skillRegistry.skipped
            .map(
              (s) => <String, dynamic>{
                'sourcePath': s.sourcePath,
                'reason': s.reason,
                'message': s.message,
              },
            )
            .toList(growable: false),
        effectiveModel: detail.model,
        selectedModelLayer: detail.layer,
        policySourcePath: modelsLoad.sourcePath,
        requestedReasoningEffort: effortDetail.effort,
        selectedReasoningEffortLayer: effortDetail.layer,
        predictedReasoningEffortWire: predictedWire,
        reasoningEffortStaticPrediction: true,
        estimatedInstructionTokens: instructionTokens,
        estimatedToolSchemaTokens: toolSchemaTokens,
        providerMinCacheTokens: providerMinCacheTokens(detail.model),
      ),
    );
  }

  /// Inspects an already running [KernelBootstrap] session, reflecting its live `sessionSelectedModel`,
  /// `sessionSelectedReasoningEffort`, and `snapshotGeneration` with zero HTTP calls ([D-807] §6.3, [D-1007]).
  SyscallResult<ContextInspectionReport> inspectBootstrap(
    KernelBootstrap bootstrap, {
    String? modelOverride,
    String? reasoningEffortOverride,
    bool hasReasoningEffortOverride = false,
  }) {
    final modelRes = bootstrap.modelResolver.resolveDetailed(
      turnOverride: modelOverride,
    );
    if (!modelRes.ok) {
      return SyscallResult<ContextInspectionReport>.failure(modelRes.error!);
    }
    final detail = modelRes.value!;
    final effortRes = bootstrap.reasoningEffortResolver.resolveDetailed(
      turnOverride: reasoningEffortOverride,
      hasTurnOverride: hasReasoningEffortOverride,
    );
    if (!effortRes.ok) {
      return SyscallResult<ContextInspectionReport>.failure(effortRes.error!);
    }
    final effortDetail = effortRes.value!;
    final predictedWire = bootstrap.llmRouter.resolveReasoningEffortStatic(
      detail.model,
      effortDetail.effort,
    );
    final snapshot = bootstrap.contextSnapshot;
    final pinned = bootstrap.pcb.memory.systemSegment.pinned;
    final totalSegment0Tokens =
        tokenEstimator.estimateSystemSegmentTokens(pinned);
    final instructionTokens = snapshot.estimatedInstructionTokens;
    final toolSchemaTokens = totalSegment0Tokens >= instructionTokens
        ? totalSegment0Tokens - instructionTokens
        : 0;

    final accessible = bootstrap.skillRegistry.listAccessibleBy(
      bootstrap.pcb.cspace,
      bootstrap.namespace,
    );
    final accessibleNames = accessible.map((s) => s.name.toLowerCase()).toSet();
    final hiddenByCap = <Map<String, dynamic>>[];
    for (final skill in bootstrap.skillRegistry.allSkills) {
      if (!accessibleNames.contains(skill.name.toLowerCase())) {
        final accessErr = bootstrap.skillRegistry.checkAccess(
          bootstrap.pcb.cspace,
          bootstrap.namespace,
          skill,
        );
        hiddenByCap.add(<String, dynamic>{
          'name': skill.name,
          'scope': skill.scope.wireValue,
          'requiredCapabilities': skill.requiredCapabilities
              .map((c) => c.name)
              .toList(growable: false),
          'reason': accessErr?.reason ?? 'SKILL_CAPABILITY_DENIED',
        });
      }
    }

    final scopedRoots = SkillDirectoryLoader.resolveSearchRootsForExecutionRoots(
      executionRoots: bootstrap.executionRoots,
    );

    return SyscallResult<ContextInspectionReport>.success(
      ContextInspectionReport(
        executionRoots: bootstrap.executionRoots,
        runPhase: bootstrap.runPhase,
        snapshotGeneration: bootstrap.snapshotGeneration,
        personaManifest: bootstrap.personaManifest,
        contextSnapshot: snapshot,
        skillSearchRoots:
            scopedRoots.map((r) => r.rootPath).toList(growable: false),
        accessibleSkills: accessible
            .map(
              (s) => <String, dynamic>{
                'name': s.name,
                'description': s.description,
                'maturity': s.maturity.wireValue,
                'scope': s.scope.wireValue,
                'version': s.version,
                'sourcePath': s.hostFilePath,
                'snapshotSha256': s.snapshotSha256,
                'requiredCapabilities': s.requiredCapabilities
                    .map((c) => c.name)
                    .toList(growable: false),
              },
            )
            .toList(growable: false),
        hiddenByCapabilities: hiddenByCap,
        skippedSkills: bootstrap.skillRegistry.skipped
            .map(
              (s) => <String, dynamic>{
                'sourcePath': s.sourcePath,
                'reason': s.reason,
                'message': s.message,
              },
            )
            .toList(growable: false),
        effectiveModel: detail.model,
        selectedModelLayer: detail.layer,
        policySourcePath: bootstrap.modelPolicySourcePath,
        requestedReasoningEffort: effortDetail.effort,
        selectedReasoningEffortLayer: effortDetail.layer,
        predictedReasoningEffortWire: predictedWire,
        reasoningEffortStaticPrediction: true,
        estimatedInstructionTokens: instructionTokens,
        estimatedToolSchemaTokens: toolSchemaTokens,
        providerMinCacheTokens: providerMinCacheTokens(detail.model),
      ),
    );
  }

  static List<SyscallToolSchema> _buildSchemasForInspection({
    required ExecutionRoots roots,
    required SessionRunPhase phase,
    required bool isStage2,
    required bool isStage3,
    required ExecPolicyConfig execPolicy,
    required SkillRegistry skillRegistry,
  }) {
    if (phase == SessionRunPhase.bootstrap) {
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
      ];
    }

    final jjSchemas = isStage2
        ? JjDriver.allToolSchemas()
        : JjDriver.allToolSchemas()
            .where(
              (s) =>
                  s.name != 'sys_jj_merge' &&
                  s.name != 'sys_jj_conflicts' &&
                  s.name != 'sys_jj_integrate',
            )
            .toList(growable: false);

    return <SyscallToolSchema>[
      ...HostFsDriver.allToolSchemas(),
      ...jjSchemas,
      ...Win32JobExecDriver.toolSchemas(policy: execPolicy),
      buildMemPageinToolSchema(),
      if (isStage2) ...buildProcessToolSchemas(),
      if (isStage2) buildWebSearchToolSchema(),
      if (isStage2) buildWebFetchToolSchema(),
      if (isStage3) ...buildMcpToolSchemas(),
      if (isStage3) StackedTaskManager.buildToolSchema(),
      if (roots.isBotMode || skillRegistry.isNotEmpty)
        ...SkillSyscallDriver.toolSchemas(),
      if (roots.isBotMode) ...buildStructuredStopToolSchemas(),
      if (roots.isBotMode && phase == SessionRunPhase.task)
        ...buildPersonaBoardToolSchemas(),
    ];
  }
}
