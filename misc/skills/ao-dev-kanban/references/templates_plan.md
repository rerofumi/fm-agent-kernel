# ao-dev-kanban — 計画・WP・再計画・二次修正カード テンプレート集

本書は `ao-dev-kanban` の `Kind: plan` / `Kind: wp` / `Kind: replan` およびレビュー `fail` 時の二次修正カード起票で用いる標準テンプレート集です。出力書式（`REQ-xx` / `D-xxx` / `WP-x` / `RP-xxx` / `RV-xxx` / `env_manifest.md`）は上流 `ao-dev-*`（2026-12-15 版）と完全互換です。

> **用語分離と本改訂の位置づけ（暫定措置）**:
> - **カード `done`（独立承認）** と **本流統合済み**（本流 `@` の履歴に `changeId` / 確定 `commitId` が入っていることを `sys_jj_log` / `sys_jj_diff` で機械確認できる状態）は別状態です。
> - 現時点では `BoardCoordinator` によるカード `done` 時の自動本流統合フックは **未実装（機能拡張待ち）** です。未統合時は依存ゲートを閉じず、人間へ手作業マージ（`jj new` 等）を必須割り当てせず、`blocked` / `needs_input` へエスカレーションしてください。
> - **本改訂は ②（`done` 時自動本流統合フック）実装までの暫定措置であり、②の起票・実装を前提とします。**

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

### WP 実行順・依存ゲート表（Light `plan.md` §4 / Full `41_work_packages.md`）

> **依存ゲート厳密化ルール**: `parentTaskId` は実行ゲートではないため、依存順は **「依存元カードが カード `done`（独立承認）かつ 本流統合済み（`sys_jj_log` / `sys_jj_diff` で本流履歴に `changeId` / 確定 `commitId` が入っていることを機械確認）になってから後続カードを `ready` 昇格」** で制御します。卒業カード（`Kind: plan`）がカード `done` かつ 本流統合済みになるまで、すべての後続 WP カードは `backlog` のままにし、`ready` に上げません。現行は `BoardCoordinator` の自動本流統合フックが未実装のため、本流統合が機械確認できない場合は放置せず（手作業マージを必須手順にせず）`blocked` / `needs_input` へエスカレーションします。

```markdown
| 実行順 | WP | 対応 REQ / 設計 ID | 依存元（カード `done` かつ 本流統合済み待ち） | 変更対象パス | 自己確認コマンド（allowlist） | 完了条件 |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | WP-1 | REQ-01 / [D-001] | `Kind: plan` 卒業カード | `/workspace/...` | `dart test ...` | テスト緑＋`progress/<cardId>.md` 作成→カード `done`＋本流統合済み |
| 2 | WP-2 | REQ-02 / [D-002] | WP-1 | `/workspace/...` | `dart test ...` | 同上 |
| 3 | ACC | 全 REQ | WP-1, WP-2 | `90_status.md`, `env_manifest.md`, `plan_index.md` | 独立 `E1`〜`EX` 再検証 | 全 REQ `pass`（または承認済み `EX`）→`state: accepting`（本流統合待ち）→本流統合確定で `state: done` |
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

## 2. 標準カード起票テンプレート（`plan` / `wp` / `acceptance`）

カードの Description または Acceptance Criteria 冒頭に必ず次の 2 行ヘッダを置きます。

```markdown
Plan: /workspace/docs/plan_YYYYMMDD_<suffix> | Kind: <plan|wp|acceptance|replan> | REQ-01, REQ-02 | WP-1 | [D-001]
Read skills: ao-dev-kanban

## 目的・範囲
- 参照正本: `/workspace/docs/plan_YYYYMMDD_<suffix>/<plan.md または 30_requirement.md + 40_specification.md>`
- 依存ゲート: `<依存元カードID> が カード done（独立承認）かつ 本流統合済み（sys_jj_log / sys_jj_diff で本流履歴に changeId / 確定 commitId が入っていることを機械確認）になってから本カードを ready 昇格すること（parentTaskId をゲートにしない。未確認時は放置せず blocked / needs_input へエスカレーション）`
- 変更対象範囲: `/workspace/...`（範囲外編集禁止）
- `Kind: wp` 完了時出力: `/workspace/docs/plan_YYYYMMDD_<suffix>/progress/<cardId>.md`（`90_status.md` 本体は編集禁止）
- `Kind: acceptance` 完了時状態: 全対象 REQ が `pass`（または承認済み `EX`）でも隔離 WS 内では `state: accepting`（本流統合待ち・対象 `changeId` リスト明記、`plan_index.md` の `completed` は `—` のまま）に留め、本流統合確定後に `state: done`＋`completed` を閉じる

