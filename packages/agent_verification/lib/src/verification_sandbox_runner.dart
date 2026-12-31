import 'dart:async';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import 'verification_report_store.dart';
import 'verification_suites_config.dart';

/// Executes declared verification suites inside an isolated `ws-verify-*` Jujutsu workspace
/// using `Win32JobExecDriver` (no human approval prompts) and guarantees cleanup ([D-4302]).
final class VerificationSandboxRunner {
  VerificationSandboxRunner({
    DateTime Function()? clock,
    SecretRedactor? redactor,
  })  : _clock = clock ?? DateTime.now,
        _redactor = redactor ?? SecretRedactor();

  static const String workspacePrefix = 'ws-verify-';
  static const int maxStepSummaryChars = 2048;

  final DateTime Function()? _clock;
  final SecretRedactor _redactor;
  final Set<String> _activeWorkspaces = <String>{};
  int _runSeq = 0;

  /// Number of currently executing sterile sandbox runs.
  int get activeRunCount => _activeWorkspaces.length;

  /// Generates a unique `jj`-safe run identifier.
  String nextRunId() {
    final nowMs = (_clock?.call() ?? DateTime.now()).toUtc().millisecondsSinceEpoch;
    final seq = ++_runSeq;
    return 'v${nowMs}_$seq';
  }

