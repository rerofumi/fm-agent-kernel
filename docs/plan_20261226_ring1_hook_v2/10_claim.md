# 10. 当初の要望・背景・課題（10_claim.md）

- **プラン**: `docs/plan_20261226_ring1_hook_v2/`
- **プロセス区分**: `Full`（Ring 0 `packages/agent_kernel` の Hook 契約・`SyscallGate` / `SyscallPolicyPipeline`・監査レコードスキーマ、ドライバ層 `packages/agent_drivers` の `LlmChatSyscallExecutor`、およびコアランタイム `packages/agent_runtime` の `ServiceSessionContribution` / `ServiceRegistry` / `KernelBootstrapConfig.deriveChildSession` に跨るコア基盤 API・アーキテクチャ変更を伴うため）
- **参照ロードマップ・現行仕様**:
  - [01_post_step4_review_and_conference_assessment.md](../plan_20261226_ring1_nextgen_services/01_post_step4_review_and_conference_assessment.md) §4（Kernel & Runtime Hook V2 基盤の設計整理）
  - [02_nextgen_ring1_service_catalog.md](../plan_20261226_ring1_nextgen_services/02_nextgen_ring1_service_catalog.md) §1, §2.1（`tool_assist`）, §2.3（`verification`）, §2.6（`governor`）
  - [03_prioritization_and_roadmap_options.md](../plan_20261226_ring1_nextgen_services/03_prioritization_and_roadmap_options.md) §2, §3（Phase B / Step 2-3）
  - [docs/service_architect.md](../service_architect.md)
  - [docs/ref_kernel.md](../ref_kernel.md)
- **基準ソース版**: Git `HEAD` `4507572`（`4507572c1ce88d0f57b2f5f38a9931ebfe35f82a` — Step 2-2 `agent_mcp_hub` 完了時点・13 パッケージ構成・コア固定 **43 syscall**［`kAcpSyscallCatalog` 42］・6 本番 Ring 1 サービス・AcpServer フル構成 64 RPC ルート）

---

## 1. 背景と当初の要望

### 1.1 利用者の依頼内容

Generation 2 ロードマップ（[03_prioritization_and_roadmap_options.md](../plan_20261226_ring1_nextgen_services/03_prioritization_and_roadmap_options.md) §3）において、Phase A（Step 2-1 `agent_conference`・Step 2-2 `agent_mcp_hub`）が完了した次のフェーズである **Phase B / Step 2-3：`Kernel & Runtime Hook V2 基盤の確立`** の計画を策定する。

本プランの目的は、後続 Phase C で実装予定の 3 つのミドルウェア型 Ring 1 サービス（**`tool_assist`**・**`verification`**・**`governor`**）が共通して必要とする Hook 基盤を **この 1 回のプランだけで `agent_kernel` ＋ `agent_drivers` ＋ `agent_runtime` に完成させ、以降の Phase C では再び Ring 0（`packages/agent_kernel/`）変更 0 行に固定すること** である。

具体的には以下を達成する：

1. **Ring 0（`packages/agent_kernel`）および `LlmChatSyscallExecutor`（`packages/agent_drivers`）の Hook V2 契約整備**:
   - **TCB 不変条件の厳守**（失敗の成功偽装禁止・Stage 3 Target Lock・権限/承認バイパス禁止・実トークン/コストのクオータ計上不変）のもと、失敗結果に対して安全にリカバリ補助情報のみを追記できる **`HookAfterEnrichError`** 契約を導入し、Stage 1（`EINVAL` 引数不正等）のフック通知範囲を整理する。
   - 3 種すべての Hook（`SyscallHook`, `TxHook`, `LlmHook`）に対する**未捕捉例外の安全隔離規約**を確立し、さらに監査ログ（`syscalls.jsonl` / `llm_io.jsonl`）および `SystemEventBus` 上で「どのサービスのどの Hook が介入したか」を追跡できる**構造化 Hook 帰属**を整備する。
