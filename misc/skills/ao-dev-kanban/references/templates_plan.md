# ao-dev-kanban — 計画・WP・再計画・二次修正カード テンプレート集

本書は `ao-dev-kanban` の `Kind: plan` / `Kind: wp` / `Kind: acceptance` / `Kind: replan` およびレビュー `fail` 時の二次修正カード起票で用いる標準テンプレート集です。出力書式（`REQ-xx` / `D-xxx` / `WP-x` / `RP-xxx` / `RV-xxx` / `env_manifest.md`）は上流 `ao-dev-*`（2026-12-15 版）と完全互換です。

> **自動本流統合と実行依存ゲートの標準動作**:
> - 各カードが `review -> done` になると、`BoardMainlineIntegrator` が非同期 FIFO キューで `jj new` ベースの本流マージ（中間 `empty` コミット自動掃除）と 6 条件充足時の `ws-card-*` 自動アーカイブ回収を行います（コンフリクト時は本流 `@` を無傷保護して `conflict` / `needs_input` へ自動遷移）。
> - 先行カードの「`done` かつ 本流統合済み（`Kind: acceptance` は `PlanStatusMainlineFinalizer` 完了まで）」は **`dependsOnCardIds`** で自動制御され、依存充足時にランタイムが `backlog -> ready` 昇格＋未着手ルートカードの最新本流 `rebase` 追従を自動実行します。

---

## 1. 計画文書構成（Light / Full）と必須記載項目

| 区分 | 適用基準 | `/workspace/docs/plan_YYYYMMDD_<suffix>/` 配下の必須ファイル |
| --- | --- | --- |
| **Light** | 仕様変更あり／新規依存・外部 API・構造変更なし | `plan.md`, `env_manifest.md`, `90_status.md`（進捗は `progress/<cardId>.md`） |
| **Full** | 新規依存・外部 API・アーキテクチャ変更・広い影響 | `10_claim.md`, `20_app_requirement.md`, `30_requirement.md`, `40_specification.md`（15KB 超で `42_spec_*.md` 分割可）, `41_work_packages.md`（複数 WP 時）, `50_review_notes.md`, `60_review_packet.md`, `env_manifest.md`, `90_status.md`（進捗は `progress/<cardId>.md`） |

※ Patch（新規依存・仕様変更を伴わない局所修正）は `ao-dev-kanban` の対象外です。

### 要求表（Light `plan.md` §3 / Full `30_requirement.md`）

```markdown
| ID | 要求・根拠 | 受け入れ条件 | 確認方法 | 証跡区分 | 状態 |
| --- | --- | --- | --- | --- | --- |
| REQ-01 | <要求と依頼/既存仕様根拠> | <観測可能な達成条件> | `<単一バイナリ + 引数配列>` または観測手順 | E1 / E2 / E3 / E4 / EX | 今回実装 |
```

- `状態` は `今回実装` / `後続移管` / `対象外` のいずれかで確定させ、`ready` 時点で `未確定` を残さない。
- 設計規則は一意不変の安定 ID（行頭 `D-001: <項目名>`、本文参照 `[D-001]`）で一箇所に定義し、WP 側では重複再定義しない。

### WP 実行順・`dependsOnCardIds` 依存ゲート表（Light `plan.md` §4 / Full `41_work_packages.md`）

> **依存ゲート原則**: `parentTaskId` は Stacked Changes の VCS 系譜であり実行ゲートではありません。依存順は **`dependsOnCardIds`** で制御し、ランタイムが「依存元カードが `done` かつ 本流統合済み（`Kind: acceptance` は `PlanStatusMainlineFinalizer` 完了まで）」になった瞬間に後続 `backlog` カードを自動 `ready` 昇格＋未着手ルートカードの最新確定本流 `rebase` 追従で起動します。

