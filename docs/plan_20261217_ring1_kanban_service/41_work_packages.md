# 41. ワークパッケージ分解・排他所有権・段階移行手順（41_work_packages.md）

- **対象プラン**: `docs/plan_20261217_ring1_kanban_service/`（区分: `Full`）
- **基準ソース版**: Git `HEAD` `d9b534c6aa0eb0df483c311c190b2af088e18f8e`
- **関連正本**:
  - 要求・受入条件正本: [30_requirement.md](./30_requirement.md)（`REQ-01`〜`REQ-10`）
  - 全体統合設計: [40_specification.md](./40_specification.md)（`[D-2001]`〜`[D-2020]`）
  - 詳細設計（コア 4 大 OS プリミティブ＆純粋 `JjDriver`）: [42_spec_core_primitives_and_jj.md](./42_spec_core_primitives_and_jj.md)（`[D-2001]`〜`[D-2011]`）
  - 詳細設計（`agent_kanban`・クライアント統合・`E3-6`・テスト再配置・AOT）: [42_spec_kanban_service_and_clients.md](./42_spec_kanban_service_and_clients.md)（`[D-2012]`〜`[D-2020]`）
  - 進捗管理正本: [90_status.md](./90_status.md)

---

## 1. 分解方針・コンパイル安全段階移行原則・技術調査 WP の要否

### 1.1 技術調査 WP の要否判定（不要）
- 本計画における新規外部パッケージ・外部 CLI 追加は **0 件** であり、既存の検証済み cheatsheet 4 件（[40_specification.md](./40_specification.md) §3：`bot_kanban_workbench_boundaries.md`, `jj_mainline_card_merge_and_plan_squash.md`, `jj_workspace_merge_and_stacked.md`, `acp_protocol.md`）および基準版 `d9b534c6` の実コード照合（全 50 旧カンバンファイル・全 175 テストファイル）によって技術前提がすべて確定している。
- したがって、先行技術調査 WP は設けず、実装開始（`implement` 工程移行）と同時に Wave 1 の実装 WP（`WP-1A`, `WP-1B`）を直ちに開始できる。

### 1.2 全 WP 境界で `dart analyze` エラー・警告ゼロを維持する 4-Wave 段階移行戦略
50 個の旧カンバン関連ファイルを 4 パッケージ（`agent_domain`, `agent_drivers`, `agent_runtime`, `agent_acp`）から新規 `packages/agent_kanban` へ移設する際、以下の 2 つのコンパイル破壊要因を構造的に排除する：
1. **上流未切替での先行削除による未解決参照**: `agent_acp` や `agent_runtime` が旧シンボルを参照している段階で下位層から先に削除すると Workspace 全体の `dart analyze` が破綻する。
2. **新旧パッケージ同時公開による `ambiguous_import` と削除後の `undefined_hidden_name`**: `packages/agent_kanban` 創設時点（Wave 2）から旧コアパージ完了（Wave 3 後半）までの過渡期に、`agent_domain` / `agent_drivers` / `agent_runtime` の公開バレルと `agent_kanban` の双方が `BoardCard`・`BoardCoordinator` 等を公開すると、両者を無修飾 import したファイルで `ambiguous_import` が発生する。

これらを全ステップで同時にゼロにするため、以下の **4-Wave（全 10 WP）** 構成を採る：

- **Wave 1（Additive Core Primitives — 既存破壊ゼロ・既存 175 テスト無変更完全維持）**:
  - `WP-1A`（`agent_wire` 汎用 API 追加＋`agent_kernel` `[D-2002]`）と `WP-1B`（`agent_drivers` `[D-2004]`〜`[D-2006]`, `[D-2009]`）を排他ファイル集合で並列実行し、合流後に `WP-1C`（`agent_runtime` `[D-2003]`, `[D-2007]`〜`[D-2010]`）で Ring 1 `SystemService` 契約・新経路用 `SyscallCatalog.coreEntries`（43 件）・汎用フック群を非破壊追加する。既存の `SyscallCatalog.entries`（49 件）および旧カンバン API 既定経路は Wave 3 パージ（`WP-3B`）まで無変更で残置し、未編集の既存 175 テスト全件合格を保証する。
- **Wave 2（Package Materialization & Pure-Wire Client Separation — `WP-2A` ∥ `WP-2B` 完全並列）**:
  - `WP-2A` でルート `pubspec.yaml` と `packages/agent_kanban` 全 55 モジュール＋28 テストを構築する。過渡期のコア旧バレルとの名前衝突は `packages/agent_kanban/lib/src/core_deps.dart` 単一内部バレル（過渡 `hide` 集約）で吸収し、後続パージ時の手戻りを 1 ファイルに局所化する。
  - `WP-2B` で `packages/agent_workbench`（`[D-2016]`：`lib/**` 6 ファイル＋`test/bridge_router_and_server_routes_test.dart`）を Pure-Wire 定数へ切り替える（`WP-1A` 完了後から `WP-2A` とファイル重複ゼロで並列実行可能）。
- **Wave 3（Composition Root Cutover & Top-Down Core Purge — 直列 `WP-3A` → `WP-3B` → `WP-3C`）**:
  - `WP-3A`: 最上位の `packages/agent_acp` を `KanbanSystemService` マウント＆`--no-kanban` へ切り替え、旧 `board_*_rpc_handlers.dart` 5 本を撤去し、既存テストの `as kanban` / `show` 切替および `bootstrapFactory` の `cfg.copyWith(...)` 適合を完了する（`WP-3B` パージ前の `ambiguous_import` とパージ後の `undefined_hidden_name` をともにゼロ化）。
  - `WP-3B`: 上流参照が消滅した `packages/agent_runtime` から旧カンバン 31 ファイル・過渡シム・移設済み 13 テストを一括撤去し、`SyscallCatalog.entries` 本体を 43 コアエントリへ確定一本化するとともに残るコアテスト 10 本を純粋化する。
  - `WP-3C`: `packages/agent_drivers`（旧 6 ファイル）・`packages/agent_domain`（旧 8 ファイル）・`packages/agent_wire`（旧 19+1 定数・`kanbanMaxSteps`・`requireCardId`）を一括パージしてコアテスト（`jj_lock_registry_and_workspace_naming_test.dart` を含む計 10 本）を純粋化し、`core_deps.dart` の過渡 `hide` を除去してコア 5 パッケージそれぞれの単体 `dart test` 独立完走を達成する。
- **Wave 4（Purity Gate `E3-1`〜`E3-6`, Windows AOT 3 `.exe` Rebuild-First Verification & As-Built Docs）**:
  - `WP-4A`: `mise.toml` を 8 パッケージ化し、`stage3_architecture_and_purity_test.dart` に `E3-6` とクリーン `PATH` AOT 検証を追加する。`build/agent_os_daemon.exe` 優先解決による古いバイナリ誤参照（`bot_kanban_workbench_boundaries.md` §1.1）を防ぐため、**必ず `mise run build` で 3 `.exe` を最新再ビルドした後に `stage3_architecture_and_purity_test.dart`・E2E テスト・`mise run check` を実行する**。
  - `WP-4B`: 全実装・AOT 検証確定後に現行仕様書 4 文書（`docs/{architect,ref_kernel,ref_cli,ref_app}.md`）を As-Built 同期する。

> **注記**: 各 WP の完了条件は実装担当（`fm-dev-develop` / `fm-dev-release`）の自己確認および次 WP への引き渡しゲートであり、`REQ-01`〜`REQ-10` の最終合否判定（`Acceptance`）は独立した `fm-dev-acceptance` が [30_requirement.md](./30_requirement.md) に照らして行う。

---

## 2. WP 一覧サマリ表

