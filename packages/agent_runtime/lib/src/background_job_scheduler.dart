import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import 'common/drainable_async_queue.dart';
import 'common/workspace_scoped_registry.dart';
import 'growth/growth_status_inspector.dart';
import 'growth/retro_job_recovery_service.dart';
import 'retrospective_runner.dart';
import 'skill_usage_tracker_hook.dart';
import 'trajectory_distiller.dart';

export 'growth/growth_status_inspector.dart'
    show GrowthEvent, GrowthTimelineEntry, GrowthTimelineSnapshot;

/// Callback invoked when new/updated skills are integrated into mainline so active sessions can overlay them.
typedef SkillsLearnedCallback = void Function(
  String agentHomeDir,
  String personaId,
  List<SkillManifest> learnedSkills, {
  String? growthNotice,
});

/// Daemon-level persistent background job scheduler independent of parent turns (`PARENT_TURN_ENDED`),
/// enforcing per-persona FIFO serialization, Clock DI idle triggering, startup crash recovery,
/// and clean `dispose()` rollback to `pending` ([D-808], [D-811], [D-814], [D-1919], `TA-03`).
class BackgroundJobScheduler {
  BackgroundJobScheduler({
    required this.repoLockRegistry,
    required this.providerQueue,
    RetrospectiveJobExecutor? executor,
    this.distiller = const TrajectoryDistiller(),
    this.retrospectiveIdleDelay = const Duration(minutes: 3),
    this.jjExecutable = 'jj',
    this.redactor,
    this.onGrowthEvent,
    this.onSkillsLearned,
    DateTime Function()? clock,
  })  : _clock = clock ?? DateTime.now,
        _jjCliRunner = JjCliRunner(jjExecutable: jjExecutable),
        _executor = executor ??
            RetrospectiveRunner(
              repoLockRegistry: repoLockRegistry,
              providerQueue: providerQueue,
              jjExecutable: jjExecutable,
              redactor: redactor,
              clock: clock,
            ) {
    _statusInspector = GrowthStatusInspector(
      repoLockRegistry: repoLockRegistry,
      jjCliRunner: _jjCliRunner,
      clock: _clock,
    );
    _recoveryService = RetroJobRecoveryService(
      repoLockRegistry: repoLockRegistry,
      jjCliRunner: _jjCliRunner,
      clock: _clock,
    );
    _idleWaiters = IdleWaiterGroup(
      isIdle: () => _inFlightJobs.isEmpty,
      isClosed: () => _disposed && _inFlightJobs.isEmpty,
    );
  }

  final JjRepositoryLockRegistry repoLockRegistry;
  final ProviderExecutionQueue providerQueue;
  final RetrospectiveJobExecutor _executor;
  final TrajectoryDistiller distiller;
  final Duration retrospectiveIdleDelay;
  final String jjExecutable;
  final JjCliRunner _jjCliRunner;
  final SecretRedactor? redactor;
  final void Function(GrowthEvent event)? onGrowthEvent;
  final SkillsLearnedCallback? onSkillsLearned;
  final DateTime Function() _clock;

  late final GrowthStatusInspector _statusInspector;
  late final RetroJobRecoveryService _recoveryService;
  late final IdleWaiterGroup _idleWaiters;

  final WorkspaceScopedRegistry<AsyncMutex> _personaJobLocks =
      WorkspaceScopedRegistry<AsyncMutex>();
  final Map<String, _PendingSessionTrajectory> _pendingBuffers =
      <String, _PendingSessionTrajectory>{};
  final Map<String, Timer> _idleTimers = <String, Timer>{};
  final Map<String, _IdleTimerMeta> _idleTimerMetas = <String, _IdleTimerMeta>{};
  final Map<String, String> _runningJobIdsByHomePersona = <String, String>{};
  final Map<String, List<ActivatedSkillRecord>> _lastTurnSkillsBySession =
      <String, List<ActivatedSkillRecord>>{};

  final Map<String, CancellationTokenSource> _activeCancelSources =
      <String, CancellationTokenSource>{};
  final Map<String, Future<BackgroundJobRecord>> _inFlightJobs =
      <String, Future<BackgroundJobRecord>>{};

  int _jobSeq = 0;
  bool _disposed = false;

  /// Number of jobs currently executing or queued in memory.
  int get inFlightJobCount => _inFlightJobs.length;

  /// Whether a session has an active idle timer waiting to trigger distillation.
  bool hasPendingIdleTimer(String sessionId) =>
      _idleTimers.containsKey(sessionId);

  /// Pure classifier distinguishing lightweight chitchat turns from substantive task turns ([D-808] §1.3).
  static bool isChitchatTurn({
    required int toolCallsExecuted,
    required int mutatingOrExecCount,
    required int frictionEventCount,
    bool isRollback = false,
    bool isExplicitReflect = false,
  }) {
    if (isRollback || isExplicitReflect) {
      return false;
    }
    return toolCallsExecuted <= 1 &&
        mutatingOrExecCount == 0 &&
        frictionEventCount == 0;
  }

