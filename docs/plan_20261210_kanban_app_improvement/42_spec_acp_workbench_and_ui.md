# 42_spec_acp_workbench_and_ui.md — 詳細仕様③：ACP RPC・`KanbanAcpBridge`・REST/WS API・3 ペイン Web UI・Pure-Wire 契約（`D-1513` 〜 `D-1519`）

- **親設計書**: [40_specification.md](./40_specification.md)
- **対象要求 ID**: `REQ-01`, `REQ-02`, `REQ-03`, `REQ-04`, `REQ-05`, `REQ-06`, `REQ-07`, `REQ-08`
- **主対象パッケージ**: `packages/agent_acp`, `packages/agent_workbench`

---

## 1. ACP 標準／拡張 RPC・イベント通知契約

### D-1513: ACP RPC 拡張（1on1 セッションモデル解除・実行上限 `runtime_settings_get/set`・`cwd` 付き `persona_list`・継続 `board_answer_input`・手動 `board_run_review`・`session/update._meta` ツール名付与）

- **対応 REQ**: `REQ-02`, `REQ-03`, `REQ-04`, `REQ-05`, `REQ-06`, `REQ-07`, `REQ-08`（技術制約 `A-04`）
- **変更対象ファイル**:
  - `packages/agent_acp/lib/src/server/acp_rpc_params.dart`（`AcpServerConfig.kanbanMaxStepsPerTurn` および `AcpServerHost` 抽象メソッド定義：`resolveActiveWorkspaceCwd`, `getRuntimeSettingsJson`, `updateRuntimeSettings`）
  - `packages/agent_acp/lib/src/acp_server.dart`
  - `packages/agent_acp/lib/src/acp_event_mapper.dart`
  - `packages/agent_acp/lib/src/server/session_rpc_handlers.dart`
  - `packages/agent_acp/lib/src/server/context_growth_rpc_handlers.dart`
  - `packages/agent_acp/lib/src/server/board_rpc_handlers.dart`

#### 1.1 `session/set_config_option`（`configId: 'model'`）の `'default'` 自動リセット対応

- `SessionRpcHandlers.onSetConfigOption`（`configId == 'model'`）において、`value == 'default'`（または `'__auto__'`）を受け付けた場合:
  - `session.bootstrap.modelResolver.clearSessionModel()`（[D-1501]）を呼び出し、`session.ensureModelInOptions(session.bootstrap.modelResolver.effectiveModelString())` を同期する。
  - 既存の `reasoning_effort` リセットと同様、`session.bootstrap.executionRoots.isBotMode || session.managed.isSuspended` のときのみ `actorManager.saveSessionSnapshot(session.managed)` を実行する（Mode A 非サスペンド時に `.agent_os/sessions/` を生成しない既存契約を維持）。
  - 戻り値のルートキー集合は ACP 標準互換のため `{'configOptions'}` のみを維持する。

#### 1.2 チャット／カンバン分離ループ上限 RPC と `_fm_agent_os/status` 拡張

1. **`_fm_agent_os/runtime_settings_get`**:
   - リクエスト: `{"sessionId"?: string}`
   - レスポンス:
     ```json
     {
       "chatMaxStepsPerTurn": 64,
       "kanbanMaxStepsPerTurn": 200,
       "minAllowedStepsPerTurn": 1,
       "maxAllowedStepsPerTurn": 1000,
       "explicitMaxSyscallsPerTurn": null,
       "cliExplicitModel": null,
       "startupFallbackModel": null,
       "defaultModelId": "local-ollama/gemma4:12b"
     }
     ```
2. **`_fm_agent_os/runtime_settings_set`**:
   - リクエスト: `{"sessionId"?: string, "chatMaxStepsPerTurn"?: int, "kanbanMaxStepsPerTurn"?: int}`（少なくとも一方必須）
   - バリデーション（[D-1505]）: 非整数・`1..1000` 範囲外・両方未指定は JSON-RPC `-32602`（`data: {'code': 'EINVAL', 'reason': 'INVALID_MAX_STEPS'}`）で拒否し、変更前の値を一切破壊しない。
   - 成功時: `AcpServer` 上の `_chatMaxStepsPerTurn` / `_kanbanMaxStepsPerTurn` を更新し、全常駐 `ManagedActorSession` の `pcb.quota.maxSyscallCountPerTurn` を即時再計算・同期した上で `runtime_settings_get` と同一スキーマを返す。
3. **`_fm_agent_os/status` の拡張**:
   - 既存応答に `"runtimeSettings"`（`host.getRuntimeSettingsJson()` による上記オブジェクト）、Mode A セッション用の `"primarySessionModel": {"effectiveModel": string, "selectedLayer": string, "sessionSelectedModel": string?}`（`selectedLayer` は `ModelResolutionLayer.wireValue` 実在値 `'session_selected'` / `'cli_explicit_model'` / `'startup_fallback_model'` / `'default_model'`）、および `"board": {"activeCardIds": [...], "activeReviewCardIds": [...]}`（[D-1511]）を含める。
   - `SessionRpcHandlers` / `ContextGrowthRpcHandlers` は具象 `AcpServer` ではなく `AcpServerHost`（`acp_rpc_params.dart`）経由で `host.getRuntimeSettingsJson()`、`host.updateRuntimeSettings(...)`、`host.resolveActiveWorkspaceCwd(params)` を呼び出す。

#### 1.3 `_fm_agent_os/persona_list`・`board_answer_input`・`board_run_review`

