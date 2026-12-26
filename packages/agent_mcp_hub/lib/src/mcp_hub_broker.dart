import 'dart:async';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import 'mcp_hub_config.dart';

/// Factory for creating an [McpTransport] for a given [McpServerSpec] (test DI hook) ([D-2806], [D-2807]).
typedef McpTransportFactory = McpTransport Function({
  required McpServerSpec spec,
  required String workspaceHostRoot,
  required SecretRedactor redactor,
  required McpHttpSsrfPolicy ssrfPolicy,
});

/// Optional callback invoked by [McpHubBroker] for `mcp_hub.*` lifecycle events ([D-2812]).
typedef McpHubEventCallback = void Function(
  String eventType,
  Map<String, dynamic> payload,
);

/// Lifecycle state of an MCP server managed by [McpHubBroker] ([D-2807]).
enum McpServerConnectionStatus {
  idle('idle'),
  connecting('connecting'),
  connected('connected'),
  disconnected('disconnected'),
  failed('failed');

  const McpServerConnectionStatus(this.wireName);

  final String wireName;
}

/// Read-only diagnostic snapshot of a configured MCP server (all secrets masked) ([D-2812]).
class McpServerRuntimeSnapshot {
  const McpServerRuntimeSnapshot({
    required this.entry,
    required this.status,
    required this.cachedToolCount,
    required this.effectiveIdleTimeoutSeconds,
    this.idleSeconds,
    this.lastError,
  });

  final McpHubServerEntry entry;
  final McpServerConnectionStatus status;
  final int cachedToolCount;
  final int effectiveIdleTimeoutSeconds;
  final int? idleSeconds;
  final String? lastError;

  Map<String, dynamic> toStatusJson() {
    return <String, dynamic>{
      'name': entry.name,
      'transportType': entry.spec.transportType,
      'status': status.wireName,
      'cachedToolCount': cachedToolCount,
      if (idleSeconds != null) 'idleSeconds': idleSeconds,
      if (lastError != null) 'lastError': lastError,
    };
  }

  Map<String, dynamic> toServerDetailJson() {
    return <String, dynamic>{
      'name': entry.name,
      'transportType': entry.spec.transportType,
      'source': entry.source.wireName,
      'status': status.wireName,
      'cachedToolCount': cachedToolCount,
      'idleTimeoutSeconds': effectiveIdleTimeoutSeconds,
      'allowPrivateNetwork': entry.spec.allowPrivateNetwork,
      'approvalPolicy': entry.approvalPolicy.wireName,
      'spec': entry.spec.toJson(redactEnvValues: true),
    };
  }
}

class _CachedScopeConfig {
  _CachedScopeConfig({
    required this.botHomeConfig,
    required this.repoConfig,
  });

  final McpHubFileConfig? botHomeConfig;
  final McpHubFileConfig? repoConfig;
}

class _BrokerSlot {
  _BrokerSlot({
    required this.slotKey,
    required this.scopeKey,
    required this.workspaceHostRoot,
    required this.entry,
    required this.defaultIdleTimeoutSeconds,
    this.sessionId,
  });

  final String slotKey;
  final String scopeKey;
  final String workspaceHostRoot;
  final String? sessionId;
  McpHubServerEntry entry;
  int defaultIdleTimeoutSeconds;

  McpServerConnectionStatus status = McpServerConnectionStatus.idle;
  StdioMcpClient? client;
  StreamSubscription<Map<String, dynamic>>? notifSub;
  Future<SyscallResult<StdioMcpClient>>? inFlightConnect;
  Future<void>? inFlightRefresh;
  DateTime? lastUsedAt;
  int activeCalls = 0;
  String? lastError;
  bool toolsStale = false;
  List<McpToolDescriptor> lastKnownTools = const <McpToolDescriptor>[];

  int get effectiveIdleTimeoutSeconds =>
      entry.spec.idleTimeoutSeconds ?? defaultIdleTimeoutSeconds;

  Duration get effectiveIdleTtl =>
      Duration(seconds: effectiveIdleTimeoutSeconds);
}

/// On-demand MCP server connection broker implementing Lazy Spawn/Connect,
/// single-flight concurrent connection coalescing, multi-session sharing,
/// Clock-DI idle reaping, transparent crash/404 recovery, `tools/list_changed`
/// refresh, and zero-lingering-process disposal ([D-2807]).
class McpHubBroker {
  McpHubBroker({
    DateTime Function()? clock,
    this.defaultIdleTtl = const Duration(minutes: 5),
    SecretRedactor? redactor,
    McpHttpSsrfPolicy? ssrfPolicy,
    McpTransportFactory? transportFactory,
    McpHubEventCallback? onEvent,
    this.initializeTimeout = const Duration(seconds: 15),
    List<McpServerSpec> cliServers = const <McpServerSpec>[],
  }) : _clock = clock ?? DateTime.now,
       redactor = redactor ?? SecretRedactor(),
       _ssrfPolicy = ssrfPolicy ?? const McpHttpSsrfPolicy(),
       _transportFactory = transportFactory,
       _onEvent = onEvent {
    setCliServers(cliServers);
  }

