# ao-dev-kanban — receipt 9 項目・`90_status.md` 2 回コンパイル・`plan_index.md` テンプレート集

本書は `Kind: wp` が出力する 1 カード 1 ファイルの **receipt** と、`Kind: plan`（第 1 回）・`Kind: acceptance`（第 2 回集約：`state: accepting`）→ `PlanStatusMainlineFinalizer`（本流自動確定：`state: done`）・`Kind: replan`（例外）が更新する **`90_status.md` / `plan_index.md`** の標準テンプレートです。出力書式および `state` 語彙は上流 `ao-dev-*`（2026-12-15 版）と完全互換です。

> **完成版ライフサイクル（自動統合・自動クローズ・任意一括 `squash`）**:
> - `Kind: plan` が先頭メタデータ `state: ready`（ハイフン無し）で `90_status.md` を初期化します。
> - `Kind: wp` 進行中は `90_status.md` 本体を編集せず、`progress/<cardId>.md`（9 項目）のみを更新します。
> - `Kind: acceptance` カード内では独立検証後に `90_status.md` を **`state: accepting`**（統合状態=`待ち`・対象 `changeId` リスト）へ更新して `done` 提出します。
> - `acceptance` カードの本流マージ直後に `PlanStatusMainlineFinalizer` が決定論的に前提を検証し、本流上で **`state: done`**・`## 本流統合状態` 6 項目・`docs/plan_index.md`（`state: done`, `completed: YYYY-MM-DD`）を専用コミットで自動確定し、完了済み `ws-card-*` を自動回収します。
> - 任意で人間承認（`ApprovalGate`）付きのプラン一括 `squash` 操作を実行すると、プラン全体を 1 コミットへ圧縮し、`squashedChangeId` を本流統合状態へ記録できます。

---

## 1. WP 完了 receipt テンプレート（9 項目必須）

- **保存先**: `/workspace/docs/plan_YYYYMMDD_<suffix>/progress/<cardId>.md`（1 カード 1 ファイル）
- **鉄則**:
  - `Kind: wp` は **`90_status.md` 本体を一切編集しない**。
  - `changeId` には `sys_jj_status` の **不変な `change_id`** を記録する（本流統合・rebase で変わる `commitId` を書かず、自己参照矛盾を防ぐ）。確定 `commitId` との照合は `Kind: acceptance` が `sys_jj_log` で行う。
  - `implementerState` は **実装者の自己申告** であり、`Acceptance: pass`（受け入れ合格）を意味しない。
  - `evidenceStatus` は実施した証跡区分（`E1`〜`E3`/`E4`/`EX`）に加え、**未実行の確認があれば「未実行（理由）」を明示** する（伏せない）。
  - 差し戻し（一次ループ）で再修正した場合は、同一 `<cardId>.md` を最新内容と最新 `recordedAtUtc` で更新し、`notes` にデバッグ 4 行証跡を追記する。
  - `progress/` 配下の receipt は **`Kind: acceptance` および `PlanStatusMainlineFinalizer` 確定後も一次生証跡として削除せず保持** する。

```markdown
# Progress Receipt: <cardId>

- **cardId / wp / reqs / designIds**: `<cardId>` / `WP-1` / `REQ-01, REQ-02` / `[D-001], [D-002]`
- **assignee / reviewer**: `<assigneePersonaId>` / `<reviewerPersonaId>`
- **changeId**: `<sys_jj_status の change_id（commitId は書かない）>`
- **implementerState**: `implemented`（自己申告: `todo` / `in_progress` / `implemented` / `blocked`）
- **evidenceStatus**: `E1: 実施済み`, `E3: 実施済み`, `E2: 未実行（理由: ...）`
- **evidence**:
  - `E1`: `<テストコマンド>` -> `exitCode=0`（N passed, 0 failed）
  - `E3`: `/workspace/...:"<検索アンカー>"`
  - 引き渡す再現コマンド: `<テストコマンド>`
- **changedFiles**:
  - `/workspace/...`
  - `/workspace/docs/plan_YYYYMMDD_<suffix>/progress/<cardId>.md`
- **notes**:
  - 依存元 WP: `<依存元WP / cardId（なければ Kind: plan 卒業カード）>`
  - cleanup 確認: `<.planworks/・一時バイナリ・検証用一時マニフェスト等の残存なし（または対象なし）>`
  - デバッグ 4 行証跡（修正ループ時のみ）: 症状=... / 仮説=... / 修正=... / 確認=...
  - 残件・制約・未検証事項（`reviewer` 省略直遷移時は承認者・ゴール変更有無も記載）: `<なければ「なし」>`
- **recordedAtUtc**: `YYYY-MM-DDTHH:MM:SSZ`
```

---

