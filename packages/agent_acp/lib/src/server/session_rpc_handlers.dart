import 'dart:io';
import 'dart:math';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;

import '../json_rpc_peer.dart';
import 'acp_rpc_params.dart';

/// Handles ACP session lifecycle, prompt execution, status, and process control RPCs ([D-1311], [D-1314]).
///
/// Covers: `initialize`, `session/new`, `session/set_config_option`, `session/set_mode`,
/// `session/prompt`, `_fm_agent_os/session_resume`, `_fm_agent_os/status`,
/// `_fm_agent_os/signal`, and `_fm_agent_os/processes`.
class SessionRpcHandlers {
  const SessionRpcHandlers(this.host);

  final AcpServerHost host;

  Map<String, dynamic> onInitialize(Map<String, dynamic> params) {
    final reader = AcpRpcParams(params);
    reader.optionalInt(
      'protocolVersion',
      message: 'Invalid params: protocolVersion must be an integer.',
    );

    return <String, dynamic>{
      'protocolVersion': host.acpProtocolVersion,
      'agentInfo': <String, dynamic>{
        'name': 'fm-agent-os',
        'version': '0.1.0',
      },
      'agentCapabilities': <String, dynamic>{
        'promptCapabilities': <String, dynamic>{
          'embeddedContext': true,
          'image': true,
        },
      },
      'authMethods': const <Object>[],
    };
  }

