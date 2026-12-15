---
name: ao-dev-kanban
description: Execute Light and Full ao-dev plan-document development natively on FM Agent OS Kanban cards (plan, wp, acceptance, replan) without sys_spawn, using per-card progress receipts and two-stage 90_status.md compilation.
required_capabilities: [read, vcsRead]
---
# ao-dev-kanban — カンバン前提プラン文書開発スキル（Light / Full 専用）

> **適用範囲**: 本スキルは **`card:*` 文脈かつ Light / Full のみ** を対象とします。**Patch は対象外**（従来カード＋統合要約のみで進める）。**グループチャットでは起動せず**、方針検討とカード起票までにとどめてください。
> **上流ピン留め（追従チェック担当: `@miyu`）**: 上流 `ao-dev-*` 参照版 `2026-12-15`（`misc/skills/ao-dev-{framework,plan,implement,explorer,reviewer,worker,acceptance}/SKILL.md`、`ao-dev-framework/references/{common_rules,documents_and_90,env_manifest_and_exec,replan_and_rollback}.md`）。

## 1. 位置づけ・権限・不変原則

- **目的**: 上流 `ao-dev-*` 7 本（無改変で参照用保持）と **出力書式（`REQ`/`D`/`WP`/`RP`、`90_status.md`、`plan_index.md`、証跡区分 `E1`〜`E3`/`E4`/`EX`）を完全互換** に保ちつつ、実行モデルだけを `acp_kanban_app` ネイティブ（カード単位＋職務分掌）へ置き換える単一ブリッジスキルです。
- **権限の委譲（重要）**: frontmatter は `required_capabilities: [read, vcsRead]` のみを要求し、`writeCow` や `procSpawn` を要求しません（減権セッションや review / acceptance 文脈で `EPERM` を踏まないため）。実際のファイル編集・コマンド実行・カード遷移の可否は **各カード本来の `cspace` に委ねます**。
- **マウント前提**: 起動時の `--skills-dir` には親ディレクトリ `misc/skills` を指定してください（ローダは直下 1 階層のみ走査するため、`misc/skills/ao-dev-kanban` や `misc/skills/ao-dev-framework` の直接指定では 0 件になります）。
- **参照テンプレート（2 本）**:
  - 計画・WP・再計画テンプレート: `/skills/ao-dev-kanban/references/templates_plan.md`（見えない場合は `/workspace/misc/skills/ao-dev-kanban/references/templates_plan.md` を直接 `sys_read_lines`）
  - receipt・`90_status.md`・`plan_index.md` テンプレート: `/skills/ao-dev-kanban/references/templates_receipt_90.md`（同フォールバック可）

### 厳守する 4 原則

1. **カード内 `sys_spawn` 禁止**: すべての `Kind` で子プロセス起動を行わない。
   - 調査（上流 `ao-dev-explorer` 相当）→ 事前のグループチャット検討＋カード内の Read-Only 調査（`sys_glob` / `sys_grep` / `sys_read_lines` / `sys_jj_*`）および必要時の `sys_ask_persona` 相談へ置き換える。
   - 独立計画レビュー（上流 `ao-dev-reviewer` 相当）→ カンバンの **別ペルソナ `reviewer`** によるカードレビューへ委譲する。
   - 独立受け入れ（上流 `ao-dev-acceptance` 相当）→ **別カード（`Kind: acceptance`）＋全 WP 実装者および `plan` 著者と別人の `assignee`** へ委譲する。
2. **ゴール不変（基準緩和の禁止）**: 検証手段の差し替えはあっても、合意済みの受入条件・証跡区分（`E1`〜`E3`/`E4`/`EX`）・完了条件（**全対象 REQ が独立 `pass` または承認済み `EX`**）を緩めない。自己確認の緑で `Acceptance: pass` にしない。
3. **依存順は `ready` 昇格で表現（`parentTaskId` をゲートにしない）**: カンバンの `parentTaskId` は Stacked Changes の系譜情報であり実行ゲートではない。並列衝突を避ける実行順はチケットの `ready` 昇格タイミングで制御し、**卒業カード（`Kind: plan`）が `done` 統合されるまで後続カード（`Kind: wp` 等）を `ready` に上げない**。依存元 WP も `done` 統合を確認してから後続 WP を `ready` に昇格させる。
4. **仮想パスと保護領域**: すべてのパスは `/workspace/...` を使用し、`.jj` / `.git` / `.agent_os` / `.env*` は読み書きしない。生 `git` / `jj` コマンドは禁止（`sys_jj_*` を使用）。未実行・未検証の項目は伏せず「未実行 / 未検証（理由）」と明記する。

