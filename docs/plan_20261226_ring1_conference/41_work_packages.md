# 41. ワークパッケージ分解・排他所有権・段階移行手順（41_work_packages.md）

- **対象プラン**: `docs/plan_20261226_ring1_conference/`（区分: `Full`, `worklog: disabled`）
- **基準ソース版**: Git `HEAD` `28162b6`（`28162b62b8d2da8427771afdbbd087007f4511e6` — 11 パッケージ・コア固定 45 syscall［`kAcpSyscallCatalog` 44］・AcpServer フル構成 60 RPC）
- **関連正本**:
  - 要望・背景・利用者合意（`B-1`〜`B-5`）: [10_claim.md](./10_claim.md)
  - 利用場面・代表操作・範囲: [20_app_requirement.md](./20_app_requirement.md)
  - 要求・受入条件正本: [30_requirement.md](./30_requirement.md)（`REQ-01`〜`REQ-09`）
  - 全体統合設計（優先順位・副作用境界・状態失効・全ファイル棚卸しの一元正本）: [40_specification.md](./40_specification.md)（`[D-2701]`〜`[D-2714]`）
  - 詳細設計 1（コア純化・共有 RPC 委譲境界・`agent_conference` 新設・`brainstorm` 互換）: [42_spec_core_decoupling_and_conference_service.md](./42_spec_core_decoupling_and_conference_service.md)（`[D-2701]`〜`[D-2705]`）
  - 詳細設計 2（`delphi` / `debate` プロトコル・`conference_convene`）: [42_spec_protocols_and_convene.md](./42_spec_protocols_and_convene.md)（`[D-2706]`〜`[D-2709]`）
  - 詳細設計 3（ACP RPC・CLI・Pure-Wire Web Workbench・プロファイル・純粋性検査・AOT 配布）: [42_spec_rpc_cli_workbench_and_purity.md](./42_spec_rpc_cli_workbench_and_purity.md)（`[D-2710]`〜`[D-2714]`）
  - 進捗管理正本: [90_status.md](./90_status.md)

---

## 1. 分解方針・共通不変制約・段階的コンパイル閉鎖原則

### 1.1 全 WP 共通の不変制約（Ring 0 編集禁止）

> [!CAUTION]
> **Ring 0（`packages/agent_kernel/`）への編集は全 WP で厳禁とする。**
> すべての WP 完了時および統合ゲートにおいて、`git diff 28162b6 -- packages/agent_kernel/` が **空（差分 0 行）** であり、コア固定 syscall 数 `45`（`kAcpSyscallCatalog` `44`）が不変であることを確認すること（`REQ-07`, `[D-2714]`）。

### 1.2 先行技術調査 WP の要否判定（不要）

現行コードベース（`28162b6`）における `GroupChatOrchestrator`・`ServiceRegistry._reservedSessionKeyPrefixes`・`SessionKey`・`ServiceHostExtensions`・`PersonaConsultRunner`（短命 Read-Only 子 `KernelBootstrap`）・`ServiceProfileResolver`・Pure-Wire `agent_workbench` の全参照箇所は設計工程（`PT-01`〜`PT-02`）で機械検索により全数照合済みであり、要求・技術上の未決事項は **0 件** である。したがって先行調査 WP は設けず、`implement` 工程開始と同時に Wave 1（`WP-1A`）へ着手できる。

### 1.3 ボトムアップ閉鎖による 4-Wave（8 WP）設計と現実の依存グラフに沿った Gate 検証

`packages/agent_runtime` から `lib/src/chat/group_chat_orchestrator.dart` を撤去し、`ServiceHostExtensions.registerGroupChatRpcDelegate` を追加すると、旧 `GroupChatOrchestrator` 参照や `SystemServiceHost` 実装を持つ下流パッケージが追従するまで一部パッケージの `dart analyze` は通らない。また `packages/agent_workbench/test/` には `packages/agent_acp/bin/agent_os_daemon.dart` を子プロセス起動する E2E テスト（`*_daemon_e2e_test.dart` 4 本）が含まれるため、`agent_workbench/test/` 全体の実行は `agent_acp` 閉鎖後に行う必要がある。

本計画では一時的な使い捨て互換シムを作らず、**Pub Workspaces の実依存グラフ（`domain → drivers → runtime → Ring 1 → acp`、および `wire → workbench`）に沿った 4-Wave・8 WP** で段階的に閉鎖する。

> **移設元ファイル・テストの削除タイミングと保全方針**:
> `packages/agent_runtime/lib/src/chat/group_chat_orchestrator.dart`（`lib/src/chat/` ディレクトリ含む）、`AgentPrompts.buildGroup*` 2 メソッド、`packages/agent_runtime/test/group_chat_image_and_mixed_vision_test.dart`、および `group_chat_and_rebind_test.dart` L499-739 の `GroupChatOrchestrator` テスト群は Wave 1（`WP-1A`）でコアから撤去する。撤去前の実装・テスト資産はすべて基準コミット **`git show 28162b6:<path>`** に完全保全されており、Wave 2（`WP-2A`）が `28162b6` を入力正本として `packages/agent_conference/` へ移設・拡張する。

| Gate / WP 完了時点 | 登録 pkg 数 | `dart analyze` = 0 閉鎖済みパッケージ集合 | `dart test` 実行・緑確認対象パッケージ集合 | 未閉鎖（後続 Wave で閉鎖） | コア syscall / Ring 0 差分 |
| :--- | :---: | :--- | :--- | :--- | :---: |
| **Gate G1（Wave 1: `WP-1A` 完了時）** | 11 | **10 / 11 pkg**: コア 5 pkg（`wire`, `kernel`, `domain`, `drivers`, `runtime`）＋ 既存 4 Ring 1（`kanban`, `shared_board`, `observer`, `growth`）＋ `workbench` | `agent_domain`, `agent_drivers`, `agent_runtime`, `agent_kanban`, `agent_shared_board`, `agent_observer`, `agent_growth`（※ `workbench/test` 全体は `agent_acp` 閉鎖後の Wave 3 後半で実行） | `agent_acp` のみ（`WP-3A` で閉鎖） | `45` / 0 行 |
| **Wave 2 前半: `WP-2A` 完了時** | **12** | **11 / 12 pkg**: 上記 10 pkg ＋ 新規 `agent_conference`（3 プロトコル＋RPC ハンドラ） | `agent_conference/test`（3 スイート） | `agent_acp`（`WP-3A`）、`conference_convene` ＆ Service 本体（`WP-2B`） | `45` / 0 行 |
| **Gate G2（Wave 2 後半: `WP-2B` 完了時）** | **12** | **11 / 12 pkg**: コア 5 pkg ＋ **全 5 Ring 1 pkg**（`kanban`, `shared_board`, `observer`, `growth`, `conference`）＋ `workbench` | `agent_conference/test`（全 4 スイート完走） | `agent_acp` のみ（`WP-3A` で閉鎖） | `45` / 0 行 |
| **Gate G3（Wave 3 前半: `WP-3A` 完了時）** | **12** | **全 12 / 12 pkg（ワークスペースルート `dart analyze` エラー・警告 0 件）** | `agent_acp/test`（新規 `conference_service_integration_test` ＋ プロファイル追従 7 本 ＋ 既存 RPC/CLI 回帰一式、`stage3_*` 除く） | **コンパイル未閉鎖なし**（`stage3_*` 拡張は `WP-3B`、Workbench `protocol` UI は `WP-3C`） | `45` / 0 行 |
| **Gate G4（Wave 3 後半: `WP-3B` ∥ `WP-3C` 合流時）** | **12** | **全 12 / 12 pkg ルート `dart analyze` = 0** ＋ `mise run web:check` 合格 | `stage3_architecture_and_purity_test.dart`（静的 `E3-1/3/4/6/7` 全件）＋ **`agent_workbench/test` 全件**（実デーモン E2E 含む） | `.exe` 再ビルド＆クリーン `PATH` 実観測（`WP-4A`）、As-Built 文書（`WP-4B`） | `45` / 0 行 |
| **Wave 4（`WP-4A` → `WP-4B` 完了時）** | **12** | **全 12 pkg `mise run check` = 0** ＋ 3 AOT `.exe` ＋ `stage3_*` 全件 ＋ クリーン `PATH` 実観測 ＋ As-Built 5 文書同期完了 | **全 12 pkg 全テストスイート完走** | **なし（独立受入 `fm-dev-acceptance` へ引渡）** | `45` / 0 行 |

> **設計判断規則および受け入れ判定との分離**:
> 競合優先順位・プロトコル／参加者解決規則・ゼロ副作用事前検証・ロック階層・状態失効の判断規則は [40_specification.md](./40_specification.md) §4 および各 `42_spec_*.md`（`[D-2701]`〜`[D-2714]`）を唯一の正本とし、WP 本文では独自表現に書き直さない。**WP の完了確認は作業結果の確認であり、REQ の `pass` 判定を代行しない。** 全 WP 完了後、独立した `fm-dev-acceptance` が別工程で最終判定を行う（§7）。

---

## 2. WP 一覧サマリ表

