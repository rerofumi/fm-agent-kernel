import 'dart:convert';
import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:path/path.dart' as p;

/// Origin source of a configured MCP server entry, ordered from lowest to highest
/// merge priority (`botHome` < `repo` < `cli` < `session`) ([D-2808]).
enum McpServerSource {
  botHome('bot_home'),
  repo('repo'),
  cli('cli'),
  session('session');

  const McpServerSource(this.wireName);

  final String wireName;
}

/// Approval policy applied to `call_tool` invocations for a server or persona ([D-2808], [D-2809]).
enum McpApprovalPolicy {
  ask('ask'),
  deny('deny');

  const McpApprovalPolicy(this.wireName);

  final String wireName;

  static McpApprovalPolicy? tryParse(String? raw) {
    final normalized = raw?.trim().toLowerCase();
    for (final value in McpApprovalPolicy.values) {
      if (value.wireName == normalized) {
        return value;
      }
    }
    return null;
  }
}

/// Per-persona server/tool ACL and approval override rule ([D-2808], [D-2809]).
class McpHubPersonaAclRule {
  McpHubPersonaAclRule({
    List<String>? allowServers,
    List<String> denyServers = const <String>[],
    Map<String, List<String>>? allowTools,
    this.approvalPolicy,
  }) : allowServers = allowServers == null
           ? null
           : List<String>.unmodifiable(allowServers),
       denyServers = List<String>.unmodifiable(denyServers),
       allowTools = allowTools == null
           ? null
           : Map<String, List<String>>.unmodifiable(
               allowTools.map(
                 (k, v) => MapEntry<String, List<String>>(
                   k,
                   List<String>.unmodifiable(v),
                 ),
               ),
             );

  final List<String>? allowServers;
  final List<String> denyServers;
  final Map<String, List<String>>? allowTools;
  final McpApprovalPolicy? approvalPolicy;
}

/// Declarative ACL block parsed from `servers.json` ([D-2808], [D-2809]).
class McpHubAclConfig {
  McpHubAclConfig({
    this.defaultPolicy = 'allow',
    Map<String, McpHubPersonaAclRule> personas =
        const <String, McpHubPersonaAclRule>{},
  }) : personas = Map<String, McpHubPersonaAclRule>.unmodifiable(personas);

  /// `'allow'` (default) or `'deny'`.
  final String defaultPolicy;
  final Map<String, McpHubPersonaAclRule> personas;
}

/// Normalized MCP server entry paired with its source and approval policy ([D-2808]).
class McpHubServerEntry {
  const McpHubServerEntry({
    required this.spec,
    required this.source,
    this.approvalPolicy = McpApprovalPolicy.ask,
  });

  final McpServerSpec spec;
  final McpServerSource source;
  final McpApprovalPolicy approvalPolicy;

  String get name => spec.name;

  /// Structural equality check on the transport/connection specification to detect
  /// definition changes during `reload` ([D-2807], [D-2812]).
  bool hasSameConnectionSpec(McpHubServerEntry other) {
    final a = spec;
    final b = other.spec;
    if (a.name != b.name ||
        a.transportType != b.transportType ||
        a.command != b.command ||
        a.cwd != b.cwd ||
        a.url != b.url ||
        a.allowPrivateNetwork != b.allowPrivateNetwork ||
        a.idleTimeoutSeconds != b.idleTimeoutSeconds) {
      return false;
    }
    if (a.args.length != b.args.length) {
      return false;
    }
    for (var i = 0; i < a.args.length; i++) {
      if (a.args[i] != b.args[i]) {
        return false;
      }
    }
    if (a.env.length != b.env.length) {
      return false;
    }
    for (var i = 0; i < a.env.length; i++) {
      if (a.env[i].name != b.env[i].name || a.env[i].value != b.env[i].value) {
        return false;
      }
    }
    if (a.headers.length != b.headers.length) {
      return false;
    }
    for (var i = 0; i < a.headers.length; i++) {
      if (a.headers[i].name != b.headers[i].name ||
          a.headers[i].value != b.headers[i].value) {
        return false;
      }
    }
    return true;
  }
}

