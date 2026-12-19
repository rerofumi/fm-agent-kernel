# 詳細設計仕様 3: `agent_kanban` 移行・ACP 表示／診断・プロンプト＆スキル同期・純粋性／AOT 検証・文書更新（`[REQ-03.5]`, `[REQ-05]`〜`[REQ-10]` / `[D-2214]`〜`[D-2221]`）

- **親設計書**: [40_specification.md](./40_specification.md)
- **対象要求**: `[REQ-03.5]`, `[REQ-05]`, `[REQ-06]`, `[REQ-07]`, `[REQ-08]`, `[REQ-09]`, `[REQ-10]`
- **対象パッケージ**: `packages/agent_kanban`, `packages/agent_acp`, `packages/agent_runtime`, `packages/agent_drivers`, `misc/skills`, `.agent_os/skills`, `docs/`

---

## 1. `[D-2214]` `KanbanSystemService` 単一 `ServiceManifest` 全 7 操作統合と暫定負債撤去（`[REQ-05]`）

### 1.1 `KanbanSystemService.manifest` の宣言定義（`kanban_system_service.dart`）

`KanbanSystemService` の全 7 操作・VFS 保護サブパス・所有プレフィックス・拡張 RPC メソッドを単一の `ServiceManifest` に集約する。

- `serviceId`: `'kanban'`（`^[a-z][a-z0-9_]{1,31}$` 適合）
- `version`: `'1.0.0'`
- `displayName`: `'Kanban Board & Stacked Tasks'`
- `description`: `'Kanban board card lifecycle, Segregation-of-Duties review transitions, and isolated Jujutsu stacked task workspaces.'`
- `whenToUse`: `'Creating, inspecting, updating, transitioning, or reordering Kanban cards, or managing stacked Jujutsu task workspaces.'`
- `ownedSessionKeyPrefixes`: `const <String>{'card:', 'task:'}`
- `ownedWorkspacePrefixes`: `const <String>{'ws-card-'}`
- `botHomeReadOnlySubpaths`: `const <String>['board']`
- `botHomeWritableExceptions`: `const <String>['board/cards/*/artifacts']`
- `usesServiceMaxStepsForOwnedWorkspaces`: `true`
- `rpcMethods`: `KanbanRpcMethods.allRequestMethods`（`board_*` 15 種・`stack_*` 5 種）
- `rpcNotifications`: `const <String>{KanbanRpcNotifications.boardEvent}`

### 1.2 全 7 コマンドのマニフェスト仕様一覧（`[REQ-05.2]`）

全 7 コマンドに妥当な `object` 型 `inputSchema` と非 `null` の具体的使用例 `example`（JSON ラウンドトリップ可能）を設定する。

| `name` | `exposureTier` | Segment 0 `direct` 名 | `legacyAliases` | `effect` | `requiredRight`（自動 `'svc:kanban'`） | `opensPassGateOnMutation` | `applyIoCap` / `cappedTextFields` | `example`（代表例） | 公開条件（`SyscallExposurePolicy`） | `displayKind` / タイトル形式 |
| :--- | :---: | :--- | :--- | :---: | :---: | :---: | :--- | :--- | :--- | :--- |
| `board_get` | `direct` | `kanban_board_get` | `['sys_board_get']` | `read` | `CapRight.read` | `false` | `true` / `['description', 'acceptanceCriteria', 'discussionLog']` | `{'cardId': 'card-1', 'discussionLimit': 20}` | Bot Task Phase のみ（GroupChat 可、Ring 3・Consult 不可） | `'read'` / `'Get board card <cardId>'` |
| `board_list` | `direct` | `kanban_board_list` | `['sys_board_list']` | `read` | `CapRight.read` | `false` | `false` / `[]` | `{'column': 'in_progress'}` | 同上 | `'read'` / `'List board cards'` |
| `board_transition` | `direct` | `kanban_board_transition` | `['sys_board_transition']` | `write` | `CapRight.writeCow` | `true` | `false` / `[]` | `{'cardId': 'card-1', 'toState': 'review', 'comment': 'Ready for review.'}` | 同上 | `'edit'` / `'Board <cardId> -> <toState>'` |
| `board_update` | `direct` | `kanban_board_update` | `['sys_board_update']` | `write` | `CapRight.writeCow` | `true` | `false` / `[]` | `{'cardId': 'card-1', 'title': 'Updated title'}` | 同上 | `'edit'` / `'Update card <cardId>'` |
| `dispatch_card` | `direct` | `kanban_dispatch_card` | `['sys_dispatch_card']` | `write` | `CapRight.writeCow` | `true` | `false` / `[]` | `{'title': 'Implement feature', 'description': '...', 'acceptanceCriteria': '...', 'assigneePersonaId': 'coder'}` | 同上 | `'edit'` / `'Dispatch card: <title>'` |
| `task_stack` | `direct` | `kanban_task_stack` | `['sys_task_stack']` | `write` | `CapRight.writeCow` | `false` | `true` / `[]` | `{'action': 'list'}` | `minStage: 3`, `isStage3Team \|\| roots.isBotMode`（GroupChat・Ring 3・Consult 不可） | `'edit'` / `'Task stack <action> <taskId>'` |
| `board_reorder` | **`discoverable`** | **なし（非公開）** | `['sys_board_reorder']` | `write` | `CapRight.writeCow` | `true` | `false` / `[]` | `{'cardId': 'card-1', 'position': 'top', 'scopeColumn': 'backlog'}` | Bot Task Phase のみ（GroupChat 可、Ring 3・Consult 不可） | `'edit'` / `'Reorder board cards'` |

