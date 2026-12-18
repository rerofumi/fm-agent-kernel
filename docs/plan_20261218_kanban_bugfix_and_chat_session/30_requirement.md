# 30. 要求・受入条件・検証（30_requirement.md）

- **プラン**: `docs/plan_20261218_kanban_bugfix_and_chat_session/`
- **区分**: `Full`
- **達成条件の正本**: 本ファイルの `REQ-01`〜`REQ-08`。すべて `状態: 今回実装`（`未確定` 0 件）。
- **共通の制約**:
  - カンバンの状態機械 `BoardStateMachine` の自己遷移拒否（`ECONFLICT: INVALID_BOARD_TRANSITION`）は維持し、緩和しない。
  - すべての拒否・副作用ゼロ条件では、カード永続化・`ws-card-*` ワークスペース・履歴ファイル・スナップショット・in-memory セッションを変更しない。
  - `agent_workbench` は Pure-Wire（`package:agent_wire` のみ依存、engine 5 パッケージ・`agent_kanban`・`agent_acp` を import しない、`E3-4`）。コア 5 パッケージにカンバン識別子・`sys_board_*`・`_fm_agent_os/board_*` を持ち込まない（`E3-6`）。
  - Web UI は `https?://` を一切含めず、`innerHTML` 等の危険 API・インラインイベントハンドラを使わない。`/api/*` は CSRF トークン＋Origin 検証必須、`127.0.0.1` ループバック限定を維持する。
  - 秘密情報は `SecretRedactor`（Kernel `SyscallGate` Stage 8 およびハンドラ内）でマスクする。
  - `dart analyze` 0 issues、既存テストの回帰なし、`E3-1`〜`E3-6` 合格を維持する。

---

## REQ-01: `ready` カードの明示ディスパッチ経路と UI 状態別開始ルーティング（P0-2）

- **根拠**: 共有ボード報告 課題 1 / QA 不変条件 / 仕様整理 §1。
- **要求**:
  1. ACP RPC `_fm_agent_os/board_dispatch` と HTTP `POST /api/board/dispatch` を新設し、`BoardCoordinator.dispatchCard(cardId, originChatContextId?, originPersonaId?)` を呼ぶ。成功時は `{card, dispatched, alreadyActive}` を返す。
  2. `dispatchCard` は次の順で判定する:
     - カード不在 → `ENOENT: CARD_NOT_FOUND`
     - 実行中（`eventBus.isCardActive` / `isCardReviewActive` / キュー済み）または `state == in_progress` → 冪等 no-op（`dispatched: false, alreadyActive: true`、二重 enqueue しない）
     - `state != ready` → `ECONFLICT: CARD_NOT_READY`
     - Bot モードで担当未設定 → `EINVAL: MISSING_ASSIGNEE_PERSONA`
     - 依存未充足（`ledger.unmetDependencyCardIds(cardId)` 非空） → `ECONFLICT: UNMET_CARD_DEPENDENCIES`（`details.unmetDependencyCardIds` を含む）
     - 未解消コンフリクトあり（`card.hasConflicts`） → `ECONFLICT: CARD_HAS_CONFLICTS`
     - 実行基盤（`ActorSessionManager`）未接続 → `EIO: BOARD_COORDINATOR_UNAVAILABLE`
     - 成功: 必要なら origin を既存の `dispatchNextReadyCard` と同様にバインドし、`enqueueAutoDispatch(cardId)` を呼ぶ。
  3. UI の `startOrResumeCard`（`05_pane_right_kanban.js`）は Bot モード時に状態で分岐する:
     - `ready` → `POST /api/board/dispatch`
     - `paused` → `POST /api/board/transition` (`toState: 'in_progress'`)
     - `backlog` / `failed` / `blocked` / `todo` → `POST /api/board/transition` (`toState: 'ready'`)
     - Mode A は既存 `POST /api/cards/run` を維持する。
  4. `04_pane_center_chat.js` の完了通知カード内「次の Ready タスクを開始」ボタンも共通ヘルパ経由で `board_dispatch`（対象が `ready` の場合）を使う。対象が `ready` 以外なら従来どおり遷移を使う。
  5. 状態機械の自己遷移禁止は変更しない。
