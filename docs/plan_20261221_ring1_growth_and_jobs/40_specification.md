# 40. 実装仕様書 — 全体構造・マップ（40_specification.md）

- **プラン**: `docs/plan_20261221_ring1_growth_and_jobs/`
- **プロセス区分**: `Full`
- **基準ソース版**: Git `HEAD` `63c66d6`（10 パッケージ・コア固定 45 syscall［`kAcpSyscallCatalog` 44］・AcpServer 60 RPC）
- **対象要求**: [30_requirement.md](./30_requirement.md) `REQ-01`〜`REQ-08`
- **設計項目 ID 範囲**: `D-2501`〜`D-2515`（Step 1 `D-22xx`・Step 2 `D-23xx`・Step 3 `D-24xx` と非重複）
- **関連文書**: [10_claim.md](./10_claim.md) / [20_app_requirement.md](./20_app_requirement.md) / [docs/service_architect.md](../service_architect.md) / [04_ring1_development_steps.md](../plan_20261220_ring1_service_architect/04_ring1_development_steps.md) §5

---

## 1. 分割設計書マップ

本書は全体の構造・境界・設計項目 ID マップ・一元規約（優先順位・副作用境界・状態失効・後方互換）・変更ファイル総一覧・採用理由を定め、詳細設計と確認手順は以下の 3 本へ分割する。

| 文書 | 担当 REQ | 含まれる設計項目 ID | 主な内容 |
| :--- | :--- | :--- | :--- |
| [42_spec_generic_jobs_and_eventbus.md](./42_spec_generic_jobs_and_eventbus.md) | `REQ-01`, `REQ-02` | `D-2501`〜`D-2506` | 汎用永続ジョブ記述子（`schemaVersion: 2`＋`schemaVersion: 1` ロスレス互換）・`BackgroundJobEngine` / `BackgroundJobPort` / `ScopedBackgroundJobPort`、`ServiceHostRuntime` 刷新と全実装／モック一覧、コア `kernel.*` 配信（`Observer` 非破壊）、`agent_kanban` `kanban.learning_confirmed` 配信、共有軽量観測型の分離 |
| [42_spec_agent_growth_service.md](./42_spec_agent_growth_service.md) | `REQ-03`, `REQ-04` | `D-2507`〜`D-2511` | 11 パッケージ目 `packages/agent_growth` 新設・完全ファイル移設／コア残留／バレル／テストマップ、`GrowthSystemService`（`hidden`・コマンド 0 件・ライフサイクル）、`GrowthCoordinator`（蒸留・chitchat・内省・復旧・テレメトリ・アクティブセッション反映）、成長 5 RPC ＆ `growth_event` 通知・`skills_list` コア残留・Workbench/CLI 互換、`AcpServer` Composition Root 配線＆テスト注入互換 |
| [42_spec_acp_profiles_and_purity.md](./42_spec_acp_profiles_and_purity.md) | `REQ-05`〜`REQ-08` | `D-2512`〜`D-2515` | 3 段階プロファイル（`core = {}`, `coding = {'kanban', 'shared_board', 'observer'}`, `full = {'kanban', 'shared_board', 'observer', 'growth'}`）と構成マトリクス、`context inspect` Segment 0 増分 `0`、Ring 0 差分 0 行・45 syscall 不変・`E3-1`/`E3-3`/`E3-4`/`E3-6`/`E3-7` 11 pkg 拡張、`pubspec.yaml`/`mise.toml`/3 AOT `.exe`、As-Built 現行文書同期 |

---

## 2. 全体アーキテクチャ（11 パッケージ構成・汎用 Job Port ＋ `agent_growth` 疎結合）

