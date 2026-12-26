# 進捗正本（`90_status.md`）— Step 2-3: `Kernel & Runtime Hook V2 基盤`

```text
tier: Full
state: done
worklog: disabled
```

- 計画ディレクトリ: `docs/plan_20261226_ring1_hook_v2/`
- 基準ソース版: `git HEAD 4507572`（`4507572c1ce88d0f57b2f5f38a9931ebfe35f82a`、完了時未コミット差分: 実装 10 本・テスト 5 本・As-Built 文書 3 本・プラン文書・`docs/plan_index.md`・再ビルド済み `build/*.exe`、`.planworks/` 残留 0 件）
- 参照元ロードマップ: `docs/plan_20261226_ring1_nextgen_services/`（`01`〜`03`）、`docs/service_architect.md`、`docs/ref_kernel.md`
- 計画モード / 指摘対応モード: `通常`（`Critical` / `Must-fix` のみ修正対象、`Suggest` は `50_review_notes.md` に記録して見送り）
- 使用サブエージェントモデル: `inherit`（leader と同一モデル）
- 環境宣言: `docs/plan_20261226_ring1_hook_v2/env_manifest.md`

---

## 現在の進行

| 項目 | 内容 |
| --- | --- |
| 現在の工程 / 担当 | `implement`（`complete`・完了済み） / `Lv.2 implement leader`（トップ agent 兼任） |
| 担当 leader の実行参照 | 会話 `5ce268cd-5405-4da7-8952-a791f74b2c94` |
| 呼び出し元 / 返却先 | `Lv.1 process` / 利用者 |
| 工程の結果 | **`complete`**（`WP-01`〜`WP-06` 全 6 WP 実装・検証・As-Built 3 文書同期完了、独立受け入れ `fm-dev-acceptance`［`828ce5ee-3d58-461b-917f-94701722c7db`］にて **`REQ-01`〜`REQ-07` 全 7 件 `pass`**［`Critical: 0 / Must-fix: 0 / Suggest: 0`］） |
| 採用計画 | **`r1`**（基準ソース版 `git HEAD 4507572` / `4507572c1ce88d0f57b2f5f38a9931ebfe35f82a`、`docs/plan_20261226_ring1_hook_v2/{10_claim,20_app_requirement,30_requirement,40_specification,41_work_packages,42_spec_*,50_review_notes,60_review_packet,env_manifest}.md`、`50_review_notes.md` §1 `PT-05` `ready` 承認済み） |
| 改訂案 | なし |
| 再計画要求 | なし |
| 現在の作業 / 次の作業 | 全工程完了（未了作業 0 件・稼働中 subagent 0 件・コア 43 syscall / 13 pkg / 6 本番 Ring 1 / 64 RPC 維持） / なし（利用者へ最終完了報告を返却） |
| 保留理由 / 再開条件 | なし |
| 反復累積カウント | REQ ごとの差し戻し・確認再実行: `0/3`（上限: 各 REQ 累積 3 回）。ゴール全体の再計画 `RP`: `0/2`（上限: 累積 2 回） |

---

## 解決済み判断事項（`B-1`〜`B-6`・利用者合意済み）

- `B-1`: **案 1**（事前系 `beforeSyscall` / `onTxSquash` / `beforeLlmRequest` は Fail-Closed［`EPERM: HOOK_ERROR`］、事後系 `transformAfterSyscall` / `afterSyscall` / `afterLlmResponse` は Fail-Open［例外隔離・記録し、`afterLlmResponse` 例外時も `_recordUsageAndAnchor` クオータ計上保証］）
- `B-2`: **案 1**（Stage 5 実行失敗 ＋ Stage 1 `EINVAL`［引数不正・未知 syscall］のみ Stage 6 通知・`HookAfterEnrichError` 対象。Stage 2 権限拒否・クオータ超過・未公開コマンド・Stage 3/3.5/4 拒否は除外し情報漏洩防止）
- `B-3`: **案 1**（不変フィールド厳守 ＋ `hint` FIFO 改行連結追記［上限キャップ］＋ `details` 非破壊追記［既存キー上書き禁止・上限付き］＋ `SecretRedactor` 強制）
- `B-4`: **案 1**（`01` §4.2 準拠：`autonomousTaskExecution` / `rehydratedActor` でサービス寄与 Hook 継承、`personaConsult` / `retrospective` で隔離。セッション固有 Hook は全 4 種リセット維持）
- `B-5`: **案 1**（後方互換オプショナル配列 `hookInterventions`［`hookName`, `serviceId?`, `hookPoint`, `action`, `reason?`］を追加、介入 0 件時はキー省略で 100% 後方互換・`SystemEventBus` 透過配信）
- `B-6`: **案 1**（モック Ring 1 サービス 3 種統合テスト ＋ 全 13 pkg `mise run check` ＋ 3 `.exe` 再ビルド＆SDK 除外クリーン `PATH` 起動回帰、`E1`/`E2`/`E3` 完結・`EX` なし）

