# 41. ワークパッケージ分解・排他所有権・段階移行手順（41_work_packages.md）

- **対象プラン**: `docs/plan_20261220_ring1_shared_board/`（区分: `Full`, `worklog: disabled`）
- **基準ソース版**: Git `HEAD` `a8cc6e4`（Step 1 完了時点）
- **関連正本**:
  - 要望・背景・事実確認: [10_claim.md](./10_claim.md)
  - 利用場面・代表操作・範囲: [20_app_requirement.md](./20_app_requirement.md)
  - 要求・受入条件正本: [30_requirement.md](./30_requirement.md)（`REQ-01`〜`REQ-09`）
  - 全体統合設計（優先順位・副作用境界・不変条件の一元正本）: [40_specification.md](./40_specification.md)（`[D-2301]`〜`[D-2314]`）
  - 詳細設計 1（`agent_shared_board` 分離と狭小ファサード）: [42_spec_shared_board_and_host_facades.md](./42_spec_shared_board_and_host_facades.md)（`[D-2301]`〜`[D-2307]`）
  - 詳細設計 2（CLI プロファイル・トークン診断・`E3-6`・ビルド・文書）: [42_spec_cli_inspect_purity_and_docs.md](./42_spec_cli_inspect_purity_and_docs.md)（`[D-2308]`〜`[D-2314]`）
  - 進捗管理正本: [90_status.md](./90_status.md)

---

## 1. 分解方針・共通不変制約・コンパイル安全段階移行原則

### 1.1 全 WP 共通の不変制約（Ring 0 編集禁止）

> [!CAUTION]
> **Ring 0（`packages/agent_kernel/`）への編集は全 WP で厳禁とする。**
> すべての WP 完了時および統合ゲートにおいて、`git diff a8cc6e4 -- packages/agent_kernel/` が **空（差分 0 行）** であることを確認すること（`[REQ-01]`, `[D-2302]`）。

### 1.2 先行技術調査 WP の要否判定（不要）

Step 1 で確立済みの Pub Workspaces（Dart SDK `3.14.1`）・`ServiceManifest` / `ServiceRegistry`・`agent_kanban` 構成、および [40_specification.md](./40_specification.md) / `42_spec_*.md` の実コード照合結果により技術的前提（`SystemServiceHost` 実コード 27 メンバー、`extraGroupChatActionHints` 既存配線完了、`agent_drivers` 既存エクスポート流用可能）は確定済みである。したがって先行調査 WP は設けず、`implement` 工程開始と同時に Wave 1（`WP-1`）へ着手できる。

### 1.3 全 WP 境界で `dart analyze` エラー・警告 0 件を維持する 4-Wave（7 WP）設計

コア層（`agent_domain` / `agent_drivers` / `agent_runtime` / `agent_acp`）から `SharedBoard` を新設パッケージ `packages/agent_shared_board` へ切り出す際、シンボル重複・依存循環・`pubspec.lock` 競合を起こさずに段階移行するため、以下の境界で分割する：

| Wave / WP 完了時点 | 対象パッケージ数 | `dart analyze` | コア固定 syscall / `kAcpSyscallCatalog` | 主な状態遷移 |
| :--- | :---: | :---: | :---: | :--- |
| **Wave 1 (`WP-1`) 完了時** | 8 | エラー・警告 **0 件** | `48` / `47`（変更前） | 4 狭小ファサード＋`ServiceHostContext`＋`buildMountedServicesReport()` 推定トークン拡張を後方互換で追加 |
| **Wave 2 (`WP-2`) 完了時** | **9** | エラー・警告 **0 件** | `48` / `47`（変更前） | `packages/agent_shared_board` 新設・`dart pub get`・単体テスト通過（`agent_acp` 未接続のため重複衝突ゼロ） |
| **Wave 3 前半 (`WP-3A`) 完了時** | **9** | エラー・警告 **0 件** | **`45` / `44`（確定）** | コア 4 パッケージ撤去・`agent_prompts.dart` 直書き撤去・`agent_acp` 切替＆`workspace_switch` 再束縛完了 |
| **Wave 3 後半 (`WP-3B` ∥ `WP-3C`) 合流時** | **9** | エラー・警告 **0 件** | `45` / `44` | CLI プロファイル／4 構成マトリクス／`context inspect` 表示（`WP-3B`）と `E3-1/6/7` 検査拡張（`WP-3C`）を排他並列で完了 |
| **Wave 4 (`WP-4A` → `WP-4B`) 完了時** | **9** | エラー・警告 **0 件** | `45` / `44` | 先行 `mise run build`（3 `.exe`）→ `stage3_*` → `mise run check` → クリーン `PATH` 観測 → As-Built 5 文書同期＆プレイブック定着完了 |

> **注記**: 優先順位・副作用境界・最小権限・Fail-Closed 挙動の判断規則は [40_specification.md](./40_specification.md) §4〜§5 および各 `42_spec_*.md` の安定設計 ID（`[D-2301]`〜`[D-2314]`）を唯一の正本とする。各 WP の完了条件は実装担当の引き渡しゲートであり、`REQ-01`〜`REQ-09` の最終受け入れ判定（`Acceptance`）は独立した `fm-dev-acceptance` が [30_requirement.md](./30_requirement.md) に照らして行う。

---

## 2. WP 一覧サマリ表

