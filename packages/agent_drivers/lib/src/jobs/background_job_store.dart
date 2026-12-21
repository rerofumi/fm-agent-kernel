import 'dart:convert';
import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../common/atomic_file_writer.dart';

/// Lifecycle status of a persistent background job ([D-808], [D-814], [D-2501]).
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

/// Generic persistent background job record serialized to
/// `<agentHomeDir>/.agent_os/jobs/job_<jobId>.json` ([D-2501]).
///
/// Writes `schemaVersion: 2` and losslessly reads legacy `schemaVersion: 1`
/// records (upgrading them to `schemaVersion: 2` on the next [BackgroundJobStore.save]).
class BackgroundJobRecord {
  BackgroundJobRecord({
    this.schemaVersion = currentSchemaVersion,
    required this.jobId,
    required this.serviceId,
    required this.jobType,
    required this.scopeKey,
    required this.status,
    required this.agentHomeDir,
    required this.createdAtUtc,
    required this.updatedAtUtc,
    this.recoveryAttempts = 0,
    Map<String, dynamic> payload = const <String, dynamic>{},
    Map<String, dynamic> result = const <String, dynamic>{},
  })  : payload = _deepCopyJsonMap(payload, 'payload'),
        result = _deepCopyJsonMap(result, 'result') {
    if (!validServiceIdPattern.hasMatch(serviceId)) {
      throw ArgumentError.value(
        serviceId,
        'serviceId',
        'Service ID must match ${validServiceIdPattern.pattern}.',
      );
    }
    if (!validJobTypePattern.hasMatch(jobType)) {
      throw ArgumentError.value(
        jobType,
        'jobType',
        'Job type must match ${validJobTypePattern.pattern}.',
      );
    }
    if (scopeKey.trim().isEmpty) {
      throw ArgumentError.value(
        scopeKey,
        'scopeKey',
        'Scope key must be a non-empty string.',
      );
    }
  }

  static const int currentSchemaVersion = 2;
  static const int legacyV1SchemaVersion = 1;

  static final RegExp validServiceIdPattern = RegExp(r'^[a-z][a-z0-9_]{1,31}$');
  static final RegExp validJobTypePattern = RegExp(r'^[a-z][a-z0-9_.:-]{0,63}$');

  factory BackgroundJobRecord.fromJson(Map<String, dynamic> json) {
    final rawSchema = json['schemaVersion'];
    final schemaVersion = rawSchema is int ? rawSchema : null;
    if (schemaVersion == currentSchemaVersion) {
      return _fromV2Json(json);
    }
    if (schemaVersion == legacyV1SchemaVersion) {
      return _fromLegacyV1Json(json);
    }
    throw FormatException(
      'Unsupported BackgroundJobRecord.schemaVersion: $rawSchema.',
    );
  }

  static BackgroundJobRecord _fromV2Json(Map<String, dynamic> json) {
    final jobId = json['jobId'];
    final serviceId = json['serviceId'];
    final jobType = json['jobType'];
    final scopeKey = json['scopeKey'];
    final agentHomeDir = json['agentHomeDir'];
    final createdAtUtc = json['createdAtUtc'];
    final updatedAtUtc = json['updatedAtUtc'];

    if (jobId is! String ||
        jobId.trim().isEmpty ||
        serviceId is! String ||
        serviceId.trim().isEmpty ||
        jobType is! String ||
        jobType.trim().isEmpty ||
        scopeKey is! String ||
        scopeKey.trim().isEmpty ||
        agentHomeDir is! String ||
        agentHomeDir.trim().isEmpty ||
        createdAtUtc is! String ||
        createdAtUtc.trim().isEmpty ||
        updatedAtUtc is! String ||
        updatedAtUtc.trim().isEmpty) {
      throw const FormatException(
        'BackgroundJobRecord (v2) missing required non-empty string fields.',
      );
    }

    if (!BackgroundJobStore.validJobIdPattern.hasMatch(jobId) ||
        jobId.contains('..')) {
      throw FormatException('Invalid BackgroundJobRecord.jobId: "$jobId".');
    }
    if (!validServiceIdPattern.hasMatch(serviceId)) {
      throw FormatException(
        'Invalid BackgroundJobRecord.serviceId: "$serviceId".',
      );
    }
    if (!validJobTypePattern.hasMatch(jobType)) {
      throw FormatException('Invalid BackgroundJobRecord.jobType: "$jobType".');
    }

    final rawStatus = json['status'];
    final status =
        rawStatus is String ? BackgroundJobStatus.tryParse(rawStatus) : null;
    if (status == null) {
      throw FormatException('Invalid BackgroundJobRecord status="$rawStatus".');
    }

    final rawRecovery = json['recoveryAttempts'];
    if (rawRecovery != null && rawRecovery is! num) {
      throw FormatException(
        'Invalid BackgroundJobRecord.recoveryAttempts: "$rawRecovery".',
      );
    }

    final payload = _readOptionalJsonMap(json, 'payload');
    final result = _readOptionalJsonMap(json, 'result');

    return BackgroundJobRecord(
      schemaVersion: currentSchemaVersion,
      jobId: jobId,
      serviceId: serviceId,
      jobType: jobType,
      scopeKey: scopeKey,
      status: status,
      agentHomeDir: agentHomeDir,
      createdAtUtc: createdAtUtc,
      updatedAtUtc: updatedAtUtc,
      recoveryAttempts: (rawRecovery as num?)?.toInt() ?? 0,
      payload: payload,
      result: result,
    );
  }

