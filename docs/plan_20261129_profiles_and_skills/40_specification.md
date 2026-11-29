# 40_specification.md — マルチペルソナ Bot・自己進化スキル・常駐アクター基盤 全体設計仕様書

- **プラン**: `docs/plan_20261129_profiles_and_skills/`
- **基準ソース版**: Git / Jujutsu colocated `HEAD` commit `95a387a8a0c90cd4c60e7f6a3947dd9b6680eb5b`
- **関連正本文書**:
  - 要望・利用場面・要求正本: [10_claim.md](./10_claim.md), [20_app_requirement.md](./20_app_requirement.md), [30_requirement.md](./30_requirement.md)
  - マスター計画参照: [00_nextplan.md](./00_nextplan.md)
  - 実測技術リファレンス: [personas_skills_and_session_resume.md](../cheatsheet/personas_skills_and_session_resume.md), [acp_protocol.md](../cheatsheet/acp_protocol.md), [jj_workspace_merge_and_stacked.md](../cheatsheet/jj_workspace_merge_and_stacked.md), [llm_providers_and_cache.md](../cheatsheet/llm_providers_and_cache.md)
  - 進捗正本: [90_status.md](./90_status.md)
- **機能別詳細設計書（分割仕様）**:
  1. コンテキスト合成・多層 VFS ACL・5 階層スキル・モデル解決・`context inspect`（`REQ-01`〜`REQ-05`）: [42_spec_context_and_skills.md](./42_spec_context_and_skills.md)
  2. 永続ジョブ・`TrajectoryDistiller`・`CapRight.skillGrow`＆7 システムコール・隔離内省・Bootstrap（`REQ-06`〜`REQ-09`）: [42_spec_retrospective_and_bootstrap.md](./42_spec_retrospective_and_bootstrap.md)
  3. リポジトリ共有 `jj` ロック・常駐アクター・優先度実行キュー・構造化停止と永続 Suspend/Resume・非回帰維持（`REQ-10`〜`REQ-13`）: [42_spec_actor_queue_and_resume.md](./42_spec_actor_queue_and_resume.md)

---

## 1. 全体アーキテクチャと 4 パッケージ責務境界・純粋性維持規約

D-801: 4 パッケージ責務境界と `E3-1`〜`E3-5` 純粋性維持・共通エラーコード／ACP RPC 拡張規約（[REQ-01]〜[REQ-13]）

本計画（Phase 1〜3）は、既存の 4 パッケージ単方向依存 DAG（`agent_kernel` ← `agent_drivers` ← `agent_runtime` ← `agent_acp`）、保護リング（Ring 0 / Ring 2 / Ring 3）、7 LLM プロバイダ対応の 3 セグメントプロンプトキャッシュ、および `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` が強制する `E3-1`〜`E3-5` 機械検査を 100% 維持したまま拡張する。

```mermaid
flowchart TB
    subgraph ACP["packages/agent_acp (ACP v1 stdio Daemon / CLI / Pure-Wire Kanban)"]
        Daemon["agent_os_daemon.dart + AcpServer"]
        Cli["cli/acp_cli_runner.dart + cli/context_inspect_cli.dart"]
        Kanban["kanban/* (Pure-Wire: ZERO Engine Imports)"]
    end

    subgraph RT["packages/agent_runtime (Orchestration / Scheduler / Isolation)"]
        ASM["ActorSessionManager (SessionKey + Idle Evict)"]
        BS["KernelBootstrap + ModelResolver (6-Stage)"]
        Lead["LeadAgent (Pure Dart + agent_kernel only)"]
        BJS["BackgroundJobScheduler (Per-Persona Serialized)"]
        Retro["RetrospectiveRunner (ws-retro-<jobId>)"]
        Distill["TrajectoryDistiller + SkillUsageTrackerHook"]
        IWH["IsolateWorkerHost (ws-<sessionShort>-p<pid>)"]
    end

    subgraph DRV["packages/agent_drivers (YAML / FS / JJ / LLM / Stores)"]
        CtxLoad["ExecutionRootsResolver + PersonaContextLoader + ProjectRulesLoader"]
        RepoId["JjRepositoryIdentity + JjRepositoryLockRegistry"]
        JJ["JjDriver (sharedMutex) + JjWorkspaceOps"]
        SkillDrv["SkillDirectoryLoader (5-Tier) + SkillMutationDriver + SkillTelemetryUpdater + BootstrapCommitDriver"]
        PEQ["ProviderExecutionQueue (Daemon Singleton) + LlmRouter"]
        Stores["BackgroundJobStore (.agent_os/jobs) + SessionSnapshotStore (.agent_os/sessions)"]
    end

    subgraph KRN["packages/agent_kernel (Ring 0 Pure TCB: collection, crypto, meta, path ONLY)"]
        KTypes["ExecutionRoots + PersonaManifest + ContextAssembler + CompiledContextSnapshot"]
        KVfs["VfsNamespace (deniedSubpaths / readOnlySubpaths) + SkillRegistry (snapshotContent / SkillMaturity)"]
        KCap["CapRight.skillGrow + StopReason + SessionKey + ExecutionPriority"]
        KMem["VirtualContextMemory + PageTable + DirtySwap"]
    end

    Daemon --> ASM --> BS --> Lead
    Daemon --> BJS --> Retro
    Daemon --> PEQ
    Daemon --> RepoId
    BS --> CtxLoad & SkillDrv & JJ & PEQ & IWH
    Retro --> SkillDrv & JJ & PEQ
    BJS --> Stores & Distill
    ASM --> Stores
    CtxLoad & RepoId & JJ & SkillDrv & PEQ & Stores --> KTypes & KVfs & KCap & KMem
```

### 1.1 パッケージ別の新規・変更ファイルマップ

