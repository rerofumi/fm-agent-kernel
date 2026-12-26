import 'dart:convert';

import 'mcp_server_spec.dart';
import 'secret_redactor.dart';

/// Splits a command line string into arguments, respecting single and double quotes
/// while preserving Windows backslash paths ([D-321] §2.1, [D-322] §3.1, [D-1317]).
List<String> splitWireCommandArgs(String commandLine) {
  final trimmed = commandLine.trim();
  if (trimmed.isEmpty) {
    return const <String>[];
  }

  final args = <String>[];
  final current = StringBuffer();
  var inSingleQuote = false;
  var inDoubleQuote = false;
  var hasToken = false;

  for (var i = 0; i < trimmed.length; i++) {
    final ch = trimmed[i];

    if (inSingleQuote) {
      if (ch == "'") {
        inSingleQuote = false;
      } else {
        current.write(ch);
      }
      hasToken = true;
      continue;
    }

    if (inDoubleQuote) {
      if (ch == '\\' && i + 1 < trimmed.length) {
        final next = trimmed[i + 1];
        if (next == '"') {
          current.write(next);
          i++;
          hasToken = true;
          continue;
        }
      }
      if (ch == '"') {
        inDoubleQuote = false;
      } else {
        current.write(ch);
      }
      hasToken = true;
      continue;
    }

    if (ch == "'") {
      inSingleQuote = true;
      hasToken = true;
      continue;
    }
    if (ch == '"') {
      inDoubleQuote = true;
      hasToken = true;
      continue;
    }
    if (ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n') {
      if (hasToken) {
        args.add(current.toString());
        current.clear();
        hasToken = false;
      }
      continue;
    }

    current.write(ch);
    hasToken = true;
  }

  if (inSingleQuote || inDoubleQuote) {
    throw const FormatException('Unclosed quote in command line.');
  }
  if (hasToken) {
    args.add(current.toString());
  }
  return args;
}

