import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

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
  String readWeb(String relative) =>
      File(p.join(pkgRoot, 'web', relative)).readAsStringSync();

  group('WP-3B kanban dispatch & chat new session UI contracts', () {
    test('index.html exposes new session button and no external URL', () {
      final html = readWeb('index.html');
      expect(html, contains('id="btn-chat-new-session"'));
      expect(RegExp(r'https?://', caseSensitive: false).allMatches(html), isEmpty);
    });

    test('startOrResumeCard routes by state and error banner uses reason mapping', () {
      final kanbanJs = readWeb('js/05_pane_right_kanban.js');
      final stateJs = readWeb('js/01_state_and_api.js');
      expect(kanbanJs, contains("api('/api/board/dispatch', 'POST'"));
      expect(kanbanJs, contains("toState: 'in_progress'"));
      expect(kanbanJs, contains("toState: 'ready'"));
      expect(
        kanbanJs,
        isNot(contains("err.reason === 'UNMET_CARD_DEPENDENCIES' || err.status === 409")),
      );
      expect(kanbanJs, contains('resolveBoardActionErrorMessage'));
      expect(stateJs, contains('BOARD_ACTION_REASON_MESSAGES'));
      for (final reason in const <String>[
        'UNMET_CARD_DEPENDENCIES',
        'INVALID_BOARD_TRANSITION',
        'CARD_NOT_READY',
        'CARD_HAS_CONFLICTS',
        'MISSING_ASSIGNEE_PERSONA',
        'SEGREGATION_OF_DUTIES_VIOLATION',
      ]) {
        expect(stateJs, contains(reason), reason: 'missing reason mapping $reason');
      }
      expect(stateJs, contains('カード操作に失敗しました'));
    });

    test('create dialog validates Bot autoStart without assignee', () {
      final kanbanJs = readWeb('js/05_pane_right_kanban.js');
      final initJs = readWeb('js/08_ws_and_init.js');
      expect(kanbanJs, contains('ce-autostart'));
      expect(kanbanJs, contains('担当プロファイル (Assignee) を選択してください'));
      expect(initJs, contains("getElementById('ce-autostart')?.addEventListener('change'"));
    });

    test('chat new session button, confirm, API, cache cleanup, and active guard errors', () {
      final chatJs = readWeb('js/04_pane_center_chat.js');
      final initJs = readWeb('js/08_ws_and_init.js');
      expect(initJs, contains("getElementById('btn-chat-new-session')"));
      expect(chatJs, contains('async function startNewChatSession()'));
      expect(chatJs, contains("api('/api/chat/new_session', 'POST'"));
      expect(chatJs, contains('window.confirm'));
      expect(chatJs, contains("timelinesByStreamKey.delete('chat:group')"));
      expect(chatJs, contains('clearBubblesForStreamPrefix'));
      expect(chatJs, contains('groupChatRunning = false'));
      expect(chatJs, contains('state.activeGroupChat = false'));
      expect(chatJs, contains('CHAT_PROMPT_ACTIVE'));
      expect(chatJs, contains('GROUP_CHAT_ALREADY_ACTIVE'));
      expect(chatJs, contains('新しいセッションを開始できません'));
    });
  });
}