| パッケージ | 新規作成ファイル（`lib/src/` 配下） | 変更する既存ファイル | 厳守する依存・純粋性制約（`PT-02` 実測確認済み） |
| :--- | :--- | :--- | :--- |
| **`packages/agent_kernel`** | `execution_roots.dart`, `persona_manifest.dart`, `context_assembler.dart`, `session_key.dart`, `execution_priority.dart`, `stop_reason.dart` | `agent_kernel.dart`, `vfs_namespace.dart`, `skill_registry.dart`, `capability.dart`, `context_memory.dart`, `context_pager.dart`, `audit_logger.dart`, `syscall_gate.dart` | **`E3-1` 厳守**: `pubspec.yaml` への `yaml`/`http`/`win32`/`html`/上位パッケージ追加禁止。コード・コメント・文字列リテラル内に裸の単語 `stdout`（例: `"stdout"`）や `HttpClient`/`HttpServer` を含めない。 |
| **`packages/agent_drivers`** | `jj/jj_repository_identity.dart`, `jj/jj_repository_lock_registry.dart`, `context/execution_roots_resolver.dart`, `context/persona_context_loader.dart`, `context/project_rules_loader.dart`, `skills/skill_frontmatter_codec.dart`, `skills/skill_mutation_driver.dart`, `skills/skill_telemetry_updater.dart`, `skills/bootstrap_commit_driver.dart`, `llm/provider_execution_queue.dart`, `jobs/background_job_store.dart`, `session/session_snapshot_store.dart` | `agent_drivers.dart`, `fs_jj_drivers.dart`, `llm_drivers.dart`, `skill_drivers.dart`, `jj/jj_driver.dart`, `jj/jj_workspace_ops.dart`, `fs/host_fs_driver.dart`, `exec/sys_exec_classifier.dart`, `exec/win32_job_exec_driver.dart`, `skills/skill_directory_loader.dart`, `llm/llm_env_loader.dart`, `llm/models_config.dart`, `llm/llm_router.dart`, `memory/workspace_page_freshness_checker.dart` | **`E3-2` / `E3-3` 厳守**: `package:yaml` 解析・シリアライズはすべて本パッケージに集約する。`jj_driver.dart` の `final AsyncMutex _mutex` 宣言は厳密に **1 箇所のみ**（コンストラクタ初期化リスト `_mutex = sharedMutex ?? AsyncMutex()`）とする。直接 `stdout.*` や `: stdout` は禁止（警告は `stderr.writeln` のみ）。 |
| **`packages/agent_runtime`** | `context_inspection_service.dart`, `skill_usage_tracker_hook.dart`, `trajectory_distiller.dart`, `background_job_scheduler.dart`, `retrospective_runner.dart`, `actor_session_manager.dart`, `structured_stop_syscalls.dart` | `agent_runtime.dart`, `kernel_bootstrap.dart`, `process_runner.dart`, `process_syscalls.dart`, `isolate_worker_host.dart`, `prompts/agent_prompts.dart` | **`E3-2` / `E3-3` 厳守**: `process_runner.dart`（`LeadAgent`）と `prompts/agent_prompts.dart` は `agent_drivers` 非依存を維持。`child_isolate_bootstrap.dart` と `sub_agent_worker.dart` にはコメントを含め `JjDriver` / `jj_driver` の文字列を一切書かない。`stdout` 参照禁止。 |
| **`packages/agent_acp`** | `cli/context_inspect_formatter.dart` | `bin/agent_os_daemon.dart`, `lib/src/acp_server.dart`, `lib/src/acp_event_mapper.dart`, `lib/src/cli/acp_cli_runner.dart` | **`E3-3` / `E3-4` / `E3-5` 厳守**: `stdout` への出力を行う CLI サブコマンド・フォーマッタは必ず `lib/src/cli/` 配下に置く。`lib/src/wire/*` や `lib/src/kanban/*` からエンジン 3 パッケージや `agent_acp.dart` を絶対に import しない。禁止フラグ語彙を含めない。 |

---

## 2. 設計項目 ID 一覧（`D-801` 〜 `D-818`）と REQ 対応マトリクス

過去の全プラン（`D-001`〜`D-711`）と重複しない **`D-801` 〜 `D-818`** を一意に付与する。各設計 ID の定義（行頭 `D-8xx:`）は下表の「正式定義箇所」に 1 箇所のみ置く。

### 2.1 設計項目 ID 全一覧

