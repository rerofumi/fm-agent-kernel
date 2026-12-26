import 'package:agent_wire/agent_wire.dart';

import 'cli_attachment_manager.dart';
import 'cli_permission_and_stdin.dart';
import 'cli_session_renderer.dart';

/// Unified executor for 1:1 prompt turns (`session/prompt`), group chat turns
/// (`_fm_agent_os/group_chat_send`), and `/answer` resume turns
/// (`_fm_agent_os/session_resume`) ([D-1922]).
class CliTurnExecutor {
  const CliTurnExecutor({
    required this.out,
    required this.peer,
    required this.state,
    required this.renderer,
    required this.permissionHandler,
    required this.attachmentManager,
    required this.attachMidTurnHandler,
    this.stdinRouter,
  });

  final StringSink out;
  final JsonRpcPeer peer;
  final CliSessionState state;
  final CliSessionRenderer renderer;
  final CliPermissionHandler permissionHandler;
  final CliAttachmentManager attachmentManager;
  final void Function(StdinLineRouter? router) attachMidTurnHandler;
  final StdinLineRouter? stdinRouter;

  /// Dispatches a normal user turn (1:1 or group chat depending on [state.targetKind]).
  Future<CliLineAction> executePromptTurn(String message) async {
    if (state.targetKind == CliTargetKind.group) {
      return executeGroupChatTurn(message);
    }

    renderer.resetTurnDisplay();
    state.turnActive = true;
    attachMidTurnHandler(stdinRouter);

    try {
      final imagePayload = await attachmentManager.buildImagePayload();
      final payloadError = imagePayload.error;
      if (payloadError != null) {
        renderer.finishTurnDisplay();
        out.writeln('[Attach Error] $payloadError');
        return const CliLineAction(failed: true);
      }
      final blocks = <Map<String, dynamic>>[
        if (message.isNotEmpty)
          <String, dynamic>{
            'type': 'text',
            'text': message,
          },
        ...imagePayload.blocks,
      ];
      if (blocks.isEmpty) {
        renderer.finishTurnDisplay();
        out.writeln(
          '[Attach Error] (EINVAL: EMPTY_MESSAGE) Message or image is required.',
        );
        return const CliLineAction(failed: true);
      }
      final raw = await peer.sendRequest(
        AcpMethods.sessionPrompt,
        <String, dynamic>{
          'sessionId': state.sessionId,
          'prompt': blocks,
        },
      );
      state.attachments.clear();
      renderer.finishTurnDisplay();
      return _finalizeSingleOrResumeTurn(cliAsStringMap(raw));
    } on JsonRpcException catch (e) {
      renderer.finishTurnDisplay();
      out.writeln('[Prompt Error ${e.code}] ${e.message}');
      return const CliLineAction(failed: true);
    } finally {
      state.turnActive = false;
      permissionHandler.clearPendingPermissionWait();
      stdinRouter?.setMidTurnCommandHandler(null);
    }
  }

