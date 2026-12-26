# 41. ワークパッケージ分解・排他所有権・段階移行手順（41_work_packages.md）

- **対象プラン**: `docs/plan_20261226_ring1_mcp_hub/`（区分: `Full`, `worklog: disabled`）
- **基準ソース版**: Git `HEAD` `092e7fd`（`092e7fdf8b787507c2e143afd939a0ad35d5ac4d` — 12 パッケージ・コア固定 45 syscall［`kAcpSyscallCatalog` 44］・AcpServer フル構成 60 RPC）
- **関連正本**:
  - 要望・背景・利用者合意（`B-1`〜`B-6`）: [10_claim.md](./10_claim.md)
  - 利用場面・代表操作・範囲: [20_app_requirement.md](./20_app_requirement.md)
  - 要求・受入条件正本: [30_requirement.md](./30_requirement.md)（`REQ-01`〜`REQ-09`）
  - 全体統合設計（優先順位・副作用境界・状態失効・全ファイル棚卸しの一元正本）: [40_specification.md](./40_specification.md)（`[D-2801]`〜`[D-2815]`）
  - 詳細設計 1（Wire・Streamable HTTP ドライバ・SSRF 防御・コア 43 Syscall 純化）: [42_spec_wire_drivers_and_core_cleanup.md](./42_spec_wire_drivers_and_core_cleanup.md)（`[D-2801]`〜`[D-2805]`）
  - 詳細設計 2（`packages/agent_mcp_hub`・ブローカ・設定/ACL・Progressive Disclosure・検疫）: [42_spec_mcp_hub_service_and_security.md](./42_spec_mcp_hub_service_and_security.md)（`[D-2806]`〜`[D-2811]`）
  - 詳細設計 3（Plane 2 RPC・ACP/CLI 連携・確定 3 段階プロファイル・純粋性・As-Built）: [42_spec_rpc_cli_profiles_and_purity.md](./42_spec_rpc_cli_profiles_and_purity.md)（`[D-2812]`〜`[D-2815]`）
  - 技術調査正本: [docs/cheatsheet/mcp_and_supervisor_signals.md](../cheatsheet/mcp_and_supervisor_signals.md)
  - 進捗管理正本: [90_status.md](./90_status.md)

---

## 1. 分解方針・共通不変制約・段階的コンパイル閉鎖原則

### 1.1 全 WP 共通の不変制約（Ring 0 編集禁止）

> [!CAUTION]
> **Ring 0（`packages/agent_kernel/`）への編集は全 WP で厳禁とする。**
> すべての WP 完了時および統合ゲートにおいて、`git diff 092e7fd -- packages/agent_kernel/` が **空（差分 0 行）** であることを確認すること（`REQ-06`, `REQ-08`, `[D-2805]`, `[D-2815]`）。`packages/agent_kernel/lib/src/mcp_contract.dart` および `CapRight.mcpCall` はそのまま残置し、変更しない。

### 1.2 先行技術調査 WP の要否判定（不要）

Streamable HTTP MCP のローカル `HttpServer` 実測・SSE デコーダ境界・4 層 SSRF ポリシーは `PT-01c`（[mcp_and_supervisor_signals.md](../cheatsheet/mcp_and_supervisor_signals.md) §1.5）で検証済みであり、`092e7fd` に対する全影響ファイル・テスト棚卸しは `PT-02`（[40_specification.md](./40_specification.md) §5）で完了している。未決事項は **0 件** のため先行調査 WP は設けず、`implement` 工程開始と同時に Wave 1（`WP-1A`）へ着手できる。

### 1.3 ボトムアップ閉鎖による 4-Wave（9 WP・4 Gate）設計

`packages/agent_drivers` から旧 `McpServerManager` / `buildMcp*` を撤去し、`packages/agent_runtime` から `sys_mcp_list_tools` / `sys_mcp_call` および `connectMcpServers` / `renderDynamicContextSummary` を撤去すると、下流の `agent_acp` が追従するまで `agent_acp` の `dart analyze` は閉鎖しない。また `packages/agent_workbench/test/` には `packages/agent_acp/bin/agent_os_daemon.dart` を子プロセス起動する E2E テストが含まれるため、`agent_workbench/test/` 全件の実行は `agent_acp` 閉鎖後（Wave 3 後半）に行う。

本計画では一時的な使い捨て互換シムを作らず、**Pub Workspaces の実依存グラフ（`wire → drivers → runtime → Ring 1 → acp`、および `wire → workbench`）に沿った 4-Wave・9 WP・4 Gate** で段階的に閉鎖する。

| Gate / WP 完了時点 | 登録 pkg 数 | `dart analyze` = 0 閉鎖済みパッケージ集合 | `dart test` 実行・緑確認対象パッケージ集合 | 未閉鎖（後続 Wave で閉鎖） | コア syscall / Ring 0 差分 |
| :--- | :---: | :--- | :--- | :--- | :---: |
| **Wave 1 前半: `WP-1A` 完了時** | 12 | コア下層 4 pkg（`wire`, `kernel`, `domain`, `drivers`）＋ `workbench` | `agent_wire/test`, `agent_drivers/test`（新規 Streamable HTTP / SSRF 含む） | `agent_runtime`・`agent_kanban`（`WP-1B`）、`agent_acp`（`WP-3A`） | 移行中 / 0 行 |
| **Gate G1（Wave 1 後半: `WP-1B` 完了時）** | 12 | **11 / 12 pkg**: コア 5 pkg（`wire`, `kernel`, `domain`, `drivers`, `runtime`）＋ 既存 5 Ring 1（`kanban`, `shared_board`, `observer`, `growth`, `conference`）＋ `workbench` | `agent_wire`, `agent_drivers`, `agent_runtime`, `agent_kanban`, `agent_shared_board`, `agent_observer`, `agent_growth`, `agent_conference`（※ `workbench/test` 全件は `agent_acp` 閉鎖後の Wave 3 後半で実行） | `agent_acp` のみ（`WP-3A` で閉鎖） | **43** / 0 行 |
| **Wave 2 前半: `WP-2A` 完了時** | **13** | **12 / 13 pkg**: 上記 11 pkg ＋ 新規 `agent_mcp_hub`（ブローカ・設定/ACL・検疫） | `agent_mcp_hub/test`（2 スイート: lifecycle, config/ACL/quarantine） | `agent_mcp_hub` サービス本体・コマンド・RPC（`WP-2B`）、`agent_acp`（`WP-3A`） | **43** / 0 行 |
| **Gate G2（Wave 2 後半: `WP-2B` 完了時）** | **13** | **12 / 13 pkg**: コア 5 pkg ＋ **全 6 Ring 1 pkg**（`kanban`, `shared_board`, `observer`, `growth`, `conference`, `mcp_hub`）＋ `workbench` | `agent_mcp_hub/test`（全 3 スイート完走） | `agent_acp` のみ（`WP-3A` で閉鎖） | **43** / 0 行 |
| **Gate G3（Wave 3 前半: `WP-3A` 完了時）** | **13** | **全 13 / 13 pkg（ワークスペースルート `dart analyze` エラー・警告 0 件）** | `agent_acp/test`（新規 `mcp_hub_service_integration_test` ＋ 追従 9 本 ＋ 既存回帰一式、`stage3_*` 除く） | **コンパイル未閉鎖なし**（`stage3_*` 拡張は `WP-3B`、Workbench `KanbanCliRunner` は `WP-3C`） | **43**（ACP **42**）/ 0 行 |
| **Gate G4（Wave 3 後半: `WP-3B` ∥ `WP-3C` 合流時）** | **13** | **全 13 / 13 pkg ルート `dart analyze` = 0** | `stage3_architecture_and_purity_test.dart`（静的 `E3-1/3/4/5/6/7` 全件）＋ **`agent_workbench/test` 全件**（実デーモン E2E 含む） | `.exe` 再ビルド＆クリーン `PATH` 実観測（`WP-4A`）、As-Built 5 文書（`WP-4B`） | **43**（ACP **42**）/ 0 行 |
| **Wave 4（`WP-4A` → `WP-4B` 完了時）** | **13** | **全 13 pkg `mise run check` = 0** ＋ 3 AOT `.exe` ＋ `stage3_*` 全件 ＋ クリーン `PATH` 実観測 ＋ As-Built 5 文書同期完了 | **全 13 pkg 全テストスイート完走** | **なし（独立受入 `fm-dev-acceptance` へ引渡）** | **43**（ACP **42**）/ 0 行 |

> **設計判断規則および受け入れ判定との分離**:
> 設定ソース優先順位・ACL 評価規則・サービスマウント優先順位・副作用許容境界・状態失効条件などの判断規則は [40_specification.md](./40_specification.md) §4 および各 `42_spec_*.md`（`[D-2801]`〜`[D-2815]`）を唯一の正本とし、WP 本文では独自表現に書き直さない。**WP の完了確認は作業結果の確認であり、REQ の `pass` 判定を代行しない。** 全 WP 完了後、独立した `fm-dev-acceptance` が別工程で最終判定を行う（§7）。

---

## 2. WP 一覧サマリ表