## 2. `90_status.md` コンパイル原則（2 回＋自動本流確定＋例外 1 回）

`state` 語彙は上流互換とし、先頭メタデータは **ハイフン無しの正規行**（`state: ready` → `state: accepting` → `state: done`、中止時は `state: abandoned`）を使用します。

| タイミング | 実行 `Kind` / 担当 | 更新内容 | 禁止事項 |
| --- | --- | --- | --- |
| **第 1 回コンパイル** | `Kind: plan` | `state: ready` で初期化。**ライブ進捗ポインタ行**（`progress/` 参照）、**`## 本流統合状態` 6 項目**（初期値: `未統合`）、全 REQ 初期表（`ID` 列ヘッダ、`Implementer state: todo`, `Acceptance: unverified`）、累積上限（`REQ=3, RP=2`）、おまかせ合意記録（該当する場合）を記載し、`plan_index.md` へ登録（`completed: —`） | `Acceptance` を `pass` にしない |
| **WP 進行中** | `Kind: wp` | **本体は触らない**（`progress/<cardId>.md` のみ作成・更新） | `90_status.md` 編集、`Acceptance` 記入 |
| **第 2 回コンパイル（集約段階）** | `Kind: acceptance` | **カード `done` かつ 本流統合済み receipt のみ回収**、`changeId`⇄`jj log` 確定 `commitId` 照合、`env_manifest.md`（§2・§3・§5・§6）最終更新、実行順・依存元 WP を履歴節へ転記、独立 `Acceptance` 判定記入（二次再判定での無影響 REQ 保持は旧判定参照＋保持理由明記）。全対象 REQ 達成時は **`state: accepting`**（統合状態=`待ち`・対象 `changeId` リスト明記、`plan_index.md` の `completed` は `—` のまま）へ更新して `review -> done` 提出（`reviewer` は `sys_jj_diff` で製品コード無改変を必須確認） | 未統合・破棄カードの receipt 回収、自己確認の流用、製品コード・テスト改変、`progress/` 削除、**カード内での `state: done` / `completed` 手動記入** |
| **第 2 回コンパイル（最終クローズ）** | `PlanStatusMainlineFinalizer`（決定論的自動処理） | `Kind: acceptance` の `BoardMainlineIntegrator` 本流マージ直後に自動発火し、全対象 `changeId` 本流到達・全 `今回実装` REQ `pass`・無競合を機械検証後、本流上で **`state: done`**・`## 本流統合状態` 6 項目（`統合済み`・確定 `commitId`・`BoardMainlineIntegrator (jj new + PlanStatusMainlineFinalizer)`・`system:auto_integrator`・検証結果）・`docs/plan_index.md`（`state: done`, `completed: YYYY-MM-DD`）を専用コミットで確定（失敗時は無改変で `done -> needs_input`） | 検証未達状態での途中書き換え、`progress/*.md` 削除 |
| **任意: プラン一括 Squash** | プラン一括 Squash（人間 `ApprovalGate` 承認付き） | 安全範囲検査＋人間承認後、プラン所属コミット群を 1 コミットへ圧縮し、`確定 commitId` を `change_id:<squashedChangeId>`、`統合手段` を `Plan Squash (1確定コミット圧縮: squashedChangeId=<squashedChangeId>)` へ更新 | 無関係コミット混在範囲の強制圧縮、`ApprovalGate` バイパス |
| **例外コンパイル** | `Kind: replan` | `RP-xxx`（または検証手段差し替え）記録、採用計画版（`r1 → r2`）更新、WP 実行順テーブル（保持・差分修正・追加・取り下げ）同期、反復累積カウント（`REQ` / `RP`）更新、影響 REQ の `Acceptance: unverified` 戻し（旧判定は履歴保持）、`docs/plan_index.md` の `notes` 同期 | 旧履歴消去、ID 再利用、未検証 REQ の `pass` 維持、累積上限超過の自動再計画 |
| **中止クローズ** | 利用者合意による中止担当カード | 未着手カードを停止整理したうえで、`90_status.md` と `docs/plan_index.md` を **`state: abandoned`**（`completed: —`、中止理由・残存カード停止結果を明記）へ更新 | `progress/` や既存履歴の消去、`completed` への日付記入 |

---

## 3. `90_status.md` テンプレート（第 1 回初期化 → 第 2 回集約 → Finalizer 自動確定）

### 3.1 第 1 回コンパイル時（`Kind: plan` 初期化例）

