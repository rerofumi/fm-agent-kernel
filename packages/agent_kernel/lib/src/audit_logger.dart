import 'dart:async';
import 'dart:convert';

import 'package:agent_wire/agent_wire.dart' show SecretRedactor;
import 'package:path/path.dart' as p;

import 'io_payload_capper.dart';
import 'pcb.dart';
import 'prompt_cache_miss_monitor.dart';

export 'package:agent_wire/agent_wire.dart' show SecretRedactor;

/// Abstract audit log output destination separating Ring 0 [AuditLogger] from host I/O ([D-1321]).
abstract interface class AuditLogSink {
  /// Appends a single redacted JSONL record line for [sessionId] into [fileName].
  ///
  /// [AuditLogger] pre-sanitizes [sessionId] via [sanitizeSinglePathSegment].
  Future<void> appendRecord({
    required String sessionId,
    required String fileName,
    required String encodedJsonLine,
  });

  /// Flushes any buffered records to the underlying storage.
  Future<void> flush();
}

/// No-op [AuditLogSink] for headless or lightweight invocations that do not persist audit logs ([D-1321]).
final class NoopAuditLogSink implements AuditLogSink {
  const NoopAuditLogSink();

  @override
  Future<void> appendRecord({
    required String sessionId,
    required String fileName,
    required String encodedJsonLine,
  }) =>
      Future<void>.value();

  @override
  Future<void> flush() => Future<void>.value();
}

/// Captured record entry held by [InMemoryAuditLogSink] ([D-1321]).
final class InMemoryAuditRecord {
  const InMemoryAuditRecord({
    required this.sessionId,
    required this.fileName,
    required this.encodedJsonLine,
  });

  final String sessionId;
  final String fileName;
  final String encodedJsonLine;
}

/// Pure in-memory [AuditLogSink] for Ring 0 unit tests and headless inspection ([D-1321]).
final class InMemoryAuditLogSink implements AuditLogSink {
  final List<InMemoryAuditRecord> _records = <InMemoryAuditRecord>[];

  /// All captured records in append order.
  List<InMemoryAuditRecord> get records =>
      List<InMemoryAuditRecord>.unmodifiable(_records);

  /// Encoded JSON lines appended to [fileName] (e.g. `'syscalls.jsonl'`).
  List<String> linesFor(String fileName) => _records
      .where((r) => r.fileName == fileName)
      .map((r) => r.encodedJsonLine)
      .toList(growable: false);

  /// Convenience getter for `syscalls.jsonl` lines.
  List<String> get syscallsLines => linesFor('syscalls.jsonl');

  /// Convenience getter for `llm_io.jsonl` lines.
  List<String> get llmIoLines => linesFor('llm_io.jsonl');

  /// Clears all captured records.
  void clear() => _records.clear();

  @override
  Future<void> appendRecord({
    required String sessionId,
    required String fileName,
    required String encodedJsonLine,
  }) async {
    _records.add(
      InMemoryAuditRecord(
        sessionId: sessionId,
        fileName: fileName,
        encodedJsonLine: encodedJsonLine,
      ),
    );
  }

  @override
  Future<void> flush() => Future<void>.value();
}

/// Decision value recorded in `syscalls.jsonl` ([D-010]).
enum AuditDecision {
  allowed('ALLOWED'),
  approvedByUser('APPROVED_BY_USER'),
  deniedByPolicy('DENIED_BY_POLICY'),
  deniedByUser('DENIED_BY_USER'),
  hookBlocked('HOOK_BLOCKED'),
  invalidArgs('INVALID_ARGS'),
  quotaExceeded('QUOTA_EXCEEDED');

  const AuditDecision(this.wireValue);

  final String wireValue;
}

/// Structured record describing a single Hook intervention (block, rewrite,
/// enrichment, tail note, text replacement, or isolated exception) ([D-2905]).
class HookInterventionRecord {
  const HookInterventionRecord({
    required this.hookName,
    this.serviceId,
    required this.hookPoint,
    required this.action,
    this.reason,
  });

  final String hookName;
  final String? serviceId;
  final String hookPoint;
  final String action;
  final String? reason;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'hookName': hookName,
        if (serviceId != null) 'serviceId': serviceId,
        'hookPoint': hookPoint,
        'action': action,
        if (reason != null) 'reason': reason,
      };

  factory HookInterventionRecord.fromJson(Map<String, dynamic> json) {
    return HookInterventionRecord(
      hookName: json['hookName'] as String,
      serviceId: json['serviceId'] as String?,
      hookPoint: json['hookPoint'] as String,
      action: json['action'] as String,
      reason: json['reason'] as String?,
    );
  }
}

