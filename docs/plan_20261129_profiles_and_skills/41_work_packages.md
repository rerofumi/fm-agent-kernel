# 41_work_packages.md — 作業パッケージ（WP）分解・依存順序・並列編集境界・統合＆完了確認計画

- **プラン**: `docs/plan_20261129_profiles_and_skills/`
- **基準ソース版**: Git / Jujutsu colocated `HEAD` commit `95a387a8a0c90cd4c60e7f6a3947dd9b6680eb5b`（製品コード `packages/*` 未コミット変更 `0` 件）
- **関連正本文書**:
  - 確定要求・受け入れ条件・スコープ仕分け（正本）: [30_requirement.md](./30_requirement.md)（`REQ-01`〜`REQ-13` `今回実装`、`REQ-14`〜`REQ-17` `後続移管`）
  - 全体設計仕様・横断優先順位・ロック階層・状態失効契約（正本）: [40_specification.md](./40_specification.md)（`D-801`〜`D-818`、§4 横断契約、§5 エラーコード体系）
  - 分割詳細設計書（正本）:
    1. [42_spec_context_and_skills.md](./42_spec_context_and_skills.md)（`D-802`〜`D-807`）
    2. [42_spec_retrospective_and_bootstrap.md](./42_spec_retrospective_and_bootstrap.md)（`D-808`〜`D-812`）
    3. [42_spec_actor_queue_and_resume.md](./42_spec_actor_queue_and_resume.md)（`D-813`〜`D-818`）
  - 技術実測リファレンス: [personas_skills_and_session_resume.md](../cheatsheet/personas_skills_and_session_resume.md)
  - 進捗正本: [90_status.md](./90_status.md)

---

## 1. 全体構成・手戻りゼロ依存順序・並列編集境界・環境注意事項

### 1.1 分解方針と手戻りゼロの先行配置規約

1. **調査 WP なし（未決事項 `0` 件）**:
   - 利用者判断待ち（区分 B = `0` 件）および技術・環境実測（区分 A：`A-01`〜`A-04`、テスト容易性要件 `TA-01`〜`TA-08`）はすべて `PT-02`・`PT-03`・`PT-04` で解決・仕様反映済みであるため、調査 WP は設けず **7 作業パッケージ（実装 `WP-1`〜`WP-6` ＋ 独立総合検証 `WP-7`）** で構成する。
2. **Phase 3 排他・キュー基盤の先行配置（暫定実装・手戻りゼロ保証）**:
   - 最上流の **`WP-1`** で Ring 0 `packages/agent_kernel` の全純粋契約（`ExecutionRoots`, `PersonaManifest`, `ContextAssembler`, `VfsNamespace` 多層 ACL, `SkillManifest.snapshotContent` & `SkillMaturityEvaluator`, `CapRight.skillGrow`, `SessionKey`, `ExecutionPriority`, `StopReason`, および 7 単調カウンタ／`PageTable`／`JjTxContext` 復元 API）を確定させる。
   - 続く **`WP-2`** でリポジトリ実体共有ロック（`JjRepositoryIdentity` + `JjRepositoryLockRegistry` + `JjDriver(sharedMutex)` + `JjWorkspaceOps` 一意命名 `[D-813]`）およびプロバイダ別優先度実行キュー（`ProviderExecutionQueue` + `LlmRouter` 1 ステップ調停 `[D-816]`）を完成させ、**`WP-4`** で `KernelBootstrap` / `IsolateWorkerHost` へ配線した後に、**`WP-5`** で `RetrospectiveRunner`・`BackgroundJobScheduler`・`ActorSessionManager` を実装する。これにより仮ロックや暫定ランナーの作り直しを完全に排除する。
3. **判断規則の単一正本参照原則**:
   - 設定・ACL・5 階層スキル・6 段階モデルの優先順位、ロック獲得階層（非ネスト規約）、類似度・昇格・トランケート判定式、および状態失効・回復境界は、[40_specification.md](./40_specification.md) §4〜§5 と各 `42_spec_*.md` の該当設計 ID（`[D-801]`〜`[D-818]`）を唯一の正本として参照する。実装時に独自の判断規則へ書き換えてはならない。

### 1.2 WP 一覧と実行依存グラフ（DAG）

```mermaid
flowchart TD
    Base["基準ソース版 commit 95a387a8..."] --> WP1["WP-1 (develop)<br/>packages/agent_kernel 純粋契約・基盤:<br/>ExecutionRoots / PersonaManifest / ContextAssembler /<br/>VfsNamespace 多層ACL / SkillManifest snapshot & 昇格判定 /<br/>CapRight.skillGrow / SessionKey / ExecutionPriority /<br/>StopReason / 7カウンタ・PageTable・JjTxContext 復元API<br/>(D-801〜D-806, D-810, D-811, D-815〜D-818)"]

    WP1 --> WP2["WP-2 (develop: WP-3と並列可)<br/>packages/agent_drivers 排他・キュー・設定・ACL層:<br/>JjRepositoryIdentity / JjRepositoryLockRegistry /<br/>JjDriver(sharedMutex) & JjWorkspaceOps 一意命名 /<br/>ExecutionRoots・Persona・ProjectRules Loader /<br/>2層設定フォールバック / HostFs・Exec 多層ACL /<br/>ProviderExecutionQueue & LlmRouter 1-step調停<br/>(D-801〜D-805, D-813, D-816, D-818)"]

    WP1 --> WP3["WP-3 (develop: WP-2と並列可)<br/>packages/agent_drivers スキル進化・永続ストア層:<br/>SkillFrontmatterCodec / 5階層 SkillDirectoryLoader(snapshot) /<br/>sys_mem_pagein(sys_skill_read) / SkillMutationDriver(7種+Validator) /<br/>SkillTelemetryUpdater / BootstrapCommitDriver /<br/>BackgroundJobStore / SessionSnapshotStore(署名非破壊Redact)<br/>(D-801, D-806, D-808, D-810〜D-812, D-817)"]

    WP2 --> WP4["WP-4 (develop: WP-2 & WP-3 統合担当)<br/>packages/agent_runtime コアセッション統合:<br/>KernelBootstrap 3モード・VFS ACL・stateRootDir配線 /<br/>ModelResolver 6段階+Policy / ContextInspectionService /<br/>alwaysExposeSkillReadTools(TA-06) & SkillUsageTrackerHook /<br/>IsolateWorkerHost 一意WS・ACL継承 / Bootstrap誕生遷移(TA-07) /<br/>LeadAgent 構造化停止 & 孤立 tool_call_id 完全閉鎖<br/>(D-801〜D-807, D-812, D-813, D-816〜D-818)"]
    WP3 --> WP4

    WP4 --> WP5["WP-5 (develop)<br/>packages/agent_runtime 常駐オーケストレーション:<br/>TrajectoryDistiller / 隔離 RetrospectiveRunner(ws-retro) /<br/>BackgroundJobScheduler(persona直列化・conflict_pending・回復) /<br/>ActorSessionManager(SessionKey並行・Clock DI退避・再起動Resume)<br/>(D-801, D-805, D-806, D-808, D-809, D-811, D-813〜D-817)"]

    WP5 --> WP6["WP-6 (develop)<br/>packages/agent_acp デーモン・ACP拡張・CLI統合:<br/>agent_os_daemon カタログ遅延化(TA-05)・安全停止(TA-03) /<br/>AcpServer 単一Queue・Lock共有(TA-01)・boundTask ACL継承 /<br/>status providerQueue(TA-02)・新規 _fm_agent_os/* 6 RPC + growth_event 通知 /<br/>cli/context_inspect_formatter(E3-3) & CLI/REPL 新コマンド群<br/>+ 3 .exe AOT 再ビルド確認(TA-08)<br/>(D-801, D-802, D-804〜D-808, D-811〜D-818)"]

    WP6 --> WP7["WP-7 (tester: 独立総合検証担当)<br/>Step 1: 全 3 .exe 先行再ビルド(TA-08) /<br/>Step 2: 全4パッケージ dart analyze & test + E3-1〜E3-5 & SDK除外起動 /<br/>Step 3: 実バイナリ E2 全5シナリオ観測(E2-1〜E2-5) & E3 構造照合<br/>→ 55_verification_evidence.md 保存<br/>(REQ-01〜REQ-13 / D-801〜D-818)"]

    WP7 --> Acc["独立 fm-dev-acceptance 判定へ引き渡し"]
```

### 1.3 パッケージ・ファイル編集境界マトリクス（同時編集競合ゼロ保証）

共有作業ツリーでの並列実装および順次実装のどちらでもファイル競合が発生しないよう、各 WP の編集許可ファイルを下表のとおり厳格に分離する。

- **並列実行可能な唯一のペアは `WP-2` と `WP-3` である**。両 WP は同じ `packages/agent_drivers` 内で作業するが、再エクスポート用サブバレルを含めて **編集対象ファイル集合が完全に素（`WP-2 ∩ WP-3 = ∅`）** であることを確認済みである（`WP-2` は `lib/fs_jj_drivers.dart` と `lib/llm_drivers.dart` のみを更新し、`WP-3` は `lib/agent_drivers.dart` と `lib/skill_drivers.dart` のみを更新する）。
- **共有作業ツリーで `WP-2` と `WP-3` を同時並列実行する際の運用規律**:
  - 各 worker は自身の担当ファイルと担当新規テストファイルのみを作成・編集・実行し、他方 worker の編集中ファイルに手を触れない。
  - 両者の回収後、**統合担当 `WP-4`（`develop`）** が開始直前に `packages/agent_drivers` 全体の `dart analyze` と全テストを実行して基準版との差分・結合整合を確認してから `packages/agent_runtime` の実装へ進む（直列に `WP-2 → WP-3 → WP-4` と実行する場合は各 WP 完了時点でパッケージ全テストを実行可能）。

