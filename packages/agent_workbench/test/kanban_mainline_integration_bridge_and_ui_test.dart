import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_wire/agent_wire.dart';
import 'package:agent_workbench/agent_workbench.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../tool/embed_web_assets.dart' as embedder;
import 'support/workbench_test_support.dart';

const Object _unhandled = Object();

class _MainlineMockHarness {
  _MainlineMockHarness._({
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

  static Future<_MainlineMockHarness> start({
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
            'serverInfo': <String, dynamic>{'name': 'mock_mainline_daemon'},
          };
        case 'session/new':
          return <String, dynamic>{
            'sessionId': 'sess_ml_${++sessionSeq}',
            'configOptions': const <Map<String, dynamic>>[],
            '_meta': const <String, dynamic>{'fm_agent_os/runPhase': 'task'},
          };
        case '_fm_agent_os/board_list':
          return <String, dynamic>{
            'cards': const <Map<String, dynamic>>[],
            'mode': botHome != null ? 'bot' : 'mode_a',
            'isIdle': true,
            'activeCardRuns': 0,
            'integratingCardCount': 0,
          };
        case '_fm_agent_os/processes':
          return <String, dynamic>{
            'lead': <String, dynamic>{
              'pid': 1,
              'state': 'idle',
              'jjChangeId': 'chg_main_1',
              'jjOpId': 'op_main_1',
            },
            'processes': const <Map<String, dynamic>>[],
          };
        case '_fm_agent_os/status':
          return <String, dynamic>{
            'daemonPid': 6161,
            'board': <String, dynamic>{
              'isIdle': true,
              'activeCardRuns': 0,
            },
          };
        case '_fm_agent_os/persona_list':
          return <String, dynamic>{
            'botMode': botHome != null,
            'needsBootstrap': false,
            'personas': const <Map<String, dynamic>>[
              <String, dynamic>{
                'personaId': 'default',
                'displayName': 'Default',
              },
              <String, dynamic>{
                'personaId': 'reviewer',
                'displayName': 'Reviewer',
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
      daemonPid: 6161,
    );
    await bridge.connect();

    final server = await KanbanServer.start(
      bridge: bridge,
      port: 0,
      out: StringBuffer(),
      err: StringBuffer(),
    );

    return _MainlineMockHarness._(
      pair: pair,
      daemonPeer: daemonPeer,
      bridge: bridge,
      server: server,
      recordedRequests: recorded,
    );
  }

  Future<void> close() async {
    await server.shutdown();
    await bridge.dispose();
    await daemonPeer.close(closeOutput: true);
    await pair.close();
  }
}

void main() {
  final repoRoot = resolveRepoRoot();
  final pkgRoot = p.join(repoRoot, 'packages', 'agent_workbench');
  final webDir = Directory(p.join(pkgRoot, 'web'));

  String readWebFile(List<String> segments) {
    final file = File(p.joinAll(<String>[webDir.path, ...segments]));
    return embedder.normalizeLineEndingsToLf(file.readAsStringSync());
  }

  group('Pure-Wire Boundary, Asset Sync & Security Hygiene [D-1820], [REQ-09]', () {
    test('agent_workbench pubspec and lib/ have ZERO engine package dependencies', () {
      final pubspec = File(p.join(pkgRoot, 'pubspec.yaml')).readAsStringSync();
      const forbiddenDeps = <String>[
        'agent_domain',
        'agent_kernel',
        'agent_drivers',
        'agent_runtime',
        'agent_acp',
      ];
      for (final dep in forbiddenDeps) {
        expect(pubspec, isNot(contains(dep)));
      }

      final libFiles = Directory(p.join(pkgRoot, 'lib'))
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'));
      for (final file in libFiles) {
        final content = file.readAsStringSync();
        for (final dep in forbiddenDeps) {
          expect(
            content,
            isNot(contains('package:$dep')),
            reason: 'Pure-Wire violation in ${p.relative(file.path, from: pkgRoot)}',
          );
        }
      }
    });

    test('web/ assets and kanban_ui_assets.dart are synced, XSS-safe, and have 0 https?://', () {
      final webFiles = webDir
          .listSync(recursive: true)
          .whereType<File>()
          .toList(growable: false);
      expect(webFiles.length, equals(10));

      final urlPattern = RegExp(r'https?://', caseSensitive: false);
      for (final file in <File>[
        ...webFiles,
        File(p.join(pkgRoot, 'lib', 'src', 'kanban_ui_assets.dart')),
      ]) {
        expect(
          urlPattern.allMatches(file.readAsStringSync()),
          isEmpty,
          reason: 'External URL found in ${p.relative(file.path, from: pkgRoot)}',
        );
      }

      expect(kanbanIndexHtml, isNot(contains('xmlns=')));
      expect(
        RegExp(r'\.(?:innerHTML|outerHTML)\b|\binsertAdjacentHTML\b|\bDOMParser\b')
            .allMatches(kanbanUiScript),
        isEmpty,
      );
      expect(
        RegExp(
          r'\bon(?:click|error|load|submit|change|input|keydown|keyup|mouseover)\s*=',
          caseSensitive: false,
        ).allMatches(kanbanIndexHtml),
        isEmpty,
      );

      final bundle = embedder.buildEmbeddedWebAssets(webDir);
      final diskBytes =
          File(p.join(pkgRoot, 'lib', 'src', 'kanban_ui_assets.dart'))
              .readAsBytesSync();
      expect(diskBytes.contains(13), isFalse);
      expect(utf8.decode(diskBytes), equals(bundle.dartSource));
    });
  });

  group('Pure-Wire Bridge Normalization, Auto-Approve Audit & Redaction [D-1820], [REQ-05]', () {
    test('GET /api/state normalizes all 12 new card fields + unmetDependencyCardIds + integratingCardCount and redacts secrets', () async {
      final tempDir = createTempTestDir('fm_wp4_norm_');
      const dummySecret = 'sk-secret-integrator-token-12345';
      final redactor = WireSecretRedactor(initialSecrets: const <String>[dummySecret]);

      final harness = await _MainlineMockHarness.start(
        cwd: tempDir.path,
        botHome: tempDir.path,
        redactor: redactor,
        customHandler: (method, params, _) async {
          if (method == '_fm_agent_os/board_list') {
            return <String, dynamic>{
              'mode': 'bot',
              'isIdle': false,
              'activeCardRuns': 1,
              'integratingCardCount': 2,
              'cards': <Map<String, dynamic>>[
                <String, dynamic>{
                  'cardId': 'card_legacy',
                  'title': 'Legacy Card',
                  'state': 'backlog',
                },
                <String, dynamic>{
                  'cardId': 'card_integrated',
                  'title': 'Integrated Card',
                  'state': 'done',
                  'dependsOnCardIds': <String>[' card_legacy ', 'card_legacy'],
                  'unmetDependencyCardIds': const <String>[],
                  'integrationStatus': 'integrated',
                  'integratedCommitId': '0123456789abcdef0123456789abcdef01234567',
                  'integrationMergeChangeId': 'mrgchg123456',
                  'finalizerChangeId': 'finchg123456',
                  'finalizerCommitId': 'fedcba9876543210fedcba9876543210fedcba98',
                  'squashedChangeId': 'sqchg1234567',
                  'squashedCommitId': 'abcdef0123456789abcdef0123456789abcdef01',
                  'integratedAtUtc': '2026-12-16T00:00:00Z',
                  'integratedBy': 'system:$dummySecret',
                  'integrationOpId': 'op9999',
                  'workspaceArchived': true,
                },
              ],
            };
          }
          return _unhandled;
        },
      );
      addTearDown(harness.close);

      final res = await loopbackHttpJsonRequest(
        harness.server.port,
        'GET',
        '/api/state',
        headers: <String, String>{'X-CSRF-Token': harness.server.csrfToken},
      );
      expect(res.status, equals(200));
      final body = res.json!;
      expect(body['integratingCardCount'], equals(2));
      expect((body['boardStatus'] as Map)['integratingCardCount'], equals(2));

      final cards = (body['cards'] as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList(growable: false);
      final legacy = cards.firstWhere((c) => c['cardId'] == 'card_legacy');
      expect(legacy['dependsOnCardIds'], isEmpty);
      expect(legacy['unmetDependencyCardIds'], isEmpty);
      expect(legacy['integrationStatus'], equals('not_integrated'));
      expect(legacy['integratedCommitId'], isNull);
      expect(legacy['integrationMergeChangeId'], isNull);
      expect(legacy['finalizerChangeId'], isNull);
      expect(legacy['finalizerCommitId'], isNull);
      expect(legacy['squashedChangeId'], isNull);
      expect(legacy['squashedCommitId'], isNull);
      expect(legacy['integratedAtUtc'], isNull);
      expect(legacy['integratedBy'], isNull);
      expect(legacy['integrationOpId'], isNull);
      expect(legacy['workspaceArchived'], isFalse);

      final integ = cards.firstWhere((c) => c['cardId'] == 'card_integrated');
      expect(integ['dependsOnCardIds'], equals(<String>['card_legacy']));
      expect(integ['integrationStatus'], equals('integrated'));
      expect(integ['integratedCommitId'], equals('0123456789abcdef0123456789abcdef01234567'));
      expect(integ['integrationMergeChangeId'], equals('mrgchg123456'));
      expect(integ['finalizerChangeId'], equals('finchg123456'));
      expect(integ['finalizerCommitId'], equals('fedcba9876543210fedcba9876543210fedcba98'));
      expect(integ['squashedChangeId'], equals('sqchg1234567'));
      expect(integ['squashedCommitId'], equals('abcdef0123456789abcdef0123456789abcdef01'));
      expect(integ['integratedAtUtc'], equals('2026-12-16T00:00:00Z'));
      expect(integ['integratedBy'], equals('system:<REDACTED>'));
      expect(integ['integrationOpId'], equals('op9999'));
      expect(integ['workspaceArchived'], isTrue);
      expect(res.body, isNot(contains(dummySecret)));
    });

    test('permission_auto_approved events ALWAYS include autoApproved: true for allow_once/allow_always/reject_once (RV-005)', () async {
      final tempDir = createTempTestDir('fm_wp4_auto_');
      for (final policy in const <String>['allow_once', 'allow_always', 'reject_once']) {
        final harness = await _MainlineMockHarness.start(
          cwd: tempDir.path,
          botHome: tempDir.path,
          permissionPolicy: policy,
        );
        final events = <Map<String, dynamic>>[];
        final sub = harness.bridge.events.listen(events.add);
        try {
          final rpcRes = await harness.daemonPeer.sendRequest(
            'session/request_permission',
            <String, dynamic>{
              'sessionId': harness.bridge.sessionId,
              'toolCall': <String, dynamic>{
                'toolCallId': 'tc_$policy',
                'title': 'Approve test',
              },
              'options': const <Map<String, dynamic>>[],
            },
          ) as Map<dynamic, dynamic>;
          expect((rpcRes['outcome'] as Map)['optionId'], equals(policy));
          await Future<void>.delayed(const Duration(milliseconds: 20));
          final autoEvents = events
              .where((e) => e['type'] == 'permission_auto_approved')
              .toList(growable: false);
          expect(autoEvents.length, equals(1), reason: 'policy=$policy');
          expect(autoEvents.single['autoApproved'], isTrue, reason: 'policy=$policy');
          expect(autoEvents.single['optionId'], equals(policy));
        } finally {
          await sub.cancel();
          await harness.close();
        }
      }
    });
  });

  group('REST APIs, CSRF Guard, Error Mapping & WebSocket board_event [D-1820], [REQ-07]', () {
    test('all 4 new POST routes reject missing/bad CSRF token and foreign Origin with 403 and zero RPCs', () async {
      final tempDir = createTempTestDir('fm_wp4_csrf_');
      final harness = await _MainlineMockHarness.start(
        cwd: tempDir.path,
        botHome: tempDir.path,
      );
      addTearDown(harness.close);

      final initialCount = harness.recordedRequests.length;
      final routes = <({String path, Map<String, dynamic> body})>[
        (path: '/api/board/retry_integrate', body: <String, dynamic>{'cardId': 'c1'}),
        (path: '/api/board/archive', body: <String, dynamic>{'cardId': 'c1'}),
        (path: '/api/board/delete', body: <String, dynamic>{'cardId': 'c1'}),
        (path: '/api/board/plan_squash', body: <String, dynamic>{'planDir': 'docs/plan_x'}),
      ];

      for (final r in routes) {
        final noToken = await loopbackHttpJsonRequest(
          harness.server.port,
          'POST',
          r.path,
          jsonBody: r.body,
        );
        expect(noToken.status, equals(403), reason: 'missing token on ${r.path}');

        final badToken = await loopbackHttpJsonRequest(
          harness.server.port,
          'POST',
          r.path,
          headers: const <String, String>{'X-CSRF-Token': 'wrong-token'},
          jsonBody: r.body,
        );
        expect(badToken.status, equals(403), reason: 'bad token on ${r.path}');

        final badOrigin = await loopbackHttpJsonRequest(
          harness.server.port,
          'POST',
          r.path,
          headers: <String, String>{
            'X-CSRF-Token': harness.server.csrfToken,
            'Origin': 'http://evil.example',
          },
          jsonBody: r.body,
        );
        expect(badOrigin.status, equals(403), reason: 'foreign origin on ${r.path}');
      }

      expect(harness.recordedRequests.length, equals(initialCount));
    });

    test('create/update/batch_create forward dependsOnCardIds and new 4 routes forward RPCs + error mappings (400/403/404/409)', () async {
      final tempDir = createTempTestDir('fm_wp4_rest_');
      final harness = await _MainlineMockHarness.start(
        cwd: tempDir.path,
        botHome: tempDir.path,
        customHandler: (method, params, daemonPeer) async {
          switch (method) {
            case '_fm_agent_os/board_create':
              if (params['title'] == 'Trigger Unmet') {
                throw const WireJsonRpcException(
                  WireJsonRpcErrorCodes.invalidParams,
                  'Unmet card dependencies',
                  data: <String, dynamic>{
                    'code': 'ECONFLICT',
                    'reason': 'UNMET_CARD_DEPENDENCIES',
                    'unmetDependencyCardIds': <String>['card_wp1'],
                  },
                );
              }
              return <String, dynamic>{
                'card': <String, dynamic>{
                  'cardId': params['cardId'] ?? 'card_created',
                  'title': params['title'],
                  'state': 'backlog',
                  'dependsOnCardIds': params['dependsOnCardIds'] ?? const <String>[],
                  'unmetDependencyCardIds': params['dependsOnCardIds'] ?? const <String>[],
                },
              };
            case '_fm_agent_os/board_update':
              return <String, dynamic>{
                'card': <String, dynamic>{
                  'cardId': params['cardId'],
                  'title': 'Updated',
                  'state': 'backlog',
                  'dependsOnCardIds': params['dependsOnCardIds'] ?? const <String>[],
                },
              };
            case '_fm_agent_os/board_batch_create':
              final items = params['items'] as List;
              return <String, dynamic>{
                'cards': <Map<String, dynamic>>[
                  for (var i = 0; i < items.length; i++)
                    <String, dynamic>{
                      'cardId': 'card_batch_$i',
                      'title': (items[i] as Map)['title'],
                      'state': 'backlog',
                      'dependsOnCardIds': (items[i] as Map)['dependsOnCardIds'] ?? const <String>[],
                    },
                ],
              };
            case '_fm_agent_os/board_retry_integrate':
              final cid = params['cardId'] as String;
              if (cid == 'missing') {
                throw const WireJsonRpcException(
                  WireJsonRpcErrorCodes.invalidParams,
                  'Not found',
                  data: <String, dynamic>{'code': 'ENOENT', 'reason': 'CARD_NOT_FOUND'},
                );
              }
              if (cid == 'still_conflicted') {
                throw const WireJsonRpcException(
                  WireJsonRpcErrorCodes.invalidParams,
                  'Still conflicted',
                  data: <String, dynamic>{
                    'code': 'ECONFLICT',
                    'reason': 'CARD_STILL_HAS_CONFLICTS',
                    'conflictedFiles': <String>['lib/a.dart'],
                  },
                );
              }
              return <String, dynamic>{
                'card': <String, dynamic>{
                  'cardId': cid,
                  'title': 'Retried',
                  'state': 'done',
                  'integrationStatus': 'integrated',
                  'integratedCommitId': 'abcdef123456',
                },
              };
            case '_fm_agent_os/board_archive':
              if (params['cardId'] == 'has_unarchived_child') {
                throw const WireJsonRpcException(
                  WireJsonRpcErrorCodes.invalidParams,
                  'Has unarchived children',
                  data: <String, dynamic>{
                    'code': 'ECONFLICT',
                    'reason': 'HAS_UNARCHIVED_DESCENDANT_WORKSPACES',
                  },
                );
              }
              if (params['cardId'] == 'done_abandon') {
                throw const WireJsonRpcException(
                  WireJsonRpcErrorCodes.invalidParams,
                  'Cannot abandon integrated',
                  data: <String, dynamic>{
                    'code': 'EINVAL',
                    'reason': 'CANNOT_ABANDON_INTEGRATED_CHANGE',
                  },
                );
              }
              return <String, dynamic>{
                'card': <String, dynamic>{
                  'cardId': params['cardId'],
                  'title': 'Archived',
                  'state': 'done',
                  'workspaceArchived': true,
                },
                'archivedCardIds': <String>[params['cardId'] as String, 'parent_1'],
                'alreadyArchived': false,
              };
            case '_fm_agent_os/board_delete':
              if (params['cardId'] == 'has_children') {
                throw const WireJsonRpcException(
                  WireJsonRpcErrorCodes.invalidParams,
                  'Has descendants',
                  data: <String, dynamic>{
                    'code': 'ECONFLICT',
                    'reason': 'TASK_HAS_DESCENDANTS',
                  },
                );
              }
              if (params['cardId'] == 'dep_ref') {
                throw const WireJsonRpcException(
                  WireJsonRpcErrorCodes.invalidParams,
                  'Referenced by dependent cards',
                  data: <String, dynamic>{
                    'code': 'ECONFLICT',
                    'reason': 'REFERENCED_BY_DEPENDENT_CARDS',
                  },
                );
              }
              return <String, dynamic>{
                'deletedCardId': params['cardId'],
                'cascadedArchivedCardIds': const <String>['parent_done'],
              };
            case '_fm_agent_os/board_plan_squash':
              if (params['planDir'] == 'unsafe') {
                throw const WireJsonRpcException(
                  WireJsonRpcErrorCodes.invalidParams,
                  'Unsafe range',
                  data: <String, dynamic>{
                    'code': 'ECONFLICT',
                    'reason': 'PLAN_SQUASH_UNSAFE_RANGE',
                    'unrelatedCommits': <String>['deadbeef'],
                  },
                );
              }
              if (params['planDir'] == 'stale') {
                throw const WireJsonRpcException(
                  WireJsonRpcErrorCodes.invalidParams,
                  'Stale state',
                  data: <String, dynamic>{
                    'code': 'ECONFLICT',
                    'reason': 'PLAN_SQUASH_STALE_STATE',
                  },
                );
              }
              // Trigger permission_request and wait for approval round-trip!
              final permRes = await daemonPeer.sendRequest(
                'session/request_permission',
                <String, dynamic>{
                  'sessionId': params['sessionId'],
                  'toolCall': <String, dynamic>{
                    'toolCallId': 'tc_squash_1',
                    'title': 'Squash plan commits',
                    'content': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'type': 'content',
                        'content': <String, dynamic>{
                          'type': 'text',
                          'text': 'diff --git a/x b/x',
                        },
                      },
                    ],
                  },
                  'options': const <Map<String, dynamic>>[
                    <String, dynamic>{'optionId': 'allow_once', 'name': 'Approve'},
                    <String, dynamic>{'optionId': 'reject_once', 'name': 'Reject'},
                  ],
                  '_meta': const <String, dynamic>{
                    'fm_agent_os/approval': <String, dynamic>{
                      'requestId': 'req_squash_1',
                      'syscallName': 'board_plan_squash',
                    },
                  },
                },
              ) as Map<dynamic, dynamic>;
              final optionId = (permRes['outcome'] as Map)['optionId'];
              if (optionId == 'reject_once') {
                throw const WireJsonRpcException(
                  WireJsonRpcErrorCodes.invalidParams,
                  'Approval denied',
                  data: <String, dynamic>{
                    'code': 'EPERM',
                    'reason': 'APPROVAL_DENIED',
                  },
                );
              }
              return <String, dynamic>{
                'planDir': params['planDir'] ?? 'docs/plan_x',
                'squashedChangeId': 'sqchg_final_1',
                'squashedCommitId': 'sqcom_final_1',
                'squashedCardIds': const <String>['wp1', 'acc1'],
                'opId': 'op_squash_1',
              };
            default:
              return _unhandled;
          }
        },
      );
      addTearDown(harness.close);

      final csrf = <String, String>{'X-CSRF-Token': harness.server.csrfToken};

      // 1. Create / Update / Batch Create forwarding dependsOnCardIds
      final createRes = await loopbackHttpJsonRequest(
        harness.server.port,
        'POST',
        '/api/board/create',
        headers: csrf,
        jsonBody: <String, dynamic>{
          'title': 'WP-2',
          'dependsOnCardIds': <String>[' card_wp1 ', 'card_wp1'],
        },
      );
      expect(createRes.status, equals(200));
      expect(
        (createRes.json!['card'] as Map)['dependsOnCardIds'],
        equals(<String>['card_wp1']),
      );

      final updateClearRes = await loopbackHttpJsonRequest(
        harness.server.port,
        'POST',
        '/api/board/update',
        headers: csrf,
        jsonBody: <String, dynamic>{
          'cardId': 'card_created',
          'dependsOnCardIds': null,
        },
      );
      expect(updateClearRes.status, equals(200));
      final lastUpdateReq = harness.recordedRequests.lastWhere(
        (r) => r.method == '_fm_agent_os/board_update',
      );
      expect(lastUpdateReq.params.containsKey('dependsOnCardIds'), isTrue);
      expect(lastUpdateReq.params['dependsOnCardIds'], isNull);

      final batchRes = await loopbackHttpJsonRequest(
        harness.server.port,
        'POST',
        '/api/board/batch_create',
        headers: csrf,
        jsonBody: <String, dynamic>{
          'items': <Map<String, dynamic>>[
            <String, dynamic>{'tempId': 't1', 'title': 'WP-1'},
            <String, dynamic>{
              'tempId': 't2',
              'title': 'WP-2',
              'dependsOnCardIds': <String>['t1'],
            },
          ],
        },
      );
      expect(batchRes.status, equals(200));
      expect(
        ((batchRes.json!['cards'] as List)[1] as Map)['dependsOnCardIds'],
        equals(<String>['t1']),
      );

      // Unmet dependencies -> 409 + structured data
      final unmetRes = await loopbackHttpJsonRequest(
        harness.server.port,
        'POST',
        '/api/board/create',
        headers: csrf,
        jsonBody: <String, dynamic>{'title': 'Trigger Unmet', 'autoStart': true},
      );
      expect(unmetRes.status, equals(409));
      expect(unmetRes.json!['reason'], equals('UNMET_CARD_DEPENDENCIES'));
      expect(
        (unmetRes.json!['data'] as Map)['unmetDependencyCardIds'],
        equals(<String>['card_wp1']),
      );

      // Invalid dependsOnCardIds type -> 400
      final badDepsRes = await loopbackHttpJsonRequest(
        harness.server.port,
        'POST',
        '/api/board/create',
        headers: csrf,
        jsonBody: <String, dynamic>{'title': 'Bad', 'dependsOnCardIds': 'not_a_list'},
      );
      expect(badDepsRes.status, equals(400));

      // 2. retry_integrate (200 / 400 / 404 / 409)
      expect(
        (await loopbackHttpJsonRequest(
          harness.server.port,
          'POST',
          '/api/board/retry_integrate',
          headers: csrf,
          jsonBody: <String, dynamic>{},
        )).status,
        equals(400),
      );
      expect(
        (await loopbackHttpJsonRequest(
          harness.server.port,
          'POST',
          '/api/board/retry_integrate',
          headers: csrf,
          jsonBody: <String, dynamic>{'cardId': 'missing'},
        )).status,
        equals(404),
      );
      final conflictRetry = await loopbackHttpJsonRequest(
        harness.server.port,
        'POST',
        '/api/board/retry_integrate',
        headers: csrf,
        jsonBody: <String, dynamic>{'cardId': 'still_conflicted'},
      );
      expect(conflictRetry.status, equals(409));
      expect(
        (conflictRetry.json!['data'] as Map)['conflictedFiles'],
        equals(<String>['lib/a.dart']),
      );
      final okRetry = await loopbackHttpJsonRequest(
        harness.server.port,
        'POST',
        '/api/board/retry_integrate',
        headers: csrf,
        jsonBody: <String, dynamic>{'cardId': 'c_ok'},
      );
      expect(okRetry.status, equals(200));
      expect((okRetry.json!['card'] as Map)['integrationStatus'], equals('integrated'));

      // 3. archive (200 / 400 / 409)
      expect(
        (await loopbackHttpJsonRequest(
          harness.server.port,
          'POST',
          '/api/board/archive',
          headers: csrf,
          jsonBody: <String, dynamic>{'cardId': 'has_unarchived_child'},
        )).status,
        equals(409),
      );
      expect(
        (await loopbackHttpJsonRequest(
          harness.server.port,
          'POST',
          '/api/board/archive',
          headers: csrf,
          jsonBody: <String, dynamic>{'cardId': 'done_abandon', 'abandonChange': true},
        )).status,
        equals(400),
      );
      final okArchive = await loopbackHttpJsonRequest(
        harness.server.port,
        'POST',
        '/api/board/archive',
        headers: csrf,
        jsonBody: <String, dynamic>{'cardId': 'leaf_1'},
      );
      expect(okArchive.status, equals(200));
      expect(okArchive.json!['archivedCardIds'], equals(<String>['leaf_1', 'parent_1']));
      expect((okArchive.json!['card'] as Map)['workspaceArchived'], isTrue);

      // 4. delete (200 / 409 TASK_HAS_DESCENDANTS & REFERENCED_BY_DEPENDENT_CARDS)
      final delChild = await loopbackHttpJsonRequest(
        harness.server.port,
        'POST',
        '/api/board/delete',
        headers: csrf,
        jsonBody: <String, dynamic>{'cardId': 'has_children'},
      );
      expect(delChild.status, equals(409));
      expect(delChild.json!['reason'], equals('TASK_HAS_DESCENDANTS'));

      final delRef = await loopbackHttpJsonRequest(
        harness.server.port,
        'POST',
        '/api/board/delete',
        headers: csrf,
        jsonBody: <String, dynamic>{'cardId': 'dep_ref'},
      );
      expect(delRef.status, equals(409));
      expect(delRef.json!['reason'], equals('REFERENCED_BY_DEPENDENT_CARDS'));

      final okDel = await loopbackHttpJsonRequest(
        harness.server.port,
        'POST',
        '/api/board/delete',
        headers: csrf,
        jsonBody: <String, dynamic>{'cardId': 'leaf_2', 'abandonChange': true},
      );
      expect(okDel.status, equals(200));
      expect(okDel.json!['deletedCardId'], equals('leaf_2'));
      expect(okDel.json!['cascadedArchivedCardIds'], equals(<String>['parent_done']));

      // 5. plan_squash (400 / 409 unsafe & stale / 403 reject / 200 approve via WS permission_requested)
      expect(
        (await loopbackHttpJsonRequest(
          harness.server.port,
          'POST',
          '/api/board/plan_squash',
          headers: csrf,
          jsonBody: <String, dynamic>{},
        )).status,
        equals(400),
      );
      final unsafeSquash = await loopbackHttpJsonRequest(
        harness.server.port,
        'POST',
        '/api/board/plan_squash',
        headers: csrf,
        jsonBody: <String, dynamic>{'planDir': 'unsafe'},
      );
      expect(unsafeSquash.status, equals(409));
      expect(
        (unsafeSquash.json!['data'] as Map)['unrelatedCommits'],
        equals(<String>['deadbeef']),
      );
      expect(
        (await loopbackHttpJsonRequest(
          harness.server.port,
          'POST',
          '/api/board/plan_squash',
          headers: csrf,
          jsonBody: <String, dynamic>{'planDir': 'stale'},
        )).status,
        equals(409),
      );

      // Connect WS to capture permission_requested and drive both Reject (403) and Approve (200)
      final ws = await WebSocket.connect(
        'ws://127.0.0.1:${harness.server.port}/ws?token=${harness.server.csrfToken}',
      );
      final permQueue = <Map<String, dynamic>>[];
      final snapshotReady = Completer<void>();
      var nextPermCompleter = Completer<Map<String, dynamic>>();
      final wsSub = ws.listen((raw) {
        final decoded = jsonDecode(raw as String) as Map<String, dynamic>;
        if (decoded['type'] == 'snapshot' && !snapshotReady.isCompleted) {
          snapshotReady.complete();
        }
        if (decoded['type'] == 'permission_requested') {
          final pObj = Map<String, dynamic>.from(decoded['permission'] as Map);
          permQueue.add(pObj);
          if (!nextPermCompleter.isCompleted) {
            nextPermCompleter.complete(pObj);
          }
        }
      });
      addTearDown(() async {
        await wsSub.cancel();
        await ws.close();
      });
      await snapshotReady.future.timeout(const Duration(seconds: 3));

      // Reject path -> 403 APPROVAL_DENIED
      final rejectFuture = loopbackHttpJsonRequest(
        harness.server.port,
        'POST',
        '/api/board/plan_squash',
        headers: csrf,
        jsonBody: <String, dynamic>{'planDir': 'docs/plan_x', 'message': 'squash msg'},
      );
      final permReject = await nextPermCompleter.future.timeout(const Duration(seconds: 3));
      nextPermCompleter = Completer<Map<String, dynamic>>();
      final respReject = await loopbackHttpJsonRequest(
        harness.server.port,
        'POST',
        '/api/permissions/respond',
        headers: csrf,
        jsonBody: <String, dynamic>{
          'requestId': permReject['requestId'],
          'optionId': 'reject_once',
        },
      );
      expect(respReject.status, equals(200));
      final rejectRes = await rejectFuture;
      expect(rejectRes.status, equals(403));
      expect(rejectRes.json!['reason'], equals('APPROVAL_DENIED'));

      // Approve path -> 200 + sessionId verified
      final approveFuture = loopbackHttpJsonRequest(
        harness.server.port,
        'POST',
        '/api/board/plan_squash',
        headers: csrf,
        jsonBody: <String, dynamic>{'cardId': 'card_acc', 'message': 'final squash'},
      );
      final permApprove = await nextPermCompleter.future.timeout(const Duration(seconds: 3));
      final respApprove = await loopbackHttpJsonRequest(
        harness.server.port,
        'POST',
        '/api/permissions/respond',
        headers: csrf,
        jsonBody: <String, dynamic>{
          'requestId': permApprove['requestId'],
          'optionId': 'allow_once',
        },
      );
      expect(respApprove.status, equals(200));
      final approveRes = await approveFuture;
      expect(approveRes.status, equals(200));
      expect(approveRes.json!['squashedChangeId'], equals('sqchg_final_1'));
      expect(approveRes.json!['squashedCommitId'], equals('sqcom_final_1'));

      final lastSquashReq = harness.recordedRequests.lastWhere(
        (r) => r.method == '_fm_agent_os/board_plan_squash',
      );
      expect(lastSquashReq.params['sessionId'], equals(harness.bridge.sessionId));
      expect(lastSquashReq.params['cardId'], equals('card_acc'));
      expect(lastSquashReq.params['message'], equals('final squash'));
    });

    test('WebSocket streams all 5 new board_event kinds with normalized cards', () async {
      final tempDir = createTempTestDir('fm_wp4_ws_');
      final harness = await _MainlineMockHarness.start(
        cwd: tempDir.path,
        botHome: tempDir.path,
      );
      addTearDown(harness.close);

      final ws = await WebSocket.connect(
        'ws://127.0.0.1:${harness.server.port}/ws?token=${harness.server.csrfToken}',
      );
      final receivedKinds = <String>[];
      final receivedEvents = <Map<String, dynamic>>[];
      final snapshotReady = Completer<void>();
      final allFiveDone = Completer<void>();
      final sub = ws.listen((raw) {
        final msg = jsonDecode(raw as String) as Map<String, dynamic>;
        if (msg['type'] == 'snapshot' && !snapshotReady.isCompleted) {
          snapshotReady.complete();
        }
        if (msg['type'] == 'board_event') {
          receivedEvents.add(msg);
          final kind = (msg['kind'] as String?) ?? '';
          receivedKinds.add(kind);
          if (receivedKinds.length >= 5 && !allFiveDone.isCompleted) {
            allFiveDone.complete();
          }
        }
      });
      addTearDown(() async {
        await sub.cancel();
        await ws.close();
      });
      await snapshotReady.future.timeout(const Duration(seconds: 3));

      const expectedKinds = <String>[
        'card_integration_started',
        'card_integrated',
        'card_integration_failed',
        'card_workspace_archived',
        'plan_squashed',
      ];
      for (final kind in expectedKinds) {
        harness.daemonPeer.sendNotification('_fm_agent_os/board_event', <String, dynamic>{
          'kind': kind,
          'cardId': 'c_$kind',
          'state': kind == 'card_integration_failed' ? 'conflict' : 'done',
          'card': <String, dynamic>{
            'cardId': 'c_$kind',
            'title': 'Card $kind',
            'state': kind == 'card_integration_failed' ? 'conflict' : 'done',
            'integrationStatus': kind == 'card_integrated'
                ? 'integrated'
                : (kind == 'card_integration_failed' ? 'conflict' : 'not_integrated'),
            'workspaceArchived': kind == 'card_workspace_archived',
          },
          'message': 'event $kind',
          'timestampUtc': '2026-12-16T00:00:00Z',
        });
      }

      await allFiveDone.future.timeout(const Duration(seconds: 3));
      expect(receivedKinds, equals(expectedKinds));
      for (final ev in receivedEvents) {
        final card = Map<String, dynamic>.from(ev['card'] as Map);
        expect(card['taskId'], equals(card['cardId']));
        expect(card.containsKey('dependsOnCardIds'), isTrue);
        expect(card.containsKey('unmetDependencyCardIds'), isTrue);
        expect(card.containsKey('integrationStatus'), isTrue);
        expect(card.containsKey('workspaceArchived'), isTrue);
      }
    });
  });

  group('3-Pane Web UI Controls, Badges & Escalation Guards [D-1820]', () {
    test('index.html, styles.css, and js modules expose dependency selection, integration/archive badges, SoD-safe retry button, and 5 board_event kinds', () {
      final html = readWebFile(<String>['index.html']);
      final css = readWebFile(<String>['styles.css']);
      final stateJs = readWebFile(<String>['js', '01_state_and_api.js']);
      final kanbanJs = readWebFile(<String>['js', '05_pane_right_kanban.js']);
      final wsInitJs = readWebFile(<String>['js', '08_ws_and_init.js']);

      for (final anchor in const <String>[
        'id="kanban-error-banner"',
        'id="ce-depends-on-wrap"',
        'id="ce-depends-on-list"',
        'id="plan-squash-dialog"',
        'id="squash-message-input"',
        'id="btn-squash-submit"',
        'id="card-delete-dialog"',
        'id="btn-delete-confirm"',
      ]) {
        expect(html, contains(anchor), reason: 'index.html missing $anchor');
      }

      for (final cls in const <String>[
        '.dep-checkbox-list',
        '.badge.dep-wait',
        '.badge.integ-running',
        '.badge.integ-ok',
        '.badge.integ-squashed',
        '.badge.integ-empty',
        '.badge.integ-conflict',
        '.badge.integ-failed',
        '.badge.ws-archived',
      ]) {
        expect(css, contains(cls), reason: 'styles.css missing $cls');
      }

      // REST helpers & SoD-safe post-approval escalation check (RV-002)
      for (final token in const <String>[
        "api('/api/board/retry_integrate', 'POST'",
        "api('/api/board/archive', 'POST'",
        "api('/api/board/delete', 'POST'",
        "api('/api/board/batch_delete', 'POST'",
        "api('/api/board/plan_squash', 'POST'",
        'function isPostApprovalIntegrationEscalation(card)',
        "diag === 'MAINLINE_MERGE_CONFLICT'",
        "diag === 'MAINLINE_WORKING_COPY_CONFLICT'",
        "diag === 'MAINLINE_INTEGRATION_FAILED'",
        "diag === 'PLAN_FINALIZER_FAILED'",
        "diag === 'INTEGRATION_INTERRUPTED_ON_RESTART'",
        'function parsePlanAcceptanceHeader(card)',
        'function formatIntegrationBadgeInfo(card)',
        '🔄 本流統合中',
        '📦 Squash済 (',
        '✅ 本流統合済',
        '⚪ 変更なし統合完',
        '⚠️ 本流競合 (',
        '❌ 統合失敗',
        'UNMET_CARD_DEPENDENCIES',
      ]) {
        expect(stateJs, contains(token), reason: '01_state_and_api.js missing $token');
      }

      // Kanban card badges, drag-and-drop UNMET_CARD_DEPENDENCIES, detail buttons, bulk/force delete, and decompose dependsOnCardIds
      for (final token in const <String>[
        '⏳ 依存待機 (',
        'formatIntegrationBadgeInfo(card)',
        '🗄 WS回収済',
        '本流へ再統合',
        'WSアーカイブ',
        'プラン一括 Squash',
        'カード削除',
        'card-quick-delete',
        'openDoneClearDialog',
        'openBatchDeleteDialog',
        'delete-force-checkbox',
        'getSelectedDependsOnCardIds',
        'dependsOnCardIds',
      ]) {
        expect(kanbanJs, contains(token), reason: '05_pane_right_kanban.js missing $token');
      }

      // All 5 new board_event kinds handled in 08_ws_and_init.js
      for (final kind in const <String>[
        'card_integration_started',
        'card_integrated',
        'card_integration_failed',
        'card_workspace_archived',
        'plan_squashed',
      ]) {
        expect(wsInitJs, contains("'$kind'"), reason: '08_ws_and_init.js missing $kind');
      }
    });

    test('POST /api/board/delete forwards force and POST /api/board/batch_delete forwards cardIds/states/force', () async {
      final tempDir = createTempTestDir('fm_wp4_batch_del_');
      final recorded = <({String method, Map<String, dynamic> params})>[];
      final harness = await _MainlineMockHarness.start(
        cwd: tempDir.path,
        botHome: tempDir.path,
        customHandler: (method, params, _) async {
          if (method == '_fm_agent_os/board_delete') {
            recorded.add((method: method, params: Map<String, dynamic>.from(params)));
            return <String, dynamic>{
              'deletedCardId': params['cardId'],
              'cascadedArchivedCardIds': const <String>[],
              'clearedDependencyCardIds': const <String>['card_next'],
            };
          }
          if (method == '_fm_agent_os/board_batch_delete') {
            recorded.add((method: method, params: Map<String, dynamic>.from(params)));
            return <String, dynamic>{
              'deletedCardIds': const <String>['done_1', 'done_2'],
              'deletedCount': 2,
              'failedCards': const <Map<String, dynamic>>[],
              'failedCount': 0,
              'cascadedArchivedCardIds': const <String>[],
            };
          }
          return _unhandled;
        },
      );
      addTearDown(harness.close);

      final delRes = await loopbackHttpJsonRequest(
        harness.server.port,
        'POST',
        '/api/board/delete',
        headers: <String, String>{'X-CSRF-Token': harness.server.csrfToken},
        jsonBody: <String, dynamic>{
          'cardId': 'card_failed',
          'abandonChange': true,
          'force': true,
        },
      );
      expect(delRes.status, equals(200));
      expect(delRes.json!['deletedCardId'], equals('card_failed'));

      final batchRes = await loopbackHttpJsonRequest(
        harness.server.port,
        'POST',
        '/api/board/batch_delete',
        headers: <String, String>{'X-CSRF-Token': harness.server.csrfToken},
        jsonBody: <String, dynamic>{
          'states': const <String>['done'],
          'force': true,
        },
      );
      expect(batchRes.status, equals(200));
      expect(batchRes.json!['deletedCount'], equals(2));

      expect(recorded.length, equals(2));
      expect(recorded[0].method, equals('_fm_agent_os/board_delete'));
      expect(recorded[0].params['force'], isTrue);
      expect(recorded[1].method, equals('_fm_agent_os/board_batch_delete'));
      expect(recorded[1].params['states'], equals(const <String>['done']));
      expect(recorded[1].params['force'], isTrue);
    });
  });
}
