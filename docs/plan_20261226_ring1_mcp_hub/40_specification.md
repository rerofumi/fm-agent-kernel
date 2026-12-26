# 40. 実装仕様書 — 全体構造・マップ（40_specification.md）

- **プラン**: `docs/plan_20261226_ring1_mcp_hub/`
- **プロセス区分**: `Full`
- **基準ソース版**: Git `HEAD` `092e7fd`（`092e7fdf8b787507c2e143afd939a0ad35d5ac4d` — 12 パッケージ・コア固定 45 syscall［`kAcpSyscallCatalog` 44］・AcpServer フル構成 60 RPC ルート）
- **対象要求**: [30_requirement.md](./30_requirement.md) `REQ-01`〜`REQ-09`（全 9 件 `今回実装` 確定・未決事項 0 件）
- **設計項目 ID 範囲**: `[D-2801]`〜`[D-2815]`（過去プラン `D-22xx`〜`D-27xx` と重複ゼロを機械検索で確認済み）
- **関連文書**: [10_claim.md](./10_claim.md) / [20_app_requirement.md](./20_app_requirement.md) / [docs/cheatsheet/mcp_and_supervisor_signals.md](../cheatsheet/mcp_and_supervisor_signals.md) / [docs/service_architect.md](../service_architect.md)

---

## 1. 分割設計書マップ

本書は 13 パッケージ全体構造・設計項目 ID マップ・一元規約（競合優先順位・副作用境界・状態失効）・機械検索に基づく変更／新規／削除ファイル総一覧・主要採用理由を定め、各設計項目の定義（行頭 `D-28xx:`）と受入確認手順は以下の 3 本へ分割する。

| 文書 | 担当 REQ | 定義する設計項目 ID | 主な内容 |
| :--- | :--- | :--- | :--- |
| [42_spec_wire_drivers_and_core_cleanup.md](./42_spec_wire_drivers_and_core_cleanup.md) | `REQ-02`, `REQ-06`, `REQ-08` | `[D-2801]`〜`[D-2805]` | `McpServerSpec` / `McpHttpHeader` / `parseWireMcpServerSpec` 拡張、`StreamableHttpMcpTransport`（JSON / WHATWG 空行区切り SSE・`MCP-Protocol-Version` / `Mcp-Session-Id`・非 `200` `res.drain<void>()`・`404 MCP_SESSION_EXPIRED`・`HTTP DELETE`）、4 層 SSRF 防御（`McpHttpSsrfPolicy`）、`StdioMcpClient` 汎用化、コア `sys_mcp_list_tools` / `sys_mcp_call` 完全撤去（43 syscall / `kAcpSyscallCatalog` 42）と Ring 0 差分 0 行維持 |
| [42_spec_mcp_hub_service_and_security.md](./42_spec_mcp_hub_service_and_security.md) | `REQ-01`, `REQ-03`, `REQ-04`, `REQ-05` | `[D-2806]`〜`[D-2811]` | `packages/agent_mcp_hub`（13 パッケージ目）新設、`McpHubSystemService`（最小権限 `ServiceHostCore` + `ServiceHostWorkspace`）、`McpHubBroker`（Lazy Spawn/Connect・単一フライト合流・複数セッション共有・Clock DI アイドル回収・`404`/クラッシュ透過復旧・`tools/list_changed`・0 残留）、宣言的設定ファイル（VFS Read-Only 保護）＆優先順位、ペルソナ別 ACL・セッション種別遮断、`discoverable` コマンド群（`list_servers` / `search_tools` / `describe_tool` / `call_tool`）・承認署名隔離、出力／説明文検疫（`McpOutputQuarantine`） |
| [42_spec_rpc_cli_profiles_and_purity.md](./42_spec_rpc_cli_profiles_and_purity.md) | `REQ-02`, `REQ-07`, `REQ-08`, `REQ-09` | `[D-2812]`〜`[D-2815]` | Plane 2 管理 RPC（`_fm_agent_os/mcp_hub/{status,servers,reload,disconnect}`・フル構成 64 RPC ルート）・`serviceStatus.mcp_hub`・`mcp_hub.*` EventBus・非マウント `-32601`、ACP `initialize` `mcpCapabilities: { "http": true, "sse": false }` / `session/new` `mcpServers` 連携・CLI `/mcp`、確定 3 段階プロファイル（`core` 0 / `coding` 4 / `full` 6）・`KanbanCliRunner._allowedServiceIds` 6 種化・`context inspect`、Ring 0 差分 0 行・`E3-1`〜`E3-7` 13 pkg 拡張・3 `.exe` クリーン `PATH` 検証・As-Built 5 文書同期 |

