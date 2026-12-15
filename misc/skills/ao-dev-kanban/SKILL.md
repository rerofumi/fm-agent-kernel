---
name: ao-dev-kanban
description: Execute Light and Full ao-dev plan-document development natively on FM Agent OS Kanban cards (plan, wp, acceptance, replan) without sys_spawn, using per-card progress receipts and two-stage 90_status.md compilation.
required_capabilities: [read, vcsRead]
---
# ao-dev-kanban — カンバン前提プラン文書開発スキル（Light / Full 専用）

> **適用範囲**: 本スキルは **`card:*` 文脈かつ Light / Full のみ** を対象とします。**Patch は対象外**（従来カード＋統合要約のみで進める）。**グループチャットでは起動せず**、方針検討とカード起票までにとどめてください。
> **上流ピン留め（追従チェック担当: `@miyu`）**: 上流 `ao-dev-*` 参照版 `2026-12-15`（`misc/skills/ao-dev-{framework,plan,implement,explorer,reviewer,worker,acceptance}/SKILL.md`、`ao-dev-framework/references/{common_rules,documents_and_90,env_manifest_and_exec,replan_and_rollback}.md`）。
> **本改訂の位置づけ（暫定措置）**: 本改訂は **②（`BoardCoordinator` によるカード `done` 時の自動本流統合フック）実装までの暫定措置** であり、②の起票・実装を前提とします。ユーザーの本来要件は「カードが `done` になったら本流へ自動統合されること」ですが、**現時点では `BoardCoordinator` の自動本流統合フックは未実装（機能拡張待ち）** です。未実装の間は、本流統合が完了していない案件を `state: accepting` のまま閉じず、依存ゲートも閉じない運用を徹底します。

## 1. 位置づけ・権限・用語定義・不変原則

- **目的**: 上流 `ao-dev-*` 7 本（無改変で参照用保持）と **出力書式（`REQ`/`D`/`WP`/`RP`、`90_status.md`、`plan_index.md`、証跡区分 `E1`〜`E3`/`E4`/`EX`）を完全互換** に保ちつつ、実行モデルだけを `acp_kanban_app` ネイティブ（カード単位＋職務分掌）へ置き換える単一ブリッジスキルです。
- **権限の委譲（重要）**: frontmatter は `required_capabilities: [read, vcsRead]` のみを要求し、`writeCow` や `procSpawn` を要求しません（減権セッションや review / acceptance 文脈で `EPERM` を踏まないため）。実際のファイル編集・コマンド実行・カード遷移の可否は **各カード本来の `cspace` に委ねます**。
- **マウント前提**: 起動時の `--skills-dir` には親ディレクトリ `misc/skills` を指定してください（ローダは直下 1 階層のみ走査するため、`misc/skills/ao-dev-kanban` や `misc/skills/ao-dev-framework` の直接指定では 0 件になります）。新規スキル統合直後は `/reload` または新規セッション起動で `sys_skill_list` に現れます（§6 参照）。
- **参照テンプレート（2 本）**:
  - 計画・WP・再計画テンプレート: `/skills/ao-dev-kanban/references/templates_plan.md`（見えない場合は `/workspace/misc/skills/ao-dev-kanban/references/templates_plan.md` を直接 `sys_read_lines`）
  - receipt・`90_status.md`・`plan_index.md` テンプレート: `/skills/ao-dev-kanban/references/templates_receipt_90.md`（同フォールバック可）

### 用語分離（最重要：`カード done` ≠ `本流統合済み`）

曖昧な「done 統合」は使用せず、次の 2 状態を厳密に分離して扱います。

- **カード `done`（独立承認）**: カンバンカード上で `reviewer` が独立承認し、カード状態が `done` へ遷移した状態。成果物は依然としてカードの隔離ワークスペース／隔離チェンジに留まり、**本流 `@` へのマージ・確定を意味しません**。
- **本流統合済み**: 対象カードの `changeId`（または統合後の確定 `commitId`）が **本流 `@` の履歴に含まれていることを `sys_jj_log` / `sys_jj_diff` で機械確認できる状態**（かつ `sys_jj_conflicts` で `hasConflicts: false`）。

