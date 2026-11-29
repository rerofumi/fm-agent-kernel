# 50_review_notes.md — 独立計画レビュー所見・進行可能性判定・改訂履歴

- **プラン**: `docs/plan_20261129_profiles_and_skills/`
- **計画作業 ID / 担当役**: `PT-06`（初回レビュー） / `PT-09`（差分再レビュー） — `fm-dev-reviewer`（Lv.3 独立計画レビュー担当）
- **レビュー対象版**:
  - 基準ソース版: Git / Jujutsu colocated `HEAD` commit `95a387a8a0c90cd4c60e7f6a3947dd9b6680eb5b`（`packages/*` 未コミット変更 `0` 件）
  - 対象計画版: `r1`（`PT-07`・`PT-08` 改訂反映版；[env_manifest.md](./env_manifest.md) §2 記載の計画・cheatsheet 全 13 文書 SHA-256 と独立照合 13/13 完全一致）
- **指摘対応モード**: `通常` モード（`Critical` / `Must-fix` が進行阻害条件、`Suggest` は任意改善として記録保持し進行阻害としない）
- **次に進みたい作業と今回の確認ゴール**:
  - [41_work_packages.md](./41_work_packages.md) の `WP-1`〜`WP-7` による Phase 1〜3（`REQ-01`〜`REQ-13`）の実装・総合検証、および後続の独立 `fm-dev-acceptance` による受け入れ判定へ、合意範囲の逸脱・既存仕様回帰・WP 間の契約不整合なく進める状態かを確認する。

---

## 1. 総括判定と所見サマリ

- **最終総括判定（`PT-09` 差分再レビュー完了時点）**: **進行可能（`ready` 相当 — 基準ソース版 `95a387a8a0c90cd4c60e7f6a3947dd9b6680eb5b` から直ちに `implement` 工程 `WP-1` 着手可能）**
  - 初回レビュー（`PT-06`）で検出された `Must-fix` 3 件（`RV-001`, `RV-002`, `RV-003`）は、`PT-07`（`42_spec_context_and_skills.md`, `42_spec_actor_queue_and_resume.md` 限定改訂）および `PT-08`（`41_work_packages.md` 限定改訂）と `90_status.md` / `60_review_packet.md` / `env_manifest.md` 更新により**すべて過不足なく解消**され、改訂に伴う副作用や新規指摘も `0` 件であることを確認した。
- **指摘件数内訳**:
  - 未解消 `Critical`: **0 件**（累積 `0` 件）
  - 未解消 `Must-fix`: **0 件**（初回検出 `3` 件：`RV-001`, `RV-002`, `RV-003` → **全 3 件 `PT-09` 解消確認済み**）
  - 新規指摘（`PT-09`）: **0 件**
  - `Suggest`: **3 件**（`RV-004`, `RV-005`, `RV-006` — `通常` モードに基づき任意改善として記録保持・進行阻害なし）

| 所見 ID | 指摘レベル | 現在の状態 | 対象箇所 | 関連 REQ / 設計 ID / WP | 要約 |
| :---: | :---: | :---: | :--- | :--- | :--- |
| `RV-001` | `Must-fix` | **解消確認済み (`PT-09`)** | `42_spec_actor_queue_and_resume.md` §4.2, §4.3, §6.2 | `REQ-11`, `REQ-13` / `D-816` / `WP-2` | `ProviderExecutionQueue` のプロバイダ識別子（全 7 種 `LlmProviderId`）および `ProviderModelsConfig` / `router.chatStream`（`model.provider.id`）を実コード・`REQ-11.2` と完全一致化 |
| `RV-002` | `Must-fix` | **解消確認済み (`PT-09`)** | `42_spec_context_and_skills.md` §3.1, §7, `42_spec_actor_queue_and_resume.md` §6.1, `41_work_packages.md` `WP-1`/`WP-6`/§2 | `REQ-02`, `REQ-13` / `D-804`, `D-818` / `WP-1`, `WP-6` | `VfsNamespace.withSkillsMount` / `withWorkspaceHostRoot` および `AcpServer._onSessionPrompt` の `boundTask`（`stack_*`）ワークスペース切替での多層 ACL 完全継承と回帰確認を規定 |
| `RV-003` | `Must-fix` | **解消確認済み (`PT-09`)** | `42_spec_actor_queue_and_resume.md` §5.2(3), §5.3(1)(3), §7, `41_work_packages.md` `WP-1`/`WP-3` | `REQ-12` / `D-817` / `WP-1`, `WP-3`, `WP-4` | `SessionSnapshotStore` に `CanonicalSummaryTurn` を含む全 4 種 `CanonicalTurn`・`DirtySwapMeta`・`QuotaConsumption` を反映し、`CanonicalSummaryTurn.text`・`thoughtText`・`CleanPageSourceMeta.replayArgs` を署名非破壊 `SecretRedactor` 対象に網羅 |
| `RV-004` | `Suggest` | 記録保持（任意） | `40_specification.md` §1.1 | `D-801` | `40` §1.1 の変更既存ファイル要約表と `41` §1.3 の軽微な表記揃え（`process_profile.dart`, `pcb.dart`, `quota.dart`, `exec_policy_config.dart`） |
| `RV-005` | `Suggest` | 記録保持（任意） | `41_work_packages.md` §1.4(3), `WP-3` | `D-808` / `WP-2`, `WP-3`, `WP-4` | 共有ツリーで `WP-2` と `WP-3` を同時並列実行する際の全体 `dart analyze` 実行時点の明確化と `BackgroundJobStore.trajectory` JSON 型境界の補足 |
| `RV-006` | `Suggest` | 記録保持（任意） | `42_spec_context_and_skills.md` §5.5, `42_spec_actor_queue_and_resume.md` §5.3 | `REQ-04`, `REQ-12` / `D-806`, `D-817` / `WP-3` | `WorkspacePageFreshnessChecker` における `sys_skill_read` 判定の `FileStat.stat` 前置（スキル削除耐性）および `SessionSnapshotStore` `counters` への `llmSeqCounter` 保持 |