| WP | 目的・対応REQ・設計ID | 入力・排他編集対象箇所 | 成果・完了条件 | 依存・統合・確認コマンド |
| :--- | :--- | :--- | :--- | :--- |
| **WP-1A** | `agent_wire` 汎用 API 先行追加と Ring 0 `resourceScope` / `'svc:*'` 非アンビエント Capability 実装<br/>対応: `REQ-01`, `REQ-02`, `REQ-08`<br/>設計: `[D-2001]`, `[D-2002]`, `[D-2018]` | 基準版 `d9b534c6`、[42_core §1.2, §2](./42_spec_core_primitives_and_jj.md)<br/>対象: `packages/agent_wire/lib/src/{shared_daemon_launcher,wire_json_params_reader}.dart`、`packages/agent_kernel/lib/src/{syscall_contracts,capability,skill_registry,syscall_policy_pipeline}.dart`、`packages/agent_kernel/test/resource_scope_capability_isolation_test.dart` | `extraDaemonArgs`・`requirePrimaryOrFallbackString` 追加（旧 API 互換併存）、`'svc:*'` 非アンビエント照合＆Stage 2 / Hook 再検証、`resource_scope_capability_isolation_test.dart` 新設・全件合格 | 依存: なし（即時開始可・`WP-1B` と並列可）<br/>確認: `dart analyze`、`dart test packages/agent_wire/test packages/agent_kernel/test` |
| **WP-1B** | 純粋 `JjDriver` 汎用名前付きワークスペース・カスケード・`JjTransactionSession` / `runAtomicOps` 先行実装<br/>対応: `REQ-01`, `REQ-05`, `REQ-08`<br/>設計: `[D-2004]`, `[D-2005]`, `[D-2006]`, `[D-2009]`, `[D-2018]` | 基準版 `d9b534c6`、[42_core §4, §5.3](./42_spec_core_primitives_and_jj.md)<br/>対象: `packages/agent_drivers/lib/**`、`packages/agent_drivers/test/jj_transaction_session_op_restore_test.dart` | 汎用ワークスペース・カスケード・履歴 `diff`・Zone 再入検知付き `runAtomicOps`（`op restore` ロールバック）・共通 I/O 公開・`SharedBoardStore` の `src/shared_board/` 移動（旧 API 互換併存）、新規テスト合格 | 依存: なし（即時開始可・`WP-1A` と並列可）<br/>確認: `dart analyze`、`dart test packages/agent_drivers/test` |
| **WP-1C** | `agent_runtime` の Ring 1 `SystemService` 契約・動的 `SyscallCatalog`・`SessionLifecyclePolicy`・汎用フック先行導入<br/>対応: `REQ-01`, `REQ-02`, `REQ-03`, `REQ-04`<br/>設計: `[D-2002]`, `[D-2003]`, `[D-2007]`〜`[D-2011]` | `WP-1A`・`WP-1B` 完了ツリー、[42_core §3, §5, §6.1](./42_spec_core_primitives_and_jj.md)<br/>対象: `packages/agent_runtime/lib/**` | `system_service.dart` 新設、新経路用 `SyscallCatalog.coreEntries`（43 件・`'svc:shared_board'`）＆動的合成、`runtimeSyscallBuilders`＆`deriveChildSession`＆`reloadContext` 昇格、コア `'/workspace/board'` Read-Only 維持＋ACL 寄与引数、`SessionLifecyclePolicy`、`PersonaUsageGuard`、遅延学習 API、コア 4 ファイル移動（既存 `entries` 49 件＆旧経路は無変更維持） | 依存: `WP-1A`, `WP-1B`（Wave 1 合流ゲート）<br/>確認: `dart analyze`、`dart test packages/agent_runtime/test packages/agent_acp/test` |
| **WP-2A** | 新規 Ring 1 パッケージ `packages/agent_kanban` 創設・全 55 モジュール実装・全 28 テスト構築<br/>対応: `REQ-01`〜`REQ-06`, `REQ-08`<br/>設計: `[D-2001]`, `[D-2012]`〜`[D-2014]`, `[D-2018]` | `WP-1C` 完了ツリー、[42_kanban §1〜§3, §7](./42_spec_kanban_service_and_clients.md)<br/>対象: ルート `pubspec.yaml`（＋`pubspec.lock`）、`packages/agent_kanban/**` | `agent_kanban` 全ドメイン・`card.md`/`.json` ストア・純粋 `JjDriver` 再配線本流統合＆Plan Squash・`KanbanSystemService`（6 syscall / 19 RPC / `'svc:kanban'` / 単体 `KernelBootstrapConfig` 寄与適用ヘルパ）実装、`agent_kanban/test/` 全 28 本合格 | 依存: `WP-1C`（`WP-2B` と完全並列可）<br/>確認: `dart pub get`、`dart analyze`、`dart test packages/agent_kanban/test` |
| **WP-2B** | `packages/agent_workbench` Pure-Wire ワイヤ定数分離と既存 UI / E2E 互換維持<br/>対応: `REQ-01`, `REQ-07`<br/>設計: `[D-2001]`, `[D-2011]`, `[D-2016]`, `[D-2018]` | `WP-1A` 完了ツリー、[42_kanban §5, §7.3](./42_spec_kanban_service_and_clients.md)<br/>対象: `packages/agent_workbench/lib/**`、`packages/agent_workbench/test/**`（`bridge_router_and_server_routes_test.dart`） | `kanban_wire_constants.dart` 新設、`lib/**` 6 ファイル 29 箇所＋`test/bridge_router_and_server_routes_test.dart` 2 箇所を `WorkbenchKanbanMethods` / `WorkbenchKanbanNotifications` / `WorkbenchCardIdReader` / `extraDaemonArgs` へ切替、`agent_workbench` 全 13 テスト合格 | 依存: `WP-1A`（Wave 2 にて `WP-2A` と完全並列可）<br/>確認: `dart analyze packages/agent_workbench`、`dart test packages/agent_workbench/test` |
| **WP-3A** | `packages/agent_acp` の `KanbanSystemService` 切替・`--no-kanban` 配線・非マウント＆ワイヤ同期テスト追加<br/>対応: `REQ-03`, `REQ-06`, `REQ-07`, `REQ-08`<br/>設計: `[D-2010]`, `[D-2011]`, `[D-2015]`, `[D-2016]`, `[D-2018]` | `WP-2A`・`WP-2B` 完了ツリー、[42_core §6.2〜§6.6](./42_spec_core_primitives_and_jj.md)、[42_kanban §4, §5.2, §7.3, §7.4](./42_spec_kanban_service_and_clients.md)<br/>対象: `packages/agent_acp/**`（`stage3_architecture_and_purity_test.dart` 除く）、`pubspec.lock` | `AcpServer` `SystemServiceHost`＆逆順 `dispose`、旧 `board_*_rpc_handlers.dart` 5 本削除、`vcs_rpc_handlers.dart` 純化、`--no-kanban` 実装、既存 15 テスト適合（`cfg.copyWith(...)` 統一含む）＋新規 2 テスト（`no_kanban_mount_and_mock_service_test.dart`, `kanban_wire_contract_sync_test.dart`）合格 | 依存: `WP-2A`, `WP-2B`（Wave 2 合流後）<br/>確認: `dart pub get`、`dart analyze`、`dart test packages/agent_acp/test`（`stage3_*` 除く全件） |
| **WP-3B** | `packages/agent_runtime` からの旧カンバン 31 ファイル完全パージ・`SyscallCatalog.entries` 43 件確定・ランタイムテスト純粋化<br/>対応: `REQ-01`, `REQ-02`, `REQ-04`, `REQ-08`<br/>設計: `[D-2003]`, `[D-2007]`〜`[D-2009]`, `[D-2018]` | `WP-3A` 完了ツリー、[42_core §3, §5](./42_spec_core_primitives_and_jj.md)、[42_kanban §7](./42_spec_kanban_service_and_clients.md)<br/>対象: `packages/agent_runtime/**`、`packages/agent_kanban/lib/src/core_deps.dart` | `agent_runtime/lib/` 旧 31 ファイル削除＆`lib/src/board/` 消滅、`SyscallCatalog.entries` の 43 コアエントリ一本化と `chat:group` `/workspace` `vcsTx` 完全除去、移設済み 13 テスト削除＆カテゴリ ② 10 テスト純粋化、`agent_runtime` 単体 31 テスト完走 | 依存: `WP-3A`<br/>確認: `dart analyze`、`dart test packages/agent_runtime/test packages/agent_kanban/test packages/agent_acp/test/no_kanban_mount_and_mock_service_test.dart` |
| **WP-3C** | `agent_drivers`・`agent_domain`・`agent_wire` からの旧カンバン一式完全パージとコア単体テスト純粋化<br/>対応: `REQ-01`, `REQ-05`, `REQ-06`, `REQ-08`<br/>設計: `[D-2001]`, `[D-2004]`, `[D-2005]`, `[D-2009]`, `[D-2018]`, `[D-2020]` | `WP-3B` 完了ツリー、[42_core §1.2, §1.3, §4, §5.3](./42_spec_core_primitives_and_jj.md)、[42_kanban §7, §9.2](./42_spec_kanban_service_and_clients.md)<br/>対象: `packages/agent_drivers/**`、`packages/agent_domain/**`、`packages/agent_wire/**`、`packages/agent_kanban/lib/src/core_deps.dart` | `agent_drivers` 旧 6 ファイル・`agent_domain` 旧 8 ファイル・`agent_wire` 旧 19+1 定数＆`kanbanMaxSteps`＆`requireCardId` 完全削除、移設済み 5 テスト削除＆カテゴリ ② 10 テスト（`jj_lock_registry_and_workspace_naming_test.dart` 含む）純粋化、`core_deps.dart` 過渡 `hide` 全除去、コア 5 パッケージ単体 `dart test` 独立完走＋`ao_dev_kanban_skill_audit_test.dart` 無変更合格 | 依存: `WP-3B`（Wave 3 完了ゲート）<br/>確認: `dart analyze`、コア 5 パッケージ各個別 `dart test`＋`dart test packages/agent_kanban/test` |
| **WP-4A** | `mise.toml` 8 パッケージ更新・純粋性検査 `E3-1`〜`E3-6` 拡張・Windows AOT 3 `.exe` 先行再ビルド＆クリーン `PATH` 最終統合検証<br/>対応: `REQ-01`, `REQ-03`, `REQ-07`, `REQ-08`, `REQ-09`<br/>設計: `[D-2017]`, `[D-2018]`, `[D-2019]` | `WP-3C` 完了ツリー、[42_kanban §6, §8](./42_spec_kanban_service_and_clients.md)<br/>対象: `mise.toml`、`packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（＋出力 `build/*.exe`） | `mise.toml` 8 パッケージ化、`E3-1`〜`E3-6` 実装、`mise run build` による 3 `.exe` 最新生成、クリーン `PATH`（既定＆`--no-kanban`、`KANBAN_READY`、NDJSON 純粋性）検証＋`mise run check` 全 8 パッケージ完走 | 依存: `WP-3C`<br/>確認（順序厳守）: **`mise run build`** → `dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart` → `mise run check` |
| **WP-4B** | 現行アーキテクチャ・リファレンス仕様書 4 文書（`docs/*.md`）の As-Built 同期<br/>対応: `REQ-10`<br/>設計: `[D-2020]` | `WP-4A` 完了ツリー＆確定テスト・ビルド結果、[42_kanban §9.1](./42_spec_kanban_service_and_clients.md)<br/>対象: `docs/{architect,ref_kernel,ref_cli,ref_app}.md` | 8 パッケージ DAG・`'svc:*'` `resourceScope`・Ring 1 `SystemService`・`--no-kanban`・コア 45＋カンバン 6 syscall・コア 32＋カンバン 19 RPC・Pure-Wire 契約の現行 4 文書への正確な反映（検討経緯や却下案混入ゼロ） | 依存: `WP-4A`（確定実装・AOT 検証完了後）<br/>確認: 実装 CLI `--help`・`pubspec.yaml`・コード定数との実体突合（`E3`） |

---

## 3. Wave 依存関係 DAG と排他ファイル所有権マトリクス

### 3.1 Wave / WP 依存関係 DAG

```mermaid
flowchart TD
  subgraph Wave1["Wave 1: コア層 4 大 OS プリミティブ先行追加 (既存破壊ゼロ)"]
    WP1A["WP-1A: agent_wire 汎用 API + agent_kernel resourceScope (D-2001, D-2002)"]
    WP1B["WP-1B: agent_drivers 純粋 JjDriver + runAtomicOps (D-2004..D-2006, D-2009)"]
    G1["Gate G1: Lv.2 implement 合流確認 (dart analyze = 0)"]
    WP1C["WP-1C: agent_runtime SystemService 契約 + 汎用フック (D-2003, D-2007..D-2010)"]
  end

  subgraph Wave2["Wave 2: agent_kanban 創設 ∥ agent_workbench Pure-Wire 分離"]
    WP2A["WP-2A: packages/agent_kanban 全実装 + 28 テスト (D-2012..D-2014, D-2018)"]
    WP2B["WP-2B: packages/agent_workbench Pure-Wire 定数分離 (D-2016)"]
    G2["Gate G2: Lv.2 implement 合流確認 (8-pkg dart analyze = 0)"]
  end

  subgraph Wave3["Wave 3: agent_acp 切替 → コア旧カンバン段階パージ (直列)"]
    WP3A["WP-3A: agent_acp KanbanSystemService 切替 + --no-kanban (D-2010, D-2011, D-2015)"]
    WP3B["WP-3B: agent_runtime 旧 31 ファイル削除 + テスト純粋化 (D-2003, D-2007..D-2009, D-2018)"]
    WP3C["WP-3C: agent_drivers / agent_domain / agent_wire 旧カンバン削除 + コア単体テスト完走 (D-2001, D-2004, D-2018)"]
  end

  subgraph Wave4["Wave 4: E3-6 純粋性・AOT 3 .exe 先行再ビルド検証・As-Built 文書同期"]
    WP4A["WP-4A: mise.toml 8-pkg + mise run build + E3-1..E3-6 + クリーン PATH AOT 検証 (D-2017, D-2019)"]
    WP4B["WP-4B: docs/{architect,ref_kernel,ref_cli,ref_app}.md As-Built 同期 (D-2020)"]
  end

  WP1A --> G1
  WP1B --> G1
  G1 --> WP1C
  WP1C --> WP2A
  WP1A --> WP2B
  WP2A --> G2
  WP2B --> G2
  G2 --> WP3A
  WP3A --> WP3B
  WP3B --> WP3C
  WP3C --> WP4A
  WP4A --> WP4B
```

### 3.2 共有作業ツリーにおける並列実行グループと排他ファイル所有権マトリクス

`workflow-contract.md`（「並列作業を依頼する場合は、leader が共有作業ツリーか分離した作業場所かを宣言し…同一ファイルを複数 worker が同時編集しないでください」）に従い、共有作業ツリー上で同時並列起動できる WP ペアは **編集対象パス集合の交差が空集合（$\emptyset$）** であることを以下に証明する。

| 並列実行フェーズ | 同時実行可能な WP | 各 WP の厳密な書き込み許可範囲（排他所有権） | 重複ファイル数・Pub ロック競合対策 | 統合ゲート担当役と合流確認 |
| :--- | :--- | :--- | :--- | :--- |
| **Wave 1.1** | `WP-1A` ∥ `WP-1B` | - **`WP-1A`**: `packages/agent_wire/lib/src/{shared_daemon_launcher,wire_json_params_reader}.dart`、`packages/agent_kernel/lib/**`、`packages/agent_kernel/test/resource_scope_capability_isolation_test.dart`<br/>- **`WP-1B`**: `packages/agent_drivers/lib/**`、`packages/agent_drivers/test/jj_transaction_session_op_restore_test.dart` | **重複 0 件**（いずれの `pubspec.yaml` も変更しないため `dart pub get` 競合も発生しない） | **Lv.2 `implement` leader**（**Gate G1**）: 両 worker の差分照合後、ルートで `dart analyze` と 3 パッケージ `dart test` を確認してから `WP-1C` を起動 |
| **Wave 2** | `WP-2A` ∥ `WP-2B` | - **`WP-2A`**: ルート `pubspec.yaml`、`pubspec.lock`、`.dart_tool/package_config.json`、`packages/agent_kanban/**`<br/>- **`WP-2B`**: `packages/agent_workbench/lib/src/**`、`packages/agent_workbench/lib/agent_workbench.dart`、`packages/agent_workbench/test/**`（実変更対象: `test/bridge_router_and_server_routes_test.dart`；`packages/agent_workbench/pubspec.yaml` は変更禁止） | **重複 0 件**（`dart pub get` は `WP-2A` 側のみが実行し、`WP-2B` は既存依存のまま編集・検証する。なお `WP-2B` は `WP-1C` と並列実行しても重複 0 件） | **Lv.2 `implement` leader**（**Gate G2**）: `dart pub get` → 全 8 パッケージ `dart analyze`（エラー・警告 0）および `agent_kanban/test`・`agent_workbench/test` 通過を確認してから `WP-3A` を起動 |
| **Wave 1.2 / Wave 3 / Wave 4** | 直列実行（`WP-1C`、`WP-3A` → `WP-3B` → `WP-3C`、`WP-4A` → `WP-4B`） | 各時点で単一 worker のみが稼働し、前段 WP の完了確認後に次段 WP を起動する | 同時稼働 worker なし（同時編集ゼロ） | **Lv.2 `implement` leader**: 各 WP 回収時に指定対象外のファイル変更ゼロと完了コマンド結果を確認してから次 WP または独立 `fm-dev-acceptance` へ進行 |

---

## 4. 要件（`REQ-01`〜`REQ-10`）および設計 ID（`D-2001`〜`D-2020`）完全トレーサビリティ表

### 4.1 要件（`REQ-01`〜`REQ-10`）→ 設計 ID → 担当 WP → 検証ゲート対応表（全 10 件・漏れゼロ）

| REQ ID | 要件要約（正本: `30_requirement.md` §1） | 対応設計 ID（正本: `40_specification.md` §2/§5） | 割り当て WP（`90_status.md` `WP` 列反映案） | 主要確認テスト・完了検証手段 |
| :--- | :--- | :--- | :--- | :--- |
| **`REQ-01`** | 8 パッケージ Pub Workspace 構成とコア 5 パッケージ＋`agent_workbench` のカンバン完全非依存境界 | `D-2001, D-2009, D-2012, D-2016, D-2017` | `WP-1A, WP-1B, WP-1C, WP-2A, WP-2B, WP-3B, WP-3C, WP-4A` | 全 8 パッケージ `dart pub get` & `dart analyze`（0 issues）、`stage3_architecture_and_purity_test.dart`（`E3-1`, `E3-4`, `E3-6`）、`pubspec.yaml` / `lib/**` 照合 |
| **`REQ-02`** | Ring 0 `resourceScope` 付き Capability 照合と `CapRight.vcsTx` / `llmInfer` 間借り解消 | `D-2002, D-2003, D-2014` | `WP-1A, WP-1C, WP-2A, WP-3B` | `resource_scope_capability_isolation_test.dart`、`syscall_catalog_and_access_guard_test.dart`、`kanban_system_service_lifecycle_test.dart`、`chat:group` CSpace 実装照合 |
| **`REQ-03`** | Ring 1 `SystemService` 動的マウント契約と `--no-kanban` 着脱性・Fail-Closed 拒否 | `D-2010, D-2011, D-2014, D-2015` | `WP-1C, WP-2A, WP-3A, WP-4A` | `no_kanban_mount_and_mock_service_test.dart`（Segment 0 非露出・`UNKNOWN_SYSCALL`・`-32601`・`TASK_SERVICE_NOT_MOUNTED`・モック `SystemService`・逆順 `dispose`）、`agent_os_daemon.exe --no-kanban` 実起動観測 |
| **`REQ-04`** | 汎用 Supervisor / Session Lifecycle / VFS ACL / Persona 利用中ガード / Runtime フック一般化 | `D-2003, D-2007, D-2008, D-2009, D-2014` | `WP-1C, WP-2A, WP-3A, WP-3B` | `group_chat_and_rebind_test.dart`、`runtime_execution_splits_test.dart`、`kanban_system_service_lifecycle_test.dart`、コア `agent_runtime/lib/**` 実装照合 |
| **`REQ-05`** | `JjDriver` の純粋 VCS 機構化とカンバン統合／Plan Squash 方針の分離 | `D-2004, D-2005, D-2006, D-2013` | `WP-1B, WP-2A, WP-3C, WP-4A` | `jj_transaction_session_op_restore_test.dart`、`jj_workspace_merge_stacked_test.dart`、`E3-2` 単一 `_mutex` 検査、`agent_drivers/lib/**` 実装照合 |
| **`REQ-06`** | `packages/agent_kanban` へのカンバン＆積層タスク一式移設とワイヤ・永続 `card.md`/`.json`・`ao-dev-kanban` 完全互換 | `D-2012, D-2013, D-2014, D-2020` | `WP-2A, WP-3A, WP-3C` | `packages/agent_kanban/test/**` 全 28 スイート、`packages/agent_acp/test/` カンバン統合 RPC テスト群、`ao_dev_kanban_skill_audit_test.dart` |
| **`REQ-07`** | `acp_cli_client`（`/kanban`・`/stack`・`--no-kanban`）および Pure-Wire `acp_kanban_app` の互換と非マウント時エラー処理 | `D-2011, D-2015, D-2016` | `WP-2B, WP-3A, WP-4A` | `packages/agent_workbench/test/**` 全 13 本、`kanban_wire_contract_sync_test.dart`（19+1 定数 1:1）、CLI `/kanban`・`/stack` 回帰および `--no-kanban` Fail-Closed テスト |
| **`REQ-08`** | 純粋性自動検査 `E3-1`〜`E3-6` の拡張とテスト資産再配置（コア単体 `dart test` 独立完走） | `D-2017, D-2018` | `WP-1A, WP-1B, WP-2A, WP-3A, WP-3B, WP-3C, WP-4A` | `stage3_architecture_and_purity_test.dart`（`E3-1`〜`E3-6`）、コア 5 パッケージ個別 `dart test` 独立実行、`mise run check` 全 8 パッケージテスト完走 |
| **`REQ-09`** | `mise.toml` 8 パッケージ更新と Windows 単体 AOT 3 `.exe` ビルド・クリーン `PATH` 起動・NDJSON `stdout` 純粋性 | `D-2019` | `WP-4A` | `mise run build`（3 `.exe` 生成）、SDK 除外クリーン `PATH` での `--help`・既定/`--no-kanban` 往復・`KANBAN_READY` & `/api/state`・NDJSON 純粋性自動テスト |
| **`REQ-10`** | 現行アーキテクチャ・リファレンス文書（`docs/`）の As-Built 同期 | `D-2020` | `WP-4B` | `docs/{architect,ref_kernel,ref_cli,ref_app}.md` と確定実装（8 パッケージ `pubspec.yaml`・CLI `--help`・定数）の突合確認 |

### 4.2 安定設計 ID（`D-2001`〜`D-2020`）→ 担当 WP 完全逆引き表（全 20 件・漏れゼロ）

| 設計 ID | 設計主題 | 先行追加 / 創設 WP | 切替 / 旧コード撤去 / 確定 WP |
| :--- | :--- | :--- | :--- |
| `D-2001` | 8 パッケージ単方向 DAG と `agent_wire` / `agent_domain` カンバン完全分離 | `WP-1A`（`agent_wire` 汎用 API）、`WP-2A`（ルート & `agent_kanban` `pubspec.yaml`）、`WP-2B`（`agent_workbench` 切替） | `WP-3C`（`agent_wire` / `agent_domain` 旧カンバン撤去）、`WP-4A`（`E3-1`/`E3-6` 検査） |
| `D-2002` | Ring 0 `CapabilityEntry.resourceScope` と `'svc:*'` 非アンビエント隔離 | `WP-1A`（`agent_kernel` 実装＋単体テスト）、`WP-1C`（`SyscallAccessGuard.wrap` `requiredScope` 転記） | `WP-2A`（`'svc:kanban'` 適用）、`WP-3B`（ランタイム統合確認） |
| `D-2003` | 動的 `SyscallCatalog`・スコープ投影・`chat:group` CSpace 正常化・`[PASS]` ゲート | `WP-1C`（新経路用 `coreEntries` 43 件・動的合成・`allowsScopedRight`・`'svc:shared_board'`・`reloadContext` 昇格・`passGateOpeningTools`；既存 `entries` 49 件は併存） | `WP-3B`（`SyscallCatalog.entries` の 43 件確定一本化＆`chat:group` `/workspace` `vcsTx` 旧経路撤去） |
| `D-2004` | `JjDriver` 汎用名前付きワークスペース管理とカンバンストア撤去 | `WP-1B`（`allocateNamedWorkspace` / `reattachNamedWorkspace` / `removeNamedWorkspace`・共通 I/O 公開） | `WP-3C`（`agent_drivers` から `BoardCardStore` 等 6 ファイル＆旧委譲メソッド削除） |
| `D-2005` | `JjDriver` 非破壊ベース解決・競合検査・カスケード同期・履歴 `diff` | `WP-1B`（`JjWorkspaceTarget` / `JjWorkspaceRevisionStatus` / カスケード / `diffTargetWithFallback`） | `WP-3C`（`StackedTaskNode` 依存および旧タスク専用メソッド削除） |
| `D-2006` | `JjTransactionSession` と失敗時 `jj op restore` 非再入ロック原子境界 | `WP-1B`（`JjTransactionSession`・Zone 再入検知 `JJ_DRIVER_LOCK_REENTRY_FORBIDDEN`・`runAtomicOps`＋単体テスト） | `WP-2A`（`agent_kanban` からの呼び出し接続）、`WP-4A`（`E3-2` 継続確認） |
| `D-2007` | 汎用 `SessionLifecyclePolicy`・自律ステップ上限 `200`・遅延事後学習公開 API | `WP-1C`（`SessionLifecyclePolicy`・`runtimeSyscallBuilders` 初期化順序・`deriveChildSession` 継承／隔離・遅延学習公開 API） | `WP-3A`（`AcpWorkspaceScopeState` 切替）、`WP-3B`（旧 31 ファイル＆`'card:'` ハードコード削除） |
| `D-2008` | `VfsAclPolicyBuilder` 保護パス寄与・`PersonaUsageGuard`・動的プロンプト合成 | `WP-1C`（コア `'/workspace/board'` Read-Only 維持＋ACL 追加引数・`customWorkingCopySyncForPcb`・`PersonaUsageGuard`・`AgentPrompts` 動的引数） | `WP-3B`（コア `'/workspace/board/cards/*/artifacts'` 例外除去確定・旧カンバンプロンプト 5 種削除） |
| `D-2009` | コア `SharedBoard` / `Persona` 再編とコア 3 パッケージ `src/board/` 撤去 | `WP-1B`（`agent_drivers` `src/shared_board/` 移動）、`WP-1C`（`agent_runtime` `src/shared_board/`・`src/persona/` 移動） | `WP-3B`（`agent_runtime/lib/src/board` 消滅）、`WP-3C`（`agent_drivers`・`agent_domain` の `lib/src/board` 消滅） |
| `D-2010` | Ring 1 `SystemService` / `SystemServiceHost`・表示記述子・`TaskBoundRpcDelegate` | `WP-1C`（`packages/agent_runtime/lib/src/services/system_service.dart` 契約定義） | `WP-3A`（`AcpServer` ホスト実装・`VcsRpcHandlers` 純化・`-32601`/`TASK_SERVICE_NOT_MOUNTED`） |
| `D-2011` | `AcpServerConfig`・デーモン／CLI `--no-kanban` 起動・逆順 `dispose()` | `WP-1C`（`ContextInspectionRequest.services`）、`WP-2B`（`KanbanCliRunner` `extraDaemonArgs`） | `WP-3A`（`AcpServerConfig`・`--no-kanban` CLI/デーモン配線・逆順 `dispose()`） |
| `D-2012` | `agent_kanban` 構成・公開バレル・移設 49 本（＋廃止 1 本）対応表・永続互換 | `WP-2A`（`packages/agent_kanban` 創設・全 55 モジュール実装・`card.md` 43 項目 / `.json` 互換テスト） | `WP-3B`, `WP-3C`（`core_deps.dart` 過渡 `hide` 除去） |
| `D-2013` | 純粋 `JjDriver` / `runAtomicOps` 上での本流マージ・6 条件アーカイブ・Plan Squash | `WP-2A`（`CardMainlineIntegrationService` 3 Step・6 条件アーカイブ・ロック外承認 `PlanSquashService` 6 Step） | `WP-3A`（ACP 本流統合＆Plan Squash RPC 回帰確認） |
| `D-2014` | `KanbanSystemService` による `SystemService` & `TaskBoundRpcDelegate` 実装 | `WP-2A`（`KanbanSystemService` 実装＋`kanban_system_service_lifecycle_test.dart`） | `WP-3A`（`AcpServer` デフォルトマウント接続） |
| `D-2015` | `acp_cli_client`（`/kanban`・`/stack`・`--no-kanban`）と `agent_acp` 配線 | — | `WP-3A`（Composition Root・CLI `--no-kanban`・Fail-Closed 応答実装＆テスト） |
| `D-2016` | `agent_workbench` Pure-Wire ワイヤ定数分離と 1:1 同期契約テスト | `WP-2B`（`kanban_wire_constants.dart` 新設＆`agent_workbench` `lib/` 6 ファイル＋`test/` 1 ファイル切替） | `WP-3A`（`kanban_wire_contract_sync_test.dart` 19+1 定数 1:1 一致テスト） |
| `D-2017` | アーキテクチャ純粋性検査 `E3-1`〜`E3-5` 更新と新設 `E3-6` 検査仕様 | — | `WP-4A`（`stage3_architecture_and_purity_test.dart` 更新・実行） |
| `D-2018` | 既存 175 テストの境界整合・移設（18 本）・分割／適合更新・新規検証（5 本） | `WP-1A`（新規 1）、`WP-1B`（新規 2）、`WP-2A`（移設 18＋抽出 9＋新規 3）、`WP-2B`（WB 1） | `WP-3A`（ACP 既存 15 適合＋新規 4, 5）、`WP-3B`（RT 削除 13＋純化 10）、`WP-3C`（DRV/DOM/WIRE 削除 5＋純化 10）、`WP-4A`（全 8 パッケージ完走） |
| `D-2019` | `mise.toml` 8 パッケージ対応・Windows AOT `build/*.exe`・クリーン `PATH` 検証 | — | `WP-4A`（`mise.toml` 更新 → `mise run build` → クリーン `PATH` & NDJSON 検証 → `mise run check`） |
| `D-2020` | 現行仕様書 4 文書（`docs/*.md`）As-Built 同期と `ao-dev-kanban` 互換保証 | — | `WP-3C`（`ao_dev_kanban_skill_audit_test.dart` 無変更合格確認）、`WP-4B`（現行 4 文書 As-Built 更新） |

