import 'dart:convert';

import 'cli_mode_and_session_state.dart';

export 'cli_mode_and_session_state.dart';

/// Renders ACP `session/update` streams, ANSI color diffs, `[WARN:CacheMiss]`,
/// all 9 daemon async notifications, `/ps` snapshots, suspended summaries,
/// and turn-ended summaries ([D-1324], [D-1605], [D-1606], [D-1611]).
class CliSessionRenderer {
  CliSessionRenderer({
    required this.out,
    required this.useColor,
  });

  final StringSink out;
  final bool useColor;

  bool _wroteThought = false;
  bool _wroteText = false;
  String? _activeStreamActor;
  bool _currentSpeakerStreamedText = false;

  /// True when at least one Bot message was rendered during the current group turn ([D-1605]).
  bool renderedAnyGroupBotOutputInTurn = false;

  void resetTurnDisplay() {
    _wroteThought = false;
    _wroteText = false;
    _activeStreamActor = null;
    _currentSpeakerStreamedText = false;
    renderedAnyGroupBotOutputInTurn = false;
  }

  void finishTurnDisplay() {
    if (_wroteThought) {
      if (useColor) {
        out.write('\x1b[0m');
      }
      out.writeln('');
      _wroteThought = false;
    }
    if (_wroteText) {
      out.writeln('');
      _wroteText = false;
    }
    _activeStreamActor = null;
  }

  void printBanner({
    required String agentName,
    required String agentVersion,
    required String daemonExe,
    required String cwd,
    required CliSessionState state,
    required String permissionPolicySpec,
  }) {
    out.writeln('=== FM Agent OS (束石 / Tsuka-Ishi) — ACP CLI Client ===');
    out.writeln('Agent      : $agentName $agentVersion');
    out.writeln('Daemon     : $daemonExe');
    out.writeln(
      'Mode       : ${state.cliMode.wireValue} (${state.kernelModeWire})',
    );
    if (state.isBotMode) {
      out.writeln('Bot Home   : ${state.agentHomeDir ?? '(none)'}');
    }
    out.writeln('Workspace  : $cwd');
    if (state.isBotMode) {
      out.writeln('Target     : ${state.targetSummary}');
    }
    out.writeln('Session ID : ${state.sessionId ?? '(none)'}');
    out.writeln('Model      : ${state.currentModel ?? '(default)'}');
    out.writeln('Effort     : ${state.formatEffortBannerSummary()}');
    out.writeln(
      'jj Head    : change=${state.jjChangeId ?? '(none)'} op=${state.jjOpId ?? '(none)'} tx=${state.txState ?? 'readOnly'}',
    );
    out.writeln('Policy     : $permissionPolicySpec');
    out.writeln('====================================');
  }

  /// Displays a `_fm_agent_os/growth_event` notification from the daemon ([D-811], [D-1611]).
  void handleGrowthEvent(Map<String, dynamic> params, {bool quiet = false}) {
    if (quiet) {
      return;
    }
    finishTurnDisplay();
    final kind = params['kind'] ?? 'growth';
    final persona = params['personaId'] ?? 'default';
    final skills = params['skills'] is List
        ? (params['skills'] as List).join(', ')
        : '';
    final changeId = params['jjChangeId'] ?? '';
    out.writeln(
      '[Growth] kind=$kind persona=$persona'
      '${skills.isNotEmpty ? ' skills=[$skills]' : ''}'
      '${changeId.toString().isNotEmpty ? ' change=$changeId' : ''}',
    );
  }

  /// Displays a `_fm_agent_os/auto_approval_event` notification ([D-4203]).
  void handleAutoApprovalEvent(
    Map<String, dynamic> params, {
    bool quiet = false,
  }) {
    if (quiet) {
      return;
    }
    finishTurnDisplay();
    final syscall = params['syscallName'] ?? '(unknown)';
    final prob = params['probability'];
    final model = params['resolvedModel'];
    final probText = prob is num ? ' p=${prob.toStringAsFixed(2)}' : '';
    final modelText =
        model is String && model.isNotEmpty ? ' model=$model' : '';
    out.writeln('[AI判定 自動承認] syscall=$syscall$probText$modelText');
  }

