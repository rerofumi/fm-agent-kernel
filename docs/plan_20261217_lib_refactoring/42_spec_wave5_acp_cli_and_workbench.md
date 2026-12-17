# 42_spec_wave5_acp_cli_and_workbench — Wave 5 ACP Server / CLI / Workbench 整理 ＆ Wave 1〜5 横断互換・検証詳細設計

- **対象要求**: `REQ-08`（Wave 5: ACP Server & CLI 整理）、`REQ-09`（Wave 5: Workbench Bridge & HTTP Server 整理）、`REQ-10`（Wave 1〜5 横断互換・純粋性維持・AOT 3 バイナリ保証）
- **担当設計項目 ID**: `[D-1920]` 〜 `[D-1925]`（全 6 項目）
- **対象パッケージ**: `packages/agent_acp`、`packages/agent_workbench`、および全 7 パッケージ横断境界
- **基準ソース版**: Git `HEAD` `503ba4c1cba242646ae194ce47cbd29fc98279f6`

---

## 1. Wave 1 共通 Wire 部品との接続契約と副作用・優先順位境界

### 1.1 Wave 1（`[D-1901]`〜`[D-1902]`）合意済み `package:agent_wire` 共通部品の参照規約
Wave 5 の `agent_acp`（Server / CLI）および `agent_workbench`（Bridge / HTTP Server）は、`package:agent_wire/agent_wire.dart` から公開される以下の共通部品を統一利用し、3 層間の文字列リテラル重複・JSON パラメータ読取重複・`configOptions` 解析重複を解消する。

| `package:agent_wire` 共通部品 | 定義ファイル（`packages/agent_wire/`） | Wave 5 での利用箇所 |
| :--- | :--- | :--- |
| `AcpMethods`, `AcpNotifications`, `AcpMetaKeys` | `lib/src/acp_protocol_constants.dart` | `AcpRpcRouter` ルート登録、`AcpNotificationBroadcaster`、`AcpEventMapper`、`AcpCliRunner` / CLI スラッシュコマンド群、`BridgeNotificationRouter`、Bridge RPC Sub-Clients |
| `WireConfigOptionsSnapshot` | `lib/src/wire_config_options.dart` | `AcpSessionEntry.buildConfigOptions` 検証整合、`CliSessionState.updateConfigOptions`、`BridgeTransportState.applyConfigOptions` |
| `WireJsonParamsReader` | `lib/src/wire_json_params_reader.dart` | `AcpRpcParams`（JSON-RPC `-32602` 変換ラッパ）、`KanbanServer` 各 HTTP ルートハンドラ（`400 Bad Request` 変換） |

### 1.2 Wave 5 における優先順位（勝敗規則）と副作用の許容境界
1. **ワークスペーススコープ解決の優先順位（`AcpWorkspaceScopeState`）**:
   - RPC リクエストパラメータの明示指定（`params['agentHomeDir']` / `params['cwd']` / `params['sessionId']` 束縛先） ＞ アクティブスコープ状態（`activeAgentHomeDir` / `activeWorkspaceCwd`、ただし明示 Detach 済みの場合は `config.defaultAgentHomeDir` へ戻らない） ＞ 起動時既定値（`AcpServerConfig.defaultAgentHomeDir`）。
2. **承認ポリシーとデーモン終了時の副作用境界（`KanbanAcpBridge` / `KanbanServer`）**:
   - `KanbanServer` の全 `/api/*` ルート（`GET` 含む）および `/ws` は、**必ず `KanbanCsrfGuard.validateHttpRequest`（`X-CSRF-Token` 定数時間比較＋`Origin` 検証）を通過してから** ルートハンドラや Bridge RPC を実行する（未通過時は副作用ゼロで `403 Forbidden`）。
   - WebSocket ブロードキャストの秘密情報マスクは `BridgeTransportState.emitEvent`（`WireSecretRedactor`）の **単一境界で 1 回のみ** 実施し、`KanbanServer._broadcastWs` はその出力のみを配信する（`[D-1202]` 維持）。
   - 子デーモン終了時は ①アクティブターンへの `session/cancel` 送信 → ②`proc.stdin.close()` による EOF 通知 → ③`proc.exitCode.timeout(5s)` 待機（超過時のみ `sigkill`） → ④`peer.close(closeOutput: false)` の順序を厳守し、ストリーム二重クローズ競合を防止する。

---

## 2. Wave 5 詳細設計：ACP Server & CLI 層整理（`REQ-08` / `[D-1920]`〜`[D-1922]`）

### [D-1920] `AcpServer` の 4 モジュール分離・`AcpServerHost` 役割別 IF 分割・自己登録型 `AcpRpcRouter` ＆ `AcpSyscallObserverHook` 統合（対応: `REQ-08`）

#### ① 現状課題と対象ファイル
- **対象ファイル**:
  - `packages/agent_acp/lib/src/acp_server.dart`（1,375 行）
  - `packages/agent_acp/lib/src/server/acp_rpc_params.dart`（969 行、`AcpServerHost` 39 メンバ）
  - `packages/agent_acp/lib/src/acp_event_mapper.dart`（`AcpSyscallObserverHook`）
- **現状課題**:
  1. `AcpServer` 1 クラスが ① 14 個のランタイムサービス DI 生成・破棄、② アクティブワークスペース／Bot Home スコープ状態とランタイム設定（`chatMaxStepsPerTurn` / `kanbanMaxStepsPerTurn`）、③ `KernelBootstrap` への `AcpEventMapper`・`AcpApprovalHandler` 結線と退避セッション再読込、④ 8 種の拡張イベント通知配信、⑤ 55 分岐の `_handleRequest` 巨大 `switch` をすべて兼任している。
  2. `AcpServerHost` が 39 メンバの巨大単一インターフェースとなっており、各ハンドラが本当に必要とする依存境界が見えない。
  3. `acp_event_mapper.dart` の `AcpSyscallObserverHook`（即時参照）と `acp_server.dart` 末尾の `_DeferredAcpObserverHook`（遅延クロージャ参照）が同一の `beforeSyscall` / `afterSyscall` 転送ロジックを重複実装している。

#### ② 変更後のファイル構成・クラス／主要メソッド IF・データフロー
1. **`AcpServer` 内部の 4 コンポーネント分離（`packages/agent_acp/lib/src/server/` 配下）**:
   - `acp_runtime_container.dart`（`AcpRuntimeContainer`）:
     - `modelCatalogService`（所有権 `_ownsModelCatalogService` 管理）、`providerQueue`、`repoLockRegistry`、`jobScheduler`、`actorManager`、`boardRegistry`、`sharedBoardRegistry`、`personaInspectionService`、`personaManagementService`、`groupChatOrchestrator`、`taskDecompositionService`、`taskBoundTurnRunner`、`processSignalDispatcher` の生成・相互結線・逆順 `dispose()` を担当する。
   - `acp_workspace_scope_state.dart`（`AcpWorkspaceScopeState`）:
     - `activeWorkspaceCwd`、`activeAgentHomeDir`、`_hasDetachedBotHome`、`knownAgentHomeDirs`、`chatMaxStepsPerTurn`、`kanbanMaxStepsPerTurn`、`getRuntimeSettingsJson`、`updateRuntimeSettings`、`resolveActiveWorkspaceCwd`、`recordActiveWorkspaceFromSession`、`setActiveWorkspaceScope`、`resolveOptionalAgentHomeDir`、`resolveRequiredAgentHomeDir`、`resolveBoardScope`、`buildBoardStatusSummary` を担当する。
   - `acp_bootstrap_wiring.dart`（`AcpBootstrapWiring`）:
     - `_sessions`、`_pendingBindingsBySessionId`、`_materializedBindingsBySessionId` を保持し、`openOrRestoreWithAcpWiring`、`customizeBootstrapConfig`、`ensureAcpSession`、`requireSession`、`requireOrReloadSession`、`removeSessionEntry`、`requireStackedTaskManager`、`resolvePolicyForConfig`、`resolvePolicyForBoardScope`、分解プレビュー用 Bootstrap カスタマイズを担当する。
   - `acp_notification_broadcaster.dart`（`AcpNotificationBroadcaster`）:
     - `AcpNotifications` 定数（`boardEvent`, `teamEvent`, `growthEvent`, `workspaceEvent`, `sharedBoardEvent`, `personaEvent`, `chatEvent`, `permissionCancelled`）を用いた JSON-RPC Notification 送信と、`BoardCoordinator` ごとの `events` ストリーム購読（`_boardEventSubs`）管理・解除を担当する。
