import 'dart:async';
import 'dart:io';

import 'package:agent_domain/agent_domain.dart' show ExecutionRoots, SessionKey;
import 'package:agent_drivers/agent_drivers.dart' show McpHttpSsrfPolicy;
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart'
    show
        ManagedActorSession,
        ServiceHostCore,
        ServiceHostWorkspace,
        ServiceManifest,
        ServiceRpcRegistrar,
        ServiceSessionCompilationContext,
        ServiceSessionContribution,
        SessionLifecyclePolicy,
        SystemService,
        SystemServiceHost;
import 'package:agent_wire/agent_wire.dart';

import 'mcp_hub_acl.dart';
import 'mcp_hub_broker.dart';
import 'mcp_hub_config.dart';
import 'mcp_output_quarantine.dart';
import 'rpc/mcp_hub_rpc_handlers.dart';
import 'syscalls/mcp_hub_command_specs.dart';

/// Ring 1 [SystemService] providing on-demand external MCP server brokering,
/// progressive tool discovery (`discoverable` 4 commands, `direct: 0`),
/// per-persona ACL, and output quarantine (`serviceId: 'mcp_hub'`) ([D-2806]..[D-2812]).
///
/// Least-privilege design: holds ONLY [ServiceHostCore] and [ServiceHostWorkspace]
/// (never imports or references `ServiceHostRuntime` or `ServiceHostExtensions`).
class McpHubSystemService implements SystemService {
  McpHubSystemService({
    DateTime Function()? clock,
    List<McpServerSpec> cliMcpServers = const <McpServerSpec>[],
    Duration defaultIdleTtl = const Duration(minutes: 5),
    McpTransportFactory? transportFactory,
    McpHttpSsrfPolicy? ssrfPolicy,
    SecretRedactor? redactor,
    Duration initializeTimeout = const Duration(seconds: 15),
    McpHubAclEvaluator aclEvaluator = const McpHubAclEvaluator(),
    McpOutputQuarantine quarantine = const McpOutputQuarantine(),
  }) : _clock = clock,
       _cliMcpServers = List<McpServerSpec>.unmodifiable(cliMcpServers),
       _defaultIdleTtl = defaultIdleTtl,
       _transportFactory = transportFactory,
       _ssrfPolicy = ssrfPolicy,
       _redactor = redactor,
       _initializeTimeout = initializeTimeout,
       _aclEvaluator = aclEvaluator,
       _quarantine = quarantine;

  static const String kServiceId = 'mcp_hub';
  static const String kVersion = '1.0.0';
  static const String kDisplayName = 'MCP Hub';
  static const String kDescription =
      'On-demand external MCP server broker with progressive tool discovery, persona ACL, and output quarantine.';
  static const String kWhenToUse =
      'Use when external MCP tools are needed: search_tools -> describe_tool -> call_tool.';
  static const String kCapabilityScope = 'svc:mcp_hub';
  static const CapHandle kCapabilityHandle = CapHandle('cap_svc_mcp_hub');

  static const Set<String> kRpcMethods = <String>{
    AcpMethods.mcpHubStatus,
    AcpMethods.mcpHubServers,
    AcpMethods.mcpHubReload,
    AcpMethods.mcpHubDisconnect,
  };

  final DateTime Function()? _clock;
  final List<McpServerSpec> _cliMcpServers;
  final Duration _defaultIdleTtl;
  final McpTransportFactory? _transportFactory;
  final McpHttpSsrfPolicy? _ssrfPolicy;
  final SecretRedactor? _redactor;
  final Duration _initializeTimeout;
  final McpHubAclEvaluator _aclEvaluator;
  final McpOutputQuarantine _quarantine;

  ServiceHostCore? _core;
  ServiceHostWorkspace? _workspace;
  McpHubBroker? _broker;
  final Map<String, List<McpServerSpec>> _sessionSpecsMirror =
      <String, List<McpServerSpec>>{};
  bool _mounted = false;
  bool _disposed = false;