---

## 2. 全体フロー（4 段階）と `Kind` 識別

1. **方針検討（グループチャット）**: 共有ボードに書きつつ討論し、目的・範囲・未決（A/B）・区分（Light / Full）を固める（ここでは本スキルを起動しない）。
2. **卒業ゲート（`Kind: plan` カード）**: 共有ボードの内容を `/workspace/docs/plan_YYYYMMDD_<suffix>/` へ展開し、`reviewer` の独立レビューを経て **`done` 統合** する。
3. **依存順 WP 進行（`Kind: wp` カード群）**: 卒業カード `done` 後に依存順で `ready` 昇格し、各カード完了時に `progress/<cardId>.md` へ receipt を残す（`90_status.md` 本体は触らない）。
4. **独立受け入れ＆節目コンパイル（`Kind: acceptance` カード）**: 全対象 WP の `done` 統合後、独立検証を実施して receipt を一括回収し、`90_status.md` と `plan_index.md` を最終確定する。

### カード冒頭ヘッダ規約（AC または Description 先頭 2 行）

```text
Plan: /workspace/docs/plan_YYYYMMDD_<suffix> | Kind: <plan|wp|acceptance|replan> | REQ-xx | WP-x | [D-xxx]
Read skills: ao-dev-kanban
```

※ `Kind: plan` / `acceptance` / `replan` で WP が複数・全体対象の場合は `WP-all` 等と明記する。

---

## 3. `Kind` 別ディスパッチ手順

| Kind | 役割 | 編集対象 | 禁止事項・独立性制約 | 完了条件 |
| --- | --- | --- | --- | --- |
| **`plan`** | 共有ボード→計画文書展開、`env_manifest.md`、`90_status.md` 初期化（第 1 回コンパイル）、`plan_index.md` 登録 | `docs/plan_*/` 一式、`docs/plan_index.md` | `sys_spawn` 禁止。製品コード編集禁止。自己レビュー禁止（別ペルソナ `reviewer` 必須）。未決 B や `未確定` REQ を残して `ready` にしない | 全必須文書作成、ライブ進捗ポインタ入り `90_status.md`（`state: ready`）初期化、`reviewer` 承認→`done` 統合 |
| **`wp`** | 対象 WP の実装・テスト作成・自己確認、receipt 9 項目保存 | 計画指定の製品・テストファイル、`docs/plan_*/progress/<cardId>.md` | `sys_spawn` 禁止。**`90_status.md` 本体編集禁止**。`Acceptance` 記入禁止。期待値改ざん・テスト skip 化禁止 | 指定 WP/REQ 実装、自己確認実施、`progress/<cardId>.md` 作成、`sys_jj_diff` 非 empty 確認→`review` |
| **`acceptance`** | 独立受け入れ判定（`E1`〜`EX`）＋ `done` 済み receipt 回収＋ `90_status.md` 最終コンパイル（第 2 回）＋ `plan_index.md` 同期 | `docs/plan_*/90_status.md`、`docs/plan_*/env_manifest.md`（§5・§6）、`docs/plan_index.md`（完了処理に現行文書更新が含まれる場合のみ指定文書） | **`assignee` は全 WP 実装者および `plan` 著者と別人**。実装系 hook を積まない。製品コード・テストの改変禁止。`sys_spawn` 禁止。`progress/` 削除禁止 | 全対象 REQ の独立判定、全 `done` receipt の `changeId`⇄`jj log` 確定 `commitId` 照合・実行順転記、`state: done`（または `fail` 時の差し戻し/二次カード起票） |
| **`replan`** | 仕様・設計・WP の範囲限定改訂（`RP-xxx`）と例外コンパイル | `docs/plan_*/` 対象文書、`50_review_notes.md`（Light は `plan.md` Notes）、`90_status.md`（`RP-xxx` 反映のみ） | `sys_spawn` 禁止。既存 `progress/` 削除や旧履歴消去禁止。ID の別意味再利用禁止。`Acceptance` の勝手な `pass` 維持禁止 | `RP-xxx` 記録、対象文書改訂、影響 REQ の `unverified` 戻し（旧判定は履歴保持）、`90_status.md` 採用版更新→`reviewer` 承認 |

