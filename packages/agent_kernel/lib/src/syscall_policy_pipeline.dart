/// Cooperative suspend barrier, Stage 1-4 policy/hook validation pipeline, and approval wait lifecycle ([D-002], [D-220], [D-704], [D-1310], [D-1905]).
library;

import 'approval_gate.dart';
import 'audit_logger.dart';
import 'cancellation.dart';
import 'pcb.dart';
import 'syscall_contracts.dart';
import 'syscall_error.dart';
import 'syscall_hook.dart';

/// Outcome of Stage 1 through Stage 4 pre-approval policy evaluation ([D-1905]).
final class SyscallPolicyEvaluation {
  const SyscallPolicyEvaluation.failure({
    required this.error,
    required this.errorDecision,
    this.definition,
    this.normalizedArgs,
  }) : hookContext = null,
       ringDecision = null;

  const SyscallPolicyEvaluation.success({
    required this.definition,
    required this.normalizedArgs,
    required this.hookContext,
    required this.ringDecision,
  }) : error = null,
       errorDecision = null;

  final SyscallError? error;
  final AuditDecision? errorDecision;
  final SyscallDefinition? definition;
  final Map<String, dynamic>? normalizedArgs;
  final SyscallHookContext? hookContext;
  final RingDecision? ringDecision;

  bool get ok => error == null;
}

class _HookRewriteOutcome {
  const _HookRewriteOutcome.proceed({
    required this.args,
    required this.hookContext,
  }) : failure = null;

  const _HookRewriteOutcome.blocked(this.failure)
    : args = null,
      hookContext = null;

  final Map<String, dynamic>? args;
  final SyscallHookContext? hookContext;
  final SyscallPolicyEvaluation? failure;
}

/// Shared pre-execution policy pipeline extracted from `SyscallGate` ([D-1905]).
final class SyscallPolicyPipeline {
  SyscallPolicyPipeline({
    required this.processTable,
    required this.approvalGate,
    required this.redactor,
    required Map<String, SyscallDefinition> definitions,
    required List<SyscallHook> hooks,
    required List<TxHook> txHooks,
  }) : _definitions = definitions,
       _hooks = hooks,
       _txHooks = txHooks;

  final KernelProcessTable processTable;
  final ApprovalGate approvalGate;
  final SecretRedactor redactor;
  final Map<String, SyscallDefinition> _definitions;
  final List<SyscallHook> _hooks;
  final List<TxHook> _txHooks;

  /// Unified Stage 0.5 / Stage 4.5 cooperative suspend barrier (`SIGSTOP`), excluding `sys_exit` ([D-312], [D-704], [D-1905]).
  Future<SyscallError?> awaitCooperativeSuspendBarrier({
    required ProcessControlBlock pcb,
    required String syscallName,
    CancellationToken? cancelToken,
  }) async {
    if (syscallName == 'sys_exit' || !pcb.suspendController.isSuspended) {
      return null;
    }
    await pcb.suspendController.waitIfSuspended(
      pcb: pcb,
      cancelToken: cancelToken,
    );
    if (cancelToken?.isCancelled ?? false) {
      return const SyscallError(
        code: SyscallErrorCode.ecancelled,
        reason: 'CANCELLED',
        message: 'Syscall cancelled while process was suspended.',
        recoverable: true,
      );
    }
    return null;
  }

  /// Unified Stage 1/2 validation, Stage 3/3.5 Hook execution with mandatory post-rewrite
  /// Stage 1/2 revalidation, and Stage 4 Ring Policy evaluation ([D-002], [D-220], [D-1310], [D-1905]).
  Future<SyscallPolicyEvaluation> evaluateStages1To4({
    required ProcessControlBlock pcb,
    required SyscallContext context,
    required String syscallName,
    required Map<String, dynamic> rawArgs,
    required bool isApprovalPrecheck,
    required bool checkQuotaAndRecord,
  }) async {
    var currentArgs = Map<String, dynamic>.from(rawArgs);

    // Stage 1: Definition lookup, schema/arg validation, and arg normalization.
    final definition = _definitions[syscallName];
    if (definition == null) {
      if (syscallName == 'sys_spawn' && pcb.quota.maxChildProcesses == 0) {
        return SyscallPolicyEvaluation.failure(
          error: const SyscallError(
            code: SyscallErrorCode.eperm,
            reason: 'STAGE1_SINGLE_PROCESS_LOCK',
            message:
                'sys_spawn is locked in Stage 1 (maxChildProcesses = 0).',
            recoverable: false,
          ),
          errorDecision: AuditDecision.deniedByPolicy,
          normalizedArgs: currentArgs,
        );
      }
      return SyscallPolicyEvaluation.failure(
        error: SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'UNKNOWN_SYSCALL',
          message: 'Unknown syscall "$syscallName".',
          recoverable: true,
        ),
        errorDecision: AuditDecision.invalidArgs,
        normalizedArgs: currentArgs,
      );
    }