---

## 2. 全体アーキテクチャ（13 パッケージ構成・6 Ring 1 相互非依存・コア 43 syscall）

```mermaid
flowchart TD
  subgraph Core["Core 5 パッケージ（Ring 1 依存ゼロ・コア固定 43 syscall / kAcpSyscallCatalog 42）"]
    wire["agent_wire<br/>McpServerSpec (stdio/http) / McpHttpHeader<br/>parseWireMcpServerSpec"]
    kernel["agent_kernel (Ring 0 TCB)<br/>差分 0 行厳守・mcp_contract / CapRight.mcpCall 残置<br/>SyscallGate ('svc:mcp_hub' 隔離・承認署名隔離)"]
    domain["agent_domain<br/>(変更なし)"]
    drivers["agent_drivers<br/>McpTransport / StdioMcpTransport / StdioMcpClient<br/>StreamableHttpMcpTransport / McpHttpSsrfPolicy"]
    runtime["agent_runtime<br/>SyscallCatalog (43 coreEntries) / ServiceRegistry<br/>SystemEventBus / ServiceSessionCompilationContext"]
  end

  subgraph Ring1["Ring 1 System Services（6 サービス・横の相互 import 0 件・全 30 順序対 E3-6 強制）"]
    kanban["agent_kanban"]
    sboard["agent_shared_board"]
    observer["agent_observer<br/>* 購読 (mcp_hub.* 含む)"]
    growth["agent_growth"]
    conf["agent_conference"]
    mcphub["agent_mcp_hub (新規・discoverable 4 cmd / direct 0)<br/>McpHubSystemService (Core + Workspace 最小権限)<br/>McpHubBroker / ConfigLoader / Acl / Quarantine<br/>_fm_agent_os/mcp_hub/* 4 RPC・serviceStatus.mcp_hub"]
  end

  subgraph Root["Composition Root (1-exe)"]
    acp["agent_acp<br/>AcpServer (フル 64 RPC) / mcpCapabilities 宣伝<br/>ServiceProfile (core 0 / coding 4 / full 6)<br/>CLI (/mcp) / ContextInspectSubcommand"]
  end

  workbench["agent_workbench<br/>(Pure-Wire・agent_wire のみ依存・_allowedServiceIds 6 種)"]

  kernel --> wire
  domain --> kernel
  drivers --> domain
  drivers --> kernel
  drivers --> wire
  runtime --> drivers
  runtime --> domain
  runtime --> kernel

  kanban --> runtime
  sboard --> runtime
  observer --> runtime
  growth --> runtime
  conf --> runtime
  mcphub --> runtime

  acp --> runtime
  acp --> kanban
  acp --> sboard
  acp --> observer
  acp --> growth
  acp --> conf
  acp --> mcphub
  workbench --> wire
```

---

## 3. 設計項目 ID と `REQ` の対応表

