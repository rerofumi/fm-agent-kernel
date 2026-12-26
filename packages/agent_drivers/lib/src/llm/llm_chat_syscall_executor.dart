import 'dart:async';

import 'package:agent_kernel/agent_kernel.dart';

import 'llm_context_frame_preparer.dart';
import 'llm_media_input_resolver.dart';
import 'llm_queued_retry_invoker.dart';
import 'llm_retry_policy.dart';
import 'llm_router.dart';
import 'provider_execution_queue.dart';
import 'reasoning_effort_mapper.dart';
import 'vision_capability_resolver.dart';

export 'llm_context_frame_preparer.dart'
    show
        CaseAPageDeltaTransaction,
        LlmContextFramePreparer,
        LlmPagingTelemetrySnapshot,
        PagingReportObserver,
        PreparedLlmFrame;
export 'llm_media_input_resolver.dart'
    show LlmMediaInputResolver, VisionPreflightResult;
export 'llm_queued_retry_invoker.dart'
    show
        LlmDriverInvokeOutcome,
        LlmPidStreamObserver,
        LlmQueuedRetryInvoker,
        LlmStreamObserver;

final class _ParsedLlmChatArgs {
  const _ParsedLlmChatArgs({
    required this.model,
    required this.reasoningEffort,
    required this.turnIndex,
    required this.sessionUuid,
    required this.stream,
    required this.temperature,
    required this.maxTokens,
  });

  final ModelIdentifier model;
  final ReasoningEffort? reasoningEffort;
  final int turnIndex;
  final String sessionUuid;
  final bool stream;
  final double? temperature;
  final int? maxTokens;
}

final class _BeforeHookOutcome {
  const _BeforeHookOutcome({
    required this.projected,
    this.blockedError,
    this.blockedByHookName,
  });

  final ProjectedPrompt projected;
  final SyscallError? blockedError;
  final String? blockedByHookName;

  bool get isBlocked => blockedError != null;
}

final class _AfterHookOutcome {
  const _AfterHookOutcome({
    required this.response,
    this.blockedError,
    this.blockedByHookName,
  });

  final LlmChatResponse response;
  final SyscallError? blockedError;
  final String? blockedByHookName;

  bool get isBlocked => blockedError != null;
}

/// Mutable state holder flushed once in `finally` to emit the single terminal `LlmIoAuditRecord` ([D-1909]).
final class _LlmAuditAttemptState {
  _LlmAuditAttemptState({
    required this.execContext,
    required this.parsed,
  });

  final SyscallExecutionContext execContext;
  final _ParsedLlmChatArgs parsed;

  int? llmSeq;
  bool ok = false;
  String? errorCode;
  String? endpoint;
  LlmUsageTelemetry? usage;
  int durationMs = 0;
  int toolCallsCount = 0;
  LlmPagingTelemetrySnapshot? paging;
  Map<String, dynamic>? requestDebug;
  Map<String, dynamic>? responseDebug;
  final List<HookInterventionRecord> hookInterventions =
      <HookInterventionRecord>[];

  bool get shouldEmit => llmSeq != null && paging != null;
}

/// Structured executor for the kernel `sys_llm_chat` syscall pipeline ([D-1306], [D-1909]).
///
/// Orchestrates:
/// 1. Argument validation & parsing (`validateArgs` / `_parseInvocationArgs`)
/// 2. Stage 1 vision preflight & media blob resolution ([LlmMediaInputResolver])
/// 3. Context window resolution, paging, Dirty Swap, Case A/B delta & projection ([LlmContextFramePreparer])
/// 4. Pre/Post `LlmHook` execution & anti-quota-evasion accounting
/// 5. Priority-queued retry invocation & cache-miss monitoring ([LlmQueuedRetryInvoker])
/// 6. Single terminal `finally` block guaranteeing Case A rollback and unified `LlmIoAuditRecord` emission
class LlmChatSyscallExecutor {
  LlmChatSyscallExecutor({
    required this.router,
    required this.auditLogger,
    this.projector = const CanonicalIrProjector(),
    this.onStreamEvent,
    this.onProcessStreamEvent,
    this.contextWindowSource,
    this.freshnessChecker,
    ContextPager contextPager = const ContextPager(),
    DirtySwapBackend? dirtySwapBackend,
    this.onPagingReport,
    List<LlmHook> llmHooks = const <LlmHook>[],
    this.onHookError,
    ProviderExecutionQueue? executionQueue,
    PromptCacheMissMonitor? cacheMissMonitor,
    this.retryPolicy = const LlmRetryPolicy(),
    this.onRetry,
    this.retrySleep,
    this.mediaBlobStore,
    this.contextIdProvider,
    VisionCapabilityResolver? visionCapabilityResolver,
  })  : effectiveExecutionQueue = executionQueue ?? router.executionQueue,
        effectiveLlmHooks = List<LlmHook>.unmodifiable(llmHooks),
        effectiveCacheMissMonitor =
            cacheMissMonitor ?? PromptCacheMissMonitor(),
        effectiveVisionCapabilityResolver = visionCapabilityResolver ??
            VisionCapabilityResolver(router: router),
        effectivePager =
            (dirtySwapBackend != null && contextPager.dirtySwapBackend == null)
                ? ContextPager(
                    config: contextPager.config,
                    estimator: contextPager.estimator,
                    dirtySwapBackend: dirtySwapBackend,
                    dirtyPageSummarizer: contextPager.dirtyPageSummarizer,
                  )
                : contextPager {
    _framePreparer = LlmContextFramePreparer(
      projector: projector,
      pager: effectivePager,
      contextWindowSource: contextWindowSource,
      freshnessChecker: freshnessChecker,
      onPagingReport: onPagingReport,
    );
    _mediaResolver = LlmMediaInputResolver(
      visionCapabilityResolver: effectiveVisionCapabilityResolver,
      mediaBlobStore: mediaBlobStore,
      contextIdProvider: contextIdProvider,
    );
    _invoker = LlmQueuedRetryInvoker(
      router: router,
      redactor: auditLogger.redactor,
      cacheMissMonitor: effectiveCacheMissMonitor,
      executionQueue: effectiveExecutionQueue,
      retryPolicy: retryPolicy,
      onRetry: onRetry,
      retrySleep: retrySleep,
      onStreamEvent: onStreamEvent,
      onProcessStreamEvent: onProcessStreamEvent,
    );
  }

