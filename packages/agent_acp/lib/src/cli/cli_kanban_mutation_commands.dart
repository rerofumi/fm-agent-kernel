import 'package:agent_kanban/agent_kanban.dart'
    show KanbanRpcMethods;
import 'package:agent_wire/agent_wire.dart';

import 'cli_args_cursor.dart';
import 'cli_kanban_read_commands.dart';
import 'cli_mode_and_session_state.dart';

/// Handles mutating `/kanban` subcommands (`create`, `update`, `transition`,
/// `next`, `answer`, `continue`, `review`, `integrate`, `archive`, `delete`,
/// `prune`, `plan-squash`) ([D-1607], [D-1819], [D-1922]).
class CliKanbanMutationCommands {
  const CliKanbanMutationCommands({
    required this.out,
    required this.peer,
    required this.state,
  });

  final StringSink out;
  final JsonRpcPeer peer;
  final CliSessionState state;

  static const Set<String> _validActorTypes = <String>{
    'human',
    'bot',
    'system',
  };

  Map<String, dynamic> _kanbanScopeParams() {
    return <String, dynamic>{
      if (state.sessionId != null) 'sessionId': state.sessionId,
      if (state.agentHomeDir != null) 'agentHomeDir': state.agentHomeDir,
      'cwd': state.cwd,
    };
  }

  void _writeKanbanRpcError(JsonRpcException e) {
    CliIoHelpers.formatRpcError(out, '[Kanban Error]', e);
  }

  List<String>? _parseDependsOnArg(
    String raw, {
    required bool allowNone,
  }) {
    final trimmed = raw.trim();
    if (allowNone && trimmed.toLowerCase() == 'none') {
      return const <String>[];
    }
    if (trimmed.isEmpty) {
      out.writeln(
        '[Kanban Error] (EINVAL: INVALID_DEPENDENCY_CARD_ID) --depends-on must not be empty.',
      );
      return null;
    }
    final parts = trimmed
        .split(',')
        .map((e) => e.trim())
        .toList(growable: false);
    if (parts.isEmpty || parts.any((e) => e.isEmpty)) {
      out.writeln(
        '[Kanban Error] (EINVAL: INVALID_DEPENDENCY_CARD_ID) Invalid --depends-on "$raw": expected comma-separated card IDs.',
      );
      return null;
    }
    return parts;
  }

