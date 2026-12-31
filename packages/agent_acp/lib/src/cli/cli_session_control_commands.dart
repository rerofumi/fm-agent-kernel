import 'dart:async';
import 'dart:convert';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_wire/agent_wire.dart';

import 'cli_args_cursor.dart';
import 'cli_permission_and_stdin.dart';
import 'cli_session_renderer.dart';
import 'cli_turn_executor.dart';

/// Handles session, model, effort, permission, process-signal, resume, and raw
/// `/rpc` slash commands (`/model`, `/models`, `/effort`, `/reasoning`,
/// `/permission`, `/status`, `/pause`, `/stop`, `/resume`, `/cont`, `/kill`,
/// `/ps`, `/cancel`, `/answer`, `/rpc`) ([D-1324], [D-1612], [D-1613], [D-1922]).
class CliSessionControlCommands {
  const CliSessionControlCommands({
    required this.out,
    required this.peer,
    required this.state,
    required this.renderer,
    required this.permissionHandler,
    required this.turnExecutor,
  });

  final StringSink out;
  final JsonRpcPeer peer;
  final CliSessionState state;
  final CliSessionRenderer renderer;
  final CliPermissionHandler permissionHandler;
  final CliTurnExecutor turnExecutor;

  Future<CliLineAction> handleModel(String trimmed) async {
    if (trimmed == '/model' || trimmed == '/models') {
      out.writeln('Current model: ${state.currentModel ?? '(unset)'}');
      out.writeln('Available models:');
      for (final opt in state.modelOptions) {
        final marker = opt['value'] == state.currentModel ? '*' : ' ';
        out.writeln('  $marker ${opt['value']} (${opt['name']})');
      }
      return const CliLineAction();
    }

    final target = trimmed.substring('/model '.length).trim();
    try {
      final raw = await peer.sendRequest(
        AcpMethods.sessionSetConfigOption,
        <String, dynamic>{
          'sessionId': state.sessionId,
          'configId': AcpConfigOptionIds.model,
          'value': target,
        },
      );
      final map = cliAsStringMap(raw);
      state.updateConfigOptions(map['configOptions']);
      out.writeln('[Model] Switched to ${state.currentModel}');
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      CliIoHelpers.formatRpcError(
        out,
        '[Model Error]',
        e,
        includeDataDetails: false,
      );
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> handleEffort(String trimmed) async {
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
            AcpMethods.status,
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
        AcpMethods.sessionSetConfigOption,
        <String, dynamic>{
          'sessionId': state.sessionId,
          'configId': AcpConfigOptionIds.reasoningEffort,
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
      CliIoHelpers.formatRpcError(
        out,
        '[Reasoning Effort Error]',
        e,
        includeDataDetails: false,
      );
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> handlePermission(String trimmed) async {
    if (trimmed == '/permission') {
      out.writeln(
        'Current permission policy: ${permissionHandler.policy.rawSpec}',
      );
      return const CliLineAction();
    }
    final spec = trimmed.substring('/permission '.length).trim();
    final CliPermissionPolicy nextPolicy;
    try {
      nextPolicy = CliPermissionPolicy.parse(spec);
    } on FormatException catch (e) {
      out.writeln('[Permission Error] ${e.message}');
      return const CliLineAction(failed: true);
    }

    final scopeParams = <String, dynamic>{
      'cwd': state.cwd,
      if (state.agentHomeDir != null) 'agentHomeDir': state.agentHomeDir,
    };

    if (nextPolicy.isDecision) {
      try {
        await peer.sendRequest(
          AcpMethods.autoApprovalSetMode,
          <String, dynamic>{
            ...scopeParams,
            'mode': 'decision',
          },
        );
      } on JsonRpcException catch (e) {
        CliIoHelpers.formatRpcError(
          out,
          '[Permission Error]',
          e,
          includeDataDetails: false,
        );
        return const CliLineAction(failed: true);
      }
    } else {
      try {
        await peer.sendRequest(
          AcpMethods.autoApprovalSetMode,
          <String, dynamic>{
            ...scopeParams,
            'mode': 'interactive',
          },
        );
      } on JsonRpcException {
        // Ignore when auto_approval service is unmounted (-32601) or unavailable.
      }
    }

    permissionHandler.policy = nextPolicy;
    out.writeln(
      '[Permission] Policy set to ${permissionHandler.policy.rawSpec}',
    );
    return const CliLineAction();
  }

  Future<CliLineAction> handleStatus() async {
    try {
      final raw = await peer.sendRequest(
        AcpMethods.status,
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

  Future<CliLineAction> handleCancel() async {
    if (state.groupTurnActive || state.targetKind == CliTargetKind.group) {
      try {
        await peer.sendRequest(
          AcpMethods.groupChatCancel,
          <String, dynamic>{
            if (state.sessionId != null) 'sessionId': state.sessionId,
            if (state.agentHomeDir != null) 'agentHomeDir': state.agentHomeDir,
          },
        );
      } on Object {
        // Best-effort cancel when no group round is active.
      }
      permissionHandler.clearPendingPermissionWait();
      out.writeln('[Cancel] Sent group_chat_cancel.');
      return const CliLineAction();
    }
    peer.sendNotification(AcpNotifications.sessionCancel, <String, dynamic>{
      'sessionId': state.sessionId,
    });
    permissionHandler.clearPendingPermissionWait();
    out.writeln('[Cancel] Sent session/cancel.');
    return const CliLineAction();
  }

  Future<CliLineAction> handlePause() async {
    try {
      await peer.sendRequest(AcpMethods.signal, <String, dynamic>{
        'sessionId': state.sessionId,
        'signal': 'SIGSTOP',
      });
      out.writeln('[Signal] Sent SIGSTOP.');
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      CliIoHelpers.formatRpcError(
        out,
        '[Signal Error]',
        e,
        includeDataDetails: false,
      );
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> handleResume(String trimmed) async {
    final prefix = trimmed.startsWith('/resume') ? '/resume' : '/cont';
    final msg = trimmed.length > prefix.length
        ? trimmed.substring(prefix.length).trim()
        : '';
    try {
      await peer.sendRequest(AcpMethods.signal, <String, dynamic>{
        'sessionId': state.sessionId,
        'signal': 'SIGCONT',
        if (msg.isNotEmpty) 'constraintMessage': msg,
      });
      out.writeln('[Signal] Sent SIGCONT.');
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      CliIoHelpers.formatRpcError(
        out,
        '[Signal Error]',
        e,
        includeDataDetails: false,
      );
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> handleKill(String trimmed) async {
    final arg =
        trimmed == '/kill' ? '' : trimmed.substring('/kill '.length).trim();
    int? targetPid;
    if (arg.isNotEmpty) {
      targetPid = int.tryParse(arg);
      if (targetPid == null || targetPid < 1) {
        out.writeln('[Kill Error] Invalid pid "$arg".');
        return const CliLineAction(failed: true);
      }
    }
    try {
      final raw = await peer.sendRequest(AcpMethods.signal, <String, dynamic>{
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
      CliIoHelpers.formatRpcError(
        out,
        '[Signal Error]',
        e,
        includeDataDetails: false,
      );
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> handlePs() async {
    try {
      final raw = await peer.sendRequest(
        AcpMethods.processes,
        <String, dynamic>{'sessionId': state.sessionId},
      );
      renderer.writeProcessesSnapshot(cliAsStringMap(raw));
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      CliIoHelpers.formatRpcError(
        out,
        '[PS Error]',
        e,
        includeDataDetails: false,
      );
      return const CliLineAction(failed: true);
    }
  }

  /// Handles `/pause`, `/stop`, `/resume`, `/cont`, `/kill`, and `/ps`.
  Future<CliLineAction?> tryHandleSignalOrPsCommand(String trimmed) async {
    if (trimmed == '/pause' || trimmed == '/stop') {
      return handlePause();
    }
    if (trimmed == '/resume' ||
        trimmed.startsWith('/resume ') ||
        trimmed == '/cont' ||
        trimmed.startsWith('/cont ')) {
      return handleResume(trimmed);
    }
    if (trimmed == '/kill' || trimmed.startsWith('/kill ')) {
      return handleKill(trimmed);
    }
    if (trimmed == '/ps') {
      return handlePs();
    }
    return null;
  }

  /// Handles `/answer <response text>` with full mid-turn control ([D-1613] §2.4).
  Future<CliLineAction> handleAnswer(String trimmed) async {
    final answerText = trimmed == '/answer'
        ? ''
        : trimmed.substring('/answer '.length).trim();
    if (answerText.isEmpty) {
      out.writeln('[Answer Error] Usage: /answer <response text>');
      return const CliLineAction(failed: true);
    }
    return turnExecutor.executeResumeTurn(answerText);
  }

  /// Handles `/rpc <method> [<jsonObject> | --file <jsonFilePath>] [--timeout-ms <ms>]` ([D-1612]).
  Future<CliLineAction> handleRpc(String trimmed) async {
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

    final resolvedMethod =
        (rawMethod.contains('/') || rawMethod == AcpMethods.initialize)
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
      final fileRes = CliIoHelpers.readStrictUtf8File(filePath);
      if (fileRes.text == null) {
        if (fileRes.errorReason == 'FILE_NOT_FOUND') {
          out.writeln(
            '[RPC Error] (ENOENT: FILE_NOT_FOUND) Params file does not exist: ${fileRes.resolvedPath}',
          );
        } else if (fileRes.errorReason == 'INVALID_UTF8') {
          out.writeln(
            '[RPC Error] (EINVAL: INVALID_UTF8) Params file is not valid UTF-8: ${fileRes.resolvedPath}',
          );
        } else {
          out.writeln(
            '[RPC Error] Failed to read params file: ${fileRes.errorMessage}',
          );
        }
        return const CliLineAction(failed: true);
      }
      jsonSource = fileRes.text;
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

    final cursor = CliArgsCursor(tokens);
    String? inlineJsonRaw;
    String? filePath;
    int? timeoutMs;

    while (cursor.hasMore) {
      final fileFlag = cursor.takeFlagValue('--file', requireNonEmpty: true);
      if (fileFlag.matched) {
        if (!allowInlineOrFile) {
          out.writeln(
            '[RPC Error] Cannot specify both inline JSON and --file.',
          );
          return null;
        }
        if (fileFlag.missingValue) {
          out.writeln('[RPC Error] Missing value for --file.');
          return null;
        }
        filePath = fileFlag.value!.trim();
        continue;
      }

      final timeoutFlag = cursor.takeFlagValue('--timeout-ms');
      if (timeoutFlag.matched) {
        if (timeoutFlag.missingValue) {
          out.writeln('[RPC Error] Missing value for --timeout-ms.');
          return null;
        }
        final rawMs = timeoutFlag.value!.trim();
        final parsed = int.tryParse(rawMs);
        if (parsed == null || parsed < 1) {
          out.writeln(
            '[RPC Error] Invalid --timeout-ms "$rawMs": expected a positive integer.',
          );
          return null;
        }
        timeoutMs = parsed;
        continue;
      }

      final tok = cursor.takeNext()!;
      if (tok.startsWith('-')) {
        out.writeln('[RPC Error] Unknown option "$tok".');
        return null;
      }
      if (!allowInlineOrFile || inlineJsonRaw != null) {
        out.writeln(
          '[RPC Error] Unexpected argument "$tok". Usage: /rpc <method> [<jsonObject> | --file <jsonFilePath>] [--timeout-ms <ms>]',
        );
        return null;
      }
      inlineJsonRaw = tok;
    }

    return (
      inlineJsonRaw: inlineJsonRaw,
      filePath: filePath,
      timeoutMs: timeoutMs,
    );
  }
}