1. **`_fm_agent_os/persona_list`**:
   - 任意パラメータ `"cwd": string` を受け付け（省略時は `sessionId` のワークスペースルート）、`actorManager`＋`SessionSnapshotStore` から各プロファイルの `chat:direct:<personaId>` の `sessionSelectedModel` を収集して `PersonaInspectionService.listPersonas`（[D-1504]）へ渡す。
2. **`_fm_agent_os/board_answer_input`**:
   - 任意パラメータ `"continueRun": bool`（既定 `false`）を追加し、`BoardCoordinator.answerCardInput(..., continueRun: continueRun)`（[D-1508]）へ転送する。`ECONFLICT` は構造化 `data: {'code': 'ECONFLICT', 'reason': ...}` 付きエラーとして返す。
3. **`_fm_agent_os/board_run_review`（新設）**:
   - リクエスト: `{"sessionId"?: string, "cwd"?: string, "agentHomeDir"?: string, "cardId": string, "reviewerPersonaId"?: string, "wait"?: bool}`
   - `BoardCoordinator.triggerCardReview`（[D-1511]）を呼び出し、`{"ok": true, "card": card.toJson(), "waited": wait}` を返す。

#### 1.4 `session/update` の ACP ルートキー純度維持とツール名メタデータ（`A-04`）

- `acp_server_test.dart` 等の `allowedUpdateKeys` 制約を厳守するため、`session/update` の `params.update` ルート直下には **独自キーを一切追加しない**。
- `AcpEventMapper`（`acp_event_mapper.dart`）が `tool_call` および `tool_call_update` を送出する際、既存の `update['_meta']['fm_agent_os/actor']`（`{personaId, contextId, runPhase}`）と同じ `_meta` マップ内に以下を追加する:
  ```json
  "_meta": {
    "fm_agent_os/actor": {
      "personaId": "architect",
      "contextId": "chat:group",
      "runPhase": "task"
    },
    "fm_agent_os/tool": {
      "syscallName": "sys_spawn",
      "isSubprocess": true
    }
  }
  ```
  （`isSubprocess` は `syscallName == 'sys_spawn' || syscallName == 'sys_wait'` のとき `true`）。

---

## 2. `KanbanAcpBridge` の動的自動承認・1on1 モデル制御・状態集約

### D-1514: `KanbanAcpBridge` の動的自動承認ポリシー切替（`allow_once` 応答による `ApprovalGate` キャッシュ非汚染・保留中 `_pendingPermissions` 即時一括解消・自動承認ログ通知）と `chat:direct:<personaId>` 対象 `setModel`／リセット

- **対応 REQ**: `REQ-01`, `REQ-02`, `REQ-03`, `REQ-08`（技術制約 `A-01`, `A-03`）
- **変更対象ファイル**:
  - `packages/agent_workbench/lib/src/kanban_acp_bridge.dart`
  - `packages/agent_workbench/lib/src/kanban_acp_bridge_renewal.dart`

#### 2.1 自動承認スイッチと Ring 0 `ApprovalGate` キャッシュ非汚染保証（`A-01`）

1. **可変ポリシー状態**:
   - `KanbanAcpBridge` の `final String permissionPolicy` を内部可変 `_permissionPolicy` に変更し、`String get permissionPolicy => _permissionPolicy;` および `bool get autoApproveEnabled => _permissionPolicy == 'allow_once' || _permissionPolicy == 'allow_always';` を公開する。
   - 初期値は CLI `--permission-policy` をそのまま反映する（`interactive` / `reject_once` なら `autoApproveEnabled == false`、`allow_once` / `allow_always` なら `true`）。
2. **動的切替メソッド `setPermissionPolicy({bool? autoApprove, String? policy})`**:
   - バリデーション:
     - `autoApprove == null && policy == null`、または `policy` が `{'interactive', 'allow_once', 'allow_always', 'reject_once'}` 以外の場合は `FormatException`（HTTP `400`）を送出し、現在値を一切変更しない。
   - 遷移ルール:
     - `autoApprove == true`（または `policy == 'allow_once'`）のとき: **`_permissionPolicy = 'allow_once'`** に設定する。**決して `'allow_always'` には設定しない**（Ring 0 `ApprovalGate` の `_allowAlwaysByPid` セッション恒久キャッシュを汚染させず、後で OFF に戻した直後の次回ツール呼び出しから確実に手動承認バナーを復活させるため）。
     - `autoApprove == false`（または `policy == 'interactive'`）のとき: **`_permissionPolicy = 'interactive'`** に設定する。
   - **保留中 `_pendingPermissions` の即時一括解消**:
     - `autoApproveEnabled` が `true` になった瞬間、現在 `_pendingPermissions` に溜まっている全エントリを取り出してクリアし、各 `pending.completer` を `{'outcome': {'outcome': 'selected', 'optionId': 'allow_once'}}` で即座に `complete` し、各件について WebSocket イベント `permission_resolved`（`optionId: 'allow_once'`, `autoApproved: true`, `requestId`, `taskId`, `personaId`, `contextId`, `toolCall`）を発火する。
   - 設定更新イベント `permission_policy_updated`（`{'type': 'permission_policy_updated', 'permissionPolicy': _permissionPolicy, 'autoApprove': autoApproveEnabled, 'resolvedCount': drainedCount}`）を WebSocket 全接続クライアントへブロードキャストする。