  /// Displays a `_fm_agent_os/board_event` notification ([D-1611], [D-1818], [D-1819]).
  void handleBoardEvent(Map<String, dynamic> params, CliSessionState state) {
    if (state.quiet) {
      return;
    }
    finishTurnDisplay();
    final eventKind = (params['eventKind'] ?? params['kind'] ?? 'event').toString();
    final cardId = params['cardId'] ?? '(none)';
    final fromState = params['fromState'];
    final toState = params['toState'];
    final transitionPart = (fromState != null || toState != null)
        ? ' ${fromState ?? '?'}->${toState ?? '?'}'
        : '';
    final personaId = params['personaId'] ?? 'system';
    final details = cliAsStringMap(params['details']);
    final card = cliAsStringMap(params['card']);

    final suffixBuf = StringBuffer();
    switch (eventKind) {
      case 'card_integration_started':
        suffixBuf.write(' status=integrating');
      case 'card_integrated':
        final status =
            details['integrationStatus'] ?? card['integrationStatus'];
        final commitId =
            details['integratedCommitId'] ?? card['integratedCommitId'];
        final finalizerCommit =
            details['finalizerCommitId'] ?? card['finalizerCommitId'];
        if (status != null) {
          suffixBuf.write(' status=$status');
        }
        if (commitId != null) {
          suffixBuf.write(' commit=$commitId');
        }
        if (finalizerCommit != null) {
          suffixBuf.write(' finalizer=$finalizerCommit');
        }
      case 'card_integration_failed':
        final reason = details['reason'] ?? card['diagnosticReason'];
        final rawConflicts =
            details['conflictedFiles'] ?? card['conflictedFiles'];
        final conflicts = rawConflicts is List
            ? rawConflicts.map((e) => e.toString()).toList(growable: false)
            : const <String>[];
        final msg = params['message'] ?? details['message'];
        if (reason != null) {
          suffixBuf.write(' reason=$reason');
        }
        if (conflicts.isNotEmpty) {
          suffixBuf.write(' conflicts=[${conflicts.join(',')}]');
        }
        if (msg is String && msg.isNotEmpty) {
          suffixBuf.write(' message="$msg"');
        }
      case 'card_workspace_archived':
        final wsName = details['workspaceName'] ?? card['workspaceName'];
        if (wsName != null) {
          suffixBuf.write(' workspace=$wsName');
        }
      case 'plan_squashed':
        final planDir = details['planDir'] ?? params['planDir'];
        final sqChange = details['squashedChangeId'] ??
            params['squashedChangeId'] ??
            card['squashedChangeId'];
        final sqCommit = details['squashedCommitId'] ??
            params['squashedCommitId'] ??
            card['squashedCommitId'];
        if (planDir != null) {
          suffixBuf.write(' plan=$planDir');
        }
        if (sqChange != null) {
          suffixBuf.write(' squashedChangeId=$sqChange');
        }
        if (sqCommit != null) {
          suffixBuf.write(' squashedCommitId=$sqCommit');
        }
    }

    out.writeln(
      '[Kanban Event] kind=$eventKind card=$cardId$transitionPart actor=@$personaId$suffixBuf',
    );
  }

  /// Displays a `_fm_agent_os/shared_board_event` notification ([D-1611]).
  ///
  /// Strictly enforces D-3: never reads or outputs `board['contentMarkdown']`.
  void handleSharedBoardEvent(
    Map<String, dynamic> params,
    CliSessionState state,
  ) {
    if (state.quiet) {
      return;
    }
    finishTurnDisplay();
    final eventKind = params['eventKind'] ?? 'updated';
    final activeBoardId = params['activeBoardId'] ?? '(none)';
    final actorType = params['actorType'] ?? 'unknown';
    final actorId = params['actorId'] ?? 'unknown';
    final board = cliAsStringMap(params['board']);
    final boardId = board['boardId'] ?? '(none)';
    final charCount = board['charCount'];
    final charPart = charCount != null ? ' chars=$charCount' : '';
    out.writeln(
      '[Shared Board Event] kind=$eventKind boardId=$boardId '
      'active=$activeBoardId by=$actorType:$actorId$charPart',
    );
  }