### 本流統合の原則と現行未実装の扱い

- **原則（本来要件）**: 本流統合は **システム／本流メインセッション側の自動工程** とします。カード `done`（独立承認）をトリガーに、統合役（`BoardCoordinator` の自動本流統合フック／本流セッションの Ring 2 `LeadAgent` 相当）が `sys_jj_integrate` → 競合/テスト確認 → `sys_tx_squash` を自動実施し、確定 `commitId` と統合後検証結果を `90_status.md` へ反映して完了を閉じます。
- **人間手作業の非必須化**: 人間による `jj new` 等の手作業マージを通常フローの必須手順にしてはなりません（初回スキル導入時の手動本線化はあくまで当時の経緯実績に留める）。自動統合が失敗・不能な場合の受け皿は人間への手作業割り当てではなく **`blocked` / `needs_input` への明示エスカレーション** とします。
- **現行未実装（機能拡張待ち）と暫定運用**: 現時点では `BoardCoordinator` のカード `done` 時自動本流統合フックは **未実装（機能拡張待ち）** です（現行の `done` 遷移時処理は学習フックとチャット通知まで）。したがって、動かない自動統合を既成事実として先へ進んではならず、**依存ゲートおよび全体完了は `sys_jj_log` / `sys_jj_diff` による本流統合の機械確認が取れるまで閉じません**。未統合のまま放置せず、確認不能時は即座に `blocked` / `needs_input` へエスカレーションします（本改訂は②実装までの暫定措置であり、②の起票・実装を前提とします）。

### 厳守する 4 原則

1. **カード内 `sys_spawn` 禁止**: すべての `Kind` で子プロセス起動を行わない。
   - 調査（上流 `ao-dev-explorer` 相当）→ 事前のグループチャット検討＋カード内の Read-Only 調査（`sys_glob` / `sys_grep` / `sys_read_lines` / `sys_jj_*`）および必要時の `sys_ask_persona` 相談へ置き換える。
   - 独立計画レビュー（上流 `ao-dev-reviewer` 相当）→ カンバンの **別ペルソナ `reviewer`** によるカードレビューへ委譲する。
   - 独立受け入れ（上流 `ao-dev-acceptance` 相当）→ **別カード（`Kind: acceptance`）＋全 WP 実装者および `plan` 著者と別人の `assignee`** へ委譲する。
2. **ゴール不変（基準緩和の禁止）**: 検証手段の差し替えはあっても、合意済みの受入条件・証跡区分（`E1`〜`E3`/`E4`/`EX`）・完了条件（**全対象 REQ が独立 `pass` または承認済み `EX`、かつ本流統合確定済み**）を緩めない。自己確認の緑で `Acceptance: pass` にしない。
3. **依存ゲートは「カード `done` かつ 本流統合済み」＋ `ready` 昇格で表現（`parentTaskId` をゲートにしない）**: カンバンの `parentTaskId` は Stacked Changes の系譜情報であり実行ゲートではない。並列衝突を避ける実行順はチケットの `ready` 昇格タイミングで制御し、**卒業カード（`Kind: plan`）→ WP、先行 WP → 後続 WP、全 WP → `Kind: acceptance`、および `Kind: replan` → 修正 WP のすべてについて、依存元が「カード `done`（独立承認）かつ 本流統合済み（`sys_jj_log` / `sys_jj_diff` で本流履歴に `changeId` / 確定 `commitId` が入っていることを機械確認）」になるまで後続カードを `ready` に昇格させない**。未統合のまま依存ゲートを閉じず、確認できない場合は放置せず `blocked` / `needs_input` へエスカレーションする。
4. **仮想パスと保護領域**: すべてのパスは `/workspace/...` を使用し、`.jj` / `.git` / `.agent_os` / `.env*` は読み書きしない。生 `git` / `jj` コマンドは禁止（`sys_jj_*` を使用）。未実行・未検証の項目は伏せず「未実行 / 未検証（理由）」と明記する。

---

## 2. 全体フロー（4 段階＋本流統合確定）と `Kind` 識別

