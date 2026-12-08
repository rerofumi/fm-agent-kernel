import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import 'board/persona_board_syscalls.dart' show listPersonaIdsInBotHome;
import 'retrospective_runner.dart';
import 'skill_usage_tracker_hook.dart';
import 'trajectory_distiller.dart';

/// Structured notification payload for `_fm_agent_os/growth_event` ([D-811] §4.4, [D-814], [D-914]).
class GrowthEvent {
  GrowthEvent({
    required this.agentHomeDir,
    required this.personaId,
    required this.jobId,
    required this.kind,
    List<String> skills = const <String>[],
    this.jjChangeId,
    List<String> conflictedFiles = const <String>[],
    String? contextId,
    this.runPhase = 'retrospective',
    this.triggerReason,
    this.noopReason,
    this.errorMessage,
  })  : skills = List<String>.unmodifiable(skills),
        conflictedFiles = List<String>.unmodifiable(conflictedFiles),
        contextId = (contextId != null && contextId.trim().isNotEmpty)
            ? contextId.trim()
            : 'retro:$jobId';

  final String agentHomeDir;
  final String personaId;
  final String jobId;

  /// One of `'job_started'`, `'skill_created'`, `'skill_patched'`,
  /// `'skill_consolidated'`, `'skill_promoted'`, `'skill_promoted_shared'`,
  /// `'growth_reverted'`, `'journal_appended'`, `'noop'`, `'conflict_pending'`,
  /// `'job_failed'`.
  final String kind;
  final List<String> skills;
  final String? jjChangeId;
  final List<String> conflictedFiles;

  /// Context identifier (`'retro:<jobId>'` for retrospective jobs, `'growth:governance'` for promotions/reverts; [D-914]).
  final String contextId;

  /// Execution phase identifier (defaults to `'retrospective'`; [D-914]).
  final String runPhase;

  /// Trigger reason for the job (e.g. `'idle_after_task'`, `'manual_reflect'`, `'card_done'`) ([D-1410]).
  final String? triggerReason;

  /// Diagnostic explanation when `kind == 'noop'` ([D-1410]).
  final String? noopReason;

  /// Failure explanation when `kind == 'job_failed'` ([D-1410]).
  final String? errorMessage;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'agentHomeDir': agentHomeDir,
        'personaId': personaId,
        'contextId': contextId,
        'runPhase': runPhase,
        'actor': <String, dynamic>{
          'personaId': personaId,
          'contextId': contextId,
          'runPhase': runPhase,
        },
        'jobId': jobId,
        'kind': kind,
        'skills': skills,
        'jjChangeId': jjChangeId,
        if (conflictedFiles.isNotEmpty) 'conflictedFiles': conflictedFiles,
        if (triggerReason != null) 'triggerReason': triggerReason,
        if (noopReason != null) 'noopReason': noopReason,
        if (errorMessage != null) 'errorMessage': errorMessage,
      };
}

/// Callback invoked when new/updated skills are integrated into mainline so active sessions can overlay them.
typedef SkillsLearnedCallback = void Function(
  String agentHomeDir,
  String personaId,
  List<SkillManifest> learnedSkills, {
  String? growthNotice,
});

/// Growth timeline entry parsed from Bot Home `jj` history ([D-811] §4.4, [D-913] §5.1).
class GrowthTimelineEntry {
  GrowthTimelineEntry({
    required this.changeId,
    required this.commitId,
    required this.description,
    String? personaId,
    this.timestamp = '',
    List<String> changedFiles = const <String>[],
    this.diffStat = '',
  })  : personaId = (personaId != null && personaId.trim().isNotEmpty)
            ? personaId.trim()
            : extractPersonaIdFromDescription(description),
        changedFiles = List<String>.unmodifiable(changedFiles);

  final String changeId;
  final String commitId;
  final String description;
  final String personaId;
  final String timestamp;
  final List<String> changedFiles;
  final String diffStat;

  /// Extracts `<personaId>` from `[growth:<personaId>]` or `[genesis:<personaId>]` commit descriptions.
  static String extractPersonaIdFromDescription(String description) {
    final match = RegExp(r'\[(?:growth|genesis):([a-zA-Z0-9_-]+)\]')
        .firstMatch(description);
    return match?.group(1) ?? 'default';
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'changeId': changeId,
        'commitId': commitId,
        'description': description,
        'personaId': personaId,
        'timestamp': timestamp,
        'changedFiles': changedFiles,
        'diffStat': diffStat,
      };
}