```mermaid
flowchart TD
  subgraph Core["Core 5 パッケージ（Ring 1 依存ゼロ・成長ドメインシンボルゼロ）"]
    wire["agent_wire<br/>(AcpMethods / AcpNotifications 定数)"]
    kernel["agent_kernel (Ring 0 TCB)<br/>差分 0 行厳守・45 syscall 固定<br/>CapRight.skillGrow 定義済"]
    domain["agent_domain<br/>(純粋コアドメイン)"]
    drivers["agent_drivers<br/>BackgroundJobStore (schema v2 + v1 互換)<br/>SkillDirectoryLoader / SkillSyscallDriver / BootstrapCommitDriver"]
    runtime["agent_runtime<br/>BackgroundJobEngine / ScopedBackgroundJobPort<br/>SystemEventBus (kernel.*)<br/>ActorSessionManager / TurnTrajectoryCollector"]
  end

  subgraph Ring1["Ring 1 System Services（4 サービス・横の相互 import 0 件・E3-6 強制）"]
    kanban["agent_kanban<br/>BoardLearningHooks -> kanban.learning_confirmed"]
    sboard["agent_shared_board<br/>shared_board.* 発行"]
    observer["agent_observer (hidden / 0 cmd)<br/>kernel.* / kanban.* / shared_board.* 購読"]
    growth["agent_growth (新規・hidden / 0 cmd)<br/>GrowthSystemService / GrowthCoordinator<br/>kernel.* / kanban.learning_confirmed 購読<br/>ScopedBackgroundJobPort 利用・5 RPC・growth_event"]
  end

  subgraph Root["Composition Root (1-exe)"]
    acp["agent_acp<br/>AcpRuntimeContainer (SystemEventBus + BackgroundJobEngine)<br/>AcpServer (_ScopedSystemServiceHost)<br/>ServiceProfile (core / coding / full)"]
  end

  workbench["agent_workbench<br/>(Pure-Wire・agent_wire のみ依存)"]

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

  acp --> runtime
  acp --> kanban
  acp --> sboard
  acp --> observer
  acp --> growth
  workbench --> wire
```

---

## 3. 設計項目 ID と `REQ` の対応表

