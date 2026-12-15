import 'dart:async';
import 'dart:typed_data';

import 'package:agent_kernel/agent_kernel.dart';

import 'context_window_resolver.dart';
import 'llm_retry_policy.dart';
import 'llm_router.dart';
import 'provider_execution_queue.dart';
import 'reasoning_effort_mapper.dart';
import 'vision_capability_resolver.dart';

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

/// Callback notified of pre-inference [ContextPagingReport] telemetry (`[D-207]`, `[D-209]`).
typedef PagingReportObserver = void Function(
  ContextPagingReport report, {
  Pid pid,
});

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

final class _PagingTelemetrySnapshot {
  const _PagingTelemetrySnapshot({
    required this.effectiveWindowTokens,
    required this.evictedPagesInStep,
    required this.residentCleanPages,
    required this.evictedCleanPages,
    required this.stalePagesCount,
    required this.swappedDirtyPagesInStep,
    required this.swappedDirtyPagesTotal,
    required this.swappedTurnGroupsInStep,
  });

  factory _PagingTelemetrySnapshot.fromState({
    required VirtualContextMemory memory,
    ContextWindowSpec? windowSpec,
    ContextPagingReport? pagingReport,
  }) {
    return _PagingTelemetrySnapshot(
      effectiveWindowTokens:
          pagingReport?.effectiveWindowTokens ?? windowSpec?.contextWindowTokens,
      evictedPagesInStep: pagingReport?.evictedPagesInStep ?? 0,
      residentCleanPages: pagingReport?.residentCleanPages ??
          memory.pageTable.residentCleanPagesCount,
      evictedCleanPages: pagingReport?.evictedCleanPages ??
          memory.pageTable.evictedCleanPagesCount,
      stalePagesCount:
          pagingReport?.stalePagesCount ?? memory.pageTable.stalePagesCount,
      swappedDirtyPagesInStep: pagingReport?.swappedDirtyPagesInStep ?? 0,
      swappedDirtyPagesTotal: pagingReport?.swappedDirtyPagesTotal ??
          memory.pageTable.swappedDirtyPagesTotal,
      swappedTurnGroupsInStep: pagingReport?.swappedTurnGroupsInStep ?? 0,
    );
  }

  final int? effectiveWindowTokens;
  final int evictedPagesInStep;
  final int residentCleanPages;
  final int evictedCleanPages;
  final int stalePagesCount;
  final int swappedDirtyPagesInStep;
  final int swappedDirtyPagesTotal;
  final int swappedTurnGroupsInStep;
}

final class _CaseAPageDeltaGuard {
  _CaseAPageDeltaGuard({
    required this.memory,
    required this.pager,
    required this.prevDynamicContextSummary,
    required this.pendingNextStates,
  }) : _mutated = true;

  final VirtualContextMemory memory;
  final ContextPager pager;
  final String? prevDynamicContextSummary;
  final Map<String, ({bool resident, PageFreshnessStatus freshness})>
      pendingNextStates;
  bool _mutated;

  void rollback() {
    if (_mutated) {
      memory.ephemeralSegment.dynamicContextSummary = prevDynamicContextSummary;
      _mutated = false;
    }
  }

  void commit() {
    pager.commitNotifiedPageDirectoryStates(memory, pendingNextStates);
    _mutated = false;
  }
}

final class _PreparedFrameResult {
  const _PreparedFrameResult({
    this.error,
    this.pagingReport,
    this.caseAGuard,
    this.baselineEstimatedTokens = 0,
    this.projected,
  });

  final SyscallError? error;
  final ContextPagingReport? pagingReport;
  final _CaseAPageDeltaGuard? caseAGuard;
  final int baselineEstimatedTokens;
  final ProjectedPrompt? projected;