  /// Displays a `_fm_agent_os/chat_event` notification with deduplication against
  /// streamed `session/update` chunks ([D-1605] §5.3, [D-1611]).
  void handleChatEvent(Map<String, dynamic> params, CliSessionState state) {
    final eventKind = (params['eventKind'] as String?) ?? '';
    switch (eventKind) {
      case 'speaking_state':
        final activity = (params['activity'] as String?) ?? '';
        final personaId = (params['personaId'] as String?) ?? 'bot';
        if (activity == 'speaking') {
          finishTurnDisplay();
          _currentSpeakerStreamedText = false;
          _activeStreamActor = null;
          if (!state.quiet) {
            out.writeln(
              '[Group] @$personaId speaking '
              '(turn ${params['botTurnCount'] ?? 0}/${params['maxBotTurns'] ?? 6})...',
            );
          }
        } else if (activity == 'checking_intent') {
          _currentSpeakerStreamedText = false;
          _activeStreamActor = null;
        } else if (activity == 'passed') {
          if (!state.quiet) {
            finishTurnDisplay();
            out.writeln('[Group] @$personaId passed.');
          }
        }

      case 'message_appended':
        final entry = cliAsStringMap(params['entry']);
        final entryKind = (entry['kind'] as String?) ?? '';
        if (entryKind == 'user_message') {
          if (state.groupTurnActive) {
            return;
          }
          if (!state.quiet) {
            finishTurnDisplay();
            out.writeln('[User] ${entry['text'] ?? ''}');
          }
        } else if (entryKind == 'bot_message') {
          if (state.groupTurnActive && _currentSpeakerStreamedText) {
            finishTurnDisplay();
            _currentSpeakerStreamedText = false;
            return;
          }
          finishTurnDisplay();
          final pId = (entry['personaId'] as String?) ??
              (params['personaId'] as String?) ??
              'bot';
          final text = (entry['text'] as String?) ?? '';
          out.writeln('[@$pId] $text');
          renderedAnyGroupBotOutputInTurn = true;
        } else if (entryKind == 'task_notification') {
          if (!state.quiet) {
            finishTurnDisplay();
            out.writeln('[Chat Task] ${entry['text'] ?? ''}');
          }
        } else if (entryKind == 'system_notice') {
          if (!state.quiet) {
            finishTurnDisplay();
            out.writeln('[Group Notice] ${entry['text'] ?? ''}');
          }
        }

      case 'task_notification':
        if (!state.quiet) {
          final entry = cliAsStringMap(params['entry']);
          finishTurnDisplay();
          out.writeln('[Chat Task] ${entry['text'] ?? params['text'] ?? ''}');
        }

      case 'system_notice':
        if (!state.quiet) {
          final entry = cliAsStringMap(params['entry']);
          finishTurnDisplay();
          out.writeln('[Group Notice] ${entry['text'] ?? params['text'] ?? ''}');
        }

      case 'group_round_finished':
        if (state.groupTurnActive) {
          return;
        }
        if (!state.quiet) {
          finishTurnDisplay();
          final speakers = params['speakers'] is List
              ? (params['speakers'] as List).map((e) => e.toString()).join(', ')
              : '';
          out.writeln(
            '[Group Round] protocol=${params['protocol'] ?? state.groupProtocol} '
            'turns=${params['botTurnCount'] ?? params['botTurnsExecuted'] ?? 0}/'
            '${params['maxBotTurns'] ?? 6} '
            'stopReason=${params['stopReason'] ?? 'unknown'} '
            'speakers=[$speakers]',
          );
        }
    }
  }

  /// Handles a `_fm_agent_os/persona_event` notification ([D-1611]).
  ///
  /// Always evicts deleted personas from [state] cache even when `--quiet` is active.
  void handlePersonaEvent(Map<String, dynamic> params, CliSessionState state) {
    final eventKind = (params['eventKind'] as String?) ?? 'updated';
    final personaId = (params['personaId'] as String?) ?? '';
    if (eventKind == 'persona_deleted' && personaId.isNotEmpty) {
      state.evictDeletedPersona(personaId);
    }
    if (state.quiet) {
      return;
    }
    finishTurnDisplay();
    out.writeln(
      '[Persona Event] kind=$eventKind persona=@$personaId '
      'reloaded=${params['reloadedSessionCount'] ?? 0}',
    );
  }

