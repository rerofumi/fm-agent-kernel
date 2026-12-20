# 41. ワークパッケージ分解・排他所有権・段階移行手順（41_work_packages.md）

- **対象プラン**: `docs/plan_20261220_ring1_eventbus_and_observer/`（区分: `Full`, `worklog: disabled`）
- **基準ソース版**: Git `HEAD` `cfbaba5`（Step 2 完了時点・9 パッケージ・コア 45 syscall・`kAcpSyscallCatalog` 44）
- **関連正本**:
  - 要望・背景・事実確認: [10_claim.md](./10_claim.md)
  - 利用場面・代表操作・範囲: [20_app_requirement.md](./20_app_requirement.md)
  - 要求・受入条件正本: [30_requirement.md](./30_requirement.md)（`REQ-01`〜`REQ-08`）
  - 全体統合設計（優先順位・副作用境界・状態失効の一元正本）: [40_specification.md](./40_specification.md)（`[D-2401]`〜`[D-2412]`）
  - 詳細設計 1（`SystemEventBus`・コアイベント・既存 Ring 1 配信）: [42_spec_eventbus_and_publishers.md](./42_spec_eventbus_and_publishers.md)（`[D-2401]`〜`[D-2406]`）
  - 詳細設計 2（`Observer`・比較計測・境界ガードレール・ビルド・文書）: [42_spec_observer_and_benchmarks.md](./42_spec_observer_and_benchmarks.md)（`[D-2407]`〜`[D-2412]`）
  - 進捗管理正本: [90_status.md](./90_status.md)

---

## 1. 分解方針・共通不変制約・コンパイル安全段階移行原則

### 1.1 全 WP 共通の不変制約（Ring 0 編集禁止）

> [!CAUTION]
> **Ring 0（`packages/agent_kernel/`）への編集は全 WP で厳禁とする。**
> すべての WP 完了時および統合ゲートにおいて、`git diff cfbaba5 -- packages/agent_kernel/` が **空（差分 0 行）** であり、コア固定 syscall 数 `45`（`kAcpSyscallCatalog` `44`）が不変であることを確認すること（`REQ-02`、`[D-2403]`）。

### 1.2 先行技術調査 WP の要否判定（不要）

現行リポジトリ（`cfbaba5`）の `AuditLogSink` / `AuditLogger`（`SecretRedactor` 適用済み）、`ProcessRunner.onTurnCompleted`、`SystemServiceHost` / `ServiceHostCore` 4 ファサード、`KanbanSystemService._forwardBoardEvent`、`SharedBoardSystemService._emitEvent` の実契約は設計工程で確認済みであり、技術的前提に未決事項はない。したがって先行調査 WP は設けず、`implement` 工程開始と同時に Wave 1（`WP-1`）へ着手できる。

> **注記（実 LLM 環境のみ条件付き）**: `REQ-05` の実 LLM 計測（ローカル Ollama / クラウド API）は実行環境依存のため、`WP-3C` で環境有無に応じて **`E2`（実測）** または **`EX`（未実測理由・決定論的代替検証・残リスク・再開条件の記録）** を判定する（§5 `WP-3C`）。

### 1.3 全 WP 境界で `dart analyze` エラー・警告 0 件を維持する 4-Wave（9 WP）設計

`ServiceHostCore.eventBus` 追加時に途中 Wave でビルド・解析が壊れるのを防ぐため、`cfbaba5` 時点で `ServiceHostCore` / `SystemServiceHost` を `implements` している **全 4 箇所の既存クラス**（§3.3）への最小追従を **Wave 1（`WP-1`）** で完結させる。

| Wave / WP 完了時点 | 対象パッケージ数 | `dart analyze` | コア固定 syscall / `kAcpSyscallCatalog` | 主な状態遷移 |
| :--- | :---: | :---: | :---: | :--- |
| **Wave 1 (`WP-1`) 完了時** | 9 | エラー・警告 **0 件** | `45` / `44` | `SystemEventBus` / `ScopedEventBus` / `EventBusAuditLogSink` / `onTurnCompleted` 実装＋全 4 箇所の `ServiceHostCore.eventBus` 最小追従完了 |
| **Wave 2 (`WP-2A` ∥ `WP-2B` ∥ `WP-2C`) 合流時** | **10** | エラー・警告 **0 件** | `45` / `44` | `kanban.*`（`WP-2A`）・`shared_board.*`（`WP-2B`）・`packages/agent_observer` 新設＆`ExposureBenchmarkAnalyzer`（`WP-2C`）を完全排他並列で完了 |
| **Wave 3 前半 (`WP-3A`) 完了時** | **10** | エラー・警告 **0 件** | `45` / `44` | `agent_acp` 配線統合（単一 `SystemEventBus`・`_ScopedSystemServiceHost`・`observer` マウント/着脱・`serviceStatus` マージ・CLI `/observer`・結合テスト）完了 |
| **Wave 3 後半 (`WP-3B` ∥ `WP-3C`) 合流時** | **10** | エラー・警告 **0 件** | `45` / `44` | `stage3_architecture_and_purity_test.dart` 10 pkg 対応（`WP-3B`）と露出計測 `docs/cheatsheet/` 定着・条件付き `E2`/`EX`（`WP-3C`）を完全排他並列で完了 |
| **Wave 4 (`WP-4A` → `WP-4B`) 完了時** | **10** | エラー・警告 **0 件** | `45` / `44` | 先行 `mise run build`（3 `.exe`）→ `stage3_*` → `mise run check` → クリーン `PATH` 観測 → Ring 0 差分 0 確認 → As-Built 4 文書同期完了 |

> **受け入れ判定との分離**: 優先順位・副作用境界・所有権強制・状態失効の判断規則は [40_specification.md](./40_specification.md) §4 および各 `42_spec_*.md`（`[D-2401]`〜`[D-2412]`）を唯一の正本とする。**WP 完了報告だけで `REQ` の `pass` にはならない。** 全 WP 完了後、独立した `fm-dev-acceptance` が [30_requirement.md](./30_requirement.md) と証跡に照らして `Acceptance` を判定する。

---

## 2. WP 一覧サマリ表

