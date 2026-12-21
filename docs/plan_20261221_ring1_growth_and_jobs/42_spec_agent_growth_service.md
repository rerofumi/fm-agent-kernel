# 42. 分割仕様書 — `packages/agent_growth`（`GrowthSystemService`）・5 RPC・Composition Root（`REQ-03`, `REQ-04`）

- **親仕様書**: [40_specification.md](./40_specification.md)
- **対象要求**: `REQ-03`, `REQ-04`
- **設計項目 ID**: `D-2507`〜`D-2511`
- **基準ソース版**: Git `HEAD` `63c66d6`

---

## 1. 11 パッケージ目 `packages/agent_growth` と完全移設マップ（`REQ-03`）

D-2507: `packages/agent_growth` 新設・完全ファイル移設／コア残留／バレル／テスト追従マップ
- **パッケージ宣言（`packages/agent_growth/pubspec.yaml`）**:
  - `name: agent_growth`、`resolution: workspace`、`publish_to: none`、`environment: sdk: ^3.10.0`
  - **依存パッケージ（コアのみ・他 Ring 1 依存 0 件）**:
    - `agent_wire`
    - `agent_kernel`
    - `agent_domain`
    - `agent_drivers`
    - `agent_runtime`
    - `path`
  - `agent_kanban` / `agent_shared_board` / `agent_observer` / `agent_acp` / `agent_workbench` は一切依存しない。
- **完全移設マップ（元ファイル → 移設先）**:

| 元パッケージ・パス | 移設先（`packages/agent_growth/lib/src/...`） | 備考 |
| :--- | :--- | :--- |
| `agent_domain/lib/src/skill_maturity_evaluator.dart` | `domain/skill_maturity_evaluator.dart` | `minSuccessCount = 3`, `minSuccessRate = 0.75` 不変 |
| `agent_drivers/lib/src/skills/skill_mutation_driver.dart` | `drivers/skill_mutation_driver.dart` | `CasFileEditor`, `SkillFrontmatterCodec` は `package:agent_drivers/agent_drivers.dart` 経由で参照（export 済み確認済み） |
| `agent_drivers/lib/src/skills/skill_mutation_syscalls.dart` | `drivers/skill_mutation_syscalls.dart` | 7 内部成長 syscall（`CapRight.skillGrow`）定義不変 |
| `agent_drivers/lib/src/skills/skill_mutation_validator.dart` | `drivers/skill_mutation_validator.dart` | 300 行上限・frontmatter 偽造防止・ceiling 検証不変 |
| `agent_drivers/lib/src/skills/skill_memory_ops.dart` | `drivers/skill_memory_ops.dart` | 4,000 文字ジャーナル・`MEMORY.md` 統合不変 |
| `agent_drivers/lib/src/skills/skill_telemetry_updater.dart` | `drivers/skill_telemetry_updater.dart` | `SkillMaturityEvaluator` を `agent_growth` 内から参照 |
| `agent_drivers/lib/src/skills/growth_revert_driver.dart` | `drivers/growth_revert_driver.dart` | `BackgroundJobRecord` の `result['conflictedChangeId']`・`payload['personaId']` を `GrowthJobRecordCodec` 経由で読込し、`job.serviceId != 'growth'` は `EPERM: NOT_A_GROWTH_JOB` で Fail-Closed 拒否 |
| `agent_drivers/lib/src/skills/shared_skill_promoter.dart` | `drivers/shared_skill_promoter.dart` | `verified`/`core` 検証・`shared/skills/` 昇格・`[growth:shared]` コミット不変 |
| `agent_drivers/lib/src/jj/jj_workspace_ops.dart`（`retroWorkspaceName`, `retroWorkspaceRoot` 2 メソッドのみ） | `retro_workspace_naming.dart`（`RetroWorkspaceNaming`） | `JjWorkspaceOps.sanitizeIdToken` を再利用し、命名規則 `'ws-retro-<token>'` / `'<home>/.agent_os/ws/retro_<token>'` を 100% 維持 |
| `agent_runtime/lib/src/trajectory_distiller.dart`（蒸留器部分） | `distiller/trajectory_distiller.dart` | 3,200 tok 上限・`SecretRedactor`・`[Suspect Tentative Skill]`・`TrajectoryAccumulatorDistillExtension` |
| `agent_runtime/lib/src/retrospective_runner.dart` | `runner/retrospective_runner.dart` | `RetrospectiveJobExecutor`, `RetrospectiveRunResult`, `RetrospectiveRunner`（`CapRight.skillGrow` 隔離・`ws-retro-*` 隔離） |
| `agent_runtime/lib/src/growth/retro_vcs_integrator.dart` | `runner/retro_vcs_integrator.dart` | 2 段階非破壊 `jj rebase`・`conflict_pending`・`finally` クリーンアップ |
| `agent_runtime/lib/src/growth/retro_job_recovery_service.dart` | `runner/retro_job_recovery_service.dart` | `BackgroundJobRecoveryHook` 実装（二重統合防止・古い `ws-retro-*` 掃除・リトライ上限 `< 2`） |
| `agent_runtime/lib/src/growth/growth_status_inspector.dart` | `runner/growth_status_inspector.dart` | `GrowthEvent`, `GrowthTimelineEntry`, `GrowthTimelineSnapshot`, `GrowthStatusInspector`（`serviceId: 'growth'` フィルタ＆`'$normHomeKey::persona:$personaId'` 照合キーへ適合） |
| `agent_runtime/lib/src/background_job_scheduler.dart`（成長固有部分） | `growth_coordinator.dart`（`GrowthCoordinator`）＋`growth_job_models.dart` | 汎用キュー部分は `[D-2502]` の `BackgroundJobEngine` へ分離 |
| `agent_runtime/lib/src/prompts/agent_prompts.dart`（`retrospectiveInstruction` のみ） | `growth_prompts.dart`（`GrowthPrompts.retrospectiveInstruction`） | プロンプト本文は 1 文字も変更しない（Out of Scope 遵守） |
| `agent_acp/lib/src/server/growth_skills_rpc_handlers.dart`（成長 5 RPC） | `rpc/growth_rpc_handlers.dart`（`GrowthRpcHandlers`） | `_fm_agent_os/skills_list` のみ `agent_acp/lib/src/server/skills_rpc_handlers.dart` へコア残留 |

