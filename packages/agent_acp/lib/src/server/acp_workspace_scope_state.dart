import 'dart:math';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;

import '../json_rpc_peer.dart';
import 'acp_notification_broadcaster.dart';
import 'acp_rpc_params.dart';
import 'acp_runtime_container.dart';

/// Holds mutable workspace / Bot Home scope state, dynamic ReAct step limits,
/// and board/shared-board coordinator resolution for `AcpServer` ([D-1920]).
class AcpWorkspaceScopeState {
  AcpWorkspaceScopeState({
    required this.config,
    required AcpNotificationBroadcaster broadcaster,
  }) : _broadcaster = broadcaster {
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

    if (config.defaultAgentHomeDir != null &&
        config.defaultAgentHomeDir!.trim().isNotEmpty) {
      final normHome =
          p.normalize(p.absolute(config.defaultAgentHomeDir!.trim()));
      knownAgentHomeDirs.add(normHome);
      _activeAgentHomeDir = normHome;
    }
  }

  final AcpServerConfig config;
  final AcpNotificationBroadcaster _broadcaster;

  late AcpRuntimeContainer _container;
  late AcpSessionEntry? Function(String sessionId) _lookupSession;
  late Future<AcpSessionEntry> Function(Map<String, dynamic> params)
      _requireOrReloadSession;

  void attach({
    required AcpRuntimeContainer container,
    required AcpSessionEntry? Function(String sessionId) lookupSession,
    required Future<AcpSessionEntry> Function(Map<String, dynamic> params)
        requireOrReloadSession,
  }) {
    _container = container;
    _lookupSession = lookupSession;
    _requireOrReloadSession = requireOrReloadSession;
  }

  final Set<String> knownAgentHomeDirs = <String>{};

  late int _chatMaxStepsPerTurn;
  late int _kanbanMaxStepsPerTurn;

  String? _activeWorkspaceCwd;
  String? _activeAgentHomeDir;
  bool _hasDetachedBotHome = false;

  String? get activeWorkspaceCwd => _activeWorkspaceCwd;
  String? get activeAgentHomeDir => _activeAgentHomeDir;
  bool get hasDetachedBotHome => _hasDetachedBotHome;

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

  String? resolveActiveWorkspaceCwd(Map<String, dynamic> params) {
    final reader = AcpRpcParams(params);
    final explicitCwd = reader.optionalNonEmptyString('cwd');
    if (explicitCwd != null) {
      return p.normalize(p.absolute(explicitCwd));
    }
    final rawSid = reader.optionalNonEmptyString('sessionId');
    if (rawSid != null) {
      final session = _lookupSession(rawSid);
      if (session != null) {
        return session.bootstrap.executionRoots.targetWorkspaceDir;
      }
      final active = _container.actorManager.getActiveById(rawSid);
      if (active != null) {
        return active.bootstrap.executionRoots.targetWorkspaceDir;
      }
    }
    return _activeWorkspaceCwd;
  }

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
    for (final managed in _container.actorManager.activeSessions) {
      _container.actorManager.syncTurnExecutionLimitsForSession(managed);
    }
    return getRuntimeSettingsJson();
  }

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

  SharedBoardCoordinator getOrCreateSharedBoardCoordinator(
    String agentHomeDir,
  ) {
    final normHome = p.normalize(p.absolute(agentHomeDir.trim()));
    knownAgentHomeDirs.add(normHome);
    return _container.sharedBoardRegistry.getOrCreate(
      agentHomeDir: normHome,
      onEvent: _broadcaster.emitSharedBoardEventNotification,
    );
  }

  BoardCoordinator getOrCreateBoardCoordinatorForScope({
    String? agentHomeDir,
    required String targetWorkspaceDir,
  }) {
    final normalizedHome =
        (agentHomeDir != null && agentHomeDir.trim().isNotEmpty)
            ? p.normalize(p.absolute(agentHomeDir.trim()))
            : null;
    final effectiveTarget = normalizedHome != null
        ? p.normalize(p.absolute(targetWorkspaceDir))
        : HostPathUtils.inferMainRepositoryRoot(targetWorkspaceDir);
    if (normalizedHome != null) {
      knownAgentHomeDirs.add(normalizedHome);
    }
    final coordinator = _container.boardRegistry.getOrCreate(
      agentHomeDir: normalizedHome,
      targetWorkspaceDir: effectiveTarget,
      actorSessionManager: _container.actorManager,
      jobScheduler: _container.jobScheduler,
      onTeamEvent: _broadcaster.emitTeamEventNotification,
      onChatNotification: _broadcaster.emitChatTaskNotification,
    );
    _broadcaster.ensureSubscribedToBoard(coordinator);
    return coordinator;
  }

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
    for (final coord in _container.boardRegistry.allCoordinators) {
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
      final session = await _requireOrReloadSession(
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

  Future<({BoardCoordinator coordinator, String? cwd})>
      resolveAndRestoreBoardCoordinator(Map<String, dynamic> params) async {
    final reader = AcpRpcParams(params);
    var homeDir = await resolveOptionalAgentHomeDir(params);
    var cwd = reader.optionalNonEmptyString('cwd');

    if (cwd == null) {
      final rawSid = reader.optionalNonEmptyString('sessionId');
      if (rawSid != null) {
        final session = await _requireOrReloadSession(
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

    final coordinator = getOrCreateBoardCoordinatorForScope(
      agentHomeDir: homeDir,
      targetWorkspaceDir: effectiveTarget,
    );
    if (!coordinator.isRestored) {
      await coordinator.restoreAndReconcile();
    }
    return (coordinator: coordinator, cwd: cwd);
  }
}
