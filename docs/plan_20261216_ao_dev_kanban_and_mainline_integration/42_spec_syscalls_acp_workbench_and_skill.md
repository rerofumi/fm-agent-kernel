# 詳細仕様書 3: Bot システムコール・ACP RPC・CLI・Workbench Pure-Wire UI・`ao-dev-kanban` スキル完成版仕様

- 親仕様書: `docs/plan_20261216_ao_dev_kanban_and_mainline_integration/40_specification.md`
- 対象設計項目: `[D-1817]`〜`[D-1822]`
- 対象要求項目: `REQ-05`, `REQ-07`, `REQ-08`, `REQ-09`
- 根拠チートシート: `docs/cheatsheet/bot_kanban_workbench_boundaries.md`

---

## 1. Bot システムコール拡張（`[D-1817]`）

対象ファイル: `packages/agent_runtime/lib/src/board/persona_board_syscalls.dart`

> **セキュリティ・権限不変条件**: `groupChatDeniedSyscalls`（`sys_dispatch_card` のグループチャット相談ターン内拒否）およびカード紐付きセッション／リーダセッションの既存の `CapabilityHandle`・`actorId` 認可は一切緩めない。また Bot が `sys_board_update` で `done` カードの状態を巻き戻したり、`board_plan_squash`（人間 `askUser` 専用操作）を直接呼ぶシステムコールは新設しない。

1. **`sys_dispatch_card`**:
   - JSON Schema `properties` にオプショナル引数 `dependsOnCardIds`（`type: 'array'`, `items: {'type': 'string'}`, 説明: 先行して `done` かつ本流統合完了になるまで `backlog` 待機させるカード ID 配列）を追加する。
   - 引数リーダ: `_readOptionalStringList(request.args, 'dependsOnCardIds')` で検証（非文字列要素は `EINVAL: INVALID_ARGS`）。
   - `dependsOnCardIds` が非空かつ `autoStart: true` が同時指定された場合:
     - 指定された全依存先カードが既に「`done` かつ本流統合完了」であれば通常どおり `ready`（自動ディスパッチ）で起票。
     - 未充足の依存先が 1 件でもあれば、`autoStart` を強制的に抑止して `initialState: BoardCardState.backlog` として起票し、レスポンスに `'deferredUntilDependenciesIntegrated': true`, `'unmetDependencyCardIds': unmet` を含めて返す（リーダ Bot が `dependsOnCardIds` 付きで順次 `sys_dispatch_card` した際に不要なエラーで止まらず依存待機キューへ入る設計。明示的に `transitionCard(toState: ready)` した場合は `ECONFLICT: UNMET_CARD_DEPENDENCIES` で拒否）。
2. **`sys_board_update`**:
   - JSON Schema `properties` にオプショナル引数 `dependsOnCardIds`（文字列配列。空配列 `[]` で依存解除、未指定時は変更なし）を追加する。
   - `toState: 'ready'` または `'in_progress'` への遷移要求時に未充足依存がある場合は、`WorkspaceTaskLedger` からの `ECONFLICT: UNMET_CARD_DEPENDENCIES`（`details['unmetDependencyCardIds']` 付き）をそのまま構造化返却する。
3. **`sys_board_list`（および `sys_dispatch_card` / `sys_board_update` の返却カード JSON）**:
   - 各カード要約オブジェクトに以下のフィールドを追加返却する:
     - `dependsOnCardIds` (`List<String>`), `unmetDependencyCardIds` (`List<String>`), `integrationStatus` (`String`), `integratedCommitId` (`String?`), `integrationMergeChangeId` (`String?`), `finalizerCommitId` (`String?`), `squashedChangeId` (`String?`), `squashedCommitId` (`String?`), `workspaceArchived` (`bool`), `conflictedFiles` (`List<String>`).

---

## 2. ACP JSON-RPC `_fm_agent_os/board_*` と通知契約（`[D-1818]`）