- **`board_reorder` のオンデマンド発見・実行（`[REQ-05.2b]`）**:
  - Segment 0 個別スキーマには展開せず、`sys_service_describe(service: 'kanban', command: 'board_reorder')` で上記 `inputSchema` と `example` を取得し、`sys_service_call(service: 'kanban', command: 'board_reorder', args: ...)` および互換名 `sys_board_reorder(...)` の双方で順列更新・永続化が従来と 100% 同一に動作する。
- **既存業務ロジック・ガードの 100% 維持（`[REQ-05.3]`）**:
  - Ring 3 拒否（`RING3_SYSCALL_DENIED`）、相談セッション拒否（`CONSULT_SESSION_READ_ONLY` / `CONSULT_MUTATION_DENIED`）、Bot Mode / Task Phase 制約、職務分掌（`SEGREGATION_OF_DUTIES_VIOLATION`）、`dependsOnCardIds` 先行依存ゲート、`BoardMainlineIntegrator`、`PlanStatusMainlineFinalizer`、承認付き `board_plan_squash`、`StackedTaskManager` 全 7 アクション、永続 `card.md` / `.json` 互換をすべて維持する。

### 1.3 暫定コードの撤去・スタンドアロン互換・`BoardLearningHooks` の封筒対応（`[REQ-05.1]`）

1. **撤去する暫定実装と内部ヘルパ整理**:
   - `KanbanSystemService._withKanbanScope()` の名前文字列分岐、元定義側（`board_syscall_descriptors.dart` / `stacked_task_manager.dart`）の `CapRight.vcsTx` / `CapRight.llmInfer` 仮設定、および個別 `SyscallCatalogEntry` / `ServiceSyscallDisplayDescriptor` の二重管理を撤去する。
   - `persona_board_syscalls.dart`（旧 `buildPersonaBoardToolSchemas` 等）および `StackedTaskManager` のコマンド定義は、`ServiceManifest` 内の正規 `ServiceCommandSpec`（`CapRight.read` / `CapRight.writeCow`、6 `direct` `kanban_*`＋1 `discoverable` `board_reorder`）を生成・導出する内部コマンドビルダへ一本化する。
   - スタンドアロンテストおよび `BoardCardSessionBinder` から呼ばれる `KanbanSystemService.applyContributionToConfig` は、`[D-2212]` §7.1 の 2 モード契約（`base.serviceRegistry == null` 時はスタンドアロン `ServiceRegistry` を構築・束縛、`base.serviceRegistry != null` 時は共存他サービスを含む既存 `serviceRegistry` を決して上書きせず `appliedServiceIds` 冪等適用＋カード固有 `customWorkingCopySyncForPcb` 補完のみ実施）に従う。
