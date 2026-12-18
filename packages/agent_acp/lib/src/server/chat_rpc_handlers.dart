import 'dart:math';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart';

import 'acp_rpc_params.dart';
import 'acp_rpc_router.dart';

/// Handles persistent chat history retrieval and `U-01` group chat orchestration RPCs ([D-1415], [D-1921]).
///
/// Covers: `_fm_agent_os/chat_history`, `_fm_agent_os/group_chat_send`,
/// and `_fm_agent_os/group_chat_cancel`.
class ChatRpcHandlers implements AcpRpcModule {
  const ChatRpcHandlers(this.host);

  final AcpServerHost host;

  @override
  void registerRoutes(AcpRpcRouter router) {
    router.registerRequest(AcpMethods.chatHistory, onChatHistory);
    router.registerRequest(AcpMethods.chatNewSession, onChatNewSession);
    router.registerRequest(AcpMethods.groupChatSend, onGroupChatSend);
    router.registerRequest(AcpMethods.groupChatCancel, onGroupChatCancel);
  }

  /// Loads persistent chat timeline entries for single (`chat:direct:<personaId>` or
  /// Mode A `chat:direct:mode_a`) or group (`chat:group`) streams ([D-1406], [D-1415]).
  Future<Map<String, dynamic>> onChatHistory(
    Map<String, dynamic> params,
  ) async {
    final reader = AcpRpcParams(params);
    final mode = (reader.optionalNonEmptyString('mode') ?? 'single')
        .toLowerCase();
    if (mode != 'single' && mode != 'group') {
      throw JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: unsupported mode "$mode". Expected "single" or "group".',
      );
    }
    final limit = reader.optionalInt(
      'limit',
      min: 1,
      max: 1000,
      defaultValue: ChatTimelineStore.defaultLimit,
    )!;

    final homeDir = await host.resolveOptionalAgentHomeDir(params);
    final explicitCwd = reader.optionalNonEmptyString('cwd');

