---
name: ao-dev-kanban
description: Execute Light and Full ao-dev plan-document development natively on FM Agent OS Kanban cards (plan, wp, acceptance, replan) without sys_spawn, using dependsOnCardIds orchestration, per-card progress receipts, BoardMainlineIntegrator auto-merge, and PlanStatusMainlineFinalizer.
required_capabilities: [read, vcsRead]
---
# ao-dev-kanban — カンバン前提プラン文書開発スキル（Light / Full 専用）

> **適用範囲**: 本スキルは **`card:*` 文脈かつ Light / Full のみ** を対象とします。**Patch は対象外**（従来単発カード運用とし、本スキルや `progress/<cardId>.md`・`Kind: acceptance` 別カードは必須にしません。ただし、ランタイム側の `done` 時自動本流マージ・中間 `empty` 掃除・コンフリクト保護・`ws-card-*` 自動回収は Patch 通常カードにも同様に適用されます）。**グループチャット相談ターンでは起動せず**、要件・方針を固めてカード一括起票を行うまでにとどめてください。
> **上流ピン留め参照**: 上流 `ao-dev-*` 参照版 `2026-12-15`（`misc/skills/ao-dev-{framework,plan,implement,explorer,reviewer,worker,acceptance}/SKILL.md`、`ao-dev-framework/references/{common_rules,documents_and_90,env_manifest_and_exec,replan_and_rollback}.md` — 上流 7 本は無改変のまま出力書式互換の基準として保持）。

## 1. 位置づけ・権限・用語定義・自動本流統合・4 原則

- **目的**: 上流 `ao-dev-*` 7 本と **出力書式（`REQ`/`D`/`WP`/`RP`、`90_status.md`、`plan_index.md`、証跡区分 `E1`〜`E3`/`E4`/`EX`）を完全互換** に保ちつつ、実行モデルを `acp_kanban_app` ネイティブ（カード単位＋職務分掌＋自動本流統合パイプライン）へ最適化した単一ブリッジスキルです。
- **権限の委譲（重要）**: frontmatter は `required_capabilities: [read, vcsRead]` のみを要求し、`writeCow` や `procSpawn` を要求しません（減権セッションや review / acceptance 文脈で `EPERM` を踏まないため）。実際のファイル編集・コマンド実行・カード遷移の可否は **各カード本来の `cspace` に委ねます**。
- **マウント前提**: 起動時の `--skills-dir` には親ディレクトリ `misc/skills` を指定してください（ローダは直下 1 階層のみ走査するため、`misc/skills/ao-dev-kanban` の直接指定では 0 件になります）。`--skills-dir` 未指定の場合もリポジトリ実ファイルの直接読み取りフォールバック（§6）で動作します。新規・改訂スキル統合直後は `/reload` または新規セッション起動で `sys_skill_list` に反映されます。
- **参照テンプレート（2 本）**:
  - 計画・WP・再計画テンプレート: `/skills/ao-dev-kanban/references/templates_plan.md`（見えない場合は `/workspace/misc/skills/ao-dev-kanban/references/templates_plan.md` を直接 `sys_read_lines`）
  - receipt・`90_status.md`・`plan_index.md` テンプレート: `/skills/ao-dev-kanban/references/templates_receipt_90.md`（同フォールバック可）

### 用語分離とシステム自動本流統合パイプライン

