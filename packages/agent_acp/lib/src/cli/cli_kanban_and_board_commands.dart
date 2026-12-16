import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_wire/agent_wire.dart';
import 'package:path/path.dart' as p;

import 'cli_mode_and_session_state.dart';

/// Handles Bot-mode `/kanban` (13 subcommands) and `/board` (4 subcommands) CLI
/// slash commands over JSON-RPC ([D-1607], [D-1608], [D-1819]).
///
/// Enforces fail-closed pre-validation, strict UTF-8 file decoding, D-3
/// non-exposure of shared board `contentMarkdown` outside `/board read`, and
/// D-2 zero automatic retry on `TimeoutException`.
class CliKanbanAndBoardCommands {
  const CliKanbanAndBoardCommands({
    required this.out,
    required this.peer,
    required this.state,
  });

  final StringSink out;
  final JsonRpcPeer peer;
  final CliSessionState state;

  static const Set<String> _canonicalCardStates = <String>{
    'backlog',
    'ready',
    'in_progress',
    'review',
    'done',
    'needs_input',
    'blocked',
    'conflict',
    'paused',
    'failed',
  };

  static const Set<String> _validActorTypes = <String>{
    'human',
    'bot',
    'system',
  };

  static String? _normalizeBoardCardState(String raw) {
    final norm = raw.trim().toLowerCase();
    if (norm == 'todo') {
      return 'backlog';
    }
    if (norm == 'running') {
      return 'in_progress';
    }
    return _canonicalCardStates.contains(norm) ? norm : null;
  }

  static String _stripAtPrefix(String raw) {
    final t = raw.trim();
    return t.startsWith('@') ? t.substring(1).trim() : t;
  }

  Map<String, dynamic> _kanbanScopeParams() {
    return <String, dynamic>{
      if (state.sessionId != null) 'sessionId': state.sessionId,
      if (state.agentHomeDir != null) 'agentHomeDir': state.agentHomeDir,
      'cwd': state.cwd,
    };
  }

  Map<String, dynamic> _boardScopeParams() {
    return <String, dynamic>{
      if (state.sessionId != null) 'sessionId': state.sessionId,
      if (state.agentHomeDir != null) 'agentHomeDir': state.agentHomeDir,
    };
  }

  void _writeKanbanRpcError(JsonRpcException e) {
    final data = cliAsStringMap(e.data);
    final code = data['code'] as String?;
    final reason = data['reason'] as String?;
    final codePart = code != null && code.isNotEmpty ? ' $code' : '';
    final reasonPart = reason != null && reason.isNotEmpty ? ':$reason' : '';
    out.writeln(
      '[Kanban Error] (${e.code}$codePart$reasonPart) ${e.message}',
    );
  }

  void _writeBoardRpcError(JsonRpcException e) {
    final data = cliAsStringMap(e.data);
    final code = data['code'] as String?;
    final reason = data['reason'] as String?;
    final codePart = code != null && code.isNotEmpty ? ' $code' : '';
    final reasonPart = reason != null && reason.isNotEmpty ? ':$reason' : '';
    out.writeln(
      '[Shared Board Error] (${e.code}$codePart$reasonPart) ${e.message}',
    );
  }