  final DateTime Function() _clock;
  final Duration defaultIdleTtl;
  final SecretRedactor redactor;
  final McpHttpSsrfPolicy _ssrfPolicy;
  final McpTransportFactory? _transportFactory;
  final McpHubEventCallback? _onEvent;
  final Duration initializeTimeout;

  final List<McpServerSpec> _cliServers = <McpServerSpec>[];
  final Map<String, List<McpServerSpec>> _sessionServers =
      <String, List<McpServerSpec>>{};
  final Map<String, _CachedScopeConfig> _scopeFileConfigCache =
      <String, _CachedScopeConfig>{};
  final Map<String, _BrokerSlot> _slots = <String, _BrokerSlot>{};

  Timer? _idleSweepTimer;
  bool _disposed = false;

  bool get isDisposed => _disposed;

  /// Starts periodic background idle reaping at [interval].
  /// Tests can instead advance the injected `clock` and call [reapIdleServers] directly.
  void startIdleSweepTimer({Duration interval = const Duration(seconds: 30)}) {
    if (_disposed) {
      return;
    }
    _idleSweepTimer?.cancel();
    _idleSweepTimer = Timer.periodic(interval, (_) {
      unawaited(reapIdleServers());
    });
  }

  /// Registers daemon-wide CLI `--mcp-server` specs lazily (zero spawns / zero HTTP calls).
  void setCliServers(List<McpServerSpec> specs) {
    _cliServers
      ..clear()
      ..addAll(specs);
    for (final spec in specs) {
      spec.registerSecrets(redactor);
    }
  }