/// Structured audit record written to `syscalls.jsonl` ([D-010], [D-215], [D-2905]).
class SyscallAuditRecord {
  const SyscallAuditRecord({
    required this.seq,
    required this.timestamp,
    required this.sessionId,
    required this.pid,
    this.parentPid,
    this.processName,
    required this.ring,
    required this.syscallName,
    required this.argsSummary,
    required this.approvalRequired,
    required this.decision,
    required this.ok,
    this.errorCode,
    this.errorReason,
    required this.truncated,
    this.durationMs = 0,
    this.serviceId,
    this.serviceCommand,
    this.invokedViaAlias,
    this.jjChangeId,
    this.jjOpId,
    this.resultSummary,
    this.personaId,
    this.targetWorkspaceDir,
    this.hookInterventions,
  });

  final int seq;
  final DateTime timestamp;
  final String sessionId;
  final Pid pid;
  final Pid? parentPid;
  final String? processName;
  final ProtectionRing ring;
  final String syscallName;
  final Map<String, dynamic> argsSummary;
  final bool approvalRequired;
  final AuditDecision decision;
  final bool ok;
  final String? errorCode;
  final String? errorReason;
  final bool truncated;
  final int durationMs;
  final String? serviceId;
  final String? serviceCommand;
  final String? invokedViaAlias;
  final String? jjChangeId;
  final String? jjOpId;
  final Map<String, dynamic>? resultSummary;
  final String? personaId;
  final String? targetWorkspaceDir;
  final List<HookInterventionRecord>? hookInterventions;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'seq': seq,
      'timestamp': timestamp.toUtc().toIso8601String(),
      'sessionId': sessionId,
      'pid': pid,
      'parentPid': parentPid,
      'processName': processName,
      'ring': ring.name,
      'syscallName': syscallName,
      'argsSummary': argsSummary,
      'approvalRequired': approvalRequired,
      'decision': decision.wireValue,
      'ok': ok,
      'errorCode': errorCode,
      'errorReason': errorReason,
      'truncated': truncated,
      'durationMs': durationMs,
      if (serviceId != null) 'serviceId': serviceId,
      if (serviceCommand != null) 'serviceCommand': serviceCommand,
      if (invokedViaAlias != null) 'invokedViaAlias': invokedViaAlias,
      'jjChangeId': jjChangeId,
      'jjOpId': jjOpId,
      if (resultSummary != null) 'resultSummary': resultSummary,
      if (personaId != null) 'personaId': personaId,
      if (targetWorkspaceDir != null) 'targetWorkspaceDir': targetWorkspaceDir,
      if (hookInterventions != null && hookInterventions!.isNotEmpty)
        'hookInterventions': hookInterventions!
            .map((e) => e.toJson())
            .toList(growable: false),
    };
  }

  factory SyscallAuditRecord.fromJson(Map<String, dynamic> json) {
    final ringName = json['ring'] as String?;
    final ring = ProtectionRing.values.firstWhere(
      (r) => r.name == ringName,
      orElse: () => ProtectionRing.ring2,
    );
    final decisionWire = json['decision'] as String?;
    final decision = AuditDecision.values.firstWhere(
      (d) => d.wireValue == decisionWire,
      orElse: () => AuditDecision.deniedByPolicy,
    );
    final rawInterventions = json['hookInterventions'];
    List<HookInterventionRecord>? parsedInterventions;
    if (rawInterventions is List && rawInterventions.isNotEmpty) {
      final list = rawInterventions
          .whereType<Map<dynamic, dynamic>>()
          .map(
            (e) => HookInterventionRecord.fromJson(
              Map<String, dynamic>.from(e),
            ),
          )
          .toList(growable: false);
      if (list.isNotEmpty) {
        parsedInterventions = list;
      }
    }
    return SyscallAuditRecord(
      seq: json['seq'] as int,
      timestamp: DateTime.parse(json['timestamp'] as String).toUtc(),
      sessionId: json['sessionId'] as String,
      pid: json['pid'] as Pid,
      parentPid: json['parentPid'] as Pid?,
      processName: json['processName'] as String?,
      ring: ring,
      syscallName: json['syscallName'] as String,
      argsSummary: Map<String, dynamic>.from(
        (json['argsSummary'] as Map?) ?? const <String, dynamic>{},
      ),
      approvalRequired: (json['approvalRequired'] as bool?) ?? false,
      decision: decision,
      ok: (json['ok'] as bool?) ?? false,
      errorCode: json['errorCode'] as String?,
      errorReason: json['errorReason'] as String?,
      truncated: (json['truncated'] as bool?) ?? false,
      durationMs: (json['durationMs'] as int?) ?? 0,
      serviceId: json['serviceId'] as String?,
      serviceCommand: json['serviceCommand'] as String?,
      invokedViaAlias: json['invokedViaAlias'] as String?,
      jjChangeId: json['jjChangeId'] as String?,
      jjOpId: json['jjOpId'] as String?,
      resultSummary: json['resultSummary'] is Map
          ? Map<String, dynamic>.from(json['resultSummary'] as Map)
          : null,
      personaId: json['personaId'] as String?,
      targetWorkspaceDir: json['targetWorkspaceDir'] as String?,
      hookInterventions: parsedInterventions,
    );
  }
}