---

## 5. 各ワークパッケージ詳細定義

### WP-1A: `agent_wire` 汎用 API 先行追加と Ring 0 `resourceScope` / `'svc:*'` 非アンビエント Capability 実装

- **WP-ID / 目的 / 対応REQ**: `WP-1A` / Pure-Wire 汎用パラメータ API の先行追加と Ring 0 TCB（`agent_kernel`）における `'svc:*'` 非アンビエント `resourceScope` Capability 照合の実装（担当役: `fm-dev-develop`） / `REQ-01`, `REQ-02`, `REQ-08`
- **必要な入力・参照版**:
  - 基準ソース版 Git `HEAD` `d9b534c6aa0eb0df483c311c190b2af088e18f8e`
  - [42_spec_core_primitives_and_jj.md](./42_spec_core_primitives_and_jj.md) §1.2 (`[D-2001]` の (2)・(3)) および §2 (`[D-2002]`)
  - [42_spec_kanban_service_and_clients.md](./42_spec_kanban_service_and_clients.md) §7.4 (`[D-2018]` 新規テスト 1)
- **変更する範囲と維持する振る舞い**:
  - 編集許可範囲:
    - `packages/agent_wire/lib/src/shared_daemon_launcher.dart`
    - `packages/agent_wire/lib/src/wire_json_params_reader.dart`
    - `packages/agent_kernel/lib/src/syscall_contracts.dart`
    - `packages/agent_kernel/lib/src/capability.dart`
    - `packages/agent_kernel/lib/src/skill_registry.dart`
    - `packages/agent_kernel/lib/src/syscall_policy_pipeline.dart`
    - `packages/agent_kernel/test/resource_scope_capability_isolation_test.dart`（新規作成）
  - 維持条件:
    - 上流（`agent_acp`, `agent_workbench`）が未切替の Wave 1〜2 でコンパイルを壊さないよう、`SharedDaemonLauncher.resolve` の既存 `int? kanbanMaxSteps`、`WireJsonParamsReader.requireCardId`（新設 `requirePrimaryOrFallbackString` へ内部委譲）、および `acp_protocol_constants.dart` の既存定数は **`WP-3C` まで削除せず互換残置**する。
    - `agent_kernel` の `dart:io` 非依存境界（`vfs_namespace.dart` 単一境界のみ：`E3-1`）および `requiredScope == null` の既存非サービススコープ（`'/workspace'`, `'net:public_readonly'`, `'mcp:session'`）の動作を 100% 維持する。
