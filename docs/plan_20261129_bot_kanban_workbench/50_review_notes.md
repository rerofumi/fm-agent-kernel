# 50_review_notes.md — 独立計画レビュー記録（`plan_20261129_bot_kanban_workbench`）

- **対象プラン**: `docs/plan_20261129_bot_kanban_workbench/`（区分: `Full`, `worklog: disabled`, 指摘対応モード: `通常`）
- **対象計画版**: `r1`（初回レビュー `PT-06` および限定改訂後の差分再レビュー `PT-09`）
- **基準ソース版**: Git `HEAD` commit `90e64b458d1318ff2e45654059387f6f2d6e9e1f` ＋ Phase 1〜3 完了済み作業ツリー
- **レビュー担当**: `fm-dev-reviewer`（`conversation://7df6e548-9d06-4b5c-a9c7-55f0d417beb6`）
- **今回の確認ゴール**: 初回レビュー `PT-06` で検出した `Must-fix` 全 5 件（`RV-001`〜`RV-005`）の解消確認、`60_review_packet.md` および `env_manifest.md` の独立ハッシュ・件数照合、無変更範囲の検証結果保持確認を行い、本プラン `r1` を `ready` として次工程 `fm-dev-implement`（`WP-1`〜`WP-7`）へ引き渡せるかを最終判定する。

---

## 1. 最終準備完了判定サマリ（`PT-09` 差分再レビュー完了時点）

- **最終総合判定**: **`ready`（準備完了：次工程 `fm-dev-implement`［`WP-1`〜`WP-7`］へ引き渡し可）**
  - 残存 `Critical`: **`0` 件**（初回 `0` 件、差分再確認でも新規 `0` 件）
  - 残存 `Must-fix`: **`0` 件**（初回検出 `5` 件 `RV-001`〜`RV-005` はすべて `PT-07`・`PT-08` にて解消確認済み、新規 `0` 件）
  - `Suggest`: **`2` 件**（`RV-006`, `RV-007`；指摘対応モード `通常` に従い §4 に見送り記録として保持。なお `RV-006` の要点は `WP-3` 成果物にも反映済み）
  - 未確認事項・利用者判断待ち（`needs_input`）: **`0` 件**

### 1.1 そのまま進められる根拠と無変更範囲の検証保持確認

1. **利用者要望・先行移管範囲・要求正本（`10`, `20`, `30`）の保持確認（無変更・SHA-256 一致）**:
   - `10_claim.md`, `20_app_requirement.md`, `30_requirement.md`, および `bot_kanban_workbench_boundaries.md` は `PT-06` 時点から 1 バイトも変更されておらず、利用者要望（「カンバン仮アプリを更新する形で、仮botアプリを作成します。同じ形でdartで起動してHTTPサーバーになる形で良いです」）・移管元 `REQ-14`〜`REQ-17`・`REQ-01`〜`REQ-08` 全受入条件との整合検証結果はそのまま有効に保持される。
2. **純粋性制約 `E3-1`〜`E3-5`・ACP v1 ルート純度・並列編集境界（`∩ = ∅`）の維持**:
   - `40_specification.md` §1.1 のパッケージ別新規・変更ファイル一覧と `41_work_packages.md` §1.3 の WP 別編集許可マトリクスが全 4 パッケージ（`pcb.dart`, `skill_telemetry_updater.dart`, `process_syscalls.dart` 追加後を含む）で 1 ファイルの過不足なく一致していることを確認した。
   - エンジン直列チェーン `WP-1`〜`WP-4`（`packages/agent_{kernel,drivers,runtime}/**`）と Pure-Wire 層 `WP-5`（`packages/agent_acp/lib/src/kanban/*` および `test/kanban_workbench_{server,ui}_test.dart`）の編集対象ファイル積集合は引き続き厳密に **`(Files(WP-1..4)) ∩ Files(WP-5) = ∅`** であり、`E3-1`〜`E3-5` および `session/update._meta['fm_agent_os/actor']` ルート純度制約との衝突もない。