3. **自動承認 ON 中に到着した新規 `session/request_permission` のログ記録**:
   - `_handleIncomingRequest('session/request_permission')` で `_permissionPolicy != 'interactive'` の場合、即座に応答を返す前に WebSocket イベント `permission_auto_approved`（`sessionId`, `taskId`, `personaId`, `contextId`, `optionId: effectiveOption`, `toolCall`）を `_emitEvent` で送出し、Web UI の `ログ / プロセス` タブに自動承認履歴を記録する。

#### 2.2 1on1 チャットセッションへの正確な `setModel` 適用と「自動」リセット（`A-03`）

- `KanbanAcpBridge.setModel({String? taskId, String? personaId, String? contextId, String? model, bool resetToAuto = false})` を拡張する:
  1. **`taskId` 指定時（カード個別モデル更新）**:
     - `resetToAuto || model == null || model.trim().isEmpty || model == 'default'` の場合は `assignedModel: null` でカードをクリア更新し、非空モデル指定時は該当カードの `assignedModel` を更新する。
  2. **`taskId` 未指定時（1on1 チャットのモデル設定／解除）**:
     - 対象 ACP `sessionId` の解決:
       - **Bot Mode (`isBotMode == true`)**: `targetPersona = (personaId != null && personaId.trim().isNotEmpty) ? personaId.trim() : 'default'`、`targetContext = (contextId != null && contextId.trim().isNotEmpty) ? contextId.trim() : 'chat:direct:$targetPersona'` とし、`await ensureActorSession(personaId: targetPersona, contextId: targetContext)` で **実際の 1on1 チャットセッション** の `sessionId` を取得する（未使用のプライマリ `default::chat:main` ではない）。
       - **Mode A (`isBotMode == false`)**: プライマリ `_requireSessionId()`（`mode_a::chat:direct:mode_a`）を対象とする。
     - `wireValue = (resetToAuto || model == null || model.trim().isEmpty || model == 'default' || model == '__auto__') ? 'default' : model.trim()` を `session/set_config_option`（`sessionId: targetSid, configId: 'model', value: wireValue`）で送信する。
     - WebSocket イベント `model_changed`（`personaId`, `contextId`, `model: wireValue == 'default' ? null : wireValue`, `resetToAuto: wireValue == 'default'`）を発火する。

#### 2.3 `KanbanAcpBridge.getState()` スナップショット拡張と `_isGroupChatActive` リセット整合

- `GET /api/state` および WebSocket 初回 `snapshot` に以下を追加する:
  - `'permissionPolicy': _permissionPolicy`
  - `'autoApprove': autoApproveEnabled`
  - `'runtimeSettings': _cachedRuntimeSettings`（`chatMaxStepsPerTurn`, `kanbanMaxStepsPerTurn`, `cliExplicitModel`, `startupFallbackModel`, `defaultModelId`）
  - `'session'` 内に `'sessionSelectedModel'` と `'modelResolutionLayer'`（Mode A 1on1 表示用、実在 `ModelResolutionLayer.wireValue`）
  - `listPersonas()` 呼び出し時に `'cwd': cwd` を必ず付与する。
- **`_handleIncomingNotification`（`kanban_acp_bridge.dart` L1997–2005）のグループチャット稼働フラグリセット**:
  - `GroupChatOrchestrator` はラウンド終了時に `eventKind: 'speaking_state', personaId: null, activity: 'idle', streamContextId: 'chat:group'` を送出する。
  - したがって `_fm_agent_os/chat_event` 受信時は `final streamCtx = (params['streamContextId'] ?? params['contextId']) as String?;` および `final activity = (params['activity'] ?? params['state']) as String?;` を読み取り、`eventKind == 'group_round_finished'` または `(eventKind == 'speaking_state' && streamCtx == 'chat:group' && activity == 'idle' && params['personaId'] == null)` のときに `_isGroupChatActive = false` にリセットし、`eventKind == 'speaking_state' && streamCtx == 'chat:group' && activity != 'idle'` のときのみ `_isGroupChatActive = true` にセットする。

---

## 3. `KanbanServer` REST API・CSRF／秘密マスク境界

### D-1515: `KanbanServer` 新設・拡張 REST API（`/api/permissions/policy`, `/api/model`, `/api/settings/runtime`, `/api/board/answer`, `/api/board/review`, `/api/state`）と全ルート `KanbanCsrfGuard`・`SecretRedactor` 強制

- **対応 REQ**: `REQ-01`, `REQ-02`, `REQ-03`, `REQ-04`, `REQ-06`, `REQ-07`, `REQ-08`
- **変更対象ファイル**:
  - `packages/agent_workbench/lib/src/kanban_server.dart`

#### 3.1 新設・拡張エンドポイント一覧（全ルート `KanbanCsrfGuard` 必須）

`KanbanServer._handleApi` の冒頭にある既存の `KanbanCsrfGuard`（**`X-CSRF-Token`** ヘッダ定数時間比較 ＋ `Origin` ループバック検証、失敗時 `403 Forbidden`）の **内側** に以下のルートを配置し、全 JSON レスポンスを `SecretRedactor.redactJsonString` 経由で出力する。

