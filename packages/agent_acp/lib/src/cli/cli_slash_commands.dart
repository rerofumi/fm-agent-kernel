import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:path/path.dart' as p;

import 'cli_bot_persona_workspace_commands.dart';
import 'cli_kanban_and_board_commands.dart';
import 'cli_permission_and_stdin.dart';
import 'cli_session_renderer.dart';
import 'context_inspect_formatter.dart';

/// Parses and executes all ACP CLI slash commands over JSON-RPC
/// ([D-1324], [D-1606], [D-1612], [D-1613]).
class CliSlashCommandHandler {
  CliSlashCommandHandler({
    required this.out,
    required this.peer,
    required this.state,
    required this.renderer,
    required this.permissionHandler,
    this.stdinRouter,
  })  : _botPersonaWorkspace = CliBotPersonaWorkspaceCommands(
          out: out,
          peer: peer,
          state: state,
        ),
        _kanbanAndBoard = CliKanbanAndBoardCommands(
          out: out,
          peer: peer,
          state: state,
        );

  final StringSink out;
  final JsonRpcPeer peer;
  final CliSessionState state;
  final CliSessionRenderer renderer;
  final CliPermissionHandler permissionHandler;
  final StdinLineRouter? stdinRouter;

  final CliBotPersonaWorkspaceCommands _botPersonaWorkspace;
  final CliKanbanAndBoardCommands _kanbanAndBoard;

  static final RegExp _taskOrCardIdPattern = RegExp(r'^[a-zA-Z0-9_-]{1,48}$');
  static const Set<String> _botOnlyCommands = <String>{
    '/use',
    '/personas',
    '/kanban',
    '/board',
  };

  /// Returns `true` if [cmd] is a mid-turn control command (`/pause`, `/resume`, `/kill`, `/ps`, etc.).
  static bool isMidTurnControlCommand(String cmd) {
    return cmd == '/pause' ||
        cmd == '/stop' ||
        cmd == '/resume' ||
        cmd.startsWith('/resume ') ||
        cmd == '/cont' ||
        cmd.startsWith('/cont ') ||
        cmd == '/kill' ||
        cmd.startsWith('/kill ') ||
        cmd == '/ps';
  }

  /// Attaches the shared mid-turn control handler (`/cancel`, `/pause`, `/resume`,
  /// `/kill`, `/ps`) to [router] for `session/prompt`, `group_chat_send`, and
  /// `/answer` (`session_resume`) turns ([D-1605] §5.2, [D-1613] §2.4).
  void attachMidTurnHandler(StdinLineRouter? router) {
    router?.setMidTurnCommandHandler((cmdLine) {
      final cmdTrimmed = cmdLine.trim();
      if (cmdTrimmed == '/cancel') {
        if (state.groupTurnActive) {
          unawaited(
            peer
                .sendRequest(
                  '_fm_agent_os/group_chat_cancel',
                  <String, dynamic>{
                    if (state.sessionId != null) 'sessionId': state.sessionId,
                    if (state.agentHomeDir != null)
                      'agentHomeDir': state.agentHomeDir,
                  },
                )
                .catchError((_) => null),
          );
          permissionHandler.clearPendingPermissionWait();
          out.writeln('[Cancel] Sent group_chat_cancel.');
          return true;
        }
        peer.sendNotification('session/cancel', <String, dynamic>{
          'sessionId': state.sessionId,
        });
        permissionHandler.clearPendingPermissionWait();
        out.writeln('[Cancel] Sent session/cancel.');
        return true;
      }
      if (isMidTurnControlCommand(cmdTrimmed)) {
        unawaited(tryHandleSignalOrPsCommand(cmdTrimmed));
        return true;
      }
      return false;
    });
  }

