import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;

import 'conference_protocol.dart';
import 'group_chat_models.dart';
import 'prompts/conference_prompts.dart';

class _ActiveGroupRound {
  _ActiveGroupRound({
    required this.cancelSource,
    required this.completion,
  });

  final CancellationTokenSource cancelSource;
  final Completer<void> completion;
  String? currentSessionId;
  final Set<String> activeParticipantIdsLower = <String>{};
}

enum _ParticipantTurnMode { mention, roundRobinIntent }

enum _ParticipantTurnOutcome { spoke, passed, skipped, halt }

class _StructuredTurnResult {
  const _StructuredTurnResult({
    required this.outcome,
    this.replyText,
    this.displayName,
    this.visionError,
    this.failedModel,
  });

  final _ParticipantTurnOutcome outcome;
  final String? replyText;
  final String? displayName;
  final SyscallError? visionError;
  final String? failedModel;
}

class _GroupRoundContext {
  _GroupRoundContext({
    required this.protocol,
    required this.normHome,
    required this.normCwd,
    required this.maxBotTurns,
    required this.participants,
    required this.userMentions,
    required this.store,
    required this.blobStore,
    required this.round,
    required this.transcript,
    required this.appendedEntries,
    required this.mentionQueue,
    this.modelOverride,
    this.reasoningEffortOverride,
    required this.hasReasoningEffortOverride,
    this.customizeConfig,
  });

  final ConferenceProtocol protocol;
  final String normHome;
  final String normCwd;
  final int maxBotTurns;
  final List<String> participants;
  final List<String> userMentions;
  final ChatTimelineStore store;
  final MediaBlobStore blobStore;
  final _ActiveGroupRound round;
  final List<ChatTimelineEntry> transcript;
  final List<ChatTimelineEntry> appendedEntries;
  final Queue<String> mentionQueue;
  final String? modelOverride;
  final String? reasoningEffortOverride;
  final bool hasReasoningEffortOverride;
  final KernelBootstrapConfig? Function(KernelBootstrapConfig baseConfig)?
      customizeConfig;

  final Map<String, int> lastSeenIndexByPersona = <String, int>{};
  // Separated from `lastSeenIndexByPersona` so `[PASS]` rollbacks and
  // `VISION_NOT_SUPPORTED` skips never mark unread images as committed ([D-1713], RV-002).
  final Map<String, int> lastCommittedImageIndexByPersona = <String, int>{};
  final Set<String> triedSpeakersInRound = <String>{};

  int botTurnCount = 0;
  int passCount = 0;
  String? lastSpeaker;
  bool enqueuedFallbackParticipants = false;
  String? stopReason;
  SyscallError? fatalError;
  String? fatalPersonaId;
  String? fatalModelId;
}

/// Multi-persona conference orchestrator supporting 3 discussion protocols:
/// - `brainstorm`: legacy `U-01` hybrid `@mention` chaining + round-robin `[PASS]` ([D-2705])
/// - `delphi`: Stage 1 anti-anchoring independent evaluations -> Stage 2 synthesis ([D-2706])
/// - `debate`: deterministic Proponent / Opponent / Adjudicator debate ([D-2707])
class GroupChatOrchestrator {
  GroupChatOrchestrator({
    required this.sessionManager,
    SecretRedactor? redactor,
    DateTime Function()? clock,
    this.onEvent,
    this.extraGroupChatActionHints = const <String>[],
    this.decisionPortProvider,
    this.roundRobinIntentThreshold = defaultRoundRobinIntentThreshold,
    this.decisionGateTimeout = defaultDecisionGateTimeout,
  })  : _redactor = redactor ?? SecretRedactor(),
        _clock = clock ?? DateTime.now;

  static const String groupStreamContextId =
      ChatTimelineStore.groupStreamContextId;
  static const int defaultMaxBotTurns = 6;
  static const int minMaxBotTurns = 1;
  static const int maxAllowedBotTurns = 30;
  static const double defaultRoundRobinIntentThreshold = 0.35;
  static const Duration defaultDecisionGateTimeout = Duration(seconds: 4);
  static const int _maxGatePersonaSummaryChars = 1200;
  static const int _maxGateTranscriptChars = 6000;

  static final RegExp _mentionPattern = RegExp(
    r'(?:^|[^\w/@])@([a-zA-Z0-9][a-zA-Z0-9_-]{0,63})',
  );

  final ActorSessionManager sessionManager;
  final SecretRedactor _redactor;
  final DateTime Function() _clock;

  /// Optional synchronous listener for `_fm_agent_os/chat_event` notifications.
  void Function(GroupChatEvent event)? onEvent;

  /// Optional test-injected action hints; when empty, falls back to
  /// `session.bootstrap.extraGroupChatActionHints` ([D-2705]).
  final List<String> extraGroupChatActionHints;

  /// Optional decoupled internal Decision evaluation port provider ([D-3012], [D-3013]).
  /// Evaluated lazily per round-robin intent check so mount order does not matter.
  final RuntimeDecisionEvaluationPort? Function()? decisionPortProvider;

  /// Probability threshold below which `brainstorm` round-robin intent checks
  /// return a lightweight `[PASS]` without invoking the generative LLM ([D-3013]).
  final double roundRobinIntentThreshold;

  /// Timeout applied to each internal Decision intent gate call ([D-3013]).
  final Duration decisionGateTimeout;

  final StreamController<GroupChatEvent> _eventController =
      StreamController<GroupChatEvent>.broadcast();
  final WorkspaceScopedRegistry<_ActiveGroupRound> _activeRoundsByHome =
      WorkspaceScopedRegistry<_ActiveGroupRound>();
  int _entrySeq = 0;
  bool _disposed = false;

  /// Broadcast stream of group chat timeline and speaking-state events.
  Stream<GroupChatEvent> get events => _eventController.stream;

  /// Number of currently active human-facing `chat:group` discussion rounds.
  int get activeDiscussionCount => _activeRoundsByHome.values.length;

  /// Returns `true` when a group discussion round is currently running for [agentHomeDir].
  bool isDiscussionActive(String agentHomeDir) {
    final trimmed = agentHomeDir.trim();
    if (trimmed.isEmpty) {
      return false;
    }
    return _activeRoundsByHome.containsKey(_homeKey(trimmed));
  }

  /// Returns `true` if [personaId] is participating in an active `chat:group`
  /// discussion round for [agentHomeDir] (case-insensitive; used by `PersonaUsageGuard`).
  bool isPersonaParticipating(String agentHomeDir, String personaId) {
    final trimmedHome = agentHomeDir.trim();
    final trimmedPersona = personaId.trim().toLowerCase();
    if (trimmedHome.isEmpty || trimmedPersona.isEmpty) {
      return false;
    }
    final active = _activeRoundsByHome.getExisting(_homeKey(trimmedHome));
    if (active == null) {
      return false;
    }
    return active.activeParticipantIdsLower.contains(trimmedPersona);
  }

  /// Cancels any active group discussion round for [agentHomeDir].
  bool cancelActiveDiscussion(
    String agentHomeDir, {
    String reason = 'group_chat_cancelled',
  }) {
    final trimmed = agentHomeDir.trim();
    if (trimmed.isEmpty) {
      return false;
    }
    final active = _activeRoundsByHome.getExisting(_homeKey(trimmed));
    if (active == null) {
      return false;
    }
    active.cancelSource.cancel(reason);
    final sid = active.currentSessionId;
    if (sid != null) {
      sessionManager.cancelPrompt(sid, reason);
    }
    return true;
  }

  /// Extracts unique valid `@<personaId>` mentions from [text] in order of appearance,
  /// optionally excluding [excludePersonaId] ([D-1407]).
  static List<String> extractValidMentions({
    required String text,
    required List<String> participants,
    String? excludePersonaId,
  }) {
    final canonicalByLower = <String, String>{
      for (final id in participants) id.toLowerCase(): id,
    };
    final excludeLower = excludePersonaId?.toLowerCase();
    final seen = <String>{};
    final mentions = <String>[];

    for (final match in _mentionPattern.allMatches(text)) {
      final rawId = match.group(1);
      if (rawId == null || rawId.isEmpty) {
        continue;
      }
      final lower = rawId.toLowerCase();
      if (excludeLower != null && lower == excludeLower) {
        continue;
      }
      final canonical = canonicalByLower[lower];
      if (canonical != null && seen.add(canonical.toLowerCase())) {
        mentions.add(canonical);
      }
    }
    return mentions;
  }

