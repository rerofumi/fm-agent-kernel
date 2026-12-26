# 40. 設計仕様書（全体構成・マップ・影響棚卸し）（`40_specification.md`）

- **プラン**: `docs/plan_20261226_ring1_hook_v2/`（tier: `Full`, `worklog: disabled`）
- **対象版**: Git `HEAD` `4507572`（`4507572c1ce88d0f57b2f5f38a9931ebfe35f82a`）
- **入力正本**: [10_claim.md](./10_claim.md) / [20_app_requirement.md](./20_app_requirement.md) / [30_requirement.md](./30_requirement.md)（`REQ-01`〜`REQ-07` 全 7 件確定済み、未決事項 0 件）
- **設計項目 ID 帯域**: `[D-2901]`〜`[D-2913]`（既存 `plan_20261226_ring1_mcp_hub` の `D-2801`〜`D-2815` と非衝突・一意）
- **分割構成（マップ）**:
  - **本書（`40_specification.md`）**: 全体構造、設計項目マスターマップ（`REQ` 網羅表）、優先順位・競合規則・副作用許容境界、TCB/アーキテクチャ不変条件、機械検索に基づく影響棚卸しと変更・新規ファイル完全一覧、採用理由・見送り案。
  - **[42_spec_kernel_and_drivers.md](./42_spec_kernel_and_drivers.md)**: Ring 0（`packages/agent_kernel`）および Drivers（`packages/agent_drivers`）の詳細設計と確認手順（`D-2901`〜`D-2907` / `REQ-01`, `REQ-02`, `REQ-03`）。
  - **[42_spec_runtime_and_verification.md](./42_spec_runtime_and_verification.md)**: Core Runtime（`packages/agent_runtime`）・モック Ring 1 サービス 3 種統合実証・As-Built 文書同期の詳細設計と確認手順（`D-2908`〜`D-2913` / `REQ-03`, `REQ-04`, `REQ-05`, `REQ-06`, `REQ-07`）。

---

## 1. 全体アーキテクチャと責務境界

本設計は、後続 Phase C の 3 つのミドルウェア型 Ring 1 サービス（`tool_assist`, `verification`, `governor`）が **Ring 0（`packages/agent_kernel`）を 1 行も再変更せず** に実装できるよう、3 層の Hook V2 契約を 1 回で完結させる。

```mermaid
flowchart TB
  subgraph R1["Ring 1 Services (packages/agent_runtime 経由でマウント)"]
    S1["ServiceSessionContribution\n(extraSyscallHooks / extraTxHooks / extraLlmHooks)"]
    REG["ServiceRegistry.applyContributionsToConfig\n(serviceId 昇順・ServiceAttributed*Hook 自動ラップ・appliedServiceIds 冪等)"]
    S1 --> REG
  end

  subgraph RT["Core Runtime (packages/agent_runtime)"]
    CFG["KernelBootstrapConfig\nセッション固有 hooks/txHooks/llmHooks\nサービス寄与 serviceSyscallHooks/serviceTxHooks/serviceLlmHooks"]
    DER["deriveChildSession\nautonomousTaskExecution / rehydratedActor: サービス Hook 継承\npersonaConsult / retrospective: 隔離"]
    BOOT["KernelBootstrap.create\n合成順: コア → セッション固有 → サービス寄与 (serviceId 昇順)"]
    EB["EventBusAuditLogSink\nkernel.syscall.audited / kernel.llm.io へ hookInterventions 透過配信"]
    REG --> CFG --> DER --> BOOT
  end

  subgraph R0["Ring 0 TCB (packages/agent_kernel — E3-1 純粋・dart:io 禁止)"]
    PIPE["SyscallPolicyPipeline (Stage 1..4)\nStage 1 EINVAL 早期失敗フラグ\nStage 3/3.5 Fail-Closed 例外隔離 (EPERM: HOOK_ERROR)"]
    GATE["SyscallGate (Stage 6..8)\nHookAfterEnrichError (不変フィールド保護・FIFO/非破壊上限・Redactor)\nStage 6 Fail-Open 例外隔離\nSyscallAuditRecord.hookInterventions (0 件時キー省略)"]
    PIPE --> GATE
  end

  subgraph DRV["Drivers (packages/agent_drivers)"]
    LLM["LlmChatSyscallExecutor (sys_llm_chat)\nbeforeLlmRequest: Fail-Closed (EPERM: HOOK_ERROR) + Tail Note 保護\nafterLlmResponse: Fail-Open + _recordUsageAndAnchor 絶対保証\nLlmIoAuditRecord.hookInterventions (0 件時キー省略)"]
  end

  BOOT --> GATE
  BOOT --> LLM
  GATE --> EB
  LLM --> EB
```

