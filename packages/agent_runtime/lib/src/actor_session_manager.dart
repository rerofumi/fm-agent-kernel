import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import 'common/workspace_scoped_registry.dart';
import 'kernel_bootstrap.dart';
import 'process_runner.dart';
import 'services/background_job_engine.dart';
import 'services/system_event_bus.dart';
import 'session/chat_workspace_rebind_service.dart';
import 'session/session_lifecycle_policy.dart';
import 'session/session_snapshot_mapper.dart';
import 'session/turn_trajectory_collector.dart';


/// Factory signature for constructing a [KernelBootstrap] instance inside [ActorSessionManager].
typedef ActorBootstrapFactory = KernelBootstrap Function(
  KernelBootstrapConfig config,
);

/// Callback invoked whenever [ActorSessionManager] creates or restores a [ManagedActorSession] (`RV-005`).
typedef ActorSessionMaterializedCallback = void Function(
  ManagedActorSession session, {
  required bool restored,
});

/// Provider computing per-turn `(effectiveMaxSteps, minSyscallsPerTurn)` for a
/// [ManagedActorSession] immediately before `leadAgent.runTurn` executes ([D-1505]).
typedef TurnExecutionLimitsProvider = ({
  int effectiveMaxSteps,
  int? minSyscallsPerTurn,
}) Function(
  ManagedActorSession session, {
  bool hasBoundTask,
});

/// Result of opening or transparently restoring an actor session ([D-815]).
class OpenActorSessionResult {
  const OpenActorSessionResult({
    required this.session,
    required this.restored,
  });

  final ManagedActorSession session;
  final bool restored;
}

/// Result of executing a prompt or resume turn through [ActorSessionManager] ([D-815], [D-817]).
class ActorTurnExecutionResult {
  const ActorTurnExecutionResult({
    required this.session,
    required this.turnResult,
    required this.effectivePriority,
  });

  final ManagedActorSession session;
  final AgentTurnResult turnResult;
  final ExecutionPriority effectivePriority;
}

/// Result of cleanly rebinding chat sessions to a new workspace `cwd` / `botHome` ([D-1409]).
class RebindChatWorkspaceResult {
  RebindChatWorkspaceResult({
    required this.cwd,
    required this.agentHomeDir,
    required this.reboundPrimarySession,
    required List<String> evictedIdleSessionIds,
    required this.purgedCleanPageCount,
    List<String>? preservedSessionIds,
  })  : evictedIdleSessionIds = List<String>.unmodifiable(evictedIdleSessionIds),
        preservedSessionIds = List<String>.unmodifiable(
          preservedSessionIds ?? const <String>[],
        );

  final String cwd;
  final String? agentHomeDir;
  final ManagedActorSession? reboundPrimarySession;
  final List<String> evictedIdleSessionIds;
  final int purgedCleanPageCount;

  /// Sessions left untouched during rebind because their
  /// `SessionLifecyclePolicy.preserveOnWorkspaceSwitch` is `true` ([D-2007]).
  final List<String> preservedSessionIds;

}

/// Result of resetting chat session context ([D-2113]).
class ChatSessionResetResult {
  const ChatSessionResetResult({
    required this.evictedSessionIds,
    required this.deletedSnapshotCount,
    required this.matchedActiveSession,
  });

  final List<String> evictedSessionIds;
  final int deletedSnapshotCount;
  final bool matchedActiveSession;
}

/// Live in-memory actor session managed by [ActorSessionManager] ([D-815], [D-817]).
class ManagedActorSession {
  ManagedActorSession({
    required this.sessionId,
    required this.sessionUuid,
    required this.sessionKey,
    required this.bootstrap,
    required this.trajectoryCollector,
    required DateTime lastActiveAt,
    this.modeId = 'code',
    this.lifecyclePolicy = SessionLifecyclePolicy.interactiveDefault,
    SessionSuspendState? suspendState,
  })  : lastActiveAt = lastActiveAt.toUtc(),
        suspendState =
            suspendState ?? const SessionSuspendState(suspended: false);

  final String sessionId;
  final String sessionUuid;
  final SessionKey sessionKey;
  final KernelBootstrap bootstrap;
  final TrajectoryCollectorHook trajectoryCollector;

  /// Generic lifecycle policy for this session ([D-2007]).
  ///
  /// Mutable so restored sessions materialized by `SessionSnapshotMapper`
  /// (which constructs sessions with the interactive default) can have the
  /// resolver-applied policy assigned during `_materializeAndRegister`.
  SessionLifecyclePolicy lifecyclePolicy;

  String modeId;
  bool isPromptActive = false;
  CancellationTokenSource? activeTurnCancelSource;
  Completer<void>? activeTurnCompletion;
  DateTime lastActiveAt;
  SessionSuspendState suspendState;

  /// Active turn cancellation token if a prompt is currently running.
  CancellationToken? get activeTurnCancelToken =>
      activeTurnCancelSource?.token;

  /// Root directory for `.agent_os/sessions/` (`agentHomeDir` in Mode B/C, `targetWorkspaceDir` in Mode A).
  String get stateRootDir => bootstrap.executionRoots.isBotMode
      ? bootstrap.executionRoots.stateRootDir
      : bootstrap.workspaceHostRoot;

  /// Number of currently active (non-terminated) Ring 3 child processes spawned by this session.
  int get activeChildCount =>
      bootstrap.processTable.activeChildrenOf(1).length;

  /// Whether this session is currently suspended waiting for input or blocked.
  bool get isSuspended => suspendState.suspended;

  /// Pending input request if suspended with `StopReason.needsInput`.
  PendingInputRequest? get pendingInput => suspendState.pendingInput;

  /// Block report if suspended with `StopReason.blocked` / `replanRequired`.
  BlockReport? get blockReport => suspendState.blockReport;

}

/// Daemon-wide resident actor session manager}

/// Daemon-wide resident actor session manager supporting `SessionKey(personaId, contextId)`,
/// concurrent multi-session execution, immediate same-session exclusion, Clock DI idle eviction
/// & transparent reload, and lossless daemon-restart Suspend / Resume ([D-815], [D-816], [D-817], [D-910], [D-911], [D-1918]).
class ActorSessionManager {
  ActorSessionManager({
    required this.providerQueue,
    required this.repoLockRegistry,
    this.eventBus,
    this.backgroundJobEngine,
    DateTime Function()? clock,
    this.sessionIdleEvictThreshold = const Duration(minutes: 30),
    this.snapshotIdleReloadThreshold = const Duration(minutes: 15),
    this.bootstrapFactory,
    this.defaultCustomizeConfig,
    this.onSessionMaterialized,
    this.sessionPolicyResolver,
    this.turnExecutionLimitsProvider,
    this.jjExecutable = 'jj',
  })  : _clock = clock ?? DateTime.now {
    _snapshotMapper = SessionSnapshotMapper(clock: _clock);
    _rebindService = ChatWorkspaceRebindService(
      providerQueue: providerQueue,
      repoLockRegistry: repoLockRegistry,
      eventBus: eventBus,
      backgroundJobEngine: backgroundJobEngine,
      clock: _clock,
      snapshotIdleReloadThreshold: snapshotIdleReloadThreshold,
      jjExecutable: jjExecutable,
      bootstrapFactory: bootstrapFactory,
    );
  }