  /// Computes the deterministic round-robin participant order starting immediately
  /// after [lastSpeaker] (excluding [lastSpeaker] itself) ([D-1407]).
  static List<String> rotateParticipantsAfter(
    List<String> participants,
    String? lastSpeaker,
  ) {
    if (participants.length <= 1) {
      return const <String>[];
    }
    if (lastSpeaker == null) {
      return List<String>.unmodifiable(participants);
    }
    final idx = participants.indexWhere(
      (id) => id.toLowerCase() == lastSpeaker.toLowerCase(),
    );
    if (idx < 0) {
      return List<String>.unmodifiable(participants);
    }
    final rotated = <String>[];
    for (var offset = 1; offset < participants.length; offset++) {
      rotated.add(participants[(idx + offset) % participants.length]);
    }
    return List<String>.unmodifiable(rotated);
  }

  /// Runs a full multi-persona group discussion round triggered by [userText]
  /// and/or [rawImages] using [protocol] (default: [ConferenceProtocol.brainstorm]).
  Future<SyscallResult<GroupChatResult>> sendGroupMessage({
    required String cwd,
    required String? agentHomeDir,
    required String userText,
    Object? protocol,
    List<Map<String, dynamic>> rawImages = const <Map<String, dynamic>>[],
    MediaBlobStore? mediaBlobStore,
    int maxBotTurns = defaultMaxBotTurns,
    String? defaultResponderPersonaId,
    bool interrupt = false,
    String? modelOverride,
    String? reasoningEffortOverride,
    bool hasReasoningEffortOverride = false,
    CancellationToken? externalCancelToken,
    KernelBootstrapConfig? Function(KernelBootstrapConfig baseConfig)?
        customizeConfig,
  }) async {
    // 1. Strict zero-side-effect pre-validation ([D-1407], [D-1713], [D-2706]).
    //    Protocol validation MUST run before interrupt cancellation, image ingest,
    //    timeline append, event emission, or session open.
    if (agentHomeDir == null || agentHomeDir.trim().isEmpty) {
      return const SyscallResult<GroupChatResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'GROUP_CHAT_REQUIRES_BOT_HOME',
          message: 'Group chat requires Bot Mode (--bot-home).',
          recoverable: true,
        ),
      );
    }
    final protocolCheck = ConferenceProtocol.parseOptional(
      protocol,
      defaultProtocol: ConferenceProtocol.brainstorm,
    );
    if (!protocolCheck.ok) {
      return SyscallResult<GroupChatResult>.failure(protocolCheck.error!);
    }
    final resolvedProtocol = protocolCheck.value!;

    if (maxBotTurns < minMaxBotTurns || maxBotTurns > maxAllowedBotTurns) {
      return SyscallResult<GroupChatResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_MAX_BOT_TURNS',
          message:
              'maxBotTurns ($maxBotTurns) must be between $minMaxBotTurns and $maxAllowedBotTurns.',
          recoverable: true,
        ),
      );
    }
    final cleanUserText = userText.trim();
    if (cleanUserText.isEmpty && rawImages.isEmpty) {
      return const SyscallResult<GroupChatResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'EMPTY_MESSAGE',
          message: 'Group chat message text or images must be non-empty.',
          recoverable: true,
        ),
      );
    }

    final normHome = p.normalize(p.absolute(agentHomeDir.trim()));
    final normCwd = p.normalize(p.absolute(cwd.trim()));
    final homeKey = _homeKey(normHome);

    final existingRound = _activeRoundsByHome.getExisting(homeKey);
    if (existingRound != null) {
      if (!interrupt) {
        return SyscallResult<GroupChatResult>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'GROUP_CHAT_ALREADY_ACTIVE',
            message:
                'A group discussion is already active for "$normHome". Cancel it or pass interrupt: true.',
            recoverable: true,
          ),
        );
      }
      cancelActiveDiscussion(normHome, reason: 'interrupted_by_new_message');
      await existingRound.completion.future;
    }

    // 2. Fail-Closed zero-side-effect image validation, EXIF stripping, and atomic
    //    `chat:group` blob persistence BEFORE timeline append, active-round registration,
    //    event emission, or persona session launch ([D-1713] §4.1).
    final effectiveBlobStore =
        mediaBlobStore ?? FileMediaBlobStore(stateRootDir: normHome);
    var ingestedImages = const <ImageAttachmentRef>[];
    if (rawImages.isNotEmpty) {
      final ingestor = InlineImageIngestor(
        blobStore: effectiveBlobStore,
        redactor: _redactor,
      );
      final ingestRes = await ingestor.ingestBatch(
        contextId: groupStreamContextId,
        inputs: rawImages
            .map(InlineImageInput.fromRawBlock)
            .toList(growable: false),
      );
      if (!ingestRes.ok) {
        return SyscallResult<GroupChatResult>.failure(ingestRes.error!);
      }
      ingestedImages = ingestRes.value!;
    }

    final cancelSource = CancellationTokenSource();
    if (externalCancelToken != null) {
      if (externalCancelToken.isCancelled) {
        cancelSource.cancel(externalCancelToken.reason ?? 'cancelled');
      } else {
        unawaited(
          externalCancelToken.onCancel.then((_) {
            cancelSource.cancel(externalCancelToken.reason ?? 'cancelled');
          }),
        );
      }
    }
    final round = _ActiveGroupRound(
      cancelSource: cancelSource,
      completion: Completer<void>(),
    );
    _activeRoundsByHome.getOrCreate(homeKey, () => round);

    final store = ChatTimelineStore(
      stateRootDir: normHome,
      redactor: _redactor,
    );
    final appendedEntries = <ChatTimelineEntry>[];
    _GroupRoundContext? ctx;

    try {
      final allPersonas = listPersonaIdsInBotHome(normHome);
      final priorEntries =
          await store.loadRecent(groupStreamContextId, limit: 30);

      // Persist & broadcast the user's message (with image metadata refs when attached).
      final timelineUserText = cleanUserText.isEmpty
          ? '[Attached ${ingestedImages.length} image(s)]'
          : cleanUserText;
      final userEntry = await store.append(
        ChatTimelineEntry(
          entryId: _nextEntryId('grp_user'),
          streamContextId: groupStreamContextId,
          kind: ChatTimelineEntryKind.userMessage,
          timestampUtc: _clock().toUtc().toIso8601String(),
          personaId: 'human',
          displayName: 'User',
          text: timelineUserText,
          cwd: normCwd,
          metadata: ingestedImages.isEmpty
              ? const <String, dynamic>{}
              : <String, dynamic>{
                  'images': ingestedImages
                      .map((e) => e.toJson())
                      .toList(growable: false),
                },
        ),
      );
      appendedEntries.add(userEntry);
      _emit(
        GroupChatEvent(
          eventKind: 'message_appended',
          agentHomeDir: normHome,
          protocol: resolvedProtocol.wireValue,
          entry: userEntry,
          personaId: 'human',
          botTurnCount: 0,
          maxBotTurns: maxBotTurns,
          timestampUtc: userEntry.timestampUtc,
        ),
      );

      final userMentions = extractValidMentions(
        text: cleanUserText,
        participants: allPersonas,
      );

      final participants = resolvedProtocol == ConferenceProtocol.brainstorm
          ? allPersonas
          : resolveConferenceParticipants(
              allPersonas: allPersonas,
              extractedMentions: userMentions,
            );
      final representative = resolveRepresentativePersonaId(
        allPersonas: allPersonas,
        participants: participants,
        defaultResponderPersonaId: defaultResponderPersonaId,
      );

      for (final pId in participants) {
        round.activeParticipantIdsLower.add(pId.toLowerCase());
      }
      round.activeParticipantIdsLower.add(representative.toLowerCase());

      final mentionQueue = Queue<String>();
      if (resolvedProtocol == ConferenceProtocol.brainstorm) {
        if (userMentions.isNotEmpty) {
          mentionQueue.addAll(userMentions);
        } else {
          var initialSpeaker = 'default';
          if (defaultResponderPersonaId != null &&
              defaultResponderPersonaId.trim().isNotEmpty) {
            final match = allPersonas.where(
              (id) =>
                  id.toLowerCase() ==
                  defaultResponderPersonaId.trim().toLowerCase(),
            );
            if (match.isNotEmpty) {
              initialSpeaker = match.first;
            }
          }
          mentionQueue.add(initialSpeaker);
        }
      }

      final roundCtx = _GroupRoundContext(
        protocol: resolvedProtocol,
        normHome: normHome,
        normCwd: normCwd,
        maxBotTurns: maxBotTurns,
        participants: participants,
        userMentions: userMentions,
        store: store,
        blobStore: effectiveBlobStore,
        round: round,
        transcript: <ChatTimelineEntry>[...priorEntries, userEntry],
        appendedEntries: appendedEntries,
        mentionQueue: mentionQueue,
        modelOverride: modelOverride,
        reasoningEffortOverride: reasoningEffortOverride,
        hasReasoningEffortOverride: hasReasoningEffortOverride,
        customizeConfig: customizeConfig,
      );
      ctx = roundCtx;

      switch (resolvedProtocol) {
        case ConferenceProtocol.brainstorm:
          await _runBrainstormLoop(roundCtx);
        case ConferenceProtocol.delphi:
          await _runDelphiProtocol(
            roundCtx,
            representativePersonaId: representative,
          );
        case ConferenceProtocol.debate:
          await _runDebateProtocol(
            roundCtx,
            representativePersonaId: representative,
          );
      }

      // Resolve terminal stop reason & persist system_notice when halted abnormally or by limit.
      if (roundCtx.stopReason == null) {
        if (cancelSource.token.isCancelled) {
          roundCtx.stopReason = 'cancelled';
        } else if (roundCtx.botTurnCount >= maxBotTurns) {
          roundCtx.stopReason = 'max_bot_turns_reached';
        } else {
          roundCtx.stopReason = switch (resolvedProtocol) {
            ConferenceProtocol.brainstorm => 'converged_all_pass',
            ConferenceProtocol.delphi => 'delphi_synthesized',
            ConferenceProtocol.debate => 'debate_adjudicated',
          };
        }
      }

      final terminalStopReason = roundCtx.stopReason!;
      if (terminalStopReason == 'max_bot_turns_reached' ||
          terminalStopReason == 'cancelled' ||
          terminalStopReason == 'error') {
        final noticeText = switch (terminalStopReason) {
          'max_bot_turns_reached' =>
            '発言上限 $maxBotTurns 回に到達したため議論を一時停止しました。',
          'cancelled' => 'グループ議論はユーザーにより停止されました。',
          _ =>
            'グループ議論中にエラーが発生したため安全停止しました: ${roundCtx.fatalError?.message ?? 'unknown error'}',
        };
        final noticeEntry = await store.append(
          ChatTimelineEntry(
            entryId: _nextEntryId('grp_sys'),
            streamContextId: groupStreamContextId,
            kind: ChatTimelineEntryKind.systemNotice,
            timestampUtc: _clock().toUtc().toIso8601String(),
            text: noticeText,
            cwd: normCwd,
            metadata: <String, dynamic>{
              'protocol': resolvedProtocol.wireValue,
              'stopReason': terminalStopReason,
              'botTurnCount': roundCtx.botTurnCount,
              'maxBotTurns': maxBotTurns,
              'errorReason': ?roundCtx.fatalError?.reason,
              'personaId': ?roundCtx.fatalPersonaId,
              'model': ?roundCtx.fatalModelId,
            },
          ),
        );
        appendedEntries.add(noticeEntry);
        _emit(
          GroupChatEvent(
            eventKind: 'system_notice',
            agentHomeDir: normHome,
            protocol: resolvedProtocol.wireValue,
            entry: noticeEntry,
            botTurnCount: roundCtx.botTurnCount,
            maxBotTurns: maxBotTurns,
            stopReason: terminalStopReason,
            timestampUtc: noticeEntry.timestampUtc,
          ),
        );
      }

      return SyscallResult<GroupChatResult>.success(
        GroupChatResult(
          protocol: resolvedProtocol,
          stopReason: terminalStopReason,
          botTurnCount: roundCtx.botTurnCount,
          maxBotTurns: maxBotTurns,
          passCount: roundCtx.passCount,
          appendedEntries: appendedEntries,
          error: roundCtx.fatalError,
        ),
      );
    } finally {
      round.currentSessionId = null;
      _emitSpeakingState(
        agentHomeDir: normHome,
        protocol: resolvedProtocol.wireValue,
        personaId: null,
        activity: 'idle',
        botTurnCount: ctx?.botTurnCount ?? 0,
        maxBotTurns: maxBotTurns,
        stopReason: ctx?.stopReason,
      );
      if (identical(_activeRoundsByHome.getExisting(homeKey), round)) {
        _activeRoundsByHome.remove(homeKey);
      }
      if (!round.completion.isCompleted) {
        round.completion.complete();
      }
    }
  }

  /// Legacy `U-01` brainstorm protocol loop ([D-1407], [D-2705]).
  Future<void> _runBrainstormLoop(_GroupRoundContext roundCtx) async {
    final cancelToken = roundCtx.round.cancelSource.token;
    while (!cancelToken.isCancelled &&
        roundCtx.botTurnCount < roundCtx.maxBotTurns) {
      if (roundCtx.mentionQueue.isNotEmpty) {
        final speaker = roundCtx.mentionQueue.removeFirst();
        roundCtx.triedSpeakersInRound.add(speaker.toLowerCase());
        final wasExplicitlyMentioned =
            roundCtx.lastSpeaker != null || roundCtx.userMentions.isNotEmpty;

        final outcome = await _executeBrainstormParticipantTurn(
          mode: _ParticipantTurnMode.mention,
          speakerPersonaId: speaker,
          addressedByMention: wasExplicitlyMentioned,
          ctx: roundCtx,
        );
        if (outcome == _ParticipantTurnOutcome.halt) {
          break;
        }
        if (outcome == _ParticipantTurnOutcome.spoke &&
            roundCtx.participants.length <= 1) {
          roundCtx.stopReason = 'single_participant_completed';
          break;
        }
      } else {
        // Mention chain paused -> round-robin intent checks.
        final rrOrder = rotateParticipantsAfter(
          roundCtx.participants,
          roundCtx.lastSpeaker,
        );
        if (rrOrder.isEmpty) {
          roundCtx.stopReason = 'single_participant_completed';
          break;
        }

        var someoneSpokeInRound = false;
        for (final candidate in rrOrder) {
          if (cancelToken.isCancelled ||
              roundCtx.botTurnCount >= roundCtx.maxBotTurns) {
            break;
          }
          final outcome = await _executeBrainstormParticipantTurn(
            mode: _ParticipantTurnMode.roundRobinIntent,
            speakerPersonaId: candidate,
            addressedByMention: false,
            ctx: roundCtx,
          );
          if (outcome == _ParticipantTurnOutcome.halt) {
            break;
          }
          if (outcome == _ParticipantTurnOutcome.spoke) {
            someoneSpokeInRound = true;
            break;
          }
        }

        if (roundCtx.stopReason != null) {
          break;
        }
        if (!someoneSpokeInRound &&
            !cancelToken.isCancelled &&
            roundCtx.botTurnCount < roundCtx.maxBotTurns) {
          roundCtx.stopReason = 'converged_all_pass';
          break;
        }
      }
    }
  }

  /// Delphi protocol: Stage 1 anti-anchoring independent evaluations using an
  /// immutable `preRoundTranscript` snapshot (while appending each answer to
  /// `chat:group` in real time) -> Stage 2 representative synthesis ([D-2706]).
  Future<void> _runDelphiProtocol(
    _GroupRoundContext ctx, {
    required String representativePersonaId,
  }) async {
    final cancelToken = ctx.round.cancelSource.token;
    final preRoundTranscript =
        List<ChatTimelineEntry>.unmodifiable(ctx.transcript);
    final n = ctx.participants.length;
    final m = ctx.maxBotTurns;

    // Boundary: single participant who is also the representative -> 1 solo turn.
    if (n == 1 &&
        representativePersonaId.toLowerCase() ==
            ctx.participants.first.toLowerCase()) {
      final speaker = ctx.participants.first;
      final res = await _executeStructuredTurn(
        ctx: ctx,
        speakerPersonaId: speaker,
        transcriptForInput: preRoundTranscript,
        promptBuilder: (session, recentText) =>
            ConferencePrompts.buildDelphiStage1Prompt(
          speakerPersonaId: speaker,
          participants: ctx.participants,
          preRoundTranscript: recentText,
          singleParticipantSolo: true,
          extraGroupChatActionHints: _resolveActionHints(session),
        ),
        allowVisionSkip: false,
        advanceLastSeenTo: preRoundTranscript.length,
        metadata: const <String, dynamic>{
          'protocol': 'delphi',
          'stage': 'solo',
        },
      );
      if (res.outcome == _ParticipantTurnOutcome.spoke) {
        ctx.stopReason = 'single_participant_completed';
      }
      return;
    }

    final shouldRunStage2 = (m >= n + 1) || (m >= 3 && m <= n);
    final stage1TurnCap = shouldRunStage2 ? (m - 1) : m;
    final stage1Opinions = <DelphiStage1Opinion>[];
    SyscallError? lastVisionError;
    String? lastVisionPersonaId;
    String? lastVisionModelId;

    // Stage 1: strictly independent evaluations using `preRoundTranscript` ONLY.
    for (var i = 0; i < ctx.participants.length; i++) {
      if (cancelToken.isCancelled || ctx.botTurnCount >= stage1TurnCap) {
        break;
      }
      final panelist = ctx.participants[i];
      final hasRemainingCandidates =
          (i + 1 < ctx.participants.length) || stage1Opinions.isNotEmpty;
      final res = await _executeStructuredTurn(
        ctx: ctx,
        speakerPersonaId: panelist,
        transcriptForInput: preRoundTranscript,
        promptBuilder: (session, recentText) =>
            ConferencePrompts.buildDelphiStage1Prompt(
          speakerPersonaId: panelist,
          participants: ctx.participants,
          preRoundTranscript: recentText,
          extraGroupChatActionHints: _resolveActionHints(session),
        ),
        allowVisionSkip: hasRemainingCandidates,
        advanceLastSeenTo: preRoundTranscript.length,
        metadata: const <String, dynamic>{
          'protocol': 'delphi',
          'stage': 'stage1',
        },
      );
      if (res.outcome == _ParticipantTurnOutcome.halt) {
        return;
      }
      if (res.outcome == _ParticipantTurnOutcome.skipped) {
        lastVisionError = res.visionError;
        lastVisionPersonaId = panelist;
        lastVisionModelId = res.failedModel;
        continue;
      }
      if (res.outcome == _ParticipantTurnOutcome.spoke) {
        stage1Opinions.add(
          DelphiStage1Opinion(
            personaId: panelist,
            displayName: res.displayName ?? panelist,
            text: res.replyText ?? '',
          ),
        );
      }
    }

    if (cancelToken.isCancelled) {
      ctx.stopReason = 'cancelled';
      return;
    }

    if (stage1Opinions.isEmpty) {
      ctx.fatalError = lastVisionError ??
          const SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'DELPHI_NO_VALID_OPINIONS',
            message: 'No panelist produced a valid Stage 1 evaluation.',
          );
      ctx.fatalPersonaId = lastVisionPersonaId;
      ctx.fatalModelId = lastVisionModelId;
      ctx.stopReason = 'error';
      return;
    }

    if (!shouldRunStage2) {
      ctx.stopReason = 'max_bot_turns_reached';
      return;
    }

    // Stage 2: Representative synthesis of all independent Stage 1 evaluations.
    final preRoundText = _formatTranscript(
      preRoundTranscript.sublist(
        preRoundTranscript.length > 10 ? preRoundTranscript.length - 10 : 0,
      ),
    );
    var synthPersona = representativePersonaId;
    var synthRes = await _executeStructuredTurn(
      ctx: ctx,
      speakerPersonaId: synthPersona,
      transcriptForInput: preRoundTranscript,
      promptBuilder: (session, _) =>
          ConferencePrompts.buildDelphiStage2SynthesisPrompt(
        synthesizerPersonaId: synthPersona,
        preRoundTranscript: preRoundText,
        stage1Opinions: stage1Opinions,
        extraGroupChatActionHints: _resolveActionHints(session),
      ),
      allowVisionSkip: true,
      advanceLastSeenTo: null, // Advance to live transcript length after write.
      metadata: const <String, dynamic>{
        'protocol': 'delphi',
        'stage': 'stage2_synthesis',
      },
    );

    if (synthRes.outcome == _ParticipantTurnOutcome.halt) {
      return;
    }

    if (synthRes.outcome == _ParticipantTurnOutcome.skipped) {
      // Representative failed with VISION_NOT_SUPPORTED.
      if (stage1Opinions.length == 1) {
        ctx.stopReason = 'single_participant_completed';
        return;
      }
      synthPersona = stage1Opinions.first.personaId;
      synthRes = await _executeStructuredTurn(
        ctx: ctx,
        speakerPersonaId: synthPersona,
        transcriptForInput: preRoundTranscript,
        promptBuilder: (session, _) =>
            ConferencePrompts.buildDelphiStage2SynthesisPrompt(
          synthesizerPersonaId: synthPersona,
          preRoundTranscript: preRoundText,
          stage1Opinions: stage1Opinions,
          extraGroupChatActionHints: _resolveActionHints(session),
        ),
        allowVisionSkip: false,
        advanceLastSeenTo: null,
        metadata: const <String, dynamic>{
          'protocol': 'delphi',
          'stage': 'stage2_synthesis',
        },
      );
      if (synthRes.outcome == _ParticipantTurnOutcome.halt) {
        return;
      }
    }

    if (synthRes.outcome == _ParticipantTurnOutcome.spoke) {
      ctx.stopReason = 'delphi_synthesized';
    }
  }

  /// Debate protocol: deterministic Proponent / Opponent / Adjudicator role
  /// assignment with Opening -> Rebuttal -> Adjudication phases ([D-2707]).
  Future<void> _runDebateProtocol(
    _GroupRoundContext ctx, {
    required String representativePersonaId,
  }) async {
    final cancelToken = ctx.round.cancelSource.token;
    final assignment = DebateRoleAssignment.resolve(
      participants: ctx.participants,
      representativePersonaId: representativePersonaId,
    );
    final n = ctx.participants.length;
    final m = ctx.maxBotTurns;

    // 1 participant (soloBalanced): 1 turn complete.
    if (assignment.isSolo) {
      final p0 = ctx.participants.first;
      final res = await _executeStructuredTurn(
        ctx: ctx,
        speakerPersonaId: p0,
        transcriptForInput: ctx.transcript,
        promptBuilder: (session, recentText) =>
            ConferencePrompts.buildDebateTurnPrompt(
          speakerPersonaId: p0,
          role: DebateRole.soloBalanced,
          phase: 'solo',
          participants: ctx.participants,
          recentTranscript: recentText,
          extraGroupChatActionHints: _resolveActionHints(session),
        ),
        allowVisionSkip: false,
        advanceLastSeenTo: null,
        metadata: const <String, dynamic>{
          'protocol': 'debate',
          'role': 'solo_balanced',
          'phase': 'solo',
        },
      );
      if (res.outcome == _ParticipantTurnOutcome.spoke) {
        ctx.stopReason = 'single_participant_completed';
      }
      return;
    }

    // 1 participant with a distinct external representative.
    if (n == 1) {
      final p0 = ctx.participants.first;
      final openingRes = await _executeStructuredTurn(
        ctx: ctx,
        speakerPersonaId: p0,
        transcriptForInput: ctx.transcript,
        promptBuilder: (session, recentText) =>
            ConferencePrompts.buildDebateTurnPrompt(
          speakerPersonaId: p0,
          role: DebateRole.soloBalanced,
          phase: 'opening',
          participants: ctx.participants,
          recentTranscript: recentText,
          extraGroupChatActionHints: _resolveActionHints(session),
        ),
        allowVisionSkip: false,
        advanceLastSeenTo: null,
        metadata: const <String, dynamic>{
          'protocol': 'debate',
          'role': 'solo_balanced',
          'phase': 'opening',
        },
      );
      if (openingRes.outcome == _ParticipantTurnOutcome.halt) {
        return;
      }
      if (m < 2) {
        ctx.stopReason = 'max_bot_turns_reached';
        return;
      }
      if (cancelToken.isCancelled) {
        ctx.stopReason = 'cancelled';
        return;
      }
      final adjRes = await _executeStructuredTurn(
        ctx: ctx,
        speakerPersonaId: assignment.adjudicator,
        transcriptForInput: ctx.transcript,
        promptBuilder: (session, recentText) =>
            ConferencePrompts.buildDebateTurnPrompt(
          speakerPersonaId: assignment.adjudicator,
          role: DebateRole.adjudicator,
          phase: 'adjudication',
          participants: ctx.participants,
          recentTranscript: recentText,
          extraGroupChatActionHints: _resolveActionHints(session),
        ),
        allowVisionSkip: false,
        advanceLastSeenTo: null,
        metadata: const <String, dynamic>{
          'protocol': 'debate',
          'role': 'adjudicator',
          'phase': 'adjudication',
        },
      );
      if (adjRes.outcome == _ParticipantTurnOutcome.spoke) {
        ctx.stopReason = 'debate_adjudicated';
      }
      return;
    }

    // 2+ participants.
    final shouldRunAdjudication = m >= 3;
    final debateBudget = shouldRunAdjudication ? (m - 1) : m;

    final schedule = <({String personaId, DebateRole role, String phase})>[];
    for (final debater in assignment.debaters) {
      schedule.add((
        personaId: debater,
        role: assignment.roleFor(debater),
        phase: 'opening',
      ));
    }
    if (debateBudget > assignment.debaters.length) {
      final rebuttalSlots = debateBudget - assignment.debaters.length;
      final rebuttalCount = rebuttalSlots < assignment.debaters.length
          ? rebuttalSlots
          : assignment.debaters.length;
      for (var i = 0; i < rebuttalCount; i++) {
        final debater = assignment.debaters[i];
        schedule.add((
          personaId: debater,
          role: assignment.roleFor(debater),
          phase: 'rebuttal',
        ));
      }
    }

    final succeededDebaters = <String>[];
    SyscallError? lastVisionError;
    String? lastVisionPersonaId;
    String? lastVisionModelId;

    for (var i = 0; i < schedule.length; i++) {
      if (cancelToken.isCancelled || ctx.botTurnCount >= debateBudget) {
        break;
      }
      final step = schedule[i];
      final hasMoreSteps =
          (i + 1 < schedule.length) || succeededDebaters.isNotEmpty;
      final res = await _executeStructuredTurn(
        ctx: ctx,
        speakerPersonaId: step.personaId,
        transcriptForInput: ctx.transcript,
        promptBuilder: (session, recentText) =>
            ConferencePrompts.buildDebateTurnPrompt(
          speakerPersonaId: step.personaId,
          role: step.role,
          phase: step.phase,
          participants: ctx.participants,
          recentTranscript: recentText,
          extraGroupChatActionHints: _resolveActionHints(session),
        ),
        allowVisionSkip: hasMoreSteps,
        advanceLastSeenTo: null,
        metadata: <String, dynamic>{
          'protocol': 'debate',
          'role': step.role.wireValue,
          'phase': step.phase,
        },
      );
      if (res.outcome == _ParticipantTurnOutcome.halt) {
        return;
      }
      if (res.outcome == _ParticipantTurnOutcome.skipped) {
        lastVisionError = res.visionError;
        lastVisionPersonaId = step.personaId;
        lastVisionModelId = res.failedModel;
        continue;
      }
      if (res.outcome == _ParticipantTurnOutcome.spoke) {
        succeededDebaters.add(step.personaId);
      }
    }

    if (cancelToken.isCancelled) {
      ctx.stopReason = 'cancelled';
      return;
    }

    if (succeededDebaters.isEmpty) {
      ctx.fatalError = lastVisionError ??
          const SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'DEBATE_NO_VALID_TURNS',
            message: 'No debate participant produced a valid turn.',
          );
      ctx.fatalPersonaId = lastVisionPersonaId;
      ctx.fatalModelId = lastVisionModelId;
      ctx.stopReason = 'error';
      return;
    }

    if (!shouldRunAdjudication) {
      ctx.stopReason = 'max_bot_turns_reached';
      return;
    }

    // Adjudication turn.
    final isTwoParticipantSelfAdj = n == 2 &&
        (assignment.adjudicator.toLowerCase() ==
                ctx.participants[0].toLowerCase() ||
            assignment.adjudicator.toLowerCase() ==
                ctx.participants[1].toLowerCase());

    var adjudicator = assignment.adjudicator;
    var adjRes = await _executeStructuredTurn(
      ctx: ctx,
      speakerPersonaId: adjudicator,
      transcriptForInput: ctx.transcript,
      promptBuilder: (session, recentText) =>
          ConferencePrompts.buildDebateTurnPrompt(
        speakerPersonaId: adjudicator,
        role: DebateRole.adjudicator,
        phase: 'adjudication',
        participants: ctx.participants,
        recentTranscript: recentText,
        isTwoParticipantSelfAdjudication: isTwoParticipantSelfAdj,
        extraGroupChatActionHints: _resolveActionHints(session),
      ),
      allowVisionSkip: true,
      advanceLastSeenTo: null,
      metadata: const <String, dynamic>{
        'protocol': 'debate',
        'role': 'adjudicator',
        'phase': 'adjudication',
      },
    );

    if (adjRes.outcome == _ParticipantTurnOutcome.halt) {
      return;
    }

    if (adjRes.outcome == _ParticipantTurnOutcome.skipped) {
      // Fallback adjudicator to first debater that succeeded.
      adjudicator = succeededDebaters.first;
      adjRes = await _executeStructuredTurn(
        ctx: ctx,
        speakerPersonaId: adjudicator,
        transcriptForInput: ctx.transcript,
        promptBuilder: (session, recentText) =>
            ConferencePrompts.buildDebateTurnPrompt(
          speakerPersonaId: adjudicator,
          role: DebateRole.adjudicator,
          phase: 'adjudication',
          participants: ctx.participants,
          recentTranscript: recentText,
          isTwoParticipantSelfAdjudication: true,
          extraGroupChatActionHints: _resolveActionHints(session),
        ),
        allowVisionSkip: false,
        advanceLastSeenTo: null,
        metadata: const <String, dynamic>{
          'protocol': 'debate',
          'role': 'adjudicator',
          'phase': 'adjudication',
        },
      );
      if (adjRes.outcome == _ParticipantTurnOutcome.halt) {
        return;
      }
    }

    if (adjRes.outcome == _ParticipantTurnOutcome.spoke) {
      ctx.stopReason = 'debate_adjudicated';
    }
  }

  /// Shared structured turn runner for `delphi` and `debate` protocols, preserving
  /// `VISION_NOT_SUPPORTED` unread image protection (`lastCommittedImageIndexByPersona`
  /// untouched on skip) and real-time `chat:group` timeline/event output.
  Future<_StructuredTurnResult> _executeStructuredTurn({
    required _GroupRoundContext ctx,
    required String speakerPersonaId,
    required List<ChatTimelineEntry> transcriptForInput,
    required String Function(
      ManagedActorSession session,
      String recentTranscript,
    ) promptBuilder,
    required bool allowVisionSkip,
    required int? advanceLastSeenTo,
    Map<String, dynamic> metadata = const <String, dynamic>{},
  }) async {
    _emitSpeakingState(
      agentHomeDir: ctx.normHome,
      protocol: ctx.protocol.wireValue,
      personaId: speakerPersonaId,
      activity: 'speaking',
      botTurnCount: ctx.botTurnCount + 1,
      maxBotTurns: ctx.maxBotTurns,
    );

    final openRes = await sessionManager.openOrRestoreSession(
      cwd: ctx.normCwd,
      agentHomeDir: ctx.normHome,
      personaId: speakerPersonaId,
      contextId: groupStreamContextId,
      customizeConfig: ctx.customizeConfig,
    );
    if (!openRes.ok) {
      ctx.fatalError = openRes.error;
      ctx.stopReason = 'error';
      return const _StructuredTurnResult(outcome: _ParticipantTurnOutcome.halt);
    }
    final session = openRes.value!.session;
    ctx.round.currentSessionId = session.sessionId;

    final rawUnseenStart = ctx.lastSeenIndexByPersona[speakerPersonaId] ??
        (transcriptForInput.length > 10 ? transcriptForInput.length - 10 : 0);
    final unseenStart = rawUnseenStart > transcriptForInput.length
        ? transcriptForInput.length
        : rawUnseenStart;
    final unreadImages = await _collectUnreadImagesForPersona(
      session: session,
      personaId: speakerPersonaId,
      transcript: transcriptForInput,
      lastCommittedImageIndexByPersona: ctx.lastCommittedImageIndexByPersona,
      blobStore: ctx.blobStore,
    );
    final recentTranscript = _formatTranscript(
      transcriptForInput.sublist(unseenStart),
    );
    final prompt = promptBuilder(session, recentTranscript);

    final turnRes = await sessionManager.runPrompt(
      sessionId: session.sessionId,
      userInput: prompt,
      userImages: unreadImages,
      explicitPriority: ExecutionPriority.high,
      modelOverride: ctx.modelOverride,
      reasoningEffortOverride: ctx.reasoningEffortOverride,
      hasReasoningEffortOverride: ctx.hasReasoningEffortOverride,
      cancelToken: ctx.round.cancelSource.token,
      suppressLeadingPassStream: false,
      customizeConfig: ctx.customizeConfig,
    );
    ctx.round.currentSessionId = null;

    if (!turnRes.ok || !turnRes.value!.turnResult.ok) {
      final err = turnRes.ok ? turnRes.value!.turnResult.error : turnRes.error;
      if (ctx.round.cancelSource.token.isCancelled ||
          err?.code == SyscallErrorCode.ecancelled) {
        ctx.stopReason = 'cancelled';
        return const _StructuredTurnResult(
          outcome: _ParticipantTurnOutcome.halt,
        );
      }
      if (unreadImages.isNotEmpty && err?.reason == 'VISION_NOT_SUPPORTED') {
        final failedModel =
            (turnRes.ok ? turnRes.value!.turnResult.model?.canonicalId : null) ??
                ctx.modelOverride ??
                session.bootstrap.modelResolver.effectiveModelString();
        if (allowVisionSkip) {
          // Keep `lastCommittedImageIndexByPersona[speakerPersonaId]` untouched ([D-1713], RV-002).
          ctx.lastSeenIndexByPersona[speakerPersonaId] =
              advanceLastSeenTo ?? ctx.transcript.length;
          final skipNotice = await ctx.store.append(
            ChatTimelineEntry(
              entryId: _nextEntryId('grp_sys'),
              streamContextId: groupStreamContextId,
              kind: ChatTimelineEntryKind.systemNotice,
              timestampUtc: _clock().toUtc().toIso8601String(),
              personaId: speakerPersonaId,
              text:
                  '@$speakerPersonaId ($failedModel) は画像入力（Vision）非対応モデルのため発言をスキップしました (VISION_NOT_SUPPORTED)。',
              cwd: ctx.normCwd,
              metadata: <String, dynamic>{
                'protocol': ctx.protocol.wireValue,
                'reason': 'VISION_NOT_SUPPORTED',
                'personaId': speakerPersonaId,
                'model': failedModel,
              },
            ),
          );
          ctx.appendedEntries.add(skipNotice);
          ctx.transcript.add(skipNotice);
          _emit(
            GroupChatEvent(
              eventKind: 'system_notice',
              agentHomeDir: ctx.normHome,
              protocol: ctx.protocol.wireValue,
              entry: skipNotice,
              personaId: speakerPersonaId,
              botTurnCount: ctx.botTurnCount,
              maxBotTurns: ctx.maxBotTurns,
              timestampUtc: skipNotice.timestampUtc,
            ),
          );
          return _StructuredTurnResult(
            outcome: _ParticipantTurnOutcome.skipped,
            visionError: err,
            failedModel: failedModel,
          );
        }
        ctx.fatalError = err;
        ctx.fatalPersonaId = speakerPersonaId;
        ctx.fatalModelId = failedModel;
        ctx.stopReason = 'error';
        return _StructuredTurnResult(
          outcome: _ParticipantTurnOutcome.halt,
          visionError: err,
          failedModel: failedModel,
        );
      }
      ctx.fatalError = err;
      ctx.stopReason = 'error';
      return const _StructuredTurnResult(outcome: _ParticipantTurnOutcome.halt);
    }

    final turnResult = turnRes.value!.turnResult;
    final replyText = turnResult.finalText.trim();
    final displayName =
        session.bootstrap.personaManifest?.displayName ?? speakerPersonaId;
    final botEntry = await ctx.store.append(
      ChatTimelineEntry(
        entryId: _nextEntryId('grp_bot'),
        streamContextId: groupStreamContextId,
        kind: ChatTimelineEntryKind.botMessage,
        timestampUtc: _clock().toUtc().toIso8601String(),
        personaId: speakerPersonaId,
        displayName: displayName,
        text: replyText,
        cwd: ctx.normCwd,
        metadata: metadata,
      ),
    );
    ctx.appendedEntries.add(botEntry);
    ctx.transcript.add(botEntry);
    ctx.botTurnCount += 1;
    ctx.lastSpeaker = speakerPersonaId;
    ctx.lastSeenIndexByPersona[speakerPersonaId] =
        advanceLastSeenTo ?? ctx.transcript.length;
    ctx.lastCommittedImageIndexByPersona[speakerPersonaId] =
        ctx.transcript.length;

    _emit(
      GroupChatEvent(
        eventKind: 'message_appended',
        agentHomeDir: ctx.normHome,
        protocol: ctx.protocol.wireValue,
        entry: botEntry,
        personaId: speakerPersonaId,
        botTurnCount: ctx.botTurnCount,
        maxBotTurns: ctx.maxBotTurns,
        timestampUtc: botEntry.timestampUtc,
      ),
    );

    return _StructuredTurnResult(
      outcome: _ParticipantTurnOutcome.spoke,
      replyText: replyText,
      displayName: displayName,
    );
  }

  /// Unified participant turn template shared by `@mention` turns and round-robin
  /// intent-check turns in `brainstorm` ([D-1918], [D-2705]), preserving
  /// `VISION_NOT_SUPPORTED` unread image index protection (`lastCommittedImageIndexByPersona`
  /// untouched on skip/pass).
  Future<_ParticipantTurnOutcome> _executeBrainstormParticipantTurn({
    required _ParticipantTurnMode mode,
    required String speakerPersonaId,
    required bool addressedByMention,
    required _GroupRoundContext ctx,
  }) async {
    final isMention = mode == _ParticipantTurnMode.mention;
    _emitSpeakingState(
      agentHomeDir: ctx.normHome,
      protocol: ctx.protocol.wireValue,
      personaId: speakerPersonaId,
      activity: isMention ? 'speaking' : 'checking_intent',
      botTurnCount: isMention ? ctx.botTurnCount + 1 : ctx.botTurnCount,
      maxBotTurns: ctx.maxBotTurns,
    );

    // Optional decoupled Decision intent gate strictly for `brainstorm`
    // round-robin intent checks (`!isMention`, `addressedByMention == false`)
    // before opening/invoking the generative LLM session ([D-3013]).
    if (!isMention &&
        !addressedByMention &&
        ctx.protocol == ConferenceProtocol.brainstorm) {
      final gateOutcome = await _tryRoundRobinDecisionGate(
        speakerPersonaId: speakerPersonaId,
        ctx: ctx,
      );
      if (gateOutcome != null) {
        return gateOutcome;
      }
    }

    final openRes = await sessionManager.openOrRestoreSession(
      cwd: ctx.normCwd,
      agentHomeDir: ctx.normHome,
      personaId: speakerPersonaId,
      contextId: groupStreamContextId,
      customizeConfig: ctx.customizeConfig,
    );
    if (!openRes.ok) {
      ctx.fatalError = openRes.error;
      ctx.stopReason = 'error';
      return _ParticipantTurnOutcome.halt;
    }
    final session = openRes.value!.session;
    ctx.round.currentSessionId = session.sessionId;

    final unseenStart = ctx.lastSeenIndexByPersona[speakerPersonaId] ??
        (ctx.transcript.length > 10 ? ctx.transcript.length - 10 : 0);
    final unreadImages = await _collectUnreadImagesForPersona(
      session: session,
      personaId: speakerPersonaId,
      transcript: ctx.transcript,
      lastCommittedImageIndexByPersona: ctx.lastCommittedImageIndexByPersona,
      blobStore: ctx.blobStore,
    );
    final recentTranscript = _formatTranscript(
      ctx.transcript.sublist(unseenStart),
    );
    final prompt = isMention
        ? ConferencePrompts.buildGroupMentionTurnPrompt(
            speakerPersonaId: speakerPersonaId,
            participants: ctx.participants,
            recentTranscript: recentTranscript,
            addressedByMention: addressedByMention,
            extraGroupChatActionHints: _resolveActionHints(session),
          )
        : ConferencePrompts.buildGroupRoundRobinIntentPrompt(
            recentTranscript,
            candidatePersonaId: speakerPersonaId,
            participants: ctx.participants,
          );

    final turnRes = await sessionManager.runPrompt(
      sessionId: session.sessionId,
      userInput: prompt,
      userImages: unreadImages,
      explicitPriority: ExecutionPriority.high,
      modelOverride: ctx.modelOverride,
      reasoningEffortOverride: ctx.reasoningEffortOverride,
      hasReasoningEffortOverride: ctx.hasReasoningEffortOverride,
      cancelToken: ctx.round.cancelSource.token,
      suppressLeadingPassStream: !isMention,
      customizeConfig: ctx.customizeConfig,
    );
    ctx.round.currentSessionId = null;

    if (!turnRes.ok || !turnRes.value!.turnResult.ok) {
      final err = turnRes.ok ? turnRes.value!.turnResult.error : turnRes.error;
      if (ctx.round.cancelSource.token.isCancelled ||
          err?.code == SyscallErrorCode.ecancelled) {
        ctx.stopReason = 'cancelled';
        return _ParticipantTurnOutcome.halt;
      }
      if (unreadImages.isNotEmpty && err?.reason == 'VISION_NOT_SUPPORTED') {
        if (!isMention) {
          // Non-consuming skip in `checking_intent`: do NOT advance
          // `lastCommittedImageIndexByPersona[speakerPersonaId]` ([D-1713] §4.3, RV-002).
          ctx.lastSeenIndexByPersona[speakerPersonaId] = ctx.transcript.length;
          _emitSpeakingState(
            agentHomeDir: ctx.normHome,
            protocol: ctx.protocol.wireValue,
            personaId: speakerPersonaId,
            activity: 'skipped_vision_unsupported',
            botTurnCount: ctx.botTurnCount,
            maxBotTurns: ctx.maxBotTurns,
          );
          return _ParticipantTurnOutcome.skipped;
        }

        final failedModel =
            (turnRes.ok ? turnRes.value!.turnResult.model?.canonicalId : null) ??
                ctx.modelOverride ??
                session.bootstrap.modelResolver.effectiveModelString();
        if (ctx.userMentions.isEmpty &&
            ctx.botTurnCount == 0 &&
            ctx.mentionQueue.isEmpty &&
            !ctx.enqueuedFallbackParticipants) {
          ctx.enqueuedFallbackParticipants = true;
          for (final candidate in ctx.participants) {
            if (!ctx.triedSpeakersInRound.contains(candidate.toLowerCase())) {
              ctx.mentionQueue.add(candidate);
            }
          }
        }
        if (ctx.mentionQueue.isNotEmpty || ctx.botTurnCount > 0) {
          // Keep `lastCommittedImageIndexByPersona[speakerPersonaId]` unchanged ([D-1713], RV-002).
          ctx.lastSeenIndexByPersona[speakerPersonaId] = ctx.transcript.length;
          final skipNotice = await ctx.store.append(
            ChatTimelineEntry(
              entryId: _nextEntryId('grp_sys'),
              streamContextId: groupStreamContextId,
              kind: ChatTimelineEntryKind.systemNotice,
              timestampUtc: _clock().toUtc().toIso8601String(),
              personaId: speakerPersonaId,
              text:
                  '@$speakerPersonaId ($failedModel) は画像入力（Vision）非対応モデルのため発言をスキップしました (VISION_NOT_SUPPORTED)。',
              cwd: ctx.normCwd,
              metadata: <String, dynamic>{
                'reason': 'VISION_NOT_SUPPORTED',
                'personaId': speakerPersonaId,
                'model': failedModel,
              },
            ),
          );
          ctx.appendedEntries.add(skipNotice);
          ctx.transcript.add(skipNotice);
          _emit(
            GroupChatEvent(
              eventKind: 'system_notice',
              agentHomeDir: ctx.normHome,
              protocol: ctx.protocol.wireValue,
              entry: skipNotice,
              personaId: speakerPersonaId,
              botTurnCount: ctx.botTurnCount,
              maxBotTurns: ctx.maxBotTurns,
              timestampUtc: skipNotice.timestampUtc,
            ),
          );
          return _ParticipantTurnOutcome.skipped;
        }
        ctx.fatalError = err;
        ctx.fatalPersonaId = speakerPersonaId;
        ctx.fatalModelId = failedModel;
        ctx.stopReason = 'error';
        return _ParticipantTurnOutcome.halt;
      }
      ctx.fatalError = err;
      ctx.stopReason = 'error';
      return _ParticipantTurnOutcome.halt;
    }

    final turnResult = turnRes.value!.turnResult;
    if (!isMention && turnResult.suppressedPass) {
      // [PASS]: zero timeline writes, zero botTurnCount consumption, zero chunks emitted.
      // Keep `lastCommittedImageIndexByPersona[speakerPersonaId]` unchanged because
      // `pcb.memory` rolled back to pre-turn state ([D-1713], RV-002).
      ctx.passCount += 1;
      ctx.lastSeenIndexByPersona[speakerPersonaId] = ctx.transcript.length;
      _emitSpeakingState(
        agentHomeDir: ctx.normHome,
        protocol: ctx.protocol.wireValue,
        personaId: speakerPersonaId,
        activity: 'passed',
        botTurnCount: ctx.botTurnCount,
        maxBotTurns: ctx.maxBotTurns,
      );
      return _ParticipantTurnOutcome.passed;
    }

    final replyText = turnResult.finalText.trim();
    final botEntry = await ctx.store.append(
      ChatTimelineEntry(
        entryId: _nextEntryId('grp_bot'),
        streamContextId: groupStreamContextId,
        kind: ChatTimelineEntryKind.botMessage,
        timestampUtc: _clock().toUtc().toIso8601String(),
        personaId: speakerPersonaId,
        displayName:
            session.bootstrap.personaManifest?.displayName ?? speakerPersonaId,
        text: replyText,
        cwd: ctx.normCwd,
      ),
    );
    ctx.appendedEntries.add(botEntry);
    ctx.transcript.add(botEntry);
    ctx.botTurnCount += 1;
    ctx.lastSpeaker = speakerPersonaId;
    ctx.lastSeenIndexByPersona[speakerPersonaId] = ctx.transcript.length;
    ctx.lastCommittedImageIndexByPersona[speakerPersonaId] =
        ctx.transcript.length;

    _emit(
      GroupChatEvent(
        eventKind: 'message_appended',
        agentHomeDir: ctx.normHome,
        protocol: ctx.protocol.wireValue,
        entry: botEntry,
        personaId: speakerPersonaId,
        botTurnCount: ctx.botTurnCount,
        maxBotTurns: ctx.maxBotTurns,
        timestampUtc: botEntry.timestampUtc,
      ),
    );

    final nextMentions = extractValidMentions(
      text: replyText,
      participants: ctx.participants,
      excludePersonaId: speakerPersonaId,
    );
    for (final target in nextMentions) {
      ctx.mentionQueue.add(target);
    }
    return _ParticipantTurnOutcome.spoke;
  }

  /// Runs the optional decoupled Decision intent gate for `brainstorm`
  /// round-robin checks (`[D-3013]`).
  ///
  /// Returns `_ParticipantTurnOutcome.passed` on low probability (0 generative
  /// LLM calls, keeping `lastCommittedImageIndexByPersona` untouched per
  /// `[D-1713]`), `_ParticipantTurnOutcome.halt` if cancelled, or `null` to
  /// continue to the normal generative LLM turn (including Fail-Open fallback).
  Future<_ParticipantTurnOutcome?> _tryRoundRobinDecisionGate({
    required String speakerPersonaId,
    required _GroupRoundContext ctx,
  }) async {
    final port = decisionPortProvider?.call();
    if (port == null) {
      return null;
    }
    var available = false;
    try {
      available = port.isAvailableForScope(
        cwd: ctx.normCwd,
        agentHomeDir: ctx.normHome,
      );
    } catch (_) {
      return null;
    }
    if (!available) {
      return null;
    }

    final unseenStart = ctx.lastSeenIndexByPersona[speakerPersonaId] ??
        (ctx.transcript.length > 10 ? ctx.transcript.length - 10 : 0);
    final unseenEntries = ctx.transcript.sublist(unseenStart);
    final stateText = _buildRoundRobinIntentGateStateText(
      ctx: ctx,
      speakerPersonaId: speakerPersonaId,
      unseenEntries: unseenEntries,
    );

    RuntimeDecisionPredicateOutcome? outcome;
    try {
      outcome = await port.evaluatePredicateOrNull(
        RuntimeDecisionPredicateQuery(
          callerTag: 'conference.round_robin_intent',
          cwd: ctx.normCwd,
          agentHomeDir: ctx.normHome,
          stateText: stateText,
          questionId: 'should_speak',
          instructions:
              'Should persona @$speakerPersonaId speak up now with a distinct, non-redundant specialist contribution to this brainstorm discussion instead of passing ([PASS])?',
          trueDescription:
              'The persona has a distinct specialist insight, answer, or correction not yet covered in the recent transcript.',
          falseDescription:
              'Recent messages already cover the point or do not need input from this persona right now.',
          priority: ExecutionPriority.high,
          timeout: decisionGateTimeout,
          cancelToken: ctx.round.cancelSource.token,
        ),
      );
    } catch (_) {
      // Fail-Open: fall through to existing generative [PASS] check flow.
      outcome = null;
    }

    if (ctx.round.cancelSource.token.isCancelled) {
      ctx.stopReason = 'cancelled';
      return _ParticipantTurnOutcome.halt;
    }

    if (outcome != null && outcome.probability < roundRobinIntentThreshold) {
      // Lightweight [PASS]: zero generative LLM calls, zero timeline writes,
      // zero botTurnCount consumption, and `lastCommittedImageIndexByPersona`
      // intentionally untouched ([D-1713], RV-002, [D-3013]).
      ctx.passCount += 1;
      ctx.lastSeenIndexByPersona[speakerPersonaId] = ctx.transcript.length;
      _emitSpeakingState(
        agentHomeDir: ctx.normHome,
        protocol: ctx.protocol.wireValue,
        personaId: speakerPersonaId,
        activity: 'passed',
        botTurnCount: ctx.botTurnCount,
        maxBotTurns: ctx.maxBotTurns,
      );
      return _ParticipantTurnOutcome.passed;
    }
    return null;
  }

  String _buildRoundRobinIntentGateStateText({
    required _GroupRoundContext ctx,
    required String speakerPersonaId,
    required List<ChatTimelineEntry> unseenEntries,
  }) {
    final personaSummary = _loadOfflinePersonaSummary(
      normCwd: ctx.normCwd,
      normHome: ctx.normHome,
      personaId: speakerPersonaId,
    );

    var attachedImageCount = 0;
    for (final entry in unseenEntries) {
      final rawImgs = entry.metadata['images'];
      if (rawImgs is List) {
        attachedImageCount += rawImgs.length;
      }
    }

    var formattedTranscript = _formatTranscript(unseenEntries);
    if (formattedTranscript.length > _maxGateTranscriptChars) {
      const prefix = '...[truncated]\n';
      final keepChars = _maxGateTranscriptChars - prefix.length;
      formattedTranscript =
          '$prefix${formattedTranscript.substring(formattedTranscript.length - keepChars)}';
    }

    final buf = StringBuffer()
      ..writeln('Candidate persona: @$speakerPersonaId')
      ..writeln(
        'Participants: ${ctx.participants.map((id) => '@$id').join(', ')}',
      );
    if (personaSummary.isNotEmpty) {
      buf
        ..writeln()
        ..writeln('Persona profile summary:')
        ..writeln(personaSummary);
    }
    if (attachedImageCount > 0) {
      buf
        ..writeln()
        ..writeln(
          'Unseen timeline image attachments count: $attachedImageCount',
        );
    }
    buf
      ..writeln()
      ..writeln('Recent unseen brainstorm transcript:')
      ..writeln(formattedTranscript.isEmpty ? '(none)' : formattedTranscript);

    return _redactor.redactString(buf.toString().trimRight());
  }

  static String _loadOfflinePersonaSummary({
    required String normCwd,
    required String normHome,
    required String personaId,
  }) {
    try {
      final personaDir = personaId.toLowerCase() == 'default'
          ? normHome
          : p.normalize(p.join(normHome, 'profiles', personaId));
      final roots = ExecutionRoots(
        targetWorkspaceDir: normCwd,
        agentHomeDir: normHome,
        personaId: personaId,
        personaDir: personaDir,
        isTargetDerivedFromAgentHome: HostPathUtils.pathsEqual(
          normCwd,
          normHome,
          makeAbsolute: true,
        ),
      );
      final res = const PersonaContextLoader().load(roots);
      if (!res.ok || res.value == null) {
        return '';
      }
      final bundle = res.value!;
      final parts = <String>[];
      final soul = bundle.personaIdentity.content?.trim();
      if (soul != null && soul.isNotEmpty) {
        parts.add(soul);
      }
      final role = bundle.personaRole.content?.trim();
      if (role != null && role.isNotEmpty) {
        parts.add(role);
      }
      if (parts.isEmpty) {
        return '';
      }
      final combined = parts.join('\n\n');
      if (combined.length <= _maxGatePersonaSummaryChars) {
        return combined;
      }
      return combined.substring(0, _maxGatePersonaSummaryChars);
    } catch (_) {
      return '';
    }
  }

  List<String> _resolveActionHints(ManagedActorSession session) {
    if (extraGroupChatActionHints.isNotEmpty) {
      return extraGroupChatActionHints;
    }
    return session.bootstrap.extraGroupChatActionHints;
  }

  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    for (final active in _activeRoundsByHome.values) {
      active.cancelSource.cancel('GroupChatOrchestrator.dispose');
      if (active.currentSessionId != null) {
        sessionManager.cancelPrompt(
          active.currentSessionId!,
          'GroupChatOrchestrator.dispose',
        );
      }
    }
    await _eventController.close();
  }

  void _emitSpeakingState({
    required String agentHomeDir,
    required String protocol,
    required String? personaId,
    required String activity,
    required int botTurnCount,
    required int maxBotTurns,
    String? stopReason,
  }) {
    _emit(
      GroupChatEvent(
        eventKind: 'speaking_state',
        agentHomeDir: agentHomeDir,
        protocol: protocol,
        personaId: personaId,
        activity: activity,
        botTurnCount: botTurnCount,
        maxBotTurns: maxBotTurns,
        stopReason: stopReason,
        timestampUtc: _clock().toUtc().toIso8601String(),
      ),
    );
  }

  void _emit(GroupChatEvent event) {
    if (!_disposed && !_eventController.isClosed) {
      _eventController.add(event);
    }
    if (!_disposed) {
      onEvent?.call(event);
    }
  }

  String _nextEntryId(String prefix) {
    _entrySeq += 1;
    final ms = _clock().toUtc().millisecondsSinceEpoch;
    final rand = Random.secure()
        .nextInt(0xFFFF)
        .toRadixString(16)
        .padLeft(4, '0');
    return '${prefix}_${ms}_${_entrySeq}_$rand';
  }

  Future<List<ImageAttachmentRef>> _collectUnreadImagesForPersona({
    required ManagedActorSession session,
    required String personaId,
    required List<ChatTimelineEntry> transcript,
    required Map<String, int> lastCommittedImageIndexByPersona,
    required MediaBlobStore blobStore,
  }) async {
    final imageUnseenStart = lastCommittedImageIndexByPersona[personaId] ??
        (transcript.length > 10 ? transcript.length - 10 : 0);
    if (imageUnseenStart >= transcript.length) {
      return const <ImageAttachmentRef>[];
    }

    // 1. Collect candidate image refs chronologically from userMessage entries.
    final candidates = <ImageAttachmentRef>[];
    for (var i = imageUnseenStart; i < transcript.length; i++) {
      final entry = transcript[i];
      if (entry.kind != ChatTimelineEntryKind.userMessage) {
        continue;
      }
      final rawImgs = entry.metadata['images'];
      if (rawImgs is! List) {
        continue;
      }
      for (final item in rawImgs) {
        if (item is Map) {
          try {
            candidates.add(
              ImageAttachmentRef.fromJson(Map<String, dynamic>.from(item)),
            );
          } on FormatException {
            // Ignore malformed metadata defensively.
          }
        }
      }
    }
    if (candidates.isEmpty) {
      return const <ImageAttachmentRef>[];
    }

    // 2. Gather mediaIds already committed in this persona's Segment 1 or DirtySwap history.
    final committedMediaIds = <String>{};
    for (final turn in session.bootstrap.pcb.memory.historySegment.turns) {
      if (turn is CanonicalUserTurn) {
        for (final img in turn.images) {
          committedMediaIds.add(img.mediaId);
        }
      }
    }
    final swapBackend = session.bootstrap.dirtySwapBackend;
    if (swapBackend != null) {
      final pidsToCheck = <Pid>{session.bootstrap.pcb.pid};
      for (final page in session.bootstrap.pcb.memory.pageTable.pages) {
        final swapPid = page.swapMeta?.pid;
        if (swapPid != null) {
          pidsToCheck.add(swapPid);
        }
      }
      for (final pid in pidsToCheck) {
        final swapRes = await swapBackend.readSwappedPages(
          sessionId: session.sessionId,
          pid: pid,
          pcb: session.bootstrap.pcb,
        );
        if (swapRes.ok && swapRes.value != null) {
          for (final rec in swapRes.value!) {
            for (final img in rec.images) {
              committedMediaIds.add(img.mediaId);
            }
          }
        }
      }
    }

    // 3. Deduplicate by mediaId (latest preferred), verify blob exists in `chat:group`,
    //    cap at 4 images per step, and restore chronological order ([D-1713] §4.2, RV-002).
    final seenMediaIds = <String>{};
    final latestUnreadReversed = <ImageAttachmentRef>[];
    for (var i = candidates.length - 1; i >= 0; i--) {
      final ref = candidates[i];
      if (committedMediaIds.contains(ref.mediaId)) {
        continue;
      }
      if (!seenMediaIds.add(ref.mediaId)) {
        continue;
      }
      final existsRes = await blobStore.existsBlob(
        contextId: groupStreamContextId,
        sha256: ref.sha256,
        mimeType: ref.mimeType,
      );
      if (existsRes.ok && existsRes.value == true) {
        latestUnreadReversed.add(ref);
        if (latestUnreadReversed.length >=
            EphemeralTailSegment.maxProjectedImagesPerStep) {
          break;
        }
      }
    }
    if (latestUnreadReversed.isEmpty) {
      return const <ImageAttachmentRef>[];
    }
    return List<ImageAttachmentRef>.unmodifiable(latestUnreadReversed.reversed);
  }

  static String _formatTranscript(List<ChatTimelineEntry> entries) {
    if (entries.isEmpty) {
      return '';
    }
    final buf = StringBuffer();
    for (final entry in entries) {
      final speaker = switch (entry.kind) {
        ChatTimelineEntryKind.userMessage => 'User',
        ChatTimelineEntryKind.botMessage => '@${entry.personaId ?? 'bot'}',
        ChatTimelineEntryKind.taskNotification => '[Task Notification]',
        ChatTimelineEntryKind.systemNotice => '[System]',
      };
      var line = '$speaker: ${entry.text}';
      final rawImgs = entry.metadata['images'];
      if (rawImgs is List && rawImgs.isNotEmpty) {
        final imgDescs = <String>[];
        for (final item in rawImgs) {
          if (item is Map) {
            try {
              final ref = ImageAttachmentRef.fromJson(
                Map<String, dynamic>.from(item),
              );
              imgDescs.add(
                '${ref.mediaId} (${ref.mimeType} ${ref.width}x${ref.height})',
              );
            } on FormatException {
              // Ignore malformed metadata defensively.
            }
          }
        }
        if (imgDescs.isNotEmpty) {
          line = '$line [Attached images: ${imgDescs.join(', ')}]';
        }
      }
      buf.writeln(line);
    }
    return buf.toString().trimRight();
  }

  static String _homeKey(String agentHomeDir) =>
      WorkspaceScopedRegistry.normalizePathKey(agentHomeDir);
}