1. **方針検討（グループチャット）**: 共有ボードに書きつつ討論し、目的・範囲・未決（A/B）・区分（Light / Full）を固める（ここでは本スキルを起動しない）。
2. **卒業ゲート（`Kind: plan` カード）**: 共有ボードの内容を `/workspace/docs/plan_YYYYMMDD_<suffix>/` へ展開し、`reviewer` の独立レビューを経て **カード `done`（独立承認）かつ 本流統合済み** とする。
3. **依存順 WP 進行（`Kind: wp` カード群）**: 卒業カードが **カード `done` かつ 本流統合済み** であることを `sys_jj_log` で機械確認してから依存順で `ready` 昇格し、各カード完了時に `progress/<cardId>.md` へ receipt を残す（`90_status.md` 本体は触らない）。後続 WP も先行 WP の **カード `done` かつ 本流統合済み** を確認してから `ready` 昇格する。
4. **独立受け入れ＆節目コンパイル（`Kind: acceptance` カード）→ 本流統合確定**: 全対象 WP が **カード `done` かつ 本流統合済み** であることを確認後、独立検証を実施して receipt を一括回収し、`90_status.md` を **`state: accepting`**（本流統合待ち・対象 `changeId` リスト明記、`plan_index.md` の `completed` は `—` のまま）として集約する。その後、本流統合（自動本流統合フックまたは本流セッションによる `sys_jj_integrate` → 統合後検証 → `sys_tx_squash`）が確定した時点で初めて `90_status.md` を **`state: done`**、`/workspace/docs/plan_index.md` の `state: done`・`completed: YYYY-MM-DD` として閉じる（`Kind: acceptance` カード自身も隔離ワークスペースで動くため、カード単体で `state: done` に閉じない）。

### 上流対応メモ（追従チェック担当: `@miyu`）

| `ao-dev-kanban` 工程 | 上流 `ao-dev-implement` 該当工程（参照版 `2026-12-15`） | 差分・追従観点 |
| --- | --- | --- |
| `Kind: acceptance`（`state: accepting` 集約）＋ 本流統合確定（`sys_jj_integrate` → 統合後検証 → `sys_tx_squash` → `state: done`） | `ao-dev-implement` 終盤（Step I-5 独立受け入れ〜Step I-7 完了処理・`90_status.md`/`plan_index.md` 同期・`sys_tx_squash`） | カードは隔離 WS のため 2 段階化。②自動本流統合フック実装時に本流側確定経路と `state` 遷移の整合を `@miyu` が追従確認する |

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
| **`plan`** | 共有ボード→計画文書展開、`env_manifest.md`、`90_status.md` 初期化（第 1 回コンパイル）、`plan_index.md` 登録 | `docs/plan_*/` 一式、`docs/plan_index.md` | `sys_spawn` 禁止。製品コード編集禁止。自己レビュー禁止（別ペルソナ `reviewer` 必須）。未決 B や `未確定` REQ を残して `ready` にしない | 全必須文書作成、ライブ進捗ポインタ入り `90_status.md`（`state: ready`）初期化、`reviewer` 承認→カード `done` かつ 本流統合済み（未統合時は後続を `ready` に上げずエスカレーション） |
| **`wp`** | 対象 WP の実装・テスト作成・自己確認、receipt 9 項目保存 | 計画指定の製品・テストファイル、`docs/plan_*/progress/<cardId>.md` | `sys_spawn` 禁止。**`90_status.md` 本体編集禁止**。`Acceptance` 記入禁止。期待値改ざん・テスト skip 化禁止 | 指定 WP/REQ 実装、自己確認実施、`progress/<cardId>.md` 作成、`sys_jj_diff` 非 empty 確認→`review`→カード `done` かつ 本流統合済み |
| **`acceptance`** | 独立受け入れ判定（`E1`〜`EX`）＋ 本流統合済み receipt 回収＋ `90_status.md` 集約コンパイル（第 2 回：`state: accepting`）＋ 本流統合待ち対象 `changeId` リスト整理 | `docs/plan_*/90_status.md`、`docs/plan_*/env_manifest.md`（§5・§6）、`docs/plan_index.md`（`state: accepting` まで。完了処理に現行文書更新が含まれる場合のみ指定文書） | **`assignee` は全 WP 実装者および `plan` 著者と別人**。実装系 hook を積まない。製品コード・テストの改変禁止。`sys_spawn` 禁止。`progress/` 削除禁止。**本流統合未確定のまま `state: done` / `completed` を閉じない** | 全対象 REQ の独立判定、全本流統合済み receipt の `changeId`⇄`jj log` 確定 `commitId` 照合・実行順転記、`90_status.md` を `state: accepting`（本流統合待ち・対象 `changeId` リスト明記）へ更新（`fail` 時は差し戻し/二次カード起票）。その後、本流統合確定時に `state: done`＋`plan_index.md` の `completed` を閉じる |
| **`replan`** | 仕様・設計・WP の範囲限定改訂（`RP-xxx`）と例外コンパイル | `docs/plan_*/` 対象文書、`50_review_notes.md`（Light は `plan.md` Notes）、`90_status.md`（`RP-xxx` 反映のみ） | `sys_spawn` 禁止。既存 `progress/` 削除や旧履歴消去禁止。ID の別意味再利用禁止。`Acceptance` の勝手な `pass` 維持禁止 | `RP-xxx` 記録、対象文書改訂、影響 REQ の `unverified` 戻し（旧判定は履歴保持）、`90_status.md` 採用版更新→`reviewer` 承認→カード `done` かつ 本流統合済み |

