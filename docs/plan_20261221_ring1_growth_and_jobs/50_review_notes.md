# 50. 計画レビュー所見・対応履歴（50_review_notes.md）

- **対象プラン**: `docs/plan_20261221_ring1_growth_and_jobs/`（区分: `Full` / 指摘対応モード: `通常`）
- **レビュー対象版**: 初回計画版 `r1`（`PT-05`） → 改訂計画版 `r2`（`PT-07` 差分再レビュー完了・基準ソース版: `git HEAD 63c66d674879b9577bbd7f4e0127c83c413cc777`）
- **対象文書**: `10_claim.md`, `20_app_requirement.md`, `30_requirement.md`, `40_specification.md`, `42_spec_generic_jobs_and_eventbus.md`, `42_spec_agent_growth_service.md`, `42_spec_acp_profiles_and_purity.md`, `41_work_packages.md`, `60_review_packet.md`, `env_manifest.md`（`90_status.md` は参照のみ）
- **次に進みたい作業**: 計画 `ready` を返却し、後続で `fm-dev-implement`（Wave 1 `WP-1A` から開始）を実行できる状態かどうかの判定。

---

## 1. 初回独立計画レビュー結論（`PT-05`・計画版 `r1`）

> **最新結論（`PT-07`・計画版 `r2`）**: 下表の `Must-fix` 4 件（`RV-001`〜`RV-004`）はすべて解消確認済み（残存 `Critical`: **0 件** / 残存 `Must-fix`: **0 件**）。`Suggest` 3 件（`RV-005`〜`RV-007`）は通常モードに従い見送り（`Deferred`）。**計画版 `r2` は `ready`（`fm-dev-implement` Wave 1 `WP-1A` 開始可能）**。詳細は §5 を参照。

### 1.1 総合判定と進行可能範囲

- **判定結論**: **条件付き保留（`Must-fix` 4 件解消後に差分再レビュー → `ready` へ進行可能）**
  - **`Critical`**: **0 件**
  - **`Must-fix`**: **4 件**（`RV-001`, `RV-002`, `RV-003`, `RV-004`）
  - **`Suggest`**: **3 件**（`RV-005`, `RV-006`, `RV-007` — 通常モードのため任意改善・見送り可）
  - **未確認事項（進行阻害となるもの）**: **0 件**
- **進められる範囲（確定済み・変更不要）**:
  - `10_claim.md`, `20_app_requirement.md`, `30_requirement.md`（`REQ-01`〜`REQ-08` 全 8 件、利用者合意 `B-1` 案 2 の 3 段階プロファイル定義）および `env_manifest.md`（基準版・ツールチェーン・テスト資産 212 ファイル・3 `.exe` SHA-256 すべて実測一致）は確定しており、要求の作り直しは不要。
  - 4-Wave・9 WP のボトムアップ閉鎖戦略、Ring 0 差分 0 行・コア固定 45 syscall・60 RPC 維持方針、`E3-1`〜`E3-7` 設計（コア 5 パッケージの `lib/` に対する誤爆 0 件を実コード確認済み）、および `ObserverSystemService` 非破壊互換は妥当である。
- **`fm-dev-implement`（`WP-1A`）開始前に必要な条件**:
  - `RV-001`〜`RV-004` の 4 件について、`40_specification.md` / `42_spec_generic_jobs_and_eventbus.md` / `42_spec_agent_growth_service.md` / `41_work_packages.md` を局所改訂し（`r1 -> r2`）、差分再レビューで解消を確認すること。

### 1.2 所見一覧サマリ