2. **`BoardLearningHooks`（`packages/agent_kanban/lib/src/learning/board_learning_hooks.dart`）の封筒対応**:
   - `CardImplementationTrackerHook.afterSyscall`: `context.syscallName == kSysServiceCallName && context.serviceId == 'kanban' && context.serviceCommand == 'task_stack'` の場合、`context.serviceInnerArgs` から `action`（`'integrate_worker'` / `'edit'`）と `taskId` を読み取って `coordinator.recordImplementer(effectiveCardId, personaId)` を記録する（単体テスト直接呼出互換として `'kanban_task_stack'` / `'sys_task_stack'` も受理）。
   - `ReviewSessionSourceWriteGuardHook.beforeSyscall` および `BoardLearningHooks.handleConfirmedTransitionLearning`: メッセージ・摩擦記録内のツール名を正規名 `kanban_board_transition` に更新する。

---

## 2. `[D-2215]` `AcpEventMapper` の `(serviceId, command)` 統一表示解決と `kAcpSyscallCatalog` 47 種化（`[REQ-01.1]`, `[REQ-03.5]`）

### 2.1 `kAcpSyscallCatalog` へのコア 3 種追加（44 → 47 種、`acp_syscall_catalog.dart`）

コア 48 種（`SyscallCatalog.coreEntries`）のうち内部推論用 `sys_llm_chat` を除く **47 種** を `kAcpSyscallCatalog` に揃える：

| `name` | `kind` | `formatTitle` |
| :--- | :---: | :--- |
| `sys_service_list` | `'read'` | `(_) => 'List mounted services'` |
| `sys_service_describe` | `'read'` | `(args) => 'Describe service ${args['service'] ?? ''}${args['command'] != null ? '.${args['command']}' : ''}'.trim()` |
| `sys_service_call` | `'other'` | `(args) => 'Service ${args['service'] ?? ''}.${args['command'] ?? ''}'.trim()`（未解決時フォールバック） |

### 2.2 `AcpEventMapper` の 3 経路統一解決と Stage 3/6 フック整合（`acp_event_mapper.dart`）

`AcpEventMapper` に `ToolCallNormalizer? toolCallNormalizer` を配線し、`direct`（`kanban_board_get`）・`legacyAliases`（`sys_board_get`）・`sys_service_call`（`{service: 'kanban', command: 'board_get', args: ...}`）の **3 経路すべて** で `toolCallNormalizer.inspectServiceTarget(toolName, args)` を評価する：

- 解決成功時は `(serviceId, command)` に紐づく `ServiceCommandSpec` の `displayKind`、`formatDisplayTitle(innerArgs)`、`buildDisplayResultContent(args: innerArgs, ...)` を使用し、ACP `session/update`（`tool_call` / `tool_call_update`）で **3 経路完全に同一のタイトル・種別・結果コンテンツ** を通知する。
- **Stage 3/6 `AcpSyscallObserverHook` 引数保持契約**:
  - `ToolCallNormalizer` 変換後に `SyscallGate` Stage 3 / Stage 6 で `recordBeforeSyscall(context)` / `recordAfterSyscall(context, result)` が呼ばれた際、`context.args` は外側 `sys_service_call` 封筒となる。開始イベント（`AgentToolCallStartedEvent`）の元 `toolName` がフラット名（`direct` または `legacyAliases`、`toolName != kSysServiceCallName`）であるときに `_activeToolArgs` を外側封筒で上書きすると完了時の `inspectServiceTarget(event.toolName, _activeToolArgs)` が外側封筒を `innerArgs` と誤認するため、`context.serviceId != null` の場合は正規化済み内側引数 `context.serviceInnerArgs` を専用保持（または `toolName != kSysServiceCallName` 時は `_activeToolArgs = context.serviceInnerArgs ?? context.args` を採用）し、`AgentToolCallCompletedEvent` の `_buildToolResultContent` が **3 経路すべてで確実に正規化済み `innerArgs` を受け取る** ようにする。
- **Hook Target Lock 拒否時の監査分類同期**:
  - `AcpEventMapper._resolveAuditDecision` において、`_afterSyscallResult?.error?.reason` が `'HOOK_BLOCKED'` または **`'HOOK_TARGET_MUTATION_FORBIDDEN'`**（`[D-2204]`）である場合は、先行オブザーバフック通過後（`_beforeHookReached == true`）であっても `'DENIED_BY_POLICY'` に誤分類せず **`'HOOK_BLOCKED'`** を返す。