/// Structured telemetry record written to `llm_io.jsonl` ([D-010], [D-207], [D-215]).
class LlmIoAuditRecord {
  const LlmIoAuditRecord({
    required this.seq,
    required this.turnIndex,
    required this.timestamp,
    required this.sessionId,
    this.pid = 1,
    this.parentPid,
    this.processName,
    this.ring = ProtectionRing.ring2,
    required this.provider,
    required this.model,
    this.endpoint,
    required this.ok,
    this.errorCode,
    required this.promptTokens,
    required this.completionTokens,
    required this.totalTokens,
    this.cachedTokens,
    this.cacheWriteTokens,
    this.cacheHitRate,
    this.costMicroUsd,
    this.ttftMs,
    required this.durationMs,
    required this.toolCallsCount,
    this.effectiveWindowTokens,
    this.evictedPagesInStep = 0,
    this.residentCleanPages = 0,
    this.evictedCleanPages = 0,
    this.stalePagesCount = 0,
    this.swappedDirtyPagesInStep = 0,
    this.swappedDirtyPagesTotal = 0,
    this.swappedTurnGroupsInStep = 0,
    this.dirtySwapSkippedReason,
    this.requestDebug,
    this.responseDebug,
    this.personaId,
    this.targetWorkspaceDir,
    this.requestedReasoningEffort,
    this.effectiveReasoningEffort,
    this.reasoningEffortShifted,
    this.cacheMissWarning,
    this.hookInterventions,
  });

  final int seq;
  final int turnIndex;
  final DateTime timestamp;
  final String sessionId;
  final Pid pid;
  final Pid? parentPid;
  final String? processName;
  final ProtectionRing ring;
  final String provider;
  final String model;
  final String? endpoint;
  final bool ok;
  final String? errorCode;
  final int promptTokens;
  final int completionTokens;
  final int totalTokens;
  final int? cachedTokens;
  final int? cacheWriteTokens;
  final double? cacheHitRate;
  final int? costMicroUsd;
  final int? ttftMs;
  final int durationMs;
  final int toolCallsCount;
  final int? effectiveWindowTokens;
  final int evictedPagesInStep;
  final int residentCleanPages;
  final int evictedCleanPages;
  final int stalePagesCount;
  final int swappedDirtyPagesInStep;
  final int swappedDirtyPagesTotal;
  final int swappedTurnGroupsInStep;
  final String? dirtySwapSkippedReason;
  final Map<String, dynamic>? requestDebug;
  final Map<String, dynamic>? responseDebug;
  final String? personaId;
  final String? targetWorkspaceDir;
  final String? requestedReasoningEffort;
  final String? effectiveReasoningEffort;
  final bool? reasoningEffortShifted;
  final PromptCacheMissWarning? cacheMissWarning;
  final List<HookInterventionRecord>? hookInterventions;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'seq': seq,
      'turnIndex': turnIndex,
      'timestamp': timestamp.toUtc().toIso8601String(),
      'sessionId': sessionId,
      'pid': pid,
      'parentPid': parentPid,
      'processName': processName,
      'ring': ring.name,
      'provider': provider,
      'model': model,
      'endpoint': endpoint,
      'ok': ok,
      'errorCode': errorCode,
      'promptTokens': promptTokens,
      'completionTokens': completionTokens,
      'totalTokens': totalTokens,
      'cachedTokens': cachedTokens,
      'cacheWriteTokens': cacheWriteTokens,
      'cacheHitRate': cacheHitRate,
      'costMicroUsd': costMicroUsd,
      'ttftMs': ttftMs,
      'durationMs': durationMs,
      'toolCallsCount': toolCallsCount,
      'effectiveWindowTokens': effectiveWindowTokens,
      'evictedPagesInStep': evictedPagesInStep,
      'residentCleanPages': residentCleanPages,
      'evictedCleanPages': evictedCleanPages,
      'stalePagesCount': stalePagesCount,
      'swappedDirtyPagesInStep': swappedDirtyPagesInStep,
      'swappedDirtyPagesTotal': swappedDirtyPagesTotal,
      'swappedTurnGroupsInStep': swappedTurnGroupsInStep,
      if (dirtySwapSkippedReason != null)
        'dirtySwapSkippedReason': dirtySwapSkippedReason,
      if (requestDebug != null) 'requestDebug': requestDebug,
      if (responseDebug != null) 'responseDebug': responseDebug,
      if (personaId != null) 'personaId': personaId,
      if (targetWorkspaceDir != null) 'targetWorkspaceDir': targetWorkspaceDir,
      if (requestedReasoningEffort != null)
        'requestedReasoningEffort': requestedReasoningEffort,
      if (effectiveReasoningEffort != null)
        'effectiveReasoningEffort': effectiveReasoningEffort,
      if (reasoningEffortShifted != null)
        'reasoningEffortShifted': reasoningEffortShifted,
      if (cacheMissWarning != null)
        'cacheMissWarning': cacheMissWarning!.toJson(),
      if (hookInterventions != null && hookInterventions!.isNotEmpty)
        'hookInterventions': hookInterventions!
            .map((e) => e.toJson())
            .toList(growable: false),
    };
  }
}

