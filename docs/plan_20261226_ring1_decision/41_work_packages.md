# 41. ワークパッケージ分解・排他ファイル所有権・Wave/Gate 実行計画（`41_work_packages.md`）

- **対象プラン**: `docs/plan_20261226_ring1_decision/`（区分: `Full`, `worklog: disabled`）
- **基準ソース版**: Git `HEAD` `41491cc`（`41491ccb16167c4d6752b54142f1d7b09581ca21` — 13 パッケージ・コア固定 **43 syscall**［`kAcpSyscallCatalog` **42** 記述子］・本番 Ring 1 サービス **6 種**・AcpServer フル構成 **64 RPC ルート**）
- **入力正本・関連資料**:
  - 要望・背景・利用者合意（`B-1`〜`B-5`）: [10_claim.md](./10_claim.md)
  - 利用場面・代表操作・範囲: [20_app_requirement.md](./20_app_requirement.md)
  - 要求・受入条件正本: [30_requirement.md](./30_requirement.md)（`REQ-01`〜`REQ-09` 全 9 件 `今回実装`・未決事項 0 件）
  - 全体統合仕様（競合優先順位・副作用境界・状態失効・全対象ファイル台帳）: [40_specification.md](./40_specification.md)（`[D-3001]`〜`[D-3016]`）
  - 詳細設計 1（`ModelsConfig.decision`・カタログ非汚染・マルチプロバイダ `DecisionDriver`）: [42_spec_drivers_and_models_config.md](./42_spec_drivers_and_models_config.md)（`[D-3001]`〜`[D-3005]`）
  - 詳細設計 2（`packages/agent_decision`・未設定 `0 tok`・`evaluate`/`rank`・ACL・減衰委譲）: [42_spec_decision_service_and_security.md](./42_spec_decision_service_and_security.md)（`[D-3006]`〜`[D-3011]`）
  - 詳細設計 3（OS 内部疎結合ポート・`Conference`/`Growth` 配線・プロファイル・65 RPC・`E3-1`〜`E3-7`・As-Built）: [42_spec_os_internal_ports_profiles_and_purity.md](./42_spec_os_internal_ports_profiles_and_purity.md)（`[D-3012]`〜`[D-3016]`）
  - 技術調査正本: [docs/cheatsheet/llm_decisions_api.md](../cheatsheet/llm_decisions_api.md)
  - 進捗管理正本（参照専用）: [90_status.md](./90_status.md)

---

## 1. 分解方針・共通ガードレール・全 Wave Gate コンパイル閉鎖設計

### 1.1 全 WP 共通の絶対ガードレール（Ring 0 編集禁止・単一正本参照）

> [!CAUTION]
> **Ring 0（`packages/agent_kernel/**`）への編集は全 WP で厳禁とする。**
> すべての WP 完了時および全 Wave Gate において、`git diff 41491cc -- packages/agent_kernel/` が **完全に空（差分 0 行）** であり、コア固定 **43 syscall**（`kAcpSyscallCatalog` **42** 記述子）が不変であることを維持・確認すること（`REQ-07` AC1, `[D-3016]`）。

- **判断規則の単一正本原則**: 設定解決優先順位・プロバイダ Wire 変換・副作用境界・状態失効・ACL 検問・Fail-Open/Fail-Closed 境界などの設計規則は [40_specification.md](./40_specification.md) §4 および各 `42_spec_*.md`（`[D-3001]`〜`[D-3016]`）を唯一の正本とし、本書の各 WP は排他作業範囲・入力・成果・Gate 確認条件のみを定める。
- **WP 完了確認と受け入れ判定の分離**: 各 WP の完了条件は担当範囲の作業成果確認であり、`REQ` の `pass` 判定を代行しない。全 WP 完了後に独立した `fm-dev-acceptance` が最終合否を判定する（§6）。
- **先行調査 WP の不要確認**: 技術調査 `A-1`・`A-2`（[llm_decisions_api.md](../cheatsheet/llm_decisions_api.md)）および利用者判断 `B-1`〜`B-5` はすべて確定済み（残存未決事項 **0 件**）のため先行調査 WP は設けず、`implement` 開始直後に Wave 1（`WP-1A`）へ着手できる。

### 1.2 全 Wave Gate でのワークスペース全体 `dart analyze` 0 エラー維持と単一 `dart pub get` 原則

共有作業ツリー上で並列実装と段階統合を安全に進めるため、以下の 2 点を構造的に保証する **5 Wave / 6 Gate / 10 WP** 構成とする（並列可能区間である Wave 3 の 3 並列および Wave 4 後半の 2 並列は、並列数に依存せず逐次実行でも同一の成果と Gate 条件が成立する）：

1. **`ServiceHostRuntime` 全 7 実装クラスの同時追従によるコンパイル断絶ゼロ**:
   - `WP-2A` で `ServiceHostRuntime`（`packages/agent_runtime/lib/src/services/system_service.dart`）に `decisionEvaluationPort` / `setDecisionEvaluationPort`（[42_spec_os_internal_ports_profiles_and_purity.md](./42_spec_os_internal_ports_profiles_and_purity.md) `[D-3012]` §1.1〜§1.2 の厳密シグネチャ）を追加する際、機械検索で全数特定済みの **全 7 実装／モッククラス**（本番 2：`AcpServer`, `_ScopedSystemServiceHost`；テストモック 5：`_FullStubSystemServiceHost`, `_FakeConferenceHost`, `_FakeRuntimeHost`, `_CapturingSystemServiceHost`, `_MockSystemServiceHost`）へ同時にポート保持フィールド・getter/setter 実装を入れる。
   - これにより、`WP-2A` 完了時点（Gate G2）およびそれ以降のすべての Gate で、**ワークスペース全パッケージに対するルート `dart analyze` が未実装メンバーエラー 0 件・警告 0 件**を維持する。
2. **14 パッケージ目登録と `dart pub get` の単一 WP 独占（ロックファイル競合ゼロ）**:
   - ルート `pubspec.yaml`、`mise.toml`、`packages/agent_decision/pubspec.yaml`、初期有効バレル `packages/agent_decision/lib/agent_decision.dart`（`library;`）、および `packages/agent_acp/pubspec.yaml`（`agent_decision: ^0.1.0`）の編集と `dart pub get` 実行は、単独直列で走る **`WP-2A` のみが一括独占**する（`crypto`, `glob`, `http`, `path` は既存 `pubspec.lock` 解決済みバージョン帯と整合）。後続の並列 Wave 3（`WP-3A` ∥ `WP-3B` ∥ `WP-3C`）および Wave 4（`WP-4A` → `WP-4B` ∥ `WP-4C`）ではいかなる `pubspec.*`・`mise.toml` 変更も `dart pub get` 実行も発生しない。

```mermaid
flowchart TD
  subgraph Wave1["Wave 1: Wire 定数・ModelsConfig・マルチプロバイダ DecisionDriver (直列・全 13 pkg analyze=0)"]
    WP1A["WP-1A (fm-dev-develop)\nagent_wire 定数 + ModelsConfig.decision + カタログ非汚染\n[D-3001, D-3002, D-3015定数]"]
    WP1B["WP-1B (fm-dev-develop)\nCanonical IR + 6 プロバイダ DecisionDriver + SSRF/Queue\n[D-3003, D-3004, D-3005]"]
    G1{"Gate G1\n全 13 pkg analyze=0\nwire/drivers test 緑\nRing 0 diff 0"}
  end

  subgraph Wave2["Wave 2: Runtime 減衰委譲・内部評価ポート全 7 ホスト追従・14 pkg 登録 (直列単独・dart pub get 独占)"]
    WP2A["WP-2A (fm-dev-develop)\nRuntime 減衰委譲 + buildMountedServicesReport 同期 +\nRuntimeDecisionEvaluationPort & 全 7 Host 追従 +\n14 pkg 登録 (pubspec/mise/agent_decision scaffold)\n[D-3006枠, D-3010, D-3011, D-3012, D-3016枠]"]
    G2{"Gate G2\ndart pub get 成功\n全 14 pkg analyze=0\nruntime/kanban/conf/growth 既存 test 緑\nRing 0 diff 0"}
  end

  subgraph Wave3["Wave 3: 独立 Ring 1 サービス 3 パッケージ実装 (共有ツリー 3 並列可・交差 0 件)"]
    WP3A["WP-3A (fm-dev-develop)\npackages/agent_decision 本体 & 2 テストスイート\n(未設定 0 tok / evaluate & rank / ACL / Quota / RPC / Port)\n[D-3006..D-3009, D-3012, D-3015]"]
    WP3B["WP-3B (fm-dev-develop)\npackages/agent_conference\nbrainstorm RR 発言者意図ゲート & Fail-Open\n[D-3013]"]
    WP3C["WP-3C (fm-dev-develop)\npackages/agent_growth\n事後内省トリアージ & 3 系統強制バイパス & Fail-Open\n[D-3014]"]
    G3{"Gate G3\n交差 ∅・全 14 pkg analyze=0\ndecision/conference/growth test 全緑\nRing 0 diff 0"}
  end

  subgraph Wave4["Wave 4: Composition Root 統合 → 純粋性 42 順序対 & Pure-Wire Workbench 並列仕上げ"]
    WP4A["WP-4A (fm-dev-develop)\nagent_acp プロファイル (7/5/0)・65 RPC・context inspect・\n新規統合テスト + 既存契約テスト 9 本追従\n[D-3010..D-3015]"]
    G4A{"Gate G4a\n全 14 pkg analyze=0\nagent_acp test (stage3 除く) 全緑"}
    WP4B["WP-4B (fm-dev-develop)\nstage3_architecture_and_purity_test.dart\n14 pkg / 7 Ring 1 (42 順序対) / Manifest / クリーン PATH 拡張\n[D-3016]"]
    WP4C["WP-4C (fm-dev-develop)\nPure-Wire agent_workbench KanbanCliRunner 7 種化\n+ workbench 全 18 テストスイート\n[D-3015]"]
    G4{"Gate G4\n交差 ∅・全 14 pkg analyze=0\n静的 E3-1..E3-7 & workbench 全 test 緑\nRing 0 diff 0"}
  end

  subgraph Wave5["Wave 5: 3 AOT .exe 再ビルド・全 14 pkg 検証・クリーン PATH 実観測 → As-Built 5 文書同期"]
    WP5A["WP-5A (fm-dev-tester)\nmise run build → stage3 全件 → mise run check (14 pkg) →\nクリーン PATH 3 .exe E2 実観測 → Ring 0 diff 0 & SHA-256 採取\n[D-3015, D-3016]"]
    G5{"Gate G5\nE1/E2 全合格・Ring 0 diff 0\n3 .exe SHA-256 確定"}
    WP5B["WP-5B (fm-dev-release)\nAs-Built 現行 5 文書同期\ndocs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md\n[D-3016]"]
    G6{"Gate G6\n5 文書 E3 突合完了\npackages/ build/ 無変更確認"}
  end

  ACC["別工程: 独立受け入れ判定 (fm-dev-acceptance)\nREQ-01..REQ-09 最終合否判定"]

  WP1A --> WP1B --> G1 --> WP2A --> G2
  G2 --> WP3A & WP3B & WP3C
  WP3A & WP3B & WP3C --> G3
  G3 --> WP4A --> G4A
  G4A --> WP4B & WP4C
  WP4B & WP4C --> G4
  G4 --> WP5A --> G5 --> WP5B --> G6 --> ACC
```

### 1.3 各 Gate の閉鎖状態一覧

| Gate | 通過時点 | ワークスペース pkg 数 | ルート `dart analyze` 閉鎖範囲 | `dart test` / 検証必須通過範囲 | Ring 0 (`agent_kernel`) 差分 |
| :---: | :--- | :---: | :--- | :--- | :---: |
| **G1** | Wave 1（`WP-1A` → `WP-1B`）完了時 | 13 | **全 13 / 13 pkg エラー・警告 0 件** | `agent_wire/test`、`agent_drivers/test`（新規 2 スイート含む全件） | **0 行** |
| **G2** | Wave 2（`WP-2A`）完了時 | **14** | **全 14 / 14 pkg エラー・警告 0 件**（`dart pub get` 成功・全 7 Host 追従済み） | `agent_runtime/test`、`agent_kanban/test`、`agent_conference/test`、`agent_growth/test` | **0 行** |
| **G3** | Wave 3（`WP-3A` ∥ `WP-3B` ∥ `WP-3C`）合流時 | **14** | **全 14 / 14 pkg エラー・警告 0 件**（3 WP 間の変更ファイル交差 `∅`） | `agent_decision/test`（全 2 スイート）、`agent_conference/test`、`agent_growth/test` | **0 行** |
| **G4a** | Wave 4 前半（`WP-4A`）完了時 | **14** | **全 14 / 14 pkg エラー・警告 0 件** | `agent_acp/test`（新規 `decision_service_integration_test` ＋ 追従 9 本 ＋ 既存一式、`stage3_*` 除く） | **0 行** |
| **G4** | Wave 4 後半（`WP-4B` ∥ `WP-4C`）合流時 | **14** | **全 14 / 14 pkg エラー・警告 0 件**（2 WP 間の変更ファイル交差 `∅`） | `stage3_architecture_and_purity_test.dart`（静的 `E3-1`〜`E3-7`・42 順序対）、`agent_workbench/test` 全 18 スイート、`mise run web:check` | **0 行** |
| **G5** | Wave 5 前半（`WP-5A`: `fm-dev-tester`）完了時 | **14** | **全 14 / 14 pkg `mise run check` = 0** | `mise run build`（3 `.exe` SHA-256）、`stage3_*` 全件（`.exe` クリーン `PATH` 含む）、全 14 pkg `dart test`、3 `.exe` クリーン `PATH` 実観測（`E2`） | **0 行** |
| **G6** | Wave 5 後半（`WP-5B`: `fm-dev-release`）完了時 | **14** | **`WP-5A` 時点のバイナリ・コード・テスト完全不変** | As-Built 現行 5 文書 `E3` 突合、`git status --porcelain packages/ build/` 無変更（`WP-5A` 証跡 100% 保持） | **0 行** |