---

## 3. `[D-2216]` 内蔵プロンプトおよび組み込みスキル（`misc/skills/`・`.agent_os/skills/`）の正規名同期（`[REQ-06]`）

### 3.1 Dart 内蔵プロンプト・ヒント定数の更新箇所一覧（`[REQ-06.1]`）

| ファイルパス | 対象定数／メソッド | 更新内容 |
| :--- | :--- | :--- |
| `packages/agent_kanban/lib/src/prompts/kanban_prompts.dart` | `buildCardReviewPrompt`, `buildCardReviewDecisionReminderPrompt`（および関連カード実行・エスカレーションプロンプト） | 旧 `sys_board_*` / `sys_dispatch_card` 案内を正規名 `kanban_board_*` / `kanban_dispatch_card` へ更新（並び替え案内は `sys_service_describe(service: "kanban", command: "board_reorder")` → `sys_service_call`）。 |
| `packages/agent_kanban/lib/src/kanban_system_service.dart` | `kStage3TaskStackBullet`, `kPostWorkerHint`, `kGroupChatHint` | 旧 `sys_task_stack` / `sys_dispatch_card` / `sys_board_*` を正規名 `kanban_task_stack` / `kanban_dispatch_card` / `kanban_board_*` へ更新。 |
| `packages/agent_kanban/lib/src/runner/task_bound_turn_runner.dart` | L159, L167 動的コンテキスト案内文 | `sys_task_stack(action: "integrate_worker", ...)` → `kanban_task_stack(action: "integrate_worker", ...)` へ更新。 |
| `packages/agent_kanban/lib/src/runner/board_review_runner.dart` | L290 自動レビュー未遷移診断文 | `理由: kanban_board_transition 未呼出` へ更新。 |

### 3.2 組み込みスキル（`misc/skills/` と `.agent_os/skills/` ミラー）の一括更新（`[REQ-06.2]`〜`[REQ-06.4]`）

Git 追跡下の `misc/skills/` を正本として以下の 6 ファイルを正規名 `kanban_*` へ更新し、ワークスペース上の `.agent_os/skills/` ミラーとの内容不一致（既存の `ao-dev-kanban/SKILL.md` L138 の 1 行差分を含む）を **0 件（バイト単位完全一致）** に同期する：

1. `{misc,.agent_os}/skills/README.md`: `sys_task_stack` → `kanban_task_stack`、`sys_dispatch_card` → `kanban_dispatch_card`、`sys_board_transition` → `kanban_board_transition`。
2. `{misc,.agent_os}/skills/ao-dev-plan/SKILL.md`: `sys_task_stack` → `kanban_task_stack`、および `sys_dispatch_card` / `sys_board_*` → `kanban_dispatch_card` / `kanban_board_*`。
3. `{misc,.agent_os}/skills/ao-dev-implement/SKILL.md`: `sys_task_stack` → `kanban_task_stack`、および `sys_dispatch_card` / `sys_board_*` → `kanban_dispatch_card` / `kanban_board_*`。
4. `{misc,.agent_os}/skills/ao-dev-kanban/SKILL.md`: 全 `sys_dispatch_card` / `sys_board_list` / `sys_board_get` / `sys_board_update` / `sys_board_transition` / `sys_task_stack` を `kanban_*` へ更新し、`sys_board_reorder` 参照箇所は `sys_service_call(service: "kanban", command: "board_reorder", args: ...)` 案内へ更新。
5. `{misc,.agent_os}/skills/ao-dev-kanban/references/templates_plan.md`: `sys_dispatch_card` → `kanban_dispatch_card`、`sys_board_list` → `kanban_board_list`、`sys_board_update` → `kanban_board_update`。
6. `{misc,.agent_os}/skills/ao-dev-kanban/references/templates_receipt_90.md`: 旧 Kanban ツール名の出現 0 件確認、および `misc/skills` ⇄ `.agent_os/skills` バイト単位完全一致の維持確認対象。

- 更新後、`packages/agent_drivers/test/ao_dev_kanban_skill_audit_test.dart`（`SkillDirectoryLoader` 読込、`required_capabilities: [read, vcsRead]` 強制、外部 URL ゼロ、環境依存禁止語ゼロ、相対リンク切れゼロ）が全件合格することを必須ゲートとする（`[REQ-06.4]`）。