- **受入条件 / 確認方法 / 証跡区分**:
  - **E1**: `packages/agent_kanban/test/` に以下の単体・結合テストを追加し `dart test` が全合格:
    1. `ready` → `dispatchCard` 成功 → `dispatched: true`、`waitForIdle` 後にカードが `in_progress` へ遷移（`enqueueAutoDispatch` 発火）。
    2. `in_progress` / active / キュー済みカードへの再 dispatch → `alreadyActive: true`、`dispatched: false`、二重 enqueue なし。
    3. `done` / `blocked` / `conflict` / `paused` への直接 dispatch → `CARD_NOT_READY`（副作用ゼロ、`ws-card-*` 変化なし）。
    4. 依存未充足 → `UNMET_CARD_DEPENDENCIES`、担当未設定（Bot） → `MISSING_ASSIGNEE_PERSONA`、コンフリクト → `CARD_HAS_CONFLICTS`。
    5. `BoardWorkflowRpcHandlers.onBoardDispatch` の入出力 JSON とエラー写像。
  - **E1**: `packages/agent_workbench/test/` で `POST /api/board/dispatch` の成功・409・400・404 と、モック daemon への `_fm_agent_os/board_dispatch` 送信（`cardId` / `originChatContextId` / `originPersonaId`）を検証。
  - **E1/E2**: UI ソース静的文字列テストで `startOrResumeCard` が `ready` で `/api/board/dispatch`、`paused` で `toState: 'in_progress'`、`backlog/failed/blocked/todo` で `toState: 'ready'` を送る分岐を持つことを確認。E2 では実 daemon で `ready` カードを UI ボタン相当の HTTP 操作から開始し `in_progress` になることを観測する。
  - **E3**: `board_workflow_rpc_handlers.dart` / `board_coordinator.dart` / `kanban_board_routes.dart` / `05_pane_right_kanban.js` / `04_pane_center_chat.js` の実装確認。
  - **証跡区分**: `E1, E2, E3`。

---

## REQ-02: UI エラーバナーの `err.reason` 主キー化と誤表示解消（P0-1）

- **根拠**: 共有ボード報告 課題 2 / QA 追加条件 §2。
- **要求**:
  1. HTTP status を主キーとする一律分岐（`err.status === 409` → 「依存未充足」）を廃止する。
  2. 共通の文言解決関数（例: `resolveBoardActionErrorMessage(err, opts)`）を `01_state_and_api.js` に定義し、`err.reason` を主キーとする既知 reason 個別文言表＋未知 reason の汎用フォールバックを持つ。
  3. 既知 reason は少なくとも次を含む: `UNMET_CARD_DEPENDENCIES`、`INVALID_BOARD_TRANSITION`、`CARD_NOT_READY`、`CARD_HAS_CONFLICTS`、`CARD_ACTIVE` / `CARD_IS_ACTIVE`、`MISSING_ASSIGNEE_PERSONA`、`MISSING_REVIEWER_PERSONA`、`SEGREGATION_OF_DUTIES_VIOLATION`、`CARD_NOT_FOUND`、`CARD_NOT_IN_REVIEW`、`CARD_REVIEW_ALREADY_ACTIVE`、`CARD_NOT_AWAITING_INPUT`、`EMPTY_REWORK_COMMENT`、`EMPTY_ANSWER`、`CARD_ALREADY_EXISTS`、`INVALID_CARD_TITLE`、`INVALID_CARD_ID`、`INVALID_CARD_STATE`、`INVALID_CARD_LIMITS`、`INVALID_CARD_BUDGET`、`INVALID_ARGS`。既知表は実コードの返却 reason と照合して確定する。
  4. 未知 reason（HTTP 409 を含む）は「カード操作に失敗しました (`<reason>`): `<message>`」のように reason と message を併記する汎用文言へフォールバックし、「依存未充足」と断定しない。
  5. `05_pane_right_kanban.js` の `startOrResumeCard`、カード詳細ダイアログの開始操作、`04_pane_center_chat.js` の次 Ready タスク開始ボタンで共通関数を使う。`showKanbanErrorBanner` へ渡る文言が reason と整合すること。