| 設計ID | 概要 | 対応 REQ | 定義文書 |
| :--- | :--- | :--- | :--- |
| `[D-2501]` | 汎用永続ジョブ記述子（`schemaVersion: 2`）・`schemaVersion: 1` ロスレス後方互換読込・`BackgroundJobStore` | `REQ-01` | `42_spec_generic_jobs_and_eventbus.md` |
| `[D-2502]` | 汎用バックグラウンドジョブ実行基盤 `BackgroundJobEngine` / `BackgroundJobPort` / `ScopedBackgroundJobPort`（FIFO 直列化・アイドル遅延・クラッシュ復旧委譲・`dispose()` `pending` 復帰・未登録ジョブ非破壊保持・リアクションドレイン） | `REQ-01` | `42_spec_generic_jobs_and_eventbus.md` |
| `[D-2503]` | `ServiceHostRuntime.backgroundJobs` 契約刷新・`_ScopedSystemServiceHost` による `serviceId` 固定強制・全実装／モック影響マップ | `REQ-01` | `42_spec_generic_jobs_and_eventbus.md` |
| `[D-2504]` | コア（`ActorSessionManager` / `ChatWorkspaceRebindService` / `VcsRpcHandlers` / `SessionPromptRpcHandlers`）の `SystemEventBus`（`kernel.*`）配信化と `ObserverSystemService` 非破壊互換 | `REQ-02` | `42_spec_generic_jobs_and_eventbus.md` |
| `[D-2505]` | `agent_kanban`（`BoardLearningHooks` / `BoardCoordinator` / `BoardCoordinatorRegistry` / `KanbanSystemService`）の `kanban.learning_confirmed` 配信による完全疎結合化 | `REQ-02` | `42_spec_generic_jobs_and_eventbus.md` |
| `[D-2506]` | 複数層共有軽量観測型（`TurnSyscallActivity`, `TrajectoryFrictionEvent`, `TrajectoryCollectorHook`, `TrajectoryAccumulator`, `ActivatedSkillRecord`）の分離配置と `E3-6` 整合 | `REQ-02`, `REQ-03`, `REQ-06` | `42_spec_generic_jobs_and_eventbus.md` |
| `[D-2507]` | `packages/agent_growth`（11 パッケージ目）新設と完全ファイル移設／コア残留／バレル export／テスト追従マップ | `REQ-03` | `42_spec_agent_growth_service.md` |
| `[D-2508]` | `GrowthSystemService` Manifest（`hidden`・LLM コマンド 0 件・`ws-retro-`・5 RPC・`growth_event`）とライフサイクル（`mountWith`, `hasActiveBotHomeJobs`, `contributeStatus`, `dispose`） | `REQ-03`, `REQ-04` | `42_spec_agent_growth_service.md` |
| `[D-2509]` | `GrowthCoordinator`（chitchat 除外・`suspended` 保留・Mode A 非干渉・蒸留・テレメトリ＆成熟度自動昇格・`ws-retro-*` 内省・`conflict_pending`・クラッシュ復旧・アクティブセッション即時反映） | `REQ-03` | `42_spec_agent_growth_service.md` |
| `[D-2510]` | 成長 5 RPC（`GrowthRpcHandlers`）＆ `_fm_agent_os/growth_event` 通知・コア `_fm_agent_os/skills_list` 常設維持・CLI ＆ Pure-Wire Web Workbench 互換・非マウント時 `-32601` Fail-Closed ＆ 裏側推論ゼロ | `REQ-04` | `42_spec_agent_growth_service.md` |
| `[D-2511]` | `AcpServer` / `AcpRuntimeContainer` / `AcpServerConfig` Composition Root 配線とテスト用注入互換（`retrospectiveExecutor`, `retrospectiveIdleDelay`） | `REQ-03`, `REQ-04` | `42_spec_agent_growth_service.md` |
| `[D-2512]` | 3 段階 `ServiceProfile`（`core` / `coding` / `full`・利用者合意 `B-1` 案 2）と `--enable-service growth` / `--disable-service growth`・構成マトリクス・`context inspect` Segment 0 増分 `0` | `REQ-05` | `42_spec_acp_profiles_and_purity.md` |
| `[D-2513]` | Ring 0 差分 0 行・コア固定 45 syscall 不変・`stage3_architecture_and_purity_test.dart` の `E3-1` / `E3-3` / `E3-4` / `E3-6` / `E3-7` 11 パッケージ拡張 | `REQ-06` | `42_spec_acp_profiles_and_purity.md` |
| `[D-2514]` | ルート `pubspec.yaml` / `mise.toml` 11 パッケージ対応・Windows 3 AOT `.exe` 再ビルド（`mise run build` / `mise run check`）＆ SDK 除外クリーン `PATH` 観測 | `REQ-07` | `42_spec_acp_profiles_and_purity.md` |
| `[D-2515]` | As-Built 現行文書（`docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md`）同期仕様 | `REQ-08` | `42_spec_acp_profiles_and_purity.md` |

---

## 4. 競合優先順位・副作用境界・状態失効の一元規約

