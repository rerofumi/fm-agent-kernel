import 'dart:async';

import 'package:agent_wire/agent_wire.dart';

import 'cli_args_cursor.dart';
import 'cli_mode_and_session_state.dart';

/// Handles Bot-mode `/board` (`list`, `read`, `append`, `active`) slash commands
/// over JSON-RPC ([D-1608], [D-1922]).
///
/// Enforces strict UTF-8 file decoding, D-3 non-exposure of `contentMarkdown`
/// outside `/board read`, and D-2 zero automatic retry on `TimeoutException`.
class CliSharedBoardCommands {
  const CliSharedBoardCommands({
    required this.out,
    required this.peer,
    required this.state,
  });

  final StringSink out;
  final JsonRpcPeer peer;
  final CliSessionState state;

  Map<String, dynamic> _boardScopeParams() {
    return <String, dynamic>{
      if (state.sessionId != null) 'sessionId': state.sessionId,
      if (state.agentHomeDir != null) 'agentHomeDir': state.agentHomeDir,
    };
  }

  void _writeBoardRpcError(JsonRpcException e) {
    CliIoHelpers.formatRpcError(out, '[Shared Board Error]', e);
  }

  /// Dispatches `/board` and its 4 subcommands (`list`, `read`, `append`, `active`).
  Future<CliLineAction> handleBoard(String trimmed) async {
    if (!state.isBotMode) {
      out.writeln(
        '[Shared Board Error] /board is only available in Multi-Persona Bot mode.',
      );
      return const CliLineAction(failed: true);
    }

    final rawArgs = trimmed.length > '/board'.length
        ? trimmed.substring('/board'.length).trim()
        : '';
    final List<String> tokens;
    try {
      tokens = splitWireCommandArgs(rawArgs);
    } on FormatException catch (e) {
      out.writeln('[Shared Board Error] ${e.message}');
      return const CliLineAction(failed: true);
    }

    final sub = tokens.isEmpty ? 'list' : tokens.first.toLowerCase();
    final args = tokens.isEmpty ? const <String>[] : tokens.sublist(1);

    switch (sub) {
      case 'list':
        return _handleBoardList(args);
      case 'read':
        return _handleBoardRead(args);
      case 'append':
        return _handleBoardAppend(args);
      case 'active':
        return _handleBoardActive(args);
      default:
        out.writeln(
          '[Shared Board Error] Unknown /board subcommand "$sub". '
          'Expected: list, read, append, active.',
        );
        return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> _handleBoardList(List<String> args) async {
    if (args.isNotEmpty) {
      out.writeln('[Shared Board Error] Usage: /board list');
      return const CliLineAction(failed: true);
    }

    try {
      final raw = await peer.sendRequest(
        AcpMethods.sharedBoardList,
        _boardScopeParams(),
      );
      final map = cliAsStringMap(raw);
      final activeBoardId = map['activeBoardId'] as String?;
      final boards = ((map['boards'] as List<dynamic>?) ?? const <dynamic>[])
          .map(cliAsStringMap)
          .toList(growable: false);

      out.writeln(
        '[Shared Board] active=${activeBoardId ?? '(none)'} count=${boards.length}',
      );
      for (final b in boards) {
        final marker = b['boardId'] == activeBoardId ? '*' : ' ';
        out.writeln(
          '  $marker ${b['boardId']} chars=${b['charCount'] ?? 0} '
          'updated=${b['updatedAtUtc'] ?? ''} '
          'by=${b['lastEditedByActorType'] ?? ''}:${b['lastEditedById'] ?? ''} '
          'title="${b['title'] ?? ''}"',
        );
      }
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      _writeBoardRpcError(e);
      return const CliLineAction(failed: true);
    } on JsonRpcPeerClosedException catch (e) {
      out.writeln('[Shared Board Error] ${e.message}');
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> _handleBoardRead(List<String> args) async {
    final cursor = CliArgsCursor(args);
    String? boardId;
    var rawMode = false;

    while (cursor.hasMore) {
      if (cursor.takeFlag('--raw')) {
        rawMode = true;
      } else {
        final arg = cursor.takeNext()!;
        if (arg.startsWith('-') || boardId != null) {
          out.writeln(
            '[Shared Board Error] Usage: /board read [boardId] [--raw]',
          );
          return const CliLineAction(failed: true);
        }
        boardId = arg;
      }
    }

    try {
      final raw = await peer.sendRequest(
        AcpMethods.sharedBoardGet,
        <String, dynamic>{
          ..._boardScopeParams(),
          'boardId': ?boardId,
        },
      );
      final map = cliAsStringMap(raw);
      final activeBoardId = map['activeBoardId'] as String?;
      final board = cliAsStringMap(map['board']);
      final contentMarkdown = (board['contentMarkdown'] as String?) ?? '';

      if (rawMode) {
        out.write(contentMarkdown);
      } else {
        out.writeln(
          '[Shared Board Read] boardId=${board['boardId']} '
          'title="${board['title']}" chars=${contentMarkdown.length} '
          'active=${board['boardId'] == activeBoardId} '
          'updated=${board['updatedAtUtc']}',
        );
        if (contentMarkdown.isNotEmpty) {
          out.write(contentMarkdown);
          if (!contentMarkdown.endsWith('\n')) {
            out.writeln('');
          }
        }
        out.writeln('[End Shared Board: ${board['boardId']}]');
      }
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      _writeBoardRpcError(e);
      return const CliLineAction(failed: true);
    } on JsonRpcPeerClosedException catch (e) {
      out.writeln('[Shared Board Error] ${e.message}');
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> _handleBoardAppend(List<String> args) async {
    final cursor = CliArgsCursor(args);
    String? boardId;
    String? filePath;
    String? title;
    var setActive = false;
    int? timeoutMs;

    while (cursor.hasMore) {
      final fileFlag = cursor.takeFlagValue('--file', allowEquals: false);
      if (fileFlag.matched) {
        if (fileFlag.missingValue) {
          out.writeln(
            '[Shared Board Error] Usage: /board append [boardId] --file <path> [--title <title>] [--set-active] [--timeout-ms <ms>]',
          );
          return const CliLineAction(failed: true);
        }
        filePath = fileFlag.value;
        continue;
      }
      final titleFlag = cursor.takeFlagValue('--title', allowEquals: false);
      if (titleFlag.matched) {
        if (titleFlag.missingValue) {
          out.writeln('[Shared Board Error] Missing value for --title.');
          return const CliLineAction(failed: true);
        }
        title = titleFlag.value;
        continue;
      }
      if (cursor.takeFlag('--set-active')) {
        setActive = true;
        continue;
      }
      final timeoutFlag =
          cursor.takeFlagValue('--timeout-ms', allowEquals: false);
      if (timeoutFlag.matched) {
        if (timeoutFlag.missingValue) {
          out.writeln('[Shared Board Error] Missing value for --timeout-ms.');
          return const CliLineAction(failed: true);
        }
        final rawTimeout = timeoutFlag.value!;
        final parsed = int.tryParse(rawTimeout);
        if (parsed == null || parsed < 1) {
          out.writeln(
            '[Shared Board Error] Invalid --timeout-ms "$rawTimeout": expected an integer >= 1.',
          );
          return const CliLineAction(failed: true);
        }
        timeoutMs = parsed;
        continue;
      }
      final arg = cursor.takeNext()!;
      if (arg.startsWith('-') || boardId != null) {
        out.writeln(
          '[Shared Board Error] Usage: /board append [boardId] --file <path> [--title <title>] [--set-active] [--timeout-ms <ms>]',
        );
        return const CliLineAction(failed: true);
      }
      boardId = arg;
    }

    if (filePath == null || filePath.trim().isEmpty) {
      out.writeln(
        '[Shared Board Error] Usage: /board append [boardId] --file <path> [--title <title>] [--set-active] [--timeout-ms <ms>]',
      );
      return const CliLineAction(failed: true);
    }

    final fileRes = CliIoHelpers.readStrictUtf8File(filePath);
    if (fileRes.text == null) {
      if (fileRes.errorReason == 'FILE_NOT_FOUND') {
        out.writeln(
          '[Shared Board Error] (ENOENT: FILE_NOT_FOUND) Input file does not exist: ${fileRes.resolvedPath}',
        );
      } else if (fileRes.errorReason == 'INVALID_UTF8') {
        // [D-3] Do not expose any file bytes or content fragments in error output.
        out.writeln(
          '[Shared Board Error] (EINVAL: INVALID_UTF8) Input file is not valid UTF-8: ${fileRes.resolvedPath}',
        );
      } else {
        out.writeln(
          '[Shared Board Error] (EIO: FILE_READ_ERROR) Failed to read input file "${fileRes.resolvedPath}": ${fileRes.errorMessage}',
        );
      }
      return const CliLineAction(failed: true);
    }

    final params = <String, dynamic>{
      ..._boardScopeParams(),
      'boardId': ?boardId,
      'title': ?title,
      'mode': 'append',
      'contentMarkdown': fileRes.text,
      'setActive': setActive,
    };

    try {
      final raw = await peer.sendRequest(
        AcpMethods.sharedBoardSave,
        params,
        timeout: timeoutMs != null ? Duration(milliseconds: timeoutMs) : null,
      );
      final map = cliAsStringMap(raw);
      final board = cliAsStringMap(map['board']);
      // [D-3] Never read or print board['contentMarkdown']; use only metadata and charCount.
      out.writeln(
        '[Shared Board Append] boardId=${board['boardId']} '
        'created=${map['created'] == true} '
        'activeBoardId=${map['activeBoardId'] ?? '(none)'} '
        'chars=${board['charCount'] ?? 0} '
        'updated=${board['updatedAtUtc']}',
      );
      return const CliLineAction();
    } on TimeoutException {
      // [D-2] Never retry after timeout; server outcome is unknown.
      out.writeln(
        '[Shared Board Error] (TIMEOUT: UNKNOWN_OUTCOME) Request '
        '"${AcpMethods.sharedBoardSave}" timed out after ${timeoutMs}ms. '
        'Outcome is unknown (append may have been applied on server); '
        'automatic retry is disabled.',
      );
      return const CliLineAction(failed: true);
    } on JsonRpcException catch (e) {
      _writeBoardRpcError(e);
      return const CliLineAction(failed: true);
    } on JsonRpcPeerClosedException catch (e) {
      out.writeln('[Shared Board Error] ${e.message}');
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> _handleBoardActive(List<String> args) async {
    if (args.length > 1 || (args.isNotEmpty && args.first.startsWith('-'))) {
      out.writeln('[Shared Board Error] Usage: /board active [boardId]');
      return const CliLineAction(failed: true);
    }

    final boardId = args.isNotEmpty ? args.first.trim() : null;
    try {
      if (boardId == null || boardId.isEmpty) {
        final raw = await peer.sendRequest(
          AcpMethods.sharedBoardList,
          _boardScopeParams(),
        );
        final map = cliAsStringMap(raw);
        out.writeln(
          '[Shared Board Active] activeBoardId=${map['activeBoardId'] ?? '(none)'}',
        );
        return const CliLineAction();
      }

      final raw = await peer.sendRequest(
        AcpMethods.sharedBoardSetActive,
        <String, dynamic>{
          ..._boardScopeParams(),
          'boardId': boardId,
        },
      );
      final map = cliAsStringMap(raw);
      // [D-3] Do not read or output board['contentMarkdown'] from set_active response.
      out.writeln(
        '[Shared Board Active] activeBoardId=${map['activeBoardId'] ?? '(none)'}',
      );
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      _writeBoardRpcError(e);
      return const CliLineAction(failed: true);
    } on JsonRpcPeerClosedException catch (e) {
      out.writeln('[Shared Board Error] ${e.message}');
      return const CliLineAction(failed: true);
    }
  }
}
