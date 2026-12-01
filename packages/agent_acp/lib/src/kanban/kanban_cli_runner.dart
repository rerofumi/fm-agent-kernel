import 'dart:async';
import 'dart:io';

import 'package:args/args.dart';
import 'package:path/path.dart' as p;

import '../wire/wire_command_splitter.dart';
import '../wire/wire_reasoning_effort.dart';
import '../wire/wire_redactor.dart';
import 'kanban_acp_bridge.dart';
import 'kanban_server.dart';

/// Launch specification for the child `agent_os_daemon` process ([D-322], [D-915]).
class KanbanDaemonLaunchSpec {
  const KanbanDaemonLaunchSpec({
    required this.executable,
    required this.arguments,
  });

  final String executable;
  final List<String> arguments;
}

/// CLI entrypoint runner for `acp_kanban_app` ([D-322], [D-915]).
/// Strictly imports ONLY Dart standard libraries, `package:args`, `package:path`,
/// `src/wire/*`, and `src/kanban/*` (ZERO engine package imports).
class KanbanCliRunner {
  KanbanCliRunner({
    StringSink? out,
    StringSink? err,
    Stream<List<int>>? stdinStream,
  })  : _out = out ?? stdout,
        _err = err ?? stderr,
        _stdinStream = stdinStream;

  final StringSink _out;
  final StringSink _err;
  final Stream<List<int>>? _stdinStream;

