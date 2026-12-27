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

### 各文書の役割・構成定義（作成および改訂時の正本基準）

- **Light `plan.md`（5 節構成）**:
  1) 目的・代表操作・成功結果、2) 範囲・対象外、3) 要求表（`REQ-xx`）と検証範囲、4) 設計（安定 ID `D-001: <項目名>`、失敗時・状態失効後の振る舞い）と WP 表、5) Notes / Review（`RV-xxx` 所見と採否）/ Amend（`RP-xxx` 改訂）履歴。
- **Full 各文書の責務**:
  - `10_claim.md`: 当初の要望・背景・対象者・初期仮説・不確実性（分類 A/B）。
  - `20_app_requirement.md`: 利用場面・代表入力と操作・成功結果・対象環境・範囲と非目標。
  - `30_requirement.md`: 達成条件の正本。機能要求表（`REQ-xx`）、非機能/制約（なければ「追加要求なし」）、検証範囲・対象外・`EX` 条件。
  - `40_specification.md`（約 15KB 超は `42_spec_*.md` へ分割可）: 実装方針・採用理由、構造・IF・状態遷移、優先順位規則と副作用許容境界（一箇所で定義）、失敗時・状態失効後の振る舞い、安定 ID `D-001: <項目名>`（参照は `[D-001]`）、具体的確認手順。**※ `Kind: wp`（特に並列 WP）からの直接編集は禁止（仕様変更は `Kind: replan` で実施）。**
  - `41_work_packages.md`（複数 WP 時）: WP 分割・依存（`dependsOnCardIds`）・変更範囲・自己確認コマンド・完了条件（先頭 WP での外部 FW 規約 `E3` 実読とビルド/生成物方針確定、調査 WP、および完了前のルート `README.md` / 現行文書 / `cheatsheet` 更新 WP 要否を含む。設計規則は `[D-xxx]` 参照とし重複再定義しない）。
  - `50_review_notes.md`: 計画レビュー所見（`RV-xxx`: `Critical / Must-fix / Suggest`）と修正結果・見送り理由、再計画記録（`RP-xxx`）、方針転換履歴。
  - `60_review_packet.md`: 利用者向け要約（変更点、範囲・制約、推奨案と代案を含む判断事項、未確認と影響、正本パス）。`Kind: plan` 確定時および `Kind: replan` 改訂時に最新内容へ同期する。
- **調査・一時試作・`/workspace/docs/cheatsheet/` 契約**:
  - 最小試作（API Smoke）は `/workspace/.planworks/` 配下に限定し、製品ツリーへ混入させず確認後に削除・破棄する。
  - 再利用価値のある知見は `/workspace/docs/cheatsheet/`（`index.md`, `link.md`, `<topic>.md`）へ「外部一次資料の事実（出典・版・確認日）」「ローカル実測結果（コマンド・期待と実際）」「利用/失敗条件・再確認トリガー」「未確認事項」を区別して記録する（秘密値は書かず環境変数名・設定キー名のみ記載）。
  - 後続へ残す **調査 WP** を切る場合は「問い・観測対象・成功/不成立条件・後続 WP 開始条件・代替案」を WP に明記する。

### 要求表（Light `plan.md` §3 / Full `30_requirement.md`）

```markdown
| ID | 要求・根拠 | 受け入れ条件 | 確認方法 | 証跡区分 | 状態 |
| --- | --- | --- | --- | --- | --- |
| REQ-01 | <要求と依頼/既存仕様根拠> | <観測可能な達成条件> | `<単一バイナリ + 引数配列>` または観測手順 | E1 / E2 / E3 / E4 / EX | 今回実装 |
```

- `状態` は `今回実装` / `後続移管` / `対象外` のいずれかで確定させ、`ready` 時点で `未確定` を残さない。
- AC は原則としてエージェントが `sys_exec` / `sys_read_lines` / 自動テスト等で自律検証できる `E1`〜`E3` で設計し、**ユーザーの明示指定なしに人間確認が必須な AC を設けない**。ユーザー明示指定により実機確認（`E2` / `E4` / 人間確認）を含む場合のみ、操作手順と証跡の粒度（取得するログ・画面・出力形式等）まで起票・計画時に具体化する。削除を伴う AC は **「削除前の存在確認 → 削除後の `ENOENT` / 一覧照合」** の 2 段階確認を明記する。
- 設計規則は一意不変の安定 ID（行頭 `D-001: <項目名>`、本文参照 `[D-001]`）で一箇所に定義し、WP 側では重複再定義しない。

