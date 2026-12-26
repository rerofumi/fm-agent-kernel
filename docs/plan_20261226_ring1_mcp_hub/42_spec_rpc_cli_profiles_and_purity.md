# 42. 詳細設計 — Plane 2 RPC・ACP/CLI 連携・確定 3 段階プロファイル・純粋性・As-Built

- **親文書**: [40_specification.md](./40_specification.md)
- **対応 REQ**: `REQ-02` (AC3), `REQ-07`, `REQ-08`, `REQ-09`
- **定義する設計項目**: `[D-2812]`〜`[D-2815]`

---

## D-2812: Plane 2 管理 RPC・`serviceStatus.mcp_hub`・`mcp_hub.*` EventBus・非マウント `-32601`

- **対応 REQ**: `REQ-07` (AC1)
- **対象ファイル**:
  - `packages/agent_wire/lib/src/acp_protocol_constants.dart`（`AcpMethods` に 4 定数追加）
  - `packages/agent_mcp_hub/lib/src/rpc/mcp_hub_rpc_handlers.dart`（新規）
  - `packages/agent_mcp_hub/lib/src/mcp_hub_system_service.dart`（`registerRpcRoutes`, `contributeStatus`）

### 1. Plane 2 管理 RPC（4 ルート → フル構成 **64 RPC ルート**）

| メソッド名（`AcpMethods` 定数） | リクエスト `params` | レスポンス（すべて秘密値マスク済み） |
| :--- | :--- | :--- |
| **`_fm_agent_os/mcp_hub/status`** (`mcpHubStatus`) | `{cwd?, agentHomeDir?, sessionId?}` | `{serviceId: 'mcp_hub', configuredCount, connectedCount, idleCount, failedCount, totalCachedTools, defaultIdleTimeoutSeconds, servers: [{name, transportType, status, cachedToolCount, idleSeconds?, lastError?}]}` |
| **`_fm_agent_os/mcp_hub/servers`** (`mcpHubServers`) | `{cwd?, agentHomeDir?, sessionId?}` | `{servers: [{name, transportType, source, status, cachedToolCount, idleTimeoutSeconds, allowPrivateNetwork, approvalPolicy, spec: <toJson(redactEnvValues: true)>}]}` |
| **`_fm_agent_os/mcp_hub/reload`** (`mcpHubReload`) | `{cwd?, agentHomeDir?, sessionId?}` | 設定ファイルを再読込し、変更・削除されたサーバーの既存接続を切断して再検証結果を返す（Lazy 維持のため新規起動は 0 件）。`{reloaded: true, configuredCount, disconnectedServers: [...]}`。不正設定時は `-32602 (EINVAL: INVALID_MCP_HUB_CONFIG)`。 |
| **`_fm_agent_os/mcp_hub/disconnect`** (`mcpHubDisconnect`) | `{server?: string, all?: bool, cwd?, agentHomeDir?, sessionId?}` | `server` 指定時は当該サーバーを、`all: true`（または `server` 省略）時は全接続中サーバーをクリーン切断（`stdio` 0 残留 / `http` `DELETE`）。`{disconnected: [...], remainingConnected: <int>}`。未知サーバー指定時は `-32602 (ENOENT: MCP_SERVER_NOT_FOUND)`。 |

- **フル構成 RPC ルート数**: コア 26 ＋ Ring 1 38（`kanban` 20 + `shared_board` 5 + `observer` 2 + `growth` 5 + `conference` 2 + **`mcp_hub` 4**）= **64 RPC ルート**。
- **非マウント時 Fail-Closed**: `--profile core` または `--disable-service mcp_hub` で `mcp_hub` が非マウントの場合、上記 4 RPC はすべて `AcpRpcRouter` が JSON-RPC **`-32601 Method not found`** を返す。

### 2. `_fm_agent_os/status` (`serviceStatus.mcp_hub`) と `SystemEventBus` (`mcp_hub.*`)
- `McpHubSystemService.contributeStatus({session})` は `{'serviceStatus': {'mcp_hub': {'configuredCount': ..., 'connectedCount': ..., 'totalCachedTools': ...}}}` を返却する（`AcpServer` が既存ディープマージで `serviceStatus.mcp_hub` へ統合）。
- `ScopedEventBus`（所有権 `'mcp_hub.*'`）へ以下の JSON 互換イベントを配信する（**`env[].value` / `headers[].value` およびツール生引数は一切含めない**）：
  - `mcp_hub.server.connected`（`{server, transportType, toolCount}`）
  - `mcp_hub.server.disconnected`（`{server, transportType, reason: 'idle'|'manual'|'reload'|'dispose'|'error'}`）
  - `mcp_hub.server.error`（`{server, reason, message (秘密マスク済み)}`）
  - `mcp_hub.tools_refreshed`（`{server, toolCount}`）

