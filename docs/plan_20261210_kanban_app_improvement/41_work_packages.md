# 41_work_packages.md — ワークパッケージ計画・排他所有権・依存 DAG・完了確認手順（`acp_kanban_app` 実用改善＆不具合解消）

- **プラン**: `docs/plan_20261210_kanban_app_improvement/`
- **基準ソース版**: Git HEAD `0fd86710adcff3882b6bd03631b38d42cdc4d866`
- **入力正本**:
  - 要求・受入条件: [30_requirement.md](./30_requirement.md)（`REQ-01` 〜 `REQ-08`）
  - 全体設計・横断契約: [40_specification.md](./40_specification.md)
  - 詳細仕様①（モデル優先順・隔離 WS 設定探索・分離ループ上限）: [42_spec_model_and_runtime_limits.md](./42_spec_model_and_runtime_limits.md)（`[D-1501]` 〜 `[D-1505]`）
  - 詳細仕様②（ループ上限一時停止・継続再開・自動レビュー＆履歴）: [42_spec_board_review_and_resume.md](./42_spec_board_review_and_resume.md)（`[D-1506]` 〜 `[D-1512]`）
  - 詳細仕様③（ACP RPC・Bridge・REST/WS・3 ペイン UI・Pure-Wire）: [42_spec_acp_workbench_and_ui.md](./42_spec_acp_workbench_and_ui.md)（`[D-1513]` 〜 `[D-1519]`）
- **進捗管理正本**: [90_status.md](./90_status.md)

> [!IMPORTANT]
> - 各判断規則・優先順・バリデーション境界・ワイヤ契約の正本は [40_specification.md](./40_specification.md) および各 `42_spec_*.md` の該当設計 ID（`[D-1501]`〜`[D-1519]`）に置く。本計画書では独自表現への書き換えを行わず、正本仕様箇所への参照と作業範囲・依存・検証手順を定義する。
> - 各 WP（最終統合・実機確認 `WP-5` を含む）の完了報告は作業単位の完了確認であり、**それ自体で `REQ-01`〜`REQ-08` の `Acceptance: pass` を確定するものではない**。全 WP 完了後、Lv.2 `implement` leader は独立した `fm-dev-acceptance` 専門役へ成果版と証跡（`E1` / `E2` / `E3`）を引き渡して受け入れ判定を受けること。

---

## 1. WP 分割方針・実行 DAG・並列可否と排他ファイル所有権マトリクス

### 1.1 分割方針（全 5 WP 構成）

1. **高凝集・単独検証可能な 5 単位への分解**:
   - **バックエンド直列ストリーム（`WP-1 -> WP-2 -> WP-3`）**:
     - `WP-1`（モデル 7 階層優先順・隔離 WS 親探索・分離ループ上限基盤＋既存テスト 2 件の同時整合更新）
     - `WP-2`（ループ上限一時停止・ワンアクション継続再開・自動レビュー保護／リマインド／履歴保存・4 文脈ランタイム統合）
     - `WP-3`（`packages/agent_acp` の新設／拡張 JSON-RPC・デーモン分離上限管理・`session/update._meta` ツール稼働メタデータ）
     - `packages/agent_runtime` 内でコンパイル依存および実行時連携を持つ要素を `WP-1 -> WP-2` の直列順序にし、さらに `[D-1519]` §5.2 で特定済みの既存テスト 2 ファイル更新を `[D-1501]` と同じ `WP-1` 内で完結させることで、途中段階でテストが壊れたまま後続 WP へ渡ることを防止する。
   - **Pure-Wire フロントエンド／ワークベンチ独立ストリーム（`WP-4`）**:
     - `packages/agent_workbench` は `agent_wire`, `args`, `path` のみに依存しエンジン 5 パッケージを一切 import しない Pure-Wire 構造であり、JSON-RPC / REST / WS ワイヤ契約は [40_specification.md](./40_specification.md) §3.2 および [42_spec_acp_workbench_and_ui.md](./42_spec_acp_workbench_and_ui.md) §1〜§4 で確定済みである。したがって `WP-4` はインメモリ JSON-RPC モックハーネス（`WireJsonRpcPeer`）を用いて **`WP-1`〜`WP-3` とファイル衝突ゼロで完全並列に実装・単体検証** できる（単一 worker で直列実行する場合も `WP-1 -> WP-2 -> WP-3 -> WP-4` の順でそのまま実行可能）。
   - **最終結合・全パッケージ回帰・AOT 再ビルド・実機観測ゲート（`WP-5`）**:
     - `WP-3` と `WP-4` の双方が揃った時点で、`KanbanServer` × 実 `agent_os_daemon` サブプロセス結合 E2E、全 7 パッケージ `dart analyze` / `dart test`（`E3-1`〜`E3-5` 含む）、`mise run build` による全 3 AOT `.exe` 再ビルド、および形態 A（`dart run` JIT）／形態 B（クリーン `PATH` 下の単体 `build/acp_kanban_app.exe` AOT）実機観測（`E2`）を一括実施する。

### 1.2 実行依存 DAG（Mermaid フローチャート）

```mermaid
flowchart LR
  BASE["基準版 Git HEAD<br/>0fd86710..."]

  subgraph S_BACKEND["ストリーム A: Engine & ACP Daemon (直列)"]
    WP1["WP-1 (fm-dev-develop)<br/>ModelResolver 7階層・親.env探索<br/>分離上限基盤 & 既存2テスト更新<br/>[D-1501..1505, D-1519§5.2]"]
    WP2["WP-2 (fm-dev-develop)<br/>上限一時停止・続けて再開<br/>自動レビュー保護/所見保存・4文脈統合<br/>[D-1503, D-1505..1512]"]
    WP3["WP-3 (fm-dev-develop)<br/>ACP RPC拡張・分離上限同期<br/>session/update._meta ツール情報<br/>[D-1502, D-1504..1505, D-1513]"]
    WP1 --> WP2 --> WP3
  end

  subgraph S_WORKBENCH["ストリーム B: Pure-Wire Workbench (並列可)"]
    WP4["WP-4 (fm-dev-develop)<br/>自動承認allow_once・REST/WS API<br/>3ペインWeb UI & embed_web_assets<br/>[D-1505, D-1514..1519§5.1]"]
  end

  WP5["WP-5 (fm-dev-tester)<br/>実デーモン結合E2E・全7pkg回帰<br/>AOT 3 .exe再ビルド & 形態A/B実機観測<br/>[D-1501..1519 横断 / E1・E2・E3]"]

  ACC["独立受け入れ判定<br/>(fm-dev-acceptance)<br/>REQ-01..REQ-08 合否判定"]

  BASE --> WP1
  BASE --> WP4
  WP3 --> WP5
  WP4 --> WP5
  WP5 --> ACC
```

### 1.3 並列実行可否と排他ファイル所有権マトリクス

並列実行可能な `{WP-1, WP-2, WP-3}` と `{WP-4}` は **パッケージ単位で完全に分離** されており、さらに直列ストリーム内でも全製品ファイル・既存テストファイルの編集所有権が単一 WP に排他割り当てされている（複数 WP による同一ファイル編集 `0` 件）。

