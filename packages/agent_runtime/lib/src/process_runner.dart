import 'dart:async';
import 'dart:math';

import 'package:agent_domain/agent_domain.dart';
import 'package:agent_kernel/agent_kernel.dart';

import 'memory_turn_recorder.dart';
import 'model_resolver.dart';
import 'prompts/agent_prompts.dart';
import 'structured_stop_syscalls.dart';

export 'model_resolver.dart';

/// Real-time events emitted by [LeadAgent] and [ProcessRunner] ([D-005], [D-019]).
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

/// Outcome of a single [LeadAgent] user input turn ([D-005], [D-817], [D-1007]).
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

/// Ring 2 ReAct agent loop communicating strictly through [SyscallGate.invoke] ([D-005]).
///
/// Notice this class has zero references to concrete drivers (`agent_drivers`, `http`, or OS I/O).
class LeadAgent {
  LeadAgent({
    required this.pcb,
    required this.syscallGate,
    required this.capHandle,
    required this.modelResolver,
    ReasoningEffortResolver? reasoningEffortResolver,
    String? sessionUuid,
    this.maxStepsPerTurn = defaultChatMaxStepsPerTurn,
    this.maxStepsPerTurnProvider,
    this.turnRecorder = const MemoryTurnRecorder(),
    this.onTurnExitCleanup,
    this.onBeforeTurnStart,
    this.dynamicContextNoticeProvider,
    this.onTurnCompleted,
  })  : reasoningEffortResolver =
            reasoningEffortResolver ?? ReasoningEffortResolver(),
        sessionUuid = sessionUuid ?? _generateUuidV4();

  /// Minimum allowed per-turn ReAct step limit ([D-1505]).
  static const int minAllowedStepsPerTurn = 1;

  /// Maximum allowed per-turn ReAct step limit ([D-1505]).
  static const int maxAllowedStepsPerTurn = 1000;

  /// Default per-turn ReAct step limit for chat sessions ([D-1505]).
  static const int defaultChatMaxStepsPerTurn = 64;

  /// Default per-turn ReAct step limit for kanban task / review sessions ([D-1505]).
  static const int defaultKanbanMaxStepsPerTurn = 200;

  final ProcessControlBlock pcb;
  final SyscallGate syscallGate;
  final CapHandle capHandle;
  final ModelResolver modelResolver;
  final ReasoningEffortResolver reasoningEffortResolver;
  final String sessionUuid;
  int maxStepsPerTurn;
  final int Function()? maxStepsPerTurnProvider;
  final MemoryTurnRecorder turnRecorder;

  /// Optional pure-Dart async cleanup callback invoked in [runTurn]'s `finally` block
  /// (e.g., force-reaping active child processes and settling quotas before turn return; [D-204], [D-210]).
  final Future<void> Function()? onTurnExitCleanup;

  /// Optional turn-start boundary callback (Bootstrap transition / idle generation reload; [D-805], [D-812]).
  final Future<void> Function()? onBeforeTurnStart;

  /// Optional provider returning one-shot Segment 2 notices (`[Context Truncation Notice]`, `[Growth Notice]`; [D-805]).
  final String? Function()? dynamicContextNoticeProvider;

  /// Optional callback notified after a turn completes (used to update `lastTurnEndedAt`; [D-805]).
  final void Function(AgentTurnResult result)? onTurnCompleted;

  final StreamController<AgentLoopEvent> _eventController =
      StreamController<AgentLoopEvent>.broadcast(sync: true);

  int _turnCounter = 0;
  int _canonicalCallSeq = 0;
  ModelIdentifier? _activeTurnModel;
  ReasoningEffort? _activeTurnReasoningEffort;

  // Single-layer `[PASS]` leading-stream suppression gate state ([D-1407]).
  bool _passGateActive = false;
  bool _passGateReleased = false;
  bool _passGateMutatingToolCalled = false;
  final StringBuffer _passGateAccumulatedText = StringBuffer();
  final List<
      ({
        int turnIndex,
        LlmStreamEvent event,
        void Function(LlmStreamEvent event)? externalSink,
      })> _leadingPassStreamBuffer = <({
        int turnIndex,
        LlmStreamEvent event,
        void Function(LlmStreamEvent event)? externalSink,
      })>[];

  /// Mutating board / shared-board syscalls whose invocation immediately opens
  /// the `[PASS]` suppression gate and prevents a turn from being treated as `[PASS]` ([D-1407]).
  static const Set<String> passGateMutatingBoardTools = <String>{
    'sys_shared_board_write',
    'sys_dispatch_card',
    'sys_board_transition',
    'sys_board_update',
    'sys_board_reorder',
  };

  /// Returns `true` when [text] (after trimming and uppercasing) is strictly
  /// `[PASS]` or `PASS` ([D-1407]).
  static bool isPassToken(String text) {
    final normalized = text.trim().toUpperCase();
    return normalized == '[PASS]' || normalized == 'PASS';
  }

