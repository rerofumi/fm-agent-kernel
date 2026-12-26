import 'package:agent_runtime/agent_runtime.dart'
    show ServiceHostWorkspace, ServiceRpcRegistrar;
import 'package:agent_wire/agent_wire.dart';

import '../decision_availability_resolver.dart';

/// Read-only runtime counters exposed by `_fm_agent_os/decision/status` and
/// `serviceStatus.decision` ([D-3015] §4.2).
final class DecisionServiceStats {
  int evaluateCalls = 0;
  int rankCalls = 0;
  int internalGateCalls = 0;
  int totalHttpRequests = 0;
  int totalQuestionsEvaluated = 0;
  int totalPromptTokens = 0;
  int totalCostMicroUsd = 0;
  int errorCount = 0;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'evaluateCalls': evaluateCalls,
        'rankCalls': rankCalls,
        'internalGateCalls': internalGateCalls,
        'totalHttpRequests': totalHttpRequests,
        'totalQuestionsEvaluated': totalQuestionsEvaluated,
        'totalPromptTokens': totalPromptTokens,
        'totalCostMicroUsd': totalCostMicroUsd,
        'errorCount': errorCount,
      };
}

/// Plane 2 read-only RPC handler for `_fm_agent_os/decision/status` ([D-3015] §4.2).
///
/// Strictly 0 HTTP calls and zero secret leakage (API key values, URL userInfo,
/// and query strings are never included).
final class DecisionRpcHandlers {
  const DecisionRpcHandlers({
    required this.workspace,
    required this.inspectScope,
    required this.stats,
  });

  final ServiceHostWorkspace workspace;
  final DecisionAvailabilitySnapshot Function({
    required String cwd,
    String? agentHomeDir,
  }) inspectScope;
  final DecisionServiceStats stats;

  void registerRoutes(ServiceRpcRegistrar registrar) {
    registrar.registerRequest(AcpMethods.decisionStatus, onStatus);
  }

  /// `_fm_agent_os/decision/status` ([D-3015] §4.2(1)).
  Future<Map<String, dynamic>> onStatus(Map<String, dynamic> params) async {
    final reader = WireJsonParamsReader.jsonRpc(params);
    final explicitCwd = reader.optionalNonEmptyString('cwd');
    final cwd = explicitCwd ?? workspace.resolveActiveWorkspaceCwd(params) ?? '';
    final agentHomeDir = await workspace.resolveOptionalAgentHomeDir(params);

    final snapshot = inspectScope(cwd: cwd, agentHomeDir: agentHomeDir);
    final redactor = snapshot.envLoader.redactor;

    final payload = <String, dynamic>{
      'serviceId': 'decision',
      'configured': snapshot.configured,
      'enabled': snapshot.enabled,
      'available': snapshot.available,
      'unavailableReason': snapshot.unavailableReason,
      'sourcePath': snapshot.sourcePath != null
          ? redactor.redactString(snapshot.sourcePath!)
          : null,
      'model': snapshot.model?.canonicalId,
      'provider': snapshot.provider?.id,
      'wireFormat': snapshot.wireFormat?.wireValue,
      'effectiveWireFormat': snapshot.effectiveWireFormat,
      'baseUrlOrigin': snapshot.baseUrlOrigin,
      'apiKeyEnv': snapshot.apiKeyEnv,
      'hasApiKey': snapshot.hasApiKey,
      'maxQuestionsPerCall': snapshot.maxQuestionsPerCall,
      'queueBucketId': snapshot.queueBucketId,
      'stats': stats.toJson(),
    };

    return redactor.redactJson(payload) as Map<String, dynamic>;
  }
}
