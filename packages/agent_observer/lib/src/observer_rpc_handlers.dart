import 'package:agent_runtime/agent_runtime.dart';

import 'observer_aggregator.dart';

/// Canonical JSON-RPC method names exposed by `ObserverSystemService` ([D-2407], [D-2409]).
abstract final class ObserverRpcMethods {
  static const String summary = '_fm_agent_os/observer/summary';
  static const String reset = '_fm_agent_os/observer/reset';

  static const Set<String> all = <String>{summary, reset};
}

/// JSON-RPC handlers for `_fm_agent_os/observer/*` endpoints ([D-2409]).
final class ObserverRpcHandlers {
  ObserverRpcHandlers({required this.aggregator});

  final ObserverAggregator aggregator;

  /// Registers read-only summary and diagnostic reset routes onto [registrar].
  void registerRoutes(ServiceRpcRegistrar registrar) {
    registrar.registerRequest(ObserverRpcMethods.summary, handleSummary);
    registrar.registerRequest(ObserverRpcMethods.reset, handleReset);
  }

  /// Handles `_fm_agent_os/observer/summary` with optional dimension filters.
  Map<String, dynamic> handleSummary(Map<String, dynamic> params) {
    return aggregator.buildSummary(
      sessionId: _optionalNonEmptyString(params['sessionId']),
      personaId: _optionalNonEmptyString(params['personaId']),
      serviceId: _optionalNonEmptyString(params['serviceId']),
    );
  }

  /// Handles `_fm_agent_os/observer/reset` for explicit diagnostic resets.
  Map<String, dynamic> handleReset(Map<String, dynamic> params) {
    aggregator.reset();
    return <String, dynamic>{'ok': true};
  }
}

String? _optionalNonEmptyString(Object? value) {
  if (value is String && value.isNotEmpty) {
    return value;
  }
  return null;
}
