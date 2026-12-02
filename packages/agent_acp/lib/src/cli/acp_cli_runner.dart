import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:args/args.dart';
import 'package:path/path.dart' as p;

import 'cli_permission_and_stdin.dart';
import 'cli_session_renderer.dart';
import 'cli_slash_commands.dart';
import 'context_inspect_formatter.dart';

export 'cli_permission_and_stdin.dart' show CliPermissionPolicy;

/// Launch specification for the child `agent_os_daemon` process ([D-021], [D-022], [D-1211]).
typedef DaemonLaunchSpec = SharedDaemonLaunchSpec;

/// Interactive REPL and deterministic batch runner for `acp_cli_client` ([D-021], [D-1324]).
class AcpCliRunner {
  AcpCliRunner({
    StringSink? out,
    StringSink? err,
    Stream<List<int>>? stdinStream,
    bool? useAnsiColor,
    bool? stdinHasTerminal,
    DaemonLaunchSpec? Function(DaemonLaunchSpec resolved)? daemonLaunchOverride,
  })  : _out = out ?? stdout,
        _err = err ?? stderr,
        _stdinStream = stdinStream,
        _useAnsiColor = useAnsiColor ?? _safeStdoutSupportsAnsi(),
        _stdinHasTerminal = stdinHasTerminal ?? _safeStdinHasTerminal(),
        _daemonLaunchOverride = daemonLaunchOverride;

  final StringSink _out;
  final StringSink _err;
  final Stream<List<int>>? _stdinStream;
  final bool _useAnsiColor;
  final bool _stdinHasTerminal;
  final DaemonLaunchSpec? Function(DaemonLaunchSpec resolved)?
      _daemonLaunchOverride;

  static bool _safeStdoutSupportsAnsi() {
    try {
      return stdout.supportsAnsiEscapes;
    } on Object {
      return false;
    }
  }

  static bool _safeStdinHasTerminal() {
    try {
      return stdin.hasTerminal;
    } on Object {
      return false;
    }
  }

  /// Resolves the daemon executable following [D-915] §1.2 and [D-1211].
  static DaemonLaunchSpec? resolveDaemonLaunch({
    String? explicitDaemonPath,
    String? model,
    String? defaultModel,
    String? reasoningEffort,
    String? botHome,
    String? ollamaUrl,
    int? maxSteps,
    int? maxSyscalls,
    List<String> skillsDirs = const <String>[],
    int? maxContextTokens,
    List<String> mcpServerArgs = const <String>[],
    String? resolvedExecutableOverride,
    String? currentDirectoryOverride,
    Uri? scriptUriOverride,
  }) {
    return SharedDaemonLauncher.resolve(
      explicitDaemonPath: explicitDaemonPath,
      botHome: botHome,
      defaultModel: defaultModel,
      model: model,
      reasoningEffort: reasoningEffort,
      ollamaUrl: ollamaUrl,
      maxSteps: maxSteps,
      maxSyscalls: maxSyscalls,
      skillsDirs: skillsDirs,
      maxContextTokens: maxContextTokens,
      mcpServerArgs: mcpServerArgs,
      resolvedExecutableOverride: resolvedExecutableOverride,
      currentDirectoryOverride: currentDirectoryOverride,
      scriptUriOverride: scriptUriOverride,
    );
  }

