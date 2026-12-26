import 'secret_redactor.dart';

/// Environment variable entry for an MCP server process (ACP v1 `EnvVariable[]` compatible) ([D-318], [D-1317]).
class McpEnvVar {
  const McpEnvVar({
    required this.name,
    required this.value,
  });

  factory McpEnvVar.fromJson(Map<String, dynamic> json) {
    return McpEnvVar(
      name: json['name'] as String,
      value: (json['value'] as String?) ?? '',
    );
  }

  final String name;
  final String value;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'name': name,
      'value': value,
    };
  }
}

/// HTTP header entry for a Streamable HTTP MCP server (ACP v1 `HttpHeader[]` compatible) ([D-2801]).
class McpHttpHeader {
  const McpHttpHeader({
    required this.name,
    required this.value,
  });

  factory McpHttpHeader.fromJson(Map<String, dynamic> json) {
    return McpHttpHeader(
      name: json['name'] as String,
      value: (json['value'] as String?) ?? '',
    );
  }

  final String name;
  final String value;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'name': name,
      'value': value,
    };
  }
}

/// Immutable configuration specification for an external MCP server connection
/// shared by kernel, drivers, ACP wire, and workbench layers ([D-318], [D-321], [D-1317], [D-2801]).
class McpServerSpec {
  McpServerSpec({
    required this.name,
    this.transportType = 'stdio',
    this.command = '',
    List<String> args = const <String>[],
    List<McpEnvVar> env = const <McpEnvVar>[],
    this.cwd,
    this.url,
    List<McpHttpHeader> headers = const <McpHttpHeader>[],
    this.allowPrivateNetwork = false,
    this.idleTimeoutSeconds,
  }) : args = List<String>.unmodifiable(args),
       env = List<McpEnvVar>.unmodifiable(env),
       headers = List<McpHttpHeader>.unmodifiable(headers);

  /// Creates a Streamable HTTP MCP server specification ([D-2801]).
  factory McpServerSpec.http({
    required String name,
    required String url,
    List<McpHttpHeader> headers = const <McpHttpHeader>[],
    bool allowPrivateNetwork = false,
    int? idleTimeoutSeconds,
  }) {
    return McpServerSpec(
      name: name,
      transportType: 'http',
      command: '',
      url: url,
      headers: headers,
      allowPrivateNetwork: allowPrivateNetwork,
      idleTimeoutSeconds: idleTimeoutSeconds,
    );
  }

  factory McpServerSpec.fromJson(Map<String, dynamic> json) {
    final rawArgs = json['args'];
    final rawEnv = json['env'];
    final rawHeaders = json['headers'];
    final rawIdle = json['idleTimeoutSeconds'];
    return McpServerSpec(
      name: json['name'] as String,
      transportType:
          (json['transportType'] as String?) ??
          (json['type'] as String?) ??
          'stdio',
      command: (json['command'] as String?) ?? '',
      args: rawArgs is List
          ? rawArgs.map((e) => e.toString()).toList(growable: false)
          : const <String>[],
      env: rawEnv is List
          ? rawEnv
                .whereType<Map<dynamic, dynamic>>()
                .map((m) => McpEnvVar.fromJson(Map<String, dynamic>.from(m)))
                .toList(growable: false)
          : const <McpEnvVar>[],
      cwd: json['cwd'] as String?,
      url: json['url'] as String?,
      headers: rawHeaders is List
          ? rawHeaders
                .whereType<Map<dynamic, dynamic>>()
                .map(
                  (m) => McpHttpHeader.fromJson(Map<String, dynamic>.from(m)),
                )
                .toList(growable: false)
          : const <McpHttpHeader>[],
      allowPrivateNetwork: (json['allowPrivateNetwork'] as bool?) ?? false,
      idleTimeoutSeconds: rawIdle is num ? rawIdle.toInt() : null,
    );
  }

  final String name;
  final String transportType;
  final String command;
  final List<String> args;
  final List<McpEnvVar> env;
  final String? cwd;
  final String? url;
  final List<McpHttpHeader> headers;
  final bool allowPrivateNetwork;
  final int? idleTimeoutSeconds;

  bool get isHttp => transportType.trim().toLowerCase() == 'http';
  bool get isStdio => transportType.trim().toLowerCase() == 'stdio';

  /// Registers all [env] and [headers] secret values with [redactor] ([D-2801]).
  void registerSecrets(SecretRedactor redactor) {
    for (final envVar in env) {
      redactor.registerSecret(envVar.value);
    }
    for (final header in headers) {
      redactor.registerSecret(header.value);
    }
  }

  /// Serializes into ACP v1 `session/new` `mcpServers` wire format (`'type': 'stdio'|'http'`).
  Map<String, dynamic> toWireJson() {
    if (isHttp) {
      return <String, dynamic>{
        'type': 'http',
        'name': name,
        'url': url ?? '',
        if (headers.isNotEmpty)
          'headers': headers.map((h) => h.toJson()).toList(growable: false),
      };
    }
    return <String, dynamic>{
      'type': transportType,
      'name': name,
      'command': command,
      'args': args,
      if (env.isNotEmpty)
        'env': env.map((e) => e.toJson()).toList(growable: false),
      if (cwd != null) 'cwd': cwd,
    };
  }

  /// Serializes for auditing/diagnostics, masking [env] and [headers] values by default.
  Map<String, dynamic> toJson({bool redactEnvValues = true}) {
    return <String, dynamic>{
      'name': name,
      'transportType': transportType,
      'command': command,
      'args': args,
      'env': env
          .map(
            (e) => redactEnvValues
                ? <String, dynamic>{
                    'name': e.name,
                    'value': SecretRedactor.redactedToken,
                  }
                : e.toJson(),
          )
          .toList(growable: false),
      if (cwd != null) 'cwd': cwd,
      if (url != null) 'url': url,
      if (headers.isNotEmpty || isHttp)
        'headers': headers
            .map(
              (h) => redactEnvValues
                  ? <String, dynamic>{
                      'name': h.name,
                      'value': SecretRedactor.redactedToken,
                    }
                  : h.toJson(),
            )
            .toList(growable: false),
      if (allowPrivateNetwork) 'allowPrivateNetwork': allowPrivateNetwork,
      if (idleTimeoutSeconds != null) 'idleTimeoutSeconds': idleTimeoutSeconds,
    };
  }
}

/// Compatibility alias for wire consumers ([D-1317]).
typedef WireMcpEnvVar = McpEnvVar;

/// Compatibility alias for wire consumers ([D-2801]).
typedef WireMcpHttpHeader = McpHttpHeader;

/// Compatibility alias for wire consumers ([D-1317]).
typedef WireMcpServerSpec = McpServerSpec;
