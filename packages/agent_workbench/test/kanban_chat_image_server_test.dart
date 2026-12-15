import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_wire/agent_wire.dart';
import 'package:agent_workbench/agent_workbench.dart';
import 'package:test/test.dart';

import 'support/workbench_test_support.dart';

const Object _unhandledSentinel = Object();

class _MockImageServerHarness {
  _MockImageServerHarness._({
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

  static Future<_MockImageServerHarness> start({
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
            'serverInfo': <String, dynamic>{'name': 'mock_image_daemon'},
          };
        case 'session/new':
          final sid = 'sess_${++sessionSeq}';
          return <String, dynamic>{
            'sessionId': sid,
            'configOptions': const <Map<String, dynamic>>[],
            '_meta': const <String, dynamic>{'fm_agent_os/runPhase': 'task'},
          };
        case '_fm_agent_os/persona_list':
          return <String, dynamic>{
            'botMode': botHome != null,
            'needsBootstrap': false,
            'personas': const <Map<String, dynamic>>[
              <String, dynamic>{'personaId': 'default', 'displayName': 'Default'},
            ],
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
        case '_fm_agent_os/growth_timeline':
          return <String, dynamic>{
            'commits': const <Map<String, dynamic>>[],
            'conflictPendingJobs': const <Map<String, dynamic>>[],
            'sharedSkillProposals': const <Map<String, dynamic>>[],
          };
        case 'session/prompt':
          return <String, dynamic>{'stopReason': 'end_turn'};
        case '_fm_agent_os/group_chat_send':
          return <String, dynamic>{
            'ok': true,
            'botTurnsExecuted': 1,
            'maxBotTurns': 6,
            'passCount': 0,
            'stopReason': 'single_participant_completed',
            'speakers': const <String>['default'],
            'appendedEntries': const <Map<String, dynamic>>[],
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

    return _MockImageServerHarness._(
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

void main() {
  group(
      'Kanban chat image HTTP API E1 [WP-2] [REQ-04][REQ-07] [D-011..D-017]',
      () {
    late _MockImageServerHarness harness;
    late Map<String, String> csrf;

    final pngBytes = <int>[
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
      ...List<int>.generate(48, (i) => (i * 7 + 3) % 256),
    ];
    final pngB64 = base64Encode(pngBytes);

    Future<({int status, String body, Map<String, dynamic>? json})> post(
      String path,
      Object? body, {
      Map<String, String>? headers,
    }) {
      return loopbackHttpJsonRequest(
        harness.server.port,
        'POST',
        path,
        headers: headers ?? csrf,
        jsonBody: body,
      );
    }

    List<Map<String, dynamic>> promptCalls() => harness.recordedRequests
        .where((r) => r.method == 'session/prompt')
        .map((r) => r.params)
        .toList(growable: false);

    List<Map<String, dynamic>> groupCalls() => harness.recordedRequests
        .where((r) => r.method == '_fm_agent_os/group_chat_send')
        .map((r) => r.params)
        .toList(growable: false);

    setUp(() async {
      harness = await _MockImageServerHarness.start(
        cwd: Directory.systemTemp.path,
      );
      csrf = <String, String>{'X-CSRF-Token': harness.server.csrfToken};
    });

    tearDown(() async {
      await harness.close();
    });

    test('8.1 #1: POST /api/chat/send accepts text + image and hides base64',
        () async {
      final res = await post('/api/chat/send', <String, dynamic>{
        'message': 'hi',
        'images': <Map<String, dynamic>>[
          <String, dynamic>{'mimeType': 'image/png', 'data': pngB64},
        ],
      });
      expect(res.status, equals(200), reason: res.body);
      expect(res.body.contains(pngB64), isFalse);
      final json = res.json!;
      for (final key in <String>[
        'ok',
        'sessionId',
        'personaId',
        'contextId',
        'turnSummary',
      ]) {
        expect(json.containsKey(key), isTrue, reason: key);
      }
      final prompts = promptCalls();
      expect(prompts.length, equals(1));
      final prompt = prompts.single['prompt'] as List<dynamic>;
      expect(prompt.length, equals(2));
      expect(prompt[0], equals(<String, dynamic>{'type': 'text', 'text': 'hi'}));
      final block = Map<String, dynamic>.from(prompt[1] as Map);
      expect(block['type'], equals('image'));
      expect(block['mimeType'], equals('image/png'));
      expect(block['data'], equals(pngB64));
    });

    test('8.1 #2: image-only send produces a single image block', () async {
      final res = await post('/api/chat/send', <String, dynamic>{
        'images': <Map<String, dynamic>>[
          <String, dynamic>{'mimeType': 'image/jpeg', 'data': pngB64},
        ],
      });
      expect(res.status, equals(200), reason: res.body);
      final prompt = promptCalls().single['prompt'] as List<dynamic>;
      expect(prompt.length, equals(1));
      final block = Map<String, dynamic>.from(prompt.single as Map);
      expect(block['type'], equals('image'));
      expect(block['mimeType'], equals('image/jpeg'));
      expect(block['data'], equals(pngB64));
    });

    test('8.1 #3: empty message and no images is rejected with 400', () async {
      for (final body in <Map<String, dynamic>>[
        <String, dynamic>{},
        <String, dynamic>{'message': '   '},
      ]) {
        final res = await post('/api/chat/send', body);
        expect(res.status, equals(400), reason: res.body);
      }
      expect(promptCalls(), isEmpty);
    });

    test('8.1 #4: images must be an array', () async {
      final res = await post('/api/chat/send', <String, dynamic>{
        'message': 'hi',
        'images': 'nope',
      });
      expect(res.status, equals(400), reason: res.body);
      expect(
        res.json?['error'],
        contains('Field "images" must be an array.'),
      );
      expect(promptCalls(), isEmpty);
    });

    test('8.1 #5: each image entry must be an object', () async {
      final res = await post('/api/chat/send', <String, dynamic>{
        'message': 'hi',
        'images': <Object?>['x'],
      });
      expect(res.status, equals(400), reason: res.body);
      expect(
        res.json?['error'],
        contains('Each entry of "images" must be an object.'),
      );
      expect(promptCalls(), isEmpty);
    });

    test('8.1 #6: image entry must carry string mimeType and data', () async {
      final res = await post('/api/chat/send', <String, dynamic>{
        'message': 'hi',
        'images': <Map<String, dynamic>>[
          <String, dynamic>{'mimeType': 'image/png'},
        ],
      });
      expect(res.status, equals(400), reason: res.body);
      expect(
        res.json?['error'],
        contains('Each entry of "images" must have string "mimeType" and "data".'),
      );
      expect(promptCalls(), isEmpty);
    });

    test('8.1 #7: extra keys such as uri are dropped before forwarding',
        () async {
      final res = await post('/api/chat/send', <String, dynamic>{
        'message': 'hi',
        'images': <Map<String, dynamic>>[
          <String, dynamic>{
            'mimeType': 'image/png',
            'data': pngB64,
            'uri': 'file:///etc/passwd',
          },
        ],
      });
      expect(res.status, equals(200), reason: res.body);
      final prompt = promptCalls().single['prompt'] as List<dynamic>;
      final block = Map<String, dynamic>.from(prompt[1] as Map);
      expect(block.containsKey('uri'), isFalse);
      expect(block.keys.toSet(), equals(<String>{'type', 'mimeType', 'data'}));
    });

    test('8.1 #8: group send accepts images-only with empty message',
        () async {
      final res = await post('/api/chat/group/send', <String, dynamic>{
        'images': <Map<String, dynamic>>[
          <String, dynamic>{'mimeType': 'image/png', 'data': pngB64},
        ],
      });
      expect(res.status, equals(200), reason: res.body);
      final params = groupCalls().single;
      expect(params['message'], equals(''));
      final images = params['images'] as List<dynamic>;
      expect(images.length, equals(1));
      final element = Map<String, dynamic>.from(images.single as Map);
      expect(element.keys.toSet(), equals(<String>{'mimeType', 'data'}));
      expect(element['mimeType'], equals('image/png'));
      expect(element['data'], equals(pngB64));
    });

    test('8.1 #9: group text-only keeps payload without images key', () async {
      final res = await post('/api/chat/group/send', <String, dynamic>{
        'message': 'hi',
      });
      expect(res.status, equals(200), reason: res.body);
      final params = groupCalls().single;
      expect(params['message'], equals('hi'));
      expect(params.containsKey('images'), isFalse);
    });

    test('8.1 #10: group send with empty body is rejected with 400', () async {
      final res = await post('/api/chat/group/send', <String, dynamic>{});
      expect(res.status, equals(400), reason: res.body);
      expect(groupCalls(), isEmpty);
    });

    test('8.1 #11: CSRF token and Origin checks stay enforced', () async {
      final noToken = await post(
        '/api/chat/send',
        <String, dynamic>{'message': 'hi'},
        headers: const <String, String>{},
      );
      expect(noToken.status, equals(403), reason: noToken.body);
      final badOrigin = await post(
        '/api/chat/send',
        <String, dynamic>{'message': 'hi'},
        headers: <String, String>{
          ...csrf,
          'Origin': 'http://evil.example',
        },
      );
      expect(badOrigin.status, equals(403), reason: badOrigin.body);
      expect(promptCalls(), isEmpty);
    });

    test('8.1 #12: oversized body is rejected with 413 and no daemon call',
        () async {
      final bigMessage = 'a' * (KanbanServer.maxJsonBodyBytes + 1);
      final res = await post(
        '/api/chat/send',
        <String, dynamic>{'message': bigMessage},
      );
      expect(res.status, equals(413), reason: res.body);
      expect(
        res.json?['error'],
        contains('${KanbanServer.maxJsonBodyBytes}'),
      );
      expect(promptCalls(), isEmpty);
    });

    test('8.1 #13: normal request succeeds after a 413', () async {
      final bigMessage = 'a' * (KanbanServer.maxJsonBodyBytes + 1);
      final tooLarge = await post(
        '/api/chat/send',
        <String, dynamic>{'message': bigMessage},
      );
      expect(tooLarge.status, equals(413), reason: tooLarge.body);
      final ok = await post(
        '/api/chat/send',
        <String, dynamic>{'message': 'hi again'},
      );
      expect(ok.status, equals(200), reason: ok.body);
      expect(promptCalls().length, equals(1));
    });
  });
}
