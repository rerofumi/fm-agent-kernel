tier: Full
state: done
worklog: disabled
env_manifest: docs/plan_20270101_ring1_tool_assist_approval_verification/env_manifest.md
mode: normal

# 進捗管理正本（90_status.md）— `plan_20270101_ring1_tool_assist_approval_verification`

## 基本情報

- **プランディレクトリ**: `docs/plan_20270101_ring1_tool_assist_approval_verification/`
- **区分**: `Full`（新規 Ring 1 サービス 3 本のセット追加・14 → 17 パッケージ化・Hook V2 / `RuntimeDecisionEvaluationPort` / `TxHook` / `AcpApprovalHandler` / `.agent_os/models.json` / Web UI 3 択承認スイッチ・CLI `--permission-policy decision` 拡張を伴うため）
- **元要望・合意済み前提（2027-01-01 利用者合意）**:
  1. **`agent_tool_assist`**（`packages/agent_tool_assist`、`hidden`・Segment 0 増分 `0 tok`・Hook V2 `SyscallHook` + `LlmHook` 注入）:
     - 初回から 3 本柱をすべて同梱: ① `sys_edit_block` ファジー近傍アンカー提示（`HookAfterEnrichError`、`SecretRedactor` 保護）、② 引数・サービスコマンド誤りのピンポイント訂正案（Stage 1 `EINVAL` + `HookAfterEnrichError`）、③ スラッシング／無限ループ遮断（Doom-Loop Breaker: 2 段階［連続失敗 2〜3 回で `LlmHookAppendTailNote` ソフト警告 → 同一引数でのさらなる連続失敗で `SyscallHook` 実行前ブロック］）。
     - `--profile coding` / `--profile full` で既定 ON、`core` のみ OFF。Ring 0 変更 0 行・失敗の成功偽装／権限バイパス禁止。
  2. **`agent_auto_approval`**（要承認ツールアクションの Decision 自動承認サポートサービス、`packages/agent_auto_approval` または Ring 1 サービス境界・Ring 0 差分 0 行）:
     - 危険度分類ではなく「**`agent_decision`（`RuntimeDecisionEvaluationPort`）で判定可能な範囲か否か**」で切り分け、高確信で安全と判定できた範囲のみ自動許可し、判定不能・不確実・未設定・評価失敗時は **必ず Fail-Closed で人間承認へ回す**。
     - Ring 0 (`agent_kernel`) には実行時 state を持たせない。静的設定（判定モデル・既定モード・対象外固定操作等）は `.agent_os/models.json`（既存 `"decision"` 活用＋必要に応じた承認設定）に集約し、実行中 Bot のモデルは流用しない。
     - UI は統合設定ダイアログ「実行・承認」内の承認方式を **3 択（手動 / AI判定 / 全自動）** に統合（トップバーのレイアウトシフト 0、`decision` 未設定時は選択不可表示）、CLI / Daemon も `--permission-policy`・`/permission` に `decision` を統合。
  3. **`agent_verification`**（`packages/agent_verification`、`discoverable` 2 コマンド `verification_run` / `verification_status`・`ownedWorkspacePrefixes: {'ws-verify-'}`）:
     - 宣言的検証スイート `.agent_os/services/verification/suites.json`（VFS Read-Only 保護・未配置時は自動スキップ 0 実行）。
     - 初回スコープは 3 発動モードすべて **決定論的コマンド検証（`suites.json` 実行）に絞る**（Cross-Model LLM レビューは対象外／後続移管）: ① モード A `TxHook.onTxSquash` 同期 Pre-Squash ゲート（`fast` 失敗時 `HookBlock`）、② モード B カンバン `review` 遷移連動非同期 `BackgroundJobPort`（`standard`）、③ モード C オンデマンド `verification_run` / `verification_status`。
     - `suites.json` に宣言済みのコマンドは VFS Read-Only 保護を前提に Win32 Job Object 隔離下で承認プロンプトなしに実行可（エージェントからの任意引数注入禁止）。
     - `--profile coding` / `--profile full` で既定 ON、`core` のみ OFF。
  4. **共通制約**:
     - Ring 0（`packages/agent_kernel`）差分 0 行・コア固定 43 syscall 維持・Ring 1 相互 import 0 件（`E3-6`）・`agent_workbench` Pure-Wire（`E3-4`・10 ファイル構成維持）・自律完結（人間確認ゲート不要、必要時は EX 4 要素記録）。
