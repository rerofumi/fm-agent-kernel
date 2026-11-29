import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;

import 'acp_approval_handler.dart';
import 'acp_event_mapper.dart';
import 'json_rpc_peer.dart';

/// Bootstrap factory signature allowing tests to customize [KernelBootstrapConfig]
/// (e.g., injecting mock LLM drivers) while keeping ACP wiring identical ([D-018]).
typedef AcpBootstrapFactory = KernelBootstrap Function(
  KernelBootstrapConfig config,
);

/// Default model options advertised in `session/new` and `session/set_config_option` ([D-018]).
class AcpModelOption {
  const AcpModelOption({
    required this.value,
    required this.name,
    required this.description,
  });

  final String value;
  final String name;
  final String description;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'value': value,
      'name': name,
      'description': description,
    };
  }
}

/// Configuration options for [AcpServer] ([D-018], [D-022], [D-219], [D-801]..[D-818]).
class AcpServerConfig {
  const AcpServerConfig({
    this.startupModel,
    this.startupFallbackModel,
    this.defaultAgentHomeDir,
    this.systemInstruction,
    this.localOllamaBaseUrl,
    this.ollamaCloudBaseUrl,
    this.openRouterBaseUrl,
    this.openAiBaseUrl,
    this.geminiBaseUrl,
    this.nousPortalBaseUrl,
    this.openAiCompatBaseUrl,
    this.modelPolicy,
    this.execPolicy,
    this.modelCatalogService,
    this.maxStepsPerTurn = 64,
    this.maxSyscallsPerTurn,
    this.jjExecutable = 'jj',
    this.skillsDirs = const <String>[],
    this.skillsDirEnv,
    this.maxContextTokens,
    this.mcpServers = const <McpServerSpec>[],
    this.bootstrapFactory,
    this.clock,
    this.sessionIdleEvictThreshold = const Duration(minutes: 30),
    this.snapshotIdleReloadThreshold = const Duration(minutes: 15),
    this.retrospectiveIdleDelay = const Duration(minutes: 3),
    this.retrospectiveExecutor,
    this.providerExecutionQueue,
    this.repoLockRegistry,
  });

  final String? startupModel;

  /// Daemon-level fallback default model (`--default-model`, Priority 5 in [ModelResolver]; [D-807]).
  final String? startupFallbackModel;

  /// Optional default Bot Home directory (`--bot-home`; [D-802]).
  final String? defaultAgentHomeDir;

  final String? systemInstruction;
  final String? localOllamaBaseUrl;
  final String? ollamaCloudBaseUrl;
  final String? openRouterBaseUrl;
  final String? openAiBaseUrl;
  final String? geminiBaseUrl;
  final String? nousPortalBaseUrl;
  final String? openAiCompatBaseUrl;

  /// Optional explicit [ModelPolicy] override (primarily for tests, [D-410]).
  final ModelPolicy? modelPolicy;

  /// Optional explicit [ExecPolicyConfig] override (primarily for tests, [D-510]).
  final ExecPolicyConfig? execPolicy;

  /// Optional shared [ModelCatalogService] instance ([D-409], [D-410]).
  final ModelCatalogService? modelCatalogService;

  final int maxStepsPerTurn;
  final int? maxSyscallsPerTurn;
  final String jjExecutable;

  /// Repeatable `--skills-dir <path>` directories in priority order ([D-203], [D-219]).
  final List<String> skillsDirs;

  /// Captured `AGENT_OS_SKILLS_DIR` environment value for session skill loading ([D-203], [D-219]).
  final String? skillsDirEnv;

  /// Optional session-wide effective context window cap (`--max-context-tokens`) ([D-316], [D-320]).
  final int? maxContextTokens;

  /// CLI `--mcp-server` specifications merged with `session/new` `mcpServers` ([D-303], [D-320]).
  final List<McpServerSpec> mcpServers;

  final AcpBootstrapFactory? bootstrapFactory;

  /// Injectable clock for idle eviction, context reload, and retrospective scheduling (`TA-03`).
  final DateTime Function()? clock;

  /// Idle threshold before [ActorSessionManager.sweepIdleSessions] evicts a session to disk.
  final Duration sessionIdleEvictThreshold;

  /// Idle threshold before pending context updates trigger a Segment 0 reload.
  final Duration snapshotIdleReloadThreshold;

  /// Idle delay after a substantive Bot turn before triggering retrospective distillation.
  final Duration retrospectiveIdleDelay;

  /// Optional custom [RetrospectiveJobExecutor] override (primarily for tests).
  final RetrospectiveJobExecutor? retrospectiveExecutor;

  /// Optional shared [ProviderExecutionQueue] (defaults to a single daemon-wide instance, `TA-01`).
  final ProviderExecutionQueue? providerExecutionQueue;

  /// Optional shared [JjRepositoryLockRegistry] (defaults to a single daemon-wide instance, [D-813]).
  final JjRepositoryLockRegistry? repoLockRegistry;
}

/// ACP v1 JSON-RPC 2.0 `stdio` server hosting `KernelBootstrap` sessions ([D-018]..[D-020], [D-801]..[D-818]).
class AcpServer {
  AcpServer({
    required JsonRpcPeer peer,
    this.config = const AcpServerConfig(),
  }) : _peer = peer {
    if (config.modelCatalogService != null) {
      _modelCatalogService = config.modelCatalogService!;
      _ownsModelCatalogService = false;
    } else {
      _modelCatalogService = ModelCatalogService(
        localOllamaBaseUrl: config.localOllamaBaseUrl,
        ollamaCloudBaseUrl: config.ollamaCloudBaseUrl,
        openRouterBaseUrl: config.openRouterBaseUrl,
        openAiBaseUrl: config.openAiBaseUrl,
        geminiBaseUrl: config.geminiBaseUrl,
        nousPortalBaseUrl: config.nousPortalBaseUrl,
        openAiCompatBaseUrl: config.openAiCompatBaseUrl,
        onWarning: (msg) => stderr.writeln('[model_catalog] $msg'),
      );
      _ownsModelCatalogService = true;
    }

    // Daemon-wide singletons shared across all sessions, workers, and retrospective jobs (`TA-01`, [D-813]).
    providerQueue = config.providerExecutionQueue ??
        ProviderExecutionQueue(clock: config.clock);
    repoLockRegistry = config.repoLockRegistry ?? JjRepositoryLockRegistry();

    final retroExecutor = config.retrospectiveExecutor ??
        RetrospectiveRunner(
          repoLockRegistry: repoLockRegistry,
          providerQueue: providerQueue,
          modelPolicy: config.modelPolicy,
          startupModel: config.startupModel,
          startupFallbackModel: config.startupFallbackModel,
          localOllamaBaseUrl: config.localOllamaBaseUrl,
          ollamaCloudBaseUrl: config.ollamaCloudBaseUrl,
          openRouterBaseUrl: config.openRouterBaseUrl,
          openAiBaseUrl: config.openAiBaseUrl,
          geminiBaseUrl: config.geminiBaseUrl,
          nousPortalBaseUrl: config.nousPortalBaseUrl,
          openAiCompatBaseUrl: config.openAiCompatBaseUrl,
          jjExecutable: config.jjExecutable,
          clock: config.clock,
        );

    jobScheduler = BackgroundJobScheduler(
      repoLockRegistry: repoLockRegistry,
      providerQueue: providerQueue,
      executor: retroExecutor,
      retrospectiveIdleDelay: config.retrospectiveIdleDelay,
      jjExecutable: config.jjExecutable,
      clock: config.clock,
      onGrowthEvent: (event) {
        if (!_disposed) {
          _peer.sendNotification('_fm_agent_os/growth_event', event.toJson());
        }
      },
      onSkillsLearned: (homeDir, personaId, learnedSkills, {growthNotice}) {
        actorManager.applyLearnedSkillsToActiveSessions(
          homeDir,
          personaId,
          learnedSkills,
          growthNotice: growthNotice,
        );
      },
    );

    actorManager = ActorSessionManager(
      providerQueue: providerQueue,
      repoLockRegistry: repoLockRegistry,
      jobScheduler: jobScheduler,
      clock: config.clock,
      sessionIdleEvictThreshold: config.sessionIdleEvictThreshold,
      snapshotIdleReloadThreshold: config.snapshotIdleReloadThreshold,
      bootstrapFactory: _createManagedBootstrap,
      jjExecutable: config.jjExecutable,
    );

    if (config.defaultAgentHomeDir != null &&
        config.defaultAgentHomeDir!.trim().isNotEmpty) {
      _knownAgentHomeDirs.add(
        p.normalize(p.absolute(config.defaultAgentHomeDir!.trim())),
      );
    }

    _peer.onRequest = _handleRequest;
    _peer.onNotification = _handleNotification;
  }

  static const int protocolVersion = 1;

  static const List<AcpModelOption> defaultModelCatalog = <AcpModelOption>[
    AcpModelOption(
      value: 'local-ollama/gemma4:12b',
      name: 'Local Ollama: gemma4:12b',
      description: 'Local Ollama default model',
    ),
    AcpModelOption(
      value: 'local-ollama/qwen3.8:27b',
      name: 'Local Ollama: qwen3.8:27b',
      description: 'Local Ollama 27B tool-calling model',
    ),
    AcpModelOption(
      value: 'local-ollama/ministral-3:14b',
      name: 'Local Ollama: ministral-3:14b',
      description: 'Local Ollama 14B model',
    ),
    AcpModelOption(
      value: 'ollama-cloud/gpt-oss:120b',
      name: 'Ollama Cloud: gpt-oss:120b',
      description: 'Ollama Cloud model (requires OLLAMA_API_KEY)',
    ),
    AcpModelOption(
      value: 'openrouter/anthropic/claude-sonnet-4',
      name: 'OpenRouter: Claude Sonnet 4',
      description: 'OpenRouter Anthropic Claude (requires OPENROUTER_API_KEY)',
    ),
    AcpModelOption(
      value: 'openrouter/openai/gpt-4.1',
      name: 'OpenRouter: GPT-4.1',
      description: 'OpenRouter OpenAI GPT-4.1 (requires OPENROUTER_API_KEY)',
    ),
  ];

  final JsonRpcPeer _peer;
  final AcpServerConfig config;
  late final ModelCatalogService _modelCatalogService;
  late final bool _ownsModelCatalogService;

  /// Daemon-wide single [ProviderExecutionQueue] shared across all sessions & workers (`TA-01`).
  late final ProviderExecutionQueue providerQueue;

  /// Daemon-wide single [JjRepositoryLockRegistry] shared across all sessions & workers ([D-813]).
  late final JjRepositoryLockRegistry repoLockRegistry;

  /// Daemon-wide persistent [BackgroundJobScheduler] independent of parent turns ([D-808]).
  late final BackgroundJobScheduler jobScheduler;

