# ao-dev-kanban — receipt 9 項目・`90_status.md` 2 回コンパイル・`plan_index.md` テンプレート集

本書は `Kind: wp` が出力する 1 カード 1 ファイルの **receipt** と、`Kind: plan`（第 1 回）・`Kind: acceptance`（第 2 回）・`Kind: replan`（例外）が更新する **`90_status.md` / `plan_index.md`** の標準テンプレートです。出力書式は上流 `ao-dev-*`（2026-12-15 版）と完全互換です。

---

## 1. WP 完了 receipt テンプレート（9 項目必須）

- **保存先**: `/workspace/docs/plan_YYYYMMDD_<suffix>/progress/<cardId>.md`（1 カード 1 ファイル）
- **鉄則**:
  - `Kind: wp` は **`90_status.md` 本体を一切編集しない**。
  - `changeId` には `sys_jj_status` の **不変な `change_id`** を記録する（統合・rebase で変わる `commitId` を書かず、自己参照矛盾を防ぐ）。確定 `commitId` との照合は `Kind: acceptance` が `sys_jj_log` で行う。
  - `implementerState` は **実装者の自己申告** であり、`Acceptance: pass`（受け入れ合格）を意味しない。
  - `evidenceStatus` は実施した証跡区分（`E1`〜`E3`/`E4`/`EX`）に加え、**未実行の確認があれば「未実行（理由）」を明示** する（伏せない）。
  - 差し戻し（一次ループ）で再修正した場合は、同一 `<cardId>.md` を最新内容と最新 `recordedAtUtc` で更新し、`notes` にデバッグ 4 行証跡を追記する。
  - `progress/` 配下の receipt は **`Kind: acceptance` 完了後も一次生証跡として削除せず保持** する。

```markdown
# Progress Receipt: <cardId>

- **cardId / wp / reqs / designIds**: `<cardId>` / `WP-1` / `REQ-01, REQ-02` / `[D-001], [D-002]`
- **assignee / reviewer**: `<assigneePersonaId>` / `<reviewerPersonaId>`
- **changeId**: `<sys_jj_status の change_id（commitId は書かない）>`
- **implementerState**: `implemented`（自己申告: `todo` / `in_progress` / `implemented` / `blocked`）
- **evidenceStatus**: `E1: 実施済み`, `E3: 実施済み`, `E2: 未実行（理由: ...）`
- **evidence**:
  - `E1`: `dart test packages/...` -> `exitCode=0`（N passed, 0 failed）
  - `E3`: `/workspace/...:"<検索アンカー>"`
  - 引き渡す再現コマンド: `dart test packages/...`
- **changedFiles**:
  - `/workspace/...`
  - `/workspace/docs/plan_YYYYMMDD_<suffix>/progress/<cardId>.md`
- **notes**:
  - 依存元 WP: `<依存元WP / cardId（なければ Kind: plan 卒業カード）>`
  - デバッグ 4 行証跡（修正ループ時のみ）: 症状=... / 仮説=... / 修正=... / 確認=...
  - 残件・制約・未検証事項: `<なければ「なし」>`
- **recordedAtUtc**: `YYYY-MM-DDTHH:MM:SSZ`
```

---

## 2. `90_status.md` コンパイル原則（2 回＋例外 1 回）

| タイミング | 実行 `Kind` | 更新内容 | 禁止事項 |
| --- | --- | --- | --- |
| **第 1 回コンパイル** | `Kind: plan` | `state: ready` で初期化。**ライブ進捗ポインタ行**（`progress/` 参照）、全 REQ 初期表（`Implementer state: todo`, `Acceptance: unverified`）、累積上限（`REQ=3, RP=2`）を記載し、`plan_index.md` へ登録 | `Acceptance` を `pass` にしない |
| **WP 進行中** | `Kind: wp` | **本体は触らない**（`progress/<cardId>.md` のみ作成・更新） | `90_status.md` 編集、`Acceptance` 記入 |
| **第 2 回コンパイル** | `Kind: acceptance` | **`done` 統合済み receipt のみ回収**、`changeId`⇄`jj log` 確定 `commitId` 照合、実行順・依存元 WP を履歴節へ転記、独立 `Acceptance` 判定記入、全 REQ 達成時に `state: done`＋`plan_index.md` 同期 | 未統合・破棄カードの receipt 回収、自己確認の流用、`progress/` 削除 |
| **例外コンパイル** | `Kind: replan` | `RP-xxx` 記録、採用計画版（`r1 → r2`）更新、影響 REQ の `Acceptance: unverified` 戻し（旧判定は履歴保持）のみ | 旧履歴消去、ID 再利用、未検証 REQ の `pass` 維持 |

---

## 3. `90_status.md` テンプレート（第 1 回初期化 → 第 2 回最終コンパイル）

### 3.1 第 1 回コンパイル時（`Kind: plan` 初期化例）