  /// Maximum length (chars) for a single [LlmHookAppendTailNote] contribution ([D-2907]).
  static const int maxTailNoteChars = 2048;

  /// Maximum cumulative length (chars) across all [LlmHookAppendTailNote] contributions in one request ([D-2907]).
  static const int maxTotalTailNoteChars = 4096;

  /// Maximum length (chars) for a redacted hook exception summary in audit records ([D-2906]).
  static const int maxHookExceptionReasonChars = 256;

  static const String _truncationSuffix = '...[truncated]';

  final LlmRouter router;
  final AuditLogger auditLogger;
  final CanonicalIrProjector projector;
  final LlmStreamObserver? onStreamEvent;
  final LlmPidStreamObserver? onProcessStreamEvent;
  final ContextWindowSource? contextWindowSource;
  final PageFreshnessChecker? freshnessChecker;
  final ContextPager effectivePager;
  final PagingReportObserver? onPagingReport;
  final List<LlmHook> effectiveLlmHooks;
  final HookErrorCallback? onHookError;
  final ProviderExecutionQueue? effectiveExecutionQueue;
  final PromptCacheMissMonitor effectiveCacheMissMonitor;
  final LlmRetryPolicy retryPolicy;
  final LlmRetryObserver? onRetry;
  final Future<void> Function(Duration delay)? retrySleep;
  final MediaBlobStore? mediaBlobStore;
  final String Function()? contextIdProvider;
  final VisionCapabilityResolver effectiveVisionCapabilityResolver;

  late final LlmContextFramePreparer _framePreparer;
  late final LlmMediaInputResolver _mediaResolver;
  late final LlmQueuedRetryInvoker _invoker;

  int _llmSeqCounter = 0;

  /// Builds the `sys_llm_chat` [SyscallDefinition] backed by this executor.
  SyscallDefinition buildDefinition() {
    return SyscallDefinition(
      name: 'sys_llm_chat',
      requiredRight: CapRight.llmInfer,
      kind: 'other',
      applyIoCap: false,
      validateArgs: validateArgs,
      evaluatePolicy: (_, _) async => RingDecision.allow,
      handler: execute,
    );
  }