  /// Returns `true` while [accumulatedText] could still end up being `[PASS]` or `PASS` ([D-1407]).
  static bool couldStillBePassPrefix(String accumulatedText) {
    final trimmedLeft = accumulatedText.trimLeft();
    if (trimmedLeft.isEmpty) {
      return true;
    }
    final trimmedRight = trimmedLeft.trimRight();
    if (trimmedRight.length > 8) {
      return false;
    }
    final upper = trimmedRight.toUpperCase();
    return '[PASS]'.startsWith(upper) || 'PASS'.startsWith(upper);
  }

  /// Current monotonic turn counter ([D-817]).
  int get turnCounter => _turnCounter;

  /// Current monotonic canonical tool call sequence counter ([D-817]).
  int get canonicalCallSeq => _canonicalCallSeq;

  /// Restores monotonic counters after persistent Suspend / Resume ([D-817] §5.3).
  void restoreCounters({
    required int turnCounter,
    required int canonicalCallSeq,
  }) {
    if (turnCounter < 0) {
      throw ArgumentError.value(turnCounter, 'turnCounter', 'Must be >= 0.');
    }
    if (canonicalCallSeq < 0) {
      throw ArgumentError.value(
        canonicalCallSeq,
        'canonicalCallSeq',
        'Must be >= 0.',
      );
    }
    _turnCounter = turnCounter;
    _canonicalCallSeq = canonicalCallSeq;
  }

  /// Model fixed at the current turn boundary, or `null` when idle ([D-203] §3.1(1)).
  ModelIdentifier? get activeTurnModel => _activeTurnModel;

  /// Reasoning effort fixed at the current turn boundary, or `null` when unspecified/idle ([D-1007]).
  ReasoningEffort? get activeTurnReasoningEffort => _activeTurnReasoningEffort;

  /// Broadcast stream of real-time agent loop events.
  Stream<AgentLoopEvent> get events => _eventController.stream;

  /// Forwards incremental [LlmStreamEvent] deltas emitted by `sys_llm_chat` into [events]
  /// (and optional [onExternalStreamEvent]), applying the single-layer `[PASS]` leading-stream
  /// suppression gate when active ([D-1407]).
  void forwardLlmStreamEvent(
    int turnIndex,
    LlmStreamEvent event, {
    void Function(LlmStreamEvent event)? onExternalStreamEvent,
  }) {
    if (_passGateActive && !_passGateReleased) {
      if (event is LlmToolCallEvent &&
          passGateMutatingBoardTools.contains(event.toolCall.name)) {
        _passGateMutatingToolCalled = true;
        _releaseLeadingPassStreamGate();
        _dispatchLlmStreamEvent(turnIndex, event, onExternalStreamEvent);
        return;
      }

      _leadingPassStreamBuffer.add((
        turnIndex: turnIndex,
        event: event,
        externalSink: onExternalStreamEvent,
      ));

      if (event is LlmTextDelta) {
        _passGateAccumulatedText.write(event.text);
        if (!couldStillBePassPrefix(_passGateAccumulatedText.toString())) {
          _releaseLeadingPassStreamGate();
        }
      }
      return;
    }

    _dispatchLlmStreamEvent(turnIndex, event, onExternalStreamEvent);
  }

  void _releaseLeadingPassStreamGate() {
    if (_passGateReleased) {
      return;
    }
    _passGateReleased = true;
    if (_leadingPassStreamBuffer.isEmpty) {
      return;
    }
    final buffered = List.of(_leadingPassStreamBuffer);
    _leadingPassStreamBuffer.clear();
    for (final item in buffered) {
      _dispatchLlmStreamEvent(item.turnIndex, item.event, item.externalSink);
    }
  }

  void _dispatchLlmStreamEvent(
    int turnIndex,
    LlmStreamEvent event,
    void Function(LlmStreamEvent event)? onExternalStreamEvent,
  ) {
    if (!_eventController.isClosed) {
      switch (event) {
        case LlmThoughtDelta(:final text):
          _eventController.add(
            AgentThoughtDeltaEvent(
              sessionId: pcb.memory.sessionId,
              turnIndex: turnIndex,
              text: text,
            ),
          );
        case LlmTextDelta(:final text):
          _eventController.add(
            AgentTextDeltaEvent(
              sessionId: pcb.memory.sessionId,
              turnIndex: turnIndex,
              text: text,
            ),
          );
        case LlmToolCallEvent():
        case LlmDoneEvent():
          break;
      }
    }
    onExternalStreamEvent?.call(event);
  }