| 設計 ID | 設計項目名 | 対応 REQ | 正式定義箇所 |
| :--- | :--- | :--- | :--- |
| **`D-801`** | 4 パッケージ責務境界と `E3-1`〜`E3-5` 純粋性維持・共通エラーコード／ACP RPC 拡張規約 | `REQ-01`〜`REQ-13` | 本書 §1 |
| **`D-802`** | 3 運用モードの `ExecutionRoots` 解決と `JjRepositoryIdentity`（`<ws>/.jj` 基準ポインタ解決・誤読防止） | `REQ-01`, `REQ-13` | [42_spec_context_and_skills.md](./42_spec_context_and_skills.md) §1 |
| **`D-803`** | 二層設定フォールバック（`.env` / `models.json`）・`exec_policy.json` 境界・Bot 監査ログ＆Swap 集約 | `REQ-01`, `REQ-12`, `REQ-13` | [42_spec_context_and_skills.md](./42_spec_context_and_skills.md) §2 |
| **`D-804`** | `VfsNamespace` 多層 Path ACL（`deniedSubpaths` / `readOnlySubpaths`）・`SysExecClassifier` 連携・フェーズ別境界強制 | `REQ-02`, `REQ-07`, `REQ-09` | [42_spec_context_and_skills.md](./42_spec_context_and_skills.md) §3 |
| **`D-805`** | `PersonaManifest` 先勝ち抽出・6 スロット `ContextAssembler`・前処理／トランケート通知・世代更新制御（Clock DI 対応） | `REQ-03`, `REQ-08`, `REQ-13` | [42_spec_context_and_skills.md](./42_spec_context_and_skills.md) §4 |
| **`D-806`** | 5 階層スキル探索（First-Win）・CSpace 一貫フィルタ・`snapshotContent`・常時ツール登録（`TA-06`）・`SkillUsageTrackerHook`・`sys_mem_pagein` 対応 | `REQ-04`, `REQ-08`, `REQ-12` | [42_spec_context_and_skills.md](./42_spec_context_and_skills.md) §5 |
| **`D-807`** | `ModelResolver` 6 段階優先順＋`ModelPolicy` 強制・起動時カタログ遅延化（`TA-05`）・無通信 `context inspect` 3 経路 | `REQ-05`, `REQ-13` | [42_spec_context_and_skills.md](./42_spec_context_and_skills.md) §6 |
| **`D-808`** | 親ターン独立の永続 `BackgroundJobQueue`（`.agent_os/jobs/`）・発火粒度制御（Clock DI）・再起動回復と `dispose()` 安全停止（`TA-03`） | `REQ-06`, `REQ-08`, `REQ-10` | [42_spec_retrospective_and_bootstrap.md](./42_spec_retrospective_and_bootstrap.md) §1 |
| **`D-809`** | 決定論的 `TrajectoryDistiller`（目標・発動スキル・摩擦イベント・`jj diff --stat` 抽出と `SecretRedactor` マスク） | `REQ-06` | [42_spec_retrospective_and_bootstrap.md](./42_spec_retrospective_and_bootstrap.md) §2 |
| **`D-810`** | `CapRight.skillGrow` 最小権限分離とスキル・記憶専用システムコール 7 種および Kernel Validator（`SkillMutationDriver`） | `REQ-07` | [42_spec_retrospective_and_bootstrap.md](./42_spec_retrospective_and_bootstrap.md) §3 |
| **`D-811`** | 隔離 `RetrospectiveRunner`（`ws-retro-<jobId>`）・`[growth:<personaId>]` 本線統合・`tentative -> verified` 自動昇格・ACP 通知＆CLI 成長コマンド（`TA-03`） | `REQ-08`, `REQ-10` | [42_spec_retrospective_and_bootstrap.md](./42_spec_retrospective_and_bootstrap.md) §4 |
| **`D-812`** | 未初期化 Bot ホームの Bootstrap（誕生）モード・`sys_persona_bootstrap_commit` 再入防止と次ターン自動遷移（`TA-07`） | `REQ-09` | [42_spec_retrospective_and_bootstrap.md](./42_spec_retrospective_and_bootstrap.md) §5 |
| **`D-813`** | `JjRepositoryLockRegistry`（`.jj/repo` 実体単位共有 `AsyncMutex`・`E3-2` 準拠配線）とセッション横断一意 `jj workspace` 命名規則 | `REQ-10`, `REQ-13` | [42_spec_actor_queue_and_resume.md](./42_spec_actor_queue_and_resume.md) §1 |
| **`D-814`** | `BackgroundJobScheduler` の `personaId` 単位直列化と First-Class Conflict 検知・`conflict_pending` 安全保留ガード | `REQ-08`, `REQ-10` | [42_spec_actor_queue_and_resume.md](./42_spec_actor_queue_and_resume.md) §2 |
| **`D-815`** | `SessionKey(personaId, contextId)` `ActorSessionManager`（並行プロンプト・同一セッション排他・Clock DI アイドル退避と透過復元） | `REQ-11`, `REQ-12` | [42_spec_actor_queue_and_resume.md](./42_spec_actor_queue_and_resume.md) §3 |
| **`D-816`** | デーモン単一共有 `ProviderExecutionQueue`（`TA-01`）・`sys_llm_chat` 1 ステップ境界優先割り込み・`_fm_agent_os/status` `providerQueue` 露出（`TA-02`） | `REQ-11`, `REQ-13` | [42_spec_actor_queue_and_resume.md](./42_spec_actor_queue_and_resume.md) §4 |
| **`D-817`** | 構造化停止理由（`StopReason` / `sys_request_input` / `sys_report_blocked`）・孤立 `tool_call_id` 閉鎖・署名非破壊 `SessionSnapshotStore` と再起動 Resume（`TA-04`） | `REQ-12` | [42_spec_actor_queue_and_resume.md](./42_spec_actor_queue_and_resume.md) §5 |
| **`D-818`** | モード A 100% 後方互換・7 プロバイダキャッシュ Prefix 不変性・`E3-1`〜`E3-5` 純粋性・単体 AOT 3 `.exe` ビルド完結契約 | `REQ-13` | [42_spec_actor_queue_and_resume.md](./42_spec_actor_queue_and_resume.md) §6 |

### 2.2 `REQ-01` 〜 `REQ-13` 対応マトリクス（`90_status.md` 転記正本）

