# 60. レビューパケット（`60_review_packet.md`）— Step 2-3: `Kernel & Runtime Hook V2 基盤`

- **プラン**: `docs/plan_20261226_ring1_hook_v2/`（tier: `Full`, 計画版 `r1`, `worklog: disabled`）
- **基準ソース版**: `git HEAD 4507572`（`4507572c1ce88d0f57b2f5f38a9931ebfe35f82a`）
- **新たな利用者判断事項**: **なし**（未決 `B-1`〜`B-6` は全件案 1 にて利用者合意確定済み・未決 `A` = 0 件）

---

## 1. 誰の何が変わるか（要約）

- **対象者**: Phase C で追加するミドルウェア型 Ring 1 サービス（`agent_tool_assist`, `agent_verification`, `agent_governor`）の開発者、Ring 2 `LeadAgent`（チャット／自律タスク／復元セッション）、および監査ログ利用者。
- **変更内容**:
  1. **Ring 0 (`packages/agent_kernel`)**:
     - `HookAfterEnrichError` を導入し、失敗を成功に偽装せず・`code`/`reason`/`message`/`recoverable` を変えずに `hint`（FIFO 連結・上限 2,048 文字）と `details`（非破壊追記・上限付き）を `SecretRedactor` 適用下で安全補強できるようにする（`[D-2901]`）。
     - Stage 5 実行失敗に加え Stage 1 `EINVAL` 早期失敗でも Stage 6（`HookAfterEnrichError`＋`afterSyscall`）を実行する一方、権限拒否・クオータ超過・未公開コマンド・Stage 3/3.5/4 拒否は除外する（`[D-2902]`）。
     - Stage 3/3.5 事前フックの未捕捉例外を Fail-Closed（`EPERM: HOOK_ERROR`）、Stage 6 事後フックを Fail-Open で隔離する（`[D-2903]`）。
     - `ServiceAttributed{Syscall,Tx,Llm}Hook` ラッパーによりサービス所有 `serviceId` の偽装を構造的に防止し（`[D-2904]`）、`SyscallAuditRecord` / `LlmIoAuditRecord` へ後方互換オプショナル配列 `hookInterventions`（0 件時 JSON キー省略）を追加する（`[D-2905]`）。
  2. **Drivers (`packages/agent_drivers`)**:
     - `LlmChatSyscallExecutor` の `beforeLlmRequest` を Fail-Closed、`afterLlmResponse` を Fail-Open で隔離し、**`afterLlmResponse` 例外時でも `_recordUsageAndAnchor`（クオータ計上）と `llm_io.jsonl` 記録を絶対保証**する（`[D-2906]`）。
     - `LlmHookAppendTailNote` に `SecretRedactor`・上限キャップ・Segment 0/1 不変保護を強制する（`[D-2907]`）。
  3. **Core Runtime (`packages/agent_runtime`)**:
     - `ServiceSessionContribution` に `extraSyscallHooks` / `extraTxHooks` / `extraLlmHooks`（既定 `const []`）を追加し、`ServiceRegistry.applyContributionsToConfig` で `serviceId` 昇順・自動帰属・`appliedServiceIds` 冪等合成する（`[D-2908]`）。
     - `KernelBootstrapConfig` でセッション固有 Hook とサービス寄与 Hook（`serviceSyscallHooks` / `serviceTxHooks` / `serviceLlmHooks`）を分離し、`deriveChildSession` で `autonomousTaskExecution` / `rehydratedActor` のみサービス寄与 Hook を継承、`personaConsult` / `retrospective` は隔離する（`[D-2909]`, `[D-2910]`）。
     - `EventBusAuditLogSink` で `hookInterventions` を `kernel.syscall.audited` / `kernel.llm.io` へ透過配信する（`[D-2911]`）。
- **変わらないもの（維持条件）**:
  - コア固定 **43 syscall**（`kAcpSyscallCatalog` 42 記述子）、**13 パッケージ**、**6 本番 Ring 1 サービス**（本番サービス増設なし）、**64 RPC ルート**、`E3-1`〜`E3-7` 純粋性、および既存 6 本番サービスのソースコードはすべて無変更・100% 互換を維持する。

---

## 2. 解決済み判断事項と未確認事項

- **解決済み判断事項（`B-1`〜`B-6` 全件案 1 確定）**: [10_claim.md](./10_claim.md) §4 を参照。
- **未確認事項**: なし（調査 `A` = 0 件、利用者判断 `B` = 0 件）。
- **検証範囲（`B-6` 案 1）**: モック Ring 1 サービス 3 種統合テスト（`E1`）＋ 全 13 pkg `mise run check`（`E1`）＋ `mise run build` 3 `.exe` 再ビルド＆SDK 除外クリーン `PATH` 起動回帰（`E2`）＋ As-Built 3 文書突合（`E3`）。実 LLM 通信・本番 3 サービス実装・非 Windows OS は対象外。

---

## 3. 正本へのリンク

- 要望・背景・解決済み判断事項: [10_claim.md](./10_claim.md)
- 利用場面・スコープ: [20_app_requirement.md](./20_app_requirement.md)
- 要求・受け入れ条件・検証範囲: [30_requirement.md](./30_requirement.md)（`REQ-01`〜`REQ-07`）
- 全体仕様・影響棚卸し: [40_specification.md](./40_specification.md)（`D-2901`〜`D-2913`）
- 詳細仕様（Kernel / Drivers）: [42_spec_kernel_and_drivers.md](./42_spec_kernel_and_drivers.md)
- 詳細仕様（Runtime / Verification / Docs）: [42_spec_runtime_and_verification.md](./42_spec_runtime_and_verification.md)
- 作業パッケージ（5 Wave / 6 WP / 排他所有権）: [41_work_packages.md](./41_work_packages.md)
- 環境宣言: [env_manifest.md](./env_manifest.md)
- 進捗正本: [90_status.md](./90_status.md)