- **受入条件 / 確認方法 / 証跡区分**:
  - **E1**: UI 契約テストで、上記既知 reason 各々の文言キーがソースに存在し、`UNMET_CARD_DEPENDENCIES` 以外の 409 に「依存未充足」を出さない分岐（`err.status === 409` の孤立判定が無いこと）を検証する表形式テストを追加。`showKanbanErrorBanner` の呼び出し箇所が共通関数の結果を使うことも確認する。
  - **E1**: 既存の `kanban_mainline_integration_bridge_and_ui_test.dart` / `kanban_workbench_server_test.dart` の reason 検証が回帰しないこと。
  - **E2**: 実 daemon で (a) 依存未充足 409、(b) `ready` 自己遷移相当／不正遷移 409、を発生させ、UI 観測または HTTP 応答本文の reason と期待文言が一致することを確認する。
  - **E3**: `01_state_and_api.js` / `05_pane_right_kanban.js` / `04_pane_center_chat.js` の実装確認。
  - **証跡区分**: `E1, E2, E3`。

---

## REQ-03: `ready` サイレント滞留の根絶（作成ガード・再起動復元）（P1-1）

- **根拠**: 共有ボード報告 課題 3 / QA 追加条件 §3。
- **要求**:
  1. `CardCrudService.createTaskOrCard` で、Bot モード（`_stateStore.store.isBotMode`）かつ `autoStart: true` で作成後の実効状態が `ready` かつ `assigneePersonaId` が空/null の場合、workspace 確保・カード保存前に `EINVAL: MISSING_ASSIGNEE_PERSONA` を返す（`initialState: ready` のみの明示作成は既存テスト・状態機械検証のため対象外）。Mode A では担当 null を許可する。**優先順位**: 既存の未充足依存チェック（`ECONFLICT: UNMET_CARD_DEPENDENCIES`）を先に評価し、依存充足時に限り `MISSING_ASSIGNEE_PERSONA` を返す（既存の `board_card_dependencies_test.dart` / `acp_board_mainline_integration_rpc_test.dart` の期待を維持する）。
  2. UI のカード作成ダイアログ（`validateCardEditorSegregation` または新設の事前検証関数）で、Bot モードかつ `autoStart` ON かつ担当未選択の場合に送信を止め、`ce-validation-warn` に理由を表示する。`ce-assignee` / `ce-autostart` の変更時にも検証を更新する。
  3. `BoardCoordinator.restoreAndReconcile` は復元・照合完了後、**Bot モード**かつ `ActorSessionManager` が接続されている場合に限り、次条件を満たすカードを `enqueueAutoDispatch` する（Mode A は `TaskBoundTurnRunner` 等の明示実行経路を妨げないため自動再投入しない）:
     - `state == ready`
     - `assigneePersonaId != null`
     - `ledger.unmetDependencyCardIds(cardId).isEmpty` かつ `!card.hasConflicts`
     - `eventBus.isCardActive(cardId) == false` かつ `eventBus.isCardQueued(cardId) == false`
     - 破損隔離カード（`diagnosticReason` が `CORRUPTED_CARD_FILE` で始まる）ではない
  4. `paused`（`in_progress` からの復元降格を含む）・`needs_input`・`review`・`blocked`・`conflict`・`failed`・`done` は自動再開しない。
  5. 再起動復元の再 enqueue は冪等であり、同一カードを二重にキューへ入れない。