- **コア残留ファイル（絶対に移設しない・`growth` 非マウント時も完全動作）**:
  - `packages/agent_drivers/lib/src/skills/skill_directory_loader.dart`（`SkillDirectoryLoader`）
  - `packages/agent_drivers/lib/src/skills/skill_frontmatter_codec.dart`（`SkillFrontmatterCodec`）
  - `packages/agent_drivers/lib/src/skills/skill_read_syscalls.dart`（`SkillSyscallDriver`：`sys_skill_list` / `sys_skill_read`）
  - `packages/agent_drivers/lib/src/skills/bootstrap_commit_driver.dart`（`BootstrapCommitDriver`：`sys_persona_bootstrap_commit`）
  - `packages/agent_runtime/lib/src/skill_usage_tracker_hook.dart`（`SkillUsageTrackerHook` / `ActivatedSkillRecord`）
  - `packages/agent_runtime/lib/src/session/turn_trajectory_collector.dart`（`[D-2506]`）
  - `packages/agent_acp/lib/src/server/skills_rpc_handlers.dart`（`_fm_agent_os/skills_list`）
- **既存公開バレルの export 変更**:
  - `packages/agent_domain/lib/agent_domain.dart`: `src/skill_maturity_evaluator.dart` 削除。
  - `packages/agent_drivers/lib/skill_drivers.dart`: 7 成長ファイル export 削除（4 コアスキルファイルのみ残す）。
  - `packages/agent_runtime/lib/agent_runtime.dart`: `background_job_scheduler.dart`, `retrospective_runner.dart`, `trajectory_distiller.dart`, `growth/*.dart` 削除。代わりに `services/background_job_engine.dart`, `session/turn_trajectory_collector.dart` を export。
  - `packages/agent_growth/lib/agent_growth.dart`: `GrowthSystemService`, `GrowthCoordinator`, `GrowthJobTypes`, `GrowthJobResult`, `GrowthJobRecordCodec`, `GrowthPrompts`, `RetroWorkspaceNaming`, `SkillMaturityEvaluator`, 7 成長ドライバ、`TrajectoryDistiller` 群、`RetrospectiveRunner` 群、`GrowthStatusInspector` 群、`GrowthRpcHandlers` を公開。
- **既存テストの移設・追従一覧**:
  - **`packages/agent_growth/test/` へ移設**:
    - `packages/agent_drivers/test/growth_revert_and_promote_driver_test.dart` → `packages/agent_growth/test/`
    - `packages/agent_drivers/test/skill_mutation_validator_test.dart` → `packages/agent_growth/test/`
    - `packages/agent_runtime/test/retrospective_runner_and_maturity_test.dart` → `packages/agent_growth/test/`
    - `packages/agent_runtime/test/background_job_queue_and_distiller_test.dart` → `packages/agent_growth/test/`（汎用ストア／エンジン検証部分は `agent_drivers/test/` と `agent_runtime/test/background_job_engine_test.dart` へ分離維持）
  - **新規作成テストの配置（`E3-6` Check 4 整合）**:
    - `packages/agent_growth/test/growth_system_service_test.dart`: `GrowthSystemService` 単体・ライフサイクルテスト（`SystemEventBus.scopeFor('kanban')` 経由の `kanban.learning_confirmed` 契約テストを含む。`agent_growth/pubspec.yaml` には `dev_dependencies` を含め他 Ring 1 依存を一切追加しない）。
    - `packages/agent_acp/test/kanban_growth_eventbus_integration_test.dart`: Composition Root（`agent_acp`）上で実 `KanbanSystemService` と実 `GrowthSystemService` を結合する EventBus 結合テスト（`E3-6` Check 4 が Ring 1 `pubspec.yaml` 全体から他 Ring 1 記載を禁止しているため `packages/agent_acp/test/` へ配置）。
  - **既存パッケージ側で追従編集**:
    - `packages/agent_domain/test/domain_contracts_test.dart`（`SkillMaturityEvaluator` ケースを `agent_growth/test/` へ移設）
    - `packages/agent_drivers/test/jj_lock_registry_and_workspace_naming_test.dart`（`retroWorkspace*` ケースを `agent_growth/test/` へ移設）
    - `packages/agent_drivers/test/five_tier_skills_and_snapshot_test.dart`（成長ドライバ依存があれば分離）
    - `packages/agent_drivers/test/exec_and_mem_pagein_splits_test.dart`（L258〜298 の `SkillMutationValidator` テストケースを除去し、`packages/agent_growth/test/skill_mutation_validator_test.dart` へ移設、`SessionSnapshotRedactor` 等は残留）
    - `packages/agent_runtime/test/shared_board_and_growth_status_test.dart`（`growth_status` ケースを `agent_growth/test/growth_status_inspector_test.dart` へ分離）
    - `packages/agent_runtime/test/reasoning_effort_runtime_integration_test.dart`（`BackgroundJobScheduler` 引数置換に加え、L635〜699 の `RetrospectiveRunner` `preferredReasoningEffort` テストケースを除去し、`packages/agent_growth/test/retrospective_runner_and_maturity_test.dart` へ移設）
    - `packages/agent_runtime/test/{actor_session_and_resume,actor_session_chat_reset,group_chat_and_rebind,group_chat_image_and_mixed_vision,image_mem_pagein_reprojection,runtime_execution_splits}_test.dart`（`BackgroundJobScheduler` 引数を `SystemEventBus` / `BackgroundJobEngine` へ置換）
    - `packages/agent_kanban/test/{board_card_dependencies,board_dispatch_and_ready_recovery,board_persistence_and_restore,board_step_limit_resume_and_auto_review,kanban_reasoning_effort,kanban_system_event_bus,kanban_system_service_lifecycle,persona_syscalls_and_event_bus,task_bound_turn_runner,two_tier_quota_and_uncached_tokens}_test.dart`（`jobScheduler` 引数撤去、`onLearningEvent` 検証へ更新）
    - `packages/agent_acp/test/{acp_profiles_skills_and_actor_server,acp_renewal_rpc}_test.dart`（`import 'package:agent_growth/agent_growth.dart';` 追加）
    - `packages/agent_acp/test/{observer_integration_test,no_kanban_mount_and_mock_service_test}.dart`（既定フルマウント／`enableKanban: false` 期待値へ `'growth'` を追従）