| WP | 目的・対応REQ・設計ID | 入力・排他編集対象箇所（Ring 0 編集禁止） | 成果・完了条件 | 依存・統合・自己確認コマンド |
| :--- | :--- | :--- | :--- | :--- |
| **WP-1** | `SystemServiceHost` 4 狭小ファサード分割＋`ServiceRegistry.buildMountedServicesReport()` 推定トークン算出拡張<br/>対応: `REQ-04`, `REQ-06`<br/>設計: `[D-2307]`, `[D-2310]`, `[D-2311]` | 基準版 `a8cc6e4`、[42_spec_shared_board §7](./42_spec_shared_board_and_host_facades.md)、[42_spec_cli_inspect §3](./42_spec_cli_inspect_purity_and_docs.md)<br/>対象: `packages/agent_runtime/lib/src/services/{system_service,service_registry}.dart`、`packages/agent_runtime/lib/src/context_inspection_service.dart`、関連テスト | 27 メンバーの 4 ファサード（`Core`/`Workspace`/`Runtime`/`Extensions`）＋`ServiceHostContext` 導入（後方互換維持）、`buildMountedServicesReport()` の 3 トークンフィールド追加と `ContextInspectionService` 配線 | 依存: なし（即時開始可・直列）<br/>確認: `dart analyze`、`dart test packages/agent_runtime/test packages/agent_kanban/test`、`git diff a8cc6e4 -- packages/agent_kernel/` |
| **WP-2** | `packages/agent_shared_board` 新設（9 パッケージ化）・`dart pub get`・`SharedBoardSystemService` 単一 `ServiceManifest` 実装<br/>対応: `REQ-01`〜`REQ-04`<br/>設計: `[D-2301]`, `[D-2303]`〜`[D-2307]` | `WP-1` 完了ツリー、[42_spec_shared_board §1, §3〜§7](./42_spec_shared_board_and_host_facades.md)<br/>対象: `packages/agent_shared_board/**`、`pubspec.yaml`、`pubspec.lock`、`mise.toml` | 9 パッケージ化・`mise.toml` 更新・`dart pub get` 完走、`agent_kanban` 非依存、最小権限（`Core`+`Workspace` のみ）、Manifest 宣言・永続/通知・`kGroupChatHint`・`onBeforeWorkspaceSwitch`、単体テスト 2 ファイル全件合格 | 依存: `WP-1`（直列）<br/>確認: `dart pub get`、`dart analyze`、`dart test packages/agent_shared_board/test`、`git diff a8cc6e4 -- packages/agent_kernel/` |
| **WP-3A** | コア 4 パッケージ撤去・コア固定 syscall 48→45 確定・`agent_acp` 配線切替・`workspace_switch` 再束縛<br/>対応: `REQ-01`〜`REQ-04`<br/>設計: `[D-2302]`〜`[D-2307]` | `WP-2` 完了ツリー、[42_spec_shared_board §2, §5, §6](./42_spec_shared_board_and_host_facades.md)<br/>対象: `packages/agent_{domain,drivers,runtime}/**`（`SharedBoard` 撤去箇所）、`packages/agent_acp/pubspec.yaml`、`packages/agent_acp/lib/src/acp_syscall_catalog.dart`、`packages/agent_acp/lib/src/server/*`、`packages/agent_acp/lib/src/acp_server.dart`、`packages/agent_acp/test/{acp_rpc_router_and_syscall_catalog,acp_renewal_rpc,cli_kanban_and_shared_board}_test.dart`、`pubspec.lock` | `SharedBoard` 固有実装をコア 4 パッケージから完全撤去、`coreEntries == 45` / `kAcpSyscallCatalog == 44`、`agent_prompts.dart` 直書き撤去、`AcpServer` での `SharedBoardSystemService` マウント・VFS 保護・`workspace_switch` 再束縛・非マウント時 `-32601` Fail-Closed 確認 | 依存: `WP-2`（直列）<br/>確認: `dart pub get`、`dart analyze`、`dart test packages/agent_domain/test packages/agent_drivers/test packages/agent_runtime/test packages/agent_kanban/test packages/agent_shared_board/test packages/agent_acp/test/acp_rpc_router_and_syscall_catalog_test.dart packages/agent_acp/test/acp_renewal_rpc_test.dart packages/agent_acp/test/cli_kanban_and_shared_board_test.dart` |
| **WP-3B** | CLI `ServiceProfileResolver`（`--profile`/`--enable-service`/`--disable-service`/`--no-kanban`）・`AcpServerConfig` 優先順位・`ContextInspectFormatter` トークン表示・4 構成マトリクス<br/>対応: `REQ-05`, `REQ-06`<br/>設計: `[D-2308]`, `[D-2309]`, `[D-2311]` | Gate G1（`WP-3A` 完了ツリー）、[42_spec_cli_inspect §1〜§3](./42_spec_cli_inspect_purity_and_docs.md)<br/>対象: `packages/agent_acp/lib/agent_acp.dart`、`packages/agent_acp/lib/src/server/{service_profile_resolver,acp_rpc_params}.dart`、`packages/agent_acp/lib/src/cli/{context_inspect_formatter,context_inspect_subcommand}.dart`、`packages/agent_acp/lib/src/acp_server.dart`、`packages/agent_acp/bin/agent_os_daemon.dart`、`packages/agent_acp/test/{service_profile_resolver,four_config_matrix,context_inspect_tokens}_test.dart` | 後勝ち増減解決・未知値 `exitCode = 64`・`--no-kanban` 互換・`AcpServerConfig.enabledServiceIds` 解決優先順位・`ContextInspectFormatter` トークン表示・4 構成マトリクス自動テスト・オフライン `context inspect` テスト合格 | 依存: Gate G1（`WP-3C` と共有ツリー並列可）<br/>確認: `dart analyze`、`dart test packages/agent_acp/test/service_profile_resolver_test.dart packages/agent_acp/test/four_config_matrix_test.dart packages/agent_acp/test/context_inspect_tokens_test.dart` |
| **WP-3C** | `stage3_architecture_and_purity_test.dart` の `E3-1`（9 pkg）・`E3-6`（全 Ring 1 非依存＋相互 import ゼロ）・`E3-7`（`SharedBoardSystemService` 追加）拡張<br/>対応: `REQ-03`, `REQ-07`<br/>設計: `[D-2312]` | Gate G1（`WP-3A` 完了ツリー）、[42_spec_cli_inspect §4](./42_spec_cli_inspect_purity_and_docs.md)<br/>対象: `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` のみ | `E3-1`（9 pkg）、`E3-6`（コア 5＋`agent_workbench` → 全 Ring 1 非依存、ワイヤリテラル除外境界遵守、Ring 1 相互 import 0 件）、`E3-7`（`KanbanSystemService`＋`SharedBoardSystemService` Manifest 契約＆JSON 往復）実装完了・`agent_workbench` 回帰通過 | 依存: Gate G1（`WP-3B` と共有ツリー並列可）<br/>確認: `dart analyze packages/agent_acp`、`dart test packages/agent_workbench/test`（※ `stage3_*` 全件実行は `WP-4A` で先行ビルド後に実施） |
| **WP-4A** | Windows AOT 3 `.exe` 再ビルド・`stage3_*`・`mise run check`（9 パッケージ）・SDK 除外クリーン `PATH` 最終観測<br/>対応: `REQ-05`〜`REQ-08`<br/>設計: `[D-2309]`, `[D-2311]`〜`[D-2313]` | Gate G2（`WP-3B`・`WP-3C` 合流ツリー）、[42_spec_cli_inspect §5](./42_spec_cli_inspect_purity_and_docs.md)<br/>対象: ビルド出力 `build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe`（ソース編集原則なし） | **`mise run build` → `stage3_*` → `mise run check` → クリーン `PATH` 観測** の 4 段階を順序厳守で完走（3 `.exe` `--help`、NDJSON 純粋性、プロファイル別 `status`、未知 ID `exitCode = 64`、ゼロ HTTP `context inspect`、`KANBAN_READY`、SHA-256 記録） | 依存: Gate G2（直列）<br/>確認: `mise run build` → `dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart` → `mise run check` → クリーン `PATH` 観測 → `git diff a8cc6e4 -- packages/agent_kernel/` |
| **WP-4B** | As-Built 5 文書（`docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md`）同期と新規 Ring 1 サービス切り出し標準手順（プレイブック）定着<br/>対応: `REQ-09`<br/>設計: `[D-2314]` | `WP-4A` 完了ツリー＆実測証跡、[42_spec_cli_inspect §6](./42_spec_cli_inspect_purity_and_docs.md)<br/>対象: `docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md` のみ | 確定実装・実出力に合わせて 5 文書を同期（Step 3〜4 は予定と区別）、`docs/service_architect.md` に 2 実例に基づく新規 Ring 1 サービス切り出しプレイブックを明文化、`packages/**`・`build/*.exe` 変更 0 件 | 依存: `WP-4A`（直列）<br/>確認: 実装・CLI 出力との突合（`E3`）、`git status --porcelain packages/ build/` 空確認 |