| WP | 目的・対応REQ・設計ID | 入力・排他編集対象箇所（Ring 0 編集禁止） | 成果・完了条件 | 依存・統合・自己確認コマンド |
| :--- | :--- | :--- | :--- | :--- |
| **WP-1** | `SystemEventBus`（Plane 3）・`ScopedEventBus`・`ServiceHostCore.eventBus`・`EventBusAuditLogSink`・`onTurnCompleted` 実装＋全 4 箇所の既存モック／実装追従<br/>対応: `REQ-01`, `REQ-02`<br/>設計: `[D-2401]`〜`[D-2404]` | 基準版 `cfbaba5`、[42_spec_eventbus §1〜§2](./42_spec_eventbus_and_publishers.md)<br/>対象: `packages/agent_runtime/lib/**`、`packages/agent_runtime/test/**`、およびコンパイル安全追従（`packages/agent_kanban/test/kanban_system_service_lifecycle_test.dart`, `packages/agent_shared_board/test/shared_board_system_service_test.dart`, `packages/agent_acp/lib/src/acp_server.dart` 暫定 `eventBus` getter） | Bus 契約（JSON 互換・所有権・FIFO・例外隔離・`dispose()`）、`EventBusAuditLogSink`、`onTurnCompleted` 配信、全 9 pkg `dart analyze` = 0、新規 2 テスト＋既存モックテスト合格 | 依存: なし（即時開始可・直列）<br/>確認: `dart analyze`、`dart test packages/agent_runtime/test packages/agent_kanban/test packages/agent_shared_board/test`、`git diff cfbaba5 -- packages/agent_kernel/` |
| **WP-2A** | `KanbanSystemService` の `kanban.*` イベント配信実装とテスト<br/>対応: `REQ-03`<br/>設計: `[D-2405]` | Gate G1（`WP-1` 完了ツリー）、[42_spec_eventbus §3](./42_spec_eventbus_and_publishers.md)<br/>対象: `packages/agent_kanban/lib/src/kanban_system_service.dart`、`packages/agent_kanban/test/**` | `_forwardBoardEvent` からの `kanban.*` 配信（persistence-before-emit・ACP 通知互換・`dispose()` 抑止・`observer` 非依存）、テスト合格 | 依存: Gate G1（`WP-2B`/`WP-2C` と並列可）<br/>確認: `dart analyze packages/agent_kanban`、`dart test packages/agent_kanban/test` |
| **WP-2B** | `SharedBoardSystemService` の `shared_board.*` イベント配信実装とテスト<br/>対応: `REQ-03`<br/>設計: `[D-2406]` | Gate G1（`WP-1` 完了ツリー）、[42_spec_eventbus §3](./42_spec_eventbus_and_publishers.md)<br/>対象: `packages/agent_shared_board/lib/src/shared_board_system_service.dart`、`packages/agent_shared_board/test/**` | `_emitEvent` からの `shared_board.*` 配信（persistence-before-emit・ACP 通知互換・`dispose()` 抑止・`observer` 非依存）、テスト合格 | 依存: Gate G1（`WP-2A`/`WP-2C` と並列可）<br/>確認: `dart analyze packages/agent_shared_board`、`dart test packages/agent_shared_board/test` |
| **WP-2C** | `packages/agent_observer` 新設（10 pkg 化）・`ObserverSystemService`・`ObserverAggregator`・`ObserverRpcHandlers`・`ExposureBenchmarkAnalyzer` 実装と単体テスト<br/>対応: `REQ-04`, `REQ-05`<br/>設計: `[D-2407]`, `[D-2408]`, `[D-2410]`, `[D-2412]` | Gate G1（`WP-1` 完了ツリー）、[42_spec_observer §1〜§3](./42_spec_observer_and_benchmarks.md)<br/>対象: `packages/agent_observer/**`（新規）、ルート `pubspec.yaml`、`pubspec.lock`、`mise.toml` | 10 pkg 化・`dart pub get` 完走、最小権限（`mountWith(core:)`）・`commands` 0 件、集計・ゼロ除算安全・反復検出・有界メモリ、`ExposureBenchmarkAnalyzer` 決定論的テスト合格 | 依存: Gate G1（`WP-2A`/`WP-2B` と並列可・`pubspec.lock` 独占）<br/>確認: `dart pub get`、`dart analyze packages/agent_observer`、`dart test packages/agent_observer/test` |
| **WP-3A** | `agent_acp` 統合配線（単一 `SystemEventBus`・`_ScopedSystemServiceHost`・全セッション伝播・`observer` マウント/着脱・`serviceStatus` マージ・CLI `/observer`・`context_inspect_subcommand`）・結合／既存追従テスト<br/>対応: `REQ-01`, `REQ-02`, `REQ-04`<br/>設計: `[D-2402]`, `[D-2404]`, `[D-2409]`, `[D-2412]` | Gate G2（`WP-2A`〜`WP-2C` 合流ツリー）、[42_spec_eventbus §1〜§2](./42_spec_eventbus_and_publishers.md)、[42_spec_observer §1](./42_spec_observer_and_benchmarks.md)<br/>対象: `packages/agent_acp/pubspec.yaml`、`pubspec.lock`、`packages/agent_acp/lib/src/server/*`、`packages/agent_acp/lib/src/acp_server.dart`、`packages/agent_acp/lib/src/cli/{cli_slash_commands,context_inspect_subcommand}.dart`、`packages/agent_acp/test/observer_integration_test.dart`（新規）、`packages/agent_acp/test/{service_profile_resolver,four_config_matrix,context_inspect_tokens}_test.dart`（期待値追従） | `observer` 既定/`full` マウント・Segment 0 トークン増分 0・`serviceStatus.observer` ディープマージ・`--disable-service observer` 時 `-32601` Fail-Closed・`/observer` 診断・`context inspect` 反映・既存 3 テスト追従・`observer` 非マウント回帰確認 | 依存: Gate G2（直列・`dart pub get` 実行）<br/>確認: `dart pub get`、`dart analyze packages/agent_acp`、`dart test packages/agent_acp/test/observer_integration_test.dart packages/agent_acp/test/service_profile_resolver_test.dart packages/agent_acp/test/four_config_matrix_test.dart packages/agent_acp/test/context_inspect_tokens_test.dart` |
| **WP-3B** | `stage3_architecture_and_purity_test.dart`（`E3-1` 10 pkg / `E3-3` / `E3-4` / `E3-6` 3 Ring 1 相互非依存 / `E3-7`）拡張<br/>対応: `REQ-06`<br/>設計: `[D-2411]` | Gate G3（`WP-3A` 完了ツリー）、[42_spec_observer §3](./42_spec_observer_and_benchmarks.md)<br/>対象: `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` のみ | `E3-1`（10 pkg）, `E3-3`（`agent_observer/lib` `stdout` 0）, `E3-4`, `E3-6`（コア 5 非依存＋3 Ring 1 相互 import 0）, `E3-7`（`ObserverSystemService`）実装完了 | 依存: Gate G3（`WP-3C` と並列可）<br/>確認: `dart analyze packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（※ 全件実行は `WP-4A` 先行ビルド後） |
| **WP-3C** | 露出方式比較計測（`direct` vs `discoverable`）の条件付き実測と `docs/cheatsheet/ring1_tool_exposure_benchmarks.md` / `index.md` 定着<br/>対応: `REQ-05`<br/>設計: `[D-2410]` | Gate G3（`WP-3A` 完了ツリー＆`WP-2C` `E1` 結果）、[42_spec_observer §2](./42_spec_observer_and_benchmarks.md)<br/>対象: `docs/cheatsheet/ring1_tool_exposure_benchmarks.md`（新規）、`docs/cheatsheet/index.md` | 手順・指標・代表タスクを定着。実 LLM 環境があれば `E2` 実測結果を記録、環境不在／未認証なら **既定 Tier を変更せず `EX`**（理由・代替 `E1`・残リスク・再開条件）を明記 | 依存: Gate G3（`WP-3B` と並列可）<br/>確認: `docs/cheatsheet/` 実体・`index.md` リンク・`E2`/`EX` 記録根拠照合（`E3`） |
| **WP-4A** | Windows 単体 AOT 3 `.exe` 再ビルド・`stage3_*`・`mise run check`（10 pkg）・SDK 除外クリーン `PATH` 起動観測・Ring 0 差分 0 最終確認<br/>対応: `REQ-02`, `REQ-04`, `REQ-06`, `REQ-07`<br/>設計: `[D-2411]`, `[D-2412]` | Gate G4（`WP-3B`・`WP-3C` 合流ツリー）、[42_spec_observer §3〜§4](./42_spec_observer_and_benchmarks.md)<br/>対象: ビルド出力 `build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe`（ソース編集禁止） | **`mise run build` → `stage3_*` → `mise run check` → クリーン `PATH` 観測 → `git diff cfbaba5 -- packages/agent_kernel/` 空確認** の順序厳守完走・3 `.exe` SHA-256 記録 | 依存: Gate G4（直列）<br/>確認: 上記 5 段階すべてエラー 0 件 |
| **WP-4B** | As-Built 現行文書（`docs/{service_architect,architect,ref_kernel,ref_cli}.md`）同期<br/>対応: `REQ-08`<br/>設計: `[D-2412]` | `WP-4A` 完了ツリー＆実測証跡、[42_spec_observer §3](./42_spec_observer_and_benchmarks.md)<br/>対象: `docs/{service_architect,architect,ref_kernel,ref_cli}.md` のみ | 10 pkg・コア 45 syscall・`SystemEventBus`（Plane 3）・`Observer`（`hidden`・ツール 0 件・RPC・`/observer`・`--disable-service observer`）を確定実装・実出力に同期（Step 4 は予定と区別） | 依存: `WP-4A`（直列）<br/>確認: 実装・CLI 出力突合（`E3`）、`git status --porcelain packages/ build/` 空確認 |

---

## 3. Wave 依存関係 DAG・排他ファイル所有権・既存モック追従表

### 3.1 Wave / WP 依存関係 DAG

```mermaid
flowchart TD
  subgraph Wave1["Wave 1: SystemEventBus & コア配信 & 既存モック追従 (9 pkg)"]
    WP1["WP-1: SystemEventBus / ScopedEventBus / EventBusAuditLogSink / onTurnCompleted + 全 4 箇所 eventBus 追従 (D-2401..D-2404)"]
    G1["Gate G1: Lv.2 implement 確認 (9 pkg analyze=0, Ring 0 差分 0, coreEntries=45)"]
  end

  subgraph Wave2["Wave 2: 既存 Ring 1 配信 & agent_observer 新設 (完全排他並列・10 pkg 化)"]
    WP2A["WP-2A: KanbanSystemService kanban.* 配信 + テスト (D-2405)"]
    WP2B["WP-2B: SharedBoardSystemService shared_board.* 配信 + テスト (D-2406)"]
    WP2C["WP-2C: packages/agent_observer 新設 + pubspec/mise + Analyzer テスト (D-2407, D-2408, D-2410, D-2412)"]
    G2["Gate G2: Lv.2 implement 合流確認 (交差∅, 10 pkg analyze=0, 各テスト合格)"]
  end

  subgraph Wave3["Wave 3: agent_acp 統合配線 → 境界検査 & cheatsheet (完全排他並列)"]
    WP3A["WP-3A: AcpRuntimeContainer / _ScopedSystemServiceHost / observer マウント・RPC・status・/observer + 結合テスト (D-2402, D-2404, D-2409)"]
    G3["Gate G3: Lv.2 implement 確認 (10 pkg analyze=0, observer_integration 合格, Ring 0 差分 0)"]
    WP3B["WP-3B: stage3 E3-1 (10 pkg) / E3-3 / E3-4 / E3-6 / E3-7 拡張 (D-2411)"]
    WP3C["WP-3C: 露出方式比較計測 (E2 or EX) + docs/cheatsheet/ 定着 (D-2410)"]
    G4["Gate G4: Lv.2 implement 合流確認 (交差∅, 照合完了)"]
  end

  subgraph Wave4["Wave 4: ビルド・全体検証・クリーン PATH 観測・As-Built 同期"]
    WP4A["WP-4A: mise run build → stage3 → mise run check → クリーン PATH 観測 → Ring 0 差分 0 (D-2411, D-2412)"]
    WP4B["WP-4B: docs/{service_architect,architect,ref_kernel,ref_cli}.md 同期 (D-2412)"]
  end

  WP1 --> G1
  G1 --> WP2A
  G1 --> WP2B
  G1 --> WP2C
  WP2A --> G2
  WP2B --> G2
  WP2C --> G2
  G2 --> WP3A
  WP3A --> G3
  G3 --> WP3B
  G3 --> WP3C
  WP3B --> G4
  WP3C --> G4
  G4 --> WP4A
  WP4A --> WP4B
