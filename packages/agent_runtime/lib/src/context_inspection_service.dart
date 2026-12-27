import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';

import 'kernel_bootstrap.dart';
import 'model_resolver.dart';
import 'services/service_registry.dart';
import 'services/system_service.dart';
import 'syscalls/syscall_catalog.dart';

/// Input parameters for zero-HTTP offline context inspection ([D-807] §6.3, `TA-05`, [D-1302]).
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
    this.providerBaseUrls = const <String, String>{},
    this.enableStructuredStopSyscalls = false,
    this.services = const <SystemService>[],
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
  final Map<String, String> providerBaseUrls;

  /// Explicitly enables `sys_request_input` / `sys_report_blocked` in Mode A,
  /// matching [KernelBootstrapConfig.enableStructuredStopSyscalls] ([D-1302]).
  final bool enableStructuredStopSyscalls;

  /// Ring 1 services whose session contributions are reflected in offline
  /// inspection ([D-2011]; empty by default for legacy offline callers).
  final List<SystemService> services;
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
    this.effectiveCspace,
    List<SyscallToolSchema> leadToolSchemas = const <SyscallToolSchema>[],
    List<Map<String, dynamic>> mountedServices = const <Map<String, dynamic>>[],
  })  : skillSearchRoots = List<String>.unmodifiable(skillSearchRoots),
        accessibleSkills =
            List<Map<String, dynamic>>.unmodifiable(accessibleSkills),
        hiddenByCapabilities =
            List<Map<String, dynamic>>.unmodifiable(hiddenByCapabilities),
        skippedSkills = List<Map<String, dynamic>>.unmodifiable(skippedSkills),
        leadToolSchemas = List<SyscallToolSchema>.unmodifiable(leadToolSchemas),
        mountedServices =
            List<Map<String, dynamic>>.unmodifiable(mountedServices);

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

  /// Effective LeadAgent [CapabilityTable] used during compilation (diagnostic-only, not part of wire JSON).
  final CapabilityTable? effectiveCspace;

  /// Effective filtered [SyscallToolSchema] list used to estimate [estimatedToolSchemaTokens] (diagnostic-only).
  final List<SyscallToolSchema> leadToolSchemas;

  /// Mounted Ring 1 services summary sorted ascending by `id` ([D-2217]).
  final List<Map<String, dynamic>> mountedServices;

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
        'mountedServices': mountedServices,
      };
}