- **作る成果**:
  1. `[D-2001]` §1.2 (2)(3) に従う `SharedDaemonLauncher.resolve` の `List<String> extraDaemonArgs = const <String>[]` 追加と `WireJsonParamsReader.requirePrimaryOrFallbackString` 追加。
  2. `[D-2002]` §2.2〜§2.3 に従う `SyscallDefinition.requiredScope`、`CapabilityTable`（`serviceScopePrefix = 'svc:'`, `isServiceScope`, `nonServiceRights`, `rightsForScope`, `allowsScopedRight`, `hasScopedRightForContext`, `hasRightForContext` 委譲, `deriveForChild` のスコープ別上限分離）、`SkillRegistry.checkAccess`（`cspace.nonServiceRights` 参照）、および `SyscallPolicyPipeline.evaluateStages1To4`（Stage 2 初回検査と `HookModifyArgs` 書き換え後再検証の双方での `hasScopedRightForContext` 強制）。
  3. `packages/agent_kernel/test/resource_scope_capability_isolation_test.dart`（`'svc:*'` から `requiredScope: null` への横昇格拒否、異サービススコープ間拒否、`deriveForChild` 縮小派生隔離、Stage 2 および `HookModifyArgs` 再検証での `EPERM: CAPABILITY_DENIED` と `AuditDecision.deniedByPolicy` 検証）。
- **開始条件・依存**: なし（実装工程開始と同時に着手可能。`WP-1B` と同時並列実行可能）。
- **完了条件・確認方法**:
  - `dart analyze` が Workspace 全体でエラー・警告 0 件であること。
  - `dart test packages/agent_wire/test packages/agent_kernel/test` が新規 `resource_scope_capability_isolation_test.dart` を含め全件合格すること。
- **統合先・後続への引き渡し**: Wave 1 合流ゲート **Gate G1**（Lv.2 `implement` leader）を経て `WP-1C` および `WP-2B` へ引き渡す。
- **未実施・未解決**: なし。

---

### WP-1B: 純粋 `JjDriver` 汎用名前付きワークスペース・カスケード・`JjTransactionSession` / `runAtomicOps` 先行実装

- **WP-ID / 目的 / 対応REQ**: `WP-1B` / `packages/agent_drivers` における純粋 VCS 機構プリミティブ・`op restore` ロールバック付き非再入ロック安全 `JjTransactionSession`・共通 I/O 公開・`SharedBoardStore` 再配置の先行実装（担当役: `fm-dev-develop`） / `REQ-01`, `REQ-05`, `REQ-08`
- **必要な入力・参照版**:
  - 基準ソース版 Git `HEAD` `d9b534c6aa0eb0df483c311c190b2af088e18f8e`
  - [42_spec_core_primitives_and_jj.md](./42_spec_core_primitives_and_jj.md) §4 (`[D-2004]`〜`[D-2006]`) および §5.3 (`[D-2009]` の `agent_drivers` 分)
  - [42_spec_kanban_service_and_clients.md](./42_spec_kanban_service_and_clients.md) §7.4 (`[D-2018]` 新規テスト 2)
- **変更する範囲と維持する振る舞い**:
  - 編集許可範囲:
    - `packages/agent_drivers/lib/**`
    - `packages/agent_drivers/test/jj_transaction_session_op_restore_test.dart`（新規作成）
  - 維持条件:
    - 単一物理 `.jj/repo` あたり単一 `AsyncMutex _mutex` 直列化および Ring 3 子 Isolate への `JjDriver` 非複製境界（`E3-2`）を厳守する。
    - 上流（`agent_runtime` の旧カンバンコード）が未パージの Wave 1〜Wave 3.2 でコンパイルを壊さないよう、`lib/src/board/board_card_{frontmatter_schema,markdown_codec,store}.dart`、`lib/src/jj/{jj_mainline_card_integrator,jj_mainline_merge_ops,jj_plan_squash_ops}.dart`、および `JjDriver` / `JjWorkspaceOps` の旧カンバン・タスクメソッドは **`WP-3C` まで削除せず互換残置**する。
- **作る成果**:
  1. `[D-2004]` §4.1〜§4.2 に従う `package:agent_drivers/agent_drivers.dart` からの共通ユーティリティ（`src/common/{atomic_file_writer,host_path_utils,utf8_text_guard,yaml_frontmatter_parser}.dart`）公開、`JjDriver` の `validWorkspaceNamePattern`, `JjDefaultBaseStrategy`, `allocateNamedWorkspace`, `reattachNamedWorkspace`, `removeNamedWorkspace` 実装、および `runDartPubGetOfflineSafe` の `[jj_workspace]` 接頭辞化。
  2. `[D-2005]` §4.3 に従う `JjWorkspaceTarget`, `JjWorkspaceRevisionStatus`, `inspectWorkspaceRevision`, `syncWorkspaceAndCascade`, `integrateChangesIntoWorkspaceAndCascade`, `diffTargetWithFallback` 実装。
  3. `[D-2006]` §4.4 に従う `JjTransactionSession`、Zone トークンによる非再入ロック即時検知 `_withRepositoryLock`（`StateError('JJ_DRIVER_LOCK_REENTRY_FORBIDDEN: ...')`）、`runSerializedSession`、および失敗・例外時 `jj op restore <preOpId>` 自動ロールバック付き `runAtomicOps` 実装。
  4. `[D-2009]` §5.3 に従う `lib/src/board/shared_board_store.dart` → `lib/src/shared_board/shared_board_store.dart` への移動と `lib/fs_jj_drivers.dart` の export パス更新。
  5. `packages/agent_drivers/test/jj_transaction_session_op_restore_test.dart`（実 `jj` リポジトリでの `runAtomicOps` 途中失敗・例外時 `op restore` 原子復元、`refreshWorkspacesOnRollback`、およびネスト呼び出し時の即時 `JJ_DRIVER_LOCK_REENTRY_FORBIDDEN` 送出検証）。