2. **Core Runtime（`packages/agent_runtime`）のサービス寄与配線と子セッション継承の整備**:
   - `ServiceSessionContribution` に `extraSyscallHooks` / `extraTxHooks` / `extraLlmHooks` の 3 寄与口を追加し、`ServiceRegistry.applyContributionsToConfig` で `serviceId` 昇順・冪等に合成する。
   - `KernelBootstrapConfig.deriveChildSession` の継承マトリクスを修正し、セッション固有フックと Ring 1 サービス寄与フックを分離したうえで、`DerivedSessionKind` ごとの継承／隔離規則を確立する。
3. **既存不変条件の維持とモックサービスによる契約実証**:
   - **コア固定 43 syscall（`kAcpSyscallCatalog` 42 記述子）不変**・**本番 Ring 1 サービス非増設**（6 本番サービス・13 パッケージ構成維持）を厳守し、テスト専用のモック Ring 1 サービス（`tool_assist` / `verification` / `governor` 相当）を用いて 3 種の Hook 要件すべてが Ring 0 再変更なしで満たされることを自動実証する。

---

## 2. 対象者・利用場面

| 対象者 | 主な利用場面 |
| :--- | :--- |
| **Phase C の Ring 1 ミドルウェアサービス開発者**（`agent_tool_assist`, `agent_verification`, `agent_governor`） | Ring 0（`packages/agent_kernel`）を 1 行も変更せず、`SystemService.contributeToSession` から `SyscallHook` / `TxHook` / `LlmHook` を寄与するだけで、Segment 0 増分 `0 tok` の失敗ヒント補強・無限ループ遮断・Pre-Squash 検証ゲート・予算サーキットブレーカを実装する。 |
| **Ring 2 `LeadAgent`（自律実行・チャット・復元セッション）** | 通常チャットだけでなく、カンバン自律タスク実行（`autonomousTaskExecution`）やスナップショット復元・ワークスペース再バインド（`rehydratedActor`）でも、マウント済みサービスの Hook 保護・補助を一貫して受けつつ、Hook 障害時にもデーモン全体がクラッシュせず安全に動作する。 |
| **FM Agent OS 運用者・監査者** | `syscalls.jsonl` / `llm_io.jsonl` および `SystemEventBus`（`kernel.syscall.audited` / `kernel.llm.io`）から、どの Ring 1 サービスのどの Hook がブロック・引数書き換え・エラーヒント補強・Tail Note 注入・例外を起こしたかを事後追跡する。 |

---

## 3. 現行コードベース（`HEAD 4507572`）の E3 調査で判明した事実とギャップ（調査 A 完了）

基準版 `4507572` の実コードを精査した結果、以下の **7 つの実態ギャップ** が確認された。

### 3.1 `packages/agent_kernel`（Ring 0）のギャップ

1. **`HookAfterEnrichError` の不在（失敗時のヒント補強不能）**:
   - `packages/agent_kernel/lib/src/syscall_hook.dart` の `HookAfterResult` は `HookAfterKeep` と `HookAfterReplace(payload)` の 2 種のみ。
   - `packages/agent_kernel/lib/src/syscall_gate.dart` Stage 6（`if (transformed is HookAfterReplace && result.ok)`）は TCB 不変条件により失敗結果への `HookAfterReplace` を無視するため、`tool_assist` が `sys_edit_block` 失敗時に近傍行番号ヒント等を追記する手段が存在しない。
2. **Stage 3 `beforeSyscall`・Stage 3.5 `onTxSquash` の例外隔離不在**:
   - `packages/agent_kernel/lib/src/syscall_policy_pipeline.dart` の `hook.beforeSyscall(hookContext)`（通常経路および `sys_service_call` 経路）および `txHook.onTxSquash(hookContext)` には `try/catch` がない。
   - 未捕捉例外は `SyscallGate.invoke` 最外周 `catch (e)` に抜けて `EIO: KERNEL_GATE_ERROR`（`decision: DENIED_BY_POLICY`）となり、どの Hook が例外を出したかも監査ログへ残らない。
   - 一方、Stage 6（`transformAfterSyscall` / `afterSyscall`）は `catch (_) {}` で無言握りつぶしを行っており、障害の観測・監査記録が残らない。
