import 'dart:async';

import 'package:path/path.dart' as p;

import 'core_deps.dart';
import 'domain/board_card.dart';
import 'ledger/board_coordinator.dart';
import 'ledger/stacked_task_manager.dart';
import 'ledger/task_decomposition_service.dart';
import 'rpc/board_rpc_common.dart';
import 'rpc/board_rpc_handlers.dart';
import 'rpc/stack_rpc_handlers.dart';
import 'runner/task_bound_turn_runner.dart';
import 'store/board_card_store.dart';
import 'syscalls/persona_board_syscalls.dart';
import 'wire/kanban_rpc_constants.dart';

/// Ring 1 Kanban system service ([D-2014] §3, [D-2214]).
///
/// Mounts the board / stacked-task domain as a declarative manifest-driven
/// [SystemService]: all 7 operations (6 `direct` `kanban_*` +
/// `board_reorder` `discoverable` + 7 `legacyAliases`), VFS ACL subpaths,
/// owned prefixes, and RPC declarations are consolidated into a single
/// [ServiceManifest].
class KanbanSystemService
    implements SystemService, TaskBoundRpcDelegate, KanbanRpcServiceHost {
  KanbanSystemService({
    BoardCoordinatorRegistry? boardRegistry,
    BoardCardStore? customCardStore,
    String? jjExecutable,
    DateTime Function()? clock,
    BoardCoordinator? Function()? standaloneBoardCoordinatorProvider,
    StackedTaskManager? Function()? standaloneStackedTaskManagerProvider,
    String? Function()? standaloneSessionContextIdProvider,
    void Function(TeamEvent event)? standaloneOnTeamEvent,
  })  : _injectedRegistry = boardRegistry,
        _customCardStore = customCardStore,
        _jjExecutable = jjExecutable,
        _clock = clock,
        _standaloneBoardCoordinatorProvider = standaloneBoardCoordinatorProvider,
        _standaloneStackedTaskManagerProvider =
            standaloneStackedTaskManagerProvider,
        _standaloneSessionContextIdProvider =
            standaloneSessionContextIdProvider,
        _standaloneOnTeamEvent = standaloneOnTeamEvent;

  static const String kServiceId = 'kanban';
  static const String kVersion = '1.0.0';
  static const String kDisplayName = 'Kanban Board & Stacked Tasks';
  static const String kDescription =
      'Kanban board card lifecycle, Segregation-of-Duties review transitions, and isolated Jujutsu stacked task workspaces.';
  static const String kWhenToUse =
      'Creating, inspecting, updating, transitioning, or reordering Kanban cards, or managing stacked Jujutsu task workspaces.';
  static const String kCapabilityScope = 'svc:kanban';
  static const CapHandle kCapabilityHandle = CapHandle('cap_svc_kanban');

  /// Stage 3 tool bullet contributed for `kanban_task_stack` ([D-2014] §3.2(3), [D-2216]).
  static const String kStage3TaskStackBullet =
      '- kanban_task_stack: Create/list/switch/sync/integrate/diff/abandon stacked task workspaces.';

  /// Post-worker integration hint replacing the core default text ([D-2008], [D-2216]).
  static const String kPostWorkerHint =
      'integrate their changes with kanban_task_stack(action: "integrate_worker", taskId: "<boundTaskId>", workerChangeIds: [...])';

  /// Group-chat action hint contributed in Mode B/C `chat:group` ([D-2014] §3.2(3), [D-2216]).
  static const String kGroupChatHint =
      'You may also manage Kanban cards via `kanban_board_*` / `kanban_dispatch_card` (for reordering, call `sys_service_describe(service: "kanban", command: "board_reorder")` then `sys_service_call`). '
      'Because group chat intentionally has no direct file-write, `sys_exec`, web-research (`web_researcher`), or external execution permissions, delegate any investigation, web research, command execution, or implementation work by dispatching a Kanban card via `kanban_dispatch_card`—the card execution session runs with its own granted permissions/approval paths—and inspect only the outcomes via `kanban_board_get(cardId)` (description, acceptanceCriteria, recent discussionLog) or `/workspace` artifacts.';

  /// Extra Bot Home read-only VFS subpath contributed in Bot Mode ([D-2008]).
  static const String kBotHomeReadOnlySubpath = '/workspace/board';

  /// Writable VFS exception subpath contributed in Bot Mode ([D-2008]).
  static const String kBotHomeWritableExceptionSubpath =
      '/workspace/board/cards/*/artifacts';

  late SystemServiceHost _host;
  late BoardCoordinatorRegistry _boardRegistry;
  late TaskDecompositionService _decompositionService;
  late TaskBoundTurnRunner _taskBoundTurnRunner;
  final BoardCoordinatorRegistry? _injectedRegistry;
  final BoardCardStore? _customCardStore;
  final String? _jjExecutable;
  final DateTime Function()? _clock;
  final BoardCoordinator? Function()? _standaloneBoardCoordinatorProvider;
  final StackedTaskManager? Function()? _standaloneStackedTaskManagerProvider;
  final String? Function()? _standaloneSessionContextIdProvider;
  final void Function(TeamEvent event)? _standaloneOnTeamEvent;
  final Map<String, StreamSubscription<BoardEvent>> _boardEventSubs =
      <String, StreamSubscription<BoardEvent>>{};
  bool _mounted = false;
  bool _disposed = false;
  late final ServiceManifest _manifest = _buildManifest();

  @override
  ServiceManifest get manifest => _manifest;

  @override
  String get serviceId => _manifest.serviceId;

  ServiceManifest _buildManifest() {
    return ServiceManifest(
      serviceId: kServiceId,
      version: kVersion,
      displayName: kDisplayName,
      description: kDescription,
      whenToUse: kWhenToUse,
      ownedSessionKeyPrefixes: const <String>{'card:', 'task:'},
      ownedWorkspacePrefixes: const <String>{'ws-card-'},
      botHomeReadOnlySubpaths: const <String>['board'],
      botHomeWritableExceptions: const <String>['board/cards/*/artifacts'],
      usesServiceMaxStepsForOwnedWorkspaces: true,
      rpcMethods: KanbanRpcMethods.allRequestMethods,
      rpcNotifications: const <String>{KanbanRpcNotifications.boardEvent},
      commands: buildKanbanCommandSpecs(
        boardCoordinatorProvider: (sessionContext) =>
            _standaloneBoardCoordinatorProvider?.call() ??
            _coordinatorForRoots(
              sessionContext.bootstrap.executionRoots,
              createIfMissing: false,
            ),
        stackedTaskManagerProvider: (sessionContext) =>
            _standaloneStackedTaskManagerProvider?.call() ??
            _coordinatorForRoots(
              sessionContext.bootstrap.executionRoots,
              createIfMissing: false,
            )?.stackedTaskManager,
        sessionContextIdProvider: (sessionContext) =>
            sessionContext.sessionKey?.contextId ??
            _standaloneSessionContextIdProvider?.call(),
        onTeamEvent: _mounted
            ? (event) => _host.emitTeamEvent(event)
            : _standaloneOnTeamEvent,
        clock: _effectiveClock,
      ),
    );
  }

  /// The board coordinator registry (injected at construction or created on mount).
  BoardCoordinatorRegistry get boardRegistry =>
      _mounted ? _boardRegistry : _injectedRegistry!;

  /// Host captured in [onMount] (throws if the service is not mounted yet).
  SystemServiceHost get host => _host;

  /// Task decomposition service created in [onMount].
  TaskDecompositionService get decompositionService => _decompositionService;

  /// Alias of [decompositionService] matching the legacy host getter name.
  @override
  TaskDecompositionService get taskDecompositionService =>
      _decompositionService;

  /// Task-bound turn runner created in [onMount].
  TaskBoundTurnRunner get taskBoundTurnRunner => _taskBoundTurnRunner;

  /// Optional custom card store injected at construction.
  BoardCardStore? get customCardStore => _customCardStore;

  DateTime Function() get _effectiveClock => _clock ?? DateTime.now;

  BoardCoordinatorRegistry? get _registryOrNull =>
      _mounted ? _boardRegistry : _injectedRegistry;

  // ---------------------------------------------------------------------------
  // Mounting
  // ---------------------------------------------------------------------------

  @override
  void onMount(SystemServiceHost host) {
    _host = host;
    _mounted = true;
    _disposed = false;
    _boardRegistry = _injectedRegistry ??
        BoardCoordinatorRegistry(
          repoLockRegistry: host.repoLockRegistry,
          jjExecutable: _jjExecutable ?? host.jjExecutable,
          clock: _effectiveClock,
        );
    _decompositionService = TaskDecompositionService(
      bootstrapFactory: host.bootstrapFactory,
      customizeConfig: host.customizeAuxiliaryBootstrapConfig,
      personaInspectionService: host.personaInspectionService,
      providerExecutionQueue: host.providerQueue,
      repoLockRegistry: host.repoLockRegistry,
      jjExecutable: _jjExecutable ?? host.jjExecutable,
      clock: _effectiveClock,
    );
    _taskBoundTurnRunner = TaskBoundTurnRunner(
      actorManager: host.actorManager,
      clock: _effectiveClock,
      boardCoordinatorProvider: (session) => _coordinatorForRoots(
        session.bootstrap.executionRoots,
        createIfMissing: false,
      ),
      stackedTaskManagerProvider: (session) => _coordinatorForRoots(
        session.bootstrap.executionRoots,
        createIfMissing: false,
      )?.stackedTaskManager,
      ledgerProvider: (session) => _coordinatorForRoots(
        session.bootstrap.executionRoots,
        createIfMissing: false,
      )?.ledger,
    );
    host.registerTaskBoundRpcDelegate(this);
    host.registerPersonaUsageGuard(_checkPersonaInUse);
    // Board-event subscriptions and the ChatNotificationBridge callback are
    // attached lazily per coordinator (see _ensureSubscribed /
    // _getOrCreateCoordinator) because BoardCoordinatorRegistry creates
    // coordinators on first scope resolution, not at mount time ([D-2014] §3.1).
  }

  /// `PersonaUsageGuard` ([D-2008]): rejects deletion while any
  /// non-terminal card is assigned to or reviewed by the persona.
  Future<SyscallError?> _checkPersonaInUse({
    required String agentHomeDir,
    required String canonicalPersonaId,
  }) async {
    final needle = canonicalPersonaId.trim().toLowerCase();
    if (needle.isEmpty) {
      return null;
    }
    final homeKey = _normalizeHomeKey(agentHomeDir);
    final registry = _registryOrNull;
    final matching = <BoardCoordinator>[
      if (registry != null)
        for (final coordinator in registry.allCoordinators)
          if (coordinator.agentHomeDir != null &&
              _normalizeHomeKey(coordinator.agentHomeDir!) == homeKey)
            coordinator,
    ];
    final cardLists = <List<BoardCard>>[];
    if (matching.isNotEmpty) {
      for (final coordinator in matching) {
        cardLists.add(
          coordinator.isRestored
              ? coordinator.cards
              : await coordinator.store.loadAll(),
        );
      }
    } else {
      // 未ロード時はディスク上の BoardCardStore を走査する ([D-2014] §3.1-3)。
      final custom = _customCardStore;
      if (custom != null &&
          (custom.agentHomeDir == null ||
              _normalizeHomeKey(custom.agentHomeDir!) == homeKey)) {
        cardLists.add(await custom.loadAll());
      } else {
        cardLists.add(await BoardCardStore(
          agentHomeDir: agentHomeDir.trim(),
          targetWorkspaceDir: agentHomeDir.trim(),
        ).loadAll());
      }
    }
    for (final cards in cardLists) {
      for (final card in cards) {
        if (card.state.isTerminal) {
          continue;
        }
        final assignee = card.assigneePersonaId?.trim().toLowerCase();
        final reviewer = card.reviewerPersonaId?.trim().toLowerCase();
        if (assignee == needle || reviewer == needle) {
          return SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'PERSONA_IN_USE',
            message:
                'ECONFLICT: PERSONA_IN_USE: Persona "$canonicalPersonaId" is assigned to unfinished board card "${card.cardId}".',
          );
        }
      }
    }
    return null;
  }

  static String _normalizeHomeKey(String dir) =>
      p.normalize(p.absolute(dir.trim())).toLowerCase();

  // ---------------------------------------------------------------------------
  // Coordinator resolution / event subscription (lazy)
  // ---------------------------------------------------------------------------

  /// Returns the coordinator for the scope, creating (and subscribing) it
  /// when [createIfMissing] and the service is mounted.
  BoardCoordinator? _coordinatorForRoots(
    ExecutionRoots roots, {
    required bool createIfMissing,
  }) {
    final registry = _registryOrNull;
    if (registry == null) {
      return null;
    }
    final existing = registry.getExisting(
      agentHomeDir: roots.agentHomeDir,
      targetWorkspaceDir: roots.targetWorkspaceDir,
    );
    if (existing != null) {
      _ensureSubscribed(existing);
      return existing;
    }
    if (!createIfMissing || !_mounted) {
      return null;
    }
    return _getOrCreateCoordinator(
      agentHomeDir: roots.agentHomeDir,
      targetWorkspaceDir: roots.targetWorkspaceDir,
    );
  }

  Future<void> _publishLearningEvent(
    String topic,
    Map<String, dynamic> payload,
  ) async {
    if (_disposed || !_mounted || _host.isDisposed) {
      return;
    }
    _host.eventBus.publish(topic, payload);
    await _host.backgroundJobs.drainAllTrackedTasks();
  }

  BoardCoordinator _getOrCreateCoordinator({
    required String? agentHomeDir,
    required String targetWorkspaceDir,
  }) {
    final coordinator = _boardRegistry.getOrCreate(
      agentHomeDir: agentHomeDir,
      targetWorkspaceDir: targetWorkspaceDir,
      actorSessionManager: _host.actorManager,
      onLearningEvent: _publishLearningEvent,
      onTeamEvent: (event) => _host.emitTeamEvent(event),
      onChatNotification: _host.emitChatTaskNotification,
    );
    _ensureSubscribed(coordinator);
    return coordinator;
  }

  /// Public coordinator factory for RPC handlers / host wiring.
  BoardCoordinator getOrCreateBoardCoordinator({
    String? agentHomeDir,
    required String targetWorkspaceDir,
  }) =>
      _getOrCreateCoordinator(
        agentHomeDir: agentHomeDir,
        targetWorkspaceDir: targetWorkspaceDir,
      );

  /// Returns an existing coordinator for the scope, or `null`.
  @override
  BoardCoordinator? getExistingBoardCoordinator({
    String? agentHomeDir,
    required String targetWorkspaceDir,
  }) =>
      _registryOrNull?.getExisting(
        agentHomeDir: agentHomeDir,
        targetWorkspaceDir: targetWorkspaceDir,
      );

  /// Resolves the scope coordinator and restores persisted cards once.
  ///
  /// Scope-explicit counterpart of the [KanbanRpcServiceHost]
  /// `resolveAndRestoreBoardCoordinator(params)` RPC entry point below.
  Future<BoardCoordinator> resolveAndRestoreBoardCoordinatorForScope({
    String? agentHomeDir,
    required String targetWorkspaceDir,
  }) async {
    final coordinator = getOrCreateBoardCoordinator(
      agentHomeDir: agentHomeDir,
      targetWorkspaceDir: targetWorkspaceDir,
    );
    if (!coordinator.isRestored) {
      await coordinator.restoreAndReconcile();
    }
    return coordinator;
  }

  @override
  Future<({BoardCoordinator coordinator, String? cwd})>
      resolveAndRestoreBoardCoordinator(Map<String, dynamic> params) async {
    final reader = WireJsonParamsReader.jsonRpc(params);
    var homeDir = await _host.resolveOptionalAgentHomeDir(params);
    var cwd = reader.optionalNonEmptyString('cwd');

    if (cwd == null) {
      final rawSid = reader.optionalNonEmptyString('sessionId');
      if (rawSid != null) {
        final session = await _host.requireOrReloadManagedSession(
          <String, dynamic>{'sessionId': rawSid},
        );
        homeDir ??= session.bootstrap.executionRoots.agentHomeDir;
        cwd = session.bootstrap.executionRoots.targetWorkspaceDir;
      }
    }

    final effectiveTarget = cwd ?? _host.activeWorkspaceCwd ?? homeDir;
    if (effectiveTarget == null || effectiveTarget.trim().isEmpty) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: sessionId, agentHomeDir, or cwd is required to resolve the Kanban board.',
      );
    }

    final coordinator = await resolveAndRestoreBoardCoordinatorForScope(
      agentHomeDir: homeDir,
      targetWorkspaceDir: effectiveTarget,
    );
    return (coordinator: coordinator, cwd: cwd);
  }

  @override
  ModelPolicy resolvePolicyForBoardScope({
    required String? agentHomeDir,
    required String cwd,
  }) =>
      _host.resolvePolicyForScope(agentHomeDir: agentHomeDir, cwd: cwd);

  @override
  StackedTaskManager requireStackedTaskManager(ManagedActorSession session) {
    final mgr = _coordinatorForRoots(
      session.bootstrap.executionRoots,
      createIfMissing: false,
    )?.stackedTaskManager;
    if (mgr == null) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.serverError,
        'StackedTaskManager is not enabled on this session.',
      );
    }
    return mgr;
  }

  @override
  void emitTeamEventPayload(
    Map<String, dynamic> payload, {
    String? sessionId,
  }) {
    if (!_mounted || _disposed) {
      return;
    }
    if (sessionId != null) {
      // Former `AcpEventMapper.emitTeamEvent` channel: the raw payload is
      // preserved byte-for-byte inside `session/update._meta[teamEvent]`.
      _host.sendNotification(AcpNotifications.sessionUpdate, <String, dynamic>{
        'sessionId': sessionId,
        'update': <String, dynamic>{
          'sessionUpdate': 'plan',
          'entries': const <Object>[],
          '_meta': <String, dynamic>{
            AcpMetaKeys.teamEvent: payload,
          },
        },
      });
      return;
    }
    _host.sendNotification(AcpNotifications.teamEvent, payload);
  }

  BoardCoordinator? _findCoordinatorByCard(String cardId) {
    final registry = _registryOrNull;
    if (registry == null) {
      return null;
    }
    for (final coordinator in registry.allCoordinators) {
      if (coordinator.getCard(cardId) != null) {
        return coordinator;
      }
    }
    return null;
  }

  /// Subscribes to [coordinator.events] once and registers the
  /// ChatNotificationBridge callback (`onNotificationAppended` →
  /// `host.emitChatTaskNotification`) via `attachRuntime` ([D-1406], [D-2014] §3.1).
  void _ensureSubscribed(BoardCoordinator coordinator) {
    if (!_mounted || _disposed) {
      return;
    }
    coordinator.attachRuntime(
      actorSessionManager: _host.actorManager,
      onLearningEvent: _publishLearningEvent,
      onTeamEvent: (event) => _host.emitTeamEvent(event),
      onChatNotification: _host.emitChatTaskNotification,
    );
    final key = BoardCoordinatorRegistry.scopeKey(
      agentHomeDir: coordinator.agentHomeDir,
      targetWorkspaceDir: coordinator.defaultTargetWorkspaceDir,
    );
    _boardEventSubs.putIfAbsent(
      key,
      () => coordinator.events.listen(_forwardBoardEvent),
    );
  }

  void _forwardBoardEvent(BoardEvent event) {
    if (_disposed || !_mounted || _host.isDisposed) {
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
    _host.sendNotification(KanbanRpcNotifications.boardEvent, payload);
    _host.eventBus.publish('kanban.${event.kind.wireValue}', payload);
  }

  // ---------------------------------------------------------------------------
  // Session contribution ([D-2014] §3.2)
  // ---------------------------------------------------------------------------

  static CapabilityEntry _kanbanCapability() => CapabilityEntry(
        handle: kCapabilityHandle,
        resourceScope: kCapabilityScope,
        rights: const <CapRight>{CapRight.read, CapRight.writeCow},
      );

  @override
  ServiceSessionContribution contributeToSession(
    ServiceSessionCompilationContext ctx,
  ) {
    final grantCapability = !ctx.isConsultSession &&
        (ctx.roots.isBotMode ||
            (ctx.stage >= 3 && !ctx.isGroupChatSession));
    final isBotMode = ctx.roots.isBotMode;
    BoardCoordinator? coordinator;
    if (!ctx.isOfflineInspection) {
      // Lazy board-event subscription point: resolving the active-scope
      // coordinator here subscribes its events + chat bridge once ([D-2014] §3.1).
      coordinator = _coordinatorForRoots(ctx.roots, createIfMissing: _mounted);
    }
    coordinator ??= _standaloneBoardCoordinatorProvider?.call() ??
        _registryOrNull?.getExisting(
          agentHomeDir: ctx.roots.agentHomeDir,
          targetWorkspaceDir: ctx.roots.targetWorkspaceDir,
        );

    final sessionKey = ctx.sessionKey;
    return ServiceSessionContribution(
      lifecyclePolicy: sessionKey == null
          ? null
          : resolveSessionPolicy(sessionKey, ctx.roots),
      extraServiceCapabilities: grantCapability
          ? <CapabilityEntry>[_kanbanCapability()]
          : const <CapabilityEntry>[],
      extraBotHomeReadOnlySubpaths: isBotMode
          ? const <String>[kBotHomeReadOnlySubpath]
          : const <String>[],
      extraBotHomeWritableExceptionSubpaths: isBotMode
          ? const <String>[kBotHomeWritableExceptionSubpath]
          : const <String>[],
      customWorkingCopySyncForPcb: coordinator?.ledger
          .syncWorkingCopyAndCascadeForPcb,
      extraStage3ToolBullets:
          (ctx.stage >= 3 && !ctx.isGroupChatSession)
              ? const <String>[kStage3TaskStackBullet]
              : const <String>[],
      customPostWorkerHint: grantCapability ? kPostWorkerHint : null,
      extraGroupChatActionHints:
          (ctx.isGroupChatSession && isBotMode)
              ? const <String>[kGroupChatHint]
              : const <String>[],
      suppressDefaultTeamEventForwarding:
          sessionKey?.contextId.startsWith('card:') ?? false,
    );
  }

  /// Idempotently applies the Kanban session contribution via [ServiceRegistry]
  /// and `appliedServiceIds` ([D-2212] §7.1 two-mode contract):
  /// - When `base.serviceRegistry == null` (standalone unit/integration tests):
  ///   constructs a standalone [KanbanSystemService] bound to the supplied
  ///   providers, wraps it in a [ServiceRegistry], and applies contributions.
  /// - When `base.serviceRegistry != null` (server-mounted coexistence):
  ///   preserves the existing [ServiceRegistry] untouched (never overwriting
  ///   co-mounted services), runs idempotent `appliedServiceIds` application,
  ///   and only supplements card-specific `customWorkingCopySyncForPcb`.
  /// Consult configs are returned unchanged (never granted `'svc:kanban'`).
  static KernelBootstrapConfig applyContributionToConfig(
    KernelBootstrapConfig base, {
    required BoardCoordinator? Function() boardCoordinatorProvider,
    StackedTaskManager? Function()? stackedTaskManagerProvider,
    bool isConsultSession = false,
  }) {
    if (isConsultSession || base.isConsultSession) {
      return base;
    }
    final coordinator = boardCoordinatorProvider();
    final roots = base.executionRoots ??
        ExecutionRoots(
          agentHomeDir: base.agentHomeDir,
          personaId: base.personaId,
          targetWorkspaceDir: base.workspaceHostRoot,
          isTargetDerivedFromAgentHome: base.agentHomeDir != null &&
              HostPathUtils.pathsEqual(
                base.workspaceHostRoot,
                base.agentHomeDir!,
              ),
        );
    final rawContextId = base.sessionContextIdProvider?.call()?.trim();
    final sessionKey = (rawContextId != null && rawContextId.isNotEmpty)
        ? SessionKey(
            personaId: roots.personaId ??
                base.personaId ??
                (roots.isBotMode ? 'default' : 'mode_a'),
            contextId: rawContextId,
          )
        : null;
    final ctx = ServiceSessionCompilationContext(
      roots: roots,
      stage: base.enableStage3Team ? 3 : 1,
      isGroupChatSession: base.isGroupChatSession,
      isConsultSession: false,
      sessionId: base.sessionId,
      sessionKey: sessionKey,
      jjWorkspaceName: base.jjWorkspaceName,
    );

    final existingRegistry = base.serviceRegistry;
    if (existingRegistry != null) {
      final applied = existingRegistry.applyContributionsToConfig(base, ctx);
      final cardSync = coordinator?.ledger.syncWorkingCopyAndCascadeForPcb;
      if (applied.customWorkingCopySyncForPcb == null && cardSync != null) {
        return applied.copyWith(customWorkingCopySyncForPcb: cardSync);
      }
      return applied;
    }

    final standaloneService = KanbanSystemService(
      clock: base.clock,
      standaloneBoardCoordinatorProvider: boardCoordinatorProvider,
      standaloneStackedTaskManagerProvider: stackedTaskManagerProvider,
      standaloneSessionContextIdProvider: base.sessionContextIdProvider,
      standaloneOnTeamEvent: base.onTeamEvent,
    );
    final standaloneRegistry = ServiceRegistry(<SystemService>[
      standaloneService,
    ]);
    return standaloneRegistry.applyContributionsToConfig(base, ctx);
  }

  // ---------------------------------------------------------------------------
  // Session lifecycle policy ([D-2014] §3.3)
  // ---------------------------------------------------------------------------

  @override
  SessionLifecyclePolicy? resolveSessionPolicy(
    SessionKey sessionKey,
    ExecutionRoots roots,
  ) {
    return _buildPolicy(
      sessionKey,
      coordinatorProvider: () =>
          _findCoordinatorByCard(
            _cardIdFromContextId(sessionKey.contextId) ?? '',
          ) ??
          _coordinatorForRoots(roots, createIfMissing: false),
    );
  }

  /// Standalone-test resolver equivalent to [resolveSessionPolicy]
  /// ([D-2014] §3.3); non-card/task sessions fall back to the interactive
  /// default because [SessionLifecyclePolicyResolver] is non-nullable.
  static SessionLifecyclePolicyResolver buildSessionPolicyResolver({
    BoardCoordinator? Function()? boardCoordinatorProvider,
  }) {
    return (sessionKey, roots) =>
        _buildPolicy(sessionKey, coordinatorProvider: boardCoordinatorProvider) ??
        SessionLifecyclePolicy.interactiveDefault;
  }

  static SessionLifecyclePolicy? _buildPolicy(
    SessionKey sessionKey, {
    BoardCoordinator? Function()? coordinatorProvider,
  }) {
    final contextId = sessionKey.contextId;
    final isCard = contextId.startsWith('card:');
    final isTask = contextId.startsWith('task:');
    if (!isCard && !isTask) {
      return null;
    }
    return SessionLifecyclePolicy(
      executionCategory: SessionExecutionCategory.autonomousTask,
      defaultPriority: ExecutionPriority.normal,
      forcePersistSnapshotOnTurnEnd: true,
      preserveOnWorkspaceSwitch: true,
      deferImmediateTurnLearning: true,
      onTurnTrajectoryCaptured: (trajectory) {
        // Review sessions never feed implementation learning ([D-911] §3.1);
        // confirmed-transition learning events are published by
        // BoardLearningHooks.handleConfirmedTransitionLearning via the
        // coordinator's transition pipeline (`kanban.learning_confirmed`) ([D-2505]).
        if (trajectory.sessionKey.contextId.endsWith(':review')) {
          return;
        }
        final cardId = _cardIdFromContextId(trajectory.sessionKey.contextId);
        if (cardId == null) {
          return;
        }
        coordinatorProvider?.call()?.recordCardTurnTrajectory(
              CardTurnTrajectoryRecord(
                cardId: cardId,
                personaId: trajectory.personaId,
                isReviewSession: false,
                sessionId: trajectory.sessionId,
                turnIndex: trajectory.turnIndex,
                userInput: trajectory.userInput,
                finalResponse: trajectory.finalResponse,
                succeeded: trajectory.succeeded,
                suspended: trajectory.suspended,
                activatedSkills: trajectory.activatedSkills,
                frictionEvents: trajectory.frictionEvents,
                editedFiles: trajectory.editedFiles,
                jjDiffStat: trajectory.jjDiffStat,
              ),
            );
      },
    );
  }

  static String? _cardIdFromContextId(String contextId) {
    final String rest;
    if (contextId.startsWith('card:')) {
      rest = contextId.substring('card:'.length);
    } else if (contextId.startsWith('task:')) {
      rest = contextId.substring('task:'.length);
    } else {
      return null;
    }
    final trimmed = rest.endsWith(':review')
        ? rest.substring(0, rest.length - ':review'.length)
        : rest;
    final clean = trimmed.trim();
    return clean.isEmpty ? null : clean;
  }

  // ---------------------------------------------------------------------------
  // RPC routes / display descriptors ([D-2014] §3.4)
  // ---------------------------------------------------------------------------

  @override
  void registerRpcRoutes(ServiceRpcRegistrar registrar) {
    BoardRpcHandlers(host: _host, service: this).register(registrar);
    StackRpcHandlers(host: _host, service: this).register(registrar);
  }

  // ---------------------------------------------------------------------------
  // TaskBoundRpcDelegate ([D-2014] §3.4-3)
  // ---------------------------------------------------------------------------

  @override
  Future<SyscallResult<TaskBoundPromptTurnOutcome>> runTaskBoundPromptTurn({
    required ManagedActorSession session,
    required String taskId,
    required String userInput,
    required List<ImageAttachmentRef> userImages,
    required String executionMode,
    ExecutionPriority? explicitPriority,
    String? modelOverride,
    String? reasoningEffortOverride,
    required bool hasReasoningEffortOverride,
    required bool hasExplicitReasoningEffortOverride,
    required void Function(Map<String, dynamic> teamEventPayload)
        emitSessionTeamEvent,
  }) async {
    final runRes = await _taskBoundTurnRunner.runTurn(
      session: session,
      userInput: userInput,
      userImages: userImages,
      taskId: taskId,
      executionMode: executionMode,
      explicitPriority: explicitPriority,
      modelOverride: modelOverride,
      reasoningEffortOverride: reasoningEffortOverride,
      hasReasoningEffortOverride: hasReasoningEffortOverride,
      hasExplicitReasoningEffortOverride: hasExplicitReasoningEffortOverride,
      onTaskStarted: (task) {
        emitSessionTeamEvent(<String, dynamic>{
          'kind': 'task_started',
          'task': task.toJson(),
        });
      },
      onTaskCompleted: (task, cascadedTasks) {
        emitSessionTeamEvent(<String, dynamic>{
          'kind': 'task_completed',
          'task': task.toJson(),
          'cascadedTasks': ?cascadedTasks,
        });
      },
    );
    if (!runRes.ok) {
      return SyscallResult<TaskBoundPromptTurnOutcome>.failure(runRes.error!);
    }
    final outcome = runRes.value!;
    final boundTask = outcome.boundTask;
    if (boundTask != null) {
      final roots = session.bootstrap.executionRoots;
      await _host.actorManager.saveWorkspaceBoundSnapshotFromSession(
        sourceSession: session,
        targetStateRootDir:
            roots.isBotMode ? roots.stateRootDir : boundTask.workspaceRoot,
        targetSessionKey: SessionKey(
          personaId: session.sessionKey.personaId,
          contextId: 'card:${boundTask.taskId}',
        ),
        workspaceName: boundTask.workspaceName,
        workspaceRoot: boundTask.workspaceRoot,
        workingChangeId: boundTask.workingChangeId,
      );
    }
    return SyscallResult<TaskBoundPromptTurnOutcome>.success(
      TaskBoundPromptTurnOutcome(
        execution: outcome.execution,
        phaseBefore: outcome.phaseBefore,
      ),
    );
  }

  @override
  Future<SyscallResult<Map<String, dynamic>>> handleTaskDiff({
    required ManagedActorSession session,
    required String taskId,
  }) async {
    final diffRes = await _taskBoundTurnRunner.diffForBoundTask(
      session: session,
      taskId: taskId,
    );
    if (!diffRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(diffRes.error!);
    }
    final coordinator =
        _findCoordinatorByCard(taskId) ??
        _coordinatorForRoots(
          session.bootstrap.executionRoots,
          createIfMissing: false,
        );
    final node = coordinator?.ledger.getTaskNode(taskId);
    return SyscallResult<Map<String, dynamic>>.success(
      <String, dynamic>{
        'taskId': taskId,
        if (node != null) 'rev': node.workingChangeId,
        'diff': diffRes.value!,
        if (node != null) 'hasConflicts': node.hasConflicts,
        if (node != null)
          'conflictedFiles': List<String>.from(node.conflictedFiles),
      },
    );
  }

  @override
  Future<SyscallResult<Map<String, dynamic>>> handleTaskSquash({
    required ManagedActorSession session,
    required String taskId,
    String? message,
    required void Function(Map<String, dynamic> teamEventPayload)
        emitSessionTeamEvent,
  }) async {
    final coordinator =
        _findCoordinatorByCard(taskId) ??
        _coordinatorForRoots(
          session.bootstrap.executionRoots,
          createIfMissing: false,
        );
    final node = coordinator?.ledger.getTaskNode(taskId);
    if (coordinator != null && node == null) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'TASK_NOT_FOUND',
          message: 'ENOENT: TASK_NOT_FOUND: Task "$taskId" was not found.',
        ),
      );
    }
    if (node != null && node.hasConflicts) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'UNRESOLVED_CONFLICTS',
          message:
              'ECONFLICT: UNRESOLVED_CONFLICTS: Task "$taskId" still has unresolved conflicts: ${node.conflictedFiles.join(', ')}.',
        ),
      );
    }

    if (coordinator == null || node == null) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'TASK_NOT_FOUND',
          message: 'ENOENT: TASK_NOT_FOUND: Task "$taskId" was not found.',
        ),
      );
    }
    final approvalDecision =
        await session.bootstrap.approvalGate.evaluate(
      ApprovalRequest(
        requestId:
            'apr_${session.sessionId}_task_squash_${DateTime.now().microsecondsSinceEpoch}',
        sessionId: session.sessionId,
        pid: session.bootstrap.pcb.pid,
        syscallName: 'sys_tx_squash',
        title: 'Squash task "$taskId" into its parent',
        kind: 'edit',
        argsSummary: <String, dynamic>{
          'taskId': taskId,
          if (message != null && message.trim().isNotEmpty) 'message': message,
        },
        requestedVia: 'task_rpc_delegate',
        processName: session.bootstrap.pcb.name,
        ring: session.bootstrap.pcb.ring,
      ),
    );
    if (approvalDecision.cancelled) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.ecancelled,
          reason: 'CANCELLED',
          message: 'Approval request was cancelled.',
          recoverable: true,
        ),
      );
    }
    if (!approvalDecision.isAllowed) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'DENIED_BY_USER',
          message: 'User denied the task squash operation.',
          recoverable: true,
        ),
      );
    }
    final squashRes = await coordinator.ledger.squashTaskAndCascade(
      taskId: taskId,
      message: message,
    );
    if (!squashRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(squashRes.error!);
    }
    final squashOutcome = squashRes.value!;
    final taskJson = squashOutcome.task.toJson();
    emitSessionTeamEvent(<String, dynamic>{
      'kind': 'stack_squashed',
      'task': taskJson,
      'cascadedTasks':
          squashOutcome.cascaded.map((c) => c.toJson()).toList(growable: false),
    });
    return SyscallResult<Map<String, dynamic>>.success(
      <String, dynamic>{
        'squashed': true,
        'jjOpId': squashOutcome.opId,
        'task': taskJson,
        'cascadedTasks':
            squashOutcome.cascaded.map((c) => c.toJson()).toList(growable: false),
      },
    );
  }

  @override
  Future<SyscallResult<ProcessSignalDispatchResult>> handleTaskSignal({
    required ManagedActorSession session,
    required ProcessSignalKind signal,
    required String taskId,
    int? explicitPid,
    String? constraintMessage,
    required bool cascadeChildren,
  }) {
    return _host.processSignalDispatcher.dispatch(
      session: session,
      signal: signal,
      pid: explicitPid,
      taskId: taskId,
      constraintMessage: constraintMessage,
      cascadeChildren: cascadeChildren,
    );
  }

  // ---------------------------------------------------------------------------
  // Status / workspace switch / dispose ([D-2014] §3.4-4)
  // ---------------------------------------------------------------------------

  @override
  Map<String, dynamic> contributeStatus({ManagedActorSession? session}) {
    BoardCoordinator? coordinator;
    if (session != null) {
      coordinator = _coordinatorForRoots(
        session.bootstrap.executionRoots,
        createIfMissing: false,
      );
      if (coordinator == null) {
        // Session-scoped status keeps the existing getExisting-only
        // behaviour (the same createIfMissing:false resolution used by
        // the session-scoped ledger / stacked-task providers above):
        // the session's roots are the authoritative scope, so do not
        // fall back to the daemon-wide active scope (that could
        // misattribute another workspace's board to this session), and
        // do not getOrCreate the session scope here either — status is
        // a read-only probe, and the scope's coordinator is created by
        // the board/session setup paths. Hence 'board' may be absent
        // for a session whose board was never opened.
        return const <String, dynamic>{};
      }
    }
    if (coordinator == null && _mounted) {
      // Daemon-wide status (session == null): the original
      // AcpRuntimeContainer.buildBoardStatusSummary resolved the scope
      // via a getOrCreate-equivalent, so 'board' was always present —
      // even before any session was opened, when activeWorkspaceCwd /
      // activeAgentHomeDir are both null and getExisting finds nothing.
      // Reproduce that by creating (or reusing) the active scope's
      // coordinator via _getOrCreateCoordinator, whose registry
      // getOrCreate returns the existing entry for the scope when one
      // is already registered. targetWorkspaceDir falls back to
      // p.current so a scope key can always be formed (package:path
      // only, no dart:io).
      coordinator = _getOrCreateCoordinator(
        agentHomeDir: _host.activeAgentHomeDir,
        targetWorkspaceDir: _host.activeWorkspaceCwd ??
            _host.activeAgentHomeDir ??
            p.current,
      );
    }
    if (coordinator == null) {
      return const <String, dynamic>{};
    }
    // BoardCoordinator.statusSummary() is the concrete API behind the
    // spec's buildStatusSummaryJson() wording.
    return <String, dynamic>{'board': coordinator.statusSummary()};
  }

  @override
  FutureOr<bool> hasActiveBotHomeJobs(
    String previousAgentHomeDir, {
    String? activeWorkspaceCwd,
  }) {
    final registry = _registryOrNull;
    if (registry == null) {
      return false;
    }
    BoardCoordinator? coordinator = registry.getExisting(
      agentHomeDir: previousAgentHomeDir,
      targetWorkspaceDir: activeWorkspaceCwd ?? previousAgentHomeDir,
    );
    coordinator ??= _coordinatorByAgentHome(previousAgentHomeDir);
    if (coordinator == null) {
      return false;
    }
    return coordinator.eventBus.hasActiveRuns || !coordinator.integrator.isIdle;
  }

  BoardCoordinator? _coordinatorByAgentHome(String agentHomeDir) {
    final registry = _registryOrNull;
    if (registry == null) {
      return null;
    }
    final homeKey = _normalizeHomeKey(agentHomeDir);
    for (final coordinator in registry.allCoordinators) {
      if (coordinator.agentHomeDir != null &&
          _normalizeHomeKey(coordinator.agentHomeDir!) == homeKey) {
        return coordinator;
      }
    }
    return null;
  }

  @override
  Future<SyscallError?> onBeforeWorkspaceSwitch({
    required String newCwd,
    required String? newAgentHomeDir,
    required bool detachBotHome,
  }) async {
    if (!_mounted || _disposed) {
      return null;
    }
    try {
      final coordinator = _getOrCreateCoordinator(
        agentHomeDir: newAgentHomeDir,
        targetWorkspaceDir: newCwd,
      );
      if (!coordinator.isRestored) {
        await coordinator.restoreAndReconcile();
      }
      if (_normalizeHomeKey(coordinator.defaultTargetWorkspaceDir) !=
          _normalizeHomeKey(newCwd)) {
        final updateRes =
            await coordinator.updateDefaultTargetWorkspaceDir(newCwd);
        if (!updateRes.ok) {
          return updateRes.error!;
        }
      }
      return null;
    } on SyscallError catch (error) {
      return error;
    } catch (error) {
      return SyscallError(
        code: SyscallErrorCode.eio,
        reason: 'WORKSPACE_SWITCH_PREPARE_FAILED',
        message:
            'EIO: WORKSPACE_SWITCH_PREPARE_FAILED: Failed to prepare Kanban board for workspace switch: $error',
        recoverable: true,
      );
    }
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    final subs = _boardEventSubs.values.toList(growable: false);
    _boardEventSubs.clear();
    for (final sub in subs) {
      await sub.cancel();
    }
    if (_mounted) {
      await _boardRegistry.disposeAll();
    }
    _mounted = false;
  }
}
