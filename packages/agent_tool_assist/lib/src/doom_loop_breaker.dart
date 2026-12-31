import 'package:agent_kernel/agent_kernel.dart';

import 'tool_assist_session_state.dart';

/// Callback emitting a Plane 3 event under the `tool_assist.*` namespace ([D-4104]).
typedef ToolAssistEventEmitter =
    void Function(String topic, Map<String, dynamic> payload);

/// Pillar 3: Two-stage Doom-Loop Breaker ([D-4104]).
///
/// - Stage 1 (soft warning): after [softWarnThreshold] consecutive identical failures
///   for `(sessionId, pid)`, [evaluateBeforeLlmRequest] returns [LlmHookAppendTailNote]
///   so Segment 0 / Segment 1 KV Prefix cache remains byte-for-byte unchanged.
/// - Stage 2 (hard pre-execution block): after [hardBlockThreshold] consecutive
///   identical failures, the next identical call is short-circuited in [evaluateBeforeSyscall]
///   with `HookBlock(reason: 'DOOM_LOOP_BLOCKED')` before Stage 4 approval or Stage 5 execution.
final class DoomLoopBreaker {
  DoomLoopBreaker({
    required this.state,
    this.softWarnThreshold = defaultSoftWarnThreshold,
    this.hardBlockThreshold = defaultHardBlockThreshold,
    this.onEvent,
  }) {
    if (softWarnThreshold < 1) {
      throw ArgumentError.value(
        softWarnThreshold,
        'softWarnThreshold',
        'Must be >= 1.',
      );
    }
    if (hardBlockThreshold < softWarnThreshold) {
      throw ArgumentError.value(
        hardBlockThreshold,
        'hardBlockThreshold',
        'Must be >= softWarnThreshold ($softWarnThreshold).',
      );
    }
  }

  static const int defaultSoftWarnThreshold = 2;
  static const int defaultHardBlockThreshold = 4;
  static const String blockReason = 'DOOM_LOOP_BLOCKED';
  static const String warnedEventTopic = 'tool_assist.doom_loop_warned';
  static const String blockedEventTopic = 'tool_assist.doom_loop_blocked';

  final ToolAssistSessionState state;
  final int softWarnThreshold;
  final int hardBlockThreshold;
  final ToolAssistEventEmitter? onEvent;

  /// Stage 3 check: blocks repeated identical failing syscalls once [hardBlockThreshold] is reached.
  HookBeforeResult evaluateBeforeSyscall(SyscallHookContext context) {
    if (context.isApprovalPrecheck) {
      return const HookAllow();
    }
    final tracker = state.peek(sessionId: context.sessionId, pid: context.pid);
    if (tracker == null || tracker.consecutiveCount < hardBlockThreshold) {
      return const HookAllow();
    }

    final fingerprint = ToolAssistSessionState.computeFingerprint(
      context.syscallName,
      context.args,
    );
    if (tracker.lastFingerprint != fingerprint) {
      return const HookAllow();
    }

    onEvent?.call(blockedEventTopic, <String, dynamic>{
      'sessionId': context.sessionId,
      'pid': context.pid,
      'syscallName': context.syscallName,
      'consecutiveCount': tracker.consecutiveCount,
    });

    return HookBlock(
      reason: blockReason,
      message:
          'Blocked repeated failing call to ${context.syscallName} '
          'after ${tracker.consecutiveCount} identical consecutive failures.',
      hint:
          'Change arguments, use a different tool, or call sys_report_blocked.',
    );
  }

  /// Stage 6 observation: resets counter on success, increments on identical failure,
  /// or restarts counter at 1 on a different failing syscall/arguments.
  void recordAfterSyscall(
    SyscallHookContext context,
    SyscallResult<Map<String, dynamic>> result,
  ) {
    if (result.ok) {
      state.recordSuccess(sessionId: context.sessionId, pid: context.pid);
      return;
    }

    final error = result.error;
    if (error == null) {
      return;
    }
    if (error.code == SyscallErrorCode.ecancelled) {
      return;
    }
    if (error.reason == blockReason ||
        error.details?['blockReason'] == blockReason) {
      return;
    }

    final fingerprint = ToolAssistSessionState.computeFingerprint(
      context.syscallName,
      context.args,
    );
    state.recordFailure(
      sessionId: context.sessionId,
      pid: context.pid,
      syscallName: context.syscallName,
      fingerprint: fingerprint,
    );
  }

  /// Pre-LLM hook: injects a one-shot Segment 2 tail warning once [softWarnThreshold] is reached.
  LlmHookBeforeResult evaluateBeforeLlmRequest(LlmHookContext context) {
    final tracker = state.peek(sessionId: context.sessionId, pid: context.pid);
    if (tracker == null ||
        tracker.consecutiveCount < softWarnThreshold ||
        tracker.softWarnedForFingerprint) {
      return const LlmHookAllow();
    }

    tracker.softWarnedForFingerprint = true;
    final syscallName = tracker.lastSyscallName ?? 'unknown';

    onEvent?.call(warnedEventTopic, <String, dynamic>{
      'sessionId': context.sessionId,
      'pid': context.pid,
      'syscallName': syscallName,
      'consecutiveCount': tracker.consecutiveCount,
    });

    return LlmHookAppendTailNote(
      '[Tool Assist — Doom-Loop Warning] The exact same tool call ($syscallName) '
      'failed ${tracker.consecutiveCount} consecutive times. '
      'Do NOT repeat the identical arguments. '
      'Change your approach, inspect the error hint, or call sys_report_blocked if blocked.',
    );
  }
}