| WP | 目的・対応REQ | 入力・対象箇所（排他所有・Ring 0 編集禁止） | 成果・完了条件 | 依存・統合・確認 |
| :--- | :--- | :--- | :--- | :--- |
| **WP-1A**<br/>（`fm-dev-develop`） | Wire `McpServerSpec`/`McpHttpHeader`/`parseWireMcpServerSpec` 拡張＆`AcpMethods` 4 定数追加、Drivers `McpHttpSsrfPolicy`・`McpSseDecoder`・`StreamableHttpMcpTransport` 新設、`StdioMcpClient` 汎用化＆旧 `McpServerManager`/`buildMcp*` 撤去<br/>対応: `REQ-01`, `REQ-02`, `REQ-05`, `REQ-06`, `REQ-07`<br/>設計: `[D-2801]`, `[D-2802]`, `[D-2803]`, `[D-2804]`, `[D-2805]`, `[D-2812]` | 入力: `092e7fd`、`42_spec_wire_*` `[D-2801]`〜`[D-2804]`、`42_spec_rpc_*` `[D-2812]` 定数、`cheatsheet` §1.5<br/>対象: `packages/agent_wire/{lib,test}/**`、`packages/agent_drivers/{lib,test}/**`（新規 4 ファイル＋既存 4 ファイル）（全 `pubspec.*`・`mise.toml` 編集禁止） | `McpServerSpec.http`＆`headers` マスク、`StreamableHttpMcpTransport`（JSON/SSE・`MCP-Protocol-Version`/`Mcp-Session-Id`・`404`・`HTTP DELETE`・4 層 SSRF）、`StdioMcpClient.http`/`fromSpec`、旧 `McpServerManager`/`buildMcp*` 撤去。`wire`/`kernel`/`domain`/`drivers` `analyze` = 0 ＆ `wire`/`drivers` テスト全件合格 | 依存: なし（即時開始可・直列単独）<br/>後続: `WP-1B`<br/>確認: `dart analyze`、`dart test packages/agent_wire/test packages/agent_drivers/test`、Ring 0 差分 0 |
| **WP-1B**<br/>（`fm-dev-develop`） | コア `agent_runtime` からの `sys_mcp_list_tools` / `sys_mcp_call` 完全撤去（43 syscall 化）・旧 `connectMcpServers` / `renderDynamicContextSummary` 撤去・`ServiceSessionCompilationContext.sessionMcpServers` 追加と `agent_kanban` / `agent_shared_board` 追従<br/>対応: `REQ-01`, `REQ-04`, `REQ-06`, `REQ-08`<br/>設計: `[D-2805]`, `[D-2806]` | 入力: `WP-1A` 完了ツリー、`42_spec_wire_*` `[D-2805]`、`42_spec_mcp_hub_*` `[D-2806]`<br/>対象: `packages/agent_runtime/{lib,test}/**`、`packages/agent_kanban/lib/src/runner/task_bound_turn_runner.dart`、`packages/agent_shared_board/test/shared_board_system_service_test.dart`（全 `pubspec.*`・`mise.toml` 編集禁止） | `SyscallCatalog.coreEntries.length == 43`、旧 MCP 直接結線撤去、`sessionMcpServers` 伝播経路確立、`agent_kanban` / `agent_shared_board` 追従。`agent_acp` 以外の **11/12 pkg `dart analyze` = 0** ＆ 8 pkg テスト全件合格 | 依存: `WP-1A`（直列単独）<br/>統合: **Gate G1**<br/>確認: 11 pkg `dart analyze`、8 pkg `dart test`、Ring 0 差分 0 |
| **WP-2A**<br/>（`fm-dev-develop`） | 13 パッケージ目 `packages/agent_mcp_hub` 新設（ルート `pubspec.yaml` / `mise.toml` 登録・`dart pub get` 独占）＋ 設定ローダ・ペルソナ別 ACL・出力検疫・`McpHubBroker`（Lazy・単一フライト・共有・Clock DI 回収・`404`/クラッシュ復旧・`tools/list_changed`）と 2 テストスイート実装<br/>対応: `REQ-01`, `REQ-02`, `REQ-04`, `REQ-05`, `REQ-08`<br/>設計: `[D-2806]`, `[D-2807]`, `[D-2808]`, `[D-2809]`, `[D-2811]`, `[D-2815]` | 入力: Gate G1 ツリー、`42_spec_mcp_hub_*` `[D-2806]`〜`[D-2809]`, `[D-2811]`、`42_spec_rpc_*` `[D-2815]`<br/>対象: ルート `pubspec.yaml`、`pubspec.lock`、`mise.toml`、`packages/agent_mcp_hub/{pubspec.yaml,lib/**,test/**}`（**Wave 2 の `dart pub get` 単独所有**） | 13 pkg 登録・`dart pub get` 成功、他 5 Ring 1 依存 0 件、`McpHubBroker` / `McpHubConfig` / `McpHubAcl` / `McpOutputQuarantine` 実装、2 テストスイート（lifecycle・config/ACL/quarantine）全件合格、`agent_mcp_hub` `analyze` = 0 | 依存: Gate G1（直列単独）<br/>後続: `WP-2B`<br/>確認: `dart pub get`、`dart analyze packages/agent_mcp_hub`、`dart test packages/agent_mcp_hub/test`、Ring 0 差分 0 |
| **WP-2B**<br/>（`fm-dev-develop`） | `McpHubSystemService`（最小権限 `Core` + `Workspace`・Manifest・`botHomeReadOnlySubpaths`・セッション種別遮断・`workspace_switch`・冪等 `dispose()`）・Progressive Disclosure `discoverable` 4 コマンド・Plane 2 管理 RPC 4 ルート・`serviceStatus.mcp_hub`・`mcp_hub.*` EventBus とサービス結合テスト実装<br/>対応: `REQ-01`, `REQ-03`, `REQ-04`, `REQ-05`, `REQ-07`<br/>設計: `[D-2806]`, `[D-2809]`, `[D-2810]`, `[D-2811]`, `[D-2812]` | 入力: `WP-2A` 完了ツリー、`42_spec_mcp_hub_*` `[D-2806]`, `[D-2809]`〜`[D-2811]`、`42_spec_rpc_*` `[D-2812]`<br/>対象: `packages/agent_mcp_hub/{lib,test}/**` のみ（`pubspec.*`・`mise.toml`・他 12 pkg 編集禁止、`dart pub get` 実行禁止） | `McpHubSystemService` 完成、`list_servers`/`search_tools`/`describe_tool`/`call_tool`（承認署名隔離・`applyIoCap`・検疫）、4 管理 RPC・`serviceStatus.mcp_hub`・`mcp_hub.*` EventBus 完成。**12/13 pkg `dart analyze` = 0** ＆ `agent_mcp_hub/test` 全 3 スイート合格 | 依存: `WP-2A`（直列単独）<br/>統合: **Gate G2**<br/>確認: 12 pkg `dart analyze`、`dart test packages/agent_mcp_hub/test`、Ring 0 差分 0 |
| **WP-3A**<br/>（`fm-dev-develop`） | `packages/agent_acp` Composition Root 統合（`agent_mcp_hub` 配線・`kAcpSyscallCatalog` 42 記述子化・`initialize` `mcpCapabilities`・`session/new` `stdio`/`http` Lazy 登録＆`"sse"` 拒否・3 段階プロファイル `core` 0 / `coding` 4 / `full` 6・`context inspect`・CLI `/mcp`）と結合／追従テスト<br/>対応: `REQ-02`, `REQ-03`, `REQ-04`, `REQ-06`, `REQ-07`<br/>設計: `[D-2805]`, `[D-2810]`, `[D-2812]`, `[D-2813]`, `[D-2814]` | 入力: Gate G2 ツリー、`42_spec_wire_*` `[D-2805]`、`42_spec_rpc_*` `[D-2812]`〜`[D-2814]`<br/>対象: `packages/agent_acp/pubspec.yaml`、`pubspec.lock`、`packages/agent_acp/lib/**`、`packages/agent_acp/test/**`（**除外**: `stage3_architecture_and_purity_test.dart`）（**Wave 3 の `dart pub get` 単独所有**） | `dart pub get` 成功、**ワークスペース全 13 pkg ルート `dart analyze` = 0**、フル 64 RPC ルート、42 記述子、非マウント `-32601` / 43 syscall Fail-Closed、新規結合テスト＋追従 9 本＋既存回帰全件合格 | 依存: Gate G2（直列単独）<br/>統合: **Gate G3**<br/>確認: `dart pub get`、ルート `dart analyze`（全 13 pkg）、`agent_acp/test`（`stage3_*` 除く）実行、Ring 0 差分 0 |
| **WP-3B**<br/>（`fm-dev-develop`） | `stage3_architecture_and_purity_test.dart` の 13 パッケージ・6 Ring 1 対応拡張（`E3-1` / `E3-3` `agent_mcp_hub` `stdout` 0 件 / `E3-4` Workbench 非依存 / `E3-5` SSRF バックドアなし / `E3-6` 6 Ring 1 全 30 順序対相互 import 0 件 / `E3-7` `McpHubSystemService` 契約 / `sys_mcp_call` 参照更新 / クリーン `PATH` `mcp_hub` ケース）<br/>対応: `REQ-06`, `REQ-08`<br/>設計: `[D-2805]`, `[D-2815]` | 入力: Gate G3 ツリー、`42_spec_wire_*` `[D-2805]`、`42_spec_rpc_*` `[D-2815]` §1<br/>対象: `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` の 1 ファイルのみ（全 `pubspec.*`・`mise.toml`・他ファイル編集禁止） | `E3-1`〜`E3-7` 13 pkg・6 Ring 1（30 順序対）拡張＆クリーン `PATH` `mcp_hub` ケース実装完了、`dart analyze` = 0、静的 `E3-*` 検査グループ全件合格（`.exe` グループは `WP-4A` ビルド後に全件実行） | 依存: Gate G3（`WP-3C` と共有ツリー排他並列可）<br/>統合: **Gate G4**<br/>確認: `dart analyze`、静的 `E3-*` テスト実行 |
| **WP-3C**<br/>（`fm-dev-develop`） | Pure-Wire `packages/agent_workbench` ランチャー対応（`KanbanCliRunner._allowedServiceIds` 6 種化、`--profile` ヘルプ更新、`'mcp_hub'` フラグ転送テスト）と `agent_workbench/test` 全件確認<br/>対応: `REQ-07`<br/>設計: `[D-2814]` | 入力: Gate G3 ツリー、`42_spec_rpc_*` `[D-2814]`<br/>対象: `packages/agent_workbench/lib/src/kanban_cli_runner.dart`、`packages/agent_workbench/test/kanban_cli_runner_profile_test.dart` の 2 ファイルのみ（`pubspec.*`・`web/**`・`mise.toml`・他 12 pkg 編集禁止） | `_allowedServiceIds` 6 種化（`'mcp_hub'` 追加）、ヘルプ更新、`kanban_cli_runner_profile_test.dart` 拡張、`packages/agent_workbench` `analyze` = 0、`packages/agent_workbench/test` 全件（実デーモン E2E 含む）合格 | 依存: Gate G3（`WP-3B` と共有ツリー排他並列可）<br/>統合: **Gate G4**<br/>確認: `dart analyze packages/agent_workbench`、`dart test packages/agent_workbench/test` |
| **WP-4A**<br/>（`fm-dev-tester`） | Windows 単体 AOT 3 `.exe` 再ビルド（`mise run build`）・`stage3_*` 全件・全 13 pkg `mise run check`・SDK 除外クリーン `PATH` 実動作観測・Ring 0 差分 0 行＆旧 `sys_mcp_*` 残存 0 件最終確認<br/>対応: `REQ-06`, `REQ-07`, `REQ-08`<br/>設計: `[D-2805]`, `[D-2814]`, `[D-2815]` | 入力: Gate G4 ツリー、`42_spec_rpc_*` `[D-2815]` §2<br/>対象: ビルド生成物 `build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe` のみ（**全ソース・テスト・文書編集厳禁**） | **`mise run build` → `stage3_*` 全件 → `mise run check`（13 pkg） → クリーン `PATH` 3 `.exe` 実観測 → Ring 0 差分 0 行＆`sys_mcp_*` 0 件確認** の 5 段階すべてエラー 0 件・3 `.exe` SHA-256 記録 | 依存: Gate G4（直列単独）<br/>後続: `WP-4B`<br/>確認: 5 段階コマンド全件合格（`E1`, `E2`） |
| **WP-4B**<br/>（`fm-dev-release`） | As-Built 現行文書 5 本（`docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md`）同期<br/>対応: `REQ-09`<br/>設計: `[D-2815]` | 入力: `WP-4A` 完了ツリーおよび実測証跡、`42_spec_rpc_*` `[D-2815]` §3<br/>対象: `docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md` の 5 ファイルのみ（**`packages/**`・`build/*.exe`・`90_status.md` 編集厳禁**） | 13 pkg・6 Ring 1・コア 43 syscall（ACP 42）・フル 64 RPC・Ring 0 差分 0 行・`packages/agent_mcp_hub`・確定プロファイル・CLI `/mcp`・Workbench `_allowedServiceIds` 6 種化を実装＆実出力と矛盾なく同期、未実装候補と明確に区別 | 依存: `WP-4A`（直列単独）<br/>後続: 独立 `fm-dev-acceptance`（§7）<br/>確認: 実装・CLI 出力・テスト突合（`E3`）、`git status --porcelain packages/ build/` 空確認 |

