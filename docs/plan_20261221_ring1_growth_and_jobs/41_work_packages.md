# 41. ワークパッケージ分解・排他所有権・段階移行手順（41_work_packages.md）

- **対象プラン**: `docs/plan_20261221_ring1_growth_and_jobs/`（区分: `Full`, `worklog: disabled`）
- **基準ソース版**: Git `HEAD` `63c66d6`（Step 3 完了時点・10 パッケージ・コア固定 45 syscall［`kAcpSyscallCatalog` 44］・AcpServer 60 RPC）
- **関連正本**:
  - 要望・背景・利用者合意（`B-1` 案 2）: [10_claim.md](./10_claim.md)
  - 利用場面・代表操作・範囲: [20_app_requirement.md](./20_app_requirement.md)
  - 要求・受入条件正本: [30_requirement.md](./30_requirement.md)（`REQ-01`〜`REQ-08`）
  - 全体統合設計（優先順位・副作用境界・状態失効の一元正本）: [40_specification.md](./40_specification.md)（`[D-2501]`〜`[D-2515]`）
  - 詳細設計 1（汎用バックグラウンドジョブ基盤・`SystemEventBus` 疎結合化）: [42_spec_generic_jobs_and_eventbus.md](./42_spec_generic_jobs_and_eventbus.md)（`[D-2501]`〜`[D-2506]`）
  - 詳細設計 2（`packages/agent_growth`・5 RPC・Composition Root）: [42_spec_agent_growth_service.md](./42_spec_agent_growth_service.md)（`[D-2507]`〜`[D-2511]`）
  - 詳細設計 3（3 段階プロファイル・`E3-1`〜`E3-7`・3 `.exe`・As-Built 文書）: [42_spec_acp_profiles_and_purity.md](./42_spec_acp_profiles_and_purity.md)（`[D-2512]`〜`[D-2515]`）
  - 進捗管理正本: [90_status.md](./90_status.md)

---

## 1. 分解方針・共通不変制約・段階的コンパイル閉鎖原則

### 1.1 全 WP 共通の不変制約（Ring 0 編集禁止）

> [!CAUTION]
> **Ring 0（`packages/agent_kernel/`）への編集は全 WP で厳禁とする。**
> すべての WP 完了時および統合ゲートにおいて、`git diff 63c66d6 -- packages/agent_kernel/` が **空（差分 0 行）** であり、コア固定 syscall 数 `45`（`kAcpSyscallCatalog` `44`）が不変であることを確認すること（`REQ-06`, `[D-2513]`）。

### 1.2 先行技術調査 WP の要否判定（不要）

現行コードベース（`63c66d6`）の `BackgroundJobStore`、`SystemServiceHost` / `ServiceHostRuntime`、`SystemEventBus`、`BoardLearningHooks`、`BridgePersonaGrowthRpcClient`（`-32601` フォールバック実装済み）、および 16 成長モジュールの依存関係は設計工程（`PT-01`〜`PT-02`）で実コード照合済みであり、技術的前提・要求上の未決事項は **0 件** である。したがって先行調査 WP は設けず、`implement` 工程開始と同時に Wave 1（`WP-1A`）へ着手できる。

### 1.3 ボトムアップ閉鎖による 4-Wave（9 WP）設計と `dart analyze` 閉鎖順序

`BackgroundJobStore` の `schemaVersion: 2` 汎用化（`[D-2501]`）および `ServiceHostRuntime.jobScheduler` → `backgroundJobs` 置換（`[D-2503]`）は、一時的な二重型や使い捨て互換ブリッジを作らず、**Dart Pub Workspaces の依存グラフ（`domain → drivers → runtime → Ring 1 → acp`）に沿った厳密なボトムアップ順**で各パッケージのコンパイル・解析を段階的に確実に閉じる。

> **移設元ファイルの削除タイミングと保全方針**:
> `agent_domain`（1 件）・`agent_drivers`（7 件＋`jj_workspace_ops.dart` 2 メソッド）・`agent_runtime`（6 件＋`growth/` ディレクトリ＋`agent_prompts.dart` 1 定数）の旧成長コードは、`BackgroundJobStore` v2 化・`BackgroundJobEngine` 新設と同じ Wave 1（`WP-1A` → `WP-1B`）でコアから撤去する。撤去された元の実装・テストはすべて基準コミット **`git show 63c66d6:<path>`** に完全保全されており、Wave 2（`WP-2B`）が `63c66d6` を入力正本として `packages/agent_growth/` へ移設・変換する。`agent_acp/lib/src/server/growth_skills_rpc_handlers.dart` の削除と `skills_rpc_handlers.dart` 分離は Wave 3（`WP-3A`）で実施する。

| Gate / WP 完了時点 | 登録パッケージ数 | `dart analyze` = 0 閉鎖済みパッケージ | 未閉鎖（次 Wave で閉鎖） | コア固定 syscall / Ring 0 差分 |
| :--- | :---: | :--- | :--- | :---: |
| **WP-1A 完了時** | 10 | `agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`（4 pkg） | `agent_runtime`（WP-1B）, `agent_kanban`（WP-2A）, `agent_acp`（WP-3A） | `45` / 0 行 |
| **Gate G1（Wave 1: `WP-1B` 完了時）** | 10 | **コア 5 pkg 完了** ＋ `agent_shared_board`, `agent_observer`, `agent_workbench`（8/10 pkg） | `agent_kanban`（WP-2A）, `agent_acp`（WP-3A） | `45` / 0 行 |
| **Gate G2（Wave 2: `WP-2A` ∥ `WP-2B` 合流時）** | **11** | コア 5 pkg ＋ **全 4 Ring 1 pkg**（`kanban`, `shared_board`, `observer`, `growth`）＋ `agent_workbench`（10/11 pkg） | `agent_acp`（WP-3A のみ） | `45` / 0 行 |
| **Gate G3（Wave 3 前半: `WP-3A` 完了時）** | **11** | **ワークスペース全 11 パッケージ（ルート `dart analyze` エラー・警告 0 件）** | **なし（全 pkg 閉鎖完了）** | `45` / 0 行 |
| **Gate G4（Wave 3 後半: `WP-3B` ∥ `WP-3C` 合流時）** | **11** | **ワークスペース全 11 パッケージ = 0** ＋ `E3-1/3/4/6/7` ＆ Workbench 非マウント耐性テスト完了 | **なし** | `45` / 0 行 |
| **Wave 4（`WP-4A` → `WP-4B` 完了時）** | **11** | **全 11 pkg `mise run check` = 0** ＋ 3 AOT `.exe` ＋ クリーン `PATH` 観測 ＋ As-Built 5 文書同期完了 | **なし（独立受入へ引渡）** | `45` / 0 行 |

> **設計判断規則および受け入れ判定との分離**:
> 優先順位・ジョブ所有権・副作用境界・`v1 -> v2` 後方互換・状態失効の判断規則は [40_specification.md](./40_specification.md) §4 および各 `42_spec_*.md`（`[D-2501]`〜`[D-2515]`）を唯一の正本とし、WP 本文では独自表現へ書き換えない。**WP の完了確認は作業結果の確認であり、REQ の `pass` 判定を代行しない。** 全 WP 完了後、独立した `fm-dev-acceptance` が別工程で最終判定を行う（§7）。

---

## 2. WP 一覧サマリ表

