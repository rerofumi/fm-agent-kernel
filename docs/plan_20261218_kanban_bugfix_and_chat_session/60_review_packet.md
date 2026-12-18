# 60. 利用者向けレビュー案内（60_review_packet.md）

- **プラン**: `docs/plan_20261218_kanban_bugfix_and_chat_session/`
- **区分**: `Full` / 指摘対応モード: 通常
- **計画版**: 初回計画版 `r1`（`ready` 確定）
- **正本リンク**:
  - 共有ボード報告の要約: `docs/plan_20261218_kanban_bugfix_and_chat_session/00_source_board.md`
  - 要求・受入条件: `docs/plan_20261218_kanban_bugfix_and_chat_session/30_requirement.md`
  - 全体設計・設計 ID: `docs/plan_20261218_kanban_bugfix_and_chat_session/40_specification.md`
  - 詳細設計: `42_spec_kanban_dispatch_and_ui.md` / `42_spec_board_get_syscall.md` / `42_spec_chat_new_session.md`
  - WP・実行計画: `docs/plan_20261218_kanban_bugfix_and_chat_session/41_work_packages.md`
  - 独立レビュー: `docs/plan_20261218_kanban_bugfix_and_chat_session/50_review_notes.md`
  - 環境宣言: `docs/plan_20261218_kanban_bugfix_and_chat_session/env_manifest.md`
  - 進捗正本: `docs/plan_20261218_kanban_bugfix_and_chat_session/90_status.md`

---

## 1. 何が変わるか

### 1.1 共有ボード報告の不具合修正

1. **`ready` カードを UI から実行開始できるようにする（P0-2）**
   - 新規 ACP RPC `_fm_agent_os/board_dispatch` と HTTP `POST /api/board/dispatch` を追加し、状態機械の自己遷移禁止を維持したまま `ready` カードを安全にディスパッチする。
   - UI の開始操作を状態別に分岐する（`ready` → dispatch、`paused` → `toState: 'in_progress'`、`backlog`/`blocked`/`failed`/`todo` → `toState: 'ready'`）。チャット完了通知カードの「次の Ready タスクを開始」ボタンも同様にする。
   - 実行中／キュー済み／`in_progress` の再ディスパッチは冪等 no-op とし、二重 enqueue しない。不在・非 ready・担当未設定・依存未充足・コンフリクトは副作用ゼロの構造化エラーにする。
2. **409 エラーの誤表示を解消する（P0-1）**
   - HTTP status ではなく `err.reason` を主キーとする共通文言解決関数を導入し、`UNMET_CARD_DEPENDENCIES` 以外の 409 に「依存未充足」と表示しない。未知 reason は reason＋message の汎用表示にする。
3. **`ready` のサイレント滞留を防ぐ（P1-1）**
   - Bot モードで `autoStart: true`（または `ready` 初期状態）かつ担当未設定の作成を `EINVAL: MISSING_ASSIGNEE_PERSONA` で拒否し（既存の依存未充足チェックを優先）、UI 作成ダイアログでも事前検証する。
   - daemon 再起動後の `restoreAndReconcile` で、`ready`＋担当あり＋依存充足＋未実行＋非破損のカードを自動再ディスパッチする。`paused` / `needs_input` は自動再開しない。
4. **Bot がカード本文・受入条件・議論ログを読めるようにする（P1-2）**
   - Read-Only syscall `sys_board_get(cardId, discussionLimit?)` を追加（`sys_board_list` は軽量サマリのまま）。
   - 直近 `discussionLog`（既定 20、最大 100 件）、`discussionTotalCount` / `discussionTruncated`、本文・受入条件を返し、`SecretRedactor` と Kernel I/O Cap の省略明示に対応する。
   - `misc/skills/ao-dev-kanban/SKILL.md` と関連文書に「本文は `sys_board_get` で読める」ことを明記する。

### 1.2 新規セッション開始手段の追加

- **1on1（シングルチャット）**: チャットヘッダーの「新しいセッション」ボタン → 確認ダイアログ → `POST /api/chat/new_session` → 該当ペルソナの `chat:direct:<persona>` 履歴とセッションスナップショットを削除し、in-memory セッションを破棄。UI キャッシュをクリアし、次のメッセージは新しい文脈で開始する。
- **グループチャット**: 同じボタンで `chat:group` の履歴、全ペルソナの `(personaId, 'chat:group')` セッション／スナップショットを削除し、次のグループ発言を新しい文脈で開始する。
- **Mode A シングルチャット**: 1on1 タブの一貫性のため対象に含める。旧主セッションを破棄し、`chat:direct:mode_a` を削除した後、ブリッジが `session/new` で新しい主セッションを開く。
- **実行中ガード**: 1on1 の応答生成中・子プロセス実行中は `ECONFLICT: CHAT_PROMPT_ACTIVE`、グループ議論中は `ECONFLICT: GROUP_CHAT_ALREADY_ACTIVE` を返し、履歴・スナップショット・セッションを変更しない。UI は「先にキャンセルしてください」と表示する。