  /// Step 1a: Validates `sys_llm_chat` arguments before any side effects.
  SyscallError? validateArgs(Map<String, dynamic> args) {
    final rawModel = args['model'];
    if (rawModel is! String || rawModel.trim().isEmpty) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'MISSING_MODEL',
        message: 'sys_llm_chat requires a non-empty "model" string.',
        recoverable: true,
      );
    }
    final parsed = ModelIdentifier.parse(rawModel);
    if (!parsed.ok) {
      return parsed.error;
    }
    final turnIndex = args['turnIndex'];
    if (turnIndex != null && (turnIndex is! int || turnIndex < 0)) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_TURN_INDEX',
        message: 'turnIndex must be a non-negative integer.',
        recoverable: true,
      );
    }
    final effortRes = ReasoningEffort.parseOptional(
      args['reasoningEffort'],
      fieldName: 'reasoningEffort',
    );
    if (!effortRes.ok) {
      return effortRes.error;
    }
    return null;
  }

  /// Executes the full `sys_llm_chat` syscall pipeline with single terminal audit emission ([D-1909]).
  Future<SyscallResult<Map<String, dynamic>>> execute(
    SyscallExecutionContext execContext,
  ) async {
    // Step 1: Parse validated arguments (pre-audit rejection on invalid args).
    final parsedResult = _parseInvocationArgs(execContext);
    if (!parsedResult.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(parsedResult.error!);
    }
    final parsed = parsedResult.value!;
    final pcb = execContext.pcb;
    final pid = pcb.pid;
    final isModelSwitch = _framePreparer.isModelSwitch(pid, parsed.model);

    CaseAPageDeltaTransaction? caseATx;
    LlmUsageTelemetry? completedUsage;
    var completedUncachedPromptTokens = 0;
    var completedBaselineEstimatedTokens = 0;
    var usageRecorded = false;
    final auditState = _LlmAuditAttemptState(
      execContext: execContext,
      parsed: parsed,
    );

    try {
      // Stage 1 preflight vision capability check before paging/eviction or HTTP ([D-1712]).
      final activeStepImages = pcb.memory.ephemeralSegment.activeProjectedImages;
      final visionPreflight = await _mediaResolver.checkVisionPreflight(
        model: parsed.model,
        activeStepImages: activeStepImages,
        cancelToken: execContext.context.cancelToken,
      );
      if (!visionPreflight.ok) {
        final err = visionPreflight.error!;
        if (visionPreflight.shouldEmitAudit) {
          auditState
            ..llmSeq = ++_llmSeqCounter
            ..ok = false
            ..errorCode = err.code.codeName
            ..durationMs = 0
            ..paging = LlmPagingTelemetrySnapshot.fromState(memory: pcb.memory)
            ..requestDebug =
                LlmMediaInputResolver.buildImageMetaDebug(activeStepImages);
        }
        return SyscallResult<Map<String, dynamic>>.failure(err);
      }
      final preflightVisionCapability = visionPreflight.capability;

      // Step 2: Validate maxContextTokens cap and resolve effective context window.
      final windowResult = await _framePreparer.resolveContextWindow(
        pcb: pcb,
        model: parsed.model,
        maxTokens: parsed.maxTokens,
        isModelSwitch: isModelSwitch,
      );
      if (!windowResult.ok) {
        return SyscallResult<Map<String, dynamic>>.failure(windowResult.error!);
      }
      final windowSpec = windowResult.value;

      // Step 3: Refresh freshness, perform Dynamic Frame Resizing + Dirty Swap, and project prompt.
      final frame = await _framePreparer.prepareFrame(
        execContext: execContext,
        model: parsed.model,
        windowSpec: windowSpec,
        maxTokens: parsed.maxTokens,
        isModelSwitch: isModelSwitch,
      );
      if (!frame.ok) {
        final err = frame.error!;
        auditState
          ..llmSeq = ++_llmSeqCounter
          ..ok = false
          ..errorCode = err.code.codeName
          ..durationMs = 0
          ..paging = LlmPagingTelemetrySnapshot.fromState(
            memory: pcb.memory,
            windowSpec: windowSpec,
            pagingReport: frame.pagingReport,
          );
        return SyscallResult<Map<String, dynamic>>.failure(err);
      }

      auditState
        ..llmSeq = ++_llmSeqCounter
        ..paging = LlmPagingTelemetrySnapshot.fromState(
          memory: pcb.memory,
          windowSpec: windowSpec,
          pagingReport: frame.pagingReport,
        );
      caseATx = frame.caseATx;

      // Step 4: Execute beforeLlmRequest hooks in FIFO order.
      final beforeOutcome = await _runBeforeLlmHooks(
        execContext: execContext,
        parsed: parsed,
        initialProjected: frame.projected!,
        interventions: auditState.hookInterventions,
      );
      if (beforeOutcome.isBlocked) {
        final err = beforeOutcome.blockedError!;
        final blockedImages =
            LlmMediaInputResolver.collectProjectedImages(beforeOutcome.projected);
        auditState
          ..ok = false
          ..errorCode = err.code.codeName
          ..durationMs = 0
          ..requestDebug = _buildRequestDebug(
            beforeOutcome.projected,
            blockedImages,
            blockedByHook: beforeOutcome.blockedByHookName,
          );
        return SyscallResult<Map<String, dynamic>>.failure(err);
      }
      final projected = beforeOutcome.projected;
      final projectedImages =
          LlmMediaInputResolver.collectProjectedImages(projected);

      // Step 5: Resolve projected image blobs strictly in memory immediately before dispatch ([D-1705]).
      final mediaRes = await _mediaResolver.resolveMediaBlobs(
        pcb: pcb,
        sessionId: execContext.context.sessionId,
        projectedImages: projectedImages,
      );
      if (!mediaRes.ok) {
        final err = mediaRes.error!;
        auditState
          ..ok = false
          ..errorCode = err.code.codeName
          ..durationMs = 0
          ..requestDebug = _buildRequestDebug(projected, projectedImages);
        return SyscallResult<Map<String, dynamic>>.failure(err);
      }
      final resolvedImages = mediaRes.value!;

      // Step 6: Execute driver under ProviderExecutionQueue permit and observe cache miss warnings.
      final chatRequest = LlmChatRequest(
        sessionId: execContext.context.sessionId,
        sessionUuid: parsed.sessionUuid,
        model: parsed.model,
        prompt: projected,
        turnIndex: parsed.turnIndex,
        temperature: parsed.temperature,
        maxTokens: parsed.maxTokens,
        stream: parsed.stream,
        reasoningEffort: parsed.reasoningEffort,
        resolvedImages: resolvedImages,
        preflightVisionCapability: preflightVisionCapability,
      );
      final invokeOutcome = await _invoker.invokeWithQueue(
        execContext: execContext,
        turnIndex: parsed.turnIndex,
        chatRequest: chatRequest,
      );
      if (!invokeOutcome.ok) {
        final err = invokeOutcome.error!;
        auditState
          ..ok = false
          ..errorCode = err.code.codeName
          ..durationMs = invokeOutcome.durationMs
          ..requestDebug = invokeOutcome.includeRequestDebug
              ? _buildRequestDebug(projected, projectedImages)
              : null
          ..responseDebug = invokeOutcome.retryAttempts > 0
              ? <String, dynamic>{
                  'retryAttempts': invokeOutcome.retryAttempts,
                }
              : null;
        return SyscallResult<Map<String, dynamic>>.failure(err);
      }

      final doneResponse = invokeOutcome.response!;
      final usage = doneResponse.usage;
      final uncachedPromptTokens = _computeUncachedPromptTokens(usage);
      completedUsage = usage;
      completedUncachedPromptTokens = uncachedPromptTokens;
      completedBaselineEstimatedTokens = frame.baselineEstimatedTokens;

      // Pre-populate usage/endpoint telemetry immediately after Step 6 so even
      // an unexpected exception in Steps 7-8 preserves full audit accuracy ([D-2906]).
      auditState
        ..endpoint = doneResponse.endpoint
        ..usage = usage
        ..durationMs = usage.durationMs
        ..toolCallsCount = doneResponse.toolCalls.length
        ..requestDebug = _buildRequestDebug(projected, projectedImages);

      // Step 7: Execute afterLlmResponse hooks in FIFO order.
      final afterOutcome = await _runAfterLlmHooks(
        execContext: execContext,
        parsed: parsed,
        projected: projected,
        doneResponse: doneResponse,
        interventions: auditState.hookInterventions,
      );
      if (afterOutcome.isBlocked) {
        // Record actual token/cost consumption even when response is blocked (anti quota-evasion).
        _recordUsageAndAnchor(
          pcb: pcb,
          model: parsed.model,
          usage: usage,
          uncachedPromptTokens: uncachedPromptTokens,
          baselineEstimatedTokens: frame.baselineEstimatedTokens,
        );
        usageRecorded = true;
        final err = afterOutcome.blockedError!;
        auditState
          ..ok = false
          ..errorCode = err.code.codeName
          ..endpoint = afterOutcome.response.endpoint
          ..usage = usage
          ..durationMs = usage.durationMs
          ..toolCallsCount = afterOutcome.response.toolCalls.length
          ..requestDebug = _buildRequestDebug(projected, projectedImages)
          ..responseDebug = <String, dynamic>{
            'finishReason': afterOutcome.response.finishReason,
            'blockedByHook': afterOutcome.blockedByHookName,
          };
        return SyscallResult<Map<String, dynamic>>.failure(err);
      }

      final effectiveResponse = afterOutcome.response;

      // Step 8: Commit Case A states, record quota & anchor, refresh Ollama /api/ps.
      caseATx?.commit();
      _recordUsageAndAnchor(
        pcb: pcb,
        model: parsed.model,
        usage: usage,
        uncachedPromptTokens: uncachedPromptTokens,
        baselineEstimatedTokens: frame.baselineEstimatedTokens,
      );
      usageRecorded = true;
      await _framePreparer.syncPostLoadLocalOllamaWindow(
        pid: pid,
        model: parsed.model,
        windowSpec: windowSpec,
      );

      auditState
        ..ok = true
        ..endpoint = effectiveResponse.endpoint
        ..usage = usage
        ..durationMs = usage.durationMs
        ..toolCallsCount = effectiveResponse.toolCalls.length
        ..requestDebug = _buildRequestDebug(projected, projectedImages)
        ..responseDebug = <String, dynamic>{
          'finishReason': effectiveResponse.finishReason,
          'thoughtChars': effectiveResponse.thoughtText?.length ?? 0,
          'textChars': effectiveResponse.content.length,
          if (invokeOutcome.retryAttempts > 0)
            'retryAttempts': invokeOutcome.retryAttempts,
        };

      return SyscallResult<Map<String, dynamic>>.success(
        _buildSuccessPayload(
          model: parsed.model,
          response: effectiveResponse,
          usage: usage,
          uncachedPromptTokens: uncachedPromptTokens,
          pagingReport: frame.pagingReport,
        ),
      );
    } finally {
      if (completedUsage != null && !usageRecorded) {
        _recordUsageAndAnchor(
          pcb: pcb,
          model: parsed.model,
          usage: completedUsage,
          uncachedPromptTokens: completedUncachedPromptTokens,
          baselineEstimatedTokens: completedBaselineEstimatedTokens,
        );
        usageRecorded = true;
      }
      caseATx?.disposeRollbackIfUncommitted();
      if (auditState.shouldEmit) {
        await _emitTerminalLlmIoAudit(auditState);
      }
    }
  }

  SyscallResult<_ParsedLlmChatArgs> _parseInvocationArgs(
    SyscallExecutionContext execContext,
  ) {
    final args = execContext.args;
    final modelResult = ModelIdentifier.parse(args['model'] as String);
    if (!modelResult.ok) {
      return SyscallResult<_ParsedLlmChatArgs>.failure(modelResult.error!);
    }
    final effortResult = ReasoningEffort.parseOptional(
      args['reasoningEffort'],
      fieldName: 'reasoningEffort',
    );
    if (!effortResult.ok) {
      return SyscallResult<_ParsedLlmChatArgs>.failure(effortResult.error!);
    }
    return SyscallResult<_ParsedLlmChatArgs>.success(
      _ParsedLlmChatArgs(
        model: modelResult.value!,
        reasoningEffort: effortResult.value!.effort,
        turnIndex: (args['turnIndex'] as int?) ?? 0,
        sessionUuid:
            (args['sessionUuid'] as String?) ?? execContext.context.sessionId,
        stream: (args['stream'] as bool?) ?? true,
        temperature: (args['temperature'] as num?)?.toDouble(),
        maxTokens: (args['maxTokens'] as num?)?.toInt(),
      ),
    );
  }

  Future<_BeforeHookOutcome> _runBeforeLlmHooks({
    required SyscallExecutionContext execContext,
    required _ParsedLlmChatArgs parsed,
    required ProjectedPrompt initialProjected,
    required List<HookInterventionRecord> interventions,
  }) async {
    var projected = initialProjected;
    if (effectiveLlmHooks.isEmpty) {
      return _BeforeHookOutcome(projected: projected);
    }
    final pcb = execContext.pcb;
    var appendedTailNoteChars = 0;
    for (final hook in effectiveLlmHooks) {
      final serviceId = resolveHookServiceId(hook);
      final hookCtx = LlmHookContext(
        pid: pcb.pid,
        ring: pcb.ring,
        sessionId: execContext.context.sessionId,
        turnIndex: parsed.turnIndex,
        model: parsed.model,
        prompt: projected,
        reasoningEffort: parsed.reasoningEffort,
      );
      final LlmHookBeforeResult beforeRes;
      try {
        beforeRes = await hook.beforeLlmRequest(hookCtx);
      } on Object catch (e, st) {
        final reasonSummary = _formatRedactedHookException(e);
        interventions.add(
          HookInterventionRecord(
            hookName: hook.name,
            serviceId: serviceId,
            hookPoint: 'beforeLlmRequest',
            action: 'error_fail_closed',
            reason: reasonSummary,
          ),
        );
        _notifyHookError(
          hookName: hook.name,
          serviceId: serviceId,
          hookPoint: 'beforeLlmRequest',
          failClosed: true,
          error: e,
          stackTrace: st,
        );
        final err = SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'HOOK_ERROR',
          message: auditLogger.redactor.redactString(
            'LlmHook "${hook.name}" failed with an unhandled exception at beforeLlmRequest: $e',
          ),
          recoverable: false,
          details: <String, dynamic>{
            'hookName': hook.name,
            'serviceId': ?serviceId,
            'hookPoint': 'beforeLlmRequest',
            'errorType': e.runtimeType.toString(),
          },
        );
        return _BeforeHookOutcome(
          projected: projected,
          blockedError: err,
          blockedByHookName: hook.name,
        );
      }
      switch (beforeRes) {
        case LlmHookAllow():
          break;
        case LlmHookAppendTailNote(:final note):
          final redacted = auditLogger.redactor.redactString(note).trim();
          if (redacted.isEmpty) {
            break;
          }
          final remainingBudget = maxTotalTailNoteChars - appendedTailNoteChars;
          if (remainingBudget <= 0) {
            break;
          }
          var effectiveNote = _truncateDeterministic(
            redacted,
            maxTailNoteChars,
          );
          if (effectiveNote.length > remainingBudget) {
            effectiveNote = _truncateDeterministic(
              effectiveNote,
              remainingBudget,
            );
          }
          if (effectiveNote.isEmpty) {
            break;
          }
          projected = _appendEphemeralTailNote(projected, effectiveNote);
          appendedTailNoteChars += effectiveNote.length;
          interventions.add(
            HookInterventionRecord(
              hookName: hook.name,
              serviceId: serviceId,
              hookPoint: 'beforeLlmRequest',
              action: 'append_tail_note',
            ),
          );
        case LlmHookBlock(:final reason, :final message, :final hint):
          interventions.add(
            HookInterventionRecord(
              hookName: hook.name,
              serviceId: serviceId,
              hookPoint: 'beforeLlmRequest',
              action: 'block',
              reason: reason,
            ),
          );
          final err = SyscallError(
            code: SyscallErrorCode.eperm,
            reason: 'HOOK_BLOCKED',
            message: auditLogger.redactor.redactString(message),
            recoverable: true,
            hint: hint == null ? null : auditLogger.redactor.redactString(hint),
            details: <String, dynamic>{
              'hookName': hook.name,
              'serviceId': ?serviceId,
              'blockReason': reason,
              'hookPoint': 'beforeLlmRequest',
            },
          );
          return _BeforeHookOutcome(
            projected: projected,
            blockedError: err,
            blockedByHookName: hook.name,
          );
      }
    }
    return _BeforeHookOutcome(projected: projected);
  }

  Future<_AfterHookOutcome> _runAfterLlmHooks({
    required SyscallExecutionContext execContext,
    required _ParsedLlmChatArgs parsed,
    required ProjectedPrompt projected,
    required LlmChatResponse doneResponse,
    required List<HookInterventionRecord> interventions,
  }) async {
    var effectiveResponse = doneResponse;
    if (effectiveLlmHooks.isEmpty) {
      return _AfterHookOutcome(response: effectiveResponse);
    }
    final pcb = execContext.pcb;
    final usage = doneResponse.usage;
    final afterHookCtx = LlmHookContext(
      pid: pcb.pid,
      ring: pcb.ring,
      sessionId: execContext.context.sessionId,
      turnIndex: parsed.turnIndex,
      model: parsed.model,
      prompt: projected,
      reasoningEffort: parsed.reasoningEffort,
    );
    for (final hook in effectiveLlmHooks) {
      final serviceId = resolveHookServiceId(hook);
      final LlmHookAfterResult afterRes;
      try {
        afterRes = await hook.afterLlmResponse(
          afterHookCtx,
          effectiveResponse,
        );
      } on Object catch (e, st) {
        interventions.add(
          HookInterventionRecord(
            hookName: hook.name,
            serviceId: serviceId,
            hookPoint: 'afterLlmResponse',
            action: 'error_fail_open',
            reason: _formatRedactedHookException(e),
          ),
        );
        _notifyHookError(
          hookName: hook.name,
          serviceId: serviceId,
          hookPoint: 'afterLlmResponse',
          failClosed: false,
          error: e,
          stackTrace: st,
        );
        continue;
      }
      switch (afterRes) {
        case LlmHookAfterKeep():
          break;
        case LlmHookAfterReplaceText(:final content):
          effectiveResponse = LlmChatResponse(
            content: content,
            thoughtText: effectiveResponse.thoughtText,
            rawReasoningDetails: effectiveResponse.rawReasoningDetails,
            toolCalls: effectiveResponse.toolCalls,
            usage: usage,
            finishReason: effectiveResponse.finishReason,
            endpoint: effectiveResponse.endpoint,
          );
          interventions.add(
            HookInterventionRecord(
              hookName: hook.name,
              serviceId: serviceId,
              hookPoint: 'afterLlmResponse',
              action: 'replace_text',
            ),
          );
        case LlmHookAfterBlock(:final reason, :final message, :final hint):
          interventions.add(
            HookInterventionRecord(
              hookName: hook.name,
              serviceId: serviceId,
              hookPoint: 'afterLlmResponse',
              action: 'block',
              reason: reason,
            ),
          );
          final err = SyscallError(
            code: SyscallErrorCode.eperm,
            reason: 'HOOK_BLOCKED',
            message: auditLogger.redactor.redactString(message),
            recoverable: true,
            hint: hint == null ? null : auditLogger.redactor.redactString(hint),
            details: <String, dynamic>{
              'hookName': hook.name,
              'serviceId': ?serviceId,
              'blockReason': reason,
              'hookPoint': 'afterLlmResponse',
            },
          );
          return _AfterHookOutcome(
            response: effectiveResponse,
            blockedError: err,
            blockedByHookName: hook.name,
          );
      }
    }
    return _AfterHookOutcome(response: effectiveResponse);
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
      // Never let hook error observers break executor flow ([D-2906]).
    }
  }

  String _formatRedactedHookException(Object error) {
    final redacted = auditLogger.redactor.redactString(
      '${error.runtimeType}: $error',
    );
    return _truncateDeterministic(redacted, maxHookExceptionReasonChars);
  }

  static String _truncateDeterministic(String text, int maxChars) {
    if (maxChars <= 0) return '';
    if (text.length <= maxChars) return text;
    if (maxChars <= _truncationSuffix.length) {
      return text.substring(0, maxChars);
    }
    return '${text.substring(0, maxChars - _truncationSuffix.length)}$_truncationSuffix';
  }

  void _recordUsageAndAnchor({
    required ProcessControlBlock pcb,
    required ModelIdentifier model,
    required LlmUsageTelemetry usage,
    required int uncachedPromptTokens,
    required int baselineEstimatedTokens,
  }) {
    pcb.quotaUsage.recordUsage(
      tokens: usage.totalTokens,
      uncachedPromptTokens: uncachedPromptTokens,
      costMicroUsd: usage.costMicroUsd ?? 0,
    );
    if (usage.promptTokens > 0) {
      pcb.memory.recordActualPromptTokensAnchor(
        model: model,
        actualPromptTokens: usage.promptTokens,
        estimatedBaselineTokens: baselineEstimatedTokens,
      );
    }
  }

  ReasoningEffortWireResolution _resolveAuditReasoningWire(
    ModelIdentifier model,
    ReasoningEffort? reasoningEffort,
  ) {
    return router.resolveReasoningEffortStatic(model, reasoningEffort);
  }

  /// Single terminal `LlmIoAuditRecord` emitter invoked exclusively from `execute`'s `finally` block ([D-1306], [D-1909]).
  Future<void> _emitTerminalLlmIoAudit(_LlmAuditAttemptState state) {
    final execContext = state.execContext;
    final parsed = state.parsed;
    final paging = state.paging!;
    final usage = state.usage;
    final pcb = execContext.pcb;
    final wireRes = _resolveAuditReasoningWire(
      parsed.model,
      parsed.reasoningEffort,
    );
    return auditLogger.logLlmIo(
      LlmIoAuditRecord(
        seq: state.llmSeq!,
        turnIndex: parsed.turnIndex,
        timestamp: DateTime.now().toUtc(),
        sessionId: execContext.context.sessionId,
        pid: pcb.pid,
        parentPid: pcb.parentPid,
        processName: pcb.name,
        ring: pcb.ring,
        provider: parsed.model.provider.id,
        model: parsed.model.modelName,
        endpoint: state.endpoint,
        ok: state.ok,
        errorCode: state.errorCode,
        promptTokens: usage?.promptTokens ?? 0,
        completionTokens: usage?.completionTokens ?? 0,
        totalTokens: usage?.totalTokens ?? 0,
        cachedTokens: usage?.cachedTokens,
        cacheWriteTokens: usage?.cacheWriteTokens,
        cacheHitRate: usage?.cacheHitRate,
        costMicroUsd: usage?.costMicroUsd,
        ttftMs: usage?.ttftMs,
        durationMs: state.durationMs,
        toolCallsCount: state.toolCallsCount,
        effectiveWindowTokens: paging.effectiveWindowTokens,
        evictedPagesInStep: paging.evictedPagesInStep,
        residentCleanPages: paging.residentCleanPages,
        evictedCleanPages: paging.evictedCleanPages,
        stalePagesCount: paging.stalePagesCount,
        swappedDirtyPagesInStep: paging.swappedDirtyPagesInStep,
        swappedDirtyPagesTotal: paging.swappedDirtyPagesTotal,
        swappedTurnGroupsInStep: paging.swappedTurnGroupsInStep,
        dirtySwapSkippedReason: paging.dirtySwapSkippedReason,
        requestedReasoningEffort: wireRes.requested?.wireValue,
        effectiveReasoningEffort: wireRes.auditEffectiveValue,
        reasoningEffortShifted:
            wireRes.requested == null ? null : wireRes.shifted,
        cacheMissWarning: usage?.cacheMissWarning,
        requestDebug: state.requestDebug,
        responseDebug: state.responseDebug,
        hookInterventions: state.hookInterventions.isEmpty
            ? null
            : List<HookInterventionRecord>.unmodifiable(
                state.hookInterventions,
              ),
      ),
    );
  }

  Map<String, dynamic> _buildSuccessPayload({
    required ModelIdentifier model,
    required LlmChatResponse response,
    required LlmUsageTelemetry usage,
    required int uncachedPromptTokens,
    required ContextPagingReport? pagingReport,
  }) {
    return <String, dynamic>{
      'provider': model.provider.id,
      'model': model.modelName,
      'canonicalModel': model.canonicalId,
      'endpoint': response.endpoint,
      'content': response.content,
      'thoughtText': response.thoughtText,
      'rawReasoningDetails': response.rawReasoningDetails,
      'finishReason': response.finishReason,
      'toolCalls': response.toolCalls
          .map(
            (tc) => <String, dynamic>{
              'id': tc.id,
              'name': tc.name,
              'arguments': tc.arguments,
            },
          )
          .toList(growable: false),
      'usage': <String, dynamic>{
        'promptTokens': usage.promptTokens,
        'completionTokens': usage.completionTokens,
        'totalTokens': usage.totalTokens,
        'cachedTokens': usage.cachedTokens,
        'uncachedPromptTokens': uncachedPromptTokens,
        'cacheWriteTokens': usage.cacheWriteTokens,
        'cacheHitRate': usage.cacheHitRate,
        'costMicroUsd': usage.costMicroUsd,
        'cacheDiscountUsd': usage.cacheDiscountUsd,
        'ttftMs': usage.ttftMs,
        'durationMs': usage.durationMs,
        if (usage.cacheMissWarning != null)
          'cacheMissWarning': usage.cacheMissWarning!.toJson(),
      },
      if (pagingReport != null)
        'paging': <String, dynamic>{
          'effectiveWindowTokens': pagingReport.effectiveWindowTokens,
          'effectiveInputBudget': pagingReport.effectiveInputBudget,
          'evictedPagesInStep': pagingReport.evictedPagesInStep,
          'residentCleanPages': pagingReport.residentCleanPages,
          'evictedCleanPages': pagingReport.evictedCleanPages,
          'stalePagesCount': pagingReport.stalePagesCount,
          'swappedDirtyPagesInStep': pagingReport.swappedDirtyPagesInStep,
          'swappedDirtyPagesTotal': pagingReport.swappedDirtyPagesTotal,
          'swappedTurnGroupsInStep': pagingReport.swappedTurnGroupsInStep,
          if (pagingReport.dirtySwapSkippedReason != null)
            'dirtySwapSkippedReason': pagingReport.dirtySwapSkippedReason,
        },
    };
  }

  static int _computeUncachedPromptTokens(LlmUsageTelemetry usage) {
    final rawCached = usage.cachedTokens ?? 0;
    final safeCached = rawCached < 0 ? 0 : rawCached;
    return usage.promptTokens > safeCached ? usage.promptTokens - safeCached : 0;
  }

  static ProjectedPrompt _appendEphemeralTailNote(
    ProjectedPrompt prompt,
    String note,
  ) {
    final trimmed = note.trim();
    if (trimmed.isEmpty) {
      return prompt;
    }

    final updatedMessages = List<ProjectedMessage>.from(prompt.messages);
    if (updatedMessages.isNotEmpty && updatedMessages.last.segmentIndex == 2) {
      final existingTail = updatedMessages.last;
      final combined = existingTail.content.isEmpty
          ? trimmed
          : '${existingTail.content}\n\n$trimmed';
      updatedMessages[updatedMessages.length - 1] = ProjectedMessage(
        role: existingTail.role,
        content: combined,
        images: existingTail.images,
        segmentIndex: 2,
      );
    } else {
      updatedMessages.add(
        ProjectedMessage(
          role: ProjectedRole.user,
          content: trimmed,
          segmentIndex: 2,
        ),
      );
    }

    return ProjectedPrompt(
      messages: updatedMessages,
      tools: prompt.tools,
    );
  }

  static Map<String, dynamic> _buildRequestDebug(
    ProjectedPrompt projected,
    List<ImageAttachmentRef> projectedImages, {
    String? blockedByHook,
  }) {
    final debug = <String, dynamic>{
      'messageCount': projected.messages.length,
      'toolsCount': projected.tools.length,
      'blockedByHook': ?blockedByHook,
    };
    if (projectedImages.isNotEmpty) {
      debug.addAll(LlmMediaInputResolver.buildImageMetaDebug(projectedImages));
    }
    return debug;
  }
}