3. **`60_review_packet.md`・`env_manifest.md`・`90_status.md` の独立突合結果**:
   - `60_review_packet.md` のスコープ・判断事項（`0` 件）・WP 構成（`WP-1`〜`WP-7`）・レビュー反映要約が正本（`30`/`40`/`41`/`50`）と完全に一致していることを確認した。
   - `env_manifest.md` に記録された以下の全項目を PowerShell 標準コマンド（`git rev-parse HEAD`, `Get-ChildItem`, `Get-FileHash -Algorithm SHA256`）で独立再採取し、**全項目 100% 一致**を確認した：
     - 基準 Git `HEAD` commit: `90e64b458d1318ff2e45654059387f6f2d6e9e1f`（一致）
     - 既存テストファイル件数（`packages/**/*_test.dart`）: `76` ファイル（一致）
     - 基準 AOT 3 `.exe` SHA-256（`agent_os_daemon.exe`: `93DFD1A7...17D4`, `acp_cli_client.exe`: `F21CE77D...44A3`, `acp_kanban_app.exe`: `BFA08C57...CB41`）: 全 3 件バイト一致
     - 計画正本・関連文書 11 点（`00_nextplan.md`, `bot_kanban_workbench_boundaries.md`, `10`, `20`, `30`, `40`, `41`, `42`×3 本, `60_review_packet.md`）の SHA-256: 全 11 件バイト一致

---

## 2. 初回 `Must-fix` 所見と差分再レビュー（`PT-09`）解消確認記録（全 5 件解消済み）

### RV-001: ［解消確認済み］`ProcessControlBlock.quota` の `final` 宣言と `WP-1` 編集禁止境界の衝突、および最終テキスト応答ステップでの `UNCACHED_TOKEN_QUOTA_EXCEEDED` すり抜け

```text
所見ID: RV-001
状態: 解消確認済み（PT-07 / PT-08 改訂 → PT-09 確認完了）
分類 / 対象版 / 対象箇所:
  Must-fix（担当: architect, taskplanner） / r1 /
  - docs/plan_20261129_bot_kanban_workbench/42_spec_board_sod_and_budget.md: §6.1 D-907, §7.1 D-908, §8.3
  - docs/plan_20261129_bot_kanban_workbench/42_spec_persona_syscalls_and_acp.md: §2.1 D-910
  - docs/plan_20261129_bot_kanban_workbench/40_specification.md: §1.1, §4.3
  - docs/plan_20261129_bot_kanban_workbench/41_work_packages.md: §1.3, §2.1, §3 WP-1, WP-3, WP-4
Evidence class / Evidence（解消確認アンカー）:
  E3 /
  - docs/plan_20261129_bot_kanban_workbench/42_spec_board_sod_and_budget.md:"void updateQuota(ResourceQuota next) { _quota = next; }"
  - docs/plan_20261129_bot_kanban_workbench/42_spec_board_sod_and_budget.md:"実コードの `QuotaDonation`（および `QuotaSettlement`）に"
  - docs/plan_20261129_bot_kanban_workbench/42_spec_board_sod_and_budget.md:"最終テキスト応答ステップ（`canonicalCalls.isEmpty`）での上限超過すり抜け防止（重要）"
  - docs/plan_20261129_bot_kanban_workbench/41_work_packages.md:"packages/agent_kernel/lib/src/pcb.dart"
初回検出内容（PT-06）:
  1. D-908 が既存セッションの `pcb.quota` 差し替えを前提としていたが、実コード `pcb.dart` の `quota` は `final` であり、`40` §1.1 と `41` WP-1 許可範囲に `pcb.dart` が漏れていた（D-907 の `ChildQuotaDonation` 表記も実コード `QuotaDonation` と不一致）。
  2. `LeadAgent.runTurn` で上限到達ステップが `canonicalCalls.isEmpty` のテキスト応答だった場合、`StopReason.endTurn` で復帰して `needs_input` ではなく `review` へすり抜ける反例が存在した。
解消確認結果（PT-09）:
  1. D-907 §6.1(0) にて `ProcessControlBlock`（`pcb.dart`）に既存コンストラクタ互換を保ったまま `void updateQuota(ResourceQuota next)` が定義され、型名も実コード `QuotaDonation` に統一され、`40` §1.1 および `41` WP-1 の編集許可範囲・成果物に `packages/agent_kernel/lib/src/pcb.dart` が追加されたことを確認した。
  2. D-908 §7.1(2)・§8.3(4)、D-910 §2.1(2) 分岐②、および `41` WP-3 / WP-4 にて、`BoardExecutionRunner` が Run 終了直後に更新後 `card.budget` と `pcb.quotaUsage.checkBeforeSyscall(pcb.quota)` をポスト Run 評価し、`canonicalCalls.isEmpty` で終了した場合でも上限到達時は `review` へ進めず `EDQUOT`（`UNCACHED_TOKEN_QUOTA_EXCEEDED` 等）としてワークスペース変更保持のまま `needs_input`（`escalationReason: 'QUOTA_EXCEEDED'`）へ遷移させる仕様とテストケースが明記されたことを確認した。
```

