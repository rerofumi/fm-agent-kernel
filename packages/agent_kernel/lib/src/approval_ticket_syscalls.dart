import 'approval_gate.dart';
import 'audit_logger.dart';
import 'cancellation.dart';
import 'json_map_reader.dart';
import 'pcb.dart';
import 'syscall_contracts.dart';
import 'syscall_error.dart';
import 'syscall_hook.dart';

/// Callback normalizing a `sys_request_approval` target before precheck and grant binding ([D-2205]).
typedef ApprovalTargetNormalizer = SyscallRequest Function(
  String targetSyscall,
  Map<String, dynamic> targetArgs,
);

/// Built-in explicit approval request syscall name ([D-704], [D-1310]).
const String requestApprovalSyscallName = 'sys_request_approval';

/// Precheck result for the target syscall referenced by `sys_request_approval` ([D-704], [D-1310]).
class ApprovalTargetPrecheck {
  const ApprovalTargetPrecheck.failure({
    required this.error,
    required this.errorDecision,
  }) : targetKind = null,
       normalizedArgs = null,
       hookContext = null,
       ringDecision = null,
       approvalSignature = null,
       approvalPreviewBuilder = null,
       defaultTitle = null;

  const ApprovalTargetPrecheck.success({
    required this.targetKind,
    required this.normalizedArgs,
    required this.hookContext,
    required this.ringDecision,
    this.approvalSignature,
    this.approvalPreviewBuilder,
    this.defaultTitle,
  }) : error = null,
       errorDecision = null;

  final SyscallError? error;
  final AuditDecision? errorDecision;
  final String? targetKind;
  final Map<String, dynamic>? normalizedArgs;
  final SyscallHookContext? hookContext;
  final RingDecision? ringDecision;
  final String? approvalSignature;
  final ApprovalPreviewBuilder? approvalPreviewBuilder;
  final String? defaultTitle;

  bool get ok => error == null;
}

/// Outcome returned by [ApprovalTicketSyscallHandler.execute] for Stage 6-8 recording ([D-1310]).
class ApprovalTicketSyscallOutcome {
  const ApprovalTicketSyscallOutcome({
    required this.approvalRequired,
    required this.decision,
    required this.result,
  });

  final bool approvalRequired;
  final AuditDecision decision;
  final SyscallResult<Map<String, dynamic>> result;
}

/// Callback delegating target validation, hook execution, and policy evaluation to `SyscallGate`.
typedef ApprovalTargetPrechecker =
    Future<ApprovalTargetPrecheck> Function({
      required String targetSyscall,
      required Map<String, dynamic> rawTargetArgs,
    });

/// Callback awaiting user approval with PCB wait-state lifecycle management.
typedef ApprovalRequestAwaiter =
    Future<ApprovalDecision> Function(ApprovalRequest request);

/// Encapsulates argument validation, target policy precheck, and one-time approval ticket issuance
/// for the built-in `sys_request_approval` syscall ([D-704], [D-1310], [D-1314]).
class ApprovalTicketSyscallHandler {
  const ApprovalTicketSyscallHandler._();

  static const int maxReasonLength = 1024;
  static const Set<String> unsupportedApprovalTargets = <String>{
    'sys_exit',
    'sys_llm_chat',
  };

  /// Validates `sys_request_approval` arguments using [SyscallArgsReader] ([D-1314]).
  static SyscallError? validateArgs(Map<String, dynamic> args) {
    return SyscallArgsReader.validate(args, (reader) {
      reader.requireString(
        'syscall',
        trim: true,
        allowEmpty: false,
        message: 'Field "syscall" must be a non-empty string.',
      );
      reader.optionalMap(
        'args',
        message: 'Field "args" must be a JSON object when provided.',
      );
      reader.optionalString(
        'reason',
        trim: false,
        message: 'Field "reason" must be a string when provided.',
      );
    });
  }

