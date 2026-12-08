import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_wire/agent_wire.dart';
import 'package:agent_workbench/agent_workbench.dart';
import 'package:test/test.dart';

import 'support/workbench_test_support.dart';

class _MockRenewalDaemonHarness {
  _MockRenewalDaemonHarness._({
    required this.pair,
    required this.daemonPeer,
    required this.bridge,
    required this.server,
    required this.recordedRequests,
  });

  final InMemoryByteStreamPair pair;
  final WireJsonRpcPeer daemonPeer;
  final KanbanAcpBridge bridge;
  final KanbanServer server;
  final List<({String method, Map<String, dynamic> params})> recordedRequests;

  static Future<_MockRenewalDaemonHarness> start({
    required String cwd,
    String? botHome,
    WireSecretRedactor? redactor,
    Future<Object?> Function(
      String method,
      Map<String, dynamic> params,
      WireJsonRpcPeer daemonPeer,
    )? customHandler,
  }) async {
    final pair = InMemoryByteStreamPair();
    final recorded = <({String method, Map<String, dynamic> params})>[];
    var sessionSeq = 0;

    final daemonPeer = WireJsonRpcPeer(
      input: pair.daemonIn,
      output: pair.daemonOut,
    );
    daemonPeer.onRequest = (String method, Map<String, dynamic> params) async {
      recorded.add((method: method, params: Map<String, dynamic>.from(params)));
      if (customHandler != null) {
        final handled = await customHandler(method, params, daemonPeer);
        if (handled != _unhandledSentinel) {
          return handled;
        }
      }
      switch (method) {
        case 'initialize':
          return <String, dynamic>{
            'protocolVersion': 1,
            'serverInfo': <String, dynamic>{'name': 'mock_renewal_daemon'},
          };
        case 'session/new':
          final sid = 'sess_${++sessionSeq}';
          return <String, dynamic>{
            'sessionId': sid,
            'configOptions': const <Map<String, dynamic>>[],
            '_meta': const <String, dynamic>{'fm_agent_os/runPhase': 'task'},
          };
        case '_fm_agent_os/board_list':
          return <String, dynamic>{
            'cards': const <Map<String, dynamic>>[],
            'mode': botHome != null ? 'bot' : 'mode_a',
            'isIdle': true,
            'activeCardRuns': 0,
          };
        case '_fm_agent_os/processes':
          return <String, dynamic>{
            'lead': <String, dynamic>{
              'pid': 1,
              'state': 'idle',
              'jjChangeId': 'chg_initial',
              'jjOpId': 'op_initial',
            },
            'processes': const <Map<String, dynamic>>[],
          };
        case '_fm_agent_os/status':
          return <String, dynamic>{'daemonPid': 4242};
        case '_fm_agent_os/persona_list':
          return <String, dynamic>{
            'botMode': true,
            'needsBootstrap': false,
            'personas': const <Map<String, dynamic>>[
              <String, dynamic>{'personaId': 'default', 'displayName': 'Default'},
              <String, dynamic>{'personaId': 'architect', 'displayName': 'Architect'},
              <String, dynamic>{'personaId': 'implementer', 'displayName': 'Implementer'},
            ],
          };
        case '_fm_agent_os/growth_timeline':
          return <String, dynamic>{
            'commits': const <Map<String, dynamic>>[],
            'conflictPendingJobs': const <Map<String, dynamic>>[],
            'sharedSkillProposals': const <Map<String, dynamic>>[],
          };
        case 'session/prompt':
          return <String, dynamic>{'stopReason': 'end_turn'};
        default:
          throw WireJsonRpcException(
            WireJsonRpcErrorCodes.methodNotFound,
            'Method not found: $method',
          );
      }
    };

    final clientPeer = WireJsonRpcPeer(
      input: pair.clientIn,
      output: pair.clientOut,
    );
    final bridge = KanbanAcpBridge.fromPeer(
      peer: clientPeer,
      cwd: cwd,
      botHome: botHome,
      redactor: redactor,
      daemonPid: 4242,
    );
    await bridge.connect();

    final server = await KanbanServer.start(
      bridge: bridge,
      port: 0,
      out: StringBuffer(),
      err: StringBuffer(),
    );

    return _MockRenewalDaemonHarness._(
      pair: pair,
      daemonPeer: daemonPeer,
      bridge: bridge,
      server: server,
      recordedRequests: recorded,
    );
  }