2. **`AcpServerHost` の役割別インターフェース分割（`acp_host_interfaces.dart` 新設、`acp_rpc_params.dart` から `export`）**:
   - `AcpRuntimeServicesHost`（DI コンテナ参照・`config`・`acpProtocolVersion`・`isDisposed`）
   - `AcpWorkspaceScopeHost`（アクティブ `cwd`/`agentHomeDir`・Board/SharedBoard Coordinator 解決・`runtime_settings`）
   - `AcpSessionRegistryHost`（`requireSession`・`requireOrReloadSession`・`ensureAcpSession`・`openOrRestoreWithAcpWiring`・`removeSessionEntry`・`customizeBootstrapConfig`・ポリシー解決）
   - `AcpEventNotificationHost`（各種 `emit*EventNotification`）
   - 既存の `abstract interface class AcpServerHost implements AcpRuntimeServicesHost, AcpWorkspaceScopeHost, AcpSessionRegistryHost, AcpEventNotificationHost` は合成インターフェースとして維持し、`AcpServer` が実装することで既存コード・テストとの型互換を 100% 維持しつつ、新規分割ハンドラは必要な狭いインターフェースのみを受け取れるようにする。
3. **自己登録型 `AcpRpcRouter`（`packages/agent_acp/lib/src/server/acp_rpc_router.dart` 新設）**:
   ```dart
   typedef AcpRpcRequestHandler = FutureOr<Object?> Function(
     Map<String, dynamic> params,
   );
   typedef AcpRpcNotificationHandler = FutureOr<void> Function(
     Map<String, dynamic> params,
   );

   abstract interface class AcpRpcModule {
     void registerRoutes(AcpRpcRouter router);
   }

   class AcpRpcRouter {
     void registerRequest(String method, AcpRpcRequestHandler handler);
     void registerNotification(String method, AcpRpcNotificationHandler handler);
     bool hasRequestRoute(String method);
     Iterable<String> get registeredRequestMethods;

     Future<Object?> dispatchRequest(
       String method,
       Map<String, dynamic> params,
     );
     Future<void> dispatchNotification(
       String method,
       Map<String, dynamic> params,
     );
   }
   ```
   - `registerRequest` は同一メソッド名の二重登録時に即座に `StateError` を投げて配線バグを起動時に検出する。
   - `AcpServer` コンストラクタは各ドメイン `AcpRpcModule`（Session / VcsStack / ContextGrowth / Board / Workspace / SharedBoard / Chat）の `registerRoutes(_router)` を呼び出すだけで配線を完了し、55 分岐の `_handleRequest` `switch` を完全廃止する。
4. **`AcpSyscallObserverHook` の Eager / Lazy 統合（`_DeferredAcpObserverHook` 削除）**:
   - `acp_event_mapper.dart` の `AcpSyscallObserverHook` を `AcpEventMapper? Function() _mapperProvider` ベースに統一し、既存コンストラクタ `AcpSyscallObserverHook(AcpEventMapper mapper)` と遅延コンストラクタ `AcpSyscallObserverHook.lazy(AcpEventMapper? Function() mapperProvider)` を提供する。これにより `acp_server.dart` の `_DeferredAcpObserverHook` を削除する。
5. **`AcpRpcParams` の `WireJsonParamsReader` 委譲**:
   - `acp_rpc_params.dart` のプリミティブ／配列／マップ抽出は `WireJsonParamsReader` を内部利用し、型不一致・欠落時の例外を `JsonRpcException(JsonRpcErrorCodes.invalidParams, ...)` へ統一変換する。

#### ③ エラー時・キャンセル時・状態失効時の振る舞い
- **未知の RPC メソッド／通知受信時**:
  - `AcpRpcRouter.dispatchRequest` は未登録メソッドに対し ACP / JSON-RPC 2.0 準拠の `JsonRpcException(JsonRpcErrorCodes.methodNotFound, 'Method not found: $method')`（`-32601`）を送出する。
  - `dispatchNotification` は未知の通知（`_` 始まりの未知拡張通知を含む）をエラーにせず無言で無視する。
- **アイドル退避済みセッションへの RPC 到達時（状態失効後の再配線）**:
  - `AcpBootstrapWiring.requireOrReloadSession` は、`_sessions[sessionId]` がメモリ上に存在しない場合でも `actorManager.getOrReloadBySessionId(sessionId)` を呼び出し、ディスク JSONL から復元された `ManagedActorSession` に対して `_onSessionMaterialized` フック経由で `AcpEventMapper` と `AcpApprovalHandler` を自動再結線した `AcpSessionEntry` を返す（復元不能な不在 ID のみ `invalidParams` / `ENOENT` を返す）。
- **サーバー `dispose()` 時のクリーンアップ順序**:
  - `_disposed = true` 設定 → `cancelActiveTurns()` → 全 `_boardEventSubs` と各 `AcpSessionEntry.eventSubscription` の購読解除 → `AcpRuntimeContainer.dispose()`（`groupChatOrchestrator` → `boardRegistry` → `sharedBoardRegistry` → `jobScheduler` → `actorManager` → 所有 `modelCatalogService`）。

#### ④ 公開バレル／`src/` パス／純粋性テスト互換
- `packages/agent_acp/lib/agent_acp.dart` から公開される `AcpServer`、`AcpServerConfig`、`AcpModelOption`、`AcpEventMapper`、`AcpSyscallObserverHook`、`AcpActorDescriptor`、`AcpApprovalHandler`、`JsonRpcPeer` の全公開シグネチャを 100% 維持する。
- `E3-3` 準拠：`packages/agent_acp/lib/src/server/**` および `acp_server.dart` 内の直接 `stdout` 参照は **0 件** とする。

#### ⑤ `30_requirement.md` 受入条件の確認手順（`E1` / `E3`）
- **`E3`（コード照合）**:
  - `acp_server.dart` から 55 分岐 `switch` と `_DeferredAcpObserverHook` が除去され、4 モジュール＋`AcpRpcRouter` 自己登録＋役割別 Host IF へ分離されていることを確認する。
- **`E1`（自動テスト）**:
  - 新規単体テスト `packages/agent_acp/test/acp_rpc_router_and_syscall_catalog_test.dart`（全 55 RPC メソッド＋`session/cancel` 通知の登録網羅性・二重登録検知・`-32601` 応答検証）および既存 `acp_server_test.dart` を実行し pass を確認する。

---

### [D-1921] RPC ハンドラ群（Session / Board / ContextGrowth）の機能別分割と `AcpEventMapper` の `AcpSyscallDescriptor` カタログ化（対応: `REQ-08`）

#### ① 現状課題と対象ファイル
- **対象ファイル**:
  - `packages/agent_acp/lib/src/server/session_rpc_handlers.dart`（1,387 行、`onSessionPrompt` 単一 425 行）
  - `packages/agent_acp/lib/src/server/board_rpc_handlers.dart`（1,157 行）
  - `packages/agent_acp/lib/src/server/context_growth_rpc_handlers.dart`（795 行）
  - `packages/agent_acp/lib/src/acp_event_mapper.dart`（742 行、`mapToolKind` / `formatToolTitle` / `_buildToolResultContent` の 3 つの長大 `switch`）
- **現状課題**:
  - 3 大 RPC ハンドラファイルがそれぞれ 3 つの異なる機能サブドメインを抱えて 800〜1,387 行へ肥大化している。
  - `BoardRpcHandlers` 内に、Wave 3 で共通化する `CardMutationValidator` と同種のモデル ID・ReasoningEffort・ペルソナ・予算入力チェックおよび `_cardJson` 整形が散在している。
  - 新規システムコール追加時に `AcpEventMapper` 内の 3 つの `switch`（種別マッピング、タイトル整形、結果コンテンツ変換）を個別編集する必要がある。

#### ② 変更後のファイル構成・クラス／主要メソッド IF・データフロー

