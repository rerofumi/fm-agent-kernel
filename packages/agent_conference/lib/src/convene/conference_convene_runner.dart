import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;

import '../conference_protocol.dart';
import '../group_chat_orchestrator.dart';
import '../prompts/conference_prompts.dart';

class _ActiveConveneRun {
  _ActiveConveneRun({
    required this.conveneId,
    required this.normHomeKey,
    required this.cancelSource,
    required this.participantIdsLower,
  });

  final String conveneId;
  final String normHomeKey;
  final CancellationTokenSource cancelSource;
  final Set<String> participantIdsLower;
}

class _ConveneTurnOutcome {
  const _ConveneTurnOutcome({
    required this.cancelled,
    required this.status,
    required this.text,
    required this.effectiveModel,
    required this.stepsExecuted,
    required this.deltaTotalTokens,
    required this.deltaUncachedPromptTokens,
    required this.deltaCostMicroUsd,
  });

  final bool cancelled;
  final String status;
  final String text;
  final String effectiveModel;
  final int stepsExecuted;
  final int deltaTotalTokens;
  final int deltaUncachedPromptTokens;
  final int deltaCostMicroUsd;
}

/// Optional lifecycle callback invoked when an agent-initiated `conference_convene`
/// run starts ([D-2704] §4.2).
typedef ConveneRoundStartedCallback = void Function({
  required String conveneId,
  required String contextId,
  required String agentHomeDir,
  required ConferenceProtocol protocol,
  required List<String> participants,
  required int maxBotTurns,
  required String timestampUtc,
});

/// Optional lifecycle callback invoked when an agent-initiated `conference_convene`
/// run completes ([D-2704] §4.2).
typedef ConveneRoundCompletedCallback = void Function({
  required String conveneId,
  required String contextId,
  required String agentHomeDir,
  required ConferenceProtocol protocol,
  required List<String> participants,
  required List<String> speakers,
  required int botTurnsExecuted,
  required int maxBotTurns,
  required int passCount,
  required String stopReason,
  required String timestampUtc,
});

/// Isolated, in-memory, read-only multi-persona mini-conference runner for the
/// `conference_convene` Ring 1 service command ([D-2709]).
///
/// Key guarantees:
/// - Never writes to `ChatTimelineStore('chat:group')` or emits `_fm_agent_os/chat_event`.
/// - Never persists session snapshots to `.agent_os/sessions/` or triggers `GrowthCoordinator`.
/// - Derives strictly isolated child configs via
///   [KernelBootstrap.deriveIsolatedReadOnlyChildConfig] (`isGroupChatSession: true`,
///   `isConsultSession: true`, zero `svc:*` capabilities, host-fixed [ConferenceConveneBudget]).
/// - Runs participant turns strictly serially (`await`) so single-slot
///   [ProviderExecutionQueue] (`maxConcurrent == 1`) never deadlocks.
/// - Links parent `execContext.context.cancelToken` and disposes all child
///   [KernelBootstrap] instances in `finally`.
class ConferenceConveneRunner {
  ConferenceConveneRunner({
    DateTime Function()? clock,
    this.bootstrapFactory,
    this.onRoundStarted,
    this.onRoundCompleted,
  }) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

  /// Optional test hook overriding [KernelBootstrap.create] for child participant sessions.
  final KernelBootstrap Function(KernelBootstrapConfig config)?
      bootstrapFactory;

  final ConveneRoundStartedCallback? onRoundStarted;
  final ConveneRoundCompletedCallback? onRoundCompleted;

  final Map<String, _ActiveConveneRun> _activeRuns =
      <String, _ActiveConveneRun>{};
  int _runSeq = 0;
  bool _disposed = false;

  /// Total number of currently active `conference_convene` runs across all Bot Homes.
  int get activeRunCount => _activeRuns.length;

  /// Returns `true` if any `conference_convene` run is active for [agentHomeDir].
  bool hasActiveRunsForHome(String agentHomeDir) {
    final trimmed = agentHomeDir.trim();
    if (trimmed.isEmpty) {
      return false;
    }
    final key = WorkspaceScopedRegistry.normalizePathKey(trimmed);
    for (final run in _activeRuns.values) {
      if (run.normHomeKey == key) {
        return true;
      }
    }
    return false;
  }