### 変更箇所と既存維持箇所の切り分け

| 層 / パッケージ | 変更する責務 | 変更せず維持する責務 |
| :--- | :--- | :--- |
| **Ring 0** (`packages/agent_kernel`) | `HookAfterEnrichError`・`ServiceAttributed*Hook` ラッパー・Stage 1 `EINVAL` 早期失敗の Stage 6 通知・Stage 3/3.5 Fail-Closed＆Stage 6 Fail-Open 例外隔離・`HookInterventionRecord`・`SyscallAuditRecord`/`LlmIoAuditRecord` 拡張 | `E3-1` 純粋性（`dart:io` 禁止）、Stage 3 Target Lock、`'svc:<id>'` スコープ強制、`HookAfterReplace` 失敗偽装禁止、Stage 6 単一ループ順序（`transform:h1 → after:h1 → transform:h2 → after:h2`）、`AuditLogger` の JSONL シリアライズ構造（介入 0 件時キー省略） |
| **Drivers** (`packages/agent_drivers`) | `LlmChatSyscallExecutor` の `beforeLlmRequest` Fail-Closed / `afterLlmResponse` Fail-Open 例外隔離、`_recordUsageAndAnchor`＆`llm_io.jsonl` 絶対保証、`LlmHookAppendTailNote` 上限・`SecretRedactor` 強制、`hookInterventions` 記録 | Segment 0/1 不変、Case A ページデルタ管理、`ProviderExecutionQueue`・リトライ・Vision preflight・Cache Miss 監視 |
| **Core Runtime** (`packages/agent_runtime`) | `ServiceSessionContribution` 3 寄与口、`ServiceRegistry.applyContributionsToConfig` の `serviceId` 昇順ラップ＆冪等合成、`KernelBootstrapConfig` のサービス寄与 Hook 分離、`deriveChildSession` 継承マトリクス、`KernelBootstrap.create` 合成＆`onHookError` stderr 配線、`EventBusAuditLogSink` 透過配信 | 既存 6 本番サービスのソースコード（無変更で 100% 互換）、コア 43 syscall（`kAcpSyscallCatalog` 42 記述子）、セッション固有 `hooks`/`txHooks`/`llmHooks` の全種別リセット契約、`AcpBootstrapWiring` 64 RPC ルート |

---

## 2. 設計項目マスターマップ（`REQ-01`〜`REQ-07` 全網羅対応表）

各設計項目の正式定義（行頭 `D-29xx: <項目名>`）は分割先の `42_spec_*.md` に 1 か所だけ配置し、本書では `[D-29xx]` として参照する。

