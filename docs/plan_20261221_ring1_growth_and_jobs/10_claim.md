# 10. 当初の要望・背景・課題（10_claim.md）

- **プラン**: `docs/plan_20261221_ring1_growth_and_jobs/`
- **プロセス区分**: `Full`（11 パッケージ目の新規ワークスペースパッケージ `packages/agent_growth` 追加、汎用バックグラウンドジョブ実行ポート・永続記述子への契約刷新、`agent_kanban`〜`agent_growth` 間の `SystemEventBus` 疎結合化、成長 5 RPC の Ring 1 移設、および CLI プロファイル拡張を伴うため）
- **参照ロードマップ**: [04_ring1_development_steps.md](../plan_20261220_ring1_service_architect/04_ring1_development_steps.md) §1, §5（Step 4）、[03_ring1_inprocess_design_and_operations.md](../plan_20261220_ring1_service_architect/03_ring1_inprocess_design_and_operations.md)、[docs/service_architect.md](../service_architect.md)
- **基準ソース版**: Git `HEAD` `63c66d6`（Step 3 完了時点・10 パッケージ・コア固定 45 syscall［`kAcpSyscallCatalog` 44］・AcpServer 60 RPC ルート）

---

## 1. 背景と当初の要望

### 1.1 利用者の依頼内容

Step 1（Ring 0 汎用 IPC ＋ `agent_kanban` 完全移行）、Step 2（`agent_shared_board` 分離 ＋ 4 狭小ファサード ＋ マルチサービス CLI プロファイル ＋ `E3-6` 相互 import ゼロ）、および Step 3（`SystemEventBus` Plane 3 ＋ `agent_observer` `hidden` サービス ＋ 実 LLM 露出計測）が完了し、10 パッケージ構成・コア固定 45 syscall・AcpServer 60 RPC が確立されている。

本プラン（**Step 4**）では、ロードマップ最終ステップとして以下を達成し、コアの純粋化と既存大型機能の Ring 1 整理を完結させることを目的とする（[04_ring1_development_steps.md](../plan_20261220_ring1_service_architect/04_ring1_development_steps.md) §5）：

1. **`Growth`（自律成長・事後内省）の Ring 1 サービス化（`packages/agent_growth`）**:
   - 現在コア層（`agent_domain`, `agent_drivers`, `agent_runtime`, `agent_acp`）に分散・密結合している自律成長機能（軌跡蒸留 `TrajectoryDistiller`、隔離 `ws-retro-*` 上の事後内省 `RetrospectiveRunner` / `RetroVcsIntegrator` / `RetroJobRecoveryService`、スキル生成・更新 `SkillMutationDriver` 群、非 LLM スキルテレメトリ＆成熟度評価 `SkillTelemetryUpdater` / `SkillMaturityEvaluator`、安全リバート `GrowthRevertDriver`、共有スキル昇格 `SharedSkillPromoter`、状態検査 `GrowthStatusInspector`、および成長系 RPC・通知）を、11 パッケージ目の独立 Ring 1 サービス **`packages/agent_growth`（`serviceId: 'growth'`）** へ分離する。
   - `agent_kanban`（`BoardLearningHooks` / `BoardCoordinator` / `KanbanSystemService`）が `BackgroundJobScheduler` を直接呼んでいた結合を廃止し、Step 3 で導入した **`SystemEventBus`（Plane 3）** 経由のイベント購読による完全疎結合へ切り替える。
   - `--profile coding` や `--disable-service growth` により、**「バックグラウンド内省・裏側の LLM 推論を一切動かさない軽量エージェント構成」** を 1-exe のまま選択できるようにする。
2. **永続バックグラウンドジョブ実行ポートの汎用化**:
   - 現行 `BackgroundJobKind`（`retrospective` / `memory_consolidate` / `telemetry_only` の 3 種固定 enum）および `BackgroundJobScheduler` の成長専用ハードコードを解消し、汎用ジョブ記述子・永続キュー・起動時クラッシュ復旧・スコープ単位直列化・アイドル遅延トリガを任意の Ring 1 サービスから利用できる共通基盤に整理する。
3. **Ring 0 無変更・1-exe 配布・既存自律成長仕様の 100% 互換維持**:
   - **Ring 0（`packages/agent_kernel/`）差分 0 行・コア固定 45 syscall 不変**を維持し、既存の自律成長仕様（`CapRight.skillGrow` 隔離、`ws-retro-*` 隔離、`conflict_pending` 安全保留、`growth_revert`、`SkillsLearnedCallback` によるアクティブセッション反映、chitchat 除外、アイドル遅延トリガ、永続ジョブ復旧、外部 RPC、CLI `/growth`・`/reflect`、Pure-Wire Web Workbench 互換）を一切劣化させずに分離する。