  late final ServiceManifest _manifest = ServiceManifest(
    serviceId: kServiceId,
    version: kVersion,
    displayName: kDisplayName,
    description: kDescription,
    whenToUse: kWhenToUse,
    ownedSessionKeyPrefixes: const <String>{},
    ownedWorkspacePrefixes: const <String>{},
    botHomeReadOnlySubpaths: const <String>['services/mcp_hub'],
    botHomeWritableExceptions: const <String>[],
    usesServiceMaxStepsForOwnedWorkspaces: false,
    rpcMethods: kRpcMethods,
    rpcNotifications: const <String>{},
    commands: buildMcpHubCommandSpecs(
      brokerProvider: () => broker,
      aclEvaluator: _aclEvaluator,
      quarantine: _quarantine,
      ssrfPolicy: _ssrfPolicy,
      // When a test injects a custom transportFactory without an explicit
      // ssrfPolicy, allow in-memory/synthetic URLs to bypass real DNS lookup.
      runSsrfPrecheck: _transportFactory == null || _ssrfPolicy != null,
    ),
  );

  @override
  ServiceManifest get manifest => _manifest;

  @override
  String get serviceId => _manifest.serviceId;

  /// Whether this service has been disposed.
  bool get isDisposed => _disposed;

  /// Active [McpHubBroker] instance (created on [mountWith] or lazily if accessed before mount).
  McpHubBroker get broker => _broker ??= _createBroker();

  McpHubBroker _createBroker({DateTime Function()? clockOverride}) {
    return McpHubBroker(
      clock: _clock ?? clockOverride ?? DateTime.now,
      defaultIdleTtl: _defaultIdleTtl,
      redactor: _redactor,
      ssrfPolicy: _ssrfPolicy,
      transportFactory: _transportFactory,
      onEvent: _emitEvent,
      initializeTimeout: _initializeTimeout,
      cliServers: _cliMcpServers,
    );
  }

  /// Least-privilege mount requiring ONLY [ServiceHostCore] and [ServiceHostWorkspace] ([D-2806]).
  void mountWith({
    required ServiceHostCore core,
    required ServiceHostWorkspace workspace,
    bool startIdleTimer = true,
  }) {
    _core = core;
    _workspace = workspace;
    _disposed = false;
    _mounted = true;
    _broker ??= _createBroker(clockOverride: core.clock);
    if (startIdleTimer) {
      _broker!.startIdleSweepTimer();
    }
  }

  @override
  void onMount(SystemServiceHost host) =>
      mountWith(core: host, workspace: host);

  @override
  void registerRpcRoutes(ServiceRpcRegistrar registrar) {
    final workspace = _workspace;
    if (workspace == null) {
      throw StateError('McpHubSystemService must be mounted before registering RPC routes.');
    }
    McpHubRpcHandlers(
      workspace: workspace,
      brokerProvider: () => broker,
    ).registerRoutes(registrar);
  }

  void _emitEvent(String eventType, Map<String, dynamic> payload) {
    final core = _core;
    if (_disposed || !_mounted || core == null || core.isDisposed) {
      return;
    }
    core.eventBus.publish(eventType, payload);
  }

  @override
  SessionLifecyclePolicy? resolveSessionPolicy(
    SessionKey sessionKey,
    ExecutionRoots roots,
  ) => null;

  @override
  ServiceSessionContribution contributeToSession(
    ServiceSessionCompilationContext ctx,
  ) {
    // First-line defense: exclude group chat, consult, and Stage < 3 sessions ([D-2806], [D-2809]).
    if (ctx.isGroupChatSession || ctx.isConsultSession || ctx.stage < 3) {
      return ServiceSessionContribution.empty;
    }

    // Lazily register session-scoped ACP `session/new` mcpServers (zero spawns / zero HTTP calls).
    if (!ctx.isOfflineInspection &&
        !_disposed &&
        ctx.sessionMcpServers.isNotEmpty) {
      final sessionKey = ctx.sessionId ?? ctx.sessionKey?.contextId ?? 'default';
      _sessionSpecsMirror[sessionKey] = List<McpServerSpec>.unmodifiable(
        ctx.sessionMcpServers,
      );
      broker.registerSessionServers(sessionKey, ctx.sessionMcpServers);
    }

    return ServiceSessionContribution(
      extraServiceCapabilities: <CapabilityEntry>[
        CapabilityEntry(
          handle: kCapabilityHandle,
          resourceScope: kCapabilityScope,
          rights: const <CapRight>{CapRight.read, CapRight.mcpCall},
        ),
      ],
    );
  }

