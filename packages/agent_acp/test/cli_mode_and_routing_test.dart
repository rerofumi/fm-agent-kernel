import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_acp/agent_acp.dart';
import 'package:agent_acp/src/cli/cli_session_renderer.dart';
import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/acp_test_support.dart';

/// Lightweight mock ACP daemon script supporting Single mode, Bot mode (`group_chat_send`,
/// `group_chat_cancel`, `persona_inspect`, `session/new`, `session/prompt`,
/// `board_list`, `shared_board_save`, `shared_board_get`, and all 9 async notifications).
const String _mockModeAndRoutingDaemonSource = r'''
import 'dart:async';
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  var sessionSeq = 0;
  var promptCount = 0;
  var groupSendCount = 0;
  var groupCancelCount = 0;
  Completer<void>? activeGroupCancel;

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
    if (id == null) {
      continue;
    }

    switch (method) {
      case 'initialize':
        sendFrame({
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'protocolVersion': 1,
            'agentInfo': {'name': 'mock_routing_daemon', 'version': '0.1.0'},
          },
        });

      case 'session/new':
        sessionSeq += 1;
        final meta = params['_meta'] is Map
            ? Map<String, dynamic>.from(params['_meta'] as Map)
            : <String, dynamic>{};
        final personaId = (meta['fm_agent_os/personaId'] as String?) ?? 'default';
        final contextId =
            (meta['fm_agent_os/contextId'] as String?) ?? 'chat:direct:$personaId';
        final sessId = 'sess_${personaId}_$sessionSeq';
        sendFrame({
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'sessionId': sessId,
            'configOptions': [
              {
                'id': 'model',
                'currentValue': 'mock/$personaId-model',
                'options': [
                  {'value': 'mock/$personaId-model', 'name': '$personaId Model'},
                ],
              },
              {
                'id': 'reasoning_effort',
                'currentValue': 'default',
                'options': [
                  {'value': 'default', 'name': 'Default (Provider)'},
                  {'value': 'high', 'name': 'High'},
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
                'contextId': contextId,
              },
              'fm_agent_os/jj': {
                'jjChangeId': 'chg_init_$sessionSeq',
                'jjOpId': 'op_init_$sessionSeq',
                'txState': 'readOnly',
              },
            },
          },
        });

      case '_fm_agent_os/persona_inspect':
        final pId = (params['personaId'] as String?) ?? '';
        if (pId == 'default' || pId == 'reviewer') {
          sendFrame({
            'jsonrpc': '2.0',
            'id': id,
            'result': {
              'personaId': pId,
              'agentHomeDir': params['agentHomeDir'],
              'manifest': {'displayName': pId},
              'effectiveModel': 'mock/$pId-model',
              'modelResolutionReason': 'preferred_model',
              'reasoningEffortResolution': {'requestedEffort': 'default'},
              'files': {},
              'personalSkills': [],
              'sharedSkills': [],
            },
          });
        } else {
          sendFrame({
            'jsonrpc': '2.0',
            'id': id,
            'error': {
              'code': -32602,
              'message': 'ENOENT: PERSONA_NOT_FOUND "$pId"',
              'data': {'code': 'ENOENT', 'reason': 'PERSONA_NOT_FOUND'},
            },
          });
        }

      case 'session/prompt':
        promptCount += 1;
        final sessId = params['sessionId'] as String? ?? 'unknown';
        final promptList = params['prompt'] as List? ?? const [];
        final text = promptList.isNotEmpty && promptList.first is Map
            ? ((promptList.first as Map)['text'] as String? ?? '')
            : '';
        sendFrame({
          'jsonrpc': '2.0',
          'method': 'session/update',
          'params': {
            'sessionId': sessId,
            'update': {
              'sessionUpdate': 'agent_message_chunk',
              'content': {'type': 'text', 'text': 'DirectReply($sessId): $text'},
            },
          },
        });
        sendFrame({
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'stopReason': 'end_turn',
            '_meta': {
              'fm_agent_os/turnSummary': {
                'ok': true,
                'totalTokensUsed': promptCount * 10,
              },
            },
          },
        });

      case '_fm_agent_os/group_chat_send':
        groupSendCount += 1;
        final text = (params['message'] as String?) ?? '';
        if (text == 'WAIT_FOR_CANCEL') {
          activeGroupCancel = Completer<void>();
          sendFrame({
            'jsonrpc': '2.0',
            'method': '_fm_agent_os/chat_event',
            'params': {
              'eventKind': 'speaking_state',
              'personaId': 'default',
              'activity': 'speaking',
              'botTurnCount': 1,
              'maxBotTurns': 9,
            },
          });
          unawaited(
            activeGroupCancel!.future.then((_) {
              sendFrame({
                'jsonrpc': '2.0',
                'id': id,
                'result': {
                  'ok': true,
                  'botTurnsExecuted': 1,
                  'maxBotTurns': 6,
                  'passCount': 0,
                  'stopReason': 'cancelled',
                  'speakers': ['default'],
                  'appendedEntries': [],
                },
              });
            }),
          );
        } else if (text == 'FALLBACK_ONLY') {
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
              'appendedEntries': [
                {
                  'kind': 'bot_message',
                  'personaId': 'default',
                  'text': 'Fallback group answer',
                },
              ],
            },
          });
        } else {
          // Emit full realistic stream + chat_event sequence to verify deduplication.
          sendFrame({
            'jsonrpc': '2.0',
            'method': '_fm_agent_os/chat_event',
            'params': {
              'eventKind': 'message_appended',
              'entry': {'kind': 'user_message', 'text': text},
            },
          });
          sendFrame({
            'jsonrpc': '2.0',
            'method': '_fm_agent_os/chat_event',
            'params': {
              'eventKind': 'speaking_state',
              'personaId': 'default',
              'activity': 'speaking',
              'botTurnCount': 1,
              'maxBotTurns': 6,
            },
          });
          sendFrame({
            'jsonrpc': '2.0',
            'method': 'session/update',
            'params': {
              'sessionId': params['sessionId'],
              'update': {
                'sessionUpdate': 'agent_thought_chunk',
                'content': {'type': 'text', 'text': 'Planning reply'},
                '_meta': {
                  'fm_agent_os/actor': {
                    'personaId': 'default',
                    'contextId': 'chat:group',
                  },
                },
              },
            },
          });
          sendFrame({
            'jsonrpc': '2.0',
            'method': 'session/update',
            'params': {
              'sessionId': params['sessionId'],
              'update': {
                'sessionUpdate': 'agent_message_chunk',
                'content': {'type': 'text', 'text': 'Hello from default'},
                '_meta': {
                  'fm_agent_os/actor': {
                    'personaId': 'default',
                    'contextId': 'chat:group',
                  },
                },
              },
            },
          });
          // Duplicate bot_message chat_event after streaming must be suppressed.
          sendFrame({
            'jsonrpc': '2.0',
            'method': '_fm_agent_os/chat_event',
            'params': {
              'eventKind': 'message_appended',
              'personaId': 'default',
              'entry': {
                'kind': 'bot_message',
                'personaId': 'default',
                'text': 'Hello from default',
              },
            },
          });
          sendFrame({
            'jsonrpc': '2.0',
            'method': '_fm_agent_os/chat_event',
            'params': {
              'eventKind': 'speaking_state',
              'personaId': 'reviewer',
              'activity': 'speaking',
              'botTurnCount': 2,
              'maxBotTurns': 6,
            },
          });
          sendFrame({
            'jsonrpc': '2.0',
            'method': 'session/update',
            'params': {
              'sessionId': params['sessionId'],
              'update': {
                'sessionUpdate': 'agent_message_chunk',
                'content': {'type': 'text', 'text': 'Hello from reviewer'},
                '_meta': {
                  'fm_agent_os/actor': {
                    'personaId': 'reviewer',
                    'contextId': 'chat:group',
                  },
                },
              },
            },
          });
          sendFrame({
            'jsonrpc': '2.0',
            'method': '_fm_agent_os/chat_event',
            'params': {
              'eventKind': 'message_appended',
              'personaId': 'reviewer',
              'entry': {
                'kind': 'bot_message',
                'personaId': 'reviewer',
                'text': 'Hello from reviewer',
              },
            },
          });
          sendFrame({
            'jsonrpc': '2.0',
            'method': '_fm_agent_os/chat_event',
            'params': {
              'eventKind': 'speaking_state',
              'personaId': 'default',
              'activity': 'passed',
            },
          });
          sendFrame({
            'jsonrpc': '2.0',
            'method': '_fm_agent_os/chat_event',
            'params': {
              'eventKind': 'group_round_finished',
              'botTurnCount': 2,
              'maxBotTurns': 6,
              'stopReason': 'converged_all_pass',
              'speakers': ['default', 'reviewer'],
            },
          });
          sendFrame({
            'jsonrpc': '2.0',
            'id': id,
            'result': {
              'ok': true,
              'botTurnsExecuted': 2,
              'maxBotTurns': 6,
              'passCount': 1,
              'stopReason': 'converged_all_pass',
              'speakers': ['default', 'reviewer'],
              'appendedEntries': [
                {
                  'kind': 'bot_message',
                  'personaId': 'default',
                  'text': 'Hello from default',
                },
                {
                  'kind': 'bot_message',
                  'personaId': 'reviewer',
                  'text': 'Hello from reviewer',
                },
              ],
            },
          });
        }

      case '_fm_agent_os/group_chat_cancel':
        groupCancelCount += 1;
        if (activeGroupCancel != null && !activeGroupCancel!.isCompleted) {
          activeGroupCancel!.complete();
        }
        sendFrame({
          'jsonrpc': '2.0',
          'id': id,
          'result': {'ok': true, 'cancelled': true},
        });

      case '_fm_agent_os/mock_emit_all_events':
        sendFrame({
          'jsonrpc': '2.0',
          'method': '_fm_agent_os/board_event',
          'params': {
            'eventKind': 'card_transitioned',
            'cardId': 'card_01',
            'fromState': 'ready',
            'toState': 'in_progress',
            'personaId': 'default',
          },
        });
        sendFrame({
          'jsonrpc': '2.0',
          'method': '_fm_agent_os/shared_board_event',
          'params': {
            'eventKind': 'board_updated',
            'activeBoardId': 'memo_01',
            'actorType': 'human',
            'actorId': 'human',
            'board': {
              'boardId': 'memo_01',
              'charCount': 42,
              'contentMarkdown': 'SECRET_BOARD_BODY_MARKER_9941',
            },
          },
        });
        sendFrame({
          'jsonrpc': '2.0',
          'method': '_fm_agent_os/chat_event',
          'params': {
            'eventKind': 'task_notification',
            'entry': {'kind': 'task_notification', 'text': 'Card done'},
          },
        });
        sendFrame({
          'jsonrpc': '2.0',
          'method': '_fm_agent_os/workspace_event',
          'params': {
            'mode': 'mode_b',
            'cwd': '/ws',
            'agentHomeDir': '/bot',
          },
        });
        sendFrame({
          'jsonrpc': '2.0',
          'method': '_fm_agent_os/team_event',
          'params': {
            'eventKind': 'spawned',
            'personaId': 'default',
            'targetPersonaId': 'reviewer',
            'summary': 'Review PR',
          },
        });
        sendFrame({
          'jsonrpc': '2.0',
          'method': '_fm_agent_os/persona_event',
          'params': {
            'eventKind': 'persona_deleted',
            'personaId': 'reviewer',
            'reloadedSessionCount': 1,
          },
        });
        sendFrame({
          'jsonrpc': '2.0',
          'id': id,
          'result': {'emitted': true},
        });

      case '_fm_agent_os/mock_counters':
        sendFrame({
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'promptCount': promptCount,
            'groupSendCount': groupSendCount,
            'groupCancelCount': groupCancelCount,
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
  group('CLI Mode Resolution, Routing, Banners, Group Chat, and 9 Notifications [WP-4]', () {
    late Directory tempRoot;
    late Directory singleRepoDir;
    late Directory botHomeDir;
    late Directory nonJjDir;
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
      tempRoot = Directory.systemTemp.createTempSync('fm_wp4_mode_routing_');
      singleRepoDir = Directory(p.join(tempRoot.path, 'single_repo'))
        ..createSync(recursive: true);
      botHomeDir = Directory(p.join(tempRoot.path, 'bot_home'))
        ..createSync(recursive: true);
      nonJjDir = Directory(p.join(tempRoot.path, 'plain_dir'))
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

      // Single repo with AGENTS.md only (must NOT be detected as Bot Home).
      File(p.join(singleRepoDir.path, 'AGENTS.md'))
          .writeAsStringSync('# Project Rules\n');

      // Bot Home with SOUL.md + reviewer sub-persona.
      File(p.join(botHomeDir.path, 'SOUL.md'))
          .writeAsStringSync('# Default Bot\n');
      final reviewerDir = Directory(
        p.join(botHomeDir.path, 'profiles', 'reviewer'),
      )..createSync(recursive: true);
      File(p.join(reviewerDir.path, 'profile.yaml')).writeAsStringSync('''