---

## 2. `GrowthSystemService` と `GrowthCoordinator` 設計（`REQ-03`, `REQ-04`）

D-2508: `GrowthSystemService` Manifest 宣言とライフサイクル契約
- **配置**: `packages/agent_growth/lib/src/growth_system_service.dart`
- **単一ソース `ServiceManifest`（`kManifest`）**:
  - `serviceId: 'growth'`
  - `version: '1.0.0'`
  - `displayName: 'Autonomous Growth & Retrospective'`
  - `description: 'Background trajectory distillation, isolated ws-retro retrospective learning, skill telemetry/maturity promotion, revert, and shared skill governance.'`
  - `whenToUse: 'Not exposed to LLM agents (hidden background service driven by SystemEventBus, BackgroundJobPort, and ACP governance RPCs).'`
  - **`commands: const <ServiceCommandSpec>[]`**（LLM 公開コマンド **0 件**・`direct = 0`, `discoverable = 0`, `hidden = 0` → `ServiceRegistry.buildDirectToolSchemas` および `buildServiceIndexBlock` への寄与 **0**、Segment 0 推定トークン増分 **`0`**）
  - `ownedSessionKeyPrefixes: const <String>{'retro:'}`（既存 `retro:<jobId>` コンテキスト予約と整合）
  - `ownedWorkspacePrefixes: const <String>{'ws-retro-'}`（`kanban` の `'ws-card-'` と非衝突）
  - `botHomeReadOnlySubpaths: const <String>[]`（既存 `/skills` 保護はコア `VfsAclPolicyBuilder` が担当）
  - `botHomeWritableExceptions: const <String>[]`
  - `usesServiceMaxStepsForOwnedWorkspaces: false`
  - `rpcMethods`:
    ```dart
    static const Set<String> kRpcMethods = <String>{
      AcpMethods.reflect,            // '_fm_agent_os/reflect'
      AcpMethods.growthStatus,       // '_fm_agent_os/growth_status'
      AcpMethods.growthTimeline,     // '_fm_agent_os/growth_timeline'
      AcpMethods.growthRevert,       // '_fm_agent_os/growth_revert'
      AcpMethods.skillPromoteShared, // '_fm_agent_os/skill_promote_shared'
    };
    ```
  - `rpcNotifications: const <String>{AcpNotifications.growthEvent}`（`'_fm_agent_os/growth_event'`）
- **コンストラクタ（本番＆テスト注入両対応）**:
  ```dart
  GrowthSystemService({
    RetrospectiveJobExecutor? executor,
    TrajectoryDistiller distiller = const TrajectoryDistiller(),
    Duration retrospectiveIdleDelay = const Duration(minutes: 3),
    ModelPolicy? modelPolicy,
    String? startupModel,
    String? startupFallbackModel,
    String? localOllamaBaseUrl,
    String? ollamaCloudBaseUrl,
    String? openRouterBaseUrl,
    String? openAiBaseUrl,
    String? geminiBaseUrl,
    String? nousPortalBaseUrl,
    String? openAiCompatBaseUrl,
    String? jjExecutable,
    SecretRedactor? redactor,
    DateTime Function()? clock,
  })
  ```