---

## 3. Wave 依存関係 DAG と排他ファイル所有権マトリクス

### 3.1 Wave / WP 依存関係 DAG

```mermaid
flowchart TD
  subgraph Wave1["Wave 1: 狭小ファサード分割 & トークン算出基盤 (後方互換・8 pkg)"]
    WP1["WP-1: SystemServiceHost 4 ファサード分割 + buildMountedServicesReport 拡張 (D-2307, D-2310, D-2311)"]
  end

  subgraph Wave2["Wave 2: agent_shared_board 新設 (9 pkg 化 & dart pub get)"]
    WP2["WP-2: packages/agent_shared_board 新設 + pubspec/mise 登録 + Manifest 実装・単体テスト (D-2301, D-2303..D-2307)"]
  end

  subgraph Wave3["Wave 3: コア撤去・ACP 切替 → CLI プロファイル & 境界検査 (並列)"]
    WP3A["WP-3A: コア 4 pkg 撤去 + コア 45/ACP 44 確定 + ACP マウント・rebind (D-2302..D-2307)"]
    G1["Gate G1: Lv.2 implement 確認 (9 pkg analyze=0, Ring 0 差分 0, coreEntries=45)"]
    WP3B["WP-3B: ServiceProfileResolver + AcpServerConfig 優先順位 + FormatText + 4 構成テスト (D-2308, D-2309, D-2311)"]
    WP3C["WP-3C: stage3 E3-1 (9 pkg) / E3-6 (相互 import 0) / E3-7 拡張 (D-2312)"]
    G2["Gate G2: Lv.2 implement 合流確認 (排他差分照合 & テスト通過)"]
  end

  subgraph Wave4["Wave 4: ビルド・全体検証・クリーン PATH 観測・As-Built 文書同期"]
    WP4A["WP-4A: mise run build → stage3 → mise run check → クリーン PATH 観測 (D-2313)"]
    WP4B["WP-4B: As-Built 5 文書同期 + 新規 Ring 1 サービス標準手順プレイブック (D-2314)"]
  end

  WP1 --> WP2
  WP2 --> WP3A
  WP3A --> G1
  G1 --> WP3B
  G1 --> WP3C
  WP3B --> G2
  WP3C --> G2
  G2 --> WP4A
  WP4A --> WP4B
```

### 3.2 共有作業ツリーにおける排他ファイル所有権マトリクス

`workflow-contract.md` に従い、共有作業ツリー上での同一ファイル同時編集および `pubspec.lock` 競合を禁止する。

| 実行フェーズ | 実行形態・対象 WP | 厳密な書き込み許可範囲（禁止範囲含む） | 集合交差・競合不在証明 | 統合ゲート担当役・合流確認 |
| :--- | :--- | :--- | :--- | :--- |
| **Wave 1** | 直列単独: `WP-1` | `packages/agent_runtime/lib/src/services/{system_service,service_registry}.dart`、`packages/agent_runtime/lib/src/context_inspection_service.dart`、`packages/agent_runtime/test/**`（**禁止**: `packages/agent_kernel/**`） | 単独稼働（同時 worker なし） | **Lv.2 `implement` leader**: Ring 0 差分 0 行・`dart analyze` = 0・`agent_runtime`/`agent_kanban` テスト通過を確認して `WP-2` へ |
| **Wave 2** | 直列単独: `WP-2` | `packages/agent_shared_board/**`、`pubspec.yaml`、`pubspec.lock`、`mise.toml`（**禁止**: `packages/agent_kernel/**`、`packages/agent_kanban/**`、`packages/agent_acp/**`） | 単独稼働（`dart pub get` を安全に直列実施） | **Lv.2 `implement` leader**: Ring 0 差分 0 行・9 pkg `dart analyze` = 0・`agent_shared_board/test` 通過を確認して `WP-3A` へ |
| **Wave 3 前半** | 直列単独: `WP-3A` | `packages/agent_domain/**`（撤去・テスト移設）、`packages/agent_drivers/**`（撤去・テスト移設）、`packages/agent_runtime/**`（撤去・`agent_prompts.dart` 修正）、`packages/agent_acp/pubspec.yaml`、`packages/agent_acp/lib/src/acp_syscall_catalog.dart`、`packages/agent_acp/lib/src/server/*`、`packages/agent_acp/lib/src/acp_server.dart`、`packages/agent_acp/test/{acp_rpc_router_and_syscall_catalog,acp_renewal_rpc,cli_kanban_and_shared_board}_test.dart`、`pubspec.lock`（**禁止**: `packages/agent_kernel/**`） | 単独稼働（`dart pub get` を安全に直列実施） | **Lv.2 `implement` leader（Gate G1）**: Ring 0 差分 0 行・9 pkg `dart analyze` = 0・コア 45 / ACP 44 テスト合格を確認して `WP-3B` ∥ `WP-3C` を起動 |
| **Wave 3 後半（並列）** | **共有作業ツリー並列**:<br/>`WP-3B` ∥ `WP-3C` | - **`WP-3B`**: `packages/agent_acp/lib/agent_acp.dart`、`packages/agent_acp/lib/src/server/{service_profile_resolver,acp_rpc_params}.dart`、`packages/agent_acp/lib/src/cli/{context_inspect_formatter,context_inspect_subcommand}.dart`、`packages/agent_acp/lib/src/acp_server.dart`、`packages/agent_acp/bin/agent_os_daemon.dart`、`packages/agent_acp/test/{service_profile_resolver,four_config_matrix,context_inspect_tokens}_test.dart`<br/>- **`WP-3C`**: `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`<br/>（**共通禁止**: `packages/agent_kernel/**`、`pubspec.yaml`、`pubspec.lock`、`build/*`） | **$\text{Files}(\text{WP-3B}) \cap \text{Files}(\text{WP-3C}) = \emptyset$（重複 0 件）**<br/>双方とも `pubspec.yaml` / `pubspec.lock` / `build/*` を一切触らないため解決・ビルド競合ゼロ | **Lv.2 `implement` leader（Gate G2）**: 変更ファイル集合が許可範囲内かつ交差 `∅` を `git status` で照合し、`WP-3B` 新規テスト・`agent_workbench/test`・`dart analyze` 合格を確認して `WP-4A` へ |
| **Wave 4 前半** | 直列単独: `WP-4A` | `build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe`（再生成のみ。**禁止**: `packages/agent_kernel/**` を含むソース変更。不具合時は修正戻し） | 単独稼働（ビルド・全テスト・クリーン `PATH` 観測） | **Lv.2 `implement` leader**: **`mise run build` → `stage3_*` → `mise run check` → クリーン `PATH` 観測** の全件合格・新 `.exe` SHA-256 を確認して `WP-4B` へ |
| **Wave 4 後半** | 直列単独: `WP-4B` | `docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md` のみ（**禁止**: `packages/**`、`build/*.exe`） | 単独稼働（`WP-4A` 証跡を 100% 保持） | **Lv.2 `implement` leader**: `packages/**`・`build/*.exe` 無変更を確認し、`env_manifest.md` と `90_status.md` を更新して独立 `fm-dev-acceptance` へ引き渡す |