| 所見ID | 指摘レベル | 対象箇所 | 要約 | 状態（`r2` 時点） |
| :--- | :---: | :--- | :--- | :---: |
| **`RV-001`** | `Must-fix` | `40` §4, `42_spec_generic_jobs_and_eventbus` `[D-2502]`/`[D-2503]`/`[D-2505]` | `KanbanSystemService.onLearningEvent` の `drainTrackedTasks()` が `kanban` スコープ固定のため `growth` の追跡タスクを待機できず競合する契約矛盾 | **解消済み（`r2`）** |
| **`RV-002`** | `Must-fix` | `40` §5.2, `42_spec_agent_growth_service` `[D-2507]`, `41` §3.4/§5（`WP-1A`/`WP-1B`/`WP-2B`） | `exec_and_mem_pagein_splits_test.dart`（`SkillMutationValidator`）と `reasoning_effort_runtime_integration_test.dart` L635〜699（`RetrospectiveRunner`）の追従・移設漏れにより Wave 1 コンパイル閉鎖が破綻 | **解消済み（`r2`）** |
| **`RV-003`** | `Must-fix` | `42_spec_agent_growth_service` `[D-2509]`/`[D-2510]`, `42_spec_generic_jobs_and_eventbus` `[D-2502]` | 共有 `BackgroundJobStore` に対する `GrowthStatusInspector` / `GrowthRevertDriver` の `serviceId: 'growth'` フィルタ欠落および `runningJobIdsSnapshot()` キー形式不一致 | **解消済み（`r2`）** |
| **`RV-004`** | `Must-fix` | `42_spec_generic_jobs_and_eventbus` `[D-2502]`, `42_spec_agent_growth_service` `[D-2508]` | `abstract interface class BackgroundJobPort` に `Future<void> dispose()` が未定義であり `GrowthSystemService.dispose()` 仕様と不整合 | **解消済み（`r2`）** |
| **`RV-005`** | `Suggest` | `42_spec_generic_jobs_and_eventbus` `[D-2502]` | `enqueue` の FIFO ミューテックスキー表記の曖昧さ（`(canonicalHome, serviceId, scopeKey)` への一本化推奨） | 見送り（`Deferred` / 通常モード） |
| **`RV-006`** | `Suggest` | `42_spec_generic_jobs_and_eventbus` `[D-2504]`, `42_spec_agent_growth_service` `[D-2509]`/`[D-2510]` | `growth` 非マウント時の `bootstrap -> task`（`persona_bootstrapped` 非送出と Workbench の `session_update` 側 `needsBootstrap` 更新）の期待挙動明文化 | 見送り（`Deferred` / 通常モード） |
| **`RV-007`** | `Suggest` | `41` §3.4/§5/§6, `40` §5.2, `90`（leader 同期） | `persona_syscalls_and_event_bus_test.dart` L895〜1215 の結合アサーション引き継ぎ明示、`41` §6 解決済みメモ整理、`runtime_execution_splits_test.dart` 不要追従整理、`90_status.md` 進行欄同期（`90` 同期は leader 側実施済み） | 見送り（`Deferred` / 通常モード） |

---

## 2. 独立照合結果（実コード `63c66d6`・環境宣言・ID 一意性）

| 照合項目 | 手段 | 結果 | 根拠（実測・検索アンカー） |
| :--- | :--- | :---: | :--- |
| 基準ソース版・ツリー清浄性 | `git rev-parse HEAD`, `git status --short` | **照合済み（一致）** | `63c66d674879b9577bbd7f4e0127c83c413cc777`、未追跡は本プラン配下のみ |
| ツールチェーン版（`env_manifest.md`） | `mise exec -- dart --version`, `jj --version`, `mise --version` | **照合済み（一致）** | Dart `3.14.1` / `jj 0.48.0-7c41378fabc3603d72c4b77fc3ab77cc0aab1412` / `mise 2026.12.10 windows-x64 (2026-12-16)` |
| 基準テスト資産件数（`env_manifest.md`） | `Get-ChildItem packages -Recurse -Filter "*_test.dart"` | **照合済み（一致）** | 全 10 パッケージ計 **212 ファイル**（`acp:36, domain:4, drivers:50, kanban:32, kernel:29, observer:2, runtime:36, shared_board:2, wire:6, workbench:15`） |
| 基準 3 `.exe` サイズ・SHA-256（`env_manifest.md`） | `Get-Item` + `Get-FileHash -Algorithm SHA256` | **照合済み（一致）** | `agent_os_daemon.exe` (`13629440` / `B8397AA1...`)、`acp_cli_client.exe` (`8294400` / `1345CA83...`)、`acp_kanban_app.exe` (`8108032` / `70792857...`) すべて完全一致 |
| ID 一意性（`REQ` / `D-25xx` / `WP`） | 全計画文書走査 | **照合済み（一致）** | `REQ-01`〜`REQ-08`（8 件）、`D-2501`〜`D-2515`（15 件）、`WP-1A`〜`WP-4B`（9 件）すべて定義重複 **0 件** |
| `SystemServiceHost` 実装全数 | `git grep "SystemServiceHost\|ServiceHostRuntime"` | **照合済み（一致）** | 4 ファイル 5 クラス（`AcpServer`, `_ScopedSystemServiceHost`, `_CapturingSystemServiceHost`, `_MockSystemServiceHost`, `_FullStubSystemServiceHost`）が `[D-2503]`・`41` §3.3 と一致 |
| `E3-6` 禁止パターンの誤爆検査 | コア 5 パッケージ `lib/` に対する `git grep` | **照合済み（一致）** | 移設削除対象と `///` コメントを除き、コア 5 パッケージ `lib/` に `[D-2513]` 禁止パターンと衝突する正当シンボル **0 件**（`agent_wire` 例外含む） |
| `Observer` 非破壊互換 | `observer_aggregator.dart`・`observer_integration_test.dart` 実読解 | **照合済み（一致）** | `ObserverAggregator.recordEvent` は既存 `kernel.{llm.io,syscall.audited,turn.completed}` と `kanban.*`/`shared_board.*` のみ集計。新規 `kernel.session.*` / `kernel.bot_home.attached` は無影響 |
| Pure-Wire `agent_workbench` 非マウント耐性 | `bridge_persona_growth_rpc_client.dart`・`bridge_snapshot_builder.dart` 実読解 | **照合済み（一致）** | `BridgeSnapshotBuilder` は `_getGrowthTimeline()` のみ呼び、`getGrowthTimeline()` は `-32601` 捕捉で空配列フォールバック実装済み |
| 移設モジュールのバレル依存 | 移設 16 ファイルの全 `import` と `agent_drivers.dart` / `agent_runtime.dart` 照合 | **照合済み（一致）** | `CasFileEditor`, `JjCliRunner`, `JjDriver`, `JjWorkspaceOps`, `WorkspaceScopedRegistry`, `resolveExistingPersonaIdInBotHome`, `listPersonaIdsInBotHome` 等すべて既存公開バレルから参照可能 |
| 段階的コンパイル閉鎖・契約整合 | `git grep` 全テスト照合＋代表シナリオ反例追跡 | **不一致あり（4 件）** | `RV-001`〜`RV-004` を検出（下記詳細） |

