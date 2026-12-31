import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_wire/agent_wire.dart';
import 'package:agent_workbench/agent_workbench.dart';
import 'package:agent_workbench/src/bridge/bridge_actor_session_pool.dart';
import 'package:agent_workbench/src/bridge/bridge_notification_router.dart';
import 'package:agent_workbench/src/bridge/bridge_permission_broker.dart';
import 'package:agent_workbench/src/bridge/bridge_transport_state.dart';
import 'package:agent_workbench/src/server/kanban_api_router.dart';
import 'package:test/test.dart';

class _InMemoryPeerPair {
  _InMemoryPeerPair() {
    clientPeer = WireJsonRpcPeer(
      input: _daemonToClient.stream,
      output: _clientToDaemon.sink,
    );
    daemonPeer = WireJsonRpcPeer(
      input: _clientToDaemon.stream,
      output: _daemonToClient.sink,
    );
  }

  final StreamController<List<int>> _clientToDaemon =
      StreamController<List<int>>();
  final StreamController<List<int>> _daemonToClient =
      StreamController<List<int>>();

  late final WireJsonRpcPeer clientPeer;
  late final WireJsonRpcPeer daemonPeer;

  Future<void> close() async {
    await clientPeer.close(closeOutput: true);
    await daemonPeer.close(closeOutput: true);
  }
}