- **基準ソース版**: `jj` 親コミット `commitId=225cc101566f`（`changeId=qwzoqxrstlto`, `main`）。作業ツリー `@`（`ptnknvkynxsk`）には直前の過去計画クローズ監査によるドキュメント 4 ファイル（`README.md`, `README.en.md`, `docs/plan_index.md`, `docs/plan_20261218_kanban_bugfix_and_chat_session/90_status.md`）の未コミット変更あり（`packages/**` 変更 0 件、既存変更はそのまま保持）。
- **環境宣言**: `docs/plan_20270101_ring1_tool_assist_approval_verification/env_manifest.md`（計画確定時に作成）
- **指摘対応モード**: 通常（`Critical` / `Must-fix` のみ進行阻害、`Suggest` は `50_review_notes.md` に記録して見送り可）
- **反復上限（初回計画時に固定・累積）**:
  - 同一 REQ への差し戻し・確認再実行: REQ ごと累積 3 回
  - 再計画 `RP`: ゴール全体で累積 2 回（ゴール不変の検証手段差し替えは `RP` 回数に含めない）

## 現在の進行

| 項目 | 内容 |
| --- | --- |
| 現在の工程 / 担当 | `done`（全工程完了・`REL-01` 完了済み） / Lv.1 `fm-dev-process`（Lv.2 `implement` 完了返却済み） |
| 担当 leader の実行参照 | トップ agent（会話 `45b17c82-9762-40af-a5a9-0e76e6e2fbea`） |
| 呼び出し元 / 返却先 | 利用者 / 利用者 |
| 工程の結果 | **`complete`**（`REQ-01`〜`REQ-15` 全 15 件独立受け入れ `pass`［`Critical: 0 / Must-fix: 0 / Suggest: 1`、EX 免除不要］・`REL-01` As-Built 8 文書同期・`env_manifest.md` 最終化・`.planworks/` 清掃完了） |
| 採用計画 | `r2`（基準ソース版 `225cc101566f` → 受け入れ対象版 `11c8f06740e0` → `REL-01` 完了版 `89f3a5072920`） |
| 改訂案 | なし |
| 再計画要求 | なし |
| 現在の作業 / 次の作業 | 全工程完了（未了作業 0 件・未回収 subagent 0 件） / 必要に応じて利用者側で `jj describe` / `jj commit` を実施 |
| 保留理由 / 再開条件 | なし |
| 反復累積カウント | REQ ごとの差し戻し・確認再実行: `REQ-15 = 1/3`（他全 REQ 0/3、上限 3） / ゴール全体 `RP`: 0/2（上限 2） |

## 計画成果物マップ（Full 区分）