- **最小権限マウント `mountWith(...)` および `onMount(SystemServiceHost host)`**:
  - 必要ファサード：`ServiceHostCore` + `ServiceHostWorkspace` + `ServiceHostRuntime`（`ServiceHostExtensions` は不使用）。
  - 単体テスト向けに狭小エントリ `mountWith({required ServiceHostCore core, required ServiceHostWorkspace workspace, required ServiceHostRuntime runtime})` を公開し、`onMount(SystemServiceHost host)` は `mountWith(core: host, workspace: host, runtime: host)` へ委譲する。
  - マウント時の処理（同期）：
    1. `RetrospectiveJobExecutor` が未注入なら `RetrospectiveRunner(...)` を生成（`workspace.repoLockRegistry`, `runtime.providerQueue`, 7 プロバイダ URL 等を接続）。
    2. `GrowthCoordinator` を生成し、`runtime.backgroundJobs` へ 2 種のハンドラ（`GrowthJobTypes.retrospective`, `GrowthJobTypes.memoryConsolidate`）と `RetroJobRecoveryService.recoverRecord` リカバリフックを登録する。
    3. `core.eventBus` へ以下 6 トピックを購読登録する：
       - `'kernel.session.prompt_started'`
       - `'kernel.session.turn_settled'`
       - `'kernel.session.evicted'`
       - `'kernel.session.rollback_completed'`
       - `'kernel.session.persona_bootstrapped'`
       - `'kanban.learning_confirmed'`
    4. 学習完了時の `onSkillsLearned` コールバックを `runtime.actorManager.applyLearnedSkillsToActiveSessions(...)` へ接続する。
    5. `onGrowthEvent` コールバックを `core.sendNotification(AcpNotifications.growthEvent, event.toJson())`（`_disposed || core.isDisposed` ガード付き）へ接続する。
- **その他 `SystemService` ライフサイクルメソッド**:
  - `registerRpcRoutes(ServiceRpcRegistrar registrar)`: `GrowthRpcHandlers` を通じて 5 RPC を登録。
  - `resolveSessionPolicy`: `null`（通常／カンバンセッションのポリシーに干渉しない）。
  - `contributeToSession`: `ServiceSessionContribution.empty`（Segment 0 へのプロンプト・ツール・権限・VFS 追加 0 件）。
  - `contributeStatus({ManagedActorSession? session})`: ロックフリー・インメモリコンパクト要約を `{'serviceStatus': {'growth': {'inFlightJobCount': ..., 'activeIdleTimersCount': ..., 'pendingBuffersCount': ..., 'retrospectiveIdleDelaySeconds': ...}}}` で返す。
  - `hasActiveBotHomeJobs(String previousAgentHomeDir, {String? activeWorkspaceCwd})`:
    - `coordinator.hasActiveJobsForBotHome(previousAgentHomeDir)` を返す（当該 Bot Home に `growth` の `inFlight` またはディスク上の `pending` / `running` ジョブが存在すれば `true` → `workspace_switch` が `ECONFLICT: BOT_JOBS_ACTIVE` で Fail-Closed 拒否）。
  - `onBeforeWorkspaceSwitch(...)`: `null`（ブロックは `hasActiveBotHomeJobs` に集約）。
  - `dispose()`: 冪等。
    1. `_disposed = true`。
    2. 登録済み全 `SystemEventSubscription` を `cancel()`。
    3. `await coordinator.dispose()`（インメモリバッファ破棄＋`await runtime.backgroundJobs.dispose()` により、`BackgroundJobPort.dispose()` 契約で自サービススコープのタイマー停止・自サービス追跡タスク `drainTrackedTasks()`・実行中ジョブ中断＆`pending` 原子巻き戻しを型安全に実行）。

D-2509: `GrowthCoordinator`（自律成長ロジックの完全継承）
- **配置**: `packages/agent_growth/lib/src/growth_coordinator.dart`、`growth_job_models.dart`
- **ジョブ種別と汎用レコード変換（`growth_job_models.dart`）**:
  - `abstract final class GrowthJobTypes`: `retrospective = 'retrospective'`, `memoryConsolidate = 'memory_consolidate'`, `telemetryOnly = 'telemetry_only'`。
  - `class GrowthJobResult`: 旧 `BackgroundJobResult` と同一の 9 フィールド（`action`, `mutatedSkills`, `journalAppended`, `integratedChangeId`, `conflictedChangeId`, `conflictedCommitId`, `conflictedFiles`, `noopReason`, `errorMessage`）＋ `fromJson` / `toJson`。
  - `abstract final class GrowthJobRecordCodec`:
    - 汎用 `BackgroundJobRecord` の `payload` から `personaId`, `originSessionId`, `originTurnRange`, `triggerReason`, `trajectory` を型安全に読み書きする（`scopeKey = 'persona:$personaId'`）。
    - **`toWireCompatJson(BackgroundJobRecord record)`**: `_fm_agent_os/growth_timeline` の `conflictPendingJobs` 向けに、`jobId`, `serviceId`, `jobType`, `kind`（=`jobType`）, `scopeKey`, `status`, `agentHomeDir`, `personaId`, `originSessionId`, `originTurnRange`, `triggerReason`, `createdAtUtc`, `updatedAtUtc`, `recoveryAttempts`, `trajectory`, `result` をトップレベルへ展開した JSON を生成し、CLI `ContextInspectFormatter.formatGrowthTimeline` および Web Workbench JS の既存契約と **100% ワイヤ互換**を保つ。
