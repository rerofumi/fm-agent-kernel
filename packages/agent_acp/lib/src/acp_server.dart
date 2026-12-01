import 'dart:async';
import 'dart:convert';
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
    this.startupReasoningEffort,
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
    this.boardCoordinatorRegistry,
  });

  final String? startupModel;

  /// Daemon-level fallback default model (`--default-model`, Priority 5 in [ModelResolver]; [D-807]).
  final String? startupFallbackModel;

  /// Explicit startup reasoning effort (`--reasoning-effort`, Priority 3 in [ReasoningEffortResolver]; [D-1010]).
  final String? startupReasoningEffort;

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

  /// Optional shared [BoardCoordinatorRegistry] (defaults to a single daemon-wide instance, [D-905]).
  final BoardCoordinatorRegistry? boardCoordinatorRegistry;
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
      defaultCustomizeConfig: _defaultCustomizeBootstrapConfig,
      onSessionMaterialized: _onSessionMaterialized,
      jjExecutable: config.jjExecutable,
    );

    boardRegistry = config.boardCoordinatorRegistry ??
        BoardCoordinatorRegistry(
          repoLockRegistry: repoLockRegistry,
          jjExecutable: config.jjExecutable,
          clock: config.clock,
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

  /// Daemon-wide [BoardCoordinatorRegistry] sharing persistent Kanban boards across sessions ([D-905]).
  late final BoardCoordinatorRegistry boardRegistry;

  final Map<String, _AcpSession> _sessions = <String, _AcpSession>{};
  final Map<String, _AcpEventBinding> _pendingBindingsBySessionId =
      <String, _AcpEventBinding>{};
  final Map<String, _AcpEventBinding> _materializedBindingsBySessionId =
      <String, _AcpEventBinding>{};
  final Map<BoardCoordinator, StreamSubscription<BoardEvent>> _boardEventSubs =
      <BoardCoordinator, StreamSubscription<BoardEvent>>{};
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
  /// all actor sessions, and flushes audit logs without deleting persisted card workspaces ([D-905]).
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    cancelActiveTurns('AcpServer.dispose');
    await jobScheduler.dispose();
    final boardSubs = _boardEventSubs.values.toList(growable: false);
    _boardEventSubs.clear();
    for (final sub in boardSubs) {
      await sub.cancel();
    }
    await boardRegistry.disposeAll();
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

  void _emitBoardEventNotification(BoardEvent event) {
    if (_disposed) {
      return;
    }
    _peer.sendNotification('_fm_agent_os/board_event', event.toJson());
  }

  void _emitTeamEventNotification(TeamEvent event) {
    if (_disposed) {
      return;
    }
    _peer.sendNotification('_fm_agent_os/team_event', event.toJson());
  }

  BoardCoordinator _getOrCreateBoardCoordinator({
    String? agentHomeDir,
    required String targetWorkspaceDir,
  }) {
    final normalizedHome =
        (agentHomeDir != null && agentHomeDir.trim().isNotEmpty)
            ? p.normalize(p.absolute(agentHomeDir.trim()))
            : null;
    final effectiveTarget = normalizedHome != null
        ? p.normalize(p.absolute(targetWorkspaceDir))
        : _inferMainRepoRoot(targetWorkspaceDir);
    if (normalizedHome != null) {
      _knownAgentHomeDirs.add(normalizedHome);
    }
    final coordinator = boardRegistry.getOrCreate(
      agentHomeDir: normalizedHome,
      targetWorkspaceDir: effectiveTarget,
      actorSessionManager: actorManager,
      jobScheduler: jobScheduler,
      onTeamEvent: _emitTeamEventNotification,
    );
    _boardEventSubs.putIfAbsent(
      coordinator,
      () => coordinator.events.listen(_emitBoardEventNotification),
    );
    return coordinator;
  }

  KernelBootstrapConfig _defaultCustomizeBootstrapConfig(
    KernelBootstrapConfig base,
  ) {
    final binding = base.sessionId != null
        ? _pendingBindingsBySessionId.putIfAbsent(
            base.sessionId!,
            _AcpEventBinding.new,
          )
        : _AcpEventBinding();
    final effectivePolicy = base.modelPolicy ?? _resolvePolicyForConfig(base);
    final coordinator = base.boardCoordinator ??
        _getOrCreateBoardCoordinator(
          agentHomeDir: base.agentHomeDir,
          targetWorkspaceDir: base.workspaceHostRoot,
        );
    return _customizeBootstrapConfig(
      base: base,
      effectivePolicy: effectivePolicy,
      effectiveMaxContextTokens:
          base.maxContextTokens ?? config.maxContextTokens,
      mergedMcpServers:
          base.mcpServers.isNotEmpty ? base.mcpServers : config.mcpServers,
      boardCoordinator: coordinator,
      stackedTaskManager:
          base.stackedTaskManager ?? coordinator.stackedTaskManager,
      binding: binding,
    );
  }

  void _onSessionMaterialized(
    ManagedActorSession managed, {
    required bool restored,
  }) {
    final binding =
        _materializedBindingsBySessionId.remove(managed.sessionId) ??
            _pendingBindingsBySessionId.remove(managed.sessionId) ??
            _AcpEventBinding();
    _ensureAcpSession(
      managed,
      binding: binding,
      modelPolicy: managed.bootstrap.modelPolicy,
    );
  }

  KernelBootstrap _createManagedBootstrap(KernelBootstrapConfig cfg) {
    final bootstrap = config.bootstrapFactory != null
        ? config.bootstrapFactory!(cfg)
        : KernelBootstrap.create(cfg);

    if (bootstrap.stackedTaskManager != null &&
        bootstrap.jjDriver.stackedTaskRegistry == null) {
      bootstrap.jjDriver.stackedTaskRegistry =
          bootstrap.stackedTaskManager!.registry;
    }

    final binding = _pendingBindingsBySessionId.remove(bootstrap.sessionId) ??
        (cfg.sessionId != null
            ? _pendingBindingsBySessionId.remove(cfg.sessionId!)
            : null);
    if (binding != null) {
      final roots = bootstrap.executionRoots;
      final mapper = AcpEventMapper(
        sessionId: bootstrap.sessionId,
        peer: _peer,
        namespace: bootstrap.namespace,
        jjContext: bootstrap.pcb.jjContext,
        redactor: bootstrap.redactor,
        contextWindowSize: cfg.maxContextTokens ??
            bootstrap.pcb.quota.maxTotalTokens ??
            32768,
        actor: AcpActorDescriptor(
          personaId: roots.isBotMode ? (roots.personaId ?? 'default') : 'mode_a',
          contextId: 'session:${bootstrap.sessionId}',
          runPhase: bootstrap.runPhase.wireValue,
        ),
      );
      binding.mapper = mapper;
      bootstrap.approvalGate.onGrantConsumed = mapper.recordGrantConsumed;
      binding.eventSubscription =
          bootstrap.processRunner.events.listen(mapper.onAgentLoopEvent);
      _materializedBindingsBySessionId[bootstrap.sessionId] = binding;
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
      '_fm_agent_os/growth_revert' => _onGrowthRevert(params),
      '_fm_agent_os/skill_promote_shared' => _onSkillPromoteShared(params),
      '_fm_agent_os/persona_list' => _onPersonaList(params),
      '_fm_agent_os/persona_inspect' => _onPersonaInspect(params),
      '_fm_agent_os/board_list' => _onBoardList(params),
      '_fm_agent_os/board_create' => _onBoardCreate(params),
      '_fm_agent_os/board_transition' => _onBoardTransition(params),
      '_fm_agent_os/board_answer_input' => _onBoardAnswerInput(params),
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
    BoardCoordinator? boardCoordinator,
    StackedTaskManager? stackedTaskManager,
  }) {
    final effectiveBinding = base.sessionId != null
        ? _pendingBindingsBySessionId.putIfAbsent(
            base.sessionId!,
            () => binding,
          )
        : binding;

    final approvalHandler = base.approvalHandler ??
        AcpApprovalHandler(
          peer: _peer,
          activeToolCallIdProvider: () =>
              effectiveBinding.mapper?.activeToolCallId,
          onDecision: (req, decision) =>
              effectiveBinding.mapper?.recordApprovalResolution(req, decision),
        );
    final hasObserverHook = base.hooks.any((h) => h is _DeferredAcpObserverHook);
    final observerHook = _DeferredAcpObserverHook(() => effectiveBinding.mapper);
    final mergedHooks = hasObserverHook
        ? base.hooks
        : <SyscallHook>[...base.hooks, observerHook];

    final effectiveMaxSyscalls =
        config.maxSyscallsPerTurn ?? max(256, config.maxStepsPerTurn * 8);
    final leadQuota = ResourceQuota(
      maxChildProcesses: ResourceQuota.stage2Default.maxChildProcesses,
      maxSyscallCountPerTurn: effectiveMaxSyscalls,
    );
    final resolvedBoard = boardCoordinator ?? base.boardCoordinator;
    final resolvedStackMgr = stackedTaskManager ??
        base.stackedTaskManager ??
        resolvedBoard?.stackedTaskManager;

    return KernelBootstrapConfig(
      workspaceHostRoot: base.workspaceHostRoot,
      agentHomeDir: base.agentHomeDir,
      personaId: base.personaId,
      executionRoots: base.executionRoots,
      runPhaseOverride: base.runPhaseOverride,
      sessionId: base.sessionId,
      sessionUuid: base.sessionUuid,
      startupModel: config.startupModel ?? base.startupModel,
      startupFallbackModel:
          config.startupFallbackModel ?? base.startupFallbackModel,
      startupReasoningEffort:
          config.startupReasoningEffort ?? base.startupReasoningEffort,
      systemInstruction: config.systemInstruction,
      approvalHandler: approvalHandler,
      hooks: mergedHooks,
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
      enableStructuredStopSyscalls: base.enableStructuredStopSyscalls,
      maxContextTokens: effectiveMaxContextTokens,
      mcpServers: mergedMcpServers,
      stackedTaskManager: resolvedStackMgr,
      boardCoordinator: resolvedBoard,
      onTeamEvent:
          resolvedBoard == null ? (base.onTeamEvent ?? _emitTeamEventNotification) : null,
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
          effectiveBinding.mapper?.recordPagingReport(report);
        }
      },
      onLlmStreamEvent: (sid, turnIndex, event) {
        effectiveBinding.mapper?.onLlmStreamEvent(sid, turnIndex, event, pid: 1);
      },
    );
  }

  _AcpSession _ensureAcpSession(
    ManagedActorSession managed, {
    required _AcpEventBinding binding,
    List<AcpModelOption> initialCatalog = const <AcpModelOption>[],
    ModelPolicy? modelPolicy,
  }) {
    AcpActorDescriptor buildLiveActor() => AcpActorDescriptor(
          personaId: managed.sessionKey.personaId,
          contextId: managed.sessionKey.contextId,
          runPhase: managed.bootstrap.runPhase.wireValue,
        );

    final existing = _sessions[managed.sessionId];
    if (existing != null && identical(existing.managed, managed)) {
      existing.mapper.actorProvider = buildLiveActor;
      if (initialCatalog.isNotEmpty) {
        existing.mergeModelOptions(initialCatalog);
      }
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
          actorProvider: buildLiveActor,
        );
    mapper.actorProvider = buildLiveActor;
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

  Future<Map<String, dynamic>> _onSetConfigOption(
    Map<String, dynamic> params,
  ) async {
    final session = _requireSession(params);
    final configId = params['configId'];
    final value = params['value'];

    if (configId == 'model') {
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
      if (session.bootstrap.executionRoots.isBotMode ||
          session.managed.isSuspended) {
        await actorManager.saveSessionSnapshot(session.managed);
      }
      return <String, dynamic>{
        'configOptions': session.buildConfigOptions(),
      };
    }

    if (configId == 'reasoning_effort') {
      if (value is! String || value.trim().isEmpty) {
        throw const JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: value must be "default" or a valid reasoning effort level.',
        );
      }
      final parsed = ReasoningEffort.parseOptional(value, fieldName: 'value');
      if (!parsed.ok) {
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          parsed.error!.message,
          data: parsed.error!.toJson(),
        );
      }

      final res = session.bootstrap.processRunner
          .setSessionReasoningEffort(value);
      if (!res.ok) {
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          res.error!.message,
          data: res.error!.toJson(),
        );
      }

      if (session.bootstrap.executionRoots.isBotMode ||
          session.managed.isSuspended) {
        await actorManager.saveSessionSnapshot(session.managed);
      }
      return <String, dynamic>{
        'configOptions': session.buildConfigOptions(),
      };
    }

    throw JsonRpcException(
      JsonRpcErrorCodes.invalidParams,
      'Invalid params: unsupported configId "$configId".',
    );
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
    String? reasoningEffortOverride;
    var hasReasoningEffortOverride = false;
    var hasMetaReasoningEffortOverride = false;
    String? taskId;
    String? explicitTargetPersonaId;
    String? metaContextId;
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

      final effortOverrideVal = rawMeta['fm_agent_os/reasoningEffortOverride'];
      if (effortOverrideVal != null) {
        if (effortOverrideVal is! String || effortOverrideVal.trim().isEmpty) {
          throw const JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            'Invalid params: _meta["fm_agent_os/reasoningEffortOverride"] must be a non-empty string.',
          );
        }
        final effortCheck = ReasoningEffort.parseOptional(
          effortOverrideVal,
          fieldName: '_meta["fm_agent_os/reasoningEffortOverride"]',
        );
        if (!effortCheck.ok) {
          throw JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            effortCheck.error!.message,
            data: effortCheck.error!.toJson(),
          );
        }
        hasMetaReasoningEffortOverride = true;
        hasReasoningEffortOverride = true;
        reasoningEffortOverride = effortCheck.value!.isExplicitDefault
            ? ReasoningEffort.defaultToken
            : effortCheck.value!.effort?.wireValue;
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

      final rawTargetPersona = rawMeta['fm_agent_os/targetPersonaId'];
      if (rawTargetPersona != null) {
        if (rawTargetPersona is! String || rawTargetPersona.trim().isEmpty) {
          throw const JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            'Invalid params: _meta["fm_agent_os/targetPersonaId"] must be a non-empty string.',
          );
        }
        explicitTargetPersonaId = rawTargetPersona.trim();
      }

      final rawMetaContextId = rawMeta['fm_agent_os/contextId'];
      if (rawMetaContextId != null) {
        if (rawMetaContextId is! String || rawMetaContextId.trim().isEmpty) {
          throw const JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            'Invalid params: _meta["fm_agent_os/contextId"] must be a non-empty string.',
          );
        }
        metaContextId = rawMetaContextId.trim();
      }
    }

    // Apply `@<personaId>` mention / explicit targetPersonaId routing for Bot Mode chat prompts ([D-910] §2.2).
    var effectiveSession = session;
    var effectiveUserInput = userInput;
    if (taskId == null &&
        !session.managed.isCardBoundSession &&
        session.bootstrap.executionRoots.isBotMode &&
        session.bootstrap.executionRoots.agentHomeDir != null &&
        (explicitTargetPersonaId != null ||
            session.bootstrap.runPhase != SessionRunPhase.bootstrap)) {
      final routeRes = resolveChatTargetPersona(
        userInput: userInput,
        agentHomeDir: session.bootstrap.executionRoots.agentHomeDir,
        targetPersonaId: explicitTargetPersonaId,
        contextId: metaContextId ?? session.managed.sessionKey.contextId,
      );
      if (!routeRes.ok) {
        _throwMappedSyscallError(
          routeRes.error!,
          redactor: session.bootstrap.redactor,
        );
      }
      final route = routeRes.value!;
      final hasExplicitRouting =
          route.routedByMention || explicitTargetPersonaId != null;
      if (hasExplicitRouting &&
          (route.routedByMention ||
              route.personaId.toLowerCase() !=
                  session.managed.sessionKey.personaId.toLowerCase())) {
        if (route.personaId.toLowerCase() !=
                session.managed.sessionKey.personaId.toLowerCase() ||
            route.contextId != session.managed.sessionKey.contextId) {
          final openRes = await actorManager.openOrRestoreSession(
            cwd: session.bootstrap.executionRoots.targetWorkspaceDir,
            agentHomeDir: session.bootstrap.executionRoots.agentHomeDir,
            personaId: route.personaId,
            contextId: route.contextId,
            resume: true,
          );
          if (!openRes.ok) {
            _throwMappedSyscallError(
              openRes.error!,
              redactor: session.bootstrap.redactor,
            );
          }
          effectiveSession = _ensureAcpSession(
            openRes.value!.session,
            binding: _AcpEventBinding(),
            modelPolicy: openRes.value!.session.bootstrap.modelPolicy,
          );
          if (effectiveSession.isPromptActive) {
            throw JsonRpcException(
              JsonRpcErrorCodes.serverError,
              'A prompt turn is already active for session "${effectiveSession.sessionId}".',
              data: const <String, dynamic>{
                'code': 'ECONFLICT',
                'reason': 'PROMPT_ALREADY_ACTIVE',
              },
            );
          }
        }
        effectiveUserInput = route.effectiveUserInput;
        explicitPriority ??= route.priority;
        _emitTeamEventNotification(
          TeamEvent(
            kind: TeamEventKind.mentionRouted,
            personaId: session.managed.sessionKey.personaId,
            targetPersonaId: route.personaId,
            contextId: route.contextId,
            runPhase: effectiveSession.bootstrap.runPhase.wireValue,
            summary:
                'Routed chat message to @${route.personaId} (${route.contextId}).',
            timestampUtc: (config.clock ?? DateTime.now)()
                .toUtc()
                .toIso8601String(),
          ),
        );
      }
    }

    StackedTaskNode? boundTask;
    if (taskId != null) {
      final boardCoord = effectiveSession.bootstrap.boardCoordinator;
      if (boardCoord != null && !boardCoord.isRestored) {
        await boardCoord.restoreAndReconcile();
      }
      final stackMgr = effectiveSession.bootstrap.stackedTaskManager;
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
    final mcpSummary = effectiveSession.bootstrap.renderDynamicContextSummary();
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

    final origNamespace = effectiveSession.bootstrap.pcb.namespace;
    final origWsName = effectiveSession.bootstrap.pcb.jjWorkspaceName;
    final origWsRoot = effectiveSession.bootstrap.pcb.jjWorkspaceRoot;
    final origWorkingChangeId =
        effectiveSession.bootstrap.pcb.jjContext.workingChangeId;
    final phaseBefore = effectiveSession.bootstrap.runPhase;

    if (boundTask != null) {
      boundTask.state = StackedTaskState.running;
      boundTask.activePid = 1;
      // Preserve multi-layer ACL (`deniedSubpaths`, `readOnlySubpaths`, `allowedWorkspaceSubpaths`) ([D-804]).
      effectiveSession.bootstrap.pcb.namespace =
          origNamespace.withWorkspaceHostRoot(
        boundTask.workspaceRoot,
      );
      effectiveSession.bootstrap.pcb.jjWorkspaceName = boundTask.workspaceName;
      effectiveSession.bootstrap.pcb.jjWorkspaceRoot = boundTask.workspaceRoot;
      effectiveSession.bootstrap.pcb.jjContext.workingChangeId =
          boundTask.workingChangeId;
      await effectiveSession.bootstrap.boardCoordinator?.syncFromTaskNode(
        boundTask.taskId,
        explicitState: BoardCardState.inProgress,
      );
      effectiveSession.mapper.emitTeamEvent(<String, dynamic>{
        'kind': 'task_started',
        'task': boundTask.toJson(),
      });
    }

    if (boundTask != null) {
      modelOverride ??= boundTask.assignedModel;
      if (!hasMetaReasoningEffortOverride &&
          boundTask.assignedReasoningEffort != null) {
        hasReasoningEffortOverride = true;
        reasoningEffortOverride = boundTask.assignedReasoningEffort!.wireValue;
      }
    }

    AgentTurnResult? result;
    try {
      final execRes = await actorManager.runPrompt(
        sessionId: effectiveSession.sessionId,
        userInput: effectiveUserInput,
        explicitPriority: explicitPriority,
        hasBoundTask: boundTask != null,
        modelOverride: modelOverride,
        reasoningEffortOverride: reasoningEffortOverride,
        hasReasoningEffortOverride: hasReasoningEffortOverride,
        dynamicContextSummary: dynamicContextSummary,
      );
      if (!execRes.ok) {
        _throwMappedSyscallError(
          execRes.error!,
          redactor: effectiveSession.bootstrap.redactor,
        );
      }
      result = execRes.value!.turnResult;
    } finally {
      if (boundTask != null) {
        effectiveSession.bootstrap.pcb.namespace = origNamespace;
        effectiveSession.bootstrap.pcb.jjWorkspaceName = origWsName;
        effectiveSession.bootstrap.pcb.jjWorkspaceRoot = origWsRoot;
        effectiveSession.bootstrap.pcb.jjContext.workingChangeId =
            origWorkingChangeId;

        final stackMgr = effectiveSession.bootstrap.stackedTaskManager!;
        final syncRes = await stackMgr.syncTasks(taskId: boundTask.taskId);
        boundTask.activePid = null;
        if (effectiveSession.bootstrap.pcb.state != ProcessState.stopped) {
          if (result == null || !result.ok) {
            boundTask.state = StackedTaskState.failed;
          } else if (boundTask.hasConflicts) {
            boundTask.state = StackedTaskState.conflict;
          } else if (result.stopReason == StopReason.needsInput) {
            boundTask.state = StackedTaskState.paused;
          } else {
            boundTask.state = StackedTaskState.review;
          }
        }
        final boardCoord = effectiveSession.bootstrap.boardCoordinator;
        if (boardCoord != null) {
          if (result != null && result.stopReason == StopReason.needsInput) {
            final req = result.pendingInput;
            final nowUtc =
                (config.clock ?? DateTime.now)().toUtc().toIso8601String();
            final pending = PendingInputPrompt(
              question: req?.question ??
                  'Input required for task "${boundTask.taskId}".',
              options: req?.options ?? const <String>[],
              contextSummary: req?.contextSummary ?? '',
              sessionKey: effectiveSession.managed.sessionKey.canonicalKey,
              escalationReason: PendingInputPrompt.reasonUserQuestion,
              requestedAtUtc: req?.requestedAtUtc ?? nowUtc,
            );
            await boardCoord.transitionCard(
              cardId: boundTask.taskId,
              toState: BoardCardState.needsInput,
              actorType: BoardActorType.system,
              actorPersonaId: effectiveSession.managed.sessionKey.personaId,
              comment: pending.question,
              pendingInput: pending,
            );
          } else {
            await boardCoord.syncFromTaskNode(
              boundTask.taskId,
              actorPersonaId: effectiveSession.bootstrap.executionRoots.isBotMode
                  ? (effectiveSession.bootstrap.executionRoots.personaId ??
                      'default')
                  : null,
            );
          }
        }
        effectiveSession.mapper.emitTeamEvent(<String, dynamic>{
          'kind': 'task_completed',
          'task': boundTask.toJson(),
          if (syncRes.ok) 'cascadedTasks': syncRes.value!['cascadedTasks'],
        });
      }
    }

    // Notify clients immediately when a Bootstrap session completes genesis commit (`bootstrap -> task`).
    if (phaseBefore == SessionRunPhase.bootstrap &&
        effectiveSession.bootstrap.runPhase == SessionRunPhase.task &&
        effectiveSession.bootstrap.executionRoots.agentHomeDir != null &&
        !_disposed) {
      final bootEvent = GrowthEvent(
        agentHomeDir: effectiveSession.bootstrap.executionRoots.agentHomeDir!,
        personaId: effectiveSession.managed.sessionKey.personaId,
        jobId: 'bootstrap_${effectiveSession.sessionId}',
        kind: 'persona_bootstrapped',
        contextId: effectiveSession.managed.sessionKey.contextId,
        runPhase: SessionRunPhase.task.wireValue,
      );
      _peer.sendNotification('_fm_agent_os/growth_event', bootEvent.toJson());
    }

    return _buildTurnRpcResponse(session: effectiveSession, result: result);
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
      'reasoningEffort': result.reasoningEffort?.wireValue,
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
        'board': _buildBoardStatusSummary(),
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
    final effortResolver = session.bootstrap.reasoningEffortResolver;
    final effortDetail = effortResolver.resolveDetailed().value;
    return <String, dynamic>{
      'daemonPid': pid,
      'sessionId': session.sessionId,
      'executionRoots': session.bootstrap.executionRoots.toJson(),
      'sessionKey': session.managed.sessionKey.toJson(),
      'runPhase': session.bootstrap.runPhase.wireValue,
      'snapshotGeneration': session.bootstrap.snapshotGeneration,
      'suspended': session.managed.isSuspended,
      'pendingInput': session.managed.pendingInput?.toJson(),
      'blockReport': session.managed.blockReport?.toJson(),
      'model': session.bootstrap.modelResolver.effectiveModelString(),
      'selectedReasoningEffort': effortResolver.sessionSelectedWireValue,
      'reasoningEffort': effortDetail?.effort?.wireValue,
      'reasoningEffortLayer':
          (effortDetail?.layer ?? ReasoningEffortResolutionLayer.unspecified)
              .wireValue,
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
      'board': _buildBoardStatusSummary(
        coordinator: session.bootstrap.boardCoordinator,
      ),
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
    final boardCoord = session.bootstrap.boardCoordinator;
    if (boardCoord != null && !boardCoord.isRestored) {
      await boardCoord.restoreAndReconcile();
    }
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
    final rawReasoningEffort = params['reasoningEffort'];
    if (rawReasoningEffort != null) {
      if (rawReasoningEffort is! String) {
        throw const JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: reasoningEffort must be a string.',
        );
      }
      final check = ReasoningEffort.parseOptional(
        rawReasoningEffort,
        fieldName: 'reasoningEffort',
      );
      if (!check.ok) {
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          check.error!.message,
          data: check.error!.toJson(),
        );
      }
    }
    final res = await stackMgr.createTask(
      taskId: params['taskId'] as String?,
      title: title,
      description: (params['description'] as String?) ?? '',
      parentTaskId: params['parentTaskId'] as String?,
      baseChangeId: params['baseChangeId'] as String?,
      model: params['model'] as String?,
      reasoningEffort: rawReasoningEffort as String?,
    );
    if (!res.ok) {
      _throwSyscallRpcError(session, res.error!);
    }
    if (session.bootstrap.pcb.jjContext.state == TxState.readOnly &&
        stackMgr.jjDriver.txContext.state == TxState.active &&
        _pathsEqual(
          session.bootstrap.jjDriver.workspaceHostRoot,
          stackMgr.jjDriver.workspaceHostRoot,
        )) {
      session.bootstrap.pcb.jjContext.restoreFromJson(
        stackMgr.jjDriver.txContext.toJson(),
      );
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

    String? nextModel;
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
      nextModel = check.value!.canonicalId;
    }

    StackedTaskState? nextState;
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
      nextState = parsedState;
    }

    var shouldUpdateEffort = false;
    ReasoningEffort? nextEffort;
    if (params.containsKey('reasoningEffort')) {
      final rawEffort = params['reasoningEffort'];
      if (rawEffort != null) {
        if (rawEffort is! String) {
          throw const JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            'Invalid params: reasoningEffort must be a string.',
          );
        }
        final check = ReasoningEffort.parseOptional(
          rawEffort,
          fieldName: 'reasoningEffort',
        );
        if (!check.ok) {
          throw JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            check.error!.message,
            data: check.error!.toJson(),
          );
        }
        shouldUpdateEffort = true;
        nextEffort = check.value!.effort;
      } else {
        shouldUpdateEffort = true;
        nextEffort = null;
      }
    }

    String? nextTitle;
    final rawTitle = params['title'];
    if (rawTitle != null) {
      if (rawTitle is! String) {
        throw const JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: title must be a string.',
        );
      }
      if (rawTitle.trim().isNotEmpty) {
        nextTitle = rawTitle.trim();
      }
    }

    String? nextDesc;
    final rawDesc = params['description'];
    if (rawDesc != null) {
      if (rawDesc is! String) {
        throw const JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: description must be a string.',
        );
      }
      nextDesc = rawDesc;
    }

    // Apply all mutations only after every parameter passes validation (0 side effects on error; [D-1010]).
    if (nextModel != null) {
      node.assignedModel = nextModel;
    }
    if (nextState != null) {
      node.state = nextState;
    }
    if (shouldUpdateEffort) {
      node.assignedReasoningEffort = nextEffort;
    }
    if (nextTitle != null) {
      node.title = nextTitle;
    }
    if (nextDesc != null) {
      node.description = nextDesc;
    }

    await session.bootstrap.boardCoordinator?.syncFromTaskNode(node.taskId);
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
      final trimmedId = rawTaskId.trim();
      final boardCoord = session.bootstrap.boardCoordinator;
      if (boardCoord != null && !boardCoord.isRestored) {
        await boardCoord.restoreAndReconcile();
      }
      final stackMgr = _requireStackedTaskManager(session);
      final node = stackMgr.registry.getByTaskId(trimmedId);
      if (node == null) {
        _throwSyscallRpcError(
          session,
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'TASK_NOT_FOUND',
            message: 'Task "$trimmedId" was not found.',
          ),
        );
      }
      final card = boardCoord?.getCard(trimmedId);
      final diffDriver = (card != null ? boardCoord?.jjDriverForCard(card) : null) ??
          session.bootstrap.jjDriver;
      final diffRes = await diffDriver.diffForTask(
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
      await session.bootstrap.boardCoordinator?.syncFromTaskNode(
        taskNode.taskId,
        explicitState: BoardCardState.done,
      );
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
    final rawEffortOverride = params['reasoningEffortOverride'];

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

    String? reasoningEffortOverride;
    var hasReasoningEffortOverride = false;
    if (rawEffortOverride != null) {
      if (rawEffortOverride is! String) {
        throw const JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: reasoningEffortOverride must be a string.',
        );
      }
      if (rawEffortOverride.trim().isNotEmpty) {
        final check = ReasoningEffort.parseOptional(
          rawEffortOverride,
          fieldName: 'reasoningEffortOverride',
        );
        if (!check.ok) {
          throw JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            check.error!.message,
            data: check.error!.toJson(),
          );
        }
        hasReasoningEffortOverride = true;
        reasoningEffortOverride = check.value!.isExplicitDefault
            ? ReasoningEffort.defaultToken
            : check.value!.effort?.wireValue;
      }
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
        reasoningEffortOverride: reasoningEffortOverride,
        hasReasoningEffortOverride: hasReasoningEffortOverride,
        cliExplicitReasoningEffort:
            b.reasoningEffortResolver.cliExplicitReasoningEffort?.wireValue,
        sessionSelectedReasoningEffort: b
            .reasoningEffortResolver.sessionSelectedReasoningEffort?.wireValue,
        daemonDefaultReasoningEffort:
            b.reasoningEffortResolver.daemonDefaultReasoningEffort?.wireValue,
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
        reasoningEffortOverride: reasoningEffortOverride,
        hasReasoningEffortOverride: hasReasoningEffortOverride,
        cliExplicitReasoningEffort: config.startupReasoningEffort,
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
    final rawPersonaId = _parseOptionalNonEmptyString(params, 'personaId');
    final homeDir = session.bootstrap.executionRoots.agentHomeDir ??
        _parseOptionalNonEmptyString(params, 'agentHomeDir');
    if (homeDir != null && rawPersonaId != null) {
      actorManager.reloadActiveSessionsForBotHome(
        homeDir,
        personaId: rawPersonaId,
      );
    }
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

  /// Safely reverts a `[growth:*]` commit (2-stage `jj revert --onto`) or discards a `conflict_pending` job ([D-913] §5.2).
  Future<Map<String, dynamic>> _onGrowthRevert(
    Map<String, dynamic> params,
  ) async {
    final homeDir = await _resolveRequiredAgentHomeDir(
      params,
      missingReason: 'GROWTH_REVERT_REQUIRES_BOT_HOME',
    );
    final rawChangeId = params['changeId'];
    final rawJobId = params['jobId'];
    final rawReason = params['reason'];
    if (rawChangeId != null && rawChangeId is! String) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: changeId must be a string.',
      );
    }
    if (rawJobId != null && rawJobId is! String) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: jobId must be a string.',
      );
    }
    if (rawReason != null && rawReason is! String) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: reason must be a string.',
      );
    }

    final driver = GrowthRevertDriver(
      lockRegistry: repoLockRegistry,
      jjExecutable: config.jjExecutable,
      clock: config.clock,
    );
    final res = await driver.revert(
      agentHomeDir: homeDir,
      changeId: rawChangeId as String?,
      jobId: rawJobId as String?,
      reason: rawReason as String?,
    );
    if (!res.ok) {
      _throwMappedSyscallError(res.error!);
    }

    final outcome = res.value!;
    final notice = outcome.kind == 'commit_reverted'
        ? 'Growth commit ${outcome.revertedChangeId} reverted (${outcome.revertCommitChangeId}).'
        : 'Discarded conflicted growth job ${outcome.discardedJobId}.';
    actorManager.reloadActiveSessionsForBotHome(
      homeDir,
      personaId: outcome.personaId,
      growthNotice: notice,
    );

    if (!_disposed) {
      final event = GrowthEvent(
        agentHomeDir: homeDir,
        personaId: outcome.personaId,
        jobId: outcome.discardedJobId ??
            'revert_${outcome.revertCommitChangeId ?? 'op'}',
        kind: 'growth_reverted',
        jjChangeId: outcome.revertCommitChangeId ?? outcome.discardedChangeId,
        contextId: 'growth:governance',
        runPhase: 'retrospective',
      );
      _peer.sendNotification('_fm_agent_os/growth_event', event.toJson());
    }

    return outcome.toJson();
  }

  /// Validates and promotes a `verified`/`core` personal skill into `<agentHomeDir>/shared/skills/` ([D-913] §5.3).
  Future<Map<String, dynamic>> _onSkillPromoteShared(
    Map<String, dynamic> params,
  ) async {
    final homeDir = await _resolveRequiredAgentHomeDir(
      params,
      missingReason: 'SKILL_PROMOTE_REQUIRES_BOT_HOME',
    );
    final rawPersonaId = params['personaId'];
    final rawSkillName = params['skillName'];
    if (rawPersonaId is! String || rawPersonaId.trim().isEmpty) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: personaId must be a non-empty string.',
      );
    }
    if (rawSkillName is! String || rawSkillName.trim().isEmpty) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: skillName must be a non-empty string.',
      );
    }

    final promoter = SharedSkillPromoter(
      lockRegistry: repoLockRegistry,
      jjExecutable: config.jjExecutable,
      clock: config.clock,
    );
    final res = await promoter.promoteShared(
      agentHomeDir: homeDir,
      personaId: rawPersonaId.trim(),
      skillName: rawSkillName.trim(),
    );
    if (!res.ok) {
      _throwMappedSyscallError(res.error!);
    }

    final outcome = res.value!;
    actorManager.reloadActiveSessionsForBotHome(
      homeDir,
      personaId: 'shared',
      growthNotice:
          'Shared skill "${outcome.skillName}" promoted from @${outcome.personaId}.',
    );

    if (!_disposed) {
      final event = GrowthEvent(
        agentHomeDir: homeDir,
        personaId: 'shared',
        jobId: 'promote_${outcome.skillName}',
        kind: 'skill_promoted_shared',
        skills: <String>[outcome.skillName],
        jjChangeId: outcome.jjChangeId,
        contextId: 'growth:governance',
        runPhase: 'retrospective',
      );
      _peer.sendNotification('_fm_agent_os/growth_event', event.toJson());
    }

    return outcome.toJson();
  }

  /// Lists all personas in Bot Home, Bootstrap requirement, effective models, and skill counts with ZERO HTTP calls ([D-912] §4.1).
  Future<Map<String, dynamic>> _onPersonaList(
    Map<String, dynamic> params,
  ) async {
    final homeDir = await _resolveOptionalAgentHomeDir(params);
    if (homeDir == null) {
      return const <String, dynamic>{
        'botMode': false,
        'needsBootstrap': false,
        'personas': <Map<String, dynamic>>[],
      };
    }

    final needsBootstrap = !File(p.join(homeDir, 'SOUL.md')).existsSync();
    final personaIds = listPersonaIdsInBotHome(homeDir);
    const skillLoader = SkillDirectoryLoader();
    final sharedSkillsDir = p.join(homeDir, 'shared', 'skills');
    final sharedRegistry = skillLoader.loadFromScopedRoots(
      <ScopedSkillRoot>[
        ScopedSkillRoot(rootPath: sharedSkillsDir, scope: SkillScope.shared),
      ],
      captureSnapshot: false,
    );
    final sharedCount = sharedRegistry.allSkills.length;
    final allProposals = _loadProposalJsonMaps(homeDir);
    final normHomeCmp = Platform.isWindows ? homeDir.toLowerCase() : homeDir;

    final entries = <Map<String, dynamic>>[];
    for (final personaId in personaIds) {
      final personaDir = personaId == 'default'
          ? homeDir
          : p.normalize(p.join(homeDir, 'profiles', personaId));

      PersonaManifest? manifest;
      String effectiveModel = config.startupModel ??
          config.startupFallbackModel ??
          ModelResolver.stage1DefaultModelId;
      String? effectiveReasoningEffort =
          ReasoningEffort.tryParse(config.startupReasoningEffort)?.wireValue;
      final inspectRes = const ContextInspectionService().inspect(
        ContextInspectionRequest(
          cwd: homeDir,
          agentHomeDir: homeDir,
          personaId: personaId,
          cliExplicitModel: config.startupModel,
          startupFallbackModel: config.startupFallbackModel,
          cliExplicitReasoningEffort: config.startupReasoningEffort,
          skillsDirs: config.skillsDirs,
          skillsDirEnv: config.skillsDirEnv,
          explicitOpenAiCompatBaseUrl: config.openAiCompatBaseUrl,
        ),
      );
      if (inspectRes.ok && inspectRes.value != null) {
        manifest = inspectRes.value!.personaManifest;
        effectiveModel = inspectRes.value!.effectiveModel.canonicalId;
        effectiveReasoningEffort =
            inspectRes.value!.requestedReasoningEffort?.wireValue;
      }

      final personalRegistry = skillLoader.loadFromScopedRoots(
        <ScopedSkillRoot>[
          ScopedSkillRoot(
            rootPath: p.join(personaDir, 'skills'),
            scope: SkillScope.persona,
          ),
        ],
        captureSnapshot: false,
      );
      final personalSkills = personalRegistry.allSkills;
      final verifiedCount = personalSkills
          .where(
            (s) =>
                s.maturity == SkillMaturity.verified ||
                s.maturity == SkillMaturity.core,
          )
          .length;

      final pendingProposals = allProposals
          .where((prop) {
            final propPersona = (prop['personaId'] as String?)?.trim() ?? '';
            final propStatus = (prop['status'] as String?)?.trim() ?? 'proposed';
            return propPersona.toLowerCase() == personaId.toLowerCase() &&
                propStatus == 'proposed';
          })
          .length;

      final activeContexts = <String>[];
      for (final active in actorManager.activeSessions) {
        final r = active.bootstrap.executionRoots;
        if (!r.isBotMode || r.agentHomeDir == null) {
          continue;
        }
        final activeHome = p.normalize(p.absolute(r.agentHomeDir!));
        final activeHomeCmp =
            Platform.isWindows ? activeHome.toLowerCase() : activeHome;
        final activePersona = r.personaId ?? 'default';
        if (activeHomeCmp == normHomeCmp &&
            activePersona.toLowerCase() == personaId.toLowerCase()) {
          activeContexts.add(active.sessionKey.contextId);
        }
      }

      entries.add(<String, dynamic>{
        'personaId': personaId,
        'displayName': (manifest?.displayName != null &&
                manifest!.displayName!.trim().isNotEmpty)
            ? manifest.displayName!.trim()
            : (personaId == 'default' ? 'Partner Lead' : personaId),
        'roleDescription': _extractPersonaRoleSummary(personaDir, personaId),
        'effectiveModel': effectiveModel,
        'preferredReasoningEffort': manifest?.preferredReasoningEffort?.wireValue,
        'effectiveReasoningEffort': effectiveReasoningEffort,
        'manifest': manifest?.toJson(),
        'personalSkillCount': personalSkills.length,
        'verifiedSkillCount': verifiedCount,
        'sharedSkillCount': sharedCount,
        'pendingProposalCount': pendingProposals,
        'activeSessions': activeContexts,
      });
    }

    return <String, dynamic>{
      'botMode': true,
      'agentHomeDir': homeDir,
      'needsBootstrap': needsBootstrap,
      'personas': entries,
    };
  }

  /// Inspects a specific persona's 4 definition files, manifest, effective model, skills, and proposals with ZERO HTTP calls ([D-912] §4.1).
  Future<Map<String, dynamic>> _onPersonaInspect(
    Map<String, dynamic> params,
  ) async {
    final homeDir = await _resolveRequiredAgentHomeDir(
      params,
      missingReason: 'PERSONA_INSPECT_REQUIRES_BOT_HOME',
    );
    final rawPersonaId = params['personaId'];
    if (rawPersonaId is! String || rawPersonaId.trim().isEmpty) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: personaId must be a non-empty string.',
      );
    }
    final canonicalPersonaId = resolveExistingPersonaIdInBotHome(
      homeDir,
      rawPersonaId.trim(),
    );
    if (canonicalPersonaId == null) {
      throw JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'ENOENT: PERSONA_NOT_FOUND: Persona "${rawPersonaId.trim()}" does not exist in "$homeDir".',
        data: const <String, dynamic>{
          'code': 'ENOENT',
          'reason': 'PERSONA_NOT_FOUND',
        },
      );
    }

    final rawCwd = params['cwd'];
    if (rawCwd != null && rawCwd is! String) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: cwd must be a string.',
      );
    }
    final effectiveCwd =
        (rawCwd is String && rawCwd.trim().isNotEmpty) ? rawCwd.trim() : homeDir;

    final inspectRes = const ContextInspectionService().inspect(
      ContextInspectionRequest(
        cwd: effectiveCwd,
        agentHomeDir: homeDir,
        personaId: canonicalPersonaId,
        cliExplicitModel: config.startupModel,
        startupFallbackModel: config.startupFallbackModel,
        cliExplicitReasoningEffort: config.startupReasoningEffort,
        skillsDirs: config.skillsDirs,
        skillsDirEnv: config.skillsDirEnv,
        explicitOpenAiCompatBaseUrl: config.openAiCompatBaseUrl,
      ),
    );
    if (!inspectRes.ok) {
      _throwMappedSyscallError(inspectRes.error!);
    }
    final report = inspectRes.value!;

    final redactor = SecretRedactor()
      ..registerFromEnvironment(Platform.environment);
    LlmEnvLoader(
      sessionCwd: effectiveCwd,
      agentHomeDir: homeDir,
      redactor: redactor,
    );

    final personaDir = canonicalPersonaId == 'default'
        ? homeDir
        : p.normalize(p.join(homeDir, 'profiles', canonicalPersonaId));
    final fsDriver = HostFsDriver(
      namespace: VfsNamespace(workspaceHostRoot: homeDir),
    );

    final filesMap = <String, dynamic>{
      'WORKSPACE.md': await _inspectPersonaFile(
        fsDriver: fsDriver,
        homeDir: homeDir,
        hostPath: p.join(homeDir, 'WORKSPACE.md'),
        redactor: redactor,
      ),
      'SOUL.md': await _inspectPersonaFile(
        fsDriver: fsDriver,
        homeDir: homeDir,
        hostPath: p.join(personaDir, 'SOUL.md'),
        redactor: redactor,
      ),
      'AGENTS.md': await _inspectPersonaFile(
        fsDriver: fsDriver,
        homeDir: homeDir,
        hostPath: p.join(personaDir, 'AGENTS.md'),
        redactor: redactor,
      ),
      'MEMORY.md': await _inspectPersonaFile(
        fsDriver: fsDriver,
        homeDir: homeDir,
        hostPath: p.join(personaDir, 'MEMORY.md'),
        redactor: redactor,
      ),
    };

    final personalSkills = _inspectSkillsDirectory(
      p.join(personaDir, 'skills'),
      scope: SkillScope.persona,
      redactor: redactor,
    );
    final sharedSkills = _inspectSkillsDirectory(
      p.join(homeDir, 'shared', 'skills'),
      scope: SkillScope.shared,
      redactor: redactor,
    );

    final proposals = _loadProposalJsonMaps(
      homeDir,
      personaFilter: canonicalPersonaId,
      redactor: redactor,
    );

    return <String, dynamic>{
      'personaId': canonicalPersonaId,
      'agentHomeDir': homeDir,
      'manifest': report.personaManifest?.toJson(),
      'effectiveModel': report.effectiveModel.canonicalId,
      'modelResolutionReason': report.selectedModelLayer.wireValue,
      'reasoningEffortResolution': report.reasoningEffortResolution,
      'files': filesMap,
      'personalSkills': personalSkills,
      'sharedSkills': sharedSkills,
      'proposals': proposals,
    };
  }

  /// Lists all persistent Kanban board cards, automatically restoring & reconciling on first access ([D-912] §4.2).
  Future<Map<String, dynamic>> _onBoardList(
    Map<String, dynamic> params,
  ) async {
    final resolved = await _resolveAndRestoreBoardCoordinator(params);
    final coordinator = resolved.coordinator;
    final String mode;
    if (!coordinator.isBotMode) {
      mode = 'mode_a';
    } else if (resolved.cwd != null &&
        !_pathsEqual(resolved.cwd!, coordinator.agentHomeDir!)) {
      mode = 'mode_c';
    } else {
      mode = 'mode_b';
    }

    return <String, dynamic>{
      'mode': mode,
      'cards': coordinator.cards.map((c) => c.toJson()).toList(growable: false),
      'isIdle': coordinator.isIdle,
      'activeCardRuns': coordinator.activeCardRunCount,
      'queuedCardEvents': coordinator.queuedCardEventCount,
    };
  }

  /// Creates a persistent Kanban board card with an isolated `ws-card-<cardId>` workspace ([D-912] §4.2).
  Future<Map<String, dynamic>> _onBoardCreate(
    Map<String, dynamic> params,
  ) async {
    final resolved = await _resolveAndRestoreBoardCoordinator(params);
    final coordinator = resolved.coordinator;

    final rawTitle = params['title'];
    if (rawTitle is! String || rawTitle.trim().isEmpty) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: title must be a non-empty string.',
      );
    }

    final cardId = _parseOptionalNonEmptyString(params, 'cardId') ??
        _parseOptionalNonEmptyString(params, 'taskId');
    final description = _parseOptionalString(params, 'description') ?? '';
    final acceptanceCriteria =
        _parseOptionalString(params, 'acceptanceCriteria') ?? '';
    final assigneePersonaId =
        _parseOptionalNonEmptyString(params, 'assigneePersonaId');
    final reviewerPersonaId =
        _parseOptionalNonEmptyString(params, 'reviewerPersonaId');
    final targetWorkspaceDir =
        _parseOptionalNonEmptyString(params, 'targetWorkspaceDir');
    final parentTaskId = _parseOptionalNonEmptyString(params, 'parentTaskId');
    final assignedModel = _parseOptionalNonEmptyString(params, 'assignedModel') ??
        _parseOptionalNonEmptyString(params, 'model');

    String? assignedReasoningEffort;
    final rawAssignedEffort = params.containsKey('assignedReasoningEffort')
        ? params['assignedReasoningEffort']
        : params['reasoningEffort'];
    if (rawAssignedEffort != null) {
      if (rawAssignedEffort is! String) {
        throw const JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: assignedReasoningEffort must be a string.',
        );
      }
      final check = ReasoningEffort.parseOptional(
        rawAssignedEffort,
        fieldName: 'assignedReasoningEffort',
      );
      if (!check.ok) {
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          check.error!.message,
          data: check.error!.toJson(),
        );
      }
      assignedReasoningEffort = check.value!.effort?.wireValue;
    }

    final rawAutoStart = params['autoStart'];
    if (rawAutoStart != null && rawAutoStart is! bool) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: autoStart must be a boolean.',
      );
    }
    final autoStart = (rawAutoStart as bool?) ?? false;

    final rawMaxReworks = params['maxReworks'];
    if (rawMaxReworks != null && rawMaxReworks is! int) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: maxReworks must be an integer.',
      );
    }
    final rawMaxReplans = params['maxReplans'];
    if (rawMaxReplans != null && rawMaxReplans is! int) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: maxReplans must be an integer.',
      );
    }

    final budget = _parseOptionalCardBudget(params['budget']) ?? const CardBudget();

    String? canonicalAssignee = assigneePersonaId;
    String? canonicalReviewer = reviewerPersonaId;
    if (coordinator.isBotMode && coordinator.agentHomeDir != null) {
      if (assigneePersonaId != null) {
        canonicalAssignee = resolveExistingPersonaIdInBotHome(
          coordinator.agentHomeDir!,
          assigneePersonaId,
        );
        if (canonicalAssignee == null) {
          throw JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            'ENOENT: PERSONA_NOT_FOUND: Assignee persona "$assigneePersonaId" does not exist.',
            data: const <String, dynamic>{
              'code': 'ENOENT',
              'reason': 'PERSONA_NOT_FOUND',
            },
          );
        }
      }
      if (reviewerPersonaId != null) {
        canonicalReviewer = resolveExistingPersonaIdInBotHome(
          coordinator.agentHomeDir!,
          reviewerPersonaId,
        );
        if (canonicalReviewer == null) {
          throw JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            'ENOENT: PERSONA_NOT_FOUND: Reviewer persona "$reviewerPersonaId" does not exist.',
            data: const <String, dynamic>{
              'code': 'ENOENT',
              'reason': 'PERSONA_NOT_FOUND',
            },
          );
        }
      }
    }

    if (assignedModel != null) {
      final parsedModel = ModelIdentifier.parse(assignedModel);
      if (!parsedModel.ok) {
        _throwMappedSyscallError(parsedModel.error!);
      }
      final policy = _resolvePolicyForBoardScope(
        agentHomeDir: coordinator.agentHomeDir,
        cwd: targetWorkspaceDir ?? coordinator.defaultTargetWorkspaceDir,
      );
      final policyErr = policy.validateModel(parsedModel.value!);
      if (policyErr != null) {
        _throwMappedSyscallError(policyErr);
      }
    }

    final res = await coordinator.createCard(
      cardId: cardId,
      title: rawTitle.trim(),
      description: description,
      acceptanceCriteria: acceptanceCriteria,
      parentTaskId: parentTaskId,
      targetWorkspaceDir: targetWorkspaceDir,
      assigneePersonaId: canonicalAssignee,
      reviewerPersonaId: canonicalReviewer,
      assignedModel: assignedModel,
      assignedReasoningEffort: assignedReasoningEffort,
      autoStart: autoStart,
      maxReworks: (rawMaxReworks as int?) ?? BoardCard.defaultMaxReworks,
      maxReplans: (rawMaxReplans as int?) ?? BoardCard.defaultMaxReplans,
      budget: budget,
      actorType: BoardActorType.human,
      actorId: 'human',
    );
    if (!res.ok) {
      _throwMappedSyscallError(res.error!);
    }

    final card = res.value!;
    final autoStartedInModeA =
        autoStart && !coordinator.isBotMode && card.assigneePersonaId == null;
    if (autoStartedInModeA && card.state == BoardCardState.ready) {
      coordinator.enqueueAutoDispatch(card.cardId);
    }

    return <String, dynamic>{
      'card': card.toJson(),
      'autoStarted':
          autoStart && (card.assigneePersonaId != null || !coordinator.isBotMode),
    };
  }

  /// Transitions a Kanban board card through the kernel Segregation-of-Duties gate ([D-906], [D-912] §4.2).
  Future<Map<String, dynamic>> _onBoardTransition(
    Map<String, dynamic> params,
  ) async {
    final resolved = await _resolveAndRestoreBoardCoordinator(params);
    final coordinator = resolved.coordinator;

    final cardId = _parseOptionalNonEmptyString(params, 'cardId') ??
        _parseOptionalNonEmptyString(params, 'taskId');
    if (cardId == null) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: cardId must be a non-empty string.',
      );
    }
    final rawToState = _parseOptionalNonEmptyString(params, 'toState');
    if (rawToState == null) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: toState must be a non-empty string.',
      );
    }
    final toState = BoardCardState.tryParse(rawToState);
    if (toState == null) {
      throw JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'EINVAL: INVALID_CARD_STATE: Unknown BoardCardState "$rawToState".',
        data: const <String, dynamic>{
          'code': 'EINVAL',
          'reason': 'INVALID_CARD_STATE',
        },
      );
    }

    final rawActorType = _parseOptionalNonEmptyString(params, 'actorType');
    final BoardActorType actorType;
    if (rawActorType == null || rawActorType.toLowerCase() == 'human') {
      actorType = BoardActorType.human;
    } else if (rawActorType.toLowerCase() == 'bot') {
      actorType = BoardActorType.bot;
    } else if (rawActorType.toLowerCase() == 'system') {
      actorType = BoardActorType.system;
    } else {
      throw JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: unsupported actorType "$rawActorType". Expected "human", "bot", or "system".',
      );
    }

    final actorPersonaId =
        _parseOptionalNonEmptyString(params, 'actorPersonaId');
    final comment = _parseOptionalString(params, 'comment');

    final res = await coordinator.transitionCard(
      cardId: cardId,
      toState: toState,
      actorType: actorType,
      actorPersonaId: actorPersonaId,
      comment: comment,
    );
    if (!res.ok) {
      _throwMappedSyscallError(res.error!);
    }

    final outcome = res.value!;
    if (!coordinator.isBotMode &&
        outcome.card.assigneePersonaId == null &&
        (outcome.toState == BoardCardState.ready ||
            (outcome.fromState == BoardCardState.paused &&
                outcome.toState == BoardCardState.inProgress))) {
      coordinator.enqueueAutoDispatch(outcome.card.cardId);
    }

    return <String, dynamic>{
      'card': outcome.card.toJson(),
      'fromState': outcome.fromState.wireValue,
      'toState': outcome.toState.wireValue,
      'wasRework': outcome.wasRework,
      'wasEscalatedToNeedsInput': outcome.wasEscalatedToNeedsInput,
      if (outcome.escalationReason != null)
        'escalationReason': outcome.escalationReason,
    };
  }

  /// Answers a `needs_input` card prompt and resumes the underlying session across daemon restarts ([D-912] §4.2).
  Future<Map<String, dynamic>> _onBoardAnswerInput(
    Map<String, dynamic> params,
  ) async {
    final resolved = await _resolveAndRestoreBoardCoordinator(params);
    final coordinator = resolved.coordinator;

    final cardId = _parseOptionalNonEmptyString(params, 'cardId') ??
        _parseOptionalNonEmptyString(params, 'taskId');
    if (cardId == null) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: cardId must be a non-empty string.',
      );
    }
    final answerText = _parseOptionalString(params, 'answerText') ?? '';
    final selectedOption =
        _parseOptionalNonEmptyString(params, 'selectedOption');
    final updatedBudget = _parseOptionalCardBudget(params['updatedBudget']);
    final rawWait = params['wait'];
    if (rawWait != null && rawWait is! bool) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: wait must be a boolean.',
      );
    }
    final wait = (rawWait as bool?) ?? false;

    final res = await coordinator.answerCardInput(
      cardId: cardId,
      answerText: answerText,
      selectedOption: selectedOption,
      updatedBudget: updatedBudget,
      wait: wait,
    );
    if (!res.ok) {
      _throwMappedSyscallError(res.error!);
    }

    return <String, dynamic>{
      'card': res.value!.toJson(),
      'resumed': true,
      'waited': wait,
    };
  }

  Map<String, dynamic> _buildBoardStatusSummary({
    BoardCoordinator? coordinator,
  }) {
    if (coordinator != null) {
      return coordinator.statusSummary();
    }
    var activeRuns = 0;
    var queuedEvents = 0;
    var allIdle = true;
    for (final coord in boardRegistry.allCoordinators) {
      activeRuns += coord.activeCardRunCount;
      queuedEvents += coord.queuedCardEventCount;
      if (!coord.isIdle) {
        allIdle = false;
      }
    }
    return <String, dynamic>{
      'activeCardRuns': activeRuns,
      'queuedCardEvents': queuedEvents,
      'isIdle': allIdle && activeRuns == 0 && queuedEvents == 0,
    };
  }

  Future<String?> _resolveOptionalAgentHomeDir(
    Map<String, dynamic> params,
  ) async {
    final rawHome = params['agentHomeDir'];
    if (rawHome != null) {
      if (rawHome is! String) {
        throw const JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: agentHomeDir must be a string.',
        );
      }
      if (rawHome.trim().isNotEmpty) {
        final norm = p.normalize(p.absolute(rawHome.trim()));
        _knownAgentHomeDirs.add(norm);
        return norm;
      }
    }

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
      final home = session.bootstrap.executionRoots.agentHomeDir;
      if (home != null && home.trim().isNotEmpty) {
        final norm = p.normalize(p.absolute(home.trim()));
        _knownAgentHomeDirs.add(norm);
        return norm;
      }
    }

    if (config.defaultAgentHomeDir != null &&
        config.defaultAgentHomeDir!.trim().isNotEmpty) {
      final norm = p.normalize(p.absolute(config.defaultAgentHomeDir!.trim()));
      _knownAgentHomeDirs.add(norm);
      return norm;
    }
    return null;
  }

  Future<String> _resolveRequiredAgentHomeDir(
    Map<String, dynamic> params, {
    required String missingReason,
  }) async {
    final home = await _resolveOptionalAgentHomeDir(params);
    if (home == null || home.trim().isEmpty) {
      throw JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'EINVAL: $missingReason: agentHomeDir or Bot sessionId is required.',
        data: <String, dynamic>{
          'code': 'EINVAL',
          'reason': missingReason,
        },
      );
    }
    return home;
  }

  Future<({BoardCoordinator coordinator, String? cwd})>
      _resolveAndRestoreBoardCoordinator(Map<String, dynamic> params) async {
    String? homeDir = await _resolveOptionalAgentHomeDir(params);
    String? cwd = _parseOptionalNonEmptyString(params, 'cwd');

    if (cwd == null) {
      final rawSid = _parseOptionalNonEmptyString(params, 'sessionId');
      if (rawSid != null) {
        final session = await _requireOrReloadSession(
          <String, dynamic>{'sessionId': rawSid},
        );
        homeDir ??= session.bootstrap.executionRoots.agentHomeDir;
        cwd = session.bootstrap.executionRoots.targetWorkspaceDir;
      }
    }

    final effectiveTarget = cwd ?? homeDir;
    if (effectiveTarget == null || effectiveTarget.trim().isEmpty) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: sessionId, agentHomeDir, or cwd is required to resolve the Kanban board.',
      );
    }

    final coordinator = _getOrCreateBoardCoordinator(
      agentHomeDir: homeDir,
      targetWorkspaceDir: effectiveTarget,
    );
    if (!coordinator.isRestored) {
      await coordinator.restoreAndReconcile();
    }
    return (coordinator: coordinator, cwd: cwd);
  }

  ModelPolicy _resolvePolicyForBoardScope({
    required String? agentHomeDir,
    required String cwd,
  }) {
    if (config.modelPolicy != null) {
      return config.modelPolicy!;
    }
    final loadResult = ModelsConfigLoader(
      sessionCwd: cwd,
      agentHomeDir: agentHomeDir,
    ).load();
    providerQueue.applyModelsConfig(loadResult.config);
    return ModelPolicy(
      config: loadResult.config,
      envLoader: LlmEnvLoader(
        sessionCwd: cwd,
        agentHomeDir: agentHomeDir,
      ),
      explicitOpenAiCompatBaseUrl: config.openAiCompatBaseUrl,
    );
  }

  static String? _parseOptionalNonEmptyString(
    Map<String, dynamic> params,
    String key,
  ) {
    final raw = params[key];
    if (raw == null) {
      return null;
    }
    if (raw is! String) {
      throw JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: $key must be a string.',
      );
    }
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static String? _parseOptionalString(
    Map<String, dynamic> params,
    String key,
  ) {
    final raw = params[key];
    if (raw == null) {
      return null;
    }
    if (raw is! String) {
      throw JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: $key must be a string.',
      );
    }
    return raw;
  }

  static CardBudget? _parseOptionalCardBudget(Object? raw) {
    if (raw == null) {
      return null;
    }
    if (raw is! Map) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: budget must be an object.',
      );
    }
    int? parseOptInt(String field) {
      final v = raw[field];
      if (v == null) {
        return null;
      }
      if (v is! int) {
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: budget.$field must be an integer.',
        );
      }
      return v;
    }

    return CardBudget(
      maxTotalTokens: parseOptInt('maxTotalTokens'),
      maxUncachedPromptTokens: parseOptInt('maxUncachedPromptTokens'),
      maxCostMicroUsd: parseOptInt('maxCostMicroUsd'),
    );
  }

  static String _inferMainRepoRoot(String workspacePath) {
    final normalized = p.normalize(p.absolute(workspacePath));
    final marker = '${p.separator}.agent_os${p.separator}ws${p.separator}';
    final idx = Platform.isWindows
        ? normalized.toLowerCase().indexOf(marker.toLowerCase())
        : normalized.indexOf(marker);
    if (idx > 0) {
      return p.normalize(normalized.substring(0, idx));
    }
    return normalized;
  }

  static bool _pathsEqual(String a, String b) {
    final normA = p.normalize(p.absolute(a));
    final normB = p.normalize(p.absolute(b));
    return Platform.isWindows
        ? normA.toLowerCase() == normB.toLowerCase()
        : normA == normB;
  }

  static String _extractPersonaRoleSummary(
    String personaDir,
    String personaId,
  ) {
    final agentsFile = File(p.join(personaDir, 'AGENTS.md'));
    if (agentsFile.existsSync()) {
      try {
        for (final line
            in const LineSplitter().convert(agentsFile.readAsStringSync())) {
          final trimmed = line.trim();
          if (trimmed.isEmpty ||
              trimmed.startsWith('#') ||
              trimmed.startsWith('---')) {
            continue;
          }
          return trimmed.length > 160 ? trimmed.substring(0, 160) : trimmed;
        }
      } on Object {
        // Ignore unreadable AGENTS.md during listing.
      }
    }
    return personaId == 'default' ? 'Root coordinator bot' : '';
  }

  static Future<Map<String, dynamic>> _inspectPersonaFile({
    required HostFsDriver fsDriver,
    required String homeDir,
    required String hostPath,
    required SecretRedactor redactor,
  }) async {
    final file = File(hostPath);
    if (!file.existsSync()) {
      return <String, dynamic>{
        'exists': false,
        'path': hostPath,
        'charCount': 0,
        'sha256': null,
        'content': '',
      };
    }
    String raw = '';
    try {
      raw = await file.readAsString();
    } on Object {
      raw = '';
    }
    String? digest;
    try {
      final relPosix = p.relative(hostPath, from: homeDir).replaceAll('\\', '/');
      if (!relPosix.startsWith('..')) {
        final readRes = await fsDriver.readLines(
          path: '/workspace/$relPosix',
          startLine: 1,
          endLine: 1,
        );
        if (readRes.ok && readRes.value != null) {
          digest = readRes.value!['sha256'] as String?;
        }
      }
    } on Object {
      digest = null;
    }
    final redacted = redactor.redactString(raw);
    return <String, dynamic>{
      'exists': true,
      'path': hostPath,
      'charCount': redacted.length,
      'sha256': digest,
      'content': redacted,
    };
  }

  static List<Map<String, dynamic>> _inspectSkillsDirectory(
    String skillsDirPath, {
    required SkillScope scope,
    required SecretRedactor redactor,
  }) {
    const loader = SkillDirectoryLoader();
    final registry = loader.loadFromScopedRoots(
      <ScopedSkillRoot>[
        ScopedSkillRoot(rootPath: skillsDirPath, scope: scope),
      ],
      captureSnapshot: true,
    );
    final out = <Map<String, dynamic>>[];
    for (final manifest in registry.allSkills) {
      var bodyMarkdown = '';
      try {
        final raw = File(manifest.hostFilePath).readAsStringSync();
        final parsed = SkillFrontmatterCodec.parse(raw);
        bodyMarkdown = parsed.ok ? parsed.document!.bodyMarkdown : raw;
      } on Object {
        bodyMarkdown = '';
      }
      final resourceFiles = <String>[];
      final skillDir = Directory(manifest.hostDirectoryPath);
      if (skillDir.existsSync()) {
        try {
          for (final entity
              in skillDir.listSync(recursive: true, followLinks: false)) {
            if (entity is! File) {
              continue;
            }
            final rel = p
                .relative(entity.path, from: skillDir.path)
                .replaceAll('\\', '/');
            if (rel != 'SKILL.md') {
              resourceFiles.add(rel);
            }
          }
          resourceFiles.sort();
        } on Object {
          // Best-effort resource listing.
        }
      }
      out.add(<String, dynamic>{
        'name': manifest.name,
        'description': redactor.redactString(manifest.description),
        'maturity': manifest.maturity.wireValue,
        'scope': manifest.scope.wireValue,
        'version': manifest.version,
        'requiredCapabilities': manifest.requiredCapabilities
            .map((c) => c.name)
            .toList(growable: false),
        'stats': manifest.stats.toJson(),
        'bodyMarkdown': redactor.redactString(bodyMarkdown),
        'resourceFiles': resourceFiles,
      });
    }
    return out;
  }

  static List<Map<String, dynamic>> _loadProposalJsonMaps(
    String homeDir, {
    String? personaFilter,
    SecretRedactor? redactor,
  }) {
    final proposalsDir = Directory(p.join(homeDir, 'board', 'proposals'));
    if (!proposalsDir.existsSync()) {
      return const <Map<String, dynamic>>[];
    }
    final files = <File>[];
    try {
      for (final entity in proposalsDir.listSync(followLinks: false)) {
        if (entity is! File) {
          continue;
        }
        final base = p.basename(entity.path);
        if (!base.startsWith('shared_skill_') || !base.endsWith('.json')) {
          continue;
        }
        if (personaFilter != null) {
          final prefix = 'shared_skill_${personaFilter.toLowerCase()}_';
          if (!base.toLowerCase().startsWith(prefix)) {
            continue;
          }
        }
        files.add(entity);
      }
    } on FileSystemException {
      return const <Map<String, dynamic>>[];
    }
    files.sort((a, b) => a.path.compareTo(b.path));

    final result = <Map<String, dynamic>>[];
    for (final file in files) {
      try {
        final decoded = jsonDecode(file.readAsStringSync());
        if (decoded is Map) {
          final map = Map<String, dynamic>.from(decoded);
          map.putIfAbsent('fileName', () => p.basename(file.path));
          result.add(
            redactor != null
                ? Map<String, dynamic>.from(redactor.redactJson(map) as Map)
                : map,
          );
        }
      } on Object {
        // Ignore malformed proposal files without crashing inspection.
      }
    }
    return result;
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
    final rawModelOverride = params['modelOverride'];
    final rawEffortOverride = params['reasoningEffortOverride'];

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

    String? modelOverride;
    if (rawModelOverride != null) {
      if (rawModelOverride is! String || rawModelOverride.trim().isEmpty) {
        throw const JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: modelOverride must be a non-empty string.',
        );
      }
      final check = ModelIdentifier.parse(rawModelOverride.trim());
      if (!check.ok) {
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          check.error!.message,
          data: check.error!.toJson(),
        );
      }
      modelOverride = check.value!.canonicalId;
    }

    String? reasoningEffortOverride;
    var hasReasoningEffortOverride = false;
    if (rawEffortOverride != null) {
      if (rawEffortOverride is! String || rawEffortOverride.trim().isEmpty) {
        throw const JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: reasoningEffortOverride must be a non-empty string.',
        );
      }
      final check = ReasoningEffort.parseOptional(
        rawEffortOverride,
        fieldName: 'reasoningEffortOverride',
      );
      if (!check.ok) {
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          check.error!.message,
          data: check.error!.toJson(),
        );
      }
      hasReasoningEffortOverride = true;
      reasoningEffortOverride = check.value!.isExplicitDefault
          ? ReasoningEffort.defaultToken
          : check.value!.effort?.wireValue;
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
      modelOverride: modelOverride,
      reasoningEffortOverride: reasoningEffortOverride,
      hasReasoningEffortOverride: hasReasoningEffortOverride,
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

  void mergeModelOptions(List<AcpModelOption> options) {
    for (final opt in options) {
      if (!_modelOptions.any((existing) => existing.value == opt.value)) {
        _modelOptions.add(opt);
      }
    }
  }

  List<Map<String, dynamic>> buildConfigOptions() {
    final current = bootstrap.modelResolver.effectiveModelString();
    ensureModelInOptions(current);
    final effortResolver = bootstrap.reasoningEffortResolver;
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
      <String, dynamic>{
        'id': 'reasoning_effort',
        'name': 'Reasoning Effort',
        'description':
            'Reasoning intensity for subsequent turns (auto-shifted to nearest supported level per model)',
        'category': 'thought_level',
        'type': 'select',
        'currentValue': effortResolver.sessionSelectedWireValue,
        'options': <Map<String, dynamic>>[
          <String, dynamic>{
            'value': ReasoningEffort.defaultToken,
            'name': effortResolver.defaultOptionLabel,
          },
          const <String, dynamic>{
            'value': 'off',
            'name': 'Off (Disable Thinking)',
          },
          const <String, dynamic>{'value': 'minimal', 'name': 'Minimal'},
          const <String, dynamic>{'value': 'low', 'name': 'Low'},
          const <String, dynamic>{'value': 'medium', 'name': 'Medium'},
          const <String, dynamic>{'value': 'high', 'name': 'High'},
          const <String, dynamic>{
            'value': 'xhigh',
            'name': 'Extra High (xhigh)',
          },
          const <String, dynamic>{'value': 'max', 'name': 'Max'},
        ],
      },
    ];
  }
}