---

## 4. `[D-2217]` 診断拡張（`context inspect`・`_fm_agent_os/status` `mountedServices`）と外部互換（`[REQ-07.2]`, `[REQ-07.3]`）

### 4.1 `context inspect` および `_fm_agent_os/status` の `mountedServices` スキーマ（`[REQ-07.2]`）

1. **`ContextInspectionReport.toJson()`（`_fm_agent_os/context_inspect` および `acp_cli_client context inspect [--json]`、ゼロ HTTP 維持）と `ContextInspectFormatter.formatText`（`[REQ-07.2a]`）**:
   - **両診断経路の `ServiceRegistry` 一本化**:
     - オフライン経路 `ContextInspectionService.inspect(ContextInspectionRequest)` は、従来の `contribution.catalogEntries` 直接走査ループを廃止して `ServiceRegistry(request.services)` を構築し、`SessionContextCompiler.compile`（`direct` ツール・1 行サービス索引・VFS 保護サブパス合成）および `mountedServices` 診断メタデータ生成を行う。
     - 稼働セッション経路 `ContextInspectionService.inspectBootstrap(KernelBootstrap)` も、`bootstrap` が保持する `ServiceRegistry` と `bootstrap.pcb.cspace` を参照して同一スキーマの `mountedServices` を出力する。
   - マウント済みサービス一覧（`id` 昇順）として `id`, `version`, Tier 別コマンド数（`direct`, `discoverable`, `hidden`）、および **当該セッションに付与された `'svc:*'` スコープ権限（`grantedScopes`, `grantedRights`）**・公開 `directTools`・`discoverableCommands` を出力する（`hidden` コマンド名は非出力、`--no-kanban` 時は空配列 `[]` / `Mounted Services: none`）。
   ```json
   "mountedServices": [
     {
       "id": "kanban",
       "version": "1.0.0",
       "description": "Kanban board card lifecycle, Segregation-of-Duties review transitions, and isolated Jujutsu stacked task workspaces.",
       "whenToUse": "Creating, inspecting, updating, transitioning, or reordering Kanban cards, or managing stacked Jujutsu task workspaces.",
       "commandCounts": {
         "direct": 6,
         "discoverable": 1,
         "hidden": 0
       },
       "grantedScopes": ["svc:kanban"],
       "grantedRights": ["read", "writeCow"],
       "directTools": [
         "kanban_board_get",
         "kanban_board_list",
         "kanban_board_transition",
         "kanban_board_update",
         "kanban_dispatch_card",
         "kanban_task_stack"
       ],
       "discoverableCommands": [
         "board_reorder"
       ]
     }
   ]
   ```
2. **`_fm_agent_os/status`（デーモン全体および `sessionId` 指定の双方、`[REQ-07.2b]`）**:
   - 既存の `board` 等の互換キーを 100% 維持したまま、上記と同一形式の `mountedServices`（`id`, `version`, `commandCounts`, `directTools`, `discoverableCommands`、セッション指定時は `grantedScopes` / `grantedRights` も付与）を返す。

### 4.2 外部 RPC・CLI・Pure-Wire Web Workbench 100% 互換と `--no-kanban` Fail-Closed（`[REQ-07.3]`）

- **既定起動時**: CLI `/kanban`（全 14 サブコマンド）・`/stack`（全 4 サブコマンド）および `acp_kanban_app`（Pure-Wire `packages/agent_workbench`：`board_*` 15 種・`stack_*` 5 種・`board_event`・`taskId` 付きコア RPC）が従来どおり 100% 動作する。
- **`--no-kanban`（または `services: const []`）時**: Segment 0 に `kanban_*` やサービス索引が露出せず、`kanban_*`・旧 `sys_*` `legacyAliases`・`sys_service_call(service: 'kanban', ...)` はすべてハンドラ未到達で拒否され、`board_*` / `stack_*` RPC は `-32601`、`taskId` 付きコア RPC は `-32602`（`TASK_SERVICE_NOT_MOUNTED`）で副作用ゼロのまま拒否される。

---

## 5. `[D-2218]` 軽量モックサービス 2 種による複数サービス共存実証と既存テスト移行（`[REQ-05.4]`, `[REQ-07.1]`）