対象ファイル:
- `packages/agent_acp/lib/src/acp_server.dart`（RPC ルーティング登録・`board_event` ペイロード拡張）
- `packages/agent_acp/lib/src/server/board_rpc_handlers.dart`（既存 4 ハンドラ拡張＋新規 4 ハンドラ実装）
- `packages/agent_acp/lib/src/server/acp_rpc_params.dart`（`optionalStringList` 等の型安全リーダ補完）

> **ACP `session/update` 純粋契約（`E3-5`）**: カンバン統合・アーカイブ・Squash の全通知は **`_fm_agent_os/board_event`**（およびチャットタイムライン通知 `_fm_agent_os/chat_event`）にのみ流す。標準 `session/update` の `params.update` ルートキーは既存テスト（`acp_server_test.dart`）の `allowedUpdateKeys = {'sessionUpdate', 'content', 'toolCallId', 'title', 'kind', 'status', 'locations', 'used', 'size', 'cost', 'configOptions', 'entries', '_meta'}` を 1 キーたりとも逸脱しない。

### 2.1 既存 RPC 拡張

1. **`_fm_agent_os/board_create`**:
   - リクエスト任意パラメータ `dependsOnCardIds: List<String>` を追加。`autoStart: true` かつ未充足依存がある場合は `throwSyscallRpcError` により `ECONFLICT: UNMET_CARD_DEPENDENCIES` を返す。
2. **`_fm_agent_os/board_batch_create`**:
   - `items[]` の各要素に任意パラメータ `dependsOnCardIds: List<String>`（既存 `cardId` または同一バッチ内 `tempId` を受け付ける）を追加。
3. **`_fm_agent_os/board_update`**:
   - 任意パラメータ `dependsOnCardIds: List<String>`（キー存在時のみ更新、`null` または空配列 `[]` で依存全解除）を追加。
4. **`_fm_agent_os/board_list`**:
   - `cards[]` は `BoardCard.toJson()`（新規 12 属性すべてを含む）に加え、利便性のためサーバー側で計算した `'unmetDependencyCardIds': coordinator.ledger.unmetDependencyCardIds(c.cardId)` を各カード JSON に付与して返す。またルートレスポンスに `'integratingCardCount': coordinator.integratingCardCount` を追加する。

### 2.2 新規 4 RPC メソッド仕様