  @override
  Map<String, dynamic> contributeStatus({ManagedActorSession? session}) {
    final activeBroker = _broker;
    final cwd =
        session?.bootstrap.executionRoots.targetWorkspaceDir ??
        _core?.activeWorkspaceCwd ??
        '';
    final homeDir =
        session?.bootstrap.executionRoots.agentHomeDir ??
        _core?.activeAgentHomeDir;
    final sessionId = session?.sessionId;

    final config = _resolveConfigSyncBestEffort(
      workspaceHostRoot: cwd,
      agentHomeDir: homeDir,
      sessionId: sessionId,
    );

    if (activeBroker == null) {
      return <String, dynamic>{
        'serviceStatus': <String, dynamic>{
          kServiceId: <String, dynamic>{
            'configuredCount': config.servers.length,
            'connectedCount': 0,
            'totalCachedTools': 0,
          },
        },
      };
    }

    final snapshots = activeBroker.buildSnapshots(
      config: config,
      workspaceHostRoot: cwd,
      agentHomeDir: homeDir,
      sessionId: sessionId,
    );
    final connectedCount = snapshots
        .where((s) => s.status == McpServerConnectionStatus.connected)
        .length;
    final totalCachedTools = snapshots.fold<int>(
      0,
      (sum, s) => sum + s.cachedToolCount,
    );

    return <String, dynamic>{
      'serviceStatus': <String, dynamic>{
        kServiceId: <String, dynamic>{
          'configuredCount': snapshots.length,
          'connectedCount': connectedCount,
          'totalCachedTools': totalCachedTools,
        },
      },
    };
  }

  McpHubEffectiveConfig _resolveConfigSyncBestEffort({
    required String workspaceHostRoot,
    String? agentHomeDir,
    String? sessionId,
  }) {
    McpHubFileConfig? botHomeConfig;
    if (agentHomeDir != null && agentHomeDir.trim().isNotEmpty) {
      botHomeConfig = _tryLoadFileSync(
        McpHubConfigLoader.botHomeConfigPath(agentHomeDir.trim()),
        McpServerSource.botHome,
      );
    }

    McpHubFileConfig? repoConfig;
    if (workspaceHostRoot.trim().isNotEmpty) {
      repoConfig = _tryLoadFileSync(
        McpHubConfigLoader.repoConfigPath(workspaceHostRoot.trim()),
        McpServerSource.repo,
      );
    }

    final cliEntries = _cliMcpServers
        .map((s) => McpHubServerEntry(spec: s, source: McpServerSource.cli))
        .toList(growable: false);
    final sessionSpecs = sessionId == null
        ? const <McpServerSpec>[]
        : (_sessionSpecsMirror[sessionId] ?? const <McpServerSpec>[]);
    final sessionEntries = sessionSpecs
        .map((s) => McpHubServerEntry(spec: s, source: McpServerSource.session))
        .toList(growable: false);

    return McpHubConfigLoader.mergeConfigs(
      botHomeConfig: botHomeConfig,
      repoConfig: repoConfig,
      cliEntries: cliEntries,
      sessionEntries: sessionEntries,
      fallbackIdleTimeoutSeconds: _defaultIdleTtl.inSeconds,
    );
  }

  McpHubFileConfig? _tryLoadFileSync(String filePath, McpServerSource source) {
    try {
      final file = File(filePath);
      if (!file.existsSync()) {
        return null;
      }
      final raw = file.readAsStringSync();
      final parsed = McpHubConfigLoader.parseJsonString(
        raw,
        source: source,
        redactor: _broker?.redactor ?? _redactor,
      );
      return parsed.ok ? parsed.value : null;
    } catch (_) {
      return null;
    }
  }

  @override
  FutureOr<bool> hasActiveBotHomeJobs(
    String previousAgentHomeDir, {
    String? activeWorkspaceCwd,
  }) => false;

  @override
  Future<SyscallError?> onBeforeWorkspaceSwitch({
    required String newCwd,
    required String? newAgentHomeDir,
    required bool detachBotHome,
  }) async {
    final activeBroker = _broker;
    if (activeBroker != null && !_disposed) {
      await activeBroker.onWorkspaceSwitch(
        previousWorkspaceHostRoot: _core?.activeWorkspaceCwd,
        previousAgentHomeDir: _core?.activeAgentHomeDir,
      );
    }
    return null;
  }

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _sessionSpecsMirror.clear();
    final activeBroker = _broker;
    if (activeBroker != null) {
      await activeBroker.dispose();
    }
  }
}