| パッケージ | 対象ファイル（変更・自動生成・新規テスト） | 所有 WP | 他 WP からの編集 |
| :--- | :--- | :---: | :---: |
| `agent_wire` / `agent_kernel` | **変更なし**（Ring 0 / Wire 純粋性維持） | — | 全面禁止 |
| `agent_drivers` | `lib/src/common/host_path_utils.dart`<br>`lib/src/llm/llm_env_loader.dart`<br>`lib/src/llm/models_config.dart`<br>`test/ws_parent_repo_config_resolution_test.dart`（新規） | **WP-1** | 禁止 |
| `agent_runtime` | `lib/src/model_resolver.dart`<br>`lib/src/context_inspection_service.dart`<br>`lib/src/persona_inspection_service.dart`<br>`lib/src/process_runner.dart`<br>`lib/src/bootstrap/bootstrap_config.dart`<br>`lib/src/kernel_bootstrap.dart`<br>`test/model_resolver_six_stage_and_inspect_test.dart`（更新）<br>`test/actor_session_and_resume_test.dart`（更新）<br>`test/persona_inspection_and_split_step_limits_test.dart`（新規） | **WP-1** | 禁止 |
| `agent_domain` | `lib/src/board_card.dart`<br>`test/board_card_and_state_machine_test.dart`（追加） | **WP-2** | 禁止 |
| `agent_drivers` | `lib/src/board/board_card_markdown_codec.dart`（互換確認・必要時のみ）<br>`lib/src/board/board_card_store.dart`（互換確認・必要時のみ）<br>`test/board_card_store_test.dart`（追加） | **WP-2** | 禁止 |
| `agent_runtime` | `lib/src/actor_session_manager.dart`<br>`lib/src/task_bound_turn_runner.dart`<br>`lib/src/board/workspace_task_ledger.dart`<br>`lib/src/board/board_learning_hooks.dart`<br>`lib/src/board/board_event_bus_runner.dart`<br>`lib/src/board/board_coordinator.dart`<br>`lib/src/prompts/agent_prompts.dart`<br>`lib/src/chat/chat_notification_bridge.dart`<br>`test/board_step_limit_resume_and_auto_review_test.dart`（新規） | **WP-2** | 禁止 |
| `agent_acp` | `bin/agent_os_daemon.dart`<br>`lib/src/acp_server.dart`<br>`lib/src/acp_event_mapper.dart`<br>`lib/src/server/acp_rpc_params.dart`<br>`lib/src/server/session_rpc_handlers.dart`<br>`lib/src/server/context_growth_rpc_handlers.dart`<br>`lib/src/server/board_rpc_handlers.dart`<br>`test/acp_kanban_improvement_rpc_test.dart`（新規） | **WP-3** | 禁止 |
| `agent_workbench` | `lib/src/kanban_cli_runner.dart`<br>`lib/src/kanban_acp_bridge.dart`<br>`lib/src/kanban_acp_bridge_renewal.dart`<br>`lib/src/kanban_server.dart`<br>`web/index.html`<br>`web/styles.css`（※10 ファイル構成固定契約、§3 WP-4 参照）<br>`web/js/01_state_and_api.js`<br>`web/js/03_pane_left_and_header.js`<br>`web/js/04_pane_center_chat.js`<br>`web/js/05_pane_right_kanban.js`<br>`web/js/08_ws_and_init.js`<br>`lib/src/kanban_ui_assets.dart`（`embed_web_assets.dart` 生成）<br>`test/kanban_improvement_bridge_and_server_test.dart`（新規）<br>`test/kanban_improvement_ui_test.dart`（新規） | **WP-4** | 禁止 |
| 横断結合 / `build/` | `packages/agent_workbench/test/kanban_improvement_daemon_e2e_test.dart`（新規）<br>`build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe`（再ビルド生成） | **WP-5** | `WP-1`〜`WP-4` 完了後に実行 |

> [!NOTE]
> 並列作業（`WP-1..3` と `WP-4` の同時進行）を行う場合、Lv.2 `implement` leader は [workflow-contract.md](../../../.agents/skills/fm-dev-process/references/workflow-contract.md)「判定と記録の権限」に従い、共有作業ツリーか分離ワークスペースか、各 WP の編集範囲・基準版・統合担当（`WP-5` 前に leader が差分照合）を `90_status.md` に記録してから起動すること。

---

## 2. WP 一覧サマリ表

| WP | 目的・対応REQ・設計ID | 入力・対象箇所 | 成果・完了条件 | 依存・統合・確認 |
| :---: | :--- | :--- | :--- | :--- |
| **WP-1** | **モデル 7 階層優先順・隔離 WS 親リポジトリ設定探索・分離ループ上限基盤と既存 2 テスト整合**<br>担当役: `fm-dev-develop`<br>REQ: `REQ-02`, `REQ-03`, `REQ-04`, `REQ-08`<br>設計ID: `D-1501`, `D-1502`, `D-1503`, `D-1504`, `D-1505`, `D-1519`(§5.2) | [42_model](./42_spec_model_and_runtime_limits.md) §1〜§5、[42_ui_acp](./42_spec_acp_workbench_and_ui.md) §5.2<br>`packages/agent_drivers/lib/src/{common,llm}/**`、`packages/agent_runtime/lib/src/{model_resolver,context_inspection_service,persona_inspection_service,process_runner,kernel_bootstrap,bootstrap/bootstrap_config}.dart` | 7 階層 `ModelResolver`＋`clearSessionModel()`、`HostPathUtils.inferMainRepositoryRoot`＋`.env`/`models.json` 親探索、`KernelBootstrap` ポリシー配線、`cwd` 連動 `PersonaInspectionService`、`LeadAgent` 動的ステップ上限＋`syncTurnExecutionLimits` を実装し、既存 2 テスト更新を含む `agent_drivers` & `agent_runtime` 全テストが `0 fail / 0 skip` | **依存なし（即時開始可・`WP-4` と並列可）**<br>完了後 `WP-2` へ引き渡し |
| **WP-2** | **ループ上限非破壊一時停止・ワンアクション継続再開・自動レビュー保護／リマインド／履歴保存・4 文脈統合**<br>担当役: `fm-dev-develop`<br>REQ: `REQ-02`, `REQ-04`, `REQ-06`, `REQ-07`, `REQ-08`<br>設計ID: `D-1503`, `D-1505`, `D-1506`, `D-1507`, `D-1508`, `D-1509`, `D-1510`, `D-1511`, `D-1512` | [42_model](./42_spec_model_and_runtime_limits.md) §3, §5.2、[42_board](./42_spec_board_review_and_resume.md) §1〜§5<br>`packages/agent_domain/lib/src/board_card.dart`、`packages/agent_drivers/lib/src/board/**`、`packages/agent_runtime/lib/src/{actor_session_manager,task_bound_turn_runner,board/**,prompts/**,chat/**}` | `STEP_LIMIT_REACHED` 一時停止（Mode B/C & Mode A スナップショット保持）、`continueRun` 継続再開＆`:review` ルーティング＆`409 ECONFLICT`、`:review` 誤実装者汚染防止＆真の職務分掌維持、未遷移 1 回リマインド＋`discussionLog`＆チャット通知保存、手動 `triggerCardReview`、4 文脈モデル＆分離上限統合テストが全件 pass | **`WP-1` 完了後（`WP-4` と並列可）**<br>`agent_domain` / `agent_drivers` / `agent_runtime` 全テスト pass 確認後 `WP-3` へ引き渡し |
| **WP-3** | **ACP RPC・デーモン分離上限管理・`session/update._meta` ツール稼働メタデータ配線**<br>担当役: `fm-dev-develop`<br>REQ: `REQ-02`〜`REQ-08`<br>設計ID: `D-1502`, `D-1504`, `D-1505`, `D-1513` | [42_model](./42_spec_model_and_runtime_limits.md) §2.2, §4.2, §5、[42_ui_acp](./42_spec_acp_workbench_and_ui.md) §1<br>`packages/agent_acp/{bin/agent_os_daemon.dart,lib/src/**}` | `session/set_config_option('default')`、`runtime_settings_get/set`（`1..1000` 検証＆常駐セッション即時再同期）、`cwd` 対応 `persona_list`、`board_answer_input(continueRun)`、`board_run_review`、`status` 拡張、`session/update._meta['fm_agent_os/tool']`（`allowedUpdateKeys` 純度維持）、`--kanban-max-steps` を実装し `agent_acp` 全テスト pass（AOT バイナリ更新前のため `stage3` AOT 検査は `WP-5` で最終確定） | **`WP-2` 完了後（`WP-4` と並列可）**<br>完了後 `WP-5` 結合検証へ引き渡し |
| **WP-4** | **Pure-Wire Workbench 動的自動承認・REST/WS API・3 ペイン Web UI・埋め込みアセット生成**<br>担当役: `fm-dev-develop`<br>REQ: `REQ-01`〜`REQ-08`<br>設計ID: `D-1505`, `D-1514`, `D-1515`, `D-1516`, `D-1517`, `D-1518`, `D-1519`(§5.1) | [40_specification.md](./40_specification.md) §3.2、[42_ui_acp](./42_spec_acp_workbench_and_ui.md) §2〜§5.1<br>`packages/agent_workbench/{lib/src/**,web/**}` | 自動承認 ON/OFF（`'allow_once'` 一括解消＆OFF 即時復活）、1on1 `setModel`/リセット、新設・拡張 REST ルート（全 `/api/*` CSRF `403` & `SecretRedactor`）、トップバー／無言ツール稼働 4 箇所表示（WS 0 HTTP 呼び出し）／3 箇所「続けて」／`Review` 3 区分＆再レビュー＆XSS 安全 `discussionLog`、`embed_web_assets.dart` 再生成＆`--check` pass、モックハーネス単体・UI テスト全件 pass | **依存なし（即時開始可・`WP-1`〜`WP-3` と並列可）**<br>`embed_web_assets --check` 必須。完了後 `WP-5` へ引き渡し |
| **WP-5** | **実デーモン結合 E2E・全 7 パッケージ回帰・単体 AOT 3 `.exe` 再ビルド・形態 A/B 実機観測**<br>担当役: `fm-dev-tester`<br>REQ: `REQ-01`〜`REQ-08` 全件<br>設計ID: `D-1501`〜`D-1519` 全件（特に `D-1519` §5.3） | [30_requirement.md](./30_requirement.md) §2, §4、[40_specification.md](./40_specification.md) §5、[42_ui_acp](./42_spec_acp_workbench_and_ui.md) §5<br>全 7 パッケージ、`build/*.exe` | ① `embed_web_assets --check` pass、② 全 7 パッケージ `dart analyze` `0 issues`、③ `mise run build` で全 3 AOT `.exe` 再ビルド、④ 実デーモン結合 E2E を追加し全 7 パッケージ `dart test`（`E3-1`〜`E3-5` 含む）`0 fail / 0 skip`、⑤ 形態 A（`dart run`）＆形態 B（クリーン `PATH` 単体 `acp_kanban_app.exe`）の実機 HTTP/WS 観測（`E2`）と `exitCode == 0` 終了証跡を取得 | **`WP-3` かつ `WP-4` 完了後**<br>完了後、独立 `fm-dev-acceptance` へ証跡一式を引き渡し |