| WP | 目的・対応REQ | 入力・対象箇所（排他所有・Ring 0 編集禁止） | 成果・完了条件 | 依存・統合・確認 |
| :--- | :--- | :--- | :--- | :--- |
| **WP-1A**<br/>（`fm-dev-develop`） | コア（`domain`/`drivers`/`runtime`）からの `GroupChatOrchestrator` 撤去・予約プレフィックス精緻化・`'conference:'` Read-Only 隔離＆`sys_ask_persona` 遮断・`GroupChatRpcDelegate`・`deriveIsolatedReadOnlyChildConfig` 実装と `agent_kanban/test` モック追従<br/>対応: `REQ-01`, `REQ-06`, `REQ-07`<br/>設計: `[D-2701]`, `[D-2702]`, `[D-2703]`, `[D-2709]` | 入力: `28162b6`、`42_spec_core_*` `[D-2701]`〜`[D-2703]`、`42_spec_protocols_*` `[D-2709]`<br/>対象: `packages/agent_domain/{lib,test}/**`、`packages/agent_drivers/{lib,test}/**`、`packages/agent_runtime/{lib,test}/**`（`lib/src/chat/` ＆画像テスト削除含む）、`packages/agent_kanban/test/{board_step_limit_resume_and_auto_review,kanban_system_event_bus,kanban_system_service_lifecycle}_test.dart`（全 `pubspec.*`・`mise.toml` 編集禁止） | 旧 `lib/src/chat/` 完全削除、`'chat:direct:'`/`'chat:main'` 予約精緻化、`'chat:group'`＆`'conference:'` Read-Only 隔離、`GroupChatRpcDelegate`、`deriveIsolatedReadOnlyChildConfig`、`agent_kanban/test` 追従完了。`agent_acp` 以外の **10/11 pkg `dart analyze` = 0** ＆ 7 pkg テスト全件合格 | 依存: なし（即時開始可・直列単独）<br/>統合: **Gate G1**<br/>確認: 10 pkg `dart analyze`、7 pkg `dart test`、Ring 0 差分 0 |
| **WP-2A**<br/>（`fm-dev-develop`） | 12 パッケージ目 `packages/agent_conference` 新設（ワークスペース登録・`dart pub get` 独占）・3 プロトコル実行エンジン（`brainstorm` 100% 互換・`delphi`・`debate`）・`ConferenceRpcHandlers` と 3 プロトコル／画像テスト実装<br/>対応: `REQ-02`, `REQ-03`, `REQ-04`, `REQ-08`<br/>設計: `[D-2701]`, `[D-2704]`〜`[D-2707]`, `[D-2710]`, `[D-2714]` | 入力: Gate G1 ツリー、`git show 28162b6:<移設元>`、`42_spec_core_*` `[D-2704]`, `[D-2705]`、`42_spec_protocols_*` `[D-2706]`, `[D-2707]`、`42_spec_rpc_*` `[D-2710]`, `[D-2714]`<br/>対象: ルート `pubspec.yaml`、`pubspec.lock`、`mise.toml`、`packages/agent_conference/{pubspec.yaml,lib/**,test/**}`（**Wave 2 の `dart pub get` 単独所有**） | 12 pkg 登録・`dart pub get` 成功、他 4 Ring 1 依存 0 件、`brainstorm` 100% 互換、`delphi`（Stage 1 他者回答 0 件＋リアルタイム出力・Stage 2 統合）、`debate`（1/2/3/4+ 名ロール割当・予算配分）、不正 `protocol` ゼロ副作用拒否、`agent_conference` `analyze` = 0 ＆ 3 テストスイート合格 | 依存: Gate G1（直列単独）<br/>後続: `WP-2B`<br/>確認: `dart pub get`、`dart analyze packages/agent_conference`、`dart test packages/agent_conference/test` |
| **WP-2B**<br/>（`fm-dev-develop`） | エージェント起点 `discoverable` コマンド `conference_convene`（`ConferenceConveneRunner`・3 層再帰遮断・隔離 `conference:convene:*`・ミニ予算・単一スロット `ProviderExecutionQueue` 非デッドロック）と `ConferenceSystemService` 完成<br/>対応: `REQ-02`, `REQ-06`<br/>設計: `[D-2704]`, `[D-2708]`, `[D-2709]` | 入力: `WP-2A` 完了ツリー、`42_spec_core_*` `[D-2704]`、`42_spec_protocols_*` `[D-2708]`, `[D-2709]`<br/>対象: `packages/agent_conference/{lib,test}/**` のみ（`pubspec.*`・`mise.toml`・他 11 pkg 編集禁止、`dart pub get` 実行禁止） | `ConferenceSystemService`（Manifest・`GroupChatRpcDelegate`・`PersonaUsageGuard`・`hasActiveBotHomeJobs`・`conference.round.*` EventBus・`dispose()`）および `conference_convene` 完成。**11/12 pkg `dart analyze` = 0** ＆ `agent_conference/test` 全 4 スイート合格 | 依存: `WP-2A`（直列単独）<br/>統合: **Gate G2**<br/>確認: 11 pkg `dart analyze`、`dart test packages/agent_conference/test`、Ring 0 差分 0 |
| **WP-3A**<br/>（`fm-dev-develop`） | `packages/agent_acp` Composition Root 統合（`ConferenceSystemService` 配線・共有 `ChatRpcHandlers` 委譲・`WorkspaceRpcHandlers` デタッチ保護一本化・3 段階プロファイル `core`/`coding`/`full`・`context inspect`・CLI `/use group [protocol]` ＆ 非有効時 `@default` フォールバック）と結合／追従テスト<br/>対応: `REQ-01`, `REQ-02`, `REQ-04`, `REQ-05`, `REQ-06`<br/>設計: `[D-2701]`, `[D-2703]`, `[D-2710]`, `[D-2711]`, `[D-2713]` | 入力: Gate G2 ツリー、`42_spec_core_*` `[D-2701]`, `[D-2703]`、`42_spec_rpc_*` `[D-2710]`, `[D-2711]`, `[D-2713]`<br/>対象: `packages/agent_acp/pubspec.yaml`、`pubspec.lock`、`packages/agent_acp/lib/**`、`packages/agent_acp/test/**`（**除外**: `stage3_architecture_and_purity_test.dart`）（**Wave 3 の `dart pub get` 単独所有**） | `dart pub get` 成功、**ワークスペース全 12 pkg ルート `dart analyze` = 0**、フル 60 RPC 維持、非マウント時 `-32601` / `CONFERENCE_SERVICE_NOT_MOUNTED` ＆ 1:1 正常動作、CLI プロトコル切替＆`@default` フォールバック、新規結合テスト＋プロファイル追従 7 本＋既存 RPC/CLI 回帰全件合格 | 依存: Gate G2（直列単独）<br/>統合: **Gate G3**<br/>確認: `dart pub get`、ルート `dart analyze`（全 12 pkg）、`agent_acp/test`（`stage3_*` 除く）実行 |
| **WP-3B**<br/>（`fm-dev-develop`） | `stage3_architecture_and_purity_test.dart` の 12 パッケージ・5 Ring 1 対応拡張（`E3-1` / `E3-3` / `E3-4` / `E3-6` 5 Ring 1 相互 import 0 件＆旧 `chat` 不在 / `E3-7` `ConferenceSystemService` ＆ `conference_convene` / クリーン `PATH` 検査ケース）<br/>対応: `REQ-07`, `REQ-08`<br/>設計: `[D-2714]` | 入力: Gate G3 ツリー、`42_spec_rpc_*` `[D-2714]` §5.2<br/>対象: `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` の 1 ファイルのみ（全 `pubspec.*`・`mise.toml`・他ファイル編集禁止） | `E3-1`, `E3-3`, `E3-4`, `E3-6`（全 20 順序対の相互 import 0 件含む）, `E3-7`, クリーン `PATH` `conference` ケース実装完了、`dart analyze` = 0、静的 `E3-*` 検査グループ全件合格（`.exe` グループは `WP-4A` ビルド後に全件実行） | 依存: Gate G3（`WP-3C` と共有ツリー排他並列可）<br/>統合: **Gate G4**<br/>確認: `dart analyze`、静的 `E3-1/3/4/6/7` テスト実行 |
| **WP-3C**<br/>（`fm-dev-develop`） | Pure-Wire `packages/agent_workbench` 連携（`KanbanCliRunner` `'conference'` 追加・`/api/chat/group/send` `protocol` 検証＆転送・`#group-protocol` `<select>` UI・`'conference:'` 非チャット隔離・`mise run web:embed` 再生成）と Workbench テスト<br/>対応: `REQ-01`, `REQ-04`<br/>設計: `[D-2702]`, `[D-2712]` | 入力: Gate G3 ツリー、`42_spec_core_*` `[D-2702]` §2.2-3、`42_spec_rpc_*` `[D-2712]`<br/>対象: `packages/agent_workbench/{lib,web,test}/**` のみ（`packages/agent_workbench/pubspec.yaml`・ルート `pubspec.*`・`mise.toml`・他 11 pkg 編集禁止。**`mise run web:embed` 単独所有**） | `KanbanCliRunner` 5 サービス対応、`protocol` 転送＆HTTP 400 検証、`#group-protocol` UI、`kanban_ui_assets.dart` 同期（`mise run web:check` 合格）、非マウント時 `/api/state` 成立、`packages/agent_workbench/test` 全件（実デーモン E2E 含む）合格 | 依存: Gate G3（`WP-3B` と共有ツリー排他並列可）<br/>統合: **Gate G4**<br/>確認: `mise run web:embed`、`mise run web:check`、`dart analyze packages/agent_workbench`、`dart test packages/agent_workbench/test` |
| **WP-4A**<br/>（`fm-dev-tester`） | Windows 単体 AOT 3 `.exe` 再ビルド（`mise run build`）・`stage3_*` 全件・全 12 pkg `mise run check`・SDK 除外クリーン `PATH` 実動作観測・Ring 0 差分 0 行最終確認<br/>対応: `REQ-04`, `REQ-05`, `REQ-07`, `REQ-08`<br/>設計: `[D-2712]`, `[D-2713]`, `[D-2714]` | 入力: Gate G4 ツリー、`42_spec_rpc_*` `[D-2713]`, `[D-2714]`, §6<br/>対象: ビルド生成物 `build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe` のみ（**全ソース・テスト・文書編集厳禁**） | **`mise run build` → `stage3_*` 全件 → `mise run check`（12 pkg） → クリーン `PATH` 3 `.exe` 実観測 → `git diff 28162b6 -- packages/agent_kernel/` 空確認** の 5 段階すべてエラー 0 件・3 `.exe` SHA-256 記録 | 依存: Gate G4（直列単独）<br/>後続: `WP-4B`<br/>確認: 5 段階コマンド全件合格（`E1`, `E2`） |
| **WP-4B**<br/>（`fm-dev-release`） | As-Built 現行文書 5 本（`docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md`）同期<br/>対応: `REQ-09`<br/>設計: `[D-2714]` | 入力: `WP-4A` 完了ツリーおよび実測証跡、`42_spec_rpc_*` `[D-2714]` §5.3<br/>対象: `docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md` の 5 ファイルのみ（**`packages/**`・`build/*.exe`・`90_status.md` 編集厳禁**） | 12 pkg・コア 45 syscall・Ring 0 差分 0・`packages/agent_conference`（3 プロトコル・`conference_convene`・2 RPC・`chat_event`）・委譲境界・確定プロファイル・CLI/Web UI 仕様を実装＆実出力と矛盾なく同期、未実装候補と明確に区別 | 依存: `WP-4A`（直列単独）<br/>後続: 独立 `fm-dev-acceptance`（§7）<br/>確認: 実装・CLI 出力・テスト突合（`E3`）、`git status --porcelain packages/ build/` 空確認 |

---

## 3. Wave 依存関係 DAG・排他ファイル所有権・全ファイル割当照合

### 3.1 Wave / WP 依存関係 DAG