### 各 `Kind` の詳細ステップ

#### 3.1 `Kind: plan`（計画執筆・第 1 回コンパイル）
1. 共有ボードと既存コード・`sys_jj_status`・`exec_policy` 前提（Segment 0 の auto-allowed コマンド一覧）を確認する。必要なら Read-Only 調査や `sys_ask_persona` で事実確認する（分類 A）。利用者判断が必要な未決（分類 B）は `sys_request_input` で選択式カードを提示する。
2. `templates_plan.md` に従い、区分に応じた文書を `/workspace/docs/plan_YYYYMMDD_<suffix>/` へ執筆する。
   - **Light**: `plan.md` + `env_manifest.md` + `90_status.md`
   - **Full**: `10_claim.md` 〜 `60_review_packet.md`（複数 WP 時は `41_work_packages.md`、15KB 超仕様は `42_spec_*.md` 分割可）+ `env_manifest.md` + `90_status.md`
3. 各 WP に実行順・依存元 WP・変更対象・自己確認コマンドを明記し、**依存元が「カード `done` かつ 本流統合済み」** であることを確認してからの `ready` 昇格順を定義する（`parentTaskId` をゲートにしない）。
4. **第 1 回コンパイル**: `templates_receipt_90.md` に従い `90_status.md` を `state: ready`（全 REQ `Implementer state: todo`, `Acceptance: unverified`、**ライブ進捗ポインタ行** `docs/plan_*/progress/` 参照、および本流統合状態欄の初期値 `未統合` を含む）で初期化し、`/workspace/docs/plan_index.md` に該当行を登録する（`completed` は `—`）。
5. `reviewer` は上流 `ao-dev-reviewer` 6 観点（根拠と未決 A/B、REQ-設計 `[D-xxx]` 整合、代表シナリオ・反例・状態失効、確認可能性 `E1`〜`EX`、WP 粒度と `exec_policy` 適合、差分/RP 影響）で `Critical / Must-fix / Suggest` 判定を行う。
6. 卒業カードが `reviewer` 承認でカード `done` になった後、後続 WP を `ready` 昇格する前に本流履歴へ統合されたことを `sys_jj_log` / `sys_jj_diff` で機械確認する。現行は自動本流統合フック未実装のため、未統合のまま確認できない場合はゲートを閉じず `blocked` / `needs_input` へエスカレーションする。