```markdown
| 実行順 | WP | 対応 REQ / 設計 ID | `dependsOnCardIds`（依存元カード） | 変更対象パス | 自己確認コマンド（allowlist） | 完了条件 |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | WP-1 | REQ-01 / [D-001] | `["<planCardId>"]` | `/workspace/...` | `dart test ...` | テスト緑＋`progress/<cardId>.md` 作成→`done`→自動本流統合 |
| 2 | WP-2 | REQ-02 / [D-002] | `["<wp1CardId>"]` | `/workspace/...` | `dart test ...` | 同上 |
| 3 | ACC | 全 REQ | `["<wp1CardId>", "<wp2CardId>"]` | `90_status.md`, `env_manifest.md`, `plan_index.md` | 独立 `E1`〜`EX` 再検証 | 全 REQ `pass`（または承認済み `EX`）→`state: accepting` 提出→`PlanStatusMainlineFinalizer` が本流で `state: done` 自動確定 |
```

### `env_manifest.md` テンプレート（上流 `env_manifest_and_exec.md` 互換）

```markdown
# 環境宣言（Environment Manifest — ao-dev-kanban）

1. **実行環境（自己申告）**: `Windows 11 / FM Agent OS (acp_kanban_app)`、使用モデル `<provider>/<model>`
2. **対象ソース版・成果物（`jj` 正本）**:
   - 計画確定時リビジョン: `commitId=<...>`, `changeId=<...>`, `opId=<...>`
   - 対象範囲: `/workspace/...`
   - 重要ファイル SHA-256（必要時）: `<path>: <sha256>`
3. **テスト資産・fixture**:
   - 対象範囲・件数: `/workspace/.../test/...`（`sys_glob` 実測件数。0 件なら理由を明記）
4. **`sys_exec` 実行ポリシー前提**:
   - 自動許可コマンド: `dart analyze`, `dart test`, `dart format --output=none`（＋Segment 0 記載の追加ルール）
   - 人間承認が必要な操作: `<あれば記載、なければなし>`
   - ※ シェルラッパー・パイプ・生 `git`/`jj` は使用不可
5. **独立照合結果（`Kind: acceptance` のみ記入）**:
   - 照合実施者: `<acceptanceCardId> / <assigneePersonaId>`
   - 対象 `commitId`: `照合済み（一致 / 不一致）`
   - テスト資産・fixture: `照合済み（一致: <件数>）` / `自己申告のみ（未照合: <理由>）`
   - `sys_jj_conflicts`: `hasConflicts: false`
6. **変更履歴（`ready` 以降）**:
   - `<UTC日時> / <cardId> / <変更項目> / <理由> / <再確認範囲>`
```

---

## 2. 標準カード起票テンプレート（`plan` / `wp` / `acceptance` / `replan`）

すべての `Kind`（`plan` / `wp` / `acceptance` / `replan`）で、カードの **Acceptance Criteria（または Description）先頭 1 行目** に機械可読ヘッダ `Plan: docs/plan_<YYYYMMDD>_<topic> | Kind: <plan|wp|acceptance|replan>` を必ず置き、2 行目に `Read skills: ao-dev-kanban` を配置します（`AoDevCardHeader` パーサにより `/workspace/docs/plan_...` も `docs/plan_...` へ同一正規化されます）。

### 2.1 一括起票と `dependsOnCardIds` 指定例

要件確定後、`sys_dispatch_card`（または `_fm_agent_os/board_batch_create` / Workbench）で全カードを最初に一括起票できます:

- **`Kind: plan` カード**: `dependsOnCardIds: []`、初期状態 `ready`（即時着手）
- **`Kind: wp` カード（並列 WP-1 / WP-2）**: `dependsOnCardIds: ["<planCardId>"]`、初期状態 `backlog`（`plan` の本流統合完了時に両方とも自動で `ready` 昇格＆最新本流追従起動）
- **`Kind: wp` カード（直列 WP-3）**: `dependsOnCardIds: ["<wp1CardId>", "<wp2CardId>"]`、初期状態 `backlog`（両方の本流統合完了後に自動昇格）
- **`Kind: acceptance` カード**: `dependsOnCardIds: ["<wp1CardId>", "<wp2CardId>", "<wp3CardId>"]`、初期状態 `backlog`（全 WP の本流統合完了後に自動昇格）

### 2.2 `Kind: plan` カードテンプレート