| 親モジュール（`AcpRpcModule` 実装） | 分割後のサブハンドラファイル（`packages/agent_acp/lib/src/server/` 配下） | 収容 RPC メソッド（`AcpMethods.*` 定数で登録） |
| :--- | :--- | :--- |
| **`SessionRpcHandlers`**<br>(`session_rpc_handlers.dart`: Facade + 静的ヘルパ再公開) | 1. `session_lifecycle_rpc_handlers.dart` (`SessionLifecycleRpcHandlers`)<br>2. `session_prompt_rpc_handlers.dart` (`SessionPromptRpcHandlers`)<br>3. `session_process_rpc_handlers.dart` (`SessionProcessRpcHandlers`) | 1. `initialize`, `session/new`, `session/set_config_option`, `session/set_mode`<br>2. `session/prompt`（メンション解決・画像添付検証・チャット履歴記録・タスク束縛実行分岐を内部ステップ関数へ整理）, `_fm_agent_os/session_resume`<br>3. `_fm_agent_os/status`, `_fm_agent_os/runtime_settings_get`, `_fm_agent_os/runtime_settings_set`, `_fm_agent_os/signal`, `_fm_agent_os/processes`, および通知 `session/cancel` |
| **`BoardRpcHandlers`**<br>(`board_rpc_handlers.dart`: Facade) | 0. `board_rpc_common.dart` (`BoardRpcCommon`: `_cardJson` 整形・`CardMutationValidator` `[D-1914]` 連携検証・エラー変換)<br>1. `board_crud_rpc_handlers.dart` (`BoardCrudRpcHandlers`)<br>2. `board_workflow_rpc_handlers.dart` (`BoardWorkflowRpcHandlers`)<br>3. `board_decompose_squash_rpc_handlers.dart` (`BoardDecomposeSquashRpcHandlers`) | 1. `board_list`, `board_create`, `board_update`, `board_reorder`, `board_archive`, `board_delete`, `board_batch_delete`<br>2. `board_transition`, `board_answer_input`, `board_run_review`, `board_retry_integrate`<br>3. `board_decompose_preview`, `board_batch_create`, `board_plan_squash` |
| **`ContextGrowthRpcHandlers`**<br>(`context_growth_rpc_handlers.dart`: Facade) | 1. `context_inspect_rpc_handlers.dart` (`ContextInspectRpcHandlers`)<br>2. `growth_skills_rpc_handlers.dart` (`GrowthSkillsRpcHandlers`)<br>3. `persona_rpc_handlers.dart` (`PersonaRpcHandlers`) | 1. `context_inspect`, `context_reload`<br>2. `reflect`, `growth_status`, `skills_list`, `growth_timeline`, `growth_revert`, `skill_promote_shared`<br>3. `persona_list`, `persona_inspect`, `persona_create`, `persona_update`, `persona_delete` |
| **既存小規模ハンドラ（4 種）** | `vcs_stack_rpc_handlers.dart`, `workspace_rpc_handlers.dart`, `shared_board_rpc_handlers.dart`, `chat_rpc_handlers.dart` | 各クラスに `implements AcpRpcModule`（`registerRoutes`）を追加し、`AcpMethods.*` 定数で `AcpRpcRouter` へ自己登録する。 |

- **`AcpEventMapper` のカタログ化（`packages/agent_acp/lib/src/acp_syscall_catalog.dart` 新設）**:
  ```dart
  typedef AcpToolTitleFormatter = String Function(Map<String, dynamic> args);

  typedef AcpToolResultContentBuilder = List<Map<String, dynamic>>? Function({
    required Map<String, dynamic> args,
    required Map<String, dynamic>? resultValue,
    required List<Map<String, dynamic>> approvalContent,
    required String? Function(String? virtualPath) resolveHostForwardSlash,
    required SecretRedactor redactor,
  });

  class AcpSyscallDescriptor {
    const AcpSyscallDescriptor({
      required this.name,
      required this.kind,
      required this.formatTitle,
      this.isSubprocess = false,
      this.buildResultContent,
    });

    final String name;
    final String kind; // 'read' | 'search' | 'fetch' | 'edit' | 'think' | 'execute' | 'other'
    final AcpToolTitleFormatter formatTitle;
    final bool isSubprocess; // sys_spawn / sys_wait のみ true
    final AcpToolResultContentBuilder? buildResultContent;
  }

  /// 全標準 Syscall の ACP 表示メタデータを一元管理する不変カタログ ([D-1921])。
  final Map<String, AcpSyscallDescriptor> kAcpSyscallCatalog = ...;
  ```
  - `AcpEventMapper.mapToolKind(String toolName)`、`AcpEventMapper.formatToolTitle(String toolName, Map<String, dynamic> args)`、`_buildToolMeta`、`_buildToolResultContent` はすべて `kAcpSyscallCatalog[toolName]` を参照する（未登録カスタムツールは `kind: 'other'`, `title: toolName`, `isSubprocess: false`, 既定 JSON テキストブロックへフォールバック）。
  - **ACP Extensibility ルート純度維持**: `session/update` 通知の `params['update']` 直下には ACP v1 標準キーと `_meta` のみを置き、`fm_agent_os/actor`・`fm_agent_os/tool`・`fm_agent_os/jj`・`fm_agent_os/llmTelemetry` は `AcpMetaKeys.*` を用いて必ず `_meta` 配下に格納する。

#### ③ エラー時・キャンセル時・状態失効時の振る舞い
- **並行 `session/prompt` 競合と画像入力 Fail-Closed 拒否**:
  - `SessionPromptRpcHandlers.onSessionPrompt` は同一セッションでの実行中重複呼び出しを `-32000`（`PROMPT_ALREADY_ACTIVE`）で即時拒否し、画像ブロックに `uri` 指定や `data:` URL プレフィックスが含まれる場合は `invalidParams`（`-32602`）で Fail-Closed 拒否する。また通知・監査ログ・エラー応答に画像 Base64 が 0 バイトである既存保証を維持する。
- **`session/cancel` と承認待ちキャンセル連動**:
  - ターン実行中に `session/cancel` 通知を受信した場合、`actorManager.cancelPrompt` と `processRunner.cancelActiveTurn` が連動し、未決の `session/request_permission` があれば `_fm_agent_os/permission_cancelled` 通知をクライアントへ送出して `stopReason: "cancelled"` で正常応答する。

#### ④ 公開バレル／`src/` パス／純粋性テスト互換
- `AcpEventMapper` の公開静的メソッド `mapToolKind` / `formatToolTitle` および全インスタンスメソッドを維持する。
- `SessionRpcHandlers.parseSessionMcpServers` / `mergeMcpServers` / `extractPromptText` 等の静的ヘルパも既存シグネチャで維持する。

#### ⑤ `30_requirement.md` 受入条件の確認手順（`E1` / `E3`）
- **`E3`（コード照合）**:
  - 3 大 RPC ハンドラが上記サブハンドラへ分割され、`AcpEventMapper` の 3 つの `switch` が `acp_syscall_catalog.dart` に集約されていることを確認する。
- **`E1`（自動テスト）**:
  - `acp_rpc_router_and_syscall_catalog_test.dart` にて `SyscallCatalog.entriesByName.keys`（`sys_llm_chat` 等の内部専用を除く全露出ツール）が `kAcpSyscallCatalog` に漏れなく定義され、既存の `mapToolKind` / `formatToolTitle` 期待値と一致することを検証する。併せて `packages/agent_acp/test/` 全 RPC テストを実行する。

---

### [D-1922] CLI 層（`packages/agent_acp/lib/src/cli/`）の `CliSlashRegistry`・`CliArgsCursor`・`CliTurnExecutor` 導入とコマンド分割（対応: `REQ-08`）

#### ① 現状課題と対象ファイル
- **対象ファイル（すべて `packages/agent_acp/lib/src/cli/` 配下）**:
  - `cli_kanban_and_board_commands.dart`（1,720 行）
  - `cli_slash_commands.dart`（1,553 行）
  - `acp_cli_runner.dart`（1,329 行）
  - `cli_bot_persona_workspace_commands.dart`（913 行）
  - `cli_mode_and_session_state.dart`（449 行）
- **現状課題**:
  1. `CliSlashCommandHandler.tryHandle` が約 210 行の `if / else if` 連鎖を持ち、Bot モード専用コマンド一覧 `_botOnlyCommands`、ターン中実行可能コマンド判定 `isMidTurnControlCommand`、および `_writeModeHelp` の `/help` 出力文が別々に二重・三重管理されている。
  2. `/kanban`（14 サブコマンド）、`/board`（4 サブコマンド）、`/workspace`、`/reflect`、`/diff`、`/stack`、`/rpc` 等で、手書きの `for (var i = 0; i < args.length; i++)` フラグ解析ループ・UTF-8 ファイル読取・`JsonRpcException` エラー整形が 20 箇所以上重複している。
  3. `AcpCliRunner` 内に CLI 起動・バッチ処理・1:1 ターン送信・GroupChat ターン送信・画像添付ブロック構築・`context inspect` オフライン／RPC サブコマンドが混在している。

#### ② 変更後のファイル構成・クラス／主要メソッド IF・データフロー
**配置鉄則（`E3-3` 厳守）**: 新設するすべての CLI 分割ファイルは **必ず `packages/agent_acp/lib/src/cli/` 配下** に配置する（`lib/src/` 直下や `lib/src/server/` へ置くと `stdout` 純粋性検査 `E3-3` 違反となる）。

