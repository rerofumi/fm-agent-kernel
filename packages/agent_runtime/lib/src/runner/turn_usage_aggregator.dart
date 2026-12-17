import 'package:agent_kernel/agent_kernel.dart';

import '../memory_turn_recorder.dart';

/// Aggregates multi-step [LlmUsageTelemetry] and paging summaries across a
/// single ReAct turn, and provides helpers for aborted tool-call pairing ([D-1919]).
class TurnUsageAggregator {
  int _promptTokens = 0;
  int _completionTokens = 0;
  int _cachedTokens = 0;
  bool _hasAnyCached = false;
  int _cacheWriteTokens = 0;
  bool _hasAnyCacheWrite = false;
  int _costMicroUsd = 0;
  bool _hasAnyCost = false;
  int? _firstTtftMs;
  int _durationMs = 0;
  Map<String, dynamic>? _lastPagingSummary;

  Map<String, dynamic>? get lastPagingSummary => _lastPagingSummary;

  /// Absorbs the `usage` map from a single `sys_llm_chat` payload.
  void absorbUsageMap(Object? usageMap) {
    if (usageMap is! Map) {
      return;
    }
    _promptTokens += (usageMap['promptTokens'] as num?)?.toInt() ?? 0;
    _completionTokens += (usageMap['completionTokens'] as num?)?.toInt() ?? 0;
    final cached = usageMap['cachedTokens'];
    if (cached is num) {
      _cachedTokens += cached.toInt();
      _hasAnyCached = true;
    }
    final cacheWrite = usageMap['cacheWriteTokens'];
    if (cacheWrite is num) {
      _cacheWriteTokens += cacheWrite.toInt();
      _hasAnyCacheWrite = true;
    }
    final cost = usageMap['costMicroUsd'];
    if (cost is num) {
      _costMicroUsd += cost.toInt();
      _hasAnyCost = true;
    }
    final ttft = usageMap['ttftMs'];
    if (ttft is num) {
      _firstTtftMs ??= ttft.toInt();
    }
    _durationMs += (usageMap['durationMs'] as num?)?.toInt() ?? 0;
  }

  /// Absorbs the `paging` summary map from a `sys_llm_chat` payload.
  void absorbPagingMap(Object? pagingMap) {
    if (pagingMap is Map) {
      _lastPagingSummary = Map<String, dynamic>.from(pagingMap);
    }
  }

  /// Builds the cumulative [LlmUsageTelemetry] across all absorbed steps.
  LlmUsageTelemetry buildTelemetry() {
    return LlmUsageTelemetry(
      promptTokens: _promptTokens,
      completionTokens: _completionTokens,
      cachedTokens: _hasAnyCached ? _cachedTokens : null,
      cacheWriteTokens: _hasAnyCacheWrite ? _cacheWriteTokens : null,
      costMicroUsd: _hasAnyCost ? _costMicroUsd : null,
      ttftMs: _firstTtftMs,
      durationMs: _durationMs,
    );
  }

  /// Returns `true` when [error] must immediately terminate the turn
  /// (fatal non-recoverable `EDQUOT` or cancellation `ECANCELLED`).
  static bool isFatalOrCancelledToolError(SyscallError error) {
    final isFatalQuota =
        error.code == SyscallErrorCode.edquot && !error.recoverable;
    final isCancelled = error.code == SyscallErrorCode.ecancelled;
    return isFatalQuota || isCancelled;
  }

  /// Appends synthetic error tool results for unexecuted trailing calls to
  /// preserve 1:1 `tool_call_id` pairing ([D-207], [D-214]).
  static void appendAbortedTrailingToolResults({
    required MemoryTurnRecorder turnRecorder,
    required VirtualContextMemory memory,
    required List<CanonicalToolCall> remainingCalls,
    required SyscallError abortError,
    bool wrapInEnvelope = false,
  }) {
    if (remainingCalls.isEmpty) {
      return;
    }
    turnRecorder.appendAbortedToolResults(
      memory,
      remainingCalls,
      abortError,
      wrapInEnvelope: wrapInEnvelope,
    );
  }
}
