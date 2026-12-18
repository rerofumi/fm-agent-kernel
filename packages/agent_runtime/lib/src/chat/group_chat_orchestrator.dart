import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../actor_session_manager.dart';
import '../persona/persona_directory_router.dart';
import '../common/workspace_scoped_registry.dart';
import '../kernel_bootstrap.dart';
import '../prompts/agent_prompts.dart';

/// Real-time event emitted by [GroupChatOrchestrator] for `_fm_agent_os/chat_event`
/// (`message_appended`, `speaking_state`, `system_notice`) ([D-1407]).
class GroupChatEvent {
  const GroupChatEvent({
    required this.eventKind,
    required this.agentHomeDir,
    this.streamContextId = GroupChatOrchestrator.groupStreamContextId,
    this.entry,
    this.personaId,
    this.activity,
    required this.botTurnCount,
    required this.maxBotTurns,
    this.stopReason,
    required this.timestampUtc,
  });

  final String eventKind;
  final String agentHomeDir;
  final String streamContextId;
  final ChatTimelineEntry? entry;
  final String? personaId;
  final String? activity;
  final int botTurnCount;
  final int maxBotTurns;
  final String? stopReason;
  final String timestampUtc;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'eventKind': eventKind,
        'agentHomeDir': agentHomeDir,
        'streamContextId': streamContextId,
        if (entry != null) 'entry': entry!.toJson(),
        'personaId': personaId,
        if (activity != null) 'activity': activity,
        'botTurnCount': botTurnCount,
        'maxBotTurns': maxBotTurns,
        if (stopReason != null) 'stopReason': stopReason,
        'timestampUtc': timestampUtc,
      };
}

/// Terminal outcome of a single [GroupChatOrchestrator.sendGroupMessage] discussion round ([D-1407]).
class GroupChatResult {
  GroupChatResult({
    required this.stopReason,
    required this.botTurnCount,
    required this.maxBotTurns,
    required this.passCount,
    required List<ChatTimelineEntry> appendedEntries,
    this.error,
  }) : appendedEntries = List<ChatTimelineEntry>.unmodifiable(appendedEntries);

  final String stopReason;
  final int botTurnCount;
  final int maxBotTurns;
  final int passCount;
  final List<ChatTimelineEntry> appendedEntries;
  final SyscallError? error;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'stopReason': stopReason,
        'botTurnCount': botTurnCount,
        'maxBotTurns': maxBotTurns,
        'passCount': passCount,
        'appendedEntries':
            appendedEntries.map((e) => e.toJson()).toList(growable: false),
        if (error != null) 'error': error!.toJson(),
      };
}

class _ActiveGroupRound {
  _ActiveGroupRound({
    required this.cancelSource,
    required this.completion,
  });

  final CancellationTokenSource cancelSource;
  final Completer<void> completion;
  String? currentSessionId;
}

enum _ParticipantTurnMode { mention, roundRobinIntent }

enum _ParticipantTurnOutcome { spoke, passed, skipped, halt }

