import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart'
    show
        ApprovalInterceptor,
        ManagedActorSession,
        ServiceCommandSpec,
        ServiceHostCore,
        ServiceHostExtensions,
        ServiceHostRuntime,
        ServiceHostWorkspace,
        ServiceManifest,
        ServiceRpcRegistrar,
        ServiceSessionCompilationContext,
        ServiceSessionContribution,
        SessionLifecyclePolicy,
        SystemService,
        SystemServiceHost;
import 'package:agent_wire/agent_wire.dart';

import 'auto_approval_evaluator.dart';
import 'auto_approval_rpc_handlers.dart';

/// Ring 1 hidden [SystemService] implementing Decision-assisted Fail-Closed
/// tool approval (`serviceId: 'auto_approval'`) ([D-4201], [D-4203], [D-4204]).
///
/// Architectural invariants:
/// - `hidden` (`commands: []`, Segment 0 token delta = `0 tok`).
/// - Zero direct dependency on `agent_decision` (`E3-6`); evaluates strictly
///   through [ServiceHostRuntime.decisionEvaluationPort].
/// - Zero Ring 0 (`agent_kernel`) state; registers as the single
///   [ApprovalInterceptor] via [ServiceHostExtensions.registerApprovalInterceptor].
/// - Strictly Fail-Closed: returns `ApprovalDecision.allowOnce()` ONLY when
///   high-confidence safe; returns `null` in all other cases.
final class AutoApprovalSystemService
    implements SystemService, ApprovalInterceptor {
  AutoApprovalSystemService({
    String? initialMode,
    AutoApprovalEvaluator? evaluator,
    Map<String, String>? processEnvironment,
    SecretRedactor? redactor,
    String? fallbackConfigDir,
    String? currentDirectoryPath,
    ModelsConfig? staticConfigOverride,
  })  : _mode = _normalizeInitialMode(initialMode),
        _evaluator = evaluator ?? const AutoApprovalEvaluator(),
        _processEnvironment = processEnvironment == null
            ? null
            : Map<String, String>.unmodifiable(processEnvironment),
        _baseRedactor = redactor,
        _fallbackConfigDir = fallbackConfigDir,
        _currentDirectoryPath = currentDirectoryPath,
        _staticConfigOverride = staticConfigOverride;

  static const String kServiceId = 'auto_approval';
  static const String kVersion = '1.0.0';
  static const String kDisplayName = 'Auto Approval';
  static const String kDescription =
      'Decision-assisted Fail-Closed tool approval evaluator.';
  static const String kWhenToUse =
      'Operates automatically before user approval prompts when decision approval mode is enabled.';

  static const String kEventEvaluatedTopic = 'auto_approval.evaluated';
  static const String kEventModeChangedTopic = 'auto_approval.mode_changed';
  static const String kAutoApprovalEventNotification =
      '_fm_agent_os/auto_approval_event';

  static const Set<String> kRpcMethods = <String>{
    AcpMethods.autoApprovalStatus,
    AcpMethods.autoApprovalSetMode,
  };

  final AutoApprovalEvaluator _evaluator;
  final Map<String, String>? _processEnvironment;
  final SecretRedactor? _baseRedactor;
  final String? _fallbackConfigDir;
  final String? _currentDirectoryPath;
  final ModelsConfig? _staticConfigOverride;

  String _mode;
  ServiceHostCore? _core;
  ServiceHostWorkspace? _workspace;
  ServiceHostRuntime? _runtime;
  bool _mounted = false;
  bool _disposed = false;

  late final ServiceManifest _manifest = const ServiceManifest(
    serviceId: kServiceId,
    version: kVersion,
    displayName: kDisplayName,
    description: kDescription,
    whenToUse: kWhenToUse,
    commands: <ServiceCommandSpec>[],
    rpcMethods: kRpcMethods,
    rpcNotifications: <String>{},
    ownedSessionKeyPrefixes: <String>{},
    ownedWorkspacePrefixes: <String>{},
    botHomeReadOnlySubpaths: <String>[],
    botHomeWritableExceptions: <String>[],
    usesServiceMaxStepsForOwnedWorkspaces: false,
  );

  static String _normalizeInitialMode(String? raw) {
    if (raw == null) {
      return AutoApprovalStaticConfig.defaultApprovalMode;
    }
    final trimmed = raw.trim();
    if (AutoApprovalStaticConfig.validModes.contains(trimmed)) {
      return trimmed;
    }
    return AutoApprovalStaticConfig.defaultApprovalMode;
  }

  @override
  ServiceManifest get manifest => _manifest;

  @override
  String get serviceId => _manifest.serviceId;

  /// Current daemon-side runtime approval mode (`'interactive' | 'decision' | 'allow_once'`).
  String get mode => _mode;

  /// Whether this service is currently mounted and not disposed.
  bool get isMounted => _mounted && !_disposed;

  /// Whether this service has been disposed.
  bool get isDisposed => _disposed;

  /// Least-privilege mount accepting narrow host facades ([D-4201]).
  void mountWith({
    required ServiceHostCore core,
    ServiceHostWorkspace? workspace,
    required ServiceHostRuntime runtime,
    required ServiceHostExtensions extensions,
  }) {
    if (_disposed) {
      return;
    }
    _core = core;
    _workspace = workspace;
    _runtime = runtime;
    _mounted = true;
    extensions.registerApprovalInterceptor(this);
  }

  @override
  void onMount(SystemServiceHost host) => mountWith(
        core: host,
        workspace: host,
        runtime: host,
        extensions: host,
      );

  @override
  void registerRpcRoutes(ServiceRpcRegistrar registrar) {
    if (!_mounted || _disposed) {
      throw StateError(
        'AutoApprovalSystemService must be mounted before registering RPC routes.',
      );
    }
    AutoApprovalRpcHandlers(
      workspace: _workspace,
      isMounted: () => isMounted,
      getMode: () => _mode,
      setMode: (nextMode) {
        _mode = nextMode;
      },
      inspectScope: inspectScope,
      onModeChanged: ({
        required String previousMode,
        required String newMode,
        required AutoApprovalScopeSnapshot snapshot,
      }) {
        _publishEvent(
          kEventModeChangedTopic,
          <String, dynamic>{
            'previousMode': previousMode,
            'mode': newMode,
            'decisionAvailable': snapshot.decisionAvailable,
            'decisionModel': snapshot.decisionModel != null
                ? snapshot.redactor.redactString(snapshot.decisionModel!)
                : null,
          },
        );
      },
    ).registerRoutes(registrar);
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
    final cwd = session?.bootstrap.executionRoots.targetWorkspaceDir ??
        _core?.activeWorkspaceCwd ??
        '';
    final homeDir = session?.bootstrap.executionRoots.agentHomeDir ??
        _core?.activeAgentHomeDir;
    final snapshot = inspectScope(
      cwd: cwd,
      agentHomeDir: homeDir,
      preloadedConfig: session?.bootstrap.modelPolicy.config,
      preloadedRedactor: session?.bootstrap.redactor,
    );

    return <String, dynamic>{
      'serviceStatus': <String, dynamic>{
        kServiceId: AutoApprovalRpcHandlers.buildStatusPayload(
          mounted: isMounted,
          mode: _mode,
          snapshot: snapshot,
        ),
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
    _mounted = false;
    _core = null;
    _workspace = null;
    _runtime = null;
  }

  /// Inspects `.agent_os/models.json` and [ServiceHostRuntime.decisionEvaluationPort]
  /// freshly for `(cwd, agentHomeDir)` with 0 HTTP calls ([D-4203] §3.3).
  AutoApprovalScopeSnapshot inspectScope({
    required String cwd,
    String? agentHomeDir,
    ModelsConfig? preloadedConfig,
    SecretRedactor? preloadedRedactor,
  }) {
    final modelsConfig = _staticConfigOverride ??
        preloadedConfig ??
        ModelsConfigLoader(
          sessionCwd: cwd.trim().isEmpty ? null : cwd.trim(),
          agentHomeDir: agentHomeDir?.trim().isEmpty ?? true
              ? null
              : agentHomeDir!.trim(),
          fallbackConfigDir: _fallbackConfigDir,
          currentDirectoryPath: _currentDirectoryPath,
        ).load().config;

    final envLoader = LlmEnvLoader(
      processEnvironment: _processEnvironment,
      sessionCwd: cwd.trim().isEmpty ? null : cwd.trim(),
      agentHomeDir:
          agentHomeDir?.trim().isEmpty ?? true ? null : agentHomeDir!.trim(),
      fallbackConfigDir: _fallbackConfigDir,
      currentDirectoryPath: _currentDirectoryPath,
      redactor: preloadedRedactor ?? _baseRedactor,
    );

    final decisionConfig = modelsConfig.decision;
    final decisionModel = (decisionConfig != null && decisionConfig.enable)
        ? decisionConfig.model.canonicalId
        : null;

    final port = _runtime?.decisionEvaluationPort;
    bool decisionAvailable;
    String? unavailableReason;
    if (port == null) {
      decisionAvailable = false;
      unavailableReason = 'DECISION_SERVICE_UNMOUNTED';
    } else {
      try {
        decisionAvailable = port.isAvailableForScope(
          cwd: cwd,
          agentHomeDir: agentHomeDir,
        );
      } on Object {
        decisionAvailable = false;
      }
      unavailableReason =
          decisionAvailable ? null : 'DECISION_MODEL_UNAVAILABLE';
    }

    return AutoApprovalScopeSnapshot(
      config: modelsConfig.autoApproval,
      decisionAvailable: decisionAvailable,
      unavailableReason: unavailableReason,
      decisionModel: decisionModel,
      redactor: envLoader.redactor,
    );
  }

  @override
  Future<ApprovalDecision?> tryAutoApprove(
    ApprovalRequest request, {
    required String cwd,
    String? agentHomeDir,
    CancellationToken? cancelToken,
  }) async {
    if (_disposed || !_mounted) {
      return null;
    }

    final snapshot = inspectScope(
      cwd: cwd,
      agentHomeDir: agentHomeDir,
    );

    return _evaluator.evaluate(
      request: request,
      mode: _mode,
      cwd: cwd,
      agentHomeDir: agentHomeDir,
      snapshot: snapshot,
      decisionPort: _runtime?.decisionEvaluationPort,
      cancelToken: cancelToken,
      onEvaluated: (payload) => _publishEvent(kEventEvaluatedTopic, payload),
      onAutoApproved: (payload) {
        final core = _core;
        if (!_disposed && _mounted && core != null && !core.isDisposed) {
          core.sendNotification(kAutoApprovalEventNotification, payload);
        }
      },
    );
  }

  void _publishEvent(String topic, Map<String, dynamic> payload) {
    final core = _core;
    if (_disposed || !_mounted || core == null || core.isDisposed) {
      return;
    }
    core.eventBus.publish(topic, payload);
  }
}