  /// Builds the CLI [ArgParser] for `acp_cli_client`.
  static ArgParser buildArgParser() {
    return ArgParser()
      ..addOption(
        'cwd',
        abbr: 'c',
        help: 'Target Jujutsu (.jj) repository path (defaults to current directory).',
      )
      ..addOption(
        'daemon',
        help: 'Path to agent_os_daemon.exe (auto-discovers sibling/build .exe when omitted).',
      )
      ..addOption(
        'model',
        abbr: 'm',
        help: 'Initial model in <provider>/<model> format.',
      )
      ..addOption(
        'default-model',
        help:
            'Fallback default model in <provider>/<model> format when persona/CLI model is omitted.',
      )
      ..addOption(
        'reasoning-effort',
        help:
            'Initial reasoning effort (default|off|minimal|low|medium|high|xhigh|max).',
      )
      ..addOption(
        'bot-home',
        help: 'Bot Home (.jj) directory for persona sessions (Mode B/C).',
      )
      ..addOption(
        'persona',
        help: 'Sub-persona ID under <bot-home>/profiles/<id> (Mode C).',
      )
      ..addOption(
        'context-id',
        help:
            'Logical context ID for persistent SessionKey(personaId, contextId).',
      )
      ..addOption(
        'resume-session',
        help: 'Resume a suspended session ID from disk on startup.',
      )
      ..addOption(
        'ollama-url',
        help: 'Override Local Ollama base URL passed to the daemon.',
      )
      ..addOption(
        'max-steps',
        defaultsTo: '64',
        help: 'Maximum ReAct steps per user turn.',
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
            'External directory containing <skill>/SKILL.md packages passed to the daemon (repeatable).',
      )
      ..addOption(
        'max-context-tokens',
        help: 'Session-wide effective context window cap (positive integer).',
      )
      ..addMultiOption(
        'mcp-server',
        splitCommas: false,
        help:
            'Register a stdio MCP server (JSON object or "name=command [args...]").',
      )
      ..addMultiOption(
        'batch-commands',
        splitCommas: false,
        help:
            'File path or inline prompt/slash command lines for deterministic batch verification.',
      )
      ..addOption(
        'permission-policy',
        defaultsTo: 'interactive',
        help:
            'Approval policy: interactive | allow_once | allow_always | reject_once | <comma-seq/rules>.',
      )
      ..addFlag(
        'verbose',
        abbr: 'v',
        negatable: false,
        help: 'Show verbose tool metadata and daemon stderr diagnostics.',
      )
      ..addFlag(
        'fail-on-error',
        negatable: false,
        help: 'Exit with code 1 if any turn or command fails.',
      )
      ..addFlag(
        'no-color',
        negatable: false,
        help: 'Disable ANSI escape colors in output.',
      )
      ..addFlag(
        'help',
        abbr: 'h',
        negatable: false,
        help: 'Show usage information.',
      );
  }

  /// Runs `acp_cli_client` with [args] and returns the process exit code.
  Future<int> run(List<String> args) async {
    if (args.isNotEmpty && args[0] == 'context') {
      if (args.length >= 2 && args[1] == 'inspect') {
        return _runContextInspectSubcommand(args.sublist(2));
      }
      _err.writeln(
        'Usage: acp_cli_client context inspect [--cwd <dir>] [--bot-home <dir>] [--persona <id>] [--model <id>] [--reasoning-effort <level>] [--json]',
      );
      return 64;
    }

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
      _out.writeln('FM Agent OS — ACP v1 CLI Client (acp_cli_client)');
      _out.writeln(
        'Subcommands:\n  context inspect [--cwd <dir>] [--bot-home <dir>] [--persona <id>] [--model <id>] [--reasoning-effort <level>] [--json]\n',
      );
      _out.writeln(parser.usage);
      return 0;
    }

    final rawBotHome = parsed.option('bot-home');
    final botHome = (rawBotHome != null && rawBotHome.trim().isNotEmpty)
        ? p.normalize(p.absolute(rawBotHome.trim()))
        : null;
    final rawPersona = parsed.option('persona');
    final personaId = (rawPersona != null && rawPersona.trim().isNotEmpty)
        ? rawPersona.trim()
        : null;
    final rawContextId = parsed.option('context-id');
    final contextId = (rawContextId != null && rawContextId.trim().isNotEmpty)
        ? rawContextId.trim()
        : null;
    final rawResumeSession = parsed.option('resume-session');
    final resumeSessionId =
        (rawResumeSession != null && rawResumeSession.trim().isNotEmpty)
            ? rawResumeSession.trim()
            : null;