| 設計ID | 概要 | 対応 REQ | 定義文書 |
| :--- | :--- | :--- | :--- |
| `[D-2801]` | `McpServerSpec` / `McpHttpHeader` / `parseWireMcpServerSpec` の `Streamable HTTP` 拡張と `headers[].value` 秘密マスク | `REQ-02`, `REQ-05` | `42_spec_wire_drivers_and_core_cleanup.md` |
| `[D-2802]` | `StreamableHttpMcpTransport`（JSON / WHATWG 空行区切り SSE・`MCP-Protocol-Version` / `Mcp-Session-Id`・非 `200` `drain`・`404 MCP_SESSION_EXPIRED`・`HTTP DELETE`・キャンセル／タイムアウト） | `REQ-02` | `42_spec_wire_drivers_and_core_cleanup.md` |
| `[D-2803]` | MCP HTTP 向け 4 層 SSRF 防御・DNS ピン留め（`McpHttpSsrfPolicy`・リダイレクト `302` 遮断・メタデータ絶対禁止・ローカル許可階層化・テスト注入分離） | `REQ-02` | `42_spec_wire_drivers_and_core_cleanup.md` |
| `[D-2804]` | `StdioMcpClient` のトランスポート汎用化（`headers[].value` `SecretRedactor` 登録・`404` 失効伝播・`tools/list_changed`）と旧 `McpServerManager` / `buildMcp*` 撤去 | `REQ-01`, `REQ-02`, `REQ-06` | `42_spec_wire_drivers_and_core_cleanup.md` |
| `[D-2805]` | コアからの `sys_mcp_list_tools` / `sys_mcp_call` 完全撤去（コア 43 syscall / `kAcpSyscallCatalog` 42）・旧 `connectMcpServers` / `renderDynamicContextSummary` 撤去・Ring 0 差分 0 行維持 | `REQ-06`, `REQ-08` | `42_spec_wire_drivers_and_core_cleanup.md` |
| `[D-2806]` | `packages/agent_mcp_hub`（13 パッケージ目）新設・`McpHubSystemService` Manifest（`serviceId: 'mcp_hub'`）・最小権限 `Core` + `Workspace`・`workspace_switch` / `dispose()` | `REQ-01`, `REQ-04` | `42_spec_mcp_hub_service_and_security.md` |
| `[D-2807]` | `McpHubBroker` オンデマンド・ライフサイクル管理（Lazy Spawn/Connect・並行初回単一フライト合流・複数セッション共有・Clock DI アイドル回収・`404`/クラッシュ透過復旧・`tools/list_changed`・0 残留） | `REQ-01`, `REQ-02` | `42_spec_mcp_hub_service_and_security.md` |
| `[D-2808]` | 宣言的設定ファイル（リポジトリ／Bot Home VFS Read-Only 保護）と `--mcp-server` / `session/new` `mcpServers` の優先順位・重複解決・Fail-Closed 検証 | `REQ-04`, `REQ-05` | `42_spec_mcp_hub_service_and_security.md` |
| `[D-2809]` | ペルソナ別サーバー ACL（許可／拒否・ツール制限・承認ポリシー）および Ring 3 / `chat:group` / `conference:*` / `consult:*` / Bootstrap / Retrospective 遮断 | `REQ-04` | `42_spec_mcp_hub_service_and_security.md` |
| `[D-2810]` | Progressive Disclosure `discoverable` コマンド群（`list_servers` / `search_tools` / `describe_tool` / `call_tool`、`direct: 0`）・Ring 0 承認署名隔離・構造化監査・Quota 単一消費 | `REQ-03` | `42_spec_mcp_hub_service_and_security.md` |
| `[D-2811]` | 外部 MCP 出力・ツール説明文検疫（`McpOutputQuarantine`：`env`/`headers` 秘密マスク、`IoPayloadCapper` 上限キャップ＆スピル、非信頼境界タグ・メタデータ・制御文字サニタイズ） | `REQ-05` | `42_spec_mcp_hub_service_and_security.md` |
| `[D-2812]` | Plane 2 管理 RPC（`_fm_agent_os/mcp_hub/{status,servers,reload,disconnect}`・フル構成 64 RPC）・`serviceStatus.mcp_hub`・`mcp_hub.*` EventBus・非マウント `-32601` | `REQ-07` | `42_spec_rpc_cli_profiles_and_purity.md` |
| `[D-2813]` | ACP `initialize` `mcpCapabilities: { "http": true, "sse": false }`・`session/new` `mcpServers`（`stdio`/`http` 受理・`"sse"` 拒否・Lazy 登録）・CLI `/mcp` コマンド | `REQ-02`, `REQ-07` | `42_spec_rpc_cli_profiles_and_purity.md` |
| `[D-2814]` | 確定 3 段階プロファイル（`core` 0 / `coding` 4 / `full` 6）・`kKnownBuiltinServiceIds` 6 種・`KanbanCliRunner._allowedServiceIds` 6 種・`context inspect` Segment 0 診断 | `REQ-07` | `42_spec_rpc_cli_profiles_and_purity.md` |
| `[D-2815]` | Ring 0 差分 0 行・`E3-1`〜`E3-7` 13 パッケージ（6 Ring 1・30 順序対）拡張・`mise.toml`・3 `.exe` 再ビルド＆SDK 除外クリーン `PATH` 検証・As-Built 5 文書同期 | `REQ-08`, `REQ-09` | `42_spec_rpc_cli_profiles_and_purity.md` |

---

## 4. 競合優先順位・副作用境界・状態失効の一元規約

