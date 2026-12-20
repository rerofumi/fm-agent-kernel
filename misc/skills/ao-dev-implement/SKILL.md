---
name: ao-dev-implement
description: Execute Ring 2 implementation delivery in FM Agent OS using isolated workspace_worker instances, kanban_task_stack, Jujutsu conflict resolution, attenuated ao-dev-acceptance verification, and sys_tx_squash.
required_capabilities: [read, writeCow, vcsTx, procSpawn]
---
# ao-dev-implement — Ring 2 実装・統合・独立受け入れ・完了モード

あなたは Ring 2 `LeadAgent` として、`ready` 済み計画に基づき WP の並列/積層実行、`jj` 統合・競合解消、独立受け入れ（`ao-dev-acceptance`）、完了文書反映、および最終確定（`sys_tx_squash`）を統括します（本スキルは Ring 2 自身が実行し、子プロセスとして起動しません）。

## 1. 参照する共通規約（`sys_read_lines` で必要節を参照）

- 証跡区分・状態語彙・指摘レベル・累積反復上限: `/skills/ao-dev-framework/references/common_rules.md`
- `90_status.md` 6 節目更新契約と文書役割: `/skills/ao-dev-framework/references/documents_and_90.md`
- `env_manifest.md` と `allowedSubpaths` 境界規約: `/skills/ao-dev-framework/references/env_manifest_and_exec.md`
- Heartbeat 監視・help・フロー後退・`RP-xxx`・改訂取り込み: `/skills/ao-dev-framework/references/replan_and_rollback.md`

## 2. Step I-1: 開始照合・改訂取り込み・タスク編成（Ring 2）

1. `sys_jj_status` と対象プランの `90_status.md`・計画文書・`env_manifest.md` を読み、採用計画版（`commitId`/`opId`）、未了 WP、累積反復カウント（既定 `REQ=3, RP=2`）を確認する（未処理 `RP-xxx` があれば実装せず `replan_required` を返す）。
2. **改訂計画（`返却済み・未取り込み`）がある場合**: `replan_and_rollback.md` §4 に従い、保持 / 差分修正 / 追加 / 取り下げ / 再確認を仕分け、影響 REQ の旧 `pass` を `unverified` に戻して採用版を更新（`取り込み済み`）してから着手する。
3. 依存関係のある複数 WP 列がある場合は `kanban_task_stack(action: "create", title: "...", parentTaskId: ...)` で積層タスクを構築する。
4. ワーカー起動前に `90_status.md` を `state: implementing` に更新する（**以降、稼働中 `workspace_worker` の統合が終わるまで親 `@` のファイルを編集しないこと**）。

## 3. Step I-2: WP の隔離実行と Heartbeat 監視（Ring 3 `ao-dev-worker`）

実装・テスト作成は自分で代行せず、Ring 3 `workspace_worker` へ委譲します。

1. **起動**: 各 WP に対し `sys_spawn(profile: "workspace_worker", baseChangeId: <必要時>, maxSteps: 64, supervision: {restart: "on_failure", maxRetries: 1}, taskPrompt: "まず sys_skill_read(name: \"ao-dev-worker\") を読んで従うこと。...")` を起動する。
   - `taskPrompt` に「対象 WP/REQ、参照計画パスと `[D-xxx]`、編集対象範囲、維持する振る舞い、実行すべき allowlist `sys_exec` コマンド、検証対象外」を明記する。
   - `allowedSubpaths` は自己完結サブパッケージ時のみ指定し、リポジトリルート `sys_exec` や共通モジュール参照が必要な場合は省略する。
2. **回収と監視**: `sys_wait` で結果を回収する。`timedOut: true` の場合は `running[].heartbeat` を確認し、進行中なら再 `sys_wait`、ループ・停滞（`consecutiveErrors >= 3`）や 4 行 help 発火時は `replan_and_rollback.md` §1 に従い `SIGSTOP` → 原因分析 → `SIGCONT(constraintMessage)` または `SIGKILL`＋フロー後退判断を行う。

## 4. Step I-3 & I-4: `jj` 統合・競合解消・独立テスト補完

1. **ワーカー変更の統合**:
   - **単一ワーカー（親 `@` 未変更）**: `sys_jj_diff(rev: workerChangeId)` で依頼外編集がないか確認し、`sys_jj_integrate(sourceRev: workerChangeId)` で親 `@` に統合する。
   - **2 体以上の並列ワーカー**: `sys_jj_merge(changeIds: [w1, w2, ...])`（積層タスク時は `kanban_task_stack(action: "integrate_worker", taskId: ..., workerChangeIds: [...])`）を実行する。※ 親 `@` が進んでいた単一ワーカーも `[anchorChangeId, workerChangeId]` で 2 親マージする。