| 規約 | 内容 |
| :--- | :--- |
| **サービスマウント優先順位** | `AcpServerConfig.services != null` ＞ `config.enabledServiceIds != null`（CLI `--profile`＋左から右後勝ちの `--enable-service` / `--disable-service` / `--no-kanban`、かつ `enableKanban: false` なら `'kanban'` を除外）＞ 既定（`enableKanban` に応じた `'kanban'`＋`'shared_board'`＋`'observer'`＋`'growth'`＋`extraServices`）。未知プロファイル・未知 ID・欠落値は `exitCode = 64`。 |
| **ジョブ所有権と未登録保護** | 各 Ring 1 サービスは `_ScopedSystemServiceHost` 経由で自身の `serviceId` に固定された `ScopedBackgroundJobPort` のみを受領する。ハンドラ登録・クラッシュ復旧フック登録・ジョブ投入・一覧取得はすべて自身の `serviceId` にスコープ固定され、他サービスのジョブを改変・詐称できない。起動時クラッシュ復旧では**登録済み `serviceId` のジョブのみ**対象とし、ハンドラ未登録（非マウント）サービスの永続ファイル（`schemaVersion: 1` 含む）は一切実行・書換・削除しない。 |
| **副作用の許容境界** | 1) **永続化先行**: セッションスナップショット（`saveSessionSnapshot`）、ロールバック（`sys_tx_rollback`）、カンバン遷移永続化＆`_cardMutex` 解放が**完了した後**にのみ `SystemEventBus` へイベントを発行する。<br/>2) **イベント契機リアクションのドレイン境界**: コアの `ActorSessionManager.runPrompt`・`VcsRpcHandlers.onTxRollback` はイベント発行後に `BackgroundJobEngine.drainTrackedTasks()`（全サービス横断）を `await` し、Ring 1 の `KanbanSystemService`（`BoardLearningHooks`）は `BackgroundJobPort.drainAllTrackedTasks()`（他サービスのジョブ状態を改変しない読み取り専用の全サービス横断バリア、`BackgroundJobEngine.drainTrackedTasks()`［`serviceId: null`］へ委譲）を `await` する。これにより短時間の非 LLM テレメトリ更新・永続ジョブファイル原子書込の完了を保証しつつ、重いバックグラウンドジョブ実行本体（LLM 内省等）は非同期継続させる。<br/>3) **ロック階層（`E3-2`）**: `RetrospectiveRunner` は Phase 1（`ws-retro-*` 割当）と Phase 3（統合）の短区間のみ `JjRepositoryLockRegistry` を取得し、Phase 2（LLM 推論 / `ProviderExecutionQueue`）では絶対に保持しない。 |
| **永続ジョブ後方互換（`v1 -> v2`）** | `BackgroundJobStore` は `schemaVersion: 1` と `schemaVersion: 2` の両方を受理する。`v1` は読込時に `serviceId: 'growth'`, `jobType: kind`, `scopeKey: 'persona:$personaId'`, `payload: {personaId, originSessionId, originTurnRange, triggerReason, trajectory}`, `result: <map>` へロスレス変換される。原子書込（`*.tmp.*` + `flush` + `rename`）時は `schemaVersion: 2` で保存されるが、未登録サービス所有ファイルは書き換えない。 |
| **状態失効条件と失効後動作** | 1) **新プロンプト開始 (`kernel.session.prompt_started`)**: 当該 `sessionId` の待機中アイドル遅延タイマーを即時キャンセルし、連続ターンを同一バッファへ統合する。<br/>2) **セッション退避／リセット (`kernel.session.evicted`) / ロールバック (`kernel.session.rollback_completed`) / 手動 `/reflect`**: 当該 `sessionId` の待機タイマーをキャンセルし、未蒸留バッファを即時フラッシュ（ロールバック時はゼロ遅延＋`[Suspect Tentative Skill]` 付与）。<br/>3) **Bot Home デタッチ (`workspace_switch` `detachBotHome: true`)**: マウント済みサービスの `hasActiveBotHomeJobs` および `BackgroundJobEngine.hasActiveJobsForAgentHome`（登録済みサービスのみ対象）が `true` なら `ECONFLICT: BOT_JOBS_ACTIVE` で Fail-Closed 拒否。未登録サービスのディスク残留ジョブはブロックしない。<br/>4) **デーモン終了 (`AcpServer.dispose()`)**: ① 実行中ターンキャンセル → ② Ring 1 サービス逆順 `dispose()`（`GrowthSystemService.dispose()` で購読解除・タイマー停止・`ScopedBackgroundJobPort.dispose()` による実行中ジョブ中断＆`pending` 原子巻き戻し）→ ③ `ScopedEventBus.dispose()` → ④ `BackgroundJobEngine.dispose()`（全残留ジョブ・タイマー停止＆`pending` 復帰）→ ⑤ セッション破棄・監査ログフラッシュ。 |

---

## 5. 変更ファイル総一覧（計画時点）

