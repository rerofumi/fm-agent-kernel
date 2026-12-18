# 10. 要望・背景・課題と仮説（10_claim.md）

- **プラン**: `docs/plan_20261218_kanban_bugfix_and_chat_session/`
- **区分**: `Full`（`agent_kanban` / `agent_acp` / `agent_runtime` / `agent_drivers` / `agent_wire` / `agent_workbench` の複数パッケージ横断、新規 ACP RPC・HTTP ルート・Read-Only syscall・Web UI 操作・E3 純粋性契約テスト更新を伴うため）
- **起案日**: `2026-12-18`
- **入力根拠**:
  - 利用者依頼（2026-12-18）: 「kanban app の不具合修正です。ao-dev-plan skill を使って修正プランを作成してください。終止する不具合は "E:\ao_bots\shared_boards\board_1797599074349.md" の報告内容と、kanban app の 1on1/group chat における新しいセッションを開始する手段の追加、です」
  - 共有ボード報告の要約: `docs/plan_20261218_kanban_bugfix_and_chat_session/00_source_board.md`

---

## 1. 背景と現状の確認事実

### 1.1 カンバンの不具合（共有ボード報告）

共有ボード `board_1797599074349` には、ユーザーが UI で作成した `card_01` が `ready` のまま実行開始できず、`INVALID_BOARD_TRANSITION: Card "card_01" is already in state "ready".` が「依存未充足」と誤表示された事象と、その実コード調査・QA 不変条件・修正方針が記録されている。要点は次の 4 課題である。

1. **課題 1（P0-2）**: Bot モードの `startOrResumeCard` が状態に関わらず `POST /api/board/transition` に `toState: 'ready'` を送り、`ready` カードでは状態機械の自己遷移拒否（`INVALID_BOARD_TRANSITION`）に当たる。`AutoDispatchTransitionSubscriber` は `ready` 遷移（および rework / `paused -> in_progress`）でのみ自動ディスパッチするため、`ready` カードを再着火する UI/API 導線が無い。
2. **課題 2（P0-1）**: `05_pane_right_kanban.js` のエラーバナーが `err.status === 409` を一律に「依存未充足」と表示し、原因を誤認させる。
3. **課題 3（P1-1）**: Bot モードで `autoStart: true` かつ `assigneePersonaId == null` の作成は `ready` のまま誰も実行しないサイレント滞留を生む。また daemon 再起動でインメモリ実行キューが消えた `ready` カードを再投入する経路が無い。
4. **課題 4（P1-2）**: `sys_board_list` はサマリのみで `description` / `acceptanceCriteria` / `discussionLog` を返さず、単一カード詳細を取得する `sys_board_get` も無いため、Bot ペルソナから本文が見えない。

### 1.2 追加要求（チャットの新規セッション）

`acp_kanban_app` の 1on1 チャット（シングルチャット）とグループチャットには、現在の会話履歴・セッション文脈をリセットして新しいセッションを開始する UI/API/daemon 手段が存在しない。現行実装の確認事実は次のとおり。

- 1on1 履歴は `ChatTimelineStore` のストリーム `chat:direct:<personaId>`（Bot モード）または `chat:direct:mode_a`（Mode A）に JSONL 永続化され、`GET /api/chat/history` で読み出される。グループ履歴は `chat:group`。
- 1on1 の daemon セッションは `SessionKey(personaId, contextId)` で識別され、Bot モードは `(personaId, chat:direct:<personaId>)`、グループは各発言者の `(personaId, chat:group)`、Mode A は主セッション（`session:<id>`）が使われる。セッション状態は `SessionSnapshotStore`（`.agent_os/sessions/`）に永続化され、`session/new` は既定 `resume: true` で同一キーの既存セッション／スナップショットを復元する。
- `ChatTimelineStore` には `clearStream(streamContextId)`、`SessionSnapshotStore` には `deleteBySessionKey(sessionKey)` が既に存在するが、チャット新規セッション用の RPC・HTTP ルート・ブリッジメソッド・UI ボタンは存在しない。
- Web UI は全状態をメモリ（`state`, `timelinesByStreamKey`, `streamingBubbleByKey` 等）に保持し、`localStorage` は使わない。Workspace 切替時にキャッシュをクリアする既存パターンがある。
- グループチャットは `GroupChatOrchestrator` が `_activeRoundsByHome` でホーム単位の実行中ラウンドを管理し、`interrupt: false` の同時実行を `ECONFLICT: GROUP_CHAT_ALREADY_ACTIVE` で拒否する。

### 1.3 直近の VCS・コード配置（計画基準版）

