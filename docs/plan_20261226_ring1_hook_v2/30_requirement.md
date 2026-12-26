# 30. 要求・受け入れ条件・検証範囲（30_requirement.md）

- **プラン**: `docs/plan_20261226_ring1_hook_v2/`
- **関連文書**: [10_claim.md](./10_claim.md) / [20_app_requirement.md](./20_app_requirement.md) / [90_status.md](./90_status.md)
- **基準ソース版**: Git `HEAD` `4507572`
- **ステータス**: 利用者判断事項 `B-1`〜`B-6` 全件確定済み（全件 案 1・未決事項 **0 件**）。`REQ-01`〜`REQ-07` 全 7 件とも **`今回実装`** として受け入れ条件・確認方法・検証範囲を確定している。

---

## 1. 要求一覧（`REQ-01`〜`REQ-07`）

| ID | 状態 | 要求・根拠 | 受け入れ条件 | 確認方法 / 証跡区分 |
| :--- | :---: | :--- | :--- | :--- |
| **REQ-01** | `今回実装` | **Ring 0 失敗ヒント安全補強契約（`HookAfterEnrichError`）と早期失敗時の Hook 通知範囲整備（`agent_kernel`）**<br/>根拠: [10_claim.md](./10_claim.md) §1.1(1), §3.1(1)(3), §3.4, §4（利用者合意 `B-2` 案 1, `B-3` 案 1）・[20_app_requirement.md](./20_app_requirement.md) 利用場面 ① | 1. **`HookAfterEnrichError` 契約追加**: `packages/agent_kernel/lib/src/syscall_hook.dart` の `HookAfterResult` に失敗結果補強用バリアント `HookAfterEnrichError({String? hint, Map<String, dynamic>? details})` を追加する。<br/>2. **TCB 不変条件の厳守**: `SyscallGate` は `result.ok == false` のときにのみ `HookAfterEnrichError` を適用し（`result.ok == true` では無視）、`result.ok`・`SyscallError.code`・`reason`・`message`・`recoverable` を **一切改変しない** こと。従来の `HookAfterReplace` による失敗の成功偽装禁止も引き続き厳守すること。<br/>3. **マージ・上限・秘密マスク（`B-3` 案 1）**: 複数フックから `HookAfterEnrichError` が返された場合、`hint` は既存値があれば改行連結で FIFO 追記し総長上限で決定論的に切り詰め、`details` は既存キーを上書きしない非破壊追記（サイズ上限付き）を行うこと。適用後の `SyscallError` 全体に対し必ず `SecretRedactor` を強制すること。<br/>4. **早期失敗通知範囲（`B-2` 案 1）**: Stage 5 ハンドラ失敗に加え、**Stage 1 引数検証失敗（`EINVAL`: `UNKNOWN_SYSCALL` / スキーマ・引数不正）** でも Stage 6（`transformAfterSyscall` による `HookAfterEnrichError` および `afterSyscall`）を実行すること。一方、**Stage 2 権限拒否（`CAPABILITY_DENIED`）・クオータ超過（`EDQUOT`）・未公開/未知サービスコマンド（`ENOENT: SERVICE_COMMAND_NOT_AVAILABLE`）・Stage 3/3.5 Hook ブロック・Stage 4 Policy/ユーザー拒否** では早期終了を維持し、`HookAfterEnrichError` を適用せず非公開情報漏洩や TCB 緩和を起こさないこと。 | 1. `packages/agent_kernel/test/` における `HookAfterEnrichError` 単体・境界テスト（成功時無視、不変フィールド改変不能、複数フック FIFO 連結・`details` 既存キー非上書き、上限キャップ、秘密値マスク、Stage 1 `EINVAL` 通知 vs Stage 2 権限拒否／クオータ超過／未公開コマンド／Stage 3/3.5/4 拒否の非通知境界検証）（`E1`）。<br/>2. `syscall_hook.dart` / `syscall_gate.dart` 実装照合（`E3`）。 |
| **REQ-02** | `今回実装` | **全 3 種 Hook（`SyscallHook` / `TxHook` / `LlmHook`）の未捕捉例外隔離と TCB 不変条件（クオータ計上・Target Lock・Tail Note 保護）の厳守（`agent_kernel` ＋ `agent_drivers`）**<br/>根拠: [10_claim.md](./10_claim.md) §1.1(1), §3.1(2), §3.2(5), §4（利用者合意 `B-1` 案 1）・[20_app_requirement.md](./20_app_requirement.md) 利用場面 ②・③ | 1. **フェーズ別ハイブリッド例外隔離（`B-1` 案 1）**:<br/>　a) **事前検問・ゲート系（`beforeSyscall` 通常経路＆`sys_service_call` 経路、`onTxSquash`、`beforeLlmRequest`）は Fail-Closed**：未捕捉例外を捕捉し、`EPERM: HOOK_ERROR`（監査 `AuditDecision.hookBlocked` 相当＋例外帰属）で安全側に遮断すること。<br/>　b) **事後加工・観測系（`transformAfterSyscall`、`afterSyscall`、`afterLlmResponse`）は Fail-Open**：完了済み副作用や課金済み LLM 応答を破棄せず、例外を隔離・監査（および必要時 `stderr`）記録して後続フック・返却へ継続すること。<br/>　c) 例外メッセージは必ず `SecretRedactor` でマスクし、デーモンプロセスや呼び出し元をクラッシュさせないこと。<br/>2. **`afterLlmResponse` 例外時のクオータ計上保証（TCB 必須修正）**: LLM プロバイダ呼出完了後に `LlmHook.afterLlmResponse` が例外を投げた場合でも、消費済みトークン・コストの `_recordUsageAndAnchor` クオータ計上および `llm_io.jsonl` 記録が **必ず実行される** こと。<br/>3. **Tail Note 保護と既存 TCB 不変条件維持**: `LlmHookAppendTailNote` の注入文字列は `SecretRedactor` を通し（サイズ上限保護付き）、Segment 0 / Segment 1 を一切変更せず Segment 2 末尾のみへ追記すること。Stage 3 Hook の Target Lock（`HOOK_TARGET_MUTATION_FORBIDDEN`）および `HookModifyArgs` 後の Stage 1/2 再検証を維持すること。 | 1. `packages/agent_kernel/test/` および `packages/agent_drivers/test/` における例外注入テスト（`beforeSyscall` / `onTxSquash` / `beforeLlmRequest` の Fail-Closed `EPERM: HOOK_ERROR`、`transformAfterSyscall` / `afterSyscall` / `afterLlmResponse` の Fail-Open 継続、秘密値混入例外のマスク、`afterLlmResponse` 例外後の `pcb.quotaUsage` 加算確認、Target Lock 回帰、Tail Note の Segment 0/1 不変＆秘密マスク）（`E1`）。<br/>2. `syscall_policy_pipeline.dart` / `syscall_gate.dart` / `llm_chat_syscall_executor.dart` 実装照合（`E3`）。 |
| **REQ-03** | `今回実装` | **構造化監査ログ（`syscalls.jsonl` / `llm_io.jsonl`）および `SystemEventBus` への Hook 介入帰属記録と後方互換維持（`agent_kernel` ＋ `agent_drivers`）**<br/>根拠: [10_claim.md](./10_claim.md) §1.1(1), §3.1(4), §4（利用者合意 `B-5` 案 1）・[20_app_requirement.md](./20_app_requirement.md) 利用場面 ④ | 1. **Hook 帰属スキーマ拡張（`B-5` 案 1）**: `SyscallAuditRecord` および `LlmIoAuditRecord` に後方互換オプショナル配列 `hookInterventions`（要素: `hookName`, `serviceId?`, `hookPoint`, `action`, `reason?`）を追加し、ブロック・引数変更・出力置換・エラー補強・Tail Note 注入・応答テキスト置換・例外隔離などの介入発生時に構造化記録すること。<br/>2. **100% 後方互換性**: Hook 介入が発生しなかったレコード（`hookInterventions` が `null` または空）では `hookInterventions` キー自体を JSON 出力から省略し、既存の `SyscallAuditRecord.fromJson` / `toJson`・`LlmIoAuditRecord.toJson` および既存監査テストとの完全互換性を維持すること。<br/>3. **秘密マスクと EventBus 透過配信**: `hookInterventions` 内の文字列も `SecretRedactor` を通過し、`EventBusAuditLogSink` 経由で `kernel.syscall.audited` / `kernel.llm.io` イベントへ透過配信されること。 | 1. `packages/agent_kernel/test/`・`packages/agent_drivers/test/`・`packages/agent_runtime/test/` における監査 JSONL ラウンドトリップテスト（介入 0 件時キー省略、ブロック／引数変更／エラー補強／Tail Note／応答置換／例外隔離時の `hookInterventions` 帰属記録、秘密マスク、`SystemEventBus` 配信確認）（`E1`）。<br/>2. `audit_logger.dart` / `syscall_gate.dart` / `llm_chat_syscall_executor.dart` 実装照合（`E3`）。 |
| **REQ-04** | `今回実装` | **`ServiceSessionContribution` への 3 種 Hook 寄与口追加と `ServiceRegistry` 決定論的合成・所有 `serviceId` 自動帰属・冪等適用（`agent_runtime`）**<br/>根拠: [10_claim.md](./10_claim.md) §1.1(2), §3.3(6)・[20_app_requirement.md](./20_app_requirement.md) 利用場面 ①〜④ | 1. **`ServiceSessionContribution` 拡張**: `packages/agent_runtime/lib/src/services/system_service.dart` の `ServiceSessionContribution` に `extraSyscallHooks`（`List<SyscallHook>`）・`extraTxHooks`（`List<TxHook>`）・`extraLlmHooks`（`List<LlmHook>`）を追加し、既定値を空リストとして既存 6 本番サービスのソース互換性を 100% 維持すること。<br/>2. **決定論的合成と所有 `serviceId` 自動帰属**: `ServiceRegistry.applyContributionsToConfig` がマウント済みサービスをマウント順によらず **`serviceId` 昇順** で走査して 3 種 Hook を合成し、各 Hook に所有 `serviceId` を自動帰属させること（サービス側が `serviceId` を偽装できないこと）。<br/>3. **冪等適用と全セッション生成経路への配線**: `appliedServiceIds` ガードにより `applyContributionsToConfig` が複数回呼ばれても同一サービスの Hook が重複登録されず、通常セッション生成・スナップショット復元・ワークスペース再バインドの全経路で `SyscallGate` および `buildLlmChatSyscallDefinition` へ確実に配線されること。<br/>4. **Segment 0 増分 `0 tok`**: Hook のみを寄与しコマンドを持たない `hidden` サービスをマウントしても、Segment 0 のツールスキーマおよびサービス索引のトークン増分が `0` であること。 | 1. `packages/agent_runtime/test/` における `ServiceRegistry.applyContributionsToConfig` テスト（複数サービスの逆順マウントでも `serviceId` 昇順実行、`appliedServiceIds` 冪等性、所有 `serviceId` 自動帰属、`hidden` サービスの Segment 0 増分 `0 tok`）（`E1`）。<br/>2. `system_service.dart` / `service_registry.dart` / `kernel_bootstrap.dart` 実装照合（`E3`）。 |
| **REQ-05** | `今回実装` | **`KernelBootstrapConfig.deriveChildSession` のサービス寄与 Hook 継承マトリクス整備とセッション固有 Hook との分離（`agent_runtime`）**<br/>根拠: [10_claim.md](./10_claim.md) §1.1(2), §3.3(7), §4（利用者合意 `B-4` 案 1）・[20_app_requirement.md](./20_app_requirement.md) 利用場面 ②・④ | 1. **セッション固有 Hook とサービス寄与 Hook の分離**: 親セッション固有の可変 Hook（`AcpSyscallObserverHook`, `TrajectoryCollectorHook` 等）は全 4 種 `DerivedSessionKind` で現行どおりリセットし、既存 `derive_child_session_and_primitives_test.dart` の契約を維持すること。<br/>2. **4 種 `DerivedSessionKind` の継承マトリクス（`B-4` 案 1）**: Ring 1 サービス寄与 Hook（`Syscall` / `Tx` / `Llm`）は **`autonomousTaskExecution` および `rehydratedActor` で継承** し、**`personaConsult` および `retrospective` で隔離（非継承）** すること（`inheritsServiceContributions` と完全同期）。<br/>3. **実派生経路の疎通**: カンバン自律実行相当（`autonomousTaskExecution`）および復元セッション相当（`rehydratedActor`）の派生設定から生成された `KernelBootstrap` で、`SyscallHook` / `TxHook` / `LlmHook` が実際に発火すること。 | 1. `packages/agent_runtime/test/derive_child_session_and_primitives_test.dart` 拡張テスト（4 種 `DerivedSessionKind` × 3 種サービス Hook ＋セッション固有 Hook の全マトリクス検証、派生先 `KernelBootstrap` 実発火検証）（`E1`）。<br/>2. `bootstrap_config.dart` / `kernel_bootstrap.dart` 実装照合（`E3`）。 |
| **REQ-06** | `今回実装` | **モック Ring 1 サービス 3 種（`tool_assist` / `verification` / `governor` 相当）による End-to-End 契約実証、コア 43 syscall 不変・13 パッケージ純粋性・全件検査・3 `.exe` 再ビルド＆クリーン `PATH` 回帰検証**<br/>根拠: [10_claim.md](./10_claim.md) §1.1(3), §3.4, §4（利用者合意 `B-6` 案 1）・[docs/service_architect.md](../service_architect.md) §2, §5 | 1. **3 種モック Ring 1 サービスによる統合実証**: 本番 Ring 1 サービスを増設せず、テスト用モックサービス 3 種（`mock_tool_assist`: `SyscallHook` `HookAfterEnrichError`［Stage 5 失敗＆Stage 1 `EINVAL`］+ `LlmHookAppendTailNote`、`mock_verification`: `TxHook.onTxSquash` 承認前 `HookBlock`、`mock_governor`: `LlmHook` Soft Cap ノート＆Hard Cap `LlmHookBlock`）を同時マウントし、Segment 0 増分 `0 tok`・決定論的 `serviceId` 昇順・`hookInterventions` 監査帰属・例外隔離・`deriveChildSession` 継承を End-to-End で実証すること。<br/>2. **不変条件・境界純粋性維持**: コア固定 **43 syscall**（`kAcpSyscallCatalog` **42 記述子**）・13 パッケージ構成・6 本番 Ring 1 サービス・AcpServer 64 RPC ルート・`E3-1`〜`E3-7`（`stage3_architecture_and_purity_test.dart`）がすべて維持されること。<br/>3. **全件検査・3 `.exe` 再ビルド＆SDK 除外クリーン `PATH` 回帰（`B-6` 案 1）**: `mise run check`（`web:check` + 全 13 パッケージ `dart analyze` エラー・警告 0 件 + 全 13 パッケージ `dart test` 全件通過）および `mise run build`（3 `.exe` 再ビルド）が成功し、SDK 除外クリーン `PATH` 環境で 3 `.exe`（`agent_os_daemon.exe`, `acp_cli_client.exe`, `acp_kanban_app.exe`）の起動・`stdout` 100% NDJSON 純粋性・`context inspect` ゼロ HTTP 回帰が合格すること。 | 1. 統合テストスイート・`stage3_architecture_and_purity_test.dart`・`mise run check`・`mise run build` 実行（`E1`）。<br/>2. SDK 除外クリーン `PATH` 環境での 3 `.exe` 実起動回帰観測（`E2`）。 |
| **REQ-07** | `今回実装` | **As-Built 現行文書（`docs/service_architect.md`, `docs/architect.md`, `docs/ref_kernel.md`）の Hook V2 契約同期**<br/>根拠: `document-roles.md` current docs 原則 | 実装完了後の確定仕様に合わせて現行 3 文書が矛盾なく更新され、Hook V2 基盤（`HookAfterEnrichError`・フェーズ別ハイブリッド例外隔離規約・`hookInterventions` 監査帰属・`ServiceSessionContribution` 3 種 Hook 寄与・`deriveChildSession` 継承マトリクス）が実装済み（As-Built）として明記され、未実装の Phase C サービス（`tool_assist`, `verification`, `governor` 等）と明確に区別されていること。 | 更新された現行 3 文書と実装コード・テスト結果との突合確認（`E3`）。 |