| REQ ID | 要求要約 | 対象設計 ID | 証跡区分 | 詳細仕様参照先 |
| :--- | :--- | :--- | :---: | :--- |
| **`REQ-01`** | 3 運用モードの `ExecutionRoots` 解決・`.jj/repo` 同一性判定（誤読防止）・`.env`/`models.json` 二層フォールバック | `D-801`, `D-802`, `D-803` | `E1, E2` | [42_spec_context_and_skills.md](./42_spec_context_and_skills.md) §1, §2, §7 |
| **`REQ-02`** | `VfsNamespace` 多層 Path ACL（`deniedSubpaths` / `readOnlySubpaths`）とフェーズ別アクセス境界強制 | `D-801`, `D-804` | `E1` | [42_spec_context_and_skills.md](./42_spec_context_and_skills.md) §3, §7 |
| **`REQ-03`** | `PersonaManifest` 抽出・6 スロット `ContextAssembler`・前処理/トランケート通知・プロンプトキャッシュ世代維持 | `D-801`, `D-805` | `E1, E3` | [42_spec_context_and_skills.md](./42_spec_context_and_skills.md) §4, §7 |
| **`REQ-04`** | 5 階層スキル探索（First-Win）・CSpace 権限フィルタ一貫適用・Run 内本文スナップショット一貫性・利用追跡 | `D-801`, `D-806` | `E1` | [42_spec_context_and_skills.md](./42_spec_context_and_skills.md) §5, §7 |
| **`REQ-05`** | `ModelResolver` 6 段階優先順＋`ModelPolicy` 強制および LLM 不要の `context inspect` 診断（ACP・CLI・`/context`） | `D-801`, `D-807` | `E1, E2` | [42_spec_context_and_skills.md](./42_spec_context_and_skills.md) §6, §7 |
| **`REQ-06`** | 親ターン終了（`PARENT_TURN_ENDED`）から独立した永続 `BackgroundJobQueue`（`.agent_os/jobs/`）と決定論的 `TrajectoryDistiller` | `D-801`, `D-808`, `D-809` | `E1` | [42_spec_retrospective_and_bootstrap.md](./42_spec_retrospective_and_bootstrap.md) §1, §2, §6 |
| **`REQ-07`** | `CapRight.skillGrow` とスキル・記憶専用システムコール 7 種および Kernel Validator（昇格禁止・上限・類似度乱立防止・統計保護） | `D-801`, `D-804`, `D-810` | `E1, E3` | [42_spec_retrospective_and_bootstrap.md](./42_spec_retrospective_and_bootstrap.md) §3, §6 |
| **`REQ-08`** | 隔離 `RetrospectiveRunner`（`ws-retro-<jobId>`）・`[growth:<personaId>]` 自動統合・`tentative -> verified` 自動昇格・CLI 成長確認 | `D-801`, `D-805`, `D-806`, `D-808`, `D-811`, `D-814` | `E1, E2` | [42_spec_retrospective_and_bootstrap.md](./42_spec_retrospective_and_bootstrap.md) §4, §6 |
| **`REQ-09`** | 未初期化 Bot ホーム（`SOUL.md` 不在）の Bootstrap（誕生）モードと `sys_persona_bootstrap_commit` | `D-801`, `D-804`, `D-812` | `E1, E2` | [42_spec_retrospective_and_bootstrap.md](./42_spec_retrospective_and_bootstrap.md) §5, §6 |
| **`REQ-10`** | `JjRepositoryLockRegistry`（`.jj/repo` 実体共有ロック）・セッション横断一意ワークスペース命名・同一ペルソナ内省直列化＆競合保留ガード | `D-801`, `D-808`, `D-811`, `D-813`, `D-814` | `E1, E3` | [42_spec_actor_queue_and_resume.md](./42_spec_actor_queue_and_resume.md) §1, §2, §7 |
| **`REQ-11`** | `SessionKey(personaId, contextId)` `ActorSessionManager` とプロバイダ別優先度付き `ProviderExecutionQueue`（ステップ境界割り込み） | `D-801`, `D-815`, `D-816` | `E1, E2` | [42_spec_actor_queue_and_resume.md](./42_spec_actor_queue_and_resume.md) §3, §4, §7 |
| **`REQ-12`** | 構造化停止理由（`StopReason` / `sys_request_input` / `sys_report_blocked`）と `agent_os_daemon` 再起動をまたぐ永続 Suspend / Resume | `D-801`, `D-803`, `D-806`, `D-815`, `D-817` | `E1, E2` | [42_spec_actor_queue_and_resume.md](./42_spec_actor_queue_and_resume.md) §5, §7 |
| **`REQ-13`** | 既存全機能・モード A 100% 後方互換・7 プロバイダキャッシュ最適化・`E3-1`〜`E3-5` 純粋性・全 3 本の単体 AOT `.exe` ビルド完結 | `D-801`, `D-802`, `D-803`, `D-805`, `D-807`, `D-813`, `D-816`, `D-818` | `E1, E3` | [42_spec_actor_queue_and_resume.md](./42_spec_actor_queue_and_resume.md) §6, §7 |

---

## 3. 新規・拡張システムコールおよび ACP RPC / CLI コマンド総覧

### 3.1 新規・変更システムコール一覧（既存 32 種 ＋ 新規 10 種 ＝ 計 42 種）

モード A（`--bot-home` 未指定）では、新規追加された `sys_skill_*`（成長系 5 種）・`sys_memory_*`（2 種）・`sys_persona_bootstrap_commit` は PCB CSpace に `CapRight.skillGrow` 等が付与されないため Segment 0 ツール定義へ露出しない。`sys_request_input` / `sys_report_blocked` は Bot モード（`agentHomeDir != null`）または明示有効化時のみツール公開し、モード A の既存 32 ツール構成と Segment 0 トークン・キャッシュ Prefix を 100% 維持する（`[D-817]`, `[D-818]`）。