- **開始条件・依存**: なし（実装工程開始と同時に着手可能。`WP-1A` と編集ファイル重複ゼロで同時並列実行可能）。
- **完了条件・確認方法**:
  - `dart analyze` が Workspace 全体でエラー・警告 0 件であること。
  - `dart test packages/agent_drivers/test` が新規 `jj_transaction_session_op_restore_test.dart` を含む全 53 テストで合格すること。
- **統合先・後続への引き渡し**: Wave 1 合流ゲート **Gate G1**（Lv.2 `implement` leader）を経て `WP-1C` へ引き渡す。
- **未実施・未解決**: なし。

---

### WP-1C: `agent_runtime` の Ring 1 `SystemService` 契約・動的 `SyscallCatalog`・`SessionLifecyclePolicy`・汎用フック先行導入

- **WP-ID / 目的 / 対応REQ**: `WP-1C` / `packages/agent_runtime` に Ring 1 `SystemService` / `SystemServiceHost` / `TaskBoundRpcDelegate` 契約、動的 `SyscallCatalog` 合成、汎用 `SessionLifecyclePolicy`、VFS ACL 寄与、`PersonaUsageGuard`、遅延学習公開 API を非破壊導入する（担当役: `fm-dev-develop`） / `REQ-01`, `REQ-02`, `REQ-03`, `REQ-04`
- **必要な入力・参照版**:
  - `WP-1A` および `WP-1B` 合流済み作業ツリー（Gate G1 通過版）
  - [42_spec_core_primitives_and_jj.md](./42_spec_core_primitives_and_jj.md) §2.3 (3) (`SyscallAccessGuard.wrap`), §3 (`[D-2003]`), §5 (`[D-2007]`〜`[D-2009]`), §6.1 (`[D-2010]`), §6.4 (2) (`ContextInspectionRequest.services`)
- **変更する範囲と維持する振る舞い**:
  - 編集許可範囲: `packages/agent_runtime/lib/**`
  - 維持条件:
    - `WP-1C` は `packages/agent_runtime/lib/**` のみを編集対象とし、未編集の既存テスト群（`syscall_catalog_and_access_guard_test.dart` の 49 件一致アサートを含む既存 175 テスト）を無変更で 100% 合格させる必要がある。
    - したがって **`WP-1C` では既存の `SyscallCatalog.entries`（49 件）および `extensionCatalogEntries` / サービス寄与が未指定のレガシー既定経路（既存の `SharedBoard` 権限・レガシー `chat:group` CSpace・`KernelBootstrapConfig` の旧 `boardCoordinator` / `stackedTaskManager` フィールド・旧カンバン 31 ファイル）をそのまま無変更で維持**し、`SystemService` マウント新経路が参照する **`SyscallCatalog.coreEntries`（コア 43 エントリ、`SharedBoard` 3 ツールは `requiredScope: 'svc:shared_board'` 指定）** と動的合成・スコープ投影経路を非破壊で並設する（`SyscallCatalog.entries` 本体の 43 件への確定一本化とレガシー経路削除は、ランタイムテストを同時更新する `WP-3B` で実施する）。
- **作る成果**:
  1. `[D-2010]` §6.1 に従う `packages/agent_runtime/lib/src/services/system_service.dart`（`ServiceSyscallDisplayDescriptor`, `ServiceSessionCompilationContext`, `ServiceSessionContribution`, `ServiceRpcRegistrar`, `TaskBoundPromptTurnOutcome`, `TaskBoundRpcDelegate`, `SystemServiceHost`, `SystemService`）新設と `lib/agent_runtime.dart` からの公開、および `[D-2011]` §6.4 (2) に従う `ContextInspectionRequest.services` 対応。
  2. `[D-2009]` §5.3 に従うコア残留 4 ファイルの移動（`lib/src/shared_board/{shared_board_coordinator,shared_board_syscalls}.dart`, `lib/src/persona/{persona_consult_runner,persona_directory_router}.dart`）と `lib/agent_runtime.dart` export 更新。
  3. `[D-2002]` / `[D-2003]` に従う `SyscallAccessGuard.wrap` の `requiredScope` 転記、`SyscallExposurePolicy`（`opensPassGateOnMutation`, `customSchemaPredicate`）、`SyscallCatalogEntry.requiredScope`、`SyscallCatalog` の新経路用 **`coreEntries`（コア 43 件、`SharedBoard` 3 ツールは `requiredScope: 'svc:shared_board'`・`sys_shared_board_write` は `CapRight.writeCow` + `opensPassGateOnMutation: true`）** と動的合成 API（`composeEntries`, `buildSchemasForPhase`, `filterSchemasForPcb` での `nonServiceRights` & `allowsScopedRight` 照合、`registerDefinitionsToGate`, `passGateOpeningToolNames`；既存の `SyscallCatalog.entries` 49 件は `WP-3B` まで併存）、サービスマウント経路での `SessionContextCompiler.buildLeadCSpace`（`defaultSharedBoardCapHandle`, `'svc:shared_board'` 付与、`extraServiceCapabilities` 検証マージ、`isGroupChatSession` からの `/workspace` `writeCow`/`vcsTx` 除外）、`KernelBootstrap.reloadContext()` における `SessionRunPhase.bootstrap -> SessionRunPhase.task` 自動遷移時のサービス CSpace 昇格（明示 `config.leadCspace` 非指定時のみ `'svc:shared_board'` および `_extraServiceCapabilities` を `pcb.cspace.grant(...)` してからツールスキーマを再構築）、および `LeadingPassStreamGate` / `LeadAgent` の `passGateOpeningTools` 配線。
  4. `[D-2007]` / `[D-2008]` に従う `SessionExecutionCategory`, `CapturedTurnTrajectory`, `SessionLifecyclePolicy`, `LeadAgent.defaultAutonomousMaxStepsPerTurn = 200`, `DerivedSessionKind.autonomousTaskExecution`, `KernelBootstrapConfig` 拡張フィールド（`extraServiceCapabilities`, `extensionCatalogEntries`, `runtimeSyscallBuilders`, `extraBotHomeReadOnlySubpaths`, `extraBotHomeWritableExceptionSubpaths`, `extraStage3ToolBullets`, `extraGroupChatActionHints`, `customWorkingCopySyncForPcb`）、**`KernelBootstrap.create` における `bootstrap = KernelBootstrap._(...)` 構築直後の `runtimeSyscallBuilders(bootstrap)` 評価・`syscallGate` 登録（`LateInitializationError` 防止・重複名 Fail-Closed 拒否）**、**`KernelBootstrapConfig.deriveChildSession` の `DerivedSessionKind` 別継承規則（`autonomousTaskExecution`・`rehydratedActor` はサービス寄与一式を継承し、`personaConsult`・`retrospective` は `'svc:*'` Capability・`runtimeSyscallBuilders`・`customWorkingCopySyncForPcb` を非継承隔離）**、`ActorSessionManager`（`sessionPolicyResolver`, `saveWorkspaceBoundSnapshotFromSession`）、`ChatWorkspaceRebindService`（`preserveOnWorkspaceSwitch`, `preservedSessionIds`）、`BackgroundJobScheduler`（`recordSupervisedSkillOutcome`, `enqueueSupervisedRetrospective`）、**`VfsAclPolicyBuilder`（`--no-kanban` Mode B 時も `/workspace/board/proposals/*.json` 等を守るためコア `botHomeTaskReadOnlySubpaths` に `'/workspace/board'` Read-Only を維持しつつ、コア既定の書込例外はサービス経路では空とし `extraBotHomeReadOnlySubpaths` / `extraBotHomeWritableExceptionSubpaths` で寄与合成）**、`BootstrapDriverWiring`（`customWorkingCopySyncForPcb`）、`PersonaUsageGuard` & `PersonaManagementService.addUsageGuard`、`AgentPrompts` 動的引数追加。
- **開始条件・依存**: `WP-1A` および `WP-1B` の完了と Gate G1 合流確認完了（なお `WP-2B` とは編集範囲が完全分離しているため並列実行も可）。
- **完了条件・確認方法**:
  - `dart analyze` が Workspace 全体でエラー・警告 0 件であること。
  - `dart test packages/agent_runtime/test packages/agent_acp/test` が既存全件合格すること。
- **統合先・後続への引き渡し**: `WP-2A`（`packages/agent_kanban` 創設）へ引き渡す。
- **未実施・未解決**: なし。

---

### WP-2A: 新規 Ring 1 パッケージ `packages/agent_kanban` 創設・全 55 モジュール実装・全 28 テスト構築

- **WP-ID / 目的 / 対応REQ**: `WP-2A` / ルート `pubspec.yaml` への `packages/agent_kanban` 登録と、Ring 1 `KanbanSystemService` を中核とする全 55 モジュールおよび全 28 自動テストの実装（担当役: `fm-dev-develop`） / `REQ-01`, `REQ-02`, `REQ-03`, `REQ-04`, `REQ-05`, `REQ-06`, `REQ-08`
- **必要な入力・参照版**:
  - `WP-1C` 完了ツリー
  - [42_spec_core_primitives_and_jj.md](./42_spec_core_primitives_and_jj.md) §1 (`[D-2001]`)、§7（引き継ぎ IF 要約）
  - [42_spec_kanban_service_and_clients.md](./42_spec_kanban_service_and_clients.md) §1 (`[D-2012]`), §2 (`[D-2013]`), §3 (`[D-2014]`), §7 (`[D-2018]` カテゴリ ① 18 本・カテゴリ ② 抽出 9 本・新規テスト 3)
- **変更する範囲と維持する振る舞い**:
  - 編集許可範囲:
    - ルート `pubspec.yaml`（`workspace:` への `- packages/agent_kanban` 1 行追加）および `dart pub get` による `pubspec.lock`
    - `packages/agent_kanban/**`（新規パッケージ全体）
  - 維持条件:
    - 他 7 パッケージ（`agent_wire`〜`agent_workbench`）のソース・テストには 1 文字も触れない（`WP-2B` との完全排他所有権）。
    - `WP-3B`・`WP-3C` で旧コアバレルがパージされるまでの `ambiguous_import` を防ぐため、`packages/agent_kanban/lib/src/core_deps.dart` 単一内部バレルを介してコアパッケージを参照する（過渡 `hide` はこの 1 ファイルのみに集約し、`lib/agent_kanban.dart` 公開バレルからは外部へ再エクスポートしない）。
    - Mode B/C `<botHome>/board/cards/<cardId>/card.md`（全 43 フロントマター項目＋HTML セクション境界＋`artifacts/`）、Mode A `.json`、`.agent_os/ws/card_*`・`task_*`、6 種 syscall スキーマ、19 RPC＋`board_event` ペイロード、および `stdout` 直接出力ゼロ（`E3-3`）を 100% 厳守する。