1. **CLI 共通基盤の新設（`packages/agent_acp/lib/src/cli/` 配下）**:
   - `cli_args_cursor.dart`:
     - `CliArgsCursor`: トークン列に対する `peek`, `takeNext()`, `takeFlagValue(String flag)`, `hasFlag(String flag)`, `remainingPositionals` 等を提供する宣言的フラグ解析カーソル。
     - `CliIoHelpers`: `readStrictUtf8File(String filePath)`（`Utf8Decoder(allowMalformed: false)` で厳格デコードし、`/board append --file` 等で勝手な `trim()` を行わない生文字列読取）、および `formatRpcError(StringSink out, String prefix, JsonRpcException e)`。
   - `cli_slash_registry.dart`:
     ```dart
     class CliSlashCommandSpec {
       const CliSlashCommandSpec({
         required this.name, // 例: '/kanban'
         this.aliases = const <String>[], // 例: ['/exit', '/q']
         this.botModeOnly = false,
         this.allowMidTurn = false,
         this.usage = '',
         this.summary = '',
         this.hiddenFromHelp = false,
         required this.execute,
       });

       final String name;
       final List<String> aliases;
       final bool botModeOnly;
       final bool allowMidTurn;
       final String usage;
       final String summary;
       final bool hiddenFromHelp;
       final Future<CliLineAction> Function(String trimmedLine, CliArgsCursor cursor) execute;
     }

     class CliSlashRegistry {
       void register(CliSlashCommandSpec spec);
       CliSlashCommandSpec? lookup(String commandToken);
       bool isMidTurnControlCommand(String commandToken);
       List<String> formatHelpLines({required bool isBotMode});
       Future<CliLineAction?> tryDispatch({
         required String trimmedLine,
         required bool isBotMode,
         required StringSink out,
       });
     }
     ```
     - `tryDispatch` が `spec.botModeOnly && !isBotMode` を一元チェックして既存の Bot モード必須エラー文言と `CliLineAction(failed: true)` を返し、`/help` も登録スペックから Mode A / Bot Mode 別に自動導出する。
   - `cli_attachment_manager.dart`（`CliAttachmentManager`）:
     - `/attach`, `/attachments`, `/detach` コマンド処理、拡張子／MIME 検証（`image/png`, `image/jpeg`, `image/webp`）、および送信時の Base64 コンテンツブロック組み立てを分離。
   - `cli_turn_executor.dart`（`CliTurnExecutor`）:
     - 1:1 通常ターン（`AcpMethods.sessionPrompt`）、グループチャットターン（`AcpMethods.groupChatSend`）、および `/answer` 再開ターン（`AcpMethods.sessionResume`）の実行・ターン中 `StdinLineRouter` フック装着／解除・`turnActive`/`groupTurnActive` フラグ管理・ターンサマリ出力を一元化する。
   - `context_inspect_subcommand.dart`（`ContextInspectSubcommand`）:
     - `AcpCliRunner._runContextInspectSubcommand` を独立クラスへ分離（AOT 単体実行環境互換を維持）。
2. **肥大コマンドクラスの機能別分割（`packages/agent_acp/lib/src/cli/` 配下）**:
   - `CliKanbanAndBoardCommands`（1,720 行）の分割:
     - `cli_kanban_read_commands.dart`（`CliKanbanReadCommands`: `list`, `show`, カード状態・統合ステータスタグ整形）
     - `cli_kanban_mutation_commands.dart`（`CliKanbanMutationCommands`: `create`, `update`, `transition`, `next`, `answer`, `continue`, `review`, `integrate`, `archive`, `delete`, `prune`, `plan-squash`）
     - `cli_shared_board_commands.dart`（`CliSharedBoardCommands`: `/board list|read|append|active`）
     - `cli_kanban_and_board_commands.dart`: 既存クラス `CliKanbanAndBoardCommands`（`handleKanban`, `handleBoard`）を 100% 維持する Facade とする。
   - `CliSlashCommandHandler`（1,553 行）の分割:
     - `cli_vcs_and_growth_commands.dart`（`CliVcsAndGrowthCommands`: `/stack`, `/diff`, `/rollback`, `/context`, `/reload`, `/skills`, `/growth`, `/reflect`）
     - `cli_session_control_commands.dart`（`CliSessionControlCommands`: `/model`, `/effort`, `/mode`, `/status`, `/pause`, `/resume`, `/kill`, `/ps`, `/cancel`, `/answer`, `/rpc`）
     - `cli_slash_commands.dart`: `CliSlashCommandHandler`（`isMidTurnControlCommand`, `attachMidTurnHandler`, `tryHandle`, `tryHandleSignalOrPsCommand`）を `CliSlashRegistry` 駆動の Facade として維持する。
   - `CliSessionState.updateConfigOptions`（`cli_mode_and_session_state.dart`）は Wave 1 の `WireConfigOptionsSnapshot` を用いてモデル選択・推論強度オプションを更新する。

#### ③ エラー時・キャンセル時・状態失効時の振る舞い
- **送信後タイムアウト時の自動再試行禁止（`shared_board_cli_ops.md` §3.2 `D-2` 厳守）**:
  - `/board append ... --timeout-ms <ms>` および `/rpc ... --timeout-ms <ms>` で `TimeoutException` が発生した場合、サーバー側で副作用が適用済みの可能性があるため、**絶対に自動再試行を行わず（送信フレーム数厳密 1 回）**、`TIMEOUT: UNKNOWN_OUTCOME` と `CliLineAction(failed: true)` を返して終了する。
- **共有ボード本文（`contentMarkdown`）非露出境界（`shared_board_cli_ops.md` §3.3 `D-3` 厳守）**:
  - `CliSharedBoardCommands` の `/board append`、`/board active`、全エラー出力（不正 UTF-8 含む）、および `CliSessionRenderer.handleSharedBoardEvent` では、応答内の `board['contentMarkdown']` を一切参照・出力せず `charCount` とメタデータのみを出力する（本文出力は明示的な `/board read` のみ）。
- **バッチ実行時の `--fail-on-error` / `--fail-fast` と添付ファイル保持**:
  - スラッシュコマンドや不正 UTF-8 ファイル読取が `CliLineAction(failed: true)` を返した場合、バッチモードの終了コード制御（`exitCode = 1`）へ正確に伝播させ、プロンプト送信前に失敗した場合は添付キュー `state.attachments` を勝手に消費・消失させない。

#### ④ 公開バレル／`src/` パス／純粋性テスト互換
- **テスト直接参照 7 パス（`packages/agent_acp/lib/src/cli/*`）の完全維持**:
  1. `package:agent_acp/src/cli/context_inspect_formatter.dart`
  2. `package:agent_acp/src/cli/cli_permission_and_stdin.dart`
  3. `package:agent_acp/src/cli/cli_session_renderer.dart`
  4. `package:agent_acp/src/cli/cli_slash_commands.dart`
  5. `package:agent_acp/src/cli/cli_kanban_and_board_commands.dart`
  6. `package:agent_acp/src/cli/cli_mode_and_session_state.dart`
  7. `package:agent_acp/src/cli/cli_bot_persona_workspace_commands.dart`
  上記 7 ファイル＋`acp_cli_runner.dart` はすべて同パス・同公開クラス／メソッドを維持する。
- **`E3-5` 必須 4 ファイル & 禁止バックドア語不在の厳守**:
  - `packages/agent_acp/lib/src/cli/` 直下に `acp_cli_runner.dart`, `cli_slash_commands.dart`, `cli_session_renderer.dart`, `cli_permission_and_stdin.dart` の 4 ファイルを必ず保持する。
  - **実装時の重要注意**: `E3-5` は `packages/agent_acp/lib/src/cli/**/*.dart` の生ファイル全文（コメント・ヘルプ文字列含む）を正規表現スキャンするため、SSRF 緩和やクラッシュ／フォールト注入を表す `30_requirement.md` §1.3 #5 指定の禁止キーワード群を、**「これは禁止されている」という説明コメントとしてであっても CLI ソースファイル内に一切記述してはならない**。

#### ⑤ `30_requirement.md` 受入条件の確認手順（`E1` / `E3`）
- **`E3`（コード照合）**:
  - 全分割 CLI ファイルが `packages/agent_acp/lib/src/cli/` 配下に置かれ、`CliSlashRegistry`・`CliArgsCursor`・`CliTurnExecutor` が導入されていること、テスト直接参照 7 パスと `E3-5` 必須 4 ファイルが維持されていることを確認する。