---

## 3. Wave 依存関係 DAG・排他ファイル所有権・全ファイル割当総照合表

### 3.1 Wave / WP 依存関係 DAG

```mermaid
flowchart TD
  subgraph Wave1["Wave 1: Wire・Streamable HTTP / SSRF ドライバ ＆ コア 43 Syscall 純化 (直列・11/12 pkg 閉鎖)"]
    WP1A["WP-1A (fm-dev-develop): agent_wire (D-2801, D-2812定数) + agent_drivers (D-2802..D-2804: Streamable HTTP / SSE / SSRF / StdioMcpClient 汎用化・旧 Manager 撤去)"]
    WP1B["WP-1B (fm-dev-develop): agent_runtime (D-2805: 43 syscall 化・D-2806: sessionMcpServers) + agent_kanban / agent_shared_board 追従"]
    G1["Gate G1: Lv.2 implement 確認 (acp 以外 11/12 pkg analyze=0 & 8 pkg test 合格, Ring 0 差分 0)"]
  end

  subgraph Wave2["Wave 2: packages/agent_mcp_hub 新設 (13 pkg 化→12/13 pkg 閉鎖)"]
    WP2A["WP-2A (fm-dev-develop): 13 pkg 登録 (pubspec/mise, dart pub get 独占) + McpHubConfig/Acl/Quarantine/Broker + 2 テスト (D-2806..D-2809, D-2811, D-2815)"]
    WP2B["WP-2B (fm-dev-develop): McpHubSystemService + discoverable 4 cmd + 管理 RPC 4 ルート + serviceStatus/EventBus + サービス結合テスト (D-2806, D-2809..D-2812)"]
    G2["Gate G2: Lv.2 implement 確認 (acp 以外 12/13 pkg analyze=0 & agent_mcp_hub 全 3 テスト合格, Ring 0 差分 0)"]
  end

  subgraph Wave3["Wave 3: agent_acp 統合配線 (全 13 pkg 閉鎖) → 純粋性検査 & Workbench ランチャー並列仕上げ"]
    WP3A["WP-3A (fm-dev-develop): agent_acp Composition Root + 42 記述子 + mcpCapabilities + 3段階プロファイル + context inspect + CLI /mcp + 結合/追従テスト (D-2805, D-2810, D-2812..D-2814)"]
    G3["Gate G3: Lv.2 implement 確認 (全 13 pkg ルート dart analyze=0, 64 RPC, 43/42 syscall, agent_acp テスト合格, Ring 0 差分 0)"]
    WP3B["WP-3B (fm-dev-develop): stage3_architecture_and_purity_test.dart 13 pkg / 6 Ring 1 (30 順序対) 拡張 (D-2805, D-2815)"]
    WP3C["WP-3C (fm-dev-develop): Pure-Wire agent_workbench KanbanCliRunner 6 サービス化 + workbench 全テスト (D-2814)"]
    G4["Gate G4: Lv.2 implement 合流確認 (交差∅, 全 13 pkg analyze=0, 静的 E3 合格, workbench 全テスト合格, Ring 0 差分 0)"]
  end

  subgraph Wave4["Wave 4: 3 AOT ビルド・全体検証・クリーン PATH 観測 → As-Built 5 文書同期"]
    WP4A["WP-4A (fm-dev-tester): mise run build → stage3 全件 → mise run check (13 pkg) → クリーン PATH 実観測 → Ring 0 差分 0 (D-2805, D-2814, D-2815)"]
    WP4B["WP-4B (fm-dev-release): docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md 同期 (D-2815)"]
  end

  ACC["別工程: 独立受け入れ判定 (fm-dev-acceptance) — REQ-01..REQ-09 合否確定"]

  WP1A --> WP1B
  WP1B --> G1
  G1 --> WP2A
  WP2A --> WP2B
  WP2B --> G2
  G2 --> WP3A
  WP3A --> G3
  G3 --> WP3B
  G3 --> WP3C
  WP3B --> G4
  WP3C --> G4
  G4 --> WP4A
  WP4A --> WP4B
  WP4B --> ACC
```

### 3.2 共有作業ツリーにおける排他ファイル所有権・ツール実行独占マトリクス

共有作業ツリー上での同一ファイル同時編集および `pubspec.lock` / `.dart_tool/package_config.json` 競合（複数 WP による同時 `dart pub get`）を構造的に排除する。なお本計画は並列実行数に依存せず、Wave 3 後半（`WP-3B` ∥ `WP-3C`）を直列実行しても同一の成果と確認条件が得られる。

| 実行フェーズ | 実行形態・対象 WP | 厳密な書き込み・削除許可範囲（禁止範囲含む） | 排他性・ツール独占保証 | 統合ゲート担当役・合流確認 |
| :--- | :--- | :--- | :--- | :--- |
| **Wave 1 前半** | 直列単独: `WP-1A` | `packages/agent_wire/{lib,test}/**`、`packages/agent_drivers/{lib,test}/**`<br/>（**禁止**: `packages/agent_kernel/**`、全 `pubspec.*`、`mise.toml`、他 10 pkg 全般、`dart pub get`） | 単独稼働（同時 worker なし・`pubspec.lock` 変更なし） | Lv.2 `implement` leader が `wire`/`kernel`/`domain`/`drivers` `analyze` = 0 ＆ `wire`/`drivers` テスト全件合格・Ring 0 差分 0 を照合し `WP-1B` へ |
| **Wave 1 後半** | 直列単独: `WP-1B` | `packages/agent_runtime/{lib,test}/**`、`packages/agent_kanban/lib/src/runner/task_bound_turn_runner.dart`、`packages/agent_shared_board/test/shared_board_system_service_test.dart`<br/>（**禁止**: `packages/agent_kernel/**`、全 `pubspec.*`、`mise.toml`、`agent_acp/**`、`agent_workbench/**`、`dart pub get`） | 単独稼働（`WP-1A` 成果上にコア 43 syscall 純化を積層） | **Lv.2 `implement` leader（Gate G1）**: Ring 0 差分 0・`agent_acp` 以外 **11/12 pkg `dart analyze` = 0**・8 pkg `dart test` 合格を確認し Wave 2 へ |
| **Wave 2 前半** | 直列単独: `WP-2A` | ルート `pubspec.yaml`、`pubspec.lock`、`mise.toml`、`packages/agent_mcp_hub/**`（新規）<br/>（**禁止**: `packages/agent_kernel/**`、既存 12 pkg のコード・`pubspec.yaml` 全般） | 単独稼働（**13 パッケージ追加に伴うルート `pubspec.yaml` / `mise.toml` / `dart pub get` を単独独占**） | Lv.2 `implement` leader が `dart pub get` 成功・`packages/agent_mcp_hub` `analyze` = 0 ＆ 2 テストスイート合格・Ring 0 差分 0 を照合し `WP-2B` へ |
| **Wave 2 後半** | 直列単独: `WP-2B` | `packages/agent_mcp_hub/{lib,test}/**` のみ<br/>（**禁止**: `packages/agent_kernel/**`、全 `pubspec.*`、`mise.toml`、既存 12 pkg 全般、`dart pub get`） | 単独稼働（`WP-2A` 成果上に `McpHubSystemService`・4 コマンド・4 管理 RPC を直列積層） | **Lv.2 `implement` leader（Gate G2）**: Ring 0 差分 0・`agent_acp` 以外 **12/13 pkg `dart analyze` = 0**・`agent_mcp_hub/test` 全 3 スイート合格を確認し `WP-3A` へ |
| **Wave 3 前半** | 直列単独: `WP-3A` | `packages/agent_acp/pubspec.yaml`、`pubspec.lock`、`packages/agent_acp/lib/**`、`packages/agent_acp/test/**`（**除外**: `stage3_architecture_and_purity_test.dart`）<br/>（**禁止**: `packages/agent_kernel/**`、`stage3_architecture_and_purity_test.dart`、他 12 pkg 全般） | 単独稼働（**`agent_acp` 依存追加に伴う `dart pub get` を単独独占**） | **Lv.2 `implement` leader（Gate G3）**: Ring 0 差分 0・**ルート `dart analyze` 全 13 pkg エラー・警告 0 件**・フル 64 RPC・43/42 syscall・`agent_acp/test`（`stage3_*` 除く）全件合格を確認し Wave 3 後半へ |
| **Wave 3 後半（並列可）** | **共有作業ツリー排他並列可**:<br/>`WP-3B` ∥ `WP-3C`<br/>（直列実行も可） | - **`WP-3B`**: `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` の 1 ファイルのみ<br/>- **`WP-3C`**: `packages/agent_workbench/lib/src/kanban_cli_runner.dart`、`packages/agent_workbench/test/kanban_cli_runner_profile_test.dart` の 2 ファイルのみ<br/>（**共通禁止**: `packages/agent_kernel/**`、全 `pubspec.*`、`mise.toml`、`build/*`、`web/**`、`dart pub get`） | **$\text{Files}(\text{WP-3B}) \cap \text{Files}(\text{WP-3C}) = \emptyset$（重複 0 件）** | **Lv.2 `implement` leader（Gate G4）**: 変更ファイル交差 `∅`・全 13 pkg `dart analyze` = 0・静的 `E3-1/3/4/5/6/7` 合格・`agent_workbench/test` 全件（実デーモン E2E 含む）合格・Ring 0 差分 0 を確認し Wave 4 へ |
| **Wave 4 前半** | 直列単独: `WP-4A` | `build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe`（`mise run build` 再生成のみ）<br/>（**禁止**: `packages/**`・`docs/**`・`pubspec.*`・`mise.toml` を含む全ソース・テスト・文書） | 単独稼働（**`mise run build` 単独独占**・全 13 pkg 検証・クリーン `PATH` 観測） | **Lv.2 `implement` leader**: 5 段階すべてエラー 0 件・3 `.exe` サイズ＆SHA-256・Ring 0 差分 0 行を確認し `WP-4B` へ |
| **Wave 4 後半** | 直列単独: `WP-4B` | `docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md` の 5 ファイルのみ<br/>（**禁止**: `packages/**`、`build/*.exe`、`docs/plan_20261226_ring1_mcp_hub/90_status.md`） | 単独稼働（`WP-4A` のバイナリ・テスト証跡の有効性を 100% 保持） | **Lv.2 `implement` leader**: `git status --porcelain packages/ build/` 空を確認し、`env_manifest.md` と `90_status.md` を更新して独立 `fm-dev-acceptance` 工程へ引き渡す |