---

## 実装工程の作業追跡

（未了の実装・検証・受け入れ作業は 0 件。完了した `WP-01`〜`WP-06` および独立受け入れ判定 `ACC-01` はすべて末尾の「完了履歴」へ移動済み）

---

## REQ の実装・受け入れ

| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |
| --- | --- | --- | :---: | --- | :---: | --- | :---: | --- | --- |
| `REQ-01` | `HookAfterEnrichError` 契約（不変フィールド保護・`hint` FIFO 連結上限・`details` 非破壊追記上限・`SecretRedactor`）と Stage 5 失敗＋Stage 1 `EINVAL` 通知範囲整備 | `D-2901, D-2902` | `今回実装` | 単体・境界テスト＆実装照合 | `E1`, `E3` | `WP-01, WP-04, WP-05` | `implemented` | `packages/agent_kernel/lib/src/syscall_hook.dart:"class HookAfterEnrichError extends HookAfterResult"`, `packages/agent_kernel/lib/src/syscall_policy_pipeline.dart:"eligibleForStage6OnEarlyFailure: isEinval"`, `packages/agent_kernel/test/hook_v2_contracts_test.dart:"[D-2901] HookAfterEnrichError contracts & TCB invariants"` | **`pass`**（`fm-dev-acceptance` / `828ce5ee-3d58-461b-917f-94701722c7db` / `r1`） |
| `REQ-02` | 全 3 種 Hook 未捕捉例外隔離（事前 Fail-Closed / 事後 Fail-Open）と TCB 不変条件（`afterLlmResponse` 例外時クオータ計上保証・Tail Note 保護・Target Lock 維持） | `D-2903, D-2906, D-2907` | `今回実装` | 例外注入・TCB 回帰テスト＆実装照合 | `E1`, `E3` | `WP-01, WP-02, WP-04, WP-05` | `implemented` | `packages/agent_kernel/lib/src/syscall_policy_pipeline.dart:"_buildFailClosedHookErrorEvaluation"`, `packages/agent_drivers/lib/src/llm/llm_chat_syscall_executor.dart:"if (completedUsage != null && !usageRecorded)"`, `packages/agent_drivers/test/llm_hook_v2_resilience_test.dart:"afterLlmResponse uncaught exception is Fail-Open"` | **`pass`**（`fm-dev-acceptance` / `828ce5ee-3d58-461b-917f-94701722c7db` / `r1`） |
| `REQ-03` | 構造化監査ログ（`syscalls.jsonl` / `llm_io.jsonl`）＆`SystemEventBus` への `hookInterventions` 帰属記録と介入 0 件時キー省略による 100% 後方互換 | `D-2904, D-2905, D-2906, D-2907, D-2911` | `今回実装` | 監査 JSONL ラウンドトリップ＆EventBus テスト＆実装照合 | `E1`, `E3` | `WP-01, WP-02, WP-03, WP-04, WP-05` | `implemented` | `packages/agent_kernel/lib/src/audit_logger.dart:"class HookInterventionRecord"`, `packages/agent_runtime/lib/src/bootstrap/event_bus_audit_log_sink.dart:"'hookInterventions': record['hookInterventions']"`, `packages/agent_runtime/test/event_bus_core_publishers_test.dart:"EventBusAuditLogSink ([D-2403])"` | **`pass`**（`fm-dev-acceptance` / `828ce5ee-3d58-461b-917f-94701722c7db` / `r1`） |
| `REQ-04` | `ServiceSessionContribution` 3 種 Hook 寄与口追加と `ServiceRegistry` `serviceId` 昇順決定論的合成・所有 `serviceId` 自動帰属・冪等適用・`hidden` `0 tok` | `D-2904, D-2908, D-2909` | `今回実装` | `ServiceRegistry` 合成・冪等・帰属・トークンテスト＆実装照合 | `E1`, `E3` | `WP-01, WP-03, WP-04, WP-05` | `implemented` | `packages/agent_runtime/lib/src/services/system_service.dart:"extraSyscallHooks = const <SyscallHook>[]"`, `packages/agent_runtime/lib/src/services/service_registry.dart:"ServiceAttributedSyscallHook("`, `packages/agent_runtime/test/ring1_hook_v2_integration_test.dart:"zero Segment 0 token delta, deterministic serviceId ascending order, spoofing prevention, and appliedServiceIds idempotency"` | **`pass`**（`fm-dev-acceptance` / `828ce5ee-3d58-461b-917f-94701722c7db` / `r1`） |
| `REQ-05` | `deriveChildSession` のサービス寄与 Hook 継承マトリクス（`autonomousTaskExecution`/`rehydratedActor` 継承、`personaConsult`/`retrospective` 隔離）とセッション固有 Hook 分離 | `D-2909, D-2910` | `今回実装` | 4 種 `DerivedSessionKind` × 3 種 Hook マトリクステスト＆実装照合 | `E1`, `E3` | `WP-03, WP-04, WP-05` | `implemented` | `packages/agent_runtime/lib/src/bootstrap/bootstrap_config.dart:"serviceSyscallHooks: inheritsServiceContributions"`, `packages/agent_runtime/lib/src/kernel_bootstrap.dart:"...config.serviceSyscallHooks"`, `packages/agent_runtime/test/derive_child_session_and_primitives_test.dart:"KernelBootstrapConfig.deriveChildSession ([D-1917])"` | **`pass`**（`fm-dev-acceptance` / `828ce5ee-3d58-461b-917f-94701722c7db` / `r1`） |
| `REQ-06` | モック Ring 1 サービス 3 種 End-to-End 契約実証、コア 43 syscall 不変・`E3-1`〜`E3-7`・`mise run check`・`mise run build`（3 `.exe`）＆クリーン `PATH` 起動回帰 | `D-2912` | `今回実装` | 統合テスト・`mise run check`・`mise run build`＆クリーン `PATH` 観測 | `E1`, `E2`, `E3` | `WP-04, WP-05` | `implemented` | `packages/agent_runtime/test/ring1_hook_v2_integration_test.dart:"Ring 1 Hook V2 3-Mock E2E Integration"`, `packages/agent_acp/test/stage3_architecture_and_purity_test.dart:"E3-6 [D-2312], [D-2411], [D-2513], [D-2714], [D-2815]"`, `docs/plan_20261226_ring1_hook_v2/env_manifest.md:"8CAB3DD2E59C4B050935320F11FDDE386597655A5B4D33539C02B121A193BB7E"`, 13 pkg `+1440/1440` & クリーン `PATH` 3 `.exe` 実観測 | **`pass`**（`fm-dev-acceptance` / `828ce5ee-3d58-461b-917f-94701722c7db` / `r1`） |
| `REQ-07` | As-Built 現行 3 文書（`service_architect.md`, `architect.md`, `ref_kernel.md`）の Hook V2 契約同期 | `D-2913` | `今回実装` | 更新 3 文書と実装・テスト結果の突合 | `E3` | `WP-06` | `implemented` | `docs/ref_kernel.md:"### 6.3 Ring 0 / Drivers Hook V2 契約（Step 2-3 実装済み）"`, `docs/service_architect.md:"### 4.1.1 Ring 1 サービス Hook V2 寄与合成と"`, `docs/architect.md:"- **Hook V2 基盤（3 層責務境界・Step 2-3 実装済み）**:"` | **`pass`**（`fm-dev-acceptance` / `828ce5ee-3d58-461b-917f-94701722c7db` / `r1`） |