| 文書 | 主な担当役 | 保存先 | 状態 |
| --- | --- | --- | --- |
| `10_claim.md` | `fm-dev-requirement` | `docs/plan_20270101_ring1_tool_assist_approval_verification/10_claim.md` | 作成済み（`6,374` bytes・`b5dbfe27`） |
| `20_app_requirement.md` | `fm-dev-requirement` | `docs/plan_20270101_ring1_tool_assist_approval_verification/20_app_requirement.md` | 作成済み（`10,655` bytes・`b5dbfe27`） |
| `30_requirement.md` | `fm-dev-requirement` | `docs/plan_20270101_ring1_tool_assist_approval_verification/30_requirement.md` | 作成済み（`20,055` bytes・`REQ-01`〜`17`・未確定 0・`b5dbfe27`） |
| `40_specification.md` | `fm-dev-architect` | `docs/plan_20270101_ring1_tool_assist_approval_verification/40_specification.md` | 作成済み（`15,459` bytes・`7b5d193b`） |
| `42_spec_*.md` | `fm-dev-architect` | `docs/plan_20270101_ring1_tool_assist_approval_verification/42_spec_{tool_assist,auto_approval,verification}.md` | 作成済み（`14,111` / `19,235` / `14,431` bytes・`7b5d193b`） |
| `41_work_packages.md` | `fm-dev-taskplanner` | `docs/plan_20270101_ring1_tool_assist_approval_verification/41_work_packages.md` | 作成済み（`30,324` bytes・7 WP・4 Wave・`2c567928`） |
| `50_review_notes.md` | `fm-dev-reviewer` / leader | `docs/plan_20270101_ring1_tool_assist_approval_verification/50_review_notes.md` | 完了（`r2 ready`: `Critical: 0 / Must-fix: 0 / Suggest: 0`・`3d0b34a5`） |
| `60_review_packet.md` | Lv.2 `plan` leader | `docs/plan_20270101_ring1_tool_assist_approval_verification/60_review_packet.md` | 作成済み（トップ agent） |
| `env_manifest.md` | `fm-dev-taskplanner` / `fm-dev-release` | `docs/plan_20270101_ring1_tool_assist_approval_verification/env_manifest.md` | 最終確定済み（262 テスト資産・AOT 3 `.exe` SHA-256・`ACC-01` 反映・`f5cca882`） |
| `90_status.md` | Lv.2 leader | `docs/plan_20270101_ring1_tool_assist_approval_verification/90_status.md` | 本ファイル（`state: done`） |

## 作業追跡表

| 作業 | 参照REQ・WP | 対象版 | 担当役・子agent実行参照 | 状況 | 成果・次の条件 |
| --- | --- | --- | --- | --- | --- |
| （全作業完了・履歴節へ移動済み） | — | `89f3a5072920` | Lv.2 `implement` leader | done | 未了作業 0 件 |

## REQ の実装・受け入れ

| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `REQ-01` | Ring 0 差分 0 行・コア固定 43 syscall・17 パッケージ DAG 境界（Ring 1 相互 import 0・Pure-Wire） | `D-4001` | 今回実装 | `jj diff` 空確認・依存境界／syscall カタログ自動テスト | E1・E3 | `WP-1, WP-3A, WP-3B, WP-4` | implemented | 独立 E3: `jj diff --from 225cc101566f --to '@' -- packages/agent_kernel` 空（0 行）; 独立 E1: `stage3_architecture_and_purity_test.dart`・`acp_rpc_router_and_syscall_catalog_test.dart` pass | pass（`fm-dev-acceptance` `91ab7af2`, `11c8f06740e0`） |
| `REQ-02` | 10 サービス起動プロファイル（`full` 10 / `coding` 8 / `core` 0）・増減フラグ・`context inspect` 整合 | `D-4002` | 今回実装 | `ServiceProfileResolver` / `KanbanCliRunner` 単体テスト・`context inspect` 実行 | E1・E2 | `WP-3A, WP-3B, WP-4` | implemented | 独立 E1: `service_profile_resolver_test`・`context_inspect_tokens_test`・`kanban_cli_runner_profile_test`・`acp_cli_profile_forwarding_test` pass; 独立 E2: AOT `acp_cli_client.exe context inspect --profile full\|coding\|core`（10/8/0）＆未知プロファイル exit 64 | pass（`fm-dev-acceptance` `91ab7af2`, `11c8f06740e0`） |
| `REQ-03` | `agent_tool_assist` サービス契約（`hidden`・`0 tok`・Hook V2 注入・非偽装／非バイパス） | `D-4101` | 今回実装 | マニフェスト・寄与・非偽装／非バイパス単体テスト・`context inspect` | E1・E3 | `WP-2A` | implemented | 独立 E1/E3: `tool_assist_service_test.dart` pass・`tool_assist_system_service.dart` 実内容照合・AOT `context inspect` 0 tok | pass（`fm-dev-acceptance` `91ab7af2`, `11c8f06740e0`） |
| `REQ-04` | `agent_tool_assist` 柱 1: `sys_edit_block` ファジー近傍アンカー提示（VFS 読取権限内・`SecretRedactor`） | `D-4102` | 今回実装 | 不一致・秘密値混入・権限外パス網羅自動テスト | E1 | `WP-2A` | implemented | 独立 E1: `edit_block_anchor_suggester_test.dart` pass | pass（`fm-dev-acceptance` `91ab7af2`, `11c8f06740e0`） |
| `REQ-05` | `agent_tool_assist` 柱 2: Stage 1 `EINVAL`・未知コマンド訂正案（`HookAfterEnrichError`・TCB 保護不変） | `D-4103` | 今回実装 | `EINVAL`・未知コマンド・権限拒否非介入の `SyscallGate` 統合テスト | E1 | `WP-2A` | implemented | 独立 E1: `einval_hint_suggester_test.dart` pass | pass（`fm-dev-acceptance` `91ab7af2`, `11c8f06740e0`） |
| `REQ-06` | `agent_tool_assist` 柱 3: Doom-Loop Breaker 2 段階（`LlmHookAppendTailNote` → `HookBlock`・リセット） | `D-4104` | 今回実装 | 2 段階連続失敗・Segment 0/1 不変・リセット条件自動テスト | E1 | `WP-2A` | implemented | 独立 E1: `doom_loop_breaker_test.dart` pass | pass（`fm-dev-acceptance` `91ab7af2`, `11c8f06740e0`） |
| `REQ-07` | `agent_auto_approval` サービス契約と `.agent_os/models.json` 静的設定集約（Ring 0 state 0・疎結合・Bot モデル非流用） | `D-4201, D-4202` | 今回実装 | `ModelsConfigLoader` / `agent_auto_approval` 単体テスト・`E3-6` 検査 | E1・E3 | `WP-1, WP-2B, WP-3A` | implemented | 独立 E1/E3: `models_config_and_catalog_test`・`auto_approval_service_test` pass・`auto_approval_system_service.dart` 照合 | pass（`fm-dev-acceptance` `91ab7af2`, `11c8f06740e0`） |
| `REQ-08` | Decision 判定可能範囲の自動許可（`allow_once` 相当）と完全 Fail-Closed 人間承認フォールバック | `D-4203` | 今回実装 | モック `RuntimeDecisionEvaluationPort` 全分岐自動テスト | E1 | `WP-2B, WP-3A` | implemented | 独立 E1/E3: `auto_approval_evaluator_test`・`auto_approval_cli_integration_test` pass | pass（`fm-dev-acceptance` `91ab7af2`, `11c8f06740e0`） |
| `REQ-09` | CLI / Daemon への `decision` 承認ポリシー統合（`--permission-policy decision`・`/permission decision`） | `D-4204` | 今回実装 | `CliPermissionPolicy` / `CliSessionControlCommands` 単体・daemon↔CLI 統合テスト | E1・E2 | `WP-2B, WP-3A, WP-4` | implemented | 独立 E1: `auto_approval_cli_integration_test` pass; 独立 E2: AOT `acp_cli_client.exe --permission-policy unknown_xyz` exit 64 | pass（`fm-dev-acceptance` `91ab7af2`, `11c8f06740e0`） |
| `REQ-10` | Web UI 統合設定ダイアログ「実行・承認」3 択化（手動/AI判定/全自動・disabled・ゼロレイアウトシフト・10 ファイル） | `D-4205` | 今回実装 | Workbench API/Bridge テスト・`mise run web:check`・実 HTTP（＋必要時 Headless Edge）確認 | E1・E2 | `WP-3B, WP-4` | implemented | 独立 E1: `web:check` OK（653007 bytes）・`auto_approval_workbench_test`/`kanban_improvement_ui_test`/`bridge_router_and_server_routes_test` pass; 独立 E2: AOT `acp_kanban_app.exe` 実起動（HTML 3 択・`/api/state`・`decision` 400 拒否・切替 200・shutdown exit 0） | pass（`fm-dev-acceptance` `91ab7af2`, `11c8f06740e0`） |
| `REQ-11` | `agent_verification` サービス契約・`suites.json`（VFS RO・未配置スキップ）・`ws-verify-*`＋Win32 Job Object 隔離実行 | `D-4301, D-4302` | 今回実装 | `suites.json`・VFS RO・引数注入拒否・実 `jj` `ws-verify-*` 自動テスト | E1・E2 | `WP-2C, WP-4` | implemented | 独立 E1/E2/E3: `verification_sandbox_and_config_test.dart`（実 `jj` + Win32 Job Object 実行・回収）pass | pass（`fm-dev-acceptance` `91ab7af2`, `11c8f06740e0`） |
| `REQ-12` | `agent_verification` モード A: `TxHook.onTxSquash` 同期 Pre-Squash ゲート（`fast` 失敗時 `HookBlock`） | `D-4303` | 今回実装 | `SyscallGate` + `TxHook.onTxSquash` 成功／失敗（承認未呼出）／未配置スキップ統合テスト | E1 | `WP-2C` | implemented | 独立 E1: `verification_pre_squash_hook_test.dart` pass | pass（`fm-dev-acceptance` `91ab7af2`, `11c8f06740e0`） |
| `REQ-13` | `agent_verification` モード B: カンバン `review` 遷移連動非同期検証（`BackgroundJobPort`・`standard`） | `D-4304` | 今回実装 | `SystemEventBus` + `BackgroundJobEngine` 非同期検証・結果保存・未配置スキップ自動テスト | E1 | `WP-2C` | implemented | 独立 E1/E3: `verification_review_event_test.dart` pass（`agent_kanban` 直接 import 0 件確認） | pass（`fm-dev-acceptance` `91ab7af2`, `11c8f06740e0`） |
| `REQ-14` | `agent_verification` モード C: オンデマンド `verification_run` / `verification_status`・RPC／`serviceStatus` | `D-4305` | 今回実装 | `sys_service_call` オンデマンド実行・不正スイート拒否・RPC 照会統合テスト | E1 | `WP-2C, WP-3A` | implemented | 独立 E1: `verification_commands_and_rpc_test.dart`・`four_config_matrix_test.dart` pass | pass（`fm-dev-acceptance` `91ab7af2`, `11c8f06740e0`） |
| `REQ-15` | 17 パッケージ構成同期（`pubspec.yaml` / `mise.toml`）・厳格解析・Web 埋め込み整合・AOT 3 `.exe` 自律検証 | `D-4003` | 今回実装 | `mise run check`・`mise run build`・AOT 3 `.exe` 自律 E2E スモーク | E1・E2 | `WP-1, WP-4` | implemented | 独立 E1/E2/E3: `web:check` OK・`analyze` 0・165/165 独立再実行 pass（`WP-4` 全体 `+1638 -8` の 5 ファイル追従解消＋残 2 件 timeout 個別 `+9/9 pass`）・AOT 3 `.exe` SHA-256 照合＆E2 スモーク全 pass（`Suggest` 1 件記録） | pass（`fm-dev-acceptance` `91ab7af2`, `11c8f06740e0`） |
| `REQ-16` | `agent_verification` における Cross-Model LLM 独立コードレビュー | — | 後続移管 | — | — | — | — | — | — |
| `REQ-17` | 外部クラウド API 実課金検証および Web UI `verification` 専用管理パネル新設 | — | 対象外 | — | — | — | — | — | — |