/// Writes redacted JSONL audit records via an injected [AuditLogSink] ([D-003], [D-010], [D-803], [D-1321]).
///
/// Ring 0 [AuditLogger] performs no direct host file I/O: it handles redaction,
/// JSON serialization, single-segment `sessionId` sanitization, and poison-safe
/// serialized enqueueing before delegating writes to [sink].
class AuditLogger {
  AuditLogger({
    required this.workspaceHostRoot,
    required this.sessionId,
    SecretRedactor? redactor,
    this.personaId,
    this.targetWorkspaceDir,
    AuditLogSink? sink,
    Future<void> Function(String filePath, String line)? writeLineOverride,
  })  : redactor = redactor ?? SecretRedactor(),
        _sink = sink ?? const NoopAuditLogSink(),
        _writeLineOverride = writeLineOverride;

  static const String syscallsFileName = 'syscalls.jsonl';
  static const String llmIoFileName = 'llm_io.jsonl';

  final String workspaceHostRoot;
  final String sessionId;
  final SecretRedactor redactor;
  final String? personaId;
  final String? targetWorkspaceDir;
  final AuditLogSink _sink;
  final Future<void> Function(String filePath, String line)? _writeLineOverride;

  Future<void> _writeChain = Future<void>.value();

  /// Active audit sink receiving sanitized, redacted JSONL lines.
  AuditLogSink get sink => _sink;

  String get _safeSessionId =>
      sanitizeSinglePathSegment(sessionId, fallback: '_');

  /// Directory containing `syscalls.jsonl` and `llm_io.jsonl` for this session.
  String get sessionLogDirPath =>
      p.join(workspaceHostRoot, '.agent_os', 'logs', _safeSessionId);

  /// Full host path to `syscalls.jsonl`.
  String get syscallsLogPath => p.join(sessionLogDirPath, syscallsFileName);

  /// Full host path to `llm_io.jsonl`.
  String get llmIoLogPath => p.join(sessionLogDirPath, llmIoFileName);

  /// Appends a redacted [SyscallAuditRecord] to `syscalls.jsonl`.
  Future<void> logSyscall(SyscallAuditRecord record) {
    final json = record.toJson();
    if (!json.containsKey('personaId') && personaId != null) {
      json['personaId'] = personaId;
    }
    if (!json.containsKey('targetWorkspaceDir') && targetWorkspaceDir != null) {
      json['targetWorkspaceDir'] = targetWorkspaceDir;
    }
    final redacted = redactor.redactJson(json) as Map<String, dynamic>;
    return _enqueueAppend(syscallsFileName, jsonEncode(redacted));
  }

  /// Appends a redacted [LlmIoAuditRecord] to `llm_io.jsonl`.
  Future<void> logLlmIo(LlmIoAuditRecord record) {
    final json = record.toJson();
    if (!json.containsKey('personaId') && personaId != null) {
      json['personaId'] = personaId;
    }
    if (!json.containsKey('targetWorkspaceDir') && targetWorkspaceDir != null) {
      json['targetWorkspaceDir'] = targetWorkspaceDir;
    }
    final redacted = redactor.redactJson(json) as Map<String, dynamic>;
    return _enqueueAppend(llmIoFileName, jsonEncode(redacted));
  }

  /// Waits for all queued JSONL writes to finish and flushes [sink].
  Future<void> flush() async {
    await _writeChain;
    await _sink.flush();
  }

  Future<void> _enqueueAppend(String fileName, String jsonLine) {
    final safeSession = _safeSessionId;
    final filePath = p.join(sessionLogDirPath, fileName);
    final result = _writeChain.then((_) async {
      final override = _writeLineOverride;
      if (override != null) {
        await override(filePath, jsonLine);
        return;
      }
      await _sink.appendRecord(
        sessionId: safeSession,
        fileName: fileName,
        encodedJsonLine: jsonLine,
      );
    });
    // Keep internal chain alive after an I/O error while propagating the original
    // error to the caller of logSyscall/logLlmIo ([D-1203], [D-1321]).
    _writeChain = result.catchError((Object _, StackTrace _) {});
    return result;
  }
}