| メソッド & パス | リクエスト JSON | 正常応答 (`200`) | 異常系ステータス |
| :--- | :--- | :--- | :--- |
| **`POST /api/permissions/policy`**（新設） | `{"autoApprove"?: bool, "policy"?: string}` | `{"ok": true, "permissionPolicy": "allow_once" \| "interactive", "autoApprove": bool, "resolvedCount": int}` | `400` (`autoApprove` 非 bool / 未知 `policy`)、`403` (CSRF 不正) |
| **`POST /api/model`**（拡張） | `{"model"?: string \| null, "resetToAuto"?: bool, "personaId"?: string, "contextId"?: string, "taskId"?: string}` | `{"ok": true, "personaId"?: string, "model": string \| null, "resetToAuto": bool, "configOptions": [...]}` | `400` (不正モデル ID / ポリシー拒否 `MODEL_NOT_ALLOWED_BY_POLICY`)、`403` (CSRF 不正) |
| **`GET /api/settings/runtime`**（新設） | — | `{"chatMaxStepsPerTurn": int, "kanbanMaxStepsPerTurn": int, "minAllowedStepsPerTurn": 1, "maxAllowedStepsPerTurn": 1000, ...}` | `403` (CSRF 不正) |
| **`POST /api/settings/runtime`**（新設） | `{"chatMaxStepsPerTurn"?: int, "kanbanMaxStepsPerTurn"?: int}` | 更新後の runtime settings JSON（WS `runtime_settings_updated` 同時配信） | `400` (`1..1000` 範囲外・非整数・両方欠落)、`403` (CSRF 不正) |
| **`POST /api/board/answer`**（拡張） | `{"cardId": string, "answerText"?: string, "selectedOption"?: string, "continueRun"?: bool, "updatedBudget"?: object}` | `{"card": {...}, "resumed": true}` | `400` (`cardId` 欠落・通常質問で空回答)、`404` (`CARD_NOT_FOUND`)、`409` (`CARD_NOT_AWAITING_INPUT`)、`403` (CSRF 不正) |
| **`POST /api/board/review`**（新設） | `{"cardId": string, "reviewerPersonaId"?: string, "wait"?: bool}` | `{"ok": true, "card": {...}, "waited": bool}` | `400` (`MISSING_REVIEWER_PERSONA` 等 `EINVAL`)、`403` (`SEGREGATION_OF_DUTIES_VIOLATION` / `BOT_MODE_REQUIRED` / CSRF 不正)、`404` (`CARD_NOT_FOUND` / `PERSONA_NOT_FOUND`)、`409` (`CARD_NOT_IN_REVIEW` / `CARD_REVIEW_ALREADY_ACTIVE`) |

- **JSON-RPC エラーから HTTP ステータスへの既存 `KanbanServer._sendRpcError` 契約維持**:
  - 既存の `KanbanServer._sendRpcError`（`kanban_server.dart` L796–846）の標準マッピング契約をそのまま維持・共用する:
    - `SEGREGATION_OF_DUTIES_VIOLATION` / `BOT_MODE_REQUIRED`（`EPERM`）→ HTTP **`403 Forbidden`**（変更禁止）
    - `CARD_NOT_AWAITING_INPUT` / `INVALID_BOARD_TRANSITION` / 新規追加 `CARD_NOT_IN_REVIEW`, `CARD_REVIEW_ALREADY_ACTIVE` 等の `ECONFLICT` → HTTP **`409 Conflict`**
    - `CARD_NOT_FOUND` / `PERSONA_NOT_FOUND` 等の `ENOENT` → HTTP **`404 Not Found`**
    - `EINVAL` / JSON-RPC `-32602` → HTTP **`400 Bad Request`**
  - エラーメッセージを欠落なく JSON `{"error": ..., "code": ..., "reason": ..., "data": ...}` で返す。

---

## 4. 3 ペイン Web UI 設計（Vanilla JS / DOM API のみ・XSS ゼロ）

### D-1516: トップバー UI（自動承認スイッチ `#auto-approve-toggle`・1on1 モデルセレクタの「自動」リセット＆グループモード表示切替・チャット／カンバン分離ループ上限設定 UI）

- **対応 REQ**: `REQ-01`, `REQ-03`, `REQ-04`
- **変更対象ファイル**（※ `web/` 配下は `embed_web_assets.dart` と `kanban_workbench_ui_test.dart` の厳密 10 ファイル構成を維持し、新規ファイル追加は行わず単一 `styles.css` を編集する）:
  - `packages/agent_workbench/web/index.html`
  - `packages/agent_workbench/web/styles.css`
  - `packages/agent_workbench/web/js/01_state_and_api.js`
  - `packages/agent_workbench/web/js/03_pane_left_and_header.js`
  - `packages/agent_workbench/web/js/08_ws_and_init.js`