/// Combined growth timeline, pending conflict jobs, and shared skill promotion proposals
/// for `/growth` (`_fm_agent_os/growth_timeline`; [D-811] §4.4, [D-913] §5.1).
class GrowthTimelineSnapshot {
  GrowthTimelineSnapshot({
    List<GrowthTimelineEntry> commits = const <GrowthTimelineEntry>[],
    List<BackgroundJobRecord> conflictPendingJobs =
        const <BackgroundJobRecord>[],
    List<Map<String, dynamic>> sharedSkillProposals =
        const <Map<String, dynamic>>[],
  })  : commits = List<GrowthTimelineEntry>.unmodifiable(commits),
        conflictPendingJobs =
            List<BackgroundJobRecord>.unmodifiable(conflictPendingJobs),
        sharedSkillProposals = List<Map<String, dynamic>>.unmodifiable(
          sharedSkillProposals
              .map((m) => Map<String, dynamic>.unmodifiable(m)),
        );

  final List<GrowthTimelineEntry> commits;
  final List<BackgroundJobRecord> conflictPendingJobs;
  final List<Map<String, dynamic>> sharedSkillProposals;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'commits': commits.map((c) => c.toJson()).toList(growable: false),
        'conflictPendingJobs':
            conflictPendingJobs.map((j) => j.toJson()).toList(growable: false),
        'sharedSkillProposals': sharedSkillProposals,
      };
}