---

## 4. 要件（`REQ-01`〜`REQ-09`）および設計 ID（`D-2301`〜`D-2314`）トレーサビリティ表

### 4.1 要求（`REQ-01`〜`REQ-09`）→ 担当 WP マッピング（`90_status.md` `WP` 列反映用）

| REQ ID | 要件要約（正本: `30_requirement.md`） | 対象設計 ID（正本: `40_specification.md`） | 担当 WP | 主な証跡区分 |
| :--- | :--- | :--- | :--- | :---: |
| **`REQ-01`** | `packages/agent_shared_board` 新設（9 パッケージ化）・コア撤去・45 syscall・Ring 0 差分 0 行 | `D-2301, D-2302` | `WP-2, WP-3A` | `E1`, `E3` |
| **`REQ-02`** | `ServiceManifest(serviceId: 'shared_board')`・正規名・`legacyAliases`・ガード | `D-2303` | `WP-2, WP-3A` | `E1`, `E3` |
| **`REQ-03`** | 永続互換・VFS 保護・プロンプト移設・CLI/Web 互換・`workspace_switch` 再束縛 | `D-2304, D-2305, D-2306` | `WP-2, WP-3A, WP-3C` | `E1`, `E3` |
| **`REQ-04`** | `SystemServiceHost` 狭小ファサード分割・最小権限化・Kanban 整合 | `D-2307` | `WP-1, WP-2, WP-3A` | `E1`, `E3` |
| **`REQ-05`** | CLI `--profile` / `--enable-service` / `--disable-service` / `--no-kanban`・4 構成 | `D-2308, D-2309` | `WP-3B, WP-4A` | `E1`, `E2` |
| **`REQ-06`** | `context inspect` サービス別 Segment 0 推定トークン表示 | `D-2310, D-2311` | `WP-1, WP-3B, WP-4A` | `E1`, `E2` |
| **`REQ-07`** | `E3-1`（9 pkg）・`E3-6`（全 Ring 1 非依存＋相互 import 0）・`E3-7` | `D-2312` | `WP-3C, WP-4A` | `E1`, `E3` |
| **`REQ-08`** | 3 `.exe` AOT 再ビルド・`mise run check`・クリーン `PATH` 検証 | `D-2313` | `WP-4A` | `E1`, `E2` |
| **`REQ-09`** | As-Built 5 文書同期・新規 Ring 1 サービス切り出し標準手順定着 | `D-2314` | `WP-4B` | `E3` |

### 4.2 設計 ID（`D-2301`〜`D-2314`）逆引き確認（漏れゼロ）

| 設計 ID | 担当 WP | 設計 ID | 担当 WP |
| :---: | :---: | :---: | :---: |
| `D-2301` | `WP-2` | `D-2308` | `WP-3B` |
| `D-2302` | `WP-3A` | `D-2309` | `WP-3B, WP-4A` |
| `D-2303` | `WP-2, WP-3A` | `D-2310` | `WP-1` |
| `D-2304` | `WP-2, WP-3A` | `D-2311` | `WP-1, WP-3B, WP-4A` |
| `D-2305` | `WP-2, WP-3A` | `D-2312` | `WP-3C, WP-4A` |
| `D-2306` | `WP-2, WP-3A` | `D-2313` | `WP-4A` |
| `D-2307` | `WP-1, WP-2, WP-3A` | `D-2314` | `WP-4B` |

---

## 5. 各ワークパッケージ詳細定義

### WP-1: `SystemServiceHost` 4 狭小ファサード分割と `ServiceRegistry` トークン算出拡張

- **WP-ID / 目的 / 対応REQ・設計ID**: `WP-1` / `SystemServiceHost` の全 27 メンバーを 4 狭小ファサードへ後方互換のまま分割し、`ServiceRegistry.buildMountedServicesReport()` と `ContextInspectionService` にサービス別 Segment 0 推定トークン算出を追加する（担当役: `fm-dev-develop`） / `REQ-04`, `REQ-06` / `[D-2307]`, `[D-2310]`, `[D-2311]`
- **必要な入力・参照版**: 基準版 `a8cc6e4`、[42_spec_shared_board_and_host_facades.md](./42_spec_shared_board_and_host_facades.md) §7、[42_spec_cli_inspect_purity_and_docs.md](./42_spec_cli_inspect_purity_and_docs.md) §3
- **編集対象ファイル範囲（禁止範囲含む）**:
  - 編集可: `packages/agent_runtime/lib/src/services/system_service.dart`, `packages/agent_runtime/lib/src/services/service_registry.dart`, `packages/agent_runtime/lib/src/context_inspection_service.dart`, `packages/agent_runtime/test/**`
  - **編集禁止**: **`packages/agent_kernel/**`（Ring 0 差分 0 行）**、その他全パッケージ
