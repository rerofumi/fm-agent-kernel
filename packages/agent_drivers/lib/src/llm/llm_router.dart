import 'dart:async';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:http/http.dart' as http;

import 'context_window_resolver.dart';
import 'gemini_driver.dart';
import 'llm_env_loader.dart';
import 'local_openai_compat_driver.dart';
import 'nous_portal_driver.dart';
import 'ollama_driver.dart';
import 'openai_driver.dart';
import 'openrouter_driver.dart';
import 'provider_execution_queue.dart';
import 'reasoning_effort_mapper.dart';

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

/// Routes `LlmChatRequest` calls to the concrete [LlmDriver] matching `request.model.provider` ([D-008], [D-009]).
class LlmRouter {
  LlmRouter({
    required Map<LlmProviderId, LlmDriver> drivers,
    this.executionQueue,
  }) : _drivers = Map<LlmProviderId, LlmDriver>.unmodifiable(drivers);

  /// Creates a router pre-configured with all 7 providers (`local-ollama`, `ollama-cloud`, `openrouter`, `openai`, `gemini`, `nous-portal`, `openai-compat`) ([D-402]).
  factory LlmRouter.withDefaults({
    LlmEnvLoader? envLoader,
    SecretRedactor? redactor,
    http.Client? httpClient,
    ProviderExecutionQueue? executionQueue,
    String? localOllamaBaseUrl,
    String? ollamaCloudBaseUrl,
    String? openRouterBaseUrl,
    String? openAiBaseUrl,
    String? geminiBaseUrl,
    String? nousPortalBaseUrl,
    String? openAiCompatBaseUrl,
    String keepAlive = '15m',
    Duration requestTimeout = const Duration(seconds: 120),
  }) {
    final effectiveRedactor = redactor ?? envLoader?.redactor ?? SecretRedactor();
    final effectiveEnv = envLoader ?? LlmEnvLoader(redactor: effectiveRedactor);

    return LlmRouter(
      executionQueue: executionQueue,
      drivers: <LlmProviderId, LlmDriver>{
        LlmProviderId.localOllama: OllamaDriver.local(
          baseUrl: localOllamaBaseUrl,
          envLoader: effectiveEnv,
          redactor: effectiveRedactor,
          httpClient: httpClient,
          keepAlive: keepAlive,
          requestTimeout: requestTimeout,
        ),
        LlmProviderId.ollamaCloud: OllamaDriver.cloud(
          baseUrl: ollamaCloudBaseUrl,
          envLoader: effectiveEnv,
          redactor: effectiveRedactor,
          httpClient: httpClient,
          keepAlive: keepAlive,
          requestTimeout: requestTimeout,
        ),
        LlmProviderId.openRouter: OpenRouterDriver(
          baseUrl: openRouterBaseUrl,
          envLoader: effectiveEnv,
          redactor: effectiveRedactor,
          httpClient: httpClient,
          requestTimeout: requestTimeout,
        ),
        LlmProviderId.openai: OpenAiDriver(
          baseUrl: openAiBaseUrl,
          envLoader: effectiveEnv,
          redactor: effectiveRedactor,
          httpClient: httpClient,
          requestTimeout: requestTimeout,
        ),
        LlmProviderId.gemini: GeminiDriver(
          baseUrl: geminiBaseUrl,
          envLoader: effectiveEnv,
          redactor: effectiveRedactor,
          httpClient: httpClient,
          requestTimeout: requestTimeout,
        ),
        LlmProviderId.nousPortal: NousPortalDriver(
          baseUrl: nousPortalBaseUrl,
          envLoader: effectiveEnv,
          redactor: effectiveRedactor,
          httpClient: httpClient,
          requestTimeout: requestTimeout,
        ),
        LlmProviderId.openaiCompat: LocalOpenAiCompatDriver(
          baseUrl: openAiCompatBaseUrl,
          envLoader: effectiveEnv,
          redactor: effectiveRedactor,
          httpClient: httpClient,
          requestTimeout: requestTimeout,
        ),
      },
    );
  }