  /// Resolves the target snapshot revision (`change_id`) for [sourceWorkspaceRoot].
  Future<SyscallResult<String>> resolveTargetRevision({
    required String mainRepoRoot,
    required String sourceWorkspaceRoot,
    String? explicitRev,
    String? workspaceName,
    JjRepositoryLockRegistry? lockRegistry,
    String jjExecutable = 'jj',
  }) async {
    final trimmedExplicit = explicitRev?.trim() ?? '';
    if (trimmedExplicit.isNotEmpty) {
      return SyscallResult<String>.success(trimmedExplicit);
    }

    final driver = JjDriver.forWorkspace(
      mainRepoRoot,
      lockRegistry: lockRegistry,
      jjExecutable: jjExecutable,
    );

    final trimmedSource = sourceWorkspaceRoot.trim();
    if (trimmedSource.isNotEmpty && Directory(trimmedSource).existsSync()) {
      final snap = await driver.syncWorkingCopySnapshot(
        repositoryPath: trimmedSource,
      );
      if (snap.ok && (snap.value?.jjChangeId?.trim().isNotEmpty ?? false)) {
        return SyscallResult<String>.success(snap.value!.jjChangeId!.trim());
      }
    }

    final trimmedWsName = workspaceName?.trim() ?? '';
    if (trimmedWsName.isNotEmpty) {
      final wsList = await driver.listWorkspaces();
      if (wsList.ok && wsList.value != null) {
        for (final ws in wsList.value!) {
          if (ws['name'] == trimmedWsName) {
            final cid = (ws['change_id'] as String?)?.trim() ?? '';
            if (cid.isNotEmpty) {
              return SyscallResult<String>.success(cid);
            }
          }
        }
      }
    }

    final fallback = await driver.syncWorkingCopySnapshot(
      repositoryPath: mainRepoRoot,
    );
    if (fallback.ok && (fallback.value?.jjChangeId?.trim().isNotEmpty ?? false)) {
      return SyscallResult<String>.success(fallback.value!.jjChangeId!.trim());
    }

    return SyscallResult<String>.failure(
      fallback.error ??
          const SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'TARGET_REV_UNRESOLVED',
            message: 'Unable to resolve target Jujutsu revision for verification.',
            recoverable: true,
          ),
    );
  }

  /// Runs [suite] inside a fresh sterile `ws-verify-<runId>` workspace at [targetRev]
  /// and guarantees `jj workspace forget` + directory removal in `finally` ([D-4302]).
  Future<VerificationRunReport> runSuite({
    required String mainRepoRoot,
    required VerificationSuiteSpec suite,
    required String targetRev,
    required String mode,
    String? runId,
    String? cardId,
    JjRepositoryLockRegistry? lockRegistry,
    String jjExecutable = 'jj',
    CancellationToken? cancelToken,
  }) async {
    final effectiveRunId = runId ?? nextRunId();
    final wsName = '$workspacePrefix$effectiveRunId';
    final wsRoot = p.normalize(
      p.absolute(p.join(mainRepoRoot, '.agent_os', 'ws', wsName)),
    );
    final startedAt = (_clock?.call() ?? DateTime.now()).toUtc();
    final stopwatch = Stopwatch()..start();

    final jjDriver = JjDriver.forWorkspace(
      mainRepoRoot,
      lockRegistry: lockRegistry,
      jjExecutable: jjExecutable,
    );

    _activeWorkspaces.add(wsName);
    AllocatedWorkspace? allocated;
    final stepResults = <VerificationStepResult>[];
    var overallStatus = VerificationRunStatus.passed;
    String? failureReason;
    String? failureSummary;

    try {
      // Best-effort sweep of any stale orphan ws-verify-* before creating a new one.
      await cleanupOrphanWorkspaces(
        mainRepoRoot: mainRepoRoot,
        lockRegistry: lockRegistry,
        jjExecutable: jjExecutable,
      );

      final allocRes = await jjDriver.allocateNamedWorkspace(
        workspaceName: wsName,
        workspaceRoot: wsRoot,
        baseChangeId: targetRev,
        description: 'verification:${suite.name}:$effectiveRunId',
      );
      if (!allocRes.ok || allocRes.value == null) {
        overallStatus = VerificationRunStatus.failed;
        failureReason = allocRes.error?.reason ?? 'SANDBOX_ALLOCATION_FAILED';
        failureSummary = _capAndRedact(
          allocRes.error?.message ??
              'Failed to allocate sterile verification workspace "$wsName".',
        );
      } else {
        allocated = allocRes.value!;
        final execDriver = Win32JobExecDriver.forWorkspace(
          allocated.workspaceRoot,
        );

        for (var i = 0; i < suite.steps.length; i++) {
          final step = suite.steps[i];
          if (cancelToken?.isCancelled ?? false) {
            overallStatus = VerificationRunStatus.failed;
            failureReason = 'CANCELLED';
            failureSummary = 'Verification run "$effectiveRunId" was cancelled.';
            break;
          }

          final elapsedMs = stopwatch.elapsedMilliseconds;
          final remainingSuiteMs = suite.timeoutMs - elapsedMs;
          if (remainingSuiteMs < VerificationStepSpec.minTimeoutMs) {
            final timeoutStep = VerificationStepResult(
              name: step.name,
              executable: step.executable,
              args: step.args,
              workingDir: step.workingDir,
              exitCode: -1,
              timedOut: true,
              durationMs: 0,
              passed: false,
              stdout: '',
              stderr: '',
              errorReason: 'SUITE_TIMEOUT',
              errorMessage:
                  'Suite "${suite.name}" exceeded overall timeout (${suite.timeoutMs}ms) before step "${step.name}".',
            );
            stepResults.add(timeoutStep);
            overallStatus = VerificationRunStatus.failed;
            failureReason = 'SUITE_TIMEOUT';
            failureSummary = _capAndRedact(timeoutStep.errorMessage!);
            break;
          }

          final effectiveTimeoutMs = step.timeoutMs < remainingSuiteMs
              ? step.timeoutMs
              : remainingSuiteMs;

          final stepSw = Stopwatch()..start();
          final execRes = await execDriver.execute(
            command: step.executable,
            args: step.args,
            workingDir: step.toVirtualWorkingDir(),
            timeoutMs: effectiveTimeoutMs,
            cancelToken: cancelToken,
            sessionId: effectiveRunId,
            syscallSeq: i + 1,
          );
          stepSw.stop();

          if (execRes.ok && execRes.value != null) {
            final payload = execRes.value!;
            final exitCode = (payload['exitCode'] as int?) ?? -1;
            final timedOut = payload['timedOut'] == true;
            final durationMs =
                (payload['durationMs'] as int?) ?? stepSw.elapsedMilliseconds;
            final safeStdout = _capAndRedact((payload['stdout'] as String?) ?? '');
            final safeStderr = _capAndRedact((payload['stderr'] as String?) ?? '');
            final passed = exitCode == 0 && !timedOut;

            final stepResult = VerificationStepResult(
              name: step.name,
              executable: step.executable,
              args: step.args,
              workingDir: step.workingDir,
              exitCode: exitCode,
              timedOut: timedOut,
              durationMs: durationMs,
              passed: passed,
              stdout: safeStdout,
              stderr: safeStderr,
              errorReason: passed ? null : 'NON_ZERO_EXIT',
              errorMessage: passed
                  ? null
                  : 'Step "${step.name}" exited with code $exitCode.',
            );
            stepResults.add(stepResult);

            if (!passed) {
              overallStatus = VerificationRunStatus.failed;
              failureReason = 'STEP_FAILED';
              failureSummary = _buildFailureSummary(stepResult);
              break; // Fail-fast on first failing step ([D-4302]).
            }
          } else {
            final err = execRes.error!;
            final details = err.details ?? const <String, dynamic>{};
            final isTimeout = err.code == SyscallErrorCode.etimedout ||
                details['timedOut'] == true;
            final exitCode = (details['exitCode'] as int?) ?? -1;
            final durationMs =
                (details['durationMs'] as int?) ?? stepSw.elapsedMilliseconds;
            final safeStdout = _capAndRedact((details['stdout'] as String?) ?? '');
            final safeStderr = _capAndRedact((details['stderr'] as String?) ?? '');
            final safeMessage = _capAndRedact(err.message);

            final stepResult = VerificationStepResult(
              name: step.name,
              executable: step.executable,
              args: step.args,
              workingDir: step.workingDir,
              exitCode: exitCode,
              timedOut: isTimeout,
              durationMs: durationMs,
              passed: false,
              stdout: safeStdout,
              stderr: safeStderr,
              errorReason: err.reason,
              errorMessage: safeMessage,
            );
            stepResults.add(stepResult);
            overallStatus = VerificationRunStatus.failed;
            failureReason = err.reason;
            failureSummary = _buildFailureSummary(stepResult);
            break; // Fail-fast ([D-4302]).
          }
        }
      }
    } on Object catch (e) {
      overallStatus = VerificationRunStatus.failed;
      failureReason = 'VERIFICATION_RUNTIME_ERROR';
      failureSummary = _capAndRedact('Unexpected verification error: $e');
    } finally {
      try {
        await jjDriver.removeNamedWorkspace(
          workspaceName: wsName,
          workspaceRoot: wsRoot,
          workingChangeId: allocated?.workingChangeId,
          abandonChange: true,
        );
      } on Object {
        // Best-effort physical cleanup fallback if jj forget failed.
        try {
          final dir = Directory(wsRoot);
          if (dir.existsSync()) {
            await JjWorkspaceManager.deleteDirectoryWithRetry(dir);
          }
        } on Object {
          // Ignore best-effort cleanup failure.
        }
      } finally {
        _activeWorkspaces.remove(wsName);
      }
    }

    stopwatch.stop();
    final completedAt = (_clock?.call() ?? DateTime.now()).toUtc();
    return VerificationRunReport(
      runId: effectiveRunId,
      suite: suite.name,
      mode: mode,
      status: overallStatus,
      targetRev: targetRev,
      durationMs: stopwatch.elapsedMilliseconds,
      startedAtUtc: startedAt,
      completedAtUtc: completedAt,
      steps: stepResults,
      cardId: cardId,
      reason: failureReason,
      summary: failureSummary ??
          'Suite "${suite.name}" passed (${stepResults.length} step(s)).',
    );
  }

  /// Best-effort cleanup of orphaned `ws-verify-*` workspaces not in [_activeWorkspaces] ([D-4302]).
  Future<int> cleanupOrphanWorkspaces({
    required String mainRepoRoot,
    JjRepositoryLockRegistry? lockRegistry,
    String jjExecutable = 'jj',
  }) async {
    final trimmedRoot = mainRepoRoot.trim();
    if (trimmedRoot.isEmpty || !Directory(p.join(trimmedRoot, '.jj')).existsSync()) {
      return 0;
    }

    var cleaned = 0;
    final jjDriver = JjDriver.forWorkspace(
      trimmedRoot,
      lockRegistry: lockRegistry,
      jjExecutable: jjExecutable,
    );

    final listRes = await jjDriver.listWorkspaces();
    if (listRes.ok && listRes.value != null) {
      for (final ws in listRes.value!) {
        final name = (ws['name'] as String?)?.trim() ?? '';
        if (!name.startsWith(workspacePrefix) || _activeWorkspaces.contains(name)) {
          continue;
        }
        final wsRoot = p.normalize(
          p.absolute(p.join(trimmedRoot, '.agent_os', 'ws', name)),
        );
        final changeId = (ws['change_id'] as String?)?.trim();
        try {
          await jjDriver.removeNamedWorkspace(
            workspaceName: name,
            workspaceRoot: wsRoot,
            workingChangeId: changeId,
            abandonChange: true,
          );
          cleaned++;
        } on Object {
          // Best-effort sweep.
        }
      }
    }

    // Also remove any leftover physical ws-verify-* directories under .agent_os/ws.
    final wsBaseDir = Directory(p.join(trimmedRoot, '.agent_os', 'ws'));
    if (wsBaseDir.existsSync()) {
      try {
        for (final entity in wsBaseDir.listSync(followLinks: false)) {
          if (entity is! Directory) {
            continue;
          }
          final baseName = p.basename(entity.path);
          if (!baseName.startsWith(workspacePrefix) ||
              _activeWorkspaces.contains(baseName)) {
            continue;
          }
          await JjWorkspaceManager.deleteDirectoryWithRetry(entity);
          cleaned++;
        }
      } on Object {
        // Best-effort sweep.
      }
    }

    return cleaned;
  }

  String _capAndRedact(String raw) {
    final redacted = _redactor.redactString(raw);
    if (redacted.length <= maxStepSummaryChars) {
      return redacted;
    }
    const suffix = '...[truncated]';
    return '${redacted.substring(0, maxStepSummaryChars - suffix.length)}$suffix';
  }

  String _buildFailureSummary(VerificationStepResult step) {
    final buf = StringBuffer()
      ..write('Step "${step.name}" failed (exitCode=${step.exitCode}');
    if (step.timedOut) {
      buf.write(', timedOut=true');
    }
    buf.write(').');
    if (step.errorMessage != null && step.errorMessage!.trim().isNotEmpty) {
      buf
        ..write('\n')
        ..write(step.errorMessage!.trim());
    }
    if (step.stderr.trim().isNotEmpty) {
      buf
        ..write('\nstderr:\n')
        ..write(step.stderr.trim());
    } else if (step.stdout.trim().isNotEmpty) {
      buf
        ..write('\nstdout:\n')
        ..write(step.stdout.trim());
    }
    return _capAndRedact(buf.toString());
  }
}
