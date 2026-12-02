import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_acp/src/kanban/kanban_acp_bridge.dart';
import 'package:agent_acp/src/kanban/kanban_cli_runner.dart';
import 'package:agent_acp/src/kanban/kanban_server.dart';
import 'package:agent_acp/src/wire/wire_json_rpc_peer.dart';
import 'package:agent_acp/src/wire/wire_redactor.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

class _InMemoryWireHarness {
  _InMemoryWireHarness({
    required this.cwd,
    this.botHome,
    this.daemonPid = 42424,
    WireSecretRedactor? redactor,
    required WireJsonRpcRequestHandler onDaemonRequest,
  }) : redactor = redactor ?? WireSecretRedactor() {
    _clientToDaemon = StreamController<List<int>>();
    _daemonToClient = StreamController<List<int>>();

    daemonPeer = WireJsonRpcPeer(
      input: _clientToDaemon.stream,
      output: _daemonToClient.sink,
      onRequest: onDaemonRequest,
    );
    clientPeer = WireJsonRpcPeer(
      input: _daemonToClient.stream,
      output: _clientToDaemon.sink,
      redactor: this.redactor,
    );
    bridge = KanbanAcpBridge.fromPeer(
      peer: clientPeer,
      cwd: cwd,
      botHome: botHome,
      redactor: this.redactor,
      daemonPid: daemonPid,
    );
  }

  final String cwd;
  final String? botHome;
  final int daemonPid;
  final WireSecretRedactor redactor;
  late final StreamController<List<int>> _clientToDaemon;
  late final StreamController<List<int>> _daemonToClient;
  late final WireJsonRpcPeer daemonPeer;
  late final WireJsonRpcPeer clientPeer;
  late final KanbanAcpBridge bridge;

  Future<void> dispose() async {
    await bridge.dispose();
    await daemonPeer.close(closeOutput: true);
    if (!_clientToDaemon.isClosed) {
      await _clientToDaemon.close();
    }
    if (!_daemonToClient.isClosed) {
      await _daemonToClient.close();
    }
  }
}

Future<({int status, String body, Map<String, dynamic>? json})> _httpCall(
  int port,
  String method,
  String path, {
  Map<String, String>? headers,
  Object? jsonBody,
}) async {
  final client = HttpClient();
  try {
    final req = await client.openUrl(
      method,
      Uri.parse('http://127.0.0.1:$port$path'),
    );
    headers?.forEach((k, v) => req.headers.set(k, v));
    if (jsonBody != null) {
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(jsonBody));
    }
    final res = await req.close();
    final body = await utf8.decoder.bind(res).join();
    Map<String, dynamic>? decoded;
    try {
      final raw = jsonDecode(body);
      if (raw is Map) {
        decoded = Map<String, dynamic>.from(raw);
      }
    } catch (_) {}
    return (status: res.statusCode, body: body, json: decoded);
  } finally {
    client.close(force: true);
  }
}