  final ProviderExecutionQueue providerQueue;
  final JjRepositoryLockRegistry repoLockRegistry;
  final SystemEventBus? eventBus;
  final BackgroundJobEngine? backgroundJobEngine;
  final DateTime Function() _clock;
  final Duration sessionIdleEvictThreshold;
  final Duration snapshotIdleReloadThreshold;
  final ActorBootstrapFactory? bootstrapFactory;

  late final SessionSnapshotMapper _snapshotMapper;
  late final ChatWorkspaceRebindService _rebindService;

  /// Daemon-level default bootstrap config customizer automatically applied to ALL
  /// newly created and restored sessions, including `BoardEventBus` auto-spawned `card:*` sessions (`RV-005`).
  KernelBootstrapConfig? Function(KernelBootstrapConfig baseConfig)?
      defaultCustomizeConfig;

  /// Hook fired whenever a session is materialized (fresh or restored from snapshot) so
  /// higher layers (e.g., `AcpServer`) can attach event mappers and approval handlers (`RV-005`).
  ActorSessionMaterializedCallback? onSessionMaterialized;

  /// Resolver applied to every newly created and restored session ([D-2007]).
  ///
  /// Falls back to [SessionLifecyclePolicy.interactiveDefault] when null.
  final SessionLifecyclePolicyResolver? sessionPolicyResolver;

  /// Optional provider synchronizing per-turn step and syscall limits right before
  /// each turn executes (enabling live chat/kanban limit separation without restart; [D-1505]).
  TurnExecutionLimitsProvider? turnExecutionLimitsProvider;

  final String jjExecutable;

  final Map<String, ManagedActorSession> _activeById =
      <String, ManagedActorSession>{};
  final Map<String, ManagedActorSession> _activeByCanonicalKey =
      <String, ManagedActorSession>{};
  final Map<String, String> _evictedStateRootBySessionId = <String, String>{};
  final Set<String> _knownStateRoots = <String>{};
  final WorkspaceScopedRegistry<AsyncMutex> _snapshotLocksByStateRoot =
      WorkspaceScopedRegistry<AsyncMutex>();

  int _sessionSeq = 0;

  /// Number of sessions currently resident in memory.
  int get activeSessionCount => _activeById.length;

  /// Number of sessions currently tracked as evicted to disk.
  int get evictedSessionCount => _evictedStateRootBySessionId.length;

  /// Unmodifiable view of all active sessions by `sessionId`.
  List<ManagedActorSession> get activeSessions =>
      List<ManagedActorSession>.unmodifiable(_activeById.values);

  /// Looks up an active in-memory session by [sessionId].
  ManagedActorSession? getActiveById(String sessionId) => _activeById[sessionId];

  /// Looks up an active in-memory session by [sessionKey] and optional [stateRootDir].
  ManagedActorSession? getActiveByKey(
    SessionKey sessionKey, {
    String? stateRootDir,
  }) {
    final scopedKey = _scopedCanonicalKey(
      stateRootDir ?? '',
      sessionKey.canonicalKey,
    );
    if (stateRootDir != null) {
      return _activeByCanonicalKey[scopedKey];
    }
    for (final session in _activeById.values) {
      if (session.sessionKey.canonicalKey == sessionKey.canonicalKey) {
        return session;
      }
    }
    return null;
  }

  /// Resolves deterministic [ExecutionPriority] for a root `LeadAgent` turn ([D-816] §4.1, `TA-02`).
  ///
  /// Generic form ([D-2007]):
  /// `explicitPriority ?? (hasBoundTask ? normal : session.lifecyclePolicy.defaultPriority)`.
  /// [session] / [lifecyclePolicy] supply the policy when available.
  static ExecutionPriority resolveTurnPriority({
    ExecutionPriority? explicitPriority,
    required SessionKey sessionKey,
    bool hasBoundTask = false,
    ManagedActorSession? session,
    SessionLifecyclePolicy? lifecyclePolicy,
  }) {
    if (explicitPriority != null) {
      return explicitPriority;
    }
    if (hasBoundTask) {
      return ExecutionPriority.normal;
    }
    final policy = lifecyclePolicy ?? session?.lifecyclePolicy;
    return policy?.defaultPriority ?? ExecutionPriority.high;
  }

