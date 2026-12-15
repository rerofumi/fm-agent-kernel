import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../actor_session_manager.dart';
import '../board/persona_board_syscalls.dart';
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

/// Deterministic `U-01` hybrid multi-persona group chat orchestrator ([D-1407]).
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

  final StreamController<GroupChatEvent> _eventController =
      StreamController<GroupChatEvent>.broadcast();
  final Map<String, _ActiveGroupRound> _activeRoundsByHome =
      <String, _ActiveGroupRound>{};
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
    final active = _activeRoundsByHome[_homeKey(trimmed)];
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

    final existingRound = _activeRoundsByHome[homeKey];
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
    _activeRoundsByHome[homeKey] = round;

    final store = ChatTimelineStore(
      stateRootDir: normHome,
      redactor: _redactor,
    );
    final appendedEntries = <ChatTimelineEntry>[];
    var botTurnCount = 0;
    var passCount = 0;
    String? stopReason;
    SyscallError? fatalError;
    String? fatalPersonaId;
    String? fatalModelId;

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
          botTurnCount: botTurnCount,
          maxBotTurns: maxBotTurns,
          timestampUtc: userEntry.timestampUtc,
        ),
      );

      final transcript = <ChatTimelineEntry>[...priorEntries, userEntry];
      final lastSeenIndexByPersona = <String, int>{};
      // Separated from `lastSeenIndexByPersona` so `[PASS]` rollbacks and
      // `VISION_NOT_SUPPORTED` skips never mark unread images as committed ([D-1713], RV-002).
      final lastCommittedImageIndexByPersona = <String, int>{};

      // Build initial mention queue from original `cleanUserText` ONLY (never from placeholder).
      final mentionQueue = Queue<String>();
      final userMentions = extractValidMentions(
        text: cleanUserText,
        participants: participants,
      );
      if (userMentions.isNotEmpty) {
        mentionQueue.addAll(userMentions);
      } else {
        String initialSpeaker = 'default';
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

      String? lastSpeaker;
      final triedSpeakersInRound = <String>{};
      var enqueuedFallbackParticipants = false;

      // U-01 Hybrid state machine loop.
      while (!cancelSource.token.isCancelled && botTurnCount < maxBotTurns) {
        if (mentionQueue.isNotEmpty) {
          final speaker = mentionQueue.removeFirst();
          triedSpeakersInRound.add(speaker.toLowerCase());
          final wasExplicitlyMentioned =
              lastSpeaker != null || userMentions.isNotEmpty;

          _emitSpeakingState(
            agentHomeDir: normHome,
            personaId: speaker,
            activity: 'speaking',
            botTurnCount: botTurnCount + 1,
            maxBotTurns: maxBotTurns,
          );

          final openRes = await sessionManager.openOrRestoreSession(
            cwd: normCwd,
            agentHomeDir: normHome,
            personaId: speaker,
            contextId: groupStreamContextId,
            customizeConfig: customizeConfig,
          );
          if (!openRes.ok) {
            fatalError = openRes.error;
            stopReason = 'error';
            break;
          }
          final session = openRes.value!.session;
          round.currentSessionId = session.sessionId;

          final unseenStart = lastSeenIndexByPersona[speaker] ??
              (transcript.length > 10 ? transcript.length - 10 : 0);
          final unreadImages = await _collectUnreadImagesForPersona(
            session: session,
            personaId: speaker,
            transcript: transcript,
            lastCommittedImageIndexByPersona: lastCommittedImageIndexByPersona,
            blobStore: effectiveBlobStore,
          );
          final prompt = AgentPrompts.buildGroupMentionTurnPrompt(
            speakerPersonaId: speaker,
            participants: participants,
            recentTranscript: _formatTranscript(
              transcript.sublist(unseenStart),
            ),
            addressedByMention: wasExplicitlyMentioned,
          );

          final turnRes = await sessionManager.runPrompt(
            sessionId: session.sessionId,
            userInput: prompt,
            userImages: unreadImages,
            explicitPriority: ExecutionPriority.high,
            modelOverride: modelOverride,
            reasoningEffortOverride: reasoningEffortOverride,
            hasReasoningEffortOverride: hasReasoningEffortOverride,
            cancelToken: cancelSource.token,
            customizeConfig: customizeConfig,
          );
          round.currentSessionId = null;

          if (!turnRes.ok || !turnRes.value!.turnResult.ok) {
            final err = turnRes.ok ? turnRes.value!.turnResult.error : turnRes.error;
            if (cancelSource.token.isCancelled ||
                err?.code == SyscallErrorCode.ecancelled) {
              stopReason = 'cancelled';
              break;
            }
            if (unreadImages.isNotEmpty &&
                err?.reason == 'VISION_NOT_SUPPORTED') {
              final failedModel =
                  (turnRes.ok ? turnRes.value!.turnResult.model?.canonicalId : null) ??
                  modelOverride ??
                  session.bootstrap.modelResolver.effectiveModelString();
              if (userMentions.isEmpty &&
                  botTurnCount == 0 &&
                  mentionQueue.isEmpty &&
                  !enqueuedFallbackParticipants) {
                enqueuedFallbackParticipants = true;
                for (final candidate in participants) {
                  if (!triedSpeakersInRound.contains(candidate.toLowerCase())) {
                    mentionQueue.add(candidate);
                  }
                }
              }
              if (mentionQueue.isNotEmpty || botTurnCount > 0) {
                // Keep `lastCommittedImageIndexByPersona[speaker]` unchanged ([D-1713], RV-002).
                lastSeenIndexByPersona[speaker] = transcript.length;
                final skipNotice = await store.append(
                  ChatTimelineEntry(
                    entryId: _nextEntryId('grp_sys'),
                    streamContextId: groupStreamContextId,
                    kind: ChatTimelineEntryKind.systemNotice,
                    timestampUtc: _clock().toUtc().toIso8601String(),
                    personaId: speaker,
                    text:
                        '@$speaker ($failedModel) は画像入力（Vision）非対応モデルのため発言をスキップしました (VISION_NOT_SUPPORTED)。',
                    cwd: normCwd,
                    metadata: <String, dynamic>{
                      'reason': 'VISION_NOT_SUPPORTED',
                      'personaId': speaker,
                      'model': failedModel,
                    },
                  ),
                );
                appendedEntries.add(skipNotice);
                transcript.add(skipNotice);
                _emit(
                  GroupChatEvent(
                    eventKind: 'system_notice',
                    agentHomeDir: normHome,
                    entry: skipNotice,
                    personaId: speaker,
                    botTurnCount: botTurnCount,
                    maxBotTurns: maxBotTurns,
                    timestampUtc: skipNotice.timestampUtc,
                  ),
                );
                continue;
              }
              fatalError = err;
              fatalPersonaId = speaker;
              fatalModelId = failedModel;
              stopReason = 'error';
              break;
            }
            fatalError = err;
            stopReason = 'error';
            break;
          }

          final replyText = turnRes.value!.turnResult.finalText.trim();
          final botEntry = await store.append(
            ChatTimelineEntry(
              entryId: _nextEntryId('grp_bot'),
              streamContextId: groupStreamContextId,
              kind: ChatTimelineEntryKind.botMessage,
              timestampUtc: _clock().toUtc().toIso8601String(),
              personaId: speaker,
              displayName:
                  session.bootstrap.personaManifest?.displayName ?? speaker,
              text: replyText,
              cwd: normCwd,
            ),
          );
          appendedEntries.add(botEntry);
          transcript.add(botEntry);
          botTurnCount += 1;
          lastSpeaker = speaker;
          lastSeenIndexByPersona[speaker] = transcript.length;
          lastCommittedImageIndexByPersona[speaker] = transcript.length;

          _emit(
            GroupChatEvent(
              eventKind: 'message_appended',
              agentHomeDir: normHome,
              entry: botEntry,
              personaId: speaker,
              botTurnCount: botTurnCount,
              maxBotTurns: maxBotTurns,
              timestampUtc: botEntry.timestampUtc,
            ),
          );

          final nextMentions = extractValidMentions(
            text: replyText,
            participants: participants,
            excludePersonaId: speaker,
          );
          for (final target in nextMentions) {
            mentionQueue.add(target);
          }

          if (participants.length <= 1) {
            stopReason = 'single_participant_completed';
            break;
          }
        } else {
          // Mention chain paused -> round-robin intent checks.
          final rrOrder = rotateParticipantsAfter(participants, lastSpeaker);
          if (rrOrder.isEmpty) {
            stopReason = 'single_participant_completed';
            break;
          }

          var someoneSpokeInRound = false;
          for (final candidate in rrOrder) {
            if (cancelSource.token.isCancelled || botTurnCount >= maxBotTurns) {
              break;
            }

            _emitSpeakingState(
              agentHomeDir: normHome,
              personaId: candidate,
              activity: 'checking_intent',
              botTurnCount: botTurnCount,
              maxBotTurns: maxBotTurns,
            );

            final openRes = await sessionManager.openOrRestoreSession(
              cwd: normCwd,
              agentHomeDir: normHome,
              personaId: candidate,
              contextId: groupStreamContextId,
              customizeConfig: customizeConfig,
            );
            if (!openRes.ok) {
              fatalError = openRes.error;
              stopReason = 'error';
              break;
            }
            final session = openRes.value!.session;
            round.currentSessionId = session.sessionId;

            final unseenStart = lastSeenIndexByPersona[candidate] ??
                (transcript.length > 10 ? transcript.length - 10 : 0);
            final unreadImages = await _collectUnreadImagesForPersona(
              session: session,
              personaId: candidate,
              transcript: transcript,
              lastCommittedImageIndexByPersona: lastCommittedImageIndexByPersona,
              blobStore: effectiveBlobStore,
            );
            final intentPrompt = AgentPrompts.buildGroupRoundRobinIntentPrompt(
              _formatTranscript(transcript.sublist(unseenStart)),
              candidatePersonaId: candidate,
              participants: participants,
            );

            final turnRes = await sessionManager.runPrompt(
              sessionId: session.sessionId,
              userInput: intentPrompt,
              userImages: unreadImages,
              explicitPriority: ExecutionPriority.high,
              modelOverride: modelOverride,
              reasoningEffortOverride: reasoningEffortOverride,
              hasReasoningEffortOverride: hasReasoningEffortOverride,
              cancelToken: cancelSource.token,
              suppressLeadingPassStream: true,
              customizeConfig: customizeConfig,
            );
            round.currentSessionId = null;

            if (!turnRes.ok || !turnRes.value!.turnResult.ok) {
              final err =
                  turnRes.ok ? turnRes.value!.turnResult.error : turnRes.error;
              if (cancelSource.token.isCancelled ||
                  err?.code == SyscallErrorCode.ecancelled) {
                stopReason = 'cancelled';
                break;
              }
              if (unreadImages.isNotEmpty &&
                  err?.reason == 'VISION_NOT_SUPPORTED') {
                // Non-consuming skip in `checking_intent`: do NOT advance
                // `lastCommittedImageIndexByPersona[candidate]` ([D-1713] §4.3, RV-002).
                lastSeenIndexByPersona[candidate] = transcript.length;
                _emitSpeakingState(
                  agentHomeDir: normHome,
                  personaId: candidate,
                  activity: 'skipped_vision_unsupported',
                  botTurnCount: botTurnCount,
                  maxBotTurns: maxBotTurns,
                );
                continue;
              }
              fatalError = err;
              stopReason = 'error';
              break;
            }

            final turnResult = turnRes.value!.turnResult;
            if (turnResult.suppressedPass) {
              // [PASS]: zero timeline writes, zero botTurnCount consumption, zero chunks emitted.
              // Keep `lastCommittedImageIndexByPersona[candidate]` unchanged because
              // `pcb.memory` rolled back to pre-turn state ([D-1713], RV-002).
              passCount += 1;
              lastSeenIndexByPersona[candidate] = transcript.length;
              _emitSpeakingState(
                agentHomeDir: normHome,
                personaId: candidate,
                activity: 'passed',
                botTurnCount: botTurnCount,
                maxBotTurns: maxBotTurns,
              );
              continue;
            }

            // Substantive contribution during round-robin check.
            final replyText = turnResult.finalText.trim();
            final botEntry = await store.append(
              ChatTimelineEntry(
                entryId: _nextEntryId('grp_bot'),
                streamContextId: groupStreamContextId,
                kind: ChatTimelineEntryKind.botMessage,
                timestampUtc: _clock().toUtc().toIso8601String(),
                personaId: candidate,
                displayName:
                    session.bootstrap.personaManifest?.displayName ?? candidate,
                text: replyText,
                cwd: normCwd,
              ),
            );
            appendedEntries.add(botEntry);
            transcript.add(botEntry);
            botTurnCount += 1;
            lastSpeaker = candidate;
            someoneSpokeInRound = true;
            lastSeenIndexByPersona[candidate] = transcript.length;
            lastCommittedImageIndexByPersona[candidate] = transcript.length;

            _emit(
              GroupChatEvent(
                eventKind: 'message_appended',
                agentHomeDir: normHome,
                entry: botEntry,
                personaId: candidate,
                botTurnCount: botTurnCount,
                maxBotTurns: maxBotTurns,
                timestampUtc: botEntry.timestampUtc,
              ),
            );

            final nextMentions = extractValidMentions(
              text: replyText,
              participants: participants,
              excludePersonaId: candidate,
            );
            for (final target in nextMentions) {
              mentionQueue.add(target);
            }
            break;
          }

          if (stopReason != null) {
            break;
          }
          if (!someoneSpokeInRound &&
              !cancelSource.token.isCancelled &&
              botTurnCount < maxBotTurns) {
            stopReason = 'converged_all_pass';
            break;
          }
        }
      }

      // Resolve terminal stop reason & persist system_notice when halted abnormally or by limit.
      if (stopReason == null) {
        if (cancelSource.token.isCancelled) {
          stopReason = 'cancelled';
        } else if (botTurnCount >= maxBotTurns) {
          stopReason = 'max_bot_turns_reached';
        } else {
          stopReason = 'converged_all_pass';
        }
      }

      if (stopReason == 'max_bot_turns_reached' ||
          stopReason == 'cancelled' ||
          stopReason == 'error') {
        final noticeText = switch (stopReason) {
          'max_bot_turns_reached' =>
            '発言上限 $maxBotTurns 回に到達したため議論を一時停止しました。',
          'cancelled' => 'グループ議論はユーザーにより停止されました。',
          _ =>
            'グループ議論中にエラーが発生したため安全停止しました: ${fatalError?.message ?? 'unknown error'}',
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
              'stopReason': stopReason,
              'botTurnCount': botTurnCount,
              'maxBotTurns': maxBotTurns,
              'errorReason': ?fatalError?.reason,
              'personaId': ?fatalPersonaId,
              'model': ?fatalModelId,
            },
          ),
        );
        appendedEntries.add(noticeEntry);
        _emit(
          GroupChatEvent(
            eventKind: 'system_notice',
            agentHomeDir: normHome,
            entry: noticeEntry,
            botTurnCount: botTurnCount,
            maxBotTurns: maxBotTurns,
            stopReason: stopReason,
            timestampUtc: noticeEntry.timestampUtc,
          ),
        );
      }

      return SyscallResult<GroupChatResult>.success(
        GroupChatResult(
          stopReason: stopReason,
          botTurnCount: botTurnCount,
          maxBotTurns: maxBotTurns,
          passCount: passCount,
          appendedEntries: appendedEntries,
          error: fatalError,
        ),
      );
    } finally {
      round.currentSessionId = null;
      _emitSpeakingState(
        agentHomeDir: normHome,
        personaId: null,
        activity: 'idle',
        botTurnCount: botTurnCount,
        maxBotTurns: maxBotTurns,
        stopReason: stopReason,
      );
      if (identical(_activeRoundsByHome[homeKey], round)) {
        _activeRoundsByHome.remove(homeKey);
      }
      if (!round.completion.isCompleted) {
        round.completion.complete();
      }
    }
  }

  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    for (final key in _activeRoundsByHome.keys.toList(growable: false)) {
      final active = _activeRoundsByHome[key];
      if (active != null) {
        active.cancelSource.cancel('GroupChatOrchestrator.dispose');
        if (active.currentSessionId != null) {
          sessionManager.cancelPrompt(
            active.currentSessionId!,
            'GroupChatOrchestrator.dispose',
          );
        }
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

  static String _homeKey(String agentHomeDir) {
    final normalized = p.normalize(p.absolute(agentHomeDir.trim()));
    return Platform.isWindows ? normalized.toLowerCase() : normalized;
  }
}