### 3.3 `40_specification.md` §5 全対象ファイル → 排他担当 WP 割当総照合表（漏れ・重複ゼロ確認済み）

`40_specification.md` §5.1（新規 18 ファイル）・§5.2（既存編集 48 ファイル＋任意ヘルパ 1 ファイル＋`pubspec.lock`）・§5.3（編集禁止 Ring 0）の全件割当は以下のとおり。並列実行 WP 間の重複は **0 件**、直列積層対象は `packages/agent_mcp_hub/lib/agent_mcp_hub.dart`（`WP-2A` 新設 → `WP-2B` バレル追記）の 1 ファイルのみである。

| 区分 | パッケージ / 領域 | 対象ファイル（[40_specification.md](./40_specification.md) §5 全件） | 排他担当 WP |
| :--- | :--- | :--- | :---: |
| **既存編集（5 件）** | `agent_wire` | `lib/agent_wire.dart`、`lib/src/{mcp_server_spec,command_splitter,acp_protocol_constants}.dart`、`test/secret_redactor_and_wire_utils_test.dart` | **`WP-1A`** |
| **新規（4 件）＋既存編集（3 件＋任意 1 件）** | `agent_drivers` | 新規: `lib/src/mcp/{mcp_http_ssrf_policy,mcp_sse_decoder,streamable_http_mcp_transport}.dart`、`test/streamable_http_mcp_transport_test.dart`<br/>既存編集: `lib/agent_drivers.dart`、`lib/src/mcp/stdio_mcp_client.dart`、`test/dirty_swap_and_mcp_drivers_test.dart`（および必要時のみ `lib/src/common/ip_address_guard.dart` 静的ヘルパ追記） | **`WP-1A`** |
| **既存編集（9 件）** | `agent_runtime` | `lib/src/syscalls/syscall_catalog.dart`、`lib/src/prompts/agent_prompts.dart`、`lib/src/bootstrap/{bootstrap_config,bootstrap_driver_wiring}.dart`、`lib/src/kernel_bootstrap.dart`、`lib/src/services/system_service.dart`、`test/{agent_prompts,syscall_catalog_and_access_guard,kernel_bootstrap_and_model_policy}_test.dart` | **`WP-1B`** |
| **既存編集（1 件）** | `agent_kanban` | `lib/src/runner/task_bound_turn_runner.dart` | **`WP-1B`** |
| **既存編集（1 件）** | `agent_shared_board` | `test/shared_board_system_service_test.dart` | **`WP-1B`** |
| **既存編集（2 件＋lock）** | ワークスペース設定 | ルート `pubspec.yaml`、`mise.toml`（＋ `pubspec.lock` 更新） | **`WP-2A`** |
| **新規（8 件）** | `agent_mcp_hub`（Wave 2 前半） | `pubspec.yaml`、`lib/agent_mcp_hub.dart`（初期バレル）、`lib/src/{mcp_hub_config,mcp_hub_acl,mcp_hub_broker,mcp_output_quarantine}.dart`、`test/{mcp_hub_broker_lifecycle,mcp_hub_config_acl_and_quarantine}_test.dart` | **`WP-2A`** |
| **新規（4 件）＋直列積層（1 件）** | `agent_mcp_hub`（Wave 2 後半） | 新規: `lib/src/mcp_hub_system_service.dart`、`lib/src/syscalls/mcp_hub_command_specs.dart`、`lib/src/rpc/mcp_hub_rpc_handlers.dart`、`test/mcp_hub_progressive_disclosure_and_service_test.dart`<br/>直列積層: `lib/agent_mcp_hub.dart`（公開バレル追記） | **`WP-2B`** |
| **新規（2 件）＋既存編集（19 件＋lock）** | `agent_acp`（`stage3_*` 除く） | `pubspec.yaml`（＋ `pubspec.lock` 更新）、`lib/src/{acp_syscall_catalog,acp_server}.dart`、`lib/src/server/{acp_bootstrap_wiring,acp_host_interfaces,service_profile_resolver,session_lifecycle_rpc_handlers,session_prompt_rpc_handlers}.dart`、新規 `lib/src/cli/cli_mcp_commands.dart`、`lib/src/cli/{cli_slash_commands,context_inspect_subcommand}.dart`、新規 `test/mcp_hub_service_integration_test.dart`、追従 9 本 `test/{acp_rpc_router_and_syscall_catalog,acp_stage3_team_and_cli,service_profile_resolver,four_config_matrix,context_inspect_tokens,multi_service_coexistence,conference_service_integration,growth_service_integration,acp_cli_profile_forwarding}_test.dart` | **`WP-3A`** |
| **既存編集（1 件）** | `agent_acp`（純粋性検査） | `test/stage3_architecture_and_purity_test.dart` | **`WP-3B`** |
| **既存編集（2 件）** | `agent_workbench` | `lib/src/kanban_cli_runner.dart`、`test/kanban_cli_runner_profile_test.dart` | **`WP-3C`** |
| **再ビルド検証（3 件）** | AOT 配布バイナリ | `build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe` | **`WP-4A`** |
| **既存編集（5 件）** | As-Built 現行文書 | `docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md` | **`WP-4B`** |
| **編集厳禁** | Ring 0 TCB | **`packages/agent_kernel/**`（差分 0 行厳守）** | **全 WP 編集禁止** |

---

## 4. 要件（`REQ-01`〜`REQ-09`）および設計 ID（`D-2801`〜`D-2815`）トレーサビリティ表

### 4.1 要求（`REQ-01`〜`REQ-09`）→ 対象設計 ID・担当 WP マッピング（`90_status.md` 転記用）

| REQ ID | 要件要約（正本: `30_requirement.md`） | 対象設計 ID（正本: `40_specification.md`） | 担当 WP | 証跡区分 |
| :--- | :--- | :--- | :--- | :---: |
| **`REQ-01`** | `packages/agent_mcp_hub`（`serviceId: 'mcp_hub'`）新設とオンデマンド・ライフサイクル管理（最小権限マウント・Lazy Spawn/Connect・単一接続共有・Clock DI アイドル回収・クラッシュ後透過復旧・`tools/list_changed`・0 残留） | `D-2804, D-2806, D-2807` | `WP-1A, WP-1B, WP-2A, WP-2B` | `E1`, `E3` |
| **`REQ-02`** | `Streamable HTTP` トランスポート実装（Wire 拡張・JSON/SSE・`MCP-Protocol-Version`/`Mcp-Session-Id`・`HTTP DELETE`・`headers` マスク・4 層 SSRF 防御・ACP `initialize` `mcpCapabilities`・`session/new` `http` 受理／`"sse"` 拒否） | `D-2801, D-2802, D-2803, D-2804, D-2807, D-2813` | `WP-1A, WP-2A, WP-3A` | `E1`, `E3` |
| **`REQ-03`** | Progressive Disclosure `discoverable` コマンド群（`list_servers` / `search_tools` / `describe_tool` / `call_tool`、`direct: 0`・Segment 0 保護）と Ring 0 承認署名隔離・構造化監査・Quota 単一消費 | `D-2810` | `WP-2B, WP-3A` | `E1`, `E3` |
| **`REQ-04`** | ペルソナ別サーバー ACL・実行セッション種別／リング遮断・宣言的設定ファイル（Bot Home VFS Read-Only 保護）と `--mcp-server` / `session/new` 統合 | `D-2806, D-2808, D-2809` | `WP-1B, WP-2A, WP-2B, WP-3A` | `E1`, `E3` |
| **`REQ-05`** | 外部 MCP 出力・ツール説明文の検疫（`env`/`headers` 秘密マスク・`IoPayloadCapper` 上限キャップ＆スピル・非信頼データ境界タグ付け＆制御文字サニタイズ） | `D-2801, D-2808, D-2811` | `WP-1A, WP-2A, WP-2B` | `E1`, `E3` |
| **`REQ-06`** | コアからの `sys_mcp_list_tools` / `sys_mcp_call` 完全撤去（コア 43 syscall / `kAcpSyscallCatalog` 42 記述子化・`mcp_hub` 一本化・Ring 0 差分 0 行・非マウント時 Fail-Closed） | `D-2804, D-2805` | `WP-1A, WP-1B, WP-3A, WP-4A` | `E1`, `E3` |
| **`REQ-07`** | Plane 2 管理 RPC 4 ルート・`serviceStatus.mcp_hub`・`mcp_hub.*` EventBus・CLI `/mcp`・確定 3 段階プロファイル（`core` 0 / `coding` 4 / `full` 6）・`context inspect`・Workbench `KanbanCliRunner` 6 サービス化 | `D-2812, D-2813, D-2814` | `WP-1A, WP-2B, WP-3A, WP-3C, WP-4A` | `E1`, `E2` |
| **`REQ-08`** | Ring 0 差分 0 行・`E3-1`〜`E3-7` 13 パッケージ（6 Ring 1・30 順序対）拡張・Windows 単体 AOT 3 `.exe` 再ビルド（`mise run build` / `mise run check`）と SDK 除外クリーン `PATH` 実観測 | `D-2805, D-2815` | `WP-1B, WP-2A, WP-3B, WP-4A` | `E1`, `E2`, `E3` |
| **`REQ-09`** | As-Built 5 文書（`docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md`）同期 | `D-2815` | `WP-4B` | `E3` |