class _GroupRoundContext {
  _GroupRoundContext({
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

/// Deterministic `U-01` hybrid multi-persona group chat orchestrator ([D-1407], [D-1918]).
///
/// Combines explicit `@mention` chaining with round-robin intent checks (`[PASS]`
/// suppressed at the single `agent_runtime` stream gate with zero timeline writes
/// and zero turn consumption), a configurable `maxBotTurns` hard ceiling (`1..30`),
/// cooperative cancel/interrupt control, and real-time speaking-state events.
class GroupChatOrchestrator {
  GroupChatOrchestrator({
    required this.sessionManager,
    SecretRedactor? redactor,
    DateTime Function()? clock,
    this.onEvent,
    this.extraGroupChatActionHints = const <String>[],
  })  : _redactor = redactor ?? SecretRedactor(),
        _clock = clock ?? DateTime.now;

  static const String groupStreamContextId = 'chat:group';
  static const int defaultMaxBotTurns = 6;
  static const int minMaxBotTurns = 1;
  static const int maxAllowedBotTurns = 30;

  static final RegExp _mentionPattern = RegExp(
    r'(?:^|[^\w/@])@([a-zA-Z0-9][a-zA-Z0-9_-]{0,63})',
  );

  final ActorSessionManager sessionManager;
  final SecretRedactor _redactor;
  final DateTime Function() _clock;

  /// Optional synchronous listener for `_fm_agent_os/chat_event` notifications.
  void Function(GroupChatEvent event)? onEvent;

  /// Service-contributed extra action hints appended to group-mention prompts
  /// only when non-empty ([D-2008]); empty by default (legacy wording preserved).
  final List<String> extraGroupChatActionHints;

  final StreamController<GroupChatEvent> _eventController =
      StreamController<GroupChatEvent>.broadcast();
  final WorkspaceScopedRegistry<_ActiveGroupRound> _activeRoundsByHome =
      WorkspaceScopedRegistry<_ActiveGroupRound>();
  int _entrySeq = 0;
  bool _disposed = false;

  /// Broadcast stream of group chat timeline and speaking-state events.
  Stream<GroupChatEvent> get events => _eventController.stream;

  /// Returns `true` when a group discussion round is currently running for [agentHomeDir].
  bool isDiscussionActive(String agentHomeDir) {
    final trimmed = agentHomeDir.trim();
    if (trimmed.isEmpty) {
      return false;
    }
    return _activeRoundsByHome.containsKey(_homeKey(trimmed));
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

  /// Runs a full `U-01` group discussion round triggered by [userText] and/or [rawImages] ([D-1407], [D-1713]).
  Future<SyscallResult<GroupChatResult>> sendGroupMessage({
    required String cwd,
    required String? agentHomeDir,
    required String userText,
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
    // 1. Strict zero-side-effect pre-validation ([D-1407], [D-1713]).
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
      final participants = listPersonaIdsInBotHome(normHome);
      final priorEntries = await store.loadRecent(groupStreamContextId, limit: 30);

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
          entry: userEntry,
          personaId: 'human',
          botTurnCount: 0,
          maxBotTurns: maxBotTurns,
          timestampUtc: userEntry.timestampUtc,
        ),
      );

      final userMentions = extractValidMentions(
        text: cleanUserText,
        participants: participants,
      );
      final mentionQueue = Queue<String>();
      if (userMentions.isNotEmpty) {
        mentionQueue.addAll(userMentions);
      } else {
        var initialSpeaker = 'default';
        if (defaultResponderPersonaId != null &&
            defaultResponderPersonaId.trim().isNotEmpty) {
          final match = participants.where(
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

      final roundCtx = _GroupRoundContext(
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

      // U-01 Hybrid state machine loop using unified `_executeParticipantTurn` template ([D-1918]).
      while (!cancelSource.token.isCancelled &&
          roundCtx.botTurnCount < maxBotTurns) {
        if (roundCtx.mentionQueue.isNotEmpty) {
          final speaker = roundCtx.mentionQueue.removeFirst();
          roundCtx.triedSpeakersInRound.add(speaker.toLowerCase());
          final wasExplicitlyMentioned =
              roundCtx.lastSpeaker != null || roundCtx.userMentions.isNotEmpty;

          final outcome = await _executeParticipantTurn(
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
            if (cancelSource.token.isCancelled ||
                roundCtx.botTurnCount >= maxBotTurns) {
              break;
            }
            final outcome = await _executeParticipantTurn(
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
              !cancelSource.token.isCancelled &&
              roundCtx.botTurnCount < maxBotTurns) {
            roundCtx.stopReason = 'converged_all_pass';
            break;
          }
        }
      }

      // Resolve terminal stop reason & persist system_notice when halted abnormally or by limit.
      if (roundCtx.stopReason == null) {
        if (cancelSource.token.isCancelled) {
          roundCtx.stopReason = 'cancelled';
        } else if (roundCtx.botTurnCount >= maxBotTurns) {
          roundCtx.stopReason = 'max_bot_turns_reached';
        } else {
          roundCtx.stopReason = 'converged_all_pass';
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

  /// Unified participant turn template shared by `@mention` turns and round-robin
  /// intent-check turns ([D-1918]), preserving `VISION_NOT_SUPPORTED` unread image
  /// index protection (`lastCommittedImageIndexByPersona` untouched on skip/pass).
  Future<_ParticipantTurnOutcome> _executeParticipantTurn({
    required _ParticipantTurnMode mode,
    required String speakerPersonaId,
    required bool addressedByMention,
    required _GroupRoundContext ctx,
  }) async {
    final isMention = mode == _ParticipantTurnMode.mention;
    _emitSpeakingState(
      agentHomeDir: ctx.normHome,
      personaId: speakerPersonaId,
      activity: isMention ? 'speaking' : 'checking_intent',
      botTurnCount: isMention ? ctx.botTurnCount + 1 : ctx.botTurnCount,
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
        ? AgentPrompts.buildGroupMentionTurnPrompt(
            speakerPersonaId: speakerPersonaId,
            participants: ctx.participants,
            recentTranscript: recentTranscript,
            addressedByMention: addressedByMention,
            extraGroupChatActionHints: extraGroupChatActionHints,
          )
        : AgentPrompts.buildGroupRoundRobinIntentPrompt(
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
