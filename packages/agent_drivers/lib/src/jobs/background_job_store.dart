import 'dart:convert';
import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

/// Kind of persistent background job stored under `<agentHomeDir>/.agent_os/jobs/` ([D-808]).
enum BackgroundJobKind {
  retrospective('retrospective'),
  memoryConsolidate('memory_consolidate'),
  telemetryOnly('telemetry_only');

  const BackgroundJobKind(this.wireValue);

  final String wireValue;

  static BackgroundJobKind? tryParse(String? raw) {
    final normalized = raw?.trim().toLowerCase();
    for (final value in BackgroundJobKind.values) {
      if (value.wireValue == normalized) {
        return value;
      }
    }
    return null;
  }
}

/// Lifecycle status of a persistent background job ([D-808], [D-814]).
enum BackgroundJobStatus {
  pending('pending'),
  running('running'),
  completed('completed'),
  noop('noop'),
  conflictPending('conflict_pending'),
  failed('failed'),
  cancelled('cancelled');

  const BackgroundJobStatus(this.wireValue);

  final String wireValue;

  static BackgroundJobStatus? tryParse(String? raw) {
    final normalized = raw?.trim().toLowerCase();
    for (final value in BackgroundJobStatus.values) {
      if (value.wireValue == normalized) {
        return value;
      }
    }
    return null;
  }
}

/// Outcome metadata attached to a [BackgroundJobRecord] ([D-808], [D-814]).
class BackgroundJobResult {
  BackgroundJobResult({
    this.action,
    List<String> mutatedSkills = const <String>[],
    this.journalAppended = false,
    this.integratedChangeId,
    this.conflictedChangeId,
    this.conflictedCommitId,
    List<String> conflictedFiles = const <String>[],
    this.noopReason,
    this.errorMessage,
  })  : mutatedSkills = List<String>.unmodifiable(mutatedSkills),
        conflictedFiles = List<String>.unmodifiable(conflictedFiles);

  factory BackgroundJobResult.fromJson(Map<String, dynamic> json) {
    List<String> readStrList(String key) {
      final raw = json[key];
      if (raw is! List) {
        return const <String>[];
      }
      return raw.whereType<String>().toList(growable: false);
    }

    return BackgroundJobResult(
      action: json['action'] as String?,
      mutatedSkills: readStrList('mutatedSkills'),
      journalAppended: (json['journalAppended'] as bool?) ?? false,
      integratedChangeId: json['integratedChangeId'] as String?,
      conflictedChangeId: json['conflictedChangeId'] as String?,
      conflictedCommitId: json['conflictedCommitId'] as String?,
      conflictedFiles: readStrList('conflictedFiles'),
      noopReason: json['noopReason'] as String?,
      errorMessage: json['errorMessage'] as String?,
    );
  }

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
        'action': action,
        'mutatedSkills': mutatedSkills,
        'journalAppended': journalAppended,
        'integratedChangeId': integratedChangeId,
        'conflictedChangeId': conflictedChangeId,
        if (conflictedCommitId != null)
          'conflictedCommitId': conflictedCommitId,
        'conflictedFiles': conflictedFiles,
        'noopReason': noopReason,
        'errorMessage': errorMessage,
      };
}

/// Persistent background job record serialized to `<agentHomeDir>/.agent_os/jobs/job_<jobId>.json` ([D-808]).
class BackgroundJobRecord {
  BackgroundJobRecord({
    this.schemaVersion = currentSchemaVersion,
    required this.jobId,
    required this.kind,
    required this.status,
    required this.agentHomeDir,
    required this.personaId,
    required this.originSessionId,
    List<int> originTurnRange = const <int>[],
    required this.triggerReason,
    required this.createdAtUtc,
    required this.updatedAtUtc,
    this.recoveryAttempts = 0,
    Map<String, dynamic> trajectory = const <String, dynamic>{},
    BackgroundJobResult? result,
  })  : originTurnRange = List<int>.unmodifiable(originTurnRange),
        trajectory = Map<String, dynamic>.unmodifiable(trajectory),
        result = result ?? BackgroundJobResult();

  static const int currentSchemaVersion = 1;