### 3. 確認手順（`REQ-07` AC1）
- `packages/agent_acp/test/mcp_hub_service_integration_test.dart` にて、4 RPC の往復・`serviceStatus.mcp_hub` 集計・`mcp_hub.*` EventBus 受信・`headers`/`env` マスク・非マウント時 `-32601` を検証（`E1`）。

---

## D-2813: ACP `initialize` `mcpCapabilities`・`session/new` `mcpServers` 連携・CLI `/mcp` コマンド

- **対応 REQ**: `REQ-02` (AC3), `REQ-07` (AC2)
- **対象ファイル**:
  - `packages/agent_acp/lib/src/server/session_lifecycle_rpc_handlers.dart`
  - `packages/agent_acp/lib/src/server/acp_bootstrap_wiring.dart`（`ServiceSessionCompilationContext(sessionMcpServers: ...)` 組立）
  - `packages/agent_acp/lib/src/server/acp_host_interfaces.dart` / `packages/agent_acp/lib/src/acp_server.dart`（`bool isServiceMounted(String serviceId)` 公開）
  - `packages/agent_acp/lib/src/cli/cli_mcp_commands.dart`（新規）
  - `packages/agent_acp/lib/src/cli/cli_slash_commands.dart`

### 1. ACP `initialize` と `session/new` 連携
- **`onInitialize`**:
  - `host.isServiceMounted('mcp_hub') == true` のとき、`agentCapabilities` に以下を含める：
    ```json
    "mcpCapabilities": {
      "http": true,
      "sse": false
    }
    ```
  - `mcp_hub` 非マウント時（`--profile core` / `--disable-service mcp_hub`）は `mcpCapabilities` を省略（または `{"http": false, "sse": false}` ではなく ACP 標準の未宣言＝HTTP 非対応）とし、クライアントへ HTTP MCP 能力を誤宣伝しない。
- **`parseSessionMcpServers`（`session/new`）**:
  - `type` 省略または `'stdio'`: `name`, `command` 必須、任意 `args`, `env`, `cwd` をパース。
  - `type == 'http'`: `name`, `url`（非空文字列）必須、任意 `headers`（`[{name, value}]` 配列）、任意 `allowPrivateNetwork`（`bool`）、任意 `idleTimeoutSeconds`（正の整数）をパースして `McpServerSpec.http(...)` を生成。
  - 未対応トランスポート（例: `'sse'`）: `-32602`、`data: {'code': 'EINVAL', 'reason': 'UNSUPPORTED_MCP_TRANSPORT'}` で Fail-Closed 拒否。
  - 重複サーバー名: `-32602`、`data: {'code': 'EINVAL', 'reason': 'DUPLICATE_MCP_SERVER_NAME'}` で Fail-Closed 拒否。
  - **Eager 接続の完全廃止と共有／セッション限定スコープの分離（`REQ-01` AC2 整合）**:
    - `onSessionNew` から `bootstrap.connectMcpServers(...)` を撤去する。
    - `session_lifecycle_rpc_handlers.dart`（および `acp_bootstrap_wiring.dart`）において、CLI `--mcp-server`（`host.config.mcpServers`）と `session/new` `mcpServers`（`sessionMcpSpecs`）を `mergeMcpServers(...)` で事前合体**しない**。
    - CLI `--mcp-server` 分は `AcpServer` 初期化時に `McpHubSystemService(cliMcpServers: config.mcpServers)` のブローカ共有スコープへ一元化し、複数セッション間で安全に単一接続共有する。
    - `session/new` で渡された `sessionMcpSpecs` のみを `KernelBootstrapConfig.mcpServers` 経由で `packages/agent_acp/lib/src/server/acp_bootstrap_wiring.dart` の `ServiceSessionCompilationContext(sessionMcpServers: ...)` へ設定して `McpHubSystemService.contributeToSession` へ Lazy 登録する（オフライン `ContextInspectionService` では空リスト既定値を使用）。`session/new` で CLI と同名サーバーが指定された場合のみ、`McpHubBroker` の優先順位解決（`[D-2808]`）により当該セッション限定で上書きする。

