import 'dart:convert';

import 'approval_gate.dart';
import 'approval_ticket_syscalls.dart';
import 'audit_logger.dart';
import 'capability.dart';
import 'io_payload_capper.dart';
import 'pcb.dart';
import 'service_ipc_contracts.dart';
import 'syscall_contracts.dart';
import 'syscall_error.dart';
import 'syscall_hook.dart';
import 'syscall_policy_pipeline.dart';

export 'syscall_contracts.dart';
export 'syscall_policy_pipeline.dart'
    show SyscallPolicyEvaluation, SyscallPolicyPipeline;

/// Single mediation gate enforcing Stages 1 through 8 for every syscall ([D-002], [D-704], [D-1310], [D-1315], [D-1905]).
class SyscallGate {
  SyscallGate({
    required this.processTable,
    required this.approvalGate,
    required this.ioCapper,
    required this.auditLogger,
    SecretRedactor? redactor,
    List<SyscallHook> hooks = const <SyscallHook>[],
    List<TxHook> txHooks = const <TxHook>[],
    this.jjAuditInfoProvider,
    this.onAuditError,
    this.onHookError,
    this.serviceCommandResolver,
    this.approvalTargetNormalizer,
    bool enableRequestApprovalSyscall = true,
  }) : redactor = redactor ?? auditLogger.redactor,
       _hooks = List<SyscallHook>.from(hooks),
       _txHooks = List<TxHook>.from(txHooks) {
    _pipeline = SyscallPolicyPipeline(
      processTable: processTable,
      approvalGate: approvalGate,
      redactor: this.redactor,
      definitions: _definitions,
      hooks: _hooks,
      txHooks: _txHooks,
      serviceCommandResolver: serviceCommandResolver,
      onHookError: onHookError,
    );
    if (enableRequestApprovalSyscall) {
      _registerBuiltinRequestApprovalSyscall();
    }
  }

  static const String requestApprovalSyscallName = 'sys_request_approval';
  static const int maxEnrichedHintChars = 2048;
  static const int maxEnrichedDetailsKeys = 16;
  static const int maxEnrichedDetailValueChars = 1024;
  static const String _truncationSuffix = '...[truncated]';

  final KernelProcessTable processTable;
  final ApprovalGate approvalGate;
  final IoPayloadCapper ioCapper;
  final AuditLogger auditLogger;
  final SecretRedactor redactor;
  final JjAuditInfoProvider? jjAuditInfoProvider;
  final void Function(Object error, StackTrace stackTrace)? onAuditError;
  final HookErrorCallback? onHookError;
  final ServiceCommandResolver? serviceCommandResolver;
  final ApprovalTargetNormalizer? approvalTargetNormalizer;

  final List<SyscallHook> _hooks;
  final List<TxHook> _txHooks;
  final Map<String, SyscallDefinition> _definitions =
      <String, SyscallDefinition>{};
  late final SyscallPolicyPipeline _pipeline;

  SyscallDefinition? _builtinRequestApprovalDefinition;
  int _seqCounter = 0;

  /// Current monotonically increasing syscall sequence counter ([D-817]).
  int get seqCounter => _seqCounter;

  /// Restores the syscall sequence counter after persistent Suspend / Resume ([D-817]).
  void restoreSeqCounter(int value) {
    if (value < 0) {
      throw ArgumentError.value(
        value,
        'value',
        'SyscallGate.seqCounter must be non-negative.',
      );
    }
    _seqCounter = value;
  }

