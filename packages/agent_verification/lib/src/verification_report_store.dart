import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:path/path.dart' as p;

/// Execution status of a single verification suite run ([D-4302], [D-4305]).
enum VerificationRunStatus {
  passed('passed'),
  failed('failed'),
  skipped('skipped');

  const VerificationRunStatus(this.wireValue);

  final String wireValue;

  static VerificationRunStatus tryParse(String? raw) {
    final normalized = raw?.trim().toLowerCase();
    for (final value in VerificationRunStatus.values) {
      if (value.wireValue == normalized) {
        return value;
      }
    }
    return VerificationRunStatus.failed;
  }
}

/// Redacted and bounded result for a single step within a verification run ([D-4302]).
final class VerificationStepResult {
  const VerificationStepResult({
    required this.name,
    required this.executable,
    required this.args,
    required this.workingDir,
    required this.exitCode,
    required this.timedOut,
    required this.durationMs,
    required this.passed,
    required this.stdout,
    required this.stderr,
    this.errorReason,
    this.errorMessage,
  });

  factory VerificationStepResult.fromJson(Map<String, dynamic> json) {
    final rawArgs = json['args'];
    final args = rawArgs is List
        ? rawArgs.map((e) => e.toString()).toList(growable: false)
        : const <String>[];
    return VerificationStepResult(
      name: (json['name'] as String?) ?? '',
      executable: (json['executable'] as String?) ?? '',
      args: args,
      workingDir: (json['workingDir'] as String?) ?? '.',
      exitCode: (json['exitCode'] as int?) ?? -1,
      timedOut: json['timedOut'] == true,
      durationMs: (json['durationMs'] as int?) ?? 0,
      passed: json['passed'] == true,
      stdout: (json['stdout'] as String?) ?? '',
      stderr: (json['stderr'] as String?) ?? '',
      errorReason: json['errorReason'] as String?,
      errorMessage: json['errorMessage'] as String?,
    );
  }

  final String name;
  final String executable;
  final List<String> args;
  final String workingDir;
  final int exitCode;
  final bool timedOut;
  final int durationMs;
  final bool passed;
  final String stdout;
  final String stderr;
  final String? errorReason;
  final String? errorMessage;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'executable': executable,
        'args': args,
        'workingDir': workingDir,
        'exitCode': exitCode,
        'timedOut': timedOut,
        'durationMs': durationMs,
        'passed': passed,
        'stdout': stdout,
        'stderr': stderr,
        if (errorReason != null) 'errorReason': errorReason,
        if (errorMessage != null) 'errorMessage': errorMessage,
      };
}

/// Complete verification suite execution report ([D-4302], [D-4304], [D-4305]).
final class VerificationRunReport {
  VerificationRunReport({
    required this.runId,
    required this.suite,
    required this.mode,
    required this.status,
    required this.targetRev,
    required this.durationMs,
    required DateTime startedAtUtc,
    required DateTime completedAtUtc,
    required List<VerificationStepResult> steps,
    this.cardId,
    this.reason,
    this.summary,
  })  : startedAtUtc = startedAtUtc.toUtc(),
        completedAtUtc = completedAtUtc.toUtc(),
        steps = List<VerificationStepResult>.unmodifiable(steps);

  factory VerificationRunReport.fromJson(Map<String, dynamic> json) {
    final rawSteps = json['steps'];
    final steps = <VerificationStepResult>[];
    if (rawSteps is List) {
      for (final item in rawSteps) {
        if (item is Map) {
          steps.add(
            VerificationStepResult.fromJson(
              Map<String, dynamic>.from(item),
            ),
          );
        }
      }
    }
    return VerificationRunReport(
      runId: (json['runId'] as String?) ?? '',
      suite: (json['suite'] as String?) ?? '',
      mode: (json['mode'] as String?) ?? 'on_demand',
      status: VerificationRunStatus.tryParse(json['status'] as String?),
      targetRev: (json['targetRev'] as String?) ?? '',
      durationMs: (json['durationMs'] as int?) ?? 0,
      startedAtUtc: DateTime.tryParse((json['startedAtUtc'] as String?) ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      completedAtUtc:
          DateTime.tryParse((json['completedAtUtc'] as String?) ?? '') ??
              DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      steps: steps,
      cardId: json['cardId'] as String?,
      reason: json['reason'] as String?,
      summary: json['summary'] as String?,
    );
  }

  final String runId;
  final String suite;
  final String mode;
  final VerificationRunStatus status;
  final String targetRev;
  final int durationMs;
  final DateTime startedAtUtc;
  final DateTime completedAtUtc;
  final List<VerificationStepResult> steps;
  final String? cardId;
  final String? reason;
  final String? summary;

  /// Returns the first failing step if any.
  VerificationStepResult? get firstFailedStep {
    for (final step in steps) {
      if (!step.passed) {
        return step;
      }
    }
    return null;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'runId': runId,
        'suite': suite,
        'mode': mode,
        'status': status.wireValue,
        'targetRev': targetRev,
        'durationMs': durationMs,
        'startedAtUtc': startedAtUtc.toUtc().toIso8601String(),
        'completedAtUtc': completedAtUtc.toUtc().toIso8601String(),
        if (cardId != null) 'cardId': cardId,
        if (reason != null) 'reason': reason,
        if (summary != null) 'summary': summary,
        'steps': steps.map((s) => s.toJson()).toList(growable: false),
      };
}

/// Persistent and in-memory store for verification reports ([D-4304], [D-4305]).
final class VerificationReportStore {
  VerificationReportStore({this.maxInMemoryReports = 50});

