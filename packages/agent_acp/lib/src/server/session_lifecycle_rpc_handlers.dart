import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart';

import 'acp_rpc_params.dart';

/// Handles ACP session lifecycle & configuration RPC methods ([D-1921]):
/// `initialize`, `session/new`, `session/set_config_option`, and `session/set_mode`.
class SessionLifecycleRpcHandlers {
  const SessionLifecycleRpcHandlers(this.host);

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
        'version': fmAgentOsVersion,
      },
      'agentCapabilities': <String, dynamic>{
        'promptCapabilities': <String, dynamic>{
          'embeddedContext': true,
          'image': true,
        },
        if (host.isServiceMounted('mcp_hub'))
          'mcpCapabilities': <String, dynamic>{
            'http': true,
            'sse': false,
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
        AcpMetaKeys.maxContextTokens,
        min: 1,
        message:
            'Invalid params: _meta["${AcpMetaKeys.maxContextTokens}"] must be a positive integer.',
      );
      metaAgentHomeDir = meta.optionalString(
        AcpMetaKeys.agentHomeDir,
        trim: true,
        rejectEmpty: true,
      );
      metaPersonaId = meta.optionalString(
        AcpMetaKeys.personaId,
        trim: true,
        rejectEmpty: true,
      );
      metaContextId = meta.optionalString(
        AcpMetaKeys.contextId,
        trim: true,
        rejectEmpty: true,
      );
      resumeExisting = meta.optionalBool(
        AcpMetaKeys.resume,
        defaultValue: true,
      );
    }

    final effectiveMaxContextTokens =
        sessionMaxContextTokens ?? host.config.maxContextTokens;
    final effectiveAgentHomeDir = metaAgentHomeDir ?? host.activeAgentHomeDir;

    final configuredFallbackCwd = host.config.fallbackCwd?.trim();
    final hasFallbackCwd =
        configuredFallbackCwd != null && configuredFallbackCwd.isNotEmpty;

    final trimmedCwd = rawCwd?.trim() ?? '';
    if (trimmedCwd.isEmpty &&
        effectiveAgentHomeDir == null &&
        !hasFallbackCwd) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: cwd must be a non-empty absolute path.',
      );
    }

    String? fallbackFromCwd;
    SyscallResult<ExecutionRoots> rootsRes;
    if (trimmedCwd.isEmpty &&
        effectiveAgentHomeDir == null &&
        hasFallbackCwd) {
      fallbackFromCwd = '';
      stderr.writeln(
        '[agent_os_daemon] cwd omitted; falling back to "$configuredFallbackCwd".',
      );
      rootsRes = ExecutionRootsResolver.resolve(
        cwd: configuredFallbackCwd,
        agentHomeDir: effectiveAgentHomeDir,
        personaId: metaPersonaId,
      );
    } else {
      rootsRes = ExecutionRootsResolver.resolve(
        cwd: trimmedCwd.isEmpty ? null : trimmedCwd,
        agentHomeDir: effectiveAgentHomeDir,
        personaId: metaPersonaId,
      );
      if (!rootsRes.ok &&
          hasFallbackCwd &&
          rootsRes.error!.reason == 'NOT_A_JJ_REPO') {
        final fallbackRes = ExecutionRootsResolver.resolve(
          cwd: configuredFallbackCwd,
          agentHomeDir: effectiveAgentHomeDir,
          personaId: metaPersonaId,
        );
        if (fallbackRes.ok) {
          fallbackFromCwd = trimmedCwd;
          stderr.writeln(
            '[agent_os_daemon] cwd "$trimmedCwd" is not a jj repository; falling back to "$configuredFallbackCwd".',
          );
          rootsRes = fallbackRes;
        }
      }
    }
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
      isFallback: fallbackFromCwd != null,
    );

    final ModelPolicy effectivePolicy;
    if (host.config.modelPolicy != null) {
      effectivePolicy = host.config.modelPolicy!;
    } else {
      final loadResult = ModelsConfigLoader(
        sessionCwd: normalizedCwd,
        agentHomeDir: roots.agentHomeDir,
        fallbackConfigDir: hasFallbackCwd ? configuredFallbackCwd : null,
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
          fallbackConfigDir: hasFallbackCwd ? configuredFallbackCwd : null,
        ),
        explicitOpenAiCompatBaseUrl: host.config.openAiCompatBaseUrl,
        providerBaseUrls: host.config.effectiveProviderBaseUrls,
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
      mergedMcpServers: sessionMcpSpecs,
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
        AcpMetaKeys.jj: <String, dynamic>{
          'jjChangeId': jjInfo.jjChangeId,
          'jjOpId': jjInfo.jjOpId,
          'txState': bootstrap.pcb.jjContext.state.name,
        },
        AcpMetaKeys.executionRoots: bootstrap.executionRoots.toJson(),
        AcpMetaKeys.fallbackFromCwd: ?fallbackFromCwd,
        AcpMetaKeys.sessionKey: managed.sessionKey.toJson(),
        AcpMetaKeys.runPhase: bootstrap.runPhase.wireValue,
        AcpMetaKeys.restored: opened.restored,
        AcpMetaKeys.pendingInput: managed.pendingInput?.toJson(),
      },
    };
  }

  Future<Map<String, dynamic>> onSetConfigOption(
    Map<String, dynamic> params,
  ) async {
    final session = host.requireSession(params);
    final reader = AcpRpcParams(params);
    final configId = params['configId'];

    if (configId == AcpConfigOptionIds.model) {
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

    if (configId == AcpConfigOptionIds.reasoningEffort) {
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
      if (transportType != 'stdio' && transportType != 'http') {
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: unsupported MCP transport "$rawType"; supported transports are "stdio" and "http".',
          data: const <String, dynamic>{
            'code': 'EINVAL',
            'reason': 'UNSUPPORTED_MCP_TRANSPORT',
          },
        );
      }
      final name = entryParams.requireString(
        'name',
        message: 'Invalid params: mcpServers entries require non-empty "name".',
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
      final idleTimeoutSeconds = entryParams.optionalInt(
        'idleTimeoutSeconds',
        min: 1,
        message:
            'Invalid params: mcpServers[].idleTimeoutSeconds must be a positive integer.',
      );

      if (transportType == 'http') {
        final url = entryParams.requireString(
          'url',
          message:
              'Invalid params: http mcpServers entries require non-empty "url".',
        );
        final allowPrivateNetwork = entryParams.optionalBool(
          'allowPrivateNetwork',
          defaultValue: false,
        );
        final headers = <McpHttpHeader>[];
        final rawHeaders = entryParams.optionalList(
          'headers',
          message: 'Invalid params: mcpServers[].headers must be a list.',
        );
        if (rawHeaders != null) {
          for (final entry in rawHeaders) {
            if (entry is! Map) {
              throw const JsonRpcException(
                JsonRpcErrorCodes.invalidParams,
                'Invalid params: mcpServers[].headers entries must be objects.',
              );
            }
            final headerParams = AcpRpcParams(Map<String, dynamic>.from(entry));
            final hName = headerParams.requireString(
              'name',
              message:
                  'Invalid params: mcpServers[].headers entries require non-empty "name" and string "value".',
            );
            final hVal = headerParams.requireString(
              'value',
              trim: false,
              allowEmpty: true,
              message:
                  'Invalid params: mcpServers[].headers entries require non-empty "name" and string "value".',
            );
            headers.add(McpHttpHeader(name: hName, value: hVal));
          }
        }
        specs.add(
          McpServerSpec.http(
            name: name,
            url: url,
            headers: headers,
            allowPrivateNetwork: allowPrivateNetwork,
            idleTimeoutSeconds: idleTimeoutSeconds,
          ),
        );
        continue;
      }

      final command = entryParams.requireString(
        'command',
        message:
            'Invalid params: mcpServers entries require non-empty "name" and "command".',
      );
      final cwd = entryParams.optionalString(
        'cwd',
        trim: true,
        rejectEmpty: true,
      );
      final args = entryParams.optionalStringList(
            'args',
            message:
                'Invalid params: mcpServers[].args must be a list of strings.',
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
          cwd: cwd,
          idleTimeoutSeconds: idleTimeoutSeconds,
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
}