  final Map<LlmProviderId, LlmDriver> _drivers;

  /// Optional daemon-shared priority queue arbitrating 1-step `sys_llm_chat` calls ([D-816]).
  final ProviderExecutionQueue? executionQueue;

  /// Looks up the registered driver for [providerId].
  LlmDriver? driverFor(LlmProviderId providerId) => _drivers[providerId];

  /// Resolves wire reasoning effort projection statically without issuing any HTTP calls ([D-1004], §3.2).
  ///
  /// For Ollama providers, consults the registered [OllamaDriver]'s warm in-memory `/api/show` cache
  /// (when unexpired) before falling back to the offline static family table.
  ReasoningEffortWireResolution resolveReasoningEffortStatic(
    ModelIdentifier model,
    ReasoningEffort? requested,
  ) {
    OllamaThinkingCapability? cachedCap;
    if (model.provider == LlmProviderId.localOllama ||
        model.provider == LlmProviderId.ollamaCloud) {
      final driver = _drivers[model.provider];
      if (driver is OllamaDriver) {
        cachedCap = driver.cachedThinkingCapability(model.modelName);
      }
    }
    return ReasoningEffortMapper.resolveStatic(
      model,
      requested,
      cachedOllamaCapability: cachedCap,
    );
  }

  /// Dispatches [request] to its configured provider driver.
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) {
    final driver = _drivers[request.model.provider];
    if (driver == null) {
      return Stream<LlmStreamEvent>.error(
        LlmDriverException(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'UNREGISTERED_PROVIDER',
            message:
                'No LLM driver is registered for provider "${request.model.provider.id}".',
            recoverable: true,
          ),
        ),
      );
    }
    return driver.chatStream(request, cancelToken: cancelToken);
  }
}

