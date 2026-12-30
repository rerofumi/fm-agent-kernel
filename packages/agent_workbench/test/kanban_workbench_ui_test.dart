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

  group(
      'UI Asset Purity, 10-File Bundling & Zero External URL Checks [D-1418]..[D-1424], [A-01]',
      () {
    test(
        'all 10 real web/ assets and single generated kanban_ui_assets.dart contain ZERO https?://, xmlns=, innerHTML, or inline on*= handlers',
        () {
      final urlPattern = RegExp(r'https?://', caseSensitive: false);
      final uiFiles = kanbanDir
          .listSync()
          .whereType<File>()
          .where((f) =>
              p.basename(f.path).startsWith('kanban_ui_') &&
              f.path.endsWith('.dart'))
          .toList(growable: false);

      expect(
        uiFiles.map((f) => p.basename(f.path)).toList(),
        equals(<String>['kanban_ui_assets.dart']),
        reason:
            'Legacy kanban_ui_script.dart and kanban_ui_styles.dart must remain consolidated into kanban_ui_assets.dart.',
      );
      expect(
        File(p.join(kanbanDir.path, 'kanban_ui_script.dart')).existsSync(),
        isFalse,
      );
      expect(
        File(p.join(kanbanDir.path, 'kanban_ui_styles.dart')).existsSync(),
        isFalse,
      );

      expect(webDir.existsSync(), isTrue);
      final webFiles = webDir
          .listSync(recursive: true)
          .whereType<File>()
          .toList(growable: false);
      expect(
        webFiles.length,
        equals(10),
        reason:
            'Expected index.html, styles.css, and 8 js/*.js modules (total 10 files) ([D-1424]).',
      );

      for (final file in <File>[...uiFiles, ...webFiles]) {
        final content = file.readAsStringSync();
        final matches =
            urlPattern.allMatches(content).map((m) => m.group(0)).toList();
        expect(
          matches,
          isEmpty,
          reason:
              'Forbidden external URL pattern found in ${p.relative(file.path, from: pkgRoot)}: $matches',
        );
      }

      expect(
        urlPattern.allMatches(kanbanIndexHtml),
        isEmpty,
        reason:
            'Combined kanbanIndexHtml must contain zero http(s):// references.',
      );
      expect(
        kanbanIndexHtml,
        isNot(contains('xmlns=')),
        reason:
            'Inline SVG must omit xmlns attribute to satisfy E3-4 / A-01.',
      );
      expect(
        RegExp(r'\.(?:innerHTML|outerHTML)\b|\binsertAdjacentHTML\b|\bDOMParser\b')
            .allMatches(kanbanUiScript),
        isEmpty,
        reason:
            'Embedded UI JS must use createElement/textContent instead of innerHTML/outerHTML/insertAdjacentHTML/DOMParser.',
      );
      expect(
        RegExp(
          r'\bon(?:click|error|load|submit|change|input|keydown|keyup|mouseover)\s*=',
          caseSensitive: false,
        ).allMatches(kanbanIndexHtml),
        isEmpty,
        reason: 'HTML template must not use inline event handlers.',
      );
    });

    test(
        'embed_web_assets.dart has zero external package deps, expects 8 JS files, matches kanban_ui_assets.dart byte-for-byte, and normalizes CRLF to LF [D-1424]',
        () {
      final toolFile = File(p.join(pkgRoot, 'tool', 'embed_web_assets.dart'));
      expect(toolFile.existsSync(), isTrue);
      final toolSource = toolFile.readAsStringSync();
      expect(
        RegExp(r'''^\s*import\s+['"]package:''', multiLine: true)
            .allMatches(toolSource),
        isEmpty,
        reason:
            'tool/embed_web_assets.dart must depend only on dart:io and dart:convert.',
      );
      expect(
        embedder.expectedWebJsFiles,
        equals(const <String>[
          '01_state_and_api.js',
          '02_markdown_renderer.js',
          '03_pane_left_and_header.js',
          '04_pane_center_chat.js',
          '05_pane_right_kanban.js',
          '06_pane_right_boards_profiles.js',
          '07_pane_right_growth_logs.js',
          '08_ws_and_init.js',
        ]),
      );

      final bundle = embedder.buildEmbeddedWebAssets(webDir);
      expect(bundle.styles, equals(kanbanUiStyles));
      expect(bundle.script, equals(kanbanUiScript));
      expect(bundle.indexHtml, equals(kanbanIndexHtml));

      final generatedFile =
          File(p.join(kanbanDir.path, 'kanban_ui_assets.dart'));
      final diskBytes = generatedFile.readAsBytesSync();
      expect(
        diskBytes.contains(13),
        isFalse,
        reason:
            'Generated kanban_ui_assets.dart must use strictly LF line endings.',
      );
      final diskContent =
          embedder.normalizeLineEndingsToLf(utf8.decode(diskBytes));
      expect(
        diskContent,
        equals(bundle.dartSource),
        reason:
            'lib/src/kanban_ui_assets.dart is out of sync with packages/agent_workbench/web/. Run embed_web_assets.dart.',
      );

      // Verify CRLF and standalone CR inputs produce identical byte-for-byte output as LF inputs.
      final lfHtml =
          File(p.join(webDir.path, 'index.html')).readAsStringSync();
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
        htmlTemplate: embedder
            .normalizeLineEndingsToLf(lfHtml)
            .replaceAll('\n', '\r\n'),
        cssSource:
            embedder.normalizeLineEndingsToLf(lfCss).replaceAll('\n', '\r'),
        jsSourcesByFileName: crlfJs,
      );

      expect(fromCrlf.styles, equals(fromLf.styles));
      expect(fromCrlf.script, equals(fromLf.script));
      expect(fromCrlf.indexHtml, equals(fromLf.indexHtml));
      expect(fromCrlf.dartSource, equals(fromLf.dartSource));
    });

    test(
        'safe built-in Markdown renderer uses createElement/textContent, protocol-based sanitizeLinkHref without ://, and defines 5-char escapeHtml [D-1421]',
        () {
      final mdJs = embedder.normalizeLineEndingsToLf(
        File(p.join(webDir.path, 'js', '02_markdown_renderer.js'))
            .readAsStringSync(),
      );

      expect(mdJs, contains('function sanitizeLinkHref(rawHref)'));
      expect(mdJs, contains('function renderSafeMarkdown(containerEl, markdownSource)'));
      expect(mdJs, contains('new URL(trimmed)'));
      expect(mdJs, contains("proto === 'http:' || proto === 'https:' || proto === 'mailto:'"));
      expect(mdJs, isNot(contains('://')));
      expect(mdJs, contains("document.createElement('a')"));
      expect(mdJs, contains("setAttribute('rel', 'noopener noreferrer')"));
      expect(mdJs, contains("document.createElement('table')"));
      expect(mdJs, contains("document.createElement('blockquote')"));
      expect(mdJs, contains("document.createElement('pre')"));
      expect(mdJs, contains('.textContent ='));

      // escapeHtml helper must escape all 5 critical HTML characters
      expect(kanbanUiScript, contains('function escapeHtml(raw)'));
      expect(kanbanUiScript, contains('&amp;'));
      expect(kanbanUiScript, contains('&lt;'));
      expect(kanbanUiScript, contains('&gt;'));
      expect(kanbanUiScript, contains('&quot;'));
      expect(kanbanUiScript, contains('&#39;'));

      // Horizontal 6-column non-wrapping Kanban CSS (matrix grid-template-columns: repeat(3 abolished)
      expect(kanbanUiStyles, contains('flex-wrap: nowrap'));
      expect(kanbanUiStyles, isNot(contains('grid-template-columns: repeat(3')));
      expect(kanbanUiStyles, contains('.workbench'));
      expect(kanbanIndexHtml, contains(kanbanUiStyles));
      expect(kanbanIndexHtml, contains(kanbanUiScript));
    });

    test(
        'WebSocket event-scoped refresh, cache invalidation & window.__fmWorkbenchHelpers [D-1424]',
        () {
      final stateApiJs = embedder.normalizeLineEndingsToLf(
        File(p.join(webDir.path, 'js', '01_state_and_api.js'))
            .readAsStringSync(),
      );
      final boardsProfilesJs = embedder.normalizeLineEndingsToLf(
        File(p.join(webDir.path, 'js', '06_pane_right_boards_profiles.js'))
            .readAsStringSync(),
      );
      final growthLogsJs = embedder.normalizeLineEndingsToLf(
        File(p.join(webDir.path, 'js', '07_pane_right_growth_logs.js'))
            .readAsStringSync(),
      );
      final wsInitJs = embedder.normalizeLineEndingsToLf(
        File(p.join(webDir.path, 'js', '08_ws_and_init.js'))
            .readAsStringSync(),
      );

      // 1. Client cache state & debounced state-only refresh exist
      expect(stateApiJs, contains('let loadedPersonaInspectorId = null;'));
      expect(stateApiJs, contains('let personaInspectorStale = true;'));
      expect(stateApiJs, contains('let growthTimelineStale = true;'));
      expect(stateApiJs, contains('let growthStatusStale = true;'));
      expect(stateApiJs, contains('let sharedBoardsStale = true;'));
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

      // 6-column canonicalLaneForCard maps needs_input/blocked/conflict/failed/hasConflicts -> 'blocked'
      final laneFnBody = _extractJsBlock(
        stateApiJs,
        'function canonicalLaneForCard(card, pendingPerms)',
        'function compareCardsByPriority',
      );
      expect(laneFnBody, contains("rawState === 'needs_input'"));
      expect(laneFnBody, contains("rawState === 'blocked'"));
      expect(laneFnBody, contains("rawState === 'conflict'"));
      expect(laneFnBody, contains("rawState === 'failed'"));
      expect(laneFnBody, contains("return 'blocked';"));

      // 2. Partition handleWsMessage into its 9+ event branches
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
      expect(snapshotBranch, contains('refreshActiveChatHistory()'));
      expect(snapshotBranch, contains('personaInspectorStale = true;'));
      expect(snapshotBranch, contains('growthTimelineStale = true;'));
      expect(snapshotBranch, contains('growthStatusStale = true;'));
      expect(snapshotBranch, contains('sharedBoardsStale = true;'));

      final sessionUpdateBranch = _extractJsBlock(
        wsHandler,
        "if (msg.type === 'session_update')",
        "if (msg.type === 'chat_event')",
      );
      expect(sessionUpdateBranch, contains('appendSessionChatChunk(msg)'));
      expect(sessionUpdateBranch, isNot(contains('api(')));
      expect(sessionUpdateBranch, isNot(contains('refresh(')));
      expect(sessionUpdateBranch, isNot(contains('refreshStateOnly')));

      final chatEventBranch = _extractJsBlock(
        wsHandler,
        "if (msg.type === 'chat_event')",
        "if (msg.type === 'team_event')",
      );
      expect(chatEventBranch, contains('handleChatEvent(msg)'));
      expect(chatEventBranch, isNot(contains('api(')));
      expect(chatEventBranch, isNot(contains('refreshStateOnly')));

      final teamEventBranch = _extractJsBlock(
        wsHandler,
        "if (msg.type === 'team_event')",
        "if (msg.type === 'board_event')",
      );
      expect(teamEventBranch, contains('pushUnifiedLog('));
      expect(teamEventBranch, isNot(contains('api(')));
      expect(teamEventBranch, isNot(contains('refreshStateOnly')));

      final boardEventBranch = _extractJsBlock(
        wsHandler,
        "if (msg.type === 'board_event')",
        "if (msg.type === 'shared_board_event')",
      );
      expect(boardEventBranch, contains('isCompleteCardPayload(card)'));
      expect(boardEventBranch, contains('upsertCardInState(card)'));
      expect(boardEventBranch, contains('renderKanbanBoard()'));
      expect(boardEventBranch, contains('scheduleStateOnlyRefresh()'));
      expect(boardEventBranch, isNot(contains('refresh()')));
      expect(boardEventBranch, isNot(contains('inspectSelectedPersona')));
      expect(boardEventBranch, isNot(contains('refreshGrowthTimeline')));

      final sharedBoardEventBranch = _extractJsBlock(
        wsHandler,
        "if (msg.type === 'shared_board_event')",
        "if (msg.type === 'persona_event')",
      );
      expect(sharedBoardEventBranch, contains('handleSharedBoardEvent(msg)'));
      expect(sharedBoardEventBranch, isNot(contains('api(')));

      final personaEventBranch = _extractJsBlock(
        wsHandler,
        "if (msg.type === 'persona_event')",
        "if (msg.type === 'growth_event')",
      );
      expect(personaEventBranch, contains('personaInspectorStale = true;'));
      expect(personaEventBranch, contains('scheduleStateOnlyRefresh()'));

      final growthEventBranch = _extractJsBlock(
        wsHandler,
        "if (msg.type === 'growth_event')",
        "if (msg.type === 'workspace_event'",
      );
      expect(growthEventBranch, contains("kind === 'job_started'"));
      expect(growthEventBranch, contains('growthStatusStale = true;'));
      expect(growthEventBranch, contains('growthTimelineStale = true;'));
      expect(growthEventBranch, contains('refreshGrowthStatus({ force: true })'));
      expect(growthEventBranch, contains('refreshGrowthTimeline({ force: true })'));

      // 3. Cache hit short-circuits
      expect(
        boardsProfilesJs,
        contains(
          'if (!force && !personaInspectorStale && loadedPersonaInspectorId === selectedPersonaId && inspectedPersona !== null)',
        ),
      );
      expect(growthLogsJs, contains('if (!force && !growthTimelineStale)'));
      expect(growthLogsJs, contains('if (!force && !growthStatusStale)'));

      // 4. Test helper export ([D-1424])
      expect(wsInitJs, contains('window.__fmWorkbenchHelpers = {'));
      for (final helper in const <String>[
        'escapeHtml',
        'renderSafeMarkdown',
        'sanitizeLinkHref',
        'canonicalLaneForCard',
        'handleWsMessage',
        'selectPersona',
        'getCacheState',
      ]) {
        expect(wsInitJs, contains(helper));
      }
    });
  });

  group('Integrated 3-Pane Workbench HTML Delivery & XSS Payload Safety [REQ-01]..[REQ-10]',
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
      tempDir = Directory.systemTemp.createTempSync('fm_wp6_ui_');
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
                      <String, dynamic>{
                        'value': 'off',
                        'name': 'Off (Disable Thinking)',
                      },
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
                    'icon': 'preset:lead',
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

    test(
        'GET / delivers complete new 3-pane HTML, strict CSP, CSRF meta, all DOM anchors, and zero https?://',
        () async {
      final client = HttpClient();
      addTearDown(() => client.close(force: true));

      final req =
          await client.getUrl(Uri.parse('http://127.0.0.1:${server.port}/'));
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

      // A-01 / E3-4: Live delivered GET / HTML must have ZERO https?:// matches!
      expect(
        RegExp(r'https?://', caseSensitive: false).allMatches(html),
        isEmpty,
      );

      // Topbar & Left Pane ([D-1418])
      for (final anchor in const <String>[
        'id="mode-badge"',
        'id="cwd-display-pill"',
        'id="btn-copy-cwd"',
        'id="change-pill"',
        'id="bothome-pill"',
        'id="btn-open-workspace-dialog"',
        'id="session-model"',
        'id="session-reasoning-effort"',
        'id="pane-tabs"',
        'id="permission-banner"',
        'id="pane-left-bots"',
        'id="bot-list"',
        'id="btn-connect-bothome"',
        '.is-selected',
        '.activity-speaking',
        '.activity-checking',
        '.activity-working',
        '.activity-reflecting',
      ]) {
        expect(html, contains(anchor), reason: 'Header/Left missing $anchor');
      }

      // Center Pane: Single / Group Chat ([D-1419], [D-2604])
      for (final anchor in const <String>[
        'id="pane-center-chat"',
        'data-chat-mode="single"',
        'id="tab-chat-single"',
        'id="tab-chat-group"',
        'id="single-chat-header"',
        'id="group-controls-bar"',
        'id="group-max-turns"',
        'id="group-turn-counter"',
        'id="btn-group-stop"',
        'id="bootstrap-banner"',
        'id="chat-stream"',
        'id="chat-form"',
        'id="chat-input"',
        'id="chat-send-btn"',
        'id="chat-cancel-btn"',
        'id="btn-chat-decompose"',
      ]) {
        expect(html, contains(anchor), reason: 'Center Pane missing $anchor');
      }
      expect(
        html,
        isNot(contains('id="group-participants-bar"')),
        reason: 'Group participants bar must be removed ([D-2604])',
      );

      // Right Pane: 4 Practical Tabs + 6-Column Horizontal Kanban + Unified Settings Dialog ([D-3304]..[D-3307])
      for (final anchor in const <String>[
        'id="pane-right-workspace"',
        'id="rtab-kanban"',
        'id="rtab-shared-board"',
        'id="rtab-growth"',
        'id="rtab-logs"',
        'id="kanban-lanes"',
        'data-lane="backlog"',
        'data-lane="ready"',
        'data-lane="in_progress"',
        'data-lane="blocked"',
        'data-lane="review"',
        'data-lane="done"',
        'id="board-workspace-filter"',
        'id="board-exception-filter"',
        'id="shared-board-selector"',
        'id="btn-shared-board-new"',
        'id="shared-board-title"',
        'id="shared-board-meta"',
        'id="rtab-panel-growth"',
        'id="btn-reflect-now"',
        'id="persona-skills-list"',
        'id="growth-timeline-list"',
        'id="rtab-panel-logs"',
        'id="settings-dialog"',
        'id="snav-workspace"',
        'id="snav-runtime"',
        'id="snav-profiles"',
        'id="snav-system"',
        'id="spanel-workspace"',
        'id="spanel-runtime"',
        'id="spanel-profiles"',
        'id="spanel-system"',
        'id="pf-target-selector"',
        'id="btn-persona-reload"',
        'id="card-editor-dialog"',
        'id="decompose-preview-dialog"',
        'id="diff-viewer-dialog"',
        'id="edit-dialog"',
        '承認して完了',
        '共有スキルへ昇格',
        '変更を取り消す',
        'implementedByPersonaIds',
        'reworkCount',
        'consumedUncachedPromptTokens',
      ]) {
        expect(html, contains(anchor), reason: 'Right Pane/Dialog missing $anchor');
      }
      for (final legacyId in const <String>[
        'id="rtab-profiles"',
        'id="rtab-panel-profiles"',
        'id="workspace-switch-dialog"',
        'id="runtime-limits-dialog"',
      ]) {
        expect(
          html,
          isNot(contains(legacyId)),
          reason: 'Legacy settings tab/dialog must be consolidated into #settings-dialog: $legacyId',
        );
      }

      // Dynamic XSS payloads from daemon data must NEVER be injected into GET / HTML
      expect(html, isNot(contains(xssScript)));
      expect(html, isNot(contains(xssImg)));
      expect(html, isNot(contains(xssSvg)));

      // Reasoning effort UI bindings ([D-1012])
      expect(kanbanUiScript, contains("api('/api/reasoning_effort', 'POST'"));
      expect(kanbanUiScript, contains("s.currentReasoningEffort || 'default'"));
      expect(kanbanUiScript, contains("'effort: ' + card.assignedReasoningEffort"));
      expect(
        RegExp(r'reasoningEffort:\s*card\.assignedReasoningEffort\s*\|\|\s*undefined')
            .allMatches(kanbanUiScript)
            .length,
        greaterThanOrEqualTo(2),
      );
    });

    test(
        'API JSON responses carry malicious strings as safe application/json with nosniff',
        () async {
      final client = HttpClient();
      addTearDown(() => client.close(force: true));

      Future<HttpClientResponse> call(String method, String path,
          {Object? body}) async {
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
      expect(
        stateResp.headers.contentType?.mimeType,
        equals('application/json'),
      );
      final stateJson =
          jsonDecode(await utf8.decoder.bind(stateResp).join())
              as Map<String, dynamic>;
      expect(stateJson['needsBootstrap'], isTrue);
      final card = (stateJson['cards'] as List).first as Map<String, dynamic>;
      expect(card['title'], equals('Card $xssScript'));
      expect(card['assignedReasoningEffort'], equals('high'));

      final inspectResp =
          await call('GET', '/api/personas/inspect?personaId=default');
      expect(inspectResp.statusCode, equals(200));
      final inspectJson =
          jsonDecode(await utf8.decoder.bind(inspectResp).join())
              as Map<String, dynamic>;
      expect(
        ((inspectJson['files'] as Map)['SOUL.md'] as Map)['content'],
        contains(xssScript),
      );

      final diffResp = await call('POST', '/api/diff',
          body: <String, dynamic>{'taskId': 'card_xss'});
      expect(diffResp.statusCode, equals(200));
      final diffJson =
          jsonDecode(await utf8.decoder.bind(diffResp).join())
              as Map<String, dynamic>;
      expect(diffJson['diff'], contains(xssScript));
    });
  });

  group(
      'Kanban Web UI Image Attachments E1 [WP-3] [REQ-05][REQ-06] [D-018..D-023]',
      () {
    late Directory tempDir;
    late StreamController<List<int>> c2d;
    late StreamController<List<int>> d2c;
    late WireJsonRpcPeer daemonPeer;
    late WireJsonRpcPeer clientPeer;
    late KanbanAcpBridge bridge;
    late KanbanServer server;
    late List<Map<String, dynamic>> recordedPrompts;

    String readWebFile(String relative) {
      return embedder.normalizeLineEndingsToLf(
        File(p.join(webDir.path, relative)).readAsStringSync(),
      );
    }

    Future<({int status, String body, Map<String, dynamic>? json})> call(
      String method,
      String path, {
      Object? body,
    }) async {
      final client = HttpClient();
      try {
        final req = await client.openUrl(
          method,
          Uri.parse('http://127.0.0.1:${server.port}$path'),
        );
        req.headers.set('X-CSRF-Token', server.csrfToken);
        if (body != null) {
          req.headers.contentType = ContentType.json;
          req.write(jsonEncode(body));
        }
        final res = await req.close();
        final text = await utf8.decoder.bind(res).join();
        Map<String, dynamic>? decoded;
        try {
          final raw = jsonDecode(text);
          if (raw is Map) {
            decoded = Map<String, dynamic>.from(raw);
          }
        } catch (_) {}
        return (status: res.statusCode, body: text, json: decoded);
      } finally {
        client.close(force: true);
      }
    }

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('fm_wp3_ui_');
      c2d = StreamController<List<int>>();
      d2c = StreamController<List<int>>();
      recordedPrompts = <Map<String, dynamic>>[];

      daemonPeer = WireJsonRpcPeer(
        input: c2d.stream,
        output: d2c.sink,
        onRequest: (method, params) async {
          switch (method) {
            case 'initialize':
              return <String, dynamic>{'protocolVersion': 1};
            case 'session/new':
              return <String, dynamic>{
                'sessionId': 'sess_img_ui',
                'configOptions': const <Map<String, dynamic>>[],
                '_meta': const <String, dynamic>{'fm_agent_os/runPhase': 'task'},
              };
            case '_fm_agent_os/persona_list':
              return <String, dynamic>{
                'botMode': false,
                'needsBootstrap': false,
                'personas': const <Map<String, dynamic>>[
                  <String, dynamic>{
                    'personaId': 'default',
                    'displayName': 'Default',
                  },
                ],
              };
            case '_fm_agent_os/board_list':
              return <String, dynamic>{
                'mode': 'mode_a',
                'cards': const <Map<String, dynamic>>[],
                'isIdle': true,
                'activeCardRuns': 0,
              };
            case '_fm_agent_os/processes':
              return <String, dynamic>{
                'lead': <String, dynamic>{'jjChangeId': 'chg_img'},
                'processes': const <Map<String, dynamic>>[],
              };
            case '_fm_agent_os/growth_timeline':
              return <String, dynamic>{
                'commits': const <Map<String, dynamic>>[],
                'conflictPendingJobs': const <Map<String, dynamic>>[],
                'sharedSkillProposals': const <Map<String, dynamic>>[],
              };
            case '_fm_agent_os/chat_history':
              return <String, dynamic>{
                'mode': params['mode'] ?? 'single',
                'entries': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'entryId': 'entry_img_1',
                    'streamContextId': 'chat:direct:mode_a',
                    'kind': 'user_message',
                    'text': 'hello',
                    'timestampUtc': '2026-12-15T00:00:00Z',
                    'metadata': <String, dynamic>{
                      'images': <Map<String, dynamic>>[
                        <String, dynamic>{
                          'mimeType': 'image/png',
                          'width': 800,
                          'height': 600,
                          'byteLength': 1234,
                        },
                      ],
                    },
                  },
                ],
              };
            case 'session/prompt':
              recordedPrompts.add(Map<String, dynamic>.from(params));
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
        daemonPid: 77778,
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

    test('7.1 #1: index.html defines the attachment bar DOM anchors', () {
      final html = readWebFile('index.html');
      for (final anchor in const <String>[
        'id="chat-attachment-bar"',
        'id="chat-attach-input"',
        'id="btn-chat-attach"',
        'id="chat-attachment-hint"',
        'id="chat-attachment-preview"',
        'id="chat-attachment-note"',
        'type="file"',
        'accept="image/png,image/jpeg,image/webp"',
        'multiple',
      ]) {
        expect(html, contains(anchor), reason: anchor);
      }
    });

    test('7.1 #2: kanbanIndexHtml keeps purity with the attachment bar', () {
      expect(
        RegExp(r'https?://', caseSensitive: false)
            .allMatches(kanbanIndexHtml),
        isEmpty,
      );
      expect(kanbanIndexHtml, isNot(contains('xmlns=')));
      expect(
        RegExp(
          r'\bon(?:click|error|load|submit|change|input|keydown|keyup|mouseover)\s*=',
          caseSensitive: false,
        ).allMatches(kanbanIndexHtml),
        isEmpty,
      );
      expect(kanbanIndexHtml, contains('id="chat-attachment-bar"'));
    });

    test('7.1 #3: 01_state_and_api.js defines attachment constants and MIME resolver',
        () {
      final js = readWebFile('js/01_state_and_api.js');
      for (final token in const <String>[
        'CHAT_ATTACHMENT_MAX_COUNT = 4',
        'CHAT_ATTACHMENT_MAX_BYTES = 5242880',
        'CHAT_ATTACHMENT_MAX_TOTAL_BYTES = 12582912',
        'function resolveChatAttachmentMimeType(file)',
      ]) {
        expect(js, contains(token), reason: token);
      }
    });

    test('7.1 #4: 04_pane_center_chat.js has attachment functions and history chips',
        () {
      final js = readWebFile('js/04_pane_center_chat.js');
      for (final token in const <String>[
        'function addChatAttachmentFiles(',
        'function renderChatAttachmentPreview(',
        'function clearChatAttachments(',
        'FileReader',
        'readAsDataURL',
        "dataUrl.indexOf(',')",
        'chat-attachment-chip',
        'metadata.images',
      ]) {
        expect(js, contains(token), reason: token);
      }
    });

    test('7.1 #5: kanbanUiScript keeps forbidden patterns out and no blob URLs',
        () {
      expect(
        RegExp(r'\.(?:innerHTML|outerHTML)\b|\binsertAdjacentHTML\b|\bDOMParser\b')
            .allMatches(kanbanUiScript),
        isEmpty,
      );
      expect(kanbanUiScript, isNot(contains('URL.createObjectURL')));
    });

    test('7.1 #6: 08_ws_and_init.js wires attach button, input, and D&D', () {
      final js = readWebFile('js/08_ws_and_init.js');
      for (final token in const <String>[
        'chat-attach-input',
        'btn-chat-attach',
        "'dragover'",
        "'drop'",
        'addChatAttachmentFiles(',
      ]) {
        expect(js, contains(token), reason: token);
      }
    });

    test('7.1 #7: kanbanUiStyles has attachment styles without breaking checks',
        () {
      for (final token in const <String>[
        'chat-attachment-bar',
        'chat-attachment-preview',
        'chat-attachment-thumb',
        'chat-attachment-chip',
      ]) {
        expect(kanbanUiStyles, contains(token), reason: token);
      }
      expect(
        kanbanUiStyles,
        isNot(contains('grid-template-columns: repeat(3')),
      );
      expect(kanbanUiStyles, contains('flex-wrap: nowrap'));
    });

    test('7.1 #8: embed_web_assets expectedWebJsFiles stays 8 files', () {
      expect(embedder.expectedWebJsFiles.length, equals(8));
      expect(
        embedder.expectedWebJsFiles,
        equals(const <String>[
          '01_state_and_api.js',
          '02_markdown_renderer.js',
          '03_pane_left_and_header.js',
          '04_pane_center_chat.js',
          '05_pane_right_kanban.js',
          '06_pane_right_boards_profiles.js',
          '07_pane_right_growth_logs.js',
          '08_ws_and_init.js',
        ]),
      );
    });

    test('7.1 #9: kanban_ui_assets.dart bundle matches web sources', () {
      final bundle = embedder.buildEmbeddedWebAssets(webDir);
      expect(bundle.styles, equals(kanbanUiStyles));
      expect(bundle.script, equals(kanbanUiScript));
      expect(bundle.indexHtml, equals(kanbanIndexHtml));
    });

    test('7.2 #1: GET / delivers the attachment UI anchors', () async {
      final res = await call('GET', '/');
      expect(res.status, equals(200), reason: res.body);
      for (final anchor in const <String>[
        'id="chat-attachment-bar"',
        'id="chat-attach-input"',
        'id="btn-chat-attach"',
        'id="chat-attachment-preview"',
        'id="chat-attachment-note"',
      ]) {
        expect(res.body, contains(anchor), reason: anchor);
      }
    });

    test('7.2 #2: GET /api/chat/history?mode=single keeps metadata.images meta',
        () async {
      final res = await call('GET', '/api/chat/history?mode=single');
      expect(res.status, equals(200), reason: res.body);
      expect(res.body, isNot(contains('base64')));
      final entries = res.json!['entries'] as List<dynamic>;
      final entry = Map<String, dynamic>.from(entries.first as Map);
      final metadata = Map<String, dynamic>.from(entry['metadata'] as Map);
      final images = metadata['images'] as List<dynamic>;
      final image = Map<String, dynamic>.from(images.first as Map);
      expect(image['mimeType'], equals('image/png'));
      expect(image['width'], equals(800));
      expect(image['height'], equals(600));
      expect(image['byteLength'], equals(1234));
    });

    test('7.2 #3: POST /api/chat/send accepts the UI images payload',
        () async {
      final b64 = base64Encode(<int>[0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4]);
      final res = await call(
        'POST',
        '/api/chat/send',
        body: <String, dynamic>{
          'message': '',
          'images': <Map<String, dynamic>>[
            <String, dynamic>{'mimeType': 'image/png', 'data': b64},
          ],
          'targetPersonaId': 'mode_a',
          'contextId': 'chat:direct:mode_a',
        },
      );
      expect(res.status, equals(200), reason: res.body);
      expect(recordedPrompts.length, equals(1));
      final prompt = recordedPrompts.single['prompt'] as List<dynamic>;
      expect(prompt.length, equals(1));
      final block = Map<String, dynamic>.from(prompt.single as Map);
      expect(block['type'], equals('image'));
      expect(block['mimeType'], equals('image/png'));
      expect(block['data'], equals(b64));
    });

    test('8.1: index.html, kanbanIndexHtml, and GET / expose #group-protocol with all 3 options [D-2712]', () async {
      final html = readWebFile('index.html');
      final anchors = const <String>[
        'id="group-protocol"',
        '<option value="brainstorm" selected>Brainstorm (自由議論)</option>',
        '<option value="delphi">Delphi (独立評価→統合)</option>',
        '<option value="debate">Debate (賛否議論→裁定)</option>',
      ];
      for (final anchor in anchors) {
        expect(html, contains(anchor), reason: 'index.html missing $anchor');
        expect(
          kanbanIndexHtml,
          contains(anchor),
          reason: 'kanbanIndexHtml missing $anchor',
        );
      }

      final js = readWebFile('js/04_pane_center_chat.js');
      expect(js, contains("ctx.startsWith('conference:')"));
      expect(js, contains("document.getElementById('group-protocol')"));
      expect(kanbanUiScript, contains("ctx.startsWith('conference:')"));
      expect(kanbanUiScript, contains("document.getElementById('group-protocol')"));

      final res = await call('GET', '/');
      expect(res.status, equals(200), reason: res.body);
      for (final anchor in anchors) {
        expect(res.body, contains(anchor), reason: 'GET / missing $anchor');
      }
    });
  });
}