  final int maxInMemoryReports;
  final List<VerificationRunReport> _recent = <VerificationRunReport>[];

  /// Resolves the report directory:
  /// - Bot Home present: `<agentHomeDir>/services/verification/reports`
  /// - Mode A fallback: `<mainRepoRoot>/.agent_os/services/verification/reports`
  static String? resolveReportsDirectory({
    String? agentHomeDir,
    String? mainRepoRoot,
  }) {
    final trimmedHome = agentHomeDir?.trim() ?? '';
    if (trimmedHome.isNotEmpty) {
      return p.normalize(
        p.join(trimmedHome, 'services', 'verification', 'reports'),
      );
    }
    final trimmedRepo = mainRepoRoot?.trim() ?? '';
    if (trimmedRepo.isNotEmpty) {
      return p.normalize(
        p.join(
          trimmedRepo,
          '.agent_os',
          'services',
          'verification',
          'reports',
        ),
      );
    }
    return null;
  }

  /// Records [report] in memory and atomically persists `<runId>.json` + `latest.json`.
  Future<String?> save(
    VerificationRunReport report, {
    String? agentHomeDir,
    String? mainRepoRoot,
  }) async {
    _recordInMemory(report);
    final dirPath = resolveReportsDirectory(
      agentHomeDir: agentHomeDir,
      mainRepoRoot: mainRepoRoot,
    );
    if (dirPath == null) {
      return null;
    }

    final reportPath = p.join(dirPath, '${report.runId}.json');
    final latestPath = p.join(dirPath, 'latest.json');
    final encodedReport = const JsonEncoder.withIndent('  ').convert(
      report.toJson(),
    );

    await AtomicFileWriter.writeStringAtomic(reportPath, '$encodedReport\n');

    final latestPayload = <String, dynamic>{
      'latestRunId': report.runId,
      'latestStatus': report.status.wireValue,
      'suite': report.suite,
      'mode': report.mode,
      'targetRev': report.targetRev,
      'completedAtUtc': report.completedAtUtc.toUtc().toIso8601String(),
      'reportPath': reportPath,
      'latestRun': report.toJson(),
    };
    final encodedLatest = const JsonEncoder.withIndent('  ').convert(
      latestPayload,
    );
    await AtomicFileWriter.writeStringAtomic(latestPath, '$encodedLatest\n');
    return reportPath;
  }

  void _recordInMemory(VerificationRunReport report) {
    _recent.removeWhere((r) => r.runId == report.runId);
    _recent.insert(0, report);
    if (_recent.length > maxInMemoryReports) {
      _recent.removeRange(maxInMemoryReports, _recent.length);
    }
  }

  /// Returns the latest recorded report (optionally filtered by [suite]).
  VerificationRunReport? latest({String? suite}) {
    for (final report in _recent) {
      if (suite == null || report.suite == suite) {
        return report;
      }
    }
    return null;
  }

  /// Looks up a report by [runId] in memory, falling back to disk if directories are given.
  VerificationRunReport? findByRunId(
    String runId, {
    String? agentHomeDir,
    String? mainRepoRoot,
  }) {
    for (final report in _recent) {
      if (report.runId == runId) {
        return report;
      }
    }
    final dirPath = resolveReportsDirectory(
      agentHomeDir: agentHomeDir,
      mainRepoRoot: mainRepoRoot,
    );
    if (dirPath == null) {
      return null;
    }
    final safeId = runId.trim();
    if (safeId.isEmpty ||
        safeId.contains('/') ||
        safeId.contains('\\') ||
        safeId.contains('..')) {
      return null;
    }
    final file = File(p.join(dirPath, '$safeId.json'));
    if (!file.existsSync()) {
      return null;
    }
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is Map) {
        final report = VerificationRunReport.fromJson(
          Map<String, dynamic>.from(decoded),
        );
        _recordInMemory(report);
        return report;
      }
    } on Object {
      return null;
    }
    return null;
  }

  /// Returns up to [limit] most recent reports (optionally filtered by [suite]).
  List<VerificationRunReport> listRecent({
    String? suite,
    int limit = 10,
  }) {
    final boundedLimit = limit.clamp(1, maxInMemoryReports);
    final out = <VerificationRunReport>[];
    for (final report in _recent) {
      if (suite != null && report.suite != suite) {
        continue;
      }
      out.add(report);
      if (out.length >= boundedLimit) {
        break;
      }
    }
    return out;
  }
}
