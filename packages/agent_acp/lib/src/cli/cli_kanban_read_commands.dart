import 'dart:convert';

import 'package:agent_kanban/agent_kanban.dart'
    show KanbanRpcMethods;
import 'package:agent_wire/agent_wire.dart';

import 'cli_args_cursor.dart';
import 'cli_mode_and_session_state.dart';

/// Handles read-only `/kanban list` and `/kanban show` commands plus shared
/// card state and integration-tag formatting helpers ([D-1607], [D-1819], [D-1922]).
class CliKanbanReadCommands {
  const CliKanbanReadCommands({
    required this.out,
    required this.peer,
    required this.state,
  });

  final StringSink out;
  final JsonRpcPeer peer;
  final CliSessionState state;

  static const Set<String> canonicalCardStates = <String>{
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

  static String? normalizeBoardCardState(String raw) {
    final norm = raw.trim().toLowerCase();
    if (norm == 'todo') {
      return 'backlog';
    }
    if (norm == 'running') {
      return 'in_progress';
    }
    return canonicalCardStates.contains(norm) ? norm : null;
  }

  static String stripAtPrefix(String raw) {
    final t = raw.trim();
    return t.startsWith('@') ? t.substring(1).trim() : t;
  }

  static String shortSha(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) {
      return '';
    }
    return trimmed.length > 8 ? trimmed.substring(0, 8) : trimmed;
  }

  static String formatIntegrationStatusTag(Map<String, dynamic> card) {
    final status = (card['integrationStatus'] as String?) ?? 'not_integrated';
    final archived = card['workspaceArchived'] == true;
    final squashedShort = shortSha(card['squashedCommitId'] as String?);
    final integratedShort = shortSha(card['integratedCommitId'] as String?);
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

  Map<String, dynamic> kanbanScopeParams() {
    return <String, dynamic>{
      if (state.sessionId != null) 'sessionId': state.sessionId,
      if (state.agentHomeDir != null) 'agentHomeDir': state.agentHomeDir,
      'cwd': state.cwd,
    };
  }

  void writeKanbanRpcError(JsonRpcException e) {
    CliIoHelpers.formatRpcError(out, '[Kanban Error]', e);
  }

  Future<CliLineAction> handleList(List<String> args) async {
    final cursor = CliArgsCursor(args);
    String? stateFilter;
    var cwdOnly = false;
    while (cursor.hasMore) {
      final stateFlag = cursor.takeFlagValue('--state', allowEquals: false);
      if (stateFlag.matched) {
        if (stateFlag.missingValue) {
          out.writeln(
            '[Kanban Error] Usage: /kanban list [--state <state>] [--cwd-only]',
          );
          return const CliLineAction(failed: true);
        }
        final rawState = stateFlag.value!;
        final normalized = normalizeBoardCardState(rawState);
        if (normalized == null) {
          out.writeln(
            '[Kanban Error] (EINVAL: INVALID_CARD_STATE) Unknown card state "$rawState".',
          );
          return const CliLineAction(failed: true);
        }
        stateFilter = normalized;
        continue;
      }
      if (cursor.takeFlag('--cwd-only')) {
        cwdOnly = true;
        continue;
      }
      out.writeln(
        '[Kanban Error] Usage: /kanban list [--state <state>] [--cwd-only]',
      );
      return const CliLineAction(failed: true);
    }

    try {
      final raw = await peer.sendRequest(
        KanbanRpcMethods.boardList,
        <String, dynamic>{
          ...kanbanScopeParams(),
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
        final intTag = formatIntegrationStatusTag(c);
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
      writeKanbanRpcError(e);
      return const CliLineAction(failed: true);
    } on JsonRpcPeerClosedException catch (e) {
      out.writeln('[Kanban Error] ${e.message}');
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> handleShow(List<String> args) async {
    if (args.length != 1 ||
        args.first.trim().isEmpty ||
        args.first.startsWith('-')) {
      out.writeln('[Kanban Error] Usage: /kanban show <cardId>');
      return const CliLineAction(failed: true);
    }
    final cardId = args.first.trim();

    try {
      final raw = await peer.sendRequest(
        KanbanRpcMethods.boardList,
        kanbanScopeParams(),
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
      final implementedBy =
          ((found['implementedByPersonaIds'] as List<dynamic>?) ??
                  const <dynamic>[])
              .map((e) => e.toString())
              .toList(growable: false);
      final dependsOn =
          ((found['dependsOnCardIds'] as List<dynamic>?) ?? const <dynamic>[])
              .map((e) => e.toString())
              .toList(growable: false);
      final unmetDeps = ((found['unmetDependencyCardIds'] as List<dynamic>?) ??
              const <dynamic>[])
          .map((e) => e.toString())
          .toList(growable: false);
      final integrationTag = formatIntegrationStatusTag(found);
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
      writeKanbanRpcError(e);
      return const CliLineAction(failed: true);
    } on JsonRpcPeerClosedException catch (e) {
      out.writeln('[Kanban Error] ${e.message}');
      return const CliLineAction(failed: true);
    }
  }
}