  factory BackgroundJobRecord.fromJson(Map<String, dynamic> json) {
    final schemaVersion = (json['schemaVersion'] as num?)?.toInt();
    if (schemaVersion != currentSchemaVersion) {
      throw FormatException(
        'Unsupported BackgroundJobRecord.schemaVersion: $schemaVersion.',
      );
    }
    final jobId = json['jobId'];
    final agentHomeDir = json['agentHomeDir'];
    final personaId = json['personaId'];
    final originSessionId = json['originSessionId'];
    final triggerReason = json['triggerReason'];
    final createdAtUtc = json['createdAtUtc'];
    final updatedAtUtc = json['updatedAtUtc'];
    if (jobId is! String ||
        jobId.trim().isEmpty ||
        agentHomeDir is! String ||
        personaId is! String ||
        originSessionId is! String ||
        triggerReason is! String ||
        createdAtUtc is! String ||
        updatedAtUtc is! String) {
      throw const FormatException(
        'BackgroundJobRecord missing required string fields.',
      );
    }

    final kind = BackgroundJobKind.tryParse(json['kind'] as String?);
    final status = BackgroundJobStatus.tryParse(json['status'] as String?);
    if (kind == null || status == null) {
      throw FormatException(
        'Invalid BackgroundJobRecord kind="${json['kind']}" or status="${json['status']}".',
      );
    }

    final rawRange = json['originTurnRange'];
    final turnRange = rawRange is List
        ? rawRange.whereType<num>().map((n) => n.toInt()).toList(growable: false)
        : const <int>[];

    final rawTraj = json['trajectory'];
    final traj = rawTraj is Map
        ? rawTraj.map<String, dynamic>(
            (Object? k, Object? v) => MapEntry<String, dynamic>(k.toString(), v),
          )
        : const <String, dynamic>{};

    final rawResult = json['result'];
    final result = rawResult is Map
        ? BackgroundJobResult.fromJson(
            rawResult.map<String, dynamic>(
              (Object? k, Object? v) =>
                  MapEntry<String, dynamic>(k.toString(), v),
            ),
          )
        : BackgroundJobResult();

    return BackgroundJobRecord(
      schemaVersion: schemaVersion!,
      jobId: jobId,
      kind: kind,
      status: status,
      agentHomeDir: agentHomeDir,
      personaId: personaId,
      originSessionId: originSessionId,
      originTurnRange: turnRange,
      triggerReason: triggerReason,
      createdAtUtc: createdAtUtc,
      updatedAtUtc: updatedAtUtc,
      recoveryAttempts: (json['recoveryAttempts'] as num?)?.toInt() ?? 0,
      trajectory: traj,
      result: result,
    );
  }

  final int schemaVersion;
  final String jobId;
  final BackgroundJobKind kind;
  final BackgroundJobStatus status;
  final String agentHomeDir;
  final String personaId;
  final String originSessionId;
  final List<int> originTurnRange;
  final String triggerReason;
  final String createdAtUtc;
  final String updatedAtUtc;
  final int recoveryAttempts;
  final Map<String, dynamic> trajectory;
  final BackgroundJobResult result;

  BackgroundJobRecord copyWith({
    BackgroundJobStatus? status,
    String? updatedAtUtc,
    int? recoveryAttempts,
    Map<String, dynamic>? trajectory,
    BackgroundJobResult? result,
  }) {
    return BackgroundJobRecord(
      schemaVersion: schemaVersion,
      jobId: jobId,
      kind: kind,
      status: status ?? this.status,
      agentHomeDir: agentHomeDir,
      personaId: personaId,
      originSessionId: originSessionId,
      originTurnRange: originTurnRange,
      triggerReason: triggerReason,
      createdAtUtc: createdAtUtc,
      updatedAtUtc: updatedAtUtc ?? this.updatedAtUtc,
      recoveryAttempts: recoveryAttempts ?? this.recoveryAttempts,
      trajectory: trajectory ?? this.trajectory,
      result: result ?? this.result,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'schemaVersion': schemaVersion,
        'jobId': jobId,
        'kind': kind.wireValue,
        'status': status.wireValue,
        'agentHomeDir': agentHomeDir,
        'personaId': personaId,
        'originSessionId': originSessionId,
        'originTurnRange': originTurnRange,
        'triggerReason': triggerReason,
        'createdAtUtc': createdAtUtc,
        'updatedAtUtc': updatedAtUtc,
        'recoveryAttempts': recoveryAttempts,
        'trajectory': trajectory,
        'result': result.toJson(),
      };
}

/// Atomic file-backed store for persistent background jobs under `<agentHomeDir>/.agent_os/jobs/` ([D-808]).
///
/// All writes use a temporary file (`*.tmp.*`) + `flush` + atomic `rename` so daemon crashes
/// or `dispose()` never leave half-written or corrupted JSON files.
class BackgroundJobStore {
  BackgroundJobStore({required this.agentHomeDir});

  static final RegExp validJobIdPattern = RegExp(r'^[a-zA-Z0-9._-]{1,96}$');

  final String agentHomeDir;

  /// Root directory `<agentHomeDir>/.agent_os/jobs`.
  String get jobsDirPath =>
      p.normalize(p.join(agentHomeDir, '.agent_os', 'jobs'));