  /// Cancels any pending idle timer for [sessionId] when a new prompt arrives so consecutive
  /// turns in the same task coalesce into a single retrospective job ([D-808] §1.3).
  void onPromptStarted(String sessionId) {
    _idleTimers.remove(sessionId)?.cancel();
    _idleTimerMetas.remove(sessionId);
  }

  /// Handles completion of a session turn: updates non-LLM skill telemetry/promotions and
  /// schedules an idle retrospective job for substantive Bot mode turns ([D-808], [D-811]).
  Future<SkillTelemetryUpdateResult?> onTurnCompleted({
    required String? agentHomeDir,
    required String personaId,
    required String sessionId,
    required int turnIndex,
    required String userInput,
    required String finalResponse,
    required bool succeeded,
    required bool suspended,
    required int toolCallsExecuted,
    required int mutatingOrExecCount,
    List<ActivatedSkillRecord> activatedSkills = const <ActivatedSkillRecord>[],
    List<TrajectoryFrictionEvent> frictionEvents =
        const <TrajectoryFrictionEvent>[],
    List<String> editedFiles = const <String>[],
    String jjDiffStat = '',
  }) async {
    // Mode A: never create background jobs or touch Bot Home telemetry ([D-808] §1.3).
    if (agentHomeDir == null || agentHomeDir.trim().isEmpty || _disposed) {
      return null;
    }

    final normalizedHome = p.normalize(p.absolute(agentHomeDir));
    _lastTurnSkillsBySession[sessionId] =
        List<ActivatedSkillRecord>.unmodifiable(activatedSkills);

    // Non-LLM skill telemetry & tentative -> verified auto-promotion ([D-811] §4.3).
    SkillTelemetryUpdateResult? telemetryResult;
    if (activatedSkills.isNotEmpty && !suspended) {
      telemetryResult = await _runTelemetryUpdate(
        agentHomeDir: normalizedHome,
        personaId: personaId,
        originSessionId: sessionId,
        activatedSkillNames: activatedSkills.map((s) => s.name),
        succeeded: succeeded,
        rollbackCorrection: false,
      );
    }

    // Hold retrospective trigger while suspended waiting for user input ([D-817] §5.2).
    if (suspended) {
      return telemetryResult;
    }

    // Chitchat boundary: no LLM retrospective job ([D-808] §1.3).
    if (isChitchatTurn(
      toolCallsExecuted: toolCallsExecuted,
      mutatingOrExecCount: mutatingOrExecCount,
      frictionEventCount: frictionEvents.length,
    )) {
      return telemetryResult;
    }

    // Accumulate substantive turn into pending buffer and (re)start idle timer.
    final buffer = _pendingBuffers.putIfAbsent(
      sessionId,
      () => _PendingSessionTrajectory(
        agentHomeDir: normalizedHome,
        personaId: personaId,
        originSessionId: sessionId,
        firstTurnIndex: turnIndex,
        initialUserPrompt: userInput,
      ),
    );
    buffer.bufferedTurnCount += 1;
    buffer.accumulator.addTurn(
      turnIndex: turnIndex,
      finalResponse: finalResponse,
      overwriteFinalResponseIfEmpty: true,
      outcome: succeeded ? 'succeeded' : 'failed',
      activatedSkills: activatedSkills,
      frictionEvents: frictionEvents,
      editedFiles: editedFiles,
      jjDiffStat: jjDiffStat,
    );

    _idleTimers.remove(sessionId)?.cancel();
    final startedAt = _clock().toUtc();
    final dueAt = startedAt.add(retrospectiveIdleDelay);
    _idleTimerMetas[sessionId] = _IdleTimerMeta(
      sessionId: sessionId,
      agentHomeDir: normalizedHome,
      personaId: personaId,
      startedAtUtc: startedAt,
      dueAtUtc: dueAt,
    );
    _idleTimers[sessionId] = Timer(retrospectiveIdleDelay, () {
      _idleTimers.remove(sessionId);
      _idleTimerMetas.remove(sessionId);
      if (!_disposed) {
        unawaited(_flushPendingBuffer(sessionId, triggerReason: 'idle_after_task'));
      }
    });

    return telemetryResult;
  }

  /// Flushes any buffered un-distilled trajectory immediately when a session ends or is evicted ([D-808] §1.3).
  Future<BackgroundJobRecord?> onSessionEndedOrEvicted(String sessionId) async {
    _idleTimers.remove(sessionId)?.cancel();
    _idleTimerMetas.remove(sessionId);
    if (_disposed || !_pendingBuffers.containsKey(sessionId)) {
      return null;
    }
    return _flushPendingBuffer(sessionId, triggerReason: 'session_evicted');
  }