---

## 2. `env_manifest.md` の独立照合結果（`PT-09` 最新版突合済み）

採取担当から独立して、リポジトリルート `e:\programming\AI_generative\fm-agent-kernel` 上で VCS 状態・テストファイル集合・計画文書 SHA-256 を read-only で再採取し、[env_manifest.md](./env_manifest.md)（`PT-07`/`PT-08` 改訂反映版）と突合した。

- **使用手段**: `git rev-parse HEAD`、`git status --short -- packages/`、PowerShell `Get-ChildItem`、`Get-FileHash -Algorithm SHA256`（すべて read-only 実行）。
- **照合済み（一致）**:
  1. **基準コミット**: `95a387a8a0c90cd4c60e7f6a3947dd9b6680eb5b`（一致）。
  2. **製品・テストコード作業ツリー**: `packages/*` 配下の未コミット差分 `0` 件（一致）。
  3. **既存テストファイル数**: `packages/*/test/*_test.dart` 計 **`57` ファイル**（`agent_kernel: 12`, `agent_drivers: 17`, `agent_runtime: 12`, `agent_acp: 16`、一致）。
  4. **計画 `r1` 文書および実測 cheatsheet の SHA-256（全 13 ファイル — `Get-FileHash` 実出力と `env_manifest.md` §2 の 64 桁完全一致を確認）**:
     - `fm_agent_kernel_next_action.md`: `DB0D5FC2E57001522D4EF7E739D9543194A355BB1844BAF08BD998CE7316EF84`（一致）
     - `fm_agent_kernel_next_action_review.md`: `05C4189141C40EEEF8CF2751149F3BFF059E791FE1471E6C57CC470789A98A31`（一致）
     - `00_nextplan.md`: `8836DB9AF16F89E9292A2A011FC4541B9EB0DCD05FD1510695F804C14228BD80`（一致）
     - `10_claim.md`: `4CA4D4B623535251291C6CB41C1488F6E6BBE3CB45ADE933AF70208D57DEFDD7`（一致）
     - `20_app_requirement.md`: `80488B8FACC9929FBE2338EE6B7AC255ECB86088146A346853C4A292FFB7D422`（一致）
     - `30_requirement.md`: `6E2DA21D4D9AC367DCB885778A494516057F41D61BA50619DF70C9A3781CC6BE`（一致）
     - `40_specification.md`: `56F2B2F2A875127C338692725DCF8044AB79C1CF331B982D96A12A905B897F25`（一致）
     - `41_work_packages.md`: `C7A1A61891CD42FADE5DD80DAC294A3B81C76ADBA3D924A16A01A3657D3217D8`（一致）
     - `42_spec_context_and_skills.md`: `E35074061602F21BE47B5C3748B745EA1F28ED1366BD19574456CB2543C9A2A7`（一致）
     - `42_spec_retrospective_and_bootstrap.md`: `D02EA3D7D60593299DD4297419D633203220396EFD62AF432D9EA697AEAD71CD`（一致）
     - `42_spec_actor_queue_and_resume.md`: `7088DD0D0617752E00EA25887B7BC9A225E942EEC0B1D2CF30C3E5FFF956DE76`（一致）
     - `60_review_packet.md`: `671E4EF2DA655B473B4B821B3C3CCFB8D3D63425B4608C88B72E234B42ADBFEB`（一致）
     - `docs/cheatsheet/personas_skills_and_session_resume.md`: `DA80C0399F79DE889279AE80D9FBE982DCEB2CAC678083CA1427DC490030ADD2`（一致）
- **自己申告のみ（未照合・進行阻害なし）**:
  - `90_status.md` 維持条件の既存テストケース総数 `383` 件および `env_manifest.md` §1 のツールチェインバージョン表記は `PT-03` 時点の記録であり、本レビューでは read-only 計画照合のため全テスト再実行は行っていない（`WP-1`〜`WP-7` の各ゲートおよび `WP-7` 全件回帰で実測確認されるため進行阻害なし）。

---

## 3. 観点別確認結果と進められる範囲

### 3.1 成立を確認した事項（再作業不要の確定範囲）