/// Parsed contents of a single `servers.json` configuration file ([D-2808]).
class McpHubFileConfig {
  McpHubFileConfig({
    this.version = 1,
    this.defaultIdleTimeoutSeconds,
    List<McpHubServerEntry> servers = const <McpHubServerEntry>[],
    this.acl,
  }) : servers = List<McpHubServerEntry>.unmodifiable(servers);

  final int version;
  final int? defaultIdleTimeoutSeconds;
  final List<McpHubServerEntry> servers;
  final McpHubAclConfig? acl;
}

/// Merged effective MCP Hub configuration across all 4 sources ([D-2808]).
class McpHubEffectiveConfig {
  McpHubEffectiveConfig({
    this.defaultIdleTimeoutSeconds = 300,
    Map<String, McpHubServerEntry> serversByName =
        const <String, McpHubServerEntry>{},
    this.acl,
  }) : serversByName = Map<String, McpHubServerEntry>.unmodifiable(
         serversByName,
       );

  final int defaultIdleTimeoutSeconds;
  final Map<String, McpHubServerEntry> serversByName;
  final McpHubAclConfig? acl;

  List<McpHubServerEntry> get servers =>
      List<McpHubServerEntry>.unmodifiable(serversByName.values);

  McpHubServerEntry? serverByName(String name) => serversByName[name];
}

/// Declarative `servers.json` loader, priority merger, and Fail-Closed validator ([D-2808]).
///
/// Priority order (highest to lowest):
/// 1. ACP `session/new` `mcpServers` (session-scoped)
/// 2. Startup CLI `--mcp-server` (daemon-wide)
/// 3. Repository `<target_repo>/.agent_os/services/mcp_hub/servers.json`
/// 4. Bot Home `<bot_home>/services/mcp_hub/servers.json` (VFS Read-Only protected)
class McpHubConfigLoader {
  const McpHubConfigLoader._();

  static const int defaultIdleTimeoutSeconds = 300;

  /// Bot Home configuration file path (`<bot_home>/services/mcp_hub/servers.json`).
  static String botHomeConfigPath(String agentHomeDir) =>
      p.join(agentHomeDir, 'services', 'mcp_hub', 'servers.json');

  /// Repository configuration file path (`<target_repo>/.agent_os/services/mcp_hub/servers.json`).
  static String repoConfigPath(String workspaceHostRoot) =>
      p.join(workspaceHostRoot, '.agent_os', 'services', 'mcp_hub', 'servers.json');