| 設計 ID | 項目名 | 対応 REQ | 対象パッケージ | 詳細仕様 |
| :--- | :--- | :---: | :--- | :--- |
| `[D-2901]` | `HookAfterEnrichError` 契約・不変条件・FIFO マージ／上限キャップ・`SecretRedactor` 強制 | `REQ-01` | `agent_kernel` | [42_spec_kernel_and_drivers.md](./42_spec_kernel_and_drivers.md) §1 |
| `[D-2902]` | Stage 1 `EINVAL` 早期失敗時の Stage 6 通知・`HookAfterEnrichError` 適用境界 | `REQ-01` | `agent_kernel` | [42_spec_kernel_and_drivers.md](./42_spec_kernel_and_drivers.md) §2 |
| `[D-2903]` | `SyscallPolicyPipeline`（Stage 3/3.5）Fail-Closed 例外隔離＆`SyscallGate`（Stage 6）Fail-Open 例外隔離 | `REQ-02` | `agent_kernel` | [42_spec_kernel_and_drivers.md](./42_spec_kernel_and_drivers.md) §3 |
| `[D-2904]` | Hook 所有 `serviceId` 帰属契約（`ServiceAttributed*Hook` ラッパー・偽装防止・`E3-1` 純粋性維持） | `REQ-03`, `REQ-04` | `agent_kernel` | [42_spec_kernel_and_drivers.md](./42_spec_kernel_and_drivers.md) §4 |
| `[D-2905]` | `HookInterventionRecord` と `SyscallAuditRecord` / `LlmIoAuditRecord` 後方互換スキーマ拡張 | `REQ-03` | `agent_kernel` | [42_spec_kernel_and_drivers.md](./42_spec_kernel_and_drivers.md) §5 |
| `[D-2906]` | `LlmChatSyscallExecutor` の `LlmHook` 例外隔離と `afterLlmResponse` 例外時クオータ計上・監査絶対保証 | `REQ-02`, `REQ-03` | `agent_drivers` | [42_spec_kernel_and_drivers.md](./42_spec_kernel_and_drivers.md) §6 |
| `[D-2907]` | `LlmHookAppendTailNote` のサイズ上限・`SecretRedactor` 強制・Segment 0/1 不変保護と介入記録 | `REQ-02`, `REQ-03` | `agent_drivers` | [42_spec_kernel_and_drivers.md](./42_spec_kernel_and_drivers.md) §7 |
| `[D-2908]` | `ServiceSessionContribution` 3 種 Hook 寄与口と `ServiceRegistry` 決定論的合成・自動帰属・冪等適用 | `REQ-04` | `agent_runtime` | [42_spec_runtime_and_verification.md](./42_spec_runtime_and_verification.md) §1 |
| `[D-2909]` | `KernelBootstrapConfig` のセッション固有／サービス寄与 Hook 分離と `KernelBootstrap.create` 合成実行順 | `REQ-04`, `REQ-05` | `agent_runtime` | [42_spec_runtime_and_verification.md](./42_spec_runtime_and_verification.md) §2 |
| `[D-2910]` | `KernelBootstrapConfig.deriveChildSession` 継承マトリクスと全セッション生成・復元経路の棚卸し | `REQ-05` | `agent_runtime` | [42_spec_runtime_and_verification.md](./42_spec_runtime_and_verification.md) §3 |
| `[D-2911]` | `EventBusAuditLogSink` の `hookInterventions` 透過配信契約（`kernel.syscall.audited` / `kernel.llm.io`） | `REQ-03` | `agent_runtime` | [42_spec_runtime_and_verification.md](./42_spec_runtime_and_verification.md) §4 |
| `[D-2912]` | モック Ring 1 サービス 3 種統合契約テスト・不変条件検証・3 `.exe` AOT クリーン `PATH` 回帰手順 | `REQ-06` | `agent_runtime` / 全 13 pkg | [42_spec_runtime_and_verification.md](./42_spec_runtime_and_verification.md) §5 |
| `[D-2913]` | As-Built 現行 3 文書（`service_architect.md`, `architect.md`, `ref_kernel.md`）Hook V2 契約同期 | `REQ-07` | `docs/` | [42_spec_runtime_and_verification.md](./42_spec_runtime_and_verification.md) §6 |

---

## 3. 優先順位・競合時の勝敗規則・副作用の許容境界（単一正本）

設計全体で矛盾を生まないため、優先順位と副作用境界を本節に一元定義する。

### 3.1 Hook 合成・実行順序の優先順位

1. **`SyscallHook`（`SyscallGate`）**:
   `[コア組込（AntiGitHabitGuardHook, SkillUsageTrackerHook）]` → `[セッション固有（config.hooks、登録順 FIFO）]` → `[Ring 1 サービス寄与（config.serviceSyscallHooks、serviceId 昇順 → 各サービス内 FIFO）]`。
2. **`TxHook`（`SyscallGate` Stage 3.5 `sys_tx_squash`）**:
   `[セッション固有（config.txHooks、登録順 FIFO）]` → `[Ring 1 サービス寄与（config.serviceTxHooks、serviceId 昇順 → 各サービス内 FIFO）]`。