### 4.2 設計 ID（`D-2801`〜`D-2815`）逆引き確認（全 15 件漏れゼロ）

| 設計 ID | 担当 WP | 設計 ID | 担当 WP | 設計 ID | 担当 WP |
| :---: | :--- | :---: | :--- | :---: | :--- |
| `D-2801` | `WP-1A` | `D-2806` | `WP-1B, WP-2A, WP-2B` | `D-2811` | `WP-2A, WP-2B` |
| `D-2802` | `WP-1A` | `D-2807` | `WP-2A` | `D-2812` | `WP-1A, WP-2B, WP-3A` |
| `D-2803` | `WP-1A` | `D-2808` | `WP-2A` | `D-2813` | `WP-3A` |
| `D-2804` | `WP-1A` | `D-2809` | `WP-2A, WP-2B` | `D-2814` | `WP-3A, WP-3C, WP-4A` |
| `D-2805` | `WP-1A, WP-1B, WP-3A, WP-3B, WP-4A` | `D-2810` | `WP-2B, WP-3A` | `D-2815` | `WP-2A, WP-3B, WP-4A, WP-4B` |

---

## 5. 各ワークパッケージ詳細定義

### WP-1A: Wire 拡張・Streamable HTTP / SSRF / SSE ドライバ新設・`StdioMcpClient` 汎用化＆旧 `McpServerManager` 撤去

- **WP-ID / 目的 / 対応REQ**: `WP-1A`（担当役: `fm-dev-develop`） / `packages/agent_wire` へ `Streamable HTTP` 対応モデル・`headers` 秘密マスク・管理 RPC 定数 4 件を追加し、`packages/agent_drivers` へ 4 層 SSRF 防御（`McpHttpSsrfPolicy`）・WHATWG SSE デコーダ（`McpSseDecoder`）・`StreamableHttpMcpTransport` を新設、`StdioMcpClient` を `stdio`/`http` 両対応へ汎用化して旧 `McpServerManager` / `buildMcp*` を撤去する / `REQ-01`, `REQ-02`, `REQ-05`, `REQ-06`, `REQ-07`（設計 ID: `[D-2801]`〜`[D-2805]`, `[D-2812]`）
- **必要な入力・参照版**: 基準ソース版 `092e7fd`、[40_specification.md](./40_specification.md) §4・§5、[42_spec_wire_drivers_and_core_cleanup.md](./42_spec_wire_drivers_and_core_cleanup.md) `[D-2801]`〜`[D-2804]`、[42_spec_rpc_cli_profiles_and_purity.md](./42_spec_rpc_cli_profiles_and_purity.md) `[D-2812]` 定数、[docs/cheatsheet/mcp_and_supervisor_signals.md](../cheatsheet/mcp_and_supervisor_signals.md) §1.5
- **変更する範囲と維持する振る舞い**:
  - **編集（`packages/agent_wire`）**:
    - `packages/agent_wire/lib/src/mcp_server_spec.dart`（`[D-2801]`：`McpHttpHeader`, `WireMcpHttpHeader`, `McpServerSpec.http`, `url`/`headers`/`allowPrivateNetwork`/`idleTimeoutSeconds`, `toWireJson`/`toJson(redactEnvValues: true)` の `headers` マスク、`registerSecrets`）
    - `packages/agent_wire/lib/src/command_splitter.dart`（`[D-2801]`：`parseWireMcpServerSpec` の `type: "http"` 対応・`"sse"` Fail-Closed 拒否）
    - `packages/agent_wire/lib/src/acp_protocol_constants.dart`（`[D-2812]`：`AcpMethods.mcpHubStatus`, `mcpHubServers`, `mcpHubReload`, `mcpHubDisconnect` 追加）
    - `packages/agent_wire/lib/agent_wire.dart`（`McpHttpHeader`, `WireMcpHttpHeader` export）
    - `packages/agent_wire/test/secret_redactor_and_wire_utils_test.dart`（`[D-2801]` §3 テスト追加）
  - **新規・編集（`packages/agent_drivers`）**:
    - 新規 `packages/agent_drivers/lib/src/mcp/mcp_http_ssrf_policy.dart`（`[D-2803]`：4 層 SSRF 防御・DNS ピン留め）
    - 新規 `packages/agent_drivers/lib/src/mcp/mcp_sse_decoder.dart`（`[D-2802]`：WHATWG 空行区切り SSE デコーダ・4 MiB 上限）
    - 新規 `packages/agent_drivers/lib/src/mcp/streamable_http_mcp_transport.dart`（`[D-2802]`：JSON/SSE・`MCP-Protocol-Version`/`Mcp-Session-Id`・非 `200` `drain`・`404 MCP_SESSION_EXPIRED`・`HTTP DELETE`・キャンセル／タイムアウト）
    - 編集 `packages/agent_drivers/lib/src/common/ip_address_guard.dart`（必要時のみループバック／プライベート判定静的ヘルパ追記。既存 `isPublicGlobalAddress` 挙動は 100% 不変）
    - 編集 `packages/agent_drivers/lib/src/mcp/stdio_mcp_client.dart`（`[D-2804]`, `[D-2805]`：`StdioMcpClient.http` / `fromSpec`・`spec.registerSecrets`・`MCP_SESSION_EXPIRED` 伝播、旧 `McpServerManager` / `buildMcp*` 撤去）
    - 編集 `packages/agent_drivers/lib/agent_drivers.dart`（新規 3 クラス export）
    - 新規 `packages/agent_drivers/test/streamable_http_mcp_transport_test.dart`（`[D-2802]` §3, `[D-2803]` §2 ローカル `HttpServer` 全検証）
    - 編集 `packages/agent_drivers/test/dirty_swap_and_mcp_drivers_test.dart`（`[D-2804]` §2：旧 `McpServerManager`/`buildMcp*` テストを `StdioMcpClient` 直接テストへ更新）
  - **編集禁止**: **`packages/agent_kernel/**`（Ring 0 差分 0 行）**、全 `pubspec.*`、`mise.toml`、`packages/agent_runtime/**`、他 9 パッケージ全般
  - **維持する振る舞い**: `McpServerSpec(name: ..., command: ...)` の既存 `stdio` 名前付き呼び出し互換（Ring 0 `mcp_contract.dart` 無変更維持）、`StdioMcpTransport` の `runInShell: false`・環境変数サニタイズ・Win32 Job Object 隔離・`stderr` リングバッファ、`IpAddressGuard.isPublicGlobalAddress` 既存判定。
- **作る成果**:
  1. `Streamable HTTP` 対応の `agent_wire` モデル＆定数と、4 層 SSRF 防御＋JSON/SSE 対応の `StreamableHttpMcpTransport` および汎用化 `StdioMcpClient`。
  2. ローカル `HttpServer` モックによる Streamable HTTP・SSRF・秘密マスク自動テストスイート。
- **開始条件・依存**: なし（`implement` 開始直後に即時着手可能）。
- **完了条件・確認方法**:
  - `dart analyze packages/agent_wire packages/agent_kernel packages/agent_domain packages/agent_drivers` がエラー・警告 0 件。
  - `dart test packages/agent_wire/test packages/agent_drivers/test` が全件合格。
  - `git diff 092e7fd -- packages/agent_kernel/` が空。
- **統合先・後続への引き渡し**: `WP-1B` へ引き渡し。
- **未実施・未解決**: なし。

---

### WP-1B: コア `agent_runtime` 43 Syscall 純化・`sessionMcpServers` 伝播経路・`agent_kanban` / `agent_shared_board` 追従

- **WP-ID / 目的 / 対応REQ**: `WP-1B`（担当役: `fm-dev-develop`） / `packages/agent_runtime` から `sys_mcp_list_tools` / `sys_mcp_call`（コア 45→43 syscall 化）と旧 `mcpServerManager` / `connectMcpServers` / `renderDynamicContextSummary` を完全撤去し、`ServiceSessionCompilationContext.sessionMcpServers` を追加のうえ `agent_kanban` / `agent_shared_board` を追従させ、`agent_acp` 以外の既存 11/12 パッケージを閉鎖する / `REQ-01`, `REQ-04`, `REQ-06`, `REQ-08`（設計 ID: `[D-2805]`, `[D-2806]`）
- **必要な入力・参照版**: `WP-1A` 完了ツリー、[40_specification.md](./40_specification.md) §4・§5、[42_spec_wire_drivers_and_core_cleanup.md](./42_spec_wire_drivers_and_core_cleanup.md) `[D-2805]`、[42_spec_mcp_hub_service_and_security.md](./42_spec_mcp_hub_service_and_security.md) `[D-2806]`
- **変更する範囲と維持する振る舞い**:
  - **編集（`packages/agent_runtime`）**:
    - `packages/agent_runtime/lib/src/syscalls/syscall_catalog.dart`（`[D-2805]`：`sys_mcp_list_tools` / `sys_mcp_call`・`_staticMcpSchemas`・`hasMcpManager` 撤去 → `coreEntries.length == 43`）
    - `packages/agent_runtime/lib/src/prompts/agent_prompts.dart`（`[D-2805]`：旧 `sys_mcp_*` 箇条書き撤去・グループチャットポリシー文言汎用化）
    - `packages/agent_runtime/lib/src/bootstrap/bootstrap_config.dart`, `packages/agent_runtime/lib/src/bootstrap/bootstrap_driver_wiring.dart`, `packages/agent_runtime/lib/src/kernel_bootstrap.dart`（`[D-2805]`：旧 `mcpServerManager` / `connectMcpServers` / `buildMcpSyscallDefinitions` / `renderDynamicContextSummary` 撤去、`config.mcpServers` の `registerSecrets` と `ServiceSessionCompilationContext(sessionMcpServers: config.mcpServers)` 受け渡し維持）
    - `packages/agent_runtime/lib/src/services/system_service.dart`（`[D-2806]`：`ServiceSessionCompilationContext` へ `List<McpServerSpec> sessionMcpServers = const []` 追加）
    - `packages/agent_runtime/test/{agent_prompts,syscall_catalog_and_access_guard,kernel_bootstrap_and_model_policy}_test.dart`（43 syscall・`sys_mcp_*` 撤去・`mcpManager` 参照撤去に追従）
  - **編集（既存 Ring 1 追従 2 ファイル）**:
    - `packages/agent_kanban/lib/src/runner/task_bound_turn_runner.dart`（`[D-2805]`：`bootstrap.renderDynamicContextSummary()` 呼び出し撤去）
    - `packages/agent_shared_board/test/shared_board_system_service_test.dart`（`coreEntries` 43 確認追従）
  - **編集禁止**: **`packages/agent_kernel/**`（Ring 0 差分 0 行）**、全 `pubspec.*`、`mise.toml`、`packages/agent_acp/**`、`packages/agent_workbench/**`、`packages/agent_wire/**`、`packages/agent_drivers/**`
  - **維持する振る舞い**: コア 43 syscall のすべての挙動、`ServiceRegistry` / `SyscallGate` の Ring 1 `sys_service_*` 実行・権限・`IoPayloadCapper` 機構、起動時／セッション時 `McpServerSpec` の `SecretRedactor` 登録。
