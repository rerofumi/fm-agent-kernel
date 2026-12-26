import 'context_memory.dart';
import 'llm_driver.dart';
import 'pcb.dart';
import 'reasoning_effort.dart';
import 'service_ipc_contracts.dart';
import 'syscall_error.dart';
import 'vfs_namespace.dart';

/// Read-only context supplied to [SyscallHook] and [TxHook] callbacks ([D-017], [D-220], [D-704]).
class SyscallHookContext {
  SyscallHookContext({
    required this.pid,
    required this.ring,
    required this.sessionId,
    required this.syscallName,
    required Map<String, dynamic> args,
    required this.jjContext,
    this.namespace,
    this.isApprovalPrecheck = false,
    this.serviceId,
    this.serviceCommand,
  }) : args = Map<String, dynamic>.unmodifiable(args);

  final Pid pid;
  final ProtectionRing ring;
  final String sessionId;
  final String syscallName;
  final Map<String, dynamic> args;
  final JjTxContext jjContext;
  final VfsNamespace? namespace;
  final bool isApprovalPrecheck;

  /// Non-null only when [syscallName] is `'sys_service_call'` and target was parsed ([D-2204]).
  final String? serviceId;
  final String? serviceCommand;

  /// Normalized inner `args` map when [syscallName] is `'sys_service_call'`, else `null` ([D-2204]).
  Map<String, dynamic>? get serviceInnerArgs {
    if (syscallName != kSysServiceCallName) return null;
    final inner = args['args'];
    return inner is Map<String, dynamic> ? inner : null;
  }
}

/// Decision returned by [SyscallHook.beforeSyscall] and [TxHook.onTxSquash] ([D-017], [D-220]).
sealed class HookBeforeResult {
  const HookBeforeResult();
}

/// Permits syscall execution to proceed to the next hook or Stage 4.
class HookAllow extends HookBeforeResult {
  const HookAllow();
}

/// Replaces syscall arguments before proceeding; [SyscallGate] re-runs Stage 1/2 validation ([D-220]).
class HookModifyArgs extends HookBeforeResult {
  HookModifyArgs(Map<String, dynamic> args)
      : args = Map<String, dynamic>.unmodifiable(args);

  final Map<String, dynamic> args;
}

/// Blocks syscall execution before Stage 4 approval and Stage 5 driver invocation ([D-002], [D-017], [D-220]).
class HookBlock extends HookBeforeResult {
  const HookBlock({
    required this.reason,
    required this.message,
    this.hint,
  });

  final String reason;
  final String message;
  final String? hint;
}

/// Decision returned by Stage 6 [SyscallHook.transformAfterSyscall] ([D-220], [D-1315]).
sealed class HookAfterResult {
  const HookAfterResult();
}

/// Preserves the current syscall output payload unchanged.
class HookAfterKeep extends HookAfterResult {
  const HookAfterKeep();
}

/// Replaces a successful syscall output payload before Stage 7 [IoPayloadCapper] and Stage 8 [SecretRedactor] ([D-220]).
///
/// TCB invariant: [SyscallGate] never allows [HookAfterReplace] to turn a failed result (`!result.ok`) into success.
class HookAfterReplace extends HookAfterResult {
  HookAfterReplace(Map<String, dynamic> payload)
      : payload = Map<String, dynamic>.unmodifiable(payload);

  final Map<String, dynamic> payload;
}

/// Enriches a failed syscall result (`!result.ok`) with recovery hints and/or
/// non-destructive diagnostic details without altering TCB-protected error fields ([D-2901]).
///
/// TCB invariants enforced by [SyscallGate]:
/// - Ignored when `result.ok == true`.
/// - Never alters `result.ok`, `SyscallError.code`, `reason`, `message`, or `recoverable`.
/// - `hint` is appended FIFO (newline-joined) up to `SyscallGate.maxEnrichedHintChars`.
/// - `details` is merged non-destructively (existing keys are never overwritten) up to
///   `SyscallGate.maxEnrichedDetailsKeys` and `SyscallGate.maxEnrichedDetailValueChars`.
/// - `SecretRedactor` is unconditionally enforced after merging.
class HookAfterEnrichError extends HookAfterResult {
  HookAfterEnrichError({
    this.hint,
    Map<String, dynamic>? details,
  }) : details = details == null
           ? null
           : Map<String, dynamic>.unmodifiable(details);

  final String? hint;
  final Map<String, dynamic>? details;
}

/// Diagnostic callback notified when a [SyscallHook], [TxHook], or [LlmHook]
/// throws an uncaught exception ([D-2903], [D-2906]).
typedef HookErrorCallback = void Function({
  required String hookName,
  String? serviceId,
  required String hookPoint,
  required bool failClosed,
  required Object error,
  required StackTrace stackTrace,
});

