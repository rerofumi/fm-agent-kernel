import 'dart:async';
import 'dart:io';

import 'package:agent_wire/agent_wire.dart';
import 'package:agent_workbench/agent_workbench.dart';
import 'package:test/test.dart';

import 'support/workbench_test_support.dart';

const Set<String> _kGrowthRpcMethods = <String>{
  AcpMethods.reflect,
  AcpMethods.growthStatus,
  AcpMethods.growthTimeline,
  AcpMethods.growthRevert,
  AcpMethods.skillPromoteShared,
};

class _MockDaemonHarness {
  _MockDaemonHarness._({
    required this.pair,
    required this.daemonPeer,
    required this.bridge,
    required this.server,
    required this.recordedMethods,
    required this.growthErrorCode,
    required this.growthTimelineResponse,
  });

  final InMemoryByteStreamPair pair;
  final WireJsonRpcPeer daemonPeer;
  final KanbanAcpBridge bridge;
  final KanbanServer server;
  final List<String> recordedMethods;
  int? growthErrorCode;
  Map<String, dynamic>? growthTimelineResponse;

  static Future<_MockDaemonHarness> start({
    required String cwd,
    String? botHome,
    int? growthErrorCode = WireJsonRpcErrorCodes.methodNotFound,
    Map<String, dynamic>? growthTimelineResponse,
  }) async {
    final pair = InMemoryByteStreamPair();
    final recordedMethods = <String>[];
    var sessionSeq = 0;

    late final _MockDaemonHarness harness;
    final daemonPeer = WireJsonRpcPeer(
      input: pair.daemonIn,
      output: pair.daemonOut,
    );

    daemonPeer.onRequest = (String method, Map<String, dynamic> params) async {
      recordedMethods.add(method);

      if (_kGrowthRpcMethods.contains(method)) {
        final errCode = harness.growthErrorCode;
        if (errCode != null) {
          throw WireJsonRpcException(
            errCode,
            errCode == WireJsonRpcErrorCodes.methodNotFound
                ? 'Method not found: $method'
                : 'Growth RPC error: $method',
          );
        }
        if (method == AcpMethods.growthTimeline) {
          return harness.growthTimelineResponse ??
              const <String, dynamic>{
                'commits': <Map<String, dynamic>>[],
                'conflictPendingJobs': <Map<String, dynamic>>[],
                'sharedSkillProposals': <Map<String, dynamic>>[],
              };
        }
        return const <String, dynamic>{'ok': true};
      }

      switch (method) {
        case AcpMethods.initialize:
          return const <String, dynamic>{
            'protocolVersion': 1,
            'serverInfo': <String, dynamic>{'name': 'mock_growth_test_daemon'},
          };
        case AcpMethods.sessionNew:
          return <String, dynamic>{
            'sessionId': 'sess_${++sessionSeq}',
            'configOptions': const <Map<String, dynamic>>[],
            '_meta': const <String, dynamic>{'fm_agent_os/runPhase': 'task'},
          };
        case WorkbenchKanbanMethods.boardList:
          return <String, dynamic>{
            'cards': const <Map<String, dynamic>>[
              <String, dynamic>{
                'cardId': 'card_1',
                'title': 'Sample card',
                'column': 'ready',
              },
            ],
            'mode': botHome != null ? 'bot' : 'mode_a',
            'isIdle': true,
            'activeCardRuns': 0,
          };
        case AcpMethods.processes:
          return const <String, dynamic>{
            'lead': <String, dynamic>{
              'pid': 1,
              'state': 'idle',
              'jjChangeId': 'chg_0',
              'jjOpId': 'op_0',
            },
            'processes': <Map<String, dynamic>>[],
          };
        case AcpMethods.status:
          return const <String, dynamic>{'daemonPid': 7777};
        case AcpMethods.personaList:
          return const <String, dynamic>{
            'botMode': true,
            'needsBootstrap': false,
            'personas': <Map<String, dynamic>>[
              <String, dynamic>{'personaId': 'default', 'displayName': 'Default'},
              <String, dynamic>{'personaId': 'coder', 'displayName': 'Coder'},
            ],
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
      daemonPid: 7777,
    );
    await bridge.connect();

    final server = await KanbanServer.start(
      bridge: bridge,
      port: 0,
      out: StringBuffer(),
      err: StringBuffer(),
    );

    harness = _MockDaemonHarness._(
      pair: pair,
      daemonPeer: daemonPeer,
      bridge: bridge,
      server: server,
      recordedMethods: recordedMethods,
      growthErrorCode: growthErrorCode,
      growthTimelineResponse: growthTimelineResponse,
    );
    return harness;
  }

  Map<String, String> get csrfHeaders => <String, String>{
        'X-CSRF-Token': server.csrfToken,
        'Origin': 'http://127.0.0.1:${server.port}',
      };

  Future<({int status, String body, Map<String, dynamic>? json})> request(
    String method,
    String path, {
    Object? jsonBody,
  }) {
    return loopbackHttpJsonRequest(
      server.port,
      method,
      path,
      headers: csrfHeaders,
      jsonBody: jsonBody,
    );
  }

  Future<void> close() async {
    await server.shutdown();
    await daemonPeer.close();
    await pair.close();
  }
}

void main() {
  group('Pure-Wire Workbench with growth service unmounted [REQ-04] [D-2510]', () {
    test(
      'GET /api/state succeeds in Bot Mode when all 5 growth RPCs return -32601',
      () async {
        final harness = await _MockDaemonHarness.start(
          cwd: r'C:\repo_ws',
          botHome: r'C:\bot_home',
          growthErrorCode: WireJsonRpcErrorCodes.methodNotFound,
        );
        addTearDown(harness.close);

        final stateRes = await harness.request('GET', '/api/state');
        expect(stateRes.status, equals(HttpStatus.ok));
        expect(stateRes.json, isNotNull);

        final body = stateRes.json!;
        expect(body['type'], equals('snapshot'));
        expect(body['botMode'], isTrue);
        expect(body['mode'], equals('bot'));
        expect(body['serverPid'], equals(pid));
        expect(body['personas'], hasLength(2));
        expect(body['cards'], hasLength(1));
        expect(
          body['growthSummary'],
          equals(<String, dynamic>{
            'commitCount': 0,
            'conflictPendingCount': 0,
            'pendingProposalCount': 0,
          }),
        );
        expect(harness.recordedMethods, contains(AcpMethods.growthTimeline));

        // Direct GET /api/growth/timeline falls back to empty snapshot on -32601.
        final timelineRes = await harness.request('GET', '/api/growth/timeline');
        expect(timelineRes.status, equals(HttpStatus.ok));
        expect(
          timelineRes.json,
          equals(<String, dynamic>{
            'commits': const <dynamic>[],
            'conflictPendingJobs': const <dynamic>[],
            'sharedSkillProposals': const <dynamic>[],
          }),
        );

        // Other 4 growth routes fail closed with JSON-RPC -32601.
        final failClosedCalls = <({String method, String path, Object? body})>[
          (method: 'GET', path: '/api/growth/status?limit=10', body: null),
          (
            method: 'POST',
            path: '/api/growth/reflect',
            body: const <String, dynamic>{'personaId': 'default'},
          ),
          (
            method: 'POST',
            path: '/api/growth/revert',
            body: const <String, dynamic>{'changeId': 'chg_growth_1'},
          ),
          (
            method: 'POST',
            path: '/api/skills/promote',
            body: const <String, dynamic>{
              'personaId': 'default',
              'skillName': 'my-skill',
            },
          ),
        ];

        for (final call in failClosedCalls) {
          final res = await harness.request(
            call.method,
            call.path,
            jsonBody: call.body,
          );
          expect(
            res.status,
            equals(HttpStatus.badRequest),
            reason: 'Expected 400 for -32601 on ${call.method} ${call.path}',
          );
          expect(
            res.json?['code'],
            equals(WireJsonRpcErrorCodes.methodNotFound),
            reason: 'Expected JSON-RPC -32601 on ${call.method} ${call.path}',
          );
        }

        // Verify all 5 growth RPCs were actually exercised against the mock daemon.
        for (final method in _kGrowthRpcMethods) {
          expect(
            harness.recordedMethods,
            contains(method),
            reason: 'Expected mock daemon to receive $method',
          );
        }

        // Server remains healthy and serves /api/state afterwards.
        final followUp = await harness.request('GET', '/api/state');
        expect(followUp.status, equals(HttpStatus.ok));
        expect(followUp.json?['type'], equals('snapshot'));
      },
    );

    test(
      'GET /api/state succeeds in Mode A without invoking growth_timeline',
      () async {
        final harness = await _MockDaemonHarness.start(
          cwd: r'C:\repo_ws',
          botHome: null,
          growthErrorCode: WireJsonRpcErrorCodes.methodNotFound,
        );
        addTearDown(harness.close);

        final stateRes = await harness.request('GET', '/api/state');
        expect(stateRes.status, equals(HttpStatus.ok));
        expect(stateRes.json?['type'], equals('snapshot'));
        expect(stateRes.json?['botMode'], isFalse);
        expect(stateRes.json?.containsKey('growthSummary'), isFalse);
        expect(
          harness.recordedMethods,
          isNot(contains(AcpMethods.growthTimeline)),
        );
      },
    );

    test(
      'non--32601 error on growth_timeline propagates on /api/growth/timeline while /api/state still succeeds',
      () async {
        final harness = await _MockDaemonHarness.start(
          cwd: r'C:\repo_ws',
          botHome: r'C:\bot_home',
          growthErrorCode: -32000,
        );
        addTearDown(harness.close);

        final timelineRes = await harness.request('GET', '/api/growth/timeline');
        expect(timelineRes.status, equals(HttpStatus.badRequest));
        expect(timelineRes.json?['code'], equals(-32000));

        final stateRes = await harness.request('GET', '/api/state');
        expect(stateRes.status, equals(HttpStatus.ok));
        expect(stateRes.json?['type'], equals('snapshot'));
      },
    );

    test(
      'GET /api/state aggregates growthSummary when growth service is mounted',
      () async {
        final harness = await _MockDaemonHarness.start(
          cwd: r'C:\repo_ws',
          botHome: r'C:\bot_home',
          growthErrorCode: null,
          growthTimelineResponse: const <String, dynamic>{
            'commits': <Map<String, dynamic>>[
              <String, dynamic>{'changeId': 'g1'},
              <String, dynamic>{'changeId': 'g2'},
            ],
            'conflictPendingJobs': <Map<String, dynamic>>[
              <String, dynamic>{'jobId': 'job_conflict_1'},
            ],
            'sharedSkillProposals': <Map<String, dynamic>>[
              <String, dynamic>{'skillName': 's1', 'status': 'proposed'},
              <String, dynamic>{'skillName': 's2', 'status': 'promoted'},
            ],
          },
        );
        addTearDown(harness.close);

        final stateRes = await harness.request('GET', '/api/state');
        expect(stateRes.status, equals(HttpStatus.ok));
        expect(
          stateRes.json?['growthSummary'],
          equals(<String, dynamic>{
            'commitCount': 2,
            'conflictPendingCount': 1,
            'pendingProposalCount': 1,
          }),
        );
      },
    );
  });
}
