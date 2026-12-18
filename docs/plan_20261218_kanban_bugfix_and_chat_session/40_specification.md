# 40. 全体設計・設計 ID マップ（40_specification.md）

- **プラン**: `docs/plan_20261218_kanban_bugfix_and_chat_session/`
- **区分**: `Full`
- **詳細設計**:
  - `42_spec_kanban_dispatch_and_ui.md` — `[D-2101]`〜`[D-2108]`
  - `42_spec_board_get_syscall.md` — `[D-2109]`〜`[D-2111]`
  - `42_spec_chat_new_session.md` — `[D-2112]`〜`[D-2117]`
  - 本ファイル — 全体方針、`[D-2118]`〜`[D-2123]`、優先順位・副作用境界、検証手順概要

---

## 1. 設計方針

1. **既存の防御を維持し、明示操作を追加する**: `BoardStateMachine` の自己遷移拒否は変更しない。`ready` カードの開始は `ready -> ready` 遷移ではなく、新設 `board_dispatch` で行う。
2. **エラーは reason を一次キーとする**: UI は HTTP status ではなく `err.reason` で文言を解決し、既知 reason は個別文言、未知 reason は reason＋message の汎用表示にする。
3. **拒否時は副作用ゼロ**: すべてのバリデーション・実行中ガードを、永続化・workspace 確保・履歴削除・スナップショット削除・in-memory セッション変更より前に実施する。
4. **層境界を守る**: `agent_workbench` は Pure-Wire 維持（`E3-4`）、カンバン固有ロジックは `agent_kanban`、コア 5 パッケージにカンバン語彙を持ち込まない（`E3-6`）。
5. **契約面を最小化する**: 新規 RPC は `board_dispatch` / `chat_new_session` の 2 本、新規 HTTP ルートは `/api/board/dispatch` / `/api/chat/new_session` の 2 本、新規 syscall は `sys_board_get` の 1 本、新規 Web ファイルは 0（既存 10 ファイル編集）。
6. **生成物と手編集を分離する**: `packages/agent_workbench/web/**` のみ編集し、`kanban_ui_assets.dart` は Ring 2 が `embed_web_assets.dart` で再生成する（`[D-2122]`）。

---

## 2. 設計 ID 定義（一意・不変）

### 2.1 カンバン（詳細: `42_spec_kanban_dispatch_and_ui.md`）

D-2101: `board_dispatch` RPC 契約 — `_fm_agent_os/board_dispatch`、入力 `{cardId, originChatContextId?, originPersonaId?}`、成功応答 `{card, dispatched, alreadyActive}`。`KanbanRpcMethods.boardDispatch` / `WorkbenchKanbanMethods.boardDispatch` に定数化。

D-2102: `BoardCoordinator.dispatchCard` — 不在 `CARD_NOT_FOUND`、実行中／キュー済み／`in_progress` は冪等 no-op、非 ready は `ECONFLICT: CARD_NOT_READY`、Bot 担当未設定は `EINVAL: MISSING_ASSIGNEE_PERSONA`、依存未充足は `ECONFLICT: UNMET_CARD_DEPENDENCIES`、コンフリクトは `ECONFLICT: CARD_HAS_CONFLICTS`、実行基盤未接続は `EIO: BOARD_COORDINATOR_UNAVAILABLE`。成功時は origin を必要なら 1 回更新し `enqueueAutoDispatch` を 1 回呼ぶ。

D-2103: `BoardEventBusRunner.isCardQueued` — キュー内カード ID を判定し、`dispatchCard` と起動復元の二重 enqueue を防ぐ。

D-2104: UI 状態別開始ルーティング — Bot モードで `ready` → `/api/board/dispatch`、`paused` → `transition(toState: 'in_progress')`、`backlog`/`failed`/`blocked`/`todo` → `transition(toState: 'ready')`。Mode A は `/api/cards/run` 維持。`04_pane_center_chat.js` の次 Ready 開始も共通化。

D-2105: UI reason 主キー型エラー文言解決 — `01_state_and_api.js` に共通関数と既知 reason 文言表を追加し、`err.status === 409` 一律判定を廃止。未知 reason は `reason + message` の汎用表示。カンバン一覧・詳細・チャット通知カードで共用。