---

## 3. 詳細所見

### `RV-001`（`Must-fix`）

```text
所見ID: RV-001
分類 / 対象版 / 対象箇所: Must-fix / 計画版 r1（基準 63c66d6） / 40_specification.md §4「副作用の許容境界」、42_spec_generic_jobs_and_eventbus.md [D-2502]・[D-2503]・[D-2505]
Evidence class / Evidence: E3 /
  - docs/plan_20261221_ring1_growth_and_jobs/42_spec_generic_jobs_and_eventbus.md:"scopedJobs = _container.backgroundJobEngine.scopeFor(service.serviceId)"
  - docs/plan_20261221_ring1_growth_and_eventbus.md:"await _host.backgroundJobs.drainTrackedTasks();"
  - docs/plan_20261221_ring1_growth_and_eventbus.md:"当該サービスの追跡中短時間タスクを drainTrackedTasks(serviceId: serviceId)"
  - docs/plan_20261221_ring1_growth_and_jobs/42_spec_agent_growth_service.md:"jobPort.trackTask(_handleKanbanLearningConfirmed(event.payload))"
  - docs/plan_20261221_ring1_growth_and_jobs/40_specification.md:"KanbanSystemService（BoardLearningHooks）はイベント発行後に BackgroundJobEngine.drainTrackedTasks() を await する"
未実施・未解決:
  KanbanSystemService が _ScopedSystemServiceHost 経由で受領する `_host.backgroundJobs` は `ScopedBackgroundJobPort(serviceId: 'kanban')` であり、一方 `kanban.learning_confirmed` イベントを購読して `jobPort.trackTask(...)` に非同期テレメトリ更新・ジョブ保存タスクを登録するのは `GrowthSystemService`（`serviceId: 'growth'`）である。
  現行の [D-2502] では `BackgroundJobPort.drainTrackedTasks()` が自サービススコープ（`'kanban'`）のみを待つのかエンジン全体（全サービス）を待つのかが矛盾している。自サービススコープとして実装された場合、`KanbanSystemService.onLearningEvent` の `await _host.backgroundJobs.drainTrackedTasks()` は `'kanban'` の追跡タスク 0 件を見て即座に完了してしまい、`'growth'` 側の `SkillTelemetryUpdater`（`SKILL.md` 更新）および `BackgroundJobStore.save`（`job_*.json` 原子書込）の完了を待たない非同期競合（レースコンディション）が発生する。これは 40_specification.md §4 の副作用境界契約および REQ-02 の確定遷移後テスト（`kanban_growth_eventbus_integration_test.dart`）と直接矛盾する。
次の作業への影響:
  WP-1B（`BackgroundJobEngine` / `ScopedBackgroundJobPort` 実装）および WP-2A（`KanbanSystemService` 実装）で実装者の解釈が割れ、WP-3A の `kanban` ⇄ `growth` 結合テストで `SKILL.md` / `job_*.json` 参照競合が発生する。
対応候補 / 解消を確認する方法:
  [D-2502] の `BackgroundJobPort` に、他サービスのジョブ状態を改変しない読み取り専用の全サービス横断バリア `Future<void> drainAllTrackedTasks()` を追加して自サービス限定の `drainTrackedTasks()`（`dispose()` 用）と明確分離し、[D-2505] の `KanbanSystemService.onLearningEvent` から `await _host.backgroundJobs.drainAllTrackedTasks()` を呼ぶ契約へ更新する（または `BackgroundJobPort.drainTrackedTasks()` を全サービス共通バリアと明文化し、`ScopedBackgroundJobPort.dispose()` のみ内部の `_engine.drainTrackedTasks(serviceId: serviceId)` を呼ぶ契約へ一本化する）。
  差分再レビューで 40 §4・[D-2502]・[D-2505] のメソッド名とスコープ意味の一致を確認する。
```

### `RV-002`（`Must-fix`）

