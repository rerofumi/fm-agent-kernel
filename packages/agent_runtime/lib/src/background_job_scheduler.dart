import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import 'retrospective_runner.dart';
import 'skill_usage_tracker_hook.dart';
import 'trajectory_distiller.dart';

/// Structured notification payload for `_fm_agent_os/growth_event` ([D-811] §4.4, [D-814]).
class GrowthEvent {
  GrowthEvent({
    required this.agentHomeDir,
    required this.personaId,
    required this.jobId,
    required this.kind,
    List<String> skills = const <String>[],
    this.jjChangeId,
    List<String> conflictedFiles = const <String>[],
  })  : skills = List<String>.unmodifiable(skills),
        conflictedFiles = List<String>.unmodifiable(conflictedFiles);

  final String agentHomeDir;
  final String personaId;
  final String jobId;

  /// One of `'skill_created'`, `'skill_patched'`, `'skill_consolidated'`,
  /// `'skill_promoted'`, `'journal_appended'`, `'noop'`, `'conflict_pending'`.
  final String kind;
  final List<String> skills;
  final String? jjChangeId;
  final List<String> conflictedFiles;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'agentHomeDir': agentHomeDir,
        'personaId': personaId,
        'jobId': jobId,
        'kind': kind,
        'skills': skills,
        'jjChangeId': jjChangeId,
        if (conflictedFiles.isNotEmpty) 'conflictedFiles': conflictedFiles,
      };
}

/// Callback invoked when new/updated skills are integrated into mainline so active sessions can overlay them.
typedef SkillsLearnedCallback = void Function(
  String agentHomeDir,
  String personaId,
  List<SkillManifest> learnedSkills, {
  String? growthNotice,
});

/// Growth timeline entry parsed from Bot Home `jj` history ([D-811] §4.4).
class GrowthTimelineEntry {
  const GrowthTimelineEntry({
    required this.changeId,
    required this.commitId,
    required this.description,
  });

  final String changeId;
  final String commitId;
  final String description;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'changeId': changeId,
        'commitId': commitId,
        'description': description,
      };
}

/// Combined growth timeline and pending conflict jobs for `/growth` (`_fm_agent_os/growth_timeline`).
class GrowthTimelineSnapshot {
  GrowthTimelineSnapshot({
    List<GrowthTimelineEntry> commits = const <GrowthTimelineEntry>[],
    List<BackgroundJobRecord> conflictPendingJobs =
        const <BackgroundJobRecord>[],
  })  : commits = List<GrowthTimelineEntry>.unmodifiable(commits),
        conflictPendingJobs =
            List<BackgroundJobRecord>.unmodifiable(conflictPendingJobs);

  final List<GrowthTimelineEntry> commits;
  final List<BackgroundJobRecord> conflictPendingJobs;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'commits': commits.map((c) => c.toJson()).toList(growable: false),
        'conflictPendingJobs':
            conflictPendingJobs.map((j) => j.toJson()).toList(growable: false),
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
  final SecretRedactor? redactor;
  final void Function(GrowthEvent event)? onGrowthEvent;
  final SkillsLearnedCallback? onSkillsLearned;
  final DateTime Function() _clock;

  final Map<String, AsyncMutex> _personaJobLocks = <String, AsyncMutex>{};
  final Map<String, _PendingSessionTrajectory> _pendingBuffers =
      <String, _PendingSessionTrajectory>{};
  final Map<String, Timer> _idleTimers = <String, Timer>{};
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
    buffer.lastTurnIndex = turnIndex;
    buffer.finalResponseSummary = finalResponse;
    buffer.outcome = succeeded ? 'succeeded' : 'failed';
    buffer.activatedSkills.addAll(activatedSkills);
    buffer.frictionEvents.addAll(frictionEvents);
    buffer.editedFiles.addAll(editedFiles);
    if (jjDiffStat.trim().isNotEmpty) {
      buffer.jjDiffStat = jjDiffStat;
    }

    _idleTimers.remove(sessionId)?.cancel();
    _idleTimers[sessionId] = Timer(retrospectiveIdleDelay, () {
      _idleTimers.remove(sessionId);
      if (!_disposed) {
        unawaited(_flushPendingBuffer(sessionId, triggerReason: 'idle_after_task'));
      }
    });