- **カード `done`（独立承認）**: カンバンカード上で `reviewer` が独立承認し、カード状態が `done` へ遷移した状態。`_cardMutex` 解放とともに遷移自体は即座に返却されます。
- **本流統合済み（`BoardMainlineIntegrator`）**: `done` 遷移直後に非同期起動する `BoardMainlineIntegrator` が、単一 `.jj/repo` 単位の FIFO 直列キューで対象カードチェンジを `jj new` ベースにより本流 `@` へ自動マージ（途中に挟まる不要な中間 `empty` コミットを自動掃除し、ファイル変更ゼロのカードは `skipped_empty` として処理）し、`integratedCommitId` が確定した状態（`hasConflicts: false`）。
- **`PlanStatusMainlineFinalizer`（`Kind: acceptance` の 2 段階自動クローズ）**: `Kind: acceptance` カードが `done` 承認され本流マージされた直後に、LLM を介さない純粋 Dart の決定論的 `PlanStatusMainlineFinalizer` が全対象 `changeId` 本流到達・全 `今回実装` REQ `pass`・無競合を機械検証し、本流上で `90_status.md`（`state: done`＋本流統合状態 6 項目）と `docs/plan_index.md`（`state: done`＋`completed: YYYY-MM-DD`）を専用コミットで自動確定します。
- **`ws-card-*` 自動アーカイブ回収**: `done`・本流統合確定・本流履歴到達・（`acceptance` は Finalizer 完了）・未アーカイブ子孫 0 件・アクティブ実行 0 件の 6 条件 AND を満たした時点で、システムが `abandonChange: false` にて隔離ワークスペース `ws-card-<cardId>` を自動回収し、`workspaceArchived: true` を保存します（Stacked 親カードは子カード完了後に連鎖回収され、デーモン再起動時も保護されます）。
- **人間手作業の非必須化**: 通常の本流マージ・中間 `empty` 掃除・WS 回収に人間の生 `jj` 手作業は不要です。コンフリクトや検証不備が発生した場合は、本流 `@` を `jj op restore` で無傷保護したままカードが `conflict` / `needs_input` / `blocked` へ自動遷移・通知されます（§5 参照）。

### 厳守する 4 原則

1. **カード内 `sys_spawn` 禁止**: すべての `Kind` で子プロセス起動を行いません。
   - 調査（上流 `ao-dev-explorer` 相当）→ 事前のグループチャット検討＋カード内の Read-Only 調査（`sys_glob` / `sys_grep` / `sys_read_lines` / `sys_jj_*`）および必要時の `sys_ask_persona` 相談へ置き換えます。
   - 独立計画レビュー（上流 `ao-dev-reviewer` 相当）→ カンバンの **別ペルソナ `reviewer`** によるカードレビューへ委譲します。
   - 独立受け入れ（上流 `ao-dev-acceptance` 相当）→ **別カード（`Kind: acceptance`）＋全 WP 実装者および `plan` 著者と別人の `assignee`** へ委譲します。
2. **ゴール不変（基準緩和の禁止）**: 検証手段の差し替えはあっても、合意済みの受入条件・証跡区分（`E1`〜`E3`/`E4`/`EX`）・完了条件（**全対象 REQ が独立 `pass` または承認済み `EX`、かつ本流統合確定済み**）を緩めません。自己確認の緑で `Acceptance: pass` にしません。
3. **実行依存ゲートは `dependsOnCardIds` ＋ 自動 `ready` 昇格 ＋ 未着手ルート最新本流追従（`parentTaskId` をゲートにしない）**:
   - `parentTaskId` は Stacked Changes の VCS 系譜情報であり、実行順序ゲートではありません。
   - 実行順序の依存関係は **`dependsOnCardIds`** で指定します（`sys_dispatch_card(dependsOnCardIds: [...])`、`_fm_agent_os/board_create`、`_fm_agent_os/board_batch_create`、Workbench UI、CLI `--depends-on`）。
   - 要件確定後、リーダ（または人間）は `Kind: plan`（初期 `ready`）に加えて、`dependsOnCardIds` を設定した `Kind: wp`（`backlog`）および `Kind: acceptance`（全 WP ID を `dependsOnCardIds` に指定、`backlog`）を **最初から一括起票** できます。
   - 先行カードが **「カード `done` かつ 本流統合済み（`Kind: acceptance` は Finalizer 完了まで）」** を満たした瞬間、ランタイムが待機中の `backlog` カードを自動的に `backlog -> ready` へ昇格させ、未着手ルートカード（`parentTaskId == null` かつ初回着手）の作業チェンジを **その時点の最新確定本流ベースへ自動 `rebase` + `jj workspace update-stale`** してから起動します（人間や Bot が 1 枚ずつ `sys_jj_log` を目視確認して手動 `ready` 昇格する必要はありません）。
4. **仮想パスと保護領域**: すべてのパスは `/workspace/...` を使用し、`.jj` / `.git` / `.agent_os` / `.env*` は読み書きしません。生 `git` / `jj` コマンドは禁止（`sys_jj_*` を使用）。未実行・未検証の項目は伏せず「未実行 / 未検証（理由）」と明記します。