  /// Handles `/rollback` (`_fm_agent_os/tx_rollback`): applies rollback telemetry correction,
  /// marks activated `tentative` skills as `[Suspect Tentative Skill]`, and immediately enqueues
  /// a retrospective job with zero idle delay ([D-808] §1.3, [D-811] §4.3).
  Future<BackgroundJobRecord?> onRollbackTriggered({
    required String? agentHomeDir,
    required String personaId,
    required String sessionId,
    String? userPromptSummary,
    String? rollbackReason,
    List<ActivatedSkillRecord>? activatedSkillsOverride,
  }) async {
    if (agentHomeDir == null || agentHomeDir.trim().isEmpty || _disposed) {
      return null;
    }
    final normalizedHome = p.normalize(p.absolute(agentHomeDir));
    _idleTimers.remove(sessionId)?.cancel();
    _idleTimerMetas.remove(sessionId);

    final buffer = _pendingBuffers.remove(sessionId);
    final acc = buffer?.accumulator;
    final skills = activatedSkillsOverride ??
        (acc != null && acc.activatedSkills.isNotEmpty
            ? acc.activatedSkills
            : (_lastTurnSkillsBySession[sessionId] ??
                const <ActivatedSkillRecord>[]));

    if (skills.isNotEmpty) {
      await _runTelemetryUpdate(
        agentHomeDir: normalizedHome,
        personaId: personaId,
        originSessionId: sessionId,
        activatedSkillNames: skills.map((s) => s.name),
        succeeded: false,
        rollbackCorrection: true,
      );
    }

    final suspectTentative = skills
        .where((s) => s.maturity == SkillMaturity.tentative)
        .map((s) => s.name)
        .toList(growable: false);

    final frictions = <TrajectoryFrictionEvent>[
      ...?acc?.frictionEvents,
      TrajectoryFrictionEvent(
        kind: 'syscall_error',
        syscallName: 'sys_tx_rollback',
        errorReason: 'ROLLBACK_REWORK',
        detail: rollbackReason ?? 'User triggered transaction rollback.',
      ),
    ];

    final distilled = distiller.distill(
      acc != null
          ? acc.toDistillInput(
              outcomeOverride: 'rolled_back',
              suspectTentativeSkills: suspectTentative,
              frictionEventsOverride: frictions,
            )
          : TrajectoryDistillInput(
              initialUserPrompt: userPromptSummary ?? 'Rolled back task',
              finalResponseSummary: rollbackReason ?? 'Task rolled back.',
              outcome: 'rolled_back',
              activatedSkills: skills,
              suspectTentativeSkills: suspectTentative,
              frictionEvents: frictions,
            ),
      redactor: redactor,
    );

    final record = _createRecord(
      agentHomeDir: normalizedHome,
      personaId: personaId,
      originSessionId: sessionId,
      originTurnRange: acc == null
          ? const <int>[]
          : <int>[acc.firstTurnIndex, acc.lastTurnIndex],
      triggerReason: 'rollback',
      trajectory: distilled,
    );

    await BackgroundJobStore(agentHomeDir: normalizedHome).save(record);
    _dispatchJob(record);
    return record;
  }

  /// Manually triggers a retrospective job (`_fm_agent_os/reflect` / CLI `/reflect`; `TA-03`).
  Future<BackgroundJobRecord> triggerReflectNow({
    required String agentHomeDir,
    required String personaId,
    required String originSessionId,
    bool wait = true,
    BackgroundJobKind kind = BackgroundJobKind.retrospective,
    TrajectoryDistillInput? fallbackInput,
  }) async {
    final normalizedHome = p.normalize(p.absolute(agentHomeDir));
    _idleTimers.remove(originSessionId)?.cancel();
    _idleTimerMetas.remove(originSessionId);

    final buffer = _pendingBuffers.remove(originSessionId);
    final DistilledTrajectory distilled;
    final List<int> turnRange;

    if (buffer != null) {
      distilled = distiller.distill(
        buffer.accumulator.toDistillInput(),
        redactor: redactor,
      );
      turnRange = <int>[
        buffer.accumulator.firstTurnIndex,
        buffer.accumulator.lastTurnIndex,
      ];
    } else if (fallbackInput != null) {
      distilled = distiller.distill(fallbackInput, redactor: redactor);
      turnRange = const <int>[];
    } else {
      distilled = distiller.distill(
        TrajectoryDistillInput(
          initialUserPrompt: 'Manual reflection requested via /reflect.',
          finalResponseSummary: 'Session reflection triggered explicitly.',
          outcome: 'succeeded',
          activatedSkills: _lastTurnSkillsBySession[originSessionId] ??
              const <ActivatedSkillRecord>[],
        ),
        redactor: redactor,
      );
      turnRange = const <int>[];
    }

    final record = _createRecord(
      agentHomeDir: normalizedHome,
      personaId: personaId,
      originSessionId: originSessionId,
      originTurnRange: turnRange,
      triggerReason: 'manual_reflect',
      kind: kind,
      trajectory: distilled,
    );

    await BackgroundJobStore(agentHomeDir: normalizedHome).save(record);
    final future = _dispatchJob(record);
    if (wait) {
      return future;
    }
    return record;
  }