  /// Full file path for [jobId] (`job_<jobId>.json`).
  String jobFilePath(String jobId) {
    _assertValidJobId(jobId);
    return p.join(jobsDirPath, 'job_$jobId.json');
  }

  /// Atomically persists [record] to `job_<jobId>.json`.
  Future<void> save(BackgroundJobRecord record) async {
    _assertValidJobId(record.jobId);
    final dir = Directory(jobsDirPath);
    await dir.create(recursive: true);

    final targetPath = jobFilePath(record.jobId);
    final tmpPath =
        '$targetPath.tmp.$pid.${DateTime.now().microsecondsSinceEpoch}';
    final tmpFile = File(tmpPath);
    final encoded = const JsonEncoder.withIndent('  ').convert(record.toJson());
    await tmpFile.writeAsString('$encoded\n', flush: true);
    await tmpFile.rename(targetPath);
  }

  /// Loads a single job record by [jobId].
  Future<SyscallResult<BackgroundJobRecord>> load(String jobId) async {
    if (!validJobIdPattern.hasMatch(jobId) || jobId.contains('..')) {
      return SyscallResult<BackgroundJobRecord>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_JOB_ID',
          message: 'Invalid background job ID "$jobId".',
          recoverable: false,
        ),
      );
    }

    final file = File(jobFilePath(jobId));
    if (!file.existsSync()) {
      return SyscallResult<BackgroundJobRecord>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'JOB_NOT_FOUND',
          message: 'Background job "$jobId" was not found.',
          recoverable: false,
        ),
      );
    }

    return _readJobFile(file);
  }

  /// Lists all valid job records ordered chronologically by `(createdAtUtc, jobId)`.
  ///
  /// Ignores temporary `.tmp.*` files and reports corrupted JSON files via optional [onCorruptedFile].
  Future<List<BackgroundJobRecord>> listAll({
    BackgroundJobStatus? status,
    String? personaId,
    void Function(String filePath, String error)? onCorruptedFile,
  }) async {
    final dir = Directory(jobsDirPath);
    if (!dir.existsSync()) {
      return const <BackgroundJobRecord>[];
    }

    final records = <BackgroundJobRecord>[];
    final entities = dir.listSync(followLinks: false);
    for (final entity in entities) {
      if (entity is! File) {
        continue;
      }
      final base = p.basename(entity.path);
      if (!base.startsWith('job_') || !base.endsWith('.json')) {
        continue;
      }
      final res = await _readJobFile(entity);
      if (!res.ok) {
        onCorruptedFile?.call(entity.path, res.error!.message);
        continue;
      }
      final rec = res.value!;
      if (status != null && rec.status != status) {
        continue;
      }
      if (personaId != null && rec.personaId != personaId) {
        continue;
      }
      records.add(rec);
    }

    records.sort((a, b) {
      final cmp = a.createdAtUtc.compareTo(b.createdAtUtc);
      return cmp != 0 ? cmp : a.jobId.compareTo(b.jobId);
    });
    return List<BackgroundJobRecord>.unmodifiable(records);
  }

  /// Deletes the persisted file for [jobId] if present.
  Future<bool> delete(String jobId) async {
    _assertValidJobId(jobId);
    final file = File(jobFilePath(jobId));
    if (!file.existsSync()) {
      return false;
    }
    await file.delete();
    return true;
  }

  static Future<SyscallResult<BackgroundJobRecord>> _readJobFile(
    File file,
  ) async {
    try {
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) {
        return SyscallResult<BackgroundJobRecord>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'CORRUPTED_JOB_RECORD',
            message: 'Job file "${file.path}" is not a JSON object.',
            recoverable: false,
          ),
        );
      }
      return SyscallResult<BackgroundJobRecord>.success(
        BackgroundJobRecord.fromJson(decoded),
      );
    } on FormatException catch (e) {
      return SyscallResult<BackgroundJobRecord>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'CORRUPTED_JOB_RECORD',
          message: 'Corrupted job JSON "${file.path}": ${e.message}',
          recoverable: false,
        ),
      );
    } on FileSystemException catch (e) {
      return SyscallResult<BackgroundJobRecord>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'JOB_READ_FAILED',
          message: 'Failed to read job file "${file.path}": ${e.message}',
          recoverable: false,
        ),
      );
    }
  }

  static void _assertValidJobId(String jobId) {
    if (!validJobIdPattern.hasMatch(jobId) || jobId.contains('..')) {
      throw ArgumentError.value(
        jobId,
        'jobId',
        'Job ID must match ${validJobIdPattern.pattern} without "..".',
      );
    }
  }
}