    final rawCwd = parsed.option('cwd');
    final cwd = rawCwd != null && rawCwd.trim().isNotEmpty
        ? p.normalize(p.absolute(rawCwd.trim()))
        : (botHome ?? p.normalize(Directory.current.path));
    if (!Directory(cwd).existsSync()) {
      _err.writeln('Target cwd does not exist: $cwd');
      return 64;
    }

    final startupModel = parsed.option('model');
    if (startupModel != null && startupModel.trim().isNotEmpty) {
      final check = ModelIdentifier.parse(startupModel);
      if (!check.ok) {
        _err.writeln('Invalid --model "$startupModel": ${check.error!.message}');
        return 64;
      }
    }

    final defaultModel = parsed.option('default-model');
    if (defaultModel != null && defaultModel.trim().isNotEmpty) {
      final check = ModelIdentifier.parse(defaultModel);
      if (!check.ok) {
        _err.writeln(
          'Invalid --default-model "$defaultModel": ${check.error!.message}',
        );
        return 64;
      }
    }

    String? startupReasoningEffort;
    final rawReasoningEffort = parsed.option('reasoning-effort');
    if (rawReasoningEffort != null && rawReasoningEffort.trim().isNotEmpty) {
      final check = ReasoningEffort.parseOptional(
        rawReasoningEffort,
        fieldName: '--reasoning-effort',
      );
      if (!check.ok) {
        _err.writeln(
          'Invalid --reasoning-effort "$rawReasoningEffort": ${check.error!.message}',
        );
        return 64;
      }
      startupReasoningEffort = check.value!.isExplicitDefault
          ? ReasoningEffort.defaultToken
          : check.value!.effort?.wireValue;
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

    final wireRedactor = WireSecretRedactor();
    final mcpServerArgs = parsed
        .multiOption('mcp-server')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    final mcpServers = <WireMcpServerSpec>[];
    for (final rawMcp in mcpServerArgs) {
      try {
        mcpServers.add(parseWireMcpServerSpec(rawMcp, redactor: wireRedactor));
      } on FormatException catch (e) {
        _err.writeln('Invalid --mcp-server: ${e.message}');
        return 64;
      }
    }

    var permissionPolicy = CliPermissionPolicy.parse('interactive');
    try {
      permissionPolicy = CliPermissionPolicy.parse(
        parsed.option('permission-policy') ?? 'interactive',
      );
    } on FormatException catch (e) {
      _err.writeln('Invalid --permission-policy: ${e.message}');
      return 64;
    }

    final batchInputs = _loadBatchInputs(parsed.multiOption('batch-commands'));

    final verbose = parsed.flag('verbose');
    final failOnError = parsed.flag('fail-on-error');
    final useColor = _useAnsiColor && !parsed.flag('no-color');
    final ollamaUrl = parsed.option('ollama-url');
    final skillsDirs = parsed
        .multiOption('skills-dir')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);