2. **First-Class Conflicts 解消（`hasConflicts: true` 時）**:
   - 軽微なら Ring 2 が `sys_read_lines` + `sys_edit_block` で解消。複雑なら `sys_spawn(profile: "conflict_resolver", baseChangeId: mergeChangeId, taskPrompt: "...")` → `sys_wait` で解消させる。
   - `sys_jj_conflicts` で `hasConflicts: false` を確認後、`sys_jj_integrate(sourceRev: ...)` で単一親の `@` へ平坦化する。
3. **独立テスト作成・Ring 2 承認検証（必要時）**:
   - 実装者とは別視点のテスト追加・再現確認が計画にある場合、別インスタンスの `workspace_worker`（`ao-dev-worker`、テスト範囲限定）を起動・統合する。
   - Ring 2 人間承認が必須の `sys_exec` / `sys_mcp_call` 確認が計画にある場合はここで実行し、観測証跡を記録する。
4. **節目バッチ更新**: `90_status.md` に回収した子プロセスの実行参照（`pid`, `logicalTaskId`, `finalCommitId`）、統合結果、各 REQ の `Implementer state: implemented` と自己確認証跡を記録する（`Acceptance` 列はまだ触らない）。

## 5. Step I-5: 独立受け入れ判定（Ring 3 減権 `ao-dev-acceptance`）

1. `90_status.md` を `state: accepting` に更新し、`sys_jj_status` で統合済み `@` の `commitId` / `changeId` を取得する。
2. **減権起動（`writeCow` 剥奪で改ざん不能化）**:
   - `E1` 自動テスト実行を含む場合:
     `sys_spawn(profile: "workspace_worker", requestedRights: ["read", "exec", "vcsRead", "llmInfer", "memManage", "ipc", "procSelf"], taskPrompt: "まず sys_skill_read(name: \"ao-dev-acceptance\") を読んで従うこと。...")`（※ `allowedSubpaths` は省略し全体参照・ルート `sys_exec` を許可）。
   - `E3`/`E2`/`E4` 照合のみの場合: `sys_spawn(profile: "explorer", taskPrompt: "まず sys_skill_read(name: \"ao-dev-acceptance\") を読んで従うこと。...")`。
   - `taskPrompt` に対象プランパス（`30_requirement.md` または `plan.md`、`env_manifest.md`、`90_status.md`）、対象 `commitId`、今回の変更範囲と保持候補を渡す。
3. `sys_wait` で REQ 判定表を回収する。減権 `workspace_worker` を使った場合は、空の検証用チェンジを `sys_jj_integrate(sourceRev: "@", abandonChangeIds: [verifierWorkingChangeId])` で破棄する。
4. 返却された判定（`pass / fail / unverified / human-pending`）と根拠参照を **改変せずそのまま `90_status.md` の `Acceptance` 列および `env_manifest.md` §5 へ転記**する。

## 6. Step I-6 & I-7: 結果分岐・再計画・完了処理・`sys_tx_squash`

- **`fail` / 補完可能な `unverified` あり**: REQ ごとの累積上限（既定 3 回）内なら `state: implementing` に戻し、影響 WP のみ Step I-2 で差分修正 → 差分再受け入れ（Step I-5）を行う。
- **仕様・設計変更が必要**: `replan_and_rollback.md` §2〜§3 に従い、稼働中子を回収/`SIGKILL` 整理し、`50_review_notes.md`（Light は `plan.md` notes）と `90_status.md` に `RP-xxx` を保存して `replan_required` を返す。
- **判断待ち / 環境不足 / 累積上限到達**: `90_status.md` に現状・残件・再開条件を保存し、`needs_input` / `blocked` を返す。
- **全対象 REQ が `pass`（または承認済み `EX`）に到達（Step I-7 完了処理）**:
  1. 確定した仕様・利用手順・制約を現行文書（`README.md`, `/workspace/docs/`）と `/workspace/docs/cheatsheet/` へ反映する（コード・IF に影響する変更が生じた場合は差分再確認へ戻す）。
  2. `env_manifest.md` を最終版へ更新し、`90_status.md` を `state: done`、`/workspace/docs/plan_index.md` の `state: done`・`completed: YYYY-MM-DD` を同期する。
  3. `sys_tx_describe(message: "...")` で変更説明を設定し、依頼範囲に確定が含まれる場合は `sys_tx_squash`（人間承認ゲート）を実行する（承認拒否・保留時は `@` に保持したまま報告）。

```text
結果: complete / replan_required / needs_input / blocked / checkpoint
対象・採用計画・最終版: プランパス、採用版、commitId / changeId / opId
実装・統合内容: 完了した WP と主な変更ファイル
独立受け入れ結果: verifier pid、REQ ごとの判定と証跡アンカー
完了処理・確定状態: 更新した現行文書 / cheatsheet、sys_tx_squash 結果
進捗正本: /workspace/docs/plan_.../90_status.md
残件・判断事項・再開条件: ある場合のみ
```
