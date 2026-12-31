import 'dart:async';
import 'dart:io';

import 'package:agent_wire/agent_wire.dart';
import 'package:args/args.dart';

import 'kanban_acp_bridge.dart';
import 'kanban_server.dart';

/// Launch specification for the child `agent_os_daemon` process ([D-322], [D-915], [D-1211]).
typedef KanbanDaemonLaunchSpec = SharedDaemonLaunchSpec;

/// CLI entrypoint runner for `acp_kanban_app` ([D-322], [D-915], [D-1318]).
/// Strictly imports ONLY Dart standard libraries, `package:args`, `package:path`,
/// `package:agent_wire`, and `packages/agent_workbench/lib/src/*` (ZERO engine package imports).
class KanbanCliRunner {
  KanbanCliRunner({
    StringSink? out,
    StringSink? err,
    Stream<List<int>>? stdinStream,
    KanbanDaemonLaunchSpec? Function(KanbanDaemonLaunchSpec resolved)?
        daemonLaunchOverride,
  })  : _out = out ?? stdout,
        _err = err ?? stderr,
        _stdinStream = stdinStream,
        _daemonLaunchOverride = daemonLaunchOverride;

  final StringSink _out;
  final StringSink _err;
  final Stream<List<int>>? _stdinStream;
  final KanbanDaemonLaunchSpec? Function(KanbanDaemonLaunchSpec resolved)?
      _daemonLaunchOverride;

  static const Set<String> _allowedProfiles = <String>{
    'full',
    'coding',
    'core',
  };

  static const Set<String> _allowedServiceIds = <String>{
    'kanban',
    'shared_board',
    'observer',
    'growth',
    'conference',
    'mcp_hub',
    'decision',
    'tool_assist',
    'auto_approval',
    'verification',
  };

  static const Set<String> _allowedPermissionPolicies = <String>{
    'interactive',
    'decision',
    'allow_once',
    'allow_always',
    'reject_once',
  };

  /// Resolves the daemon executable following [D-915] §1.2 (`TA-P4-01`) and [D-1211]:
  /// 1. Explicit `--daemon` path (fails closed if missing).
  /// 2. Dart VM (`dart` / `dart.exe`): `devScript` -> `buildExe` -> `siblingExe`.
  /// 3. Standalone AOT `.exe`: `siblingExe` -> `buildExe`.
  static KanbanDaemonLaunchSpec? resolveDaemonLaunch({
    String? explicitDaemonPath,
    String? botHome,
    String? defaultModel,
    String? model,
    String? reasoningEffort,
    String? ollamaUrl,
    List<String> providerUrls = const <String>[],
    int? maxSteps,
    int? kanbanMaxSteps,
    int? maxSyscalls,
    List<String> skillsDirs = const <String>[],
    int? maxContextTokens,
    List<String> mcpServerArgs = const <String>[],
    List<String> profileArgs = const <String>[],
    String? resolvedExecutableOverride,
    String? currentDirectoryOverride,
    Uri? scriptUriOverride,
  }) =>
      SharedDaemonLauncher.resolve(
        explicitDaemonPath: explicitDaemonPath,
        botHome: botHome,
        defaultModel: defaultModel,
        model: model,
        reasoningEffort: reasoningEffort,
        ollamaUrl: ollamaUrl,
        providerUrls: providerUrls,
        maxSteps: maxSteps,
        extraDaemonArgs: <String>[
          if (kanbanMaxSteps != null)
            ...<String>['--kanban-max-steps', '$kanbanMaxSteps'],
          ...profileArgs,
        ],
        maxSyscalls: maxSyscalls,
        skillsDirs: skillsDirs,
        maxContextTokens: maxContextTokens,
        mcpServerArgs: mcpServerArgs,
        resolvedExecutableOverride: resolvedExecutableOverride,
        currentDirectoryOverride: currentDirectoryOverride,
        scriptUriOverride: scriptUriOverride,
      );

