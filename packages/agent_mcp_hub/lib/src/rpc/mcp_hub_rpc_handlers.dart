import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart'
    show ServiceHostWorkspace, ServiceRpcRegistrar;
import 'package:agent_wire/agent_wire.dart';

import '../mcp_hub_broker.dart';

/// Converts a kernel/runtime [SyscallError] into a structured [JsonRpcException]
/// (local helper avoiding any dependency on `agent_acp`, [D-2812]).
Never throwMcpHubSyscallRpcError(
  SyscallError err, {
  SecretRedactor? redactor,
  bool mapEnoentToInvalidParams = false,
}) {
  final isInvalidParams =
      err.code == SyscallErrorCode.einval ||
      (mapEnoentToInvalidParams && err.code == SyscallErrorCode.enoent);
  final rpcCode = isInvalidParams
      ? JsonRpcErrorCodes.invalidParams
      : JsonRpcErrorCodes.serverError;
  final message = redactor != null
      ? redactor.redactString(err.message)
      : err.message;
  final data = redactor != null
      ? redactor.redactJson(err.toJson())
      : err.toJson();
  throw JsonRpcException(rpcCode, message, data: data);
}

/// Handles Plane 2 MCP Hub management RPCs ([D-2812]):
/// - `_fm_agent_os/mcp_hub/status`
/// - `_fm_agent_os/mcp_hub/servers`
/// - `_fm_agent_os/mcp_hub/reload`
/// - `_fm_agent_os/mcp_hub/disconnect`
class McpHubRpcHandlers {
  const McpHubRpcHandlers({
    required this.workspace,
    required this.brokerProvider,
  });

  final ServiceHostWorkspace workspace;
  final McpHubBroker Function() brokerProvider;

  void registerRoutes(ServiceRpcRegistrar registrar) {
    registrar.registerRequest(AcpMethods.mcpHubStatus, onStatus);
    registrar.registerRequest(AcpMethods.mcpHubServers, onServers);
    registrar.registerRequest(AcpMethods.mcpHubReload, onReload);
    registrar.registerRequest(AcpMethods.mcpHubDisconnect, onDisconnect);
  }

  Future<({String cwd, String? agentHomeDir, String? sessionId})> _resolveScope(
    Map<String, dynamic> params,
  ) async {
    final reader = WireJsonParamsReader.jsonRpc(params);
    final explicitCwd = reader.optionalNonEmptyString('cwd');
    final cwd = explicitCwd ?? workspace.resolveActiveWorkspaceCwd(params) ?? '';
    final agentHomeDir = await workspace.resolveOptionalAgentHomeDir(params);
    final sessionId = reader.optionalNonEmptyString('sessionId');
    return (cwd: cwd, agentHomeDir: agentHomeDir, sessionId: sessionId);
  }

  /// `_fm_agent_os/mcp_hub/status` ([D-2812]).
  Future<Map<String, dynamic>> onStatus(Map<String, dynamic> params) async {
    final broker = brokerProvider();
    final scope = await _resolveScope(params);
    final configRes = await broker.resolveEffectiveConfig(
      workspaceHostRoot: scope.cwd,
      agentHomeDir: scope.agentHomeDir,
      sessionId: scope.sessionId,
    );
    if (!configRes.ok) {
      throwMcpHubSyscallRpcError(
        configRes.error!,
        redactor: broker.redactor,
      );
    }
    final config = configRes.value!;
    final snapshots = broker.buildSnapshots(
      config: config,
      workspaceHostRoot: scope.cwd,
      agentHomeDir: scope.agentHomeDir,
      sessionId: scope.sessionId,
    );

    var connectedCount = 0;
    var idleCount = 0;
    var failedCount = 0;
    var totalCachedTools = 0;
    for (final snap in snapshots) {
      switch (snap.status) {
        case McpServerConnectionStatus.connected:
          connectedCount++;
        case McpServerConnectionStatus.idle:
        case McpServerConnectionStatus.disconnected:
          idleCount++;
        case McpServerConnectionStatus.failed:
          failedCount++;
        case McpServerConnectionStatus.connecting:
          break;
      }
      totalCachedTools += snap.cachedToolCount;
    }

    final payload = <String, dynamic>{
      'serviceId': 'mcp_hub',
      'configuredCount': snapshots.length,
      'connectedCount': connectedCount,
      'idleCount': idleCount,
      'failedCount': failedCount,
      'totalCachedTools': totalCachedTools,
      'defaultIdleTimeoutSeconds': config.defaultIdleTimeoutSeconds,
      'servers': snapshots
          .map((s) => s.toStatusJson())
          .toList(growable: false),
    };
    return broker.redactor.redactJson(payload) as Map<String, dynamic>;
  }

