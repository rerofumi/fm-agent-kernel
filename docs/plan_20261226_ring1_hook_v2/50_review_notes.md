# 50. 計画レビュー所見・判断履歴（`50_review_notes.md`）

- **プラン**: `docs/plan_20261226_ring1_hook_v2/`（tier: `Full`, 計画版 `r1`, 指摘対応モード: `通常`, `worklog: disabled`）
- **対象ソース版**: `git HEAD 4507572`（`4507572c1ce88d0f57b2f5f38a9931ebfe35f82a`）
- **レビュー担当**: `fm-dev-reviewer`（作業 ID: `PT-05`）
- **次の作業**: 計画 `ready` 承認後、`fm-dev-implement` による Wave 1（`WP-01`）〜 Wave 5（`WP-06`）の実装・検証・As-Built 文書同期、および独立受け入れ（`fm-dev-acceptance`）

---

## 1. レビュー結論（計画版 `r1` 初回独立レビュー）

- **総合判定**: **`ready`**
- **指摘サマリ**: `Critical`: **0 件** / `Must-fix`: **0 件** / `Suggest`: **3 件**（`RV-001`〜`RV-003`）
- **判定根拠**:
  1. **要求・合意との整合（`E3`, `E4`）**: [30_requirement.md](./30_requirement.md) の `REQ-01`〜`REQ-07`（全 7 件 `今回実装`・一意）および [10_claim.md](./10_claim.md) の利用者確定判断 `B-1`〜`B-6`（全件 案 1・未決 0 件）は、[40_specification.md](./40_specification.md)・[42_spec_kernel_and_drivers.md](./42_spec_kernel_and_drivers.md)（`D-2901`〜`D-2907`）・[42_spec_runtime_and_verification.md](./42_spec_runtime_and_verification.md)（`D-2908`〜`D-2913`）・[41_work_packages.md](./41_work_packages.md)（`WP-01`〜`WP-06`）へ抜け漏れ・矛盾なく対応付けられている（全 ID 一意・重複 0 件）。
  2. **実コード突合・反例・TCB 検証（`E3`）**: 基準版 `4507572` の実コード全 10 対象ファイルおよび呼び出し元（`AcpBootstrapWiring`, `ActorSessionManager`, `SessionSnapshotMapper`, `ChatWorkspaceRebindService`, `BoardCardSessionBinder`, `KanbanSystemService`）と突合した結果、以下を確認した：
     - `HookAfterResult` に対する網羅 `switch` は全 13 パッケージの `lib/`・`test/` に 0 件であり、`HookAfterEnrichError` 追加による既存コード破壊はない。
     - `SyscallHook` / `TxHook` / `LlmHook` インタフェースへの破壊的変更はなく、`ServiceSessionContribution` の新 3 フィールドも既定 `const []` のため既存 6 本番サービスと 100% ソース互換。
     - Stage 1 早期失敗の Stage 6 通知は明示フラグ `eligibleForStage6OnEarlyFailure` で Stage 1 `EINVAL` のみに限定されており、Stage 2 権限拒否・クオータ超過・未公開コマンド（`ENOENT: SERVICE_COMMAND_NOT_AVAILABLE`）・Stage 3/3.5/4 拒否が誤って Stage 6 へ抜ける抜け穴はない。
     - `afterLlmResponse` 未捕捉例外時のクオータ計上保証は、`_runAfterLlmHooks` の個別 `try/catch` と `execute` `finally` 先頭の `if (completedUsage != null && !usageRecorded)` の多層防御で成立している。
     - `ServiceAttributed*Hook` ラッパーの `unwrapAttributed*Hook` → `manifest.serviceId` 再ラップにより、`serviceId` 偽装が構造的に不可能。
     - `KernelBootstrapConfig` で `serviceSyscallHooks` / `serviceTxHooks` / `serviceLlmHooks` をセッション固有 `hooks` / `txHooks` / `llmHooks` と分離したため、`ActorSessionManager` / `SessionSnapshotMapper` / `ChatWorkspaceRebindService` の `.copyWith(hooks: effectiveHooks)` や `BoardCardSessionBinder` の `deriveChildSession(autonomousTaskExecution).copyWith(llmHooks: base.llmHooks, txHooks: base.txHooks)` でもサービス寄与 Hook が消失しない。
     - `packages/agent_kernel` は `HookErrorCallback` により `dart:io` 非依存（`E3-1`）を維持し、`KernelBootstrap.create` の `onHookError` は `SecretRedactor` 適用後に `stderr.writeln` へ出力するため `stdout` NDJSON 純粋性（`E3-3`）を侵害しない。
  3. **作業計画・排他所有権・ビルド可能性（`E3`, `E4`）**: [41_work_packages.md](./41_work_packages.md) の排他ファイル所有権は [40_specification.md](./40_specification.md) §4.2 の全 18 ファイル（実装 10・テスト 5・As-Built 文書 3）と 100% 一致（重複 0 件・漏れ 0 件）。Wave 1（`agent_kernel`）→ Wave 2（`WP-02` `agent_drivers` ∥ `WP-03` `agent_runtime` 非 bootstrap 部）→ Wave 3（`WP-04` `kernel_bootstrap.dart` ＋ 統合テスト）→ Wave 4（`WP-05` 全件検証＆3 `.exe` AOT）→ Wave 5（`WP-06` As-Built 3 文書）の依存関係に循環やビルド不能区間はなく、Wave 2 の 2 WP はファイル・パッケージ・コンパイル依存すべて独立して並列実行可能である。
  4. **環境宣言・レビュー資料**: [env_manifest.md](./env_manifest.md)（基準版 `4507572`・3 `.exe` 基準 SHA-256・基準 231 テストファイル・独立照合手順）および [60_review_packet.md](./60_review_packet.md) が整備済み。