  /// Validates and extracts profile-related CLI arguments from [rawArgs] in
  /// their original left-to-right order (stopping at `--`) without depending
  /// on engine packages (`E3-4`, `[D-2601]`).
  ///
  /// Throws [FormatException] on unknown `--profile`, unknown or empty service
  /// IDs, or missing option values (callers should exit with code `64`).
  static List<String> extractAndValidateProfileArgs(List<String> rawArgs) {
    final allowedProfilesList = _allowedProfiles.join(', ');
    final allowedServicesList =
        (_allowedServiceIds.toList()..sort()).join(', ');
    final result = <String>[];

    for (var i = 0; i < rawArgs.length; i++) {
      final arg = rawArgs[i];
      if (arg == '--') {
        break;
      }

      if (arg == '--profile') {
        if (i + 1 >= rawArgs.length) {
          throw const FormatException('Missing value for --profile.');
        }
        final rawVal = rawArgs[++i];
        final trimmed = rawVal.trim();
        if (trimmed.isEmpty || !_allowedProfiles.contains(trimmed)) {
          throw FormatException(
            'Unknown --profile "$rawVal". Expected one of: $allowedProfilesList.',
          );
        }
        result
          ..add('--profile')
          ..add(rawVal);
        continue;
      }
      if (arg.startsWith('--profile=')) {
        final rawVal = arg.substring('--profile='.length);
        final trimmed = rawVal.trim();
        if (trimmed.isEmpty || !_allowedProfiles.contains(trimmed)) {
          throw FormatException(
            'Unknown --profile "$rawVal". Expected one of: $allowedProfilesList.',
          );
        }
        result.add(arg);
        continue;
      }

      if (arg == '--enable-service' || arg == '--disable-service') {
        if (i + 1 >= rawArgs.length) {
          throw FormatException('Missing value for $arg.');
        }
        final rawVal = rawArgs[++i];
        final trimmed = rawVal.trim();
        if (trimmed.isEmpty || !_allowedServiceIds.contains(trimmed)) {
          throw FormatException(
            'Unknown $arg "$rawVal". Expected one of: $allowedServicesList.',
          );
        }
        result
          ..add(arg)
          ..add(rawVal);
        continue;
      }
      if (arg.startsWith('--enable-service=')) {
        final rawVal = arg.substring('--enable-service='.length);
        final trimmed = rawVal.trim();
        if (trimmed.isEmpty || !_allowedServiceIds.contains(trimmed)) {
          throw FormatException(
            'Unknown --enable-service "$rawVal". Expected one of: $allowedServicesList.',
          );
        }
        result.add(arg);
        continue;
      }
      if (arg.startsWith('--disable-service=')) {
        final rawVal = arg.substring('--disable-service='.length);
        final trimmed = rawVal.trim();
        if (trimmed.isEmpty || !_allowedServiceIds.contains(trimmed)) {
          throw FormatException(
            'Unknown --disable-service "$rawVal". Expected one of: $allowedServicesList.',
          );
        }
        result.add(arg);
        continue;
      }

      if (arg == '--no-kanban') {
        result.add(arg);
      }
    }

    return result;
  }