  /// Daemon-wide [ActorSessionManager] managing concurrent `SessionKey` sessions ([D-815]).
  late final ActorSessionManager actorManager;

  final Map<String, _AcpSession> _sessions = <String, _AcpSession>{};
  final Map<String, _AcpEventBinding> _pendingBindingsBySessionId =
      <String, _AcpEventBinding>{};
  final Set<String> _knownAgentHomeDirs = <String>{};
  bool _disposed = false;

  /// Active session IDs currently registered in this server.
  Iterable<String> get sessionIds => _sessions.keys;

  /// Requests cooperative cancellation of any currently active turns across sessions.
  void cancelActiveTurns([String reason = 'Server shutting down']) {
    for (final session in _sessions.values) {
      actorManager.cancelPrompt(session.sessionId, reason);
      session.bootstrap.processRunner.cancelActiveTurn(reason);
    }
  }

  /// Cancels active turns, cleanly stops background jobs (`TA-03`), persists & disposes
  /// all actor sessions, and flushes audit logs.
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    cancelActiveTurns('AcpServer.dispose');
    await jobScheduler.dispose();
    final sessions = _sessions.values.toList(growable: false);
    _sessions.clear();
    for (final session in sessions) {
      await session.eventSubscription.cancel();
    }
    await actorManager.dispose();
    if (_ownsModelCatalogService) {
      _modelCatalogService.close();
    }
  }

  KernelBootstrap _createManagedBootstrap(KernelBootstrapConfig cfg) {
    final bootstrap = config.bootstrapFactory != null
        ? config.bootstrapFactory!(cfg)
        : KernelBootstrap.create(cfg);

    final binding = _pendingBindingsBySessionId.remove(bootstrap.sessionId) ??
        (cfg.sessionId != null
            ? _pendingBindingsBySessionId.remove(cfg.sessionId!)
            : null);
    if (binding != null) {
      final mapper = AcpEventMapper(
        sessionId: bootstrap.sessionId,
        peer: _peer,
        namespace: bootstrap.namespace,
        jjContext: bootstrap.pcb.jjContext,
        redactor: bootstrap.redactor,
        contextWindowSize: cfg.maxContextTokens ??
            bootstrap.pcb.quota.maxTotalTokens ??
            32768,
      );
      binding.mapper = mapper;
      bootstrap.approvalGate.onGrantConsumed = mapper.recordGrantConsumed;
      binding.eventSubscription =
          bootstrap.processRunner.events.listen(mapper.onAgentLoopEvent);
    }
    return bootstrap;
  }

  Future<Object?> _handleRequest(
    String method,
    Map<String, dynamic> params,
  ) async {
    return switch (method) {
      'initialize' => _onInitialize(params),
      'session/new' => _onSessionNew(params),
      'session/set_config_option' => _onSetConfigOption(params),
      'session/set_mode' => _onSetMode(params),
      'session/prompt' => _onSessionPrompt(params),
      '_fm_agent_os/tx_rollback' => _onTxRollback(params),
      '_fm_agent_os/status' => _onStatus(params),
      '_fm_agent_os/signal' => _onSignal(params),
      '_fm_agent_os/processes' => _onProcesses(params),
      '_fm_agent_os/stack_list' => _onStackList(params),
      '_fm_agent_os/stack_create' => _onStackCreate(params),
      '_fm_agent_os/stack_update' => _onStackUpdate(params),
      '_fm_agent_os/stack_edit' => _onStackEdit(params),
      '_fm_agent_os/stack_sync' => _onStackSync(params),
      '_fm_agent_os/jj_diff' => _onJjDiff(params),
      '_fm_agent_os/tx_squash' => _onTxSquash(params),
      '_fm_agent_os/context_inspect' => _onContextInspect(params),
      '_fm_agent_os/context_reload' => _onContextReload(params),
      '_fm_agent_os/reflect' => _onReflect(params),
      '_fm_agent_os/skills_list' => _onSkillsList(params),
      '_fm_agent_os/growth_timeline' => _onGrowthTimeline(params),
      '_fm_agent_os/session_resume' => _onSessionResume(params),
      _ => throw JsonRpcException(
          JsonRpcErrorCodes.methodNotFound,
          'Method not found: $method',
        ),
    };
  }

  Future<void> _handleNotification(
    String method,
    Map<String, dynamic> params,
  ) async {
    switch (method) {
      case 'session/cancel':
        final sessionId = params['sessionId'];
        if (sessionId is String) {
          actorManager.cancelPrompt(sessionId, 'ACP session/cancel');
          final session = _sessions[sessionId];
          session?.bootstrap.processRunner.cancelActiveTurn('ACP session/cancel');
        }
        return;
      default:
        // Unknown notifications (including `_` extensions) are ignored per JSON-RPC 2.0 & ACP.
        return;
    }
  }

  Map<String, dynamic> _onInitialize(Map<String, dynamic> params) {
    final clientProto = params['protocolVersion'];
    if (clientProto != null && clientProto is! int) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: protocolVersion must be an integer.',
      );
    }

    return <String, dynamic>{
      'protocolVersion': protocolVersion,
      'agentInfo': <String, dynamic>{
        'name': 'fm-agent-os',
        'version': '0.1.0',
      },
      'agentCapabilities': <String, dynamic>{
        'promptCapabilities': <String, dynamic>{
          'embeddedContext': true,
        },
      },
      'authMethods': const <Object>[],
    };
  }

  Future<Map<String, dynamic>> _onSessionNew(
    Map<String, dynamic> params,
  ) async {
    final rawCwd = params['cwd'];
    if (rawCwd != null && rawCwd is! String) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: cwd must be a non-empty absolute path.',
      );
    }

    final rawMcpServers = params['mcpServers'];
    if (rawMcpServers != null && rawMcpServers is! List) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: mcpServers must be a list.',
      );
    }
    final sessionMcpSpecs = _parseSessionMcpServers(rawMcpServers as List?);
    final mergedMcpServers = _mergeMcpServers(
      cliSpecs: config.mcpServers,
      sessionSpecs: sessionMcpSpecs,
    );

    int? sessionMaxContextTokens;
    String? metaAgentHomeDir;
    String? metaPersonaId;
    String? metaContextId;
    var resumeExisting = true;
    final rawNewMeta = params['_meta'];
    if (rawNewMeta != null) {
      if (rawNewMeta is! Map) {
        throw const JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: _meta must be an object.',
        );
      }
      final rawCap = rawNewMeta['fm_agent_os/maxContextTokens'];
      if (rawCap != null) {
        if (rawCap is! int || rawCap <= 0) {
          throw const JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            'Invalid params: _meta["fm_agent_os/maxContextTokens"] must be a positive integer.',
          );
        }
        sessionMaxContextTokens = rawCap;
      }
      final rawHome = rawNewMeta['fm_agent_os/agentHomeDir'];
      if (rawHome != null) {
        if (rawHome is! String || rawHome.trim().isEmpty) {
          throw const JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            'Invalid params: _meta["fm_agent_os/agentHomeDir"] must be a non-empty string.',
          );
        }
        metaAgentHomeDir = rawHome.trim();
      }
      final rawPersona = rawNewMeta['fm_agent_os/personaId'];
      if (rawPersona != null) {
        if (rawPersona is! String || rawPersona.trim().isEmpty) {
          throw const JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            'Invalid params: _meta["fm_agent_os/personaId"] must be a non-empty string.',
          );
        }
        metaPersonaId = rawPersona.trim();
      }
      final rawContextId = rawNewMeta['fm_agent_os/contextId'];
      if (rawContextId != null) {
        if (rawContextId is! String || rawContextId.trim().isEmpty) {
          throw const JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            'Invalid params: _meta["fm_agent_os/contextId"] must be a non-empty string.',
          );
        }
        metaContextId = rawContextId.trim();
      }
      final rawResume = rawNewMeta['fm_agent_os/resume'];
      if (rawResume != null) {
        if (rawResume is! bool) {
          throw const JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            'Invalid params: _meta["fm_agent_os/resume"] must be a boolean.',
          );
        }
        resumeExisting = rawResume;
      }
    }

    final effectiveMaxContextTokens =
        sessionMaxContextTokens ?? config.maxContextTokens;
    final effectiveAgentHomeDir = metaAgentHomeDir ??
        (config.defaultAgentHomeDir != null &&
                config.defaultAgentHomeDir!.trim().isNotEmpty
            ? config.defaultAgentHomeDir!.trim()
            : null);

    final trimmedCwd = (rawCwd as String?)?.trim() ?? '';
    if (trimmedCwd.isEmpty && effectiveAgentHomeDir == null) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: cwd must be a non-empty absolute path.',
      );
    }

    final rootsRes = ExecutionRootsResolver.resolve(
      cwd: trimmedCwd.isEmpty ? null : trimmedCwd,
      agentHomeDir: effectiveAgentHomeDir,
      personaId: metaPersonaId,
    );
    if (!rootsRes.ok) {
      _throwMappedSyscallError(rootsRes.error!);
    }
    final roots = rootsRes.value!;
    final normalizedCwd = roots.targetWorkspaceDir;
    if (roots.agentHomeDir != null) {
      _knownAgentHomeDirs.add(roots.agentHomeDir!);
    }

    final ModelPolicy effectivePolicy;
    if (config.modelPolicy != null) {
      effectivePolicy = config.modelPolicy!;
    } else {
      final loadResult = ModelsConfigLoader(
        sessionCwd: normalizedCwd,
        agentHomeDir: roots.agentHomeDir,
      ).load();
      for (final warning in loadResult.warnings) {
        stderr.writeln('[models_config] $warning');
      }
      providerQueue.applyModelsConfig(loadResult.config);
      effectivePolicy = ModelPolicy(
        config: loadResult.config,
        envLoader: LlmEnvLoader(
          sessionCwd: normalizedCwd,
          agentHomeDir: roots.agentHomeDir,
        ),
        explicitOpenAiCompatBaseUrl: config.openAiCompatBaseUrl,
      );
    }

    final rawStartupModel = config.startupModel?.trim();
    final hasStartupModel =
        rawStartupModel != null && rawStartupModel.isNotEmpty;
    if (hasStartupModel || !roots.isBotMode) {
      final targetModelStr = hasStartupModel
          ? rawStartupModel
          : (config.startupFallbackModel?.trim().isNotEmpty == true
              ? config.startupFallbackModel!.trim()
              : ModelResolver.stage1DefaultModelId);
      final parsedTarget = ModelIdentifier.parse(targetModelStr);
      if (!parsedTarget.ok) {
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          parsedTarget.error!.message,
          data: parsedTarget.error!.toJson(),
        );
      }
      final startupPolicyErr =
          effectivePolicy.validateModel(parsedTarget.value!);
      if (startupPolicyErr != null) {
        final message = hasStartupModel
            ? startupPolicyErr.message
            : 'Default startup model "$targetModelStr" is disabled or excluded by .agent_os/models.json. Specify an allowed model via --model <providerId>/<modelName>.';
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          message,
          data: startupPolicyErr.toJson(),
        );
      }
    }

    // Lazy catalog resolution on first session/new (`TA-05`: never called during daemon startup or context inspect).
    final catalogEntries =
        await _modelCatalogService.resolveOptions(effectivePolicy);
    final dynamicCatalog = catalogEntries
        .map(
          (entry) => AcpModelOption(
            value: entry.id,
            name: entry.displayName,
            description: entry.description,
          ),
        )
        .toList(growable: false);

    final binding = _AcpEventBinding();
    final openRes = await _openOrRestoreWithAcpWiring(
      cwd: normalizedCwd,
      agentHomeDir: roots.agentHomeDir,
      personaId: roots.personaId,
      contextId: metaContextId,
      resume: resumeExisting,
      effectivePolicy: effectivePolicy,
      effectiveMaxContextTokens: effectiveMaxContextTokens,
      mergedMcpServers: mergedMcpServers,
      binding: binding,
    );

    if (!openRes.ok) {
      _throwMappedSyscallError(openRes.error!);
    }

    final opened = openRes.value!;
    final managed = opened.session;
    final bootstrap = managed.bootstrap;

    if (!opened.restored && mergedMcpServers.isNotEmpty) {
      final mcpConnRes = await bootstrap.connectMcpServers(mergedMcpServers);
      if (!mcpConnRes.ok) {
        final err = mcpConnRes.error!;
        final rpcCode = err.code == SyscallErrorCode.einval
            ? JsonRpcErrorCodes.invalidParams
            : JsonRpcErrorCodes.serverError;
        throw JsonRpcException(
          rpcCode,
          bootstrap.redactor.redactString(err.message),
          data: bootstrap.redactor.redactJson(err.toJson()),
        );
      }
    }

    final session = _ensureAcpSession(
      managed,
      binding: binding,
      initialCatalog: dynamicCatalog,
      modelPolicy: effectivePolicy,
    );
    session.ensureModelInOptions(bootstrap.modelResolver.effectiveModelString());

    final jjInfo = await bootstrap.jjDriver.getAuditInfo();

    return <String, dynamic>{
      'sessionId': session.sessionId,
      'configOptions': session.buildConfigOptions(),
      '_meta': <String, dynamic>{
        'fm_agent_os/jj': <String, dynamic>{
          'jjChangeId': jjInfo.jjChangeId,
          'jjOpId': jjInfo.jjOpId,
          'txState': bootstrap.pcb.jjContext.state.name,
        },
        'fm_agent_os/executionRoots': bootstrap.executionRoots.toJson(),
        'fm_agent_os/sessionKey': managed.sessionKey.toJson(),
        'fm_agent_os/runPhase': bootstrap.runPhase.wireValue,
        'fm_agent_os/restored': opened.restored,
        'fm_agent_os/pendingInput': managed.pendingInput?.toJson(),
      },
    };
  }

  Future<SyscallResult<OpenActorSessionResult>> _openOrRestoreWithAcpWiring({
    required String cwd,
    String? agentHomeDir,
    String? personaId,
    String? contextId,
    required bool resume,
    required ModelPolicy effectivePolicy,
    required int? effectiveMaxContextTokens,
    required List<McpServerSpec> mergedMcpServers,
    required _AcpEventBinding binding,
  }) async {
    try {
      return await actorManager.openOrRestoreSession(
        cwd: cwd,
        agentHomeDir: agentHomeDir,
        personaId: personaId,
        contextId: contextId,
        resume: resume,
        modeId: 'default',
        customizeConfig: (base) => _customizeBootstrapConfig(
          base: base,
          effectivePolicy: effectivePolicy,
          effectiveMaxContextTokens: effectiveMaxContextTokens,
          mergedMcpServers: mergedMcpServers,
          binding: binding,
        ),
      );
    } on ArgumentError catch (e) {
      throw JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        e.message?.toString() ?? 'Invalid session configuration.',
        data: const <String, dynamic>{
          'code': 'EINVAL',
          'reason': 'MAX_CONTEXT_TOKENS_TOO_SMALL',
        },
      );
    }
  }

  KernelBootstrapConfig _customizeBootstrapConfig({
    required KernelBootstrapConfig base,
    required ModelPolicy effectivePolicy,
    required int? effectiveMaxContextTokens,
    required List<McpServerSpec> mergedMcpServers,
    required _AcpEventBinding binding,
  }) {
    if (base.sessionId != null) {
      _pendingBindingsBySessionId[base.sessionId!] = binding;
    }

    final approvalHandler = AcpApprovalHandler(
      peer: _peer,
      activeToolCallIdProvider: () => binding.mapper?.activeToolCallId,
      onDecision: (req, decision) =>
          binding.mapper?.recordApprovalResolution(req, decision),
    );
    final observerHook = _DeferredAcpObserverHook(() => binding.mapper);
    final effectiveMaxSyscalls =
        config.maxSyscallsPerTurn ?? max(256, config.maxStepsPerTurn * 8);
    final leadQuota = ResourceQuota(
      maxChildProcesses: ResourceQuota.stage2Default.maxChildProcesses,
      maxSyscallCountPerTurn: effectiveMaxSyscalls,
    );

    return KernelBootstrapConfig(
      workspaceHostRoot: base.workspaceHostRoot,
      agentHomeDir: base.agentHomeDir,
      personaId: base.personaId,
      executionRoots: base.executionRoots,
      runPhaseOverride: base.runPhaseOverride,
      sessionId: base.sessionId,
      sessionUuid: base.sessionUuid,
      startupModel: base.startupModel ?? config.startupModel,
      startupFallbackModel:
          base.startupFallbackModel ?? config.startupFallbackModel,
      systemInstruction: config.systemInstruction,
      approvalHandler: approvalHandler,
      hooks: <SyscallHook>[...base.hooks, observerHook],
      localOllamaBaseUrl: config.localOllamaBaseUrl,
      ollamaCloudBaseUrl: config.ollamaCloudBaseUrl,
      openRouterBaseUrl: config.openRouterBaseUrl,
      openAiBaseUrl: config.openAiBaseUrl,
      geminiBaseUrl: config.geminiBaseUrl,
      nousPortalBaseUrl: config.nousPortalBaseUrl,
      openAiCompatBaseUrl: config.openAiCompatBaseUrl,
      modelPolicy: effectivePolicy,
      execPolicy: config.execPolicy,
      quota: leadQuota,
      enableStage2Multiprocess: true,
      enableStage3Team: true,
      maxContextTokens: effectiveMaxContextTokens,
      mcpServers: mergedMcpServers,
      maxStepsPerTurn: config.maxStepsPerTurn,
      jjExecutable: config.jjExecutable,
      skillsDirs: config.skillsDirs,
      skillsDirEnv: config.skillsDirEnv,
      repoLockRegistry: base.repoLockRegistry ?? repoLockRegistry,
      providerExecutionQueue: base.providerExecutionQueue ?? providerQueue,
      clock: base.clock ?? config.clock,
      contextReloadIdleThreshold: base.contextReloadIdleThreshold,
      onPagingReport: (report, {Pid pid = 1}) {
        if (pid == 1) {
          binding.mapper?.recordPagingReport(report);
        }
      },
      onLlmStreamEvent: (sid, turnIndex, event) {
        binding.mapper?.onLlmStreamEvent(sid, turnIndex, event, pid: 1);
      },
    );
  }

  _AcpSession _ensureAcpSession(
    ManagedActorSession managed, {
    required _AcpEventBinding binding,
    List<AcpModelOption> initialCatalog = const <AcpModelOption>[],
    ModelPolicy? modelPolicy,
  }) {
    final existing = _sessions[managed.sessionId];
    if (existing != null && identical(existing.managed, managed)) {
      return existing;
    }

    final bootstrap = managed.bootstrap;
    final mapper = binding.mapper ??
        AcpEventMapper(
          sessionId: managed.sessionId,
          peer: _peer,
          namespace: bootstrap.namespace,
          jjContext: bootstrap.pcb.jjContext,
          redactor: bootstrap.redactor,
          contextWindowSize: config.maxContextTokens ??
              bootstrap.pcb.quota.maxTotalTokens ??
              32768,
        );
    final eventSubscription = binding.eventSubscription ??
        bootstrap.processRunner.events.listen(mapper.onAgentLoopEvent);
    bootstrap.approvalGate.onGrantConsumed = mapper.recordGrantConsumed;

    final session = _AcpSession(
      managed: managed,
      mapper: mapper,
      eventSubscription: eventSubscription,
      initialCatalog: initialCatalog,
      modelPolicy: modelPolicy ?? bootstrap.modelPolicy,
    );
    _sessions[managed.sessionId] = session;
    return session;
  }

  Map<String, dynamic> _onSetConfigOption(Map<String, dynamic> params) {
    final session = _requireSession(params);
    final configId = params['configId'];
    if (configId != 'model') {
      throw JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: unsupported configId "$configId".',
      );
    }

    final value = params['value'];
    if (value is! String || value.trim().isEmpty) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: value must be a non-empty "<providerId>/<modelName>" string.',
      );
    }

    final res = session.bootstrap.processRunner.setSessionModel(value);
    if (!res.ok) {
      throw JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        res.error!.message,
        data: res.error!.toJson(),
      );
    }

    session.ensureModelInOptions(res.value!.canonicalId);
    return <String, dynamic>{
      'configOptions': session.buildConfigOptions(),
    };
  }

  Map<String, dynamic> _onSetMode(Map<String, dynamic> params) {
    final session = _requireSession(params);
    final modeId = params['modeId'];
    if (modeId is! String || modeId.trim().isEmpty) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: modeId must be a non-empty string.',
      );
    }
    session.modeId = modeId.trim();
    return <String, dynamic>{};
  }

  Future<Map<String, dynamic>> _onSessionPrompt(
    Map<String, dynamic> params,
  ) async {
    final session = await _requireOrReloadSession(params);
    if (session.isPromptActive) {
      throw JsonRpcException(
        JsonRpcErrorCodes.serverError,
        'A prompt turn is already active for session "${session.sessionId}".',
        data: const <String, dynamic>{
          'code': 'ECONFLICT',
          'reason': 'PROMPT_ALREADY_ACTIVE',
        },
      );
    }

    final rawPrompt = params['prompt'];
    if (rawPrompt is! List) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: prompt must be a list of ContentBlock objects.',
      );
    }

    final userInput = _extractPromptText(rawPrompt);
    if (userInput.isEmpty) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: prompt must contain at least one non-empty text block.',
      );
    }

    String? modelOverride;
    String? taskId;
    ExecutionPriority? explicitPriority;
    var executionMode = 'single';
    final rawMeta = params['_meta'];
    if (rawMeta != null) {
      if (rawMeta is! Map) {
        throw const JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: _meta must be an object.',
        );
      }
      final overrideVal = rawMeta['fm_agent_os/modelOverride'];
      if (overrideVal != null) {
        if (overrideVal is! String || overrideVal.trim().isEmpty) {
          throw const JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            'Invalid params: _meta["fm_agent_os/modelOverride"] must be a non-empty string.',
          );
        }
        final check = ModelIdentifier.parse(overrideVal);
        if (!check.ok) {
          throw JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            check.error!.message,
          );
        }
        final policyErr = session.modelPolicy.validateModel(check.value!);
        if (policyErr != null) {
          throw JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            policyErr.message,
            data: policyErr.toJson(),
          );
        }
        modelOverride = check.value!.canonicalId;
      }

      final rawPriority = rawMeta['fm_agent_os/priority'];
      if (rawPriority != null) {
        if (rawPriority is! String) {
          throw const JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            'Invalid params: _meta["fm_agent_os/priority"] must be "high", "normal", or "low".',
          );
        }
        explicitPriority = ExecutionPriority.tryParse(rawPriority);
        if (explicitPriority == null) {
          throw JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            'Invalid params: unsupported _meta["fm_agent_os/priority"] "$rawPriority". Expected "high", "normal", or "low".',
          );
        }
      }

      final rawTaskId = rawMeta['fm_agent_os/taskId'];
      if (rawTaskId != null) {
        if (rawTaskId is! String || rawTaskId.trim().isEmpty) {
          throw const JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            'Invalid params: _meta["fm_agent_os/taskId"] must be a non-empty string.',
          );
        }
        taskId = rawTaskId.trim();
      }

      final rawExecMode = rawMeta['fm_agent_os/executionMode'];
      if (rawExecMode != null) {
        if (rawExecMode is! String ||
            (rawExecMode != 'single' && rawExecMode != 'parallel_team')) {
          throw const JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            'Invalid params: _meta["fm_agent_os/executionMode"] must be "single" or "parallel_team".',
          );
        }
        executionMode = rawExecMode;
      }
    }

    StackedTaskNode? boundTask;
    if (taskId != null) {
      final stackMgr = session.bootstrap.stackedTaskManager;
      boundTask = stackMgr?.registry.getByTaskId(taskId);
      if (boundTask == null) {
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'ENOENT: TASK_NOT_FOUND: Task "$taskId" was not found.',
          data: const <String, dynamic>{
            'code': 'ENOENT',
            'reason': 'TASK_NOT_FOUND',
          },
        );
      }
    }

    final dynamicContextParts = <String>[];
    final mcpSummary = session.bootstrap.renderDynamicContextSummary();
    if (mcpSummary.isNotEmpty) {
      dynamicContextParts.add(mcpSummary);
    }
    if (boundTask != null) {
      dynamicContextParts.add(
        '[StackedTask Context] Bound to task "${boundTask.taskId}" '
        '(workspace="${boundTask.workspaceName}", workingChangeId="${boundTask.workingChangeId}"). '
        'Direct file edits apply inside this task workspace. '
        'If you spawn WorkspaceWorker children, integrate their completed Change IDs into this task '
        'using sys_task_stack(action: "integrate_worker", taskId: "${boundTask.taskId}", workerChangeIds: [...]).',
      );
    }
    if (executionMode == 'parallel_team') {
      dynamicContextParts.add(
        AgentPrompts.buildParallelTeamInstruction(
          boundTaskId: boundTask?.taskId,
        ),
      );
    }
    final dynamicContextSummary = dynamicContextParts.isEmpty
        ? null
        : dynamicContextParts.join('\n');

    final origNamespace = session.bootstrap.pcb.namespace;
    final origWsName = session.bootstrap.pcb.jjWorkspaceName;
    final origWsRoot = session.bootstrap.pcb.jjWorkspaceRoot;
    final origWorkingChangeId =
        session.bootstrap.pcb.jjContext.workingChangeId;

    if (boundTask != null) {
      boundTask.state = StackedTaskState.running;
      boundTask.activePid = 1;
      // Preserve multi-layer ACL (`deniedSubpaths`, `readOnlySubpaths`, `allowedWorkspaceSubpaths`) ([D-804]).
      session.bootstrap.pcb.namespace = origNamespace.withWorkspaceHostRoot(
        boundTask.workspaceRoot,
      );
      session.bootstrap.pcb.jjWorkspaceName = boundTask.workspaceName;
      session.bootstrap.pcb.jjWorkspaceRoot = boundTask.workspaceRoot;
      session.bootstrap.pcb.jjContext.workingChangeId =
          boundTask.workingChangeId;
      session.mapper.emitTeamEvent(<String, dynamic>{
        'kind': 'task_started',
        'task': boundTask.toJson(),
      });
    }

    AgentTurnResult? result;
    try {
      final execRes = await actorManager.runPrompt(
        sessionId: session.sessionId,
        userInput: userInput,
        explicitPriority: explicitPriority,
        hasBoundTask: boundTask != null,
        modelOverride: modelOverride,
        dynamicContextSummary: dynamicContextSummary,
      );
      if (!execRes.ok) {
        _throwMappedSyscallError(
          execRes.error!,
          redactor: session.bootstrap.redactor,
        );
      }
      result = execRes.value!.turnResult;
    } finally {
      if (boundTask != null) {
        session.bootstrap.pcb.namespace = origNamespace;
        session.bootstrap.pcb.jjWorkspaceName = origWsName;
        session.bootstrap.pcb.jjWorkspaceRoot = origWsRoot;
        session.bootstrap.pcb.jjContext.workingChangeId = origWorkingChangeId;

        final stackMgr = session.bootstrap.stackedTaskManager!;
        final syncRes = await stackMgr.syncTasks(taskId: boundTask.taskId);
        boundTask.activePid = null;
        if (session.bootstrap.pcb.state != ProcessState.stopped) {
          if (result == null || !result.ok) {
            boundTask.state = StackedTaskState.failed;
          } else if (boundTask.hasConflicts) {
            boundTask.state = StackedTaskState.conflict;
          } else {
            boundTask.state = StackedTaskState.review;
          }
        }
        session.mapper.emitTeamEvent(<String, dynamic>{
          'kind': 'task_completed',
          'task': boundTask.toJson(),
          if (syncRes.ok) 'cascadedTasks': syncRes.value!['cascadedTasks'],
        });
      }
    }

    return _buildTurnRpcResponse(session: session, result: result);
  }

  Future<Map<String, dynamic>> _buildTurnRpcResponse({
    required _AcpSession session,
    required AgentTurnResult result,
    bool includeRootSessionId = false,
  }) async {
    final jjInfo = await session.bootstrap.jjDriver.getAuditInfo();
    final redactor = session.bootstrap.redactor;

    final turnSummary = <String, dynamic>{
      'sessionId': session.sessionId,
      'sessionKey': session.managed.sessionKey.toJson(),
      'turnIndex': result.turnIndex,
      'ok': result.ok,
      'stopReasonDetail': result.stopReason.wireName,
      'suspended': result.isSuspended,
      'pendingInput': result.pendingInput?.toJson(),
      'blockReport': result.blockReport?.toJson(),
      'runPhase': session.bootstrap.runPhase.wireValue,
      'snapshotGeneration': session.bootstrap.snapshotGeneration,
      'activePages': session.bootstrap.pcb.memory.pageTable.pages.length,
      'model': result.model?.canonicalId,
      'steps': result.steps,
      'toolCallsExecuted': result.toolCallsExecuted,
      'jjChangeId': jjInfo.jjChangeId,
      'jjOpId': jjInfo.jjOpId,
      'txState': session.bootstrap.pcb.jjContext.state.name,
      'totalTokensUsed': session.bootstrap.pcb.quotaUsage.totalTokensUsed,
      'activeChildProcesses':
          session.bootstrap.pcb.quotaUsage.activeChildProcesses,
      'spawnedChildrenCount':
          session.bootstrap.workerHost?.spawnedChildrenCount ?? 0,
      ...session.mapper.buildTurnSummaryPagingMeta(
        session.bootstrap.pcb.memory,
      ),
      if (result.usage != null)
        'usage': <String, dynamic>{
          'promptTokens': result.usage!.promptTokens,
          'completionTokens': result.usage!.completionTokens,
          'totalTokens': result.usage!.totalTokens,
          'cachedTokens': result.usage!.cachedTokens,
          'cacheWriteTokens': result.usage!.cacheWriteTokens,
          'cacheHitRate': result.usage!.cacheHitRate,
          'costMicroUsd': result.usage!.costMicroUsd,
          'ttftMs': result.usage!.ttftMs,
          'durationMs': result.usage!.durationMs,
        },
      if (!result.ok && result.error != null)
        'error': redactor.redactJson(result.error!.toJson()),
    };

    if (result.ok) {
      return <String, dynamic>{
        'stopReason': result.stopReason.acpStopReason,
        if (includeRootSessionId) 'sessionId': session.sessionId,
        '_meta': <String, dynamic>{
          'fm_agent_os/turnSummary': turnSummary,
        },
      };
    }

    final err = result.error!;
    switch (err.code) {
      case SyscallErrorCode.ecancelled:
        return <String, dynamic>{
          'stopReason': 'cancelled',
          if (includeRootSessionId) 'sessionId': session.sessionId,
          '_meta': <String, dynamic>{
            'fm_agent_os/turnSummary': turnSummary,
          },
        };
      case SyscallErrorCode.edquot:
        return <String, dynamic>{
          'stopReason': 'max_tokens',
          if (includeRootSessionId) 'sessionId': session.sessionId,
          '_meta': <String, dynamic>{
            'fm_agent_os/turnSummary': turnSummary,
          },
        };
      case SyscallErrorCode.eperm:
      case SyscallErrorCode.eacces:
        return <String, dynamic>{
          'stopReason': 'refusal',
          if (includeRootSessionId) 'sessionId': session.sessionId,
          '_meta': <String, dynamic>{
            'fm_agent_os/turnSummary': turnSummary,
          },
        };
      case SyscallErrorCode.einval:
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          redactor.redactString(err.message),
          data: redactor.redactJson(err.toJson()),
        );
      default:
        throw JsonRpcException(
          JsonRpcErrorCodes.serverError,
          redactor.redactString(err.message),
          data: redactor.redactJson(err.toJson()),
        );
    }
  }

  Future<Map<String, dynamic>> _onTxRollback(
    Map<String, dynamic> params,
  ) async {
    final session = await _requireOrReloadSession(params);
    final rawTarget = params['targetOpId'];
    if (rawTarget != null && rawTarget is! String) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: targetOpId must be a string.',
      );
    }

    final trimmedTarget = (rawTarget as String?)?.trim();
    final res = await session.bootstrap.syscallGate.invoke(
      SyscallContext(
        pid: session.bootstrap.pcb.pid,
        capHandle: session.bootstrap.capHandle,
        sessionId: session.sessionId,
      ),
      SyscallRequest(
        name: 'sys_tx_rollback',
        args: <String, dynamic>{
          if (trimmedTarget != null && trimmedTarget.isNotEmpty)
            'targetOpId': trimmedTarget,
        },
      ),
    );

    if (!res.ok) {
      final err = res.error!;
      final rpcCode = err.code == SyscallErrorCode.einval
          ? JsonRpcErrorCodes.invalidParams
          : JsonRpcErrorCodes.serverError;
      throw JsonRpcException(
        rpcCode,
        session.bootstrap.redactor.redactString(err.message),
        data: session.bootstrap.redactor.redactJson(err.toJson()),
      );
    }

    final roots = session.bootstrap.executionRoots;
    if (roots.isBotMode && roots.agentHomeDir != null) {
      await jobScheduler.onRollbackTriggered(
        agentHomeDir: roots.agentHomeDir,
        personaId: roots.personaId ?? 'default',
        sessionId: session.sessionId,
      );
    }

    final value = res.value!;
    return <String, dynamic>{
      'restoredOpId': value['restoredToOpId'],
      'currentOpId': value['jjOpId'],
      'workingChangeId': value['workingChangeId'],
      'state': value['state'],
    };
  }

  Future<Map<String, dynamic>> _onStatus(Map<String, dynamic> params) async {
    final queueStatus = <String, dynamic>{
      for (final entry in providerQueue.snapshotStatus().entries)
        entry.key: entry.value.toJson(),
    };

    // Daemon-wide diagnostics when `sessionId` is omitted (`TA-02`, [D-816] §4.4).
    if (!params.containsKey('sessionId') || params['sessionId'] == null) {
      var pending = 0;
      var running = 0;
      var conflictPending = 0;
      for (final home in _knownAgentHomeDirs) {
        final counts = await jobScheduler.statusCountsForAgentHome(home);
        pending += counts['pending'] ?? 0;
        running += counts['running'] ?? 0;
        conflictPending += counts['conflictPending'] ?? 0;
      }
      return <String, dynamic>{
        'daemonPid': pid,
        'activeSessionCount': actorManager.activeSessionCount,
        'evictedSessionCount': actorManager.evictedSessionCount,
        'providerQueue': queueStatus,
        'backgroundJobs': <String, int>{
          'pending': pending,
          'running': running,
          'conflictPending': conflictPending,
        },
      };
    }

    final session = await _requireOrReloadSession(params);
    final jjInfo = await session.bootstrap.jjDriver.getAuditInfo();
    final tx = session.bootstrap.pcb.jjContext;
    return <String, dynamic>{
      'sessionId': session.sessionId,
      'executionRoots': session.bootstrap.executionRoots.toJson(),
      'sessionKey': session.managed.sessionKey.toJson(),
      'runPhase': session.bootstrap.runPhase.wireValue,
      'snapshotGeneration': session.bootstrap.snapshotGeneration,
      'suspended': session.managed.isSuspended,
      'pendingInput': session.managed.pendingInput?.toJson(),
      'blockReport': session.managed.blockReport?.toJson(),
      'model': session.bootstrap.modelResolver.effectiveModelString(),
      'modeId': session.modeId,
      'jjChangeId': jjInfo.jjChangeId,
      'jjOpId': jjInfo.jjOpId,
      'txState': tx.state.name,
      'baseOpId': tx.baseOpId,
      'parentChangeId': tx.parentChangeId,
      'totalTokensUsed': session.bootstrap.pcb.quotaUsage.totalTokensUsed,
      'activeChildProcesses':
          session.bootstrap.pcb.quotaUsage.activeChildProcesses,
      'spawnedChildrenCount':
          session.bootstrap.workerHost?.spawnedChildrenCount ?? 0,
      ...session.mapper.buildTurnSummaryPagingMeta(
        session.bootstrap.pcb.memory,
      ),
      'providerQueue': queueStatus,
    };
  }

  Future<Map<String, dynamic>> _onSignal(Map<String, dynamic> params) async {
    final session = _requireSession(params);
    final rawSignal = params['signal'];
    if (rawSignal is! String || rawSignal.trim().isEmpty) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: signal must be "SIGSTOP", "SIGCONT", or "SIGKILL".',
      );
    }
    final signalKind = ProcessSignalKind.tryParse(rawSignal.trim());
    if (signalKind == null) {
      throw JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: unsupported signal "$rawSignal".',
      );
    }

    final rawPid = params['pid'];
    if (rawPid != null && (rawPid is! int || rawPid < 1)) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: pid must be a positive integer.',
      );
    }

    final rawTaskId = params['taskId'];
    final taskId = (rawTaskId is String && rawTaskId.trim().isNotEmpty)
        ? rawTaskId.trim()
        : null;
    final rawConstraint = params['constraintMessage'];
    if (rawConstraint != null && rawConstraint is! String) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: constraintMessage must be a string.',
      );
    }
    final constraintMessage = (rawConstraint as String?)?.trim();
    final cascadeChildren = (params['cascadeChildren'] as bool?) ?? true;

    StackedTaskNode? taskNode;
    if (taskId != null) {
      taskNode = session.bootstrap.stackedTaskManager?.registry.getByTaskId(
        taskId,
      );
    }
    final targetPid = rawPid as int? ?? taskNode?.activePid ?? 1;

    final workerHost = session.bootstrap.workerHost;
    final affectedPids = <int>[targetPid];

    if (targetPid == 1) {
      final rootPcb = session.bootstrap.pcb;
      switch (signalKind) {
        case ProcessSignalKind.sigstop:
          rootPcb.suspendController.requestStop(reason: 'ACP SIGSTOP');
          if (rootPcb.state == ProcessState.running ||
              rootPcb.state == ProcessState.waitingSyscall ||
              rootPcb.state == ProcessState.waitingApproval) {
            rootPcb.state = ProcessState.stopped;
          }
          if (taskNode != null) {
            taskNode.state = StackedTaskState.paused;
          }
        case ProcessSignalKind.sigcont:
          if (taskNode != null && taskNode.state == StackedTaskState.paused) {
            taskNode.state = StackedTaskState.running;
          }
        case ProcessSignalKind.sigkill:
          actorManager.cancelPrompt(session.sessionId, 'ACP SIGKILL');
          await session.bootstrap.processRunner
              .killActiveTurnAndTree('ACP SIGKILL');
          if (taskNode != null) {
            taskNode.state = StackedTaskState.failed;
            taskNode.activePid = null;
          }
      }
      if (workerHost != null) {
        if (cascadeChildren && signalKind != ProcessSignalKind.sigkill) {
          for (final proc in workerHost.snapshotProcesses()) {
            final cPid = proc['pid'] as int?;
            final cState = proc['state'] as String?;
            if (cPid != null &&
                cState != 'terminated' &&
                cState != 'failed') {
              affectedPids.add(cPid);
            }
          }
        }
        await workerHost.sendSignal(
          targetPid: 1,
          signal: signalKind,
          constraintMessage:
              (constraintMessage != null && constraintMessage.isNotEmpty)
                  ? constraintMessage
                  : null,
          reason: 'ACP ${signalKind.wireValue}',
          cascadeChildren: cascadeChildren,
        );
      }
      if (signalKind == ProcessSignalKind.sigstop &&
          rootPcb.suspendController.isSuspended) {
        rootPcb.state = ProcessState.stopped;
      } else if (signalKind == ProcessSignalKind.sigcont) {
        rootPcb.suspendController.requestContinue(
          constraintMessage:
              (constraintMessage != null && constraintMessage.isNotEmpty)
                  ? constraintMessage
                  : null,
        );
        if (rootPcb.state == ProcessState.stopped ||
            rootPcb.state == ProcessState.waitingSyscall) {
          rootPcb.state = ProcessState.running;
        }
      }
    } else {
      if (workerHost == null) {
        throw const JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'No child worker host available for target pid.',
        );
      }
      await workerHost.sendSignal(
        targetPid: targetPid,
        signal: signalKind,
        constraintMessage:
            (constraintMessage != null && constraintMessage.isNotEmpty)
                ? constraintMessage
                : null,
        reason: 'ACP ${signalKind.wireValue}',
        cascadeChildren: cascadeChildren,
      );
    }

    session.mapper.emitTeamEvent(<String, dynamic>{
      'kind': 'signal',
      'signal': signalKind.wireValue,
      'targetPid': targetPid,
      'affectedPids': affectedPids,
      'leadState': session.bootstrap.pcb.state.name,
      'taskId': ?taskId,
    });

    return <String, dynamic>{
      'ok': true,
      'signal': signalKind.wireValue,
      'affectedPids': affectedPids,
      'leadState': session.bootstrap.pcb.state.name,
    };
  }

  Future<Map<String, dynamic>> _onProcesses(Map<String, dynamic> params) async {
    final session = _requireSession(params);
    final jjInfo = await session.bootstrap.jjDriver.getAuditInfo();
    final rootPcb = session.bootstrap.pcb;
    final children =
        session.bootstrap.workerHost?.snapshotProcesses() ?? const <Map<String, dynamic>>[];

    return <String, dynamic>{
      'lead': <String, dynamic>{
        'pid': rootPcb.pid,
        'state': rootPcb.state.name,
        'isSuspended': rootPcb.suspendController.isSuspended,
        'jjChangeId': jjInfo.jjChangeId,
        'jjOpId': jjInfo.jjOpId,
      },
      'processes': children,
    };
  }

  Future<Map<String, dynamic>> _onStackList(Map<String, dynamic> params) async {
    final session = _requireSession(params);
    final stackMgr = _requireStackedTaskManager(session);
    final res = await stackMgr.listTasks();
    if (!res.ok) {
      _throwSyscallRpcError(session, res.error!);
    }
    return res.value!;
  }

  Future<Map<String, dynamic>> _onStackCreate(
    Map<String, dynamic> params,
  ) async {
    final session = _requireSession(params);
    final stackMgr = _requireStackedTaskManager(session);
    final title = params['title'];
    if (title is! String || title.trim().isEmpty) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: title must be a non-empty string.',
      );
    }
    final res = await stackMgr.createTask(
      taskId: params['taskId'] as String?,
      title: title,
      description: (params['description'] as String?) ?? '',
      parentTaskId: params['parentTaskId'] as String?,
      baseChangeId: params['baseChangeId'] as String?,
      model: params['model'] as String?,
    );
    if (!res.ok) {
      _throwSyscallRpcError(session, res.error!);
    }
    session.mapper.emitTeamEvent(<String, dynamic>{
      'kind': 'stack_created',
      'task': res.value!['task'],
    });
    return res.value!;
  }

  Future<Map<String, dynamic>> _onStackUpdate(
    Map<String, dynamic> params,
  ) async {
    final session = _requireSession(params);
    final stackMgr = _requireStackedTaskManager(session);
    final rawTaskId = params['taskId'];
    if (rawTaskId is! String || rawTaskId.trim().isEmpty) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: taskId must be a non-empty string.',
      );
    }
    final node = stackMgr.registry.getByTaskId(rawTaskId.trim());
    if (node == null) {
      _throwSyscallRpcError(
        session,
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'TASK_NOT_FOUND',
          message: 'Task "${rawTaskId.trim()}" was not found.',
        ),
      );
    }

    final rawModel = params['model'];
    if (rawModel != null) {
      if (rawModel is! String || rawModel.trim().isEmpty) {
        throw const JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: model must be a non-empty string.',
        );
      }
      final check = ModelIdentifier.parse(rawModel.trim());
      if (!check.ok) {
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          check.error!.message,
        );
      }
      node.assignedModel = check.value!.canonicalId;
    }

    final rawState = params['state'];
    if (rawState != null) {
      if (rawState is! String || rawState.trim().isEmpty) {
        throw const JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: state must be a non-empty string.',
        );
      }
      final parsedState = StackedTaskState.tryParse(rawState);
      if (parsedState == null) {
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: unknown StackedTaskState "$rawState".',
        );
      }
      node.state = parsedState;
    }

    final rawTitle = params['title'];
    if (rawTitle is String && rawTitle.trim().isNotEmpty) {
      node.title = rawTitle.trim();
    }
    final rawDesc = params['description'];
    if (rawDesc is String) {
      node.description = rawDesc;
    }

    session.mapper.emitTeamEvent(<String, dynamic>{
      'kind': 'stack_updated',
      'task': node.toJson(),
    });
    return <String, dynamic>{'task': node.toJson()};
  }

  Future<Map<String, dynamic>> _onStackEdit(Map<String, dynamic> params) async {
    final session = _requireSession(params);
    final stackMgr = _requireStackedTaskManager(session);
    final taskId = params['taskId'];
    final relativePath = params['relativePath'];
    final content = params['content'];
    if (taskId is! String ||
        taskId.trim().isEmpty ||
        relativePath is! String ||
        relativePath.trim().isEmpty ||
        content is! String) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: taskId, relativePath, and content are required.',
      );
    }

    var expectedSha256 = params['expectedSha256'] as String?;
    if (expectedSha256 == null) {
      final node = stackMgr.registry.getByTaskId(taskId.trim());
      if (node != null) {
        final cleanRel = relativePath.replaceAll('\\', '/').trim();
        final virtualPath =
            cleanRel.startsWith('/workspace/') ? cleanRel : '/workspace/$cleanRel';
        final taskNs = VfsNamespace(workspaceHostRoot: node.workspaceRoot);
        final readRes = await session.bootstrap.hostFsDriver.readLines(
          path: virtualPath,
          startLine: 1,
          endLine: 1,
          namespaceOverride: taskNs,
        );
        if (readRes.ok && readRes.value != null) {
          expectedSha256 = readRes.value!['sha256'] as String?;
        }
      }
    }

    final res = await stackMgr.editTaskFile(
      taskId: taskId.trim(),
      relativePath: relativePath.trim(),
      content: content,
      expectedSha256: expectedSha256,
    );
    if (!res.ok) {
      _throwSyscallRpcError(session, res.error!);
    }

    session.mapper.emitTeamEvent(<String, dynamic>{
      'kind': 'stack_edited',
      'task': res.value!['task'],
      'cascadedTasks': res.value!['cascadedTasks'],
    });
    return <String, dynamic>{
      'task': res.value!['task'],
      'cascadedTasks': res.value!['cascadedTasks'],
      'jjOpId': res.value!['jjOpId'],
    };
  }

  Future<Map<String, dynamic>> _onStackSync(Map<String, dynamic> params) async {
    final session = _requireSession(params);
    final stackMgr = _requireStackedTaskManager(session);
    final rawTaskId = params['taskId'];
    if (rawTaskId != null && rawTaskId is! String) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: taskId must be a string.',
      );
    }
    final res = await stackMgr.syncTasks(taskId: rawTaskId as String?);
    if (!res.ok) {
      _throwSyscallRpcError(session, res.error!);
    }
    session.mapper.emitTeamEvent(<String, dynamic>{
      'kind': 'stack_synced',
      'cascadedTasks': res.value!['cascadedTasks'],
    });
    return res.value!;
  }

  Future<Map<String, dynamic>> _onJjDiff(Map<String, dynamic> params) async {
    final session = _requireSession(params);
    final rawTaskId = params['taskId'];
    final rawRev = params['rev'];
    if (rawTaskId is String && rawTaskId.trim().isNotEmpty) {
      final stackMgr = _requireStackedTaskManager(session);
      final node = stackMgr.registry.getByTaskId(rawTaskId.trim());
      if (node == null) {
        _throwSyscallRpcError(
          session,
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'TASK_NOT_FOUND',
            message: 'Task "${rawTaskId.trim()}" was not found.',
          ),
        );
      }
      final diffRes = await session.bootstrap.jjDriver.diffForTask(
        taskNode: node,
      );
      if (!diffRes.ok) {
        _throwSyscallRpcError(session, diffRes.error!);
      }
      return <String, dynamic>{
        'rev': node.workingChangeId,
        'diff': diffRes.value!,
        'hasConflicts': node.hasConflicts,
        'conflictedFiles': List<String>.from(node.conflictedFiles),
      };
    }

    final rev =
        (rawRev is String && rawRev.trim().isNotEmpty) ? rawRev.trim() : '@';
    final diffRes = await session.bootstrap.jjDriver.diff(rev: rev);
    if (!diffRes.ok) {
      _throwSyscallRpcError(session, diffRes.error!);
    }
    final confRes =
        await session.bootstrap.jjDriver.inspectConflictsNonDestructive(
      rev: rev,
    );
    final confMap = confRes.ok ? confRes.value! : const <String, dynamic>{};
    return <String, dynamic>{
      ...diffRes.value!,
      'hasConflicts': confMap['hasConflicts'] ?? false,
      'conflictedFiles': confMap['files'] ?? const <String>[],
    };
  }

  Future<Map<String, dynamic>> _onTxSquash(Map<String, dynamic> params) async {
    final session = _requireSession(params);
    final rawTaskId = params['taskId'];
    final rawMessage = params['message'];
    if (rawMessage != null && rawMessage is! String) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: message must be a string.',
      );
    }

    StackedTaskNode? taskNode;
    if (rawTaskId is String && rawTaskId.trim().isNotEmpty) {
      final stackMgr = _requireStackedTaskManager(session);
      taskNode = stackMgr.registry.getByTaskId(rawTaskId.trim());
      if (taskNode == null) {
        _throwSyscallRpcError(
          session,
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'TASK_NOT_FOUND',
            message: 'Task "${rawTaskId.trim()}" was not found.',
          ),
        );
      }
      if (taskNode.hasConflicts) {
        _throwSyscallRpcError(
          session,
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'UNRESOLVED_CONFLICTS',
            message:
                'Task "${taskNode.taskId}" still has unresolved conflicts: ${taskNode.conflictedFiles.join(', ')}.',
          ),
        );
      }
    }

    final res = await session.bootstrap.syscallGate.invoke(
      SyscallContext(
        pid: session.bootstrap.pcb.pid,
        capHandle: session.bootstrap.capHandle,
        sessionId: session.sessionId,
      ),
      SyscallRequest(
        name: 'sys_tx_squash',
        args: <String, dynamic>{
          if (rawMessage is String && rawMessage.trim().isNotEmpty)
            'message': rawMessage.trim(),
        },
      ),
    );
    if (!res.ok) {
      _throwSyscallRpcError(session, res.error!);
    }
    if (taskNode != null) {
      taskNode.state = StackedTaskState.done;
      session.mapper.emitTeamEvent(<String, dynamic>{
        'kind': 'stack_squashed',
        'task': taskNode.toJson(),
      });
    }
    return <String, dynamic>{
      ...res.value!,
      if (taskNode != null) 'task': taskNode.toJson(),
    };
  }

  /// Offline context & model resolution inspection with strictly ZERO HTTP calls ([D-807], `TA-05`).
  Future<Map<String, dynamic>> _onContextInspect(
    Map<String, dynamic> params,
  ) async {
    final rawSessionId = params['sessionId'];
    final rawCwd = params['cwd'];
    final rawAgentHomeDir = params['agentHomeDir'];
    final rawPersonaId = params['personaId'];
    final rawModelOverride = params['modelOverride'];

    if (rawSessionId != null && rawSessionId is! String) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: sessionId must be a string.',
      );
    }
    if (rawCwd != null && rawCwd is! String) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: cwd must be a string.',
      );
    }
    if (rawAgentHomeDir != null && rawAgentHomeDir is! String) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: agentHomeDir must be a string.',
      );
    }
    if (rawPersonaId != null && rawPersonaId is! String) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: personaId must be a string.',
      );
    }
    if (rawModelOverride != null && rawModelOverride is! String) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: modelOverride must be a string.',
      );
    }

    final ContextInspectionRequest req;
    final sessionIdStr = (rawSessionId as String?)?.trim() ?? '';
    if (sessionIdStr.isNotEmpty) {
      final session = await _requireOrReloadSession(
        <String, dynamic>{'sessionId': sessionIdStr},
      );
      final b = session.bootstrap;
      req = ContextInspectionRequest(
        cwd: b.executionRoots.targetWorkspaceDir,
        agentHomeDir: b.executionRoots.agentHomeDir,
        personaId: b.executionRoots.personaId,
        modelOverride: (rawModelOverride as String?)?.trim().isNotEmpty == true
            ? rawModelOverride!.trim()
            : null,
        cliExplicitModel: b.modelResolver.cliExplicitModel,
        sessionSelectedModel: b.modelResolver.sessionSelectedModel,
        startupFallbackModel: b.modelResolver.startupFallbackModel,
        skillsDirs: config.skillsDirs,
        skillsDirEnv: config.skillsDirEnv,
        snapshotGeneration: b.snapshotGeneration,
        leadCspace: b.pcb.cspace,
        explicitOpenAiCompatBaseUrl: config.openAiCompatBaseUrl,
      );
    } else {
      final agentHome = (rawAgentHomeDir as String?)?.trim().isNotEmpty == true
          ? rawAgentHomeDir!.trim()
          : config.defaultAgentHomeDir;
      req = ContextInspectionRequest(
        cwd: (rawCwd as String?)?.trim().isNotEmpty == true
            ? rawCwd!.trim()
            : null,
        agentHomeDir: agentHome,
        personaId: (rawPersonaId as String?)?.trim().isNotEmpty == true
            ? rawPersonaId!.trim()
            : null,
        modelOverride: (rawModelOverride as String?)?.trim().isNotEmpty == true
            ? rawModelOverride!.trim()
            : null,
        cliExplicitModel: config.startupModel,
        startupFallbackModel: config.startupFallbackModel,
        skillsDirs: config.skillsDirs,
        skillsDirEnv: config.skillsDirEnv,
        explicitOpenAiCompatBaseUrl: config.openAiCompatBaseUrl,
      );
    }

    final res = const ContextInspectionService().inspect(req);
    if (!res.ok) {
      _throwMappedSyscallError(res.error!);
    }
    return res.value!.toJson();
  }

  /// Recompiles Segment 0 and `/skills` from disk and advances `snapshotGeneration` ([D-805]).
  Future<Map<String, dynamic>> _onContextReload(
    Map<String, dynamic> params,
  ) async {
    final session = await _requireOrReloadSession(params);
    final res = session.bootstrap.reloadContext();
    if (!res.ok) {
      _throwSyscallRpcError(session, res.error!);
    }
    final snapshot = res.value!;
    final accessibleCount = session.bootstrap.skillRegistry
        .listAccessibleBy(
          session.bootstrap.pcb.cspace,
          session.bootstrap.namespace,
        )
        .length;
    return <String, dynamic>{
      'sessionId': session.sessionId,
      'snapshotGeneration': snapshot.generation,
      'runPhase': session.bootstrap.runPhase.wireValue,
      'accessibleSkillCount': accessibleCount,
      'truncationNotice': snapshot.truncationNotice,
    };
  }

  /// Manually triggers a retrospective job; defaults to `wait: true` (`TA-03`, [D-808], [D-811]).
  Future<Map<String, dynamic>> _onReflect(Map<String, dynamic> params) async {
    final session = await _requireOrReloadSession(params);
    final rawWait = params['wait'];
    if (rawWait != null && rawWait is! bool) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: wait must be a boolean.',
      );
    }
    final wait = (rawWait as bool?) ?? true;
    final roots = session.bootstrap.executionRoots;
    if (!roots.isBotMode || roots.agentHomeDir == null) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'EINVAL: REFLECT_REQUIRES_BOT_MODE: /reflect requires a Bot Home session (Mode B/C).',
        data: <String, dynamic>{
          'code': 'EINVAL',
          'reason': 'REFLECT_REQUIRES_BOT_MODE',
        },
      );
    }

    final job = await jobScheduler.triggerReflectNow(
      agentHomeDir: roots.agentHomeDir!,
      personaId: roots.personaId ?? 'default',
      originSessionId: session.sessionId,
      wait: wait,
    );
    final wsRoot = JjWorkspaceOps.retroWorkspaceRoot(
      roots.agentHomeDir!,
      job.jobId,
    );
    return <String, dynamic>{
      'jobId': job.jobId,
      'status': job.status.wireValue,
      'action': job.result.action,
      'mutatedSkills': job.result.mutatedSkills,
      'journalAppended': job.result.journalAppended,
      'integratedChangeId': job.result.integratedChangeId,
      'conflictedChangeId': job.result.conflictedChangeId,
      'conflictedFiles': job.result.conflictedFiles,
      'noopReason': job.result.noopReason,
      'errorMessage': job.result.errorMessage,
      'workspaceCleanedUp': !Directory(wsRoot).existsSync(),
    };
  }

  /// Returns accessible skills, maturity/telemetry stats, hidden & skipped diagnostics ([D-806], [D-811]).
  Future<Map<String, dynamic>> _onSkillsList(
    Map<String, dynamic> params,
  ) async {
    final rawSessionId = params['sessionId'];
    if (rawSessionId != null && rawSessionId is! String) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: sessionId must be a string.',
      );
    }
    final sessionIdStr = (rawSessionId as String?)?.trim() ?? '';
    if (sessionIdStr.isNotEmpty) {
      final session = await _requireOrReloadSession(
        <String, dynamic>{'sessionId': sessionIdStr},
      );
      final b = session.bootstrap;
      final registry = b.skillRegistry;
      final accessible = registry.listAccessibleBy(b.pcb.cspace, b.namespace);
      final accessibleNames =
          accessible.map((s) => s.name.toLowerCase()).toSet();

      final accessibleJson = accessible
          .map(
            (s) => <String, dynamic>{
              'name': s.name,
              'description': s.description,
              'maturity': s.maturity.wireValue,
              'scope': s.scope.wireValue,
              'version': s.version,
              'stats': s.stats.toJson(),
              'sourcePath': s.hostFilePath,
              'snapshotSha256': s.snapshotSha256,
              'requiredCapabilities':
                  s.requiredCapabilities.map((c) => c.name).toList(),
            },
          )
          .toList(growable: false);

      final hiddenByCap = <Map<String, dynamic>>[];
      for (final s in registry.allSkills) {
        if (!accessibleNames.contains(s.name.toLowerCase())) {
          hiddenByCap.add(<String, dynamic>{
            'name': s.name,
            'sourcePath': s.hostFilePath,
            'requiredCapabilities':
                s.requiredCapabilities.map((c) => c.name).toList(),
          });
        }
      }

      final skippedJson = registry.skipped
          .map(
            (d) => <String, dynamic>{
              'sourcePath': d.sourcePath,
              'reason': d.reason,
              'message': d.message,
            },
          )
          .toList(growable: false);

      return <String, dynamic>{
        'sessionId': session.sessionId,
        'accessible': accessibleJson,
        'hiddenByCapabilities': hiddenByCap,
        'skipped': skippedJson,
      };
    }

    // Fallback: inspect via cwd / agentHomeDir / personaId.
    final inspectMap = await _onContextInspect(params);
    final skillsMap = inspectMap['skills'] is Map
        ? Map<String, dynamic>.from(inspectMap['skills'] as Map)
        : const <String, dynamic>{};
    return <String, dynamic>{
      'accessible': skillsMap['accessible'] ?? const <Object>[],
      'hiddenByCapabilities':
          skillsMap['hiddenByCapabilities'] ?? const <Object>[],
      'skipped': skillsMap['skipped'] ?? const <Object>[],
    };
  }

  /// Returns non-destructive `[growth:*]` / `[genesis:*]` commit history and `conflict_pending` jobs ([D-811], [D-814]).
  Future<Map<String, dynamic>> _onGrowthTimeline(
    Map<String, dynamic> params,
  ) async {
    String? agentHomeDir;
    final rawSessionId = params['sessionId'];
    if (rawSessionId != null) {
      if (rawSessionId is! String || rawSessionId.trim().isEmpty) {
        throw const JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: sessionId must be a non-empty string.',
        );
      }
      final session = await _requireOrReloadSession(
        <String, dynamic>{'sessionId': rawSessionId.trim()},
      );
      agentHomeDir = session.bootstrap.executionRoots.agentHomeDir;
    }

    final rawHome = params['agentHomeDir'];
    if (agentHomeDir == null && rawHome != null) {
      if (rawHome is! String || rawHome.trim().isEmpty) {
        throw const JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: agentHomeDir must be a non-empty string.',
        );
      }
      agentHomeDir = rawHome.trim();
    }
    agentHomeDir ??= config.defaultAgentHomeDir;

    if (agentHomeDir == null || agentHomeDir.trim().isEmpty) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'EINVAL: GROWTH_TIMELINE_REQUIRES_BOT_HOME: agentHomeDir or Bot sessionId is required.',
      );
    }

    final timeline = await jobScheduler.growthTimeline(agentHomeDir.trim());
    return timeline.toJson();
  }

  /// Restores a suspended session (including across daemon restarts) and resumes the turn ([D-817] §5.4, `TA-04`).
  Future<Map<String, dynamic>> _onSessionResume(
    Map<String, dynamic> params,
  ) async {
    final rawCwd = params['cwd'];
    final rawAgentHomeDir = params['agentHomeDir'];
    final rawSessionId = params['sessionId'];
    final rawPersonaId = params['personaId'];
    final rawContextId = params['contextId'];
    final rawAnswerText = params['answerText'];
    final rawSelectedOption = params['selectedOption'];
    final rawPriority = params['priority'];

    if (rawCwd != null && rawCwd is! String) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: cwd must be a string.',
      );
    }
    if (rawAgentHomeDir != null && rawAgentHomeDir is! String) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: agentHomeDir must be a string.',
      );
    }
    if (rawSessionId != null && rawSessionId is! String) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: sessionId must be a string.',
      );
    }
    if (rawPersonaId != null && rawPersonaId is! String) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: personaId must be a string.',
      );
    }
    if (rawContextId != null && rawContextId is! String) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: contextId must be a string.',
      );
    }
    if (rawAnswerText != null && rawAnswerText is! String) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: answerText must be a string.',
      );
    }
    if (rawSelectedOption != null && rawSelectedOption is! String) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: selectedOption must be a string.',
      );
    }

    ExecutionPriority? explicitPriority;
    if (rawPriority != null) {
      if (rawPriority is! String) {
        throw const JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: priority must be "high", "normal", or "low".',
        );
      }
      explicitPriority = ExecutionPriority.tryParse(rawPriority);
      if (explicitPriority == null) {
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: unsupported priority "$rawPriority".',
        );
      }
    }

    final effectiveAgentHomeDir =
        (rawAgentHomeDir as String?)?.trim().isNotEmpty == true
            ? rawAgentHomeDir!.trim()
            : config.defaultAgentHomeDir;
    if (effectiveAgentHomeDir != null && effectiveAgentHomeDir.isNotEmpty) {
      _knownAgentHomeDirs.add(p.normalize(p.absolute(effectiveAgentHomeDir)));
    }

    final binding = _AcpEventBinding();
    final resumeRes = await actorManager.resumeSession(
      cwd: (rawCwd as String?)?.trim(),
      agentHomeDir: effectiveAgentHomeDir,
      sessionId: (rawSessionId as String?)?.trim(),
      personaId: (rawPersonaId as String?)?.trim(),
      contextId: (rawContextId as String?)?.trim(),
      answerText: (rawAnswerText as String?) ?? '',
      selectedOption: (rawSelectedOption as String?)?.trim(),
      explicitPriority: explicitPriority,
      customizeConfig: (base) {
        final effectivePolicy = _resolvePolicyForConfig(base);
        return _customizeBootstrapConfig(
          base: base,
          effectivePolicy: effectivePolicy,
          effectiveMaxContextTokens: config.maxContextTokens,
          mergedMcpServers: config.mcpServers,
          binding: binding,
        );
      },
    );

    if (!resumeRes.ok) {
      _throwMappedSyscallError(resumeRes.error!);
    }

    final execRes = resumeRes.value!;
    final session = _ensureAcpSession(
      execRes.session,
      binding: binding,
      modelPolicy: execRes.session.bootstrap.modelPolicy,
    );
    return _buildTurnRpcResponse(
      session: session,
      result: execRes.turnResult,
      includeRootSessionId: true,
    );
  }

  ModelPolicy _resolvePolicyForConfig(KernelBootstrapConfig base) {
    if (config.modelPolicy != null) {
      return config.modelPolicy!;
    }
    final loadResult = ModelsConfigLoader(
      sessionCwd: base.workspaceHostRoot,
      agentHomeDir: base.agentHomeDir,
    ).load();
    providerQueue.applyModelsConfig(loadResult.config);
    return ModelPolicy(
      config: loadResult.config,
      envLoader: LlmEnvLoader(
        sessionCwd: base.workspaceHostRoot,
        agentHomeDir: base.agentHomeDir,
      ),
      explicitOpenAiCompatBaseUrl: config.openAiCompatBaseUrl,
    );
  }

  Future<_AcpSession> _requireOrReloadSession(
    Map<String, dynamic> params,
  ) async {
    final sessionId = params['sessionId'];
    if (sessionId is! String || sessionId.trim().isEmpty) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: sessionId is required.',
      );
    }
    final trimmed = sessionId.trim();
    final existing = _sessions[trimmed];
    if (existing != null && actorManager.getActiveById(trimmed) != null) {
      return existing;
    }

    final binding = _AcpEventBinding();
    final reloadRes = await actorManager.getOrReloadBySessionId(
      trimmed,
      customizeConfig: (base) {
        final effectivePolicy = _resolvePolicyForConfig(base);
        return _customizeBootstrapConfig(
          base: base,
          effectivePolicy: effectivePolicy,
          effectiveMaxContextTokens: config.maxContextTokens,
          mergedMcpServers: config.mcpServers,
          binding: binding,
        );
      },
    );
    if (!reloadRes.ok) {
      throw JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Unknown sessionId: "$trimmed".',
        data: reloadRes.error!.toJson(),
      );
    }
    final managed = reloadRes.value!;
    return _ensureAcpSession(
      managed,
      binding: binding,
      modelPolicy: managed.bootstrap.modelPolicy,
    );
  }

  Never _throwMappedSyscallError(
    SyscallError err, {
    SecretRedactor? redactor,
  }) {
    final isInvalidParams = err.code == SyscallErrorCode.einval ||
        (err.code == SyscallErrorCode.enoent &&
            err.reason != 'WORKSPACE_MISSING_ON_RESUME');
    final rpcCode = isInvalidParams
        ? JsonRpcErrorCodes.invalidParams
        : JsonRpcErrorCodes.serverError;
    final msg =
        redactor != null ? redactor.redactString(err.message) : err.message;
    final data =
        redactor != null ? redactor.redactJson(err.toJson()) : err.toJson();
    throw JsonRpcException(rpcCode, msg, data: data);
  }

  StackedTaskManager _requireStackedTaskManager(_AcpSession session) {
    final mgr = session.bootstrap.stackedTaskManager;
    if (mgr == null) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.serverError,
        'StackedTaskManager is not enabled on this session.',
      );
    }
    return mgr;
  }

  Never _throwSyscallRpcError(_AcpSession session, SyscallError err) {
    final rpcCode = err.code == SyscallErrorCode.einval
        ? JsonRpcErrorCodes.invalidParams
        : JsonRpcErrorCodes.serverError;
    throw JsonRpcException(
      rpcCode,
      session.bootstrap.redactor.redactString(err.message),
      data: session.bootstrap.redactor.redactJson(err.toJson()),
    );
  }

  static List<McpServerSpec> _parseSessionMcpServers(List<dynamic>? rawList) {
    if (rawList == null || rawList.isEmpty) {
      return const <McpServerSpec>[];
    }
    final seenNames = <String>{};
    final specs = <McpServerSpec>[];
    for (final item in rawList) {
      if (item is! Map) {
        throw const JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: each mcpServers entry must be an object.',
        );
      }
      final map = Map<String, dynamic>.from(item);
      final rawType = map['type'];
      final transportType = rawType == null
          ? 'stdio'
          : (rawType is String ? rawType.trim().toLowerCase() : '');
      if (transportType != 'stdio') {
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: unsupported MCP transport "$rawType"; only "stdio" is supported.',
          data: const <String, dynamic>{
            'code': 'EINVAL',
            'reason': 'UNSUPPORTED_MCP_TRANSPORT',
          },
        );
      }
      final rawName = map['name'];
      final rawCommand = map['command'];
      if (rawName is! String ||
          rawName.trim().isEmpty ||
          rawCommand is! String ||
          rawCommand.trim().isEmpty) {
        throw const JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: mcpServers entries require non-empty "name" and "command".',
        );
      }
      final name = rawName.trim();
      if (!seenNames.add(name)) {
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'EINVAL: DUPLICATE_MCP_SERVER_NAME: Duplicate MCP server name "$name".',
          data: const <String, dynamic>{
            'code': 'EINVAL',
            'reason': 'DUPLICATE_MCP_SERVER_NAME',
          },
        );
      }
      final args = <String>[];
      final rawArgs = map['args'];
      if (rawArgs != null) {
        if (rawArgs is! List) {
          throw const JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            'Invalid params: mcpServers[].args must be a list of strings.',
          );
        }
        for (final arg in rawArgs) {
          if (arg is! String) {
            throw const JsonRpcException(
              JsonRpcErrorCodes.invalidParams,
              'Invalid params: mcpServers[].args entries must be strings.',
            );
          }
          args.add(arg);
        }
      }
      final env = <McpEnvVar>[];
      final rawEnv = map['env'];
      if (rawEnv != null) {
        if (rawEnv is! List) {
          throw const JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            'Invalid params: mcpServers[].env must be a list.',
          );
        }
        for (final entry in rawEnv) {
          if (entry is! Map) {
            throw const JsonRpcException(
              JsonRpcErrorCodes.invalidParams,
              'Invalid params: mcpServers[].env entries must be objects.',
            );
          }
          final eName = entry['name'];
          final eVal = entry['value'];
          if (eName is! String || eName.trim().isEmpty || eVal is! String) {
            throw const JsonRpcException(
              JsonRpcErrorCodes.invalidParams,
              'Invalid params: mcpServers[].env entries require non-empty "name" and string "value".',
            );
          }
          env.add(McpEnvVar(name: eName.trim(), value: eVal));
        }
      }
      specs.add(
        McpServerSpec(
          name: name,
          command: rawCommand.trim(),
          args: args,
          env: env,
        ),
      );
    }
    return specs;
  }

  static List<McpServerSpec> _mergeMcpServers({
    required List<McpServerSpec> cliSpecs,
    required List<McpServerSpec> sessionSpecs,
  }) {
    final byName = <String, McpServerSpec>{};
    for (final spec in cliSpecs) {
      byName[spec.name.trim()] = spec;
    }
    for (final spec in sessionSpecs) {
      byName[spec.name.trim()] = spec;
    }
    return byName.values.toList(growable: false);
  }

  _AcpSession _requireSession(Map<String, dynamic> params) {
    final sessionId = params['sessionId'];
    if (sessionId is! String || sessionId.trim().isEmpty) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: sessionId is required.',
      );
    }
    final session = _sessions[sessionId];
    if (session == null) {
      throw JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Unknown sessionId: "$sessionId".',
      );
    }
    return session;
  }

  static String _extractPromptText(List<dynamic> rawPrompt) {
    final parts = <String>[];
    for (final item in rawPrompt) {
      if (item is! Map) {
        continue;
      }
      final block = Map<String, dynamic>.from(item);
      final type = block['type'];
      if (type == 'text') {
        final text = block['text'];
        if (text is String && text.trim().isNotEmpty) {
          parts.add(text);
        }
      } else if (type == 'resource') {
        final rawRes = block['resource'];
        if (rawRes is Map) {
          final text = rawRes['text'];
          final uri = rawRes['uri'];
          if (text is String && text.trim().isNotEmpty) {
            parts.add(uri is String ? '[$uri]\n$text' : text);
          }
        }
      }
    }
    return parts.join('\n').trim();
  }
}

