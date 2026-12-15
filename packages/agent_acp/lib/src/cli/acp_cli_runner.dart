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

/// Interactive REPL and deterministic batch runner for `acp_cli_client`
/// ([D-021], [D-1324], [D-1602], [D-1605], [D-1613], [D-1614]).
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

  /// Resolves the daemon executable following [D-915] §1.2, [D-1211], and [D-1601].
  static DaemonLaunchSpec? resolveDaemonLaunch({
    String? explicitDaemonPath,
    String? model,
    String? defaultModel,
    String? reasoningEffort,
    String? botHome,
    String? ollamaUrl,
    int? maxSteps,
    int? kanbanMaxSteps,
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
      kanbanMaxSteps: kanbanMaxSteps,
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
        'mode',
        defaultsTo: 'auto',
        help: 'CLI mode: auto | single | bot (defaults to auto).',
      )
      ..addOption(
        'cwd',
        abbr: 'c',
        help:
            'Target Jujutsu (.jj) repository path (defaults to current directory).',
      )
      ..addOption(
        'daemon',
        help:
            'Path to agent_os_daemon.exe (auto-discovers sibling/build .exe when omitted).',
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
        help: 'Resume a suspended or saved session ID from disk on startup.',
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
        'kanban-max-steps',
        help:
            'Maximum autonomous ReAct steps per Kanban card turn (1..1000).',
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
        'batch-file',
        splitCommas: false,
        help:
            'UTF-8 file containing batch prompt/slash command lines (# comments skipped, repeatable).',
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
        'quiet',
        abbr: 'q',
        negatable: false,
        help:
            'Suppress startup banner, auto-detect notice, REPL guidance, and background event noise.',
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
        'fail-fast',
        negatable: false,
        help:
            'Stop batch execution immediately on the first failed line and exit with code 1.',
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
        'Usage: acp_cli_client context inspect [--mode auto|single|bot] [--cwd <dir>] [--bot-home <dir>] [--persona <id>] [--model <id>] [--reasoning-effort <level>] [--json]',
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
      _out.writeln(
        'FM Agent OS (束石 / Tsuka-Ishi) — ACP v1 CLI Client (acp_cli_client)',
      );
      _out.writeln(
        'Subcommands:\n  context inspect [--mode auto|single|bot] [--cwd <dir>] [--bot-home <dir>] [--persona <id>] [--model <id>] [--reasoning-effort <level>] [--json]\n',
      );
      _out.writeln(parser.usage);
      return 0;
    }

    final CliModeOption requestedModeOption;
    final ResolvedWorkspaceMode resolved;
    try {
      requestedModeOption = CliModeOption.parse(parsed.option('mode'));
      resolved = WorkspaceModeResolver.resolve(
        rawMode: parsed.option('mode'),
        rawBotHome: parsed.option('bot-home'),
        rawCwd: parsed.option('cwd'),
        rawPersona: parsed.option('persona'),
      );
    } on FormatException catch (e) {
      _err.writeln(e.message);
      return 64;
    }

    final rawContextId = parsed.option('context-id');
    final contextId = (rawContextId != null && rawContextId.trim().isNotEmpty)
        ? rawContextId.trim()
        : null;
    final rawResumeSession = parsed.option('resume-session');
    final resumeSessionId =
        (rawResumeSession != null && rawResumeSession.trim().isNotEmpty)
            ? rawResumeSession.trim()
            : null;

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

    int? kanbanMaxSteps;
    final rawKanbanMaxSteps = parsed.option('kanban-max-steps');
    if (rawKanbanMaxSteps != null && rawKanbanMaxSteps.trim().isNotEmpty) {
      kanbanMaxSteps = int.tryParse(rawKanbanMaxSteps.trim());
      if (kanbanMaxSteps == null ||
          kanbanMaxSteps < 1 ||
          kanbanMaxSteps > 1000) {
        _err.writeln(
          'Invalid --kanban-max-steps "$rawKanbanMaxSteps": expected an integer between 1 and 1000.',
        );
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

    final rawBatchFiles = parsed.multiOption('batch-file');
    final rawBatchCommands = parsed.multiOption('batch-commands');
    final batchInputs = <String>[];
    for (final rawFile in rawBatchFiles) {
      final trimmedPath = rawFile.trim();
      if (trimmedPath.isEmpty) {
        _err.writeln('Invalid --batch-file: path must not be empty.');
        return 64;
      }
      final resolvedPath = p.normalize(p.absolute(trimmedPath));
      if (!FileSystemEntity.isFileSync(resolvedPath)) {
        _err.writeln(
          'Invalid --batch-file: file does not exist or is not a regular file: $resolvedPath',
        );
        return 64;
      }
      try {
        final bytes = File(resolvedPath).readAsBytesSync();
        final text = const Utf8Decoder(allowMalformed: false).convert(bytes);
        for (final line in const LineSplitter().convert(text)) {
          final clean = line.trim();
          if (clean.isNotEmpty && !clean.startsWith('#')) {
            batchInputs.add(clean);
          }
        }
      } on FormatException {
        _err.writeln(
          'Invalid --batch-file: file is not valid UTF-8: $resolvedPath',
        );
        return 64;
      } on FileSystemException catch (e) {
        _err.writeln(
          'Invalid --batch-file: failed to read "$resolvedPath": ${e.message}',
        );
        return 64;
      }
    }
    batchInputs.addAll(_loadBatchInputs(rawBatchCommands));
    final hasBatchSource =
        rawBatchFiles.isNotEmpty || rawBatchCommands.isNotEmpty;

    final quiet = parsed.flag('quiet');
    final verbose = parsed.flag('verbose');
    final failOnError = parsed.flag('fail-on-error');
    final failFast = parsed.flag('fail-fast');
    final useColor = _useAnsiColor && !parsed.flag('no-color');
    final ollamaUrl = parsed.option('ollama-url');
    final skillsDirs = parsed
        .multiOption('skills-dir')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);

    if (resolved.autoDetectedBotHome && !quiet) {
      _out.writeln(
        '[acp_cli_client] Auto-detected Bot Home: ${resolved.botHome}',
      );
    }

    final resolvedLaunchSpec = resolveDaemonLaunch(
      explicitDaemonPath: parsed.option('daemon'),
      model: startupModel,
      defaultModel: defaultModel,
      reasoningEffort: startupReasoningEffort,
      botHome: resolved.botHome,
      ollamaUrl: ollamaUrl,
      maxSteps: maxSteps,
      kanbanMaxSteps: kanbanMaxSteps,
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
        workingDirectory: resolved.cwd,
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

    final needStdinReader = !hasBatchSource || permissionPolicy.isInteractive;
    final stdinRouter =
        needStdinReader ? StdinLineRouter(_stdinStream ?? stdin) : null;

    final mcpServersWire =
        mcpServers.map((s) => s.toWireJson()).toList(growable: false);
    final state = CliSessionState(
      cliMode: resolved.cliMode,
      cwd: resolved.cwd,
      agentHomeDir: resolved.botHome,
      quiet: quiet,
      targetKind: resolved.isBotMode
          ? (resolved.personaId != null
              ? CliTargetKind.direct
              : CliTargetKind.group)
          : CliTargetKind.single,
      activeDirectPersonaId: resolved.isBotMode ? resolved.personaId : null,
      explicitContextId: contextId,
      maxContextTokens: maxContextTokens,
      mcpServersWire: mcpServersWire,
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
      stdinRouter: stdinRouter,
    );

    // Wire all 9 daemon async notifications ([D-1611]).
    peer.onNotification = (method, params) {
      switch (method) {
        case 'session/update':
          renderer.handleSessionUpdate(params, state);
        case '_fm_agent_os/permission_cancelled':
          permissionHandler.handlePermissionCancelled(params);
        case '_fm_agent_os/growth_event':
          renderer.handleGrowthEvent(params, quiet: state.quiet);
        case '_fm_agent_os/board_event':
          renderer.handleBoardEvent(params, state);
        case '_fm_agent_os/shared_board_event':
          renderer.handleSharedBoardEvent(params, state);
        case '_fm_agent_os/chat_event':
          renderer.handleChatEvent(params, state);
        case '_fm_agent_os/persona_event':
          renderer.handlePersonaEvent(params, state);
        case '_fm_agent_os/workspace_event':
          renderer.handleWorkspaceEvent(params, state);
        case '_fm_agent_os/team_event':
          renderer.handleTeamEvent(params, state);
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
          if (state.groupTurnActive) {
            _out.writeln('');
            _out.writeln('[Ctrl+C] Sending group_chat_cancel...');
            unawaited(
              peer
                  .sendRequest(
                    '_fm_agent_os/group_chat_cancel',
                    <String, dynamic>{
                      if (state.sessionId != null) 'sessionId': state.sessionId,
                      if (state.agentHomeDir != null)
                        'agentHomeDir': state.agentHomeDir,
                    },
                  )
                  .catchError((_) => null),
            );
            permissionHandler.clearPendingPermissionWait();
          } else if (state.turnActive && state.sessionId != null) {
            _out.writeln('');
            _out.writeln('[Ctrl+C] Sending session/cancel...');
            peer.sendNotification('session/cancel', <String, dynamic>{
              'sessionId': state.sessionId,
            });
            permissionHandler.clearPendingPermissionWait();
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

      // 2. ACP session/new or --resume-session status synchronization ([D-1603], [D-1613] §2.3)
      Map<String, dynamic>? resumedSuspendedStatus;
      if (resumeSessionId != null) {
        final statusRaw = await peer.sendRequest(
          '_fm_agent_os/status',
          <String, dynamic>{
            'sessionId': resumeSessionId,
            'cwd': resolved.cwd,
            if (resolved.botHome != null) 'agentHomeDir': resolved.botHome,
          },
        );
        final statusMap = cliAsStringMap(statusRaw);
        state.sessionId =
            (statusMap['sessionId'] as String?) ?? resumeSessionId;
        final roots = cliAsStringMap(statusMap['executionRoots']);
        final sessionKey = cliAsStringMap(statusMap['sessionKey']);
        final resumedHome = (roots['agentHomeDir'] as String?)?.trim();
        final resumedCwd = (roots['targetWorkspaceDir'] as String?)?.trim();

        if (resumedHome != null && resumedHome.isNotEmpty) {
          if (requestedModeOption == CliModeOption.single) {
            _err.writeln(
              '[Resume Error] Session "$resumeSessionId" belongs to Bot Home "$resumedHome" '
              'and cannot be resumed with --mode single.',
            );
            await peer.close(closeOutput: true);
            await daemonProc.exitCode.timeout(
              const Duration(seconds: 5),
              onTimeout: () {
                daemonProc.kill();
                return 1;
              },
            );
            return 1;
          }
          state.cliMode = ResolvedCliMode.bot;
          state.agentHomeDir = resumedHome;
          if (resumedCwd != null && resumedCwd.isNotEmpty) {
            state.cwd = resumedCwd;
          }
          final pId = (sessionKey['personaId'] as String?)?.trim() ??
              (roots['personaId'] as String?)?.trim() ??
              'default';
          final ctxId =
              (sessionKey['contextId'] as String?)?.trim() ?? 'chat:direct:$pId';
          final entry = CliPersonaSessionEntry(
            personaId: pId,
            contextId: ctxId,
            sessionId: state.sessionId!,
          );
          state.activateDirectEntry(entry);
        } else if (resumedCwd != null && resumedCwd.isNotEmpty) {
          state.cwd = resumedCwd;
        }

        state.applyStatusSnapshot(statusMap);
        if (statusMap['suspended'] == true) {
          resumedSuspendedStatus = statusMap;
        }
      } else if (!resolved.isBotMode) {
        final newMeta = <String, dynamic>{
          'fm_agent_os/maxContextTokens': ?maxContextTokens,
          'fm_agent_os/contextId': ?contextId,
        };
        final newRaw = await peer.sendRequest('session/new', <String, dynamic>{
          'cwd': resolved.cwd,
          'mcpServers': mcpServersWire,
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
      } else {
        // Multi-Persona Bot mode startup ([D-1602] §2.2, [D-1603] §3.2):
        // Hold a baseline 'default' session even when default target is `group`,
        // and never override persona model precedence via startup set_config_option.
        final initPersona = resolved.personaId ?? 'default';
        final initContext = contextId ?? 'chat:direct:$initPersona';
        final newMeta = <String, dynamic>{
          if (resolved.botHome != null)
            'fm_agent_os/agentHomeDir': resolved.botHome,
          'fm_agent_os/personaId': initPersona,
          'fm_agent_os/contextId': initContext,
          'fm_agent_os/maxContextTokens': ?maxContextTokens,
        };
        final newRaw = await peer.sendRequest('session/new', <String, dynamic>{
          'cwd': resolved.cwd,
          'mcpServers': mcpServersWire,
          '_meta': newMeta,
        });
        final newMap = cliAsStringMap(newRaw);
        final newSessionId = (newMap['sessionId'] as String?) ?? '';
        final respMeta = cliAsStringMap(newMap['_meta']);
        final rootsMeta = cliAsStringMap(respMeta['fm_agent_os/executionRoots']);
        final sessionKeyMeta = cliAsStringMap(respMeta['fm_agent_os/sessionKey']);
        final canonicalPersona =
            (rootsMeta['personaId'] as String?)?.trim().isNotEmpty == true
                ? (rootsMeta['personaId'] as String).trim()
                : initPersona;
        final resolvedContext =
            (sessionKeyMeta['contextId'] as String?)?.trim().isNotEmpty == true
                ? (sessionKeyMeta['contextId'] as String).trim()
                : initContext;

        final entry = CliPersonaSessionEntry(
          personaId: canonicalPersona,
          contextId: resolvedContext,
          sessionId: newSessionId,
        );
        if (resolved.personaId == null) {
          state.registerDirectSession(entry);
          state.activateGroupTarget();
        } else {
          state.activateDirectEntry(entry);
        }
        state.updateConfigOptions(newMap['configOptions']);
        state.updateJjMeta(cliAsStringMap(respMeta['fm_agent_os/jj']));
      }

      if (!quiet) {
        renderer.printBanner(
          agentName: (agentInfo['name'] as String?) ?? 'fm-agent-os',
          agentVersion: (agentInfo['version'] as String?) ?? '0.1.0',
          daemonExe: launchSpec.executable,
          cwd: state.cwd,
          state: state,
          permissionPolicySpec: permissionHandler.policy.rawSpec,
        );
        if (resumedSuspendedStatus != null) {
          renderer.writeSuspendedSummary(resumedSuspendedStatus);
        }
      }

      var anyFailure = false;
      if (hasBatchSource) {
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
            if (failFast) {
              break;
            }
          }
          if (action.shouldQuit) {
            break;
          }
        }
      } else {
        if (_stdinHasTerminal && !quiet) {
          _out.writeln('Type a prompt or /help for commands (/quit to exit).');
          _out.write(state.formatReplPrompt());
        }
        while (!exitAfterShutdown) {
          final line = await stdinRouter!.readReplLine();
          if (line == null) {
            break;
          }
          final trimmed = line.trim();
          if (trimmed.isEmpty) {
            if (_stdinHasTerminal && !quiet) {
              _out.write(state.formatReplPrompt());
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
          if (_stdinHasTerminal && !quiet) {
            _out.write(state.formatReplPrompt());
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
      if ((failOnError || failFast) && anyFailure) {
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
          if (clean.isNotEmpty && !clean.startsWith('#')) {
            batchInputs.add(clean);
          }
        }
      } else {
        for (final line in const LineSplitter().convert(item)) {
          final clean = line.trim();
          if (clean.isNotEmpty && !clean.startsWith('#')) {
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
      if (!slashAction.sendAttachmentsOnly) {
        return slashAction;
      }
      return _dispatchTurn(
        '',
        peer: peer,
        state: state,
        renderer: renderer,
        permissionHandler: permissionHandler,
        slashCommands: slashCommands,
        stdinRouter: stdinRouter,
      );
    }

    return _dispatchTurn(
      trimmed,
      peer: peer,
      state: state,
      renderer: renderer,
      permissionHandler: permissionHandler,
      slashCommands: slashCommands,
      stdinRouter: stdinRouter,
    );
  }

  Future<CliLineAction> _dispatchTurn(
    String message, {
    required JsonRpcPeer peer,
    required CliSessionState state,
    required CliSessionRenderer renderer,
    required CliPermissionHandler permissionHandler,
    required CliSlashCommandHandler slashCommands,
    required StdinLineRouter? stdinRouter,
  }) async {
    if (state.targetKind == CliTargetKind.group) {
      return _dispatchGroupChatTurn(
        message,
        peer: peer,
        state: state,
        renderer: renderer,
        permissionHandler: permissionHandler,
        slashCommands: slashCommands,
        stdinRouter: stdinRouter,
      );
    }

    // Send 1:1 or Single Agent prompt turn
    renderer.resetTurnDisplay();
    state.turnActive = true;
    slashCommands.attachMidTurnHandler(stdinRouter);

    try {
      final imagePayload = await _buildImagePayload(state);
      final payloadError = imagePayload.error;
      if (payloadError != null) {
        renderer.finishTurnDisplay();
        _out.writeln('[Attach Error] $payloadError');
        return const CliLineAction(failed: true);
      }
      final blocks = <Map<String, dynamic>>[
        if (message.isNotEmpty)
          <String, dynamic>{
            'type': 'text',
            'text': message,
          },
        ...imagePayload.blocks,
      ];
      if (blocks.isEmpty) {
        renderer.finishTurnDisplay();
        _out.writeln(
          '[Attach Error] (EINVAL: EMPTY_MESSAGE) Message or image is required.',
        );
        return const CliLineAction(failed: true);
      }
      final raw = await peer.sendRequest('session/prompt', <String, dynamic>{
        'sessionId': state.sessionId,
        'prompt': blocks,
      });
      state.attachments.clear();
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

  /// Re-validates and encodes the pending CLI attachments right before sending
  /// ([D-006], [D-008]). Returns an empty block list when nothing is attached.
  Future<({List<Map<String, dynamic>> blocks, String? error})>
      _buildImagePayload(CliSessionState state) async {
    if (state.attachments.isEmpty) {
      return (blocks: const <Map<String, dynamic>>[], error: null);
    }
    final blocks = <Map<String, dynamic>>[];
    for (final attachment in state.attachments) {
      final path = attachment.path;
      if (FileSystemEntity.typeSync(path) != FileSystemEntityType.file) {
        return (
          blocks: const <Map<String, dynamic>>[],
          error: '(ENOENT: ATTACHMENT_CHANGED) Attached file is no longer available: $path',
        );
      }
      int actualLength;
      try {
        actualLength = File(path).lengthSync();
      } on FileSystemException {
        return (
          blocks: const <Map<String, dynamic>>[],
          error: '(EIO: FILE_UNREADABLE) Cannot read image file: $path',
        );
      }
      if (actualLength != attachment.byteLength) {
        return (
          blocks: const <Map<String, dynamic>>[],
          error:
              '(EINVAL: ATTACHMENT_CHANGED) Attached file changed since /attach (${attachment.byteLength} → $actualLength bytes): $path. Re-run /attach.',
        );
      }
      List<int> bytes;
      try {
        bytes = await File(path).readAsBytes();
      } on FileSystemException {
        return (
          blocks: const <Map<String, dynamic>>[],
          error: '(EIO: FILE_UNREADABLE) Cannot read image file: $path',
        );
      }
      blocks.add(<String, dynamic>{
        'type': 'image',
        'mimeType': attachment.mimeType,
        'data': base64Encode(bytes),
      });
    }
    return (blocks: blocks, error: null);
  }

  Future<CliLineAction> _dispatchGroupChatTurn(
    String message, {
    required JsonRpcPeer peer,
    required CliSessionState state,
    required CliSessionRenderer renderer,
    required CliPermissionHandler permissionHandler,
    required CliSlashCommandHandler slashCommands,
    required StdinLineRouter? stdinRouter,
  }) async {
    renderer.resetTurnDisplay();
    state.turnActive = true;
    state.groupTurnActive = true;
    slashCommands.attachMidTurnHandler(stdinRouter);

    try {
      final imagePayload = await _buildImagePayload(state);
      final payloadError = imagePayload.error;
      if (payloadError != null) {
        renderer.finishTurnDisplay();
        _out.writeln('[Attach Error] $payloadError');
        return const CliLineAction(failed: true);
      }
      final raw = await peer.sendRequest(
        '_fm_agent_os/group_chat_send',
        <String, dynamic>{
          if (state.sessionId != null) 'sessionId': state.sessionId,
          if (state.agentHomeDir != null) 'agentHomeDir': state.agentHomeDir,
          'cwd': state.cwd,
          'message': message,
          if (imagePayload.blocks.isNotEmpty)
            'images': <Map<String, dynamic>>[
              for (final b in imagePayload.blocks)
                <String, dynamic>{
                  'mimeType': b['mimeType'],
                  'data': b['data'],
                },
            ],
        },
      );
      state.attachments.clear();
      renderer.finishTurnDisplay();
      final map = cliAsStringMap(raw);

      if (!renderer.renderedAnyGroupBotOutputInTurn) {
        final appended = map['appendedEntries'];
        if (appended is List) {
          for (final item in appended) {
            final entry = cliAsStringMap(item);
            if (entry['kind'] == 'bot_message') {
              final pId = (entry['personaId'] as String?) ?? 'bot';
              final text = (entry['text'] as String?) ?? '';
              _out.writeln('[@$pId] $text');
            }
          }
        }
      }

      final stopReason = (map['stopReason'] as String?) ?? 'unknown';
      final speakers = map['speakers'] is List
          ? (map['speakers'] as List)
              .map((e) => e.toString())
              .toList(growable: false)
          : const <String>[];
      if (!state.quiet) {
        _out.writeln(
          '[Group Round] turns=${map['botTurnsExecuted'] ?? 0}/${map['maxBotTurns'] ?? 6} '
          'pass=${map['passCount'] ?? 0} '
          'stopReason=$stopReason '
          'speakers=[${speakers.join(', ')}]',
        );
      }
      return CliLineAction(failed: stopReason == 'error');
    } on JsonRpcException catch (e) {
      renderer.finishTurnDisplay();
      _out.writeln('[Group Chat Error ${e.code}] ${e.message}');
      return const CliLineAction(failed: true);
    } finally {
      state.groupTurnActive = false;
      state.turnActive = false;
      permissionHandler.clearPendingPermissionWait();
      stdinRouter?.setMidTurnCommandHandler(null);
    }
  }

  /// Offline `acp_cli_client context inspect` subcommand with strictly ZERO HTTP calls
  /// (`TA-05`, `E3-5`, `[D-1602]` §2.2).
  Future<int> _runContextInspectSubcommand(List<String> subArgs) async {
    final parser = ArgParser()
      ..addOption(
        'mode',
        defaultsTo: 'auto',
        help: 'CLI mode: auto | single | bot (defaults to auto).',
      )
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
        'Usage: acp_cli_client context inspect [--mode auto|single|bot] [--cwd <dir>] [--bot-home <dir>] [--persona <id>] [--model <id>] [--reasoning-effort <level>] [--json]',
      );
      _out.writeln(parser.usage);
      return 0;
    }

    final ResolvedWorkspaceMode resolved;
    try {
      resolved = WorkspaceModeResolver.resolve(
        rawMode: parsed.option('mode'),
        rawBotHome: parsed.option('bot-home'),
        rawCwd: parsed.option('cwd'),
        rawPersona: parsed.option('persona'),
      );
    } on FormatException catch (e) {
      _err.writeln(e.message);
      return 64;
    }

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

    final req = ContextInspectionRequest(
      cwd: resolved.cwd,
      agentHomeDir: resolved.botHome,
      personaId: resolved.personaId,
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