---

## 2. 非機能要求・適用制約・維持条件

1. **合意にない新規数値目標の不新設**:
   - 利用者からの新たな性能・レイテンシ数値目標要求はないため、仮の性能数値目標は新設しない（`HookAfterEnrichError` や Tail Note のサイズ上限は安全性・コンテキスト保護のための防御的キャップとして設計時に妥当値を定義する）。
2. **厳守すべき TCB・アーキテクチャ維持条件**:
   - **Ring 0 変更の 1 回完結性**: 本プランで `packages/agent_kernel` の Hook V2 契約を完結させ、後続の `tool_assist` / `verification` / `governor` 実装時に Ring 0 変更 0 行を維持できる設計とすること。
   - **Ring 0 TCB 不変条件**:
     - `HookAfterReplace` および `HookAfterEnrichError` による失敗の成功偽装を構造的に不可能とすること。
     - `HookAfterEnrichError` による `SyscallError.code` / `reason` / `message` / `recoverable` の改変を禁止すること。
     - Stage 3 `HookModifyArgs` に対する Target Lock（`HOOK_TARGET_MUTATION_FORBIDDEN`）および Stage 1/2 再検証を維持すること。
     - `LlmHook` のブロック・テキスト置換・例外発生のいずれにおいても、プロバイダ消費済みの実トークン・コストのクオータ計上（`_recordUsageAndAnchor`）を絶対にスキップしないこと。
     - すべてのエラーメッセージ・ヒント・詳細・Tail Note・監査ログに `SecretRedactor` を強制適用すること。
   - **Ring 0 純粋性（`E3-1`）**: `packages/agent_kernel` にホスト I/O（`dart:io`）や上位パッケージ依存を持ち込まないこと。
   - **コア固定 43 syscall（`kAcpSyscallCatalog` 42 記述子）不変**・**13 パッケージ構成維持**・**デーモン `stdout` 100% NDJSON 純粋性（`E3-3`）**・**Pure-Wire Workbench 境界（`E3-4`）**・**本番 CLI バックドアゼロ（`E3-5`）**・**Ring 1 相互 import 0 件（`E3-6`）** を維持すること。