---

## 2. 全体フロー（4 段階＋自動本流確定）と `Kind` 識別

1. **方針検討（グループチャット）→ 一括起票**:
   - 共有ボードに書きつつ討論し、目的・範囲・未決（A/B）・区分（Light / Full）を固めます（ここでは本スキルを起動しません）。
   - 方針確定後、一括起票（`Kind: plan` を `ready`、先行依存を持つ `Kind: wp` 群および `Kind: acceptance` を `dependsOnCardIds` 付きで `backlog` 作成）を行えます。
2. **計画ゲート（`Kind: plan` カード）**:
   - 共有ボードの内容を `/workspace/docs/plan_YYYYMMDD_<suffix>/` へ展開し、`90_status.md`（`state: ready`）と `plan_index.md` を初期化します。
   - `reviewer` 承認でカード `done` になると `BoardMainlineIntegrator` が自動で本流へマージし、`dependsOnCardIds: ["<planCardId>"]` の先頭 WP カードが自動で `ready` 昇格＋最新本流追従起動します。
3. **依存順 WP 進行（`Kind: wp` カード群）**:
   - 独立 WP は並列実行、依存 WP は先行カードの本流統合完了後に自動 `ready` 昇格・最新本流 `rebase` を経て着手します。
   - 各 WP は `progress/<cardId>.md` へ receipt 9 項目を記録し（`90_status.md` 本体は編集禁止）、`reviewer` 承認 `done` 後に `BoardMainlineIntegrator` が自動本流マージ・中間 `empty` 掃除・条件充足時の `ws-card-*` 自動回収を実行します。
4. **独立受け入れ（`Kind: acceptance`）→ `PlanStatusMainlineFinalizer` 自動確定**:
   - 全対象 WP が本流統合完了すると `Kind: acceptance` が自動 `ready` 昇格・最新本流 `rebase` されて起動します。
   - `Kind: acceptance` カード内では全 `progress/*.md` を回収して独立検証を実施し、`90_status.md` を **`state: accepting`**（統合状態=`待ち`・対象 `changeId` リスト・各 REQ `Acceptance` 記入、`plan_index.md` は `accepting` / `—`）へ更新して `review -> done` へ提出します（**カード内で `state: done` や `plan_index.md` の完了日付を手動確定してはなりません**）。
   - `acceptance` カードが `done` 承認され本流マージされた直後、**`PlanStatusMainlineFinalizer`** が機械検証（前提・全対象 `changeId` 本流到達・全 `今回実装` REQ `pass`・無競合）を通過したうえで、本流上に専用コミットで `90_status.md`（`state: done`＋本流統合状態 6 項目確定）と `docs/plan_index.md`（`state: done`・`completed: YYYY-MM-DD`）を自動確定し、`ws-card-*` を自動回収します。

### カード冒頭ヘッダ規約（AC または Description 先頭 2 行・機械パース対象）

```text
Plan: docs/plan_YYYYMMDD_<suffix> | Kind: <plan|wp|acceptance|replan> | REQ-xx | WP-x | [D-xxx]
Read skills: ao-dev-kanban
```

※ `AoDevCardHeader` パーサは `Plan: <planDir> | Kind: <plan|wp|acceptance|replan>` を先頭非空行から抽出し、先頭の `/workspace/` や `./` を `docs/plan_...` へ正規化します（`Plan: /workspace/docs/plan_... | Kind: ...` も同様に認識されます）。`Kind: plan` / `acceptance` / `replan` で WP が複数・全体対象の場合は `WP-all` 等と明記してください。

---

## 3. `Kind` 別ディスパッチ手順