---

## 2. 進められる範囲と開始条件

| 範囲 | 進行可否 | 根拠と開始条件 |
| :--- | :---: | :--- |
| **Wave 1 (`WP-01`) 〜 Wave 5 (`WP-06`) 全範囲** | **開始可能（`ready`）** | `Critical` / `Must-fix` 0 件。指摘対応モード `通常` に従い、下節の `Suggest` 3 件（`RV-001`〜`RV-003`）は実装時の申し送り事項として記録したうえで `fm-dev-implement` へ進行可能。開始条件: 各 Wave は [41_work_packages.md](./41_work_packages.md) §1 の Gate `G1`〜`G5` 通過を順に満たすこと。 |

---

## 3. 指摘事項一覧（`Critical`: 0 / `Must-fix`: 0 / `Suggest`: 3）

### `RV-001`（`Suggest`）

```text
所見ID: RV-001
分類 / 対象版 / 対象箇所: Suggest（任意改善・実装時申し送り） / 計画版 r1（git HEAD 4507572） / docs/plan_20261226_ring1_hook_v2/42_spec_kernel_and_drivers.md §2.1
Evidence class / Evidence: E3 / docs/plan_20261226_ring1_hook_v2/42_spec_kernel_and_drivers.md:"SyscallPolicyEvaluation.failure に以下を追加する", docs/plan_20261226_ring1_hook_v2/42_spec_kernel_and_drivers.md:"hookInterventions.addAll(precheck.hookInterventions);", packages/agent_kernel/lib/src/syscall_policy_pipeline.dart:"const SyscallPolicyEvaluation.success("
未実施・未解決: §2.1 では `SyscallPolicyEvaluation.failure` への `hookInterventions` 追加のみ明記されており、`SyscallPolicyEvaluation.success` コンストラクタへの `this.hookInterventions = const <HookInterventionRecord>[]`（および `eligibleForStage6OnEarlyFailure = false`）の追加が明示されていない。
次の作業への影響: 設計全体の意図（§2.3 の無条件 `hookInterventions.addAll(precheck.hookInterventions)` および `[D-2905]` §5.2 の `modify_args` 記録）から実装時に補完可能だが、見落とすと Stage 3/3.5 で `HookModifyArgs` 適用後に成功した syscall の `modify_args` 介入が監査ログへ残らない恐れがある。
対応候補 / 解消を確認する方法: WP-01 の `fm-dev-develop` 依頼時に「`SyscallPolicyEvaluation.success` にも `this.hookInterventions = const <HookInterventionRecord>[]` を持たせ、Stage 3/3.5 `HookModifyArgs` 成功経路でも `SyscallAuditRecord.hookInterventions` へ `action: 'modify_args'` が記録されることを `hook_v2_contracts_test.dart` で検証する」旨を申し送る。通常モードでは計画差し戻し不要。
```