| 規約 | 内容 |
| :--- | :--- |
| **MCP サーバー設定ソース優先順位（同一サーバー名の勝敗）** | 優先度高 → 低：① ACP `session/new` `mcpServers`（当該セッション限定スコープ） ＞ ② 起動時 CLI `--mcp-server`（デーモン全体） ＞ ③ リポジトリ設定 `<target_repo>/.agent_os/services/mcp_hub/servers.json` ＞ ④ Bot Home 設定 `<bot_home>/services/mcp_hub/servers.json`（VFS Read-Only 保護）。同一ファイル／同一 `session/new` 配列内の重複サーバー名は暗黙上書きせず `EINVAL: DUPLICATE_MCP_SERVER_NAME` で Fail-Closed 拒否する。 |
| **ペルソナ ACL 評価優先順位** | 1) セッション種別／リング遮断（Ring 3・`chat:group`・`conference:*`・`consult:*`・Bootstrap・Retrospective は一律不可）。<br/>2) `servers.json` の `acl.personas[personaId]`（明示ルール存在時）＞ `acl.defaultPolicy`（既定: 設定ファイルに `acl` 節が無い場合は全登録サーバー許可、`acl` 節が存在する場合は `defaultPolicy` に従い未指定時 `allow`［ただし `denyServers` が常に `allowServers` に勝つ］）。<br/>3) 承認ポリシー: サーバー別／ペルソナ別 `approvalPolicy`（`'ask'`［既定］ / `'deny'`）＞ 既定 `RingDecision.askUser`。 |
| **サービスマウント優先順位** | `AcpServerConfig.services != null` ＞ `config.enabledServiceIds != null`（CLI `--profile`＋左から右後勝ち `--enable-service` / `--disable-service` / `--no-kanban`、かつ `enableKanban: false` なら `'kanban'` 除外）＞ 既定（6 ビルトイン＋`extraServices`）。未知プロファイル・未知 ID・欠落値は `exitCode = 64`。 |
| **副作用の許容境界** | 1) `session/new` および設定ファイル読込・リロード時点では **子プロセス起動・HTTP 通信の副作用を一切起こさない**（Lazy Spawn / Connect）。<br/>2) `describe_tool` / `call_tool` の ACL 検査・引数検証・SSRF 検証は、子プロセス起動や HTTP 送信および Ring 0 承認プロンプトより前に Fail-Closed で完了する。<br/>3) `call_tool` は Ring 0 `SyscallGate` Stage 4 の承認通過後にのみ外部 MCP `tools/call` を送信する。 |
| **状態失効条件と失効後動作** | 1) **アイドル TTL 超過**（Clock DI 判定）: 実行中呼び出しが 0 件のサーバーを `stdio` は `stdin.close()` → 1500ms 後 `TerminateJobObject`、`http` は `Mcp-Session-Id` 存在時 `HTTP DELETE` でクローズして `idle` 状態へ遷移。次回要求時に透過的に再接続。<br/>2) **HTTP `404 Not Found`（`MCP_SESSION_EXPIRED`）**: 旧 `Mcp-Session-Id` を破棄し、接続を閉じて 1 回のみ自動再 `initialize` を試行。再確立後も失敗した場合は `EIO: MCP_SESSION_EXPIRED` を返却。<br/>3) **`stdio` クラッシュ／予期せぬ切断**: 該当サーバーのブローカ状態を `disconnected` へ遷移し失敗を返却。次回要求時に透過的に再起動・再 `initialize`。<br/>4) **`notifications/tools/list_changed` / `_fm_agent_os/mcp_hub/reload`**: キャッシュ済みツールカタログを失効させ、次回 `search_tools` / `describe_tool` / `call_tool` で再 `tools/list` を実行。`reload` で定義変更／削除されたサーバーの既存接続は安全に切断する。<br/>5) **`workspace_switch` / `dispose()`**: `onBeforeWorkspaceSwitch` 時に旧リポジトリ／Bot Home 由来の設定キャッシュを失効・対象接続を切断。`dispose()` 時は全アクティブ `stdio` / `http` 接続を冪等に全終了（OS プロセス残留 0 件）。 |

---

## 5. 変更・新規・削除ファイル総一覧（機械検索棚卸し済み）