| WP | 担当役 | 目的・対応REQ・設計ID | 排他編集対象箇所（Ring 0 編集禁止） | 成果・完了条件 | 依存・統合・自己確認コマンド |
| :--- | :---: | :--- | :--- | :--- | :--- |
| **WP-1A** | `fm-dev-develop` | `agent_domain` ＆ `agent_drivers` の汎用ジョブストア（`schemaVersion: 2` + `v1` 互換）・成長 8 ファイル移設削除・コアスキル残留整理<br/>対応: `REQ-01`, `REQ-03`, `REQ-06`<br/>設計: `[D-2501]`, `[D-2507]` | `packages/agent_domain/{lib,test}/**`、`packages/agent_drivers/{lib,test}/**`（`pubspec.yaml` / `pubspec.lock` は編集禁止） | `BackgroundJobStore` v2+v1 互換、成長 8 ファイル＆2 テスト撤去、`jj_workspace_ops.dart` 整理、コア 4 パッケージ `analyze` = 0 ＆ `domain`/`drivers` テスト全件合格 | 依存: なし（即時開始可・直列）<br/>確認: `dart analyze packages/agent_wire packages/agent_kernel packages/agent_domain packages/agent_drivers`、`dart test packages/agent_domain/test packages/agent_drivers/test` |
| **WP-1B** | `fm-dev-develop` | `agent_runtime` の `BackgroundJobEngine` / `ScopedBackgroundJobPort`・`TurnTrajectoryCollector`・`ServiceHostRuntime.backgroundJobs`・コア `kernel.*` 配信化・成長 6 ファイル削除＆テスト追従<br/>対応: `REQ-01`, `REQ-02`, `REQ-03`, `REQ-06`<br/>設計: `[D-2502]`, `[D-2503]`, `[D-2504]`, `[D-2506]`, `[D-2507]` | `packages/agent_runtime/{lib,test}/**`（`pubspec.yaml` / `pubspec.lock` は編集禁止） | 汎用ジョブ基盤・`TurnTrajectoryCollector`・`kernel.*` 配信・成長 6 ファイル＋`growth/` 撤去・新規 `background_job_engine_test`＋既存 9 テスト追従、8/10 pkg `analyze` = 0 ＆ コア＋`shared_board`/`observer` テスト全件合格 | 依存: `WP-1A`（直列）<br/>統合: **Gate G1**<br/>確認: `dart analyze packages/agent_wire packages/agent_kernel packages/agent_domain packages/agent_drivers packages/agent_runtime packages/agent_shared_board packages/agent_observer packages/agent_workbench`、`dart test packages/agent_runtime/test` |
| **WP-2A** | `fm-dev-develop` | `packages/agent_kanban` の `BackgroundJobScheduler` 完全撤去・`kanban.learning_confirmed` 配信疎結合化・既存 10 テスト＆`SystemServiceHost` モック 2 箇所追従<br/>対応: `REQ-01`, `REQ-02`<br/>設計: `[D-2503]`, `[D-2505]` | `packages/agent_kanban/{lib,test}/**` のみ（`pubspec.*`・他パッケージ編集禁止、`dart pub get` 実行禁止） | `BoardLearningHooks` / `BoardCoordinator` / `KanbanSystemService` の `BackgroundJobScheduler` 参照 0 件、`kanban.learning_confirmed` 配信、`growth` 非マウント単独成立、10 テスト全件合格 | 依存: Gate G1（`WP-2B` と排他並列可・直列実行も可）<br/>統合: **Gate G2**<br/>確認: `dart analyze packages/agent_kanban`、`dart test packages/agent_kanban/test` |
| **WP-2B** | `fm-dev-develop` | 11 パッケージ目 `packages/agent_growth` 新設・ルート `pubspec.yaml` / `mise.toml` 登録・`git 63c66d6` から全 16 成長モジュール移設・`GrowthSystemService`（`hidden` / 0 コマンド）・`GrowthCoordinator`・5 RPC・移設＆新規テスト<br/>対応: `REQ-03`, `REQ-04`, `REQ-06`, `REQ-07`<br/>設計: `[D-2506]`〜`[D-2510]`, `[D-2514]` | `packages/agent_growth/**`（新規）、ルート `pubspec.yaml`、`pubspec.lock`、`mise.toml` のみ（**Wave 2 における `dart pub get` 独占所有**） | 11 pkg 登録・`dart pub get` 成功、他 Ring 1 依存 0 件（`dev_dependencies` 含む）、自律成長全仕様維持、`packages/agent_growth` `analyze` = 0 ＆ テスト 6 本全件合格 | 依存: Gate G1（`WP-2A` と排他並列可・直列実行も可）<br/>統合: **Gate G2**<br/>確認: `dart pub get`、`dart analyze packages/agent_growth`、`dart test packages/agent_growth/test` |
| **WP-3A** | `fm-dev-develop` | `packages/agent_acp` Composition Root 統合（`BackgroundJobEngine`・`_ScopedSystemServiceHost`・`GrowthSystemService` マウント・`skills_list` 分離・`kernel.session.{rollback_completed,persona_bootstrapped}`・3 段階プロファイル `core`/`coding`/`full`・`context inspect`）・結合＆既存 7 テスト追従<br/>対応: `REQ-01`〜`REQ-05`, `REQ-07`<br/>設計: `[D-2503]`, `[D-2504]`, `[D-2505]`, `[D-2510]`, `[D-2511]`, `[D-2512]`, `[D-2514]` | `packages/agent_acp/pubspec.yaml`、`pubspec.lock`、`packages/agent_acp/lib/**`、`packages/agent_acp/test/**`（`stage3_architecture_and_purity_test.dart` 除く） | `dart pub get` 成功、**ワークスペース全 11 pkg `dart analyze` = 0**、60 RPC 維持、非マウント `-32601` ＆ 裏側 LLM 0 回、`kanban`⇄`growth` 実結合テスト＋既存追従 7 本全件合格 | 依存: Gate G2（直列単独・`dart pub get` 独占）<br/>統合: **Gate G3**<br/>確認: `dart pub get`、`dart analyze`（全 11 pkg）、`dart test packages/agent_acp/test/growth_service_integration_test.dart packages/agent_acp/test/kanban_growth_eventbus_integration_test.dart ...` |
| **WP-3B** | `fm-dev-develop` | `stage3_architecture_and_purity_test.dart` の 11 パッケージ対応拡張（`E3-1` / `E3-3` / `E3-4` / `E3-6` 4 Ring 1 相互 import 0 件＆成長シンボルゼロ / `E3-7` `GrowthSystemService` / クリーン `PATH` 成長ケース）<br/>対応: `REQ-06`<br/>設計: `[D-2513]` | `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` のみ | `E3-1`, `E3-3`, `E3-4`, `E3-6`, `E3-7` 拡張実装完了、`dart analyze` = 0、静的アーキテクチャ検査グループ合格（`.exe` 依存グループは `WP-4A` 先行ビルド後に全件実行） | 依存: Gate G3（`WP-3C` と排他並列可）<br/>統合: **Gate G4**<br/>確認: `dart analyze packages/agent_acp/test/stage3_architecture_and_purity_test.dart`、静的 `E3-*` 実行 |
| **WP-3C** | `fm-dev-develop` | Pure-Wire `agent_workbench` の `growth` 非マウント（`-32601` 返却）時 `/api/state` 正常取得テスト追加＆既存成長ルート回帰確認<br/>対応: `REQ-04`<br/>設計: `[D-2510]` | `packages/agent_workbench/test/growth_unmounted_workbench_test.dart`（新規）のみ（`lib/**` は既存 `-32601` フォールバック維持のため原則無変更） | `growth` 5 RPC が `-32601` を返す mock デーモン環境で `/api/state` がエラーなく成立、既存 Workbench 成長ルート回帰全件合格 | 依存: Gate G3（`WP-3B` と排他並列可）<br/>統合: **Gate G4**<br/>確認: `dart analyze packages/agent_workbench`、`dart test packages/agent_workbench/test` |
| **WP-4A** | `fm-dev-tester` | Windows 単体 AOT 3 `.exe` 再ビルド・`stage3_*` 全件・`mise run check`（11 pkg）・SDK 除外クリーン `PATH` 起動観測・Ring 0 差分 0 最終確認<br/>対応: `REQ-04`, `REQ-05`, `REQ-06`, `REQ-07`<br/>設計: `[D-2512]`, `[D-2513]`, `[D-2514]` | ビルド生成物 `build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe` のみ（**全ソース編集禁止**） | **`mise run build` → `stage3_*` → `mise run check` → クリーン `PATH` 実観測 → `git diff 63c66d6 -- packages/agent_kernel/` 空確認** の 5 段階すべてエラー 0 件・3 `.exe` SHA-256 記録 | 依存: Gate G4（直列）<br/>後続: `WP-4B`<br/>確認: 5 段階コマンド全件合格（`E1`, `E2`） |
| **WP-4B** | `fm-dev-release` | As-Built 現行文書 5 本（`docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md`）同期<br/>対応: `REQ-08`<br/>設計: `[D-2515]` | `docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md` のみ（**`packages/**`・`build/*.exe` 編集禁止**） | 11 pkg・コア 45 syscall・60 RPC・`packages/agent_growth`・汎用 Job Port・`SystemEventBus` 疎結合・確定プロファイル（`core`/`coding`/`full`）・Step 1〜4 完了状態を実装＆実出力と矛盾なく同期 | 依存: `WP-4A`（直列）<br/>後続: 独立 `fm-dev-acceptance` 工程（§7）<br/>確認: 実装・CLI 出力突合（`E3`）、`git status --porcelain packages/ build/` 空確認 |

---

## 3. Wave 依存関係 DAG・排他ファイル所有権・横断影響マップ

### 3.1 Wave / WP 依存関係 DAG