| JSON-RPC メソッド名 | リクエスト `params` | 処理・認可・エラー契約 | レスポンス `result` |
|---|---|---|---|
| `_fm_agent_os/board_retry_integrate` | `sessionId?`, `cwd?`, `agentHomeDir?`, `cardId` (必須 `String`), `actorId?` (既定 `'user'`) | `coordinator.retryIntegrateCard(cardId: cardId, actorType: BoardActorType.human, actorId: actorId)` を実行。カード未存在は `ENOENT`、未解消コンフリクト残存は `ECONFLICT: CARD_STILL_HAS_CONFLICTS`、非対象状態（`backlog`/`in_progress`/`review` 等）は `ECONFLICT: INVALID_BOARD_TRANSITION`。 | `{'card': updatedCardJson}` |
| `_fm_agent_os/board_archive` | `sessionId?`, `cwd?`, `agentHomeDir?`, `cardId` (必須 `String`), `abandonChange?` (`bool`, 既定 `false`) | `coordinator.archiveCard(cardId, abandonChange: abandonChange)` を実行（`done` カードへの `abandonChange: true` は `EINVAL: CANNOT_ABANDON_INTEGRATED_CHANGE`、未アーカイブ子孫 WS 残存時は `ECONFLICT: HAS_UNARCHIVED_DESCENDANT_WORKSPACES`、実行中セッションありは `EBUSY`）。親祖先連鎖アーカイブも同時実行。 | `{'card': cardJson, 'archivedCardIds': [...], 'alreadyArchived': bool}` |
| `_fm_agent_os/board_delete` | `sessionId?`, `cwd?`, `agentHomeDir?`, `cardId` (必須 `String`), `abandonChange?` (`bool`, `done` カードは強制 `false`、未完了破棄時は既定 `true`) | `coordinator.deleteCard(cardId, abandonChange: effectiveAbandon)` を実行（子カードレコード残存時は既存契約どおり **`ECONFLICT: TASK_HAS_DESCENDANTS`**、他カードの `dependsOnCardIds` から参照中の未完了削除は `ECONFLICT: REFERENCED_BY_DEPENDENT_CARDS`）。削除後に親祖先が 6 条件を満たせば連鎖アーカイブを実行。 | `{'deletedCardId': cardId, 'cascadedArchivedCardIds': [...]}` |
| `_fm_agent_os/board_plan_squash` | `sessionId` (**必須** `String`), `cwd?`, `agentHomeDir?`, `planDir?` (`String`), `cardId?` (`String`), `message?` (`String`) | `session = await host.requireOrReloadSession(params)` でアクティブセッションの `ApprovalGate`（`session/request_permission` 配線済み）と **`AuditLogger`（`session.bootstrap.auditLogger`）** を取得し、`coordinator.squashPlanCommits(planDir: planDir, cardId: cardId, message: message, approvalGate: session.bootstrap.approvalGate, auditLogger: session.bootstrap.auditLogger, sessionId: session.sessionId, pid: session.bootstrap.pcb.pid)` を呼び出す。`planDir` と `cardId` の両方欠落は `invalidParams`、範囲不安全は `ECONFLICT: PLAN_SQUASH_UNSAFE_RANGE`、状態失効は `ECONFLICT: PLAN_SQUASH_STALE_STATE`、承認拒否は `EPERM: APPROVAL_DENIED`。 | `{'planDir': normPlanDir, 'squashedChangeId': ..., 'squashedCommitId': ..., 'squashedCardIds': [...], 'opId': ...}` |

### 2.3 `_fm_agent_os/board_event` 通知 `kind` 拡張

既存の `card_created` / `card_updated` / `card_reordered` / `card_transitioned` / `card_deleted` / `card_budget_warning` に加え、以下の `kind` を同一スキーマ（`kind`, `cardId`, `state`, `card`, `message`, `timestampUtc`）で配信する:
- `card_integration_started`, `card_integrated`, `card_integration_failed`, `card_workspace_archived`, `plan_squashed`

---

## 3. `acp_cli_client` `/kanban` サブコマンド拡張（`[D-1819]`）

対象ファイル: `packages/agent_acp/lib/src/cli/cli_kanban_and_board_commands.dart`

1. **既存サブコマンド拡張**:
   - `/kanban create <title> [...既存フラグ...] [--depends-on <id1,id2>]`
   - `/kanban update <cardId> [...既存フラグ...] [--depends-on <id1,id2|none>]`（`none` 指定時は空配列 `[]` を送信して依存解除）
   - `/kanban list` / `/kanban show <cardId>`:
     - 各カードの `integrationStatus`（例: `[integrated:a1b2c3d4]`, `[conflict]`, `[archived]`）および未充足／設定済み `dependsOn`（例: `deps=[WP-1,WP-2]`）を整形出力する。
2. **新規サブコマンド**:
   - `/kanban integrate <cardId>` → `_fm_agent_os/board_retry_integrate` を呼び出し、結果状態と `integratedCommitId`（または競合エラー）を表示。
   - `/kanban archive <cardId>` → `_fm_agent_os/board_archive` を呼び出し、回収された `archivedCardIds` を表示。
   - `/kanban delete <cardId> [--keep-change]` → `_fm_agent_os/board_delete` を呼び出し、削除完了を表示。
   - `/kanban plan-squash <planDirOrCardId> [--message "<msg>"]` → `_fm_agent_os/board_plan_squash` を呼び出す（CLI の標準 `session/request_permission` プロンプトが自動的に人間へ `[y/n]` 承認を尋ねる）。