/// Kernel syscall hook interface executed at Stage 3 and Stage 6 ([D-002], [D-017], [D-220], [D-1315]).
abstract interface class SyscallHook {
  String get name;

  /// Invoked at Stage 3 prior to Ring 2 approval gating.
  Future<HookBeforeResult> beforeSyscall(SyscallHookContext context);

  /// Stage 6 output transformation invoked prior to Stage 7 [IoPayloadCapper] and Stage 8 [SecretRedactor].
  Future<HookAfterResult> transformAfterSyscall(
    SyscallHookContext context,
    SyscallResult<Map<String, dynamic>> result,
  );

  /// Invoked at Stage 6 after Stage 5 driver execution completes (read-only observation).
  Future<void> afterSyscall(
    SyscallHookContext context,
    SyscallResult<Map<String, dynamic>> result,
  );
}

/// Convenience base class providing default allow/no-op implementations for [SyscallHook] ([D-220], [D-1315]).
abstract class BaseSyscallHook implements SyscallHook {
  @override
  Future<HookBeforeResult> beforeSyscall(SyscallHookContext context) async =>
      const HookAllow();

  @override
  Future<HookAfterResult> transformAfterSyscall(
    SyscallHookContext context,
    SyscallResult<Map<String, dynamic>> result,
  ) async =>
      const HookAfterKeep();

  @override
  Future<void> afterSyscall(
    SyscallHookContext context,
    SyscallResult<Map<String, dynamic>> result,
  ) async {}
}

/// Transaction hook invoked at Stage 3.5 for `sys_tx_squash` before Stage 4 [ApprovalGate] ([D-202], [D-220]).
abstract interface class TxHook {
  String get name;

  /// Validates a pending `sys_tx_squash` prior to user approval.
  ///
  /// Returning [HookBlock] short-circuits with `EPERM: HOOK_BLOCKED` without invoking [ApprovalHandler].
  Future<HookBeforeResult> onTxSquash(SyscallHookContext context);
}

/// Read-only context supplied to [LlmHook] callbacks around `sys_llm_chat` ([D-220], [D-1003]).
class LlmHookContext {
  const LlmHookContext({
    required this.pid,
    required this.ring,
    required this.sessionId,
    required this.turnIndex,
    required this.model,
    required this.prompt,
    this.reasoningEffort,
  });

  final Pid pid;
  final ProtectionRing ring;
  final String sessionId;
  final int turnIndex;
  final ModelIdentifier model;
  final ProjectedPrompt prompt;
  final ReasoningEffort? reasoningEffort;
}

/// Decision returned by [LlmHook.beforeLlmRequest] ([D-220]).
sealed class LlmHookBeforeResult {
  const LlmHookBeforeResult();
}

/// Permits the LLM request to proceed unchanged.
class LlmHookAllow extends LlmHookBeforeResult {
  const LlmHookAllow();
}

/// Appends an ephemeral note strictly to the tail of Segment 2 without mutating Segment 0 or Segment 1 ([D-220]).
class LlmHookAppendTailNote extends LlmHookBeforeResult {
  const LlmHookAppendTailNote(this.note);

  final String note;
}

/// Blocks the LLM request before invoking the provider driver (`EPERM: HOOK_BLOCKED`) ([D-220]).
class LlmHookBlock extends LlmHookBeforeResult {
  const LlmHookBlock({
    required this.reason,
    required this.message,
    this.hint,
  });

  final String reason;
  final String message;
  final String? hint;
}

/// Decision returned by [LlmHook.afterLlmResponse] ([D-220]).
///
/// TCB invariant: none of these variants permit modifying or reducing [LlmUsageTelemetry] quota consumption.
sealed class LlmHookAfterResult {
  const LlmHookAfterResult();
}

/// Keeps the LLM response content unchanged.
class LlmHookAfterKeep extends LlmHookAfterResult {
  const LlmHookAfterKeep();
}

/// Replaces only the assistant text `content` of the LLM response while preserving actual token usage ([D-220]).
class LlmHookAfterReplaceText extends LlmHookAfterResult {
  const LlmHookAfterReplaceText(this.content);

  final String content;
}

/// Blocks returning the LLM response (`EPERM: HOOK_BLOCKED`) while still accounting actual consumed quota ([D-220]).
class LlmHookAfterBlock extends LlmHookAfterResult {
  const LlmHookAfterBlock({
    required this.reason,
    required this.message,
    this.hint,
  });

  final String reason;
  final String message;
  final String? hint;
}

/// Pre/Post LLM inference hook executed in FIFO registration order inside `sys_llm_chat` ([D-203], [D-220]).
abstract interface class LlmHook {
  String get name;

