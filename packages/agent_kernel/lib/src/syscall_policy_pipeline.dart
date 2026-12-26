/// Cooperative suspend barrier, Stage 1-4 policy/hook validation pipeline, and approval wait lifecycle ([D-002], [D-220], [D-704], [D-1310], [D-1905]).
library;

import 'approval_gate.dart';
import 'audit_logger.dart';
import 'cancellation.dart';
import 'pcb.dart';
import 'service_ipc_contracts.dart';
import 'syscall_contracts.dart';
import 'syscall_error.dart';
import 'syscall_hook.dart';

/// Outcome of Stage 1 through Stage 4 pre-approval policy evaluation ([D-1905], [D-2203], [D-2902], [D-2905]).
final class SyscallPolicyEvaluation {
  const SyscallPolicyEvaluation.failure({
    required this.error,
    required this.errorDecision,
    this.definition,
    this.normalizedArgs,
    this.hookContext,
    this.eligibleForStage6OnEarlyFailure = false,
    this.hookInterventions = const <HookInterventionRecord>[],
    this.serviceId,
    this.serviceCommand,
    this.resolvedServiceCommand,
  }) : ringDecision = null;

  const SyscallPolicyEvaluation.success({
    required this.definition,
    required this.normalizedArgs,
    required this.hookContext,
    required this.ringDecision,
    this.hookInterventions = const <HookInterventionRecord>[],
    this.serviceId,
    this.serviceCommand,
    this.resolvedServiceCommand,
  }) : error = null,
       errorDecision = null,
       eligibleForStage6OnEarlyFailure = false;

  final SyscallError? error;
  final AuditDecision? errorDecision;
  final SyscallDefinition? definition;
  final Map<String, dynamic>? normalizedArgs;
  final SyscallHookContext? hookContext;
  final RingDecision? ringDecision;
  final bool eligibleForStage6OnEarlyFailure;
  final List<HookInterventionRecord> hookInterventions;
  final String? serviceId;
  final String? serviceCommand;
  final ResolvedServiceCommand? resolvedServiceCommand;

  bool get ok => error == null;
}

class _HookRewriteOutcome {
  const _HookRewriteOutcome.proceed({
    required this.args,
    required this.hookContext,
    this.innerArgs,
  }) : failure = null;

  const _HookRewriteOutcome.blocked(this.failure)
    : args = null,
      hookContext = null,
      innerArgs = null;

  final Map<String, dynamic>? args;
  final Map<String, dynamic>? innerArgs;
  final SyscallHookContext? hookContext;
  final SyscallPolicyEvaluation? failure;
}

/// Shared pre-execution policy pipeline extracted from `SyscallGate` ([D-1905], [D-2902], [D-2903]).
final class SyscallPolicyPipeline {
  SyscallPolicyPipeline({
    required this.processTable,
    required this.approvalGate,
    required this.redactor,
    required Map<String, SyscallDefinition> definitions,
    required List<SyscallHook> hooks,
    required List<TxHook> txHooks,
    ServiceCommandResolver? serviceCommandResolver,
    this.onHookError,
  }) : _definitions = definitions,
       _hooks = hooks,
       _txHooks = txHooks,
       _serviceCommandResolver = serviceCommandResolver;

  static const int maxHookExceptionReasonChars = 256;
  static const String _truncationSuffix = '...[truncated]';

  final KernelProcessTable processTable;
  final ApprovalGate approvalGate;
  final SecretRedactor redactor;
  final HookErrorCallback? onHookError;
  final Map<String, SyscallDefinition> _definitions;
  final List<SyscallHook> _hooks;
  final List<TxHook> _txHooks;
  final ServiceCommandResolver? _serviceCommandResolver;

  /// Builds the isolated `allow_always` approval signature for `sys_service_call` ([D-2205]).
  static String buildScopedServiceApprovalSignature({
    required String serviceId,
    required String command,
    required Map<String, dynamic> innerArgs,
    String Function(Map<String, dynamic> innerArgs)? signatureBuilder,
  }) {
    final raw = signatureBuilder?.call(innerArgs).trim() ?? '';
    return raw.isEmpty
        ? 'svc:$serviceId:$command'
        : 'svc:$serviceId:$command:$raw';
  }