---

## 4. `agent_workbench` Pure-Wire ブリッジ・REST・3 ペイン Web UI 拡張（`[D-1820]`）

対象ファイル:
- `packages/agent_workbench/lib/src/kanban_acp_bridge.dart`（自動承認 `permission_auto_approved` イベントの `'autoApproved': true` 付与）
- `packages/agent_workbench/lib/src/kanban_acp_bridge_renewal.dart`
- `packages/agent_workbench/lib/src/kanban_server.dart`
- `packages/agent_workbench/web/index.html`
- `packages/agent_workbench/web/styles.css`
- `packages/agent_workbench/web/js/01_state_and_api.js`
- `packages/agent_workbench/web/js/05_pane_right_kanban.js`
- `packages/agent_workbench/web/js/08_ws_and_init.js`
- `packages/agent_workbench/lib/src/kanban_ui_assets.dart`（`dart run tool/embed_web_assets.dart` で再生成、ハッシュ同期必須）

> **Pure-Wire & セキュリティ厳守制約（`E3-1`, `E3-3`, `E3-4`）**:
> - `packages/agent_workbench/pubspec.yaml` および `lib/` 配下に `agent_domain` / `agent_kernel` / `agent_drivers` / `agent_runtime` / `agent_acp` への依存を一切追加しない（純粋 `Map<String, dynamic>` のみで中継）。
> - `web/` 配下および生成後 `kanban_ui_assets.dart` に `http://`・`https://` 文字列を 1 件も含めない（コメント内 URL も禁止）。
> - DOM 構築はすべて `document.createElement` + `textContent` で行い、`innerHTML` への未サニタイズ文字列展開を禁止する。
> - 全新規 POST エンドポイントに既存の `KanbanCsrfGuard`（**`X-CSRF-Token`** + `Origin`/`Host` 検証）を適用する。

### 4.1 ブリッジ（`KanbanAcpBridge` / `KanbanAcpBridgeRenewalOps`）と HTTP REST エンドポイント（`KanbanServer`）

1. **既存エンドポイント透過拡張および自動承認イベント監査フラグ整合**:
   - `POST /api/board/create`, `POST /api/board/batch_create`, `POST /api/board/update`: リクエスト JSON 内の `dependsOnCardIds`（および `items[].dependsOnCardIds`）を検証・透過して ACP RPC へ転送する。
   - `kanban_acp_bridge.dart` の `session/request_permission` 自動応答パス（`_permissionPolicy` が `allow_once` / `allow_always` / `reject_once` のときに即時発火する `'type': 'permission_auto_approved'` イベント、現行 L2088）にも、保留ドレイン時（L1880）と一貫して **`'autoApproved': true`** フィールドを明示付与する（`REQ-05` AC3 の `autoApproved: true` 監査記録契約を完結）。