```mermaid
flowchart TD
  subgraph Wave1["Wave 1: コア純化・予約精緻化・Read-Only 隔離・委譲契約 & kanban/test 追従 (直列・10/11 pkg 閉鎖)"]
    WP1A["WP-1A (fm-dev-develop): domain / drivers / runtime 純化 + GroupChatRpcDelegate + deriveIsolatedReadOnlyChildConfig + kanban/test 追従 (D-2701..D-2703, D-2709)"]
    G1["Gate G1: Lv.2 implement 確認 (acp 以外 10/11 pkg analyze=0 & 7 pkg test 合格, Ring 0 差分 0)"]
  end

  subgraph Wave2["Wave 2: packages/agent_conference 新設・3 プロトコル・conference_convene (直列・12 pkg 化→11/12 pkg 閉鎖)"]
    WP2A["WP-2A (fm-dev-develop): agent_conference 新設 + pubspec/mise 登録 (dart pub get 独占) + brainstorm/delphi/debate + RPC ハンドラ + 3 テスト (D-2704..D-2707, D-2710, D-2714)"]
    WP2B["WP-2B (fm-dev-develop): conference_convene (3層遮断・隔離・非デッドロック) + ConferenceSystemService 完成 + サービス/convene テスト (D-2704, D-2708, D-2709)"]
    G2["Gate G2: Lv.2 implement 確認 (acp 以外 11/12 pkg analyze=0 & agent_conference 全 4 テスト合格, Ring 0 差分 0)"]
  end

  subgraph Wave3["Wave 3: agent_acp 統合配線 (全 12 pkg 閉鎖) → 純粋性検査 & Pure-Wire Workbench 並列仕上げ"]
    WP3A["WP-3A (fm-dev-develop): agent_acp Composition Root + 3段階プロファイル + CLI /use group [protocol] & @default フォールバック + 結合/追従テスト (D-2701, D-2703, D-2710, D-2711, D-2713)"]
    G3["Gate G3: Lv.2 implement 確認 (全 12 pkg ルート dart analyze=0, 60 RPC, agent_acp テスト合格, Ring 0 差分 0)"]
    WP3B["WP-3B (fm-dev-develop): stage3_architecture_and_purity_test.dart 12 pkg / 5 Ring 1 拡張 (D-2714)"]
    WP3C["WP-3C (fm-dev-develop): Pure-Wire agent_workbench ('conference' フラグ + #group-protocol + web:embed 独占 + 全テスト) (D-2702, D-2712)"]
    G4["Gate G4: Lv.2 implement 合流確認 (交差∅, 全 12 pkg analyze=0, web:check 合格, 静的 E3 合格, workbench 全テスト合格)"]
  end

  subgraph Wave4["Wave 4: 3 AOT ビルド・全体検証・クリーン PATH 観測 → As-Built 5 文書同期"]
    WP4A["WP-4A (fm-dev-tester): mise run build → stage3 全件 → mise run check (12 pkg) → クリーン PATH 実観測 → Ring 0 差分 0 (D-2712..D-2714)"]
    WP4B["WP-4B (fm-dev-release): docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md 同期 (D-2714)"]
  end

  ACC["別工程: 独立受け入れ判定 (fm-dev-acceptance) — REQ-01..REQ-09 合否確定"]

  WP1A --> G1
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

共有作業ツリー上での同一ファイル同時編集、`pubspec.lock` / `.dart_tool/package_config.json` 競合（複数 WP による同時 `dart pub get`）、および `kanban_ui_assets.dart` 生成競合（`mise run web:embed`）を構造的に排除する。なお本計画は並列実行数に依存せず、Wave 3 後半（`WP-3B` ∥ `WP-3C`）を直列実行しても同一の成果と確認条件が得られる。

| 実行フェーズ | 実行形態・対象 WP | 厳密な書き込み・削除許可範囲（禁止範囲含む） | 排他性・ツール独占保証 | 統合ゲート担当役・合流確認 |
| :--- | :--- | :--- | :--- | :--- |
| **Wave 1** | 直列単独: `WP-1A` | `packages/agent_domain/{lib,test}/**`、`packages/agent_drivers/{lib,test}/**`、`packages/agent_runtime/{lib,test}/**`、`packages/agent_kanban/test/{board_step_limit_resume_and_auto_review,kanban_system_event_bus,kanban_system_service_lifecycle}_test.dart`<br/>（**禁止**: `packages/agent_kernel/**`、全 `pubspec.*`、`mise.toml`、他パッケージ全般、`dart pub get`） | 単独稼働（同時 worker なし・`pubspec.lock` 変更なし） | **Lv.2 `implement` leader（Gate G1）**: Ring 0 差分 0・`agent_acp` 以外 10/11 pkg の `dart analyze` = 0 と 7 pkg `dart test` 合格を確認し Wave 2 へ |
| **Wave 2 前半** | 直列単独: `WP-2A` | ルート `pubspec.yaml`、`pubspec.lock`、`mise.toml`、`packages/agent_conference/**`（新規）<br/>（**禁止**: `packages/agent_kernel/**`、既存 11 pkg のコード・`pubspec.yaml` 全般） | 単独稼働（**12 パッケージ追加に伴うルート `pubspec.yaml` / `mise.toml` / `dart pub get` を単独独占**） | Lv.2 `implement` leader が `dart pub get` 成功・`packages/agent_conference` `analyze` = 0 ＆ 3 テストスイート合格・Ring 0 差分 0 を照合し `WP-2B` へ |
| **Wave 2 後半** | 直列単独: `WP-2B` | `packages/agent_conference/{lib,test}/**` のみ<br/>（**禁止**: `packages/agent_kernel/**`、全 `pubspec.*`、`mise.toml`、既存 11 pkg 全般、`dart pub get`） | 単独稼働（`WP-2A` の成果上に `conference_convene` ＆ `ConferenceSystemService` を積層） | **Lv.2 `implement` leader（Gate G2）**: Ring 0 差分 0・`agent_acp` 以外 **11/12 pkg の `dart analyze` = 0**・`agent_conference/test` 全 4 スイート合格を確認し `WP-3A` へ |
| **Wave 3 前半** | 直列単独: `WP-3A` | `packages/agent_acp/pubspec.yaml`、`pubspec.lock`、`packages/agent_acp/lib/**`、`packages/agent_acp/test/**`（**除外**: `stage3_architecture_and_purity_test.dart`）<br/>（**禁止**: `packages/agent_kernel/**`、`stage3_architecture_and_purity_test.dart`、他 11 pkg 全般） | 単独稼働（**`agent_acp` 依存追加に伴う `dart pub get` を単独独占**） | **Lv.2 `implement` leader（Gate G3）**: Ring 0 差分 0・**ルート `dart analyze` 全 12 pkg エラー・警告 0 件**・フル 60 RPC・`agent_acp/test`（`stage3_*` 除く）全件合格を確認し Wave 3 後半へ |
| **Wave 3 後半（並列可）** | **共有作業ツリー排他並列可**:<br/>`WP-3B` ∥ `WP-3C`<br/>（直列実行も可） | - **`WP-3B`**: `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` の 1 ファイルのみ<br/>- **`WP-3C`**: `packages/agent_workbench/{lib,web,test}/**` のみ（`packages/agent_workbench/pubspec.yaml` は編集禁止）<br/>（**共通禁止**: `packages/agent_kernel/**`、全 `pubspec.*`、`mise.toml`、`build/*`、`dart pub get`） | **$\text{Files}(\text{WP-3B}) \cap \text{Files}(\text{WP-3C}) = \emptyset$（重複 0 件）**<br/>`web/` 編集と **`mise run web:embed`（`kanban_ui_assets.dart` 再生成）は `WP-3C` 単独独占**（※ 並列実行時に `WP-3B` の `E3-4` スキャンと `WP-3C` の `web:embed` 書込が瞬時競合した場合に備え、Gate G4 で合流後に静的 `E3-*` と `mise run web:check` を再確認する） | **Lv.2 `implement` leader（Gate G4）**: 変更ファイル交差 `∅`・全 12 pkg `dart analyze` = 0・`mise run web:check` 合格・静的 `E3-1/3/4/6/7` 合格・`agent_workbench/test` 全件（実デーモン E2E 含む）合格を確認し Wave 4 へ |
| **Wave 4 前半** | 直列単独: `WP-4A` | `build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe`（`mise run build` 再生成のみ）<br/>（**禁止**: `packages/**`・`docs/**`・`pubspec.*`・`mise.toml` を含む全ソース・テスト・文書） | 単独稼働（**`mise run build` 単独独占**・全 12 pkg 検証・クリーン `PATH` 観測） | **Lv.2 `implement` leader**: 5 段階すべてエラー 0 件・3 `.exe` サイズ＆SHA-256・Ring 0 差分 0 行を確認し `WP-4B` へ |
| **Wave 4 後半** | 直列単独: `WP-4B` | `docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md` の 5 ファイルのみ<br/>（**禁止**: `packages/**`、`build/*.exe`、`docs/plan_20261226_ring1_conference/90_status.md`） | 単独稼働（`WP-4A` のバイナリ・テスト証跡の有効性を 100% 保持） | **Lv.2 `implement` leader**: `git status --porcelain packages/ build/` 空を確認し、`env_manifest.md` と `90_status.md` を更新して独立 `fm-dev-acceptance` 工程へ引き渡す |

### 3.3 `40_specification.md` §5 全対象ファイル → 排他担当 WP 割当総照合表（漏れ・重複ゼロ確認済み）

| 区分 | パッケージ / 領域 | 対象ファイル（[40_specification.md](./40_specification.md) §5 全件） | 排他担当 WP |
| :--- | :--- | :--- | :---: |
| **削除（2 件）** | `agent_runtime` | `lib/src/chat/group_chat_orchestrator.dart`（`lib/src/chat/` ごと削除）、`test/group_chat_image_and_mixed_vision_test.dart`（`28162b6` から `WP-2A` で移設） | **`WP-1A`** |
| **既存編集** | `agent_domain` | `lib/src/session_key.dart`、`test/session_key_context_dir_test.dart` | **`WP-1A`** |
| **既存編集** | `agent_drivers` | `lib/src/session/chat_timeline_store.dart`、`test/renewal_stores_and_browser_test.dart` | **`WP-1A`** |
| **既存編集** | `agent_runtime` | `lib/agent_runtime.dart`、`lib/src/prompts/agent_prompts.dart`、`lib/src/services/{service_registry,system_service}.dart`、`lib/src/actor_session_manager.dart`、`lib/src/session/{session_snapshot_mapper,chat_workspace_rebind_service}.dart`、`lib/src/syscalls/syscall_catalog.dart`、`lib/src/persona/persona_consult_runner.dart`、`lib/src/kernel_bootstrap.dart`、`test/{group_chat_and_rebind,service_registry_validation,syscall_catalog_and_access_guard}_test.dart` | **`WP-1A`** |
| **既存編集** | `agent_kanban` | `test/{board_step_limit_resume_and_auto_review,kanban_system_event_bus,kanban_system_service_lifecycle}_test.dart`（※ `_FullStubSystemServiceHost` は `noSuchMethod` 実装済みのため追加モックは左記 2 ホスト＋`AcpServer` / `_ScopedSystemServiceHost` で全数網羅） | **`WP-1A`** |
| **新規＋編集** | ワークスペース設定 | ルート `pubspec.yaml`、`mise.toml`（＋ `pubspec.lock` 更新）、`packages/agent_conference/pubspec.yaml` | **`WP-2A`** |
| **新規（9 件）** | `agent_conference`（Wave 2 前半） | `lib/agent_conference.dart`、`lib/src/{conference_protocol,group_chat_models,group_chat_orchestrator}.dart`、`lib/src/prompts/conference_prompts.dart`、`lib/src/rpc/conference_rpc_handlers.dart`、`test/{brainstorm_orchestrator,group_chat_image_and_mixed_vision,delphi_and_debate_protocols}_test.dart` | **`WP-2A`** |
| **新規（4 件）＋積層** | `agent_conference`（Wave 2 後半） | `lib/src/conference_system_service.dart`、`lib/src/convene/conference_convene_runner.dart`、`lib/src/syscalls/conference_command_specs.dart`、`test/conference_convene_and_service_test.dart`（および `lib/agent_conference.dart` 等の同一 pkg 直列積層更新） | **`WP-2B`** |
| **新規（1 件）＋既存編集** | `agent_acp`（`stage3_*` 除く） | `pubspec.yaml`（＋ `pubspec.lock` 更新）、`lib/src/acp_server.dart`、`lib/src/server/{acp_host_interfaces,acp_notification_broadcaster,acp_rpc_params,acp_runtime_container,chat_rpc_handlers,service_profile_resolver,session_prompt_rpc_handlers,workspace_rpc_handlers}.dart`、`lib/src/cli/{acp_cli_runner,cli_bot_persona_workspace_commands,cli_mode_and_session_state,cli_slash_commands,cli_turn_executor,context_inspect_subcommand}.dart`、新規 `test/conference_service_integration_test.dart`、追従 `test/{service_profile_resolver,four_config_matrix,context_inspect_tokens,no_kanban_mount_and_mock_service,observer_integration,growth_service_integration,acp_cli_profile_forwarding}_test.dart` | **`WP-3A`** |
| **既存編集** | `agent_acp`（純粋性検査） | `test/stage3_architecture_and_purity_test.dart` | **`WP-3B`** |
| **新規（1 件）＋既存編集** | `agent_workbench` | `lib/src/{kanban_cli_runner,kanban_acp_bridge,kanban_ui_assets}.dart`、`lib/src/bridge/bridge_chat_workspace_rpc_client.dart`、`lib/src/server/kanban_chat_workspace_routes.dart`、`web/index.html`、`web/js/04_pane_center_chat.js`、新規 `test/conference_protocol_and_unmounted_workbench_test.dart`、追従 `test/{kanban_cli_runner_profile,kanban_workbench_ui}_test.dart` | **`WP-3C`** |
| **再ビルド検証** | AOT 配布バイナリ | `build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe` | **`WP-4A`** |
| **既存編集** | As-Built 現行文書 | `docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md` | **`WP-4B`** |
| **編集厳禁** | Ring 0 TCB | **`packages/agent_kernel/**`（差分 0 行厳守）** | **全 WP 編集禁止** |

---

## 4. 要件（`REQ-01`〜`REQ-09`）および設計 ID（`D-2701`〜`D-2714`）トレーサビリティ表

### 4.1 要求（`REQ-01`〜`REQ-09`）→ 対象設計 ID・担当 WP マッピング（`90_status.md` 転記用）

| REQ ID | 要件要約（正本: `30_requirement.md`） | 対象設計 ID（正本: `40_specification.md`） | 担当 WP | 証跡区分 |
| :--- | :--- | :--- | :--- | :---: |
| **`REQ-01`** | コア（`agent_runtime` / `agent_acp`）からのグループ進行実装撤去・予約プレフィックス精緻化（`'chat:direct:'` / `'chat:main'`）・`'conference:'` Read-Only 隔離適用・1:1/Group 共有 RPC 委譲境界と `hasActiveBotHomeJobs` デタッチ保護一本化 | `D-2701, D-2702, D-2703, D-2709` | `WP-1A, WP-3A, WP-3C` | `E1`, `E3` |
| **`REQ-02`** | 12 パッケージ目 `packages/agent_conference`（`serviceId: 'conference'`）新設と既定 `brainstorm`（旧 `U-01`）プロトコルの 100% 後方互換維持（フル構成 60 RPC 維持） | `D-2704, D-2705, D-2710` | `WP-2A, WP-2B, WP-3A` | `E1`, `E3` |
| **`REQ-03`** | 新規議論プロトコル `delphi`（Stage 1 他者回答完全非混入の独立評価 → Stage 2 代表統合）および `debate`（1/2/3+ 名ロール割当 → 立論・反論・裁定）の実装、`chat:group` リアルタイム出力、不正 `protocol` `-32602` ゼロ副作用 Fail-Closed | `D-2706, D-2707` | `WP-2A` | `E1`, `E3` |
| **`REQ-04`** | ACP RPC（`group_chat_send.protocol`）・CLI（`/use group [brainstorm\|delphi\|debate]`・非マウント時 `@default` フォールバック）・Pure-Wire Web Workbench（`KanbanCliRunner` `'conference'`・`#group-protocol`・`web:embed`）全経路連携と非マウント時 `-32601` / `CONFERENCE_SERVICE_NOT_MOUNTED` Fail-Closed | `D-2703, D-2710, D-2711, D-2712` | `WP-2A, WP-3A, WP-3C, WP-4A` | `E1`, `E2` |
| **`REQ-05`** | 1-exe 起動プロファイル確定（`core` / `coding` / `full`）、`--enable/disable-service conference` 構成マトリクス、`status` / ゼロ HTTP `context inspect` 診断 | `D-2710, D-2713` | `WP-3A, WP-4A` | `E1`, `E2` |
| **`REQ-06`** | エージェント起点の小会議招集コマンド `conference_convene`（`discoverable` 1 件、3 層再帰遮断、隔離 `conference:convene:*`・`chat:group` 無汚染・Read-Only・ミニ予算・単一スロット `ProviderExecutionQueue` 非デッドロック・Quota 単一消費・JSON 往復） | `D-2702, D-2708, D-2709` | `WP-1A, WP-2B, WP-3A` | `E1`, `E3` |
| **`REQ-07`** | Ring 0（`packages/agent_kernel/`）差分 0 行・コア固定 45 syscall 不変・`E3-1` / `E3-3` / `E3-4` / `E3-6`（5 Ring 1 相互 import 0 件）/ `E3-7`（`ConferenceSystemService` ＆ `conference_convene` 契約）の 12 パッケージ拡張 | `D-2701, D-2714` | `WP-1A, WP-3B, WP-4A` | `E1`, `E3` |
| **`REQ-08`** | Windows 単体 AOT 3 `.exe` 再ビルド（`mise run build` / `mise run check`）と SDK 除外クリーン `PATH` 検証 | `D-2714` | `WP-2A, WP-3B, WP-4A` | `E1`, `E2` |
| **`REQ-09`** | As-Built 5 文書（`docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md`）同期 | `D-2714` | `WP-4B` | `E3` |

### 4.2 設計 ID（`D-2701`〜`D-2714`）逆引き確認（全 14 件漏れゼロ）

| 設計 ID | 担当 WP | 設計 ID | 担当 WP | 設計 ID | 担当 WP |
| :---: | :--- | :---: | :--- | :---: | :--- |
| `D-2701` | `WP-1A, WP-2A, WP-3A` | `D-2706` | `WP-2A` | `D-2711` | `WP-3A` |
| `D-2702` | `WP-1A, WP-3C` | `D-2707` | `WP-2A` | `D-2712` | `WP-3C, WP-4A` |
| `D-2703` | `WP-1A, WP-3A` | `D-2708` | `WP-2B` | `D-2713` | `WP-3A, WP-4A` |
| `D-2704` | `WP-2A, WP-2B` | `D-2709` | `WP-1A, WP-2B` | `D-2714` | `WP-2A, WP-3B, WP-4A, WP-4B` |
| `D-2705` | `WP-2A` | `D-2710` | `WP-2A, WP-3A` | — | — |

---

## 5. 各ワークパッケージ詳細定義

### WP-1A: コア（`domain` / `drivers` / `runtime`）純化・Read-Only 合議隔離・`GroupChatRpcDelegate`・`deriveIsolatedReadOnlyChildConfig` ＆ `agent_kanban/test` 追従

- **WP-ID / 目的 / 対応REQ**: `WP-1A`（担当役: `fm-dev-develop`） / コアパッケージからグループ進行オーケストレータ・固有プロンプトを撤去し、予約セッションプレフィックス精緻化・`'chat:group'` ＆ `'conference:'` Read-Only 安全隔離・`sys_ask_persona` 遮断・`GroupChatRpcDelegate`・`KernelBootstrap.deriveIsolatedReadOnlyChildConfig` を実装のうえ、`agent_kanban/test` の旧参照と `SystemServiceHost` モックを追従させ、`agent_acp` 以外の既存 10/11 パッケージを閉鎖する / `REQ-01`, `REQ-06`, `REQ-07`（設計 ID: `[D-2701]`, `[D-2702]`, `[D-2703]`, `[D-2709]`）
- **必要な入力・参照版**: 基準ソース版 `28162b6`、[40_specification.md](./40_specification.md) §4・§5、[42_spec_core_decoupling_and_conference_service.md](./42_spec_core_decoupling_and_conference_service.md) `[D-2701]`〜`[D-2703]`、[42_spec_protocols_and_convene.md](./42_spec_protocols_and_convene.md) `[D-2709]` §4.1
- **変更する範囲と維持する振る舞い**:
  - **削除（移設元・`git show 28162b6:<path>` に保全）**:
    - `packages/agent_runtime/lib/src/chat/group_chat_orchestrator.dart`（`packages/agent_runtime/lib/src/chat/` ディレクトリごと完全削除）
    - `packages/agent_runtime/test/group_chat_image_and_mixed_vision_test.dart`
  - **編集**:
    - `packages/agent_domain/lib/src/session_key.dart`, `packages/agent_domain/test/session_key_context_dir_test.dart`（`[D-2702]` §2.2-1：`SessionKey.isGroupChatContextId` / `isGroupChatContext`）
    - `packages/agent_drivers/lib/src/session/chat_timeline_store.dart`, `packages/agent_drivers/test/renewal_stores_and_browser_test.dart`（`[D-2702]` §2.2-3：`groupStreamContextId = 'chat:group'`、`resolveStreamContextId` の `'conference:'` 非チャット除外）
    - `packages/agent_runtime/lib/agent_runtime.dart`（`group_chat_orchestrator.dart` export 削除）
    - `packages/agent_runtime/lib/src/prompts/agent_prompts.dart`（`[D-2701]` §1.1：`buildGroupMentionTurnPrompt` / `buildGroupRoundRobinIntentPrompt` 削除、`groupChatExecutionPolicyNote` は維持）
    - `packages/agent_runtime/lib/src/services/service_registry.dart`（`[D-2702]` §2.1・§2.2-5：`_reservedSessionKeyPrefixes` 精緻化、`_BoundServiceCommandResolver` の `isConsultSession` / `isGroupChatSession` 伝播）
    - `packages/agent_runtime/lib/src/services/system_service.dart`（`[D-2703]` §3.1：`GroupChatRpcDelegate`、`ServiceHostExtensions.registerGroupChatRpcDelegate`）
    - `packages/agent_runtime/lib/src/actor_session_manager.dart`, `packages/agent_runtime/lib/src/session/session_snapshot_mapper.dart`, `packages/agent_runtime/lib/src/session/chat_workspace_rebind_service.dart`（`[D-2702]` §2.2-2：`SessionKey.isGroupChatContextId` 統一）
    - `packages/agent_runtime/lib/src/syscalls/syscall_catalog.dart`, `packages/agent_runtime/lib/src/persona/persona_consult_runner.dart`, `packages/agent_runtime/lib/src/kernel_bootstrap.dart`（`[D-2702]` §2.2-4：`sys_ask_persona` `allowedInGroupChat: false` ＆ `isGroupChatSession` 拒否、および `[D-2709]` §4.1：`deriveIsolatedReadOnlyChildConfig`）
    - `packages/agent_runtime/test/group_chat_and_rebind_test.dart`（L499-739 の `GroupChatOrchestrator` グループを除去し、`'conference:'` Read-Only 隔離・スナップショット復元・`workspace_switch` 再束縛・`sys_ask_persona` 拒否テストを追加）
    - `packages/agent_runtime/test/service_registry_validation_test.dart`（`'chat:direct:sub'` / `'chat:main'` 衝突検証＋`'chat:group'` / `'conference:'` 所有許可検証）
    - `packages/agent_runtime/test/syscall_catalog_and_access_guard_test.dart`（`groupChatDeniedSyscalls` 期待集合に `'sys_ask_persona'` 追加）
    - `packages/agent_kanban/test/board_step_limit_resume_and_auto_review_test.dart`（`[D-2701]` §1.1：L333-355 の `GroupChatOrchestrator` 直接生成を `ActorSessionManager` の `contextId: 'chat:group'` セッションに対する 1on1 GUI モデル非漏洩アサートへ置換）
    - `packages/agent_kanban/test/{kanban_system_event_bus,kanban_system_service_lifecycle}_test.dart`（`[D-2703]` §3.1：`registerGroupChatRpcDelegate` 空スタブ追加）
  - **編集禁止**: **`packages/agent_kernel/**`（Ring 0 差分 0 行）**、全 `pubspec.*`、`mise.toml`、`packages/agent_acp/**`、`packages/agent_workbench/**`、`packages/agent_kanban/lib/**`
  - **維持する振る舞い**: コア固定 45 syscall 不変、1:1 セッション（`'chat:direct:*'`, `'chat:main'`, `'consult:'`, `'default'`）のコア予約保護、`AgentPrompts.groupChatExecutionPolicyNote` および `extraGroupChatActionHints` 合成機構、通常／カンバンセッションからの `sys_ask_persona` 正常動作。
- **作る成果**:
  1. `GroupChatOrchestrator` 等の進行ポリシー固有シンボルが 0 件となったコア 5 パッケージと、`GroupChatRpcDelegate` / `deriveIsolatedReadOnlyChildConfig` 汎用契約。
  2. `'chat:group'`・`'conference:'` Read-Only 安全隔離・予約プレフィックス精緻化の単体テストおよび追従済み `agent_kanban/test`。
- **開始条件・依存**: なし（`implement` 開始直後に即時着手可能）。
- **完了条件・確認方法**:
  - `dart analyze packages/agent_wire packages/agent_kernel packages/agent_domain packages/agent_drivers packages/agent_runtime packages/agent_kanban packages/agent_shared_board packages/agent_observer packages/agent_growth packages/agent_workbench` がエラー・警告 0 件（10/11 pkg 閉鎖）。
  - `dart test packages/agent_domain/test packages/agent_drivers/test packages/agent_runtime/test packages/agent_kanban/test packages/agent_shared_board/test packages/agent_observer/test packages/agent_growth/test` が全件合格。
  - `git diff 28162b6 -- packages/agent_kernel/` が空。
- **統合先・後続への引き渡し**: **Gate G1**（Lv.2 `implement` leader が 10/11 pkg 閉鎖と Ring 0 差分 0 を確認後、`WP-2A` を起動）。
- **未実施・未解決**: なし。

---

### WP-2A: `packages/agent_conference` 新設（12 パッケージ登録）・3 プロトコル実行エンジン（`brainstorm` / `delphi` / `debate`）・RPC ハンドラ

- **WP-ID / 目的 / 対応REQ**: `WP-2A`（担当役: `fm-dev-develop`） / 12 パッケージ目 `packages/agent_conference` を新設してルート `pubspec.yaml` と `mise.toml` に登録し、既定 `brainstorm` 100% 後方互換・`delphi`（Stage 1 他者回答完全非混入＋リアルタイム出力・Stage 2 統合）・`debate`（1/2/3/4+ 名ロール割当・予算内進行）の 3 プロトコル実行エンジンと `ConferenceRpcHandlers`、および移設・新規の 3 テストスイートを完成させる / `REQ-02`, `REQ-03`, `REQ-04`, `REQ-08`（設計 ID: `[D-2701]`, `[D-2704]`〜`[D-2707]`, `[D-2710]`, `[D-2714]`）
- **必要な入力・参照版**: Gate G1 通過ツリー、移設元正本 `git show 28162b6:packages/agent_runtime/lib/src/chat/group_chat_orchestrator.dart`・`git show 28162b6:packages/agent_runtime/lib/src/prompts/agent_prompts.dart`・`git show 28162b6:packages/agent_runtime/test/{group_chat_and_rebind,group_chat_image_and_mixed_vision}_test.dart`、[40_specification.md](./40_specification.md) §4、[42_spec_core_decoupling_and_conference_service.md](./42_spec_core_decoupling_and_conference_service.md) `[D-2704]` §4.1・`[D-2705]`、[42_spec_protocols_and_convene.md](./42_spec_protocols_and_convene.md) `[D-2706]`, `[D-2707]`、[42_spec_rpc_cli_workbench_and_purity.md](./42_spec_rpc_cli_workbench_and_purity.md) `[D-2710]` §1.1・`[D-2714]` §5.3
- **変更する範囲と維持する振る舞い**:
  - **編集（ワークスペース設定・`dart pub get` 単独独占）**:
    - ルート `pubspec.yaml`（`workspace:` に `- packages/agent_conference` 追加）、`pubspec.lock`（`dart pub get`）
    - `mise.toml`（`[D-2714]` §5.3：`pub:get` / `analyze` / `test` 説明文 12 pkg 化、`build:daemon` / `build:cli` の `sources` に `"packages/agent_conference/**/*.dart"`、`test` タスクに `packages/agent_conference/test` 追加）
  - **新規作成**:
    - `packages/agent_conference/pubspec.yaml`（`[D-2704]` §4.1：コア `agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`, `path` のみ依存。**`dev_dependencies` を含め他 4 Ring 1 パッケージ・`agent_acp`・`agent_workbench` への依存は厳禁**）
    - `packages/agent_conference/lib/agent_conference.dart`（公開バレル）
    - `packages/agent_conference/lib/src/conference_protocol.dart`（`[D-2706]`, `[D-2707]`, `[D-2709]`：`ConferenceProtocol`, `DebateRole`, `ConferenceConveneBudget`、参加者・代表役解決ヘルパ）
    - `packages/agent_conference/lib/src/group_chat_models.dart`（`[D-2705]`, `[D-2706]`：`GroupChatEvent`, `GroupChatResult`［`protocol` 追加］）
    - `packages/agent_conference/lib/src/prompts/conference_prompts.dart`（`[D-2701]`, `[D-2706]`, `[D-2707]`：旧 `buildGroup*` 移設＋`delphi` Stage 1/Stage 2＋`debate` 1/2/3/4+ ロール別プロンプト）
    - `packages/agent_conference/lib/src/group_chat_orchestrator.dart`（`[D-2705]`, `[D-2706]`, `[D-2707]`：3 プロトコル対応 `GroupChatOrchestrator`）
    - `packages/agent_conference/lib/src/rpc/conference_rpc_handlers.dart`（`[D-2710]` §1.1：`_fm_agent_os/group_chat_send`, `_fm_agent_os/group_chat_cancel`）
    - `packages/agent_conference/test/brainstorm_orchestrator_test.dart`（`28162b6` `group_chat_and_rebind_test.dart` L499-739 移設＋1on1 GUI モデル非漏洩＋`extraGroupChatActionHints` 自動注入検証）
    - `packages/agent_conference/test/group_chat_image_and_mixed_vision_test.dart`（`28162b6` `agent_runtime/test/` から完全移設）
    - `packages/agent_conference/test/delphi_and_debate_protocols_test.dart`（`REQ-03` 全境界：[42_spec_protocols_and_convene.md](./42_spec_protocols_and_convene.md) §5 `REQ-03` 項目 1〜4）
  - **編集禁止**: **`packages/agent_kernel/**`**、既存 11 パッケージのコード・`pubspec.yaml` 全般
  - **維持する振る舞い**: [30_requirement.md](./30_requirement.md) `REQ-02` AC2 a)〜f) の `brainstorm` 全仕様（ゼロ副作用事前検証、`ECONFLICT: GROUP_CHAT_ALREADY_ACTIVE` と `interrupt: true`、`@mention` 連鎖＋ラウンドロビン `[PASS]` 抑制・非消費・`converged_all_pass`、`maxBotTurns` `1..30` 既定 `6`、EXIF 除去＆`VISION_NOT_SUPPORTED` 未読画像保護 RV-002 反例 A/B/C、`extraGroupChatActionHints`、`chat_event` 互換）、`stdout` 直接参照ゼロ（`E3-3`）。
