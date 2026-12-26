import 'dart:convert';

import 'package:agent_wire/agent_wire.dart';

import 'cli_args_cursor.dart';
import 'cli_session_renderer.dart';

/// Handles `/mcp [status|servers|reload|disconnect [<server>|all]]` CLI
/// diagnostics over `_fm_agent_os/mcp_hub/*` JSON-RPC methods ([D-2813]).
class CliMcpCommands {
  const CliMcpCommands({
    required this.out,
    required this.peer,
    required this.state,
  });

  static const String _usage =
      'Usage: /mcp [status|servers|reload|disconnect [<server>|all]]';

  final StringSink out;
  final JsonRpcPeer peer;
  final CliSessionState state;

  Map<String, dynamic> _buildScopeParams() {
    return <String, dynamic>{
      if (state.cwd.trim().isNotEmpty) 'cwd': state.cwd,
      if (state.agentHomeDir != null && state.agentHomeDir!.trim().isNotEmpty)
        'agentHomeDir': state.agentHomeDir,
      if (state.sessionId != null && state.sessionId!.trim().isNotEmpty)
        'sessionId': state.sessionId,
    };
  }

  Future<CliLineAction> handleMcp(String trimmed) async {
    final arg = trimmed.length > '/mcp'.length
        ? trimmed.substring('/mcp'.length).trim()
        : '';
    if (arg.isEmpty || arg == 'status') {
      return _handleStatus();
    }
    if (arg == 'servers') {
      return _handleServers();
    }
    if (arg == 'reload') {
      return _handleReload();
    }
    if (arg == 'disconnect' || arg.startsWith('disconnect ')) {
      final rest = arg.length > 'disconnect'.length
          ? arg.substring('disconnect'.length).trim()
          : '';
      return _handleDisconnect(rest);
    }

    out.writeln(_usage);
    return const CliLineAction(failed: true);
  }

  Future<CliLineAction> _handleStatus() async {
    try {
      final raw = await peer.sendRequest(
        AcpMethods.mcpHubStatus,
        _buildScopeParams(),
      );
      final data = cliAsStringMap(raw);
      out.writeln('[MCP Hub Status]');
      out.writeln(
        '  Servers: configured=${data['configuredCount'] ?? 0} '
        'connected=${data['connectedCount'] ?? 0} '
        'idle=${data['idleCount'] ?? 0} '
        'failed=${data['failedCount'] ?? 0} '
        'cachedTools=${data['totalCachedTools'] ?? 0} '
        'defaultIdleTimeout=${data['defaultIdleTimeoutSeconds'] ?? '-'}s',
      );
      final servers = data['servers'];
      if (servers is List && servers.isNotEmpty) {
        for (final entry in servers) {
          final s = cliAsStringMap(entry);
          final err = s['lastError'];
          final errSuffix = err is String && err.isNotEmpty
              ? ' lastError="$err"'
              : '';
          out.writeln(
            '  - ${s['name'] ?? '?'} (${s['transportType'] ?? '?'}) '
            'status=${s['status'] ?? '?'} '
            'cachedTools=${s['cachedToolCount'] ?? 0}$errSuffix',
          );
        }
      } else {
        out.writeln('  (no MCP servers configured)');
      }
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      return _handleRpcError(e);
    }
  }

  Future<CliLineAction> _handleServers() async {
    try {
      final raw = await peer.sendRequest(
        AcpMethods.mcpHubServers,
        _buildScopeParams(),
      );
      final data = cliAsStringMap(raw);
      final servers = data['servers'];
      out.writeln('[MCP Hub Servers]');
      if (servers is! List || servers.isEmpty) {
        out.writeln('  (no MCP servers configured)');
        return const CliLineAction();
      }
      for (final entry in servers) {
        final s = cliAsStringMap(entry);
        out.writeln(
          '  - ${s['name'] ?? '?'} '
          'transport=${s['transportType'] ?? '?'} '
          'source=${s['source'] ?? '?'} '
          'status=${s['status'] ?? '?'} '
          'cachedTools=${s['cachedToolCount'] ?? 0} '
          'approval=${s['approvalPolicy'] ?? 'ask'}',
        );
        final spec = s['spec'];
        if (spec is Map) {
          out.writeln('    spec=${jsonEncode(spec)}');
        }
      }
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      return _handleRpcError(e);
    }
  }

  Future<CliLineAction> _handleReload() async {
    try {
      final raw = await peer.sendRequest(
        AcpMethods.mcpHubReload,
        _buildScopeParams(),
      );
      final data = cliAsStringMap(raw);
      final disconnected = data['disconnectedServers'];
      final discList = disconnected is List
          ? disconnected.map((e) => e.toString()).toList(growable: false)
          : const <String>[];
      out.writeln(
        '[MCP Hub] Reloaded configuration '
        '(configured=${data['configuredCount'] ?? 0}, '
        'disconnected=${discList.isEmpty ? 'none' : discList.join(', ')}).',
      );
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      return _handleRpcError(e);
    }
  }

  Future<CliLineAction> _handleDisconnect(String targetArg) async {
    final tokens = targetArg.isEmpty
        ? const <String>[]
        : targetArg.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    if (tokens.length > 1) {
      out.writeln(_usage);
      return const CliLineAction(failed: true);
    }

    final params = _buildScopeParams();
    if (tokens.isEmpty || tokens.first == 'all') {
      params['all'] = true;
    } else {
      params['server'] = tokens.first;
    }

    try {
      final raw = await peer.sendRequest(
        AcpMethods.mcpHubDisconnect,
        params,
      );
      final data = cliAsStringMap(raw);
      final disconnected = data['disconnected'];
      final discList = disconnected is List
          ? disconnected.map((e) => e.toString()).toList(growable: false)
          : const <String>[];
      out.writeln(
        '[MCP Hub] Disconnected: '
        '${discList.isEmpty ? 'none' : discList.join(', ')} '
        '(remainingConnected=${data['remainingConnected'] ?? 0}).',
      );
      return const CliLineAction();
    } on JsonRpcException catch (e) {
      return _handleRpcError(e);
    }
  }

  CliLineAction _handleRpcError(JsonRpcException e) {
    if (e.code == JsonRpcErrorCodes.methodNotFound) {
      out.writeln('MCP Hub service is not mounted.');
      return const CliLineAction(failed: true);
    }
    CliIoHelpers.formatRpcError(
      out,
      '[MCP Hub Error]',
      e,
      includeDataDetails: false,
    );
    return const CliLineAction(failed: true);
  }
}