- **作る成果**:
  1. `sys_mcp_list_tools` / `sys_mcp_call` および旧 MCP 直接結線を完全撤去したコア 43 syscall ランタイムと `sessionMcpServers` 伝播契約。
  2. `agent_acp` 以外の既存 11/12 パッケージのコンパイル・テスト閉鎖。
- **開始条件・依存**: `WP-1A` 完了（直列単独）。
- **完了条件・確認方法**:
  - `dart analyze packages/agent_wire packages/agent_kernel packages/agent_domain packages/agent_drivers packages/agent_runtime packages/agent_kanban packages/agent_shared_board packages/agent_observer packages/agent_growth packages/agent_conference packages/agent_workbench` がエラー・警告 0 件（11/12 pkg 閉鎖）。
  - `dart test packages/agent_wire/test packages/agent_drivers/test packages/agent_runtime/test packages/agent_kanban/test packages/agent_shared_board/test packages/agent_observer/test packages/agent_growth/test packages/agent_conference/test` が全件合格。
  - `git diff 092e7fd -- packages/agent_kernel/` が空。
- **統合先・後続への引き渡し**: **Gate G1**（Lv.2 `implement` leader が 11/12 pkg 閉鎖と Ring 0 差分 0 を確認後、`WP-2A` を起動）。
- **未実施・未解決**: なし。

---

### WP-2A: `packages/agent_mcp_hub` 新設（13 パッケージ登録）・設定/ACL/検疫・`McpHubBroker` 実装

- **WP-ID / 目的 / 対応REQ**: `WP-2A`（担当役: `fm-dev-develop`） / 13 パッケージ目 `packages/agent_mcp_hub` を新設してルート `pubspec.yaml` と `mise.toml` へ登録し、宣言的設定ローダ（4 ソース優先順位・Fail-Closed 検証）・ペルソナ別 ACL・出力／説明文検疫（`McpOutputQuarantine`）・オンデマンドブローカ（`McpHubBroker`：Lazy Spawn/Connect・単一フライト合流・複数セッション共有・Clock DI アイドル回収・`404`/クラッシュ透過復旧・`tools/list_changed`・0 残留）および 2 テストスイートを完成させる / `REQ-01`, `REQ-02`, `REQ-04`, `REQ-05`, `REQ-08`（設計 ID: `[D-2806]`〜`[D-2809]`, `[D-2811]`, `[D-2815]`）
- **必要な入力・参照版**: Gate G1 通過ツリー、[40_specification.md](./40_specification.md) §4・§5、[42_spec_mcp_hub_service_and_security.md](./42_spec_mcp_hub_service_and_security.md) `[D-2806]`〜`[D-2809]`, `[D-2811]`、[42_spec_rpc_cli_profiles_and_purity.md](./42_spec_rpc_cli_profiles_and_purity.md) `[D-2815]`
- **変更する範囲と維持する振る舞い**:
  - **編集（ワークスペース設定・`dart pub get` 単独独占）**:
    - ルート `pubspec.yaml`（`workspace:` に `- packages/agent_mcp_hub` 追加）、`pubspec.lock`（`dart pub get`）
    - `mise.toml`（`pub:get` / `analyze` / `test` 13 pkg 化、`build:daemon` / `build:cli` `sources` に `"packages/agent_mcp_hub/**/*.dart"`、`test` タスクに `packages/agent_mcp_hub/test` 追加）
  - **新規作成（`packages/agent_mcp_hub`）**:
    - `packages/agent_mcp_hub/pubspec.yaml`（コア `agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`, `path` のみ依存。**`dev_dependencies` を含め他 5 Ring 1・`agent_acp`・`agent_workbench` への依存厳禁**）
    - `packages/agent_mcp_hub/lib/agent_mcp_hub.dart`（初期公開バレル）
    - `packages/agent_mcp_hub/lib/src/mcp_hub_config.dart`（`[D-2808]`）
    - `packages/agent_mcp_hub/lib/src/mcp_hub_acl.dart`（`[D-2809]`）
    - `packages/agent_mcp_hub/lib/src/mcp_output_quarantine.dart`（`[D-2811]`）
    - `packages/agent_mcp_hub/lib/src/mcp_hub_broker.dart`（`[D-2807]`）
    - `packages/agent_mcp_hub/test/mcp_hub_broker_lifecycle_test.dart`（`[D-2807]` §2：ローカル `stdio` モック＋ローカル `HttpServer` モックによる Lazy・単一フライト・共有・障害隔離・Clock DI 回収＆再接続・クラッシュ/`404` 復旧・`tools/list_changed`・`dispose()` 0 残留）
    - `packages/agent_mcp_hub/test/mcp_hub_config_acl_and_quarantine_test.dart`（`[D-2808]` §3, `[D-2809]` §3, `[D-2811]` §2：4 ソース優先順位・重複/不正 JSON 拒否・ペルソナ ACL・秘密マスク・境界タグ＆エスケープ・制御文字サニタイズ）
  - **編集禁止**: **`packages/agent_kernel/**`（Ring 0 差分 0 行）**、既存 12 パッケージのコード・`pubspec.yaml` 全般
  - **維持する振る舞い**: `packages/agent_mcp_hub/lib/` 配下の直接 `stdout` 参照 0 件（`E3-3`）、`env[].value`/`headers[].value` のログ・例外・応答非露出、設定ロード・登録時の副作用 0（Lazy 厳守）。
- **作る成果**:
  1. 13 パッケージ登録・`dart pub get` 完走済みの `packages/agent_mcp_hub` 内部基盤（設定・ACL・検疫・ブローカ）。
  2. ブローカライフサイクルおよび設定/ACL/検疫を実証する 2 テストスイート。
- **開始条件・依存**: Gate G1 通過（直列単独）。
- **完了条件・確認方法**:
  - `dart pub get` 成功。
  - `dart analyze packages/agent_mcp_hub` がエラー・警告 0 件。
  - `dart test packages/agent_mcp_hub/test`（2 スイート全件）が合格。
  - `packages/agent_mcp_hub/pubspec.yaml` および `lib/` に他 5 Ring 1 パッケージ参照が 0 件、`git diff 092e7fd -- packages/agent_kernel/` が空。
- **統合先・後続への引き渡し**: `WP-2B` へ引き渡し。
- **未実施・未解決**: なし。

---

### WP-2B: `McpHubSystemService`・Progressive Disclosure 4 コマンド・Plane 2 管理 RPC 4 ルート完成

- **WP-ID / 目的 / 対応REQ**: `WP-2B`（担当役: `fm-dev-develop`） / `McpHubSystemService`（最小権限 `ServiceHostCore` + `ServiceHostWorkspace`・`ServiceManifest`・`botHomeReadOnlySubpaths: ['services/mcp_hub']`・セッション種別遮断・`onBeforeWorkspaceSwitch`・冪等 `dispose()`）、Progressive Disclosure `discoverable` 4 コマンド（`list_servers` / `search_tools` / `describe_tool` / `call_tool`・承認署名隔離・`IoPayloadCapper` 連携）、Plane 2 管理 RPC 4 ルート・`serviceStatus.mcp_hub`・`mcp_hub.*` EventBus、およびサービス結合テストを完成させる / `REQ-01`, `REQ-03`, `REQ-04`, `REQ-05`, `REQ-07`（設計 ID: `[D-2806]`, `[D-2809]`, `[D-2810]`, `[D-2811]`, `[D-2812]`）
- **必要な入力・参照版**: `WP-2A` 完了ツリー、[40_specification.md](./40_specification.md) §4、[42_spec_mcp_hub_service_and_security.md](./42_spec_mcp_hub_service_and_security.md) `[D-2806]`, `[D-2809]`〜`[D-2811]`、[42_spec_rpc_cli_profiles_and_purity.md](./42_spec_rpc_cli_profiles_and_purity.md) `[D-2812]`
- **変更する範囲と維持する振る舞い**:
  - **新規・直列積層（`packages/agent_mcp_hub` のみ）**:
    - 新規 `packages/agent_mcp_hub/lib/src/syscalls/mcp_hub_command_specs.dart`（`[D-2810]`：`list_servers`, `search_tools`, `describe_tool`, `call_tool`、全件 `discoverable`・JSON Schema・非 `null` `example`・承認署名 `'<server>:<tool>'`・`applyIoCap: true`）
    - 新規 `packages/agent_mcp_hub/lib/src/rpc/mcp_hub_rpc_handlers.dart`（`[D-2812]`：`_fm_agent_os/mcp_hub/{status,servers,reload,disconnect}`）
    - 新規 `packages/agent_mcp_hub/lib/src/mcp_hub_system_service.dart`（`[D-2806]`, `[D-2809]`, `[D-2812]`：`mountWith(core:, workspace:)`、`contributeToSession`、`registerRpcRoutes`、`contributeStatus`、`mcp_hub.*` EventBus、`onBeforeWorkspaceSwitch`、冪等 `dispose()`）
    - 直列積層 `packages/agent_mcp_hub/lib/agent_mcp_hub.dart`（公開バレル追記）
    - 新規 `packages/agent_mcp_hub/test/mcp_hub_progressive_disclosure_and_service_test.dart`（`[D-2806]` §2, `[D-2808]` VFS Read-Only 保護、`[D-2809]` Ring 3 / グループ / 相談 / Bootstrap / Retrospective 遮断、`[D-2810]` §3 60 ツール `search_tools` / `describe_tool` / `call_tool` 承認署名隔離・`isError: true`・巨大出力キャップ＆スピル・監査帰属・Quota 単一消費、`[D-2812]` 4 RPC・`serviceStatus`・EventBus）
  - **編集禁止**: **`packages/agent_kernel/**`（Ring 0 差分 0 行）**、全 `pubspec.*`、`mise.toml`、既存 12 パッケージ全般、`dart pub get`
  - **維持する振る舞い**: `ServiceHostRuntime`・`ServiceHostExtensions` への非依存（最小権限）、`direct: 0`（Segment 0 不変）、他 5 Ring 1 への非依存、`stdout` 参照 0 件。
