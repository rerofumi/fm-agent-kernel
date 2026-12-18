# 20. 利用場面・範囲・対象外（20_app_requirement.md）

- **プラン**: `docs/plan_20261218_kanban_bugfix_and_chat_session/`
- **区分**: `Full`
- **対象環境**: Windows 11 64-bit / PowerShell (`pwsh`) / Dart SDK `3.14.1` / `jj 0.47.1+` / 8 パッケージ Pub Workspaces / ACP v1 (`stdio`) / Pure-Wire ローカル HTTP・WebSocket ワークベンチ (`127.0.0.1` ループバック、CSRF トークン必須)

---

## 1. 利用場面（代表シナリオ）

### S1: `ready` カードを UI から実行開始する（課題 1 / REQ-01）

1. 利用者がカンバンの `Ready` レーンに `ready` 状態のカード（担当ペルソナ設定済み・依存充足済み）を確認する。
2. カードの「開始」ボタンを押す、または `Ready` レーンへドラッグ＆ドロップする。
3. UI は状態に応じて正しい操作を送る: `ready` は `POST /api/board/dispatch`、`paused` は `POST /api/board/transition` (`toState: 'in_progress'`)、`backlog` / `failed` / `blocked` / `todo` は `POST /api/board/transition` (`toState: 'ready'`)。
4. daemon は `board_dispatch` RPC で事前条件を検査し、問題なければ `enqueueAutoDispatch` を発火する。カードは実行開始し `in_progress` へ進む。
5. すでに実行中／キュー済み／`in_progress` のカードに対する再ディスパッチは成功 no-op（`alreadyActive: true`）で二重 enqueue しない。
6. 非 ready 状態（`done` / `blocked` / `conflict` / `paused` 等）への直接ディスパッチ、担当未設定、依存未充足、未解消コンフリクトは副作用ゼロの構造化エラーになる。

### S2: エラー原因を正しく表示する（課題 2 / REQ-02）

1. 依存未充足で開始に失敗した場合、「依存未充足により開始できません」と表示する。
2. `INVALID_BOARD_TRANSITION` 等の 409 で「依存未充足」と誤表示しない。
3. 未知の reason は `reason` と `message` を含む汎用文言へフォールバックし、誤った原因を断定しない。
4. 同じ表示規則をカンバン一覧の開始ボタン、カード詳細ダイアログの実行開始、チャット通知カードの「次の Ready タスクを開始」ボタンで共有する。

### S3: サイレント滞留を防ぐ（課題 3 / REQ-03）

1. Bot モードで新規カード作成時に `autoStart` が ON かつ担当未選択のまま作成しようとすると、UI が事前に検証して警告する。
2. API を直接呼んだ場合も daemon が `EINVAL: MISSING_ASSIGNEE_PERSONA` を返し、カードも `ws-card-*` も作成しない（副作用ゼロ）。
3. daemon 再起動後、`restoreAndReconcile` 完了時点で `ready`＋担当あり＋依存充足＋未実行のカードは自動的に再ディスパッチされる。`paused` / `needs_input` は自動再開しない。

### S4: ペルソナがカード本文を読む（課題 4 / REQ-04）

1. グループチャット／1on1 の Bot ペルソナが `sys_board_get(cardId: "card_01")` を呼ぶ。
2. 返却には `sys_board_list` の全サマリ項目に加え、`description`、`acceptanceCriteria`、直近 `discussionLog`（既定 20 件、最大 100 件）、`discussionTotalCount`、`discussionTruncated` が含まれる。
3. 返却テキストの秘密情報はマスクされ、長大な本文は Kernel I/O Cap により省略明示される（`truncated` / `capNotice` 等）。
4. ペルソナ向けガイド／スキルに「カード本文・受入条件・議論ログは `sys_board_get` で読める」旨が明記される。

### S5: 1on1 チャットで新しいセッションを開始する（REQ-05 / REQ-06）

1. シングルチャット（1on1）表示中に「新しいセッション」ボタンを押す。
2. 確認ダイアログで承認すると、`POST /api/chat/new_session` (`mode: 'single'`, `personaId`) が呼ばれる。
3. daemon は実行中のセッションが無いことを確認し、該当セッションを破棄してスナップショットを削除し、該当 `chat:direct:<persona>` のタイムラインをクリアする。
4. UI はローカルの履歴キャッシュ・ストリーミング泡・作業中表示をクリアし、空の履歴を再表示する。次のメッセージは新しい文脈で送信される。
5. Mode A のシングルチャットも同様に操作でき、daemon は旧主セッションを破棄してタイムラインをクリアし、ブリッジが新しい主セッションを `session/new` で開き直す。