void main() {
  group('KanbanApiRouter & KanbanRpcErrorStatusMapper [D-1924]', () {
    test('registers all 52 routes (10 GET + 42 POST) with zero duplicates', () {
      final router = KanbanServer.buildDefaultApiRouter();
      final routes = router.registeredRoutes.toList(growable: false);
      final getRoutes =
          routes.where((r) => r.$1 == 'GET').map((r) => r.$2).toSet();
      final postRoutes =
          routes.where((r) => r.$1 == 'POST').map((r) => r.$2).toSet();

      expect(routes.length, equals(52));
      expect(getRoutes.length, equals(10));
      expect(postRoutes.length, equals(42));

      expect(
        getRoutes,
        equals(<String>{
          '/api/state',
          '/api/personas',
          '/api/personas/inspect',
          '/api/growth/timeline',
          '/api/workspace/browse',
          '/api/chat/history',
          '/api/shared_boards',
          '/api/shared_boards/get',
          '/api/growth/status',
          '/api/settings/runtime',
        }),
      );

      expect(
        postRoutes,
        equals(<String>{
          '/api/cards',
          '/api/cards/run',
          '/api/cards/edit',
          '/api/diff',
          '/api/squash',
          '/api/board/create',
          '/api/board/update',
          '/api/board/reorder',
          '/api/board/decompose',
          '/api/board/batch_create',
          '/api/board/transition',
          '/api/board/dispatch',
          '/api/board/answer',
          '/api/board/review',
          '/api/board/retry_integrate',
          '/api/board/archive',
          '/api/board/delete',
          '/api/board/batch_delete',
          '/api/board/plan_squash',
          '/api/workspace/switch',
          '/api/chat/send',
          '/api/chat/cancel',
          '/api/chat/new_session',
          '/api/chat/group/send',
          '/api/chat/group/cancel',
          '/api/shared_boards/save',
          '/api/shared_boards/activate',
          '/api/shared_boards/delete',
          '/api/personas/reload',
          '/api/personas/create',
          '/api/personas/update',
          '/api/personas/delete',
          '/api/growth/revert',
          '/api/growth/reflect',
          '/api/skills/promote',
          '/api/model',
          '/api/reasoning_effort',
          '/api/signal',
          '/api/permissions/policy',
          '/api/permissions/respond',
          '/api/settings/runtime',
          '/api/shutdown',
        }),
      );
    });

    test('throws StateError on duplicate route registration', () {
      final router = KanbanApiRouter();
      router.registerGet('/api/test', (_) async => <String, dynamic>{});
      expect(
        () => router.registerGet('/api/test', (_) async => <String, dynamic>{}),
        throwsA(isA<StateError>()),
      );
    });

    test('KanbanRpcErrorStatusMapper maps reasons and error codes accurately',
        () {
      final forbidden = KanbanRpcErrorStatusMapper.mapException(
        const WireJsonRpcException(
          WireJsonRpcErrorCodes.invalidParams,
          'SoD violation',
          data: <String, dynamic>{'reason': 'SEGREGATION_OF_DUTIES_VIOLATION'},
        ),
      );
      expect(forbidden.statusCode, equals(HttpStatus.forbidden));
      expect(forbidden.body['reason'], equals('SEGREGATION_OF_DUTIES_VIOLATION'));

      final conflict = KanbanRpcErrorStatusMapper.mapException(
        const WireJsonRpcException(
          WireJsonRpcErrorCodes.invalidParams,
          'Stale state',
          data: <String, dynamic>{'reason': 'PLAN_SQUASH_STALE_STATE'},
        ),
      );
      expect(conflict.statusCode, equals(HttpStatus.conflict));

      final notFound = KanbanRpcErrorStatusMapper.mapException(
        const WireJsonRpcException(
          WireJsonRpcErrorCodes.invalidParams,
          'Missing card',
          data: <String, dynamic>{'reason': 'CARD_NOT_FOUND'},
        ),
      );
      expect(notFound.statusCode, equals(HttpStatus.notFound));

      final fallbackCode = KanbanRpcErrorStatusMapper.mapException(
        const WireJsonRpcException(
          WireJsonRpcErrorCodes.internalError,
          'Busy',
          data: <String, dynamic>{'code': 'EBUSY'},
        ),
      );
      expect(fallbackCode.statusCode, equals(HttpStatus.conflict));

      final badRequest = KanbanRpcErrorStatusMapper.mapException(
        const WireJsonRpcException(
          WireJsonRpcErrorCodes.invalidParams,
          'Bad input',
        ),
      );
      expect(badRequest.statusCode, equals(HttpStatus.badRequest));
    });
  });

  group('BridgeNotificationRouter & BridgePermissionBroker [D-1923]', () {
    test('registers all 9 AcpNotifications and updates shared transport state',
        () async {
      final pair = _InMemoryPeerPair();
      addTearDown(pair.close);

      final redactor = WireSecretRedactor()
        ..registerSecret('sk-top-secret-token-12345');
      final state = BridgeTransportState(
        daemonProcess: null,
        peer: pair.clientPeer,
        cwd: '/tmp/ws',
        redactor: redactor,
      )..sessionId = 'sess_1';
      final pool = BridgeActorSessionPool(state);
      final broker = BridgePermissionBroker(
        state: state,
        sessionPool: pool,
        activeTaskIdProvider: () => 'task_1',
      );
      final router = BridgeNotificationRouter(
        state: state,
        sessionPool: pool,
        permissionBroker: broker,
        activeTaskIdProvider: () => 'task_1',
      );

      expect(
        router.registeredNotifications.toSet(),
        equals(<String>{
          AcpNotifications.permissionCancelled,
          WorkbenchKanbanNotifications.boardEvent,
          AcpNotifications.teamEvent,
          AcpNotifications.growthEvent,
          AcpNotifications.chatEvent,
          AcpNotifications.sharedBoardEvent,
          AcpNotifications.personaEvent,
          AcpNotifications.workspaceEvent,
          AcpNotifications.sessionUpdate,
        }),
      );

      final emitted = <Map<String, dynamic>>[];
      final sub = state.events.listen(emitted.add);
      addTearDown(sub.cancel);

      // 1. config_option_update updates model and reasoning effort via WireConfigOptionsSnapshot
      router.dispatch(AcpNotifications.sessionUpdate, <String, dynamic>{
        'sessionId': 'sess_1',
        'update': <String, dynamic>{
          'sessionUpdate': 'config_option_update',
          'configOptions': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'model',
              'currentValue': 'openai/gpt-5',
              'options': <Map<String, dynamic>>[
                <String, dynamic>{'value': 'openai/gpt-5', 'name': 'GPT-5'},
              ],
            },
            <String, dynamic>{
              'id': 'reasoning_effort',
              'currentValue': 'high',
              'options': <Map<String, dynamic>>[
                <String, dynamic>{'value': 'high', 'name': 'High'},
              ],
            },
          ],
        },
      });
      expect(state.currentModel, equals('openai/gpt-5'));
      expect(state.currentReasoningEffort, equals('high'));

      // 2. workspace_event updates cwd & botHome and redacts secrets in emitted events
      router.dispatch(AcpNotifications.workspaceEvent, <String, dynamic>{
        'cwd': '/tmp/ws_next',
        'agentHomeDir': '/tmp/bot_home',
        'jjChangeId': 'chg_99',
        'jjOpId': 'op_99',
        'note': 'leak sk-top-secret-token-12345 here',
      });
      expect(state.cwd, equals('/tmp/ws_next'));
      expect(state.botHome, equals('/tmp/bot_home'));
      expect(state.jjChangeId, equals('chg_99'));
      expect(state.jjOpId, equals('op_99'));

      // 3. chat_event toggles activeGroupChat
      router.dispatch(AcpNotifications.chatEvent, <String, dynamic>{
        'eventKind': 'speaking_state',
        'streamContextId': 'chat:group',
        'activity': 'thinking',
      });
      expect(state.isGroupChatActive, isTrue);

      router.dispatch(AcpNotifications.chatEvent, <String, dynamic>{
        'eventKind': 'group_round_finished',
      });
      expect(state.isGroupChatActive, isFalse);

      // 4. permission_requested -> autoApprove drains pending with allow_once
      final permFuture = broker.handleIncomingRequest(
        AcpMethods.sessionRequestPermission,
        <String, dynamic>{
          'sessionId': 'sess_1',
          'toolCall': <String, dynamic>{
            'toolCallId': 'tc_1',
            'title': 'Edit file',
          },
          'options': const <Map<String, dynamic>>[],
        },
      );
      final policyResult = await broker.setPermissionPolicy(autoApprove: true);
      expect(policyResult['resolvedCount'], equals(1));
      final permOutcome = await permFuture;
      expect(
        (permOutcome as Map)['outcome'],
        equals(<String, dynamic>{
          'outcome': 'selected',
          'optionId': 'allow_once',
        }),
      );

      await Future<void>.delayed(Duration.zero);
      final wsEvent = emitted.firstWhere((e) => e['type'] == 'workspace_event');
      expect(wsEvent['note'], isNot(contains('sk-top-secret-token-12345')));
      expect(wsEvent['note'], contains('<REDACTED>'));
    });
  });

  group('KanbanServer HTTP route dispatch & CSRF guard [D-1924]', () {
    test('enforces CSRF, 405, 404, 400, RPC status mapping, and clean shutdown',
        () async {
      final pair = _InMemoryPeerPair();
      pair.daemonPeer.onRequest = (method, params) async {
        switch (method) {
          case AcpMethods.initialize:
            return <String, dynamic>{'protocolVersion': 1};
          case AcpMethods.sessionNew:
            return <String, dynamic>{'sessionId': 'sess_http_1'};
          case WorkbenchKanbanMethods.boardList:
            return <String, dynamic>{'cards': const <Map<String, dynamic>>[]};
          case AcpMethods.processes:
            return <String, dynamic>{
              'lead': <String, dynamic>{},
              'processes': const <Map<String, dynamic>>[],
            };
          case AcpMethods.status:
            return <String, dynamic>{'daemonPid': 4242};
          case AcpMethods.personaInspect:
            throw const WireJsonRpcException(
              WireJsonRpcErrorCodes.invalidParams,
              'Persona missing',
              data: <String, dynamic>{'reason': 'PERSONA_NOT_FOUND'},
            );
          default:
            throw WireJsonRpcException(
              WireJsonRpcErrorCodes.methodNotFound,
              'Method not found: $method',
            );
        }
      };

      final bridge = KanbanAcpBridge.fromPeer(
        peer: pair.clientPeer,
        cwd: Directory.current.path,
      );
      await bridge.connect();

      final outBuf = StringBuffer();
      final errBuf = StringBuffer();
      final server = await KanbanServer.start(
        bridge: bridge,
        port: 0,
        out: outBuf,
        err: errBuf,
      );

      final httpClient = HttpClient();
      addTearDown(() async {
        httpClient.close(force: true);
        await server.shutdown();
        await pair.close();
      });

      Future<({int statusCode, Map<String, dynamic> body})> sendReq(
        String method,
        String path, {
        bool withCsrf = true,
        Map<String, dynamic>? jsonBody,
      }) async {
        final uri = Uri.parse('http://127.0.0.1:${server.port}$path');
        final req = await httpClient.openUrl(method, uri);
        if (withCsrf) {
          req.headers.set('X-CSRF-Token', server.csrfToken);
          req.headers.set('Origin', 'http://127.0.0.1:${server.port}');
        }
        if (jsonBody != null) {
          req.headers.contentType = ContentType.json;
          req.write(jsonEncode(jsonBody));
        }
        final res = await req.close();
        final text = await utf8.decodeStream(res);
        return (
          statusCode: res.statusCode,
          body: jsonDecode(text) as Map<String, dynamic>,
        );
      }

      // 1. CSRF rejected on GET /api/state without token -> 403
      final noCsrf = await sendReq('GET', '/api/state', withCsrf: false);
      expect(noCsrf.statusCode, equals(HttpStatus.forbidden));

      // 2. Valid GET /api/state -> 200 with serverPid
      final stateRes = await sendReq('GET', '/api/state');
      expect(stateRes.statusCode, equals(HttpStatus.ok));
      expect(stateRes.body['serverPid'], equals(pid));

      // 3. Unsupported method PUT -> 405
      final putRes = await sendReq('PUT', '/api/state');
      expect(putRes.statusCode, equals(HttpStatus.methodNotAllowed));

      // 4. Unknown POST route -> 404
      final unknownRes = await sendReq(
        'POST',
        '/api/does_not_exist',
        jsonBody: <String, dynamic>{},
      );
      expect(unknownRes.statusCode, equals(HttpStatus.notFound));

      // 5. Missing required query param -> 400
      final badQuery = await sendReq('GET', '/api/personas/inspect');
      expect(badQuery.statusCode, equals(HttpStatus.badRequest));

      // 6. WireJsonRpcException with PERSONA_NOT_FOUND -> 404
      final rpcNotFound = await sendReq(
        'GET',
        '/api/personas/inspect?personaId=ghost',
      );
      expect(rpcNotFound.statusCode, equals(HttpStatus.notFound));
      expect(rpcNotFound.body['reason'], equals('PERSONA_NOT_FOUND'));

      // 7. POST /api/shutdown -> 200 and server shuts down cleanly
      final shutdownRes = await sendReq(
        'POST',
        '/api/shutdown',
        jsonBody: <String, dynamic>{},
      );
      expect(shutdownRes.statusCode, equals(HttpStatus.ok));
      expect(shutdownRes.body['shuttingDown'], isTrue);
      await server.done.timeout(const Duration(seconds: 5));
    });
  });
}