  bool get ok => error == null;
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

final class _DriverInvokeOutcome {
  const _DriverInvokeOutcome({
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

/// Structured executor for the kernel `sys_llm_chat` syscall pipeline ([D-1306]).
///
/// Decomposes the 8-stage execution flow into named methods and consolidates
/// all 6 `LlmIoAuditRecord` paths into a single audit builder:
/// 1. Argument validation & parsing (`validateArgs` / `_parseInvocationArgs`)
/// 2. Effective context window resolution (`_resolveContextWindow`)
/// 3. Context paging, freshness check, Dirty Swap, and prompt projection (`_prepareContextFrame`)
/// 4. Pre-LLM hooks (`_runBeforeLlmHooks`)
/// 5. Static wire reasoning-effort resolution for audit telemetry (`_resolveAuditReasoningWire`)
/// 6. Priority-queued driver streaming & cache-miss monitoring (`_invokeDriverWithQueue`)
/// 7. Post-LLM hooks & anti-quota-evasion accounting (`_runAfterLlmHooks`)
/// 8. Quota accounting, post-load `/api/ps` sync, and unified `LlmIoAuditRecord` logging (`_logLlmIoAudit`)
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
                : contextPager;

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
  final ProviderExecutionQueue? effectiveExecutionQueue;
  final PromptCacheMissMonitor effectiveCacheMissMonitor;
  final LlmRetryPolicy retryPolicy;
  final LlmRetryObserver? onRetry;
  final Future<void> Function(Duration delay)? retrySleep;
  final MediaBlobStore? mediaBlobStore;
  final String Function()? contextIdProvider;
  final VisionCapabilityResolver effectiveVisionCapabilityResolver;

  int _llmSeqCounter = 0;
  final Map<Pid, ModelIdentifier> _lastModelByPid = <Pid, ModelIdentifier>{};
  final Map<Pid, ContextWindowSpec> _lastWindowSpecByPid =
      <Pid, ContextWindowSpec>{};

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

  /// Executes the full 8-stage `sys_llm_chat` syscall pipeline.
  Future<SyscallResult<Map<String, dynamic>>> execute(
    SyscallExecutionContext execContext,
  ) async {
    // Step 1: Parse validated arguments.
    final parsedResult = _parseInvocationArgs(execContext);
    if (!parsedResult.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(parsedResult.error!);
    }
    final parsed = parsedResult.value!;
    final pcb = execContext.pcb;
    final pid = pcb.pid;
    final prevModel = _lastModelByPid[pid];
    final isModelSwitch = prevModel != null && prevModel != parsed.model;
    final prevWindowSpec = _lastWindowSpecByPid[pid];

    // Stage 1 preflight vision capability check before any paging/eviction or HTTP ([D-1712]).
    var preflightVisionCapability = VisionCapability.unknown;
    final activeStepImages = pcb.memory.ephemeralSegment.activeProjectedImages;
    if (activeStepImages.isNotEmpty) {
      try {
        preflightVisionCapability =
            await effectiveVisionCapabilityResolver.resolve(
          parsed.model,
          cancelToken: execContext.context.cancelToken,
        );
      } on LlmDriverException catch (e) {
        return SyscallResult<Map<String, dynamic>>.failure(e.error);
      }
      if (preflightVisionCapability == VisionCapability.unsupported) {
        final err = SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'VISION_NOT_SUPPORTED',
          message:
              'Model "${parsed.model.canonicalId}" does not support image (vision) input.',
          recoverable: false,
        );
        final llmSeq = ++_llmSeqCounter;
        final pagingSnapshot = _PagingTelemetrySnapshot.fromState(
          memory: pcb.memory,
        );
        await _logLlmIoAudit(
          llmSeq: llmSeq,
          execContext: execContext,
          parsed: parsed,
          ok: false,
          errorCode: err.code.codeName,
          durationMs: 0,
          paging: pagingSnapshot,
          requestDebug: _buildImageMetaDebug(activeStepImages),
        );
        return SyscallResult<Map<String, dynamic>>.failure(err);
      }
    }

    // Step 2: Validate maxContextTokens cap and resolve effective context window.
    final windowResult = await _resolveContextWindow(
      pcb: pcb,
      model: parsed.model,
      maxTokens: parsed.maxTokens,
      isModelSwitch: isModelSwitch,
      prevWindowSpec: prevWindowSpec,
    );
    if (!windowResult.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(windowResult.error!);
    }
    final windowSpec = windowResult.value;

    // Step 3: Refresh freshness, perform Dynamic Frame Resizing + Dirty Swap, and project prompt.
    final frame = await _prepareContextFrame(
      execContext: execContext,
      model: parsed.model,
      windowSpec: windowSpec,
      maxTokens: parsed.maxTokens,
      isModelSwitch: isModelSwitch,
    );
    if (!frame.ok) {
      final err = frame.error!;
      final llmSeq = ++_llmSeqCounter;
      final pagingSnapshot = _PagingTelemetrySnapshot.fromState(
        memory: pcb.memory,
        windowSpec: windowSpec,
      );
      await _logLlmIoAudit(
        llmSeq: llmSeq,
        execContext: execContext,
        parsed: parsed,
        ok: false,
        errorCode: err.code.codeName,
        durationMs: 0,
        paging: pagingSnapshot,
      );
      return SyscallResult<Map<String, dynamic>>.failure(err);
    }

    final llmSeq = ++_llmSeqCounter;
    final pagingSnapshot = _PagingTelemetrySnapshot.fromState(
      memory: pcb.memory,
      windowSpec: windowSpec,
      pagingReport: frame.pagingReport,
    );
    final caseAGuard = frame.caseAGuard;

    // Step 4: Execute beforeLlmRequest hooks in FIFO order.
    final beforeOutcome = await _runBeforeLlmHooks(
      execContext: execContext,
      parsed: parsed,
      initialProjected: frame.projected!,
    );
    if (beforeOutcome.isBlocked) {
      final err = beforeOutcome.blockedError!;
      final blockedImages = _collectProjectedImages(beforeOutcome.projected);
      await _logLlmIoAudit(
        llmSeq: llmSeq,
        execContext: execContext,
        parsed: parsed,
        ok: false,
        errorCode: err.code.codeName,
        durationMs: 0,
        paging: pagingSnapshot,
        requestDebug: _buildRequestDebug(
          beforeOutcome.projected,
          blockedImages,
          blockedByHook: beforeOutcome.blockedByHookName,
        ),
      );
      caseAGuard?.rollback();
      return SyscallResult<Map<String, dynamic>>.failure(err);
    }
    final projected = beforeOutcome.projected;
    final projectedImages = _collectProjectedImages(projected);

    // Resolve projected image blobs strictly in memory immediately before dispatch ([D-1705]).
    Map<String, Uint8List> resolvedImages = const <String, Uint8List>{};
    if (projectedImages.isNotEmpty) {
      if (execContext.pcb.profile == ProcessProfileId.webResearcher) {
        caseAGuard?.rollback();
        const err = SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'MEDIA_ACCESS_DENIED',
          message:
              'WebResearcher process is not permitted to access image blobs.',
          recoverable: false,
        );
        await _logLlmIoAudit(
          llmSeq: llmSeq,
          execContext: execContext,
          parsed: parsed,
          ok: false,
          errorCode: err.code.codeName,
          durationMs: 0,
          paging: pagingSnapshot,
          requestDebug: _buildRequestDebug(projected, projectedImages),
        );
        return const SyscallResult<Map<String, dynamic>>.failure(err);
      }
      if (mediaBlobStore == null) {
        caseAGuard?.rollback();
        const err = SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'MEDIA_BLOB_STORE_UNAVAILABLE',
          message:
              'MediaBlobStore is not configured for image input resolution.',
          recoverable: false,
        );
        await _logLlmIoAudit(
          llmSeq: llmSeq,
          execContext: execContext,
          parsed: parsed,
          ok: false,
          errorCode: err.code.codeName,
          durationMs: 0,
          paging: pagingSnapshot,
          requestDebug: _buildRequestDebug(projected, projectedImages),
        );
        return const SyscallResult<Map<String, dynamic>>.failure(err);
      }
      final contextId =
          contextIdProvider?.call() ?? 'session:${execContext.context.sessionId}';
      final resolvedMap = <String, Uint8List>{};
      for (final ref in projectedImages) {
        if (resolvedMap.containsKey(ref.mediaId)) {
          continue;
        }
        final readRes = await mediaBlobStore!.readBlob(
          contextId: contextId,
          sha256: ref.sha256,
          mimeType: ref.mimeType,
        );
        if (!readRes.ok) {
          caseAGuard?.rollback();
          final err = readRes.error!;
          await _logLlmIoAudit(
            llmSeq: llmSeq,
            execContext: execContext,
            parsed: parsed,
            ok: false,
            errorCode: err.code.codeName,
            durationMs: 0,
            paging: pagingSnapshot,
            requestDebug: _buildRequestDebug(projected, projectedImages),
          );
          return SyscallResult<Map<String, dynamic>>.failure(err);
        }
        resolvedMap[ref.mediaId] = readRes.value!;
      }
      resolvedImages = resolvedMap;
    }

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
    final invokeOutcome = await _invokeDriverWithQueue(
      execContext: execContext,
      parsed: parsed,
      chatRequest: chatRequest,
    );
    if (!invokeOutcome.ok) {
      caseAGuard?.rollback();
      final err = invokeOutcome.error!;
      await _logLlmIoAudit(
        llmSeq: llmSeq,
        execContext: execContext,
        parsed: parsed,
        ok: false,
        errorCode: err.code.codeName,
        durationMs: invokeOutcome.durationMs,
        paging: pagingSnapshot,
        requestDebug: invokeOutcome.includeRequestDebug
            ? _buildRequestDebug(projected, projectedImages)
            : null,
        responseDebug: invokeOutcome.retryAttempts > 0
            ? <String, dynamic>{
                'retryAttempts': invokeOutcome.retryAttempts,
              }
            : null,
      );
      return SyscallResult<Map<String, dynamic>>.failure(err);
    }

