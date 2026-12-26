import 'dart:convert';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart'
    show
        ServiceCommandBindingContext,
        ServiceCommandEffect,
        ServiceCommandSpec,
        ServiceExposureTier,
        SyscallExposurePolicy;

import '../mcp_hub_acl.dart';
import '../mcp_hub_broker.dart';
import '../mcp_hub_config.dart';
import '../mcp_output_quarantine.dart';

/// Complete set of canonical command names declared in `McpHubSystemService.manifest` ([D-2810]).
const Set<String> mcpHubCommandNames = <String>{
  'list_servers',
  'search_tools',
  'describe_tool',
  'call_tool',
};

const SyscallExposurePolicy _mcpHubExposurePolicy = SyscallExposurePolicy(
  minStage: 3,
  allowedInBootstrapPhase: false,
  allowedInRing2: true,
  allowedInRing3: false,
  allowedInWebResearcher: false,
  allowedInConsultSession: false,
  allowedInGroupChat: false,
);

const Map<String, dynamic> _listServersInputSchema = <String, dynamic>{
  'type': 'object',
  'properties': <String, dynamic>{},
  'additionalProperties': false,
};

const Map<String, dynamic> _searchToolsInputSchema = <String, dynamic>{
  'type': 'object',
  'properties': <String, dynamic>{
    'query': <String, dynamic>{
      'type': 'string',
      'description':
          'Optional case-insensitive keyword filter matched against tool name, title, description, and server name.',
    },
    'server': <String, dynamic>{
      'type': 'string',
      'description':
          'Optional MCP server name to restrict search to a single permitted server.',
    },
    'limit': <String, dynamic>{
      'type': 'integer',
      'minimum': 1,
      'maximum': 50,
      'description':
          'Maximum number of lightweight tool summaries to return (1..50, default 15).',
    },
    'refresh': <String, dynamic>{
      'type': 'boolean',
      'description':
          'When true, forces a fresh tools/list fetch from target server(s) instead of using cached tool metadata.',
    },
  },
  'additionalProperties': false,
};

const Map<String, dynamic> _describeToolInputSchema = <String, dynamic>{
  'type': 'object',
  'properties': <String, dynamic>{
    'server': <String, dynamic>{
      'type': 'string',
      'description': 'Target MCP server name.',
    },
    'tool': <String, dynamic>{
      'type': 'string',
      'description': 'Exact MCP tool name on the target server.',
    },
  },
  'required': <String>['server', 'tool'],
  'additionalProperties': false,
};

const Map<String, dynamic> _callToolInputSchema = <String, dynamic>{
  'type': 'object',
  'properties': <String, dynamic>{
    'server': <String, dynamic>{
      'type': 'string',
      'description': 'Target MCP server name.',
    },
    'tool': <String, dynamic>{
      'type': 'string',
      'description': 'Exact MCP tool name to invoke.',
    },
    'arguments': <String, dynamic>{
      'type': 'object',
      'description':
          'Optional JSON object of arguments passed to the external MCP tool (defaults to {}).',
    },
  },
  'required': <String>['server', 'tool'],
  'additionalProperties': false,
};