```markdown
tier: Light # または Full
state: ready
worklog: disabled
env_manifest: /workspace/docs/plan_YYYYMMDD_<suffix>/env_manifest.md
mode: normal

## ライブ進捗ポインタ
- WP 進行中の一次生証跡（1 カード 1 ファイル）: `/workspace/docs/plan_YYYYMMDD_<suffix>/progress/<cardId>.md`
- ※ WP 実装カードは `90_status.md` 本体を編集せず、上記 `progress/` 配下に receipt を記録する。本体への集約は `Kind: acceptance`（および例外として `Kind: replan` の `RP-xxx` 反映）のみが行い、最終 `state: done` は本流マージ直後の `PlanStatusMainlineFinalizer` が自動確定する。

## 現在の進行
- 現在の工程 / 担当: plan / `<planAssigneePersonaId>`（review: `<planReviewerPersonaId>`）
- 工程の結果: ready（`Kind: plan` 本流統合完了後、依存する WP カードが `dependsOnCardIds` により自動 `ready` 昇格）
- 採用計画版: r1 (change=<planChangeId>, commit=<planCommitId>, op=<opId>) / 改訂案: なし / 再計画要求: なし
- おまかせ合意: なし（合意時は「選択肢 → 採用 → 理由 → 残る制約」を記載）
- 受け入れ時の人間確認要否: `<要 / 不要（かき捨て調査・自律完結等） / acceptance 時に確認>`
- 反復累積カウント: REQ差し戻し上限=3（全REQ: 0/3 ※二次修正 Repeat を累積加算）, ゴール全体RP上限=2（0/2）
- 現在の作業 / 次の作業: 計画策定完了 / 本流統合完了後、依存する WP カードへ自動引き渡し
- 保留理由 / 再開条件: なし

## 本流統合状態（6 項目必須・`state: accepting` → `state: done` の確定記録）
- **統合状態**: `未統合`
- **対象 `changeId`**: `-`
- **確定 `commitId`**: `-`
- **統合手段**: `-`
- **統合者**: `-`
- **統合後検証結果**: `-`

## WP 実行順・統合記録（`Kind: acceptance` がカード `done` かつ 本流統合済み receipt からコンパイル。`blocked` / `paused` / 取り下げ・削除済みカードの状態遷移も記録）
| 実行順 | WP | Card ID | 依存元 (`dependsOnCardIds`) | 担当 / レビュー | Receipt `changeId` | `jj log` 確定 `commitId` | 状況 | Receipt 参照 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | WP-1 | `<wp1CardId>` | `["<planCardId>"]` | - / - | - | - | todo | `progress/<wp1CardId>.md` |

## REQの実装・受け入れ
| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| REQ-01 | <要約> | D-001 | 今回実装 | `<テストコマンド>` | E1 | WP-1 | todo | - | unverified |

## クローズ前チェックリスト（`Kind: acceptance` / 例外直遷移時に確認）
- [ ] 未実行・未検証項目を `pass` にしていない（削除検証は削除前存在確認 → 削除後 `ENOENT` / 一覧照合で実測）
- [ ] 人間確認の要否を確認済み（不要な場合は合意根拠と残リスクを記録、必要な場合は承認済み）
- [ ] 一時生成物（`.planworks/`、一時バイナリ・ビルド成果物、検証用一時マニフェスト等）の cleanup 完了
- [ ] `blocked` / `paused` / 取り下げ・削除済みカードの状態遷移と処置結果を履歴へ記録済み
- [ ] ゴール変更の承認、および `reviewer` 省略での `done` 直遷移（該当する場合）の承認者・未検証事項・残リスクを記録済み

## 復元用履歴
- H-01: 対象=plan(r1) / カード=`<planCardId>` / 対象版=change=`<...>`, commit=`<...>`, op=`<...>` / 結果・証跡=独立レビュー承認済み（`RV-xxx` 解消） / 引き渡し=本流統合完了後に後続 WP が自動 `ready` 昇格
```

### 3.2 第 2 回コンパイル時（`Kind: acceptance` 集約 → `PlanStatusMainlineFinalizer` 自動確定書式）

1. **カード `done` かつ 本流統合済み receipt のみ回収**: `progress/<cardId>.md` を回収し、各 receipt の `changeId` を `sys_jj_log` で照合して本流確定 `commitId`・実行順・依存元を「WP 実行順・統合記録」と「復元用履歴」へ転記します。
2. **独立 `Acceptance` 列の記入（`Kind: acceptance` のみ権限あり）**:
   - `pass`: 対象 `commitId` に対し独立検証（`E1` 自前再実行 / `E2` 観測 / `E3` 実内容確認 / `E4` 合意基準判定）で合格を確認。
   - `pass (前回保持: commit=<oldCommitId>, 理由=...)`: 二次修正後の再受け入れ（`Repeat: 1/3` 以降）において、`sys_jj_diff` と依存関係から前提・対象・依存へ一切影響がないと確認できた REQ のみ、旧判定参照と保持理由を明記して引き継ぐ（今回再実行したかのように偽装しない。影響がある・不明な REQ は必ず独立再検証する）。
   - `pass (EX承認: 理由=... / 代替=... / 残リスク=... / 承認者=...)`: **理由＋代替確認＋残るリスク＋承認者** が揃った承認済み `EX` のみ受理（かき捨て調査等で「人間確認不要」と合意された場合も、合意根拠・実施範囲・残リスクを明記してこの形式でクローズ可能）。人間確認「要」で承認未了は `human-pending`、代替不足は `unverified`。
   - `fail` / `unverified` / `human-pending`: 不足や不一致がある場合は完了提出せず、累積上限ゲート（REQ 3 回 / RP 2 回）を確認のうえ差し戻しまたは二次修正カードを起票する（上限到達時は人間判断へ停止）。なお、人間判断により `reviewer` 省略で `done` へ直遷移した場合も、承認者・ゴール変更の有無と承認内容・未検証事項・残リスクを復元用履歴（および該当 REQ の `EX承認` 欄）へ必ず記録する。