### 5.1 新規作成
- `packages/agent_runtime/lib/src/session/turn_trajectory_collector.dart`（`[D-2506]`：共有軽量観測型）
- `packages/agent_runtime/lib/src/services/background_job_engine.dart`（`[D-2502]`：`BackgroundJobEngine`, `BackgroundJobPort`, `ScopedBackgroundJobPort`）
- `packages/agent_runtime/test/background_job_engine_test.dart`（`REQ-01`）
- `packages/agent_growth/pubspec.yaml`（`[D-2507]`）
- `packages/agent_growth/lib/agent_growth.dart`（公開バレル）
- `packages/agent_growth/lib/src/growth_system_service.dart`（`[D-2508]`）
- `packages/agent_growth/lib/src/growth_coordinator.dart`（`[D-2509]`）
- `packages/agent_growth/lib/src/growth_job_models.dart`（`[D-2501]`, `[D-2509]`：`GrowthJobTypes`, `GrowthJobResult`, `GrowthJobRecordCodec`）
- `packages/agent_growth/lib/src/growth_prompts.dart`（`[D-2507]`：`retrospectiveInstruction`）
- `packages/agent_growth/lib/src/retro_workspace_naming.dart`（`[D-2507]`：`retroWorkspaceName` / `retroWorkspaceRoot`）
- `packages/agent_growth/lib/src/domain/skill_maturity_evaluator.dart`（移設元: `agent_domain`）
- `packages/agent_growth/lib/src/drivers/{skill_mutation_driver,skill_mutation_syscalls,skill_mutation_validator,skill_memory_ops,skill_telemetry_updater,growth_revert_driver,shared_skill_promoter}.dart`（移設元: `agent_drivers` 7 ファイル）
- `packages/agent_growth/lib/src/distiller/trajectory_distiller.dart`（移設元: `agent_runtime`）
- `packages/agent_growth/lib/src/runner/{retrospective_runner,retro_vcs_integrator,retro_job_recovery_service,growth_status_inspector}.dart`（移設元: `agent_runtime` 4 ファイル）
- `packages/agent_growth/lib/src/rpc/growth_rpc_handlers.dart`（`[D-2510]`：成長 5 RPC）
- `packages/agent_growth/test/`（移設テスト：`growth_revert_and_promote_driver_test.dart`, `skill_mutation_validator_test.dart`, `retrospective_runner_and_maturity_test.dart`, `background_job_queue_and_distiller_test.dart`, `growth_status_inspector_test.dart` ＋新規：`growth_system_service_test.dart`［`SystemEventBus.scopeFor('kanban')` 契約テスト含む］）
- `packages/agent_acp/lib/src/server/skills_rpc_handlers.dart`（`[D-2510]`：コア残留 `_fm_agent_os/skills_list`）
- `packages/agent_acp/test/kanban_growth_eventbus_integration_test.dart`（`REQ-02`, `REQ-03`：Composition Root 上での実 `KanbanSystemService` ⇄ 実 `GrowthSystemService` EventBus 結合テスト、`E3-6` Check 4 準拠）
- `packages/agent_acp/test/growth_service_integration_test.dart`（`REQ-04`, `REQ-05`：マウント時 60 RPC・非マウント時 `-32601` ＆ 裏側 LLM 0 回・CLI・`coding`/`core`/`full` 切替）

### 5.2 既存編集・削除（移設）
- **削除（`agent_growth` へ移設）**:
  - `packages/agent_domain/lib/src/skill_maturity_evaluator.dart`
  - `packages/agent_drivers/lib/src/skills/{skill_mutation_driver,skill_mutation_syscalls,skill_mutation_validator,skill_memory_ops,skill_telemetry_updater,growth_revert_driver,shared_skill_promoter}.dart`
  - `packages/agent_runtime/lib/src/{background_job_scheduler,retrospective_runner,trajectory_distiller}.dart`
  - `packages/agent_runtime/lib/src/growth/` 配下 3 ファイル＆ディレクトリ自体を削除
  - `packages/agent_acp/lib/src/server/growth_skills_rpc_handlers.dart`（`skills_list` を `skills_rpc_handlers.dart` へ分離）
