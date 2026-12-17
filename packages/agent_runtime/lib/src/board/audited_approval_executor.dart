import 'package:agent_kernel/agent_kernel.dart';

/// Success payload returned by an approved operation executed under [AuditedApprovalExecutor] ([D-1915]).
class AuditedExecutionOutcome<T> {
  const AuditedExecutionOutcome({
    required this.value,
    this.jjChangeId,
    this.jjOpId,
    this.resultSummary = const <String, dynamic>{},
  });

  final T value;
  final String? jjChangeId;
  final String? jjOpId;
  final Map<String, dynamic> resultSummary;
}

/// Consolidates Ring 2 `ApprovalGate` evaluation, lock-free wait, post-approval stale-state
/// re-validation, execution, and 5-path `AuditLogger.logSyscall` recording into a single
/// template method ([D-1815], [D-1915], §1.1).
///
/// The 5 audited paths are:
/// 1. Missing `ApprovalGate` (`AuditDecision.deniedByPolicy`, `ok: false`)
/// 2. User denial or cancellation (`AuditDecision.deniedByUser`, `ok: false`)
/// 3. Post-approval stale state detected (`AuditDecision.approvedByUser`, `ok: false`)
/// 4. Approved execution failure (`AuditDecision.approvedByUser`, `ok: false`)
/// 5. Approved execution success (`AuditDecision.approvedByUser`, `ok: true`)
class AuditedApprovalExecutor {
  AuditedApprovalExecutor({
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  int _auditSeq = 0;

  /// Evaluates [approvalGate] outside any Level 1 / Level 2 locks, runs [revalidateAfterApproval],
  /// executes [executeApproved], and records a structured [SyscallAuditRecord] for all 5 paths.
  Future<SyscallResult<T>> execute<T>({
    required String syscallName,
    required String sessionId,
    required Pid pid,
    required Map<String, dynamic> argsSummary,
    required ApprovalGate? approvalGate,
    required ApprovalRequest Function() buildApprovalRequest,
    required Future<SyscallError?> Function() revalidateAfterApproval,
    required Future<SyscallResult<AuditedExecutionOutcome<T>>> Function(
      ApprovalDecision decision,
    ) executeApproved,
    AuditLogger? auditLogger,
    String? targetWorkspaceDir,
    CancellationToken? cancelToken,
    ProtectionRing ring = ProtectionRing.ring2,
    String? missingGateMessage,
    String? deniedMessage,
    String? cancelledMessage,
  }) async {
    // Path 1: Missing ApprovalGate -> deniedByPolicy
    if (approvalGate == null) {
      final err = SyscallError(
        code: SyscallErrorCode.eperm,
        reason: 'APPROVAL_GATE_REQUIRED',
        message: missingGateMessage ??
            'An ApprovalGate is required to authorize $syscallName.',
        recoverable: true,
      );
      await _recordAudit(
        auditLogger: auditLogger,
        sessionId: sessionId,
        pid: pid,
        ring: ring,
        syscallName: syscallName,
        argsSummary: argsSummary,
        decision: AuditDecision.deniedByPolicy,
        ok: false,
        errorCode: err.code.codeName,
        errorReason: err.reason,
        durationMs: 0,
        targetWorkspaceDir: targetWorkspaceDir,
      );
      return SyscallResult<T>.failure(err);
    }

    final approvalReq = buildApprovalRequest();
    final sw = Stopwatch()..start();

    // Hold ZERO Level 1 / Level 2 locks while awaiting ApprovalGate.
    final decision = await approvalGate.evaluate(
      approvalReq,
      cancelToken: cancelToken,
    );

    // Path 2: Denied or cancelled by user -> deniedByUser
    if (!decision.isAllowed) {
      final err = SyscallError(
        code: SyscallErrorCode.eperm,
        reason: 'APPROVAL_DENIED',
        message: decision.cancelled
            ? (cancelledMessage ?? '$syscallName approval was cancelled.')
            : (deniedMessage ?? '$syscallName was denied by user.'),
        recoverable: true,
      );
      await _recordAudit(
        auditLogger: auditLogger,
        sessionId: sessionId,
        pid: pid,
        ring: ring,
        syscallName: syscallName,
        argsSummary: argsSummary,
        decision: AuditDecision.deniedByUser,
        ok: false,
        errorCode: err.code.codeName,
        errorReason: err.reason,
        durationMs: sw.elapsedMilliseconds,
        targetWorkspaceDir: targetWorkspaceDir,
        resultSummary: <String, dynamic>{
          'approvalOption': decision.option.wireValue,
          'cancelled': decision.cancelled,
        },
      );
      return SyscallResult<T>.failure(err);
    }

    // Path 3: Post-approval stale-state re-validation failure -> approvedByUser + ok: false
    final staleErr = await revalidateAfterApproval();
    if (staleErr != null) {
      await _recordAudit(
        auditLogger: auditLogger,
        sessionId: sessionId,
        pid: pid,
        ring: ring,
        syscallName: syscallName,
        argsSummary: argsSummary,
        decision: AuditDecision.approvedByUser,
        ok: false,
        errorCode: staleErr.code.codeName,
        errorReason: staleErr.reason,
        durationMs: sw.elapsedMilliseconds,
        targetWorkspaceDir: targetWorkspaceDir,
      );
      return SyscallResult<T>.failure(staleErr);
    }

    // Execute approved operation.
    final execRes = await executeApproved(decision);

    // Path 4: Execution failure -> approvedByUser + ok: false
    if (!execRes.ok) {
      final err = execRes.error!;
      await _recordAudit(
        auditLogger: auditLogger,
        sessionId: sessionId,
        pid: pid,
        ring: ring,
        syscallName: syscallName,
        argsSummary: argsSummary,
        decision: AuditDecision.approvedByUser,
        ok: false,
        errorCode: err.code.codeName,
        errorReason: err.reason,
        durationMs: sw.elapsedMilliseconds,
        targetWorkspaceDir: targetWorkspaceDir,
        resultSummary: <String, dynamic>{
          'approvalOption': decision.option.wireValue,
        },
      );
      return SyscallResult<T>.failure(err);
    }

    // Path 5: Execution success -> approvedByUser + ok: true
    final payload = execRes.value!;
    await _recordAudit(
      auditLogger: auditLogger,
      sessionId: sessionId,
      pid: pid,
      ring: ring,
      syscallName: syscallName,
      argsSummary: argsSummary,
      decision: AuditDecision.approvedByUser,
      ok: true,
      durationMs: sw.elapsedMilliseconds,
      jjChangeId: payload.jjChangeId,
      jjOpId: payload.jjOpId,
      targetWorkspaceDir: targetWorkspaceDir,
      resultSummary: <String, dynamic>{
        'approvalOption': decision.option.wireValue,
        ...payload.resultSummary,
      },
    );

    return SyscallResult<T>.success(payload.value);
  }

  Future<void> _recordAudit({
    required AuditLogger? auditLogger,
    required String sessionId,
    required Pid pid,
    required ProtectionRing ring,
    required String syscallName,
    required Map<String, dynamic> argsSummary,
    required AuditDecision decision,
    required bool ok,
    String? errorCode,
    String? errorReason,
    required int durationMs,
    String? jjChangeId,
    String? jjOpId,
    String? targetWorkspaceDir,
    Map<String, dynamic>? resultSummary,
  }) async {
    if (auditLogger == null) {
      return;
    }
    await auditLogger.logSyscall(
      SyscallAuditRecord(
        seq: ++_auditSeq,
        timestamp: _clock().toUtc(),
        sessionId: sessionId,
        pid: pid,
        ring: ring,
        syscallName: syscallName,
        argsSummary: argsSummary,
        approvalRequired: true,
        decision: decision,
        ok: ok,
        errorCode: errorCode,
        errorReason: errorReason,
        truncated: false,
        durationMs: durationMs,
        jjChangeId: jjChangeId,
        jjOpId: jjOpId,
        targetWorkspaceDir: targetWorkspaceDir,
        resultSummary: resultSummary,
      ),
    );
  }
}