- **作る成果**:
  1. 12 パッケージ登録・`dart pub get` 完走済みの `packages/agent_conference` 基盤と 3 プロトコル実行エンジン＋RPC ハンドラ。
  2. `brainstorm` / 画像混在保護 / `delphi`（モック LLM 受信 `messages` の当該ラウンド他者回答 0 件厳密アサート含む）/ `debate`（1/2/3/4+ 名ロール割当・縮退境界）/ 不正 `protocol` ゼロ副作用拒否を実証する 3 テストスイート。
- **開始条件・依存**: Gate G1 通過（直列単独）。
- **完了条件・確認方法**:
  - `dart pub get` 成功。
  - `dart analyze packages/agent_conference` がエラー・警告 0 件。
  - `dart test packages/agent_conference/test`（3 スイート全件）が合格。
  - `packages/agent_conference/pubspec.yaml` および `lib/` に他 4 Ring 1 パッケージ参照が 0 件、`git diff 28162b6 -- packages/agent_kernel/` が空。
- **統合先・後続への引き渡し**: `WP-2B` へ引き渡し。
- **未実施・未解決**: なし。

---

### WP-2B: エージェント起点 `conference_convene`（`ConferenceConveneRunner`・3 層再帰遮断）と `ConferenceSystemService` 完成