2. **新規 POST エンドポイント（すべて `KanbanCsrfGuard` 必須）**:
   | HTTP ルート | ブリッジメソッド | 転送先 ACP RPC | HTTP エラーマッピング（`_sendRpcError`） |
   |---|---|---|---|
   | `POST /api/board/retry_integrate` | `boardRetryIntegrate({required String cardId})` | `_fm_agent_os/board_retry_integrate` | `ENOENT`→`404`, `ECONFLICT` (`CARD_STILL_HAS_CONFLICTS` 等)→`409`, `EINVAL`→`400` |
   | `POST /api/board/archive` | `boardArchive({required String cardId, bool abandonChange = false})` | `_fm_agent_os/board_archive` | `ENOENT`→`404`, `ECONFLICT` / `EBUSY`→`409`, `EINVAL`→`400` |
   | `POST /api/board/delete` | `boardDelete({required String cardId, bool? abandonChange})` | `_fm_agent_os/board_delete` | `ENOENT`→`404`, `ECONFLICT`→`409`, `EINVAL`→`400` |
   | `POST /api/board/plan_squash` | `boardPlanSquash({String? planDir, String? cardId, String? message})` | `_fm_agent_os/board_plan_squash`（`sessionId: _sessionId` 必須付与） | `EPERM` (`APPROVAL_DENIED`)→`403`, `ECONFLICT` (`PLAN_SQUASH_UNSAFE_RANGE` / `PLAN_SQUASH_STALE_STATE`)→`409`, `ENOENT`→`404` |
   - ※ `_sendRpcError` の HTTP ステータス判定で `reason == 'UNMET_CARD_DEPENDENCIES' || reason == 'PLAN_SQUASH_UNSAFE_RANGE' || reason == 'PLAN_SQUASH_STALE_STATE' || reason == 'CARD_STILL_HAS_CONFLICTS' || reason == 'HAS_UNARCHIVED_DESCENDANT_WORKSPACES'`（または `code == 'ECONFLICT'` 全般）は `409 Conflict`、`code == 'EPERM'` は `403 Forbidden` を返す（`data` 内の `unmetDependencyCardIds` / `unrelatedCommits` / `conflictedFiles` をレスポンス JSON に保持）。

### 4.2 カンバン Web UI（`01_state_and_api.js`, `05_pane_right_kanban.js`, `08_ws_and_init.js`）

1. **カード作成・編集モーダル & タスク分解プレビュー**:
   - 「先行依存カード (`dependsOnCardIds`)」マルチセレクト UI（現在のボード上の他カード［自身を除く］をチェックボックスリストで選択可能、分解プレビュー各行でも先行ステップへの依存選択・表示が可能）を追加。
2. **カンバンカードタイル上のバッジ表示**:
   - `backlog` カードで `unmetDependencyCardIds.length > 0` の場合: **`⏳ 依存待機 (N)`** バッジとツールチップ（待機中の先行カード ID 一覧）を表示し、`ready` 列へのドラッグ移動時に `409 UNMET_CARD_DEPENDENCIES` が返った場合は未完了依存カード名をトースト／バナーで明示する。
   - 本流統合・WS 状態バッジ:
     - `integrating`: `🔄 本流統合中`
     - `integrated`: `✅ 本流統合済 (<shortCommitId>)`（`squashedCommitId` がある場合は `📦 Squash済 (<shortSquashedId>)`）
     - `skipped_empty`: `⚪ 変更なし統合完`
     - `conflict`: `⚠️ 本流競合 (<conflictedFiles.length>件)`
     - `failed`: `❌ 統合失敗`
     - `workspaceArchived == true`: `🗄 WS回収済`
3. **カード詳細ドロワー／モーダルの操作ボタン**:
   - **`[本流へ再統合]` ボタン**: `(state === 'done' && integrationStatus !== 'integrated' && integrationStatus !== 'skipped_empty') || ((state === 'conflict' || state === 'needs_input' || state === 'blocked') && (integrationStatus === 'conflict' || integrationStatus === 'failed' || diagnosticReason === 'MAINLINE_MERGE_CONFLICT' || diagnosticReason === 'MAINLINE_WORKING_COPY_CONFLICT' || diagnosticReason === 'MAINLINE_INTEGRATION_FAILED' || diagnosticReason === 'PLAN_FINALIZER_FAILED' || diagnosticReason === 'INTEGRATION_INTERRUPTED_ON_RESTART'))` のときに表示し、`POST /api/board/retry_integrate` を呼ぶ（未承認の通常 `conflict` / `blocked` カードでは非表示となり SoD 境界と一致する）。
   - **`[WSアーカイブ]` ボタン**: `state === 'done' && !workspaceArchived` のときに表示し、`POST /api/board/archive` を呼ぶ。
   - **`[カード削除]` ボタン**: 確認ダイアログ後に `POST /api/board/delete` を呼ぶ。
   - **`[プラン一括 Squash]` ボタン**: カードの `acceptanceCriteria` / `description` 先頭に `Plan: <dir> | Kind: acceptance` があり、`state === 'done' && integrationStatus === 'integrated' && !squashedCommitId` のときに表示する。クリック時に任意コミットメッセージ入力欄付き確認を出し、`POST /api/board/plan_squash` を呼ぶ（既存の WebSocket `permission_request` モーダルが自動的にポップアップし、差分プレビューを確認して `[Approve]` / `[Reject]` できる！）。