- **UI 要素と動作仕様**:
  1. **自動承認スイッチ（`#auto-approve-toggle` / `#auto-approve-badge`）**:
     - トップバー右コントロール群にトグルボタン（`role="switch"`, `aria-checked="true|false"`）を配置する。
     - OFF 時: `手動承認`（落ち着き色）、ON 時: `自動承認 ON`（警告アクセント色＋保留中リクエストがあれば即座に `0` 件解消トースト表示）。
     - クリック時に `POST /api/permissions/policy`（`{autoApprove: !state.autoApprove}`）を呼び、`permission_policy_updated` WS イベントおよび `applySnapshot` で複数タブ間も同期する。
  2. **1on1 モデルセレクタ（`#session-model`）のリセット対応・モード連動・`formatLayerLabel` 統一マッピング**:
     - `01_state_and_api.js` に `ModelResolutionLayer.wireValue`（[D-1501], [D-1504]）と完全一致する `formatLayerLabel(layer)` を定義する:
       - `'turn_override'` → `'カード個別指定'`
       - `'session_selected'` → `'GUI設定'`
       - `'persona_preferred_model'` → `'Profile優先'`
       - `'persona_fallback_model'` → `'Profile代替'`
       - `'cli_explicit_model'` → `'--model'`
       - `'startup_fallback_model'` → `'--default-model'`
       - `'default_model'` → `'既定'`
       - `'policy_blocked'` → `'⚠ ポリシー制限'`
     - **シングル（1on1）チャットモード時**:
       - セレクタを有効化し、先頭オプションとして `<option value="default">自動（プロファイル／起動設定: &lt;baseModel&gt; [&lt;理由&gt;]）</option>` を生成し、その下に利用可能モデル一覧を並べる。
       - 選択中プロファイル（グローバル変数 `selectedPersonaId`）の `persona.sessionSelectedModel` が `null` なら `value="default"` を選択状態にし、明示設定中ならそのモデル ID を選択状態にする。横の解決理由バッジ（`#session-model-reason-badge`）に `formatLayerLabel(persona.directChatModelResolutionLayer || persona.effectiveModelLayer)`（ポリシー警告時は `⚠ ポリシー制限`）を表示する。
       - 変更時は `POST /api/model` に `{personaId: selectedPersonaId, model: val === 'default' ? null : val, resetToAuto: val === 'default'}` を送信し、`refreshStateOnly()` で即時同期する。
     - **グループチャットモード時**:
       - `#session-model` を `disabled = true` に切り替え、単一表示ラベル `"グループチャット（各プロファイル設定モデルを使用）"` を表示して誤操作・誤解を防止する。
  3. **チャット／カンバン分離ループ上限設定 UI（`#btn-runtime-limits` ＋ `#runtime-limits-dialog` またはインラインポップオーバー）**:
     - トップバーに現在の設定値がひと目で分かるピルボタン `#btn-runtime-limits`（表示例: `上限 Chat:64 / Kanban:200`）を配置する。
     - クリックで設定ダイアログ `#runtime-limits-dialog` を開き、`#input-chat-max-steps`（`type="number"`, `min="1"`, `max="1000"`）と `#input-kanban-max-steps`（`type="number"`, `min="1"`, `max="1000"`）を確認・編集して `#btn-save-runtime-limits` で `POST /api/settings/runtime` へ保存できる。不正値時はエラーメッセージを表示し旧値を維持する。

---

### D-1517: `GroupChatEvent` 受信キー整合と無言ツールコール／サブプロセス実行中アイコン・現在ターン表示のリアルタイム同期および確実クリア（WS ハンドラ 0 HTTP 呼び出し契約維持）

- **対応 REQ**: `REQ-05`, `REQ-08`
- **変更対象ファイル**:
  - `packages/agent_workbench/web/js/01_state_and_api.js`
  - `packages/agent_workbench/web/js/03_pane_left_and_header.js`
  - `packages/agent_workbench/web/js/04_pane_center_chat.js`
  - `packages/agent_workbench/web/js/05_pane_right_kanban.js`
  - `packages/agent_workbench/web/js/08_ws_and_init.js`
  - `packages/agent_workbench/web/styles.css`

#### 4.1 活動状態モデル（`activityByPersona` & `activeToolsByCardId`）

`getPersonaActivity(personaId)` が返すエントリを以下に拡張する:

```js
{
  speaking: false,          // 現在発言／推論ターン所有中
  checkingIntent: false,    // ラウンドロビン発言意思確認中
  runningCardIds: new Set(),
  activeTools: new Map(),   // toolCallId -> { title, kind, syscallName, isSubprocess, contextId }
  spawnedChildCount: 0,     // sys_spawn 完了〜sys_wait 完了／ターン終了までの稼働中サブプロセス保持数 (RV-008)
  lastContextId: ''
}
```

#### 4.2 イベント駆動の状態遷移と確実なクリア（0 HTTP 呼び出し厳守）

> **重要制約**: `kanban_workbench_ui_test.dart` の WS パフォーマンステスト契約どおり、`session_update` および `chat_event` の WebSocket ハンドラ内では **`api(...)` / `refresh()` / `refreshStateOnly()` を一切呼ばず**、メモリ上の `state` 更新と局所 DOM 再描画（`renderLeftBotList()`, `renderChatModeHeader()`, `renderChatStreamIndicator()`, `renderKanbanBoard()`）のみを行う。

1. **`chat_event` (`eventKind === 'speaking_state'`) のキー整合修正と `personaId == null` 全体クリア順序**:
   - `const speakingState = String(payload.activity || payload.state || 'idle');`
   - `const botTurns = typeof payload.botTurnCount === 'number' ? payload.botTurnCount : payload.botTurnsExecuted;`
   - `const streamCtx = String(payload.streamContextId || payload.contextId || '');`
   - **`|| 'default'` フォールバックを行う前に必ず `!payload.personaId` を判定する**:
     - `GroupChatOrchestrator` はラウンド終了時に `personaId: null, activity: 'idle', streamContextId: 'chat:group'` を送出する。`!payload.personaId && speakingState === 'idle'` のときは `'default'` のみを消すのではなく、**全ペルソナの `speaking` / `checkingIntent` / チャット用 `activeTools` / `spawnedChildCount` を一括クリア** し、`groupChatRunning = false; state.activeGroupChat = false;` に戻す。
   - `payload.personaId` が非空文字列 `pid` の場合:
     - `speakingState === 'speaking'` → 対象 `pid` の `act.speaking = true; act.checkingIntent = false;`（他 Bot の残存 `checkingIntent` も整理）。
     - `speakingState === 'checking_intent'` → 対象 `pid` の `act.checkingIntent = true; act.speaking = false;`。
     - `speakingState === 'passed'` または `'idle'` → 当該 `pid` の `speaking` / `checkingIntent` / チャット用 `activeTools` / `spawnedChildCount` をクリアする。