  /// Displays a `_fm_agent_os/workspace_event` notification ([D-1611]).
  void handleWorkspaceEvent(
    Map<String, dynamic> params,
    CliSessionState state,
  ) {
    if (state.suppressWorkspaceEventNotice || state.quiet) {
      return;
    }
    finishTurnDisplay();
    out.writeln(
      '[Workspace Event] mode=${params['mode'] ?? 'unknown'} '
      'cwd=${params['cwd'] ?? '(none)'} '
      'botHome=${params['agentHomeDir'] ?? '(none)'}',
    );
  }

  /// Displays a `_fm_agent_os/team_event` notification ([D-1611]).
  void handleTeamEvent(Map<String, dynamic> params, CliSessionState state) {
    if (state.quiet) {
      return;
    }
    finishTurnDisplay();
    final eventKind = params['eventKind'] ?? 'event';
    final personaId = params['personaId'] ?? 'system';
    final target = (params['targetPersonaId'] as String?)?.trim();
    final targetPart =
        (target != null && target.isNotEmpty) ? ' target=@$target' : '';
    final summary = params['summary'] ?? '';
    out.writeln(
      '[Team Event] kind=$eventKind actor=@$personaId$targetPart summary="$summary"',
    );
  }

  /// Renders a `session/update` stream event and updates [state] ([D-1605] §5.3).
  void handleSessionUpdate(
    Map<String, dynamic> params,
    CliSessionState state,
  ) {
    final update = cliAsStringMap(params['update']);
    final kind = update['sessionUpdate'] as String?;
    final metaMap = cliAsStringMap(update['_meta']);
    final actorMap = cliAsStringMap(metaMap['fm_agent_os/actor']);
    final rawActorPersona = (actorMap['personaId'] as String?)?.trim();
    final actorPersona = (rawActorPersona != null && rawActorPersona.isNotEmpty)
        ? rawActorPersona
        : null;
    final actorContext = (actorMap['contextId'] as String?)?.trim();

    final bool useActorPrefix;
    if (!state.isBotMode) {
      useActorPrefix = false;
    } else if (state.groupTurnActive || actorContext == 'chat:group') {
      useActorPrefix = actorPersona != null;
    } else if (state.targetKind == CliTargetKind.direct &&
        actorPersona != null &&
        actorContext != null &&
        actorContext != 'chat:direct:${state.activeDirectPersonaId}' &&
        actorContext != state.activeContextId) {
      useActorPrefix = true;
    } else if (state.targetKind == CliTargetKind.group &&
        actorPersona != null) {
      useActorPrefix = true;
    } else {
      useActorPrefix = false;
    }

    switch (kind) {
      case 'agent_thought_chunk':
        final content = cliAsStringMap(update['content']);
        final text = (content['text'] as String?) ?? '';
        if (text.isEmpty) {
          return;
        }
        if (useActorPrefix &&
            _activeStreamActor != null &&
            _activeStreamActor != actorPersona) {
          finishTurnDisplay();
        }
        if (!_wroteThought) {
          final prefix =
              useActorPrefix ? '[@$actorPersona][Thought] ' : '[Thought] ';
          if (useColor) {
            out.write('\x1b[2m$prefix');
          } else {
            out.write(prefix);
          }
          _wroteThought = true;
          if (useActorPrefix) {
            _activeStreamActor = actorPersona;
          }
        }
        out.write(text);

      case 'agent_message_chunk':
        final content = cliAsStringMap(update['content']);
        final text = (content['text'] as String?) ?? '';
        if (text.isEmpty) {
          return;
        }
        if (useActorPrefix &&
            _activeStreamActor != null &&
            _activeStreamActor != actorPersona) {
          finishTurnDisplay();
        }
        if (_wroteThought) {
          if (useColor) {
            out.write('\x1b[0m');
          }
          out.writeln('');
          _wroteThought = false;
        }
        if (useActorPrefix && (!_wroteText || _activeStreamActor != actorPersona)) {
          out.write('[@$actorPersona] ');
          _activeStreamActor = actorPersona;
        }
        out.write(text);
        _wroteText = true;
        if (state.groupTurnActive || actorContext == 'chat:group') {
          _currentSpeakerStreamedText = true;
          renderedAnyGroupBotOutputInTurn = true;
        }

      case 'tool_call':
        finishTurnDisplay();
        final id = update['toolCallId'] ?? '';
        final title = update['title'] ?? '';
        final toolKind = update['kind'] ?? 'other';
        final toolTag = useActorPrefix ? '[Tool -> @$actorPersona]' : '[Tool ->]';
        out.writeln('$toolTag $title ($toolKind) [$id]');

      case 'tool_call_update':
        finishTurnDisplay();
        final id = update['toolCallId'] ?? '';
        final status = update['status'] ?? '';
        final jjMeta = cliAsStringMap(metaMap['fm_agent_os/jj']);
        state.updateJjMeta(jjMeta);
        final changeId = jjMeta['jjChangeId'] ?? '(none)';
        final opId = jjMeta['jjOpId'] ?? '(none)';
        final decision = jjMeta['decision'] ?? '';
        final toolTag = useActorPrefix ? '[Tool <- @$actorPersona]' : '[Tool <-]';
        out.writeln(
          '$toolTag $status [$id] (change=$changeId op=$opId decision=$decision)',
        );
        renderContentList(update['content']);

      case 'usage_update':
        finishTurnDisplay();
        final meta = cliAsStringMap(metaMap['fm_agent_os/llmTelemetry']);
        final provider = meta['provider'] ?? 'unknown';
        final model = meta['model'] ?? 'unknown';
        final prompt = (meta['promptTokens'] as num?)?.toInt() ?? 0;
        final completion = (meta['completionTokens'] as num?)?.toInt() ?? 0;
        final cached = meta['cachedTokens'];
        final hitRate = meta['cacheHitRate'] as num?;
        final durationMs = (meta['durationMs'] as num?)?.toInt() ?? 0;
        final cachedStr = cached == null ? 'null' : '$cached';
        final pctStr = hitRate != null
            ? '${(hitRate * 100).toStringAsFixed(2)}%'
            : 'n/a';
        final costMap = cliAsStringMap(update['cost']);
        final costAmt = costMap['amount'];
        final costPart = costAmt != null ? ' | cost=\$$costAmt' : '';
        final line =
            '[Usage] $provider/$model | prompt=$prompt (cached=$cachedStr, $pctStr) | completion=$completion | ${durationMs}ms$costPart';
        state.lastUsageSummary = line;
        if (!state.quiet) {
          out.writeln(line);
        }
        final cacheWarn = cliAsStringMap(meta['cacheMissWarning']);
        if (cacheWarn.isNotEmpty) {
          final warnMsg = (cacheWarn['message'] as String?) ??
              'Prompt cache miss streak (${cacheWarn['consecutiveMisses']} consecutive steps, prompt=${cacheWarn['promptTokens']}) on $provider/$model.';
          out.writeln('[WARN:CacheMiss] $warnMsg');
        }

      case 'config_option_update':
        state.updateConfigOptions(update['configOptions']);
    }
  }