3. **`LlmHook`（`LlmChatSyscallExecutor` `sys_llm_chat`）**:
   `[セッション固有（config.llmHooks、登録順 FIFO）]` → `[Ring 1 サービス寄与（config.serviceLlmHooks、serviceId 昇順 → 各サービス内 FIFO）]`。
4. **競合時の勝敗規則**:
   - **事前フェーズ（`beforeSyscall`, `onTxSquash`, `beforeLlmRequest`）**: 先行フックが `HookBlock` / `LlmHookBlock` または未捕捉例外（Fail-Closed `EPERM: HOOK_ERROR`）を返した時点で即時短絡終了し、後続フック・承認・ドライバ／LLM 呼出を実行しない。`HookModifyArgs` 後に再検証（Stage 1/2・Target Lock）で失敗した場合も即時短絡する。
   - **事後フェーズ（`transformAfterSyscall`, `afterSyscall`, `afterLlmResponse`）**: 先行フックの `LlmHookAfterBlock` は即時短絡（ただし実クオータ計上と監査記録は必須実行）。`HookAfterReplace`（`result.ok == true` のみ）・`HookAfterEnrichError`（`result.ok == false` のみ）・`LlmHookAfterReplaceText` は FIFO 順に直前出力へ累積適用する。未捕捉例外は Fail-Open で隔離し、直前までの有効結果を保持したまま後続フックへ継続する。
   - **`HookAfterEnrichError` 内の `details` キー競合**: 既存キー（カーネル・ドライバまたは先行フックが設定済みのキー）が常に勝つ（後続フックによる上書き禁止）。
   - **所有 `serviceId` 帰属の勝敗**: `ServiceRegistry.applyContributionsToConfig` が付与する `service.manifest.serviceId` が常に勝つ。サービス側が偽装した `ServiceAttributed*Hook` ラッパーは合成時に剥がして再ラップする。

### 3.2 副作用の許容境界

| フェーズ | 副作用の許容境界 |
| :--- | :--- |
| **Stage 1 `EINVAL` 早期失敗 → Stage 6** | ドライバ（Stage 5）・承認（Stage 4）・クオータ加算（Stage 2）はいずれも未実行。Stage 6 フックは `SyscallError` の `hint`/`details` 補強（メモリ上）と観測のみ許可し、永続副作用（`syscalls.jsonl` 追記）は Stage 8 `finally` でのみ行う。 |
| **Stage 3 / 3.5（`beforeSyscall` / `onTxSquash`）** | 承認（Stage 4）およびドライバ副作用（Stage 5）より**前**に完了する。例外発生時は Fail-Closed で Stage 4/5 を完全に抑止する。 |
| **Stage 6（`transformAfterSyscall` / `afterSyscall`）** | Stage 5 の副作用はすでに完了済みのため、Fail-Open で完了済み結果と Stage 7（`IoPayloadCapper`）・Stage 8（`SecretRedactor`・`AuditLogger`）の完遂を保証する。 |
| **`sys_llm_chat` Step 4（`beforeLlmRequest`）** | LLM プロバイダ API 呼出（Step 6）より**前**に完了する。ブロック／例外時は課金・ネットワーク呼出を一切発生させない。 |
| **`sys_llm_chat` Step 7〜8（`afterLlmResponse`）** | Step 6 の LLM 呼出（トークン・コスト消費）は完了済みのため、`afterLlmResponse` のブロック・テキスト置換・例外のいずれにおいても、必ず `_recordUsageAndAnchor`（クオータ計上）と `finally` の `llm_io.jsonl` 記録を実行する。 |

---

## 4. 機械検索に基づく影響棚卸しと変更・新規ファイル一覧

基準版 `git HEAD 4507572` に対し `git grep` で全 13 パッケージ（`lib/`・`test/`）を機械検索した結果を以下に示す。

### 4.1 機械検索シンボル別ヒット全数（`lib/` / `test/` 別）