class _AcpEventBinding {
  AcpEventMapper? mapper;
  StreamSubscription<AgentLoopEvent>? eventSubscription;
}

class _DeferredAcpObserverHook extends BaseSyscallHook {
  _DeferredAcpObserverHook(this._mapperProvider);

  final AcpEventMapper? Function() _mapperProvider;

  @override
  String get name => 'acp_syscall_observer';

  @override
  Future<HookBeforeResult> beforeSyscall(SyscallHookContext context) async {
    if (!context.isApprovalPrecheck &&
        context.pid == 1 &&
        context.syscallName != 'sys_llm_chat') {
      _mapperProvider()?.recordBeforeSyscall(context);
    }
    return const HookAllow();
  }

  @override
  Future<void> afterSyscall(
    SyscallHookContext context,
    SyscallResult<Map<String, dynamic>> result,
  ) async {
    if (!context.isApprovalPrecheck &&
        context.pid == 1 &&
        context.syscallName != 'sys_llm_chat') {
      _mapperProvider()?.recordAfterSyscall(context, result);
    }
  }
}

class _AcpSession {
  _AcpSession({
    required this.managed,
    required this.mapper,
    required this.eventSubscription,
    required List<AcpModelOption> initialCatalog,
    required this.modelPolicy,
  }) : _modelOptions = List<AcpModelOption>.from(initialCatalog);