/// Builds the kernel `sys_llm_chat` [SyscallDefinition] wired to [router], [auditLogger],
/// [contextWindowSource], [freshnessChecker], [contextPager], and [llmHooks]
/// ([D-002], [D-007], [D-010], [D-203], [D-207]..[D-209], [D-215], [D-220], [D-1306], [D-1705], [D-1712], [D-1909]).
SyscallDefinition buildLlmChatSyscallDefinition({
  required LlmRouter router,
  required AuditLogger auditLogger,
  CanonicalIrProjector projector = const CanonicalIrProjector(),
  LlmStreamObserver? onStreamEvent,
  LlmPidStreamObserver? onProcessStreamEvent,
  ContextWindowSource? contextWindowSource,
  PageFreshnessChecker? freshnessChecker,
  ContextPager contextPager = const ContextPager(),
  DirtySwapBackend? dirtySwapBackend,
  PagingReportObserver? onPagingReport,
  List<LlmHook> llmHooks = const <LlmHook>[],
  HookErrorCallback? onHookError,
  ProviderExecutionQueue? executionQueue,
  PromptCacheMissMonitor? cacheMissMonitor,
  LlmRetryPolicy retryPolicy = const LlmRetryPolicy(),
  LlmRetryObserver? onRetry,
  Future<void> Function(Duration delay)? retrySleep,
  MediaBlobStore? mediaBlobStore,
  String Function()? contextIdProvider,
  VisionCapabilityResolver? visionCapabilityResolver,
}) {
  return LlmChatSyscallExecutor(
    router: router,
    auditLogger: auditLogger,
    projector: projector,
    onStreamEvent: onStreamEvent,
    onProcessStreamEvent: onProcessStreamEvent,
    contextWindowSource: contextWindowSource,
    freshnessChecker: freshnessChecker,
    contextPager: contextPager,
    dirtySwapBackend: dirtySwapBackend,
    onPagingReport: onPagingReport,
    llmHooks: llmHooks,
    onHookError: onHookError,
    executionQueue: executionQueue,
    cacheMissMonitor: cacheMissMonitor,
    retryPolicy: retryPolicy,
    onRetry: onRetry,
    retrySleep: retrySleep,
    mediaBlobStore: mediaBlobStore,
    contextIdProvider: contextIdProvider,
    visionCapabilityResolver: visionCapabilityResolver,
  ).buildDefinition();
}