| Kind | 役割 | 編集対象 | 禁止事項・独立性制約 | 完了条件 |
| --- | --- | --- | --- | --- |
| **`plan`** | 共有ボード→計画文書展開、`env_manifest.md`、`90_status.md` 初期化（第 1 回コンパイル）、`plan_index.md` 登録 | `docs/plan_*/` 一式、`docs/plan_index.md` | `sys_spawn` 禁止。製品コード編集禁止。自己レビュー禁止（別ペルソナ `reviewer` 必須）。未決 B や `未確定` REQ を残して `ready` にしない | 全必須文書作成、`90_status.md`（`state: ready`）初期化、`reviewer` 承認→カード `done` → `BoardMainlineIntegrator` 本流統合完了 |
| **`wp`** | 対象 WP の実装・テスト作成・自己確認、receipt 9 項目保存 | 計画指定の製品・テストファイル、`docs/plan_*/progress/<cardId>.md` | `sys_spawn` 禁止。**`90_status.md` 本体編集禁止**。`Acceptance` 記入禁止。期待値改ざん・テスト skip 化禁止 | 指定 WP/REQ 実装、自己確認実施、`progress/<cardId>.md` 作成、`sys_jj_diff` 非 empty 確認→`review`→カード `done` → 自動本流統合完了 |
| **`acceptance`** | 独立受け入れ判定（`E1`〜`EX`）＋ 本流統合済み receipt 回収＋ `90_status.md` 集約コンパイル（第 2 回：`state: accepting`） | `docs/plan_*/90_status.md`、`docs/plan_*/env_manifest.md`（§5・§6）、`docs/plan_index.md`（`state: accepting` まで。完了処理に現行文書更新が含まれる場合のみ指定文書） | **`assignee` は全 WP 実装者および `plan` 著者と別人**。実装系 hook を積まない。製品コード・テストの改変禁止。`sys_spawn` 禁止。`progress/` 削除禁止。**`state: done` / `completed` を手動確定しない** | 全対象 REQ 独立判定、全 receipt `changeId`⇄`jj log` 確定 `commitId` 照合、`90_status.md` を `state: accepting`（統合状態=`待ち`・対象 `changeId` 明記）へ更新→`review`→`done`→`PlanStatusMainlineFinalizer` 自動確定 |
| **`replan`** | 仕様・設計・WP の範囲限定改訂（`RP-xxx`）と例外コンパイル | `docs/plan_*/` 対象文書、`50_review_notes.md`（Light は `plan.md` Notes）、`90_status.md`（`RP-xxx` 反映のみ） | `sys_spawn` 禁止。既存 `progress/` 削除や旧履歴消去禁止。ID の別意味再利用禁止。`Acceptance` の勝手な `pass` 維持禁止 | `RP-xxx` 記録、対象文書改訂、影響 REQ の `unverified` 戻し（旧判定は履歴保持）、`90_status.md` 採用版更新→`reviewer` 承認→`done`→自動本流統合完了 |

### 各 `Kind` の詳細ステップ

#### 3.1 `Kind: plan`（計画執筆・第 1 回コンパイル）
1. 共有ボードと既存コード・`sys_jj_status`・`exec_policy` 前提（Segment 0 の auto-allowed コマンド一覧）を確認します。必要なら Read-Only 調査や `sys_ask_persona` で事実確認します（分類 A）。利用者判断が必要な未決（分類 B）は `sys_request_input` で選択式カードを提示します。
2. `templates_plan.md` に従い、区分に応じた文書を `/workspace/docs/plan_YYYYMMDD_<suffix>/` へ執筆します。
   - **Light**: `plan.md` + `env_manifest.md` + `90_status.md`
   - **Full**: `10_claim.md` 〜 `60_review_packet.md`（複数 WP 時は `41_work_packages.md`、15KB 超仕様は `42_spec_*.md` 分割可）+ `env_manifest.md` + `90_status.md`
3. 各 WP に実行順・`dependsOnCardIds`（依存元カード ID）・変更対象・自己確認コマンドを明記します（`parentTaskId` をゲートにしません）。一括起票する場合は、依存を持つカードを `backlog`（`dependsOnCardIds` 指定）として作成します。
4. **第 1 回コンパイル**: `templates_receipt_90.md` に従い `90_status.md` を `state: ready`（ハイフン無し行。全 REQ `Implementer state: todo`, `Acceptance: unverified`、ライブ進捗ポインタ `progress/` 参照、および本流統合状態欄 6 項目の初期値 `未統合` を含む）で初期化し、`/workspace/docs/plan_index.md` に該当行を登録します（`completed` は `—`）。
5. `reviewer` は上流 `ao-dev-reviewer` 6 観点（根拠と未決 A/B、REQ-設計 `[D-xxx]` 整合、代表シナリオ・反例・状態失効、確認可能性 `E1`〜`EX`、WP 粒度と `exec_policy` 適合、差分/RP 影響）で `Critical / Must-fix / Suggest` 判定を行います。
6. `reviewer` 承認でカード `done` になると、`BoardMainlineIntegrator` が本流へ自動マージし、依存していた先頭 WP カード群が自動で `ready` 昇格・最新本流追従起動します。