  /// Dispatches [trimmed] if it begins with `/`; returns `null` only for normal
  /// non-slash prompt lines. Unknown `/` commands fail closed with `failed: true`
  /// and zero LLM requests ([D-1606], [D-1612]).
  Future<CliLineAction?> tryHandle(String trimmed) async {
    if (!trimmed.startsWith('/')) {
      return null;
    }

    final cmdToken = trimmed.split(RegExp(r'\s+')).first;

    if (trimmed == '/quit' || trimmed == '/exit') {
      return const CliLineAction(shouldQuit: true);
    }

    if (trimmed == '/help') {
      _writeModeHelp();
      return const CliLineAction();
    }

    if (trimmed == '/attach' || trimmed.startsWith('/attach ')) {
      return _handleAttachCommand(trimmed);
    }

    if (trimmed == '/attachments') {
      return _handleAttachmentsCommand();
    }

    if (trimmed == '/detach' || trimmed.startsWith('/detach ')) {
      return _handleDetachCommand(trimmed);
    }

    if (trimmed == '/send') {
      if (state.attachments.isEmpty) {
        out.writeln(
          '[Attach Error] (EINVAL: NO_ATTACHMENTS) No images attached. Use /attach <path> first.',
        );
        return const CliLineAction(failed: true);
      }
      return const CliLineAction(sendAttachmentsOnly: true);
    }

    if (!state.isBotMode && _botOnlyCommands.contains(cmdToken)) {
      out.writeln(
        '[Mode Error] Command "$cmdToken" is only available in Multi-Persona Bot mode (launch in a Bot Home repository or pass --bot-home <dir>).',
      );
      return const CliLineAction(failed: true);
    }

    if (cmdToken == '/use') {
      return _botPersonaWorkspace.handleUse(trimmed);
    }

    if (cmdToken == '/personas') {
      return _botPersonaWorkspace.handlePersonas(trimmed);
    }

    if (cmdToken == '/history') {
      return _botPersonaWorkspace.handleHistory(trimmed);
    }

    if (cmdToken == '/workspace') {
      return _botPersonaWorkspace.handleWorkspace(trimmed);
    }

    if (cmdToken == '/kanban') {
      return _kanbanAndBoard.handleKanban(trimmed);
    }

    if (cmdToken == '/board') {
      return _kanbanAndBoard.handleBoard(trimmed);
    }

    if (cmdToken == '/rpc') {
      return _handleRpcCommand(trimmed);
    }

    if (trimmed == '/model' || trimmed == '/models') {
      out.writeln('Current model: ${state.currentModel ?? '(unset)'}');
      out.writeln('Available models:');
      for (final opt in state.modelOptions) {
        final marker = opt['value'] == state.currentModel ? '*' : ' ';
        out.writeln('  $marker ${opt['value']} (${opt['name']})');
      }
      return const CliLineAction();
    }

    if (trimmed.startsWith('/model ')) {
      final target = trimmed.substring('/model '.length).trim();
      try {
        final raw = await peer.sendRequest(
          'session/set_config_option',
          <String, dynamic>{
            'sessionId': state.sessionId,
            'configId': 'model',
            'value': target,
          },
        );
        final map = cliAsStringMap(raw);
        state.updateConfigOptions(map['configOptions']);
        out.writeln('[Model] Switched to ${state.currentModel}');
        return const CliLineAction();
      } on JsonRpcException catch (e) {
        out.writeln('[Model Error] (${e.code}) ${e.message}');
        return const CliLineAction(failed: true);
      }
    }

    if (trimmed == '/effort' ||
        trimmed == '/reasoning' ||
        trimmed.startsWith('/effort ') ||
        trimmed.startsWith('/reasoning ')) {
      return _handleEffortCommand(trimmed);
    }

    if (trimmed == '/permission' || trimmed.startsWith('/permission ')) {
      if (trimmed == '/permission') {
        out.writeln(
          'Current permission policy: ${permissionHandler.policy.rawSpec}',
        );
        return const CliLineAction();
      }
      final spec = trimmed.substring('/permission '.length).trim();
      try {
        permissionHandler.policy = CliPermissionPolicy.parse(spec);
        out.writeln(
          '[Permission] Policy set to ${permissionHandler.policy.rawSpec}',
        );
        return const CliLineAction();
      } on FormatException catch (e) {
        out.writeln('[Permission Error] ${e.message}');
        return const CliLineAction(failed: true);
      }
    }

    if (trimmed == '/rollback' || trimmed.startsWith('/rollback ')) {
      return _handleRollbackCommand(trimmed);
    }

    if (trimmed == '/status') {
      return _handleStatusCommand();
    }

    if (trimmed == '/cancel') {
      if (state.groupTurnActive || state.targetKind == CliTargetKind.group) {
        try {
          await peer.sendRequest(
            '_fm_agent_os/group_chat_cancel',
            <String, dynamic>{
              if (state.sessionId != null) 'sessionId': state.sessionId,
              if (state.agentHomeDir != null)
                'agentHomeDir': state.agentHomeDir,
            },
          );
        } on Object {
          // Best-effort cancel when no group round is active.
        }
        permissionHandler.clearPendingPermissionWait();
        out.writeln('[Cancel] Sent group_chat_cancel.');
        return const CliLineAction();
      }
      peer.sendNotification('session/cancel', <String, dynamic>{
        'sessionId': state.sessionId,
      });
      permissionHandler.clearPendingPermissionWait();
      out.writeln('[Cancel] Sent session/cancel.');
      return const CliLineAction();
    }

    final signalOrPs = await tryHandleSignalOrPsCommand(trimmed);
    if (signalOrPs != null) {
      return signalOrPs;
    }

    if (trimmed == '/stack' || trimmed.startsWith('/stack ')) {
      return _handleStackCommand(trimmed);
    }

    if (trimmed == '/diff' || trimmed.startsWith('/diff ')) {
      return _handleDiffCommand(trimmed);
    }

    if (trimmed == '/context' || trimmed.startsWith('/context ')) {
      return _handleContextCommand(trimmed);
    }

    if (trimmed == '/reload') {
      return _handleReloadCommand();
    }

    if (trimmed == '/skills') {
      return _handleSkillsCommand();
    }

    if (trimmed == '/growth') {
      return _handleGrowthCommand();
    }

    if (trimmed == '/reflect' || trimmed.startsWith('/reflect ')) {
      return _handleReflectCommand(trimmed);
    }

    if (trimmed == '/answer' || trimmed.startsWith('/answer ')) {
      return _handleAnswerCommand(trimmed);
    }

    // Fail-closed: never fall through to LLM dispatch for any unknown `/` input ([D-1612]).
    out.writeln(
      '[Command Error] Unknown slash command "$cmdToken" (type /help for available commands).',
    );
    return const CliLineAction(failed: true);
  }

  /// Handles `/attach <path>` ([D-002], [D-003], [D-010]).
  Future<CliLineAction> _handleAttachCommand(String trimmed) async {
    final rawArg = trimmed.substring('/attach'.length).trim();
    if (rawArg.isEmpty) {
      out.writeln(
        '[Attach Error] (EINVAL: MISSING_PATH) Usage: /attach <path>',
      );
      return const CliLineAction(failed: true);
    }
    var rawPath = rawArg;
    if (rawPath.length >= 2) {
      final first = rawPath[0];
      final last = rawPath[rawPath.length - 1];
      if (first == last && (first == '"' || first == "'")) {
        rawPath = rawPath.substring(1, rawPath.length - 1);
      }
    }
    if (rawPath.isEmpty ||
        rawPath.contains('"') ||
        rawPath.startsWith("'") ||
        rawPath.endsWith("'")) {
      out.writeln(
        '[Attach Error] (EINVAL: INVALID_PATH) Invalid image path: $rawArg',
      );
      return const CliLineAction(failed: true);
    }
    final resolved = p.normalize(p.absolute(rawPath));
    final maxImages = InlineImageIngestor.maxImagesPerTurn;
    if (state.attachments.length >= maxImages) {
      out.writeln(
        '[Attach Error] (EINVAL: TOO_MANY_IMAGES) At most $maxImages images may be attached per turn (${state.attachments.length} already attached).',
      );
      return const CliLineAction(failed: true);
    }
    if (FileSystemEntity.typeSync(resolved) != FileSystemEntityType.file) {
      out.writeln(
        '[Attach Error] (ENOENT: FILE_NOT_FOUND) Image file does not exist or is not a regular file: $resolved',
      );
      return const CliLineAction(failed: true);
    }
    int byteLength;
    try {
      byteLength = File(resolved).lengthSync();
    } on FileSystemException {
      out.writeln(
        '[Attach Error] (EIO: FILE_UNREADABLE) Cannot read image file: $resolved',
      );
      return const CliLineAction(failed: true);
    }
    if (byteLength == 0) {
      out.writeln(
        '[Attach Error] (EINVAL: EMPTY_FILE) Image file is empty: $resolved',
      );
      return const CliLineAction(failed: true);
    }
    if (byteLength > InlineImageIngestor.maxDecodedBytesPerImage) {
      out.writeln(
        '[Attach Error] (EINVAL: IMAGE_TOO_LARGE) Image is $byteLength bytes; per-image limit is ${InlineImageIngestor.maxDecodedBytesPerImage} bytes.',
      );
      return const CliLineAction(failed: true);
    }
    final ext = _attachmentExtension(resolved);
    final mimeType = _attachmentMimeForExtension(ext);
    if (mimeType == null ||
        !ImageAttachmentRef.allowedMimeTypes.contains(mimeType)) {
      final shownExt = ext.isEmpty ? '(none)' : '.$ext';
      out.writeln(
        '[Attach Error] (EINVAL: INVALID_IMAGE_FORMAT) Unsupported image extension "$shownExt". Supported: .png, .jpg, .jpeg, .webp',
      );
      return const CliLineAction(failed: true);
    }
    final totalWithNew = state.attachments.fold<int>(
          0,
          (sum, a) => sum + a.byteLength,
        ) +
        byteLength;
    if (totalWithNew > InlineImageIngestor.maxTotalDecodedBytesPerTurn) {
      out.writeln(
        '[Attach Error] (EINVAL: TURN_IMAGE_BYTES_EXCEEDED) Total attached bytes would be $totalWithNew; per-turn limit is ${InlineImageIngestor.maxTotalDecodedBytesPerTurn} bytes.',
      );
      return const CliLineAction(failed: true);
    }
    try {
      final handle = File(resolved).openSync();
      handle.closeSync();
    } on FileSystemException {
      out.writeln(
        '[Attach Error] (EACCES: FILE_UNREADABLE) Cannot read image file: $resolved',
      );
      return const CliLineAction(failed: true);
    }
    state.attachments.add(
      CliAttachment(
        path: resolved,
        mimeType: mimeType,
        byteLength: byteLength,
      ),
    );
    out.writeln(
      '[Attach] Added ${p.basename(resolved)} ($mimeType, $byteLength bytes). Attached ${state.attachments.length}/$maxImages.',
    );
    return const CliLineAction();
  }