  /// Triggers manual retrospective reflection for [personaId] even when no live
  /// chat session is open yet, preferring any pending trajectory buffer for
  /// `(agentHomeDir, personaId)` and otherwise falling back to `manual:<personaId>` ([D-1410]).
  Future<BackgroundJobRecord> triggerReflectForPersona({
    required String agentHomeDir,
    required String personaId,
    String? originSessionId,
    bool wait = true,
    BackgroundJobKind kind = BackgroundJobKind.retrospective,
    TrajectoryDistillInput? fallbackInput,
  }) {
    final normalizedHome = p.normalize(p.absolute(agentHomeDir));
    final normHomeKey = _canonicalKeyForHome(normalizedHome);
    final targetPersonaLower = personaId.trim().toLowerCase();

    var resolvedSessionId = originSessionId?.trim() ?? '';
    if (resolvedSessionId.isEmpty) {
      for (final entry in _pendingBuffers.entries) {
        final buf = entry.value;
        if (_canonicalKeyForHome(buf.agentHomeDir) == normHomeKey &&
            buf.personaId.trim().toLowerCase() == targetPersonaLower) {
          resolvedSessionId = entry.key;
          break;
        }
      }
    }
    if (resolvedSessionId.isEmpty) {
      resolvedSessionId = 'manual:${personaId.trim()}';
    }

    return triggerReflectNow(
      agentHomeDir: normalizedHome,
      personaId: personaId.trim(),
      originSessionId: resolvedSessionId,
      wait: wait,
      kind: kind,
      fallbackInput: fallbackInput,
    );
  }

  /// Updates non-LLM skill telemetry & tentative->verified maturity promotions
  /// when an external supervisor confirms task completion or rework ([D-2007]).
  Future<SkillTelemetryUpdateResult?> recordSupervisedSkillOutcome({
    required String agentHomeDir,
    required String personaId,
    required String originSessionId,
    required Iterable<String> activatedSkillNames,
    required bool succeeded,
    bool rollbackCorrection = false,
  }) async {
    if (agentHomeDir.trim().isEmpty || _disposed) {
      return null;
    }
    final normalizedHome = p.normalize(p.absolute(agentHomeDir));
    return _runTelemetryUpdate(
      agentHomeDir: normalizedHome,
      personaId: personaId,
      originSessionId: originSessionId,
      activatedSkillNames: activatedSkillNames,
      succeeded: succeeded,
      rollbackCorrection: rollbackCorrection,
    );
  }

  /// Records final skill telemetry outcome for a completed or reworked Kanban card (`[D-911]` §3.2).
  ///
  /// Legacy thin delegate to [recordSupervisedSkillOutcome] ([D-2007]);
  /// kept for migration compatibility, removal is WP-3A.
  Future<SkillTelemetryUpdateResult?> recordCardOutcome({
    required String? agentHomeDir,
    required String personaId,
    required String cardId,
    required Iterable<String> activatedSkillNames,
    required bool succeeded,
  }) {
    if (agentHomeDir == null) {
      return Future<SkillTelemetryUpdateResult?>.value(null);
    }
    return recordSupervisedSkillOutcome(
      agentHomeDir: agentHomeDir,
      personaId: personaId,
      originSessionId: 'card:$cardId',
      activatedSkillNames: activatedSkillNames,
      succeeded: succeeded,
    );
  }

  /// Distills [distillInput] (with optional [outcomeOverride], e.g. `'rework_requested'`)
  /// and enqueues a persistent FIFO [BackgroundJobRecord] without any Kanban coupling ([D-2007]).
  Future<BackgroundJobRecord?> enqueueSupervisedRetrospective({
    required String agentHomeDir,
    required String personaId,
    required String originSessionId,
    required String triggerReason,
    required TrajectoryDistillInput distillInput,
    String? outcomeOverride,
    List<int> originTurnRange = const <int>[],
    bool wait = false,
  }) async {
    if (agentHomeDir.trim().isEmpty || _disposed) {
      return null;
    }
    final normalizedHome = p.normalize(p.absolute(agentHomeDir));
    final cleanOverride = outcomeOverride?.trim();
    final isReworkOverride =
        cleanOverride != null && cleanOverride.toLowerCase() == 'rework_requested';

    final suspectTentative = isReworkOverride
        ? distillInput.activatedSkills
            .where((s) => s.maturity == SkillMaturity.tentative)
            .map((s) => s.name)
            .toList(growable: false)
        : distillInput.suspectTentativeSkills;

    final effectiveFrictions =
        List<TrajectoryFrictionEvent>.of(distillInput.frictionEvents);
    if (isReworkOverride &&
        !effectiveFrictions
            .any((e) => e.errorReason == 'CARD_REWORK_REQUESTED')) {
      final suspectPrefix = suspectTentative.isEmpty
          ? ''
          : '${suspectTentative.map((n) => '[Suspect Tentative Skill: $n]').join(' ')} ';
      final cleanSummary = distillInput.finalResponseSummary.trim();
      effectiveFrictions.insert(
        0,
        TrajectoryFrictionEvent(
          kind: 'syscall_error',
          syscallName: '',
          errorReason: 'SUPERVISED_REWORK_REQUESTED',
          detail:
              '${suspectPrefix}Supervisor requested rework: ${cleanSummary.isEmpty ? 'No comment provided.' : cleanSummary}',
        ),
      );
    }

    final rawDistilled = distiller.distill(
      TrajectoryDistillInput(
        initialUserPrompt: distillInput.initialUserPrompt,
        finalResponseSummary: distillInput.finalResponseSummary,
        outcome: isReworkOverride ? 'failed' : distillInput.outcome,
        activatedSkills: distillInput.activatedSkills,
        suspectTentativeSkills: suspectTentative,
        frictionEvents: effectiveFrictions,
        editedFiles: distillInput.editedFiles,
        jjDiffStat: distillInput.jjDiffStat,
      ),
      redactor: redactor,
    );

    final distilled = (cleanOverride != null && cleanOverride.isNotEmpty)
        ? DistilledTrajectory(
            initialUserPrompt: rawDistilled.initialUserPrompt,
            finalResponseSummary: rawDistilled.finalResponseSummary,
            outcome: cleanOverride,
            activatedSkills: rawDistilled.activatedSkills,
            suspectTentativeSkills: rawDistilled.suspectTentativeSkills,
            frictionEvents: rawDistilled.frictionEvents,
            editedFiles: rawDistilled.editedFiles,
            jjDiffStat: rawDistilled.jjDiffStat,
            estimatedTokens: rawDistilled.estimatedTokens,
          )
        : rawDistilled;

    final record = _createRecord(
      agentHomeDir: normalizedHome,
      personaId: personaId,
      originSessionId: originSessionId,
      originTurnRange: originTurnRange,
      triggerReason: triggerReason,
      trajectory: distilled,
    );

    final store = BackgroundJobStore(agentHomeDir: normalizedHome);
    final saveFuture = store.save(record);
    final future = _dispatchJob(record, pendingPersist: saveFuture);
    await saveFuture;
    return wait ? future : record;
  }