D-2106: Bot モード作成時ガード — `CardCrudService.createTaskOrCard` で Bot モード・`autoStart: true`・実効状態 `ready`・担当未設定なら、既存の未充足依存チェック後に workspace 確保前で `EINVAL: MISSING_ASSIGNEE_PERSONA`（`initialState: ready` のみの明示作成は既存テスト維持のため対象外）。Mode A は対象外。

D-2107: UI 作成ダイアログ事前検証 — Bot モード・`autoStart` ON・担当未選択を `ce-validation-warn` に表示して送信を止める。`ce-assignee` / `ce-autostart` 変更時に再検証。

D-2108: 起動復元時の `ready` 再ディスパッチ — `BoardCoordinator.restoreAndReconcile` 完了後、**Bot モード**かつ `ActorSessionManager` 接続時のみ、`ready`＋担当あり＋依存充足＋非コンフリクト＋非破損＋非 active/queued を `enqueueAutoDispatch`（Mode A は `TaskBoundTurnRunner` 等の明示実行経路を妨げないため対象外）。`paused` / `needs_input` 等は再開しない。

### 2.2 `sys_board_get`（詳細: `42_spec_board_get_syscall.md`）

D-2109: `sys_board_get` 入出力契約 — 入力 `{cardId (必須), discussionLimit? (既定 20, 1..100)}`。出力トップレベルに `sys_board_list` 全サマリ項目＋`description` / `acceptanceCriteria` / `discussionLog`（末尾 N 件、古い順）/ `discussionTotalCount` / `discussionTruncated` / `pendingInput` / `originChatContextId` / `originPersonaId`。不在 `ENOENT: CARD_NOT_FOUND`、範囲外 `EINVAL: INVALID_DISCUSSION_LIMIT`。

D-2110: `sys_board_get` 権限・カタログ・表示記述子 — 直接定義は `extendedBoardGuard`＋`CapRight.llmInfer`＋`svc:kanban`＋`kind: 'read'`。`KanbanSystemService.buildCatalogEntries` は `CapRight.read` / `allowedInGroupChat: true` / `opensPassGateOnMutation: false`。`_withKanbanScope` は `sys_board_list` と `sys_board_get` を `read` に再スコープ。`personaBoardSyscallNames` / `buildExtendedBoardToolSchemas` / `syscallDisplayDescriptors` に追加。

D-2111: `sys_board_get` マスク・I/O Cap — ハンドラ内で `coordinator.store.redactor` によるマスクを行い、Kernel Stage 8 の最終マスクも維持。`applyIoCap: true`、`cappedTextFields: const ['description', 'acceptanceCriteria', 'discussionLog']`（トップレベル配置）で `truncated` / `capNotice` 等を明示。

### 2.3 チャット新規セッション（詳細: `42_spec_chat_new_session.md`）

D-2112: `chat_new_session` RPC 契約 — `AcpMethods.chatNewSession = '_fm_agent_os/chat_new_session'`。入力 `{mode? ('single'|'group'), personaId?, agentHomeDir?, cwd?, sessionId?}`。成功応答 `{ok, mode, personaId?, streamContextId, evictedSessionIds, deletedSnapshotCount, clearedTimeline, requiresPrimaryReopen}`。不正 mode は `EINVAL`。

D-2113: `ActorSessionManager` のチャットセッションリセット — 状態ルート＋コンテキスト ID（単一は persona 指定、グループは全ペルソナ）または sessionId によるリセット。対象が `isPromptActive` / 子プロセス実行中なら変更前に `ECONFLICT: CHAT_PROMPT_ACTIVE`。成功時は unregister/dispose・スナップショット削除・ACP 登録除去。`SessionSnapshotStore` にコンテキスト／sessionId 削除ヘルパを追加。冪等。

D-2114: グループ実行中ガードと全ペルソナリセット — `GroupChatOrchestrator.isDiscussionActive(home)` が true なら `ECONFLICT: GROUP_CHAT_ALREADY_ACTIVE` で副作用ゼロ。成功時は全ペルソナの `(personaId, 'chat:group')` セッション・スナップショットと `chat:group` タイムラインを削除。