- **作る成果**:
  1. `McpHubSystemService` 完成版（4 `discoverable` コマンド＋4 Plane 2 管理 RPC＋`serviceStatus.mcp_hub`＋`mcp_hub.*` EventBus）。
  2. `packages/agent_mcp_hub/test` 全 3 スイートの完走と 12/13 パッケージ閉鎖。
- **開始条件・依存**: `WP-2A` 完了（直列単独）。
- **完了条件・確認方法**:
  - `dart analyze packages/agent_wire packages/agent_kernel packages/agent_domain packages/agent_drivers packages/agent_runtime packages/agent_kanban packages/agent_shared_board packages/agent_observer packages/agent_growth packages/agent_conference packages/agent_mcp_hub packages/agent_workbench` がエラー・警告 0 件（12/13 pkg 閉鎖）。
  - `dart test packages/agent_mcp_hub/test`（全 3 スイート）が合格。
  - `git diff 092e7fd -- packages/agent_kernel/` が空。
- **統合先・後続への引き渡し**: **Gate G2**（Lv.2 `implement` leader が 12/13 pkg 閉鎖・`agent_mcp_hub` 全テスト合格・Ring 0 差分 0 を確認後、`WP-3A` を起動）。
- **未実施・未解決**: なし。

---

### WP-3A: `packages/agent_acp` Composition Root 統合・42 記述子・`mcpCapabilities`・3 段階プロファイル・CLI `/mcp`

- **WP-ID / 目的 / 対応REQ**: `WP-3A`（担当役: `fm-dev-develop`） / `packages/agent_acp` に `agent_mcp_hub` を配線し、`kAcpSyscallCatalog` 42 記述子化、`initialize` の `mcpCapabilities: {"http": true, "sse": false}` 宣伝、`session/new` の `stdio`/`http` Lazy 登録＆`"sse"` Fail-Closed 拒否、確定 3 段階プロファイル（`core` 0 / `coding` 4 / `full` 6）、`context inspect` 診断、CLI `/mcp` コマンド、および新規結合テスト＋既存追従 9 テストを完成させ、**ワークスペース全 13 パッケージをコンパイル閉鎖**する / `REQ-02`, `REQ-03`, `REQ-04`, `REQ-06`, `REQ-07`（設計 ID: `[D-2805]`, `[D-2810]`, `[D-2812]`, `[D-2813]`, `[D-2814]`）
- **必要な入力・参照版**: Gate G2 通過ツリー、[40_specification.md](./40_specification.md) §4・§5、[42_spec_wire_drivers_and_core_cleanup.md](./42_spec_wire_drivers_and_core_cleanup.md) `[D-2805]`、[42_spec_rpc_cli_profiles_and_purity.md](./42_spec_rpc_cli_profiles_and_purity.md) `[D-2812]`〜`[D-2814]`
- **変更する範囲と維持する振る舞い**:
  - **編集・新規（`packages/agent_acp`・Wave 3 の `dart pub get` 単独独占）**:
    - `packages/agent_acp/pubspec.yaml`（`agent_mcp_hub` workspace 依存追加）、`pubspec.lock`（`dart pub get`）
    - `packages/agent_acp/lib/src/acp_syscall_catalog.dart`（`[D-2805]`：`sys_mcp_list_tools` / `sys_mcp_call` 撤去 → 42 記述子）
    - `packages/agent_acp/lib/src/acp_server.dart`, `packages/agent_acp/lib/src/server/acp_host_interfaces.dart`（`[D-2812]`, `[D-2813]`, `[D-2814]`：`McpHubSystemService` 生成・`isServiceMounted(String serviceId)` 公開・フル 64 RPC ルート）
    - `packages/agent_acp/lib/src/server/service_profile_resolver.dart`（`[D-2814]`：`kKnownBuiltinServiceIds` 6 種、`core` 0 / `coding` 4 / `full` 6、ヘルプ文言更新）
    - `packages/agent_acp/lib/src/server/session_lifecycle_rpc_handlers.dart`, `packages/agent_acp/lib/src/server/acp_bootstrap_wiring.dart`, `packages/agent_acp/lib/src/server/session_prompt_rpc_handlers.dart`（`[D-2805]`, `[D-2813]`：`initialize` `mcpCapabilities`・`parseSessionMcpServers` `http`/`sse`・旧 `connectMcpServers`/`renderDynamicContextSummary` 撤去。CLI `--mcp-server` と `session/new` `mcpServers` を `mergeMcpServers` で事前合体せず、`sessionMcpSpecs` のみを `ServiceSessionCompilationContext.sessionMcpServers` へ渡し、CLI 分は `McpHubSystemService(cliMcpServers: config.mcpServers)` の共有スコープへ一元化する）
    - 新規 `packages/agent_acp/lib/src/cli/cli_mcp_commands.dart`、編集 `packages/agent_acp/lib/src/cli/cli_slash_commands.dart`（`[D-2813]`：`/mcp [status|servers|reload|disconnect]`、非マウント案内）
    - `packages/agent_acp/lib/src/cli/context_inspect_subcommand.dart`（`[D-2814]`：`McpHubSystemService` 配線）
    - 新規 `packages/agent_acp/test/mcp_hub_service_integration_test.dart`（`[D-2812]` §3, `[D-2813]` §3：4 RPC・`serviceStatus.mcp_hub`・EventBus・`initialize` `mcpCapabilities` マウント/非マウント差分・`session/new` `http`/`sse`・CLI `/mcp`・非マウント `-32601` / 43 syscall Fail-Closed）
    - 追従テスト 9 本: `packages/agent_acp/test/{acp_rpc_router_and_syscall_catalog,acp_stage3_team_and_cli,service_profile_resolver,four_config_matrix,context_inspect_tokens,multi_service_coexistence,conference_service_integration,growth_service_integration,acp_cli_profile_forwarding}_test.dart`（43/42 syscall・64 RPC・6 サービスプロファイル・`context inspect` トークン検証へ追従）
  - **編集禁止**: **`packages/agent_kernel/**`（Ring 0 差分 0 行）**、**`packages/agent_acp/test/stage3_architecture_and_purity_test.dart`**（`WP-3B` 排他所有）、他 12 パッケージ全般、`mise.toml`
  - **維持する振る舞い**: 既存 5 Ring 1 サービス（`kanban`, `shared_board`, `observer`, `growth`, `conference`）の RPC・CLI・プロファイル後方互換、未知プロファイル／未知サービス ID の `exitCode = 64`、デーモン `stdout` 100% NDJSON 純粋性。
- **作る成果**:
  1. ワークスペース全 13 パッケージのコンパイル完全閉鎖（ルート `dart analyze` = 0）。
  2. `McpHubSystemService` 統合済みの `AcpServer`（フル 64 RPC）・CLI `/mcp`・確定 3 段階プロファイル・`context inspect` と全結合／追従テスト。
- **開始条件・依存**: Gate G2 通過（直列単独）。
- **完了条件・確認方法**:
  - `dart pub get` 成功。
  - ルート `dart analyze`（全 13 パッケージ）がエラー・警告 0 件。
  - `packages/agent_acp/test/` 配下の全テスト（`stage3_architecture_and_purity_test.dart` 除く）が全件合格。
  - `git diff 092e7fd -- packages/agent_kernel/` が空。
- **統合先・後続への引き渡し**: **Gate G3**（Lv.2 `implement` leader が全 13 pkg ルート `dart analyze` = 0・64 RPC・`agent_acp/test` 合格・Ring 0 差分 0 を確認後、`WP-3B` ∥ `WP-3C` を起動）。
- **未実施・未解決**: なし。

---

### WP-3B: `stage3_architecture_and_purity_test.dart` 13 パッケージ・6 Ring 1 拡張

- **WP-ID / 目的 / 対応REQ**: `WP-3B`（担当役: `fm-dev-develop`） / `stage3_architecture_and_purity_test.dart` を 13 パッケージ・6 Ring 1 サービス構成へ拡張し、`E3-1`〜`E3-7`（6 Ring 1 全 30 順序対の相互 import 0 件、`packages/agent_mcp_hub/lib` `stdout` 0 件、Workbench `agent_mcp_hub` 非依存、SSRF バックドアなし、`McpHubSystemService` Manifest ＆ JSON ラウンドトリップ契約、旧 `sys_mcp_call` 参照更新、クリーン `PATH` `mcp_hub` ケース）を実装する / `REQ-06`, `REQ-08`（設計 ID: `[D-2805]`, `[D-2815]`）
- **必要な入力・参照版**: Gate G3 通過ツリー、[42_spec_wire_drivers_and_core_cleanup.md](./42_spec_wire_drivers_and_core_cleanup.md) `[D-2805]`、[42_spec_rpc_cli_profiles_and_purity.md](./42_spec_rpc_cli_profiles_and_purity.md) `[D-2815]` §1
- **変更する範囲と維持する振る舞い**:
  - **編集（1 ファイルのみ）**: `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`
  - **編集禁止**: **`packages/agent_kernel/**`**、全 `pubspec.*`、`mise.toml`、`packages/agent_workbench/**`、他すべてのファイル、`dart pub get`
  - **維持する振る舞い**: 既存の `E3-1`〜`E3-7` 全アサーションを一切緩和せず、13 パッケージ・6 Ring 1（全 30 順序対）へ厳密拡張する。
- **作る成果**:
  1. 13 パッケージ・6 Ring 1 対応の `stage3_architecture_and_purity_test.dart`。
- **開始条件・依存**: Gate G3 通過（`WP-3C` と共有作業ツリー排他並列可・直列も可）。
- **完了条件・確認方法**:
  - `dart analyze packages/agent_acp/test/stage3_architecture_and_purity_test.dart` がエラー・警告 0 件。
  - `stage3_architecture_and_purity_test.dart` の静的検査グループ（`E3-1`, `E3-3`, `E3-4`, `E3-5`, `E3-6`, `E3-7`）が全件合格（`.exe` 依存グループは `WP-4A` のビルド後に全件実行）。
  - `git diff 092e7fd -- packages/agent_kernel/` が空。
- **統合先・後続への引き渡し**: **Gate G4**（`WP-3C` と合流）。
- **未実施・未解決**: なし。

---

### WP-3C: Pure-Wire `packages/agent_workbench` `KanbanCliRunner` 6 サービス対応＆Workbench 全テスト