- **作る成果**:
  1. `[D-2012]` §1.1〜§1.3 に従う `packages/agent_kanban/pubspec.yaml`、`lib/agent_kanban.dart`、移設 49 モジュール＋抽出・新設 6 モジュール（`stack_rpc_handlers.dart`, `kanban_rpc_params.dart`, `kanban_rpc_constants.dart`, `kanban_workspace_paths.dart`, `kanban_prompts.dart`, `kanban_system_service.dart`）＋内部バレル `lib/src/core_deps.dart`。
  2. `[D-2013]` §2.1〜§2.3 に従う純粋 `JjDriver` プリミティブ・`runAtomicOps` 上での台帳／カスケード配線、3 Step 分離本流統合（`CardMainlineIntegrationService` / `BoardMainlineIntegrator` / `JjMainlineCardIntegrator` / `PlanStatusMainlineFinalizer`）＋6 条件ボトムアップ `ws-card-*` 自動アーカイブ、およびロック外 `ApprovalGate` 待機＋失敗時 `op restore` 付きの 6 Step `PlanSquashService` / `JjPlanSquashOps`。
  3. `[D-2014]` §3.1〜§3.4 に従う `KanbanSystemService implements SystemService, TaskBoundRpcDelegate`（`'svc:kanban'` Capability 最小権限付与、`requiredScope: 'svc:kanban'` 6 種 syscall と `runtimeSyscallBuilders` 接続、`AcpServer` 非経由の単体 `BoardCoordinator` / `BoardCardSessionBinder.attachCardRuntimeToConfig` セッションでも `KernelBootstrapConfig` へカンバン寄与一式を冪等適用する共通ヘルパ、19 RPC 登録、6 表示記述子、`TaskBoundRpcDelegate` 4 メソッド、`'card:*'` / `'task:*'` `SessionLifecyclePolicy`、`/workspace/board` Read-Only ＆ `/workspace/board/cards/*/artifacts` 書込例外 VFS ACL 寄与、`PersonaUsageGuard`、`BoardLearningHooks` → `recordSupervisedSkillOutcome` / `enqueueSupervisedRetrospective`、`hasActiveBotHomeJobs` / `onBeforeWorkspaceSwitch` / `dispose()`）。
  4. `[D-2018]` §7.1〜§7.4 に従う `packages/agent_kanban/test/` 全 **28** テストファイル（カテゴリ ① 移設 18 本＋カテゴリ ② 抽出 9 本 `kanban_rpc_constants_test.dart`, `stacked_task_and_card_contracts_test.dart`, `board_column_and_priority_test.dart`, `board_card_store_test.dart`, `kanban_ledger_and_chat_bridge_test.dart`, `task_decomposition_and_kanban_rebind_test.dart`, `stacked_task_manager_actions_test.dart`, `kanban_reasoning_effort_test.dart`, `task_bound_turn_runner_test.dart`, `kanban_prompts_test.dart` ※`board_card_store_test.dart` は `renewal_stores` 抽出分を統合して計 9 本＋新規 `kanban_system_service_lifecycle_test.dart` 1 本）。
- **開始条件・依存**: `WP-1C` 完了（`WP-2B` と同時並列実行可能）。
- **完了条件・確認方法**:
  - `dart pub get` および Workspace 全体の `dart analyze` がエラー・警告 0 件であること。
  - `dart test packages/agent_kanban/test`（全 28 テストファイル）が全件合格すること。
- **統合先・後続への引き渡し**: Wave 2 合流ゲート **Gate G2**（Lv.2 `implement` leader）を経て `WP-3A` へ引き渡す。
- **未実施・未解決**: なし。

---

### WP-2B: `packages/agent_workbench` Pure-Wire ワイヤ定数分離と既存 UI / E2E 互換維持

- **WP-ID / 目的 / 対応REQ**: `WP-2B` / Pure-Wire Web ワークベンチ（`packages/agent_workbench`）を `agent_wire` 内の旧カンバン定数・旧ヘルパから切り離し、`E3-4` 境界と全 UI/E2E 互換を確立する（担当役: `fm-dev-develop`） / `REQ-01`, `REQ-07`
- **必要な入力・参照版**:
  - `WP-1A` 完了ツリー
  - [42_spec_core_primitives_and_jj.md](./42_spec_core_primitives_and_jj.md) §1.2 (`[D-2001]`)
  - [42_spec_kanban_service_and_clients.md](./42_spec_kanban_service_and_clients.md) §5 (`[D-2016]`)
- **変更する範囲と維持する振る舞い**:
  - 編集許可範囲:
    - `packages/agent_workbench/lib/src/kanban_wire_constants.dart`（新規作成）
    - `packages/agent_workbench/lib/agent_workbench.dart`
    - `packages/agent_workbench/lib/src/bridge/{bridge_board_rpc_client,bridge_notification_router,bridge_persona_growth_rpc_client,bridge_snapshot_builder}.dart`
    - `packages/agent_workbench/lib/src/server/kanban_board_routes.dart`
    - `packages/agent_workbench/lib/src/kanban_cli_runner.dart`
    - `packages/agent_workbench/test/**`（実コード全 13 テスト走査で確認された変更対象: `packages/agent_workbench/test/bridge_router_and_server_routes_test.dart`）
  - 維持条件:
    - `packages/agent_workbench/pubspec.yaml` は無変更（Workspace 内依存は `agent_wire` のみ、`agent_kanban` を含むエンジン依存ゼロ：`E3-4`）。
    - Web UI ソース（`web/**/*`）・埋め込みアセット（`kanban_ui_assets.dart`）・`127.0.0.1` ループバック限定・CSRF 保護・CLI オプション（`--kanban-max-steps`・`--no-open-browser` 含む）を 100% 維持する。
- **作る成果**:
  1. `[D-2016]` §5.2 に従う `packages/agent_workbench/lib/src/kanban_wire_constants.dart`（`WorkbenchKanbanMethods` 全 19 定数、`WorkbenchKanbanNotifications.boardEvent`、`WorkbenchCardIdReader.requireCardId` 拡張）の新設と `lib/agent_workbench.dart` からの export。
  2. `[D-2016]` §5.1 表に従う `lib/src/**` 対象 6 ファイル全 29 箇所の置換（`AcpMethods.board*`/`stack*` → `WorkbenchKanbanMethods.*`、`AcpNotifications.boardEvent` → `WorkbenchKanbanNotifications.boardEvent`、`requireCardId` → `WorkbenchCardIdReader`、`SharedDaemonLauncher.resolve` の `kanbanMaxSteps` → `extraDaemonArgs`）、および `test/bridge_router_and_server_routes_test.dart` 内の `AcpNotifications.boardEvent`・`AcpMethods.boardList` 2 箇所の `WorkbenchKanbanNotifications.boardEvent`・`WorkbenchKanbanMethods.boardList` への置換（これにより `packages/agent_workbench/{bin,lib,test}` 全体から旧 `agent_wire` カンバン定数参照を 0 件にする）。
- **開始条件・依存**: `WP-1A` 完了（Wave 2 にて `WP-2A` と編集ファイル重複ゼロで同時並列実行可能）。
- **完了条件・確認方法**:
  - `dart analyze packages/agent_workbench`（合流後は全 Workspace `dart analyze`）がエラー・警告 0 件であること。
  - `dart run packages/agent_workbench/tool/embed_web_assets.dart --check`（`web:check`）および `dart test packages/agent_workbench/test` 全 13 テストが合格すること。
- **統合先・後続への引き渡し**: Wave 2 合流ゲート **Gate G2**（Lv.2 `implement` leader）を経て `WP-3A`（1:1 定数同期契約テスト `kanban_wire_contract_sync_test.dart`）へ引き渡す。
- **未実施・未解決**: なし。

---

### WP-3A: `packages/agent_acp` の `KanbanSystemService` 切替・`--no-kanban` 配線・非マウント＆ワイヤ同期テスト追加

- **WP-ID / 目的 / 対応REQ**: `WP-3A` / Composition Root および CLI（`packages/agent_acp`）を `KanbanSystemService` マウント方式と `--no-kanban` 着脱構成へ切り替え、旧カンバン RPC ハンドラを撤去し、非マウント／モックサービス／ワイヤ定数 1:1 同期テストを構築する（担当役: `fm-dev-develop`） / `REQ-03`, `REQ-06`, `REQ-07`, `REQ-08`
- **必要な入力・参照版**:
  - `WP-2A` および `WP-2B` 合流済み作業ツリー（Gate G2 通過版）
  - [42_spec_core_primitives_and_jj.md](./42_spec_core_primitives_and_jj.md) §6.2〜§6.6 (`[D-2010]`, `[D-2011]`)
  - [42_spec_kanban_service_and_clients.md](./42_spec_kanban_service_and_clients.md) §4 (`[D-2015]`), §5.2 (`[D-2016]` 同期テスト), §7.3〜§7.4 (`[D-2018]` ACP テスト更新＋新規テスト 4, 5)
- **変更する範囲と維持する振る舞い**:
  - 編集許可範囲:
    - `packages/agent_acp/pubspec.yaml`（`agent_kanban: ^0.1.0` 追加）および `pubspec.lock`
    - `packages/agent_acp/bin/agent_os_daemon.dart`
    - `packages/agent_acp/lib/**`（旧 `lib/src/server/board_{crud_rpc_handlers,decompose_squash_rpc_handlers,rpc_common,rpc_handlers,workflow_rpc_handlers}.dart` 5 本の削除、および `vcs_stack_rpc_handlers.dart` → `vcs_rpc_handlers.dart` 改名・純化を含む）
    - `packages/agent_acp/test/**`（ただし `stage3_architecture_and_purity_test.dart` は `WP-4A` の担当とする）
  - 維持条件:
    - 既定起動（`enableKanban: true` / `--no-kanban` 未指定）における ACP デーモン・`acp_cli_client`（`/kanban` 全 14 サブコマンド、`/stack` 全 4 サブコマンド、`/diff`、`--kanban-max-steps`）・NDJSON `stdout` 純粋性（`E3-3`）を 100% 維持する。
    - `WP-3B` で `agent_runtime` がパージされる前後の双方で `ambiguous_import` および `undefined_hidden_name` を発生させないため、`agent_acp/lib/` では `show KanbanSystemService` または `show KanbanRpcMethods, KanbanRpcNotifications` を、`agent_acp/test/` のカンバン参照テストでは `import 'package:agent_kanban/agent_kanban.dart' as kanban;` 接頭辞を使用する。