  /// Parses and validates a single `servers.json` string with Fail-Closed semantics.
  /// Immediately registers all `env[].value` and `headers[].value` secrets with [redactor].
  static SyscallResult<McpHubFileConfig> parseJsonString(
    String rawJson, {
    required McpServerSource source,
    SecretRedactor? redactor,
  }) {
    final Object? decoded;
    try {
      decoded = jsonDecode(rawJson);
    } on FormatException catch (e) {
      return SyscallResult<McpHubFileConfig>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_MCP_HUB_CONFIG',
          message: 'Invalid JSON in MCP Hub config (${source.wireName}): ${e.message}',
          recoverable: false,
        ),
      );
    }

    if (decoded is! Map<dynamic, dynamic>) {
      return SyscallResult<McpHubFileConfig>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_MCP_HUB_CONFIG',
          message:
              'MCP Hub config (${source.wireName}) root must be a JSON object.',
          recoverable: false,
        ),
      );
    }

    final map = Map<String, dynamic>.from(decoded);

    var version = 1;
    if (map.containsKey('version')) {
      final rawVersion = map['version'];
      if (rawVersion is! int || rawVersion != 1) {
        return _invalidConfig(
          'Unsupported MCP Hub config version "$rawVersion" (expected 1).',
        );
      }
      version = rawVersion;
    }

    int? idleTimeout;
    if (map.containsKey('defaultIdleTimeoutSeconds') &&
        map['defaultIdleTimeoutSeconds'] != null) {
      final rawIdle = map['defaultIdleTimeoutSeconds'];
      if (rawIdle is! int || rawIdle <= 0) {
        return _invalidConfig(
          'MCP Hub config "defaultIdleTimeoutSeconds" must be a positive integer.',
        );
      }
      idleTimeout = rawIdle;
    }

    final servers = <McpHubServerEntry>[];
    final seenNames = <String>{};
    if (map.containsKey('servers') && map['servers'] != null) {
      final rawServers = map['servers'];
      if (rawServers is! List<dynamic>) {
        return _invalidConfig(
          'MCP Hub config "servers" must be a JSON array.',
        );
      }
      for (var i = 0; i < rawServers.length; i++) {
        final item = rawServers[i];
        if (item is! Map<dynamic, dynamic>) {
          return _invalidConfig(
            'MCP Hub config "servers[$i]" must be a JSON object.',
          );
        }
        final parsed = _parseServerEntry(
          Map<String, dynamic>.from(item),
          source: source,
          index: i,
          redactor: redactor,
        );
        if (!parsed.ok) {
          return SyscallResult<McpHubFileConfig>.failure(parsed.error!);
        }
        final entry = parsed.value!;
        if (!seenNames.add(entry.name)) {
          return SyscallResult<McpHubFileConfig>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'DUPLICATE_MCP_SERVER_NAME',
              message:
                  'Duplicate MCP server name "${entry.name}" in ${source.wireName} config.',
              recoverable: false,
            ),
          );
        }
        servers.add(entry);
      }
    }

    McpHubAclConfig? acl;
    if (map.containsKey('acl') && map['acl'] != null) {
      final rawAcl = map['acl'];
      if (rawAcl is! Map<dynamic, dynamic>) {
        return _invalidConfig('MCP Hub config "acl" must be a JSON object.');
      }
      final parsedAcl = _parseAclConfig(Map<String, dynamic>.from(rawAcl));
      if (!parsedAcl.ok) {
        return SyscallResult<McpHubFileConfig>.failure(parsedAcl.error!);
      }
      acl = parsedAcl.value;
    }

    return SyscallResult<McpHubFileConfig>.success(
      McpHubFileConfig(
        version: version,
        defaultIdleTimeoutSeconds: idleTimeout,
        servers: servers,
        acl: acl,
      ),
    );
  }

  /// Loads and parses a `servers.json` file if it exists.
  /// Returns `SyscallResult.success(null)` if the file does not exist.
  static Future<SyscallResult<McpHubFileConfig?>> loadFile(
    String filePath, {
    required McpServerSource source,
    SecretRedactor? redactor,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      return const SyscallResult<McpHubFileConfig?>.success(null);
    }
    final String raw;
    try {
      raw = await file.readAsString();
    } on FileSystemException catch (e) {
      return SyscallResult<McpHubFileConfig?>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'INVALID_MCP_HUB_CONFIG',
          message:
              'Failed to read MCP Hub config (${source.wireName}): ${e.message}',
          recoverable: false,
        ),
      );
    }
    final parsed = parseJsonString(raw, source: source, redactor: redactor);
    if (!parsed.ok) {
      return SyscallResult<McpHubFileConfig?>.failure(parsed.error!);
    }
    return SyscallResult<McpHubFileConfig?>.success(parsed.value);
  }

  /// Loads Bot Home and Repository `servers.json` files (when present) and merges
  /// them with CLI `--mcp-server` and session `mcpServers` in strict priority order:
  /// `session` > `cli` > `repo` > `botHome` ([D-2808]).
  static Future<SyscallResult<McpHubEffectiveConfig>> loadAndMerge({
    String? agentHomeDir,
    String? workspaceHostRoot,
    List<McpServerSpec> cliServers = const <McpServerSpec>[],
    List<McpServerSpec> sessionServers = const <McpServerSpec>[],
    int fallbackIdleTimeoutSeconds = defaultIdleTimeoutSeconds,
    SecretRedactor? redactor,
  }) async {
    McpHubFileConfig? botHomeConfig;
    if (agentHomeDir != null && agentHomeDir.trim().isNotEmpty) {
      final res = await loadFile(
        botHomeConfigPath(agentHomeDir.trim()),
        source: McpServerSource.botHome,
        redactor: redactor,
      );
      if (!res.ok) {
        return SyscallResult<McpHubEffectiveConfig>.failure(res.error!);
      }
      botHomeConfig = res.value;
    }

    McpHubFileConfig? repoConfig;
    if (workspaceHostRoot != null && workspaceHostRoot.trim().isNotEmpty) {
      final res = await loadFile(
        repoConfigPath(workspaceHostRoot.trim()),
        source: McpServerSource.repo,
        redactor: redactor,
      );
      if (!res.ok) {
        return SyscallResult<McpHubEffectiveConfig>.failure(res.error!);
      }
      repoConfig = res.value;
    }

    final cliEntriesRes = _validateSpecList(
      cliServers,
      source: McpServerSource.cli,
      redactor: redactor,
    );
    if (!cliEntriesRes.ok) {
      return SyscallResult<McpHubEffectiveConfig>.failure(cliEntriesRes.error!);
    }

    final sessionEntriesRes = _validateSpecList(
      sessionServers,
      source: McpServerSource.session,
      redactor: redactor,
    );
    if (!sessionEntriesRes.ok) {
      return SyscallResult<McpHubEffectiveConfig>.failure(
        sessionEntriesRes.error!,
      );
    }

    return SyscallResult<McpHubEffectiveConfig>.success(
      mergeConfigs(
        botHomeConfig: botHomeConfig,
        repoConfig: repoConfig,
        cliEntries: cliEntriesRes.value!,
        sessionEntries: sessionEntriesRes.value!,
        fallbackIdleTimeoutSeconds: fallbackIdleTimeoutSeconds,
      ),
    );
  }

  /// Pure in-memory priority merge of already-validated config sources.
  static McpHubEffectiveConfig mergeConfigs({
    McpHubFileConfig? botHomeConfig,
    McpHubFileConfig? repoConfig,
    List<McpHubServerEntry> cliEntries = const <McpHubServerEntry>[],
    List<McpHubServerEntry> sessionEntries = const <McpHubServerEntry>[],
    int fallbackIdleTimeoutSeconds = defaultIdleTimeoutSeconds,
  }) {
    final merged = <String, McpHubServerEntry>{};
    if (botHomeConfig != null) {
      for (final entry in botHomeConfig.servers) {
        merged[entry.name] = entry;
      }
    }
    if (repoConfig != null) {
      for (final entry in repoConfig.servers) {
        merged[entry.name] = entry;
      }
    }
    for (final entry in cliEntries) {
      merged[entry.name] = entry;
    }
    for (final entry in sessionEntries) {
      merged[entry.name] = entry;
    }

    final effectiveIdle =
        repoConfig?.defaultIdleTimeoutSeconds ??
        botHomeConfig?.defaultIdleTimeoutSeconds ??
        fallbackIdleTimeoutSeconds;

    final effectiveAcl = _mergeAcl(botHomeConfig?.acl, repoConfig?.acl);

    return McpHubEffectiveConfig(
      defaultIdleTimeoutSeconds: effectiveIdle,
      serversByName: merged,
      acl: effectiveAcl,
    );
  }

  static McpHubAclConfig? _mergeAcl(
    McpHubAclConfig? botHomeAcl,
    McpHubAclConfig? repoAcl,
  ) {
    if (botHomeAcl == null) {
      return repoAcl;
    }
    if (repoAcl == null) {
      return botHomeAcl;
    }
    final personas = <String, McpHubPersonaAclRule>{
      ...botHomeAcl.personas,
      ...repoAcl.personas,
    };
    return McpHubAclConfig(
      defaultPolicy: repoAcl.defaultPolicy,
      personas: personas,
    );
  }

  static SyscallResult<List<McpHubServerEntry>> _validateSpecList(
    List<McpServerSpec> specs, {
    required McpServerSource source,
    SecretRedactor? redactor,
  }) {
    final seen = <String>{};
    final out = <McpHubServerEntry>[];
    for (final spec in specs) {
      final name = spec.name.trim();
      if (name.isEmpty) {
        return SyscallResult<List<McpHubServerEntry>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_MCP_HUB_CONFIG',
            message: 'MCP server in ${source.wireName} has an empty name.',
            recoverable: false,
          ),
        );
      }
      if (!seen.add(name)) {
        return SyscallResult<List<McpHubServerEntry>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'DUPLICATE_MCP_SERVER_NAME',
            message:
                'Duplicate MCP server name "$name" in ${source.wireName} servers.',
            recoverable: false,
          ),
        );
      }
      final err = validateServerSpec(spec);
      if (err != null) {
        return SyscallResult<List<McpHubServerEntry>>.failure(err);
      }
      if (redactor != null) {
        _registerSpecSecrets(spec, redactor);
      }
      out.add(McpHubServerEntry(spec: spec, source: source));
    }
    return SyscallResult<List<McpHubServerEntry>>.success(out);
  }

  /// Validates a single [McpServerSpec] with Fail-Closed checks.
  static SyscallError? validateServerSpec(McpServerSpec spec) {
    final name = spec.name.trim();
    if (name.isEmpty) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_MCP_HUB_CONFIG',
        message: 'MCP server "name" must be non-empty.',
        recoverable: false,
      );
    }
    final normalizedType = spec.transportType.trim().toLowerCase();
    if (normalizedType != 'stdio' && normalizedType != 'http') {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_MCP_HUB_CONFIG',
        message:
            'MCP server "$name" uses unsupported transport "${spec.transportType}".',
        recoverable: false,
      );
    }
    if (spec.idleTimeoutSeconds != null && spec.idleTimeoutSeconds! <= 0) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_MCP_HUB_CONFIG',
        message:
            'MCP server "$name" "idleTimeoutSeconds" must be a positive integer.',
        recoverable: false,
      );
    }
    if (normalizedType == 'stdio') {
      if (spec.command.trim().isEmpty) {
        return SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_MCP_HUB_CONFIG',
          message: 'MCP stdio server "$name" requires a non-empty "command".',
          recoverable: false,
        );
      }
    } else {
      final rawUrl = spec.url?.trim() ?? '';
      if (rawUrl.isEmpty) {
        return SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_MCP_HUB_CONFIG',
          message: 'MCP HTTP server "$name" requires a non-empty "url".',
          recoverable: false,
        );
      }
      final uri = Uri.tryParse(rawUrl);
      if (uri == null ||
          !uri.hasScheme ||
          (uri.scheme.toLowerCase() != 'http' &&
              uri.scheme.toLowerCase() != 'https') ||
          !uri.hasAuthority ||
          uri.host.isEmpty) {
        return SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_MCP_HUB_CONFIG',
          message:
              'MCP HTTP server "$name" has invalid url "$rawUrl" (expected http:// or https://).',
          recoverable: false,
        );
      }
    }
    return null;
  }

  static SyscallResult<McpHubServerEntry> _parseServerEntry(
    Map<String, dynamic> map, {
    required McpServerSource source,
    required int index,
    SecretRedactor? redactor,
  }) {
    final rawName = map['name'];
    if (rawName is! String || rawName.trim().isEmpty) {
      return _invalidEntry('servers[$index] requires a non-empty string "name".');
    }
    final name = rawName.trim();

    final rawType = map['type'] ?? map['transportType'];
    final String normalizedType;
    if (rawType == null) {
      normalizedType = 'stdio';
    } else if (rawType is String) {
      normalizedType = rawType.trim().toLowerCase();
    } else {
      return _invalidEntry(
        'servers[$index] ("$name") has non-string transport "type".',
      );
    }
    if (normalizedType != 'stdio' && normalizedType != 'http') {
      return _invalidEntry(
        'servers[$index] ("$name") uses unsupported transport "$rawType".',
      );
    }

    int? idleTimeoutSeconds;
    if (map.containsKey('idleTimeoutSeconds') &&
        map['idleTimeoutSeconds'] != null) {
      final rawIdle = map['idleTimeoutSeconds'];
      if (rawIdle is! int || rawIdle <= 0) {
        return _invalidEntry(
          'servers[$index] ("$name") "idleTimeoutSeconds" must be a positive integer.',
        );
      }
      idleTimeoutSeconds = rawIdle;
    }

    var approvalPolicy = McpApprovalPolicy.ask;
    if (map.containsKey('approvalPolicy') && map['approvalPolicy'] != null) {
      final rawPolicy = map['approvalPolicy'];
      if (rawPolicy is! String) {
        return _invalidEntry(
          'servers[$index] ("$name") "approvalPolicy" must be a string ("ask" or "deny").',
        );
      }
      final parsedPolicy = McpApprovalPolicy.tryParse(rawPolicy);
      if (parsedPolicy == null) {
        return _invalidEntry(
          'servers[$index] ("$name") has unknown approvalPolicy "$rawPolicy" (expected "ask" or "deny").',
        );
      }
      approvalPolicy = parsedPolicy;
    }

    if (normalizedType == 'http') {
      final rawUrl = map['url'];
      if (rawUrl is! String || rawUrl.trim().isEmpty) {
        return _invalidEntry(
          'HTTP server "$name" requires a non-empty string "url".',
        );
      }
      final headers = <McpHttpHeader>[];
      if (map.containsKey('headers') && map['headers'] != null) {
        final rawHeaders = map['headers'];
        if (rawHeaders is! List<dynamic>) {
          return _invalidEntry('HTTP server "$name" "headers" must be an array.');
        }
        for (final h in rawHeaders) {
          if (h is! Map<dynamic, dynamic>) {
            return _invalidEntry(
              'HTTP server "$name" "headers" items must be objects.',
            );
          }
          final hName = h['name'];
          final hVal = h['value'];
          if (hName is! String || hName.trim().isEmpty || hVal is! String) {
            return _invalidEntry(
              'HTTP server "$name" "headers" items require non-empty "name" and string "value".',
            );
          }
          headers.add(McpHttpHeader(name: hName.trim(), value: hVal));
        }
      }

      var allowPrivateNetwork = false;
      if (map.containsKey('allowPrivateNetwork') &&
          map['allowPrivateNetwork'] != null) {
        final rawAllow = map['allowPrivateNetwork'];
        if (rawAllow is! bool) {
          return _invalidEntry(
            'HTTP server "$name" "allowPrivateNetwork" must be a boolean.',
          );
        }
        allowPrivateNetwork = rawAllow;
      }

      final spec = McpServerSpec.http(
        name: name,
        url: rawUrl.trim(),
        headers: headers,
        allowPrivateNetwork: allowPrivateNetwork,
        idleTimeoutSeconds: idleTimeoutSeconds,
      );
      final err = validateServerSpec(spec);
      if (err != null) {
        return SyscallResult<McpHubServerEntry>.failure(err);
      }
      if (redactor != null) {
        _registerSpecSecrets(spec, redactor);
      }
      return SyscallResult<McpHubServerEntry>.success(
        McpHubServerEntry(
          spec: spec,
          source: source,
          approvalPolicy: approvalPolicy,
        ),
      );
    }

    // stdio
    final rawCommand = map['command'];
    if (rawCommand is! String || rawCommand.trim().isEmpty) {
      return _invalidEntry(
        'stdio server "$name" requires a non-empty string "command".',
      );
    }
    final args = <String>[];
    if (map.containsKey('args') && map['args'] != null) {
      final rawArgs = map['args'];
      if (rawArgs is! List<dynamic>) {
        return _invalidEntry('stdio server "$name" "args" must be an array.');
      }
      for (final a in rawArgs) {
        if (a is! String) {
          return _invalidEntry(
            'stdio server "$name" "args" entries must be strings.',
          );
        }
        args.add(a);
      }
    }

    final env = <McpEnvVar>[];
    if (map.containsKey('env') && map['env'] != null) {
      final rawEnv = map['env'];
      if (rawEnv is! List<dynamic>) {
        return _invalidEntry('stdio server "$name" "env" must be an array.');
      }
      for (final e in rawEnv) {
        if (e is! Map<dynamic, dynamic>) {
          return _invalidEntry(
            'stdio server "$name" "env" items must be objects.',
          );
        }
        final eName = e['name'];
        final eVal = e['value'];
        if (eName is! String || eName.trim().isEmpty || eVal is! String) {
          return _invalidEntry(
            'stdio server "$name" "env" items require non-empty "name" and string "value".',
          );
        }
        env.add(McpEnvVar(name: eName.trim(), value: eVal));
      }
    }

    String? cwd;
    if (map.containsKey('cwd') && map['cwd'] != null) {
      final rawCwd = map['cwd'];
      if (rawCwd is! String) {
        return _invalidEntry('stdio server "$name" "cwd" must be a string.');
      }
      if (rawCwd.trim().isNotEmpty) {
        cwd = rawCwd.trim();
      }
    }

    final spec = McpServerSpec(
      name: name,
      command: rawCommand.trim(),
      args: args,
      env: env,
      cwd: cwd,
      idleTimeoutSeconds: idleTimeoutSeconds,
    );
    if (redactor != null) {
      spec.registerSecrets(redactor);
    }
    return SyscallResult<McpHubServerEntry>.success(
      McpHubServerEntry(
        spec: spec,
        source: source,
        approvalPolicy: approvalPolicy,
      ),
    );
  }

  static SyscallResult<McpHubAclConfig> _parseAclConfig(
    Map<String, dynamic> map,
  ) {
    var defaultPolicy = 'allow';
    if (map.containsKey('defaultPolicy') && map['defaultPolicy'] != null) {
      final raw = map['defaultPolicy'];
      if (raw is! String) {
        return _invalidAcl('acl.defaultPolicy must be "allow" or "deny".');
      }
      final normalized = raw.trim().toLowerCase();
      if (normalized != 'allow' && normalized != 'deny') {
        return _invalidAcl(
          'Unknown acl.defaultPolicy "$raw" (expected "allow" or "deny").',
        );
      }
      defaultPolicy = normalized;
    }

    final personas = <String, McpHubPersonaAclRule>{};
    if (map.containsKey('personas') && map['personas'] != null) {
      final rawPersonas = map['personas'];
      if (rawPersonas is! Map<dynamic, dynamic>) {
        return _invalidAcl('acl.personas must be a JSON object.');
      }
      for (final entry in rawPersonas.entries) {
        final personaId = entry.key.toString().trim();
        if (personaId.isEmpty) {
          return _invalidAcl('acl.personas keys must be non-empty strings.');
        }
        final rawRule = entry.value;
        if (rawRule is! Map<dynamic, dynamic>) {
          return _invalidAcl(
            'acl.personas["$personaId"] must be a JSON object.',
          );
        }
        final ruleMap = Map<String, dynamic>.from(rawRule);

        List<String>? allowServers;
        if (ruleMap.containsKey('allowServers') &&
            ruleMap['allowServers'] != null) {
          final parsed = _parseStringList(
            ruleMap['allowServers'],
            'acl.personas["$personaId"].allowServers',
          );
          if (!parsed.ok) {
            return SyscallResult<McpHubAclConfig>.failure(parsed.error!);
          }
          allowServers = parsed.value;
        }

        var denyServers = const <String>[];
        if (ruleMap.containsKey('denyServers') &&
            ruleMap['denyServers'] != null) {
          final parsed = _parseStringList(
            ruleMap['denyServers'],
            'acl.personas["$personaId"].denyServers',
          );
          if (!parsed.ok) {
            return SyscallResult<McpHubAclConfig>.failure(parsed.error!);
          }
          denyServers = parsed.value!;
        }

        Map<String, List<String>>? allowTools;
        if (ruleMap.containsKey('allowTools') && ruleMap['allowTools'] != null) {
          final rawTools = ruleMap['allowTools'];
          if (rawTools is! Map<dynamic, dynamic>) {
            return _invalidAcl(
              'acl.personas["$personaId"].allowTools must be a JSON object.',
            );
          }
          final toolsMap = <String, List<String>>{};
          for (final toolEntry in rawTools.entries) {
            final serverKey = toolEntry.key.toString().trim();
            if (serverKey.isEmpty) {
              return _invalidAcl(
                'acl.personas["$personaId"].allowTools keys must be non-empty.',
              );
            }
            final parsedTools = _parseStringList(
              toolEntry.value,
              'acl.personas["$personaId"].allowTools["$serverKey"]',
            );
            if (!parsedTools.ok) {
              return SyscallResult<McpHubAclConfig>.failure(parsedTools.error!);
            }
            toolsMap[serverKey] = parsedTools.value!;
          }
          allowTools = toolsMap;
        }

        McpApprovalPolicy? approvalPolicy;
        if (ruleMap.containsKey('approvalPolicy') &&
            ruleMap['approvalPolicy'] != null) {
          final rawPolicy = ruleMap['approvalPolicy'];
          if (rawPolicy is! String) {
            return _invalidAcl(
              'acl.personas["$personaId"].approvalPolicy must be "ask" or "deny".',
            );
          }
          final parsedPolicy = McpApprovalPolicy.tryParse(rawPolicy);
          if (parsedPolicy == null) {
            return _invalidAcl(
              'acl.personas["$personaId"].approvalPolicy "$rawPolicy" is invalid (expected "ask" or "deny").',
            );
          }
          approvalPolicy = parsedPolicy;
        }

        personas[personaId] = McpHubPersonaAclRule(
          allowServers: allowServers,
          denyServers: denyServers,
          allowTools: allowTools,
          approvalPolicy: approvalPolicy,
        );
      }
    }

    return SyscallResult<McpHubAclConfig>.success(
      McpHubAclConfig(
        defaultPolicy: defaultPolicy,
        personas: personas,
      ),
    );
  }

  static SyscallResult<List<String>> _parseStringList(
    Object? raw,
    String fieldPath,
  ) {
    if (raw is! List<dynamic>) {
      return SyscallResult<List<String>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_MCP_HUB_CONFIG',
          message: '$fieldPath must be a string array.',
          recoverable: false,
        ),
      );
    }
    final out = <String>[];
    for (final item in raw) {
      if (item is! String || item.trim().isEmpty) {
        return SyscallResult<List<String>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_MCP_HUB_CONFIG',
            message: '$fieldPath entries must be non-empty strings.',
            recoverable: false,
          ),
        );
      }
      out.add(item.trim());
    }
    return SyscallResult<List<String>>.success(out);
  }

  static SyscallResult<McpHubFileConfig> _invalidConfig(String message) =>
      SyscallResult<McpHubFileConfig>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_MCP_HUB_CONFIG',
          message: message,
          recoverable: false,
        ),
      );

  static SyscallResult<McpHubServerEntry> _invalidEntry(String message) =>
      SyscallResult<McpHubServerEntry>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_MCP_HUB_CONFIG',
          message: message,
          recoverable: false,
        ),
      );

  static SyscallResult<McpHubAclConfig> _invalidAcl(String message) =>
      SyscallResult<McpHubAclConfig>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_MCP_HUB_CONFIG',
          message: message,
          recoverable: false,
        ),
      );

  static void _registerSpecSecrets(McpServerSpec spec, SecretRedactor redactor) {
    spec.registerSecrets(redactor);
    for (final header in spec.headers) {
      final trimmed = header.value.trim();
      final spaceIdx = trimmed.indexOf(' ');
      if (spaceIdx > 0 && spaceIdx + 1 < trimmed.length) {
        final scheme = trimmed.substring(0, spaceIdx).toLowerCase();
        if (scheme == 'bearer' || scheme == 'token' || scheme == 'basic') {
          redactor.registerSecret(trimmed.substring(spaceIdx + 1).trim());
        }
      }
    }
  }
}