3. **Stage 1 `EINVAL` 等の早期失敗時に Stage 6 Hook が一切呼ばれない**:
   - `SyscallGate.invoke` は `evaluateStages1To4` が `!precheck.ok` を返すと即座に `return result;` で終了し、Stage 6 に到達しない。
   - このため、`tool_assist` が Stage 1 の `EINVAL`（引数スキーマ不正・未知コマンド等）に対して訂正ヒントを付与したり、同一引数の連続 `EINVAL` スラッシングを検知したりする経路がない。
4. **監査ログ（`SyscallAuditRecord` / `LlmIoAuditRecord`）における Hook 帰属の欠如**:
   - `SyscallHook` / `TxHook` / `LlmHook` は `name` のみを持ち、所有サービス ID（`serviceId`）の帰属契約がない。
   - `SyscallAuditRecord`（`packages/agent_kernel/lib/src/audit_logger.dart`）には Hook 介入帰属フィールドがなく（`decision: HOOK_BLOCKED` のみ）、`LlmIoAuditRecord` でも `requestDebug` / `responseDebug` 内の `blockedByHook` のみに留まり、サービス帰属やブロック以外の介入（引数変更・エラー補強・Tail Note・例外）を追跡できない。

### 3.2 `packages/agent_drivers`（`LlmChatSyscallExecutor`）のギャップ

5. **`LlmHook.beforeLlmRequest` / `afterLlmResponse` の例外隔離不在とクオータ計上欠落バグ**:
   - `packages/agent_drivers/lib/src/llm/llm_chat_syscall_executor.dart` の `_runBeforeLlmHooks`（`hook.beforeLlmRequest`）および `_runAfterLlmHooks`（`hook.afterLlmResponse`）に `try/catch` がない。
   - 特に重大な問題として、**`afterLlmResponse` が例外を投げた場合、既に LLM プロバイダ呼出が完了してトークン・コストを消費済みであるにもかかわらず Step 8 の `_recordUsageAndAnchor`（クオータ計上）がスキップされ、TCB のクオータ回避防止不変条件に反する**（`LlmHookAfterBlock` 経路では明示的に `_recordUsageAndAnchor` を呼んでいるが、例外経路で漏れている）。
   - また、`LlmHookAppendTailNote` の注入文字列に対する `SecretRedactor` 適用・サイズ上限保護が未整備である。

### 3.3 `packages/agent_runtime`（Core Runtime）のギャップ

6. **`ServiceSessionContribution` および `ServiceRegistry` に Hook 寄与・合成口がない**:
   - `packages/agent_runtime/lib/src/services/system_service.dart` の `ServiceSessionContribution` には `extraSyscallHooks` / `extraTxHooks` / `extraLlmHooks` が存在せず、`ServiceRegistry.applyContributionsToConfig`（`service_registry.dart`）も `hooks` / `txHooks` / `llmHooks` を合成していない。
   - 本番構成（`AcpBootstrapWiring` / `ActorSessionManager` / `SessionSnapshotMapper` / `ChatWorkspaceRebindService`）では `txHooks` / `llmHooks` は常に空配列 `const []` のまま未活用である。
7. **`KernelBootstrapConfig.deriveChildSession` が全種別で Hook を空リセットしている**:
   - `packages/agent_runtime/lib/src/bootstrap/bootstrap_config.dart` の `deriveChildSession` は、`inheritsServiceContributions` が `true` である `autonomousTaskExecution` / `rehydratedActor` を含め、全 4 種の `DerivedSessionKind` で `hooks` / `llmHooks` / `txHooks` を空配列へリセットしている。
   - また、既存の `config.hooks` には親セッション固有の可変オブザーバ（`TrajectoryCollectorHook`, `AcpSyscallObserverHook` 等）が格納されており、既存テスト（`derive_child_session_and_primitives_test.dart`）が親セッション固有 `hooks` のリセットを検証しているため、**セッション固有 Hook と Ring 1 サービス寄与 Hook を明確に分離**しないと既存契約を壊す。