    if (mode == 'group') {
      if (homeDir == null || homeDir.trim().isEmpty) {
        throw const JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'EINVAL: GROUP_CHAT_REQUIRES_BOT_HOME: Group chat history requires Bot Mode (--bot-home).',
          data: <String, dynamic>{
            'code': 'EINVAL',
            'reason': 'GROUP_CHAT_REQUIRES_BOT_HOME',
          },
        );
      }
      final store = ChatTimelineStore(stateRootDir: homeDir);
      final entries = await store.loadRecent(
        GroupChatOrchestrator.groupStreamContextId,
        limit: limit,
      );
      return <String, dynamic>{
        'streamContextId': GroupChatOrchestrator.groupStreamContextId,
        'mode': 'group',
        'personaId': null,
        'isGroupActive': host.groupChatOrchestrator.isDiscussionActive(homeDir),
        'entries': entries.map((e) => e.toJson()).toList(growable: false),
      };
    }

    // Single chat mode (Mode B/C or Mode A).
    if (homeDir != null && homeDir.trim().isNotEmpty) {
      final rawPersona =
          reader.optionalNonEmptyString('personaId') ?? 'default';
      final canonicalPersona =
          resolveExistingPersonaIdInBotHome(homeDir, rawPersona) ?? rawPersona;
      final streamContextId = ChatTimelineStore.resolveStreamContextId(
        isBotMode: true,
        personaId: canonicalPersona,
        contextId: 'chat:direct:$canonicalPersona',
      )!;
      final store = ChatTimelineStore(stateRootDir: homeDir);
      final entries = await store.loadRecent(streamContextId, limit: limit);
      return <String, dynamic>{
        'streamContextId': streamContextId,
        'mode': 'single',
        'personaId': canonicalPersona,
        'isGroupActive': host.groupChatOrchestrator.isDiscussionActive(homeDir),
        'entries': entries.map((e) => e.toJson()).toList(growable: false),
      };
    }

    // Mode A single chat (`chat:direct:mode_a` under `<cwd>/.agent_os/chat_timelines/`).
    final effectiveCwd = explicitCwd ?? host.activeWorkspaceCwd;
    if (effectiveCwd == null || effectiveCwd.trim().isEmpty) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: cwd or agentHomeDir is required to load chat history.',
      );
    }
    const modeAStreamId = 'chat:direct:mode_a';
    final store = ChatTimelineStore(stateRootDir: effectiveCwd);
    final entries = await store.loadRecent(modeAStreamId, limit: limit);
    return <String, dynamic>{
      'streamContextId': modeAStreamId,
      'mode': 'single',
      'personaId': 'mode_a',
      'isGroupActive': false,
      'entries': entries.map((e) => e.toJson()).toList(growable: false),
    };
  }

  /// Runs a `U-01` hybrid multi-persona group chat discussion round ([D-1407], [D-1415]).
  Future<Map<String, dynamic>> onGroupChatSend(
    Map<String, dynamic> params,
  ) async {
    final homeDir = await host.resolveRequiredAgentHomeDir(
      params,
      missingReason: 'GROUP_CHAT_REQUIRES_BOT_HOME',
    );
    final reader = AcpRpcParams(params);
    final cwd =
        reader.optionalNonEmptyString('cwd') ?? host.activeWorkspaceCwd ?? homeDir;
    final message = reader.optionalString(
          'message',
          trim: false,
          message: 'Invalid params: message must be a string.',
        ) ??
        '';
    final rawImagesParam = reader.optionalList(
      'images',
      message: 'Invalid params: images must be a list of image objects.',
    );
    final rawImages = <Map<String, dynamic>>[];
    if (rawImagesParam != null) {
      for (final item in rawImagesParam) {
        if (item is! Map) {
          throw const JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            'Invalid params: each images entry must be an object.',
          );
        }
        rawImages.add(Map<String, dynamic>.from(item));
      }
    }
    final maxBotTurns = reader.optionalInt(
      'maxBotTurns',
      defaultValue: GroupChatOrchestrator.defaultMaxBotTurns,
    )!;
    final defaultResponderPersonaId =
        reader.optionalNonEmptyString('defaultResponderPersonaId');
    final interrupt = reader.optionalBool('interrupt', defaultValue: false);
    final modelOverride = reader.optionalModelId(
      'modelOverride',
      rejectEmpty: true,
    );
    final parsedEffort = reader.optionalReasoningEffort(
      'reasoningEffortOverride',
      emptyAsNull: true,
      fieldName: 'reasoningEffortOverride',
    );
    final hasReasoningEffortOverride = parsedEffort != null;
    final reasoningEffortOverride = parsedEffort == null
        ? null
        : (parsedEffort.isExplicitDefault
            ? ReasoningEffort.defaultToken
            : parsedEffort.effort?.wireValue);

    final res = await host.groupChatOrchestrator.sendGroupMessage(
      cwd: cwd,
      agentHomeDir: homeDir,
      userText: message,
      rawImages: rawImages,
      maxBotTurns: maxBotTurns,
      defaultResponderPersonaId: defaultResponderPersonaId,
      interrupt: interrupt,
      modelOverride: modelOverride,
      reasoningEffortOverride: reasoningEffortOverride,
      hasReasoningEffortOverride: hasReasoningEffortOverride,
    );
    if (!res.ok) {
      throwSyscallRpcError(res.error!, mapEnoentToInvalidParams: true);
    }

    final result = res.value!;
    final now = (host.config.clock ?? DateTime.now)().toUtc();
    final rand = Random.secure()
        .nextInt(0xFFFF)
        .toRadixString(16)
        .padLeft(4, '0');
    final groupRunId = 'grp_${now.millisecondsSinceEpoch}_$rand';

    final speakers = result.appendedEntries
        .where(
          (e) =>
              e.kind == ChatTimelineEntryKind.botMessage &&
              e.personaId != null &&
              e.personaId!.isNotEmpty,
        )
        .map((e) => e.personaId!)
        .toList(growable: false);

    host.emitChatEventNotification(<String, dynamic>{
      'eventKind': 'group_round_finished',
      'agentHomeDir': homeDir,
      'streamContextId': GroupChatOrchestrator.groupStreamContextId,
      'groupRunId': groupRunId,
      'botTurnsExecuted': result.botTurnCount,
      'maxBotTurns': result.maxBotTurns,
      'stopReason': result.stopReason,
      'passCount': result.passCount,
      'speakers': speakers,
      if (result.error != null) 'error': result.error!.toJson(),
      'timestampUtc': now.toIso8601String(),
    });

    return <String, dynamic>{
      'ok': true,
      'groupRunId': groupRunId,
      'botTurnsExecuted': result.botTurnCount,
      'maxBotTurns': result.maxBotTurns,
      'stopReason': result.stopReason,
      'passCount': result.passCount,
      'speakers': speakers,
      if (result.error != null) 'error': result.error!.toJson(),
      'appendedEntries': result.appendedEntries
          .map((e) => e.toJson())
          .toList(growable: false),
    };
  }

  /// Starts a new chat session for 1on1, group chat, or Mode A by clearing the
  /// target timeline and session context ([D-2112]〜[D-2115], [D-2120]).
  Future<Map<String, dynamic>> onChatNewSession(
    Map<String, dynamic> params,
  ) async {
    final reader = AcpRpcParams(params);
    final mode = (reader.optionalNonEmptyString('mode') ?? 'single')
        .toLowerCase();
    if (mode != 'single' && mode != 'group') {
      throw JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: unsupported mode "$mode". Expected "single" or "group".',
      );
    }
    final homeDir = await host.resolveOptionalAgentHomeDir(params);

    if (mode == 'group') {
      if (homeDir == null || homeDir.trim().isEmpty) {
        throw const JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'EINVAL: GROUP_CHAT_REQUIRES_BOT_HOME: Group chat requires Bot Mode (--bot-home).',
          data: <String, dynamic>{
            'code': 'EINVAL',
            'reason': 'GROUP_CHAT_REQUIRES_BOT_HOME',
          },
        );
      }
      if (host.groupChatOrchestrator.isDiscussionActive(homeDir)) {
        throw const JsonRpcException(
          JsonRpcErrorCodes.serverError,
          'ECONFLICT: GROUP_CHAT_ALREADY_ACTIVE: A group discussion is already active.',
          data: <String, dynamic>{
            'code': 'ECONFLICT',
            'reason': 'GROUP_CHAT_ALREADY_ACTIVE',
          },
        );
      }
      final streamId = GroupChatOrchestrator.groupStreamContextId;
      final resetRes = await host.actorManager.resetChatSessions(
        stateRootDir: homeDir,
        contextId: streamId,
        allPersonas: true,
      );
      if (!resetRes.ok) {
        throwSyscallRpcError(
          resetRes.error!,
          mapEnoentToInvalidParams: true,
        );
      }
      final reset = resetRes.value!;
      await ChatTimelineStore(stateRootDir: homeDir).clearStream(streamId);
      for (final sid in reset.evictedSessionIds) {
        await host.removeSessionEntry(sid);
      }
      return <String, dynamic>{
        'ok': true,
        'mode': 'group',
        'personaId': null,
        'streamContextId': streamId,
        'evictedSessionIds': reset.evictedSessionIds,
        'deletedSnapshotCount': reset.deletedSnapshotCount,
        'clearedTimeline': true,
        'requiresPrimaryReopen': false,
      };
    }

    if (homeDir != null && homeDir.trim().isNotEmpty) {
      final rawPersona =
          reader.optionalNonEmptyString('personaId') ?? 'default';
      final persona =
          resolveExistingPersonaIdInBotHome(homeDir, rawPersona) ?? rawPersona;
      final streamId = ChatTimelineStore.resolveStreamContextId(
        isBotMode: true,
        personaId: persona,
        contextId: 'chat:direct:$persona',
      )!;
      final resetRes = await host.actorManager.resetChatSessions(
        stateRootDir: homeDir,
        contextId: streamId,
        personaId: persona,
      );
      if (!resetRes.ok) {
        throwSyscallRpcError(
          resetRes.error!,
          mapEnoentToInvalidParams: true,
        );
      }
      final reset = resetRes.value!;
      await ChatTimelineStore(stateRootDir: homeDir).clearStream(streamId);
      for (final sid in reset.evictedSessionIds) {
        await host.removeSessionEntry(sid);
      }
      return <String, dynamic>{
        'ok': true,
        'mode': 'single',
        'personaId': persona,
        'streamContextId': streamId,
        'evictedSessionIds': reset.evictedSessionIds,
        'deletedSnapshotCount': reset.deletedSnapshotCount,
        'clearedTimeline': true,
        'requiresPrimaryReopen': false,
      };
    }

    // Mode A single chat.
    final effectiveCwd =
        reader.optionalNonEmptyString('cwd') ?? host.activeWorkspaceCwd;
    if (effectiveCwd == null || effectiveCwd.trim().isEmpty) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'EINVAL: CHAT_HOME_OR_CWD_REQUIRED: cwd or active workspace is required.',
        data: <String, dynamic>{
          'code': 'EINVAL',
          'reason': 'CHAT_HOME_OR_CWD_REQUIRED',
        },
      );
    }
    final sessionId = reader.optionalNonEmptyString('sessionId');
    if (sessionId == null || sessionId.trim().isEmpty) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'EINVAL: CHAT_SESSION_ID_REQUIRED: sessionId is required in Mode A.',
        data: <String, dynamic>{
          'code': 'EINVAL',
          'reason': 'CHAT_SESSION_ID_REQUIRED',
        },
      );
    }
    final resetRes = await host.actorManager.resetChatSessionBySessionId(
      sessionId: sessionId.trim(),
      stateRootDir: effectiveCwd,
    );
    if (!resetRes.ok) {
      throwSyscallRpcError(
        resetRes.error!,
        mapEnoentToInvalidParams: true,
      );
    }
    final reset = resetRes.value!;
    const streamId = 'chat:direct:mode_a';
    await ChatTimelineStore(stateRootDir: effectiveCwd).clearStream(streamId);
    await host.removeSessionEntry(sessionId.trim());
    for (final sid in reset.evictedSessionIds) {
      if (sid != sessionId.trim()) {
        await host.removeSessionEntry(sid);
      }
    }
    return <String, dynamic>{
      'ok': true,
      'mode': 'single',
      'personaId': null,
      'streamContextId': streamId,
      'evictedSessionIds': reset.evictedSessionIds.isEmpty
          ? <String>[sessionId.trim()]
          : reset.evictedSessionIds,
      'deletedSnapshotCount': reset.deletedSnapshotCount,
      'clearedTimeline': true,
      'requiresPrimaryReopen': true,
    };
  }

  /// Cooperatively cancels any active group chat discussion for the active Bot Home ([D-1415]).
  Future<Map<String, dynamic>> onGroupChatCancel(
    Map<String, dynamic> params,
  ) async {
    final homeDir = await host.resolveRequiredAgentHomeDir(
      params,
      missingReason: 'GROUP_CHAT_REQUIRES_BOT_HOME',
    );
    final cancelled =
        host.groupChatOrchestrator.cancelActiveDiscussion(homeDir);
    return <String, dynamic>{
      'ok': true,
      'cancelled': cancelled,
    };
  }
}
