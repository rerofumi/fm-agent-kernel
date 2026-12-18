import 'dart:io';

import 'package:agent_wire/agent_wire.dart';
import 'package:agent_workbench/agent_workbench.dart';
import 'package:test/test.dart';

import 'support/workbench_test_support.dart';

void main() {
  group('WP-3A workbench dispatch & chat new session routes', () {
    late InMemoryByteStreamPair pair;
    late WireJsonRpcPeer daemonPeer;
    late WireJsonRpcPeer clientPeer;
    late KanbanAcpBridge bridge;
    late KanbanServer server;
    late List<({String method, Map<String, dynamic> params})> recorded;

    setUp(() async {
      pair = InMemoryByteStreamPair();
      recorded = <({String method, Map<String, dynamic> params})>[];
      var sessionSeq = 0;
      daemonPeer = WireJsonRpcPeer(
        input: pair.daemonIn,
        output: pair.daemonOut,
      );
      daemonPeer.onRequest = (method, params) async {
        recorded.add((
          method: method,
          params: Map<String, dynamic>.from(params),
        ));
        switch (method) {
          case AcpMethods.initialize:
            return <String, dynamic>{'protocolVersion': 1};
          case AcpMethods.sessionNew:
            return <String, dynamic>{
              'sessionId': 'sess_${++sessionSeq}',
              'configOptions': const <Map<String, dynamic>>[],
              '_meta': const <String, dynamic>{'fm_agent_os/runPhase': 'task'},
            };
          case WorkbenchKanbanMethods.boardList:
            return <String, dynamic>{
              'cards': const <Map<String, dynamic>>[],
              'mode': 'mode_b',
              'isIdle': true,
              'activeCardRuns': 0,
            };
          case WorkbenchKanbanMethods.boardDispatch:
            return <String, dynamic>{
              'card': <String, dynamic>{
                'cardId': params['cardId'],
                'title': 'Card',
                'state': 'ready',
              },
              'dispatched': true,
              'alreadyActive': false,
            };
          case AcpMethods.chatNewSession:
            return <String, dynamic>{
              'ok': true,
              'mode': params['mode'] ?? 'single',
              'personaId': params['personaId'],
              'streamContextId': 'chat:direct:${params['personaId'] ?? 'default'}',
              'evictedSessionIds': <String>['sess_old'],
              'deletedSnapshotCount': 1,
              'clearedTimeline': true,
              'requiresPrimaryReopen': false,
            };
          case AcpMethods.processes:
            return <String, dynamic>{
              'lead': <String, dynamic>{},
              'processes': const <Map<String, dynamic>>[],
            };
          case AcpMethods.status:
            return <String, dynamic>{'daemonPid': 4242};
          case AcpMethods.personaList:
            return <String, dynamic>{
              'botMode': true,
              'needsBootstrap': false,
              'personas': const <Map<String, dynamic>>[
                <String, dynamic>{
                  'personaId': 'default',
                  'displayName': 'Default',
                },
              ],
            };
          case AcpMethods.growthTimeline:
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
      clientPeer = WireJsonRpcPeer(
        input: pair.clientIn,
        output: pair.clientOut,
      );
      bridge = KanbanAcpBridge.fromPeer(
        peer: clientPeer,
        cwd: Directory.current.path,
        botHome: Directory.current.path,
        daemonPid: 4242,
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
      await pair.close();
    });

    test('POST /api/chat/new_session forwards mode/persona and returns RPC payload', () async {
      final res = await loopbackHttpJsonRequest(
        server.port,
        'POST',
        '/api/chat/new_session',
        headers: <String, String>{'X-CSRF-Token': server.csrfToken},
        jsonBody: <String, dynamic>{
          'mode': 'single',
          'personaId': 'implementer',
        },
      );
      expect(res.status, equals(200), reason: res.body);
      expect(res.json!['ok'], isTrue);
      expect(res.json!['mode'], equals('single'));
      final call = recorded.lastWhere(
        (r) => r.method == AcpMethods.chatNewSession,
      );
      expect(call.params['mode'], equals('single'));
      expect(call.params['personaId'], equals('implementer'));
      expect(call.params['agentHomeDir'], isNotNull);
    });

    test('POST /api/board/dispatch forwards cardId and origin fields', () async {
      final res = await loopbackHttpJsonRequest(
        server.port,
        'POST',
        '/api/board/dispatch',
        headers: <String, String>{'X-CSRF-Token': server.csrfToken},
        jsonBody: <String, dynamic>{
          'cardId': 'card_01',
          'originChatContextId': 'chat:direct:implementer',
          'originPersonaId': 'implementer',
        },
      );
      expect(res.status, equals(200), reason: res.body);
      expect(res.json!['dispatched'], isTrue);
      final call = recorded.lastWhere(
        (r) => r.method == WorkbenchKanbanMethods.boardDispatch,
      );
      expect(call.params['cardId'], equals('card_01'));
      expect(call.params['originChatContextId'], equals('chat:direct:implementer'));
      expect(call.params['originPersonaId'], equals('implementer'));
    });
  });
}
