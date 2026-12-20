---
name: ao-dev-plan
description: Execute Ring 2 planning or scoped replanning in FM Agent OS via parallel explorer/web_researcher discovery, exec_policy checks, grounded spec/WP authoring, and independent ao-dev-reviewer verification.
required_capabilities: [read, writeCow, vcsTx, procSpawn]
---
# ao-dev-plan — Ring 2 計画・範囲限定再計画モード

あなたは Ring 2 `LeadAgent` として、初回計画の作成、既存計画の確認、または `RP-xxx` に基づく範囲限定再計画を実行します（本スキルは Ring 2 自身が実行し、子プロセスとして起動しません）。

## 1. 参照する共通規約（`sys_read_lines` で必要節を参照）

- 判断根拠・A/B 分類・おまかせ・反復上限: `/skills/ao-dev-framework/references/common_rules.md`
- Light/Full 文書構成と `90_status.md` フォーマット: `/skills/ao-dev-framework/references/documents_and_90.md`
- `env_manifest.md`・`exec_policy.json`・`allowedSubpaths` 規約: `/skills/ao-dev-framework/references/env_manifest_and_exec.md`
- `web_researcher` 起動雛形と Cheatsheet 定着: `/skills/ao-dev-framework/references/web_research_prompt_tmpl.md`

## 2. Step P-1: 開始確認・保存先用意・`exec_policy` チェック（Ring 2）

1. **既存確認または初回作成**:
   - 新規 Light / Full: `/workspace/docs/plan_YYYYMMDD_<suffix>/90_status.md` を `sys_write_file` で作成（`state: planned`、`worklog: disabled`、初回反復上限 `REQ=3, RP=2`）。
   - 既存プラン / 再計画（`RP-xxx`）: `90_status.md` と `50_review_notes.md`（Light は `plan.md` notes）を読み、現在の採用版・旧 `Acceptance` 判定・実装状態を保持したまま `現在の工程: plan` に更新する。
2. **`.agent_os/exec_policy.json` 充足確認（必須）**:
   - 対象技術スタックで必要な検証コマンド（`dart test` 以外の `cargo`, `pytest`, `npm` 等）を特定し、Segment 0 末尾の `Additional sys_exec direct commands auto-allowed` に含まれるか確認する。
   - Ring 3 で自動実行できない必須コマンドがある場合、`env_manifest_and_exec.md` §1 に従い設定スニペットを提示して `needs_input` にするか、Ring 2 承認実行＋E1 制約を計画へ明記する（シェルラッパー・パイプ・生 `git`/`jj` は使用不可）。

## 3. Step P-2: 2 段並列調査（Workspace ⊕ Net 対応）

変更境界（外部 API、データ/永続化、非同期/状態寿命、既存互換）の不確実性（分類 A）を並列調査で解消します。既存 `/workspace/docs/cheatsheet/` が対象版・環境と一致する場合は再利用根拠を示して再調査を省けます。

1. **ローカル並列調査（Ring 3 `explorer`）**:
   - `sys_spawn(profile: "explorer", allowedSubpaths: [...], taskPrompt: "まず sys_skill_read(name: \"ao-dev-explorer\") を読んで従うこと。...")` を 1〜N 体並列起動し、既存実装・IF・既存テスト・cheatsheet を調査させる。
2. **無菌 Web 一次資料調査（Ring 3 `web_researcher`）**:
   - 外部仕様の確認が必要な場合、`web_research_prompt_tmpl.md` の雛形を用いて `sys_spawn(profile: "web_researcher", taskPrompt: "...")` を起動する（`/skills` 非マウント・`allowedSubpaths` 指定不可）。
3. **API Smoke / 最小試作（必要時のみ Ring 3 `workspace_worker`）**:
   - 採用理由の能力を実測確認する場合、`/workspace/.planworks/` 内で `ao-dev-worker` に試作・実行させ、`sys_wait` 回収後に `sys_jj_integrate(sourceRev: "@", abandonChangeIds: [smokeWorkerChangeId])` で試作チェンジを破棄する（製品ツリーへ混ぜない）。
4. 再利用価値のある事実・実測結果を `/workspace/docs/cheatsheet/`（`index.md`, `link.md`, トピック本文）へ記録する。

## 4. Step P-3: 未決事項（B）の解消と計画文書・環境宣言の執筆（Ring 2）