  String _attachmentExtension(String resolvedPath) {
    final base = p.basename(resolvedPath);
    final dot = base.lastIndexOf('.');
    if (dot <= 0) {
      return '';
    }
    return base.substring(dot + 1).toLowerCase();
  }

  String? _attachmentMimeForExtension(String ext) {
    switch (ext) {
      case 'png':
        return 'image/png';
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      case 'webp':
        return 'image/webp';
      default:
        return null;
    }
  }

  /// Handles `/attachments` ([D-004]).
  CliLineAction _handleAttachmentsCommand() {
    if (state.attachments.isEmpty) {
      out.writeln('[Attachments] No images attached.');
      return const CliLineAction();
    }
    out.writeln(
      '[Attachments] ${state.attachments.length}/${InlineImageIngestor.maxImagesPerTurn}',
    );
    for (var i = 0; i < state.attachments.length; i++) {
      final attachment = state.attachments[i];
      out.writeln(
        '  ${i + 1}. ${attachment.path} (${attachment.mimeType}, ${attachment.byteLength} bytes)',
      );
    }
    return const CliLineAction();
  }

  /// Handles `/detach` and `/detach <index>` ([D-004]).
  CliLineAction _handleDetachCommand(String trimmed) {
    final arg = trimmed.substring('/detach'.length).trim();
    if (arg.isEmpty) {
      if (state.attachments.isEmpty) {
        out.writeln('[Attach] No attachments to clear.');
        return const CliLineAction();
      }
      final cleared = state.attachments.length;
      state.attachments.clear();
      out.writeln('[Attach] Cleared $cleared attachment(s).');
      return const CliLineAction();
    }
    final tokens = arg.split(RegExp(r'\s+'));
    if (tokens.length != 1) {
      out.writeln(
        '[Attach Error] (EINVAL: INVALID_INDEX) Usage: /detach [index]',
      );
      return const CliLineAction(failed: true);
    }
    final index = int.tryParse(tokens.first);
    if (index == null) {
      out.writeln(
        '[Attach Error] (EINVAL: INVALID_INDEX) Usage: /detach [index]',
      );
      return const CliLineAction(failed: true);
    }
    if (index < 1 || index > state.attachments.length) {
      out.writeln(
        '[Attach Error] (EINVAL: INVALID_INDEX) Attachment index $index is out of range (1..${state.attachments.length}).',
      );
      return const CliLineAction(failed: true);
    }
    final removed = state.attachments.removeAt(index - 1);
    out.writeln(
      '[Attach] Removed ${removed.path}. Attached ${state.attachments.length}/${InlineImageIngestor.maxImagesPerTurn}.',
    );
    return const CliLineAction();
  }

  void _writeModeHelp() {
    if (!state.isBotMode) {
      out.writeln('[Single Agent Mode (mode_a) Commands]');
      out.writeln(
        '  Session & Model : /model [<provider>/<model>|default] | /models | /effort [<level|default>] | /status | /history [--limit <n>] | /answer <text>',
      );
      out.writeln(
        '  VCS & Stack     : /diff [--rev <rev>|--task <id>|<revOrTaskId>] | /rollback [opId] | /stack list|create|edit|sync',
      );
      out.writeln(
        '  Workspace & Ctx : /workspace [status|browse [path]|switch <cwd> ...] | /context [--json] | /reload | /skills',
      );
      out.writeln(
        '  Attachments     : /attach <path> | /attachments | /detach [index] | /send',
      );
      out.writeln(
        '  Process & Debug : /ps | /pause | /resume [msg] | /kill [pid] | /cancel | /permission [<policy>] | /rpc <method> [json|--file <path>] | /help | /quit',
      );
      return;
    }

    out.writeln('[Multi-Persona Bot Mode (mode_b / mode_c) Commands]');
    out.writeln(
      '  Target & Chat   : /use [group|<personaId>|@<personaId>] | /personas [list|inspect <id>] | /history [group|single [<id>]] [--limit <n>] | /answer <text>',
    );
    out.writeln(
      '  Kanban & Board  : /kanban list|show|create|update|transition|next|answer|continue|review|integrate|archive|delete|plan-squash | /board list|read|append|active',
    );
    out.writeln(
      '  Session & Model : /model [<provider>/<model>|default] | /models | /effort [<level|default>] | /status',
    );
    out.writeln(
      '  Growth & Ctx    : /context [--json] | /reload | /skills | /growth | /reflect [wait|--no-wait] [--persona <id>]',
    );
    out.writeln(
      '  Workspace & VCS : /workspace [status|browse [path]|switch <cwd> ...] | /diff [--rev <rev>|--task <id>|<revOrTaskId>] | /rollback [opId] | /stack list|create|edit|sync',
    );
    out.writeln(
      '  Attachments     : /attach <path> | /attachments | /detach [index] | /send',
    );
    out.writeln(
      '  Process & Debug : /ps | /pause | /resume [msg] | /kill [pid] | /cancel | /permission [<policy>] | /rpc <method> [json|--file <path>] | /help | /quit',
    );
  }