| 分類 | システムコール名 | 種別 | 必須 `CapRight` | ACP `kind` | 公開対象フェーズ | 詳細定義 |
| :--- | :--- | :---: | :--- | :---: | :--- | :--- |
| スキル参照 | `sys_skill_list` | 既存拡張 | `CapRight.read` | `read` | Mode A（`>=1` 件時）/ Mode B・C（常時 `TA-06`） | `[D-806]` |
| スキル参照 | `sys_skill_read` | 既存拡張 | `CapRight.read` | `read` | Mode A（`>=1` 件時）/ Mode B・C（常時 `TA-06`） | `[D-806]` |
| ページ復帰 | `sys_mem_pagein` | 既存拡張 | `CapRight.memManage` | `read` | 全モード（`case 'sys_skill_read':` 追加） | `[D-806]` |
| LLM 推論 | `sys_llm_chat` | 既存拡張 | `CapRight.llmInfer` | `other` | 全プロセス（`ProviderExecutionQueue` 1-step 調停追加） | `[D-816]` |
| 自己進化 | `sys_skill_noop` | **新規** | `CapRight.skillGrow` | `other` | Retrospective / Sleep 専属 PCB のみ | `[D-810]` |
| 自己進化 | `sys_skill_create` | **新規** | `CapRight.skillGrow` | `edit` | Retrospective / Sleep 専属 PCB のみ | `[D-810]` |
| 自己進化 | `sys_skill_patch` | **新規** | `CapRight.skillGrow` | `edit` | Retrospective / Sleep 専属 PCB のみ | `[D-810]` |
| 自己進化 | `sys_skill_consolidate` | **新規** | `CapRight.skillGrow` | `edit` | Retrospective / Sleep 専属 PCB のみ | `[D-810]` |
| 自己進化 | `sys_skill_propose_shared` | **新規** | `CapRight.skillGrow` | `edit` | Retrospective / Sleep 専属 PCB のみ | `[D-810]` |
| 記憶日誌 | `sys_memory_journal_append` | **新規** | `CapRight.skillGrow` | `edit` | Retrospective / Sleep 専属 PCB のみ | `[D-810]` |
| 記憶蒸留 | `sys_memory_consolidate` | **新規** | `CapRight.skillGrow` | `edit` | Sleep / 蒸留ジョブ専属 PCB のみ | `[D-810]` |
| 誕生確定 | `sys_persona_bootstrap_commit` | **新規** | `CapRight.writeCow` | `edit` | 未初期化 Mode B（Bootstrap Phase）のみ | `[D-812]` |
| 構造化停止 | `sys_request_input` | **新規** | `CapRight.llmInfer` | `think` | Mode B / C Task Phase（または明示有効化時） | `[D-817]` |
| 構造化停止 | `sys_report_blocked` | **新規** | `CapRight.llmInfer` | `think` | Mode B / C Task Phase（または明示有効化時） | `[D-817]` |

### 3.2 新規・拡張 ACP v1 メソッド・通知・CLI インターフェース一覧

ACP Extensibility 規約（[acp_protocol.md](../cheatsheet/acp_protocol.md) §3）に従い、標準メッセージのルート直下に独自キーを追加せず、すべて `_meta["fm_agent_os/..."]` または `_fm_agent_os/*` 拡張メソッドとして定義する。

| 種別 | メソッド / コマンド名 | 用途・概要 | 詳細定義 |
| :--- | :--- | :--- | :--- |
| ACP 標準拡張 | `session/new` (`params._meta`) | `fm_agent_os/agentHomeDir`, `fm_agent_os/personaId`, `fm_agent_os/contextId`, `fm_agent_os/resume` 対応。`result._meta` に `fm_agent_os/executionRoots`, `fm_agent_os/sessionKey`, `fm_agent_os/runPhase`, `fm_agent_os/restored`, `fm_agent_os/pendingInput` を付与 | `[D-802]`, `[D-815]`, `[D-817]` |
| ACP 標準拡張 | `session/prompt` (`params._meta` / `result._meta`) | `params._meta` に `fm_agent_os/priority`（任意）対応。`result.stopReason` は ACP 標準値（`"end_turn" \| "cancelled" \| "max_tokens" \| "refusal"`）を維持し、`result._meta["fm_agent_os/turnSummary"]` に `stopReasonDetail`, `suspended`, `pendingInput`, `blockReport` を格納（`TA-04`） | `[D-816]`, `[D-817]` |
| ACP 既存拡張 | `_fm_agent_os/status` | `sessionId` 省略時はデーモン全体診断、`sessionId` 指定時は既存項目＋`executionRoots`, `sessionKey`, `snapshotGeneration`, **`providerQueue`**（`TA-02`）を返却 | `[D-816]` |
| ACP 新規 Request | `_fm_agent_os/context_inspect` | LLM 通信 0 回で `ExecutionRoots`・6 スロット統計・可視/スキップスキル・6 段階実効モデル・キャッシュ閾値判定を返却（`TA-05`） | `[D-807]` |
| ACP 新規 Request | `_fm_agent_os/context_reload` | セッションの `CompiledContextSnapshot` と `SkillRegistry` を最新ディスク状態から再コンパイルし `snapshotGeneration` を `+1` 更新（`/reload`） | `[D-805]` |
| ACP 新規 Request | `_fm_agent_os/reflect` | 手動で事後内省ジョブを投入。既定 `wait: true` で実行・本線統合・`ws-retro-<jobId>` 回収完了まで待機して結果要約を返却（`TA-03`） | `[D-808]`, `[D-811]` |
| ACP 新規 Request | `_fm_agent_os/skills_list` | 当該セッション（または `agentHomeDir` + `personaId`）の可視スキル一覧・成熟度・`stats`・スキップ診断を返却（`/skills`） | `[D-806]`, `[D-811]` |
| ACP 新規 Request | `_fm_agent_os/growth_timeline` | Bot ホームの `[growth:*]` / `[genesis:*]` `jj` コミット履歴および保留中 `conflict_pending` ジョブ一覧を非破壊取得（`/growth`） | `[D-811]`, `[D-814]` |
| ACP 新規 Request | `_fm_agent_os/session_resume` | `cwd` / `agentHomeDir` + (`sessionId` または `personaId`+`contextId`) + `answerText` を受け、デーモン再起動後でも `.agent_os/sessions/` から復元してターンを再開・完走させる（`TA-04`） | `[D-817]` |
| ACP 新規 Notification | `_fm_agent_os/growth_event` | 内省ジョブ完了・スキル作成/パッチ・`tentative -> verified` 昇格・`conflict_pending` 発生時に通知 | `[D-811]`, `[D-814]` |
| CLI オプション | `--bot-home <dir>`, `--persona <id>`, `--context-id <id>`, `--default-model <m>` | `acp_cli_client`（および `agent_os_daemon --bot-home`, `--default-model`）に追加 | `[D-802]`, `[D-807]`, `[D-815]` |
| CLI サブコマンド | `acp_cli_client context inspect [--cwd <d>] [--bot-home <d>] [--persona <id>] [--model <m>] [--json]` | LLM/カタログ HTTP 通信厳密 0 回でコンテキスト合成診断をテキストまたは JSON 出力（`TA-05`） | `[D-807]` |
| CLI REPL スラッシュ | `/context`, `/reload`, `/skills`, `/growth`, `/reflect`, `/answer <text>` | 対話 REPL および `--batch-commands` から上記 ACP RPC を呼び出す操作コマンド | `[D-805]`, `[D-807]`, `[D-811]`, `[D-817]` |