  /// Opens a new actor session or transparently restores an existing active/persisted session
  /// matching [contextId] (`SessionKey(personaId, contextId)`) ([D-815] §3.1).
  Future<SyscallResult<OpenActorSessionResult>> openOrRestoreSession({
    required String cwd,
    String? agentHomeDir,
    String? personaId,
    String? contextId,
    bool resume = true,
    String modeId = 'code',
    KernelBootstrapConfig? Function(KernelBootstrapConfig baseConfig)?
        customizeConfig,
  }) async {
    // 1. Resolve ExecutionRoots (Mode A / B / C).
    final ExecutionRoots roots;
    if ((agentHomeDir != null && agentHomeDir.trim().isNotEmpty) ||
        (personaId != null && personaId.trim().isNotEmpty)) {
      final rootsRes = ExecutionRootsResolver.resolve(
        cwd: cwd,
        agentHomeDir: agentHomeDir,
        personaId: personaId,
      );
      if (!rootsRes.ok) {
        return SyscallResult<OpenActorSessionResult>.failure(rootsRes.error!);
      }
      roots = rootsRes.value!;
    } else {
      roots = ExecutionRoots(
        targetWorkspaceDir: p.normalize(p.absolute(cwd)),
        isTargetDerivedFromAgentHome: false,
      );
    }

    final stateRootDir = roots.isBotMode
        ? roots.stateRootDir
        : p.normalize(p.absolute(roots.targetWorkspaceDir));
    _knownStateRoots.add(stateRootDir);

    if (roots.isBotMode) {
      final homeDir = p.normalize(p.absolute(roots.agentHomeDir!));
      await backgroundJobEngine?.recoverJobsForAgentHome(homeDir);
      eventBus?.publishKernel(
        'kernel.bot_home.attached',
        <String, dynamic>{'agentHomeDir': homeDir},
      );
    }

    final effectivePersonaId =
        roots.isBotMode ? (roots.personaId ?? 'default') : 'mode_a';
    final hasExplicitContext =
        contextId != null && contextId.trim().isNotEmpty;

    final String provisionalSessionId = _nextSessionId();
    final sessionKey = SessionKey(
      personaId: effectivePersonaId,
      contextId: hasExplicitContext
          ? contextId.trim()
          : 'session:$provisionalSessionId',
    );
    final scopedKey = _scopedCanonicalKey(stateRootDir, sessionKey.canonicalKey);

    // 2. If explicit contextId & resume != false, check in-memory then disk snapshot.
    if (hasExplicitContext && resume) {
      final active = _activeByCanonicalKey[scopedKey];
      if (active != null) {
        active.lastActiveAt = _clock().toUtc();
        return SyscallResult<OpenActorSessionResult>.success(
          OpenActorSessionResult(session: active, restored: true),
        );
      }

      final store = SessionSnapshotStore(stateRootDir: stateRootDir);
      final snapRes = await store.loadBySessionKey(sessionKey);
      if (snapRes.ok) {
        final restoreRes = await _materializeAndRegister(
          snapRes.value!,
          requireJjWorkspace: roots.isBotMode,
          customizeConfig: customizeConfig,
        );
        if (!restoreRes.ok) {
          return SyscallResult<OpenActorSessionResult>.failure(
            restoreRes.error!,
          );
        }
        return SyscallResult<OpenActorSessionResult>.success(
          OpenActorSessionResult(session: restoreRes.value!, restored: true),
        );
      } else if (snapRes.error!.reason != 'SESSION_SNAPSHOT_NOT_FOUND') {
        return SyscallResult<OpenActorSessionResult>.failure(snapRes.error!);
      }
    }

    // 3. Create fresh session sharing daemon providerQueue & repoLockRegistry.
    final collector = TrajectoryCollectorHook();
    final isGroupChat = sessionKey.contextId == 'chat:group';
    final baseConfig = KernelBootstrapConfig(
      workspaceHostRoot: roots.targetWorkspaceDir,
      agentHomeDir: roots.agentHomeDir,
      personaId: roots.personaId,
      executionRoots: roots,
      sessionId: provisionalSessionId,
      repoLockRegistry: repoLockRegistry,
      providerExecutionQueue: providerQueue,
      clock: _clock,
      contextReloadIdleThreshold: snapshotIdleReloadThreshold,
      hooks: <SyscallHook>[collector],
      jjExecutable: jjExecutable,
      isGroupChatSession: isGroupChat,
      sessionContextIdProvider: () => sessionKey.contextId,
    );
    final effectiveConfig = _applyCustomizeConfig(baseConfig, customizeConfig);
    final effectiveHooks = effectiveConfig.hooks.contains(collector)
        ? effectiveConfig.hooks
        : <SyscallHook>[collector, ...effectiveConfig.hooks];
    final finalConfig = effectiveConfig.copyWith(hooks: effectiveHooks);

    final KernelBootstrap bootstrap;
    try {
      bootstrap = (bootstrapFactory ?? KernelBootstrap.create)(finalConfig);
    } on KernelBootstrapException catch (e) {
      return SyscallResult<OpenActorSessionResult>.failure(e.error);
    }

    final session = ManagedActorSession(
      sessionId: bootstrap.sessionId,
      sessionUuid: bootstrap.leadAgent.sessionUuid,
      sessionKey: sessionKey,
      bootstrap: bootstrap,
      trajectoryCollector: collector,
      lastActiveAt: _clock().toUtc(),
      modeId: modeId,
      lifecyclePolicy: sessionPolicyResolver?.call(sessionKey, roots) ??
          SessionLifecyclePolicy.interactiveDefault,
    );
    _registerActive(session);
    onSessionMaterialized?.call(session, restored: false);

    return SyscallResult<OpenActorSessionResult>.success(
      OpenActorSessionResult(session: session, restored: false),
    );
  }

  /// Transparently retrieves an active session by [sessionId] or reloads it from disk
  /// if it was previously evicted by [sweepIdleSessions] ([D-815] §3.2).
  Future<SyscallResult<ManagedActorSession>> getOrReloadBySessionId(
    String sessionId, {
    String? hintStateRootDir,
    KernelBootstrapConfig? Function(KernelBootstrapConfig baseConfig)?
        customizeConfig,
  }) async {
    final active = _activeById[sessionId];
    if (active != null) {
      return SyscallResult<ManagedActorSession>.success(active);
    }

    final candidateRoots = <String>[
      if (hintStateRootDir != null && hintStateRootDir.trim().isNotEmpty)
        p.normalize(p.absolute(hintStateRootDir)),
      if (_evictedStateRootBySessionId.containsKey(sessionId))
        _evictedStateRootBySessionId[sessionId]!,
      ..._knownStateRoots,
    ];
    final seenRoots = <String>{};

    for (final root in candidateRoots) {
      if (!seenRoots.add(root)) {
        continue;
      }
      final store = SessionSnapshotStore(stateRootDir: root);
      final snapRes = await store.loadBySessionId(sessionId);
      if (snapRes.ok) {
        return _materializeAndRegister(
          snapRes.value!,
          requireJjWorkspace: snapRes.value!.header.executionRoots.isBotMode,
          customizeConfig: customizeConfig,
        );
      } else if (snapRes.error!.reason != 'SESSION_SNAPSHOT_NOT_FOUND') {
        return SyscallResult<ManagedActorSession>.failure(snapRes.error!);
      }
    }

    return SyscallResult<ManagedActorSession>.failure(
      SyscallError(
        code: SyscallErrorCode.enoent,
        reason: 'SESSION_SNAPSHOT_NOT_FOUND',
        message: 'Session "$sessionId" was not found in memory or on disk.',
        recoverable: false,
      ),
    );
  }