  /// Handles `/pause`, `/stop`, `/resume`, `/cont`, `/kill`, and `/ps`.
  Future<CliLineAction?> tryHandleSignalOrPsCommand(String trimmed) async {
    if (trimmed == '/pause' || trimmed == '/stop') {
      try {
        await peer.sendRequest('_fm_agent_os/signal', <String, dynamic>{
          'sessionId': state.sessionId,
          'signal': 'SIGSTOP',
        });
        out.writeln('[Signal] Sent SIGSTOP.');
        return const CliLineAction();
      } on JsonRpcException catch (e) {
        out.writeln('[Signal Error] (${e.code}) ${e.message}');
        return const CliLineAction(failed: true);
      }
    }

    if (trimmed == '/resume' ||
        trimmed.startsWith('/resume ') ||
        trimmed == '/cont' ||
        trimmed.startsWith('/cont ')) {
      final prefix = trimmed.startsWith('/resume') ? '/resume' : '/cont';
      final msg = trimmed.length > prefix.length
          ? trimmed.substring(prefix.length).trim()
          : '';
      try {
        await peer.sendRequest('_fm_agent_os/signal', <String, dynamic>{
          'sessionId': state.sessionId,
          'signal': 'SIGCONT',
          if (msg.isNotEmpty) 'constraintMessage': msg,
        });
        out.writeln('[Signal] Sent SIGCONT.');
        return const CliLineAction();
      } on JsonRpcException catch (e) {
        out.writeln('[Signal Error] (${e.code}) ${e.message}');
        return const CliLineAction(failed: true);
      }
    }

    if (trimmed == '/kill' || trimmed.startsWith('/kill ')) {
      final arg = trimmed == '/kill'
          ? ''
          : trimmed.substring('/kill '.length).trim();
      int? targetPid;
      if (arg.isNotEmpty) {
        targetPid = int.tryParse(arg);
        if (targetPid == null || targetPid < 1) {
          out.writeln('[Kill Error] Invalid pid "$arg".');
          return const CliLineAction(failed: true);
        }
      }
      try {
        final raw =
            await peer.sendRequest('_fm_agent_os/signal', <String, dynamic>{
          'sessionId': state.sessionId,
          'signal': 'SIGKILL',
          'pid': ?targetPid,
        });
        final map = cliAsStringMap(raw);
        out.writeln(
          '[Signal] Sent SIGKILL (affectedPids=${map['affectedPids']}).',
        );
        return const CliLineAction();
      } on JsonRpcException catch (e) {
        out.writeln('[Signal Error] (${e.code}) ${e.message}');
        return const CliLineAction(failed: true);
      }
    }

    if (trimmed == '/ps') {
      try {
        final raw =
            await peer.sendRequest('_fm_agent_os/processes', <String, dynamic>{
          'sessionId': state.sessionId,
        });
        renderer.writeProcessesSnapshot(cliAsStringMap(raw));
        return const CliLineAction();
      } on JsonRpcException catch (e) {
        out.writeln('[PS Error] (${e.code}) ${e.message}');
        return const CliLineAction(failed: true);
      }
    }

    return null;
  }

  /// Handles `/rpc <method> [<jsonObject> | --file <jsonFilePath>] [--timeout-ms <ms>]` ([D-1612]).
  Future<CliLineAction> _handleRpcCommand(String trimmed) async {
    final rest = trimmed.length > '/rpc'.length
        ? trimmed.substring('/rpc'.length).trim()
        : '';
    if (rest.isEmpty) {
      out.writeln(
        '[RPC Error] Usage: /rpc <method> [<jsonObject> | --file <jsonFilePath>] [--timeout-ms <ms>]',
      );
      return const CliLineAction(failed: true);
    }

    final firstWs = rest.indexOf(RegExp(r'\s'));
    final rawMethod = firstWs == -1 ? rest : rest.substring(0, firstWs);
    final tail = firstWs == -1 ? '' : rest.substring(firstWs).trim();
    if (rawMethod.isEmpty) {
      out.writeln(
        '[RPC Error] Usage: /rpc <method> [<jsonObject> | --file <jsonFilePath>] [--timeout-ms <ms>]',
      );
      return const CliLineAction(failed: true);
    }

    final resolvedMethod = (rawMethod.contains('/') || rawMethod == 'initialize')
        ? rawMethod
        : '_fm_agent_os/$rawMethod';

    String? inlineJsonRaw;
    String? filePath;
    int? timeoutMs;

    if (tail.isNotEmpty) {
      if (tail.startsWith('{') || tail.startsWith('[')) {
        final extracted = _extractBalancedJsonLiteral(tail);
        if (extracted == null) {
          out.writeln(
            '[RPC Error] Params must be a valid JSON object (unterminated JSON literal).',
          );
          return const CliLineAction(failed: true);
        }
        inlineJsonRaw = extracted.jsonLiteral;
        final afterJson = extracted.remainder.trim();
        if (afterJson.isNotEmpty) {
          final parsedFlags = _parseRpcTrailingFlags(
            afterJson,
            allowInlineOrFile: false,
          );
          if (parsedFlags == null) {
            return const CliLineAction(failed: true);
          }
          timeoutMs = parsedFlags.timeoutMs;
        }
      } else {
        final parsedFlags = _parseRpcTrailingFlags(
          tail,
          allowInlineOrFile: true,
        );
        if (parsedFlags == null) {
          return const CliLineAction(failed: true);
        }
        inlineJsonRaw = parsedFlags.inlineJsonRaw;
        filePath = parsedFlags.filePath;
        timeoutMs = parsedFlags.timeoutMs;
      }
    }

    if (inlineJsonRaw != null && filePath != null) {
      out.writeln(
        '[RPC Error] Cannot specify both inline JSON and --file.',
      );
      return const CliLineAction(failed: true);
    }

    String? jsonSource = inlineJsonRaw;
    if (filePath != null) {
      final resolvedPath = p.normalize(p.absolute(filePath));
      if (!FileSystemEntity.isFileSync(resolvedPath)) {
        out.writeln(
          '[RPC Error] (ENOENT: FILE_NOT_FOUND) Params file does not exist: $resolvedPath',
        );
        return const CliLineAction(failed: true);
      }
      try {
        final bytes = File(resolvedPath).readAsBytesSync();
        jsonSource = const Utf8Decoder(allowMalformed: false).convert(bytes);
      } on FormatException {
        out.writeln(
          '[RPC Error] (EINVAL: INVALID_UTF8) Params file is not valid UTF-8: $resolvedPath',
        );
        return const CliLineAction(failed: true);
      } on FileSystemException catch (e) {
        out.writeln('[RPC Error] Failed to read params file: ${e.message}');
        return const CliLineAction(failed: true);
      }
    }

    Map<String, dynamic> paramsMap = const <String, dynamic>{};
    if (jsonSource != null) {
      final Object? decoded;
      try {
        decoded = jsonDecode(jsonSource);
      } on FormatException catch (e) {
        out.writeln(
          '[RPC Error] Params must be a valid JSON object: ${e.message}',
        );
        return const CliLineAction(failed: true);
      }
      if (decoded is! Map) {
        out.writeln(
          '[RPC Error] Params must be a valid JSON object (got ${decoded.runtimeType}).',
        );
        return const CliLineAction(failed: true);
      }
      paramsMap = Map<String, dynamic>.from(decoded);
    }

    // D-2 strict: send exactly once and never auto-retry on TimeoutException.
    try {
      final result = await peer.sendRequest(
        resolvedMethod,
        paramsMap,
        timeout: timeoutMs != null ? Duration(milliseconds: timeoutMs) : null,
      );
      out.writeln(const JsonEncoder.withIndent('  ').convert(result));
      return const CliLineAction();
    } on TimeoutException {
      out.writeln(
        '[RPC Error] (TIMEOUT: UNKNOWN_OUTCOME) Request "$resolvedMethod" timed out after ${timeoutMs}ms (automatic retry disabled).',
      );
      return const CliLineAction(failed: true);
    } on JsonRpcException catch (e) {
      final dataPart = e.data != null ? ' data=${jsonEncode(e.data)}' : '';
      out.writeln('[RPC Error] code=${e.code} message=${e.message}$dataPart');
      return const CliLineAction(failed: true);
    }
  }