---

### RV-002: ［解消確認済み］`process_syscalls.dart`（`defaultSyscallRequiredRights` / `filterToolSchemasForPcb`）の変更漏れによる Ring 3 子ワーカーへの連携 3 ツール漏洩

```text
所見ID: RV-002
状態: 解消確認済み（PT-07 / PT-08 改訂 → PT-09 確認完了）
分類 / 対象版 / 対象箇所:
  Must-fix（担当: architect, taskplanner） / r1 /
  - docs/plan_20261129_bot_kanban_workbench/42_spec_persona_syscalls_and_acp.md: §1.1 D-909
  - docs/plan_20261129_bot_kanban_workbench/40_specification.md: §1.1
  - docs/plan_20261129_bot_kanban_workbench/41_work_packages.md: §1.3, §2.1, §3 WP-4
Evidence class / Evidence（解消確認アンカー）:
  E3 /
  - docs/plan_20261129_bot_kanban_workbench/42_spec_persona_syscalls_and_acp.md:"`packages/agent_runtime/lib/src/process_syscalls.dart` の `defaultSyscallRequiredRights` に"
  - docs/plan_20261129_bot_kanban_workbench/42_spec_persona_syscalls_and_acp.md:"`pcb.ring == ProtectionRing.ring3` 除外リストに"
  - docs/plan_20261129_bot_kanban_workbench/41_work_packages.md:"lib/src/process_syscalls.dart"
初回検出内容（PT-06）:
  `40` §1.1 と `41` WP-4 の編集許可範囲に `process_syscalls.dart` が含まれておらず、`defaultSyscallRequiredRights` と `ProtectionRing.ring3` 除外リストを更新できないため、新規 3 ツール（`sys_ask_persona`, `sys_dispatch_card`, `sys_board_transition`）が Ring 3 子ワーカーや無権限セッションへ漏洩する問題があった。
解消確認結果（PT-09）:
  D-909 §1.1 に `process_syscalls.dart` の `defaultSyscallRequiredRights` への 3 ツール登録・`filterToolSchemasForPcb` の `ProtectionRing.ring3` 除外リスト追加・短命相談セッション除外条件が明記され、`40` §1.1 および `41` §1.3・§3 WP-4 の編集許可ファイルと成果物に `packages/agent_runtime/lib/src/process_syscalls.dart` が漏れなく追加されたことを確認した。
```

---

### RV-003: ［解消確認済み］`SkillTelemetryUpdater` ＆ `SharedSkillPromoter` の本線コミットが未コミットの `board/cards/<cardId>/card.md` を巻き込み、`growth_revert` でカードを破壊・競合させる問題