  Future<void> close() async {
    await server.shutdown();
    await daemonPeer.close();
    await pair.close();
  }
}

const Object _unhandledSentinel = Object();

void main() {
  group('WP-5 Renewal REST API CSRF / Origin & Redaction Security [D-1416], [D-1417]', () {
    test(
      'All 19 new /api/* routes reject missing token, mutated token, and foreign Origin with 403 and zero RPC side effects',
      () async {
        final harness = await _MockRenewalDaemonHarness.start(
          cwd: r'C:\repo_a',
          botHome: r'C:\bot_home',
        );
        addTearDown(harness.close);

        final initialCount = harness.recordedRequests.length;
        final validToken = harness.server.csrfToken;
        final mutatedToken =
            '${validToken.substring(0, validToken.length - 1)}${validToken.endsWith('a') ? 'b' : 'a'}';

        final routes = <({String method, String path, Map<String, dynamic>? body})>[
          // 5 new GET routes
          (method: 'GET', path: '/api/workspace/browse?path=C:/repo_a', body: null),
          (method: 'GET', path: '/api/chat/history?mode=single&personaId=default', body: null),
          (method: 'GET', path: '/api/shared_boards', body: null),
          (method: 'GET', path: '/api/shared_boards/get?boardId=notes', body: null),
          (method: 'GET', path: '/api/growth/status?limit=10', body: null),
          // 14 new POST routes
          (method: 'POST', path: '/api/workspace/switch', body: <String, dynamic>{'cwd': r'C:\repo_b'}),
          (method: 'POST', path: '/api/chat/group/send', body: <String, dynamic>{'message': 'hi', 'maxBotTurns': 3}),
          (method: 'POST', path: '/api/chat/group/cancel', body: <String, dynamic>{}),
          (method: 'POST', path: '/api/board/update', body: <String, dynamic>{'cardId': 'c1', 'title': 'Updated'}),
          (method: 'POST', path: '/api/board/reorder', body: <String, dynamic>{'orderedCardIds': <String>['c1']}),
          (method: 'POST', path: '/api/board/decompose', body: <String, dynamic>{'requirementText': 'Build X'}),
          (
            method: 'POST',
            path: '/api/board/batch_create',
            body: <String, dynamic>{
              'items': <Map<String, dynamic>>[
                <String, dynamic>{'title': 'Sub 1'},
              ],
            },
          ),
          (
            method: 'POST',
            path: '/api/shared_boards/save',
            body: <String, dynamic>{'boardId': 'notes', 'contentMarkdown': '# Hi'},
          ),
          (method: 'POST', path: '/api/shared_boards/activate', body: <String, dynamic>{'boardId': 'notes'}),
          (method: 'POST', path: '/api/shared_boards/delete', body: <String, dynamic>{'boardId': 'notes'}),
          (method: 'POST', path: '/api/personas/create', body: <String, dynamic>{'personaId': 'qa'}),
          (method: 'POST', path: '/api/personas/update', body: <String, dynamic>{'personaId': 'default'}),
          (method: 'POST', path: '/api/personas/delete', body: <String, dynamic>{'personaId': 'qa'}),
          (method: 'POST', path: '/api/growth/reflect', body: <String, dynamic>{'personaId': 'default'}),
        ];

        expect(routes, hasLength(19));

        for (final route in routes) {
          // 1. Missing X-CSRF-Token
          final rMissing = await loopbackHttpJsonRequest(
            harness.server.port,
            route.method,
            route.path,
            jsonBody: route.body,
          );
          expect(
            rMissing.status,
            equals(403),
            reason: 'Missing token must 403 on ${route.method} ${route.path}',
          );

          // 2. Single-character mutated token
          final rMutated = await loopbackHttpJsonRequest(
            harness.server.port,
            route.method,
            route.path,
            headers: <String, String>{'X-CSRF-Token': mutatedToken},
            jsonBody: route.body,
          );
          expect(
            rMutated.status,
            equals(403),
            reason: 'Mutated token must 403 on ${route.method} ${route.path}',
          );

          // 3. Foreign Origin with valid token
          final rOrigin = await loopbackHttpJsonRequest(
            harness.server.port,
            route.method,
            route.path,
            headers: <String, String>{
              'X-CSRF-Token': validToken,
              'Origin': 'http://evil.example',
            },
            jsonBody: route.body,
          );
          expect(
            rOrigin.status,
            equals(403),
            reason: 'Foreign Origin must 403 on ${route.method} ${route.path}',
          );
        }

        expect(
          harness.recordedRequests.length,
          equals(initialCount),
          reason: 'Rejected 403 requests must not invoke any daemon RPC.',
        );
      },
    );

    test(
      'HTTP responses and WebSocket renewal notifications redact registered secrets via single boundary',
      () async {
        const dummySecret = 'sk-dummy-renewal-secret-99887766';
        final redactor = WireSecretRedactor(
          initialSecrets: const <String>[dummySecret],
        );

        final harness = await _MockRenewalDaemonHarness.start(
          cwd: r'C:\repo_a',
          botHome: r'C:\bot_home',
          redactor: redactor,
          customHandler: (method, params, _) async {
            switch (method) {
              case '_fm_agent_os/chat_history':
                return <String, dynamic>{
                  'streamContextId': 'chat:direct:default',
                  'mode': 'single',
                  'personaId': 'default',
                  'isGroupActive': false,
                  'entries': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'kind': 'bot_message',
                      'text': 'Leaked key $dummySecret in history',
                    },
                  ],
                };
              case '_fm_agent_os/shared_board_get':
                return <String, dynamic>{
                  'activeBoardId': 'notes',
                  'board': <String, dynamic>{
                    'boardId': 'notes',
                    'contentMarkdown': 'Secret token: $dummySecret',
                  },
                };
              case '_fm_agent_os/growth_status':
                return <String, dynamic>{
                  'personas': const <Map<String, dynamic>>[],
                  'recentJobs': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'jobId': 'job_1',
                      'errorMessage': 'Auth failed with $dummySecret',
                    },
                  ],
                };
              case '_fm_agent_os/workspace_browse':
                return <String, dynamic>{
                  'currentPath': 'C:/work/$dummySecret',
                  'entries': const <Map<String, dynamic>>[],
                };
              default:
                return _unhandledSentinel;
            }
          },
        );
        addTearDown(harness.close);

        final csrf = <String, String>{'X-CSRF-Token': harness.server.csrfToken};

        // Connect WebSocket and listen for all 4 renewal notifications.
        final ws = await WebSocket.connect(
          'ws://127.0.0.1:${harness.server.port}/ws?token=${harness.server.csrfToken}',
        );
        final wsEvents = <Map<String, dynamic>>[];
        final receivedFour = Completer<void>();
        final sub = ws.listen((raw) {
          final decoded = jsonDecode(raw as String) as Map<String, dynamic>;
          wsEvents.add(decoded);
          final types = wsEvents.map((e) => e['type']).toSet();
          if (types.containsAll(const <String>{
                'chat_event',
                'shared_board_event',
                'persona_event',
                'workspace_event',
              }) &&
              !receivedFour.isCompleted) {
            receivedFour.complete();
          }
        });
        addTearDown(() async {
          await sub.cancel();
          await ws.close();
        });

        // Verify HTTP redaction across renewal GET routes.
        for (final path in const <String>[
          '/api/chat/history?mode=single&personaId=default',
          '/api/shared_boards/get?boardId=notes',
          '/api/growth/status?limit=5',
          '/api/workspace/browse',
        ]) {
          final res = await loopbackHttpJsonRequest(
            harness.server.port,
            'GET',
            path,
            headers: csrf,
          );
          expect(res.status, equals(200));
          expect(res.body, isNot(contains(dummySecret)));
          expect(res.body, contains('<REDACTED>'));
        }

        // Emit all 4 renewal daemon notifications containing the secret.
        harness.daemonPeer.sendNotification('_fm_agent_os/chat_event', <String, dynamic>{
          'eventKind': 'message_appended',
          'text': 'chat $dummySecret',
        });
        harness.daemonPeer.sendNotification('_fm_agent_os/shared_board_event', <String, dynamic>{
          'eventKind': 'updated',
          'boardId': 'notes',
          'note': 'board $dummySecret',
        });
        harness.daemonPeer.sendNotification('_fm_agent_os/persona_event', <String, dynamic>{
          'eventKind': 'persona_updated',
          'personaId': 'default',
          'detail': 'persona $dummySecret',
        });
        harness.daemonPeer.sendNotification('_fm_agent_os/workspace_event', <String, dynamic>{
          'cwd': r'C:\repo_a',
          'agentHomeDir': r'C:\bot_home',
          'note': 'ws $dummySecret',
        });

        await receivedFour.future.timeout(const Duration(seconds: 3));
        final joinedWs = jsonEncode(wsEvents);
        expect(joinedWs, isNot(contains(dummySecret)));
        expect(joinedWs, contains('<REDACTED>'));
      },
    );
  });

  group('WP-5 Dynamic Workspace Switch & Single-Chat Routing [D-1416], [D-1417]', () {
    test(
      'Dynamic switchWorkspace attaches botHome (Mode A -> Mode C), switches repoA -> repoB, preserves state on NOT_A_JJ_REPO error, and clears idle actor session caches',
      () async {
        var currentCwd = r'C:\repo_a';
        String? currentBotHome;

        final harness = await _MockRenewalDaemonHarness.start(
          cwd: currentCwd,
          botHome: null,
          customHandler: (method, params, _) async {
            if (method == '_fm_agent_os/workspace_switch') {
              final targetCwd = (params['cwd'] as String?) ?? currentCwd;
              if (targetCwd.contains('not_jj')) {
                throw const WireJsonRpcException(
                  WireJsonRpcErrorCodes.invalidParams,
                  'Not a jj repository',
                  data: <String, dynamic>{
                    'code': 'EINVAL',
                    'reason': 'NOT_A_JJ_REPO',
                  },
                );
              }
              currentCwd = targetCwd;
              if (params.containsKey('agentHomeDir')) {
                final h = params['agentHomeDir'] as String?;
                currentBotHome = (h != null && h.isNotEmpty) ? h : null;
              }
              return <String, dynamic>{
                'ok': true,
                'cwd': currentCwd,
                'agentHomeDir': currentBotHome,
                'botMode': currentBotHome != null,
                'mode': currentBotHome != null ? 'mode_c' : 'mode_a',
                'needsBootstrap': false,
                'jjChangeId': currentCwd.endsWith('repo_b') ? 'chg_repo_b' : 'chg_repo_a',
                'jjOpId': 'op_switched',
                'reboundChatSessionCount': 1,
                'activeCardRunsPreserved': 0,
              };
            }
            return _unhandledSentinel;
          },
        );
        addTearDown(harness.close);

        final csrf = <String, String>{'X-CSRF-Token': harness.server.csrfToken};

        // Initially Mode A.
        expect(harness.bridge.isBotMode, isFalse);
        expect(harness.bridge.cwd, equals(r'C:\repo_a'));

        // Attach botHome dynamically -> Mode A -> Mode C triggers primary session/new with chat:direct:default.
        final attachRes = await loopbackHttpJsonRequest(
          harness.server.port,
          'POST',
          '/api/workspace/switch',
          headers: csrf,
          jsonBody: <String, dynamic>{
            'cwd': r'C:\repo_a',
            'botHome': r'C:\bot_home',
          },
        );
        expect(attachRes.status, equals(200));
        expect(harness.bridge.isBotMode, isTrue);
        expect(harness.bridge.botHome, equals(r'C:\bot_home'));

        final sessionNewsAfterAttach = harness.recordedRequests
            .where((r) => r.method == 'session/new')
            .toList();
        expect(sessionNewsAfterAttach.length, equals(2));
        final reopenedMeta =
            sessionNewsAfterAttach.last.params['_meta'] as Map<String, dynamic>;
        expect(reopenedMeta['fm_agent_os/contextId'], equals('chat:direct:default'));

        // Open a non-primary actor session (architect) before switching to repo_b.
        await harness.bridge.sendChatPrompt(
          message: 'hello architect',
          targetPersonaId: 'architect',
        );
        final sessionNewsBeforeRepoB = harness.recordedRequests
            .where((r) => r.method == 'session/new')
            .length;

        // Invalid non-jj switch must fail with 400 and leave bridge state untouched.
        final failRes = await loopbackHttpJsonRequest(
          harness.server.port,
          'POST',
          '/api/workspace/switch',
          headers: csrf,
          jsonBody: <String, dynamic>{'cwd': r'C:\not_jj_dir'},
        );
        expect(failRes.status, equals(400));
        expect(failRes.json!['reason'], equals('NOT_A_JJ_REPO'));
        expect(harness.bridge.cwd, equals(r'C:\repo_a'));
        expect(harness.bridge.botHome, equals(r'C:\bot_home'));

        // Switch repo_a -> repo_b.
        final switchRes = await loopbackHttpJsonRequest(
          harness.server.port,
          'POST',
          '/api/workspace/switch',
          headers: csrf,
          jsonBody: <String, dynamic>{'cwd': r'C:\repo_b'},
        );
        expect(switchRes.status, equals(200));
        expect(harness.bridge.cwd, equals(r'C:\repo_b'));

        final stateRes = await loopbackHttpJsonRequest(
          harness.server.port,
          'GET',
          '/api/state',
          headers: csrf,
        );
        expect(stateRes.status, equals(200));
        expect(stateRes.json!['session']['cwd'], equals(r'C:\repo_b'));
        expect(stateRes.json!['recentWorkspaces'], containsAllInOrder(<String>[r'C:\repo_b', r'C:\repo_a']));
        expect(stateRes.json!['activeGroupChat'], isFalse);

        // Sending to architect again must re-open a new session under repo_b (idle cache cleared).
        await harness.bridge.sendChatPrompt(
          message: 'hello architect in repo_b',
          targetPersonaId: 'architect',
        );
        final sessionNewsAfterRepoB = harness.recordedRequests
            .where((r) => r.method == 'session/new')
            .toList();
        expect(sessionNewsAfterRepoB.length, equals(sessionNewsBeforeRepoB + 1));
        expect(sessionNewsAfterRepoB.last.params['cwd'], equals(r'C:\repo_b'));
      },
    );

    test(
      'Single-chat pins targetPersonaId / chat:direct:* without @mention hijacking, keeps legacy chat:main fallback, and normalizes Mode A to chat:direct:mode_a',
      () async {
        // 1. Mode B/C
        final botHarness = await _MockRenewalDaemonHarness.start(
          cwd: r'C:\repo_a',
          botHome: r'C:\bot_home',
        );
        addTearDown(botHarness.close);

        // Explicit targetPersonaId with leading @implementer must stay on architect.
        final pinned = await botHarness.bridge.sendChatPrompt(
          message: '@implementer please check this with architect',
          targetPersonaId: 'architect',
        );
        expect(pinned['personaId'], equals('architect'));
        expect(pinned['contextId'], equals('chat:direct:architect'));
        final pinnedReq = botHarness.recordedRequests
            .lastWhere((r) => r.method == 'session/prompt');
        final pinnedMeta = pinnedReq.params['_meta'] as Map<String, dynamic>;
        expect(pinnedMeta['fm_agent_os/targetPersonaId'], equals('architect'));
        expect(pinnedMeta['fm_agent_os/contextId'], equals('chat:direct:architect'));

        // Explicit chat:direct:architect contextId without targetPersonaId must also stay on architect.
        final pinnedByCtx = await botHarness.bridge.sendChatPrompt(
          message: '@implementer do not hijack',
          contextId: 'chat:direct:architect',
        );
        expect(pinnedByCtx['personaId'], equals('architect'));
        expect(pinnedByCtx['contextId'], equals('chat:direct:architect'));

        // Legacy call (no targetPersonaId, default contextId='chat:main') preserves @mention routing.
        final legacy = await botHarness.bridge.sendChatPrompt(
          message: '@implementer legacy route',
        );
        expect(legacy['personaId'], equals('implementer'));
        expect(legacy['contextId'], equals('chat:main'));

        // 2. Mode A
        final modeAHarness = await _MockRenewalDaemonHarness.start(
          cwd: r'C:\repo_a',
          botHome: null,
        );
        addTearDown(modeAHarness.close);

        final modeAChat = await modeAHarness.bridge.sendChatPrompt(
          message: '@architect hello mode a',
        );
        expect(modeAChat['personaId'], equals('mode_a'));
        expect(modeAChat['contextId'], equals('chat:direct:mode_a'));
        final modeAReq = modeAHarness.recordedRequests
            .lastWhere((r) => r.method == 'session/prompt');
        final modeAMeta = modeAReq.params['_meta'] as Map<String, dynamic>;
        expect(modeAMeta['fm_agent_os/contextId'], equals('chat:direct:mode_a'));
      },
    );
  });

  group('WP-5 Renewal REST Endpoints Round-Trip & Error Mapping [D-1417]', () {
    test(
      'All 19 renewal REST endpoints forward parameters to ACP RPCs and map error reasons to 400/403/404/409',
      () async {
        String? forcedErrorReason;

        final harness = await _MockRenewalDaemonHarness.start(
          cwd: r'C:\repo_a',
          botHome: r'C:\bot_home',
          customHandler: (method, params, _) async {
            if (forcedErrorReason != null && method.startsWith('_fm_agent_os/')) {
              final reason = forcedErrorReason!;
              forcedErrorReason = null;
              throw WireJsonRpcException(
                WireJsonRpcErrorCodes.serverError,
                'Forced error: $reason',
                data: <String, dynamic>{'code': 'EERR', 'reason': reason},
              );
            }
            switch (method) {
              case '_fm_agent_os/workspace_browse':
                return <String, dynamic>{
                  'currentPath': params['path'] ?? r'C:\repo_a',
                  'entries': const <Map<String, dynamic>>[],
                };
              case '_fm_agent_os/chat_history':
                return <String, dynamic>{
                  'streamContextId': params['mode'] == 'group'
                      ? 'chat:group'
                      : 'chat:direct:${params['personaId'] ?? 'default'}',
                  'mode': params['mode'],
                  'entries': const <Map<String, dynamic>>[],
                };
              case '_fm_agent_os/group_chat_send':
                return <String, dynamic>{
                  'ok': true,
                  'groupRunId': 'grp_1',
                  'botTurnsExecuted': 2,
                  'maxBotTurns': params['maxBotTurns'],
                  'stopReason': 'converged_all_pass',
                  'speakers': const <String>['architect', 'implementer'],
                };
              case '_fm_agent_os/group_chat_cancel':
                return <String, dynamic>{'ok': true, 'cancelled': true};
              case '_fm_agent_os/board_update':
                return <String, dynamic>{
                  'card': <String, dynamic>{
                    'cardId': params['cardId'],
                    'title': params['title'] ?? 'Updated',
                  },
                };
              case '_fm_agent_os/board_reorder':
                return <String, dynamic>{
                  'cards': <Map<String, dynamic>>[
                    <String, dynamic>{'cardId': 'c2', 'sortOrder': 10},
                    <String, dynamic>{'cardId': 'c1', 'sortOrder': 20},
                  ],
                };
              case '_fm_agent_os/board_decompose_preview':
                return <String, dynamic>{
                  'preview': <String, dynamic>{
                    'previewId': 'dec_1',
                    'subtasks': const <Map<String, dynamic>>[],
                  },
                };
              case '_fm_agent_os/board_batch_create':
                return <String, dynamic>{
                  'cards': <Map<String, dynamic>>[
                    <String, dynamic>{'cardId': 'c_batch_1', 'title': 'Sub 1'},
                  ],
                };
              case '_fm_agent_os/shared_board_list':
                return <String, dynamic>{
                  'activeBoardId': 'notes',
                  'boards': const <Map<String, dynamic>>[],
                };
              case '_fm_agent_os/shared_board_get':
                return <String, dynamic>{
                  'activeBoardId': 'notes',
                  'board': <String, dynamic>{
                    'boardId': params['boardId'] ?? 'notes',
                    'contentMarkdown': '# Notes',
                  },
                };
              case '_fm_agent_os/shared_board_save':
                return <String, dynamic>{
                  'activeBoardId': params['boardId'] ?? 'notes',
                  'board': <String, dynamic>{
                    'boardId': params['boardId'] ?? 'notes',
                    'contentMarkdown': params['contentMarkdown'] ?? '',
                  },
                };
              case '_fm_agent_os/shared_board_set_active':
                return <String, dynamic>{
                  'activeBoardId': params['boardId'],
                  'board': <String, dynamic>{'boardId': params['boardId']},
                };
              case '_fm_agent_os/shared_board_delete':
                return <String, dynamic>{
                  'deleted': true,
                  'boardId': params['boardId'],
                  'activeBoardId': null,
                };
              case '_fm_agent_os/persona_create':
                return <String, dynamic>{
                  'created': true,
                  'persona': <String, dynamic>{'personaId': params['personaId']},
                };
              case '_fm_agent_os/persona_update':
                return <String, dynamic>{
                  'reloadedSessionCount': 1,
                  'persona': <String, dynamic>{'personaId': params['personaId']},
                };
              case '_fm_agent_os/persona_delete':
                return <String, dynamic>{
                  'deleted': true,
                  'personaId': params['personaId'],
                };
              case '_fm_agent_os/growth_status':
                return <String, dynamic>{
                  'personas': const <Map<String, dynamic>>[],
                  'recentJobs': const <Map<String, dynamic>>[],
                  'limitEcho': params['recentJobLimit'],
                };
              case '_fm_agent_os/reflect':
                return <String, dynamic>{
                  'ok': true,
                  'personaId': params['personaId'],
                  'hasSessionId': params.containsKey('sessionId'),
                };
              default:
                return _unhandledSentinel;
            }
          },
        );
        addTearDown(harness.close);

        final csrf = <String, String>{'X-CSRF-Token': harness.server.csrfToken};

        // Round-trip success checks
        final browse = await loopbackHttpJsonRequest(
          harness.server.port,
          'GET',
          '/api/workspace/browse?path=C:/repo_a',
          headers: csrf,
        );
        expect(browse.status, equals(200));

        final history = await loopbackHttpJsonRequest(
          harness.server.port,
          'GET',
          '/api/chat/history?mode=group&limit=50',
          headers: csrf,
        );
        expect(history.status, equals(200));
        expect(history.json!['streamContextId'], equals('chat:group'));

        final badHistoryMode = await loopbackHttpJsonRequest(
          harness.server.port,
          'GET',
          '/api/chat/history?mode=invalid',
          headers: csrf,
        );
        expect(badHistoryMode.status, equals(400));

        final grpSend = await loopbackHttpJsonRequest(
          harness.server.port,
          'POST',
          '/api/chat/group/send',
          headers: csrf,
          jsonBody: <String, dynamic>{'message': 'Discuss', 'maxBotTurns': 4},
        );
        expect(grpSend.status, equals(200));
        expect(grpSend.json!['stopReason'], equals('converged_all_pass'));

        final badTurns = await loopbackHttpJsonRequest(
          harness.server.port,
          'POST',
          '/api/chat/group/send',
          headers: csrf,
          jsonBody: <String, dynamic>{'message': 'Discuss', 'maxBotTurns': 99},
        );
        expect(badTurns.status, equals(400));

        final grpCancel = await loopbackHttpJsonRequest(
          harness.server.port,
          'POST',
          '/api/chat/group/cancel',
          headers: csrf,
          jsonBody: <String, dynamic>{},
        );
        expect(grpCancel.status, equals(200));

        final upd = await loopbackHttpJsonRequest(
          harness.server.port,
          'POST',
          '/api/board/update',
          headers: csrf,
          jsonBody: <String, dynamic>{'cardId': 'c1', 'title': 'Renamed'},
        );
        expect(upd.status, equals(200));
        expect(upd.json!['card']['taskId'], equals('c1'));

        final reord = await loopbackHttpJsonRequest(
          harness.server.port,
          'POST',
          '/api/board/reorder',
          headers: csrf,
          jsonBody: <String, dynamic>{'orderedCardIds': <String>['c2', 'c1']},
        );
        expect(reord.status, equals(200));
        expect((reord.json!['cards'] as List).first['taskId'], equals('c2'));

        final dec = await loopbackHttpJsonRequest(
          harness.server.port,
          'POST',
          '/api/board/decompose',
          headers: csrf,
          jsonBody: <String, dynamic>{'requirementText': 'Split task'},
        );
        expect(dec.status, equals(200));

        final emptyBatch = await loopbackHttpJsonRequest(
          harness.server.port,
          'POST',
          '/api/board/batch_create',
          headers: csrf,
          jsonBody: <String, dynamic>{'items': const <Map<String, dynamic>>[]},
        );
        expect(emptyBatch.status, equals(400));

        final batch = await loopbackHttpJsonRequest(
          harness.server.port,
          'POST',
          '/api/board/batch_create',
          headers: csrf,
          jsonBody: <String, dynamic>{
            'items': <Map<String, dynamic>>[
              <String, dynamic>{'title': 'Sub 1'},
            ],
          },
        );
        expect(batch.status, equals(200));
        expect((batch.json!['cards'] as List).first['taskId'], equals('c_batch_1'));

        final sbList = await loopbackHttpJsonRequest(
          harness.server.port,
          'GET',
          '/api/shared_boards',
          headers: csrf,
        );
        expect(sbList.status, equals(200));

        final sbGet = await loopbackHttpJsonRequest(
          harness.server.port,
          'GET',
          '/api/shared_boards/get?boardId=notes',
          headers: csrf,
        );
        expect(sbGet.status, equals(200));

        final sbSave = await loopbackHttpJsonRequest(
          harness.server.port,
          'POST',
          '/api/shared_boards/save',
          headers: csrf,
          jsonBody: <String, dynamic>{'boardId': 'notes', 'contentMarkdown': '# Hello'},
        );
        expect(sbSave.status, equals(200));

        final sbAct = await loopbackHttpJsonRequest(
          harness.server.port,
          'POST',
          '/api/shared_boards/activate',
          headers: csrf,
          jsonBody: <String, dynamic>{'boardId': 'notes'},
        );
        expect(sbAct.status, equals(200));

        final sbDel = await loopbackHttpJsonRequest(
          harness.server.port,
          'POST',
          '/api/shared_boards/delete',
          headers: csrf,
          jsonBody: <String, dynamic>{'boardId': 'notes'},
        );
        expect(sbDel.status, equals(200));

        final pCreate = await loopbackHttpJsonRequest(
          harness.server.port,
          'POST',
          '/api/personas/create',
          headers: csrf,
          jsonBody: <String, dynamic>{'personaId': 'qa_bot'},
        );
        expect(pCreate.status, equals(200));

        final pUpdate = await loopbackHttpJsonRequest(
          harness.server.port,
          'POST',
          '/api/personas/update',
          headers: csrf,
          jsonBody: <String, dynamic>{'personaId': 'qa_bot', 'displayName': 'QA'},
        );
        expect(pUpdate.status, equals(200));

        final pDelete = await loopbackHttpJsonRequest(
          harness.server.port,
          'POST',
          '/api/personas/delete',
          headers: csrf,
          jsonBody: <String, dynamic>{'personaId': 'qa_bot'},
        );
        expect(pDelete.status, equals(200));

        final gStatus = await loopbackHttpJsonRequest(
          harness.server.port,
          'GET',
          '/api/growth/status?limit=15',
          headers: csrf,
        );
        expect(gStatus.status, equals(200));
        expect(gStatus.json!['limitEcho'], equals(15));

        final gReflect = await loopbackHttpJsonRequest(
          harness.server.port,
          'POST',
          '/api/growth/reflect',
          headers: csrf,
          jsonBody: <String, dynamic>{'personaId': 'implementer', 'wait': true},
        );
        expect(gReflect.status, equals(200));
        expect(gReflect.json!['personaId'], equals('implementer'));
        expect(gReflect.json!['hasSessionId'], isFalse);

        // Error reason -> HTTP status mapping checks
        final errorCases = <({String reason, int expectedStatus, String path, Map<String, dynamic> body})>[
          (reason: 'BOT_MODE_REQUIRED', expectedStatus: 403, path: '/api/shared_boards/save', body: <String, dynamic>{'contentMarkdown': 'x'}),
          (reason: 'SEGREGATION_OF_DUTIES_VIOLATION', expectedStatus: 403, path: '/api/board/update', body: <String, dynamic>{'cardId': 'c1'}),
          (reason: 'PERSONA_ALREADY_EXISTS', expectedStatus: 409, path: '/api/personas/create', body: <String, dynamic>{'personaId': 'dup'}),
          (reason: 'PERSONA_IN_USE', expectedStatus: 409, path: '/api/personas/delete', body: <String, dynamic>{'personaId': 'busy'}),
          (reason: 'GROUP_CHAT_ALREADY_ACTIVE', expectedStatus: 409, path: '/api/chat/group/send', body: <String, dynamic>{'message': 'hi'}),
          (reason: 'CANNOT_RETARGET_ACTIVE_CARD', expectedStatus: 409, path: '/api/board/update', body: <String, dynamic>{'cardId': 'c1'}),
          (reason: 'CARD_NOT_FOUND', expectedStatus: 404, path: '/api/board/update', body: <String, dynamic>{'cardId': 'missing'}),
          (reason: 'SHARED_BOARD_NOT_FOUND', expectedStatus: 404, path: '/api/shared_boards/delete', body: <String, dynamic>{'boardId': 'missing'}),
          (reason: 'DIRECTORY_NOT_FOUND', expectedStatus: 404, path: '/api/workspace/switch', body: <String, dynamic>{'cwd': r'C:\nope'}),
        ];

        for (final c in errorCases) {
          forcedErrorReason = c.reason;
          final res = await loopbackHttpJsonRequest(
            harness.server.port,
            'POST',
            c.path,
            headers: csrf,
            jsonBody: c.body,
          );
          expect(
            res.status,
            equals(c.expectedStatus),
            reason: 'Reason ${c.reason} should map to HTTP ${c.expectedStatus}',
          );
          expect(res.json!['reason'], equals(c.reason));
        }
      },
    );
  });
}