| 検索対象シンボル | `lib/` ヒット数（ファイル数） | `test/` ヒット数（ファイル数） | 互換性・追従要否 |
| :--- | :---: | :---: | :--- |
| `HookAfterResult` / `HookAfterReplace` / `HookAfterKeep` | 9 件（2 ファイル: `syscall_hook.dart`, `syscall_gate.dart`） | 12 件（3 ファイル） | `HookAfterResult` は `sealed class`。`lib/` 内の網羅 `switch` は 0 件（`if (transformed is HookAfterReplace)` のみ）。`test/` 内の網羅 `switch` も 0 件のため既存コード破壊なし。 |
| `SyscallHook` / `BaseSyscallHook` 実装クラス | 7 クラス（`agent_kernel` 1, `agent_drivers` 1, `agent_runtime` 2, `agent_acp` 1, `agent_kanban` 2） | 15 クラス（4 パッケージ） | `SyscallHook` インタフェース自体への破壊的変更なし（帰属はラッパー `[D-2904]`）。既存全実装 100% ソース互換。 |
| `TxHook` / `LlmHook` / `BaseLlmHook` 実装クラス | 1 クラス（`BaseLlmHook`） | 13 クラス（3 パッケージ） | インタフェース破壊的変更なし。既存全実装 100% ソース互換。 |
| `SyscallAuditRecord` / `LlmIoAuditRecord` | 15 件（5 ファイル） | 25 件（10 ファイル） | `hookInterventions` はオプショナル（既定 `null`）・0 件時 JSON キー省略のため既存呼び出し・JSON 比較テスト 100% 互換。 |
| `ServiceSessionContribution` | 15 件（7 ファイル: `system_service.dart` + 本番 6 サービス） | 12 件（6 ファイル） | 3 フィールドすべて既定値 `const []` のため既存 6 本番サービス・全テスト 100% 互換。 |
| `applyContributionsToConfig` | 4 件（3 ファイル: `service_registry.dart`, `acp_bootstrap_wiring.dart`, `kanban_system_service.dart`） | 7 件（5 ファイル） | 既存シグネチャ不変。内部でサービス寄与 Hook を合成するため全呼び出し元へ自動適用。 |
| `deriveChildSession` | 10 件（5 ファイル: `bootstrap_config.dart`, `kernel_bootstrap.dart`, `persona_consult_runner.dart`, `board_card_session_binder.dart`, `retrospective_runner.dart`） | 7 件（2 ファイル: `derive_child_session_and_primitives_test.dart`, `event_bus_core_publishers_test.dart`） | 既存シグネチャ不変。`serviceSyscallHooks` / `serviceTxHooks` / `serviceLlmHooks` を `inheritsServiceContributions` 同期で継承／隔離し、セッション固有 `hooks` / `txHooks` / `llmHooks` はリセット維持。 |
| `EventBusAuditLogSink` | 2 ファイル（`event_bus_audit_log_sink.dart`, `bootstrap_driver_wiring.dart`） | 1 ファイル（`event_bus_core_publishers_test.dart`） | `_buildSyscallPayload` / `_buildLlmIoPayload` にオプショナル `hookInterventions` 透過を追加（不在時キー省略）。 |
| `KernelBootstrapConfig(` 生成箇所（`lib/` 全数） | 8 箇所（7 ファイル: `actor_session_manager.dart`, `session_snapshot_mapper.dart`, `chat_workspace_rebind_service.dart`, `persona_consult_runner.dart`, `retrospective_runner.dart` ×2, `task_decomposition_service.dart`, `bootstrap_config.dart`） | — | 全経路の棚卸し完了（[42_spec_runtime_and_verification.md](./42_spec_runtime_and_verification.md) §3.2）。漏れゼロ。 |

### 4.2 変更・新規作成対象ファイルの完全一覧（`fm-dev-taskplanner` 入力）