void main() {
  group('KanbanCliRunner --bot-home / --default-model & TA-P4-01 Daemon Resolver [D-915]',
      () {
    late Directory tempDir;
    late Directory botRepo;
    late Directory extRepo;
    late Directory plainDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('fm_wp5_cli_');
      botRepo = Directory(p.join(tempDir.path, 'bot_home'))..createSync();
      Directory(p.join(botRepo.path, '.jj')).createSync();
      extRepo = Directory(p.join(tempDir.path, 'ext_repo'))..createSync();
      Directory(p.join(extRepo.path, '.jj')).createSync();
      plainDir = Directory(p.join(tempDir.path, 'plain_dir'))..createSync();
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('resolves --bot-home alone, --bot-home + --cwd, and Mode A paths', () {
      final botOnly = KanbanCliRunner.resolveWorkspacePaths(
        rawBotHome: botRepo.path,
      );
      expect(botOnly.botHome, equals(p.normalize(p.absolute(botRepo.path))));
      expect(botOnly.cwd, equals(botOnly.botHome));

      final combined = KanbanCliRunner.resolveWorkspacePaths(
        rawBotHome: botRepo.path,
        rawCwd: extRepo.path,
      );
      expect(combined.botHome, equals(p.normalize(p.absolute(botRepo.path))));
      expect(combined.cwd, equals(p.normalize(p.absolute(extRepo.path))));

      final modeA = KanbanCliRunner.resolveWorkspacePaths(
        rawCwd: extRepo.path,
      );
      expect(modeA.botHome, isNull);
      expect(modeA.cwd, equals(p.normalize(p.absolute(extRepo.path))));
    });

    test('rejects invalid --bot-home, non-.jj --cwd, missing --daemon, and invalid --port with exit 64',
        () async {
      final runner = KanbanCliRunner(out: StringBuffer(), err: StringBuffer());

      // Non-existent --bot-home
      expect(
        await runner.run(<String>['--bot-home', p.join(tempDir.path, 'missing')]),
        equals(64),
      );
      // Existing dir without .jj as --bot-home
      expect(
        await runner.run(<String>['--bot-home', plainDir.path]),
        equals(64),
      );
      // Valid --bot-home with non-.jj --cwd
      expect(
        await runner.run(<String>['--bot-home', botRepo.path, '--cwd', plainDir.path]),
        equals(64),
      );
      // Invalid --port
      expect(
        await runner.run(<String>['--bot-home', botRepo.path, '--port', '70000']),
        equals(64),
      );
      // Explicit --daemon that does not exist (fail-closed, no fallback)
      expect(
        await runner.run(<String>[
          '--bot-home',
          botRepo.path,
          '--daemon',
          p.join(tempDir.path, 'nonexistent_daemon.exe'),
        ]),
        equals(64),
      );
    });

    test('resolveDaemonLaunch prioritizes devScript on Dart VM and siblingExe on AOT [TA-P4-01]',
        () {
      // Simulate workspace with BOTH devScript and build/agent_os_daemon.exe present.
      final fakeWs = Directory(p.join(tempDir.path, 'fake_ws'))..createSync();
      final devScript = File(
        p.join(fakeWs.path, 'packages', 'agent_acp', 'bin', 'agent_os_daemon.dart'),
      )
        ..createSync(recursive: true)
        ..writeAsStringSync('// daemon script');
      final buildExe = File(p.join(fakeWs.path, 'build', 'agent_os_daemon.exe'))
        ..createSync(recursive: true)
        ..writeAsStringSync('exe');

      final aotDir = Directory(p.join(tempDir.path, 'aot_bin'))..createSync();
      final siblingExe = File(p.join(aotDir.path, 'agent_os_daemon.exe'))
        ..writeAsStringSync('sibling');
      final fakeAotKanban = p.join(aotDir.path, 'acp_kanban_app.exe');

      // 1. Dart VM (`dart.exe`): devScript MUST win over buildExe!
      final vmSpec = KanbanCliRunner.resolveDaemonLaunch(
        botHome: botRepo.path,
        defaultModel: 'local-ollama/gemma4:12b',
        reasoningEffort: 'high',
        resolvedExecutableOverride: r'C:\sdk\bin\dart.exe',
        currentDirectoryOverride: fakeWs.path,
      );
      expect(vmSpec, isNotNull);
      expect(vmSpec!.executable, equals(r'C:\sdk\bin\dart.exe'));
      expect(vmSpec.arguments.first, equals('run'));
      expect(vmSpec.arguments[1], equals(p.normalize(devScript.path)));
      expect(vmSpec.arguments, containsAllInOrder(<String>['--bot-home', botRepo.path]));
      expect(
        vmSpec.arguments,
        containsAllInOrder(<String>['--default-model', 'local-ollama/gemma4:12b']),
      );
      expect(
        vmSpec.arguments,
        containsAllInOrder(<String>['--reasoning-effort', 'high']),
      );

      // 2. Dart VM without devScript: falls back to buildExe.
      devScript.deleteSync();
      final vmFallback = KanbanCliRunner.resolveDaemonLaunch(
        resolvedExecutableOverride: r'C:\sdk\bin\dart.exe',
        currentDirectoryOverride: fakeWs.path,
      );
      expect(vmFallback, isNotNull);
      expect(vmFallback!.executable, equals(p.normalize(buildExe.path)));

      // 3. Standalone AOT `.exe`: siblingExe MUST win over buildExe!
      final aotSpec = KanbanCliRunner.resolveDaemonLaunch(
        botHome: botRepo.path,
        resolvedExecutableOverride: fakeAotKanban,
        currentDirectoryOverride: fakeWs.path,
      );
      expect(aotSpec, isNotNull);
      expect(aotSpec!.executable, equals(p.normalize(siblingExe.path)));
      expect(aotSpec.arguments, containsAllInOrder(<String>['--bot-home', botRepo.path]));

      // 4. Explicit --daemon missing -> returns null (never falls back to sibling/build).
      final missingExplicit = KanbanCliRunner.resolveDaemonLaunch(
        explicitDaemonPath: p.join(tempDir.path, 'no_such_daemon.exe'),
        resolvedExecutableOverride: fakeAotKanban,
        currentDirectoryOverride: fakeWs.path,
      );
      expect(missingExplicit, isNull);
    });

    test('resolveDaemonLaunch forwards --max-context-tokens and --mcp-server [D-1211]',
        () {
      final fakeDaemon = File(p.join(tempDir.path, 'fake_daemon.exe'))
        ..writeAsStringSync('exe');
      final spec = KanbanCliRunner.resolveDaemonLaunch(
        explicitDaemonPath: fakeDaemon.path,
        maxContextTokens: 32768,
        mcpServerArgs: const <String>[
          'demo=dart run srv.dart',
          '{"name":"json_srv","command":"node","args":["s.js"]}',
        ],
      );
      expect(spec, isNotNull);
      expect(
        spec!.arguments,
        containsAllInOrder(<String>['--max-context-tokens', '32768']),
      );
      expect(
        spec.arguments,
        containsAllInOrder(<String>['--mcp-server', 'demo=dart run srv.dart']),
      );
      expect(
        spec.arguments,
        containsAllInOrder(<String>[
          '--mcp-server',
          '{"name":"json_srv","command":"node","args":["s.js"]}',
        ]),
      );
    });
  });

  group('KanbanServer & KanbanAcpBridge Workbench APIs, CSRF, Redaction & Non-Blocking Chat [D-916], [D-917]',
      () {
    late Directory tempDir;
    late _InMemoryWireHarness harness;
    late KanbanServer server;
    late Completer<void> cardGate;
    late Completer<void> cardStarted;
    late List<Map<String, dynamic>> rpcLog;
    late String secretApiKey;

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('fm_wp5_srv_');
      cardGate = Completer<void>();
      cardStarted = Completer<void>();
      rpcLog = <Map<String, dynamic>>[];
      secretApiKey = 'sk-or-v1-supersecretkey99887766';

      var sessionSeq = 0;
      final sessionActorMap = <String, Map<String, String>>{};
      final sessionEffortBySid = <String, String>{};
      List<Map<String, dynamic>> buildConfigOptionsFor(String sid) {
        final currentEffort = sessionEffortBySid[sid] ?? 'default';
        return <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'model',
            'currentValue': 'local-ollama/gemma4:12b',
            'options': <Map<String, dynamic>>[
              <String, dynamic>{
                'value': 'local-ollama/gemma4:12b',
                'name': 'gemma4:12b',
              },
            ],
          },
          <String, dynamic>{
            'id': 'reasoning_effort',
            'category': 'thought_level',
            'currentValue': currentEffort,
            'options': <Map<String, dynamic>>[
              <String, dynamic>{
                'value': 'default',
                'name': 'Default (CLI: medium)',
              },
              <String, dynamic>{'value': 'off', 'name': 'Off (Disable Thinking)'},
              <String, dynamic>{'value': 'minimal', 'name': 'Minimal'},
              <String, dynamic>{'value': 'low', 'name': 'Low'},
              <String, dynamic>{'value': 'medium', 'name': 'Medium'},
              <String, dynamic>{'value': 'high', 'name': 'High'},
              <String, dynamic>{'value': 'xhigh', 'name': 'Extra High (xhigh)'},
              <String, dynamic>{'value': 'max', 'name': 'Max'},
            ],
          },
        ];
      }
      final cards = <Map<String, dynamic>>[
        <String, dynamic>{
          'cardId': 'card_01',
          'taskId': 'card_01',
          'title': 'Existing Card',
          'state': 'review',
          'assigneePersonaId': 'implementer',
          'reviewerPersonaId': 'reviewer',
          'implementedByPersonaIds': <String>['implementer'],
          'reworkCount': 1,
          'maxReworks': 3,
          'budget': <String, dynamic>{
            'maxTotalTokens': 50000,
            'maxUncachedPromptTokens': 10000,
            'consumedTotalTokens': 4200,
            'consumedUncachedPromptTokens': 1100,
          },
        },
      ];

      final redactor = WireSecretRedactor()..registerSecret(secretApiKey);

      harness = _InMemoryWireHarness(
        cwd: tempDir.path,
        botHome: tempDir.path,
        daemonPid: 54321,
        redactor: redactor,
        onDaemonRequest: (method, params) async {
          rpcLog.add(<String, dynamic>{'method': method, 'params': params});
          switch (method) {
            case 'initialize':
              return <String, dynamic>{'protocolVersion': 1};
            case 'session/new':
              final sid = 'sess_${++sessionSeq}';
              final meta = params['_meta'] is Map
                  ? Map<String, dynamic>.from(params['_meta'] as Map)
                  : <String, dynamic>{};
              final personaId = (meta['fm_agent_os/personaId'] as String?) ?? 'default';
              final contextId = (meta['fm_agent_os/contextId'] as String?) ?? 'chat:main';
              sessionActorMap[sid] = <String, String>{
                'personaId': personaId,
                'contextId': contextId,
                'runPhase': 'task',
              };
              return <String, dynamic>{
                'sessionId': sid,
                'configOptions': buildConfigOptionsFor(sid),
                '_meta': <String, dynamic>{'fm_agent_os/runPhase': 'task'},
              };
            case '_fm_agent_os/status':
              return <String, dynamic>{
                'daemonPid': 54321,
                'board': <String, dynamic>{
                  'activeCardRuns': 0,
                  'queuedCardEvents': 0,
                  'isIdle': true,
                },
              };
            case '_fm_agent_os/processes':
              return <String, dynamic>{
                'lead': <String, dynamic>{
                  'jjChangeId': 'chg_main',
                  'jjOpId': 'op_1',
                },
                'processes': const <Map<String, dynamic>>[],
              };
            case '_fm_agent_os/persona_list':
              return <String, dynamic>{
                'botMode': true,
                'agentHomeDir': tempDir.path,
                'needsBootstrap': false,
                'personas': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'personaId': 'default',
                    'displayName': 'Partner Lead',
                    'personalSkillCount': 1,
                  },
                  <String, dynamic>{
                    'personaId': 'architect',
                    'displayName': 'System Architect',
                    'personalSkillCount': 2,
                  },
                  <String, dynamic>{
                    'personaId': 'implementer',
                    'displayName': 'Implementer',
                    'personalSkillCount': 1,
                  },
                ],
              };
            case '_fm_agent_os/persona_inspect':
              return <String, dynamic>{
                'personaId': params['personaId'],
                'effectiveModel': 'local-ollama/gemma4:12b',
                'files': <String, dynamic>{
                  'SOUL.md': <String, dynamic>{
                    'exists': true,
                    'charCount': 40,
                    'content': 'Soul notes with leaked $secretApiKey token',
                  },
                },
                'personalSkills': const <Map<String, dynamic>>[],
                'sharedSkills': const <Map<String, dynamic>>[],
                'proposals': const <Map<String, dynamic>>[],
              };
            case '_fm_agent_os/context_reload':
              return <String, dynamic>{'ok': true, 'reloaded': true};
            case '_fm_agent_os/board_list':
              return <String, dynamic>{
                'mode': 'mode_b',
                'cards': cards,
                'isIdle': true,
                'activeCardRuns': 0,
              };
            case '_fm_agent_os/board_create':
              final created = <String, dynamic>{
                'cardId': params['cardId'] ?? 'card_02',
                'title': params['title'],
                'description': params['description'],
                'acceptanceCriteria': params['acceptanceCriteria'],
                'assigneePersonaId': params['assigneePersonaId'],
                'reviewerPersonaId': params['reviewerPersonaId'],
                if (params['assignedReasoningEffort'] != null)
                  'assignedReasoningEffort': params['assignedReasoningEffort'],
                'state': params['autoStart'] == true ? 'ready' : 'backlog',
                'budget': params['budget'] ?? <String, dynamic>{},
              };
              cards.add(created);
              return <String, dynamic>{
                'card': created,
                'autoStarted': params['autoStart'] == true,
              };
            case '_fm_agent_os/board_transition':
              if (params['actorType'] == 'bot' &&
                  params['actorPersonaId'] == 'implementer' &&
                  params['toState'] == 'done') {
                throw const WireJsonRpcException(
                  WireJsonRpcErrorCodes.serverError,
                  'Self-approval denied',
                  data: <String, dynamic>{
                    'reason': 'SEGREGATION_OF_DUTIES_VIOLATION',
                    'errorCode': 'EPERM',
                  },
                );
              }
              return <String, dynamic>{
                'ok': true,
                'card': <String, dynamic>{
                  'cardId': params['cardId'],
                  'state': params['toState'],
                },
              };
            case '_fm_agent_os/board_answer_input':
              return <String, dynamic>{
                'ok': true,
                'card': <String, dynamic>{
                  'cardId': params['cardId'],
                  'state': 'in_progress',
                },
                'resumed': true,
              };
            case '_fm_agent_os/growth_timeline':
              return <String, dynamic>{
                'commits': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'changeId': 'chg_growth_1',
                    'description': '[growth:implementer] promote: fast_test',
                    'personaId': 'implementer',
                    'changedFiles': <String>['profiles/implementer/skills/fast_test/SKILL.md'],
                  },
                ],
                'conflictPendingJobs': const <Map<String, dynamic>>[],
                'sharedSkillProposals': const <Map<String, dynamic>>[],
              };
            case '_fm_agent_os/growth_revert':
              return <String, dynamic>{
                'revertedChangeId': params['changeId'],
                'revertCommitChangeId': 'chg_revert_1',
                'personaId': 'implementer',
              };
            case '_fm_agent_os/skill_promote_shared':
              return <String, dynamic>{
                'ok': true,
                'personaId': params['personaId'],
                'skillName': params['skillName'],
                'jjChangeId': 'chg_shared_1',
              };
            case 'session/prompt':
              final sid = params['sessionId'] as String;
              final meta = params['_meta'] is Map
                  ? Map<String, dynamic>.from(params['_meta'] as Map)
                  : <String, dynamic>{};
              // If this is a card run via FIFO queue, hold until cardGate completes!
              if (meta['fm_agent_os/taskId'] != null) {
                if (!cardStarted.isCompleted) {
                  cardStarted.complete();
                }
                await cardGate.future;
                return <String, dynamic>{'stopReason': 'end_turn'};
              }
              // Concurrent high-priority chat prompt completes immediately!
              final actor = sessionActorMap[sid] ??
                  <String, String>{
                    'personaId': 'default',
                    'contextId': 'chat:main',
                    'runPhase': 'task',
                  };
              harness.daemonPeer.sendNotification('session/update', <String, dynamic>{
                'sessionId': sid,
                'update': <String, dynamic>{
                  'sessionUpdate': 'agent_message_chunk',
                  'content': <String, dynamic>{
                    'type': 'text',
                    'text': 'Reply from ${actor['personaId']} (secret=$secretApiKey)',
                  },
                  '_meta': <String, dynamic>{
                    'fm_agent_os/actor': actor,
                  },
                },
              });
              return <String, dynamic>{'stopReason': 'end_turn'};
            case '_fm_agent_os/jj_diff':
              return <String, dynamic>{'diff': '+ok', 'conflictedFiles': const <String>[]};
            case '_fm_agent_os/stack_edit':
              return <String, dynamic>{'ok': true};
            case '_fm_agent_os/signal':
              return <String, dynamic>{'ok': true};
            case '_fm_agent_os/stack_update':
              return <String, dynamic>{
                'ok': true,
                'taskId': params['taskId'],
                if (params['reasoningEffort'] != null)
                  'assignedReasoningEffort': params['reasoningEffort'],
              };
            case '_fm_agent_os/tx_squash':
              return <String, dynamic>{'ok': true};
            case 'session/set_config_option':
              final targetSid = params['sessionId'] as String? ?? 'sess_1';
              if (params['configId'] == 'reasoning_effort') {
                final val = params['value'] as String? ?? 'default';
                sessionEffortBySid[targetSid] = val;
              }
              return <String, dynamic>{
                'configOptions': buildConfigOptionsFor(targetSid),
              };
            default:
              throw WireJsonRpcException(
                WireJsonRpcErrorCodes.methodNotFound,
                'Method not found: $method',
              );
          }
        },
      );

      await harness.bridge.connect();
      server = await KanbanServer.start(
        bridge: harness.bridge,
        port: 0,
        out: StringBuffer(),
        err: StringBuffer(),
      );
    });

    tearDown(() async {
      if (!cardGate.isCompleted) {
        cardGate.complete();
      }
      await server.shutdown();
      await harness.dispose();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('enforces CSRF token & Origin 403 across ALL existing + new API routes and /ws',
        () async {
      final getRoutes = <String>[
        '/api/state',
        '/api/personas',
        '/api/personas/inspect?personaId=default',
        '/api/growth/timeline',
      ];
      final postRoutes = <String>[
        '/api/cards',
        '/api/cards/run',
        '/api/cards/edit',
        '/api/model',
        '/api/reasoning_effort',
        '/api/signal',
        '/api/diff',
        '/api/permissions/respond',
        '/api/squash',
        '/api/shutdown',
        '/api/chat/send',
        '/api/chat/cancel',
        '/api/personas/reload',
        '/api/board/create',
        '/api/board/transition',
        '/api/board/answer',
        '/api/growth/revert',
        '/api/skills/promote',
      ];

      for (final route in getRoutes) {
        final noTok = await _httpCall(server.port, 'GET', route);
        expect(noTok.status, equals(403), reason: 'GET $route missing token');
        final wrongTok = await _httpCall(
          server.port,
          'GET',
          route,
          headers: <String, String>{'X-CSRF-Token': 'bad'},
        );
        expect(wrongTok.status, equals(403), reason: 'GET $route wrong token');
        final badOrigin = await _httpCall(
          server.port,
          'GET',
          route,
          headers: <String, String>{
            'X-CSRF-Token': server.csrfToken,
            'Origin': 'http://evil.example',
          },
        );
        expect(badOrigin.status, equals(403), reason: 'GET $route foreign origin');
      }

      for (final route in postRoutes) {
        final noTok = await _httpCall(
          server.port,
          'POST',
          route,
          jsonBody: <String, dynamic>{},
        );
        expect(noTok.status, equals(403), reason: 'POST $route missing token');
        final badOrigin = await _httpCall(
          server.port,
          'POST',
          route,
          headers: <String, String>{
            'X-CSRF-Token': server.csrfToken,
            'Origin': 'http://evil.example',
          },
          jsonBody: <String, dynamic>{},
        );
        expect(badOrigin.status, equals(403), reason: 'POST $route foreign origin');
      }

      // WS without token or with foreign Origin rejected.
      await expectLater(
        WebSocket.connect('ws://127.0.0.1:${server.port}/ws'),
        throwsA(isA<WebSocketException>()),
      );
      await expectLater(
        WebSocket.connect(
          'ws://127.0.0.1:${server.port}/ws?token=${server.csrfToken}',
          headers: <String, dynamic>{'Origin': 'http://evil.example'},
        ),
        throwsA(isA<WebSocketException>()),
      );
    });

    test('concurrent chat (default & @architect) completes while card run is gated, with secret redaction & WS actor tags',
        () async {
      final csrf = <String, String>{
        'X-CSRF-Token': server.csrfToken,
        'Origin': 'http://127.0.0.1:${server.port}',
      };

      // Connect WS and collect frames
      final ws = await WebSocket.connect(
        'ws://127.0.0.1:${server.port}/ws?token=${server.csrfToken}',
        headers: <String, dynamic>{
          'Origin': 'http://127.0.0.1:${server.port}',
        },
      );
      final wsFrames = <Map<String, dynamic>>[];
      final wsSub = ws.listen((raw) {
        wsFrames.add(Map<String, dynamic>.from(jsonDecode(raw as String) as Map));
      });
      addTearDown(() async {
        await wsSub.cancel();
        await ws.close();
      });

      // Verify GET /api/state preserves legacy snapshot structure + new fields
      final stateRes = await _httpCall(server.port, 'GET', '/api/state', headers: csrf);
      expect(stateRes.status, equals(200));
      expect(stateRes.json!['type'], equals('snapshot'));
      expect(stateRes.json!['session'], isA<Map<String, dynamic>>());
      expect(stateRes.json!['daemonPid'], equals(54321));
      expect(stateRes.json!['serverPid'], equals(pid));
      expect(stateRes.json!['botMode'], isTrue);
      expect((stateRes.json!['personas'] as List).length, equals(3));

      // Start a card run that blocks on cardGate
      final runRes = await _httpCall(
        server.port,
        'POST',
        '/api/cards/run',
        headers: csrf,
        jsonBody: <String, dynamic>{'taskId': 'card_01', 'prompt': 'Long card run'},
      );
      expect(runRes.status, equals(200));
      await cardStarted.future.timeout(const Duration(seconds: 3));
      expect(harness.bridge.hasActiveRun, isTrue);

      // While card_01 is STILL blocked, send concurrent chat to @architect (via mention)
      final archChat = await _httpCall(
        server.port,
        'POST',
        '/api/chat/send',
        headers: csrf,
        jsonBody: <String, dynamic>{'message': '@architect design check'},
      );
      expect(archChat.status, equals(200));
      expect(archChat.json!['personaId'], equals('architect'));
      expect(archChat.json!['contextId'], equals('chat:main'));
      expect(cardGate.isCompleted, isFalse);

      // Send chat with unknown @override -> must NOT misroute; falls back to 'default'
      final defaultChat = await _httpCall(
        server.port,
        'POST',
        '/api/chat/send',
        headers: csrf,
        jsonBody: <String, dynamic>{'message': '@override void build() {}'},
      );
      expect(defaultChat.status, equals(200));
      expect(defaultChat.json!['personaId'], equals('default'));
      expect(cardGate.isCompleted, isFalse);

      // Release card gate now that both chats proved non-blocking completion
      cardGate.complete();

      // Verify WS received actor-tagged session_update and redacted secrets
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(wsFrames.first['type'], equals('snapshot'));
      final serializedWs = jsonEncode(wsFrames);
      expect(serializedWs, isNot(contains(secretApiKey)));
      expect(serializedWs, contains('<REDACTED>'));
      final archUpdate = wsFrames.where(
        (f) => f['type'] == 'session_update' && f['personaId'] == 'architect',
      );
      expect(archUpdate, isNotEmpty);

      // Verify HTTP response redaction on /api/personas/inspect
      final inspectRes = await _httpCall(
        server.port,
        'GET',
        '/api/personas/inspect?personaId=architect',
        headers: csrf,
      );
      expect(inspectRes.status, equals(200));
      expect(inspectRes.body, isNot(contains(secretApiKey)));
      expect(inspectRes.body, contains('<REDACTED>'));
    });

    test('round-trips all 11 new workbench APIs and maps SoD violation to 403',
        () async {
      final csrf = <String, String>{'X-CSRF-Token': server.csrfToken};

      expect(
        (await _httpCall(server.port, 'GET', '/api/personas', headers: csrf)).status,
        equals(200),
      );
      expect(
        (await _httpCall(
          server.port,
          'POST',
          '/api/personas/reload',
          headers: csrf,
          jsonBody: <String, dynamic>{'personaId': 'architect'},
        ))
            .status,
        equals(200),
      );
      expect(
        (await _httpCall(
          server.port,
          'POST',
          '/api/chat/cancel',
          headers: csrf,
          jsonBody: <String, dynamic>{'personaId': 'default'},
        ))
            .status,
        equals(200),
      );

      final created = await _httpCall(
        server.port,
        'POST',
        '/api/board/create',
        headers: csrf,
        jsonBody: <String, dynamic>{
          'title': 'Implement Auth',
          'description': 'Add auth module',
          'acceptanceCriteria': 'Tests pass',
          'assigneePersonaId': 'implementer',
          'reviewerPersonaId': 'reviewer',
          'autoStart': true,
          'budget': <String, dynamic>{
            'maxTotalTokens': 40000,
            'maxUncachedPromptTokens': 8000,
          },
        },
      );
      expect(created.status, equals(200));
      expect(created.json!['autoStarted'], isTrue);

      // Bot self-approval returns 403 + SEGREGATION_OF_DUTIES_VIOLATION
      final sodDenied = await _httpCall(
        server.port,
        'POST',
        '/api/board/transition',
        headers: csrf,
        jsonBody: <String, dynamic>{
          'cardId': 'card_01',
          'toState': 'done',
          'actorType': 'bot',
          'actorPersonaId': 'implementer',
        },
      );
      expect(sodDenied.status, equals(403));
      expect(sodDenied.json!['reason'], equals('SEGREGATION_OF_DUTIES_VIOLATION'));

      // Human approval succeeds
      final humanApproved = await _httpCall(
        server.port,
        'POST',
        '/api/board/transition',
        headers: csrf,
        jsonBody: <String, dynamic>{
          'cardId': 'card_01',
          'toState': 'done',
        },
      );
      expect(humanApproved.status, equals(200));

      // Answer needs_input with updatedBudget
      final answered = await _httpCall(
        server.port,
        'POST',
        '/api/board/answer',
        headers: csrf,
        jsonBody: <String, dynamic>{
          'cardId': 'card_01',
          'answerText': 'Proceed with option A',
          'updatedBudget': <String, dynamic>{'maxUncachedPromptTokens': 20000},
        },
      );
      expect(answered.status, equals(200));
      expect(answered.json!['resumed'], isTrue);

      // Growth timeline, revert, and shared skill promotion
      final timeline = await _httpCall(
        server.port,
        'GET',
        '/api/growth/timeline',
        headers: csrf,
      );
      expect(timeline.status, equals(200));
      expect((timeline.json!['commits'] as List).length, equals(1));

      final reverted = await _httpCall(
        server.port,
        'POST',
        '/api/growth/revert',
        headers: csrf,
        jsonBody: <String, dynamic>{'changeId': 'chg_growth_1', 'reason': 'rollback'},
      );
      expect(reverted.status, equals(200));
      expect(reverted.json!['revertCommitChangeId'], equals('chg_revert_1'));

      final promoted = await _httpCall(
        server.port,
        'POST',
        '/api/skills/promote',
        headers: csrf,
        jsonBody: <String, dynamic>{
          'personaId': 'implementer',
          'skillName': 'fast_test',
        },
      );
      expect(promoted.status, equals(200));
      expect(promoted.json!['jjChangeId'], equals('chg_shared_1'));
    });

    test(
        'reasoning effort: getState(), POST /api/reasoning_effort (primary, default reset, Bot Mode personaId/contextId, taskId, 400), and card/run/chat propagation [D-1012]',
        () async {
      final csrf = <String, String>{'X-CSRF-Token': server.csrfToken};

      // 1. Initial getState() exposes currentReasoningEffort & availableReasoningEfforts
      final initialState = await _httpCall(server.port, 'GET', '/api/state', headers: csrf);
      expect(initialState.status, equals(200));
      final initialSession = initialState.json!['session'] as Map<String, dynamic>;
      expect(initialSession['currentReasoningEffort'], equals('default'));
      final efforts = (initialSession['availableReasoningEfforts'] as List)
          .cast<Map<String, dynamic>>();
      expect(efforts.length, equals(8));
      expect(efforts.first['value'], equals('default'));
      expect(efforts.first['name'], equals('Default (CLI: medium)'));

      // 2. Primary session update to 'xhigh' -> syncs getState()
      final setHigh = await _httpCall(
        server.port,
        'POST',
        '/api/reasoning_effort',
        headers: csrf,
        jsonBody: <String, dynamic>{'reasoningEffort': ' XHIGH '},
      );
      expect(setHigh.status, equals(200));
      final afterHigh = await _httpCall(server.port, 'GET', '/api/state', headers: csrf);
      expect(
        (afterHigh.json!['session'] as Map)['currentReasoningEffort'],
        equals('xhigh'),
      );

      // 3. Reset to 'default' -> stays 'default' (does NOT roll back to CLI 'medium')
      final resetDefault = await _httpCall(
        server.port,
        'POST',
        '/api/reasoning_effort',
        headers: csrf,
        jsonBody: <String, dynamic>{'reasoningEffort': 'default'},
      );
      expect(resetDefault.status, equals(200));
      final afterDefault = await _httpCall(server.port, 'GET', '/api/state', headers: csrf);
      expect(
        (afterDefault.json!['session'] as Map)['currentReasoningEffort'],
        equals('default'),
      );

      // 4. Bot Mode optional personaId / contextId targets actor session without clobbering primary
      final setActorEffort = await _httpCall(
        server.port,
        'POST',
        '/api/reasoning_effort',
        headers: csrf,
        jsonBody: <String, dynamic>{
          'personaId': 'architect',
          'contextId': 'chat:design',
          'reasoningEffort': 'high',
        },
      );
      expect(setActorEffort.status, equals(200));
      final actorSetCalls = rpcLog
          .where((e) =>
              e['method'] == 'session/set_config_option' &&
              (e['params'] as Map)['configId'] == 'reasoning_effort' &&
              (e['params'] as Map)['value'] == 'high')
          .toList();
      expect(actorSetCalls, hasLength(1));
      expect(
        (actorSetCalls.first['params'] as Map)['sessionId'],
        isNot(equals(harness.bridge.sessionId)),
      );
      // Primary session remains 'default'
      expect(harness.bridge.currentReasoningEffort, equals('default'));

      // 5. taskId update delegates to _fm_agent_os/stack_update
      final setTaskEffort = await _httpCall(
        server.port,
        'POST',
        '/api/reasoning_effort',
        headers: csrf,
        jsonBody: <String, dynamic>{
          'taskId': 'card_01',
          'reasoningEffort': 'low',
        },
      );
      expect(setTaskEffort.status, equals(200));
      expect(
        rpcLog.any((e) =>
            e['method'] == '_fm_agent_os/stack_update' &&
            (e['params'] as Map)['taskId'] == 'card_01' &&
            (e['params'] as Map)['reasoningEffort'] == 'low'),
        isTrue,
      );

      // 6. Invalid / missing / non-string reasoningEffort -> 400 Bad Request
      for (final badBody in <Map<String, dynamic>>[
        <String, dynamic>{},
        <String, dynamic>{'reasoningEffort': ''},
        <String, dynamic>{'reasoningEffort': 42},
        <String, dynamic>{'reasoningEffort': 'ultra'},
        <String, dynamic>{'reasoningEffort': 'high', 'personaId': 123},
      ]) {
        final badRes = await _httpCall(
          server.port,
          'POST',
          '/api/reasoning_effort',
          headers: csrf,
          jsonBody: badBody,
        );
        expect(badRes.status, equals(400), reason: 'Expected 400 for $badBody');
      }

      // 7. Card creation (/api/board/create) propagates assignedReasoningEffort
      final boardCreated = await _httpCall(
        server.port,
        'POST',
        '/api/board/create',
        headers: csrf,
        jsonBody: <String, dynamic>{
          'title': 'Effort Card',
          'assignedReasoningEffort': 'high',
        },
      );
      expect(boardCreated.status, equals(200));
      expect(
        (boardCreated.json!['card'] as Map)['assignedReasoningEffort'],
        equals('high'),
      );

      // 8. Card run (/api/cards/run) propagates reasoningEffort to _meta and rejects invalid with 400
      final badRun = await _httpCall(
        server.port,
        'POST',
        '/api/cards/run',
        headers: csrf,
        jsonBody: <String, dynamic>{
          'taskId': 'card_01',
          'reasoningEffort': 'invalid_effort',
        },
      );
      expect(badRun.status, equals(400));

      cardGate.complete();
      final goodRun = await _httpCall(
        server.port,
        'POST',
        '/api/cards/run',
        headers: csrf,
        jsonBody: <String, dynamic>{
          'taskId': 'card_01',
          'prompt': 'Run with effort',
          'reasoningEffort': 'minimal',
        },
      );
      expect(goodRun.status, equals(200));
      await cardStarted.future.timeout(const Duration(seconds: 3));
      expect(
        rpcLog.any((e) =>
            e['method'] == 'session/prompt' &&
            ((e['params'] as Map)['_meta'] as Map)['fm_agent_os/reasoningEffortOverride'] ==
                'minimal'),
        isTrue,
      );

      // 9. Chat send (/api/chat/send) propagates reasoningEffortOverride to _meta
      final chatRes = await _httpCall(
        server.port,
        'POST',
        '/api/chat/send',
        headers: csrf,
        jsonBody: <String, dynamic>{
          'message': 'Quick check',
          'reasoningEffort': 'off',
        },
      );
      expect(chatRes.status, equals(200));
      expect(
        rpcLog.any((e) =>
            e['method'] == 'session/prompt' &&
            ((e['params'] as Map)['_meta'] as Map)['fm_agent_os/reasoningEffortOverride'] ==
                'off'),
        isTrue,
      );

      // 10. config_option_update notification syncs currentReasoningEffort
      harness.daemonPeer.sendNotification('session/update', <String, dynamic>{
        'sessionId': harness.bridge.sessionId,
        'update': <String, dynamic>{
          'sessionUpdate': 'config_option_update',
          'configOptions': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'reasoning_effort',
              'category': 'thought_level',
              'currentValue': 'max',
              'options': efforts,
            },
          ],
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(harness.bridge.currentReasoningEffort, equals('max'));
    });

    test('Mode A transparently falls back to stack_* on -32601 Method not found [D-916]',
        () async {
      final legacyCards = <Map<String, dynamic>>[
        <String, dynamic>{
          'taskId': 'legacy_1',
          'title': 'Legacy Task',
          'state': 'todo',
        },
      ];
      final legacyHarness = _InMemoryWireHarness(
        cwd: tempDir.path,
        botHome: null,
        onDaemonRequest: (method, params) async {
          switch (method) {
            case 'initialize':
              return <String, dynamic>{'protocolVersion': 1};
            case 'session/new':
              return <String, dynamic>{'sessionId': 'sess_legacy'};
            case '_fm_agent_os/stack_list':
              return <String, dynamic>{'tasks': legacyCards};
            case '_fm_agent_os/stack_create':
              final t = <String, dynamic>{
                'taskId': 'legacy_2',
                'title': params['title'],
                'state': 'todo',
              };
              legacyCards.add(t);
              return <String, dynamic>{'task': t};
            case '_fm_agent_os/processes':
              return <String, dynamic>{
                'lead': <String, dynamic>{'jjChangeId': 'chg_leg'},
                'processes': const <Map<String, dynamic>>[],
              };
            default:
              throw WireJsonRpcException(
                WireJsonRpcErrorCodes.methodNotFound,
                'Method not found: $method',
              );
          }
        },
      );
      addTearDown(legacyHarness.dispose);

      await legacyHarness.bridge.connect();
      final state = await legacyHarness.bridge.getState();
      expect(state['type'], equals('snapshot'));
      expect(state['mode'], equals('mode_a'));
      expect(state['botMode'], isFalse);
      expect((state['cards'] as List).length, equals(1));
      expect(((state['cards'] as List).first as Map)['taskId'], equals('legacy_1'));

      // createBoardCard also falls back seamlessly to stack_create
      final created = await legacyHarness.bridge.createBoardCard(title: 'Second Legacy');
      expect((created['task'] as Map)['taskId'], equals('legacy_2'));
    });

    test(
        'KanbanServer single-boundary redaction masks HTTP responses, FormatException, WireJsonRpcException, WS snapshot & WS events [D-1202]',
        () async {
      const secret = 'super-secret-kanban-token-9988';
      final redactor = WireSecretRedactor(initialSecrets: const <String>[secret]);
      final redactionHarness = _InMemoryWireHarness(
        cwd: tempDir.path,
        botHome: tempDir.path,
        redactor: redactor,
        onDaemonRequest: (method, params) async {
          switch (method) {
            case 'initialize':
              return <String, dynamic>{'protocolVersion': 1};
            case 'session/new':
              return <String, dynamic>{'sessionId': 'sess_redact'};
            case '_fm_agent_os/board_list':
              return <String, dynamic>{
                'cards': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'cardId': 'c1',
                    'title': 'Card with $secret',
                    'state': 'todo',
                  },
                ],
              };
            case '_fm_agent_os/processes':
              return <String, dynamic>{
                'lead': <String, dynamic>{
                  'jjChangeId': 'chg_r',
                  'note': 'Lead saw $secret',
                },
                'processes': const <Map<String, dynamic>>[],
              };
            case '_fm_agent_os/persona_list':
              return <String, dynamic>{'personas': const <Map<String, dynamic>>[]};
            case '_fm_agent_os/board_transition':
              throw const WireJsonRpcException(
                -32000,
                'Transition rejected for $secret',
                data: <String, dynamic>{
                  'reason': 'INVALID_BOARD_TRANSITION',
                  'detail': 'token=$secret',
                },
              );
            default:
              return <String, dynamic>{'ok': true};
          }
        },
      );
      addTearDown(redactionHarness.dispose);
      await redactionHarness.bridge.connect();

      final server = await KanbanServer.start(
        bridge: redactionHarness.bridge,
        port: 0,
        out: StringBuffer(),
        err: StringBuffer(),
      );
      addTearDown(server.shutdown);

      final headers = <String, String>{
        'origin': 'http://127.0.0.1:${server.port}',
        'x-csrf-token': server.csrfToken,
      };

      // 1. HTTP normal JSON response (/api/state)
      final stateRes = await _httpCall(
        server.port,
        'GET',
        '/api/state',
        headers: headers,
      );
      expect(stateRes.status, equals(HttpStatus.ok));
      expect(stateRes.body, isNot(contains(secret)));
      expect(stateRes.body, contains('<REDACTED>'));

      // 2. HTTP FormatException error response
      final fmtRes = await _httpCall(
        server.port,
        'POST',
        '/api/reasoning_effort',
        headers: headers,
        jsonBody: <String, dynamic>{
          'reasoningEffort': 'high',
          'taskId': 123, // triggers FormatException
        },
      );
      expect(fmtRes.status, equals(HttpStatus.badRequest));

      // Send raw malformed JSON containing secret to trigger FormatException with secret text
      final rawClient = HttpClient();
      try {
        final req = await rawClient.openUrl(
          'POST',
          Uri.parse('http://127.0.0.1:${server.port}/api/cards'),
        );
        headers.forEach((k, v) => req.headers.set(k, v));
        req.headers.contentType = ContentType.json;
        req.write('{broken $secret');
        final res = await req.close();
        final body = await utf8.decoder.bind(res).join();
        expect(res.statusCode, equals(HttpStatus.badRequest));
        expect(body, isNot(contains(secret)));
      } finally {
        rawClient.close(force: true);
      }

      // 3. HTTP WireJsonRpcException error response (message + data)
      final rpcErrRes = await _httpCall(
        server.port,
        'POST',
        '/api/board/transition',
        headers: headers,
        jsonBody: <String, dynamic>{'cardId': 'c1', 'toState': 'done'},
      );
      expect(rpcErrRes.status, equals(HttpStatus.conflict));
      expect(rpcErrRes.body, isNot(contains(secret)));
      expect(rpcErrRes.body, contains('<REDACTED>'));

      // 4. WebSocket initial snapshot & live event broadcast
      final wsMessages = <String>[];
      final ws = await WebSocket.connect(
        'ws://127.0.0.1:${server.port}/ws?token=${server.csrfToken}',
        headers: <String, dynamic>{'origin': 'http://127.0.0.1:${server.port}'},
      );
      addTearDown(ws.close);
      final gotInitial = Completer<void>();
      final gotUpdate = Completer<void>();
      ws.listen((dynamic raw) {
        final text = raw.toString();
        wsMessages.add(text);
        if (!gotInitial.isCompleted) {
          gotInitial.complete();
        } else if (!gotUpdate.isCompleted) {
          gotUpdate.complete();
        }
      });

      await gotInitial.future.timeout(const Duration(seconds: 5));
      expect(wsMessages.first, isNot(contains(secret)));
      expect(wsMessages.first, contains('<REDACTED>'));

      redactionHarness.daemonPeer.sendNotification('session/update', <String, dynamic>{
        'sessionId': 'sess_redact',
        'update': <String, dynamic>{
          'sessionUpdate': 'agent_message_chunk',
          'content': <String, dynamic>{
            'type': 'text',
            'text': 'Streamed chunk with $secret',
          },
        },
      });
      await gotUpdate.future.timeout(const Duration(seconds: 5));
      expect(wsMessages.last, isNot(contains(secret)));
      expect(wsMessages.last, contains('<REDACTED>'));
    });
  });
}