  /// Builds the CLI [ArgParser] for `acp_kanban_app`.
  static ArgParser buildArgParser() {
    return ArgParser()
      ..addOption(
        'bot-home',
        help:
            'Bot home Jujutsu (.jj) repository path (enables Bot Workbench mode B/C).',
      )
      ..addOption(
        'default-model',
        help:
            'Fallback default model in <provider>/<model> format for multi-persona mode.',
      )
      ..addOption(
        'cwd',
        abbr: 'c',
        help:
            'Target Jujutsu (.jj) repository path (defaults to --bot-home or current directory).',
      )
      ..addOption(
        'daemon',
        help:
            'Path to agent_os_daemon executable (auto-discovers dev script / sibling .exe when omitted).',
      )
      ..addOption(
        'port',
        defaultsTo: '8765',
        help: 'Loopback HTTP port (0 assigns an ephemeral free port).',
      )
      ..addFlag(
        'no-open-browser',
        negatable: false,
        help: 'Suppress automatic browser launch on startup.',
      )
      ..addOption(
        'model',
        abbr: 'm',
        help: 'Initial model in <provider>/<model> format.',
      )
      ..addOption(
        'reasoning-effort',
        help:
            'Explicit startup reasoning effort (default|off|minimal|low|medium|high|xhigh|max).',
      )
      ..addOption(
        'ollama-url',
        help: 'Override Local Ollama base URL passed to the daemon.',
      )
      ..addMultiOption(
        'provider-url',
        splitCommas: false,
        help:
            'Override provider base URL in <providerId>=<baseUrl> format (repeatable; passed to the daemon).',
      )
      ..addOption(
        'max-steps',
        defaultsTo: '64',
        help: 'Maximum ReAct steps per turn.',
      )
      ..addOption(
        'kanban-max-steps',
        help:
            'Maximum ReAct steps per turn for Kanban card execution & review (1..1000; defaults to max(200, maxSteps)).',
      )
      ..addOption(
        'max-syscalls',
        help:
            'Maximum total syscalls per LeadAgent turn (positive integer; defaults to max(256, maxSteps * 8)).',
      )
      ..addMultiOption(
        'skills-dir',
        splitCommas: false,
        help:
            'External directory containing <skill>/SKILL.md packages (repeatable).',
      )
      ..addMultiOption(
        'mcp-server',
        splitCommas: false,
        help: 'stdio MCP server spec (JSON object or "name=command [args...]").',
      )
      ..addOption(
        'max-context-tokens',
        help: 'Effective context window cap in tokens.',
      )
      ..addOption(
        'permission-policy',
        defaultsTo: 'interactive',
        help:
            'Approval policy: interactive | decision | allow_once | allow_always | reject_once.',
      )
      ..addOption(
        'profile',
        defaultsTo: 'full',
        help:
            'Built-in Ring 1 service profile: full (all 10) | coding (8: kanban+shared_board+observer+mcp_hub+decision+tool_assist+auto_approval+verification, no growth/conference) | core (none).',
      )
      ..addMultiOption(
        'enable-service',
        splitCommas: false,
        help:
            'Enable a built-in Ring 1 service ID (kanban, shared_board, observer, growth, conference, mcp_hub, decision, tool_assist, auto_approval, verification); repeatable, last-write-wins.',
      )
      ..addMultiOption(
        'disable-service',
        splitCommas: false,
        help:
            'Disable a built-in Ring 1 service ID (kanban, shared_board, observer, growth, conference, mcp_hub, decision, tool_assist, auto_approval, verification); repeatable, last-write-wins.',
      )
      ..addFlag(
        'no-kanban',
        negatable: false,
        help: 'Compatibility alias for --disable-service kanban.',
      )
      ..addFlag(
        'help',
        abbr: 'h',
        negatable: false,
        help: 'Show usage information.',
      );
  }

  /// Returns `true` when [directoryPath] is an existing `.jj` repository that
  /// contains a Bot Home marker (`SOUL.md` or `profile.yaml`) at its root.
  ///
  /// `AGENTS.md` alone is intentionally excluded because ordinary development
  /// repositories commonly include `AGENTS.md`.
  static bool isBotHomeDirectory(String directoryPath) =>
      WorkspaceModeResolver.isBotHomeDirectory(directoryPath);

  /// Resolves and validates `--bot-home` and `--cwd` according to [D-915] §1.1.
  ///
  /// When `--bot-home` is omitted, automatically detects a Bot Home if the
  /// current directory (or `--cwd` target) satisfies [isBotHomeDirectory].
  /// Throws [FormatException] when validation fails (callers map this to exit code 64).
  static ({String? botHome, String cwd}) resolveWorkspacePaths({
    String? rawBotHome,
    String? rawCwd,
    String? currentDirectory,
  }) =>
      WorkspaceModeResolver.resolveWorkspacePaths(
        rawBotHome: rawBotHome,
        rawCwd: rawCwd,
        currentDirectory: currentDirectory,
      );