| 種別 | ファイルパス | 対応設計 ID | 変更内容の要約 |
| :---: | :--- | :--- | :--- |
| **変更** | `packages/agent_kernel/lib/src/syscall_hook.dart` | `[D-2901]`, `[D-2904]` | `HookAfterEnrichError` 追加、`ServiceAttributedSyscallHook` / `ServiceAttributedTxHook` / `ServiceAttributedLlmHook` ＆ `resolveHookServiceId` / `unwrapAttributed*Hook` 追加、`HookErrorCallback` 型定義 |
| **変更** | `packages/agent_kernel/lib/src/audit_logger.dart` | `[D-2905]` | `HookInterventionRecord` 追加、`SyscallAuditRecord` / `LlmIoAuditRecord` へオプショナル `hookInterventions` 追加（`toJson` で空/null 省略、`SyscallAuditRecord.fromJson` 復元対応） |
| **変更** | `packages/agent_kernel/lib/src/syscall_policy_pipeline.dart` | `[D-2902]`, `[D-2903]`, `[D-2905]` | `SyscallPolicyEvaluation` へ `eligibleForStage6OnEarlyFailure`・`hookInterventions` 追加、Stage 1 `EINVAL` 早期失敗時の `hookContext` 生成、Stage 3（通常＆`sys_service_call`）・Stage 3.5 `onTxSquash` の Fail-Closed 例外隔離（`EPERM: HOOK_ERROR`）と `hookInterventions` 記録、`onHookError` 通知 |
| **変更** | `packages/agent_kernel/lib/src/syscall_gate.dart` | `[D-2901]`, `[D-2902]`, `[D-2903]`, `[D-2905]` | Stage 1 `EINVAL` 早期失敗時の Stage 6 実行分岐、`HookAfterEnrichError` マージ（不変フィールド保護・FIFO `hint` 上限・非破壊 `details` 上限・`SecretRedactor` 強制）、Stage 6 Fail-Open 例外隔離＆`onHookError` 通知、`SyscallAuditRecord.hookInterventions` 記録 |
| **変更** | `packages/agent_drivers/lib/src/llm/llm_chat_syscall_executor.dart` | `[D-2906]`, `[D-2907]` | `onHookError` 受け口追加、`beforeLlmRequest` Fail-Closed 例外隔離（`EPERM: HOOK_ERROR`）・Tail Note `SecretRedactor`＆上限保護、`afterLlmResponse` Fail-Open 例外隔離＆`_recordUsageAndAnchor`＋`llm_io.jsonl` 絶対保証、`LlmIoAuditRecord.hookInterventions` 記録（`buildLlmChatSyscallDefinition` にも `onHookError` 透過） |
| **変更** | `packages/agent_runtime/lib/src/services/system_service.dart` | `[D-2908]` | `ServiceSessionContribution` へ `extraSyscallHooks`, `extraTxHooks`, `extraLlmHooks`（既定 `const []`）追加 |
| **変更** | `packages/agent_runtime/lib/src/services/service_registry.dart` | `[D-2908]` | `applyContributionsToConfig` で `serviceId` 昇順に 3 種 Hook をアンラップ＆`ServiceAttributed*Hook` ラップして `serviceSyscallHooks` / `serviceTxHooks` / `serviceLlmHooks` へ冪等合成 |
| **変更** | `packages/agent_runtime/lib/src/bootstrap/bootstrap_config.dart` | `[D-2909]`, `[D-2910]` | `RuntimeCollaboratorsConfig` / `KernelBootstrapConfig` へ `serviceSyscallHooks`, `serviceTxHooks`, `serviceLlmHooks` 追加、`deriveChildSession` で `inheritsServiceContributions` に同期して継承／隔離 |
| **変更** | `packages/agent_runtime/lib/src/kernel_bootstrap.dart` | `[D-2909]` | `SyscallGate` および `buildLlmChatSyscallDefinition` へセッション固有＋サービス寄与 Hook を決定論的順序で合成し、`onHookError` を `stderr.writeln`（`SecretRedactor` 適用済み）へ配線 |
| **変更** | `packages/agent_runtime/lib/src/bootstrap/event_bus_audit_log_sink.dart` | `[D-2911]` | `_buildSyscallPayload` / `_buildLlmIoPayload` で `hookInterventions` が存在する場合に透過配信 |
| **新規** | `packages/agent_kernel/test/hook_v2_contracts_test.dart` | `[D-2901]`〜`[D-2905]` | `HookAfterEnrichError`・Stage 1 `EINVAL` 境界・Stage 3/3.5 Fail-Closed＆Stage 6 Fail-Open 例外隔離・`ServiceAttributed*Hook`・`SyscallAuditRecord`/`LlmIoAuditRecord` 互換＆`hookInterventions` 単体・境界テスト |
| **新規** | `packages/agent_drivers/test/llm_hook_v2_resilience_test.dart` | `[D-2906]`, `[D-2907]` | `beforeLlmRequest` Fail-Closed・`afterLlmResponse` Fail-Open＆クオータ計上絶対保証・Tail Note 秘密マスク／上限／Segment 0/1 不変・`LlmIoAuditRecord.hookInterventions` テスト |
| **変更** | `packages/agent_runtime/test/derive_child_session_and_primitives_test.dart` | `[D-2910]` | 4 種 `DerivedSessionKind` × 3 種サービス寄与 Hook ＋セッション固有 Hook の全マトリクス検証追加 |
| **変更** | `packages/agent_runtime/test/event_bus_core_publishers_test.dart` | `[D-2911]` | `EventBusAuditLogSink` の `hookInterventions` 透過配信・0 件時省略テスト追加 |
| **新規** | `packages/agent_runtime/test/ring1_hook_v2_integration_test.dart` | `[D-2908]`〜`[D-2912]` | モック Ring 1 サービス 3 種（`mock_tool_assist`, `mock_verification`, `mock_governor`）同時マウント E2E 契約実証（Segment 0 増分 `0 tok`・逆順マウント決定論的 `serviceId` 昇順・偽装防止・`appliedServiceIds` 冪等・`deriveChildSession` 実発火・`hookInterventions` 監査＆EventBus・例外隔離） |
| **変更** | `docs/service_architect.md`, `docs/architect.md`, `docs/ref_kernel.md` | `[D-2913]` | Hook V2 契約の As-Built 同期（未実装の Phase C 3 サービスとの明確な区別を含む） |