    final doneResponse = invokeOutcome.response!;
    final usage = doneResponse.usage;
    final uncachedPromptTokens = _computeUncachedPromptTokens(usage);

    // Step 7: Execute afterLlmResponse hooks in FIFO order.
    final afterOutcome = await _runAfterLlmHooks(
      execContext: execContext,
      parsed: parsed,
      projected: projected,
      doneResponse: doneResponse,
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
      final err = afterOutcome.blockedError!;
      await _logLlmIoAudit(
        llmSeq: llmSeq,
        execContext: execContext,
        parsed: parsed,
        ok: false,
        errorCode: err.code.codeName,
        endpoint: afterOutcome.response.endpoint,
        usage: usage,
        durationMs: usage.durationMs,
        toolCallsCount: afterOutcome.response.toolCalls.length,
        paging: pagingSnapshot,
        requestDebug: _buildRequestDebug(projected, projectedImages),
        responseDebug: <String, dynamic>{
          'finishReason': afterOutcome.response.finishReason,
          'blockedByHook': afterOutcome.blockedByHookName,
        },
      );
      caseAGuard?.rollback();
      return SyscallResult<Map<String, dynamic>>.failure(err);
    }

    final effectiveResponse = afterOutcome.response;

    // Step 8: Commit Case A states, record quota & anchor, refresh Ollama /api/ps, and write audit log.
    caseAGuard?.commit();
    _recordUsageAndAnchor(
      pcb: pcb,
      model: parsed.model,
      usage: usage,
      uncachedPromptTokens: uncachedPromptTokens,
      baselineEstimatedTokens: frame.baselineEstimatedTokens,
    );
    await _syncPostLoadLocalOllamaWindow(
      pid: pid,
      model: parsed.model,
      windowSpec: windowSpec,
    );