  /// Normalizes and redacts `sys_request_approval` arguments ([D-704], [D-1314]).
  static Map<String, dynamic> normalizeArgs(
    Map<String, dynamic> args, {
    required SecretRedactor redactor,
  }) {
    final reader = SyscallArgsReader(args);
    final targetSyscall = reader.requireString('syscall', trim: true);
    final targetArgs = reader.optionalMap('args') ?? <String, dynamic>{};

    String? normalizedReason;
    final rawReason = reader.optionalString('reason', trim: true);
    if (rawReason != null && rawReason.isNotEmpty) {
      final truncatedReason = rawReason.length > maxReasonLength
          ? rawReason.substring(0, maxReasonLength)
          : rawReason;
      normalizedReason = redactor.redactString(truncatedReason);
    }

    return <String, dynamic>{
      'syscall': targetSyscall,
      'args': targetArgs,
      'reason': ?normalizedReason,
    };
  }

  /// Executes `sys_request_approval` target verification and issues a one-time [ApprovalGrant] when approved ([D-704]).
  static Future<ApprovalTicketSyscallOutcome> execute({
    required int seq,
    required String sessionId,
    required ProcessControlBlock pcb,
    required Map<String, dynamic> normalizedRequestArgs,
    required ApprovalGate approvalGate,
    required ApprovalTargetPrechecker precheckTarget,
    required ApprovalRequestAwaiter awaitApproval,
    required Map<String, dynamic> Function(Map<String, dynamic> args)
    buildArgsSummary,
    ApprovalTargetNormalizer? targetNormalizer,
    CancellationToken? cancelToken,
  }) async {
    final rawTargetSyscall = normalizedRequestArgs['syscall'] as String;
    final rawTargetArgs =
        normalizedRequestArgs['args'] as Map<String, dynamic>? ??
        <String, dynamic>{};
    final reason = normalizedRequestArgs['reason'] as String?;

    final normalizedReq = targetNormalizer != null
        ? targetNormalizer(rawTargetSyscall, rawTargetArgs)
        : SyscallRequest(name: rawTargetSyscall, args: rawTargetArgs);
    final targetSyscall = normalizedReq.name;
    final effectiveRawTargetArgs = normalizedReq.args;

    if (targetSyscall == requestApprovalSyscallName) {
      return const ApprovalTicketSyscallOutcome(
        approvalRequired: false,
        decision: AuditDecision.invalidArgs,
        result: SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'RECURSIVE_APPROVAL_FORBIDDEN',
            message:
                'sys_request_approval cannot target sys_request_approval recursively.',
            recoverable: true,
          ),
        ),
      );
    }

    if (unsupportedApprovalTargets.contains(targetSyscall)) {
      return ApprovalTicketSyscallOutcome(
        approvalRequired: false,
        decision: AuditDecision.invalidArgs,
        result: SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'UNSUPPORTED_APPROVAL_TARGET',
            message:
                'Syscall "$targetSyscall" cannot be requested via sys_request_approval.',
            recoverable: true,
          ),
        ),
      );
    }

    final targetPrecheck = await precheckTarget(
      targetSyscall: targetSyscall,
      rawTargetArgs: effectiveRawTargetArgs,
    );
    if (!targetPrecheck.ok) {
      return ApprovalTicketSyscallOutcome(
        approvalRequired: false,
        decision: targetPrecheck.errorDecision ?? AuditDecision.deniedByPolicy,
        result: SyscallResult<Map<String, dynamic>>.failure(
          targetPrecheck.error!,
        ),
      );
    }

    final normalizedTargetArgs = targetPrecheck.normalizedArgs!;
    final targetHookCtx = targetPrecheck.hookContext!;
    final targetRingDecision = targetPrecheck.ringDecision!;
    final targetKind = targetPrecheck.targetKind!;

    if (targetRingDecision == RingDecision.deny) {
      return ApprovalTicketSyscallOutcome(
        approvalRequired: false,
        decision: AuditDecision.deniedByPolicy,
        result: SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.eperm,
            reason: 'DENIED_BY_POLICY',
            message: 'Syscall "$targetSyscall" is denied by ring policy.',
            recoverable: false,
          ),
        ),
      );
    }

    if (targetRingDecision == RingDecision.allow) {
      return ApprovalTicketSyscallOutcome(
        approvalRequired: false,
        decision: AuditDecision.allowed,
        result: SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
          'approved': true,
          'alreadyAllowed': true,
          'decision': 'allow',
          'syscall': targetSyscall,
          'normalizedArgs': normalizedTargetArgs,
          'grantId': null,
        }),
      );
    }

    // targetRingDecision == RingDecision.askUser
    if (cancelToken?.isCancelled ?? false) {
      return const ApprovalTicketSyscallOutcome(
        approvalRequired: true,
        decision: AuditDecision.deniedByUser,
        result: SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.ecancelled,
            reason: 'CANCELLED',
            message: 'Approval request was cancelled before evaluation.',
            recoverable: true,
          ),
        ),
      );
    }

    final sig = targetPrecheck.approvalSignature;
    if (approvalGate.hasAllowAlways(pid: pcb.pid, signature: sig)) {
      final grant = approvalGate.issueGrant(
        pid: pcb.pid,
        syscallName: targetSyscall,
        normalizedArgs: normalizedTargetArgs,
        decisionOption: ApprovalOption.allowAlways,
      );
      return ApprovalTicketSyscallOutcome(
        approvalRequired: true,
        decision: AuditDecision.approvedByUser,
        result: SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
          'approved': true,
          'alreadyAllowed': false,
          'decision': ApprovalOption.allowAlways.wireValue,
          'syscall': targetSyscall,
          'normalizedArgs': normalizedTargetArgs,
          'grantId': grant.grantId,
        }),
      );
    }

    ApprovalPreview? preview;
    if (targetPrecheck.approvalPreviewBuilder != null) {
      preview = await targetPrecheck.approvalPreviewBuilder!(targetHookCtx);
    }

    final approvalReq = ApprovalRequest(
      requestId: 'apr_${sessionId}_$seq',
      sessionId: sessionId,
      pid: pcb.pid,
      syscallName: targetSyscall,
      title: preview?.title ??
          targetPrecheck.defaultTitle ??
          'Approve $targetSyscall',
      kind: preview?.kind ?? targetKind,
      argsSummary: buildArgsSummary(normalizedTargetArgs),
      content: preview?.content ?? const <Map<String, dynamic>>[],
      approvalSignature: sig,
      processName: pcb.name,
      profile: pcb.profile?.wireValue,
      ring: pcb.ring,
      agentReason: reason,
      requestedVia: requestApprovalSyscallName,
      metadata: preview?.metadata,
    );

    final approvalDecision = await awaitApproval(approvalReq);

    if (approvalDecision.cancelled) {
      return const ApprovalTicketSyscallOutcome(
        approvalRequired: true,
        decision: AuditDecision.deniedByUser,
        result: SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.ecancelled,
            reason: 'CANCELLED',
            message: 'Approval request was cancelled.',
            recoverable: true,
          ),
        ),
      );
    }

    if (!approvalDecision.isAllowed) {
      return const ApprovalTicketSyscallOutcome(
        approvalRequired: true,
        decision: AuditDecision.deniedByUser,
        result: SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.eacces,
            reason: 'DENIED_BY_USER',
            message: 'User denied this operation.',
            recoverable: true,
            hint:
                'User denied this operation. Discuss an alternative plan with the user or call sys_tx_rollback to discard working changes.',
          ),
        ),
      );
    }

    final grant = approvalGate.issueGrant(
      pid: pcb.pid,
      syscallName: targetSyscall,
      normalizedArgs: normalizedTargetArgs,
      decisionOption: approvalDecision.option,
      preview: preview,
    );
    return ApprovalTicketSyscallOutcome(
      approvalRequired: true,
      decision: AuditDecision.approvedByUser,
      result: SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
        'approved': true,
        'alreadyAllowed': false,
        'decision': approvalDecision.option.wireValue,
        'syscall': targetSyscall,
        'normalizedArgs': normalizedTargetArgs,
        'grantId': grant.grantId,
      }),
    );
  }
}