  /// `_fm_agent_os/mcp_hub/servers` ([D-2812]).
  Future<Map<String, dynamic>> onServers(Map<String, dynamic> params) async {
    final broker = brokerProvider();
    final scope = await _resolveScope(params);
    final configRes = await broker.resolveEffectiveConfig(
      workspaceHostRoot: scope.cwd,
      agentHomeDir: scope.agentHomeDir,
      sessionId: scope.sessionId,
    );
    if (!configRes.ok) {
      throwMcpHubSyscallRpcError(
        configRes.error!,
        redactor: broker.redactor,
      );
    }
    final config = configRes.value!;
    final snapshots = broker.buildSnapshots(
      config: config,
      workspaceHostRoot: scope.cwd,
      agentHomeDir: scope.agentHomeDir,
      sessionId: scope.sessionId,
    );

    final payload = <String, dynamic>{
      'servers': snapshots
          .map((s) => s.toServerDetailJson())
          .toList(growable: false),
    };
    return broker.redactor.redactJson(payload) as Map<String, dynamic>;
  }

  /// `_fm_agent_os/mcp_hub/reload` ([D-2812]).
  Future<Map<String, dynamic>> onReload(Map<String, dynamic> params) async {
    final broker = brokerProvider();
    final scope = await _resolveScope(params);
    final reloadRes = await broker.reloadConfig(
      workspaceHostRoot: scope.cwd,
      agentHomeDir: scope.agentHomeDir,
      sessionId: scope.sessionId,
    );
    if (!reloadRes.ok) {
      throwMcpHubSyscallRpcError(
        reloadRes.error!,
        redactor: broker.redactor,
      );
    }
    final outcome = reloadRes.value!;
    return <String, dynamic>{
      'reloaded': true,
      'configuredCount': outcome.config.servers.length,
      'disconnectedServers': outcome.disconnectedServers,
    };
  }

  /// `_fm_agent_os/mcp_hub/disconnect` ([D-2812]).
  Future<Map<String, dynamic>> onDisconnect(Map<String, dynamic> params) async {
    final broker = brokerProvider();
    final scope = await _resolveScope(params);
    final reader = WireJsonParamsReader.jsonRpc(params);
    final serverName = reader.optionalNonEmptyString('server');
    final disconnectAllFlag = reader.optionalBool('all', defaultValue: false);

    final List<String> disconnected;
    if (serverName != null && !disconnectAllFlag) {
      final configRes = await broker.resolveEffectiveConfig(
        workspaceHostRoot: scope.cwd,
        agentHomeDir: scope.agentHomeDir,
        sessionId: scope.sessionId,
      );
      if (!configRes.ok) {
        throwMcpHubSyscallRpcError(
          configRes.error!,
          redactor: broker.redactor,
        );
      }
      if (configRes.value!.serverByName(serverName) == null) {
        throwMcpHubSyscallRpcError(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'MCP_SERVER_NOT_FOUND',
            message:
                'MCP server "$serverName" is not configured in this scope.',
            recoverable: false,
          ),
          redactor: broker.redactor,
          mapEnoentToInvalidParams: true,
        );
      }
      disconnected = await broker.disconnectServer(
        serverName,
        workspaceHostRoot: scope.cwd,
        agentHomeDir: scope.agentHomeDir,
        sessionId: scope.sessionId,
        reason: 'manual',
      );
    } else {
      disconnected = await broker.disconnectAll(
        workspaceHostRoot: scope.cwd.isEmpty ? null : scope.cwd,
        agentHomeDir: scope.agentHomeDir,
        reason: 'manual',
      );
    }

    return <String, dynamic>{
      'disconnected': disconnected,
      'remainingConnected': broker.connectedCount,
    };
  }
}