### 2. CLI `/mcp` コマンド（`CliMcpCommands`）
- `CliSlashCommandHandler._buildRegistry()` へ `/mcp` を登録（Single Mode / Bot Mode 双方で利用可能、`botModeOnly: false`、ヘルプカテゴリ `'Diagnostics'` または `'Session & Model'`）：
  - `/mcp` または `/mcp status`: `_fm_agent_os/mcp_hub/status` を呼び出し、登録数・接続数・ツール総数・各サーバーの状態（`name`, `transportType`, `status`, `cachedToolCount`）を表示。
  - `/mcp servers`: `_fm_agent_os/mcp_hub/servers` を呼び出し、設定ソース・トランスポート・マスク済み詳細を表示。
  - `/mcp reload`: `_fm_agent_os/mcp_hub/reload` を呼び出し再読込結果を表示。
  - `/mcp disconnect [<server>|all]`: `_fm_agent_os/mcp_hub/disconnect` を呼び出し切断結果を表示。
  - 不正サブコマンド: `Usage: /mcp [status|servers|reload|disconnect [<server>|all]]` を表示し `CliLineAction(failed: true)`。
  - `mcp_hub` 非マウント時（JSON-RPC `-32601` 受信時）: `MCP Hub service is not mounted.` を表示し `CliLineAction(failed: true)`（`CliObserverCommands` と同一パターン）。

### 3. 確認手順（`REQ-02` AC3, `REQ-07` AC2）
- `packages/agent_acp/test/mcp_hub_service_integration_test.dart` にて、`initialize` の `mcpCapabilities: {'http': true, 'sse': false}`（マウント時）と非宣伝（非マウント時）、`session/new` の `stdio` / `http` 受理と `sse` 拒否、CLI `/mcp` 全サブコマンドおよび非マウント時案内メッセージを検証（`E1`）。

---

## D-2814: 確定 3 段階プロファイル・6 サービス許可 ID・Workbench ランチャー・`context inspect`

- **対応 REQ**: `REQ-07` (AC3, AC4)
- **対象ファイル**:
  - `packages/agent_acp/lib/src/server/service_profile_resolver.dart`
  - `packages/agent_acp/lib/src/acp_server.dart`
  - `packages/agent_acp/lib/src/cli/context_inspect_subcommand.dart`
  - `packages/agent_workbench/lib/src/kanban_cli_runner.dart`
  - 追従テスト: `service_profile_resolver_test.dart`, `four_config_matrix_test.dart`, `context_inspect_tokens_test.dart`, `acp_cli_profile_forwarding_test.dart`, `kanban_cli_runner_profile_test.dart`

### 1. 確定 3 段階プロファイル（利用者合意 `B-4` 案 2）
- `kKnownBuiltinServiceIds`（6 種）および Pure-Wire `KanbanCliRunner._allowedServiceIds`（6 種）を以下に統一する：
  `{'kanban', 'shared_board', 'observer', 'growth', 'conference', 'mcp_hub'}`
- `ServiceProfile` 既定集合：
  - `ServiceProfile.core`: `{}`（**0 サービス**）
  - `ServiceProfile.coding`: `{'kanban', 'shared_board', 'observer', 'mcp_hub'}`（**4 サービス**）
  - `ServiceProfile.full`: `{'kanban', 'shared_board', 'observer', 'growth', 'conference', 'mcp_hub'}`（**6 サービス・既定**）
- ヘルプ文言（`ServiceProfileResolver.addProfileFlags` および `KanbanCliRunner.buildArgParser`）を更新し、`full (all 6) | coding (kanban+shared_board+observer+mcp_hub, no growth/conference) | core (none)` と `mcp_hub` ID を明示する。
- `AcpServer` と `ContextInspectSubcommand` のサービス生成スイッチに `if (ids.contains('mcp_hub')) McpHubSystemService(clock: config.clock, cliMcpServers: config.mcpServers)`（`context inspect` は `McpHubSystemService()`）を追加する。
- `context inspect` ゼロ HTTP 診断での期待値：
  - `full` / `coding`（`mcp_hub` マウント時）: `mountedServices` に `id: 'mcp_hub'` が含まれ、`commandCounts: {'direct': 0, 'discoverable': 4, 'hidden': 0}`、`directTools: []`、`discoverableCommands: ['call_tool', 'describe_tool', 'list_servers', 'search_tools']`（昇順）、`estimatedToolSchemaTokens: 0`、`estimatedServiceIndexTokens > 0`、`grantedScopes: ['svc:mcp_hub']`、`grantedRights: ['mcpCall', 'read']`。
  - `core` または `--disable-service mcp_hub`: `mountedServices` に `'mcp_hub'` なし、Segment 0 増分 `0`。

### 2. 確認手順（`REQ-07` AC3, AC4）
- `service_profile_resolver_test.dart`, `four_config_matrix_test.dart`, `context_inspect_tokens_test.dart`, `acp_cli_profile_forwarding_test.dart`, `kanban_cli_runner_profile_test.dart` を 6 サービス構成へ更新して全件通過を確認（`E1`）。

---