3. **第 1 段階（`Kind: acceptance` カード内で提出する書式）**:
   - 先頭 `state` 行を **`state: accepting`** に更新します（`docs/plan_index.md` は `state: accepting` / `completed: —`）。
   - `## 本流統合状態` を以下のように更新して `review -> done` へ提出します（`progress/` は削除しない）：
     ```markdown
     ## 本流統合状態（6 項目必須・state: accepting → state: done の確定記録）
     - **統合状態**: `待ち`
     - **対象 `changeId`**: `<カンマ区切り changeId 一覧（本 acceptance カード自身を含む）>`
     - **確定 `commitId`**: `-`
     - **統合手段**: `-`
     - **統合者**: `-`
     - **統合後検証結果**: `-`
     ```
4. **第 2 段階（`PlanStatusMainlineFinalizer` 自動確定書式 — 本流マージ直後にシステムが書き込む正規出力）**:
   - `PlanStatusMainlineFinalizer` は先頭 `state: accepting` を **`state: done`** に更新し、`## 本流統合状態` の 6 項目を以下の正規書式で確定し、`docs/plan_index.md` を `done`・`YYYY-MM-DD` へ更新します：
     ```markdown
     - **統合状態**: `統合済み`
     - **対象 `changeId`**: `<カンマ区切り changeId 一覧>`
     - **確定 `commitId`**: `<確定 40 文字 commitId（一括 Squash 後は change_id:<squashedChangeId>）>`
     - **統合手段**: `BoardMainlineIntegrator (jj new + PlanStatusMainlineFinalizer)`
     - **統合者**: `system:auto_integrator`
     - **統合後検証結果**: `全対象changeId本流到達: OK / 全今回実装REQ pass: OK / hasConflicts=false: OK`
     ```
   - 任意でプラン一括 `squash` を実行した場合、システムは SHA-1 自己参照矛盾を防ぐため上記 2 行を以下の書式へ自動更新します（確定 40 文字 `squashedCommitId` はカード `discussionLog` の `plan_squashed` に記録）：
     ```markdown
     - **確定 `commitId`**: `change_id:<squashedChangeId>`（確定 40 文字 `commitId` はカード討論ログ `plan_squashed` を参照）
     - **統合手段**: `Plan Squash (1確定コミット圧縮: squashedChangeId=<squashedChangeId>)`
     ```

---

## 4. `/workspace/docs/plan_index.md` 同期フォーマット

上流 `documents_and_90.md` §1 と完全互換の 6 列テーブルを維持します。

```markdown
| plan | tier | summary | state | completed | notes |
| --- | --- | --- | --- | --- | --- |
| `plan_YYYYMMDD_<suffix>` | Light | <要約> | ready | — | 計画版 `r1` `ready`（`Kind: plan` カード `<planCardId>`）。進捗は `docs/plan_YYYYMMDD_<suffix>/progress/` と `90_status.md` を参照 |
```

- `Kind: replan` 改訂時は、`state` は `ready` のまま `notes` に新採用計画版（例: `r2` / `RP-001`）を同期します。
- `Kind: acceptance` カード内で全対象 REQ が `pass`（または承認済み `EX`）に揃った段階では、`90_status.md` と合わせて `state` は **`accepting`**、`completed` は **`—`** のまま未記入とします。
- **`Kind: acceptance` の `done` 承認・本流マージ直後に、`PlanStatusMainlineFinalizer` が本流上で `90_status.md` を `state: done` へ閉じると同時に、`docs/plan_index.md` の該当行も `state: done`・`completed: YYYY-MM-DD` へ自動更新します**（それ以外の状態では `completed` は常に `—`）。
- 利用者合意によりプランを中止した場合は、`90_status.md` と合わせて `state: abandoned`・`completed: —` とし、`notes` に中止理由と未着手カード停止結果を記録します。
