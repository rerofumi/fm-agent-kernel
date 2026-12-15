import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import 'background_job_scheduler.dart';
import 'board/board_coordinator.dart';
import 'board/shared_board_coordinator.dart';
import 'kernel_bootstrap.dart';
import 'process_runner.dart';
import 'skill_usage_tracker_hook.dart';
import 'trajectory_distiller.dart';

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

/// Trajectory snapshot captured at the end of a `card:*` session turn while deferring
/// skill telemetry updates and retrospective jobs until board transition confirmation ([D-911] §3.1).
class CardTurnTrajectoryRecord {
  CardTurnTrajectoryRecord({
    required this.cardId,
    required this.personaId,
    required this.isReviewSession,
    required this.sessionId,
    required this.turnIndex,
    required this.userInput,
    required this.finalResponse,
    required this.succeeded,
    required this.suspended,
    List<ActivatedSkillRecord> activatedSkills = const <ActivatedSkillRecord>[],
    List<TrajectoryFrictionEvent> frictionEvents =
        const <TrajectoryFrictionEvent>[],
    List<String> editedFiles = const <String>[],
    this.jjDiffStat = '',
  })  : activatedSkills = List<ActivatedSkillRecord>.unmodifiable(activatedSkills),
        frictionEvents = List<TrajectoryFrictionEvent>.unmodifiable(frictionEvents),
        editedFiles = List<String>.unmodifiable(editedFiles);

  final String cardId;
  final String personaId;
  final bool isReviewSession;
  final String sessionId;
  final int turnIndex;
  final String userInput;
  final String finalResponse;
  final bool succeeded;
  final bool suspended;
  final List<ActivatedSkillRecord> activatedSkills;
  final List<TrajectoryFrictionEvent> frictionEvents;
  final List<String> editedFiles;
  final String jjDiffStat;
}

/// Resolved resume coordinates for `board_answer_input` across both Mode B/C and Mode A ([D-912], `RV-005`).
class CardResumeTarget {
  const CardResumeTarget({
    required this.personaId,
    required this.contextId,
    required this.cwd,
    required this.agentHomeDir,
    required this.stateRootDir,
  });

  final String personaId;
  final String contextId;
  final String cwd;
  final String? agentHomeDir;
  final String stateRootDir;
}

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
    required List<String> preservedCardSessionIds,
  })  : evictedIdleSessionIds = List<String>.unmodifiable(evictedIdleSessionIds),
        preservedCardSessionIds =
            List<String>.unmodifiable(preservedCardSessionIds);

  final String cwd;
  final String? agentHomeDir;
  final ManagedActorSession? reboundPrimarySession;
  final List<String> evictedIdleSessionIds;
  final int purgedCleanPageCount;
  final List<String> preservedCardSessionIds;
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
    SessionSuspendState? suspendState,
  })  : lastActiveAt = lastActiveAt.toUtc(),
        suspendState =
            suspendState ?? const SessionSuspendState(suspended: false);

  final String sessionId;
  final String sessionUuid;
  final SessionKey sessionKey;
  final KernelBootstrap bootstrap;
  final TrajectoryCollectorHook trajectoryCollector;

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

  /// Whether this session is bound to a Kanban board card (`'card:<cardId>'` or `'card:<cardId>:review'`; [D-911]).
  bool get isCardBoundSession => sessionKey.contextId.startsWith('card:');

  /// Whether this session is an automated independent review session (`'card:<cardId>:review'`).
  bool get isCardReviewSession =>
      sessionKey.contextId.startsWith('card:') &&
      sessionKey.contextId.endsWith(':review');

  /// Extracts `<cardId>` when [isCardBoundSession] is `true`, otherwise `null`.
  String? get boundCardId {
    if (!isCardBoundSession) {
      return null;
    }
    var rest = sessionKey.contextId.substring('card:'.length);
    if (rest.endsWith(':review')) {
      rest = rest.substring(0, rest.length - ':review'.length);
    }
    final trimmed = rest.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}

/// Daemon-wide resident actor session manager supporting `SessionKey(personaId, contextId)`,
/// concurrent multi-session execution, immediate same-session exclusion, Clock DI idle eviction
/// & transparent reload, and lossless daemon-restart Suspend / Resume ([D-815], [D-816], [D-817], [D-910], [D-911]).
class ActorSessionManager {
  ActorSessionManager({
    required this.providerQueue,
    required this.repoLockRegistry,
    required this.jobScheduler,
    DateTime Function()? clock,
    this.sessionIdleEvictThreshold = const Duration(minutes: 30),
    this.snapshotIdleReloadThreshold = const Duration(minutes: 15),
    this.bootstrapFactory,
    this.defaultCustomizeConfig,
    this.onSessionMaterialized,
    this.onCardTurnTrajectory,
    this.turnExecutionLimitsProvider,
    this.jjExecutable = 'jj',
  }) : _clock = clock ?? DateTime.now;

  final ProviderExecutionQueue providerQueue;
  final JjRepositoryLockRegistry repoLockRegistry;
  final BackgroundJobScheduler jobScheduler;
  final DateTime Function() _clock;
  final Duration sessionIdleEvictThreshold;
  final Duration snapshotIdleReloadThreshold;
  final ActorBootstrapFactory? bootstrapFactory;