  final ManagedActorSession managed;
  final AcpEventMapper mapper;
  final StreamSubscription<AgentLoopEvent> eventSubscription;
  final ModelPolicy modelPolicy;
  final List<AcpModelOption> _modelOptions;

  String get sessionId => managed.sessionId;
  KernelBootstrap get bootstrap => managed.bootstrap;
  String get modeId => managed.modeId;
  set modeId(String value) => managed.modeId = value;
  bool get isPromptActive => managed.isPromptActive;

  void ensureModelInOptions(String canonicalModelId) {
    final parsed = ModelIdentifier.parse(canonicalModelId);
    if (!parsed.ok || modelPolicy.validateModel(parsed.value!) != null) {
      return;
    }
    final exists = _modelOptions.any((opt) => opt.value == canonicalModelId);
    if (!exists) {
      _modelOptions.add(
        AcpModelOption(
          value: canonicalModelId,
          name: canonicalModelId,
          description: 'Custom configured model',
        ),
      );
    }
  }

  List<Map<String, dynamic>> buildConfigOptions() {
    final current = bootstrap.modelResolver.effectiveModelString();
    ensureModelInOptions(current);
    return <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'model',
        'name': 'Model',
        'description': 'Active LLM provider/model for subsequent turns',
        'category': 'model',
        'type': 'select',
        'currentValue': current,
        'options': _modelOptions.map((o) => o.toJson()).toList(growable: false),
      },
    ];
  }
}