基準版 `092e7fd` に対し `git grep` で `sys_mcp_list_tools`（14 件: `lib/bin` 9, `test` 5）、`sys_mcp_call`（30 件: `lib/bin` 13, `test` 17）、`McpServerManager`（15 件: `lib/bin` 13, `test` 2）、`connectMcpServers`（2 件: `lib/bin` 2, `test` 0）、`buildMcpToolSchemas`（6 件: `lib/bin` 2, `test` 4）、`buildMcpSyscallDefinitions`（3 件: `lib/bin` 2, `test` 1）、`renderDynamicContextSummary`（5 件: `lib/bin` 5, `test` 0）、`McpServerSpec`（77 件: `lib/bin` 57, `test` 20）、`parseWireMcpServerSpec`（13 件: `lib/bin` 4, `test` 9）、`kAcpSyscallCatalog`（15 件: `lib/bin` 2, `test` 13）、`coreEntries`（16 件: `lib/bin` 3, `test` 13）、`kKnownBuiltinServiceIds`（5 件: `lib/bin` 5, `test` 0）、`_allowedServiceIds`（5 件: `lib/bin` 5, `test` 0）、`ServiceProfile`（59 件: `lib/bin` 25, `test` 34）、および `equals(44|45|60)` / `hasLength(44|45|60)`（7 件）を全数棚卸しした全対象ファイルは以下のとおり。

### 5.1 新規作成（`packages/agent_mcp_hub` ほか）
- **ドライバ層 (`packages/agent_drivers`)**:
  - `packages/agent_drivers/lib/src/mcp/mcp_http_ssrf_policy.dart`（`[D-2803]`）
  - `packages/agent_drivers/lib/src/mcp/mcp_sse_decoder.dart`（`[D-2802]`：WHATWG 空行区切り SSE デコーダ）
  - `packages/agent_drivers/lib/src/mcp/streamable_http_mcp_transport.dart`（`[D-2802]`）
  - `packages/agent_drivers/test/streamable_http_mcp_transport_test.dart`（`REQ-02`：ローカル `HttpServer` JSON/SSE・`MCP-Protocol-Version`/`Mcp-Session-Id`・`404`・`HTTP DELETE`・`headers` マスク・SSRF 4 層・リダイレクト `302` 遮断・キャンセル／タイムアウト）
- **新規 Ring 1 パッケージ (`packages/agent_mcp_hub` — 13 パッケージ目)**:
  - `packages/agent_mcp_hub/pubspec.yaml`（`[D-2806]`：コア `agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`, `path` のみ依存、他 5 Ring 1 依存ゼロ）
  - `packages/agent_mcp_hub/lib/agent_mcp_hub.dart`（公開バレル）
  - `packages/agent_mcp_hub/lib/src/mcp_hub_system_service.dart`（`[D-2806]`：`McpHubSystemService`）
  - `packages/agent_mcp_hub/lib/src/mcp_hub_config.dart`（`[D-2808]`：設定モデル・`servers.json` ローダ・優先順位マージ・Fail-Closed 検証）
  - `packages/agent_mcp_hub/lib/src/mcp_hub_acl.dart`（`[D-2809]`：ペルソナ別 ACL・承認ポリシー評価）
  - `packages/agent_mcp_hub/lib/src/mcp_hub_broker.dart`（`[D-2807]`：Lazy Spawn/Connect・単一フライト合流・Clock DI アイドル回収・再接続・`tools/list_changed`・0 残留）
  - `packages/agent_mcp_hub/lib/src/mcp_output_quarantine.dart`（`[D-2811]`：出力・説明文検疫・境界タグ付け・秘密マスク）
  - `packages/agent_mcp_hub/lib/src/syscalls/mcp_hub_command_specs.dart`（`[D-2810]`：`list_servers` / `search_tools` / `describe_tool` / `call_tool`）
  - `packages/agent_mcp_hub/lib/src/rpc/mcp_hub_rpc_handlers.dart`（`[D-2812]`：`_fm_agent_os/mcp_hub/{status,servers,reload,disconnect}`）
  - `packages/agent_mcp_hub/test/mcp_hub_broker_lifecycle_test.dart`（`REQ-01`, `REQ-02`）
  - `packages/agent_mcp_hub/test/mcp_hub_config_acl_and_quarantine_test.dart`（`REQ-04`, `REQ-05`）
  - `packages/agent_mcp_hub/test/mcp_hub_progressive_disclosure_and_service_test.dart`（`REQ-01`, `REQ-03`, `REQ-07`）