2. **`session_update` (`tool_call` / `tool_call_update`) による無言ツール・サブプロセス追跡**:
   - `upd._meta?.['fm_agent_os/actor']`（フォールバックとして `msg.personaId` / `msg.contextId`）から `pid` と `ctx` を特定する。
   - `su === 'tool_call'`:
     - **先行する `agent_message_chunk` が 0 件であっても** 即座に `act.activeTools.set(toolCallId, { title, kind, syscallName, isSubprocess, contextId: ctx })` を登録する（`isSubprocess` は `upd._meta?.['fm_agent_os/tool']?.isSubprocess === true` または `/^(Spawn|Wait for children)\b/.test(title)` で判定）。`syscallName === 'sys_spawn'` 開始時は `act.spawnedChildCount++` で非同期子プロセス稼働状態も記録する。
     - `ctx.startsWith('card:')` の場合は `cardId`（`card:<id>` / `card:<id>:review` の `<id>`）を抽出し、`activeToolsByCardId` にも登録する。
   - `su === 'tool_call_update'`:
     - `upd.status === 'completed' || upd.status === 'failed'` のとき `act.activeTools.delete(toolCallId)`（および `activeToolsByCardId` から削除）を実行する。`syscallName === 'sys_wait'` 完了時（または `sys_spawn` `failed` 時）は `act.spawnedChildCount = 0` に戻すことで、`sys_spawn` 完了から `sys_wait` 呼び出しまでの合間もサブプロセス稼働バッジのちらつきを防ぐ。
3. **完了・エラー・キャンセル時のゴースト防止クリア**:
   - `chat_event: message_appended`（該当 `pid` のチャット `activeTools` / `spawnedChildCount` / `speaking` クリア）、`speaking_state`（`!payload.personaId && speakingState === 'idle'`）および `group_round_finished`（全プロファイルのグループチャット活動状態クリア）、`board_event: card_run_finished` / `card_review_finished`（該当 `cardId` の `runningCardIds` と `activeToolsByCardId` クリア）、およびチャット停止／キャンセルボタン押下時に確実にクリアする。

#### 4.3 4 箇所の視覚フィードバック

1. **左ペイン Bot 一覧（`03_pane_left_and_header.js`）**:
   - サブプロセス稼働中: `⚙ サブプロセス実行中: <title>` バッジ（パルスアニメーション付きドット）
   - ツール実行中: `🔧 ツール実行中: <title>` バッジ
   - 発言・思考中: `💬 発言・思考中`、意思確認中: `… 発言確認中`
   - 加えてプロファイルのベース実効モデル＋解決理由ミニバッジ（例: `gpt-5.4 · Profile優先`）を表示する。
2. **グループチャット上部参加者チップ（`04_pane_center_chat.js`）**:
   - 現在ターン所有中の参加者チップを強調ハイライト（`.is-active-turn`）し、チップ内に実効モデル短縮名と現在状態（`思考中` / `確認中` / `🔧 Grep...` / `⚙ Spawn...`）をリアルタイム表示する。
3. **チャット進行インジケーターバー（1on1 / Group 共通）**:
   - ストリームバブル未生成（無言ツール実行中）でも、タイムライン下部に現在のアクターと実行中ツール／サブプロセス要約（例: `@architect がツールを実行中: Grep "ModelResolver" (発言 1/6)`）を表示する。
4. **右ペイン カンバンカード（`05_pane_right_kanban.js`）**:
   - `activeToolsByCardId` にエントリがある稼働中カード上にライブ作業行（`🔧 <title>` / `⚙ <title>`）を表示する。

---

### D-1518: カンバンカード＆詳細ダイアログ UI（実行者／レビュアー実効予定モデル＋理由バッジ・3 箇所ワンクリック「続けて」ボタン・`Review` 3 区分バッジ・手動 `[自動レビューを実行 / 再実行]`・XSS 安全な `discussionLog` タイムライン）

- **対応 REQ**: `REQ-03`, `REQ-06`, `REQ-07`, `REQ-08`
- **変更対象ファイル**:
  - `packages/agent_workbench/web/index.html`
  - `packages/agent_workbench/web/js/04_pane_center_chat.js`
  - `packages/agent_workbench/web/js/05_pane_right_kanban.js`
  - `packages/agent_workbench/web/styles.css`

#### 4.4 実行者／レビュアー実効予定モデル＋解決理由表示（`REQ-03`）

- JS 共通ヘルパ `resolvePredictedCardModels({ assignedModel, assigneePersonaId, reviewerPersonaId })` を `01_state_and_api.js` に実装する:
  - **実行者モデル**: `assignedModel` が非空なら `{ model: assignedModel, reasonLabel: 'カード個別指定' }`、未指定なら `assigneePersona` の `{ model: baseEffectiveModel, reasonLabel: formatLayerLabel(baseModelResolutionLayer || effectiveModelLayer) }`（Mode A はデーモン `runtimeSettings` の `--model` / `--default-model` / `既定`）。
  - **レビュアーモデル**: `reviewerPersonaId` が設定されていれば常に `reviewerPersona` の `{ model: baseEffectiveModel, reasonLabel: formatLayerLabel(baseModelResolutionLayer || effectiveModelLayer) }`（`assignedModel` には影響されない）、未設定なら `'人間レビュー（自動レビュアー未設定）'`。