  static BackgroundJobRecord _fromLegacyV1Json(Map<String, dynamic> json) {
    final jobId = json['jobId'];
    final rawKind = json['kind'];
    final rawStatus = json['status'];
    final agentHomeDir = json['agentHomeDir'];
    final personaId = json['personaId'];
    final originSessionId = json['originSessionId'];
    final triggerReason = json['triggerReason'];
    final createdAtUtc = json['createdAtUtc'];
    final updatedAtUtc = json['updatedAtUtc'];

    if (jobId is! String ||
        jobId.trim().isEmpty ||
        rawKind is! String ||
        rawStatus is! String ||
        agentHomeDir is! String ||
        personaId is! String ||
        originSessionId is! String ||
        triggerReason is! String ||
        createdAtUtc is! String ||
        updatedAtUtc is! String) {
      throw const FormatException(
        'BackgroundJobRecord (v1) missing required string fields.',
      );
    }

    final jobType = rawKind.trim().toLowerCase();
    final status = BackgroundJobStatus.tryParse(rawStatus);
    if (!validJobTypePattern.hasMatch(jobType) || status == null) {
      throw FormatException(
        'Invalid BackgroundJobRecord (v1) kind="$rawKind" or status="$rawStatus".',
      );
    }

    final rawRecovery = json['recoveryAttempts'];
    if (rawRecovery != null && rawRecovery is! num) {
      throw FormatException(
        'Invalid BackgroundJobRecord (v1).recoveryAttempts: "$rawRecovery".',
      );
    }

    final rawRange = json['originTurnRange'];
    final turnRange = rawRange is List
        ? rawRange.whereType<num>().map((n) => n.toInt()).toList(growable: false)
        : const <int>[];

    final traj = _readLegacyJsonMapOrEmpty(json['trajectory'], 'trajectory');
    final result = _readLegacyJsonMapOrEmpty(json['result'], 'result');

    return BackgroundJobRecord(
      schemaVersion: legacyV1SchemaVersion,
      jobId: jobId,
      serviceId: 'growth',
      jobType: jobType,
      scopeKey: 'persona:${personaId.trim()}',
      status: status,
      agentHomeDir: agentHomeDir,
      createdAtUtc: createdAtUtc,
      updatedAtUtc: updatedAtUtc,
      recoveryAttempts: (rawRecovery as num?)?.toInt() ?? 0,
      payload: <String, dynamic>{
        'personaId': personaId,
        'originSessionId': originSessionId,
        'originTurnRange': turnRange,
        'triggerReason': triggerReason,
        'trajectory': traj,
      },
      result: result,
    );
  }

  final int schemaVersion;
  final String jobId;
  final String serviceId;
  final String jobType;
  final String scopeKey;
  final BackgroundJobStatus status;
  final String agentHomeDir;
  final String createdAtUtc;
  final String updatedAtUtc;
  final int recoveryAttempts;
  final Map<String, dynamic> payload;
  final Map<String, dynamic> result;

  BackgroundJobRecord copyWith({
    BackgroundJobStatus? status,
    String? updatedAtUtc,
    int? recoveryAttempts,
    Map<String, dynamic>? payload,
    Map<String, dynamic>? result,
  }) {
    return BackgroundJobRecord(
      schemaVersion: schemaVersion,
      jobId: jobId,
      serviceId: serviceId,
      jobType: jobType,
      scopeKey: scopeKey,
      status: status ?? this.status,
      agentHomeDir: agentHomeDir,
      createdAtUtc: createdAtUtc,
      updatedAtUtc: updatedAtUtc ?? this.updatedAtUtc,
      recoveryAttempts: recoveryAttempts ?? this.recoveryAttempts,
      payload: payload ?? this.payload,
      result: result ?? this.result,
    );
  }

