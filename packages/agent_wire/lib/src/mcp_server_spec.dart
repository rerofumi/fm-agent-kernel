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

/// Immutable configuration specification for an external MCP server connection
/// shared by kernel, drivers, ACP wire, and workbench layers ([D-318], [D-321], [D-1317]).
class McpServerSpec {
  McpServerSpec({
    required this.name,
    this.transportType = 'stdio',
    required this.command,
    List<String> args = const <String>[],
    List<McpEnvVar> env = const <McpEnvVar>[],
    this.cwd,
  }) : args = List<String>.unmodifiable(args),
       env = List<McpEnvVar>.unmodifiable(env);

  factory McpServerSpec.fromJson(Map<String, dynamic> json) {
    final rawArgs = json['args'];
    final rawEnv = json['env'];
    return McpServerSpec(
      name: json['name'] as String,
      transportType:
          (json['transportType'] as String?) ??
          (json['type'] as String?) ??
          'stdio',
      command: json['command'] as String,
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
    );
  }

  final String name;
  final String transportType;
  final String command;
  final List<String> args;
  final List<McpEnvVar> env;
  final String? cwd;

  /// Serializes into ACP v1 `session/new` `mcpServers` wire format (`'type': 'stdio'`).
  Map<String, dynamic> toWireJson() {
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

  /// Serializes for auditing/diagnostics, masking [env] values by default.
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
    };
  }
}

/// Compatibility alias for wire consumers ([D-1317]).
typedef WireMcpEnvVar = McpEnvVar;

/// Compatibility alias for wire consumers ([D-1317]).
typedef WireMcpServerSpec = McpServerSpec;