```text
所見ID: RV-003
状態: 解消確認済み（PT-07 / PT-08 改訂 → PT-09 確認完了）
分類 / 対象版 / 対象箇所:
  Must-fix（担当: architect, taskplanner） / r1 /
  - docs/plan_20261129_bot_kanban_workbench/42_spec_persona_syscalls_and_acp.md: §3.2 D-911, §5.3 D-913, §7.2
  - docs/plan_20261129_bot_kanban_workbench/40_specification.md: §1.1
  - docs/plan_20261129_bot_kanban_workbench/41_work_packages.md: §1.3, §2.1, §3 WP-2, WP-6
Evidence class / Evidence（解消確認アンカー）:
  E3 /
  - docs/plan_20261129_bot_kanban_workbench/42_spec_persona_syscalls_and_acp.md:"【重要：本線未コミット `board/cards/*` 巻き込み防止のパス限定コミット規約】"
  - docs/plan_20261129_bot_kanban_workbench/42_spec_persona_syscalls_and_acp.md:"パス限定コミットによる `[growth:shared]` スナップショット確定（`board/cards/*` 巻き込み防止）"
  - docs/plan_20261129_bot_kanban_workbench/41_work_packages.md:"lib/src/skills/skill_telemetry_updater.dart"
初回検出内容（PT-06）:
  モード B/C では本線 `@` に未コミットの `board/cards/*/card.md` が存在するため、`SkillTelemetryUpdater._commitPromotionChange`（および `SharedSkillPromoter`）がパス指定なしの `jj describe` → `jj new` を実行すると `card.md` 差分まで `[growth:*]` コミットに混入し、後続の `growth_revert` でカード消失・巻き戻しや `GROWTH_REVERT_CONFLICT` が起きる問題があった（WP-2 許可範囲にも `skill_telemetry_updater.dart` が未収録）。
解消確認結果（PT-09）:
  D-911 §3.2(1) および D-913 §5.3(3) にて、`SkillTelemetryUpdater._commitPromotionChange` と `SharedSkillPromoter` の双方がパス指定なし `jj describe` を廃止し、`jj --no-pager commit -m "[growth:...]" <対象スキル・proposal 相対パス群>` によるパス限定コミット（`@-` の `change_id` 取得、本線 `@` の `board/cards/*` は無傷保持）を実行する仕様に統一されたことを確認した。併せて `40` §1.1 と `41` WP-2 編集許可範囲に `packages/agent_drivers/lib/src/skills/skill_telemetry_updater.dart` が追加され、WP-2（`growth_revert_and_promote_driver_test.dart`）および WP-6（`acp_workbench_rpc_test.dart`）に未コミット `card.md` 非混入・無傷 Revert 検証ケースが組込まれたことを確認した。
```

---

### RV-004: ［解消確認済み］`KanbanAcpBridge.getState()` のスナップショット形式（`type: 'snapshot'` ＆ `session` ネスト）および `editCard` メソッド名の既存テストとの不一致

```text
所見ID: RV-004
状態: 解消確認済み（PT-07 / PT-08 改訂 → PT-09 確認完了）
分類 / 対象版 / 対象箇所:
  Must-fix（担当: architect） / r1 /
  - docs/plan_20261129_bot_kanban_workbench/42_spec_pure_wire_workbench_app.md: §2.3 D-916, §3.2 D-917
  - docs/plan_20261129_bot_kanban_workbench/41_work_packages.md: §2.1, §3 WP-5
Evidence class / Evidence（解消確認アンカー）:
  E3 /
  - docs/plan_20261129_bot_kanban_workbench/42_spec_pure_wire_workbench_app.md:"getState() の統合スナップショット構築（既存 'type': 'snapshot' ＆ 'session' ネスト完全維持）"
  - docs/plan_20261129_bot_kanban_workbench/42_spec_pure_wire_workbench_app.md:"bridge.editCard(...)"
  - docs/plan_20261129_bot_kanban_workbench/41_work_packages.md:"既存契約の完全維持: `getState()` / WS 初回配信の既存スナップショット構造"
初回検出内容（PT-06）:
  `42_spec_pure_wire_workbench_app.md` が `type: 'state_snapshot'`・フラットなセッションキー・`bridge.editCardFile(...)` と記述しており、既存の `kanban_unit_and_security_test.dart` / `kanban_daemon_e2e_test.dart` がアサートする `type: 'snapshot'`・`session: {...}` ネスト・`bridge.editCard(...)` と食い違っていた。
解消確認結果（PT-09）:
  D-916 §2.3(2)、D-917 §3.2、および `41` WP-5 において、既存の `'type': 'snapshot'`、`'session': {...}` ネスト構造、`'cards'` / `'processes'` / `'queuedRuns'` / `'pendingPermissions'`、および `bridge.editCard(...)` を 100% 無変更で維持したまま新規フィールド（`daemonPid`, `serverPid`, `mode`, `botHome`, `needsBootstrap`, `personas`, `growthSummary`）を非破壊追加する定義へ統一されたことを確認した。
```

---

### RV-005: ［解消確認済み］`BoardEventBus` 自動起動セッションへの ACP 配線（`AcpEventMapper` / `AcpApprovalHandler` / Stage 2・3 設定）欠落、およびモード A における `board_*` と既存 `stack_*` / `board_answer_input` の台帳・パス同期ギャップ

```text
所見ID: RV-005
状態: 解消確認済み（PT-07 / PT-08 改訂 → PT-09 確認完了）
分類 / 対象版 / 対象箇所:
  Must-fix（担当: architect） / r1 /
  - docs/plan_20261129_bot_kanban_workbench/42_spec_board_sod_and_budget.md: §4.1 D-905
  - docs/plan_20261129_bot_kanban_workbench/42_spec_persona_syscalls_and_acp.md: §2.1 D-910, §4 D-912
  - docs/plan_20261129_bot_kanban_workbench/41_work_packages.md: §3 WP-3, WP-4, WP-6
Evidence class / Evidence（解消確認アンカー）:
  E3 /
  - docs/plan_20261129_bot_kanban_workbench/42_spec_persona_syscalls_and_acp.md:"着手フェーズ（`ready -> in_progress`）とデーモン ACP 自動結線"
  - docs/plan_20261129_bot_kanban_workbench/42_spec_board_sod_and_budget.md:"レガシー `stack_*` / `session/prompt(taskId)` / `tx_squash` との双方向永続同期"
  - docs/plan_20261129_bot_kanban_workbench/42_spec_persona_syscalls_and_acp.md:"モード A（`agentHomeDir == null`）では `ActorSessionManager` の保存規約に合わせ `personaId = 'mode_a'`, `cwd = card.workspaceRoot`"
初回検出内容（PT-06）:
  1. `BoardEventBus` が `agent_runtime` 内で自動起動する `card:<id>` / `card:<id>:review` セッションに `AcpServer._customizeBootstrapConfig`・`AcpEventMapper`・`AcpApprovalHandler` を自動結線するフックが未定義だった。
  2. モード A で `board_*` と既存 `stack_*` / `_onSessionPrompt(boundTask)` / `tx_squash` の双方向永続同期、および `board_answer_input` Resume 時の `personaId: 'mode_a'` / `cwd: card.workspaceRoot` 解決が未定義だった。
解消確認結果（PT-09）:
  1. D-910 §2.1(1) および `41` WP-4 / WP-6 にて、`ActorSessionManager` に `defaultCustomizeConfig` と `onSessionMaterialized` フックを設け、`AcpServer` が自動起動 `card:*` セッションへも Stage 2/3 マルチプロセス・URL・`ModelPolicy`・共有 `stackedTaskManager`・`CardImplementationTrackerHook`・`AcpEventMapper`・`AcpApprovalHandler` を自動結線することが明記されたことを確認した。
  2. D-905 §4.1(1)、D-912 §4・§4.2(4)、および `41` WP-3 / WP-4 / WP-6 にて、共有 `BoardCoordinator` と `StackedTaskManager` の `BoardCardStore` 双方向永続同期、およびモード A での `personaId = 'mode_a'`, `cwd = card.workspaceRoot` Resume ターゲット解決規則が漏れなく明記されたことを確認した。
```

---

## 3. 未確認事項（`0` 件）

- 実装着手（`WP-1`〜`WP-7`）の前提となる未確認事項は **`0` 件**。
- `env_manifest.md` も作成・独立ハッシュ突合済みであり、次工程 `fm-dev-implement` への引き渡し条件はすべて満たされている。

---

## 4. 任意改善提案（`Suggest`：計 2 件・通常モード見送り記録保持）

### RV-006: Ring 3 `nonRetryableReasons` への `'UNCACHED_TOKEN_QUOTA_EXCEEDED'` 追加と `reloadContext()` での `readOnlyExceptionSubpaths` 保持確認

```text
所見ID: RV-006
状態: Suggest 見送り記録保持（通常モード；なお `41_work_packages.md` WP-3 成果物 1・4 には実装上の配慮として反映済み）
分類 / 対象版 / 対象箇所:
  Suggest（担当: architect） / r1 /
  - docs/plan_20261129_bot_kanban_workbench/42_spec_board_sod_and_budget.md: §3.2 D-904, §6.2 D-907
Evidence class / Evidence:
  E3 /
  - packages/agent_runtime/lib/src/isolate_worker_host.dart:"const nonRetryableReasons = <String>{"
  - packages/agent_runtime/lib/src/kernel_bootstrap.dart:"SyscallResult<CompiledContextSnapshot> reloadContext() {"
内容・扱い:
  1. `isolate_worker_host.dart` の `_isNonRetryableFailure` への `'UNCACHED_TOKEN_QUOTA_EXCEEDED'` 追加。
  2. `kernel_bootstrap.dart` の `reloadContext()` での `readOnlyExceptionSubpaths` 引き継ぎ。
  → いずれも阻害事項ではなく、`41_work_packages.md` WP-3 成果物 1・4 にも記載済みのためゲート外記録として保持する。
```

---

### RV-007: `sys_ask_persona` 短命相談セッションにおける親ランタイム資源（`llmRouter` / `modelPolicy` / `envLoader`）の共有注入明記

```text
所見ID: RV-007
状態: Suggest 見送り記録保持（通常モード・ゲート外）
分類 / 対象版 / 対象箇所:
  Suggest（担当: architect） / r1 /
  - docs/plan_20261129_bot_kanban_workbench/42_spec_persona_syscalls_and_acp.md: §1.2(1) D-909
Evidence class / Evidence:
  E3 /
  - packages/agent_runtime/lib/src/kernel_bootstrap.dart:"final LlmRouter llmRouter;"
内容・扱い:
  `sys_ask_persona` が短命 Read-Only `LeadAgent` を組む際、呼び出し元 `KernelBootstrap` の `llmRouter`, `modelPolicy`, `envLoader`, `redactor`, `repoLockRegistry`, `providerExecutionQueue` を共有注入するとモック・CLI URL 引き継ぎと効率面で有利である点。WP-4 内部実装の自然な選択範囲であり阻害事項ではないため、通常モードに基づき記録保持とする。
```

---

## 5. レビュー履歴

| 版 / 日付 | 担当 | 結果 | 概要 |
| :--- | :--- | :--- | :--- |
| `r1` 初回レビュー (`2026-11-29`) | `fm-dev-reviewer` (`PT-06`) | `Must-fix` 5 件 / `Suggest` 2 件 | `10`〜`42`・`41`・cheatsheet と全 4 パッケージ実コードを照合。要求正本（`30`）は確定済み・変更不要。設計および WP 編集許可境界に `RV-001`〜`RV-005` を検出し、`architect` / `taskplanner` への限定改訂候補を記録。 |
| `r1` 差分再レビュー (`2026-11-29`) | `fm-dev-reviewer` (`PT-09`) | **`ready`（残存 `Critical: 0` / `Must-fix: 0`）** | `PT-07`・`PT-08` 改訂後の `40` / `42`×3 本 / `41` を精査し、`RV-001`〜`RV-005` 全 5 件の完全解消・新規不整合 `0` 件・並列非交差 `∩ = ∅` 維持を確認。`60_review_packet.md` および `env_manifest.md`（基準 commit・76 テストファイル・AOT 3 `.exe`・計画文書 11 点の全 SHA-256 バイト一致）を独立照合し、次工程 `fm-dev-implement` への引き渡し準備完了（`ready`）と判定。 |