---

## 完了履歴

```text
履歴ID / 対象（作業・REQ/WP・文書）: PT-01 / 現行 Hook 実装 E3 調査・10_claim.md・20_app_requirement.md・30_requirement.md 初稿・未決 B-1〜B-6 抽出
担当 / 実行参照 / 対象版: fm-dev-requirement / f17c9f04-d4a9-413f-8292-85422b3fb68e / git HEAD 4507572
結果 / 証跡への参照: done（E3: docs/plan_20261226_ring1_hook_v2/10_claim.md:"現行コードベース", 30_requirement.md）。未決判断事項 B-1〜B-6 抽出完了（調査 A = 0 件）。afterLlmResponse 例外時のクオータ計上欠落 TCB バグを発見し REQ-02 へ組込済み
未了・次の引き渡し: 利用者へ B-1〜B-6 確認（needs_input）→ 回答受領後に PT-01b へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: PT-01b / 利用者確定判断（B-1〜B-6 全件案 1）の 10/20/30 最終確定反映
担当 / 実行参照 / 対象版: fm-dev-requirement / f17c9f04-d4a9-413f-8292-85422b3fb68e / git HEAD 4507572
結果 / 証跡への参照: done（E3: docs/plan_20261226_ring1_hook_v2/10_claim.md:"解決済み判断事項記録", 30_requirement.md:"REQ-01〜REQ-07 全 7 件とも 今回実装"）。未決 A/B = 0 件確定
未了・次の引き渡し: なし → PT-02（fm-dev-architect）へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: PT-02 / Hook V2 詳細設計（40_specification.md・42_spec_kernel_and_drivers.md・42_spec_runtime_and_verification.md、D-2901〜D-2913）
担当 / 実行参照 / 対象版: fm-dev-architect / f3ea1def-e601-4fde-a644-3d6ea626ccf9 / git HEAD 4507572
結果 / 証跡への参照: done（E3/E1: docs/plan_20261226_ring1_hook_v2/40_specification.md:"変更・新規作成対象ファイルの完全一覧", 42_spec_kernel_and_drivers.md:"D-2901:", 42_spec_runtime_and_verification.md:"D-2908:"）。D-2901〜D-2913 一意・重複 0 件、実装 10 本・テスト 5 本・As-Built 3 本棚卸し完了
未了・次の引き渡し: なし → PT-03（fm-dev-taskplanner）へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: PT-03 / 41_work_packages.md（5-Wave・6 WP・5 Gate・全 18 ファイル排他所有権総照合）
担当 / 実行参照 / 対象版: fm-dev-taskplanner / 09d1399e-2d3a-4bf5-9079-50c59c09629d / git HEAD 4507572
結果 / 証跡への参照: done（E3: docs/plan_20261226_ring1_hook_v2/41_work_packages.md:"全 18 ファイル 100% 割当済み・競合 0 件"）
未了・次の引き渡し: なし → PT-04 完了後 PT-05（fm-dev-reviewer）へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: PT-04 / env_manifest.md・60_review_packet.md 作成
担当 / 実行参照 / 対象版: Lv.2 plan leader / 5ce268cd-5405-4da7-8952-a791f74b2c94 / git HEAD 4507572
結果 / 証跡への参照: done（E3: docs/plan_20261226_ring1_hook_v2/env_manifest.md:"4507572c1ce88d0f57b2f5f38a9931ebfe35f82a", docs/plan_20261226_ring1_hook_v2/60_review_packet.md:"新たな利用者判断事項"）。Dart 3.14.1 / mise 2026.12.15 / 13 pkg 231 テストファイル / 既存 3 .exe SHA-256 採取済み
未了・次の引き渡し: なし → PT-05（fm-dev-reviewer）へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: PT-05 / 初回独立計画レビュー・50_review_notes.md
担当 / 実行参照 / 対象版: fm-dev-reviewer / b499713e-c09e-4a0e-9610-4deae2ee9f11 / git HEAD 4507572 (r1)
結果 / 証跡への参照: done（E3/E4: docs/plan_20261226_ring1_hook_v2/50_review_notes.md:"総合判定: ready"）。ready（Critical: 0 / Must-fix: 0 / Suggest: 3 [RV-001〜RV-003 記録見送り・実装時申し送り]）
未了・次の引き渡し: 計画 ready 返却完了 → Lv.2 implement leader（fm-dev-implement、Wave 1 WP-01 着手）へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: WP-01 / Wave 1: Ring 0 (packages/agent_kernel) Hook V2 基盤（REQ-01..04 / D-2901..2905 / RV-001・RV-002 反映）
担当 / 実行参照 / 対象版: fm-dev-develop / e7182896-234f-4ae9-b6f3-2efe776dcb88 / r1 (4507572)
結果 / 証跡への参照: done（E1/E3: agent_kernel analyze=0, hook_v2_contracts_test.dart +10, agent_kernel/test +204 全件合格, 対象 4 実装ファイル dart:io 0 件, 編集範囲 5 ファイル厳守）
未了・次の引き渡し: Gate G1 通過 → Wave 2（WP-02 ∥ WP-03）へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: WP-03 / Wave 2: Runtime サービス 3 種 Hook 寄与・合成・deriveChildSession 継承・EventBus 透過（REQ-03..05 / D-2908..2911 / RV-003 反映）
担当 / 実行参照 / 対象版: fm-dev-develop / 00cad1b4-3e4d-4294-a010-b3531a171c8e / r1 (WP-01 後)
結果 / 証跡への参照: done（E1/E3: agent_runtime analyze=0, derive_child_session_and_primitives_test.dart & event_bus_core_publishers_test.dart +20 全件合格, 排他 6 ファイル厳守）
未了・次の引き渡し: WP-02 完了・Gate G2 合流済み → Wave 3 WP-04 へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: WP-02 / Wave 2: Drivers LlmChatSyscallExecutor 例外隔離・クオータ絶対保証・Tail Note 保護・監査帰属（REQ-02,03 / D-2906,2907）
担当 / 実行参照 / 対象版: fm-dev-develop / 756197f7-1bfd-4ae0-9e10-9993138198d3 / r1 (WP-01 後)
結果 / 証跡への参照: done（E1/E3: agent_drivers analyze=0, llm_hook_v2_resilience_test.dart +5, agent_drivers/test +336 全件合格, 排他 2 ファイル厳守）
未了・次の引き渡し: Gate G2 合流通過 → Wave 3 WP-04 へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: WP-04 / Wave 3: KernelBootstrap 合成＆onHookError stderr 配線・モック Ring 1 サービス 3 種 E2E 統合（REQ-04..06 / D-2909,2912）
担当 / 実行参照 / 対象版: fm-dev-develop / 923c8944-9a45-4633-b6c6-15cda9bccd0f / r1 (Gate G2 後)
結果 / 証跡への参照: done（E1/E3: agent_runtime analyze=0, ring1_hook_v2_integration_test.dart +5, agent_runtime/test +205 全件合格, stage3_architecture_and_purity_test.dart +10 全件合格, 排他 2 ファイル厳守）
未了・次の引き渡し: Gate G3 通過 → Wave 4 WP-05（fm-dev-tester）へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: WP-05 / Wave 4: 全 13 pkg 検査・3 .exe 再ビルド＆SHA-256 採取・SDK 除外クリーン PATH 起動回帰（REQ-06 / D-2912）
担当 / 実行参照 / 対象版: fm-dev-tester / 0b93b86d-982f-454f-9549-10260fac6abe / r1 (Gate G3 後)
結果 / 証跡への参照: done（E1/E2/E3: mise run build 3 .exe 更新・SHA-256 採取［docs/plan_20261226_ring1_hook_v2/env_manifest.md:"8CAB3DD2E59C4B050935320F11FDDE386597655A5B4D33539C02B121A193BB7E"］、web:check OK、13 pkg analyze=0、dart test --concurrency=4 +1440/1440 合格、stage3_* 10/10、234 テストファイル、クリーン PATH 6 観測全合格［3 .exe --help / context inspect full・core / daemon initialize 純粋 NDJSON］）
未了・次の引き渡し: Gate G4 通過・env_manifest.md 更新済み → Wave 5 WP-06（fm-dev-release）へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: WP-06 / Wave 5: As-Built 現行 3 文書同期（REQ-07 / D-2913）
担当 / 実行参照 / 対象版: fm-dev-release / a2f23909-cdcc-4737-9d86-340fc22048de / r1 (Gate G4 後)
結果 / 証跡への参照: done（E3/E1: docs/{ref_kernel,service_architect,architect}.md 3 文書同期［3 files changed, +68/-20］・実装定数＆WP-05 数値突合済み、packages/・build/ 無変更）
未了・次の引き渡し: Gate G5 通過・env_manifest.md 更新済み → 最終独立受け入れ ACC-01（fm-dev-acceptance）へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: ACC-01 / 最終独立受け入れ判定（REQ-01〜REQ-07 全 7 件）
担当 / 実行参照 / 対象版: fm-dev-acceptance / 828ce5ee-3d58-461b-917f-94701722c7db / r1 (WP-01〜WP-06 完了後)
結果 / 証跡への参照: done（E1/E2/E3: env_manifest.md 独立照合全一致［HEAD・git status・3 .exe SHA-256・234 テストファイル・Dart 3.14.1/mise 2026.12.15・.planworks/ 残留 0］、3 pkg dart analyze=0、代表 6 テストファイル独立再実行 +50/50 合格、クリーン PATH 3 .exe 実起動観測合格、実装 10 本＆As-Built 3 文書突合完了。REQ-01〜REQ-07 全 7 件 pass［Critical: 0 / Must-fix: 0 / Suggest: 0］）
未了・次の引き渡し: 全要件 pass 確定 → 90_status.md done・docs/plan_index.md 同期・利用者へ完了報告へ
```