```text
所見ID: RV-002
分類 / 対象版 / 対象箇所: Must-fix / 計画版 r1（基準 63c66d6） / 40_specification.md §5.2、42_spec_agent_growth_service.md [D-2507]、41_work_packages.md §3.4・§5（WP-1A, WP-1B, WP-2B）
Evidence class / Evidence: E3 /
  - packages/agent_drivers/test/exec_and_mem_pagein_splits_test.dart:"SkillMutationValidator rejects leading/trailing newlines and validates directory resources"
  - packages/agent_drivers/test/exec_and_mem_pagein_splits_test.dart:"SkillMutationValidator.collectAndValidateDirectoryResources("
  - packages/agent_runtime/test/reasoning_effort_runtime_integration_test.dart:"RetrospectiveRunner uses target persona preferredReasoningEffort without CLI/session leakage"
  - packages/agent_runtime/test/reasoning_effort_runtime_integration_test.dart:"final runner = RetrospectiveRunner("
  - docs/plan_20261221_ring1_growth_and_jobs/41_work_packages.md:"### WP-1A:"
  - docs/plan_20261221_ring1_growth_and_jobs/41_work_packages.md:"### WP-1B:"
未実施・未解決:
  実コード 63c66d6 の独立 `git grep` により、設計書・WP 一覧から漏れている 2 本の既存テスト依存が判明した：
  1) `packages/agent_drivers/test/exec_and_mem_pagein_splits_test.dart`（L258〜298）は `SkillMutationValidator` を直接呼び出しているが、`WP-1A`（`skill_mutation_validator.dart` 削除・export 撤去）の編集対象にも `WP-2B` の移設元にも記載がない。
  2) `packages/agent_runtime/test/reasoning_effort_runtime_integration_test.dart`（L635〜699）は単なる `BackgroundJobScheduler` 引数渡しではなく、`RetrospectiveRunner` と `BackgroundJobScheduler.triggerReflectNow` を直接実行してペルソナ `preferredReasoningEffort` 適用を検証する独立テストケースを含んでいるが、`WP-1B`・`[D-2507]` では「`BackgroundJobScheduler` 引数を置換」としか扱われておらず、`RetrospectiveRunner` テストケースの分離と `WP-2B` への移設が欠落している。
次の作業への影響:
  - `WP-1A` 完了時の `dart analyze packages/agent_drivers` および `dart test packages/agent_drivers/test` が `exec_and_mem_pagein_splits_test.dart` のコンパイルエラーで停止する。
  - `WP-1B` 完了時の `dart analyze packages/agent_runtime` が `reasoning_effort_runtime_integration_test.dart` L667 の未定義型 `RetrospectiveRunner` で停止し、また移設指示なしに削除されると `REQ-03` AC2（既存内省仕様 100% 維持）の重要回帰カバレッジが失われる。
対応候補 / 解消を確認する方法:
  40 §5.2・42 `[D-2507]`・41 §3.4 & §5（WP-1A / WP-1B / WP-2B）に以下を追記する：
  1) `WP-1A`: `packages/agent_drivers/test/exec_and_mem_pagein_splits_test.dart` から `SkillMutationValidator` テストケースを除去（`SessionSnapshotRedactor` 等は残留）し、`WP-2B` で `packages/agent_growth/test/skill_mutation_validator_test.dart` へ移設する。
  2) `WP-1B`: `packages/agent_runtime/test/reasoning_effort_runtime_integration_test.dart` から `RetrospectiveRunner` の `preferredReasoningEffort` テストケース（L635〜699）を除去し、`WP-2B` で `packages/agent_growth/test/retrospective_runner_and_maturity_test.dart` へ移設する。
  差分再レビューで 40 / 42 / 41 のファイル一覧と WP 排他所有権の整合を確認する。
```

### `RV-003`（`Must-fix`）