### 仕様書内の「実測済み事実（`VERIFIED`）vs 契約標本（`UNVERIFIED`）」分離枠

仕様書（`40_specification.md` / `plan.md`）に外部 SDK シグネチャ・CLI 出力・設定書式等の標本を記載する際は、実装 WP が未検証の設計イメージを「環境で実測済みの確定挙動」と誤認しないよう、以下の 2 枠を明示的に分離して記載します：

```markdown
- **[VERIFIED: `<実測コマンド または 参照パス:行 / 出典版>`]**
  - 環境・一次ソースで裏付け済みの事実・シグネチャ・実測出力
- **[UNVERIFIED: 契約標本（`<担当WP>` 実装・テスト時に実測検証）]**
  - 計画時点で設計した目標 IF・想定入出力標本（※ 外部 SDK/ランタイム側の実挙動と乖離があった場合は黙って合わせずエスカレーション）
```

### WP 実行順・`dependsOnCardIds` 依存ゲート表（Light `plan.md` §4 / Full `41_work_packages.md`）

> **依存ゲート原則**: `parentTaskId` は Stacked Changes の VCS 系譜であり実行ゲートではありません。依存順は **`dependsOnCardIds`** で制御し、ランタイムが「依存元カードが `done` かつ 本流統合済み（`Kind: acceptance` は `PlanStatusMainlineFinalizer` 完了まで）」になった瞬間に後続 `backlog` カードを自動 `ready` 昇格＋未着手ルートカードの最新確定本流 `rebase` 追従で起動します。

```markdown
| 実行順 | WP | 対応 REQ / 設計 ID | `dependsOnCardIds`（依存元カード） | 変更対象パス | 自己確認コマンド（allowlist） | 完了条件 |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | WP-1 | REQ-01 / [D-001] | `["<planCardId>"]` | `/workspace/...` | `<テスト＋変更ファイル限定lint/format>` | 先頭基盤確認（外部FW規約 `E3` 実読＋ビルド定義・生成物除外/cleanup方針確定）＋テスト緑＋`progress/<cardId>.md` 作成→`done`→自動本流統合 |
| 2 | WP-2 | REQ-02 / [D-002] | `["<wp1CardId>"]` | `/workspace/...` | `<テスト＋変更ファイル限定lint/format>` | 同上（共有仕様書は編集せず `progress/<cardId>.md` のみ記録） |
| 3 | ACC | 全 REQ | `["<wp1CardId>", "<wp2CardId>"]` | `90_status.md`, `env_manifest.md`, `plan_index.md` | 独立 `E1`〜`EX` 再検証 | 全 REQ `pass`（または承認済み `EX`）→`state: accepting` 提出→`PlanStatusMainlineFinalizer` が本流で `state: done` 自動確定 |
```

- **WP 設計時の必須チェック**: ①先頭 WP（`WP-1`）に外部 FW/SDK のイベント・ライフサイクル規約 `E3` 実読（該当時）とビルドタスク定義・生成物（バイナリ/付随マニフェスト等の VCS 除外・cleanup）方針を含めたか、②ルート `README.md` 等の利用者向け文書更新 WP の要否を判定したか。

### `env_manifest.md` テンプレート（上流 `env_manifest_and_exec.md` 互換）

```markdown
# 環境宣言（Environment Manifest — ao-dev-kanban）

1. **実行環境（自己申告）**: `<OS> / FM Agent OS`、使用モデル `<provider>/<model>`
2. **対象ソース版・成果物（`jj` 正本 — 一次キーは不変の `changeId`）**:
   - 対象リビジョン（提出時点スナップショット）: `changeId=<...>`, `確定ベースcommitId=<...>`, `opId=<...>`（`plan` 確定時に記録、`acceptance` 時に `state: accepting` 提出時点の本流スナップショットへ更新。※ 最終確定 `commitId` は Finalizer が更新する `90_status.md` の `## 本流統合状態` を正とする）
   - 対象範囲: `/workspace/...`
   - 重要ファイル SHA-256（必要時）: `<path>: <sha256>`