display_name: Code Reviewer
preferred_model: local-ollama/gemma4:12b
''');
      File(p.join(reviewerDir.path, 'SOUL.md'))
          .writeAsStringSync('# Reviewer\n');

      mockDaemonScript = File(p.join(tempRoot.path, 'mock_routing_daemon.dart'))
        ..writeAsStringSync(_mockModeAndRoutingDaemonSource);
    });

    tearDown(() async {
      await safeDeleteDir(tempRoot);
    });

    test(
      'REQ-01 (1)(2): Bot Home auto-detection (normal + context inspect HTTP 0), --mode single override, and exit 64 fail-closed before daemon launch',
      () async {
        // 1. context inspect with --bot-home omitted inside Bot Home auto-detects mode_b with 0 HTTP calls.
        var httpCalls = 0;
        final httpServer =
            await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        httpServer.listen((req) async {
          httpCalls += 1;
          req.response.statusCode = 500;
          await req.response.close();
        });
        addTearDown(() => httpServer.close(force: true));

        final inspectOut = StringBuffer();
        final inspectErr = StringBuffer();
        final inspectCode = await AcpCliRunner(
          out: inspectOut,
          err: inspectErr,
          useAnsiColor: false,
          stdinHasTerminal: false,
        ).run(<String>[
          'context',
          'inspect',
          '--cwd',
          botHomeDir.path,
          '--json',
        ]);
        expect(inspectCode, equals(0), reason: 'stderr: $inspectErr');
        final inspectJson =
            jsonDecode(inspectOut.toString()) as Map<String, dynamic>;
        final roots = inspectJson['executionRoots'] as Map<String, dynamic>;
        expect(roots['mode'], equals('mode_b'));
        expect(httpCalls, equals(0));

        // 2. Normal launch with --cwd <botHome> auto-detects Bot Home (mode_b).
        final botOut = StringBuffer();
        final botErr = StringBuffer();
        final botCode = await AcpCliRunner(
          out: botOut,
          err: botErr,
          stdinStream: const Stream<List<int>>.empty(),
          useAnsiColor: false,
          stdinHasTerminal: false,
          daemonLaunchOverride: mockDaemonSpec,
        ).run(<String>[
          '--cwd',
          botHomeDir.path,
          '--batch-commands',
          '/help\n/quit',
        ]);
        expect(botCode, equals(0), reason: 'stderr: $botErr\nstdout: $botOut');
        expect(
          botOut.toString(),
          contains('[acp_cli_client] Auto-detected Bot Home:'),
        );
        expect(botOut.toString(), contains('Mode       : bot (mode_b)'));
        expect(botOut.toString(), contains('Bot Home   :'));
        expect(botOut.toString(), contains('Target     : group (chat:group)'));
        expect(
          botOut.toString(),
          contains('[Multi-Persona Bot Mode (mode_b / mode_c) Commands]'),
        );
        expect(botOut.toString(), contains('/effort [<level|default>]'));
        expect(botOut.toString(), contains('/kanban '));
        expect(botOut.toString(), contains('/board '));

        // 3. --mode single inside Bot Home suppresses auto-detection -> mode_a.
        final forcedSingleOut = StringBuffer();
        final forcedSingleErr = StringBuffer();
        final forcedSingleCode = await AcpCliRunner(
          out: forcedSingleOut,
          err: forcedSingleErr,
          stdinStream: const Stream<List<int>>.empty(),
          useAnsiColor: false,
          stdinHasTerminal: false,
          daemonLaunchOverride: mockDaemonSpec,
        ).run(<String>[
          '--mode',
          'single',
          '--cwd',
          botHomeDir.path,
          '--batch-commands',
          '/help\n/quit',
        ]);
        expect(
          forcedSingleCode,
          equals(0),
          reason: 'stderr: $forcedSingleErr',
        );
        expect(
          forcedSingleOut.toString(),
          isNot(contains('Auto-detected Bot Home')),
        );
        expect(
          forcedSingleOut.toString(),
          contains('Mode       : single (mode_a)'),
        );
        expect(forcedSingleOut.toString(), isNot(contains('Bot Home   :')));
        expect(
          forcedSingleOut.toString(),
          contains('[Single Agent Mode (mode_a) Commands]'),
        );
        expect(forcedSingleOut.toString(), contains('/effort [<level|default>]'));
        expect(forcedSingleOut.toString(), isNot(contains('/kanban')));
        expect(forcedSingleOut.toString(), isNot(contains('/board')));

        // 4. All invalid/conflicting startup options fail closed with exit 64 BEFORE daemon launch.
        var daemonLaunchAttempts = 0;
        DaemonLaunchSpec countingOverride(DaemonLaunchSpec spec) {
          daemonLaunchAttempts += 1;
          return mockDaemonSpec(spec);
        }

        final invalidCases = <List<String>>[
          <String>['--mode', 'invalid', '--cwd', singleRepoDir.path],
          <String>['--mode', 'bot', '--cwd', singleRepoDir.path],
          <String>['--mode', 'single', '--bot-home', botHomeDir.path],
          <String>[
            '--mode',
            'single',
            '--cwd',
            botHomeDir.path,
            '--persona',
            'reviewer',
          ],
          <String>[
            '--mode',
            'auto',
            '--cwd',
            singleRepoDir.path,
            '--persona',
            'reviewer',
          ],
          <String>['--cwd', nonJjDir.path],
          <String>['--bot-home', nonJjDir.path],
          <String>['--cwd', p.join(tempRoot.path, 'does_not_exist')],
        ];
        for (final badArgs in invalidCases) {
          final errBuf = StringBuffer();
          final code = await AcpCliRunner(
            out: StringBuffer(),
            err: errBuf,
            useAnsiColor: false,
            stdinHasTerminal: false,
            daemonLaunchOverride: countingOverride,
          ).run(badArgs);
          expect(
            code,
            equals(64),
            reason: 'Expected exit 64 for $badArgs, got $code (stderr: $errBuf)',
          );
          expect(errBuf.toString().trim(), isNotEmpty);
        }
        expect(
          daemonLaunchAttempts,
          equals(0),
          reason: 'Daemon must never be launched on exit 64 validation errors',
        );
      },
    );

    test(
      'REQ-01 (3): Single mode rejects /use, /personas, /kanban, /board with 0 LLM calls and exit 1 under --fail-on-error',
      () async {
        final outBuf = StringBuffer();
        final errBuf = StringBuffer();
        final code = await AcpCliRunner(
          out: outBuf,
          err: errBuf,
          stdinStream: const Stream<List<int>>.empty(),
          useAnsiColor: false,
          stdinHasTerminal: false,
          daemonLaunchOverride: mockDaemonSpec,
        ).run(<String>[
          '--cwd',
          singleRepoDir.path,
          '--fail-on-error',
          '--batch-commands',
          '/use @reviewer\n/personas\n/kanban list\n/board list\n/rpc mock_counters\n/quit',
        ]);

        expect(code, equals(1), reason: 'stdout:\n$outBuf\nstderr:\n$errBuf');
        final outText = outBuf.toString();
        expect(
          RegExp(r'\[Mode Error\]').allMatches(outText).length,
          equals(4),
          reason: 'Expected 4 [Mode Error] lines:\n$outText',
        );
        expect(outText, contains('"promptCount": 0'));
        expect(outText, contains('"groupSendCount": 0'));
      },
    );

    test(
      'REQ-02 (1)(2)(3): Bot group chat actor streaming + deduplication, fallback output, /use round-trip, dynamic REPL prompt, and mid-turn /cancel group_chat_cancel',
      () async {
        // 1. Group chat streaming + deduplication + /use round-trip + fallback.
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
          stdinHasTerminal: true,
          daemonLaunchOverride: mockDaemonSpec,
        ).run(<String>[
          '--bot-home',
          botHomeDir.path,
          '--permission-policy',
          'allow_once',
        ]);

        await waitForOut('[bot:group]> ');

        // Send normal text in group mode -> routes to group_chat_send with dedup.
        stdinCtrl.add(utf8.encode('Discuss architecture\n'));
        await waitForOut('stopReason=converged_all_pass');

        final afterGroup = outBuf.toString();
        expect(afterGroup, contains('[@default][Thought] Planning reply'));
        expect(
          RegExp(r'\[@default\] Hello from default')
              .allMatches(afterGroup)
              .length,
          equals(1),
          reason: 'Streamed group message must not be duplicated by chat_event',
        );
        expect(
          RegExp(r'\[@reviewer\] Hello from reviewer')
              .allMatches(afterGroup)
              .length,
          equals(1),
        );
        expect(
          RegExp(r'\[Group Round\]').allMatches(afterGroup).length,
          equals(1),
          reason: 'Group Round summary must appear once',
        );

        // Fallback output when daemon returns appendedEntries without streaming.
        stdinCtrl.add(utf8.encode('FALLBACK_ONLY\n'));
        await waitForOut('[@default] Fallback group answer');

        // /use @reviewer switches prompt to [bot:@reviewer]> and routes to session/prompt.
        stdinCtrl.add(utf8.encode('/use @reviewer\n'));
        await waitForOut('[bot:@reviewer]> ');
        stdinCtrl.add(utf8.encode('Review this file\n'));
        await waitForOut('DirectReply(sess_reviewer_2): Review this file');

        // Round-trip: /use group -> /use reviewer preserves sess_reviewer_2 (cache hit).
        stdinCtrl.add(utf8.encode('/use group\n'));
        await waitForOut('Switched to group chat (chat:group).');
        stdinCtrl.add(utf8.encode('/use reviewer\n'));
        await waitForOut(
          '[Target] Switched to @reviewer (session=sess_reviewer_2',
        );

        // Switch back to group and test mid-turn /cancel -> group_chat_cancel.
        stdinCtrl.add(utf8.encode('/use group\n'));
        await waitForOut('[bot:group]> ');
        stdinCtrl.add(utf8.encode('WAIT_FOR_CANCEL\n'));
        await waitForOut('[Group] @default speaking (turn 1/9)...');
        stdinCtrl.add(utf8.encode('/cancel\n'));
        await waitForOut('[Cancel] Sent group_chat_cancel.');
        await waitForOut('stopReason=cancelled');

        stdinCtrl.add(utf8.encode('/quit\n'));
        await stdinCtrl.close();

        final code = await runFuture;
        expect(code, equals(0), reason: 'stderr:\n$errBuf\nstdout:\n$outBuf');
      },
    );

    test(
      'REQ-03/04/05 (D-1611): All 9 daemon notifications render properly, shared_board_event hides contentMarkdown (D-3), persona_deleted evicts cache, and --quiet suppresses noise',
      () async {
        // 1. Non-quiet run: verify all event lines render and D-3 secret marker is 0 times.
        final normalOut = StringBuffer();
        final normalCode = await AcpCliRunner(
          out: normalOut,
          err: StringBuffer(),
          stdinStream: const Stream<List<int>>.empty(),
          useAnsiColor: false,
          stdinHasTerminal: false,
          daemonLaunchOverride: mockDaemonSpec,
        ).run(<String>[
          '--bot-home',
          botHomeDir.path,
          '--batch-commands',
          '/use @reviewer\n/rpc mock_emit_all_events\n/use\n/quit',
        ]);
        expect(normalCode, equals(0));
        final normalText = normalOut.toString();
        expect(
          normalText,
          contains(
            '[Kanban Event] kind=card_transitioned card=card_01 ready->in_progress actor=@default',
          ),
        );
        expect(
          normalText,
          contains(
            '[Shared Board Event] kind=board_updated boardId=memo_01 active=memo_01 by=human:human chars=42',
          ),
        );
        expect(
          normalText,
          isNot(contains('SECRET_BOARD_BODY_MARKER_9941')),
          reason: 'D-3: shared_board_event must NEVER expose contentMarkdown',
        );
        expect(normalText, contains('[Chat Task] Card done'));
        expect(normalText, contains('[Workspace Event] mode=mode_b'));
        expect(
          normalText,
          contains(
            '[Team Event] kind=spawned actor=@default target=@reviewer summary="Review PR"',
          ),
        );
        expect(
          normalText,
          contains(
            '[Persona Event] kind=persona_deleted persona=@reviewer reloaded=1',
          ),
        );
        // Active @reviewer was evicted -> target fell back to group!
        expect(normalText, contains('[Target] current=group (chat:group)'));

        // 2. Quiet run: suppresses event lines & banner, yet still evicts deleted persona from state!
        final quietOut = StringBuffer();
        final quietCode = await AcpCliRunner(
          out: quietOut,
          err: StringBuffer(),
          stdinStream: const Stream<List<int>>.empty(),
          useAnsiColor: false,
          stdinHasTerminal: false,
          daemonLaunchOverride: mockDaemonSpec,
        ).run(<String>[
          '--bot-home',
          botHomeDir.path,
          '--quiet',
          '--batch-commands',
          '/use @reviewer\n/rpc mock_emit_all_events\n/use\n/quit',
        ]);
        expect(quietCode, equals(0));
        final quietText = quietOut.toString();
        expect(quietText, isNot(contains('=== FM Agent OS')));
        expect(quietText, isNot(contains('[Kanban Event]')));
        expect(quietText, isNot(contains('[Shared Board Event]')));
        expect(quietText, isNot(contains('[Workspace Event]')));
        expect(quietText, isNot(contains('[Team Event]')));
        expect(quietText, isNot(contains('[Persona Event]')));
        expect(quietText, isNot(contains('SECRET_BOARD_BODY_MARKER_9941')));
        // Cache eviction still executed under --quiet!
        expect(quietText, contains('[Target] current=group (chat:group)'));

        // 3. Direct unit check on CliSessionRenderer.handleWorkspaceEvent suppression flag.
        final supOut = StringBuffer();
        final supRenderer = CliSessionRenderer(out: supOut, useColor: false);
        final supState = CliSessionState(
          cliMode: ResolvedCliMode.bot,
          cwd: botHomeDir.path,
          agentHomeDir: botHomeDir.path,
        )..suppressWorkspaceEventNotice = true;
        supRenderer.handleWorkspaceEvent(
          <String, dynamic>{'mode': 'mode_b', 'cwd': botHomeDir.path},
          supState,
        );
        expect(supOut.toString(), isEmpty);
      },
    );

    test(
      'REQ-03/04: AcpCliRunner batch executes /kanban and /board end-to-end against real daemon with --fail-on-error',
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

        final noteFile = File(p.join(tempRoot.path, 'board_note.md'))
          ..writeAsStringSync('SECRET_BOARD_BODY_MARKER_9941\nLine 2');

        // 1. Happy path: /kanban create + list + /board append (D-3 check) + /board read --raw.
        final okOut = StringBuffer();
        final okErr = StringBuffer();
        final okCode = await AcpCliRunner(
          out: okOut,
          err: okErr,
          stdinStream: const Stream<List<int>>.empty(),
          useAnsiColor: false,
          stdinHasTerminal: false,
        ).run(<String>[
          '--bot-home',
          botHomeDir.path,
          '--ollama-url',
          'http://127.0.0.1:${mockHttp.port}/v1',
          '--fail-on-error',
          '--batch-commands',
          '/kanban create "CLI Batch Card" --id card_cli_01\n'
              '/kanban list\n'
              '/board append memo_cli --file "${noteFile.path}" --title "Batch Memo"\n'
              '/quit',
        ]);
        expect(okCode, equals(0), reason: 'stdout:\n$okOut\nstderr:\n$okErr');
        final okText = okOut.toString();
        expect(okText, contains('[Kanban Create] cardId=card_cli_01'));
        expect(okText, contains('card_cli_01 [backlog]'));
        expect(
          okText,
          contains('[Shared Board Append] boardId=memo_cli created=true'),
        );
        expect(
          okText,
          isNot(contains('SECRET_BOARD_BODY_MARKER_9941')),
          reason: 'D-3: append + shared_board_event must not expose body',
        );

        // 2. Failure path: nonexistent board read fails with exit 1 under --fail-on-error.
        final failOut = StringBuffer();
        final failCode = await AcpCliRunner(
          out: failOut,
          err: StringBuffer(),
          stdinStream: const Stream<List<int>>.empty(),
          useAnsiColor: false,
          stdinHasTerminal: false,
        ).run(<String>[
          '--bot-home',
          botHomeDir.path,
          '--ollama-url',
          'http://127.0.0.1:${mockHttp.port}/v1',
          '--fail-on-error',
          '--batch-commands',
          '/board read no_such_board\n/quit',
        ]);
        expect(failCode, equals(1), reason: 'stdout:\n$failOut');
        expect(failOut.toString(), contains('[Shared Board Error]'));
      },
    );
  });
}