- **WP-ID / 目的 / 対応REQ**: `WP-2B`（担当役: `fm-dev-develop`） / `discoverable` コマンド `conference_convene`（3 層 Fail-Closed 再帰／権限外遮断、隔離 Read-Only `conference:convene:<id>`、`chat:group` 無汚染、ミニ予算、単一スロット `ProviderExecutionQueue` 非デッドロック、JSON 応答）と `ConferenceSystemService`（Manifest、`GroupChatRpcDelegate`、`PersonaUsageGuard`、`hasActiveBotHomeJobs`、`conference.round.*` EventBus、`dispose()`）を実装し、`packages/agent_conference` を完全閉鎖する / `REQ-02`, `REQ-06`（設計 ID: `[D-2704]`, `[D-2708]`, `[D-2709]`）
- **必要な入力・参照版**: `WP-2A` 完了ツリー、[40_specification.md](./40_specification.md) §4、[42_spec_core_decoupling_and_conference_service.md](./42_spec_core_decoupling_and_conference_service.md) `[D-2704]` §4.2、[42_spec_protocols_and_convene.md](./42_spec_protocols_and_convene.md) `[D-2708]`, `[D-2709]`
- **変更する範囲と維持する振る舞い**:
  - **新規作成**:
    - `packages/agent_conference/lib/src/syscalls/conference_command_specs.dart`（`[D-2708]`：`ServiceCommandSpec(name: 'conference_convene')`、`kConferenceConveneInputSchema`、`kConferenceConveneExample`、引数事前検証、3 層ガード）
    - `packages/agent_conference/lib/src/convene/conference_convene_runner.dart`（`[D-2709]`：`deriveIsolatedReadOnlyChildConfig` による短命インメモリ `KernelBootstrap`、3 プロトコル実行、ミニ予算 `quota_reached` 部分回収、親 `cancelToken` 連動、`finally` 全 `dispose()`）
    - `packages/agent_conference/lib/src/conference_system_service.dart`（`[D-2704]` §4.2：`ConferenceSystemService` Manifest・`mountWith`・`GroupChatRpcDelegate`・`PersonaUsageGuard` `PERSONA_IN_USE`・`hasActiveBotHomeJobs`・`contributeToSession`・`contributeStatus`・`conference.round.{started,completed}` EventBus・冪等 `dispose()`）
    - `packages/agent_conference/test/conference_convene_and_service_test.dart`（[42_spec_core_decoupling_and_conference_service.md](./42_spec_core_decoupling_and_conference_service.md) §6 `REQ-02` 項目 1 ＆ [42_spec_protocols_and_convene.md](./42_spec_protocols_and_convene.md) §5 `REQ-06` 項目 1〜4）
  - **編集（`packages/agent_conference/lib/**` 内のみ）**:
    - `packages/agent_conference/lib/agent_conference.dart`（新規クラス export 追加）および必要に応じた `group_chat_orchestrator.dart` / `conference_prompts.dart` / `conference_rpc_handlers.dart` の EventBus・共通プロトコル連携調整
  - **編集禁止**: **`packages/agent_kernel/**`**、全 `pubspec.*`、`mise.toml`、他 11 パッケージ全般、`dart pub get` 実行禁止
  - **維持する振る舞い**: `WP-2A` で確立した 3 プロトコル `chat:group` 全テスト合格、`conference_convene` 実行時の `chat:group` タイムライン書込 0 件・`_fm_agent_os/chat_event` 送出 0 件・`.agent_os/sessions/` ファイル残留 0 件・`GrowthCoordinator` 蒸留発火 0 件、ロック階層（`E3-2`）と `stdout` 純粋性（`E3-3`）。