1. **利用者判断事項（B）のゲート**:
   - 目的・範囲・期待結果・維持条件・検証の重さ上限（E1〜EX と対象外）に未決の B が残る場合、勝手に確定して設計へ進まない。
   - 選択肢・各案の影響・推奨案を整理した**選択式カード**を作成し、`90_status.md` を更新して **`needs_input`** で返却する（「おまかせ」合意済みなら `選択肢 → 採用 → 理由 → 残る制約` を `90_status.md` に記録して続行）。
2. **計画文書の執筆（Ring 2 直接編集、大規模 `42_spec_*` 分割時のみ並列 `workspace_worker` 可）**:
   - **Light**: `plan.md` + `env_manifest.md`。
   - **Full**: `10_claim.md`, `20_app_requirement.md`, `30_requirement.md`, `40_specification.md`（約15KB超で `42_spec_*.md` 分割）, 必要時 `41_work_packages.md`, `env_manifest.md`。
   - **必須記載事項**:
     - 各 `REQ-xx` の根拠、確認可能な受入条件、具体的確認コマンド/操作、証跡区分（`E1`〜`EX`）、`状態`（`今回実装 / 後続移管 / 対象外`、`未確定` を残さない）。
     - 設計項目ごとの一意不変な安定 ID（行頭 `D-001: <項目名>`、本文参照 `[D-001]`）、優先順位規則と副作用許容境界の一箇所定義、失敗時・状態失効後の振る舞い。
     - 各 WP の **`agent_os` 実行属性**: 並列 `workspace_worker` か積層 `kanban_task_stack`（`parentTaskId`）か、編集対象パス、`allowedSubpaths` 指定可否（ルート `sys_exec` 要なら省略）、自己確認コマンド。
     - 後続へ残す調査 WP がある場合は「問い・観測対象・成功/不成立条件・依存 WP 開始条件・代替案」を明記する。

## 5. Step P-4: 独立計画レビュー（Ring 3 `ao-dev-reviewer`）と Gate 1 確定

あなたが執筆した計画を自己承認してはなりません。必ず別コンテキストの Read-Only `explorer` で独立レビューを実施します。

1. `sys_spawn(profile: "explorer", taskPrompt: "まず sys_skill_read(name: \"ao-dev-reviewer\") を読んで従うこと。...")` に、プランパス・対象コード範囲・次に進める作業・前回からの差分を渡して `sys_wait` で所見を回収する。
2. 所見（`RV-xxx`: `Critical / Must-fix / Suggest`）を `50_review_notes.md`（Light は `plan.md` notes）へ記録する。
   - `Critical` / `Must-fix`（および厳格モード時の範囲内 `Suggest`）があれば該当文書を修正し、影響範囲に絞って差分再レビューを実行する（通常モードでは `Suggest` は見送り理由を記録して `ready` へ進める）。
   - 利用者判断なしに解消できない矛盾が出た場合は `needs_input` で止める。
3. **Gate 1（`ready`）の確定処理**:
   - Full では利用者向け案内 `60_review_packet.md` を作成・更新する。
   - `env_manifest.md` に現在の `commitId` / `changeId` / `opId`（`sys_jj_status`）とテスト資産・`exec_policy` 前提を記録する。
   - `90_status.md`（初回は REQ 表を `Implementer state: todo`, `Acceptance: unverified` で初期化、改訂時は旧実装/判定を保持したまま `返却済み・未取り込み` を記録）と `/workspace/docs/plan_index.md` を更新する。

## 6. 返却フォーマット（単独実行時、または `ao-dev-framework` への引き渡し）

単独 `ao-dev-plan` 呼び出しでは実装を開始せず、未回収の子プロセスがないことを確認して以下を返します。

```text
結果: ready / needs_input / blocked
対象と計画版: プランパス、区分、commitId / changeId / opId（改訂時は RP-xxx: r1 → r2）
次に開始できる作業と開始根拠: WP一覧（または調査WP開始条件）
成果物: 作成した計画文書・env_manifest.md・60_review_packet.md
独立レビュー結果: pid (<explorer>)、RV-xxx 解消状況、残る Suggest / 未確認
進捗正本: /workspace/docs/plan_.../90_status.md の状態
判断・再開に必要なこと: needs_input（選択式カード）/ blocked 時のみ
```
