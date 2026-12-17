import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';

/// Evaluation context for declarative [SyscallAccessGuard] checks shared across
/// `validateArgs` (`pcb == null`) and `handler` (`pcb != null`) ([D-1916]).
class SyscallAccessContext {
  const SyscallAccessContext({
    required this.executionRoots,
    required this.runPhase,
    required this.isConsultSession,
    required this.isGroupChatSession,
    this.pcb,
  });

  final ExecutionRoots executionRoots;
  final SessionRunPhase runPhase;
  final bool isConsultSession;
  final bool isGroupChatSession;
  final ProcessControlBlock? pcb;
}

/// Predicate returning a [SyscallError] when access is denied, or `null` when allowed.
typedef SyscallAccessCheck = SyscallError? Function(
  SyscallAccessContext context,
);

/// Composable declarative access guard wrapping [SyscallDefinition.validateArgs]
/// and [SyscallDefinition.handler] with consistent Fail-Closed `EPERM` checks ([D-1916]).
final class SyscallAccessGuard {
  const SyscallAccessGuard(this._checks);

  final List<SyscallAccessCheck> _checks;

  /// No-op guard permitting all invocations.
  static const SyscallAccessGuard none =
      SyscallAccessGuard(<SyscallAccessCheck>[]);

  /// Denies invocations from Ring 3 child processes (`EPERM: RING3_SYSCALL_DENIED`).
  factory SyscallAccessGuard.denyRing3({String? message}) {
    final effectiveMessage =
        message ?? 'Ring 3 child workers cannot invoke this syscall.';
    return SyscallAccessGuard(<SyscallAccessCheck>[
      (ctx) {
        if (ctx.pcb != null && ctx.pcb!.ring == ProtectionRing.ring3) {
          return SyscallError(
            code: SyscallErrorCode.eperm,
            reason: 'RING3_SYSCALL_DENIED',
            message: effectiveMessage,
            recoverable: false,
          );
        }
        return null;
      },
    ]);
  }

  /// Denies invocations inside read-only persona consultation sessions
  /// (`EPERM: CONSULT_MUTATION_DENIED` by default, customizable via [reason]).
  factory SyscallAccessGuard.denyConsultSession({
    String reason = 'CONSULT_MUTATION_DENIED',
    String? message,
  }) {
    final effectiveMessage = message ??
        'This syscall is forbidden inside a read-only consultation session.';
    return SyscallAccessGuard(<SyscallAccessCheck>[
      (ctx) {
        if (ctx.isConsultSession) {
          return SyscallError(
            code: SyscallErrorCode.eperm,
            reason: reason,
            message: effectiveMessage,
            recoverable: false,
          );
        }
        return null;
      },
    ]);
  }

  /// Denies invocations inside group-chat discussion sessions (`EPERM: GROUP_CHAT_SYSCALL_DENIED`).
  factory SyscallAccessGuard.denyGroupChat({String? message}) {
    final effectiveMessage = message ??
        'This syscall is forbidden inside a group-chat discussion session.';
    return SyscallAccessGuard(<SyscallAccessCheck>[
      (ctx) {
        if (ctx.isGroupChatSession) {
          return SyscallError(
            code: SyscallErrorCode.eperm,
            reason: 'GROUP_CHAT_SYSCALL_DENIED',
            message: effectiveMessage,
            recoverable: false,
          );
        }
        return null;
      },
    ]);
  }

  /// Requires Mode B/C (`executionRoots.isBotMode && agentHomeDir != null`) (`EPERM: BOT_MODE_REQUIRED`).
  factory SyscallAccessGuard.requireBotMode({String? message}) {
    final effectiveMessage =
        message ?? 'This syscall requires Bot Mode (--bot-home).';
    return SyscallAccessGuard(<SyscallAccessCheck>[
      (ctx) {
        if (!ctx.executionRoots.isBotMode ||
            ctx.executionRoots.agentHomeDir == null) {
          return SyscallError(
            code: SyscallErrorCode.eperm,
            reason: 'BOT_MODE_REQUIRED',
            message: effectiveMessage,
            recoverable: false,
          );
        }
        return null;
      },
    ]);
  }

  /// Requires `runPhase == SessionRunPhase.task` (`EPERM: PHASE_SYSCALL_DENIED`).
  factory SyscallAccessGuard.requireTaskPhase({
    String? message,
    String Function(SessionRunPhase phase)? messageBuilder,
  }) {
    return SyscallAccessGuard(<SyscallAccessCheck>[
      (ctx) {
        if (ctx.runPhase != SessionRunPhase.task) {
          final effectiveMessage = messageBuilder?.call(ctx.runPhase) ??
              message ??
              'This syscall is only permitted during Task Phase (current: ${ctx.runPhase.wireValue}).';
          return SyscallError(
            code: SyscallErrorCode.eperm,
            reason: 'PHASE_SYSCALL_DENIED',
            message: effectiveMessage,
            recoverable: false,
          );
        }
        return null;
      },
    ]);
  }

  /// Composes multiple [guards] in declarative evaluation order.
  static SyscallAccessGuard compose(List<SyscallAccessGuard> guards) {
    final merged = <SyscallAccessCheck>[];
    for (final guard in guards) {
      merged.addAll(guard._checks);
    }
    return SyscallAccessGuard(List<SyscallAccessCheck>.unmodifiable(merged));
  }

  /// Evaluates all checks in order and returns the first [SyscallError], or `null` if allowed.
  SyscallError? evaluate(SyscallAccessContext context) {
    for (final check in _checks) {
      final err = check(context);
      if (err != null) {
        return err;
      }
    }
    return null;
  }

  /// Wraps [definition] so both `validateArgs` (before approval gate) and `handler`
  /// evaluate this guard via [contextBuilder] prior to delegating to the inner implementation.
  SyscallDefinition wrap(
    SyscallDefinition definition,
    SyscallAccessContext Function({ProcessControlBlock? pcb}) contextBuilder,
  ) {
    if (_checks.isEmpty) {
      return definition;
    }
    final innerValidate = definition.validateArgs;
    final innerHandler = definition.handler;
    return SyscallDefinition(
      name: definition.name,
      requiredRight: definition.requiredRight,
      requiredScope: definition.requiredScope,
      kind: definition.kind,
      applyIoCap: definition.applyIoCap,
      cappedTextFields: definition.cappedTextFields,
      validateArgs: (args) {
        final accessErr = evaluate(contextBuilder());
        if (accessErr != null) {
          return accessErr;
        }
        return innerValidate?.call(args);
      },
      normalizeArgs: definition.normalizeArgs,
      checkPreconditions: definition.checkPreconditions,
      evaluatePolicy: definition.evaluatePolicy,
      approvalPreviewBuilder: definition.approvalPreviewBuilder,
      approvalSignatureBuilder: definition.approvalSignatureBuilder,
      resultSummaryBuilder: definition.resultSummaryBuilder,
      handler: (exec) async {
        final accessErr = evaluate(contextBuilder(pcb: exec.pcb));
        if (accessErr != null) {
          return SyscallResult<Map<String, dynamic>>.failure(accessErr);
        }
        return innerHandler(exec);
      },
    );
  }
}