  /// Registers session-scoped ACP `session/new` `mcpServers` lazily (zero spawns / zero HTTP calls).
  /// Returns `EINVAL: DUPLICATE_MCP_SERVER_NAME` on duplicate names within [specs].
  SyscallResult<void> registerSessionServers(
    String sessionId,
    List<McpServerSpec> specs,
  ) {
    final seen = <String>{};
    for (final spec in specs) {
      final err = McpHubConfigLoader.validateServerSpec(spec);
      if (err != null) {
        return SyscallResult<void>.failure(err);
      }
      if (!seen.add(spec.name.trim())) {
        return SyscallResult<void>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'DUPLICATE_MCP_SERVER_NAME',
            message:
                'Duplicate MCP server name "${spec.name}" in session "$sessionId".',
            recoverable: false,
          ),
        );
      }
      spec.registerSecrets(redactor);
    }
    if (specs.isEmpty) {
      _sessionServers.remove(sessionId);
    } else {
      _sessionServers[sessionId] = List<McpServerSpec>.unmodifiable(specs);
    }
    return const SyscallResult<void>.success(null);
  }

  /// Removes session-scoped registrations and cleanly disconnects any active
  /// session-scoped slots belonging to [sessionId].
  Future<void> unregisterSession(String sessionId) async {
    _sessionServers.remove(sessionId);
    final keysToRemove = _slots.entries
        .where((e) => e.value.sessionId == sessionId)
        .map((e) => e.key)
        .toList(growable: false);
    if (keysToRemove.isEmpty) {
      return;
    }
    await Future.wait(
      keysToRemove.map((key) async {
        final slot = _slots.remove(key);
        if (slot != null) {
          await _disposeSlotClient(slot, reason: 'manual');
        }
      }),
    );
  }

  /// Resolves the merged effective configuration for a workspace/Bot Home/session scope
  /// without spawning any process or opening any HTTP connection (Lazy).
  Future<SyscallResult<McpHubEffectiveConfig>> resolveEffectiveConfig({
    required String workspaceHostRoot,
    String? agentHomeDir,
    String? sessionId,
    bool forceReload = false,
  }) async {
    final scopeKey = _buildScopeKey(workspaceHostRoot, agentHomeDir);
    _CachedScopeConfig? cached = forceReload
        ? null
        : _scopeFileConfigCache[scopeKey];

    if (cached == null) {
      McpHubFileConfig? botHomeConfig;
      if (agentHomeDir != null && agentHomeDir.trim().isNotEmpty) {
        final res = await McpHubConfigLoader.loadFile(
          McpHubConfigLoader.botHomeConfigPath(agentHomeDir.trim()),
          source: McpServerSource.botHome,
          redactor: redactor,
        );
        if (!res.ok) {
          return SyscallResult<McpHubEffectiveConfig>.failure(res.error!);
        }
        botHomeConfig = res.value;
      }

      McpHubFileConfig? repoConfig;
      if (workspaceHostRoot.trim().isNotEmpty) {
        final res = await McpHubConfigLoader.loadFile(
          McpHubConfigLoader.repoConfigPath(workspaceHostRoot.trim()),
          source: McpServerSource.repo,
          redactor: redactor,
        );
        if (!res.ok) {
          return SyscallResult<McpHubEffectiveConfig>.failure(res.error!);
        }
        repoConfig = res.value;
      }

      cached = _CachedScopeConfig(
        botHomeConfig: botHomeConfig,
        repoConfig: repoConfig,
      );
      _scopeFileConfigCache[scopeKey] = cached;
    }

    final cliEntries = <McpHubServerEntry>[];
    final seenCli = <String>{};
    for (final spec in _cliServers) {
      final err = McpHubConfigLoader.validateServerSpec(spec);
      if (err != null) {
        return SyscallResult<McpHubEffectiveConfig>.failure(err);
      }
      if (!seenCli.add(spec.name.trim())) {
        return SyscallResult<McpHubEffectiveConfig>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'DUPLICATE_MCP_SERVER_NAME',
            message: 'Duplicate MCP server name "${spec.name}" in CLI servers.',
            recoverable: false,
          ),
        );
      }
      spec.registerSecrets(redactor);
      cliEntries.add(
        McpHubServerEntry(spec: spec, source: McpServerSource.cli),
      );
    }

    final sessionSpecs = sessionId == null
        ? const <McpServerSpec>[]
        : (_sessionServers[sessionId] ?? const <McpServerSpec>[]);
    final sessionEntries = <McpHubServerEntry>[];
    final seenSession = <String>{};
    for (final spec in sessionSpecs) {
      final err = McpHubConfigLoader.validateServerSpec(spec);
      if (err != null) {
        return SyscallResult<McpHubEffectiveConfig>.failure(err);
      }
      if (!seenSession.add(spec.name.trim())) {
        return SyscallResult<McpHubEffectiveConfig>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'DUPLICATE_MCP_SERVER_NAME',
            message:
                'Duplicate MCP server name "${spec.name}" in session servers.',
            recoverable: false,
          ),
        );
      }
      spec.registerSecrets(redactor);
      sessionEntries.add(
        McpHubServerEntry(spec: spec, source: McpServerSource.session),
      );
    }

    return SyscallResult<McpHubEffectiveConfig>.success(
      McpHubConfigLoader.mergeConfigs(
        botHomeConfig: cached.botHomeConfig,
        repoConfig: cached.repoConfig,
        cliEntries: cliEntries,
        sessionEntries: sessionEntries,
        fallbackIdleTimeoutSeconds: defaultIdleTtl.inSeconds,
      ),
    );
  }

  /// Lists tools for [entry], lazily connecting on first use (single-flight),
  /// automatically recovering once on HTTP 404 (`MCP_SESSION_EXPIRED`), and
  /// marking crashed transports `disconnected` for transparent next-call recovery ([D-2807]).
  Future<SyscallResult<List<McpToolDescriptor>>> listToolsForEntry({
    required McpHubServerEntry entry,
    required String workspaceHostRoot,
    String? agentHomeDir,
    String? sessionId,
    int? defaultIdleTimeoutSeconds,
    bool refresh = false,
  }) async {
    if (_disposed) {
      return _disposedError<List<McpToolDescriptor>>();
    }
    final slot = _obtainSlot(
      entry: entry,
      workspaceHostRoot: workspaceHostRoot,
      agentHomeDir: agentHomeDir,
      sessionId: sessionId,
      defaultIdleTimeoutSeconds:
          defaultIdleTimeoutSeconds ?? defaultIdleTtl.inSeconds,
    );

    slot.activeCalls++;
    try {
      return await _listToolsWith404Recovery(slot, refresh: refresh);
    } finally {
      slot.activeCalls = slot.activeCalls > 0 ? slot.activeCalls - 1 : 0;
      slot.lastUsedAt = _clock();
    }
  }

  Future<SyscallResult<List<McpToolDescriptor>>> _listToolsWith404Recovery(
    _BrokerSlot slot, {
    required bool refresh,
    bool isRetry = false,
  }) async {
    final connRes = await _ensureConnected(slot);
    if (!connRes.ok) {
      return SyscallResult<List<McpToolDescriptor>>.failure(connRes.error!);
    }
    final client = connRes.value!;
    final shouldRefresh = refresh || slot.toolsStale;
    final res = await client.listTools(refresh: shouldRefresh);
    if (res.ok) {
      slot.toolsStale = false;
      slot.lastKnownTools = res.value!;
      slot.lastUsedAt = _clock();
      return res;
    }

    final err = res.error!;
    if (err.reason == 'MCP_SESSION_EXPIRED') {
      await _handleSessionExpired(slot, client);
      if (!isRetry && !_disposed) {
        final retryRes = await _listToolsWith404Recovery(
          slot,
          refresh: true,
          isRetry: true,
        );
        if (retryRes.ok) {
          return retryRes;
        }
        return SyscallResult<List<McpToolDescriptor>>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'MCP_SESSION_EXPIRED',
            message: redactor.redactString(
              'MCP HTTP session expired for "${slot.entry.name}" and automatic re-initialize failed: ${retryRes.error?.message ?? err.message}',
            ),
            recoverable: true,
          ),
        );
      }
      return SyscallResult<List<McpToolDescriptor>>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'MCP_SESSION_EXPIRED',
          message: redactor.redactString(err.message),
          recoverable: true,
        ),
      );
    }

    if (!client.isConnected ||
        err.reason == 'MCP_SERVER_DISCONNECTED' ||
        err.reason == 'MCP_WRITE_FAILED') {
      await _handleUnexpectedDisconnect(slot, client, err);
    }
    return res;
  }

  /// Calls [toolName] on [entry], lazily connecting on first use (single-flight),
  /// automatically recovering once on HTTP 404 (`MCP_SESSION_EXPIRED`), and
  /// marking crashed transports `disconnected` for transparent next-call recovery ([D-2807]).
  Future<SyscallResult<McpCallOutcome>> callToolForEntry({
    required McpHubServerEntry entry,
    required String toolName,
    required Map<String, dynamic> arguments,
    required String workspaceHostRoot,
    String? agentHomeDir,
    String? sessionId,
    int? defaultIdleTimeoutSeconds,
    CancellationToken? cancelToken,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    if (_disposed) {
      return _disposedError<McpCallOutcome>();
    }
    final slot = _obtainSlot(
      entry: entry,
      workspaceHostRoot: workspaceHostRoot,
      agentHomeDir: agentHomeDir,
      sessionId: sessionId,
      defaultIdleTimeoutSeconds:
          defaultIdleTimeoutSeconds ?? defaultIdleTtl.inSeconds,
    );

    slot.activeCalls++;
    try {
      return await _callToolWith404Recovery(
        slot,
        toolName: toolName,
        arguments: arguments,
        cancelToken: cancelToken,
        timeout: timeout,
      );
    } finally {
      slot.activeCalls = slot.activeCalls > 0 ? slot.activeCalls - 1 : 0;
      slot.lastUsedAt = _clock();
    }
  }

  Future<SyscallResult<McpCallOutcome>> _callToolWith404Recovery(
    _BrokerSlot slot, {
    required String toolName,
    required Map<String, dynamic> arguments,
    CancellationToken? cancelToken,
    required Duration timeout,
    bool isRetry = false,
  }) async {
    final connRes = await _ensureConnected(slot);
    if (!connRes.ok) {
      return SyscallResult<McpCallOutcome>.failure(connRes.error!);
    }
    final client = connRes.value!;
    if (slot.toolsStale) {
      final refreshRes = await client.listTools(refresh: true);
      if (refreshRes.ok) {
        slot.toolsStale = false;
        slot.lastKnownTools = refreshRes.value!;
      } else if (refreshRes.error?.reason == 'MCP_SESSION_EXPIRED') {
        await _handleSessionExpired(slot, client);
        if (!isRetry && !_disposed) {
          return _callToolWith404Recovery(
            slot,
            toolName: toolName,
            arguments: arguments,
            cancelToken: cancelToken,
            timeout: timeout,
            isRetry: true,
          );
        }
        return SyscallResult<McpCallOutcome>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'MCP_SESSION_EXPIRED',
            message: redactor.redactString(
              refreshRes.error?.message ??
                  'MCP HTTP session expired for "${slot.entry.name}".',
            ),
            recoverable: true,
          ),
        );
      }
    }

    final res = await client.callTool(
      toolName,
      arguments,
      cancelToken: cancelToken,
      timeout: timeout,
    );
    if (res.ok) {
      slot.lastUsedAt = _clock();
      return res;
    }

    final err = res.error!;
    if (err.reason == 'MCP_SESSION_EXPIRED') {
      await _handleSessionExpired(slot, client);
      if (!isRetry && !_disposed) {
        final retryRes = await _callToolWith404Recovery(
          slot,
          toolName: toolName,
          arguments: arguments,
          cancelToken: cancelToken,
          timeout: timeout,
          isRetry: true,
        );
        if (retryRes.ok) {
          return retryRes;
        }
        return SyscallResult<McpCallOutcome>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'MCP_SESSION_EXPIRED',
            message: redactor.redactString(
              'MCP HTTP session expired for "${slot.entry.name}" and automatic re-initialize failed: ${retryRes.error?.message ?? err.message}',
            ),
            recoverable: true,
          ),
        );
      }
      return SyscallResult<McpCallOutcome>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'MCP_SESSION_EXPIRED',
          message: redactor.redactString(err.message),
          recoverable: true,
        ),
      );
    }

    if (!client.isConnected ||
        err.reason == 'MCP_SERVER_DISCONNECTED' ||
        err.reason == 'MCP_WRITE_FAILED') {
      await _handleUnexpectedDisconnect(slot, client, err);
    }
    return res;
  }

  /// Reaps all connected servers with `activeCalls == 0` whose idle elapsed time
  /// (`clock().difference(lastUsedAt)`) is `>= effectiveIdleTtl` ([D-2807]).
  /// Returns the list of reaped server names.
  Future<List<String>> reapIdleServers() async {
    if (_disposed) {
      return const <String>[];
    }
    final now = _clock();
    final toReap = <_BrokerSlot>[];
    for (final slot in _slots.values) {
      if (slot.client == null || slot.activeCalls > 0) {
        continue;
      }
      final lastUsed = slot.lastUsedAt;
      if (lastUsed == null) {
        continue;
      }
      if (now.difference(lastUsed) >= slot.effectiveIdleTtl) {
        toReap.add(slot);
      }
    }
    if (toReap.isEmpty) {
      return const <String>[];
    }
    final reapedNames = <String>[];
    await Future.wait(
      toReap.map((slot) async {
        // Re-check activeCalls before closing in case a call started concurrently.
        if (slot.activeCalls > 0 || slot.client == null) {
          return;
        }
        await _disposeSlotClient(slot, reason: 'idle');
        slot.status = McpServerConnectionStatus.idle;
        reapedNames.add(slot.entry.name);
      }),
    );
    return reapedNames;
  }

  /// Reloads declarative config files for `(workspaceHostRoot, agentHomeDir)`,
  /// disconnects any removed or spec-changed servers, marks remaining connected
  /// servers' tool catalogs stale, and never eagerly spawns new servers ([D-2807], [D-2812]).
  Future<SyscallResult<({McpHubEffectiveConfig config, List<String> disconnectedServers})>>
  reloadConfig({
    required String workspaceHostRoot,
    String? agentHomeDir,
    String? sessionId,
  }) async {
    final configRes = await resolveEffectiveConfig(
      workspaceHostRoot: workspaceHostRoot,
      agentHomeDir: agentHomeDir,
      sessionId: sessionId,
      forceReload: true,
    );
    if (!configRes.ok) {
      return SyscallResult<
        ({McpHubEffectiveConfig config, List<String> disconnectedServers})
      >.failure(configRes.error!);
    }

    final newConfig = configRes.value!;
    final scopeKey = _buildScopeKey(workspaceHostRoot, agentHomeDir);
    final disconnected = <String>[];

    final relevantKeys = _slots.entries
        .where(
          (e) =>
              e.value.scopeKey == scopeKey &&
              (e.value.sessionId == null || e.value.sessionId == sessionId),
        )
        .map((e) => e.key)
        .toList(growable: false);

    for (final key in relevantKeys) {
      final slot = _slots[key];
      if (slot == null) {
        continue;
      }
      final updatedEntry = newConfig.serverByName(slot.entry.name);
      if (updatedEntry == null) {
        _slots.remove(key);
        if (slot.client != null) {
          disconnected.add(slot.entry.name);
        }
        await _disposeSlotClient(slot, reason: 'reload');
        continue;
      }

      if (!slot.entry.hasSameConnectionSpec(updatedEntry)) {
        if (slot.client != null) {
          disconnected.add(slot.entry.name);
        }
        await _disposeSlotClient(slot, reason: 'reload');
        slot.entry = updatedEntry;
        slot.defaultIdleTimeoutSeconds = newConfig.defaultIdleTimeoutSeconds;
        slot.status = McpServerConnectionStatus.idle;
        slot.toolsStale = true;
        slot.lastKnownTools = const <McpToolDescriptor>[];
      } else {
        slot.entry = updatedEntry;
        slot.defaultIdleTimeoutSeconds = newConfig.defaultIdleTimeoutSeconds;
        slot.toolsStale = true;
      }
    }

    return SyscallResult<
      ({McpHubEffectiveConfig config, List<String> disconnectedServers})
    >.success((config: newConfig, disconnectedServers: disconnected));
  }

  /// Cleanly disconnects a specific server by name within the given scope ([D-2812]).
  Future<List<String>> disconnectServer(
    String serverName, {
    required String workspaceHostRoot,
    String? agentHomeDir,
    String? sessionId,
    String reason = 'manual',
  }) async {
    final scopeKey = _buildScopeKey(workspaceHostRoot, agentHomeDir);
    final matching = _slots.values
        .where(
          (slot) =>
              slot.entry.name == serverName &&
              slot.scopeKey == scopeKey &&
              (slot.sessionId == null || slot.sessionId == sessionId),
        )
        .toList(growable: false);
    final disconnected = <String>[];
    for (final slot in matching) {
      if (slot.client != null ||
          slot.status == McpServerConnectionStatus.connected ||
          slot.status == McpServerConnectionStatus.connecting) {
        disconnected.add(slot.entry.name);
      }
      await _disposeSlotClient(slot, reason: reason);
      slot.status = McpServerConnectionStatus.idle;
    }
    return disconnected;
  }

  /// Cleanly disconnects all active servers (optionally scoped to a workspace/Bot Home) ([D-2812]).
  Future<List<String>> disconnectAll({
    String? workspaceHostRoot,
    String? agentHomeDir,
    String reason = 'manual',
  }) async {
    final filterScopeKey = workspaceHostRoot == null
        ? null
        : _buildScopeKey(workspaceHostRoot, agentHomeDir);
    final targets = _slots.values
        .where(
          (slot) => filterScopeKey == null || slot.scopeKey == filterScopeKey,
        )
        .toList(growable: false);
    final disconnected = <String>[];
    await Future.wait(
      targets.map((slot) async {
        if (slot.client != null ||
            slot.status == McpServerConnectionStatus.connected ||
            slot.status == McpServerConnectionStatus.connecting) {
          disconnected.add(slot.entry.name);
        }
        await _disposeSlotClient(slot, reason: reason);
        slot.status = McpServerConnectionStatus.idle;
      }),
    );
    return disconnected;
  }

  /// Invalidates cached configs and disconnects shared slots belonging to the
  /// previous workspace/Bot Home scope on `onBeforeWorkspaceSwitch` ([D-2806]).
  Future<void> onWorkspaceSwitch({
    String? previousWorkspaceHostRoot,
    String? previousAgentHomeDir,
  }) async {
    if (previousWorkspaceHostRoot != null) {
      final scopeKey = _buildScopeKey(
        previousWorkspaceHostRoot,
        previousAgentHomeDir,
      );
      _scopeFileConfigCache.remove(scopeKey);
      final keysToRemove = _slots.entries
          .where((e) => e.value.scopeKey == scopeKey)
          .map((e) => e.key)
          .toList(growable: false);
      await Future.wait(
        keysToRemove.map((key) async {
          final slot = _slots.remove(key);
          if (slot != null) {
            await _disposeSlotClient(slot, reason: 'reload');
          }
        }),
      );
    } else {
      _scopeFileConfigCache.clear();
      await disconnectAll(reason: 'reload');
    }
  }

  /// Returns current runtime snapshots for all servers in [config] (secrets masked).
  List<McpServerRuntimeSnapshot> buildSnapshots({
    required McpHubEffectiveConfig config,
    required String workspaceHostRoot,
    String? agentHomeDir,
    String? sessionId,
  }) {
    final now = _clock();
    final scopeKey = _buildScopeKey(workspaceHostRoot, agentHomeDir);
    return config.servers.map((entry) {
      final slotKey = _buildSlotKey(
        entry: entry,
        scopeKey: scopeKey,
        sessionId: sessionId,
      );
      final slot = _slots[slotKey];
      if (slot == null) {
        return McpServerRuntimeSnapshot(
          entry: entry,
          status: McpServerConnectionStatus.idle,
          cachedToolCount: 0,
          effectiveIdleTimeoutSeconds:
              entry.spec.idleTimeoutSeconds ?? config.defaultIdleTimeoutSeconds,
        );
      }
      final effectiveStatus =
          (slot.status == McpServerConnectionStatus.connected &&
              (slot.client == null || !slot.client!.isConnected))
          ? McpServerConnectionStatus.disconnected
          : slot.status;
      final idleSecs =
          effectiveStatus == McpServerConnectionStatus.connected &&
              slot.lastUsedAt != null
          ? now.difference(slot.lastUsedAt!).inSeconds.clamp(0, 1 << 30)
          : null;
      return McpServerRuntimeSnapshot(
        entry: entry,
        status: effectiveStatus,
        cachedToolCount: slot.client?.cachedTools.length ?? slot.lastKnownTools.length,
        effectiveIdleTimeoutSeconds: slot.effectiveIdleTimeoutSeconds,
        idleSeconds: idleSecs,
        lastError: slot.lastError,
      );
    }).toList(growable: false);
  }

  /// Number of currently connected server slots across all scopes.
  int get connectedCount => _slots.values
      .where(
        (s) =>
            s.status == McpServerConnectionStatus.connected &&
            s.client != null &&
            s.client!.isConnected,
      )
      .length;

  /// Idempotently stops the idle sweep timer and terminates all active MCP
  /// transports (`stdio` 0 lingering processes, `http` `DELETE` cleanup) ([D-2806], [D-2807]).
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _idleSweepTimer?.cancel();
    _idleSweepTimer = null;

    final allSlots = _slots.values.toList(growable: false);
    _slots.clear();
    _scopeFileConfigCache.clear();
    _sessionServers.clear();

    await Future.wait(
      allSlots.map((slot) => _disposeSlotClient(slot, reason: 'dispose')),
    );
  }

  _BrokerSlot _obtainSlot({
    required McpHubServerEntry entry,
    required String workspaceHostRoot,
    String? agentHomeDir,
    String? sessionId,
    required int defaultIdleTimeoutSeconds,
  }) {
    final scopeKey = _buildScopeKey(workspaceHostRoot, agentHomeDir);
    final slotKey = _buildSlotKey(
      entry: entry,
      scopeKey: scopeKey,
      sessionId: sessionId,
    );
    final existing = _slots[slotKey];
    if (existing != null) {
      existing.entry = entry;
      existing.defaultIdleTimeoutSeconds = defaultIdleTimeoutSeconds;
      return existing;
    }
    final created = _BrokerSlot(
      slotKey: slotKey,
      scopeKey: scopeKey,
      workspaceHostRoot: workspaceHostRoot,
      entry: entry,
      defaultIdleTimeoutSeconds: defaultIdleTimeoutSeconds,
      sessionId: entry.source == McpServerSource.session ? sessionId : null,
    );
    _slots[slotKey] = created;
    return created;
  }

  Future<SyscallResult<StdioMcpClient>> _ensureConnected(_BrokerSlot slot) {
    if (_disposed) {
      return Future<SyscallResult<StdioMcpClient>>.value(
        _disposedError<StdioMcpClient>(),
      );
    }

    final existing = slot.client;
    if (existing != null && existing.isConnected) {
      slot.lastUsedAt = _clock();
      return Future<SyscallResult<StdioMcpClient>>.value(
        SyscallResult<StdioMcpClient>.success(existing),
      );
    }

    final inFlight = slot.inFlightConnect;
    if (inFlight != null) {
      return inFlight;
    }

    final future = _connectSlotSingleFlight(slot);
    slot.inFlightConnect = future;
    return future;
  }

  Future<SyscallResult<StdioMcpClient>> _connectSlotSingleFlight(
    _BrokerSlot slot,
  ) async {
    try {
      // Clean up any stale client before creating a fresh one.
      if (slot.client != null) {
        await _disposeSlotClient(slot, reason: 'error', emitEvent: false);
      }
      if (_disposed) {
        return _disposedError<StdioMcpClient>();
      }

      slot.status = McpServerConnectionStatus.connecting;
      slot.lastError = null;
      slot.entry.spec.registerSecrets(redactor);

      final StdioMcpClient client;
      try {
        if (_transportFactory != null) {
          final transport = _transportFactory(
            spec: slot.entry.spec,
            workspaceHostRoot: slot.workspaceHostRoot,
            redactor: redactor,
            ssrfPolicy: _ssrfPolicy,
          );
          client = StdioMcpClient(
            spec: slot.entry.spec,
            transport: transport,
            redactor: redactor,
          );
        } else {
          client = StdioMcpClient.fromSpec(
            spec: slot.entry.spec,
            workspaceHostRoot: slot.workspaceHostRoot,
            redactor: redactor,
            ssrfPolicy: _ssrfPolicy,
          );
        }
      } on McpTransportException catch (e) {
        final err = e.toSyscallError(redactor: redactor);
        slot.status = McpServerConnectionStatus.failed;
        slot.lastError = err.message;
        _emitEvent('mcp_hub.server.error', <String, dynamic>{
          'server': slot.entry.name,
          'reason': err.reason,
          'message': err.message,
        });
        return SyscallResult<StdioMcpClient>.failure(err);
      } catch (e) {
        final msg = redactor.redactString(
          'Failed to create transport for MCP server "${slot.entry.name}": $e',
        );
        final err = SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'MCP_CONNECT_FAILED',
          message: msg,
          recoverable: true,
        );
        slot.status = McpServerConnectionStatus.failed;
        slot.lastError = msg;
        _emitEvent('mcp_hub.server.error', <String, dynamic>{
          'server': slot.entry.name,
          'reason': err.reason,
          'message': msg,
        });
        return SyscallResult<StdioMcpClient>.failure(err);
      }

      final connRes = await client.connect(
        initializeTimeout: initializeTimeout,
      );
      if (_disposed) {
        await client.dispose();
        return _disposedError<StdioMcpClient>();
      }

      if (!connRes.ok) {
        await client.dispose();
        final err = connRes.error!;
        final safeMsg = redactor.redactString(err.message);
        slot.client = null;
        slot.status = McpServerConnectionStatus.failed;
        slot.lastError = safeMsg;
        _emitEvent('mcp_hub.server.error', <String, dynamic>{
          'server': slot.entry.name,
          'reason': err.reason,
          'message': safeMsg,
        });
        return SyscallResult<StdioMcpClient>.failure(
          SyscallError(
            code: err.code,
            reason: err.reason,
            message: safeMsg,
            recoverable: err.recoverable,
            details: err.details,
          ),
        );
      }

      slot.client = client;
      slot.status = McpServerConnectionStatus.connected;
      slot.lastUsedAt = _clock();
      slot.toolsStale = false;
      slot.lastKnownTools = client.cachedTools;
      slot.notifSub = client.transport.incomingNotifications.listen((msg) {
        if (msg['method'] == 'notifications/tools/list_changed') {
          _onToolsListChanged(slot, client);
        }
      });

      _emitEvent('mcp_hub.server.connected', <String, dynamic>{
        'server': slot.entry.name,
        'transportType': slot.entry.spec.transportType,
        'toolCount': client.cachedTools.length,
      });

      return SyscallResult<StdioMcpClient>.success(client);
    } finally {
      slot.inFlightConnect = null;
    }
  }

  void _onToolsListChanged(_BrokerSlot slot, StdioMcpClient client) {
    if (_disposed || slot.client != client) {
      return;
    }
    slot.toolsStale = true;
    if (slot.inFlightRefresh != null) {
      return;
    }
    final refreshFuture = () async {
      try {
        if (_disposed || slot.client != client || !client.isConnected) {
          return;
        }
        final refreshed = await client.refreshTools();
        if (_disposed || slot.client != client) {
          return;
        }
        slot.toolsStale = false;
        slot.lastKnownTools = refreshed;
        _emitEvent('mcp_hub.tools_refreshed', <String, dynamic>{
          'server': slot.entry.name,
          'toolCount': refreshed.length,
        });
      } catch (_) {
        // Keep toolsStale = true so the next foreground call retries refresh.
      } finally {
        slot.inFlightRefresh = null;
      }
    }();
    slot.inFlightRefresh = refreshFuture;
    unawaited(refreshFuture);
  }

  Future<void> _handleSessionExpired(
    _BrokerSlot slot,
    StdioMcpClient expiredClient,
  ) async {
    if (slot.client == expiredClient) {
      await _disposeSlotClient(slot, reason: 'error');
      slot.status = McpServerConnectionStatus.disconnected;
    }
  }

  Future<void> _handleUnexpectedDisconnect(
    _BrokerSlot slot,
    StdioMcpClient brokenClient,
    SyscallError error,
  ) async {
    final safeMsg = redactor.redactString(error.message);
    slot.lastError = safeMsg;
    if (slot.client == brokenClient) {
      await _disposeSlotClient(slot, reason: 'error');
      slot.status = McpServerConnectionStatus.disconnected;
    }
    _emitEvent('mcp_hub.server.error', <String, dynamic>{
      'server': slot.entry.name,
      'reason': error.reason,
      'message': safeMsg,
    });
  }

  Future<void> _disposeSlotClient(
    _BrokerSlot slot, {
    required String reason,
    bool emitEvent = true,
  }) async {
    final sub = slot.notifSub;
    slot.notifSub = null;
    await sub?.cancel();

    final client = slot.client;
    slot.client = null;
    if (client != null) {
      try {
        await client.dispose();
      } catch (_) {}
      if (emitEvent && !_disposed) {
        _emitEvent('mcp_hub.server.disconnected', <String, dynamic>{
          'server': slot.entry.name,
          'transportType': slot.entry.spec.transportType,
          'reason': reason,
        });
      }
    }
  }

  void _emitEvent(String eventType, Map<String, dynamic> payload) {
    if (_disposed || _onEvent == null) {
      return;
    }
    final safePayload = redactor.redactJson(payload) as Map<String, dynamic>;
    _onEvent(eventType, safePayload);
  }

  static String _buildScopeKey(
    String workspaceHostRoot,
    String? agentHomeDir,
  ) {
    final normWs = workspaceHostRoot.trim().isEmpty
        ? ''
        : p.normalize(workspaceHostRoot.trim()).toLowerCase();
    final normHome = (agentHomeDir == null || agentHomeDir.trim().isEmpty)
        ? ''
        : p.normalize(agentHomeDir.trim()).toLowerCase();
    return '$normWs|$normHome';
  }

  static String _buildSlotKey({
    required McpHubServerEntry entry,
    required String scopeKey,
    String? sessionId,
  }) {
    if (entry.source == McpServerSource.session &&
        sessionId != null &&
        sessionId.isNotEmpty) {
      return 'session:$sessionId:${entry.name}';
    }
    return 'shared:$scopeKey:${entry.name}';
  }

  static SyscallResult<T> _disposedError<T>() => SyscallResult<T>.failure(
    const SyscallError(
      code: SyscallErrorCode.eio,
      reason: 'MCP_HUB_DISPOSED',
      message: 'MCP Hub broker has been disposed.',
      recoverable: false,
    ),
  );
}