  /// Dispatches a Bot-mode group chat turn via `_fm_agent_os/group_chat_send`.
  Future<CliLineAction> executeGroupChatTurn(String message) async {
    renderer.resetTurnDisplay();
    state.turnActive = true;
    state.groupTurnActive = true;
    attachMidTurnHandler(stdinRouter);

    try {
      final imagePayload = await attachmentManager.buildImagePayload();
      final payloadError = imagePayload.error;
      if (payloadError != null) {
        renderer.finishTurnDisplay();
        out.writeln('[Attach Error] $payloadError');
        return const CliLineAction(failed: true);
      }
      final raw = await peer.sendRequest(
        AcpMethods.groupChatSend,
        <String, dynamic>{
          if (state.sessionId != null) 'sessionId': state.sessionId,
          if (state.agentHomeDir != null) 'agentHomeDir': state.agentHomeDir,
          'cwd': state.cwd,
          'message': message,
          'protocol': state.groupProtocol,
          if (imagePayload.blocks.isNotEmpty)
            'images': <Map<String, dynamic>>[
              for (final b in imagePayload.blocks)
                <String, dynamic>{
                  'mimeType': b['mimeType'],
                  'data': b['data'],
                },
            ],
        },
      );
      state.attachments.clear();
      renderer.finishTurnDisplay();
      final map = cliAsStringMap(raw);

      if (!renderer.renderedAnyGroupBotOutputInTurn) {
        final appended = map['appendedEntries'];
        if (appended is List) {
          for (final item in appended) {
            final entry = cliAsStringMap(item);
            if (entry['kind'] == 'bot_message') {
              final pId = (entry['personaId'] as String?) ?? 'bot';
              final text = (entry['text'] as String?) ?? '';
              out.writeln('[@$pId] $text');
            }
          }
        }
      }

      final stopReason = (map['stopReason'] as String?) ?? 'unknown';
      final speakers = map['speakers'] is List
          ? (map['speakers'] as List)
              .map((e) => e.toString())
              .toList(growable: false)
          : const <String>[];
      if (!state.quiet) {
        out.writeln(
          '[Group Round] protocol=${map['protocol'] ?? state.groupProtocol} '
          'turns=${map['botTurnsExecuted'] ?? 0}/${map['maxBotTurns'] ?? 6} '
          'pass=${map['passCount'] ?? 0} '
          'stopReason=$stopReason '
          'speakers=[${speakers.join(', ')}]',
        );
      }
      return CliLineAction(failed: stopReason == 'error');
    } on JsonRpcException catch (e) {
      renderer.finishTurnDisplay();
      out.writeln('[Group Chat Error ${e.code}] ${e.message}');
      return const CliLineAction(failed: true);
    } finally {
      state.groupTurnActive = false;
      state.turnActive = false;
      permissionHandler.clearPendingPermissionWait();
      stdinRouter?.setMidTurnCommandHandler(null);
    }
  }

  /// Dispatches a `/answer` resume turn via `_fm_agent_os/session_resume` ([D-1613] §2.4).
  Future<CliLineAction> executeResumeTurn(String answerText) async {
    renderer.resetTurnDisplay();
    state.turnActive = true;
    attachMidTurnHandler(stdinRouter);

    try {
      final raw = await peer.sendRequest(
        AcpMethods.sessionResume,
        <String, dynamic>{
          'cwd': state.cwd,
          if (state.agentHomeDir != null) 'agentHomeDir': state.agentHomeDir,
          if (state.sessionId != null) 'sessionId': state.sessionId,
          if (state.activeDirectPersonaId != null)
            'personaId': state.activeDirectPersonaId,
          if (state.activeContextId != null) 'contextId': state.activeContextId,
          'answerText': answerText,
        },
      );
      renderer.finishTurnDisplay();
      final map = cliAsStringMap(raw);
      if (map['sessionId'] is String) {
        state.sessionId = map['sessionId'] as String;
      }
      return _finalizeSingleOrResumeTurn(map);
    } on JsonRpcException catch (e) {
      renderer.finishTurnDisplay();
      out.writeln('[Answer Error ${e.code}] ${e.message}');
      return const CliLineAction(failed: true);
    } finally {
      state.turnActive = false;
      permissionHandler.clearPendingPermissionWait();
      stdinRouter?.setMidTurnCommandHandler(null);
    }
  }

  CliLineAction _finalizeSingleOrResumeTurn(Map<String, dynamic> map) {
    final stopReason = (map['stopReason'] as String?) ?? 'end_turn';
    final meta = cliAsStringMap(map['_meta']);
    final summary = cliAsStringMap(meta[AcpMetaKeys.turnSummary]);
    state.applyTurnSummary(summary);
    if (summary['suspended'] == true) {
      renderer.writeSuspendedSummary(summary);
    }
    if (stopReason != 'end_turn') {
      renderer.writeTurnEndedSummary(stopReason, summary);
    }
    final ok = (summary['ok'] as bool?) ?? (stopReason == 'end_turn');
    return CliLineAction(failed: !ok);
  }
}