/// Parses `--mcp-server <spec>` in either JSON object notation or `name=command [args...]`
/// notation into an [McpServerSpec], registering any env secrets in [redactor] ([D-321], [D-1317]).
McpServerSpec parseWireMcpServerSpec(
  String raw, {
  SecretRedactor? redactor,
}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    throw const FormatException('Empty --mcp-server specification.');
  }

  if (trimmed.startsWith('{')) {
    final Object? decoded;
    try {
      decoded = jsonDecode(trimmed);
    } on FormatException catch (e) {
      throw FormatException('Invalid JSON in --mcp-server: ${e.message}');
    }
    if (decoded is! Map) {
      throw const FormatException('--mcp-server JSON must be an object.');
    }
    final map = Map<String, dynamic>.from(decoded);
    final rawType = map['type'];
    final String normalizedType;
    if (rawType == null) {
      normalizedType = 'stdio';
    } else if (rawType is String) {
      normalizedType = rawType.trim().toLowerCase();
    } else {
      throw FormatException('Unsupported MCP transport type "$rawType".');
    }
    if (normalizedType != 'stdio' && normalizedType != 'http') {
      throw FormatException('Unsupported MCP transport type "$rawType".');
    }

    int? idleTimeoutSeconds;
    final rawIdle = map['idleTimeoutSeconds'];
    if (rawIdle != null) {
      if (rawIdle is! int || rawIdle <= 0) {
        throw const FormatException(
          '--mcp-server "idleTimeoutSeconds" must be a positive integer.',
        );
      }
      idleTimeoutSeconds = rawIdle;
    }

    if (normalizedType == 'http') {
      final name = (map['name'] as String?)?.trim() ?? '';
      final rawUrl = map['url'];
      final url = rawUrl is String ? rawUrl.trim() : '';
      if (name.isEmpty || url.isEmpty) {
        throw const FormatException(
          '--mcp-server HTTP JSON requires non-empty "name" and "url".',
        );
      }
      final headers = <McpHttpHeader>[];
      final rawHeaders = map['headers'];
      if (rawHeaders != null) {
        if (rawHeaders is! List) {
          throw const FormatException(
            '--mcp-server "headers" must be a list.',
          );
        }
        for (final entry in rawHeaders) {
          if (entry is! Map) {
            throw const FormatException(
              '--mcp-server "headers" items must be objects.',
            );
          }
          final hName = (entry['name'] as String?)?.trim() ?? '';
          final hVal = entry['value'];
          if (hName.isEmpty || hVal is! String) {
            throw const FormatException(
              '--mcp-server "headers" items require "name" and string "value".',
            );
          }
          headers.add(McpHttpHeader(name: hName, value: hVal));
        }
      }
      final rawAllowPrivate = map['allowPrivateNetwork'];
      if (rawAllowPrivate != null && rawAllowPrivate is! bool) {
        throw const FormatException(
          '--mcp-server "allowPrivateNetwork" must be a boolean.',
        );
      }
      final spec = McpServerSpec.http(
        name: name,
        url: url,
        headers: headers,
        allowPrivateNetwork: (rawAllowPrivate as bool?) ?? false,
        idleTimeoutSeconds: idleTimeoutSeconds,
      );
      if (redactor != null) {
        spec.registerSecrets(redactor);
      }
      return spec;
    }

    final name = (map['name'] as String?)?.trim() ?? '';
    final command = (map['command'] as String?)?.trim() ?? '';
    if (name.isEmpty || command.isEmpty) {
      throw const FormatException(
        '--mcp-server JSON requires non-empty "name" and "command".',
      );
    }
    final args = <String>[];
    final rawArgs = map['args'];
    if (rawArgs != null) {
      if (rawArgs is! List) {
        throw const FormatException('--mcp-server "args" must be a string list.');
      }
      for (final item in rawArgs) {
        if (item is! String) {
          throw const FormatException(
            '--mcp-server "args" entries must be strings.',
          );
        }
        args.add(item);
      }
    }
    final env = <McpEnvVar>[];
    final rawEnv = map['env'];
    if (rawEnv != null) {
      if (rawEnv is! List) {
        throw const FormatException('--mcp-server "env" must be a list.');
      }
      for (final entry in rawEnv) {
        if (entry is! Map) {
          throw const FormatException(
            '--mcp-server "env" items must be objects.',
          );
        }
        final eName = (entry['name'] as String?)?.trim() ?? '';
        final eVal = entry['value'];
        if (eName.isEmpty || eVal is! String) {
          throw const FormatException(
            '--mcp-server "env" items require "name" and string "value".',
          );
        }
        env.add(McpEnvVar(name: eName, value: eVal));
      }
    }
    final rawCwd = map['cwd'];
    final cwd = rawCwd is String && rawCwd.trim().isNotEmpty
        ? rawCwd.trim()
        : null;
    final spec = McpServerSpec(
      name: name,
      command: command,
      args: args,
      env: env,
      cwd: cwd,
      idleTimeoutSeconds: idleTimeoutSeconds,
    );
    if (redactor != null) {
      spec.registerSecrets(redactor);
    }
    return spec;
  }

  final eqIdx = trimmed.indexOf('=');
  if (eqIdx <= 0 || eqIdx == trimmed.length - 1) {
    throw const FormatException(
      'Invalid --mcp-server syntax. Expected JSON or "name=command [args...]".',
    );
  }
  final name = trimmed.substring(0, eqIdx).trim();
  final cmdLine = trimmed.substring(eqIdx + 1).trim();
  if (name.isEmpty || cmdLine.isEmpty) {
    throw const FormatException(
      'Invalid --mcp-server syntax. Name and command must be non-empty.',
    );
  }
  final tokens = splitWireCommandArgs(cmdLine);
  if (tokens.isEmpty) {
    throw const FormatException(
      'Invalid --mcp-server syntax. Missing command.',
    );
  }
  return McpServerSpec(
    name: name,
    command: tokens.first,
    args: tokens.sublist(1),
  );
}