```mermaid
flowchart TD
  subgraph Wave1["Wave 1: コア汎用ジョブ基盤・観測型分離・kernel.* 配信化 (直列・10 pkg→8 pkg 閉鎖)"]
    WP1A["WP-1A: agent_domain & agent_drivers 汎用 BackgroundJobStore v2+v1互換 + 成長8ファイル撤去 (D-2501, D-2507)"]
    WP1B["WP-1B: agent_runtime BackgroundJobEngine + TurnTrajectoryCollector + kernel.* 配信 + 成長6ファイル撤去 (D-2502..D-2504, D-2506, D-2507)"]
    G1["Gate G1: Lv.2 implement 確認 (コア5+shared_board+observer+workbench=8 pkg analyze=0 & test合格, Ring 0 差分 0)"]
  end

  subgraph Wave2["Wave 2: Ring 1 疎結合化 & agent_growth 新設 (排他並列可・11 pkg 化→10 pkg 閉鎖)"]
    WP2A["WP-2A: agent_kanban 疎結合化 (kanban.learning_confirmed) + 全10テスト追従 (D-2503, D-2505)"]
    WP2B["WP-2B: packages/agent_growth 新設 + pubspec/mise + 全16モジュール移設 + 6テスト (D-2506..D-2510, D-2514)"]
    G2["Gate G2: Lv.2 implement 合流確認 (交差∅, acp以外10/11 pkg analyze=0 & test合格, Ring 0 差分 0)"]
  end

  subgraph Wave3["Wave 3: agent_acp 統合配線 (全11 pkg 閉鎖) → 境界検査 & Workbench 耐性テスト"]
    WP3A["WP-3A: agent_acp Composition Root + skills_list分離 + 3段階プロファイル + 結合/追従テスト (D-2503..D-2505, D-2510..D-2512, D-2514)"]
    G3["Gate G3: Lv.2 implement 確認 (全11 pkg ルート dart analyze=0, 60 RPC, kanban⇄growth結合合格, Ring 0 差分 0)"]
    WP3B["WP-3B: stage3_architecture_and_purity_test.dart 11 pkg E3-1/3/4/6/7 拡張 (D-2513)"]
    WP3C["WP-3C: agent_workbench growth 非マウント -32601 時 /api/state 耐性テスト (D-2510)"]
    G4["Gate G4: Lv.2 implement 合流確認 (交差∅, 全11 pkg analyze=0, 静的E3合格, workbench test合格)"]
  end

  subgraph Wave4["Wave 4: 3 AOT ビルド・全体検証・クリーン PATH 観測 → As-Built 文書同期"]
    WP4A["WP-4A (fm-dev-tester): mise run build → stage3 → mise run check → クリーンPATH観測 → Ring 0 差分 0 (D-2512..D-2514)"]
    WP4B["WP-4B (fm-dev-release): docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md 同期 (D-2515)"]
  end

  ACC["別工程: 独立受け入れ判定 (fm-dev-acceptance) — REQ-01..REQ-08 合否確定"]

  WP1A --> WP1B
  WP1B --> G1
  G1 --> WP2A
  G1 --> WP2B
  WP2A --> G2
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

### 3.2 共有作業ツリーにおける排他ファイル所有権マトリクス

`workflow-contract.md` に従い、共有作業ツリー上での同一ファイル同時編集および `pubspec.lock` 競合を禁止する。なお、本計画は並列実行数に依存せず、並列可能フェーズを直列実行しても同一の成果と確認条件が得られる。

| 実行フェーズ | 実行形態・対象 WP | 厳密な書き込み・削除許可範囲（禁止範囲含む） | 集合交差・競合不在証明 | 統合ゲート担当役・合流確認 |
| :--- | :--- | :--- | :--- | :--- |
| **Wave 1 前半** | 直列単独: `WP-1A` | `packages/agent_domain/{lib,test}/**`（`pubspec.yaml` の説明文調整含む場合も依存変更なし）、`packages/agent_drivers/{lib,test}/**`<br/>（**禁止**: `packages/agent_kernel/**`、ルート `pubspec.*`、`mise.toml`、他パッケージ全般） | 単独稼働（同時 worker なし） | Lv.2 `implement` leader が `WP-1A` の 4 pkg `analyze` = 0・`domain`/`drivers` テスト合格・Ring 0 差分 0 を照合し `WP-1B` へ |
| **Wave 1 後半** | 直列単独: `WP-1B` | `packages/agent_runtime/{lib,test}/**`<br/>（**禁止**: `packages/agent_kernel/**`、ルート `pubspec.*`、`mise.toml`、他パッケージ全般） | 単独稼働（同時 worker なし） | **Lv.2 `implement` leader（Gate G1）**: Ring 0 差分 0・コア 5＋`shared_board`＋`observer`＋`workbench`（8/10 pkg）の `analyze` = 0 と `runtime`/`shared_board`/`observer` テスト合格を確認し Wave 2 へ |
| **Wave 2（並列可）** | **共有作業ツリー並列可**:<br/>`WP-2A` ∥ `WP-2B`<br/>（※ Windows 上の `.dart_tool/package_config.json` 同時読取を避ける場合は `WP-2B` → `WP-2A` の直列も可） | - **`WP-2A`**: `packages/agent_kanban/{lib,test}/**` のみ（`pubspec.*` 編集・`dart pub get` 禁止）<br/>- **`WP-2B`**: `packages/agent_growth/**`（新規）、ルート `pubspec.yaml`、`pubspec.lock`、`mise.toml` のみ（**`dart pub get` 独占**）<br/>（**共通禁止**: `packages/agent_kernel/**`、`packages/agent_domain/**`、`packages/agent_drivers/**`、`packages/agent_runtime/**`、`packages/agent_acp/**`、`packages/agent_workbench/**`） | **$\text{Files}(\text{WP-2A}) \cap \text{Files}(\text{WP-2B}) = \emptyset$**<br/>`pubspec.yaml` / `pubspec.lock` / `dart pub get` は `WP-2B` 独占（※ 並列実行時に `WP-2A` の `dart` コマンドが `WP-2B` の `dart pub get` による `.dart_tool/package_config.json` 書換と衝突した場合は、`WP-2B` の `dart pub get` 完了後に `WP-2A` テストを再実行する） | **Lv.2 `implement` leader（Gate G2）**: `git status` で変更集合が許可範囲内かつ交差 `∅` であることを照合し、`agent_acp` 以外 10/11 pkg の `analyze` = 0 と `kanban`/`growth` テスト合格を確認して `WP-3A` へ |
| **Wave 3 前半** | 直列単独: `WP-3A` | `packages/agent_acp/pubspec.yaml`、`pubspec.lock`、`packages/agent_acp/lib/**`、`packages/agent_acp/test/**`（**除外**: `stage3_architecture_and_purity_test.dart`）<br/>（**禁止**: `packages/agent_kernel/**`、他 10 パッケージ全般、`stage3_architecture_and_purity_test.dart`） | 単独稼働（`dart pub get` を安全に直列実施） | **Lv.2 `implement` leader（Gate G3）**: Ring 0 差分 0・**ルート `dart analyze` 全 11 pkg エラー・警告 0 件**・60 RPC ＆ `growth_service_integration` / `kanban_growth_eventbus_integration` / 追従 7 テスト全件合格を確認して Wave 3 後半へ |
| **Wave 3 後半（並列可）** | **共有作業ツリー並列可**:<br/>`WP-3B` ∥ `WP-3C` | - **`WP-3B`**: `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` のみ<br/>- **`WP-3C`**: `packages/agent_workbench/test/growth_unmounted_workbench_test.dart`（新規）のみ<br/>（**共通禁止**: `packages/agent_kernel/**`、全 `pubspec.*`、`mise.toml`、`build/*`、全 `lib/**`） | **$\text{Files}(\text{WP-3B}) \cap \text{Files}(\text{WP-3C}) = \emptyset$（重複 0 件）** | **Lv.2 `implement` leader（Gate G4）**: 変更ファイル交差 `∅`・全 11 pkg `dart analyze` = 0・`agent_workbench/test` 合格・`stage3_*` 静的 `E3-*` 合格を確認して Wave 4 へ |
| **Wave 4 前半** | 直列単独: `WP-4A` | `build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe`（再生成のみ。<br/>**禁止**: `packages/**`・`docs/**`・`pubspec.*`・`mise.toml` を含む全ソース・文書ファイル） | 単独稼働（3 `.exe` ビルド・全検査・クリーン `PATH` 観測） | **Lv.2 `implement` leader**: 5 段階すべてエラー 0 件・新 `.exe` サイズ＆SHA-256・Ring 0 差分 0 行を確認して `WP-4B` へ |
| **Wave 4 後半** | 直列単独: `WP-4B` | `docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md` のみ<br/>（**禁止**: `packages/**`、`build/*.exe`） | 単独稼働（`WP-4A` 証跡の有効性を 100% 保持） | **Lv.2 `implement` leader**: `git status --porcelain packages/ build/` 空を確認し、`env_manifest.md` と `90_status.md` を更新して独立 `fm-dev-acceptance` 工程へ引き渡す |

### 3.3 `SystemServiceHost` / `ServiceHostRuntime` 実装 4 ファイル（5 クラス）追従表

基準版 `63c66d6` に対する `git grep` で検出した全実装箇所（[42_spec_generic_jobs_and_eventbus.md](./42_spec_generic_jobs_and_eventbus.md) `[D-2503]` 照合済み）：

| パッケージ | ファイルパス | クラス名 | 追従担当 WP | 変更内容 |
| :--- | :--- | :--- | :---: | :--- |
| `agent_runtime` | `packages/agent_runtime/test/service_registry_validation_test.dart` | `_FullStubSystemServiceHost`（L800） | **`WP-1B`** | `jobScheduler` → `backgroundJobs`（`BackgroundJobEngine().scopeFor('test')`）へ置換（L755 の `ServiceHostCore, ServiceHostWorkspace` 実装は変更不要） |
| `agent_kanban` | `packages/agent_kanban/test/kanban_system_event_bus_test.dart` | `_CapturingSystemServiceHost` | **`WP-2A`** | `jobScheduler` → `backgroundJobs`（`BackgroundJobEngine().scopeFor('kanban')`）へ置換 |
| `agent_kanban` | `packages/agent_kanban/test/kanban_system_service_lifecycle_test.dart` | `_MockSystemServiceHost` | **`WP-2A`** | 同上 |
| `agent_acp` | `packages/agent_acp/lib/src/acp_server.dart` | `AcpServer`, `_ScopedSystemServiceHost` | **`WP-3A`** | `AcpServer` は `_hostJobPort = _container.backgroundJobEngine.scopeFor('acp_host')`、`_ScopedSystemServiceHost` は各サービスの `ScopedBackgroundJobPort` を返す |
| `agent_observer` / `agent_shared_board` | `observer_system_service_test.dart`, `shared_board_system_service_test.dart` | `_MinimalCoreHost`, `_MinimalSharedBoardHost` | **変更不要** | `ServiceHostCore` / `ServiceHostWorkspace` のみ実装のため無影響 |

### 3.4 既存テスト追従・移設総網羅表（実コード照合済み）

| パッケージ | 対象テストファイル | 扱い | 担当 WP |
| :--- | :--- | :--- | :---: |
| `agent_domain` | `test/domain_contracts_test.dart` | `SkillMaturityEvaluator` ケース除去 → `agent_growth/test/` へ移設 | `WP-1A` → `WP-2B` |
| `agent_drivers` | `test/session_snapshot_and_job_store_test.dart` | `schemaVersion: 2` 汎用＋`v1` ロスレス互換・破損 JSON テストへ刷新 | `WP-1A` |
| `agent_drivers` | `test/jj_lock_registry_and_workspace_naming_test.dart` | `retroWorkspace*` ケース除去 → `agent_growth/test/` へ移設 | `WP-1A` → `WP-2B` |
| `agent_drivers` | `test/five_tier_skills_and_snapshot_test.dart` | `SkillTelemetryUpdater` ケース（L431〜501）除去 → `agent_growth/test/` へ移設（`BootstrapCommitDriver` は残留） | `WP-1A` → `WP-2B` |
| `agent_drivers` | `test/exec_and_mem_pagein_splits_test.dart` | `SkillMutationValidator` ケース（L258〜298）除去 → `agent_growth/test/skill_mutation_validator_test.dart` へ移設（`SessionSnapshotRedactor` 等は残留） | `WP-1A` → `WP-2B` |
| `agent_drivers` | `test/growth_revert_and_promote_driver_test.dart`, `test/skill_mutation_validator_test.dart` | 削除 → `63c66d6` から `packages/agent_growth/test/` へ移設 | `WP-1A` → `WP-2B` |
| `agent_runtime` | `test/background_job_engine_test.dart`（新規）, `test/event_bus_core_publishers_test.dart`（拡張）, `test/service_registry_validation_test.dart` | 汎用ジョブ基盤・`kernel.*` 新規配信・`backgroundJobs` モック追従 | `WP-1B` |
| `agent_runtime` | `test/{actor_session_and_resume,actor_session_chat_reset,group_chat_and_rebind,group_chat_image_and_mixed_vision,image_mem_pagein_reprojection,runtime_execution_splits}_test.dart`（6 本） | `BackgroundJobScheduler` 引数を `SystemEventBus` / `BackgroundJobEngine`（または省略）へ置換 | `WP-1B` |
| `agent_runtime` | `test/reasoning_effort_runtime_integration_test.dart` | `BackgroundJobScheduler` 引数置換に加え、L635〜699 の `RetrospectiveRunner`（`preferredReasoningEffort`）ケースを除去 → `agent_growth/test/retrospective_runner_and_maturity_test.dart` へ移設 | `WP-1B` → `WP-2B` |
| `agent_runtime` | `test/shared_board_and_growth_status_test.dart` | `growth_status` グループ除去 → `agent_growth/test/growth_status_inspector_test.dart` へ移設（`shared_board` は残留） | `WP-1B` → `WP-2B` |
| `agent_runtime` | `test/retrospective_runner_and_maturity_test.dart`, `test/background_job_queue_and_distiller_test.dart` | 削除 → `63c66d6` から `packages/agent_growth/test/` へ移設 | `WP-1B` → `WP-2B` |
| `agent_kanban` | `test/{board_card_dependencies,board_dispatch_and_ready_recovery,board_persistence_and_restore,board_step_limit_resume_and_auto_review,kanban_reasoning_effort,kanban_system_event_bus,kanban_system_service_lifecycle,persona_syscalls_and_event_bus,task_bound_turn_runner,two_tier_quota_and_uncached_tokens}_test.dart`（全 10 本） | `BackgroundJobScheduler` / `BackgroundJobRecord` 参照撤去、`onLearningEvent`・`kanban.learning_confirmed`・`backgroundJobs` モック・`growth` 非マウント単独成立検証へ更新 | `WP-2A` |
| `agent_growth` | `test/{growth_revert_and_promote_driver,skill_mutation_validator,retrospective_runner_and_maturity,background_job_queue_and_distiller,growth_status_inspector,growth_system_service}_test.dart`（6 本） | 移設 5 本（`exec_and_mem_pagein_splits_test.dart` L258〜298 の `SkillMutationValidator` および `reasoning_effort_runtime_integration_test.dart` L635〜699 の `RetrospectiveRunner` `preferredReasoningEffort` 移設ケースを含む）＋新規 `growth_system_service_test.dart`（`kanban.learning_confirmed` 疑似バス購読含む・`agent_kanban` 依存 0 維持） | `WP-2B` |
| `agent_acp` | `test/{service_profile_resolver,four_config_matrix,context_inspect_tokens,acp_profiles_skills_and_actor_server,acp_renewal_rpc,observer_integration,no_kanban_mount_and_mock_service}_test.dart`（7 本追従）＋`test/{growth_service_integration,kanban_growth_eventbus_integration}_test.dart`（2 本新規） | 3 段階プロファイル（`B-1` 案 2）・`growth` 既定マウント期待値（`observer_integration` L364、`no_kanban_mount` L470 含む）・60 RPC・`-32601` ＆ 裏側推論 0 回・実 `KanbanSystemService` ⇄ 実 `GrowthSystemService` 結合テスト（※ `E3-6` Check 4 遵守のため `agent_acp/test/` へ配置） | `WP-3A` |
| `agent_acp` | `test/stage3_architecture_and_purity_test.dart` | `E3-1`（11 pkg）・`E3-3`・`E3-4`・`E3-6`（4 Ring 1 相互 0 ＆ 成長禁止シンボル）・`E3-7`（`GrowthSystemService`）・クリーン `PATH` 成長ケース拡張 | `WP-3B` |
| `agent_workbench` | `test/growth_unmounted_workbench_test.dart`（新規）＋既存 Workbench 成長ルート回帰 | `growth` 5 RPC `-32601` 時の `/api/state` 正常取得確認 | `WP-3C` |

> [!IMPORTANT]
> **`kanban_growth_eventbus_integration_test.dart` の配置判断（`E3-6` Check 4 整合）**:
> `stage3_architecture_and_purity_test.dart` L758〜768 の `E3-6` Check 4 は、4 Ring 1 パッケージの `pubspec.yaml` 全体（`dev_dependencies` 含む）に対して他 Ring 1 パッケージ名の記載を禁止している。そのため、実 `KanbanSystemService` と実 `GrowthSystemService` を同時に import する結合テスト `kanban_growth_eventbus_integration_test.dart` は Composition Root である **`packages/agent_acp/test/`（`WP-3A`）** に配置し、`packages/agent_growth/test/growth_system_service_test.dart`（`WP-2B`）では `SystemEventBus.scopeFor('kanban')` 経由の契約テストを行うことで `E3-6` Check 4 違反を構造的に回避する。

---

## 4. 要件（`REQ-01`〜`REQ-08`）および設計 ID（`D-2501`〜`D-2515`）トレーサビリティ表

### 4.1 要求（`REQ-01`〜`REQ-08`）→ 担当 WP マッピング（`90_status.md` 転記用）

| REQ ID | 要件要約（正本: `30_requirement.md`） | 対象設計 ID（正本: `40_specification.md`） | 担当 WP | 主な証跡区分 |
| :--- | :--- | :--- | :--- | :---: |
| **`REQ-01`** | 永続バックグラウンドジョブ実行ポート汎用化（汎用記述子・`schemaVersion: 1` 互換・FIFO・復旧・アイドル遅延・`dispose()` `pending` 復帰・未登録ジョブ保護・`ServiceHostRuntime` 整理） | `D-2501, D-2502, D-2503` | `WP-1A, WP-1B, WP-2A, WP-3A` | `E1`, `E3` |
| **`REQ-02`** | コアセッション・`/rollback`・`agent_kanban`（`BoardLearningHooks`）の `SystemEventBus`（Plane 3）疎結合化と `growth` 非マウント単独成立 | `D-2504, D-2505, D-2506` | `WP-1B, WP-2A, WP-3A` | `E1`, `E3` |
| **`REQ-03`** | `packages/agent_growth`（`GrowthSystemService` `hidden`・LLM ツール 0 件）新設と既存自律成長仕様 100% 維持、コア基本スキル機能残留 | `D-2506, D-2507, D-2508, D-2509, D-2511` | `WP-1A, WP-1B, WP-2B, WP-3A` | `E1`, `E3` |
| **`REQ-04`** | 成長 5 RPC・`growth_event`・CLI `/growth` `/reflect`・Pure-Wire Web Workbench 互換（フル 60 RPC・`skills_list` コア常設）と `growth` 非マウント時 `-32601` Fail-Closed ＆ 裏側 LLM 推論 0 回 | `D-2508, D-2510, D-2511` | `WP-2B, WP-3A, WP-3C, WP-4A` | `E1`, `E2` |
| **`REQ-05`** | 1-exe 起動プロファイル（`core = {}` / `coding = {'kanban', 'shared_board', 'observer'}` / `full = {'kanban', 'shared_board', 'observer', 'growth'}` の 3 段階切替）および `--enable/disable-service growth` 構成マトリクス・`context inspect` トークン増分 0 | `D-2512` | `WP-3A, WP-4A` | `E1`, `E2` |
| **`REQ-06`** | Ring 0（`packages/agent_kernel/`）差分 0 行・コア 45 syscall 不変・`E3-1`（11 pkg）/ `E3-6`（コア 5＋Workbench 非依存＆4 Ring 1 相互 import 0 件）/ `E3-7`（`GrowthSystemService` Manifest 契約）拡張 | `D-2506, D-2513` | `WP-1A, WP-1B, WP-2B, WP-3B, WP-4A` | `E1`, `E3` |
| **`REQ-07`** | Windows 単体 AOT 3 `.exe` 再ビルド（`mise run build` / `mise run check`）と SDK 除外クリーン `PATH` 検証 | `D-2514` | `WP-2B, WP-3A, WP-4A` | `E1`, `E2` |
| **`REQ-08`** | As-Built 文書同期（`docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md`） | `D-2515` | `WP-4B` | `E3` |

### 4.2 設計 ID（`D-2501`〜`D-2515`）逆引き確認（漏れゼロ）

| 設計 ID | 担当 WP | 設計 ID | 担当 WP | 設計 ID | 担当 WP |
| :---: | :--- | :---: | :--- | :---: | :--- |
| `D-2501` | `WP-1A` | `D-2506` | `WP-1B, WP-2B` | `D-2511` | `WP-3A` |
| `D-2502` | `WP-1B` | `D-2507` | `WP-1A, WP-1B, WP-2B` | `D-2512` | `WP-3A, WP-4A` |
| `D-2503` | `WP-1B, WP-2A, WP-3A` | `D-2508` | `WP-2B` | `D-2513` | `WP-3B, WP-4A` |
| `D-2504` | `WP-1B, WP-3A` | `D-2509` | `WP-2B` | `D-2514` | `WP-2B, WP-3A, WP-4A` |
| `D-2505` | `WP-2A, WP-3A` | `D-2510` | `WP-2B, WP-3A, WP-3C` | `D-2515` | `WP-4B` |

---

## 5. 各ワークパッケージ詳細定義

### WP-1A: `agent_domain` ＆ `agent_drivers` 汎用ジョブストア（v2 + v1 互換）と成長ファイル移設削除

- **WP-ID / 目的 / 対応REQ・設計ID**: `WP-1A`（担当役: `fm-dev-develop`） / `BackgroundJobStore` を汎用記述子（`schemaVersion: 2` + `schemaVersion: 1` ロスレス互換）へ刷新し、`agent_domain`・`agent_drivers` から移設対象 8 ファイルと `retroWorkspace*` を撤去してコア 4 パッケージをコンパイル・テスト閉鎖する / `REQ-01`, `REQ-03`, `REQ-06` / `[D-2501]`, `[D-2507]`
- **必要な入力・参照版**: 基準ソース版 `63c66d6`、[40_specification.md](./40_specification.md) §4、[42_spec_generic_jobs_and_eventbus.md](./42_spec_generic_jobs_and_eventbus.md) `[D-2501]`、[42_spec_agent_growth_service.md](./42_spec_agent_growth_service.md) `[D-2507]`
- **変更する範囲と維持する振る舞い**:
  - **削除（移設元・`git 63c66d6` に保全）**:
    - `packages/agent_domain/lib/src/skill_maturity_evaluator.dart`
    - `packages/agent_drivers/lib/src/skills/{skill_mutation_driver,skill_mutation_syscalls,skill_mutation_validator,skill_memory_ops,skill_telemetry_updater,growth_revert_driver,shared_skill_promoter}.dart`（7 件）
    - `packages/agent_drivers/test/{growth_revert_and_promote_driver,skill_mutation_validator}_test.dart`（2 件）
  - **編集**:
    - `packages/agent_domain/lib/agent_domain.dart`（`skill_maturity_evaluator.dart` export 削除）、`packages/agent_domain/test/domain_contracts_test.dart`（`SkillMaturityEvaluator` テスト除去）
    - `packages/agent_drivers/lib/src/jobs/background_job_store.dart`（`[D-2501]` 準拠：`BackgroundJobKind` / `BackgroundJobResult` 削除、`schemaVersion: 2` 汎用 `BackgroundJobRecord` + `schemaVersion: 1` ロスレス読込、`listAll(serviceId:, scopeKey:, status:)`、原子書込維持）
    - `packages/agent_drivers/lib/src/jj/jj_workspace_ops.dart`（`retroWorkspaceName`, `retroWorkspaceRoot` 撤去、`sanitizeIdToken` 公開維持）
    - `packages/agent_drivers/lib/skill_drivers.dart`（成長 7 export 削除、コア基本スキル 4 ファイル残留維持）、`packages/agent_drivers/lib/agent_drivers.dart`（`CasFileEditor`, `SkillFrontmatterCodec`, `BackgroundJobStore` 継続 export 確認）
    - `packages/agent_drivers/test/{session_snapshot_and_job_store,jj_lock_registry_and_workspace_naming,five_tier_skills_and_snapshot,exec_and_mem_pagein_splits}_test.dart`（`exec_and_mem_pagein_splits_test.dart` は L258〜298 の `SkillMutationValidator` ケースを除去し、`SessionSnapshotRedactor` 等を残留）
  - **編集禁止**: **`packages/agent_kernel/**`（Ring 0 差分 0 行）**、ルート `pubspec.yaml`、`pubspec.lock`、`mise.toml`、`agent_runtime` 以降の全パッケージ
  - **維持する振る舞い**: `SkillDirectoryLoader`, `SkillFrontmatterCodec`, `SkillSyscallDriver`（`sys_skill_list`/`sys_skill_read`）, `BootstrapCommitDriver`（`sys_persona_bootstrap_commit`）, `BackgroundJobStore` の原子書込（`*.tmp.*` + `flush` + `rename`）および既存 `schemaVersion: 1` ファイルのロスレス読込。
- **作る成果**:
  1. `[D-2501]` に完全準拠した `background_job_store.dart` と `session_snapshot_and_job_store_test.dart`（v2 ラウンドトリップ・v1 互換読込・破損 JSON 耐性・`serviceId`/`scopeKey` フィルタ）。
  2. 成長固有シンボル・ファイルが 0 件となった `agent_domain`・`agent_drivers` と追従済みテスト。
- **開始条件・依存**: なし（`implement` 開始直後に即時着手可能）。
- **完了条件・確認方法**:
  - `dart analyze packages/agent_wire packages/agent_kernel packages/agent_domain packages/agent_drivers` がエラー・警告 0 件。
  - `dart test packages/agent_domain/test packages/agent_drivers/test` が全件合格。
  - `git diff 63c66d6 -- packages/agent_kernel/` が空。
- **統合先・後続への引き渡し**: `WP-1B` へ引き渡し（`agent_drivers` の汎用 `BackgroundJobStore` / `BackgroundJobRecord` が確定済みであること）。
- **未実施・未解決**: なし。

---

### WP-1B: `agent_runtime` 汎用ジョブ基盤・`TurnTrajectoryCollector`・コア `kernel.*` 配信・成長ファイル削除

- **WP-ID / 目的 / 対応REQ・設計ID**: `WP-1B`（担当役: `fm-dev-develop`） / 成長固有ハードコードゼロの `BackgroundJobEngine` / `ScopedBackgroundJobPort`、共有軽量観測型 `TurnTrajectoryCollector`、`ServiceHostRuntime.backgroundJobs`、コア `kernel.*` 配信を実装し、旧成長 6 ファイル＋`growth/` を撤去してコア 5 pkg＋`shared_board`＋`observer`＋`workbench`（8/10 pkg）を閉鎖する / `REQ-01`, `REQ-02`, `REQ-03`, `REQ-06` / `[D-2502]`, `[D-2503]`, `[D-2504]`, `[D-2506]`, `[D-2507]`
- **必要な入力・参照版**: `WP-1A` 完了ツリー、[40_specification.md](./40_specification.md) §4、[42_spec_generic_jobs_and_eventbus.md](./42_spec_generic_jobs_and_eventbus.md) `[D-2502]`〜`[D-2504]`, `[D-2506]`、[42_spec_agent_growth_service.md](./42_spec_agent_growth_service.md) `[D-2507]`
- **変更する範囲と維持する振る舞い**:
  - **新規作成**:
    - `packages/agent_runtime/lib/src/session/turn_trajectory_collector.dart`（`[D-2506]`）
    - `packages/agent_runtime/lib/src/services/background_job_engine.dart`（`[D-2502]`）
    - `packages/agent_runtime/test/background_job_engine_test.dart`（`REQ-01` 全項目）
  - **削除（移設元・`git 63c66d6` に保全）**:
    - `packages/agent_runtime/lib/src/{background_job_scheduler,retrospective_runner,trajectory_distiller}.dart`
    - `packages/agent_runtime/lib/src/growth/` 配下 3 ファイルおよびディレクトリ自体
    - `packages/agent_runtime/test/{retrospective_runner_and_maturity,background_job_queue_and_distiller}_test.dart`
  - **編集**:
    - `packages/agent_runtime/lib/src/services/system_service.dart`（`[D-2503]`: `ServiceHostRuntime.jobScheduler` → `backgroundJobs`）
    - `packages/agent_runtime/lib/src/skill_usage_tracker_hook.dart`（`ActivatedSkillRecord.fromJson` 追加）
    - `packages/agent_runtime/lib/src/actor_session_manager.dart`, `lib/src/session/chat_workspace_rebind_service.dart`, `lib/src/session/session_lifecycle_policy.dart`（`[D-2504]`: `BackgroundJobScheduler` 撤去、`SystemEventBus?` / `BackgroundJobEngine?` 注入、`kernel.bot_home.attached` / `kernel.session.{prompt_started,turn_settled,evicted}` 配信＆`drainTrackedTasks()`）
    - `packages/agent_runtime/lib/src/prompts/agent_prompts.dart`（`retrospectiveInstruction` 削除）
    - `packages/agent_runtime/lib/agent_runtime.dart`（バレル更新）
    - `packages/agent_runtime/test/event_bus_core_publishers_test.dart`（新規 `kernel.*` 検証追加、`kernel.turn.completed` 既存互換維持）
    - `packages/agent_runtime/test/service_registry_validation_test.dart`（L800 `backgroundJobs` 置換）
    - `packages/agent_runtime/test/{actor_session_and_resume,actor_session_chat_reset,group_chat_and_rebind,group_chat_image_and_mixed_vision,image_mem_pagein_reprojection,runtime_execution_splits,shared_board_and_growth_status}_test.dart`（7 本追従）および `packages/agent_runtime/test/reasoning_effort_runtime_integration_test.dart`（`BackgroundJobScheduler` 引数置換に加え、L635〜699 の `RetrospectiveRunner` `preferredReasoningEffort` テストケースを除去し `WP-2B` へ引き継ぎ）
  - **編集禁止**: **`packages/agent_kernel/**`**、ルート `pubspec.*`、`mise.toml`、他パッケージ全般
  - **維持する振る舞い**: 既存の `kernel.syscall.audited` / `kernel.llm.io` / `kernel.turn.completed`（`ObserverSystemService` 互換）、`SkillUsageTrackerHook`、`ServiceHostCore` / `ServiceHostWorkspace` / `ServiceHostExtensions` 契約（無変更）、`stdout` 汚染ゼロ（`onError` は `stderr` のみ）。
- **作る成果**:
  1. 汎用ジョブ実行基盤（FIFO 直列化、Clock DI アイドル遅延、クラッシュ復旧委譲、`BackgroundJobPort` の自サービス限定 `drainTrackedTasks()`・読み取り専用の全サービス横断バリア `drainAllTrackedTasks()`・冪等な自サービススコープ `dispose()`［実行中ジョブ中断＆`pending` 原子復帰］、非成長モックサービス実行、未登録ジョブ非破壊保持、`trackTask`）と単体テスト `background_job_engine_test.dart`。
  2. コア `kernel.*` 配信実装・`turn_trajectory_collector.dart`・追従済み `agent_runtime/test/` 一式。
- **開始条件・依存**: `WP-1A` 完了（直列）。
- **完了条件・確認方法**:
  - `dart analyze packages/agent_wire packages/agent_kernel packages/agent_domain packages/agent_drivers packages/agent_runtime packages/agent_shared_board packages/agent_observer packages/agent_workbench` がエラー・警告 0 件。
  - `dart test packages/agent_runtime/test packages/agent_shared_board/test packages/agent_observer/test` が全件合格。
  - `git diff 63c66d6 -- packages/agent_kernel/` が空。
- **統合先・後続への引き渡し**: **Gate G1**（Lv.2 `implement` leader が 8/10 pkg 閉鎖と Ring 0 差分 0 を確認後、Wave 2 `WP-2A` / `WP-2B` を起動）。
- **未実施・未解決**: なし。

---

### WP-2A: `packages/agent_kanban` の `SystemEventBus`（`kanban.learning_confirmed`）疎結合化と全 10 テスト追従

- **WP-ID / 目的 / 対応REQ・設計ID**: `WP-2A`（担当役: `fm-dev-develop`） / `agent_kanban` から `BackgroundJobScheduler`・`TrajectoryDistillInput` を完全撤去し、確定遷移学習データの `kanban.learning_confirmed` 配信へ切り替え、`growth` 非マウント単独成立を実証する / `REQ-01`, `REQ-02` / `[D-2503]`, `[D-2505]`
- **必要な入力・参照版**: Gate G1 通過ツリー、[40_specification.md](./40_specification.md) §4、[42_spec_generic_jobs_and_eventbus.md](./42_spec_generic_jobs_and_eventbus.md) `[D-2503]`, `[D-2505]`
- **変更する範囲と維持する振る舞い**:
  - **編集可**:
    - `packages/agent_kanban/lib/src/learning/board_learning_hooks.dart`
    - `packages/agent_kanban/lib/src/ledger/board_coordinator.dart`
    - `packages/agent_kanban/lib/src/kanban_system_service.dart`
    - `packages/agent_kanban/test/{board_card_dependencies,board_dispatch_and_ready_recovery,board_persistence_and_restore,board_step_limit_resume_and_auto_review,kanban_reasoning_effort,kanban_system_event_bus,kanban_system_service_lifecycle,persona_syscalls_and_event_bus,task_bound_turn_runner,two_tier_quota_and_uncached_tokens}_test.dart`（全 10 本）
  - **編集禁止**: **`packages/agent_kernel/**`**、ルート `pubspec.*`、`mise.toml`、他パッケージ全般、`dart pub get` 実行禁止
  - **維持する振る舞い**: レビューセッション軌跡除外（`isReviewSession` / `:review`）、`_cardMutex` 解放後かつ遷移永続化確定後の学習イベント発行、`kanban.*` 既存イベントおよび ACP 通知互換、`agent_growth` への import 0 件。
- **作る成果**:
  1. `BoardLearningEventPublisher` 導入・`kanban.learning_confirmed`（JSON 互換ペイロード）配信・`await _host.backgroundJobs.drainAllTrackedTasks()` 連携（`[D-2505]`）。
  2. `SystemServiceHost` モック 2 箇所（`kanban_system_event_bus_test.dart`, `kanban_system_service_lifecycle_test.dart`）の `backgroundJobs` 置換を含む全 10 テストの追従（`review -> done` / リワーク配信・レビュー除外・`growth` 非マウント回帰確認）。
- **開始条件・依存**: Gate G1 通過（`WP-2B` と共有作業ツリー排他並列可。直列実行でも同一結果）。
- **完了条件・確認方法**:
  - `dart analyze packages/agent_kanban` がエラー・警告 0 件。
  - `dart test packages/agent_kanban/test` が全件合格。
  - `packages/agent_kanban/` 配下の `BackgroundJobScheduler` / `agent_growth` 参照が 0 件。
- **統合先・後続への引き渡し**: **Gate G2**。
- **未実施・未解決**: なし。

---

### WP-2B: `packages/agent_growth` 新設（11 パッケージ化）・全 16 成長モジュール移設・`GrowthSystemService`・単体テスト

- **WP-ID / 目的 / 対応REQ・設計ID**: `WP-2B`（担当役: `fm-dev-develop`） / 11 パッケージ目 `packages/agent_growth` を新設し、ルート `pubspec.yaml` / `mise.toml` へ登録のうえ、`git 63c66d6` から全 16 成長モジュールを移設し、`GrowthSystemService`（`hidden`・コマンド 0 件）・`GrowthCoordinator`・`GrowthRpcHandlers`（5 RPC）と単体テスト一式を完成させる / `REQ-03`, `REQ-04`, `REQ-06`, `REQ-07` / `[D-2506]`〜`[D-2510]`, `[D-2514]`
- **必要な入力・参照版**: Gate G1 通過ツリー、移設元コード正本 `git show 63c66d6:<path>`、[40_specification.md](./40_specification.md) §4、[42_spec_agent_growth_service.md](./42_spec_agent_growth_service.md) `[D-2507]`〜`[D-2510]`、[42_spec_acp_profiles_and_purity.md](./42_spec_acp_profiles_and_purity.md) `[D-2514]`
- **変更する範囲と維持する振る舞い**:
  - **新規作成**:
    - `packages/agent_growth/pubspec.yaml`（`resolution: workspace`、依存はコア 5 pkg＋`path` のみ。**`dev_dependencies` を含め他 Ring 1 パッケージ記載禁止**）
    - `packages/agent_growth/lib/agent_growth.dart`
    - `packages/agent_growth/lib/src/{growth_system_service,growth_coordinator,growth_job_models,growth_prompts,retro_workspace_naming}.dart`
    - `packages/agent_growth/lib/src/domain/skill_maturity_evaluator.dart`
    - `packages/agent_growth/lib/src/drivers/{skill_mutation_driver,skill_mutation_syscalls,skill_mutation_validator,skill_memory_ops,skill_telemetry_updater,growth_revert_driver,shared_skill_promoter}.dart`
    - `packages/agent_growth/lib/src/distiller/trajectory_distiller.dart`（`TrajectoryAccumulatorDistillExtension` 含む）
    - `packages/agent_growth/lib/src/runner/{retrospective_runner,retro_vcs_integrator,retro_job_recovery_service,growth_status_inspector}.dart`
    - `packages/agent_growth/lib/src/rpc/growth_rpc_handlers.dart`（成長 5 RPC）
    - `packages/agent_growth/test/{growth_revert_and_promote_driver,skill_mutation_validator,retrospective_runner_and_maturity,background_job_queue_and_distiller,growth_status_inspector,growth_system_service}_test.dart`（6 本）
  - **編集**:
    - ルート `pubspec.yaml`（`- packages/agent_growth` 追加）、`pubspec.lock`（`dart pub get`）、`mise.toml`（`[D-2514]`: 11 pkg 記載、`build:daemon` / `build:cli` `sources`、`test` タスクへ `packages/agent_growth/test` 追加）
  - **編集禁止**: **`packages/agent_kernel/**`**、`packages/agent_domain/**`、`packages/agent_drivers/**`、`packages/agent_runtime/**`、`packages/agent_kanban/**`、`packages/agent_acp/**`、`packages/agent_workbench/**`
  - **維持する振る舞い**: [30_requirement.md](./30_requirement.md) `REQ-03` AC2 a)〜g) の既存自律成長全仕様（`CapRight.skillGrow` 隔離、`ws-retro-*` 隔離＆2 段階 `jj rebase`＆`conflict_pending`＆`finally` 掃除、3,200 tok 蒸留＆秘密マスク、chitchat/`suspended`/Mode A、アイドル遅延、`minSuccessCount == 3`/`minSuccessRate == 0.75`、`/rollback` ゼロ遅延＆`[Suspect Tentative Skill]`、`growth_revert`＆`SharedSkillPromoter`、`retrospectiveInstruction` 本文無変更、クラッシュ復旧、アクティブセッション即時反映＆KV 保護、`hasActiveBotHomeJobs`、`stdout` 汚染 0）。
- **作る成果**:
  1. 11 パッケージ登録・`dart pub get` 完走済みの `packages/agent_growth/` 実装一式。
  2. 移設 5 テスト（`SkillMaturityEvaluator` / `SkillTelemetryUpdater` / `RetroWorkspaceNaming` の分割ケースに加え、`git show 63c66d6:<path>` 起点で `exec_and_mem_pagein_splits_test.dart` L258〜298 の `SkillMutationValidator` ケースを `skill_mutation_validator_test.dart` へ、`reasoning_effort_runtime_integration_test.dart` L635〜699 の `RetrospectiveRunner` `preferredReasoningEffort` ケースを `retrospective_runner_and_maturity_test.dart` へ移設して回帰カバレッジ 100% 維持）＋新規 `growth_system_service_test.dart`（`hidden`/コマンド 0 件、`mountWith`、6 EventBus トピック［`SystemEventBus.scopeFor('kanban')` 経由の `kanban.learning_confirmed` 含む］、アクティブセッション反映、`hasActiveBotHomeJobs`、`dispose()`）。
- **開始条件・依存**: Gate G1 通過（`WP-2A` と共有作業ツリー排他並列可・`pubspec.yaml`/`pubspec.lock`/`dart pub get` 独占）。
- **完了条件・確認方法**:
  - `dart pub get` 成功。
  - `dart analyze packages/agent_growth` がエラー・警告 0 件。
  - `dart test packages/agent_growth/test` が全件合格。
  - `packages/agent_growth/pubspec.yaml` および `lib/` に他 Ring 1（`agent_kanban`, `agent_shared_board`, `agent_observer`）参照が 0 件。
- **統合先・後続への引き渡し**: **Gate G2**（Lv.2 `implement` leader が 10/11 pkg 閉鎖・変更交差 `∅`・Ring 0 差分 0 を確認後、`WP-3A` を起動）。
- **未実施・未解決**: なし。

---

### WP-3A: `packages/agent_acp` Composition Root 統合・3 段階プロファイル・結合＆追従テスト

- **WP-ID / 目的 / 対応REQ・設計ID**: `WP-3A`（担当役: `fm-dev-develop`） / `agent_acp` に `agent_growth` を配線し、汎用 `BackgroundJobEngine`・`_ScopedSystemServiceHost`・`skills_list` コア分離・`kernel.session.{rollback_completed,persona_bootstrapped}`・3 段階プロファイル（`core` / `coding` / `full`）・`context inspect` を統合して全 11 パッケージを閉鎖し、結合・回帰テストを完成させる / `REQ-01`〜`REQ-05`, `REQ-07` / `[D-2503]`, `[D-2504]`, `[D-2505]`, `[D-2510]`, `[D-2511]`, `[D-2512]`, `[D-2514]`
- **必要な入力・参照版**: Gate G2 通過ツリー、[40_specification.md](./40_specification.md) §4、[42_spec_generic_jobs_and_eventbus.md](./42_spec_generic_jobs_and_eventbus.md) `[D-2503]`〜`[D-2505]`、[42_spec_agent_growth_service.md](./42_spec_agent_growth_service.md) `[D-2510]`, `[D-2511]`、[42_spec_acp_profiles_and_purity.md](./42_spec_acp_profiles_and_purity.md) `[D-2512]`
- **変更する範囲と維持する振る舞い**:
  - **削除**: `packages/agent_acp/lib/src/server/growth_skills_rpc_handlers.dart`
  - **新規作成**:
    - `packages/agent_acp/lib/src/server/skills_rpc_handlers.dart`（`_fm_agent_os/skills_list` コア常設）
    - `packages/agent_acp/test/growth_service_integration_test.dart`（60 RPC、マウント時成長 5 RPC＆`growth_event`、非マウント時 `-32601` ＆ 裏側 LLM 推論 0 回・`ws-retro-*` 0 件・テレメトリ書込 0 件、`skills_list` 非マウント時成功、`workspace_switch` `ECONFLICT: BOT_JOBS_ACTIVE`、CLI `/growth` `/reflect`）
    - `packages/agent_acp/test/kanban_growth_eventbus_integration_test.dart`（実 `KanbanSystemService` ＋実 `GrowthSystemService` の同一 `SystemEventBus`＋`BackgroundJobEngine` 結合テスト：`card_done` / `card_rework` → テレメトリ更新＆内省ジョブ投入確認）
  - **編集**:
    - `packages/agent_acp/pubspec.yaml`（`agent_growth:` 追加）、`pubspec.lock`（`dart pub get`）
    - `packages/agent_acp/lib/src/acp_server.dart`（`_ScopedSystemServiceHost` の `ScopedBackgroundJobPort` 注入・ビルトイン `GrowthSystemService` マウント・`dispose()` 順守）
    - `packages/agent_acp/lib/src/server/{acp_host_interfaces,acp_notification_broadcaster,acp_rpc_params,acp_runtime_container,context_growth_rpc_handlers,service_profile_resolver,session_process_rpc_handlers,session_prompt_rpc_handlers,vcs_rpc_handlers,workspace_rpc_handlers}.dart`
    - `packages/agent_acp/lib/src/cli/context_inspect_subcommand.dart`（`GrowthSystemService()` 追加）
    - `packages/agent_acp/test/{service_profile_resolver,four_config_matrix,context_inspect_tokens,acp_profiles_skills_and_actor_server,acp_renewal_rpc,observer_integration,no_kanban_mount_and_mock_service}_test.dart`（7 本追従）
  - **編集禁止**: **`packages/agent_kernel/**`**、`packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（`WP-3B` 担当）、他 10 パッケージ全般
  - **維持する振る舞い**: AcpServer フル構成 60 RPC 不変、コア 45 syscall 不変、`AcpServerConfig.retrospectiveExecutor` / `retrospectiveIdleDelay` テスト注入互換、`ServiceProfile` 優先順位・左から右後勝ち・未知 ID `exitCode = 64`、CLI `/growth` `/reflect` 互換。
- **作る成果**:
  1. 11 パッケージ全体がクリーンに統合された `packages/agent_acp` 実装。
  2. 新規結合テスト 2 本＋既存追従 7 本＋既存 RPC/CLI 回帰テストの全件合格。
- **開始条件・依存**: Gate G2 通過（直列単独・`dart pub get` 独占）。
- **完了条件・確認方法**:
  - `dart pub get` 成功。
  - **ルート `dart analyze`（全 11 パッケージ）がエラー・警告 0 件**。
  - `dart test packages/agent_acp/test/growth_service_integration_test.dart packages/agent_acp/test/kanban_growth_eventbus_integration_test.dart packages/agent_acp/test/service_profile_resolver_test.dart packages/agent_acp/test/four_config_matrix_test.dart packages/agent_acp/test/context_inspect_tokens_test.dart packages/agent_acp/test/acp_profiles_skills_and_actor_server_test.dart packages/agent_acp/test/acp_renewal_rpc_test.dart packages/agent_acp/test/observer_integration_test.dart packages/agent_acp/test/no_kanban_mount_and_mock_service_test.dart packages/agent_acp/test/acp_rpc_router_and_syscall_catalog_test.dart packages/agent_acp/test/acp_workbench_rpc_test.dart packages/agent_acp/test/cli_foundation_fixes_and_rpc_test.dart` 全件合格。
  - `git diff 63c66d6 -- packages/agent_kernel/` が空。
- **統合先・後続への引き渡し**: **Gate G3**（Lv.2 `implement` leader が全 11 pkg `dart analyze` = 0・60 RPC・Ring 0 差分 0 を確認後、Wave 3 後半 `WP-3B` ∥ `WP-3C` を起動）。
- **未実施・未解決**: なし。

---

### WP-3B: `stage3_architecture_and_purity_test.dart` の 11 パッケージ対応拡張

- **WP-ID / 目的 / 対応REQ・設計ID**: `WP-3B`（担当役: `fm-dev-develop`） / `E3-1`（11 pkg）・`E3-3`（`agent_growth/lib` `stdout` 0）・`E3-4`（`agent_workbench` `agent_growth` 非依存）・`E3-6`（コア 5＋Workbench の 4 Ring 1 非依存＆成長禁止シンボルゼロ＆4 Ring 1 相互 import 0 件）・`E3-7`（`GrowthSystemService` Manifest 契約）およびクリーン `PATH` 成長検証ケースを拡張する / `REQ-06` / `[D-2513]`
- **必要な入力・参照版**: Gate G3 通過ツリー、[42_spec_acp_profiles_and_purity.md](./42_spec_acp_profiles_and_purity.md) `[D-2513]`, `[D-2514]`
- **変更する範囲と維持する振る舞い**:
  - **編集可**: `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` のみ
  - **編集禁止**: **`packages/agent_kernel/**`**、`packages/agent_workbench/**`、全 `lib/**`、全 `pubspec.*`、`mise.toml`、`build/*`
  - **維持する振る舞い**: 既存 `E3-1`〜`E3-7` の全検査項目を弱体化させず拡張する（`agent_wire` の正当な `AcpMethods.*` / `AcpNotifications.growthEvent` 定義やコア基盤の `CapRight.skillGrow` / `TurnSyscallActivity` 等への誤爆ゼロを維持）。
- **作る成果**: `[D-2513]` 記載の全チェックとクリーン `PATH` 成長ケース（`--disable-service growth` `-32601`、`--profile full` `growth` 0 tok）を備えた `stage3_architecture_and_purity_test.dart`。
- **開始条件・依存**: Gate G3 通過（旧成長ファイルの削除・移設完了後。`WP-3C` と排他並列可）。
- **完了条件・確認方法**:
  - `dart analyze packages/agent_acp/test/stage3_architecture_and_purity_test.dart` がエラー・警告 0 件。
  - `.exe` 非依存の静的アーキテクチャ検査グループ（`E3-1`, `E3-3`, `E3-4`, `E3-6`, `E3-7`）が合格（※ ビルド済み `.exe` を要するグループは `WP-4A` の `mise run build` 後に全件実行する）。
- **統合先・後続への引き渡し**: **Gate G4**。
- **未実施・未解決**: なし。

---

### WP-3C: `packages/agent_workbench` の `growth` 非マウント（`-32601`）時 `/api/state` 耐性テスト追加

- **WP-ID / 目的 / 対応REQ・設計ID**: `WP-3C`（担当役: `fm-dev-develop`） / Pure-Wire `agent_workbench` が、`growth` 非マウント（成長 5 RPC へ `-32601` 返却）デーモン接続時にも `/api/state` をエラーなく正常取得でき、マウント時の既存成長ルート互換も維持されていることを自動テストで実証する / `REQ-04` / `[D-2510]`
- **必要な入力・参照版**: Gate G3 通過ツリー、[42_spec_agent_growth_service.md](./42_spec_agent_growth_service.md) `[D-2510]`
- **変更する範囲と維持する振る舞い**:
  - **新規作成**: `packages/agent_workbench/test/growth_unmounted_workbench_test.dart` のみ
  - **編集禁止**: **`packages/agent_kernel/**`**、`packages/agent_acp/**`、全 `pubspec.*`、`mise.toml`、`build/*`、`packages/agent_workbench/lib/**`（既存 `BridgePersonaGrowthRpcClient.getGrowthTimeline()` の `-32601` フォールバックを無変更検証。万一不足が観測された場合は独自に `lib/` を触らず leader へ報告する）
  - **維持する振る舞い**: `agent_workbench` の Pure-Wire 制約（`agent_wire` のみ依存）およびマウント時 `/api/growth/{timeline,status,revert,reflect}`・`/api/skills/promote`・`/api/state` の 100% 互換。
- **作る成果**: `growth` 非マウント（`-32601`）時の `/api/state` 正常取得テストと `packages/agent_workbench/test` 全件合格結果。
- **開始条件・依存**: Gate G3 通過（`WP-3B` と排他並列可）。
- **完了条件・確認方法**:
  - `dart analyze packages/agent_workbench` がエラー・警告 0 件。
  - `dart test packages/agent_workbench/test` が全件合格。
- **統合先・後続への引き渡し**: **Gate G4**（Lv.2 `implement` leader が `WP-3B`・`WP-3C` 交差 `∅` と全 11 pkg `analyze` = 0 を確認後、`WP-4A` を起動）。
- **未実施・未解決**: なし。

---

### WP-4A: 3 `.exe` AOT 再ビルド・`stage3_*`・`mise run check`・クリーン `PATH` 観測・Ring 0 差分 0 確認

- **WP-ID / 目的 / 対応REQ・設計ID**: `WP-4A`（担当役: **`fm-dev-tester`**） / 3 本の Windows 単体 AOT バイナリを再ビルドし、アーキテクチャ純粋性・全 11 パッケージ回帰・SDK 除外クリーン `PATH` での実動作・Ring 0 差分 0 行を一括検証して独立証跡（`E1`, `E2`）を取得する / `REQ-04`, `REQ-05`, `REQ-06`, `REQ-07` / `[D-2512]`, `[D-2513]`, `[D-2514]`
- **必要な入力・参照版**: Gate G4 通過ツリー、[42_spec_acp_profiles_and_purity.md](./42_spec_acp_profiles_and_purity.md) `[D-2513]`, `[D-2514]`, §6
- **変更する範囲と維持する振る舞い**:
  - **生成出力対象**: `build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`（`mise run build` による再生成のみ）
  - **編集禁止**: **`packages/agent_kernel/**`** を含む全ソースファイル・テストファイル・文書（失敗時は自力で修正せず、症状・再現コマンドを添えて leader へ差し戻す）
- **作る成果（順序厳守の 5 段階実行記録と 3 `.exe` SHA-256）**:
  1. **`mise run build`**: 3 `.exe` のエラーなし再ビルド、各 `.exe` のバイト数および `Get-FileHash -Algorithm SHA256` 記録。
  2. **`dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart`**: `E3-1`〜`E3-7` および `.exe` 検証グループ全件合格。
  3. **`mise run check`**: `web:check`、全 11 パッケージ `dart analyze`（エラー・警告 0 件）、全 11 パッケージ `dart test` 全件合格。
  4. **`dart` / `mise` 除外クリーン `PATH` での 3 `.exe` 実動作観測（`E2`）**:
     - 3 `.exe --help` が終了コード `0`（`agent_os_daemon.exe` / `acp_cli_client.exe context inspect` に `growth`・`coding` 表記あり）。
     - `agent_os_daemon.exe` の `stdout` 100% NDJSON 純粋性（`E3-3` 維持）。
     - `agent_os_daemon.exe --disable-service growth`（および `--profile coding`）で成長 5 RPC が `-32601`、`_fm_agent_os/skills_list` が正常応答、既定起動（`--profile full`）で `_fm_agent_os/growth_timeline` が正常応答、未知サービス ID で `exitCode = 64`。
     - `acp_cli_client.exe context inspect --bot-home <tmp> --model local-ollama/test-model --profile full --json` が HTTP ゼロで完了し、`mountedServices` の `'growth'` が `estimatedSegment0Tokens == 0` かつ `--profile coding` と Segment 0 合計一致。
     - `acp_kanban_app.exe` の `KANBAN_READY` 起動往復成功。
  5. **`git diff 63c66d6 -- packages/agent_kernel/`**: 出力が完全に空（0 行）であること。
- **開始条件・依存**: Gate G4 通過（直列）。
- **完了条件・確認方法**: 手順 1〜5 がすべてエラー 0 件で完走し、コマンド・期待と実際・3 `.exe` SHA-256・対象ツリー参照が報告されていること。
- **統合先・後続への引き渡し**: `WP-4B`（`fm-dev-release`）へ引き渡し。
- **未実施・未解決**: なし。

---

### WP-4B: As-Built 現行文書 5 本（`docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md`）同期

- **WP-ID / 目的 / 対応REQ・設計ID**: `WP-4B`（担当役: **`fm-dev-release`**） / `WP-4A` で確認済みの確定仕様・実 CLI/RPC 出力に合わせて As-Built 現行文書 5 本を矛盾なく同期する / `REQ-08` / `[D-2515]`
- **必要な入力・参照版**: `WP-4A` 完了ツリーおよび検証証跡、[42_spec_acp_profiles_and_purity.md](./42_spec_acp_profiles_and_purity.md) `[D-2515]`
- **変更する範囲と維持する振る舞い**:
  - **編集可**: `docs/service_architect.md`, `docs/architect.md`, `docs/ref_kernel.md`, `docs/ref_cli.md`, `docs/ref_app.md` の 5 ファイルのみ
  - **編集禁止**: **`packages/**`（Ring 0 含む）**、`build/*.exe`（`WP-4A` のビルド・試験証跡の有効性を 100% 保持するため）、`docs/plan_20261221_ring1_growth_and_jobs/90_status.md`
  - **維持する振る舞い**: `document-roles.md` current docs 原則に従い、確定した実装仕様のみを記載する（Step 5+ は候補として明確に区別し、検討中の未採用案やレビュー履歴は書かない）。
- **作る成果**: `[D-2515]` の必須更新項目をすべて反映した現行文書 5 本と、実装・CLI 出力・テスト結果との突合結果（`E3`）。
- **開始条件・依存**: `WP-4A` 全 5 段階の合格完了（直列）。
- **完了条件・確認方法**:
  - 5 文書の記述が実装コード・`WP-4A` 実観測出力と矛盾なく一致していること（`E3`）。
  - `git status --porcelain packages/ build/` が空であり、`WP-4A` 証跡が無効化されていないこと。
- **統合先・後続への引き渡し**: Lv.2 `implement` leader が `env_manifest.md`（受け入れ対象版・3 `.exe` SHA-256・テスト資産）と `90_status.md` を更新し、別工程の **独立受け入れ判定（`fm-dev-acceptance`）** へ引き渡す（§7）。
- **未実施・未解決**: なし。

---

## 6. 現在の着手可能状態と未解決事項

- **今すぐ開始できる作業（計画 `ready` 承認・`implement` 移行後）**:
  - **`WP-1A`**（前提未決 0 件・先行調査 WP 不要）。
- **開始条件待ちの後続作業**:
  - **`WP-1B`**: `WP-1A` 完了（4 pkg `analyze` = 0、`domain`/`drivers` テスト合格、Ring 0 差分 0）後に開始。
  - **`WP-2A` ∥ `WP-2B`**: Gate G1（`WP-1B` 完了・8/10 pkg `analyze` = 0・Ring 0 差分 0）通過後に排他並列開始可（直列も可）。
  - **`WP-3A`**: Gate G2（`WP-2A`・`WP-2B` 合流・10/11 pkg `analyze` = 0・変更交差 `∅`）通過後に開始。
  - **`WP-3B` ∥ `WP-3C`**: Gate G3（`WP-3A` 完了・全 11 pkg ルート `dart analyze` = 0・60 RPC 維持・Ring 0 差分 0）通過後に排他並列開始可。
  - **`WP-4A`**（`fm-dev-tester`）: Gate G4（`WP-3B`・`WP-3C` 合流・変更交差 `∅`）通過後に開始（`mise run build` 先行厳守）。
  - **`WP-4B`**（`fm-dev-release`）: `WP-4A` 5 段階すべて合格後に開始。
- **未実施・未解決事項**:
  - 計画段階の仕様・設計・手順未決は **0 件**。
  - **仕様書との軽微なテスト配置整合メモ（leader 確認用）**: `40_specification.md` §5.1 および `42_spec_generic_jobs_and_eventbus.md` §4 では `kanban_growth_eventbus_integration_test.dart` のパスが `packages/agent_growth/test/` と記載されているが、`E3-6` Check 4 が `packages/agent_growth/pubspec.yaml` への `agent_kanban` 記載（`dev_dependencies` 含む）を禁止するため、本計画 §3.4 では実 `KanbanSystemService` ⇄ 実 `GrowthSystemService` 結合テストを **`packages/agent_acp/test/kanban_growth_eventbus_integration_test.dart`（`WP-3A`）** に配置し、`packages/agent_growth/test/growth_system_service_test.dart`（`WP-2B`）では `SystemEventBus.scopeFor('kanban')` 経由の契約テストを行う形に整理した。必要であれば `PT-05` レビュー前に `40` / `42` の該当パス記載のみ 1 行揃えることを推奨する。

---

## 7. 独立受け入れ判定（`fm-dev-acceptance`）の開始条件（WP 外の別工程）

独立受け入れ判定は WP には含めず、**`WP-1A`〜`WP-4B` の全完了後に Lv.2 `implement` leader が起動する別工程**とする。以下の全条件が揃った時点で開始できる：

1. 全 9 WP（`WP-1A`, `WP-1B`, `WP-2A`, `WP-2B`, `WP-3A`, `WP-3B`, `WP-3C`, `WP-4A`, `WP-4B`）が完了し、各成果物と確認結果が `90_status.md` に記録されていること。
2. `WP-4B` 実行後に `packages/**`・`build/*.exe` への変更がなく、`WP-4A` で取得した全 11 パッケージ `mise run check`・`stage3_*`・クリーン `PATH` 観測・3 `.exe` SHA-256・`git diff 63c66d6 -- packages/agent_kernel/` 空出力の証跡がそのまま有効であること。
3. `docs/plan_20261221_ring1_growth_and_jobs/env_manifest.md` が受け入れ対象ソース版・3 `.exe` 成果物・全テスト資産に合わせて更新済みであること。
4. 独立した `fm-dev-acceptance` が read-only で対象版・`env_manifest.md`・`30_requirement.md`（`REQ-01`〜`REQ-08`）の全受入条件および証跡（`E1` / `E2` / `E3`）を照合し、各 REQ の `Acceptance`（`pass / fail / unverified / human-pending`）を判定する。