    await _logLlmIoAudit(
      llmSeq: llmSeq,
      execContext: execContext,
      parsed: parsed,
      ok: true,
      endpoint: effectiveResponse.endpoint,
      usage: usage,
      durationMs: usage.durationMs,
      toolCallsCount: effectiveResponse.toolCalls.length,
      paging: pagingSnapshot,
      requestDebug: _buildRequestDebug(projected, projectedImages),
      responseDebug: <String, dynamic>{
        'finishReason': effectiveResponse.finishReason,
        'thoughtChars': effectiveResponse.thoughtText?.length ?? 0,
        'textChars': effectiveResponse.content.length,
        if (invokeOutcome.retryAttempts > 0)
          'retryAttempts': invokeOutcome.retryAttempts,
      },
    );

    return SyscallResult<Map<String, dynamic>>.success(
      _buildSuccessPayload(
        model: parsed.model,
        response: effectiveResponse,
        usage: usage,
        uncachedPromptTokens: uncachedPromptTokens,
        pagingReport: frame.pagingReport,
      ),
    );
  }

  /// Step 1b: Parses invocation arguments into a typed structure.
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

  /// Step 2: Validates `maxContextTokens` cap and resolves effective context window.
  Future<SyscallResult<ContextWindowSpec?>> _resolveContextWindow({
    required ProcessControlBlock pcb,
    required ModelIdentifier model,
    required int? maxTokens,
    required bool isModelSwitch,
    required ContextWindowSpec? prevWindowSpec,
  }) async {
    final source = contextWindowSource;
    if (source is ContextWindowResolver &&
        source.config.maxContextTokens != null) {
      final capErr = source.validateMaxContextTokens(
        systemInstruction: pcb.memory.systemSegment.pinned,
        estimator: effectivePager.estimator,
        reservedOutputTokens: maxTokens ?? 512,
      );
      if (capErr != null) {
        return SyscallResult<ContextWindowSpec?>.failure(capErr);
      }
    }

    if (source == null) {
      return const SyscallResult<ContextWindowSpec?>.success(null);
    }

    final forceRefreshPs =
        isModelSwitch || (prevWindowSpec != null && !prevWindowSpec.isLoadedExact);
    final windowSpec = await source.resolve(
      model,
      forceRefreshPs: forceRefreshPs,
    );
    _lastModelByPid[pcb.pid] = model;
    _lastWindowSpecByPid[pcb.pid] = windowSpec;
    return SyscallResult<ContextWindowSpec?>.success(windowSpec);
  }