- **イベント購読リアクションと既存仕様 100% 維持**:
  1. `kernel.session.prompt_started`: `jobPort.cancelIdleTimer(sessionId)`（連続ターンを 1 バッファへ統合）。
  2. `kernel.session.turn_settled`: `jobPort.trackTask(_handleTurnSettled(event.payload))`:
     - Mode A（`agentHomeDir == null || isEmpty`）または `_disposed` なら即リターン（ファイル作成・テレメトリ書込 0）。
     - `_lastTurnSkillsBySession[sessionId]` 更新。
     - `activatedSkills.isNotEmpty && !suspended` なら `SkillTelemetryUpdater.recordRunOutcome(...)` を実行（`tentative -> verified` 自動昇格 `minSuccessCount == 3`, `minSuccessRate == 0.75`、昇格時は `kind: 'skill_promoted'` の `GrowthEvent` 発出）。
     - `suspended == true` なら内省保留。
     - `isChitchatTurn(toolCallsExecuted:, mutatingOrExecCount:, frictionEventCount:)` が `true` なら内省スキップ。
     - 実質ターンは `_pendingBuffers[sessionId]`（`TrajectoryAccumulator`）へ蓄積し、`jobPort.scheduleIdleTimer(timerKey: sessionId, delay: retrospectiveIdleDelay, metadata: {'agentHomeDir': ..., 'personaId': ...}, onElapsed: () => _flushPendingBuffer(sessionId, triggerReason: 'idle_after_task'))` を登録。
  3. `kernel.session.evicted`: `jobPort.cancelIdleTimer(sessionId)` のうえ、バッファが残っていれば `jobPort.trackTask(_flushPendingBuffer(sessionId, triggerReason: 'session_evicted'))`。
  4. `kernel.session.rollback_completed`: `jobPort.cancelIdleTimer(sessionId)` のうえ `jobPort.trackTask(_handleRollback(event.payload))`：
     - 活性化スキルのロールバック補正（`rollbackCorrection: true`）。
     - `tentative` スキルを `[Suspect Tentative Skill]` にマークし、`ROLLBACK_REWORK` 摩擦を追加して即時蒸留＆`jobPort.enqueue(...)`（ゼロ遅延）。
  5. `kernel.session.persona_bootstrapped`: `onGrowthEvent?.call(GrowthEvent(..., kind: 'persona_bootstrapped', jobId: 'bootstrap_$sessionId', contextId: contextId, runPhase: 'task'))` を同期送出。
  6. `kanban.learning_confirmed`: `jobPort.trackTask(_handleKanbanLearningConfirmed(event.payload))`：
     - `activatedSkills.isNotEmpty` なら `SkillTelemetryUpdater` で成功／リワーク実績を記録。
     - `isRework || activatedSkills.isNotEmpty || editedFiles.isNotEmpty || frictionEvents.isNotEmpty || hasImplementerHistory` なら、既存 `BoardLearningHooks` と同一ロジックで `CARD_REWORK_REQUESTED` 摩擦・`[Suspect Tentative Skill: <name>]`・`Card <id>: <title>\nAcceptance Criteria: ...` を構築し、`TrajectoryDistiller.distill(...)`（`<= 3200` tok + `SecretRedactor`）→ `jobPort.enqueue(jobType: 'retrospective', scopeKey: 'persona:$personaId', payload: ..., wait: false)` を実行する。
- **ジョブ実行ハンドラ（`BackgroundJobHandler` として `jobPort` へ登録）**:
  - `job_started` の `GrowthEvent` を送出 → `executor.runJob(runningRecord, cancelToken: cancelToken)` を実行 → `BackgroundJobExecutionResult` を返却し、`onPersisted` コールバック内で：
    - `completed` かつ `(learnedSkillManifests.isNotEmpty || journalAppended)`: `onSkillsLearned(agentHomeDir, personaId, learnedSkillManifests, growthNotice: notice)` を呼び出し（アクティブセッションの実行中ターンでは `markPendingContextUpdates` で KV キャッシュ保護、アイドル時は `applyLiveLearnedSkill` 反映）、続いて `skill_created` / `skill_patched` / `skill_consolidated` / `journal_appended` の `GrowthEvent` を送出。
    - `conflictPending` / `noop` / `failed`: それぞれ既存と同一フィールドの `GrowthEvent` を送出。
- **起動時クラッシュ復旧フック（`RetroJobRecoveryService` → `BackgroundJobRecoveryHook`）**:
  - `job.status == BackgroundJobStatus.pending`: `BackgroundJobRecoveryDecision.requeue(job)`。
  - `job.status == BackgroundJobStatus.running`:
    - Bot Home `jj` ログから `description(substring:"job: ${job.jobId}")`（または既存 `result['integratedChangeId']`）を検索。
    - 統合済みなら古い `ws-retro-<jobId>` を削除（チェンジは abandon しない）し、`status: completed` で `finalize`（二重統合防止）。
    - 未統合なら古い `ws-retro-<jobId>` を削除＋一時チェンジを abandon し、`recoveryAttempts < 2` なら `recoveryAttempts + 1` & `status: pending` で `requeue`、`>= 2` なら `status: failed` で `finalize`。