1. **合意範囲（Phase 1〜3）と Phase 4（後続移管）の網羅・分離整合**:
   - [00_nextplan.md](./00_nextplan.md) の Phase 1（3 モード `ExecutionRoots`・`.jj/repo` 誤読防止・多層 VFS ACL・6 スロット合成・5 階層スキル・6 段階 `ModelResolver`・無通信 `context inspect`）、Phase 2（`PARENT_TURN_ENDED` 独立の永続 `BackgroundJobQueue`・決定論的 `TrajectoryDistiller`・`CapRight.skillGrow` と専用 7 syscall & Kernel Validator・隔離 `RetrospectiveRunner` と `[growth:<personaId>]` 統合・`tentative -> verified` 昇格・Bootstrap 誕生モード）、Phase 3（`JjRepositoryLockRegistry` と一意ワークスペース命名・`personaId` 内省直列化＆`conflict_pending` 安全保留・`ActorSessionManager`・`ProviderExecutionQueue` 1-step 優先割り込み・構造化停止＆再起動またぎ JSONL Suspend/Resume）、および既存互換・純粋性維持が [30_requirement.md](./30_requirement.md) の `REQ-01`〜`REQ-13`（`状態: 今回実装`）へ漏れなく落ちている。
   - Phase 4（カンバンカード永続化 `card.md`・職務分掌ガード・カード二階層予算・ペルソナ間連携 syscall & 3 ペイン Web UI）は `REQ-14`〜`REQ-17`（`状態: 後続移管`、`Acceptance: -`）として明確に切り離されており、`REQ-08` の成熟度昇格判定や `REQ-12` の永続 Suspend/Resume が Phase 4 の `card.md` や `BoardStateMachine` に未解決依存していないことを確認した。
   - 合意にない勝手な性能数値目標（キャッシュヒット率 `%` や応答 `ms` 閾値等）の新設や、未実施確認の `EX` 言い換えは存在しない。
2. **ID 一意性と文書間トレーサビリティ（`PT-09` 改訂後も維持確認済み）**:
   - `REQ-01`〜`REQ-17`（全 17 件）は `30_requirement.md`・`41_work_packages.md` §2.1・`90_status.md` で重複なく一意であり、`REQ-02` の対象 WP 列（`WP-1, WP-2, WP-4, WP-5, WP-6, WP-7`）も一致している。
   - `D-801`〜`D-818`（全 18 件）は過去プラン全件（`docs/plan_*` 内の `D-001`〜`D-711`）と衝突 `0` 件であり、`PT-07` 改訂後も `40_specification.md` と 3 本の `42_spec_*.md` における行頭正式定義（`^D-8\d\d:`）が厳密に **18 箇所・重複 `0` 件** で維持されていることを確認した。
3. **現行 4 パッケージ実コード・純粋性 `E3-1`〜`E3-5`・非デッドロック・既存テストとの整合**:
   - `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` の実検査ロジックと照合し、`agent_kernel` 純粋性（`package:yaml` 等を `agent_drivers` へ分離：`E3-1`）、`JjDriver` の単一 `final AsyncMutex _mutex` フィールド宣言維持と `sharedMutex` 注入（`E3-2`）、`context_inspect_formatter.dart` の `lib/src/cli/` 配置によるデーモン `stdout` 汚染ゼロ（`E3-3`）、`lib/src/wire/*`・`lib/src/kanban/*` 非変更（`E3-4`）、CLI バックドア不追加（`E3-5`）がすべて維持される設計であることを確認した。
   - ロック獲得階層（Level 1: セッション直列 / `personaId` 内省直列 → Level 2: `ProviderExecutionQueue` 1-step リース → Level 3: `JjRepositoryLockRegistry` 短命 `jj` CLI ロック、逆方向獲得禁止）に循環待ちがないことを確認した。
   - 構造化停止時の複数 `tool_calls` に対する後続未実行ツールの合成中断 `CanonicalToolResultTurn` 閉鎖、Snapshot-per-Run 世代境界、`jj_workspace_merge_stacked_test.dart`（省略時従来名フォールバック）・`skills_and_hooks_test.dart`（`alwaysExposeSkillReadTools` 既定 `false`）・`acp_model_catalog_integration_test.dart`（`refreshCatalogOnStartup` 既定 `true`）の後方互換設計が成立していることを確認した。
4. **WP 分解・並列編集境界・確認可能性（`PT-08` 改訂後も維持確認済み）**:
   - `WP-1` → (`WP-2` ∥ `WP-3`) → `WP-4` → `WP-5` → `WP-6` → `WP-7` の依存 DAG に循環はなく、Phase 3 の共有ロック・キュー基盤を `WP-1`/`WP-2` に先行配置することで暫定実装の手戻りを排している。
   - `packages/agent_drivers` 内で並列実行可能な `WP-2`（21 ファイル：`lib/fs_jj_drivers.dart`, `lib/llm_drivers.dart` 等）と `WP-3`（13 ファイル：`lib/agent_drivers.dart`, `lib/skill_drivers.dart` 等）は、`PT-08` 改訂後も実コードのサブバレル再 export 構造と照合して **編集対象ファイル集合が完全に素（`WP-2 ∩ WP-3 = ∅`）** であることを再確認した。
   - `TA-01`〜`TA-08`（デーモン単一キュー共有、`providerQueue` 状態露出、`wait: true` 同期バリア、別 PID 再起動テスト、`build/*.exe` 先行再ビルド、NTFS ジャンクション検証）により、`REQ-01`〜`REQ-13` の全受入条件を `E1` / `E2` / `E3` で観測可能である。

### 3.2 進められる範囲と開始条件（`PT-09` 解消確認後の確定状態）

- **即時開始可能な作業範囲**: `Must-fix` 全 3 件（`RV-001`〜`RV-003`）の解消確認が完了し、未決の利用者判断（区分 B = `0` 件）および未解決の事前調査（区分 A = `0` 件）がないため、計画 `r1` は **`ready`** として `implement` 工程へ引き渡し可能である。
- **各 WP の開始根拠と順序**:
  - **`WP-1`（`fm-dev-develop`）**: 基準ソース版 commit `95a387a8a0c90cd4c60e7f6a3947dd9b6680eb5b` から**直ちに着手可能**（先行依存なし）。
  - **`WP-2` / `WP-3`（`fm-dev-develop`）**: `WP-1` 完了・照合後に着手可能（編集対象集合が完全に素 `∅` のため同時並列または順次実行可能）。
  - **`WP-4` → `WP-5` → `WP-6`（`fm-dev-develop`）**: 先行 WP 完了・照合後に順次統合・実装可能。
  - **`WP-7`（`fm-dev-tester`）**: `WP-6` 完了後、Step 1 の全 3 AOT `.exe` 再ビルドを先行実行した上で全回帰・`E3` 純粋性・実バイナリ `E2` 全 5 シナリオ検証を実行可能。