- **具体的な実施手順**:
  1. `system_service.dart` に `ServiceHostCore`（5 メンバー）、`ServiceHostWorkspace`（5 メンバー）、`ServiceHostRuntime`（15 メンバー）、`ServiceHostExtensions`（2 メンバー）、`ServiceHostContext`（`fromHost` 含む）を定義し、`SystemServiceHost` が 4 ファサードを `implements` するよう変更する（`[D-2307]` §7.1〜§7.2）。`SystemEventBus` は含めない。
  2. `service_registry.dart` の `buildMountedServicesReport(...)` にオプショナル引数 `leadToolSchemas`, `tokenEstimator`, `extraGroupChatActionHints` を追加し、既存 `TokenEstimator` の計算式（`ceil(utf8Bytes / 3.0)` + `toolSchemaOverheadTokens = 4`）を用いて `estimatedToolSchemaTokens`, `estimatedServiceIndexTokens`, `estimatedSegment0Tokens` を追加出力する（既存フィールドは維持、`[D-2310]`）。
  3. `context_inspection_service.dart` の `inspect` / `inspectBootstrap` 双方で `buildMountedServicesReport(...)` へ `leadToolSchemas` と `tokenEstimator` を渡す（`[D-2311]`）。
  4. `packages/agent_runtime/test/` に推定トークン算出（`direct` あり / 0 件 / 非公開時 `0`、`discoverable` 索引行）および既存回帰のテストを追加・更新する。
- **成果・完了条件**:
  - 全 8 パッケージ `dart analyze` エラー・警告 0 件。
  - `packages/agent_runtime/test` および `packages/agent_kanban/test`（`KanbanSystemService` の後方互換確認）全件合格。
  - `git diff a8cc6e4 -- packages/agent_kernel/` が空。
- **依存・統合・自己確認コマンド**:
  - 依存: なし（Wave 1 即時開始可）。後続引き渡し: `WP-2`。
  - 自己確認: `dart analyze` / `dart test packages/agent_runtime/test packages/agent_kanban/test` / `git diff a8cc6e4 -- packages/agent_kernel/`

---

### WP-2: `packages/agent_shared_board` 新設（9 パッケージ化）・`dart pub get`・`SharedBoardSystemService` 単一 `ServiceManifest` 実装

- **WP-ID / 目的 / 対応REQ・設計ID**: `WP-2` / `packages/agent_shared_board` を新設して 9 パッケージワークスペースへ組み込み、最小権限・単一 `ServiceManifest` の `SharedBoardSystemService` と移設実装・単体テストを完結させる（担当役: `fm-dev-develop`） / `REQ-01`, `REQ-02`, `REQ-03`, `REQ-04` / `[D-2301]`, `[D-2303]`〜`[D-2307]`
- **必要な入力・参照版**: `WP-1` 完了ツリー、[42_spec_shared_board_and_host_facades.md](./42_spec_shared_board_and_host_facades.md) §1, §3〜§7、現行 `SharedBoard` 実装ファイル（読み取り参照のみ）
- **編集対象ファイル範囲（禁止範囲含む）**:
  - 編集可: `packages/agent_shared_board/**`（新規作成）、ルート `pubspec.yaml`、`pubspec.lock`、`mise.toml`
  - **編集禁止**: **`packages/agent_kernel/**`（Ring 0 差分 0 行）**、`packages/agent_{domain,drivers,runtime,kanban,acp,workbench}/**`（撤去・接続は `WP-3A` で実施するため、`WP-2` ではシンボル重複衝突を回避する）
- **具体的な実施手順**:
  1. `packages/agent_shared_board/pubspec.yaml`（`agent_kanban` 非依存、`yaml` 直接依存なし）とディレクトリ構造（`lib/agent_shared_board.dart`, `src/domain/shared_board_document.dart`, `src/store/shared_board_store.dart`, `src/coordinator/shared_board_coordinator.dart`, `src/syscalls/shared_board_command_specs.dart`, `src/rpc/shared_board_rpc_handlers.dart`, `src/shared_board_system_service.dart`）を作成する（`[D-2301]`）。
  2. `SharedBoardSystemService` に単一 `ServiceManifest(serviceId: 'shared_board', version: '1.0.0')`（3 `direct` `shared_board_*`＋3 `legacyAliases` `sys_shared_board_*`＋5 RPC＋1 通知＋`botHomeReadOnlySubpaths: ['shared_boards']`）、`applyIoCap: false`、既存アクセスガード、`kGroupChatHint`（`extraGroupChatActionHints` 寄与）、`onBeforeWorkspaceSwitch`、`dispose()` 冪等ガードを実装する（`[D-2303]`〜`[D-2306]`）。
  3. 最小権限設計として `SharedBoardSystemService` は `ServiceHostCore` と `ServiceHostWorkspace` のみを保持し、`mountWith({required core, required workspace})` を公開する（`ServiceHostRuntime` / `ServiceHostExtensions` 非参照、`[D-2307]`）。
  4. ルート `pubspec.yaml` に `- packages/agent_shared_board` を追加し、`mise.toml` の `pub:get`/`analyze`/`test` 説明文（`8`→`9`）、`build:daemon`/`build:cli` の `sources`、`test` の `run` に `packages/agent_shared_board` を追加する（`[D-2301]` §1.3）。
  5. **`dart pub get`** を実行し、9 パッケージ依存を解決する。
  6. `test/shared_board_system_service_test.dart`（最小モックホスト、3 経路実行、Quota 単一消費、`invokedViaAlias` 監査、アクセスガード、`LeadingPassStreamGate`、VFS 寄与、persistence-before-notification、`workspace_switch` 再束縛、`dispose()`）および `test/shared_board_store_and_document_test.dart` を実装する。
- **成果・完了条件**:
  - `dart pub get` 成功、全 9 パッケージ `dart analyze` エラー・警告 0 件。
  - `dart test packages/agent_shared_board/test` 全件合格。
  - `git diff a8cc6e4 -- packages/agent_kernel/` が空。
- **依存・統合・自己確認コマンド**:
  - 依存: `WP-1` 完了済み（直列）。後続引き渡し: `WP-3A`。
  - 自己確認: `dart pub get` / `dart analyze` / `dart test packages/agent_shared_board/test` / `git diff a8cc6e4 -- packages/agent_kernel/`

