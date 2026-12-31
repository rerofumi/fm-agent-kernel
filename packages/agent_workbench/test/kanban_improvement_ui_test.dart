import 'dart:io';

import 'package:agent_workbench/agent_workbench.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import '../tool/embed_web_assets.dart' as embedder;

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
  throw StateError('Could not locate packages/agent_workbench');
}

void main() {
  final pkgRoot = _resolvePackageRoot();
  final webDir = Directory(p.join(pkgRoot, 'web'));

  String readWebFile(List<String> segments) {
    final file = File(p.joinAll(<String>[webDir.path, ...segments]));
    return embedder.normalizeLineEndingsToLf(file.readAsStringSync());
  }

  group('WP-4 Web UI Purity & 10-File Contract [D-1519] §5.1', () {
    test('strictly 10 web/ files, zero https?://, zero innerHTML/inline on*=, and synced kanban_ui_assets.dart', () {
      final webFiles = webDir
          .listSync(recursive: true)
          .whereType<File>()
          .toList(growable: false);
      expect(webFiles.length, equals(10));

      final urlPattern = RegExp(r'https?://', caseSensitive: false);
      expect(urlPattern.allMatches(kanbanIndexHtml), isEmpty);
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
      expect(bundle.indexHtml, equals(kanbanIndexHtml));
      expect(bundle.script, equals(kanbanUiScript));
      expect(bundle.styles, equals(kanbanUiStyles));
    });
  });

  group('WP-4 Topbar Auto-Approve, 1on1 Model Reset & Runtime Limits UI [D-1516]', () {
    test('index.html and JS expose auto-approve toggle, runtime limits dialog, and model reason badge', () {
      final html = readWebFile(<String>['index.html']);
      final stateJs = readWebFile(<String>['js', '01_state_and_api.js']);
      final leftHeaderJs = readWebFile(<String>['js', '03_pane_left_and_header.js']);
      final wsInitJs = readWebFile(<String>['js', '08_ws_and_init.js']);

      for (final id in const <String>[
        'id="approval-policy-group"',
        'id="approval-mode-interactive"',
        'id="approval-mode-decision"',
        'id="approval-mode-allow-once"',
        'id="approval-mode-hint"',
        'id="session-model-reason-badge"',
        'id="btn-runtime-limits"',
        'id="settings-dialog"',
        'id="spanel-runtime"',
        'id="input-chat-max-steps"',
        'id="input-kanban-max-steps"',
        'id="btn-save-runtime-limits"',
        'id="btn-settings-close"',
      ]) {
        expect(html, contains(id), reason: 'index.html missing $id');
      }
      expect(html, isNot(contains('id="runtime-limits-dialog"')));

      // formatLayerLabel maps all real ModelResolutionLayer.wireValue strings (with *_model suffix)
      for (final layer in const <String>[
        "'turn_override'",
        "'session_selected'",
        "'persona_preferred_model'",
        "'persona_fallback_model'",
        "'cli_explicit_model'",
        "'startup_fallback_model'",
        "'default_model'",
        "'policy_blocked'",
      ]) {
        expect(stateJs, contains(layer), reason: 'formatLayerLabel missing $layer');
      }

      // 1on1 model reset & group mode disable
      expect(leftHeaderJs, contains("autoOpt.value = 'default'"));
      expect(leftHeaderJs, contains('グループチャット（各プロファイル設定モデルを使用）'));
      expect(leftHeaderJs, contains("api('/api/permissions/policy', 'POST'"));
      expect(leftHeaderJs, contains("api('/api/settings/runtime', 'POST'"));

      expect(wsInitJs, contains("api('/api/model', 'POST'"));
      expect(wsInitJs, contains('resetToAuto: isReset'));
      expect(wsInitJs, contains("if (msg.type === 'permission_policy_updated')"));
      expect(wsInitJs, contains("if (msg.type === 'permission_auto_approved')"));
      expect(wsInitJs, contains("if (msg.type === 'runtime_settings_updated')"));
    });
  });

  group('WP-4 Silent Tool Call, Subprocess 4-Location Feedback & Group Idle Clear [D-1517]', () {
    test('04_pane_center_chat.js checks !payload.personaId before fallback and tracks silent tool_call / sys_spawn / sys_wait', () {
      final chatJs = readWebFile(<String>['js', '04_pane_center_chat.js']);
      final leftHeaderJs = readWebFile(<String>['js', '03_pane_left_and_header.js']);
      final kanbanJs = readWebFile(<String>['js', '05_pane_right_kanban.js']);
      final html = readWebFile(<String>['index.html']);

      // GroupChatEvent key alignment & !payload.personaId global clear
      expect(chatJs, contains('payload.activity || payload.state'));
      expect(chatJs, contains('payload.botTurnCount'));
      expect(chatJs, contains('payload.streamContextId || payload.contextId'));
      expect(chatJs, contains('if (!payload.personaId)'));
      expect(chatJs, contains('clearAllGroupChatActivity()'));

      // Silent tool_call / subprocess tracking with _meta['fm_agent_os/tool']
      expect(chatJs, contains("updMeta['fm_agent_os/tool']"));
      expect(chatJs, contains("syscallName === 'sys_spawn'"));
      expect(chatJs, contains("syscallName === 'sys_wait'"));
      expect(chatJs, contains('act.spawnedChildCount'));
      expect(chatJs, contains('activeToolsByCardId'));

      // 4 visual feedback locations
      expect(leftHeaderJs, contains('activity-subprocess'));
      expect(leftHeaderJs, contains('activity-tool'));
      // Note: .group-participant-chip.is-active-turn was removed in commit 7d512ba.
      expect(html, contains('id="chat-activity-bar"'));
      expect(chatJs, contains('renderChatStreamIndicator()'));
      expect(kanbanJs, contains('card-live-tool'));
    });
  });

  group('WP-4 Kanban Predicted Models, 3-Location Continue Button, Review 3-Category & XSS-Safe discussionLog [D-1518]', () {
    test('3-location Continue button, predicted models preview, Review 3-category & manual review, and DOM-safe discussionLog', () {
      final html = readWebFile(<String>['index.html']);
      final stateJs = readWebFile(<String>['js', '01_state_and_api.js']);
      final chatJs = readWebFile(<String>['js', '04_pane_center_chat.js']);
      final kanbanJs = readWebFile(<String>['js', '05_pane_right_kanban.js']);

      // Predicted models helper & editor preview
      expect(stateJs, contains('function resolvePredictedCardModels'));
      expect(html, contains('未指定（担当プロファイルの設定モデルを使用）'));
      expect(html, contains('id="ce-effective-models-preview"'));
      expect(kanbanJs, contains('updateCardEditorEffectiveModelsPreview'));

      // 3-location Continue button for STEP_LIMIT_REACHED
      expect(stateJs, contains("escalationReason === 'STEP_LIMIT_REACHED'"));
      expect(stateJs, contains('continueRun: true'));
      // Location 1: Card body
      expect(kanbanJs, contains('btn-continue-paused'));
      expect(kanbanJs, contains('続けて'));
      // Location 2: Card detail dialog with #ce-needs-input-answer
      expect(html, contains('id="btn-ce-continue-run"'));
      expect(html, contains('id="ce-needs-input-answer"'));
      // Location 3: Chat task notification card (buildTaskNotificationCardEl with meta.toState)
      expect(chatJs, contains('function buildTaskNotificationCardEl(entry)'));
      expect(chatJs, contains('meta.toState || meta.rawState'));
      expect(chatJs, contains("escalationReason === 'STEP_LIMIT_REACHED'"));
      expect(chatJs, contains('再開済み'));

      // Review 3-category badges & manual review button (emoji-free [D-3301])
      expect(kanbanJs, contains('自動レビュー実行中 (@'));
      expect(kanbanJs, contains('人間レビュー待ち'));
      expect(kanbanJs, contains('自動レビュー所見あり・人間確認待ち'));
      expect(kanbanJs, contains('自動レビューを実行'));
      expect(kanbanJs, contains('自動レビューを再実行'));
      expect(stateJs, contains("api('/api/board/review', 'POST'"));

      // XSS-safe discussionLog timeline & chat notification review comment quote
      expect(html, contains('id="ce-discussion-section"'));
      expect(html, contains('id="ce-discussion-list"'));
      expect(kanbanJs, contains('card.discussionLog'));
      expect(kanbanJs, contains('body.textContent = entry.message'));
      expect(chatJs, contains('meta.reviewComment'));
      expect(chatJs, contains('notify-review-quote'));
    });
  });
}