  /// Immediately enqueues a persistent retrospective job for a completed or reworked Kanban card
  /// without waiting for the 3-minute idle delay (`[D-911]` §3.2).
  ///
  /// Legacy thin delegate to [enqueueSupervisedRetrospective] ([D-2007]);
  /// kept for migration compatibility, removal is WP-3A.
  Future<BackgroundJobRecord?> enqueueCardRetrospective({
    required String? agentHomeDir,
    required String personaId,
    required String cardId,
    required String cardTitle,
    String acceptanceCriteria = '',
    required String outcome,
    String finalResponseSummary = '',
    String? reworkComment,
    List<ActivatedSkillRecord> activatedSkills = const <ActivatedSkillRecord>[],
    List<TrajectoryFrictionEvent> frictionEvents =
        const <TrajectoryFrictionEvent>[],
    List<String> editedFiles = const <String>[],
    String jjDiffStat = '',
    bool wait = false,
  }) async {
    if (agentHomeDir == null || agentHomeDir.trim().isEmpty || _disposed) {
      return null;
    }
    final isRework = outcome.trim().toLowerCase() == 'rework_requested';

    final suspectTentative = isRework
        ? activatedSkills
            .where((s) => s.maturity == SkillMaturity.tentative)
            .map((s) => s.name)
            .toList(growable: false)
        : const <String>[];

    final effectiveFrictions = <TrajectoryFrictionEvent>[];
    if (isRework) {
      final cleanComment = (reworkComment ?? '').trim();
      final suspectPrefix = suspectTentative.isEmpty
          ? ''
          : '${suspectTentative.map((n) => '[Suspect Tentative Skill: $n]').join(' ')} ';
      effectiveFrictions.add(
        TrajectoryFrictionEvent(
          kind: 'syscall_error',
          syscallName: 'sys_board_transition',
          errorReason: 'CARD_REWORK_REQUESTED',
          detail:
              '${suspectPrefix}Reviewer requested rework for card "$cardId": '
              '${cleanComment.isEmpty ? 'No comment provided.' : cleanComment}',
        ),
      );
    }
    effectiveFrictions.addAll(frictionEvents);

    final goalBuf = StringBuffer('Card $cardId: $cardTitle');
    if (acceptanceCriteria.trim().isNotEmpty) {
      goalBuf.write('\nAcceptance Criteria: ${acceptanceCriteria.trim()}');
    }

    return enqueueSupervisedRetrospective(
      agentHomeDir: agentHomeDir,
      personaId: personaId,
      originSessionId: 'card:$cardId',
      triggerReason: isRework ? 'card_rework' : 'card_done',
      distillInput: TrajectoryDistillInput(
        initialUserPrompt: goalBuf.toString(),
        finalResponseSummary: finalResponseSummary.trim().isNotEmpty
            ? finalResponseSummary
            : (isRework
                ? (reworkComment ?? 'Card rework requested.')
                : 'Card "$cardId" approved and completed.'),
        outcome: isRework ? 'failed' : outcome,
        activatedSkills: activatedSkills,
        suspectTentativeSkills: suspectTentative,
        frictionEvents: effectiveFrictions,
        editedFiles: editedFiles,
        jjDiffStat: jjDiffStat,
      ),
      outcomeOverride: isRework ? 'rework_requested' : outcome,
      wait: wait,
    );
  }