  /// Executes one complete user input turn (fixing model and reasoning effort at turn boundary across all ReAct steps).
  Future<AgentTurnResult> runTurn({
    required String userInput,
    List<ImageAttachmentRef> userImages = const <ImageAttachmentRef>[],
    String? dynamicContextSummary,
    String? modelOverride,
    String? reasoningEffortOverride,
    bool hasReasoningEffortOverride = false,
    CancellationToken? cancelToken,
    double? temperature,
    int? maxTokens,
    ExecutionPriority? executionPriority,
    bool suppressLeadingPassStream = false,
  }) async {
    final prevTurnCounter = _turnCounter;
    final prevCanonicalCallSeq = _canonicalCallSeq;
    final prevMemoryTurnNumber = pcb.memory.currentTurnNumber;
    final prevTurns = suppressLeadingPassStream
        ? List<CanonicalTurn>.from(pcb.memory.historySegment.turns)
        : const <CanonicalTurn>[];
    final prevPages = suppressLeadingPassStream
        ? pcb.memory.pageTable.pages
            .map((p) => ContextPage.fromJson(p.toJson()))
            .toList(growable: false)
        : const <ContextPage>[];
    final prevNextHistorySeq = pcb.memory.pageTable.nextHistorySeq;
    final prevNextSwapSeq = pcb.memory.pageTable.nextSwapSeq;
    final prevSwappedDirtyPagesTotal =
        pcb.memory.pageTable.swappedDirtyPagesTotal;

    final turnIndex = ++_turnCounter;
    final sessionId = pcb.memory.sessionId;

    if (cancelToken?.isCancelled ?? false) {
      const err = SyscallError(
        code: SyscallErrorCode.ecancelled,
        reason: 'CANCELLED',
        message: 'Turn cancelled before starting.',
        recoverable: true,
      );
      _emit(
        AgentTurnFailedEvent(
          sessionId: sessionId,
          turnIndex: turnIndex,
          error: err,
        ),
      );
      final res = AgentTurnResult.failure(
        turnIndex: turnIndex,
        error: err,
        stopReason: StopReason.cancelled,
      );
      onTurnCompleted?.call(res);
      return res;
    }

    // Apply turn-start boundary transitions (Bootstrap -> Mode B or idle generation reload; [D-805], [D-812]).
    if (onBeforeTurnStart != null) {
      await onBeforeTurnStart!();
    }

    // Resolve model once at user input turn boundary ([D-002] §2.1(2), [D-807]).
    final modelRes = modelResolver.resolveForTurn(turnOverride: modelOverride);
    if (!modelRes.ok) {
      _emit(
        AgentTurnFailedEvent(
          sessionId: sessionId,
          turnIndex: turnIndex,
          error: modelRes.error!,
        ),
      );
      final res = AgentTurnResult.failure(
        turnIndex: turnIndex,
        error: modelRes.error!,
      );
      onTurnCompleted?.call(res);
      return res;
    }
    final resolvedModel = modelRes.value!;

    // Resolve reasoning effort once at user input turn boundary ([D-1007]).
    final effortRes = reasoningEffortResolver.resolveForTurn(
      turnOverride: reasoningEffortOverride,
      hasTurnOverride: hasReasoningEffortOverride,
    );
    if (!effortRes.ok) {
      _emit(
        AgentTurnFailedEvent(
          sessionId: sessionId,
          turnIndex: turnIndex,
          model: resolvedModel,
          error: effortRes.error!,
        ),
      );
      final res = AgentTurnResult.failure(
        turnIndex: turnIndex,
        model: resolvedModel,
        error: effortRes.error!,
      );
      onTurnCompleted?.call(res);
      return res;
    }
    final resolvedEffort = effortRes.value;
    _activeTurnModel = resolvedModel;
    _activeTurnReasoningEffort = resolvedEffort;

    // Reset per-turn syscall counter while preserving cumulative token/cost counters.
    pcb.quotaUsage.resetTurn();
    pcb.state = ProcessState.running;

    // Combine caller dynamicContextSummary with one-shot kernel notices (truncation / growth; [D-805]).
    final extraNotices = dynamicContextNoticeProvider?.call()?.trim();
    final callerSummary = dynamicContextSummary?.trim();
    final combinedSummaryParts = <String>[
      if (extraNotices != null && extraNotices.isNotEmpty) extraNotices,
      if (callerSummary != null && callerSummary.isNotEmpty) callerSummary,
    ];
    final effectiveDynamicSummary = combinedSummaryParts.isEmpty
        ? null
        : combinedSummaryParts.join('\n\n');

    // Place current prompt, images, and dynamic context in Segment 2 (ephemeral tail) for Step 1 ([D-1703], [D-1706]).
    pcb.memory.ephemeralSegment.dynamicContextSummary = effectiveDynamicSummary;
    pcb.memory.ephemeralSegment.currentUserInput = userInput;
    pcb.memory.ephemeralSegment.currentUserImages = userImages;
    pcb.memory.ephemeralSegment.clearPagedInImages();

    _emit(
      userImages.isEmpty
          ? AgentTurnStartedEvent(
              sessionId: sessionId,
              turnIndex: turnIndex,
              model: resolvedModel,
              userInput: userInput,
            )
          : AgentTurnStartedEvent.withImages(
              sessionId: sessionId,
              turnIndex: turnIndex,
              model: resolvedModel,
              userInput: userInput,
              userImages: userImages,
            ),
    );

    final syscallContext = SyscallContext(
      pid: pcb.pid,
      capHandle: capHandle,
      sessionId: sessionId,
      cancelToken: cancelToken,
      executionPriority: executionPriority,
    );

    final effectiveMaxSteps = maxStepsPerTurnProvider?.call() ?? maxStepsPerTurn;
    var steps = 0;
    var toolCallsExecuted = 0;
    var userTurnCommitted = false;
    var promptAgg = 0;
    var completionAgg = 0;
    var cachedAgg = 0;
    var hasAnyCached = false;
    var cacheWriteAgg = 0;
    var hasAnyCacheWrite = false;
    var costAgg = 0;
    var hasAnyCost = false;
    int? lastTtftMs;
    var durationAgg = 0;
    Map<String, dynamic>? lastPagingSummary;

    _passGateActive = suppressLeadingPassStream;
    _passGateReleased = !suppressLeadingPassStream;
    _passGateMutatingToolCalled = false;
    _passGateAccumulatedText.clear();
    _leadingPassStreamBuffer.clear();

    try {
      while (steps < effectiveMaxSteps) {
        if (cancelToken?.isCancelled ?? false) {
          const err = SyscallError(
            code: SyscallErrorCode.ecancelled,
            reason: 'CANCELLED',
            message: 'Turn cancelled during ReAct execution.',
            recoverable: true,
          );
          _emit(
            AgentTurnFailedEvent(
              sessionId: sessionId,
              turnIndex: turnIndex,
              model: resolvedModel,
              error: err,
            ),
          );
          return AgentTurnResult.failure(
            turnIndex: turnIndex,
            model: resolvedModel,
            reasoningEffort: resolvedEffort,
            error: err,
            steps: steps,
            toolCallsExecuted: toolCallsExecuted,
          );
        }

        // Cooperative step-boundary suspend gate ([D-312]) and SIGCONT constraint injection ([D-313], [D-1313]).
        final canProceed = await turnRecorder.awaitSuspendAndInjectConstraints(
          pcb,
          isPromptCommitted: userTurnCommitted,
          fallbackUserInput: userInput,
          cancelToken: cancelToken,
        );
        if (!canProceed) {
          const err = SyscallError(
            code: SyscallErrorCode.ecancelled,
            reason: 'CANCELLED',
            message: 'Turn cancelled while suspended.',
            recoverable: true,
          );
          _emit(
            AgentTurnFailedEvent(
              sessionId: sessionId,
              turnIndex: turnIndex,
              model: resolvedModel,
              error: err,
            ),
          );
          return AgentTurnResult.failure(
            turnIndex: turnIndex,
            model: resolvedModel,
            reasoningEffort: resolvedEffort,
            error: err,
            steps: steps,
            toolCallsExecuted: toolCallsExecuted,
          );
        }

        final quotaCheck = pcb.quotaUsage.checkBeforeSyscall(pcb.quota);
        if (quotaCheck != null) {
          _emit(
            AgentTurnFailedEvent(
              sessionId: sessionId,
              turnIndex: turnIndex,
              model: resolvedModel,
              error: quotaCheck,
            ),
          );
          return AgentTurnResult.failure(
            turnIndex: turnIndex,
            model: resolvedModel,
            reasoningEffort: resolvedEffort,
            error: quotaCheck,
            steps: steps,
            toolCallsExecuted: toolCallsExecuted,
          );
        }

        if (userTurnCommitted &&
            (steps / effectiveMaxSteps >= 0.85 ||
                (pcb.quota.maxSyscallCountPerTurn > 0 &&
                    pcb.quotaUsage.syscallCountInTurn /
                            pcb.quota.maxSyscallCountPerTurn >=
                        0.85))) {
          pcb.memory.ephemeralSegment.dynamicContextSummary =
              AgentPrompts.formatBudgetWarning(
            stepsUsed: steps,
            maxSteps: effectiveMaxSteps,
            syscallsUsed: pcb.quotaUsage.syscallCountInTurn,
            maxSyscalls: pcb.quota.maxSyscallCountPerTurn,
          );
        }

        steps += 1;
        final llmResult = await syscallGate.invoke(
          syscallContext,
          SyscallRequest(
            name: 'sys_llm_chat',
            args: <String, dynamic>{
              'model': resolvedModel.canonicalId,
              if (resolvedEffort != null)
                'reasoningEffort': resolvedEffort.wireValue,
              'turnIndex': turnIndex,
              'sessionUuid': sessionUuid,
              'stream': true,
              'temperature': ?temperature,
              'maxTokens': ?maxTokens,
            },
          ),
        );

        if (!llmResult.ok) {
          final err = llmResult.error!;
          _emit(
            AgentTurnFailedEvent(
              sessionId: sessionId,
              turnIndex: turnIndex,
              model: resolvedModel,
              error: err,
            ),
          );
          return AgentTurnResult.failure(
            turnIndex: turnIndex,
            model: resolvedModel,
            reasoningEffort: resolvedEffort,
            error: err,
            steps: steps,
            toolCallsExecuted: toolCallsExecuted,
          );
        }

        final payload = llmResult.value!;
        final content = (payload['content'] as String?) ?? '';
        final thoughtText = payload['thoughtText'] as String?;

        final usageMap = payload['usage'];
        if (usageMap is Map) {
          promptAgg += (usageMap['promptTokens'] as num?)?.toInt() ?? 0;
          completionAgg += (usageMap['completionTokens'] as num?)?.toInt() ?? 0;
          final cached = usageMap['cachedTokens'];
          if (cached is num) {
            cachedAgg += cached.toInt();
            hasAnyCached = true;
          }
          final cacheWrite = usageMap['cacheWriteTokens'];
          if (cacheWrite is num) {
            cacheWriteAgg += cacheWrite.toInt();
            hasAnyCacheWrite = true;
          }
          final cost = usageMap['costMicroUsd'];
          if (cost is num) {
            costAgg += cost.toInt();
            hasAnyCost = true;
          }
          final ttft = usageMap['ttftMs'];
          if (ttft is num) {
            lastTtftMs ??= ttft.toInt();
          }
          durationAgg += (usageMap['durationMs'] as num?)?.toInt() ?? 0;
        }

        final pagingMap = payload['paging'];
        if (pagingMap is Map) {
          lastPagingSummary = Map<String, dynamic>.from(pagingMap);
        }

        // Commit user prompt into Segment 1 once Step 1 succeeds and clear Segment 2 ([D-1313]).
        userTurnCommitted = turnRecorder.commitInitialUserPromptIfNeeded(
          pcb.memory,
          alreadyCommitted: userTurnCommitted,
          fallbackUserInput: userInput,
        );

        final recorded = turnRecorder.recordAssistantStep(
          pcb.memory,
          payload,
          model: resolvedModel,
          nextCallSeq: () => ++_canonicalCallSeq,
        );
        final canonicalCalls = recorded.canonicalCalls;

        if (canonicalCalls.isEmpty) {
          final telemetry = LlmUsageTelemetry(
            promptTokens: promptAgg,
            completionTokens: completionAgg,
            cachedTokens: hasAnyCached ? cachedAgg : null,
            cacheWriteTokens: hasAnyCacheWrite ? cacheWriteAgg : null,
            costMicroUsd: hasAnyCost ? costAgg : null,
            ttftMs: lastTtftMs,
            durationMs: durationAgg,
          );

          final isSuppressedPass = suppressLeadingPassStream &&
              !_passGateMutatingToolCalled &&
              isPassToken(content);
          if (isSuppressedPass) {
            // Discard all buffered stream deltas (0 downstream chunks) and roll back
            // ephemeral intent-check turns from pcb.memory ([D-1407]).
            _leadingPassStreamBuffer.clear();
            pcb.memory.restoreFromSnapshot(
              currentTurnNumber: prevMemoryTurnNumber,
              turns: prevTurns,
              historyPages: prevPages,
              nextHistorySeq: prevNextHistorySeq,
              nextSwapSeq: prevNextSwapSeq,
              swappedDirtyPagesTotal: prevSwappedDirtyPagesTotal,
            );
            _turnCounter = prevTurnCounter;
            _canonicalCallSeq = prevCanonicalCallSeq;
            final passResult = AgentTurnResult.success(
              turnIndex: turnIndex,
              model: resolvedModel,
              reasoningEffort: resolvedEffort,
              finalText: content,
              thoughtText: thoughtText,
              steps: steps,
              toolCallsExecuted: toolCallsExecuted,
              usage: telemetry,
              pagingSummary: lastPagingSummary,
              suppressedPass: true,
            );
            onTurnCompleted?.call(passResult);
            return passResult;
          }

          _releaseLeadingPassStreamGate();
          _emit(
            AgentTurnCompletedEvent(
              sessionId: sessionId,
              turnIndex: turnIndex,
              model: resolvedModel,
              finalText: content,
              steps: steps,
              toolCallsExecuted: toolCallsExecuted,
              usage: telemetry,
              pagingSummary: lastPagingSummary,
            ),
          );
          final turnResult = AgentTurnResult.success(
            turnIndex: turnIndex,
            model: resolvedModel,
            reasoningEffort: resolvedEffort,
            finalText: content,
            thoughtText: thoughtText,
            steps: steps,
            toolCallsExecuted: toolCallsExecuted,
            usage: telemetry,
            pagingSummary: lastPagingSummary,
          );
          onTurnCompleted?.call(turnResult);
          return turnResult;
        }

        if (_passGateActive &&
            canonicalCalls.any(
              (tc) => passGateMutatingBoardTools.contains(tc.name),
            )) {
          _passGateMutatingToolCalled = true;
          _releaseLeadingPassStreamGate();
        }

        // Execute each requested tool syscall sequentially through SyscallGate.
        for (var i = 0; i < canonicalCalls.length; i++) {
          final tc = canonicalCalls[i];
          if (cancelToken?.isCancelled ?? false) {
            const err = SyscallError(
              code: SyscallErrorCode.ecancelled,
              reason: 'CANCELLED',
              message: 'Turn cancelled before executing tool call.',
              recoverable: true,
            );
            _appendAbortedToolResults(canonicalCalls.sublist(i), err);
            _emit(
              AgentTurnFailedEvent(
                sessionId: sessionId,
                turnIndex: turnIndex,
                model: resolvedModel,
                error: err,
              ),
            );
            final cancelledRes = AgentTurnResult.failure(
              turnIndex: turnIndex,
              model: resolvedModel,
              reasoningEffort: resolvedEffort,
              error: err,
              steps: steps,
              toolCallsExecuted: toolCallsExecuted,
              stopReason: StopReason.cancelled,
            );
            onTurnCompleted?.call(cancelledRes);
            return cancelledRes;
          }

          _emit(
            AgentToolCallStartedEvent(
              sessionId: sessionId,
              turnIndex: turnIndex,
              callId: tc.canonicalCallId,
              toolName: tc.name,
              arguments: tc.arguments,
            ),
          );

          final toolRes = await syscallGate.invoke(
            syscallContext,
            SyscallRequest(
              name: tc.name,
              args: tc.arguments,
            ),
          );
          toolCallsExecuted += 1;

          _emit(
            AgentToolCallCompletedEvent(
              sessionId: sessionId,
              turnIndex: turnIndex,
              callId: tc.canonicalCallId,
              toolName: tc.name,
              ok: toolRes.ok,
              errorCode: toolRes.error?.code.codeName,
            ),
          );

          turnRecorder.recordToolResult(
            pcb.memory,
            callId: tc.canonicalCallId,
            toolName: tc.name,
            args: tc.arguments,
            result: toolRes,
          );

          // Structured turn suspension (`sys_request_input` / `sys_report_blocked`) with 100% orphan tool_call_id closure ([D-817] §5.2).
          if (toolRes.ok &&
              toolRes.value != null &&
              structuredStopSyscallNames.contains(tc.name)) {
            if (i + 1 < canonicalCalls.length) {
              const suspendSkipError = SyscallError(
                code: SyscallErrorCode.ecancelled,
                reason: 'SKIPPED_DUE_TO_TURN_SUSPEND',
                message:
                    'Skipped because earlier tool call in the same step suspended the turn.',
                recoverable: true,
              );
              turnRecorder.appendAbortedToolResults(
                pcb.memory,
                canonicalCalls.sublist(i + 1),
                suspendSkipError,
                wrapInEnvelope: true,
              );
            }

            final val = toolRes.value!;
            final StopReason stopReason;
            PendingInputRequest? pendingInput;
            BlockReport? blockReport;
            if (tc.name == sysRequestInputName) {
              stopReason = StopReason.needsInput;
              pendingInput = PendingInputRequest.fromJson(val);
            } else {
              blockReport = BlockReport.fromJson(val);
              stopReason = blockReport.blockerType == 'replan_required'
                  ? StopReason.replanRequired
                  : StopReason.blocked;
            }

            final telemetry = LlmUsageTelemetry(
              promptTokens: promptAgg,
              completionTokens: completionAgg,
              cachedTokens: hasAnyCached ? cachedAgg : null,
              cacheWriteTokens: hasAnyCacheWrite ? cacheWriteAgg : null,
              costMicroUsd: hasAnyCost ? costAgg : null,
              ttftMs: lastTtftMs,
              durationMs: durationAgg,
            );
            _emit(
              AgentTurnCompletedEvent(
                sessionId: sessionId,
                turnIndex: turnIndex,
                model: resolvedModel,
                finalText: content,
                steps: steps,
                toolCallsExecuted: toolCallsExecuted,
                usage: telemetry,
                pagingSummary: lastPagingSummary,
                stopReason: stopReason,
                pendingInput: pendingInput,
                blockReport: blockReport,
              ),
            );
            final suspendedRes = AgentTurnResult.success(
              turnIndex: turnIndex,
              model: resolvedModel,
              reasoningEffort: resolvedEffort,
              finalText: content,
              thoughtText: thoughtText,
              steps: steps,
              toolCallsExecuted: toolCallsExecuted,
              usage: telemetry,
              pagingSummary: lastPagingSummary,
              stopReason: stopReason,
              pendingInput: pendingInput,
              blockReport: blockReport,
            );
            onTurnCompleted?.call(suspendedRes);
            return suspendedRes;
          }

          if (!toolRes.ok) {
            final err = toolRes.error!;
            final isFatalQuota =
                err.code == SyscallErrorCode.edquot && !err.recoverable;
            final isCancelled = err.code == SyscallErrorCode.ecancelled;
            if (isFatalQuota || isCancelled) {
              if (i + 1 < canonicalCalls.length) {
                _appendAbortedToolResults(canonicalCalls.sublist(i + 1), err);
              }
              _emit(
                AgentTurnFailedEvent(
                  sessionId: sessionId,
                  turnIndex: turnIndex,
                  model: resolvedModel,
                  error: err,
                ),
              );
              return AgentTurnResult.failure(
                turnIndex: turnIndex,
                model: resolvedModel,
                reasoningEffort: resolvedEffort,
                error: err,
                steps: steps,
                toolCallsExecuted: toolCallsExecuted,
              );
            }
          }
        }
      }

      final stepLimitError = SyscallError(
        code: SyscallErrorCode.edquot,
        reason: 'MAX_STEPS_EXCEEDED',
        message:
            'LeadAgent exceeded maxStepsPerTurn ($effectiveMaxSteps) without a final response.',
        recoverable: false,
      );
      _emit(
        AgentTurnFailedEvent(
          sessionId: sessionId,
          turnIndex: turnIndex,
          model: resolvedModel,
          error: stepLimitError,
        ),
      );
      return AgentTurnResult.failure(
        turnIndex: turnIndex,
        model: resolvedModel,
        reasoningEffort: resolvedEffort,
        error: stepLimitError,
        steps: steps,
        toolCallsExecuted: toolCallsExecuted,
      );
    } finally {
      _passGateActive = false;
      _passGateReleased = false;
      _passGateMutatingToolCalled = false;
      _passGateAccumulatedText.clear();
      _leadingPassStreamBuffer.clear();
      _activeTurnModel = null;
      _activeTurnReasoningEffort = null;
      pcb.memory.ephemeralSegment.clearAllEphemeral();
      if (pcb.state != ProcessState.terminated) {
        pcb.state = ProcessState.ready;
      }
      if (onTurnExitCleanup != null) {
        await onTurnExitCleanup!();
      }
    }
  }

