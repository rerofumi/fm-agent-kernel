import 'dart:convert';

import 'package:agent_kernel/agent_kernel.dart';

/// Shared mutable CLI session metadata tracked across ACP requests and notifications ([D-1324]).
class CliSessionState {
  CliSessionState({
    this.cwd,
    this.agentHomeDir,
    this.personaId,
    this.contextId,
  });

  final String? cwd;
  final String? agentHomeDir;
  final String? personaId;
  final String? contextId;

  String? sessionId;
  String? currentModel;
  List<Map<String, dynamic>> modelOptions = <Map<String, dynamic>>[];
  String currentReasoningEffort = ReasoningEffort.defaultToken;
  List<Map<String, dynamic>> reasoningEffortOptions = <Map<String, dynamic>>[];
  String? jjChangeId;
  String? jjOpId;
  String? txState;
  int totalTokensUsed = 0;
  String? lastUsageSummary;
  bool turnActive = false;

  String? get defaultEffortLabel {
    for (final opt in reasoningEffortOptions) {
      if (opt['value'] == ReasoningEffort.defaultToken) {
        final name = opt['name'];
        if (name is String && name.trim().isNotEmpty) {
          return name.trim();
        }
      }
    }
    return null;
  }

  String formatEffortBannerSummary() {
    if (currentReasoningEffort == ReasoningEffort.defaultToken) {
      final label = defaultEffortLabel;
      return label != null ? 'default ($label)' : 'default';
    }
    return currentReasoningEffort;
  }

  void updateConfigOptions(Object? rawOptions) {
    if (rawOptions is! List) {
      return;
    }
    for (final item in rawOptions) {
      if (item is! Map) {
        continue;
      }
      final opt = Map<String, dynamic>.from(item);
      if (opt['id'] == 'model') {
        currentModel = opt['currentValue'] as String?;
        final rawList = opt['options'];
        if (rawList is List) {
          modelOptions = rawList
              .whereType<Map<dynamic, dynamic>>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList(growable: false);
        }
      } else if (opt['id'] == 'reasoning_effort') {
        final val = opt['currentValue'] as String?;
        if (val != null && val.trim().isNotEmpty) {
          currentReasoningEffort = val.trim();
        }
        final rawList = opt['options'];
        if (rawList is List) {
          reasoningEffortOptions = rawList
              .whereType<Map<dynamic, dynamic>>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList(growable: false);
        }
      }
    }
  }

  void updateJjMeta(Map<String, dynamic> meta) {
    if (meta.isEmpty) {
      return;
    }
    jjChangeId = (meta['jjChangeId'] as String?) ?? jjChangeId;
    jjOpId = (meta['jjOpId'] as String?) ?? jjOpId;
    txState = (meta['txState'] as String?) ?? txState;
  }

  void applyTurnSummary(Map<String, dynamic> summary) {
    if (summary.isEmpty) {
      return;
    }
    jjChangeId = (summary['jjChangeId'] as String?) ?? jjChangeId;
    jjOpId = (summary['jjOpId'] as String?) ?? jjOpId;
    txState = (summary['txState'] as String?) ?? txState;
    totalTokensUsed =
        (summary['totalTokensUsed'] as num?)?.toInt() ?? totalTokensUsed;
  }
}

/// Renders ACP `session/update` streams, ANSI color diffs, `[WARN:CacheMiss]`,
/// growth notifications, `/ps` snapshots, suspended summaries, and turn-ended summaries ([D-1324]).
class CliSessionRenderer {
  CliSessionRenderer({
    required this.out,
    required this.useColor,
  });

  final StringSink out;
  final bool useColor;

  bool _wroteThought = false;
  bool _wroteText = false;

  void resetTurnDisplay() {
    _wroteThought = false;
    _wroteText = false;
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
  }

  void printBanner({
    required String agentName,
    required String agentVersion,
    required String daemonExe,
    required String cwd,
    required CliSessionState state,
    required String permissionPolicySpec,
  }) {
    out.writeln('=== FM Agent OS — ACP CLI Client ===');
    out.writeln('Agent      : $agentName $agentVersion');
    out.writeln('Daemon     : $daemonExe');
    out.writeln('Workspace  : $cwd');
    out.writeln('Session ID : ${state.sessionId ?? '(none)'}');
    out.writeln('Model      : ${state.currentModel ?? '(default)'}');
    out.writeln('Effort     : ${state.formatEffortBannerSummary()}');
    out.writeln(
      'jj Head    : change=${state.jjChangeId ?? '(none)'} op=${state.jjOpId ?? '(none)'} tx=${state.txState ?? 'readOnly'}',
    );
    out.writeln('Policy     : $permissionPolicySpec');
    out.writeln('====================================');
  }

  /// Displays a `_fm_agent_os/growth_event` notification from the daemon ([D-811]).
  void handleGrowthEvent(Map<String, dynamic> params) {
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

  /// Renders a `session/update` stream event and updates [state].
  void handleSessionUpdate(
    Map<String, dynamic> params,
    CliSessionState state,
  ) {
    final update = cliAsStringMap(params['update']);
    final kind = update['sessionUpdate'] as String?;
    switch (kind) {
      case 'agent_thought_chunk':
        final content = cliAsStringMap(update['content']);
        final text = (content['text'] as String?) ?? '';
        if (text.isEmpty) {
          return;
        }
        if (!_wroteThought) {
          if (useColor) {
            out.write('\x1b[2m[Thought] ');
          } else {
            out.write('[Thought] ');
          }
          _wroteThought = true;
        }
        out.write(text);

      case 'agent_message_chunk':
        final content = cliAsStringMap(update['content']);
        final text = (content['text'] as String?) ?? '';
        if (text.isEmpty) {
          return;
        }
        if (_wroteThought) {
          if (useColor) {
            out.write('\x1b[0m');
          }
          out.writeln('');
          _wroteThought = false;
        }
        out.write(text);
        _wroteText = true;

      case 'tool_call':
        finishTurnDisplay();
        final id = update['toolCallId'] ?? '';
        final title = update['title'] ?? '';
        final toolKind = update['kind'] ?? 'other';
        out.writeln('[Tool ->] $title ($toolKind) [$id]');

      case 'tool_call_update':
        finishTurnDisplay();
        final id = update['toolCallId'] ?? '';
        final status = update['status'] ?? '';
        final jjMeta = cliAsStringMap(
          cliAsStringMap(update['_meta'])['fm_agent_os/jj'],
        );
        state.updateJjMeta(jjMeta);
        final changeId = jjMeta['jjChangeId'] ?? '(none)';
        final opId = jjMeta['jjOpId'] ?? '(none)';
        final decision = jjMeta['decision'] ?? '';
        out.writeln(
          '[Tool <-] $status [$id] (change=$changeId op=$opId decision=$decision)',
        );
        renderContentList(update['content']);

      case 'usage_update':
        finishTurnDisplay();
        final meta = cliAsStringMap(
          cliAsStringMap(update['_meta'])['fm_agent_os/llmTelemetry'],
        );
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
        out.writeln(line);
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

/// Safely converts a dynamic JSON map to `Map<String, dynamic>`.
Map<String, dynamic> cliAsStringMap(Object? value) {
  if (value is Map) {
    return Map<String, dynamic>.from(value);
  }
  return const <String, dynamic>{};
}