  /// Writes formatted `/ps` output from a `_fm_agent_os/processes` response ([D-018], [D-504]).
  void writeProcessesSnapshot(Map<String, dynamic> map) {
    final lead = cliAsStringMap(map['lead']);
    final procs = map['processes'] is List
        ? (map['processes'] as List).whereType<Map<dynamic, dynamic>>()
        : const Iterable<Map<dynamic, dynamic>>.empty();
    out.writeln(
      '[PS] lead pid=${lead['pid']} state=${lead['state']} '
      'suspended=${lead['isSuspended']} change=${lead['jjChangeId']}',
    );
    for (final pItem in procs) {
      final hb = pItem['heartbeat'];
      final hbSuffix = hb is Map
          ? ' step=${hb['currentStep']}/${hb['maxSteps']} idle=${hb['idleMs']}ms'
          : '';
      final effortSuffix = pItem['reasoningEffort'] != null
          ? ' effort=${pItem['reasoningEffort']}'
          : '';
      out.writeln(
        '  pid=${pItem['pid']} profile=${pItem['profile']} '
        'state=${pItem['state']} model=${pItem['model']}$effortSuffix '
        'ws=${pItem['workspaceName'] ?? '(none)'} '
        'change=${pItem['workingChangeId'] ?? '(none)'}$hbSuffix',
      );
    }
  }