- **受入条件 / 確認方法 / 証跡区分**:
  - **E1**: `CardCrudService` / `BoardCoordinator.createCard` テストで Bot モード `autoStart: true`・担当 null（依存充足）が `EINVAL: MISSING_ASSIGNEE_PERSONA` かつカード未作成・workspace 未作成であること、Bot モード `autoStart: true`・担当 null・依存未充足が従来どおり `ECONFLICT: UNMET_CARD_DEPENDENCIES` を返すこと、担当ありは従来どおり `ready` 作成＋dispatch されること、Mode A は担当 null でも成功することを検証。
  - **E1**: coordinator 再生成（再起動シミュレーション）→ `restoreAndReconcile` → `waitForIdle` で、`ready`＋担当あり＋依存充足カードが再ディスパッチされ `in_progress` へ進むこと、`paused` / `needs_input` は再開しないこと、二重呼び出しで二重 enqueue しないことを検証。
  - **E1**: UI 静的文字列テストで作成ダイアログの検証関数が `state.botMode` / `ce-autostart` / `ce-assignee` / `MISSING_ASSIGNEE_PERSONA` 相当のメッセージを持つことを確認。
  - **E2**: 実 daemon 起動→ `ready` カード作成→ daemon 再起動→ カードが自動実行へ進むことを HTTP 観測する。
  - **E3**: `card_crud_service.dart` / `board_coordinator.dart` / `board_event_bus_runner.dart` / `05_pane_right_kanban.js` の実装確認。
  - **証跡区分**: `E1, E2, E3`。

---

## REQ-04: `sys_board_get` によるカード本文・受入条件・議論ログの可視化（P1-2）

- **根拠**: 共有ボード報告 課題 4 / QA 追加条件 §4。
- **要求**:
  1. `sys_board_get` を `agent_kanban` のボード syscall として追加する（`sys_board_list` / `sys_board_update` / `sys_board_reorder` と同じ `extendedBoardGuard`、Bot モード Task Phase 限定、Ring 3・consult 拒否、実行中も読める Read-Only）。
  2. 入力: `cardId`（必須・非空文字列）、`discussionLimit`（任意整数、既定 20、1..100。範囲外は `EINVAL: INVALID_DISCUSSION_LIMIT`）。`cardId` 不在は `ENOENT: CARD_NOT_FOUND`。
  3. 出力: トップレベルに `sys_board_list` と同一の全サマリ項目（`cardId`, `title`, `state`, `column`, `sortOrder`, `assigneePersonaId`, `reviewerPersonaId`, `targetWorkspaceDir`, `parentTaskId`, `hasConflicts`, `conflictedFiles`, `diagnosticReason`, `dependsOnCardIds`, `unmetDependencyCardIds`, `integrationStatus`, `integratedCommitId`, `integrationMergeChangeId`, `finalizerCommitId`, `squashedChangeId`, `squashedCommitId`, `workspaceArchived`）に加え、`description`、`acceptanceCriteria`、`discussionLog`（末尾 `discussionLimit` 件、古い順）、`discussionTotalCount`、`discussionTruncated`（`discussionTotalCount > discussionLimit`）、`pendingInput`、`originChatContextId`、`originPersonaId` を返す。
  4. 返却テキストは `SecretRedactor` でマスクする（ハンドラ内で `coordinator.store.redactor` を通し、Kernel `SyscallGate` Stage 8 でも最終マスク）。
  5. `applyIoCap: true`、`cappedTextFields: const ['description', 'acceptanceCriteria', 'discussionLog']` を設定し、Kernel I/O Cap による省略時は `truncated` / `capNotice` 等で明示する（トップレベル項目として設定する）。
  6. 権限: `KanbanSystemService.buildCatalogEntries` で `requiredRight: CapRight.read`、`requiredScope: 'svc:kanban'`、`allowedInGroupChat: true`、`opensPassGateOnMutation: false`。`_withKanbanScope` は `sys_board_list` と `sys_board_get` を `CapRight.read` に再スコープし、その他を `writeCow` とする。表示記述子は `kind: 'read'`、`formatTitle: 'Get board card <cardId>'` 等。
  7. `sys_board_list` はサマリのまま維持し、本文を追加しない。
  8. `kGroupChatHint` や `misc/skills/ao-dev-kanban/SKILL.md`、`docs/feature.md` / `docs/architect.md` に「カード本文・受入条件・議論ログは `sys_board_get` で読める」旨を明記する。