---

### WP-3A: コア 4 パッケージ撤去・コア固定 syscall 48→45 確定・`agent_acp` マウント＆再束縛配線

- **WP-ID / 目的 / 対応REQ・設計ID**: `WP-3A` / `agent_domain` / `agent_drivers` / `agent_runtime` / `agent_acp` から旧 `SharedBoard` 実装を完全撤去し、コア固定 syscall 45 種（`kAcpSyscallCatalog` 44 種）を確定させ、`agent_acp` での `SharedBoardSystemService` マウント・プロンプト移設・`workspace_switch` 再束縛・Fail-Closed を完遂する（担当役: `fm-dev-develop`） / `REQ-01`, `REQ-02`, `REQ-03`, `REQ-04` / `[D-2302]`〜`[D-2307]`
- **必要な入力・参照版**: `WP-2` 完了ツリー、[42_spec_shared_board_and_host_facades.md](./42_spec_shared_board_and_host_facades.md) §2, §5, §6
- **編集対象ファイル範囲（禁止範囲含む）**:
  - 編集可:
    - `packages/agent_domain/{lib/src/shared_board_document.dart,lib/agent_domain.dart,test/renewal_domain_models_test.dart}`
    - `packages/agent_drivers/{lib/src/shared_board/**,lib/fs_jj_drivers.dart,test/renewal_stores_and_browser_test.dart}`
    - `packages/agent_runtime/{lib/src/shared_board/**,lib/agent_runtime.dart,lib/src/syscalls/syscall_catalog.dart,lib/src/bootstrap/session_context_compiler.dart,lib/src/bootstrap/bootstrap_config.dart,lib/src/kernel_bootstrap.dart,lib/src/session/chat_workspace_rebind_service.dart,lib/src/actor_session_manager.dart,lib/src/prompts/agent_prompts.dart,test/**}`
    - `packages/agent_acp/pubspec.yaml`（`agent_shared_board` 依存追加）＋ `pubspec.lock`
    - `packages/agent_acp/lib/src/acp_syscall_catalog.dart`
    - `packages/agent_acp/lib/src/server/{shared_board_rpc_handlers,acp_host_interfaces,acp_runtime_container,acp_workspace_scope_state,acp_notification_broadcaster,acp_bootstrap_wiring,workspace_rpc_handlers}.dart`
    - `packages/agent_acp/lib/src/acp_server.dart`
    - `packages/agent_acp/test/{acp_rpc_router_and_syscall_catalog,acp_renewal_rpc,cli_kanban_and_shared_board}_test.dart`
  - **編集禁止**: **`packages/agent_kernel/**`（Ring 0 差分 0 行）**、`packages/agent_wire/**`（通信定数互換維持）、`packages/agent_workbench/**`（Pure-Wire 無変更）、`packages/agent_acp/lib/src/cli/cli_shared_board_commands.dart`
- **具体的な実施手順**:
  1. [42_spec_shared_board_and_host_facades.md](./42_spec_shared_board_and_host_facades.md) §2.1 の一覧どおり、コア 4 パッケージから `SharedBoard` 固有ファイル・export・フィールド・パラメータを削除する。
  2. `syscall_catalog.dart` を 48→**45 種**、`acp_syscall_catalog.dart` を 47→**44 種**へ更新し、関連テスト期待値を更新する。
  3. `agent_prompts.dart` の `buildGroupMentionTurnPrompt` から `` `sys_shared_board_*` `` 直書き 2 か所を撤去する（`[D-2305]`）。
  4. `packages/agent_acp/pubspec.yaml` に `agent_shared_board: ^0.1.0` を追加して **`dart pub get`** を実行し、`AcpServer` の既定マウントに `SharedBoardSystemService` を追加、`workspace_rpc_handlers.dart` の旧直接参照を削除して `onBeforeWorkspaceSwitch` 経由へ統一する（`[D-2306]`）。
  5. `acp_rpc_router_and_syscall_catalog_test.dart`・`acp_renewal_rpc_test.dart`（`sys_shared_board_*` の `mapToolKind` / `formatToolTitle` 検証を `ToolCallNormalizer` / `SharedBoardSystemService` 経由へ更新）・`cli_kanban_and_shared_board_test.dart` および移設元テスト（`renewal_domain_models_test.dart`, `renewal_stores_and_browser_test.dart`）を更新・実行し、非マウント時の 5 RPC `-32601` と CLI `/board` 互換を確認する。
- **成果・完了条件**:
  - コア 4 パッケージから `shared_board_document.dart` / `shared_board_store.dart` / `lib/src/shared_board/` が不在。
  - `SyscallCatalog.coreEntries.length == 45`、`kAcpSyscallCatalog.length == 44`。
  - 全 9 パッケージ `dart analyze` エラー・警告 0 件、対象全テスト合格、`git diff a8cc6e4 -- packages/agent_kernel/` が空。
- **依存・統合・自己確認コマンド**:
  - 依存: `WP-2` 完了済み（直列）。統合先: **Gate G1**（Lv.2 `implement` leader が確認後、`WP-3B` ∥ `WP-3C` を起動）。
  - 自己確認: `dart pub get` / `dart analyze` / `dart test packages/agent_domain/test packages/agent_drivers/test packages/agent_runtime/test packages/agent_kanban/test packages/agent_shared_board/test packages/agent_acp/test/acp_rpc_router_and_syscall_catalog_test.dart packages/agent_acp/test/acp_renewal_rpc_test.dart packages/agent_acp/test/cli_kanban_and_shared_board_test.dart` / `git diff a8cc6e4 -- packages/agent_kernel/`

---

### WP-3B: CLI `ServiceProfileResolver`・`AcpServerConfig` 優先順位・`ContextInspectFormatter` トークン表示・4 構成マトリクス