---

## 2. 対象者・利用場面

| 対象者 | 主な利用場面 |
| :--- | :--- |
| **CLI / デーモン運用者・個人開発者** | 1 本の `agent_os_daemon.exe` から、`--profile` や `--enable-service growth` / `--disable-service growth` を切り替えて「裏側 LLM 推論・自動内省を一切動かさない軽量構成」と「自律成長フル構成」を使い分ける。フル構成時は従来どおり `/growth`・`/reflect`・Web Workbench の Growth 画面で自律成長の履歴確認・リバート・共有スキル昇格を行う。 |
| **FM Agent OS 開発者** | コア 5 パッケージおよび他 Ring 1 パッケージ（`agent_kanban`, `agent_shared_board`, `agent_observer`）が `agent_growth` を一切知らない状態を `E3-6` 自動検査で維持しつつ、Step 5 以降のサービスから汎用バックグラウンドジョブ実行ポートと `SystemEventBus` を再利用する。 |
| **Ring 2 / Ring 3 エージェント** | 通常セッション（Task Phase）において `growth` は `exposureTier: hidden`（LLM 公開ツール 0 件・Segment 0 トークン増分 0）のため、プロンプト・ツール一覧・KV キャッシュに悪影響を与えない。自律成長のスキル更新は隔離 `ws-retro-*` 完了後にアクティブセッションへ安全に反映される。 |

---

## 3. 当初の課題と不確実性（基準 `63c66d6` の実コード調査で判明した事実）

### 3.1 現行コードで確認済みの事実（調査 A 完了）

1. **コア層に残存する成長専用コードの所在**:
   - `packages/agent_domain/lib/src/skill_maturity_evaluator.dart`（`SkillMaturityEvaluator`: `minSuccessCount = 3`, `minSuccessRate = 0.75` — `SkillTelemetryUpdater` のみが参照）。
   - `packages/agent_drivers/lib/src/skills/`:
     - **コアに残留必須のスキル基本機能**: `skill_directory_loader.dart`（`SkillDirectoryLoader`）、`skill_frontmatter_codec.dart`（`SkillFrontmatterCodec`）、`skill_read_syscalls.dart`（`SkillSyscallDriver`: `sys_skill_list` / `sys_skill_read`）、`bootstrap_commit_driver.dart`（`BootstrapCommitDriver`: `sys_persona_bootstrap_commit`）。
     - **成長専用の移設対象**: `skill_mutation_driver.dart`、`skill_mutation_syscalls.dart`、`skill_mutation_validator.dart`、`skill_memory_ops.dart`、`skill_telemetry_updater.dart`、`growth_revert_driver.dart`、`shared_skill_promoter.dart`。
   - `packages/agent_drivers/lib/src/jj/jj_workspace_ops.dart`: `retroWorkspaceName` / `retroWorkspaceRoot`（成長専用 4 箇所からのみ参照）。
   - `packages/agent_runtime/lib/src/`:
     - `background_job_scheduler.dart`（`BackgroundJobScheduler`・`SkillsLearnedCallback` — 汎用キュー機構と成長固有ロジックが 978 行で混在）。
     - `retrospective_runner.dart`（`RetrospectiveRunner` / `RetrospectiveJobExecutor` / `RetrospectiveRunResult`）。
     - `trajectory_distiller.dart`（`TrajectoryDistiller` / `DistilledTrajectory` / `TrajectoryDistillInput` と、コアの `ActorSessionManager`・`Kanban` でも参照される軽量データ型 `TrajectoryFrictionEvent` / `TrajectoryAccumulator` / `TurnSyscallActivity` / `TrajectoryCollectorHook` が同居）。
     - `growth/` 配下 3 ファイル（`growth_status_inspector.dart`, `retro_job_recovery_service.dart`, `retro_vcs_integrator.dart`）。
     - `prompts/agent_prompts.dart` L271（`AgentPrompts.retrospectiveInstruction` — `RetrospectiveRunner` のみが参照）。
   - `packages/agent_runtime/lib/src/skill_usage_tracker_hook.dart`（`SkillUsageTrackerHook` / `ActivatedSkillRecord`）: `KernelBootstrap` に組み込まれ `sys_skill_read` のインメモリ追跡のみを行う（ディスク書込 0）。ターン完了イベントの入力ソースとしてコアに残留可能。