- **既存編集**:
  - `packages/agent_domain/lib/agent_domain.dart`（`skill_maturity_evaluator.dart` export 削除）、`test/domain_contracts_test.dart`
  - `packages/agent_drivers/lib/src/jobs/background_job_store.dart`（`[D-2501]` 汎用 v2 + v1 互換）、`lib/skill_drivers.dart`、`lib/agent_drivers.dart`、`lib/src/jj/jj_workspace_ops.dart`（`retroWorkspace*` 撤去）、`test/session_snapshot_and_job_store_test.dart`、`test/jj_lock_registry_and_workspace_naming_test.dart`、`test/five_tier_skills_and_snapshot_test.dart`、`test/exec_and_mem_pagein_splits_test.dart`（`SkillMutationValidator` ケースを除去し `packages/agent_growth/test/skill_mutation_validator_test.dart` へ移設、`SessionSnapshotRedactor` 等は残留）
  - `packages/agent_runtime/lib/agent_runtime.dart`、`lib/src/services/system_service.dart`、`lib/src/skill_usage_tracker_hook.dart`（`ActivatedSkillRecord.fromJson` 追加）、`lib/src/actor_session_manager.dart`、`lib/src/session/chat_workspace_rebind_service.dart`、`lib/src/session/session_lifecycle_policy.dart`、`lib/src/prompts/agent_prompts.dart`、`test/` 関連テスト群（`actor_session_and_resume_test.dart`, `actor_session_chat_reset_test.dart`, `group_chat_and_rebind_test.dart`, `group_chat_image_and_mixed_vision_test.dart`, `image_mem_pagein_reprojection_test.dart`, `reasoning_effort_runtime_integration_test.dart`［L635〜699 の `RetrospectiveRunner` `preferredReasoningEffort` ケースを除去し `packages/agent_growth/test/retrospective_runner_and_maturity_test.dart` へ移設］, `runtime_execution_splits_test.dart`, `service_registry_validation_test.dart`, `shared_board_and_growth_status_test.dart`）
  - `packages/agent_kanban/lib/src/learning/board_learning_hooks.dart`、`lib/src/ledger/board_coordinator.dart`、`lib/src/kanban_system_service.dart`、`test/` 関連テスト群（`kanban_system_event_bus_test.dart`, `kanban_system_service_lifecycle_test.dart`, `board_*_test.dart`, `persona_syscalls_and_event_bus_test.dart`, `two_tier_quota_and_uncached_tokens_test.dart`）
  - `packages/agent_acp/pubspec.yaml`、`lib/src/acp_server.dart`、`lib/src/server/{acp_host_interfaces,acp_notification_broadcaster,acp_rpc_params,acp_runtime_container,context_growth_rpc_handlers,service_profile_resolver,session_process_rpc_handlers,session_prompt_rpc_handlers,vcs_rpc_handlers,workspace_rpc_handlers}.dart`、`lib/src/cli/context_inspect_subcommand.dart`、`test/{stage3_architecture_and_purity_test,service_profile_resolver_test,four_config_matrix_test,context_inspect_tokens_test,observer_integration_test,no_kanban_mount_and_mock_service_test,acp_profiles_skills_and_actor_server_test,acp_renewal_rpc_test}.dart`
  - `packages/agent_workbench/test/`（`growth` 非マウント時の `/api/state` 正常成立テスト追加）
  - `pubspec.yaml` / `mise.toml`（11 パッケージ対応）
  - `docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md`（As-Built 同期）

### 5.3 編集禁止（厳守）
- **`packages/agent_kernel/**`**（基準 `63c66d6` から差分 **0 行**、`REQ-06`）

---

## 6. 主要な採用理由と見送り案