/// Builds the kernel `sys_llm_chat` [SyscallDefinition] wired to [router], [auditLogger],
/// [contextWindowSource], [freshnessChecker], [contextPager], and [llmHooks]
/// ([D-002], [D-007], [D-010], [D-203], [D-207]..[D-209], [D-215], [D-220]).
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
}) {
  final effectiveExecutionQueue = executionQueue ?? router.executionQueue;
  final effectiveLlmHooks = List<LlmHook>.unmodifiable(llmHooks);
  final effectiveCacheMissMonitor = cacheMissMonitor ?? PromptCacheMissMonitor();
  final effectivePager =
      (dirtySwapBackend != null && contextPager.dirtySwapBackend == null)
          ? ContextPager(
              config: contextPager.config,
              estimator: contextPager.estimator,
              dirtySwapBackend: dirtySwapBackend,
              dirtyPageSummarizer: contextPager.dirtyPageSummarizer,
            )
          : contextPager;
  var llmSeqCounter = 0;
  final lastModelByPid = <Pid, ModelIdentifier>{};
  final lastWindowSpecByPid = <Pid, ContextWindowSpec>{};

  return SyscallDefinition(
    name: 'sys_llm_chat',
    requiredRight: CapRight.llmInfer,
    kind: 'other',
    applyIoCap: false,
    validateArgs: (args) {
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
    },
    evaluatePolicy: (_, _) async => RingDecision.allow,
    handler: (execContext) async {
      final args = execContext.args;
      final modelResult = ModelIdentifier.parse(args['model'] as String);
      if (!modelResult.ok) {
        return SyscallResult<Map<String, dynamic>>.failure(modelResult.error!);
      }
      final model = modelResult.value!;
      final effortResult = ReasoningEffort.parseOptional(
        args['reasoningEffort'],
        fieldName: 'reasoningEffort',
      );
      if (!effortResult.ok) {
        return SyscallResult<Map<String, dynamic>>.failure(effortResult.error!);
      }
      final reasoningEffort = effortResult.value!.effort;
      ReasoningEffortWireResolution resolveAuditWire() =>
          router.resolveReasoningEffortStatic(model, reasoningEffort);

      final turnIndex = (args['turnIndex'] as int?) ?? 0;
      final sessionUuid = (args['sessionUuid'] as String?) ??
          execContext.context.sessionId;
      final stream = (args['stream'] as bool?) ?? true;
      final temperature = (args['temperature'] as num?)?.toDouble();
      final maxTokens = (args['maxTokens'] as num?)?.toInt();

      final pcb = execContext.pcb;
      final pid = pcb.pid;
      final prevModel = lastModelByPid[pid];
      final isModelSwitch = prevModel != null && prevModel != model;
      final prevWindowSpec = lastWindowSpecByPid[pid];

      // 1. Resolve effective context window ([D-203] §3.1(2), [D-204], [D-209], [D-316]).
      if (contextWindowSource is ContextWindowResolver &&
          contextWindowSource.config.maxContextTokens != null) {
        final capErr = contextWindowSource.validateMaxContextTokens(
          systemInstruction: pcb.memory.systemSegment.pinned,
          estimator: effectivePager.estimator,
          reservedOutputTokens: maxTokens ?? 512,
        );
        if (capErr != null) {
          return SyscallResult<Map<String, dynamic>>.failure(capErr);
        }
      }

      ContextWindowSpec? windowSpec;
      if (contextWindowSource != null) {
        final forceRefreshPs =
            isModelSwitch || (prevWindowSpec != null && !prevWindowSpec.isLoadedExact);
        windowSpec = await contextWindowSource.resolve(
          model,
          forceRefreshPs: forceRefreshPs,
        );
        lastModelByPid[pid] = model;
        lastWindowSpecByPid[pid] = windowSpec;
      }

      // 2. Refresh Clean Page freshness & perform Dynamic Frame Resizing + Dirty Swap ([D-207]..[D-209], [D-316]).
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
          final err = pagingRes.error!;
          final llmSeq = ++llmSeqCounter;
          final wireRes = resolveAuditWire();
          await auditLogger.logLlmIo(
            LlmIoAuditRecord(
              seq: llmSeq,
              turnIndex: turnIndex,
              timestamp: DateTime.now().toUtc(),
              sessionId: execContext.context.sessionId,
              pid: pid,
              parentPid: pcb.parentPid,
              processName: pcb.name,
              ring: pcb.ring,
              provider: model.provider.id,
              model: model.modelName,
              ok: false,
              errorCode: err.code.codeName,
              promptTokens: 0,
              completionTokens: 0,
              totalTokens: 0,
              durationMs: 0,
              toolCallsCount: 0,
              effectiveWindowTokens: windowSpec.contextWindowTokens,
              evictedPagesInStep: 0,
              residentCleanPages: pcb.memory.pageTable.residentCleanPagesCount,
              evictedCleanPages: pcb.memory.pageTable.evictedCleanPagesCount,
              stalePagesCount: pcb.memory.pageTable.stalePagesCount,
              swappedDirtyPagesInStep: 0,
              swappedDirtyPagesTotal:
                  pcb.memory.pageTable.swappedDirtyPagesTotal,
              swappedTurnGroupsInStep: 0,
              requestedReasoningEffort: wireRes.requested?.wireValue,
              effectiveReasoningEffort: wireRes.auditEffectiveValue,
              reasoningEffortShifted:
                  wireRes.requested == null ? null : wireRes.shifted,
            ),
          );
          return SyscallResult<Map<String, dynamic>>.failure(err);
        }
        pagingReport = pagingRes.value!;
        onPagingReport?.call(pagingReport, pid: pid);
      } else if (freshnessChecker != null) {
        await effectivePager.refreshFreshness(
          pcb.memory,
          freshnessChecker: freshnessChecker,
          pcb: pcb,
        );
      }

      // 2.5. Prune recovered notified Clean Page states and apply one-shot delta notice ([D-1101], RV-001, RV-003).
      effectivePager.pruneRecoveredNotifiedPageStates(pcb.memory);
      final pendingPageDelta =
          effectivePager.buildPendingPageDirectoryDelta(pcb.memory);
      Map<String, ({bool resident, PageFreshnessStatus freshness})>?
          caseAPendingNextStates;
      String? prevDynamicContextSummary;
      var didMutateCaseADynamicContextSummary = false;

      void restoreCaseADynamicContextSummary() {
        if (didMutateCaseADynamicContextSummary) {
          pcb.memory.ephemeralSegment.dynamicContextSummary =
              prevDynamicContextSummary;
          didMutateCaseADynamicContextSummary = false;
        }
      }

      if (pendingPageDelta != null) {
        if (pcb.memory.ephemeralSegment.currentUserInput != null) {
          // Case A (Step 1): append into Segment 2 dynamicContextSummary so Step 1 commit matches byte-for-byte.
          prevDynamicContextSummary =
              pcb.memory.ephemeralSegment.dynamicContextSummary;
          final existingSummary = prevDynamicContextSummary?.trim();
          pcb.memory.ephemeralSegment.dynamicContextSummary =
              (existingSummary != null && existingSummary.isNotEmpty)
                  ? '$existingSummary\n\n${pendingPageDelta.text}'
                  : pendingPageDelta.text;
          didMutateCaseADynamicContextSummary = true;
          caseAPendingNextStates = pendingPageDelta.nextStates;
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

      var projected = projector.project(
        pcb.memory,
        targetProvider: model.provider.id,
        targetModel: model.modelName,
      );

      final llmSeq = ++llmSeqCounter;
      final effectiveWindowTokens =
          pagingReport?.effectiveWindowTokens ?? windowSpec?.contextWindowTokens;
      final evictedPagesInStep = pagingReport?.evictedPagesInStep ?? 0;
      final residentCleanPages = pagingReport?.residentCleanPages ??
          pcb.memory.pageTable.residentCleanPagesCount;
      final evictedCleanPages = pagingReport?.evictedCleanPages ??
          pcb.memory.pageTable.evictedCleanPagesCount;
      final stalePagesCount =
          pagingReport?.stalePagesCount ?? pcb.memory.pageTable.stalePagesCount;
      final swappedDirtyPagesInStep =
          pagingReport?.swappedDirtyPagesInStep ?? 0;
      final swappedDirtyPagesTotal = pagingReport?.swappedDirtyPagesTotal ??
          pcb.memory.pageTable.swappedDirtyPagesTotal;
      final swappedTurnGroupsInStep =
          pagingReport?.swappedTurnGroupsInStep ?? 0;

      // 3. Execute beforeLlmRequest hooks in FIFO registration order ([D-203] §3.1(4), [D-220]).
      // TCB invariant: Segment 0 and Segment 1 messages are strictly immutable; only ephemeral Segment 2 tail notes are allowed.
      if (effectiveLlmHooks.isNotEmpty) {
        for (final hook in effectiveLlmHooks) {
          final hookCtx = LlmHookContext(
            pid: pid,
            ring: pcb.ring,
            sessionId: execContext.context.sessionId,
            turnIndex: turnIndex,
            model: model,
            prompt: projected,
            reasoningEffort: reasoningEffort,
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
                hint: hint == null
                    ? null
                    : auditLogger.redactor.redactString(hint),
                details: <String, dynamic>{
                  'hookName': hook.name,
                  'blockReason': reason,
                  'hookPoint': 'beforeLlmRequest',
                },
              );
              final wireRes = resolveAuditWire();
              await auditLogger.logLlmIo(
                LlmIoAuditRecord(
                  seq: llmSeq,
                  turnIndex: turnIndex,
                  timestamp: DateTime.now().toUtc(),
                  sessionId: execContext.context.sessionId,
                  pid: pid,
                  parentPid: pcb.parentPid,
                  processName: pcb.name,
                  ring: pcb.ring,
                  provider: model.provider.id,
                  model: model.modelName,
                  ok: false,
                  errorCode: err.code.codeName,
                  promptTokens: 0,
                  completionTokens: 0,
                  totalTokens: 0,
                  durationMs: 0,
                  toolCallsCount: 0,
                  effectiveWindowTokens: effectiveWindowTokens,
                  evictedPagesInStep: evictedPagesInStep,
                  residentCleanPages: residentCleanPages,
                  evictedCleanPages: evictedCleanPages,
                  stalePagesCount: stalePagesCount,
                  swappedDirtyPagesInStep: swappedDirtyPagesInStep,
                  swappedDirtyPagesTotal: swappedDirtyPagesTotal,
                  swappedTurnGroupsInStep: swappedTurnGroupsInStep,
                  requestedReasoningEffort: wireRes.requested?.wireValue,
                  effectiveReasoningEffort: wireRes.auditEffectiveValue,
                  reasoningEffortShifted:
                      wireRes.requested == null ? null : wireRes.shifted,
                  requestDebug: <String, dynamic>{
                    'messageCount': projected.messages.length,
                    'toolsCount': projected.tools.length,
                    'blockedByHook': hook.name,
                  },
                ),
              );
              restoreCaseADynamicContextSummary();
              return SyscallResult<Map<String, dynamic>>.failure(err);
          }
        }
      }

      final chatRequest = LlmChatRequest(
        sessionId: execContext.context.sessionId,
        sessionUuid: sessionUuid,
        model: model,
        prompt: projected,
        turnIndex: turnIndex,
        temperature: temperature,
        maxTokens: maxTokens,
        stream: stream,
        reasoningEffort: reasoningEffort,
      );

      final stopwatch = Stopwatch()..start();
      LlmChatResponse? doneResponse;
      ProviderQueueLease? queueLease;

      try {
        if (effectiveExecutionQueue != null) {
          queueLease = await effectiveExecutionQueue.acquire(
            providerId: model.provider.id,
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
              model: model,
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
        restoreCaseADynamicContextSummary();
        final wireRes = resolveAuditWire();
        await auditLogger.logLlmIo(
          LlmIoAuditRecord(
            seq: llmSeq,
            turnIndex: turnIndex,
            timestamp: DateTime.now().toUtc(),
            sessionId: execContext.context.sessionId,
            pid: pid,
            parentPid: pcb.parentPid,
            processName: pcb.name,
            ring: pcb.ring,
            provider: model.provider.id,
            model: model.modelName,
            ok: false,
            errorCode: e.error.code.codeName,
            promptTokens: 0,
            completionTokens: 0,
            totalTokens: 0,
            durationMs: stopwatch.elapsedMilliseconds,
            toolCallsCount: 0,
            effectiveWindowTokens: effectiveWindowTokens,
            evictedPagesInStep: evictedPagesInStep,
            residentCleanPages: residentCleanPages,
            evictedCleanPages: evictedCleanPages,
            stalePagesCount: stalePagesCount,
            swappedDirtyPagesInStep: swappedDirtyPagesInStep,
            swappedDirtyPagesTotal: swappedDirtyPagesTotal,
            swappedTurnGroupsInStep: swappedTurnGroupsInStep,
            requestedReasoningEffort: wireRes.requested?.wireValue,
            effectiveReasoningEffort: wireRes.auditEffectiveValue,
            reasoningEffortShifted:
                wireRes.requested == null ? null : wireRes.shifted,
            requestDebug: <String, dynamic>{
              'messageCount': projected.messages.length,
              'toolsCount': projected.tools.length,
            },
          ),
        );
        return SyscallResult<Map<String, dynamic>>.failure(e.error);
      } catch (e) {
        stopwatch.stop();
        restoreCaseADynamicContextSummary();
        final err = SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'LLM_DRIVER_ERROR',
          message: auditLogger.redactor.redactString(e.toString()),
          recoverable: true,
        );
        final wireRes = resolveAuditWire();
        await auditLogger.logLlmIo(
          LlmIoAuditRecord(
            seq: llmSeq,
            turnIndex: turnIndex,
            timestamp: DateTime.now().toUtc(),
            sessionId: execContext.context.sessionId,
            pid: pid,
            parentPid: pcb.parentPid,
            processName: pcb.name,
            ring: pcb.ring,
            provider: model.provider.id,
            model: model.modelName,
            ok: false,
            errorCode: err.code.codeName,
            promptTokens: 0,
            completionTokens: 0,
            totalTokens: 0,
            durationMs: stopwatch.elapsedMilliseconds,
            toolCallsCount: 0,
            effectiveWindowTokens: effectiveWindowTokens,
            evictedPagesInStep: evictedPagesInStep,
            residentCleanPages: residentCleanPages,
            evictedCleanPages: evictedCleanPages,
            stalePagesCount: stalePagesCount,
            swappedDirtyPagesInStep: swappedDirtyPagesInStep,
            swappedDirtyPagesTotal: swappedDirtyPagesTotal,
            swappedTurnGroupsInStep: swappedTurnGroupsInStep,
            requestedReasoningEffort: wireRes.requested?.wireValue,
            effectiveReasoningEffort: wireRes.auditEffectiveValue,
            reasoningEffortShifted:
                wireRes.requested == null ? null : wireRes.shifted,
            requestDebug: <String, dynamic>{
              'messageCount': projected.messages.length,
              'toolsCount': projected.tools.length,
            },
          ),
        );
        return SyscallResult<Map<String, dynamic>>.failure(err);
      } finally {
        queueLease?.release();
      }

      stopwatch.stop();
      if (doneResponse == null) {
        restoreCaseADynamicContextSummary();
        const err = SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'EMPTY_STREAM',
          message: 'LLM stream completed without a terminal LlmDoneEvent.',
          recoverable: true,
        );
        final wireRes = resolveAuditWire();
        await auditLogger.logLlmIo(
          LlmIoAuditRecord(
            seq: llmSeq,
            turnIndex: turnIndex,
            timestamp: DateTime.now().toUtc(),
            sessionId: execContext.context.sessionId,
            pid: pid,
            parentPid: pcb.parentPid,
            processName: pcb.name,
            ring: pcb.ring,
            provider: model.provider.id,
            model: model.modelName,
            ok: false,
            errorCode: err.code.codeName,
            promptTokens: 0,
            completionTokens: 0,
            totalTokens: 0,
            durationMs: stopwatch.elapsedMilliseconds,
            toolCallsCount: 0,
            effectiveWindowTokens: effectiveWindowTokens,
            evictedPagesInStep: evictedPagesInStep,
            residentCleanPages: residentCleanPages,
            evictedCleanPages: evictedCleanPages,
            stalePagesCount: stalePagesCount,
            swappedDirtyPagesInStep: swappedDirtyPagesInStep,
            swappedDirtyPagesTotal: swappedDirtyPagesTotal,
            swappedTurnGroupsInStep: swappedTurnGroupsInStep,
            requestedReasoningEffort: wireRes.requested?.wireValue,
            effectiveReasoningEffort: wireRes.auditEffectiveValue,
            reasoningEffortShifted:
                wireRes.requested == null ? null : wireRes.shifted,
          ),
        );
        return const SyscallResult<Map<String, dynamic>>.failure(err);
      }

      // 4. Execute afterLlmResponse hooks in FIFO registration order ([D-203] §3.1(4), [D-220]).
      // TCB invariant: actual consumed usage is captured immutably and can never be reduced by hooks.
      final usage = doneResponse.usage;
      final uncachedPromptTokens = _computeUncachedPromptTokens(usage);
      var effectiveResponse = doneResponse;
      if (effectiveLlmHooks.isNotEmpty) {
        final afterHookCtx = LlmHookContext(
          pid: pid,
          ring: pcb.ring,
          sessionId: execContext.context.sessionId,
          turnIndex: turnIndex,
          model: model,
          prompt: projected,
          reasoningEffort: reasoningEffort,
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
              // Record actual token/cost consumption even when response is blocked (anti quota-evasion).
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
              final err = SyscallError(
                code: SyscallErrorCode.eperm,
                reason: 'HOOK_BLOCKED',
                message: auditLogger.redactor.redactString(message),
                recoverable: true,
                hint: hint == null
                    ? null
                    : auditLogger.redactor.redactString(hint),
                details: <String, dynamic>{
                  'hookName': hook.name,
                  'blockReason': reason,
                  'hookPoint': 'afterLlmResponse',
                },
              );
              final wireRes = resolveAuditWire();
              await auditLogger.logLlmIo(
                LlmIoAuditRecord(
                  seq: llmSeq,
                  turnIndex: turnIndex,
                  timestamp: DateTime.now().toUtc(),
                  sessionId: execContext.context.sessionId,
                  pid: pid,
                  parentPid: pcb.parentPid,
                  processName: pcb.name,
                  ring: pcb.ring,
                  provider: model.provider.id,
                  model: model.modelName,
                  endpoint: effectiveResponse.endpoint,
                  ok: false,
                  errorCode: err.code.codeName,
                  promptTokens: usage.promptTokens,
                  completionTokens: usage.completionTokens,
                  totalTokens: usage.totalTokens,
                  cachedTokens: usage.cachedTokens,
                  cacheWriteTokens: usage.cacheWriteTokens,
                  cacheHitRate: usage.cacheHitRate,
                  costMicroUsd: usage.costMicroUsd,
                  ttftMs: usage.ttftMs,
                  durationMs: usage.durationMs,
                  toolCallsCount: effectiveResponse.toolCalls.length,
                  effectiveWindowTokens: effectiveWindowTokens,
                  evictedPagesInStep: evictedPagesInStep,
                  residentCleanPages: residentCleanPages,
                  evictedCleanPages: evictedCleanPages,
                  stalePagesCount: stalePagesCount,
                  swappedDirtyPagesInStep: swappedDirtyPagesInStep,
                  swappedDirtyPagesTotal: swappedDirtyPagesTotal,
                  swappedTurnGroupsInStep: swappedTurnGroupsInStep,
                  requestedReasoningEffort: wireRes.requested?.wireValue,
                  effectiveReasoningEffort: wireRes.auditEffectiveValue,
                  reasoningEffortShifted:
                      wireRes.requested == null ? null : wireRes.shifted,
                  cacheMissWarning: usage.cacheMissWarning,
                  requestDebug: <String, dynamic>{
                    'messageCount': projected.messages.length,
                    'toolsCount': projected.tools.length,
                  },
                  responseDebug: <String, dynamic>{
                    'finishReason': effectiveResponse.finishReason,
                    'blockedByHook': hook.name,
                  },
                ),
              );
              restoreCaseADynamicContextSummary();
              return SyscallResult<Map<String, dynamic>>.failure(err);
          }
        }
      }

      if (caseAPendingNextStates != null) {
        effectivePager.commitNotifiedPageDirectoryStates(
          pcb.memory,
          caseAPendingNextStates,
        );
        didMutateCaseADynamicContextSummary = false;
      }

      pcb.quotaUsage.recordUsage(
        tokens: usage.totalTokens,
        uncachedPromptTokens: uncachedPromptTokens,
        costMicroUsd: usage.costMicroUsd ?? 0,
      );

      // Update hybrid token estimator anchor from actual provider promptTokens ([D-206]).
      if (usage.promptTokens > 0) {
        pcb.memory.recordActualPromptTokensAnchor(
          model: model,
          actualPromptTokens: usage.promptTokens,
          estimatedBaselineTokens: baselineEstimatedTokens,
        );
      }

      // Sync loaded Local Ollama effective context window from /api/ps immediately after initial cold inference ([D-204], [D-209]).
      if (contextWindowSource != null &&
          model.provider == LlmProviderId.localOllama &&
          windowSpec != null &&
          !windowSpec.isLoadedExact) {
        try {
          final refreshed = await contextWindowSource.resolve(
            model,
            forceRefreshPs: true,
          );
          if (refreshed.isLoadedExact) {
            lastWindowSpecByPid[pid] = refreshed;
          }
        } catch (_) {
          // Best-effort post-load synchronization.
        }
      }

      final wireRes = resolveAuditWire();
      await auditLogger.logLlmIo(
        LlmIoAuditRecord(
          seq: llmSeq,
          turnIndex: turnIndex,
          timestamp: DateTime.now().toUtc(),
          sessionId: execContext.context.sessionId,
          pid: pid,
          parentPid: pcb.parentPid,
          processName: pcb.name,
          ring: pcb.ring,
          provider: model.provider.id,
          model: model.modelName,
          endpoint: effectiveResponse.endpoint,
          ok: true,
          promptTokens: usage.promptTokens,
          completionTokens: usage.completionTokens,
          totalTokens: usage.totalTokens,
          cachedTokens: usage.cachedTokens,
          cacheWriteTokens: usage.cacheWriteTokens,
          cacheHitRate: usage.cacheHitRate,
          costMicroUsd: usage.costMicroUsd,
          ttftMs: usage.ttftMs,
          durationMs: usage.durationMs,
          toolCallsCount: effectiveResponse.toolCalls.length,
          effectiveWindowTokens: effectiveWindowTokens,
          evictedPagesInStep: evictedPagesInStep,
          residentCleanPages: residentCleanPages,
          evictedCleanPages: evictedCleanPages,
          stalePagesCount: stalePagesCount,
          swappedDirtyPagesInStep: swappedDirtyPagesInStep,
          swappedDirtyPagesTotal: swappedDirtyPagesTotal,
          swappedTurnGroupsInStep: swappedTurnGroupsInStep,
          requestedReasoningEffort: wireRes.requested?.wireValue,
          effectiveReasoningEffort: wireRes.auditEffectiveValue,
          reasoningEffortShifted:
              wireRes.requested == null ? null : wireRes.shifted,
          cacheMissWarning: usage.cacheMissWarning,
          requestDebug: <String, dynamic>{
            'messageCount': projected.messages.length,
            'toolsCount': projected.tools.length,
          },
          responseDebug: <String, dynamic>{
            'finishReason': effectiveResponse.finishReason,
            'thoughtChars': effectiveResponse.thoughtText?.length ?? 0,
            'textChars': effectiveResponse.content.length,
          },
        ),
      );

      return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
        'provider': model.provider.id,
        'model': model.modelName,
        'canonicalModel': model.canonicalId,
        'endpoint': effectiveResponse.endpoint,
        'content': effectiveResponse.content,
        'thoughtText': effectiveResponse.thoughtText,
        'rawReasoningDetails': effectiveResponse.rawReasoningDetails,
        'finishReason': effectiveResponse.finishReason,
        'toolCalls': effectiveResponse.toolCalls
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
      });
    },
  );
}

/// Computes uncached prompt tokens with a strict `0` floor clamp when providers
/// report negative `cachedTokens` or `cachedTokens > promptTokens` ([D-907] §6.2).
int _computeUncachedPromptTokens(LlmUsageTelemetry usage) {
  final rawCached = usage.cachedTokens ?? 0;
  final safeCached = rawCached < 0 ? 0 : rawCached;
  return usage.promptTokens > safeCached ? usage.promptTokens - safeCached : 0;
}

/// Appends [note] strictly to the Segment 2 ephemeral tail of [prompt], leaving Segment 0 and Segment 1 untouched ([D-220]).
ProjectedPrompt _appendEphemeralTailNote(ProjectedPrompt prompt, String note) {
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