  static String _shortSha(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) {
      return '';
    }
    return trimmed.length > 8 ? trimmed.substring(0, 8) : trimmed;
  }

  static String _formatIntegrationStatusTag(Map<String, dynamic> card) {
    final status = (card['integrationStatus'] as String?) ?? 'not_integrated';
    final archived = card['workspaceArchived'] == true;
    final squashedShort = _shortSha(card['squashedCommitId'] as String?);
    final integratedShort = _shortSha(card['integratedCommitId'] as String?);
    final tags = <String>[];
    switch (status) {
      case 'integrating':
        tags.add('[integrating]');
      case 'integrated':
        final sha = squashedShort.isNotEmpty ? squashedShort : integratedShort;
        tags.add(sha.isNotEmpty ? '[integrated:$sha]' : '[integrated]');
        if (squashedShort.isNotEmpty) {
          tags.add('[squashed:$squashedShort]');
        }
      case 'skipped_empty':
        tags.add('[skipped_empty]');
      case 'conflict':
        tags.add('[conflict]');
      case 'failed':
        tags.add('[failed]');
    }
    if (archived) {
      tags.add('[archived]');
    }
    return tags.join(' ');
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

  /// Dispatches `/kanban` and its 13 subcommands ([D-1607], [D-1819]).
  Future<CliLineAction> handleKanban(String trimmed) async {
    if (!state.isBotMode) {
      out.writeln(
        '[Kanban Error] /kanban is only available in Multi-Persona Bot mode.',
      );
      return const CliLineAction(failed: true);
    }

    final rawArgs = trimmed.length > '/kanban'.length
        ? trimmed.substring('/kanban'.length).trim()
        : '';
    final List<String> tokens;
    try {
      tokens = splitWireCommandArgs(rawArgs);
    } on FormatException catch (e) {
      out.writeln('[Kanban Error] ${e.message}');
      return const CliLineAction(failed: true);
    }

    final sub = tokens.isEmpty ? 'list' : tokens.first.toLowerCase();
    final args = tokens.isEmpty ? const <String>[] : tokens.sublist(1);

    switch (sub) {
      case 'list':
        return _handleKanbanList(args);
      case 'show':
        return _handleKanbanShow(args);
      case 'create':
        return _handleKanbanCreate(args);
      case 'update':
        return _handleKanbanUpdate(args);
      case 'transition':
        return _handleKanbanTransition(args);
      case 'next':
        return _handleKanbanNext(args);
      case 'answer':
        return _handleKanbanAnswer(args);
      case 'continue':
        return _handleKanbanContinue(args);
      case 'review':
        return _handleKanbanReview(args);
      case 'integrate':
        return _handleKanbanIntegrate(args);
      case 'archive':
        return _handleKanbanArchive(args);
      case 'delete':
        return _handleKanbanDelete(args);
      case 'prune':
        return _handleKanbanPrune(args);
      case 'plan-squash':
        return _handleKanbanPlanSquash(args);
      default:
        out.writeln(
          '[Kanban Error] Unknown /kanban subcommand "$sub". '
          'Expected: list, show, create, update, transition, next, answer, continue, review, integrate, archive, delete, prune, plan-squash.',
        );
        return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> _handleKanbanList(List<String> args) async {
    String? stateFilter;
    var cwdOnly = false;
    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      if (arg == '--state') {
        if (i + 1 >= args.length) {
          out.writeln(
            '[Kanban Error] Usage: /kanban list [--state <state>] [--cwd-only]',
          );
          return const CliLineAction(failed: true);
        }
        final rawState = args[++i];
        final normalized = _normalizeBoardCardState(rawState);
        if (normalized == null) {
          out.writeln(
            '[Kanban Error] (EINVAL: INVALID_CARD_STATE) Unknown card state "$rawState".',
          );
          return const CliLineAction(failed: true);
        }
        stateFilter = normalized;
      } else if (arg == '--cwd-only') {
        cwdOnly = true;
      } else {
        out.writeln(
          '[Kanban Error] Usage: /kanban list [--state <state>] [--cwd-only]',
        );
        return const CliLineAction(failed: true);
      }
    }

    try {
      final raw = await peer.sendRequest(
        '_fm_agent_os/board_list',
        <String, dynamic>{
          ..._kanbanScopeParams(),
          if (cwdOnly) 'targetWorkspaceDirFilter': state.cwd,
        },
      );
      final map = cliAsStringMap(raw);
      final rawCards = (map['cards'] as List<dynamic>?) ?? const <dynamic>[];
      final cards = rawCards
          .map(cliAsStringMap)
          .where((c) => stateFilter == null || c['state'] == stateFilter)
          .toList(growable: false);

      out.writeln(
        '[Kanban] mode=${map['mode']} cards=${cards.length} '
        'idle=${map['isIdle']} activeRuns=${map['activeCardRuns']} '
        'queued=${map['queuedCardEvents']} '
        'integrating=${map['integratingCardCount'] ?? 0}',
      );
      for (final c in cards) {
        final assignee = c['assigneePersonaId'] ?? '(unassigned)';
        final reviewer = c['reviewerPersonaId'] ?? '(none)';
        final assignedModel = c['assignedModel'];
        final modelPart = assignedModel != null ? ' model=$assignedModel' : '';
        final intTag = _formatIntegrationStatusTag(c);
        final intPart = intTag.isNotEmpty ? ' $intTag' : '';
        final deps = ((c['dependsOnCardIds'] as List<dynamic>?) ??
                const <dynamic>[])
            .map((e) => e.toString())
            .toList(growable: false);
        final unmet = ((c['unmetDependencyCardIds'] as List<dynamic>?) ??
                const <dynamic>[])
            .map((e) => e.toString())
            .toList(growable: false);
        final depsPart = deps.isNotEmpty ? ' deps=[${deps.join(',')}]' : '';
        final unmetPart =
            unmet.isNotEmpty ? ' unmet=[${unmet.join(',')}]' : '';
        final pendingInput = cliAsStringMap(c['pendingInput']);
        final esc = pendingInput['escalationReason'] as String?;
        final escalationPart =
            esc != null && esc.isNotEmpty ? ' escalation=$esc' : '';
        final diag = c['diagnosticReason'] as String?;
        final diagPart = diag != null && diag.isNotEmpty ? ' diag=$diag' : '';
        out.writeln(
          '  ${c['cardId']} [${c['state']}]$intPart assignee=$assignee '
          'reviewer=$reviewer$modelPart$depsPart$unmetPart$escalationPart$diagPart '
          'title="${c['title'] ?? ''}"',
        );
      }
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      _writeKanbanRpcError(e);
      return const CliLineAction(failed: true);
    } on JsonRpcPeerClosedException catch (e) {
      out.writeln('[Kanban Error] ${e.message}');
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> _handleKanbanShow(List<String> args) async {
    if (args.length != 1 || args.first.trim().isEmpty || args.first.startsWith('-')) {
      out.writeln('[Kanban Error] Usage: /kanban show <cardId>');
      return const CliLineAction(failed: true);
    }
    final cardId = args.first.trim();

    try {
      final raw = await peer.sendRequest(
        '_fm_agent_os/board_list',
        _kanbanScopeParams(),
      );
      final map = cliAsStringMap(raw);
      final rawCards = (map['cards'] as List<dynamic>?) ?? const <dynamic>[];
      Map<String, dynamic>? found;
      for (final item in rawCards) {
        final c = cliAsStringMap(item);
        if (c['cardId'] == cardId) {
          found = c;
          break;
        }
      }
      if (found == null) {
        out.writeln(
          '[Kanban Error] (ENOENT: CARD_NOT_FOUND) Card "$cardId" does not exist.',
        );
        return const CliLineAction(failed: true);
      }

      final conflictedFiles =
          ((found['conflictedFiles'] as List<dynamic>?) ?? const <dynamic>[])
              .map((e) => e.toString())
              .toList(growable: false);
      final implementedBy = ((found['implementedByPersonaIds'] as List<dynamic>?) ??
              const <dynamic>[])
          .map((e) => e.toString())
          .toList(growable: false);
      final dependsOn = ((found['dependsOnCardIds'] as List<dynamic>?) ??
              const <dynamic>[])
          .map((e) => e.toString())
          .toList(growable: false);
      final unmetDeps = ((found['unmetDependencyCardIds'] as List<dynamic>?) ??
              const <dynamic>[])
          .map((e) => e.toString())
          .toList(growable: false);
      final integrationTag = _formatIntegrationStatusTag(found);
      final integrationTagSuffix =
          integrationTag.isNotEmpty ? ' $integrationTag' : '';
      final budget = cliAsStringMap(found['budget']);
      final pendingInput = cliAsStringMap(found['pendingInput']);
      final discussionLog =
          ((found['discussionLog'] as List<dynamic>?) ?? const <dynamic>[])
              .map(cliAsStringMap)
              .toList(growable: false);

      out.writeln(
        '[Kanban Card] ${found['cardId']} [${found['state']}] '
        '(column=${found['column'] ?? ''})$integrationTagSuffix',
      );
      out.writeln('  title: ${found['title'] ?? ''}');
      out.writeln('  parentTaskId: ${found['parentTaskId'] ?? '(none)'}');
      out.writeln(
        '  dependsOn: ${dependsOn.isEmpty ? '(none)' : 'deps=[${dependsOn.join(',')}]'}'
        '${unmetDeps.isNotEmpty ? ' unmet=[${unmetDeps.join(',')}]' : ''}',
      );
      out.writeln(
        '  integrationStatus: ${found['integrationStatus'] ?? 'not_integrated'} '
        'workspaceArchived=${found['workspaceArchived'] == true}',
      );
      if (found['integratedCommitId'] != null) {
        out.writeln('  integratedCommitId: ${found['integratedCommitId']}');
      }
      if (found['integrationMergeChangeId'] != null) {
        out.writeln(
          '  integrationMergeChangeId: ${found['integrationMergeChangeId']}',
        );
      }
      if (found['finalizerCommitId'] != null) {
        out.writeln('  finalizerCommitId: ${found['finalizerCommitId']}');
      }
      if (found['squashedChangeId'] != null ||
          found['squashedCommitId'] != null) {
        out.writeln(
          '  squashedChangeId: ${found['squashedChangeId'] ?? '(none)'} '
          'squashedCommitId: ${found['squashedCommitId'] ?? '(none)'}',
        );
      }
      out.writeln('  targetWorkspaceDir: ${found['targetWorkspaceDir'] ?? ''}');
      out.writeln(
        '  workspaceName: ${found['workspaceName'] ?? ''} '
        'workingChangeId: ${found['workingChangeId'] ?? '(none)'}',
      );
      out.writeln(
        '  hasConflicts: ${found['hasConflicts'] == true} '
        'conflictedFiles: ${conflictedFiles.isEmpty ? '(none)' : conflictedFiles.join(', ')}',
      );
      out.writeln(
        '  assignee: ${found['assigneePersonaId'] ?? '(unassigned)'} '
        'reviewer: ${found['reviewerPersonaId'] ?? '(none)'}',
      );
      out.writeln(
        '  implementedBy: ${implementedBy.isEmpty ? '(none)' : implementedBy.join(', ')}',
      );
      out.writeln(
        '  assignedModel: ${found['assignedModel'] ?? '(auto)'} '
        'assignedReasoningEffort: ${found['assignedReasoningEffort'] ?? '(default)'}',
      );
      out.writeln(
        '  rework: ${found['reworkCount'] ?? 0}/${found['maxReworks'] ?? 0} '
        'replan: ${found['replanCount'] ?? 0}/${found['maxReplans'] ?? 0}',
      );
      out.writeln(
        '  budget: '
        'tokens=${budget['consumedTotalTokens'] ?? 0}/${budget['maxTotalTokens'] ?? '(unlimited)'} '
        'uncached=${budget['consumedUncachedPromptTokens'] ?? 0}/${budget['maxUncachedPromptTokens'] ?? '(unlimited)'} '
        'costMicroUsd=${budget['consumedCostMicroUsd'] ?? 0}/${budget['maxCostMicroUsd'] ?? '(unlimited)'}',
      );

      final diag = found['diagnosticReason'] as String?;
      if (diag != null && diag.isNotEmpty) {
        out.writeln('  diagnosticReason: $diag');
      }
      if (pendingInput.isNotEmpty) {
        final options =
            ((pendingInput['options'] as List<dynamic>?) ?? const <dynamic>[])
                .map((e) => e.toString())
                .toList(growable: false);
        out.writeln('  pendingInput:');
        out.writeln(
          '    escalationReason: ${pendingInput['escalationReason'] ?? '(none)'}',
        );
        out.writeln('    question: ${pendingInput['question'] ?? ''}');
        out.writeln(
          '    options: ${options.isEmpty ? '(none)' : options.join(', ')}',
        );
        final ctxSummary = pendingInput['contextSummary'] as String?;
        if (ctxSummary != null && ctxSummary.isNotEmpty) {
          out.writeln('    contextSummary: $ctxSummary');
        }
        out.writeln(
          '    requestedAtUtc: ${pendingInput['requestedAtUtc'] ?? ''}',
        );
      }

      final description = (found['description'] as String?) ?? '';
      out.writeln('  description:');
      if (description.isEmpty) {
        out.writeln('    (none)');
      } else {
        for (final line in const LineSplitter().convert(description)) {
          out.writeln('    $line');
        }
      }

      final ac = (found['acceptanceCriteria'] as String?) ?? '';
      out.writeln('  acceptanceCriteria:');
      if (ac.isEmpty) {
        out.writeln('    (none)');
      } else {
        for (final line in const LineSplitter().convert(ac)) {
          out.writeln('    $line');
        }
      }

      out.writeln('  discussionLog (${discussionLog.length}):');
      if (discussionLog.isEmpty) {
        out.writeln('    (no discussion entries)');
      } else {
        for (final entry in discussionLog) {
          final ts = entry['timestampUtc'] ?? '';
          final actorType = entry['actorType'] ?? '';
          final actorId = entry['actorId'] ?? '';
          final eventKind = entry['eventKind'] ?? '';
          final fromState = entry['fromState'];
          final toState = entry['toState'];
          final stateTransition = (fromState != null || toState != null)
              ? ' (${fromState ?? '?'} -> ${toState ?? '?'})'
              : '';
          out.writeln(
            '    [$ts] [$eventKind] $actorType:$actorId$stateTransition',
          );
          final msg = (entry['message'] as String?) ?? '';
          if (msg.isNotEmpty) {
            for (final line in const LineSplitter().convert(msg)) {
              out.writeln('      $line');
            }
          }
        }
      }
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      _writeKanbanRpcError(e);
      return const CliLineAction(failed: true);
    } on JsonRpcPeerClosedException catch (e) {
      out.writeln('[Kanban Error] ${e.message}');
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> _handleKanbanCreate(List<String> args) async {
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

    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      String? requireNext(String flag) {
        if (i + 1 >= args.length) {
          out.writeln('[Kanban Error] Missing value for $flag.');
          return null;
        }
        return args[++i];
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
          assigneePersonaId = _stripAtPrefix(val);
        case '--reviewer':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          reviewerPersonaId = _stripAtPrefix(val);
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
          autoStart = true;
        default:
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
        '_fm_agent_os/board_create',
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

  Future<CliLineAction> _handleKanbanUpdate(List<String> args) async {
    if (args.isEmpty || args.first.startsWith('-')) {
      out.writeln('[Kanban Error] Usage: /kanban update <cardId> [options]');
      return const CliLineAction(failed: true);
    }
    final cardId = args.first.trim();
    if (cardId.isEmpty) {
      out.writeln('[Kanban Error] Usage: /kanban update <cardId> [options]');
      return const CliLineAction(failed: true);
    }

    final updates = <String, dynamic>{};
    for (var i = 1; i < args.length; i++) {
      final arg = args[i];
      String? requireNext(String flag) {
        if (i + 1 >= args.length) {
          out.writeln('[Kanban Error] Missing value for $flag.');
          return null;
        }
        return args[++i];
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
          updates['assigneePersonaId'] =
              val.trim().toLowerCase() == 'none' ? null : _stripAtPrefix(val);
        case '--reviewer':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          updates['reviewerPersonaId'] =
              val.trim().toLowerCase() == 'none' ? null : _stripAtPrefix(val);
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
        '_fm_agent_os/board_update',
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

  Future<CliLineAction> _handleKanbanTransition(List<String> args) async {
    final positionals = <String>[];
    String? comment;
    var dispatchNext = false;
    String? actorType;
    String? actorPersonaId;

    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      String? requireNext(String flag) {
        if (i + 1 >= args.length) {
          out.writeln('[Kanban Error] Missing value for $flag.');
          return null;
        }
        return args[++i];
      }

      switch (arg) {
        case '--comment':
          final val = requireNext(arg);
          if (val == null) return const CliLineAction(failed: true);
          comment = val;
        case '--dispatch-next':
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
          actorPersonaId = _stripAtPrefix(val);
        default:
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
    final toState = _normalizeBoardCardState(rawToState);
    if (toState == null) {
      out.writeln(
        '[Kanban Error] (EINVAL: INVALID_CARD_STATE) Unknown card state "$rawToState".',
      );
      return const CliLineAction(failed: true);
    }

    try {
      final raw = await peer.sendRequest(
        '_fm_agent_os/board_transition',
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
      final nextTag =
          nextCard.isNotEmpty ? ' next=${nextCard['cardId']}' : '';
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

  Future<CliLineAction> _handleKanbanNext(List<String> args) async {
    var cwdOnly = false;
    for (final arg in args) {
      if (arg == '--cwd-only') {
        cwdOnly = true;
      } else {
        out.writeln('[Kanban Error] Usage: /kanban next [--cwd-only]');
        return const CliLineAction(failed: true);
      }
    }

    try {
      final raw = await peer.sendRequest(
        '_fm_agent_os/board_transition',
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

  Future<CliLineAction> _handleKanbanAnswer(List<String> args) async {
    final positionals = <String>[];
    String? selectedOption;
    var wait = false;

    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      if (arg == '--option') {
        if (i + 1 >= args.length) {
          out.writeln('[Kanban Error] Missing value for --option.');
          return const CliLineAction(failed: true);
        }
        selectedOption = args[++i];
      } else if (arg == '--wait') {
        wait = true;
      } else if (arg.startsWith('-')) {
        out.writeln('[Kanban Error] Unknown option "$arg" for /kanban answer.');
        return const CliLineAction(failed: true);
      } else {
        positionals.add(arg);
      }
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
        '_fm_agent_os/board_answer_input',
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

  Future<CliLineAction> _handleKanbanContinue(List<String> args) async {
    final positionals = <String>[];
    String? noteText;
    var wait = false;

    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      if (arg == '--text') {
        if (i + 1 >= args.length) {
          out.writeln('[Kanban Error] Missing value for --text.');
          return const CliLineAction(failed: true);
        }
        noteText = args[++i];
      } else if (arg == '--wait') {
        wait = true;
      } else if (arg.startsWith('-')) {
        out.writeln(
          '[Kanban Error] Unknown option "$arg" for /kanban continue.',
        );
        return const CliLineAction(failed: true);
      } else {
        positionals.add(arg);
      }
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
        '_fm_agent_os/board_answer_input',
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

  Future<CliLineAction> _handleKanbanReview(List<String> args) async {
    final positionals = <String>[];
    String? reviewerPersonaId;
    var wait = false;

    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      if (arg == '--reviewer') {
        if (i + 1 >= args.length) {
          out.writeln('[Kanban Error] Missing value for --reviewer.');
          return const CliLineAction(failed: true);
        }
        reviewerPersonaId = _stripAtPrefix(args[++i]);
      } else if (arg == '--wait') {
        wait = true;
      } else if (arg.startsWith('-')) {
        out.writeln('[Kanban Error] Unknown option "$arg" for /kanban review.');
        return const CliLineAction(failed: true);
      } else {
        positionals.add(arg);
      }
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
        '_fm_agent_os/board_run_review',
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

  Future<CliLineAction> _handleKanbanIntegrate(List<String> args) async {
    if (args.length != 1 ||
        args.first.trim().isEmpty ||
        args.first.startsWith('-')) {
      out.writeln('[Kanban Error] Usage: /kanban integrate <cardId>');
      return const CliLineAction(failed: true);
    }
    final cardId = args.first.trim();

    try {
      final raw = await peer.sendRequest(
        '_fm_agent_os/board_retry_integrate',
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

  Future<CliLineAction> _handleKanbanArchive(List<String> args) async {
    if (args.length != 1 ||
        args.first.trim().isEmpty ||
        args.first.startsWith('-')) {
      out.writeln('[Kanban Error] Usage: /kanban archive <cardId>');
      return const CliLineAction(failed: true);
    }
    final cardId = args.first.trim();

    try {
      final raw = await peer.sendRequest(
        '_fm_agent_os/board_archive',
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

  Future<CliLineAction> _handleKanbanDelete(List<String> args) async {
    String? cardId;
    var keepChange = false;
    var force = false;
    for (final arg in args) {
      if (arg == '--keep-change') {
        keepChange = true;
      } else if (arg == '--force' || arg == '-f') {
        force = true;
      } else if (arg.startsWith('-') || cardId != null) {
        out.writeln(
          '[Kanban Error] Usage: /kanban delete <cardId> [--keep-change] [--force]',
        );
        return const CliLineAction(failed: true);
      } else {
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
        '_fm_agent_os/board_delete',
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

  Future<CliLineAction> _handleKanbanPrune(List<String> args) async {
    final states = <String>[];
    var keepChange = false;
    var force = false;
    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      if (arg == '--state') {
        if (i + 1 >= args.length) {
          out.writeln(
            '[Kanban Error] Usage: /kanban prune [--state <state>...] [--keep-change] [--force]',
          );
          return const CliLineAction(failed: true);
        }
        states.add(args[++i].trim());
      } else if (arg == '--keep-change') {
        keepChange = true;
      } else if (arg == '--force' || arg == '-f') {
        force = true;
      } else {
        out.writeln(
          '[Kanban Error] Usage: /kanban prune [--state <state>...] [--keep-change] [--force]',
        );
        return const CliLineAction(failed: true);
      }
    }
    if (states.isEmpty) {
      states.add('done');
    }

    try {
      final raw = await peer.sendRequest(
        '_fm_agent_os/board_batch_delete',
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

  Future<CliLineAction> _handleKanbanPlanSquash(List<String> args) async {
    String? target;
    String? message;
    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      if (arg == '--message') {
        if (i + 1 >= args.length) {
          out.writeln('[Kanban Error] Missing value for --message.');
          return const CliLineAction(failed: true);
        }
        message = args[++i];
      } else if (arg.startsWith('-') || target != null) {
        out.writeln(
          '[Kanban Error] Usage: /kanban plan-squash <planDirOrCardId> [--message "<msg>"]',
        );
        return const CliLineAction(failed: true);
      } else {
        target = arg.trim();
      }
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
        '_fm_agent_os/board_plan_squash',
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

  /// Dispatches `/board` and its 4 subcommands ([D-1608]).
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
        '_fm_agent_os/shared_board_list',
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
    String? boardId;
    var rawMode = false;

    for (final arg in args) {
      if (arg == '--raw') {
        rawMode = true;
      } else if (arg.startsWith('-') || boardId != null) {
        out.writeln(
          '[Shared Board Error] Usage: /board read [boardId] [--raw]',
        );
        return const CliLineAction(failed: true);
      } else {
        boardId = arg;
      }
    }

    try {
      final raw = await peer.sendRequest(
        '_fm_agent_os/shared_board_get',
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
    String? boardId;
    String? filePath;
    String? title;
    var setActive = false;
    int? timeoutMs;

    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      if (arg == '--file') {
        if (i + 1 >= args.length) {
          out.writeln(
            '[Shared Board Error] Usage: /board append [boardId] --file <path> [--title <title>] [--set-active] [--timeout-ms <ms>]',
          );
          return const CliLineAction(failed: true);
        }
        filePath = args[++i];
      } else if (arg == '--title') {
        if (i + 1 >= args.length) {
          out.writeln('[Shared Board Error] Missing value for --title.');
          return const CliLineAction(failed: true);
        }
        title = args[++i];
      } else if (arg == '--set-active') {
        setActive = true;
      } else if (arg == '--timeout-ms') {
        if (i + 1 >= args.length) {
          out.writeln('[Shared Board Error] Missing value for --timeout-ms.');
          return const CliLineAction(failed: true);
        }
        final rawTimeout = args[++i];
        final parsed = int.tryParse(rawTimeout);
        if (parsed == null || parsed < 1) {
          out.writeln(
            '[Shared Board Error] Invalid --timeout-ms "$rawTimeout": expected an integer >= 1.',
          );
          return const CliLineAction(failed: true);
        }
        timeoutMs = parsed;
      } else if (arg.startsWith('-') || boardId != null) {
        out.writeln(
          '[Shared Board Error] Usage: /board append [boardId] --file <path> [--title <title>] [--set-active] [--timeout-ms <ms>]',
        );
        return const CliLineAction(failed: true);
      } else {
        boardId = arg;
      }
    }

    if (filePath == null || filePath.trim().isEmpty) {
      out.writeln(
        '[Shared Board Error] Usage: /board append [boardId] --file <path> [--title <title>] [--set-active] [--timeout-ms <ms>]',
      );
      return const CliLineAction(failed: true);
    }

    final resolvedPath = p.normalize(p.absolute(filePath));
    final entityType = FileSystemEntity.typeSync(resolvedPath);
    if (entityType != FileSystemEntityType.file) {
      out.writeln(
        '[Shared Board Error] (ENOENT: FILE_NOT_FOUND) Input file does not exist: $resolvedPath',
      );
      return const CliLineAction(failed: true);
    }

    final String decodedText;
    try {
      final bytes = File(resolvedPath).readAsBytesSync();
      decodedText = const Utf8Decoder(allowMalformed: false).convert(bytes);
    } on FormatException {
      // [D-3] Do not expose any file bytes or content fragments in error output.
      out.writeln(
        '[Shared Board Error] (EINVAL: INVALID_UTF8) Input file is not valid UTF-8: $resolvedPath',
      );
      return const CliLineAction(failed: true);
    } on FileSystemException catch (e) {
      out.writeln(
        '[Shared Board Error] (EIO: FILE_READ_ERROR) Failed to read input file "$resolvedPath": ${e.message}',
      );
      return const CliLineAction(failed: true);
    }

    final params = <String, dynamic>{
      ..._boardScopeParams(),
      'boardId': ?boardId,
      'title': ?title,
      'mode': 'append',
      'contentMarkdown': decodedText,
      'setActive': setActive,
    };

    try {
      final raw = await peer.sendRequest(
        '_fm_agent_os/shared_board_save',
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
        '"_fm_agent_os/shared_board_save" timed out after ${timeoutMs}ms. '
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
          '_fm_agent_os/shared_board_list',
          _boardScopeParams(),
        );
        final map = cliAsStringMap(raw);
        out.writeln(
          '[Shared Board Active] activeBoardId=${map['activeBoardId'] ?? '(none)'}',
        );
        return const CliLineAction();
      }

      final raw = await peer.sendRequest(
        '_fm_agent_os/shared_board_set_active',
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
