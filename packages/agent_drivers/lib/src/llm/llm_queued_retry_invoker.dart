import 'dart:async';

import 'package:agent_kernel/agent_kernel.dart';

import 'llm_retry_policy.dart';
import 'llm_router.dart';
import 'provider_execution_queue.dart';

/// Callback notified of incremental [LlmStreamEvent] chunks emitted by `sys_llm_chat`.
typedef LlmStreamObserver = void Function(
  String sessionId,
  int turnIndex,
  LlmStreamEvent event,
);

/// Process-aware stream observer propagating the caller's [Pid] (`[D-215]`).
typedef LlmPidStreamObserver = void Function(
  String sessionId,
  int turnIndex,
  LlmStreamEvent event, {
  Pid pid,
});

/// Result of a priority-queued, retry-wrapped LLM driver invocation ([D-1909]).
final class LlmDriverInvokeOutcome {
  const LlmDriverInvokeOutcome({
    required this.durationMs,
    this.response,
    this.error,
    this.includeRequestDebug = true,
    this.retryAttempts = 0,
  });

  final int durationMs;
  final LlmChatResponse? response;
  final SyscallError? error;
  final bool includeRequestDebug;
  final int retryAttempts;

  bool get ok => error == null && response != null;
}

/// Dispatches LLM streams under [ProviderExecutionQueue] arbitration with bounded
/// exponential backoff retries, cancellation-aware sleeps, stream event forwarding,
/// and [PromptCacheMissMonitor] telemetry enrichment ([D-816], [D-1909]).
class LlmQueuedRetryInvoker {
  const LlmQueuedRetryInvoker({
    required this.router,
    required this.redactor,
    required this.cacheMissMonitor,
    this.executionQueue,
    this.retryPolicy = const LlmRetryPolicy(),
    this.onRetry,
    this.retrySleep,
    this.onStreamEvent,
    this.onProcessStreamEvent,
  });

  final LlmRouter router;
  final SecretRedactor redactor;
  final PromptCacheMissMonitor cacheMissMonitor;
  final ProviderExecutionQueue? executionQueue;
  final LlmRetryPolicy retryPolicy;
  final LlmRetryObserver? onRetry;
  final Future<void> Function(Duration delay)? retrySleep;
  final LlmStreamObserver? onStreamEvent;
  final LlmPidStreamObserver? onProcessStreamEvent;

  /// Dispatches [chatRequest] with bounded retries for transient recoverable failures.
  Future<LlmDriverInvokeOutcome> invokeWithQueue({
    required SyscallExecutionContext execContext,
    required int turnIndex,
    required LlmChatRequest chatRequest,
  }) async {
    final totalStopwatch = Stopwatch()..start();
    final cancelToken = execContext.context.cancelToken;
    final maxAttempts = retryPolicy.maxAttempts;
    var retryAttempts = 0;

    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      if (cancelToken?.isCancelled ?? false) {
        totalStopwatch.stop();
        return LlmDriverInvokeOutcome(
          durationMs: totalStopwatch.elapsedMilliseconds,
          error: const SyscallError(
            code: SyscallErrorCode.ecancelled,
            reason: 'CANCELLED',
            message: 'LLM request cancelled before dispatch.',
            recoverable: true,
          ),
          includeRequestDebug: true,
          retryAttempts: retryAttempts,
        );
      }

      final outcome = await _invokeOnce(
        execContext: execContext,
        turnIndex: turnIndex,
        chatRequest: chatRequest,
      );
      if (outcome.ok) {
        totalStopwatch.stop();
        return LlmDriverInvokeOutcome(
          durationMs: totalStopwatch.elapsedMilliseconds,
          response: outcome.response,
          includeRequestDebug: outcome.includeRequestDebug,
          retryAttempts: retryAttempts,
        );
      }

      final err = outcome.error!;
      final canRetry = attempt < maxAttempts &&
          retryPolicy.shouldRetry(err) &&
          !(cancelToken?.isCancelled ?? false);
      if (!canRetry) {
        totalStopwatch.stop();
        return LlmDriverInvokeOutcome(
          durationMs: totalStopwatch.elapsedMilliseconds,
          error: err,
          includeRequestDebug: outcome.includeRequestDebug,
          retryAttempts: retryAttempts,
        );
      }

      final delay = retryPolicy.delayForRetry(attempt - 1);
      onRetry?.call(
        LlmRetryEvent(
          sessionId: execContext.context.sessionId,
          pid: execContext.pcb.pid,
          turnIndex: turnIndex,
          model: chatRequest.model,
          attempt: attempt,
          maxAttempts: maxAttempts,
          delay: delay,
          error: err,
        ),
      );

      final cancelledDuringBackoff = await _sleepWithCancellation(
        delay,
        cancelToken: cancelToken,
      );
      if (cancelledDuringBackoff) {
        totalStopwatch.stop();
        return LlmDriverInvokeOutcome(
          durationMs: totalStopwatch.elapsedMilliseconds,
          error: const SyscallError(
            code: SyscallErrorCode.ecancelled,
            reason: 'CANCELLED',
            message: 'LLM request cancelled during retry backoff.',
            recoverable: true,
          ),
          includeRequestDebug: true,
          retryAttempts: retryAttempts,
        );
      }

      retryAttempts += 1;
    }

