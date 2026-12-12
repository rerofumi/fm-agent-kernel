import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_acp/agent_acp.dart';
import 'package:agent_acp/src/cli/cli_permission_and_stdin.dart';
import 'package:agent_acp/src/cli/cli_session_renderer.dart';
import 'package:agent_acp/src/cli/cli_slash_commands.dart';
import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/acp_test_support.dart';

/// Mock daemon for testing unknown `/` fail-closed, `/rpc`, `/diff`, `/reflect`,
/// `/answer` mid-turn control, and `--fail-fast` / `--batch-file` / `--quiet`.
const String _mockFoundationDaemonSource = r'''
import 'dart:async';
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  var promptCount = 0;
  var groupSendCount = 0;
  final recordedCalls = <Map<String, dynamic>>[];
  Completer<void>? answerResumeCompleter;

  void sendFrame(Map<String, dynamic> frame) {
    stdout.writeln(jsonEncode(frame));
  }

  await for (final line
      in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    if (line.trim().isEmpty) continue;
    final msg = jsonDecode(line) as Map<String, dynamic>;
    final method = msg['method'] as String?;
    final id = msg['id'];
    final params = msg['params'] is Map
        ? Map<String, dynamic>.from(msg['params'] as Map)
        : <String, dynamic>{};

    if (method == null) continue;
    recordedCalls.add({'method': method, 'params': params});

    if (id == null) {
      if (method == 'session/cancel' &&
          answerResumeCompleter != null &&
          !answerResumeCompleter!.isCompleted) {
        answerResumeCompleter!.complete();
      }
      continue;
    }

    switch (method) {
      case 'initialize':
        sendFrame({
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'protocolVersion': 1,
            'agentInfo': {'name': 'mock_foundation_daemon', 'version': '0.1.0'},
          },
        });

      case 'session/new':
        final meta = params['_meta'] is Map
            ? Map<String, dynamic>.from(params['_meta'] as Map)
            : <String, dynamic>{};
        final personaId = (meta['fm_agent_os/personaId'] as String?) ?? 'default';
        sendFrame({
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'sessionId': 'sess_fnd_$personaId',
            'configOptions': [
              {
                'id': 'model',
                'currentValue': 'mock/model-1',
                'options': [
                  {'value': 'mock/model-1', 'name': 'Model 1'},
                ],
              },
            ],
            '_meta': {
              'fm_agent_os/executionRoots': {
                'personaId': personaId,
                if (meta['fm_agent_os/agentHomeDir'] != null)
                  'agentHomeDir': meta['fm_agent_os/agentHomeDir'],
                'targetWorkspaceDir': params['cwd'],
              },
              'fm_agent_os/sessionKey': {
                'personaId': personaId,
                'contextId': 'chat:direct:$personaId',
              },
            },
          },
        });

      case '_fm_agent_os/persona_inspect':
        sendFrame({
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'personaId': params['personaId'] ?? 'reviewer',
          },
        });

      case 'session/prompt':
        promptCount += 1;
        sendFrame({
          'jsonrpc': '2.0',
          'id': id,
          'result': {'stopReason': 'end_turn'},
        });

      case '_fm_agent_os/group_chat_send':
        groupSendCount += 1;
        sendFrame({
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'ok': true,
            'botTurnsExecuted': 1,
            'maxBotTurns': 6,
            'passCount': 0,
            'stopReason': 'single_participant_completed',
            'speakers': ['default'],
            'appendedEntries': [],
          },
        });

      case '_fm_agent_os/stack_list':
        sendFrame({
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'tasks': [
              {'taskId': 'task_a', 'title': 'Task A', 'state': 'active'},
            ],
          },
        });

      case '_fm_agent_os/jj_diff':
        final taskId = params['taskId'];
        final rev = params['rev'];
        sendFrame({
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'rev': taskId != null ? 'task:$taskId' : (rev ?? '@'),
            'hasConflicts': false,
            'diff': 'diff_payload(${taskId != null ? 'taskId=$taskId' : 'rev=${rev ?? '@'}'})',
          },
        });

      case '_fm_agent_os/reflect':
        sendFrame({
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'jobId': 'job_ref_1',
            'status': 'completed',
            'action': params['personaId'] != null
                ? 'persona:${params['personaId']}:hasSession=${params.containsKey('sessionId')}:wait=${params['wait']}'
                : 'session:${params['sessionId']}:wait=${params['wait']}',
            'mutatedSkills': [],
            'workspaceCleanedUp': true,
          },
        });

      case '_fm_agent_os/signal':
        sendFrame({
          'jsonrpc': '2.0',
          'id': id,
          'result': {'ok': true, 'signal': params['signal']},
        });

      case '_fm_agent_os/session_resume':
        answerResumeCompleter = Completer<void>();
        sendFrame({
          'jsonrpc': '2.0',
          'method': 'session/update',
          'params': {
            'sessionId': params['sessionId'],
            'update': {
              'sessionUpdate': 'agent_message_chunk',
              'content': {'type': 'text', 'text': 'Resumed turn waiting...'},
            },
          },
        });
        unawaited(
          answerResumeCompleter!.future.then((_) {
            sendFrame({
              'jsonrpc': '2.0',
              'id': id,
              'result': {
                'sessionId': params['sessionId'],
                'stopReason': 'cancelled',
                '_meta': {
                  'fm_agent_os/turnSummary': {'ok': false},
                },
              },
            });
          }),
        );

      case '_fm_agent_os/board_list':
        sendFrame({
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'echoCwd': params['cwd'],
            'cards': [],
          },
        });

      case '_fm_agent_os/mock_trace':
        sendFrame({
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'promptCount': promptCount,
            'groupSendCount': groupSendCount,
            'calls': recordedCalls,
          },
        });

      default:
        sendFrame({
          'jsonrpc': '2.0',
          'id': id,
          'error': {
            'code': -32601,
            'message': 'Method not found: $method',
          },
        });
    }
  }
}
''';