### S6: グループチャットで新しいセッションを開始する（REQ-05 / REQ-06）

1. グループチャット表示中に「新しいセッション」ボタンを押す。
2. 確認ダイアログで承認すると、`POST /api/chat/new_session` (`mode: 'group'`) が呼ばれる。
3. daemon はグループ議論が実行中でないことを確認し、全ペルソナの in-memory な `chat:group` セッション群を破棄し、`(personaId, 'chat:group')` セッションスナップショットを削除し、`chat:group` タイムラインをクリアする。
4. UI はグループ履歴・参加者バーの実行中表示・発言カウンタをリセットし、空の履歴を表示する。次のグループ発言は各ペルソナの新しい文脈で開始される。

### S7: 実行中に新規セッションを要求した場合（REQ-05 / REQ-06）

1. 1on1 の応答生成中／承認待ち／子プロセス実行中に新規セッションを要求すると、daemon は `ECONFLICT: CHAT_PROMPT_ACTIVE` を返し、履歴・スナップショット・セッションを変更しない。
2. グループ議論中に要求すると `ECONFLICT: GROUP_CHAT_ALREADY_ACTIVE` を返し、同様に副作用ゼロ。
3. UI は「実行中のため新しいセッションを開始できません。先にキャンセルしてください」と表示し、既存履歴を保持する。

---

## 2. 範囲

- **カンバン（`agent_kanban` / `agent_acp` / `agent_workbench`）**
  - 新規 RPC `_fm_agent_os/board_dispatch` と `BoardCoordinator.dispatchCard`（冪等 no-op・事前条件検査・origin バインド）。
  - 新規 HTTP ルート `POST /api/board/dispatch` とブリッジメソッド、UI の状態別開始ルーティング。
  - UI の reason 主キー型エラー文言解決と、`04_pane_center_chat.js` の次 Ready 開始ボタンへの適用。
  - Bot モード作成時の `autoStart`＋担当未設定ガード（API/UI）と、起動復元時の `ready` カード再 enqueue。
  - 新規 Read-Only syscall `sys_board_get`、カタログ／表示記述子／権限（`[read]` / `svc:kanban`）、秘密マスク・I/O Cap 対応、ペルソナ向けガイド同期。
- **チャット（`agent_wire` / `agent_drivers` / `agent_runtime` / `agent_acp` / `agent_workbench`）**
  - 新規 ACP RPC `_fm_agent_os/chat_new_session`。
  - `ActorSessionManager` のチャットセッションリセット（単一／グループ／Mode A 主セッション）と `SessionSnapshotStore` の削除ヘルパ。
  - 新規 HTTP ルート `POST /api/chat/new_session`、ブリッジの新規セッションメソッド、アクターセッションプールの無効化、Mode A 主セッション再オープン。
  - Web UI の「新しいセッション」ボタン、確認ダイアログ、ローカルキャッシュクリア、実行中エラー表示。
- **契約・文書・検証**
  - ワイヤ定数同期（`KanbanRpcMethods` / `WorkbenchKanbanMethods`）、RPC ルート数・HTTP ルート数・CSRF テスト配列・Kanban syscall 数・E3 純粋性テストの更新。
  - `docs/ref_app.md` / `docs/feature.md` / `docs/architect.md` / `docs/cheatsheet/`、`misc/skills/ao-dev-kanban/SKILL.md` の同期。
  - `dart analyze` / 各パッケージ `dart test` / `web:embed`・`web:check` / 3 AOT `.exe` 再ビルド / 結合 E2 観測。

## 3. 対象外・非目標

- 旧チャット履歴のアーカイブ保存・復元 UI・複数セッション切替履歴一覧（新規セッションは現在のタイムラインとセッション文脈を削除する。確認ダイアログで誤操作を防ぐ）。
- `sys_board_list` の返却へ本文を追加すること（一覧の軽量性を維持し、詳細は `sys_board_get` に分離する）。
- カード状態機械の自己遷移禁止緩和、職務分掌ガードの変更、`paused` / `needs_input` の自動再開。
- CLI（`acp_cli_client`）への新規セッションコマンド追加（本計画は kanban app の UI/API を対象とする。ACP RPC は CLI からも将来利用可能）。
- 外部 API・新規 Dart 依存・外部 CDN/URL の追加、ループバック／CSRF／CSP 境界の緩和、`--no-kanban` の Fail-Closed 仕様変更。
- 新規 Web ファイル追加（`web/` は 10 ファイル固定を維持し、既存ファイルを編集する）。
- グループチャットのハイブリッド進行アルゴリズム・画像入力・モデル解決優先順の変更。