  /// Appends synthetic error tool results for unexecuted trailing calls to preserve 1:1 `tool_call_id` pairing ([D-207], [D-214]).
  void _appendAbortedToolResults(
    List<CanonicalToolCall> remainingCalls,
    SyscallError abortError,
  ) {
    turnRecorder.appendAbortedToolResults(
      pcb.memory,
      remainingCalls,
      abortError,
    );
  }

  /// Closes the event stream when the agent is disposed.
  Future<void> dispose() async {
    if (!_eventController.isClosed) {
      await _eventController.close();
    }
  }

  /// Builds [CleanPageSourceMeta] for reproducible Read-Only syscalls ([D-202], [D-206], `OM-203`).
  ///
  /// Delegates to [MemoryTurnRecorder.buildCleanPageSourceMeta] ([D-1313]).
  static CleanPageSourceMeta? buildCleanPageSourceMeta(
    CanonicalToolCall tc,
    Map<String, dynamic> resultPayload,
  ) =>
      MemoryTurnRecorder.buildCleanPageSourceMeta(tc, resultPayload);

  void _emit(AgentLoopEvent event) {
    if (!_eventController.isClosed) {
      _eventController.add(event);
    }
  }

  static String _generateUuidV4() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    String hex(int start, int end) => bytes
        .sublist(start, end)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
  }
}

