import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_wire/agent_wire.dart';

import 'cli_permission_and_stdin.dart';
import 'cli_session_renderer.dart';
import 'context_inspect_formatter.dart';

/// Outcome of dispatching a single REPL/batch input line ([D-1324]).
class CliLineAction {
  const CliLineAction({
    this.shouldQuit = false,
    this.failed = false,
  });

  final bool shouldQuit;
  final bool failed;
}

/// Parses and executes the 18 ACP CLI slash commands over JSON-RPC ([D-1324]).
class CliSlashCommandHandler {
  CliSlashCommandHandler({
    required this.out,
    required this.peer,
    required this.state,
    required this.renderer,
    required this.permissionHandler,
  });

  final StringSink out;
  final JsonRpcPeer peer;
  final CliSessionState state;
  final CliSessionRenderer renderer;
  final CliPermissionHandler permissionHandler;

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

  /// Dispatches [trimmed] if it matches a known slash command; returns `null` for normal prompt lines.
  Future<CliLineAction?> tryHandle(String trimmed) async {
    if (trimmed == '/quit' || trimmed == '/exit') {
      return const CliLineAction(shouldQuit: true);
    }

    if (trimmed == '/help') {
      out.writeln(
        'Commands: /model [<provider>/<model>] | /models | /effort [<level|default>] | '
        '/rollback [opId] | /status | /context [--json] | /reload | /skills | /growth | '
        '/reflect [--no-wait] | /answer <text> | /cancel | /pause | /resume [msg] | '
        '/kill [pid] | /ps | /stack list|create|edit|sync | /diff [revOrTaskId] | '
        '/permission <policy> | /quit',
      );
      return const CliLineAction();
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
      peer.sendNotification('session/cancel', <String, dynamic>{
        'sessionId': state.sessionId,
      });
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

    return null;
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
      state.jjChangeId = map['jjChangeId'] as String?;
      state.jjOpId = map['jjOpId'] as String?;
      state.txState = map['txState'] as String?;
      state.totalTokensUsed =
          (map['totalTokensUsed'] as num?)?.toInt() ?? state.totalTokensUsed;
      final selEffort = (map['selectedReasoningEffort'] as String?) ??
          state.currentReasoningEffort;
      state.currentReasoningEffort = selEffort;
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
    final tokens = splitWireCommandArgs(rest);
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

  Future<CliLineAction> _handleDiffCommand(String trimmed) async {
    final arg = trimmed == '/diff'
        ? ''
        : trimmed.substring('/diff '.length).trim();
    try {
      final raw = await peer.sendRequest(
        '_fm_agent_os/jj_diff',
        <String, dynamic>{
          'sessionId': state.sessionId,
          if (arg.isNotEmpty) 'taskId': arg,
        },
      );
      final map = cliAsStringMap(raw);
      final diffText = (map['diff'] as String?) ?? '';
      out.writeln(
        '[Diff] rev=${map['rev'] ?? arg} conflicts=${map['hasConflicts'] ?? false}',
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
          if (state.sessionId == null && state.personaId != null)
            'personaId': state.personaId,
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

  Future<CliLineAction> _handleReflectCommand(String trimmed) async {
    final arg = trimmed == '/reflect'
        ? ''
        : trimmed.substring('/reflect '.length).trim();
    final wait = arg != '--no-wait';
    try {
      final raw = await peer.sendRequest(
        '_fm_agent_os/reflect',
        <String, dynamic>{
          'sessionId': state.sessionId,
          'wait': wait,
        },
      );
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
    try {
      final raw = await peer.sendRequest(
        '_fm_agent_os/session_resume',
        <String, dynamic>{
          if (state.cwd != null) 'cwd': state.cwd,
          if (state.agentHomeDir != null) 'agentHomeDir': state.agentHomeDir,
          if (state.sessionId != null) 'sessionId': state.sessionId,
          if (state.personaId != null) 'personaId': state.personaId,
          if (state.contextId != null) 'contextId': state.contextId,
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
    }
  }
}