  /// Daemon-level default bootstrap config customizer automatically applied to ALL
  /// newly created and restored sessions, including `BoardEventBus` auto-spawned `card:*` sessions (`RV-005`).
  KernelBootstrapConfig? Function(KernelBootstrapConfig baseConfig)?
      defaultCustomizeConfig;

  /// Hook fired whenever a session is materialized (fresh or restored from snapshot) so
  /// higher layers (e.g., `AcpServer`) can attach event mappers and approval handlers (`RV-005`).
  ActorSessionMaterializedCallback? onSessionMaterialized;

  /// Optional observer receiving per-turn trajectories of `card:*` sessions (`[D-911]` §3.1).
  void Function(CardTurnTrajectoryRecord record)? onCardTurnTrajectory;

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
  final Map<String, AsyncMutex> _snapshotLocksByStateRoot =
      <String, AsyncMutex>{};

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
  static ExecutionPriority resolveTurnPriority({
    ExecutionPriority? explicitPriority,
    required SessionKey sessionKey,
    bool hasBoundTask = false,
  }) {
    if (explicitPriority != null) {
      return explicitPriority;
    }
    if (hasBoundTask ||
        sessionKey.contextId.startsWith('task:') ||
        sessionKey.contextId.startsWith('card:')) {
      return ExecutionPriority.normal;
    }
    return ExecutionPriority.high;
  }