- **受入条件 / 確認方法 / 証跡区分**:
  - **E1**: `sys_board_get` の正常系（本文・受入条件・`discussionLimit` 既定/明示/上限境界、`discussionTotalCount`/`discussionTruncated`）、カード不在、範囲外 `discussionLimit`、秘密マーカーのマスク、`applyIoCap`/`cappedTextFields` 設定、Ring 3 拒否、consult 拒否、非 Bot モード拒否を自動テストで検証。`KanbanSystemService` のカタログ権限が `CapRight.read`、`no_kanban` 非マウント時に `sys_board_get` が `UNKNOWN_SYSCALL` になることも検証。
  - **E1**: ペルソナ向けボード syscall 定義数・スキーマ数・表示記述子数の整合テストを更新（6 → 7 等）。
  - **E2**: 実 daemon のグループチャットまたは Bot セッションで `sys_board_get` を呼び、UI で入力した説明・受入条件・議論ログが取得できることを観測する（あるいは既存の実 daemon E2E テストへ組み込む）。
  - **E3**: `board_syscall_descriptors.dart` / `persona_board_syscalls.dart` / `kanban_system_service.dart`（`kGroupChatHint` を含む） / ドキュメント類の実装確認。
  - **証跡区分**: `E1, E2, E3`。

---

## REQ-05: チャット新規セッション用 daemon RPC とセッション文脈リセット

- **根拠**: 利用者追加要求「kanban app の 1on1/group chat における新しいセッションを開始する手段の追加」。
- **要求**:
  1. `agent_wire` の `AcpMethods` に `chatNewSession = '_fm_agent_os/chat_new_session'` を追加し、`ChatRpcHandlers` にハンドラを登録する。
  2. 入力: `mode`（`'single'` 既定 / `'group'`）、`personaId`（任意）、`agentHomeDir`（任意）、`cwd`（任意）、`sessionId`（Mode A では必須、Bot モードでは任意）。不正な `mode` は `EINVAL`。
  3. **Bot 1on1（`mode: 'single'` + Bot Home あり）**: 担当ペルソナ（未指定は `default`、存在解決は既存 `chat_history` と同様）の `chat:direct:<personaId>` を対象に、実行中セッション（`isPromptActive` または子プロセス実行中）があれば `ECONFLICT: CHAT_PROMPT_ACTIVE` を返し副作用ゼロ。なければ対象アクティブセッションを unregister/dispose し、`SessionSnapshotStore.deleteBySessionKey` でスナップショット削除、`ChatTimelineStore.clearStream` でタイムライン削除、`AcpServer` のセッション登録（`removeSessionEntry`）を除去する（順序は `[D-2120]`: 検証 → セッション破棄 → スナップショット削除 → タイムライン削除 → ACP 登録除去）。返却に `evictedSessionIds`・`deletedSnapshotCount`・`streamContextId` を含める。
  4. **グループ（`mode: 'group'` + Bot Home あり）**: Bot Home 必須（無ければ `EINVAL: GROUP_CHAT_REQUIRES_BOT_HOME`）。`GroupChatOrchestrator.isDiscussionActive(home)` が true なら `ECONFLICT: GROUP_CHAT_ALREADY_ACTIVE` で副作用ゼロ。なければ全ペルソナの `(personaId, 'chat:group')` アクティブセッションを検査・unregister/dispose し、該当スナップショットを全件削除し、`chat:group` タイムラインを削除し、セッション登録を除去する（順序は `[D-2120]` に従う）。
  5. **Mode A 単一（`mode: 'single'` + Bot Home なし）**: `cwd`（または active cwd）と `sessionId` を対象に、当該セッションが実行中なら `ECONFLICT: CHAT_PROMPT_ACTIVE`。なければセッションを unregister/dispose し、スナップショットを削除し、`chat:direct:mode_a` タイムラインを削除し、セッション登録を除去する。返却に `requiresPrimaryReopen: true` を含める（ブリッジが新しい主セッションを `session/new` で開く）。
  6. `ActorSessionManager` に、状態ルート＋コンテキスト ID（単一は persona 指定、グループは全ペルソナ）または sessionId によるリセットメソッドを追加する。`SessionSnapshotStore` にコンテキスト／sessionId 指定削除ヘルパを追加してよい。リセットは冪等（対象が無い場合も成功し 0 件を返す）。
  7. 実行中の判定は副作用前に全対象を検査する。拒否時は履歴・スナップショット・セッション・ファイルを一切変更しない。