| パッケージ | `WP-1`（先行直列） | `WP-2`（`WP-1` 後・`WP-3` と並列可） | `WP-3`（`WP-1` 後・`WP-2` と並列可） | `WP-4`（`WP-2` & `WP-3` 統合・直列） | `WP-5`（`WP-4` 後・直列） | `WP-6`（`WP-5` 後・直列） | `WP-7`（`tester` 独立検証） |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **`packages/agent_kernel`** | **専有（新規 6 + 既存 11 + テスト 3）**:<br>- `lib/agent_kernel.dart`<br>- `lib/src/{execution_roots,persona_manifest,context_assembler,session_key,execution_priority,stop_reason}.dart`（新規）<br>- `lib/src/{vfs_namespace,skill_registry,capability,process_profile,pcb,quota,context_memory,context_pager,audit_logger,syscall_gate}.dart`<br>- `test/{vfs_multilayer_acl_test,context_assembler_test,phase1_to_3_kernel_contracts_test}.dart`（新規） | **編集禁止** | **編集禁止** | **編集禁止** | **編集禁止** | **編集禁止** | 製品・テストコード編集禁止 |
| **`packages/agent_drivers`** | **編集禁止** | **専有 A（新規 6 + 既存 11 + テスト 4）**:<br>- `lib/{fs_jj_drivers,llm_drivers}.dart`<br>- `lib/src/jj/{jj_repository_identity,jj_repository_lock_registry}.dart`（新規）<br>- `lib/src/jj/{jj_driver,jj_workspace_ops}.dart`<br>- `lib/src/context/{execution_roots_resolver,persona_context_loader,project_rules_loader}.dart`（新規）<br>- `lib/src/fs/host_fs_driver.dart`<br>- `lib/src/exec/{exec_policy_config,sys_exec_classifier,win32_job_exec_driver}.dart`<br>- `lib/src/llm/provider_execution_queue.dart`（新規）<br>- `lib/src/llm/{llm_env_loader,models_config,llm_router}.dart`<br>- `test/{execution_roots_and_config_fallback_test,jj_lock_registry_and_workspace_naming_test,vfs_persona_acl_driver_test,provider_execution_queue_test}.dart`（新規） | **専有 B（新規 6 + 既存 4 + テスト 3）**:<br>- `lib/{agent_drivers,skill_drivers}.dart`<br>- `lib/src/skills/{skill_frontmatter_codec,skill_mutation_driver,skill_telemetry_updater,bootstrap_commit_driver}.dart`（新規）<br>- `lib/src/skills/skill_directory_loader.dart`<br>- `lib/src/memory/workspace_page_freshness_checker.dart`<br>- `lib/src/jobs/background_job_store.dart`（新規）<br>- `lib/src/session/session_snapshot_store.dart`（新規）<br>- `test/{five_tier_skills_and_snapshot_test,skill_mutation_validator_test,session_snapshot_and_job_store_test}.dart`（新規） | **編集禁止**（結合上やむを得ない微修正がある場合のみ `WP-2`/`WP-3` 完了後の直列専有で実施可） | **編集禁止** | **編集禁止** | 製品・テストコード編集禁止 |
| **`packages/agent_runtime`** | **編集禁止** | **編集禁止** | **編集禁止** | **専有（新規 3 + 既存 6 + テスト 4）**:<br>- `lib/agent_runtime.dart`<br>- `lib/src/{context_inspection_service,skill_usage_tracker_hook,structured_stop_syscalls}.dart`（新規）<br>- `lib/src/{kernel_bootstrap,process_runner,process_syscalls,isolate_worker_host}.dart`<br>- `lib/src/prompts/agent_prompts.dart`<br>- `test/{context_generation_cache_test,model_resolver_six_stage_and_inspect_test,persona_bootstrap_genesis_test,structured_stop_and_worker_isolation_test}.dart`（新規） | **専有（新規 4 + 既存バレル/補助結線 + テスト 3）**:<br>- `lib/agent_runtime.dart`<br>- `lib/src/{trajectory_distiller,retrospective_runner,background_job_scheduler,actor_session_manager}.dart`（新規）<br>- （必要時のみ `lib/src/kernel_bootstrap.dart` 補助フック調整）<br>- `test/{background_job_queue_and_distiller_test,retrospective_runner_and_maturity_test,actor_session_and_resume_test}.dart`（新規） | **編集禁止** | 製品・テストコード編集禁止 |
| **`packages/agent_acp`** | **編集禁止** | **編集禁止** | **編集禁止** | **編集禁止** | **編集禁止** | **専有（新規 1 + 既存 4 + テスト 2）**:<br>- `bin/agent_os_daemon.dart`<br>- `lib/src/{acp_server,acp_event_mapper}.dart`<br>- `lib/src/cli/context_inspect_formatter.dart`（新規）<br>- `lib/src/cli/acp_cli_runner.dart`<br>- `test/{acp_profiles_skills_and_actor_server_test,cli_context_inspect_and_bot_commands_test}.dart`（新規）<br>※`lib/src/wire/*` と `lib/src/kanban/*` は変更禁止（`E3-4` 保護） | 製品・テストコード編集禁止（`build/*.exe` 再ビルドと `docs/plan_20261129_profiles_and_skills/55_verification_evidence.md` 記録のみ；一時作業物は `.planworks/` 下のみ使用し完了前に削除） |

### 1.4 共通確認ゲートと環境・テスト容易性注意事項（`PT-03` `TA-08` 必須遵守）

1. **古い `build/*.exe` 誤実行防止（最重要・`TA-08`）**:
   - `AcpCliRunner.resolveDaemonLaunch` はリポジトリルートに `build/agent_os_daemon.exe` が存在すると開発用 `dart run` より優先して起動する。また `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` の後半グループは `build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe` を直接実行する。
   - したがって：
     - `WP-6` の単体・統合テスト実装では、CLI サブプロセステスト時は明示 `--daemon` 指定または in-process `AcpServer` を用い、かつ `packages/agent_acp/test` 全体を実行する前に **必ず下記 3 本の `dart compile exe` を先行実行して `build/*.exe` を最新化する**。
     - 最終検証 **`WP-7`（`tester`）では、いかなるテスト・`E2` 実機観測コマンドよりも前の Step 1 として、必ず全 3 本の単体 AOT `.exe` 再ビルド（`build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`）を実行する**。
   ```powershell
   mise exec -- dart compile exe packages/agent_acp/bin/agent_os_daemon.dart -o build/agent_os_daemon.exe
   mise exec -- dart compile exe packages/agent_acp/bin/acp_cli_client.dart -o build/acp_cli_client.exe
   mise exec -- dart compile exe packages/agent_acp/bin/acp_kanban_app.dart -o build/acp_kanban_app.exe
   ```
   > **注記**: [42_spec_actor_queue_and_resume.md](./42_spec_actor_queue_and_resume.md) §6.3・[30_requirement.md](./30_requirement.md) `REQ-13` および `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` の定義どおり、リポジトリの正式エントリポイントと出力先は上記 **`build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe`** の 3 本である。
2. **Windows 管理者権限不要の NTFS ジャンクション検証（`REQ-02` / `TA-08`）**:
   - Windows 通常権限環境では `Link.createSync`（シンボリックリンク作成）が特権不足（`errno = 1314`）となる場合があるため、`REQ-02` のリンク迂回防止テスト（`WP-1` および `WP-2`）には、管理者権限不要で常に動作する **NTFS ディレクトリジャンクション（`cmd /c mklink /J <linkDir> <targetDir>`）** を用いた `deniedSubpaths` / `readOnlySubpaths`（未作成子ファイル書込含む）迂回拒否ケースを必ず含める。
3. **各 WP 完了ごとの必須品質・純粋性ゲート**:
   - 各実装 WP（`WP-1`〜`WP-6`）の完了時には毎回必ず以下を実行し、すべてパスしてから次 WP へ引き渡す：
     1. ワークスペース全体の静的解析：`mise exec -- dart analyze`（エラー・警告 `0` 件）
     2. 自動純粋性静的検査 `E3-1`〜`E3-5`：
        `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "Stage 3 E3 Automated Architecture & Purity Checks"`
     3. 該当パッケージの新規テストおよび既存テスト全件非回帰確認（並列実行中の共有ツリーでは担当テストファイル、直列点 `WP-1`, `WP-4`, `WP-5`, `WP-6` ではパッケージ全件）。