#### 3.2 `Kind: wp`（実装・receipt 出力）
1. ランタイムにより先行カードの本流統合完了後に `ready` 昇格し、未着手ルートカードは最新確定本流ベースへ自動 `rebase` された状態で起動します。冒頭ヘッダの対象プラン文書（`30_requirement.md` / `40_specification.md` / `41_work_packages.md` または `plan.md`、`env_manifest.md`）と先行成果物を `/workspace/...` 上で確認します。
2. 指定範囲内で実装・テストを作成し、`sys_exec`（allowlist 単一バイナリ＋引数配列、シェル禁止）で自己確認を実行します。同一原因で 2 回詰まった場合は無理に期待値を改変せず、原因・試行・疑う外的要因を整理して `sys_report_blocked`（`blockerType: "replan_required"` 等）で上げます。
3. **`90_status.md` 本体は編集せず**、`/workspace/docs/plan_*/progress/<cardId>.md` に `templates_receipt_90.md` の **receipt 9 項目** を書き出します（`changeId` は `sys_jj_status` の不変な `change_id` を使い、`commitId` を書かない）。未実行の確認は `evidenceStatus` に未実行と理由を明示します。
4. `sys_jj_diff` で自チェンジが非 empty かつ範囲外変更なしを確認し、`review` へ上げます。`reviewer` 承認で `done` になると、`BoardMainlineIntegrator` が本流マージ・中間 `empty` 掃除・条件充足時の `ws-card-*` 自動回収を実行します。

#### 3.3 `Kind: acceptance`（独立受け入れ・第 2 回コンパイル → `PlanStatusMainlineFinalizer` 自動確定）
1. **独立性と依存ゲートの確認**: 自分が全 WP 実装者および `plan` 著者と別人であり、全対象 WP カードが **カード `done`（独立承認）かつ 本流統合済み**（`sys_jj_log` / `sys_jj_conflicts` で `hasConflicts: false`）であることを確認します。万一未統合の WP や競合が残っている場合は、`sys_report_blocked`（`blockerType: "dependency"`）等でエスカレーションします。
2. **receipt 回収と `changeId`⇄確定 `commitId` 照合**:
   - `docs/plan_*/progress/*.md` のうち **カード `done` かつ 本流統合済みカードの receipt のみ** を回収します（破棄・未統合カードの receipt は取り込まない）。
   - 各 receipt の `changeId` を `sys_jj_log` と照合し、本流統合後の確定 `commitId`（および実行順・依存元 WP）を特定します。照合不能・欠落がある場合は勝手に推測せず `unverified` として記録します。
3. **独立検証の実施（`E1`〜`EX`）**:
   - `env_manifest.md` の対象 `commitId`・テスト資産件数を独立照合します。
   - 実装者の自己確認ログを根拠に流用せず、自身のセッションで `E1` 自動テスト独立再実行、`E2` 観測照合、`E3` `sys_read_lines` 実内容確認、`E4`/`EX` 条件確認を行います。
   - `EX` は「直接確認不能な理由＋代替確認結果＋残るリスク＋承認者」が揃っている場合のみ承認済み `EX` として受理します（承認未了は `human-pending`、代替不足は `unverified`）。
4. **第 2 回コンパイル・集約段階（`Kind: acceptance` カード内：全対象 REQ が `pass` または承認済み `EX` のとき）**:
   - `90_status.md` に回収済み receipt の確定 `commitId`・実行順・依存元 WP を履歴節へ転記し、各 `今回実装` REQ の `Acceptance` 列を記載します。
   - 先頭メタデータの `state` 行は **`state: accepting`**（ハイフン無し）とし、`## 本流統合状態` 6 項目のうち **統合状態=`待ち`**・**対象 `changeId`=`<統合順序付き changeId リスト（本 acceptance カード自身を含む）>`** を明記します。
   - `env_manifest.md` §5（独立照合結果）・§6（変更履歴）を更新します。`/workspace/docs/plan_index.md` は `state: accepting`・`completed: —` のままとし、**`state: done` や完了日付を手動確定してはなりません**。
   - **`progress/` 配下の receipt ファイルは一次生証跡として削除せず保持** します。
   - 不合格（`fail`）・不足（`unverified` / `human-pending`）が残る場合は `state: accepting` 完了扱いにせず、§5 のレビュー fail ループに従って差し戻しまたは二次修正カードを起票します。