    return telemetryResult;
  }

  /// Flushes any buffered un-distilled trajectory immediately when a session ends or is evicted ([D-808] §1.3).
  Future<BackgroundJobRecord?> onSessionEndedOrEvicted(String sessionId) async {
    _idleTimers.remove(sessionId)?.cancel();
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

    final buffer = _pendingBuffers.remove(sessionId);
    final skills = activatedSkillsOverride ??
        (buffer != null && buffer.activatedSkills.isNotEmpty
            ? buffer.activatedSkills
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
      ...?buffer?.frictionEvents,
      TrajectoryFrictionEvent(
        kind: 'syscall_error',
        syscallName: 'sys_tx_rollback',
        errorReason: 'ROLLBACK_REWORK',
        detail: rollbackReason ?? 'User triggered transaction rollback.',
      ),
    ];

    final distilled = distiller.distill(
      TrajectoryDistillInput(
        initialUserPrompt:
            buffer?.initialUserPrompt ?? userPromptSummary ?? 'Rolled back task',
        finalResponseSummary:
            buffer?.finalResponseSummary ?? rollbackReason ?? 'Task rolled back.',
        outcome: 'rolled_back',
        activatedSkills: skills,
        suspectTentativeSkills: suspectTentative,
        frictionEvents: frictions,
        editedFiles: buffer?.editedFiles ?? const <String>[],
        jjDiffStat: buffer?.jjDiffStat ?? '',
      ),
      redactor: redactor,
    );

    final record = _createRecord(
      agentHomeDir: normalizedHome,
      personaId: personaId,
      originSessionId: sessionId,
      originTurnRange: buffer == null
          ? const <int>[]
          : <int>[buffer.firstTurnIndex, buffer.lastTurnIndex],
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

    final buffer = _pendingBuffers.remove(originSessionId);
    final DistilledTrajectory distilled;
    final List<int> turnRange;

    if (buffer != null) {
      distilled = distiller.distill(
        TrajectoryDistillInput(
          initialUserPrompt: buffer.initialUserPrompt,
          finalResponseSummary: buffer.finalResponseSummary,
          outcome: buffer.outcome,
          activatedSkills: buffer.activatedSkills,
          frictionEvents: buffer.frictionEvents,
          editedFiles: buffer.editedFiles,
          jjDiffStat: buffer.jjDiffStat,
        ),
        redactor: redactor,
      );
      turnRange = <int>[buffer.firstTurnIndex, buffer.lastTurnIndex];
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

  /// Directly enqueues a pre-built [BackgroundJobRecord] (persisting it and starting FIFO execution).
  Future<BackgroundJobRecord> enqueueJob(
    BackgroundJobRecord record, {
    bool wait = false,
  }) async {
    final store = BackgroundJobStore(agentHomeDir: record.agentHomeDir);
    await store.save(record);
    final future = _dispatchJob(record);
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

  /// Queries Bot Home `[growth:*]` / `[genesis:*]` commit history and `conflict_pending` jobs ([D-811] §4.4).
  ///
  /// Uses `description(substring:"[growth:")` / `description(substring:"[genesis:")` for `jj 0.47.1` compatibility.
  Future<GrowthTimelineSnapshot> growthTimeline(String agentHomeDir) async {
    final normalizedHome = p.normalize(p.absolute(agentHomeDir));
    final commits = <GrowthTimelineEntry>[];

    if (Directory(p.join(normalizedHome, '.jj')).existsSync()) {
      final repoMutex = repoLockRegistry.mutexForWorkspace(normalizedHome);
      await repoMutex.synchronized(() async {
        final proc = await Process.run(
          jjExecutable,
          const <String>[
            '--no-pager',
            'log',
            '--no-graph',
            '--ignore-working-copy',
            '-r',
            'description(substring:"[growth:") | description(substring:"[genesis:")',
            '-T',
            JjDriver.commitJsonTemplate,
          ],
          workingDirectory: normalizedHome,
          runInShell: false,
          environment: JjDriver.buildNonInteractiveEnvironment(),
        );
        if (proc.exitCode == 0) {
          final lines = const LineSplitter()
              .convert(proc.stdout as String)
              .where((l) => l.trim().isNotEmpty);
          for (final line in lines) {
            try {
              final decoded = jsonDecode(line);
              if (decoded is Map<String, dynamic>) {
                commits.add(
                  GrowthTimelineEntry(
                    changeId: (decoded['change_id'] as String?) ?? '',
                    commitId: (decoded['commit_id'] as String?) ?? '',
                    description:
                        ((decoded['description'] as String?) ?? '').trim(),
                  ),
                );
              }
            } on FormatException {
              // Skip unparseable lines.
            }
          }
        }
      });
    }

    final store = BackgroundJobStore(agentHomeDir: normalizedHome);
    final conflictPending = await store.listAll(
      status: BackgroundJobStatus.conflictPending,
    );

    return GrowthTimelineSnapshot(
      commits: commits,
      conflictPendingJobs: conflictPending,
    );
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
      TrajectoryDistillInput(
        initialUserPrompt: buffer.initialUserPrompt,
        finalResponseSummary: buffer.finalResponseSummary,
        outcome: buffer.outcome,
        activatedSkills: buffer.activatedSkills,
        frictionEvents: buffer.frictionEvents,
        editedFiles: buffer.editedFiles,
        jjDiffStat: buffer.jjDiffStat,
      ),
      redactor: redactor,
    );

    final record = _createRecord(
      agentHomeDir: buffer.agentHomeDir,
      personaId: buffer.personaId,
      originSessionId: buffer.originSessionId,
      originTurnRange: <int>[buffer.firstTurnIndex, buffer.lastTurnIndex],
      triggerReason: triggerReason,
      trajectory: distilled,
    );

    await BackgroundJobStore(agentHomeDir: buffer.agentHomeDir).save(record);
    _dispatchJob(record);
    return record;
  }

  Future<BackgroundJobRecord> _dispatchJob(BackgroundJobRecord initialRecord) {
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

      final runResult = await _executor.runJob(
        runningRec,
        cancelToken: cancelToken,
      );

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
          ),
        );
      } else if (runResult.status == BackgroundJobStatus.noop) {
        onGrowthEvent?.call(
          GrowthEvent(
            agentHomeDir: finalRec.agentHomeDir,
            personaId: finalRec.personaId,
            jobId: finalRec.jobId,
            kind: 'noop',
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
      final proc = await Process.run(
        jjExecutable,
        <String>[
          '--no-pager',
          'log',
          '--no-graph',
          '--ignore-working-copy',
          '-r',
          'description(substring:"job: ${job.jobId}")',
          '-T',
          r'change_id.short(12) ++ "\n"',
        ],
        workingDirectory: agentHomeDir,
        runInShell: false,
        environment: JjDriver.buildNonInteractiveEnvironment(),
      );
      if (proc.exitCode != 0) {
        return null;
      }
      final lines = const LineSplitter()
          .convert(proc.stdout as String)
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList(growable: false);
      return lines.isEmpty ? null : lines.first;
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
          final idProc = await Process.run(
            jjExecutable,
            const <String>[
              '--no-pager',
              'log',
              '--no-graph',
              '--ignore-working-copy',
              '-r',
              '@',
              '-T',
              'change_id.short(12)',
            ],
            workingDirectory: wsRoot,
            runInShell: false,
            environment: JjDriver.buildNonInteractiveEnvironment(),
          );
          if (idProc.exitCode == 0) {
            final cid = (idProc.stdout as String).trim();
            if (cid.isNotEmpty) {
              changeIdToAbandon = cid;
            }
          }
        }

        await Process.run(
          jjExecutable,
          <String>['--no-pager', 'workspace', 'forget', wsName],
          workingDirectory: agentHomeDir,
          runInShell: false,
          environment: JjDriver.buildNonInteractiveEnvironment(),
        );

        if (changeIdToAbandon != null) {
          await Process.run(
            jjExecutable,
            <String>['--no-pager', 'abandon', changeIdToAbandon],
            workingDirectory: agentHomeDir,
            runInShell: false,
            environment: JjDriver.buildNonInteractiveEnvironment(),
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
    required this.firstTurnIndex,
    required this.initialUserPrompt,
  }) : lastTurnIndex = firstTurnIndex;

  final String agentHomeDir;
  final String personaId;
  final String originSessionId;
  final int firstTurnIndex;
  int lastTurnIndex;
  final String initialUserPrompt;
  String finalResponseSummary = '';
  String outcome = 'succeeded';
  final List<ActivatedSkillRecord> activatedSkills = <ActivatedSkillRecord>[];
  final List<TrajectoryFrictionEvent> frictionEvents =
      <TrajectoryFrictionEvent>[];
  final List<String> editedFiles = <String>[];
  String jjDiffStat = '';
}