- **作る成果**:
  1. 完成した `ConferenceSystemService`・`ConferenceConveneRunner`・`conference_convene` コマンド仕様一式。
  2. サービスライフサイクル・`PersonaUsageGuard`・`hasActiveBotHomeJobs`・3 層再帰遮断・単一スロット `ProviderExecutionQueue` 非デッドロック・Quota 単一消費＆JSON 往復を実証する `conference_convene_and_service_test.dart`。
- **開始条件・依存**: `WP-2A` 完了（直列単独）。
- **完了条件・確認方法**:
  - `dart analyze packages/agent_wire packages/agent_kernel packages/agent_domain packages/agent_drivers packages/agent_runtime packages/agent_kanban packages/agent_shared_board packages/agent_observer packages/agent_growth packages/agent_conference packages/agent_workbench` がエラー・警告 0 件（11/12 pkg 閉鎖）。
  - `dart test packages/agent_conference/test`（全 4 スイート）が全件合格。
  - `git diff 28162b6 -- packages/agent_kernel/` が空。
- **統合先・後続への引き渡し**: **Gate G2**（Lv.2 `implement` leader が 11/12 pkg 閉鎖と `agent_conference` 全 4 スイート合格を確認後、`WP-3A` を起動）。
- **未実施・未解決**: なし。

---

### WP-3A: `packages/agent_acp` Composition Root 統合・3 段階プロファイル・CLI プロトコル切替＆`@default` フォールバック・結合／追従テスト