  /// Serializes this record using `schemaVersion: 2` ([currentSchemaVersion]).
  Map<String, dynamic> toJson() => <String, dynamic>{
        'schemaVersion': currentSchemaVersion,
        'jobId': jobId,
        'serviceId': serviceId,
        'jobType': jobType,
        'scopeKey': scopeKey,
        'status': status.wireValue,
        'agentHomeDir': agentHomeDir,
        'createdAtUtc': createdAtUtc,
        'updatedAtUtc': updatedAtUtc,
        'recoveryAttempts': recoveryAttempts,
        'payload': payload,
        'result': result,
      };

  static Map<String, dynamic> _readOptionalJsonMap(
    Map<String, dynamic> json,
    String fieldName,
  ) {
    final raw = json[fieldName];
    if (raw == null) {
      return const <String, dynamic>{};
    }
    if (raw is! Map) {
      throw FormatException(
        'BackgroundJobRecord.$fieldName must be a JSON object.',
      );
    }
    try {
      return _deepCopyJsonMap(raw, fieldName);
    } on ArgumentError catch (e) {
      throw FormatException(
        'BackgroundJobRecord.$fieldName contains non-JSON value: ${e.message}',
      );
    }
  }

  static Map<String, dynamic> _readLegacyJsonMapOrEmpty(
    Object? raw,
    String fieldName,
  ) {
    if (raw is! Map) {
      return const <String, dynamic>{};
    }
    try {
      return _deepCopyJsonMap(raw, fieldName);
    } on ArgumentError catch (e) {
      throw FormatException(
        'BackgroundJobRecord.$fieldName contains non-JSON value: ${e.message}',
      );
    }
  }

  static Map<String, dynamic> _deepCopyJsonMap(
    Map<dynamic, dynamic> source,
    String fieldName,
  ) {
    final copied = <String, dynamic>{};
    source.forEach((Object? key, Object? value) {
      if (key is! String) {
        throw ArgumentError.value(
          key,
          fieldName,
          'JSON object keys must be Strings.',
        );
      }
      copied[key] = _deepCopyJsonValue(value, '$fieldName.$key');
    });
    return Map<String, dynamic>.unmodifiable(copied);
  }

  static Object? _deepCopyJsonValue(Object? value, String path) {
    if (value == null || value is bool || value is String || value is int) {
      return value;
    }
    if (value is double) {
      if (!value.isFinite) {
        throw ArgumentError.value(
          value,
          path,
          'Non-finite double values are not JSON-compatible.',
        );
      }
      return value;
    }
    if (value is List) {
      final copied = <dynamic>[
        for (var i = 0; i < value.length; i++)
          _deepCopyJsonValue(value[i], '$path[$i]'),
      ];
      return List<dynamic>.unmodifiable(copied);
    }
    if (value is Map) {
      return _deepCopyJsonMap(value, path);
    }
    throw ArgumentError.value(
      value,
      path,
      'Value of type ${value.runtimeType} is not JSON-compatible.',
    );
  }
}

/// Atomic file-backed store for persistent background jobs under `<agentHomeDir>/.agent_os/jobs/` ([D-808], [D-2501]).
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

  /// Atomically persists [record] to `job_<jobId>.json` as `schemaVersion: 2`.
  Future<void> save(BackgroundJobRecord record) async {
    _assertValidJobId(record.jobId);
    final targetPath = jobFilePath(record.jobId);
    final encoded = const JsonEncoder.withIndent('  ').convert(record.toJson());
    await AtomicFileWriter.writeStringAtomic(targetPath, '$encoded\n');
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
    String? serviceId,
    String? scopeKey,
    BackgroundJobStatus? status,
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
      if (base.contains('.tmp.') ||
          !base.startsWith('job_') ||
          !base.endsWith('.json')) {
        continue;
      }
      final res = await _readJobFile(entity);
      if (!res.ok) {
        onCorruptedFile?.call(entity.path, res.error!.message);
        continue;
      }
      final rec = res.value!;
      if (serviceId != null && rec.serviceId != serviceId) {
        continue;
      }
      if (scopeKey != null && rec.scopeKey != scopeKey) {
        continue;
      }
      if (status != null && rec.status != status) {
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