### 各 `Kind` の詳細ステップ

#### 3.1 `Kind: plan`（計画執筆・第 1 回コンパイル）
1. 共有ボードと既存コード・`sys_jj_status`・`exec_policy` 前提（Segment 0 の auto-allowed コマンド一覧）を確認する。必要なら Read-Only 調査や `sys_ask_persona` で事実確認する（分類 A）。利用者判断が必要な未決（分類 B）は `sys_request_input` で選択式カードを提示する。
2. `templates_plan.md` に従い、区分に応じた文書を `/workspace/docs/plan_YYYYMMDD_<suffix>/` へ執筆する。
   - **Light**: `plan.md` + `env_manifest.md` + `90_status.md`
   - **Full**: `10_claim.md` 〜 `60_review_packet.md`（複数 WP 時は `41_work_packages.md`、15KB 超仕様は `42_spec_*.md` 分割可）+ `env_manifest.md` + `90_status.md`
3. 各 WP に実行順・依存元 WP・変更対象・自己確認コマンドを明記し、`done` 統合後の `ready` 昇格順を定義する。
4. **第 1 回コンパイル**: `templates_receipt_90.md` に従い `90_status.md` を `state: ready`（全 REQ `Implementer state: todo`, `Acceptance: unverified`、**ライブ進捗ポインタ行** `docs/plan_*/progress/` 参照を含む）で初期化し、`/workspace/docs/plan_index.md` に該当行を登録する。
5. `reviewer` は上流 `ao-dev-reviewer` 6 観点（根拠と未決 A/B、REQ-設計 `[D-xxx]` 整合、代表シナリオ・反例・状態失効、確認可能性 `E1`〜`EX`、WP 粒度と `exec_policy` 適合、差分/RP 影響）で `Critical / Must-fix / Suggest` 判定を行う。

#### 3.2 `Kind: wp`（実装・receipt 出力）
1. 冒頭ヘッダの対象プラン文書（`30_requirement.md` / `40_specification.md` / `41_work_packages.md` または `plan.md`、`env_manifest.md`）と依存元 WP の `done` 統合状態（`sys_jj_log`）を確認する。
2. 指定範囲内で実装・テストを作成し、`sys_exec`（allowlist 単一バイナリ＋引数配列、シェル禁止）で自己確認を実行する。同一原因で 2 回詰まった場合は無理に期待値を改変せず、原因・試行・疑う外的要因を整理して `sys_report_blocked`（`blockerType: "replan_required"` 等）で上げる。
3. **`90_status.md` 本体は編集せず**、`/workspace/docs/plan_*/progress/<cardId>.md` に `templates_receipt_90.md` の **receipt 9 項目** を書き出す（`changeId` は `sys_jj_status` の不変な `change_id` を使い、`commitId` を書かない）。未実行の確認は `evidenceStatus` に未実行と理由を明示する。
4. `sys_jj_diff` で自チェンジが非 empty かつ範囲外変更なしを確認し、`review` へ上げる。

#### 3.3 `Kind: acceptance`（独立受け入れ・第 2 回コンパイル）
1. **独立性確認**: 自分が全 WP 実装者および `plan` 著者と別人であり、対象 WP カードがすべて `done` 統合済み（`sys_jj_status` / `sys_jj_conflicts` で `hasConflicts: false`）であることを確認する。
2. **receipt 回収と `changeId`⇄確定 `commitId` 照合**:
   - `docs/plan_*/progress/*.md` のうち **`done` 統合済みカードの receipt のみ** を回収する（未統合・破棄カードの receipt は取り込まない）。
   - 各 receipt の `changeId` を `sys_jj_log` と照合し、統合後の確定 `commitId`（および実行順・依存元 WP）を特定する。照合不能・欠落がある場合は勝手に推測せず `unverified` として記録する。