---

## 3. 各 WP の詳細実施手順

### WP-1: モデル 7 階層優先順・隔離 WS 親リポジトリ設定探索・分離ループ上限基盤と既存 2 テスト整合

```text
WP-ID / 目的 / 対応REQ:
  WP-1 / ModelResolver 7 階層優先順刷新、隔離 WS 親リポジトリ .env・models.json 探索、アクティブ cwd 連動プロファイル診断、LeadAgent 動的ループ上限＆システムコール上限同期基盤の実装と既存 2 テストの同時整合更新 / REQ-02, REQ-03, REQ-04, REQ-08（担当役: fm-dev-develop）
必要な入力・参照版:
  - 基準版: Git HEAD 0fd86710adcff3882b6bd03631b38d42cdc4d866
  - 仕様正本:
    - 42_spec_model_and_runtime_limits.md §1 [D-1501]（7 階層解決順序、単独 fallback_model、ポリシー拒否時無断格下げ禁止、clearSessionModel()）
    - 42_spec_model_and_runtime_limits.md §2 [D-1502]（HostPathUtils.inferMainRepositoryRoot、LlmEnvLoader / ModelsConfigLoader 候補ルート順序）
    - 42_spec_model_and_runtime_limits.md §3 [D-1503]（項目 1: KernelBootstrap.create における effectiveModelPolicy.validateModel 配線）
    - 42_spec_model_and_runtime_limits.md §4 [D-1504]（PersonaInspectionService.listPersonas の cwd・directChatSessionSelectedModels・非 null manifest・base/direct 同時算出）
    - 42_spec_model_and_runtime_limits.md §5 [D-1505]（LeadAgent.maxStepsPerTurnProvider、QuotaAndStepConfig / KernelBootstrapConfig 拡張、KernelBootstrap.syncTurnExecutionLimits ヘルパ、許容範囲定数 1..1000）
    - 42_spec_acp_workbench_and_ui.md §5.2 [D-1519]（旧 [D-807] 優先順を前提としていた既存テスト 2 ファイルの新仕様期待値更新）
変更する範囲と維持する振る舞い:
  - 変更ファイル（排他所有）:
    - packages/agent_drivers/lib/src/common/host_path_utils.dart
    - packages/agent_drivers/lib/src/llm/llm_env_loader.dart
    - packages/agent_drivers/lib/src/llm/models_config.dart
    - packages/agent_runtime/lib/src/model_resolver.dart
    - packages/agent_runtime/lib/src/context_inspection_service.dart
    - packages/agent_runtime/lib/src/persona_inspection_service.dart
    - packages/agent_runtime/lib/src/process_runner.dart
    - packages/agent_runtime/lib/src/bootstrap/bootstrap_config.dart
    - packages/agent_runtime/lib/src/kernel_bootstrap.dart
    - packages/agent_runtime/test/model_resolver_six_stage_and_inspect_test.dart（[D-1519] §5.2 #1 更新）
    - packages/agent_runtime/test/actor_session_and_resume_test.dart（[D-1519] §5.2 #2 更新）
    - packages/agent_drivers/test/ws_parent_repo_config_resolution_test.dart（新規）
    - packages/agent_runtime/test/persona_inspection_and_split_step_limits_test.dart（新規）
  - 維持する振る舞い:
    - ModelResolutionLayer.wireValue 文字列（'turn_override', 'session_selected', 'persona_preferred_model', 'persona_fallback_model', 'cli_explicit_model', 'startup_fallback_model', 'default_model'）および ContextInspectionService の既存 'modelResolution' JSON スキーマを一字一句不変で維持する。
    - LlmEnvLoader / ModelsConfigLoader の既存 4 階層フォールバック契約（processEnvironment > {sessionCwd}/.agent_os/... > {agentHomeDir}/.agent_os/... > {_currentDirectoryPath}/.agent_os/...、execution_roots_and_config_fallback_test.dart）を維持したまま、{sessionCwd} の直後に親リポジトリ候補を挿入する。
    - ポリシー拒否時（MODEL_NOT_ALLOWED_BY_POLICY）に無断で local-ollama/gemma4:12b 等へ格下げしない安全契約を維持する。
    - PersonaConsultHandler（6 ステップ固定）および RetrospectiveRunner（16 ステップ固定）の専用ミニバジェットに干渉しない。
    - 新規外部 Pub 依存を追加しない。
作る成果:
  1. [D-1502]: HostPathUtils.inferMainRepositoryRoot の実装と LlmEnvLoader / ModelsConfigLoader での親 <targetRepoRoot>/.agent_os/{.env,models.json} 一貫探索。
  2. [D-1501] & [D-1503](1): ModelResolver 7 階層解決・personaFallbackModel 単独解決・clearSessionModel()・ContextInspectionService selectedLayer 新優先順反映・KernelBootstrap.create の effectiveModelPolicy.validateModel 配線。
  3. [D-1504]: PersonaInspectionService.listPersonas の effectiveCwd 対応、ポリシー警告時の非 null manifest 保持、baseEffectiveModel / directChatEffectiveModel と各解決階層の出力。
  4. [D-1505] 基盤: LeadAgent の動的 maxStepsPerTurnProvider 対応と KernelBootstrap.syncTurnExecutionLimits（pcb.quota.maxSyscallCountPerTurn 自動連動）。
  5. [D-1519] §5.2: 既存 2 テストの同時更新と新規単体テスト 2 本の追加。
開始条件・依存:
  - 依存 WP なし（基準版から即時開始可能。WP-4 と並列実行可能）。
完了条件・確認方法:
  1. 静的解析（E1）:
     `mise exec -- dart analyze packages/agent_drivers packages/agent_runtime` -> `No issues found!`
  2. 単体・パッケージ回帰テスト（E1）:
     - `mise exec -- dart test packages/agent_drivers/test` -> 全件 pass（`0 fail / 0 skip`）
     - `mise exec -- dart test packages/agent_runtime/test` -> 既存 2 テスト更新分＋新規テストを含め全件 pass（`0 fail / 0 skip`）
  3. 検証必須ケース:
     - preferred > fallback > --model > --default-model > local-ollama/gemma4:12b の全階層優先順、preferred 未設定時の fallback > --model 単独解決、ポリシー不許可時の fallback 切替および fallback 不在時の MODEL_NOT_ALLOWED_BY_POLICY、Mode A での sessionSelected > --model > --default-model > gemma4:12b、clearSessionModel() による Persona 層復帰。
     - <repo>/.agent_os/ws/card_01 を sessionCwd とした際、<repo>/.agent_os/{.env,models.json} の API キー・モデル定義が解決されること。
     - PersonaInspectionService.listPersonas が cwd 側の .env を反映し、ポリシーブロック時も manifest が null にならず modelPolicyWarning を返すこと。
     - LeadAgent 実行前に syncTurnExecutionLimits で上限を 80 ステップへ引き上げた際、512 syscalls を超えても SYSCALL_QUOTA_EXCEEDED にならず完走し、5 ステップへ下げた際は 5 ステップで MAX_STEPS_EXCEEDED になること。
統合先・後続への引き渡し:
  - WP-2（ActorSessionManager / TaskBoundTurnRunner / BoardEventBusRunner 統合）および WP-3（AcpServer / ContextGrowthRpcHandlers 配線）へ引き渡す。
未実施・未解決:
  - 実行前に決める未決事項なし（0 件）。
```

---

### WP-2: ループ上限非破壊一時停止・ワンアクション継続再開・自動レビュー保護／リマインド／履歴保存・4 文脈統合