  /// Resolves the cross-restart resume target (`personaId`, `contextId`, `cwd`, `agentHomeDir`, `stateRootDir`)
  /// for a `needs_input` [BoardCard] in both Mode B/C and Mode A ([D-912] §4.2(4), `RV-005`).
  static CardResumeTarget resolveCardResumeTarget({
    required BoardCard card,
    String? agentHomeDir,
  }) {
    final hasBotHome = agentHomeDir != null && agentHomeDir.trim().isNotEmpty;
    final normalizedHome =
        hasBotHome ? p.normalize(p.absolute(agentHomeDir.trim())) : null;
    final normalizedCwd = p.normalize(
      p.absolute(
        card.workspaceRoot.trim().isNotEmpty
            ? card.workspaceRoot.trim()
            : card.targetWorkspaceDir,
      ),
    );

    var contextId = 'card:${card.cardId}';
    String? pendingPersona;
    final rawKey = card.pendingInput?.sessionKey?.trim();
    if (rawKey != null && rawKey.isNotEmpty) {
      final sepIdx = rawKey.indexOf('::');
      if (sepIdx > 0 && sepIdx + 2 < rawKey.length) {
        pendingPersona = rawKey.substring(0, sepIdx).trim();
        final parsedCtx = rawKey.substring(sepIdx + 2).trim();
        if (parsedCtx.isNotEmpty) {
          contextId = parsedCtx;
        }
      } else if (rawKey.startsWith('card:')) {
        contextId = rawKey;
      }
    }

    if (normalizedHome != null) {
      final String personaId;
      if (pendingPersona != null && pendingPersona.isNotEmpty) {
        // Pending input sessionKey owner takes highest priority so paused `:review`
        // sessions resume under their reviewer persona rather than assignee ([D-1508]).
        personaId = pendingPersona;
      } else if (contextId.endsWith(':review')) {
        personaId = (card.reviewerPersonaId != null &&
                card.reviewerPersonaId!.trim().isNotEmpty)
            ? card.reviewerPersonaId!.trim()
            : ((card.assigneePersonaId != null &&
                    card.assigneePersonaId!.trim().isNotEmpty)
                ? card.assigneePersonaId!.trim()
                : 'default');
      } else {
        personaId = (card.assigneePersonaId != null &&
                card.assigneePersonaId!.trim().isNotEmpty)
            ? card.assigneePersonaId!.trim()
            : 'default';
      }
      return CardResumeTarget(
        personaId: personaId,
        contextId: contextId,
        cwd: normalizedCwd,
        agentHomeDir: normalizedHome,
        stateRootDir: normalizedHome,
      );
    }

    // Mode A (`agentHomeDir == null`): ActorSessionManager persists under `mode_a` in `card.workspaceRoot`.
    return CardResumeTarget(
      personaId: 'mode_a',
      contextId: contextId,
      cwd: normalizedCwd,
      agentHomeDir: null,
      stateRootDir: normalizedCwd,
    );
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
      await jobScheduler.recoverJobsForAgentHome(roots.agentHomeDir!);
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
        final restoreRes = await _materializeFromSnapshot(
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
        return _materializeFromSnapshot(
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
  /// automatic snapshot persistence, and `BackgroundJobScheduler` notification ([D-815], [D-816], [D-817]).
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
    session.isPromptActive = true;
    session.activeTurnCancelSource = turnCancelSource;
    session.activeTurnCompletion = turnCompletion;
    jobScheduler.onPromptStarted(session.sessionId);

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
          session.isCardBoundSession ||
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

      if (session.isCardBoundSession) {
        // Defer skill telemetry & 3-minute idle retrospective until confirmed board transition ([D-911] §3.1).
        final cardId = session.boundCardId;
        if (cardId != null) {
          final record = CardTurnTrajectoryRecord(
            cardId: cardId,
            personaId: session.bootstrap.executionRoots.isBotMode
                ? (session.bootstrap.executionRoots.personaId ?? 'default')
                : 'mode_a',
            isReviewSession: session.isCardReviewSession,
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
          session.bootstrap.boardCoordinator?.recordCardTurnTrajectory(record);
          onCardTurnTrajectory?.call(record);
        }
      } else {
        await jobScheduler.onTurnCompleted(
          agentHomeDir: session.bootstrap.executionRoots.agentHomeDir,
          personaId: session.bootstrap.executionRoots.personaId ?? 'default',
          sessionId: session.sessionId,
          turnIndex: turnResult.turnIndex,
          userInput: userInput,
          finalResponse: turnTrajectory.finalResponseSummary,
          succeeded: turnResult.ok,
          suspended: turnResult.isSuspended,
          toolCallsExecuted: turnResult.toolCallsExecuted,
          mutatingOrExecCount: activity.mutatingOrExecCount,
          activatedSkills: turnTrajectory.activatedSkills,
          frictionEvents: turnTrajectory.frictionEvents,
          editedFiles: turnTrajectory.editedFiles,
          jjDiffStat: turnTrajectory.jjDiffStat,
        );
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

      final materializeRes = await _materializeFromSnapshot(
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
      final wsErr = _validateResumeWorkspace(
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
    final b = session.bootstrap;
    final header = SessionSnapshotHeader(
      savedAtUtc: _clock().toUtc().toIso8601String(),
      sessionId: session.sessionId,
      sessionUuid: session.sessionUuid,
      sessionKey: session.sessionKey,
      modeId: session.modeId,
      executionRoots: b.executionRoots,
      workspaceBinding: SessionWorkspaceBinding(
        jjWorkspaceName: b.pcb.jjWorkspaceName ?? 'default',
        jjWorkspaceRoot: b.pcb.jjWorkspaceRoot ?? b.workspaceHostRoot,
      ),
      jjTxContext: b.pcb.jjContext,
      counters: SessionSnapshotCounters(
        leadTurnCounter: b.leadAgent.turnCounter,
        canonicalCallSeq: b.leadAgent.canonicalCallSeq,
        memoryCurrentTurnNumber: b.pcb.memory.currentTurnNumber,
        pageNextHistorySeq: b.pcb.memory.pageTable.nextHistorySeq,
        pageNextSwapSeq: b.pcb.memory.pageTable.nextSwapSeq,
        swappedDirtyPagesTotal: b.pcb.memory.pageTable.swappedDirtyPagesTotal,
        syscallGateSeqCounter: b.syscallGate.seqCounter,
      ),
      modelState: SessionModelState(
        sessionSelectedModel: b.modelResolver.sessionSelectedModel,
        cliExplicitModel: b.modelResolver.cliExplicitModel,
        sessionSelectedReasoningEffort:
            b.reasoningEffortResolver.sessionSelectedReasoningEffort?.wireValue,
        cliExplicitReasoningEffort:
            b.reasoningEffortResolver.cliExplicitReasoningEffort?.wireValue,
      ),
      quotaUsage: b.pcb.quotaUsage,
      suspendState: session.suspendState,
      pendingGrowthNotices: b.pendingGrowthNotices,
    );

    final snapshot = SessionSnapshot(
      header: header,
      turns: b.pcb.memory.historySegment.turns,
      pages: b.pcb.memory.pageTable.pages,
    );

    final store = SessionSnapshotStore(
      stateRootDir: session.stateRootDir,
      defaultRedactor: b.redactor,
    );
    final normRoot = p.normalize(p.absolute(session.stateRootDir));
    final lockKey = Platform.isWindows ? normRoot.toLowerCase() : normRoot;
    final mutex =
        _snapshotLocksByStateRoot.putIfAbsent(lockKey, AsyncMutex.new);
    return mutex.synchronized(() => store.save(snapshot, redactor: b.redactor));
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

  /// Captures a card-bound [SessionSnapshot] from [sourceSession] while explicitly
  /// binding the isolated task workspace ([workspaceName], [workspaceRoot], [workingChangeId])
  /// and [targetSessionKey] under [targetStateRootDir] ([D-1507] §2.3, `RV-004`).
  ///
  /// Must be called BEFORE `TaskBoundTurnRunner` restores `sourceSession.bootstrap.pcb`
  /// to the primary chat workspace, ensuring cross-restart resume preserves the isolated
  /// `ws-task-*` workspace binding.
  Future<String> saveCardBoundSnapshotFromSession({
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

    final header = SessionSnapshotHeader(
      savedAtUtc: _clock().toUtc().toIso8601String(),
      sessionId: sourceSession.sessionId,
      sessionUuid: sourceSession.sessionUuid,
      sessionKey: targetSessionKey,
      modeId: sourceSession.modeId,
      executionRoots: effectiveRoots,
      workspaceBinding: SessionWorkspaceBinding(
        jjWorkspaceName:
            workspaceName.trim().isNotEmpty ? workspaceName.trim() : 'default',
        jjWorkspaceRoot: normWsRoot,
      ),
      jjTxContext: jjTxCopy,
      counters: SessionSnapshotCounters(
        leadTurnCounter: b.leadAgent.turnCounter,
        canonicalCallSeq: b.leadAgent.canonicalCallSeq,
        memoryCurrentTurnNumber: b.pcb.memory.currentTurnNumber,
        pageNextHistorySeq: b.pcb.memory.pageTable.nextHistorySeq,
        pageNextSwapSeq: b.pcb.memory.pageTable.nextSwapSeq,
        swappedDirtyPagesTotal: b.pcb.memory.pageTable.swappedDirtyPagesTotal,
        syscallGateSeqCounter: b.syscallGate.seqCounter,
      ),
      modelState: SessionModelState(
        sessionSelectedModel: b.modelResolver.sessionSelectedModel,
        cliExplicitModel: b.modelResolver.cliExplicitModel,
        sessionSelectedReasoningEffort:
            b.reasoningEffortResolver.sessionSelectedReasoningEffort?.wireValue,
        cliExplicitReasoningEffort:
            b.reasoningEffortResolver.cliExplicitReasoningEffort?.wireValue,
      ),
      quotaUsage: b.pcb.quotaUsage,
      suspendState: const SessionSuspendState(suspended: false),
      pendingGrowthNotices: b.pendingGrowthNotices,
    );

    final snapshot = SessionSnapshot(
      header: header,
      turns: b.pcb.memory.historySegment.turns,
      pages: b.pcb.memory.pageTable.pages,
    );

    final store = SessionSnapshotStore(
      stateRootDir: normStateRoot,
      defaultRedactor: b.redactor,
    );
    final lockKey =
        Platform.isWindows ? normStateRoot.toLowerCase() : normStateRoot;
    final mutex =
        _snapshotLocksByStateRoot.putIfAbsent(lockKey, AsyncMutex.new);
    return mutex.synchronized(() => store.save(snapshot, redactor: b.redactor));
  }

  /// Evicts idle sessions whose `lastActiveAt` exceeds [sessionIdleEvictThreshold]
  /// (and have no active prompt or running child processes) to disk ([D-815] §3.2, `TA-03`).
  ///
  /// Returns the list of evicted `sessionId`s.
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
      await jobScheduler.onSessionEndedOrEvicted(session.sessionId);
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
    final normTarget = p.normalize(p.absolute(agentHomeDir));
    final normTargetCmp =
        Platform.isWindows ? normTarget.toLowerCase() : normTarget;

    for (final session in _activeById.values) {
      final roots = session.bootstrap.executionRoots;
      if (!roots.isBotMode || roots.agentHomeDir == null) {
        continue;
      }
      final sessionHome = p.normalize(p.absolute(roots.agentHomeDir!));
      final sessionHomeCmp =
          Platform.isWindows ? sessionHome.toLowerCase() : sessionHome;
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
  ///
  /// Idle sessions reload immediately via `reloadContext()`; sessions with an active prompt
  /// are flagged via `markPendingContextUpdates(growthNotice: ...)` so they refresh at the next boundary.
  int reloadActiveSessionsForBotHome(
    String agentHomeDir, {
    String? personaId,
    String? growthNotice,
  }) {
    final normTarget = p.normalize(p.absolute(agentHomeDir));
    final normTargetCmp =
        Platform.isWindows ? normTarget.toLowerCase() : normTarget;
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
      final sessionHome = p.normalize(p.absolute(roots.agentHomeDir!));
      final sessionHomeCmp =
          Platform.isWindows ? sessionHome.toLowerCase() : sessionHome;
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
    final normTarget = p.normalize(p.absolute(agentHomeDir));
    final normTargetCmp =
        Platform.isWindows ? normTarget.toLowerCase() : normTarget;
    final lowerPersona = personaId.trim().toLowerCase();

    for (final session in _activeById.values) {
      final roots = session.bootstrap.executionRoots;
      if (!roots.isBotMode || roots.agentHomeDir == null) {
        continue;
      }
      final sessionHome = p.normalize(p.absolute(roots.agentHomeDir!));
      final sessionHomeCmp =
          Platform.isWindows ? sessionHome.toLowerCase() : sessionHome;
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
    final normTarget = p.normalize(p.absolute(agentHomeDir));
    final normTargetCmp =
        Platform.isWindows ? normTarget.toLowerCase() : normTarget;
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
      final sessionHome = p.normalize(p.absolute(roots.agentHomeDir!));
      final sessionHomeCmp =
          Platform.isWindows ? sessionHome.toLowerCase() : sessionHome;
      final sessionPersona = (roots.personaId ?? 'default').toLowerCase();
      if (sessionHomeCmp == normTargetCmp && sessionPersona == lowerPersona) {
        matching.add(session);
      }
    }

    for (final session in matching) {
      await jobScheduler.onSessionEndedOrEvicted(session.sessionId);
      _unregisterActive(session);
      await session.bootstrap.dispose();
    }
    return matching.length;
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
    BoardCoordinator? newBoardCoordinator,
    SharedBoardCoordinator? newSharedBoardCoordinator,
    bool Function()? hasActiveBotJobsCheck,
    KernelBootstrapConfig? Function(KernelBootstrapConfig baseConfig)?
        customizeConfig,
  }) async {
    // 1. Pre-validate detach guard (zero side effects on failure).
    if (detachBotHome && (hasActiveBotJobsCheck?.call() ?? false)) {
      return const SyscallResult<RebindChatWorkspaceResult>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'BOT_JOBS_ACTIVE',
          message:
              'Cannot detach Bot Home while cards, group discussions, or retrospective jobs are active.',
          recoverable: true,
        ),
      );
    }

    // 2. Validate newCwd directory existence, optional jj init, and .jj repository identity.
    final rawCwd = newCwd.trim();
    if (rawCwd.isEmpty) {
      return const SyscallResult<RebindChatWorkspaceResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_WORKSPACE_PATH',
          message: 'Target workspace path must be non-empty.',
          recoverable: true,
        ),
      );
    }
    final normalizedCwd = p.normalize(p.absolute(rawCwd));
    final cwdType = FileSystemEntity.typeSync(normalizedCwd);
    if (cwdType == FileSystemEntityType.notFound) {
      return SyscallResult<RebindChatWorkspaceResult>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'WORKSPACE_NOT_FOUND',
          message: 'Workspace directory "$normalizedCwd" does not exist.',
          recoverable: true,
        ),
      );
    }
    if (cwdType != FileSystemEntityType.directory) {
      return SyscallResult<RebindChatWorkspaceResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'NOT_A_DIRECTORY',
          message: 'Path "$normalizedCwd" is not a directory.',
          recoverable: true,
        ),
      );
    }

    final jjDir = Directory(p.join(normalizedCwd, '.jj'));
    if (!jjDir.existsSync() && initJjIfMissing) {
      final runner = JjCliRunner(
        jjExecutable: jjExecutable,
        defaultWorkingDirectory: normalizedCwd,
      );
      final initRes = await runner.gitInitColocated(
        workingDirectory: normalizedCwd,
      );
      if (!initRes.ok) {
        return SyscallResult<RebindChatWorkspaceResult>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'JJ_INIT_FAILED',
            message:
                'Failed to initialize colocated jj repository at "$normalizedCwd": ${initRes.error?.message}',
            recoverable: true,
          ),
        );
      }
    }

    if (!jjDir.existsSync()) {
      return SyscallResult<RebindChatWorkspaceResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'NOT_A_JJ_REPO',
          message:
              'Directory "$normalizedCwd" is not a Jujutsu (.jj) repository.',
          recoverable: true,
        ),
      );
    }
    try {
      const JjRepositoryIdentityResolver().resolve(normalizedCwd);
    } on Object catch (e) {
      return SyscallResult<RebindChatWorkspaceResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'NOT_A_JJ_REPO',
          message:
              'Directory "$normalizedCwd" is not a valid Jujutsu (.jj) repository: $e',
          recoverable: true,
        ),
      );
    }

    // 3. Validate optional newAgentHomeDir when not detaching.
    final String? effectiveBotHome;
    if (detachBotHome) {
      effectiveBotHome = null;
    } else if (newAgentHomeDir != null && newAgentHomeDir.trim().isNotEmpty) {
      final normHome = p.normalize(p.absolute(newAgentHomeDir.trim()));
      final homeType = FileSystemEntity.typeSync(normHome);
      if (homeType == FileSystemEntityType.notFound) {
        return SyscallResult<RebindChatWorkspaceResult>.failure(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'BOT_HOME_NOT_FOUND',
            message: 'Bot Home directory "$normHome" does not exist.',
            recoverable: true,
          ),
        );
      }
      if (homeType != FileSystemEntityType.directory) {
        return SyscallResult<RebindChatWorkspaceResult>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'NOT_A_DIRECTORY',
            message: 'Bot Home path "$normHome" is not a directory.',
            recoverable: true,
          ),
        );
      }
      if (!Directory(p.join(normHome, '.jj')).existsSync()) {
        return SyscallResult<RebindChatWorkspaceResult>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'NOT_A_JJ_REPO',
            message: 'Bot Home "$normHome" is not a Jujutsu (.jj) repository.',
            recoverable: true,
          ),
        );
      }
      effectiveBotHome = normHome;
    } else {
      effectiveBotHome = null;
    }

    // 4. Separate card-bound sessions (untouched) from chat sessions.
    final cardSessions = <ManagedActorSession>[];
    final chatSessions = <ManagedActorSession>[];
    for (final session in _activeById.values) {
      if (session.isCardBoundSession) {
        cardSessions.add(session);
      } else {
        chatSessions.add(session);
      }
    }

    // 5. Inspect active non-card chat sessions; fail with 409/ECONFLICT or cooperatively cancel.
    final activeChats =
        chatSessions.where((s) => s.isPromptActive).toList(growable: false);
    if (activeChats.isNotEmpty) {
      if (!cancelActiveChat) {
        return const SyscallResult<RebindChatWorkspaceResult>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'CHAT_PROMPT_ACTIVE',
            message:
                'A chat prompt is currently running. Cancel it or pass cancelActiveChat: true before switching workspace.',
            recoverable: true,
          ),
        );
      }
      final waitFutures = <Future<void>>[];
      for (final s in activeChats) {
        final completion = s.activeTurnCompletion;
        cancelPrompt(s.sessionId, 'workspace_switch');
        if (completion != null && !completion.isCompleted) {
          waitFutures.add(completion.future);
        }
      }
      if (waitFutures.isNotEmpty) {
        await Future.wait<void>(waitFutures);
      }
    }

    // 6. Identify primary chat session to carry forward and idle non-primary chat sessions to evict.
    ManagedActorSession? primarySession;
    if (primarySessionId != null && primarySessionId.trim().isNotEmpty) {
      final candidate = _activeById[primarySessionId.trim()];
      if (candidate != null && !candidate.isCardBoundSession) {
        primarySession = candidate;
      }
    }
    primarySession ??= chatSessions.isNotEmpty ? chatSessions.first : null;

    final evictedIdleIds = <String>[];
    for (final s in chatSessions) {
      if (identical(s, primarySession)) {
        continue;
      }
      if (s.bootstrap.executionRoots.isBotMode || s.isSuspended) {
        try {
          await saveSessionSnapshot(s);
        } catch (_) {
          // Best-effort persistence for idle chat session eviction.
        }
      }
      await jobScheduler.onSessionEndedOrEvicted(s.sessionId);
      _unregisterActive(s);
      _evictedStateRootBySessionId[s.sessionId] = s.stateRootDir;
      await s.bootstrap.dispose();
      evictedIdleIds.add(s.sessionId);
    }

    if (primarySession == null) {
      return SyscallResult<RebindChatWorkspaceResult>.success(
        RebindChatWorkspaceResult(
          cwd: normalizedCwd,
          agentHomeDir: effectiveBotHome,
          reboundPrimarySession: null,
          evictedIdleSessionIds: evictedIdleIds,
          purgedCleanPageCount: 0,
          preservedCardSessionIds:
              cardSessions.map((c) => c.sessionId).toList(growable: false),
        ),
      );
    }

    // 7. Extract portable conversation history (purging old-repo `/workspace/...` Clean Pages),
    //    monotonic counters, and session-selected model/reasoning effort.
    final oldBootstrap = primarySession.bootstrap;
    final portableTurns = List<CanonicalTurn>.from(
      oldBootstrap.pcb.memory.historySegment.turns,
    );

    final keptPages = <ContextPage>[];
    var purgedCleanPages = 0;
    for (final page in oldBootstrap.pcb.memory.pageTable.pages) {
      if (page.segmentIndex == 0) {
        continue;
      }
      final source = page.cleanSource;
      final isOldWorkspaceCleanPage = page.isClean &&
          source != null &&
          (source.sourceKind == CleanSourceKind.workspaceFile ||
              source.sourceKind == CleanSourceKind.vcsSnapshot ||
              (source.virtualPath?.startsWith('/workspace') ?? false));
      if (isOldWorkspaceCleanPage) {
        purgedCleanPages += 1;
        continue;
      }
      keptPages.add(ContextPage.fromJson(page.toJson()));
    }

    final savedTurnCounter = oldBootstrap.leadAgent.turnCounter;
    final savedCanonicalCallSeq = oldBootstrap.leadAgent.canonicalCallSeq;
    final savedMemoryTurnNumber = oldBootstrap.pcb.memory.currentTurnNumber;
    final savedNextHistorySeq = oldBootstrap.pcb.memory.pageTable.nextHistorySeq;
    final savedNextSwapSeq = oldBootstrap.pcb.memory.pageTable.nextSwapSeq;
    final savedSwappedDirtyTotal =
        oldBootstrap.pcb.memory.pageTable.swappedDirtyPagesTotal;
    final savedGateSeqCounter = oldBootstrap.syscallGate.seqCounter;
    final savedSelectedModel = oldBootstrap.modelResolver.sessionSelectedModel;
    final savedSelectedEffort = oldBootstrap
        .reasoningEffortResolver.sessionSelectedReasoningEffort?.wireValue;
    final savedModeId = primarySession.modeId;
    final savedSessionId = primarySession.sessionId;
    final savedSessionUuid = primarySession.sessionUuid;

    final String effectivePersonaId;
    final SessionKey nextSessionKey;
    if (effectiveBotHome != null) {
      final candidatePersona =
          (targetPersonaId != null && targetPersonaId.trim().isNotEmpty)
              ? targetPersonaId.trim()
              : (primarySession.sessionKey.personaId == 'mode_a'
                  ? 'default'
                  : primarySession.sessionKey.personaId);
      effectivePersonaId = candidatePersona;
      final oldCtx = primarySession.sessionKey.contextId;
      final nextCtx = oldCtx == 'chat:direct:mode_a'
          ? 'chat:direct:$effectivePersonaId'
          : oldCtx;
      nextSessionKey = SessionKey(
        personaId: effectivePersonaId,
        contextId: nextCtx,
      );
    } else {
      effectivePersonaId = 'mode_a';
      nextSessionKey = SessionKey(
        personaId: 'mode_a',
        contextId: 'chat:direct:mode_a',
      );
    }

    // Resolve new ExecutionRoots before tearing down old session so invalid roots fail safely.
    final ExecutionRoots nextRoots;
    if (effectiveBotHome != null) {
      final rootsRes = ExecutionRootsResolver.resolve(
        cwd: normalizedCwd,
        agentHomeDir: effectiveBotHome,
        personaId: effectivePersonaId,
      );
      if (!rootsRes.ok) {
        return SyscallResult<RebindChatWorkspaceResult>.failure(
          rootsRes.error!,
        );
      }
      nextRoots = rootsRes.value!;
    } else {
      nextRoots = ExecutionRoots(
        targetWorkspaceDir: normalizedCwd,
        isTargetDerivedFromAgentHome: false,
      );
    }

    // 8. Dispose old KernelBootstrap and unregister old scoped key.
    oldBootstrap.pcb.jjContext.restoreFromJson(JjTxContext().toJson());
    _unregisterActive(primarySession);
    await oldBootstrap.dispose();

    // 9. Cleanly construct new KernelBootstrap bound to new ExecutionRoots & coordinators.
    final collector = TrajectoryCollectorHook();
    final isGroupChat = nextSessionKey.contextId == 'chat:group';
    final baseConfig = KernelBootstrapConfig(
      workspaceHostRoot: nextRoots.targetWorkspaceDir,
      agentHomeDir: nextRoots.agentHomeDir,
      personaId: nextRoots.personaId,
      executionRoots: nextRoots,
      sessionId: savedSessionId,
      sessionUuid: savedSessionUuid,
      repoLockRegistry: repoLockRegistry,
      providerExecutionQueue: providerQueue,
      boardCoordinator: newBoardCoordinator,
      sharedBoardCoordinator: newSharedBoardCoordinator,
      clock: _clock,
      contextReloadIdleThreshold: snapshotIdleReloadThreshold,
      hooks: <SyscallHook>[collector],
      jjExecutable: jjExecutable,
      isGroupChatSession: isGroupChat,
      sessionContextIdProvider: () => nextSessionKey.contextId,
    );
    final effectiveConfig = _applyCustomizeConfig(baseConfig, customizeConfig);
    final effectiveHooks = effectiveConfig.hooks.contains(collector)
        ? effectiveConfig.hooks
        : <SyscallHook>[collector, ...effectiveConfig.hooks];
    final finalConfig = effectiveConfig.copyWith(
      workspaceHostRoot: nextRoots.targetWorkspaceDir,
      agentHomeDir: nextRoots.agentHomeDir,
      personaId: nextRoots.personaId,
      executionRoots: nextRoots,
      boardCoordinator: newBoardCoordinator ?? effectiveConfig.boardCoordinator,
      sharedBoardCoordinator:
          newSharedBoardCoordinator ?? effectiveConfig.sharedBoardCoordinator,
      isGroupChatSession: isGroupChat,
      sessionContextIdProvider: () => nextSessionKey.contextId,
      hooks: effectiveHooks,
    );

    final KernelBootstrap nextBootstrap;
    try {
      nextBootstrap = (bootstrapFactory ?? KernelBootstrap.create)(finalConfig);
    } on KernelBootstrapException catch (e) {
      return SyscallResult<RebindChatWorkspaceResult>.failure(e.error);
    }

    // Restore portable turns (with old-repo VfsCleanPages purged) and monotonic counters.
    nextBootstrap.pcb.memory.restoreFromSnapshot(
      currentTurnNumber: savedMemoryTurnNumber,
      turns: portableTurns,
      historyPages: keptPages,
      nextHistorySeq: savedNextHistorySeq,
      nextSwapSeq: savedNextSwapSeq,
      swappedDirtyPagesTotal: savedSwappedDirtyTotal,
    );
    nextBootstrap.leadAgent.restoreCounters(
      turnCounter: savedTurnCounter,
      canonicalCallSeq: savedCanonicalCallSeq,
    );
    nextBootstrap.syscallGate.restoreSeqCounter(savedGateSeqCounter);

    // Restore session-selected model only when permitted by the new scope's ModelPolicy.
    if (savedSelectedModel != null && savedSelectedModel.trim().isNotEmpty) {
      final parsedRes = ModelIdentifier.parse(savedSelectedModel);
      if (parsedRes.ok &&
          nextBootstrap.modelPolicy.validateModel(parsedRes.value!) == null) {
        nextBootstrap.modelResolver.setSessionModel(savedSelectedModel);
      }
    }
    if (savedSelectedEffort != null && savedSelectedEffort.trim().isNotEmpty) {
      nextBootstrap.reasoningEffortResolver.setSessionReasoningEffort(
        savedSelectedEffort,
      );
    }

    final reboundSession = ManagedActorSession(
      sessionId: savedSessionId,
      sessionUuid: savedSessionUuid,
      sessionKey: nextSessionKey,
      bootstrap: nextBootstrap,
      trajectoryCollector: collector,
      lastActiveAt: _clock().toUtc(),
      modeId: savedModeId,
    );
    _registerActive(reboundSession);
    if (nextBootstrap.executionRoots.isBotMode) {
      await saveSessionSnapshot(reboundSession);
    }
    onSessionMaterialized?.call(reboundSession, restored: true);

    return SyscallResult<RebindChatWorkspaceResult>.success(
      RebindChatWorkspaceResult(
        cwd: normalizedCwd,
        agentHomeDir: effectiveBotHome,
        reboundPrimarySession: reboundSession,
        evictedIdleSessionIds: evictedIdleIds,
        purgedCleanPageCount: purgedCleanPages,
        preservedCardSessionIds:
            cardSessions.map((c) => c.sessionId).toList(growable: false),
      ),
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

  Future<SyscallResult<ManagedActorSession>> _materializeFromSnapshot(
    SessionSnapshot snapshot, {
    required bool requireJjWorkspace,
    KernelBootstrapConfig? Function(KernelBootstrapConfig baseConfig)?
        customizeConfig,
  }) async {
    final header = snapshot.header;
    final wsErr = _validateResumeWorkspace(
      header.workspaceBinding.jjWorkspaceRoot,
      requireJjWorkspace: requireJjWorkspace,
    );
    if (wsErr != null) {
      return SyscallResult<ManagedActorSession>.failure(wsErr);
    }

    final collector = TrajectoryCollectorHook();
    final isGroupChat = header.sessionKey.contextId == 'chat:group';
    final baseConfig = KernelBootstrapConfig(
      workspaceHostRoot: header.workspaceBinding.jjWorkspaceRoot,
      agentHomeDir: header.executionRoots.agentHomeDir,
      personaId: header.executionRoots.personaId,
      executionRoots: header.executionRoots,
      sessionId: header.sessionId,
      sessionUuid: header.sessionUuid,
      // Do not restore `header.modelState.cliExplicitModel` into `startupModel`:
      // CLI `--model` is a process-level override for the current launch, not sticky
      // per-session state. Keeping a stale CLI override across restarts would defeat
      // `profile.yaml` (`preferredModel`, Priority 4) and propagate to `sys_ask_persona`
      // even after restarting without `--model` (e.g. with `--default-model`).
      repoLockRegistry: repoLockRegistry,
      providerExecutionQueue: providerQueue,
      clock: _clock,
      contextReloadIdleThreshold: snapshotIdleReloadThreshold,
      hooks: <SyscallHook>[collector],
      jjExecutable: jjExecutable,
      isGroupChatSession: isGroupChat,
      sessionContextIdProvider: () => header.sessionKey.contextId,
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
      return SyscallResult<ManagedActorSession>.failure(e.error);
    }

    // Restore session-selected model and reasoning effort if any ([D-1007]).
    // Note: `cliExplicitReasoningEffort` is intentionally NOT restored across restarts (§3.3).
    if (header.modelState.sessionSelectedModel != null) {
      bootstrap.modelResolver.setSessionModel(
        header.modelState.sessionSelectedModel!,
      );
    }
    if (header.modelState.sessionSelectedReasoningEffort != null) {
      bootstrap.reasoningEffortResolver.setSessionReasoningEffort(
        header.modelState.sessionSelectedReasoningEffort!,
      );
    }

    // Restore Segment 1 turns, PageTable entries, and 4 memory/page counters ([D-817] §5.3).
    bootstrap.pcb.memory.restoreFromSnapshot(
      currentTurnNumber: header.counters.memoryCurrentTurnNumber,
      turns: snapshot.turns,
      historyPages: snapshot.pages,
      nextHistorySeq: header.counters.pageNextHistorySeq,
      nextSwapSeq: header.counters.pageNextSwapSeq,
      swappedDirtyPagesTotal: header.counters.swappedDirtyPagesTotal,
    );

    // Restore remaining 3 monotonic counters (`leadTurnCounter`, `canonicalCallSeq`, `syscallGateSeqCounter`).
    bootstrap.leadAgent.restoreCounters(
      turnCounter: header.counters.leadTurnCounter,
      canonicalCallSeq: header.counters.canonicalCallSeq,
    );
    bootstrap.syscallGate.restoreSeqCounter(
      header.counters.syscallGateSeqCounter,
    );

    // Restore workspace binding, JjTxContext, and cumulative QuotaConsumption.
    final restoredWsName = header.workspaceBinding.jjWorkspaceName.trim();
    final hasIsolatedSnapWs =
        restoredWsName.isNotEmpty && restoredWsName != 'default';
    if (hasIsolatedSnapWs) {
      bootstrap.pcb.jjWorkspaceName = restoredWsName;
      bootstrap.pcb.jjWorkspaceRoot =
          p.normalize(p.absolute(header.workspaceBinding.jjWorkspaceRoot));
    } else if (!bootstrap.pcb.hasIsolatedJjWorkspace) {
      bootstrap.pcb.jjWorkspaceName =
          restoredWsName.isEmpty ? null : restoredWsName;
      bootstrap.pcb.jjWorkspaceRoot = null;
    }
    bootstrap.pcb.jjContext.restoreFromJson(header.jjTxContext.toJson());
    bootstrap.pcb.quotaUsage.restoreFromJson(header.quotaUsage.toJson());

    // Restore pending growth notices.
    for (final notice in header.pendingGrowthNotices) {
      bootstrap.markPendingContextUpdates(growthNotice: notice);
    }

    final session = ManagedActorSession(
      sessionId: header.sessionId,
      sessionUuid: header.sessionUuid,
      sessionKey: header.sessionKey,
      bootstrap: bootstrap,
      trajectoryCollector: collector,
      lastActiveAt: _clock().toUtc(),
      modeId: header.modeId,
      suspendState: header.suspendState,
    );
    _registerActive(session);
    _evictedStateRootBySessionId.remove(session.sessionId);
    onSessionMaterialized?.call(session, restored: true);

    return SyscallResult<ManagedActorSession>.success(session);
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

  SyscallError? _validateResumeWorkspace(
    String workspaceRoot, {
    required bool requireJjWorkspace,
  }) {
    final dir = Directory(workspaceRoot);
    if (!dir.existsSync()) {
      return SyscallError(
        code: SyscallErrorCode.enoent,
        reason: 'WORKSPACE_MISSING_ON_RESUME',
        message:
            'Workspace directory "$workspaceRoot" no longer exists on disk.',
        recoverable: false,
      );
    }
    if (requireJjWorkspace) {
      final jjDir = Directory(p.join(workspaceRoot, '.jj'));
      if (!jjDir.existsSync()) {
        return SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'WORKSPACE_MISSING_ON_RESUME',
          message:
              'Workspace "$workspaceRoot" is missing its .jj metadata directory.',
          recoverable: false,
        );
      }
      try {
        const JjRepositoryIdentityResolver().resolve(workspaceRoot);
      } on Object catch (e) {
        return SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'WORKSPACE_MISSING_ON_RESUME',
          message:
              'Workspace "$workspaceRoot" has a corrupted or missing .jj/repo store: $e',
          recoverable: false,
        );
      }
    }
    return null;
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
    final norm = p.normalize(p.absolute(stateRootDir));
    final rootKey = Platform.isWindows ? norm.toLowerCase() : norm;
    return '$rootKey::$canonicalKey';
  }
}