```markdown
Plan: docs/plan_YYYYMMDD_<topic> | Kind: plan | REQ-all | WP-all | [D-all]
Read skills: ao-dev-kanban

## 目的・範囲
- 作成先: `/workspace/docs/plan_YYYYMMDD_<topic>/`（Light または Full 構成＋`env_manifest.md`＋`90_status.md`）
- 登録先: `/workspace/docs/plan_index.md`（`state: ready`, `completed: —`）
- 制約: `sys_spawn` 禁止、製品コード編集禁止、自己レビュー禁止（別ペルソナ `reviewer` 必須）

## 受入条件（AC）
1) 必須計画文書および `90_status.md`（先頭 `state: ready`、ライブ進捗ポインタ、本流統合状態 6 項目初期値 `未統合`）が揃っていること
2) 未決 B や `未確定` REQ が 0 件であること
3) `sys_jj_diff` が非 empty かつ範囲外変更がないこと
```

### 2.3 `Kind: wp` カードテンプレート（`dependsOnCardIds` 指定例: `["card-wp1"]` 等）

```markdown
Plan: docs/plan_YYYYMMDD_<topic> | Kind: wp | REQ-01, REQ-02 | WP-2 | [D-002]
Read skills: ao-dev-kanban

## 目的・範囲
- 参照正本: `/workspace/docs/plan_YYYYMMDD_<topic>/<plan.md または 30_requirement.md + 40_specification.md + 41_work_packages.md>`
- 実行依存 (`dependsOnCardIds`): `["<先行カードID（例: card-wp1）>"]`（依存元の本流統合完了後に自動 `ready` 昇格＋最新本流ベースへ自動 `rebase` 追従）
- 変更対象範囲: `/workspace/...`（範囲外編集禁止）
- 完了時出力: `/workspace/docs/plan_YYYYMMDD_<topic>/progress/<cardId>.md` に receipt 9 項目を記録（**`90_status.md` 本体は編集禁止**）

## 受入条件（AC）
1) <対象 REQ の確認可能な受入条件と証跡区分 E1〜EX>
2) 自己確認コマンド: `<単一バイナリ + 引数配列>`（未実行時は理由を receipt の `evidenceStatus` に明記）
3) `sys_jj_diff` が非 empty かつ範囲外変更がないこと
```

### 2.4 `Kind: acceptance` カードテンプレート（`dependsOnCardIds` 指定例: `["card-wp1", "card-wp2"]`）

※ `Kind: acceptance` カードの `assigneePersonaId` は、**全 WP 実装者および `plan` 著者と別人** を指定し、実装系 hook を積まないこと。