/// Single-source builder assembling the 4 Progressive Disclosure `discoverable`
/// [ServiceCommandSpec]s (`list_servers`, `search_tools`, `describe_tool`,
/// `call_tool`) for `McpHubSystemService.manifest` ([D-2809], [D-2810], [D-2811]).
List<ServiceCommandSpec> buildMcpHubCommandSpecs({
  required McpHubBroker Function() brokerProvider,
  McpHubAclEvaluator aclEvaluator = const McpHubAclEvaluator(),
  McpOutputQuarantine quarantine = const McpOutputQuarantine(),
  McpHttpSsrfPolicy? ssrfPolicy,
  bool runSsrfPrecheck = true,
}) {
  final effectiveSsrfPolicy = ssrfPolicy ?? const McpHttpSsrfPolicy();

  SyscallError? checkSessionBoundary(
    ServiceCommandBindingContext sessionContext,
    ProcessControlBlock pcb,
  ) {
    return aclEvaluator.evaluateSessionBoundary(
      ring: pcb.ring,
      runPhase: sessionContext.bootstrap.runPhase,
      isGroupChatSession: sessionContext.bootstrap.isGroupChatSession,
      isConsultSession: sessionContext.bootstrap.isConsultSession,
    );
  }

  Future<SyscallResult<McpHubEffectiveConfig>> resolveConfig(
    ServiceCommandBindingContext sessionContext,
  ) {
    final broker = brokerProvider();
    final roots = sessionContext.bootstrap.executionRoots;
    return broker.resolveEffectiveConfig(
      workspaceHostRoot: roots.targetWorkspaceDir,
      agentHomeDir: roots.agentHomeDir,
      sessionId: sessionContext.sessionId,
    );
  }

  Future<SyscallError?> precheckServerAndTool({
    required ServiceCommandBindingContext sessionContext,
    required ProcessControlBlock pcb,
    required String serverName,
    String? toolName,
    bool checkSsrf = false,
  }) async {
    final boundaryErr = checkSessionBoundary(sessionContext, pcb);
    if (boundaryErr != null) {
      return boundaryErr;
    }

    final configRes = await resolveConfig(sessionContext);
    if (!configRes.ok) {
      return configRes.error;
    }
    final config = configRes.value!;
    final entry = config.serverByName(serverName);
    if (entry == null) {
      return SyscallError(
        code: SyscallErrorCode.enoent,
        reason: 'MCP_SERVER_NOT_FOUND',
        message: 'MCP server "$serverName" is not configured in this scope.',
        recoverable: false,
      );
    }

    final personaId = sessionContext.bootstrap.executionRoots.personaId;
    final decision = toolName == null
        ? aclEvaluator.evaluateServerAccess(
            acl: config.acl,
            server: entry,
            personaId: personaId,
          )
        : aclEvaluator.evaluateToolAccess(
            acl: config.acl,
            server: entry,
            toolName: toolName,
            personaId: personaId,
          );
    if (!decision.allowed) {
      return decision.error;
    }

    if (checkSsrf && runSsrfPrecheck && entry.spec.isHttp) {
      final url = entry.spec.url ?? '';
      final ssrfRes = await effectiveSsrfPolicy.resolveAndValidate(
        url,
        allowPrivateNetwork: entry.spec.allowPrivateNetwork,
      );
      if (!ssrfRes.ok) {
        return ssrfRes.error;
      }
    }

    return null;
  }

  return <ServiceCommandSpec>[
    // -------------------------------------------------------------------------
    // 1. list_servers (discoverable)
    // -------------------------------------------------------------------------
    ServiceCommandSpec(
      name: 'list_servers',
      description:
          'List external MCP servers permitted for the current persona together with connection status and cached tool counts (no secrets exposed).',
      inputSchema: _listServersInputSchema,
      example: const <String, dynamic>{},
      effect: ServiceCommandEffect.read,
      requiredRight: CapRight.read,
      exposureTier: ServiceExposureTier.discoverable,
      exposurePolicy: _mcpHubExposurePolicy,
      opensPassGateOnMutation: false,
      applyIoCap: true,
      cappedTextFields: const <String>[],
      displayKind: 'read',
      formatDisplayTitle: (_) => 'List MCP servers',
      validateArgs: (args) {
        if (args.isNotEmpty) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message: 'list_servers accepts no arguments.',
            recoverable: true,
          );
        }
        return null;
      },
      checkPreconditions: (sessionContext, pcb, _) async =>
          checkSessionBoundary(sessionContext, pcb),
      evaluatePolicy: (_, _, _) async => RingDecision.allow,
      resultSummaryBuilder: (_, result) {
        if (!result.ok || result.value == null) {
          return null;
        }
        final servers = result.value!['servers'];
        return <String, dynamic>{
          'count': servers is List ? servers.length : 0,
        };
      },
      handler: (sessionContext, _) async {
        final broker = brokerProvider();
        final roots = sessionContext.bootstrap.executionRoots;
        final configRes = await resolveConfig(sessionContext);
        if (!configRes.ok) {
          return SyscallResult<Map<String, dynamic>>.failure(configRes.error!);
        }
        final config = configRes.value!;
        final snapshots = broker.buildSnapshots(
          config: config,
          workspaceHostRoot: roots.targetWorkspaceDir,
          agentHomeDir: roots.agentHomeDir,
          sessionId: sessionContext.sessionId,
        );

        final allowedList = <Map<String, dynamic>>[];
        for (final snap in snapshots) {
          final decision = aclEvaluator.evaluateServerAccess(
            acl: config.acl,
            server: snap.entry,
            personaId: roots.personaId,
          );
          if (!decision.allowed) {
            continue;
          }
          allowedList.add(<String, dynamic>{
            'name': snap.entry.name,
            'transportType': snap.entry.spec.transportType,
            'status': snap.status.wireName,
            'cachedToolCount': snap.cachedToolCount,
            'approvalPolicy': decision.approvalPolicy.wireName,
          });
        }

        return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
          'servers': allowedList,
        });
      },
    ),

    // -------------------------------------------------------------------------
    // 2. search_tools (discoverable)
    // -------------------------------------------------------------------------
    ServiceCommandSpec(
      name: 'search_tools',
      description:
          'Search permitted external MCP tools and return lightweight metadata (server, name, sanitized summary) without full inputSchema.',
      inputSchema: _searchToolsInputSchema,
      example: const <String, dynamic>{'query': 'issue', 'limit': 10},
      effect: ServiceCommandEffect.read,
      requiredRight: CapRight.read,
      exposureTier: ServiceExposureTier.discoverable,
      exposurePolicy: _mcpHubExposurePolicy,
      opensPassGateOnMutation: false,
      applyIoCap: true,
      cappedTextFields: const <String>[],
      displayKind: 'read',
      formatDisplayTitle: (args) {
        final q = args['query'];
        if (q is String && q.trim().isNotEmpty) {
          return 'Search MCP tools: ${q.trim()}';
        }
        final srv = args['server'];
        if (srv is String && srv.trim().isNotEmpty) {
          return 'Search MCP tools on ${srv.trim()}';
        }
        return 'Search MCP tools';
      },
      validateArgs: (args) {
        for (final key in args.keys) {
          if (key != 'query' &&
              key != 'server' &&
              key != 'limit' &&
              key != 'refresh') {
            return SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_ARGS',
              message: 'Unexpected argument "$key" for search_tools.',
              recoverable: true,
            );
          }
        }
        final rawQuery = args['query'];
        if (rawQuery != null && rawQuery is! String) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message: 'Argument "query" must be a string.',
            recoverable: true,
          );
        }
        final rawServer = args['server'];
        if (rawServer != null &&
            (rawServer is! String || rawServer.trim().isEmpty)) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message: 'Argument "server" must be a non-empty string.',
            recoverable: true,
          );
        }
        final rawLimit = args['limit'];
        if (rawLimit != null &&
            (rawLimit is! int || rawLimit < 1 || rawLimit > 50)) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message: 'Argument "limit" must be an integer between 1 and 50.',
            recoverable: true,
          );
        }
        final rawRefresh = args['refresh'];
        if (rawRefresh != null && rawRefresh is! bool) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message: 'Argument "refresh" must be a boolean.',
            recoverable: true,
          );
        }
        return null;
      },
      checkPreconditions: (sessionContext, pcb, innerArgs) async {
        final rawServer = innerArgs['server'];
        if (rawServer is String && rawServer.trim().isNotEmpty) {
          return precheckServerAndTool(
            sessionContext: sessionContext,
            pcb: pcb,
            serverName: rawServer.trim(),
            checkSsrf: false,
          );
        }
        return checkSessionBoundary(sessionContext, pcb);
      },
      evaluatePolicy: (_, _, _) async => RingDecision.allow,
      resultSummaryBuilder: (_, result) {
        if (!result.ok || result.value == null) {
          return null;
        }
        final tools = result.value!['tools'];
        return <String, dynamic>{
          'returned': tools is List ? tools.length : 0,
          'totalMatched': result.value!['totalMatched'],
          'truncated': result.value!['truncated'],
        };
      },
      handler: (sessionContext, execContext) async {
        final broker = brokerProvider();
        final roots = sessionContext.bootstrap.executionRoots;
        final configRes = await resolveConfig(sessionContext);
        if (!configRes.ok) {
          return SyscallResult<Map<String, dynamic>>.failure(configRes.error!);
        }
        final config = configRes.value!;

        final query = (execContext.args['query'] as String?)?.trim() ?? '';
        final serverFilter = (execContext.args['server'] as String?)?.trim();
        final limit = (execContext.args['limit'] as int?) ?? 15;
        final refresh = (execContext.args['refresh'] as bool?) ?? false;

        final List<McpHubServerEntry> targetServers;
        if (serverFilter != null && serverFilter.isNotEmpty) {
          final entry = config.serverByName(serverFilter);
          if (entry == null) {
            return SyscallResult<Map<String, dynamic>>.failure(
              SyscallError(
                code: SyscallErrorCode.enoent,
                reason: 'MCP_SERVER_NOT_FOUND',
                message:
                    'MCP server "$serverFilter" is not configured in this scope.',
                recoverable: false,
              ),
            );
          }
          final decision = aclEvaluator.evaluateServerAccess(
            acl: config.acl,
            server: entry,
            personaId: roots.personaId,
          );
          if (!decision.allowed) {
            return SyscallResult<Map<String, dynamic>>.failure(decision.error!);
          }
          targetServers = <McpHubServerEntry>[entry];
        } else {
          targetServers = aclEvaluator.filterAllowedServers(
            acl: config.acl,
            servers: config.servers,
            personaId: roots.personaId,
          );
        }

        final queryTokens = query.isEmpty
            ? const <String>[]
            : query
                  .toLowerCase()
                  .split(RegExp(r'\s+'))
                  .where((t) => t.isNotEmpty)
                  .toList(growable: false);

        final matchedTools = <McpToolDescriptor>[];
        final errors = <Map<String, dynamic>>[];

        for (final entry in targetServers) {
          final toolsRes = await broker.listToolsForEntry(
            entry: entry,
            workspaceHostRoot: roots.targetWorkspaceDir,
            agentHomeDir: roots.agentHomeDir,
            sessionId: sessionContext.sessionId,
            defaultIdleTimeoutSeconds: config.defaultIdleTimeoutSeconds,
            refresh: refresh,
          );
          if (!toolsRes.ok) {
            final err = toolsRes.error!;
            errors.add(<String, dynamic>{
              'server': entry.name,
              'reason': err.reason,
              'message': quarantine.sanitizeText(
                err.message,
                redactor: broker.redactor,
              ),
            });
            continue;
          }

          final allowedTools = aclEvaluator.filterAllowedTools(
            acl: config.acl,
            server: entry,
            tools: toolsRes.value!,
            personaId: roots.personaId,
          );
          for (final tool in allowedTools) {
            if (queryTokens.isEmpty) {
              matchedTools.add(tool);
              continue;
            }
            final haystack =
                '${tool.serverName} ${tool.name} ${tool.title ?? ''} ${tool.description ?? ''}'
                    .toLowerCase();
            final allMatch = queryTokens.every(haystack.contains);
            if (allMatch) {
              matchedTools.add(tool);
            }
          }
        }

        matchedTools.sort((a, b) {
          final cmp = a.serverName.compareTo(b.serverName);
          return cmp != 0 ? cmp : a.name.compareTo(b.name);
        });

        final totalMatched = matchedTools.length;
        final truncated = totalMatched > limit;
        final summaries = matchedTools
            .take(limit)
            .map(
              (tool) => quarantine.quarantineToolSummary(
                tool,
                redactor: broker.redactor,
              ),
            )
            .toList(growable: false);

        return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
          'tools': summaries,
          'totalMatched': totalMatched,
          'truncated': truncated,
          'errors': errors,
        });
      },
    ),

    // -------------------------------------------------------------------------
    // 3. describe_tool (discoverable)
    // -------------------------------------------------------------------------
    ServiceCommandSpec(
      name: 'describe_tool',
      description:
          'Fetch the quarantined description and full inputSchema for a single permitted external MCP tool.',
      inputSchema: _describeToolInputSchema,
      example: const <String, dynamic>{
        'server': 'docs_mcp',
        'tool': 'search_docs',
      },
      effect: ServiceCommandEffect.read,
      requiredRight: CapRight.read,
      exposureTier: ServiceExposureTier.discoverable,
      exposurePolicy: _mcpHubExposurePolicy,
      opensPassGateOnMutation: false,
      applyIoCap: true,
      cappedTextFields: const <String>['description'],
      displayKind: 'read',
      formatDisplayTitle: (args) {
        final s = (args['server'] as String?)?.trim() ?? '?';
        final t = (args['tool'] as String?)?.trim() ?? '?';
        return 'Describe MCP tool: $s.$t';
      },
      validateArgs: (args) {
        for (final key in args.keys) {
          if (key != 'server' && key != 'tool') {
            return SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_ARGS',
              message: 'Unexpected argument "$key" for describe_tool.',
              recoverable: true,
            );
          }
        }
        final rawServer = args['server'];
        if (rawServer is! String || rawServer.trim().isEmpty) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message: 'Argument "server" must be a non-empty string.',
            recoverable: true,
          );
        }
        final rawTool = args['tool'];
        if (rawTool is! String || rawTool.trim().isEmpty) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message: 'Argument "tool" must be a non-empty string.',
            recoverable: true,
          );
        }
        return null;
      },
      checkPreconditions: (sessionContext, pcb, innerArgs) =>
          precheckServerAndTool(
            sessionContext: sessionContext,
            pcb: pcb,
            serverName: (innerArgs['server'] as String).trim(),
            toolName: (innerArgs['tool'] as String).trim(),
            checkSsrf: true,
          ),
      evaluatePolicy: (_, _, _) async => RingDecision.allow,
      resultSummaryBuilder: (_, result) {
        if (!result.ok || result.value == null) {
          return null;
        }
        return <String, dynamic>{
          'server': result.value!['server'],
          'name': result.value!['name'],
          'approvalRequired': result.value!['approvalRequired'],
        };
      },
      handler: (sessionContext, execContext) async {
        final broker = brokerProvider();
        final roots = sessionContext.bootstrap.executionRoots;
        final serverName = (execContext.args['server'] as String).trim();
        final toolName = (execContext.args['tool'] as String).trim();

        final configRes = await resolveConfig(sessionContext);
        if (!configRes.ok) {
          return SyscallResult<Map<String, dynamic>>.failure(configRes.error!);
        }
        final config = configRes.value!;
        final entry = config.serverByName(serverName);
        if (entry == null) {
          return SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: SyscallErrorCode.enoent,
              reason: 'MCP_SERVER_NOT_FOUND',
              message:
                  'MCP server "$serverName" is not configured in this scope.',
              recoverable: false,
            ),
          );
        }

        final decision = aclEvaluator.evaluateToolAccess(
          acl: config.acl,
          server: entry,
          toolName: toolName,
          personaId: roots.personaId,
        );
        if (!decision.allowed) {
          return SyscallResult<Map<String, dynamic>>.failure(decision.error!);
        }

        final toolsRes = await broker.listToolsForEntry(
          entry: entry,
          workspaceHostRoot: roots.targetWorkspaceDir,
          agentHomeDir: roots.agentHomeDir,
          sessionId: sessionContext.sessionId,
          defaultIdleTimeoutSeconds: config.defaultIdleTimeoutSeconds,
        );
        if (!toolsRes.ok) {
          return SyscallResult<Map<String, dynamic>>.failure(toolsRes.error!);
        }

        McpToolDescriptor? found;
        for (final t in toolsRes.value!) {
          if (t.name == toolName) {
            found = t;
            break;
          }
        }
        if (found == null) {
          return SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: SyscallErrorCode.enoent,
              reason: 'MCP_TOOL_NOT_FOUND',
              message:
                  'Tool "$toolName" was not found on MCP server "$serverName".',
              recoverable: false,
            ),
          );
        }

        return SyscallResult<Map<String, dynamic>>.success(
          quarantine.quarantineToolDescriptor(
            found,
            approvalRequired: decision.approvalPolicy == McpApprovalPolicy.ask,
            redactor: broker.redactor,
          ),
        );
      },
    ),

    // -------------------------------------------------------------------------
    // 4. call_tool (discoverable)
    // -------------------------------------------------------------------------
    ServiceCommandSpec(
      name: 'call_tool',
      description:
          'Invoke a permitted external MCP tool through Ring 0 approval and return quarantined, boundary-tagged output.',
      inputSchema: _callToolInputSchema,
      example: const <String, dynamic>{
        'server': 'docs_mcp',
        'tool': 'search_docs',
        'arguments': <String, dynamic>{'query': 'auth'},
      },
      effect: ServiceCommandEffect.write,
      requiredRight: CapRight.mcpCall,
      exposureTier: ServiceExposureTier.discoverable,
      exposurePolicy: _mcpHubExposurePolicy,
      opensPassGateOnMutation: false,
      applyIoCap: true,
      cappedTextFields: const <String>['content'],
      displayKind: 'execute',
      formatDisplayTitle: (args) {
        final s = (args['server'] as String?)?.trim() ?? '?';
        final t = (args['tool'] as String?)?.trim() ?? '?';
        return 'Call MCP tool: $s.$t';
      },
      validateArgs: (args) {
        for (final key in args.keys) {
          if (key != 'server' && key != 'tool' && key != 'arguments') {
            return SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_ARGS',
              message: 'Unexpected argument "$key" for call_tool.',
              recoverable: true,
            );
          }
        }
        final rawServer = args['server'];
        if (rawServer is! String || rawServer.trim().isEmpty) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message: 'Argument "server" must be a non-empty string.',
            recoverable: true,
          );
        }
        final rawTool = args['tool'];
        if (rawTool is! String || rawTool.trim().isEmpty) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message: 'Argument "tool" must be a non-empty string.',
            recoverable: true,
          );
        }
        final rawArguments = args['arguments'];
        if (rawArguments != null && rawArguments is! Map) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message: 'Argument "arguments" must be a JSON object when provided.',
            recoverable: true,
          );
        }
        return null;
      },
      checkPreconditions: (sessionContext, pcb, innerArgs) =>
          precheckServerAndTool(
            sessionContext: sessionContext,
            pcb: pcb,
            serverName: (innerArgs['server'] as String).trim(),
            toolName: (innerArgs['tool'] as String).trim(),
            checkSsrf: true,
          ),
      evaluatePolicy: (sessionContext, _, innerArgs) async {
        final serverName = (innerArgs['server'] as String).trim();
        final toolName = (innerArgs['tool'] as String).trim();
        final configRes = await resolveConfig(sessionContext);
        if (!configRes.ok) {
          return RingDecision.deny;
        }
        final config = configRes.value!;
        final entry = config.serverByName(serverName);
        if (entry == null) {
          return RingDecision.deny;
        }
        final decision = aclEvaluator.evaluateToolAccess(
          acl: config.acl,
          server: entry,
          toolName: toolName,
          personaId: sessionContext.bootstrap.executionRoots.personaId,
        );
        if (!decision.allowed ||
            decision.approvalPolicy == McpApprovalPolicy.deny) {
          return RingDecision.deny;
        }
        return RingDecision.askUser;
      },
      approvalSignatureBuilder: (innerArgs) {
        final server = (innerArgs['server'] as String?)?.trim() ?? '';
        final tool = (innerArgs['tool'] as String?)?.trim() ?? '';
        return '$server:$tool';
      },
      approvalPreviewBuilder: (hookCtx) async {
        final broker = brokerProvider();
        final rawInner = hookCtx.args['args'];
        final inner = rawInner is Map
            ? Map<String, dynamic>.from(rawInner)
            : hookCtx.args;
        final server = (inner['server'] as String?)?.trim() ?? '';
        final tool = (inner['tool'] as String?)?.trim() ?? '';
        final rawArguments = inner['arguments'];
        final argsMap = rawArguments is Map
            ? Map<String, dynamic>.from(rawArguments)
            : const <String, dynamic>{};
        final redactedArgs = broker.redactor.redactString(jsonEncode(argsMap));
        return ApprovalPreview(
          title: 'MCP call_tool: $server.$tool',
          kind: 'execute',
          content: <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'content',
              'content': <String, dynamic>{
                'type': 'text',
                'text':
                    'Server: $server\nTool: $tool\nArguments: $redactedArgs',
              },
            },
          ],
          metadata: <String, dynamic>{
            'server': server,
            'tool': tool,
          },
        );
      },
      resultSummaryBuilder: (_, result) {
        if (!result.ok || result.value == null) {
          return null;
        }
        return <String, dynamic>{
          'server': result.value!['server'],
          'tool': result.value!['tool'],
          'isError': result.value!['isError'],
          'quarantined': result.value!['quarantined'],
        };
      },
      handler: (sessionContext, execContext) async {
        final broker = brokerProvider();
        final roots = sessionContext.bootstrap.executionRoots;
        final serverName = (execContext.args['server'] as String).trim();
        final toolName = (execContext.args['tool'] as String).trim();
        final rawArguments = execContext.args['arguments'];
        final arguments = rawArguments is Map
            ? Map<String, dynamic>.from(rawArguments)
            : const <String, dynamic>{};

        final configRes = await resolveConfig(sessionContext);
        if (!configRes.ok) {
          return SyscallResult<Map<String, dynamic>>.failure(configRes.error!);
        }
        final config = configRes.value!;
        final entry = config.serverByName(serverName);
        if (entry == null) {
          return SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: SyscallErrorCode.enoent,
              reason: 'MCP_SERVER_NOT_FOUND',
              message:
                  'MCP server "$serverName" is not configured in this scope.',
              recoverable: false,
            ),
          );
        }

        final decision = aclEvaluator.evaluateToolAccess(
          acl: config.acl,
          server: entry,
          toolName: toolName,
          personaId: roots.personaId,
        );
        if (!decision.allowed) {
          return SyscallResult<Map<String, dynamic>>.failure(decision.error!);
        }

        final callRes = await broker.callToolForEntry(
          entry: entry,
          toolName: toolName,
          arguments: arguments,
          workspaceHostRoot: roots.targetWorkspaceDir,
          agentHomeDir: roots.agentHomeDir,
          sessionId: sessionContext.sessionId,
          defaultIdleTimeoutSeconds: config.defaultIdleTimeoutSeconds,
          cancelToken: execContext.context.cancelToken,
        );
        if (!callRes.ok) {
          return SyscallResult<Map<String, dynamic>>.failure(callRes.error!);
        }

        return SyscallResult<Map<String, dynamic>>.success(
          quarantine.quarantineCallOutcome(
            callRes.value!,
            redactor: broker.redactor,
          ),
        );
      },
    ),
  ];
}