    final resolvedLaunchSpec = resolveDaemonLaunch(
      explicitDaemonPath: parsed.option('daemon'),
      model: startupModel,
      defaultModel: defaultModel,
      reasoningEffort: startupReasoningEffort,
      botHome: botHome,
      ollamaUrl: ollamaUrl,
      maxSteps: maxSteps,
      maxSyscalls: maxSyscalls,
      skillsDirs: skillsDirs,
      maxContextTokens: maxContextTokens,
      mcpServerArgs: mcpServerArgs,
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

    final Process daemonProc;
    try {
      daemonProc = await Process.start(
        launchSpec.executable,
        launchSpec.arguments,
        workingDirectory: cwd,
        environment: childEnv.isEmpty ? null : childEnv,
        includeParentEnvironment: true,
        runInShell: false,
      );
    } catch (e) {
      _err.writeln('Failed to start daemon "${launchSpec.executable}": $e');
      return 1;
    }

    final stderrBuffer = StringBuffer();
    final stderrSub = daemonProc.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen((line) {
      if (verbose) {
        _err.writeln('[daemon] $line');
      } else if (stderrBuffer.length < 4096) {
        stderrBuffer.writeln(line);
      }
    });

    final peer = JsonRpcPeer(
      input: daemonProc.stdout,
      output: daemonProc.stdin,
      onProtocolError: (msg) {
        if (verbose) {
          _err.writeln('[rpc] $msg');
        }
      },
    );

    final needStdinReader =
        batchInputs.isEmpty || permissionPolicy.isInteractive;
    final stdinRouter =
        needStdinReader ? StdinLineRouter(_stdinStream ?? stdin) : null;

    final state = CliSessionState(
      cwd: cwd,
      agentHomeDir: botHome,
      personaId: personaId,
      contextId: contextId,
    );
    final renderer = CliSessionRenderer(out: _out, useColor: useColor);
    final permissionHandler = CliPermissionHandler(
      out: _out,
      policy: permissionPolicy,
      renderer: renderer,
      stdinRouter: stdinRouter,
    );
    final slashCommands = CliSlashCommandHandler(
      out: _out,
      peer: peer,
      state: state,
      renderer: renderer,
      permissionHandler: permissionHandler,
    );

    peer.onNotification = (method, params) {
      if (method == 'session/update') {
        renderer.handleSessionUpdate(params, state);
      } else if (method == '_fm_agent_os/permission_cancelled') {
        permissionHandler.handlePermissionCancelled(params);
      } else if (method == '_fm_agent_os/growth_event') {
        renderer.handleGrowthEvent(params);
      }
    };
    peer.onRequest = (method, params) async {
      if (method == 'session/request_permission') {
        return permissionHandler.handlePermissionRequest(params);
      }
      throw JsonRpcException(
        JsonRpcErrorCodes.methodNotFound,
        'Client does not implement method: $method',
      );
    };

    StreamSubscription<ProcessSignal>? sigintSub;
    var exitAfterShutdown = false;
    try {
      try {
        sigintSub = ProcessSignal.sigint.watch().listen((_) {
          if (state.turnActive && state.sessionId != null) {
            _out.writeln('');
            _out.writeln('[Ctrl+C] Sending session/cancel...');
            peer.sendNotification('session/cancel', <String, dynamic>{
              'sessionId': state.sessionId,
            });
          } else {
            exitAfterShutdown = true;
            stdinRouter?.close();
          }
        });
      } catch (_) {
        // SIGINT watch may be unsupported in non-console test runners.
      }

      // 1. ACP initialize handshake
      final initRaw = await peer.sendRequest('initialize', <String, dynamic>{
        'protocolVersion': 1,
        'clientInfo': <String, dynamic>{
          'name': 'acp_cli_client',
          'version': '0.1.0',
        },
        'clientCapabilities': const <String, dynamic>{},
      });
      final initMap = cliAsStringMap(initRaw);
      final agentInfo = cliAsStringMap(initMap['agentInfo']);

      // 2. ACP session/new (or attach existing suspended session via --resume-session)
      if (resumeSessionId != null) {
        state.sessionId = resumeSessionId;
      } else {
        final newMeta = <String, dynamic>{
          'fm_agent_os/maxContextTokens': ?maxContextTokens,
          'fm_agent_os/agentHomeDir': ?botHome,
          'fm_agent_os/personaId': ?personaId,
          'fm_agent_os/contextId': ?contextId,
        };
        final newRaw = await peer.sendRequest('session/new', <String, dynamic>{
          'cwd': cwd,
          'mcpServers':
              mcpServers.map((s) => s.toWireJson()).toList(growable: false),
          if (newMeta.isNotEmpty) '_meta': newMeta,
        });
        final newMap = cliAsStringMap(newRaw);
        state.sessionId = newMap['sessionId'] as String?;
        state.updateConfigOptions(newMap['configOptions']);
        final respMeta = cliAsStringMap(newMap['_meta']);
        state.updateJjMeta(cliAsStringMap(respMeta['fm_agent_os/jj']));

        if (startupModel != null && startupModel.trim().isNotEmpty) {
          final cfgRaw = await peer.sendRequest(
            'session/set_config_option',
            <String, dynamic>{
              'sessionId': state.sessionId,
              'configId': 'model',
              'value': startupModel.trim(),
            },
          );
          final cfgMap = cliAsStringMap(cfgRaw);
          state.updateConfigOptions(cfgMap['configOptions']);
        }
      }

      renderer.printBanner(
        agentName: (agentInfo['name'] as String?) ?? 'fm-agent-os',
        agentVersion: (agentInfo['version'] as String?) ?? '0.1.0',
        daemonExe: launchSpec.executable,
        cwd: cwd,
        state: state,
        permissionPolicySpec: permissionHandler.policy.rawSpec,
      );

      var anyFailure = false;
      if (batchInputs.isNotEmpty) {
        for (final input in batchInputs) {
          if (exitAfterShutdown) {
            break;
          }
          final action = await _dispatchLine(
            input,
            peer: peer,
            state: state,
            renderer: renderer,
            permissionHandler: permissionHandler,
            slashCommands: slashCommands,
            stdinRouter: stdinRouter,
          );
          if (action.failed) {
            anyFailure = true;
          }
          if (action.shouldQuit) {
            break;
          }
        }
      } else {
        if (_stdinHasTerminal) {
          _out.writeln('Type a prompt or /help for commands (/quit to exit).');
          _out.write('> ');
        }
        while (!exitAfterShutdown) {
          final line = await stdinRouter!.readReplLine();
          if (line == null) {
            break;
          }
          final trimmed = line.trim();
          if (trimmed.isEmpty) {
            if (_stdinHasTerminal) {
              _out.write('> ');
            }
            continue;
          }
          final action = await _dispatchLine(
            trimmed,
            peer: peer,
            state: state,
            renderer: renderer,
            permissionHandler: permissionHandler,
            slashCommands: slashCommands,
            stdinRouter: stdinRouter,
          );
          if (action.failed) {
            anyFailure = true;
          }
          if (action.shouldQuit) {
            break;
          }
          if (_stdinHasTerminal) {
            _out.write('> ');
          }
        }
      }

      // Close daemon stdin so daemon detects EOF and shuts down cleanly.
      await peer.close(closeOutput: true);
      final procCode = await daemonProc.exitCode.timeout(
        const Duration(seconds: 10),
        onTimeout: () {
          daemonProc.kill();
          return -1;
        },
      );
      if (procCode != 0) {
        _err.writeln('Daemon exited with code $procCode.');
        if (stderrBuffer.isNotEmpty && !verbose) {
          _err.writeln(stderrBuffer.toString().trimRight());
        }
        return procCode > 0 ? procCode : 1;
      }
      if (failOnError && anyFailure) {
        return 1;
      }
      return 0;
    } on JsonRpcException catch (e) {
      _err.writeln('[ACP Error ${e.code}] ${e.message}');
      await peer.close(closeOutput: true);
      await daemonProc.exitCode.timeout(
        const Duration(seconds: 5),
        onTimeout: () {
          daemonProc.kill();
          return 1;
        },
      );
      return 1;
    } finally {
      await sigintSub?.cancel();
      await stdinRouter?.close();
      await stderrSub.cancel();
    }
  }