5. **本流統合確定・自動クローズ段階（`BoardMainlineIntegrator` ＋ `PlanStatusMainlineFinalizer`）**:
   - `Kind: acceptance` が `reviewer` 承認で `done` になると、`BoardMainlineIntegrator` が本流へマージし、直後に **`PlanStatusMainlineFinalizer`** が以下を機械検証して本流上に専用確定コミットを作成します：
     1) `90_status.md` が `state: accepting` であること、
     2) 記録・関連する全 `changeId`（本 `acceptance` カード含む）が本流履歴へ到達済みで `hasConflicts: false` であること、
     3) `今回実装` REQ の全行で `Acceptance` 列が `pass` 始まりであること、
     4) `docs/plan_index.md` に対象プラン行が存在し、人間 `@` 上の当該 2 ファイルと衝突しないこと。
   - 検証通過時は本流上で `90_status.md`（`state: done`＋本流統合状態 6 項目確定）と `docs/plan_index.md`（`state: done`, `completed: YYYY-MM-DD`）を自動クローズし、`ws-card-*` を自動回収します。
   - 万一前提未達や書式不正で Finalizer が失敗した場合は、`90_status.md` / `plan_index.md` を 0 バイト無改変のまま `done -> needs_input`（`PLAN_FINALIZER_FAILED`）へ安全停止し、`ws-card-*` を保持します。指摘内容を修正したうえで再統合（§5）を実行してください。

#### 3.4 `Kind: replan`（`RP-xxx` 改訂・例外コンパイル）
1. 累積 `RP` 上限（既定: ゴール全体で 2 回。ゴール不変の検証手段差し替えは数えません）を確認します。
2. `templates_plan.md` の `RP-xxx` 形式で、基準版・対象 REQ/`D-xxx`/WP・維持条件・理由・無効資産・改訂内容を `50_review_notes.md`（Light は `plan.md` Notes）へ記録し、計画文書を範囲限定で改訂します。
3. 例外コンパイルとして `90_status.md` へ `RP-xxx`・新採用計画版・影響 REQ の `Acceptance: unverified` 戻し（旧判定は履歴へ保持）のみを反映します。`progress/` の既存 receipt は削除しません。
4. 差分修正 WP カードには `dependsOnCardIds: ["<replanCardId>"]` を指定して `backlog` 起票しておけば、本 `replan` カードが `done` かつ本流統合済みになった直後に自動 `ready` 昇格・最新本流追従で起動します。

---

## 4. `90_status.md` コンパイル原則（2 回＋例外 1 回）と上流互換 `state` 遷移

並列カード編集による `90_status.md` の競合と `commitId` 自己参照矛盾、および隔離ワークスペースのまま完了扱いになる事故を防ぐため、本体編集と `state` 遷移を以下に厳格限定します。`state` 語彙は上流 `ao-dev-framework` と完全互換とし、先頭メタデータ行は **ハイフン無し（`state: ready` / `state: accepting` / `state: done`）** の正規書式で記載します。