3. **テスト資産・fixture**:
   - 対象範囲・件数: `/workspace/.../test/...`（`sys_glob` 実測件数。0 件なら理由を明記。`acceptance` 時に最終件数へ更新・独立照合）
4. **実行・外部調査・自律検証ポリシーおよび人間確認ゲート（カード実行前提）**:
   - `sys_exec` 自動許可コマンド: `<exec_policy で自動許可されたテスト・ビルド・Pre-Review Gate（変更ファイル限定 linter / formatter 検証）コマンド一覧>`
   - `sys_exec` 人間承認が必要な操作: `<あれば記載、なければなし>`（※ シェルラッパー・パイプ・生 `git`/`jj` は使用不可）
   - Web 調査（`web_researcher` / 外部 MCP）: `<可 / 不可 / 条件付き>`（承認経路: `<自動 / 人間承認>`）
   - 実機確認（GUI・ブラウザ・外部環境等）: `<不要（自動テスト・静的検証で代替） / エージェント自律確認 / 人間確認（ユーザー明示指定時のみ）>`
   - 受け入れ時の人間確認要否: `不要（既定・自律完結。ユーザー明示指定がある場合のみ「要」と記載）`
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

すべての `Kind`（`plan` / `wp` / `acceptance` / `replan`）で、カードの **Acceptance Criteria（または Description）先頭 1 行目** に機械可読ヘッダ `Plan: docs/plan_<YYYYMMDD>_<topic> | Kind: <plan|wp|acceptance|replan>` を必ず置き、2 行目に `Read skills: ao-dev-kanban` を配置します（`AoDevCardHeader` パーサにより `/workspace/docs/plan_...` も `docs/plan_...` へ同一正規化されます。二次ループの新規カードには 1 行目末尾に `| Repeat: <n>/<max>` を付与します）。

### 2.1 一括起票と `dependsOnCardIds` 指定例

要件確定後、`kanban_dispatch_card`（またはボードの一括起票操作）で全カードを最初に一括起票できます（**グループチャット議論直後は先走り防止のため全カード `autoStart: false` で起票し、決議反映を確認してから `Kind: plan` を `ready` 遷移** させます）:

- **`Kind: plan` カード**: `dependsOnCardIds: []`、原則 `autoStart: false`（初期 `backlog` → 全員の決議反映確認後に `ready` 遷移して着手。合意確定済みの単独起票のみ初期 `ready` 可）
- **`Kind: wp` カード（並列 WP-1 / WP-2）**: `dependsOnCardIds: ["<planCardId>"]`、`autoStart: false` / 初期状態 `backlog`（`plan` の本流統合完了時に両方とも自動で `ready` 昇格＆最新本流追従起動）
- **`Kind: wp` カード（直列 WP-3）**: `dependsOnCardIds: ["<wp1CardId>", "<wp2CardId>"]`、`autoStart: false` / 初期状態 `backlog`（両方の本流統合完了後に自動昇格）
- **`Kind: acceptance` カード**: `dependsOnCardIds: ["<wp1CardId>", "<wp2CardId>", "<wp3CardId>"]`、`autoStart: false` / 初期状態 `backlog`（全 WP の本流統合完了後に自動昇格）

### 2.2 `Kind: plan` カードテンプレート

