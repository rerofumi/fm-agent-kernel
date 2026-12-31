import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_kanban/agent_kanban.dart'
    show KanbanRpcNotifications;
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:args/args.dart';

import '../server/service_profile_resolver.dart';
import 'cli_args_cursor.dart';
import 'cli_permission_and_stdin.dart';
import 'cli_session_renderer.dart';
import 'cli_slash_commands.dart';
import 'context_inspect_subcommand.dart';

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
    List<String> providerUrls = const <String>[],
    int? maxSteps,
    int? kanbanMaxSteps,
    int? maxSyscalls,
    List<String> skillsDirs = const <String>[],
    int? maxContextTokens,
    List<String> mcpServerArgs = const <String>[],
    List<String> profileArgs = const <String>[],
    bool noKanban = false,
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
      providerUrls: providerUrls,
      maxSteps: maxSteps,
      maxSyscalls: maxSyscalls,
      skillsDirs: skillsDirs,
      maxContextTokens: maxContextTokens,
      mcpServerArgs: mcpServerArgs,
      extraDaemonArgs: <String>[
        if (kanbanMaxSteps != null)
          ...<String>['--kanban-max-steps', '$kanbanMaxSteps'],
        if (profileArgs.isNotEmpty)
          ...profileArgs
        else if (noKanban)
          '--no-kanban',
      ],
      resolvedExecutableOverride: resolvedExecutableOverride,
      currentDirectoryOverride: currentDirectoryOverride,
      scriptUriOverride: scriptUriOverride,
    );
  }

  /// Extracts profile-related CLI arguments from [rawArgs] in their original
  /// left-to-right order (stopping at `--`) so `ServiceProfileResolver`'s
  /// last-write-wins semantics are preserved when forwarding to the child
  /// `agent_os_daemon` ([D-2601]).
  static List<String> extractProfileArgs(List<String> rawArgs) {
    final result = <String>[];
    for (var i = 0; i < rawArgs.length; i++) {
      final arg = rawArgs[i];
      if (arg == '--') {
        break;
      }
      if (arg == '--profile' ||
          arg == '--enable-service' ||
          arg == '--disable-service') {
        if (i + 1 < rawArgs.length) {
          result
            ..add(arg)
            ..add(rawArgs[++i]);
        }
        continue;
      }
      if (arg.startsWith('--profile=') ||
          arg.startsWith('--enable-service=') ||
          arg.startsWith('--disable-service=') ||
          arg == '--no-kanban') {
        result.add(arg);
      }
    }
    return result;
  }

  /// Builds the CLI [ArgParser] for `acp_cli_client`.
  static ArgParser buildArgParser() {
    final parser = ArgParser()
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
      ..addMultiOption(
        'provider-url',
        splitCommas: false,
        help:
            'Override provider base URL in <providerId>=<baseUrl> format (repeatable; passed to the daemon).',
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
            'Approval policy: interactive | decision | allow_once | allow_always | reject_once | <comma-seq/rules>.',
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
    ServiceProfileResolver.addProfileFlags(parser);
    return parser;
  }

  /// Runs `acp_cli_client` with [args] and returns the process exit code.
  Future<int> run(List<String> args) async {
    if (args.isNotEmpty && args[0] == 'context') {
      if (args.length >= 2 && args[1] == 'inspect') {
        return ContextInspectSubcommand(out: _out, err: _err)
            .run(args.sublist(2));
      }
      _err.writeln(
        'Usage: acp_cli_client context inspect [--mode auto|single|bot] [--cwd <dir>] [--bot-home <dir>] [--persona <id>] [--model <id>] [--reasoning-effort <level>] [--json] [--profile full|coding|core] [--enable-service <id>] [--disable-service <id>] [--no-kanban]',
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
        'Subcommands:\n  context inspect [--mode auto|single|bot] [--cwd <dir>] [--bot-home <dir>] [--persona <id>] [--model <id>] [--reasoning-effort <level>] [--json] [--profile full|coding|core] [--enable-service <id>] [--disable-service <id>] [--no-kanban]\n',
      );
      _out.writeln(parser.usage);
      return 0;
    }

    final ResolvedServiceProfile resolvedProfile;
    try {
      resolvedProfile = ServiceProfileResolver.resolveFromArgs(args);
    } on FormatException catch (e) {
      _err.writeln('Argument error: ${e.message}');
      return 64;
    }
    final isConferenceEnabled =
        resolvedProfile.enabledServiceIdSet.contains('conference');
    final profileArgs = extractProfileArgs(args);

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
      final fileRes = CliIoHelpers.readStrictUtf8File(trimmedPath);
      if (fileRes.text == null) {
        if (fileRes.errorReason == 'FILE_NOT_FOUND') {
          _err.writeln(
            'Invalid --batch-file: file does not exist or is not a regular file: ${fileRes.resolvedPath}',
          );
        } else if (fileRes.errorReason == 'INVALID_UTF8') {
          _err.writeln(
            'Invalid --batch-file: file is not valid UTF-8: ${fileRes.resolvedPath}',
          );
        } else {
          _err.writeln(
            'Invalid --batch-file: failed to read "${fileRes.resolvedPath}": ${fileRes.errorMessage}',
          );
        }
        return 64;
      }
      for (final line in const LineSplitter().convert(fileRes.text!)) {
        final clean = line.trim();
        if (clean.isNotEmpty && !clean.startsWith('#')) {
          batchInputs.add(clean);
        }
      }
    }
    batchInputs.addAll(_loadBatchInputs(rawBatchCommands));
    final hasBatchSource =
        rawBatchFiles.isNotEmpty || rawBatchCommands.isNotEmpty;

    final quiet = parsed.flag('quiet');
    final verbose = parsed.flag('verbose');
    final noKanban = parsed.flag('no-kanban');
    final failOnError = parsed.flag('fail-on-error');
    final failFast = parsed.flag('fail-fast');
    final useColor = _useAnsiColor && !parsed.flag('no-color');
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
      providerUrls: providerUrls,
      maxSteps: maxSteps,
      kanbanMaxSteps: kanbanMaxSteps,
      maxSyscalls: maxSyscalls,
      skillsDirs: skillsDirs,
      maxContextTokens: maxContextTokens,
      mcpServerArgs: mcpServerArgs,
      profileArgs: profileArgs,
      noKanban: noKanban,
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

    final needStdinReader = !hasBatchSource ||
        permissionPolicy.isInteractive ||
        permissionPolicy.isDecision;
    final stdinRouter =
        needStdinReader ? StdinLineRouter(_stdinStream ?? stdin) : null;

    final mcpServersWire =
        mcpServers.map((s) => s.toWireJson()).toList(growable: false);
    final state = CliSessionState(
      cliMode: resolved.cliMode,
      cwd: resolved.cwd,
      agentHomeDir: resolved.botHome,
      quiet: quiet,
      conferenceEnabled: isConferenceEnabled,
      targetKind: resolved.isBotMode
          ? ((resolved.personaId != null || !isConferenceEnabled)
              ? CliTargetKind.direct
              : CliTargetKind.group)
          : CliTargetKind.single,
      activeDirectPersonaId: resolved.isBotMode
          ? (resolved.personaId ?? (isConferenceEnabled ? null : 'default'))
          : null,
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
        case AcpNotifications.sessionUpdate:
          renderer.handleSessionUpdate(params, state);
        case AcpNotifications.permissionCancelled:
          permissionHandler.handlePermissionCancelled(params);
        case AcpNotifications.growthEvent:
          renderer.handleGrowthEvent(params, quiet: state.quiet);
        case KanbanRpcNotifications.boardEvent:
          renderer.handleBoardEvent(params, state);
        case AcpNotifications.sharedBoardEvent:
          renderer.handleSharedBoardEvent(params, state);
        case AcpNotifications.chatEvent:
          renderer.handleChatEvent(params, state);
        case AcpNotifications.personaEvent:
          renderer.handlePersonaEvent(params, state);
        case AcpNotifications.workspaceEvent:
          renderer.handleWorkspaceEvent(params, state);
        case AcpNotifications.teamEvent:
          renderer.handleTeamEvent(params, state);
        case '_fm_agent_os/auto_approval_event':
          renderer.handleAutoApprovalEvent(params, quiet: state.quiet);
      }
    };
    peer.onRequest = (method, params) async {
      if (method == AcpMethods.sessionRequestPermission) {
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
                    AcpMethods.groupChatCancel,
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
            peer.sendNotification(
              AcpNotifications.sessionCancel,
              <String, dynamic>{
                'sessionId': state.sessionId,
              },
            );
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
      final initRaw =
          await peer.sendRequest(AcpMethods.initialize, <String, dynamic>{
        'protocolVersion': 1,
        'clientInfo': <String, dynamic>{
          'name': 'acp_cli_client',
          'version': fmAgentOsVersion,
        },
        'clientCapabilities': const <String, dynamic>{},
      });
      final initMap = cliAsStringMap(initRaw);
      final agentInfo = cliAsStringMap(initMap['agentInfo']);

      // 2. ACP session/new or --resume-session status synchronization ([D-1603], [D-1613] §2.3)
      Map<String, dynamic>? resumedSuspendedStatus;
      if (resumeSessionId != null) {
        final statusRaw = await peer.sendRequest(
          AcpMethods.status,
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
          AcpMetaKeys.maxContextTokens: ?maxContextTokens,
          AcpMetaKeys.contextId: ?contextId,
        };
        final newRaw =
            await peer.sendRequest(AcpMethods.sessionNew, <String, dynamic>{
          'cwd': resolved.cwd,
          'mcpServers': mcpServersWire,
          if (newMeta.isNotEmpty) '_meta': newMeta,
        });
        final newMap = cliAsStringMap(newRaw);
        state.sessionId = newMap['sessionId'] as String?;
        state.updateConfigOptions(newMap['configOptions']);
        final respMeta = cliAsStringMap(newMap['_meta']);
        state.updateJjMeta(cliAsStringMap(respMeta[AcpMetaKeys.jj]));

        if (startupModel != null && startupModel.trim().isNotEmpty) {
          final cfgRaw = await peer.sendRequest(
            AcpMethods.sessionSetConfigOption,
            <String, dynamic>{
              'sessionId': state.sessionId,
              'configId': AcpConfigOptionIds.model,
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
            AcpMetaKeys.agentHomeDir: resolved.botHome,
          AcpMetaKeys.personaId: initPersona,
          AcpMetaKeys.contextId: initContext,
          AcpMetaKeys.maxContextTokens: ?maxContextTokens,
        };
        final newRaw =
            await peer.sendRequest(AcpMethods.sessionNew, <String, dynamic>{
          'cwd': resolved.cwd,
          'mcpServers': mcpServersWire,
          '_meta': newMeta,
        });
        final newMap = cliAsStringMap(newRaw);
        final newSessionId = (newMap['sessionId'] as String?) ?? '';
        final respMeta = cliAsStringMap(newMap['_meta']);
        final rootsMeta = cliAsStringMap(respMeta[AcpMetaKeys.executionRoots]);
        final sessionKeyMeta = cliAsStringMap(respMeta[AcpMetaKeys.sessionKey]);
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
        if (resolved.personaId == null && isConferenceEnabled) {
          state.registerDirectSession(entry);
          state.activateGroupTarget();
        } else {
          state.activateDirectEntry(entry);
        }
        state.updateConfigOptions(newMap['configOptions']);
        state.updateJjMeta(cliAsStringMap(respMeta[AcpMetaKeys.jj]));
      }

      if (permissionPolicy.isDecision) {
        try {
          await peer.sendRequest(
            AcpMethods.autoApprovalSetMode,
            <String, dynamic>{
              'mode': 'decision',
              'cwd': state.cwd,
              if (state.agentHomeDir != null)
                'agentHomeDir': state.agentHomeDir,
            },
          );
        } on JsonRpcException catch (e) {
          _err.writeln(
            '[Permission Warning] Failed to enable decision approval mode (${e.message}); falling back to interactive human approval.',
          );
        }
      }

      if (!quiet) {
        renderer.printBanner(
          agentName: (agentInfo['name'] as String?) ?? 'fm-agent-os',
          agentVersion: (agentInfo['version'] as String?) ?? fmAgentOsVersion,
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
            slashCommands: slashCommands,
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
            slashCommands: slashCommands,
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
    required CliSlashCommandHandler slashCommands,
  }) async {
    final trimmed = line.trim();
    final slashAction = await slashCommands.tryHandle(trimmed);
    if (slashAction != null) {
      if (!slashAction.sendAttachmentsOnly) {
        return slashAction;
      }
      return slashCommands.turnExecutor.executePromptTurn('');
    }

    return slashCommands.turnExecutor.executePromptTurn(trimmed);
  }
}