- **`E1`（自動テスト）**:
  - 新規単体テスト `packages/agent_acp/test/cli_slash_registry_and_args_cursor_test.dart`、既存の全 CLI テスト 7 本（`cli_foundation_fixes_and_rpc_test.dart`, `cli_kanban_and_shared_board_test.dart`, `cli_kanban_mainline_commands_test.dart`, `cli_mode_and_routing_test.dart`, `cli_personas_history_workspace_test.dart`, `cli_state_and_server_resume_test.dart`, `acp_reasoning_effort_and_cli_test.dart`）、および `stage3_architecture_and_purity_test.dart`（`E3-3`, `E3-5`）を実行し全件 pass を確認する。

---

## 3. Wave 5 詳細設計：Workbench 層整理（`REQ-09` / `[D-1923]`〜`[D-1924]`）

### [D-1923] `KanbanAcpBridge`（合算 3,336 行）の `part` 廃止と `BridgeTransportState` コンポジション 6 コンポーネント分解（対応: `REQ-09`）

#### ① 現状課題と対象ファイル
- **対象ファイル**:
  - `packages/agent_workbench/lib/src/kanban_acp_bridge.dart`（2,510 行）
  - `packages/agent_workbench/lib/src/kanban_acp_bridge_renewal.dart`（826 行、`part of 'kanban_acp_bridge.dart';`）
- **現状課題**:
  - 2 ファイルが `part` / `part of` で強結合し、25 個以上の private フィールドを全メソッドから直接読み書きする合算 3,336 行の巨大 GodClass となっている。
  - 内部で ①デーモンプロセス／Peer トランスポート状態、②マルチアクター Session プール、③Mode A の FIFO 実行キュー、④承認ブローカー（自動承認切替時の `allow_once` ドレイン含む）、⑤215 行の `if (method == ...)` 通知ルータ、⑥`getState()` 統合スナップショット集約、⑦約 40 本のドメイン RPC クライアントが混在している。

#### ② 変更後のファイル構成・クラス／主要メソッド IF・データフロー
- **`part 'kanban_acp_bridge_renewal.dart';` の完全廃止**:
  - `kanban_acp_bridge_renewal.dart` を廃止（削除）し、旧 `extension KanbanAcpBridgeRenewalRpc on KanbanAcpBridge` に定義されていた全 24 公開メソッドを `KanbanAcpBridge` クラス本体の通常インスタンスメソッドとして統合した上で、下記サブコンポーネントへ 1:1 委譲する（既存の呼び出し構文 `bridge.browseWorkspace(...)` 等と 100% ソース互換）。
- **新規作成コンポーネント構成（`packages/agent_workbench/lib/src/bridge/` 配下）**:
  （※`E3-4` / UI 純粋性テストのファイル名制約を守るため、`kanban_ui_*` で始まるファイル名は一切使用しない。）

| コンポーネント | ファイルパス（`packages/agent_workbench/lib/src/bridge/`） | 責務と主要メソッド |
| :--- | :--- | :--- |
| **共有トランスポート状態** (`BridgeTransportState`) | `bridge_transport_state.dart` | `WireJsonRpcPeer peer`, `Process? daemonProcess`, `cwd`, `botHome`, `recentWorkspaces`, `primaryContextId`, `isGroupChatActive`, `permissionPolicy`, `sessionId`, モデル／推論強度状態（`WireConfigOptionsSnapshot` で一括反映）, `jjChangeId`/`jjOpId`, `supportsBoardRpc`/`supportsStatusRpc`, 単一マスク境界 `emitEvent(Map<String, dynamic>)`, `requireSessionId()`, 4 段階クリーン `dispose()` |
| **① マルチアクター Session プール** (`BridgeActorSessionPool`) | `bridge_actor_session_pool.dart` | `_sessionsByActorKey`, `_actorBySessionId`, `_openingActorSessions`（同時オープン `Completer<String>` 重複抑止）, `_knownPersonaIds`, `connect()`, `ensureActorSession(...)`, `reopenPrimarySessionAfterModeSwitch()`, `clearForWorkspaceSwitch()` |
| **② Mode A FIFO 実行キュー** (`BridgeRunQueue`) | `bridge_run_queue.dart` | `KanbanQueuedRun` キュー管理、`hasActiveRun`, `queuedRunCount`, `enqueueRun(...)`, `_drainLoop()`（並行 `session/prompt` `-32000` 回避）、破棄時キューキャンセル |
| **③ 承認ブローカー** (`BridgePermissionBroker`) | `bridge_permission_broker.dart` | `KanbanPendingPermission` 管理、`handlePermissionRequest(params)`（自動承認モード時は即 `allow_once` 応答）、`setPermissionPolicy(...)`（自動承認有効化時の保留リクエスト一括 `allow_once` ドレイン）、`respondPermission(...)`、`cancelPendingPermissionsForRun(taskId)`、`handlePermissionCancelled(params)` |
| **④ デーモン通知ルータ** (`BridgeNotificationRouter`) | `bridge_notification_router.dart` | `AcpNotifications.*` 定数をキーとする宣言的ディスパッチマップ `Map<String, void Function(Map<String, dynamic> params)>`（`permission_cancelled`, `board_event`, `team_event`, `growth_event`, `chat_event`, `shared_board_event`, `persona_event`, `workspace_event`, `session/update` の 9 ハンドラ登録）により 215 行の `if` 連鎖を解消 |
| **⑤ スナップショット集約ビルダ** (`BridgeSnapshotBuilder`) | `bridge_snapshot_builder.dart` | `getState()`: `board_list`（`-32601` 時は Mode A `stack_list` へ透過フォールバック）、`persona_list`、`processes`、`status`、`runtime_settings_get`、保留承認一覧、実行キュー状態を合成して Web UI 初期／更新スナップショットを生成 |
| **⑥ ドメイン別 RPC Sub-Clients** | `bridge_board_rpc_client.dart`<br>`bridge_chat_workspace_rpc_client.dart`<br>`bridge_persona_growth_rpc_client.dart` | ・Board Sub-Client: `createCard`, `editCard`, `squash`, `syncStack`, `getDiff`, `createBoardCard`, `updateBoardCard`, `reorderBoardCards`, `decomposeBoardPreview`, `batchCreateBoardCards`, `transitionBoardCard`, `answerBoardInput`, `triggerBoardReview`, `boardRetryIntegrate`, `boardArchive`, `boardDelete`, `boardBatchDelete`, `boardPlanSquash`<br>・Chat/Workspace/SharedBoard Sub-Client: `sendChatPrompt`, `cancelChatPrompt`, `getChatHistory`, `sendGroupChat`, `cancelGroupChat`, `browseWorkspace`, `switchWorkspace`, `listSharedBoards`, `getSharedBoard`, `saveSharedBoard`, `activateSharedBoard`, `deleteSharedBoard`<br>・Persona/Growth/Runtime Sub-Client: `listPersonas`, `inspectPersona`, `reloadPersonaContext`, `createPersona`, `updatePersona`, `deletePersona`, `getGrowthTimeline`, `getGrowthStatus`, `revertGrowth`, `promoteSharedSkill`, `triggerReflect`, `setModel`, `setReasoningEffort`, `sendSignal`, `getRuntimeSettings`, `updateRuntimeSettings` |

- **`KanbanAcpBridge` Facade（`packages/agent_workbench/lib/src/kanban_acp_bridge.dart`）**:
  - `KanbanQueuedRun`, `KanbanPendingPermission`, `KanbanAcpBridge.spawn`, `KanbanAcpBridge.fromPeer`, 全公開ゲッタ（`cwd`, `botHome`, `permissionPolicy`, `autoApproveEnabled`, `recentWorkspaces`, `activeGroupChat`, `sessionId`, `currentReasoningEffort`, `availableReasoningEfforts`, `isBotMode`, `daemonPid`, `needsBootstrap`, `primaryRunPhase`, `isDisposed`, `hasActiveRun`, `queuedRunCount`, `events`, `daemonExitCode`）および上記全公開メソッドを 100% 維持する。

#### ③ エラー時・キャンセル時・状態失効時の振る舞い
- **デーモン子プロセス予期せぬ切断／クラッシュ時**:
  - `_daemonProcess.exitCode` 監視により予期せぬ終了を検知した際、`daemonExitCode` Future を完了させるとともに、保留中の `BridgePermissionBroker` 承認待機と `BridgeRunQueue` 待機ジョブをクリーンに失敗終了させ、UI 側が無限ハングしないことを保証する。