  /// Step 3: Prepares context frame (freshness, eviction, Dirty Swap, delta notices, projection).
  Future<_PreparedFrameResult> _prepareContextFrame({
    required SyscallExecutionContext execContext,
    required ModelIdentifier model,
    required ContextWindowSpec? windowSpec,
    required int? maxTokens,
    required bool isModelSwitch,
  }) async {
    final pcb = execContext.pcb;
    final pid = pcb.pid;

    ContextPagingReport? pagingReport;
    if (windowSpec != null) {
      final pagingRes = await effectivePager.refreshAndPrepareFrame(
        memory: pcb.memory,
        targetModel: model,
        windowSpec: windowSpec,
        freshnessChecker: freshnessChecker,
        requestedMaxTokens: maxTokens,
        isModelSwitch: isModelSwitch,
        pcb: pcb,
        pid: pid,
        sessionId: execContext.context.sessionId,
      );
      if (!pagingRes.ok) {
        return _PreparedFrameResult(error: pagingRes.error);
      }
      pagingReport = pagingRes.value!;
      onPagingReport?.call(pagingReport, pid: pid);
    } else if (freshnessChecker != null) {
      await effectivePager.refreshFreshness(
        pcb.memory,
        freshnessChecker: freshnessChecker!,
        pcb: pcb,
      );
    }

    // Prune recovered notified Clean Page states and apply one-shot delta notice ([D-1101]).
    effectivePager.pruneRecoveredNotifiedPageStates(pcb.memory);
    final pendingPageDelta =
        effectivePager.buildPendingPageDirectoryDelta(pcb.memory);
    _CaseAPageDeltaGuard? caseAGuard;

    if (pendingPageDelta != null) {
      if (pcb.memory.ephemeralSegment.hasInitialUserTurnPending) {
        // Case A (Step 1, including image-only turns): append into Segment 2 dynamicContextSummary ([D-1703] Guard 2).
        final prevSummary = pcb.memory.ephemeralSegment.dynamicContextSummary;
        final existingSummary = prevSummary?.trim();
        pcb.memory.ephemeralSegment.dynamicContextSummary =
            (existingSummary != null && existingSummary.isNotEmpty)
                ? '$existingSummary\n\n${pendingPageDelta.text}'
                : pendingPageDelta.text;
        caseAGuard = _CaseAPageDeltaGuard(
          memory: pcb.memory,
          pager: effectivePager,
          prevDynamicContextSummary: prevSummary,
          pendingNextStates: pendingPageDelta.nextStates,
        );
      } else {
        // Case B (Step 2+): commit directly to Segment 1 tail for strictly monotonic prefix growth.
        pcb.memory.appendContextNoticeTurn(pendingPageDelta.text);
        effectivePager.commitNotifiedPageDirectoryStates(
          pcb.memory,
          pendingPageDelta.nextStates,
        );
      }
    }

    final baselineEstimatedTokens =
        effectivePager.estimator.estimateMemoryHeuristicTotal(pcb.memory);
    final projected = projector.project(
      pcb.memory,
      targetProvider: model.provider.id,
      targetModel: model.modelName,
    );

    return _PreparedFrameResult(
      pagingReport: pagingReport,
      caseAGuard: caseAGuard,
      baselineEstimatedTokens: baselineEstimatedTokens,
      projected: projected,
    );
  }

