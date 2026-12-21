import 'dart:math';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:path/path.dart' as p;

import 'acp_rpc_params.dart';

/// Parsed `_meta` overrides for `session/prompt` ([D-1921]).
class _PromptMetaOptions {
  const _PromptMetaOptions({
    this.modelOverride,
    this.reasoningEffortOverride,
    this.hasReasoningEffortOverride = false,
    this.hasMetaReasoningEffortOverride = false,
    this.taskId,
    this.explicitTargetPersonaId,
    this.metaContextId,
    this.explicitPriority,
    this.executionMode = 'single',
  });

  final String? modelOverride;
  final String? reasoningEffortOverride;
  final bool hasReasoningEffortOverride;
  final bool hasMetaReasoningEffortOverride;
  final String? taskId;
  final String? explicitTargetPersonaId;
  final String? metaContextId;
  final ExecutionPriority? explicitPriority;
  final String executionMode;
}

/// Handles `session/prompt` and `_fm_agent_os/session_resume` RPC methods ([D-1921]).
class SessionPromptRpcHandlers {
  const SessionPromptRpcHandlers(this.host);

  final AcpServerHost host;

  Future<Map<String, dynamic>> onSessionPrompt(
    Map<String, dynamic> params,
  ) async {
    final session = await host.requireOrReloadSession(params);
    if (session.isPromptActive) {
      throw JsonRpcException(
        JsonRpcErrorCodes.serverError,
        'A prompt turn is already active for session "${session.sessionId}".',
        data: const <String, dynamic>{
          'code': 'ECONFLICT',
          'reason': 'PROMPT_ALREADY_ACTIVE',
        },
      );
    }

    final reader = AcpRpcParams(params);
    final rawPrompt = reader.requireList(
      'prompt',
      message: 'Invalid params: prompt must be a list of ContentBlock objects.',
    );

    final extracted = extractPromptInput(rawPrompt);
    final userInput = extracted.text;
    final rawImageBlocks = extracted.rawImages;
    if (userInput.isEmpty && rawImageBlocks.isEmpty) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: prompt must contain at least one non-empty text or image block.',
      );
    }

    final metaOpts = _parsePromptMeta(reader, session);
    final routed = await _resolvePromptTargetSession(
      session: session,
      userInput: userInput,
      metaOpts: metaOpts,
    );
    final effectiveSession = routed.session;
    final effectiveUserInput = routed.userInput;
    final explicitPriority = routed.priority;

    // Fail-closed ([D-2010] §6.3): a taskId-bound turn without a mounted
    // task service is rejected before image ingest / timeline side effects.
    final taskDelegate =
        metaOpts.taskId != null ? host.taskBoundRpcDelegate : null;
    if (metaOpts.taskId != null && taskDelegate == null) {
      throwTaskServiceNotMountedError();
    }

    // Fail-closed image validation, EXIF stripping, and context-scoped atomic blob persistence
    // strictly after `effectiveSession` routing and before any timeline/turn side effects ([D-1706], [D-1709]).
    final ingestedImages = await _ingestPromptImages(
      effectiveSession: effectiveSession,
      rawImageBlocks: rawImageBlocks,
    );

    // Automatic persistent chat timeline recording across Mode A and Mode B/C ([D-1406], [D-1415], [D-1706]).
    final timeline = await _recordUserChatTimeline(
      effectiveSession: effectiveSession,
      metaContextId: metaOpts.metaContextId,
      taskId: metaOpts.taskId,
      userInput: userInput,
      ingestedImages: ingestedImages,
    );

    final ActorTurnExecutionResult execution;
    final SessionRunPhase phaseBefore;
    if (taskDelegate != null) {
      final runRes = await taskDelegate.runTaskBoundPromptTurn(
        session: effectiveSession.managed,
        taskId: metaOpts.taskId!,
        userInput: effectiveUserInput,
        userImages: ingestedImages,
        executionMode: metaOpts.executionMode,
        explicitPriority: explicitPriority,
        modelOverride: metaOpts.modelOverride,
        reasoningEffortOverride: metaOpts.reasoningEffortOverride,
        hasReasoningEffortOverride: metaOpts.hasReasoningEffortOverride,
        hasExplicitReasoningEffortOverride:
            metaOpts.hasMetaReasoningEffortOverride,
        emitSessionTeamEvent: effectiveSession.mapper.emitTeamEvent,
      );
      if (!runRes.ok) {
        throwSyscallRpcError(
          runRes.error!,
          redactor: effectiveSession.bootstrap.redactor,
          mapEnoentToInvalidParams: true,
        );
      }
      execution = runRes.value!.execution;
      phaseBefore = runRes.value!.phaseBefore;
    } else {
      phaseBefore = effectiveSession.bootstrap.runPhase;
      final dynamicContextParts = <String>[];
      final mcpSummary =
          effectiveSession.bootstrap.renderDynamicContextSummary();
      if (mcpSummary.isNotEmpty) {
        dynamicContextParts.add(mcpSummary);
      }
      if (metaOpts.executionMode == 'parallel_team') {
        dynamicContextParts.add(
          AgentPrompts.buildParallelTeamInstruction(),
        );
      }
      final coreRes = await host.actorManager.runPrompt(
        sessionId: effectiveSession.sessionId,
        userInput: effectiveUserInput,
        userImages: ingestedImages,
        explicitPriority: explicitPriority,
        modelOverride: metaOpts.modelOverride,
        reasoningEffortOverride: metaOpts.reasoningEffortOverride,
        hasReasoningEffortOverride: metaOpts.hasReasoningEffortOverride,
        dynamicContextSummary:
            dynamicContextParts.isEmpty ? null : dynamicContextParts.join('\n'),
      );
      if (!coreRes.ok) {
        throwSyscallRpcError(
          coreRes.error!,
          redactor: effectiveSession.bootstrap.redactor,
          mapEnoentToInvalidParams: true,
        );
      }
      execution = coreRes.value!;
    }

    final result = execution.turnResult;

    if (timeline.store != null &&
        timeline.streamId != null &&
        result.finalText.trim().isNotEmpty) {
      await timeline.store!.append(
        ChatTimelineEntry(
          entryId: _nextChatEntryId('chat_bot'),
          streamContextId: timeline.streamId!,
          kind: ChatTimelineEntryKind.botMessage,
          timestampUtc: (host.config.clock ?? DateTime.now)()
              .toUtc()
              .toIso8601String(),
          personaId: timeline.personaId,
          displayName: effectiveSession.bootstrap.personaManifest?.displayName ??
              timeline.personaId,
          text: result.finalText.trim(),
          cwd: effectiveSession.bootstrap.executionRoots.targetWorkspaceDir,
        ),
      );
    }

    // Notify subscribers via Plane 3 EventBus when a Bootstrap session completes genesis commit (`bootstrap -> task`).
    if (phaseBefore == SessionRunPhase.bootstrap &&
        effectiveSession.bootstrap.runPhase == SessionRunPhase.task &&
        effectiveSession.bootstrap.executionRoots.agentHomeDir != null &&
        !host.isDisposed) {
      host.systemEventBus.publishKernel(
        'kernel.session.persona_bootstrapped',
        <String, dynamic>{
          'agentHomeDir':
              effectiveSession.bootstrap.executionRoots.agentHomeDir!,
          'personaId': effectiveSession.managed.sessionKey.personaId,
          'sessionId': effectiveSession.sessionId,
          'contextId': effectiveSession.managed.sessionKey.contextId,
          'runPhase': SessionRunPhase.task.wireValue,
        },
      );
    }

    return buildTurnRpcResponse(session: effectiveSession, result: result);
  }

  _PromptMetaOptions _parsePromptMeta(
    AcpRpcParams reader,
    AcpSessionEntry session,
  ) {
    final meta = reader.optionalObject(
      '_meta',
      fieldFormatter: (k) => '_meta["$k"]',
      message: 'Invalid params: _meta must be an object.',
    );
    if (meta == null) {
      return const _PromptMetaOptions();
    }

    final modelOverride = meta.optionalModelId(
      AcpMetaKeys.modelOverride,
      policy: session.modelPolicy,
      includeErrorData: false,
      rejectEmpty: true,
    );

    String? reasoningEffortOverride;
    var hasReasoningEffortOverride = false;
    var hasMetaReasoningEffortOverride = false;
    final parsedEffort = meta.optionalReasoningEffort(
      AcpMetaKeys.reasoningEffortOverride,
      rejectEmpty: true,
      fieldName: '_meta["${AcpMetaKeys.reasoningEffortOverride}"]',
    );
    if (parsedEffort != null) {
      hasMetaReasoningEffortOverride = true;
      hasReasoningEffortOverride = true;
      reasoningEffortOverride = parsedEffort.isExplicitDefault
          ? ReasoningEffort.defaultToken
          : parsedEffort.effort?.wireValue;
    }

    ExecutionPriority? explicitPriority;
    if (meta.containsKey(AcpMetaKeys.priority) &&
        meta.raw[AcpMetaKeys.priority] != null) {
      final rawPriority = meta.optionalString(
        AcpMetaKeys.priority,
        trim: false,
        message:
            'Invalid params: _meta["${AcpMetaKeys.priority}"] must be "high", "normal", or "low".',
      )!;
      explicitPriority = ExecutionPriority.tryParse(rawPriority);
      if (explicitPriority == null) {
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: unsupported _meta["${AcpMetaKeys.priority}"] "$rawPriority". Expected "high", "normal", or "low".',
        );
      }
    }

    final taskId = meta.optionalString(
      AcpMetaKeys.taskId,
      trim: true,
      rejectEmpty: true,
    );

    var executionMode = 'single';
    final rawExecMode = meta.optionalString(
      AcpMetaKeys.executionMode,
      trim: false,
      message:
          'Invalid params: _meta["${AcpMetaKeys.executionMode}"] must be "single" or "parallel_team".',
    );
    if (rawExecMode != null) {
      if (rawExecMode != 'single' && rawExecMode != 'parallel_team') {
        throw const JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: _meta["fm_agent_os/executionMode"] must be "single" or "parallel_team".',
        );
      }
      executionMode = rawExecMode;
    }

    final explicitTargetPersonaId = meta.optionalString(
      AcpMetaKeys.targetPersonaId,
      trim: true,
      rejectEmpty: true,
    );

    final metaContextId = meta.optionalString(
      AcpMetaKeys.contextId,
      trim: true,
      rejectEmpty: true,
    );

    return _PromptMetaOptions(
      modelOverride: modelOverride,
      reasoningEffortOverride: reasoningEffortOverride,
      hasReasoningEffortOverride: hasReasoningEffortOverride,
      hasMetaReasoningEffortOverride: hasMetaReasoningEffortOverride,
      taskId: taskId,
      explicitTargetPersonaId: explicitTargetPersonaId,
      metaContextId: metaContextId,
      explicitPriority: explicitPriority,
      executionMode: executionMode,
    );
  }

  Future<
      ({
        AcpSessionEntry session,
        String userInput,
        ExecutionPriority? priority,
      })> _resolvePromptTargetSession({
    required AcpSessionEntry session,
    required String userInput,
    required _PromptMetaOptions metaOpts,
  }) async {
    var effectiveSession = session;
    var effectiveUserInput = userInput;
    var explicitPriority = metaOpts.explicitPriority;
    final explicitTargetPersonaId = metaOpts.explicitTargetPersonaId;
    final requestedContextId =
        metaOpts.metaContextId ?? session.managed.sessionKey.contextId;
    final isDirectFixedChat = requestedContextId.startsWith('chat:direct:') ||
        explicitTargetPersonaId != null;

    if (metaOpts.taskId != null ||
        session.managed.lifecyclePolicy.executionCategory ==
            SessionExecutionCategory.autonomousTask ||
        !session.bootstrap.executionRoots.isBotMode ||
        session.bootstrap.executionRoots.agentHomeDir == null ||
        (explicitTargetPersonaId == null &&
            session.bootstrap.runPhase == SessionRunPhase.bootstrap)) {
      return (
        session: effectiveSession,
        userInput: effectiveUserInput,
        priority: explicitPriority,
      );
    }

    if (explicitTargetPersonaId != null) {
      final canonicalTarget = resolveExistingPersonaIdInBotHome(
        session.bootstrap.executionRoots.agentHomeDir!,
        explicitTargetPersonaId,
      );
      if (canonicalTarget == null) {
        throwSyscallRpcError(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'PERSONA_NOT_FOUND',
            message:
                'Target persona "$explicitTargetPersonaId" does not exist in Bot Home.',
            recoverable: true,
          ),
          redactor: session.bootstrap.redactor,
          mapEnoentToInvalidParams: true,
        );
      }
      final targetContext =
          metaOpts.metaContextId ?? 'chat:direct:$canonicalTarget';
      effectiveSession = await _openRoutedPersonaSessionIfDifferent(
        current: session,
        targetPersonaId: canonicalTarget,
        targetContextId: targetContext,
      );
      effectiveUserInput = userInput;
      explicitPriority ??= ExecutionPriority.high;
      if (canonicalTarget.toLowerCase() !=
          session.managed.sessionKey.personaId.toLowerCase()) {
        host.emitTeamEventNotification(
          TeamEvent(
            kind: TeamEventKind.mentionRouted,
            personaId: session.managed.sessionKey.personaId,
            targetPersonaId: canonicalTarget,
            contextId: targetContext,
            runPhase: effectiveSession.bootstrap.runPhase.wireValue,
            summary:
                'Routed chat message to @$canonicalTarget ($targetContext).',
            timestampUtc: (host.config.clock ?? DateTime.now)()
                .toUtc()
                .toIso8601String(),
          ),
        );
      }
      return (
        session: effectiveSession,
        userInput: effectiveUserInput,
        priority: explicitPriority,
      );
    }

    if (!isDirectFixedChat && userInput.isNotEmpty) {
      // Legacy `chat:main` / `session:*` compatibility fallback: allow leading `@<personaId>` mention routing.
      final routeRes = resolveChatTargetPersona(
        userInput: userInput,
        agentHomeDir: session.bootstrap.executionRoots.agentHomeDir,
        targetPersonaId: null,
        contextId: requestedContextId,
      );
      if (!routeRes.ok) {
        throwSyscallRpcError(
          routeRes.error!,
          redactor: session.bootstrap.redactor,
          mapEnoentToInvalidParams: true,
        );
      }
      final route = routeRes.value!;
      if (route.routedByMention) {
        effectiveSession = await _openRoutedPersonaSessionIfDifferent(
          current: session,
          targetPersonaId: route.personaId,
          targetContextId: route.contextId,
        );
        effectiveUserInput = route.effectiveUserInput;
        explicitPriority ??= route.priority;
        host.emitTeamEventNotification(
          TeamEvent(
            kind: TeamEventKind.mentionRouted,
            personaId: session.managed.sessionKey.personaId,
            targetPersonaId: route.personaId,
            contextId: route.contextId,
            runPhase: effectiveSession.bootstrap.runPhase.wireValue,
            summary:
                'Routed chat message to @${route.personaId} (${route.contextId}).',
            timestampUtc: (host.config.clock ?? DateTime.now)()
                .toUtc()
                .toIso8601String(),
          ),
        );
      }
    }

    return (
      session: effectiveSession,
      userInput: effectiveUserInput,
      priority: explicitPriority,
    );
  }

  Future<AcpSessionEntry> _openRoutedPersonaSessionIfDifferent({
    required AcpSessionEntry current,
    required String targetPersonaId,
    required String targetContextId,
  }) async {
    if (targetPersonaId.toLowerCase() ==
            current.managed.sessionKey.personaId.toLowerCase() &&
        targetContextId == current.managed.sessionKey.contextId) {
      return current;
    }
    final openRes = await host.actorManager.openOrRestoreSession(
      cwd: current.bootstrap.executionRoots.targetWorkspaceDir,
      agentHomeDir: current.bootstrap.executionRoots.agentHomeDir,
      personaId: targetPersonaId,
      contextId: targetContextId,
      resume: true,
    );
    if (!openRes.ok) {
      throwSyscallRpcError(
        openRes.error!,
        redactor: current.bootstrap.redactor,
        mapEnoentToInvalidParams: true,
      );
    }
    final routedSession = host.ensureAcpSession(
      openRes.value!.session,
      binding: AcpEventBinding(),
      modelPolicy: openRes.value!.session.bootstrap.modelPolicy,
    );
    if (routedSession.isPromptActive) {
      throw JsonRpcException(
        JsonRpcErrorCodes.serverError,
        'A prompt turn is already active for session "${routedSession.sessionId}".',
        data: const <String, dynamic>{
          'code': 'ECONFLICT',
          'reason': 'PROMPT_ALREADY_ACTIVE',
        },
      );
    }
    return routedSession;
  }

  Future<List<ImageAttachmentRef>> _ingestPromptImages({
    required AcpSessionEntry effectiveSession,
    required List<Map<String, dynamic>> rawImageBlocks,
  }) async {
    if (rawImageBlocks.isEmpty) {
      return const <ImageAttachmentRef>[];
    }
    final ingestor = InlineImageIngestor(
      blobStore: effectiveSession.bootstrap.mediaBlobStore,
      redactor: effectiveSession.bootstrap.redactor,
    );
    final ingestRes = await ingestor.ingestBatch(
      contextId: effectiveSession.managed.sessionKey.contextId,
      inputs: rawImageBlocks
          .map(InlineImageInput.fromRawBlock)
          .toList(growable: false),
    );
    if (!ingestRes.ok) {
      throwSyscallRpcError(
        ingestRes.error!,
        redactor: effectiveSession.bootstrap.redactor,
      );
    }
    return ingestRes.value!;
  }

  Future<
      ({
        ChatTimelineStore? store,
        String? streamId,
        String personaId,
      })> _recordUserChatTimeline({
    required AcpSessionEntry effectiveSession,
    required String? metaContextId,
    required String? taskId,
    required String userInput,
    required List<ImageAttachmentRef> ingestedImages,
  }) async {
    final effectiveRoots = effectiveSession.bootstrap.executionRoots;
    final effectivePersonaId = effectiveRoots.isBotMode
        ? effectiveSession.managed.sessionKey.personaId
        : 'mode_a';
    final effectiveContextId =
        metaContextId ?? effectiveSession.managed.sessionKey.contextId;
    final timelineStreamId = ChatTimelineStore.resolveStreamContextId(
      isBotMode: effectiveRoots.isBotMode,
      personaId: effectivePersonaId,
      contextId: effectiveContextId,
      hasTaskId: taskId != null,
    );
    if (timelineStreamId == null ||
        timelineStreamId == GroupChatOrchestrator.groupStreamContextId) {
      return (store: null, streamId: null, personaId: effectivePersonaId);
    }
    final stateRootDir = effectiveRoots.isBotMode
        ? effectiveRoots.agentHomeDir!
        : effectiveRoots.targetWorkspaceDir;
    final timelineStore = ChatTimelineStore(
      stateRootDir: stateRootDir,
      redactor: effectiveSession.bootstrap.redactor,
    );
    await timelineStore.append(
      ChatTimelineEntry(
        entryId: _nextChatEntryId('chat_user'),
        streamContextId: timelineStreamId,
        kind: ChatTimelineEntryKind.userMessage,
        timestampUtc: (host.config.clock ?? DateTime.now)()
            .toUtc()
            .toIso8601String(),
        personaId: 'human',
        displayName: 'User',
        text: userInput.isEmpty
            ? '[Attached ${ingestedImages.length} image(s)]'
            : userInput,
        cwd: effectiveRoots.targetWorkspaceDir,
        metadata: ingestedImages.isEmpty
            ? const <String, dynamic>{}
            : <String, dynamic>{
                'images': ingestedImages
                    .map((e) => e.toJson())
                    .toList(growable: false),
              },
      ),
    );
    return (
      store: timelineStore,
      streamId: timelineStreamId,
      personaId: effectivePersonaId,
    );
  }

  /// Restores a suspended session (including across daemon restarts) and resumes the turn ([D-817] §5.4, `TA-04`).
  Future<Map<String, dynamic>> onSessionResume(
    Map<String, dynamic> params,
  ) async {
    final reader = AcpRpcParams(params);
    final rawCwd = reader.optionalString('cwd', trim: true);
    final rawAgentHomeDir = reader.optionalString('agentHomeDir', trim: true);
    final rawSessionId = reader.optionalString('sessionId', trim: true);
    final rawPersonaId = reader.optionalString('personaId', trim: true);
    final rawContextId = reader.optionalString('contextId', trim: true);
    final rawAnswerText = reader.optionalString('answerText');
    final rawSelectedOption =
        reader.optionalString('selectedOption', trim: true);

    ExecutionPriority? explicitPriority;
    if (reader.containsKey('priority') && reader.raw['priority'] != null) {
      final rawPriority = reader.optionalString(
        'priority',
        trim: false,
        message:
            'Invalid params: priority must be "high", "normal", or "low".',
      )!;
      explicitPriority = ExecutionPriority.tryParse(rawPriority);
      if (explicitPriority == null) {
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: unsupported priority "$rawPriority".',
        );
      }
    }

    final modelOverride = reader.optionalModelId(
      'modelOverride',
      includeErrorData: true,
      rejectEmpty: true,
    );

    String? reasoningEffortOverride;
    var hasReasoningEffortOverride = false;
    final parsedEffort = reader.optionalReasoningEffort(
      'reasoningEffortOverride',
      rejectEmpty: true,
      fieldName: 'reasoningEffortOverride',
    );
    if (parsedEffort != null) {
      hasReasoningEffortOverride = true;
      reasoningEffortOverride = parsedEffort.isExplicitDefault
          ? ReasoningEffort.defaultToken
          : parsedEffort.effort?.wireValue;
    }

    final effectiveAgentHomeDir =
        (rawAgentHomeDir != null && rawAgentHomeDir.isNotEmpty)
            ? rawAgentHomeDir
            : host.activeAgentHomeDir;
    if (effectiveAgentHomeDir != null && effectiveAgentHomeDir.isNotEmpty) {
      host.knownAgentHomeDirs
          .add(p.normalize(p.absolute(effectiveAgentHomeDir)));
    }

    final binding = AcpEventBinding();
    final resumeRes = await host.actorManager.resumeSession(
      cwd: rawCwd,
      agentHomeDir: effectiveAgentHomeDir,
      sessionId: rawSessionId,
      personaId: rawPersonaId,
      contextId: rawContextId,
      answerText: rawAnswerText ?? '',
      selectedOption: rawSelectedOption,
      modelOverride: modelOverride,
      reasoningEffortOverride: reasoningEffortOverride,
      hasReasoningEffortOverride: hasReasoningEffortOverride,
      explicitPriority: explicitPriority,
      customizeConfig: (base) {
        final effectivePolicy = host.resolvePolicyForConfig(base);
        return host.customizeBootstrapConfig(
          base: base,
          effectivePolicy: effectivePolicy,
          effectiveMaxContextTokens: host.config.maxContextTokens,
          mergedMcpServers: host.config.mcpServers,
          binding: binding,
        );
      },
    );

    if (!resumeRes.ok) {
      throwSyscallRpcError(
        resumeRes.error!,
        mapEnoentToInvalidParams: true,
      );
    }

    final execRes = resumeRes.value!;
    final session = host.ensureAcpSession(
      execRes.session,
      binding: binding,
      modelPolicy: execRes.session.bootstrap.modelPolicy,
    );
    return buildTurnRpcResponse(
      session: session,
      result: execRes.turnResult,
      includeRootSessionId: true,
    );
  }

  Future<Map<String, dynamic>> buildTurnRpcResponse({
    required AcpSessionEntry session,
    required AgentTurnResult result,
    bool includeRootSessionId = false,
  }) async {
    final jjInfo = await session.bootstrap.jjDriver.getAuditInfo();
    final redactor = session.bootstrap.redactor;

    final turnSummary = <String, dynamic>{
      'sessionId': session.sessionId,
      'sessionKey': session.managed.sessionKey.toJson(),
      'turnIndex': result.turnIndex,
      'ok': result.ok,
      'stopReasonDetail': result.stopReason.wireName,
      'suspended': result.isSuspended,
      'pendingInput': result.pendingInput?.toJson(),
      'blockReport': result.blockReport?.toJson(),
      'runPhase': session.bootstrap.runPhase.wireValue,
      'snapshotGeneration': session.bootstrap.snapshotGeneration,
      'activePages': session.bootstrap.pcb.memory.pageTable.pages.length,
      'model': result.model?.canonicalId,
      'reasoningEffort': result.reasoningEffort?.wireValue,
      'steps': result.steps,
      'toolCallsExecuted': result.toolCallsExecuted,
      'jjChangeId': jjInfo.jjChangeId,
      'jjOpId': jjInfo.jjOpId,
      'txState': session.bootstrap.pcb.jjContext.state.name,
      'totalTokensUsed': session.bootstrap.pcb.quotaUsage.totalTokensUsed,
      'activeChildProcesses':
          session.bootstrap.pcb.quotaUsage.activeChildProcesses,
      'spawnedChildrenCount':
          session.bootstrap.workerHost?.spawnedChildrenCount ?? 0,
      ...session.mapper.buildTurnSummaryPagingMeta(
        session.bootstrap.pcb.memory,
      ),
      if (result.usage != null)
        'usage': <String, dynamic>{
          'promptTokens': result.usage!.promptTokens,
          'completionTokens': result.usage!.completionTokens,
          'totalTokens': result.usage!.totalTokens,
          'cachedTokens': result.usage!.cachedTokens,
          'cacheWriteTokens': result.usage!.cacheWriteTokens,
          'cacheHitRate': result.usage!.cacheHitRate,
          'costMicroUsd': result.usage!.costMicroUsd,
          'ttftMs': result.usage!.ttftMs,
          'durationMs': result.usage!.durationMs,
        },
      if (!result.ok && result.error != null)
        'error': redactor.redactJson(result.error!.toJson()),
    };

    if (result.ok) {
      return <String, dynamic>{
        'stopReason': result.stopReason.acpStopReason,
        if (includeRootSessionId) 'sessionId': session.sessionId,
        '_meta': <String, dynamic>{
          AcpMetaKeys.turnSummary: turnSummary,
        },
      };
    }

    final err = result.error!;
    switch (err.code) {
      case SyscallErrorCode.ecancelled:
        return <String, dynamic>{
          'stopReason': 'cancelled',
          if (includeRootSessionId) 'sessionId': session.sessionId,
          '_meta': <String, dynamic>{
            AcpMetaKeys.turnSummary: turnSummary,
          },
        };
      case SyscallErrorCode.edquot:
        return <String, dynamic>{
          'stopReason': 'max_tokens',
          if (includeRootSessionId) 'sessionId': session.sessionId,
          '_meta': <String, dynamic>{
            AcpMetaKeys.turnSummary: turnSummary,
          },
        };
      case SyscallErrorCode.eperm:
      case SyscallErrorCode.eacces:
        return <String, dynamic>{
          'stopReason': 'refusal',
          if (includeRootSessionId) 'sessionId': session.sessionId,
          '_meta': <String, dynamic>{
            AcpMetaKeys.turnSummary: turnSummary,
          },
        };
      default:
        throwSyscallRpcError(err, redactor: redactor);
    }
  }

  /// Extracts combined text and raw `type == 'image'` blocks from ACP `session/prompt` ([D-1706]).
  static ({String text, List<Map<String, dynamic>> rawImages})
      extractPromptInput(List<dynamic> rawPrompt) {
    final parts = <String>[];
    final rawImages = <Map<String, dynamic>>[];
    for (final item in rawPrompt) {
      if (item is! Map) {
        throw const JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: each prompt element must be a ContentBlock object.',
        );
      }
      final block = Map<String, dynamic>.from(item);
      final type = block['type'];
      if (type == 'text') {
        final text = block['text'];
        if (text is String && text.trim().isNotEmpty) {
          parts.add(text);
        }
      } else if (type == 'resource') {
        final rawRes = block['resource'];
        if (rawRes is Map) {
          final text = rawRes['text'];
          final uri = rawRes['uri'];
          if (text is String && text.trim().isNotEmpty) {
            parts.add(uri is String ? '[$uri]\n$text' : text);
          }
        }
      } else if (type == 'image') {
        rawImages.add(block);
      }
    }
    return (
      text: parts.join('\n').trim(),
      rawImages: List<Map<String, dynamic>>.unmodifiable(rawImages),
    );
  }

  static String extractPromptText(List<dynamic> rawPrompt) {
    final parts = <String>[];
    for (final item in rawPrompt) {
      if (item is! Map) {
        continue;
      }
      final block = Map<String, dynamic>.from(item);
      final type = block['type'];
      if (type == 'text') {
        final text = block['text'];
        if (text is String && text.trim().isNotEmpty) {
          parts.add(text);
        }
      } else if (type == 'resource') {
        final rawRes = block['resource'];
        if (rawRes is Map) {
          final text = rawRes['text'];
          final uri = rawRes['uri'];
          if (text is String && text.trim().isNotEmpty) {
            parts.add(uri is String ? '[$uri]\n$text' : text);
          }
        }
      }
    }
    return parts.join('\n').trim();
  }

  static int _chatEntrySeq = 0;

  String _nextChatEntryId(String prefix) {
    _chatEntrySeq += 1;
    final ms =
        (host.config.clock ?? DateTime.now)().toUtc().millisecondsSinceEpoch;
    final rand = Random.secure()
        .nextInt(0xFFFF)
        .toRadixString(16)
        .padLeft(4, '0');
    return '${prefix}_${ms}_${_chatEntrySeq}_$rand';
  }
}