- **ワークスペース／Bot Home 切替時（`switchWorkspace` によるセッションキャッシュ失効）**:
  - `switchWorkspace` 成功時、`BridgeActorSessionPool` の旧スコープ `_sessionsByActorKey` / `_actorBySessionId` キャッシュと `cachedRuntimeSettings` を即座に無効化（失効クリア）し、デーモンが返した新プライマリセッション情報で `BridgeTransportState` を再初期化する。
- **旧世代／モックデーモン接続時の `-32601 Method not found` 透過フォールバック**:
  - `kanban_unit_and_security_test.dart` 等の Stage 3 モックデーモン（`board_*` / `status` 未実装）に接続した場合、`BridgeSnapshotBuilder` および `createBoardCard` 等が `e.code == -32601` を捕捉して `supportsBoardRpc = false` / `supportsStatusRpc = false` を記録し、自動的に `stack_list` / `stack_create` 経路へ透過フォールバックする既存互換を維持する。

#### ④ 公開バレル／`src/` パス／純粋性テスト互換
- `packages/agent_workbench/lib/agent_workbench.dart` の `export 'src/kanban_acp_bridge.dart';` から全既存型・全メソッドがそのまま利用可能。
- `E3-4` 準拠：`packages/agent_workbench` から `agent_kernel` / `agent_domain` / `agent_drivers` / `agent_runtime` / `agent_acp` への import は **0 件**（`package:agent_wire` と Dart 標準ライブラリのみ使用）。

#### ⑤ `30_requirement.md` 受入条件の確認手順（`E1` / `E3`）
- **`E3`（コード照合）**:
  - `kanban_acp_bridge_renewal.dart`（`part` / `part of`）が廃止され、`src/bridge/` 配下の `BridgeTransportState`＋6 コンポーネント構成と `KanbanAcpBridge` Facade へ整理されていることを確認する。
- **`E1`（自動テスト）**:
  - `packages/agent_workbench/test/` 全 12 テストファイル（`kanban_unit_and_security_test.dart`, `kanban_daemon_e2e_test.dart`, `kanban_bot_workbench_e2e_test.dart` 等）および新規 `bridge_router_and_server_routes_test.dart` を実行し全件 pass を確認する。

---

### [D-1924] `KanbanServer`（1,336 行）の宣言的 HTTP ルートテーブル・`WireJsonParamsReader` 統合・エラー変換テーブル化（対応: `REQ-09`）

#### ① 現状課題と対象ファイル
- **対象ファイル**: `packages/agent_workbench/lib/src/kanban_server.dart`（1,336 行）
- **現状課題**:
  - `_handleGetApi`（10 ルート）と `_handleMutatingApi`（40 ルート・726 行）が単一の巨大 `switch (path)` になっており、各ルートで `(body['key'] as String?)?.trim()` や `int.tryParse` 等の手書きパラメータ検証が繰り返されている。
  - `_sendRpcError`（75 行）が `reason == '...' || reason == '...'` の長大な `if / else if` 条件式で HTTP ステータスコード（`403` / `404` / `409` / `400`）を判定している。

#### ② 変更後のファイル構成・クラス／主要メソッド IF・データフロー
- **新規作成ファイル（`packages/agent_workbench/lib/src/server/` 配下、`kanban_ui_*` 命名厳禁）**:
  1. `kanban_api_router.dart`:
     ```dart
     class KanbanApiContext {
       const KanbanApiContext({
         required this.request,
         required this.bridge,
         required this.query, // WireJsonParamsReader (GET queryParameters ラッパ)
         required this.body,  // WireJsonParamsReader (POST JSON body ラッパ)
         required this.requestShutdown,
       });

       final HttpRequest request;
       final KanbanAcpBridge bridge;
       final WireJsonParamsReader query;
       final WireJsonParamsReader body;
       final void Function() requestShutdown;
     }

     typedef KanbanApiHandler = Future<Map<String, dynamic>> Function(
       KanbanApiContext ctx,
     );

     class KanbanApiRouter {
       void register(String method, String path, KanbanApiHandler handler);
       void registerGet(String path, KanbanApiHandler handler) =>
           register('GET', path, handler);
       void registerPost(String path, KanbanApiHandler handler) =>
           register('POST', path, handler);

       KanbanApiHandler? lookup(String method, String path);
       bool hasPath(String path);
       Iterable<(String method, String path)> get registeredRoutes;
     }

     /// WireJsonRpcException の `data.reason` / `data.code` から HTTP ステータスへの宣言的変換テーブル ([D-1924])。
     final class KanbanRpcErrorStatusMapper {
       static const Set<String> forbiddenReasons = <String>{ ... }; // 403
       static const Set<String> conflictReasons = <String>{ ... };  // 409
       static const Set<String> notFoundReasons = <String>{ ... };  // 404

       static ({int statusCode, Map<String, dynamic> body}) mapException(
         WireJsonRpcException e,
       );
     }
     ```
  2. ドメイン別ルート登録モジュール（3 ファイル）:
     - `kanban_board_routes.dart`（`registerKanbanBoardRoutes(KanbanApiRouter router)`: `/api/cards`, `/api/cards/run`, `/api/cards/edit`, `/api/diff`, `/api/squash`, `/api/board/{create,update,reorder,decompose,batch_create,transition,answer,review,retry_integrate,archive,delete,batch_delete,plan_squash}`）
     - `kanban_chat_workspace_routes.dart`（`registerKanbanChatWorkspaceRoutes(KanbanApiRouter router)`: `GET /api/state`, `GET /api/workspace/browse`, `POST /api/workspace/switch`, `GET /api/chat/history`, `POST /api/chat/{send,cancel,group/send,group/cancel}`, `GET /api/shared_boards`, `GET /api/shared_boards/get`, `POST /api/shared_boards/{save,activate,delete}`）
     - `kanban_persona_growth_system_routes.dart`（`registerKanbanPersonaGrowthSystemRoutes(KanbanApiRouter router)`: `GET /api/personas`, `GET /api/personas/inspect`, `POST /api/personas/{reload,create,update,delete}`, `GET /api/growth/{timeline,status}`, `POST /api/growth/{revert,reflect}`, `POST /api/skills/promote`, `POST /api/model`, `POST /api/reasoning_effort`, `POST /api/signal`, `POST /api/permissions/{policy,respond}`, `GET /api/settings/runtime`, `POST /api/settings/runtime`, `POST /api/shutdown`）
- **`KanbanServer` 本体（`packages/agent_workbench/lib/src/kanban_server.dart`）の維持事項**:
  - `KanbanServer.start({required KanbanAcpBridge bridge, int port = 0, StringSink? out, StringSink? err, Stream<List<int>>? watchStdin, bool handleSignals = false})`、`maxJsonBodyBytes`（18 MiB）、`port`、`url`、`csrfToken`、`done`、`shutdown()` を完全維持する。
  - **静的純粋性検査対応（最重要）**: `HttpServer.bind(InternetAddress.loopbackIPv4, port)` の呼び出しは **必ず `packages/agent_workbench/lib/src/kanban_server.dart` ファイル内に直接保持** し、同ファイル内（コメント含む）に禁止バインド文字列を一切含めない。

#### ③ エラー時・キャンセル時・状態失効時の振る舞い
- **CSRF 違反・ペイロード上限超過・HTTP メソッド不正・パラメータ不正**:
  1. `/api/*` 全リクエストに対し、ルート検索より先に `_csrf.validateHttpRequest(request, port, requireToken: true)` を実行し、失敗時は `403 Forbidden` を返す。
  2. `GET` / `POST` 以外のメソッド（`PUT`, `DELETE` 等）で `/api/*` が呼ばれた場合は従来通り `405 Method Not Allowed`、未知の `GET` / `POST` パスは `404 Not Found` を返す。
  3. `POST` ボディが `maxJsonBodyBytes`（18,874,368 bytes）を超過した場合は `413 Payload Too Large`、不正 JSON または `WireJsonParamsReader` の必須キー欠落・型違反（`FormatException`）は `400 Bad Request`、`WireJsonRpcException` は `KanbanRpcErrorStatusMapper` に従って `403` / `404` / `409` / `400` を正確に返す。
- **`POST /api/shutdown` および `stdin` EOF 連鎖終了**:
  - `POST /api/shutdown` は先に `200 {"ok": true}` レスポンスをフラッシュしてから非同期で `shutdown()`（全 WebSocket クライアント close → HTTP server close → `bridge.dispose()` による子デーモン終了）を実行する。