```

### 3.2 共有作業ツリーにおける排他ファイル所有権マトリクス

`workflow-contract.md` に従い、共有作業ツリー上での同一ファイル同時編集および `pubspec.lock` 競合を禁止する。

| 実行フェーズ | 実行形態・対象 WP | 厳密な書き込み許可範囲（禁止範囲含む） | 集合交差・競合不在証明 | 統合ゲート担当役・合流確認 |
| :--- | :--- | :--- | :--- | :--- |
| **Wave 1** | 直列単独: `WP-1` | `packages/agent_runtime/lib/src/services/{system_event_bus,system_service}.dart`、`packages/agent_runtime/lib/src/bootstrap/{event_bus_audit_log_sink,bootstrap_config,bootstrap_driver_wiring}.dart`、`packages/agent_runtime/lib/src/kernel_bootstrap.dart`、`packages/agent_runtime/lib/agent_runtime.dart`、`packages/agent_runtime/test/{system_event_bus,event_bus_core_publishers,service_registry_validation}_test.dart`、`packages/agent_kanban/test/kanban_system_service_lifecycle_test.dart`、`packages/agent_shared_board/test/shared_board_system_service_test.dart`、`packages/agent_acp/lib/src/acp_server.dart`（暫定 `eventBus` getter のみ）（**禁止**: `packages/agent_kernel/**`） | 単独稼働（同時 worker なし） | **Lv.2 `implement` leader（Gate G1）**: Ring 0 差分 0 行・全 9 pkg `dart analyze` = 0・対象テスト合格を確認して Wave 2 並列を起動 |
| **Wave 2（並列）** | **共有作業ツリー並列**:<br/>`WP-2A` ∥ `WP-2B` ∥ `WP-2C` | - **`WP-2A`**: `packages/agent_kanban/lib/src/kanban_system_service.dart`、`packages/agent_kanban/test/**`<br/>- **`WP-2B`**: `packages/agent_shared_board/lib/src/shared_board_system_service.dart`、`packages/agent_shared_board/test/**`<br/>- **`WP-2C`**: `packages/agent_observer/**`（新規）、ルート `pubspec.yaml`、`pubspec.lock`、`mise.toml`<br/>（**共通禁止**: `packages/agent_kernel/**`、`packages/agent_runtime/**`、`packages/agent_acp/**`） | **$\text{Files}(\text{WP-2A}) \cap \text{Files}(\text{WP-2B}) = \emptyset$**<br/>**$\text{Files}(\text{WP-2A}) \cap \text{Files}(\text{WP-2C}) = \emptyset$**<br/>**$\text{Files}(\text{WP-2B}) \cap \text{Files}(\text{WP-2C}) = \emptyset$**<br/>`pubspec.yaml` / `pubspec.lock` / `dart pub get` は `WP-2C` のみが実行 | **Lv.2 `implement` leader（Gate G2）**: 変更ファイル集合が許可範囲内かつ交差 `∅` を `git status` で照合し、10 pkg `dart analyze` = 0 と各 WP テスト合格を確認して `WP-3A` へ |
| **Wave 3 前半** | 直列単独: `WP-3A` | `packages/agent_acp/pubspec.yaml`、`pubspec.lock`、`packages/agent_acp/lib/src/server/{service_profile_resolver,acp_rpc_params,acp_runtime_container,acp_bootstrap_wiring,session_process_rpc_handlers}.dart`、`packages/agent_acp/lib/src/acp_server.dart`、`packages/agent_acp/lib/src/cli/{cli_slash_commands,context_inspect_subcommand}.dart`（診断コマンド分割先含む）、`packages/agent_acp/test/observer_integration_test.dart`（新規）、`packages/agent_acp/test/{service_profile_resolver,four_config_matrix,context_inspect_tokens}_test.dart`（期待値追従）（**禁止**: `packages/agent_kernel/**`） | 単独稼働（`dart pub get` を安全に直列実施） | **Lv.2 `implement` leader（Gate G3）**: Ring 0 差分 0 行・10 pkg `dart analyze` = 0・`observer_integration_test.dart`＋既存 3 追従テスト合格を確認して `WP-3B` ∥ `WP-3C` を起動 |
| **Wave 3 後半（並列）** | **共有作業ツリー並列**:<br/>`WP-3B` ∥ `WP-3C` | - **`WP-3B`**: `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` のみ<br/>- **`WP-3C`**: `docs/cheatsheet/ring1_tool_exposure_benchmarks.md`（新規）、`docs/cheatsheet/index.md`<br/>（**共通禁止**: `packages/agent_kernel/**`、`pubspec.yaml`、`pubspec.lock`、`build/*`） | **$\text{Files}(\text{WP-3B}) \cap \text{Files}(\text{WP-3C}) = \emptyset$（重複 0 件）** | **Lv.2 `implement` leader（Gate G4）**: 変更ファイル交差 `∅`・`WP-3B` コンパイル OK・`WP-3C` `E2`/`EX` 記録根拠を確認して `WP-4A` へ |
| **Wave 4 前半** | 直列単独: `WP-4A` | `build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe`（再生成のみ。**禁止**: `packages/agent_kernel/**` を含む全ソースファイル） | 単独稼働（ビルド・全テスト・クリーン `PATH` 観測） | **Lv.2 `implement` leader**: 5 段階すべてエラー 0 件・新 `.exe` SHA-256・Ring 0 差分 0 行を確認して `WP-4B` へ |
| **Wave 4 後半** | 直列単独: `WP-4B` | `docs/{service_architect,architect,ref_kernel,ref_cli}.md` のみ（**禁止**: `packages/**`、`build/*.exe`） | 単独稼働（`WP-4A` 証跡を 100% 保持） | **Lv.2 `implement` leader**: `packages/**`・`build/*.exe` 無変更を確認し、`env_manifest.md` と `90_status.md` を更新して独立 `fm-dev-acceptance` へ引き渡す |

### 3.3 `ServiceHostCore.eventBus` 追加に伴う既存 `implements SystemServiceHost / ServiceHostCore` 追従表（実コード照合済み）

基準版 `cfbaba5` に対する `git grep` で検出した全 4 ファイル（5 クラス）と追従担当 WP：

| パッケージ | ファイルパス | クラス名 | 追従担当 WP | 変更内容 |
| :--- | :--- | :--- | :---: | :--- |
| `agent_runtime` | `packages/agent_runtime/test/service_registry_validation_test.dart` | `_StubServiceHostCore`（L755）、`_FullStubSystemServiceHost`（L795） | **`WP-1`** | テスト用 `SystemEventBus().scopeFor('test')` を返す `eventBus` getter を追加 |
| `agent_kanban` | `packages/agent_kanban/test/kanban_system_service_lifecycle_test.dart` | `_MockSystemServiceHost`（L58） | **`WP-1`** | テスト用 `SystemEventBus().scopeFor('kanban')` を返す `eventBus` getter を追加 |
| `agent_shared_board` | `packages/agent_shared_board/test/shared_board_system_service_test.dart` | `_MinimalSharedBoardHost`（L43） | **`WP-1`** | テスト用 `SystemEventBus().scopeFor('shared_board')` を返す `eventBus` getter を追加 |
| `agent_acp` | `packages/agent_acp/lib/src/acp_server.dart` | `AcpServer`（L50） | **`WP-1`**（暫定）→ **`WP-3A`**（本番） | `WP-1` でビルド維持用の最小 `eventBus` getter を追加、`WP-3A` で `_container.eventBus.scopeFor('acp_host')` と `_ScopedSystemServiceHost` へ置換 |

> これにより、**Wave 1 終了時点から Wave 4 終了時点まで常に全パッケージで `dart analyze` エラー・警告 0 件**が維持される。

---

## 4. 要件（`REQ-01`〜`REQ-08`）および設計 ID（`D-2401`〜`D-2412`）トレーサビリティ表

### 4.1 要求（`REQ-01`〜`REQ-08`）→ 担当 WP マッピング（`90_status.md` `WP` 列反映用）

| REQ ID | 要件要約（正本: `30_requirement.md`） | 対象設計 ID（正本: `40_specification.md`） | 担当 WP | 主な証跡区分 |
| :--- | :--- | :--- | :--- | :---: |
| **`REQ-01`** | 軽量インプロセス `SystemEventBus`（Plane 3）の実装と `ServiceHostCore` 統合 | `D-2401, D-2402` | `WP-1, WP-3A` | `E1`, `E3` |
| **`REQ-02`** | コアイベント配信（ターン完了・syscall 監査結果・KV キャッシュ／ページング統計）と Ring 0 無変更 | `D-2403, D-2404` | `WP-1, WP-3A, WP-4A` | `E1`, `E3` |
| **`REQ-03`** | 既存 Ring 1（`kanban` / `shared_board`）主要イベントの `SystemEventBus` 配信 | `D-2405, D-2406` | `WP-2A, WP-2B` | `E1` |
| **`REQ-04`** | `Observer` Ring 1 サービス（`packages/agent_observer` / `hidden`・ツール 0 件）と集計・RPC・`status`・CLI 診断・着脱 | `D-2407, D-2408, D-2409` | `WP-2C, WP-3A, WP-4A` | `E1`, `E2` |
| **`REQ-05`** | 実 LLM 露出方式計測（`direct` vs `discoverable`）の手順整備・`docs/cheatsheet/` 定着・条件付き実測 | `D-2410` | `WP-2C, WP-3C` | `E1`, `E3`（条件付き `E2`/`EX`） |
| **`REQ-06`** | `E3-1` / `E3-6` / `E3-7` 境界・契約検査の 10 パッケージ対応拡張 | `D-2411` | `WP-3B, WP-4A` | `E1`, `E3` |
| **`REQ-07`** | Windows 単体 AOT 3 バイナリ再ビルド（`mise run build` / `mise run check`）と SDK 除外クリーン `PATH` 検証 | `D-2412` | `WP-2C, WP-3A, WP-4A` | `E1`, `E2` |
| **`REQ-08`** | As-Built 文書（`docs/{service_architect,architect,ref_kernel,ref_cli}.md` 等）同期 | `D-2412` | `WP-4B` | `E3` |

### 4.2 設計 ID（`D-2401`〜`D-2412`）逆引き確認（漏れゼロ）

| 設計 ID | 担当 WP | 設計 ID | 担当 WP |
| :---: | :---: | :---: | :---: |
| `D-2401` | `WP-1` | `D-2407` | `WP-2C` |
| `D-2402` | `WP-1, WP-3A` | `D-2408` | `WP-2C` |
| `D-2403` | `WP-1` | `D-2409` | `WP-3A` |
| `D-2404` | `WP-1, WP-3A` | `D-2410` | `WP-2C, WP-3C` |
| `D-2405` | `WP-2A` | `D-2411` | `WP-3B, WP-4A` |
| `D-2406` | `WP-2B` | `D-2412` | `WP-2C, WP-3A, WP-4A, WP-4B` |

---

## 5. 各ワークパッケージ詳細定義

### WP-1: `SystemEventBus`（Plane 3）・コア配信・既存モック／`AcpServer` 追従

- **WP-ID / 目的 / 対応REQ・設計ID**: `WP-1` / `SystemEventBus` / `ScopedEventBus` / `ServiceHostCore.eventBus` / `EventBusAuditLogSink` / `onTurnCompleted` を実装し、全 4 箇所の既存 `implements` クラスを追従させて 9 パッケージ全体のコンパイル・解析安全を維持する（担当役: `fm-dev-develop`） / `REQ-01`, `REQ-02` / `[D-2401]`〜`[D-2404]`
- **必要な入力・参照版**: 基準版 `cfbaba5`、[42_spec_eventbus_and_publishers.md](./42_spec_eventbus_and_publishers.md) §1〜§2
- **編集対象ファイル範囲（禁止範囲含む）**:
  - 編集可: `packages/agent_runtime/lib/src/services/system_event_bus.dart`（新規）, `packages/agent_runtime/lib/src/bootstrap/event_bus_audit_log_sink.dart`（新規）, `packages/agent_runtime/lib/src/services/system_service.dart`, `packages/agent_runtime/lib/src/bootstrap/bootstrap_config.dart`, `packages/agent_runtime/lib/src/bootstrap/bootstrap_driver_wiring.dart`, `packages/agent_runtime/lib/src/kernel_bootstrap.dart`, `packages/agent_runtime/lib/agent_runtime.dart`, `packages/agent_runtime/test/{system_event_bus,event_bus_core_publishers,service_registry_validation}_test.dart`, `packages/agent_kanban/test/kanban_system_service_lifecycle_test.dart`, `packages/agent_shared_board/test/shared_board_system_service_test.dart`, `packages/agent_acp/lib/src/acp_server.dart`（暫定 `eventBus` getter のみ）
  - **編集禁止**: **`packages/agent_kernel/**`（Ring 0 差分 0 行）**、`pubspec.yaml`、`pubspec.lock`
- **具体的な実施手順**:
  1. `[D-2401]` に従い `system_event_bus.dart`（`SystemEvent`, `SystemEventSubscription`, `SystemEventPort`, `SystemEventBus`, `ScopedEventBus`）を実装する（JSON 互換検証・ディープコピー・トピック所有権強制・FIFO 配信・スナップショット反復・購読者例外隔離 `stderr` 記録・`dispose()` 冪等）。
  2. `[D-2402]` に従い `system_service.dart` の `ServiceHostCore` に `SystemEventPort get eventBus;` を追加し、`agent_runtime.dart` から export する。
  3. `[D-2403]` に従い `event_bus_audit_log_sink.dart` を実装し、`bootstrap_driver_wiring.dart` で `config.eventBus != null` の場合に `FileAuditLogSink` をラップする（永続化先・失敗分離・`SecretRedactor` 適用後経路維持）。
  4. `[D-2404]` に従い `bootstrap_config.dart`（`copyWith` / `deriveChildSession` 含む）に `SystemEventBus? eventBus` を追加し、`kernel_bootstrap.dart` の `onTurnCompleted` から `kernel.turn.completed` を配信する。
  5. §3.3 の全 4 箇所（5 クラス）へ最小 `eventBus` getter を追加し、9 パッケージ全体のコンパイル・解析エラーを 0 にする。
  6. `system_event_bus_test.dart`・`event_bus_core_publishers_test.dart` を新規作成する（[42_spec_eventbus_and_publishers.md](./42_spec_eventbus_and_publishers.md) §4 の全検証項目）。
- **成果・完了条件**:
  - 全 9 パッケージ `dart analyze` エラー・警告 0 件。
  - `dart test packages/agent_runtime/test packages/agent_kanban/test packages/agent_shared_board/test` 全件合格。
  - `git diff cfbaba5 -- packages/agent_kernel/` が空。
- **依存・統合・自己確認コマンド**:
  - 依存: なし（Wave 1 即時開始可）。統合先: **Gate G1**。
  - 自己確認: `dart analyze` / `dart test packages/agent_runtime/test packages/agent_kanban/test packages/agent_shared_board/test` / `git diff cfbaba5 -- packages/agent_kernel/`

---

### WP-2A: `KanbanSystemService` の `kanban.*` イベント配信実装

- **WP-ID / 目的 / 対応REQ・設計ID**: `WP-2A` / `KanbanSystemService._forwardBoardEvent` から `kanban.*` を `SystemEventBus` へ配信する（既存 ACP 通知・persistence-before-emit・`observer` 非依存を維持）（担当役: `fm-dev-develop`） / `REQ-03` / `[D-2405]`
- **必要な入力・参照版**: Gate G1（`WP-1` 完了ツリー）、[42_spec_eventbus_and_publishers.md](./42_spec_eventbus_and_publishers.md) §3
- **編集対象ファイル範囲（禁止範囲含む・`WP-2B`/`WP-2C` と完全排他）**:
  - 編集可: `packages/agent_kanban/lib/src/kanban_system_service.dart`, `packages/agent_kanban/test/**`
  - **編集禁止**: **`packages/agent_kernel/**`**、`pubspec.yaml`、`pubspec.lock`、他パッケージ全般
- **具体的な実施手順**:
  1. `_forwardBoardEvent` の既存ガード（`_disposed || !_mounted || _host.isDisposed`）および ACP 通知を維持しつつ、`_host.eventBus.publish('kanban.${event.kind.wireValue}', payload)` を呼ぶ（`[D-2405]`）。
  2. `packages/agent_kanban/test/` に `kanban.*` 配信（主要 `BoardEventKind`・persistence-before-emit・ACP 通知互換・`dispose()` 後抑止・`observer` 非マウント回帰）のテストを追加する。
- **成果・完了条件**: `dart analyze packages/agent_kanban` エラー・警告 0 件、`dart test packages/agent_kanban/test` 全件合格、`agent_observer` への import / 参照 0 件。
- **依存・統合・自己確認コマンド**:
  - 依存: Gate G1（`WP-2B`・`WP-2C` と並列可）。統合先: **Gate G2**。
  - 自己確認: `dart analyze packages/agent_kanban` / `dart test packages/agent_kanban/test`

---

### WP-2B: `SharedBoardSystemService` の `shared_board.*` イベント配信実装

- **WP-ID / 目的 / 対応REQ・設計ID**: `WP-2B` / `SharedBoardSystemService._emitEvent` から `shared_board.*` を `SystemEventBus` へ配信する（既存 ACP 通知・persistence-before-emit・`observer` 非依存を維持）（担当役: `fm-dev-develop`） / `REQ-03` / `[D-2406]`
- **必要な入力・参照版**: Gate G1（`WP-1` 完了ツリー）、[42_spec_eventbus_and_publishers.md](./42_spec_eventbus_and_publishers.md) §3
- **編集対象ファイル範囲（禁止範囲含む・`WP-2A`/`WP-2C` と完全排他）**:
  - 編集可: `packages/agent_shared_board/lib/src/shared_board_system_service.dart`, `packages/agent_shared_board/test/**`
  - **編集禁止**: **`packages/agent_kernel/**`**、`pubspec.yaml`、`pubspec.lock`、他パッケージ全般
- **具体的な実施手順**:
  1. `_emitEvent` の既存ガード（`_disposed || !_mounted || _core.isDisposed`）および ACP 通知を維持しつつ、`_core.eventBus.publish('shared_board.${event.kind.wireValue}', event.toJson())` を呼ぶ（`[D-2406]`）。
  2. `packages/agent_shared_board/test/` に `shared_board.*` 配信（5 種 `SharedBoardEventKind`・persistence-before-emit・ACP 通知互換・`dispose()` 後抑止・`observer` 非マウント回帰）のテストを追加する。
- **成果・完了条件**: `dart analyze packages/agent_shared_board` エラー・警告 0 件、`dart test packages/agent_shared_board/test` 全件合格、`agent_observer` への import / 参照 0 件。
- **依存・統合・自己確認コマンド**:
  - 依存: Gate G1（`WP-2A`・`WP-2C` と並列可）。統合先: **Gate G2**。
  - 自己確認: `dart analyze packages/agent_shared_board` / `dart test packages/agent_shared_board/test`

---

### WP-2C: `packages/agent_observer` 新設（10 パッケージ化）・集計・RPC・`ExposureBenchmarkAnalyzer`

- **WP-ID / 目的 / 対応REQ・設計ID**: `WP-2C` / 独立 Ring 1 パッケージ `packages/agent_observer` を新設して 10 パッケージワークスペースへ登録し、`ObserverSystemService`（`hidden`・コマンド 0 件・最小権限 `mountWith(core:)`）・`ObserverAggregator`・`ObserverRpcHandlers`・`ExposureBenchmarkAnalyzer` と単体テストを実装する（担当役: `fm-dev-develop`） / `REQ-04`, `REQ-05` / `[D-2407]`, `[D-2408]`, `[D-2410]`, `[D-2412]`
- **必要な入力・参照版**: Gate G1（`WP-1` 完了ツリー）、[42_spec_observer_and_benchmarks.md](./42_spec_observer_and_benchmarks.md) §1〜§3
- **編集対象ファイル範囲（禁止範囲含む・`WP-2A`/`WP-2B` と完全排他）**:
  - 編集可: `packages/agent_observer/**`（新規作成）、ルート `pubspec.yaml`、`pubspec.lock`、`mise.toml`
  - **編集禁止**: **`packages/agent_kernel/**`**、`packages/agent_kanban/**`、`packages/agent_shared_board/**`、`packages/agent_acp/**`
- **具体的な実施手順**:
  1. `packages/agent_observer/pubspec.yaml`（`resolution: workspace`。依存は `agent_domain`, `agent_kernel`, `agent_runtime`, `agent_wire` のみ）および `lib/agent_observer.dart`・`src/observer_system_service.dart`・`src/observer_aggregator.dart`・`src/observer_rpc_handlers.dart`・`src/exposure_benchmark_analyzer.dart` を実装する（`[D-2407]`, `[D-2408]`, `[D-2410]`）。
  2. ルート `pubspec.yaml`（`- packages/agent_observer` 追加）と `mise.toml`（10 パッケージ化・`build:daemon`/`build:cli` `sources`・`test` 対象追加）を更新する（`[D-2412]`）。
  3. **`dart pub get`** を実行し、10 パッケージ依存を解決する（Wave 2 で `dart pub get` を実行するのは `WP-2C` のみ）。
  4. `test/observer_system_service_test.dart`（集計・ゼロ除算安全・反復検出・有界メモリ FIFO 退避・`kanban.*`/`shared_board.*` 計上・`mountWith(core:)` のみ・`dispose()` 購読解除・RPC JSON 往復）および `test/exposure_benchmark_analyzer_test.dart`（決定論的 JSONL fixture からの指標・差分算出・分母 0 安全）を作成する。
- **成果・完了条件**: `dart pub get` 成功、`dart analyze packages/agent_observer` エラー・警告 0 件、`dart test packages/agent_observer/test` 全件合格、`agent_kanban` / `agent_shared_board` 依存 0 件。
- **依存・統合・自己確認コマンド**:
  - 依存: Gate G1（`WP-2A`・`WP-2B` と並列可）。統合先: **Gate G2**。
  - 自己確認: `dart pub get` / `dart analyze packages/agent_observer` / `dart test packages/agent_observer/test`

---

### WP-3A: `agent_acp` 統合配線（単一 `SystemEventBus`・`_ScopedSystemServiceHost`・`observer` マウント/着脱・CLI `/observer`）

- **WP-ID / 目的 / 対応REQ・設計ID**: `WP-3A` / `AcpRuntimeContainer` の単一 `SystemEventBus` 所有・全セッション共有伝播・`_ScopedSystemServiceHost` による所有権強制・`ObserverSystemService` マウント／着脱・`serviceStatus` ディープマージ・CLI `/observer` 診断を統合し、結合テストで検証する（担当役: `fm-dev-develop`） / `REQ-01`, `REQ-02`, `REQ-04` / `[D-2402]`, `[D-2404]`, `[D-2409]`, `[D-2412]`
- **必要な入力・参照版**: Gate G2（`WP-2A`〜`WP-2C` 合流ツリー）、[42_spec_eventbus_and_publishers.md](./42_spec_eventbus_and_publishers.md) §1〜§2、[42_spec_observer_and_benchmarks.md](./42_spec_observer_and_benchmarks.md) §1
- **編集対象ファイル範囲（禁止範囲含む）**:
  - 編集可: `packages/agent_acp/pubspec.yaml`、`pubspec.lock`、`packages/agent_acp/lib/src/server/{service_profile_resolver,acp_rpc_params,acp_runtime_container,acp_bootstrap_wiring,session_process_rpc_handlers}.dart`、`packages/agent_acp/lib/src/acp_server.dart`、`packages/agent_acp/lib/src/cli/{cli_slash_commands,context_inspect_subcommand}.dart`（必要な診断コマンドファイル含む）、`packages/agent_acp/test/observer_integration_test.dart`（新規）、`packages/agent_acp/test/{service_profile_resolver,four_config_matrix,context_inspect_tokens}_test.dart`（期待値追従）
  - **編集禁止**: **`packages/agent_kernel/**`**、`packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（`WP-3B` 担当）、`docs/cheatsheet/**`（`WP-3C` 担当）
- **具体的な実施手順**:
  1. `packages/agent_acp/pubspec.yaml` に `agent_observer` 依存を追加して `dart pub get` を実行する。
  2. `acp_rpc_params.dart`・`acp_runtime_container.dart`・`acp_bootstrap_wiring.dart` で単一 `SystemEventBus` を所有・解放し、全セッション（`customizeBootstrapConfig` / `customizeDecompositionBootstrapConfig`）へ伝播させる（`[D-2404]`）。
  3. `acp_server.dart` の暫定 `eventBus` getter を置換し、`_ScopedSystemServiceHost` により各サービスへ専用 `ScopedEventBus` を注入する（`[D-2402]`）。
  4. `service_profile_resolver.dart`（`ServiceProfile.full` / `kKnownBuiltinServiceIds` に `'observer'` 登録）、`acp_server.dart`（既定/`full` マウント）、`context_inspect_subcommand.dart`（`resolvedServices.enabledServiceIds.contains('observer')` 時の `ObserverSystemService()` マウント追加）、`session_process_rpc_handlers.dart`（`_mergeServiceStatus` ディープマージ）、`cli_slash_commands.dart`（`/observer` サブコマンド）を実装する（`[D-2409]`）。
  5. `observer_integration_test.dart` を作成し、Segment 0 トークン増分 0、`serviceStatus.observer` 反映、`--disable-service observer` 時 `-32601` Fail-Closed、既存サービス無影響、`/observer` 出力を検証する。
  6. 既存テスト 3 本の期待値を追従更新する：`service_profile_resolver_test.dart`（L10, L13, L21, L75）、`four_config_matrix_test.dart`（L123）、`context_inspect_tokens_test.dart`（L105, L108, L122 — `observer` 0 トークン検証含む）。
- **成果・完了条件**: 全 10 パッケージ `dart analyze` エラー・警告 0 件、`observer_integration_test.dart` および既存追従テスト 3 本全件合格、`git diff cfbaba5 -- packages/agent_kernel/` が空。
- **依存・統合・自己確認コマンド**:
  - 依存: Gate G2（直列）。統合先: **Gate G3**。
  - 自己確認: `dart pub get` / `dart analyze packages/agent_acp` / `dart test packages/agent_acp/test/observer_integration_test.dart packages/agent_acp/test/service_profile_resolver_test.dart packages/agent_acp/test/four_config_matrix_test.dart packages/agent_acp/test/context_inspect_tokens_test.dart` / `git diff cfbaba5 -- packages/agent_kernel/`

---

### WP-3B: `stage3_architecture_and_purity_test.dart` 10 パッケージ対応拡張

- **WP-ID / 目的 / 対応REQ・設計ID**: `WP-3B` / `E3-1`（10 pkg）・`E3-3`（`agent_observer/lib` `stdout` 0）・`E3-4`・`E3-6`（コア 5 非依存＋3 Ring 1 相互 import 0）・`E3-7`（`ObserverSystemService` Manifest 契約）を実装する（担当役: `fm-dev-develop`） / `REQ-06` / `[D-2411]`
- **必要な入力・参照版**: Gate G3（`WP-3A` 完了ツリー）、[42_spec_observer_and_benchmarks.md](./42_spec_observer_and_benchmarks.md) §3
- **編集対象ファイル範囲（禁止範囲含む・`WP-3C` と完全排他）**:
  - 編集可: `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` のみ
  - **編集禁止**: **`packages/agent_kernel/**`**、`docs/cheatsheet/**`、`pubspec.yaml`、`pubspec.lock`、`build/*`
- **具体的な実施手順**: `[D-2411]` の各 Check（`E3-1` 10 pkg、`E3-3` `engineDirs`、`E3-4`、`E3-6` Check 1/3/4、`E3-7` `ObserverSystemService`）を追加する。
- **成果・完了条件**: `stage3_architecture_and_purity_test.dart` が `dart analyze` エラー・警告 0 件でコンパイル可能（全件実行は先行ビルド後の `WP-4A` で実施）。
- **依存・統合・自己確認コマンド**:
  - 依存: Gate G3（`WP-3C` と並列可）。統合先: **Gate G4**。
  - 自己確認: `dart analyze packages/agent_acp/test/stage3_architecture_and_purity_test.dart`

---

### WP-3C: 露出方式比較計測（`direct` vs `discoverable`）と `docs/cheatsheet/` 定着

- **WP-ID / 目的 / 対応REQ・設計ID**: `WP-3C` / `ExposureBenchmarkAnalyzer` と `acp_cli_client context inspect` を用いた露出方式比較計測手順を `docs/cheatsheet/` へ定着させ、環境条件に応じて実測（`E2`）または `EX` を記録する（担当役: `fm-dev-cheatsheet` または `fm-dev-tester`） / `REQ-05` / `[D-2410]`
- **必要な入力・参照版**: Gate G3（`WP-3A` 完了ツリー、`WP-2C` の `exposure_benchmark_analyzer_test.dart` 合格結果）、[42_spec_observer_and_benchmarks.md](./42_spec_observer_and_benchmarks.md) §2
- **編集対象ファイル範囲（禁止範囲含む・`WP-3B` と完全排他）**:
  - 編集可: `docs/cheatsheet/ring1_tool_exposure_benchmarks.md`（新規）、`docs/cheatsheet/index.md`
  - **編集禁止**: **`packages/**`（Ring 0 含む）**、`build/*`、既定 Tier 設定コード（根拠なき変更禁止）
- **開始条件・実測／`EX` 判断条件**:
  - **開始条件**: `WP-2C` の決定論的 `ExposureBenchmarkAnalyzer` テスト（`E1`）が合格済みであること。
  - **判断条件（分岐）**:
    1. 実行環境に利用可能・認証済みのローカル Ollama またはクラウド LLM API が **存在する場合**: 代表タスクで `direct` と `discoverable` を実行・観測し、結果を **`E2`** として記録する（実測根拠がある場合のみ Tier 微調整の要否を報告。既定コード変更が必要な場合は leader へ返す）。
    2. 実行環境にローカル Ollama / クラウド LLM API が **不在または未認証の場合**: **推測で既定 Tier 設定を変更せず**、未実測理由・決定論的代替検証（`WP-2C` `E1`）・残るリスク・実測再開条件を **`EX`** として明記する。
- **成果・完了条件**: `docs/cheatsheet/ring1_tool_exposure_benchmarks.md` が作成され `docs/cheatsheet/index.md` に登録されており、`E2` または `EX` の根拠が明確で根拠なき Tier 変更がないこと。
- **依存・統合・自己確認コマンド**:
  - 依存: Gate G3（`WP-3B` と並列可）。統合先: **Gate G4**。
  - 自己確認: 作成した cheatsheet と `index.md`・`exposure_benchmark_analyzer_test.dart` 結果の突合（`E3`）。

---

### WP-4A: 3 `.exe` AOT 再ビルド・`stage3_*`・`mise run check`・クリーン `PATH` 観測・Ring 0 差分 0 確認

- **WP-ID / 目的 / 対応REQ・設計ID**: `WP-4A` / **先行 `mise run build` → `stage3_*` → `mise run check`（10 pkg）→ SDK 除外クリーン `PATH` 起動観測 → Ring 0 差分 0 最終確認** を順序厳守で完走し、証跡（`E1`, `E2`）を取得する（担当役: `fm-dev-develop` または `fm-dev-tester`） / `REQ-02`, `REQ-04`, `REQ-06`, `REQ-07` / `[D-2411]`, `[D-2412]`
- **必要な入力・参照版**: Gate G4（`WP-3B`・`WP-3C` 合流ツリー）、[42_spec_observer_and_benchmarks.md](./42_spec_observer_and_benchmarks.md) §3〜§4
- **編集対象ファイル範囲（禁止範囲含む）**:
  - 出力対象: `build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`（再生成のみ）
  - **編集禁止**: **`packages/agent_kernel/**`** を含む全ソースファイル（検査失敗時は原因 WP へ差し戻す）
- **具体的な実施手順（順序厳守）**:
  1. **`mise run build`** を実行し、3 `.exe` のエラーなし再生成とバイト数・SHA-256 を記録する。
  2. **`dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart`** を実行し、`E3-1`〜`E3-7` 全件合格を確認する。
  3. **`mise run check`** を実行し、`web:check`・全 10 パッケージ `dart analyze`（エラー・警告 0 件）・全 10 パッケージ `dart test` 全件合格を確認する。
  4. `dart` / `mise` 除外クリーン `PATH` 環境で実バイナリ観測（`E2`）を実施する：
     - 3 `.exe --help`（`exitCode == 0`）。
     - `agent_os_daemon.exe` の `stdout` 100% NDJSON 純粋性、`--profile full` / `--disable-service observer` での `_fm_agent_os/status`・`observer` RPC（`-32601` 含む）。
     - `acp_cli_client.exe context inspect` ゼロ HTTP 実行と `/observer` 診断出力。
     - `acp_kanban_app.exe` の `KANBAN_READY` 起動往復。
  5. **`git diff cfbaba5 -- packages/agent_kernel/`** が空（0 行）であることを最終確認する。
- **成果・完了条件**: 手順 1〜5 がすべてエラー 0 件で完走し、ログ参照・3 `.exe` サイズ＆SHA-256 が返却報告に記録されていること。
- **依存・統合・自己確認コマンド**:
  - 依存: Gate G4（直列）。後続引き渡し: `WP-4B`。

---

### WP-4B: As-Built 現行文書（`docs/{service_architect,architect,ref_kernel,ref_cli}.md`）同期

- **WP-ID / 目的 / 対応REQ・設計ID**: `WP-4B` / `WP-4A` の確定実装・実出力に合わせて現行文書 4 本を同期する（担当役: `fm-dev-release` または `fm-dev-develop`） / `REQ-08` / `[D-2412]`
- **必要な入力・参照版**: `WP-4A` 完了ツリーおよび実測 CLI / RPC 出力証跡、[42_spec_observer_and_benchmarks.md](./42_spec_observer_and_benchmarks.md) §3
- **編集対象ファイル範囲（禁止範囲含む）**:
  - 編集可: `docs/service_architect.md`, `docs/architect.md`, `docs/ref_kernel.md`, `docs/ref_cli.md` のみ
  - **編集禁止**: **`packages/**`（Ring 0 含む）**、`build/*.exe`（`WP-4A` 証跡の有効性を 100% 保持）
- **具体的な実施手順**: 10 パッケージ構成、コア 45 syscall、`SystemEventBus`（Plane 3）、`Observer`（`hidden`・ツール 0 件・RPC・`/observer`・`--disable-service observer`）を 4 文書へ反映し、未実装の Step 4 は予定として区別する。
- **成果・完了条件**: 4 文書と実装・CLI 出力・テスト結果が矛盾なく突合済み（`E3`）で、`git status --porcelain packages/ build/` が空であること。
- **依存・統合・後続への引き渡し**: `WP-4A` 完了後（直列）。完了後、Lv.2 `implement` leader が `env_manifest.md` と `90_status.md` を更新し、独立した `fm-dev-acceptance` による全 `REQ-01`〜`REQ-08` 受け入れ判定へ引き渡す。

---

## 6. 現在の着手可能状態と未解決事項

- **今すぐ開始できる作業（計画 `ready` 承認・`implement` 移行後）**: **`WP-1`**（前提未決事項 0 件、先行調査 WP 不要）。
- **開始条件待ちの後続作業**:
  - **`WP-2A` ∥ `WP-2B` ∥ `WP-2C`**: Gate G1（`WP-1` 完了・9 pkg `analyze` = 0・Ring 0 差分 0）通過後に排他並列開始可能。
  - **`WP-3A`**: Gate G2（`WP-2A`〜`WP-2C` 合流・10 pkg `analyze` = 0）通過後に開始。
  - **`WP-3B` ∥ `WP-3C`**: Gate G3（`WP-3A` 完了）通過後に排他並列開始可能（`WP-3C` の実 LLM 部分は環境有無で `E2` / `EX` 分岐）。
  - **`WP-4A`**: Gate G4（`WP-3B`・`WP-3C` 合流）通過後に開始（`mise run build` 先行厳守）。
  - **`WP-4B`**: `WP-4A` 全検証合格後に開始。
- **未実施・未解決事項**:
  - 計画段階の仕様・設計未決は **0 件**。
  - 実行時環境依存事項: `WP-3C` における実 LLM（ローカル Ollama / クラウド API）の稼働・認証可否は `implement` 工程の実行環境で確認し、不在時は `EX` 記録とする（既定 Tier は変更しない）。