  /// Invoked after [ContextPager] preparation and before provider dispatch.
  Future<LlmHookBeforeResult> beforeLlmRequest(LlmHookContext context);

  /// Invoked after the LLM stream finishes and before audit logging / returning to caller.
  Future<LlmHookAfterResult> afterLlmResponse(
    LlmHookContext context,
    LlmChatResponse response,
  );
}

/// Convenience base class providing default pass-through implementations for [LlmHook].
abstract class BaseLlmHook implements LlmHook {
  @override
  Future<LlmHookBeforeResult> beforeLlmRequest(LlmHookContext context) async =>
      const LlmHookAllow();

  @override
  Future<LlmHookAfterResult> afterLlmResponse(
    LlmHookContext context,
    LlmChatResponse response,
  ) async =>
      const LlmHookAfterKeep();
}

/// Wraps a [SyscallHook] with authoritative Ring 1 `serviceId` ownership attribution ([D-2904]).
final class ServiceAttributedSyscallHook implements SyscallHook {
  ServiceAttributedSyscallHook({
    required this.serviceId,
    required this.delegate,
  }) {
    if (serviceId.trim().isEmpty) {
      throw ArgumentError.value(serviceId, 'serviceId', 'Must be non-empty.');
    }
  }

  final String serviceId;
  final SyscallHook delegate;

  @override
  String get name => delegate.name;

  @override
  Future<HookBeforeResult> beforeSyscall(SyscallHookContext context) =>
      delegate.beforeSyscall(context);

  @override
  Future<HookAfterResult> transformAfterSyscall(
    SyscallHookContext context,
    SyscallResult<Map<String, dynamic>> result,
  ) =>
      delegate.transformAfterSyscall(context, result);

  @override
  Future<void> afterSyscall(
    SyscallHookContext context,
    SyscallResult<Map<String, dynamic>> result,
  ) =>
      delegate.afterSyscall(context, result);
}

/// Wraps a [TxHook] with authoritative Ring 1 `serviceId` ownership attribution ([D-2904]).
final class ServiceAttributedTxHook implements TxHook {
  ServiceAttributedTxHook({
    required this.serviceId,
    required this.delegate,
  }) {
    if (serviceId.trim().isEmpty) {
      throw ArgumentError.value(serviceId, 'serviceId', 'Must be non-empty.');
    }
  }

  final String serviceId;
  final TxHook delegate;

  @override
  String get name => delegate.name;

  @override
  Future<HookBeforeResult> onTxSquash(SyscallHookContext context) =>
      delegate.onTxSquash(context);
}

/// Wraps an [LlmHook] with authoritative Ring 1 `serviceId` ownership attribution ([D-2904]).
final class ServiceAttributedLlmHook implements LlmHook {
  ServiceAttributedLlmHook({
    required this.serviceId,
    required this.delegate,
  }) {
    if (serviceId.trim().isEmpty) {
      throw ArgumentError.value(serviceId, 'serviceId', 'Must be non-empty.');
    }
  }

  final String serviceId;
  final LlmHook delegate;

  @override
  String get name => delegate.name;

  @override
  Future<LlmHookBeforeResult> beforeLlmRequest(LlmHookContext context) =>
      delegate.beforeLlmRequest(context);

  @override
  Future<LlmHookAfterResult> afterLlmResponse(
    LlmHookContext context,
    LlmChatResponse response,
  ) =>
      delegate.afterLlmResponse(context, response);
}

/// Resolves the authoritative owning `serviceId` of a wrapped hook, or `null` if unattributed ([D-2904]).
String? resolveHookServiceId(Object hook) {
  if (hook is ServiceAttributedSyscallHook) return hook.serviceId;
  if (hook is ServiceAttributedTxHook) return hook.serviceId;
  if (hook is ServiceAttributedLlmHook) return hook.serviceId;
  return null;
}

/// Strips any nested [ServiceAttributedSyscallHook] wrappers to return the innermost hook ([D-2904]).
SyscallHook unwrapAttributedSyscallHook(SyscallHook hook) {
  var current = hook;
  while (current is ServiceAttributedSyscallHook) {
    current = current.delegate;
  }
  return current;
}

/// Strips any nested [ServiceAttributedTxHook] wrappers to return the innermost hook ([D-2904]).
TxHook unwrapAttributedTxHook(TxHook hook) {
  var current = hook;
  while (current is ServiceAttributedTxHook) {
    current = current.delegate;
  }
  return current;
}

/// Strips any nested [ServiceAttributedLlmHook] wrappers to return the innermost hook ([D-2904]).
LlmHook unwrapAttributedLlmHook(LlmHook hook) {
  var current = hook;
  while (current is ServiceAttributedLlmHook) {
    current = current.delegate;
  }
  return current;
}