- **作る成果**:
  1. `[D-2010]` / `[D-2011]` / `[D-2015]` に従う `AcpServerConfig`（`enableKanban`, `services`, `extraServices`）、`AcpServer`（`SystemServiceHost` 実装、同期 `onMount` / `registerRpcRoutes`、型付きサービス検索アクセサ、`_mountedServices.reversed` 逆順先行 `dispose()`）、`AcpEventMapper` 動的表示記述子合成（`kAcpSyscallCatalog` からカンバン 6 種削除）、`AcpRuntimeContainer` / `AcpBootstrapWiring` / `AcpNotificationBroadcaster` / `AcpWorkspaceScopeState` のカンバン直結除去。
  2. `[D-2010]` §6.3 に従う `VcsRpcHandlers`（コア 3 メソッドのみ）、`SessionPromptRpcHandlers`（`_meta["fm_agent_os/taskId"]`）、`SessionProcessRpcHandlers`（`signal` `taskId`）、`WorkspaceRpcHandlers`（`hasActiveBotHomeJobs` → `ECONFLICT: BOT_JOBS_ACTIVE`、`onBeforeWorkspaceSwitch`、`contributeStatus`）、`ContextInspectRpcHandlers`（`mountedServices` 連携）の Fail-Closed 配線（非マウント時の `taskId` 指定は副作用実行前に `-32602` `EINVAL: TASK_SERVICE_NOT_MOUNTED`）。
  3. `[D-2011]` / `[D-2015]` §4.2 に従う `agent_os_daemon --no-kanban`、`acp_cli_client --no-kanban`（子デーモン転送）、`acp_cli_client context inspect --no-kanban`、および CLI スラッシュコマンド群の `KanbanRpcMethods` / `KanbanRpcNotifications` 切替。
  4. **実走査で確認した `packages/agent_acp/test/` 既存 15 テストファイルの完全適合（`[D-2018]`）**:
     - (a) カンバン定数・`KanbanRpcParams`・`findService<kanban.KanbanSystemService>()!.boardRegistry`・旧 `cfg.stackedTaskManager` / `cfg.boardCoordinator` 参照の更新対象（計 **8 ファイル**）：
       `acp_rpc_params_test.dart`、`acp_rpc_router_and_syscall_catalog_test.dart`（`KanbanRpcMethods.*` 切替および `SyscallCatalog.coreEntries`＋マウント済み `syscallDisplayDescriptors` 被覆検証）、`acp_board_mainline_integration_rpc_test.dart`、`acp_kanban_improvement_rpc_test.dart`、`acp_renewal_rpc_test.dart`、`acp_workbench_rpc_test.dart`（5 箇所の手動 `KernelBootstrapConfig(...)` の `cfg.copyWith(...)` 化を含む）、`cli_kanban_mainline_commands_test.dart`、`acp_reasoning_effort_and_cli_test.dart`（手動 `KernelBootstrapConfig(...)` の `cfg.copyWith(...)` 化を含む）。
     - (b) `bootstrapFactory` 内で新規 `KernelBootstrapConfig(...)` を手動再構築しており、`AcpBootstrapWiring` が注入した `SystemService` 寄与（`'svc:kanban'`・6 種 `extensionCatalogEntries`・`runtimeSyscallBuilders`・VFS ACL・`customWorkingCopySyncForPcb`）を脱落させないよう **`cfg.copyWith(...)` へ適合更新する全 7 ファイル**：
       `acp_stage3_team_and_cli_test.dart`、`acp_profiles_skills_and_actor_server_test.dart`、`acp_server_test.dart`、`acp_heartbeat_and_exec_policy_test.dart`、`acp_model_catalog_integration_test.dart`、`acp_subprocess_approval_integration_test.dart`、`multiprocess_stdout_purity_test.dart`。
  5. 新規テスト 2 本の作成・通過：`packages/agent_acp/test/no_kanban_mount_and_mock_service_test.dart`（`--no-kanban` 時の Segment 0 非露出・`UNKNOWN_SYSCALL`・`-32601`・`TASK_SERVICE_NOT_MOUNTED`・Single/Bot 全コア機能正常動作・CLI `/kanban` `/stack` `/diff` Fail-Closed 応答・モック第 2 `SystemService` コア無改変マウント＆逆順 `dispose` 検証）および `packages/agent_acp/test/kanban_wire_contract_sync_test.dart`（`KanbanRpcMethods` / `KanbanRpcNotifications` と `packages/agent_workbench/lib/src/kanban_wire_constants.dart` の 19+1 定数 1:1 完全一致検証）。
- **開始条件・依存**: `WP-2A` および `WP-2B` の完了と Gate G2 合流確認完了。
- **完了条件・確認方法**:
  - `dart pub get` および Workspace 全体の `dart analyze` がエラー・警告 0 件であること。
  - `packages/agent_acp/test/` の新規 2 テストおよび既存 RPC / CLI テスト群（`WP-4A` で更新する `stage3_architecture_and_purity_test.dart` を除く全 29 ファイル）がすべて合格すること。
- **統合先・後続への引き渡し**: `packages/agent_acp` からコア旧カンバンシンボルへの参照が 0 件となった状態で `WP-3B` へ引き渡す。
- **未実施・未解決**: なし。

---

### WP-3B: `packages/agent_runtime` からの旧カンバン 31 ファイル完全パージ・`SyscallCatalog.entries` 43 件確定・ランタイムテスト純粋化

- **WP-ID / 目的 / 対応REQ**: `WP-3B` / `packages/agent_runtime` から旧カンバン全 31 ファイル・旧設定フィールド・過渡レガシー 49 件経路を完全撤去して `SyscallCatalog.entries` をコア 43 エントリへ確定一本化するとともに `lib/src/board/` を消滅させ、`packages/agent_runtime/test/` をカンバン依存ゼロの純粋コアテスト群（31 本）へ整備する（担当役: `fm-dev-develop`） / `REQ-01`, `REQ-02`, `REQ-04`, `REQ-08`
- **必要な入力・参照版**:
  - `WP-3A` 完了ツリー
  - [42_spec_core_primitives_and_jj.md](./42_spec_core_primitives_and_jj.md) §3 (`[D-2003]`), §5 (`[D-2007]`〜`[D-2009]`)
  - [42_spec_kanban_service_and_clients.md](./42_spec_kanban_service_and_clients.md) §1.2 (C), §6.2 (`E3-6` 禁止リスト), §7.1〜§7.3 (`[D-2018]` `agent_runtime` 移設 13 本削除・分割／更新 10 本)
- **変更する範囲と維持する振る舞い**:
  - 編集許可範囲:
    - `packages/agent_runtime/**`
    - `packages/agent_kanban/lib/src/core_deps.dart`（`agent_runtime.dart` に対する過渡 `hide` の除去のみ）
  - 維持条件:
    - `packages/agent_runtime/pubspec.yaml`（`dependencies` / `dev_dependencies` とも）に `agent_kanban` を一切追加しない。
    - Single Mode A / Multi-Persona Bot Mode B/C の全コアランタイム機能（ReAct ループ、Ring 3 子ワーカー、`sys_ask_persona`、`SharedBoard`、グループチャット、事後内省 `RetrospectiveRunner`）を 100% 維持する。
- **作る成果**:
  1. `[D-2007]` §5.1 (1) に列挙された `packages/agent_runtime/lib/` 内の旧カンバン全 **31 ファイル**の完全削除と、`packages/agent_runtime/lib/src/board/` ディレクトリの完全消滅。
  2. `lib/agent_runtime.dart`, `syscall_catalog.dart`（**`SyscallCatalog.entries` 本体をコア 43 エントリへ確定一本化し、過渡レガシー 49 件リストを完全削除**）, `session_context_compiler.dart`（`chat:group` CSpace の `/workspace` `vcsTx` / `writeCow` 完全撤去確定、およびコア `VfsAclPolicyBuilder.botHomeTaskReadOnlySubpaths` の `'/workspace/board'` Read-Only 維持＆コア既定 `botHomeTaskReadOnlyExceptionSubpaths` の空リスト確定）, `process_runner.dart`, `leading_pass_stream_gate.dart`, `actor_session_manager.dart`, `chat_workspace_rebind_service.dart`, `bootstrap_config.dart`, `bootstrap_driver_wiring.dart`, `kernel_bootstrap.dart`, `background_job_scheduler.dart`, `process_signal_dispatcher.dart`, `persona_management_service.dart`, `persona_consult_runner.dart`, `agent_prompts.dart` からの旧カンバン参照・過渡互換シムの完全除去（`[D-2017]` §6.2 `E3-6` 禁止パターンが `packages/agent_runtime/lib/**` で 0 マッチとなる状態）。
  3. `[D-2018]` §7.2 (3) に従う移設済み 13 テストファイルの `packages/agent_runtime/test/` からの削除（純粋 `[D-907]` ワーカー `maxUncachedPromptTokens` ケースおよび `sys_ask_persona` 相談ミニバケット／基本ケースのコアテスト保持を確認）、および §7.3 に従うカテゴリ ② 10 テストファイル（`syscall_catalog_and_access_guard_test.dart` のコア 43＋動的 2＝45 種＆`'svc:shared_board'` 検証更新、および `shared_board_and_growth_status_test.dart`, `group_chat_and_rebind_test.dart` への改名 2 本を含む）の純粋コアテスト化。
  4. `packages/agent_kanban/lib/src/core_deps.dart` からの `agent_runtime.dart` 用 `hide` 節除去。
- **開始条件・依存**: `WP-3A` 完了。
- **完了条件・確認方法**:
  - `dart analyze` が全 8 パッケージでエラー・警告 0 件であること。
  - `packages/agent_runtime/lib/src/board` が存在せず、`dart test packages/agent_runtime/test`（全 31 テスト）が `agent_kanban` 非依存で単独完走・全件合格すること。
  - 回帰確認として `dart test packages/agent_kanban/test packages/agent_acp/test/no_kanban_mount_and_mock_service_test.dart` が合格すること。
- **統合先・後続への引き渡し**: `packages/agent_runtime` から下位旧カンバン API（`BoardCardStore`, `BoardCard`, `StackedTaskNode` 等）への参照が 0 件となった状態で `WP-3C` へ引き渡す。
- **未実施・未解決**: なし。

---

### WP-3C: `agent_drivers`・`agent_domain`・`agent_wire` からの旧カンバン一式完全パージとコア単体テスト純粋化

- **WP-ID / 目的 / 対応REQ**: `WP-3C` / 下位コア 3 パッケージ（`agent_drivers`, `agent_domain`, `agent_wire`）から残る旧カンバンファイル・旧シンボルを完全撤去し、コア 5 パッケージすべてがカンバン完全非依存で単体 `dart test` 独立完走できる状態を完成させる（担当役: `fm-dev-develop`） / `REQ-01`, `REQ-05`, `REQ-06`, `REQ-08`
- **必要な入力・参照版**:
  - `WP-3B` 完了ツリー
  - [42_spec_core_primitives_and_jj.md](./42_spec_core_primitives_and_jj.md) §1.2〜§1.3 (`[D-2001]`), §4 (`[D-2004]`, `[D-2005]`), §5.3 (`[D-2009]`)
  - [42_spec_kanban_service_and_clients.md](./42_spec_kanban_service_and_clients.md) §1.2 (A)(B), §6.2 (`E3-6`), §7.1〜§7.3 (`[D-2018]`), §9.2 (`[D-2020]` `ao-dev-kanban` 互換)
- **変更する範囲と維持する振る舞い**:
  - 編集許可範囲:
    - `packages/agent_drivers/**`
    - `packages/agent_domain/**`
    - `packages/agent_wire/**`
    - `packages/agent_kanban/lib/src/core_deps.dart`（残る過渡 `hide` の全除去のみ）
  - 維持条件:
    - コア 5 パッケージの `pubspec.yaml`（`dependencies` / `dev_dependencies` とも）に `agent_kanban` 依存ゼロを維持する。
    - `AcpMetaKeys.taskId`（`'fm_agent_os/taskId'`）および `AcpNotifications.sharedBoardEvent`（`'_fm_agent_os/shared_board_event'`）は `[D-2001]` §1.2 (1) どおり `agent_wire` に保持する。
    - `misc/skills/ao-dev-kanban/SKILL.md` および `packages/agent_drivers/test/ao_dev_kanban_skill_audit_test.dart` は 1 文字も変更せず無変更合格を維持する（`[D-2020]` §9.2）。
- **作る成果**:
  1. **`packages/agent_drivers` 純化**: 旧 6 ファイル（`lib/src/board/board_card_{frontmatter_schema,markdown_codec,store}.dart`, `lib/src/jj/{jj_mainline_card_integrator,jj_mainline_merge_ops,jj_plan_squash_ops}.dart`）削除＆`lib/src/board/` ディレクトリ消滅、`fs_jj_drivers.dart` / `jj_driver.dart` / `jj_workspace_manager.dart` / `jj_workspace_ops.dart` / `jj_stacked_merge_ops.dart` からの旧カンバン・積層タスク専用メソッド＆型の完全撤去、移設済み 3 テスト削除、およびカテゴリ ② **5 テスト**（`llm_uncached_and_named_workspace_test.dart` への改名、`renewal_stores_and_browser_test.dart`, `growth_revert_and_promote_driver_test.dart`, `jj_workspace_merge_stacked_test.dart`, および `jj_lock_registry_and_workspace_naming_test.dart` からの `JjWorkspaceOps.cardWorkspaceName('card-42')` アサート除去※`agent_kanban/test/` 側で `KanbanWorkspacePaths.cardWorkspaceName` 検証維持）の純粋化。
  2. **`packages/agent_domain` 純化**: 旧 8 ファイル（`lib/src/board_card.dart`, `lib/src/stacked_task.dart`, `lib/src/board/*` 6 ファイル）削除＆`lib/src/board/` ディレクトリ消滅、`lib/agent_domain.dart`（コア 9 ファイル構成）と `pubspec.yaml` `description` 更新、移設済み 2 テスト削除、およびカテゴリ ② 2 テスト（`domain_contracts_test.dart`, `renewal_domain_models_test.dart`）の純粋化。
  3. **`packages/agent_wire` 純化**: `acp_protocol_constants.dart` から `board_*` 14 定数・`stack_*` 5 定数・`AcpNotifications.boardEvent` を削除、`shared_daemon_launcher.dart` から旧 `kanbanMaxSteps` 引数と `KanbanCliRunner` コメント言及を削除、`wire_json_params_reader.dart` から旧 `requireCardId` メソッドを削除、およびカテゴリ ② 3 テスト（`acp_protocol_constants_test.dart`, `wire_json_params_reader_test.dart`, `workspace_mode_resolver_test.dart`）の更新。
  4. `packages/agent_kanban/lib/src/core_deps.dart` の過渡 `hide` 指定全除去（純粋再エクスポート化）。