```markdown
Plan: docs/plan_YYYYMMDD_<topic> | Kind: acceptance | REQ-all | WP-all | [D-all]
Read skills: ao-dev-kanban

## 目的・範囲
- 実行依存 (`dependsOnCardIds`): `["<wp1CardId>", "<wp2CardId>"]`（全 WP の本流統合完了後に自動 `ready` 昇格）
- 独立検証対象: `/workspace/docs/plan_YYYYMMDD_<topic>/` 配下の全 `今回実装` REQ、全本流統合済み `progress/*.md`、`env_manifest.md`
- 提出契約（2 段階確定）:
  - 本カード内では `90_status.md` を **`state: accepting`**（統合状態=`待ち`、対象 `changeId` リスト明記、全対象 REQ `Acceptance: pass`）に更新し、`/workspace/docs/plan_index.md` は `state: accepting`・`completed: —` のままで `review -> done` へ提出すること。
  - **`state: done` と `docs/plan_index.md` の `done` / `completed` クローズは、`done` 承認・本流マージ直後に `PlanStatusMainlineFinalizer` が本流上で自動確定するため、カード内で手動クローズしてはならない。**

## 受入条件（AC）
1) 全対象 WP の本流統合到達と `hasConflicts: false`、および `progress/*.md` receipt の `changeId`⇄`jj log` 確定 `commitId` 照合が完了していること
2) 独立再検証（`E1`〜`EX`）で全 `今回実装` REQ が `pass`（または要件充足の承認済み `EX`）であること
3) `90_status.md` が `state: accepting`・`## 本流統合状態`（`待ち`＋対象 `changeId` リスト）に更新され、`progress/` が保持されていること
```

---

## 3. `Kind: replan` 用 `RP-xxx` 記録テンプレート

Full は `50_review_notes.md`、Light は `plan.md` の Notes / Amend 履歴へ記録します（上流 `replan_and_rollback.md` §3 互換）。先頭ヘッダ `Plan: docs/plan_<YYYYMMDD>_<topic> | Kind: replan | ...` を必ず付けて起票します。

```text
RP-001: <見直す論点の短い題名>
依頼元カード / 改訂カード: <originCardId> / <replanCardId>
基準版: 採用計画 r1 (commit=<commitId>, op=<opId>) と現在の対象 commit=<commitId>
変更・調査対象: <対象 REQ-xx / 設計 D-xxx / WP-x>
維持する条件: <変えない目的・期待結果・既存検証範囲>
理由: <期待と実際の観測結果・RV-xxx / Acceptance fail 根拠アンカー>
保存した成果と無効資産: <保持可能な実装・既存 progress/ receipt / 無効化した旧再現コマンド・旧 Acceptance 判定>
改訂内容: <決め直した IF・振る舞い・確認方法・追加/修正 WP>
影響 REQ の扱い: <対象 REQ の Acceptance を unverified へ戻す一覧（旧判定は履歴保持）>
再開条件: 差分修正 WP カードへ dependsOnCardIds: ["<replanCardId>"] を設定し、本 replan カードの done・本流統合完了後に自動 ready 昇格で起動する
```

---

## 4. レビュー `fail` 二次ループ：修正カード必須テンプレート

一次ループ（同一カードの `review → in_progress` 差し戻し、`maxReworks` 上限内）で解消できない場合、次の判断基準に従って **二次修正カード** を起票します。

### 一次 → 二次への切り替え判断基準（1 つでも該当で二次へ）
- 同一カードの差し戻しが `maxReworks` 上限に到達、または同一原因の修正に 2 回連続失敗した
- スコープ・仕様・設計（`REQ-xx` / `D-xxx` / 共有 IF / WP 分割 / `exec_policy`）の見直しが必要（→ `Kind: replan`）
- 元カードが既に **カード `done` かつ 本流統合済み** で、`Kind: acceptance` や後続 WP で不具合・不足が見つかった（→ 後続修正 `Kind: wp`、仕様変更ありなら `Kind: replan` → 修正 `Kind: wp`）
- 独立性・専門性の観点から別ペルソナまたは別カード分離が必要

### 二次修正カード起票テンプレート（`dependsOnCardIds` 指定＋`backlog` 起票 → 依存完了後に自動 `ready` 昇格）

```markdown
Plan: docs/plan_YYYYMMDD_<topic> | Kind: <replan|wp> | REQ-xx | WP-x-fix (または WP-all) | [D-xxx]
Read skills: ao-dev-kanban

## 元カード参照・発端（必須）
- 元カード ID: `<originCardId>`（担当: `<originAssignee>`, レビュアー: `<originReviewer>`）
- 切り替え理由: <maxReworks到達 / 2回連続失敗 / スコープ・設計変更 / 元カードの本流統合後のacceptance fail>
- 失敗根拠・所見参照: `<RV-xxx / Acceptance fail 要約と /workspace/...:"anchor">`
- 無効化した旧資産: `<古いテスト期待値・旧 pass 判定等、なければなし>`

## 依存ゲート（`dependsOnCardIds` 指定・parentTaskId をゲートにしない）
- `dependsOnCardIds`: `["<originCardId>"]`（先行 `Kind: replan` がある場合は `["<replanCardId>"]`）
- 起票方法: 上記 `dependsOnCardIds` を指定して `backlog` 作成すれば、依存元の `done` かつ 本流統合完了後にランタイムが自動で `ready` 昇格＋最新本流ベースへ `rebase` して起動する。

## 修正内容・受入条件
1) <維持する条件と今回の修正スコープ>
2) <再確認するコマンド・証跡区分 E1〜EX（ゴール・受入条件を緩めない）>
3) 完了成果物:
   - `Kind: replan` の場合: `RP-xxx` 記録＋計画文書改訂＋`90_status.md` 例外コンパイル（影響 REQ を `unverified` 戻し）
   - `Kind: wp`（後続修正）の場合: 実装・テスト修正＋`/workspace/docs/plan_.../progress/<newCardId>.md` 作成（`90_status.md` 本体は触らない）
```