void main() {
  group('CLI Foundation Fixes, Unknown / Fail-Closed, /rpc, and Batch Options [WP-4]', () {
    late Directory tempRoot;
    late Directory singleRepoDir;
    late Directory botHomeDir;
    late File mockDaemonScript;

    ProcessResult runJjSync(Directory dir, List<String> args) {
      return Process.runSync(
        'jj',
        <String>['--no-pager', ...args],
        workingDirectory: dir.path,
        runInShell: false,
        environment: JjDriver.buildNonInteractiveEnvironment(),
      );
    }

    DaemonLaunchSpec mockDaemonSpec(DaemonLaunchSpec _) {
      return DaemonLaunchSpec(
        executable: Platform.resolvedExecutable,
        arguments: <String>['run', mockDaemonScript.path],
      );
    }

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp4_foundation_');
      singleRepoDir = Directory(p.join(tempRoot.path, 'single_repo'))
        ..createSync(recursive: true);
      botHomeDir = Directory(p.join(tempRoot.path, 'bot_home'))
        ..createSync(recursive: true);

      for (final dir in <Directory>[singleRepoDir, botHomeDir]) {
        expect(
          runJjSync(dir, <String>['git', 'init', '--colocate']).exitCode,
          equals(0),
        );
        runJjSync(
          dir,
          <String>['config', 'set', '--repo', 'user.name', 'WP4 Tester'],
        );
        runJjSync(
          dir,
          <String>['config', 'set', '--repo', 'user.email', 'wp4@example.com'],
        );
      }
      File(p.join(botHomeDir.path, 'SOUL.md'))
          .writeAsStringSync('# Default Bot\n');
      final reviewerDir = Directory(
        p.join(botHomeDir.path, 'profiles', 'reviewer'),
      )..createSync(recursive: true);
      File(p.join(reviewerDir.path, 'profile.yaml')).writeAsStringSync('''
display_name: Reviewer
preferred_model: local-ollama/gemma4:12b
''');
      File(p.join(reviewerDir.path, 'SOUL.md'))
          .writeAsStringSync('# Reviewer\n');
      runJjSync(botHomeDir, <String>['describe', '-m', 'init bot']);
      runJjSync(botHomeDir, <String>['new', '-m', 'wip']);

      mockDaemonScript =
          File(p.join(tempRoot.path, 'mock_foundation_daemon.dart'))
            ..writeAsStringSync(_mockFoundationDaemonSource);
    });

    tearDown(() async {
      await safeDeleteDir(tempRoot);
    });

    test(
      'REQ-06 (1): Unknown / commands fail closed with 0 LLM requests in Single, Bot group, and Bot 1:1 modes',
      () async {
        // 1. Single mode
        final singleOut = StringBuffer();
        final singleCode = await AcpCliRunner(
          out: singleOut,
          err: StringBuffer(),
          stdinStream: const Stream<List<int>>.empty(),
          useAnsiColor: false,
          stdinHasTerminal: false,
          daemonLaunchOverride: mockDaemonSpec,
        ).run(<String>[
          '--cwd',
          singleRepoDir.path,
          '--fail-on-error',
          '--batch-commands',
          '/borad list\n/unknown_cmd arg\n/rpc mock_trace\n/quit',
        ]);
        expect(singleCode, equals(1));
        expect(
          singleOut.toString(),
          contains('[Command Error] Unknown slash command "/borad"'),
        );
        expect(
          singleOut.toString(),
          contains('[Command Error] Unknown slash command "/unknown_cmd"'),
        );
        expect(singleOut.toString(), contains('"promptCount": 0'));

        // 2. Bot group + Bot 1:1 mode
        final botOut = StringBuffer();
        final botCode = await AcpCliRunner(
          out: botOut,
          err: StringBuffer(),
          stdinStream: const Stream<List<int>>.empty(),
          useAnsiColor: false,
          stdinHasTerminal: false,
          daemonLaunchOverride: mockDaemonSpec,
        ).run(<String>[
          '--bot-home',
          botHomeDir.path,
          '--fail-on-error',
          '--batch-commands',
          '/borad\n/use @reviewer\n/kanbna list\n/rpc mock_trace\n/quit',
        ]);
        expect(botCode, equals(1));
        expect(
          botOut.toString(),
          contains('[Command Error] Unknown slash command "/borad"'),
        );
        expect(
          botOut.toString(),
          contains('[Command Error] Unknown slash command "/kanbna"'),
        );
        expect(botOut.toString(), contains('"promptCount": 0'));
        expect(botOut.toString(), contains('"groupSendCount": 0'));
      },
    );

    test(
      'REQ-06 (2): /rpc shorthand, raw unquoted JSON, --file, non-object pre-validation, -32601, and D-2 timeout zero-retry',
      () async {
        final paramsFile = File(p.join(tempRoot.path, 'rpc_params.json'))
          ..writeAsStringSync('{"cwd":"E:\\\\from_file"}');
        final badUtf8File = File(p.join(tempRoot.path, 'bad_utf8.json'))
          ..writeAsBytesSync(const <int>[0xFF, 0xFE, 0xC3, 0x28]);

        final outBuf = StringBuffer();
        final code = await AcpCliRunner(
          out: outBuf,
          err: StringBuffer(),
          stdinStream: const Stream<List<int>>.empty(),
          useAnsiColor: false,
          stdinHasTerminal: false,
          daemonLaunchOverride: mockDaemonSpec,
        ).run(<String>[
          '--cwd',
          singleRepoDir.path,
          '--batch-commands',
          '/rpc board_list {"cwd":"E:\\\\repo"}\n'
              '/rpc _fm_agent_os/board_list --file "${paramsFile.path}"\n'
              '/rpc status [1,2]\n'
              '/rpc board_list --file "${badUtf8File.path}"\n'
              '/rpc nonexistent_method\n'
              '/quit',
        ]);
        expect(code, equals(0), reason: 'stdout:\n$outBuf');
        final text = outBuf.toString();
        expect(text, contains('"echoCwd": "E:\\\\repo"'));
        expect(text, contains('"echoCwd": "E:\\\\from_file"'));
        expect(
          text,
          contains('[RPC Error] Params must be a valid JSON object'),
        );
        expect(text, contains('INVALID_UTF8'));
        expect(text, contains('[RPC Error] code=-32601'));

        // D-2 timeout zero-retry verification using in-memory delayed JsonRpcPeer.
        final c2s = StreamController<List<int>>();
        final s2c = StreamController<List<int>>();
        final outSink = IOSink(c2s.sink);
        final peer = JsonRpcPeer(input: s2c.stream, output: outSink);
        addTearDown(() async {
          await peer.close(closeOutput: true);
          await c2s.close();
          await s2c.close();
        });

        var receivedRequests = 0;
        final sub = c2s.stream
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen((line) {
          if (line.trim().isEmpty) return;
          receivedRequests += 1;
          // Intentionally never reply to trigger client timeout.
        });
        addTearDown(sub.cancel);

        final rpcOut = StringBuffer();
        final state = CliSessionState(
          cliMode: ResolvedCliMode.single,
          cwd: singleRepoDir.path,
        );
        final renderer = CliSessionRenderer(out: rpcOut, useColor: false);
        final handler = CliSlashCommandHandler(
          out: rpcOut,
          peer: peer,
          state: state,
          renderer: renderer,
          permissionHandler: CliPermissionHandler(
            out: rpcOut,
            policy: CliPermissionPolicy.parse('allow_once'),
            renderer: renderer,
          ),
        );

        final action = await handler.tryHandle(
          '/rpc slow_op {"k":"v"} --timeout-ms 80',
        );
        expect(action, isNotNull);
        expect(action!.failed, isTrue);
        expect(rpcOut.toString(), contains('TIMEOUT: UNKNOWN_OUTCOME'));
        // Allow any stray retry frames to flush if a bug existed.
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(
          receivedRequests,
          equals(1),
          reason: 'D-2: /rpc must send strictly 1 request and NEVER auto-retry',
        );
      },
    );

    test(
      'REQ-06 (3a)(3b): /diff hybrid resolution and /reflect argument validation & --persona sessionId omission',
      () async {
        final outBuf = StringBuffer();
        final code = await AcpCliRunner(
          out: outBuf,
          err: StringBuffer(),
          stdinStream: const Stream<List<int>>.empty(),
          useAnsiColor: false,
          stdinHasTerminal: false,
          daemonLaunchOverride: mockDaemonSpec,
        ).run(<String>[
          '--bot-home',
          botHomeDir.path,
          '--batch-commands',
          '/diff @-\n'
              '/diff --rev main..@\n'
              '/diff --task task_a\n'
              '/diff task_a\n'
              '/diff kxyz1234\n'
              '/diff --rev @- --task task_a\n'
              '/reflect\n'
              '/reflect wait\n'
              '/reflect --no-wait\n'
              '/reflect --persona @reviewer --no-wait\n'
              '/reflect bogus\n'
              '/reflect wait --no-wait\n'
              '/quit',
        ]);
        expect(code, equals(0), reason: 'stdout:\n$outBuf');
        final text = outBuf.toString();

        // /diff assertions
        expect(text, contains('diff_payload(rev=@-)'));
        expect(text, contains('diff_payload(rev=main..@)'));
        expect(
          RegExp(r'diff_payload\(taskId=task_a\)').allMatches(text).length,
          equals(2),
          reason: 'Both --task task_a and positional task_a resolve to taskId',
        );
        expect(text, contains('diff_payload(rev=kxyz1234)'));
        expect(text, contains('[Diff Error] Usage:'));

        // /reflect assertions
        expect(text, contains('action=session:sess_fnd_default:wait=true'));
        expect(text, contains('action=session:sess_fnd_default:wait=false'));
        expect(
          text,
          contains('action=persona:reviewer:hasSession=false:wait=false'),
          reason: '--persona must omit sessionId per ContextGrowthRpcHandlers.onReflect',
        );
        expect(text, contains('[Reflect Error] Usage:'));
        expect(text, contains('[Reflect Error] Cannot combine wait/--wait'));
      },
    );

    test(
      'REQ-06 (3c): --resume-session restores saved Bot session from cold daemon, syncs banner, and exits 1 on missing ID or --mode single conflict',
      () async {
        final mockHttp = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        mockHttp.listen((req) async {
          req.response.headers.contentType = ContentType.json;
          if (req.uri.path.endsWith('/models')) {
            req.response.write(
              jsonEncode(<String, dynamic>{
                'data': <Map<String, dynamic>>[
                  <String, dynamic>{'id': 'gemma4:12b'},
                ],
              }),
            );
          } else {
            req.response.statusCode = 404;
            req.response.write('{}');
          }
          await req.response.close();
        });
        addTearDown(() => mockHttp.close(force: true));

        // 1. Create a real Bot session and persist its snapshot on disk via real daemon.
        final createOut = StringBuffer();
        final createCode = await AcpCliRunner(
          out: createOut,
          err: StringBuffer(),
          stdinStream: const Stream<List<int>>.empty(),
          useAnsiColor: false,
          stdinHasTerminal: false,
        ).run(<String>[
          '--bot-home',
          botHomeDir.path,
          '--persona',
          'reviewer',
          '--ollama-url',
          'http://127.0.0.1:${mockHttp.port}/v1',
          '--batch-commands',
          '/status\n/quit',
        ]);
        expect(createCode, equals(0), reason: 'stdout:\n$createOut');
        final sessMatch =
            RegExp(r'Session ID : (\S+)').firstMatch(createOut.toString());
        expect(sessMatch, isNotNull, reason: 'stdout:\n$createOut');
        final savedSessionId = sessMatch!.group(1)!;

        // 2. Cold daemon launch with --resume-session restores Bot mode, @reviewer target, model, and jj Head!
        final resumeOut = StringBuffer();
        final resumeErr = StringBuffer();
        final resumeCode = await AcpCliRunner(
          out: resumeOut,
          err: resumeErr,
          stdinStream: const Stream<List<int>>.empty(),
          useAnsiColor: false,
          stdinHasTerminal: false,
        ).run(<String>[
          '--bot-home',
          botHomeDir.path,
          '--resume-session',
          savedSessionId,
          '--ollama-url',
          'http://127.0.0.1:${mockHttp.port}/v1',
          '--batch-commands',
          '/quit',
        ]);
        expect(
          resumeCode,
          equals(0),
          reason: 'stdout:\n$resumeOut\nstderr:\n$resumeErr',
        );
        expect(resumeOut.toString(), contains('Mode       : bot (mode_b)'));
        expect(
          resumeOut.toString(),
          contains('Target     : @reviewer (chat:direct:reviewer)'),
        );
        expect(resumeOut.toString(), contains('Session ID : $savedSessionId'));
        expect(
          resumeOut.toString(),
          contains('Model      : local-ollama/gemma4:12b'),
        );

        // 3. Nonexistent --resume-session returns exit 1.
        final missingErr = StringBuffer();
        final missingCode = await AcpCliRunner(
          out: StringBuffer(),
          err: missingErr,
          stdinStream: const Stream<List<int>>.empty(),
          useAnsiColor: false,
          stdinHasTerminal: false,
        ).run(<String>[
          '--bot-home',
          botHomeDir.path,
          '--resume-session',
          'sess_does_not_exist_999',
          '--ollama-url',
          'http://127.0.0.1:${mockHttp.port}/v1',
          '--batch-commands',
          '/quit',
        ]);
        expect(missingCode, equals(1));
        expect(missingErr.toString(), contains('[ACP Error'));
      },
    );

    test(
      'REQ-06 (3d): /answer resumed turn supports mid-turn /pause, /resume, and /cancel',
      () async {
        final outBuf = StringBuffer();
        final errBuf = StringBuffer();
        final stdinCtrl = StreamController<List<int>>();

        Future<void> waitForOut(String needle) async {
          for (var i = 0; i < 120; i++) {
            if (outBuf.toString().contains(needle)) return;
            await Future<void>.delayed(const Duration(milliseconds: 25));
          }
          fail('Timed out waiting for "$needle" in:\n$outBuf\nstderr:\n$errBuf');
        }

        final runFuture = AcpCliRunner(
          out: outBuf,
          err: errBuf,
          stdinStream: stdinCtrl.stream,
          useAnsiColor: false,
          stdinHasTerminal: false,
          daemonLaunchOverride: mockDaemonSpec,
        ).run(<String>[
          '--cwd',
          singleRepoDir.path,
          '--permission-policy',
          'allow_once',
        ]);

        await waitForOut('=== FM Agent OS (束石 / Tsuka-Ishi) — ACP CLI Client ===');

        stdinCtrl.add(utf8.encode('/answer proceed with plan\n'));
        await waitForOut('Resumed turn waiting...');

        // Mid-turn /pause, /resume, and /cancel must all work during /answer!
        stdinCtrl.add(utf8.encode('/pause\n'));
        await waitForOut('[Signal] Sent SIGSTOP.');

        stdinCtrl.add(utf8.encode('/resume keep going\n'));
        await waitForOut('[Signal] Sent SIGCONT.');

        stdinCtrl.add(utf8.encode('/cancel\n'));
        await waitForOut('[Cancel] Sent session/cancel.');
        await waitForOut('[Turn ended: stopReason=cancelled]');

        stdinCtrl.add(utf8.encode('/quit\n'));
        await stdinCtrl.close();

        final code = await runFuture;
        expect(code, equals(0), reason: 'stderr:\n$errBuf\nstdout:\n$outBuf');
      },
    );

    test(
      'REQ-06 (4): --quiet, --fail-fast, --batch-file (# comments + exit 64), and --kanban-max-steps validation & daemon forwarding',
      () async {
        // 1. --batch-file validation errors & --kanban-max-steps range errors fail closed with exit 64 BEFORE daemon launch.
        var launchAttempts = 0;
        DaemonLaunchSpec countingOverride(DaemonLaunchSpec spec) {
          launchAttempts += 1;
          return mockDaemonSpec(spec);
        }

        final badUtf8Batch = File(p.join(tempRoot.path, 'bad_batch.txt'))
          ..writeAsBytesSync(const <int>[0xFF, 0xFE, 0xC3, 0x28]);

        final badStartupCases = <List<String>>[
          <String>[
            '--cwd',
            singleRepoDir.path,
            '--batch-file',
            p.join(tempRoot.path, 'missing_batch.txt'),
          ],
          <String>['--cwd', singleRepoDir.path, '--batch-file', tempRoot.path],
          <String>[
            '--cwd',
            singleRepoDir.path,
            '--batch-file',
            badUtf8Batch.path,
          ],
          <String>[
            '--cwd',
            singleRepoDir.path,
            '--kanban-max-steps',
            '0',
          ],
          <String>[
            '--cwd',
            singleRepoDir.path,
            '--kanban-max-steps',
            '1001',
          ],
          <String>[
            '--cwd',
            singleRepoDir.path,
            '--kanban-max-steps',
            'abc',
          ],
        ];
        for (final args in badStartupCases) {
          final errBuf = StringBuffer();
          final code = await AcpCliRunner(
            out: StringBuffer(),
            err: errBuf,
            useAnsiColor: false,
            stdinHasTerminal: false,
            daemonLaunchOverride: countingOverride,
          ).run(args);
          expect(code, equals(64), reason: 'args=$args stderr=$errBuf');
          expect(errBuf.toString().trim(), isNotEmpty);
        }
        expect(launchAttempts, equals(0));

        // 2. --batch-file skips # comments, --quiet suppresses banner, and --fail-fast stops BEFORE line 3 with exit 1!
        final batchFile = File(p.join(tempRoot.path, 'script.batch'))
          ..writeAsStringSync('''
# Leading comment line
   # Indented comment line

/help
/unknown_fail_fast_cmd
/rpc mock_trace
''');

        final ffOut = StringBuffer();
        final ffCode = await AcpCliRunner(
          out: ffOut,
          err: StringBuffer(),
          stdinStream: const Stream<List<int>>.empty(),
          useAnsiColor: false,
          stdinHasTerminal: false,
          daemonLaunchOverride: mockDaemonSpec,
        ).run(<String>[
          '--cwd',
          singleRepoDir.path,
          '--quiet',
          '--fail-fast',
          '--batch-file',
          batchFile.path,
        ]);
        expect(ffCode, equals(1), reason: 'stdout:\n$ffOut');
        final ffText = ffOut.toString();
        expect(ffText, isNot(contains('=== FM Agent OS')));
        expect(ffText, contains('[Single Agent Mode (mode_a) Commands]'));
        expect(
          ffText,
          contains('[Command Error] Unknown slash command "/unknown_fail_fast_cmd"'),
        );
        expect(
          ffText,
          isNot(contains('promptCount')),
          reason: '--fail-fast must stop before executing /rpc mock_trace on line 3',
        );

        // 3. Valid --kanban-max-steps 25 is forwarded to real daemon and reflected in runtime_settings_get.
        final mockHttp = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        mockHttp.listen((req) async {
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode(<String, dynamic>{'data': const <Object>[]}));
          await req.response.close();
        });
        addTearDown(() => mockHttp.close(force: true));

        final kmOut = StringBuffer();
        final kmErr = StringBuffer();
        final kmCode = await AcpCliRunner(
          out: kmOut,
          err: kmErr,
          stdinStream: const Stream<List<int>>.empty(),
          useAnsiColor: false,
          stdinHasTerminal: false,
        ).run(<String>[
          '--cwd',
          singleRepoDir.path,
          '--quiet',
          '--kanban-max-steps',
          '25',
          '--ollama-url',
          'http://127.0.0.1:${mockHttp.port}/v1',
          '--batch-commands',
          '/rpc runtime_settings_get\n/quit',
        ]);
        expect(kmCode, equals(0), reason: 'stdout:\n$kmOut\nstderr:\n$kmErr');
        expect(kmOut.toString(), contains('"kanbanMaxStepsPerTurn": 25'));
      },
    );
  });
}