- **WP-ID / 目的 / 対応REQ・設計ID**: `WP-3B` / 1-exe マルチサービス起動プロファイル（`--profile`, `--enable-service`, `--disable-service`, `--no-kanban` 互換、未知値 `exitCode = 64`）と `context inspect` サービス別トークン表示を実装し、4 構成マトリクス自動テストで検証する（担当役: `fm-dev-develop`） / `REQ-05`, `REQ-06` / `[D-2308]`, `[D-2309]`, `[D-2311]`
- **必要な入力・参照版**: Gate G1（`WP-3A` 完了ツリー）、[42_spec_cli_inspect_purity_and_docs.md](./42_spec_cli_inspect_purity_and_docs.md) §1〜§3
- **編集対象ファイル範囲（禁止範囲含む・`WP-3C` と完全排他）**:
  - 編集可: `packages/agent_acp/lib/agent_acp.dart`（`service_profile_resolver.dart` の export 追加）, `packages/agent_acp/lib/src/server/service_profile_resolver.dart`（新規）, `packages/agent_acp/lib/src/cli/context_inspect_formatter.dart`, `packages/agent_acp/lib/src/cli/context_inspect_subcommand.dart`, `packages/agent_acp/lib/src/server/acp_rpc_params.dart`, `packages/agent_acp/lib/src/acp_server.dart`, `packages/agent_acp/bin/agent_os_daemon.dart`, `packages/agent_acp/test/{service_profile_resolver,four_config_matrix,context_inspect_tokens}_test.dart`（新規）
  - **編集禁止**: **`packages/agent_kernel/**`**、`packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（`WP-3C` 排他）、`pubspec.yaml`、`pubspec.lock`、`build/*`
- **具体的な実施手順**:
  1. `packages/agent_acp/lib/src/server/service_profile_resolver.dart` に `ServiceProfile`（`full`, `coding`, `core`）・`kKnownBuiltinServiceIds`・`ServiceProfileResolver.resolveFromArgs(List<String> rawArgs)`・`addProfileFlags(ArgParser)` を実装し、`packages/agent_acp/lib/agent_acp.dart` から export する（後勝ち増減と未知値 `FormatException` → `exitCode = 64` を保証、`[D-2308]`）。
  2. `AcpServerConfig.enabledServiceIds` を追加し、[40_specification.md](./40_specification.md) §4.1・[42_spec_cli_inspect_purity_and_docs.md](./42_spec_cli_inspect_purity_and_docs.md) §2.1 の優先順位どおりに `AcpServer` マウントを解決する（`[D-2309]`）。
  3. `agent_os_daemon.dart` と `context_inspect_subcommand.dart` に共通フラグ解決を組み込む。
  4. `ContextInspectFormatter.formatText` の `Mounted Services` 各行へ推定トークン内訳（`~N tok [tools=X, index=Y]`）を表示する（`[D-2311]`）。
  5. 4 構成マトリクス（① `core`、② `kanban` のみ、③ `shared_board` のみ、④ `full`）とフラグ優先順位・`--no-kanban` 互換・未知値 `exitCode = 64`・`context inspect` オフライン出力の自動テストを追加する。
- **成果・完了条件**:
  - 9 パッケージ `dart analyze` エラー・警告 0 件。
  - 新規 3 テスト全件合格。
- **依存・統合・自己確認コマンド**:
  - 依存: Gate G1（`WP-3C` と共有ツリー並列可）。統合先: **Gate G2**。
  - 自己確認: `dart analyze packages/agent_acp` / `dart test packages/agent_acp/test/service_profile_resolver_test.dart packages/agent_acp/test/four_config_matrix_test.dart packages/agent_acp/test/context_inspect_tokens_test.dart`

---

### WP-3C: `stage3_architecture_and_purity_test.dart` の `E3-1` / `E3-6` / `E3-7` 拡張と `agent_workbench` 回帰

- **WP-ID / 目的 / 対応REQ・設計ID**: `WP-3C` / `E3-1`（9 pkg）・`E3-6`（コア 5＋`agent_workbench` → 全 Ring 1 非依存＋Ring 1 相互 import ゼロ）・`E3-7`（`SharedBoardSystemService` 追加）を実装し、`agent_workbench` E2E 回帰を確認する（担当役: `fm-dev-develop`） / `REQ-03`, `REQ-07` / `[D-2312]`
- **必要な入力・参照版**: Gate G1（`WP-3A` 完了ツリー）、[42_spec_cli_inspect_purity_and_docs.md](./42_spec_cli_inspect_purity_and_docs.md) §4
- **編集対象ファイル範囲（禁止範囲含む・`WP-3B` と完全排他）**:
  - 編集可: `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` のみ
  - **編集禁止**: **`packages/agent_kernel/**`**、`packages/agent_acp/lib/**`、`packages/agent_acp/bin/**`、`pubspec.yaml`、`pubspec.lock`、`build/*`
- **具体的な実施手順**:
  1. `E3-1` のワークスペースパッケージ検証数を `8` → **`9`**（`agent_shared_board` 追加）へ更新する。
  2. `E3-6` に Check 1（`pubspec.yaml` 非依存）、Check 2（`lib/src/board`・`lib/src/shared_board` 不在）、Check 3（禁止シンボル・`agent_wire` を除くコア 4 への `_fm_agent_os/shared_board_*` 禁止）、Check 4（`agent_kanban` ⇄ `agent_shared_board` の相互依存・相互 `package:` import **0 件**）を実装する（`[D-2312]`）。
  3. `E3-7` の `verifyManifestContract` と JSON ラウンドトリップ検査対象に `SharedBoardSystemService` を追加する。
  4. `dart test packages/agent_workbench/test` で Pure-Wire Web ワークベンチの回帰を確認する（※ `stage3_*` 全件は `build/*.exe` 再生成を伴う `WP-4A` で実行する）。
- **成果・完了条件**:
  - `stage3_architecture_and_purity_test.dart` が `dart analyze` エラー・警告 0 件でコンパイル可能。
  - `packages/agent_workbench/test` 全件合格。
- **依存・統合・自己確認コマンド**:
  - 依存: Gate G1（`WP-3B` と共有ツリー並列可）。統合先: **Gate G2**。
  - 自己確認: `dart analyze packages/agent_acp/test/stage3_architecture_and_purity_test.dart` / `dart test packages/agent_workbench/test`

---

### WP-4A: 3 `.exe` AOT 再ビルド・`stage3_*`・`mise run check`（9 パッケージ）・クリーン `PATH` 観測

- **WP-ID / 目的 / 対応REQ・設計ID**: `WP-4A` / **先行 `mise run build`（3 `.exe`）→ `stage3_*` → `mise run check`（9 パッケージ）→ SDK 除外クリーン `PATH` 観測** の厳密 4 段階を完走し、配布バイナリと全自動検査の証跡（`E1`, `E2`）を取得する（担当役: `fm-dev-develop` または `fm-dev-tester`） / `REQ-05`, `REQ-06`, `REQ-07`, `REQ-08` / `[D-2309]`, `[D-2311]`〜`[D-2313]`
- **必要な入力・参照版**: Gate G2（`WP-3B`・`WP-3C` 合流ツリー）、[42_spec_cli_inspect_purity_and_docs.md](./42_spec_cli_inspect_purity_and_docs.md) §5
- **編集対象ファイル範囲（禁止範囲含む）**:
  - 出力対象: `build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`（再生成のみ）
  - **編集禁止**: **`packages/agent_kernel/**`** を含む全ソースファイル（検査失敗時は原因 WP へ差し戻す）
- **具体的な実施手順（順序厳守）**:
  1. **`mise run build`** を実行し、3 AOT バイナリのエラーなし再生成とバイト数・SHA-256 を記録する。
  2. **`dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart`** を実行し、`E3-1`〜`E3-7` 全件合格を確認する。
  3. **`mise run check`** を実行し、`web:check`・全 9 パッケージ `dart analyze`（エラー・警告 0 件）・全 9 パッケージ `dart test` 全件合格を確認する。
  4. `dart` / `mise` を除外したクリーン `PATH` 環境で以下を実測観測する（`E2`）：
     - 3 `.exe` の `--help`（`exitCode == 0`）。
     - `agent_os_daemon.exe` の `stdout` 100% NDJSON 純粋性、`--profile full` / `--profile core` / `--enable-service` / `--disable-service` / `--no-kanban` 起動時の `_fm_agent_os/status` `mountedServices` 一致、未知値 `exitCode = 64`。
     - `acp_cli_client.exe context inspect` ゼロ HTTP 実行（`full` / `core` / `--disable-service shared_board` での推定トークン表示）。
     - `acp_kanban_app.exe` の `KANBAN_READY` 起動往復。
  5. `git diff a8cc6e4 -- packages/agent_kernel/` が空であることを最終確認する。
- **成果・完了条件**: 上記手順 1〜5 がすべてエラー 0 件で完走し、ログ参照・3 `.exe` のサイズ＆SHA-256 が返却報告に記録されていること。
- **依存・統合・自己確認コマンド**:
  - 依存: Gate G2 通過済み（直列）。後続引き渡し: `WP-4B`。
  - 自己確認: `mise run build` → `dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart` → `mise run check` → クリーン `PATH` 観測 → `git diff a8cc6e4 -- packages/agent_kernel/`

---

### WP-4B: As-Built 5 文書同期と新規 Ring 1 サービス切り出し標準手順（プレイブック）定着

- **WP-ID / 目的 / 対応REQ・設計ID**: `WP-4B` / `WP-4A` で確定した実装・CLI 出力・検証結果に合わせて As-Built 5 文書を同期し、`docs/service_architect.md` に新規 Ring 1 サービス切り出し／追加の標準手順（プレイブック）を定着させる（担当役: `fm-dev-release` または `fm-dev-develop`） / `REQ-09` / `[D-2314]`
- **必要な入力・参照版**: `WP-4A` 完了ツリーおよび実測 CLI / RPC 出力証跡、[42_spec_cli_inspect_purity_and_docs.md](./42_spec_cli_inspect_purity_and_docs.md) §6
- **編集対象ファイル範囲（禁止範囲含む）**:
  - 編集可: `docs/service_architect.md`, `docs/architect.md`, `docs/ref_kernel.md`, `docs/ref_cli.md`, `docs/ref_app.md` の 5 文書のみ
  - **編集禁止**: **`packages/**`（Ring 0 含む）**、`build/*.exe`（`WP-4A` 証跡の有効性を 100% 保持するため 1 バイトも変更しない）
- **具体的な実施手順**:
  1. `docs/service_architect.md`: Step 2 実装済み反映（9 パッケージ、コア 45 syscall、`agent_shared_board`、4 狭小ファサード、`ServiceProfile` / CLI フラグ、`context inspect` 推定トークン、`E3-6` 相互 import ゼロ）および **`agent_kanban` / `agent_shared_board` を実例とした 7 ステップの「新規 Ring 1 サービス切り出し／追加の標準手順（プレイブック）」** を追記する。
  2. `docs/architect.md`: 9 パッケージ DAG、コア 45 syscall、4 狭小ファサード、マルチサービス CLI 構成を反映する。
  3. `docs/ref_kernel.md`: `shared_board_*` 正規ツールと `legacyAliases`、コア 45 syscall（`kAcpSyscallCatalog` 44）、CLI プロファイルフラグ、サービス別推定トークン消費量を反映する。
  4. `docs/ref_cli.md` および `docs/ref_app.md`: `--profile` / `--enable-service` / `--disable-service`、`context inspect` の推定トークン消費量、Web ワークベンチと Ring 1 `shared_board` サービスの関係記述を同期する。
  5. 未実装の Step 3（`SystemEventBus`, `Observer`）・Step 4（`Growth`, `BackgroundJobScheduler`）は予定として明確に区別し、現行コードと記述を突合確認する（`E3`）。
- **成果・完了条件**: 5 文書すべてが確定実装・`WP-4A` 実出力と矛盾なく更新され、`git status --porcelain packages/ build/` が空であること。
- **依存・統合・自己確認コマンド**:
  - 依存: `WP-4A` 完了済み（直列）。
  - 自己確認: 5 文書と実装・実測出力の突合（`E3`）、`git status --porcelain packages/ build/`、`git diff a8cc6e4 -- packages/agent_kernel/`
- **統合先・後続への引き渡し**: Lv.2 `implement` leader が `env_manifest.md` と `90_status.md` を更新し、独立した `fm-dev-acceptance` による全 `REQ-01`〜`REQ-09` 受け入れ判定へ引き渡す。

---

## 6. 現在の着手可能状態と未解決事項

- **今すぐ開始できる作業（計画 `ready` 承認・`implement` 移行後）**: **`WP-1`**（前提未決事項 0 件、先行調査 WP 不要）。
- **開始条件待ちの後続作業**:
  - **`WP-2`**: `WP-1` 完了・照合後に開始（`dart pub get` 含む）。
  - **`WP-3A`**: `WP-2` 完了・照合後に開始（`dart pub get` 含む）。
  - **`WP-3B` ∥ `WP-3C`**: Gate G1（`WP-3A` 完了・照合）後に共有作業ツリー上で排他並列開始可能。
  - **`WP-4A`**: Gate G2（`WP-3B`・`WP-3C` 双方の完了・合流確認）後に開始（`mise run build` 先行厳守）。
  - **`WP-4B`**: `WP-4A` 全検証合格後に開始。
- **未実施・未解決事項**: **0 件**（実行前に追加で決めるべき仕様・技術前提の不足なし）。
