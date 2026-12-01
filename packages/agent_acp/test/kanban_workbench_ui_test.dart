import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_acp/src/kanban/kanban_acp_bridge.dart';
import 'package:agent_acp/src/kanban/kanban_server.dart';
import 'package:agent_acp/src/kanban/kanban_ui_assets.dart';
import 'package:agent_acp/src/kanban/kanban_ui_script.dart';
import 'package:agent_acp/src/kanban/kanban_ui_styles.dart';
import 'package:agent_acp/src/wire/wire_json_rpc_peer.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

String _resolvePackageRoot() {
  var dir = Directory.current;
  for (var i = 0; i < 6; i++) {
    final candidate = p.join(dir.path, 'packages', 'agent_acp', 'pubspec.yaml');
    if (File(candidate).existsSync()) {
      return p.normalize(p.join(dir.path, 'packages', 'agent_acp'));
    }
    if (File(p.join(dir.path, 'pubspec.yaml')).existsSync() &&
        p.basename(dir.path) == 'agent_acp') {
      return p.normalize(dir.path);
    }
    dir = dir.parent;
  }
  throw StateError('Could not locate packages/agent_acp from ${Directory.current.path}');
}

void main() {
  final pkgRoot = _resolvePackageRoot();
  final kanbanDir = Directory(p.join(pkgRoot, 'lib', 'src', 'kanban'));

  group('UI Asset Purity & Zero External URL Checks [D-918], [D-919], [TA-P4-06]',
      () {
    test('all kanban UI dart files and combined kanbanIndexHtml contain ZERO https?:// matches',
        () {
      final urlPattern = RegExp(r'https?://', caseSensitive: false);
      final uiFiles = kanbanDir
          .listSync()
          .whereType<File>()
          .where((f) => p.basename(f.path).startsWith('kanban_ui_') && f.path.endsWith('.dart'))
          .toList(growable: false);

      expect(uiFiles.length, greaterThanOrEqualTo(3));

      for (final file in uiFiles) {
        final content = file.readAsStringSync();
        final matches = urlPattern.allMatches(content).map((m) => m.group(0)).toList();
        expect(
          matches,
          isEmpty,
          reason: 'Forbidden external URL pattern found in ${p.basename(file.path)}: $matches',
        );
      }

      expect(
        urlPattern.allMatches(kanbanIndexHtml),
        isEmpty,
        reason: 'Combined kanbanIndexHtml must contain zero http(s):// references.',
      );
      expect(
        kanbanIndexHtml,
        isNot(contains('xmlns=')),
        reason: 'Inline SVG must omit xmlns attribute to satisfy E3-4 / TA-P4-06.',
      );
    });

    test('UI script uses safe textContent rendering, defines 5-char escapeHtml, and avoids innerHTML/inline handlers',
        () {
      // Zero innerHTML assignments anywhere in embedded JS
      expect(
        RegExp(r'\.innerHTML\b').allMatches(kanbanUiScript),
        isEmpty,
        reason: 'Embedded UI JS must use textContent / DOM nodes instead of innerHTML.',
      );

      // Zero inline event handler attributes in HTML template
      expect(
        RegExp(r'\bon(?:click|error|load|submit|change)\s*=', caseSensitive: false)
            .allMatches(kanbanIndexHtml),
        isEmpty,
        reason: 'HTML template must not use inline event handlers.',
      );

      // escapeHtml helper must escape all 5 critical HTML characters
      expect(kanbanUiScript, contains('function escapeHtml(raw)'));
      expect(kanbanUiScript, contains('&amp;'));
      expect(kanbanUiScript, contains('&lt;'));
      expect(kanbanUiScript, contains('&gt;'));
      expect(kanbanUiScript, contains('&quot;'));
      expect(kanbanUiScript, contains('&#39;'));

      // CSS styles are non-empty and properly embedded
      expect(kanbanUiStyles, contains('.workbench'));
      expect(kanbanIndexHtml, contains(kanbanUiStyles));
      expect(kanbanIndexHtml, contains(kanbanUiScript));
    });
  });

  group('3-Pane Workbench HTML Delivery & XSS Payload Safety [REQ-07], [D-918]',
      () {
    late Directory tempDir;
    late StreamController<List<int>> c2d;
    late StreamController<List<int>> d2c;
    late WireJsonRpcPeer daemonPeer;
    late WireJsonRpcPeer clientPeer;
    late KanbanAcpBridge bridge;
    late KanbanServer server;

    const xssScript = '<script>window.__xss=1</script>';
    const xssImg = '<img src=x onerror=alert(1)>';
    const xssSvg = '<svg onload=alert(1)>';

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('fm_wp5_ui_');
      c2d = StreamController<List<int>>();
      d2c = StreamController<List<int>>();

      daemonPeer = WireJsonRpcPeer(
        input: c2d.stream,
        output: d2c.sink,
        onRequest: (method, params) async {
          switch (method) {
            case 'initialize':
              return <String, dynamic>{'protocolVersion': 1};
            case 'session/new':
              return <String, dynamic>{
                'sessionId': 'sess_ui_1',
                'configOptions': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'id': 'reasoning_effort',
                    'category': 'thought_level',
                    'currentValue': 'default',
                    'options': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'value': 'default',
                        'name': 'Default (Persona: high)',
                      },
                      <String, dynamic>{'value': 'off', 'name': 'Off (Disable Thinking)'},
                      <String, dynamic>{'value': 'high', 'name': 'High'},
                    ],
                  },
                ],
                '_meta': <String, dynamic>{'fm_agent_os/runPhase': 'bootstrap'},
              };
            case '_fm_agent_os/processes':
              return <String, dynamic>{
                'lead': <String, dynamic>{'jjChangeId': 'chg_ui'},
                'processes': const <Map<String, dynamic>>[],
              };
            case '_fm_agent_os/persona_list':
              return <String, dynamic>{
                'botMode': true,
                'needsBootstrap': true,
                'personas': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'personaId': 'default',
                    'displayName': 'Partner $xssImg',
                    'personalSkillCount': 1,
                  },
                ],
              };
            case '_fm_agent_os/persona_inspect':
              return <String, dynamic>{
                'personaId': 'default',
                'effectiveModel': 'local-ollama/gemma4:12b',
                'files': <String, dynamic>{
                  'SOUL.md': <String, dynamic>{
                    'exists': true,
                    'charCount': 64,
                    'content': 'SOUL $xssScript $xssImg',
                  },
                },
                'personalSkills': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'name': 'xss_skill',
                    'maturity': 'verified',
                    'description': 'Desc $xssSvg',
                    'bodyMarkdown': '# Skill\n$xssScript',
                    'stats': <String, dynamic>{
                      'activated_count': 4,
                      'success_count': 4,
                      'rework_count': 0,
                    },
                  },
                ],
                'sharedSkills': const <Map<String, dynamic>>[],
                'proposals': const <Map<String, dynamic>>[],
              };
            case '_fm_agent_os/board_list':
              return <String, dynamic>{
                'mode': 'mode_b',
                'cards': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'cardId': 'card_xss',
                    'title': 'Card $xssScript',
                    'description': 'Desc $xssImg',
                    'acceptanceCriteria': 'AC $xssSvg',
                    'assignedReasoningEffort': 'high',
                    'state': 'needs_input',
                    'implementedByPersonaIds': <String>['implementer'],
                    'reworkCount': 2,
                    'maxReworks': 3,
                    'budget': <String, dynamic>{
                      'maxTotalTokens': 10000,
                      'maxUncachedPromptTokens': 4000,
                      'consumedTotalTokens': 2500,
                      'consumedUncachedPromptTokens': 900,
                    },
                    'pendingInput': <String, dynamic>{
                      'question': 'Choose safely $xssScript',
                      'options': <String>['Opt A $xssImg', 'Opt B $xssSvg'],
                      'contextSummary': 'Summary $xssScript',
                    },
                  },
                ],
                'isIdle': true,
                'activeCardRuns': 0,
              };
            case '_fm_agent_os/jj_diff':
              return <String, dynamic>{
                'diff': '+const evil = "$xssScript $xssImg";',
                'conflictedFiles': const <String>[],
              };
            case '_fm_agent_os/growth_timeline':
              return <String, dynamic>{
                'commits': const <Map<String, dynamic>>[],
                'conflictPendingJobs': const <Map<String, dynamic>>[],
                'sharedSkillProposals': const <Map<String, dynamic>>[],
              };
            case 'session/prompt':
              daemonPeer.sendNotification('session/update', <String, dynamic>{
                'sessionId': params['sessionId'],
                'update': <String, dynamic>{
                  'sessionUpdate': 'agent_message_chunk',
                  'content': <String, dynamic>{
                    'type': 'text',
                    'text': 'LLM reply $xssScript $xssImg',
                  },
                  '_meta': <String, dynamic>{
                    'fm_agent_os/actor': <String, dynamic>{
                      'personaId': 'default',
                      'contextId': 'chat:main',
                      'runPhase': 'bootstrap',
                    },
                  },
                },
              });
              return <String, dynamic>{'stopReason': 'end_turn'};
            default:
              throw WireJsonRpcException(
                WireJsonRpcErrorCodes.methodNotFound,
                'Method not found: $method',
              );
          }
        },
      );

      clientPeer = WireJsonRpcPeer(input: d2c.stream, output: c2d.sink);
      bridge = KanbanAcpBridge.fromPeer(
        peer: clientPeer,
        cwd: tempDir.path,
        botHome: tempDir.path,
        daemonPid: 77777,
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
      if (!c2d.isClosed) await c2d.close();
      if (!d2c.isClosed) await d2c.close();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('GET / delivers complete 3-pane HTML, strict CSP, CSRF meta, and zero https?://',
        () async {
      final client = HttpClient();
      addTearDown(() => client.close(force: true));

      final req = await client.getUrl(Uri.parse('http://127.0.0.1:${server.port}/'));
      final res = await req.close();
      final html = await utf8.decoder.bind(res).join();

      expect(res.statusCode, equals(200));
      expect(res.headers.value('x-frame-options'), equals('DENY'));
      expect(res.headers.value('x-content-type-options'), equals('nosniff'));
      expect(res.headers.value('cache-control'), equals('no-store'));
      expect(
        res.headers.value('content-security-policy'),
        contains("default-src 'self'"),
      );
      expect(
        res.headers.value('content-security-policy'),
        contains("connect-src 'self' ws://127.0.0.1:${server.port}"),
      );
      expect(
        html,
        contains('<meta name="csrf-token" content="${server.csrfToken}"'),
      );

      // TA-P4-06: Live delivered GET / HTML must have ZERO https?:// matches!
      expect(
        RegExp(r'https?://', caseSensitive: false).allMatches(html),
        isEmpty,
      );

      // Pane 1: Bot Chat & Team Room
      for (final anchor in const <String>[
        'id="pane-chat-team"',
        'id="bootstrap-banner"',
        'id="chat-stream"',
        'id="team-room-stream"',
        'id="chat-form"',
        'id="chat-target-persona"',
        'id="chat-input"',
        'id="chat-send-btn"',
        'id="chat-cancel-btn"',
      ]) {
        expect(html, contains(anchor), reason: 'Pane 1 missing $anchor');
      }

      // Pane 2: Kanban Task Board & Governance
      for (final anchor in const <String>[
        'id="session-reasoning-effort"',
        'id="nc-reasoning-effort"',
        'id="pane-kanban-board"',
        'id="kanban-lanes"',
        'data-lane="backlog"',
        'data-lane="ready"',
        'data-lane="in_progress"',
        'data-lane="needs_input"',
        'data-lane="review"',
        'data-lane="done"',
        'id="board-create-form"',
        'id="nc-budget-total"',
        'id="nc-budget-uncached"',
        'id="nc-budget-cost"',
        'id="card-detail-panel"',
        'id="needs-input-box"',
        'id="needs-input-answer"',
        'id="btn-answer-resume"',
        'Approve -> Done',
        'id="rework-comment-input"',
        'id="btn-request-rework"',
        'id="card-diff-viewer"',
        'id="permission-banner"',
        'implementedByPersonaIds',
        'reworkCount',
        'consumedUncachedPromptTokens',
      ]) {
        expect(html, contains(anchor), reason: 'Pane 2 missing $anchor');
      }

      // Pane 3: Persona & Growth Timeline
      for (final anchor in const <String>[
        'id="pane-persona-growth"',
        'id="persona-inspector"',
        'data-file="WORKSPACE.md"',
        'data-file="SOUL.md"',
        'data-file="AGENTS.md"',
        'data-file="MEMORY.md"',
        'id="btn-persona-reload"',
        'id="persona-skills-list"',
        'Promote to Shared',
        'id="growth-timeline-list"',
        'Revert Growth',
      ]) {
        expect(html, contains(anchor), reason: 'Pane 3 missing $anchor');
      }

      // Dynamic XSS payloads from daemon data must NEVER be injected into GET / HTML
      expect(html, isNot(contains(xssScript)));
      expect(html, isNot(contains(xssImg)));
      expect(html, isNot(contains(xssSvg)));

      // Reasoning effort UI bindings ([D-1012])
      expect(kanbanUiScript, contains("api('/api/reasoning_effort', 'POST'"));
      expect(kanbanUiScript, contains("s.currentReasoningEffort || 'default'"));
      expect(kanbanUiScript, contains("document.getElementById('nc-reasoning-effort')"));
      expect(kanbanUiScript, contains("'effort: ' + card.assignedReasoningEffort"));
      // Both [Start Card]/[Resume Card] and [Run] Mode A buttons propagate card.assignedReasoningEffort
      expect(
        RegExp(r'reasoningEffort:\s*card\.assignedReasoningEffort\s*\|\|\s*undefined')
            .allMatches(kanbanUiScript)
            .length,
        greaterThanOrEqualTo(2),
      );
    });

    test('API JSON responses carry malicious strings as safe application/json with nosniff',
        () async {
      final client = HttpClient();
      addTearDown(() => client.close(force: true));

      Future<HttpClientResponse> call(String method, String path, {Object? body}) async {
        final req = await client.openUrl(
          method,
          Uri.parse('http://127.0.0.1:${server.port}$path'),
        );
        req.headers.set('X-CSRF-Token', server.csrfToken);
        if (body != null) {
          req.headers.contentType = ContentType.json;
          req.write(jsonEncode(body));
        }
        return req.close();
      }

      final stateResp = await call('GET', '/api/state');
      expect(stateResp.statusCode, equals(200));
      expect(stateResp.headers.contentType?.mimeType, equals('application/json'));
      final stateJson =
          jsonDecode(await utf8.decoder.bind(stateResp).join()) as Map<String, dynamic>;
      expect(stateJson['needsBootstrap'], isTrue);
      final sessionJson = stateJson['session'] as Map<String, dynamic>;
      expect(sessionJson['currentReasoningEffort'], equals('default'));
      final availEfforts = (sessionJson['availableReasoningEfforts'] as List)
          .cast<Map<String, dynamic>>();
      expect(availEfforts.first['value'], equals('default'));
      expect(availEfforts.first['name'], equals('Default (Persona: high)'));
      final card = (stateJson['cards'] as List).first as Map<String, dynamic>;
      expect(card['title'], equals('Card $xssScript'));
      expect(card['assignedReasoningEffort'], equals('high'));
      expect((card['pendingInput'] as Map)['question'], equals('Choose safely $xssScript'));

      final inspectResp = await call('GET', '/api/personas/inspect?personaId=default');
      expect(inspectResp.statusCode, equals(200));
      expect(inspectResp.headers.contentType?.mimeType, equals('application/json'));
      final inspectJson =
          jsonDecode(await utf8.decoder.bind(inspectResp).join()) as Map<String, dynamic>;
      expect(
        ((inspectJson['files'] as Map)['SOUL.md'] as Map)['content'],
        contains(xssScript),
      );

      final diffResp = await call('POST', '/api/diff', body: <String, dynamic>{'taskId': 'card_xss'});
      expect(diffResp.statusCode, equals(200));
      expect(diffResp.headers.contentType?.mimeType, equals('application/json'));
      final diffJson =
          jsonDecode(await utf8.decoder.bind(diffResp).join()) as Map<String, dynamic>;
      expect(diffJson['diff'], contains(xssScript));
    });
  });
}
