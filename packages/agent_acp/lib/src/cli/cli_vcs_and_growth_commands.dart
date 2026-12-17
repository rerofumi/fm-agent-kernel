import 'package:agent_kanban/agent_kanban.dart'
    show KanbanRpcMethods;
import 'package:agent_wire/agent_wire.dart';

import 'cli_args_cursor.dart';
import 'cli_mode_and_session_state.dart';
import 'context_inspect_formatter.dart';

/// Handles VCS, context, and growth slash commands (`/stack`, `/diff`,
/// `/rollback`, `/context`, `/reload`, `/skills`, `/growth`, `/reflect`)
/// ([D-1613], [D-1922]).
class CliVcsAndGrowthCommands {
  const CliVcsAndGrowthCommands({
    required this.out,
    required this.peer,
    required this.state,
  });

  final StringSink out;
  final JsonRpcPeer peer;
  final CliSessionState state;

  static final RegExp _taskOrCardIdPattern = RegExp(r'^[a-zA-Z0-9_-]{1,48}$');

  Future<CliLineAction> handleRollback(String trimmed) async {
    final targetOpId = trimmed == '/rollback'
        ? null
        : trimmed.substring('/rollback '.length).trim();
    try {
      final raw = await peer.sendRequest(
        AcpMethods.txRollback,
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
      CliIoHelpers.formatRpcError(
        out,
        '[Rollback Error]',
        e,
        includeDataDetails: false,
      );
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> handleStack(String trimmed) async {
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
            KanbanRpcMethods.stackList,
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
          final cursor = CliArgsCursor(tokens.skip(2));
          String? parentId;
          String? model;
          String? reasoningEffort;
          final titleParts = <String>[];
          while (cursor.hasMore) {
            final pFlag = cursor.takeFlagValue('--parent', allowEquals: false);
            if (pFlag.matched && !pFlag.missingValue) {
              parentId = pFlag.value;
              continue;
            }
            if (pFlag.matched) {
              titleParts.add('--parent');
              continue;
            }
            final mFlag = cursor.takeFlagValue('--model', allowEquals: false);
            if (mFlag.matched && !mFlag.missingValue) {
              model = mFlag.value;
              continue;
            }
            if (mFlag.matched) {
              titleParts.add('--model');
              continue;
            }
            final eFlag = cursor.takeFlagValue(
              '--reasoning-effort',
              allowEquals: false,
            );
            if (eFlag.matched && !eFlag.missingValue) {
              reasoningEffort = eFlag.value;
              continue;
            }
            if (eFlag.matched) {
              titleParts.add('--reasoning-effort');
              continue;
            }
            titleParts.add(cursor.takeNext()!);
          }
          final title = titleParts.isEmpty ? taskId : titleParts.join(' ');
          final raw = await peer.sendRequest(
            KanbanRpcMethods.stackCreate,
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
            KanbanRpcMethods.stackEdit,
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
            KanbanRpcMethods.stackSync,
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
      CliIoHelpers.formatRpcError(
        out,
        '[Stack Error]',
        e,
        includeDataDetails: false,
      );
      return const CliLineAction(failed: true);
    }
  }

  /// Handles `/diff [--rev <rev> | --task <taskId> | <revOrTaskId>]` ([D-1613] §2.1).
  Future<CliLineAction> handleDiff(String trimmed) async {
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

    final cursor = CliArgsCursor(tokens);
    String? explicitRev;
    String? explicitTask;
    final positionals = <String>[];

    while (cursor.hasMore) {
      final revFlag = cursor.takeFlagValue('--rev', requireNonEmpty: true);
      if (revFlag.matched) {
        if (revFlag.missingValue) {
          out.writeln(
            '[Diff Error] Usage: /diff [--rev <rev> | --task <taskId> | <revOrTaskId>]',
          );
          return const CliLineAction(failed: true);
        }
        explicitRev = revFlag.value!.trim();
        continue;
      }
      final taskFlag = cursor.takeFlagValue('--task', requireNonEmpty: true);
      if (taskFlag.matched) {
        if (taskFlag.missingValue) {
          out.writeln(
            '[Diff Error] Usage: /diff [--rev <rev> | --task <taskId> | <revOrTaskId>]',
          );
          return const CliLineAction(failed: true);
        }
        explicitTask = taskFlag.value!.trim();
        continue;
      }
      final tok = cursor.takeNext()!;
      if (tok.startsWith('--')) {
        out.writeln(
          '[Diff Error] Unknown option "$tok". Usage: /diff [--rev <rev> | --task <taskId> | <revOrTaskId>]',
        );
        return const CliLineAction(failed: true);
      }
      positionals.add(tok);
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
            KanbanRpcMethods.stackList,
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
      final raw = await peer.sendRequest(AcpMethods.jjDiff, params);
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
      CliIoHelpers.formatRpcError(
        out,
        '[Diff Error]',
        e,
        includeDataDetails: false,
      );
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> handleContext(String trimmed) async {
    final arg = trimmed == '/context'
        ? ''
        : trimmed.substring('/context '.length).trim();
    final asJson = arg == '--json';
    try {
      final raw = await peer.sendRequest(
        AcpMethods.contextInspect,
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
      CliIoHelpers.formatRpcError(
        out,
        '[Context Error]',
        e,
        includeDataDetails: false,
      );
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> handleReload() async {
    try {
      final raw = await peer.sendRequest(
        AcpMethods.contextReload,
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
      CliIoHelpers.formatRpcError(
        out,
        '[Reload Error]',
        e,
        includeDataDetails: false,
      );
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> handleSkills() async {
    try {
      final raw = await peer.sendRequest(
        AcpMethods.skillsList,
        <String, dynamic>{
          if (state.sessionId != null) 'sessionId': state.sessionId,
        },
      );
      out.writeln(ContextInspectFormatter.formatSkillsList(cliAsStringMap(raw)));
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      CliIoHelpers.formatRpcError(
        out,
        '[Skills Error]',
        e,
        includeDataDetails: false,
      );
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> handleGrowth() async {
    try {
      final raw = await peer.sendRequest(
        AcpMethods.growthTimeline,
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
      CliIoHelpers.formatRpcError(
        out,
        '[Growth Error]',
        e,
        includeDataDetails: false,
      );
      return const CliLineAction(failed: true);
    }
  }

  /// Handles `/reflect [wait | --wait | --no-wait] [--persona <personaId>]` ([D-1613] §2.2).
  Future<CliLineAction> handleReflect(String trimmed) async {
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

    final cursor = CliArgsCursor(tokens);
    var sawWait = false;
    var sawNoWait = false;
    String? rawPersona;

    while (cursor.hasMore) {
      if (cursor.takeFlag('wait', aliases: const <String>['--wait'])) {
        sawWait = true;
        continue;
      }
      if (cursor.takeFlag('--no-wait')) {
        sawNoWait = true;
        continue;
      }
      final personaFlag = cursor.takeFlagValue(
        '--persona',
        requireNonEmpty: true,
      );
      if (personaFlag.matched) {
        if (personaFlag.missingValue) {
          out.writeln(
            '[Reflect Error] Usage: /reflect [wait | --wait | --no-wait] [--persona <personaId>]',
          );
          return const CliLineAction(failed: true);
        }
        rawPersona = personaFlag.value!.trim();
        continue;
      }
      out.writeln(
        '[Reflect Error] Usage: /reflect [wait | --wait | --no-wait] [--persona <personaId>]',
      );
      return const CliLineAction(failed: true);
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
      final raw = await peer.sendRequest(AcpMethods.reflect, params);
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
      CliIoHelpers.formatRpcError(
        out,
        '[Reflect Error]',
        e,
        includeDataDetails: false,
      );
      return const CliLineAction(failed: true);
    }
  }
}
