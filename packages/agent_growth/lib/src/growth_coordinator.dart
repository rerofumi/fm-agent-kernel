import 'dart:async';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;

import 'distiller/trajectory_distiller.dart';
import 'drivers/skill_telemetry_updater.dart';
import 'growth_job_models.dart';
import 'runner/growth_status_inspector.dart';
import 'runner/retro_job_recovery_service.dart';
import 'runner/retrospective_runner.dart';

/// Callback invoked when new/updated skills are integrated into mainline so active sessions can overlay them ([D-805], [D-2509]).
typedef SkillsLearnedCallback = void Function(
  String agentHomeDir,
  String personaId,
  List<SkillManifest> learnedSkills, {
  String? growthNotice,
});

/// Ring 1 autonomous growth coordinator operating on top of the generic [BackgroundJobPort]
/// and Plane 3 [SystemEventBus] events ([D-808], [D-811], [D-814], [D-2509]).
///
/// Preserves 100% of the legacy `BackgroundJobScheduler` growth semantics:
/// - chitchat exclusion, `suspended` hold, Mode A non-interference
/// - Clock DI idle delay timers with `onPromptStarted` cancellation and `evicted` flush
/// - non-LLM skill telemetry & `tentative -> verified` auto-promotion
/// - rollback telemetry correction & zero-delay `[Suspect Tentative Skill]` retrospective
/// - `kanban.learning_confirmed` (`card_done` / `card_rework`) handling
/// - `ws-retro-*` isolated retrospective job execution, crash recovery, and status inspection
class GrowthCoordinator {
  GrowthCoordinator({
    required this.jobPort,
    required this.repoLockRegistry,
    RetrospectiveJobExecutor? executor,
    this.distiller = const TrajectoryDistiller(),
    this.retrospectiveIdleDelay = const Duration(minutes: 3),
    this.decisionPortProvider,
    this.retrospectiveTriageThreshold = defaultRetrospectiveTriageThreshold,
    this.decisionTriageTimeout = defaultDecisionTriageTimeout,
    this.jjExecutable = 'jj',
    this.redactor,
    this.onGrowthEvent,
    this.onSkillsLearned,
    ProviderExecutionQueue? providerQueue,
    DateTime Function()? clock,
    String? startupModel,
    String? startupFallbackModel,
    ModelPolicy? modelPolicy,
    String? localOllamaBaseUrl,
    String? ollamaCloudBaseUrl,
    String? openRouterBaseUrl,
    String? openAiBaseUrl,
    String? geminiBaseUrl,
    String? nousPortalBaseUrl,
    String? openCodeGoBaseUrl,
    String? openAiCompatBaseUrl,
    Map<String, String> providerBaseUrls = const <String, String>{},
  })  : _clock = clock ?? DateTime.now,
        _jjCliRunner = JjCliRunner(jjExecutable: jjExecutable),
        _executor = executor ??
            RetrospectiveRunner(
              repoLockRegistry: repoLockRegistry,
              providerQueue: providerQueue ?? ProviderExecutionQueue(),
              jjExecutable: jjExecutable,
              redactor: redactor,
              clock: clock,
              startupModel: startupModel,
              startupFallbackModel: startupFallbackModel,
              modelPolicy: modelPolicy,
              localOllamaBaseUrl: localOllamaBaseUrl,
              ollamaCloudBaseUrl: ollamaCloudBaseUrl,
              openRouterBaseUrl: openRouterBaseUrl,
              openAiBaseUrl: openAiBaseUrl,
              geminiBaseUrl: geminiBaseUrl,
              nousPortalBaseUrl: nousPortalBaseUrl,
              openCodeGoBaseUrl: openCodeGoBaseUrl,
              openAiCompatBaseUrl: openAiCompatBaseUrl,
              providerBaseUrls: providerBaseUrls,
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
    jobPort.registerHandler(GrowthJobTypes.retrospective, _executeJob);
    jobPort.registerHandler(GrowthJobTypes.memoryConsolidate, _executeJob);
    jobPort.registerRecoveryHook(_recoveryService.recoverRecord);
  }