3. **独立検証の実施（`E1`〜`EX`）**:
   - `env_manifest.md` の対象 `commitId`・テスト資産件数を独立照合する。
   - 実装者の自己確認ログを根拠に流用せず、自身のセッションで `E1` 自動テスト独立再実行、`E2` 観測照合、`E3` `sys_read_lines` 実内容確認、`E4`/`EX` 条件確認を行う。
   - `EX` は「直接確認不能な理由＋代替確認結果＋残るリスク＋承認者」が揃っている場合のみ承認済み `EX` として受理する（承認未了は `human-pending`、代替不足は `unverified`）。
4. **第 2 回コンパイル（全対象 REQ が `pass` または承認済み `EX` のとき）**:
   - `90_status.md` に回収済み receipt の確定 `commitId`・実行順・依存元 WP を履歴節へ転記し、各 REQ の `Acceptance` 列を記載して `state: done` に更新する。
   - `env_manifest.md` §5（独立照合結果）・§6（変更履歴）を更新し、`/workspace/docs/plan_index.md` の `state: done`・`completed: YYYY-MM-DD` を同期する。
   - **`progress/` 配下の receipt ファイルは一次生証跡として削除せず保持する**。
   - 不合格（`fail`）・不足（`unverified` / `human-pending`）が残る場合は `state: done` にせず、§5 のレビュー fail ループに従って差し戻しまたは二次修正カードを起票する。

#### 3.4 `Kind: replan`（`RP-xxx` 改訂・例外コンパイル）
1. 累積 `RP` 上限（既定: ゴール全体で 2 回。ゴール不変の検証手段差し替えは数えない）を確認する。
2. `templates_plan.md` の `RP-xxx` 形式で、基準版・対象 REQ/`D-xxx`/WP・維持条件・理由・無効資産・改訂内容を `50_review_notes.md`（Light は `plan.md` Notes）へ記録し、計画文書を範囲限定で改訂する。
3. 例外コンパイルとして `90_status.md` へ `RP-xxx`・新採用計画版・影響 REQ の `Acceptance: unverified` 戻し（旧判定は履歴へ保持）のみを反映する。`progress/` の既存 receipt は削除しない。

---

## 4. `90_status.md` コンパイル原則（2 回＋例外 1 回）

並列カード編集による `90_status.md` の競合と `commitId` 自己参照矛盾を防ぐため、本体編集を以下に厳格限定します。

1. **第 1 回（`Kind: plan`）**: 計画確定時に `90_status.md` を `state: ready` で初期化し、ライブ進捗ポインタ行（`progress/` 参照案内）と全 REQ 初期表を書き、`plan_index.md` へ登録する。
2. **WP 実行中（`Kind: wp`）**: **`90_status.md` 本体は一切編集しない**。各カードは `docs/plan_*/progress/<cardId>.md`（1 カード 1 ファイル）へ receipt 9 項目のみを記録する。
3. **第 2 回（`Kind: acceptance`）**: `done` 統合済み receipt のみを回収し、`changeId`⇄`jj log` 確定 `commitId` 照合・実行順/依存元転記・独立 `Acceptance` 判定記入を行い、`state: done` と `plan_index.md` を一括更新する。
4. **唯一の例外（`Kind: replan`）**: `RP-xxx` 改訂の反映（採用版更新・影響 REQ の `unverified` 戻し・無効資産記録）に限って `90_status.md` 本体の更新を許可する。

---

## 5. レビュー `fail` 時のやり直しループ（一次／二次）

レビュー（`Kind: plan` / `wp` / `acceptance` / `replan`）または独立受け入れで `Critical` / `Must-fix` / `fail` が検出された場合、以下の二段階で対処します（任意改善 `Suggest` のみでは差し戻さない）。

