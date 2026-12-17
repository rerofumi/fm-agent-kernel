import 'package:agent_domain/agent_domain.dart';
import 'package:agent_kernel/agent_kernel.dart';

import '../model_resolver.dart';

/// Real-time events emitted by `LeadAgent` and [ProcessRunner] ([D-005], [D-019], [D-1919]).
sealed class AgentLoopEvent {
  const AgentLoopEvent({
    required this.sessionId,
    required this.turnIndex,
  });

  final String sessionId;
  final int turnIndex;
}

class AgentTurnStartedEvent extends AgentLoopEvent {
  const AgentTurnStartedEvent({
    required super.sessionId,
    required super.turnIndex,
    required this.model,
    required this.userInput,
  }) : userImages = const <ImageAttachmentRef>[];

  AgentTurnStartedEvent.withImages({
    required super.sessionId,
    required super.turnIndex,
    required this.model,
    required this.userInput,
    List<ImageAttachmentRef> userImages = const <ImageAttachmentRef>[],
  }) : userImages = List<ImageAttachmentRef>.unmodifiable(userImages);

  final ModelIdentifier model;
  final String userInput;
  final List<ImageAttachmentRef> userImages;
}

class AgentThoughtDeltaEvent extends AgentLoopEvent {
  const AgentThoughtDeltaEvent({
    required super.sessionId,
    required super.turnIndex,
    required this.text,
  });

  final String text;
}

class AgentTextDeltaEvent extends AgentLoopEvent {
  const AgentTextDeltaEvent({
    required super.sessionId,
    required super.turnIndex,
    required this.text,
  });

  final String text;
}

class AgentToolCallStartedEvent extends AgentLoopEvent {
  AgentToolCallStartedEvent({
    required super.sessionId,
    required super.turnIndex,
    required this.callId,
    required this.toolName,
    required Map<String, dynamic> arguments,
  }) : arguments = Map<String, dynamic>.unmodifiable(arguments);

  final String callId;
  final String toolName;
  final Map<String, dynamic> arguments;
}

class AgentToolCallCompletedEvent extends AgentLoopEvent {
  const AgentToolCallCompletedEvent({
    required super.sessionId,
    required super.turnIndex,
    required this.callId,
    required this.toolName,
    required this.ok,
    this.errorCode,
  });

  final String callId;
  final String toolName;
  final bool ok;
  final String? errorCode;
}

class AgentTurnCompletedEvent extends AgentLoopEvent {
  const AgentTurnCompletedEvent({
    required super.sessionId,
    required super.turnIndex,
    required this.model,
    required this.finalText,
    required this.steps,
    required this.toolCallsExecuted,
    this.usage,
    this.pagingSummary,
    this.stopReason = StopReason.endTurn,
    this.pendingInput,
    this.blockReport,
  });

  final ModelIdentifier model;
  final String finalText;
  final int steps;
  final int toolCallsExecuted;
  final LlmUsageTelemetry? usage;
  final Map<String, dynamic>? pagingSummary;
  final StopReason stopReason;
  final PendingInputRequest? pendingInput;
  final BlockReport? blockReport;
}

class AgentTurnFailedEvent extends AgentLoopEvent {
  const AgentTurnFailedEvent({
    required super.sessionId,
    required super.turnIndex,
    this.model,
    required this.error,
  });

  final ModelIdentifier? model;
  final SyscallError error;
}

/// Outcome of a single `LeadAgent` user input turn ([D-005], [D-817], [D-1007], [D-1919]).
class AgentTurnResult {
  const AgentTurnResult._({
    required this.ok,
    required this.turnIndex,
    this.model,
    this.reasoningEffort,
    this.finalText = '',
    this.thoughtText,
    this.steps = 0,
    this.toolCallsExecuted = 0,
    this.usage,
    this.pagingSummary,
    this.error,
    this.stopReason = StopReason.endTurn,
    this.pendingInput,
    this.blockReport,
    this.suppressedPass = false,
  });

  const AgentTurnResult.success({
    required int turnIndex,
    required ModelIdentifier model,
    ReasoningEffort? reasoningEffort,
    required String finalText,
    String? thoughtText,
    required int steps,
    required int toolCallsExecuted,
    LlmUsageTelemetry? usage,
    Map<String, dynamic>? pagingSummary,
    StopReason stopReason = StopReason.endTurn,
    PendingInputRequest? pendingInput,
    BlockReport? blockReport,
    bool suppressedPass = false,
  }) : this._(
          ok: true,
          turnIndex: turnIndex,
          model: model,
          reasoningEffort: reasoningEffort,
          finalText: finalText,
          thoughtText: thoughtText,
          steps: steps,
          toolCallsExecuted: toolCallsExecuted,
          usage: usage,
          pagingSummary: pagingSummary,
          stopReason: stopReason,
          pendingInput: pendingInput,
          blockReport: blockReport,
          suppressedPass: suppressedPass,
        );

  const AgentTurnResult.failure({
    required int turnIndex,
    ModelIdentifier? model,
    ReasoningEffort? reasoningEffort,
    required SyscallError error,
    int steps = 0,
    int toolCallsExecuted = 0,
    Map<String, dynamic>? pagingSummary,
    StopReason? stopReason,
  }) : this._(
          ok: false,
          turnIndex: turnIndex,
          model: model,
          reasoningEffort: reasoningEffort,
          steps: steps,
          toolCallsExecuted: toolCallsExecuted,
          pagingSummary: pagingSummary,
          error: error,
          stopReason: stopReason ?? StopReason.endTurn,
        );

  final bool ok;
  final int turnIndex;
  final ModelIdentifier? model;
  final ReasoningEffort? reasoningEffort;
  final String finalText;
  final String? thoughtText;
  final int steps;
  final int toolCallsExecuted;
  final LlmUsageTelemetry? usage;
  final Map<String, dynamic>? pagingSummary;
  final SyscallError? error;
  final StopReason stopReason;
  final PendingInputRequest? pendingInput;
  final BlockReport? blockReport;

  /// True when a `suppressLeadingPassStream` round-robin intent check resolved
  /// to `[PASS]` / `PASS` without mutating board/shared-board tools, suppressing
  /// all downstream delta chunks and rolling back `pcb.memory` ([D-1407]).
  final bool suppressedPass;

  /// True when the turn suspended cleanly via `sys_request_input` or `sys_report_blocked` ([D-817]).
  bool get isSuspended => stopReason.isSuspended;
}

/// Abstract process runner boundary allowing Stage 1 green tasks and Stage 2/3 Isolate runners ([D-005], [D-1007], [D-1919]).
abstract interface class ProcessRunner {
  Stream<AgentLoopEvent> get events;

  ModelResolver get modelResolver;

  ReasoningEffortResolver get reasoningEffortResolver;

  Future<AgentTurnResult> submitPrompt({
    required String userInput,
    List<ImageAttachmentRef> userImages = const <ImageAttachmentRef>[],
    String? dynamicContextSummary,
    String? modelOverride,
    String? reasoningEffortOverride,
    bool hasReasoningEffortOverride = false,
    double? temperature,
    int? maxTokens,
    ExecutionPriority? executionPriority,
  });

  SyscallResult<ModelIdentifier> setSessionModel(String rawModel);

  SyscallResult<ReasoningEffort?> setSessionReasoningEffort(String? rawValue);

  void cancelActiveTurn([String? reason]);

  Future<void> dispose();
}