  /// Extracts the inner `args` map from a normalized `sys_service_call` outer envelope.
  static Map<String, dynamic> extractServiceInnerArgs(
    Map<String, dynamic> outerArgs,
  ) {
    final inner = outerArgs['args'];
    if (inner is Map<String, dynamic>) {
      return inner;
    }
    if (inner is Map) {
      return Map<String, dynamic>.from(inner);
    }
    return const <String, dynamic>{};
  }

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
        hookContext: buildHookContext(
          pcb: pcb,
          context: context,
          syscallName: syscallName,
          args: currentArgs,
          isApprovalPrecheck: isApprovalPrecheck,
        ),
        eligibleForStage6OnEarlyFailure: true,
      );
    }

    if (syscallName == kSysServiceCallName) {
      return _evaluateServiceCallStages1To4(
        pcb: pcb,
        context: context,
        definition: definition,
        rawArgs: currentArgs,
        isApprovalPrecheck: isApprovalPrecheck,
        checkQuotaAndRecord: checkQuotaAndRecord,
      );
    }

    final validationError = definition.validateArgs?.call(currentArgs);
    if (validationError != null) {
      final isEinval = validationError.code == SyscallErrorCode.einval;
      return SyscallPolicyEvaluation.failure(
        error: redactError(validationError),
        errorDecision: AuditDecision.invalidArgs,
        definition: definition,
        normalizedArgs: currentArgs,
        hookContext: isEinval
            ? buildHookContext(
                pcb: pcb,
                context: context,
                syscallName: syscallName,
                args: currentArgs,
                isApprovalPrecheck: isApprovalPrecheck,
              )
            : null,
        eligibleForStage6OnEarlyFailure: isEinval,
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
    final hookInterventions = <HookInterventionRecord>[];
    var hookContext = buildHookContext(
      pcb: pcb,
      context: context,
      syscallName: syscallName,
      args: currentArgs,
      isApprovalPrecheck: isApprovalPrecheck,
    );

    for (final hook in _hooks) {
      final hookServiceId = resolveHookServiceId(hook);
      final HookBeforeResult hookResult;
      try {
        hookResult = await hook.beforeSyscall(hookContext);
      } on Object catch (e, st) {
        return _buildFailClosedHookErrorEvaluation(
          hookName: hook.name,
          hookServiceId: hookServiceId,
          hookPoint: 'beforeSyscall',
          error: e,
          stackTrace: st,
          definition: definition,
          normalizedArgs: currentArgs,
          interventions: hookInterventions,
        );
      }
      final rewriteOutcome = await _applyHookBeforeResult(
        hookResult: hookResult,
        hookName: hook.name,
        hookServiceId: hookServiceId,
        hookPoint: 'beforeSyscall',
        pcb: pcb,
        context: context,
        syscallName: syscallName,
        definition: definition,
        currentArgs: currentArgs,
        currentHookContext: hookContext,
        isApprovalPrecheck: isApprovalPrecheck,
        interventions: hookInterventions,
      );
      if (rewriteOutcome.failure != null) {
        return rewriteOutcome.failure!;
      }
      currentArgs = rewriteOutcome.args!;
      hookContext = rewriteOutcome.hookContext!;
    }

    // Stage 3.5: sys_tx_squash dedicated TxHook.onTxSquash chain BEFORE Stage 4 ([D-202], [D-220], [D-2903]).
    if (syscallName == 'sys_tx_squash' && _txHooks.isNotEmpty) {
      for (final txHook in _txHooks) {
        final txHookServiceId = resolveHookServiceId(txHook);
        final HookBeforeResult txResult;
        try {
          txResult = await txHook.onTxSquash(hookContext);
        } on Object catch (e, st) {
          return _buildFailClosedHookErrorEvaluation(
            hookName: txHook.name,
            hookServiceId: txHookServiceId,
            hookPoint: 'onTxSquash',
            error: e,
            stackTrace: st,
            definition: definition,
            normalizedArgs: currentArgs,
            interventions: hookInterventions,
          );
        }
        final rewriteOutcome = await _applyHookBeforeResult(
          hookResult: txResult,
          hookName: txHook.name,
          hookServiceId: txHookServiceId,
          hookPoint: 'onTxSquash',
          pcb: pcb,
          context: context,
          syscallName: syscallName,
          definition: definition,
          currentArgs: currentArgs,
          currentHookContext: hookContext,
          isApprovalPrecheck: isApprovalPrecheck,
          interventions: hookInterventions,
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
      hookInterventions: List<HookInterventionRecord>.unmodifiable(
        hookInterventions,
      ),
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
    required String? hookServiceId,
    required String hookPoint,
    required ProcessControlBlock pcb,
    required SyscallContext context,
    required String syscallName,
    required SyscallDefinition definition,
    required Map<String, dynamic> currentArgs,
    required SyscallHookContext currentHookContext,
    required bool isApprovalPrecheck,
    required List<HookInterventionRecord> interventions,
  }) async {
    if (hookResult is HookBlock) {
      interventions.add(
        HookInterventionRecord(
          hookName: hookName,
          serviceId: hookServiceId,
          hookPoint: hookPoint,
          action: 'block',
          reason: hookResult.reason,
        ),
      );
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
                'serviceId': ?hookServiceId,
                'blockReason': hookResult.reason,
                'hookPoint': hookPoint,
              },
            ),
          ),
          errorDecision: AuditDecision.hookBlocked,
          definition: definition,
          normalizedArgs: currentArgs,
          hookInterventions: List<HookInterventionRecord>.unmodifiable(
            interventions,
          ),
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
            hookInterventions: List<HookInterventionRecord>.unmodifiable(
              interventions,
            ),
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
            hookInterventions: List<HookInterventionRecord>.unmodifiable(
              interventions,
            ),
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
              hookInterventions: List<HookInterventionRecord>.unmodifiable(
                interventions,
              ),
            ),
          );
        }
      }
      interventions.add(
        HookInterventionRecord(
          hookName: hookName,
          serviceId: hookServiceId,
          hookPoint: hookPoint,
          action: 'modify_args',
        ),
      );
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
    String? serviceId,
    String? serviceCommand,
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
      serviceId: serviceId,
      serviceCommand: serviceCommand,
    );
  }

  /// Dedicated Stage 1..4 evaluation for `sys_service_call` enforcing invariants (1) & (2) ([D-2203], [D-2204]).
  Future<SyscallPolicyEvaluation> _evaluateServiceCallStages1To4({
    required ProcessControlBlock pcb,
    required SyscallContext context,
    required SyscallDefinition definition,
    required Map<String, dynamic> rawArgs,
    required bool isApprovalPrecheck,
    required bool checkQuotaAndRecord,
  }) async {
    // Capture any parseable service/command early for Stage 8 audit attribution.
    final rawSvc = rawArgs['service'];
    final rawCmd = rawArgs['command'];
    final parsedServiceId =
        rawSvc is String && rawSvc.trim().isNotEmpty ? rawSvc.trim() : null;
    final parsedServiceCommand =
        rawCmd is String && rawCmd.trim().isNotEmpty ? rawCmd.trim() : null;

    // 1. Strict outer envelope validation.
    for (final key in rawArgs.keys) {
      if (key != 'service' && key != 'command' && key != 'args') {
        return SyscallPolicyEvaluation.failure(
          error: const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_SERVICE_CALL_ENVELOPE',
            message:
                'sys_service_call accepts only "service", "command", and optional "args".',
            recoverable: true,
          ),
          errorDecision: AuditDecision.invalidArgs,
          definition: definition,
          normalizedArgs: rawArgs,
          hookContext: buildHookContext(
            pcb: pcb,
            context: context,
            syscallName: kSysServiceCallName,
            args: rawArgs,
            isApprovalPrecheck: isApprovalPrecheck,
            serviceId: parsedServiceId,
            serviceCommand: parsedServiceCommand,
          ),
          eligibleForStage6OnEarlyFailure: true,
          serviceId: parsedServiceId,
          serviceCommand: parsedServiceCommand,
        );
      }
    }

    if (parsedServiceId == null ||
        !kServiceIdPattern.hasMatch(parsedServiceId)) {
      return SyscallPolicyEvaluation.failure(
        error: const SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_SERVICE_ID',
          message:
              'Field "service" must match ^[a-z][a-z0-9_]{1,31}\$.',
          recoverable: true,
        ),
        errorDecision: AuditDecision.invalidArgs,
        definition: definition,
        normalizedArgs: rawArgs,
        hookContext: buildHookContext(
          pcb: pcb,
          context: context,
          syscallName: kSysServiceCallName,
          args: rawArgs,
          isApprovalPrecheck: isApprovalPrecheck,
          serviceId: parsedServiceId,
          serviceCommand: parsedServiceCommand,
        ),
        eligibleForStage6OnEarlyFailure: true,
        serviceId: parsedServiceId,
        serviceCommand: parsedServiceCommand,
      );
    }

    if (parsedServiceCommand == null ||
        !kServiceCommandPattern.hasMatch(parsedServiceCommand)) {
      return SyscallPolicyEvaluation.failure(
        error: const SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_SERVICE_COMMAND',
          message:
              'Field "command" must match ^[a-z][a-z0-9_]{1,47}\$.',
          recoverable: true,
        ),
        errorDecision: AuditDecision.invalidArgs,
        definition: definition,
        normalizedArgs: rawArgs,
        hookContext: buildHookContext(
          pcb: pcb,
          context: context,
          syscallName: kSysServiceCallName,
          args: rawArgs,
          isApprovalPrecheck: isApprovalPrecheck,
          serviceId: parsedServiceId,
          serviceCommand: parsedServiceCommand,
        ),
        eligibleForStage6OnEarlyFailure: true,
        serviceId: parsedServiceId,
        serviceCommand: parsedServiceCommand,
      );
    }

    final rawInner = rawArgs['args'];
    if (rawInner != null && rawInner is! Map) {
      return SyscallPolicyEvaluation.failure(
        error: const SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_SERVICE_CALL_ARGS',
          message: 'Field "args" must be a JSON object when provided.',
          recoverable: true,
        ),
        errorDecision: AuditDecision.invalidArgs,
        definition: definition,
        normalizedArgs: rawArgs,
        hookContext: buildHookContext(
          pcb: pcb,
          context: context,
          syscallName: kSysServiceCallName,
          args: rawArgs,
          isApprovalPrecheck: isApprovalPrecheck,
          serviceId: parsedServiceId,
          serviceCommand: parsedServiceCommand,
        ),
        eligibleForStage6OnEarlyFailure: true,
        serviceId: parsedServiceId,
        serviceCommand: parsedServiceCommand,
      );
    }

    // 2. Destination lock.
    final lockedService = parsedServiceId;
    final lockedCommand = parsedServiceCommand;
    var currentInnerArgs = rawInner == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(rawInner as Map);

    // 3. Command resolution (hidden / unknown / unmounted => ENOENT without leaking valid names).
    final resolved = _serviceCommandResolver?.resolveCommand(
      serviceId: lockedService,
      command: lockedCommand,
      callerPcb: pcb,
    );
    if (resolved == null) {
      return SyscallPolicyEvaluation.failure(
        error: SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'SERVICE_COMMAND_NOT_AVAILABLE',
          message:
              'Service command "$lockedService.$lockedCommand" is not available in this session.',
          recoverable: false,
        ),
        errorDecision: AuditDecision.deniedByPolicy,
        definition: definition,
        normalizedArgs: <String, dynamic>{
          'service': lockedService,
          'command': lockedCommand,
          'args': Map<String, dynamic>.unmodifiable(currentInnerArgs),
        },
        serviceId: lockedService,
        serviceCommand: lockedCommand,
      );
    }

    // 4. Inner args validation & normalization.
    final validationError = resolved.validateArgs?.call(currentInnerArgs);
    if (validationError != null) {
      final invalidOuterArgs = <String, dynamic>{
        'service': lockedService,
        'command': lockedCommand,
        'args': Map<String, dynamic>.unmodifiable(currentInnerArgs),
      };
      final isEinval = validationError.code == SyscallErrorCode.einval;
      return SyscallPolicyEvaluation.failure(
        error: redactError(validationError),
        errorDecision: AuditDecision.invalidArgs,
        definition: definition,
        normalizedArgs: invalidOuterArgs,
        hookContext: isEinval
            ? buildHookContext(
                pcb: pcb,
                context: context,
                syscallName: kSysServiceCallName,
                args: invalidOuterArgs,
                isApprovalPrecheck: isApprovalPrecheck,
                serviceId: lockedService,
                serviceCommand: lockedCommand,
              )
            : null,
        eligibleForStage6OnEarlyFailure: isEinval,
        serviceId: lockedService,
        serviceCommand: lockedCommand,
        resolvedServiceCommand: resolved,
      );
    }

    if (resolved.normalizeArgs != null) {
      currentInnerArgs = Map<String, dynamic>.from(
        resolved.normalizeArgs!(currentInnerArgs),
      );
    }
    var currentOuterArgs = <String, dynamic>{
      'service': lockedService,
      'command': lockedCommand,
      'args': Map<String, dynamic>.unmodifiable(currentInnerArgs),
    };

    // Stage 2: Quota, forced `'svc:$lockedService'` scope check (Invariant ①), preconditions.
    if (checkQuotaAndRecord) {
      final quotaError = pcb.quotaUsage.checkBeforeSyscall(pcb.quota);
      if (quotaError != null) {
        return SyscallPolicyEvaluation.failure(
          error: redactError(quotaError),
          errorDecision: AuditDecision.quotaExceeded,
          definition: definition,
          normalizedArgs: currentOuterArgs,
          serviceId: lockedService,
          serviceCommand: lockedCommand,
          resolvedServiceCommand: resolved,
        );
      }
    }

    final requiredScope = 'svc:$lockedService';
    final hasCapability = pcb.cspace.hasScopedRightForContext(
      context.capHandle,
      resolved.requiredRight,
      requiredScope: requiredScope,
    );
    if (!hasCapability) {
      return SyscallPolicyEvaluation.failure(
        error: SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'CAPABILITY_DENIED',
          message:
              'Capability "${context.capHandle.id}" lacks right "${resolved.requiredRight.name}" '
              'in scope "$requiredScope" for sys_service_call ($lockedService.$lockedCommand).',
          recoverable: false,
          details: <String, dynamic>{
            'syscall': kSysServiceCallName,
            'service': lockedService,
            'command': lockedCommand,
            'requiredRight': resolved.requiredRight.name,
            'requiredScope': requiredScope,
          },
        ),
        errorDecision: AuditDecision.deniedByPolicy,
        definition: definition,
        normalizedArgs: currentOuterArgs,
        serviceId: lockedService,
        serviceCommand: lockedCommand,
        resolvedServiceCommand: resolved,
      );
    }

    if (resolved.checkPreconditions != null) {
      final preError = await resolved.checkPreconditions!(
        pcb,
        Map<String, dynamic>.unmodifiable(currentInnerArgs),
      );
      if (preError != null) {
        return SyscallPolicyEvaluation.failure(
          error: redactError(preError),
          errorDecision: decisionForPreconditionError(preError.code),
          definition: definition,
          normalizedArgs: currentOuterArgs,
          serviceId: lockedService,
          serviceCommand: lockedCommand,
          resolvedServiceCommand: resolved,
        );
      }
    }

    if (checkQuotaAndRecord) {
      pcb.quotaUsage.recordSyscall();
    }

    // Stage 3: beforeSyscall hooks with Hook Target Lock (Invariant ②).
    final hookInterventions = <HookInterventionRecord>[];
    var hookContext = buildHookContext(
      pcb: pcb,
      context: context,
      syscallName: kSysServiceCallName,
      args: currentOuterArgs,
      isApprovalPrecheck: isApprovalPrecheck,
      serviceId: lockedService,
      serviceCommand: lockedCommand,
    );

    for (final hook in _hooks) {
      final hookServiceId = resolveHookServiceId(hook);
      final HookBeforeResult hookResult;
      try {
        hookResult = await hook.beforeSyscall(hookContext);
      } on Object catch (e, st) {
        return _buildFailClosedHookErrorEvaluation(
          hookName: hook.name,
          hookServiceId: hookServiceId,
          hookPoint: 'beforeSyscall',
          error: e,
          stackTrace: st,
          definition: definition,
          normalizedArgs: currentOuterArgs,
          interventions: hookInterventions,
          serviceId: lockedService,
          serviceCommand: lockedCommand,
          resolvedServiceCommand: resolved,
        );
      }
      final rewriteOutcome = await _applyServiceCallHookBeforeResult(
        hookResult: hookResult,
        hookName: hook.name,
        hookServiceId: hookServiceId,
        pcb: pcb,
        context: context,
        definition: definition,
        lockedService: lockedService,
        lockedCommand: lockedCommand,
        requiredScope: requiredScope,
        resolved: resolved,
        currentOuterArgs: currentOuterArgs,
        currentInnerArgs: currentInnerArgs,
        currentHookContext: hookContext,
        isApprovalPrecheck: isApprovalPrecheck,
        interventions: hookInterventions,
      );
      if (rewriteOutcome.failure != null) {
        return rewriteOutcome.failure!;
      }
      currentOuterArgs = rewriteOutcome.args!;
      if (rewriteOutcome.innerArgs != null) {
        currentInnerArgs = rewriteOutcome.innerArgs!;
      }
      hookContext = rewriteOutcome.hookContext!;
    }

    // Stage 4: Policy evaluation on final validated/rewritten inner args.
    final ringDecision = resolved.evaluatePolicy != null
        ? await resolved.evaluatePolicy!(
            pcb,
            Map<String, dynamic>.unmodifiable(currentInnerArgs),
          )
        : RingDecision.allow;

    return SyscallPolicyEvaluation.success(
      definition: definition,
      normalizedArgs: currentOuterArgs,
      hookContext: hookContext,
      ringDecision: ringDecision,
      hookInterventions: List<HookInterventionRecord>.unmodifiable(
        hookInterventions,
      ),
      serviceId: lockedService,
      serviceCommand: lockedCommand,
      resolvedServiceCommand: resolved,
    );
  }

  Future<_HookRewriteOutcome> _applyServiceCallHookBeforeResult({
    required HookBeforeResult hookResult,
    required String hookName,
    required String? hookServiceId,
    required ProcessControlBlock pcb,
    required SyscallContext context,
    required SyscallDefinition definition,
    required String lockedService,
    required String lockedCommand,
    required String requiredScope,
    required ResolvedServiceCommand resolved,
    required Map<String, dynamic> currentOuterArgs,
    required Map<String, dynamic> currentInnerArgs,
    required SyscallHookContext currentHookContext,
    required bool isApprovalPrecheck,
    required List<HookInterventionRecord> interventions,
  }) async {
    if (hookResult is HookBlock) {
      interventions.add(
        HookInterventionRecord(
          hookName: hookName,
          serviceId: hookServiceId,
          hookPoint: 'beforeSyscall',
          action: 'block',
          reason: hookResult.reason,
        ),
      );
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
                'serviceId': ?hookServiceId,
                'blockReason': hookResult.reason,
                'hookPoint': 'beforeSyscall',
              },
            ),
          ),
          errorDecision: AuditDecision.hookBlocked,
          definition: definition,
          normalizedArgs: currentOuterArgs,
          hookInterventions: List<HookInterventionRecord>.unmodifiable(
            interventions,
          ),
          serviceId: lockedService,
          serviceCommand: lockedCommand,
          resolvedServiceCommand: resolved,
        ),
      );
    }

    if (hookResult is HookModifyArgs) {
      final newArgs = hookResult.args;
      final hasOnlyAllowedKeys = newArgs.keys.every(
        (k) => k == 'service' || k == 'command' || k == 'args',
      );
      final targetMutated =
          !hasOnlyAllowedKeys ||
          newArgs['service'] != lockedService ||
          newArgs['command'] != lockedCommand ||
          (newArgs['args'] != null && newArgs['args'] is! Map);
      if (targetMutated) {
        interventions.add(
          HookInterventionRecord(
            hookName: hookName,
            serviceId: hookServiceId,
            hookPoint: 'beforeSyscall',
            action: 'block',
            reason: 'HOOK_TARGET_MUTATION_FORBIDDEN',
          ),
        );
        return _HookRewriteOutcome.blocked(
          SyscallPolicyEvaluation.failure(
            error: SyscallError(
              code: SyscallErrorCode.eperm,
              reason: 'HOOK_TARGET_MUTATION_FORBIDDEN',
              message:
                  'SyscallHook "$hookName" attempted to mutate locked service target '
                  '("$lockedService.$lockedCommand").',
              recoverable: false,
            ),
            errorDecision: AuditDecision.hookBlocked,
            definition: definition,
            normalizedArgs: currentOuterArgs,
            hookInterventions: List<HookInterventionRecord>.unmodifiable(
              interventions,
            ),
            serviceId: lockedService,
            serviceCommand: lockedCommand,
            resolvedServiceCommand: resolved,
          ),
        );
      }

      // Revalidate inner args against the LOCKED resolved command (no re-resolve, no quota double-count).
      final rewrittenInner = newArgs['args'] == null
          ? <String, dynamic>{}
          : Map<String, dynamic>.from(newArgs['args'] as Map);
      final revalidationError = resolved.validateArgs?.call(rewrittenInner);
      if (revalidationError != null) {
        return _HookRewriteOutcome.blocked(
          SyscallPolicyEvaluation.failure(
            error: redactError(revalidationError),
            errorDecision: AuditDecision.invalidArgs,
            definition: definition,
            normalizedArgs: currentOuterArgs,
            hookInterventions: List<HookInterventionRecord>.unmodifiable(
              interventions,
            ),
            serviceId: lockedService,
            serviceCommand: lockedCommand,
            resolvedServiceCommand: resolved,
          ),
        );
      }

      final nextInnerArgs = resolved.normalizeArgs != null
          ? Map<String, dynamic>.from(resolved.normalizeArgs!(rewrittenInner))
          : rewrittenInner;
      final nextOuterArgs = <String, dynamic>{
        'service': lockedService,
        'command': lockedCommand,
        'args': Map<String, dynamic>.unmodifiable(nextInnerArgs),
      };

      final stillHasCapability = pcb.cspace.hasScopedRightForContext(
        context.capHandle,
        resolved.requiredRight,
        requiredScope: requiredScope,
      );
      if (!stillHasCapability) {
        return _HookRewriteOutcome.blocked(
          SyscallPolicyEvaluation.failure(
            error: SyscallError(
              code: SyscallErrorCode.eperm,
              reason: 'CAPABILITY_DENIED',
              message:
                  'Capability "${context.capHandle.id}" lacks right "${resolved.requiredRight.name}" '
                  'in scope "$requiredScope" for sys_service_call ($lockedService.$lockedCommand).',
              recoverable: false,
              details: <String, dynamic>{
                'syscall': kSysServiceCallName,
                'service': lockedService,
                'command': lockedCommand,
                'requiredRight': resolved.requiredRight.name,
                'requiredScope': requiredScope,
              },
            ),
            errorDecision: AuditDecision.deniedByPolicy,
            definition: definition,
            normalizedArgs: nextOuterArgs,
            hookInterventions: List<HookInterventionRecord>.unmodifiable(
              interventions,
            ),
            serviceId: lockedService,
            serviceCommand: lockedCommand,
            resolvedServiceCommand: resolved,
          ),
        );
      }

      if (resolved.checkPreconditions != null) {
        final preError = await resolved.checkPreconditions!(
          pcb,
          Map<String, dynamic>.unmodifiable(nextInnerArgs),
        );
        if (preError != null) {
          return _HookRewriteOutcome.blocked(
            SyscallPolicyEvaluation.failure(
              error: redactError(preError),
              errorDecision: decisionForPreconditionError(preError.code),
              definition: definition,
              normalizedArgs: nextOuterArgs,
              hookInterventions: List<HookInterventionRecord>.unmodifiable(
                interventions,
              ),
              serviceId: lockedService,
              serviceCommand: lockedCommand,
              resolvedServiceCommand: resolved,
            ),
          );
        }
      }

      interventions.add(
        HookInterventionRecord(
          hookName: hookName,
          serviceId: hookServiceId,
          hookPoint: 'beforeSyscall',
          action: 'modify_args',
        ),
      );
      final nextHookContext = buildHookContext(
        pcb: pcb,
        context: context,
        syscallName: kSysServiceCallName,
        args: nextOuterArgs,
        isApprovalPrecheck: isApprovalPrecheck,
        serviceId: lockedService,
        serviceCommand: lockedCommand,
      );
      return _HookRewriteOutcome.proceed(
        args: nextOuterArgs,
        innerArgs: nextInnerArgs,
        hookContext: nextHookContext,
      );
    }

    return _HookRewriteOutcome.proceed(
      args: currentOuterArgs,
      innerArgs: currentInnerArgs,
      hookContext: currentHookContext,
    );
  }

  SyscallPolicyEvaluation _buildFailClosedHookErrorEvaluation({
    required String hookName,
    required String? hookServiceId,
    required String hookPoint,
    required Object error,
    required StackTrace stackTrace,
    required SyscallDefinition definition,
    required Map<String, dynamic> normalizedArgs,
    required List<HookInterventionRecord> interventions,
    String? serviceId,
    String? serviceCommand,
    ResolvedServiceCommand? resolvedServiceCommand,
  }) {
    final redactedDetail = formatRedactedHookException(error);
    interventions.add(
      HookInterventionRecord(
        hookName: hookName,
        serviceId: hookServiceId,
        hookPoint: hookPoint,
        action: 'error_fail_closed',
        reason: redactedDetail,
      ),
    );
    _notifyHookError(
      hookName: hookName,
      serviceId: hookServiceId,
      hookPoint: hookPoint,
      failClosed: true,
      error: error,
      stackTrace: stackTrace,
    );
    return SyscallPolicyEvaluation.failure(
      error: redactError(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'HOOK_ERROR',
          message:
              'Hook "$hookName" failed with an unhandled exception at $hookPoint: $error',
          recoverable: false,
          details: <String, dynamic>{
            'hookName': hookName,
            'serviceId': ?hookServiceId,
            'hookPoint': hookPoint,
            'errorType': error.runtimeType.toString(),
          },
        ),
      ),
      errorDecision: AuditDecision.hookBlocked,
      definition: definition,
      normalizedArgs: normalizedArgs,
      eligibleForStage6OnEarlyFailure: false,
      hookInterventions: List<HookInterventionRecord>.unmodifiable(
        interventions,
      ),
      serviceId: serviceId,
      serviceCommand: serviceCommand,
      resolvedServiceCommand: resolvedServiceCommand,
    );
  }

  void _notifyHookError({
    required String hookName,
    required String? serviceId,
    required String hookPoint,
    required bool failClosed,
    required Object error,
    required StackTrace stackTrace,
  }) {
    final callback = onHookError;
    if (callback == null) return;
    try {
      callback(
        hookName: hookName,
        serviceId: serviceId,
        hookPoint: hookPoint,
        failClosed: failClosed,
        error: error,
        stackTrace: stackTrace,
      );
    } catch (_) {
      // Never let hook error observers break kernel execution ([D-2903]).
    }
  }

  /// Formats and redacts a hook exception summary, deterministically capped to [maxHookExceptionReasonChars] ([D-2903]).
  String formatRedactedHookException(Object error) {
    final redacted = redactor.redactString('${error.runtimeType}: $error');
    if (redacted.length <= maxHookExceptionReasonChars) {
      return redacted;
    }
    final keep = maxHookExceptionReasonChars - _truncationSuffix.length;
    return '${redacted.substring(0, keep)}$_truncationSuffix';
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