- `#card-editor-dialog` の `#ce-model` 先頭空オプション文言を **`未指定（担当プロファイルの設定モデルを使用）`** に変更し、`#ce-assignee` / `#ce-reviewer` / `#ce-model` の `change` イベントごとにダイアログ内のプレビュー欄 `#ce-effective-models-preview`（「実行予定モデル」「レビュー予定モデル」＋理由バッジ）を即時更新する。カンバンカード本体フッターにも実行者（および `Review` 時はレビュアー）の実効モデルバッジを表示する。

#### 4.5 ループ上限一時停止バッジと 3 箇所ワンクリック「続けて」ボタン（`REQ-06`）

`(card.rawState || card.state) === 'needs_input'` かつ `(card.pendingInput?.escalationReason === 'STEP_LIMIT_REACHED')` のカードを **ループ上限一時停止カード** と識別し、`Blocked` カラム内で通常の質問待ち／予算超過／`FAILED` と視覚的に明確に区別する（バッジ: `⏸ ループ上限一時停止（継続可能）`）。以下の **3 箇所すべて** にテキスト入力不要の 1 クリック **「▶ 続けて」** ボタンを描画する:

1. **① カンバンボード上のカード本体**（`05_pane_right_kanban.js` `createCardElement`）:
   - カードクリックによるダイアログオープンを `e.stopPropagation()` で止め、その場で `continuePausedCard(cardId)`（`POST /api/board/answer` `{ cardId, continueRun: true }`）を実行する。送信中はボタンを `disabled` にして連打 `409` を防ぐ。
2. **② カード詳細・編集ダイアログ**（`#ce-needs-input-box` in `index.html` & `05_pane_right_kanban.js`）:
   - `STEP_LIMIT_REACHED` 時はプライマリボタン **`▶ 続けて（そのまま再開）`** を最前面に表示し、実在の回答入力欄 **`#ce-needs-input-answer`** が空のまま 1 クリックで再開可能にする（`#ce-needs-input-answer` に任意の補足指示を入力して押した場合はそのテキストを添えて再開する）。
3. **③ チャットタイムライン内のタスク通知カード**（`04_pane_center_chat.js` の実在関数 **`buildTaskNotificationCardEl(entry)`**）:
   - `ChatNotificationBridge` が記録する `entry.metadata` の **`(meta.toState || meta.rawState) === 'needs_input'`** かつ `(meta.escalationReason === 'STEP_LIMIT_REACHED' || liveCard?.pendingInput?.escalationReason === 'STEP_LIMIT_REACHED')` の通知カード内に **`▶ 続けて`** ボタンを描画する。
   - 最新 `state.cards` 上で当該カード（`meta.cardId || meta.taskId`）を検索し、現在も `(liveCard.rawState || liveCard.state) === 'needs_input'` のときのみボタンを有効化し、既に再開・完了している過去履歴の通知カードではボタンを `disabled`（「再開済み」）として `409 CARD_NOT_AWAITING_INPUT` 誤発火を防ぐ。

#### 4.6 `Review` 3 区分状態バッジ・手動 `[自動レビューを実行 / 再実行]`・`discussionLog` タイムライン（`REQ-07`）

1. **`Review` カードの 3 区分バッジ（`05_pane_right_kanban.js`）**:
   - `state.boardStatus?.activeReviewCardIds`（および WS `card_review_started` / `card_review_finished` で更新される `activeReviewCardIds` Set）を照合し、`(card.rawState || card.state) === 'review'` のカードに以下の 3 区分バッジ＋最新コメント 1 行要約を表示する:
     - **区分①**: `activeReviewCardIds.has(cardId)` → `🔄 自動レビュー実行中 (@<reviewer>)`
     - **区分②**: `!card.reviewerPersonaId` → `👤 人間レビュー待ち`
     - **区分③**: `card.diagnosticReason?.startsWith('AUTO_REVIEW_')` または直近 `discussionLog` が `review_findings_pending` / `review_error` → `📋 自動レビュー所見あり・人間確認待ち`（エラー時は `⚠ 自動レビュー要確認`）
     - （自動レビュー待機キュー中）: `⏳ 自動レビュー待機中 (@<reviewer>)`
2. **手動 `[自動レビューを実行 / 再実行]` ボタン**:
   - `(card.rawState || card.state) === 'review'` かつ `card.reviewerPersonaId` 設定済み（かつ現在レビュー実行中でない）場合、カンバンカード上およびカード詳細ダイアログ（`#btn-ce-run-review`）に **`自動レビューを実行`**（所見あり時は **`自動レビューを再実行`**）ボタンを表示し、`POST /api/board/review` `{ cardId }` を呼び出す。
3. **カード詳細ダイアログの `discussionLog` 履歴セクション（`#ce-discussion-section` / `#ce-discussion-list`）**:
   - `index.html` の `#card-editor-dialog` 内に「レビュー結果・ディスカッション履歴」セクションを新設する。
   - `card.discussionLog` の全エントリを時系列に描画し、各エントリに `timestampUtc`、`@actorId`（`actorType`）、`eventKind` ラベル（承認・差し戻し・自動レビュー所見・ループ上限一時停止・再開・エラー）、`fromState → toState`、および `message` 全文を表示する。
   - **XSS 完全無害化**: `message`・`actorId` を含む全文字列は `document.createElement` ＋ `textContent`（または既存の DOM ベース `renderSafeMarkdown`）のみで構築し、`.innerHTML` / `insertAdjacentHTML` は一切使用しない。