```markdown
Plan: docs/plan_YYYYMMDD_<topic> | Kind: plan | REQ-all | WP-all | [D-all]
Read skills: ao-dev-kanban

## 目的・範囲
- 作成先: `/workspace/docs/plan_YYYYMMDD_<topic>/`（Light または Full 構成＋`env_manifest.md`＋`90_status.md`、再利用知見があれば `/workspace/docs/cheatsheet/`）
- 登録先: `/workspace/docs/plan_index.md`（`state: ready`, `completed: —`）
- 制約: ワークスペース系 `sys_spawn` 禁止（外部一次資料調査の無菌 `web_researcher` のみ例外）、製品コード編集禁止（一時試作は `.planworks/` 隔離・完了前破棄）、自己レビュー禁止（別ペルソナ `reviewer` 必須）

## 受入条件（AC）
1) 必須計画文書（仕様標本の `[VERIFIED]` / `[UNVERIFIED]` 分離、先頭 WP の外部 FW 規約 `E3` 実読・ビルド/生成物方針、ルート `README.md` 等文書更新 WP 要否判定を含む）および `90_status.md`（先頭 `state: ready`、反復累積上限 `REQ=3, RP=2`、ライブ進捗ポインタ、本流統合状態 6 項目初期値 `未統合`）が揃っていること
2) 未決 B や `未確定` REQ が 0 件であり、`RV-xxx` 所見と対応・見送り理由が `50_review_notes.md`（Light は `plan.md` Notes）に記録され、Full では `60_review_packet.md` が同期されていること
3) `sys_jj_diff` が非 empty かつ範囲外変更（`.planworks/` 残存等）がないこと
```

### 2.3 `Kind: wp` カードテンプレート（`dependsOnCardIds` 指定例: `["card-wp1"]` 等）

```markdown
Plan: docs/plan_YYYYMMDD_<topic> | Kind: wp | REQ-01, REQ-02 | WP-2 | [D-002]
Read skills: ao-dev-kanban

## 目的・範囲
- 参照正本: `/workspace/docs/plan_YYYYMMDD_<topic>/<plan.md または 30_requirement.md + 40_specification.md + 41_work_packages.md>`
- 実行依存 (`dependsOnCardIds`): `["<先行カードID（例: card-wp1）>"]`（依存元の本流統合完了後に自動 `ready` 昇格＋最新本流ベースへ自動 `rebase` 追従）
- 変更対象範囲: `/workspace/...`（範囲外編集禁止。**`docs/plan_*/` 配下は自カードの `progress/<cardId>.md` のみ編集可とし、`90_status.md` や `40_specification.md` 等の共有計画文書は編集禁止**。計画正本と仕様・確認コマンドのズレが判明した場合は黙って合わせず `sys_report_blocked` でエスカレーション）
- 完了時出力: `/workspace/docs/plan_YYYYMMDD_<topic>/progress/<cardId>.md` に不変の `changeId` を一次キーとして receipt 9 項目を記録（`/workspace` 外の SDK/標準ライブラリ等を `E3` 根拠にした場合は「最小抜粋＋パス/版＋再現結果」を添付。`.planworks/`・一時バイナリ・検証用一時マニフェスト等の一時生成物は完了前に cleanup）

## 受入条件（AC）
1) <対象 REQ の確認可能な受入条件と証跡区分 E1〜EX（実機確認は操作手順・証跡粒度、削除確認は削除前存在確認→削除後 ENOENT/一覧照合を明記）>
   ※ 先頭/基盤 WP（`WP-1`）の場合は「採用外部 FW/SDK のイベント・ライフサイクル規約 `E3` 実読（該当時）」＋「ビルドタスク定義と生成物（バイナリ・付随マニフェスト等の VCS 除外/cleanup）方針確定」を 1 行追加する。
2) Pre-Review Gate 自己確認: `<テストコマンド>` ＋ `<変更ファイル限定の静的解析 / format 検証コマンド（allowlist 登録時）>`（未実行時は理由を receipt の `evidenceStatus` に明記）
3) `sys_jj_diff` が非 empty かつ範囲外変更（共有仕様書・`90_status.md` 編集や一時生成物残存）がないこと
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
1) 全対象 WP の本流統合到達と `hasConflicts: false`、および `progress/*.md` receipt の `changeId`⇄`jj log` 確定 `commitId` 照合・`env_manifest.md`（§2・§3・§5・§6）更新が完了していること
2) 独立再検証（`E1`〜`EX`）で全 `今回実装` REQ が `pass`（または承認済み `EX`。未実行・未検証は `pass` にしない。削除検証は削除前存在確認→削除後 `ENOENT`/一覧照合で実測。二次再受け入れ `acc_rN` 時は、差分ファイルが絡む REQ を `pass (差分再確認: base=<起点commitId>..fix=<確定commitId>, ...)`、無影響 REQ を `pass (前回保持: commit=<oldCommitId>, 理由=...)` と区別して明記）であること
3) 受け入れ時の人間確認ゲートは既定で「不要（自律完結）」として扱うこと（`env_manifest.md` §4 にユーザー明示指定の「要」がある場合のみ人間承認を要求し、未指定時に `sys_request_input` で要否を尋ねたり `human-pending` で停止させたりしない。環境制約で直接確認不能な項目は代替確認結果・残リスク・判定者を明記した `pass (EX承認: ...)` として自律クローズする）
4) クローズ前チェック（隔離 WS と本流 `@` の一時生成物・残物 cleanup、ルート `README.md` 等の要否充足確認、踏んだ地雷の `docs/cheatsheet/`・スキル改善提案への還流）、および `blocked` / `paused` / 取り下げ・削除済みカードの状態遷移・ゴール変更承認（該当時）が `90_status.md` に記録され、`state: accepting`・`## 本流統合状態`（`待ち`＋対象 `changeId` リスト）に更新、`progress/` が保持されていること
5) `reviewer` 確認事項: `sys_jj_diff` の変更ファイルが `docs/plan_*/` と `docs/plan_index.md` のみ（製品コード・テスト等の変更 0 件）であること
```

