import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_wire/agent_wire.dart';
import 'package:agent_workbench/agent_workbench.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../tool/embed_web_assets.dart' as embedder;
import 'support/workbench_test_support.dart';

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

String _extractSlice(String source, String startAnchor, String endAnchor) {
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

void main() {
  final pkgRoot = _resolvePackageRoot();
  final webDir = Directory(p.join(pkgRoot, 'web'));

  String readWebFile(List<String> segments) {
    final file = File(p.joinAll(<String>[webDir.path, ...segments]));
    return embedder.normalizeLineEndingsToLf(file.readAsStringSync());
  }

  final decorativeEmojiRe = RegExp(
    r'[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{2300}-\u{23FF}\u{2B00}-\u{2BFF}\u{25A0}-\u{25FF}\u{FE0F}]',
    unicode: true,
  );

  group('REQ-01 Avatar Purification & Zero Decorative Emojis [D-3301]', () {
    test(
        'all 10 web/ files and kanban_ui_assets.dart have 0 preset:spark, 0 decorative emojis, and 7 monogram presets',
        () {
      final webFiles = webDir
          .listSync(recursive: true)
          .whereType<File>()
          .toList(growable: false);
      expect(webFiles.length, equals(10));

      for (final file in webFiles) {
        final rel = p.relative(file.path, from: pkgRoot);
        final content =
            embedder.normalizeLineEndingsToLf(file.readAsStringSync());
        expect(
          content,
          isNot(contains('preset:spark')),
          reason: '$rel must not reference preset:spark',
        );
        final emojiHits = decorativeEmojiRe
            .allMatches(content)
            .map((m) => m.group(0))
            .toList();
        expect(
          emojiHits,
          isEmpty,
          reason: '$rel contains forbidden decorative emojis: $emojiHits',
        );
      }

      expect(kanbanIndexHtml, isNot(contains('preset:spark')));
      expect(kanbanUiStyles, isNot(contains('preset:spark')));
      expect(kanbanUiScript, isNot(contains('preset:spark')));
      expect(decorativeEmojiRe.allMatches(kanbanIndexHtml), isEmpty);
      expect(decorativeEmojiRe.allMatches(kanbanIndexHtml), isEmpty);
      expect(kanbanIndexHtml, isNot(contains('xmlns=')));

      final stateJs = readWebFile(const <String>['js', '01_state_and_api.js']);
      final presetsBlock = _extractSlice(
        stateJs,
        'const ICON_PRESETS = [',
        '];',
      );
      for (final glyph in const <String>[
        "'LD'",
        "'AR'",
        "'CD'",
        "'RV'",
        "'TS'",
        "'SC'",
        "'DC'",
      ]) {
        expect(presetsBlock, contains(glyph));
      }
      expect(
        RegExp(r"value:\s*'preset:[a-z]+'").allMatches(presetsBlock).length,
        equals(7),
      );

      // Deterministic monogram fallback & legacy icon normalization ([RV-005])
      expect(stateJs, contains(r'/^[A-Za-z0-9]{1,4}$/.test(icon)'));
      expect(
        stateJs,
        isNot(contains("if (icon && icon.length <= 4 && !icon.includes(':'))")),
      );
      final profilesJs = readWebFile(
        const <String>['js', '06_pane_right_boards_profiles.js'],
      );
      expect(profilesJs, contains('profileEditorIcon = isValidIcon ? rawIcon :'));
    });
  });

  group('REQ-02 Single Data Formatters, Tabular Numbers & Right-Aligned Columns [D-3302]',
      () {
    test(
        '5 common formatters are defined and exported, tabular-nums & .col-num right alignment exist, and MiB/KiB are absent',
        () {
      final stateJs = readWebFile(const <String>['js', '01_state_and_api.js']);
      final growthJs =
          readWebFile(const <String>['js', '07_pane_right_growth_logs.js']);
      final wsInitJs = readWebFile(const <String>['js', '08_ws_and_init.js']);
      final css = readWebFile(const <String>['styles.css']);

      for (final fn in const <String>[
        'function formatDateTime(isoOrDate)',
        'function formatTime(isoOrDate)',
        'function formatNumber(value)',
        'function formatBytes(bytes)',
        'function formatRatio(current, max)',
      ]) {
        expect(stateJs, contains(fn), reason: 'Missing $fn');
      }

      final helpersBlock = _extractSlice(
        wsInitJs,
        'window.__fmWorkbenchHelpers = {',
        '};',
      );
      for (final exported in const <String>[
        'formatDateTime',
        'formatTime',
        'formatNumber',
        'formatBytes',
        'formatRatio',
        'openSettingsDialog',
      ]) {
        expect(
          helpersBlock,
          contains(exported),
          reason: '__fmWorkbenchHelpers missing $exported',
        );
      }

      expect(css, contains('font-variant-numeric: tabular-nums;'));
      expect(css, contains('.growth-table th.col-num'));
      expect(css, contains('.growth-table td.col-num'));
      expect(css, contains('text-align: right;'));
      expect(growthJs, contains("th.className = 'col-num'"));
      expect(growthJs, contains("td.className = 'col-num'"));

      for (final file in webDir.listSync(recursive: true).whereType<File>()) {
        final txt = file.readAsStringSync();
        expect(
          RegExp(r'\b(?:MiB|KiB)\b').allMatches(txt),
          isEmpty,
          reason:
              '${p.relative(file.path, from: pkgRoot)} must use MB/KB instead of MiB/KiB',
        );
      }
    });
  });

  group('REQ-03 Achromatic Zinc Palette, 4 Semantic Colors & Solid Red Restriction [D-3303]',
      () {
    test(
        'styles.css abolishes purple/teal/gradients, defines Zinc dark tokens, and restricts solid .danger to #btn-delete-confirm',
        () {
      final css = readWebFile(const <String>['styles.css']);
      final html = readWebFile(const <String>['index.html']);

      for (final bannedCss in const <String>[
        '--purple',
        '--teal',
        '--chat-room-tint',
        'linear-gradient',
      ]) {
        expect(
          css,
          isNot(contains(bannedCss)),
          reason: 'styles.css must not contain $bannedCss',
        );
      }

      for (final token in const <String>[
        '--bg: #09090b;',
        '--surface: #111114;',
        '--surface-2: #18181c;',
        '--surface-3: #222228;',
        '--border: #27272a;',
        '--accent: #2563eb;',
        '--ok: #16a34a;',
        '--warn: #d97706;',
        '--danger: #dc2626;',
      ]) {
        expect(css, contains(token), reason: 'Missing palette token $token');
      }

      // Solid .danger button in HTML is strictly #btn-delete-confirm inside #card-delete-dialog
      final solidDangerButtons = RegExp(
        r'<button[^>]*class="[^"]*\bdanger\b(?!-ghost)[^"]*"[^>]*>',
      ).allMatches(html).map((m) => m.group(0)!).toList();
      expect(solidDangerButtons.length, equals(1));
      expect(solidDangerButtons.single, contains('id="btn-delete-confirm"'));

      // Non-modal destructive buttons use .danger-ghost
      for (final id in const <String>[
        'id="btn-kanban-delete-selected"',
        'id="btn-lane-clear-done"',
        'id="btn-sb-delete"',
        'id="btn-profile-delete"',
        'id="btn-shutdown"',
      ]) {
        expect(
          RegExp('<button[^>]*$id[^>]*class="[^"]*danger-ghost').hasMatch(html),
          isTrue,
          reason: '$id must use danger-ghost class',
        );
      }

      // Dynamic JS modules never assign standalone solid .danger class
      for (final jsName in embedder.expectedWebJsFiles) {
        final js = readWebFile(<String>['js', jsName]);
        expect(
          RegExp(r'''className\s*=\s*['"][^'"]*\bdanger\b(?!-ghost)''')
              .allMatches(js),
          isEmpty,
          reason: '$jsName must use danger-ghost instead of solid danger',
        );
      }
    });
  });

  group('REQ-04 Single Primary Hierarchy, Unified Hover & Clean Japanese Labels [D-3304]',
      () {
    test(
        'topbar has 0 .primary buttons, each view/dialog has <= 1 .primary, all list/table rows define :hover, and AI words are absent',
        () {
      final html = readWebFile(const <String>['index.html']);
      final css = readWebFile(const <String>['styles.css']);

      final primaryButtonRe = RegExp(
        r'<button[^>]*class="[^"]*\bprimary\b[^"]*"[^>]*>',
      );

      final regions = <String, ({String slice, int maxPrimary})>{
        'topbar': (
          slice: _extractSlice(html, '<header class="topbar">', '</header>'),
          maxPrimary: 0,
        ),
        'pane-left-bots': (
          slice: _extractSlice(html, '<aside id="pane-left-bots"', '</aside>'),
          maxPrimary: 0,
        ),
        'pane-center-chat': (
          slice: _extractSlice(
            html,
            '<section id="pane-center-chat"',
            '<!-- Right Pane:',
          ),
          maxPrimary: 1,
        ),
        'rtab-panel-kanban': (
          slice: _extractSlice(
            html,
            '<div id="rtab-panel-kanban"',
            '<!-- Tab 2:',
          ),
          maxPrimary: 1,
        ),
        'rtab-panel-shared-board': (
          slice: _extractSlice(
            html,
            '<div id="rtab-panel-shared-board"',
            '<!-- Tab 3:',
          ),
          maxPrimary: 1,
        ),
        'rtab-panel-growth': (
          slice: _extractSlice(
            html,
            '<div id="rtab-panel-growth"',
            '<!-- Tab 4:',
          ),
          maxPrimary: 1,
        ),
        'rtab-panel-logs': (
          slice: _extractSlice(html, '<div id="rtab-panel-logs"', '</main>'),
          maxPrimary: 0,
        ),
        'spanel-workspace': (
          slice: _extractSlice(
            html,
            '<section id="spanel-workspace"',
            '<!-- Section 2:',
          ),
          maxPrimary: 1,
        ),
        'spanel-runtime': (
          slice: _extractSlice(
            html,
            '<section id="spanel-runtime"',
            '<!-- Section 3:',
          ),
          maxPrimary: 1,
        ),
        'spanel-profiles': (
          slice: _extractSlice(
            html,
            '<section id="spanel-profiles"',
            '<!-- Section 4:',
          ),
          maxPrimary: 1,
        ),
        'spanel-system': (
          slice: _extractSlice(
            html,
            '<section id="spanel-system"',
            '</dialog>',
          ),
          maxPrimary: 0,
        ),
        'card-editor-dialog': (
          slice: _extractSlice(
            html,
            '<dialog id="card-editor-dialog"',
            '<!-- Dialog 3:',
          ),
          maxPrimary: 1,
        ),
        'decompose-preview-dialog': (
          slice: _extractSlice(
            html,
            '<dialog id="decompose-preview-dialog"',
            '<!-- Dialog 4:',
          ),
          maxPrimary: 1,
        ),
        'diff-viewer-dialog': (
          slice: _extractSlice(
            html,
            '<dialog id="diff-viewer-dialog"',
            '<!-- Dialog 5:',
          ),
          maxPrimary: 0,
        ),
        'edit-dialog': (
          slice: _extractSlice(
            html,
            '<dialog id="edit-dialog"',
            '<!-- Dialog 6:',
          ),
          maxPrimary: 1,
        ),
        'plan-squash-dialog': (
          slice: _extractSlice(
            html,
            '<dialog id="plan-squash-dialog"',
            '<!-- Dialog 7:',
          ),
          maxPrimary: 1,
        ),
        'card-delete-dialog': (
          slice: _extractSlice(
            html,
            '<dialog id="card-delete-dialog"',
            '<script>',
          ),
          maxPrimary: 0,
        ),
      };

      for (final entry in regions.entries) {
        final count = primaryButtonRe.allMatches(entry.value.slice).length;
        expect(
          count,
          lessThanOrEqualTo(entry.value.maxPrimary),
          reason:
              'Region ${entry.key} has $count .primary buttons (max ${entry.value.maxPrimary})',
        );
      }

      // Dynamic JS modules never inject additional .primary buttons
      for (final jsName in const <String>[
        '03_pane_left_and_header.js',
        '04_pane_center_chat.js',
        '05_pane_right_kanban.js',
        '06_pane_right_boards_profiles.js',
        '07_pane_right_growth_logs.js',
        '08_ws_and_init.js',
      ]) {
        final js = readWebFile(<String>['js', jsName]);
        expect(
          RegExp(r'''className\s*=\s*['"][^'"]*\bprimary\b''').allMatches(js),
          isEmpty,
          reason: '$jsName must not dynamically create .primary buttons',
        );
      }

      for (final hoverSelector in const <String>[
        '.bot-list-item:hover',
        '.kanban-card:hover',
        '.msg-item:hover',
        '.dir-entry:hover',
        '.growth-table tbody tr:hover',
        '.md-table tbody tr:hover',
        '.discussion-entry:hover',
        '.dec-item-card:hover',
        '.dep-checkbox-item:hover',
        '.delete-target-list li:hover',
        '.settings-nav-btn:hover',
      ]) {
        expect(
          css,
          contains(hoverSelector),
          reason: 'styles.css missing hover rule $hoverSelector',
        );
      }

      for (final bannedLabel in const <String>[
        'Integrated 3-Pane Workbench',
        '5-Tab Dynamic Workspace',
        '内省パイプライン進行モニター',
        'ガバナンス記録',
        '統合イベントログ',
        '要件を分析してタスク分解',
        '保存して即時反映',
        'Approve -> Done',
        'Promote to Shared',
        'Revert Growth',
        'Reload Context',
        'Pause All',
        'Resume All',
      ]) {
        expect(
          kanbanIndexHtml,
          isNot(contains(bannedLabel)),
          reason: 'Legacy AI/mixed label still present: $bannedLabel',
        );
      }
    });
  });

  group('REQ-05 Full-Bleed 1px Split, Border Reduction & 44px/40px Alignment [D-3305]',
      () {
    test(
        'styles.css enforces full-bleed 0px gap/padding, borderless lanes/badges, 44px topbar, 40px headers/subbars, and 2-step dialog widths',
        () {
      final css = readWebFile(const <String>['styles.css']);

      final workbenchRule = _extractSlice(
        css,
        'main#workbench-layout.workbench {',
        '}',
      );
      expect(workbenchRule, contains('gap: 0;'));
      expect(workbenchRule, contains('padding: 0;'));

      final paneRule = _extractSlice(css, '.pane {', '}');
      expect(paneRule, contains('border: none;'));
      expect(paneRule, contains('border-radius: 0;'));
      expect(paneRule, contains('border-right: 1px solid var(--border);'));

      final topbarRule = _extractSlice(css, 'header.topbar {', '}');
      expect(topbarRule, contains('height: 44px;'));
      expect(topbarRule, contains('flex-wrap: nowrap;'));

      final paneHeaderRule = _extractSlice(css, '.pane-header {', '}');
      expect(paneHeaderRule, contains('height: 40px;'));
      expect(paneHeaderRule, contains('flex-wrap: nowrap;'));

      final singleSubbarRule = _extractSlice(
        css,
        '#single-chat-header.chat-subbar {',
        '}',
      );
      expect(singleSubbarRule, contains('height: 40px;'));
      expect(singleSubbarRule, contains('flex-wrap: nowrap;'));

      final kanbanToolbarRule = _extractSlice(css, '.kanban-toolbar {', '}');
      expect(kanbanToolbarRule, contains('height: 40px;'));
      expect(kanbanToolbarRule, contains('flex-wrap: nowrap;'));

      final laneRule = _extractSlice(css, '.lane {', '}');
      expect(laneRule, contains('border: none;'));

      final badgeRule = _extractSlice(css, '.badge {', '}');
      expect(badgeRule, contains('border: none;'));

      expect(css, contains('width: min(520px, 92vw);'));
      expect(css, contains('width: min(840px, 94vw);'));
      expect(css, contains('max-width: 960px;'));
    });
  });

  group('REQ-06 Zero-Layout-Shift Overlays, Popover Toast & Modal Deadlock Prevention [D-3306]',
      () {
    test(
        'toast popover, fixed floating permission drawer, pre-close planSquash, permanent 28px chat footer, and dismissible overlays are wired',
        () {
      final html = readWebFile(const <String>['index.html']);
      final css = readWebFile(const <String>['styles.css']);
      final stateJs = readWebFile(const <String>['js', '01_state_and_api.js']);
      final chatJs =
          readWebFile(const <String>['js', '04_pane_center_chat.js']);
      final kanbanJs =
          readWebFile(const <String>['js', '05_pane_right_kanban.js']);
      final wsInitJs = readWebFile(const <String>['js', '08_ws_and_init.js']);

      // 1. Popover manual toast
      expect(
        html,
        contains('id="toast-bar" class="toast-bar" popover="manual"'),
      );
      expect(css, contains('.toast-bar:popover-open'));
      expect(stateJs, contains('el.showPopover()'));
      expect(stateJs, contains('el.hidePopover()'));

      // 2. Fixed floating permission drawer + topbar badge + modal jump
      expect(html, contains('id="btn-topbar-permissions"'));
      expect(html, contains('id="topbar-perm-count"'));
      expect(html, contains('id="perm-floating-title"'));
      expect(html, contains('id="btn-perm-collapse"'));
      expect(html, contains('id="global-permissions"'));
      expect(html, contains('id="btn-settings-jump-perm"'));
      final permBannerRule = _extractSlice(css, '.perm-banner {', '}');
      expect(permBannerRule, contains('position: fixed;'));

      // RV-001: submitPlanSquashDialog closes modals BEFORE awaiting planSquashApi
      final squashFn = _extractSlice(
        kanbanJs,
        'async function submitPlanSquashDialog()',
        'function renderDecomposePreviewItems()',
      );
      final closePos = squashFn.indexOf('dlg.close()');
      final awaitPos = squashFn.indexOf('await planSquashApi(');
      expect(closePos, greaterThan(0));
      expect(awaitPos, greaterThan(closePos));

      // 3. Permanent 28px #chat-activity-bar (no initial .hidden)
      expect(
        html,
        contains('<div id="chat-activity-bar" class="chat-activity-bar"'),
      );
      expect(html, contains('id="chat-activity-status"'));
      expect(html, contains('id="btn-chat-model-shortcut"'));
      final activityRule = _extractSlice(
        css,
        '#chat-activity-bar.chat-activity-bar {',
        '}',
      );
      expect(activityRule, contains('height: 28px;'));
      final indicatorFn = _extractSlice(
        chatJs,
        'function renderChatStreamIndicator()',
        'function buildChatImageMetaChips(images)',
      );
      expect(indicatorFn, isNot(contains("classList.add('hidden')")));

      // 4. Non-obstructing dismissible overlays (RV-003)
      expect(html, contains('id="kanban-error-msg"'));
      expect(html, contains('id="btn-kanban-error-close"'));
      expect(html, contains('id="btn-sb-external-dismiss"'));
      expect(wsInitJs, contains("getElementById('btn-kanban-error-close')"));
      expect(wsInitJs, contains("getElementById('btn-sb-external-dismiss')"));
    });
  });

  group('REQ-07 & REQ-08 Unified Settings Dialog, 4-Tab Right Pane & Live HTTP Delivery [D-3307], [D-3308]',
      () {
    test(
        'right pane has strictly 4 tabs, #settings-dialog exposes 4 sections & 5 entry paths, and GET / delivers synced HTML',
        () async {
      final html = readWebFile(const <String>['index.html']);
      final stateJs = readWebFile(const <String>['js', '01_state_and_api.js']);
      final leftHeaderJs =
          readWebFile(const <String>['js', '03_pane_left_and_header.js']);
      final wsInitJs = readWebFile(const <String>['js', '08_ws_and_init.js']);

      // Strictly 4 right-pane tabs
      final rtabMatches =
          RegExp(r'class="rtab(?:\s|")').allMatches(html).length;
      expect(rtabMatches, equals(4));
      expect(html, isNot(contains('id="rtab-profiles"')));
      expect(html, isNot(contains('id="rtab-panel-profiles"')));
      expect(stateJs, contains("openSettingsDialog('profiles')"));

      // 4 settings sections + profile target selector + 5 entry paths
      for (final id in const <String>[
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
        'id="btn-open-settings"',
      ]) {
        expect(html, contains(id), reason: 'Missing settings anchor $id');
      }
      expect(
        leftHeaderJs,
        contains("async function openSettingsDialog(tabKey = 'workspace'"),
      );
      expect(leftHeaderJs, contains('bot-item-edit-btn'));

      for (final triggerId in const <String>[
        'btn-open-settings',
        'btn-open-workspace-dialog',
        'cwd-display-pill',
        'bothome-pill',
        'btn-connect-bothome',
        'btn-chat-model-shortcut',
        'single-chat-target-meta',
        'btn-runtime-limits',
        'btn-left-new-persona',
        'btn-chat-connect-bothome',
        'btn-sb-connect-bothome',
        'btn-pf-connect-bothome',
        'btn-growth-connect-bothome',
      ]) {
        expect(
          wsInitJs,
          contains(triggerId),
          reason: '08_ws_and_init.js missing settings trigger $triggerId',
        );
      }

      // Live KanbanServer GET / check
      final tempDir = createTempTestDir('fm_gui_overhaul_');
      final c2d = StreamController<List<int>>();
      final d2c = StreamController<List<int>>();
      final daemonPeer = WireJsonRpcPeer(
        input: c2d.stream,
        output: d2c.sink,
        onRequest: (method, params) async {
          switch (method) {
            case 'initialize':
              return <String, dynamic>{'protocolVersion': 1};
            case 'session/new':
              return <String, dynamic>{
                'sessionId': 'sess_overhaul',
                'configOptions': const <Map<String, dynamic>>[],
              };
            case '_fm_agent_os/persona_list':
              return <String, dynamic>{
                'botMode': false,
                'needsBootstrap': false,
                'personas': const <Map<String, dynamic>>[],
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
                'lead': <String, dynamic>{'jjChangeId': 'chg_1'},
                'processes': const <Map<String, dynamic>>[],
              };
            default:
              throw WireJsonRpcException(
                WireJsonRpcErrorCodes.methodNotFound,
                'Method not found: $method',
              );
          }
        },
      );
      final clientPeer = WireJsonRpcPeer(input: d2c.stream, output: c2d.sink);
      final bridge = KanbanAcpBridge.fromPeer(
        peer: clientPeer,
        cwd: tempDir.path,
        daemonPid: 99999,
      );
      await bridge.connect();
      final server = await KanbanServer.start(
        bridge: bridge,
        port: 0,
        out: StringBuffer(),
        err: StringBuffer(),
      );
      final http = HttpClient();
      try {
        final req = await http
            .getUrl(Uri.parse('http://127.0.0.1:${server.port}/'));
        final resp = await req.close();
        final body = await utf8.decoder.bind(resp).join();
        expect(resp.statusCode, equals(200));
        expect(decorativeEmojiRe.allMatches(body), isEmpty);
        expect(body, isNot(contains('preset:spark')));
        expect(body, contains('id="settings-dialog"'));
        expect(body, contains('popover="manual"'));
      } finally {
        http.close(force: true);
        await server.shutdown();
        await bridge.dispose();
        await daemonPeer.close(closeOutput: true);
        if (!c2d.isClosed) await c2d.close();
        if (!d2c.isClosed) await d2c.close();
        await safeDeleteDir(tempDir);
      }
    });
  });
}