---

## 4. 横断優先順位契約（勝敗規則）・ロック階層・状態失効境界

複数文書間での解釈不一致やデッドロックを防ぐため、優先順位・ロック獲得順・副作用境界・失効条件を本節に一元定義する。

### 4.1 設定・VFS ACL・スキル・モデルの優先順位（上位が常に勝つ）

1. **環境変数・設定ファイル解決順（`[D-803]`）**:
   - `.env` 値: `1. processEnvironment` > `2. <targetWorkspaceDir>/.agent_os/.env` > `3. <agentHomeDir>/.agent_os/.env` > `4. <Directory.current>/.agent_os/.env`。
   - `models.json`: `1. <targetWorkspaceDir>/.agent_os/models.json` > `2. <agentHomeDir>/.agent_os/models.json` > `3. <Directory.current>/.agent_os/models.json` > `4. ModelsConfig.defaults()`。
   - `exec_policy.json`: `isTargetDerivedFromAgentHome == false` の外部リポジトリ作業時は `<agentHomeDir>/.agent_os/exec_policy.json` を**参照しない**（`<targetWorkspaceDir>/.agent_os/exec_policy.json` → ビルトイン既定）。
2. **`VfsNamespace` アクセス制御評価順（`[D-804]`）**:
   1. NUL バイト・空パス・ドライブレター／UNC・`/workspace`（または `/skills`）外への `..` 脱出 → `EACCES: OUT_OF_WORKSPACE_SCOPE` / `EINVAL`
   2. 固定保護セグメント（`.jj`, `.git`, `.agent_os`, `.env*`）および実体リンク先検査 → `EACCES: PROTECTED_INTERNAL_PATH`
   3. **`deniedSubpaths`（直接指定・パターン接頭辞・シンボリックリンク実体解決先）** → **`EACCES: PROTECTED_PERSONA_PATH`**（親走査時は非露出スキップ）
   4. **`readOnlySubpaths`（書込操作 `forWrite == true` または `sys_exec` 書込対象／`workingDir` 指定時）** → **`EACCES: READ_ONLY_SUBPATH`**
   5. `allowedWorkspaceSubpaths`（および `PersonaManifest.writableSubpaths` による減衰範囲）外 → `EACCES: OUT_OF_ALLOWED_SUBPATH`
   - ※ `deriveForChild` では `deniedSubpaths` と `readOnlySubpaths` は単調増加（和集合継承）、`allowedWorkspaceSubpaths` は単調減少（部分集合）であり、子プロセスや `PersonaManifest` 設定によって上位の拒否・読取専用境界を緩和することは一切できない。
3. **5 階層スキル探索と CSpace 境界（`[D-806]`, `[D-810]`）**:
   - 探索優先順（小文字キー First-Win）: `1. CLI --skills-dir` > `2. AGENT_OS_SKILLS_DIR` > `3. <personaDir>/skills` > `4. <agentHomeDir>/shared/skills` > `5. (!isTargetDerivedFromAgentHome || Mode A) 時の <targetWorkspaceDir>/.agents/skills -> .agent_os/skills`。
   - CSpace 検査が探索優先順に優越する：上位で採用されたスキルであっても、呼び出し元 PCB が `required_capabilities` を満たさなければ Tier 1 `<skill_catalog>`・`sys_skill_list`・`sys_skill_read`・`/skills` 読取のすべてから除外／`EPERM: SKILL_CAPABILITY_DENIED` で拒否する。
4. **`ModelResolver` 6 段階優先順（`[D-807]`）**:
   `1. turnOverride` > `2. sessionSelected` > `3. cliExplicitModel` > `4. personaPreferredModel`（ポリシー不許可時は明示有効な `PersonaManifest.fallbackModel` のみ代替可、それも無ければ暗黙降格せず `EINVAL: MODEL_NOT_ALLOWED_BY_POLICY`） > `5. startupFallbackModel` > `6. defaultModelId` (`local-ollama/gemma4:12b`)。全段階で `ModelPolicy.validateModel` 通過を必須とする。

### 4.2 非デッドロック保証のためのロック獲得階層規約（`[D-813]`, `[D-814]`, `[D-815]`, `[D-816]`）

デーモン内の排他制御は以下の **厳格な非ネスト／単方向階層** を守り、循環待機を構造的に不可能にする。

1. **セッション単位プロンプト排他フラグ（`_AcpSession.isPromptActive`）**: 同一セッションへの同時 `session/prompt` / `session_resume` は待機せず即座に JSON-RPC エラーで排他拒否する。
2. **ペルソナ単位内省ジョブロック（`BackgroundJobScheduler._personaLocks[personaId]`）**: 同一 `personaId` のバックグラウンドジョブを FIFO で 1 件ずつ直列実行する。
3. **リーフ排他ロック（相互ネスト絶対禁止）**:
   - **`ProviderExecutionQueue`（プロバイダ別並列度セマフォ）**: `sys_llm_chat` の 1 ステップ HTTP ストリーム実行中のみ保持する。このリース保持中に `JjRepositoryLockRegistry` を獲得してはならない。
   - **`JjRepositoryLockRegistry`（`.jj/repo` 実体単位 FIFO `AsyncMutex`）**: ローカル `jj` CLI 実行・ワークスペース作成/統合・スキルファイル原子的更新の短時間クリティカルセクションのみ保持する。このミューテックス保持中に `ProviderExecutionQueue`（LLM 推論）や `ApprovalGate`（人間承認待ち）を待機してはならない。