  /// Writes formatted `/ps` output from a `_fm_agent_os/processes` response ([D-018], [D-504]).
  void writeProcessesSnapshot(Map<String, dynamic> map) {
    CliSessionRenderer(out: _out, useColor: _useAnsiColor)
        .writeProcessesSnapshot(map);
  }

  /// Writes `[Turn ended: stopReason=...]` and any structured `turnSummary.error`
  /// details to `_out` when `stopReason != 'end_turn'` ([D-001]).
  void writeTurnEndedSummary(String stopReason, Map<String, dynamic> summary) {
    CliSessionRenderer(out: _out, useColor: _useAnsiColor)
        .writeTurnEndedSummary(stopReason, summary);
  }

  static List<String> _loadBatchInputs(List<String> rawItems) {
    final batchInputs = <String>[];
    for (final item in rawItems) {
      final trimmed = item.trim();
      if (trimmed.isEmpty) {
        continue;
      }
      final file = File(trimmed);
      if (file.existsSync()) {
        for (final line
            in const LineSplitter().convert(file.readAsStringSync())) {
          final clean = line.trim();
          if (clean.isNotEmpty) {
            batchInputs.add(clean);
          }
        }
      } else {
        for (final line in const LineSplitter().convert(item)) {
          final clean = line.trim();
          if (clean.isNotEmpty) {
            batchInputs.add(clean);
          }
        }
      }
    }
    return batchInputs;
  }