  /// Returns `true` if [personaId] is participating in any active `conference_convene`
  /// run for [agentHomeDir] (case-insensitive; used by `PersonaUsageGuard`).
  bool isPersonaParticipating(String agentHomeDir, String personaId) {
    final trimmedHome = agentHomeDir.trim();
    final lowerPersona = personaId.trim().toLowerCase();
    if (trimmedHome.isEmpty || lowerPersona.isEmpty) {
      return false;
    }
    final key = WorkspaceScopedRegistry.normalizePathKey(trimmedHome);
    for (final run in _activeRuns.values) {
      if (run.normHomeKey == key &&
          run.participantIdsLower.contains(lowerPersona)) {
        return true;
      }
    }
    return false;
  }

  /// Executes an isolated read-only multi-persona mini-conference ([D-2709]).
  Future<SyscallResult<Map<String, dynamic>>> run({
    required ServiceCommandBindingContext sessionContext,
    required SyscallExecutionContext execContext,
    required String topic,
    required ConferenceProtocol protocol,
    List<String>? explicitParticipants,
    required int maxBotTurns,
    String? defaultResponderPersonaId,
    String? targetWorkspaceDir,
  }) async {
    if (_disposed) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'CONFERENCE_SERVICE_DISPOSED',
          message: 'Conference service has been disposed.',
          recoverable: false,
        ),
      );
    }

    final cleanTopic = topic.trim();
    if (cleanTopic.isEmpty) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'EMPTY_CONFERENCE_TOPIC',
          message: 'conference_convene requires a non-empty topic.',
          recoverable: true,
        ),
      );
    }
    if (maxBotTurns < ConferenceConveneBudget.minMaxBotTurns ||
        maxBotTurns > ConferenceConveneBudget.maxAllowedBotTurns) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_MAX_BOT_TURNS',
          message:
              'maxBotTurns ($maxBotTurns) must be between ${ConferenceConveneBudget.minMaxBotTurns} and ${ConferenceConveneBudget.maxAllowedBotTurns}.',
          recoverable: true,
        ),
      );
    }

    final rawHome = sessionContext.bootstrap.executionRoots.agentHomeDir;
    if (rawHome == null || rawHome.trim().isEmpty) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'BOT_MODE_REQUIRED',
          message: 'conference_convene requires Bot Mode (--bot-home).',
          recoverable: false,
        ),
      );
    }
    final normHome = p.normalize(p.absolute(rawHome.trim()));
    final allPersonas = listPersonaIdsInBotHome(normHome);

    // Resolve & validate explicit participants against Bot Home (zero side effects).
    List<String>? resolvedExplicitParticipants;
    if (explicitParticipants != null) {
      if (explicitParticipants.isEmpty) {
        return const SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_PARTICIPANTS',
            message: 'participants must be a non-empty list of persona IDs.',
            recoverable: true,
          ),
        );
      }
      final canonicalList = <String>[];
      for (final rawId in explicitParticipants) {
        final trimmed = rawId.trim();
        if (trimmed.isEmpty ||
            (trimmed.toLowerCase() != 'default' &&
                !ExecutionRoots.isValidPersonaId(trimmed))) {
          return SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_PARTICIPANTS',
              message: 'Invalid persona ID "$rawId" in participants.',
              recoverable: true,
            ),
          );
        }
        final resolved = resolveExistingPersonaIdInBotHome(normHome, trimmed);
        if (resolved == null) {
          return SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: SyscallErrorCode.enoent,
              reason: 'PERSONA_NOT_FOUND',
              message:
                  'Persona "$trimmed" does not exist in Bot Home "$normHome".',
              recoverable: true,
            ),
          );
        }
        canonicalList.add(resolved);
      }
      resolvedExplicitParticipants = canonicalList;
    }

    // Resolve & validate defaultResponderPersonaId against Bot Home (zero side effects).
    String? resolvedDefaultResponder;
    if (defaultResponderPersonaId != null) {
      final trimmed = defaultResponderPersonaId.trim();
      if (trimmed.isEmpty ||
          (trimmed.toLowerCase() != 'default' &&
              !ExecutionRoots.isValidPersonaId(trimmed))) {
        return SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_PERSONA_ID',
            message:
                'Invalid defaultResponderPersonaId "$defaultResponderPersonaId".',
            recoverable: true,
          ),
        );
      }
      final resolved = resolveExistingPersonaIdInBotHome(normHome, trimmed);
      if (resolved == null) {
        return SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'PERSONA_NOT_FOUND',
            message:
                'Persona "$trimmed" does not exist in Bot Home "$normHome".',
            recoverable: true,
          ),
        );
      }
      resolvedDefaultResponder = resolved;
    }

    // Resolve & validate targetWorkspaceDir (zero side effects).
    final String effectiveTargetDir;
    if (targetWorkspaceDir != null && targetWorkspaceDir.trim().isNotEmpty) {
      final normTarget = p.normalize(p.absolute(targetWorkspaceDir.trim()));
      if (!Directory(normTarget).existsSync()) {
        return SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'WORKSPACE_NOT_FOUND',
            message: 'Target workspace "$normTarget" does not exist.',
            recoverable: true,
          ),
        );
      }
      final idRes = JjRepositoryIdentity.tryResolve(normTarget);
      if (!idRes.ok) {
        return SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'NOT_A_JJ_REPO',
            message:
                'Target workspace "$normTarget" is not a valid Jujutsu repository.',
            recoverable: true,
          ),
        );
      }
      effectiveTargetDir = idRes.value!.workspaceRoot;
    } else {
      effectiveTargetDir = sessionContext.bootstrap.workspaceHostRoot;
    }

    final extractedMentions = GroupChatOrchestrator.extractValidMentions(
      text: cleanTopic,
      participants: allPersonas,
    );
    final participants = resolveConferenceParticipants(
      allPersonas: allPersonas,
      extractedMentions: extractedMentions,
      explicitParticipants: resolvedExplicitParticipants,
    );
    final representativePersonaId = resolveRepresentativePersonaId(
      allPersonas: allPersonas,
      participants: participants,
      defaultResponderPersonaId: resolvedDefaultResponder,
    );

    final startNow = _clock().toUtc();
    _runSeq += 1;
    final rand = Random.secure()
        .nextInt(0xFFFF)
        .toRadixString(16)
        .padLeft(4, '0');
    final conveneId = 'conv_${startNow.millisecondsSinceEpoch}_${_runSeq}_$rand';
    final contextId = 'conference:convene:$conveneId';

    final conveneCancelSource = CancellationTokenSource();
    final parentCancelToken = execContext.context.cancelToken;
    if (parentCancelToken != null) {
      if (parentCancelToken.isCancelled) {
        conveneCancelSource.cancel(
          parentCancelToken.reason ?? 'parent_cancelled',
        );
      } else {
        unawaited(
          parentCancelToken.onCancel.then((_) {
            conveneCancelSource.cancel(
              parentCancelToken.reason ?? 'parent_cancelled',
            );
          }),
        );
      }
    }

    final activeParticipantsLower = <String>{
      ...participants.map((id) => id.toLowerCase()),
      representativePersonaId.toLowerCase(),
    };
    final activeRun = _ActiveConveneRun(
      conveneId: conveneId,
      normHomeKey: WorkspaceScopedRegistry.normalizePathKey(normHome),
      cancelSource: conveneCancelSource,
      participantIdsLower: activeParticipantsLower,
    );
    _activeRuns[conveneId] = activeRun;

    onRoundStarted?.call(
      conveneId: conveneId,
      contextId: contextId,
      agentHomeDir: normHome,
      protocol: protocol,
      participants: participants,
      maxBotTurns: maxBotTurns,
      timestampUtc: startNow.toIso8601String(),
    );

    final participantBootstraps = <String, KernelBootstrap>{};
    final turns = <Map<String, dynamic>>[];
    final speakers = <String>[];
    var botTurnsExecuted = 0;
    var passCount = 0;
    var totalStepsExecuted = 0;
    var totalTokensUsed = 0;
    var totalUncachedPromptTokensUsed = 0;
    var totalCostMicroUsdUsed = 0;
    var conclusion = '';
    String? stopReason;

    Future<SyscallResult<KernelBootstrap>> getOrCreateBootstrap(
      String personaId,
    ) async {
      final existing = participantBootstraps[personaId];
      if (existing != null) {
        return SyscallResult<KernelBootstrap>.success(existing);
      }
      final rootsRes = ExecutionRootsResolver.resolve(
        cwd: effectiveTargetDir,
        agentHomeDir: normHome,
        personaId: personaId,
      );
      if (!rootsRes.ok) {
        return SyscallResult<KernelBootstrap>.failure(rootsRes.error!);
      }
      final childConfig =
          sessionContext.bootstrap.deriveIsolatedReadOnlyChildConfig(
        childRoots: rootsRes.value!,
        childSessionId: 'convene_${conveneId}_$personaId',
        childContextId: contextId,
        quota: ConferenceConveneBudget.toTurnResourceQuota(),
        maxStepsPerTurn: ConferenceConveneBudget.maxStepsPerTurn,
        isGroupChatSession: true,
      );
      try {
        final bootstrap =
            (bootstrapFactory ?? KernelBootstrap.create)(childConfig);
        participantBootstraps[personaId] = bootstrap;
        return SyscallResult<KernelBootstrap>.success(bootstrap);
      } on KernelBootstrapException catch (e) {
        return SyscallResult<KernelBootstrap>.failure(e.error);
      }
    }

    Future<_ConveneTurnOutcome> runParticipantTurn({
      required String personaId,
      required String prompt,
    }) async {
      if (conveneCancelSource.token.isCancelled) {
        return const _ConveneTurnOutcome(
          cancelled: true,
          status: 'cancelled',
          text: '',
          effectiveModel: '',
          stepsExecuted: 0,
          deltaTotalTokens: 0,
          deltaUncachedPromptTokens: 0,
          deltaCostMicroUsd: 0,
        );
      }
      final bootRes = await getOrCreateBootstrap(personaId);
      if (!bootRes.ok) {
        return _ConveneTurnOutcome(
          cancelled: false,
          status: 'error',
          text: bootRes.error!.message,
          effectiveModel: '',
          stepsExecuted: 0,
          deltaTotalTokens: 0,
          deltaUncachedPromptTokens: 0,
          deltaCostMicroUsd: 0,
        );
      }
      final bootstrap = bootRes.value!;
      final usage = bootstrap.pcb.quotaUsage;
      final beforeTokens = usage.totalTokensUsed;
      final beforeUncached = usage.uncachedPromptTokensUsed;
      final beforeCost = usage.costMicroUsdUsed;

      final turnResult = await bootstrap.leadAgent.runTurn(
        userInput: prompt,
        cancelToken: conveneCancelSource.token,
        executionPriority: ExecutionPriority.high,
      );

      final deltaTokens = usage.totalTokensUsed - beforeTokens;
      final deltaUncached = usage.uncachedPromptTokensUsed - beforeUncached;
      final deltaCost = usage.costMicroUsdUsed - beforeCost;
      final effectiveModel = turnResult.model?.canonicalId ??
          bootstrap.modelResolver.effectiveModelString();

      final finalText = turnResult.finalText.trim();
      if (conveneCancelSource.token.isCancelled ||
          turnResult.stopReason == StopReason.cancelled) {
        return _ConveneTurnOutcome(
          cancelled: true,
          status: 'cancelled',
          text: finalText,
          effectiveModel: effectiveModel,
          stepsExecuted: turnResult.steps,
          deltaTotalTokens: deltaTokens,
          deltaUncachedPromptTokens: deltaUncached,
          deltaCostMicroUsd: deltaCost,
        );
      }

      final postQuotaErr = usage.checkBeforeSyscall(bootstrap.pcb.quota);
      final quotaReached =
          turnResult.stopReason == StopReason.quotaExceeded ||
              turnResult.error?.code == SyscallErrorCode.edquot ||
              turnResult.error?.reason == 'MAX_STEPS_EXCEEDED' ||
              postQuotaErr != null;

      if (quotaReached) {
        return _ConveneTurnOutcome(
          cancelled: false,
          status: 'quota_reached',
          text: finalText,
          effectiveModel: effectiveModel,
          stepsExecuted: turnResult.steps,
          deltaTotalTokens: deltaTokens,
          deltaUncachedPromptTokens: deltaUncached,
          deltaCostMicroUsd: deltaCost,
        );
      }

      if (!turnResult.ok && turnResult.error != null) {
        final fallbackText = finalText.isNotEmpty
            ? finalText
            : turnResult.error!.message;
        return _ConveneTurnOutcome(
          cancelled: false,
          status: 'error',
          text: fallbackText,
          effectiveModel: effectiveModel,
          stepsExecuted: turnResult.steps,
          deltaTotalTokens: deltaTokens,
          deltaUncachedPromptTokens: deltaUncached,
          deltaCostMicroUsd: deltaCost,
        );
      }

      return _ConveneTurnOutcome(
        cancelled: false,
        status: 'completed',
        text: finalText,
        effectiveModel: effectiveModel,
        stepsExecuted: turnResult.steps,
        deltaTotalTokens: deltaTokens,
        deltaUncachedPromptTokens: deltaUncached,
        deltaCostMicroUsd: deltaCost,
      );
    }

    void accumulateUsage(_ConveneTurnOutcome outcome) {
      totalStepsExecuted += outcome.stepsExecuted;
      totalTokensUsed += outcome.deltaTotalTokens;
      totalUncachedPromptTokensUsed += outcome.deltaUncachedPromptTokens;
      totalCostMicroUsdUsed += outcome.deltaCostMicroUsd;
    }

    void recordTurn({
      required String personaId,
      required String stage,
      required String role,
      required _ConveneTurnOutcome outcome,
    }) {
      botTurnsExecuted += 1;
      speakers.add(personaId);
      turns.add(<String, dynamic>{
        'turnIndex': botTurnsExecuted,
        'personaId': personaId,
        'stage': stage,
        'role': role,
        'status': outcome.status,
        'effectiveModel': outcome.effectiveModel,
        'text': outcome.text,
      });
      if (outcome.text.isNotEmpty) {
        conclusion = outcome.text;
      }
    }

    try {
      final preRoundTranscript = 'Topic: $cleanTopic';

      switch (protocol) {
        case ConferenceProtocol.delphi:
          stopReason = await _runDelphi(
            participants: participants,
            representativePersonaId: representativePersonaId,
            maxBotTurns: maxBotTurns,
            preRoundTranscript: preRoundTranscript,
            runTurn: runParticipantTurn,
            accumulateUsage: accumulateUsage,
            recordTurn: recordTurn,
            isCancelled: () => conveneCancelSource.token.isCancelled,
          );
        case ConferenceProtocol.debate:
          stopReason = await _runDebate(
            participants: participants,
            representativePersonaId: representativePersonaId,
            maxBotTurns: maxBotTurns,
            topic: cleanTopic,
            runTurn: runParticipantTurn,
            accumulateUsage: accumulateUsage,
            recordTurn: recordTurn,
            isCancelled: () => conveneCancelSource.token.isCancelled,
          );
        case ConferenceProtocol.brainstorm:
          final bsResult = await _runBrainstorm(
            participants: participants,
            extractedMentions: extractedMentions,
            representativePersonaId: representativePersonaId,
            maxBotTurns: maxBotTurns,
            topic: cleanTopic,
            runTurn: runParticipantTurn,
            accumulateUsage: accumulateUsage,
            recordTurn: recordTurn,
            isCancelled: () => conveneCancelSource.token.isCancelled,
            getBotTurnsExecuted: () => botTurnsExecuted,
          );
          stopReason = bsResult.stopReason;
          passCount = bsResult.passCount;
      }

      final endNow = _clock().toUtc();
      onRoundCompleted?.call(
        conveneId: conveneId,
        contextId: contextId,
        agentHomeDir: normHome,
        protocol: protocol,
        participants: participants,
        speakers: List<String>.unmodifiable(speakers),
        botTurnsExecuted: botTurnsExecuted,
        maxBotTurns: maxBotTurns,
        passCount: passCount,
        stopReason: stopReason,
        timestampUtc: endNow.toIso8601String(),
      );

      return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
        'conveneId': conveneId,
        'contextId': contextId,
        'topic': cleanTopic,
        'protocol': protocol.wireValue,
        'participants': List<String>.from(participants),
        'representativePersonaId': representativePersonaId,
        'speakers': List<String>.from(speakers),
        'turns': turns,
        'conclusion': conclusion,
        'botTurnsExecuted': botTurnsExecuted,
        'maxBotTurns': maxBotTurns,
        'passCount': passCount,
        'stopReason': stopReason,
        'usage': <String, dynamic>{
          'stepsExecuted': totalStepsExecuted,
          'totalTokensUsed': totalTokensUsed,
          'uncachedPromptTokensUsed': totalUncachedPromptTokensUsed,
          'costMicroUsdUsed': totalCostMicroUsdUsed,
        },
      });
    } finally {
      _activeRuns.remove(conveneId);
      for (final bootstrap in participantBootstraps.values) {
        try {
          await bootstrap.dispose();
        } catch (_) {
          // Best-effort disposal of short-lived participant sessions.
        }
      }
      participantBootstraps.clear();
    }
  }

  Future<String> _runDelphi({
    required List<String> participants,
    required String representativePersonaId,
    required int maxBotTurns,
    required String preRoundTranscript,
    required Future<_ConveneTurnOutcome> Function({
      required String personaId,
      required String prompt,
    }) runTurn,
    required void Function(_ConveneTurnOutcome) accumulateUsage,
    required void Function({
      required String personaId,
      required String stage,
      required String role,
      required _ConveneTurnOutcome outcome,
    }) recordTurn,
    required bool Function() isCancelled,
  }) async {
    final n = participants.length;
    final m = maxBotTurns;

    // Solo participant == representative -> single balanced turn.
    if (n == 1 &&
        representativePersonaId.toLowerCase() ==
            participants.first.toLowerCase()) {
      final p0 = participants.first;
      final prompt = ConferencePrompts.buildDelphiStage1Prompt(
        speakerPersonaId: p0,
        participants: participants,
        preRoundTranscript: preRoundTranscript,
        singleParticipantSolo: true,
      );
      final outcome = await runTurn(personaId: p0, prompt: prompt);
      accumulateUsage(outcome);
      if (outcome.cancelled || isCancelled()) {
        return 'cancelled';
      }
      recordTurn(
        personaId: p0,
        stage: 'stage1_independent',
        role: 'solo_balanced',
        outcome: outcome,
      );
      return 'single_participant_completed';
    }

    final int stage1Limit;
    final bool runStage2;
    if (m >= n + 1) {
      stage1Limit = n;
      runStage2 = true;
    } else if (m >= 3) {
      stage1Limit = m - 1;
      runStage2 = true;
    } else {
      // m == 1 or m == 2: collect independent Stage 1 evaluations only.
      stage1Limit = m < n ? m : n;
      runStage2 = false;
    }

    final stage1Opinions = <DelphiStage1Opinion>[];
    for (var i = 0; i < stage1Limit; i++) {
      if (isCancelled()) {
        return 'cancelled';
      }
      final panelist = participants[i];
      // Strictly use immutable preRoundTranscript (zero leakage of other Stage 1 answers).
      final prompt = ConferencePrompts.buildDelphiStage1Prompt(
        speakerPersonaId: panelist,
        participants: participants,
        preRoundTranscript: preRoundTranscript,
      );
      final outcome = await runTurn(personaId: panelist, prompt: prompt);
      accumulateUsage(outcome);
      if (outcome.cancelled || isCancelled()) {
        return 'cancelled';
      }
      recordTurn(
        personaId: panelist,
        stage: 'stage1_independent',
        role: 'panelist',
        outcome: outcome,
      );
      if (outcome.text.isNotEmpty) {
        stage1Opinions.add(
          DelphiStage1Opinion(
            personaId: panelist,
            displayName: panelist,
            text: outcome.text,
          ),
        );
      }
    }

    if (!runStage2) {
      return 'max_bot_turns_reached';
    }
    if (isCancelled()) {
      return 'cancelled';
    }
    if (stage1Opinions.isEmpty) {
      return 'error';
    }

    final synthPrompt = ConferencePrompts.buildDelphiStage2SynthesisPrompt(
      synthesizerPersonaId: representativePersonaId,
      preRoundTranscript: preRoundTranscript,
      stage1Opinions: stage1Opinions,
    );
    final synthOutcome = await runTurn(
      personaId: representativePersonaId,
      prompt: synthPrompt,
    );
    accumulateUsage(synthOutcome);
    if (synthOutcome.cancelled || isCancelled()) {
      return 'cancelled';
    }
    recordTurn(
      personaId: representativePersonaId,
      stage: 'stage2_synthesis',
      role: 'synthesizer',
      outcome: synthOutcome,
    );
    return 'delphi_synthesized';
  }

  Future<String> _runDebate({
    required List<String> participants,
    required String representativePersonaId,
    required int maxBotTurns,
    required String topic,
    required Future<_ConveneTurnOutcome> Function({
      required String personaId,
      required String prompt,
    }) runTurn,
    required void Function(_ConveneTurnOutcome) accumulateUsage,
    required void Function({
      required String personaId,
      required String stage,
      required String role,
      required _ConveneTurnOutcome outcome,
    }) recordTurn,
    required bool Function() isCancelled,
  }) async {
    final assignment = DebateRoleAssignment.resolve(
      participants: participants,
      representativePersonaId: representativePersonaId,
    );
    final liveLines = <String>['Topic: $topic'];
    final m = maxBotTurns;

    if (participants.length == 1) {
      final p0 = participants.first;
      final prompt = ConferencePrompts.buildDebateTurnPrompt(
        speakerPersonaId: p0,
        role: DebateRole.soloBalanced,
        phase: assignment.isSolo ? 'solo' : 'opening',
        participants: participants,
        recentTranscript: liveLines.join('\n'),
      );
      final outcome = await runTurn(personaId: p0, prompt: prompt);
      accumulateUsage(outcome);
      if (outcome.cancelled || isCancelled()) {
        return 'cancelled';
      }
      recordTurn(
        personaId: p0,
        stage: assignment.isSolo ? 'solo' : 'opening',
        role: DebateRole.soloBalanced.wireValue,
        outcome: outcome,
      );
      if (outcome.text.isNotEmpty) {
        liveLines.add('@$p0: ${outcome.text}');
      }
      if (assignment.isSolo) {
        return 'single_participant_completed';
      }
      if (m < 2) {
        return 'max_bot_turns_reached';
      }
      if (isCancelled()) {
        return 'cancelled';
      }
      final adjPrompt = ConferencePrompts.buildDebateTurnPrompt(
        speakerPersonaId: assignment.adjudicator,
        role: DebateRole.adjudicator,
        phase: 'adjudication',
        participants: participants,
        recentTranscript: liveLines.join('\n'),
      );
      final adjOutcome = await runTurn(
        personaId: assignment.adjudicator,
        prompt: adjPrompt,
      );
      accumulateUsage(adjOutcome);
      if (adjOutcome.cancelled || isCancelled()) {
        return 'cancelled';
      }
      recordTurn(
        personaId: assignment.adjudicator,
        stage: 'adjudication',
        role: DebateRole.adjudicator.wireValue,
        outcome: adjOutcome,
      );
      return 'debate_adjudicated';
    }

    // N >= 2
    final debaters = assignment.debaters;
    if (m <= 2) {
      final count = m < debaters.length ? m : debaters.length;
      for (var i = 0; i < count; i++) {
        if (isCancelled()) {
          return 'cancelled';
        }
        final speaker = debaters[i];
        final role = assignment.roleFor(speaker);
        final prompt = ConferencePrompts.buildDebateTurnPrompt(
          speakerPersonaId: speaker,
          role: role,
          phase: 'opening',
          participants: participants,
          recentTranscript: liveLines.join('\n'),
        );
        final outcome = await runTurn(personaId: speaker, prompt: prompt);
        accumulateUsage(outcome);
        if (outcome.cancelled || isCancelled()) {
          return 'cancelled';
        }
        recordTurn(
          personaId: speaker,
          stage: 'opening',
          role: role.wireValue,
          outcome: outcome,
        );
        if (outcome.text.isNotEmpty) {
          liveLines.add('@$speaker: ${outcome.text}');
        }
      }
      return 'max_bot_turns_reached';
    }

    // N >= 2 && M >= 3: reserve final turn for adjudicator.
    final debateBudget = m - 1;
    final scheduled = <({String personaId, DebateRole role, String phase})>[];
    for (final d in debaters) {
      if (scheduled.length >= debateBudget) {
        break;
      }
      scheduled.add((
        personaId: d,
        role: assignment.roleFor(d),
        phase: 'opening',
      ));
    }
    var idx = 0;
    while (scheduled.length < debateBudget && debaters.isNotEmpty) {
      final d = debaters[idx % debaters.length];
      scheduled.add((
        personaId: d,
        role: assignment.roleFor(d),
        phase: 'rebuttal',
      ));
      idx += 1;
    }

    for (final step in scheduled) {
      if (isCancelled()) {
        return 'cancelled';
      }
      final prompt = ConferencePrompts.buildDebateTurnPrompt(
        speakerPersonaId: step.personaId,
        role: step.role,
        phase: step.phase,
        participants: participants,
        recentTranscript: liveLines.join('\n'),
      );
      final outcome = await runTurn(personaId: step.personaId, prompt: prompt);
      accumulateUsage(outcome);
      if (outcome.cancelled || isCancelled()) {
        return 'cancelled';
      }
      recordTurn(
        personaId: step.personaId,
        stage: step.phase,
        role: step.role.wireValue,
        outcome: outcome,
      );
      if (outcome.text.isNotEmpty) {
        liveLines.add('@${step.personaId}: ${outcome.text}');
      }
    }

    if (isCancelled()) {
      return 'cancelled';
    }
    final isTwoParticipantSelfAdj = participants.length == 2 &&
        participants.any(
          (id) => id.toLowerCase() == assignment.adjudicator.toLowerCase(),
        );
    final adjPrompt = ConferencePrompts.buildDebateTurnPrompt(
      speakerPersonaId: assignment.adjudicator,
      role: DebateRole.adjudicator,
      phase: 'adjudication',
      participants: participants,
      recentTranscript: liveLines.join('\n'),
      isTwoParticipantSelfAdjudication: isTwoParticipantSelfAdj,
    );
    final adjOutcome = await runTurn(
      personaId: assignment.adjudicator,
      prompt: adjPrompt,
    );
    accumulateUsage(adjOutcome);
    if (adjOutcome.cancelled || isCancelled()) {
      return 'cancelled';
    }
    recordTurn(
      personaId: assignment.adjudicator,
      stage: 'adjudication',
      role: DebateRole.adjudicator.wireValue,
      outcome: adjOutcome,
    );
    return 'debate_adjudicated';
  }

  Future<({String stopReason, int passCount})> _runBrainstorm({
    required List<String> participants,
    required List<String> extractedMentions,
    required String representativePersonaId,
    required int maxBotTurns,
    required String topic,
    required Future<_ConveneTurnOutcome> Function({
      required String personaId,
      required String prompt,
    }) runTurn,
    required void Function(_ConveneTurnOutcome) accumulateUsage,
    required void Function({
      required String personaId,
      required String stage,
      required String role,
      required _ConveneTurnOutcome outcome,
    }) recordTurn,
    required bool Function() isCancelled,
    required int Function() getBotTurnsExecuted,
  }) async {
    final liveLines = <String>['Topic: $topic'];
    final mentionQueue = Queue<String>();
    if (extractedMentions.isNotEmpty) {
      for (final m in extractedMentions) {
        if (participants.any((p) => p.toLowerCase() == m.toLowerCase())) {
          mentionQueue.add(m);
        }
      }
    }
    if (mentionQueue.isEmpty) {
      mentionQueue.add(representativePersonaId);
    }

    String? lastSpeaker;
    var passCount = 0;

    while (getBotTurnsExecuted() < maxBotTurns) {
      if (isCancelled()) {
        return (stopReason: 'cancelled', passCount: passCount);
      }

      if (mentionQueue.isNotEmpty) {
        final speaker = mentionQueue.removeFirst();
        final prompt = ConferencePrompts.buildGroupMentionTurnPrompt(
          speakerPersonaId: speaker,
          participants: participants,
          recentTranscript: liveLines.join('\n'),
          addressedByMention: extractedMentions.isNotEmpty || lastSpeaker != null,
        );
        final outcome = await runTurn(personaId: speaker, prompt: prompt);
        accumulateUsage(outcome);
        if (outcome.cancelled || isCancelled()) {
          return (stopReason: 'cancelled', passCount: passCount);
        }
        recordTurn(
          personaId: speaker,
          stage: 'mention',
          role: 'participant',
          outcome: outcome,
        );
        lastSpeaker = speaker;
        if (outcome.text.isNotEmpty) {
          liveLines.add('@$speaker: ${outcome.text}');
          final nextMentions = GroupChatOrchestrator.extractValidMentions(
            text: outcome.text,
            participants: participants,
            excludePersonaId: speaker,
          );
          for (final target in nextMentions) {
            mentionQueue.add(target);
          }
        }
        continue;
      }

      if (participants.length <= 1) {
        return (
          stopReason: 'single_participant_completed',
          passCount: passCount,
        );
      }

      final rotated = GroupChatOrchestrator.rotateParticipantsAfter(
        participants,
        lastSpeaker,
      );
      var anySpoke = false;
      for (final candidate in rotated) {
        if (isCancelled()) {
          return (stopReason: 'cancelled', passCount: passCount);
        }
        final prompt = ConferencePrompts.buildGroupRoundRobinIntentPrompt(
          liveLines.join('\n'),
          candidatePersonaId: candidate,
          participants: participants,
        );
        final outcome = await runTurn(personaId: candidate, prompt: prompt);
        accumulateUsage(outcome);
        if (outcome.cancelled || isCancelled()) {
          return (stopReason: 'cancelled', passCount: passCount);
        }
        if (_isPassReply(outcome.text)) {
          passCount += 1;
          continue;
        }
        recordTurn(
          personaId: candidate,
          stage: 'round_robin',
          role: 'participant',
          outcome: outcome,
        );
        lastSpeaker = candidate;
        anySpoke = true;
        if (outcome.text.isNotEmpty) {
          liveLines.add('@$candidate: ${outcome.text}');
          final nextMentions = GroupChatOrchestrator.extractValidMentions(
            text: outcome.text,
            participants: participants,
            excludePersonaId: candidate,
          );
          for (final target in nextMentions) {
            mentionQueue.add(target);
          }
        }
        break;
      }

      if (!anySpoke) {
        return (stopReason: 'converged_all_pass', passCount: passCount);
      }
    }

    return (stopReason: 'max_bot_turns_reached', passCount: passCount);
  }

  static bool _isPassReply(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      return false;
    }
    return trimmed.toUpperCase() == '[PASS]';
  }

  /// Idempotently cancels all active `conference_convene` runs.
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    for (final run in _activeRuns.values) {
      run.cancelSource.cancel('ConferenceConveneRunner.dispose');
    }
  }
}