/// Daemon-level persistent background job scheduler independent of parent turns (`PARENT_TURN_ENDED`),
/// enforcing per-persona FIFO serialization, Clock DI idle triggering, startup crash recovery,
/// and clean `dispose()` rollback to `pending` ([D-808], [D-811], [D-814], `TA-03`).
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
            );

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

  final Map<String, AsyncMutex> _personaJobLocks = <String, AsyncMutex>{};
  final Map<String, _PendingSessionTrajectory> _pendingBuffers =
      <String, _PendingSessionTrajectory>{};
  final Map<String, Timer> _idleTimers = <String, Timer>{};
  final Map<String, _IdleTimerMeta> _idleTimerMetas = <String, _IdleTimerMeta>{};
  final Map<String, String> _runningJobIdsByHomePersona = <String, String>{};
  final Map<String, List<ActivatedSkillRecord>> _lastTurnSkillsBySession =
      <String, List<ActivatedSkillRecord>>{};
  final Set<String> _recoveredHomes = <String>{};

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

    // Apply rollback telemetry correction (success_count - 1, rework_count + 1).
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
  ///
  /// When [wait] is `true` (default), awaits full execution, mainline integration, and
  /// `ws-retro-<jobId>` directory deletion before returning the final [BackgroundJobRecord].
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

  /// Records final skill telemetry outcome for a completed or reworked Kanban card (`[D-911]` §3.2).
  ///
  /// Invoked strictly on confirmed board transitions (`review -> done` with `succeeded: true`,
  /// or `review -> in_progress` / rework escalation with `succeeded: false`), never on
  /// intermediate card turns.
  Future<SkillTelemetryUpdateResult?> recordCardOutcome({
    required String? agentHomeDir,
    required String personaId,
    required String cardId,
    required Iterable<String> activatedSkillNames,
    required bool succeeded,
  }) async {
    if (agentHomeDir == null || agentHomeDir.trim().isEmpty || _disposed) {
      return null;
    }
    final normalizedHome = p.normalize(p.absolute(agentHomeDir));
    return _runTelemetryUpdate(
      agentHomeDir: normalizedHome,
      personaId: personaId,
      originSessionId: 'card:$cardId',
      activatedSkillNames: activatedSkillNames,
      succeeded: succeeded,
      rollbackCorrection: false,
    );
  }

  /// Immediately enqueues a persistent retrospective job for a completed or reworked Kanban card
  /// without waiting for the 3-minute idle delay (`[D-911]` §3.2).
  ///
  /// When [outcome] is `'rework_requested'`, any activated `tentative` skill is flagged with
  /// `[Suspect Tentative Skill: <name>]` and [reworkComment] is injected at the head of
  /// friction events so `RetrospectiveRunner` learns failure-avoidance lessons.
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
    final normalizedHome = p.normalize(p.absolute(agentHomeDir));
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

    final rawDistilled = distiller.distill(
      TrajectoryDistillInput(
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
      redactor: redactor,
    );

    final distilled = isRework
        ? DistilledTrajectory(
            initialUserPrompt: rawDistilled.initialUserPrompt,
            finalResponseSummary: rawDistilled.finalResponseSummary,
            outcome: 'rework_requested',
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
      originSessionId: 'card:$cardId',
      originTurnRange: const <int>[],
      triggerReason: isRework ? 'card_rework' : 'card_done',
      trajectory: distilled,
    );

    final store = BackgroundJobStore(agentHomeDir: normalizedHome);
    final saveFuture = store.save(record);
    final future = _dispatchJob(record, pendingPersist: saveFuture);
    await saveFuture;
    return wait ? future : record;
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
  }) async {
    final normalizedHome = p.normalize(p.absolute(agentHomeDir));
    final key = _canonicalKeyForHome(normalizedHome);
    if (!force && !_recoveredHomes.add(key)) {
      return const <BackgroundJobRecord>[];
    }
    if (force) {
      _recoveredHomes.add(key);
    }

    final store = BackgroundJobStore(agentHomeDir: normalizedHome);
    final allJobs = await store.listAll();
    final recovered = <BackgroundJobRecord>[];

    for (final job in allJobs) {
      if (job.status == BackgroundJobStatus.running) {
        final alreadyIntegratedChangeId = await _findIntegratedChangeId(
          agentHomeDir: normalizedHome,
          job: job,
        );
        if (alreadyIntegratedChangeId != null) {
          // Crash occurred right after integration -> clean leftover ws-retro without abandoning change!
          await _cleanupStaleRetroWorkspace(
            agentHomeDir: normalizedHome,
            jobId: job.jobId,
            abandonUnintegratedChange: false,
          );
          final finalized = job.copyWith(
            status: BackgroundJobStatus.completed,
            updatedAtUtc: _clock().toUtc().toIso8601String(),
            result: BackgroundJobResult(
              action: job.result.action,
              mutatedSkills: job.result.mutatedSkills,
              journalAppended: job.result.journalAppended,
              integratedChangeId: alreadyIntegratedChangeId,
            ),
          );
          await store.save(finalized);
          recovered.add(finalized);
        } else {
          // Unintegrated crash -> clean stale ws-retro + abandon temp change, then retry if < 2 attempts.
          await _cleanupStaleRetroWorkspace(
            agentHomeDir: normalizedHome,
            jobId: job.jobId,
            abandonUnintegratedChange: true,
          );
          if (job.recoveryAttempts < 2) {
            final retried = job.copyWith(
              status: BackgroundJobStatus.pending,
              recoveryAttempts: job.recoveryAttempts + 1,
              updatedAtUtc: _clock().toUtc().toIso8601String(),
            );
            await store.save(retried);
            _dispatchJob(retried);
            recovered.add(retried);
          } else {
            final failed = job.copyWith(
              status: BackgroundJobStatus.failed,
              updatedAtUtc: _clock().toUtc().toIso8601String(),
              result: BackgroundJobResult(
                errorMessage:
                    'Exceeded maximum recovery attempts (${job.recoveryAttempts}).',
              ),
            );
            await store.save(failed);
            recovered.add(failed);
          }
        }
      } else if (job.status == BackgroundJobStatus.pending) {
        _dispatchJob(job);
        recovered.add(job);
      }
      // conflict_pending / completed / noop / failed / cancelled are preserved without re-running.
    }

    return recovered;
  }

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
  Future<void> waitForIdle({Duration? timeout}) {
    Future<void> drain() async {
      while (true) {
        if (_inFlightJobs.isNotEmpty) {
          await waitForAllInFlight();
        }
        await Future<void>.delayed(Duration.zero);
        if (_inFlightJobs.isEmpty) {
          return;
        }
      }
    }

    final future = drain();
    return timeout != null ? future.timeout(timeout) : future;
  }

  /// Queries Bot Home `[growth:*]` / `[genesis:*]` commit history, changed files/diff stats,
  /// `conflict_pending` jobs, and shared skill promotion proposals (`[D-811]` §4.4, `[D-913]` §5.1, `TA-P4-03`).
  ///
  /// Strictly uses `description(substring:"[growth:") | description(substring:"[genesis:")`
  /// (never `glob:`) for `jj 0.47.1` compatibility (`TA-P4-03`).
  Future<GrowthTimelineSnapshot> growthTimeline(String agentHomeDir) async {
    final normalizedHome = p.normalize(p.absolute(agentHomeDir));
    final commits = <GrowthTimelineEntry>[];

    if (Directory(p.join(normalizedHome, '.jj')).existsSync()) {
      final repoMutex = repoLockRegistry.mutexForWorkspace(normalizedHome);
      await repoMutex.synchronized(() async {
        const timelineTemplate =
            r'"{\"change_id\":" ++ json(change_id.short(12)) ++ '
            r'",\"commit_id\":" ++ json(commit_id) ++ '
            r'",\"description\":" ++ json(description) ++ '
            r'",\"timestamp\":" ++ json(committer.timestamp()) ++ '
            r'"}\n"';
        final logRes = await _jjCliRunner.logJson(
          revset:
              'description(substring:"[growth:") | description(substring:"[genesis:")',
          template: timelineTemplate,
          ignoreWorkingCopy: true,
          workingDirectory: normalizedHome,
        );
        if (logRes.ok && logRes.value != null) {
          for (final decoded in logRes.value!) {
            final changeId = (decoded['change_id'] as String?) ?? '';
            final commitId = (decoded['commit_id'] as String?) ?? '';
            final description =
                ((decoded['description'] as String?) ?? '').trim();
            final timestamp = ((decoded['timestamp'] as String?) ?? '').trim();
            final changedFiles = changeId.isEmpty
                ? const <String>[]
                : await _readChangedFilesLocked(normalizedHome, changeId);
            final diffStat = changeId.isEmpty
                ? ''
                : await _readDiffStatLocked(normalizedHome, changeId);
            commits.add(
              GrowthTimelineEntry(
                changeId: changeId,
                commitId: commitId,
                description: description,
                timestamp: timestamp,
                changedFiles: changedFiles,
                diffStat: diffStat,
              ),
            );
          }
        }
      });
    }

    final store = BackgroundJobStore(agentHomeDir: normalizedHome);
    final conflictPending = await store.listAll(
      status: BackgroundJobStatus.conflictPending,
    );
    final proposals = await _loadSharedSkillProposals(normalizedHome);

    return GrowthTimelineSnapshot(
      commits: commits,
      conflictPendingJobs: conflictPending,
      sharedSkillProposals: proposals,
    );
  }

  Future<List<String>> _readChangedFilesLocked(
    String normalizedHome,
    String rev,
  ) async {
    final res = await _jjCliRunner.diffSummary(
      rev: rev,
      ignoreWorkingCopy: true,
      workingDirectory: normalizedHome,
    );
    if (!res.ok) {
      return const <String>[];
    }
    final files = <String>[];
    for (final line in const LineSplitter().convert(res.value!)) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) {
        continue;
      }
      final spaceIdx = trimmed.indexOf(' ');
      final relPath = (spaceIdx >= 0 ? trimmed.substring(spaceIdx + 1) : trimmed)
          .trim()
          .replaceAll(r'\', '/');
      if (relPath.isNotEmpty) {
        files.add(relPath);
      }
    }
    return files;
  }

  Future<String> _readDiffStatLocked(
    String normalizedHome,
    String rev,
  ) async {
    final res = await _jjCliRunner.diffStat(
      rev: rev,
      ignoreWorkingCopy: true,
      workingDirectory: normalizedHome,
    );
    return res.ok ? res.value! : '';
  }

  Future<List<Map<String, dynamic>>> _loadSharedSkillProposals(
    String normalizedHome,
  ) async {
    final proposalsDir = Directory(p.join(normalizedHome, 'board', 'proposals'));
    if (!proposalsDir.existsSync()) {
      return const <Map<String, dynamic>>[];
    }
    final proposals = <Map<String, dynamic>>[];
    try {
      final entities = proposalsDir.listSync(followLinks: false);
      for (final entity in entities) {
        if (entity is! File) {
          continue;
        }
        final base = p.basename(entity.path);
        if (!base.startsWith('shared_skill_') || !base.endsWith('.json')) {
          continue;
        }
        try {
          final decoded = jsonDecode(await entity.readAsString());
          if (decoded is Map<String, dynamic>) {
            proposals.add(<String, dynamic>{
              ...decoded,
              'fileName': base,
            });
          }
        } on Object {
          // Skip unreadable/corrupted proposal files non-fatally.
        }
      }
    } on FileSystemException {
      return const <Map<String, dynamic>>[];
    }

    proposals.sort((a, b) {
      final aProposed = (a['status'] as String?) == 'proposed' ? 0 : 1;
      final bProposed = (b['status'] as String?) == 'proposed' ? 0 : 1;
      if (aProposed != bProposed) {
        return aProposed.compareTo(bProposed);
      }
      final aName = (a['fileName'] as String?) ?? '';
      final bName = (b['fileName'] as String?) ?? '';
      return aName.compareTo(bName);
    });
    return proposals;
  }

  /// Returns counts of `pending`, `running`, and `conflictPending` jobs for `_fm_agent_os/status`.
  Future<Map<String, int>> statusCountsForAgentHome(String agentHomeDir) async {
    final store = BackgroundJobStore(
      agentHomeDir: p.normalize(p.absolute(agentHomeDir)),
    );
    final all = await store.listAll();
    var pending = 0;
    var running = 0;
    var conflictPending = 0;
    for (final j in all) {
      switch (j.status) {
        case BackgroundJobStatus.pending:
          pending += 1;
        case BackgroundJobStatus.running:
          running += 1;
        case BackgroundJobStatus.conflictPending:
          conflictPending += 1;
        case BackgroundJobStatus.completed:
        case BackgroundJobStatus.noop:
        case BackgroundJobStatus.failed:
        case BackgroundJobStatus.cancelled:
          break;
      }
    }
    return <String, int>{
      'pending': pending,
      'running': running,
      'conflictPending': conflictPending,
    };
  }

  /// Non-destructive, lock-free real-time snapshot of retrospective buffers, idle timers,
  /// active reflecting jobs, and recent job history for [agentHomeDir] ([D-1410]).
  ///
  /// Strictly NEVER acquires `_personaJobLocks` or `repoLockRegistry`, guaranteeing
  /// zero blocking even while a retrospective LLM turn is actively running.
  Future<Map<String, dynamic>> inspectGrowthStatus(
    String agentHomeDir, {
    int recentJobLimit = 30,
  }) async {
    final normalizedHome = p.normalize(p.absolute(agentHomeDir));
    final normHomeKey = _canonicalKeyForHome(normalizedHome);
    final nowUtc = _clock().toUtc();

    final store = BackgroundJobStore(agentHomeDir: normalizedHome);
    final allJobs = List<BackgroundJobRecord>.from(await store.listAll())
      ..sort((a, b) {
        final updatedCmp = b.updatedAtUtc.compareTo(a.updatedAtUtc);
        if (updatedCmp != 0) {
          return updatedCmp;
        }
        final createdCmp = b.createdAtUtc.compareTo(a.createdAtUtc);
        if (createdCmp != 0) {
          return createdCmp;
        }
        return b.jobId.compareTo(a.jobId);
      });

    final personaOrder = <String>[];
    final seenPersonas = <String>{};
    void addPersona(String id) {
      final trimmed = id.trim();
      if (trimmed.isNotEmpty && seenPersonas.add(trimmed.toLowerCase())) {
        personaOrder.add(trimmed);
      }
    }

    for (final id in listPersonaIdsInBotHome(normalizedHome)) {
      addPersona(id);
    }
    for (final buf in _pendingBuffers.values) {
      if (_canonicalKeyForHome(buf.agentHomeDir) == normHomeKey) {
        addPersona(buf.personaId);
      }
    }
    for (final meta in _idleTimerMetas.values) {
      if (_canonicalKeyForHome(meta.agentHomeDir) == normHomeKey) {
        addPersona(meta.personaId);
      }
    }
    for (final job in allJobs) {
      addPersona(job.personaId);
    }

    final personaSnapshots = <Map<String, dynamic>>[];
    for (final personaId in personaOrder) {
      final personaLower = personaId.toLowerCase();
      final lockKey = '$normHomeKey::$personaId';
      String? activeRunningJobId = _runningJobIdsByHomePersona[lockKey];
      if (activeRunningJobId == null) {
        for (final entry in _runningJobIdsByHomePersona.entries) {
          if (entry.key.toLowerCase() == lockKey.toLowerCase()) {
            activeRunningJobId = entry.value;
            break;
          }
        }
      }

      var pendingCount = 0;
      var conflictCount = 0;
      BackgroundJobRecord? lastTerminal;
      for (final job in allJobs) {
        if (job.personaId.trim().toLowerCase() != personaLower) {
          continue;
        }
        if (job.status == BackgroundJobStatus.pending) {
          pendingCount += 1;
        } else if (job.status == BackgroundJobStatus.conflictPending) {
          conflictCount += 1;
        }
        if (lastTerminal == null &&
            (job.status == BackgroundJobStatus.completed ||
                job.status == BackgroundJobStatus.noop ||
                job.status == BackgroundJobStatus.failed ||
                job.status == BackgroundJobStatus.conflictPending ||
                job.status == BackgroundJobStatus.cancelled)) {
          lastTerminal = job;
        }
      }

      _PendingSessionTrajectory? matchingBuffer;
      for (final buf in _pendingBuffers.values) {
        if (_canonicalKeyForHome(buf.agentHomeDir) == normHomeKey &&
            buf.personaId.trim().toLowerCase() == personaLower) {
          matchingBuffer = buf;
          break;
        }
      }

      _IdleTimerMeta? matchingTimer;
      for (final meta in _idleTimerMetas.values) {
        if (_canonicalKeyForHome(meta.agentHomeDir) == normHomeKey &&
            meta.personaId.trim().toLowerCase() == personaLower) {
          matchingTimer = meta;
          break;
        }
      }

      final remainingMs = matchingTimer == null
          ? 0
          : max(0, matchingTimer.dueAtUtc.difference(nowUtc).inMilliseconds);

      personaSnapshots.add(<String, dynamic>{
        'personaId': personaId,
        'isReflecting': activeRunningJobId != null,
        'activeRunningJobId': activeRunningJobId,
        'pendingJobCount': pendingCount,
        'conflictPendingCount': conflictCount,
        'pendingBuffer': matchingBuffer == null
            ? <String, dynamic>{
                'hasBuffer': false,
                'sessionId': null,
                'bufferedTurnCount': 0,
                'bufferedFrictionCount': 0,
                'activatedSkills': const <String>[],
                'editedFileCount': 0,
              }
            : <String, dynamic>{
                'hasBuffer': true,
                'sessionId': matchingBuffer.originSessionId,
                'bufferedTurnCount': matchingBuffer.bufferedTurnCount,
                'bufferedFrictionCount':
                    matchingBuffer.accumulator.frictionEvents.length,
                'activatedSkills': matchingBuffer.accumulator.activatedSkills
                    .map((s) => s.name)
                    .toList(growable: false),
                'editedFileCount':
                    matchingBuffer.accumulator.editedFiles.length,
              },
        'idleTimer': matchingTimer == null
            ? <String, dynamic>{
                'active': false,
                'sessionId': null,
                'dueAtUtc': null,
                'remainingMs': 0,
              }
            : <String, dynamic>{
                'active': true,
                'sessionId': matchingTimer.sessionId,
                'dueAtUtc': matchingTimer.dueAtUtc.toIso8601String(),
                'remainingMs': remainingMs,
              },
        'lastCompletedOrTerminalJob': lastTerminal == null
            ? null
            : <String, dynamic>{
                'jobId': lastTerminal.jobId,
                'status': lastTerminal.status.wireValue,
                'triggerReason': lastTerminal.triggerReason,
                'updatedAtUtc': lastTerminal.updatedAtUtc,
                'action': lastTerminal.result.action,
                'mutatedSkills':
                    List<String>.from(lastTerminal.result.mutatedSkills),
                'noopReason': lastTerminal.result.noopReason,
                'errorMessage': lastTerminal.result.errorMessage,
                'conflictedFiles':
                    List<String>.from(lastTerminal.result.conflictedFiles),
              },
      });
    }

    final limitedJobs = recentJobLimit <= 0
        ? const <BackgroundJobRecord>[]
        : (allJobs.length <= recentJobLimit
            ? allJobs
            : allJobs.sublist(0, recentJobLimit));
    final recentJobMaps = limitedJobs.map((job) {
      final wsName = JjWorkspaceOps.retroWorkspaceName(job.jobId);
      final wsRoot = JjWorkspaceOps.retroWorkspaceRoot(
        normalizedHome,
        job.jobId,
      );
      return <String, dynamic>{
        'jobId': job.jobId,
        'personaId': job.personaId,
        'kind': job.kind.wireValue,
        'status': job.status.wireValue,
        'triggerReason': job.triggerReason,
        'originSessionId': job.originSessionId,
        'createdAtUtc': job.createdAtUtc,
        'updatedAtUtc': job.updatedAtUtc,
        'retroWorkspaceName': wsName,
        'retroWorkspaceExists': Directory(wsRoot).existsSync(),
        'result': job.result.toJson(),
      };
    }).toList(growable: false);

    return <String, dynamic>{
      'agentHomeDir': normalizedHome,
      'timestampUtc': nowUtc.toIso8601String(),
      'inFlightJobCount': inFlightJobCount,
      'retrospectiveIdleDelaySeconds': retrospectiveIdleDelay.inSeconds,
      'personas': personaSnapshots,
      'recentJobs': recentJobMaps,
    };
  }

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
        _personaJobLocks.putIfAbsent(personaLockKey, AsyncMutex.new);
    final cancelSource = CancellationTokenSource();
    final cancelToken = cancelSource.token;
    _activeCancelSources[initialRecord.jobId] = cancelSource;

    final future = personaLock.synchronized(() async {
      if (pendingPersist != null) {
        await pendingPersist;
      }
      final store = BackgroundJobStore(agentHomeDir: initialRecord.agentHomeDir);

      // If disposed while waiting in persona FIFO queue, leave persisted as pending!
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

  Future<String?> _findIntegratedChangeId({
    required String agentHomeDir,
    required BackgroundJobRecord job,
  }) async {
    if (job.result.integratedChangeId != null &&
        job.result.integratedChangeId!.trim().isNotEmpty) {
      return job.result.integratedChangeId!.trim();
    }
    if (!Directory(p.join(agentHomeDir, '.jj')).existsSync()) {
      return null;
    }
    final repoMutex = repoLockRegistry.mutexForWorkspace(agentHomeDir);
    return repoMutex.synchronized(() async {
      final res = await _jjCliRunner.logLines(
        revset: 'description(substring:"job: ${job.jobId}")',
        template: r'change_id.short(12) ++ "\n"',
        ignoreWorkingCopy: true,
        workingDirectory: agentHomeDir,
      );
      if (!res.ok || res.value == null || res.value!.isEmpty) {
        return null;
      }
      return res.value!.first;
    });
  }

  Future<void> _cleanupStaleRetroWorkspace({
    required String agentHomeDir,
    required String jobId,
    required bool abandonUnintegratedChange,
  }) async {
    final wsName = JjWorkspaceOps.retroWorkspaceName(jobId);
    final wsRoot = JjWorkspaceOps.retroWorkspaceRoot(agentHomeDir, jobId);

    if (Directory(p.join(agentHomeDir, '.jj')).existsSync()) {
      final repoMutex = repoLockRegistry.mutexForWorkspace(agentHomeDir);
      await repoMutex.synchronized(() async {
        String? changeIdToAbandon;
        if (abandonUnintegratedChange &&
            Directory(p.join(wsRoot, '.jj')).existsSync()) {
          changeIdToAbandon = await _jjCliRunner.readShortChangeId(
            rev: '@',
            ignoreWorkingCopy: true,
            workingDirectory: wsRoot,
          );
        }

        await _jjCliRunner.workspaceForget(
          wsName,
          workingDirectory: agentHomeDir,
        );

        if (changeIdToAbandon != null) {
          await _jjCliRunner.abandon(
            <String>[changeIdToAbandon],
            workingDirectory: agentHomeDir,
          );
        }
      });
    }

    final dir = Directory(wsRoot);
    if (dir.existsSync()) {
      for (var i = 0; i < 5; i++) {
        try {
          await dir.delete(recursive: true);
          break;
        } on FileSystemException {
          await Future<void>.delayed(Duration(milliseconds: 40 * (i + 1)));
        }
      }
    }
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

  String _canonicalKeyForHome(String normalizedHome) {
    if (Directory(p.join(normalizedHome, '.jj')).existsSync()) {
      try {
        return const JjRepositoryIdentityResolver()
            .resolve(normalizedHome)
            .canonicalStoreKey;
      } on Object {
        // Fallback to normalized path.
      }
    }
    return Platform.isWindows ? normalizedHome.toLowerCase() : normalizedHome;
  }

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