### 4.3 副作用許容境界と保持状態の失効・再取得契約

| 保持状態 / キャッシュ | 失効条件 | 失効後の再取得・再生成・停止動作 |
| :--- | :--- | :--- |
| **`CompiledContextSnapshot`（Segment 0）** | ① 新規セッション開始、② 明示 `/reload`、③ Bootstrap コミット完了後の次ターン開始境界（`TA-07`）、④ アイドル閾値（既定 15 分、Clock DI 可）経過後の次ターン開始時に保留変更がある場合 | 単一ターン（ReAct 全ステップ）の途中では**絶対に再生成しない**。裏で新規スキルが獲得された場合は Segment 0 を維持したまま `SkillRegistry` オーバーレイ追加＋次ターン Segment 2 `[Growth Notice]` で即時利用可能にする（`[D-805]`, `[D-806]`）。 |
| **`SkillManifest.snapshotContent`** | 上記の世代更新（`snapshotGeneration` 進行）または新規セッション生成時 | 同一世代内ではホスト上の `SKILL.md` が編集・削除されても開始時点の `snapshotContent` / `snapshotSha256` を一貫返却し、世代更新時にカタログと本文を同時に新スナップショットへ切り替える（`[D-806]`）。 |
| **退避セッション（`.agent_os/sessions/*.jsonl`）** | ① Resume 完了によるアクティブ復帰・次ターン進行、② JSONL 破損検出、③ 参照先ワークスペースや `.jj` の外部削除 | Resume 時にワークスペース実在・`.jj` 健全性・`suspended` 状態を検証する。破損時は `EIO: CORRUPTED_SESSION_SNAPSHOT`、ワークスペース消失時は `ENOENT: WORKSPACE_MISSING_ON_RESUME` で Fail-Closed 停止しデーモンは継続稼働する（`[D-817]`）。 |
| **永続ジョブ（`.agent_os/jobs/job_*.json`）** | デーモン強制終了・`server.dispose()` による `running` 中断 | `dispose()` 時は実行中ジョブをキャンセルし `ws-retro-*` 回収後に `pending` へ原子的書き戻し。次回デーモン起動時は `job_*.json` を走査し、本線統合済みなら `completed` 確定、未統合なら残存 `ws-retro-*` を掃除して再スケジュールする（二重統合防止、`[D-808]`）。 |
| **モデルカタログ（`ModelCatalogService`）** | デーモン起動時は未取得（遅延化 `TA-05`）；TTL 経過時 | `context inspect` では一切呼ばず HTTP 通信 0 回を保証。`session/new` 到達時に初めて `resolveOptions` を呼び出す（`[D-807]`）。 |

---

## 5. 共通エラーコード体系（新規 `reason` 一覧）

既存の `SyscallErrorCode` 列挙体（`EINVAL`, `ENOENT`, `EEXIST`, `ECONFLICT`, `EACCES`, `EPERM`, `ETIMEDOUT`, `ECANCELLED`, `EDQUOT`, `EPROVIDER`, `EIO`）をそのまま使用し、新規異常系には以下の機械判別可能な `reason` コードを割り当てる。

| `SyscallErrorCode` | `reason` コード | 発生箇所・条件 | JSON-RPC マッピング（ACP 境界） |
| :---: | :--- | :--- | :--- |
| `EINVAL` | `RELATIVE_PATH_NOT_ALLOWED` / `NOT_A_JJ_REPO` / `INVALID_JJ_REPO_STORE` / `CORRUPTED_JJ_REPO_POINTER` | `cwd` / `agentHomeDir` が相対・未存在・非 `.jj`・破損 `.jj/repo` | `-32602` (`invalidParams`) |
| `ENOENT` | `JJ_REPO_STORE_NOT_FOUND` / `PERSONA_NOT_FOUND` | `.jj/repo` ポインタ参照先不在、または `profiles/<personaId>` ディレクトリ不在 | `-32602` (`invalidParams`) |
| `EINVAL` | `INVALID_PERSONA_ID` / `PERSONA_REQUIRES_AGENT_HOME` / `INVALID_PERSONA_MANIFEST` | 不正な `personaId` 文字、`agentHomeDir` なしでの `personaId` 指定、`profile.yaml`/Frontmatter 不正 | `-32602` (`invalidParams`) |
| `EACCES` | `PROTECTED_PERSONA_PATH` | `VfsNamespace.deniedSubpaths`（他ペルソナの `MEMORY.md` / `journal` 等）への参照・パターン・リンク解決 | ツールエラー返却（または `-32000`） |
| `EACCES` | `READ_ONLY_SUBPATH` | `VfsNamespace.readOnlySubpaths`（Task Phase の `SOUL.md`, `skills/` 等）への書込・編集・`sys_exec` 書込指定 | ツールエラー返却 |
| `EINVAL` | `MODEL_NOT_ALLOWED_BY_POLICY` | `personaPreferredModel` がポリシー不許可かつ有効な `fallbackModel` なし | `-32602` (`invalidParams`) |
| `EPERM` | `SKILL_CAPABILITY_ESCALATION_DENIED` | `sys_skill_create` 等でペルソナ通常 CSpace 上限外の `CapRight` を要求 | ツールエラー返却 (`recoverable: true`) |
| `EINVAL` | `INVALID_SKILL_DESCRIPTION` / `SKILL_BODY_TOO_LONG` / `INVALID_SKILL_RESOURCE_PATH` / `MEMORY_CONSOLIDATION_TOO_LARGE` | 200 文字超/改行入り `description`、300 行超 `SKILL.md`、許可外リソースパス、12,000 文字超 `MEMORY.md` | ツールエラー返却 (`recoverable: true`) |
| `EEXIST` | `SIMILAR_SKILL_EXISTS` | `sys_skill_create` で既存個人/共有スキルと同名または類似度閾値超過 | ツールエラー返却 (`recoverable: true`) |
| `EPERM` | `SKILL_NOT_VERIFIED_FOR_SHARED` | `tentative` スキルに対する `sys_skill_propose_shared` 呼び出し | ツールエラー返却 (`recoverable: true`) |
| `EPERM` | `BOOTSTRAP_ALREADY_COMPLETED` / `BOOTSTRAP_ONLY_FOR_DEFAULT_PERSONA` | `SOUL.md` 実在後（同一ターン 2 回目含む `TA-07`）またはサブ Bot での `sys_persona_bootstrap_commit` | ツールエラー返却 (`recoverable: false`) |
| `ECONFLICT` | `SESSION_NOT_SUSPENDED` / `PROMPT_ALREADY_ACTIVE` | 未サスペンドセッションへの `session_resume`、または同一セッション二重プロンプト | `-32000` (`serverError`) |
| `ENOENT` / `EIO` | `SESSION_SNAPSHOT_NOT_FOUND` / `WORKSPACE_MISSING_ON_RESUME` / `CORRUPTED_SESSION_SNAPSHOT` | Resume 時のスナップショット不在、作業ワークスペース外部消失、JSONL 破損 | `-32602` / `-32000` |