## 履歴

| 作業 | 参照REQ・WP | 対象版 | 担当役・子agent実行参照 | 状況 | 成果・次の条件 |
| --- | --- | --- | --- | --- | --- |
| プラン初期化（`90_status.md`・`plan_index.md`） | 全体 | `225cc101566f` | Lv.2 `plan` leader（トップ agent） | done | 初期化完了 → `PT-01` 開始 |
| `PT-01` 要求整理（`10`/`20`/`30` 作成） | `REQ-01`〜`REQ-17` | `225cc101566f` | Lv.3 `fm-dev-requirement` (`b5dbfe27-1fd3-44e6-99c3-2b98f589273e`) | done | 3 文書実体照合済み（`今回実装` 15 / `後続移管` 1 / `対象外` 1 / `未確定` 0） |
| `PT-02` アーキテクチャ設計（`40`/`42` 作成） | `REQ-01`〜`REQ-15` | `225cc101566f` | Lv.3 `fm-dev-architect` (`7b5d193b-c919-4725-8ea5-1f94cfc6f7cb`) | done | 4 設計文書実体照合済み（`D-4001`〜`D-4305` 全 17 ID 重複 0・Ring 0 差分 0 行確認済み） |
| `PT-03` WP 分解・環境宣言（`41`/`env_manifest`） | `REQ-01`〜`REQ-15` | `225cc101566f` | Lv.3 `fm-dev-taskplanner` (`2c567928-fb8b-4f48-a88c-7657e3a52f7a`) | done | 7 WP・4 Wave 排他設計＋`env_manifest.md` 実体照合済み |
| `PT-04` 独立計画レビュー（`50_review_notes.md`） | `REQ-01`〜`REQ-15` / `WP-1`〜`WP-4` | `225cc101566f` | Lv.3 `fm-dev-reviewer` (`3d0b34a5-8cad-4d48-b6a7-564dfba1965a`) | done | `needs_revision`（`Critical: 0 / Must-fix: 2 [RV-001, RV-002] / Suggest: 3`） |
| `PT-04-fix1` 設計 `r2` 改訂（`RV-001`〜`RV-005`） | `REQ-01`, `REQ-02`, `REQ-04` | `225cc101566f` (`r2`) | Lv.3 `fm-dev-architect` (`7b5d193b-c919-4725-8ea5-1f94cfc6f7cb`) | done | `RV-001`〜`RV-005` 全件を `40`/`42` へ反映完了 |
| `PT-04-fix2` WP `r2` 改訂（`RV-002`） | `REQ-02`, `WP-3A` | `225cc101566f` (`r2`) | Lv.3 `fm-dev-taskplanner` (`2c567928-fb8b-4f48-a88c-7657e3a52f7a`) | done | `41_work_packages.md` `WP-3A` 既存契約テスト 6 ファイル追記完了 |
| `PT-04b` 独立計画レビュー差分再確認 | `RV-001`〜`RV-005` | `225cc101566f` (`r2`) | Lv.3 `fm-dev-reviewer` (`3d0b34a5-8cad-4d48-b6a7-564dfba1965a`) | done | **`ready` 確定**（`Critical: 0 / Must-fix: 0 / Suggest: 0`）→ `implement` 工程へ切替 |
| `WP-1` Wave 1 基盤・共通契約実装 | `REQ-01`, `REQ-07`, `REQ-15` / `WP-1` | `r2` (`225cc101566f`) | Lv.3 `fm-dev-develop` (`40cb1018-3d27-4f99-967b-18b9689c9a20`) | done | Gate 1 通過（`pub:get` OK・`analyze` 0 issues・88/88＋`kanban` 12/12＋`jj` 6/6 pass・Ring 0 差分 0 行） |
| `WP-2A` `packages/agent_tool_assist` 実装 | `REQ-03`〜`REQ-06` / `WP-2A` | `r2` (`225cc101566f`) | Lv.3 `fm-dev-develop` (`0de4875e-d3e6-4558-940b-92d3d4e74e81`) | done | `analyze` 0 issues・16/16 pass（3 本柱・`SyscallGate` 統合・`E3-3`/`E3-6` 含む） |
| `WP-2B` `packages/agent_auto_approval` 実装 | `REQ-07`, `REQ-08` / `WP-2B` | `r2` (`225cc101566f`) | Lv.3 `fm-dev-develop` (`90afe959-b91b-4557-a8d8-d6bc137f64c8`) | done | `analyze` 0 issues・17/17 pass（8 分岐 Fail-Closed・RPC・`E3-3`/`E3-6` 含む） |
| `WP-2C` `packages/agent_verification` 実装 | `REQ-11`〜`REQ-14` / `WP-2C` | `r2` (`225cc101566f`) | Lv.3 `fm-dev-develop` (`3902dfc7-1cae-4c5b-895e-40f63dd2621f`) | done | `analyze` 0 issues・19/19 pass（実 `jj` `ws-verify-*`・モード A/B/C・`E3-3`/`E3-6` 含む） |
| `WP-3A` `packages/agent_acp` 統合・CLI・契約テスト | `REQ-01`, `REQ-02`, `REQ-07`〜`REQ-09`, `REQ-14` / `WP-3A` | `r2` (`225cc101566f`) | Lv.3 `fm-dev-develop` (`b70dba85-6985-4f5e-b2b9-69cf3f224ee3`) | done | `analyze` 0 issues・36/36＋`E3-1`〜`7` 7/7 pass・Ring 0 差分 0 行 |
| `WP-3B` `packages/agent_workbench` 3 択 UI・10 サービス化 | `REQ-01`, `REQ-02`, `REQ-10` / `WP-3B` | `r2` (`225cc101566f`) | Lv.3 `fm-dev-develop` (`a5f1d42c-ed5e-473c-827c-f449cf6fb55c`) | done | `web:check` OK（653007 bytes）・`analyze` 0 issues・`agent_workbench/test` 143/143 pass |
| `WP-4` 全体統合検証・AOT ビルド・自律 E2 スモーク | `REQ-01`〜`REQ-15` / `WP-4` | `r2` (`4150eff6d482`) | Lv.3 `fm-dev-tester` (`b3053343-7e93-4746-84e0-f3c23a990412`) | done | AOT 3 `.exe` リビルド・対象 73/73・E2 3 シナリオ・Ring 0 差分 0 行 pass。既存 5 テストファイル未追従を検出し `WP-3A-fix1` へ（残 2 件 timeout は個別 `+9/9 pass`） |
| `WP-3A-fix1` 既存 5 統合テストの 10 svc / 68 RPC 追従 | `REQ-15` / `WP-3A` | `r2` (`4150eff6d482`) | Lv.3 `fm-dev-develop` (`b70dba85-6985-4f5e-b2b9-69cf3f224ee3`) | done | 5 ファイル追従完了（`analyze` 0・24/24 pass・製品コード変更 0 件） |
| `ACC-01` 独立受け入れ判定（`REQ-01`〜`REQ-15`） | `REQ-01`〜`REQ-15` | `r2` (`11c8f06740e0`) | Lv.3 `fm-dev-acceptance` (`91ab7af2-38b4-4089-b01b-2d2fe3ed2ce3`) | done | **全 15 件 `pass`**（`Critical: 0 / Must-fix: 0 / Suggest: 1`、独立 E1 165/165・E2 AOT 3 `.exe` スモーク・E3 Ring 0 差分 0 行・環境宣言一致） |
| `REL-01` 完了処理（As-Built 文書同期・`env_manifest` 最終化・cleanup） | `REQ-01`〜`REQ-15` | `r2` (`89f3a5072920`) | Lv.3 `fm-dev-release` (`f5cca882-3b51-43a2-a1be-86d1dab9af04`) | done | `env_manifest.md` 最終化・現行 8 文書同期・空 `.planworks/` 削除・Ring 0 差分 0 行再確認完了 |