- **共有 `BackgroundJobStore` 共存時の所有権隔離と `runningJobIdsSnapshot()` キー整合（`GrowthStatusInspector` / `GrowthRevertDriver`）**:
  1. `GrowthStatusInspector.growthTimeline` および `inspectGrowthStatus` は、必ず `store.listAll(serviceId: 'growth', ...)`（または `BackgroundJobPort.listJobs(...)`）で `'growth'` 所有ジョブのみを対象とし、他 Ring 1 サービス（例: テスト用 `mock_worker`）のジョブが同一 `.agent_os/jobs/` に共存していても読込エラー・汚染を起こさない。
  2. `GrowthStatusInspector.inspectGrowthStatus` の `runningJobIdsByHomePersona` 照合キーは `BackgroundJobPort.runningJobIdsSnapshot()` の契約形式（`'$canonicalHome::$scopeKey'`）に合わせ、**`'$normHomeKey::persona:$personaId'`** で照合する（大文字小文字フォールバック比較も同形式を維持）。これにより内省実行中の `isReflecting: true` および `activeRunningJobId` が正確に返却される。
  3. `GrowthRevertDriver._discardConflictPendingJobLocked` は `jobStore.load(jobId)` 後に `job.serviceId != 'growth'` を検出した場合、ファイルを一切改変せず `SyscallError(code: SyscallErrorCode.eperm, reason: 'NOT_A_GROWTH_JOB', message: 'Job "$jobId" belongs to service "${job.serviceId}", not "growth".', recoverable: false)` で Fail-Closed 拒否する。

---

## 3. 成長 5 RPC・コア `skills_list`・Composition Root・互換性（`REQ-04`）

D-2510: 成長 5 RPC（`GrowthRpcHandlers`）・`skills_list` コア残留・CLI / Web Workbench 互換・非マウント時 Fail-Closed
- **Ring 1 `GrowthRpcHandlers`（`packages/agent_growth/lib/src/rpc/growth_rpc_handlers.dart`）が登録する 5 RPC**:
  1. `_fm_agent_os/reflect`: ライブ `sessionId` 指定およびオフライン `personaId` 指定（`wait` 既定 `true`）、Mode A 拒否（`REFLECT_REQUIRES_BOT_MODE`）、未知ペルソナ拒否（`PERSONA_NOT_FOUND`）、レスポンス 12 キー（`workspaceCleanedUp` 含む）を 100% 維持。
  2. `_fm_agent_os/growth_status`: `recentJobLimit` / `limit`（1..200、既定 30）、`serviceId: 'growth'` フィルタ済みかつ `'$normHomeKey::persona:$personaId'` キー照合によるロックフリーリアルタイム状態（`personas`［`isReflecting`, `activeRunningJobId`, `pendingBuffer`, `idleTimer`, `lastCompletedOrTerminalJob`］、`recentJobs`［`retroWorkspaceName`, `retroWorkspaceExists` 含む］）を 100% 維持。
  3. `_fm_agent_os/growth_timeline`: `[growth:*]` / `[genesis:*]` コミット履歴、`serviceId: 'growth'` フィルタ済みの `conflictPendingJobs`（`GrowthJobRecordCodec.toWireCompatJson` 形式）、`sharedSkillProposals` を 100% 維持。
  4. `_fm_agent_os/growth_revert`: `GrowthRevertDriver.revert`（2 段階 `jj revert --onto`、`[genesis:*]` 拒否 `EPERM: NOT_A_GROWTH_COMMIT`、`conflict_pending` 破棄［他サービス所有ジョブは `EPERM: NOT_A_GROWTH_JOB` で非破壊拒否］、`jj op restore` 不使用）→ `runtime.actorManager.reloadActiveSessionsForBotHome` → `growth_reverted` 通知を 100% 維持。
  5. `_fm_agent_os/skill_promote_shared`: `SharedSkillPromoter.promoteShared`（`verified`/`core` 検証、`shared/skills/` 昇格、`[growth:shared]` コミット）→ `runtime.actorManager.reloadActiveSessionsForBotHome(..., personaId: 'shared')` → `skill_promoted_shared` 通知を 100% 維持。
  - **パラメータ解析＆エラー変換**: `agent_wire` の `WireJsonParamsReader.jsonRpc` を使用し、既存の `-32602`（`EINVAL` / `ENOENT` マッピング）および `-32000`（`EPERM` / `ECONFLICT` / `EIO`）のエラーコード・`data: err.toJson()` 契約を完全維持する。
- **コア常設残留 RPC（`packages/agent_acp/lib/src/server/skills_rpc_handlers.dart`）**:
  - `_fm_agent_os/skills_list` のみを `ContextGrowthRpcHandlers`（コア RPC モジュール）に残す。`PersonaInspectionService` のみを使用するため、`growth` 非マウント時（`--profile core`, `--profile coding`, `--disable-service growth`）でも 100% 正常応答する。
- **AcpServer フル構成 60 RPC ルート不変**:
  - コアから成長 5 RPC を撤去し、`GrowthSystemService` から同一 5 RPC を登録するため、`--profile full` 時の登録 RPC 総数は **60 ルート不変**。
- **非マウント時 Fail-Closed ＆ 裏側推論ゼロ**:
  - `growth` がマウントされていない場合、成長 5 RPC は `AcpRpcRouter` 未登録のためすべて JSON-RPC **`-32601 Method not found`** を返す。
  - `SystemEventBus` に `growth` 購読者が存在せず、`BackgroundJobEngine` に `growth` ハンドラが存在しないため、通常ターン完了・`/rollback`・カンバン遷移・Bot Home 再起動のいずれでも **裏側 LLM 呼出 0 回・`ws-retro-*` 作成 0 件・`SKILL.md` テレメトリ書込 0 件**が構造的に保証される。