---

## 6. 主要な設計判断と代替案の採否記録

| 論点 | 採用した設計 | 見送った代替案と不採用理由 |
| :--- | :--- | :--- |
| **派生ワークスペースでの代表 `AGENTS.md` / `./skills/` 誤読防止** | `<ws>/.jj` 基準の `.jj/repo` ポインタ実体解決（`JjRepositoryIdentity`）による `isTargetDerivedFromAgentHome` 判定（`[D-802]`） | ディレクトリ文字列の部分一致のみで判定する案は、別パスへ切り出した `jj workspace` でサブ Bot が代表 Bot の `AGENTS.md` を `project_rules` と誤認するため不採用。 |
| **モード B/C で初期スキル 0 件時の動的成長スキル参照（`TA-06`）** | モード B/C では初期スキル 0 件でも Segment 0 `tools` に `sys_skill_list` / `sys_skill_read` を常時含め、成長時は `SkillRegistry` オーバーレイ追加＋Segment 2 `[Growth Notice]` で即時読取可能にする（`[D-806]`） | 成長完了ごとに Segment 0 `tools` と `<skill_catalog>` を即座に書き換える案は、長寿命チャットの KV / 明示プロンプトキャッシュを毎回全失効させるため不採用。 |
| **内省変更の本線統合と人間手編集との競合処理** | `ws-retro-<jobId>` 側で先に本線先頭へ `jj rebase` して非破壊 `conflictsJsonTemplate` 検査を行い、無競合時のみ本線へ反映・競合時は本線 `@` を一切触らず `conflict_pending` として保留する（`[D-811]`, `[D-814]`） | 本線 `@` 上で直接 `jj new` 多親マージを行う案は、競合発生時に人間の本線ワーキングコピーへコンフリクトマーカーが露出するため不採用。 |
| **`ProviderExecutionQueue` の所有単位と獲得粒度（`TA-01`）** | `AcpServer` / `ActorSessionManager` がデーモン単一インスタンスを所有して全セッション・子ワーカー・`RetrospectiveRunner` へ共有注入し、`sys_llm_chat` 1 ステップ単位で獲得・解放する（`[D-816]`） | セッション別の `LlmRouter` ごとにキューを持つ案は複数セッション間で並列度上限 `1` が守られず、1 ターン全体でロックする案は 20 ステップジョブ中に対話チャットが割り込めないため不採用。 |
| **ACP `session/prompt` の構造化停止表現と孤立 `tool_call_id` 防止（`TA-04`）** | `sys_request_input` / `sys_report_blocked` 自身の結果＋同一ステップ未実行ツールの合成中断結果をすべて Segment 1 に記録してペアリングを閉じた上で停止し、ACP ルート `stopReason: "end_turn"` ＋ `turnSummary.stopReasonDetail` で返却する（`[D-817]`） | `CanonicalAssistantTurn` 直後にループを抜ける案は再開時に OpenAI/Anthropic/Gemini で孤立 `tool_call_id` `HTTP 400` を起こし、ACP ルート `stopReason` に非標準文字列を置く案は ACP v1 準拠クライアントを壊すため不採用。 |

---

## 7. 分割詳細設計書へのマップと未解決事項の有無

1. **分割詳細設計書への案内**:
   - **`REQ-01` 〜 `REQ-05`**: [42_spec_context_and_skills.md](./42_spec_context_and_skills.md)（`[D-802]`〜`[D-807]`、および `REQ-01`〜`REQ-05` 受入確認手順）
   - **`REQ-06` 〜 `REQ-09`**: [42_spec_retrospective_and_bootstrap.md](./42_spec_retrospective_and_bootstrap.md)（`[D-808]`〜`[D-812]`、および `REQ-06`〜`REQ-09` 受入確認手順）
   - **`REQ-10` 〜 `REQ-13`**: [42_spec_actor_queue_and_resume.md](./42_spec_actor_queue_and_resume.md)（`[D-813]`〜`[D-818]`、および `REQ-10`〜`REQ-13` 受入確認手順）
2. **未解決の設計判断・調査 WP の有無**:
   - **未解決事項: `0` 件**（`PT-02` 実測リファレンスにより `A-01`〜`A-03` 全件解決済み、`PT-03` テスト容易性要件 `TA-01`〜`TA-07` 全件反映済み、利用者判断待ち区分 B = `0` 件）。追加の調査 WP は不要であり、直ちに `PT-05`（`fm-dev-taskplanner` によるワークパッケージ分解）へ進行可能である。