| 論点 | 採用案 | 見送り案と理由 |
| :--- | :--- | :--- |
| 汎用ジョブ保存スキーマと既存互換 | `BackgroundJobRecord` を `schemaVersion: 2`（`serviceId`, `jobType`, `scopeKey`, `payload`, `result`）へ汎用化し、`fromJson` で `schemaVersion: 1` をロスレス読込。未登録サービス所有ファイルは書き換えない。 | `schemaVersion: 1` 固定でトップレベルに `personaId`/`trajectory` を残す案: 非成長サービスに成長固有フィールドを強制し `REQ-01` AC1 に反するため見送り。 |
| `kernel.turn.completed` とセッション軌跡イベントの分離 | 既存 `kernel.turn.completed`（`LeadAgent` 発・`ObserverAggregator` 購読）は無変更維持し、`ActorSessionManager` / `VcsRpcHandlers` / `SessionPromptRpcHandlers` の永続化後イベントを `kernel.session.*` / `kernel.bot_home.attached` として新設。 | `kernel.turn.completed` の発行位置やスキーマを書き換える案: Step 3 で確定済みの `ObserverSystemService` および単体テスト（`KernelBootstrap` 単独起動）の挙動を壊す恐れがあるため見送り。 |
| 同期 EventBus と非同期テレメトリ／ジョブ永続化の順序保証 | `BackgroundJobEngine.trackTask(Future<void>)`・`drainTrackedTasks()` および `BackgroundJobPort.drainAllTrackedTasks()`（読み取り専用の全サービス横断バリア）を汎用提供し、`runPrompt` / `onTxRollback` / `BoardLearningHooks` がイベント発行直後に軽量リアクション（テレメトリ書込・ジョブ原子書込）のみ `await` し、重い LLM 内省は非同期継続。 | `SystemEventBus` を `Future` 非同期化する案: Step 3 の全 `SystemEventHandler` 同期契約と `Observer` テストを破壊するため見送り。逆に全く `await` しない案は `runPrompt` 直後の `SKILL.md` / `job_*.json` 参照が競合するため見送り。 |
| 共有軽量観測型の配置 | `TurnSyscallActivity`, `TrajectoryFrictionEvent`, `TrajectoryCollectorHook`, `TrajectoryAccumulator`（`toDistillInput` 撤去）を `agent_runtime/lib/src/session/turn_trajectory_collector.dart` に残留し、蒸留器 `TrajectoryDistiller` 群を `agent_growth` へ移設。 | `TrajectoryCollectorHook` まで `agent_growth` へ移設する案: `ActorSessionManager` のセッションフック装着や `agent_kanban` の `BoardLearningHooks` が `agent_growth` へ依存せざるを得なくなり `E3-6` に違反するため見送り。 |
| `ServiceHostRuntime` への `BackgroundJobPort` 配置 | `ServiceHostRuntime.jobScheduler` を `BackgroundJobPort get backgroundJobs` へ置換し、`_ScopedSystemServiceHost` で `ScopedBackgroundJobPort(serviceId)` を注入。 | `ServiceHostCore` に `backgroundJobs` を追加する案: `ObserverSystemService` / `SharedBoardSystemService` の既存最小権限モックすべてに不要な依存を増やすため見送り。 |
| `AcpServerConfig` のテスト注入互換 | Composition Root である `agent_acp` の `AcpServerConfig` に既存の `retrospectiveExecutor` / `retrospectiveIdleDelay` を維持し、ビルトイン `GrowthSystemService` 生成時にそのまま渡す。 | `AcpServerConfig` から即座に削除して全既存テストを `services: [GrowthSystemService(...)]` へ書き換えさせる案: 不要な既存テスト破壊が大きく、`agent_acp` は既に全ビルトインサービスを組み立てる Composition Root であるため互換維持を採用。 |

---

## 7. 未解決事項

- 目的・範囲・期待結果・維持条件に関する未解決事項（未決 B）は **0 件（なし）**。
- `REQ-01`〜`REQ-08` はすべて決定論的自動テスト・境界検査・AOT ビルド＆クリーン `PATH` 観測・コード／文書突合（`E1` / `E2` / `E3`、`EX` 不要）で確認可能であり、次工程 `PT-03`（`fm-dev-taskplanner`）へ即座に進める状態である。