### `RV-002`（`Suggest`）

```text
所見ID: RV-002
分類 / 対象版 / 対象箇所: Suggest（任意改善・実装時申し送り） / 計画版 r1（git HEAD 4507572） / docs/plan_20261226_ring1_hook_v2/42_spec_kernel_and_drivers.md §2.3
Evidence class / Evidence: E3 / docs/plan_20261226_ring1_hook_v2/42_spec_kernel_and_drivers.md:"sys_request_approval 内部の precheckTarget", packages/agent_kernel/lib/src/syscall_gate.dart:"final targetPrecheck = await _pipeline.evaluateStages1To4("
未実施・未解決: `sys_request_approval` 内部の `precheckTarget`（`isApprovalPrecheck: true`）で対象 syscall の Stage 3/3.5 Hook が介入した場合の `targetPrecheck.hookInterventions` を親 `sys_request_approval` の `SyscallAuditRecord` へ合算するか対象外とするかが明記されていない。
次の作業への影響: `ApprovalTargetPrecheck` の既存契約を変更せず、実 syscall 実行経路（親 `precheck.hookInterventions`）のみを記録する方針で要件 `REQ-01`〜`REQ-03` を満たすため進行阻害ではない。
対応候補 / 解消を確認する方法: WP-01 実装時は `ApprovalTargetPrecheck` を変更せず、親 `precheck.hookInterventions` のみを `SyscallAuditRecord` へ記録する（`isApprovalPrecheck: true` 経路は既存の軽量事前検証に留める）。
```

### `RV-003`（`Suggest`）

```text
所見ID: RV-003
分類 / 対象版 / 対象箇所: Suggest（任意改善・実装時申し送り） / 計画版 r1（git HEAD 4507572） / docs/plan_20261226_ring1_hook_v2/42_spec_runtime_and_verification.md §1.2, §3.1
Evidence class / Evidence: E3 / docs/plan_20261226_ring1_hook_v2/42_spec_runtime_and_verification.md:"base.copyWith(...) へ serviceSyscallHooks: List<SyscallHook>.unmodifiable", packages/agent_runtime/lib/src/bootstrap/bootstrap_config.dart:"final derivedCollaborators = RuntimeCollaboratorsConfig("
未実施・未解決: `deriveChildSession` が `autonomousTaskExecution` / `rehydratedActor` で `serviceSyscallHooks` / `serviceTxHooks` / `serviceLlmHooks` を継承する際、`ServiceRegistry.applyContributionsToConfig` を経由せずテスト等で直接可変リストを `KernelBootstrapConfig` へ渡したケースでも不変性を保つよう `List.unmodifiable` を徹底するとさらに堅牢になる。
次の作業への影響: 機能要件・既存契約への違反はなく進行阻害ではない。
対応候補 / 解消を確認する方法: WP-03 実装時に `applyContributionsToConfig` での `List.unmodifiable` 返却（§1.2(5)）を確実に守り、必要に応じて `deriveChildSession` でも不変リストを維持する。
```

---

## 4. 未確認事項

- **未確認事項**: **なし**（調査 `A` = 0 件、利用者判断 `B` = 0 件、対象版 `git HEAD 4507572` の実コード突合完了）。