```text
所見ID: RV-003
分類 / 対象版 / 対象箇所: Must-fix / 計画版 r1（基準 63c66d6） / 40_specification.md §4「ジョブ所有権と未登録保護」、42_spec_generic_jobs_and_eventbus.md [D-2502]、42_spec_agent_growth_service.md [D-2507]・[D-2509]・[D-2510]
Evidence class / Evidence: E3 /
  - packages/agent_runtime/lib/src/growth/growth_status_inspector.dart:"final conflictPending = await store.listAll("
  - packages/agent_runtime/lib/src/growth/growth_status_inspector.dart:"final allJobs = List<BackgroundJobRecord>.from(await store.listAll())"
  - packages/agent_runtime/lib/src/growth/growth_status_inspector.dart:"final lockKey = '$normHomeKey::$personaId';"
  - packages/agent_drivers/lib/src/skills/growth_revert_driver.dart:"final loadRes = await jobStore.load(jobId);"
  - docs/plan_20261221_ring1_growth_and_jobs/42_spec_generic_jobs_and_eventbus.md:"キーは '$canonicalHome::$scopeKey'"
  - docs/plan_20261221_ring1_growth_and_jobs/40_specification.md:"他サービスのジョブを改変・詐称できない"
未実施・未解決:
  汎用化された `BackgroundJobStore`（`<agentHomeDir>/.agent_os/jobs/`）に複数 Ring 1 サービスのジョブ（例: `REQ-01` AC3 のテスト用非成長サービス `mock_worker`）が共存する反例を追跡した結果、移設元の `GrowthStatusInspector` と `GrowthRevertDriver` に対して以下の必須適合仕様が 42_spec_agent_growth_service.md に明記されていない：
  1) `GrowthStatusInspector.growthTimeline`（L251）と `inspectGrowthStatus`（L313）は現行コードで `serviceId` フィルタなしの `store.listAll()` を呼んでおり、他サービス所有ジョブ（`payload['personaId']` 不在）が混入するとパース失敗または成長タイムライン／ステータス汚染を起こす。
  2) `GrowthRevertDriver._discardConflictPendingJobLocked`（L195〜246）は `job.serviceId == 'growth'` 検証なしで `conflict_pending` ジョブをキャンセル・上書きするため、他サービスの `jobId` を指定すると他サービス所有ジョブを改変できてしまい、`40_specification.md` §4 のジョブ所有権隔離規約および `REQ-01` AC3 に違反する。
  3) `BackgroundJobPort.runningJobIdsSnapshot()` のキー契約は `'$canonicalHome::$scopeKey'`（`growth` では `'$canonicalHome::persona:$personaId'`）であるのに対し、移設元 `GrowthStatusInspector.inspectGrowthStatus`（L363）は `'$normHomeKey::$personaId'` で参照している。変換／照合キー整合の仕様が未定義のため、そのまま移設すると内省実行中も `_fm_agent_os/growth_status` の `isReflecting` が常に `false`、`activeRunningJobId` が常に `null` となる回帰が生じる（`REQ-04` AC1 違反）。
次の作業への影響:
  `WP-2B` の実装で `growth_status` の `isReflecting` テストが失敗するか、あるいは他サービスジョブ共存時の隔離契約違反が潜在化する。
対応候補 / 解消を確認する方法:
  42_spec_agent_growth_service.md `[D-2509]` / `[D-2510]`（および必要に応じて `[D-2507]`）に以下 3 点を明記する：
  1) `GrowthStatusInspector.growthTimeline` / `inspectGrowthStatus` は必ず `store.listAll(serviceId: 'growth', ...)`（または `BackgroundJobPort.listJobs(...)`）で `'growth'` 所有ジョブのみを対象とする。
  2) `GrowthRevertDriver._discardConflictPendingJobLocked` は `job.serviceId != 'growth'` を検出した場合、ファイルを改変せず `SyscallError(code: SyscallErrorCode.eperm, reason: 'NOT_A_GROWTH_JOB', ...)` で Fail-Closed 拒否する。
  3) `GrowthStatusInspector.inspectGrowthStatus` での `runningJobIdsByHomePersona` 照合キーを `'$normHomeKey::persona:$personaId'`（`scopeKey` 形式）へ統一する（または `GrowthCoordinator` 側で `persona:` プレフィックスを正規化して渡す）契約を明記する。
  差分再レビューで `[D-2509]` / `[D-2510]` の追記と確認手順への反映を確認する。
```

### `RV-004`（`Must-fix`）

```text
所見ID: RV-004
分類 / 対象版 / 対象箇所: Must-fix / 計画版 r1（基準 63c66d6） / 42_spec_generic_jobs_and_eventbus.md [D-2502]・[D-2503]、42_spec_agent_growth_service.md [D-2508]
Evidence class / Evidence: E3 /
  - docs/plan_20261221_ring1_growth_and_jobs/42_spec_generic_jobs_and_eventbus.md:"サービス向けポート契約 abstract interface class BackgroundJobPort"（L94〜117）
  - docs/plan_20261221_ring1_growth_and_jobs/42_spec_generic_jobs_and_eventbus.md:"ScopedBackgroundJobPort.dispose()（SystemService.dispose() 内で呼ばれる"
  - docs/plan_20261221_ring1_growth_and_jobs/42_spec_generic_jobs_and_eventbus.md:"追加: BackgroundJobPort get backgroundJobs;"
  - docs/plan_20261221_ring1_growth_and_jobs/42_spec_agent_growth_service.md:"backgroundJobs 側のタイマー停止・追跡タスクドレイン・実行中ジョブ中断＆pending 巻き戻しは ScopedBackgroundJobPort 経由で実行"
未実施・未解決:
  `ServiceHostRuntime` が公開する型は `BackgroundJobPort` であり、`GrowthSystemService.mountWith(...)` および `GrowthCoordinator` は抽象インターフェース `BackgroundJobPort` のみを受け取る。しかし `[D-2502]` の `abstract interface class BackgroundJobPort` メンバー一覧に `Future<void> dispose()` が定義されておらず、具象クラス `ScopedBackgroundJobPort` 側の節（L140）にのみ `dispose()` が記載されている。
  その結果、`GrowthSystemService.dispose()`（特に `AcpServer` を介さない `growth_system_service_test.dart` の単独 `mountWith` テストや、逆順 `disposeAll()` 時点での即時ジョブ中断・`pending` 巻き戻し）から型安全に `backgroundJobs.dispose()` を呼び出せず、具象クラスへのダウンキャスト強要またはタイマー／ジョブの解放漏れが生じる。
次の作業への影響:
  `WP-1B`（`BackgroundJobPort` 定義）と `WP-2B`（`GrowthSystemService.dispose()`・`growth_system_service_test.dart`）の間で共有 IF 不整合が生じる。
対応候補 / 解消を確認する方法:
  `[D-2502]` の `abstract interface class BackgroundJobPort` に冪等な `Future<void> dispose();`（自サービススコープのタイマー・追跡タスク・実行中ジョブのみ停止・`pending` 巻き戻しを行い、エンジン本体や他サービスへ一切影響しない契約）を追加する。
  差分再レビューで `[D-2502]` と `[D-2508]` の IF 一致を確認する。
```