1. **第 1 回（`Kind: plan`）**: 計画確定時に `90_status.md` を `state: ready` で初期化し、ライブ進捗ポインタ行（`progress/` 参照案内）・`## 本流統合状態` 6 項目（初期値 `未統合`）・`## REQの実装・受け入れ`（`ID` 列ヘッダ）を書き、`plan_index.md` へ登録します（`completed: —`）。
2. **WP 実行中（`Kind: wp`）**: **`90_status.md` 本体は一切編集しません**。各カードは `docs/plan_*/progress/<cardId>.md`（1 カード 1 ファイル）へ receipt 9 項目のみを記録します。
3. **第 2 回（`Kind: acceptance` → `PlanStatusMainlineFinalizer` 自動確定の 2 段階）**:
   - **集約段階（`Kind: acceptance` カード内）**: カード `done` かつ 本流統合済みの receipt のみを回収し、`changeId`⇄`jj log` 確定 `commitId` 照合・実行順/依存元転記・独立 `Acceptance` 判定記入を行います。全対象 REQ が `pass`（または承認済み `EX`）に揃ったら **`state: accepting`** とし、`## 本流統合状態` 6 項目のうち `統合状態` を `` `待ち` ``、`対象 `changeId`` に統合順序付き `changeId` リストを明記します（`plan_index.md` の `completed` は `—` のまま未記入）。
   - **確定段階（本流マージ直後の `PlanStatusMainlineFinalizer`）**: `acceptance` カードが `done` 承認され本流マージされた直後、`PlanStatusMainlineFinalizer` が全前提を機械検証し、本流上の `90_status.md` を **`state: done`** ＋ `## 本流統合状態` 6 項目確定（`統合状態: 統合済み`・`確定 commitId`・`統合手段`・`統合者: system:auto_integrator`・`統合後検証結果`）へ更新し、`/workspace/docs/plan_index.md` の `state: done`・`completed: YYYY-MM-DD` を専用コミットで閉じます。
4. **唯一の例外（`Kind: replan`）**: `RP-xxx` 改訂の反映（採用版更新・影響 REQ の `unverified` 戻し・無効資産記録）に限って `90_status.md` 本体の更新を許可します。

---

## 5. レビュー `fail`・コンフリクト解消導線・任意のプラン一括 `squash`

### 5.1 レビュー `fail` 時のやり直しループ（一次／二次）

レビューまたは独立受け入れで `Critical` / `Must-fix` / `fail` が検出された場合、以下の二段階で対処します（任意改善 `Suggest` のみでは差し戻しません）。

#### 一次ループ：同一カードの `review → in_progress` 差し戻し
- **手順**: `reviewer` は **具体的な不一致箇所・再現手順または根拠アンカー・解消条件を含むコメントを必須** で添え、`sys_board_transition(cardId, toState: "in_progress", comment: "...")` で差し戻します。
- **上限**: カード設定の `maxReworks`（既定 3）の範囲内で修正→再確認→再度 `review` へ上げます。
- **receipt 更新**: `Kind: wp` の差し戻し再修正時は、同一 `docs/plan_*/progress/<cardId>.md` を最新の結果・`recordedAtUtc` で上書き更新し、`notes` に差し戻し対応の要約（デバッグ 4 行証跡等）を追記します。

#### 二次ループ：修正用新規カードの起票（`Kind: replan` または後続修正 `Kind: wp`）
- **切り替え判断基準**: ① `maxReworks` 上限到達または同一原因の修正に 2 回連続失敗、② スコープ・仕様・設計変更（→ `Kind: replan`）、③ 元カードが既にカード `done` かつ本流統合済みで後から不具合発見、④ 独立性・権限分離が必要。
- **起票手順**: `templates_plan.md` §4 のテンプレートを用い、`dependsOnCardIds` に元カード ID（および先行 `Kind: replan` ID）を指定して `backlog` 起票します。依存元の本流統合完了により自動で `ready` 昇格・最新本流追従起動します。

### 5.2 本流マージ競合・障害時のコンフリクト解消導線（パターン B-1 / `needs_input`）

本流統合時に問題が発生しても、自動リトライ暴走は行われず本流 `@` は無傷保護されます。状況に応じて以下の導線で解消・再統合してください。

1. **本流確定ベースとカード変更の競合（`done -> conflict`, `MAINLINE_MERGE_CONFLICT`）**:
   - パターン B-1 により本流 `@` は `jj op restore` で無傷に保たれ、最新本流を取り込んだ上で `ws-card-<cardId>` 内にコンフリクトマーカーが隔離展開され、カードは `conflict` 状態・`ws-card-*` 保持になります。
   - **解消方法**:
     - エージェントによる再実行（`conflict -> in_progress -> review -> done`）で競合解消・テスト再実行を行えば、`done` 到達時に自動で 1a Fast-Forward 本流統合されます。
     - または、カード WS 内で競合を解消した後に Workbench の **`[本流へ再統合]`**、CLI `/kanban integrate <cardId>`、または ACP `_fm_agent_os/board_retry_integrate` を実行すると、無競合確認後に `done` 復帰→即座に本流統合されます。