  /// Executes a prompt turn on [sessionId] with concurrent multi-session support,
  /// immediate same-session `ECONFLICT: PROMPT_ALREADY_ACTIVE` exclusion,
  /// automatic snapshot persistence, and `SystemEventBus` (`kernel.session.*`) publication ([D-815], [D-816], [D-817], [D-2504]).
  Future<SyscallResult<ActorTurnExecutionResult>> runPrompt({
    required String sessionId,
    required String userInput,
    List<ImageAttachmentRef> userImages = const <ImageAttachmentRef>[],
    ExecutionPriority? explicitPriority,
    bool hasBoundTask = false,
    String? modelOverride,
    String? reasoningEffortOverride,
    bool hasReasoningEffortOverride = false,
    String? dynamicContextSummary,
    CancellationToken? cancelToken,
    bool suppressLeadingPassStream = false,
    String? hintStateRootDir,
    KernelBootstrapConfig? Function(KernelBootstrapConfig baseConfig)?
        customizeConfig,
  }) async {
    final sessionRes = await getOrReloadBySessionId(
      sessionId,
      hintStateRootDir: hintStateRootDir,
      customizeConfig: customizeConfig,
    );
    if (!sessionRes.ok) {
      return SyscallResult<ActorTurnExecutionResult>.failure(sessionRes.error!);
    }
    final session = sessionRes.value!;

    // Immediate exclusion for same-session concurrent prompts ([D-815] §3.2).
    if (session.isPromptActive) {
      return SyscallResult<ActorTurnExecutionResult>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'PROMPT_ALREADY_ACTIVE',
          message:
              'Session "${session.sessionId}" already has an active prompt running.',
          recoverable: true,
        ),
      );
    }

    final effectivePriority = resolveTurnPriority(
      explicitPriority: explicitPriority,
      sessionKey: session.sessionKey,
      hasBoundTask: hasBoundTask,
      session: session,
    );

    final turnCancelSource = CancellationTokenSource();
    if (cancelToken != null) {
      if (cancelToken.isCancelled) {
        turnCancelSource.cancel(cancelToken.reason ?? 'cancelled');
      } else {
        unawaited(
          cancelToken.onCancel.then((_) {
            turnCancelSource.cancel(cancelToken.reason ?? 'cancelled');
          }),
        );
      }
    }
    final turnCompletion = Completer<void>();
    final resolvedPersonaId = session.bootstrap.executionRoots.isBotMode
        ? (session.bootstrap.executionRoots.personaId ?? 'default')
        : 'mode_a';
    session.isPromptActive = true;
    session.activeTurnCancelSource = turnCancelSource;
    session.activeTurnCompletion = turnCompletion;
    eventBus?.publishKernel(
      'kernel.session.prompt_started',
      <String, dynamic>{
        'sessionId': session.sessionId,
        'personaId': resolvedPersonaId,
        'agentHomeDir': session.bootstrap.executionRoots.agentHomeDir,
        'contextId': session.sessionKey.contextId,
      },
    );

    // Clear prior turn's hook buffers and synchronize per-turn execution limits ([D-1505]).
    session.bootstrap.skillUsageTracker.consumeTurnActivatedSkills();
    session.trajectoryCollector.consumeTurnActivity();
    syncTurnExecutionLimitsForSession(session, hasBoundTask: hasBoundTask);

    try {
      final turnResult = await session.bootstrap.leadAgent.runTurn(
        userInput: userInput,
        userImages: userImages,
        dynamicContextSummary: dynamicContextSummary,
        modelOverride: modelOverride,
        reasoningEffortOverride: reasoningEffortOverride,
        hasReasoningEffortOverride: hasReasoningEffortOverride,
        cancelToken: turnCancelSource.token,
        executionPriority: effectivePriority,
        suppressLeadingPassStream: suppressLeadingPassStream,
      );

      session.lastActiveAt = _clock().toUtc();

      // When a round-robin `[PASS]` intent check was suppressed and rolled back,
      // skip snapshot persistence and retrospective buffer accumulation ([D-1407]).
      if (turnResult.suppressedPass) {
        session.bootstrap.skillUsageTracker.consumeTurnActivatedSkills();
        session.trajectoryCollector.consumeTurnActivity();
        return SyscallResult<ActorTurnExecutionResult>.success(
          ActorTurnExecutionResult(
            session: session,
            turnResult: turnResult,
            effectivePriority: effectivePriority,
          ),
        );
      }

      if (turnResult.isSuspended) {
        session.suspendState = SessionSuspendState(
          suspended: true,
          stopReasonDetail: turnResult.stopReason,
          pendingInput: turnResult.pendingInput,
          blockReport: turnResult.blockReport,
        );
      } else {
        session.suspendState = SessionSuspendState(
          suspended: false,
          stopReasonDetail: turnResult.stopReason,
        );
      }

      // Persist snapshot at turn boundary for Bot mode, card-bound (including Mode A),
      // or suspended sessions ([D-815], [D-817], [D-1507]).
      if (session.bootstrap.executionRoots.isBotMode ||
          session.lifecyclePolicy.forcePersistSnapshotOnTurnEnd ||
          session.isSuspended) {
        await saveSessionSnapshot(session);
      }

      final activatedSkills =
          session.bootstrap.skillUsageTracker.consumeTurnActivatedSkills();
      final activity = session.trajectoryCollector.consumeTurnActivity();

      // Fetch non-destructive `jj diff --stat` if edited files exist in a jj repo.
      var jjDiffStat = '';
      if (activity.editedFiles.isNotEmpty &&
          Directory(p.join(session.bootstrap.workspaceHostRoot, '.jj'))
              .existsSync()) {
        jjDiffStat = await _readDiffStatSafe(session.bootstrap.workspaceHostRoot);
      }

      // Normalize per-turn trajectory telemetry through the unified TrajectoryAccumulator ([D-1313]).
      final turnTrajectory = TrajectoryAccumulator(
        initialUserPrompt: userInput,
        firstTurnIndex: turnResult.turnIndex,
      )..addTurn(
          turnIndex: turnResult.turnIndex,
          finalResponse: turnResult.finalText,
          overwriteFinalResponseIfEmpty: true,
          outcome: turnResult.ok ? 'succeeded' : 'failed',
          activatedSkills: activatedSkills,
          frictionEvents: activity.frictionEvents,
          editedFiles: activity.editedFiles,
          jjDiffStat: jjDiffStat,
        );

      if (session.lifecyclePolicy.deferImmediateTurnLearning) {
        // Generic deferred-learning path ([D-2007]): deliver the captured
        // trajectory to the policy callback and suppress immediate telemetry /
        // idle retrospective scheduling until the supervisor confirms.
        final captured = CapturedTurnTrajectory(
          sessionKey: session.sessionKey,
          personaId: session.bootstrap.executionRoots.isBotMode
              ? (session.bootstrap.executionRoots.personaId ?? 'default')
              : 'mode_a',
          sessionId: session.sessionId,
          turnIndex: turnResult.turnIndex,
          userInput: userInput,
          finalResponse: turnTrajectory.finalResponseSummary,
          succeeded: turnResult.ok,
          suspended: turnResult.isSuspended,
          activatedSkills: turnTrajectory.activatedSkills,
          frictionEvents: turnTrajectory.frictionEvents,
          editedFiles: turnTrajectory.editedFiles,
          jjDiffStat: turnTrajectory.jjDiffStat,
        );
        session.lifecyclePolicy.onTurnTrajectoryCaptured?.call(captured);
      } else {
        eventBus?.publishKernel(
          'kernel.session.turn_settled',
          <String, dynamic>{
            'agentHomeDir': session.bootstrap.executionRoots.agentHomeDir,
            'personaId': resolvedPersonaId,
            'sessionId': session.sessionId,
            'contextId': session.sessionKey.contextId,
            'turnIndex': turnResult.turnIndex,
            'userInput': userInput,
            'finalResponse': turnTrajectory.finalResponseSummary,
            'succeeded': turnResult.ok,
            'suspended': turnResult.isSuspended,
            'toolCallsExecuted': turnResult.toolCallsExecuted,
            'mutatingOrExecCount': activity.mutatingOrExecCount,
            'activatedSkills': turnTrajectory.activatedSkills
                .map((s) => s.toJson())
                .toList(growable: false),
            'frictionEvents': turnTrajectory.frictionEvents
                .map((e) => e.toJson())
                .toList(growable: false),
            'editedFiles': turnTrajectory.editedFiles,
            'jjDiffStat': turnTrajectory.jjDiffStat,
          },
        );
        await backgroundJobEngine?.drainTrackedTasks();
      }

      return SyscallResult<ActorTurnExecutionResult>.success(
        ActorTurnExecutionResult(
          session: session,
          turnResult: turnResult,
          effectivePriority: effectivePriority,
        ),
      );
    } finally {
      session.isPromptActive = false;
      session.activeTurnCancelSource = null;
      if (identical(session.activeTurnCompletion, turnCompletion)) {
        session.activeTurnCompletion = null;
      }
      if (!turnCompletion.isCompleted) {
        turnCompletion.complete();
      }
    }
  }

  /// Resumes a suspended session across daemon restarts (`_fm_agent_os/session_resume`; [D-817] §5.4, `TA-04`).
  Future<SyscallResult<ActorTurnExecutionResult>> resumeSession({
    String? cwd,
    String? agentHomeDir,
    String? sessionId,
    String? personaId,
    String? contextId,
    required String answerText,
    String? selectedOption,
    String? modelOverride,
    String? reasoningEffortOverride,
    bool hasReasoningEffortOverride = false,
    ExecutionPriority? explicitPriority,
    CancellationToken? cancelToken,
    KernelBootstrapConfig? Function(KernelBootstrapConfig baseConfig)?
        customizeConfig,
  }) async {
    final trimmedAnswer = answerText.trim();
    final trimmedOption = selectedOption?.trim() ?? '';
    if (trimmedAnswer.isEmpty && trimmedOption.isEmpty) {
      return const SyscallResult<ActorTurnExecutionResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'EMPTY_RESUME_ANSWER',
          message: 'Resume requires a non-empty answerText or selectedOption.',
          recoverable: true,
        ),
      );
    }

    final hasSessionId = sessionId != null && sessionId.trim().isNotEmpty;
    final hasContextId = contextId != null && contextId.trim().isNotEmpty;
    if (!hasSessionId && !hasContextId) {
      return const SyscallResult<ActorTurnExecutionResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'MISSING_RESUME_TARGET',
          message: 'Either sessionId or contextId must be provided to resume.',
          recoverable: true,
        ),
      );
    }

    final rawStateRoot =
        (agentHomeDir != null && agentHomeDir.trim().isNotEmpty)
            ? agentHomeDir.trim()
            : (cwd != null && cwd.trim().isNotEmpty ? cwd.trim() : null);
    final normalizedStateRoot =
        rawStateRoot == null ? null : p.normalize(p.absolute(rawStateRoot));

    // 1. Check if already in memory first.
    ManagedActorSession? session;
    if (hasSessionId) {
      session = _activeById[sessionId.trim()];
    } else if (hasContextId) {
      final key = SessionKey(
        personaId: (personaId != null && personaId.trim().isNotEmpty)
            ? personaId.trim()
            : 'default',
        contextId: contextId.trim(),
      );
      session = getActiveByKey(key, stateRootDir: normalizedStateRoot);
    }

    // 2. If not in memory, load from disk snapshot store.
    if (session == null) {
      if (normalizedStateRoot == null) {
        return const SyscallResult<ActorTurnExecutionResult>.failure(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'SESSION_SNAPSHOT_NOT_FOUND',
            message:
                'No cwd or agentHomeDir provided to locate persisted session snapshot.',
            recoverable: false,
          ),
        );
      }
      final store = SessionSnapshotStore(stateRootDir: normalizedStateRoot);
      final SyscallResult<SessionSnapshot> snapRes;
      if (hasSessionId) {
        snapRes = await store.loadBySessionId(sessionId.trim());
      } else {
        final key = SessionKey(
          personaId: (personaId != null && personaId.trim().isNotEmpty)
              ? personaId.trim()
              : 'default',
          contextId: contextId!.trim(),
        );
        snapRes = await store.loadBySessionKey(key);
      }
      if (!snapRes.ok) {
        return SyscallResult<ActorTurnExecutionResult>.failure(snapRes.error!);
      }

      final snapshot = snapRes.value!;
      if (!snapshot.header.suspendState.suspended) {
        return SyscallResult<ActorTurnExecutionResult>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'SESSION_NOT_SUSPENDED',
            message:
                'Session "${snapshot.header.sessionId}" is not in a suspended state.',
            recoverable: false,
          ),
        );
      }

      final materializeRes = await _materializeAndRegister(
        snapshot,
        requireJjWorkspace: true,
        customizeConfig: customizeConfig,
      );
      if (!materializeRes.ok) {
        return SyscallResult<ActorTurnExecutionResult>.failure(
          materializeRes.error!,
        );
      }
      session = materializeRes.value!;
    } else {
      // Already in memory: verify workspace health and suspended state.
      final wsErr = _snapshotMapper.validateResumeWorkspace(
        session.bootstrap.workspaceHostRoot,
        requireJjWorkspace: true,
      );
      if (wsErr != null) {
        return SyscallResult<ActorTurnExecutionResult>.failure(wsErr);
      }
      if (!session.isSuspended) {
        return SyscallResult<ActorTurnExecutionResult>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'SESSION_NOT_SUSPENDED',
            message:
                'Session "${session.sessionId}" is not in a suspended state.',
            recoverable: false,
          ),
        );
      }
      if (session.isPromptActive) {
        return SyscallResult<ActorTurnExecutionResult>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'PROMPT_ALREADY_ACTIVE',
            message:
                'Session "${session.sessionId}" already has an active prompt running.',
            recoverable: true,
          ),
        );
      }
    }

    // 3. Build structured resume user input and clear suspendState.
    final requestId = session.pendingInput?.requestId ??
        session.blockReport?.reportId ??
        'suspended';
    final buf = StringBuffer('[Resume Answer to $requestId]');
    if (trimmedOption.isNotEmpty) {
      buf.write('\nSelected option: $trimmedOption');
    }
    if (trimmedAnswer.isNotEmpty) {
      buf.write('\n$trimmedAnswer');
    }

    session.suspendState = const SessionSuspendState(suspended: false);

    return runPrompt(
      sessionId: session.sessionId,
      userInput: buf.toString(),
      modelOverride: modelOverride,
      reasoningEffortOverride: reasoningEffortOverride,
      hasReasoningEffortOverride: hasReasoningEffortOverride,
      explicitPriority: explicitPriority,
      cancelToken: cancelToken,
      customizeConfig: customizeConfig,
    );
  }

  /// Cancels an active turn on [sessionId] if running ([D-815] §3.2).
  bool cancelPrompt(String sessionId, [String reason = 'session/cancel']) {
    final session = _activeById[sessionId];
    final source = session?.activeTurnCancelSource;
    if (source == null || source.token.isCancelled) {
      return false;
    }
    source.cancel(reason);
    return true;
  }

  /// Persists the complete state (including all 7 monotonic counters, `PageTable`,
  /// `JjTxContext`, `QuotaConsumption`, and `suspendState`) of [session] to disk ([D-817] §5.3).
  Future<String> saveSessionSnapshot(ManagedActorSession session) async {
    final snapshot = _snapshotMapper.buildSnapshotFromSession(session);
    return _persistSnapshot(
      stateRootDir: session.stateRootDir,
      snapshot: snapshot,
      redactor: session.bootstrap.redactor,
    );
  }

  /// Synchronizes [session]'s `leadAgent.maxStepsPerTurn` and `pcb.quota.maxSyscallCountPerTurn`
  /// from [turnExecutionLimitsProvider] (or `leadAgent.maxStepsPerTurnProvider` if configured)
  /// immediately before a turn starts or after a bound task restores ([D-1505]).
  void syncTurnExecutionLimitsForSession(
    ManagedActorSession session, {
    bool hasBoundTask = false,
  }) {
    final provider = turnExecutionLimitsProvider;
    if (provider != null) {
      final limits = provider(session, hasBoundTask: hasBoundTask);
      session.bootstrap.syncTurnExecutionLimits(
        effectiveMaxSteps: limits.effectiveMaxSteps,
        minSyscallsPerTurn: limits.minSyscallsPerTurn,
      );
      return;
    }
    final stepProvider = session.bootstrap.leadAgent.maxStepsPerTurnProvider;
    if (stepProvider != null) {
      final effectiveSteps = stepProvider();
      session.bootstrap.syncTurnExecutionLimits(
        effectiveMaxSteps: effectiveSteps,
        minSyscallsPerTurn: session.bootstrap.pcb.quota.maxSyscallCountPerTurn,
      );
    }
  }

  /// Captures a workspace-bound [SessionSnapshot] from [sourceSession] while explicitly
  /// binding the isolated task workspace ([workspaceName], [workspaceRoot], [workingChangeId])
  /// and [targetSessionKey] under [targetStateRootDir] ([D-1507] §2.3, `RV-004`; generic name [D-2007]).
  Future<String> saveWorkspaceBoundSnapshotFromSession({
    required ManagedActorSession sourceSession,
    required String targetStateRootDir,
    required SessionKey targetSessionKey,
    required String workspaceName,
    required String workspaceRoot,
    String? workingChangeId,
  }) async {
    final b = sourceSession.bootstrap;
    final normStateRoot = p.normalize(p.absolute(targetStateRootDir));
    final normWsRoot = p.normalize(p.absolute(workspaceRoot));
    final effectiveRoots = b.executionRoots.isBotMode
        ? ExecutionRoots(
            targetWorkspaceDir: normWsRoot,
            agentHomeDir: b.executionRoots.agentHomeDir,
            personaId: b.executionRoots.personaId,
            isTargetDerivedFromAgentHome: false,
          )
        : ExecutionRoots(
            targetWorkspaceDir: normWsRoot,
            isTargetDerivedFromAgentHome: false,
          );
    final jjTxCopy = JjTxContext.fromJson(b.pcb.jjContext.toJson());
    final cleanWorkingId = workingChangeId?.trim();
    if (cleanWorkingId != null && cleanWorkingId.isNotEmpty) {
      jjTxCopy.workingChangeId = cleanWorkingId;
      jjTxCopy.anchorWorkingChangeId ??= cleanWorkingId;
    }

    // Evict any stale in-memory session bound to the same targetSessionKey so
    // the next `openOrRestoreSession` materializes directly from this snapshot.
    final scopedKey =
        _scopedCanonicalKey(normStateRoot, targetSessionKey.canonicalKey);
    final existing = _activeByCanonicalKey[scopedKey];
    if (existing != null && !identical(existing, sourceSession)) {
      _unregisterActive(existing);
      await existing.bootstrap.dispose();
    }

    final snapshot = _snapshotMapper.buildSnapshotFromSession(
      sourceSession,
      overrideKey: targetSessionKey,
      overrideExecutionRoots: effectiveRoots,
      overrideWorkspaceName: workspaceName,
      overrideWorkspaceRoot: normWsRoot,
      overrideJjTxContext: jjTxCopy,
      overrideSuspendState: const SessionSuspendState(suspended: false),
    );
    return _persistSnapshot(
      stateRootDir: normStateRoot,
      snapshot: snapshot,
      redactor: b.redactor,
    );
  }

  /// Evicts idle sessions whose `lastActiveAt` exceeds [sessionIdleEvictThreshold]
  /// (and have no active prompt or running child processes) to disk ([D-815] §3.2, `TA-03`).
  Future<List<String>> sweepIdleSessions() async {
    final nowUtc = _clock().toUtc();
    final toEvict = <ManagedActorSession>[];

    for (final session in _activeById.values) {
      if (session.isPromptActive || session.activeChildCount > 0) {
        continue;
      }
      if (nowUtc.difference(session.lastActiveAt) >=
          sessionIdleEvictThreshold) {
        toEvict.add(session);
      }
    }

    final evictedIds = <String>[];
    for (final session in toEvict) {
      await _publishSessionEvicted(session, reason: 'idle_evict');
      await saveSessionSnapshot(session);
      _unregisterActive(session);
      _evictedStateRootBySessionId[session.sessionId] = session.stateRootDir;
      await session.bootstrap.dispose();
      evictedIds.add(session.sessionId);
    }
    return evictedIds;
  }

  /// Applies newly learned/updated skills to all active sessions matching ([agentHomeDir], [personaId])
  /// without mutating Segment 0 ([D-805], [D-806], [D-811]).
  void applyLearnedSkillsToActiveSessions(
    String agentHomeDir,
    String personaId,
    List<SkillManifest> learnedSkills, {
    String? growthNotice,
  }) {
    final normTargetCmp =
        WorkspaceScopedRegistry.normalizePathKey(agentHomeDir);

    for (final session in _activeById.values) {
      final roots = session.bootstrap.executionRoots;
      if (!roots.isBotMode || roots.agentHomeDir == null) {
        continue;
      }
      final sessionHomeCmp =
          WorkspaceScopedRegistry.normalizePathKey(roots.agentHomeDir!);
      final sessionPersona = roots.personaId ?? 'default';

      if (sessionHomeCmp != normTargetCmp || sessionPersona != personaId) {
        continue;
      }
      if (learnedSkills.isNotEmpty) {
        for (final skill in learnedSkills) {
          session.bootstrap.applyLiveLearnedSkill(skill);
        }
      } else if (growthNotice != null && growthNotice.trim().isNotEmpty) {
        session.bootstrap.markPendingContextUpdates(growthNotice: growthNotice);
      }
    }
  }

  /// Reloads context & skill registries on active sessions matching [agentHomeDir]
  /// (and optional [personaId]; `'shared'` or `null` refreshes all personas in that Bot Home)
  /// after `growth_revert` or `skill_promote_shared` ([D-913] §5.2–§5.3, `RV-005`).
  int reloadActiveSessionsForBotHome(
    String agentHomeDir, {
    String? personaId,
    String? growthNotice,
  }) {
    final normTargetCmp =
        WorkspaceScopedRegistry.normalizePathKey(agentHomeDir);
    final cleanPersona = personaId?.trim();
    final matchAllPersonas = cleanPersona == null ||
        cleanPersona.isEmpty ||
        cleanPersona.toLowerCase() == 'shared';

    var updatedCount = 0;
    for (final session in _activeById.values) {
      final roots = session.bootstrap.executionRoots;
      if (!roots.isBotMode || roots.agentHomeDir == null) {
        continue;
      }
      final sessionHomeCmp =
          WorkspaceScopedRegistry.normalizePathKey(roots.agentHomeDir!);
      if (sessionHomeCmp != normTargetCmp) {
        continue;
      }
      final sessionPersona = roots.personaId ?? 'default';
      if (!matchAllPersonas &&
          sessionPersona.toLowerCase() != cleanPersona.toLowerCase()) {
        continue;
      }

      if (session.isPromptActive) {
        session.bootstrap.markPendingContextUpdates(growthNotice: growthNotice);
      } else {
        session.bootstrap.reloadContext();
        if (growthNotice != null && growthNotice.trim().isNotEmpty) {
          session.bootstrap.markPendingContextUpdates(
            growthNotice: growthNotice,
          );
        }
      }
      updatedCount += 1;
    }
    return updatedCount;
  }

  /// Returns `true` when any active in-memory session for ([agentHomeDir], [personaId])
  /// currently has a prompt turn running ([D-1405]).
  bool hasActivePromptForPersona(String agentHomeDir, String personaId) {
    final normTargetCmp =
        WorkspaceScopedRegistry.normalizePathKey(agentHomeDir);
    final lowerPersona = personaId.trim().toLowerCase();

    for (final session in _activeById.values) {
      final roots = session.bootstrap.executionRoots;
      if (!roots.isBotMode || roots.agentHomeDir == null) {
        continue;
      }
      final sessionHomeCmp =
          WorkspaceScopedRegistry.normalizePathKey(roots.agentHomeDir!);
      final sessionPersona = (roots.personaId ?? 'default').toLowerCase();
      if (sessionHomeCmp == normTargetCmp &&
          sessionPersona == lowerPersona &&
          session.isPromptActive) {
        return true;
      }
    }
    return false;
  }

  /// Closes and evicts all idle in-memory sessions matching ([agentHomeDir], [personaId])
  /// (used after archiving/deleting a persona profile; [D-1405]).
  Future<int> evictIdleSessionsForPersona(
    String agentHomeDir,
    String personaId,
  ) async {
    final normTargetCmp =
        WorkspaceScopedRegistry.normalizePathKey(agentHomeDir);
    final lowerPersona = personaId.trim().toLowerCase();

    final matching = <ManagedActorSession>[];
    for (final session in _activeById.values) {
      if (session.isPromptActive) {
        continue;
      }
      final roots = session.bootstrap.executionRoots;
      if (!roots.isBotMode || roots.agentHomeDir == null) {
        continue;
      }
      final sessionHomeCmp =
          WorkspaceScopedRegistry.normalizePathKey(roots.agentHomeDir!);
      final sessionPersona = (roots.personaId ?? 'default').toLowerCase();
      if (sessionHomeCmp == normTargetCmp && sessionPersona == lowerPersona) {
        matching.add(session);
      }
    }

    for (final session in matching) {
      await _publishSessionEvicted(session, reason: 'persona_evict');
      _unregisterActive(session);
      await session.bootstrap.dispose();
    }
    return matching.length;
  }

  /// Resets chat session context and persisted snapshots for one persona or all
  /// personas sharing [contextId] under [stateRootDir] ([D-2113]).
  Future<SyscallResult<ChatSessionResetResult>> resetChatSessions({
    required String stateRootDir,
    required String contextId,
    String? personaId,
    bool allPersonas = false,
  }) async {
    final trimmedContext = contextId.trim();
    if (trimmedContext.isEmpty) {
      return const SyscallResult<ChatSessionResetResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_ARGS',
          message: 'contextId must not be empty.',
          recoverable: true,
        ),
      );
    }
    final trimmedPersona = personaId?.trim();
    if (!allPersonas && (trimmedPersona == null || trimmedPersona.isEmpty)) {
      return const SyscallResult<ChatSessionResetResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_ARGS',
          message: 'personaId is required when allPersonas is false.',
          recoverable: true,
        ),
      );
    }

    final targetRootKey =
        WorkspaceScopedRegistry.normalizePathKey(stateRootDir);
    final lowerPersona = trimmedPersona?.toLowerCase();
    final matching = <ManagedActorSession>[];
    for (final session in _activeById.values) {
      if (WorkspaceScopedRegistry.normalizePathKey(session.stateRootDir) !=
          targetRootKey) {
        continue;
      }
      if (session.sessionKey.contextId != trimmedContext) {
        continue;
      }
      if (!allPersonas &&
          session.sessionKey.personaId.toLowerCase() != lowerPersona) {
        continue;
      }
      matching.add(session);
    }

    final busy = matching
        .where((s) => s.isPromptActive || s.activeChildCount > 0)
        .toList(growable: false);
    if (busy.isNotEmpty) {
      return SyscallResult<ChatSessionResetResult>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'CHAT_PROMPT_ACTIVE',
          message:
              'Active chat session(s) must be cancelled before starting a new session.',
          recoverable: true,
          details: <String, dynamic>{
            'sessionIds': busy.map((s) => s.sessionId).toList(growable: false),
            'personas': busy
                .map((s) => s.sessionKey.personaId)
                .toSet()
                .toList(growable: false),
          },
        ),
      );
    }

    final evicted = <String>[];
    for (final session in matching) {
      await _publishSessionEvicted(session, reason: 'chat_reset');
      _unregisterActive(session);
      _evictedStateRootBySessionId.remove(session.sessionId);
      await session.bootstrap.dispose();
      evicted.add(session.sessionId);
    }

    var deletedSnapshots = 0;
    final store = SessionSnapshotStore(stateRootDir: stateRootDir);
    if (allPersonas) {
      deletedSnapshots = await store.deleteByContextId(trimmedContext);
    } else {
      final deleted = await store.deleteBySessionKey(
        SessionKey(personaId: trimmedPersona!, contextId: trimmedContext),
      );
      if (deleted) {
        deletedSnapshots = 1;
      }
    }

    return SyscallResult<ChatSessionResetResult>.success(
      ChatSessionResetResult(
        evictedSessionIds: List<String>.unmodifiable(evicted),
        deletedSnapshotCount: deletedSnapshots,
        matchedActiveSession: matching.isNotEmpty,
      ),
    );
  }

  /// Resets a single chat session identified by [sessionId] ([D-2115]).
  Future<SyscallResult<ChatSessionResetResult>> resetChatSessionBySessionId({
    required String sessionId,
    required String stateRootDir,
  }) async {
    final trimmedId = sessionId.trim();
    if (trimmedId.isEmpty) {
      return const SyscallResult<ChatSessionResetResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_ARGS',
          message: 'sessionId must not be empty.',
          recoverable: true,
        ),
      );
    }
    final active = _activeById[trimmedId];
    final store = SessionSnapshotStore(stateRootDir: stateRootDir);
    if (active == null) {
      final deleted = await store.deleteBySessionId(trimmedId);
      return SyscallResult<ChatSessionResetResult>.success(
        ChatSessionResetResult(
          evictedSessionIds: const <String>[],
          deletedSnapshotCount: deleted ? 1 : 0,
          matchedActiveSession: false,
        ),
      );
    }
    if (active.isPromptActive || active.activeChildCount > 0) {
      return SyscallResult<ChatSessionResetResult>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'CHAT_PROMPT_ACTIVE',
          message:
              'Active chat session "$trimmedId" must be cancelled before starting a new session.',
          recoverable: true,
          details: <String, dynamic>{
            'sessionIds': <String>[trimmedId],
            'personas': <String>[active.sessionKey.personaId],
          },
        ),
      );
    }
    await _publishSessionEvicted(active, reason: 'chat_reset');
    _unregisterActive(active);
    _evictedStateRootBySessionId.remove(active.sessionId);
    await active.bootstrap.dispose();
    final deleted = await store.deleteBySessionKey(active.sessionKey);
    return SyscallResult<ChatSessionResetResult>.success(
      ChatSessionResetResult(
        evictedSessionIds: <String>[active.sessionId],
        deletedSnapshotCount: deleted ? 1 : 0,
        matchedActiveSession: true,
      ),
    );
  }

  /// Cleanly re-bootstraps chat sessions for a dynamic `cwd` / `botHome` switch while
  /// preserving portable conversation turns (purging stale old-repo `/workspace/...` Clean Pages)
  /// and leaving all running `card:*` sessions untouched on their isolated `card.workspaceRoot` ([D-1409]).
  Future<SyscallResult<RebindChatWorkspaceResult>> rebindChatSessionsWorkspace({
    required String newCwd,
    String? newAgentHomeDir,
    bool detachBotHome = false,
    bool initJjIfMissing = false,
    bool cancelActiveChat = false,
    String? primarySessionId,
    String? targetPersonaId,
    bool Function()? hasActiveBotJobsCheck,
    KernelBootstrapConfig? Function(KernelBootstrapConfig baseConfig)?
        customizeConfig,
  }) {
    return _rebindService.rebind(
      newCwd: newCwd,
      newAgentHomeDir: newAgentHomeDir,
      detachBotHome: detachBotHome,
      initJjIfMissing: initJjIfMissing,
      cancelActiveChat: cancelActiveChat,
      primarySessionId: primarySessionId,
      targetPersonaId: targetPersonaId,
      hasActiveBotJobsCheck: hasActiveBotJobsCheck,
      getActiveSessions: () => _activeById.values.toList(growable: false),
      getActiveById: (id) => _activeById[id],
      cancelPrompt: cancelPrompt,
      saveSessionSnapshot: saveSessionSnapshot,
      registerActive: _registerActive,
      unregisterActive: _unregisterActive,
      recordEvictedStateRoot: (sessionId, stateRootDir) {
        _evictedStateRootBySessionId[sessionId] = stateRootDir;
      },
      applyCustomizeConfig: (baseConfig) =>
          _applyCustomizeConfig(baseConfig, customizeConfig),
      onSessionMaterialized: onSessionMaterialized,
    );
  }

  /// Saves snapshots for active persistent sessions and disposes all in-memory runtimes.
  Future<void> dispose() async {
    final sessions = List<ManagedActorSession>.from(_activeById.values);
    for (final session in sessions) {
      cancelPrompt(session.sessionId, 'ActorSessionManager.dispose');
      if (session.bootstrap.executionRoots.isBotMode || session.isSuspended) {
        try {
          await saveSessionSnapshot(session);
        } catch (_) {
          // Best-effort snapshot persistence on shutdown.
        }
      }
      _unregisterActive(session);
      await session.bootstrap.dispose();
    }
  }

  Future<String> _persistSnapshot({
    required String stateRootDir,
    required SessionSnapshot snapshot,
    required SecretRedactor redactor,
  }) {
    final store = SessionSnapshotStore(
      stateRootDir: stateRootDir,
      defaultRedactor: redactor,
    );
    final lockKey = WorkspaceScopedRegistry.normalizePathKey(stateRootDir);
    final mutex = _snapshotLocksByStateRoot.getOrCreate(
      lockKey,
      AsyncMutex.new,
    );
    return mutex.synchronized(() => store.save(snapshot, redactor: redactor));
  }

  Future<SyscallResult<ManagedActorSession>> _materializeAndRegister(
    SessionSnapshot snapshot, {
    required bool requireJjWorkspace,
    KernelBootstrapConfig? Function(KernelBootstrapConfig baseConfig)?
        customizeConfig,
  }) async {
    final res = await _snapshotMapper.materializeFromSnapshot(
      snapshot: snapshot,
      requireJjWorkspace: requireJjWorkspace,
      repoLockRegistry: repoLockRegistry,
      providerQueue: providerQueue,
      snapshotIdleReloadThreshold: snapshotIdleReloadThreshold,
      jjExecutable: jjExecutable,
      applyCustomizeConfig: (baseConfig) =>
          _applyCustomizeConfig(baseConfig, customizeConfig),
      bootstrapFactory: bootstrapFactory,
    );
    if (!res.ok) {
      return res;
    }
    final session = res.value!;
    // Apply the resolver policy on restore as well as on fresh creation ([D-2007]).
    // `SessionSnapshotMapper` constructs sessions with the interactive default,
    // so overwrite `lifecyclePolicy` here (the field is intentionally mutable).
    session.lifecyclePolicy = sessionPolicyResolver?.call(
          session.sessionKey,
          session.bootstrap.executionRoots,
        ) ??
        SessionLifecyclePolicy.interactiveDefault;
    _registerActive(session);
    _evictedStateRootBySessionId.remove(session.sessionId);
    onSessionMaterialized?.call(session, restored: true);
    return res;
  }

  KernelBootstrapConfig _applyCustomizeConfig(
    KernelBootstrapConfig baseConfig,
    KernelBootstrapConfig? Function(KernelBootstrapConfig baseConfig)?
        perCallCustomize,
  ) {
    final afterDefault =
        defaultCustomizeConfig?.call(baseConfig) ?? baseConfig;
    return perCallCustomize?.call(afterDefault) ?? afterDefault;
  }

  Future<String> _readDiffStatSafe(String workspaceRoot) async {
    try {
      final mutex = repoLockRegistry.mutexForWorkspace(workspaceRoot);
      final runner = JjCliRunner(jjExecutable: jjExecutable);
      return await mutex.synchronized(() async {
        final res = await runner.diffStat(
          workingDirectory: workspaceRoot,
          ignoreWorkingCopy: true,
        );
        return res.ok ? res.value! : '';
      });
    } on Object {
      return '';
    }
  }

  Future<void> _publishSessionEvicted(
    ManagedActorSession session, {
    required String reason,
  }) async {
    eventBus?.publishKernel(
      'kernel.session.evicted',
      <String, dynamic>{
        'sessionId': session.sessionId,
        'personaId': session.bootstrap.executionRoots.isBotMode
            ? (session.bootstrap.executionRoots.personaId ?? 'default')
            : 'mode_a',
        'agentHomeDir': session.bootstrap.executionRoots.agentHomeDir,
        'reason': reason,
      },
    );
    await backgroundJobEngine?.drainTrackedTasks();
  }

  void _registerActive(ManagedActorSession session) {
    _activeById[session.sessionId] = session;
    final scoped = _scopedCanonicalKey(
      session.stateRootDir,
      session.sessionKey.canonicalKey,
    );
    _activeByCanonicalKey[scoped] = session;
    _knownStateRoots.add(session.stateRootDir);
  }

  void _unregisterActive(ManagedActorSession session) {
    _activeById.remove(session.sessionId);
    final scoped = _scopedCanonicalKey(
      session.stateRootDir,
      session.sessionKey.canonicalKey,
    );
    if (identical(_activeByCanonicalKey[scoped], session)) {
      _activeByCanonicalKey.remove(scoped);
    }
  }

  String _nextSessionId() {
    _sessionSeq += 1;
    final rand = Random.secure()
        .nextInt(0xFFFF)
        .toRadixString(16)
        .padLeft(4, '0');
    return 'sess_${_sessionSeq}_$rand';
  }

  static String _scopedCanonicalKey(String stateRootDir, String canonicalKey) {
    final rootKey = WorkspaceScopedRegistry.normalizePathKey(stateRootDir);
    return '$rootKey::$canonicalKey';
  }
}