/// Offline diagnostic service computing exact Segment 0 context, skills, model resolution,
/// and prompt cache eligibility with strictly ZERO HTTP calls ([D-807] §6.3, `TA-05`, [D-1302]).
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
      LlmProviderId.nousPortal ||
      LlmProviderId.opencodeGo =>
        lowerName.contains('haiku') ? 2048 : 1024,
      _ => 0,
    };
  }

  /// Runs a full offline inspection using the exact same [SessionContextCompiler]
  /// as [KernelBootstrap] (`TA-05`, [D-1302]).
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

    // 2. Load exec_policy, offline env/models config, & compile Segment 0 / CSpace / tool schemas via shared SessionContextCompiler.
    final execPolicyLoad = ExecPolicyConfigLoader(
      sessionCwd: roots.targetWorkspaceDir,
      agentHomeDir: roots.agentHomeDir,
      isTargetDerivedFromAgentHome: roots.isTargetDerivedFromAgentHome,
    ).load();
    final envLoader = LlmEnvLoader(
      sessionCwd: roots.targetWorkspaceDir,
      agentHomeDir: roots.agentHomeDir,
      processEnvironment: request.environment,
    );
    final modelsLoad = ModelsConfigLoader(
      sessionCwd: roots.targetWorkspaceDir,
      agentHomeDir: roots.agentHomeDir,
    ).load();

    final compiler = SessionContextCompiler(
      personaLoader: personaLoader,
      projectRulesLoader: projectRulesLoader,
      contextAssembler: contextAssembler,
      tokenEstimator: tokenEstimator,
    );
    // Merge Ring 1 service contributions via ServiceRegistry ([D-2011], [D-2217], [D-3010]).
    final serviceRegistry = ServiceRegistry(request.services);
    final serviceCapabilities = <CapabilityEntry>[];
    final serviceReadOnlySubpaths = <String>[];
    final serviceWritableExceptions = <String>[];
    final serviceStage3Bullets = <String>[];
    final compilationContext = ServiceSessionCompilationContext(
      roots: roots,
      stage: request.stage,
      isGroupChatSession: false,
      isConsultSession: false,
      isOfflineInspection: true,
      environment: request.environment,
      envLoader: envLoader,
      modelsConfig: modelsLoad.config,
    );
    for (final service in serviceRegistry.sortedServices) {
      final contribution = service.contributeToSession(compilationContext);
      serviceCapabilities.addAll(contribution.extraServiceCapabilities);
      serviceReadOnlySubpaths.addAll(contribution.extraBotHomeReadOnlySubpaths);
      serviceWritableExceptions
          .addAll(contribution.extraBotHomeWritableExceptionSubpaths);
      serviceStage3Bullets.addAll(contribution.extraStage3ToolBullets);
    }
    final compiledRes = compiler.compile(
      roots: roots,
      stage: request.stage,
      execPolicy: execPolicyLoad.config,
      skillsDirs: request.skillsDirs,
      skillsDirEnv: request.skillsDirEnv,
      environment: request.environment,
      leadCspace: request.leadCspace,
      enableStructuredStopSyscalls: request.enableStructuredStopSyscalls,
      extraServiceCapabilities: serviceCapabilities,
      extraBotHomeReadOnlySubpaths: serviceReadOnlySubpaths,
      extraBotHomeWritableExceptionSubpaths: serviceWritableExceptions,
      extraStage3ToolBullets: serviceStage3Bullets,
      serviceRegistry: serviceRegistry.isEmpty ? null : serviceRegistry,
      generation: request.snapshotGeneration,
    );
    if (!compiledRes.ok) {
      return SyscallResult<ContextInspectionReport>.failure(compiledRes.error!);
    }
    final compiled = compiledRes.value!;

    // 3. Estimate Segment 0 tool schema tokens identically to KernelBootstrap.
    final totalSegment0Tokens = tokenEstimator.estimateSystemSegmentTokens(
      compiled.pinnedSystemInstruction,
    );
    final instructionTokens = compiled.contextSnapshot.estimatedInstructionTokens;
    final toolSchemaTokens = totalSegment0Tokens >= instructionTokens
        ? totalSegment0Tokens - instructionTokens
        : 0;

    // 4. Resolve effective model via 7-stage ModelResolver & 2-layer ModelPolicy (zero HTTP calls; [D-1501]).
    final modelPolicy = ModelPolicy(
      config: modelsLoad.config,
      envLoader: envLoader,
      explicitOpenAiCompatBaseUrl: request.explicitOpenAiCompatBaseUrl,
      providerBaseUrls: request.providerBaseUrls,
    );
    final resolver = ModelResolver(
      cliExplicitModel: request.cliExplicitModel,
      sessionSelectedModel: request.sessionSelectedModel,
      personaPreferredModel: compiled.personaBundle.manifest?.preferredModel,
      personaFallbackModel: compiled.personaBundle.manifest?.fallbackModel,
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

    // 5. Resolve effective reasoning effort and static wire prediction (strictly zero HTTP; [D-1007]).
    final effortResolver = ReasoningEffortResolver(
      cliExplicitReasoningEffort: request.cliExplicitReasoningEffort,
      sessionSelectedReasoningEffort: request.sessionSelectedReasoningEffort,
      personaPreferredReasoningEffort:
          compiled.personaBundle.manifest?.preferredReasoningEffort?.wireValue,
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
        runPhase: compiled.runPhase,
        snapshotGeneration: request.snapshotGeneration,
        personaManifest: compiled.personaBundle.manifest,
        contextSnapshot: compiled.contextSnapshot,
        skillSearchRoots: compiled.scopedSkillRoots
            .map((r) => r.rootPath)
            .toList(growable: false),
        accessibleSkills: _serializeAccessibleSkills(compiled.accessibleSkills),
        hiddenByCapabilities: compiled.hiddenByCapabilities,
        skippedSkills: _serializeSkippedSkills(compiled.skillRegistry.skipped),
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
        effectiveCspace: compiled.cspace,
        leadToolSchemas: compiled.pinnedSystemInstruction.tools,
        mountedServices: serviceRegistry.isEmpty
            ? const <Map<String, dynamic>>[]
            : serviceRegistry.buildMountedServicesReport(
                cspace: compiled.cspace,
                schemaContext: SyscallSchemaBuildContext(
                  roots: roots,
                  phase: compiled.runPhase,
                  isStage2Multiprocess: request.stage >= 2,
                  isStage3Team: request.stage >= 3,
                  execPolicy: execPolicyLoad.config,
                  skillRegistry: compiled.skillRegistry,
                  enableStructuredStop: compiled.enableStructuredStop,
                  isConsultSession: false,
                  isGroupChatSession: false,
                ),
                leadToolSchemas: compiled.pinnedSystemInstruction.tools,
                tokenEstimator: tokenEstimator,
              ),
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
    Map<String, String>? environment,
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
    final hiddenByCap = SessionContextCompiler.collectHiddenSkills(
      skillRegistry: bootstrap.skillRegistry,
      cspace: bootstrap.pcb.cspace,
      namespace: bootstrap.namespace,
      accessibleSkills: accessible,
    );

    final scopedRoots = SkillDirectoryLoader.resolveSearchRootsForExecutionRoots(
      executionRoots: bootstrap.executionRoots,
      cliSkillsDirs: bootstrap.skillsDirs,
      envSkillsDir: bootstrap.skillsDirEnv,
      environment: environment,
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
        accessibleSkills: _serializeAccessibleSkills(accessible),
        hiddenByCapabilities: hiddenByCap,
        skippedSkills: _serializeSkippedSkills(bootstrap.skillRegistry.skipped),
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
        effectiveCspace: bootstrap.pcb.cspace,
        leadToolSchemas: pinned.tools,
        mountedServices: bootstrap.serviceRegistry == null ||
                bootstrap.serviceRegistry!.isEmpty
            ? const <Map<String, dynamic>>[]
            : bootstrap.serviceRegistry!.buildMountedServicesReport(
                cspace: bootstrap.pcb.cspace,
                schemaContext: SyscallSchemaBuildContext(
                  roots: bootstrap.executionRoots,
                  phase: bootstrap.runPhase,
                  isStage2Multiprocess: bootstrap.stage >= 2,
                  isStage3Team: bootstrap.stage >= 3,
                  execPolicy: bootstrap.execPolicy,
                  skillRegistry: bootstrap.skillRegistry,
                  enableStructuredStop: bootstrap.enableStructuredStopSyscalls,
                  isConsultSession: bootstrap.isConsultSession,
                  isGroupChatSession: bootstrap.isGroupChatSession,
                  extensionEntries: bootstrap.extensionCatalogEntries,
                ),
                leadToolSchemas: pinned.tools,
                tokenEstimator: tokenEstimator,
              ),
      ),
    );
  }

  static List<Map<String, dynamic>> _serializeAccessibleSkills(
    List<SkillManifest> accessible,
  ) {
    return accessible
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
        .toList(growable: false);
  }

  static List<Map<String, dynamic>> _serializeSkippedSkills(
    List<SkillLoadSkip> skipped,
  ) {
    return skipped
        .map(
          (s) => <String, dynamic>{
            'sourcePath': s.sourcePath,
            'reason': s.reason,
            'message': s.message,
          },
        )
        .toList(growable: false);
  }
}