  static const double defaultRetrospectiveTriageThreshold = 0.35;
  static const Duration defaultDecisionTriageTimeout = Duration(seconds: 4);

  final BackgroundJobPort jobPort;
  final JjRepositoryLockRegistry repoLockRegistry;
  final RetrospectiveJobExecutor _executor;
  final TrajectoryDistiller distiller;
  final Duration retrospectiveIdleDelay;
  final RuntimeDecisionEvaluationPort? Function()? decisionPortProvider;
  final double retrospectiveTriageThreshold;
  final Duration decisionTriageTimeout;
  final String jjExecutable;
  final JjCliRunner _jjCliRunner;
  final SecretRedactor? redactor;
  final void Function(GrowthEvent event)? onGrowthEvent;
  final SkillsLearnedCallback? onSkillsLearned;
  final DateTime Function() _clock;

  late final GrowthStatusInspector _statusInspector;
  late final RetroJobRecoveryService _recoveryService;

  final Map<String, _PendingSessionTrajectory> _pendingBuffers =
      <String, _PendingSessionTrajectory>{};
  final Map<String, List<ActivatedSkillRecord>> _lastTurnSkillsBySession =
      <String, List<ActivatedSkillRecord>>{};

  bool _disposed = false;
  int _triageSkippedCount = 0;

  bool get isDisposed => _disposed || jobPort.isDisposed;
  int get inFlightJobCount => jobPort.inFlightJobCount;
  int get pendingBufferCount => _pendingBuffers.length;
  int get activeIdleTimerCount => jobPort.listIdleTimers().length;
  int get triageSkippedCount => _triageSkippedCount;

  /// Whether a session has an active idle timer waiting to trigger distillation.
  bool hasPendingIdleTimer(String sessionId) =>
      jobPort.hasPendingIdleTimer(sessionId);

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

  /// Handles `kernel.session.prompt_started`: cancels any pending idle timer for [sessionId].
  void onPromptStarted(String sessionId) {
    if (isDisposed || sessionId.isEmpty) {
      return;
    }
    jobPort.cancelIdleTimer(sessionId);
  }