### 5.1 テスト専用軽量モックサービス 2 種と局所拡張テスト（本番同梱サービスは `kanban` 1 件を維持）

`packages/agent_acp/test/multi_service_coexistence_test.dart`（および `packages/agent_kanban/test/`）で以下を実証する：

1. **第 2 サービス `MockNotesService`（`serviceId: 'notes'`, `version: '1.0.0'`）**:
   - `kanban` と **同名のコマンド** `board_get`（`direct` → `notes_board_get`, `effect: read`, `CapRight.read`）および `board_reorder`（`discoverable`, `effect: write`, `CapRight.writeCow`, 承認要求 `RingDecision.askUser`）を持つ。
   - 0 件構成／単体構成／3 サービス同時マウント構成で、① コア syscall 一覧（48 種）不変、② 同名コマンド間で `'svc:*'` 権限・`allow_always` 承認署名・`sys_request_approval` チケット・ACP タイトル・`syscalls.jsonl` の `serviceId` / `serviceCommand` が一切混線しないことを実証する（`[REQ-07.1a,b]`）。
2. **第 3 サービス `MockSilentTelemetryService`（`serviceId: 'telemetry'`, `version: '1.0.0'`）**:
   - 可視コマンド 0 件（`hidden` コマンド `flush_internal` のみ保持）かつ独自の `onMount`・RPC／ステータス寄与・`dispose()` フックを持つ。
   - `sys_service_list` / `sys_service_describe` / Segment 0 に一切現れず、かつ `onMount`・RPC／ステータス寄与・**マウント逆順 `dispose()`（一部サービスの `dispose` 例外発生時も残余サービス解放と監査ログ `flush` を完遂）** が正常動作することを実証する（`[REQ-07.1c]`）。
3. **単一パッケージ拡張性の実証（`[REQ-05.4]`）**:
   - `agent_kanban`（または派生 Manifest）に新規コマンドを 1 エントリ追加するテストケースにおいて、`agent_kernel`・`agent_runtime`・`agent_acp` を 1 行も変更せずに発見・実行・権限検査・承認・ACP 表示・監査まで動作することを実証する。

### 5.2 既存テストスイートの期待値更新マップ