#### 3.2 `Kind: wp`（実装・receipt 出力）
1. 冒頭ヘッダの対象プラン文書（`30_requirement.md` / `40_specification.md` / `41_work_packages.md` または `plan.md`、`env_manifest.md`）と依存元（卒業カードおよび先行 WP）が **カード `done` かつ 本流統合済み** であることを `sys_jj_log` / `sys_jj_diff` で機械確認する。依存元が未統合で確認できない場合は着手・ゲート通過を強行せず、`sys_report_blocked`（`blockerType: "dependency"`）等でエスカレーションする。
2. 指定範囲内で実装・テストを作成し、`sys_exec`（allowlist 単一バイナリ＋引数配列、シェル禁止）で自己確認を実行する。同一原因で 2 回詰まった場合は無理に期待値を改変せず、原因・試行・疑う外的要因を整理して `sys_report_blocked`（`blockerType: "replan_required"` 等）で上げる。
3. **`90_status.md` 本体は編集せず**、`/workspace/docs/plan_*/progress/<cardId>.md` に `templates_receipt_90.md` の **receipt 9 項目** を書き出す（`changeId` は `sys_jj_status` の不変な `change_id` を使い、`commitId` を書かない）。未実行の確認は `evidenceStatus` に未実行と理由を明示する。
4. `sys_jj_diff` で自チェンジが非 empty かつ範囲外変更なしを確認し、`review` へ上げる。

#### 3.3 `Kind: acceptance`（独立受け入れ・第 2 回コンパイル → 本流統合確定）
1. **独立性と依存ゲートの機械確認**: 自分が全 WP 実装者および `plan` 著者と別人であり、全対象 WP カードが **カード `done`（独立承認）かつ 本流統合済み**（`sys_jj_log` / `sys_jj_diff` で対象 `changeId` / 確定 `commitId` が本流履歴に入っており、`sys_jj_conflicts` で `hasConflicts: false`）であることを確認する。未統合の WP が残っている場合は依存ゲートを閉じず、放置せず `blocked` / `needs_input` へエスカレーションする。
2. **receipt 回収と `changeId`⇄確定 `commitId` 照合**:
   - `docs/plan_*/progress/*.md` のうち **カード `done` かつ 本流統合済みカードの receipt のみ** を回収する（未統合・破棄カードの receipt は取り込まない）。
   - 各 receipt の `changeId` を `sys_jj_log` と照合し、本流統合後の確定 `commitId`（および実行順・依存元 WP）を特定する。照合不能・欠落がある場合は勝手に推測せず `unverified` として記録する。
3. **独立検証の実施（`E1`〜`EX`）**:
   - `env_manifest.md` の対象 `commitId`・テスト資産件数を独立照合する。
   - 実装者の自己確認ログを根拠に流用せず、自身のセッションで `E1` 自動テスト独立再実行、`E2` 観測照合、`E3` `sys_read_lines` 実内容確認、`E4`/`EX` 条件確認を行う。
   - `EX` は「直接確認不能な理由＋代替確認結果＋残るリスク＋承認者」が揃っている場合のみ承認済み `EX` として受理する（承認未了は `human-pending`、代替不足は `unverified`）。
4. **第 2 回コンパイル・第 1 段階（`Kind: acceptance` カード内：全対象 REQ が `pass` または承認済み `EX` のとき）**:
   - `90_status.md` に回収済み receipt の確定 `commitId`・実行順・依存元 WP を履歴節へ転記し、各 REQ の `Acceptance` 列を記載する。
   - `Kind: acceptance` カード自身も隔離ワークスペースで実行されるため、**ここでは `state: done` にせず `state: accepting` とし、本流統合状態欄（6 項目）に「統合状態: 待ち」および本流統合待ちの対象 `changeId` リスト（本 `acceptance` カード自身を含む）を明記する**。
   - `env_manifest.md` §5（独立照合結果）・§6（変更履歴）を更新する。`/workspace/docs/plan_index.md` は `state: accepting`・`completed: —` のままとし、完了日付はまだ記入しない。
   - **`progress/` 配下の receipt ファイルは一次生証跡として削除せず保持する**。
   - 不合格（`fail`）・不足（`unverified` / `human-pending`）が残る場合は `state: done` にせず、§5 のレビュー fail ループに従って差し戻しまたは二次修正カードを起票する。