### `RV-005`（`Suggest`・任意改善）

```text
所見ID: RV-005
分類 / 対象版 / 対象箇所: Suggest / 計画版 r1（基準 63c66d6） / 42_spec_generic_jobs_and_eventbus.md [D-2502]
Evidence class / Evidence: E3 /
  - docs/plan_20261221_ring1_growth_and_jobs/42_spec_generic_jobs_and_eventbus.md:"同期的に (canonicalHome, serviceId, scopeKey)（または (canonicalHome, scopeKey)）単位の AsyncMutex スロットを確保し"
未実施・未解決:
  FIFO ミューテックスキーに「（または `(canonicalHome, scopeKey)`）」という並記が残っている。仮に `serviceId` を含めない実装を選ぶと、異なる 2 つの Ring 1 サービスが同一 `scopeKey`（例: `'default'`）を用いた場合に一方の長時間ジョブが他サービスの FIFO キューを不必要にブロックする。
次の作業への影響:
  現行の `REQ-01` 単独では阻害しないが、マルチサービス共存時の独立性を高めるため一本化が望ましい。
対応候補 / 解消を確認する方法:
  FIFO ミューテックスキーを `(canonicalHome, serviceId, scopeKey)` へ明確に一本化する。
```

### `RV-006`（`Suggest`・任意改善）

```text
所見ID: RV-006
分類 / 対象版 / 対象箇所: Suggest / 計画版 r1（基準 63c66d6） / 42_spec_generic_jobs_and_eventbus.md [D-2504]、42_spec_agent_growth_service.md [D-2509]・[D-2510]
Evidence class / Evidence: E3 /
  - packages/agent_acp/lib/src/server/session_prompt_rpc_handlers.dart:"kind: 'persona_bootstrapped'"
  - packages/agent_workbench/lib/src/bridge/bridge_notification_router.dart:"if (params['kind'] == 'persona_bootstrapped')"
  - packages/agent_workbench/lib/src/bridge/bridge_notification_router.dart:"actor['runPhase'] == 'task'"
  - docs/plan_20261221_ring1_growth_and_jobs/30_requirement.md:"GrowthSystemService マウント時（--profile full 等）は、既存 5 RPC ... および _fm_agent_os/growth_event 通知（bootstrap -> task 時の persona_bootstrapped 通知含む）"
未実施・未解決:
  `growth` 非マウント時（`--profile coding` / `--disable-service growth`）に `bootstrap -> task` 遷移（コア残留 `BootstrapCommitDriver`）が起きた場合、`kernel.session.persona_bootstrapped` の購読者が 0 件のため `_fm_agent_os/growth_event` は送出されない。Workbench 側は `session_update` の `actor['runPhase'] == 'task'` および `session/prompt` 応答で `_state.needsBootstrap = false` へ遷移する経路を持つため破綻せず、`REQ-03` AC3・`REQ-04` AC1 とも整合するが、設計書上に「非マウント時は `persona_bootstrapped` 通知が抑止され、Bootstrap 遷移自体はコア応答・`session_update` で完結する」旨の明記がない。
次の作業への影響:
  必須要件違反ではないが、実装・テスト時の解釈ブレ防止に有用。
対応候補 / 解消を確認する方法:
  `[D-2510]` の「非マウント時 Fail-Closed」節に 1 行補足する。
```

### `RV-007`（`Suggest`・任意改善）