    totalStopwatch.stop();
    return LlmDriverInvokeOutcome(
      durationMs: totalStopwatch.elapsedMilliseconds,
      error: const SyscallError(
        code: SyscallErrorCode.eprovider,
        reason: 'LLM_DRIVER_ERROR',
        message: 'LLM retry loop terminated without a result.',
        recoverable: true,
      ),
      includeRequestDebug: true,
      retryAttempts: retryAttempts,
    );
  }

  Future<bool> _sleepWithCancellation(
    Duration delay, {
    CancellationToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled ?? false) {
      return true;
    }
    if (delay <= Duration.zero) {
      return false;
    }
    final sleepFuture =
        retrySleep != null ? retrySleep!(delay) : Future<void>.delayed(delay);
    if (cancelToken == null) {
      await sleepFuture;
      return false;
    }
    final completer = Completer<bool>();
    unawaited(
      sleepFuture.then((_) {
        if (!completer.isCompleted) {
          completer.complete(cancelToken.isCancelled);
        }
      }).catchError((Object _) {
        if (!completer.isCompleted) {
          completer.complete(cancelToken.isCancelled);
        }
      }),
    );
    unawaited(
      cancelToken.onCancel.then((_) {
        if (!completer.isCompleted) {
          completer.complete(true);
        }
      }),
    );
    return completer.future;
  }

  Future<LlmDriverInvokeOutcome> _invokeOnce({
    required SyscallExecutionContext execContext,
    required int turnIndex,
    required LlmChatRequest chatRequest,
  }) async {
    final pid = execContext.pcb.pid;
    final stopwatch = Stopwatch()..start();
    LlmChatResponse? doneResponse;
    ProviderQueueLease? queueLease;

    try {
      if (executionQueue != null) {
        queueLease = await executionQueue!.acquire(
          providerId: chatRequest.model.provider.id,
          priority: execContext.effectivePriority,
          cancelToken: execContext.context.cancelToken,
          debugOwnerId: '${execContext.context.sessionId}:pid=$pid',
        );
      }
      await for (final event in router.chatStream(
        chatRequest,
        cancelToken: execContext.context.cancelToken,
      )) {
        LlmStreamEvent emittedEvent = event;
        if (event is LlmDoneEvent) {
          final warning = cacheMissMonitor.observe(
            sessionId: execContext.context.sessionId,
            pid: pid,
            model: chatRequest.model,
            usage: event.response.usage,
          );
          if (warning != null) {
            final enrichedResponse = LlmChatResponse(
              content: event.response.content,
              thoughtText: event.response.thoughtText,
              rawReasoningDetails: event.response.rawReasoningDetails,
              toolCalls: event.response.toolCalls,
              usage: event.response.usage.withCacheMissWarning(warning),
              finishReason: event.response.finishReason,
              endpoint: event.response.endpoint,
            );
            doneResponse = enrichedResponse;
            emittedEvent = LlmDoneEvent(enrichedResponse);
          } else {
            doneResponse = event.response;
          }
        }
        onProcessStreamEvent?.call(
          execContext.context.sessionId,
          turnIndex,
          emittedEvent,
          pid: pid,
        );
        if (pid == 1) {
          onStreamEvent?.call(
            execContext.context.sessionId,
            turnIndex,
            emittedEvent,
          );
        }
      }
    } on LlmDriverException catch (e) {
      stopwatch.stop();
      return LlmDriverInvokeOutcome(
        durationMs: stopwatch.elapsedMilliseconds,
        error: e.error,
        includeRequestDebug: true,
      );
    } catch (e) {
      stopwatch.stop();
      return LlmDriverInvokeOutcome(
        durationMs: stopwatch.elapsedMilliseconds,
        error: SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'LLM_DRIVER_ERROR',
          message: redactor.redactString(e.toString()),
          recoverable: true,
        ),
        includeRequestDebug: true,
      );
    } finally {
      queueLease?.release();
    }

    stopwatch.stop();
    if (doneResponse == null) {
      return LlmDriverInvokeOutcome(
        durationMs: stopwatch.elapsedMilliseconds,
        error: const SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'EMPTY_STREAM',
          message: 'LLM stream completed without a terminal LlmDoneEvent.',
          recoverable: true,
        ),
        includeRequestDebug: false,
      );
    }

    return LlmDriverInvokeOutcome(
      durationMs: stopwatch.elapsedMilliseconds,
      response: doneResponse,
    );
  }
}