| 既存テストファイル（実在パス） | 更新内容 |
| :--- | :--- |
| `packages/agent_acp/test/acp_rpc_router_and_syscall_catalog_test.dart` | `SyscallCatalog.coreEntries` 件数 `45 → 48`、`kAcpSyscallCatalog` 件数 `44 → 47`（内部 `sys_llm_chat` 除外の 47 種）。 |
| `packages/agent_runtime/test/syscall_catalog_and_access_guard_test.dart` | コア 48 種確認、`SyscallAccessGuard.defaultSyscallRequiredRights` `43 → 46` 件、Stage 1 スキーマ `14 → 17` 種、`consultExcludedNames` 整合、および `ServiceRegistry` 経由の `direct` 昇格ツール辞書順ソート・`board_reorder` 非展開検証。 |
| `packages/agent_runtime/test/step1_2_integration_test.dart` | Stage 1 既定 `KernelBootstrap` の Segment 0 公開ツール固定リスト期待値を `14 → 17` 種（`sys_service_call`, `sys_service_describe`, `sys_service_list` 追加・辞書順ソート）へ更新。 |
| `packages/agent_acp/test/no_kanban_mount_and_mock_service_test.dart` | モックの `ServiceManifest` 準拠、`--no-kanban` 時の `sys_service_list` 空配列・`describe`/`call` Fail-Closed・`mountedServices: []` 確認。 |
| `packages/agent_kanban/test/kanban_system_service_lifecycle_test.dart` | 単一 `manifest` 全 7 操作（6 `direct` `kanban_*`＋`board_reorder` `discoverable`＋7 `legacyAliases`＋`invokedViaAlias` 監査）検証。 |
| `packages/agent_kanban/test/sys_board_get_test.dart` | 正規名 `kanban_board_get` と互換名 `sys_board_get` の双方の動作検証。 |
| `packages/agent_kanban/test/kanban_prompts_test.dart` | `kanban_board_*` / `kanban_dispatch_card` 正規名アサーションへの更新。 |
| `packages/agent_kanban/test/board_step_limit_resume_and_auto_review_test.dart` | L1368 の自動レビューリマインダ文言アサーションを `contains('kanban_board_transition')` に更新。 |
| `packages/agent_kanban/test/segregation_of_duties_test.dart` | `bootstrap.syscallGate.invoke` 直接呼び出し箇所（旧 `'sys_task_stack'`）を `sys_service_call` 封筒（または `bootstrap.toolCallNormalizer!.normalize` 経由）へ更新。 |
| `packages/agent_kanban/test/kanban_reasoning_effort_test.dart` | `bootstrap.syscallGate.invoke` 直接呼び出し 2 箇所（旧 `sysDispatchCardName`）を `sys_service_call` 封筒（または `toolCallNormalizer` 経由）へ更新。 |
| `packages/agent_kanban/test/persona_syscalls_and_event_bus_test.dart` | `rootSession.bootstrap.syscallGate.invoke` 直接呼び出し 3 箇所（旧 `sysDispatchCardName`）を `sys_service_call` 封筒（または `toolCallNormalizer` 経由）へ更新。 |
| `packages/agent_kanban/test/stacked_task_manager_actions_test.dart` | ローカル `SyscallGate` 単体テスト構成を `ServiceRegistry([KanbanSystemService(...)])`＋`sys_service_call`（または `ToolCallNormalizer` 経由）と `ServiceCommandSpec` 公開条件検証へ更新。 |
| `packages/agent_kanban/test/kanban_ledger_and_chat_bridge_test.dart` | 旧仮権限（`CapRight.llmInfer` / `CapRight.vcsTx`）アサーションを `KanbanSystemService.manifest` の正規権限（`CapRight.read` / `CapRight.writeCow`）検証へ更新。 |
| `packages/agent_kanban/test/board_transition_pipeline_and_approval_audit_test.dart` | 旧 `buildPersonaBoardToolSchemas`（コア 3 / 拡張 6）検証を `ServiceManifest` 導出スキーマ（6 `direct` `kanban_*`＋`board_reorder` `discoverable`）検証へ更新。 |
| `packages/agent_kanban/test/persona_board_syscalls_dependencies_test.dart` | 旧 `buildPersonaBoardToolSchemas` 参照を `KanbanSystemService.manifest` のコマンド `inputSchema`（`dependsOnCardIds` スキーマ定義）検証へ更新。 |
| `packages/agent_drivers/test/ao_dev_kanban_skill_audit_test.dart` | `misc/skills/` と `.agent_os/skills/` の正規名 `kanban_*` 更新後のスキル監査・ミラー一致確認。 |

---

## 6. `[D-2219]` 純粋性検査 `E3-1`〜`E3-6` 更新と `ServiceManifest` 契約・JSON ラウンドトリップ検査（`[REQ-08]`）

**`packages/agent_acp/test/stage3_architecture_and_purity_test.dart`**（`mise run check` 対象）を以下のとおり拡張する：

1. **`E3-1`〜`E3-6` 純粋性検査の合格と `E3-6` 禁止パターン追加（`[REQ-08.1]`）**:
   - コア 5 パッケージ（`agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`）および `agent_workbench` のカンバン非依存検査（`E3-6`）の禁止ワイヤ／識別子リストに、新正規名 **`kanban_board_`**, **`kanban_dispatch_card`**, **`kanban_task_stack`** を追加し、コア層への混入が **0 件** であることを強制する。
2. **共通 `ServiceManifest` 契約・JSON ラウンドトリップ自動検査（`[REQ-08.2a〜d]`）**:
   - 本番 `KanbanSystemService` およびテスト登録サービスの `ServiceManifest` に対し共通ヘルパで以下を機械検証する：
     - **a)** `serviceId` 正規表現（`^[a-z][a-z0-9_]{1,31}$`）、空でない `version` / `description` / `whenToUse`、コマンド名一意性。
     - **b)** `effect == ServiceCommandEffect.read` のコマンドが `opensPassGateOnMutation == false` かつ非変更権限（`CapRight.read` 等）であり、`CapRight.writeCow` / `CapRight.vcsTx` を要求していないこと。
     - **c)** 全非 `hidden` コマンドが非空の `description`・妥当な `object` 型 `inputSchema`・非 `null` の `example` を持つこと。
     - **d)** `sys_service_list` / `sys_service_describe`（一覧および単一 `command` 詳細）出力、各コマンドの `example` 入力、および代表コマンド応答ペイロードが `jsonDecode(jsonEncode(x))` で欠損・例外なくラウンドトリップすること。