  /// Step 4: Runs registered Pre-`LlmHook`s in FIFO order.
  Future<_BeforeHookOutcome> _runBeforeLlmHooks({
    required SyscallExecutionContext execContext,
    required _ParsedLlmChatArgs parsed,
    required ProjectedPrompt initialProjected,
  }) async {
    var projected = initialProjected;
    if (effectiveLlmHooks.isEmpty) {
      return _BeforeHookOutcome(projected: projected);
    }
    final pcb = execContext.pcb;
    for (final hook in effectiveLlmHooks) {
      final hookCtx = LlmHookContext(
        pid: pcb.pid,
        ring: pcb.ring,
        sessionId: execContext.context.sessionId,
        turnIndex: parsed.turnIndex,
        model: parsed.model,
        prompt: projected,
        reasoningEffort: parsed.reasoningEffort,
      );
      final beforeRes = await hook.beforeLlmRequest(hookCtx);
      switch (beforeRes) {
        case LlmHookAllow():
          break;
        case LlmHookAppendTailNote(:final note):
          projected = _appendEphemeralTailNote(projected, note);
        case LlmHookBlock(:final reason, :final message, :final hint):
          final err = SyscallError(
            code: SyscallErrorCode.eperm,
            reason: 'HOOK_BLOCKED',
            message: auditLogger.redactor.redactString(message),
            recoverable: true,
            hint: hint == null ? null : auditLogger.redactor.redactString(hint),
            details: <String, dynamic>{
              'hookName': hook.name,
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

  /// Step 5: Resolves static wire reasoning effort (consults warm Ollama cache without HTTP).
  ReasoningEffortWireResolution _resolveAuditReasoningWire(
    ModelIdentifier model,
    ReasoningEffort? reasoningEffort,
  ) {
    return router.resolveReasoningEffortStatic(model, reasoningEffort);
  }

  /// Step 6: Dispatches the LLM stream under [ProviderExecutionQueue] arbitration
  /// with bounded retries for transient recoverable failures.
  Future<_DriverInvokeOutcome> _invokeDriverWithQueue({
    required SyscallExecutionContext execContext,
    required _ParsedLlmChatArgs parsed,
    required LlmChatRequest chatRequest,
  }) async {
    final totalStopwatch = Stopwatch()..start();
    final cancelToken = execContext.context.cancelToken;
    final maxAttempts = retryPolicy.maxAttempts;
    var retryAttempts = 0;

    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      if (cancelToken?.isCancelled ?? false) {
        totalStopwatch.stop();
        return _DriverInvokeOutcome(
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

      final outcome = await _invokeDriverOnce(
        execContext: execContext,
        parsed: parsed,
        chatRequest: chatRequest,
      );
      if (outcome.ok) {
        totalStopwatch.stop();
        return _DriverInvokeOutcome(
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
        return _DriverInvokeOutcome(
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
          turnIndex: parsed.turnIndex,
          model: parsed.model,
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
        return _DriverInvokeOutcome(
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
    return _DriverInvokeOutcome(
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

  /// Executes a single priority-queued LLM streaming attempt.
  Future<_DriverInvokeOutcome> _invokeDriverOnce({
    required SyscallExecutionContext execContext,
    required _ParsedLlmChatArgs parsed,
    required LlmChatRequest chatRequest,
  }) async {
    final pid = execContext.pcb.pid;
    final stopwatch = Stopwatch()..start();
    LlmChatResponse? doneResponse;
    ProviderQueueLease? queueLease;

    try {
      if (effectiveExecutionQueue != null) {
        queueLease = await effectiveExecutionQueue!.acquire(
          providerId: parsed.model.provider.id,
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
          final warning = effectiveCacheMissMonitor.observe(
            sessionId: execContext.context.sessionId,
            pid: pid,
            model: parsed.model,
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
          parsed.turnIndex,
          emittedEvent,
          pid: pid,
        );
        if (pid == 1) {
          onStreamEvent?.call(
            execContext.context.sessionId,
            parsed.turnIndex,
            emittedEvent,
          );
        }
      }
    } on LlmDriverException catch (e) {
      stopwatch.stop();
      return _DriverInvokeOutcome(
        durationMs: stopwatch.elapsedMilliseconds,
        error: e.error,
        includeRequestDebug: true,
      );
    } catch (e) {
      stopwatch.stop();
      return _DriverInvokeOutcome(
        durationMs: stopwatch.elapsedMilliseconds,
        error: SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'LLM_DRIVER_ERROR',
          message: auditLogger.redactor.redactString(e.toString()),
          recoverable: true,
        ),
        includeRequestDebug: true,
      );
    } finally {
      queueLease?.release();
    }

    stopwatch.stop();
    if (doneResponse == null) {
      return _DriverInvokeOutcome(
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

    return _DriverInvokeOutcome(
      durationMs: stopwatch.elapsedMilliseconds,
      response: doneResponse,
    );
  }

  /// Step 7: Runs registered Post-`LlmHook`s in FIFO order while keeping usage immutable.
  Future<_AfterHookOutcome> _runAfterLlmHooks({
    required SyscallExecutionContext execContext,
    required _ParsedLlmChatArgs parsed,
    required ProjectedPrompt projected,
    required LlmChatResponse doneResponse,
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
      final afterRes = await hook.afterLlmResponse(
        afterHookCtx,
        effectiveResponse,
      );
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
        case LlmHookAfterBlock(:final reason, :final message, :final hint):
          final err = SyscallError(
            code: SyscallErrorCode.eperm,
            reason: 'HOOK_BLOCKED',
            message: auditLogger.redactor.redactString(message),
            recoverable: true,
            hint: hint == null ? null : auditLogger.redactor.redactString(hint),
            details: <String, dynamic>{
              'hookName': hook.name,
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

  /// Step 8a: Records token/cost consumption and updates the hybrid token estimator anchor.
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

  /// Step 8b: Best-effort sync of loaded `local-ollama` `/api/ps` context window after cold inference.
  Future<void> _syncPostLoadLocalOllamaWindow({
    required Pid pid,
    required ModelIdentifier model,
    required ContextWindowSpec? windowSpec,
  }) async {
    final source = contextWindowSource;
    if (source == null ||
        model.provider != LlmProviderId.localOllama ||
        windowSpec == null ||
        windowSpec.isLoadedExact) {
      return;
    }
    try {
      final refreshed = await source.resolve(
        model,
        forceRefreshPs: true,
      );
      if (refreshed.isLoadedExact) {
        _lastWindowSpecByPid[pid] = refreshed;
      }
    } catch (_) {
      // Best-effort post-load synchronization.
    }
  }

  /// Step 8c: Single unified builder for all `LlmIoAuditRecord` entries ([D-1306]).
  Future<void> _logLlmIoAudit({
    required int llmSeq,
    required SyscallExecutionContext execContext,
    required _ParsedLlmChatArgs parsed,
    required bool ok,
    required int durationMs,
    required _PagingTelemetrySnapshot paging,
    String? errorCode,
    String? endpoint,
    LlmUsageTelemetry? usage,
    int toolCallsCount = 0,
    Map<String, dynamic>? requestDebug,
    Map<String, dynamic>? responseDebug,
  }) {
    final pcb = execContext.pcb;
    final wireRes = _resolveAuditReasoningWire(
      parsed.model,
      parsed.reasoningEffort,
    );
    return auditLogger.logLlmIo(
      LlmIoAuditRecord(
        seq: llmSeq,
        turnIndex: parsed.turnIndex,
        timestamp: DateTime.now().toUtc(),
        sessionId: execContext.context.sessionId,
        pid: pcb.pid,
        parentPid: pcb.parentPid,
        processName: pcb.name,
        ring: pcb.ring,
        provider: parsed.model.provider.id,
        model: parsed.model.modelName,
        endpoint: endpoint,
        ok: ok,
        errorCode: errorCode,
        promptTokens: usage?.promptTokens ?? 0,
        completionTokens: usage?.completionTokens ?? 0,
        totalTokens: usage?.totalTokens ?? 0,
        cachedTokens: usage?.cachedTokens,
        cacheWriteTokens: usage?.cacheWriteTokens,
        cacheHitRate: usage?.cacheHitRate,
        costMicroUsd: usage?.costMicroUsd,
        ttftMs: usage?.ttftMs,
        durationMs: durationMs,
        toolCallsCount: toolCallsCount,
        effectiveWindowTokens: paging.effectiveWindowTokens,
        evictedPagesInStep: paging.evictedPagesInStep,
        residentCleanPages: paging.residentCleanPages,
        evictedCleanPages: paging.evictedCleanPages,
        stalePagesCount: paging.stalePagesCount,
        swappedDirtyPagesInStep: paging.swappedDirtyPagesInStep,
        swappedDirtyPagesTotal: paging.swappedDirtyPagesTotal,
        swappedTurnGroupsInStep: paging.swappedTurnGroupsInStep,
        requestedReasoningEffort: wireRes.requested?.wireValue,
        effectiveReasoningEffort: wireRes.auditEffectiveValue,
        reasoningEffortShifted:
            wireRes.requested == null ? null : wireRes.shifted,
        cacheMissWarning: usage?.cacheMissWarning,
        requestDebug: requestDebug,
        responseDebug: responseDebug,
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
        },
    };
  }

  /// Computes uncached prompt tokens with a strict `0` floor clamp when providers
  /// report negative `cachedTokens` or `cachedTokens > promptTokens` ([D-907] §6.2).
  static int _computeUncachedPromptTokens(LlmUsageTelemetry usage) {
    final rawCached = usage.cachedTokens ?? 0;
    final safeCached = rawCached < 0 ? 0 : rawCached;
    return usage.promptTokens > safeCached ? usage.promptTokens - safeCached : 0;
  }

  /// Appends [note] strictly to the Segment 2 ephemeral tail of [prompt], leaving Segment 0 and Segment 1 untouched ([D-220]).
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

  static List<ImageAttachmentRef> _collectProjectedImages(
    ProjectedPrompt prompt,
  ) {
    final images = <ImageAttachmentRef>[];
    for (final msg in prompt.messages) {
      if (msg.images.isNotEmpty) {
        images.addAll(msg.images);
      }
    }
    return images;
  }

  static Map<String, dynamic> _buildImageMetaDebug(
    List<ImageAttachmentRef> images,
  ) {
    var totalBytes = 0;
    final mediaIds = <String>[];
    for (final img in images) {
      totalBytes += img.byteLength;
      mediaIds.add(img.mediaId);
    }
    return <String, dynamic>{
      'imageCount': images.length,
      'imageTotalBytes': totalBytes,
      'mediaIds': mediaIds,
    };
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
      debug.addAll(_buildImageMetaDebug(projectedImages));
    }
    return debug;
  }
}

/// Builds the kernel `sys_llm_chat` [SyscallDefinition] wired to [router], [auditLogger],
/// [contextWindowSource], [freshnessChecker], [contextPager], and [llmHooks]
/// ([D-002], [D-007], [D-010], [D-203], [D-207]..[D-209], [D-215], [D-220], [D-1306], [D-1705], [D-1712]).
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