```text
所見ID: RV-007
分類 / 対象版 / 対象箇所: Suggest / 計画版 r1（基準 63c66d6） / 40_specification.md §5.2、41_work_packages.md §3.4・§5（WP-1B, WP-2A, WP-3A）・§6、90_status.md（参照のみ）
Evidence class / Evidence: E3 /
  - packages/agent_kanban/test/persona_syscalls_and_event_bus_test.dart:"growthEvents.firstWhere((e) => e.kind == 'skill_promoted')"
  - packages/agent_kanban/test/persona_syscalls_and_event_bus_test.dart:"DistilledTrajectory.fromJson(reworkJob.trajectory)"
  - packages/agent_runtime/test/runtime_execution_splits_test.dart:"trajectoryCollector: TrajectoryCollectorHook()"
  - docs/plan_20261221_ring1_growth_and_jobs/41_work_packages.md:"40_specification.md §5.1 および 42_spec_generic_jobs_and_eventbus.md §4 では kanban_growth_eventbus_integration_test.dart のパスが"
  - docs/plan_20261221_ring1_growth_and_jobs/90_status.md:"PT-02b 設計・WP パス整合同期中"
未実施・未解決:
  文書整備・回帰網羅性向上のための軽微な整理点が 4 点ある：
  1) `packages/agent_kanban/test/persona_syscalls_and_event_bus_test.dart`（L895〜1215）は `card_done` 時の `skill_promoted` (`GrowthEvent`)・`growthTimeline`・`card_rework` 時の `reworkCount` / `[Suspect Tentative Skill]` / `DistilledTrajectory`・`chat:main` 3 分アイドルタイマーまで結合検証している。`WP-2A` で `agent_kanban` から成長直接依存を外す際、これら E2E 検証項目を `WP-3A` の `packages/agent_acp/test/kanban_growth_eventbus_integration_test.dart` へ確実に引き継ぐ旨を明記すると網羅性が高まる。
  2) `41_work_packages.md` §6（L445）の「`40` / `42` の該当パス記載のみ 1 行揃えることを推奨する」メモは `PT-02b` で既に解消済みのため、残っていると既解決事項と誤認されやすい。
  3) `packages/agent_runtime/test/runtime_execution_splits_test.dart` は実コード上 `TrajectoryCollectorHook()` のみ参照しており `BackgroundJobScheduler` 等への参照がないため、追従編集一覧から外してよい（バレル再 export により無変更通過見込み）。
  4) `90_status.md`（本役は編集禁止）で `PT-02b` / `PT-04` が `in_progress`、`PT-05` が `pending` のままになっているため、leader 側の結果回収時に最新状態へ同期されたい。
次の作業への影響:
  いずれも現行要件・コンパイル閉鎖を直接阻害しない任意の整備事項。
対応候補 / 解消を確認する方法:
  `RV-001`〜`RV-004` の改訂とあわせて必要に応じて反映し、`90_status.md` は leader が結果回収時に更新する。
```

---

## 4. `90_status.md` への反映材料（Lv.2 `plan leader` 向け）

- **対象版 / 作業**: 初回計画版 `r1`（基準 `63c66d6`） / `PT-05`（初回独立計画レビュー）
- **レビュー結果**: `Must-fix` 4 件（`RV-001`〜`RV-004`）・`Critical` 0 件・`Suggest` 3 件（`RV-005`〜`RV-007`）。`50_review_notes.md` 保存済み。
- **推奨する次アクション**:
  1. `fm-dev-architect` へ `RV-001`, `RV-002`（`40` / `42` 側）, `RV-003`, `RV-004`（必要に応じ `RV-005`, `RV-006` も）を差し戻し、`40_specification.md`・`42_spec_generic_jobs_and_eventbus.md`・`42_spec_agent_growth_service.md` を局所改訂する。
  2. `fm-dev-taskplanner` へ `RV-002`（`WP-1A` / `WP-1B` / `WP-2B` のテスト追従・移設追加、必要に応じ `RV-007` も）を差し戻し、`41_work_packages.md` を改訂する。
  3. 改訂版 `r2` に対して `fm-dev-reviewer` の差分再レビュー（`RV-001`〜`RV-004` の解消確認のみ）を実施し、`ready` を確定する。

---

## 5. 差分再レビュー結果（`PT-07`・計画版 `r2`）

### 5.1 総合判定

- **判定結論**: **`ready`（進行阻害事項 0 件 — `fm-dev-implement` Wave 1 `WP-1A` から即座に開始可能）**
  - **残存 `Critical`**: **0 件**
  - **残存 `Must-fix`**: **0 件**（前回 `RV-001`〜`RV-004` の 4 件すべて解消確認済み、新規指摘 0 件）
  - **継続 `Suggest`（見送り・非阻害）**: **3 件**（`RV-005`, `RV-006`, `RV-007` — 通常モードに従い見送り `Deferred` として記録）
  - **未確認事項（進行を妨げる前提）**: **0 件**