## 受入条件（AC）
1) <対象 REQ の確認可能な受入条件と証跡区分 E1〜EX>
2) 自己確認コマンド: `<単一バイナリ + 引数配列>`（未実行時は理由を receipt の `evidenceStatus` に明記）
3) `sys_jj_diff` が非 empty かつ範囲外変更がないこと
```

※ `Kind: acceptance` カードの `assigneePersonaId` は、**全 WP 実装者および `plan` 著者と別人** を指定し、実装系 hook を積まないこと。

---

## 3. `Kind: replan` 用 `RP-xxx` 記録テンプレート

Full は `50_review_notes.md`、Light は `plan.md` の Notes / Amend 履歴へ記録します（上流 `replan_and_rollback.md` §3 互換）。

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
再開条件: 本 replan カードが カード done（独立承認）かつ 本流統合済み（sys_jj_log で機械確認）となった後、差分修正 WP カードを ready 昇格すること（未統合時はゲートを閉じず blocked / needs_input へエスカレーション）
```

---

## 4. レビュー `fail` 二次ループ：修正カード必須テンプレート

一次ループ（同一カードの `review → in_progress` 差し戻し、`maxReworks` 上限内）で解消できない場合、次の判断基準に従って **二次修正カード** を起票します。

### 一次 → 二次への切り替え判断基準（1 つでも該当で二次へ）
- 同一カードの差し戻しが `maxReworks` 上限に到達、または同一原因の修正に 2 回連続失敗した
- スコープ・仕様・設計（`REQ-xx` / `D-xxx` / 共有 IF / WP 分割 / `exec_policy`）の見直しが必要（→ `Kind: replan`）
- 元カードが既に **カード `done` かつ 本流統合済み** で、`Kind: acceptance` や後続 WP で不具合・不足が見つかった（→ 後続修正 `Kind: wp`、仕様変更ありなら `Kind: replan` → 修正 `Kind: wp`）
- 独立性・専門性の観点から別ペルソナまたは別カード分離が必要

### 二次修正カード起票テンプレート（`backlog` で作成→依存元のカード `done` かつ 本流統合済み確認後に `ready`）

```markdown
Plan: /workspace/docs/plan_YYYYMMDD_<suffix> | Kind: <replan|wp> | REQ-xx | WP-x-fix (または WP-all) | [D-xxx]
Read skills: ao-dev-kanban

## 元カード参照・発端（必須）
- 元カード ID: `<originCardId>`（担当: `<originAssignee>`, レビュアー: `<originReviewer>`）
- 切り替え理由: <maxReworks到達 / 2回連続失敗 / スコープ・設計変更 / 元カードの本流統合後のacceptance fail>
- 失敗根拠・所見参照: `<RV-xxx / Acceptance fail 要約と /workspace/...:"anchor">`
- 無効化した旧資産: `<古いテスト期待値・旧 pass 判定等、なければなし>`

## 依存ゲート（必須・parentTaskId をゲートにしない）
- ゲート条件: **元カード `<originCardId>`（および先行 `Kind: replan` がある場合はそのカード）が カード `done`（独立承認）かつ 本流統合済み（`sys_jj_log` / `sys_jj_diff` で本流履歴に `changeId` / 確定 `commitId` が入っていることを機械確認）になるまで本カードを `ready` に昇格させない**（起票時は `autoStart: false` で `backlog` 保存。未統合時は放置せず `blocked` / `needs_input` へエスカレーション）。

## 修正内容・受入条件
1) <維持する条件と今回の修正スコープ>
2) <再確認するコマンド・証跡区分 E1〜EX（ゴール・受入条件を緩めない）>
3) 完了成果物:
   - `Kind: replan` の場合: `RP-xxx` 記録＋計画文書改訂＋`90_status.md` 例外コンパイル（影響 REQ を `unverified` 戻し）
   - `Kind: wp`（後続修正）の場合: 実装・テスト修正＋`/workspace/docs/plan_.../progress/<newCardId>.md` 作成（`90_status.md` 本体は触らない）
```
