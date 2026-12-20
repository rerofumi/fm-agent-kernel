import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';

import 'observer_aggregator.dart';
import 'observer_rpc_handlers.dart';

/// Passive, hidden Ring 1 [SystemService] that aggregates Plane 3 [SystemEventBus]
/// telemetry with zero LLM-exposed commands and minimum host privilege ([D-2407]..[D-2409]).
final class ObserverSystemService implements SystemService {
  ObserverSystemService({ObserverAggregator? aggregator})
      : aggregator = aggregator ?? ObserverAggregator();

  static const ServiceManifest kManifest = ServiceManifest(
    serviceId: 'observer',
    version: '1.0.0',
    displayName: 'Runtime Observer',
    description:
        'Passive SystemEventBus telemetry aggregator for tokens, KV cache, syscall errors, and service events.',
    whenToUse:
        'Not exposed to LLM agents (hidden read-only diagnostics via ACP RPC and status).',
    commands: <ServiceCommandSpec>[],
    ownedSessionKeyPrefixes: <String>{},
    ownedWorkspacePrefixes: <String>{},
    botHomeReadOnlySubpaths: <String>[],
    botHomeWritableExceptions: <String>[],
    usesServiceMaxStepsForOwnedWorkspaces: false,
    rpcMethods: ObserverRpcMethods.all,
    rpcNotifications: <String>{},
  );

  final ObserverAggregator aggregator;

  ServiceHostCore? _core;
  SystemEventSubscription? _subscription;
  bool _disposed = false;

  @override
  ServiceManifest get manifest => kManifest;

  @override
  String get serviceId => kManifest.serviceId;

  /// Whether this service has been disposed.
  bool get isDisposed => _disposed;

  /// Minimum-privilege mount requiring only [ServiceHostCore] ([D-2407]).
  void mountWith({required ServiceHostCore core}) {
    if (_disposed) {
      return;
    }
    _subscription?.cancel();
    _core = core;
    _subscription = core.eventBus.subscribe('*', _onEvent);
  }

  @override
  void onMount(SystemServiceHost host) => mountWith(core: host);

  @override
  void registerRpcRoutes(ServiceRpcRegistrar registrar) {
    ObserverRpcHandlers(aggregator: aggregator).registerRoutes(registrar);
  }

  @override
  SessionLifecyclePolicy? resolveSessionPolicy(
    SessionKey sessionKey,
    ExecutionRoots roots,
  ) =>
      null;

  @override
  ServiceSessionContribution contributeToSession(
    ServiceSessionCompilationContext ctx,
  ) =>
      ServiceSessionContribution.empty;

  @override
  Map<String, dynamic> contributeStatus({ManagedActorSession? session}) {
    return <String, dynamic>{
      'serviceStatus': <String, dynamic>{
        'observer': aggregator.buildCompactStatus(sessionId: session?.sessionId),
      },
    };
  }

  @override
  bool hasActiveBotHomeJobs(
    String previousAgentHomeDir, {
    String? activeWorkspaceCwd,
  }) =>
      false;

  @override
  Future<SyscallError?> onBeforeWorkspaceSwitch({
    required String newCwd,
    required String? newAgentHomeDir,
    required bool detachBotHome,
  }) async =>
      null;

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    final sub = _subscription;
    _subscription = null;
    sub?.cancel();
    _core = null;
  }

  void _onEvent(SystemEvent event) {
    if (_disposed || (_core?.isDisposed ?? false)) {
      return;
    }
    aggregator.recordEvent(event);
  }
}
