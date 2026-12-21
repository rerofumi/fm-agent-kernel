import 'package:agent_drivers/agent_drivers.dart';
import 'package:path/path.dart' as p;

/// Canonical `jobType` strings owned by `GrowthSystemService` (`serviceId: 'growth'`) ([D-2501], [D-2509]).
abstract final class GrowthJobTypes {
  static const String serviceId = 'growth';
  static const String retrospective = 'retrospective';
  static const String memoryConsolidate = 'memory_consolidate';
  static const String telemetryOnly = 'telemetry_only';
}

/// Typed outcome summary persisted inside `BackgroundJobRecord.result` for growth jobs ([D-808], [D-2509]).
class GrowthJobResult {
  const GrowthJobResult({
    this.action,
    this.mutatedSkills = const <String>[],
    this.journalAppended = false,
    this.integratedChangeId,
    this.conflictedChangeId,
    this.conflictedCommitId,
    this.conflictedFiles = const <String>[],
    this.noopReason,
    this.errorMessage,
  });

  factory GrowthJobResult.fromJson(Map<String, dynamic> json) {
    final rawSkills = json['mutatedSkills'];
    final rawConflicts = json['conflictedFiles'];
    return GrowthJobResult(
      action: json['action'] as String?,
      mutatedSkills: rawSkills is List
          ? rawSkills.whereType<String>().toList(growable: false)
          : const <String>[],
      journalAppended: json['journalAppended'] == true,
      integratedChangeId: json['integratedChangeId'] as String?,
      conflictedChangeId: json['conflictedChangeId'] as String?,
      conflictedCommitId: json['conflictedCommitId'] as String?,
      conflictedFiles: rawConflicts is List
          ? rawConflicts.whereType<String>().toList(growable: false)
          : const <String>[],
      noopReason: json['noopReason'] as String?,
      errorMessage: json['errorMessage'] as String?,
    );
  }

  /// One of `'create'`, `'patch'`, `'consolidate'`, `'journal_append'`, `'noop'`, `'memory_consolidate'`.
  final String? action;
  final List<String> mutatedSkills;
  final bool journalAppended;
  final String? integratedChangeId;
  final String? conflictedChangeId;
  final String? conflictedCommitId;
  final List<String> conflictedFiles;
  final String? noopReason;
  final String? errorMessage;

  Map<String, dynamic> toJson() => <String, dynamic>{
        if (action != null) 'action': action,
        'mutatedSkills': mutatedSkills,
        'journalAppended': journalAppended,
        if (integratedChangeId != null)
          'integratedChangeId': integratedChangeId,
        if (conflictedChangeId != null)
          'conflictedChangeId': conflictedChangeId,
        if (conflictedCommitId != null)
          'conflictedCommitId': conflictedCommitId,
        if (conflictedFiles.isNotEmpty) 'conflictedFiles': conflictedFiles,
        if (noopReason != null) 'noopReason': noopReason,
        if (errorMessage != null) 'errorMessage': errorMessage,
      };
}

/// Codec mapping generic [BackgroundJobRecord] (`schemaVersion: 2` / legacy `v1`)
/// to and from growth-domain fields and wire-compatible JSON ([D-2501], [D-2509]).
abstract final class GrowthJobRecordCodec {
  /// Returns the canonical FIFO `scopeKey` for [personaId].
  static String scopeKeyForPersona(String personaId) =>
      'persona:${personaId.trim()}';

  /// Extracts `personaId` from [record.payload] (falling back to `scopeKey` prefix).
  static String personaIdOf(BackgroundJobRecord record) {
    final fromPayload = record.payload['personaId'];
    if (fromPayload is String && fromPayload.trim().isNotEmpty) {
      return fromPayload.trim();
    }
    const prefix = 'persona:';
    if (record.scopeKey.startsWith(prefix)) {
      final candidate = record.scopeKey.substring(prefix.length).trim();
      if (candidate.isNotEmpty) {
        return candidate;
      }
    }
    return 'default';
  }

  /// Extracts `originSessionId` from [record.payload].
  static String originSessionIdOf(BackgroundJobRecord record) {
    final raw = record.payload['originSessionId'];
    return raw is String ? raw : '';
  }