- **WP-ID / 目的 / 対応REQ**: `WP-3C`（担当役: `fm-dev-develop`） / Pure-Wire `packages/agent_workbench` の `KanbanCliRunner._allowedServiceIds` に `'mcp_hub'` を追加して 6 サービス対応とし、`--profile` ヘルプおよびフラグ転送テストを更新のうえ、`packages/agent_workbench/test` 全件（実デーモン E2E 含む）の合格を確認する / `REQ-07`（設計 ID: `[D-2814]`）
- **必要な入力・参照版**: Gate G3 通過ツリー、[42_spec_rpc_cli_profiles_and_purity.md](./42_spec_rpc_cli_profiles_and_purity.md) `[D-2814]`
- **変更する範囲と維持する振る舞い**:
  - **編集（2 ファイルのみ）**:
    - `packages/agent_workbench/lib/src/kanban_cli_runner.dart`（`_allowedServiceIds` へ `'mcp_hub'` 追加、`--profile` / `--enable-service` / `--disable-service` ヘルプ文言更新）
    - `packages/agent_workbench/test/kanban_cli_runner_profile_test.dart`（`'mcp_hub'` フラグ転送・プロファイルテスト追加）
  - **編集禁止**: **`packages/agent_kernel/**`**、`packages/agent_workbench/pubspec.yaml`、`packages/agent_workbench/web/**`、ルート `pubspec.*`、`mise.toml`、他 12 パッケージ全般、`dart pub get`
  - **維持する振る舞い**: `agent_workbench` の Pure-Wire 境界（`agent_wire` のみ依存、`agent_mcp_hub` 等へ非依存）、既存 Web UI・カンバン・チャット・実デーモン E2E の全機能。
- **作る成果**:
  1. 6 サービス許可 ID 対応済み `KanbanCliRunner` と更新済みプロファイルテスト。
  2. `packages/agent_workbench/test` 全件（実デーモン E2E 含む）の合格確認。
- **開始条件・依存**: Gate G3 通過（`WP-3B` と共有作業ツリー排他並列可・直列も可）。
- **完了条件・確認方法**:
  - `dart analyze packages/agent_workbench` がエラー・警告 0 件。
  - `dart test packages/agent_workbench/test`（実デーモン E2E 含む全件）が合格。
  - `git diff 092e7fd -- packages/agent_kernel/` が空。
- **統合先・後続への引き渡し**: **Gate G4**（Lv.2 `implement` leader が `WP-3B` ∥ `WP-3C` の変更ファイル交差 `∅`・全 13 pkg ルート `dart analyze` = 0・静的 `E3-*` 合格・`agent_workbench/test` 全件合格・Ring 0 差分 0 を確認後、`WP-4A` を起動）。
- **未実施・未解決**: なし。

---

### WP-4A: 3 AOT `.exe` 再ビルド・全 13 パッケージ `mise run check`・クリーン `PATH` 実観測・Ring 0 最終確認

- **WP-ID / 目的 / 対応REQ**: `WP-4A`（担当役: `fm-dev-tester`） / Windows 単体 AOT 3 バイナリを再ビルドし、`stage3_architecture_and_purity_test.dart` 全件・`mise run check`（全 13 パッケージ）・SDK 除外クリーン `PATH` での 3 `.exe` 実起動往復・Ring 0 差分 0 行および旧 `sys_mcp_*` 残存 0 件を最終検証する / `REQ-06`, `REQ-07`, `REQ-08`（設計 ID: `[D-2805]`, `[D-2814]`, `[D-2815]`）
- **必要な入力・参照版**: Gate G4 通過ツリー、[42_spec_wire_drivers_and_core_cleanup.md](./42_spec_wire_drivers_and_core_cleanup.md) `[D-2805]` §4、[42_spec_rpc_cli_profiles_and_purity.md](./42_spec_rpc_cli_profiles_and_purity.md) `[D-2815]` §2
- **変更する範囲と維持する振る舞い**:
  - **更新許可**: ビルド生成物 `build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe` のみ（`mise run build` 出力）。
  - **編集禁止**: **`packages/**`・`docs/**`・`pubspec.*`・`mise.toml` を含む全ソース・テスト・文書**（不具合発見時は自力で修正せず、再現コマンドと観測結果を Lv.2 `implement` leader へ返却する）。
- **作る成果**:
  1. 再ビルド済み 3 AOT `.exe`（ファイルサイズ・SHA-256 記録）。
  2. 以下 5 段階の実行証跡（`E1` / `E2`）：
     - ① `mise run build` 成功。
     - ② `dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart` 全件合格（`.exe` 検査含む）。
     - ③ `mise run check`（`web:check`、全 13 pkg `dart analyze` = 0、全 13 pkg `dart test` 全件合格）。
     - ④ `dart` / `mise` 除外クリーン `PATH` 実観測：3 `.exe` `--help`（`mcp_hub` 表記）、`agent_os_daemon.exe` `stdout` 100% NDJSON ＆ `initialize` `mcpCapabilities: {"http": true, "sse": false}` ＆ `--profile core` / `--disable-service mcp_hub` 時 `_fm_agent_os/mcp_hub/status` `-32601`、`acp_cli_client.exe context inspect --json`（ゼロ HTTP、`full` 6 / `coding` 4 / `core` 0 の `mcp_hub` 有無と `estimatedToolSchemaTokens: 0`）、`acp_kanban_app.exe --port 0 --disable-service mcp_hub` の `KANBAN_READY` 往復。
     - ⑤ `git diff 092e7fd -- packages/agent_kernel/` 空（0 行）および `git grep -n "sys_mcp_list_tools\|sys_mcp_call" -- packages/*/lib packages/*/bin` 0 件確認。
- **開始条件・依存**: Gate G4 通過（直列単独）。
- **完了条件・確認方法**: 上記 5 段階すべてがエラー・失敗 0 件で完了し、各コマンド出力と 3 `.exe` SHA-256 を証跡報告として返却すること。
- **統合先・後続への引き渡し**: `WP-4B` へ引き渡し。
- **未実施・未解決**: なし。

---

### WP-4B: As-Built 現行文書 5 本同期

- **WP-ID / 目的 / 対応REQ**: `WP-4B`（担当役: `fm-dev-release`） / 実装・ビルド・実観測完了後の確定事実（As-Built）に合わせて、現行 5 文書（`docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md`）を矛盾なく同期する / `REQ-09`（設計 ID: `[D-2815]`）
- **必要な入力・参照版**: `WP-4A` 完了ツリーおよび実測証跡、[30_requirement.md](./30_requirement.md) `REQ-09`、[42_spec_rpc_cli_profiles_and_purity.md](./42_spec_rpc_cli_profiles_and_purity.md) `[D-2815]` §3
- **変更する範囲と維持する振る舞い**:
  - **編集（5 ファイルのみ）**: `docs/service_architect.md`, `docs/architect.md`, `docs/ref_kernel.md`, `docs/ref_cli.md`, `docs/ref_app.md`
  - **編集禁止**: **`packages/**`、`build/*.exe`、`pubspec.*`、`mise.toml`、`docs/plan_20261226_ring1_mcp_hub/90_status.md`**
  - **維持する振る舞い**: 確定実装のみを As-Built として記載し、未実装の次世代候補（`Hook V2`, `tool_assist`, `verification`, MCP Resources/Prompts/Sampling, Web UI 管理パネル等）と明確に区別する。`WP-4A` のバイナリ・テスト証跡の有効性を一切毀損しない。
- **作る成果**:
  1. 実装コード・CLI `--help`・テスト結果と突合済みの As-Built 現行 5 文書。
- **開始条件・依存**: `WP-4A` 完了（直列単独）。
- **完了条件・確認方法**:
  - 5 文書すべてに 13 パッケージ・6 Ring 1 サービス・コア 43 syscall（ACP 42）・フル 64 RPC・Ring 0 差分 0 行・`packages/agent_mcp_hub`（`stdio`＋`Streamable HTTP`・Lazy/Clock DI 回収・`discoverable` 4 コマンド・宣言的設定＆VFS 保護・ペルソナ ACL・出力検疫・管理 RPC 4 ルート・`serviceStatus.mcp_hub`・`mcp_hub.*` EventBus）・CLI `/mcp`・確定 3 段階プロファイル（`core` 0 / `coding` 4 / `full` 6）・Workbench `_allowedServiceIds` 6 種化が矛盾なく反映されていること（`E3`）。
  - `git status --porcelain packages/ build/` が空（`WP-4A` 完了時からコード・バイナリ変更なし）であること。
- **統合先・後続への引き渡し**: Lv.2 `implement` leader が `env_manifest.md` / `90_status.md` を更新し、独立 `fm-dev-acceptance` 工程へ引き渡す。
- **未実施・未解決**: なし。

---

## 6. 統合確認・失敗時ロールバック／差し戻し指針

1. **各 Gate（G1〜G4）の通過条件**:
   - Lv.2 `implement` leader は各 Gate において、該当 WP の返却報告だけでなく、対象パッケージの `dart analyze` / `dart test` 結果と `git diff 092e7fd -- packages/agent_kernel/` 空確認を照合してから次 Wave を起動する。
2. **Wave 3 後半（`WP-3B` ∥ `WP-3C`）の合流規律**:
   - 両 WP はファイル集合が完全排他（$\emptyset$）であり、どちらも `dart pub get`・`mise run web:embed`・`mise run build` を実行しない。合流時の Gate G4 でルート `dart analyze` と両テストの共存を再確認する。
3. **不整合・不具合発見時の差し戻し**:
   - `WP-4A`（`fm-dev-tester`）はソースを編集せず失敗詳細を Lv.2 `implement` leader へ戻す。leader は該当責務 WP（例: `WP-1A` / `WP-2A` / `WP-2B` / `WP-3A` / `WP-3B` / `WP-3C`）へ局所修正を委譲し、影響する下流 Gate から順に再確認する。仕様変更を伴う場合は `replan_required` として `plan` へ戻す。

---

## 7. 独立受け入れ判定（`fm-dev-acceptance`）への引渡境界

- `WP-1A`〜`WP-4B` の完了報告は「実装・検証・文書同期の完了（`Implementer state: implemented`）」であり、`REQ-01`〜`REQ-09` の `Acceptance: pass` を確定するものではない。
- 全 WP 完了後、作成者・leader から独立した `fm-dev-acceptance` が [30_requirement.md](./30_requirement.md) の受入条件・確認方法、`env_manifest.md`、および `WP-1A`〜`WP-4B` の証跡（`E1` / `E2` / `E3`）を read-only で独立照合し、全 9 REQ の合否を最終判定する。