---

## 7. `[D-2220]` Windows AOT 3 バイナリ再ビルドとクリーン `PATH`・NDJSON 純粋性検証（`[REQ-09]`）

> [!IMPORTANT]
> `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（`mise run check` に含まれる）は `build/*.exe` が存在する場合にその実バイナリを起動検査する。古い `.exe` の誤検査を防ぐため、**必ず `mise run build` を先に実行してから `mise run check` を実行する**。

1. **Step 1 — Windows AOT 3 バイナリ先行再ビルド（`[REQ-09.1]`）**:
   - `mise run build` を実行し、`build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe` の 3 AOT バイナリをすべてエラーなく再生成する。
2. **Step 2 — 全体品質ゲート一括実行（`[REQ-09.2]`）**:
   - `mise run check`（Web UI アセット同期 `web:check`、全 8 パッケージ `dart analyze` エラー・警告 0 件、全 8 パッケージ `dart test` 全件通過）を実行する。
3. **Step 3 — `dart` / `mise` 除外クリーン `PATH` 実プロセス観測（`[REQ-09.3]`）**:
   - `dart` および `mise` を除外したクリーン `PATH` 環境で以下 5 項目をすべて実測合格させる：
     - ① 全 3 `.exe`（`agent_os_daemon.exe`, `acp_cli_client.exe`, `acp_kanban_app.exe`）の `--help` 終了コード `0`。
     - ② `agent_os_daemon.exe`（既定マウントおよび `--no-kanban` の双方）の ACP `initialize`・`_fm_agent_os/status`・サービス RPC 往復と終了コード `0`。
     - ③ `acp_cli_client.exe context inspect`（既定および `--no-kanban`、`--json` およびテキスト）のゼロ HTTP 単体実行。
     - ④ `acp_kanban_app.exe` と隣接 `agent_os_daemon.exe` の `KANBAN_READY` 起動往復と正常停止。
     - ⑤ `agent_os_daemon.exe` の `stdout` 100% NDJSON 純粋性（非 JSON 行混入 0 件）。

---

## 8. `[D-2221]` 現行実装仕様 5 文書の As-Built 同期仕様（`[REQ-10]`）

Step 1 実装完了後の確定仕様（As-Built）に合わせて以下 5 文書を矛盾なく更新する（未実装の Step 2〜4 項目は予定と明確に区別し、実装済みと誤記しない）。

| 対象文書 | 更新内容 |
| :--- | :--- |
| [docs/architect.md](../architect.md) | コア 48 syscall（`sys_service_list`, `sys_service_describe`, `sys_service_call` 追加）と Ring 1 `ServiceManifest` / `ServiceRegistry` / `ToolCallNormalizer` / 3 段階 Exposure Tier / `kanban_*` 正規 6 `direct`＋`board_reorder` `discoverable`＋`legacyAliases` 構成を反映。 |
| [docs/service_architect.md](../service_architect.md) | Step 1 完了分の確定仕様化（Living Document ステータスの Step 1 実装済み反映と Step 2〜4 予定項目の明確な区分）。 |
| [docs/ref_kernel.md](../ref_kernel.md) | `sys_service_list` / `sys_service_describe(service, command?)` / `sys_service_call` 仕様、5 つの Ring 0 不変条件、`syscalls.jsonl` の `serviceId` / `serviceCommand` / `invokedViaAlias`、`kanban_*` 正規名と `legacyAliases`、`_fm_agent_os/status` / `context_inspect` の `mountedServices` 仕様を反映。 |
| [docs/ref_cli.md](../ref_cli.md) | `acp_cli_client context inspect`（既定／`--no-kanban`）のマウント済みサービス表示（`id`, `version`, Tier 別件数, `'svc:*'` 権限）およびコア 48 syscall 表記の同期。 |
| [docs/ref_app.md](../ref_app.md) | Web Workbench / CLI と Ring 1 `kanban` サービスの関係記述および正規ツール名（`kanban_dispatch_card` 等）の同期。 |