  void _registerBuiltinRequestApprovalSyscall() {
    final def = SyscallDefinition(
      name: requestApprovalSyscallName,
      requiredRight: CapRight.requestApproval,
      kind: 'other',
      applyIoCap: false,
      validateArgs: ApprovalTicketSyscallHandler.validateArgs,
      normalizeArgs: (args) => ApprovalTicketSyscallHandler.normalizeArgs(
        args,
        redactor: redactor,
      ),
      handler: (_) async => const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'INTERNAL_UNREACHABLE',
          message: 'sys_request_approval is handled directly by SyscallGate.',
          recoverable: false,
        ),
      ),
    );
    _builtinRequestApprovalDefinition = def;
    _definitions[requestApprovalSyscallName] = def;
  }

  /// Registers or replaces a syscall definition.
  void registerSyscall(SyscallDefinition definition) {
    _definitions[definition.name] = definition;
  }

  /// Registers a Stage 3/6 hook (executed in FIFO registration order).
  void addHook(SyscallHook hook) {
    _hooks.add(hook);
  }

  /// Registers a Stage 3.5 `sys_tx_squash` transaction hook (executed in FIFO registration order) ([D-202], [D-220]).
  void addTxHook(TxHook hook) {
    _txHooks.add(hook);
  }

  /// Executes a syscall strictly through Stages 1 to 8 ([D-002], [D-1905]).
  Future<SyscallResult<Map<String, dynamic>>> invoke(
    SyscallContext context,
    SyscallRequest request,
  ) async {
    final seq = ++_seqCounter;
    final stopwatch = Stopwatch()..start();

    final pcb = processTable.getProcess(context.pid);
    SyscallDefinition? definition;
    String? serviceId;
    String? serviceCommand;
    ResolvedServiceCommand? resolvedServiceCommand;
    var currentArgs = Map<String, dynamic>.from(request.args);
    var approvalRequired = false;
    var decision = AuditDecision.deniedByPolicy;
    var truncated = false;
    final hookInterventions = <HookInterventionRecord>[];
    var result = const SyscallResult<Map<String, dynamic>>.failure(
      SyscallError(
        code: SyscallErrorCode.eio,
        reason: 'INTERNAL_UNINITIALIZED',
        message: 'Syscall terminated unexpectedly before producing a result.',
      ),
    );

    try {
      if (pcb == null) {
        decision = AuditDecision.deniedByPolicy;
        result = SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.eperm,
            reason: 'UNKNOWN_PROCESS',
            message:
                'Process ${context.pid} is not registered in KernelProcessTable.',
          ),
        );
        return result;
      }

      // Stage 0.5: Cooperative suspend gate (SIGSTOP); sys_exit is excluded to prevent exit deadlock ([D-312], [D-1905]).
      final preSuspendError = await _pipeline.awaitCooperativeSuspendBarrier(
        pcb: pcb,
        syscallName: request.name,
        cancelToken: context.cancelToken,
      );
      if (preSuspendError != null) {
        decision = AuditDecision.deniedByPolicy;
        result = SyscallResult<Map<String, dynamic>>.failure(preSuspendError);
        return result;
      }

      // Stages 1 through 4 (pre-approval): shared validation, quota, capability,
      // preconditions, hooks (with post-rewrite Stage 1/2 revalidation), and ring policy evaluation ([D-002], [D-704], [D-1310]).
      final precheck = await _pipeline.evaluateStages1To4(
        pcb: pcb,
        context: context,
        syscallName: request.name,
        rawArgs: currentArgs,
        isApprovalPrecheck: false,
        checkQuotaAndRecord: true,
      );
      definition = precheck.definition;
      serviceId = precheck.serviceId;
      serviceCommand = precheck.serviceCommand;
      resolvedServiceCommand = precheck.resolvedServiceCommand;
      hookInterventions.addAll(precheck.hookInterventions);
      if (precheck.normalizedArgs != null) {
        currentArgs = precheck.normalizedArgs!;
      }
      if (!precheck.ok) {
        decision = precheck.errorDecision ?? AuditDecision.deniedByPolicy;
        result = SyscallResult<Map<String, dynamic>>.failure(precheck.error!);
        if (precheck.eligibleForStage6OnEarlyFailure &&
            precheck.hookContext != null) {
          result = await _runStage6AfterHooks(
            hookContext: precheck.hookContext!,
            initialResult: result,
            interventions: hookInterventions,
          );
        }
        return result;
      }

      final activeDefinition = precheck.definition!;
      final hookContext = precheck.hookContext!;

      // Dedicated built-in handling for explicit `sys_request_approval` ([D-704], [D-1310]).
      if (request.name == requestApprovalSyscallName &&
          identical(activeDefinition, _builtinRequestApprovalDefinition)) {
        final approvalOutcome = await ApprovalTicketSyscallHandler.execute(
          seq: seq,
          sessionId: context.sessionId,
          pcb: pcb,
          normalizedRequestArgs: currentArgs,
          approvalGate: approvalGate,
          cancelToken: context.cancelToken,
          buildArgsSummary: _pipeline.buildArgsSummary,
          targetNormalizer: approvalTargetNormalizer,
          awaitApproval: (approvalReq) => _pipeline.awaitApprovalWithLifecycle(
            pcb: pcb,
            request: approvalReq,
            cancelToken: context.cancelToken,
          ),
          precheckTarget: ({
            required String targetSyscall,
            required Map<String, dynamic> rawTargetArgs,
          }) async {
            final targetPrecheck = await _pipeline.evaluateStages1To4(
              pcb: pcb,
              context: context,
              syscallName: targetSyscall,
              rawArgs: rawTargetArgs,
              isApprovalPrecheck: true,
              checkQuotaAndRecord: false,
            );
            if (!targetPrecheck.ok) {
              return ApprovalTargetPrecheck.failure(
                error: targetPrecheck.error!,
                errorDecision:
                    targetPrecheck.errorDecision ?? AuditDecision.deniedByPolicy,
              );
            }
            final targetDef = targetPrecheck.definition!;
            final normalizedTargetArgs = targetPrecheck.normalizedArgs!;
            final targetResolved = targetPrecheck.resolvedServiceCommand;
            if (targetResolved != null) {
              final targetInnerArgs =
                  SyscallPolicyPipeline.extractServiceInnerArgs(
                    normalizedTargetArgs,
                  );
              return ApprovalTargetPrecheck.success(
                targetKind: targetResolved.kind,
                normalizedArgs: normalizedTargetArgs,
                hookContext: targetPrecheck.hookContext!,
                ringDecision: targetPrecheck.ringDecision!,
                approvalSignature:
                    SyscallPolicyPipeline.buildScopedServiceApprovalSignature(
                      serviceId: targetPrecheck.serviceId!,
                      command: targetPrecheck.serviceCommand!,
                      innerArgs: targetInnerArgs,
                      signatureBuilder: targetResolved.approvalSignatureBuilder,
                    ),
                approvalPreviewBuilder: targetResolved.approvalPreviewBuilder,
                defaultTitle:
                    'sys_service_call (${targetPrecheck.serviceId}.${targetPrecheck.serviceCommand})',
              );
            }
            return ApprovalTargetPrecheck.success(
              targetKind: targetDef.kind,
              normalizedArgs: normalizedTargetArgs,
              hookContext: targetPrecheck.hookContext!,
              ringDecision: targetPrecheck.ringDecision!,
              approvalSignature: targetDef.approvalSignatureBuilder?.call(
                normalizedTargetArgs,
              ),
              approvalPreviewBuilder: targetDef.approvalPreviewBuilder,
            );
          },
        );
        approvalRequired = approvalOutcome.approvalRequired;
        decision = approvalOutcome.decision;
        result = approvalOutcome.result;
        if (!result.ok) {
          return result;
        }
      } else {
        // Stage 4 (post-policy): Capability-based approval gate & one-time grant consumption ([D-202], [D-704]).
        final ringDecision = precheck.ringDecision!;

        if (ringDecision == RingDecision.deny) {
          decision = AuditDecision.deniedByPolicy;
          result = SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: SyscallErrorCode.eperm,
              reason: 'DENIED_BY_POLICY',
              message: 'Syscall "${request.name}" is denied by ring policy.',
              recoverable: false,
            ),
          );
          return result;
        }

        if (ringDecision == RingDecision.askUser) {
          final canRequestApproval = pcb.cspace.hasRightForContext(
            context.capHandle,
            CapRight.requestApproval,
          );
          if (!canRequestApproval) {
            decision = AuditDecision.deniedByPolicy;
            result = SyscallResult<Map<String, dynamic>>.failure(
              SyscallError(
                code: SyscallErrorCode.eperm,
                reason: 'TTY_MONOPOLY_DENIED',
                message:
                    'Process "${pcb.name}" (pid=${pcb.pid}, ${pcb.ring.name}) cannot request user approval for "${request.name}" (TTY monopoly).',
                recoverable: false,
              ),
            );
            return result;
          }

          approvalRequired = true;
          if (context.cancelToken?.isCancelled ?? false) {
            decision = AuditDecision.deniedByUser;
            result = const SyscallResult<Map<String, dynamic>>.failure(
              SyscallError(
                code: SyscallErrorCode.ecancelled,
                reason: 'CANCELLED',
                message: 'Syscall cancelled before approval.',
                recoverable: true,
              ),
            );
            return result;
          }

          final consumedGrant = approvalGate.consumeGrant(
            pid: pcb.pid,
            syscallName: request.name,
            normalizedArgs: currentArgs,
          );

          if (consumedGrant != null) {
            decision = AuditDecision.approvedByUser;
          } else {
            ApprovalPreview? preview;
            final previewBuilder =
                resolvedServiceCommand?.approvalPreviewBuilder ??
                activeDefinition.approvalPreviewBuilder;
            if (previewBuilder != null) {
              preview = await previewBuilder(hookContext);
            }

            final effectiveSignature = resolvedServiceCommand != null
                ? SyscallPolicyPipeline.buildScopedServiceApprovalSignature(
                    serviceId: serviceId!,
                    command: serviceCommand!,
                    innerArgs: SyscallPolicyPipeline.extractServiceInnerArgs(
                      currentArgs,
                    ),
                    signatureBuilder:
                        resolvedServiceCommand.approvalSignatureBuilder,
                  )
                : activeDefinition.approvalSignatureBuilder?.call(currentArgs);

            final approvalReq = ApprovalRequest(
              requestId: 'apr_${context.sessionId}_$seq',
              sessionId: context.sessionId,
              pid: pcb.pid,
              syscallName: request.name,
              title:
                  preview?.title ??
                  (resolvedServiceCommand != null
                      ? 'sys_service_call ($serviceId.$serviceCommand)'
                      : 'Approve ${request.name}'),
              kind:
                  preview?.kind ??
                  resolvedServiceCommand?.kind ??
                  activeDefinition.kind,
              argsSummary: _pipeline.buildArgsSummary(currentArgs),
              content: preview?.content ?? const <Map<String, dynamic>>[],
              approvalSignature: effectiveSignature,
              processName: pcb.name,
              profile: pcb.profile?.wireValue,
              ring: pcb.ring,
              requestedVia: 'stage4_gate',
              metadata: preview?.metadata,
            );

            final approvalDecision = await _pipeline.awaitApprovalWithLifecycle(
              pcb: pcb,
              request: approvalReq,
              cancelToken: context.cancelToken,
            );

            if (approvalDecision.cancelled) {
              decision = AuditDecision.deniedByUser;
              result = const SyscallResult<Map<String, dynamic>>.failure(
                SyscallError(
                  code: SyscallErrorCode.ecancelled,
                  reason: 'CANCELLED',
                  message: 'Approval request was cancelled.',
                  recoverable: true,
                ),
              );
              return result;
            }

            if (!approvalDecision.isAllowed) {
              decision = AuditDecision.deniedByUser;
              result = const SyscallResult<Map<String, dynamic>>.failure(
                SyscallError(
                  code: SyscallErrorCode.eacces,
                  reason: 'DENIED_BY_USER',
                  message: 'User denied this operation.',
                  recoverable: true,
                  hint:
                      'User denied this operation. Discuss an alternative plan with the user or call sys_tx_rollback to discard working changes.',
                ),
              );
              return result;
            }

            decision = AuditDecision.approvedByUser;
          }
        } else {
          decision = AuditDecision.allowed;
        }

        // Stage 4.5: Re-check cooperative suspend gate after approval wait before Stage 5 side effects ([D-704], [D-1905]).
        if (approvalRequired) {
          final postApprovalSuspendError =
              await _pipeline.awaitCooperativeSuspendBarrier(
                pcb: pcb,
                syscallName: request.name,
                cancelToken: context.cancelToken,
              );
          if (postApprovalSuspendError != null) {
            result = SyscallResult<Map<String, dynamic>>.failure(
              postApprovalSuspendError,
            );
            return result;
          }
        }

        // Stage 5: Driver execution.
        if (context.cancelToken?.isCancelled ?? false) {
          result = const SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: SyscallErrorCode.ecancelled,
              reason: 'CANCELLED',
              message: 'Syscall cancelled prior to driver execution.',
              recoverable: true,
            ),
          );
          return result;
        }

        final prevState = pcb.state;
        pcb.state = ProcessState.waitingSyscall;
        try {
          final execArgs = resolvedServiceCommand != null
              ? Map<String, dynamic>.unmodifiable(
                  SyscallPolicyPipeline.extractServiceInnerArgs(currentArgs),
                )
              : Map<String, dynamic>.unmodifiable(currentArgs);
          final execCtx = SyscallExecutionContext(
            syscallSeq: seq,
            context: context,
            pcb: pcb,
            syscallName: request.name,
            args: execArgs,
          );
          final activeHandler =
              resolvedServiceCommand?.handler ?? activeDefinition.handler;
          result = await activeHandler(execCtx);
        } catch (e) {
          result = SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: SyscallErrorCode.eio,
              reason: 'UNHANDLED_DRIVER_ERROR',
              message: redactor.redactString(e.toString()),
              recoverable: false,
            ),
          );
        } finally {
          // Restore only our temporary wait state. sys_exit or a concurrent
          // signal may have terminated or stopped the process while awaiting.
          if (pcb.state == ProcessState.waitingSyscall) {
            pcb.state = prevState == ProcessState.ready
                ? ProcessState.running
                : prevState;
          }
        }

        if (!result.ok && result.error != null) {
          result = SyscallResult<Map<String, dynamic>>.failure(
            _pipeline.redactError(result.error!),
          );
        }
      }

      // Stage 6: afterSyscall hook chain (FIFO transform + observation; never falsifies failure into success) ([D-202], [D-220], [D-1315], [D-2901], [D-2903]).
      result = await _runStage6AfterHooks(
        hookContext: hookContext,
        initialResult: result,
        interventions: hookInterventions,
      );

      // Stage 7: I/O payload output capper (always applied AFTER Stage 6 transformAfterSyscall).
      final shouldApplyIoCap =
          resolvedServiceCommand?.applyIoCap ?? activeDefinition.applyIoCap;
      final effectiveCappedTextFields =
          resolvedServiceCommand?.cappedTextFields ??
          activeDefinition.cappedTextFields;
      if (result.ok && shouldApplyIoCap && result.value != null) {
        final capped = await ioCapper.capStructuredPayload(
          payload: result.value!,
          textFields: effectiveCappedTextFields,
          sessionId: context.sessionId,
          syscallSeq: seq,
          syscallName: request.name,
        );
        truncated = capped.truncated;
        result = SyscallResult<Map<String, dynamic>>.success(capped.payload);
      }

      // Stage 8 pre-return guard: SecretRedactor enforced on successful payload as well ([D-220]).
      if (result.ok && result.value != null) {
        final redactedPayload =
            redactor.redactJson(result.value!) as Map<String, dynamic>;
        result = SyscallResult<Map<String, dynamic>>.success(redactedPayload);
      }

      return result;
    } catch (e) {
      result = SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'KERNEL_GATE_ERROR',
          message: redactor.redactString(e.toString()),
          recoverable: false,
        ),
      );
      return result;
    } finally {
      // Stage 8: Mandatory audit logging on every exit path.
      stopwatch.stop();
      JjAuditInfo? jjInfo;
      if (jjAuditInfoProvider != null) {
        try {
          jjInfo = await jjAuditInfoProvider!(pcb: pcb);
        } catch (_) {
          jjInfo = null;
        }
      }
      final jjChangeId = jjInfo?.jjChangeId ?? pcb?.jjContext.workingChangeId;
      final jjOpId = jjInfo?.jjOpId ?? pcb?.jjContext.currentOpId;
      final rawSummary = resolvedServiceCommand?.resultSummaryBuilder != null
          ? resolvedServiceCommand!.resultSummaryBuilder!(
              SyscallPolicyPipeline.extractServiceInnerArgs(currentArgs),
              result,
            )
          : definition?.resultSummaryBuilder?.call(currentArgs, result);

      try {
        await auditLogger.logSyscall(
          SyscallAuditRecord(
            seq: seq,
            timestamp: DateTime.now().toUtc(),
            sessionId: context.sessionId,
            pid: context.pid,
            parentPid: pcb?.parentPid,
            processName: pcb?.name,
            ring: pcb?.ring ?? ProtectionRing.ring2,
            syscallName: request.name,
            argsSummary: _pipeline.buildArgsSummary(currentArgs),
            approvalRequired: approvalRequired,
            decision: decision,
            ok: result.ok,
            errorCode: result.error?.code.codeName,
            errorReason: result.error?.reason,
            truncated: truncated,
            durationMs: stopwatch.elapsedMilliseconds,
            serviceId: serviceId,
            serviceCommand: serviceCommand,
            invokedViaAlias: request.invokedViaAlias,
            jjChangeId: jjChangeId,
            jjOpId: jjOpId,
            resultSummary: rawSummary == null
                ? null
                : redactor.redactJson(rawSummary) as Map<String, dynamic>,
            hookInterventions: hookInterventions.isEmpty
                ? null
                : List<HookInterventionRecord>.unmodifiable(hookInterventions),
          ),
        );
      } catch (e, st) {
        final callback = onAuditError;
        if (callback != null) {
          try {
            callback(e, st);
          } catch (_) {
            // Never let audit error observers break syscall return ([D-1203]).
          }
        }
      }
    }
  }

  Future<SyscallResult<Map<String, dynamic>>> _runStage6AfterHooks({
    required SyscallHookContext hookContext,
    required SyscallResult<Map<String, dynamic>> initialResult,
    required List<HookInterventionRecord> interventions,
  }) async {
    var result = initialResult;
    for (final hook in _hooks) {
      final hookServiceId = resolveHookServiceId(hook);
      try {
        final transformed = await hook.transformAfterSyscall(
          hookContext,
          result,
        );
        // TCB invariant: HookAfterReplace is only applied when Stage 5 succeeded.
        if (transformed is HookAfterReplace && result.ok) {
          result = SyscallResult<Map<String, dynamic>>.success(
            Map<String, dynamic>.from(transformed.payload),
          );
          interventions.add(
            HookInterventionRecord(
              hookName: hook.name,
              serviceId: hookServiceId,
              hookPoint: 'transformAfterSyscall',
              action: 'replace_output',
            ),
          );
        } else if (transformed is HookAfterEnrichError &&
            !result.ok &&
            result.error != null) {
          final enriched = _applyHookAfterEnrichError(
            currentError: result.error!,
            enrichment: transformed,
          );
          if (enriched != null) {
            result = SyscallResult<Map<String, dynamic>>.failure(enriched);
            interventions.add(
              HookInterventionRecord(
                hookName: hook.name,
                serviceId: hookServiceId,
                hookPoint: 'transformAfterSyscall',
                action: 'enrich_error',
              ),
            );
          }
        }
      } on Object catch (e, st) {
        interventions.add(
          HookInterventionRecord(
            hookName: hook.name,
            serviceId: hookServiceId,
            hookPoint: 'transformAfterSyscall',
            action: 'error_fail_open',
            reason: _pipeline.formatRedactedHookException(e),
          ),
        );
        _notifyHookError(
          hookName: hook.name,
          serviceId: hookServiceId,
          hookPoint: 'transformAfterSyscall',
          failClosed: false,
          error: e,
          stackTrace: st,
        );
      }
      try {
        await hook.afterSyscall(hookContext, result);
      } on Object catch (e, st) {
        interventions.add(
          HookInterventionRecord(
            hookName: hook.name,
            serviceId: hookServiceId,
            hookPoint: 'afterSyscall',
            action: 'error_fail_open',
            reason: _pipeline.formatRedactedHookException(e),
          ),
        );
        _notifyHookError(
          hookName: hook.name,
          serviceId: hookServiceId,
          hookPoint: 'afterSyscall',
          failClosed: false,
          error: e,
          stackTrace: st,
        );
      }
    }
    return result;
  }

  SyscallError? _applyHookAfterEnrichError({
    required SyscallError currentError,
    required HookAfterEnrichError enrichment,
  }) {
    final rawHint = enrichment.hint?.trim();
    final redactedHint = (rawHint != null && rawHint.isNotEmpty)
        ? redactor.redactString(rawHint)
        : null;
    final rawDetails = enrichment.details;
    final redactedDetails = (rawDetails != null && rawDetails.isNotEmpty)
        ? redactor.redactJson(rawDetails) as Map<String, dynamic>
        : null;

    final existingHint = currentError.hint;
    var nextHint = existingHint;
    var mutated = false;

    if (redactedHint != null && redactedHint.isNotEmpty) {
      if (existingHint == null || existingHint.length < maxEnrichedHintChars) {
        final candidate = (existingHint == null || existingHint.isEmpty)
            ? redactedHint
            : '$existingHint\n$redactedHint';
        if (candidate.length > maxEnrichedHintChars) {
          final keep = maxEnrichedHintChars - _truncationSuffix.length;
          nextHint = '${candidate.substring(0, keep)}$_truncationSuffix';
        } else {
          nextHint = candidate;
        }
        if (nextHint != existingHint) {
          mutated = true;
        }
      }
    }

    final mergedDetails = currentError.details == null
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(currentError.details!);

    if (redactedDetails != null) {
      for (final entry in redactedDetails.entries) {
        if (mergedDetails.containsKey(entry.key)) {
          continue;
        }
        if (mergedDetails.length >= maxEnrichedDetailsKeys) {
          break;
        }
        final value = entry.value;
        Object? safeValue;
        if (value is String) {
          if (value.length > maxEnrichedDetailValueChars) {
            final keep = maxEnrichedDetailValueChars - _truncationSuffix.length;
            safeValue = '${value.substring(0, keep)}$_truncationSuffix';
          } else {
            safeValue = value;
          }
        } else {
          try {
            final encoded = jsonEncode(value);
            if (encoded.length > maxEnrichedDetailValueChars) {
              continue;
            }
            safeValue = value;
          } catch (_) {
            continue;
          }
        }
        mergedDetails[entry.key] = safeValue;
        mutated = true;
      }
    }

    if (!mutated) {
      return null;
    }

    return _pipeline.redactError(
      SyscallError(
        code: currentError.code,
        reason: currentError.reason,
        message: currentError.message,
        recoverable: currentError.recoverable,
        hint: nextHint,
        details: mergedDetails.isEmpty
            ? null
            : Map<String, dynamic>.unmodifiable(mergedDetails),
      ),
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
      // Never let hook error observers break syscall return ([D-2903]).
    }
  }
}