### 3.4 後続 3 サービス要件との対応確認（E3）

| 後続 Ring 1 サービス | 必要とする Hook 機能（[02_nextgen_ring1_service_catalog.md](../plan_20261226_ring1_nextgen_services/02_nextgen_ring1_service_catalog.md)） | 本プランで満たす基盤要素 |
| :--- | :--- | :--- |
| **`agent_tool_assist`** | ① `sys_edit_block` 等失敗時の近傍行ヒント追記（失敗を成功に偽装しない）<br/>② `EINVAL` 引数不正時の訂正案追記・連続失敗検知<br/>③ KV キャッシュを壊さない `LlmHookAppendTailNote` によるループ遮断<br/>④ Segment 0 増分 `0 tok`（`hidden`）・自律タスク継承 | `HookAfterEnrichError` + Stage 1 `EINVAL` 通知（`B-2`/`B-3`）+ `extraSyscallHooks` / `extraLlmHooks` + `deriveChildSession` 継承（`B-4`） |
| **`agent_verification`** | ① `sys_tx_squash` の Stage 4 承認ポップアップ前に `TxHook.onTxSquash` で事前品質検証し、NG 時は `HookBlock` で即返却<br/>② カンバン自律タスク実行（`autonomousTaskExecution`）でも `TxHook` が継承動作すること<br/>③ 検証エラー・例外時に誤って承認へ進まない安全性 | `extraTxHooks` + `deriveChildSession` 継承（`B-4`）+ `onTxSquash` 例外隔離（`B-1`）+ 監査帰属（`B-5`） |
| **`agent_governor`** | ① `LlmHook.beforeLlmRequest` の `LlmHookBlock` による Hard Cap 強制遮断<br/>② `LlmHookAppendTailNote` による Soft Cap（80%）省エネ誘導<br/>③ `afterLlmResponse` の応答検証・例外時でも実トークン/コスト計上不変<br/>④ Segment 0 増分 `0 tok`（`hidden`）・監査帰属 | `extraLlmHooks` + `LlmHook` 例外隔離＆クオータ計上保証（`B-1`）+ `deriveChildSession` 継承（`B-4`）+ 監査帰属（`B-5`） |

---

## 4. 解決済み判断事項記録（`B-1`〜`B-6` 全件利用者合意済み・未決 `B` = 0 件）

初回要求整理（`PT-01`）で抽出した判断カード `B-1`〜`B-6` について、利用者から **全件 案 1（推奨案）** で確定回答を受領し、[20_app_requirement.md](./20_app_requirement.md) および [30_requirement.md](./30_requirement.md) の全 REQ（`REQ-01`〜`REQ-07`）へ確定反映済みである。調査で解ける事項（`A`）も 0 件である。

### 解決済み判断 `B-1`: Hook 未捕捉例外時の隔離規約（**採用：案 1 — フェーズ別ハイブリッド規約**）

- **採用内容**:
  - **事前検問・ゲート系（`beforeSyscall`, `onTxSquash`, `beforeLlmRequest`）は Fail-Closed**：未捕捉例外を捕捉し、`EPERM: HOOK_ERROR`（監査 `HOOK_BLOCKED` 相当＋例外帰属、`SecretRedactor` 適用）で安全側に遮断する。
  - **事後加工・観測系（`transformAfterSyscall`, `afterSyscall`, `afterLlmResponse`）は Fail-Open**：完了済み副作用や課金済み LLM 応答を破棄せず、例外を隔離・監査/stderr 記録して後続フック・返却へ継続する。特に `afterLlmResponse` 例外時も TCB 不変条件として実トークン・コストの `_recordUsageAndAnchor` クオータ計上を必ず実行する。