  /// Extracts `originTurnRange` from [record.payload].
  static List<int> originTurnRangeOf(BackgroundJobRecord record) {
    final raw = record.payload['originTurnRange'];
    if (raw is! List) {
      return const <int>[];
    }
    return raw.whereType<num>().map((n) => n.toInt()).toList(growable: false);
  }

  /// Extracts `triggerReason` from [record.payload].
  static String triggerReasonOf(BackgroundJobRecord record) {
    final raw = record.payload['triggerReason'];
    return raw is String ? raw : '';
  }

  /// Extracts the distilled `trajectory` map from [record.payload].
  static Map<String, dynamic> trajectoryOf(BackgroundJobRecord record) {
    final raw = record.payload['trajectory'];
    if (raw is Map<String, dynamic>) {
      return raw;
    }
    if (raw is Map) {
      return Map<String, dynamic>.from(raw);
    }
    return const <String, dynamic>{};
  }

  /// Decodes [record.result] into a typed [GrowthJobResult].
  static GrowthJobResult resultOf(BackgroundJobRecord record) =>
      GrowthJobResult.fromJson(record.result);

  /// Builds a generic `schemaVersion: 2` [BackgroundJobRecord] payload for a growth job.
  static Map<String, dynamic> buildPayload({
    required String personaId,
    required String originSessionId,
    List<int> originTurnRange = const <int>[],
    required String triggerReason,
    required Map<String, dynamic> trajectory,
  }) =>
      <String, dynamic>{
        'personaId': personaId.trim(),
        'originSessionId': originSessionId,
        'originTurnRange': originTurnRange,
        'triggerReason': triggerReason,
        'trajectory': trajectory,
      };

  /// Convenience factory creating a new generic [BackgroundJobRecord] owned by `'growth'`.
  static BackgroundJobRecord createRecord({
    required String jobId,
    required String agentHomeDir,
    required String personaId,
    required String originSessionId,
    List<int> originTurnRange = const <int>[],
    required String triggerReason,
    required Map<String, dynamic> trajectory,
    required String nowUtc,
    String jobType = GrowthJobTypes.retrospective,
    BackgroundJobStatus status = BackgroundJobStatus.pending,
    int recoveryAttempts = 0,
    GrowthJobResult result = const GrowthJobResult(),
  }) {
    final cleanPersona = personaId.trim();
    return BackgroundJobRecord(
      jobId: jobId,
      serviceId: GrowthJobTypes.serviceId,
      jobType: jobType,
      scopeKey: scopeKeyForPersona(cleanPersona),
      status: status,
      agentHomeDir: p.normalize(p.absolute(agentHomeDir)),
      createdAtUtc: nowUtc,
      updatedAtUtc: nowUtc,
      recoveryAttempts: recoveryAttempts,
      payload: buildPayload(
        personaId: cleanPersona,
        originSessionId: originSessionId,
        originTurnRange: originTurnRange,
        triggerReason: triggerReason,
        trajectory: trajectory,
      ),
      result: result.toJson(),
    );
  }

  /// Flattens a generic `schemaVersion: 2` [BackgroundJobRecord] into the legacy
  /// wire-compatible JSON shape expected by CLI `formatGrowthTimeline` and Web Workbench JS ([D-2509]).
  static Map<String, dynamic> toWireCompatJson(BackgroundJobRecord record) {
    final personaId = personaIdOf(record);
    final originSessionId = originSessionIdOf(record);
    final originTurnRange = originTurnRangeOf(record);
    final triggerReason = triggerReasonOf(record);
    final trajectory = trajectoryOf(record);
    final result = resultOf(record);
    return <String, dynamic>{
      'jobId': record.jobId,
      'serviceId': record.serviceId,
      'jobType': record.jobType,
      'kind': record.jobType,
      'scopeKey': record.scopeKey,
      'status': record.status.wireValue,
      'agentHomeDir': record.agentHomeDir,
      'personaId': personaId,
      'originSessionId': originSessionId,
      'originTurnRange': originTurnRange,
      'triggerReason': triggerReason,
      'createdAtUtc': record.createdAtUtc,
      'updatedAtUtc': record.updatedAtUtc,
      'recoveryAttempts': record.recoveryAttempts,
      'trajectory': trajectory,
      'result': result.toJson(),
    };
  }
}