---

## 4. `Must-fix` 所見と解消確認記録（`PT-06` 検出 → `PT-07`/`PT-08` 改訂 → `PT-09` 解消確認済み）

### `RV-001`: `[D-816]` `ProviderExecutionQueue` の対象プロバイダ識別子・設定クラス名が `REQ-11.2` および実コード `LlmProviderId` と不一致（**解消確認済み**）

```text
所見ID: RV-001
指摘レベル: Must-fix
現在の状態: 解消確認済み（PT-09）
分類 / 対象版 / 対象箇所:
  進行を妨げる不足・矛盾（Must-fix） / 計画 r1（commit 95a387a8...） /
  - docs/plan_20261129_profiles_and_skills/42_spec_actor_queue_and_resume.md (§4.2, §4.3, §6.2)
  - 関連 WP: WP-2（packages/agent_drivers/lib/src/llm/{provider_execution_queue,models_config,llm_router}.dart）
Evidence class / Evidence（PT-06 検出時）:
  E3 /
  - docs/plan_20261129_profiles_and_skills/30_requirement.md:"クラウドプロバイダ（`openrouter`, `openai`, `gemini`, `ollama-cloud`, `nous-portal`）`: 4`"
  - packages/agent_kernel/lib/src/llm_driver.dart:"enum LlmProviderId {"
  - packages/agent_drivers/lib/src/llm/models_config.dart:"class ProviderModelsConfig {"
  - packages/agent_drivers/lib/src/llm/llm_router.dart:"final stream = router.chatStream("
未実施・未解決（PT-06 初回指摘内容 — 履歴保持）:
  1. `30_requirement.md` `REQ-11` 受入条件 2 および実コード `LlmProviderId`（全 7 種: `localOllama`, `ollamaCloud`, `openRouter`, `openai`, `gemini`, `nousPortal`, `openaiCompat`）では、ローカル/互換 2 種（`local-ollama`, `openai-compat`）の既定並列度が `1`、クラウド 5 種（`openrouter`, `openai`, `gemini`, `ollama-cloud`, `nous-portal`）の既定並列度が `4` である。
  2. しかし初回 `42_spec_actor_queue_and_resume.md` §4.2 は実コードに存在しない `anthropic`, `deepseek` を列挙し、実在する `ollama-cloud` と `nous-portal` を欠落させていた（§6.2 にも `DeepSeek` 記載あり）。
  3. 併せて §4.2 の `ProviderConfigEntry` は実コード上 `ProviderModelsConfig` であり、§4.3 の `resolved.provider` / `driver.streamChat` は実コード上 `model.provider.id`（`LlmProviderId.id`）および `router.chatStream` であった。
次の作業への影響（PT-06 時点）:
  `WP-2` 担当者が初回 §4.2 の表どおり実装すると、`ollama-cloud` と `nous-portal` が既定値 `4` にならず `REQ-11` 受入条件 2 の独立受け入れ判定で `fail` となるおそれがあった。
対応候補 / 解消を確認する方法:
  - 対応候補: `42_spec_actor_queue_and_resume.md` §4.2・§4.3・§6.2 を実コードの `LlmProviderId` 全 7 種、`ProviderModelsConfig`、`router.chatStream`（`model.provider.id`）に整合させる。
解消確認（PT-09 差分再レビュー結果）:
  - 判定: 解消確認済み（未解決事項なし）。
  - 確認根拠（E3）:
    1. docs/plan_20261129_profiles_and_skills/42_spec_actor_queue_and_resume.md:"`ProviderModelsConfig`（`packages/agent_drivers/lib/src/llm/models_config.dart`）に任意フィールド `int? maxConcurrentRequests` を追加する。"
    2. docs/plan_20261129_profiles_and_skills/42_spec_actor_queue_and_resume.md:"クラウド 5 プロバイダ（`openrouter`, `openai`, `gemini`, `ollama-cloud`, `nous-portal`）: **`4`**"（および Anthropic Claude / DeepSeek が `openrouter` や `openai-compat` 経由でルーティングされ実効 `LlmProviderId.id` バケットに従う旨の注記を §4.2・§6.2 で確認）。
    3. docs/plan_20261129_profiles_and_skills/42_spec_actor_queue_and_resume.md:"`router.chatStream(chatRequest, cancelToken: execContext.context.cancelToken)` 呼び出し直前" および "`executionQueue.acquire(providerId: model.provider.id, priority: effectivePriority, cancelToken: execContext.context.cancelToken)`" が実コード `llm_driver.dart`（`ModelIdentifier.provider.id`）および `llm_router.dart` と完全一致していることを確認した。
```

---

### `RV-002`: `AcpServer._onSessionPrompt` の `boundTask`（`stack_*`）ワークスペース切替および `VfsNamespace.withSkillsMount` における多層 Path ACL 脱落反例（**解消確認済み**）