  Future<CliLineAction> _dispatchLine(
    String line, {
    required JsonRpcPeer peer,
    required CliSessionState state,
    required CliSessionRenderer renderer,
    required CliPermissionHandler permissionHandler,
    required CliSlashCommandHandler slashCommands,
    required StdinLineRouter? stdinRouter,
  }) async {
    final trimmed = line.trim();
    final slashAction = await slashCommands.tryHandle(trimmed);
    if (slashAction != null) {
      return slashAction;
    }

    // Send prompt turn
    renderer.resetTurnDisplay();
    state.turnActive = true;
    stdinRouter?.setMidTurnCommandHandler((cmdLine) {
      final cmdTrimmed = cmdLine.trim();
      if (cmdTrimmed == '/cancel') {
        peer.sendNotification('session/cancel', <String, dynamic>{
          'sessionId': state.sessionId,
        });
        permissionHandler.clearPendingPermissionWait();
        _out.writeln('[Cancel] Sent session/cancel.');
        return true;
      }
      if (CliSlashCommandHandler.isMidTurnControlCommand(cmdTrimmed)) {
        unawaited(slashCommands.tryHandleSignalOrPsCommand(cmdTrimmed));
        return true;
      }
      return false;
    });

    try {
      final raw = await peer.sendRequest('session/prompt', <String, dynamic>{
        'sessionId': state.sessionId,
        'prompt': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'text',
            'text': trimmed,
          },
        ],
      });
      renderer.finishTurnDisplay();
      final map = cliAsStringMap(raw);
      final stopReason = (map['stopReason'] as String?) ?? 'end_turn';
      final meta = cliAsStringMap(map['_meta']);
      final summary = cliAsStringMap(meta['fm_agent_os/turnSummary']);
      state.applyTurnSummary(summary);
      if (summary['suspended'] == true) {
        renderer.writeSuspendedSummary(summary);
      }
      if (stopReason != 'end_turn') {
        renderer.writeTurnEndedSummary(stopReason, summary);
      }
      final ok = (summary['ok'] as bool?) ?? (stopReason == 'end_turn');
      return CliLineAction(failed: !ok);
    } on JsonRpcException catch (e) {
      renderer.finishTurnDisplay();
      _out.writeln('[Prompt Error ${e.code}] ${e.message}');
      return const CliLineAction(failed: true);
    } finally {
      state.turnActive = false;
      permissionHandler.clearPendingPermissionWait();
      stdinRouter?.setMidTurnCommandHandler(null);
    }
  }

  /// Offline `acp_cli_client context inspect` subcommand with strictly ZERO HTTP calls (`TA-05`, `E3-5`).
  Future<int> _runContextInspectSubcommand(List<String> subArgs) async {
    final parser = ArgParser()
      ..addOption(
        'cwd',
        abbr: 'c',
        help: 'Target Jujutsu (.jj) repository directory.',
      )
      ..addOption(
        'bot-home',
        help: 'Bot Home (.jj) directory (Mode B/C).',
      )
      ..addOption(
        'persona',
        help: 'Sub-persona ID under <bot-home>/profiles/<id> (Mode C).',
      )
      ..addOption(
        'model',
        abbr: 'm',
        help: 'Explicit CLI model override in <provider>/<model> format.',
      )
      ..addOption(
        'default-model',
        help: 'Fallback default model in <provider>/<model> format.',
      )
      ..addOption(
        'reasoning-effort',
        help:
            'Explicit CLI reasoning effort (default|off|minimal|low|medium|high|xhigh|max).',
      )
      ..addMultiOption(
        'skills-dir',
        splitCommas: false,
        help: 'External skill directory (repeatable; earlier entries win).',
      )
      ..addFlag(
        'json',
        negatable: false,
        help: 'Emit structured JSON instead of human-readable text.',
      )
      ..addFlag(
        'help',
        abbr: 'h',
        negatable: false,
        help: 'Show usage for context inspect.',
      );

    final ArgResults parsed;
    try {
      parsed = parser.parse(subArgs);
    } on FormatException catch (e) {
      _err.writeln('Argument error: ${e.message}');
      _err.writeln(parser.usage);
      return 64;
    }

    if (parsed.flag('help')) {
      _out.writeln(
        'Usage: acp_cli_client context inspect [--cwd <dir>] [--bot-home <dir>] [--persona <id>] [--model <id>] [--reasoning-effort <level>] [--json]',
      );
      _out.writeln(parser.usage);
      return 0;
    }

    final rawCwd = parsed.option('cwd');
    final rawBotHome = parsed.option('bot-home');
    final rawPersona = parsed.option('persona');
    final rawModel = parsed.option('model');
    final rawDefaultModel = parsed.option('default-model');
    final rawReasoningEffort = parsed.option('reasoning-effort');
    String? cliExplicitReasoningEffort;
    if (rawReasoningEffort != null && rawReasoningEffort.trim().isNotEmpty) {
      final check = ReasoningEffort.parseOptional(
        rawReasoningEffort,
        fieldName: '--reasoning-effort',
      );
      if (!check.ok) {
        _err.writeln(
          'Invalid --reasoning-effort "$rawReasoningEffort": ${check.error!.message}',
        );
        return 64;
      }
      cliExplicitReasoningEffort = check.value!.effort?.wireValue;
    }
    final skillsDirs = parsed
        .multiOption('skills-dir')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);

    final hasCwd = rawCwd != null && rawCwd.trim().isNotEmpty;
    final hasBotHome = rawBotHome != null && rawBotHome.trim().isNotEmpty;
    final cwd = hasCwd
        ? rawCwd.trim()
        : (hasBotHome ? null : p.normalize(Directory.current.path));

    final req = ContextInspectionRequest(
      cwd: cwd,
      agentHomeDir: hasBotHome ? rawBotHome.trim() : null,
      personaId: (rawPersona != null && rawPersona.trim().isNotEmpty)
          ? rawPersona.trim()
          : null,
      cliExplicitModel: (rawModel != null && rawModel.trim().isNotEmpty)
          ? rawModel.trim()
          : null,
      startupFallbackModel:
          (rawDefaultModel != null && rawDefaultModel.trim().isNotEmpty)
              ? rawDefaultModel.trim()
              : null,
      cliExplicitReasoningEffort: cliExplicitReasoningEffort,
      skillsDirs: skillsDirs,
      skillsDirEnv: Platform.environment['AGENT_OS_SKILLS_DIR'],
    );

    final res = const ContextInspectionService().inspect(req);
    if (!res.ok) {
      final err = res.error!;
      _err.writeln(
        '[Context Inspect Error] (${err.code.codeName}: ${err.reason}) ${err.message}',
      );
      return err.code == SyscallErrorCode.einval ||
              err.code == SyscallErrorCode.enoent
          ? 64
          : 1;
    }

    final jsonMap = res.value!.toJson();
    if (parsed.flag('json')) {
      _out.writeln(ContextInspectFormatter.formatJson(jsonMap));
    } else {
      _out.writeln(ContextInspectFormatter.formatText(jsonMap));
    }
    return 0;
  }
}
