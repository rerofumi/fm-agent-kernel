# 20. 利用場面・代表操作・適用範囲（20_app_requirement.md）

- **プラン**: `docs/plan_20261226_ring1_hook_v2/`
- **関連文書**: [10_claim.md](./10_claim.md) / [30_requirement.md](./30_requirement.md) / [90_status.md](./90_status.md)
- **基準ソース版**: Git `HEAD` `4507572`
- **ステータス**: 確定版（利用者判断 `B-1`〜`B-6` 全件案 1 にて確定済み）

---

## 1. 対象環境・前提

- **対象プラットフォーム**: Windows 11 / PowerShell、Dart Pub Workspaces（現行 **13 パッケージ**構成維持・新規本番パッケージ追加なし）、1-exe Framekernel（`agent_os_daemon.exe` / `acp_cli_client.exe` / `acp_kanban_app.exe`）。
- **維持する現行基盤**:
  - コア固定 **43 syscall**（`kAcpSyscallCatalog` **42 記述子**）不変。
  - 既存 6 本番 Ring 1 サービス（`kanban`, `shared_board`, `observer`, `growth`, `conference`, `mcp_hub`）および確定 3 段階プロファイル（`core` 0 / `coding` 4 / `full` 6）・AcpServer 64 RPC ルート・`E3-1`〜`E3-7` 境界規則の完全互換維持。
  - Ring 0 TCB 不変条件（失敗の成功偽装禁止・Stage 3 Target Lock・`'svc:<id>'` スコープ強制・承認署名隔離・クオータ計上不変・`SecretRedactor` 強制）の厳守。

---

## 2. 代表的な利用場面と現行動作／変更後の比較

本プランでは本番 Ring 1 サービス自体は増設せず、**後続 3 サービス（`tool_assist`, `verification`, `governor`）の代表操作をテスト用モック Ring 1 サービスで再現・実証**する。

### 利用場面 ①: 編集・引数失敗時の安全なヒント補強（`tool_assist` 相当）

- **誰が・いつ**: Ring 2 `LeadAgent` が `sys_edit_block` の `oldText` 不一致（Stage 5 失敗）や引数スキーマ不正（Stage 1 `EINVAL`）を起こしたとき。
- **現行動作**:
  - Stage 5 失敗時、Stage 6 の `HookAfterReplace` は `!result.ok` のため TCB 不変条件により無視され、フックから失敗結果へリカバリヒントを追記する手段がない。
  - Stage 1 `EINVAL` 時は Stage 6 フック自体が呼ばれない。
- **変更後の成功結果**:
  - モック `tool_assist` サービスが `ServiceSessionContribution.extraSyscallHooks` で寄与した `SyscallHook` が `transformAfterSyscall` から `HookAfterEnrichError(hint: ..., details: ...)` を返す。
  - `SyscallGate` は `result.ok == false` および `code` / `reason` / `message` / `recoverable` を一切改変せず、`hint`（FIFO 改行連結追記＋上限キャップ）および `details`（既存キー上書き禁止の非破壊追記＋上限キャップ）のみを `SecretRedactor` 適用済みで追記して LLM へ返却する（Stage 2 権限拒否・クオータ超過・未公開コマンド・Stage 3/3.5/4 拒否では適用しない）。
  - 同時に、モック `tool_assist` の `LlmHook` が連続失敗を検知した次ターンに `LlmHookAppendTailNote` で Segment 2 末尾へ単発ガイドを注入し、Segment 0 / Segment 1 の Prefix KV キャッシュを破壊しない。

### 利用場面 ②: `sys_tx_squash` 承認前の自動品質ゲート（`verification` 相当）

- **誰が・いつ**: `LeadAgent`（通常チャットまたはカンバン自律タスク実行 `autonomousTaskExecution`）が作業完了後に `sys_tx_squash` を呼び出したとき。
- **現行動作**:
  - `ServiceSessionContribution` に `TxHook` の寄与口がなく、本番構成では `txHooks` が常に `const []` である。
  - さらに `deriveChildSession(kind: autonomousTaskExecution)` が `txHooks` を空リセットするため、カンバン自律セッションへ伝播しない。
  - `TxHook.onTxSquash` が未捕捉例外を投げた場合、`SyscallGate` 最外周の `KERNEL_GATE_ERROR` となり Hook 帰属が残らない。
- **変更後の成功結果**:
  - モック `verification` サービスが `ServiceSessionContribution.extraTxHooks` で `TxHook` を寄与し、通常セッションおよび `autonomousTaskExecution` / `rehydratedActor` 派生セッションへ自動的に適用される。
  - 事前検証 NG 時は Stage 3.5 で `HookBlock` を返し、Stage 4 の人間向け承認ポップアップ（`ApprovalHandler`）を起動せずにエージェントへ差し戻す。
  - `onTxSquash` 内で例外が発生しても Fail-Closed（`EPERM: HOOK_ERROR`）で安全遮断され、監査ログ `hookInterventions` に所有 `serviceId` と `hookName` が帰属記録される。