2. **永続ジョブ保存形式の実態（`BackgroundJobStore`）**:
   - `packages/agent_drivers/lib/src/jobs/background_job_store.dart` は、`<agentHomeDir>/.agent_os/jobs/job_<jobId>.json` に `schemaVersion: 1` の JSON ファイルを 1 ジョブ 1 ファイルで原子書込（`*.tmp.*` + `flush` + `rename`）している（単一の `background_jobs.json` ではない）。
   - 現行 `BackgroundJobKind` は `retrospective` / `memory_consolidate` / `telemetry_only` の 3 種固定 enum、`BackgroundJobStatus` は 7 状態（`pending`, `running`, `completed`, `noop`, `conflict_pending`, `failed`, `cancelled`）を持つ。既存保存ファイルとの後方互換読み込み・復旧を維持する必要がある。
3. **コアおよび `agent_kanban` における `BackgroundJobScheduler` 直接結合の所在**:
   - `packages/agent_runtime/lib/src/services/system_service.dart`: `ServiceHostRuntime` が具体クラス `BackgroundJobScheduler get jobScheduler` を直接露出している。
   - `packages/agent_runtime/lib/src/actor_session_manager.dart`・`chat_workspace_rebind_service.dart`: `recoverJobsForAgentHome` / `onPromptStarted` / `onTurnCompleted` / `onSessionEndedOrEvicted` を直接呼び出している。また `applyLearnedSkillsToActiveSessions` と `reloadActiveSessionsForBotHome` を提供している。
   - `packages/agent_kanban/lib/src/learning/board_learning_hooks.dart`・`board_coordinator.dart`・`kanban_system_service.dart`: `_host.jobScheduler` を `BoardCoordinator` → `BoardLearningHooks` へ直接渡し、`review -> done` およびリワーク確定時に `recordSupervisedSkillOutcome` / `enqueueSupervisedRetrospective` を直接呼んでいる。
   - `packages/agent_acp/lib/src/server/`:
     - `acp_runtime_container.dart`: `RetrospectiveRunner` と `BackgroundJobScheduler` を無条件に常時生成し、`onSkillsLearned` と `onGrowthEvent` を直結している。
     - `vcs_rpc_handlers.dart`: `_fm_agent_os/tx_rollback` 後に `host.jobScheduler.onRollbackTriggered(...)` を直接呼んでいる。
     - `workspace_rpc_handlers.dart`: `workspace_switch` の Bot Home デタッチ検査で `host.jobScheduler.statusCountsForAgentHome` を直接呼んでいる（Ring 1 の `hasActiveBotHomeJobs` フックは既に存在する）。
     - `session_process_rpc_handlers.dart`: デーモン全体の `_fm_agent_os/status` で `backgroundJobs: {pending, running, conflictPending}` を返している。
     - `growth_skills_rpc_handlers.dart`: 成長 5 RPC（`reflect`, `growth_status`, `growth_timeline`, `growth_revert`, `skill_promote_shared`）と、コアのスキル一覧 RPC（`skills_list` — `PersonaInspectionService` のみ使用）が同居している。
     - `session_prompt_rpc_handlers.dart` L190-203: `bootstrap -> task` 遷移時に `_fm_agent_os/growth_event`（`kind: 'persona_bootstrapped'`）を通知している。
4. **Ring 0（`packages/agent_kernel/`）とコア 45 syscall の現状**:
   - `packages/agent_kernel/lib/src/capability.dart` には既に `CapRight.skillGrow` および Ring 3 子プロセス禁止ルールが定義済みであり、`agent_kernel` への変更は不要（**差分 0 行**で完走可能）。
   - `packages/agent_runtime/lib/src/syscalls/syscall_catalog.dart` の `coreEntries`（45 種）には、非 LLM 公開（`exposeSchemaToLlm: false`）の内部 `CapRight.skillGrow` 7 件が含まれており、`SkillMutationDriver` への直接依存はない。ロードマップ §1.2 および `docs/service_architect.md` §5.1 のとおり、Step 4 でも**コア固定 syscall 数 45 種（`kAcpSyscallCatalog` 44 種）を不変維持**できる。