- **ACP 層 (`packages/agent_acp`)**:
  - `packages/agent_acp/lib/src/cli/cli_mcp_commands.dart`（`[D-2813]`：CLI `/mcp` コマンド）
  - `packages/agent_acp/test/mcp_hub_service_integration_test.dart`（`REQ-02`, `REQ-03`, `REQ-04`, `REQ-06`, `REQ-07`：RPC・`initialize` `mcpCapabilities`・`session/new` `http`/`sse`・`sys_service_*` 承認署名隔離・CLI `/mcp`・非マウント `-32601` / 43 syscall Fail-Closed）

### 5.2 既存編集（実装・テスト・ビルド・文書）
- **`packages/agent_wire`**:
  - `lib/agent_wire.dart`（`McpHttpHeader`, `WireMcpHttpHeader` export 追加）
  - `lib/src/mcp_server_spec.dart`, `lib/src/command_splitter.dart`, `lib/src/acp_protocol_constants.dart`（`[D-2801]`, `[D-2812]`）
  - `test/secret_redactor_and_wire_utils_test.dart`（`http` `McpServerSpec` / `parseWireMcpServerSpec` / `headers` 秘密マスクテスト追加）
- **`packages/agent_drivers`**:
  - `lib/agent_drivers.dart`（`StreamableHttpMcpTransport`, `McpHttpSsrfPolicy`, `McpSseDecoder` export 追加）
  - `lib/src/mcp/stdio_mcp_client.dart`（`[D-2804]`, `[D-2805]`：`StdioMcpClient` 汎用化、旧 `McpServerManager` / `buildMcpListToolsToolSchema` / `buildMcpCallToolSchema` / `buildMcpToolSchemas` / `buildMcpSyscallDefinitions` 撤去）
  - `test/dirty_swap_and_mcp_drivers_test.dart`（`[D-2804]`, `[D-2805]`：旧 `McpServerManager` / `buildMcp*` / `sys_mcp_*` テストを `StdioMcpClient` 直接テストへ更新）
- **`packages/agent_runtime`**:
  - `lib/src/syscalls/syscall_catalog.dart`（`[D-2805]`：`sys_mcp_list_tools` / `sys_mcp_call` 撤去、45→**43** `coreEntries`）
  - `lib/src/prompts/agent_prompts.dart`（`[D-2805]`：旧 `sys_mcp_list_tools` / `sys_mcp_call` 記述撤去）
  - `lib/src/bootstrap/bootstrap_config.dart`, `lib/src/bootstrap/bootstrap_driver_wiring.dart`, `lib/src/kernel_bootstrap.dart`（`[D-2805]`：`mcpServerManager` / `connectMcpServers` / `buildMcpSyscallDefinitions` / `renderDynamicContextSummary` 撤去、`initialMcpServers` は `ServiceSessionCompilationContext` 経由で `mcp_hub` へ受け渡し＋`env`/`headers` 秘密登録維持）
  - `lib/src/services/system_service.dart`（`[D-2806]`：`ServiceSessionCompilationContext` に `sessionMcpServers` 追加）
  - `test/agent_prompts_test.dart`, `test/syscall_catalog_and_access_guard_test.dart`, `test/kernel_bootstrap_and_model_policy_test.dart`（`[D-2805]`：43 syscall・`sys_mcp_*` 撤去・`mcpManager` 参照撤去に追従）
- **`packages/agent_kanban`**:
  - `lib/src/runner/task_bound_turn_runner.dart`（`[D-2805]`：`bootstrap.renderDynamicContextSummary()` 呼び出し撤去）
- **`packages/agent_acp`**:
  - `pubspec.yaml`（`agent_mcp_hub` workspace 依存追加）
  - `lib/src/acp_syscall_catalog.dart`（`[D-2805]`：`sys_mcp_list_tools` / `sys_mcp_call` 撤去、44→**42** 記述子）
  - `lib/src/acp_server.dart`, `lib/src/server/{acp_bootstrap_wiring,acp_host_interfaces,service_profile_resolver,session_lifecycle_rpc_handlers,session_prompt_rpc_handlers}.dart`（`[D-2805]`, `[D-2812]`, `[D-2813]`, `[D-2814]`）
  - `lib/src/cli/{cli_slash_commands,context_inspect_subcommand}.dart`（`[D-2813]`, `[D-2814]`）
  - `test/{acp_rpc_router_and_syscall_catalog_test,acp_stage3_team_and_cli_test,service_profile_resolver_test,four_config_matrix_test,context_inspect_tokens_test,multi_service_coexistence_test,conference_service_integration_test,growth_service_integration_test,acp_cli_profile_forwarding_test,stage3_architecture_and_purity_test}.dart`（`[D-2805]`, `[D-2812]`, `[D-2814]`, `[D-2815]`：43/42 syscall・64 RPC・6 サービスプロファイル・`E3-1`〜`E3-7` 13 pkg 拡張へ追従）