```text
WP-ID / 目的 / 対応REQ:
  WP-2 / カンバンループ上限到達時の非破壊 needs_input (STEP_LIMIT_REACHED) 一時停止、テキスト省略可能なワンアクション継続再開と :review 再開ルーティング、自動レビューセッションの誤実装者登録防止・未遷移 1 回リマインド・discussionLog＆チャット通知確実保存、手動自動レビュー起動、および 4 利用文脈モデル＆分離上限のランタイム統合 / REQ-02, REQ-04, REQ-06, REQ-07, REQ-08（担当役: fm-dev-develop）
必要な入力・参照版:
  - WP-1 完了状態の作業ツリー
  - 仕様正本:
    - 42_spec_model_and_runtime_limits.md §3 [D-1503]（項目 2: 4 利用文脈のモデル適用分離、_executeCardReview および :review 再開時の modelOverride: null / reasoningEffortOverride: null）
    - 42_spec_model_and_runtime_limits.md §5.2 [D-1505]（ActorSessionManager.runPrompt/resumeSession および TaskBoundTurnRunner.runTurn でのターン開始前 syncTurnExecutionLimits 同期）
    - 42_spec_board_review_and_resume.md §1 [D-1506]（PendingInputPrompt.reasonStepLimitReached / isStepLimitPause、BoardDiscussionEntry 標準 eventKind 定数、AUTO_REVIEW_* diagnosticReason とクリア規則、card.md/.json 後方互換）
    - 42_spec_board_review_and_resume.md §2 [D-1507]（executeCardRun における QUOTA_EXCEEDED からのステップ上限除外、Mode B/C pauseCardAtStepLimit、Mode A TaskBoundTurnRunner の finally pcb 復元前スナップショット保存と分離 ws-task-* 束縛 SnapshotWorkspaceBinding 明示保護）
    - 42_spec_board_review_and_resume.md §3 [D-1508]（BoardCoordinator.answerCardInput continueRun & defaultContinuationPrompt、409 ECONFLICT 二重実行防止、resolveCardResumeTarget の pendingPersona 最優先修正、prepareAnswerCardInput による :review 再開時の BoardCardState.review / runPhase:'review' 復帰＆_finalizeReviewOutcome ルーティング）
    - 42_spec_board_review_and_resume.md §4 [D-1509], [D-1510]（isReviewSession 分離、CardImplementationTrackerHook 非装着＋ReviewSessionSourceWriteGuardHook、card.hasImplementer による真の SEGREGATION_OF_DUTIES_VIOLATION 維持、_executeCardReview / _finalizeReviewOutcome の未遷移 1 回リマインド＋discussionLog 確実保存フォールバック）
    - 42_spec_board_review_and_resume.md §5 [D-1511], [D-1512]（activeReviewCardIds 公開、BoardCoordinator.triggerCardReview、ChatNotificationBridge の最新レビュー／差し戻しコメント＆escalationReason 付与と判定保留フォールバック通知）
変更する範囲と維持する振る舞い:
  - 変更ファイル（排他所有）:
    - packages/agent_domain/lib/src/board_card.dart
    - packages/agent_drivers/lib/src/board/board_card_markdown_codec.dart（既存永続化互換の確認・必要時のみ調整）
    - packages/agent_drivers/lib/src/board/board_card_store.dart（既存永続化互換の確認・必要時のみ調整）
    - packages/agent_runtime/lib/src/actor_session_manager.dart
    - packages/agent_runtime/lib/src/task_bound_turn_runner.dart
    - packages/agent_runtime/lib/src/board/workspace_task_ledger.dart
    - packages/agent_runtime/lib/src/board/board_learning_hooks.dart
    - packages/agent_runtime/lib/src/board/board_event_bus_runner.dart
    - packages/agent_runtime/lib/src/board/board_coordinator.dart
    - packages/agent_runtime/lib/src/prompts/agent_prompts.dart
    - packages/agent_runtime/lib/src/chat/chat_notification_bridge.dart
    - packages/agent_domain/test/board_card_and_state_machine_test.dart（追加）
    - packages/agent_drivers/test/board_card_store_test.dart（追加）
    - packages/agent_runtime/test/board_step_limit_resume_and_auto_review_test.dart（新規）
  - 維持する振る舞い:
    - packages/agent_domain に dart:io や上位パッケージ依存を持ち込まない（E3-1）。
    - LLM 推論中（runTurn 実行中）に台帳 _cardMutex を保持しない一方向ロック階層（40_specification.md §2.2）を厳守する。
    - CardBudget（トークン／コスト総予算）超過時の QUOTA_EXCEEDED エスカレーション、maxReworks 到達時のエスカレーション、および過去に当該カードを実際に実装した同一プロファイルによる review -> done 自己承認ブロック（EPERM: SEGREGATION_OF_DUTIES_VIOLATION）を 100% 維持する。
作る成果:
  1. [D-1506]: ドメイン定数・discussionLog 標準語彙と card.md / .json 永続化ラウンドトリップ保証。
  2. [D-1505] & [D-1507] & [D-1508]: チャット／カンバン実効ステップ上限＆syscall 枠のターン開始前同期、Mode B/C・Mode A 横断の STEP_LIMIT_REACHED 非破壊一時停止とスナップショット保存、ワンアクション継続再開（continueRun）、409 ECONFLICT 排他、および :review セッション一時停止からの正確なレビュアー再開。
  3. [D-1503](2) & [D-1509]〜[D-1512]: レビュアーへの card.assignedModel 引き継ぎ廃止、ReviewSessionSourceWriteGuardHook による誤実装者汚染防止、未遷移 endTurn 時の最大 1 回構造化判定リマインドと所見全文 discussionLog＋チャット通知保存フォールバック、BoardCoordinator.triggerCardReview と activeReviewCardIds 公開。
  4. 4 利用文脈（1on1 / Group / カンバン実行者 / カンバンレビュー者）モデル解決・一時停止再開・自動レビュー全シナリオの自動テスト。
開始条件・依存:
  - WP-1 が完了していること（WP-1 -> WP-2。WP-4 とは並列実行可能）。
完了条件・確認方法:
  1. 静的解析（E1）:
     `mise exec -- dart analyze packages/agent_domain packages/agent_drivers packages/agent_runtime` -> `No issues found!`
  2. 自動テスト（E1）:
     - `mise exec -- dart test packages/agent_domain/test packages/agent_drivers/test packages/agent_runtime/test` -> 全件 pass（`0 fail / 0 skip`）
  3. 検証必須ケース（board_step_limit_resume_and_auto_review_test.dart 等）:
     - 30_requirement.md REQ-02 確認②: `--model` と `--default-model` 共存下で、① 1on1（GUI 選択 > 解除でプロファイル復帰）、② Group Chat（各 Bot プロファイルモデル使用・1on1 設定非混入）、③ モデル未指定カンバンカード（親 <repo>/.agent_os/.env の認証で Assignee プロファイルモデル使用）、④ assignedModel 指定済みカードの自動レビュー（Reviewer 自身のプロファイルモデル使用）をフェイク LLM ドライバの実呼び出しモデル記録で検証。
     - 30_requirement.md REQ-06:
       (a) 低い kanbanMaxStepsPerTurn（例: 3）で Mode B/C `executeCardRun` のステップ上限到達（`MAX_STEPS_EXCEEDED` / `SYSCALL_QUOTA_EXCEEDED`）がトークン予算超過 `QUOTA_EXCEEDED` に誤分類されず、`failed` にもならず `needs_input` (`escalationReason: 'STEP_LIMIT_REACHED'`) に遷移し、隔離 WS の作成済みファイルが 100% 保持されること（真の `CardBudget` 超過時のみ `QUOTA_EXCEEDED` になることも併せて確認）。
       (b) Mode A `TaskBoundTurnRunner` でステップ上限停止→スナップショット保存・デーモン再起動後復元（「続けて」再開）した際に、復元セッションの `pcb.jjWorkspaceRoot == boundTask.workspaceRoot`（分離 `ws-task-*` 束縛）が 100% 維持されメインリポジトリを汚染しないこと。
       (c) `:review` セッションがステップ上限に到達して一時停止した後、空テキスト `continueRun`（「続けて」）で再開した際に `prepareAnswerCardInput` が `BoardCardState.review`（`runPhase: 'review'`, レビュアープロファイル所有）へ正確に復帰させ、再開ターンでの `sys_board_transition(toState: 'done')`（および差し戻し `'in_progress'`）が `INVALID_BOARD_TRANSITION` にならず成功すること。
       (d) 稼働中（`in_progress` / `review` 実行中）または `done` カードへの重複再開要求が `ECONFLICT` で拒否されること。
     - 30_requirement.md REQ-07: ① 正常承認（検証 sys_exec 実行でも自己承認罠にかからず done 遷移＋承認コメント記録）、② 差し戻し in_progress 自動再実装→再レビュー done、③ sys_board_transition 未呼出時の 1 回リマインド→なお未遷移時に所見全文が discussionLog とチャット通知へ保存され AUTO_REVIEW_DECISION_PENDING になること、④ 真の同一実装者（`card.hasImplementer`）による自己承認が SEGREGATION_OF_DUTIES_VIOLATION で拒否され review_error が記録されること、⑤ triggerCardReview 手動再実行と排他エラー。
統合先・後続への引き渡し:
  - WP-3（ACP JSON-RPC ハンドラ層への公開）へ引き渡す。
未実施・未解決:
  - 実行前に決める未決事項なし（0 件）。
```

---