---

## 3. 後続ステップ移管・対象外事項

| 項目 | 仕分け | 理由・移管先 |
| :--- | :---: | :--- |
| 本番 `packages/agent_tool_assist` / `packages/agent_verification` / `packages/agent_governor` 実装 | `後続移管` | Phase C（Step 2-4+）の各独立プランにて Ring 0 変更 0 行で実装するため。 |
| 稼働中セッションへの Hook 動的ホットロード／アンロード | `対象外` | 1-exe Framekernel・静的マウント原則に基づく。 |
| コア syscall の増減、CLI オプション・プロファイル・Web UI の変更 | `対象外` | 本プランはコア Hook V2 基盤契約の確立に限定するため。 |

---

## 4. 検証範囲（Verification Scope）と検証対象外（`B-6` 案 1 合意確定）

### 4.1 今回の検証対象（`E1` / `E2` / `E3` 完結・`EX` なし）
- **単体・境界・異常系自動テスト（`E1`）**:
  - `HookAfterEnrichError`（正常系追記・成功結果時無視・不変フィールド改変不能・複数フック FIFO 連結＆`details` 既存キー非上書き・上限キャップ・秘密マスク・Stage 1 `EINVAL` 通知 vs Stage 2 権限拒否／クオータ超過／未公開コマンド／Stage 3/3.5/4 拒否の非通知境界）。
  - 例外隔離（`beforeSyscall` 通常＆`sys_service_call`、`onTxSquash`、`beforeLlmRequest` の Fail-Closed `EPERM: HOOK_ERROR`、`transformAfterSyscall`、`afterSyscall`、`afterLlmResponse` の Fail-Open 継続、秘密値混入例外のマスク、`afterLlmResponse` 例外時のクオータ計上確認）。
  - 監査帰属（`syscalls.jsonl` / `llm_io.jsonl` / `SystemEventBus` 配信での `hookInterventions` 記録・介入 0 件時のキー省略による 100% 後方互換・秘密マスク）。
  - `ServiceRegistry` 3 種 Hook 合成（マウント順非依存の `serviceId` 昇順・所有 `serviceId` 自動帰属・`appliedServiceIds` 冪等性・`hidden` サービス Segment 0 増分 `0 tok`）。
  - `deriveChildSession` 4 種 `DerivedSessionKind` × 3 種サービス Hook（`autonomousTaskExecution`/`rehydratedActor` 継承、`personaConsult`/`retrospective` 隔離）＋セッション固有 Hook 分離マトリクス。
  - 3 種モック Ring 1 サービス（`mock_tool_assist` / `mock_verification` / `mock_governor`）同時マウント統合テスト。
- **全体回帰・純粋性・AOT 検証（`E1`, `E2`, `E3`）**:
  - `mise run check`（`web:check` + 全 13 パッケージ `dart analyze` + 全 13 パッケージ `dart test`、コア 43 syscall 不変・`E3-1`〜`E3-7` 通過）。
  - `mise run build`（3 `.exe` 再ビルド）＋ SDK 除外クリーン `PATH` 環境での 3 `.exe` 起動回帰観測（`E2`）。
  - As-Built 3 文書と実装・テストの突合確認（`E3`）。

### 4.2 今回の検証対象外（Out-of-Scope）
- 実機クラウド／ローカル LLM API への実ネットワーク通信を伴う推論品質評価。
- 本番 `agent_tool_assist` / `agent_verification` / `agent_governor` パッケージの実装・検証。
- 非 Windows OS でのビルド・実行検証。
