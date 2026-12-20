import 'package:agent_wire/agent_wire.dart';

import 'cli_args_cursor.dart';
import 'cli_session_renderer.dart';

/// Handles `/observer [summary|reset]` CLI diagnostics over `_fm_agent_os/observer/*`
/// JSON-RPC methods ([D-2409]).
class CliObserverCommands {
  const CliObserverCommands({
    required this.out,
    required this.peer,
    required this.state,
  });

  static const String _summaryMethod = '_fm_agent_os/observer/summary';
  static const String _resetMethod = '_fm_agent_os/observer/reset';

  final StringSink out;
  final JsonRpcPeer peer;
  final CliSessionState state;

  Future<CliLineAction> handleObserver(String trimmed) async {
    final arg = trimmed.length > '/observer'.length
        ? trimmed.substring('/observer'.length).trim()
        : '';
    final sub = arg.isEmpty ? 'summary' : arg;

    if (sub == 'reset') {
      return _handleReset();
    }
    if (sub == 'summary') {
      return _handleSummary();
    }
    out.writeln('Usage: /observer [summary|reset]');
    return const CliLineAction(failed: true);
  }

  Future<CliLineAction> _handleReset() async {
    try {
      await peer.sendRequest(_resetMethod, const <String, dynamic>{});
      out.writeln('[Observer] Telemetry counters reset.');
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      if (e.code == JsonRpcErrorCodes.methodNotFound) {
        out.writeln('Observer service is not mounted.');
        return const CliLineAction(failed: true);
      }
      CliIoHelpers.formatRpcError(
        out,
        '[Observer Error]',
        e,
        includeDataDetails: false,
      );
      return const CliLineAction(failed: true);
    }
  }

  Future<CliLineAction> _handleSummary() async {
    try {
      final raw = await peer.sendRequest(
        _summaryMethod,
        const <String, dynamic>{},
      );
      final summary = cliAsStringMap(raw);
      _printSummary(summary);
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      if (e.code == JsonRpcErrorCodes.methodNotFound) {
        out.writeln('Observer service is not mounted.');
        return const CliLineAction(failed: true);
      }
      CliIoHelpers.formatRpcError(
        out,
        '[Observer Error]',
        e,
        includeDataDetails: false,
      );
      return const CliLineAction(failed: true);
    }
  }

  void _printSummary(Map<String, dynamic> summary) {
    final totals = cliAsStringMap(summary['totals']);
    final avgHit = totals['avgCacheHitRate'];
    final avgHitText =
        avgHit is num ? '${(avgHit * 100).toStringAsFixed(1)}%' : 'n/a';
    final invRate = totals['invalidArgsRate'];
    final invRateText =
        invRate is num ? '${(invRate * 100).toStringAsFixed(1)}%' : '0.0%';

    out.writeln('[Observer Summary]');
    out.writeln(
      '  Totals: llmCalls=${totals['llmCalls'] ?? 0} '
      'tokens=${totals['totalTokens'] ?? 0} '
      '(prompt=${totals['promptTokens'] ?? 0}, completion=${totals['completionTokens'] ?? 0}, cached=${totals['cachedTokens'] ?? 0}) '
      'cacheHit=$avgHitText',
    );
    out.writeln(
      '  Syscalls: total=${totals['syscallTotal'] ?? 0} '
      'ok=${totals['syscallOk'] ?? 0} '
      'failed=${totals['syscallFailed'] ?? 0} '
      'invalidArgs=${totals['invalidArgsCount'] ?? 0} ($invRateText) '
      'denied=${totals['deniedCount'] ?? 0}',
    );
    out.writeln(
      '  Turns: completed=${totals['turnsCompleted'] ?? 0} '
      'ok=${totals['turnsOk'] ?? 0} '
      'failed=${totals['turnsFailed'] ?? 0} '
      'steps=${totals['totalSteps'] ?? 0} '
      'toolCalls=${totals['totalToolCallsExecuted'] ?? 0}',
    );

    _printBucketSection('Sessions', cliAsStringMap(summary['bySession']));
    _printBucketSection('Personas', cliAsStringMap(summary['byPersona']));
    _printBucketSection('Services', cliAsStringMap(summary['byService']));

    _printEventCounts('Kanban Events', cliAsStringMap(summary['kanbanEvents']));
    _printEventCounts(
      'SharedBoard Events',
      cliAsStringMap(summary['sharedBoardEvents']),
    );

    final warnings = summary['repeatedToolWarnings'];
    if (warnings is List && warnings.isNotEmpty) {
      out.writeln('  Repeated Tool Warnings (${warnings.length}):');
      for (final rawWarning in warnings) {
        final w = cliAsStringMap(rawWarning);
        out.writeln(
          '    - ${w['sessionId']} :: ${w['syscallKey']} '
          'count=${w['count']} consecutive=${w['consecutiveCount']} '
          'lastError=${w['lastErrorCode'] ?? '-'}',
        );
      }
    } else {
      out.writeln('  Repeated Tool Warnings: none');
    }
  }

  void _printBucketSection(String title, Map<String, dynamic> buckets) {
    if (buckets.isEmpty) {
      return;
    }
    out.writeln('  $title (${buckets.length}):');
    final keys = buckets.keys.toList()..sort();
    for (final key in keys) {
      final b = cliAsStringMap(buckets[key]);
      final invRate = b['invalidArgsRate'];
      final invRateText =
          invRate is num ? '${(invRate * 100).toStringAsFixed(1)}%' : '0.0%';
      out.writeln(
        '    - $key: tokens=${b['totalTokens'] ?? 0} '
        'llmCalls=${b['llmCalls'] ?? 0} '
        'syscalls=${b['syscallTotal'] ?? 0} '
        'invalidArgs=$invRateText',
      );
    }
  }

  void _printEventCounts(String title, Map<String, dynamic> counts) {
    if (counts.isEmpty) {
      out.writeln('  $title: none');
      return;
    }
    out.writeln('  $title:');
    final keys = counts.keys.toList()..sort();
    for (final key in keys) {
      out.writeln('    - $key: ${counts[key]}');
    }
  }
}