- **開始条件・依存**: `WP-3B` 完了。
- **完了条件・確認方法**:
  - `dart analyze` が全 8 パッケージでエラー・警告 0 件であること。
  - コア 5 パッケージの個別単体テストがそれぞれ独立に完走・全件合格すること：
    - `dart test packages/agent_wire/test`（6 ファイル）
    - `dart test packages/agent_kernel/test`（27 ファイル）
    - `dart test packages/agent_domain/test`（4 ファイル）
    - `dart test packages/agent_drivers/test`（50 ファイル、`ao_dev_kanban_skill_audit_test.dart` 無変更合格を含む）
    - `dart test packages/agent_runtime/test`（31 ファイル）
  - `dart test packages/agent_kanban/test`（28 ファイル）が引き続き全件合格すること。
- **統合先・後続への引き渡し**: コア 5 パッケージ純粋化完了ツリーとして Wave 4 の `WP-4A` へ引き渡す。
- **未実施・未解決**: なし。

---

### WP-4A: `mise.toml` 8 パッケージ更新・純粋性検査 `E3-1`〜`E3-6` 拡張・Windows AOT 3 `.exe` 先行再ビルド＆クリーン `PATH` 最終統合検証

- **WP-ID / 目的 / 対応REQ**: `WP-4A` / `mise.toml` を 8 パッケージ構成へ更新し、`stage3_architecture_and_purity_test.dart` に `E3-6` および SDK 除外クリーン `PATH` 下の AOT 3 バイナリ検証を実装した上で、**AOT 先行再ビルド順序**を厳守して全 8 パッケージ統合検証を完遂する（担当役: `fm-dev-develop`） / `REQ-01`, `REQ-03`, `REQ-07`, `REQ-08`, `REQ-09`
- **必要な入力・参照版**:
  - `WP-3C` 完了ツリー
  - [42_spec_kanban_service_and_clients.md](./42_spec_kanban_service_and_clients.md) §6 (`[D-2017]`), §8 (`[D-2019]`)
  - `docs/cheatsheet/bot_kanban_workbench_boundaries.md` §1.1（`build/agent_os_daemon.exe` 残存時のバイナリ解決順序の教訓）
- **変更する範囲と維持する振る舞い**:
  - 編集許可範囲:
    - `mise.toml`
    - `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`
    - （ビルド生成物: `build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`）
  - 維持条件:
    - `[tasks."build:kanban"]`（`build/acp_kanban_app.exe`）の `sources` には `packages/agent_kanban` を含めず、`agent_wire` + `agent_workbench` のみの Pure-Wire ビルド境界を維持する（`[D-2019]` §8.1）。
    - 既存の `E3-1`〜`E3-5` の全不変検査を弱めることなく 8 パッケージ構成へ拡張する。
- **作る成果**:
  1. `[D-2019]` §8.1 に従う `mise.toml`（`pub:get`, `analyze`, `build:daemon`, `build:cli`, `test`, `check`）の 8 パッケージ対応更新。
  2. `[D-2017]` §6.1〜§6.2 に従う `stage3_architecture_and_purity_test.dart` の `E3-1`〜`E3-5` 更新（`E3-3` `engineDirs` への `packages/agent_kanban/lib` 追加、`E3-4` `agent_workbench` の `agent_kanban` 禁止追加）および新設 **`E3-6`**（コア 5 パッケージ＋`agent_workbench` `pubspec.yaml` の `agent_kanban` ゼロ、コア 3 パッケージ `lib/src/board` 不在、文字列保護コメント除去後 `lib/**/*.dart` の禁止 import・禁止型・禁止メソッド・禁止ワイヤ文字列ゼロ検査）。
  3. `[D-2019]` §8.2 に従う SDK 除外クリーン `PATH`（`where.exe dart != 0` かつ `where.exe mise != 0`）での 3 `.exe` `--help`（`--no-kanban` 含む）、既定および `--no-kanban` 起動 `agent_os_daemon.exe` の JSON-RPC 往復（`-32601` 検証含む）、`build\acp_kanban_app.exe --port 0 --no-open-browser`（実在フラグ `--no-open-browser` 使用）の `KANBAN_READY url=http://127.0.0.1:<port>/` ＆ `GET /api/state` 往復、および並列 `WorkspaceWorker` ＋ `stdio` MCP 下の `stdout` 100% NDJSON 純粋性検証。
- **開始条件・依存**: `WP-3C` 完了。
- **完了条件・確認方法（★ 実行順序厳守）**:
  `build/agent_os_daemon.exe` が存在する環境で古い AOT バイナリが子起動される誤判定を防ぐため、**必ず以下の順序**でコマンドを実行してすべて成功することを確認する：
  1. **`mise run build`** を最初に実行し、`build/agent_os_daemon.exe`、`build/acp_cli_client.exe`、`build/acp_kanban_app.exe` の全 3 AOT バイナリを最新コードで再コンパイルする。
  2. `dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart` を実行し、`E3-1`〜`E3-6` およびクリーン `PATH` AOT スタンドアロン検証が全件合格することを確認する。
  3. `dart test packages/agent_acp/test` および `dart test packages/agent_workbench/test` を実行し、最新 `build/agent_os_daemon.exe` 存在下で全 E2E テストが合格することを確認する。
  4. **`mise run check`**（全 8 パッケージ `dart analyze` + `web:check` + 全 8 パッケージ全 189 テストファイル一括実行）がエラー・警告・失敗 0 件で完走することを確認する。
- **統合先・後続への引き渡し**: 確定した実装・ビルド・全自動テスト証跡一式を `WP-4B`（現行文書 As-Built 同期）および独立検証（`fm-dev-tester` / `fm-dev-acceptance`）へ引き渡す。
- **未実施・未解決**: なし。

---

### WP-4B: 現行アーキテクチャ・リファレンス仕様書 4 文書（`docs/*.md`）の As-Built 同期

- **WP-ID / 目的 / 対応REQ**: `WP-4B` / 実装および全 AOT・純粋性検証が完了した確定仕様に基づき、現行ドキュメント 4 文書を As-Built 同期する（担当役: `fm-dev-release` または `fm-dev-develop`） / `REQ-10`
- **必要な入力・参照版**:
  - `WP-4A` 完了ツリー（`mise run build` および `mise run check` 合格済みの確定版）
  - [42_spec_kanban_service_and_clients.md](./42_spec_kanban_service_and_clients.md) §9.1 (`[D-2020]`)
- **変更する範囲と維持する振る舞い**:
  - 編集許可範囲:
    - `docs/architect.md`
    - `docs/ref_kernel.md`
    - `docs/ref_cli.md`
    - `docs/ref_app.md`
  - 維持条件:
    - 製品コード・テスト・`mise.toml` は一切変更しない。
    - `document-roles.md` の current docs 原則に従い、実装で確定した事実のみを記載し、計画段階の検討経緯・代替案・レビュー履歴は現行文書へ持ち込まない。
- **作る成果**:
  1. `docs/architect.md`: 8 パッケージ単方向 DAG、コア層カンバン完全非依存境界（`E3-6`）、Ring 0 `'svc:*'` 非アンビエント `resourceScope` Capability（コア 45 種 syscall vs Ring 1 `agent_kanban` 6 種 syscall）、純粋 `JjDriver`（`runAtomicOps` `op restore`）と `agent_kanban` ポリシー分離、`card.md` 全 43 項目／`.json` 互換の反映。
  2. `docs/ref_kernel.md`: `agent_os_daemon --no-kanban` オプション、コア常設 RPC（32 メソッド＋9 通知）と Ring 1 `KanbanSystemService` マウント時 RPC（`board_*` 14 種＋`stack_*` 5 種＋`board_event` 通知）の区分、非マウント時の `-32601 Method not found` および `taskId` 指定時 `-32602 (EINVAL: TASK_SERVICE_NOT_MOUNTED)` 仕様の反映。
  3. `docs/ref_cli.md`: `acp_cli_client --no-kanban`、`acp_cli_client context inspect --no-kanban`、および `--no-kanban` 接続時の `/kanban`・`/stack` Fail-Closed 表示と `/diff <rev>` 自動フォールバック仕様の反映。
  4. `docs/ref_app.md`: `packages/agent_workbench`（`build/acp_kanban_app.exe`）の Pure-Wire 境界（`agent_wire` のみ依存・`E3-4`・`kanban_wire_constants.dart` 1:1 同期テスト保証）の反映。
- **開始条件・依存**: `WP-4A` の完了（全実装・3 `.exe` ビルド・`mise run check` 完了後）。
- **完了条件・確認方法**:
  - 更新後の 4 文書に記載されたパッケージ依存関係、syscall 数・名称、RPC メソッド名・エラーコード、および CLI フラグ（`build\agent_os_daemon.exe --help`, `build\acp_cli_client.exe --help`, `build\acp_kanban_app.exe --help` の実出力）を突合し、不一致が 0 件であること（`E3`）。
- **統合先・後続への引き渡し**: Lv.2 `implement` leader を経て独立受け入れ判定（`fm-dev-acceptance` による `REQ-01`〜`REQ-10` 判定）へ引き渡す。
- **未実施・未解決**: なし。

---

## 6. 実装工程（`implement`）移行時の初期着手可能作業と待機条件一覧

計画 `ready` 承認後、Lv.2 `implement` leader が割り当てる際の開始可否区分は以下のとおりである：

1. **実装開始と同時に着手可能な作業（前提未了なし）**:
   - **`WP-1A`**（`agent_wire` 汎用 API ＋ `agent_kernel` `[D-2002]` `resourceScope`）
   - **`WP-1B`**（`agent_drivers` `[D-2004]`〜`[D-2006]`, `[D-2009]` 純粋 `JjDriver` プリミティブ）
   - ※ `WP-1A` と `WP-1B` は編集対象ファイル重複ゼロのため、共有作業ツリー上で同時並列起動または任意の順での直列起動が可能。
2. **先行 WP の完了を待って順次開始する作業**:
   - **`WP-1C`**: `WP-1A` および `WP-1B` 完了（Gate G1 で `dart analyze` 0 issues 確認）後に開始。
   - **`WP-2B`**: `WP-1A` 完了後に開始可能（`WP-1C` または `WP-2A` と並列実行可能）。
   - **`WP-2A`**: `WP-1C` 完了後に開始（`WP-2B` と並列実行可能）。
   - **`WP-3A`**: `WP-2A` および `WP-2B` 完了（Gate G2 で全 8 パッケージ `dart analyze` 0 issues 確認）後に開始。
   - **`WP-3B`**: `WP-3A` 完了後に開始。
   - **`WP-3C`**: `WP-3B` 完了後に開始。
   - **`WP-4A`**: `WP-3C` 完了後に開始（`mise run build` → `stage3_architecture_and_purity_test.dart` → `mise run check` の順序厳守）。
   - **`WP-4B`**: `WP-4A` 完了後に開始。