### WP-3: ACP RPC・デーモン分離上限管理・`session/update._meta` ツール稼働メタデータ配線

```text
WP-ID / 目的 / 対応REQ:
  WP-3 / packages/agent_acp における 1on1 モデル自動リセット、チャット／カンバン分離ループ上限 RPC＆CLI オプション、アクティブ cwd 対応 persona_list、継続再開 board_answer_input、手動 board_run_review、および ACP ルートキー純度を保った session/update._meta['fm_agent_os/tool'] 配信の実装 / REQ-02, REQ-03, REQ-04, REQ-05, REQ-06, REQ-07, REQ-08（担当役: fm-dev-develop）
必要な入力・参照版:
  - WP-1 および WP-2 完了状態の作業ツリー
  - 仕様正本:
    - 42_spec_model_and_runtime_limits.md §2.2 [D-1502]（AcpServer._inferMainRepoRoot の HostPathUtils.inferMainRepositoryRoot 委譲統一）
    - 42_spec_model_and_runtime_limits.md §4.2 [D-1504]（AcpServerHost.resolveActiveWorkspaceCwd 定義・実装、ContextGrowthRpcHandlers.onPersonaList の cwd 解決と directChatSessionSelectedModels 連携）
    - 42_spec_model_and_runtime_limits.md §5.1〜§5.2 [D-1505]（AcpServerConfig.kanbanMaxStepsPerTurn、AcpServer 可変 _chatMaxStepsPerTurn / _kanbanMaxStepsPerTurn、effectiveMaxStepsForSession / computeSyscallLimitForSteps、agent_os_daemon.dart の任意 --kanban-max-steps オプション）
    - 42_spec_acp_workbench_and_ui.md §1.1〜§1.4 [D-1513]（AcpServerHost 抽象メソッド定義、session/set_config_option value=='default' クリア、_fm_agent_os/runtime_settings_get / _set、_fm_agent_os/status 拡張、_fm_agent_os/persona_list、_fm_agent_os/board_answer_input continueRun & ECONFLICT 構造化エラー、_fm_agent_os/board_run_review、AcpEventMapper session/update._meta['fm_agent_os/tool']）
変更する範囲と維持する振る舞い:
  - 変更ファイル（排他所有）:
    - packages/agent_acp/bin/agent_os_daemon.dart
    - packages/agent_acp/lib/src/acp_server.dart
    - packages/agent_acp/lib/src/acp_event_mapper.dart
    - packages/agent_acp/lib/src/server/acp_rpc_params.dart
    - packages/agent_acp/lib/src/server/session_rpc_handlers.dart
    - packages/agent_acp/lib/src/server/context_growth_rpc_handlers.dart
    - packages/agent_acp/lib/src/server/board_rpc_handlers.dart
    - packages/agent_acp/test/acp_kanban_improvement_rpc_test.dart（新規）
  - 維持する振る舞い:
    - デーモン stdout の 100% NDJSON 純度（agent_wire JsonRpcPeer 以外の直接 stdout 出力ゼロ：E3-3）および CLI バックドアフラグ 0 件（E3-5）を維持する。
    - session/update の params.update ルート直下には ACP 標準 allowedUpdateKeys 以外のキーを一切追加せず、ツール情報は必ず _meta['fm_agent_os/tool'] に格納する。
    - session/set_config_option の戻り値ルートキー集合 {'configOptions'}、および Mode A 非サスペンド時に .agent_os/sessions/ を生成しない既存契約を維持する。
    - 明示 --max-syscalls 指定時（例: 777）の max(floorLimit, effectiveSteps * 8) 互換を維持する。
作る成果:
  1. [D-1502] & [D-1505] & [D-1513]: AcpServer 分離ループ上限保持・常駐セッション即時クォータ再同期・agent_os_daemon.dart `--kanban-max-steps` 対応、および全 6 種の追加・拡張 JSON-RPC ハンドラ実装。
  2. [D-1513] §1.4: AcpEventMapper による tool_call / tool_call_update への `_meta['fm_agent_os/tool']`（`{syscallName, isSubprocess}`）付与。
  3. 新規統合 RPC テスト `acp_kanban_improvement_rpc_test.dart`。
開始条件・依存:
  - WP-2 が完了していること（WP-1 -> WP-2 -> WP-3。WP-4 とは並列実行可能）。
完了条件・確認方法:
  1. 静的解析（E1）:
     `mise exec -- dart analyze packages/agent_acp` -> `No issues found!`
  2. 自動テスト（E1）:
     - `mise exec -- dart test packages/agent_acp/test/acp_kanban_improvement_rpc_test.dart packages/agent_acp/test/acp_server_test.dart packages/agent_acp/test/acp_workbench_rpc_test.dart packages/agent_acp/test/acp_renewal_rpc_test.dart` -> 全件 pass（`0 fail / 0 skip`）
     - ※ `stage3_architecture_and_purity_test.dart` の E3-1〜E3-5 静的純度グループも pass することを確認する（`build/*.exe` の最新 AOT 再ビルドを伴う全スイート一括検証は WP-4 合流後の WP-5 で実施）。
  3. 検証必須ケース:
     - `runtime_settings_get` 初期値（chat=64, kanban=200）と `runtime_settings_set` による動的更新・常駐セッションへの無再起動反映、および `0` / `-1` / `1001` / 非整数 / 両方未指定に対する `-32602` (`EINVAL: INVALID_MAX_STEPS`) 拒否と旧値維持。
     - `session/set_config_option` (`configId: 'model'`, `value: 'default'`) による 1on1 セッションモデル解除と Persona 層への復帰。
     - `_fm_agent_os/persona_list` の `cwd` パラメータ連動診断と `directChatEffectiveModel` / `baseEffectiveModel` 返却。
     - `_fm_agent_os/board_answer_input` (`continueRun: true`) と非 `needs_input` 時の構造化 `ECONFLICT`、`_fm_agent_os/board_run_review` の正常起動・排他エラー。
     - 無言ツールコール＆`sys_spawn` / `sys_wait` 実行時の `session/update` において、ルートキーが `allowedUpdateKeys` 内に収まりつつ `_meta['fm_agent_os/tool']` が正しく送出されること。
統合先・後続への引き渡し:
  - WP-4 の成果と合流し、WP-5（実デーモン結合 E2E・全 7 パッケージ回帰・AOT 3 `.exe` 再ビルド・実機観測）へ引き渡す。
未実施・未解決:
  - 実行前に決める未決事項なし（0 件）。
```

---

### WP-4: Pure-Wire Workbench 動的自動承認・REST/WS API・3 ペイン Web UI・埋め込みアセット生成

```text
WP-ID / 目的 / 対応REQ:
  WP-4 / packages/agent_workbench における動的自動承認ポリシー切替（allow_once 応答による保留中承認の即時一括解消と OFF 解除効力保証）、1on1 プロファイル対象 setModel／自動リセット、新設・拡張 REST/WS API（全 /api/* CSRF & SecretRedactor 強制）、3 ペイン Vanilla JS UI 改善一式、および embed_web_assets.dart による kanban_ui_assets.dart 再生成 / REQ-01, REQ-02, REQ-03, REQ-04, REQ-05, REQ-06, REQ-07, REQ-08（担当役: fm-dev-develop）
必要な入力・参照版:
  - 基準版 Git HEAD 0fd86710adcff3882b6bd03631b38d42cdc4d866（または直列実行時は WP-3 完了ツリー）
  - 仕様正本:
    - 40_specification.md §3.2（ACP / REST ワイヤ契約サマリ）
    - 42_spec_model_and_runtime_limits.md §5.1 [D-1505]（KanbanCliRunner の任意 --kanban-max-steps オプションと明示指定時のみのデーモン引数転送）
    - 42_spec_acp_workbench_and_ui.md §2 [D-1514]（KanbanAcpBridge 動的自動承認 setPermissionPolicy・'allow_once' 固定による ApprovalGate 非汚染・保留中 _pendingPermissions 一括 complete・permission_auto_approved ログイベント・chat:direct:<personaId> 対象 setModel／リセット・getState() 拡張＆speaking_state idle 時の _isGroupChatActive リセット）
    - 42_spec_acp_workbench_and_ui.md §3 [D-1515]（KanbanServer 新設・拡張 6 ルート、全 /api/* KanbanCsrfGuard［X-CSRF-Token & Origin］・SecretRedactor 強制、既存 _sendRpcError マッピング契約維持［SEGREGATION_OF_DUTIES_VIOLATION / EPERM->403, ECONFLICT->409, ENOENT->404, EINVAL/-32602->400］）
    - 42_spec_acp_workbench_and_ui.md §4.1〜§4.3 [D-1516], [D-1517]（トップバー #auto-approve-toggle、1on1 #session-model 「自動」リセット＆実在 wireValue 対応 formatLayerLabel＆グループモード無効化表示、#btn-runtime-limits & 設定ダイアログ、GroupChatEvent キー整合＆!payload.personaId idle 全体クリア、無言ツール／サブプロセス 4 箇所ライブ表示と確実クリア、WS ハンドラ内 0 HTTP 呼び出し契約）
    - 42_spec_acp_workbench_and_ui.md §4.4〜§4.6 [D-1518]（カンバン実行者／レビュアー実効予定モデル＋理由プレビュー、3 箇所ワンクリック「続けて」ボタン［カード本体・#ce-needs-input-answer・buildTaskNotificationCardEl］、Review 3 区分バッジ、手動「自動レビューを実行 / 再実行」ボタン、XSS 完全無害化 discussionLog タイムライン＆チャット通知コメント引用）
    - 42_spec_acp_workbench_and_ui.md §5.1 [D-1519]（Pure-Wire 境界・https?:// / xmlns= / innerHTML / inline on*= ゼロ・embed_web_assets.dart 再生成と --check）
変更する範囲と維持する振る舞い:
  - 変更ファイル（排他所有）:
    - packages/agent_workbench/lib/src/kanban_cli_runner.dart
    - packages/agent_workbench/lib/src/kanban_acp_bridge.dart
    - packages/agent_workbench/lib/src/kanban_acp_bridge_renewal.dart
    - packages/agent_workbench/lib/src/kanban_server.dart
    - packages/agent_workbench/web/index.html
    - packages/agent_workbench/web/styles.css（※embed_web_assets.dart および kanban_workbench_ui_test.dart の「index.html + styles.css + js/01..08.js の厳密 10 ファイル」契約どおり、単一 `packages/agent_workbench/web/styles.css` を編集し新規 CSS/JS ファイルは追加しない）
    - packages/agent_workbench/web/js/01_state_and_api.js
    - packages/agent_workbench/web/js/03_pane_left_and_header.js
    - packages/agent_workbench/web/js/04_pane_center_chat.js
    - packages/agent_workbench/web/js/05_pane_right_kanban.js
    - packages/agent_workbench/web/js/08_ws_and_init.js
    - packages/agent_workbench/lib/src/kanban_ui_assets.dart（embed_web_assets.dart による自動生成のみ・手編集禁止）
    - packages/agent_workbench/test/kanban_improvement_bridge_and_server_test.dart（新規）
    - packages/agent_workbench/test/kanban_improvement_ui_test.dart（新規）
  - 維持する振る舞い:
    - packages/agent_workbench/pubspec.yaml は変更せず、エンジン 5 パッケージ（agent_kernel, agent_domain, agent_drivers, agent_runtime, agent_acp）への import を 0 件に保つ（E3-4）。
    - web/** および生成後の kanban_ui_assets.dart 内に `http://`・`https://`（コメント・SVG xmlns 含む）、`.innerHTML`、`insertAdjacentHTML`、インライン `on*=` 属性を 1 件も含めない。
    - `session_update` および `chat_event` の WS ハンドラ内での HTTP API 呼び出し 0 回契約（kanban_workbench_ui_test.dart 既存検査）、および既存 `kanban_renewal_server_api_test.dart`（既存 19 ルート固定アサーション）と `KanbanServer._sendRpcError` の `EPERM -> 403` マッピング契約を壊さず維持する。
    - `KANBAN_READY url=http://127.0.0.1:<port>/` 出力フォーマット、InternetAddress.loopbackIPv4 限定バインド、既存 CLI 引数互換を 100% 維持する。
作る成果:
  1. [D-1505] & [D-1514] & [D-1515]: KanbanCliRunner・KanbanAcpBridge・KanbanServer の全機能実装。
  2. [D-1516]〜[D-1518]: 3 ペイン Vanilla JS / HTML / CSS の全 UI 実装と `embed_web_assets.dart` による `kanban_ui_assets.dart` 再生成。
  3. インメモリ JSON-RPC モックデーモンを用いた Bridge/REST API・CSRF・自動承認テスト（`kanban_improvement_bridge_and_server_test.dart`）および Web UI アセット構造・イベント・XSS 無害化テスト（`kanban_improvement_ui_test.dart`）。
開始条件・依存:
  - 依存 WP なし（ワイヤ契約確定済みのため基準版から即時開始可能。WP-1〜WP-3 と完全並列実行可能）。
完了条件・確認方法:
  1. Web アセット再生成と同期チェック（必須ゲート / E1）:
     - `mise exec -- dart run packages/agent_workbench/tool/embed_web_assets.dart`
     - `mise exec -- dart run packages/agent_workbench/tool/embed_web_assets.dart --check` -> `[embed_web_assets] OK: kanban_ui_assets.dart matches web/ sources`（exitCode == 0）
  2. 静的解析（E1）:
     `mise exec -- dart analyze packages/agent_workbench` -> `No issues found!`
  3. 自動テスト（E1）:
     - `mise exec -- dart test packages/agent_workbench/test/kanban_unit_and_security_test.dart packages/agent_workbench/test/kanban_workbench_server_test.dart packages/agent_workbench/test/kanban_renewal_server_api_test.dart packages/agent_workbench/test/kanban_workbench_ui_test.dart packages/agent_workbench/test/kanban_improvement_bridge_and_server_test.dart packages/agent_workbench/test/kanban_improvement_ui_test.dart` -> 全件 pass（`0 fail / 0 skip`）
  4. 検証必須ケース:
     - 既定 interactive 起動で保留中 `pendingPermissions` が溜まった状態から `POST /api/permissions/policy` (`{autoApprove: true}`) を呼ぶと、全保留リクエストが `'allow_once'` で即時 complete されて 0 件になり、新規承認リクエストも `'allow_once'` 自動通過＋`permission_auto_approved` 発火となり、直後に `{autoApprove: false}` へ戻すと次回リクエストで再び `pendingPermissions` 手動待ちになること（`'allow_always'` 非使用の確認）。
     - Bot Mode で `POST /api/model` (`{personaId: 'architect', model: '...'}` → `{personaId: 'architect', resetToAuto: true}`) が `chat:direct:architect` セッションに対して `session/set_config_option`（`'default'` 含む）を送ること。
     - 全新設・拡張 `/api/*` ルート 6 本（`POST /api/permissions/policy`, `POST /api/model`, `GET /api/settings/runtime`, `POST /api/settings/runtime`, `POST /api/board/answer`, `POST /api/board/review`）について、既存 `kanban_renewal_server_api_test.dart`（19 ルート固定アサーション）は変更せず、WP-4 所有の新規テスト `kanban_improvement_bridge_and_server_test.dart` 内で `X-CSRF-Token` 欠落／改ざんおよび不正外部 `Origin` に対する HTTP `403` 拒否を全ルート網羅検証すること。併せて `EINVAL` 時の `400`、`ENOENT` 時の `404`、`ECONFLICT` 時の `409`、および `SEGREGATION_OF_DUTIES_VIOLATION`（`EPERM`）時の既存契約どおりの HTTP `403` マッピングを検証すること。
     - Web UI バンドルが 10 ファイル構成・`https?://` 0 件・`.innerHTML` 0 件を満たし、自動承認スイッチ・1on1 モデルリセット＆実在 `wireValue`（`*_model` 付き）対応 `formatLayerLabel`＆グループ無効化・分離上限ダイアログ・`!payload.personaId && activity === 'idle'` 全体クリアを含む無言ツール 4 箇所表示・3 箇所「続けて」ボタン（カード本体・`#ce-needs-input-answer`・`buildTaskNotificationCardEl` の `meta.toState === 'needs_input'`）・Review 3 区分＆再レビュー・`discussionLog` DOM 安全描画を備えること。
統合先・後続への引き渡し:
  - WP-3 の成果と合流し、WP-5（実デーモン結合 E2E・全 7 パッケージ回帰・AOT 3 `.exe` 再ビルド・実機観測）へ引き渡す。
未実施・未解決:
  - 実行前に決める未決事項なし（0 件）。
```

---

### WP-5: 実デーモン結合 E2E・全 7 パッケージ回帰・単体 AOT 3 `.exe` 再ビルド・形態 A/B 実機観測

```text
WP-ID / 目的 / 対応REQ:
  WP-5 / WP-1〜WP-4 統合後の KanbanServer × 実 agent_os_daemon 結合 E2E テスト追加、全 7 パッケージ静的解析・埋め込みアセット同期・アーキテクチャ純度（E3-1〜E3-5）検証、全 3 単体 AOT .exe 最新再ビルド、および形態 A（dart run JIT）／形態 B（クリーン PATH 単体 build/acp_kanban_app.exe AOT）の双方における実機 HTTP/WS ラウンドトリップ観測（E2） / REQ-01, REQ-02, REQ-03, REQ-04, REQ-05, REQ-06, REQ-07, REQ-08 全件（担当役: fm-dev-tester ※結合不具合が発見された場合のみ leader 判断で fm-dev-develop が修正し、fm-dev-tester が独立再検証する）
必要な入力・参照版:
  - WP-1, WP-2, WP-3, WP-4 すべてが完了・統合された作業ツリー
  - 仕様・受入確認正本:
    - 30_requirement.md §2（REQ-01〜REQ-08 受入条件・確認方法 / 証跡区分）、§4（必須確認範囲 E1 / E2 / E3 と対象外境界）
    - 40_specification.md §2〜§5
    - 42_spec_acp_workbench_and_ui.md §5 [D-1519]（Pure-Wire 純度、embed_web_assets --check、AOT 3 バイナリ再ビルド、形態 A/B 両対応）
変更する範囲と維持する振る舞い:
  - 追加・生成対象（排他所有）:
    - packages/agent_workbench/test/kanban_improvement_daemon_e2e_test.dart（新規：実 agent_os_daemon サブプロセス＋ローカル決定論的 HTTP モック LLM サーバーを用いた REQ-01〜REQ-07 フルスタック HTTP/WS E2E テスト）
    - build/agent_os_daemon.exe, build/acp_cli_client.exe, build/acp_kanban_app.exe（`mise run build` による再生成）
    - 実機観測用の一時スクリプト・一時 jj リポジトリを作る場合は `.planworks/` 配下（または OS 一時ディレクトリ）のみを使用し、確認完了後に不要な一時ファイルを削除すること（`docs/` 配下への一時ファイル作成禁止）。
  - 維持する振る舞い:
    - 外部有償クラウド LLM API へのライブ課金通信は行わず、`.env` / `models.json` によるポリシー開放と実呼び出しモデル検証はローカル決定論的 HTTP モックエンドポイントで厳密に観測する（30_requirement.md §4.2）。
    - 既存テストの skip・緩和・削除を一切行わない。
作る成果:
  1. 実デーモン結合 E2E テスト `packages/agent_workbench/test/kanban_improvement_daemon_e2e_test.dart`。
  2. 最新ソースから再コンパイルされた全 3 AOT 実行ファイル（`build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe`）。
  3. 全 7 パッケージの `E1`（analyze / web:check / build / test `0 fail / 0 skip`）、`E2`（形態 A JIT & 形態 B クリーン `PATH` AOT 実機 HTTP/WS 観測ログ・結果）、`E3`（7 パッケージ `pubspec.yaml` DAG、`web/**`・`kanban_ui_assets.dart` の `https?://` `0` 件、`loopbackIPv4`、`stdout` 単一境界、`ApprovalGate` `'allow_once'` 非汚染構造照合）の完全な検証結果と `90_status.md` 転記用 Evidence 参照。
開始条件・依存:
  - WP-3 および WP-4 の双方が完了していること（{WP-3, WP-4} -> WP-5）。
完了条件・確認方法（以下の ①〜⑤ をこの順序ですべて成功させること）:
  1. ① Web 埋め込みアセット一致確認（E1）:
     `mise exec -- dart run packages/agent_workbench/tool/embed_web_assets.dart --check`（または `mise run web:check`） -> `exitCode == 0`
  2. ② 全 7 パッケージ静的解析（E1）:
     `mise run analyze`（`= mise exec -- dart analyze`） -> 全 7 パッケージで `No issues found!`（`0 issues`）
  3. ③ 全 3 単体 AOT `.exe` の最新ソースからの再ビルド（E1 / D-1519 §5.3）:
     `mise run build` -> `build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe` の全 3 バイナリがエラーなく最新生成されること
  4. ④ 全 7 パッケージ自動テスト一括実行（E1 / E3-1〜E3-5）:
     `mise run test`（`= dart test packages/agent_wire/test packages/agent_kernel/test packages/agent_domain/test packages/agent_drivers/test packages/agent_runtime/test packages/agent_acp/test packages/agent_workbench/test`）
     -> `stage3_architecture_and_purity_test.dart`（`E3-1`〜`E3-5` およびクリーン `PATH` 3 バイナリ起動＆NDJSON 純度テスト）と新規 `kanban_improvement_daemon_e2e_test.dart` を含む全テストが **`0 fail / 0 skip`** で 100% pass すること
  5. ⑤ 形態 A（JIT）および形態 B（クリーン `PATH` 単体 AOT）での実機プロセス HTTP/WS ラウンドトリップ観測（E2）:
     - **形態 A**: `mise exec -- dart run packages/agent_workbench/bin/acp_kanban_app.dart --cwd <tempJjRepo> --bot-home <tempBotHome> --port 0 --no-open-browser`
     - **形態 B**: `PATH` から Dart SDK および `mise` を完全に除外したクリーン環境（`where.exe dart != 0` かつ `where.exe mise != 0` を事前確認、必要な `System32` と `jj` のみ保持）で `build/acp_kanban_app.exe --cwd <tempJjRepo> --bot-home <tempBotHome> --port 0 --no-open-browser` を直接起動
     - 両形態それぞれで実 HTTP + WebSocket クライアントを接続し、以下を実観測して記録する:
       (a) `KANBAN_READY url=http://127.0.0.1:<port>/` 出力（CSRF トークン非露出）と `GET /` からの CSRF トークン取得・`/ws` 接続 `snapshot` 受信
       (b) `REQ-01`: 承認対象ツール待機中に `POST /api/permissions/policy` (`{autoApprove: true}`) で保留承認が即座に `'allow_once'` 解消されてターン完走し、`{autoApprove: false}` 解除直後の承認対象ツールで再び手動承認待ちになること
       (c) `REQ-02` & `REQ-03`: `<tempJjRepo>/.agent_os/` 設定とプロファイル設定が `GET /api/state` の `personas[*]`（実効モデル・解決階層）に反映され、`POST /api/model` の 1on1 設定→`resetToAuto: true` 解除およびモデル未指定カンバンカードでのプロファイルモデル実行が機能すること
       (d) `REQ-04`: `POST /api/settings/runtime` で `chatMaxStepsPerTurn` / `kanbanMaxStepsPerTurn` を動的更新し、再起動なしで `/api/state` および次回ターンに反映されること
       (e) `REQ-05`: グループチャット実行時に WebSocket ストリーム上で `speaking_state`（`activity`, `botTurnCount`）および無言ツールコール時の `session_update`（`_meta['fm_agent_os/tool']` 付き `tool_call` -> `tool_call_update`）が配信・クリアされること
       (f) `REQ-06`: ステップ上限到達カードが `failed` ではなく `needs_input` (`STEP_LIMIT_REACHED`) で一時停止し、`POST /api/board/answer` (`{cardId, continueRun: true}`) の 1 アクションで継続完走すること
       (g) `REQ-07`: 自動レビューによる `done` 遷移（および未遷移時の 1 回リマインド＋`cards[*].discussionLog` とチャット履歴通知へのレビュー本文保存、`POST /api/board/review` 手動再実行）が機能すること
       (h) `REQ-08`: CSRF 不正リクエストが `403` で拒否され、`POST /api/shutdown`（または `stdin.close()`）で孤児プロセスを残さず `exitCode == 0` でクリーンシャットダウンすること
統合先・後続への引き渡し:
  - WP-5 完了報告と採取した `E1` / `E2` / `E3` 証跡一式を Lv.2 `implement` leader へ返却する。
  - **注意**: WP-5 完了時点では `90_status.md` の `Implementer state` が `implemented`・`Evidence` が記録された状態であり、`Acceptance` はまだ `unverified` である。続いて leader が独立した `fm-dev-acceptance` を起動し、`REQ-01`〜`REQ-08` の受け入れ合否判定を行う。
未実施・未解決:
  - 実行前に決める未決事項なし（0 件）。
```

---

## 4. 全 `REQ-01`〜`REQ-08` × 全設計 ID `D-1501`〜`D-1519` × `WP-*` 完全トレーサビリティ表

### 4.1 設計 ID 正本（`D-1501` 〜 `D-1519`：全 19 件）→ 実装 WP・統合検証 WP マッピング

| 設計 ID | 設計項目要約（正本参照） | 対応 REQ ID | 実装担当 WP | 結合・実機検証 WP |
| :---: | :--- | :---: | :---: | :---: |
| **`D-1501`** | `ModelResolver` 7 階層優先順・`personaFallback` 単独解決・`clearSessionModel()`（[42_model](./42_spec_model_and_runtime_limits.md) §1） | `REQ-02`, `REQ-03` | `WP-1` | `WP-5` |
| **`D-1502`** | `HostPathUtils.inferMainRepositoryRoot`・隔離 WS 親 `.env`/`models.json` 一貫探索（[42_model](./42_spec_model_and_runtime_limits.md) §2） | `REQ-02`, `REQ-03` | `WP-1`, `WP-3` | `WP-5` |
| **`D-1503`** | `KernelBootstrap` ポリシー配線修正・4 文脈モデル分離（レビュアー `assignedModel` 非継承）（[42_model](./42_spec_model_and_runtime_limits.md) §3） | `REQ-02` | `WP-1`, `WP-2` | `WP-5` |
| **`D-1504`** | アクティブ `cwd` 連動 `PersonaInspectionService.listPersonas` 解決階層・非 `null` マニフェスト（[42_model](./42_spec_model_and_runtime_limits.md) §4） | `REQ-02`, `REQ-03` | `WP-1`, `WP-3` | `WP-5` |
| **`D-1505`** | `chatMaxStepsPerTurn`(`64`) / `kanbanMaxStepsPerTurn`(`200`) 分離・`maxSyscall` 自動連動（[42_model](./42_spec_model_and_runtime_limits.md) §5） | `REQ-04` | `WP-1`, `WP-2`, `WP-3`, `WP-4` | `WP-5` |
| **`D-1506`** | `reasonStepLimitReached`・自動レビュー／一時停止 `BoardDiscussionEntry` 語彙・永続化互換（[42_board](./42_spec_board_review_and_resume.md) §1） | `REQ-06`, `REQ-07`, `REQ-08` | `WP-2` | `WP-5` |
| **`D-1507`** | ループ上限到達時の非破壊 `needs_input` 一時停止・Mode B/C & Mode A スナップショット保存（[42_board](./42_spec_board_review_and_resume.md) §2） | `REQ-06` | `WP-2` | `WP-5` |
| **`D-1508`** | テキスト省略可能な継続再開・`409 ECONFLICT`・`resolveCardResumeTarget` & `:review` 再開修正（[42_board](./42_spec_board_review_and_resume.md) §3） | `REQ-06`, `REQ-07` | `WP-2` | `WP-5` |
| **`D-1509`** | `card:<id>:review` 誤実装者登録防止・非 `artifacts/` 編集ガード・真の職務分掌維持（[42_board](./42_spec_board_review_and_resume.md) §4） | `REQ-07`, `REQ-08` | `WP-2` | `WP-5` |
| **`D-1510`** | `_executeCardReview` 結果検査・未遷移 1 回リマインド・`discussionLog` 確実保存フォールバック（[42_board](./42_spec_board_review_and_resume.md) §4） | `REQ-07` | `WP-2` | `WP-5` |
| **`D-1511`** | `BoardCoordinator.triggerCardReview` 手動再レビュー実行・`activeReviewCardIds` 公開（[42_board](./42_spec_board_review_and_resume.md) §5） | `REQ-07` | `WP-2` | `WP-5` |
| **`D-1512`** | `ChatNotificationBridge` 最新レビュー／差し戻しコメント含有・判定保留フォールバック通知（[42_board](./42_spec_board_review_and_resume.md) §5） | `REQ-07` | `WP-2` | `WP-5` |
| **`D-1513`** | ACP RPC 拡張（モデル解除・`runtime_settings_*`・`persona_list`・`board_run_review`・`_meta`）（[42_ui_acp](./42_spec_acp_workbench_and_ui.md) §1） | `REQ-02`〜`REQ-08` | `WP-3` | `WP-5` |
| **`D-1514`** | `KanbanAcpBridge` 自動承認 `'allow_once'` 一括解消・自動承認ログ・1on1 `setModel`／解除（[42_ui_acp](./42_spec_acp_workbench_and_ui.md) §2） | `REQ-01`〜`REQ-03`, `REQ-08` | `WP-4` | `WP-5` |
| **`D-1515`** | `KanbanServer` 新設・拡張 REST ルート群・全 `/api/*` `KanbanCsrfGuard` & `SecretRedactor`（[42_ui_acp](./42_spec_acp_workbench_and_ui.md) §3） | `REQ-01`〜`REQ-04`, `REQ-06`〜`REQ-08` | `WP-4` | `WP-5` |
| **`D-1516`** | トップバー UI（自動承認スイッチ・1on1 モデルリセット＆グループ切替・分離ループ上限 UI）（[42_ui_acp](./42_spec_acp_workbench_and_ui.md) §4） | `REQ-01`, `REQ-03`, `REQ-04` | `WP-4` | `WP-5` |
| **`D-1517`** | `GroupChatEvent` キー整合・無言ツール／サブプロセス稼働アイコン・現在ターン表示＆クリア（[42_ui_acp](./42_spec_acp_workbench_and_ui.md) §4） | `REQ-05`, `REQ-08` | `WP-4` | `WP-5` |
| **`D-1518`** | カンバン UI（実効モデル表示・3 箇所「続けて」・`Review` 3 区分・再レビュー・`discussionLog`）（[42_ui_acp](./42_spec_acp_workbench_and_ui.md) §4） | `REQ-03`, `REQ-06`〜`REQ-08` | `WP-4` | `WP-5` |
| **`D-1519`** | 7 パッケージ Pure-Wire（`E3-1`〜`E3-5`）・`https?://` ゼロ・アセット同期・既存テスト整合・AOT（[42_ui_acp](./42_spec_acp_workbench_and_ui.md) §5） | `REQ-08` | `WP-1`(§5.2), `WP-4`(§5.1) | `WP-5`(§5.3 & 全体) |

### 4.2 `REQ-01` 〜 `REQ-08` 逆引きトレーサビリティ表（`90_status.md` `WP` 列転記用）

| REQ ID | 要求要約 | 対応設計 ID | 実装 WP | 統合・実機検証 WP | `90_status.md` `WP` 列転記値 | 証跡区分 |
| :---: | :--- | :--- | :--- | :---: | :--- | :---: |
| **`REQ-01`** | GUI 自動承認スイッチ（設定・解除の動的切替、`allow_once` による保留中承認の即時解消と OFF 解除効力保証） | `D-1514`, `D-1515`, `D-1516` | `WP-4` | `WP-5` | `WP-4, WP-5` | `E1`, `E2`, `E3` |
| **`REQ-02`** | 4 利用文脈（1on1 / Group / カンバン実行者 / レビュアー）のモデル解決優先順刷新と `ws-card-*` 親 `.env` / `models.json` 解決 | `D-1501`, `D-1502`, `D-1503`, `D-1504`, `D-1513`, `D-1514`, `D-1515` | `WP-1`, `WP-2`, `WP-3`, `WP-4` | `WP-5` | `WP-1, WP-2, WP-3, WP-4, WP-5` | `E1`, `E2` |
| **`REQ-03`** | 選択モデル・実効モデル・解決理由の GUI 明示（`cwd` 連動診断、1on1 自動リセット、カンバン予定モデル明示） | `D-1501`, `D-1502`, `D-1504`, `D-1513`, `D-1514`, `D-1515`, `D-1516`, `D-1518` | `WP-1`, `WP-3`, `WP-4` | `WP-5` | `WP-1, WP-3, WP-4, WP-5` | `E1`, `E2` |
| **`REQ-04`** | エージェントループ上限のチャット（`64`）／カンバン（`200`）分離 UI 設定・無再起動反映と `maxSyscallCountPerTurn` 連動 | `D-1505`, `D-1513`, `D-1515`, `D-1516` | `WP-1`, `WP-2`, `WP-3`, `WP-4` | `WP-5` | `WP-1, WP-2, WP-3, WP-4, WP-5` | `E1`, `E2` |
| **`REQ-05`** | 無言ツールコール・サブプロセス実行中の作業アイコンとグループチャット現在ターン可視化 | `D-1513`, `D-1517` | `WP-3`, `WP-4` | `WP-5` | `WP-3, WP-4, WP-5` | `E1`, `E2` |
| **`REQ-06`** | カンバンタスクのループ上限到達時における非破壊一時停止（`STEP_LIMIT_REACHED`）と 3 箇所ワンアクション「続けて」再開 | `D-1506`, `D-1507`, `D-1508`, `D-1513`, `D-1515`, `D-1518` | `WP-2`, `WP-3`, `WP-4` | `WP-5` | `WP-2, WP-3, WP-4, WP-5` | `E1`, `E2` |
| **`REQ-07`** | カンバン自動レビュー完了後の確実な状態遷移・1 回リマインド＆未遷移フォールバックと `discussionLog`／通知／再レビュー可視化 | `D-1506`, `D-1508`〜`D-1513`, `D-1515`, `D-1518` | `WP-2`, `WP-3`, `WP-4` | `WP-5` | `WP-2, WP-3, WP-4, WP-5` | `E1`, `E2` |
| **`REQ-08`** | 7 パッケージ Pure-Wire 純度（`E3-1`〜`E3-5`）・セキュリティ境界・後方互換・単体 AOT 3 `.exe` ＆ `dart run` 両対応維持 | `D-1506`, `D-1509`, `D-1513`〜`D-1515`, `D-1517`〜`D-1519` | `WP-1`, `WP-2`, `WP-3`, `WP-4` | `WP-5` | `WP-1, WP-2, WP-3, WP-4, WP-5` | `E1`, `E2`, `E3` |