- **WP-ID / 目的 / 対応REQ**: `WP-3A`（担当役: `fm-dev-develop`） / `packages/agent_acp` から旧 `GroupChatOrchestrator` 直接保持を撤去して `ConferenceSystemService` と `GroupChatRpcDelegate` を配線し、3 段階プロファイル（`core` / `coding` / `full`）・`context inspect`・CLI `/use group [brainstorm|delphi|debate]` ＆ 非有効時 `@default` 初期ターゲットフォールバックを実装して **ワークスペース全 12 パッケージの `dart analyze` を完全閉鎖**し、結合・追従テストを完成させる / `REQ-01`, `REQ-02`, `REQ-04`, `REQ-05`, `REQ-06`（設計 ID: `[D-2701]`, `[D-2703]`, `[D-2710]`, `[D-2711]`, `[D-2713]`）
- **必要な入力・参照版**: Gate G2 通過ツリー、[40_specification.md](./40_specification.md) §4、[42_spec_core_decoupling_and_conference_service.md](./42_spec_core_decoupling_and_conference_service.md) `[D-2701]` §1.1・`[D-2703]` §3.1〜§3.2、[42_spec_rpc_cli_workbench_and_purity.md](./42_spec_rpc_cli_workbench_and_purity.md) `[D-2710]`, `[D-2711]`, `[D-2713]`
- **変更する範囲と維持する振る舞い**:
  - **新規作成**:
    - `packages/agent_acp/test/conference_service_integration_test.dart`（`REQ-01`, `REQ-04`, `REQ-05`, `REQ-06`：マウント時 3 プロトコル `group_chat_send`/`cancel`/`chat_event` 往復、非マウント時 `group_chat_send`/`cancel` `-32601` ＆ `chat_history`/`chat_new_session(mode: 'group')` `-32602 CONFERENCE_SERVICE_NOT_MOUNTED` ＆ `mode: 'single'` / 1:1 `session/prompt` 正常動作、アクティブ合議中の `workspace_switch(detachBotHome: true)` `BOT_JOBS_ACTIVE`、CLI `/use group [brainstorm|delphi|debate]` 切替・状態保持・不正値無変更拒否、CLI `--profile coding` / `--disable-service conference` Bot Mode 起動時 `@default` フォールバック、および `AcpServer` セッションでの `sys_service_list` / `sys_service_describe` / `sys_service_call(conference_convene)` 往復）
  - **編集（`dart pub get` 単独独占）**:
    - `packages/agent_acp/pubspec.yaml`（`agent_conference:` workspace 依存追加）、`pubspec.lock`（`dart pub get`）
    - `packages/agent_acp/lib/src/acp_server.dart`（`[D-2701]`, `[D-2703]`, `[D-2710]`：`groupChatOrchestrator` 撤去、`registerGroupChatRpcDelegate` ＆ `_ScopedSystemServiceHost` 委譲、`ConferenceSystemService` マウント・逆順 `dispose()`）
    - `packages/agent_acp/lib/src/server/{acp_host_interfaces,acp_notification_broadcaster,acp_rpc_params,acp_runtime_container,chat_rpc_handlers,service_profile_resolver,session_prompt_rpc_handlers,workspace_rpc_handlers}.dart`（`[D-2701]`, `[D-2703]`, `[D-2713]`）
    - `packages/agent_acp/lib/src/cli/{acp_cli_runner,cli_bot_persona_workspace_commands,cli_mode_and_session_state,cli_slash_commands,cli_turn_executor,context_inspect_subcommand}.dart`（`[D-2710]`, `[D-2711]`, `[D-2713]`）
    - `packages/agent_acp/test/{service_profile_resolver,four_config_matrix,context_inspect_tokens,no_kanban_mount_and_mock_service,observer_integration,growth_service_integration,acp_cli_profile_forwarding}_test.dart`（`[D-2713]` §3 の全 7 本：5 サービス構成・`conference` `estimatedToolSchemaTokens == 0` ＆ `estimatedServiceIndexTokens > 0`・構成マトリクス追従）
  - **編集禁止**: **`packages/agent_kernel/**`**、**`packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（`WP-3B` 排他担当）**、他 11 パッケージ全般
  - **維持する振る舞い**: AcpServer フル構成 **60 RPC ルート**不変、コア固定 45 syscall 不変、`ServiceProfile.coding` の Segment 0 トークンベースライン不変、既存 CLI `/use`・`/use group` 出力の部分文字列互換（`'[Target] current=group (chat:group)'`, `'Switched to group chat (chat:group).'`）、既存 `acp_image_prompt_and_group_chat_test`・`acp_renewal_rpc_test`・`cli_mode_and_routing_test` 等の 100% 回帰維持。
- **作る成果**:
  1. 12 パッケージ全体がクリーンに統合された `packages/agent_acp` Composition Root・プロファイル・CLI 実装。
  2. 新規 `conference_service_integration_test.dart` ＋ 追従 7 テスト ＋ 既存 `agent_acp` 全 RPC/CLI 回帰テストの合格。
- **開始条件・依存**: Gate G2 通過（直列単独）。
- **完了条件・確認方法**:
  - `dart pub get` 成功。
  - **ワークスペースルート `dart analyze`（全 12 パッケージ）がエラー・警告 0 件**。
  - `packages/agent_acp/test/` 配下のテスト一式（`stage3_architecture_and_purity_test.dart` を除く全件：`conference_service_integration_test.dart`, 追従 7 本, `acp_rpc_router_and_syscall_catalog_test.dart`, `acp_image_prompt_and_group_chat_test.dart`, `acp_renewal_rpc_test.dart`, `cli_mode_and_routing_test.dart`, `cli_personas_history_workspace_test.dart`, `cli_foundation_fixes_and_rpc_test.dart`, `cli_image_attachment_test.dart` 等）が全件合格。
  - `git diff 28162b6 -- packages/agent_kernel/` が空。
- **統合先・後続への引き渡し**: **Gate G3**（Lv.2 `implement` leader が全 12 pkg `dart analyze` = 0・60 RPC・Ring 0 差分 0 を確認後、Wave 3 後半 `WP-3B` ∥ `WP-3C` を起動）。
- **未実施・未解決**: なし。

---

### WP-3B: `stage3_architecture_and_purity_test.dart` の 12 パッケージ・5 Ring 1 対応拡張

- **WP-ID / 目的 / 対応REQ**: `WP-3B`（担当役: `fm-dev-develop`） / アーキテクチャ純粋性・契約検査スイートを 12 パッケージ・5 Ring 1 構成へ拡張し、`E3-1`・`E3-3`・`E3-4`・`E3-6`（コア 5＋Workbench 非依存、旧 `agent_runtime/lib/src/chat` 不在、全 5 Ring 1 相互 import 0 件）・`E3-7`（`ConferenceSystemService` ＆ `conference_convene` Manifest・JSON ラウンドトリップ）およびクリーン `PATH` `conference` 検査ケースを実装する / `REQ-07`, `REQ-08`（設計 ID: `[D-2714]`）
- **必要な入力・参照版**: Gate G3 通過ツリー、[42_spec_rpc_cli_workbench_and_purity.md](./42_spec_rpc_cli_workbench_and_purity.md) `[D-2714]` §5.2
- **変更する範囲と維持する振る舞い**:
  - **編集可**: `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` の **1 ファイルのみ**
  - **編集禁止**: **`packages/agent_kernel/**`**、`packages/agent_workbench/**`、全 `lib/**`、全 `pubspec.*`、`mise.toml`、`build/*`、`dart pub get`・`mise run web:embed` 実行禁止
  - **維持する振る舞い**: 既存の `E3-1`〜`E3-7` 全検査を一切緩和せず拡張する（`agent_wire` の正当な `AcpMethods.groupChatSend` / `groupChatCancel` / `AcpNotifications.chatEvent` 定数定義やコア汎用 Read-Only 隔離機構への誤爆ゼロを維持）。
- **作る成果**: `[D-2714]` §5.2 の項目 1〜6 をすべて実装した `stage3_architecture_and_purity_test.dart`。
- **開始条件・依存**: Gate G3 通過（`WP-3C` と共有作業ツリー排他並列可）。
- **完了条件・確認方法**:
  - `dart analyze packages/agent_acp/test/stage3_architecture_and_purity_test.dart` がエラー・警告 0 件。
  - `.exe` 非依存の静的アーキテクチャ検査グループ（`E3-1`, `E3-3`, `E3-4`, `E3-6`, `E3-7` 等）が全件合格（※ ビルド済み `.exe` を要するグループは `WP-4A` の `mise run build` 直後に全件実行する）。
- **統合先・後続への引き渡し**: **Gate G4**。
- **未実施・未解決**: なし。

---

### WP-3C: Pure-Wire `packages/agent_workbench` の `conference` フラグ・`#group-protocol` UI・`web:embed` 同期と全テスト検証

- **WP-ID / 目的 / 対応REQ**: `WP-3C`（担当役: `fm-dev-develop`） / Pure-Wire 制約（`agent_wire` のみ依存）を厳守したまま、`KanbanCliRunner` の `'conference'` サービス ID 対応、`/api/chat/group/send` および Bridge RPC クライアントの `protocol` 検証・転送、`#group-controls-bar` の `<select id="group-protocol">` UI、`04_pane_center_chat.js` の `'conference:'` 非チャット隔離＆選択プロトコル送信、`mise run web:embed` による `kanban_ui_assets.dart` 再生成、および Workbench テスト一式を完成させる / `REQ-01`, `REQ-04`（設計 ID: `[D-2702]`, `[D-2712]`）
- **必要な入力・参照版**: Gate G3 通過ツリー、[42_spec_core_decoupling_and_conference_service.md](./42_spec_core_decoupling_and_conference_service.md) `[D-2702]` §2.2-3、[42_spec_rpc_cli_workbench_and_purity.md](./42_spec_rpc_cli_workbench_and_purity.md) `[D-2712]` §3
- **変更する範囲と維持する振る舞い**:
  - **新規作成**:
    - `packages/agent_workbench/test/conference_protocol_and_unmounted_workbench_test.dart`（`/api/chat/group/send` での `brainstorm` / `delphi` / `debate` 転送・省略時 `'brainstorm'`・不正 `protocol` 型／文字列の RPC 送信前 HTTP 400 拒否、および `conference` 非マウント［`group_chat_send`/`cancel` `-32601`、`chat_history(mode: 'group')` `-32602`］時の `GET /api/state` 正常取得テスト）
  - **編集（`mise run web:embed` 単独独占）**:
    - `packages/agent_workbench/lib/src/kanban_cli_runner.dart`（`_allowedServiceIds` に `'conference'` 追加、help 文言 5 サービス化）
    - `packages/agent_workbench/lib/src/kanban_acp_bridge.dart`, `packages/agent_workbench/lib/src/bridge/bridge_chat_workspace_rpc_client.dart`, `packages/agent_workbench/lib/src/server/kanban_chat_workspace_routes.dart`（`protocol` 検証・転送）
    - `packages/agent_workbench/web/index.html`（`#group-controls-bar` 内に `<select id="group-protocol">` 追加）
    - `packages/agent_workbench/web/js/04_pane_center_chat.js`（`isNonChatContextId` に `ctx.startsWith('conference:')` 追加、`submitChatMessage` で `#group-protocol` 値を `payload.protocol` に設定、完了トーストにプロトコル表示）
    - `packages/agent_workbench/lib/src/kanban_ui_assets.dart`（**`mise run web:embed` による生成同期のみ**・手編集禁止）
    - `packages/agent_workbench/test/kanban_cli_runner_profile_test.dart`（`'conference'` 許可・転送検証追加）
    - `packages/agent_workbench/test/kanban_workbench_ui_test.dart`（`id="group-protocol"` および 3 option 埋め込みアセット検証追加）
  - **編集禁止**: **`packages/agent_kernel/**`**、**`packages/agent_workbench/pubspec.yaml`（`agent_wire` のみ依存維持）**、ルート `pubspec.*`、`mise.toml`、他 11 パッケージ全般、`dart pub get` 実行禁止
  - **維持する振る舞い**: Pure-Wire 隔離（`E3-4`：エンジン・Ring 1・`agent_acp` import ゼロ、外部 CDN URL ゼロ、`InternetAddress.loopbackIPv4` 限定、CSRF/Origin 検証）、既存カンバン・1:1 チャット・画像添付・Shared Board・Growth UI 互換。
- **作る成果**:
  1. 3 プロトコル選択 UI・API・CLI フラグ転送と同期済み `kanban_ui_assets.dart`。
  2. 新規・追従テストおよび実 `agent_os_daemon` E2E を含む `packages/agent_workbench/test` 全件合格結果。
- **開始条件・依存**: Gate G3 通過（`agent_acp` 閉鎖済みのため実デーモン E2E も実行可能。`WP-3B` と共有作業ツリー排他並列可）。
- **完了条件・確認方法**:
  - `mise run web:embed` 成功、かつ `mise run web:check` が終了コード `0` で合格。
  - `dart analyze packages/agent_workbench` がエラー・警告 0 件。
  - `dart test packages/agent_workbench/test`（全スイート）が全件合格。
- **統合先・後続への引き渡し**: **Gate G4**（Lv.2 `implement` leader が `WP-3B`・`WP-3C` の変更交差 `∅`、ルート `dart analyze` 全 12 pkg = 0、`mise run web:check` 合格、および静的 `E3-1/3/4/6/7` 合格を確認後、`WP-4A` を起動）。
- **未実施・未解決**: なし。

---

### WP-4A: Windows 単体 AOT 3 `.exe` 再ビルド・`stage3_*` 全件・`mise run check`・クリーン `PATH` 実観測・Ring 0 差分 0 最終確認

- **WP-ID / 目的 / 対応REQ**: `WP-4A`（担当役: **`fm-dev-tester`**） / 3 本の Windows 単体 AOT バイナリを再ビルドし、`stage3_architecture_and_purity_test.dart` 全件・全 12 パッケージ `mise run check`・SDK 除外クリーン `PATH` での実バイナリ動作観測・Ring 0 差分 0 行を順序厳守で一括検証し、独立証跡（`E1`, `E2`）を取得する / `REQ-04`, `REQ-05`, `REQ-07`, `REQ-08`（設計 ID: `[D-2712]`, `[D-2713]`, `[D-2714]`）
- **必要な入力・参照版**: Gate G4 通過ツリー、[30_requirement.md](./30_requirement.md) `REQ-04`〜`REQ-08`、[42_spec_rpc_cli_workbench_and_purity.md](./42_spec_rpc_cli_workbench_and_purity.md) `[D-2713]`, `[D-2714]`, §6
- **変更する範囲と維持する振る舞い**:
  - **生成出力対象**: `build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`（`mise run build` による再生成のみ）
  - **編集禁止**: **`packages/agent_kernel/**`** を含む全ソースファイル・テストファイル・設定・文書（不具合検出時は自力で修正せず、失敗コマンド・期待と実際・再現手順を leader へ報告して差し戻す）
- **作る成果（順序厳守の 5 段階検証記録と 3 `.exe` SHA-256）**:
  1. **`mise run build`**: 3 AOT `.exe` のエラーなし再ビルド完了、各 `.exe` のバイトサイズおよび `Get-FileHash -Algorithm SHA256` の記録。
  2. **`dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart`**: `E3-1`〜`E3-7` およびビルド済み `.exe` 検証グループ全件合格（`E1`）。
  3. **`mise run check`**: `web:check`、全 12 パッケージ `dart analyze`（エラー・警告 0 件）、全 12 パッケージ `dart test` 全件通過（`E1`）。
  4. **`dart` / `mise` を除外したクリーン `PATH`（例: `C:\Windows\System32;C:\Windows`＋`jj.exe` のみ）での 3 `.exe` 実動作観測（`E2`）**:
     - `agent_os_daemon.exe --help`、`acp_cli_client.exe --help`、`acp_cli_client.exe context inspect --help`、`acp_kanban_app.exe --help` がすべて終了コード `0` で `'conference'` および `full` / `coding` / `core` を表示すること。
     - `agent_os_daemon.exe` の `stdout` が 100% 純粋 NDJSON であること（`E3-3`）。`--disable-service conference` および `--profile coding` 起動時に `_fm_agent_os/group_chat_send`・`group_chat_cancel` が `-32601`、`_fm_agent_os/chat_history(mode: 'group')` が `-32602 CONFERENCE_SERVICE_NOT_MOUNTED` となる一方、`chat_history(mode: 'single')`（`isGroupActive: false`）が正常応答すること。既定（`--profile full`）起動時に `chat_history(mode: 'group')` が正常応答し、`group_chat_send(protocol: 'invalid_proto')` が `-32602 INVALID_CONFERENCE_PROTOCOL` で Fail-Closed 拒否され、未知サービス ID 指定時に `exitCode = 64` となること。
     - `acp_cli_client.exe context inspect --bot-home <tmp> --model local-ollama/test-model --profile full --json` と `--profile coding --json` が HTTP 接続ゼロで完了し、`full` では 5 サービス（`'conference'` が `direct: 0, discoverable: 1, hidden: 0`, `discoverableCommands: ['conference_convene']`, `estimatedToolSchemaTokens: 0`, `estimatedServiceIndexTokens > 0`）が報告され、`coding` では `'conference'` が含まれず Segment 0 増分が `0` であること。
     - `acp_kanban_app.exe`（既定構成および `--disable-service conference` の双方）が `KANBAN_READY` で起動し、`GET /`（`id="group-protocol"` 含有）および `GET /api/state`（HTTP 200）の往復後にクリーン終了すること。
  5. **`git diff 28162b6 -- packages/agent_kernel/`**: 出力が完全に空（差分 0 行）であり、コア固定 45 syscall（`kAcpSyscallCatalog` 44）が不変であること（`E1`, `E3`）。
- **開始条件・依存**: Gate G4 通過（直列単独）。
- **完了条件・確認方法**: 手順 1〜5 がすべてエラー 0 件で完走し、実行コマンド・期待値と実測値・3 `.exe` SHA-256 が報告されていること。
- **統合先・後続への引き渡し**: `WP-4B`（`fm-dev-release`）へ引き渡し。
- **未実施・未解決**: なし。

---

### WP-4B: As-Built 現行文書 5 本（`docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md`）同期

- **WP-ID / 目的 / 対応REQ**: `WP-4B`（担当役: **`fm-dev-release`**） / `WP-4A` で検証完了した確定実装・実 CLI/RPC 出力・12 パッケージ構成に合わせて As-Built 現行文書 5 本を矛盾なく同期する / `REQ-09`（設計 ID: `[D-2714]`）
- **必要な入力・参照版**: `WP-4A` 完了ツリーおよび実測証跡、[30_requirement.md](./30_requirement.md) `REQ-09`、[42_spec_rpc_cli_workbench_and_purity.md](./42_spec_rpc_cli_workbench_and_purity.md) `[D-2714]` §5.3
- **変更する範囲と維持する振る舞い**:
  - **編集可**: `docs/service_architect.md`, `docs/architect.md`, `docs/ref_kernel.md`, `docs/ref_cli.md`, `docs/ref_app.md` の **5 ファイルのみ**
  - **編集禁止**: **`packages/**`（Ring 0 含む）**、**`build/*.exe`**（`WP-4A` で取得したバイナリ・試験証跡の有効性を 100% 保持するため）、`pubspec.*`、`mise.toml`、`docs/plan_20261226_ring1_conference/90_status.md`
  - **維持する振る舞い**: `document-roles.md` current docs 原則に従い、実装・検証済みの確定仕様（12 パッケージ構成、コア固定 45 syscall、Ring 0 差分 0 行、`packages/agent_conference`［`ConferenceSystemService`, 3 プロトコル `brainstorm`/`delphi`/`debate`, `discoverable` 1 件 `conference_convene`, 2 RPC, `_fm_agent_os/chat_event`, `{'chat:group', 'conference:'}` 所有］、`GroupChatRpcDelegate` 共有 RPC 委譲と `hasActiveBotHomeJobs` デタッチ保護汎用化、確定 3 段階プロファイル `core`/`coding`/`full` と 3 バイナリの `--enable/disable-service conference`、CLI `/use group [brainstorm|delphi|debate]` ＆ 非有効時 `@default` フォールバック、Web Workbench `#group-protocol` `<select>`）のみを記載し、未実装の次世代候補（`agent_mcp_hub`, `Hook V2`, `tool_assist` 等）と明確に区別する。
- **作る成果**: As-Built 同期済みの現行 5 文書と、実装コード・CLI `--help` 出力・テスト結果との突合確認報告（`E3`）。
- **開始条件・依存**: `WP-4A` 全 5 段階の合格完了（直列単独）。
- **完了条件・確認方法**:
  - 5 文書の記述が実装コード・`WP-4A` 実観測出力と矛盾なく一致していること（`E3`）。
  - `git status --porcelain packages/ build/` が完全に空であり、`WP-4A` のビルド・試験証跡が無効化されていないこと。
- **統合先・後続への引き渡し**: Lv.2 `implement` leader が `env_manifest.md`（受け入れ対象版・3 `.exe` SHA-256・テスト資産）と `90_status.md` を更新し、別工程の **独立受け入れ判定（`fm-dev-acceptance`）** へ引き渡す（§7）。
- **未実施・未解決**: なし。

---

## 6. 現在の着手可能状態と未解決事項

- **今すぐ開始できる作業（計画 `ready` 承認・`implement` 移行後）**:
  - **`WP-1A`**（前提未決 0 件・先行調査 WP 不要）。
- **開始条件待ちの後続作業**:
  - **`WP-2A`**: Gate G1（`WP-1A` 完了・`agent_acp` 以外 10/11 pkg `dart analyze` = 0・7 pkg `dart test` 合格・Ring 0 差分 0）通過後に開始（12 pkg 登録・`dart pub get` 単独独占）。
  - **`WP-2B`**: `WP-2A` 完了（`agent_conference` `analyze` = 0・3 テストスイート合格）後に開始。
  - **`WP-3A`**: Gate G2（`WP-2B` 完了・`agent_acp` 以外 11/12 pkg `dart analyze` = 0・`agent_conference` 全 4 テストスイート合格・Ring 0 差分 0）通過後に開始（`agent_acp` `dart pub get` 単独独占）。
  - **`WP-3B` ∥ `WP-3C`**: Gate G3（`WP-3A` 完了・**全 12 pkg ルート `dart analyze` = 0**・フル 60 RPC 維持・`agent_acp` テスト合格・Ring 0 差分 0）通過後に共有作業ツリー排他並列開始可（`WP-3C` が `web/` 編集＆`mise run web:embed` を単独独占）。
  - **`WP-4A`**（`fm-dev-tester`）: Gate G4（`WP-3B`・`WP-3C` 合流・変更交差 `∅`・`mise run web:check` 合格・静的 `E3-*` 合格・`agent_workbench/test` 全件合格）通過後に開始。
  - **`WP-4B`**（`fm-dev-release`）: `WP-4A` 全 5 段階合格後に開始。
- **未実施・未解決事項**:
  - 要求・設計・ファイル所有権・実行順序上の未決事項および `40_specification.md` / `42_spec_*.md` との不整合は **0 件（なし）**。

---

## 7. 独立受け入れ判定（`fm-dev-acceptance`）の開始条件（WP 外の別工程）

独立受け入れ判定は WP には含めず、**`WP-1A`〜`WP-4B` の全完了後に Lv.2 `implement` leader が起動する別工程**とする。以下の全条件が揃った時点で開始できる：

1. 全 8 WP（`WP-1A`, `WP-2A`, `WP-2B`, `WP-3A`, `WP-3B`, `WP-3C`, `WP-4A`, `WP-4B`）が完了し、各成果物と確認結果が `90_status.md` に記録されていること。
2. `WP-4B` 実行後に `packages/**`・`build/*.exe`・`pubspec.*`・`mise.toml` への変更が一切なく、`WP-4A` で取得した全 12 パッケージ `mise run check`・`stage3_architecture_and_purity_test.dart`・クリーン `PATH` 3 `.exe` 実観測・3 `.exe` SHA-256・`git diff 28162b6 -- packages/agent_kernel/` 空出力の証跡がそのまま有効であること。
3. `docs/plan_20261226_ring1_conference/env_manifest.md` が受け入れ対象ソース版・3 `.exe` 成果物・テスト資産に合わせて更新済みであること。
4. 独立した `fm-dev-acceptance` が read-only で対象版・`env_manifest.md`・`30_requirement.md`（`REQ-01`〜`REQ-09`）の全受入条件および証跡（`E1` / `E2` / `E3`）を照合し、各 REQ の `Acceptance`（`pass / fail / unverified / human-pending`）を判定する。