  /// Directly enqueues a pre-built [BackgroundJobRecord] (persisting it and starting FIFO execution).
  Future<BackgroundJobRecord> enqueueJob(
    BackgroundJobRecord record, {
    bool wait = false,
  }) async {
    final store = BackgroundJobStore(agentHomeDir: record.agentHomeDir);
    final saveFuture = store.save(record);
    // Synchronously acquire FIFO slot on `_personaJobLocks` BEFORE awaiting async NTFS I/O
    // so concurrent enqueue calls strictly preserve call arrival order ([D-814]).
    final future = _dispatchJob(record, pendingPersist: saveFuture);
    await saveFuture;
    return wait ? future : record;
  }

  /// Recovers unfinished (`running` / `pending`) persistent jobs for [agentHomeDir] on daemon startup,
  /// preventing double-integration and cleaning stale `ws-retro-*` directories ([D-808] §1.4).
  Future<List<BackgroundJobRecord>> recoverJobsForAgentHome(
    String agentHomeDir, {
    bool force = false,
  }) =>
      _recoveryService.recoverJobsForAgentHome(
        agentHomeDir,
        force: force,
        dispatchJob: _dispatchJob,
      );

  /// Waits for all currently in-flight jobs to complete (useful in tests and graceful drains).
  Future<void> waitForAllInFlight() async {
    while (_inFlightJobs.isNotEmpty) {
      final snapshot = List<Future<BackgroundJobRecord>>.from(
        _inFlightJobs.values,
      );
      await Future.wait<BackgroundJobRecord>(snapshot);
    }
  }

  /// Deterministically waits until all in-flight and freshly scheduled jobs settle (`TA-P4-05`).
  Future<void> waitForIdle({Duration? timeout}) =>
      _idleWaiters.waitForIdle(timeout: timeout);

  /// Queries Bot Home `[growth:*]` / `[genesis:*]` commit history, changed files/diff stats,
  /// `conflict_pending` jobs, and shared skill promotion proposals (`[D-811]` §4.4, `[D-913]` §5.1, `TA-P4-03`).
  Future<GrowthTimelineSnapshot> growthTimeline(String agentHomeDir) =>
      _statusInspector.growthTimeline(agentHomeDir);

  /// Returns counts of `pending`, `running`, and `conflictPending` jobs for `_fm_agent_os/status`.
  Future<Map<String, int>> statusCountsForAgentHome(String agentHomeDir) =>
      _statusInspector.statusCountsForAgentHome(agentHomeDir);

  /// Non-destructive, lock-free real-time snapshot of retrospective buffers, idle timers,
  /// active reflecting jobs, and recent job history for [agentHomeDir] ([D-1410]).
  Future<Map<String, dynamic>> inspectGrowthStatus(
    String agentHomeDir, {
    int recentJobLimit = 30,
  }) =>
      _statusInspector.inspectGrowthStatus(
        agentHomeDir,
        recentJobLimit: recentJobLimit,
        inFlightJobCount: inFlightJobCount,
        retrospectiveIdleDelay: retrospectiveIdleDelay,
        pendingBuffers: _pendingBuffers.values.map(
          (b) => GrowthPendingBufferSnapshot(
            agentHomeDir: b.agentHomeDir,
            personaId: b.personaId,
            originSessionId: b.originSessionId,
            bufferedTurnCount: b.bufferedTurnCount,
            bufferedFrictionCount: b.accumulator.frictionEvents.length,
            activatedSkillNames: b.accumulator.activatedSkills
                .map((s) => s.name)
                .toList(growable: false),
            editedFileCount: b.accumulator.editedFiles.length,
          ),
        ),
        idleTimers: _idleTimerMetas.values.map(
          (m) => GrowthIdleTimerSnapshot(
            sessionId: m.sessionId,
            agentHomeDir: m.agentHomeDir,
            personaId: m.personaId,
            dueAtUtc: m.dueAtUtc,
          ),
        ),
        runningJobIdsByHomePersona: _runningJobIdsByHomePersona,
      );

  /// Cleanly stops the scheduler on daemon shutdown: cancels idle timers, cancels running jobs,
  /// awaits `ws-retro-*` cleanup, and atomically reverts interrupted jobs to `status: "pending"` (`TA-03`).
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;

    for (final timer in _idleTimers.values) {
      timer.cancel();
    }
    _idleTimers.clear();
    _idleTimerMetas.clear();

    for (final source in _activeCancelSources.values) {
      source.cancel('BackgroundJobScheduler.dispose');
    }

