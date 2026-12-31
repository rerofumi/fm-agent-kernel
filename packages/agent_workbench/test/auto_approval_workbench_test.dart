import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_wire/agent_wire.dart';
import 'package:agent_workbench/agent_workbench.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/workbench_test_support.dart';

class _AutoApprovalWorkbenchHarness {
  _AutoApprovalWorkbenchHarness._({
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

  static Future<_AutoApprovalWorkbenchHarness> start({
    required String cwd,
    bool mountAutoApproval = true,
    bool decisionAvailable = true,
    String? decisionModel = 'local-ollama/gemma4:12b',
    String? unavailableReason,
    String initialDaemonMode = 'interactive',
  }) async {
    final pair = InMemoryByteStreamPair();
    final recorded = <({String method, Map<String, dynamic> params})>[];
    var daemonMode = initialDaemonMode;

    final daemonPeer = WireJsonRpcPeer(
      input: pair.daemonIn,
      output: pair.daemonOut,
    );
    daemonPeer.onRequest = (String method, Map<String, dynamic> params) async {
      recorded.add((method: method, params: Map<String, dynamic>.from(params)));
      switch (method) {
        case AcpMethods.initialize:
          return <String, dynamic>{'protocolVersion': 1};
        case AcpMethods.sessionNew:
          return <String, dynamic>{'sessionId': 'sess_auto_approval_1'};
        case '_fm_agent_os/board_list':
          return <String, dynamic>{
            'cards': const <Map<String, dynamic>>[],
            'mode': 'mode_a',
            'isIdle': true,
            'activeCardRuns': 0,
          };
        case AcpMethods.processes:
          return <String, dynamic>{
            'lead': <String, dynamic>{'pid': 1, 'state': 'idle'},
            'processes': const <Map<String, dynamic>>[],
          };
        case AcpMethods.status:
          return <String, dynamic>{
            'daemonPid': 7070,
            if (mountAutoApproval)
              'serviceStatus': <String, dynamic>{
                'auto_approval': <String, dynamic>{
                  'mounted': true,
                  'mode': daemonMode,
                  'decisionAvailable': decisionAvailable,
                  'unavailableReason':
                      decisionAvailable ? null : (unavailableReason ?? 'DECISION_MODEL_UNAVAILABLE'),
                  'decisionModel': decisionAvailable ? decisionModel : null,
                },
              },
          };
        case AcpMethods.autoApprovalSetMode:
          if (!mountAutoApproval) {
            throw const WireJsonRpcException(
              WireJsonRpcErrorCodes.methodNotFound,
              'Method not found: _fm_agent_os/auto_approval/set_mode',
            );
          }
          final reqMode = (params['mode'] as String?) ?? '';
          if (reqMode == 'decision' && !decisionAvailable) {
            throw WireJsonRpcException(
              WireJsonRpcErrorCodes.internalError,
              'Decision model is not configured in .agent_os/models.json.',
              data: <String, dynamic>{
                'reason': unavailableReason ?? 'DECISION_MODEL_UNAVAILABLE',
              },
            );
          }
          daemonMode = reqMode;
          return <String, dynamic>{
            'mounted': true,
            'mode': daemonMode,
            'decisionAvailable': decisionAvailable,
            'unavailableReason':
                decisionAvailable ? null : (unavailableReason ?? 'DECISION_MODEL_UNAVAILABLE'),
            'decisionModel': decisionAvailable ? decisionModel : null,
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
      daemonPid: 7070,
    );
    await bridge.connect();

    final server = await KanbanServer.start(
      bridge: bridge,
      port: 0,
      out: StringBuffer(),
      err: StringBuffer(),
    );

    return _AutoApprovalWorkbenchHarness._(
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

Future<({int statusCode, Map<String, dynamic> body})> _httpJson(
  int port,
  String method,
  String path, {
  required String csrfToken,
  Map<String, dynamic>? body,
}) async {
  final client = HttpClient();
  try {
    final req = await client.openUrl(
      method,
      Uri.parse('http://127.0.0.1:$port$path'),
    );
    req.headers.set('X-CSRF-Token', csrfToken);
    req.headers.set('Origin', 'http://127.0.0.1:$port');
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
    }
    final res = await req.close();
    final raw = await utf8.decoder.bind(res).join();
    final decoded = raw.trim().isEmpty
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(jsonDecode(raw) as Map);
    return (statusCode: res.statusCode, body: decoded);
  } finally {
    client.close(force: true);
  }
}

void main() {
  group('3-Choice Approval Policy API & Bridge Sync [D-4205], [REQ-10]', () {
    test('GET /api/state exposes decisionApproval and POST /api/permissions/policy switches 3 modes with daemon sync and autoApprove backward compat', () async {
      final harness = await _AutoApprovalWorkbenchHarness.start(
        cwd: r'C:\repo_decision_ok',
        mountAutoApproval: true,
        decisionAvailable: true,
        decisionModel: 'local-ollama/gemma4:12b',
      );
      addTearDown(harness.close);

      final events = <Map<String, dynamic>>[];
      final sub = harness.bridge.events.listen(events.add);
      addTearDown(sub.cancel);

      // 1. Initial GET /api/state shows decisionApproval available
      final st0 = await _httpJson(
        harness.server.port,
        'GET',
        '/api/state',
        csrfToken: harness.server.csrfToken,
      );
      expect(st0.statusCode, equals(200));
      expect(st0.body['permissionPolicy'], equals('interactive'));
      expect(st0.body['autoApprove'], isFalse);
      expect(
        st0.body['decisionApproval'],
        equals(<String, dynamic>{
          'available': true,
          'unavailableReason': null,
          'model': 'local-ollama/gemma4:12b',
        }),
      );

      // 2. Pending permission remains manual when switching to 'decision'
      final permFuture = harness.daemonPeer.sendRequest(
        AcpMethods.sessionRequestPermission,
        <String, dynamic>{
          'sessionId': harness.bridge.sessionId,
          'toolCall': <String, dynamic>{'toolCallId': 'tc_1', 'title': 'Run cmd'},
          'options': const <Map<String, dynamic>>[],
        },
      );
      await Future<void>.delayed(const Duration(milliseconds: 40));

      final toDecision = await _httpJson(
        harness.server.port,
        'POST',
        '/api/permissions/policy',
        csrfToken: harness.server.csrfToken,
        body: <String, dynamic>{'policy': 'decision'},
      );
      expect(toDecision.statusCode, equals(200));
      expect(toDecision.body['permissionPolicy'], equals('decision'));
      expect(toDecision.body['autoApprove'], isFalse);
      expect(toDecision.body['resolvedCount'], equals(0));
      expect(
        (toDecision.body['decisionApproval'] as Map)['available'],
        isTrue,
      );
      expect(
        harness.recordedRequests.last.method,
        equals(AcpMethods.autoApprovalSetMode),
      );
      expect(harness.recordedRequests.last.params['mode'], equals('decision'));

      // Pending permission is still waiting (not auto-approved on decision switch)
      final stPending = await _httpJson(
        harness.server.port,
        'GET',
        '/api/state',
        csrfToken: harness.server.csrfToken,
      );
      expect((stPending.body['pendingPermissions'] as List), hasLength(1));

      // 3. Switching to allow_once drains pending with allow_once and resets daemon auto_approval mode to interactive
      final toAllowOnce = await _httpJson(
        harness.server.port,
        'POST',
        '/api/permissions/policy',
        csrfToken: harness.server.csrfToken,
        body: <String, dynamic>{'policy': 'allow_once'},
      );
      expect(toAllowOnce.statusCode, equals(200));
      expect(toAllowOnce.body['permissionPolicy'], equals('allow_once'));
      expect(toAllowOnce.body['autoApprove'], isTrue);
      expect(toAllowOnce.body['resolvedCount'], equals(1));
      expect(
        harness.recordedRequests.last.method,
        equals(AcpMethods.autoApprovalSetMode),
      );
      expect(
        harness.recordedRequests.last.params['mode'],
        equals('interactive'),
      );
      final permRes = await permFuture as Map<dynamic, dynamic>;
      expect((permRes['outcome'] as Map)['optionId'], equals('allow_once'));

      // 4. Legacy autoApprove: false -> interactive still works
      final legacyOff = await _httpJson(
        harness.server.port,
        'POST',
        '/api/permissions/policy',
        csrfToken: harness.server.csrfToken,
        body: <String, dynamic>{'autoApprove': false},
      );
      expect(legacyOff.statusCode, equals(200));
      expect(legacyOff.body['permissionPolicy'], equals('interactive'));
      expect(legacyOff.body['autoApprove'], isFalse);

      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        events.any((e) =>
            e['type'] == 'permission_policy_updated' &&
            e['permissionPolicy'] == 'decision' &&
            e['decisionApproval'] is Map),
        isTrue,
      );
    });

    test('rejects policy=decision with HTTP 400 when decision model is unavailable and keeps current policy unchanged', () async {
      final harness = await _AutoApprovalWorkbenchHarness.start(
        cwd: r'C:\repo_decision_unavail',
        mountAutoApproval: true,
        decisionAvailable: false,
        unavailableReason: 'DECISION_MODEL_UNAVAILABLE',
      );
      addTearDown(harness.close);

      final st0 = await _httpJson(
        harness.server.port,
        'GET',
        '/api/state',
        csrfToken: harness.server.csrfToken,
      );
      expect(st0.statusCode, equals(200));
      expect(
        st0.body['decisionApproval'],
        equals(<String, dynamic>{
          'available': false,
          'unavailableReason': 'DECISION_MODEL_UNAVAILABLE',
          'model': null,
        }),
      );

      final rejectRes = await _httpJson(
        harness.server.port,
        'POST',
        '/api/permissions/policy',
        csrfToken: harness.server.csrfToken,
        body: <String, dynamic>{'policy': 'decision'},
      );
      expect(rejectRes.statusCode, equals(400));
      expect(rejectRes.body['reason'], equals('DECISION_MODEL_UNAVAILABLE'));
      expect(harness.bridge.permissionPolicy, equals('interactive'));
    });

    test('rejects policy=decision with HTTP 400 when auto_approval service is unmounted (-32601)', () async {
      final harness = await _AutoApprovalWorkbenchHarness.start(
        cwd: r'C:\repo_decision_unmounted',
        mountAutoApproval: false,
      );
      addTearDown(harness.close);

      final st0 = await _httpJson(
        harness.server.port,
        'GET',
        '/api/state',
        csrfToken: harness.server.csrfToken,
      );
      expect(st0.statusCode, equals(200));
      expect(
        st0.body['decisionApproval'],
        equals(<String, dynamic>{
          'available': false,
          'unavailableReason': 'AUTO_APPROVAL_UNMOUNTED',
          'model': null,
        }),
      );

      final rejectRes = await _httpJson(
        harness.server.port,
        'POST',
        '/api/permissions/policy',
        csrfToken: harness.server.csrfToken,
        body: <String, dynamic>{'policy': 'decision'},
      );
      expect(rejectRes.statusCode, equals(400));
      expect(rejectRes.body['reason'], equals('AUTO_APPROVAL_UNMOUNTED'));
      expect(harness.bridge.permissionPolicy, equals('interactive'));
    });
  });

  group('KanbanCliRunner --permission-policy validation [D-4205], [REQ-02]', () {
    late Directory tempDir;
    late Directory repoDir;
    late File dummyDaemonFile;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('fm_kanban_perm_policy_');
      repoDir = Directory(p.join(tempDir.path, 'repo'))..createSync();
      Directory(p.join(repoDir.path, '.jj')).createSync();
      dummyDaemonFile = File(p.join(tempDir.path, 'dummy_daemon.exe'))
        ..writeAsStringSync('stub');
    });

    tearDown(() {
      safeDeleteDir(tempDir);
    });

    test('accepts --permission-policy decision and rejects unknown policy with exit code 64', () async {
      final badOut = StringBuffer();
      final badErr = StringBuffer();
      final badCode = await KanbanCliRunner(out: badOut, err: badErr).run(<String>[
        '--cwd',
        repoDir.path,
        '--daemon',
        dummyDaemonFile.path,
        '--permission-policy',
        'bogus_policy',
      ]);
      expect(badCode, equals(64));
      expect(badErr.toString(), contains('--permission-policy'));

      var overrideCalled = false;
      final okRunner = KanbanCliRunner(
        out: StringBuffer(),
        err: StringBuffer(),
        daemonLaunchOverride: (resolved) {
          overrideCalled = true;
          return KanbanDaemonLaunchSpec(
            executable: p.join(tempDir.path, 'nonexistent_daemon.exe'),
            arguments: resolved.arguments,
          );
        },
      );
      final okCode = await okRunner.run(<String>[
        '--cwd',
        repoDir.path,
        '--daemon',
        dummyDaemonFile.path,
        '--no-open-browser',
        '--permission-policy',
        'decision',
      ]);
      // Validation succeeds and reaches spawn (which fails with exit 1 on nonexistent exe).
      expect(overrideCalled, isTrue);
      expect(okCode, equals(1));
    });
  });

  group('Web UI 3-Choice Approval Markup & Topbar Zero Layout Shift [D-4205]', () {
    test('embedded HTML/JS expose 3-choice radiogroup, disabled decision hint, and 3-state topbar text', () {
      expect(kanbanIndexHtml, contains('id="approval-policy-group"'));
      expect(kanbanIndexHtml, contains('role="radiogroup"'));
      expect(kanbanIndexHtml, contains('id="approval-mode-interactive"'));
      expect(kanbanIndexHtml, contains('id="approval-mode-decision"'));
      expect(kanbanIndexHtml, contains('id="approval-mode-allow-once"'));
      expect(kanbanIndexHtml, contains('id="approval-mode-hint"'));
      expect(kanbanIndexHtml, contains('disabled aria-disabled="true"'));
      expect(
        kanbanIndexHtml,
        contains('AI判定を利用するには .agent_os/models.json に "decision" を設定してください'),
      );
      expect(kanbanUiScript, contains('AI判定承認'));
      expect(kanbanUiScript, contains('全自動承認'));
      expect(kanbanUiScript, contains('手動承認'));
      expect(kanbanUiScript, contains('[AI判定 自動承認]'));
      expect(kanbanUiScript, contains('setApprovalPolicy'));
    });
  });
}
