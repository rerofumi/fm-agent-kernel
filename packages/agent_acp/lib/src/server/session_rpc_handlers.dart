import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart';

import 'acp_rpc_params.dart';
import 'acp_rpc_router.dart';
import 'session_lifecycle_rpc_handlers.dart';
import 'session_process_rpc_handlers.dart';
import 'session_prompt_rpc_handlers.dart';

/// Facade module for ACP session lifecycle, prompt execution, status, and process control RPCs ([D-1311], [D-1921]).
class SessionRpcHandlers implements AcpRpcModule {
  SessionRpcHandlers(this.host)
      : _lifecycle = SessionLifecycleRpcHandlers(host),
        _prompt = SessionPromptRpcHandlers(host),
        _process = SessionProcessRpcHandlers(host);

  final AcpServerHost host;
  final SessionLifecycleRpcHandlers _lifecycle;
  final SessionPromptRpcHandlers _prompt;
  final SessionProcessRpcHandlers _process;

  @override
  void registerRoutes(AcpRpcRouter router) {
    router.registerRequest(AcpMethods.initialize, onInitialize);
    router.registerRequest(AcpMethods.sessionNew, onSessionNew);
    router.registerRequest(
      AcpMethods.sessionSetConfigOption,
      onSetConfigOption,
    );
    router.registerRequest(AcpMethods.sessionSetMode, onSetMode);
    router.registerRequest(AcpMethods.sessionPrompt, onSessionPrompt);
    router.registerRequest(AcpMethods.sessionResume, onSessionResume);
    router.registerRequest(AcpMethods.status, onStatus);
    router.registerRequest(
      AcpMethods.runtimeSettingsGet,
      onRuntimeSettingsGet,
    );
    router.registerRequest(
      AcpMethods.runtimeSettingsSet,
      onRuntimeSettingsSet,
    );
    router.registerRequest(AcpMethods.signal, onSignal);
    router.registerRequest(AcpMethods.processes, onProcesses);
    router.registerNotification(
      AcpNotifications.sessionCancel,
      onSessionCancel,
    );
  }

  Map<String, dynamic> onInitialize(Map<String, dynamic> params) =>
      _lifecycle.onInitialize(params);

  Future<Map<String, dynamic>> onSessionNew(Map<String, dynamic> params) =>
      _lifecycle.onSessionNew(params);

  Future<Map<String, dynamic>> onSetConfigOption(Map<String, dynamic> params) =>
      _lifecycle.onSetConfigOption(params);

  Map<String, dynamic> onSetMode(Map<String, dynamic> params) =>
      _lifecycle.onSetMode(params);

  Future<Map<String, dynamic>> onSessionPrompt(Map<String, dynamic> params) =>
      _prompt.onSessionPrompt(params);

  Future<Map<String, dynamic>> onSessionResume(Map<String, dynamic> params) =>
      _prompt.onSessionResume(params);

  Future<Map<String, dynamic>> onStatus(Map<String, dynamic> params) =>
      _process.onStatus(params);

  Map<String, dynamic> onRuntimeSettingsGet(Map<String, dynamic> params) =>
      _process.onRuntimeSettingsGet(params);

  Map<String, dynamic> onRuntimeSettingsSet(Map<String, dynamic> params) =>
      _process.onRuntimeSettingsSet(params);

  Future<Map<String, dynamic>> onSignal(Map<String, dynamic> params) =>
      _process.onSignal(params);

  Future<Map<String, dynamic>> onProcesses(Map<String, dynamic> params) =>
      _process.onProcesses(params);

  void onSessionCancel(Map<String, dynamic> params) =>
      _process.onSessionCancel(params);

  Future<Map<String, dynamic>> buildTurnRpcResponse({
    required AcpSessionEntry session,
    required AgentTurnResult result,
    bool includeRootSessionId = false,
  }) =>
      _prompt.buildTurnRpcResponse(
        session: session,
        result: result,
        includeRootSessionId: includeRootSessionId,
      );

  static List<McpServerSpec> parseSessionMcpServers(List<dynamic>? rawList) =>
      SessionLifecycleRpcHandlers.parseSessionMcpServers(rawList);

  static List<McpServerSpec> mergeMcpServers({
    required List<McpServerSpec> cliSpecs,
    required List<McpServerSpec> sessionSpecs,
  }) =>
      SessionLifecycleRpcHandlers.mergeMcpServers(
        cliSpecs: cliSpecs,
        sessionSpecs: sessionSpecs,
      );

  static ({String text, List<Map<String, dynamic>> rawImages})
      extractPromptInput(List<dynamic> rawPrompt) =>
          SessionPromptRpcHandlers.extractPromptInput(rawPrompt);

  static String extractPromptText(List<dynamic> rawPrompt) =>
      SessionPromptRpcHandlers.extractPromptText(rawPrompt);
}
