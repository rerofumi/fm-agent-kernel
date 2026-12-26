import 'dart:async';
import 'dart:io';

import 'package:agent_wire/agent_wire.dart';
import 'package:agent_workbench/agent_workbench.dart';
import 'package:test/test.dart';

import 'support/workbench_test_support.dart';

void main() {
  group('Conference protocol forwarding & pre-RPC validation [D-2712]', () {
    late Directory tempDir;
    late InMemoryByteStreamPair streams;
    late WireJsonRpcPeer daemonPeer;
    late WireJsonRpcPeer clientPeer;
    late KanbanAcpBridge bridge;
    late KanbanServer server;
    late List<Map<String, dynamic>> recordedGroupSendParams;

    Future<({int status, String body, Map<String, dynamic>? json})> call(
      String method,
      String path, {
      Object? body,
    }) {
      return loopbackHttpJsonRequest(
        server.port,
        method,
        path,
        headers: <String, String>{
          'Origin': 'http://127.0.0.1:${server.port}',
          'X-CSRF-Token': server.csrfToken,
        },
        jsonBody: body,
      );
    }

    setUp(() async {
      tempDir = createTempTestDir('fm_workbench_conf_proto_');
      streams = InMemoryByteStreamPair();
      recordedGroupSendParams = <Map<String, dynamic>>[];

      daemonPeer = WireJsonRpcPeer(
        input: streams.daemonIn,
        output: streams.daemonOut,
        onRequest: (method, params) async {
          switch (method) {
            case AcpMethods.initialize:
              return <String, dynamic>{
                'protocolVersion': 1,
                'agentInfo': <String, dynamic>{'name': 'stub', 'version': '1'},
              };
            case AcpMethods.sessionNew:
              return <String, dynamic>{
                'sessionId': 'sess_conf_proto_1',
                'models': <String, dynamic>{
                  'currentModelId': 'local-ollama/test-model',
                  'availableModels': const <Map<String, dynamic>>[],
                },
                '_meta': <String, dynamic>{
                  'fm_agent_os/workspace': <String, dynamic>{
                    'cwd': tempDir.path,
                    'jjChangeId': 'chg_1',
                    'jjOpId': 'op_1',
                    'botMode': true,
                    'needsBootstrap': false,
                    'runPhase': 'task',
                  },
                },
              };
            case AcpMethods.groupChatSend:
              final map = Map<String, dynamic>.from(params);
              recordedGroupSendParams.add(map);
              return <String, dynamic>{
                'ok': true,
                'groupRunId': 'grp_${recordedGroupSendParams.length}',
                'protocol': map['protocol'] ?? 'brainstorm',
                'botTurnsExecuted': 2,
                'maxBotTurns': map['maxBotTurns'] ?? 6,
                'stopReason': 'converged_all_pass',
                'passCount': 1,
                'speakers': const <String>['default', 'architect'],
                'appendedEntries': const <Map<String, dynamic>>[],
              };
            default:
              throw WireJsonRpcException(
                WireJsonRpcErrorCodes.methodNotFound,
                'Method not found: $method',
              );
          }
        },
      );

      clientPeer = WireJsonRpcPeer(
        input: streams.clientIn,
        output: streams.clientOut,
      );
      bridge = KanbanAcpBridge.fromPeer(
        peer: clientPeer,
        cwd: tempDir.path,
        botHome: tempDir.path,
        daemonPid: 77801,
      );
      await bridge.connect();
      server = await KanbanServer.start(
        bridge: bridge,
        port: 0,
        out: StringBuffer(),
        err: StringBuffer(),
      );
    });

    tearDown(() async {
      await server.shutdown();
      await bridge.dispose();
      await daemonPeer.close(closeOutput: true);
      await streams.close();
    });

    test(
      'POST /api/chat/group/send forwards brainstorm, delphi, debate and defaults to brainstorm when omitted or null',
      () async {
        final cases = <({Object? inputProtocol, String expectedProtocol})>[
          (inputProtocol: null, expectedProtocol: 'brainstorm'),
          (inputProtocol: 'brainstorm', expectedProtocol: 'brainstorm'),
          (inputProtocol: 'delphi', expectedProtocol: 'delphi'),
          (inputProtocol: 'debate', expectedProtocol: 'debate'),
          (inputProtocol: '  DeLpHi  ', expectedProtocol: 'delphi'),
        ];

        // Also verify completely omitted key.
        final omittedRes = await call(
          'POST',
          '/api/chat/group/send',
          body: <String, dynamic>{
            'message': 'Topic with omitted protocol',
            'maxBotTurns': 4,
          },
        );
        expect(omittedRes.status, equals(200), reason: omittedRes.body);
        expect(omittedRes.json!['protocol'], equals('brainstorm'));
        expect(recordedGroupSendParams.last['protocol'], equals('brainstorm'));

        for (final c in cases) {
          final res = await call(
            'POST',
            '/api/chat/group/send',
            body: <String, dynamic>{
              'message': 'Topic for ${c.expectedProtocol}',
              'protocol': c.inputProtocol,
              'maxBotTurns': 5,
            },
          );
          expect(res.status, equals(200), reason: res.body);
          expect(res.json!['protocol'], equals(c.expectedProtocol));
          expect(
            recordedGroupSendParams.last['protocol'],
            equals(c.expectedProtocol),
          );
        }
        expect(recordedGroupSendParams.length, equals(cases.length + 1));
      },
    );

    test(
      'POST /api/chat/group/send rejects invalid protocol types and strings with HTTP 400 before RPC',
      () async {
        final invalidProtocols = <Object>[
          '',
          '   ',
          'unknown_protocol',
          'round_robin',
          123,
          true,
          const <String>['delphi'],
          const <String, dynamic>{'name': 'debate'},
        ];

        for (final badProtocol in invalidProtocols) {
          final res = await call(
            'POST',
            '/api/chat/group/send',
            body: <String, dynamic>{
              'message': 'Should be rejected before RPC',
              'protocol': badProtocol,
            },
          );
          expect(
            res.status,
            equals(400),
            reason: 'Expected HTTP 400 for protocol=$badProtocol, got ${res.status}: ${res.body}',
          );
          expect(res.body, contains('protocol'));
        }
        expect(
          recordedGroupSendParams,
          isEmpty,
          reason: 'Invalid protocol must be rejected before sending any RPC.',
        );
      },
    );
  });

  group('Conference service unmounted fail-closed & /api/state survival [D-2712]', () {
    late Directory tempDir;
    late InMemoryByteStreamPair streams;
    late WireJsonRpcPeer daemonPeer;
    late WireJsonRpcPeer clientPeer;
    late KanbanAcpBridge bridge;
    late KanbanServer server;

    Future<({int status, String body, Map<String, dynamic>? json})> call(
      String method,
      String path, {
      Object? body,
    }) {
      return loopbackHttpJsonRequest(
        server.port,
        method,
        path,
        headers: <String, String>{
          'Origin': 'http://127.0.0.1:${server.port}',
          'X-CSRF-Token': server.csrfToken,
        },
        jsonBody: body,
      );
    }

    setUp(() async {
      tempDir = createTempTestDir('fm_workbench_conf_unmounted_');
      streams = InMemoryByteStreamPair();

      daemonPeer = WireJsonRpcPeer(
        input: streams.daemonIn,
        output: streams.daemonOut,
        onRequest: (method, params) async {
          switch (method) {
            case AcpMethods.initialize:
              return <String, dynamic>{
                'protocolVersion': 1,
                'agentInfo': <String, dynamic>{'name': 'stub', 'version': '1'},
              };
            case AcpMethods.sessionNew:
              return <String, dynamic>{
                'sessionId': 'sess_unmounted_1',
                'models': <String, dynamic>{
                  'currentModelId': 'local-ollama/test-model',
                  'availableModels': const <Map<String, dynamic>>[],
                },
                '_meta': <String, dynamic>{
                  'fm_agent_os/workspace': <String, dynamic>{
                    'cwd': tempDir.path,
                    'jjChangeId': 'chg_u1',
                    'jjOpId': 'op_u1',
                    'botMode': true,
                    'needsBootstrap': false,
                    'runPhase': 'task',
                  },
                },
              };
            case '_fm_agent_os/board_list':
              return <String, dynamic>{
                'mode': 'kanban',
                'cards': const <Map<String, dynamic>>[],
                'isIdle': true,
                'activeCardRuns': 0,
              };
            case AcpMethods.processes:
              return <String, dynamic>{'processes': const <Map<String, dynamic>>[]};
            case AcpMethods.status:
              return <String, dynamic>{
                'ok': true,
                'mountedServices': const <String>['kanban', 'shared_board', 'observer'],
                'runtimeSettings': <String, dynamic>{
                  'chatMaxStepsPerTurn': 64,
                  'kanbanMaxStepsPerTurn': 200,
                },
              };
            case AcpMethods.personaList:
              return <String, dynamic>{
                'personas': const <Map<String, dynamic>>[
                  <String, dynamic>{
                    'personaId': 'default',
                    'displayName': 'Default',
                  },
                ],
                'needsBootstrap': false,
              };
            case AcpMethods.growthTimeline:
              throw const WireJsonRpcException(
                WireJsonRpcErrorCodes.methodNotFound,
                'Method not found: _fm_agent_os/growth_timeline',
              );
            case AcpMethods.groupChatSend:
            case AcpMethods.groupChatCancel:
              throw WireJsonRpcException(
                WireJsonRpcErrorCodes.methodNotFound,
                'Method not found: $method',
              );
            case AcpMethods.chatHistory:
              if (params['mode'] == 'group') {
                throw const WireJsonRpcException(
                  WireJsonRpcErrorCodes.invalidParams,
                  'EINVAL: CONFERENCE_SERVICE_NOT_MOUNTED: Group chat requires the "conference" Ring 1 service to be mounted.',
                  data: <String, dynamic>{
                    'code': 'EINVAL',
                    'reason': 'CONFERENCE_SERVICE_NOT_MOUNTED',
                  },
                );
              }
              return <String, dynamic>{
                'mode': 'single',
                'isGroupActive': false,
                'entries': const <Map<String, dynamic>>[],
              };
            default:
              throw WireJsonRpcException(
                WireJsonRpcErrorCodes.methodNotFound,
                'Method not found: $method',
              );
          }
        },
      );

      clientPeer = WireJsonRpcPeer(
        input: streams.clientIn,
        output: streams.clientOut,
      );
      bridge = KanbanAcpBridge.fromPeer(
        peer: clientPeer,
        cwd: tempDir.path,
        botHome: tempDir.path,
        daemonPid: 77802,
      );
      await bridge.connect();
      server = await KanbanServer.start(
        bridge: bridge,
        port: 0,
        out: StringBuffer(),
        err: StringBuffer(),
      );
    });

    tearDown(() async {
      await server.shutdown();
      await bridge.dispose();
      await daemonPeer.close(closeOutput: true);
      await streams.close();
    });

    test(
      'GET /api/state and single chat history succeed when conference is unmounted while group endpoints fail closed',
      () async {
        final stateRes = await call('GET', '/api/state');
        expect(stateRes.status, equals(200), reason: stateRes.body);
        expect(stateRes.json!['type'], equals('snapshot'));
        expect(stateRes.json!['activeGroupChat'], isFalse);

        final singleHistRes = await call(
          'GET',
          '/api/chat/history?mode=single&personaId=default',
        );
        expect(singleHistRes.status, equals(200), reason: singleHistRes.body);
        expect(singleHistRes.json!['mode'], equals('single'));
        expect(singleHistRes.json!['isGroupActive'], isFalse);

        final groupHistRes = await call('GET', '/api/chat/history?mode=group');
        expect(groupHistRes.status, greaterThanOrEqualTo(400));
        expect(groupHistRes.body, contains('CONFERENCE_SERVICE_NOT_MOUNTED'));

        final groupSendRes = await call(
          'POST',
          '/api/chat/group/send',
          body: <String, dynamic>{
            'message': 'hello group',
            'protocol': 'delphi',
          },
        );
        expect(groupSendRes.status, greaterThanOrEqualTo(400));
        expect(groupSendRes.body, contains('Method not found'));

        final groupCancelRes = await call(
          'POST',
          '/api/chat/group/cancel',
          body: const <String, dynamic>{},
        );
        expect(groupCancelRes.status, greaterThanOrEqualTo(400));
        expect(groupCancelRes.body, contains('Method not found'));

        // Server remains healthy and /api/state still succeeds after fail-closed group errors.
        final stateAfter = await call('GET', '/api/state');
        expect(stateAfter.status, equals(200), reason: stateAfter.body);
      },
    );
  });
}