5. **本流統合確定・第 2 段階（システム自動本流統合フック／本流セッション側）**:
   - **原則**: `Kind: acceptance` のカード `done`（独立承認）後、システム（②自動本流統合フック）または本流メインセッションの Ring 2 `LeadAgent` が対象 `changeId` を `sys_jj_integrate` → 競合確認（`sys_jj_conflicts`）・統合後検証 → `sys_tx_squash` で本流 `@` へ確定する。
   - **統合後検証チェック**: 本流の `sys_jj_diff` で想定ファイルのみが変更されていること、上流 `ao-dev-*` が無改変であること、および新規・改訂スキル統合時は `/reload` または新規セッションで `sys_skill_list` にマウント可視であることを確認する。
   - **最終クローズ**: 本流統合と統合後検証が確定した時点で、`90_status.md` の本流統合状態 6 項目（統合状態=`統合済み`、対象 `changeId`、確定 `commitId`、統合手段、統合者、統合後検証結果）を最終更新し、`state: done` および `/workspace/docs/plan_index.md` の `state: done`・`completed: YYYY-MM-DD` を閉じる。
   - **現行未実装時の扱い**: `BoardCoordinator` の自動本流統合フックが未実装の間、または自動統合が失敗した場合は、`state: accepting` のまま閉じず（人間へ手作業マージを必須割り当てせず）、`blocked` / `needs_input` へ明示エスカレーションする。これにより、`90_status.md` が本流で更新されないまま完了扱いになる事故を防ぐ。

#### 3.4 `Kind: replan`（`RP-xxx` 改訂・例外コンパイル）
1. 累積 `RP` 上限（既定: ゴール全体で 2 回。ゴール不変の検証手段差し替えは数えない）を確認する。
2. `templates_plan.md` の `RP-xxx` 形式で、基準版・対象 REQ/`D-xxx`/WP・維持条件・理由・無効資産・改訂内容を `50_review_notes.md`（Light は `plan.md` Notes）へ記録し、計画文書を範囲限定で改訂する。
3. 例外コンパイルとして `90_status.md` へ `RP-xxx`・新採用計画版・影響 REQ の `Acceptance: unverified` 戻し（旧判定は履歴へ保持）のみを反映する。`progress/` の既存 receipt は削除しない。
4. 改訂後の差分修正 WP は、本 `replan` カードが **カード `done` かつ 本流統合済み** であることを `sys_jj_log` で機械確認してから `ready` 昇格する。

---

## 4. `90_status.md` コンパイル原則（2 回＋例外 1 回）と上流互換 `state` 遷移

並列カード編集による `90_status.md` の競合と `commitId` 自己参照矛盾、および隔離ワークスペースのまま完了扱いになる事故を防ぐため、本体編集と `state` 遷移を以下に厳格限定します。`state` 語彙は上流 `ao-dev-framework` と完全互換とし、独自の `pending_integration` 等は新設しません。