---

## 5. 採用理由と主要見送り案

| 判断領域 | 採用案 | 見送り案と見送り理由 |
| :--- | :--- | :--- |
| **Hook 所有 `serviceId` 帰属（`[D-2904]`）** | `agent_kernel` に `final class ServiceAttributed{Syscall,Tx,Llm}Hook` を置き、`ServiceRegistry` が既存ラッパーを剥がしたうえで `manifest.serviceId` で強制ラップする。 | `SyscallHook` インタフェースに `String? get serviceId` を追加する案 → ① 既存全実装への波及は小さくてもサービス側が他サービス ID を自由に偽装できる、② `BaseSyscallHook` を継承しない直接実装の破壊的変更になるため見送り。 |
| **Stage 1 `EINVAL` 早期失敗の判定（`[D-2902]`）** | `SyscallPolicyEvaluation.eligibleForStage6OnEarlyFailure` を Stage 1 検証分岐のみで明示 `true` にする。 | `SyscallGate` 側で `precheck.error?.code == SyscallErrorCode.einval` だけで判定する案 → Stage 2 `checkPreconditions` や Stage 3 `HookModifyArgs` 再検証が `EINVAL` を返したケースまで誤って Stage 6 へ通してしまうため見送り。 |
| **Stage 6 実行ループ順序（`[D-2901]`）** | 既存の単一ループ（各フックごとに `transformAfterSyscall` → `afterSyscall`）を維持する。 | 2 パス化（全フック `transformAfterSyscall` 後に全フック `afterSyscall`）→ 既存テスト `skill_registry_and_hooks_test.dart` の `['transform:h1', 'after:h1', 'transform:h2', 'after:h2']` 契約を破壊するため見送り。 |
| **セッション固有 Hook とサービス寄与 Hook の分離（`[D-2909]`）** | `KernelBootstrapConfig` に `serviceSyscallHooks` / `serviceTxHooks` / `serviceLlmHooks` を新設し、既存 `hooks` / `txHooks` / `llmHooks` と分離する。 | 既存 `hooks` リストに混在させ `whereType<ServiceAttributedSyscallHook>()` でフィルタ継承する案 → セッション生成経路（`ActorSessionManager`, `AcpBootstrapWiring`, `deriveChildSession`）の呼び出し側が `hooks:` を上書き・再構築する際にサービス Hook を誤って消去するリスクが高く、責務が曖昧になるため見送り。 |