- **受入条件 / 確認方法 / 証跡区分**:
  - **E1**: `agent_acp` の実 `AcpServer` + in-memory peer テストで:
    1. Bot 1on1: 履歴・スナップショット作成 → `chat_new_session` → `chat_history` が空、旧スナップショット削除、旧アクティブセッション除去、次回送信で新セッションが開く。
    2. グループ: `chat:group` 履歴と複数ペルソナのスナップショット作成 → リセット → 全削除・空履歴。議論中は `GROUP_CHAT_ALREADY_ACTIVE` で副作用ゼロ。
    3. 実行中 1on1 セッションで `CHAT_PROMPT_ACTIVE`、副作用ゼロ。
    4. Mode A: 主セッション＋`chat:direct:mode_a` リセット → `requiresPrimaryReopen: true`。
    5. 対象が無い状態での再実行が成功（冪等）。
  - **E1**: `agent_drivers` / `agent_runtime` の `SessionSnapshotStore` 削除ヘルパと `ActorSessionManager` リセット単体テスト（既存スナップショット削除・他ペルソナ不干渉・グループ全ペルソナ削除・実行中拒否）。
  - **E3**: `chat_rpc_handlers.dart` / `actor_session_manager.dart` / `session_snapshot_store.dart` / `chat_timeline_store.dart` の実装確認。
  - **証跡区分**: `E1, E3`。

---

## REQ-06: ワークベンチ HTTP API・ブリッジ・Web UI の「新しいセッション」操作

- **根拠**: 利用者追加要求。
- **要求**:
  1. HTTP ルート `POST /api/chat/new_session` を追加する（既存 `/api/chat/*` と同様に CSRF トークン・Origin 検証対象）。本文: `{mode?: 'single'|'group', personaId?: string}`。`mode` 不正は `400`。
  2. `KanbanAcpBridge.newChatSession({mode, personaId})` と `BridgeChatWorkspaceRpcClient.newChatSession` を追加する:
     - Bot 1on1: `_fm_agent_os/chat_new_session` 成功後、`BridgeActorSessionPool` から `(personaId, 'chat:direct:<personaId>')` のマッピングを削除し、次回送信で `session/new` を再発行させる。
     - Bot グループ: 成功後、`chat:group` コンテキストの全アクターセッションをプールから削除し、`isGroupChatActive` を false にする。
     - Mode A 単一: 事前に `BridgeRunQueue` の実行中／キュー済みがあれば `ECONFLICT: CHAT_PROMPT_ACTIVE` を返す。RPC 成功後、新しい主セッションを `session/new`（no explicit context = fresh）で開き直し、`_state.sessionId`・configOptions・actor マップを更新する。返却へ新 `sessionId` を含める。
  3. Web UI:
     - チャットヘッダーに「新しいセッション」ボタン（例: `id="btn-chat-new-session"`）を追加する。グループチャットかつ Mode A（Bot Home 未接続）では無効化／利用不可。
     - クリック時に確認ダイアログ（`window.confirm` 等）を出し、承認時のみ `POST /api/chat/new_session` を呼ぶ。
     - 成功時は対象ストリームの `timelinesByStreamKey`、`streamingBubbleByKey`（`streamKey + '::'` 接頭辞）、対象ペルソナ／グループの作業中表示・発言カウンタ・`groupChatRunning`/`state.activeGroupChat` をクリアし、`refreshActiveChatHistory()` と `scheduleStateOnlyRefresh()` を実行する。失敗時はキャッシュを保持し、`CHAT_PROMPT_ACTIVE` / `GROUP_CHAT_ALREADY_ACTIVE` は「実行中のため新しいセッションを開始できません。先にキャンセルしてください」、その他は reason/message を含むエラーをトースト表示する。
     - Web UI は既存 10 ファイル構成を維持し、新規ファイルを追加しない。生成物 `kanban_ui_assets.dart` は Ring 2 が `embed_web_assets.dart` で再生成する（実装者は手編集しない）。
  4. HTTP エラー写像 `KanbanRpcErrorStatusMapper` に `CHAT_PROMPT_ACTIVE`（409）、`CARD_NOT_READY`（409）を追加し、`MISSING_ASSIGNEE_PERSONA` は `EINVAL` により 400 とする。`CHAT_PROMPT_ACTIVE` は Mode A のブリッジ事前ガードでも同 reason を返す。