  Future<CliLineAction> handleCreate(List<String> args) async {
    final cursor = CliArgsCursor(args);
    String? title;
    String? cardId;
    String? description;
    String? acceptanceCriteria;
    String? assigneePersonaId;
    String? reviewerPersonaId;
    String? assignedModel;
    String? assignedReasoningEffort;
    String? parentTaskId;
    String? targetWorkspaceDir;
    List<String>? dependsOnCardIds;
    int? maxReworks;
    int? maxReplans;
    var autoStart = false;
    final positionals = <String>[];

    while (cursor.hasMore) {
      final arg = cursor.peek!;
      String? requireNext(String flag) {
        final res = cursor.takeFlagValue(flag, allowEquals: false);
        if (res.missingValue) {
          out.writeln('[Kanban Error] Missing value for $flag.');
          return null;
        }
        return res.value;
      }

      switch (arg) {
        case '--title':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          title = val;
        case '--id':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          cardId = val;
        case '--description':
        case '--desc':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          description = val;
        case '--ac':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          acceptanceCriteria = val;
        case '--assignee':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          assigneePersonaId = CliKanbanReadCommands.stripAtPrefix(val);
        case '--reviewer':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          reviewerPersonaId = CliKanbanReadCommands.stripAtPrefix(val);
        case '--model':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          assignedModel = val;
        case '--effort':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          assignedReasoningEffort = val;
        case '--parent':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          parentTaskId = val;
        case '--depends-on':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          final parsedDeps = _parseDependsOnArg(val, allowNone: false);
          if (parsedDeps == null) return const CliLineAction(failed: true);
          dependsOnCardIds = parsedDeps;
        case '--target-cwd':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          targetWorkspaceDir = val;
        case '--max-reworks':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          final parsed = int.tryParse(val);
          if (parsed == null || parsed < 0) {
            out.writeln(
              '[Kanban Error] Invalid --max-reworks "$val": expected a non-negative integer.',
            );
            return const CliLineAction(failed: true);
          }
          maxReworks = parsed;
        case '--max-replans':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          final parsed = int.tryParse(val);
          if (parsed == null || parsed < 0) {
            out.writeln(
              '[Kanban Error] Invalid --max-replans "$val": expected a non-negative integer.',
            );
            return const CliLineAction(failed: true);
          }
          maxReplans = parsed;
        case '--auto-start':
          cursor.takeNext();
          autoStart = true;
        default:
          cursor.takeNext();
          if (arg.startsWith('-')) {
            out.writeln(
              '[Kanban Error] Unknown option "$arg" for /kanban create.',
            );
            return const CliLineAction(failed: true);
          }
          positionals.add(arg);
      }
    }

    if (positionals.length > 1 || (title != null && positionals.isNotEmpty)) {
      out.writeln(
        '[Kanban Error] Usage: /kanban create <title> [options]',
      );
      return const CliLineAction(failed: true);
    }
    title ??= positionals.isNotEmpty ? positionals.first : null;
    if (title == null || title.trim().isEmpty) {
      out.writeln(
        '[Kanban Error] Usage: /kanban create <title> [options]',
      );
      return const CliLineAction(failed: true);
    }

    try {
      final raw = await peer.sendRequest(
        KanbanRpcMethods.boardCreate,
        <String, dynamic>{
          ..._kanbanScopeParams(),
          'title': title,
          'cardId': ?cardId,
          'description': ?description,
          'acceptanceCriteria': ?acceptanceCriteria,
          'assigneePersonaId': ?assigneePersonaId,
          'reviewerPersonaId': ?reviewerPersonaId,
          'assignedModel': ?assignedModel,
          'assignedReasoningEffort': ?assignedReasoningEffort,
          'parentTaskId': ?parentTaskId,
          'dependsOnCardIds': ?dependsOnCardIds,
          'targetWorkspaceDir': ?targetWorkspaceDir,
          'maxReworks': ?maxReworks,
          'maxReplans': ?maxReplans,
          if (autoStart) 'autoStart': true,
        },
      );
      final map = cliAsStringMap(raw);
      final card = cliAsStringMap(map['card']);
      final createdDeps = ((card['dependsOnCardIds'] as List<dynamic>?) ??
              const <dynamic>[])
          .map((e) => e.toString())
          .toList(growable: false);
      final depsPart =
          createdDeps.isNotEmpty ? ' deps=[${createdDeps.join(',')}]' : '';
      out.writeln(
        '[Kanban Create] cardId=${card['cardId']} state=${card['state']} '
        'assignee=${card['assigneePersonaId'] ?? '(unassigned)'} '
        'reviewer=${card['reviewerPersonaId'] ?? '(none)'} '
        'autoStarted=${map['autoStarted']} ws=${card['workspaceName']}$depsPart',
      );
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      _writeKanbanRpcError(e);
      return const CliLineAction(failed: true);
    } on JsonRpcPeerClosedException catch (e) {
      out.writeln('[Kanban Error] ${e.message}');
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> handleUpdate(List<String> args) async {
    if (args.isEmpty || args.first.startsWith('-')) {
      out.writeln('[Kanban Error] Usage: /kanban update <cardId> [options]');
      return const CliLineAction(failed: true);
    }
    final cardId = args.first.trim();
    if (cardId.isEmpty) {
      out.writeln('[Kanban Error] Usage: /kanban update <cardId> [options]');
      return const CliLineAction(failed: true);
    }

    final cursor = CliArgsCursor(args.skip(1));
    final updates = <String, dynamic>{};
    while (cursor.hasMore) {
      final arg = cursor.peek!;
      String? requireNext(String flag) {
        final res = cursor.takeFlagValue(flag, allowEquals: false);
        if (res.missingValue) {
          out.writeln('[Kanban Error] Missing value for $flag.');
          return null;
        }
        return res.value;
      }

      switch (arg) {
        case '--title':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          updates['title'] = val;
        case '--description':
        case '--desc':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          updates['description'] = val;
        case '--ac':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          updates['acceptanceCriteria'] = val;
        case '--assignee':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          updates['assigneePersonaId'] = val.trim().toLowerCase() == 'none'
              ? null
              : CliKanbanReadCommands.stripAtPrefix(val);
        case '--reviewer':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          updates['reviewerPersonaId'] = val.trim().toLowerCase() == 'none'
              ? null
              : CliKanbanReadCommands.stripAtPrefix(val);
        case '--model':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          final lower = val.trim().toLowerCase();
          updates['assignedModel'] =
              (lower == 'default' || lower == 'none') ? null : val;
        case '--effort':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          final lower = val.trim().toLowerCase();
          updates['assignedReasoningEffort'] =
              (lower == 'default' || lower == 'none') ? null : val;
        case '--parent':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          updates['parentTaskId'] =
              val.trim().toLowerCase() == 'none' ? null : val;
        case '--depends-on':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          final parsedDeps = _parseDependsOnArg(val, allowNone: true);
          if (parsedDeps == null) return const CliLineAction(failed: true);
          updates['dependsOnCardIds'] = parsedDeps;
        case '--max-reworks':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          final parsed = int.tryParse(val);
          if (parsed == null || parsed < 0) {
            out.writeln(
              '[Kanban Error] Invalid --max-reworks "$val": expected a non-negative integer.',
            );
            return const CliLineAction(failed: true);
          }
          updates['maxReworks'] = parsed;
        case '--max-replans':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          final parsed = int.tryParse(val);
          if (parsed == null || parsed < 0) {
            out.writeln(
              '[Kanban Error] Invalid --max-replans "$val": expected a non-negative integer.',
            );
            return const CliLineAction(failed: true);
          }
          updates['maxReplans'] = parsed;
        case '--sort-order':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          final parsed = int.tryParse(val);
          if (parsed == null) {
            out.writeln(
              '[Kanban Error] Invalid --sort-order "$val": expected an integer.',
            );
            return const CliLineAction(failed: true);
          }
          updates['sortOrder'] = parsed;
        default:
          out.writeln(
            '[Kanban Error] Unknown option or argument "$arg" for /kanban update.',
          );
          return const CliLineAction(failed: true);
      }
    }

    if (updates.isEmpty) {
      out.writeln(
        '[Kanban Error] /kanban update requires at least one update option.',
      );
      return const CliLineAction(failed: true);
    }

    try {
      final raw = await peer.sendRequest(
        KanbanRpcMethods.boardUpdate,
        <String, dynamic>{
          ..._kanbanScopeParams(),
          'cardId': cardId,
          ...updates,
        },
      );
      final map = cliAsStringMap(raw);
      final card = cliAsStringMap(map['card']);
      final updatedDeps = ((card['dependsOnCardIds'] as List<dynamic>?) ??
              const <dynamic>[])
          .map((e) => e.toString())
          .toList(growable: false);
      final depsPart = updates.containsKey('dependsOnCardIds')
          ? ' deps=[${updatedDeps.join(',')}]'
          : '';
      out.writeln(
        '[Kanban Update] cardId=${card['cardId']} state=${card['state']} '
        'assignee=${card['assigneePersonaId'] ?? '(unassigned)'} '
        'reviewer=${card['reviewerPersonaId'] ?? '(none)'} '
        'model=${card['assignedModel'] ?? '(auto)'}$depsPart',
      );
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      _writeKanbanRpcError(e);
      return const CliLineAction(failed: true);
    } on JsonRpcPeerClosedException catch (e) {
      out.writeln('[Kanban Error] ${e.message}');
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> handleTransition(List<String> args) async {
    final cursor = CliArgsCursor(args);
    final positionals = <String>[];
    String? comment;
    var dispatchNext = false;
    String? actorType;
    String? actorPersonaId;

    while (cursor.hasMore) {
      final arg = cursor.peek!;
      String? requireNext(String flag) {
        final res = cursor.takeFlagValue(flag, allowEquals: false);
        if (res.missingValue) {
          out.writeln('[Kanban Error] Missing value for $flag.');
          return null;
        }
        return res.value;
      }

      switch (arg) {
        case '--comment':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          comment = val;
        case '--dispatch-next':
          cursor.takeNext();
          dispatchNext = true;
        case '--actor-type':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          final lower = val.trim().toLowerCase();
          if (!_validActorTypes.contains(lower)) {
            out.writeln(
              '[Kanban Error] Invalid --actor-type "$val": expected human, bot, or system.',
            );
            return const CliLineAction(failed: true);
          }
          actorType = lower;
        case '--actor-persona':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          actorPersonaId = CliKanbanReadCommands.stripAtPrefix(val);
        default:
          cursor.takeNext();
          if (arg.startsWith('-')) {
            out.writeln(
              '[Kanban Error] Unknown option "$arg" for /kanban transition.',
            );
            return const CliLineAction(failed: true);
          }
          positionals.add(arg);
      }
    }

    if (positionals.length != 2) {
      out.writeln(
        '[Kanban Error] Usage: /kanban transition <cardId> <toState> [options]',
      );
      return const CliLineAction(failed: true);
    }

    final cardId = positionals[0].trim();
    final rawToState = positionals[1].trim();
    final toState = CliKanbanReadCommands.normalizeBoardCardState(rawToState);
    if (toState == null) {
      out.writeln(
        '[Kanban Error] (EINVAL: INVALID_CARD_STATE) Unknown card state "$rawToState".',
      );
      return const CliLineAction(failed: true);
    }

    try {
      final raw = await peer.sendRequest(
        KanbanRpcMethods.boardTransition,
        <String, dynamic>{
          ..._kanbanScopeParams(),
          'cardId': cardId,
          'toState': toState,
          'comment': ?comment,
          if (dispatchNext) 'dispatchNextReady': true,
          'actorType': ?actorType,
          'actorPersonaId': ?actorPersonaId,
        },
      );
      final map = cliAsStringMap(raw);
      final card = cliAsStringMap(map['card']);
      final reworkTag = map['wasRework'] == true ? ' (rework)' : '';
      final escReason = map['escalationReason'] as String?;
      final escalatedTag = map['wasEscalatedToNeedsInput'] == true
          ? ' (escalated=${escReason ?? 'needs_input'})'
          : '';
      final nextCard = cliAsStringMap(map['nextDispatchedCard']);
      final nextTag = nextCard.isNotEmpty ? ' next=${nextCard['cardId']}' : '';
      out.writeln(
        '[Kanban Transition] cardId=${card['cardId']} '
        '${map['fromState']} -> ${map['toState']}'
        '$reworkTag$escalatedTag$nextTag',
      );
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      _writeKanbanRpcError(e);
      return const CliLineAction(failed: true);
    } on JsonRpcPeerClosedException catch (e) {
      out.writeln('[Kanban Error] ${e.message}');
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> handleNext(List<String> args) async {
    final cursor = CliArgsCursor(args);
    var cwdOnly = false;
    while (cursor.hasMore) {
      if (cursor.takeFlag('--cwd-only')) {
        cwdOnly = true;
      } else {
        out.writeln('[Kanban Error] Usage: /kanban next [--cwd-only]');
        return const CliLineAction(failed: true);
      }
    }

    try {
      final raw = await peer.sendRequest(
        KanbanRpcMethods.boardTransition,
        <String, dynamic>{
          ..._kanbanScopeParams(),
          'dispatchNextReady': true,
          if (cwdOnly) 'targetWorkspaceDirFilter': state.cwd,
        },
      );
      final map = cliAsStringMap(raw);
      final card = cliAsStringMap(map['card']);
      out.writeln(
        '[Kanban Next] Dispatched cardId=${card['cardId']} '
        'state=${card['state']} '
        'assignee=${card['assigneePersonaId'] ?? '(unassigned)'}',
      );
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      _writeKanbanRpcError(e);
      return const CliLineAction(failed: true);
    } on JsonRpcPeerClosedException catch (e) {
      out.writeln('[Kanban Error] ${e.message}');
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> handleAnswer(List<String> args) async {
    final cursor = CliArgsCursor(args);
    final positionals = <String>[];
    String? selectedOption;
    var wait = false;

    while (cursor.hasMore) {
      final optFlag = cursor.takeFlagValue('--option', allowEquals: false);
      if (optFlag.matched) {
        if (optFlag.missingValue) {
          out.writeln('[Kanban Error] Missing value for --option.');
          return const CliLineAction(failed: true);
        }
        selectedOption = optFlag.value;
        continue;
      }
      if (cursor.takeFlag('--wait')) {
        wait = true;
        continue;
      }
      final arg = cursor.takeNext()!;
      if (arg.startsWith('-')) {
        out.writeln('[Kanban Error] Unknown option "$arg" for /kanban answer.');
        return const CliLineAction(failed: true);
      }
      positionals.add(arg);
    }

    if (positionals.length < 2) {
      out.writeln(
        '[Kanban Error] Usage: /kanban answer <cardId> <answerText> [--option <opt>] [--wait]',
      );
      return const CliLineAction(failed: true);
    }

    final cardId = positionals.first.trim();
    final answerText = positionals.sublist(1).join(' ');

    try {
      final raw = await peer.sendRequest(
        KanbanRpcMethods.boardAnswerInput,
        <String, dynamic>{
          ..._kanbanScopeParams(),
          'cardId': cardId,
          'answerText': answerText,
          'selectedOption': ?selectedOption,
          'continueRun': false,
          if (wait) 'wait': true,
        },
      );
      final map = cliAsStringMap(raw);
      final card = cliAsStringMap(map['card']);
      out.writeln(
        '[Kanban Answer] cardId=${card['cardId']} state=${card['state']} '
        'resumed=${map['resumed']} waited=${map['waited']}',
      );
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      _writeKanbanRpcError(e);
      return const CliLineAction(failed: true);
    } on JsonRpcPeerClosedException catch (e) {
      out.writeln('[Kanban Error] ${e.message}');
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> handleContinue(List<String> args) async {
    final cursor = CliArgsCursor(args);
    final positionals = <String>[];
    String? noteText;
    var wait = false;

    while (cursor.hasMore) {
      final textFlag = cursor.takeFlagValue('--text', allowEquals: false);
      if (textFlag.matched) {
        if (textFlag.missingValue) {
          out.writeln('[Kanban Error] Missing value for --text.');
          return const CliLineAction(failed: true);
        }
        noteText = textFlag.value;
        continue;
      }
      if (cursor.takeFlag('--wait')) {
        wait = true;
        continue;
      }
      final arg = cursor.takeNext()!;
      if (arg.startsWith('-')) {
        out.writeln(
          '[Kanban Error] Unknown option "$arg" for /kanban continue.',
        );
        return const CliLineAction(failed: true);
      }
      positionals.add(arg);
    }

    if (positionals.length != 1) {
      out.writeln(
        '[Kanban Error] Usage: /kanban continue <cardId> [--text <note>] [--wait]',
      );
      return const CliLineAction(failed: true);
    }

    final cardId = positionals.first.trim();
    try {
      final raw = await peer.sendRequest(
        KanbanRpcMethods.boardAnswerInput,
        <String, dynamic>{
          ..._kanbanScopeParams(),
          'cardId': cardId,
          'answerText': ?noteText,
          'continueRun': true,
          if (wait) 'wait': true,
        },
      );
      final map = cliAsStringMap(raw);
      final card = cliAsStringMap(map['card']);
      out.writeln(
        '[Kanban Continue] cardId=${card['cardId']} state=${card['state']} '
        'resumed=${map['resumed']} waited=${map['waited']}',
      );
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      _writeKanbanRpcError(e);
      return const CliLineAction(failed: true);
    } on JsonRpcPeerClosedException catch (e) {
      out.writeln('[Kanban Error] ${e.message}');
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> handleReview(List<String> args) async {
    final cursor = CliArgsCursor(args);
    final positionals = <String>[];
    String? reviewerPersonaId;
    var wait = false;

    while (cursor.hasMore) {
      final revFlag = cursor.takeFlagValue('--reviewer', allowEquals: false);
      if (revFlag.matched) {
        if (revFlag.missingValue) {
          out.writeln('[Kanban Error] Missing value for --reviewer.');
          return const CliLineAction(failed: true);
        }
        reviewerPersonaId = CliKanbanReadCommands.stripAtPrefix(revFlag.value!);
        continue;
      }
      if (cursor.takeFlag('--wait')) {
        wait = true;
        continue;
      }
      final arg = cursor.takeNext()!;
      if (arg.startsWith('-')) {
        out.writeln('[Kanban Error] Unknown option "$arg" for /kanban review.');
        return const CliLineAction(failed: true);
      }
      positionals.add(arg);
    }

    if (positionals.length != 1) {
      out.writeln(
        '[Kanban Error] Usage: /kanban review <cardId> [--reviewer <personaId>] [--wait]',
      );
      return const CliLineAction(failed: true);
    }

    final cardId = positionals.first.trim();
    try {
      final raw = await peer.sendRequest(
        KanbanRpcMethods.boardRunReview,
        <String, dynamic>{
          ..._kanbanScopeParams(),
          'cardId': cardId,
          'reviewerPersonaId': ?reviewerPersonaId,
          if (wait) 'wait': true,
        },
      );
      final map = cliAsStringMap(raw);
      final card = cliAsStringMap(map['card']);
      final diag = card['diagnosticReason'] as String?;
      final diagPart = diag != null && diag.isNotEmpty ? ' diag=$diag' : '';
      out.writeln(
        '[Kanban Review] cardId=${card['cardId']} state=${card['state']} '
        'reviewer=${card['reviewerPersonaId'] ?? '(auto)'} '
        'waited=${map['waited']}$diagPart',
      );
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      _writeKanbanRpcError(e);
      return const CliLineAction(failed: true);
    } on JsonRpcPeerClosedException catch (e) {
      out.writeln('[Kanban Error] ${e.message}');
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> handleIntegrate(List<String> args) async {
    if (args.length != 1 ||
        args.first.trim().isEmpty ||
        args.first.startsWith('-')) {
      out.writeln('[Kanban Error] Usage: /kanban integrate <cardId>');
      return const CliLineAction(failed: true);
    }
    final cardId = args.first.trim();

    try {
      final raw = await peer.sendRequest(
        KanbanRpcMethods.boardRetryIntegrate,
        <String, dynamic>{
          ..._kanbanScopeParams(),
          'cardId': cardId,
        },
      );
      final map = cliAsStringMap(raw);
      final card = cliAsStringMap(map['card']);
      final commit = (card['integratedCommitId'] as String?)?.trim() ?? '';
      final commitPart =
          commit.isNotEmpty ? ' integratedCommitId=$commit' : '';
      out.writeln(
        '[Kanban Integrate] cardId=${card['cardId'] ?? cardId} '
        'state=${card['state']} '
        'integrationStatus=${card['integrationStatus']}$commitPart',
      );
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      _writeKanbanRpcError(e);
      return const CliLineAction(failed: true);
    } on JsonRpcPeerClosedException catch (e) {
      out.writeln('[Kanban Error] ${e.message}');
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> handleArchive(List<String> args) async {
    if (args.length != 1 ||
        args.first.trim().isEmpty ||
        args.first.startsWith('-')) {
      out.writeln('[Kanban Error] Usage: /kanban archive <cardId>');
      return const CliLineAction(failed: true);
    }
    final cardId = args.first.trim();

    try {
      final raw = await peer.sendRequest(
        KanbanRpcMethods.boardArchive,
        <String, dynamic>{
          ..._kanbanScopeParams(),
          'cardId': cardId,
          'abandonChange': false,
        },
      );
      final map = cliAsStringMap(raw);
      final card = cliAsStringMap(map['card']);
      final archivedIds = ((map['archivedCardIds'] as List<dynamic>?) ??
              const <dynamic>[])
          .map((e) => e.toString())
          .toList(growable: false);
      out.writeln(
        '[Kanban Archive] cardId=${card['cardId'] ?? cardId} '
        'alreadyArchived=${map['alreadyArchived'] == true} '
        'archivedCardIds=[${archivedIds.join(',')}]',
      );
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      _writeKanbanRpcError(e);
      return const CliLineAction(failed: true);
    } on JsonRpcPeerClosedException catch (e) {
      out.writeln('[Kanban Error] ${e.message}');
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> handleDelete(List<String> args) async {
    final cursor = CliArgsCursor(args);
    String? cardId;
    var keepChange = false;
    var force = false;
    while (cursor.hasMore) {
      if (cursor.takeFlag('--keep-change')) {
        keepChange = true;
      } else if (cursor.takeFlag('--force', aliases: const <String>['-f'])) {
        force = true;
      } else {
        final arg = cursor.takeNext()!;
        if (arg.startsWith('-') || cardId != null) {
          out.writeln(
            '[Kanban Error] Usage: /kanban delete <cardId> [--keep-change] [--force]',
          );
          return const CliLineAction(failed: true);
        }
        cardId = arg.trim();
      }
    }
    if (cardId == null || cardId.isEmpty) {
      out.writeln(
        '[Kanban Error] Usage: /kanban delete <cardId> [--keep-change] [--force]',
      );
      return const CliLineAction(failed: true);
    }

    try {
      final raw = await peer.sendRequest(
        KanbanRpcMethods.boardDelete,
        <String, dynamic>{
          ..._kanbanScopeParams(),
          'cardId': cardId,
          if (keepChange) 'abandonChange': false,
          if (force) 'force': true,
        },
      );
      final map = cliAsStringMap(raw);
      final cascaded = ((map['cascadedArchivedCardIds'] as List<dynamic>?) ??
              const <dynamic>[])
          .map((e) => e.toString())
          .toList(growable: false);
      final cascadedPart = cascaded.isNotEmpty
          ? ' cascadedArchivedCardIds=[${cascaded.join(',')}]'
          : '';
      out.writeln(
        '[Kanban Delete] deletedCardId=${map['deletedCardId'] ?? cardId}$cascadedPart',
      );
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      _writeKanbanRpcError(e);
      return const CliLineAction(failed: true);
    } on JsonRpcPeerClosedException catch (e) {
      out.writeln('[Kanban Error] ${e.message}');
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> handlePrune(List<String> args) async {
    final cursor = CliArgsCursor(args);
    final states = <String>[];
    var keepChange = false;
    var force = false;
    while (cursor.hasMore) {
      final stateFlag = cursor.takeFlagValue('--state', allowEquals: false);
      if (stateFlag.matched) {
        if (stateFlag.missingValue) {
          out.writeln(
            '[Kanban Error] Usage: /kanban prune [--state <state>...] [--keep-change] [--force]',
          );
          return const CliLineAction(failed: true);
        }
        states.add(stateFlag.value!.trim());
        continue;
      }
      if (cursor.takeFlag('--keep-change')) {
        keepChange = true;
        continue;
      }
      if (cursor.takeFlag('--force', aliases: const <String>['-f'])) {
        force = true;
        continue;
      }
      out.writeln(
        '[Kanban Error] Usage: /kanban prune [--state <state>...] [--keep-change] [--force]',
      );
      return const CliLineAction(failed: true);
    }
    if (states.isEmpty) {
      states.add('done');
    }

    try {
      final raw = await peer.sendRequest(
        KanbanRpcMethods.boardBatchDelete,
        <String, dynamic>{
          ..._kanbanScopeParams(),
          'states': states,
          if (keepChange) 'abandonChange': false,
          if (force) 'force': true,
        },
      );
      final map = cliAsStringMap(raw);
      final deleted = ((map['deletedCardIds'] as List<dynamic>?) ??
              const <dynamic>[])
          .map((e) => e.toString())
          .toList(growable: false);
      final failed =
          (map['failedCards'] as List<dynamic>?) ?? const <dynamic>[];
      out.writeln(
        '[Kanban Prune] deleted=${deleted.length} failed=${failed.length} '
        'states=[${states.join(',')}]',
      );
      return CliLineAction(failed: failed.isNotEmpty && deleted.isEmpty);
    } on JsonRpcException catch (e) {
      _writeKanbanRpcError(e);
      return const CliLineAction(failed: true);
    } on JsonRpcPeerClosedException catch (e) {
      out.writeln('[Kanban Error] ${e.message}');
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> handlePlanSquash(List<String> args) async {
    final cursor = CliArgsCursor(args);
    String? target;
    String? message;
    while (cursor.hasMore) {
      final msgFlag = cursor.takeFlagValue('--message', allowEquals: false);
      if (msgFlag.matched) {
        if (msgFlag.missingValue) {
          out.writeln('[Kanban Error] Missing value for --message.');
          return const CliLineAction(failed: true);
        }
        message = msgFlag.value;
        continue;
      }
      final arg = cursor.takeNext()!;
      if (arg.startsWith('-') || target != null) {
        out.writeln(
          '[Kanban Error] Usage: /kanban plan-squash <planDirOrCardId> [--message "<msg>"]',
        );
        return const CliLineAction(failed: true);
      }
      target = arg.trim();
    }
    if (target == null || target.isEmpty) {
      out.writeln(
        '[Kanban Error] Usage: /kanban plan-squash <planDirOrCardId> [--message "<msg>"]',
      );
      return const CliLineAction(failed: true);
    }
    if (state.sessionId == null || state.sessionId!.trim().isEmpty) {
      out.writeln(
        '[Kanban Error] (EINVAL: SESSION_REQUIRED) Active sessionId is required for /kanban plan-squash.',
      );
      return const CliLineAction(failed: true);
    }

    final isPlanDir = target.contains('/') ||
        target.contains('\\') ||
        target.startsWith('docs/');
    try {
      final raw = await peer.sendRequest(
        KanbanRpcMethods.boardPlanSquash,
        <String, dynamic>{
          ..._kanbanScopeParams(),
          if (isPlanDir) 'planDir': target else 'cardId': target,
          if (message != null && message.trim().isNotEmpty)
            'message': message.trim(),
        },
      );
      final map = cliAsStringMap(raw);
      final squashedCardIds = ((map['squashedCardIds'] as List<dynamic>?) ??
              const <dynamic>[])
          .map((e) => e.toString())
          .toList(growable: false);
      out.writeln(
        '[Kanban Plan Squash] planDir=${map['planDir']} '
        'squashedChangeId=${map['squashedChangeId']} '
        'squashedCommitId=${map['squashedCommitId']} '
        'cards=[${squashedCardIds.join(',')}]',
      );
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      _writeKanbanRpcError(e);
      return const CliLineAction(failed: true);
    } on JsonRpcPeerClosedException catch (e) {
      out.writeln('[Kanban Error] ${e.message}');
      return const CliLineAction(failed: true);
    }
  }
}
