import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_wire/agent_wire.dart';
import 'package:agent_workbench/agent_workbench.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../tool/embed_web_assets.dart' as embedder;
import 'support/workbench_test_support.dart';

String _extractJsBlock(String source, String startAnchor, String endAnchor) {
  final start = source.indexOf(startAnchor);
  if (start < 0) {
    throw StateError('Missing start anchor: $startAnchor');
  }
  final end = source.indexOf(endAnchor, start + startAnchor.length);
  if (end < 0) {
    throw StateError('Missing end anchor: $endAnchor');
  }
  return source.substring(start, end);
}

String _resolvePackageRoot() {
  var dir = Directory.current;
  for (var i = 0; i < 6; i++) {
    final candidate =
        p.join(dir.path, 'packages', 'agent_workbench', 'pubspec.yaml');
    if (File(candidate).existsSync()) {
      return p.normalize(p.join(dir.path, 'packages', 'agent_workbench'));
    }
    if (File(p.join(dir.path, 'pubspec.yaml')).existsSync() &&
        p.basename(dir.path) == 'agent_workbench') {
      return p.normalize(dir.path);
    }
    dir = dir.parent;
  }
  throw StateError(
    'Could not locate packages/agent_workbench from ${Directory.current.path}',
  );
}

void main() {
  final pkgRoot = _resolvePackageRoot();
  final kanbanDir = Directory(p.join(pkgRoot, 'lib', 'src'));
  final webDir = Directory(p.join(pkgRoot, 'web'));

  group('UI Asset Purity, Real Asset Bundling & Zero External URL Checks [D-918], [D-919], [D-1325], [TA-P4-06]',
      () {
    test('all real web/ assets and single generated kanban_ui_assets.dart contain ZERO https?:// matches',
        () {
      final urlPattern = RegExp(r'https?://', caseSensitive: false);
      final uiFiles = kanbanDir
          .listSync()
          .whereType<File>()
          .where((f) => p.basename(f.path).startsWith('kanban_ui_') && f.path.endsWith('.dart'))
          .toList(growable: false);

      expect(
        uiFiles.map((f) => p.basename(f.path)).toList(),
        equals(<String>['kanban_ui_assets.dart']),
        reason: 'Old kanban_ui_script.dart and kanban_ui_styles.dart must be consolidated into kanban_ui_assets.dart.',
      );
      expect(File(p.join(kanbanDir.path, 'kanban_ui_script.dart')).existsSync(), isFalse);
      expect(File(p.join(kanbanDir.path, 'kanban_ui_styles.dart')).existsSync(), isFalse);

      expect(webDir.existsSync(), isTrue);
      final webFiles = webDir.listSync(recursive: true).whereType<File>().toList(growable: false);
      expect(webFiles.length, equals(7));

      for (final file in <File>[...uiFiles, ...webFiles]) {
        final content = file.readAsStringSync();
        final matches = urlPattern.allMatches(content).map((m) => m.group(0)).toList();
        expect(
          matches,
          isEmpty,
          reason: 'Forbidden external URL pattern found in ${p.relative(file.path, from: pkgRoot)}: $matches',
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

    test('embed_web_assets.dart has zero external package deps, matches kanban_ui_assets.dart byte-for-byte, and normalizes CRLF to LF [D-1325]',
        () {
      final toolFile = File(p.join(pkgRoot, 'tool', 'embed_web_assets.dart'));
      expect(toolFile.existsSync(), isTrue);
      final toolSource = toolFile.readAsStringSync();
      expect(
        RegExp(r'''^\s*import\s+['"]package:''', multiLine: true).allMatches(toolSource),
        isEmpty,
        reason: 'tool/embed_web_assets.dart must depend only on dart:io and dart:convert.',
      );

      final bundle = embedder.buildEmbeddedWebAssets(webDir);
      expect(bundle.styles, equals(kanbanUiStyles));
      expect(bundle.script, equals(kanbanUiScript));
      expect(bundle.indexHtml, equals(kanbanIndexHtml));

      final generatedFile = File(p.join(kanbanDir.path, 'kanban_ui_assets.dart'));
      final diskBytes = generatedFile.readAsBytesSync();
      expect(
        diskBytes.contains(13),
        isFalse,
        reason: 'Generated kanban_ui_assets.dart must use strictly LF line endings.',
      );
      final diskContent = embedder.normalizeLineEndingsToLf(utf8.decode(diskBytes));
      expect(
        diskContent,
        equals(bundle.dartSource),
        reason: 'lib/src/kanban_ui_assets.dart is out of sync with packages/agent_workbench/web/. Run embed_web_assets.dart.',
      );

      // Verify CRLF and standalone CR inputs produce identical byte-for-byte output as LF inputs.
      final lfHtml = File(p.join(webDir.path, 'index.html')).readAsStringSync();
      final lfCss = File(p.join(webDir.path, 'styles.css')).readAsStringSync();
      final lfJs = <String, String>{};
      final crlfJs = <String, String>{};
      for (final name in embedder.expectedWebJsFiles) {
        final raw = embedder.normalizeLineEndingsToLf(
          File(p.join(webDir.path, 'js', name)).readAsStringSync(),
        );
        lfJs[name] = raw;
        crlfJs[name] = raw.replaceAll('\n', '\r\n');
      }

      final fromLf = embedder.buildEmbeddedWebAssetsFromSources(
        htmlTemplate: embedder.normalizeLineEndingsToLf(lfHtml),
        cssSource: embedder.normalizeLineEndingsToLf(lfCss),
        jsSourcesByFileName: lfJs,
      );
      final fromCrlf = embedder.buildEmbeddedWebAssetsFromSources(
        htmlTemplate: embedder.normalizeLineEndingsToLf(lfHtml).replaceAll('\n', '\r\n'),
        cssSource: embedder.normalizeLineEndingsToLf(lfCss).replaceAll('\n', '\r'),
        jsSourcesByFileName: crlfJs,
      );

      expect(fromCrlf.styles, equals(fromLf.styles));
      expect(fromCrlf.script, equals(fromLf.script));
      expect(fromCrlf.indexHtml, equals(fromLf.indexHtml));
      expect(fromCrlf.dartSource, equals(fromLf.dartSource));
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

    test('WebSocket event-scoped refresh & cache invalidation avoids redundant Pane 3 APIs [D-1326]',
        () {
      final stateApiJs = embedder.normalizeLineEndingsToLf(
        File(p.join(webDir.path, 'js', '01_state_and_api.js')).readAsStringSync(),
      );
      final personaJs = embedder.normalizeLineEndingsToLf(
        File(p.join(webDir.path, 'js', '04_pane_persona_growth.js')).readAsStringSync(),
      );
      final wsInitJs = embedder.normalizeLineEndingsToLf(
        File(p.join(webDir.path, 'js', '05_ws_and_init.js')).readAsStringSync(),
      );

      // 1. Client cache state & debounced state-only refresh exist
      expect(stateApiJs, contains('let loadedPersonaInspectorId = null;'));
      expect(stateApiJs, contains('let personaInspectorStale = true;'));
      expect(stateApiJs, contains('let growthTimelineStale = true;'));
      expect(stateApiJs, contains('async function refreshStateOnly()'));
      expect(stateApiJs, contains('function scheduleStateOnlyRefresh()'));

      final refreshStateOnlyBody = _extractJsBlock(
        stateApiJs,
        'async function refreshStateOnly()',
        'function scheduleStateOnlyRefresh()',
      );
      expect(refreshStateOnlyBody, contains("api('/api/state', 'GET')"));
      expect(refreshStateOnlyBody, isNot(contains('inspectSelectedPersona')));
      expect(refreshStateOnlyBody, isNot(contains('refreshGrowthTimeline')));

      // 2. Partition handleWsMessage into its 6 branches
      final wsHandler = _extractJsBlock(
        wsInitJs,
        'function handleWsMessage(msg)',
        'function connectWs()',
      );

      final snapshotBranch = _extractJsBlock(
        wsHandler,
        "if (msg.type === 'snapshot')",
        "if (msg.type === 'session_update')",
      );
      expect(snapshotBranch, contains('personaInspectorStale = true;'));
      expect(snapshotBranch, contains('growthTimelineStale = true;'));
      expect(snapshotBranch, contains('inspectSelectedPersona({ force: true })'));
      expect(snapshotBranch, contains('refreshGrowthTimeline({ force: true })'));

      final sessionUpdateBranch = _extractJsBlock(
        wsHandler,
        "if (msg.type === 'session_update')",
        "if (msg.type === 'team_event')",
      );
      expect(sessionUpdateBranch, contains('renderPane1Chat()'));
      expect(sessionUpdateBranch, isNot(contains('api(')));
      expect(sessionUpdateBranch, isNot(contains('refresh(')));
      expect(sessionUpdateBranch, isNot(contains('refreshStateOnly')));
      expect(sessionUpdateBranch, isNot(contains('inspectSelectedPersona')));
      expect(sessionUpdateBranch, isNot(contains('refreshGrowthTimeline')));

      final teamEventBranch = _extractJsBlock(
        wsHandler,
        "if (msg.type === 'team_event')",
        "if (msg.type === 'board_event')",
      );
      expect(teamEventBranch, contains('renderPane1Chat()'));
      expect(teamEventBranch, isNot(contains('api(')));
      expect(teamEventBranch, isNot(contains('refresh(')));
      expect(teamEventBranch, isNot(contains('refreshStateOnly')));
      expect(teamEventBranch, isNot(contains('inspectSelectedPersona')));
      expect(teamEventBranch, isNot(contains('refreshGrowthTimeline')));

      final boardEventBranch = _extractJsBlock(
        wsHandler,
        "if (msg.type === 'board_event')",
        "if (msg.type === 'growth_event')",
      );
      expect(boardEventBranch, contains('isCompleteCardPayload(card)'));
      expect(boardEventBranch, contains('upsertCardInState(card)'));
      expect(boardEventBranch, contains('renderPane2Board()'));
      expect(boardEventBranch, contains('scheduleStateOnlyRefresh()'));
      expect(boardEventBranch, isNot(contains('refresh()')));
      expect(boardEventBranch, isNot(contains('inspectSelectedPersona')));
      expect(boardEventBranch, isNot(contains('refreshGrowthTimeline')));

      final growthEventBranch = _extractJsBlock(
        wsHandler,
        "if (msg.type === 'growth_event')",
        '// permission_requested',
      );
      expect(growthEventBranch, contains('growthTimelineStale = true;'));
      expect(growthEventBranch, contains('refreshGrowthTimeline({ force: true })'));
      expect(growthEventBranch, contains("msg.kind === 'persona_bootstrapped'"));
      expect(growthEventBranch, contains("msg.personaId === 'shared'"));
      expect(growthEventBranch, contains('msg.personaId === selectedPersonaId'));
      expect(growthEventBranch, contains('personaInspectorStale = true;'));
      expect(growthEventBranch, contains('inspectSelectedPersona({ force: true })'));
      expect(growthEventBranch, contains('scheduleStateOnlyRefresh()'));

      final controlFallback = wsHandler.substring(
        wsHandler.indexOf('// permission_requested'),
      );
      expect(controlFallback, contains('scheduleStateOnlyRefresh()'));
      expect(controlFallback, isNot(contains('refresh()')));
      expect(controlFallback, isNot(contains('inspectSelectedPersona')));
      expect(controlFallback, isNot(contains('refreshGrowthTimeline')));

      // 3. Verify all 4 explicit cache invalidation triggers ([D-1326]):
      // (a) Persona pill switch
      expect(personaJs, contains('selectedPersonaId !== loadedPersonaInspectorId'));
      // (b) Reload Context button
      final reloadBlock = _extractJsBlock(
        wsInitJs,
        "document.getElementById('btn-persona-reload')",
        "document.getElementById('session-model')",
      );
      expect(reloadBlock, contains('personaInspectorStale = true;'));
      expect(reloadBlock, contains('inspectSelectedPersona({ force: true })'));
      // (c) Promote to Shared & Revert Growth
      final promoteBlock = _extractJsBlock(
        personaJs,
        'async function promoteSkill(',
        'async function revertGrowthItem(',
      );
      expect(promoteBlock, contains('personaInspectorStale = true;'));
      expect(promoteBlock, contains('growthTimelineStale = true;'));
      expect(promoteBlock, contains('inspectSelectedPersona({ force: true })'));
      expect(promoteBlock, contains('refreshGrowthTimeline({ force: true })'));

      final revertBlock = _extractJsBlock(
        personaJs,
        'async function revertGrowthItem(',
        'async function inspectSelectedPersona(',
      );
      expect(revertBlock, contains('personaInspectorStale = true;'));
      expect(revertBlock, contains('growthTimelineStale = true;'));
      expect(revertBlock, contains('inspectSelectedPersona({ force: true })'));
      expect(revertBlock, contains('refreshGrowthTimeline({ force: true })'));

      // (d) Cache hit short-circuit in inspectSelectedPersona & refreshGrowthTimeline
      expect(
        personaJs,
        contains(
          'if (!force && !personaInspectorStale && loadedPersonaInspectorId === selectedPersonaId && inspectedPersona !== null)',
        ),
      );
      expect(personaJs, contains('if (!force && !growthTimelineStale)'));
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
      await safeDeleteDir(tempDir);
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