  /// Handles a `kernel.session.turn_settled` Plane 3 event payload.
  Future<SkillTelemetryUpdateResult?> handleTurnSettledEvent(
    Map<String, dynamic> payload,
  ) {
    final agentHomeDir = payload['agentHomeDir'] as String?;
    final personaId = (payload['personaId'] as String?) ?? 'default';
    final sessionId = (payload['sessionId'] as String?) ?? '';
    final turnIndex = (payload['turnIndex'] as num?)?.toInt() ?? 0;
    final userInput = (payload['userInput'] as String?) ?? '';
    final finalResponse = (payload['finalResponse'] as String?) ?? '';
    final succeeded = payload['succeeded'] == true;
    final suspended = payload['suspended'] == true;
    final toolCallsExecuted =
        (payload['toolCallsExecuted'] as num?)?.toInt() ?? 0;
    final mutatingOrExecCount =
        (payload['mutatingOrExecCount'] as num?)?.toInt() ?? 0;
    final activatedSkills = _decodeActivatedSkills(payload['activatedSkills']);
    final frictionEvents = _decodeFrictionEvents(payload['frictionEvents']);
    final editedFiles = _decodeStrings(payload['editedFiles']);
    final jjDiffStat = (payload['jjDiffStat'] as String?) ?? '';

    return onTurnCompleted(
      agentHomeDir: agentHomeDir,
      personaId: personaId,
      sessionId: sessionId,
      turnIndex: turnIndex,
      userInput: userInput,
      finalResponse: finalResponse,
      succeeded: succeeded,
      suspended: suspended,
      toolCallsExecuted: toolCallsExecuted,
      mutatingOrExecCount: mutatingOrExecCount,
      activatedSkills: activatedSkills,
      frictionEvents: frictionEvents,
      editedFiles: editedFiles,
      jjDiffStat: jjDiffStat,
    );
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
    if (agentHomeDir == null || agentHomeDir.trim().isEmpty || isDisposed) {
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
    if (suspended || isDisposed) {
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

    jobPort.scheduleIdleTimer(
      timerKey: sessionId,
      delay: retrospectiveIdleDelay,
      metadata: <String, dynamic>{
        'agentHomeDir': normalizedHome,
        'personaId': personaId,
      },
      onElapsed: () async {
        await _flushPendingBuffer(sessionId, triggerReason: 'idle_after_task');
      },
    );

    return telemetryResult;
  }

  /// Handles `kernel.session.evicted`: cancels idle timer and immediately flushes any buffered trajectory.
  Future<BackgroundJobRecord?> handleSessionEvictedEvent(
    Map<String, dynamic> payload,
  ) {
    final sessionId = (payload['sessionId'] as String?) ?? '';
    return onSessionEndedOrEvicted(sessionId);
  }

  /// Flushes any buffered un-distilled trajectory immediately when a session ends or is evicted ([D-808] §1.3).
  Future<BackgroundJobRecord?> onSessionEndedOrEvicted(String sessionId) async {
    if (sessionId.isEmpty) {
      return null;
    }
    jobPort.cancelIdleTimer(sessionId);
    if (isDisposed) {
      return null;
    }
    return _flushPendingBuffer(sessionId, triggerReason: 'session_evicted');
  }

  /// Handles `kernel.session.rollback_completed`: applies rollback telemetry correction,
  /// marks activated tentative skills `[Suspect Tentative Skill]`, and enqueues zero-delay retrospective.
  Future<BackgroundJobRecord?> handleRollbackCompletedEvent(
    Map<String, dynamic> payload,
  ) {
    final agentHomeDir = payload['agentHomeDir'] as String?;
    final personaId = (payload['personaId'] as String?) ?? 'default';
    final sessionId = (payload['sessionId'] as String?) ?? '';
    final restoredOpId = payload['restoredOpId'] as String?;
    final rollbackReason = (payload['rollbackReason'] as String?) ??
        (restoredOpId != null && restoredOpId.isNotEmpty
            ? 'User rolled back transaction to op $restoredOpId.'
            : null);
    return onRollbackTriggered(
      agentHomeDir: agentHomeDir,
      personaId: personaId,
      sessionId: sessionId,
      rollbackReason: rollbackReason,
    );
  }

  /// Applies rollback telemetry correction and immediately enqueues a zero-delay retrospective job ([D-808], [D-811]).
  Future<BackgroundJobRecord?> onRollbackTriggered({
    required String? agentHomeDir,
    required String personaId,
    required String sessionId,
    String? userPromptSummary,
    String? rollbackReason,
    List<ActivatedSkillRecord>? activatedSkillsOverride,
  }) async {
    if (agentHomeDir == null || agentHomeDir.trim().isEmpty || isDisposed) {
      return null;
    }
    final normalizedHome = p.normalize(p.absolute(agentHomeDir));
    jobPort.cancelIdleTimer(sessionId);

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

    if (isDisposed) {
      return null;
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

    return jobPort.enqueue(
      agentHomeDir: normalizedHome,
      jobType: GrowthJobTypes.retrospective,
      scopeKey: GrowthJobRecordCodec.scopeKeyForPersona(personaId),
      payload: GrowthJobRecordCodec.buildPayload(
        personaId: personaId,
        originSessionId: sessionId,
        originTurnRange: acc == null
            ? const <int>[]
            : <int>[acc.firstTurnIndex, acc.lastTurnIndex],
        triggerReason: 'rollback',
        trajectory: distilled.toJson(),
      ),
      wait: false,
    );
  }

  /// Handles `kernel.session.persona_bootstrapped` synchronously by emitting a `growth_event` notification.
  void handlePersonaBootstrappedEvent(Map<String, dynamic> payload) {
    if (isDisposed) {
      return;
    }
    final agentHomeDir = (payload['agentHomeDir'] as String?) ?? '';
    final personaId = (payload['personaId'] as String?) ?? 'default';
    final sessionId = (payload['sessionId'] as String?) ?? '';
    final contextId =
        (payload['contextId'] as String?) ?? 'bootstrap:$sessionId';
    final runPhase = (payload['runPhase'] as String?) ?? 'task';
    if (agentHomeDir.trim().isEmpty) {
      return;
    }
    onGrowthEvent?.call(
      GrowthEvent(
        agentHomeDir: agentHomeDir,
        personaId: personaId,
        jobId: 'bootstrap_$sessionId',
        kind: 'persona_bootstrapped',
        contextId: contextId,
        runPhase: runPhase,
      ),
    );
  }

  /// Handles `kanban.learning_confirmed` (`card_done` / `card_rework`) from the Kanban service
  /// via Plane 3 [SystemEventBus] with zero direct cross-service dependency ([D-2505], [D-2509]).
  Future<BackgroundJobRecord?> handleKanbanLearningConfirmedEvent(
    Map<String, dynamic> payload,
  ) async {
    final agentHomeDir = payload['agentHomeDir'] as String?;
    if (agentHomeDir == null || agentHomeDir.trim().isEmpty || isDisposed) {
      return null;
    }
    final normalizedHome = p.normalize(p.absolute(agentHomeDir));
    final cardId = (payload['cardId'] as String?) ?? '';
    final cardTitle = (payload['cardTitle'] as String?) ?? '';
    final acceptanceCriteria = (payload['acceptanceCriteria'] as String?) ?? '';
    final personaId = (payload['personaId'] as String?) ?? 'default';
    final originSessionId =
        (payload['originSessionId'] as String?) ?? 'card:$cardId';
    final outcomeKind = (payload['outcomeKind'] as String?) ?? 'card_done';
    final isRework = outcomeKind == 'card_rework';
    final succeeded = payload['succeeded'] == true && !isRework;
    final hasImplementerHistory = payload['hasImplementerHistory'] == true;
    final reviewComment = (payload['reviewComment'] as String?) ?? '';
    final firstTurnIndex = (payload['firstTurnIndex'] as num?)?.toInt() ?? 0;
    final lastTurnIndex =
        (payload['lastTurnIndex'] as num?)?.toInt() ?? firstTurnIndex;
    final finalResponse = (payload['finalResponseSummary'] as String?) ?? '';
    final activatedSkills = _decodeActivatedSkills(payload['activatedSkills']);
    final frictionEvents = _decodeFrictionEvents(payload['frictionEvents']);
    final editedFiles = _decodeStrings(payload['editedFiles']);
    final jjDiffStat = (payload['jjDiffStat'] as String?) ?? '';

    if (activatedSkills.isNotEmpty) {
      await _runTelemetryUpdate(
        agentHomeDir: normalizedHome,
        personaId: personaId,
        originSessionId: originSessionId,
        activatedSkillNames: activatedSkills.map((s) => s.name),
        succeeded: succeeded,
        rollbackCorrection: false,
      );
    }

    if (isDisposed) {
      return null;
    }

    final shouldEnqueueRetro = isRework ||
        activatedSkills.isNotEmpty ||
        editedFiles.isNotEmpty ||
        frictionEvents.isNotEmpty ||
        hasImplementerHistory;
    if (!shouldEnqueueRetro) {
      return null;
    }

    final suspectTentative = isRework
        ? activatedSkills
            .where((s) => s.maturity == SkillMaturity.tentative)
            .map((s) => s.name)
            .toList(growable: false)
        : const <String>[];

    final effectiveFrictions = <TrajectoryFrictionEvent>[];
    if (isRework) {
      final cleanComment = reviewComment.trim();
      final suspectPrefix = suspectTentative.isEmpty
          ? ''
          : '${suspectTentative.map((n) => '[Suspect Tentative Skill: $n]').join(' ')} ';
      effectiveFrictions.add(
        TrajectoryFrictionEvent(
          kind: 'syscall_error',
          syscallName: 'kanban_board_transition',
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

    final turnRange = (firstTurnIndex > 0 || lastTurnIndex > 0)
        ? <int>[firstTurnIndex, lastTurnIndex]
        : const <int>[];

    final distilled = distiller.distill(
      TrajectoryDistillInput(
        initialUserPrompt: goalBuf.toString(),
        finalResponseSummary: finalResponse.trim().isNotEmpty
            ? finalResponse
            : (isRework
                ? (reviewComment.isNotEmpty
                    ? reviewComment
                    : 'Card rework requested.')
                : 'Card "$cardId" approved and completed.'),
        outcome: isRework ? 'failed' : 'succeeded',
        activatedSkills: activatedSkills,
        suspectTentativeSkills: suspectTentative,
        frictionEvents: effectiveFrictions,
        editedFiles: editedFiles,
        jjDiffStat: jjDiffStat,
      ),
      redactor: redactor,
    );

    final shouldSkip = !isRework &&
        distilled.suspectTentativeSkills.isEmpty &&
        await _shouldSkipAutoRetrospectiveByTriage(
          normalizedHome: normalizedHome,
          distilled: distilled,
        );
    if (isDisposed) {
      return null;
    }
    if (shouldSkip) {
      _triageSkippedCount += 1;
      return null;
    }

    return jobPort.enqueue(
      agentHomeDir: normalizedHome,
      jobType: GrowthJobTypes.retrospective,
      scopeKey: GrowthJobRecordCodec.scopeKeyForPersona(personaId),
      payload: GrowthJobRecordCodec.buildPayload(
        personaId: personaId,
        originSessionId: originSessionId,
        originTurnRange: turnRange,
        triggerReason: isRework ? 'card_rework' : 'card_done',
        trajectory: distilled.toJson(),
      ),
      wait: false,
    );
  }

  /// Manually triggers a retrospective job (`_fm_agent_os/reflect` / CLI `/reflect`).
  Future<BackgroundJobRecord> triggerReflectNow({
    required String agentHomeDir,
    required String personaId,
    required String originSessionId,
    bool wait = true,
    String jobType = GrowthJobTypes.retrospective,
    TrajectoryDistillInput? fallbackInput,
  }) async {
    final normalizedHome = p.normalize(p.absolute(agentHomeDir));
    jobPort.cancelIdleTimer(originSessionId);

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

    return jobPort.enqueue(
      agentHomeDir: normalizedHome,
      jobType: jobType,
      scopeKey: GrowthJobRecordCodec.scopeKeyForPersona(personaId),
      payload: GrowthJobRecordCodec.buildPayload(
        personaId: personaId,
        originSessionId: originSessionId,
        originTurnRange: turnRange,
        triggerReason: 'manual_reflect',
        trajectory: distilled.toJson(),
      ),
      wait: wait,
    );
  }

  /// Triggers manual reflection for [personaId] even when no live session is open ([D-1410]).
  Future<BackgroundJobRecord> triggerReflectForPersona({
    required String agentHomeDir,
    required String personaId,
    String? originSessionId,
    bool wait = true,
    String jobType = GrowthJobTypes.retrospective,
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
      jobType: jobType,
      fallbackInput: fallbackInput,
    );
  }

  /// Queries Bot Home `[growth:*]` / `[genesis:*]` commit history, `conflict_pending` jobs,
  /// and shared skill proposals (filtered strictly to `serviceId: 'growth'`).
  Future<GrowthTimelineSnapshot> growthTimeline(String agentHomeDir) =>
      _statusInspector.growthTimeline(agentHomeDir);

  /// Returns counts of `pending`, `running`, and `conflictPending` growth jobs for [agentHomeDir].
  Future<Map<String, int>> statusCountsForAgentHome(String agentHomeDir) =>
      _statusInspector.statusCountsForAgentHome(agentHomeDir);

  /// Non-destructive, lock-free real-time snapshot of growth buffers, idle timers,
  /// active reflecting jobs, and recent job history ([D-1410], [D-2509]).
  Future<Map<String, dynamic>> inspectGrowthStatus(
    String agentHomeDir, {
    int recentJobLimit = 30,
  }) {
    final timerSnapshots = jobPort.listIdleTimers();
    return _statusInspector.inspectGrowthStatus(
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
      idleTimers: timerSnapshots.map(
        (t) => GrowthIdleTimerSnapshot(
          sessionId: t.timerKey,
          agentHomeDir: (t.metadata['agentHomeDir'] as String?) ?? '',
          personaId: (t.metadata['personaId'] as String?) ?? 'default',
          dueAtUtc: t.dueAtUtc,
        ),
      ),
      runningJobIdsByHomePersona: jobPort.runningJobIdsSnapshot(),
    );
  }

  /// Returns `true` if `growth` has any active in-flight or persisted `pending` / `running`
  /// job for [previousAgentHomeDir] ([D-2508]).
  Future<bool> hasActiveJobsForBotHome(String previousAgentHomeDir) async {
    if (previousAgentHomeDir.trim().isEmpty) {
      return false;
    }
    final normalizedHome = p.normalize(p.absolute(previousAgentHomeDir));
    final normHomeKey = _canonicalKeyForHome(normalizedHome);

    final runningSnapshot = jobPort.runningJobIdsSnapshot();
    for (final key in runningSnapshot.keys) {
      if (key.toLowerCase().startsWith('${normHomeKey.toLowerCase()}::')) {
        return true;
      }
    }

    final pending = await jobPort.listJobs(
      normalizedHome,
      status: BackgroundJobStatus.pending,
    );
    if (pending.isNotEmpty) {
      return true;
    }
    final running = await jobPort.listJobs(
      normalizedHome,
      status: BackgroundJobStatus.running,
    );
    return running.isNotEmpty;
  }

  /// Returns a compact lock-free status summary for `_fm_agent_os/status`.
  Map<String, dynamic> buildCompactStatus() => <String, dynamic>{
        'inFlightJobCount': inFlightJobCount,
        'activeIdleTimersCount': activeIdleTimerCount,
        'pendingBuffersCount': pendingBufferCount,
        'retrospectiveIdleDelaySeconds': retrospectiveIdleDelay.inSeconds,
        'triageSkippedCount': _triageSkippedCount,
      };

  Future<void> waitForAllInFlight() => jobPort.waitForAllInFlight();
  Future<void> waitForIdle({Duration? timeout}) =>
      jobPort.waitForIdle(timeout: timeout);

  /// Idempotently clears in-memory buffers and disposes the scoped [jobPort]
  /// (cancelling timers, draining tracked tasks, interrupting active jobs and
  /// atomically reverting them to `pending`).
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _pendingBuffers.clear();
    _lastTurnSkillsBySession.clear();
    await jobPort.dispose();
  }

  Future<BackgroundJobRecord?> _flushPendingBuffer(
    String sessionId, {
    required String triggerReason,
  }) async {
    final buffer = _pendingBuffers.remove(sessionId);
    if (buffer == null || isDisposed) {
      return null;
    }
    final distilled = distiller.distill(
      buffer.accumulator.toDistillInput(),
      redactor: redactor,
    );
    final shouldSkip = distilled.suspectTentativeSkills.isEmpty &&
        await _shouldSkipAutoRetrospectiveByTriage(
          normalizedHome: buffer.agentHomeDir,
          distilled: distilled,
        );
    if (isDisposed) {
      return null;
    }
    if (shouldSkip) {
      _triageSkippedCount += 1;
      return null;
    }
    return jobPort.enqueue(
      agentHomeDir: buffer.agentHomeDir,
      jobType: GrowthJobTypes.retrospective,
      scopeKey: GrowthJobRecordCodec.scopeKeyForPersona(buffer.personaId),
      payload: GrowthJobRecordCodec.buildPayload(
        personaId: buffer.personaId,
        originSessionId: buffer.originSessionId,
        originTurnRange: <int>[
          buffer.accumulator.firstTurnIndex,
          buffer.accumulator.lastTurnIndex,
        ],
        triggerReason: triggerReason,
        trajectory: distilled.toJson(),
      ),
      wait: false,
    );
  }

  /// Evaluates whether an automatic retrospective job can be skipped via the
  /// decoupled internal [RuntimeDecisionEvaluationPort] ([D-3014]).
  ///
  /// Never skips when [isDisposed] or `distilled.suspectTentativeSkills` is
  /// non-empty. Performs 0 HTTP calls when unmounted/unavailable, and is
  /// unconditionally Fail-Open on any error, timeout, or `null` outcome.
  Future<bool> _shouldSkipAutoRetrospectiveByTriage({
    required String normalizedHome,
    required DistilledTrajectory distilled,
  }) async {
    if (isDisposed || distilled.suspectTentativeSkills.isNotEmpty) {
      return false;
    }
    RuntimeDecisionPredicateOutcome? outcome;
    try {
      final port = decisionPortProvider?.call();
      if (port == null ||
          !port.isAvailableForScope(
            cwd: normalizedHome,
            agentHomeDir: normalizedHome,
          )) {
        return false;
      }
      outcome = await port.evaluatePredicateOrNull(
        RuntimeDecisionPredicateQuery(
          callerTag: 'growth.retrospective_triage',
          cwd: normalizedHome,
          agentHomeDir: normalizedHome,
          stateText: distilled.renderPromptMarkdown(),
          questionId: 'has_reusable_learning',
          instructions:
              'Does this completed task trajectory contain non-trivial friction, error recovery, multi-step architectural insight, or reusable domain procedure worth extracting into a persistent skill or episodic memory?',
          trueDescription:
              'Contains reusable workflow lessons, recovered friction/errors, or durable project knowledge worth recording.',
          falseDescription:
              'Routine/trivial execution with no new reusable skill or durable lesson to extract.',
          priority: ExecutionPriority.low,
          timeout: decisionTriageTimeout,
        ),
      );
    } catch (_) {
      outcome = null;
    }
    if (outcome != null && outcome.probability < retrospectiveTriageThreshold) {
      return true;
    }
    return false;
  }

  Future<BackgroundJobExecutionResult> _executeJob(
    BackgroundJobRecord runningRec, {
    required CancellationToken cancelToken,
  }) async {
    final personaId = GrowthJobRecordCodec.personaIdOf(runningRec);
    final triggerReason = GrowthJobRecordCodec.triggerReasonOf(runningRec);
    onGrowthEvent?.call(
      GrowthEvent(
        agentHomeDir: runningRec.agentHomeDir,
        personaId: personaId,
        jobId: runningRec.jobId,
        kind: 'job_started',
        triggerReason: triggerReason,
      ),
    );

    final runResult = await _executor.runJob(
      runningRec,
      cancelToken: cancelToken,
    );

    return BackgroundJobExecutionResult(
      status: runResult.status,
      result: runResult.toJobResult().toJson(),
      onPersisted: (persistedRec) {
        final persistedPersona =
            GrowthJobRecordCodec.personaIdOf(persistedRec);
        final persistedTrigger =
            GrowthJobRecordCodec.triggerReasonOf(persistedRec);
        if (runResult.status == BackgroundJobStatus.completed) {
          if (runResult.learnedSkillManifests.isNotEmpty ||
              runResult.journalAppended) {
            final notice = runResult.mutatedSkills.isNotEmpty
                ? '[Growth Notice] Learned/updated skills: ${runResult.mutatedSkills.join(', ')}'
                : (runResult.journalAppended
                    ? '[Growth Notice] Episodic journal updated by retrospective.'
                    : null);
            onSkillsLearned?.call(
              persistedRec.agentHomeDir,
              persistedPersona,
              runResult.learnedSkillManifests,
              growthNotice: notice,
            );
          }
          onGrowthEvent?.call(
            GrowthEvent(
              agentHomeDir: persistedRec.agentHomeDir,
              personaId: persistedPersona,
              jobId: persistedRec.jobId,
              kind: _mapActionToEventKind(runResult.action),
              skills: runResult.mutatedSkills,
              jjChangeId: runResult.integratedChangeId,
              triggerReason: persistedTrigger,
            ),
          );
        } else if (runResult.status == BackgroundJobStatus.conflictPending) {
          onGrowthEvent?.call(
            GrowthEvent(
              agentHomeDir: persistedRec.agentHomeDir,
              personaId: persistedPersona,
              jobId: persistedRec.jobId,
              kind: 'conflict_pending',
              skills: runResult.mutatedSkills,
              jjChangeId: runResult.conflictedChangeId,
              conflictedFiles: runResult.conflictedFiles,
              triggerReason: persistedTrigger,
            ),
          );
        } else if (runResult.status == BackgroundJobStatus.noop) {
          onGrowthEvent?.call(
            GrowthEvent(
              agentHomeDir: persistedRec.agentHomeDir,
              personaId: persistedPersona,
              jobId: persistedRec.jobId,
              kind: 'noop',
              triggerReason: persistedTrigger,
              noopReason: runResult.noopReason,
            ),
          );
        } else if (runResult.status == BackgroundJobStatus.failed) {
          onGrowthEvent?.call(
            GrowthEvent(
              agentHomeDir: persistedRec.agentHomeDir,
              personaId: persistedPersona,
              jobId: persistedRec.jobId,
              kind: 'job_failed',
              triggerReason: persistedTrigger,
              errorMessage: runResult.errorMessage,
            ),
          );
        }
      },
    );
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
          jobId: 'promote_${jobPort.nextJobId()}',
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

  static List<ActivatedSkillRecord> _decodeActivatedSkills(Object? raw) {
    if (raw is! List) {
      return const <ActivatedSkillRecord>[];
    }
    final out = <ActivatedSkillRecord>[];
    for (final item in raw) {
      if (item is Map<String, dynamic>) {
        out.add(ActivatedSkillRecord.fromJson(item));
      } else if (item is Map) {
        out.add(
          ActivatedSkillRecord.fromJson(
            item.map<String, dynamic>(
              (Object? k, Object? v) => MapEntry<String, dynamic>('$k', v),
            ),
          ),
        );
      }
    }
    return out;
  }

  static List<TrajectoryFrictionEvent> _decodeFrictionEvents(Object? raw) {
    if (raw is! List) {
      return const <TrajectoryFrictionEvent>[];
    }
    final out = <TrajectoryFrictionEvent>[];
    for (final item in raw) {
      if (item is Map<String, dynamic>) {
        out.add(TrajectoryFrictionEvent.fromJson(item));
      } else if (item is Map) {
        out.add(
          TrajectoryFrictionEvent.fromJson(
            item.map<String, dynamic>(
              (Object? k, Object? v) => MapEntry<String, dynamic>('$k', v),
            ),
          ),
        );
      }
    }
    return out;
  }

  static List<String> _decodeStrings(Object? raw) {
    if (raw is! List) {
      return const <String>[];
    }
    return raw.whereType<String>().toList(growable: false);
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