#### ④ 公開バレル／`src/` パス／純粋性テスト互換
- **`E3-4` / Workbench UI & Security テスト不変条件の完全遵守**:
  1. **Engine / ACP 依存 0 件**: `packages/agent_workbench` の `pubspec.yaml` および全推移的 import に `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`, `agent_acp` が 0 件であること。
  2. **推移的訪問 Dart ファイル数 `>= 8`**: `bin/acp_kanban_app.dart` から辿れる Dart ファイル数は基準版以上に増加し `>= 8` を確実に満たす。
  3. **`kanban_ui_*` ファイル名単一制約**: `packages/agent_workbench/lib/**` 内で `kanban_ui_` で始まる `.dart` ファイルは自動生成物 `kanban_ui_assets.dart` 1 本のみ（`kanban_ui_script.dart` / `kanban_ui_styles.dart` 等は不在、`web/` 10 ファイルと `mise run web:check` で byte-for-byte 一致）。
  4. **Loopback 固定**: `packages/agent_workbench/lib/src/kanban_server.dart` が実在し `InternetAddress.loopbackIPv4` を含み、禁止ワイルドカード IP 表現（コメント含む）を含まない。
  5. **`E3-5` バックドア語不在**: `packages/agent_workbench/bin/acp_kanban_app.dart` および `packages/agent_workbench/lib/src/**/*.dart` 全文（コメント含む）に、`30_requirement.md` §1.3 #5 の禁止キーワード群を一切記述しない。

#### ⑤ `30_requirement.md` 受入条件の確認手順（`E1` / `E3`）
- **`E3`（コード照合）**:
  - `kanban_server.dart` の HTTP ディスパッチが全 50 ルート（GET 10 + POST 40）を網羅する宣言的 `KanbanApiRouter` と `KanbanRpcErrorStatusMapper` へ整理され、`kanban_server.dart` 内に `InternetAddress.loopbackIPv4` が保持され、`src/` 配下に `kanban_ui_assets.dart` 以外の `kanban_ui_*` ファイルが存在しないことを確認する。
- **`E1`（自動テスト）**:
  - `mise run web:check`、`packages/agent_workbench/test/kanban_workbench_ui_test.dart`、`packages/agent_workbench/test/kanban_unit_and_security_test.dart`、新規 `bridge_router_and_server_routes_test.dart`（全 50 ルート登録重複ゼロ・CSRF ゲート・ステータス変換検証）、および `stage3_architecture_and_purity_test.dart`（`E3-4`, `E3-5`）を実行し全件 pass を確認する。

---

## 4. 横断互換・単体テスト補強・段階検証・ドキュメント同期設計（`REQ-10` / `[D-1925]`）

### [D-1925] Wave 1〜5 横断の公開 12 バレル＆テスト直接参照 17 `lib/src/` パス互換マトリクス・検証ゲート・`docs/architect.md` 同期方針（対応: `REQ-10`）

#### ① 現状課題と対象ファイル
- **対象範囲**: 全 7 パッケージの公開バレル全 12 ファイル、既存テスト 151 ファイル（うち `lib/src/` 直接 import を持つ 11 テストファイル・25 import 文・17 パス）、ビルド成果物 3 `.exe`（`build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`）、および `docs/architect.md`。
- **現状課題**:
  - Wave 1〜5 にわたって約 30 個以上の巨大ファイルを分解する際、公開バレルの再エクスポート漏れ、テスト直接参照 `lib/src/` パスの移動・欠落、純粋性静的検査（`E3-1`〜`E3-5`）の正規表現抵触、あるいは古い `build/*.exe` が残ったまま AOT 単体テストや E2E テストを走らせる不整合リスクを防ぎ切る横断ガードレールが必要である。

#### ② 変更後の互換マトリクス・テスト補強・段階検証フロー

##### (A) 全 7 パッケージ・公開 12 バレル完全互換マトリクス
パッケージ間の `lib/src/` 直接参照は **引き続き 0 件** とし、以下の全 12 公開バレルの既存公開シンボル（クラス・列挙型・関数・定数・typedef）を 100% 維持する。

| # | パッケージ | 公開バレルパス | Wave | 互換維持・追加公開契約 |
| :-: | :--- | :--- | :-: | :--- |
| 1 | `agent_wire` | `packages/agent_wire/lib/agent_wire.dart` | Wave 1 | 既存 8 export + `agentWirePackageVersion` 維持。`acp_protocol_constants.dart`（`AcpMethods`, `AcpNotifications`, `AcpMetaKeys`）、`wire_config_options.dart`（`WireConfigOptionsSnapshot`）、`wire_json_params_reader.dart`（`WireJsonParamsReader`）を追加 export。 |
| 2 | `agent_kernel` | `packages/agent_kernel/lib/agent_kernel.dart` | Wave 1 | 既存 26 export + `agentKernelPackageVersion` 維持。`page_types.dart` / `vfs_namespace.dart` / `syscall_gate.dart` / `quota.dart` 分割後も全既存シンボルを再 export。 |
| 3 | `agent_domain` | `packages/agent_domain/lib/agent_domain.dart` | Wave 1 | 既存 10 export + `agentDomainPackageVersion` 維持。`src/board_card.dart` が `src/board/*` 6 ファイルを再 export。 |
| 4 | `agent_drivers` | `packages/agent_drivers/lib/agent_drivers.dart` | Wave 2 | メインバレル（5 サブバレル＋監査・共通・Exec・Jobs・Media・Memory・Session 全 export + `agentDriversWorkspaceBanner`）を 100% 維持。 |
| 5 | `agent_drivers` | `packages/agent_drivers/lib/fs_jj_drivers.dart` | Wave 2 | 既存 23 export（`JjMainlineMergeOps`, `BoardCardMarkdownCodec`, `WorkspacePageFreshnessChecker` 等）を維持。 |
| 6 | `agent_drivers` | `packages/agent_drivers/lib/llm_drivers.dart` | Wave 2 | 既存 19 export（全ドライバ・`LlmChatSyscallExecutor`・`ModelCatalogService`・`ModelsConfig` 等）を維持＋新カタログ／Strategy を export。 |
| 7 | `agent_drivers` | `packages/agent_drivers/lib/mcp_drivers.dart` | — | 既存 3 export 維持。 |
| 8 | `agent_drivers` | `packages/agent_drivers/lib/skill_drivers.dart` | — | 既存 10 export 維持。 |
| 9 | `agent_drivers` | `packages/agent_drivers/lib/web_drivers.dart` | — | 既存 4 export 維持。 |
| 10 | `agent_runtime` | `packages/agent_runtime/lib/agent_runtime.dart` | Wave 3/4 | 既存 40 export + `agentRuntimeWorkspaceBanner` 維持。`persona_directory_router.dart`, `syscall_catalog.dart`, `syscall_access_guard.dart` 等を追加 export。 |
| 11 | `agent_acp` | `packages/agent_acp/lib/agent_acp.dart` | Wave 5 | 既存 6 export + `agentAcpWorkspaceBanner` 維持。 |
| 12 | `agent_workbench` | `packages/agent_workbench/lib/agent_workbench.dart` | Wave 5 | 既存 5 export（`kanban_acp_bridge.dart`, `kanban_cli_runner.dart`, `kanban_csrf.dart`, `kanban_server.dart`, `kanban_ui_assets.dart`）を 100% 維持。 |

##### (B) テスト直接参照 17 `lib/src/` パス（11 テストファイル・25 import 文）完全互換マトリクス