### 利用場面 ③: 予算上限サーキットブレーカと省エネ誘導（`governor` 相当）

- **誰が・いつ**: セッションの LLM 推論（`sys_llm_chat`）直前・直後。
- **現行動作**:
  - `ServiceSessionContribution` に `LlmHook` の寄与口がなく、本番構成では `llmHooks` が常に `const []` である。
  - `LlmChatSyscallExecutor` の `beforeLlmRequest` / `afterLlmResponse` に例外隔離がなく、特に **`afterLlmResponse` が例外を投げると消費済みトークン・コストの `_recordUsageAndAnchor` クオータ計上が欠落する**。
- **変更後の成功結果**:
  - モック `governor` サービスが `ServiceSessionContribution.extraLlmHooks` で `LlmHook` を寄与する（Segment 0 ツール追加 0 件＝`0 tok`）。
  - Soft Cap 到達時は `LlmHookAppendTailNote` で Segment 2 末尾へ省エネ誘導ノートを注入し（秘密マスク・サイズ保護適用）、Hard Cap 到達時は `LlmHookBlock(reason: 'BUDGET_EXCEEDED')` でプロバイダ API 呼出前に課金を遮断する。
  - `beforeLlmRequest` 例外時は Fail-Closed（`EPERM: HOOK_ERROR`）で遮断され、`afterLlmResponse` 例外時は Fail-Open で隔離記録されつつ実トークン・コストのクオータ計上と `llm_io.jsonl` 記録が必ず完遂される。

### 利用場面 ④: 複数サービスの決定論的 Hook 合成・子セッション継承・監査追跡

- **誰が・いつ**: 複数 Ring 1 サービスが同時に Hook を寄与している環境で、通常セッション生成・スナップショット復元・ワークスペース再バインド・子セッション派生（`deriveChildSession`）および事後監査を行うとき。
- **現行動作**:
  - 複数サービスからの Hook 合成機構がなく、マウント順に依存しない決定論的順序や冪等適用（`appliedServiceIds` ガード）が存在しない。
  - 監査ログ（`syscalls.jsonl` / `llm_io.jsonl`）に Hook 所有 `serviceId` や非ブロック介入（ヒント補強・引数変更・Tail Note 注入・例外隔離）の構造化記録がない。
- **変更後の成功結果**:
  - 複数サービスの寄与 Hook がマウント順によらず **`serviceId` 昇順** で決定論的に合成され、`applyContributionsToConfig` の再適用でも重複登録されない。
  - `deriveChildSession` がセッション固有 Hook（`AcpSyscallObserverHook` / `TrajectoryCollectorHook` 等）を親から漏洩させないまま、サービス寄与 Hook を `autonomousTaskExecution` / `rehydratedActor` で継承、`personaConsult` / `retrospective` で隔離する。
  - `syscalls.jsonl` / `llm_io.jsonl`（および `SystemEventBus` 配信ペイロード）にオプショナル配列 `hookInterventions` として Hook 介入帰属が記録され、介入がない既存ケースではキー省略により JSONL 互換性が 100% 維持される。

---

## 3. 今回範囲（In Scope）と省くもの（Out of Scope）

### 3.1 今回範囲（In Scope）
- `packages/agent_kernel`: `HookAfterEnrichError` 契約・Hook 帰属メタデータ・`SyscallPolicyPipeline` / `SyscallGate` の例外隔離および早期失敗通知整備・`SyscallAuditRecord` / `LlmIoAuditRecord` 後方互換拡張。
- `packages/agent_drivers`: `LlmChatSyscallExecutor` の `LlmHook` 例外隔離・`afterLlmResponse` 例外時のクオータ計上保証・`LlmHookAppendTailNote` の秘密マスク／サイズ保護・`LlmIoAuditRecord` 帰属記録。
- `packages/agent_runtime`: `ServiceSessionContribution` への `extraSyscallHooks` / `extraTxHooks` / `extraLlmHooks` 追加、`ServiceRegistry.applyContributionsToConfig` の `serviceId` 昇順・冪等合成、`KernelBootstrapConfig` / `deriveChildSession` のセッション固有 Hook とサービス寄与 Hook の分離および継承マトリクス修正。
- テスト資産: モック Ring 1 サービス 3 種（`tool_assist` / `verification` / `governor` 相当）による統合契約テストおよび TCB 不変条件・例外隔離・監査帰属・継承マトリクス回帰テスト。
- 現行文書更新: `docs/service_architect.md`, `docs/architect.md`, `docs/ref_kernel.md` の As-Built 同期。

### 3.2 省くもの（Out of Scope / 後続移管）
- 本番 Ring 1 サービス（`packages/agent_tool_assist`, `packages/agent_verification`, `packages/agent_governor` 等）の実装（Phase C の別プラン）。
- コア syscall の追加・削除（43 syscall 固定維持）。
- CLI オプション・プロファイル・Web Workbench UI・外部 ACP RPC メソッドの追加。
- 稼働中セッションへの Hook 動的ホットロード／アンロード。
- 実 LLM ネットワーク通信による品質ベンチマーク、非 Windows OS でのビルド・検証。