### 解決済み判断 `B-2`: 早期失敗時（Stage 1 `EINVAL` 等）の `SyscallHook` 通知・`HookAfterEnrichError` 適用範囲（**採用：案 1**）

- **採用内容**:
  - Stage 5 ハンドラ失敗に加え、**Stage 1 引数検証失敗（`EINVAL`: `UNKNOWN_SYSCALL` / スキーマ・引数不正）** でも Stage 6（`transformAfterSyscall` による `HookAfterEnrichError` および `afterSyscall`）を実行する。
  - **Stage 2 権限拒否（`CAPABILITY_DENIED`）・クオータ超過（`EDQUOT`）・未公開/未知サービスコマンド（`ENOENT: SERVICE_COMMAND_NOT_AVAILABLE`）・Stage 3/3.5 Hook ブロック・Stage 4 Policy/ユーザー拒否** では早期終了を維持し、`HookAfterEnrichError` を適用しない。

### 解決済み判断 `B-3`: `HookAfterEnrichError` のマージ規約・サイズ上限・秘密マスク（**採用：案 1**）

- **採用内容**:
  - `SyscallError` の `code`・`reason`・`message`・`recoverable` は **変更不可**（TCB 不変条件）。
  - `hint` は既存値があれば改行連結で FIFO 追記（総長上限で決定論的切り詰め）、`details` は既存キーを上書きしない非破壊追記（サイズ上限付き）とし、適用後に必ず `SecretRedactor` を通す。

### 解決済み判断 `B-4`: `deriveChildSession` のサービス寄与 Hook 継承マトリクス（**採用：案 1 — `01` §4.2 準拠**）

- **採用内容**:
  - セッション固有 Hook（`AcpSyscallObserverHook`, `TrajectoryCollectorHook` 等）は全 4 種 `DerivedSessionKind` で現行どおりリセット維持。
  - Ring 1 サービス寄与 Hook（`Syscall` / `Tx` / `Llm`）は **`autonomousTaskExecution` と `rehydratedActor` で継承** し、**`personaConsult` と `retrospective` で隔離（非継承）** する（`inheritsServiceContributions` と完全同期）。

### 解決済み判断 `B-5`: 監査ログ（`syscalls.jsonl` / `llm_io.jsonl`）の Hook 帰属スキーマと後方互換性（**採用：案 1**）

- **採用内容**:
  - `SyscallAuditRecord` および `LlmIoAuditRecord` に後方互換オプショナル配列 `hookInterventions`（要素: `hookName`, `serviceId?`, `hookPoint`, `action`, `reason?`）を追加し、介入 0 件時はキー自体を省略して既存 JSONL 出力・既存テストとの 100% 後方互換を維持する。`EventBusAuditLogSink` 経由で `SystemEventBus` へも透過配信する。

### 解決済み判断 `B-6`: 確認の重さ・対象外・Evidence class（**採用：案 1**）

- **採用内容**:
  - 本番 Ring 1 サービスは増設せず、テスト専用モック Ring 1 サービス 3 種（`tool_assist` / `verification` / `governor` 相当）による `E1` 自動統合テスト ＋ 全 13 パッケージ `mise run check` ＋ `mise run build`（3 `.exe` 再ビルド）＆ SDK 除外クリーン `PATH` 起動回帰観測（`E1` / `E2` / `E3` 完結・`EX` なし）を合格条件とする。
  - 対象外：実 LLM ネットワーク通信検証、本番 `agent_tool_assist` / `agent_verification` / `agent_governor` パッケージ実装、非 Windows OS 検証。

### 残存未決事項
- 未決の調査事項（`A`）および利用者判断事項（`B`）はともに **0 件（すべて解決済み）**。設計工程（`fm-dev-architect`）へ進める状態である。