/// Abstract process runner boundary allowing Stage 1 green tasks and Stage 2/3 Isolate runners ([D-005], [D-1007]).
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

/// Stage 1 single-process logical task runner executing [LeadAgent] in the host Isolate ([D-005], [D-1007]).
class GreenTaskProcessRunner implements ProcessRunner {
  GreenTaskProcessRunner({
    required this.leadAgent,
    this.onKillTree,
  });

  final LeadAgent leadAgent;
  final Future<void> Function(String reason)? onKillTree;
  CancellationTokenSource? _activeCancelSource;
  Future<void> _turnQueue = Future<void>.value();
  bool _disposed = false;
  final List<String> _pendingStopConstraints = <String>[];

  @override
  Stream<AgentLoopEvent> get events => leadAgent.events;

  @override
  ModelResolver get modelResolver => leadAgent.modelResolver;

  @override
  ReasoningEffortResolver get reasoningEffortResolver =>
      leadAgent.reasoningEffortResolver;

  @override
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
  }) {
    if (_disposed) {
      return Future<AgentTurnResult>.value(
        const AgentTurnResult.failure(
          turnIndex: 0,
          error: SyscallError(
            code: SyscallErrorCode.eperm,
            reason: 'RUNNER_DISPOSED',
            message: 'GreenTaskProcessRunner has been disposed.',
          ),
        ),
      );
    }

    final completer = Completer<AgentTurnResult>();
    _turnQueue = _turnQueue.then((_) async {
      if (_disposed) {
        completer.complete(
          const AgentTurnResult.failure(
            turnIndex: 0,
            error: SyscallError(
              code: SyscallErrorCode.eperm,
              reason: 'RUNNER_DISPOSED',
              message: 'GreenTaskProcessRunner has been disposed.',
            ),
          ),
        );
        return;
      }

      final cancelSource = CancellationTokenSource();
      _activeCancelSource = cancelSource;
      try {
        final result = await leadAgent.runTurn(
          userInput: userInput,
          userImages: userImages,
          dynamicContextSummary: dynamicContextSummary,
          modelOverride: modelOverride,
          reasoningEffortOverride: reasoningEffortOverride,
          hasReasoningEffortOverride: hasReasoningEffortOverride,
          cancelToken: cancelSource.token,
          temperature: temperature,
          maxTokens: maxTokens,
          executionPriority: executionPriority,
        );
        completer.complete(result);
      } catch (e) {
        completer.complete(
          AgentTurnResult.failure(
            turnIndex: 0,
            error: SyscallError(
              code: SyscallErrorCode.eio,
              reason: 'UNHANDLED_AGENT_ERROR',
              message: e.toString(),
            ),
          ),
        );
      } finally {
        if (identical(_activeCancelSource, cancelSource)) {
          _activeCancelSource = null;
        }
      }
    });

    return completer.future;
  }

  @override
  SyscallResult<ModelIdentifier> setSessionModel(String rawModel) {
    return leadAgent.modelResolver.setSessionModel(rawModel);
  }

  @override
  SyscallResult<ReasoningEffort?> setSessionReasoningEffort(String? rawValue) {
    return leadAgent.reasoningEffortResolver.setSessionReasoningEffort(
      rawValue,
    );
  }

  @override
  void cancelActiveTurn([String? reason]) {
    leadAgent.pcb.suspendController.releaseForTermination();
    _activeCancelSource?.cancel(reason);
  }

  /// Delivers a process control signal (`SIGSTOP`, `SIGCONT`, `SIGKILL`) to the root `LeadAgent` ([D-312], [D-314]).
  void sendSignal(
    ProcessSignalKind signal, {
    String? constraintMessage,
    String? reason,
  }) {
    switch (signal) {
      case ProcessSignalKind.sigstop:
        if (constraintMessage != null && constraintMessage.trim().isNotEmpty) {
          _pendingStopConstraints.add(constraintMessage.trim());
        }
        leadAgent.pcb.suspendController.requestStop(reason: reason);
        if (leadAgent.pcb.state != ProcessState.terminated) {
          leadAgent.pcb.state = ProcessState.stopped;
        }
      case ProcessSignalKind.sigcont:
        if (_pendingStopConstraints.isNotEmpty) {
          for (final preAttached in _pendingStopConstraints) {
            leadAgent.pcb.suspendController.requestContinue(
              constraintMessage: preAttached,
            );
          }
          _pendingStopConstraints.clear();
        }
        leadAgent.pcb.suspendController.requestContinue(
          constraintMessage: constraintMessage,
        );
        if (leadAgent.pcb.state == ProcessState.stopped) {
          leadAgent.pcb.state = ProcessState.running;
        }
      case ProcessSignalKind.sigkill:
        unawaited(killActiveTurnAndTree(reason ?? 'KILLED_BY_SIGNAL'));
    }
  }

  /// Releases any suspend lock, cancels the active turn, invokes [onKillTree], and awaits turn exit ([D-314]).
  Future<void> killActiveTurnAndTree([
    String reason = 'KILLED_BY_SIGNAL',
  ]) async {
    leadAgent.pcb.suspendController.releaseForTermination();
    _activeCancelSource?.cancel(reason);
    if (onKillTree != null) {
      await onKillTree!(reason);
    }
    await _turnQueue;
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    cancelActiveTurn('ProcessRunner disposed');
    await _turnQueue;
    leadAgent.pcb.state = ProcessState.terminated;
    await leadAgent.dispose();
  }
}