  /// Runs `acp_kanban_app` with [args] and returns the process exit code.
  Future<int> run(List<String> args) async {
    final parser = buildArgParser();
    final ArgResults parsed;
    try {
      parsed = parser.parse(args);
    } on FormatException catch (e) {
      _err.writeln('Argument error: ${e.message}');
      _err.writeln(parser.usage);
      return 64;
    }

    if (parsed.flag('help')) {
      _out.writeln(
        'FM Agent OS (束石 / Tsuka-Ishi) — Bot & Kanban Local Workbench (acp_kanban_app)',
      );
      _out.writeln(parser.usage);
      return 0;
    }

    final List<String> profileArgs;
    try {
      profileArgs = extractAndValidateProfileArgs(args);
    } on FormatException catch (e) {
      _err.writeln('Argument error: ${e.message}');
      return 64;
    }

    final rawBotHomeOpt = parsed.option('bot-home');
    final ({String? botHome, String cwd}) paths;
    try {
      paths = resolveWorkspacePaths(
        rawBotHome: rawBotHomeOpt,
        rawCwd: parsed.option('cwd'),
      );
    } on FormatException catch (e) {
      _err.writeln(e.message);
      return 64;
    }
    if ((rawBotHomeOpt == null || rawBotHomeOpt.trim().isEmpty) &&
        paths.botHome != null) {
      _out.writeln('[acp_kanban_app] Auto-detected Bot Home: ${paths.botHome}');
    }

    final port = int.tryParse(parsed.option('port') ?? '8765');
    if (port == null || port < 0 || port > 65535) {
      _err.writeln('Invalid --port: ${parsed.option('port')}');
      return 64;
    }

    final maxSteps = int.tryParse(parsed.option('max-steps') ?? '64');
    if (maxSteps == null || maxSteps < 1) {
      _err.writeln('Invalid --max-steps: ${parsed.option('max-steps')}');
      return 64;
    }

    int? kanbanMaxSteps;
    final rawKanbanMaxSteps = parsed.option('kanban-max-steps');
    if (rawKanbanMaxSteps != null && rawKanbanMaxSteps.trim().isNotEmpty) {
      kanbanMaxSteps = int.tryParse(rawKanbanMaxSteps.trim());
      if (kanbanMaxSteps == null ||
          kanbanMaxSteps < 1 ||
          kanbanMaxSteps > 1000) {
        _err.writeln('Invalid --kanban-max-steps: $rawKanbanMaxSteps');
        return 64;
      }
    }

    int? maxSyscalls;
    final rawMaxSyscalls = parsed.option('max-syscalls');
    if (rawMaxSyscalls != null && rawMaxSyscalls.trim().isNotEmpty) {
      maxSyscalls = int.tryParse(rawMaxSyscalls.trim());
      if (maxSyscalls == null || maxSyscalls < 1) {
        _err.writeln('Invalid --max-syscalls: $rawMaxSyscalls');
        return 64;
      }
    }

    int? maxContextTokens;
    final rawMaxCtx = parsed.option('max-context-tokens');
    if (rawMaxCtx != null && rawMaxCtx.trim().isNotEmpty) {
      maxContextTokens = int.tryParse(rawMaxCtx.trim());
      if (maxContextTokens == null || maxContextTokens <= 0) {
        _err.writeln('Invalid --max-context-tokens: $rawMaxCtx');
        return 64;
      }
    }

    final redactor = WireSecretRedactor()
      ..registerFromEnvironment(Platform.environment);

    final mcpServers = <WireMcpServerSpec>[];
    for (final rawMcp in parsed.multiOption('mcp-server')) {
      try {
        mcpServers.add(parseWireMcpServerSpec(rawMcp, redactor: redactor));
      } on FormatException catch (e) {
        _err.writeln('Invalid --mcp-server: ${e.message}');
        return 64;
      }
    }

    final startupModel = parsed.option('model');
    String? reasoningEffort;
    final rawReasoningEffort = parsed.option('reasoning-effort');
    if (rawReasoningEffort != null && rawReasoningEffort.trim().isNotEmpty) {
      try {
        reasoningEffort = requireValidWireReasoningEffort(rawReasoningEffort);
      } on FormatException catch (e) {
        _err.writeln('Invalid --reasoning-effort: ${e.message}');
        return 64;
      }
    }
    final defaultModel = parsed.option('default-model');
    final ollamaUrl = parsed.option('ollama-url');
    final rawProviderUrls = parsed.multiOption('provider-url');
    try {
      ProviderUrlArgParser.parseAll(rawProviderUrls);
    } on FormatException catch (e) {
      _err.writeln('Argument error: ${e.message}');
      return 64;
    }
    final providerUrls = rawProviderUrls
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    final skillsDirs = parsed
        .multiOption('skills-dir')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    final mcpServerArgs = parsed
        .multiOption('mcp-server')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);