  /// Resolves the daemon executable following [D-915] §1.2 (`TA-P4-01`):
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
    int? maxSteps,
    int? maxSyscalls,
    List<String> skillsDirs = const <String>[],
    String? resolvedExecutableOverride,
    String? currentDirectoryOverride,
    Uri? scriptUriOverride,
  }) {
    final extraArgs = <String>[
      if (botHome != null && botHome.trim().isNotEmpty) ...<String>[
        '--bot-home',
        botHome.trim(),
      ],
      if (defaultModel != null && defaultModel.trim().isNotEmpty) ...<String>[
        '--default-model',
        defaultModel.trim(),
      ],
      if (model != null && model.trim().isNotEmpty) ...<String>[
        '--model',
        model.trim(),
      ],
      if (reasoningEffort != null && reasoningEffort.trim().isNotEmpty) ...<String>[
        '--reasoning-effort',
        reasoningEffort.trim(),
      ],
      if (ollamaUrl != null && ollamaUrl.trim().isNotEmpty) ...<String>[
        '--ollama-url',
        ollamaUrl.trim(),
      ],
      if (maxSteps != null) ...<String>['--max-steps', '$maxSteps'],
      if (maxSyscalls != null) ...<String>['--max-syscalls', '$maxSyscalls'],
      for (final dir in skillsDirs)
        if (dir.trim().isNotEmpty) ...<String>['--skills-dir', dir.trim()],
    ];

    // Step 1: Explicit --daemon path (strictly fail-closed when missing).
    if (explicitDaemonPath != null && explicitDaemonPath.trim().isNotEmpty) {
      final resolved = p.normalize(p.absolute(explicitDaemonPath.trim()));
      if (!File(resolved).existsSync()) {
        return null;
      }
      return KanbanDaemonLaunchSpec(executable: resolved, arguments: extraArgs);
    }

    // Step 2: Runtime branch — Dart VM (`dart run` / `dart test`) vs standalone AOT `.exe`.
    final resolvedExe = resolvedExecutableOverride ?? Platform.resolvedExecutable;
    final exeBase = p.basenameWithoutExtension(resolvedExe).toLowerCase();
    final isDartVm = exeBase == 'dart';
    final currentDir = currentDirectoryOverride ?? Directory.current.path;

    final siblingExe = p.join(
      p.dirname(resolvedExe),
      'agent_os_daemon.exe',
    );
    final buildExe = p.join(
      currentDir,
      'build',
      'agent_os_daemon.exe',
    );

    if (isDartVm) {
      final searchScriptUri = scriptUriOverride ??
          (currentDirectoryOverride == null ? Platform.script : null);
      final devScript = _findDevDaemonScript(
        currentDir: currentDir,
        scriptUri: searchScriptUri,
      );
      if (devScript != null && File(devScript).existsSync()) {
        return KanbanDaemonLaunchSpec(
          executable: resolvedExe,
          arguments: <String>['run', devScript, ...extraArgs],
        );
      }
      if (File(buildExe).existsSync()) {
        return KanbanDaemonLaunchSpec(executable: buildExe, arguments: extraArgs);
      }
      if (File(siblingExe).existsSync()) {
        return KanbanDaemonLaunchSpec(
          executable: siblingExe,
          arguments: extraArgs,
        );
      }
      return null;
    }

    // Standalone AOT `.exe` runtime: sibling `.exe` takes precedence (works with SDK excluded).
    if (File(siblingExe).existsSync()) {
      return KanbanDaemonLaunchSpec(
        executable: siblingExe,
        arguments: extraArgs,
      );
    }
    if (File(buildExe).existsSync()) {
      return KanbanDaemonLaunchSpec(executable: buildExe, arguments: extraArgs);
    }

    return null;
  }

  static String? _findDevDaemonScript({
    required String currentDir,
    Uri? scriptUri,
  }) {
    String? searchUpwards(String startDir) {
      var dir = Directory(p.normalize(p.absolute(startDir)));
      for (var i = 0; i < 6; i++) {
        final workspaceCandidate = p.join(
          dir.path,
          'packages',
          'agent_acp',
          'bin',
          'agent_os_daemon.dart',
        );
        if (File(workspaceCandidate).existsSync()) {
          return p.normalize(workspaceCandidate);
        }
        final pkgCandidate = p.join(dir.path, 'bin', 'agent_os_daemon.dart');
        if (File(pkgCandidate).existsSync() &&
            File(p.join(dir.path, 'pubspec.yaml')).existsSync()) {
          return p.normalize(pkgCandidate);
        }
        final parent = dir.parent;
        if (parent.path == dir.path) {
          break;
        }
        dir = parent;
      }
      return null;
    }

    final fromCwd = searchUpwards(currentDir);
    if (fromCwd != null) {
      return fromCwd;
    }
    if (scriptUri != null && scriptUri.scheme == 'file') {
      try {
        final scriptDir = p.dirname(scriptUri.toFilePath());
        return searchUpwards(scriptDir);
      } catch (_) {
        return null;
      }
    }
    return null;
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
      ..addOption(
        'max-steps',
        defaultsTo: '64',
        help: 'Maximum ReAct steps per turn.',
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
            'Approval policy: interactive | allow_once | allow_always | reject_once.',
      )
      ..addFlag(
        'help',
        abbr: 'h',
        negatable: false,
        help: 'Show usage information.',
      );
  }

  /// Resolves and validates `--bot-home` and `--cwd` according to [D-915] §1.1.
  /// Throws [FormatException] when validation fails (callers map this to exit code 64).
  static ({String? botHome, String cwd}) resolveWorkspacePaths({
    String? rawBotHome,
    String? rawCwd,
    String? currentDirectory,
  }) {
    final trimmedBotHome = rawBotHome?.trim() ?? '';
    final trimmedCwd = rawCwd?.trim() ?? '';
    final fallbackDir = currentDirectory ?? Directory.current.path;

    if (trimmedBotHome.isNotEmpty) {
      final botHome = p.normalize(p.absolute(trimmedBotHome));
      if (!Directory(botHome).existsSync() ||
          !Directory(p.join(botHome, '.jj')).existsSync()) {
        throw FormatException(
          'Target --bot-home must be an existing .jj repository: $botHome',
        );
      }
      if (trimmedCwd.isNotEmpty) {
        final cwd = p.normalize(p.absolute(trimmedCwd));
        if (!Directory(cwd).existsSync() ||
            !Directory(p.join(cwd, '.jj')).existsSync()) {
          throw FormatException(
            'Target --cwd must be an existing .jj repository: $cwd',
          );
        }
        return (botHome: botHome, cwd: cwd);
      }
      return (botHome: botHome, cwd: botHome);
    }

    final cwd = trimmedCwd.isNotEmpty
        ? p.normalize(p.absolute(trimmedCwd))
        : p.normalize(p.absolute(fallbackDir));
    if (!Directory(cwd).existsSync() ||
        !Directory(p.join(cwd, '.jj')).existsSync()) {
      throw FormatException(
        'Target --cwd must be an existing .jj repository: $cwd',
      );
    }
    return (botHome: null, cwd: cwd);
  }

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
      _out.writeln('FM Agent OS — Bot & Kanban Local Workbench (acp_kanban_app)');
      _out.writeln(parser.usage);
      return 0;
    }

    final ({String? botHome, String cwd}) paths;
    try {
      paths = resolveWorkspacePaths(
        rawBotHome: parsed.option('bot-home'),
        rawCwd: parsed.option('cwd'),
      );
    } on FormatException catch (e) {
      _err.writeln(e.message);
      return 64;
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
    final skillsDirs = parsed
        .multiOption('skills-dir')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);

    final launchSpec = resolveDaemonLaunch(
      explicitDaemonPath: parsed.option('daemon'),
      botHome: paths.botHome,
      defaultModel: defaultModel,
      model: startupModel,
      reasoningEffort: reasoningEffort,
      ollamaUrl: ollamaUrl,
      maxSteps: maxSteps,
      maxSyscalls: maxSyscalls,
      skillsDirs: skillsDirs,
    );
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
        permissionPolicy: parsed.option('permission-policy') ?? 'interactive',
        mcpServers: mcpServers,
        maxContextTokens: maxContextTokens,
        onDaemonStderr: (line) => _err.writeln('[daemon] $line'),
      );
      await bridge.connect();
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