- **受入条件 / 確認方法 / 証跡区分**:
  - **E1**: `agent_workbench` サーバーテスト（in-memory peer / loopback HTTP）で:
    1. `POST /api/chat/new_session`（single/group）が成功し、daemon へ `_fm_agent_os/chat_new_session` が正しい `mode` / `personaId` / `agentHomeDir` / `cwd` で送られる。
    2. 成功後にアクターセッションプールが無効化され、次回 `/api/chat/send` が `session/new`（`resume: true`）を再発行する。
    3. Mode A で `session/new` が再発行され `sessionId` が更新される。実行中／キュー済み時は 409 `CHAT_PROMPT_ACTIVE` で RPC 未送信。
    4. グループ実行中エラーが 409 `GROUP_CHAT_ALREADY_ACTIVE` になる。
    5. CSRF なし／不正 Origin が 403、ルート一覧（GET 10 + POST 42 = 52）と CSRF 対象配列が更新されている。
  - **E1**: UI 静的文字列テストで `btn-chat-new-session`、`/api/chat/new_session`、確認処理、`timelinesByStreamKey.delete`、`streamingBubbleByKey` クリア、`groupChatRunning = false`、`state.activeGroupChat = false`、エラー文言、ボタン無効条件を検証。
  - **E2**: `acp_kanban_app` 実起動（または実 daemon HTTP）で 1on1／グループの新規セッション操作を行い、履歴が空になり次発言が新文脈で応答することを観測する。
  - **E3**: `kanban_chat_workspace_routes.dart` / `bridge_chat_workspace_rpc_client.dart` / `bridge_actor_session_pool.dart` / `kanban_acp_bridge.dart` / `04_pane_center_chat.js` / `08_ws_and_init.js` / `index.html` の実装確認。
  - **証跡区分**: `E1, E2, E3`。

---

## REQ-07: 契約同期・純粋性・ドキュメント・スキル同期

- **根拠**: 既存 `E3-1`〜`E3-6` 制約、`kanban_wire_contract_sync_test.dart`、`no_kanban_mount_and_mock_service_test.dart`、`docs/ref_app.md` / `docs/feature.md` / `docs/architect.md`、`misc/skills/ao-dev-kanban/SKILL.md`。
- **要求**:
  1. `KanbanRpcMethods.boardDispatch` と `WorkbenchKanbanMethods.boardDispatch` を追加し、1:1 ワイヤ契約同期テスト（20 methods + 1 notification）を更新する。
  2. `AcpMethods.chatNewSession` 追加に伴い、ACP RPC ルート登録数（56 → 58: `board_dispatch` と `chat_new_session` の +2）と `no_kanban` の非マウント RPC／syscall 一覧（Kanban syscall 6 → 7、Kanban RPC 19 → 20）テストを更新する。
  3. `agent_workbench` のルート数 50 → 52（GET 10 + POST 42）、CSRF 対象ルート配列、エラー写像テストを更新する。
  4. `docs/ref_app.md`（HTTP API 一覧・UI 機能・セッション操作）、`docs/feature.md`（カンバン syscall・チャット）、`docs/architect.md`（Kanban syscall 6 → 7 の記述）、`docs/cheatsheet/`（再利用可能な実測知見）、`misc/skills/ao-dev-kanban/SKILL.md`（`sys_board_get` の利用）を同期する。
  5. `E3-4`（workbench Pure-Wire / URL 禁止 / 10 ファイル）、`E3-5`（バックドア語禁止）、`E3-6`（コア 5 パッケージのカンバン非依存）を維持し、新規コードに禁止語・外部 URL を持ち込まない。