  Future<Map<String, dynamic>> onSessionNew(
    Map<String, dynamic> params,
  ) async {
    final reader = AcpRpcParams(params);
    final rawCwd = reader.optionalString(
      'cwd',
      message: 'Invalid params: cwd must be a non-empty absolute path.',
    );
    final rawMcpServers = reader.optionalList(
      'mcpServers',
      message: 'Invalid params: mcpServers must be a list.',
    );
    final sessionMcpSpecs = parseSessionMcpServers(rawMcpServers);
    final mergedMcpServers = mergeMcpServers(
      cliSpecs: host.config.mcpServers,
      sessionSpecs: sessionMcpSpecs,
    );

    int? sessionMaxContextTokens;
    String? metaAgentHomeDir;
    String? metaPersonaId;
    String? metaContextId;
    var resumeExisting = true;
    final meta = reader.optionalObject(
      '_meta',
      fieldFormatter: (k) => '_meta["$k"]',
      message: 'Invalid params: _meta must be an object.',
    );
    if (meta != null) {
      sessionMaxContextTokens = meta.optionalInt(
        'fm_agent_os/maxContextTokens',
        min: 1,
        message:
            'Invalid params: _meta["fm_agent_os/maxContextTokens"] must be a positive integer.',
      );
      metaAgentHomeDir = meta.optionalString(
        'fm_agent_os/agentHomeDir',
        trim: true,
        rejectEmpty: true,
      );
      metaPersonaId = meta.optionalString(
        'fm_agent_os/personaId',
        trim: true,
        rejectEmpty: true,
      );
      metaContextId = meta.optionalString(
        'fm_agent_os/contextId',
        trim: true,
        rejectEmpty: true,
      );
      resumeExisting = meta.optionalBool(
        'fm_agent_os/resume',
        defaultValue: true,
      );
    }

    final effectiveMaxContextTokens =
        sessionMaxContextTokens ?? host.config.maxContextTokens;
    final effectiveAgentHomeDir = metaAgentHomeDir ?? host.activeAgentHomeDir;

    final trimmedCwd = rawCwd?.trim() ?? '';
    if (trimmedCwd.isEmpty && effectiveAgentHomeDir == null) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: cwd must be a non-empty absolute path.',
      );
    }

    final rootsRes = ExecutionRootsResolver.resolve(
      cwd: trimmedCwd.isEmpty ? null : trimmedCwd,
      agentHomeDir: effectiveAgentHomeDir,
      personaId: metaPersonaId,
    );
    if (!rootsRes.ok) {
      throwSyscallRpcError(
        rootsRes.error!,
        mapEnoentToInvalidParams: true,
      );
    }
    final roots = rootsRes.value!;
    final normalizedCwd = roots.targetWorkspaceDir;
    if (roots.agentHomeDir != null) {
      host.knownAgentHomeDirs.add(roots.agentHomeDir!);
    }
    host.recordActiveWorkspaceFromSession(
      cwd: normalizedCwd,
      agentHomeDir: roots.agentHomeDir,
    );

    final ModelPolicy effectivePolicy;
    if (host.config.modelPolicy != null) {
      effectivePolicy = host.config.modelPolicy!;
    } else {
      final loadResult = ModelsConfigLoader(
        sessionCwd: normalizedCwd,
        agentHomeDir: roots.agentHomeDir,
      ).load();
      for (final warning in loadResult.warnings) {
        stderr.writeln('[models_config] $warning');
      }
      host.providerQueue.applyModelsConfig(loadResult.config);
      effectivePolicy = ModelPolicy(
        config: loadResult.config,
        envLoader: LlmEnvLoader(
          sessionCwd: normalizedCwd,
          agentHomeDir: roots.agentHomeDir,
        ),
        explicitOpenAiCompatBaseUrl: host.config.openAiCompatBaseUrl,
      );
    }

    final rawStartupModel = host.config.startupModel?.trim();
    final hasStartupModel =
        rawStartupModel != null && rawStartupModel.isNotEmpty;
    if (hasStartupModel || !roots.isBotMode) {
      final targetModelStr = hasStartupModel
          ? rawStartupModel
          : (host.config.startupFallbackModel?.trim().isNotEmpty == true
              ? host.config.startupFallbackModel!.trim()
              : ModelResolver.stage1DefaultModelId);
      final parsedTarget = ModelIdentifier.parse(targetModelStr);
      if (!parsedTarget.ok) {
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          parsedTarget.error!.message,
          data: parsedTarget.error!.toJson(),
        );
      }
      final startupPolicyErr =
          effectivePolicy.validateModel(parsedTarget.value!);
      if (startupPolicyErr != null) {
        final message = hasStartupModel
            ? startupPolicyErr.message
            : 'Default startup model "$targetModelStr" is disabled or excluded by .agent_os/models.json. Specify an allowed model via --model <providerId>/<modelName>.';
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          message,
          data: startupPolicyErr.toJson(),
        );
      }
    }

    // Lazy catalog resolution on first session/new (`TA-05`: never called during daemon startup or context inspect).
    final catalogEntries =
        await host.modelCatalogService.resolveOptions(effectivePolicy);
    final dynamicCatalog = catalogEntries
        .map(
          (entry) => AcpModelOption(
            value: entry.id,
            name: entry.displayName,
            description: entry.description,
          ),
        )
        .toList(growable: false);

    final binding = AcpEventBinding();
    final openRes = await host.openOrRestoreWithAcpWiring(
      cwd: normalizedCwd,
      agentHomeDir: roots.agentHomeDir,
      personaId: roots.personaId,
      contextId: metaContextId,
      resume: resumeExisting,
      effectivePolicy: effectivePolicy,
      effectiveMaxContextTokens: effectiveMaxContextTokens,
      mergedMcpServers: mergedMcpServers,
      binding: binding,
    );

    if (!openRes.ok) {
      throwSyscallRpcError(
        openRes.error!,
        mapEnoentToInvalidParams: true,
      );
    }

    final opened = openRes.value!;
    final managed = opened.session;
    final bootstrap = managed.bootstrap;

    if (!opened.restored && mergedMcpServers.isNotEmpty) {
      final mcpConnRes = await bootstrap.connectMcpServers(mergedMcpServers);
      if (!mcpConnRes.ok) {
        throwSyscallRpcError(
          mcpConnRes.error!,
          redactor: bootstrap.redactor,
        );
      }
    }

    final session = host.ensureAcpSession(
      managed,
      binding: binding,
      initialCatalog: dynamicCatalog,
      modelPolicy: effectivePolicy,
    );
    session.ensureModelInOptions(bootstrap.modelResolver.effectiveModelString());

    final jjInfo = await bootstrap.jjDriver.getAuditInfo();

    return <String, dynamic>{
      'sessionId': session.sessionId,
      'configOptions': session.buildConfigOptions(),
      '_meta': <String, dynamic>{
        'fm_agent_os/jj': <String, dynamic>{
          'jjChangeId': jjInfo.jjChangeId,
          'jjOpId': jjInfo.jjOpId,
          'txState': bootstrap.pcb.jjContext.state.name,
        },
        'fm_agent_os/executionRoots': bootstrap.executionRoots.toJson(),
        'fm_agent_os/sessionKey': managed.sessionKey.toJson(),
        'fm_agent_os/runPhase': bootstrap.runPhase.wireValue,
        'fm_agent_os/restored': opened.restored,
        'fm_agent_os/pendingInput': managed.pendingInput?.toJson(),
      },
    };
  }

  Future<Map<String, dynamic>> onSetConfigOption(
    Map<String, dynamic> params,
  ) async {
    final session = host.requireSession(params);
    final reader = AcpRpcParams(params);
    final configId = params['configId'];

    if (configId == 'model') {
      final value = reader.requireString(
        'value',
        trim: false,
        allowEmpty: false,
        message:
            'Invalid params: value must be a non-empty "<providerId>/<modelName>" string.',
      );
      final trimmedValue = value.trim();
      if (trimmedValue.isEmpty) {
        throw const JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: value must be a non-empty "<providerId>/<modelName>" string.',
        );
      }

      if (trimmedValue == 'default' || trimmedValue == '__auto__') {
        session.bootstrap.modelResolver.clearSessionModel();
        session.ensureModelInOptions(
          session.bootstrap.modelResolver.effectiveModelString(),
        );
        if (session.bootstrap.executionRoots.isBotMode ||
            session.managed.isSuspended) {
          await host.actorManager.saveSessionSnapshot(session.managed);
        }
        return <String, dynamic>{
          'configOptions': session.buildConfigOptions(),
        };
      }

      final res = session.bootstrap.processRunner.setSessionModel(value);
      if (!res.ok) {
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          res.error!.message,
          data: res.error!.toJson(),
        );
      }

      session.ensureModelInOptions(res.value!.canonicalId);
      if (session.bootstrap.executionRoots.isBotMode ||
          session.managed.isSuspended) {
        await host.actorManager.saveSessionSnapshot(session.managed);
      }
      return <String, dynamic>{
        'configOptions': session.buildConfigOptions(),
      };
    }

    if (configId == 'reasoning_effort') {
      final value = reader.requireString(
        'value',
        trim: false,
        allowEmpty: false,
        message:
            'Invalid params: value must be "default" or a valid reasoning effort level.',
      );
      if (value.trim().isEmpty) {
        throw const JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: value must be "default" or a valid reasoning effort level.',
        );
      }
      final parsed = ReasoningEffort.parseOptional(value, fieldName: 'value');
      if (!parsed.ok) {
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          parsed.error!.message,
          data: parsed.error!.toJson(),
        );
      }

      final res =
          session.bootstrap.processRunner.setSessionReasoningEffort(value);
      if (!res.ok) {
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          res.error!.message,
          data: res.error!.toJson(),
        );
      }

      if (session.bootstrap.executionRoots.isBotMode ||
          session.managed.isSuspended) {
        await host.actorManager.saveSessionSnapshot(session.managed);
      }
      return <String, dynamic>{
        'configOptions': session.buildConfigOptions(),
      };
    }

    throw JsonRpcException(
      JsonRpcErrorCodes.invalidParams,
      'Invalid params: unsupported configId "$configId".',
    );
  }

  Map<String, dynamic> onSetMode(Map<String, dynamic> params) {
    final session = host.requireSession(params);
    final reader = AcpRpcParams(params);
    session.modeId = reader.requireString(
      'modeId',
      message: 'Invalid params: modeId must be a non-empty string.',
    );
    return <String, dynamic>{};
  }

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

    String? modelOverride;
    String? reasoningEffortOverride;
    var hasReasoningEffortOverride = false;
    var hasMetaReasoningEffortOverride = false;
    String? taskId;
    String? explicitTargetPersonaId;
    String? metaContextId;
    ExecutionPriority? explicitPriority;
    var executionMode = 'single';

    final meta = reader.optionalObject(
      '_meta',
      fieldFormatter: (k) => '_meta["$k"]',
      message: 'Invalid params: _meta must be an object.',
    );
    if (meta != null) {
      modelOverride = meta.optionalModelId(
        'fm_agent_os/modelOverride',
        policy: session.modelPolicy,
        includeErrorData: false,
        rejectEmpty: true,
      );

      final parsedEffort = meta.optionalReasoningEffort(
        'fm_agent_os/reasoningEffortOverride',
        rejectEmpty: true,
        fieldName: '_meta["fm_agent_os/reasoningEffortOverride"]',
      );
      if (parsedEffort != null) {
        hasMetaReasoningEffortOverride = true;
        hasReasoningEffortOverride = true;
        reasoningEffortOverride = parsedEffort.isExplicitDefault
            ? ReasoningEffort.defaultToken
            : parsedEffort.effort?.wireValue;
      }

      if (meta.containsKey('fm_agent_os/priority') &&
          meta.raw['fm_agent_os/priority'] != null) {
        final rawPriority = meta.optionalString(
          'fm_agent_os/priority',
          trim: false,
          message:
              'Invalid params: _meta["fm_agent_os/priority"] must be "high", "normal", or "low".',
        )!;
        explicitPriority = ExecutionPriority.tryParse(rawPriority);
        if (explicitPriority == null) {
          throw JsonRpcException(
            JsonRpcErrorCodes.invalidParams,
            'Invalid params: unsupported _meta["fm_agent_os/priority"] "$rawPriority". Expected "high", "normal", or "low".',
          );
        }
      }

      taskId = meta.optionalString(
        'fm_agent_os/taskId',
        trim: true,
        rejectEmpty: true,
      );

      final rawExecMode = meta.optionalString(
        'fm_agent_os/executionMode',
        trim: false,
        message:
            'Invalid params: _meta["fm_agent_os/executionMode"] must be "single" or "parallel_team".',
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

      explicitTargetPersonaId = meta.optionalString(
        'fm_agent_os/targetPersonaId',
        trim: true,
        rejectEmpty: true,
      );

      metaContextId = meta.optionalString(
        'fm_agent_os/contextId',
        trim: true,
        rejectEmpty: true,
      );
    }

    // Apply `@<personaId>` mention / explicit targetPersonaId routing for Bot Mode chat prompts ([D-910] §2.2, [D-1415]).
    // Direct fixed-profile chats (`chat:direct:*`) and explicit `targetPersonaId` calls MUST NOT be
    // hijacked by a leading `@other` mention in the message body ([D-1415], REQ-03).
    var effectiveSession = session;
    var effectiveUserInput = userInput;
    final requestedContextId =
        metaContextId ?? session.managed.sessionKey.contextId;
    final isDirectFixedChat = requestedContextId.startsWith('chat:direct:') ||
        explicitTargetPersonaId != null;

    if (taskId == null &&
        !session.managed.isCardBoundSession &&
        session.bootstrap.executionRoots.isBotMode &&
        session.bootstrap.executionRoots.agentHomeDir != null &&
        (explicitTargetPersonaId != null ||
            session.bootstrap.runPhase != SessionRunPhase.bootstrap)) {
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
        final targetContext = metaContextId ?? 'chat:direct:$canonicalTarget';
        if (canonicalTarget.toLowerCase() !=
                session.managed.sessionKey.personaId.toLowerCase() ||
            targetContext != session.managed.sessionKey.contextId) {
          final openRes = await host.actorManager.openOrRestoreSession(
            cwd: session.bootstrap.executionRoots.targetWorkspaceDir,
            agentHomeDir: session.bootstrap.executionRoots.agentHomeDir,
            personaId: canonicalTarget,
            contextId: targetContext,
            resume: true,
          );
          if (!openRes.ok) {
            throwSyscallRpcError(
              openRes.error!,
              redactor: session.bootstrap.redactor,
              mapEnoentToInvalidParams: true,
            );
          }
          effectiveSession = host.ensureAcpSession(
            openRes.value!.session,
            binding: AcpEventBinding(),
            modelPolicy: openRes.value!.session.bootstrap.modelPolicy,
          );
          if (effectiveSession.isPromptActive) {
            throw JsonRpcException(
              JsonRpcErrorCodes.serverError,
              'A prompt turn is already active for session "${effectiveSession.sessionId}".',
              data: const <String, dynamic>{
                'code': 'ECONFLICT',
                'reason': 'PROMPT_ALREADY_ACTIVE',
              },
            );
          }
        }
        // Preserve full userInput verbatim without stripping leading @mentions.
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
      } else if (!isDirectFixedChat && userInput.isNotEmpty) {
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
          if (route.personaId.toLowerCase() !=
                  session.managed.sessionKey.personaId.toLowerCase() ||
              route.contextId != session.managed.sessionKey.contextId) {
            final openRes = await host.actorManager.openOrRestoreSession(
              cwd: session.bootstrap.executionRoots.targetWorkspaceDir,
              agentHomeDir: session.bootstrap.executionRoots.agentHomeDir,
              personaId: route.personaId,
              contextId: route.contextId,
              resume: true,
            );
            if (!openRes.ok) {
              throwSyscallRpcError(
                openRes.error!,
                redactor: session.bootstrap.redactor,
                mapEnoentToInvalidParams: true,
              );
            }
            effectiveSession = host.ensureAcpSession(
              openRes.value!.session,
              binding: AcpEventBinding(),
              modelPolicy: openRes.value!.session.bootstrap.modelPolicy,
            );
            if (effectiveSession.isPromptActive) {
              throw JsonRpcException(
                JsonRpcErrorCodes.serverError,
                'A prompt turn is already active for session "${effectiveSession.sessionId}".',
                data: const <String, dynamic>{
                  'code': 'ECONFLICT',
                  'reason': 'PROMPT_ALREADY_ACTIVE',
                },
              );
            }
          }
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
    }

    // Fail-closed image validation, EXIF stripping, and context-scoped atomic blob persistence
    // strictly after `effectiveSession` routing and before any timeline/turn side effects ([D-1706], [D-1709]).
    var ingestedImages = const <ImageAttachmentRef>[];
    if (rawImageBlocks.isNotEmpty) {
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
      ingestedImages = ingestRes.value!;
    }

    // Automatic persistent chat timeline recording across Mode A (`chat:direct:mode_a`)
    // and Mode B/C (`chat:direct:<personaId>`) ([D-1406], [D-1415], [D-1706]).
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
    final ChatTimelineStore? timelineStore;
    if (timelineStreamId != null &&
        timelineStreamId != GroupChatOrchestrator.groupStreamContextId) {
      final stateRootDir = effectiveRoots.isBotMode
          ? effectiveRoots.agentHomeDir!
          : effectiveRoots.targetWorkspaceDir;
      timelineStore = ChatTimelineStore(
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
    } else {
      timelineStore = null;
    }

    final runRes = await host.taskBoundTurnRunner.runTurn(
      session: effectiveSession.managed,
      userInput: effectiveUserInput,
      userImages: ingestedImages,
      taskId: taskId,
      executionMode: executionMode,
      explicitPriority: explicitPriority,
      modelOverride: modelOverride,
      reasoningEffortOverride: reasoningEffortOverride,
      hasReasoningEffortOverride: hasReasoningEffortOverride,
      hasExplicitReasoningEffortOverride: hasMetaReasoningEffortOverride,
      onTaskStarted: (task) {
        effectiveSession.mapper.emitTeamEvent(<String, dynamic>{
          'kind': 'task_started',
          'task': task.toJson(),
        });
      },
      onTaskCompleted: (task, cascadedTasks) {
        effectiveSession.mapper.emitTeamEvent(<String, dynamic>{
          'kind': 'task_completed',
          'task': task.toJson(),
          'cascadedTasks': ?cascadedTasks,
        });
      },
    );
    if (!runRes.ok) {
      throwSyscallRpcError(
        runRes.error!,
        redactor: effectiveSession.bootstrap.redactor,
        mapEnoentToInvalidParams: true,
      );
    }

    final outcome = runRes.value!;
    final result = outcome.execution.turnResult;

    if (timelineStore != null &&
        timelineStreamId != null &&
        result.finalText.trim().isNotEmpty) {
      await timelineStore.append(
        ChatTimelineEntry(
          entryId: _nextChatEntryId('chat_bot'),
          streamContextId: timelineStreamId,
          kind: ChatTimelineEntryKind.botMessage,
          timestampUtc: (host.config.clock ?? DateTime.now)()
              .toUtc()
              .toIso8601String(),
          personaId: effectivePersonaId,
          displayName: effectiveSession.bootstrap.personaManifest?.displayName ??
              effectivePersonaId,
          text: result.finalText.trim(),
          cwd: effectiveRoots.targetWorkspaceDir,
        ),
      );
    }

    // Notify clients immediately when a Bootstrap session completes genesis commit (`bootstrap -> task`).
    if (outcome.phaseBefore == SessionRunPhase.bootstrap &&
        effectiveSession.bootstrap.runPhase == SessionRunPhase.task &&
        effectiveSession.bootstrap.executionRoots.agentHomeDir != null &&
        !host.isDisposed) {
      final bootEvent = GrowthEvent(
        agentHomeDir: effectiveSession.bootstrap.executionRoots.agentHomeDir!,
        personaId: effectiveSession.managed.sessionKey.personaId,
        jobId: 'bootstrap_${effectiveSession.sessionId}',
        kind: 'persona_bootstrapped',
        contextId: effectiveSession.managed.sessionKey.contextId,
        runPhase: SessionRunPhase.task.wireValue,
      );
      host.emitGrowthEventNotification(bootEvent);
    }

    return buildTurnRpcResponse(session: effectiveSession, result: result);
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

  Future<Map<String, dynamic>> onStatus(Map<String, dynamic> params) async {
    final queueStatus = <String, dynamic>{
      for (final entry in host.providerQueue.snapshotStatus().entries)
        entry.key: entry.value.toJson(),
    };

    // Daemon-wide diagnostics when `sessionId` is omitted (`TA-02`, [D-816] §4.4).
    if (!params.containsKey('sessionId') || params['sessionId'] == null) {
      var pending = 0;
      var running = 0;
      var conflictPending = 0;
      for (final home in host.knownAgentHomeDirs) {
        final counts = await host.jobScheduler.statusCountsForAgentHome(home);
        pending += counts['pending'] ?? 0;
        running += counts['running'] ?? 0;
        conflictPending += counts['conflictPending'] ?? 0;
      }
      return <String, dynamic>{
        'daemonPid': pid,
        'activeSessionCount': host.actorManager.activeSessionCount,
        'evictedSessionCount': host.actorManager.evictedSessionCount,
        'providerQueue': queueStatus,
        'board': host.buildBoardStatusSummary(),
        'runtimeSettings': host.getRuntimeSettingsJson(),
        'backgroundJobs': <String, int>{
          'pending': pending,
          'running': running,
          'conflictPending': conflictPending,
        },
      };
    }

    final session = await host.requireOrReloadSession(params);
    final jjInfo = await session.bootstrap.jjDriver.getAuditInfo();
    final tx = session.bootstrap.pcb.jjContext;
    final effortResolver = session.bootstrap.reasoningEffortResolver;
    final effortDetail = effortResolver.resolveDetailed().value;
    final modelResolver = session.bootstrap.modelResolver;
    final resolvedModel = modelResolver.resolveDetailed();
    final primarySessionModel = <String, dynamic>{
      'effectiveModel': resolvedModel.ok
          ? resolvedModel.value!.model.canonicalId
          : modelResolver.effectiveModelString(),
      'selectedLayer': resolvedModel.ok
          ? resolvedModel.value!.layer.wireValue
          : 'policy_blocked',
      'sessionSelectedModel': modelResolver.sessionSelectedModel,
    };
    return <String, dynamic>{
      'daemonPid': pid,
      'sessionId': session.sessionId,
      'executionRoots': session.bootstrap.executionRoots.toJson(),
      'sessionKey': session.managed.sessionKey.toJson(),
      'runPhase': session.bootstrap.runPhase.wireValue,
      'snapshotGeneration': session.bootstrap.snapshotGeneration,
      'suspended': session.managed.isSuspended,
      'pendingInput': session.managed.pendingInput?.toJson(),
      'blockReport': session.managed.blockReport?.toJson(),
      'model': session.bootstrap.modelResolver.effectiveModelString(),
      'selectedReasoningEffort': effortResolver.sessionSelectedWireValue,
      'reasoningEffort': effortDetail?.effort?.wireValue,
      'reasoningEffortLayer':
          (effortDetail?.layer ?? ReasoningEffortResolutionLayer.unspecified)
              .wireValue,
      'modeId': session.modeId,
      'jjChangeId': jjInfo.jjChangeId,
      'jjOpId': jjInfo.jjOpId,
      'txState': tx.state.name,
      'baseOpId': tx.baseOpId,
      'parentChangeId': tx.parentChangeId,
      'totalTokensUsed': session.bootstrap.pcb.quotaUsage.totalTokensUsed,
      'activeChildProcesses':
          session.bootstrap.pcb.quotaUsage.activeChildProcesses,
      'spawnedChildrenCount':
          session.bootstrap.workerHost?.spawnedChildrenCount ?? 0,
      ...session.mapper.buildTurnSummaryPagingMeta(
        session.bootstrap.pcb.memory,
      ),
      'providerQueue': queueStatus,
      'board': host.buildBoardStatusSummary(
        coordinator: session.bootstrap.boardCoordinator,
      ),
      'runtimeSettings': host.getRuntimeSettingsJson(),
      'primarySessionModel': primarySessionModel,
      'configOptions': session.buildConfigOptions(),
    };
  }

  /// Returns current daemon runtime step limits and startup model settings ([D-1505], [D-1513]).
  Map<String, dynamic> onRuntimeSettingsGet(Map<String, dynamic> params) {
    final reader = AcpRpcParams(params);
    reader.optionalNonEmptyString('sessionId');
    return host.getRuntimeSettingsJson();
  }

  /// Atomically updates chat/kanban ReAct step limits and resynchronizes all resident sessions ([D-1505], [D-1513]).
  Map<String, dynamic> onRuntimeSettingsSet(Map<String, dynamic> params) {
    final reader = AcpRpcParams(params);
    reader.optionalNonEmptyString('sessionId');
    const invalidStepsData = <String, dynamic>{
      'code': 'EINVAL',
      'reason': 'INVALID_MAX_STEPS',
    };
    final chatMaxSteps = reader.optionalInt(
      'chatMaxStepsPerTurn',
      min: LeadAgent.minAllowedStepsPerTurn,
      max: LeadAgent.maxAllowedStepsPerTurn,
      message:
          'EINVAL: INVALID_MAX_STEPS: chatMaxStepsPerTurn must be an integer between ${LeadAgent.minAllowedStepsPerTurn} and ${LeadAgent.maxAllowedStepsPerTurn}.',
      data: invalidStepsData,
    );
    final kanbanMaxSteps = reader.optionalInt(
      'kanbanMaxStepsPerTurn',
      min: LeadAgent.minAllowedStepsPerTurn,
      max: LeadAgent.maxAllowedStepsPerTurn,
      message:
          'EINVAL: INVALID_MAX_STEPS: kanbanMaxStepsPerTurn must be an integer between ${LeadAgent.minAllowedStepsPerTurn} and ${LeadAgent.maxAllowedStepsPerTurn}.',
      data: invalidStepsData,
    );
    if (chatMaxSteps == null && kanbanMaxSteps == null) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'EINVAL: INVALID_MAX_STEPS: At least one of chatMaxStepsPerTurn or kanbanMaxStepsPerTurn must be specified.',
        data: invalidStepsData,
      );
    }
    return host.updateRuntimeSettings(
      chatMaxStepsPerTurn: chatMaxSteps,
      kanbanMaxStepsPerTurn: kanbanMaxSteps,
    );
  }

  Future<Map<String, dynamic>> onSignal(Map<String, dynamic> params) async {
    final session = host.requireSession(params);
    final reader = AcpRpcParams(params);
    final rawSignal = reader.requireString(
      'signal',
      message:
          'Invalid params: signal must be "SIGSTOP", "SIGCONT", or "SIGKILL".',
    );
    final signalKind = ProcessSignalKind.tryParse(rawSignal);
    if (signalKind == null) {
      throw JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: unsupported signal "$rawSignal".',
      );
    }

    final targetPid = reader.optionalInt(
      'pid',
      min: 1,
      message: 'Invalid params: pid must be a positive integer.',
    );
    final taskId = reader.optionalNonEmptyString('taskId');
    final constraintMessage = reader.optionalString(
      'constraintMessage',
      trim: true,
    );
    final cascadeChildren = reader.optionalBool(
      'cascadeChildren',
      defaultValue: true,
    );

    final dispatchRes = await host.processSignalDispatcher.dispatch(
      session: session.managed,
      signal: signalKind,
      pid: targetPid,
      taskId: taskId,
      constraintMessage: constraintMessage,
      cascadeChildren: cascadeChildren,
    );
    if (!dispatchRes.ok) {
      throwSyscallRpcError(
        dispatchRes.error!,
        redactor: session.bootstrap.redactor,
      );
    }

    final outcome = dispatchRes.value!;
    session.mapper.emitTeamEvent(outcome.toTeamEventPayload());
    return outcome.toRpcResponse();
  }

  Future<Map<String, dynamic>> onProcesses(Map<String, dynamic> params) async {
    final session = host.requireSession(params);
    final jjInfo = await session.bootstrap.jjDriver.getAuditInfo();
    final rootPcb = session.bootstrap.pcb;
    final children = session.bootstrap.workerHost?.snapshotProcesses() ??
        const <Map<String, dynamic>>[];

    return <String, dynamic>{
      'lead': <String, dynamic>{
        'pid': rootPcb.pid,
        'state': rootPcb.state.name,
        'isSuspended': rootPcb.suspendController.isSuspended,
        'jjChangeId': jjInfo.jjChangeId,
        'jjOpId': jjInfo.jjOpId,
      },
      'processes': children,
    };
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
          'fm_agent_os/turnSummary': turnSummary,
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
            'fm_agent_os/turnSummary': turnSummary,
          },
        };
      case SyscallErrorCode.edquot:
        return <String, dynamic>{
          'stopReason': 'max_tokens',
          if (includeRootSessionId) 'sessionId': session.sessionId,
          '_meta': <String, dynamic>{
            'fm_agent_os/turnSummary': turnSummary,
          },
        };
      case SyscallErrorCode.eperm:
      case SyscallErrorCode.eacces:
        return <String, dynamic>{
          'stopReason': 'refusal',
          if (includeRootSessionId) 'sessionId': session.sessionId,
          '_meta': <String, dynamic>{
            'fm_agent_os/turnSummary': turnSummary,
          },
        };
      default:
        throwSyscallRpcError(err, redactor: redactor);
    }
  }

  static List<McpServerSpec> parseSessionMcpServers(List<dynamic>? rawList) {
    if (rawList == null || rawList.isEmpty) {
      return const <McpServerSpec>[];
    }
    final seenNames = <String>{};
    final specs = <McpServerSpec>[];
    for (final item in rawList) {
      if (item is! Map) {
        throw const JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: each mcpServers entry must be an object.',
        );
      }
      final entryParams = AcpRpcParams(Map<String, dynamic>.from(item));
      final rawType = item['type'];
      final transportType = rawType == null
          ? 'stdio'
          : (rawType is String ? rawType.trim().toLowerCase() : '');
      if (transportType != 'stdio') {
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: unsupported MCP transport "$rawType"; only "stdio" is supported.',
          data: const <String, dynamic>{
            'code': 'EINVAL',
            'reason': 'UNSUPPORTED_MCP_TRANSPORT',
          },
        );
      }
      final name = entryParams.requireString(
        'name',
        message:
            'Invalid params: mcpServers entries require non-empty "name" and "command".',
      );
      final command = entryParams.requireString(
        'command',
        message:
            'Invalid params: mcpServers entries require non-empty "name" and "command".',
      );
      if (!seenNames.add(name)) {
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'EINVAL: DUPLICATE_MCP_SERVER_NAME: Duplicate MCP server name "$name".',
          data: const <String, dynamic>{
            'code': 'EINVAL',
            'reason': 'DUPLICATE_MCP_SERVER_NAME',
          },
        );
      }
      final args = entryParams.optionalStringList(
            'args',
            message: 'Invalid params: mcpServers[].args must be a list of strings.',
          ) ??
          const <String>[];
      final env = <McpEnvVar>[];
      final rawEnv = entryParams.optionalList(
        'env',
        message: 'Invalid params: mcpServers[].env must be a list.',
      );
      if (rawEnv != null) {
        for (final entry in rawEnv) {
          if (entry is! Map) {
            throw const JsonRpcException(
              JsonRpcErrorCodes.invalidParams,
              'Invalid params: mcpServers[].env entries must be objects.',
            );
          }
          final envParams = AcpRpcParams(Map<String, dynamic>.from(entry));
          final eName = envParams.requireString(
            'name',
            message:
                'Invalid params: mcpServers[].env entries require non-empty "name" and string "value".',
          );
          final eVal = envParams.requireString(
            'value',
            trim: false,
            allowEmpty: true,
            message:
                'Invalid params: mcpServers[].env entries require non-empty "name" and string "value".',
          );
          env.add(McpEnvVar(name: eName, value: eVal));
        }
      }
      specs.add(
        McpServerSpec(
          name: name,
          command: command,
          args: args,
          env: env,
        ),
      );
    }
    return specs;
  }

  static List<McpServerSpec> mergeMcpServers({
    required List<McpServerSpec> cliSpecs,
    required List<McpServerSpec> sessionSpecs,
  }) {
    final byName = <String, McpServerSpec>{};
    for (final spec in cliSpecs) {
      byName[spec.name.trim()] = spec;
    }
    for (final spec in sessionSpecs) {
      byName[spec.name.trim()] = spec;
    }
    return byName.values.toList(growable: false);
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
