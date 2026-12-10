import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_wire/agent_wire.dart';
import 'package:agent_workbench/agent_workbench.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/workbench_test_support.dart';

const Object _unhandled = Object();

class _ImprovementHarness {
  _ImprovementHarness._({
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

  static Future<_ImprovementHarness> start({
    required String cwd,
    String? botHome,
    String permissionPolicy = 'interactive',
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
    var chatMaxSteps = 64;
    var kanbanMaxSteps = 200;

    final daemonPeer = WireJsonRpcPeer(
      input: pair.daemonIn,
      output: pair.daemonOut,
    );
    daemonPeer.onRequest = (String method, Map<String, dynamic> params) async {
      recorded.add((method: method, params: Map<String, dynamic>.from(params)));
      if (customHandler != null) {
        final handled = await customHandler(method, params, daemonPeer);
        if (!identical(handled, _unhandled)) {
          return handled;
        }
      }
      switch (method) {
        case 'initialize':
          return <String, dynamic>{
            'protocolVersion': 1,
            'serverInfo': <String, dynamic>{'name': 'mock_improvement_daemon'},
          };
        case 'session/new':
          final sid = 'sess_${++sessionSeq}';
          return <String, dynamic>{
            'sessionId': sid,
            'configOptions': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'model',
                'currentValue': 'local-ollama/gemma4:12b',
                'options': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'value': 'local-ollama/gemma4:12b',
                    'name': 'local-ollama/gemma4:12b',
                  },
                  <String, dynamic>{
                    'value': 'openai/gpt-5.4',
                    'name': 'openai/gpt-5.4',
                  },
                ],
              },
            ],
            '_meta': const <String, dynamic>{'fm_agent_os/runPhase': 'task'},
          };
        case 'session/set_config_option':
          return <String, dynamic>{
            'configOptions': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'model',
                'currentValue': params['value'] == 'default'
                    ? 'local-ollama/gemma4:12b'
                    : params['value'],
                'options': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'value': 'local-ollama/gemma4:12b',
                    'name': 'local-ollama/gemma4:12b',
                  },
                  <String, dynamic>{
                    'value': 'openai/gpt-5.4',
                    'name': 'openai/gpt-5.4',
                  },
                ],
              },
            ],
          };
        case '_fm_agent_os/runtime_settings_get':
          return <String, dynamic>{
            'chatMaxStepsPerTurn': chatMaxSteps,
            'kanbanMaxStepsPerTurn': kanbanMaxSteps,
            'minAllowedStepsPerTurn': 1,
            'maxAllowedStepsPerTurn': 1000,
            'explicitMaxSyscallsPerTurn': null,
            'cliExplicitModel': null,
            'startupFallbackModel': null,
            'defaultModelId': 'local-ollama/gemma4:12b',
          };
        case '_fm_agent_os/runtime_settings_set':
          if (params['chatMaxStepsPerTurn'] is int) {
            chatMaxSteps = params['chatMaxStepsPerTurn'] as int;
          }
          if (params['kanbanMaxStepsPerTurn'] is int) {
            kanbanMaxSteps = params['kanbanMaxStepsPerTurn'] as int;
          }
          return <String, dynamic>{
            'chatMaxStepsPerTurn': chatMaxSteps,
            'kanbanMaxStepsPerTurn': kanbanMaxSteps,
            'minAllowedStepsPerTurn': 1,
            'maxAllowedStepsPerTurn': 1000,
            'explicitMaxSyscallsPerTurn': null,
            'cliExplicitModel': null,
            'startupFallbackModel': null,
            'defaultModelId': 'local-ollama/gemma4:12b',
          };
        case '_fm_agent_os/board_list':
          return <String, dynamic>{
            'cards': const <Map<String, dynamic>>[],
            'mode': botHome != null ? 'bot' : 'mode_a',
            'isIdle': true,
            'activeCardRuns': 0,
          };
        case '_fm_agent_os/board_answer_input':
          return <String, dynamic>{
            'resumed': true,
            'card': <String, dynamic>{
              'cardId': params['cardId'],
              'title': 'Resumed Card',
              'state': 'in_progress',
            },
          };
        case '_fm_agent_os/board_run_review':
          return <String, dynamic>{
            'ok': true,
            'waited': params['wait'] == true,
            'card': <String, dynamic>{
              'cardId': params['cardId'],
              'title': 'Reviewed Card',
              'state': 'review',
              'reviewerPersonaId': params['reviewerPersonaId'] ?? 'reviewer',
            },
          };
        case '_fm_agent_os/processes':
          return <String, dynamic>{
            'lead': <String, dynamic>{
              'pid': 1,
              'state': 'idle',
              'jjChangeId': 'chg_1',
              'jjOpId': 'op_1',
            },
            'processes': const <Map<String, dynamic>>[],
          };
        case '_fm_agent_os/status':
          return <String, dynamic>{
            'daemonPid': 5151,
            'runtimeSettings': <String, dynamic>{
              'chatMaxStepsPerTurn': chatMaxSteps,
              'kanbanMaxStepsPerTurn': kanbanMaxSteps,
              'minAllowedStepsPerTurn': 1,
              'maxAllowedStepsPerTurn': 1000,
              'cliExplicitModel': null,
              'startupFallbackModel': null,
              'defaultModelId': 'local-ollama/gemma4:12b',
            },
            'primarySessionModel': <String, dynamic>{
              'effectiveModel': 'local-ollama/gemma4:12b',
              'selectedLayer': 'default_model',
              'sessionSelectedModel': null,
            },
            'board': <String, dynamic>{
              'activeCardIds': const <String>[],
              'activeReviewCardIds': const <String>['card_rev_active'],
            },
          };
        case '_fm_agent_os/persona_list':
          return <String, dynamic>{
            'botMode': true,
            'needsBootstrap': false,
            'personas': const <Map<String, dynamic>>[
              <String, dynamic>{
                'personaId': 'default',
                'displayName': 'Default',
                'effectiveModel': 'local-ollama/gemma4:12b',
                'baseEffectiveModel': 'local-ollama/gemma4:12b',
                'baseModelResolutionLayer': 'default_model',
                'sessionSelectedModel': null,
              },
              <String, dynamic>{
                'personaId': 'architect',
                'displayName': 'Architect',
                'effectiveModel': 'openai/gpt-5.4',
                'baseEffectiveModel': 'openai/gpt-5.4',
                'baseModelResolutionLayer': 'persona_preferred_model',
                'sessionSelectedModel': null,
              },
            ],
          };
        case '_fm_agent_os/growth_timeline':
          return <String, dynamic>{
            'commits': const <Map<String, dynamic>>[],
            'conflictPendingJobs': const <Map<String, dynamic>>[],
            'sharedSkillProposals': const <Map<String, dynamic>>[],
          };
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
      permissionPolicy: permissionPolicy,
      redactor: redactor,
      daemonPid: 5151,
    );
    await bridge.connect();

    final server = await KanbanServer.start(
      bridge: bridge,
      port: 0,
      out: StringBuffer(),
      err: StringBuffer(),
    );

    return _ImprovementHarness._(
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

Future<({int statusCode, Map<String, dynamic> body, String rawBody})> _httpJson(
  int port,
  String method,
  String path, {
  String? csrfToken,
  String? origin,
  Map<String, dynamic>? body,
}) async {
  final client = HttpClient();
  try {
    final req = await client.openUrl(
      method,
      Uri.parse('http://127.0.0.1:$port$path'),
    );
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
    final res = await req.close();
    final raw = await utf8.decoder.bind(res).join();
    Map<String, dynamic> decoded = <String, dynamic>{};
    if (raw.trim().isNotEmpty) {
      final parsed = jsonDecode(raw);
      if (parsed is Map) {
        decoded = Map<String, dynamic>.from(parsed);
      }
    }
    return (statusCode: res.statusCode, body: decoded, rawBody: raw);
  } finally {
    client.close(force: true);
  }
}

void main() {
  group('WP-4 KanbanCliRunner --kanban-max-steps [D-1505]', () {
    test(
      'resolveDaemonLaunch omits --kanban-max-steps when null and forwards it when explicitly set',
      () {
        final tempDir = Directory.systemTemp.createTempSync('fm_cli_kmax_');
        addTearDown(() => safeDeleteDir(tempDir));
        final fakeDaemon = File(p.join(tempDir.path, 'agent_os_daemon.exe'))
          ..writeAsStringSync('stub');

        final withoutFlag = KanbanCliRunner.resolveDaemonLaunch(
          explicitDaemonPath: fakeDaemon.path,
          maxSteps: 64,
        );
        expect(withoutFlag, isNotNull);
        expect(withoutFlag!.arguments, isNot(contains('--kanban-max-steps')));

        final withFlag = KanbanCliRunner.resolveDaemonLaunch(
          explicitDaemonPath: fakeDaemon.path,
          maxSteps: 64,
          kanbanMaxSteps: 250,
        );
        expect(withFlag, isNotNull);
        final idx = withFlag!.arguments.indexOf('--kanban-max-steps');
        expect(idx, greaterThanOrEqualTo(0));
        expect(withFlag.arguments[idx + 1], equals('250'));
      },
    );

    test(
      'run() rejects invalid --kanban-max-steps (0, 1001, non-integer) with exit code 64',
      () async {
        final tempDir = Directory.systemTemp.createTempSync('fm_cli_kmax_bad_');
        addTearDown(() => safeDeleteDir(tempDir));
        Directory(p.join(tempDir.path, '.jj')).createSync(recursive: true);

        for (final bad in const <String>['0', '-5', '1001', 'abc']) {
          final err = StringBuffer();
          final runner = KanbanCliRunner(out: StringBuffer(), err: err);
          final code = await runner.run(<String>[
            '--cwd',
            tempDir.path,
            '--kanban-max-steps',
            bad,
          ]);
          expect(code, equals(64), reason: 'Expected 64 for --kanban-max-steps=$bad');
          expect(err.toString(), contains('--kanban-max-steps'));
        }
      },
    );
  });

  group('WP-4 Dynamic Auto-Approve (allow_once) & Pending Drain [D-1514], [D-1515], [REQ-01]', () {
    test(
      'interactive pendingPermissions drain immediately with allow_once on autoApprove=true, auto-approve new requests with allow_once + log event, and revert to interactive immediately on autoApprove=false',
      () async {
        final harness = await _ImprovementHarness.start(
          cwd: r'C:\repo_auto',
          botHome: r'C:\bot_auto',
          permissionPolicy: 'interactive',
        );
        addTearDown(harness.close);

        final receivedEvents = <Map<String, dynamic>>[];
        final sub = harness.bridge.events.listen(receivedEvents.add);
        addTearDown(sub.cancel);

        // 1. Initial state is interactive / autoApprove=false
        final st0 = await _httpJson(
          harness.server.port,
          'GET',
          '/api/state',
          csrfToken: harness.server.csrfToken,
        );
        expect(st0.statusCode, equals(200));
        expect(st0.body['permissionPolicy'], equals('interactive'));
        expect(st0.body['autoApprove'], isFalse);

        // 2. Two pending permission requests accumulate in interactive mode
        final perm1Future = harness.daemonPeer.sendRequest(
          'session/request_permission',
          <String, dynamic>{
            'sessionId': harness.bridge.sessionId,
            'toolCall': <String, dynamic>{'toolCallId': 'tc_1', 'title': 'Run cmd 1'},
            'options': const <Map<String, dynamic>>[],
          },
        );
        final perm2Future = harness.daemonPeer.sendRequest(
          'session/request_permission',
          <String, dynamic>{
            'sessionId': harness.bridge.sessionId,
            'toolCall': <String, dynamic>{'toolCallId': 'tc_2', 'title': 'Run cmd 2'},
            'options': const <Map<String, dynamic>>[],
          },
        );

        await Future<void>.delayed(const Duration(milliseconds: 50));
        final stPending = await _httpJson(
          harness.server.port,
          'GET',
          '/api/state',
          csrfToken: harness.server.csrfToken,
        );
        expect((stPending.body['pendingPermissions'] as List), hasLength(2));

        // 3. Toggle ON -> drains both with 'allow_once' (NEVER 'allow_always')
        final toggleOn = await _httpJson(
          harness.server.port,
          'POST',
          '/api/permissions/policy',
          csrfToken: harness.server.csrfToken,
          body: <String, dynamic>{'autoApprove': true},
        );
        expect(toggleOn.statusCode, equals(200));
        expect(toggleOn.body['permissionPolicy'], equals('allow_once'));
        expect(toggleOn.body['autoApprove'], isTrue);
        expect(toggleOn.body['resolvedCount'], equals(2));

        final res1 = await perm1Future as Map<dynamic, dynamic>;
        final res2 = await perm2Future as Map<dynamic, dynamic>;
        expect((res1['outcome'] as Map)['optionId'], equals('allow_once'));
        expect((res2['outcome'] as Map)['optionId'], equals('allow_once'));

        final stAfterOn = await _httpJson(
          harness.server.port,
          'GET',
          '/api/state',
          csrfToken: harness.server.csrfToken,
        );
        expect((stAfterOn.body['pendingPermissions'] as List), isEmpty);
        expect(stAfterOn.body['autoApprove'], isTrue);

        // 4. New request while ON auto-approves with 'allow_once' and emits permission_auto_approved
        final perm3 = await harness.daemonPeer.sendRequest(
          'session/request_permission',
          <String, dynamic>{
            'sessionId': harness.bridge.sessionId,
            'toolCall': <String, dynamic>{'toolCallId': 'tc_3', 'title': 'Run cmd 3'},
            'options': const <Map<String, dynamic>>[],
          },
        ) as Map<dynamic, dynamic>;
        expect((perm3['outcome'] as Map)['optionId'], equals('allow_once'));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(
          receivedEvents.any((e) =>
              e['type'] == 'permission_auto_approved' &&
              e['optionId'] == 'allow_once'),
          isTrue,
        );

        // 5. Toggle OFF -> next request returns to manual pendingPermissions immediately
        final toggleOff = await _httpJson(
          harness.server.port,
          'POST',
          '/api/permissions/policy',
          csrfToken: harness.server.csrfToken,
          body: <String, dynamic>{'autoApprove': false},
        );
        expect(toggleOff.statusCode, equals(200));
        expect(toggleOff.body['permissionPolicy'], equals('interactive'));
        expect(toggleOff.body['autoApprove'], isFalse);

        var perm4Completed = false;
        final perm4Future = harness.daemonPeer.sendRequest(
          'session/request_permission',
          <String, dynamic>{
            'sessionId': harness.bridge.sessionId,
            'toolCall': <String, dynamic>{'toolCallId': 'tc_4', 'title': 'Run cmd 4'},
            'options': const <Map<String, dynamic>>[],
          },
        ).then((v) {
          perm4Completed = true;
          return v;
        });

        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(perm4Completed, isFalse);
        final stManualAgain = await _httpJson(
          harness.server.port,
          'GET',
          '/api/state',
          csrfToken: harness.server.csrfToken,
        );
        expect((stManualAgain.body['pendingPermissions'] as List), hasLength(1));

        // 6. Invalid policy payloads return 400 and do not change state
        for (final badBody in const <Map<String, dynamic>>[
          <String, dynamic>{},
          <String, dynamic>{'autoApprove': 'true'},
          <String, dynamic>{'policy': 'invalid_policy'},
        ]) {
          final badRes = await _httpJson(
            harness.server.port,
            'POST',
            '/api/permissions/policy',
            csrfToken: harness.server.csrfToken,
            body: badBody,
          );
          expect(badRes.statusCode, equals(400));
        }
        expect(harness.bridge.permissionPolicy, equals('interactive'));

        // Clean up pending perm4
        final reqId4 =
            ((stManualAgain.body['pendingPermissions'] as List).first as Map)['requestId']
                as String;
        await harness.bridge.respondPermission(
          requestId: reqId4,
          optionId: 'reject_once',
        );
        await perm4Future;
      },
    );
  });

  group('WP-4 1on1 setModel / Reset, Runtime Limits, Answer Continue & Review [D-1514], [D-1515]', () {
    test(
      'Bot Mode POST /api/model targets chat:direct:<personaId> and supports resetToAuto=true -> value=default',
      () async {
        final harness = await _ImprovementHarness.start(
          cwd: r'C:\repo_model',
          botHome: r'C:\bot_model',
        );
        addTearDown(harness.close);

        // Set explicit model on architect 1on1 session
        final setRes = await _httpJson(
          harness.server.port,
          'POST',
          '/api/model',
          csrfToken: harness.server.csrfToken,
          body: <String, dynamic>{
            'personaId': 'architect',
            'model': 'openai/gpt-5.4',
          },
        );
        expect(setRes.statusCode, equals(200));
        expect(setRes.body['personaId'], equals('architect'));
        expect(setRes.body['contextId'], equals('chat:direct:architect'));
        expect(setRes.body['model'], equals('openai/gpt-5.4'));
        expect(setRes.body['resetToAuto'], isFalse);

        // Verify session/new was opened for chat:direct:architect
        final newArchReq = harness.recordedRequests.firstWhere(
          (r) =>
              r.method == 'session/new' &&
              (r.params['_meta'] as Map?)?['fm_agent_os/contextId'] ==
                  'chat:direct:architect',
        );
        expect(
          (newArchReq.params['_meta'] as Map)['fm_agent_os/personaId'],
          equals('architect'),
        );

        final setOptReq = harness.recordedRequests.lastWhere(
          (r) => r.method == 'session/set_config_option',
        );
        expect(setOptReq.params['configId'], equals('model'));
        expect(setOptReq.params['value'], equals('openai/gpt-5.4'));
        final archSid = setOptReq.params['sessionId'];

        // Reset to auto -> sends value: 'default' to same chat:direct:architect session
        final resetRes = await _httpJson(
          harness.server.port,
          'POST',
          '/api/model',
          csrfToken: harness.server.csrfToken,
          body: <String, dynamic>{
            'personaId': 'architect',
            'resetToAuto': true,
          },
        );
        expect(resetRes.statusCode, equals(200));
        expect(resetRes.body['resetToAuto'], isTrue);
        expect(resetRes.body['model'], isNull);

        final resetOptReq = harness.recordedRequests.lastWhere(
          (r) => r.method == 'session/set_config_option',
        );
        expect(resetOptReq.params['sessionId'], equals(archSid));
        expect(resetOptReq.params['value'], equals('default'));

        // Verify persona_list forwards cwd
        await harness.bridge.listPersonas();
        final pListReq = harness.recordedRequests.lastWhere(
          (r) => r.method == '_fm_agent_os/persona_list',
        );
        expect(pListReq.params['cwd'], equals(r'C:\repo_model'));
      },
    );

    test(
      'GET/POST /api/settings/runtime validates 1..1000 bounds, updates settings, and rejects invalid inputs with 400',
      () async {
        final harness = await _ImprovementHarness.start(
          cwd: r'C:\repo_limits',
          botHome: r'C:\bot_limits',
        );
        addTearDown(harness.close);

        final getRes = await _httpJson(
          harness.server.port,
          'GET',
          '/api/settings/runtime',
          csrfToken: harness.server.csrfToken,
        );
        expect(getRes.statusCode, equals(200));
        expect(getRes.body['chatMaxStepsPerTurn'], equals(64));
        expect(getRes.body['kanbanMaxStepsPerTurn'], equals(200));

        final setRes = await _httpJson(
          harness.server.port,
          'POST',
          '/api/settings/runtime',
          csrfToken: harness.server.csrfToken,
          body: <String, dynamic>{
            'chatMaxStepsPerTurn': 32,
            'kanbanMaxStepsPerTurn': 350,
          },
        );
        expect(setRes.statusCode, equals(200));
        expect(setRes.body['chatMaxStepsPerTurn'], equals(32));
        expect(setRes.body['kanbanMaxStepsPerTurn'], equals(350));

        // Invalid values rejected with 400 without mutating stored values
        for (final bad in const <Map<String, dynamic>>[
          <String, dynamic>{},
          <String, dynamic>{'chatMaxStepsPerTurn': 0},
          <String, dynamic>{'chatMaxStepsPerTurn': -1},
          <String, dynamic>{'kanbanMaxStepsPerTurn': 1001},
          <String, dynamic>{'chatMaxStepsPerTurn': '64'},
          <String, dynamic>{'kanbanMaxStepsPerTurn': 12.5},
          <String, dynamic>{'chatMaxStepsPerTurn': 40, 'kanbanMaxStepsPerTurn': 2000},
        ]) {
          final r = await _httpJson(
            harness.server.port,
            'POST',
            '/api/settings/runtime',
            csrfToken: harness.server.csrfToken,
            body: bad,
          );
          expect(r.statusCode, equals(400), reason: 'Expected 400 for $bad');
        }

        final afterBad = await _httpJson(
          harness.server.port,
          'GET',
          '/api/settings/runtime',
          csrfToken: harness.server.csrfToken,
        );
        expect(afterBad.body['chatMaxStepsPerTurn'], equals(32));
        expect(afterBad.body['kanbanMaxStepsPerTurn'], equals(350));
      },
    );

    test(
      'POST /api/board/answer (continueRun=true) & POST /api/board/review forward RPCs and preserve _sendRpcError 400/403/404/409 mapping',
      () async {
        final harness = await _ImprovementHarness.start(
          cwd: r'C:\repo_board',
          botHome: r'C:\bot_board',
          customHandler: (method, params, _) async {
            if (method == '_fm_agent_os/board_run_review') {
              switch (params['cardId']) {
                case 'err_sod':
                  throw const WireJsonRpcException(
                    WireJsonRpcErrorCodes.internalError,
                    'Self-approval forbidden',
                    data: <String, dynamic>{
                      'code': 'EPERM',
                      'reason': 'SEGREGATION_OF_DUTIES_VIOLATION',
                    },
                  );
                case 'err_missing':
                  throw const WireJsonRpcException(
                    WireJsonRpcErrorCodes.internalError,
                    'Card not found',
                    data: <String, dynamic>{
                      'code': 'ENOENT',
                      'reason': 'CARD_NOT_FOUND',
                    },
                  );
                case 'err_conflict':
                  throw const WireJsonRpcException(
                    WireJsonRpcErrorCodes.internalError,
                    'Card review already active',
                    data: <String, dynamic>{
                      'code': 'ECONFLICT',
                      'reason': 'CARD_REVIEW_ALREADY_ACTIVE',
                    },
                  );
                case 'err_einval':
                  throw const WireJsonRpcException(
                    WireJsonRpcErrorCodes.invalidParams,
                    'Missing reviewer persona',
                    data: <String, dynamic>{
                      'code': 'EINVAL',
                      'reason': 'MISSING_REVIEWER_PERSONA',
                    },
                  );
              }
            }
            if (method == '_fm_agent_os/board_answer_input' &&
                params['cardId'] == 'err_not_waiting') {
              throw const WireJsonRpcException(
                WireJsonRpcErrorCodes.internalError,
                'Card is not awaiting input',
                data: <String, dynamic>{
                  'code': 'ECONFLICT',
                  'reason': 'CARD_NOT_AWAITING_INPUT',
                },
              );
            }
            return _unhandled;
          },
        );
        addTearDown(harness.close);

        // 1. One-click continueRun without answerText succeeds
        final contRes = await _httpJson(
          harness.server.port,
          'POST',
          '/api/board/answer',
          csrfToken: harness.server.csrfToken,
          body: <String, dynamic>{'cardId': 'c_step', 'continueRun': true},
        );
        expect(contRes.statusCode, equals(200));
        expect(contRes.body['resumed'], isTrue);
        final ansReq = harness.recordedRequests.lastWhere(
          (r) => r.method == '_fm_agent_os/board_answer_input',
        );
        expect(ansReq.params['continueRun'], isTrue);

        // 2. Without continueRun and without answerText -> 400
        final emptyAns = await _httpJson(
          harness.server.port,
          'POST',
          '/api/board/answer',
          csrfToken: harness.server.csrfToken,
          body: <String, dynamic>{'cardId': 'c_step'},
        );
        expect(emptyAns.statusCode, equals(400));

        // 3. Normal manual review succeeds
        final revOk = await _httpJson(
          harness.server.port,
          'POST',
          '/api/board/review',
          csrfToken: harness.server.csrfToken,
          body: <String, dynamic>{'cardId': 'c_rev', 'reviewerPersonaId': 'qa'},
        );
        expect(revOk.statusCode, equals(200));
        expect(revOk.body['ok'], isTrue);

        // 4. Error status mappings: EINVAL->400, SEGREGATION_OF_DUTIES_VIOLATION(EPERM)->403, ENOENT->404, ECONFLICT->409
        final r400 = await _httpJson(
          harness.server.port,
          'POST',
          '/api/board/review',
          csrfToken: harness.server.csrfToken,
          body: <String, dynamic>{'cardId': 'err_einval'},
        );
        expect(r400.statusCode, equals(400));

        final r403 = await _httpJson(
          harness.server.port,
          'POST',
          '/api/board/review',
          csrfToken: harness.server.csrfToken,
          body: <String, dynamic>{'cardId': 'err_sod'},
        );
        expect(r403.statusCode, equals(403));
        expect(r403.body['reason'], equals('SEGREGATION_OF_DUTIES_VIOLATION'));

        final r404 = await _httpJson(
          harness.server.port,
          'POST',
          '/api/board/review',
          csrfToken: harness.server.csrfToken,
          body: <String, dynamic>{'cardId': 'err_missing'},
        );
        expect(r404.statusCode, equals(404));

        final r409a = await _httpJson(
          harness.server.port,
          'POST',
          '/api/board/review',
          csrfToken: harness.server.csrfToken,
          body: <String, dynamic>{'cardId': 'err_conflict'},
        );
        expect(r409a.statusCode, equals(409));

        final r409b = await _httpJson(
          harness.server.port,
          'POST',
          '/api/board/answer',
          csrfToken: harness.server.csrfToken,
          body: <String, dynamic>{'cardId': 'err_not_waiting', 'continueRun': true},
        );
        expect(r409b.statusCode, equals(409));
      },
    );

    test(
      'All 6 new/extended /api/* routes reject missing token, mutated token, and foreign Origin with 403 and zero RPC side effects [REQ-08]',
      () async {
        final harness = await _ImprovementHarness.start(
          cwd: r'C:\repo_csrf',
          botHome: r'C:\bot_csrf',
        );
        addTearDown(harness.close);

        final initialCount = harness.recordedRequests.length;
        final validToken = harness.server.csrfToken;
        final mutatedToken =
            '${validToken.substring(0, validToken.length - 1)}${validToken.endsWith('a') ? 'b' : 'a'}';

        final routes = <({String method, String path, Map<String, dynamic>? body})>[
          (
            method: 'POST',
            path: '/api/permissions/policy',
            body: <String, dynamic>{'autoApprove': true},
          ),
          (
            method: 'POST',
            path: '/api/model',
            body: <String, dynamic>{'personaId': 'architect', 'resetToAuto': true},
          ),
          (method: 'GET', path: '/api/settings/runtime', body: null),
          (
            method: 'POST',
            path: '/api/settings/runtime',
            body: <String, dynamic>{'chatMaxStepsPerTurn': 80},
          ),
          (
            method: 'POST',
            path: '/api/board/answer',
            body: <String, dynamic>{'cardId': 'c1', 'continueRun': true},
          ),
          (
            method: 'POST',
            path: '/api/board/review',
            body: <String, dynamic>{'cardId': 'c1'},
          ),
        ];

        for (final route in routes) {
          final noTok = await _httpJson(
            harness.server.port,
            route.method,
            route.path,
            body: route.body,
          );
          expect(noTok.statusCode, equals(403), reason: 'missing token on ${route.path}');

          final badTok = await _httpJson(
            harness.server.port,
            route.method,
            route.path,
            csrfToken: mutatedToken,
            body: route.body,
          );
          expect(badTok.statusCode, equals(403), reason: 'mutated token on ${route.path}');

          final foreignOrigin = await _httpJson(
            harness.server.port,
            route.method,
            route.path,
            csrfToken: validToken,
            origin: 'http://evil.example',
            body: route.body,
          );
          expect(foreignOrigin.statusCode, equals(403), reason: 'foreign origin on ${route.path}');
        }

        expect(harness.recordedRequests.length, equals(initialCount));
      },
    );

    test(
      'Group chat speaking_state with personaId=null & activity=idle & streamContextId=chat:group resets activeGroupChat [D-1514]',
      () async {
        final harness = await _ImprovementHarness.start(
          cwd: r'C:\repo_grp',
          botHome: r'C:\bot_grp',
        );
        addTearDown(harness.close);

        harness.daemonPeer.sendNotification(
          '_fm_agent_os/chat_event',
          <String, dynamic>{
            'eventKind': 'speaking_state',
            'personaId': 'architect',
            'activity': 'speaking',
            'streamContextId': 'chat:group',
          },
        );
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(harness.bridge.activeGroupChat, isTrue);

        harness.daemonPeer.sendNotification(
          '_fm_agent_os/chat_event',
          <String, dynamic>{
            'eventKind': 'speaking_state',
            'personaId': null,
            'activity': 'idle',
            'streamContextId': 'chat:group',
          },
        );
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(harness.bridge.activeGroupChat, isFalse);
      },
    );
  });
}
