/// Pure syscall contract types and registration descriptors ([D-002], [D-005], [D-010], [D-014], [D-020], [D-816], [D-1905]).
library;

import 'approval_gate.dart';
import 'cancellation.dart';
import 'capability.dart';
import 'execution_priority.dart';
import 'pcb.dart';
import 'syscall_error.dart';

/// Snapshot metadata supplied to `SyscallGate` for Stage 8 `syscalls.jsonl` attribution ([D-010], [D-014]).
class JjAuditInfo {
  const JjAuditInfo({
    this.jjChangeId,
    this.jjOpId,
  });

  final String? jjChangeId;
  final String? jjOpId;
}

/// Unified callback reading `jj` change/op IDs for audit logging, optionally scoped to [pcb] ([D-305], [D-1315]).
typedef JjAuditInfoProvider =
    Future<JjAuditInfo> Function({ProcessControlBlock? pcb});

/// Caller context passed to `SyscallGate.invoke` ([D-002], [D-005], [D-816]).
class SyscallContext {
  const SyscallContext({
    required this.pid,
    required this.capHandle,
    required this.sessionId,
    this.cancelToken,
    this.executionPriority,
  });

  final Pid pid;
  final CapHandle capHandle;
  final String sessionId;
  final CancellationToken? cancelToken;
  final ExecutionPriority? executionPriority;
}

/// Syscall invocation payload ([D-002], [D-2201]).
class SyscallRequest {
  SyscallRequest({
    required this.name,
    Map<String, dynamic> args = const <String, dynamic>{},
    this.invokedViaAlias,
  }) : args = Map<String, dynamic>.unmodifiable(args);

  final String name;
  final Map<String, dynamic> args;

  /// Trusted legacy alias name populated exclusively by host-side `ToolCallNormalizer`
  /// when an LLM invokes a `legacyAliases` tool name. Direct and explicit
  /// `sys_service_call` invocations leave this `null` ([D-2201]).
  final String? invokedViaAlias;
}

/// Execution context supplied to a syscall driver handler at Stage 5.
class SyscallExecutionContext {
  const SyscallExecutionContext({
    required this.syscallSeq,
    required this.context,
    required this.pcb,
    required this.syscallName,
    required this.args,
  });

  final int syscallSeq;
  final SyscallContext context;
  final ProcessControlBlock pcb;
  final String syscallName;
  final Map<String, dynamic> args;

  /// Effective scheduling priority (explicit [SyscallContext.executionPriority] overrides [ProcessControlBlock.executionPriority]).
  ExecutionPriority get effectivePriority =>
      context.executionPriority ?? pcb.executionPriority;
}

typedef SyscallArgValidator = SyscallError? Function(Map<String, dynamic> args);
typedef SyscallArgsNormalizer =
    Map<String, dynamic> Function(Map<String, dynamic> args);
typedef SyscallPreconditionChecker =
    Future<SyscallError?> Function(
      ProcessControlBlock pcb,
      Map<String, dynamic> args,
    );
typedef SyscallPolicyEvaluator =
    Future<RingDecision> Function(
      ProcessControlBlock pcb,
      Map<String, dynamic> args,
    );
typedef SyscallHandler =
    Future<SyscallResult<Map<String, dynamic>>> Function(
      SyscallExecutionContext execContext,
    );
typedef SyscallResultSummaryBuilder =
    Map<String, dynamic>? Function(
      Map<String, dynamic> args,
      SyscallResult<Map<String, dynamic>> result,
    );

/// Declarative kernel registration entry for a syscall ([D-002], [D-005], [D-020]).
class SyscallDefinition {
  const SyscallDefinition({
    required this.name,
    required this.requiredRight,
    this.requiredScope,
    required this.kind,
    this.applyIoCap = true,
    this.cappedTextFields = const <String>[],
    this.validateArgs,
    this.normalizeArgs,
    this.checkPreconditions,
    this.evaluatePolicy,
    this.approvalPreviewBuilder,
    this.approvalSignatureBuilder,
    this.resultSummaryBuilder,
    required this.handler,
  });

  final String name;
  final CapRight requiredRight;

  /// Optional isolated resource/service scope (e.g. `'svc:shared_board'`, `'svc:kanban'`).
  /// When non-null, CSpace must contain an entry with this exact `resourceScope`
  /// granting [requiredRight] ([D-2002]).
  final String? requiredScope;

  final String kind;
  final bool applyIoCap;
  final List<String> cappedTextFields;
  final SyscallArgValidator? validateArgs;
  final SyscallArgsNormalizer? normalizeArgs;
  final SyscallPreconditionChecker? checkPreconditions;
  final SyscallPolicyEvaluator? evaluatePolicy;
  final ApprovalPreviewBuilder? approvalPreviewBuilder;
  final String Function(Map<String, dynamic> args)? approvalSignatureBuilder;
  final SyscallResultSummaryBuilder? resultSummaryBuilder;
  final SyscallHandler handler;
}