4. **WebSocket イベント同期（`08_ws_and_init.js`）**:
   - `board_event` の新規 `kind`（`card_integration_started`, `card_integrated`, `card_integration_failed`, `card_workspace_archived`, `plan_squashed`）受信時にカード一覧ステートを即時差分更新・再描画する。

---

## 5. `misc/skills/ao-dev-kanban/` 3 ファイル完成版改訂仕様（`[D-1821]`）

> **変更境界（`REQ-08`）**: 実在する上流汎用 7 スキル **`misc/skills/ao-dev-{framework,plan,implement,explorer,reviewer,worker,acceptance}/`** は **1 バイトも変更しない（`jj diff` / `git diff` 0 行）**。改訂対象は `misc/skills/ao-dev-kanban/` 配下の 3 ファイルのみとする。

### 5.1 `misc/skills/ao-dev-kanban/SKILL.md` 改訂内容

1. **Frontmatter 維持**:
   - `name: ao-dev-kanban`、`metadata.required_capabilities: [read, vcsRead]`、および `read_file` での `/workspace/misc/skills/ao-dev-kanban/...` フォールバック手順はそのまま維持する。
2. **旧暫定措置の完全除去**:
   - `REQ-08` AC1 の禁止フレーズ（`ランタイム側の自動本流マージ（Phase 2 拡張）が未実装の場合`、`機能拡張待ち`、`暫定措置`、`手動統合待ちエスカレーション`、`ws-card-* の自動削除が未実装` 等）を全文から **0 件** にする。
3. **完成版標準プロトコルへの書き換え**:
   - **§1 / §2（役割と隔離 WS 原則）**: 各カードは `ws-card-<cardId>` で実行され、`review -> done` 承認直後に `BoardMainlineIntegrator` が `jj new` ベースで本流へ自動マージ（中間 `empty` 自動掃除）し、完了条件充足後に `ws-card-<cardId>` を `abandonChange: false` で自動アーカイブすることを明記。
   - **§3（カード起票と `dependsOnCardIds` 自動連鎖）**:
     - `Plan` カード完了後、リーダ（または人間）は `WP-1..N` と `Acceptance` カードを `dependsOnCardIds` 付きで **一括起票可能**（`sys_dispatch_card(dependsOnCardIds: [...])` または `board_batch_create`）。
     - 独立 WP 同士は並列 `ready`、依存 WP と `Acceptance`（全 WP ID を `dependsOnCardIds` に指定）は `backlog` で待機し、先行カードが `done` かつ本流統合完了になった瞬間にランタイムが自動で `backlog -> ready` 昇格＋未着手ルート WS を最新確定本流へ自動 `rebase` して起動することを明記（人間やリーダによる手動玉突き起票ループは不要）。
   - **§4（`progress/<CARD_ID>.md` 分離と `Kind: acceptance` クローズ契約）**:
     - WP カードは引き続き `progress/<CARD_ID>.md` のみを書き、`90_status.md` を直接編集しない（並列 WP 間の競合ゼロ保証）。
     - `Acceptance` カード（先頭ヘッダ `Plan: docs/plan_<YYYYMMDD>_<topic> | Kind: acceptance` 必須）の担当エージェントは、全 WP の `progress/*.md` 検証と全 `今回実装` REQ の独立検証を行い、`90_status.md` を **`state: accepting`**（各 REQ の `Acceptance: pass` および `対象 changeId` 転記まで）に更新して `review` へ提出する（**`Acceptance` カード内で `state: done` や `docs/plan_index.md` を手動確定してはならない**）。
     - `Acceptance` カードが `done` 承認され本流マージされた直後、ランタイムの `PlanStatusMainlineFinalizer` が決定論的に全 `changeId` 本流到達と全 `今回実装` REQ `pass` を検証し、本流上で `90_status.md`（`state: done`＋本流統合状態 6 項目）と `docs/plan_index.md`（`state: done`, `completed` 日付）を専用コミットで原子的クローズすることを明記。
   - **§5（コンフリクト隔離 B-1 と解消手順・任意のプラン一括 Squash）**:
     - 本流マージ競合時は本流が無傷保護され、カードが自動で `done -> conflict`（`ws-card-<cardId>` 内にのみコンフリクトマーカー展開）へ遷移すること、および担当ペルソナ再実行（`conflict -> in_progress -> review -> done`）または解消後の `board_retry_integrate` で 1a FF 統合される手順を明記。
     - 本流に人間の未確定編集 `@` があり単独衝突した場合は `done -> needs_input`（`MAINLINE_WORKING_COPY_CONFLICT`）となるため、人間が `@` を整理後に `[本流へ再統合]` を押す手順を明記。
     - プラン完了後、履歴を 1 コミットにまとめたい場合は Workbench の `[プラン一括 Squash]` または `/kanban plan-squash`（人間 `ApprovalGate` 承認付き）を利用できる旨を案内。

