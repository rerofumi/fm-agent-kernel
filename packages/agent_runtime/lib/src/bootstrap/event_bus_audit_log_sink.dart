import 'dart:convert';
import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';

import '../services/system_event_bus.dart';

/// Persistence-before-emit [AuditLogSink] wrapper forwarding redacted audit records
/// to [SystemEventBus] under `kernel.syscall.audited` and `kernel.llm.io` without
/// modifying Ring 0 `agent_kernel` ([D-2403]).
final class EventBusAuditLogSink implements AuditLogSink {
  EventBusAuditLogSink({
    required this.delegate,
    required this.eventBus,
    this.defaultPersonaId,
    void Function(String message)? onEmitError,
  }) : _onEmitError = onEmitError ?? _defaultErrorSink;

  final AuditLogSink delegate;
  final SystemEventBus eventBus;
  final String? defaultPersonaId;
  final void Function(String message) _onEmitError;

  static void _defaultErrorSink(String message) {
    stderr.writeln(message);
  }

  @override
  Future<void> appendRecord({
    required String sessionId,
    required String fileName,
    required String encodedJsonLine,
  }) async {
    // 1. Persistence first: propagate any storage failure without emitting.
    await delegate.appendRecord(
      sessionId: sessionId,
      fileName: fileName,
      encodedJsonLine: encodedJsonLine,
    );

    // 2. Emit redacted summary only for known audit JSONL streams; never fail appendRecord.
    final topic = switch (fileName) {
      AuditLogger.syscallsFileName => 'kernel.syscall.audited',
      AuditLogger.llmIoFileName => 'kernel.llm.io',
      _ => null,
    };
    if (topic == null || eventBus.isDisposed) {
      return;
    }

    try {
      final decoded = jsonDecode(encodedJsonLine);
      if (decoded is! Map<String, dynamic>) {
        return;
      }
      final payload = topic == 'kernel.syscall.audited'
          ? _buildSyscallPayload(decoded)
          : _buildLlmIoPayload(decoded);
      eventBus.publishKernel(topic, payload);
    } on Object catch (error) {
      _onEmitError(
        '[event_bus_audit_log_sink] failed to emit "$topic": $error',
      );
    }
  }

  Map<String, dynamic> _buildSyscallPayload(Map<String, dynamic> record) {
    return <String, dynamic>{
      'sessionId': record['sessionId'],
      'personaId': record['personaId'] ?? defaultPersonaId,
      'pid': record['pid'],
      'ring': record['ring'],
      'syscallName': record['syscallName'],
      'serviceId': record['serviceId'],
      'serviceCommand': record['serviceCommand'],
      'invokedViaAlias': record['invokedViaAlias'],
      'decision': record['decision'],
      'ok': record['ok'],
      'errorCode': record['errorCode'],
      'errorReason': record['errorReason'],
      'durationMs': record['durationMs'],
      'truncated': record['truncated'],
      'timestamp': record['timestamp'],
      if (record['hookInterventions'] is List &&
          (record['hookInterventions'] as List).isNotEmpty)
        'hookInterventions': record['hookInterventions'],
    };
  }

  Map<String, dynamic> _buildLlmIoPayload(Map<String, dynamic> record) {
    return <String, dynamic>{
      'sessionId': record['sessionId'],
      'personaId': record['personaId'] ?? defaultPersonaId,
      'turnIndex': record['turnIndex'],
      'provider': record['provider'],
      'model': record['model'],
      'ok': record['ok'],
      'errorCode': record['errorCode'],
      'promptTokens': record['promptTokens'],
      'completionTokens': record['completionTokens'],
      'totalTokens': record['totalTokens'],
      'cachedTokens': record['cachedTokens'],
      'cacheWriteTokens': record['cacheWriteTokens'],
      'cacheHitRate': record['cacheHitRate'],
      'durationMs': record['durationMs'],
      'toolCallsCount': record['toolCallsCount'],
      'effectiveWindowTokens': record['effectiveWindowTokens'],
      'evictedPagesInStep': record['evictedPagesInStep'],
      'residentCleanPages': record['residentCleanPages'],
      'evictedCleanPages': record['evictedCleanPages'],
      'stalePagesCount': record['stalePagesCount'],
      'swappedDirtyPagesInStep': record['swappedDirtyPagesInStep'],
      'swappedDirtyPagesTotal': record['swappedDirtyPagesTotal'],
      'swappedTurnGroupsInStep': record['swappedTurnGroupsInStep'],
      'cacheMissWarning': record['cacheMissWarning'],
      'timestamp': record['timestamp'],
      if (record['hookInterventions'] is List &&
          (record['hookInterventions'] as List).isNotEmpty)
        'hookInterventions': record['hookInterventions'],
    };
  }

  @override
  Future<void> flush() => delegate.flush();
}