  /// Writes `[Session Suspended: ...]` details for suspended turns.
  void writeSuspendedSummary(Map<String, dynamic> summary) {
    final detail = summary['stopReasonDetail'] ?? 'suspended';
    out.writeln('[Session Suspended: $detail]');
    final pending = cliAsStringMap(summary['pendingInput']);
    if (pending.isNotEmpty) {
      out.writeln('  question: ${pending['question']}');
      final options = pending['options'];
      if (options is List && options.isNotEmpty) {
        out.writeln('  options : ${options.join(' | ')}');
      }
      if (pending['contextSummary'] != null) {
        out.writeln('  context : ${pending['contextSummary']}');
      }
      out.writeln('  Use /answer <your response> to resume.');
    }
    final block = cliAsStringMap(summary['blockReport']);
    if (block.isNotEmpty) {
      out.writeln('  blocker : ${block['blockerType']} - ${block['reason']}');
      if (block['details'] != null) {
        out.writeln('  details : ${block['details']}');
      }
    }
  }

  /// Writes `[Turn ended: stopReason=...]` and any structured `turnSummary.error`
  /// details to [out] when `stopReason != 'end_turn'` ([D-001]).
  void writeTurnEndedSummary(String stopReason, Map<String, dynamic> summary) {
    if (stopReason == 'end_turn') {
      return;
    }
    out.writeln('[Turn ended: stopReason=$stopReason]');
    final errMap = cliAsStringMap(summary['error']);
    if (errMap.isNotEmpty) {
      final code = (errMap['code'] as String?)?.trim() ?? '';
      final reason = (errMap['reason'] as String?)?.trim() ?? '';
      final message = (errMap['message'] as String?)?.trim() ?? '';
      final hint = (errMap['hint'] as String?)?.trim() ?? '';
      if (reason.isNotEmpty || code.isNotEmpty) {
        final tag = (reason.isNotEmpty && code.isNotEmpty)
            ? '$reason ($code)'
            : (reason.isNotEmpty ? reason : code);
        out.writeln('  reason: $tag');
      }
      if (message.isNotEmpty) {
        out.writeln('  detail: $message');
      }
      if (hint.isNotEmpty) {
        out.writeln('  hint: $hint');
      }
    }
  }

  /// Renders diff and text content blocks with optional ANSI coloring.
  void renderContentList(Object? rawContent, {StringBuffer? captureTo}) {
    if (rawContent is! List) {
      return;
    }
    for (final item in rawContent) {
      if (item is! Map) {
        continue;
      }
      final block = Map<String, dynamic>.from(item);
      final type = block['type'];
      if (type == 'diff') {
        final path = (block['path'] as String?) ?? '';
        final oldText = block['oldText'] as String?;
        final newText = (block['newText'] as String?) ?? '';
        _writeLine('--- $path (before)', captureTo);
        if (oldText != null) {
          for (final l in const LineSplitter().convert(oldText)) {
            _writeColoredLine('- $l', '\x1b[31m', captureTo);
          }
        } else {
          _writeLine('  (new file)', captureTo);
        }
        _writeLine('+++ $path (after)', captureTo);
        for (final l in const LineSplitter().convert(newText)) {
          _writeColoredLine('+ $l', '\x1b[32m', captureTo);
        }
      } else if (type == 'content') {
        final inner = cliAsStringMap(block['content']);
        final text = inner['text'];
        if (text is String && text.trim().isNotEmpty) {
          for (final l in const LineSplitter().convert(text.trimRight())) {
            if (l.startsWith('+') && !l.startsWith('+++')) {
              _writeColoredLine(l, '\x1b[32m', captureTo);
            } else if (l.startsWith('-') && !l.startsWith('---')) {
              _writeColoredLine(l, '\x1b[31m', captureTo);
            } else {
              _writeLine(l, captureTo);
            }
          }
        }
      }
    }
  }

  void _writeLine(String line, StringBuffer? captureTo) {
    out.writeln(line);
    captureTo?.writeln(line);
  }

  void _writeColoredLine(
    String line,
    String ansiColor,
    StringBuffer? captureTo,
  ) {
    if (useColor) {
      out.writeln('$ansiColor$line\x1b[0m');
    } else {
      out.writeln(line);
    }
    captureTo?.writeln(line);
  }
}
