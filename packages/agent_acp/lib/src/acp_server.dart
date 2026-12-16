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
import 'server/acp_rpc_params.dart';
import 'server/board_rpc_handlers.dart';
import 'server/chat_rpc_handlers.dart';
import 'server/context_growth_rpc_handlers.dart';
import 'server/session_rpc_handlers.dart';
import 'server/shared_board_rpc_handlers.dart';
import 'server/vcs_stack_rpc_handlers.dart';
import 'server/workspace_rpc_handlers.dart';

export 'server/acp_rpc_params.dart'
    show
        AcpBootstrapFactory,
        AcpModelOption,
        AcpRpcParams,
        AcpServerConfig,
        throwSyscallRpcError;

/// ACP v1 JSON-RPC 2.0 `stdio` server hosting `KernelBootstrap` sessions
/// and delegating RPC domains to `server/*` handlers ([D-018]..[D-020], [D-801]..[D-818], [D-1311]).
class AcpServer implements AcpServerHost {
  AcpServer({
    required JsonRpcPeer peer,
    this.config = const AcpServerConfig(),
  }) : _peer = peer {
    _chatMaxStepsPerTurn = config.maxStepsPerTurn.clamp(
      LeadAgent.minAllowedStepsPerTurn,
      LeadAgent.maxAllowedStepsPerTurn,
    );
    _kanbanMaxStepsPerTurn = (config.kanbanMaxStepsPerTurn ??
            max(LeadAgent.defaultKanbanMaxStepsPerTurn, _chatMaxStepsPerTurn))
        .clamp(
      LeadAgent.minAllowedStepsPerTurn,
      LeadAgent.maxAllowedStepsPerTurn,
    );
    if (config.modelCatalogService != null) {
      modelCatalogService = config.modelCatalogService!;
      _ownsModelCatalogService = false;
    } else {
      modelCatalogService = ModelCatalogService(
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
      onGrowthEvent: emitGrowthEventNotification,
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
      turnExecutionLimitsProvider: (session, {bool hasBoundTask = false}) {
        final steps = effectiveMaxStepsForSession(
          session,
          hasBoundTask: hasBoundTask,
        );
        return (
          effectiveMaxSteps: steps,
          minSyscallsPerTurn: config.maxSyscallsPerTurn,
        );
      },
      jjExecutable: config.jjExecutable,
    );

    boardRegistry = config.boardCoordinatorRegistry ??
        BoardCoordinatorRegistry(
          repoLockRegistry: repoLockRegistry,
          jjExecutable: config.jjExecutable,
          clock: config.clock,
        );

    sharedBoardRegistry = SharedBoardCoordinatorRegistry(
      clock: config.clock,
    );

    personaInspectionService = const PersonaInspectionService();
    personaManagementService = PersonaManagementService(
      repoLockRegistry: repoLockRegistry,
      actorSessionManager: actorManager,
      boardCoordinatorProvider: (homeDir) => boardRegistry.getExisting(
        agentHomeDir: homeDir,
        targetWorkspaceDir: _activeWorkspaceCwd ?? homeDir,
      ),
      clock: config.clock,
      onEvent: emitPersonaEventNotification,
    );
    groupChatOrchestrator = GroupChatOrchestrator(
      sessionManager: actorManager,
      clock: config.clock,
      onEvent: _emitGroupChatEventNotification,
    );
    taskDecompositionService = TaskDecompositionService(
      bootstrapFactory: config.bootstrapFactory,
      customizeConfig: _customizeDecompositionBootstrapConfig,
      personaInspectionService: personaInspectionService,
      providerExecutionQueue: providerQueue,
      repoLockRegistry: repoLockRegistry,
      jjExecutable: config.jjExecutable,
      clock: config.clock,
    );
    taskBoundTurnRunner = TaskBoundTurnRunner(
      actorManager: actorManager,
      clock: config.clock,
    );
    processSignalDispatcher = ProcessSignalDispatcher(
      actorManager: actorManager,
    );

    _sessionHandlers = SessionRpcHandlers(this);
    _vcsStackHandlers = VcsStackRpcHandlers(this);
    _contextGrowthHandlers = ContextGrowthRpcHandlers(this);
    _boardHandlers = BoardRpcHandlers(this);
    _workspaceHandlers = WorkspaceRpcHandlers(this);
    _sharedBoardHandlers = SharedBoardRpcHandlers(this);
    _chatHandlers = ChatRpcHandlers(this);

    if (config.defaultAgentHomeDir != null &&
        config.defaultAgentHomeDir!.trim().isNotEmpty) {
      final normHome =
          p.normalize(p.absolute(config.defaultAgentHomeDir!.trim()));
      knownAgentHomeDirs.add(normHome);
      _activeAgentHomeDir = normHome;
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

  @override
  final AcpServerConfig config;

  @override
  late final ModelCatalogService modelCatalogService;
  late final bool _ownsModelCatalogService;

  /// Daemon-wide single [ProviderExecutionQueue] shared across all sessions & workers (`TA-01`).
  @override
  late final ProviderExecutionQueue providerQueue;

  /// Daemon-wide single [JjRepositoryLockRegistry] shared across all sessions & workers ([D-813]).
  @override
  late final JjRepositoryLockRegistry repoLockRegistry;

  /// Daemon-wide persistent [BackgroundJobScheduler] independent of parent turns ([D-808]).
  @override
  late final BackgroundJobScheduler jobScheduler;

  /// Daemon-wide [ActorSessionManager] managing concurrent `SessionKey` sessions ([D-815]).
  @override
  late final ActorSessionManager actorManager;

  /// Daemon-wide [BoardCoordinatorRegistry] sharing persistent Kanban boards across sessions ([D-905]).
  @override
  late final BoardCoordinatorRegistry boardRegistry;

  /// Daemon-wide [SharedBoardCoordinatorRegistry] sharing collaborative Markdown boards ([D-1404]).
  @override
  late final SharedBoardCoordinatorRegistry sharedBoardRegistry;

  @override
  late final PersonaInspectionService personaInspectionService;

  @override
  late final PersonaManagementService personaManagementService;

  @override
  late final GroupChatOrchestrator groupChatOrchestrator;

  @override
  late final TaskDecompositionService taskDecompositionService;

  @override
  late final TaskBoundTurnRunner taskBoundTurnRunner;

  @override
  late final ProcessSignalDispatcher processSignalDispatcher;

  late final SessionRpcHandlers _sessionHandlers;
  late final VcsStackRpcHandlers _vcsStackHandlers;
  late final ContextGrowthRpcHandlers _contextGrowthHandlers;
  late final BoardRpcHandlers _boardHandlers;
  late final WorkspaceRpcHandlers _workspaceHandlers;
  late final SharedBoardRpcHandlers _sharedBoardHandlers;
  late final ChatRpcHandlers _chatHandlers;

  late int _chatMaxStepsPerTurn;
  late int _kanbanMaxStepsPerTurn;

  String? _activeWorkspaceCwd;
  String? _activeAgentHomeDir;
  bool _hasDetachedBotHome = false;

  final Map<String, AcpSessionEntry> _sessions = <String, AcpSessionEntry>{};
  final Map<String, AcpEventBinding> _pendingBindingsBySessionId =
      <String, AcpEventBinding>{};
  final Map<String, AcpEventBinding> _materializedBindingsBySessionId =
      <String, AcpEventBinding>{};
  final Map<BoardCoordinator, StreamSubscription<BoardEvent>> _boardEventSubs =
      <BoardCoordinator, StreamSubscription<BoardEvent>>{};

  @override
  final Set<String> knownAgentHomeDirs = <String>{};

  bool _disposed = false;

  @override
  int get acpProtocolVersion => protocolVersion;

  @override
  bool get isDisposed => _disposed;

  @override
  String? get activeWorkspaceCwd => _activeWorkspaceCwd;

  @override
  String? get activeAgentHomeDir => _activeAgentHomeDir;

  /// Current dynamic ReAct step limit for chat sessions ([D-1505]).
  int get chatMaxStepsPerTurn => _chatMaxStepsPerTurn;

  /// Current dynamic ReAct step limit for Kanban task/review sessions ([D-1505]).
  int get kanbanMaxStepsPerTurn => _kanbanMaxStepsPerTurn;

  /// Resolves the effective ReAct step limit for [session] ([D-1505]).
  int effectiveMaxStepsForSession(
    ManagedActorSession session, {
    bool hasBoundTask = false,
  }) {
    if (hasBoundTask || session.isCardBoundSession) {
      return _kanbanMaxStepsPerTurn;
    }
    return _chatMaxStepsPerTurn;
  }

  /// Computes the minimum per-turn syscall quota for [effectiveSteps] ([D-1505]).
  int computeSyscallLimitForSteps(int effectiveSteps) {
    final floorLimit = config.maxSyscallsPerTurn ?? 256;
    return max(floorLimit, effectiveSteps * 8);
  }

  @override
  String? resolveActiveWorkspaceCwd(Map<String, dynamic> params) {
    final reader = AcpRpcParams(params);
    final explicitCwd = reader.optionalNonEmptyString('cwd');
    if (explicitCwd != null) {
      return p.normalize(p.absolute(explicitCwd));
    }
    final rawSid = reader.optionalNonEmptyString('sessionId');
    if (rawSid != null) {
      final session = _sessions[rawSid];
      if (session != null) {
        return session.bootstrap.executionRoots.targetWorkspaceDir;
      }
      final active = actorManager.getActiveById(rawSid);
      if (active != null) {
        return active.bootstrap.executionRoots.targetWorkspaceDir;
      }
    }
    return _activeWorkspaceCwd;
  }

  @override
  Map<String, dynamic> getRuntimeSettingsJson() {
    return <String, dynamic>{
      'chatMaxStepsPerTurn': _chatMaxStepsPerTurn,
      'kanbanMaxStepsPerTurn': _kanbanMaxStepsPerTurn,
      'minAllowedStepsPerTurn': LeadAgent.minAllowedStepsPerTurn,
      'maxAllowedStepsPerTurn': LeadAgent.maxAllowedStepsPerTurn,
      'explicitMaxSyscallsPerTurn': config.maxSyscallsPerTurn,
      'cliExplicitModel': config.startupModel,
      'startupFallbackModel': config.startupFallbackModel,
      'defaultModelId': ModelResolver.stage1DefaultModelId,
    };
  }

  @override
  Map<String, dynamic> updateRuntimeSettings({
    int? chatMaxStepsPerTurn,
    int? kanbanMaxStepsPerTurn,
  }) {
    const invalidStepsData = <String, dynamic>{
      'code': 'EINVAL',
      'reason': 'INVALID_MAX_STEPS',
    };
    if (chatMaxStepsPerTurn == null && kanbanMaxStepsPerTurn == null) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'EINVAL: INVALID_MAX_STEPS: At least one of chatMaxStepsPerTurn or kanbanMaxStepsPerTurn must be specified.',
        data: invalidStepsData,
      );
    }
    if (chatMaxStepsPerTurn != null &&
        (chatMaxStepsPerTurn < LeadAgent.minAllowedStepsPerTurn ||
            chatMaxStepsPerTurn > LeadAgent.maxAllowedStepsPerTurn)) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'EINVAL: INVALID_MAX_STEPS: chatMaxStepsPerTurn must be an integer between ${LeadAgent.minAllowedStepsPerTurn} and ${LeadAgent.maxAllowedStepsPerTurn}.',
        data: invalidStepsData,
      );
    }
    if (kanbanMaxStepsPerTurn != null &&
        (kanbanMaxStepsPerTurn < LeadAgent.minAllowedStepsPerTurn ||
            kanbanMaxStepsPerTurn > LeadAgent.maxAllowedStepsPerTurn)) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'EINVAL: INVALID_MAX_STEPS: kanbanMaxStepsPerTurn must be an integer between ${LeadAgent.minAllowedStepsPerTurn} and ${LeadAgent.maxAllowedStepsPerTurn}.',
        data: invalidStepsData,
      );
    }
    if (chatMaxStepsPerTurn != null) {
      _chatMaxStepsPerTurn = chatMaxStepsPerTurn;
    }
    if (kanbanMaxStepsPerTurn != null) {
      _kanbanMaxStepsPerTurn = kanbanMaxStepsPerTurn;
    }
    for (final managed in actorManager.activeSessions) {
      actorManager.syncTurnExecutionLimitsForSession(managed);
    }
    return getRuntimeSettingsJson();
  }

  @override
  void recordActiveWorkspaceFromSession({
    required String cwd,
    String? agentHomeDir,
  }) {
    final normCwd = p.normalize(p.absolute(cwd.trim()));
    _activeWorkspaceCwd ??= normCwd;
    if (!_hasDetachedBotHome &&
        _activeAgentHomeDir == null &&
        agentHomeDir != null &&
        agentHomeDir.trim().isNotEmpty) {
      final normHome = p.normalize(p.absolute(agentHomeDir.trim()));
      _activeAgentHomeDir = normHome;
      knownAgentHomeDirs.add(normHome);
    }
  }

  @override
  void setActiveWorkspaceScope({
    required String cwd,
    String? agentHomeDir,
    bool detachBotHome = false,
  }) {
    _activeWorkspaceCwd = p.normalize(p.absolute(cwd.trim()));
    if (detachBotHome || agentHomeDir == null || agentHomeDir.trim().isEmpty) {
      _activeAgentHomeDir = null;
      _hasDetachedBotHome = detachBotHome;
    } else {
      final normHome = p.normalize(p.absolute(agentHomeDir.trim()));
      _activeAgentHomeDir = normHome;
      _hasDetachedBotHome = false;
      knownAgentHomeDirs.add(normHome);
    }
  }

  @override
  Future<void> removeSessionEntry(String sessionId) async {
    final removed = _sessions.remove(sessionId);
    if (removed != null) {
      await removed.eventSubscription.cancel();
    }
  }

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
    await groupChatOrchestrator.dispose();
    await personaManagementService.dispose();
    await sharedBoardRegistry.disposeAll();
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
      modelCatalogService.close();
    }
  }

  void _emitBoardEventNotification(BoardEvent event) {
    if (_disposed) {
      return;
    }
    final payload = event.toJson();
    final effectiveState = event.toState ?? event.card?.state;
    if (!payload.containsKey('state') && effectiveState != null) {
      payload['state'] = effectiveState.wireValue;
    }
    if (!payload.containsKey('message')) {
      final detailMsg = event.details['message'];
      if (detailMsg is String && detailMsg.isNotEmpty) {
        payload['message'] = detailMsg;
      } else if (event.card != null && event.card!.discussionLog.isNotEmpty) {
        payload['message'] = event.card!.discussionLog.last.message;
      }
    }
    _peer.sendNotification('_fm_agent_os/board_event', payload);
  }

  @override
  void emitTeamEventNotification(TeamEvent event) {
    if (_disposed) {
      return;
    }
    _peer.sendNotification('_fm_agent_os/team_event', event.toJson());
  }

  @override
  void emitGrowthEventNotification(GrowthEvent event) {
    if (_disposed) {
      return;
    }
    _peer.sendNotification('_fm_agent_os/growth_event', event.toJson());
  }

  @override
  void emitWorkspaceEventNotification(Map<String, dynamic> payload) {
    if (_disposed) {
      return;
    }
    _peer.sendNotification('_fm_agent_os/workspace_event', payload);
  }

  @override
  void emitSharedBoardEventNotification(SharedBoardEvent event) {
    if (_disposed) {
      return;
    }
    _peer.sendNotification('_fm_agent_os/shared_board_event', event.toJson());
  }

  @override
  void emitPersonaEventNotification(PersonaEvent event) {
    if (_disposed) {
      return;
    }
    _peer.sendNotification('_fm_agent_os/persona_event', event.toJson());
  }

  @override
  void emitChatEventNotification(Map<String, dynamic> payload) {
    if (_disposed) {
      return;
    }
    _peer.sendNotification('_fm_agent_os/chat_event', payload);
  }

  void _emitGroupChatEventNotification(GroupChatEvent event) {
    emitChatEventNotification(event.toJson());
  }

  void _emitChatTaskNotification(ChatTimelineEntry entry) {
    emitChatEventNotification(<String, dynamic>{
      'eventKind': 'task_notification',
      'streamContextId': entry.streamContextId,
      'personaId': entry.personaId,
      'entry': entry.toJson(),
      'timestampUtc': entry.timestampUtc,
    });
  }

  @override
  SharedBoardCoordinator getOrCreateSharedBoardCoordinator(
    String agentHomeDir,
  ) {
    final normHome = p.normalize(p.absolute(agentHomeDir.trim()));
    knownAgentHomeDirs.add(normHome);
    return sharedBoardRegistry.getOrCreate(
      agentHomeDir: normHome,
      onEvent: emitSharedBoardEventNotification,
    );
  }

  @override
  BoardCoordinator getOrCreateBoardCoordinatorForScope({
    String? agentHomeDir,
    required String targetWorkspaceDir,
  }) =>
      _getOrCreateBoardCoordinator(
        agentHomeDir: agentHomeDir,
        targetWorkspaceDir: targetWorkspaceDir,
      );

  KernelBootstrapConfig _customizeDecompositionBootstrapConfig(
    KernelBootstrapConfig base,
  ) {
    final effectivePolicy = base.modelPolicy ?? resolvePolicyForConfig(base);
    return base.copyWith(
      startupModel: config.startupModel ?? base.startupModel,
      startupFallbackModel:
          config.startupFallbackModel ?? base.startupFallbackModel,
      startupReasoningEffort:
          config.startupReasoningEffort ?? base.startupReasoningEffort,
      localOllamaBaseUrl: config.localOllamaBaseUrl,
      ollamaCloudBaseUrl: config.ollamaCloudBaseUrl,
      openRouterBaseUrl: config.openRouterBaseUrl,
      openAiBaseUrl: config.openAiBaseUrl,
      geminiBaseUrl: config.geminiBaseUrl,
      nousPortalBaseUrl: config.nousPortalBaseUrl,
      openAiCompatBaseUrl: config.openAiCompatBaseUrl,
      modelPolicy: effectivePolicy,
      modelCatalogService: base.modelCatalogService ?? modelCatalogService,
      jjExecutable: config.jjExecutable,
      skillsDirs: config.skillsDirs,
      skillsDirEnv: config.skillsDirEnv,
      repoLockRegistry: base.repoLockRegistry ?? repoLockRegistry,
      providerExecutionQueue: base.providerExecutionQueue ?? providerQueue,
      clock: base.clock ?? config.clock,
    );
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
      knownAgentHomeDirs.add(normalizedHome);
    }
    final coordinator = boardRegistry.getOrCreate(
      agentHomeDir: normalizedHome,
      targetWorkspaceDir: effectiveTarget,
      actorSessionManager: actorManager,
      jobScheduler: jobScheduler,
      onTeamEvent: emitTeamEventNotification,
      onChatNotification: _emitChatTaskNotification,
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
            AcpEventBinding.new,
          )
        : AcpEventBinding();
    final effectivePolicy = base.modelPolicy ?? resolvePolicyForConfig(base);
    final coordinator = base.boardCoordinator ??
        _getOrCreateBoardCoordinator(
          agentHomeDir: base.agentHomeDir,
          targetWorkspaceDir: base.workspaceHostRoot,
        );
    return customizeBootstrapConfig(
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
            AcpEventBinding();
    ensureAcpSession(
      managed,
      binding: binding,
      modelPolicy: config.modelPolicy ?? managed.bootstrap.modelPolicy,
    );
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
          personaId:
              roots.isBotMode ? (roots.personaId ?? 'default') : 'mode_a',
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
      'initialize' => _sessionHandlers.onInitialize(params),
      'session/new' => _sessionHandlers.onSessionNew(params),
      'session/set_config_option' => _sessionHandlers.onSetConfigOption(params),
      'session/set_mode' => _sessionHandlers.onSetMode(params),
      'session/prompt' => _sessionHandlers.onSessionPrompt(params),
      '_fm_agent_os/session_resume' => _sessionHandlers.onSessionResume(params),
      '_fm_agent_os/status' => _sessionHandlers.onStatus(params),
      '_fm_agent_os/runtime_settings_get' =>
        _sessionHandlers.onRuntimeSettingsGet(params),
      '_fm_agent_os/runtime_settings_set' =>
        _sessionHandlers.onRuntimeSettingsSet(params),
      '_fm_agent_os/signal' => _sessionHandlers.onSignal(params),
      '_fm_agent_os/processes' => _sessionHandlers.onProcesses(params),
      '_fm_agent_os/tx_rollback' => _vcsStackHandlers.onTxRollback(params),
      '_fm_agent_os/tx_squash' => _vcsStackHandlers.onTxSquash(params),
      '_fm_agent_os/jj_diff' => _vcsStackHandlers.onJjDiff(params),
      '_fm_agent_os/stack_list' => _vcsStackHandlers.onStackList(params),
      '_fm_agent_os/stack_create' => _vcsStackHandlers.onStackCreate(params),
      '_fm_agent_os/stack_update' => _vcsStackHandlers.onStackUpdate(params),
      '_fm_agent_os/stack_edit' => _vcsStackHandlers.onStackEdit(params),
      '_fm_agent_os/stack_sync' => _vcsStackHandlers.onStackSync(params),
      '_fm_agent_os/context_inspect' =>
        _contextGrowthHandlers.onContextInspect(params),
      '_fm_agent_os/context_reload' =>
        _contextGrowthHandlers.onContextReload(params),
      '_fm_agent_os/reflect' => _contextGrowthHandlers.onReflect(params),
      '_fm_agent_os/skills_list' => _contextGrowthHandlers.onSkillsList(params),
      '_fm_agent_os/growth_timeline' =>
        _contextGrowthHandlers.onGrowthTimeline(params),
      '_fm_agent_os/growth_revert' =>
        _contextGrowthHandlers.onGrowthRevert(params),
      '_fm_agent_os/skill_promote_shared' =>
        _contextGrowthHandlers.onSkillPromoteShared(params),
      '_fm_agent_os/persona_list' =>
        _contextGrowthHandlers.onPersonaList(params),
      '_fm_agent_os/persona_inspect' =>
        _contextGrowthHandlers.onPersonaInspect(params),
      '_fm_agent_os/persona_create' =>
        _contextGrowthHandlers.onPersonaCreate(params),
      '_fm_agent_os/persona_update' =>
        _contextGrowthHandlers.onPersonaUpdate(params),
      '_fm_agent_os/persona_delete' =>
        _contextGrowthHandlers.onPersonaDelete(params),
      '_fm_agent_os/growth_status' =>
        _contextGrowthHandlers.onGrowthStatus(params),
      '_fm_agent_os/board_list' => _boardHandlers.onBoardList(params),
      '_fm_agent_os/board_create' => _boardHandlers.onBoardCreate(params),
      '_fm_agent_os/board_update' => _boardHandlers.onBoardUpdate(params),
      '_fm_agent_os/board_reorder' => _boardHandlers.onBoardReorder(params),
      '_fm_agent_os/board_decompose_preview' =>
        _boardHandlers.onBoardDecomposePreview(params),
      '_fm_agent_os/board_batch_create' =>
        _boardHandlers.onBoardBatchCreate(params),
      '_fm_agent_os/board_transition' =>
        _boardHandlers.onBoardTransition(params),
      '_fm_agent_os/board_answer_input' =>
        _boardHandlers.onBoardAnswerInput(params),
      '_fm_agent_os/board_run_review' =>
        _boardHandlers.onBoardRunReview(params),
      '_fm_agent_os/board_retry_integrate' =>
        _boardHandlers.onBoardRetryIntegrate(params),
      '_fm_agent_os/board_archive' =>
        _boardHandlers.onBoardArchive(params),
      '_fm_agent_os/board_delete' =>
        _boardHandlers.onBoardDelete(params),
      '_fm_agent_os/board_batch_delete' =>
        _boardHandlers.onBoardBatchDelete(params),
      '_fm_agent_os/board_plan_squash' =>
        _boardHandlers.onBoardPlanSquash(params),
      '_fm_agent_os/workspace_browse' =>
        _workspaceHandlers.onWorkspaceBrowse(params),
      '_fm_agent_os/workspace_switch' =>
        _workspaceHandlers.onWorkspaceSwitch(params),
      '_fm_agent_os/shared_board_list' =>
        _sharedBoardHandlers.onSharedBoardList(params),
      '_fm_agent_os/shared_board_get' =>
        _sharedBoardHandlers.onSharedBoardGet(params),
      '_fm_agent_os/shared_board_save' =>
        _sharedBoardHandlers.onSharedBoardSave(params),
      '_fm_agent_os/shared_board_set_active' =>
        _sharedBoardHandlers.onSharedBoardSetActive(params),
      '_fm_agent_os/shared_board_delete' =>
        _sharedBoardHandlers.onSharedBoardDelete(params),
      '_fm_agent_os/chat_history' => _chatHandlers.onChatHistory(params),
      '_fm_agent_os/group_chat_send' => _chatHandlers.onGroupChatSend(params),
      '_fm_agent_os/group_chat_cancel' =>
        _chatHandlers.onGroupChatCancel(params),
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
          session?.bootstrap.processRunner
              .cancelActiveTurn('ACP session/cancel');
        }
        return;
      default:
        // Unknown notifications (including `_` extensions) are ignored per JSON-RPC 2.0 & ACP.
        return;
    }
  }

  @override
  Future<SyscallResult<OpenActorSessionResult>> openOrRestoreWithAcpWiring({
    required String cwd,
    String? agentHomeDir,
    String? personaId,
    String? contextId,
    required bool resume,
    required ModelPolicy effectivePolicy,
    required int? effectiveMaxContextTokens,
    required List<McpServerSpec> mergedMcpServers,
    required AcpEventBinding binding,
  }) async {
    try {
      return await actorManager.openOrRestoreSession(
        cwd: cwd,
        agentHomeDir: agentHomeDir,
        personaId: personaId,
        contextId: contextId,
        resume: resume,
        modeId: 'default',
        customizeConfig: (base) => customizeBootstrapConfig(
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

  @override
  KernelBootstrapConfig customizeBootstrapConfig({
    required KernelBootstrapConfig base,
    required ModelPolicy effectivePolicy,
    required int? effectiveMaxContextTokens,
    required List<McpServerSpec> mergedMcpServers,
    required AcpEventBinding binding,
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
    final hasObserverHook =
        base.hooks.any((h) => h is _DeferredAcpObserverHook);
    final observerHook =
        _DeferredAcpObserverHook(() => effectiveBinding.mapper);
    final mergedHooks = hasObserverHook
        ? base.hooks
        : <SyscallHook>[...base.hooks, observerHook];

    final isCardWorkspace = base.jjWorkspaceName != null &&
        base.jjWorkspaceName!.startsWith('ws-card-');
    final initialMaxSteps =
        isCardWorkspace ? _kanbanMaxStepsPerTurn : _chatMaxStepsPerTurn;
    final effectiveMaxSyscalls = computeSyscallLimitForSteps(initialMaxSteps);
    final leadQuota = ResourceQuota(
      maxChildProcesses: ResourceQuota.stage2Default.maxChildProcesses,
      maxSyscallCountPerTurn: effectiveMaxSyscalls,
    );
    final resolvedBoard = boardCoordinator ?? base.boardCoordinator;
    final resolvedSharedBoard = base.sharedBoardCoordinator ??
        ((base.agentHomeDir != null && base.agentHomeDir!.trim().isNotEmpty)
            ? getOrCreateSharedBoardCoordinator(base.agentHomeDir!)
            : null);
    final resolvedStackMgr = stackedTaskManager ??
        base.stackedTaskManager ??
        resolvedBoard?.stackedTaskManager;

    return base.copyWith(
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
      modelCatalogService: base.modelCatalogService ?? modelCatalogService,
      execPolicy: config.execPolicy,
      quota: leadQuota,
      enableStage2Multiprocess: true,
      enableStage3Team: true,
      maxContextTokens: effectiveMaxContextTokens,
      mcpServers: mergedMcpServers,
      stackedTaskManager: resolvedStackMgr,
      boardCoordinator: resolvedBoard,
      sharedBoardCoordinator: resolvedSharedBoard,
      onTeamEvent: resolvedBoard == null
          ? (base.onTeamEvent ?? emitTeamEventNotification)
          : null,
      clearOnTeamEvent: resolvedBoard != null,
      maxStepsPerTurn: initialMaxSteps,
      jjExecutable: config.jjExecutable,
      skillsDirs: config.skillsDirs,
      skillsDirEnv: config.skillsDirEnv,
      repoLockRegistry: base.repoLockRegistry ?? repoLockRegistry,
      providerExecutionQueue: base.providerExecutionQueue ?? providerQueue,
      clock: base.clock ?? config.clock,
      onPagingReport: (report, {Pid pid = 1}) {
        if (pid == 1) {
          effectiveBinding.mapper?.recordPagingReport(report);
        }
      },
      onLlmStreamEvent: (sid, turnIndex, event) {
        effectiveBinding.mapper
            ?.onLlmStreamEvent(sid, turnIndex, event, pid: 1);
      },
    );
  }

  @override
  AcpSessionEntry ensureAcpSession(
    ManagedActorSession managed, {
    required AcpEventBinding binding,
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

    // Cancel stale eventSubscription when replacing a re-bootstrapped session entry
    // under the same sessionId (e.g. dynamic workspace_switch rebind; [D-1411]).
    if (existing != null) {
      unawaited(existing.eventSubscription.cancel());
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

    final session = AcpSessionEntry(
      managed: managed,
      mapper: mapper,
      eventSubscription: eventSubscription,
      initialCatalog: initialCatalog,
      modelPolicy: modelPolicy ?? bootstrap.modelPolicy,
    );
    _sessions[managed.sessionId] = session;
    return session;
  }

  @override
  Map<String, dynamic> buildBoardStatusSummary({
    BoardCoordinator? coordinator,
  }) {
    if (coordinator != null) {
      return coordinator.statusSummary();
    }
    var activeRuns = 0;
    var queuedEvents = 0;
    var integratingCards = 0;
    var queuedIntegrations = 0;
    var allIdle = true;
    final activeCardIds = <String>{};
    final activeReviewCardIds = <String>{};
    for (final coord in boardRegistry.allCoordinators) {
      activeRuns += coord.activeCardRunCount;
      queuedEvents += coord.queuedCardEventCount;
      integratingCards += coord.integratingCardCount;
      queuedIntegrations += coord.queuedIntegrationCount;
      activeCardIds.addAll(coord.activeCardIds);
      activeReviewCardIds.addAll(coord.activeReviewCardIds);
      if (!coord.isIdle) {
        allIdle = false;
      }
    }
    return <String, dynamic>{
      'activeCardRuns': activeRuns,
      'queuedCardEvents': queuedEvents,
      'integratingCardCount': integratingCards,
      'queuedIntegrationCount': queuedIntegrations,
      'isIdle': allIdle &&
          activeRuns == 0 &&
          queuedEvents == 0 &&
          integratingCards == 0 &&
          queuedIntegrations == 0,
      'activeCardIds': activeCardIds.toList(growable: false),
      'activeReviewCardIds': activeReviewCardIds.toList(growable: false),
    };
  }

  @override
  Future<String?> resolveOptionalAgentHomeDir(
    Map<String, dynamic> params,
  ) async {
    final reader = AcpRpcParams(params);
    final rawHome = reader.optionalNonEmptyString('agentHomeDir');
    if (rawHome != null) {
      final norm = p.normalize(p.absolute(rawHome));
      knownAgentHomeDirs.add(norm);
      return norm;
    }

    final rawSessionId = reader.optionalString(
      'sessionId',
      trim: true,
      rejectEmpty: true,
    );
    if (rawSessionId != null) {
      final session = await requireOrReloadSession(
        <String, dynamic>{'sessionId': rawSessionId},
      );
      final home = session.bootstrap.executionRoots.agentHomeDir;
      if (home != null && home.trim().isNotEmpty) {
        final norm = p.normalize(p.absolute(home.trim()));
        knownAgentHomeDirs.add(norm);
        return norm;
      }
    }

    if (_activeAgentHomeDir != null && _activeAgentHomeDir!.trim().isNotEmpty) {
      knownAgentHomeDirs.add(_activeAgentHomeDir!);
      return _activeAgentHomeDir;
    }

    if (!_hasDetachedBotHome &&
        config.defaultAgentHomeDir != null &&
        config.defaultAgentHomeDir!.trim().isNotEmpty) {
      final norm = p.normalize(p.absolute(config.defaultAgentHomeDir!.trim()));
      knownAgentHomeDirs.add(norm);
      return norm;
    }
    return null;
  }

  @override
  Future<String> resolveRequiredAgentHomeDir(
    Map<String, dynamic> params, {
    required String missingReason,
  }) async {
    final home = await resolveOptionalAgentHomeDir(params);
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

  @override
  Future<({BoardCoordinator coordinator, String? cwd})>
      resolveAndRestoreBoardCoordinator(Map<String, dynamic> params) async {
    final reader = AcpRpcParams(params);
    var homeDir = await resolveOptionalAgentHomeDir(params);
    var cwd = reader.optionalNonEmptyString('cwd');

    if (cwd == null) {
      final rawSid = reader.optionalNonEmptyString('sessionId');
      if (rawSid != null) {
        final session = await requireOrReloadSession(
          <String, dynamic>{'sessionId': rawSid},
        );
        homeDir ??= session.bootstrap.executionRoots.agentHomeDir;
        cwd = session.bootstrap.executionRoots.targetWorkspaceDir;
      }
    }

    final effectiveTarget = cwd ?? _activeWorkspaceCwd ?? homeDir;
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

  @override
  ModelPolicy resolvePolicyForBoardScope({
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

  @override
  ModelPolicy resolvePolicyForConfig(KernelBootstrapConfig base) {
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

  @override
  Future<AcpSessionEntry> requireOrReloadSession(
    Map<String, dynamic> params,
  ) async {
    final reader = AcpRpcParams(params);
    final trimmed = reader.requireString(
      'sessionId',
      message: 'Invalid params: sessionId is required.',
    );
    final existing = _sessions[trimmed];
    if (existing != null && actorManager.getActiveById(trimmed) != null) {
      return existing;
    }

    final hintHome = reader.optionalNonEmptyString('agentHomeDir') ??
        _activeAgentHomeDir ??
        (!_hasDetachedBotHome ? config.defaultAgentHomeDir : null);
    final hintCwd =
        reader.optionalNonEmptyString('cwd') ?? _activeWorkspaceCwd;
    final hintStateRootDir =
        (hintHome != null && hintHome.trim().isNotEmpty) ? hintHome : hintCwd;

    final binding = AcpEventBinding();
    final reloadRes = await actorManager.getOrReloadBySessionId(
      trimmed,
      hintStateRootDir: hintStateRootDir,
      customizeConfig: (base) {
        final effectivePolicy = resolvePolicyForConfig(base);
        return customizeBootstrapConfig(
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
    final roots = managed.bootstrap.executionRoots;
    recordActiveWorkspaceFromSession(
      cwd: roots.targetWorkspaceDir,
      agentHomeDir: roots.agentHomeDir,
    );
    final session = ensureAcpSession(
      managed,
      binding: binding,
      initialCatalog: defaultModelCatalog,
      modelPolicy: managed.bootstrap.modelPolicy,
    );
    session.ensureModelInOptions(
      managed.bootstrap.modelResolver.effectiveModelString(),
    );
    return session;
  }

  @override
  StackedTaskManager requireStackedTaskManager(AcpSessionEntry session) {
    final mgr = session.bootstrap.stackedTaskManager;
    if (mgr == null) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.serverError,
        'StackedTaskManager is not enabled on this session.',
      );
    }
    return mgr;
  }

  @override
  AcpSessionEntry requireSession(Map<String, dynamic> params) {
    final sessionId = AcpRpcParams(params).requireString(
      'sessionId',
      trim: false,
      message: 'Invalid params: sessionId is required.',
    );
    if (sessionId.trim().isEmpty) {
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

  static String _inferMainRepoRoot(String workspacePath) =>
      HostPathUtils.inferMainRepositoryRoot(workspacePath);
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