- `sys_jj_status` 計画開始時点: `@` は `changeId=tknkorwpmqwz`（製品親 `changeId=zkkoomlsvuvt` / `commitId=46e5463d1796a1fda9cc03f24f7d11e8707fec0b` の空チェンジ上）、`opId=4880ae6335f47716ddc2676eddc98a93233dfe04b5046f0a635ac3a86be06e7c460c0128a631dabd7badc87123552f7f9f1d2fccdddb964fa0279f3cb89f39b6`、`changedFiles: []`。
- 計画書作成中は同じ `tknkorwpmqwz` に計画文書のみが追加される（`packages/**` 変更 0）。製品コードの基準版は `commitId=46e5463d1796a1fda9cc03f24f7d11e8707fec0b`（親 `qouuolvstokt` / `014ad56b3e189e6cc7e544cce337716380c3dc45` と同一ツリー）であり、jj の作業チェンジ `commitId`/`opId` は計画文書の編集ごとに変わるため、`env_manifest.md` では製品ツリー基準コミットと計画文書 SHA-256 で同一性を照合する。
- 現行は 8 パッケージ構成（`agent_wire` / `agent_kernel` / `agent_domain` / `agent_drivers` / `agent_runtime` / `agent_kanban` / `agent_acp` / `agent_workbench`）で、`agent_workbench` は Pure-Wire（`agent_wire` のみ依存、`E3-4`）、コア 5 パッケージはカンバン非依存（`E3-6`）。
- `packages/agent_workbench/web/` は `index.html` + `styles.css` + `js/01_state_and_api.js`〜`08_ws_and_init.js` の計 10 ファイル固定で、`tool/embed_web_assets.dart` により `lib/src/kanban_ui_assets.dart` へ決定論的に埋め込まれる。UI テストが 10 ファイル数と埋め込み一致を検査する。

---

## 2. 初期仮説

- **H-1（課題 1）**: 状態機械の自己遷移拒否は正しい防御であり維持すべきである。`ready` カードには「状態遷移」ではなく「明示ディスパッチ」という別操作を新設し、`BoardCoordinator` が事前条件（ready / 担当 / 依存 / 競合 / 実行中）を検査した上で `enqueueAutoDispatch` を呼ぶ。実行中／キュー済みの再ディスパッチは冪等 no-op とする。
- **H-2（課題 2）**: `err.reason` を主キーとする共通の UI エラー文言解決関数を設け、既知 reason ごとの個別文言＋未知 reason の汎用フォールバックへ置き換えることで、409 の一律誤表示と原因誤認を解消できる。同関数をカンバン一覧・詳細・チャット通知カードの全開始導線で共用する。
- **H-3（課題 3）**: 作成時ガードを `CardCrudService.createTaskOrCard` に集約し、Bot モードで `effectiveState == ready` かつ担当未設定なら workspace 確保前に `EINVAL: MISSING_ASSIGNEE_PERSONA` を返す。UI は作成ダイアログで事前検証する。再起動復元は `BoardCoordinator.restoreAndReconcile` 後に、`ready`＋担当あり＋依存充足＋未実行のカードだけを再 enqueue する（paused/needs_input は再開しない）。
- **H-4（課題 4）**: `sys_board_get(cardId, discussionLimit?)` を Read-Only（`[read]` / `svc:kanban`）で追加し、サマリ項目＋`description`・`acceptanceCriteria`・直近 `discussionLog`・件数・省略フラグを返す。`applyIoCap: true` と `cappedTextFields` で Kernel I/O Cap の省略を明示し、`SecretRedactor` を適用する。`sys_board_list` は軽量サマリのまま維持する。
- **H-5（新規セッション）**: 「新しいセッション」は、(a) 現在のチャットタイムラインをクリアし、(b) 該当セッションのスナップショットを削除し、(c) 実行中／承認待ち／子プロセス実行中のセッションが無いことを確認して in-memory セッションを破棄し、(d) 次回送信時に新しいセッションを遅延生成する、という操作で実現できる。Bot 1on1 は該当ペルソナの `chat:direct:<persona>` のみ、グループは全ペルソナの `chat:group` とグループタイムライン、Mode A は主セッション＋`chat:direct:mode_a` を対象とする。実行中は副作用ゼロで `ECONFLICT` を返し、UI は確認ダイアログ後にローカルキャッシュをクリアする。

---

## 3. 不確実性（A / B 分類）

| 分類 | 項目 | 扱い |
| --- | --- | --- |
| A（調査で解消済み） | `paused -> in_progress` の許可遷移、`AutoDispatchTransitionSubscriber` の発火条件、`isCardActive` / キューの所在、既存 reason 一覧、`ChatTimelineStore.clearStream` / `SessionSnapshotStore.deleteBySessionKey` の存在、Web UI テストの静的検証方式 | 実コード確認済み（`00_source_board.md` および各 `42_spec_*.md` の根拠参照） |
| A（計画で確定） | `board_dispatch` のエラーコード／reason 命名、`sys_board_get` の入出力スキーマ、`chat_new_session` のパラメータと返却値、UI ボタン ID・文言 | 本計画の `40_specification.md` / `42_spec_*.md` で安定 ID として定義 |
| B（利用者判断候補・計画上の前提として明示） | 「新しいセッション」で旧履歴を **削除** するかアーカイブするか。本計画は既存 UI に履歴アーカイブ機能が無く、確認ダイアログ付きで現在表示中の履歴をクリアする案を採用する。旧履歴の永続アーカイブや復元 UI は対象外。 | `60_review_packet.md` の判断事項に明記し、利用者レビューで否認可能にする |
| B（同上） | Mode A のシングルチャットも新規セッション対象に含めるか。本計画は 1on1 タブの一貫性のため含める（Mode A はグループチャット非対応のまま）。 | 同上 |