  ({String jsonLiteral, String remainder})? _extractBalancedJsonLiteral(
    String input,
  ) {
    final openChar = input.codeUnitAt(0);
    final closeChar = openChar == 0x7B /* { */ ? 0x7D /* } */ : 0x5D /* ] */;
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var i = 0; i < input.length; i++) {
      final ch = input.codeUnitAt(i);
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == 0x5C /* \ */) {
          escaped = true;
        } else if (ch == 0x22 /* " */) {
          inString = false;
        }
        continue;
      }
      if (ch == 0x22 /* " */) {
        inString = true;
      } else if (ch == openChar) {
        depth += 1;
      } else if (ch == closeChar) {
        depth -= 1;
        if (depth == 0) {
          return (
            jsonLiteral: input.substring(0, i + 1),
            remainder: input.substring(i + 1),
          );
        }
      }
    }
    return null;
  }

  ({String? inlineJsonRaw, String? filePath, int? timeoutMs})?
      _parseRpcTrailingFlags(
    String input, {
    required bool allowInlineOrFile,
  }) {
    final List<String> tokens;
    try {
      tokens = splitWireCommandArgs(input);
    } on FormatException catch (e) {
      out.writeln('[RPC Error] ${e.message}');
      return null;
    }

    String? inlineJsonRaw;
    String? filePath;
    int? timeoutMs;

    for (var i = 0; i < tokens.length; i++) {
      final tok = tokens[i];
      if (tok == '--file') {
        if (!allowInlineOrFile) {
          out.writeln(
            '[RPC Error] Cannot specify both inline JSON and --file.',
          );
          return null;
        }
        if (i + 1 >= tokens.length || tokens[i + 1].trim().isEmpty) {
          out.writeln('[RPC Error] Missing value for --file.');
          return null;
        }
        filePath = tokens[++i].trim();
      } else if (tok.startsWith('--file=')) {
        if (!allowInlineOrFile) {
          out.writeln(
            '[RPC Error] Cannot specify both inline JSON and --file.',
          );
          return null;
        }
        final val = tok.substring('--file='.length).trim();
        if (val.isEmpty) {
          out.writeln('[RPC Error] Missing value for --file.');
          return null;
        }
        filePath = val;
      } else if (tok == '--timeout-ms') {
        if (i + 1 >= tokens.length) {
          out.writeln('[RPC Error] Missing value for --timeout-ms.');
          return null;
        }
        final rawMs = tokens[++i].trim();
        final parsed = int.tryParse(rawMs);
        if (parsed == null || parsed < 1) {
          out.writeln(
            '[RPC Error] Invalid --timeout-ms "$rawMs": expected a positive integer.',
          );
          return null;
        }
        timeoutMs = parsed;
      } else if (tok.startsWith('--timeout-ms=')) {
        final rawMs = tok.substring('--timeout-ms='.length).trim();
        final parsed = int.tryParse(rawMs);
        if (parsed == null || parsed < 1) {
          out.writeln(
            '[RPC Error] Invalid --timeout-ms "$rawMs": expected a positive integer.',
          );
          return null;
        }
        timeoutMs = parsed;
      } else if (tok.startsWith('-')) {
        out.writeln('[RPC Error] Unknown option "$tok".');
        return null;
      } else {
        if (!allowInlineOrFile || inlineJsonRaw != null) {
          out.writeln(
            '[RPC Error] Unexpected argument "$tok". Usage: /rpc <method> [<jsonObject> | --file <jsonFilePath>] [--timeout-ms <ms>]',
          );
          return null;
        }
        inlineJsonRaw = tok;
      }
    }

    return (
      inlineJsonRaw: inlineJsonRaw,
      filePath: filePath,
      timeoutMs: timeoutMs,
    );
  }

  Future<CliLineAction> _handleEffortCommand(String trimmed) async {
    final prefix = trimmed.startsWith('/reasoning') ? '/reasoning' : '/effort';
    final arg = trimmed.length > prefix.length
        ? trimmed.substring(prefix.length).trim()
        : '';
    if (arg.isEmpty) {
      String? effectiveEffort;
      String? effectiveLayer;
      var hasStatus = false;
      if (state.sessionId != null) {
        try {
          final statusRaw = await peer.sendRequest(
            '_fm_agent_os/status',
            <String, dynamic>{'sessionId': state.sessionId},
          );
          final statusMap = cliAsStringMap(statusRaw);
          effectiveEffort = statusMap['reasoningEffort'] as String?;
          effectiveLayer = statusMap['reasoningEffortLayer'] as String?;
          final sel = statusMap['selectedReasoningEffort'] as String?;
          if (sel != null && sel.isNotEmpty) {
            state.currentReasoningEffort = sel;
            state.syncProjectedToBoundEntry();
          }
          hasStatus = true;
        } on JsonRpcException {
          hasStatus = false;
        }
      }
      if (hasStatus) {
        final effDisplay = effectiveEffort ?? ReasoningEffort.defaultToken;
        final layerDisplay = effectiveLayer ?? 'unspecified';
        out.writeln(
          'Selected reasoning effort: ${state.currentReasoningEffort} '
          '| Effective: $effDisplay ($layerDisplay)',
        );
      } else {
        final defaultLabel = state.defaultEffortLabel;
        final suffix = defaultLabel != null ? ' ($defaultLabel)' : '';
        out.writeln(
          'Selected reasoning effort: ${state.currentReasoningEffort}$suffix',
        );
      }
      out.writeln('Available reasoning efforts:');
      for (final opt in state.reasoningEffortOptions) {
        final marker = opt['value'] == state.currentReasoningEffort ? '*' : ' ';
        out.writeln('  $marker ${opt['value']} (${opt['name']})');
      }
      return const CliLineAction();
    }

    try {
      final raw = await peer.sendRequest(
        'session/set_config_option',
        <String, dynamic>{
          'sessionId': state.sessionId,
          'configId': 'reasoning_effort',
          'value': arg,
        },
      );
      final map = cliAsStringMap(raw);
      state.updateConfigOptions(map['configOptions']);
      if (state.currentReasoningEffort == ReasoningEffort.defaultToken) {
        final label = state.defaultEffortLabel ?? 'Default (Provider)';
        out.writeln(
          '[Reasoning Effort] Switched to ${state.currentReasoningEffort} ($label)',
        );
      } else {
        out.writeln(
          '[Reasoning Effort] Switched to ${state.currentReasoningEffort}',
        );
      }
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      out.writeln('[Reasoning Effort Error] (${e.code}) ${e.message}');
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> _handleRollbackCommand(String trimmed) async {
    final targetOpId = trimmed == '/rollback'
        ? null
        : trimmed.substring('/rollback '.length).trim();
    try {
      final raw = await peer.sendRequest(
        '_fm_agent_os/tx_rollback',
        <String, dynamic>{
          'sessionId': state.sessionId,
          if (targetOpId != null && targetOpId.isNotEmpty)
            'targetOpId': targetOpId,
        },
      );
      final map = cliAsStringMap(raw);
      state.jjOpId = map['currentOpId'] as String?;
      state.jjChangeId = map['workingChangeId'] as String?;
      state.txState = map['state'] as String?;
      state.syncProjectedToBoundEntry();
      out.writeln(
        '[Rollback] restoredOpId=${map['restoredOpId']} '
        'currentOpId=${map['currentOpId']} '
        'change=${map['workingChangeId']} '
        'tx=${map['state']}',
      );
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      out.writeln('[Rollback Error] (${e.code}) ${e.message}');
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> _handleStatusCommand() async {
    try {
      final raw = await peer.sendRequest(
        '_fm_agent_os/status',
        <String, dynamic>{'sessionId': state.sessionId},
      );
      final map = cliAsStringMap(raw);
      state.applyStatusSnapshot(map);
      final selEffort = (map['selectedReasoningEffort'] as String?) ??
          state.currentReasoningEffort;
      final effEffort =
          (map['reasoningEffort'] as String?) ?? ReasoningEffort.defaultToken;
      final effLayer =
          (map['reasoningEffortLayer'] as String?) ?? 'unspecified';
      out.writeln(
        '[Status] session=${map['sessionId']} '
        'model=${map['model']} '
        'effort=$selEffort(effective=$effEffort, layer=$effLayer) '
        'jjChange=${map['jjChangeId'] ?? '(none)'} '
        'jjOp=${map['jjOpId'] ?? '(none)'} '
        'tx=${map['txState']} '
        'totalTokens=${map['totalTokensUsed']} '
        '${state.lastUsageSummary ?? ''}',
      );
      return const CliLineAction();
    } on JsonRpcException {
      out.writeln(
        '[Status] session=${state.sessionId} '
        'model=${state.currentModel} '
        'effort=${state.currentReasoningEffort} '
        'jjChange=${state.jjChangeId ?? '(none)'} '
        'jjOp=${state.jjOpId ?? '(none)'} '
        'tx=${state.txState ?? 'unknown'} '
        'totalTokens=${state.totalTokensUsed} '
        '${state.lastUsageSummary ?? ''}',
      );
      return const CliLineAction();
    }
  }

  Future<CliLineAction> _handleStackCommand(String trimmed) async {
    final rest = trimmed == '/stack'
        ? 'list'
        : trimmed.substring('/stack '.length).trim();
    final List<String> tokens;
    try {
      tokens = splitWireCommandArgs(rest);
    } on FormatException catch (e) {
      out.writeln('[Stack Error] ${e.message}');
      return const CliLineAction(failed: true);
    }
    final sub = tokens.isEmpty ? 'list' : tokens.first.toLowerCase();

    try {
      switch (sub) {
        case 'list':
          final raw = await peer.sendRequest(
            '_fm_agent_os/stack_list',
            <String, dynamic>{'sessionId': state.sessionId},
          );
          final map = cliAsStringMap(raw);
          final tasks = map['tasks'] is List
              ? (map['tasks'] as List).whereType<Map<dynamic, dynamic>>()
              : const Iterable<Map<dynamic, dynamic>>.empty();
          out.writeln('[Stack] tasks:');
          for (final t in tasks) {
            out.writeln(
              '  ${t['taskId']} [${t['state']}] '
              'parent=${t['parentTaskId'] ?? '(root)'} '
              'change=${t['workingChangeId']} '
              'conflicts=${t['hasConflicts']} '
              'title="${t['title']}"',
            );
          }
          return const CliLineAction();

        case 'create':
          if (tokens.length < 2) {
            out.writeln(
              '[Stack Error] Usage: /stack create <taskId> [--parent <parentId>] [--model <m>] [--reasoning-effort <level>] <title>',
            );
            return const CliLineAction(failed: true);
          }
          final taskId = tokens[1];
          String? parentId;
          String? model;
          String? reasoningEffort;
          final titleParts = <String>[];
          for (var i = 2; i < tokens.length; i++) {
            if (tokens[i] == '--parent' && i + 1 < tokens.length) {
              parentId = tokens[++i];
            } else if (tokens[i] == '--model' && i + 1 < tokens.length) {
              model = tokens[++i];
            } else if (tokens[i] == '--reasoning-effort' &&
                i + 1 < tokens.length) {
              reasoningEffort = tokens[++i];
            } else {
              titleParts.add(tokens[i]);
            }
          }
          final title = titleParts.isEmpty ? taskId : titleParts.join(' ');
          final raw = await peer.sendRequest(
            '_fm_agent_os/stack_create',
            <String, dynamic>{
              'sessionId': state.sessionId,
              'taskId': taskId,
              'title': title,
              'parentTaskId': ?parentId,
              'model': ?model,
              'reasoningEffort': ?reasoningEffort,
            },
          );
          final map = cliAsStringMap(raw);
          final task = cliAsStringMap(map['task']);
          out.writeln(
            '[Stack Create] taskId=${task['taskId']} '
            'change=${task['workingChangeId']} ws=${task['workspaceName']}',
          );
          return const CliLineAction();

        case 'edit':
          if (tokens.length < 4) {
            out.writeln(
              '[Stack Error] Usage: /stack edit <taskId> <relativePath> <newContent>',
            );
            return const CliLineAction(failed: true);
          }
          final taskId = tokens[1];
          final relPath = tokens[2];
          final rawContent = tokens.sublist(3).join(' ');
          final content = rawContent.replaceAll(r'\n', '\n');
          final raw = await peer.sendRequest(
            '_fm_agent_os/stack_edit',
            <String, dynamic>{
              'sessionId': state.sessionId,
              'taskId': taskId,
              'relativePath': relPath,
              'content': content,
            },
          );
          final map = cliAsStringMap(raw);
          final cascaded = map['cascadedTasks'] is List
              ? (map['cascadedTasks'] as List).length
              : 0;
          out.writeln(
            '[Stack Edit] taskId=$taskId cascaded=$cascaded jjOpId=${map['jjOpId']}',
          );
          return const CliLineAction();

        case 'sync':
          final taskId = tokens.length >= 2 ? tokens[1] : null;
          final raw = await peer.sendRequest(
            '_fm_agent_os/stack_sync',
            <String, dynamic>{
              'sessionId': state.sessionId,
              'taskId': ?taskId,
            },
          );
          final map = cliAsStringMap(raw);
          final cascaded = map['cascadedTasks'] is List
              ? (map['cascadedTasks'] as List).length
              : 0;
          out.writeln('[Stack Sync] cascaded=$cascaded jjOpId=${map['jjOpId']}');
          return const CliLineAction();

        default:
          out.writeln('[Stack Error] Unknown subcommand "$sub".');
          return const CliLineAction(failed: true);
      }
    } on JsonRpcException catch (e) {
      out.writeln('[Stack Error] (${e.code}) ${e.message}');
      return const CliLineAction(failed: true);
    }
  }

  /// Handles `/diff [--rev <rev> | --task <taskId> | <revOrTaskId>]` ([D-1613] §2.1).
  Future<CliLineAction> _handleDiffCommand(String trimmed) async {
    final rawArgs = trimmed.length > '/diff'.length
        ? trimmed.substring('/diff'.length).trim()
        : '';
    final List<String> tokens;
    try {
      tokens = splitWireCommandArgs(rawArgs);
    } on FormatException catch (e) {
      out.writeln('[Diff Error] ${e.message}');
      return const CliLineAction(failed: true);
    }

    String? explicitRev;
    String? explicitTask;
    final positionals = <String>[];

    for (var i = 0; i < tokens.length; i++) {
      final tok = tokens[i];
      if (tok == '--rev') {
        if (i + 1 >= tokens.length || tokens[i + 1].trim().isEmpty) {
          out.writeln(
            '[Diff Error] Usage: /diff [--rev <rev> | --task <taskId> | <revOrTaskId>]',
          );
          return const CliLineAction(failed: true);
        }
        explicitRev = tokens[++i].trim();
      } else if (tok.startsWith('--rev=')) {
        final val = tok.substring('--rev='.length).trim();
        if (val.isEmpty) {
          out.writeln(
            '[Diff Error] Usage: /diff [--rev <rev> | --task <taskId> | <revOrTaskId>]',
          );
          return const CliLineAction(failed: true);
        }
        explicitRev = val;
      } else if (tok == '--task') {
        if (i + 1 >= tokens.length || tokens[i + 1].trim().isEmpty) {
          out.writeln(
            '[Diff Error] Usage: /diff [--rev <rev> | --task <taskId> | <revOrTaskId>]',
          );
          return const CliLineAction(failed: true);
        }
        explicitTask = tokens[++i].trim();
      } else if (tok.startsWith('--task=')) {
        final val = tok.substring('--task='.length).trim();
        if (val.isEmpty) {
          out.writeln(
            '[Diff Error] Usage: /diff [--rev <rev> | --task <taskId> | <revOrTaskId>]',
          );
          return const CliLineAction(failed: true);
        }
        explicitTask = val;
      } else if (tok.startsWith('--')) {
        out.writeln(
          '[Diff Error] Unknown option "$tok". Usage: /diff [--rev <rev> | --task <taskId> | <revOrTaskId>]',
        );
        return const CliLineAction(failed: true);
      } else {
        positionals.add(tok);
      }
    }

    final specifiedModes = (explicitRev != null ? 1 : 0) +
        (explicitTask != null ? 1 : 0) +
        (positionals.isNotEmpty ? 1 : 0);
    if (specifiedModes > 1 || positionals.length > 1) {
      out.writeln(
        '[Diff Error] Usage: /diff [--rev <rev> | --task <taskId> | <revOrTaskId>]',
      );
      return const CliLineAction(failed: true);
    }

    final params = <String, dynamic>{
      'sessionId': state.sessionId,
    };
    String label = '@';

    if (explicitRev != null) {
      params['rev'] = explicitRev;
      label = explicitRev;
    } else if (explicitTask != null) {
      params['taskId'] = explicitTask;
      label = explicitTask;
    } else if (positionals.length == 1) {
      final arg = positionals.first;
      label = arg;
      if (!_taskOrCardIdPattern.hasMatch(arg)) {
        params['rev'] = arg;
      } else {
        var matchedTask = false;
        try {
          final stackRaw = await peer.sendRequest(
            '_fm_agent_os/stack_list',
            <String, dynamic>{'sessionId': state.sessionId},
          );
          final stackMap = cliAsStringMap(stackRaw);
          final tasks = stackMap['tasks'];
          if (tasks is List) {
            for (final item in tasks) {
              if (item is Map && item['taskId'] == arg) {
                matchedTask = true;
                break;
              }
            }
          }
        } on JsonRpcException {
          matchedTask = false;
        }
        if (matchedTask) {
          params['taskId'] = arg;
        } else {
          params['rev'] = arg;
        }
      }
    }

    try {
      final raw = await peer.sendRequest('_fm_agent_os/jj_diff', params);
      final map = cliAsStringMap(raw);
      final diffText = (map['diff'] as String?) ?? '';
      out.writeln(
        '[Diff] rev=${map['rev'] ?? label} conflicts=${map['hasConflicts'] ?? false}',
      );
      if (diffText.isNotEmpty) {
        out.writeln(diffText.trimRight());
      }
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      out.writeln('[Diff Error] (${e.code}) ${e.message}');
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> _handleContextCommand(String trimmed) async {
    final arg = trimmed == '/context'
        ? ''
        : trimmed.substring('/context '.length).trim();
    final asJson = arg == '--json';
    try {
      final raw = await peer.sendRequest(
        '_fm_agent_os/context_inspect',
        <String, dynamic>{
          if (state.sessionId != null) 'sessionId': state.sessionId,
          if (state.sessionId == null) 'cwd': state.cwd,
          if (state.sessionId == null && state.agentHomeDir != null)
            'agentHomeDir': state.agentHomeDir,
          if (state.sessionId == null && state.activeDirectPersonaId != null)
            'personaId': state.activeDirectPersonaId,
        },
      );
      final map = cliAsStringMap(raw);
      if (asJson) {
        out.writeln(ContextInspectFormatter.formatJson(map));
      } else {
        out.writeln(ContextInspectFormatter.formatText(map));
      }
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      out.writeln('[Context Error] (${e.code}) ${e.message}');
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> _handleReloadCommand() async {
    try {
      final raw = await peer.sendRequest(
        '_fm_agent_os/context_reload',
        <String, dynamic>{'sessionId': state.sessionId},
      );
      final map = cliAsStringMap(raw);
      out.writeln(
        '[Reload] generation=${map['snapshotGeneration']} '
        'phase=${map['runPhase']} '
        'skills=${map['accessibleSkillCount']}',
      );
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      out.writeln('[Reload Error] (${e.code}) ${e.message}');
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> _handleSkillsCommand() async {
    try {
      final raw = await peer.sendRequest(
        '_fm_agent_os/skills_list',
        <String, dynamic>{
          if (state.sessionId != null) 'sessionId': state.sessionId,
        },
      );
      out.writeln(ContextInspectFormatter.formatSkillsList(cliAsStringMap(raw)));
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      out.writeln('[Skills Error] (${e.code}) ${e.message}');
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> _handleGrowthCommand() async {
    try {
      final raw = await peer.sendRequest(
        '_fm_agent_os/growth_timeline',
        <String, dynamic>{
          if (state.sessionId != null) 'sessionId': state.sessionId,
          if (state.agentHomeDir != null) 'agentHomeDir': state.agentHomeDir,
        },
      );
      out.writeln(
        ContextInspectFormatter.formatGrowthTimeline(cliAsStringMap(raw)),
      );
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      out.writeln('[Growth Error] (${e.code}) ${e.message}');
      return const CliLineAction(failed: true);
    }
  }

  /// Handles `/reflect [wait | --wait | --no-wait] [--persona <personaId>]` ([D-1613] §2.2).
  Future<CliLineAction> _handleReflectCommand(String trimmed) async {
    final rawArgs = trimmed.length > '/reflect'.length
        ? trimmed.substring('/reflect'.length).trim()
        : '';
    final List<String> tokens;
    try {
      tokens = splitWireCommandArgs(rawArgs);
    } on FormatException catch (e) {
      out.writeln('[Reflect Error] ${e.message}');
      return const CliLineAction(failed: true);
    }

    var sawWait = false;
    var sawNoWait = false;
    String? rawPersona;

    for (var i = 0; i < tokens.length; i++) {
      final tok = tokens[i];
      if (tok == 'wait' || tok == '--wait') {
        sawWait = true;
      } else if (tok == '--no-wait') {
        sawNoWait = true;
      } else if (tok == '--persona') {
        if (i + 1 >= tokens.length || tokens[i + 1].trim().isEmpty) {
          out.writeln(
            '[Reflect Error] Usage: /reflect [wait | --wait | --no-wait] [--persona <personaId>]',
          );
          return const CliLineAction(failed: true);
        }
        rawPersona = tokens[++i].trim();
      } else if (tok.startsWith('--persona=')) {
        final val = tok.substring('--persona='.length).trim();
        if (val.isEmpty) {
          out.writeln(
            '[Reflect Error] Usage: /reflect [wait | --wait | --no-wait] [--persona <personaId>]',
          );
          return const CliLineAction(failed: true);
        }
        rawPersona = val;
      } else {
        out.writeln(
          '[Reflect Error] Usage: /reflect [wait | --wait | --no-wait] [--persona <personaId>]',
        );
        return const CliLineAction(failed: true);
      }
    }

    if (sawWait && sawNoWait) {
      out.writeln(
        '[Reflect Error] Cannot combine wait/--wait with --no-wait.',
      );
      return const CliLineAction(failed: true);
    }

    final wait = !sawNoWait;
    String? normalizedPersona;
    if (rawPersona != null) {
      try {
        normalizedPersona =
            WorkspaceModeResolver.normalizePersonaToken(rawPersona);
      } on FormatException catch (e) {
        out.writeln('[Reflect Error] ${e.message}');
        return const CliLineAction(failed: true);
      }
      if (normalizedPersona == null) {
        out.writeln(
          '[Reflect Error] Usage: /reflect [wait | --wait | --no-wait] [--persona <personaId>]',
        );
        return const CliLineAction(failed: true);
      }
    }

    // Per ContextGrowthRpcHandlers.onReflect, omit sessionId when --persona is
    // specified so the daemon targets the requested persona instead of the session's persona.
    final params = normalizedPersona != null
        ? <String, dynamic>{
            if (state.agentHomeDir != null) 'agentHomeDir': state.agentHomeDir,
            'personaId': normalizedPersona,
            'wait': wait,
          }
        : <String, dynamic>{
            'sessionId': state.sessionId,
            'wait': wait,
          };

    try {
      final raw = await peer.sendRequest('_fm_agent_os/reflect', params);
      final map = cliAsStringMap(raw);
      out.writeln(
        '[Reflect] jobId=${map['jobId']} status=${map['status']} '
        'action=${map['action'] ?? 'none'} '
        'skills=${map['mutatedSkills'] ?? const <Object>[]} '
        'change=${map['integratedChangeId'] ?? map['conflictedChangeId'] ?? '(none)'} '
        'cleanedUp=${map['workspaceCleanedUp']}',
      );
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      out.writeln('[Reflect Error] (${e.code}) ${e.message}');
      return const CliLineAction(failed: true);
    }
  }

  /// Handles `/answer <response text>` with full mid-turn control ([D-1613] §2.4).
  Future<CliLineAction> _handleAnswerCommand(String trimmed) async {
    final answerText = trimmed == '/answer'
        ? ''
        : trimmed.substring('/answer '.length).trim();
    if (answerText.isEmpty) {
      out.writeln('[Answer Error] Usage: /answer <response text>');
      return const CliLineAction(failed: true);
    }
    renderer.resetTurnDisplay();
    state.turnActive = true;
    attachMidTurnHandler(stdinRouter);
    try {
      final raw = await peer.sendRequest(
        '_fm_agent_os/session_resume',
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
      final stopReason = (map['stopReason'] as String?) ?? 'end_turn';
      final meta = cliAsStringMap(map['_meta']);
      final summary = cliAsStringMap(meta['fm_agent_os/turnSummary']);
      state.applyTurnSummary(summary);
      if (summary['suspended'] == true) {
        renderer.writeSuspendedSummary(summary);
      }
      if (stopReason != 'end_turn') {
        renderer.writeTurnEndedSummary(stopReason, summary);
      }
      final ok = (summary['ok'] as bool?) ?? (stopReason == 'end_turn');
      return CliLineAction(failed: !ok);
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
}