- **CLI および Pure-Wire Web Workbench 互換**:
  - CLI（`acp_cli_runner.dart` / `cli_vcs_and_growth_commands.dart` / `context_inspect_formatter.dart`）は `AcpMethods.*` と `AcpNotifications.growthEvent` 経由のワイヤ通信のみのため、`growth` マウント時は `/growth`・`/reflect`・`[Growth]` 通知表示が変更なしで 100% 互換動作し、非マウント時は `-32601` エラーを安全表示する。
  - Pure-Wire `agent_workbench`（`agent_wire` のみ依存）は、実コード確認済みのとおり `BridgePersonaGrowthRpcClient.getGrowthTimeline()` が `WireJsonRpcErrorCodes.methodNotFound` (`-32601`) を捕捉して空スナップショットへフォールバック済みのため、`growth` 非マウント時でも `/api/state` がエラーなく正常成立する。マウント時は `/api/growth/{timeline,status,revert,reflect}` および `/api/skills/promote` が 100% 互換動作する。

D-2511: `AcpServer` / `AcpRuntimeContainer` / `AcpServerConfig` Composition Root 配線とテスト注入互換
- **`packages/agent_acp/pubspec.yaml`**: `agent_growth:` 依存を追加（他 3 Ring 1 パッケージと並列）。
- **`packages/agent_acp/lib/src/server/acp_runtime_container.dart`**:
  - `RetrospectiveRunner` と `BackgroundJobScheduler` の生成を**完全撤去**する。
  - 代わりに単一の汎用 **`BackgroundJobEngine backgroundJobEngine = BackgroundJobEngine(clock: config.clock)`** を生成・所有し、`ActorSessionManager` へ `eventBus: eventBus`, `backgroundJobEngine: backgroundJobEngine` を渡す。
  - `dispose()` の順序：`groupChatOrchestrator.dispose()` → `personaManagementService.dispose()` → `backgroundJobEngine.dispose()` → `disposeSessions()` → `actorManager.dispose()` → `modelCatalogService.close()` → `eventBus.dispose()`。
- **`packages/agent_acp/lib/src/server/acp_rpc_params.dart`（`AcpServerConfig`）**:
  - 既存の `Duration retrospectiveIdleDelay = const Duration(minutes: 3)` と `RetrospectiveJobExecutor? retrospectiveExecutor`（`package:agent_growth/agent_growth.dart` から import）を互換維持する。
  - 任意注入として `BackgroundJobEngine? backgroundJobEngine` も追加可能（省略時は `AcpRuntimeContainer` が生成）。
- **`packages/agent_acp/lib/src/acp_server.dart`**:
  - ビルトイン `'growth'` 生成ヘルパ `_createBuiltinGrowthService(AcpServerConfig config)`:
    ```dart
    GrowthSystemService(
      executor: config.retrospectiveExecutor,
      retrospectiveIdleDelay: config.retrospectiveIdleDelay,
      modelPolicy: config.modelPolicy,
      startupModel: config.startupModel,
      startupFallbackModel: config.startupFallbackModel,
      localOllamaBaseUrl: config.localOllamaBaseUrl,
      ollamaCloudBaseUrl: config.ollamaCloudBaseUrl,
      openRouterBaseUrl: config.openRouterBaseUrl,
      openAiBaseUrl: config.openAiBaseUrl,
      geminiBaseUrl: config.geminiBaseUrl,
      nousPortalBaseUrl: config.nousPortalBaseUrl,
      openAiCompatBaseUrl: config.openAiCompatBaseUrl,
      jjExecutable: config.jjExecutable,
      clock: config.clock,
    )
    ```
  - サービス解決順序（`services != null` ＞ `enabledServiceIds != null` ＞ 既定フル 4 サービス）に `if (ids.contains('growth')) _createBuiltinGrowthService(config)` を組み込む。
- **`packages/agent_acp/lib/src/server/session_process_rpc_handlers.dart` ＆ `workspace_rpc_handlers.dart`**:
  - `_fm_agent_os/status`（デーモン全体）は `host.backgroundJobEngine.statusCountsForAgentHome(home)` を合算してトップレベル `backgroundJobs` を維持し、同時に `_mergeServiceStatus(host.mountedServices)` により `growth` マウント時は `serviceStatus.growth` も併せて返却する。
  - `workspace_switch` の Bot Home デタッチ検査は `service.hasActiveBotHomeJobs(...)` ＋ `host.groupChatOrchestrator.isDiscussionActive(...)` ＋ `host.backgroundJobEngine.hasActiveJobsForAgentHome(previousHome)` を用いる（旧 `host.jobScheduler` 参照を撤去）。

---

## 4. 失敗時および状態失効後の振る舞い（`REQ-03`, `REQ-04`）