---

## 3. `Kind: replan` 用 `RP-xxx` 記録テンプレート

Full は `50_review_notes.md`、Light は `plan.md` の Notes / Amend 履歴へ記録します（上流 `replan_and_rollback.md` §3 互換）。先頭ヘッダ `Plan: docs/plan_<YYYYMMDD>_<topic> | Kind: replan | ... | Repeat: <m>/2` を必ず付けて起票します（ゴール不変の検証手段差し替え時は `RP` 上限回数を消費しません）。

```text
RP-001: <見直す論点の短い題名>
依頼元カード / 改訂カード: <originCardId> / <replanCardId>
累積 RP カウント: Repeat <m>/2（ゴール不変の検証手段差し替え時は「RP消費なし（検証手段差し替え）」と明記）
基準版: 採用計画 r1 (change=<planChangeId>, commit=<planCommitId>, op=<opId>) と現在の起点確定 commit=<baseCommitId>
変更・調査対象: <対象 REQ-xx / 設計 D-xxx / WP-x>
維持する条件: <変えない目的・期待結果・既存検証範囲>
理由: <期待と実際の観測結果・RV-xxx / Acceptance fail 根拠アンカー>
保存した成果と無効資産: <保持可能な実装・既存 progress/ receipt / 無効化した旧再現コマンド・旧 Acceptance 判定>
改訂内容と同期文書: <決め直した IF・振る舞い・確認方法 / 同期した 41_work_packages.md・60_review_packet.md・env_manifest.md §6・plan_index.md>
WP 仕分けと盤面整理: <保持 / 差分修正 / 追加 / 取り下げ・置換 の一覧、kanban_board_update による後続 WP・acceptance の dependsOnCardIds 張り替え、不要未着手カードの paused 停止結果>
影響 REQ の扱い: <対象 REQ の Acceptance を unverified へ戻す一覧（旧判定は履歴保持）>
再開条件: 差分修正 WP カードへ dependsOnCardIds: ["<replanCardId>"] を設定し、本 replan カードの done・本流統合完了後に自動 ready 昇格で起動する
```

---

## 4. レビュー `fail` 二次ループ：リピート回数付き修正カード必須テンプレート

一次ループ（同一カードの `review → in_progress` 差し戻し、`maxReworks` 上限内）で解消できない場合、**累積上限ゲート（同一 REQ 差し戻しは `Repeat: 3/3` まで、ゴール全体 `RP` は `Repeat: 2/2` まで）** を確認したうえで **二次修正カード** を起票します。上限到達後も未解決・`fail` が残る場合は新規カードを起票せず、`sys_request_input` / `sys_report_blocked` で人間判断へエスカレーションします。