    final validationError = definition.validateArgs?.call(currentArgs);
    if (validationError != null) {
      return SyscallPolicyEvaluation.failure(
        error: redactError(validationError),
        errorDecision: AuditDecision.invalidArgs,
        definition: definition,
        normalizedArgs: currentArgs,
      );
    }

    if (definition.normalizeArgs != null) {
      currentArgs = Map<String, dynamic>.from(
        definition.normalizeArgs!(currentArgs),
      );
    }

    // Stage 2: Quota, CSpace capability, Stage 1 lock, and TxState/VFS preconditions.
    if (checkQuotaAndRecord) {
      final quotaError = pcb.quotaUsage.checkBeforeSyscall(pcb.quota);
      if (quotaError != null) {
        return SyscallPolicyEvaluation.failure(
          error: redactError(quotaError),
          errorDecision: AuditDecision.quotaExceeded,
          definition: definition,
          normalizedArgs: currentArgs,
        );
      }

      if (syscallName == 'sys_spawn') {
        final spawnError = processTable.validateSpawnAllowed(pcb.pid);
        if (spawnError != null) {
          return SyscallPolicyEvaluation.failure(
            error: redactError(spawnError),
            errorDecision: spawnError.code == SyscallErrorCode.edquot
                ? AuditDecision.quotaExceeded
                : AuditDecision.deniedByPolicy,
            definition: definition,
            normalizedArgs: currentArgs,
          );
        }
      }
    }