---

## 2. 範囲・制約・対象外

- **変更パッケージ**: `agent_kanban` / `agent_acp` / `agent_runtime` / `agent_drivers` / `agent_wire` / `agent_workbench`。`agent_kernel` / `agent_domain` は変更しない（`E3-6` 維持）。
- **追加契約**: ACP RPC 2 本（`board_dispatch`, `chat_new_session`）、HTTP ルート 2 本（`/api/board/dispatch`, `/api/chat/new_session`）、syscall 1 本（`sys_board_get`）、Web ファイル追加 0（既存 10 ファイル編集）。
- **維持する制約**: 状態機械の自己遷移拒否、職務分掌ガード、`127.0.0.1` ループバック限定、CSRF トークン＋Origin 検証、CSP、Web UI の `https?://` 0 件・`innerHTML`/インラインイベント禁止、`agent_workbench` の Pure-Wire（`E3-4`）、コア 5 パッケージのカンバン非依存（`E3-6`）。
- **対象外**: 旧履歴のアーカイブ保存／復元 UI、複数セッション一覧 UI、CLI の新規セッションコマンド、`sys_board_list` への本文追加、外部 API・新規 Dart 依存・CDN URL の追加、`--no-kanban` の Fail-Closed 仕様変更。

---

## 3. 判断事項・前提（利用者レビューで確認したい点）

1. **新しいセッションは旧履歴を削除する（アーカイブしない）**: 既存 UI に履歴一覧・復元機能が無いため、確認ダイアログ付きで現在のタイムラインとセッション文脈を削除する案を採用した。旧履歴のアーカイブや復元が必要な場合は、この計画の対象外として別計画を推奨する。
2. **Mode A シングルチャットも新規セッション対象に含める**: 1on1 タブの一貫性を優先した。Mode A のグループチャットは従来どおり利用不可（ボタン無効）とする。
3. **`sys_board_get` の詳細度**: 一覧 `sys_board_list` は軽量サマリのまま維持し、詳細・本文・議論ログは `sys_board_get` に分離する（一覧のコンテキスト消費を増やさない）。
4. **`autoStart`＋担当未設定＋依存未充足の優先順位**: 既存の `UNMET_CARD_DEPENDENCIES` を優先し、依存充足時に `MISSING_ASSIGNEE_PERSONA` を返す（既存回帰テスト維持）。

---

## 4. 実装・検証の進め方（概要）

- **Wave 1（並列）**: `WP-1A`（カンバン dispatch / 作成ガード / 復元再投入）、`WP-1B`（`sys_board_get`）、`WP-2`（チャット新規セッション daemon/core）。
- **Wave 2（並列）**: `WP-3A`（Workbench HTTP / ブリッジ / ルート・エラー写像）、`WP-3B`（Web UI）。
- **Wave 3**: `WP-4`（契約同期テスト・ドキュメント・スキル・チートシート）。
- **Wave 4（Ring 2）**: `WP-5`（`embed_web_assets.dart` で `kanban_ui_assets.dart` 再生成、`web:check`、`dart analyze`、全パッケージ `dart test`、`mise run build`、`stage3` AOT/E3 検査、E2 観測）。
- 詳細・排他所有権・自己確認コマンドは `41_work_packages.md` を参照。

---

## 5. 独立レビュー結果と未確認・残リスク

- 独立レビュー（`ao-dev-reviewer`, `pid=6`）: `Critical` 0 件、`Must-fix` 2 件（`RV-001` 作成ガード順序・既存回帰、`RV-002` カタログテストの WP 所有漏れ）→ どちらも計画文書修正で解消。`Suggest` 5 件（`RV-003`〜`RV-007`）も反映済み。詳細は `50_review_notes.md`。
- **未確認・残リスク**:
  - 実ブラウザでの目視 UI 確認は実装・受入工程の E2 で行う。実行環境にブラウザが無い場合は、実 daemon HTTP/WS 観測と E1 E2E を代替証跡とし、未実施範囲を `EX` として記録する。
  - `dart run .../embed_web_assets.dart`、`mise run web:check`、`mise run build` は Ring 2 の承認付き `sys_exec` が必要（Ring 3 自動実行不可）。`env_manifest.md` に明記済み。
- **計画 `ready` 判定**: `50_review_notes.md` §4 のとおり、未解消 `Critical` / `Must-fix` は 0 件。次工程は `ao-dev-implement` による Wave 1 の並列実装開始。