---

## 2. WP 一覧サマリ表

| WP | Wave / 担当役 | 目的・対応 REQ / 設計 ID | 入力・対象箇所（排他所有・Ring 0 編集厳禁） | 成果・完了条件 | 依存・統合・確認 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **WP-1A** | Wave 1 前半<br/>`fm-dev-develop` | `AcpMethods.decisionStatus` 定数追加、`.agent_os/models.json` `"decision"`（短縮文字列＋詳細オブジェクト・`"providers"` 省略対応・生キー拒否・4 段階解決）、チャットカタログ非汚染（Decision 専用ファミリ除外・兼務 `gpt-6-luna` 維持・`gemini-decision-*` 静的 Vision `true`）<br/>対応: `REQ-02`, `REQ-01` (AC3), `REQ-06` (AC3c)<br/>設計: `[D-3001]`, `[D-3002]`, `[D-3015]` (Wire 定数) | 入力: `41491cc`、`40` §4、`42_spec_drivers_*` §1〜§2・§6(1)、`42_spec_os_internal_*` §4.2<br/>対象（6 本）: `packages/agent_wire/{lib/src/acp_protocol_constants.dart,test/secret_redactor_and_wire_utils_test.dart}`、`packages/agent_drivers/lib/src/llm/{models_config,model_family_catalog,llm_provider_strategy}.dart`、新規 `packages/agent_drivers/test/decision_models_config_and_catalog_test.dart` | `ModelsConfig.decision` 両形式パース＆生キー拒否、Decision 専用ファミリ除外＆`gpt-6-luna` 維持、`AcpMethods.decisionStatus` 完了。全 13 pkg `dart analyze` = 0、`wire`/`drivers` テスト全緑 | 依存: なし（即時開始可・直列単独）<br/>後続: `WP-1B`<br/>確認: ルート `dart analyze`、`wire`/`drivers` `dart test`、Ring 0 diff 0 |
| **WP-1B** | Wave 1 後半<br/>`fm-dev-develop` | Canonical Decision IR（3 質問型・静止画・Usage）と 6 プロバイダ `DecisionDriver`（System One Map / Gemini / OpenRouter / OpenAI Array / `openai-compat` 2 方言、`nous-portal` 0 HTTP Fail-Fast）、SSRF 防御（`0.0.0.0` 正規化前検査）、`SecretRedactor`、`ProviderExecutionQueue` バケット分離＆1 HTTP チャンク単位 Lease 調停<br/>対応: `REQ-01`, `REQ-04` (AC3)<br/>設計: `[D-3003]`, `[D-3004]`, `[D-3005]` | 入力: `WP-1A` 完了ツリー、`40` §4、`42_spec_drivers_*` §3〜§5・§6(2)、`llm_decisions_api.md` §2〜§3<br/>対象（9 本）: 新規 `packages/agent_drivers/lib/src/decision/{decision_models,decision_base_url_validator,system_one_decision_codec,openai_decisions_codec,decision_driver}.dart`、編集 `packages/agent_drivers/lib/{agent_drivers.dart,src/llm/provider_endpoint_registry.dart,src/llm/provider_execution_queue.dart}`、新規 `packages/agent_drivers/test/decision_driver_multi_provider_test.dart` | マルチプロバイダ `DecisionDriver` 一式＋ローカル `HttpServer` 全 6 プロバイダ（＋2 方言）・画像・`nous-portal`・SSRF・チャンク Queue テスト完了。全 13 pkg `dart analyze` = 0、`drivers` 全テスト緑 | 依存: `WP-1A`（直列単独）<br/>統合: **Gate G1**<br/>確認: ルート `dart analyze`、`agent_drivers/test` 全件、Ring 0 diff 0 |
| **WP-2A** | Wave 2<br/>`fm-dev-develop` | `agent_runtime` 汎用減衰委譲（Ring 3 / `consult:*` / `conference:*`）・`buildMountedServicesReport` CSpace 可視性同期・`RuntimeDecisionEvaluationPort` 新設＋`ServiceHostRuntime` 全 7 実装／モック同時追従＋14 パッケージ目 `packages/agent_decision` ワークスペース登録（`dart pub get` 単独独占）<br/>対応: `REQ-03` (AC1, AC2a), `REQ-05` (AC3), `REQ-06` (AC2), `REQ-07` (AC2, AC3), `REQ-09` (AC1)<br/>設計: `[D-3006]` (枠), `[D-3010]`, `[D-3011]`, `[D-3012]`, `[D-3016]` (枠) | 入力: Gate G1 ツリー、`42_spec_decision_service_*` §1.1・§5〜§6、`42_spec_os_internal_*` §1・§5.1<br/>対象（21 本＋`pubspec.lock`）: ルート `pubspec.yaml`、`mise.toml`、新規 `packages/agent_decision/{pubspec.yaml,lib/agent_decision.dart}`、`packages/agent_acp/{pubspec.yaml,lib/src/acp_server.dart}`、新規 `packages/agent_runtime/lib/src/services/decision_evaluation_port.dart`、`packages/agent_runtime/{lib/agent_runtime.dart,lib/src/services/system_service.dart,lib/src/services/service_registry.dart,lib/src/context_inspection_service.dart,lib/src/bootstrap/session_context_compiler.dart,lib/src/worker/isolate_worker_host.dart,lib/src/worker/child_attempt_launcher.dart,lib/src/kernel_bootstrap.dart,test/service_registry_validation_test.dart,test/derive_child_session_and_primitives_test.dart}`、モック追従 `packages/agent_kanban/test/{kanban_system_event_bus,kanban_system_service_lifecycle}_test.dart`、`packages/agent_conference/test/conference_convene_and_service_test.dart`、`packages/agent_growth/test/growth_system_service_test.dart` | `dart pub get` 成功、**全 14 pkg ルート `dart analyze` = 0**（未実装メンバー 0 件）、汎用減衰委譲（`'decision'` ハードコード 0 件・Hook V2 `[D-2910]` 維持）、未設定 `0 tok` 診断同期、`runtime`/`kanban`/`conference`/`growth` テスト全緑 | 依存: Gate G1（直列単独・`dart pub get` 独占）<br/>統合: **Gate G2**（Wave 3 の 3 並列を解放）<br/>確認: `dart pub get`、ルート `dart analyze`（全 14 pkg）、4 pkg `dart test`、Ring 0 diff 0 |
| **WP-3A** | Wave 3（並列可）<br/>`fm-dev-develop` | `packages/agent_decision` 本体実装（`DecisionSystemService`・未設定 `0 tok`／0 HTTP・ソフトフォールバック・`evaluate`/`rank` 意味的データダイオード・VFS ACL／自セッション `io_spill`／`jj diff`／EXIF 除去／自セッション `mediaId`・`QuotaLedger`＆アンカー非更新・`_fm_agent_os/decision/status`・`decision.*` EventBus・内部評価ポート提供）と 2 テストスイート<br/>対応: `REQ-03`, `REQ-04`, `REQ-05`, `REQ-06` (AC3), `REQ-09` (AC1, AC4)<br/>設計: `[D-3006]`, `[D-3007]`, `[D-3008]`, `[D-3009]`, `[D-3012]`, `[D-3015]` | 入力: Gate G2 ツリー、`40` §4、`42_spec_decision_service_*` §1〜§4・§7、`42_spec_os_internal_*` §1.2・§4.2<br/>対象（10 本）: `packages/agent_decision/lib/agent_decision.dart`（バレル更新）、新規 `packages/agent_decision/lib/src/{decision_system_service.dart,decision_availability_resolver.dart,resolvers/own_session_io_spill_reader.dart,resolvers/decision_target_resolver.dart,evaluation/decision_rank_batcher.dart,syscalls/decision_command_specs.dart,rpc/decision_rpc_handlers.dart}`、新規 `packages/agent_decision/test/{decision_service_evaluate_and_rank,decision_security_acl_and_quota}_test.dart`（全 `pubspec.*` 編集禁止） | `DecisionSystemService` 全機能完成、他 6 Ring 1 import 0 件、`recordActualPromptTokensAnchor` 参照 0 件、`agent_decision` `analyze` = 0 ＆ 2 テストスイート全件緑 | 依存: Gate G2（`WP-3B`, `WP-3C` と完全排他並列可）<br/>統合: **Gate G3**<br/>確認: `dart analyze packages/agent_decision`、`dart test packages/agent_decision/test`、Ring 0 diff 0 |
| **WP-3B** | Wave 3（並列可）<br/>`fm-dev-develop` | `packages/agent_conference` の `brainstorm` ラウンドロビン発言者意図ゲート（`RuntimeDecisionEvaluationPort` 動的ゲッター経由・低スコア軽量 `[PASS]`・未読画像ポインタ維持・明示 `@mention` および `delphi`/`debate` 非介入・未設定 0 HTTP・障害時完全 Fail-Open）とテスト実装<br/>対応: `REQ-09` (AC1, AC2, AC4)<br/>設計: `[D-3012]`, `[D-3013]` | 入力: Gate G2 ツリー、`42_spec_os_internal_*` §1.2・§2・§6(1)<br/>対象（3 本）: `packages/agent_conference/lib/src/{conference_system_service,group_chat_orchestrator}.dart`、`packages/agent_conference/test/conference_convene_and_service_test.dart`（`agent_decision` import 厳禁・`pubspec.*` 編集禁止） | `brainstorm` ラウンドロビン意図ゲート＆完全 Fail-Open 実装完了、`agent_decision` import 0 件、`agent_conference` `analyze` = 0 ＆ `agent_conference/test` 全件緑 | 依存: Gate G2（`WP-3A`, `WP-3C` と完全排他並列可）<br/>統合: **Gate G3**<br/>確認: `dart analyze packages/agent_conference`、`dart test packages/agent_conference/test`、Ring 0 diff 0 |
| **WP-3C** | Wave 3（並列可）<br/>`fm-dev-develop` | `packages/agent_growth` の自動 `retrospective` 事後内省トリアージ（`RuntimeDecisionEvaluationPort` 動的ゲッター経由・低スコア平凡ターン `ws-retro-*` スキップ・非 LLM テレメトリ／昇格維持・必須 3 系統［明示 `reflect`／ロールバック＆`suspectTentativeSkills`／`card_rework`］強制バイパス・未設定 0 HTTP・障害時完全 Fail-Open）とテスト実装<br/>対応: `REQ-09` (AC1, AC3, AC4)<br/>設計: `[D-3012]`, `[D-3014]` | 入力: Gate G2 ツリー、`42_spec_os_internal_*` §1.2・§3・§6(1)<br/>対象（3 本）: `packages/agent_growth/lib/src/{growth_system_service,growth_coordinator}.dart`、`packages/agent_growth/test/growth_system_service_test.dart`（`agent_decision` import 厳禁・`pubspec.*` 編集禁止） | 自動 `retrospective` トリアージ＆3 系統強制バイパス＆完全 Fail-Open 実装完了、`agent_decision` import 0 件、`agent_growth` `analyze` = 0 ＆ `agent_growth/test` 全件緑 | 依存: Gate G2（`WP-3A`, `WP-3B` と完全排他並列可）<br/>統合: **Gate G3**<br/>確認: `dart analyze packages/agent_growth`、`dart test packages/agent_growth/test`、Ring 0 diff 0 |
| **WP-4A** | Wave 4 前半<br/>`fm-dev-develop` | `packages/agent_acp` Composition Root 統合（`ServiceProfileResolver` `full` 7 / `coding` 5 / `core` 0、`AcpServer` フル 65 RPC マウント、`AcpBootstrapWiring` 環境伝播、`ContextInspectSubcommand` 組込）および新規 `decision_service_integration_test` ＋ 既存契約テスト 9 本追従<br/>対応: `REQ-03`, `REQ-05`, `REQ-06`, `REQ-09`<br/>設計: `[D-3010]`, `[D-3011]`, `[D-3012]`, `[D-3013]`, `[D-3014]`, `[D-3015]` | 入力: Gate G3 ツリー、`40` §4・§5.2、`42_spec_decision_service_*` §5〜§6、`42_spec_os_internal_*` §1.2・§4・§6(2)<br/>対象（14 本）: `packages/agent_acp/lib/src/{acp_server.dart,server/service_profile_resolver.dart,server/acp_bootstrap_wiring.dart,cli/context_inspect_subcommand.dart}`、新規 `packages/agent_acp/test/decision_service_integration_test.dart`、追従 9 本 `packages/agent_acp/test/{acp_rpc_router_and_syscall_catalog,service_profile_resolver,four_config_matrix,context_inspect_tokens,no_kanban_mount_and_mock_service,conference_service_integration,growth_service_integration,observer_integration,acp_cli_profile_forwarding}_test.dart`（**除外**: `stage3_architecture_and_purity_test.dart`） | フル 65 RPC・7/5/0 プロファイル・非マウント `-32601`・未設定 `0 tok` `context inspect`・OS 内部ポート実配線完了。全 14 pkg `dart analyze` = 0、`agent_acp/test`（`stage3_*` 除く）全件緑 | 依存: Gate G3（直列単独）<br/>統合: **Gate G4a**（`WP-4B` ∥ `WP-4C` を解放）<br/>確認: ルート `dart analyze`、`agent_acp/test`（`stage3_*` 除く）、Ring 0 diff 0 |
| **WP-4B** | Wave 4 後半（並列可）<br/>`fm-dev-develop` | `stage3_architecture_and_purity_test.dart` の 14 パッケージ・7 Ring 1（全 42 順序対相互 import 0 件）拡張、`DecisionSystemService` `E3-7` Manifest ラウンドトリップ、クリーン `PATH` `.exe` `decision` 検証ケース追加<br/>対応: `REQ-07` (AC1, AC2, AC4), `REQ-09` (AC1)<br/>設計: `[D-3016]` | 入力: Gate G4a ツリー、`42_spec_os_internal_*` §5.1〜§5.2<br/>対象（1 本のみ）: `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（他全ファイル編集禁止） | `E3-1`/`E3-3`/`E3-4`/`E3-6`（42 順序対・コア/Workbench 非依存）/`E3-7` 拡張＆クリーン `PATH` ケース追加完了、全 14 pkg `dart analyze` = 0、静的 `E3-1`〜`E3-7` グループ全件緑 | 依存: Gate G4a（`WP-4C` と完全排他並列可）<br/>統合: **Gate G4**<br/>確認: ルート `dart analyze`、静的 `E3-*` テスト実行、Ring 0 diff 0 |
| **WP-4C** | Wave 4 後半（並列可）<br/>`fm-dev-develop` | Pure-Wire `packages/agent_workbench` の `KanbanCliRunner._allowedServiceIds` 7 種化（`'decision'` 追加）・プロファイルヘルプ同期・フラグ転送テスト拡張と `agent_workbench/test` 全 18 スイート確認<br/>対応: `REQ-06` (AC1)<br/>設計: `[D-3015]` | 入力: Gate G4a ツリー、`42_spec_os_internal_*` §4.1<br/>対象（2 本のみ）: `packages/agent_workbench/lib/src/kanban_cli_runner.dart`、`packages/agent_workbench/test/kanban_cli_runner_profile_test.dart`（`web/**`・`pubspec.*`・他 13 pkg 編集禁止） | `_allowedServiceIds` 7 種化＆ヘルプ同期、`kanban_cli_runner_profile_test.dart` 拡張、`agent_workbench` `analyze` = 0、`agent_workbench/test` 全 18 スイート（実デーモン E2E 含む）＋`web:check` 全件緑 | 依存: Gate G4a（`WP-4B` と完全排他並列可）<br/>統合: **Gate G4**<br/>確認: `dart analyze packages/agent_workbench`、`dart test packages/agent_workbench/test`、`mise run web:check` |
| **WP-5A** | Wave 5 前半<br/>`fm-dev-tester` | 3 AOT `.exe` 再ビルド（`mise run build`）＆SHA-256 採取、`stage3_architecture_and_purity_test.dart` 全件、全 14 pkg `mise run check`（`--concurrency=4` 含む）、SDK 除外クリーン `PATH` 3 `.exe` 実起動観測（`E2`）、Ring 0 差分 0 行最終検証、`env_manifest.md` 更新材料採取<br/>対応: `REQ-06`, `REQ-07`<br/>設計: `[D-3015]`, `[D-3016]` | 入力: Gate G4 ツリー、`30` §4.1、`42_spec_os_internal_*` §5.2・§6(2)<br/>対象: ビルド生成物 `build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe` 再生成のみ（**全ソース・テスト・設定・文書ファイルの編集厳禁**） | `mise run build` → `stage3_*` 全件 → `mise run check`（14 pkg） → クリーン `PATH` 3 `.exe` 実観測（未設定 `0 tok` vs 設定有効時・`-32601`・NDJSON・`KANBAN_READY`） → Ring 0 diff 0 行の全段階合格、3 `.exe` SHA-256＆最終テストファイル数報告 | 依存: Gate G4（直列単独）<br/>統合: **Gate G5**（`WP-5B` へ引渡）<br/>確認: 5 段階検証コマンド全件合格（`E1`, `E2`, `E3`） |
| **WP-5B** | Wave 5 後半<br/>`fm-dev-release` | As-Built 現行 5 文書（`docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md`）の実装確定仕様同期<br/>対応: `REQ-08`<br/>設計: `[D-3016]` | 入力: Gate G5 通過ツリー＆`WP-5A` 実測証跡、`30` `REQ-08`・§3、`42_spec_os_internal_*` §5.2(2)、`llm_decisions_api.md`<br/>対象（5 本のみ）: `docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md`（**`packages/**`・`build/*.exe`・`90_status.md`・`env_manifest.md` 編集厳禁**） | 14 pkg・コア 43 syscall（ACP 42）・7 Ring 1（42 順序対）・65 RPC・`agent_decision`・`DecisionDriver`・`models.json` `"decision"`・内部ポート（`Conference`/`Growth`）・7/5/0 プロファイルを現行 5 文書へ矛盾なく同期し後続移管事項と明確に区別 | 依存: Gate G5（直列単独）<br/>統合: **Gate G6** → 独立 `fm-dev-acceptance`（§6）<br/>確認: 実装・CLI `--help`・テスト突合（`E3`）、`git status --porcelain packages/ build/` 無変更確認 |

---

## 3. 共有ツリー排他ファイル所有権マトリクスと全対象ファイル 100% 割当台帳

### 3.1 並列実行 Wave の排他性検証（同一 Wave 内ファイル重複 0 件・ロック競合 0 件）

| Wave / 実行形態 | 同時稼働 WP | 各 WP の書き込み許可範囲 | 集合交差・ロック競合検証 |
| :--- | :--- | :--- | :--- |
| **Wave 1**（直列） | `WP-1A` → `WP-1B` | `WP-1A`: `agent_wire` 2 本＋`agent_drivers` `models_config`/`model_family_catalog`/`llm_provider_strategy`＋新規テスト 1 本<br/>`WP-1B`: `agent_drivers` 新規 `decision/*` 5 本＋`agent_drivers.dart`＋`provider_endpoint_registry`/`provider_execution_queue`＋新規テスト 1 本 | 直列実行かつ $\text{Files}(\text{WP-1A}) \cap \text{Files}(\text{WP-1B}) = \emptyset$。`pubspec.*` 変更なし・`dart pub get` なし。 |
| **Wave 2**（直列単独） | `WP-2A` のみ | ルート `pubspec.yaml`、`mise.toml`、`pubspec.lock`、`packages/agent_decision/{pubspec.yaml,lib/agent_decision.dart}`、`packages/agent_acp/{pubspec.yaml,lib/src/acp_server.dart}`、`packages/agent_runtime/**`（11 本）、モック追従 4 本（`agent_kanban` 2、`agent_conference` 1、`agent_growth` 1） | **本計画唯一の `dart pub get` 実行 WP**（単独独占）。全 7 `ServiceHostRuntime` 実装クラスを同時更新して Gate G2 で全 14 pkg `dart analyze` = 0 を確定。 |
| **Wave 3**（**3 並列可**） | `WP-3A` ∥ `WP-3B` ∥ `WP-3C` | - `WP-3A`: `packages/agent_decision/{lib,test}/**`（10 本；`pubspec.yaml` 変更禁止）<br/>- `WP-3B`: `packages/agent_conference/{lib,test}/**`（3 本；`pubspec.yaml` 変更禁止）<br/>- `WP-3C`: `packages/agent_growth/{lib,test}/**`（3 本；`pubspec.yaml` 変更禁止） | **全 3 対のファイル交差 $\emptyset$（競合 0 件）**。さらに `E3-6` により 3 パッケージ間の相互 import も 0 件のため、並列編集中に個別パッケージの `dart analyze packages/<pkg>` が他方の編集中ファイルを一切走査しない。`dart pub get` 禁止。 |
| **Wave 4 前半**（直列単独） | `WP-4A` のみ | `packages/agent_acp/lib/src/**`（4 本）＋`packages/agent_acp/test/**`（新規 1 本＋追従 9 本；`stage3_architecture_and_purity_test.dart` 除外） | 単独稼働。Gate G4a で `agent_acp` 本番コードおよび `agent_os_daemon.dart` を完全閉鎖。 |
| **Wave 4 後半**（**2 並列可**） | `WP-4B` ∥ `WP-4C` | - `WP-4B`: `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（1 本のみ）<br/>- `WP-4C`: `packages/agent_workbench/lib/src/kanban_cli_runner.dart`、`packages/agent_workbench/test/kanban_cli_runner_profile_test.dart`（2 本のみ） | **$\text{Files}(\text{WP-4B}) \cap \text{Files}(\text{WP-4C}) = \emptyset$（競合 0 件）**。`E3-4` により `agent_acp` と `agent_workbench` の相互 import も 0 件。`dart pub get` 禁止。 |
| **Wave 5**（直列） | `WP-5A` → `WP-5B` | `WP-5A`: `build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe` 再ビルドのみ（ソース・文書編集 0 件）<br/>`WP-5B`: `docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md`（5 本のみ） | 直列実行かつ `WP-5B` は `packages/**`・`build/*.exe` を 1 バイトも変更しないため、`WP-5A` の全テスト結果および 3 `.exe` SHA-256 が独立受け入れ時まで 100% 保持される。 |

### 3.2 新規作成ファイル全 20 件（[40_specification.md](./40_specification.md) §5.1 実リスト全数照合）

> [!NOTE]
> [40_specification.md](./40_specification.md) §5.1 の見出しには「17 ファイル」・`packages/agent_drivers` 小見出しには「6 ファイル」と表記されているが、同節の実箇条書きリストは `agent_drivers` **7 件** ＋ `agent_runtime` **1 件** ＋ `agent_decision` **11 件** ＋ `agent_acp` **1 件** ＝ **計 20 ファイル**である。本書では実リスト全 **20 件**（`N-01`〜`N-20`）を 1 件の漏れなく割り当てる。

| 台帳 ID | 新規作成ファイルパス（`40_specification.md` §5.1 実リスト全 20 件） | 対応設計 ID / REQ | 排他担当 WP（Wave） |
| :---: | :--- | :--- | :--- |
| `N-01` | `packages/agent_drivers/lib/src/decision/decision_models.dart` | `[D-3003]` / `REQ-01` | **`WP-1B`**（Wave 1 後半） |
| `N-02` | `packages/agent_drivers/lib/src/decision/decision_base_url_validator.dart` | `[D-3005]` / `REQ-01` | **`WP-1B`**（Wave 1 後半） |
| `N-03` | `packages/agent_drivers/lib/src/decision/system_one_decision_codec.dart` | `[D-3004]` / `REQ-01` | **`WP-1B`**（Wave 1 後半） |
| `N-04` | `packages/agent_drivers/lib/src/decision/openai_decisions_codec.dart` | `[D-3004]` / `REQ-01` | **`WP-1B`**（Wave 1 後半） |
| `N-05` | `packages/agent_drivers/lib/src/decision/decision_driver.dart` | `[D-3004]`, `[D-3005]` / `REQ-01`, `REQ-04` | **`WP-1B`**（Wave 1 後半） |
| `N-06` | `packages/agent_drivers/test/decision_models_config_and_catalog_test.dart` | `[D-3001]`, `[D-3002]` / `REQ-02`, `REQ-01` AC3 | **`WP-1A`**（Wave 1 前半） |
| `N-07` | `packages/agent_drivers/test/decision_driver_multi_provider_test.dart` | `[D-3003]`〜`[D-3005]` / `REQ-01`, `REQ-04` AC3 | **`WP-1B`**（Wave 1 後半） |
| `N-08` | `packages/agent_runtime/lib/src/services/decision_evaluation_port.dart` | `[D-3012]` / `REQ-09` | **`WP-2A`**（Wave 2） |
| `N-09` | `packages/agent_decision/pubspec.yaml` | `[D-3006]` / `REQ-03`, `REQ-07` | **`WP-2A`**（Wave 2） |
| `N-10` | `packages/agent_decision/lib/agent_decision.dart` | `[D-3006]` / `REQ-03` | **`WP-2A`**（Wave 2: 初期 `library;` 枠）→ **`WP-3A`**（Wave 3: 公開バレル完成 ※Gate G2 跨ぎ直列） |
| `N-11` | `packages/agent_decision/lib/src/decision_system_service.dart` | `[D-3006]`, `[D-3012]`, `[D-3015]` / `REQ-03`, `REQ-06`, `REQ-09` | **`WP-3A`**（Wave 3） |
| `N-12` | `packages/agent_decision/lib/src/decision_availability_resolver.dart` | `[D-3006]` / `REQ-03` | **`WP-3A`**（Wave 3） |
| `N-13` | `packages/agent_decision/lib/src/resolvers/own_session_io_spill_reader.dart` | `[D-3008]` / `REQ-04`, `REQ-05` | **`WP-3A`**（Wave 3） |
| `N-14` | `packages/agent_decision/lib/src/resolvers/decision_target_resolver.dart` | `[D-3008]` / `REQ-04`, `REQ-05` | **`WP-3A`**（Wave 3） |
| `N-15` | `packages/agent_decision/lib/src/evaluation/decision_rank_batcher.dart` | `[D-3007]` / `REQ-04` | **`WP-3A`**（Wave 3） |
| `N-16` | `packages/agent_decision/lib/src/syscalls/decision_command_specs.dart` | `[D-3007]`, `[D-3009]` / `REQ-03`, `REQ-04`, `REQ-05` | **`WP-3A`**（Wave 3） |
| `N-17` | `packages/agent_decision/lib/src/rpc/decision_rpc_handlers.dart` | `[D-3015]` / `REQ-06` | **`WP-3A`**（Wave 3） |
| `N-18` | `packages/agent_decision/test/decision_service_evaluate_and_rank_test.dart` | `[D-3006]`〜`[D-3008]` / `REQ-03`, `REQ-04` | **`WP-3A`**（Wave 3） |
| `N-19` | `packages/agent_decision/test/decision_security_acl_and_quota_test.dart` | `[D-3008]`, `[D-3009]` / `REQ-05` | **`WP-3A`**（Wave 3） |
| `N-20` | `packages/agent_acp/test/decision_service_integration_test.dart` | `[D-3006]`, `[D-3010]`〜`[D-3015]` / `REQ-03`, `REQ-05`, `REQ-06`, `REQ-09` | **`WP-4A`**（Wave 4 前半） |

### 3.3 既存編集ファイル全 50 件（[40_specification.md](./40_specification.md) §5.2 全数照合）

| 台帳 ID | 既存編集ファイルパス（`40_specification.md` §5.2 実在確認済み全 50 件） | 対応設計 ID / 変更役割 | 排他担当 WP（Wave） |
| :---: | :--- | :--- | :--- |
| `E-01` | `packages/agent_wire/lib/src/acp_protocol_constants.dart` | `[D-3015]` `AcpMethods.decisionStatus` 追加 | **`WP-1A`**（Wave 1 前半） |
| `E-02` | `packages/agent_wire/test/secret_redactor_and_wire_utils_test.dart` | `[D-3015]` 定数テスト追加 | **`WP-1A`**（Wave 1 前半） |
| `E-03` | `packages/agent_drivers/lib/agent_drivers.dart` | `[D-3003]`〜`[D-3005]` `src/decision/*` export 追加 | **`WP-1B`**（Wave 1 後半） |
| `E-04` | `packages/agent_drivers/lib/src/llm/models_config.dart` | `[D-3001]` `DecisionWireFormat`, `DecisionModelConfig`, `"providers"` 省略, 生キー拒否 | **`WP-1A`**（Wave 1 前半） |
| `E-05` | `packages/agent_drivers/lib/src/llm/model_family_catalog.dart` | `[D-3002]` `isExcludedDecisionOnlyFamily`, `gemini-decision-*` 静的 Vision `true` | **`WP-1A`**（Wave 1 前半） |
| `E-06` | `packages/agent_drivers/lib/src/llm/llm_provider_strategy.dart` | `[D-3002]` カタログパーサ Decision 専用ファミリ除外 | **`WP-1A`**（Wave 1 前半） |
| `E-07` | `packages/agent_drivers/lib/src/llm/provider_endpoint_registry.dart` | `[D-3004]` Decisions エンドポイント正規化ヘルパ | **`WP-1B`**（Wave 1 後半） |
| `E-08` | `packages/agent_drivers/lib/src/llm/provider_execution_queue.dart` | `[D-3005]` `configureBucket` ＆ `applyModelsConfig` Decision バケット同期 | **`WP-1B`**（Wave 1 後半） |
| `E-09` | `packages/agent_runtime/lib/agent_runtime.dart` | `[D-3012]` `decision_evaluation_port.dart` export 追加 | **`WP-2A`**（Wave 2） |
| `E-10` | `packages/agent_runtime/lib/src/services/system_service.dart` | `[D-3010]` `ServiceSessionCompilationContext` 拡張、`[D-3012]` `ServiceHostRuntime` ポート IF | **`WP-2A`**（Wave 2） |
| `E-11` | `packages/agent_runtime/lib/src/services/service_registry.dart` | `[D-3010]` Ring 3／隔離 Read-Only 減衰派生、`[D-3011]` `buildMountedServicesReport` 可視性同期 | **`WP-2A`**（Wave 2） |
| `E-12` | `packages/agent_runtime/lib/src/context_inspection_service.dart` | `[D-3010]`, `[D-3011]` 環境／設定伝播＆`schemaContext` 連携 | **`WP-2A`**（Wave 2） |
| `E-13` | `packages/agent_runtime/lib/src/bootstrap/session_context_compiler.dart` | `[D-3010]` `isConsultSession` Read-Only サービス権限・索引連結整合 | **`WP-2A`**（Wave 2） |
| `E-14` | `packages/agent_runtime/lib/src/worker/isolate_worker_host.dart` | `[D-3010]` Ring 3 子減衰サービス権限・索引配線 | **`WP-2A`**（Wave 2） |
| `E-15` | `packages/agent_runtime/lib/src/worker/child_attempt_launcher.dart` | `[D-3010]` 子 CSpace 付与・`childServiceIndexProvider` 連結 | **`WP-2A`**（Wave 2） |
| `E-16` | `packages/agent_runtime/lib/src/kernel_bootstrap.dart` | `[D-3010]` Ring 3 / `consult:*` / `conference:*` 減衰委譲配線 | **`WP-2A`**（Wave 2） |
| `E-17` | `packages/agent_runtime/test/service_registry_validation_test.dart` | `[D-3011]`, `[D-3012]` `_FullStubSystemServiceHost` 追従＋可視性同期テスト | **`WP-2A`**（Wave 2） |
| `E-18` | `packages/agent_runtime/test/derive_child_session_and_primitives_test.dart` | `[D-3010]` Ring 3 / `consult:*` 減衰委譲＆Hook V2 `[D-2910]` 隔離維持テスト | **`WP-2A`**（Wave 2） |
| `E-19` | `packages/agent_conference/lib/src/conference_system_service.dart` | `[D-3013]` `decisionPortProvider: () => runtime.decisionEvaluationPort` 配線 | **`WP-3B`**（Wave 3） |
| `E-20` | `packages/agent_conference/lib/src/group_chat_orchestrator.dart` | `[D-3013]` `brainstorm` ラウンドロビン発言者意図ゲート＆Fail-Open | **`WP-3B`**（Wave 3） |
| `E-21` | `packages/agent_conference/test/conference_convene_and_service_test.dart` | `[D-3012]` `_FakeConferenceHost` 追従 → `[D-3013]` 発言者ゲートテスト追加 | **`WP-2A`**（Wave 2: モック追従）→ **`WP-3B`**（Wave 3: ゲートテスト ※Gate G2 跨ぎ直列） |
| `E-22` | `packages/agent_growth/lib/src/growth_system_service.dart` | `[D-3014]` `decisionPortProvider: () => runtime.decisionEvaluationPort` 配線 | **`WP-3C`**（Wave 3） |
| `E-23` | `packages/agent_growth/lib/src/growth_coordinator.dart` | `[D-3014]` 自動 `retrospective` トリアージ＆3 系統強制バイパス＆Fail-Open | **`WP-3C`**（Wave 3） |
| `E-24` | `packages/agent_growth/test/growth_system_service_test.dart` | `[D-3012]` `_FakeRuntimeHost` 追従 → `[D-3014]` トリアージテスト追加 | **`WP-2A`**（Wave 2: モック追従）→ **`WP-3C`**（Wave 3: トリアージテスト ※Gate G2 跨ぎ直列） |
| `E-25` | `packages/agent_kanban/test/kanban_system_event_bus_test.dart` | `[D-3012]` `_CapturingSystemServiceHost` ポート getter/setter 追加 | **`WP-2A`**（Wave 2） |
| `E-26` | `packages/agent_kanban/test/kanban_system_service_lifecycle_test.dart` | `[D-3012]` `_MockSystemServiceHost` ポート getter/setter 追加 | **`WP-2A`**（Wave 2） |
| `E-27` | `packages/agent_acp/pubspec.yaml` | `[D-3015]` `agent_decision: ^0.1.0` 依存追加 | **`WP-2A`**（Wave 2） |
| `E-28` | `packages/agent_acp/lib/src/server/service_profile_resolver.dart` | `[D-3015]` `full` 7 / `coding` 5 / `core` 0、`kKnownBuiltinServiceIds` 7 種 | **`WP-4A`**（Wave 4 前半） |
| `E-29` | `packages/agent_acp/lib/src/acp_server.dart` | `[D-3012]` ポート保持＆委譲 → `[D-3015]` `DecisionSystemService` マウント | **`WP-2A`**（Wave 2: ポート実装）→ **`WP-4A`**（Wave 4 前半: マウント ※Gate G2/G3 跨ぎ直列） |
| `E-30` | `packages/agent_acp/lib/src/server/acp_bootstrap_wiring.dart` | `[D-3010]` `ServiceSessionCompilationContext` へ `modelsConfig`/`envLoader` 伝播 | **`WP-4A`**（Wave 4 前半） |
| `E-31` | `packages/agent_acp/lib/src/cli/context_inspect_subcommand.dart` | `[D-3015]` `DecisionSystemService` 組込 | **`WP-4A`**（Wave 4 前半） |
| `E-32` | `packages/agent_acp/test/acp_rpc_router_and_syscall_catalog_test.dart` | `[D-3015]` フル RPC ルート数 `64` → `65`、`AcpMethods.decisionStatus` | **`WP-4A`**（Wave 4 前半） |
| `E-33` | `packages/agent_acp/test/service_profile_resolver_test.dart` | `[D-3015]` `full` 7 / `coding` 5 マトリクス追従 | **`WP-4A`**（Wave 4 前半） |
| `E-34` | `packages/agent_acp/test/four_config_matrix_test.dart` | `[D-3015]` `mountedServices` `'decision'` 反映＆`_fm_agent_os/decision/status` | **`WP-4A`**（Wave 4 前半） |
| `E-35` | `packages/agent_acp/test/context_inspect_tokens_test.dart` | `[D-3011]`, `[D-3015]` 7/5 サービス一覧、未設定 `0 tok` vs 有効設定 `index > 0` | **`WP-4A`**（Wave 4 前半） |
| `E-36` | `packages/agent_acp/test/no_kanban_mount_and_mock_service_test.dart` | `[D-3015]` `enableKanban: false` デフォルトマウント一覧へ `'decision'` 追加 | **`WP-4A`**（Wave 4 前半） |
| `E-37` | `packages/agent_acp/test/conference_service_integration_test.dart` | `[D-3015]` フル RPC ルート数 `64` → `65` 追従 | **`WP-4A`**（Wave 4 前半） |
| `E-38` | `packages/agent_acp/test/growth_service_integration_test.dart` | `[D-3015]` デフォルト 7 種・`coding` 5 種・フル RPC `64` → `65` 追従 | **`WP-4A`**（Wave 4 前半） |
| `E-39` | `packages/agent_acp/test/observer_integration_test.dart` | `[D-3015]` `--disable-service observer` 有効 ID 一覧へ `'decision'` 追加 | **`WP-4A`**（Wave 4 前半） |
| `E-40` | `packages/agent_acp/test/acp_cli_profile_forwarding_test.dart` | `[D-3015]` `--help` `'decision'` 表記および転送テスト追加 | **`WP-4A`**（Wave 4 前半） |
| `E-41` | `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` | `[D-3016]` 14 pkg・7 Ring 1（42 順序対）・`E3-7`・クリーン `PATH` 拡張 | **`WP-4B`**（Wave 4 後半） |
| `E-42` | `packages/agent_workbench/lib/src/kanban_cli_runner.dart` | `[D-3015]` `_allowedServiceIds` 7 種化・プロファイルヘルプ文言同期 | **`WP-4C`**（Wave 4 後半） |
| `E-43` | `packages/agent_workbench/test/kanban_cli_runner_profile_test.dart` | `[D-3015]` `'decision'` フラグ転送＆7/5 プロファイルヘルプ追従 | **`WP-4C`**（Wave 4 後半） |
| `E-44` | `pubspec.yaml`（＋`dart pub get` による `pubspec.lock`） | `[D-3006]`, `[D-3016]` `workspace:` へ `packages/agent_decision` 追加（14 pkg） | **`WP-2A`**（Wave 2） |
| `E-45` | `mise.toml` | `[D-3006]`, `[D-3016]` 14 pkg 化・`build:daemon`/`build:cli`/`test` 追加 | **`WP-2A`**（Wave 2） |
| `E-46` | `docs/service_architect.md` | `[D-3016]` As-Built 同期（7 Ring 1・42 順序対・`agent_decision`・内部ポート） | **`WP-5B`**（Wave 5 後半） |
| `E-47` | `docs/architect.md` | `[D-3016]` As-Built 同期（14 pkg・`DecisionDriver`・`models.json` `"decision"`） | **`WP-5B`**（Wave 5 後半） |
| `E-48` | `docs/ref_kernel.md` | `[D-3016]` As-Built 同期（Ring 0 無変更・43 syscall・汎用減衰派生・アンカー保護） | **`WP-5B`**（Wave 5 後半） |
| `E-49` | `docs/ref_cli.md` | `[D-3016]` As-Built 同期（7/5/0 プロファイル・`context inspect`・65 RPC） | **`WP-5B`**（Wave 5 後半） |
| `E-50` | `docs/ref_app.md` | `[D-3016]` As-Built 同期（Pure-Wire `KanbanCliRunner` 7 サービス ID 対応） | **`WP-5B`**（Wave 5 後半） |

- **全数照合結果**: 新規作成 **20 / 20 件**（`N-01`〜`N-20`）＋ 既存編集 **50 / 50 件**（`E-01`〜`E-50`、＋`pubspec.lock` 更新および `WP-5A` での `build/*.exe` 3 本再生成）＝ **全 70 ファイル 100% 割当完了・漏れ 0 件・同一 Wave 並列重複 0 件**。
- **編集禁止ファイル**: `packages/agent_kernel/**`（全 WP 編集禁止・差分 0 行）、ならびに管理正本 `docs/plan_20261226_ring1_decision/{90_status,env_manifest}.md`（Lv.2 leader 専任・全 Lv.3 WP 編集禁止）。

---

## 4. 要件（`REQ-01`〜`REQ-09`）＆設計 ID（`D-3001`〜`D-3016`）トレーサビリティ（`90_status.md` 転記用）

### 4.1 REQ → 設計 ID → 担当 WP 対応表

| REQ ID | 対象設計 ID（`40_specification.md` §3） | 担当 WP（実装 → 統合／全体検証／文書） | Evidence class |
| :--- | :--- | :--- | :---: |
| **`REQ-01`** | `D-3002, D-3003, D-3004, D-3005` | `WP-1A, WP-1B, WP-5A` | `E1`, `E3` |
| **`REQ-02`** | `D-3001, D-3002` | `WP-1A, WP-5A` | `E1`, `E3` |
| **`REQ-03`** | `D-3006, D-3007, D-3011` | `WP-2A, WP-3A, WP-4A, WP-5A` | `E1`, `E3` |
| **`REQ-04`** | `D-3005, D-3007, D-3008` | `WP-1B, WP-3A, WP-5A` | `E1`, `E3` |
| **`REQ-05`** | `D-3008, D-3009, D-3010` | `WP-2A, WP-3A, WP-4A, WP-5A` | `E1`, `E3` |
| **`REQ-06`** | `D-3011, D-3015` | `WP-1A, WP-2A, WP-3A, WP-4A, WP-4C, WP-5A` | `E1`, `E2` |
| **`REQ-07`** | `D-3016` | `WP-2A, WP-4B, WP-5A` | `E1`, `E2`, `E3` |
| **`REQ-08`** | `D-3016` | `WP-5B` | `E3` |
| **`REQ-09`** | `D-3012, D-3013, D-3014` | `WP-2A, WP-3A, WP-3B, WP-3C, WP-4A, WP-4B, WP-5A` | `E1`, `E3` |

### 4.2 設計 ID（`D-3001`〜`D-3016`）全 16 件逆引き確認

| 設計 ID | 担当 WP | 設計 ID | 担当 WP | 設計 ID | 担当 WP | 設計 ID | 担当 WP |
| :---: | :--- | :---: | :--- | :---: | :--- | :---: | :--- |
| `D-3001` | `WP-1A` | `D-3005` | `WP-1B` | `D-3009` | `WP-3A` | `D-3013` | `WP-3B, WP-4A` |
| `D-3002` | `WP-1A` | `D-3006` | `WP-2A, WP-3A` | `D-3010` | `WP-2A, WP-4A` | `D-3014` | `WP-3C, WP-4A` |
| `D-3003` | `WP-1B` | `D-3007` | `WP-3A` | `D-3011` | `WP-2A, WP-4A` | `D-3015` | `WP-1A, WP-3A, WP-4A, WP-4C, WP-5A` |
| `D-3004` | `WP-1B` | `D-3008` | `WP-3A` | `D-3012` | `WP-2A, WP-3A, WP-4A` | `D-3016` | `WP-2A, WP-4B, WP-5A, WP-5B` |

---

## 5. 各ワークパッケージ詳細定義

### WP-1A: Wire 定数・`ModelsConfig.decision` 拡張・チャットモデルカタログ非汚染

```text
WP-ID / 目的 / 対応REQ:
  WP-1A（担当役: fm-dev-develop / Wave 1 前半・直列単独）
  目的: AcpMethods.decisionStatus 定数を追加し、.agent_os/models.json トップレベル "decision"（短縮文字列＋詳細オブジェクト・"providers" 省略対応・生キー直書き拒否・4 段階パス解決継承）およびチャット用モデルカタログからの Decision 専用ファミリ除外（対話兼務 gpt-6-luna 維持・gemini-decision-* 静的 Vision true）を実装・単体検証する。
  対応REQ / 設計ID: REQ-02, REQ-01 (AC3), REQ-06 (AC3c) / [D-3001], [D-3002], [D-3015] (Wire 定数部)

必要な入力・参照版:
  - 基準ソース版: git HEAD 41491cc
  - 仕様正本: docs/plan_20261226_ring1_decision/40_specification.md §4、42_spec_drivers_and_models_config.md §1〜§2・§6(1)、42_spec_os_internal_ports_profiles_and_purity.md §4.2(1)

変更する範囲と維持する振る舞い:
  - 排他編集対象ファイル（6 本のみ）:
    1. packages/agent_wire/lib/src/acp_protocol_constants.dart（E-01）
    2. packages/agent_wire/test/secret_redactor_and_wire_utils_test.dart（E-02）
    3. packages/agent_drivers/lib/src/llm/models_config.dart（E-04）
    4. packages/agent_drivers/lib/src/llm/model_family_catalog.dart（E-05）
    5. packages/agent_drivers/lib/src/llm/llm_provider_strategy.dart（E-06）
    6. packages/agent_drivers/test/decision_models_config_and_catalog_test.dart（N-06, 新規）
  - 編集禁止（共通ガードレール）:
    - packages/agent_kernel/**（Ring 0 差分 0 行厳守）
    - packages/agent_drivers/lib/agent_drivers.dart（WP-1B 排他所有。models_config.dart は既存の llm_drivers.dart 経由で自動再 export 済み）
    - 全 pubspec.*・mise.toml・他 11 パッケージ全般（dart pub get 実行禁止）
  - 維持する振る舞い:
    - ModelsConfig({providers, decision}) の既存呼び出し互換（decision 既定 null）
    - チャット用 providers.<id>（特に openai-compat / autoFetch: false）と Decision 設定の完全非干渉
    - OpenAI 対話兼務モデル gpt-6-luna のチャットカタログ維持（強制除外しない）

作る成果:
  - AcpMethods.decisionStatus = '_fm_agent_os/decision/status' と定数テスト
  - [D-3001] DecisionWireFormat / DecisionModelConfig / ModelsConfig.decision パース（"providers" 省略時早期 return 解消、生 API キー直書き拒否＆秘密値非混入警告、型不正時 Fail-Safe null）
  - [D-3002] ModelFamilyCatalog.isExcludedDecisionOnlyFamily・各プロバイダ parseCatalogResponse 適用・lookupStaticVisionCapability の gemini-decision-* true 判定
  - decision_models_config_and_catalog_test.dart（42_spec_drivers_and_models_config.md §6(1) の全検証項目）

開始条件・依存:
  - 開始条件: なし（implement 工程開始直後に即時着手可能）
  - 依存 WP: なし

完了条件・確認方法:
  1. dart analyze（ワークスペース全 13 パッケージでエラー・警告 0 件）
  2. dart test packages/agent_wire/test packages/agent_drivers/test（新規 decision_models_config_and_catalog_test.dart を含む全件通過）
  3. git diff 41491cc -- packages/agent_kernel/ が空（差分 0 行）

統合先・後続への引き渡し:
  - WP-1B へ DecisionWireFormat / DecisionModelConfig / ModelFamilyCatalog 拡張を引き渡す。

未実施・未解決:
  - なし
```

---

### WP-1B: マルチプロバイダ `DecisionDriver`・6 プロバイダ Wire コーデック・SSRF 防御・Queue チャンク調停

```text
WP-ID / 目的 / 対応REQ:
  WP-1B（担当役: fm-dev-develop / Wave 1 後半・直列単独）
  目的: Canonical Decision IR（3 質問プリミティブ・静止画 PNG/JPEG/WebP・正規化回答・Usage）と 6 対応プロバイダ Wire コーデック（openai-compat 2 方言吸収・nous-portal 0 HTTP Fail-Fast）、カスタム baseUrl の SSRF 防御（0.0.0.0 正規化前検査・followRedirects = false）、SecretRedactor 登録、ProviderExecutionQueue バケット分離＆1 HTTP チャンク単位 Lease 調停を実装・検証する。
  対応REQ / 設計ID: REQ-01, REQ-04 (AC3 チャンク分割・Fail-Closed 基盤) / [D-3003], [D-3004], [D-3005]

必要な入力・参照版:
  - WP-1A 完了後の作業ツリー
  - 仕様正本: docs/plan_20261226_ring1_decision/40_specification.md §4、42_spec_drivers_and_models_config.md §3〜§5・§6(2)、docs/cheatsheet/llm_decisions_api.md §2〜§3

変更する範囲と維持する振る舞い:
  - 排他編集対象ファイル（9 本のみ）:
    1. packages/agent_drivers/lib/src/decision/decision_models.dart（N-01, 新規）
    2. packages/agent_drivers/lib/src/decision/decision_base_url_validator.dart（N-02, 新規）
    3. packages/agent_drivers/lib/src/decision/system_one_decision_codec.dart（N-03, 新規）
    4. packages/agent_drivers/lib/src/decision/openai_decisions_codec.dart（N-04, 新規）
    5. packages/agent_drivers/lib/src/decision/decision_driver.dart（N-05, 新規）
    6. packages/agent_drivers/lib/src/llm/provider_endpoint_registry.dart（E-07）
    7. packages/agent_drivers/lib/src/llm/provider_execution_queue.dart（E-08）
    8. packages/agent_drivers/lib/agent_drivers.dart（E-03）
    9. packages/agent_drivers/test/decision_driver_multi_provider_test.dart（N-07, 新規）
  - 編集禁止（共通ガードレール）:
    - packages/agent_kernel/**（Ring 0 差分 0 行・LlmProviderId 7 種不変）
    - 全 pubspec.*・mise.toml・他 12 パッケージ全般（dart pub get 実行禁止）
  - 維持する振る舞い:
    - 既存 7 チャット LlmDriver・ProviderEndpointRegistry 既存チャット用 URI 正規化・OllamaMetadataClient 10 分 positive キャッシュの非破壊維持
    - 正規化回答からモデル生成自由文・legend 文字列を完全排除（自由記述テキスト 0 文字）

作る成果:
  - [D-3003] DecisionQuestion（Predicate / Choice / Score）・DecisionImageInput・DecisionAnswer・DecisionUsage
  - [D-3004] SystemOneDecisionCodec（local-ollama, ollama-cloud 4枚/4MiB 上限, gemini x-goog-api-key & ?key= 禁止 & 両 usage, openrouter 揺れ吸収, openai-compat: systemone + result.answers アンラップ）、OpenAiDecisionsCodec（openai questions[]/answers[] Array & detail: "high" & refusal, openai-compat: openai_decisions）、DecisionDriver / DecisionRouter（nous-portal 0 HTTP UNSUPPORTED_DECISION_PROVIDER recoverable: false、Vision preflight）
  - [D-3005] DecisionBaseUrlValidator（カスタム baseUrl の 0.0.0.0/[::] 正規化前 IpAddressGuard 検査・DNS リバインディング防止・followRedirects = false）、SecretRedactor 事前登録、ProviderExecutionQueue（configureBucket / applyModelsConfig Decision 専用バケット分離・同一ホスト単一 GPU 共有・1 HTTP チャンク単位 acquire/finally release・途中失敗 Fail-Closed & accumulatedUsage 保持）
  - decision_driver_multi_provider_test.dart（ローカル HttpServer モック＆DnsLookupCallback DI による 42_spec_drivers_and_models_config.md §6(2) の全検証項目）

開始条件・依存:
  - 開始条件: WP-1A 完了
  - 依存 WP: WP-1A

完了条件・確認方法（Gate G1 条件）:
  1. dart analyze（ワークスペース全 13 パッケージでエラー・警告 0 件）
  2. dart test packages/agent_wire/test packages/agent_drivers/test（全件通過）
  3. git diff 41491cc -- packages/agent_kernel/ が空（差分 0 行）

統合先・後続への引き渡し:
  - Gate G1 通過後、Wave 2（WP-2A）および Wave 3（WP-3A）へ DecisionDriver 公開 API を引き渡す。

未実施・未解決:
  - なし
```

---

### WP-2A: `agent_runtime` 汎用減衰委譲・内部評価ポート＆全 7 ホスト追従・14 パッケージ目ワークスペース登録

```text
WP-ID / 目的 / 対応REQ:
  WP-2A（担当役: fm-dev-develop / Wave 2・直列単独・dart pub get 単独独占）
  目的: ① ルート pubspec.yaml / mise.toml / packages/agent_decision 初期枠 / packages/agent_acp/pubspec.yaml を一括登録して dart pub get を完了させ、② packages/agent_runtime に Ring 3・consult:*・conference:* への汎用 Read-Only サービス減衰委譲（[D-3010]）と buildMountedServicesReport の CSpace 可視性同期（[D-3011]）を実装し、③ ServiceHostRuntime に疎結合 RuntimeDecisionEvaluationPort（[D-3012]）を追加すると同時に全 7 実装／モッククラスを追従させ、全 14 パッケージの dart analyze = 0 エラーを維持する。
  対応REQ / 設計ID: REQ-03 (AC1, AC2a), REQ-05 (AC3), REQ-06 (AC2), REQ-07 (AC2, AC3), REQ-09 (AC1) / [D-3006] (pkg枠), [D-3010], [D-3011], [D-3012], [D-3016] (14 pkg枠)

必要な入力・参照版:
  - Gate G1 通過済みの作業ツリー
  - 仕様正本: docs/plan_20261226_ring1_decision/40_specification.md §4・§5、42_spec_decision_service_and_security.md §1.1・§5〜§6、42_spec_os_internal_ports_profiles_and_purity.md §1（[D-3012] 厳密 IF）・§5.1

変更する範囲と維持する振る舞い:
  - 排他編集対象ファイル（21 本＋pubspec.lock 更新）:
    - ワークスペース＆14 pkg 登録（5 本＋pubspec.lock）:
      1. pubspec.yaml（E-44：workspace に packages/agent_decision 追加）
      2. mise.toml（E-45：14 pkg 表記、build:daemon / build:cli sources と test に packages/agent_decision 追加）
      3. packages/agent_decision/pubspec.yaml（N-09, 新規：[D-3006] §1.1 のコア 5 pkg＋crypto/glob/http/path のみ依存、他 6 Ring 1 依存 0 件）
      4. packages/agent_decision/lib/agent_decision.dart（N-10, 新規初期枠：`library;` のみで全 14 pkg analyze を通過させる）
      5. packages/agent_acp/pubspec.yaml（E-27：`agent_decision: ^0.1.0` 追加）
    - packages/agent_runtime（11 本）:
      6. packages/agent_runtime/lib/src/services/decision_evaluation_port.dart（N-08, 新規：[D-3012] §1.1 の RuntimeDecisionPredicateQuery / RuntimeDecisionPredicateOutcome / RuntimeDecisionEvaluationPort シグネチャと厳密一致）
      7. packages/agent_runtime/lib/agent_runtime.dart（E-09）
      8. packages/agent_runtime/lib/src/services/system_service.dart（E-10：ServiceSessionCompilationContext オプション環境フィールド＋ServiceHostRuntime.decisionEvaluationPort / setDecisionEvaluationPort）
      9. packages/agent_runtime/lib/src/services/service_registry.dart（E-11）
      10. packages/agent_runtime/lib/src/context_inspection_service.dart（E-12）
      11. packages/agent_runtime/lib/src/bootstrap/session_context_compiler.dart（E-13）
      12. packages/agent_runtime/lib/src/worker/isolate_worker_host.dart（E-14）
      13. packages/agent_runtime/lib/src/worker/child_attempt_launcher.dart（E-15）
      14. packages/agent_runtime/lib/src/kernel_bootstrap.dart（E-16）
      15. packages/agent_runtime/test/service_registry_validation_test.dart（E-17：_FullStubSystemServiceHost 明示追従＋[D-3011] テスト）
      16. packages/agent_runtime/test/derive_child_session_and_primitives_test.dart（E-18：[D-3010] 減衰委譲＆Hook V2 [D-2910] 隔離維持テスト）
    - ServiceHostRuntime 実装／モック同時追従（5 本 — コンパイルエラー＆実行時 NoSuchMethodError 防止）:
      17. packages/agent_acp/lib/src/acp_server.dart（E-29：AcpServer の _decisionEvaluationPort 保持・getter/setter と _ScopedSystemServiceHost の委譲のみ実装。DecisionSystemService マウントは WP-4A で行う）
      18. packages/agent_kanban/test/kanban_system_event_bus_test.dart（E-25：_CapturingSystemServiceHost 追従）
      19. packages/agent_kanban/test/kanban_system_service_lifecycle_test.dart（E-26：_MockSystemServiceHost 追従）
      20. packages/agent_conference/test/conference_convene_and_service_test.dart（E-21：_FakeConferenceHost ポート getter/setter 明示実装のみ）
      21. packages/agent_growth/test/growth_system_service_test.dart（E-24：_FakeRuntimeHost ポート getter/setter 明示実装のみ）
  - 編集禁止（共通ガードレール）:
    - packages/agent_kernel/**（Ring 0 差分 0 行厳守）
    - packages/agent_runtime 内に特定サービス名 'decision' を一切ハードコードしない（E3-6 厳守）
    - KernelBootstrapConfig.deriveChildSession 本体の Hook V2 [D-2910] 隔離契約（personaConsult / retrospective でサービス Hook 3 種を const [] にリセット）を 1 行も崩さない
  - 維持する振る舞い:
    - コア固定 43 syscall、既存 6 本番サービスが Ring 3 / consult:* / conference:* へ一切露出しない境界、buildMountedServicesReport() 引数なし呼び出しの後方互換

作る成果:
  - 14 パッケージ Pub Workspace 解決完了（dart pub get 成功）
  - [D-3010] 汎用 Read-Only サービス減衰委譲（Ring 3 非 WebResearcher / consult:* / conference:* 許可、WebResearcher / Bootstrap / Retrospective / MemoryConsolidate 完全遮断）
  - [D-3011] buildMountedServicesReport(cspace, schemaContext) による CSpace 非保持サービスの estimatedServiceIndexTokens = 0 同期
  - [D-3012] RuntimeDecisionEvaluationPort 契約および全 7 ServiceHostRuntime 実装クラスの完全コンパイル・実行整合

開始条件・依存:
  - 開始条件: Gate G1 通過（WP-1A, WP-1B 完了）
  - 依存 WP: WP-1A, WP-1B

完了条件・確認方法（Gate G2 条件）:
  1. dart pub get が終了コード 0 で成功すること
  2. dart analyze（ワークスペース全 14 パッケージでエラー・警告 0 件）
  3. dart test packages/agent_runtime/test packages/agent_kanban/test packages/agent_conference/test packages/agent_growth/test（全件通過）
  4. git diff 41491cc -- packages/agent_kernel/ が空（差分 0 行）

統合先・後続への引き渡し:
  - Gate G2 通過により、Wave 3 の 3 並列 WP（WP-3A, WP-3B, WP-3C）を同時に解放する。

未実施・未解決:
  - なし
```

---

### WP-3A: 新規 Ring 1 パッケージ `packages/agent_decision` 本体・セキュリティ境界・2 テストスイート

```text
WP-ID / 目的 / 対応REQ:
  WP-3A（担当役: fm-dev-develop / Wave 3・WP-3B および WP-3C と共有ツリー完全排他並列可）
  目的: packages/agent_decision に DecisionSystemService（最小権限マウント・未設定/資格情報欠落時 0 tok & 0 HTTP・ソフトフォールバック・内部評価ポート提供）、discoverable 2 コマンド evaluate / rank（意味的データダイオード応答・自由文 0 文字・バッチパッキング・決定論ソート）、VFS Path ACL / 自セッション専用 io_spill リーダー / jj diff ロック＆ACL / VFS 画像 EXIF 除去＆自セッション mediaId 検証、QuotaLedger 計上＆メイン会話アンカー非更新、_fm_agent_os/decision/status RPC・serviceStatus.decision・decision.* EventBus、および単体・境界テスト 2 本を実装・検証する。
  対応REQ / 設計ID: REQ-03, REQ-04, REQ-05, REQ-06 (AC3), REQ-09 (AC1, AC4) / [D-3006], [D-3007], [D-3008], [D-3009], [D-3012], [D-3015]

必要な入力・参照版:
  - Gate G2 通過済みの作業ツリー
  - 仕様正本: docs/plan_20261226_ring1_decision/40_specification.md §4、42_spec_decision_service_and_security.md §1〜§4・§7、42_spec_os_internal_ports_profiles_and_purity.md §1.2・§4.2

変更する範囲と維持する振る舞い:
  - 排他編集対象ファイル（packages/agent_decision/{lib,test}/** の 10 本のみ）:
    1. packages/agent_decision/lib/agent_decision.dart（N-10, 公開バレル完成）
    2. packages/agent_decision/lib/src/decision_system_service.dart（N-11, 新規）
    3. packages/agent_decision/lib/src/decision_availability_resolver.dart（N-12, 新規）
    4. packages/agent_decision/lib/src/resolvers/own_session_io_spill_reader.dart（N-13, 新規）
    5. packages/agent_decision/lib/src/resolvers/decision_target_resolver.dart（N-14, 新規）
    6. packages/agent_decision/lib/src/evaluation/decision_rank_batcher.dart（N-15, 新規）
    7. packages/agent_decision/lib/src/syscalls/decision_command_specs.dart（N-16, 新規）
    8. packages/agent_decision/lib/src/rpc/decision_rpc_handlers.dart（N-17, 新規）
    9. packages/agent_decision/test/decision_service_evaluate_and_rank_test.dart（N-18, 新規）
    10. packages/agent_decision/test/decision_security_acl_and_quota_test.dart（N-19, 新規）
  - 編集禁止（共通ガードレール）:
    - packages/agent_kernel/**（Ring 0 差分 0 行厳守）
    - packages/agent_decision/pubspec.yaml を含む全 pubspec.*・mise.toml・他 13 パッケージ全般（dart pub get 実行禁止）
    - 他 6 Ring 1 パッケージの import 厳禁（E3-6）、ServiceHostExtensions の参照厳禁、直接 stdout 参照厳禁（E3-3）
    - pcb.memory.recordActualPromptTokensAnchor の呼び出し・参照厳禁（[D-3009] §4.1(2)）
  - 維持する振る舞い:
    - 未設定・無効・キー欠落・nous-portal 時は 0 HTTP で ServiceSessionContribution.empty を返し Segment 0 を 1 バイトも変化させない
    - すべての VFS/Spill/Media/画像/Quota 事前検査をドライバ HTTP 送信前に Fail-Closed で完了させ、応答 JSON に生本文抜粋・自由記述文を 1 文字も含めない

作る成果:
  - [D-3006] DecisionAvailabilityResolver（0 HTTP オフライン判定）＆ DecisionSystemService（Core+Workspace+Runtime 最小権限マウント・冪等 dispose・ソフトフォールバック hint）
  - [D-3007] evaluate / rank discoverable 2 コマンド（direct: 0、厳密 inputSchema additionalProperties: false・接続/認証引数非公開・非 null example・バッチパッキング・決定論タイブレーク・自由文 0 文字応答）
  - [D-3008] OwnSessionIoSpillReader（4 階層非 symlink ＆自セッション厳密一致）＆ DecisionTargetResolver（VFS checkProtected: true、jj diff ロック＆deniedSubpaths ハンク除去、PureDartImageSanitizer オンメモリ EXIF 除去、自セッション履歴/スワップ mediaId 所属検証）
  - [D-3009] QuotaConsumption.recordUsage の finally 計上・EDQUOT 事前拒否・recordActualPromptTokensAnchor 0 参照
  - [D-3012]/[D-3015] RuntimeDecisionEvaluationPort 内部実装（Fail-Open null 返却・mount 時登録／dispose 時解除）、_fm_agent_os/decision/status ハンドラ（秘密情報ゼロ・0 HTTP）、serviceStatus.decision、decision.evaluated / decision.error EventBus 配信
  - 42_spec_decision_service_and_security.md §7(1)(2) を網羅する 2 テストスイート

開始条件・依存:
  - 開始条件: Gate G2 通過（WP-1A, WP-1B, WP-2A 完了）
  - 依存 WP: WP-1A, WP-1B, WP-2A（WP-3B, WP-3C と並列実行可能）

完了条件・確認方法:
  1. dart analyze packages/agent_decision（エラー・警告 0 件）
  2. dart test packages/agent_decision/test（全 2 テストスイート通過）
  3. git diff 41491cc -- packages/agent_kernel/ が空（差分 0 行）

統合先・後続への引き渡し:
  - Gate G3 で WP-3B・WP-3C と合流し、WP-4A（AcpServer / ContextInspectSubcommand 統合）へ DecisionSystemService を引き渡す。

未実施・未解決:
  - なし
```

---

### WP-3B: `Conference` `brainstorm` ラウンドロビン発言者意図ゲートと完全 Fail-Open（`packages/agent_conference`）

```text
WP-ID / 目的 / 対応REQ:
  WP-3B（担当役: fm-dev-develop / Wave 3・WP-3A および WP-3C と共有ツリー完全排他並列可）
  目的: packages/agent_conference の GroupChatOrchestrator に RuntimeDecisionEvaluationPort 経由の brainstorm ラウンドロビン発言者意図ゲートを実装し、閾値未満候補ペルソナの生成 LLM 0 回軽量 [PASS]（未読画像ポインタ維持）、明示 @mention および delphi / debate 非介入、未設定・非マウント時 0 HTTP、実行時障害時の完全 Fail-Open フォールバックを実現・検証する。
  対応REQ / 設計ID: REQ-09 (AC1, AC2, AC4) / [D-3012], [D-3013]

必要な入力・参照版:
  - Gate G2 通過済みの作業ツリー
  - 仕様正本: docs/plan_20261226_ring1_decision/42_spec_os_internal_ports_profiles_and_purity.md §1.2・§2・§6(1)

変更する範囲と維持する振る舞い:
  - 排他編集対象ファイル（packages/agent_conference/{lib,test}/** の 3 本のみ）:
    1. packages/agent_conference/lib/src/conference_system_service.dart（E-19）
    2. packages/agent_conference/lib/src/group_chat_orchestrator.dart（E-20）
    3. packages/agent_conference/test/conference_convene_and_service_test.dart（E-21）
  - 編集禁止（共通ガードレール）:
    - packages/agent_kernel/**（Ring 0 差分 0 行厳守）
    - package:agent_decision の import 厳禁（E3-6：42 順序対相互 import 0 件）
    - 全 pubspec.*・mise.toml・他 13 パッケージ全般（dart pub get 実行禁止）
  - 維持する振る舞い:
    - 明示 @mention 指名ターン・初回デフォルト応答者ターン・delphi / debate プロトコルの既存動作 100% 維持
    - 軽量 [PASS] 時に ctx.lastCommittedImageIndexByPersona[speakerPersonaId] を一切更新しない（[D-1713] 未読画像保護不変条件）
    - decisionPortProvider 未指定・未設定・非マウント時は追加 HTTP 0 回、タイムアウト／エラー時は例外を送出せず既存生成 [PASS] 確認フローへ透過フォールバック

作る成果:
  - [D-3013] ConferenceSystemService.mountWith の関数ゲッター配線（() => runtime.decisionEvaluationPort、マウント順非依存）および GroupChatOrchestrator のラウンドロビン意図ゲート＆Fail-Open 実装
  - conference_convene_and_service_test.dart への 42_spec_os_internal_ports_profiles_and_purity.md §6(1) 全観点テスト追加

開始条件・依存:
  - 開始条件: Gate G2 通過（WP-2A 完了）
  - 依存 WP: WP-2A（WP-3A, WP-3C と並列実行可能）

完了条件・確認方法:
  1. dart analyze packages/agent_conference（エラー・警告 0 件）
  2. dart test packages/agent_conference/test（全件通過）
  3. git diff 41491cc -- packages/agent_kernel/ が空（差分 0 行）

統合先・後続への引き渡し:
  - Gate G3 で WP-3A・WP-3C と合流し、WP-4A の AcpServer 実サービス間疎結合統合テストへ引き渡す。

未実施・未解決:
  - なし
```

---

### WP-3C: `Growth` 自動 `retrospective` 事後内省トリアージ・必須 3 系統強制バイパス・完全 Fail-Open（`packages/agent_growth`）

```text
WP-ID / 目的 / 対応REQ:
  WP-3C（担当役: fm-dev-develop / Wave 3・WP-3A および WP-3B と共有ツリー完全排他並列可）
  目的: packages/agent_growth の GrowthCoordinator に RuntimeDecisionEvaluationPort 経由の自動 retrospective 事後内省トリアージを実装し、閾値未満の平凡ターンの ws-retro-* 作成・LLM 内省スキップ（非 LLM テレメトリ更新＆昇格は維持）、必須 3 系統（明示 reflect／ロールバック＆suspectTentativeSkills 非空／card_rework）の強制バイパス実行、未設定・非マウント時 0 HTTP、および障害時完全 Fail-Open フォールバックを実現・検証する。
  対応REQ / 設計ID: REQ-09 (AC1, AC3, AC4) / [D-3012], [D-3014]

必要な入力・参照版:
  - Gate G2 通過済みの作業ツリー
  - 仕様正本: docs/plan_20261226_ring1_decision/42_spec_os_internal_ports_profiles_and_purity.md §1.2・§3・§6(1)

変更する範囲と維持する振る舞い:
  - 排他編集対象ファイル（packages/agent_growth/{lib,test}/** の 3 本のみ）:
    1. packages/agent_growth/lib/src/growth_system_service.dart（E-22）
    2. packages/agent_growth/lib/src/growth_coordinator.dart（E-23）
    3. packages/agent_growth/test/growth_system_service_test.dart（E-24）
  - 編集禁止（共通ガードレール）:
    - packages/agent_kernel/**（Ring 0 差分 0 行厳守）
    - package:agent_decision の import 厳禁（E3-6：42 順序対相互 import 0 件）
    - 全 pubspec.*・mise.toml・他 13 パッケージ全般（dart pub get 実行禁止）
  - 維持する振る舞い:
    - 必須内省 3 系統（① triggerReflectNow / triggerReflectForPersona［manual_reflect］、② onRollbackTriggered / handleRollbackCompletedEvent［rollback］および suspectTentativeSkills 非空ターン、③ kanban.learning_confirmed の outcomeKind == 'card_rework'）ならびに memory_consolidate ジョブは絶対にスキップせず 100% 従来どおり実行
    - トリアージスキップ時も非 LLM スキルテレメトリ更新（使用回数・成功数・tentative -> verified 自動昇格）を 100% 維持
    - 未設定・非マウント時は追加 HTTP 0 回、タイムアウト／エラー時は完全 Fail-Open で従来どおり内省ジョブを投入

作る成果:
  - [D-3014] GrowthSystemService.mountWith の関数ゲッター配線（() => runtime.decisionEvaluationPort、マウント順非依存）および GrowthCoordinator の自動 retrospective トリアージ・triageSkippedCount 状態公開・3 系統強制バイパス・Fail-Open 実装
  - growth_system_service_test.dart への 42_spec_os_internal_ports_profiles_and_purity.md §6(1) 全観点テスト追加

開始条件・依存:
  - 開始条件: Gate G2 通過（WP-2A 完了）
  - 依存 WP: WP-2A（WP-3A, WP-3B と並列実行可能）

完了条件・確認方法（Gate G3 合流条件）:
  1. dart analyze packages/agent_growth（エラー・警告 0 件；Gate G3 合流時にルート dart analyze 全 14 pkg = 0 エラー確認）
  2. dart test packages/agent_growth/test（全件通過；Gate G3 合流時に decision / conference / growth 3 pkg 全テスト緑確認）
  3. git diff 41491cc -- packages/agent_kernel/ が空（差分 0 行）

統合先・後続への引き渡し:
  - Gate G3 で WP-3A・WP-3B と合流し、WP-4A の AcpServer 統合へ引き渡す。

未実施・未解決:
  - なし
```

---

### WP-4A: `packages/agent_acp` Composition Root 統合（7/5/0 プロファイル・フル 65 RPC・`context inspect`）と結合／契約テスト

```text
WP-ID / 目的 / 対応REQ:
  WP-4A（担当役: fm-dev-develop / Wave 4 前半・直列単独）
  目的: packages/agent_acp に確定 3 段階プロファイル（full 7 / coding 5 / core 0・kKnownBuiltinServiceIds 7 種）、AcpServer への DecisionSystemService マウント（フル構成 65 RPC ルート）、AcpBootstrapWiring の modelsConfig / envLoader 伝播、ContextInspectSubcommand 組込を実装し、新規 decision_service_integration_test.dart（AcpServer 上での未設定 0 tok・コマンド往復・Ring/セッション境界・65 RPC・非マウント -32601・Conference/Growth 内部ポート連携）および既存契約テスト 9 本の追従を完了させる。
  対応REQ / 設計ID: REQ-03, REQ-05, REQ-06, REQ-09 / [D-3010], [D-3011], [D-3012], [D-3013], [D-3014], [D-3015]

必要な入力・参照版:
  - Gate G3 通過済みの作業ツリー（WP-3A, WP-3B, WP-3C すべて合流済み）
  - 仕様正本: docs/plan_20261226_ring1_decision/40_specification.md §4・§5.2、42_spec_decision_service_and_security.md §5〜§6、42_spec_os_internal_ports_profiles_and_purity.md §1.2・§4・§6(2)

変更する範囲と維持する振る舞い:
  - 排他編集対象ファイル（14 本のみ；stage3_architecture_and_purity_test.dart は除外）:
    1. packages/agent_acp/lib/src/server/service_profile_resolver.dart（E-28）
    2. packages/agent_acp/lib/src/acp_server.dart（E-29：DecisionSystemService マウント追加）
    3. packages/agent_acp/lib/src/server/acp_bootstrap_wiring.dart（E-30）
    4. packages/agent_acp/lib/src/cli/context_inspect_subcommand.dart（E-31）
    5. packages/agent_acp/test/decision_service_integration_test.dart（N-20, 新規）
    6. packages/agent_acp/test/acp_rpc_router_and_syscall_catalog_test.dart（E-32）
    7. packages/agent_acp/test/service_profile_resolver_test.dart（E-33）
    8. packages/agent_acp/test/four_config_matrix_test.dart（E-34）
    9. packages/agent_acp/test/context_inspect_tokens_test.dart（E-35）
    10. packages/agent_acp/test/no_kanban_mount_and_mock_service_test.dart（E-36）
    11. packages/agent_acp/test/conference_service_integration_test.dart（E-37）
    12. packages/agent_acp/test/growth_service_integration_test.dart（E-38）
    13. packages/agent_acp/test/observer_integration_test.dart（E-39）
    14. packages/agent_acp/test/acp_cli_profile_forwarding_test.dart（E-40）
  - 編集禁止（共通ガードレール）:
    - packages/agent_kernel/**（Ring 0 差分 0 行厳守）
    - packages/agent_acp/test/stage3_architecture_and_purity_test.dart（WP-4B 排他所有）
    - 全 pubspec.*・mise.toml・他 13 パッケージ全般（dart pub get 実行禁止）
  - 維持する振る舞い:
    - kAcpSyscallCatalog 42 記述子（コア 43 syscall）不変、デーモン stdout 100% NDJSON 純粋性（E3-3）
    - --disable-service decision / --profile core 非マウント時は _fm_agent_os/decision/status が -32601 で Fail-Closed となり、models.json に "decision" があっても内部評価ポートが null（0 HTTP）のまま保たれること

作る成果:
  - [D-3015] 7 サービスプロファイル（core 0 / coding 5 / full 7）、AcpServer フル 65 RPC ルート、ContextInspectSubcommand 組込、[D-3010] AcpBootstrapWiring 環境／設定伝播
  - decision_service_integration_test.dart および追従契約テスト 9 本の完走

開始条件・依存:
  - 開始条件: Gate G3 通過（WP-3A, WP-3B, WP-3C すべて完了）
  - 依存 WP: WP-3A, WP-3B, WP-3C

完了条件・確認方法（Gate G4a 条件）:
  1. dart analyze（ワークスペース全 14 パッケージでエラー・警告 0 件）
  2. packages/agent_acp/test 配下の stage3_architecture_and_purity_test.dart を除く全テストスイート（新規 decision_service_integration_test.dart 含む）がすべて通過すること
  3. git diff 41491cc -- packages/agent_kernel/ が空（差分 0 行）

統合先・後続への引き渡し:
  - Gate G4a 通過により、Wave 4 後半の 2 並列 WP（WP-4B および WP-4C）を解放する。

未実施・未解決:
  - なし
```

---

### WP-4B: `stage3_architecture_and_purity_test.dart` の 14 パッケージ・7 Ring 1（42 順序対）拡張

```text
WP-ID / 目的 / 対応REQ:
  WP-4B（担当役: fm-dev-develop / Wave 4 後半・WP-4C と共有ツリー完全排他並列可）
  目的: packages/agent_acp/test/stage3_architecture_and_purity_test.dart を 14 パッケージ・7 本番 Ring 1 サービスへ拡張し、E3-1（14 pkg ＆下層非依存）、E3-3（packages/agent_decision/lib の直接 stdout 0 件）、E3-4（agent_workbench 非依存）、E3-6（コア 5 pkg＋workbench の agent_decision 非参照、および 7 Ring 1 全 42 順序対の相互依存／相互 import 0 件）、E3-7（DecisionSystemService ServiceManifest ラウンドトリップ契約）、ならびに 3 .exe クリーン PATH 検査への decision ケース追加を実装する。
  対応REQ / 設計ID: REQ-07 (AC1, AC2, AC4), REQ-09 (AC1) / [D-3016]

必要な入力・参照版:
  - Gate G4a 通過済みの作業ツリー（WP-4A 完了）
  - 仕様正本: docs/plan_20261226_ring1_decision/42_spec_os_internal_ports_profiles_and_purity.md §5.1〜§5.2

変更する範囲と維持する振る舞い:
  - 排他編集対象ファイル（1 本のみ）:
    1. packages/agent_acp/test/stage3_architecture_and_purity_test.dart（E-41）
  - 編集禁止（共通ガードレール）:
    - packages/agent_kernel/**（Ring 0 差分 0 行厳守）
    - 上記 1 ファイル以外の全ファイル（build/*.exe を含む；AOT 再ビルドは WP-5A が単独実施）
  - 維持する振る舞い:
    - 既存の E3-1〜E3-7 全検査の厳格性を一切緩和しない（[D-3016] §5.1(2) のとおり、コア層に正当に属する DecisionDriver / DecisionModelConfig / RuntimeDecisionEvaluationPort 等と、Ring 1 固有の DecisionSystemService / 'svc:decision' / '_fm_agent_os/decision/' 等を正確に区別した正規表現にする）

作る成果:
  - [D-3016] 14 パッケージ・7 Ring 1（checkedPairs == 42）・DecisionSystemService Manifest・クリーン PATH decision ケースを含む stage3_architecture_and_purity_test.dart

開始条件・依存:
  - 開始条件: Gate G4a 通過（WP-4A 完了）
  - 依存 WP: WP-4A（WP-4C と並列実行可能）

完了条件・確認方法:
  1. dart analyze（ワークスペース全 14 パッケージでエラー・警告 0 件）
  2. dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "E3-"（静的 E3-1〜E3-7 全グループ通過；※AOT .exe クリーン PATH グループは WP-5A の mise run build 直後に全件実行する）
  3. git diff 41491cc -- packages/agent_kernel/ が空（差分 0 行）

統合先・後続への引き渡し:
  - Gate G4 で WP-4C と合流し、Wave 5（WP-5A: fm-dev-tester）へ引き渡す。

未実施・未解決:
  - なし
```

---

### WP-4C: Pure-Wire `packages/agent_workbench` の `KanbanCliRunner` 7 サービス ID 対応

```text
WP-ID / 目的 / 対応REQ:
  WP-4C（担当役: fm-dev-develop / Wave 4 後半・WP-4B と共有ツリー完全排他並列可）
  目的: Pure-Wire packages/agent_workbench の KanbanCliRunner._allowedServiceIds を 7 種（'decision' 追加）へ更新し、--profile / --enable-service / --disable-service のヘルプ文言を ServiceProfileResolver と完全一致させ、フラグ転送テストと agent_workbench 全テストスイートを検証する。
  対応REQ / 設計ID: REQ-06 (AC1) / [D-3015]

必要な入力・参照版:
  - Gate G4a 通過済みの作業ツリー（WP-4A 完了済みで実デーモンも 7 サービス対応済み）
  - 仕様正本: docs/plan_20261226_ring1_decision/42_spec_os_internal_ports_profiles_and_purity.md §4.1

変更する範囲と維持する振る舞い:
  - 排他編集対象ファイル（2 本のみ）:
    1. packages/agent_workbench/lib/src/kanban_cli_runner.dart（E-42）
    2. packages/agent_workbench/test/kanban_cli_runner_profile_test.dart（E-43）
  - 編集禁止（共通ガードレール）:
    - packages/agent_kernel/**（Ring 0 差分 0 行厳守）
    - packages/agent_workbench/web/**・kanban_ui_assets.dart・全 pubspec.*・mise.toml・他 13 パッケージ全般（Decision 専用 Web UI パネルは対象外）
  - 維持する振る舞い:
    - E3-4 Pure-Wire 境界（agent_wire 以外のエンジン・Ring 1 パッケージ非依存）、未知サービス ID 時の exitCode = 64

作る成果:
  - [D-3015] KanbanCliRunner._allowedServiceIds 7 種化＆ヘルプ同期、kanban_cli_runner_profile_test.dart の 'decision' フラグ転送・ヘルプ検証

開始条件・依存:
  - 開始条件: Gate G4a 通過（WP-4A 完了）
  - 依存 WP: WP-4A（WP-4B と並列実行可能）

完了条件・確認方法（Gate G4 合流条件）:
  1. dart analyze packages/agent_workbench（Gate G4 合流時にルート dart analyze 全 14 pkg = 0 エラー確認）
  2. dart test packages/agent_workbench/test（実デーモン E2E を含む全 18 スイート通過）
  3. mise run web:check（終了コード 0）
  4. git diff 41491cc -- packages/agent_kernel/ が空（差分 0 行）

統合先・後続への引き渡し:
  - Gate G4 で WP-4B と合流し、Wave 5（WP-5A: fm-dev-tester）へ全コード・テスト一式を引き渡す。

未実施・未解決:
  - なし
```

---

### WP-5A: 全体統合検証・3 AOT `.exe` 再ビルド・全 14 pkg `mise run check`・SDK 除外クリーン `PATH` 実観測

```text
WP-ID / 目的 / 対応REQ:
  WP-5A（担当役: fm-dev-tester / Wave 5 前半・直列単独）
  目的: 全実装完了後の作業ツリーに対し、Windows 単体 AOT 3 .exe 再ビルド（mise run build）、stage3_architecture_and_purity_test.dart 全件実行、全 14 パッケージ静的解析＆自動テスト完走（mise run check / --concurrency=4）、Ring 0 差分 0 行＆コア 43 syscall 確認、および SDK 除外クリーン PATH 環境での 3 .exe 実起動観測（E2）を実施し、env_manifest.md 更新用の SHA-256・テスト資産件数を採取・報告する。
  対応REQ / 設計ID: REQ-06, REQ-07 / [D-3015], [D-3016]

必要な入力・参照版:
  - Gate G4 通過済みの作業ツリー（WP-1A〜WP-4C 全完了）
  - 仕様正本: docs/plan_20261226_ring1_decision/30_requirement.md REQ-06・REQ-07・§4.1、42_spec_os_internal_ports_profiles_and_purity.md §5.1〜§5.2・§6(2)

変更する範囲と維持する振る舞い:
  - 再生成されるビルド成果物のみ:
    - build/agent_os_daemon.exe
    - build/acp_cli_client.exe
    - build/acp_kanban_app.exe
  - 編集禁止（厳守）:
    - packages/**（packages/agent_kernel/** を含む全ソース・テスト）・docs/**・pubspec.*・mise.toml の編集は一切禁止（不具合発見時は自己修正せず、再現コマンドと期待対観測結果を leader へ返却する）
    - 一時検証ディレクトリや一時スクリプトが必要な場合はプロジェクトトップの .planworks/ または OS 一時ディレクトリのみを使用し、検証完了後に削除する（docs/ 配下への一時ファイル作成禁止）

作る成果（確認項目と返却報告データ）:
  1. AOT 再ビルド＆ハッシュ採取（E1）:
     - mise run build が終了コード 0 で完了し、Get-FileHash -Algorithm SHA256 で 3 .exe の SHA-256 とファイルサイズを記録する。
  2. アーキテクチャ純粋性＆AOT 統合テスト全件（E1）:
     - dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart（静的 E3-1〜E3-7［14 pkg・42 順序対］＋再ビルド済み 3 .exe テスト全件）が終了コード 0 で通過すること。
  3. ワークスペース全 14 パッケージ品質ゲート（E1）:
     - mise run check（web:check ＋ 全 14 pkg dart analyze エラー・警告 0 件 ＋ 全 14 pkg dart test 全件通過；必要に応じて dart test --concurrency=4 での安定完走も確認）が終了コード 0 で通過すること。
  4. SDK 除外クリーン PATH での 3 .exe 実起動観測（E2）:
     - dart / mise を除外したクリーン PATH サブシェル上で以下を実観測し記録する:
       a) 3 .exe（agent_os_daemon.exe, acp_cli_client.exe, acp_kanban_app.exe）および acp_cli_client.exe context inspect --help の --help 出力に decision と 7 サービスプロファイル表記が含まれること。
       b) acp_cli_client.exe context inspect --json（HTTP 0 回）にて、.agent_os/models.json 未設定時は decision の estimatedToolSchemaTokens == 0 かつ estimatedServiceIndexTokens == 0、有効設定（例: local-ollama/d3:4b）時は direct: 0, discoverable: 2, estimatedToolSchemaTokens: 0, estimatedServiceIndexTokens > 0 が観測されること。
       c) agent_os_daemon.exe のフル構成起動（_fm_agent_os/decision/status 成功・秘密情報ゼロ）および --disable-service decision / --profile core 起動時（_fm_agent_os/decision/status が -32601 Method not found で Fail-Closed）の双方で stdout が 100% 純粋な JSON-RPC 2.0 NDJSON であること。
       d) acp_kanban_app.exe（既定および --disable-service decision）が KANBAN_READY で正常起動・応答すること。
  5. Ring 0 不変＆テスト件数集計（E3）:
     - git diff 41491cc -- packages/agent_kernel/ が完全に空（0 行）であること。
     - (Get-ChildItem -Path packages -Recurse -Filter "*_test.dart").Count の最終実件数（env_manifest.md 更新材料）。

開始条件・依存:
  - 開始条件: Gate G4 通過（WP-1A〜WP-4C すべて完了）
  - 依存 WP: WP-1A, WP-1B, WP-2A, WP-3A, WP-3B, WP-3C, WP-4A, WP-4B, WP-4C

完了条件・確認方法（Gate G5 条件）:
  - 上記 1〜5 のすべてが失敗・skip・観測不能 0 件で合格し、コマンド・期待対実際・3 .exe SHA-256 が返却報告に揃っていること。

統合先・後続への引き渡し:
  - Gate G5 通過後、leader が env_manifest.md 更新材料を回収し、Wave 5 後半（WP-5B: fm-dev-release）を起動する。

未実施・未解決:
  - なし
```

---

### WP-5B: As-Built 現行 5 文書（`docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md`）同期

```text
WP-ID / 目的 / 対応REQ:
  WP-5B（担当役: fm-dev-release / Wave 5 後半・直列単独）
  目的: 実装・全件検証完了後の確定仕様（As-Built）に合わせて現行 5 文書を矛盾なく同期し、実装済み範囲と後続移管／対象外事項を明確に区別する。
  対応REQ / 設計ID: REQ-08 / [D-3016]

必要な入力・参照版:
  - Gate G5 通過済みの作業ツリーおよび WP-5A 実測証跡（CLI --help 実出力・RPC 数・テスト結果）
  - 仕様正本: docs/plan_20261226_ring1_decision/30_requirement.md REQ-08・§3、40_specification.md §2〜§4、42_spec_os_internal_ports_profiles_and_purity.md §5.2(2)、docs/cheatsheet/llm_decisions_api.md

変更する範囲と維持する振る舞い:
  - 排他編集対象ファイル（現行 5 文書のみ）:
    1. docs/service_architect.md（E-46）
    2. docs/architect.md（E-47）
    3. docs/ref_kernel.md（E-48）
    4. docs/ref_cli.md（E-49）
    5. docs/ref_app.md（E-50）
  - 編集禁止（厳守 — WP-5A バイナリ・テスト証跡の同一性保護）:
    - packages/**（packages/agent_kernel/** 含む全コード・テスト）、build/*.exe、pubspec.*、mise.toml
    - docs/plan_20261226_ring1_decision/**（90_status.md, env_manifest.md 等）および docs/plan_index.md（leader 専任）
  - 維持する振る舞い:
    - 既存確定仕様の記述を壊さず、今回実装した確定事項のみを現行文書へ反映する
    - 後続移管事項（音声入力、DirtySwap / Hook V2 追加内部連携等）および対象外事項（新規 LlmProviderId、CLI /decision スラッシュコマンド、Web Workbench 専用管理 UI パネル）を実装済みと誤記せず明確に区別する

作る成果:
  - [D-3016] §5.2(2) に基づく現行 5 文書の As-Built 同期:
    - 14 パッケージ構成・コア固定 43 syscall（kAcpSyscallCatalog 42）・Ring 0 差分 0 行・7 本番 Ring 1 サービス（42 順序対）・フル 65 RPC ルート
    - packages/agent_decision（DecisionSystemService、未設定時 0 tok、discoverable 2 コマンド evaluate / rank、意味的データダイオード、VFS ACL／自セッション io_spill／自セッション mediaId 境界、許可 Ring／セッション範囲、QuotaLedger 計上＆アンカー非更新、_fm_agent_os/decision/status、decision.* EventBus）
    - packages/agent_drivers のマルチプロバイダ DecisionDriver（6 対応プロバイダ＋openai-compat 2 方言、nous-portal 拒否）および .agent_os/models.json "decision"（短縮／詳細両対応、生キー禁止、チャットカタログ除外＆兼務 gpt-6-luna 維持）
    - ServiceHostRuntime.decisionEvaluationPort 経由の Conference brainstorm ラウンドロビン発言者意図ゲート＆Growth 事後内省トリアージ（必須 3 系統強制バイパス＆完全 Fail-Open）
    - 確定 3 段階プロファイル（core 0 / coding 5 / full 7）、3 バイナリ --enable/disable-service decision、Pure-Wire KanbanCliRunner 7 サービス ID

開始条件・依存:
  - 開始条件: Gate G5 通過（WP-5A 完了）
  - 依存 WP: WP-5A

完了条件・確認方法（Gate G6 条件）:
  1. 更新した現行 5 文書と実装コード・llm_decisions_api.md・CLI --help 実出力・WP-5A テスト結果との突合確認（E3）
  2. git diff 41491cc -- packages/agent_kernel/ が空（差分 0 行）
  3. git status --porcelain packages/ build/ pubspec.yaml pubspec.lock mise.toml が WP-5A 完了時点から一切変化していないこと（WP-5A の E1/E2 証跡および 3 .exe SHA-256 の有効性保持）

統合先・後続への引き渡し:
  - Gate G6 通過後、Lv.2 implement leader が env_manifest.md および 90_status.md を更新し、独立した fm-dev-acceptance へ最終受け入れ判定を委譲する（§6）。

未実施・未解決:
  - なし
```

---

## 6. 独立受け入れ（`fm-dev-acceptance`）への引き渡し条件

Gate G6（`WP-1A`〜`WP-5B` 全 10 WP 完了）到達後、Lv.2 `implement` leader は以下を整えて独立した Lv.3 `fm-dev-acceptance`（read-only 判定専任）を起動する：

1. **環境宣言の更新（leader 実施）**:
   - `WP-5A` が採取した実装後ソース版・未コミット変更範囲・最終テストファイル総数・再ビルド後 3 `.exe` の SHA-256・変更履歴を `docs/plan_20261226_ring1_decision/env_manifest.md` へ反映する。
2. **進捗正本の最新化（leader 実施）**:
   - [90_status.md](./90_status.md) の `REQ-01`〜`REQ-09` 全 9 行について `WP`・`Implementer state: implemented`・`Evidence`（実在ファイルパス＋検索文字列アンカー）を記録し、`state: accepting` へ更新する（`Acceptance` 列は `unverified` のまま保持し、leader 自身で `pass` を書き込まない）。
3. **独立受け入れ範囲（`fm-dev-acceptance` 実施）**:
   - `env_manifest.md` の対象ソース版・`git diff 41491cc -- packages/agent_kernel/`（0 行）・テストファイル件数・3 `.exe` SHA-256 を read-only で独立再採取して同一性を照合し、[30_requirement.md](./30_requirement.md) の `REQ-01`〜`REQ-09` 全受入条件に対して `E1` / `E2` / `E3` 証跡に基づき独立に `pass / fail / unverified / human-pending` を判定する。