1. **第 1 回（`Kind: plan`）**: 計画確定時に `90_status.md` を `state: ready`（上流の計画確定ゲート相当）で初期化し、ライブ進捗ポインタ行（`progress/` 参照案内）・本流統合状態欄（初期値 `未統合`）・全 REQ 初期表を書き、`plan_index.md` へ登録する（`completed: —`）。
2. **WP 実行中（`Kind: wp`）**: **`90_status.md` 本体は一切編集しない**。各カードは `docs/plan_*/progress/<cardId>.md`（1 カード 1 ファイル）へ receipt 9 項目のみを記録する。
3. **第 2 回（`Kind: acceptance` → 本流統合確定の 2 段階）**:
   - **集約段階（`Kind: acceptance` カード内）**: カード `done` かつ 本流統合済みの receipt のみを回収し、`changeId`⇄`jj log` 確定 `commitId` 照合・実行順/依存元転記・独立 `Acceptance` 判定記入を行う。全対象 REQ が `pass`（または承認済み `EX`）に揃ったら、独自 `state` を作らず **`state: accepting`** とし、本文の本流統合状態 6 項目に「統合状態: 待ち」および本流統合待ちの対象 `changeId` リストを明記する（この時点では `plan_index.md` の `completed` は `—` のまま未記入とする）。
   - **確定段階（本流統合確定後）**: システム（②自動本流統合フック）または本流メインセッションによる本流統合（`sys_jj_integrate` → 統合後検証 → `sys_tx_squash`）が確定した後にのみ、`90_status.md` の本流統合状態 6 項目を `統合済み`・確定 `commitId`・検証結果で閉じ、**`state: done`** と `/workspace/docs/plan_index.md` の `state: done`・`completed: YYYY-MM-DD` を確定する。自動本流統合フック未実装の間は `state: accepting` のまま閉じず、`blocked` / `needs_input` へエスカレーションする。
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
3. **元カードが既にカード `done` かつ 本流統合済み**: 後続の `Kind: acceptance` や他 WP で不具合・不足が見つかった（→ **`Kind: wp`（後続修正カード）** または仕様変更を伴うなら **`Kind: replan` → 修正 WP** を起票）。
4. **権限・担当分離が必要**: テスト環境分離や別専門ペルソナ担当が適切で、同一カードのまま進めると独立性・責務が崩れる。

#### 二次修正カード起票手順と必須テンプレート
1. 起票時は `templates_plan.md` §4 の **二次修正カード必須テンプレート** を使い、以下 3 点を必ず記載する。
   - **冒頭ヘッダ**: `Plan: /workspace/docs/plan_... | Kind: <replan|wp> | REQ-xx | WP-x | [D-xxx]` ＋ `Read skills: ao-dev-kanban`
   - **元カード参照**: 発端となった `cardId`・該当 `RV-xxx` / `Acceptance fail` 根拠・無効化した旧資産
   - **依存ゲート**: 「元カード（`<originCardId>`）が **カード `done`（独立承認）かつ 本流統合済み**（`sys_jj_log` / `sys_jj_diff` で機械確認）になるまで本カードを `ready` に昇格させない（`backlog` 作成→本流統合確認後に `ready`、未確認時は `blocked` / `needs_input` へエスカレーション）」を明記する（`parentTaskId` に依存ゲートを肩代わりさせない）。
2. `Kind: replan` を起票した場合は、`replan` カードが **カード `done` かつ 本流統合済み** であることを `sys_jj_log` で機械確認してから差分修正 WP カードを `ready` 昇格し、修正完了後に再度 `Kind: acceptance` で差分再判定を行う。

---

## 6. マウント確認手順とフォールバック

カードセッションから本スキルおよび参照テンプレートを読む際は、次の順で確認してください。

1. `sys_skill_list` を呼び出し、`ao-dev-kanban`（および参照したい上流 `ao-dev-*`）が表示されるか確認する。
   - ※ 新規スキルや改訂スキルの本流統合直後は、同一セッションのキャッシュに残らない場合があるため **`/reload` または新規セッション起動** を行ってから `sys_skill_list` でマウント可視性を確認してください。
2. 一覧に存在する場合は `sys_skill_read(name: "ao-dev-kanban")` で本文を読み、テンプレートは `sys_read_lines(path: "/skills/ao-dev-kanban/references/templates_plan.md")` 等で読む。
3. **見えない / マウント未設定の場合のフォールバック**: 自己判定で空振りにせず、リポジトリ内の実ファイルを直接 `sys_read_lines` で読む。
   - `/workspace/misc/skills/ao-dev-kanban/SKILL.md`
   - `/workspace/misc/skills/ao-dev-kanban/references/templates_plan.md`
   - `/workspace/misc/skills/ao-dev-kanban/references/templates_receipt_90.md`
   - 上流参照が必要な場合: `/workspace/misc/skills/ao-dev-{framework,plan,implement,reviewer,worker,acceptance}/SKILL.md` 等
4. なお、グループチャット等の減権セッションでは `required_capabilities: [read, vcsRead]` のスキルのみが可視化される仕様のため、`ao-dev-kanban` は減権セッションでも一覧に現れる設計です（ただし運用上、グループチャットでは本スキルを起動しません）。