    final hasCapability = pcb.cspace.hasScopedRightForContext(
      context.capHandle,
      definition.requiredRight,
      requiredScope: definition.requiredScope,
    );
    if (!hasCapability) {
      final scopeSuffix = definition.requiredScope != null
          ? ' in scope "${definition.requiredScope}"'
          : '';
      return SyscallPolicyEvaluation.failure(
        error: SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'CAPABILITY_DENIED',
          message:
              'Capability "${context.capHandle.id}" lacks right "${definition.requiredRight.name}"$scopeSuffix for $syscallName.',
          recoverable: false,
          details: definition.requiredScope == null
              ? null
              : <String, dynamic>{
                  'syscall': syscallName,
                  'requiredRight': definition.requiredRight.name,
                  'requiredScope': definition.requiredScope,
                },
        ),
        errorDecision: AuditDecision.deniedByPolicy,
        definition: definition,
        normalizedArgs: currentArgs,
      );
    }

    if (definition.checkPreconditions != null) {
      final preError = await definition.checkPreconditions!(pcb, currentArgs);
      if (preError != null) {
        return SyscallPolicyEvaluation.failure(
          error: redactError(preError),
          errorDecision: decisionForPreconditionError(preError.code),
          definition: definition,
          normalizedArgs: currentArgs,
        );
      }
    }

    if (checkQuotaAndRecord) {
      pcb.quotaUsage.recordSyscall();
    }

    // Stage 3: beforeSyscall hook chain in FIFO order (MUST execute before Stage 4).
    var hookContext = buildHookContext(
      pcb: pcb,
      context: context,
      syscallName: syscallName,
      args: currentArgs,
      isApprovalPrecheck: isApprovalPrecheck,
    );

    for (final hook in _hooks) {
      final hookResult = await hook.beforeSyscall(hookContext);
      final rewriteOutcome = await _applyHookBeforeResult(
        hookResult: hookResult,
        hookName: hook.name,
        hookPoint: 'beforeSyscall',
        pcb: pcb,
        context: context,
        syscallName: syscallName,
        definition: definition,
        currentArgs: currentArgs,
        currentHookContext: hookContext,
        isApprovalPrecheck: isApprovalPrecheck,
      );
      if (rewriteOutcome.failure != null) {
        return rewriteOutcome.failure!;
      }
      currentArgs = rewriteOutcome.args!;
      hookContext = rewriteOutcome.hookContext!;
    }

    // Stage 3.5: sys_tx_squash dedicated TxHook.onTxSquash chain BEFORE Stage 4 ([D-202], [D-220]).
    if (syscallName == 'sys_tx_squash' && _txHooks.isNotEmpty) {
      for (final txHook in _txHooks) {
        final txResult = await txHook.onTxSquash(hookContext);
        final rewriteOutcome = await _applyHookBeforeResult(
          hookResult: txResult,
          hookName: txHook.name,
          hookPoint: 'onTxSquash',
          pcb: pcb,
          context: context,
          syscallName: syscallName,
          definition: definition,
          currentArgs: currentArgs,
          currentHookContext: hookContext,
          isApprovalPrecheck: isApprovalPrecheck,
        );
        if (rewriteOutcome.failure != null) {
          return rewriteOutcome.failure!;
        }
        currentArgs = rewriteOutcome.args!;
        hookContext = rewriteOutcome.hookContext!;
      }
    }

    // Stage 4 (policy evaluation on final validated/rewritten args).
    final ringDecision = definition.evaluatePolicy != null
        ? await definition.evaluatePolicy!(pcb, currentArgs)
        : RingDecision.allow;

    return SyscallPolicyEvaluation.success(
      definition: definition,
      normalizedArgs: currentArgs,
      hookContext: hookContext,
      ringDecision: ringDecision,
    );
  }

  /// Evaluates user approval while managing [ProcessState.waitingApproval] transitions and lifecycle hooks ([D-704], [D-1905]).
  Future<ApprovalDecision> awaitApprovalWithLifecycle({
    required ProcessControlBlock pcb,
    required ApprovalRequest request,
    CancellationToken? cancelToken,
  }) async {
    if (approvalGate.hasAllowAlways(
      pid: pcb.pid,
      signature: request.approvalSignature,
    )) {
      return const ApprovalDecision.allowAlways();
    }

    final prevState = pcb.state;
    if (!pcb.suspendController.isSuspended &&
        pcb.state != ProcessState.terminated) {
      pcb.state = ProcessState.waitingApproval;
    }

    try {
      approvalGate.onApprovalWaitStart?.call(pcb.pid);
    } catch (_) {
      // Non-critical lifecycle hook error must not abort approval evaluation.
    }

    try {
      return await approvalGate.evaluate(
        request,
        cancelToken: cancelToken,
      );
    } finally {
      try {
        approvalGate.onApprovalWaitEnd?.call(pcb.pid);
      } catch (_) {
        // Non-critical lifecycle hook error must not abort state restoration.
      }
      if (pcb.state == ProcessState.terminated) {
        // Preserve terminated state.
      } else if (pcb.suspendController.isSuspended) {
        pcb.state = ProcessState.stopped;
      } else if (pcb.state == ProcessState.waitingApproval) {
        pcb.state = prevState == ProcessState.ready
            ? ProcessState.running
            : prevState;
      }
    }
  }

  Future<_HookRewriteOutcome> _applyHookBeforeResult({
    required HookBeforeResult hookResult,
    required String hookName,
    required String hookPoint,
    required ProcessControlBlock pcb,
    required SyscallContext context,
    required String syscallName,
    required SyscallDefinition definition,
    required Map<String, dynamic> currentArgs,
    required SyscallHookContext currentHookContext,
    required bool isApprovalPrecheck,
  }) async {
    if (hookResult is HookBlock) {
      return _HookRewriteOutcome.blocked(
        SyscallPolicyEvaluation.failure(
          error: redactError(
            SyscallError(
              code: SyscallErrorCode.eperm,
              reason: 'HOOK_BLOCKED',
              message: hookResult.message,
              recoverable: true,
              hint: hookResult.hint,
              details: <String, dynamic>{
                'hookName': hookName,
                'blockReason': hookResult.reason,
                'hookPoint': hookPoint,
              },
            ),
          ),
          errorDecision: AuditDecision.hookBlocked,
          definition: definition,
          normalizedArgs: currentArgs,
        ),
      );
    }

    if (hookResult is HookModifyArgs) {
      final modifiedArgs = Map<String, dynamic>.from(hookResult.args);
      final revalidationError = definition.validateArgs?.call(modifiedArgs);
      if (revalidationError != null) {
        return _HookRewriteOutcome.blocked(
          SyscallPolicyEvaluation.failure(
            error: redactError(revalidationError),
            errorDecision: AuditDecision.invalidArgs,
            definition: definition,
            normalizedArgs: currentArgs,
          ),
        );
      }
      final nextArgs = definition.normalizeArgs != null
          ? Map<String, dynamic>.from(definition.normalizeArgs!(modifiedArgs))
          : modifiedArgs;
      final stillHasCapability = pcb.cspace.hasScopedRightForContext(
        context.capHandle,
        definition.requiredRight,
        requiredScope: definition.requiredScope,
      );
      if (!stillHasCapability) {
        final scopeSuffix = definition.requiredScope != null
            ? ' in scope "${definition.requiredScope}"'
            : '';
        return _HookRewriteOutcome.blocked(
          SyscallPolicyEvaluation.failure(
            error: SyscallError(
              code: SyscallErrorCode.eperm,
              reason: 'CAPABILITY_DENIED',
              message:
                  'Capability "${context.capHandle.id}" lacks right "${definition.requiredRight.name}"$scopeSuffix for $syscallName.',
              recoverable: false,
              details: definition.requiredScope == null
                  ? null
                  : <String, dynamic>{
                      'syscall': syscallName,
                      'requiredRight': definition.requiredRight.name,
                      'requiredScope': definition.requiredScope,
                    },
            ),
            errorDecision: AuditDecision.deniedByPolicy,
            definition: definition,
            normalizedArgs: nextArgs,
          ),
        );
      }
      if (definition.checkPreconditions != null) {
        final preError = await definition.checkPreconditions!(pcb, nextArgs);
        if (preError != null) {
          return _HookRewriteOutcome.blocked(
            SyscallPolicyEvaluation.failure(
              error: redactError(preError),
              errorDecision: decisionForPreconditionError(preError.code),
              definition: definition,
              normalizedArgs: nextArgs,
            ),
          );
        }
      }
      final nextHookContext = buildHookContext(
        pcb: pcb,
        context: context,
        syscallName: syscallName,
        args: nextArgs,
        isApprovalPrecheck: isApprovalPrecheck,
      );
      return _HookRewriteOutcome.proceed(
        args: nextArgs,
        hookContext: nextHookContext,
      );
    }

    return _HookRewriteOutcome.proceed(
      args: currentArgs,
      hookContext: currentHookContext,
    );
  }

  SyscallHookContext buildHookContext({
    required ProcessControlBlock pcb,
    required SyscallContext context,
    required String syscallName,
    required Map<String, dynamic> args,
    required bool isApprovalPrecheck,
  }) {
    return SyscallHookContext(
      pid: pcb.pid,
      ring: pcb.ring,
      sessionId: context.sessionId,
      syscallName: syscallName,
      args: args,
      jjContext: pcb.jjContext,
      namespace: pcb.namespace,
      isApprovalPrecheck: isApprovalPrecheck,
    );
  }

  static AuditDecision decisionForPreconditionError(SyscallErrorCode code) {
    return switch (code) {
      SyscallErrorCode.einval => AuditDecision.invalidArgs,
      SyscallErrorCode.edquot => AuditDecision.quotaExceeded,
      SyscallErrorCode.econflict => AuditDecision.deniedByPolicy,
      _ => AuditDecision.deniedByPolicy,
    };
  }

  SyscallError redactError(SyscallError error) {
    return SyscallError(
      code: error.code,
      reason: error.reason,
      message: redactor.redactString(error.message),
      recoverable: error.recoverable,
      hint: error.hint == null ? null : redactor.redactString(error.hint!),
      details: error.details == null
          ? null
          : redactor.redactJson(error.details) as Map<String, dynamic>,
    );
  }

  Map<String, dynamic> buildArgsSummary(Map<String, dynamic> args) {
    final summary = <String, dynamic>{};
    for (final entry in args.entries) {
      final val = entry.value;
      if (val is String && val.length > 512) {
        summary[entry.key] = '${val.substring(0, 512)}...(${val.length} chars)';
      } else {
        summary[entry.key] = val;
      }
    }
    return redactor.redactJson(summary) as Map<String, dynamic>;
  }
}