```markdown
tier: Light # または Full
state: ready
worklog: disabled
env_manifest: /workspace/docs/plan_YYYYMMDD_<suffix>/env_manifest.md
mode: normal

## ライブ進捗ポインタ
- WP 進行中の一次生証跡（1 カード 1 ファイル）: `/workspace/docs/plan_YYYYMMDD_<suffix>/progress/<cardId>.md`
- ※ WP 実装カードは `90_status.md` 本体を編集せず、上記 `progress/` 配下に receipt を記録する。本体への集約は `Kind: acceptance`（および例外として `Kind: replan` の `RP-xxx` 反映）のみが行う。

## 現在の進行
- 現在の工程 / 担当: plan / `<planAssigneePersonaId>`（review: `<planReviewerPersonaId>`）
- 工程の結果: ready（卒業カード `done` 統合後に WP-1 から順に `ready` 昇格）
- 採用計画版: r1 (change=<planChangeId>, commit=<planCommitId>, op=<opId>) / 改訂案: なし / 再計画要求: なし
- おまかせ合意: なし（合意時は「選択肢 → 採用 → 理由 → 残る制約」を記載）
- 反復累積カウント: REQ差し戻し上限=3（全REQ: 0/3）, ゴール全体RP上限=2（0/2）
- 現在の作業 / 次の作業: 計画策定完了 / WP-1 の `ready` 昇格と実装着手
- 保留理由 / 再開条件: なし

## WP 実行順・統合記録（`Kind: acceptance` が `done` 済み receipt からコンパイル）
| 実行順 | WP | Card ID | 依存元 WP | 担当 / レビュー | Receipt `changeId` | `jj log` 確定 `commitId` | 状況 | Receipt 参照 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | WP-1 | (未起票/backlog) | plan | - / - | - | - | todo | `progress/<cardId>.md` |

## REQの実装・受け入れ
| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| REQ-01 | <要約> | D-001 | 今回実装 | `dart test ...` | E1 | WP-1 | todo | - | unverified |

## 復元用履歴
- H-01: 対象=plan(r1) / カード=`<planCardId>` / 対象版=change=`<...>`, commit=`<...>`, op=`<...>` / 結果・証跡=独立レビュー承認済み（`RV-xxx` 解消） / 引き渡し=卒業カード `done` 統合後に WP-1 を `ready` 昇格
```

### 3.2 第 2 回コンパイル時（`Kind: acceptance` 更新ルール）

`Kind: acceptance` は上記 `90_status.md` を以下のルールで一括更新します。

1. **`done` 統合済み receipt のみ回収**: カンバン上で `done` かつ現行履歴（`sys_jj_log`）に統合済みのカードに紐づく `progress/<cardId>.md` のみを対象にする。破棄・未統合カードの receipt は取り込まない（必要なら履歴節に「未統合のため除外: `<cardId>`」と注記）。
2. **`changeId` ⇄ 確定 `commitId` 照合**: 各 receipt の `changeId` を `sys_jj_log` で照合し、確定 `commitId`（統合/スカッシュ後は統合コミットの `commitId` と元 `changeId` の対応）を「WP 実行順・統合記録」表と「復元用履歴」へ転記する。
3. **実行順・依存元 WP の転記**: 実際の統合順と依存元 WP を表・履歴へ確定記録する。
4. **独立 `Acceptance` 列の記入（`Kind: acceptance` のみ権限あり）**:
   - `pass`: 対象 `commitId` に対し独立検証（`E1` 自前再実行 / `E2` 観測 / `E3` 実内容確認 / `E4` 合意基準判定）で合格を確認。
   - `pass (EX承認: 理由=... / 代替=... / 承認者=...)`: **理由＋代替確認＋残るリスク＋承認者** が揃った承認済み `EX` のみ受理。承認未了は `human-pending`、代替不足は `unverified`。
   - `fail` / `unverified` / `human-pending`: 不足や不一致がある場合は `state: done` にせず、再現手順・根拠アンカー・次に必要なアクション（一次差し戻しまたは二次修正カード起票）を記載する。
5. **全体完了時**: 全対象 REQ が `pass`（または承認済み `EX`）に揃ったら `state: done` に更新し、`/workspace/docs/plan_index.md` を同期する（`progress/` 配下のファイルは削除しない）。

---

## 4. `/workspace/docs/plan_index.md` 同期フォーマット

上流 `documents_and_90.md` §1 と完全互換の 6 列テーブルを維持します。

```markdown
| plan | tier | summary | state | completed | notes |
| --- | --- | --- | --- | --- | --- |
| `plan_YYYYMMDD_<suffix>` | Light | <要約> | ready | — | 計画版 `r1` `ready`（`Kind: plan` カード `<planCardId>`）。進捗は `docs/plan_YYYYMMDD_<suffix>/progress/` と `90_status.md` を参照 |
```

- `Kind: acceptance` で全対象 REQ が `pass`（または承認済み `EX`）となり `90_status.md` を `state: done` へ更新した時点でのみ、`state` を `done`、`completed` を `YYYY-MM-DD` へ更新する（それ以外の状態では `completed` は `—`）。