### 5.2 `references/templates_plan.md` 改訂内容

- `Plan` カード・`WP` カード・`Acceptance` カード・`Replan` カードの 4 テンプレートすべてで、先頭 1 行目の機械可読ヘッダ `Plan: docs/plan_<YYYYMMDD>_<topic> | Kind: <plan|wp|acceptance|replan>` を必須規約として明示。
- `WP` / `Acceptance` 起票例に `dependsOnCardIds` の指定例（例: `WP-2` に `dependsOnCardIds: ["card-wp1"]`、`Acceptance` に `dependsOnCardIds: ["card-wp1", "card-wp2"]`）を追加。
- `Acceptance` カードテンプレート内の旧「手動本流マージ待機／`state: done` 手動クローズ暫定措置」記述を削除し、「`90_status.md` を `state: accepting` に更新して `review` へ提出すること（`done` 承認後に `PlanStatusMainlineFinalizer` が本流上で `state: done` と `docs/plan_index.md` を自動確定する）」へ統一。

### 5.3 `references/templates_receipt_90.md` 改訂内容

- 先頭の `> **用語分離と本改訂の位置づけ（暫定措置）**:` バナー段落および表・手順内の未実装／暫定措置記述を完全削除し、代わりに完成版ライフサイクル説明（先頭メタデータは箇条書き無しの `state: ready` → `Acceptance` カードは `state: accepting` まで記入 → 本流マージ直後に `PlanStatusMainlineFinalizer` が **`state: done`**・本流統合状態 6 項目・`docs/plan_index.md` を自動確定 → 任意で人間承認付き `board_plan_squash` により `squashedChangeId` へ 1 コミット圧縮可能）を記載する。
- `## REQの実装・受け入れ` テーブルの先頭列ヘッダ `| ID | Requirement summary | 対象設計ID | 状態 | ... | Acceptance |` および `## 本流統合状態（6 項目必須・state: accepting → state: done の確定記録）` セクションの太字＋バッククォート 6 項目キーを、`42_spec_runtime_integrator_deps_and_finalizer.md` §3.2（`[D-1814]` `PlanStatusMainlineFinalizer`）および §4（`[D-1815]` `statusMdUpdater`）と 1 文字単位で完全一致させる:
  - ``- **統合状態**: `統合済み` ``（初期 `未統合` → `Acceptance` 提出時 `待ち` → Finalizer 確定時 `統合済み`）
  - ``- **対象 `changeId`**: `<カンマ区切り changeId 一覧>` ``
  - ``- **確定 `commitId`**: `<確定 40 文字 commitId（一括 Squash 後は change_id:<squashedChangeId>）>` ``
  - ``- **統合手段**: `BoardMainlineIntegrator (jj new + PlanStatusMainlineFinalizer)` ``（一括 Squash 後は `` `Plan Squash (1確定コミット圧縮: squashedChangeId=<squashedChangeId>)` ``）
  - ``- **統合者**: `system:auto_integrator` ``
  - ``- **統合後検証結果**: `全対象changeId本流到達: OK / 全今回実装REQ pass: OK / hasConflicts=false: OK` ``