D-2115: Mode A 単一チャットのリセットと主セッション再オープン — Bot Home なし `mode: 'single'` は `sessionId` 対象、実行中なら `CHAT_PROMPT_ACTIVE`。成功時は旧主セッション破棄・`chat:direct:mode_a` 削除・`requiresPrimaryReopen: true`。ブリッジは `session/new`（明示 context なし）で新主セッションを開き、`sessionId` / configOptions / actor マップを更新。`BridgeRunQueue` 実行中／キュー済みは事前に `CHAT_PROMPT_ACTIVE`。

D-2116: ワークベンチ HTTP ルートとブリッジ — `POST /api/chat/new_session` を `registerKanbanChatWorkspaceRoutes` に追加。`KanbanAcpBridge.newChatSession` → `BridgeChatWorkspaceRpcClient.newChatSession` → RPC。Bot 1on1 は `evictActorSession(persona, 'chat:direct:<persona>')`、グループは `evictActorSessionsByContext('chat:group')`、Mode A は主セッション再オープン。

D-2117: Web UI 新規セッション操作 — チャットヘッダーに `btn-chat-new-session`。確認ダイアログ後 `POST /api/chat/new_session`。成功時に `timelinesByStreamKey` / `streamingBubbleByKey` / 作業中表示 / `groupChatRunning` / `state.activeGroupChat` / `groupTurnCurrent` をクリアし、`refreshActiveChatHistory()` と `scheduleStateOnlyRefresh()`。失敗時はキャッシュ保持。グループかつ Mode A では無効化。

### 2.4 横断・検証（本ファイル）

D-2118: ワイヤ定数・ルート・エラー写像の同期 — `KanbanRpcMethods.boardDispatch` / `WorkbenchKanbanMethods.boardDispatch` / `AcpMethods.chatNewSession` を追加。RPC ルート数 56 → 58、Workbench ルート数 50 → 52（GET 10 + POST 42）、CSRF 対象配列、ワイヤ契約同期 19 → 20 methods + 1 notification、Kanban syscall 6 → 7、`no_kanban` 非マウント一覧を更新。`KanbanRpcErrorStatusMapper.conflictReasons` に `CARD_NOT_READY` / `CHAT_PROMPT_ACTIVE` を追加。

D-2119: ドキュメント・スキル・チートシート同期 — `docs/ref_app.md`、`docs/feature.md`、`docs/architect.md`（Kanban syscall 6 → 7）、`docs/cheatsheet/`（実測知見）、`misc/skills/ao-dev-kanban/SKILL.md`（`sys_board_get` の利用）を更新。

D-2120: 失敗時の処理順序・冪等性・状態失効 — 拒否検査を全対象に先行し副作用ゼロ。チャット新規セッションは「①検証・実行中ガード → ②アクティブセッション破棄 → ③スナップショット削除 → ④タイムライン削除 → ⑤ACP 登録除去 → ⑥成功応答」。途中失敗時は再実行で収束。UI は成功時のみキャッシュ破棄。ディスパッチは二重 enqueue しない。

D-2121: テストマトリクスと E3 純粋性維持 — `30_requirement.md` の E1/E2/E3 を網羅する新規・更新テストを `41_work_packages.md` に割当。`E3-1`〜`E3-6`、Web 10 ファイル、URL 禁止、ループバック、CSRF/CSP を維持。

D-2122: 実行ポリシーと Web 埋め込み — Ring 3 は `dart analyze` / `dart test` / `dart format --output=none` のみ自動実行可。`dart run .../embed_web_assets.dart`、`mise run web:embed`、`mise run web:check`、`mise run build` は Ring 2 承認付き `sys_exec`。`kanban_ui_assets.dart` は手編集しない。

D-2123: AOT 再ビルドと最終検証 — `mise run build` で 3 `.exe` 再生成、`stage3_architecture_and_purity_test.dart` の AOT 独立起動・`KANBAN_READY`・E3 検査合格。E2 観測を実施し、不能項目は `EX` として理由・代替確認を記録。

---

## 3. 優先順位と副作用許容境界（一箇所定義）