| # | 維持必須 `lib/src/` パス | 直接 import している既存テストファイル | 担当 Wave | 維持方式 |
| :-: | :--- | :--- | :-: | :--- |
| 1 | `package:agent_runtime/src/process_runner.dart` | `packages/agent_runtime/test/lead_agent_loop_test.dart` | Wave 4 (`[D-1919]`) | 本体維持＋`runner/agent_loop_events.dart` を `export` |
| 2 | `package:agent_drivers/src/common/atomic_file_writer.dart` | `packages/agent_drivers/test/common_foundation_test.dart` | Wave 2 | 同パス維持 |
| 3 | `package:agent_drivers/src/common/ip_address_guard.dart` | `packages/agent_drivers/test/common_foundation_test.dart` | Wave 2 | 同パス維持 |
| 4 | `package:agent_drivers/src/common/shell_tokenizer.dart` | `packages/agent_drivers/test/common_foundation_test.dart` | Wave 2 | 同パス維持 |
| 5 | `package:agent_drivers/src/common/utf8_text_guard.dart` | `packages/agent_drivers/test/common_foundation_test.dart` | Wave 2 | 同パス維持 |
| 6 | `package:agent_drivers/src/common/yaml_frontmatter_parser.dart` | `packages/agent_drivers/test/common_foundation_test.dart` | Wave 2 | 同パス維持 |
| 7 | `package:agent_drivers/src/llm/llm_env_loader.dart` | `models_config_and_catalog_test.dart`, `open_ai_compat_base_test.dart` | Wave 2 | 同パス維持 |
| 8 | `package:agent_drivers/src/llm/model_catalog_service.dart` | `packages/agent_drivers/test/models_config_and_catalog_test.dart` | Wave 2 | Facade / `export` 維持 |
| 9 | `package:agent_drivers/src/llm/models_config.dart` | `packages/agent_drivers/test/models_config_and_catalog_test.dart` | Wave 2 | Facade / `export` 維持 |
| 10 | `package:agent_drivers/src/llm/open_ai_compat_driver.dart` | `packages/agent_drivers/test/open_ai_compat_base_test.dart` | Wave 2 | 本体 / `export` 維持 |
| 11 | `package:agent_acp/src/cli/context_inspect_formatter.dart` | `packages/agent_acp/test/acp_reasoning_effort_and_cli_test.dart` | Wave 5 (`[D-1922]`) | 同パス維持 |
| 12 | `package:agent_acp/src/cli/cli_permission_and_stdin.dart` | `cli_foundation_fixes_and_rpc_test.dart`, `cli_kanban_mainline_commands_test.dart` | Wave 5 (`[D-1922]`) | 同パス維持（`E3-5` 必須） |
| 13 | `package:agent_acp/src/cli/cli_session_renderer.dart` | `cli_foundation_fixes_and_rpc_test.dart`, `cli_kanban_mainline_commands_test.dart`, `cli_mode_and_routing_test.dart` | Wave 5 (`[D-1922]`) | 同パス維持（`E3-5` 必須） |
| 14 | `package:agent_acp/src/cli/cli_slash_commands.dart` | `cli_foundation_fixes_and_rpc_test.dart`, `cli_kanban_mainline_commands_test.dart` | Wave 5 (`[D-1922]`) | `CliSlashCommandHandler` Facade 維持（`E3-5` 必須） |
| 15 | `package:agent_acp/src/cli/cli_kanban_and_board_commands.dart` | `cli_kanban_and_shared_board_test.dart`, `cli_kanban_mainline_commands_test.dart` | Wave 5 (`[D-1922]`) | `CliKanbanAndBoardCommands` Facade 維持 |
| 16 | `package:agent_acp/src/cli/cli_mode_and_session_state.dart` | `cli_kanban_and_shared_board_test.dart`, `cli_personas_history_workspace_test.dart`, `cli_state_and_server_resume_test.dart` | Wave 5 (`[D-1922]`) | 同パス維持 |
| 17 | `package:agent_acp/src/cli/cli_bot_persona_workspace_commands.dart` | `packages/agent_acp/test/cli_personas_history_workspace_test.dart` | Wave 5 (`[D-1922]`) | 同パス維持 |

##### (C) 新規抽出内部コンポーネントの単体テスト追加方針
既存の 151 テストファイルは **アサーションの緩和・削除を一切行わず** そのまま回帰ゲートとして維持した上で、各 Wave で抽出した主要内部基盤に対して集中的な単体テストを追加する：
- Wave 1: `packages/agent_wire/test/`（`AcpMethods` / `WireJsonParamsReader` / `WireConfigOptionsSnapshot` 境界値テスト）、`agent_kernel/test/`、`agent_domain/test/`
- Wave 2: `packages/agent_drivers/test/`（`LlmProviderStrategy` / `ModelFamilySpec` / Clean Page Replay Strategy / `BoardCardMarkdownCodec` ラウンドトリップ同期テスト）
- Wave 3: `packages/agent_runtime/test/ledger_transaction_and_validator_test.dart`（`LedgerTransaction` 保存失敗ロールバック・ロック解放後イベント順序・再入安全性・`CardMutationValidator` 共通検証）
- Wave 4: `packages/agent_runtime/test/syscall_catalog_and_access_guard_test.dart`、`derive_child_session_and_primitives_test.dart`
- Wave 5: `packages/agent_acp/test/acp_rpc_router_and_syscall_catalog_test.dart`、`cli_slash_registry_and_args_cursor_test.dart`、`packages/agent_workbench/test/bridge_router_and_server_routes_test.dart`

##### (D) 完了時の `docs/architect.md` 同期方針
全実装と独立受け入れ対象の確認が揃う最終完了処理（または最終 WP）において、`docs/architect.md` を確認済みの実装構造（As-Built）に合わせて同期する：
- §1「各パッケージの責務」に、リファクタリング後の主要内部アーキテクチャ構成（`agent_wire` 共通プロトコル定数／リーダ、`agent_drivers` の `LlmProviderStrategy` & `ModelFamilySpec`、`agent_runtime` の `LedgerTransaction` Unit of Work・9 台帳サービス・`SyscallCatalog`・`deriveChildSession`、`agent_acp` の `AcpRpcRouter`・`AcpSyscallDescriptor`・`CliSlashRegistry`、`agent_workbench` の 6 コンポーネント `KanbanAcpBridge`・宣言的 `KanbanApiRouter`）を簡潔に反映する。
- 検討経緯・Wave 分割計画・レビュー履歴はプランディレクトリ内に留め、`docs/architect.md` には確定した実装事実のみを記載する。

#### ③ エラー時・キャンセル時・状態失効時の振る舞い（ビルド成果物 Stale 失効対策）
- **旧 `build/agent_os_daemon.exe` 優先解決による状態失効リスクの防止**:
  - `KanbanCliRunner.resolveDaemonLaunch` および `AcpCliRunner.resolveDaemonLaunch` は `build/agent_os_daemon.exe` が存在すると Dart スクリプトより優先して起動する仕様である。また `stage3_architecture_and_purity_test.dart` の後半グループ（`Stage 3 E1 AOT 3-Binary Standalone & NDJSON Purity [D-324]`）は `build/` 配下の 3 本の `.exe` を直接実行する。
  - したがって、リファクタリング後の最終検証・受け入れ判定前には **必ず `mise run build` を実行して 3 本の `.exe` を最新ソースから再コンパイルし、旧バイナリキャッシュを失効更新してから** `stage3_architecture_and_purity_test.dart` を実行する手順を必須化する。

#### ④ 公開バレル／`src/` パス／純粋性テスト互換
- `E3-1`〜`E3-5`、`kanban_workbench_ui_test.dart`、`kanban_unit_and_security_test.dart` の全純粋性・セキュリティ静的検査項目（`vfs_namespace.dart` 単一 `dart:io`、`child_isolate_bootstrap.dart` / `sub_agent_worker.dart` の `JjDriver` 不在、`jj_driver.dart` 単一 `final AsyncMutex _mutex`、非 CLI `stdout` 0 件、`reasoning_effort_wire.dart` の `package:` import 0 件、`kanban_ui_assets.dart` 単一 `kanban_ui_*` ファイル、`kanban_server.dart` の `InternetAddress.loopbackIPv4`、CLI 必須 4 ファイルと禁止バックドア語 0 件）を 1 件の例外・緩和もなく維持する。

#### ⑤ `30_requirement.md` 受入条件の確認手順（`E1` / `E3`）
1. **各 Wave（Wave 1〜5）完了節目の段階検証手順（`E1`）**:
   ```powershell
   # 1. 全 7 パッケージ静的解析（エラー・警告 0 件）と Web アセット完全一致確認
   mise run analyze
   mise run web:check

   # 2. アーキテクチャ純粋性・セキュリティ静的検査（E3-1〜E3-5）の即時確認
   mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "Stage 3 E3"

   # 3. 該当 Wave 対象パッケージ＋下流パッケージ（または全 7 パッケージ）自動テスト実行
   mise run test
   ```
2. **最終統合および `REQ-10` 受け入れ確認手順（`E1` + `E3`）**:
   ```powershell
   # Step 1: analyze + web:check + 全 7 パッケージ全自動テスト一括実行
   mise run check

   # Step 2: 最新リファクタリング後ソースから Windows 単体 AOT 3 バイナリを再生成
   mise run build

   # Step 3: E3-1〜E3-5 純粋性検査 ＆ dart/mise 除外クリーン PATH 下の AOT 3 バイナリ単体起動・
   #         並列 WorkspaceWorker + stdio MCP 下の stdout 100% NDJSON 純度＆秘密マスク検証
   mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart
   ```
   - **`E3`（コード・差分照合）**:
     - `git status` / `git diff` により、上記 (A) 公開 12 バレル・(B) テスト直接参照 17 `lib/src/` パスの互換維持、既存 151 テストファイルの不当な条件緩和がないこと、および `docs/architect.md` が実装後の構成と整合していることを確認する。