```text
所見ID: RV-002
指摘レベル: Must-fix
現在の状態: 解消確認済み（PT-09）
分類 / 対象版 / 対象箇所:
  進行を妨げる不足・矛盾（Must-fix・要求から導いた反例） / 計画 r1（commit 95a387a8...） /
  - docs/plan_20261129_profiles_and_skills/42_spec_context_and_skills.md (§3.1 `[D-804]`, §7 `REQ-02`)
  - docs/plan_20261129_profiles_and_skills/42_spec_actor_queue_and_resume.md (§6.1 `[D-818]`)
  - docs/plan_20261129_profiles_and_skills/41_work_packages.md (`WP-1`, `WP-6`, §1.2, §2.1 `REQ-02`, §2.2 `D-804`)
  - docs/plan_20261129_profiles_and_skills/90_status.md (`REQ-02` 行 `WP` 列)
Evidence class / Evidence（PT-06 検出時）:
  E3 /
  - docs/plan_20261129_profiles_and_skills/30_requirement.md:"Bot ホーム内 Task Phase では、他ペルソナの記憶・日誌（`profiles/<other>/MEMORY.md`, `profiles/<other>/journal`）を `deniedSubpaths` に、`WORKSPACE.md`, `SOUL.md`, `AGENTS.md`, `MEMORY.md`, `skills`, `shared/skills`, `profiles` 配下を `readOnlySubpaths` に設定すること。"
  - packages/agent_acp/lib/src/acp_server.dart:"workspaceHostRoot: boundTask.workspaceRoot,"
  - packages/agent_kernel/lib/src/vfs_namespace.dart:"VfsNamespace withSkillsMount(SkillRegistry? skills) {"
未実施・未解決（PT-06 初回指摘内容 — 履歴保持）:
  `packages/*/lib/**/*.dart` 内の全 `VfsNamespace(` 生成箇所（計 6 箇所）を網羅照合した結果、初回版では以下の 2 経路で多層 ACL（`deniedSubpaths` / `readOnlySubpaths` / `allowedWorkspaceSubpaths`）の引き継ぎ規定が漏れていた：
  1. 反例 1（`acp_server.dart` `_onSessionPrompt` の `boundTask` 切替）: `_meta['fm_agent_os/taskId']` 指定時に素の `VfsNamespace` で再構築すると、モード B/C セッションで `stack_create` を併用した際に `deniedSubpaths` / `readOnlySubpaths` が空にリセットされ、他ペルソナ記憶の読取や `SOUL.md` 書き換えが可能となる。
  2. 反例 2（`VfsNamespace.withSkillsMount`）: ライブ学習スキル再マウント時に `deniedSubpaths` / `readOnlySubpaths` が引き継がれず消失する。
次の作業への影響（PT-06 時点）:
  StackedTask 併用時またはスキル再マウント時にカーネル境界の多層 ACL がバイパスされ、`REQ-02` / `REQ-13` の不変条件を破るおそれがあった。
対応候補 / 解消を確認する方法:
  - 対応候補: `[D-804]`・`[D-818]`・`WP-1`・`WP-6`（および `41` §2.1 / `90` `REQ-02` の `WP` 列）に `withSkillsMount` / `withWorkspaceHostRoot` および `boundTask` 切替時の全 ACL 保持契約と回帰テストを追加する。
解消確認（PT-09 差分再レビュー結果）:
  - 判定: 解消確認済み（未解決事項なし）。
  - 確認根拠（E3）:
    1. docs/plan_20261129_profiles_and_skills/42_spec_context_and_skills.md:"**`VfsNamespace.withSkillsMount(SkillRegistry? skills)` の全 ACL 保持契約**" および "**`VfsNamespace.withWorkspaceHostRoot(String workspaceHostRoot, {SkillRegistry? skillsMount})` の新設**"（§3.1(1)）。
    2. docs/plan_20261129_profiles_and_skills/42_spec_context_and_skills.md:"**必須配線 ②（`AcpServer._onSessionPrompt` の `boundTask` 切替）**"（`origNamespace.withWorkspaceHostRoot(boundTask.workspaceRoot)` の強制、§3.1(5) および §7 `REQ-02` `E1`）。
    3. docs/plan_20261129_profiles_and_skills/42_spec_actor_queue_and_resume.md:"モード A では従来どおり空 ACL（`deniedSubpaths: []`, `readOnlySubpaths: []` で既存の全 Stacked Changes 動作と 100% 互換）を維持し、モード B / C では多層 Path ACL を一切脱落させずに引き継ぐ。"（§6.1(5)）。
    4. docs/plan_20261129_profiles_and_skills/41_work_packages.md:"`WP-6`: `AcpServer._onSessionPrompt` の `boundTask`（`stack_*`）切替時 ACL 継承 `E1`"（§2.1 `REQ-02`、§2.2 `D-804`、`WP-1` 成果 (3)(8)、`WP-6` 成果 (2)(4)）および docs/plan_20261129_profiles_and_skills/90_status.md:"| `REQ-02` |" の `WP` 列（`WP-1, WP-2, WP-4, WP-5, WP-6, WP-7`）への一貫反映を確認した。
```

---

### `RV-003`: `[D-817]` `SessionSnapshotStore` における `CanonicalSummaryTurn` 欠落・実クラス／フィールド名不一致・署名非破壊 `SecretRedactor` の対象漏れ（**解消確認済み**）

```text
所見ID: RV-003
指摘レベル: Must-fix
現在の状態: 解消確認済み（PT-09）
分類 / 対象版 / 対象箇所:
  進行を妨げる不足・矛盾（Must-fix） / 計画 r1（commit 95a387a8...） /
  - docs/plan_20261129_profiles_and_skills/42_spec_actor_queue_and_resume.md (§5.2(3), §5.3(1), §5.3(3), §7 `REQ-12`)
  - docs/plan_20261129_profiles_and_skills/41_work_packages.md (`WP-1`, `WP-3`)
Evidence class / Evidence（PT-06 検出時）:
  E3 /
  - docs/plan_20261129_profiles_and_skills/30_requirement.md:"Segment 1 全ターン種別（User / Assistant+ToolCall+Reasoning / ToolResult Clean Stub / SummaryTurn Dirty Swap）を含む `SessionSnapshotStore` 往復シリアライズ整合テスト"
  - packages/agent_kernel/lib/src/context_memory.dart:"class CanonicalSummaryTurn extends CanonicalTurn {"
  - packages/agent_kernel/lib/src/context_pager.dart:"class CleanPageSourceMeta {"
  - packages/agent_kernel/lib/src/dirty_swap.dart:"class DirtySwapMeta {"
  - packages/agent_kernel/lib/src/quota.dart:"class QuotaConsumption {"
未実施・未解決（PT-06 初回指摘内容 — 履歴保持）:
  初回 `42_spec_actor_queue_and_resume.md` §5.2〜§5.3 において、① 第 4 派生型 `CanonicalSummaryTurn` の欠落と Dirty Swap メタ型名（`DirtySwapMeta` vs `SwappedPageMeta`）不一致、② 選択的 `SecretRedactor` 対象リストにおける非実在フィールド指定と実在平文フィールド（`CanonicalSummaryTurn.text`, `CanonicalAssistantTurn.thoughtText`, `CleanPageSourceMeta.replayArgs`）のマスク漏れ、③ `QuotaConsumption` 実フィールド名（`totalSyscallsExecuted`, `totalTokensUsed`, `costMicroUsdUsed`）および `CanonicalToolResultTurn(canonicalCallId, toolName, content, isError)` との不一致が存在していた。
次の作業への影響（PT-06 時点）:
  `WP-1`/`WP-3` 間のシリアライズ契約不整合および `.agent_os/sessions/*.jsonl` への秘密値平文保存（`REQ-12.2` 違反）を招くおそれがあった。
対応候補 / 解消を確認する方法:
  - 対応候補: `42_spec_actor_queue_and_resume.md` §5.2(3)・§5.3(1)(3)・§7 および `41_work_packages.md` `WP-1`/`WP-3` を実コードの全 4 種 `CanonicalTurn`・`DirtySwapMeta`・`CleanPageSourceMeta`・`QuotaConsumption` と一致させ、全平文・引数フィールドのマスク＋暗号署名フィールドの無改変保持を明記する。
解消確認（PT-09 差分再レビュー結果）:
  - 判定: 解消確認済み（未解決事項なし）。
  - 確認根拠（E3）:
    1. docs/plan_20261129_profiles_and_skills/42_spec_actor_queue_and_resume.md:"`CanonicalToolResultTurn(canonicalCallId: call_i.canonicalCallId, toolName: call_i.name, content: ..., isError: false)`"（§5.2(3)）。
    2. docs/plan_20261129_profiles_and_skills/42_spec_actor_queue_and_resume.md:"**`CanonicalSummaryTurn(summaryPageId, swapBatchId, text)`**"、"`swapMeta: DirtySwapMeta`"、および `"totalSyscallsExecuted": 12`（§5.3(1) が `context_memory.dart`, `context_pager.dart`, `dirty_swap.dart`, `quota.dart` の実フィールドと完全一致）。
    3. docs/plan_20261129_profiles_and_skills/42_spec_actor_queue_and_resume.md:"`turn` レコード: `CanonicalUserTurn.text`、`CanonicalAssistantTurn.content`、**`CanonicalAssistantTurn.thoughtText`**、`CanonicalToolCall.arguments`（マップ／リスト内の全文字列値を再帰マスク）、`CanonicalToolResultTurn.content`、**`CanonicalSummaryTurn.text`**" および "`page` レコード: **`CleanPageSourceMeta.replayArgs`**"（§5.3(3)・§7 `REQ-12` `E1`、ならびに暗号署名フィールド `'signature'`, `'thoughtSignature'`, `'thought_signature'`, `'encrypted_content'`, `'data'` の無改変保持）。
    4. docs/plan_20261129_profiles_and_skills/41_work_packages.md:"`CanonicalTurn` 全 4 派生型：`CanonicalUserTurn`, `CanonicalAssistantTurn`, `CanonicalToolResultTurn`, **`CanonicalSummaryTurn`**"（`WP-1` 成果 (7)(8) および `WP-3` 成果 (5)(6)）への整合反映を確認した。
```

---

## 5. 未確認事項（Unknowns）と扱い

1. **別ドライブ／別ボリュームをまたぐ `jj workspace add --no-colocate` 実 CLI 生成**:
   - **事実**: `PT-02`（[personas_skills_and_session_resume.md](../cheatsheet/personas_skills_and_session_resume.md) §1, §4）において、同一ドライブ上の実 `jj 0.47.1` ポインタ生成実測と、別ドライブ間の絶対パスポインタ模擬による `<ws>/.jj` 基準解決検証は完了しているが、物理的に異なるドライブレター間での `jj workspace add` CLI 実行自体は未実施である。
   - **次の作業への影響**: **進行阻害なし**。本プランの隔離ワークスペース（`<repo>/.agent_os/ws/*`）は常に元リポジトリと同一ディレクトリツリー（同一ボリューム）配下に生成され、外部リポジトリ指定時も `<ws>/.jj/repo` ポインタ解決ロジックは相対・絶対パスの双方を処理できるため、`WP-1`〜`WP-7` はこの未確認事項に依存せず開始できる。
2. **実装完了後の単体 AOT 3 `.exe` 実機観測（`E2-1`〜`E2-5`）および全テスト実行**:
   - **事実**: 計画段階のため製品コード変更後の `E1` / `E2` / `E3` 実証は未実施である。
   - **次の作業への影響**: **進行阻害なし**（計画どおり `WP-1`〜`WP-6` の単体・統合テストおよび `WP-7` の独立 `tester` 総合検証で実施される）。

---

## 6. 任意改善（`Suggest`：`通常` モードでは進行阻害としない項目）

### `RV-004`: `40_specification.md` §1.1 の変更既存ファイル要約表と `41_work_packages.md` §1.3 の表記揃え

```text
所見ID: RV-004
指摘レベル: Suggest
分類 / 対象版 / 対象箇所:
  Suggest（任意改善） / 計画 r1 / docs/plan_20261129_profiles_and_skills/40_specification.md (§1.1)
Evidence class / Evidence:
  E3 /
  - docs/plan_20261129_profiles_and_skills/40_specification.md:"| **`packages/agent_kernel`** | Ring 0 (純粋 TCB) |"
  - docs/plan_20261129_profiles_and_skills/41_work_packages.md:"`lib/src/{vfs_namespace,skill_registry,capability,process_profile,pcb,quota,context_memory,context_pager,audit_logger,syscall_gate}.dart`"
未実施・未解決:
  `41_work_packages.md` §1.3 の編集境界表には `process_profile.dart`, `pcb.dart`, `quota.dart`（`WP-1`）および `exec/exec_policy_config.dart`（`WP-2`）が正しく列挙されている一方、`40_specification.md` §1.1 のパッケージ別要約表からはこれら 4 ファイル名が省略されている。
次の作業への影響:
  WP 配賦の正本である `41_work_packages.md` §1.3 には漏れなく記載されているため実装進行は妨げない。
対応候補 / 解消を確認する方法:
  （任意・見送り可）`40_specification.md` §1.1 の「変更する既存ファイル」列に上記 4 ファイルを追記する。
```

### `RV-005`: `WP-2`・`WP-3` 共有作業ツリー同時並列実行時の全体 `dart analyze` 実行時点の補足と `BackgroundJobStore` JSON 境界

```text
所見ID: RV-005
指摘レベル: Suggest
分類 / 対象版 / 対象箇所:
  Suggest（任意改善） / 計画 r1 / docs/plan_20261129_profiles_and_skills/41_work_packages.md (§1.3, §1.4(3), `WP-3`)
Evidence class / Evidence:
  E3 /
  - docs/plan_20261129_profiles_and_skills/41_work_packages.md:"両者の回収後、**統合担当 `WP-4`（`develop`）** が開始直前に `packages/agent_drivers` 全体の `dart analyze` と全テストを実行して"
  - docs/plan_20261129_profiles_and_skills/41_work_packages.md:"各実装 WP（`WP-1`〜`WP-6`）の完了時には毎回必ず以下を実行し、すべてパスしてから次 WP へ引き渡す："
未実施・未解決:
  1. 共有作業ツリー上で `WP-2` と `WP-3` を同時並列実行する場合、片方が先に完了した瞬間にワークスペース全体の `dart analyze`（§1.4(3)）を実行すると、もう片方が編集中の一時構文エラーを拾う可能性がある（§1.3 側には `WP-4` 冒頭での全体確認が適切に記載済み）。
  2. また `BackgroundJobRecord`（`WP-3`: `agent_drivers`）と `DistilledTrajectory`（`WP-5`: `agent_runtime`）の間で循環依存を作らないよう、`42_spec_retrospective_and_bootstrap.md` §1.2 のとおり `BackgroundJobRecord.trajectory` は `Map<String, dynamic>?` として保持する旨を `WP-3` 側でも意識しておくと安全である。
次の作業への影響:
  leader が `WP-2` / `WP-3` を隔離ワークスペースまたは順次実行で運用するか、共有ツリー並列時は対象ファイル限定 `dart analyze` → `WP-4` 冒頭で全体 `dart analyze` とすれば問題なく進行できる（阻害なし）。
対応候補 / 解消を確認する方法:
  （任意・見送り可）`implement` 時の `WP-2` / `WP-3` 依頼文に対象ファイル限定 `dart analyze` を添える。
```

### `RV-006`: `WorkspacePageFreshnessChecker` におけるスキル削除時のスナップショット不変優先と `llmSeqCounter` の保存

```text
所見ID: RV-006
指摘レベル: Suggest
分類 / 対象版 / 対象箇所:
  Suggest（任意改善） / 計画 r1 /
  - docs/plan_20261129_profiles_and_skills/42_spec_context_and_skills.md (§5.5)
  - docs/plan_20261129_profiles_and_skills/42_spec_actor_queue_and_resume.md (§5.3)
Evidence class / Evidence:
  E3 /
  - packages/agent_drivers/lib/src/memory/workspace_page_freshness_checker.dart:"Future<PageFreshnessStatus> _checkFileFreshness("
  - packages/agent_drivers/lib/src/llm/llm_router.dart:"var llmSeqCounter = 0;"
未実施・未解決:
  1. 現行 `WorkspacePageFreshnessChecker._checkFileFreshness` は先頭で `FileStat.stat(hostPath)` が `notFound` なら直ちに `PageFreshnessStatus.deleted` を返す構造になっている。`WP-3` で `sys_skill_read` 対応を追加する際、`sourceTool == 'sys_skill_read'` の分岐を `_checkFileFreshness`（`FileStat.stat` 呼び出し）より前に置いて `SkillManifest.snapshotSha256` と比較すれば、Run 開始後にホスト上の `SKILL.md` が削除された場合でも `REQ-04.3` どおり `fresh`（スナップショット本文再供給）を保てる。
  2. `llm_router.dart` の `llmSeqCounter`（`llm_io.jsonl` の `llmSeq` 採番用）も `SessionSnapshotStore` の `counters` に含めるか既存 `llm_io.jsonl` 行数から継続すると、Resume 後の監査ログ連番も単調増加になってより綺麗である（7 カウンタ必須要件には含まれないため任意）。
次の作業への影響:
  内部実装時の配慮事項であり、現行仕様のままでも進行を妨げない。
対応候補 / 解消を確認する方法:
  （任意・見送り可）`WP-3` 実装時に `sourceTool == 'sys_skill_read'` 分岐を `FileStat.stat` より先に評価する。
```

---

## 7. レビュー・改訂履歴

- **2026-11-29 (`PT-06` 初回レビュー / `r1`)**: `fm-dev-reviewer` により計画 `r1` 全 13 文書・`env_manifest.md`・実コード 4 パッケージを独立照合。`Critical: 0`、`Must-fix: 3`（`RV-001`〜`RV-003`）、`Suggest: 3`（`RV-004`〜`RV-006`）を記録し、`Must-fix` 3 件解消後の差分再確認を条件として Lv.2 `plan` leader へ返却（初回版 `50_review_notes.md` SHA-256: `EFD1018DB57FA50F55BD827E6F5EF81A1E70BB4CEA5D1879B686275F5FBCE4E0`）。
- **2026-11-29 (`PT-09` 差分再レビュー / `r1`)**: `PT-07`（`fm-dev-architect` による `42_spec_context_and_skills.md`・`42_spec_actor_queue_and_resume.md` 改訂）および `PT-08`（`fm-dev-taskplanner` による `41_work_packages.md` 改訂）、ならびに `90_status.md`・`60_review_packet.md`・`env_manifest.md` 更新版を実コード（`llm_driver.dart`, `models_config.dart`, `llm_router.dart`, `vfs_namespace.dart`, `acp_server.dart`, `context_memory.dart`, `context_pager.dart`, `dirty_swap.dart`, `quota.dart`）と独立再照合。`RV-001`・`RV-002`・`RV-003` 全 3 件の完全解消、行頭設計定義 `D-801`〜`D-818`（18 件）一意維持、`WP-2 ∩ WP-3 = ∅` 維持、`packages/*` 未変更（`0` 件）、および `env_manifest.md` 全 13 文書 SHA-256 完全一致を確認。未解消 `Critical: 0`・未解消 `Must-fix: 0`（`Suggest: 3` は `通常` モードに基づき記録保持）により **`ready`（`WP-1` から実装進行可能）** と判定して Lv.2 `plan` leader へ返却。
- **2026-11-29 (`ACC-01` 独立受け入れ判定 / `r1`)**: `fm-dev-acceptance`（`conversation://34dd38b4-53e5-44c3-b629-84db32aea96c`）により `REQ-01`〜`REQ-13` 全 13 件 `pass`（`Critical: 0`, `Must-fix: 0`, `Suggest: 1` [`ACC-S1`]）。`通常` モードのため `ACC-S1` を以下のとおり見送り記録として保存（判定阻害なし）。

---

## 8. 独立受け入れ時見送り `Suggest`（`ACC-01` 記録）

### `ACC-S1`: `stage3_architecture_and_purity_test.dart` の `stdout` 増分監視における 64KB パイプ境界改行待ち堅牢化（見送り）

```text
所見ID: ACC-S1
指摘レベル: Suggest（通常モードのため判定阻害なし・見送り記録）
分類 / 対象版 / 対象箇所:
  Suggest（任意改善・見送り） / 受け入れ対象版（HEAD 90e64b458d1318ff2e45654059387f6f2d6e9e1f ＋ WP-1..6 ＋ AOT 3 .exe） /
  - packages/agent_acp/test/stage3_architecture_and_purity_test.dart (L738–745)
関連 REQ: REQ-13（Stage 3 E1 AOT NDJSON Purity テスト）
Evidence class / Evidence:
  E3 /
  - packages/agent_acp/test/stage3_architecture_and_purity_test.dart:"Timer.periodic(const Duration(milliseconds: 30), (timer) {"
  - packages/agent_acp/test/stage3_architecture_and_purity_test.dart:"final lines = const LineSplitter().convert(text);"
内容・見送り理由:
  当該テストの 30ms ポーリング監視ループでは `rawStdoutBytes` 全体を `LineSplitter().convert(text)` で分割し全行へ `jsonDecode` を実行している。将来 64KB パイプ境界をまたぐ途中チャンクが到着したタイミングで発火した場合でも誤検知しないよう、末尾改行（`\n`）到達済みの完全行のみをデコードする堅牢化が推奨される。
  現行の 76 ファイル・470 件（`stage3_architecture_and_purity_test.dart` 含む）は全件通過しており、合意済み要件・維持条件への不一致はないため、`通常` モードに基づき任意改善として本節に記録し見送りとした。
```
