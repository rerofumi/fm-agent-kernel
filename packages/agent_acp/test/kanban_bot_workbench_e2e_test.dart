import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_acp/src/kanban/kanban_acp_bridge.dart';
import 'package:agent_acp/src/kanban/kanban_server.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

String _resolveRepoRoot() {
  var dir = Directory.current;
  for (var i = 0; i < 6; i++) {
    if (File(p.join(dir.path, 'packages', 'agent_acp', 'pubspec.yaml'))
        .existsSync()) {
      return p.normalize(dir.path);
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate repo root from ${Directory.current.path}');
}

Future<Map<String, dynamic>> _httpJson(
  HttpClient client,
  String method,
  String url, {
  String? csrfToken,
  String? origin,
  Map<String, dynamic>? body,
}) async {
  final uri = Uri.parse(url);
  final req = await client.openUrl(method, uri);
  if (csrfToken != null) {
    req.headers.set('X-CSRF-Token', csrfToken);
  }
  if (origin != null) {
    req.headers.set('Origin', origin);
  }
  if (body != null) {
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode(body));
  }
  final resp = await req.close();
  final raw = await utf8.decoder.bind(resp).join();
  final decoded = raw.trim().isEmpty
      ? <String, dynamic>{}
      : Map<String, dynamic>.from(jsonDecode(raw) as Map);
  return <String, dynamic>{
    'status': resp.statusCode,
    'body': decoded,
  };
}

String _extractCsrfFromHtml(String html) {
  final match = RegExp(
    r'''<meta\s+name="csrf-token"\s+content="([^"]+)"\s*/?>''',
  ).firstMatch(html);
  if (match == null) {
    throw StateError('Missing <meta name="csrf-token"> in HTML');
  }
  return match.group(1)!;
}

ProcessResult _runJj(String dir, List<String> args) {
  return Process.runSync(
    'jj',
    <String>['--no-pager', ...args],
    workingDirectory: dir,
    runInShell: false,
    environment: const <String, String>{
      'JJ_CONFIG': '',
      'JJ_USER': 'WP6 E2E',
      'JJ_EMAIL': 'wp6-e2e@example.com',
    },
  );
}

void _initJjRepo(Directory dir) {
  expect(_runJj(dir.path, const <String>['git', 'init', '--colocate']).exitCode, 0);
  _runJj(dir.path, const <String>['config', 'set', '--repo', 'user.name', 'WP6 E2E']);
  _runJj(dir.path, const <String>['config', 'set', '--repo', 'user.email', 'wp6-e2e@example.com']);
  File(p.join(dir.path, 'README.md')).writeAsStringSync('# E2E Repo\n');
  expect(_runJj(dir.path, const <String>['describe', '-m', 'seed']).exitCode, 0);
  expect(_runJj(dir.path, const <String>['new', '-m', 'wip']).exitCode, 0);
}

String _commitFileInJj(
  Directory repo,
  String relPath,
  String content,
  String message,
) {
  final file = File(p.joinAll(<String>[repo.path, ...relPath.split('/')]));
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(content);
  final commitRes = _runJj(repo.path, <String>['commit', '-m', message, relPath]);
  expect(commitRes.exitCode, 0, reason: '${commitRes.stderr}');
  final idRes = _runJj(repo.path, const <String>[
    'log',
    '--no-graph',
    '-r',
    '@-',
    '--ignore-working-copy',
    '-T',
    'change_id.short(12)',
  ]);
  expect(idRes.exitCode, 0);
  return (idRes.stdout as String).trim();
}

void main() {
  final repoRoot = _resolveRepoRoot();
  final daemonScript = p.join(
    repoRoot,
    'packages',
    'agent_acp',
    'bin',
    'agent_os_daemon.dart',
  );

  group('WP-6 Pure-Wire KanbanServer x Real agent_os_daemon Bot Workbench E2E [REQ-01..REQ-08]',
      () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp6_e2e_');
    });

    tearDown(() async {
      for (var i = 0; i < 8 && tempRoot.existsSync(); i++) {
        try {
          tempRoot.deleteSync(recursive: true);
          break;
        } on FileSystemException {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }
    });

    test(
        'Mode B/C full workbench E2E: Bootstrap -> auto-card (child worker & permission & non-blocking chat) -> SoD 403 -> human Done -> skill promote -> growth revert -> restart (pid1 != pid2) -> needs_input answer Resume',
        () async {
      final botHome = Directory(p.join(tempRoot.path, 'bot_e2e'))..createSync();
      _initJjRepo(botHome);

      // Deterministic mock Ollama HTTP server driving all personas & phases.
      var bootstrapDone = false;
      var implStep = 0;
      var questionAsked = false;

      final mockOllama = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final ollamaUrl = 'http://127.0.0.1:${mockOllama.port}/v1';
      addTearDown(() => mockOllama.close(force: true));

      mockOllama.listen((HttpRequest req) async {
        if (req.uri.path != '/api/chat' || req.method != 'POST') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write('{}');
          await req.response.close();
          return;
        }
        final body = jsonDecode(await utf8.decoder.bind(req).join())
            as Map<String, dynamic>;
        final messages = (body['messages'] as List).cast<Map<dynamic, dynamic>>();
        final sysText = messages.first['content']?.toString() ?? '';
        final allUserText = messages
            .where((m) => m['role'] == 'user')
            .map((m) => m['content']?.toString() ?? '')
            .join('\n');
        final hasToolResponse = messages.any((m) => m['role'] == 'tool');

        Map<String, dynamic> replyMsg;

        // 1. Bootstrap Phase
        if (sysText.contains('Bootstrap') || sysText.contains('sys_persona_bootstrap_commit')) {
          if (!bootstrapDone && !hasToolResponse) {
            bootstrapDone = true;
            replyMsg = <String, dynamic>{
              'role': 'assistant',
              'content': '',
              'tool_calls': <Map<String, dynamic>>[
                <String, dynamic>{
                  'function': <String, dynamic>{
                    'name': 'sys_persona_bootstrap_commit',
                    'arguments': <String, dynamic>{
                      'workspaceMarkdown': '# Workspace\nTeam E2E Workspace\n',
                      'soulMarkdown': '# SOUL\nFriendly E2E Partner Lead.\n',
                      'agentsMarkdown': '# AGENTS\nCoordinate specialists.\n',
                      'memoryMarkdown': '# MEMORY\nGenesis memory.\n',
                    },
                  },
                },
              ],
            };
          } else {
            replyMsg = const <String, dynamic>{
              'role': 'assistant',
              'content': 'Bootstrap complete! Ready to collaborate.',
            };
          }
        }
        // 2. Child Explorer Worker inside auto-spawned card
        else if (sysText.contains('Explorer')) {
          replyMsg = const <String, dynamic>{
            'role': 'assistant',
            'content': 'Explorer scan complete: repository looks healthy.',
          };
        }
        // 3. Architect persona chat
        else if (sysText.contains('ARCHITECT_SOUL_MARKER')) {
          replyMsg = const <String, dynamic>{
            'role': 'assistant',
            'content': 'Architect reply: use clean layered modules.',
          };
        }
        // 4. Question Card (`card_q`) implementer flow
        else if (allUserText.contains('E2E_QUESTION_CARD')) {
          if (!questionAsked && !allUserText.contains('Proceed with option 1')) {
            questionAsked = true;
            replyMsg = <String, dynamic>{
              'role': 'assistant',
              'content': '',
              'tool_calls': <Map<String, dynamic>>[
                <String, dynamic>{
                  'function': <String, dynamic>{
                    'name': 'sys_request_input',
                    'arguments': <String, dynamic>{
                      'question': 'Confirm deployment mode?',
                      'options': <String>['Proceed with option 1', 'Abort'],
                      'contextSummary': 'Need human confirmation before writing output',
                    },
                  },
                },
              ],
            };
          } else {
            replyMsg = const <String, dynamic>{
              'role': 'assistant',
              'content': 'Resumed after restart with option 1 and completed!',
            };
          }
        }
        // 5. Auto-dispatched implementation card (`card_auto`) with write + child spawn + Ring 2 approval
        else if (allUserText.contains('E2E_AUTO_CARD')) {
          implStep += 1;
          if (implStep == 1) {
            replyMsg = <String, dynamic>{
              'role': 'assistant',
              'content': '',
              'tool_calls': <Map<String, dynamic>>[
                <String, dynamic>{
                  'function': <String, dynamic>{
                    'name': 'sys_write_file',
                    'arguments': <String, dynamic>{
                      'path': '/workspace/feature_e2e.txt',
                      'content': 'implemented by @implementer\n',
                      'createOnly': true,
                    },
                  },
                },
              ],
            };
          } else if (implStep == 2) {
            replyMsg = <String, dynamic>{
              'role': 'assistant',
              'content': '',
              'tool_calls': <Map<String, dynamic>>[
                <String, dynamic>{
                  'function': <String, dynamic>{
                    'name': 'sys_spawn',
                    'arguments': <String, dynamic>{
                      'profile': 'explorer',
                      'name': 'card_scout',
                      'taskPrompt': 'Quickly inspect workspace files',
                    },
                  },
                },
              ],
            };
          } else if (implStep == 3) {
            replyMsg = <String, dynamic>{
              'role': 'assistant',
              'content': '',
              'tool_calls': <Map<String, dynamic>>[
                <String, dynamic>{
                  'function': <String, dynamic>{
                    'name': 'sys_wait',
                    'arguments': <String, dynamic>{'timeoutMs': 15000},
                  },
                },
              ],
            };
          } else if (implStep == 4) {
            // Trigger Ring 2 session/request_permission from the auto-spawned card session!
            replyMsg = <String, dynamic>{
              'role': 'assistant',
              'content': '',
              'tool_calls': <Map<String, dynamic>>[
                <String, dynamic>{
                  'function': <String, dynamic>{
                    'name': 'sys_request_approval',
                    'arguments': <String, dynamic>{
                      'syscall': 'sys_tx_squash',
                      'reason': 'Verify approval relay from auto-spawned card session',
                    },
                  },
                },
              ],
            };
          } else {
            replyMsg = const <String, dynamic>{
              'role': 'assistant',
              'content': 'Feature implemented, child worker verified, approval handled.',
            };
          }
        }
        // 6. Default Partner chat
        else {
          replyMsg = const <String, dynamic>{
            'role': 'assistant',
            'content': 'Default partner reply: standing by without blocking!',
          };
        }

        req.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType =
              ContentType('application', 'x-ndjson', charset: 'utf-8')
          ..writeln(
            jsonEncode(<String, dynamic>{
              'model': body['model'],
              'message': replyMsg,
              'done': true,
              'prompt_eval_count': 40,
              'eval_count': 12,
            }),
          );
        await req.response.close();
      });

      // --- Boot Server Instance #1 ---
      final bridge1 = await KanbanAcpBridge.spawn(
        executable: Platform.resolvedExecutable,
        arguments: <String>[
          'run',
          daemonScript,
          '--bot-home',
          botHome.path,
          '--model',
          'local-ollama/gemma4:12b',
          '--ollama-url',
          ollamaUrl,
        ],
        cwd: botHome.path,
        botHome: botHome.path,
        permissionPolicy: 'interactive',
      );
      await bridge1.connect();

      final out1 = StringBuffer();
      final server1 = await KanbanServer.start(
        bridge: bridge1,
        port: 0,
        out: out1,
        err: StringBuffer(),
      );
      var server1Stopped = false;
      addTearDown(() async {
        if (!server1Stopped) {
          await server1.shutdown();
        }
      });

      final http = HttpClient();
      addTearDown(() => http.close(force: true));

      // Verify GET / delivers 3-pane HTML with CSRF & zero external URLs.
      final htmlReq = await http.getUrl(Uri.parse(server1.url));
      final htmlResp = await htmlReq.close();
      expect(htmlResp.statusCode, HttpStatus.ok);
      final html = await utf8.decoder.bind(htmlResp).join();
      expect(RegExp(r'https?://', caseSensitive: false).allMatches(html), isEmpty);
      expect(html, contains('id="pane-chat-team"'));
      expect(html, contains('id="pane-kanban-board"'));
      expect(html, contains('id="pane-persona-growth"'));
      final csrf1 = _extractCsrfFromHtml(html);

      // Connect WS #1 to observe actor-tagged updates, board_events, and permission_requested.
      final wsEvents = <Map<String, dynamic>>[];
      final ws1 = await WebSocket.connect(
        'ws://127.0.0.1:${server1.port}/ws?token=$csrf1',
        headers: <String, dynamic>{'Origin': 'http://127.0.0.1:${server1.port}'},
      );
      ws1.listen((dynamic raw) {
        if (raw is String) {
          wsEvents.add(Map<String, dynamic>.from(jsonDecode(raw) as Map));
        }
      });

      final stateInit = await _httpJson(
        http,
        'GET',
        '${server1.url}api/state',
        csrfToken: csrf1,
      );
      expect(stateInit['status'], HttpStatus.ok);
      expect(stateInit['body']['needsBootstrap'], isTrue);
      final daemonPid1 = stateInit['body']['daemonPid'] as int;
      expect(daemonPid1, greaterThan(0));

      // 1. Complete Bootstrap via POST /api/chat/send.
      final bootChat = await _httpJson(
        http,
        'POST',
        '${server1.url}api/chat/send',
        csrfToken: csrf1,
        body: <String, dynamic>{
          'message': 'Initialize this Bot Home as our friendly partner.',
        },
      );
      expect(bootChat['status'], HttpStatus.ok);
      expect(bootChat['body']['needsBootstrap'], isFalse);
      expect(File(p.join(botHome.path, 'SOUL.md')).existsSync(), isTrue);

      // Seed sub-personas (architect, implementer), verified skill, and a growth commit G1.
      for (final sub in <String>['architect', 'implementer']) {
        final pDir = Directory(p.join(botHome.path, 'profiles', sub))
          ..createSync(recursive: true);
        File(p.join(pDir.path, 'SOUL.md')).writeAsStringSync(
          sub == 'architect'
              ? '# SOUL\nARCHITECT_SOUL_MARKER\n'
              : '# SOUL\nImplementer specialist.\n',
        );
        File(p.join(pDir.path, 'AGENTS.md'))
            .writeAsStringSync('# AGENTS\nSpecialist $sub.\n');
        File(p.join(pDir.path, 'MEMORY.md'))
            .writeAsStringSync('# MEMORY\nInitial.\n');
      }
      _commitFileInJj(
        botHome,
        'profiles/implementer/skills/ws-helper/SKILL.md',
        '---\nname: ws-helper\ndescription: Verified workspace helper\nmaturity: verified\nversion: 1\nstats:\n  activated_count: 3\n  success_count: 3\n  rework_count: 0\n---\nAlways check diffs.\n',
        '[growth:implementer] create: ws-helper',
      );
      final refFile = File(
        p.join(botHome.path, 'profiles', 'implementer', 'skills', 'ws-helper', 'references', 'note.md'),
      );
      refFile.parent.createSync(recursive: true);
      refFile.writeAsStringSync('# Note\nHelper reference.\n');
      final g1ChangeId = _commitFileInJj(
        botHome,
        'profiles/implementer/skills/revert-me/SKILL.md',
        '---\nname: revert-me\ndescription: Temporary skill to revert\nmaturity: tentative\nversion: 1\n---\nBad rule.\n',
        '[growth:implementer] create: revert-me',
      );

      // 2. Dispatch auto-started card (`card_auto`) and verify concurrent non-blocking chat!
      final createAuto = await _httpJson(
        http,
        'POST',
        '${server1.url}api/board/create',
        csrfToken: csrf1,
        body: <String, dynamic>{
          'cardId': 'card_auto',
          'title': 'Auto Card With Child & Approval',
          'description': 'E2E_AUTO_CARD',
          'acceptanceCriteria': 'Write feature_e2e.txt',
          'assigneePersonaId': 'implementer',
          'autoStart': true,
        },
      );
      expect(createAuto['status'], HttpStatus.ok);
      expect(createAuto['body']['autoStarted'], isTrue);

      // Wait until auto-spawned card_auto reaches Ring 2 permission request (still actively in_progress!).
      Map<String, dynamic>? cardPerm;
      for (var i = 0; i < 150; i++) {
        cardPerm = wsEvents
            .where((e) => e['type'] == 'permission_requested')
            .firstOrNull;
        if (cardPerm != null) break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(
        cardPerm,
        isNotNull,
        reason: 'Expected permission_requested relayed from auto-spawned card session',
      );
      final permObj = cardPerm!['permission'] as Map<String, dynamic>;
      expect(permObj['personaId'], equals('implementer'));
      expect(permObj['taskId'], equals('card_auto'));

      // While card_auto is STILL actively in-flight (awaiting Ring 2 permission),
      // send chats to BOTH default and @architect -> BOTH must complete immediately without blocking!
      final defaultChat = await _httpJson(
        http,
        'POST',
        '${server1.url}api/chat/send',
        csrfToken: csrf1,
        body: <String, dynamic>{'message': 'Quick ping while card runs'},
      );
      expect(defaultChat['status'], HttpStatus.ok);
      expect(defaultChat['body']['personaId'], equals('default'));

      final archChat = await _httpJson(
        http,
        'POST',
        '${server1.url}api/chat/send',
        csrfToken: csrf1,
        body: <String, dynamic>{'message': '@architect Design check please'},
      );
      expect(archChat['status'], HttpStatus.ok);
      expect(archChat['body']['personaId'], equals('architect'));

      // Now approve card_auto's pending permission so the card finishes to `review`.
      final allowResp = await _httpJson(
        http,
        'POST',
        '${server1.url}api/permissions/respond',
        csrfToken: csrf1,
        body: <String, dynamic>{
          'requestId': permObj['requestId'],
          'optionId': 'allow_once',
        },
      );
      expect(allowResp['status'], HttpStatus.ok);

      // Wait for card_auto to transition to `review`.
      Map<String, dynamic>? autoCardState;
      for (var i = 0; i < 120; i++) {
        final st = await _httpJson(
          http,
          'GET',
          '${server1.url}api/state',
          csrfToken: csrf1,
        );
        final cards =
            (st['body']['cards'] as List).cast<Map<String, dynamic>>();
        autoCardState = cards.firstWhere((c) => c['cardId'] == 'card_auto');
        if (autoCardState['state'] == 'review') break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(autoCardState!['state'], equals('review'));
      expect(
        (autoCardState['implementedByPersonaIds'] as List),
        contains('implementer'),
      );

      // 3. Segregation of Duties: implementer self-approval -> 403 SEGREGATION_OF_DUTIES_VIOLATION.
      final sodRes = await _httpJson(
        http,
        'POST',
        '${server1.url}api/board/transition',
        csrfToken: csrf1,
        body: <String, dynamic>{
          'cardId': 'card_auto',
          'toState': 'done',
          'actorType': 'bot',
          'actorPersonaId': 'implementer',
        },
      );
      expect(sodRes['status'], HttpStatus.forbidden);
      expect(sodRes['body']['reason'], equals('SEGREGATION_OF_DUTIES_VIOLATION'));

      // Human approval -> 200 done.
      final humanDone = await _httpJson(
        http,
        'POST',
        '${server1.url}api/board/transition',
        csrfToken: csrf1,
        body: <String, dynamic>{
          'cardId': 'card_auto',
          'toState': 'done',
          'actorType': 'human',
        },
      );
      expect(humanDone['status'], HttpStatus.ok);
      expect((humanDone['body']['card'] as Map)['state'], equals('done'));

      // 4. Promote verified skill to shared & safely revert G1.
      final promoteRes = await _httpJson(
        http,
        'POST',
        '${server1.url}api/skills/promote',
        csrfToken: csrf1,
        body: <String, dynamic>{
          'personaId': 'implementer',
          'skillName': 'ws-helper',
        },
      );
      expect(promoteRes['status'], HttpStatus.ok);
      expect(
        File(p.join(botHome.path, 'shared', 'skills', 'ws-helper', 'SKILL.md'))
            .existsSync(),
        isTrue,
      );

      final revertRes = await _httpJson(
        http,
        'POST',
        '${server1.url}api/growth/revert',
        csrfToken: csrf1,
        body: <String, dynamic>{
          'changeId': g1ChangeId,
          'reason': 'E2E safe revert',
        },
      );
      expect(
        revertRes['status'],
        HttpStatus.ok,
        reason: 'growth_revert failed: ${revertRes['body']}',
      );
      expect(
        File(p.join(botHome.path, 'profiles', 'implementer', 'skills', 'revert-me', 'SKILL.md'))
            .existsSync(),
        isFalse,
      );

      // 5. Create question card `card_q` -> wait for `needs_input` -> shutdown Server #1!
      final createQ = await _httpJson(
        http,
        'POST',
        '${server1.url}api/board/create',
        csrfToken: csrf1,
        body: <String, dynamic>{
          'cardId': 'card_q',
          'title': 'Restart Resume Question Card',
          'description': 'E2E_QUESTION_CARD',
          'acceptanceCriteria': 'Resume after restart',
          'assigneePersonaId': 'implementer',
          'autoStart': true,
        },
      );
      expect(createQ['status'], HttpStatus.ok);
      final qOrigChangeId =
          (createQ['body']['card'] as Map)['workingChangeId'] as String;

      Map<String, dynamic>? qCardBefore;
      for (var i = 0; i < 120; i++) {
        final st = await _httpJson(
          http,
          'GET',
          '${server1.url}api/state',
          csrfToken: csrf1,
        );
        final cards =
            (st['body']['cards'] as List).cast<Map<String, dynamic>>();
        qCardBefore = cards.firstWhere((c) => c['cardId'] == 'card_q');
        if (qCardBefore['state'] == 'needs_input') break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(qCardBefore!['state'], equals('needs_input'));

      // Clean shutdown via POST /api/shutdown.
      await ws1.close();
      final shutdownRes = await _httpJson(
        http,
        'POST',
        '${server1.url}api/shutdown',
        csrfToken: csrf1,
      );
      expect(shutdownRes['status'], HttpStatus.ok);
      await server1.done.timeout(const Duration(seconds: 15));
      server1Stopped = true;

      // --- Boot Server Instance #2 (fresh daemon process, daemonPid2 != daemonPid1) ---
      final bridge2 = await KanbanAcpBridge.spawn(
        executable: Platform.resolvedExecutable,
        arguments: <String>[
          'run',
          daemonScript,
          '--bot-home',
          botHome.path,
          '--model',
          'local-ollama/gemma4:12b',
          '--ollama-url',
          ollamaUrl,
        ],
        cwd: botHome.path,
        botHome: botHome.path,
        permissionPolicy: 'interactive',
      );
      await bridge2.connect();
      final server2 = await KanbanServer.start(
        bridge: bridge2,
        port: 0,
        out: StringBuffer(),
        err: StringBuffer(),
      );
      addTearDown(() => server2.shutdown());

      final html2Req = await http.getUrl(Uri.parse(server2.url));
      final html2Resp = await html2Req.close();
      final csrf2 = _extractCsrfFromHtml(await utf8.decoder.bind(html2Resp).join());

      final stateAfter = await _httpJson(
        http,
        'GET',
        '${server2.url}api/state',
        csrfToken: csrf2,
      );
      expect(stateAfter['status'], HttpStatus.ok);
      final daemonPid2 = stateAfter['body']['daemonPid'] as int;
      expect(daemonPid2, isNot(equals(daemonPid1)));
      expect(stateAfter['body']['needsBootstrap'], isFalse);

      final restoredCards =
          (stateAfter['body']['cards'] as List).cast<Map<String, dynamic>>();
      expect(
        restoredCards.firstWhere((c) => c['cardId'] == 'card_auto')['state'],
        equals('done'),
      );
      final restoredQ =
          restoredCards.firstWhere((c) => c['cardId'] == 'card_q');
      expect(restoredQ['state'], equals('needs_input'));
      expect(restoredQ['workingChangeId'], equals(qOrigChangeId));
      expect((restoredQ['pendingInput'] as Map)['question'], contains('Confirm deployment mode'));

      // Inline Answer & Resume across restart!
      final answerRes = await _httpJson(
        http,
        'POST',
        '${server2.url}api/board/answer',
        csrfToken: csrf2,
        body: <String, dynamic>{
          'cardId': 'card_q',
          'answerText': 'Proceed with option 1',
          'selectedOption': 'Proceed with option 1',
          'wait': true,
        },
      );
      expect(answerRes['status'], HttpStatus.ok);
      final resumedCard = answerRes['body']['card'] as Map<String, dynamic>;
      expect(resumedCard['state'], equals('review'));
      expect(resumedCard['workingChangeId'], equals(qOrigChangeId));
    }, timeout: const Timeout(Duration(seconds: 90)));

    test(
        'Mode A restart restore (daemonPid1 != daemonPid2) & needs_input inline answer Resume without polluting VCS',
        () async {
      final modeARepo = Directory(p.join(tempRoot.path, 'mode_a_e2e'))
        ..createSync();
      _initJjRepo(modeARepo);

      final mockOllama = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final ollamaUrl = 'http://127.0.0.1:${mockOllama.port}/v1';
      addTearDown(() => mockOllama.close(force: true));

      mockOllama.listen((HttpRequest req) async {
        if (req.uri.path != '/api/chat' || req.method != 'POST') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write('{}');
          await req.response.close();
          return;
        }
        final body = jsonDecode(await utf8.decoder.bind(req).join())
            as Map<String, dynamic>;
        req.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType =
              ContentType('application', 'x-ndjson', charset: 'utf-8')
          ..writeln(
            jsonEncode(<String, dynamic>{
              'model': body['model'],
              'message': const <String, dynamic>{
                'role': 'assistant',
                'content': 'Mode A step finished.',
              },
              'done': true,
              'prompt_eval_count': 60,
              'eval_count': 15,
            }),
          );
        await req.response.close();
      });

      final http = HttpClient();
      addTearDown(() => http.close(force: true));

      // Server #1 in Mode A (`botHome == null`).
      final bridge1 = await KanbanAcpBridge.spawn(
        executable: Platform.resolvedExecutable,
        arguments: <String>[
          'run',
          daemonScript,
          '--model',
          'local-ollama/gemma4:12b',
          '--ollama-url',
          ollamaUrl,
        ],
        cwd: modeARepo.path,
        permissionPolicy: 'interactive',
      );
      await bridge1.connect();
      final server1 = await KanbanServer.start(
        bridge: bridge1,
        port: 0,
        out: StringBuffer(),
        err: StringBuffer(),
      );
      var server1Stopped = false;
      addTearDown(() async {
        if (!server1Stopped) {
          await server1.shutdown();
        }
      });

      final h1Req = await http.getUrl(Uri.parse(server1.url));
      final csrf1 = _extractCsrfFromHtml(
        await utf8.decoder.bind(await h1Req.close()).join(),
      );
      final st1 = await _httpJson(
        http,
        'GET',
        '${server1.url}api/state',
        csrfToken: csrf1,
      );
      expect(st1['body']['mode'], equals('mode_a'));
      final daemonPid1 = st1['body']['daemonPid'] as int;

      // Create card with tight budget so post-run quota check transitions to `needs_input` (`QUOTA_EXCEEDED`).
      final created = await _httpJson(
        http,
        'POST',
        '${server1.url}api/board/create',
        csrfToken: csrf1,
        body: <String, dynamic>{
          'cardId': 'mode_a_q',
          'title': 'Mode A Budget Escalation',
          'description': 'Exceed initial tight budget',
          'budget': <String, dynamic>{'maxTotalTokens': 20},
          'autoStart': true,
        },
      );
      expect(created['status'], HttpStatus.ok);
      final origChangeId =
          (created['body']['card'] as Map)['workingChangeId'] as String;

      Map<String, dynamic>? cardBefore;
      for (var i = 0; i < 100; i++) {
        final st = await _httpJson(
          http,
          'GET',
          '${server1.url}api/state',
          csrfToken: csrf1,
        );
        final cards =
            (st['body']['cards'] as List).cast<Map<String, dynamic>>();
        cardBefore = cards.firstWhere((c) => c['cardId'] == 'mode_a_q');
        if (cardBefore['state'] == 'needs_input') break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(cardBefore!['state'], equals('needs_input'));
      expect(
        File(p.join(modeARepo.path, '.agent_os', 'kanban', 'cards', 'mode_a_q.json'))
            .existsSync(),
        isTrue,
      );
      expect(File(p.join(modeARepo.path, 'SOUL.md')).existsSync(), isFalse);
      expect(Directory(p.join(modeARepo.path, 'board')).existsSync(), isFalse);

      // Shutdown Server #1 and restart Server #2!
      await _httpJson(http, 'POST', '${server1.url}api/shutdown', csrfToken: csrf1);
      await server1.done.timeout(const Duration(seconds: 15));
      server1Stopped = true;

      final bridge2 = await KanbanAcpBridge.spawn(
        executable: Platform.resolvedExecutable,
        arguments: <String>[
          'run',
          daemonScript,
          '--model',
          'local-ollama/gemma4:12b',
          '--ollama-url',
          ollamaUrl,
        ],
        cwd: modeARepo.path,
        permissionPolicy: 'interactive',
      );
      await bridge2.connect();
      final server2 = await KanbanServer.start(
        bridge: bridge2,
        port: 0,
        out: StringBuffer(),
        err: StringBuffer(),
      );
      addTearDown(() => server2.shutdown());

      final h2Req = await http.getUrl(Uri.parse(server2.url));
      final csrf2 = _extractCsrfFromHtml(
        await utf8.decoder.bind(await h2Req.close()).join(),
      );
      final st2 = await _httpJson(
        http,
        'GET',
        '${server2.url}api/state',
        csrfToken: csrf2,
      );
      final daemonPid2 = st2['body']['daemonPid'] as int;
      expect(daemonPid2, isNot(equals(daemonPid1)));

      final restoredCard = (st2['body']['cards'] as List)
          .cast<Map<String, dynamic>>()
          .firstWhere((c) => c['cardId'] == 'mode_a_q');
      expect(restoredCard['state'], equals('needs_input'));
      expect(restoredCard['workingChangeId'], equals(origChangeId));

      final answerRes = await _httpJson(
        http,
        'POST',
        '${server2.url}api/board/answer',
        csrfToken: csrf2,
        body: <String, dynamic>{
          'cardId': 'mode_a_q',
          'answerText': 'Increase budget and complete',
          'updatedBudget': <String, dynamic>{'maxTotalTokens': 50000},
          'wait': true,
        },
      );
      expect(answerRes['status'], HttpStatus.ok);
      final resumed = answerRes['body']['card'] as Map<String, dynamic>;
      expect(resumed['state'], equals('review'));
      expect(resumed['workingChangeId'], equals(origChangeId));
    });

    test(
        'WP7-MF-01 & WP7-MF-02 regression: autonomous card preserves workingChangeId == ws-card @ with non-empty POST /api/diff, and stale card workspace recovers across restart (daemonPid1 != daemonPid2) on POST /api/board/answer sys_write_file',
        () async {
      final botHome = Directory(p.join(tempRoot.path, 'bot_wp7_fix'))
        ..createSync();
      _initJjRepo(botHome);

      // Seed initialized Bot Home + implementer persona cleanly.
      File(p.join(botHome.path, 'WORKSPACE.md')).writeAsStringSync('# WS\n');
      File(p.join(botHome.path, 'SOUL.md'))
          .writeAsStringSync('# SOUL\nRoot partner.\n');
      File(p.join(botHome.path, 'AGENTS.md'))
          .writeAsStringSync('# AGENTS\nLead.\n');
      File(p.join(botHome.path, 'MEMORY.md'))
          .writeAsStringSync('# MEMORY\nInit.\n');
      final implDir = Directory(p.join(botHome.path, 'profiles', 'implementer'))
        ..createSync(recursive: true);
      File(p.join(implDir.path, 'SOUL.md'))
          .writeAsStringSync('# SOUL\nImplementer.\n');
      File(p.join(implDir.path, 'AGENTS.md'))
          .writeAsStringSync('# AGENTS\nImplement cleanly.\n');
      File(p.join(implDir.path, 'MEMORY.md'))
          .writeAsStringSync('# MEMORY\nInitial.\n');
      expect(
        _runJj(botHome.path, const <String>[
          'commit',
          '-m',
          '[genesis:default] Initialize partner bot persona',
        ]).exitCode,
        0,
      );

      var autoWriteIssued = false;
      var niAskIssued = false;
      var niResumeWriteIssued = false;
      final observedToolErrors = <String>[];

      final mockOllama = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final ollamaUrl = 'http://127.0.0.1:${mockOllama.port}/v1';
      addTearDown(() => mockOllama.close(force: true));

      mockOllama.listen((HttpRequest req) async {
        if (req.uri.path != '/api/chat' || req.method != 'POST') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write('{}');
          await req.response.close();
          return;
        }
        final body = jsonDecode(await utf8.decoder.bind(req).join())
            as Map<String, dynamic>;
        final messages =
            (body['messages'] as List).cast<Map<dynamic, dynamic>>();
        final allUserText = messages
            .where((m) => m['role'] == 'user')
            .map((m) => m['content']?.toString() ?? '')
            .join('\n');
        for (final m in messages.where((m) => m['role'] == 'tool')) {
          final txt = m['content']?.toString() ?? '';
          if (txt.contains('JJ_COMMAND_FAILED') || txt.contains('"ok":false')) {
            observedToolErrors.add(txt);
          }
        }

        Map<String, dynamic> replyMsg;
        if (allUserText.contains('WP7_AUTO_DIFF_CARD')) {
          if (!autoWriteIssued) {
            autoWriteIssued = true;
            replyMsg = <String, dynamic>{
              'role': 'assistant',
              'content': '',
              'tool_calls': <Map<String, dynamic>>[
                <String, dynamic>{
                  'function': <String, dynamic>{
                    'name': 'sys_write_file',
                    'arguments': <String, dynamic>{
                      'path': '/workspace/e2_auto_output.txt',
                      'content': 'auto-impl-verified\n',
                      'createOnly': true,
                    },
                  },
                },
              ],
            };
          } else {
            replyMsg = const <String, dynamic>{
              'role': 'assistant',
              'content': 'Autonomous implementation complete.',
            };
          }
        } else if (allUserText.contains('WP7_STALE_NI_CARD')) {
          if (!niAskIssued && !allUserText.contains('staging')) {
            niAskIssued = true;
            replyMsg = <String, dynamic>{
              'role': 'assistant',
              'content': '',
              'tool_calls': <Map<String, dynamic>>[
                <String, dynamic>{
                  'function': <String, dynamic>{
                    'name': 'sys_request_input',
                    'arguments': <String, dynamic>{
                      'question': 'Choose target env?',
                      'options': <String>['staging', 'prod'],
                      'contextSummary': 'Need target env before writing file',
                    },
                  },
                },
              ],
            };
          } else if (!niResumeWriteIssued) {
            niResumeWriteIssued = true;
            replyMsg = <String, dynamic>{
              'role': 'assistant',
              'content': '',
              'tool_calls': <Map<String, dynamic>>[
                <String, dynamic>{
                  'function': <String, dynamic>{
                    'name': 'sys_write_file',
                    'arguments': <String, dynamic>{
                      'path': '/workspace/deployed_env.txt',
                      'content': 'staging\n',
                      'createOnly': true,
                    },
                  },
                },
              ],
            };
          } else {
            replyMsg = const <String, dynamic>{
              'role': 'assistant',
              'content': 'Deployed env written cleanly after stale recovery.',
            };
          }
        } else {
          replyMsg = const <String, dynamic>{
            'role': 'assistant',
            'content': 'Ready.',
          };
        }

        req.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType =
              ContentType('application', 'x-ndjson', charset: 'utf-8')
          ..writeln(
            jsonEncode(<String, dynamic>{
              'model': body['model'],
              'message': replyMsg,
              'done': true,
              'prompt_eval_count': 50,
              'eval_count': 15,
            }),
          );
        await req.response.close();
      });

      final http = HttpClient();
      addTearDown(() => http.close(force: true));

      // --- Boot Server #1 ---
      final bridge1 = await KanbanAcpBridge.spawn(
        executable: Platform.resolvedExecutable,
        arguments: <String>[
          'run',
          daemonScript,
          '--bot-home',
          botHome.path,
          '--model',
          'local-ollama/gemma4:12b',
          '--ollama-url',
          ollamaUrl,
        ],
        cwd: botHome.path,
        botHome: botHome.path,
        permissionPolicy: 'allow_once',
      );
      await bridge1.connect();
      final server1 = await KanbanServer.start(
        bridge: bridge1,
        port: 0,
        out: StringBuffer(),
        err: StringBuffer(),
      );
      var server1Stopped = false;
      addTearDown(() async {
        if (!server1Stopped) {
          await server1.shutdown();
        }
      });

      final h1Req = await http.getUrl(Uri.parse(server1.url));
      final csrf1 = _extractCsrfFromHtml(
        await utf8.decoder.bind(await h1Req.close()).join(),
      );
      final st1 = await _httpJson(
        http,
        'GET',
        '${server1.url}api/state',
        csrfToken: csrf1,
      );
      expect(st1['status'], HttpStatus.ok);
      final daemonPid1 = st1['body']['daemonPid'] as int;

      // Part 1 (WP7-MF-02): Autonomous implementation card keeps card.workingChangeId == ws-card @
      // and POST /api/diff contains the written file.
      final createAuto = await _httpJson(
        http,
        'POST',
        '${server1.url}api/board/create',
        csrfToken: csrf1,
        body: <String, dynamic>{
          'cardId': 'card_auto_mf02',
          'title': 'Autonomous Diff Consistency Card',
          'description': 'WP7_AUTO_DIFF_CARD',
          'acceptanceCriteria': 'Write e2_auto_output.txt on card workingChangeId',
          'assigneePersonaId': 'implementer',
          'autoStart': true,
        },
      );
      expect(createAuto['status'], HttpStatus.ok);
      final autoOrigChangeId =
          (createAuto['body']['card'] as Map)['workingChangeId'] as String;
      final autoWsRoot =
          (createAuto['body']['card'] as Map)['workspaceRoot'] as String;

      Map<String, dynamic>? autoCard;
      for (var i = 0; i < 120; i++) {
        final st = await _httpJson(
          http,
          'GET',
          '${server1.url}api/state',
          csrfToken: csrf1,
        );
        final cards =
            (st['body']['cards'] as List).cast<Map<String, dynamic>>();
        autoCard = cards.firstWhere((c) => c['cardId'] == 'card_auto_mf02');
        if (autoCard['state'] == 'review') break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(autoCard!['state'], equals('review'));
      expect(autoCard['workingChangeId'], equals(autoOrigChangeId));

      final autoActualAt = _runJj(autoWsRoot, const <String>[
        'log',
        '--no-graph',
        '-r',
        '@',
        '--ignore-working-copy',
        '-T',
        'change_id.short(12)',
      ]);
      expect(autoActualAt.exitCode, 0);
      expect(
        (autoActualAt.stdout as String).trim(),
        equals(autoOrigChangeId),
        reason: 'ws-card-card_auto_mf02 @ must equal card.workingChangeId',
      );

      final autoDiffRes = await _httpJson(
        http,
        'POST',
        '${server1.url}api/diff',
        csrfToken: csrf1,
        body: <String, dynamic>{'taskId': 'card_auto_mf02'},
      );
      expect(autoDiffRes['status'], HttpStatus.ok);
      expect(autoDiffRes['body']['rev'], equals(autoOrigChangeId));
      expect(autoDiffRes['body']['diff'], contains('e2_auto_output.txt'));
      expect(autoDiffRes['body']['diff'], contains('auto-impl-verified'));

      final jjAutoSummary = _runJj(botHome.path, <String>[
        'diff',
        '-r',
        autoOrigChangeId,
        '--summary',
        '--ignore-working-copy',
      ]);
      expect(jjAutoSummary.exitCode, 0);
      expect(jjAutoSummary.stdout as String, contains('e2_auto_output.txt'));

      // Snapshot main `@` (which now contains `board/cards/card_auto_mf02/card.md`)
      // so `card_ni_mf01` branches directly from non-empty main `@`.
      expect(_runJj(botHome.path, const <String>['status']).exitCode, 0);

      // Part 2 (WP7-MF-01): needs_input card -> create & update sibling cards -> snapshot main @
      // -> full restart (daemonPid1 != daemonPid2) -> POST /api/board/answer Resume sys_write_file
      // succeeds cleanly on the same workingChangeId and appears in POST /api/diff.
      final createNi = await _httpJson(
        http,
        'POST',
        '${server1.url}api/board/create',
        csrfToken: csrf1,
        body: <String, dynamic>{
          'cardId': 'card_ni_mf01',
          'title': 'Stale Recovery Resume Card',
          'description': 'WP7_STALE_NI_CARD',
          'acceptanceCriteria': 'Write deployed_env.txt after restart resume',
          'assigneePersonaId': 'implementer',
          'autoStart': true,
        },
      );
      expect(createNi['status'], HttpStatus.ok);
      final niOrigChangeId =
          (createNi['body']['card'] as Map)['workingChangeId'] as String;
      final niWsRoot =
          (createNi['body']['card'] as Map)['workspaceRoot'] as String;

      Map<String, dynamic>? niCardBefore;
      for (var i = 0; i < 120; i++) {
        final st = await _httpJson(
          http,
          'GET',
          '${server1.url}api/state',
          csrfToken: csrf1,
        );
        final cards =
            (st['body']['cards'] as List).cast<Map<String, dynamic>>();
        niCardBefore = cards.firstWhere((c) => c['cardId'] == 'card_ni_mf01');
        if (niCardBefore['state'] == 'needs_input') break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(niCardBefore!['state'], equals('needs_input'));

      // Create & update sibling cards in the same Bot Home so main `@` receives new card.md files
      // and snapshots, rebasing existing card workspace commits and making ws-card-card_ni_mf01 stale.
      final sib1 = await _httpJson(
        http,
        'POST',
        '${server1.url}api/board/create',
        csrfToken: csrf1,
        body: <String, dynamic>{
          'cardId': 'card_sib_1',
          'title': 'Sibling 1',
          'assigneePersonaId': 'implementer',
        },
      );
      expect(sib1['status'], HttpStatus.ok);
      final sib2 = await _httpJson(
        http,
        'POST',
        '${server1.url}api/board/create',
        csrfToken: csrf1,
        body: <String, dynamic>{
          'cardId': 'card_sib_2',
          'title': 'Sibling 2',
          'parentTaskId': 'card_sib_1',
          'assigneePersonaId': 'implementer',
        },
      );
      expect(sib2['status'], HttpStatus.ok);
      expect(_runJj(botHome.path, const <String>['status']).exitCode, 0);

      // Clean shutdown of Server #1.
      final shutRes = await _httpJson(
        http,
        'POST',
        '${server1.url}api/shutdown',
        csrfToken: csrf1,
      );
      expect(shutRes['status'], HttpStatus.ok);
      await server1.done.timeout(const Duration(seconds: 15));
      server1Stopped = true;

      // --- Boot Server #2 (daemonPid2 != daemonPid1) ---
      final bridge2 = await KanbanAcpBridge.spawn(
        executable: Platform.resolvedExecutable,
        arguments: <String>[
          'run',
          daemonScript,
          '--bot-home',
          botHome.path,
          '--model',
          'local-ollama/gemma4:12b',
          '--ollama-url',
          ollamaUrl,
        ],
        cwd: botHome.path,
        botHome: botHome.path,
        permissionPolicy: 'allow_once',
      );
      await bridge2.connect();
      final server2 = await KanbanServer.start(
        bridge: bridge2,
        port: 0,
        out: StringBuffer(),
        err: StringBuffer(),
      );
      addTearDown(() => server2.shutdown());

      final h2Req = await http.getUrl(Uri.parse(server2.url));
      final csrf2 = _extractCsrfFromHtml(
        await utf8.decoder.bind(await h2Req.close()).join(),
      );
      final st2 = await _httpJson(
        http,
        'GET',
        '${server2.url}api/state',
        csrfToken: csrf2,
      );
      expect(st2['status'], HttpStatus.ok);
      final daemonPid2 = st2['body']['daemonPid'] as int;
      expect(daemonPid2, isNot(equals(daemonPid1)));

      // Create one more sibling card AFTER restart before answering card_ni_mf01,
      // guaranteeing ws-card-card_ni_mf01 is stale right before POST /api/board/answer!
      final sib3 = await _httpJson(
        http,
        'POST',
        '${server2.url}api/board/create',
        csrfToken: csrf2,
        body: <String, dynamic>{
          'cardId': 'card_sib_3',
          'title': 'Post-restart sibling making card_ni_mf01 stale',
          'assigneePersonaId': 'implementer',
        },
      );
      expect(sib3['status'], HttpStatus.ok);
      expect(_runJj(botHome.path, const <String>['status']).exitCode, 0);

      // Explicitly prove `ws-card-card_ni_mf01` is genuinely in `working copy is stale`
      // state right before calling POST /api/board/answer!
      final staleProbe = _runJj(niWsRoot, const <String>['status']);
      expect(staleProbe.exitCode, isNot(0));
      expect(
        (staleProbe.stderr as String).toLowerCase(),
        contains('working copy is stale'),
      );

      // Resume card_ni_mf01 via POST /api/board/answer -> sys_write_file must succeed!
      final answerRes = await _httpJson(
        http,
        'POST',
        '${server2.url}api/board/answer',
        csrfToken: csrf2,
        body: <String, dynamic>{
          'cardId': 'card_ni_mf01',
          'answerText': 'staging',
          'selectedOption': 'staging',
          'wait': true,
        },
      );
      expect(answerRes['status'], HttpStatus.ok);
      final resumedCard = answerRes['body']['card'] as Map<String, dynamic>;
      expect(resumedCard['state'], equals('review'));
      expect(resumedCard['workingChangeId'], equals(niOrigChangeId));
      expect(
        observedToolErrors,
        isEmpty,
        reason: 'Unexpected tool errors during Resume: $observedToolErrors',
      );
      expect(
        File(p.join(niWsRoot, 'deployed_env.txt')).readAsStringSync(),
        equals('staging\n'),
      );

      final niActualAt = _runJj(niWsRoot, const <String>[
        'log',
        '--no-graph',
        '-r',
        '@',
        '--ignore-working-copy',
        '-T',
        'change_id.short(12)',
      ]);
      expect(niActualAt.exitCode, 0);
      expect(
        (niActualAt.stdout as String).trim(),
        equals(niOrigChangeId),
        reason:
            'ws-card-card_ni_mf01 @ must remain identical to original workingChangeId',
      );

      final niDiffRes = await _httpJson(
        http,
        'POST',
        '${server2.url}api/diff',
        csrfToken: csrf2,
        body: <String, dynamic>{'taskId': 'card_ni_mf01'},
      );
      expect(niDiffRes['status'], HttpStatus.ok);
      expect(niDiffRes['body']['rev'], equals(niOrigChangeId));
      expect(niDiffRes['body']['diff'], contains('deployed_env.txt'));
      expect(niDiffRes['body']['diff'], contains('staging'));

      final jjNiSummary = _runJj(botHome.path, <String>[
        'diff',
        '-r',
        niOrigChangeId,
        '--summary',
        '--ignore-working-copy',
      ]);
      expect(jjNiSummary.exitCode, 0);
      expect(jjNiSummary.stdout as String, contains('deployed_env.txt'));
    }, timeout: const Timeout(Duration(seconds: 90)));
  });
}