### 3.1 優先順位

1. **状態機械の防御維持**: 自己遷移拒否は緩めない。`ready` 開始は `board_dispatch` のみ。
2. **実行中・キュー済みの安全性**: 二重 enqueue を起こさない。実行中 dispatch は no-op。
3. **副作用ゼロの事前検証**: 不在・状態不正・担当未設定・依存未充足・コンフリクト・実行中チャットは、あらゆる変更より前に拒否。
4. **エラー原因の正確な伝達**: `err.reason` 主キー。既知は個別文言、未知は汎用フォールバック。
5. **文脈リセットの一貫性**: タイムライン・スナップショット・active セッション・ブリッジプール・UI キャッシュを対象スコープで一致して破棄し、他ペルソナ・他ルーム・カード実行セッションに干渉しない。
6. **境界と生成物の維持**: `E3-4` / `E3-5` / `E3-6`、Web 10 ファイル、URL 禁止、CSRF/CSP、loopback、生成物一致。

### 3.2 副作用許容境界

| 操作 | 許容する副作用 | 許容しない副作用 |
| --- | --- | --- |
| `board_dispatch` 成功 | `enqueueAutoDispatch` 1 回、必要なら origin 更新 1 回 | 複数 enqueue、状態遷移代行、workspace 再作成 |
| `board_dispatch` 拒否 / no-op | なし（読み取りのみ） | カード永続化、workspace 変更、キュー追加 |
| カード作成ガード拒否 | なし | カードファイル、`ws-card-*`、イベント emit |
| 復元時の再投入 | 対象 `ready` の `enqueueAutoDispatch` | `paused`/`needs_input` の状態変更・再開 |
| `sys_board_get` 拒否 / 不在 | なし | カード更新、ファイル書き込み |
| `chat_new_session` 成功 | 対象タイムライン・スナップショット・active セッション・ACP 登録の削除（Mode A は新主セッション生成） | 他ペルソナの 1on1 履歴、カード実行セッション、`card:*` タイムライン |
| `chat_new_session` 拒否 | なし | 履歴・スナップショット・セッション・ACP 登録の変更 |
| UI 新規セッション成功 | 対象ストリームのローカルキャッシュ・作業中表示クリア | 他ストリームのキャッシュ |

---

## 4. レイヤー所有権（要約）

- `agent_kanban`: `board_dispatch`、`dispatchCard`、作成ガード、復元再投入、`sys_board_get`、`KanbanRpcMethods`、カンバン関連ヒント。
- `agent_wire`: `AcpMethods.chatNewSession`。
- `agent_drivers`: `SessionSnapshotStore` 削除ヘルパ。
- `agent_runtime`: `ActorSessionManager` チャットリセット（カンバン語彙なし）。
- `agent_acp`: `ChatRpcHandlers.onChatNewSession`。
- `agent_workbench`: HTTP ルート、ブリッジ、Pure-Wire 定数、Web UI（既存 10 ファイル）。
- `agent_kernel` / `agent_domain`: 変更なし（`E3-6` 維持）。

---

## 5. 失敗時・状態失効後の振る舞い（要約、詳細は `[D-2120]`）

- dispatch 拒否: カード・workspace・キュー無変更。UI は reason 別文言を表示。
- 復元時の再投入失敗: カードは `ready` のまま残り、`/api/board/dispatch` で手動回復可能。
- chat_new_session 途中失敗: 固定順序と冪等削除により再実行で収束。UI は成功時のみキャッシュ破棄。
- 成功後: ブリッジプールと UI キャッシュを無効化/クリアし、次回送信で新文脈を生成（スコープ境界は §3.2 のとおり）。

---

## 6. 検証手順（概要。詳細は各 `42_spec_*.md`・`41_work_packages.md`）

- **E1**: `dart analyze`、変更 6 パッケージの `dart test`、`dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart`。
- **E1（Ring 2 承認付き）**: `dart run .../embed_web_assets.dart` / `--check` / `mise run web:check` / `mise run build`。
- **E2/E3**: 実 daemon 観測と、各 `42_spec_*.md` の実装・文書・スキル・生成物確認（不能な E2 は `EX` 記録）。