- **`packages/agent_shared_board`**:
  - `test/shared_board_system_service_test.dart`（`coreEntries` 43 確認があれば追従）
- **`packages/agent_workbench`**:
  - `lib/src/kanban_cli_runner.dart`（`[D-2814]`：`_allowedServiceIds` へ `'mcp_hub'` 追加、`--profile` ヘルプ更新）
  - `test/kanban_cli_runner_profile_test.dart`（`'mcp_hub'` フラグ転送テスト追加）
- **ワークスペース・ビルド・As-Built 文書**:
  - `pubspec.yaml`, `mise.toml`（13 パッケージ登録）
  - `docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md`（`[D-2815]`：As-Built 同期）

### 5.3 編集禁止（厳守）
- **`packages/agent_kernel/**`**（基準 `092e7fd` から差分 **0 行**、`REQ-06`, `REQ-08`）。`mcp_contract.dart`（`McpToolDescriptor`, `McpCallOutcome` および `agent_wire` 再エクスポート）と `CapRight.mcpCall` は Ring 0 にそのまま残置する。

---

## 6. 主要な採用理由と見送り案

| 論点 | 採用案 | 見送り案と理由 |
| :--- | :--- | :--- |
| `session/new` `mcpServers` の `mcp_hub` 受け渡し経路 | `ServiceSessionCompilationContext.sessionMcpServers`（および `KernelBootstrap.initialMcpServers`）経由で `McpHubSystemService` へ同期受け渡しする。`McpHubSystemService` は `ServiceHostCore` + `ServiceHostWorkspace` のみで完結する。 | `SystemEventBus` で `McpServerSpec` を配信する案: `Observer` 等が `*` 購読するため `env`/`headers` 資格情報が Plane 3 へ漏洩するリスクがあり不可。`ServiceHostExtensions` に新規 Delegate を足す案も最小権限原則（`REQ-01` AC1）に反するため見送り。 |
| `StreamableHttpMcpTransport` の SSE デコーダ | 空行区切りで複数行 `data:` を `\n` 連結し `event:` / `id:` を保持する専用 `McpSseDecoder`（純 Dart 約 50 行）を新設する（cheatsheet §1.5 A）。 | 既存 `LlmSseDecoder` をそのまま流用する案: `LlmSseDecoder` は 1 行 `data:` ごとに即 `yield` し `id:` を捨てるため、複数行 pretty-printed JSON-RPC 応答を破損させるため見送り。 |
| MCP HTTP の SSRF 防御ポリシー | `IpAddressGuard` のバイト展開ロジックを再利用しつつ、①メタデータ／リンクローカル絶対禁止・②リダイレクト禁止・③DNS ピン留め・④ループバック許可＆プライベート LAN 既定拒否（明示オプトイン）の 4 層 `McpHttpSsrfPolicy` を設ける（cheatsheet §1.5 B）。 | `sys_web_fetch` 用の `SsrfGuard` をそのまま使う案: ループバックまで無条件遮断するためローカル常駐 MCP サーバーおよびローカル `HttpServer` モック検証が成立せず見送り。逆に SSRF 検査を省略する案は `REQ-02` AC2e に違反するため不可。 |

---

## 7. 未解決事項

- 目的・範囲・期待結果・維持条件に関する未解決事項は **0 件（なし）**。
- `REQ-01`〜`REQ-09` はすべてローカル `stdio` / `HttpServer` モック自動テスト・13 パッケージ `mise run check`・Ring 0 差分 0 行・`E3-1`〜`E3-7`・3 AOT `.exe` クリーン `PATH` 観測・コード／文書突合（`E1` / `E2` / `E3`、`EX` 不要）で確認可能であり、次工程 `PT-03`（`fm-dev-taskplanner`）へ即座に進める状態である。