    await waitForAllInFlight();
    _idleWaiters.closeAllWaiters();
  }

  Future<BackgroundJobRecord?> _flushPendingBuffer(
    String sessionId, {
    required String triggerReason,
  }) async {
    final buffer = _pendingBuffers.remove(sessionId);
    if (buffer == null) {
      return null;
    }

    final distilled = distiller.distill(
      buffer.accumulator.toDistillInput(),
      redactor: redactor,
    );

    final record = _createRecord(
      agentHomeDir: buffer.agentHomeDir,
      personaId: buffer.personaId,
      originSessionId: buffer.originSessionId,
      originTurnRange: <int>[
        buffer.accumulator.firstTurnIndex,
        buffer.accumulator.lastTurnIndex,
      ],
      triggerReason: triggerReason,
      trajectory: distilled,
    );

    await BackgroundJobStore(agentHomeDir: buffer.agentHomeDir).save(record);
    _dispatchJob(record);
    return record;
  }

  Future<BackgroundJobRecord> _dispatchJob(
    BackgroundJobRecord initialRecord, {
    Future<void>? pendingPersist,
  }) {
    final existing = _inFlightJobs[initialRecord.jobId];
    if (existing != null) {
      return existing;
    }

    final personaLockKey =
        '${_canonicalKeyForHome(initialRecord.agentHomeDir)}::${initialRecord.personaId}';
    final personaLock =
        _personaJobLocks.getOrCreate(personaLockKey, AsyncMutex.new);
    final cancelSource = CancellationTokenSource();
    final cancelToken = cancelSource.token;
    _activeCancelSources[initialRecord.jobId] = cancelSource;

    final future = personaLock.synchronized(() async {
      if (pendingPersist != null) {
        await pendingPersist;
      }
      final store = BackgroundJobStore(agentHomeDir: initialRecord.agentHomeDir);

      // If disposed while waiting in persona FIFO queue, leave persisted as pending.
      if (_disposed || cancelToken.isCancelled) {
        final pendingRec = initialRecord.copyWith(
          status: BackgroundJobStatus.pending,
          updatedAtUtc: _clock().toUtc().toIso8601String(),
        );
        await store.save(pendingRec);
        return pendingRec;
      }

      // Mark running atomically on disk before executing.
      final runningRec = initialRecord.copyWith(
        status: BackgroundJobStatus.running,
        updatedAtUtc: _clock().toUtc().toIso8601String(),
      );
      await store.save(runningRec);
      _runningJobIdsByHomePersona[personaLockKey] = runningRec.jobId;
      onGrowthEvent?.call(
        GrowthEvent(
          agentHomeDir: runningRec.agentHomeDir,
          personaId: runningRec.personaId,
          jobId: runningRec.jobId,
          kind: 'job_started',
          triggerReason: runningRec.triggerReason,
        ),
      );

      final RetrospectiveRunResult runResult;
      try {
        runResult = await _executor.runJob(
          runningRec,
          cancelToken: cancelToken,
        );
      } finally {
        if (_runningJobIdsByHomePersona[personaLockKey] == runningRec.jobId) {
          _runningJobIdsByHomePersona.remove(personaLockKey);
        }
      }

      // If interrupted by dispose(), atomically revert status back to pending (`TA-03`).
      if ((_disposed || cancelToken.isCancelled) &&
          runResult.status == BackgroundJobStatus.cancelled) {
        final reverted = runningRec.copyWith(
          status: BackgroundJobStatus.pending,
          updatedAtUtc: _clock().toUtc().toIso8601String(),
        );
        await store.save(reverted);
        return reverted;
      }

      final finalRec = runningRec.copyWith(
        status: runResult.status,
        updatedAtUtc: _clock().toUtc().toIso8601String(),
        result: runResult.toJobResult(),
      );
      await store.save(finalRec);

      // Notify active sessions & ACP growth_event subscribers.
      if (runResult.status == BackgroundJobStatus.completed) {
        if (runResult.learnedSkillManifests.isNotEmpty ||
            runResult.journalAppended) {
          final notice = runResult.mutatedSkills.isNotEmpty
              ? '[Growth Notice] Learned/updated skills: ${runResult.mutatedSkills.join(', ')}'
              : (runResult.journalAppended
                  ? '[Growth Notice] Episodic journal updated by retrospective.'
                  : null);
          onSkillsLearned?.call(
            finalRec.agentHomeDir,
            finalRec.personaId,
            runResult.learnedSkillManifests,
            growthNotice: notice,
          );
        }
        onGrowthEvent?.call(
          GrowthEvent(
            agentHomeDir: finalRec.agentHomeDir,
            personaId: finalRec.personaId,
            jobId: finalRec.jobId,
            kind: _mapActionToEventKind(runResult.action),
            skills: runResult.mutatedSkills,
            jjChangeId: runResult.integratedChangeId,
            triggerReason: finalRec.triggerReason,
          ),
        );
      } else if (runResult.status == BackgroundJobStatus.conflictPending) {
        onGrowthEvent?.call(
          GrowthEvent(
            agentHomeDir: finalRec.agentHomeDir,
            personaId: finalRec.personaId,
            jobId: finalRec.jobId,
            kind: 'conflict_pending',
            skills: runResult.mutatedSkills,
            jjChangeId: runResult.conflictedChangeId,
            conflictedFiles: runResult.conflictedFiles,
            triggerReason: finalRec.triggerReason,
          ),
        );
      } else if (runResult.status == BackgroundJobStatus.noop) {
        onGrowthEvent?.call(
          GrowthEvent(
            agentHomeDir: finalRec.agentHomeDir,
            personaId: finalRec.personaId,
            jobId: finalRec.jobId,
            kind: 'noop',
            triggerReason: finalRec.triggerReason,
            noopReason: runResult.noopReason,
          ),
        );
      } else if (runResult.status == BackgroundJobStatus.failed) {
        onGrowthEvent?.call(
          GrowthEvent(
            agentHomeDir: finalRec.agentHomeDir,
            personaId: finalRec.personaId,
            jobId: finalRec.jobId,
            kind: 'job_failed',
            triggerReason: finalRec.triggerReason,
            errorMessage: runResult.errorMessage,
          ),
        );
      }

      return finalRec;
    });

    _inFlightJobs[initialRecord.jobId] = future;
    future.whenComplete(() {
      _inFlightJobs.remove(initialRecord.jobId);
      _activeCancelSources.remove(initialRecord.jobId);
      _idleWaiters.notifyStateChanged();
    });
    return future;
  }

  Future<SkillTelemetryUpdateResult?> _runTelemetryUpdate({
    required String agentHomeDir,
    required String personaId,
    required String originSessionId,
    required Iterable<String> activatedSkillNames,
    required bool succeeded,
    required bool rollbackCorrection,
  }) async {
    final jjDriver = JjDriver.forWorkspace(
      agentHomeDir,
      jjExecutable: jjExecutable,
      lockRegistry: Directory(p.join(agentHomeDir, '.jj')).existsSync()
          ? repoLockRegistry
          : null,
    );
    final updater = SkillTelemetryUpdater(
      jjDriver: jjDriver,
      clock: _clock,
    );
    final res = await updater.recordRunOutcome(
      agentHomeDir: agentHomeDir,
      personaId: personaId,
      activatedSkillNames: activatedSkillNames,
      succeeded: succeeded,
      originSessionId: originSessionId,
      rollbackCorrection: rollbackCorrection,
    );
    if (!res.ok) {
      return null;
    }
    final result = res.value!;
    if (result.hasPromotions) {
      onGrowthEvent?.call(
        GrowthEvent(
          agentHomeDir: agentHomeDir,
          personaId: personaId,
          jobId: 'promote_${_nextJobId()}',
          kind: 'skill_promoted',
          skills: result.promotedSkills,
          jjChangeId: result.promotionChangeId,
          contextId: 'growth:governance',
          runPhase: 'retrospective',
        ),
      );
    }
    return result;
  }

  BackgroundJobRecord _createRecord({
    required String agentHomeDir,
    required String personaId,
    required String originSessionId,
    required List<int> originTurnRange,
    required String triggerReason,
    required DistilledTrajectory trajectory,
    BackgroundJobKind kind = BackgroundJobKind.retrospective,
  }) {
    final nowUtc = _clock().toUtc().toIso8601String();
    return BackgroundJobRecord(
      jobId: _nextJobId(),
      kind: kind,
      status: BackgroundJobStatus.pending,
      agentHomeDir: agentHomeDir,
      personaId: personaId,
      originSessionId: originSessionId,
      originTurnRange: originTurnRange,
      triggerReason: triggerReason,
      createdAtUtc: nowUtc,
      updatedAtUtc: nowUtc,
      trajectory: trajectory.toJson(),
    );
  }

  String _nextJobId() {
    _jobSeq += 1;
    final now = _clock().toUtc();
    final y = now.year.toString().padLeft(4, '0');
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    final ss = now.second.toString().padLeft(2, '0');
    final seq = _jobSeq.toString().padLeft(4, '0');
    final rand = Random.secure()
        .nextInt(0xFFFF)
        .toRadixString(16)
        .padLeft(4, '0');
    return '$y$m${d}T$hh$mm${ss}Z_${seq}_$rand';
  }

  String _canonicalKeyForHome(String normalizedHome) =>
      WorkspaceScopedRegistry.normalizePathKey(
        normalizedHome,
        resolveJjCanonicalStore: true,
      );

  static String _mapActionToEventKind(String? action) {
    return switch (action) {
      'create' => 'skill_created',
      'patch' => 'skill_patched',
      'consolidate' => 'skill_consolidated',
      'journal_append' || 'memory_consolidate' => 'journal_appended',
      _ => 'skill_created',
    };
  }
}

class _PendingSessionTrajectory {
  _PendingSessionTrajectory({
    required this.agentHomeDir,
    required this.personaId,
    required this.originSessionId,
    required int firstTurnIndex,
    required String initialUserPrompt,
  }) : accumulator = TrajectoryAccumulator(
          firstTurnIndex: firstTurnIndex,
          initialUserPrompt: initialUserPrompt,
        );

  final String agentHomeDir;
  final String personaId;
  final String originSessionId;
  final TrajectoryAccumulator accumulator;
  int bufferedTurnCount = 0;
}

class _IdleTimerMeta {
  const _IdleTimerMeta({
    required this.sessionId,
    required this.agentHomeDir,
    required this.personaId,
    required this.startedAtUtc,
    required this.dueAtUtc,
  });

  final String sessionId;
  final String agentHomeDir;
  final String personaId;
  final DateTime startedAtUtc;
  final DateTime dueAtUtc;
}
