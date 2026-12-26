import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart';

import 'acp_rpc_params.dart';
import 'acp_rpc_router.dart';

/// Handles persistent chat history retrieval and session reset RPCs ([D-1415], [D-1921], [D-2703]).
///
/// Covers: `_fm_agent_os/chat_history` and `_fm_agent_os/chat_new_session`.
/// Group chat execution (`_fm_agent_os/group_chat_send`, `_fm_agent_os/group_chat_cancel`)
/// is owned by the Ring 1 `ConferenceSystemService`.
class ChatRpcHandlers implements AcpRpcModule {
  const ChatRpcHandlers(this.host);

  final AcpServerHost host;

  @override
  void registerRoutes(AcpRpcRouter router) {
    router.registerRequest(AcpMethods.chatHistory, onChatHistory);
    router.registerRequest(AcpMethods.chatNewSession, onChatNewSession);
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
      final delegate = host.groupChatRpcDelegate;
      if (delegate == null) {
        throwConferenceServiceNotMountedError();
      }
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
        ChatTimelineStore.groupStreamContextId,
        limit: limit,
      );
      return <String, dynamic>{
        'streamContextId': ChatTimelineStore.groupStreamContextId,
        'mode': 'group',
        'personaId': null,
        'isGroupActive': delegate.isGroupDiscussionActive(homeDir),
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
        'isGroupActive':
            host.groupChatRpcDelegate?.isGroupDiscussionActive(homeDir) ??
                false,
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

  /// Starts a new chat session for 1on1, group chat, or Mode A by clearing the
  /// target timeline and session context ([D-2112]〜[D-2115], [D-2120], [D-2703]).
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
      final delegate = host.groupChatRpcDelegate;
      if (delegate == null) {
        throwConferenceServiceNotMountedError();
      }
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
      if (delegate.isGroupDiscussionActive(homeDir)) {
        throw const JsonRpcException(
          JsonRpcErrorCodes.serverError,
          'ECONFLICT: GROUP_CHAT_ALREADY_ACTIVE: A group discussion is already active.',
          data: <String, dynamic>{
            'code': 'ECONFLICT',
            'reason': 'GROUP_CHAT_ALREADY_ACTIVE',
          },
        );
      }
      const streamId = ChatTimelineStore.groupStreamContextId;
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
      await delegate.onGroupChatSessionReset(homeDir);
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
}