    final rawPermissionPolicy = parsed.option('permission-policy') ?? 'interactive';
    final permissionPolicy = rawPermissionPolicy.trim().toLowerCase();
    if (!_allowedPermissionPolicies.contains(permissionPolicy)) {
      _err.writeln(
        'Argument error: Invalid --permission-policy "$rawPermissionPolicy". Expected one of: interactive, decision, allow_once, allow_always, reject_once.',
      );
      return 64;
    }

    final resolvedLaunchSpec = resolveDaemonLaunch(
      explicitDaemonPath: parsed.option('daemon'),
      botHome: paths.botHome,
      defaultModel: defaultModel,
      model: startupModel,
      reasoningEffort: reasoningEffort,
      ollamaUrl: ollamaUrl,
      providerUrls: providerUrls,
      maxSteps: maxSteps,
      kanbanMaxSteps: kanbanMaxSteps,
      maxSyscalls: maxSyscalls,
      skillsDirs: skillsDirs,
      maxContextTokens: maxContextTokens,
      mcpServerArgs: mcpServerArgs,
      profileArgs: profileArgs,
    );
    final launchSpec = resolvedLaunchSpec == null
        ? null
        : (_daemonLaunchOverride?.call(resolvedLaunchSpec) ??
            resolvedLaunchSpec);
    if (launchSpec == null) {
      _err.writeln(
        'Could not locate agent_os_daemon executable. Pass --daemon <path>.',
      );
      return 64;
    }

    final childEnv = <String, String>{};
    if (ollamaUrl != null && ollamaUrl.trim().isNotEmpty) {
      childEnv['OLLAMA_HOST'] = ollamaUrl.trim();
    }

    KanbanAcpBridge? bridge;
    try {
      bridge = await KanbanAcpBridge.spawn(
        executable: launchSpec.executable,
        arguments: launchSpec.arguments,
        cwd: paths.cwd,
        botHome: paths.botHome,
        defaultModel: defaultModel,
        environment: childEnv.isEmpty ? null : childEnv,
        redactor: redactor,
        permissionPolicy:
            permissionPolicy == 'decision' ? 'interactive' : permissionPolicy,
        mcpServers: mcpServers,
        maxContextTokens: maxContextTokens,
        onDaemonStderr: (line) => _err.writeln('[daemon] $line'),
      );
      await bridge.connect();
      if (permissionPolicy == 'decision') {
        try {
          await bridge.setPermissionPolicy(policy: 'decision');
        } on WireJsonRpcException catch (e) {
          _err.writeln(
            '[acp_kanban_app] Warning: --permission-policy decision unavailable (${redactor.redactString(e.message)}); falling back to interactive.',
          );
        }
      }
    } catch (e) {
      await bridge?.dispose();
      _err.writeln(
        'Failed to start/connect agent_os_daemon: ${redactor.redactString(e.toString())}',
      );
      return 1;
    }

    final server = await KanbanServer.start(
      bridge: bridge,
      port: port,
      out: _out,
      err: _err,
      stdinEofStream: _stdinStream,
      watchStdinEof: true,
      watchProcessSignals: true,
    );

    if (!parsed.flag('no-open-browser')) {
      unawaited(_openBrowser(server.url));
    }

    await server.done;
    return 0;
  }

  Future<void> _openBrowser(String url) async {
    try {
      if (Platform.isWindows) {
        await Process.start(
          'cmd',
          <String>['/c', 'start', '', url],
          runInShell: false,
        );
      } else if (Platform.isMacOS) {
        await Process.start('open', <String>[url], runInShell: false);
      } else {
        await Process.start('xdg-open', <String>[url], runInShell: false);
      }
    } catch (_) {
      // Best-effort browser launch.
    }
  }
}