## D-2815: Ring 0 差分 0 行・`E3-1`〜`E3-7` 13 パッケージ拡張・3 `.exe` クリーン `PATH` 検証・As-Built 5 文書同期

- **対応 REQ**: `REQ-08` (AC1〜AC3), `REQ-09`
- **対象ファイル**:
  - `pubspec.yaml`（ワークスペースへ `packages/agent_mcp_hub` 追加 — 13 パッケージ）
  - `mise.toml`（`pub:get` / `analyze` / `test` / `build:daemon` / `build:cli` の `sources` へ `packages/agent_mcp_hub` 追加）
  - `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`
  - `docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md`

### 1. `E3-1`〜`E3-7` 13 パッケージ拡張仕様
- **`E3-1`**: ルート `pubspec.yaml` に 13 パッケージ（`packages/agent_mcp_hub` 含む）が登録され、`agent_wire` / `agent_kernel` / `agent_domain` の純粋性境界が維持されていること。
- **`E3-3`**: `packages/agent_mcp_hub/lib/` 配下に直接 `stdout` 参照が 0 件であること。
- **`E3-4`**: `packages/agent_workbench` が `agent_mcp_hub` へ一切依存しないこと（Pure-Wire 境界）。
- **`E3-5`**: 本番 CLI に SSRF 緩和等のバックドアフラグが存在しないこと。
- **`E3-6`**:
  - コア 5 パッケージ（`agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`）＋ `agent_workbench` が `agent_mcp_hub` を import していないこと。
  - Ring 1 全 6 サービス（`agent_kanban`, `agent_shared_board`, `agent_observer`, `agent_growth`, `agent_conference`, `agent_mcp_hub`）の **全 30 順序対** について `pubspec.yaml` 依存・`lib/` `package:` import が **0 件** であること。
- **`E3-7`**: `McpHubSystemService().manifest` に対し、全非 `hidden` コマンドの JSON Schema・非 `null` `example`・`toManifestSchemaJson()` の JSON ラウンドトリップ契約を検査すること。

### 2. ビルド・全件検査・SDK 除外クリーン `PATH` 実観測手順（`REQ-08` AC2, AC3）
1. `git diff 092e7fd -- packages/agent_kernel/` が空（0 行）であることを確認（`E1`, `E3`）。
2. `mise run build` で 3 単体 AOT `.exe`（`build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`）を再ビルドし、`mise run check`（`web:check`、全 13 パッケージ `dart analyze` 警告・エラー 0 件、全 13 パッケージ `dart test` 全件通過）を実行（`E1`）。
3. `dart` / `mise` 除外クリーン `PATH` 環境で 3 `.exe` を実起動観測（`E2`）：
   - 3 `.exe` の `--help` に `mcp_hub` 表記が含まれること。
   - `agent_os_daemon.exe` の `stdout` 100% NDJSON 純粋性、`initialize` 応答の `mcpCapabilities: {"http": true, "sse": false}`、`--profile core` / `--disable-service mcp_hub` 時の `_fm_agent_os/mcp_hub/status` `-32601` Fail-Closed。
   - `acp_cli_client.exe context inspect --json`（ゼロ HTTP）で `--profile full`（6 サービス・`mcp_hub` 有）、`--profile coding`（4 サービス・`mcp_hub` 有）、`--profile core`（0 サービス・`mcp_hub` 無）の `mountedServices` と Segment 0 推定トークンを確認。
   - `acp_kanban_app.exe --port 0 --disable-service mcp_hub` の `KANBAN_READY` 起動往復を確認。

### 3. As-Built 5 文書同期（`REQ-09`）
- 実装完了後に以下 5 文書を確定事実（As-Built）へ同期し、実装コード・CLI `--help`・テスト結果と突合する（`E3`）：
  1. `docs/service_architect.md`（13 パッケージ・6 Ring 1 サービス・コア 43 syscall / `kAcpSyscallCatalog` 42・フル 64 RPC・`agent_mcp_hub` 実装済み昇格・確定 3 段階プロファイル）
  2. `docs/architect.md`（全体構成図・13 パッケージ・コア 43 syscall・`agent_mcp_hub`）
  3. `docs/ref_kernel.md`（コア 43 syscall 一覧・`sys_mcp_*` 撤去と Ring 1 `mcp_hub` 一本化・Ring 0 差分 0 行）
  4. `docs/ref_cli.md`（`/mcp` コマンド・`--profile` 3 段階・`--enable/disable-service mcp_hub`・`--mcp-server` HTTP JSON 記法）
  5. `docs/ref_app.md`（`acp_kanban_app` `_allowedServiceIds` 6 種化・Web UI 管理パネルは後続移管の明記）