- **受入条件 / 確認方法 / 証跡区分**:
  - **E1**: `dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart` が全合格、`kanban_wire_contract_sync_test.dart`、`acp_rpc_router_and_syscall_catalog_test.dart`、`no_kanban_mount_and_mock_service_test.dart` が合格。
  - **E3**: 対象ドキュメント・スキル・定数ファイルの実内容確認。
  - **証跡区分**: `E1, E3`。

---

## REQ-08: 回帰テスト・結合観測・Web 埋め込み・AOT 再ビルド

- **根拠**: 既存の受入・リリース運用（`mise.toml`、`docs/ref_app.md` §5、`stage3` AOT テスト）。
- **要求**:
  1. `dart analyze` が全 8 パッケージで 0 issues。
  2. 変更パッケージ（最低 `agent_wire`, `agent_drivers`, `agent_runtime`, `agent_kanban`, `agent_acp`, `agent_workbench`）の `dart test` が全合格し、既存回帰を含む。
  3. `dart run packages/agent_workbench/tool/embed_web_assets.dart --check`（または `mise run web:check`）が一致し、`dart run packages/agent_workbench/tool/embed_web_assets.dart`（または `mise run web:embed`）で `kanban_ui_assets.dart` が再生成済み。
  4. 3 AOT バイナリ（`agent_os_daemon.exe`, `acp_cli_client.exe`, `acp_kanban_app.exe`）を `mise run build` で再ビルドし、`stage3_architecture_and_purity_test.dart` の AOT 独立起動・`KANBAN_READY`・E3 検証が合格。
  5. E2 観測: 実 daemon／`acp_kanban_app` で (a) `ready` カード開始、(b) reason 別エラー表示、(c) 1on1／グループ新規セッション、(d) `sys_board_get` による本文取得、を確認する。実行不能な項目は `EX` として理由と代替確認を記録する。
- **受入条件 / 確認方法 / 証跡区分**:
  - **E1**: 上記コマンドの終了コードと要点出力。`dart analyze`、各パッケージ `dart test`、`stage3`。
  - **E2**: 手順・観測結果の記録（HTTP 応答、WS フレーム、UI 操作、スクリーンショットまたはログ）。
  - **E3**: `kanban_ui_assets.dart` の生成一致、AOT `.exe` のサイズ／SHA-256 記録。
  - **証跡区分**: `E1, E2, E3`（E2 不能時は `EX` 記録）。

---

## 検証範囲・対象外・EX 条件

- **検証範囲**: 上記 REQ の E1 自動テスト、E3 実装・文書確認、E2 実操作観測。`dart analyze` は全 8 パッケージ。`web:embed` / `web:check` と AOT 再ビルドは `.agent_os/exec_policy.json` の自動許可外のため Ring 2 が承認付き `sys_exec` で実行する（`env_manifest.md` に明記）。
- **対象外**: 旧履歴のアーカイブ／復元、複数セッション一覧 UI、CLI の新規セッションコマンド、外部 API 連携、性能数値目標の新設。
- **EX 条件**: E2 の実ブラウザ操作が実行環境に無い場合は、実 daemon HTTP/WS 応答と E1 E2E テスト結果を代替証跡とし、未実施範囲（目視 UI レイアウト等）を `EX` として記録する。E1 の未実行・skip を成功扱いしない。