| 異常・失効ケース | 仕様上の振る舞い |
| :--- | :--- |
| 内省中の競合検出（本流への並行編集） | 2 段階非破壊 `jj rebase` 検査で検出し、本流 `@` を一切汚さず `status: conflict_pending` として `conflictedChangeId` / `conflictedFiles` を保存し `GrowthEvent(kind: 'conflict_pending')` を通知。`ws-retro-<jobId>` は `finally` で確実に削除する。 |
| 内省 LLM が成長 syscall を 0 回で終了 | 既存どおり 1 回だけリマインダターンを送り、なお変更なしなら `status: noop` で正常終了し `ws-retro-<jobId>` を削除する。 |
| `growth_revert` で `[genesis:*]`／非 `[growth:*]` コミットまたは他サービス所有ジョブを指定 | 非 `[growth:*]` コミットは `EPERM: NOT_A_GROWTH_COMMIT`、他サービス所有ジョブ（`job.serviceId != 'growth'`）はファイル非改変のまま `EPERM: NOT_A_GROWTH_JOB` で拒否（`-32000`）。ステージング競合時は `jj abandon` して本流 `@` と並行 `ws-card-*` を無傷保持し `ECONFLICT: GROWTH_REVERT_CONFLICT` を返す。 |
| `skill_promote_shared` で `tentative` スキルを指定 | 既存どおり `EPERM` / `EINVAL` で拒否し `shared/skills/` を変更しない。 |
| アクティブセッション実行中ターン最中のスキル学習／リバート | `session.isPromptActive == true` のセッションには `markPendingContextUpdates(growthNotice: ...)` のみ行い、ターン途中の Segment 0 書換（KV キャッシュ破壊）を防ぐ。 |
| `GrowthSystemService.dispose()` 後の遅延イベント／RPC 到着 | `_disposed` ガードにより新規通知・ジョブ投入を一切抑止する。実行中内省は `cancelToken` で中断され `ws-retro-*` 掃除後に `status: pending` へ巻き戻る。 |
| `growth` 非マウント時の成長 5 RPC 呼出 | `AcpRpcRouter` が即座に JSON-RPC `-32601 Method not found` を返却（副作用 0）。 |

---

## 5. `REQ-03`・`REQ-04` の具体的な確認手順

| 対象 REQ | 確認コマンド / 箇所 | 観測すべき期待結果 | 証跡区分 |
| :--- | :--- | :--- | :---: |
| `REQ-03` | `dart test packages/agent_growth/test packages/agent_acp/test/kanban_growth_eventbus_integration_test.dart` | ① 蒸留（3,200 tok・秘密マスク・chitchat 除外・`suspended` 保留・Mode A 非干渉・アイドル遅延・`onPromptStarted` キャンセル・`evicted` 即時フラッシュ）、② `ws-retro-*` 隔離・`CapRight.skillGrow` 隔離・`conflict_pending`・`finally` 掃除・クラッシュ復旧（二重統合防止＆リトライ上限 `< 2`）、③ テレメトリ＆`tentative -> verified` 自動昇格・`/rollback` ゼロ遅延＆`[Suspect Tentative Skill]`、④ `growth_revert`（他サービス所有ジョブの `EPERM: NOT_A_GROWTH_JOB` 非破壊拒否含む）・`SharedSkillPromoter`、⑤ `GrowthStatusInspector` の他サービスジョブ共存時 `serviceId: 'growth'` 隔離および内省実行中 `isReflecting == true` / `activeRunningJobId`（`'$normHomeKey::persona:$personaId'` 照合）検証、⑥ `GrowthSystemService` ライフサイクル（`hidden` 0 コマンド・`hasActiveBotHomeJobs`・アクティブセッション反映・`BackgroundJobPort.dispose()` 呼び出し・`scopeFor('kanban')` 契約）、⑦ Composition Root での実 `KanbanSystemService` ⇄ 実 `GrowthSystemService` 結合が全件 pass。 | `E1` |
| `REQ-03` | 配置照合（`packages/agent_growth/pubspec.yaml`, コア 4 パッケージバレル） | 移設 16 モジュールが `packages/agent_growth` に集約され、基本スキル 5 モジュールがコア残留し、`agent_growth` の他 Ring 1 依存が 0 件であること。 | `E3` |
| `REQ-04` | `dart test packages/agent_acp/test/growth_service_integration_test.dart packages/agent_acp/test/acp_profiles_skills_and_actor_server_test.dart packages/agent_acp/test/acp_renewal_rpc_test.dart packages/agent_acp/test/acp_workbench_rpc_test.dart packages/agent_acp/test/cli_foundation_fixes_and_rpc_test.dart` | ① フル構成 60 RPC 登録・成長 5 RPC および `growth_event`（`persona_bootstrapped` 含む）互換、② `growth` 非マウント時の成長 5 RPC すべて `-32601`、③ `_fm_agent_os/skills_list` の非マウント時正常応答、④ 非マウント時の裏側 LLM 呼出 0 回・`ws-retro-*` 0 件・テレメトリ書込 0 件、⑤ `workspace_switch` の `ECONFLICT: BOT_JOBS_ACTIVE`、⑥ CLI `/growth` `/reflect` が全件 pass。 | `E1` |
| `REQ-04` | `dart test packages/agent_workbench/test` | マウント時の全成長ルート互換に加え、mock デーモンが成長 5 RPC に `-32601` を返す構成で `/api/state` がエラーなく正常取得できること。 | `E1` |
| `REQ-04` | ビルド済み `build/agent_os_daemon.exe` 実起動観測 | `--disable-service growth` で `_fm_agent_os/growth_status` 等が `-32601`、`_fm_agent_os/skills_list` が成功、既定起動で `_fm_agent_os/growth_timeline` が成功すること。 | `E2` |