4. **チャット `task_notification` カードでのレビューコメント表示**:
   - `04_pane_center_chat.js` の **`buildTaskNotificationCardEl(entry)`** で `meta.reviewComment` が存在する場合、通知カード内に引用ブロック（`textContent` 描画）として承認コメント・差し戻し理由・自動レビュー所見を表示する。

---

## 5. Pure-Wire 純度・アセット埋め込み・既存テスト整合・AOT／JIT 両対応契約

### D-1519: 7 パッケージ Pure-Wire 純度（`E3-1`〜`E3-5`）・`https?://` / `.innerHTML` ゼロ・`embed_web_assets.dart` 同期・既存テスト期待値更新・単体 AOT 3 `.exe` ＆ `dart run` 両対応保証

- **対応 REQ**: `REQ-08`（技術制約 `A-05`）
- **変更対象ファイル**:
  - `packages/agent_workbench/lib/src/kanban_ui_assets.dart`（`embed_web_assets.dart` による自動生成のみ）
  - `packages/agent_runtime/test/model_resolver_six_stage_and_inspect_test.dart`
  - `packages/agent_runtime/test/actor_session_and_resume_test.dart`

#### 5.1 Pure-Wire 静的制約と `embed_web_assets.dart` 生成手順

1. **パッケージ境界不変**:
   - 7 パッケージすべての `pubspec.yaml` に新規依存を追加しない。特に `packages/agent_workbench` は `agent_wire`, `args`, `path` のみに依存し、`agent_kernel` / `agent_domain` / `agent_drivers` / `agent_runtime` / `agent_acp` を一切 import しない（`E3-4`）。
2. **`https?://` リテラル 0 件厳守**:
   - `packages/agent_workbench/web/**`（HTML / CSS / JS コメント内のサンプル URL を含む）に `http://` または `https://` の文字列を **1 件たりとも記述しない**（`stage3_architecture_and_purity_test.dart` の `RegExp(r'https?://')` 検査対象）。SVG 名前空間等もインライン `<svg viewBox="...">`（`xmlns="http://..."` 属性省略：HTML5 標準で不要）または Unicode / CSS 図形で記述する。
3. **アセット再生成と `--check` 検証**:
   - `packages/agent_workbench/web/**` を編集した後は必ず `mise exec -- dart run packages/agent_workbench/tool/embed_web_assets.dart` を実行して `kanban_ui_assets.dart` を再生成し、`--check` が `exitCode == 0` であることを確認する。

#### 5.2 仕様刷新に伴い期待値更新が必要な既存テスト一覧（事前特定済み）

本プランの `REQ-02`（`ModelResolver` における Persona 層の `--model` 上位化：[D-1501]）に伴い、旧 `[D-807]` 優先順（`--model > personaPreferredModel`）を直接アサートしていた以下の **2 箇所の既存テスト** を新仕様に合わせて更新する（無関係なテストの緩和・skip は禁止）:

| # | 既存テストファイル | 該当箇所 | 旧期待値（旧 `[D-807]`） | 新期待値（`REQ-02` / [D-1501]） |
| :---: | :--- | :--- | :--- | :--- |
| 1 | `packages/agent_runtime/test/model_resolver_six_stage_and_inspect_test.dart` | L14–L69 (`ModelResolver 6-stage precedence...`) | `cliExplicitModel` と `personaPreferredModel` が両方あるとき `cliExplicitModel` が勝つ | `turnOverride > sessionSelected > personaPreferredModel > personaFallbackModel > cliExplicitModel > startupFallbackModel > default` の順で解決し、`personaFallbackModel` 単独設定時も `cliExplicitModel` に勝ち、`clearSessionModel()` で Persona 層へ復帰する |
| 2 | `packages/agent_runtime/test/actor_session_and_resume_test.dart` | L705–L724 (`restoring a snapshot does not resurrect stale cliExplicitModel...`) | `profile.yaml` に `preferredModel: local-ollama/profile-pref` を持つ `kurumi` が、`startupModel: 'local-ollama/old-cli'` 付き Instance 1 で `'local-ollama/old-cli'` を使う | Instance 1 でも `kurumi` の `profile.yaml`（Layer 3 `local-ollama/profile-pref`）が `--model`（Layer 5 `local-ollama/old-cli`）に優先して解決され、一方で `profile.yaml` を持たないプロファイルでは Instance 1 で `old-cli` → Instance 2 再起動後に旧 `old-cli` が残留せず `default-fallback` へ切り替わることを検証する |

#### 5.3 単体 AOT 3 `.exe` 再ビルドと `dart run` / クリーン `PATH` 両対応確認

- 実装完了後、`mise run build` により `build/agent_os_daemon.exe`、`build/acp_cli_client.exe`、`build/acp_kanban_app.exe` の全 3 バイナリを最新ソースから再コンパイルする。
- `SharedDaemonLauncher` の解決規約どおり、(a) `dart run packages/agent_workbench/bin/acp_kanban_app.dart`（JIT 形態）および (b) `PATH` から Dart SDK / `mise` を除外したクリーン環境下の `build/acp_kanban_app.exe`（単体 AOT 形態：隣にある `build/agent_os_daemon.exe` を起動）の双方で全追加機能が同一動作することを検証する。