- **基準版・保持範囲の照合**:
  - 基準ソース版 `git HEAD 63c66d674879b9577bbd7f4e0127c83c413cc777` に変更なし（ソース差分 0）。
  - 保持候補 5 文書（`10_claim.md` `16275B`, `20_app_requirement.md` `11603B`, `30_requirement.md` `24322B`, `42_spec_acp_profiles_and_purity.md` `19444B`, `env_manifest.md` `5367B`）はバイト長完全一致（無変更）を確認し、`PT-05` の照合結果をそのまま保持する。

### 5.2 前回 `Must-fix` 所見の解消照合表（`r1 -> r2`）

| 所見ID | 判定 | 改訂版 `r2` で確認した根拠（Evidence class: `E3`） | 新規不整合 |
| :--- | :---: | :--- | :---: |
| **`RV-001`** | **解消済み** | `40_specification.md:"BackgroundJobPort.drainAllTrackedTasks()"`（§4・§6）、`42_spec_generic_jobs_and_eventbus.md:"Future<void> drainAllTrackedTasks();"`（`[D-2502]` で自サービス限定 `drainTrackedTasks()` と読み取り専用横断バリア `drainAllTrackedTasks()` を明確分離、`[D-2503]`・`[D-2505]` `await _host.backgroundJobs.drainAllTrackedTasks();` に統一）、`41_work_packages.md:"await _host.backgroundJobs.drainAllTrackedTasks()"`（`WP-1B`・`WP-2A`）、`60_review_packet.md:"BackgroundJobPort.drainAllTrackedTasks()"` | なし |
| **`RV-002`** | **解消済み** | `40_specification.md:"test/exec_and_mem_pagein_splits_test.dart"` および `"L635〜699 の RetrospectiveRunner"`（§5.2）、`42_spec_agent_growth_service.md:"L258〜298 の SkillMutationValidator テストケースを除去"` および `"L635〜699 の RetrospectiveRunner preferredReasoningEffort テストケースを除去"`（`[D-2507]`）、`41_work_packages.md` §3.4（`WP-1A -> WP-2B`, `WP-1B -> WP-2B`）および §5（`WP-1A`, `WP-1B`, `WP-2B`）のすべてで除去元・残留ケース・移設先が完全一致 | なし |
| **`RV-003`** | **解消済み** | `42_spec_agent_growth_service.md:"job.serviceId != 'growth'"` / `"NOT_A_GROWTH_JOB"` / `"store.listAll(serviceId: 'growth', ...)"` / `"'$normHomeKey::persona:$personaId'"`（`[D-2507]`, `[D-2509]`, `[D-2510]`, §4 異常表, §5 確認手順の 5 箇所すべてで一貫反映） | なし |
| **`RV-004`** | **解消済み** | `42_spec_generic_jobs_and_eventbus.md:"Future<void> dispose();"`（`[D-2502]` の `BackgroundJobPort` インターフェースへ冪等な自サービススコープ破棄を追加、`[D-2503]` にも隔離契約明記）、`42_spec_agent_growth_service.md:"await runtime.backgroundJobs.dispose()"`（`[D-2508]`・§5 確認手順）、`41_work_packages.md:"冪等な自サービススコープ dispose()"`（`WP-1B`） | なし |

### 5.3 進められる範囲と開始条件

- **進められる範囲**: 全 8 要件（`REQ-01`〜`REQ-08`）・4 Wave・9 WP（`WP-1A`〜`WP-4B`）の計画一式（計画版 `r2`）。
- **開始可能な最初の作業**: `fm-dev-implement` 工程へ移行後、直ちに **Wave 1 `WP-1A`**（`agent_domain` & `agent_drivers` 汎用 `BackgroundJobStore` v2+v1 互換・成長 8 ファイル撤去・テスト追従）を開始可能（前提未決 0 件・先行調査 WP 不要）。
- **後続の段階開始条件**: `41_work_packages.md` §1.3・§6 のゲート条件（`WP-1A` → `WP-1B` → Gate G1 → `WP-2A ∥ WP-2B` → Gate G2 → `WP-3A` → Gate G3 → `WP-3B ∥ WP-3C` → Gate G4 → `WP-4A` → `WP-4B` → 独立 `fm-dev-acceptance`）および全工程共通不変制約（`packages/agent_kernel/` 差分 0 行・コア固定 45 syscall 不変）に従うこと。

### 5.4 `90_status.md` への反映材料（`PT-07` 完了時点）

- **作業記録**: `PT-07`（`fm-dev-reviewer` / 本実行）→ `done`（差分再レビュー完了、計画版 `r2` で `RV-001`〜`RV-004` 全件解消、残存 `Critical` 0 / `Must-fix` 0、`Suggest` 3 件見送り、`ready` 確認済み）。
- **工程返却**: `plan` 工程の結果を **`ready`**（利用可能な計画版 `r2`、基準ソース版 `git HEAD 63c66d6`、`env_manifest.md` 完備、`50_review_notes.md` §5 参照）として返却し、次の工程は利用者の開始指示に基づく **`fm-dev-implement`（Wave 1 `WP-1A` から開始）**。