---

## 6. パッケージ境界・後方互換・AOT E2E 検証契約（`[D-1822]`）

1. **アーキテクチャ純粋性（`E3` 静的検査）**:
   - `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（既存 7 パッケージ DAG 境界・`JjCliRunner` 以外の `jj` 起動禁止・`JjDriver` 単一 `_mutex` 検査）および `packages/agent_workbench/test/`（エンジン型 import 0 件・`https?://` 0 件・`embed_web_assets.dart` 同期検査・`X-CSRF-Token` 拒否検査・`session/update` ルートキー純粋性検査）が全件グリーンであること。
2. **スキル監査検証（`REQ-08` `E3`）**:
   - `misc/skills/ao-dev-kanban/` 3 ファイルに暫定・未実装ワードが 0 件であること、Frontmatter パースが通り参照リンク切れが 0 件であること、上流 7 スキル `misc/skills/ao-dev-{framework,plan,implement,explorer,reviewer,worker,acceptance}/` との `jj diff` / `git diff` が 0 行であること。
3. **単体 AOT 3 バイナリ＋クリーン `PATH` ラウンドトリップ検証（`REQ-07`, `REQ-09` `E2`）**:
   - `mise.toml` の実バイナリ定義どおり **`build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`** を `dart compile exe` で再ビルドし、Dart SDK / Flutter SDK / Pub キャッシュを `PATH` から除外（`jj` と OS 標準パスのみ）した一時環境＋一時 Colocated Jujutsu リポジトリ＋一時 Bot Home で起動する。
   - Workbench REST API（`X-CSRF-Token` 付き）経由で `Plan -> (WP-1, WP-2) -> Acceptance` を `dependsOnCardIds` 付きで一括起票し、以下を一気通貫で実測検証する:
     1. 未充足依存カードの `ready` 遷移が `409 UNMET_CARD_DEPENDENCIES` で拒否されること。
     2. `Plan` の `done`＆本流統合後に `WP-1`, `WP-2` が自動 `ready` 昇格し最新本流ベース上で並列完了・2 親マージ統合（中間 `empty` 0 件）されること。
     3. 全 WP 統合後に `Acceptance` が自動 `ready` 昇格・最新本流追従し、`done` 到達後に `PlanStatusMainlineFinalizer` が本流上で `90_status.md`（`state: done`）と `docs/plan_index.md`（`done`）を確定し、全カードの `ws-card-*` が自動アーカイブ（`jj workspace list` が `default` のみ）されること。
     4. `POST /api/board/plan_squash` 呼び出しで WebSocket `permission_request` が発火し、承認応答後にプラン全コミットが `<C_base>` 上の単一コミットへ圧縮され、本流 `@` が圧縮コミット直上に維持され、アーカイブ／Squash 完了後のカードに対しても `POST /api/diff` が正常に差分を返却すること。
     5. デーモン再起動後に **`GET /api/state`** でアーカイブ済み `done` カードが `blocked` 降格せず `workspaceArchived: true`・`squashedCommitId` 付きで完全復元されること。