4. **`jj 0.47.1` サンドボックス実行時の注意（`PT-02` Q1 実測知見）**:
   - 環境変数を独自構築して `jj` を呼ぶテストでは、親プロセスの `APPDATA`（`%APPDATA%\jj\repos\` メタデータ参照先）を継承するか書き込み可能な一時ディレクトリを設定すること。また `jj workspace add --no-colocate <dest>` 実行前には親ディレクトリ `.agent_os/ws` を事前作成すること。

### 1.5 現時点で開始できる作業と開始条件一覧（leader 配賦判断用）

| WP ID | 担当専門役 | 計画承認（`implement` 開始）時点の着手可否 | 開始条件（先行完了が必須の WP） |
| :---: | :---: | :--- | :--- |
| **`WP-1`** | `fm-dev-develop` | **即時開始可能** | なし（基準ソース版 `95a387a8...` から直ちに着手可） |
| **`WP-2`** | `fm-dev-develop` | 開始不可（`WP-1` 待ち） | `WP-1` 完了・結果照合済み（`WP-3` と同時並列実行可） |
| **`WP-3`** | `fm-dev-develop` | 開始不可（`WP-1` 待ち） | `WP-1` 完了・結果照合済み（`WP-2` と同時並列実行可） |
| **`WP-4`** | `fm-dev-develop`（統合担当） | 開始不可（`WP-2` & `WP-3` 待ち） | `WP-2` と `WP-3` の**両方**が完了・結果照合済み |
| **`WP-5`** | `fm-dev-develop` | 開始不可（`WP-4` 待ち） | `WP-4` 完了・結果照合済み |
| **`WP-6`** | `fm-dev-develop` | 開始不可（`WP-5` 待ち） | `WP-5` 完了・結果照合済み |
| **`WP-7`** | `fm-dev-tester` | 開始不可（`WP-6` 待ち） | `WP-6` 完了・結果照合済み（全実装完了後） |

---

## 2. REQ・設計項目 ID・WP 網羅対応マトリクス（`90_status.md` 転記正本）

> **受け入れ判定に関する規律**: 各 WP の完了条件は専門作業の成果と統合・観測成立を確認するものであり、**WP の完了報告だけで REQ の `Acceptance: pass` にはならない**。最終合否は実装・試験から独立した `fm-dev-acceptance` が [30_requirement.md](./30_requirement.md) §2 の受入条件・確認方法と対象版照合に基づいて判定する。

### 2.1 `REQ-01` 〜 `REQ-17` × WP 対応表（全 17 件網羅）

| REQ ID | 状態 | 対象設計 ID | `90_status.md` `WP` 列転記値 | 証跡区分 | 各 WP における役割分担 |
| :---: | :---: | :--- | :--- | :---: | :--- |
| **`REQ-01`** | `今回実装` | `D-801, D-802, D-803` | `WP-1, WP-2, WP-4, WP-6, WP-7` | `E1, E2` | `WP-1`: `ExecutionRoots`・監査レコード属性<br>`WP-2`: `JjRepositoryIdentity`・`ExecutionRootsResolver`・2 層設定フォールバック単体 `E1`<br>`WP-4`: `KernelBootstrap` 3 モード・誤読防止・`stateRootDir` 結線<br>`WP-6`: CLI/ACP `--bot-home`・`--persona`・`context inspect` 配線<br>`WP-7`: 全体回帰 `E1` ＋ 実バイナリ `context inspect` 観測 `E2-1` |
| **`REQ-02`** | `今回実装` | `D-801, D-804` | `WP-1, WP-2, WP-4, WP-5, WP-6, WP-7` | `E1` | `WP-1`: `VfsNamespace` 多層 ACL・`withSkillsMount`/`withWorkspaceHostRoot` ACL 保持・NTFS ジャンクション・`deriveForChild` 単体 `E1`<br>`WP-2`: `HostFsDriver`・`SysExecClassifier`・`Win32JobExecDriver` 境界強制 `E1`<br>`WP-4`: フェーズ別 `VfsAclPolicyBuilder` と `IsolateWorkerHost` 子ワーカー継承 `E1`<br>`WP-5`: `RetrospectiveRunner` ACL 適用確認<br>`WP-6`: `AcpServer._onSessionPrompt` の `boundTask`（`stack_*`）切替時 ACL 継承 `E1`<br>`WP-7`: 全パッケージ回帰 `E1` |
| **`REQ-03`** | `今回実装` | `D-801, D-805` | `WP-1, WP-2, WP-4, WP-6, WP-7` | `E1, E3` | `WP-1`: `PersonaManifest`・`ContextAssembler`・前処理/トランケート単体 `E1`<br>`WP-2`: `PersonaContextLoader`・`ProjectRulesLoader` `E1`<br>`WP-4`: Segment 2 劣化/成長通知・Clock DI 世代更新境界 `E1`<br>`WP-6`: `_fm_agent_os/context_reload`・CLI `/reload`<br>`WP-7`: 回帰 `E1` ＋ `agent_kernel` 純粋性 `E3` |
| **`REQ-04`** | `今回実装` | `D-801, D-806` | `WP-1, WP-3, WP-4, WP-6, WP-7` | `E1` | `WP-1`: `SkillManifest` snapshot/maturity 型・`withLiveLearnedSkill`<br>`WP-3`: 5 階層 `SkillDirectoryLoader`・CSpace 一貫検査・`snapshotContent` 返却・`sys_mem_pagein` 対応 `E1`<br>`WP-4`: `alwaysExposeSkillReadTools` (`TA-06`)・`SkillUsageTrackerHook` `E1`<br>`WP-6`: `_fm_agent_os/skills_list`・CLI `/skills`<br>`WP-7`: 全パッケージ回帰 `E1` |
| **`REQ-05`** | `今回実装` | `D-801, D-807` | `WP-1, WP-2, WP-4, WP-6, WP-7` | `E1, E2` | `WP-1` / `WP-2`: `PersonaManifest` モデル属性・`ModelsConfig` 2 層解決<br>`WP-4`: `ModelResolver` 6 段階＋`ModelPolicy`＋`fallbackModel`・`ContextInspectionService` `E1`<br>`WP-6`: デーモン起動カタログ遅延化 (`TA-05`)・ACP `_fm_agent_os/context_inspect`・CLI `context inspect`・REPL `/context` `E1`<br>`WP-7`: HTTP 通信 `0` 回の実バイナリ `context inspect` 観測 `E2-1` |
| **`REQ-06`** | `今回実装` | `D-801, D-808, D-809` | `WP-3, WP-5, WP-6, WP-7` | `E1` | `WP-3`: 原子的 `BackgroundJobStore` `E1`<br>`WP-5`: `PARENT_TURN_ENDED` 独立 `BackgroundJobScheduler`・発火粒度・`TrajectoryDistiller`・再起動回復・`dispose()` 安全停止 `E1`<br>`WP-6`: `AcpServer` 常駐接続・終了連携<br>`WP-7`: 全パッケージ回帰 `E1` |
| **`REQ-07`** | `今回実装` | `D-801, D-804, D-810` | `WP-1, WP-3, WP-5, WP-7` | `E1, E3` | `WP-1`: `CapRight.skillGrow` と通常/子プロファイル非付与境界<br>`WP-3`: 7 専用システムコールと `SkillMutationDriver` Kernel Validator（境界値・昇格拒否・英日類似度・偽装除去）`E1`<br>`WP-5`: `RetrospectiveRunner` 専属 PCB 結線<br>`WP-7`: 回帰 `E1` ＋ 権限非付与構造 `E3` |
| **`REQ-08`** | `今回実装` | `D-801, D-805, D-806, D-808, D-811, D-814` | `WP-1, WP-3, WP-5, WP-6, WP-7` | `E1, E2` | `WP-1`: `SkillMaturityEvaluator` 純粋昇格判定式<br>`WP-3`: `SkillTelemetryUpdater`（昇格コミット含む）<br>`WP-5`: 隔離 `RetrospectiveRunner` (`ws-retro-<jobId>`)・`[growth:<personaId>]` 本線統合・手戻り `[Suspect Tentative Skill]` 注入 `E1`<br>`WP-6`: `_fm_agent_os/reflect` (`wait: true`)・`_fm_agent_os/growth_timeline`・`_fm_agent_os/growth_event`・CLI `/reflect`, `/skills`, `/growth`, `/reload`<br>`WP-7`: 実バイナリ成長完走・`ws` 回収・次セッション反映観測 `E2-3` |
| **`REQ-09`** | `今回実装` | `D-801, D-804, D-812` | `WP-3, WP-4, WP-5, WP-6, WP-7` | `E1, E2` | `WP-3`: `BootstrapCommitDriver`（同一ターン再入拒否 `TA-07`・`[genesis:default]`）<br>`WP-4`: 未初期化自動検知・`bootstrapGenesisInstruction`・次ターン Mode B 自動遷移 `E1`<br>`WP-5` / `WP-6`: `ActorSessionManager` / CLI `--bot-home` 連携<br>`WP-7`: 新規空 `jj` リポジトリでの実バイナリ誕生コミット＆代表 Bot 遷移観測 `E2-2` |
| **`REQ-10`** | `今回実装` | `D-801, D-808, D-811, D-813, D-814` | `WP-2, WP-4, WP-5, WP-6, WP-7` | `E1, E3` | `WP-2`: `JjRepositoryLockRegistry`・`JjDriver(sharedMutex)` (`E3-2` 維持)・`JjWorkspaceOps` 一意命名 `E1`<br>`WP-4`: `IsolateWorkerHost` `ws-<sessionShort>-p<pid>` 並列非衝突 `E1`<br>`WP-5`: `personaId` 直列化・手編集競合 `conflict_pending` 本線非汚染 `E1`<br>`WP-6`: デーモン単一 `JjRepositoryLockRegistry` 共有配線<br>`WP-7`: 並列ストレス `E1` ＋ `E3-2` 純粋性・共有配線確認 `E3` |
| **`REQ-11`** | `今回実装` | `D-801, D-815, D-816` | `WP-1, WP-2, WP-4, WP-5, WP-6, WP-7` | `E1, E2` | `WP-1`: `SessionKey`・`ExecutionPriority`<br>`WP-2`: `ProviderExecutionQueue`・`maxConcurrentRequests`・`LlmRouter` 1-step 調停 `E1`<br>`WP-4`: セッション/子ワーカー優先度伝播<br>`WP-5`: `ActorSessionManager` 異キー並行・同一排他・Clock DI アイドル退避復元 `E1`<br>`WP-6`: デーモン単一キュー共有 (`TA-01`)・`_fm_agent_os/status` `providerQueue` (`TA-02`)<br>`WP-7`: 実デーモン並列度 `1` での 1-step 境界 `high` 割り込み観測 `E2-4` |
| **`REQ-12`** | `今回実装` | `D-801, D-803, D-806, D-815, D-817` | `WP-1, WP-3, WP-4, WP-5, WP-6, WP-7` | `E1, E2` | `WP-1`: `StopReason`・7 カウンタ/`PageTable`/`JjTxContext` 復元 API<br>`WP-3`: 署名非破壊 `SessionSnapshotStore` JSONL `E1`<br>`WP-4`: `sys_request_input` / `sys_report_blocked`・孤立 `tool_call_id` 完全閉鎖 `E1`<br>`WP-5`: `ActorSessionManager` Suspend/Resume 復元・異常系ガード `E1`<br>`WP-6`: ACP `turnSummary`・`_fm_agent_os/session_resume` (`TA-04`)・CLI `--resume-session` / `/answer`<br>`WP-7`: 実 `agent_os_daemon.exe` Kill ＆別 PID 再起動（`pid1 != pid2`）Resume 完走観測 `E2-5` |
| **`REQ-13`** | `今回実装` | `D-801, D-802, D-803, D-805, D-807, D-813, D-816, D-818` | `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7` | `E1, E3` | `WP-1`〜`WP-6`: モード A 100% 互換・7 プロバイダキャッシュ Prefix 不変・各段階 `dart analyze` & `E3-1`〜`E3-5` 維持<br>`WP-7`: 全 3 `.exe` AOT ビルド・全 4 パッケージ `dart analyze` & `dart test`・SDK 除外単体起動＆NDJSON 純度検証 `E1, E3` |
| **`REQ-14`** | `後続移管` | `-` | `-` | `-` | Phase 4 別プラン対象（今回 WP 割当なし；既存オンメモリ `StackedTaskManager` 互換は `REQ-13` で維持） |
| **`REQ-15`** | `後続移管` | `-` | `-` | `-` | Phase 4 別プラン対象（今回 WP 割当なし） |
| **`REQ-16`** | `後続移管` | `-` | `-` | `-` | Phase 4 別プラン対象（今回 WP 割当なし；既存親子 `QuotaLedger` 保存則は `REQ-13` で維持） |
| **`REQ-17`** | `後続移管` | `-` | `-` | `-` | Phase 4 別プラン対象（今回 WP 割当なし；既存 `acp_kanban_app.exe` と `E3-4` は `REQ-13` で維持） |

### 2.2 設計項目 ID（`D-801` 〜 `D-818`）網羅カバー表（全 18 件漏れなし確認）

| 設計 ID | 設計項目概要 | 主実装 WP | 統合・総合検証 WP |
| :---: | :--- | :--- | :--- |
| **`D-801`** | 4 パッケージ責務境界・`E3-1`〜`E3-5` 純粋性・共通エラーコード／ACP 拡張規約 | `WP-1`〜`WP-6` | `WP-7` |
| **`D-802`** | 3 運用モード `ExecutionRoots` と `JjRepositoryIdentity`（`<ws>/.jj` 基準解決・誤読防止） | `WP-1`, `WP-2` | `WP-4`, `WP-6`, `WP-7` |
| **`D-803`** | `.env`/`models.json` 二層フォールバック・`exec_policy.json` 境界・Bot `stateRootDir` 集約 | `WP-1`, `WP-2` | `WP-4`, `WP-7` |
| **`D-804`** | `VfsNamespace` 多層 Path ACL・`SysExecClassifier` 連携・フェーズ別境界強制 | `WP-1`, `WP-2` | `WP-4`, `WP-5`, `WP-6`, `WP-7` |
| **`D-805`** | `PersonaManifest` 先勝ち抽出・6 スロット `ContextAssembler`・前処理/トランケート・世代更新制御 | `WP-1`, `WP-2`, `WP-4` | `WP-5`, `WP-6`, `WP-7` |
| **`D-806`** | 5 階層スキル探索・CSpace 一貫フィルタ・`snapshotContent`・常時ツール登録 (`TA-06`)・利用追跡・`pagein` | `WP-1`, `WP-3`, `WP-4` | `WP-6`, `WP-7` |
| **`D-807`** | `ModelResolver` 6 段階＋`ModelPolicy`・起動カタログ遅延化 (`TA-05`)・無通信 `context inspect` 3 経路 | `WP-4`, `WP-6` | `WP-7` |
| **`D-808`** | `PARENT_TURN_ENDED` 独立の永続 `BackgroundJobQueue`・発火粒度・再起動回復・`dispose()` 安全停止 | `WP-3`, `WP-5` | `WP-6`, `WP-7` |
| **`D-809`** | 決定論的 `TrajectoryDistiller`（目標・発動/疑義スキル・摩擦・`jj diff --stat`・秘密マスク） | `WP-5` | `WP-7` |
| **`D-810`** | `CapRight.skillGrow` 最小権限分離・専用システムコール 7 種・`SkillMutationDriver` Kernel Validator | `WP-1`, `WP-3` | `WP-5`, `WP-7` |
| **`D-811`** | 隔離 `RetrospectiveRunner` (`ws-retro-<jobId>`)・`[growth:<personaId>]` 統合・成熟度自動昇格・CLI 成長確認 | `WP-1`, `WP-3`, `WP-5`, `WP-6` | `WP-7` |
| **`D-812`** | 未初期化 Bot ホーム Bootstrap モード・`sys_persona_bootstrap_commit` 再入防止・次ターン遷移 (`TA-07`) | `WP-3`, `WP-4` | `WP-5`, `WP-6`, `WP-7` |
| **`D-813`** | `JjRepositoryLockRegistry`（`.jj/repo` 実体共有 `AsyncMutex`・`E3-2` 準拠）と一意 `jj workspace` 命名 | `WP-2` | `WP-4`, `WP-5`, `WP-6`, `WP-7` |
| **`D-814`** | `BackgroundJobScheduler` の `personaId` 直列化と First-Class Conflict `conflict_pending` 安全保留 | `WP-5` | `WP-6`, `WP-7` |
| **`D-815`** | `SessionKey(personaId, contextId)` `ActorSessionManager`（並行実行・同一排他・Clock DI 退避復元） | `WP-1`, `WP-5` | `WP-6`, `WP-7` |
| **`D-816`** | デーモン単一共有 `ProviderExecutionQueue` (`TA-01`)・1-step 境界割り込み・`status` `providerQueue` (`TA-02`) | `WP-1`, `WP-2` | `WP-4`, `WP-5`, `WP-6`, `WP-7` |
| **`D-817`** | 構造化停止 `StopReason` / 2 syscall・孤立 `tool_call_id` 閉鎖・署名非破壊 `SessionSnapshotStore` & 再起動 Resume (`TA-04`) | `WP-1`, `WP-3`, `WP-4`, `WP-5`, `WP-6` | `WP-7` |
| **`D-818`** | モード A 100% 後方互換・7 プロバイダキャッシュ Prefix 不変性・`E3-1`〜`E3-5`・単体 AOT 3 `.exe` 完結 | `WP-1`〜`WP-6` | `WP-7` |

---

## 3. 作業パッケージ詳細（`WP-1` 〜 `WP-7`）

### WP-1: Ring 0 `packages/agent_kernel` 純粋契約・多層 VFS ACL・コンテキスト合成・権限/状態復元基盤

- **WP-ID / 担当役 / 目的 / 対応 REQ・設計 ID**:
  - `WP-1` / 担当役: `fm-dev-develop`
  - 目的: 最上流の Ring 0 純粋パッケージ `packages/agent_kernel` に、Phase 1〜3 で必要となるすべての純粋型契約、6 スロット `ContextAssembler`、`VfsNamespace` 多層 ACL、`SkillManifest` スナップショット＆成熟度判定、`CapRight.skillGrow`、ならびに永続 Suspend/Resume 用のカウンタ・`PageTable`・`JjTxContext` スナップショット復元 API を一括整備する。
  - 対応 REQ: `REQ-01`, `REQ-02`, `REQ-03`, `REQ-04`, `REQ-05`, `REQ-07`, `REQ-08`, `REQ-11`, `REQ-12`, `REQ-13`
  - 対応設計 ID: `D-801`, `D-802`, `D-803`, `D-804`, `D-805`, `D-806`, `D-810`, `D-811`, `D-815`, `D-816`, `D-817`, `D-818`
- **必要な入力・参照版**:
  - 基準ソース版: Git / Jujutsu `HEAD` commit `95a387a8a0c90cd4c60e7f6a3947dd9b6680eb5b`
  - 仕様正本:
    - [40_specification.md](./40_specification.md) §1 (`D-801`), §4.1, §5
    - [42_spec_context_and_skills.md](./42_spec_context_and_skills.md) §1.1 (`D-802`), §2.2 (`D-803`), §3.1 (`D-804`), §4.1〜§4.3 (`D-805`), §5.1 (`D-806`), §7
    - [42_spec_retrospective_and_bootstrap.md](./42_spec_retrospective_and_bootstrap.md) §3.1 (`D-810`), §4.3 (`D-811`)
    - [42_spec_actor_queue_and_resume.md](./42_spec_actor_queue_and_resume.md) §3.1 (`D-815`), §4.1 (`D-816`), §5.1 & §5.3 (`D-817`), §6 (`D-818`)
  - 実測リファレンス: [personas_skills_and_session_resume.md](../cheatsheet/personas_skills_and_session_resume.md) §2.1（カウンタ・`PageTable` 結合条件）, §3.2（`E3-1` 禁止パターン）
- **変更する範囲と維持する振る舞い**:
  - 編集許可範囲（`packages/agent_kernel/` 配下のみに完全限定）:
    - 新規: `lib/src/execution_roots.dart`, `lib/src/persona_manifest.dart`, `lib/src/context_assembler.dart`, `lib/src/session_key.dart`, `lib/src/execution_priority.dart`, `lib/src/stop_reason.dart`
    - 変更: `lib/agent_kernel.dart`, `lib/src/vfs_namespace.dart`, `lib/src/skill_registry.dart`, `lib/src/capability.dart`, `lib/src/process_profile.dart`, `lib/src/pcb.dart`, `lib/src/quota.dart`, `lib/src/context_memory.dart`, `lib/src/context_pager.dart`, `lib/src/audit_logger.dart`, `lib/src/syscall_gate.dart`
    - 新規テスト: `test/vfs_multilayer_acl_test.dart`, `test/context_assembler_test.dart`, `test/phase1_to_3_kernel_contracts_test.dart`
  - 編集禁止境界: `packages/agent_drivers/`, `packages/agent_runtime/`, `packages/agent_acp/` 配下すべて、および `packages/agent_kernel/pubspec.yaml` の依存追加。
  - 維持する振る舞い:
    - `E3-1` 完全遵守（`yaml`/`http`/`win32`/`html`/上位パッケージ依存ゼロ、コード・文字列・インラインコメント内の裸の単語 `stdout` および `HttpClient`/`HttpServer` ゼロ）。
    - 既存コンストラクタ・メソッドへの追加引数はすべて任意名前付き引数（後方互換既定値付き）とし、未変更の上位 3 パッケージがそのままコンパイル通過すること。
- **作る成果**:
  1. `execution_roots.dart` (`[D-802]`): `ExecutionMode`, `SessionRunPhase`, `ExecutionRoots`（`isValidPersonaId`, `stateRootDir`, `toJson`/`fromJson`）。
  2. `persona_manifest.dart` & `context_assembler.dart` (`[D-805]`): `PersonaManifest`、`MarkdownSlotPreprocessor`（BOM・Frontmatter・コードフェンス外限定 HTML コメント除去）、6 スロット固定順 `ContextAssembler`（各上限値、`70% + marker + 20%` 決定論的トランケート、`<episodic_memory authority="reference_only">` 定型ガード文、空スロット省略、`CompiledContextSnapshot`）。
  3. `vfs_namespace.dart` (`[D-804]`): `deniedSubpaths`（`EACCES: PROTECTED_PERSONA_PATH`）・`readOnlySubpaths`（書込時 `EACCES: READ_ONLY_SUBPATH`、読取許可）、最深既存祖先からのシンボリックリンク／ジャンクション実体解決境界検査、`shouldSkipEntry`（`deniedSubpaths` スキップ、`readOnlySubpaths` 非スキップ）、`isDeniedPattern`、`deriveForChild` 単調和集合継承、ならびに `withSkillsMount` における `deniedSubpaths` / `readOnlySubpaths` / `allowedWorkspaceSubpaths` の完全保持修正およびワークスペースルート差替コピーメソッド `withWorkspaceHostRoot` の追加。
  4. `skill_registry.dart` (`[D-806]`, `[D-811]`): `SkillMaturity`, `SkillScope`, `SkillTelemetryStats`、`SkillManifest` の後方互換拡張フィールド（`snapshotContent`, `snapshotSha256` 等）、`SkillRegistry.withLiveLearnedSkill`、および `SkillMaturityEvaluator.shouldPromoteTentativeToVerified`。
  5. `capability.dart` & `process_profile.dart` (`[D-810]`): `CapRight.skillGrow` 追加、`stage2ForbiddenChildRights` / `stage3ForbiddenChildRights` への登録、`stage1/2/3LeadAgent` および全 `ProcessProfileId` への非付与維持。
  6. `session_key.dart` (`[D-815]`), `execution_priority.dart` (`[D-816]`), `stop_reason.dart` (`[D-817]`): `SessionKey`（`canonicalKey`, `encodedFileStem`）、`ExecutionPriority`（`high > normal > low`）、`StopReason`・`PendingInputRequest`・`BlockReport`。
  7. 監査・優先度伝播・状態復元 API (`[D-803]`, `[D-805]`, `[D-816]`, `[D-817]`):
     - `audit_logger.dart`: `personaId`, `targetWorkspaceDir` 任意属性出力（`null` 時は既存 JSONL 完全互換）。
     - `pcb.dart`, `quota.dart`, `syscall_gate.dart`: `ProcessControlBlock.executionPriority`、`SyscallContext` / `SyscallExecutionContext` の優先度伝播、`SyscallGate` の `seqCounter` 取得・復元、`JjTxContext.toJson` / `restoreFromJson`、`QuotaConsumption`（`totalSyscallsExecuted`, `totalTokensUsed`, `costMicroUsdUsed`）の `toJson` / `restoreFromJson`。
     - `context_memory.dart` & `context_pager.dart`: `updateSystemInstructionAtGenerationBoundary`、`VirtualContextMemory`（`_currentTurnNumber`, `CanonicalTurn` 全 4 派生型：`CanonicalUserTurn`, `CanonicalAssistantTurn`, `CanonicalToolResultTurn`, **`CanonicalSummaryTurn`**）および `PageTable`（`_nextHistorySeq`, `_nextSwapSeq`, `_swappedDirtyPagesTotal`, `CleanPageSourceMeta` / `DirtySwapMeta` を保持する Evicted Clean / Swapped Dirty エントリを含む全 `ContextPage`）の `toJson` / `restoreFromSnapshot`。
  8. 単体テスト 3 本（`REQ-02` の Windows 管理者権限不要 `cmd /c mklink /J` ディレクトリジャンクション迂回拒否テストおよび `withSkillsMount` / `withWorkspaceHostRoot` 実行後の多層 ACL 非脱落テスト、`REQ-03` 全スロット `cap` vs `cap + 1` 境界、`REQ-07` `CapRight.skillGrow` 非付与境界、`REQ-08` 昇格境界 `2->3` & `66.7% vs 75.0%`、`REQ-12` `CanonicalSummaryTurn` を含む全 4 種ターン・`DirtySwapMeta` / `CleanPageSourceMeta`・`QuotaConsumption`・カウンタ＆`PageTable` 往復復元を含む）。
- **開始条件・依存**: なし（即時開始可能）。
- **完了条件・確認方法（`E1`, `E3`）**:
  - `mise exec -- dart analyze`（全 4 パッケージでエラー・警告 `0` 件）。
  - `mise exec -- dart test packages/agent_kernel/test`（新規 3 ファイル＋既存全ファイル通過）。
  - `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "Stage 3 E3 Automated Architecture & Purity Checks"`（`E3-1`〜`E3-5` 通過）。
- **統合先・後続への引き渡し**:
  - `WP-2`（`develop`）および `WP-3`（`develop`）へ引き渡す（同時並列開始または順次開始が可能）。
- **未実施・未解決**: 実行前に決めることなし。

---

### WP-2: `packages/agent_drivers` 共有 `jj` ロック・一意ワークスペース命名・設定/コンテキストローダー・多層 ACL ドライバ・`ProviderExecutionQueue`

- **WP-ID / 担当役 / 目的 / 対応 REQ・設計 ID**:
  - `WP-2` / 担当役: `fm-dev-develop`
  - 目的: `RetrospectiveRunner` やマルチアクター統合に先立ち、`packages/agent_drivers` 内に `.jj/repo` 実体解決とデーモン共有ロック（`JjRepositoryIdentity`, `JjRepositoryLockRegistry`, `JjDriver(sharedMutex)`, `JjWorkspaceOps` 一意命名）、`ExecutionRoots`/ペルソナ/規約ローダー、2 層設定フォールバック、`HostFsDriver`/`SysExecClassifier`/`Win32JobExecDriver` 多層 ACL 強制、および `ProviderExecutionQueue`＋`LlmRouter` 1 ステップ調停を実装する。
  - 対応 REQ: `REQ-01`, `REQ-02`, `REQ-03`, `REQ-05`, `REQ-10`, `REQ-11`, `REQ-13`
  - 対応設計 ID: `D-801`, `D-802`, `D-803`, `D-804`, `D-805`, `D-813`, `D-816`, `D-818`
- **必要な入力・参照版**:
  - `WP-1` 完了・照合済みの作業ツリー
  - 仕様正本:
    - [40_specification.md](./40_specification.md) §1 (`D-801`), §4.1〜§4.2, §5
    - [42_spec_context_and_skills.md](./42_spec_context_and_skills.md) §1.2〜§1.3 (`D-802`), §2.1 (`D-803`), §3.1 (`D-804`), §4.1 (`D-805`), §7
    - [42_spec_actor_queue_and_resume.md](./42_spec_actor_queue_and_resume.md) §1.1〜§1.3 (`D-813`), §4.2〜§4.3 (`D-816`), §6 (`D-818`), §7
  - 実測リファレンス: [personas_skills_and_session_resume.md](../cheatsheet/personas_skills_and_session_resume.md) §1（`<ws>/.jj` 相対ポインタ解決・`.agent_os/ws` 事前作成）, §3.2（`E3-2` `final AsyncMutex _mutex` 単一宣言制約）
- **変更する範囲と維持する振る舞い**:
  - 編集許可範囲（`WP-3` 編集ファイルと 100% 素な `packages/agent_drivers/` サブセットのみ）:
    - バレル変更: `lib/fs_jj_drivers.dart`, `lib/llm_drivers.dart`（※`lib/agent_drivers.dart` と `lib/skill_drivers.dart` は `WP-3` 専有のため編集禁止）
    - 新規: `lib/src/jj/jj_repository_identity.dart`, `lib/src/jj/jj_repository_lock_registry.dart`, `lib/src/context/execution_roots_resolver.dart`, `lib/src/context/persona_context_loader.dart`, `lib/src/context/project_rules_loader.dart`, `lib/src/llm/provider_execution_queue.dart`
    - 変更: `lib/src/jj/jj_driver.dart`, `lib/src/jj/jj_workspace_ops.dart`, `lib/src/fs/host_fs_driver.dart`, `lib/src/exec/exec_policy_config.dart`, `lib/src/exec/sys_exec_classifier.dart`, `lib/src/exec/win32_job_exec_driver.dart`, `lib/src/llm/llm_env_loader.dart`, `lib/src/llm/models_config.dart`, `lib/src/llm/llm_router.dart`
    - 新規テスト: `test/execution_roots_and_config_fallback_test.dart`, `test/jj_lock_registry_and_workspace_naming_test.dart`, `test/vfs_persona_acl_driver_test.dart`, `test/provider_execution_queue_test.dart`
  - 編集禁止境界: `WP-3` 専有ファイル群（`lib/{agent_drivers,skill_drivers}.dart`, `lib/src/skills/*`, `lib/src/memory/workspace_page_freshness_checker.dart`, `lib/src/jobs/*`, `lib/src/session/*`）、および他 3 パッケージすべて。
  - 維持する振る舞い:
    - **`E3-2` 厳守**: `jj_driver.dart` の `final AsyncMutex _mutex` 宣言は厳密に **1 箇所のみ**（コンストラクタ初期化リスト `_mutex = sharedMutex ?? AsyncMutex()`）とし、`JjRepositoryLockRegistry` 側で `final AsyncMutex _mutex` というフィールド名を使わないこと。
    - `JjWorkspaceOps.workspaceNameForPid(pid)` は `sessionShortId` 省略時に従来どおり `'ws-$pid'` を返し、既存 `jj_workspace_merge_stacked_test.dart` を無修正で通過させること（`[D-813]` §1.3）。
    - `LlmEnvLoader` の `processEnvironment` 最優先契約・`SecretRedactor` 自動登録、および直接 `stdout` 出力ゼロ（`E3-3`）を維持すること。
- **作る成果**:
  1. `jj_repository_identity.dart` & `jj_repository_lock_registry.dart` (`[D-802]`, `[D-813]`): `<ws>/.jj` ディレクトリ基準の有界ポインタ追跡（深さ上限 4・循環検知・`\\?\` 事前除去・`store/` 実在検査）と `canonicalStoreKey` 単位の FIFO `AsyncMutex` 共有レジストリ。
  2. `jj_driver.dart` & `jj_workspace_ops.dart` (`[D-813]`): `sharedMutex` / `lockRegistry` 注入、`sessionShortId`（8 文字 `[a-z0-9]{8}`）、`ws-<sessionShortId>-p<pid>`、`ws-retro-<jobId>`、`ws-card-<cardId>` 命名ヘルパと `.agent_os/ws` 親ディレクトリ事前作成。
  3. `execution_roots_resolver.dart`, `persona_context_loader.dart`, `project_rules_loader.dart` (`[D-802]`, `[D-805]`): 3 モード解決、`isTargetDerivedFromAgentHome` による `<targetWorkspaceDir>/AGENTS.md` 誤読防止、`profile.yaml > AGENTS.md > SOUL.md` 先勝ち抽出と不正 YAML Fail-Closed 拒否。
  4. `llm_env_loader.dart`, `models_config.dart`, `exec_policy_config.dart` (`[D-803]`, `[D-816]`): `.env` / `models.json` の `agentHomeDir` 二層フォールバック、`!isTargetDerivedFromAgentHome` 時の `exec_policy.json` 非持ち込み境界、および `maxConcurrentRequests`（ローカル系既定 `1` / クラウド系既定 `4`、非正整数時は警告＋既定値維持）。
  5. `host_fs_driver.dart`, `sys_exec_classifier.dart`, `win32_job_exec_driver.dart` (`[D-804]`): 直接パターン `isDeniedPattern` の `EACCES: PROTECTED_PERSONA_PATH`、広域 `glob`/`grep` 非露出、`readOnlySubpaths` への書込・`workingDir`・`-o`/`--output` 出力・インプレース変更コマンドの `EACCES: READ_ONLY_SUBPATH` 拒否。
  6. `provider_execution_queue.dart` & `llm_router.dart` (`[D-816]`): `(priority DESC, arrivalSeq ASC)` 調停、待機中 `CancellationToken` 即時 `ECANCELLED` 離脱、`snapshotStatus()`（`maxObservedInFlight` 含む）、および `buildLlmChatSyscallDefinition` での 1 ステップ単位 `acquire`/`release`。
  7. 新規テスト 4 本（実 `jj workspace add --no-colocate` 派生同一性、`cmd /c mklink /J` ジャンクション経由ドライバ/exec ACL 拒否、本線＋派生 WS 並列 `JjDriver` 直列化、並列度 `1` での `high > normal > low` 順序獲得と待機キャンセルを含む）。
- **開始条件・依存**: `WP-1` が完了・回収済みであること（`WP-3` と同時並列実行可能）。
- **完了条件・確認方法（`E1`, `E3`）**:
  - `mise exec -- dart analyze`（エラー・警告 `0` 件）。
  - 新規テスト 4 本＋関連既存テスト（`jj_workspace_merge_stacked_test.dart`, `exec_policy_and_classifier_test.dart`, `win32_job_exec_test.dart`, `models_config_and_catalog_test.dart` 等；直列実行時は `packages/agent_drivers/test` 全件）がすべてパスすること。
  - `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "Stage 3 E3 Automated Architecture & Purity Checks"`（特に `E3-2` `jj_driver.dart` 単一 `_mutex` 検査通過）。
- **統合先・後続への引き渡し**:
  - 統合担当 `WP-4`（`develop`）へ引き渡す。
- **未実施・未解決**: 実行前に決めることなし。

---

### WP-3: `packages/agent_drivers` 5 階層スキルスナップショット・専用 7 システムコール＆Kernel Validator・永続ジョブ/セッションストア

- **WP-ID / 担当役 / 目的 / 対応 REQ・設計 ID**:
  - `WP-3` / 担当役: `fm-dev-develop`
  - 目的: `packages/agent_drivers` 内に YAML Frontmatter コーデック、5 階層 `SkillDirectoryLoader`（`snapshotContent` 保持）と `sys_mem_pagein`（`sys_skill_read` 対応）、`CapRight.skillGrow` 専用 7 システムコール＆Kernel Validator（`SkillMutationDriver`）、成熟度テレメトリ更新器、Bootstrap 初回コミットドライバ、および原子的 `BackgroundJobStore` / 署名非破壊 `SessionSnapshotStore` を実装する。
  - 対応 REQ: `REQ-04`, `REQ-06`, `REQ-07`, `REQ-08`, `REQ-09`, `REQ-12`, `REQ-13`
  - 対応設計 ID: `D-801`, `D-806`, `D-808`, `D-810`, `D-811`, `D-812`, `D-817`, `D-818`
- **必要な入力・参照版**:
  - `WP-1` 完了・照合済みの作業ツリー
  - 仕様正本:
    - [40_specification.md](./40_specification.md) §1 (`D-801`), §3.1, §4.1, §4.3, §5
    - [42_spec_context_and_skills.md](./42_spec_context_and_skills.md) §5.2〜§5.4 (`D-806`), §7
    - [42_spec_retrospective_and_bootstrap.md](./42_spec_retrospective_and_bootstrap.md) §1.2 (`D-808`), §3.2〜§3.3 (`D-810`), §4.3 (`D-811`), §5.2 (`D-812`), §6
    - [42_spec_actor_queue_and_resume.md](./42_spec_actor_queue_and_resume.md) §5.3 (`D-817` JSONL スキーマ＆署名非破壊 `SecretRedactor`), §7
  - 実測リファレンス: [personas_skills_and_session_resume.md](../cheatsheet/personas_skills_and_session_resume.md) §2.1(2)〜(4)（`rawReasoningDetails` 署名保護・`PageTable` 全保存・`sys_mem_pagein` `case 'sys_skill_read':`）
- **変更する範囲と維持する振る舞い**:
  - 編集許可範囲（`WP-2` 編集ファイルと 100% 素な `packages/agent_drivers/` サブセットのみ）:
    - バレル変更: `lib/agent_drivers.dart`, `lib/skill_drivers.dart`（※`lib/fs_jj_drivers.dart` と `lib/llm_drivers.dart` は `WP-2` 専有のため編集禁止）
    - 新規: `lib/src/skills/skill_frontmatter_codec.dart`, `lib/src/skills/skill_mutation_driver.dart`, `lib/src/skills/skill_telemetry_updater.dart`, `lib/src/skills/bootstrap_commit_driver.dart`, `lib/src/jobs/background_job_store.dart`, `lib/src/session/session_snapshot_store.dart`
    - 変更: `lib/src/skills/skill_directory_loader.dart`, `lib/src/memory/workspace_page_freshness_checker.dart`
    - 新規テスト: `test/five_tier_skills_and_snapshot_test.dart`, `test/skill_mutation_validator_test.dart`, `test/session_snapshot_and_job_store_test.dart`
  - 編集禁止境界: `WP-2` 専有ファイル群（`lib/{fs_jj_drivers,llm_drivers}.dart`, `lib/src/jj/*`, `lib/src/context/*`, `lib/src/fs/*`, `lib/src/exec/*`, `lib/src/llm/*`）、および他 3 パッケージすべて。
  - 維持する振る舞い:
    - 既存の `SkillDirectoryLoader.load({..., bool captureSnapshot = false})` の既定動作を維持し、既存 `skills_and_hooks_test.dart` のホストファイル削除 `ENOENT` テストを 100% 無修正で通過させること（`[D-806]` §5.2）。
    - `SkillTelemetryUpdater` と `BootstrapCommitDriver` は `JjDriver` をコンストラクタ注入で受け取る設計とし、ランタイム（`WP-4`/`WP-5`）から `JjRepositoryLockRegistry` 共有ロック付き `JjDriver` をそのまま渡せるようにすること。
- **作る成果**:
  1. `skill_frontmatter_codec.dart` & `skill_directory_loader.dart` (`[D-806]`): 5 階層 `loadForExecutionRoots`（`captureSnapshot: true` 既定、サブ Bot への代表 `<agentHomeDir>/skills` 非継承、`!isTargetDerivedFromAgentHome` 第 5 層条件、First-Win `DUPLICATE_SHADOWED`）と `SkillSyscallDriver.readSkill` のスナップショット一貫返却。
  2. `workspace_page_freshness_checker.dart` (`[D-806]` §5.4): `buildMemPageinSyscallDefinition` への `case 'sys_skill_read':` 追加、および `snapshotSha256` ベース鮮度判定。
  3. `skill_mutation_driver.dart` (`[D-810]`): `CapRight.skillGrow` 必須の専用システムコール 7 種（`sys_skill_noop`, `sys_skill_create`, `sys_skill_patch`, `sys_skill_consolidate`, `sys_skill_propose_shared`, `sys_memory_journal_append`, `sys_memory_consolidate`）と Kernel Validator（CSpace Ceiling `SKILL_CAPABILITY_ESCALATION_DENIED`、`200` 文字 / `300` 行 / `12,000` 文字厳密境界、英語単語＋日本語 CJK Bigram Jaccard 類似度 `SIMILAR_SKILL_EXISTS`、`tentative` の `propose_shared` 拒否、偽装 Frontmatter ストリップ、許可リソースパス検査）。
  4. `skill_telemetry_updater.dart` (`[D-811]`) & `bootstrap_commit_driver.dart` (`[D-812]`): 非 LLM カウンタ更新＋`tentative -> verified` 自動昇格 `[growth:<personaId>] promote:` コミット、および `sys_persona_bootstrap_commit`（`_committed || SOUL.md exists` 同一ターン 2 回目含む `EPERM` 再入拒否 `TA-07`、文字数/空検証、`[genesis:default]` コミット確定）。
  5. `background_job_store.dart` (`[D-808]`) & `session_snapshot_store.dart` (`[D-817]`): `.tmp`＋`rename` 原子的 JSON/JSONL 保存、`index.json` 管理、全 4 種 `CanonicalTurn`（`CanonicalUserTurn`, `CanonicalAssistantTurn`, `CanonicalToolResultTurn`, **`CanonicalSummaryTurn`**）および `QuotaConsumption`（`totalSyscallsExecuted`, `totalTokensUsed`, `costMicroUsdUsed`）の保存・復元、ならびに選択的 `SecretRedactor` マスク（`CanonicalUserTurn.text`, `CanonicalAssistantTurn.{content, thoughtText}`, `CanonicalToolCall.arguments`, `CanonicalToolResultTurn.content`, **`CanonicalSummaryTurn.text`**, `page` レコードの **`CleanPageSourceMeta.replayArgs`**, および `rawReasoningDetails` 内平文フィールドをマスクしつつ、暗号署名フィールド `signature` / `thoughtSignature` / `thought_signature` / `encrypted_content` / `reasoning.encrypted.data` は 1 バイトも変質させず保護）。
  6. 新規テスト 3 本（5 階層優先順・CSpace 4 経路一貫除外・Run 中ホスト `SKILL.md` 編集/削除時の本文＆`pagein` 不変、7 syscall 全正常系＆全境界値/異常系、`CanonicalSummaryTurn` を含む全 4 種ターン・`CleanPageSourceMeta.replayArgs` 秘密マスク・`sk-...` 入り Base64 署名非破壊保存・7 カウンタ/`PageTable`/`QuotaConsumption` JSONL 往復・破損 JSONL 異常系を含む）。
- **開始条件・依存**: `WP-1` が完了・回収済みであること（`WP-2` と同時並列実行可能）。
- **完了条件・確認方法（`E1`, `E3`）**:
  - `mise exec -- dart analyze`（エラー・警告 `0` 件）。
  - 新規テスト 3 本＋関連既存テスト（`skills_and_hooks_test.dart`, `workspace_page_freshness_test.dart`, `dirty_swap_store_test.dart` 等；直列実行時は `packages/agent_drivers/test` 全件）がすべてパスすること。
  - `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "Stage 3 E3 Automated Architecture & Purity Checks"`。
- **統合先・後続への引き渡し**:
  - 統合担当 `WP-4`（`develop`）へ引き渡す。
- **未実施・未解決**: 実行前に決めることなし。

---

### WP-4: `packages/agent_runtime` コアセッション統合（`KernelBootstrap`・6 段階 `ModelResolver`・`ContextInspectionService`・Bootstrap 誕生・構造化停止）

- **WP-ID / 担当役 / 目的 / 対応 REQ・設計 ID**:
  - `WP-4` / 担当役: `fm-dev-develop`（**`WP-2` & `WP-3` 統合担当**）
  - 目的: `WP-2` と `WP-3` のドライバ成果を結合確認した上で、`packages/agent_runtime` の単一セッション基盤（`KernelBootstrap`, `LeadAgent`, `ModelResolver`, `ContextInspectionService`, `SkillUsageTrackerHook`, `IsolateWorkerHost`, Bootstrap Genesis, `sys_request_input` / `sys_report_blocked` と孤立 `tool_call_id` 閉鎖）を統合実装する。
  - 対応 REQ: `REQ-01`, `REQ-02`, `REQ-03`, `REQ-04`, `REQ-05`, `REQ-09`, `REQ-10`, `REQ-11`, `REQ-12`, `REQ-13`
  - 対応設計 ID: `D-801`〜`D-807`, `D-812`, `D-813`, `D-816`, `D-817`, `D-818`
- **必要な入力・参照版**:
  - `WP-2` および `WP-3` の**両方**が完了・照合済みの作業ツリー
  - 仕様正本:
    - [40_specification.md](./40_specification.md) §1 (`D-801`), §3.1, §4.1〜§4.3
    - [42_spec_context_and_skills.md](./42_spec_context_and_skills.md) §1〜§7 (`D-802`〜`D-807`)
    - [42_spec_retrospective_and_bootstrap.md](./42_spec_retrospective_and_bootstrap.md) §5 (`D-812`), §6 (`REQ-09`)
    - [42_spec_actor_queue_and_resume.md](./42_spec_actor_queue_and_resume.md) §1 (`D-813`), §4.1 & §4.3 (`D-816`), §5.2 (`D-817` 孤立 `tool_call_id` 完全閉鎖), §6 (`D-818`)
- **変更する範囲と維持する振る舞い**:
  - 編集許可範囲（`packages/agent_runtime/` 配下）:
    - 新規: `lib/src/context_inspection_service.dart`, `lib/src/skill_usage_tracker_hook.dart`, `lib/src/structured_stop_syscalls.dart`
    - 変更: `lib/agent_runtime.dart`, `lib/src/kernel_bootstrap.dart`, `lib/src/process_runner.dart`, `lib/src/process_syscalls.dart`, `lib/src/isolate_worker_host.dart`, `lib/src/prompts/agent_prompts.dart`
    - 新規テスト: `test/context_generation_cache_test.dart`, `test/model_resolver_six_stage_and_inspect_test.dart`, `test/persona_bootstrap_genesis_test.dart`, `test/structured_stop_and_worker_isolation_test.dart`
  - 編集禁止境界: `packages/agent_kernel/`, `packages/agent_acp/` 配下（`packages/agent_drivers/` も原則変更なし；`WP-2`/`WP-3` 結合上の軽微な型調整が必要な場合のみ直列専有で実施し報告すること）。
  - 維持する振る舞い:
    - **`E3-2` / `E3-3` 厳守**: `process_runner.dart`（`LeadAgent`）と `prompts/agent_prompts.dart` は `agent_drivers` を一切 import しない。`child_isolate_bootstrap.dart` / `sub_agent_worker.dart` に `JjDriver` / `jj_driver` の語を含めない。直接 `stdout` 出力を行わない。
    - **モード A 100% 互換 (`[D-818]`)**: `--bot-home` 未指定時、Segment 0 プロンプト文字列・公開 32 ツール配列・トークン数が既存実装とバイト単位で一致すること。
- **作る成果**:
  1. **統合前事前確認（`WP-2` + `WP-3` 結合ゲート）**: 着手直後に `packages/agent_drivers/test` 全件を実行し、`WP-2` と `WP-3` の結合に不整合がないことを確認する。
  2. `process_runner.dart` (`[D-805]`, `[D-807]`, `[D-817]`):
     - `ModelResolver` 6 段階優先順＋`ModelPolicy` 強制検証＋`personaFallbackModel` 切替（暗黙降格禁止 `EINVAL: MODEL_NOT_ALLOWED_BY_POLICY`）。
     - `LeadAgent.runTurn` での `sys_request_input` / `sys_report_blocked` 早期正常停止と、同一ステップ後続未実行ツール全件への `SKIPPED_DUE_TO_TURN_SUSPEND` 合成 `CanonicalToolResultTurn` 付与による **孤立 `tool_call_id` 完全閉鎖**。
     - `_turnCounter` / `_canonicalCallSeq` の取得・復元 API、および初回ターン Segment 2 `[Context Truncation Notice]`・保留 `[Growth Notice]` 注入。
  3. `process_syscalls.dart`, `skill_usage_tracker_hook.dart`, `structured_stop_syscalls.dart`, `prompts/agent_prompts.dart` (`[D-806]`, `[D-811]`, `[D-812]`, `[D-817]`):
     - モード B / C での `alwaysExposeSkillReadTools: true` 常時登録（`TA-06`）、`SkillUsageTrackerHook`、`sys_request_input` / `sys_report_blocked` 定義・スキーマ、および `bootstrapGenesisInstruction` / `retrospectiveInstruction`。
  4. `isolate_worker_host.dart` (`[D-804]`, `[D-813]`, `[D-816]`):
     - `JjWorkspaceOps.sessionShortId(task.sessionId)` による `ws-<sessionShort>-p<pid>` 割当、`JjRepositoryLockRegistry` 共有ミューテックス適用、`isolatedBaseNs` への親 `deniedSubpaths`/`readOnlySubpaths`/`allowedWorkspaceSubpaths` 単調継承、および Ring 3 子ワーカー `ExecutionPriority`（通常 `normal` / 内省配下 `low`）伝播。
  5. `kernel_bootstrap.dart` & `context_inspection_service.dart` (`[D-802]`〜`[D-807]`, `[D-812]`, `[D-813]`, `[D-816]`, `[D-817]`):
     - 3 モード `ExecutionRoots` 解決、フェーズ別 `VfsAclPolicyBuilder`、6 スロット `ContextAssembler`、5 階層 `SkillDirectoryLoader(captureSnapshot: true)`、`stateRootDir`（監査ログ・Dirty Swap・IoPayloadCapper）一元化、共有 `JjRepositoryLockRegistry` & `ProviderExecutionQueue` 配線、Clock DI 世代更新＆`reloadContext()`、未初期化 Mode B の Bootstrap Phase 自動起動＋次ターン開始境界での Mode B 自動遷移（`TA-07`）、および HTTP 通信ゼロの `ContextInspectionService`。
  6. 新規テスト 4 本（Clock DI 世代更新とモード A 一致、6 段階 `ModelResolver` 全境界＆`ContextInspectionService`、Bootstrap `[genesis:default]`＆同一ターン再入 `EPERM`＆次ターン Mode B 遷移 `TA-07`、構造化停止時の孤立 `tool_call_id` ゼロ＆同一リポジトリ 2 セッション並列 `WorkspaceWorker` `pid==2` 非衝突・`jj op log` 無分岐を含む）。
- **開始条件・依存**: `WP-2` と `WP-3` の両方が完了・回収済みであること。
- **完了条件・確認方法（`E1`, `E3`）**:
  - `mise exec -- dart analyze`（全 4 パッケージでエラー・警告 `0` 件）。
  - `mise exec -- dart test packages/agent_drivers/test` および `mise exec -- dart test packages/agent_runtime/test`（既存全件＋新規 4 本すべて通過）。
  - `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "Stage 3 E3 Automated Architecture & Purity Checks"`。
- **統合先・後続への引き渡し**:
  - `WP-5`（`develop`）へ引き渡す。
- **未実施・未解決**: 実行前に決めることなし。

---

### WP-5: `packages/agent_runtime` 常駐オーケストレーション（`TrajectoryDistiller`・`RetrospectiveRunner`・`BackgroundJobScheduler`・`ActorSessionManager`）

- **WP-ID / 担当役 / 目的 / 対応 REQ・設計 ID**:
  - `WP-5` / 担当役: `fm-dev-develop`
  - 目的: 既に完成している `JjRepositoryLockRegistry`・`ProviderExecutionQueue`（`WP-2`）・`SkillMutationDriver`・永続ストア（`WP-3`）・`KernelBootstrap`（`WP-4`）の上に、親ターンから独立した `BackgroundJobScheduler`、決定論的 `TrajectoryDistiller`、隔離 `RetrospectiveRunner`（`personaId` 直列化・First-Class Conflict `conflict_pending` 保留・成熟度自動昇格）、および `SessionKey` 常駐 `ActorSessionManager`（並行実行・アイドル退避・永続 Suspend/Resume）を実装する。
  - 対応 REQ: `REQ-02`, `REQ-06`, `REQ-07`, `REQ-08`, `REQ-09`, `REQ-10`, `REQ-11`, `REQ-12`, `REQ-13`
  - 対応設計 ID: `D-801`, `D-805`, `D-806`, `D-808`, `D-809`, `D-811`, `D-813`, `D-814`, `D-815`, `D-816`, `D-817`
- **必要な入力・参照版**:
  - `WP-4` 完了・照合済みの作業ツリー
  - 仕様正本:
    - [40_specification.md](./40_specification.md) §4.2（ロック獲得階層・相互ネスト禁止）, §4.3（状態失効・回復契約）
    - [42_spec_retrospective_and_bootstrap.md](./42_spec_retrospective_and_bootstrap.md) §1 (`D-808`), §2 (`D-809`), §4 (`D-811`), §6 (`REQ-06`, `REQ-08`)
    - [42_spec_actor_queue_and_resume.md](./42_spec_actor_queue_and_resume.md) §2 (`D-814`), §3 (`D-815`), §4 (`D-816`), §5.3〜§5.4 (`D-817`), §7 (`REQ-10`〜`REQ-12`)
- **変更する範囲と維持する振る舞い**:
  - 編集許可範囲（`packages/agent_runtime/` 配下のみ）:
    - 新規: `lib/src/trajectory_distiller.dart`, `lib/src/retrospective_runner.dart`, `lib/src/background_job_scheduler.dart`, `lib/src/actor_session_manager.dart`
    - 変更: `lib/agent_runtime.dart`（および必要最小限の `lib/src/kernel_bootstrap.dart` 補助接続のみ）
    - 新規テスト: `test/background_job_queue_and_distiller_test.dart`, `test/retrospective_runner_and_maturity_test.dart`, `test/actor_session_and_resume_test.dart`
  - 編集禁止境界: `packages/agent_kernel/`, `packages/agent_drivers/`, `packages/agent_acp/` 配下すべて。
  - 維持する振る舞い:
    - **非デッドロック階層厳守 (`[D-801]` §4.2)**: `JjRepositoryLockRegistry` のミューテックス保持中に `ProviderExecutionQueue.acquire`（LLM 推論）を絶対に呼ばず、逆に `ProviderExecutionQueue` リース保持中に `JjRepositoryLockRegistry` を獲得しないこと。
- **作る成果**:
  1. `trajectory_distiller.dart` (`[D-809]`): LLM 不使用・上限 `3200` トークン以内の決定論的抽出（目標・結果・`activatedSkills`・`[Suspect Tentative Skill: <name>]`・摩擦イベント最大 16 件・編集ファイルと `jj diff --stat`）および全フィールド `SecretRedactor` 適用。
  2. `retrospective_runner.dart` (`[D-811]`, `[D-814]`):
     - 共有 `JjRepositoryLockRegistry` を通じた `ws-retro-<jobId>`（`.agent_os/ws/retro_<jobId>`）作成、専属 Ring 2 `CapRight.skillGrow` PCB（Retrospective `VfsNamespace` ACL、`ExecutionPriority.low` on 共有 `ProviderExecutionQueue`）での実行。
     - `noop`/無変更時の空コミット非生成、変更時の `[growth:<personaId>] <action>: <targetSummary> (origin: <originSessionId>, job: <jobId>)` 記述、`ws-retro-<jobId>` 内での先行 `jj rebase` ＋ `inspectConflictsNonDestructive` 検査による **本線非汚染統合 / 競合時 `conflict_pending` 安全保留（本線 `@` `hasConflicts == false` 維持）**、および `finally` での 100% `ws-retro-<jobId>` 忘却・削除回収。
  3. `background_job_scheduler.dart` (`[D-808]`, `[D-811]`, `[D-814]`):
     - `PARENT_TURN_ENDED` に影響されない常駐スケジューラ、`(canonicalAgentHomeKey, personaId)` 単位の FIFO 直列化（同時最大 `1` 件）、モード A 不発火・雑談不発火（`activatedSkills` 非 LLM テレメトリ＆`tentative -> verified` 昇格判定のみ）・Clock DI 実質タスク後アイドル発火・`/rollback`（`rework_count` 加算＋`suspectTentativeSkills`）＆`reflect(wait: true)` 即時発火。
     - 起動時 `recoverJobsForAgentHome`（二重統合防止検査＋残存 `ws-retro-*` 清掃＋再スケジュール）および `dispose()` クリーン中断（`status: "pending"` 原子的書き戻し、`TA-03`）。
     - 成長完了時の同一 `personaId` アクティブセッションへの `withLiveLearnedSkill` オーバーレイ登録＋`[Growth Notice]` キューイング＋成長イベントコールバック。
  4. `actor_session_manager.dart` (`[D-815]`, `[D-816]`, `[D-817]`):
     - `SessionKey(personaId, contextId)` 管理、異なるセッション間の非同期並行実行、同一セッション同時実行 `ECONFLICT: PROMPT_ALREADY_ACTIVE` 即排他、Clock DI `sweepIdleSessions()` 退避と `index.json` 透過再ロード。
     - `SessionSnapshotStore` を用いた元の `sessionId` / `sessionUuid`・7 単調カウンタ・全 `CanonicalTurn`・全 `ContextPage`・`JjTxContext`（`TxState.active` 引き継ぎ）の完全復元による Resume 実行と異常系ガード（`SESSION_SNAPSHOT_NOT_FOUND`, `CORRUPTED_SESSION_SNAPSHOT`, `WORKSPACE_MISSING_ON_RESUME`, `SESSION_NOT_SUSPENDED`）。
  5. 新規テスト 3 本（`PARENT_TURN_ENDED` 独立完走・雑談/タスク発火境界・再起動回復・`dispose()`、`ws-retro-*` 統合＆回収・`2->3` / `66.7% vs 75.0%` 昇格・`personaId` 直列化・手編集競合 `conflict_pending` 本線無傷、異 `SessionKey` 並行＆1-step 境界 `high` 先行割り込み＆7 カウンタ/`PageTable`/`JjTxContext` Suspend/Resume 完全往復を含む）。
- **開始条件・依存**: `WP-4` が完了・回収済みであること。
- **完了条件・確認方法（`E1`, `E3`）**:
  - `mise exec -- dart analyze`（全 4 パッケージでエラー・警告 `0` 件）。
  - `mise exec -- dart test packages/agent_runtime/test`（既存全件＋`WP-4`/`WP-5` 新規 7 本すべて通過）。
  - `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "Stage 3 E3 Automated Architecture & Purity Checks"`。
- **統合先・後続への引き渡し**:
  - `WP-6`（`develop`）へ引き渡す。
- **未実施・未解決**: 実行前に決めることなし。

---

### WP-6: `packages/agent_acp` デーモン単一共有配線・ACP `_fm_agent_os/*` 拡張・CLI `context inspect` ＆成長/再開コマンド統合

- **WP-ID / 担当役 / 目的 / 対応 REQ・設計 ID**:
  - `WP-6` / 担当役: `fm-dev-develop`
  - 目的: `packages/agent_acp` において `agent_os_daemon`（起動時カタログ遅延化 `TA-05`・`dispose()` 安全停止 `TA-03`）、`AcpServer`（デーモン単一 `ProviderExecutionQueue` / `JjRepositoryLockRegistry` / `BackgroundJobScheduler` / `ActorSessionManager` 配線 `TA-01`、`boundTask` ワークスペース切替時の多層 ACL 継承 `D-804`、`_fm_agent_os/status` `providerQueue` 露出 `TA-02`、新規 `_fm_agent_os/*` 6 RPC＋`_fm_agent_os/growth_event` 通知）、および `acp_cli_client`（`context inspect` サブコマンド、Bot フラグ、`/context`, `/reload`, `/skills`, `/growth`, `/reflect`, `/answer`）を統合実装し、AOT 3 `.exe` ビルドの通過まで確認する。
  - 対応 REQ: `REQ-01`, `REQ-02`, `REQ-03`, `REQ-04`, `REQ-05`, `REQ-06`, `REQ-08`, `REQ-09`, `REQ-10`, `REQ-11`, `REQ-12`, `REQ-13`
  - 対応設計 ID: `D-801`, `D-802`, `D-804`, `D-805`, `D-806`, `D-807`, `D-808`, `D-811`, `D-812`, `D-813`, `D-814`, `D-815`, `D-816`, `D-817`, `D-818`
- **必要な入力・参照版**:
  - `WP-5` 完了・照合済みの作業ツリー
  - 仕様正本:
    - [40_specification.md](./40_specification.md) §1 (`D-801`), §3.2（ACP v1 メソッド・通知・CLI 一覧）, §5（JSON-RPC エラーマッピング）
    - [42_spec_context_and_skills.md](./42_spec_context_and_skills.md) §3.1 (`D-804`), §6.2〜§6.3 (`D-807`, `TA-05`)
    - [42_spec_retrospective_and_bootstrap.md](./42_spec_retrospective_and_bootstrap.md) §4.4 (`D-811`, `TA-03`)
    - [42_spec_actor_queue_and_resume.md](./42_spec_actor_queue_and_resume.md) §3〜§6 (`D-815`〜`D-818`, `TA-01`, `TA-02`, `TA-04`)
  - 実測リファレンス: [personas_skills_and_session_resume.md](../cheatsheet/personas_skills_and_session_resume.md) §3.2（`E3-3`, `E3-4`, `E3-5` 境界）
- **変更する範囲と維持する振る舞い**:
  - 編集許可範囲（`packages/agent_acp/` のデーモン・サーバ・CLI 層のみ）:
    - 新規: `lib/src/cli/context_inspect_formatter.dart`（※必ず `lib/src/cli/` 配下に置き、`lib/agent_acp.dart` からは export しないことで `E3-3` / `E3-4` を保護する）
    - 変更: `bin/agent_os_daemon.dart`, `lib/src/acp_server.dart`, `lib/src/acp_event_mapper.dart`, `lib/src/cli/acp_cli_runner.dart`
    - 新規テスト: `test/acp_profiles_skills_and_actor_server_test.dart`, `test/cli_context_inspect_and_bot_commands_test.dart`
  - 編集禁止境界: `packages/agent_acp/lib/src/wire/*` および `packages/agent_acp/lib/src/kanban/*`, `bin/acp_kanban_app.dart`（`E3-4` Pure-Wire 保護）、ならびに他 3 パッケージすべて。
  - 維持する振る舞い:
    - **`E3-3` / `E3-4` / `E3-5` 厳守**: `cli/` 外での `stdout.*` / `: stdout` 使用ゼロ、`kanban` 推移的 import へのエンジン混入ゼロ、CLI ヘルプ・コメントを含む禁止フラグ語彙ゼロ。
    - ACP v1 標準メッセージのルート直下へ独自キーを追加せず、すべて `_meta["fm_agent_os/..."]` または `_fm_agent_os/*` メソッドで表現すること（`session/prompt` のルート `stopReason` は `"end_turn" | "cancelled" | "max_tokens" | "refusal"` を維持、`TA-04`）。
- **作る成果**:
  1. `bin/agent_os_daemon.dart` (`[D-807]`, `[D-808]`, `TA-03`, `TA-05`):
     - `--bot-home <dir>`, `--default-model <model>` 追加。
     - 起動直後の `await catalogService.resolveOptions(...)` を削除して初回 `session/new` 到達時へ遅延化し、`context inspect` 実行時の HTTP 通信 `0` 回を保証（不正 `--model` 指定時の exit code `64` は維持）。
     - 終了時の `await server.dispose()` によるジョブ安全停止・`stdout.flush()`。
  2. `acp_server.dart` & `acp_event_mapper.dart` (`[D-804]`, `[D-807]`, `[D-811]`, `[D-815]`〜`[D-817]`, `TA-01`〜`TA-04`):
     - デーモン単一 `ProviderExecutionQueue`・`JjRepositoryLockRegistry`・`BackgroundJobScheduler`・`ActorSessionManager` の生成と全セッション／子ワーカー／内省ランナーへの共有注入（`TA-01`）。
     - `_onSessionPrompt` の `boundTask != null`（`_meta['fm_agent_os/taskId']` / `stack_*`）ワークスペース切替時に、`VfsNamespace(...)` の素な再構築ではなく `origNamespace.withWorkspaceHostRoot(boundTask.workspaceRoot)` を用いて `deniedSubpaths` / `readOnlySubpaths` / `allowedWorkspaceSubpaths` を完全継承する修正（`[D-804]`）。
     - `session/new`（`fm_agent_os/{agentHomeDir,personaId,contextId,resume}` 対応）、`session/prompt`（`fm_agent_os/priority` 対応、`turnSummary` への `stopReasonDetail`, `suspended`, `pendingInput`, `blockReport` 格納）、`_fm_agent_os/status`（`providerQueue` 露出 `TA-02` および `sessionId` 省略時のデーモン全体診断）。
     - 新規リクエスト `_fm_agent_os/context_inspect`, `_fm_agent_os/context_reload`, `_fm_agent_os/reflect`（既定 `wait: true` `TA-03`）, `_fm_agent_os/skills_list`, `_fm_agent_os/growth_timeline`, `_fm_agent_os/session_resume`（`TA-04`）、および通知 `_fm_agent_os/growth_event`。
  3. `cli/context_inspect_formatter.dart` & `cli/acp_cli_runner.dart` (`[D-807]`, `[D-811]`, `[D-815]`, `[D-817]`):
     - `--bot-home`, `--persona`, `--context-id`, `--default-model`, `--resume-session` オプション（`resolveDaemonLaunch` への引き渡し含む）。
     - サブコマンド `acp_cli_client context inspect [--cwd <d>] [--bot-home <d>] [--persona <id>] [--model <m>] [--json]`（SDK 除外 AOT 単体環境でも `dart run` に依存せず動作すること、`E3-5`）。
     - REPL / `--batch-commands` スラッシュコマンド `/context`, `/reload`, `/skills`, `/growth`, `/reflect`, `/answer <text>`。
  4. 新規テスト 2 本（in-process `AcpServer` での全拡張 RPC・`providerQueue`・`session_resume`・Bot ホームセッションで `stack_create` タスクにバインドした `session/prompt` でも他ペルソナ `MEMORY.md` 拒否と `SOUL.md` 書込拒否が維持される回帰検証・モード A 互換検証、および CLI `context inspect` / スラッシュコマンド検証。サブプロセステストでは明示 `--daemon` または先行再ビルドにより古い `build/*.exe` 誤起動を防止すること `TA-08`）。
- **開始条件・依存**: `WP-5` が完了・回収済みであること。
- **完了条件・確認方法（`E1`, `E3`）**:
  1. `mise exec -- dart analyze`（全 4 パッケージでエラー・警告 `0` 件）。
  2. **`TA-08` 先行 AOT 再ビルド**（`packages/agent_acp/test` 内の `stage3_architecture_and_purity_test.dart` 等が最新バイナリを参照するよう、テスト実行前に必ず全 3 本を再ビルドする）：
     - `mise exec -- dart compile exe packages/agent_acp/bin/agent_os_daemon.dart -o build/agent_os_daemon.exe`
     - `mise exec -- dart compile exe packages/agent_acp/bin/acp_cli_client.dart -o build/acp_cli_client.exe`
     - `mise exec -- dart compile exe packages/agent_acp/bin/acp_kanban_app.dart -o build/acp_kanban_app.exe`
  3. `mise exec -- dart test packages/agent_acp/test`（`stage3_architecture_and_purity_test.dart` の `E3-1`〜`E3-5`＆AOT 単体起動を含む既存全件＋新規 2 本すべて通過）。
- **統合先・後続への引き渡し**:
  - 独立総合検証担当 `WP-7`（`fm-dev-tester`）へ引き渡す。
- **未実施・未解決**: 実行前に決めることなし。

---

### WP-7: 独立総合検証 — 全 3 AOT `.exe` 再ビルド・全パッケージ回帰・`E3` 純粋性照合・実バイナリ `E2` 全 5 シナリオ観測

- **WP-ID / 担当役 / 目的 / 対応 REQ・設計 ID**:
  - `WP-7` / 担当役: `fm-dev-tester`（実装担当 `develop` とは独立した検証専門役）
  - 目的: `WP-1`〜`WP-6` の全実装完了版に対し、Step 1 で全 3 本の単体 AOT `.exe` をクリーン再ビルドした上で、全 4 パッケージの静的解析・自動テスト全件・`E3-1`〜`E3-5` 純粋性＆構造境界照合（`E1`, `E3`）、およびビルド済み実バイナリ＋実 `jj` リポジトリによる `E2` 全 5 シナリオ（`E2-1`〜`E2-5`）を独立実行・観測し、独立 `fm-dev-acceptance` 判定に必要な永続証跡を揃える。
  - 対応 REQ: `REQ-01` 〜 `REQ-13`（`今回実装` 全 13 件）
  - 対応設計 ID: `D-801` 〜 `D-818`（全 18 件）
- **必要な入力・参照版**:
  - `WP-6` 完了・照合済みの作業ツリー（commit / snapshot を記録して対象版を固定）
  - 受入条件・検証範囲正本: [30_requirement.md](./30_requirement.md) §2（`REQ-01`〜`REQ-13`）, §6（検証範囲・対象外）
  - 詳細確認手順参照: [42_spec_context_and_skills.md](./42_spec_context_and_skills.md) §7, [42_spec_retrospective_and_bootstrap.md](./42_spec_retrospective_and_bootstrap.md) §6, [42_spec_actor_queue_and_resume.md](./42_spec_actor_queue_and_resume.md) §7
- **変更する範囲と維持する振る舞い**:
  - 永続証跡の保存先: `docs/plan_20261129_profiles_and_skills/55_verification_evidence.md`（検索文字列アンカー付きでコマンド・対象版・期待結果・実観測結果を記録）および `build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe` ビルド出力。
  - 一時検証ハーネス・隔離リポジトリの扱い: 一時スクリプトや実 `jj` 検証用ディレクトリは `.planworks/wp7_e2/` 配下のみに作成し、検証完了・証跡記録後に不要な一時ファイルを削除すること。
  - 編集禁止境界: `packages/*` 配下の製品コード・テストコード、`90_status.md`、`docs/plan_index.md`（不具合を発見した場合は自分で製品コードを修正せず、再現コマンドと期待/観測結果を leader へ返却する）。
- **作る成果（必須実行順序 Step 1 → Step 2 → Step 3）**:
  1. **Step 1（必須先行 `TA-08`）：全 3 本の単体 AOT `.exe` 再ビルドと生成物確認**:
     - 以下の 3 コマンドを**必ず最初に実行**し、すべて `exitCode == 0` で更新時刻・SHA-256 が最新化されたことを確認する：
       - `mise exec -- dart compile exe packages/agent_acp/bin/agent_os_daemon.dart -o build/agent_os_daemon.exe`
       - `mise exec -- dart compile exe packages/agent_acp/bin/acp_cli_client.dart -o build/acp_cli_client.exe`
       - `mise exec -- dart compile exe packages/agent_acp/bin/acp_kanban_app.dart -o build/acp_kanban_app.exe`
  2. **Step 2（`E1` & `E3` 全体回帰・純粋性・構造境界確認）**:
     - `mise exec -- dart analyze`（全 4 パッケージでエラー・警告 `0` 件）。
     - 全 4 パッケージの `mise exec -- dart test` 全件実行（既存 57 ファイル・383 件＋本計画追加テスト全件成功、`0` skip / `0` fail；`REQ-02` の NTFS ジャンクション `cmd /c mklink /J` ケース実行通過確認を含む）。
     - `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` の個別実行確認（`E3-1`〜`E3-5` 全項目、および `dart`/`mise` を `PATH` から除外した環境での 3 `.exe` 単体起動・NDJSON 純度通過）。
     - 構造確認 `E3` の独立照合（`REQ-03`: `ContextAssembler` / `PersonaManifest` の `agent_kernel` 純粋性、`REQ-07`: 通常 `LeadAgent`・Ring 3 全プロファイルへの `CapRight.skillGrow` 非付与、`REQ-10`: `JjDriver` 単一 `_mutex` と `AcpServer` / `ActorSessionManager` / `RetrospectiveRunner` の `JjRepositoryLockRegistry` 共有配線）。
  3. **Step 3（ビルド済み実バイナリ `build/*.exe` ＋実 `jj` リポジトリによる `E2` 全 5 シナリオ実観測）**:
     - **`E2-1`（`REQ-01`, `REQ-05`, `TA-05` — 無通信 `context inspect` と誤読防止）**: ローカル HTTP リクエストカウンタを全 URL に向けた状態で `build/acp_cli_client.exe context inspect` を ① モード A、② 代表 Bot＋`jj workspace add --no-colocate` 派生 `.agent_os/ws/*`（`isTargetDerivedFromAgentHome: true`、代表 `AGENTS.md` 非混入）、③ サブ Bot＋外部 `jj` リポジトリ（`isTargetDerivedFromAgentHome: false`、外部 `AGENTS.md` & `.agents/skills` 合成）で `--json` と整形テキストの双方を実行し、**HTTP 受信数 `== 0`** で全診断項目が出力されることを実観測する。
     - **`E2-2`（`REQ-09`, `TA-07` — Bootstrap 誕生モードと代表 Bot 遷移）**: `SOUL.md` 不在の新規 `jj` リポジトリに対し `build/acp_cli_client.exe --bot-home <repo>`（ローカル HTTP ハーネス接続）を実行し、Bootstrap コミット完了による `{SOUL, AGENTS, MEMORY}.md` 生成・`jj log` の `[genesis:default]` チェンジ確定・次ターンでの通常代表 Bot（Mode B）応答遷移を実観測する。
     - **`E2-3`（`REQ-08`, `TA-03` — 事後内省完走・`[growth:<personaId>]` 本線統合・CLI 成長確認）**: 実 `build/agent_os_daemon.exe` + `build/acp_cli_client.exe` 上で Bot ホーム実質タスク実行 → `/reflect`（`wait: true` 完了待機） → `.agent_os/ws/retro_*` 残存ゼロ確認、`/skills`・`/growth`・`jj log -r 'description(glob:"[growth:*")'` での `[growth:default]` 確認、および次セッション `context inspect` での `<skill_catalog>` 反映を実観測する。
     - **`E2-4`（`REQ-11`, `TA-01`, `TA-02` — 並列度 `1` での 1 ステップ境界優先割り込み）**: 実 `build/agent_os_daemon.exe`（`local-ollama` 並列度 `1` ローカル HTTP ハーネス）上で複数ステップの低優先度ジョブの Step 1 実行中に高優先度対話 `session/prompt` を送信し、`_fm_agent_os/status` の `providerQueue['local-ollama']` で `maxObservedInFlight == 1` を維持したまま Step 1 完了直後（低優先度 Step 2 より前）に対話推論が先行ディスパッチ・応答完了し、続いて低優先度ジョブの残りステップが完走することを実観測する。
     - **`E2-5`（`REQ-12`, `TA-04` — 実 `agent_os_daemon.exe` プロセス終了・別 PID 再起動を挟む Resume 完走）**: 実 `build/agent_os_daemon.exe`（OS プロセス `pid1`）上でファイル編集（`TxState.active`）後に `sys_request_input` で `stopReasonDetail: "needs_input"` サスペンドしたことを確認後、**`pid1` プロセスを完全終了し、新規プロセスとして `build/agent_os_daemon.exe`（`pid2 != pid1`）を再起動**した上で `_fm_agent_os/session_resume`（または CLI `--resume-session` / `/answer`）により回答を投入し、再起動前の会話文脈と同一 `workingChangeId`（余分な `jj new` なし）を引き継いで後続作業・`sys_tx_squash` まで完走することを実観測する。
  4. `55_verification_evidence.md` への実行コマンド・対象版・期待結果・実観測結果（`pid1 != pid2` 等）・アンカー文字列の記録と `.planworks/wp7_e2/` クリーンアップ。
- **開始条件・依存**: `WP-6` が完了・回収済みであること。
- **完了条件・確認方法（`E1`, `E2`, `E3`）**:
  - 上記 Step 1〜Step 3 の全項目が未実行・skip・失敗なしで完了し、`docs/plan_20261129_profiles_and_skills/55_verification_evidence.md` に `REQ-01`〜`REQ-13` ごとの参照アンカー付き証跡が保存されていること。
  - 作業完了時点で `packages/*` に未意図の変更がなく、`.planworks/` の一時ファイルが削除済みであること。
- **統合先・後続への引き渡し**:
  - Lv.2 `implement` leader を経由して独立受け入れ担当 `fm-dev-acceptance`（および全 REQ `pass` 後の `fm-dev-release`）へ引き渡す。
- **未実施・未解決**: 実行前に決めることなし。