### 一次 → 二次への切り替え判断基準（1 つでも該当で二次へ）
- 同一カードの差し戻しが `maxReworks` 上限に到達、または同一原因の修正に 2 回連続失敗した
- スコープ・仕様・設計・確認コマンド（`REQ-xx` / `D-xxx` / 共有 IF / WP 分割 / `exec_policy`）の見直しが必要（→ `Kind: replan`）
- 元カードが既に **カード `done` かつ 本流統合済み** で、`Kind: acceptance` や後続 WP で不具合・不足が見つかった（→ 後続修正 `Kind: wp` ＋ 再検証 `Kind: acceptance`、仕様変更ありなら `Kind: replan` → 修正 `Kind: wp`）
- 独立性・専門性の観点から別ペルソナまたは別カード分離が必要

### 二次修正カード起票テンプレート（`fail` → `fixN` → `acc_rN` 定型：`Repeat`・元 `fail` REQ・起点確定 `commitId` 必須）

```markdown
Plan: docs/plan_YYYYMMDD_<topic> | Kind: <replan|wp|acceptance> | REQ-xx | WP-x-fix1 (または acc_r1 / WP-all) | [D-xxx] | Repeat: <n>/<3 または 2>
Read skills: ao-dev-kanban

## 元カード参照・発端・起点確定 commitId・リピート上限（必須）
- 元カード ID / 元 `fail` REQ: `<originCardId>`（担当: `<originAssignee>`, レビュアー: `<originReviewer>`） / 対象 `fail` REQ: `<REQ-xx>`
- 起点確定 `commitId`（差分比較ベース）: `<本流統合済みの起点 commitId（および対応 changeId）>`
- リピート回数（上限ゲート）: `Repeat <n>/3`（`Kind: replan` は `Repeat <m>/2`。`90_status.md` の反復累積カウントと照合済み。上限超過時は新規起票禁止）
- 切り替え理由: <maxReworks到達 / 2回連続失敗 / スコープ・設計・確認方法変更 / 元カードの本流統合後の E4・acceptance fail>
- 失敗根拠・引き継ぎ 4 項目: `<症状 / 試した仮説と結果 / 疑う外的要因 / RV-xxx または Acceptance fail アンカー>`
- 無効化した旧資産: `<古いテスト期待値・旧 pass 判定等、なければなし>`

## 依存ゲートと盤面張り替え（`dependsOnCardIds` 指定・parentTaskId をゲートにしない）
- `dependsOnCardIds`: `["<originCardId>"]`（先行 `Kind: replan` がある場合は `["<replanCardId>"]`、再検証 `acc_rN` は `["<fixCardId>"]`）
- 後続カードの依存張り替え: `kanban_board_list` で待機中の後続 WP・`Kind: acceptance` カードを確認し、`kanban_board_update` で `dependsOnCardIds` に本カード ID を追加・更新する（既存 `acceptance` が完了済みの場合は新規再検証 `Kind: acceptance` カード `acc_rN` を `Repeat: <n>/3` 付きで `backlog` 起票）。

## 修正内容・受入条件
1) <維持する条件と今回の修正スコープ（共有計画文書は Kind: wp から直接編集しない）>
2) <再確認するコマンド・Pre-Review Gate（変更ファイル限定 lint/format）・証跡区分 E1〜EX（ゴール・受入条件を緩めない）>
3) 完了成果物:
   - `Kind: replan` の場合: `RP-xxx` 記録＋計画文書一括改訂（`41`・Full `60`・`env_manifest.md` §6・`plan_index.md` 含む）＋`90_status.md` 例外コンパイル（影響 REQ `unverified` 戻し・累積カウント更新）＋未着手カード整理
   - `Kind: wp`（後続修正 `fixN`）の場合: 実装・テスト修正＋`/workspace/docs/plan_.../progress/<newCardId>.md` 作成（`changeId` 一次キー、`90_status.md` および共有仕様書は触らない）
   - `Kind: acceptance`（再検証 `acc_rN`）の場合: 起点確定 `commitId` からの `sys_jj_diff` に基づく差分再検証（差分ファイルが絡む REQ は **`pass (差分再確認: base=<起点commitId>..fix=<確定commitId>, ...)`**、一切絡まない無影響 REQ は **`pass (前回保持: commit=<oldCommitId>, 理由=...)`** と明記）＋`90_status.md` を `state: accepting` へ更新
```