5. **Web Workbench（`packages/agent_workbench`）の Pure-Wire 互換状況**:
   - `agent_workbench` は `agent_wire` のみ依存（`E3-4`）。`BridgePersonaGrowthRpcClient.getGrowthTimeline()` は `-32601 Method not found` を捕捉して空配列へフォールバック済みのため、`/api/state` スナップショット構築は `growth` 非マウントでも破綻しない。一方 `getGrowthStatus()` / `revertGrowth()` / `triggerReflect()` / `promoteSharedSkill()` は `-32601` をそのまま伝播（Fail-Closed）する。
6. **既存 cheatsheet の適用性（新規外部調査不要）**:
   - 本ステップは新規外部依存・外部 API・OS FFI を一切追加しない純粋な Dart インプロセス構造分離・汎用化であり、既存の `docs/cheatsheet/{bot_kanban_workbench_boundaries,personas_skills_and_session_resume,acp_protocol,jj_workspace_merge_and_stacked,env_and_dart_windows}.md` と基準コード `63c66d6` で技術前提が 100% 確認済みのため、新規 `fm-dev-cheatsheet` 調査は不要である。

### 3.2 留意すべき制約・対象外境界

- **Out of Scope（[04_ring1_development_steps.md](../plan_20261220_ring1_service_architect/04_ring1_development_steps.md) §5.2 厳守）**:
  - 内省プロンプト（`retrospectiveInstruction`）やスキル学習アルゴリズム自体の刷新は行わない（既存仕様を 100% 維持したまま分離に専念する）。
  - 定期ニュース収集や外部 CI 連動などの新規スケジュールタスク実装は行わない（分離完了後の別プラン対象）。
  - 別 `.exe` 分割・稼働中ホットマウント／アンマウント・Web Workbench の大規模新規 UI 刷新は行わない。

---

## 4. 未決事項・判断記録（未決 `B` = 0 件）

### 解決済み判断 `B-1`: `--profile coding` の既定マウントサービス集合（利用者合意済み）

- **背景（当初の曖昧さ）**:
  - 現行実装（`service_profile_resolver.dart`）および `03` §6.3・`docs/ref_cli.md` では `coding = {}`（0 件。`service_architect.md` §7.1 には「Step 4 以降の拡張余地として独立定義」と記載）だった一方、`04` §5.3 では「`core` / `coding` / `full` の各プロファイルで、『純粋コーディング』『協調ボード付き』『自律成長フル機能』をクリーンに切り替えられること」と記載されていた。
- **利用者の確定判断（採用案：案 2）**:
  - **`ServiceProfile.core` = `{}`**（純粋コーディング・Ring 1 0 件・裏側 LLM 内省なし）
  - **`ServiceProfile.coding` = `{'kanban', 'shared_board', 'observer'}`**（協調ボード＋観測あり・`growth` なし・裏側 LLM 内省ゼロ、Step 3 の `full` と同一構成）
  - **`ServiceProfile.full` = `{'kanban', 'shared_board', 'observer', 'growth'}`**（自律成長フル機能・全 4 サービス・既定）
  - `--enable-service growth` / `--disable-service growth`（左から右の後勝ち・未知 ID / 未知プロファイルは `exitCode = 64`）および `AcpServerConfig.services` ＞ `enabledServiceIds` 優先順位を `agent_os_daemon` と `acp_cli_client context inspect` の双方で一貫適用する。
  - 既存影響の受容: 現行 `service_profile_resolver_test.dart` の `coding == empty` 期待値および `docs/ref_cli.md`・`docs/service_architect.md` を本合意に合わせて更新する。
- **検証の重さ・Evidence class（確認済み）**:
  - 本環境（Windows 11 / Dart 3.14.1 / `jj` / ローカル 3 `.exe`）では、実 LLM API を要する確認はなく、全 REQ を自動テスト・境界検査・`mise run build`・`mise run check`・SDK 除外クリーン `PATH` 観測・コード／文書突合の **`E1` / `E2` / `E3` のみ（`EX` 不要）** で完結可能。

### 残存未決事項
- 目的・範囲・期待結果・維持条件を変える未解決の矛盾や曖昧さ（**未決 B**）は **0 件（なし）**。
- 詳細設計（汎用ジョブポートのインターフェース・JSON スキーマ、`kernel.*` / `kanban.*` の厳密なトピック名・ペイロード定義、`packages/agent_growth` の内部ファイル分割、`AcpServerConfig` のテスト注入互換など）は次工程の `fm-dev-architect`（`40_specification.md`）で設計確定する。