### 一次ループ：同一カードの `review → in_progress` 差し戻し
- **手順**: `reviewer` は **具体的な不一致箇所・再現手順または根拠アンカー・解消条件を含むコメントを必須** で添え、`sys_board_transition(cardId, toState: "in_progress", comment: "...")` で差し戻す。
- **上限**: カード設定の `maxReworks`（既定 3、上流 REQ 差し戻し上限 3 と整合）の範囲内で修正→再確認→再度 `review` へ上げる。
- **receipt 更新**: `Kind: wp` の差し戻し再修正時は、同一 `docs/plan_*/progress/<cardId>.md` を最新の結果・`recordedAtUtc` で上書き更新し、`notes` に差し戻し対応の要約（デバッグ 4 行証跡等）を追記する。

### 二次ループ：修正用新規カードの起票（`Kind: replan` または後続 WP 修正カード）
一次ループで解けない場合は無理に同一カードへ詰め込まず、**修正用の新規カード** を起票します。

#### 一次 → 二次への切り替え判断基準（いずれか 1 つ該当で二次へ）
1. **反復上限到達**: 同一カードの差し戻しが `maxReworks` 上限（既定 3 回）に達した、または同一原因の修正に 2 回連続失敗した。
2. **スコープ・仕様・設計変更**: 合意済み `REQ-xx`・設計 `[D-xxx]`・共有 IF・WP 分割・`exec_policy` 前提の見直しが必要と判明した（→ **`Kind: replan`** を起票）。
3. **元カードが既に `done` 統合済み**: 後続の `Kind: acceptance` や他 WP で不具合・不足が見つかった（→ **`Kind: wp`（後続修正カード）** または仕様変更を伴うなら **`Kind: replan` → 修正 WP** を起票）。
4. **権限・担当分離が必要**: テスト環境分離や別専門ペルソナ担当が適切で、同一カードのまま進めると独立性・責務が崩れる。

#### 二次修正カード起票手順と必須テンプレート
1. 起票時は `templates_plan.md` §4 の **二次修正カード必須テンプレート** を使い、以下 3 点を必ず記載する。
   - **冒頭ヘッダ**: `Plan: /workspace/docs/plan_... | Kind: <replan|wp> | REQ-xx | WP-x | [D-xxx]` ＋ `Read skills: ao-dev-kanban`
   - **元カード参照**: 発端となった `cardId`・該当 `RV-xxx` / `Acceptance fail` 根拠・無効化した旧資産
   - **依存ゲート**: 「元カード（`<originCardId>`）が `done` 統合されるまで本カードを `ready` に昇格させない（`backlog` 作成→元 `done` 後に `ready`）」を明記する（`parentTaskId` に依存ゲートを肩代わりさせない）。
2. `Kind: replan` を起票した場合は、`replan` カードが `done` 統合されてから差分修正 WP カードを `ready` 昇格し、修正完了後に再度 `Kind: acceptance` で差分再判定を行う。

---

## 6. マウント確認手順とフォールバック

カードセッションから本スキルおよび参照テンプレートを読む際は、次の順で確認してください。

1. `sys_skill_list` を呼び出し、`ao-dev-kanban`（および参照したい上流 `ao-dev-*`）が表示されるか確認する。
2. 一覧に存在する場合は `sys_skill_read(name: "ao-dev-kanban")` で本文を読み、テンプレートは `sys_read_lines(path: "/skills/ao-dev-kanban/references/templates_plan.md")` 等で読む。
3. **見えない / マウント未設定の場合のフォールバック**: 自己判定で空振りにせず、リポジトリ内の実ファイルを直接 `sys_read_lines` で読む。
   - `/workspace/misc/skills/ao-dev-kanban/SKILL.md`
   - `/workspace/misc/skills/ao-dev-kanban/references/templates_plan.md`
   - `/workspace/misc/skills/ao-dev-kanban/references/templates_receipt_90.md`
   - 上流参照が必要な場合: `/workspace/misc/skills/ao-dev-{framework,plan,implement,reviewer,worker,acceptance}/SKILL.md` 等
4. なお、グループチャット等の減権セッションでは `required_capabilities: [read, vcsRead]` のスキルのみが可視化される仕様のため、`ao-dev-kanban` は減権セッションでも一覧に現れる設計です（ただし運用上、グループチャットでは本スキルを起動しません）。
