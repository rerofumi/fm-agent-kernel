import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import 'background_job_scheduler.dart';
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
      final personaId = (card.assigneePersonaId != null &&
              card.assigneePersonaId!.trim().isNotEmpty)
          ? card.assigneePersonaId!.trim()
          : ((pendingPersona != null && pendingPersona.isNotEmpty)
              ? pendingPersona
              : 'default');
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
    );
    final effectiveConfig = _applyCustomizeConfig(baseConfig, customizeConfig);
    final effectiveHooks = effectiveConfig.hooks.contains(collector)
        ? effectiveConfig.hooks
        : <SyscallHook>[collector, ...effectiveConfig.hooks];
    final finalConfig = _cloneConfigWithHooks(effectiveConfig, effectiveHooks);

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
    ExecutionPriority? explicitPriority,
    bool hasBoundTask = false,
    String? modelOverride,
    String? reasoningEffortOverride,
    bool hasReasoningEffortOverride = false,
    String? dynamicContextSummary,
    CancellationToken? cancelToken,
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
    session.isPromptActive = true;
    session.activeTurnCancelSource = turnCancelSource;
    jobScheduler.onPromptStarted(session.sessionId);

    // Clear prior turn's hook buffers.
    session.bootstrap.skillUsageTracker.consumeTurnActivatedSkills();
    session.trajectoryCollector.consumeTurnActivity();

    try {
      final turnResult = await session.bootstrap.leadAgent.runTurn(
        userInput: userInput,
        dynamicContextSummary: dynamicContextSummary,
        modelOverride: modelOverride,
        reasoningEffortOverride: reasoningEffortOverride,
        hasReasoningEffortOverride: hasReasoningEffortOverride,
        cancelToken: turnCancelSource.token,
        executionPriority: effectivePriority,
      );

      session.lastActiveAt = _clock().toUtc();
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

      // Persist snapshot at turn boundary for Bot mode or suspended sessions ([D-815], [D-817]).
      if (session.bootstrap.executionRoots.isBotMode ||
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
            finalResponse: turnResult.finalText,
            succeeded: turnResult.ok,
            suspended: turnResult.isSuspended,
            activatedSkills: activatedSkills,
            frictionEvents: activity.frictionEvents,
            editedFiles: activity.editedFiles,
            jjDiffStat: jjDiffStat,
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
          finalResponse: turnResult.finalText,
          succeeded: turnResult.ok,
          suspended: turnResult.isSuspended,
          toolCallsExecuted: turnResult.toolCallsExecuted,
          mutatingOrExecCount: activity.mutatingOrExecCount,
          activatedSkills: activatedSkills,
          frictionEvents: activity.frictionEvents,
          editedFiles: activity.editedFiles,
          jjDiffStat: jjDiffStat,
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
    );
    final effectiveConfig = _applyCustomizeConfig(baseConfig, customizeConfig);
    final effectiveHooks = effectiveConfig.hooks.contains(collector)
        ? effectiveConfig.hooks
        : <SyscallHook>[collector, ...effectiveConfig.hooks];
    final finalConfig = _cloneConfigWithHooks(effectiveConfig, effectiveHooks);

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
      return await mutex.synchronized(() async {
        final proc = await Process.run(
          jjExecutable,
          const <String>[
            '--no-pager',
            'diff',
            '--stat',
            '--ignore-working-copy',
          ],
          workingDirectory: workspaceRoot,
          runInShell: false,
          environment: JjDriver.buildNonInteractiveEnvironment(),
        );
        if (proc.exitCode != 0) {
          return '';
        }
        return (proc.stdout as String).trim();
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

  static KernelBootstrapConfig _cloneConfigWithHooks(
    KernelBootstrapConfig c,
    List<SyscallHook> hooks,
  ) {
    return KernelBootstrapConfig(
      workspaceHostRoot: c.workspaceHostRoot,
      agentHomeDir: c.agentHomeDir,
      personaId: c.personaId,
      executionRoots: c.executionRoots,
      runPhaseOverride: c.runPhaseOverride,
      sessionId: c.sessionId,
      sessionUuid: c.sessionUuid,
      startupModel: c.startupModel,
      startupFallbackModel: c.startupFallbackModel,
      startupReasoningEffort: c.startupReasoningEffort,
      systemInstruction: c.systemInstruction,
      approvalHandler: c.approvalHandler,
      hooks: hooks,
      enableAntiGitHabitGuard: c.enableAntiGitHabitGuard,
      llmDrivers: c.llmDrivers,
      llmRouter: c.llmRouter,
      envLoader: c.envLoader,
      redactor: c.redactor,
      localOllamaBaseUrl: c.localOllamaBaseUrl,
      ollamaCloudBaseUrl: c.ollamaCloudBaseUrl,
      openRouterBaseUrl: c.openRouterBaseUrl,
      openAiBaseUrl: c.openAiBaseUrl,
      geminiBaseUrl: c.geminiBaseUrl,
      nousPortalBaseUrl: c.nousPortalBaseUrl,
      openAiCompatBaseUrl: c.openAiCompatBaseUrl,
      modelPolicy: c.modelPolicy,
      execPolicy: c.execPolicy,
      onExecPolicyWarning: c.onExecPolicyWarning,
      keepAlive: c.keepAlive,
      requestTimeout: c.requestTimeout,
      ioCapConfig: c.ioCapConfig,
      quota: c.quota,
      maxStepsPerTurn: c.maxStepsPerTurn,
      jjExecutable: c.jjExecutable,
      projector: c.projector,
      extraSyscalls: c.extraSyscalls,
      extraToolSchemas: c.extraToolSchemas,
      onLlmStreamEvent: c.onLlmStreamEvent,
      onProcessLlmStreamEvent: c.onProcessLlmStreamEvent,
      contextWindowSource: c.contextWindowSource,
      contextWindowConfig: c.contextWindowConfig,
      pagerWatermarkConfig: c.pagerWatermarkConfig,
      pageFreshnessChecker: c.pageFreshnessChecker,
      onPagingReport: c.onPagingReport,
      enableStage2Multiprocess: c.enableStage2Multiprocess,
      enableStage3Team: c.enableStage3Team,
      maxContextTokens: c.maxContextTokens,
      dirtySwapBackend: c.dirtySwapBackend,
      mcpServers: c.mcpServers,
      mcpServerManager: c.mcpServerManager,
      stackedTaskManager: c.stackedTaskManager,
      childWorkerBackend: c.childWorkerBackend,
      quotaLedger: c.quotaLedger,
      leadCspace: c.leadCspace,
      maxActiveProcesses: c.maxActiveProcesses,
      skillsDirs: c.skillsDirs,
      skillsDirEnv: c.skillsDirEnv,
      llmHooks: c.llmHooks,
      txHooks: c.txHooks,
      webSearchBackend: c.webSearchBackend,
      repoLockRegistry: c.repoLockRegistry,
      providerExecutionQueue: c.providerExecutionQueue,
      clock: c.clock,
      contextReloadIdleThreshold: c.contextReloadIdleThreshold,
      enableStructuredStopSyscalls: c.enableStructuredStopSyscalls,
      executionPriority: c.executionPriority,
      boardCoordinator: c.boardCoordinator,
      isConsultSession: c.isConsultSession,
      consultBudget: c.consultBudget,
      onTeamEvent: c.onTeamEvent,
      jjWorkspaceName: c.jjWorkspaceName,
      jjWorkspaceRoot: c.jjWorkspaceRoot,
      initialJjTxContext: c.initialJjTxContext,
      // ignore: invalid_use_of_visible_for_testing_member
      webFetchTransport: c.webFetchTransport,
    );
  }
}