2. **人間の未確定本流 `@` との単独競合（`done -> needs_input`, `MAINLINE_WORKING_COPY_CONFLICT`）**:
   - 人間が本流 `@` で編集中の同一ファイルと衝突した状態です（本流 `@` もカード WS も無傷）。
   - 人間が本流 `@` の編集を `jj commit` / 整理等で確定させた後、**`[本流へ再統合]`**（`board_retry_integrate`）を実行して統合を完了してください。
3. **Finalizer 検証失敗（`done -> needs_input`, `PLAN_FINALIZER_FAILED`）またはシステム障害（`done -> blocked`, `MAINLINE_INTEGRATION_FAILED`）**:
   - `discussionLog` / `pendingInput` に記録された失敗理由（未達 REQ・書式不一致等）を修正し、`[本流へ再統合]`（または修正カード）で再実行してください。

### 5.3 プラン完了時の承認ゲート付き複数 WP 一括 `squash` オプション

- **既定の運用**: 各カード `done` 時は **1 カード = 1 確定コミット**（`Kind: acceptance` の Finalizer コミットまで個別履歴保持）のまま自動で本流に積まれます。
- **任意の一括 `squash`**: プラン全カードの本流統合および `PlanStatusMainlineFinalizer` クローズ完了後、プラン全体の変更を 1 つのクリーンな本流確定コミットにまとめたい場合は、Workbench の **`[プラン一括 Squash]`**、CLI `/kanban plan-squash <planDirOrCardId>`、または ACP `_fm_agent_os/board_plan_squash` を実行できます。
- **安全ガードと人間承認ゲート**:
  - 圧縮範囲に無関係な人間コミットや他プラン分岐が混入している場合は、`ECONFLICT: PLAN_SQUASH_UNSAFE_RANGE` により履歴無改変で安全拒否されます。
  - 安全範囲が確認されると、`ApprovalGate`（`session/request_permission` / `askUser`）経由で人間の承認確認が求められ、承認後に 1 コミット（`<squashedChangeId>` / `<squashedCommitId>`）へ圧縮されます。
  - 圧縮後、`90_status.md` の `## 本流統合状態`（`確定 commitId` と `統合手段`）には循環矛盾を避けるため不変の `squashedChangeId` が自動記録され、元カードの `changeId` リストは `対象 changeId` とカード `discussionLog` に保持されます。

---

## 6. マウント確認手順とフォールバック

カードセッションから本スキルおよび参照テンプレートを読む際は、次の順で確認してください。

1. `sys_skill_list` を呼び出し、`ao-dev-kanban`（および参照したい上流 `ao-dev-*`）が表示されるか確認します。
   - ※ 新規・改訂スキルの統合直後は、同一セッションのキャッシュに残らない場合があるため **`/reload` または新規セッション起動** を行ってから `sys_skill_list` でマウント可視性を確認してください。
2. 一覧に存在する場合は `sys_skill_read(name: "ao-dev-kanban")` で本文を読み、テンプレートは `sys_read_lines(path: "/skills/ao-dev-kanban/references/templates_plan.md")` 等で読みます。
3. **見えない / `--skills-dir` 未指定の場合のフォールバック**: 自己判定で空振りにせず、リポジトリ内の実ファイルを直接 `sys_read_lines`（またはホストツール `read_file`）で読みます。
   - `/workspace/misc/skills/ao-dev-kanban/SKILL.md`
   - `/workspace/misc/skills/ao-dev-kanban/references/templates_plan.md`
   - `/workspace/misc/skills/ao-dev-kanban/references/templates_receipt_90.md`
   - 上流参照が必要な場合: `/workspace/misc/skills/ao-dev-{framework,plan,implement,reviewer,worker,acceptance}/SKILL.md` 等
4. なお、グループチャット等の減権セッションでは `required_capabilities: [read, vcsRead]` のスキルのみが可視化される仕様のため、`ao-dev-kanban` は減権セッションでも一覧に現れる設計です（ただし運用上、グループチャット相談ターンでは本スキルを起動しません）。
