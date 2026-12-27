---
name: ao-dev-kanban
description: Execute Light and Full ao-dev plan-document development natively on FM Agent OS Kanban cards (plan, wp, acceptance, replan), replacing workspace sys_spawn with dependsOnCardIds orchestration, per-card progress receipts, plan-document maintenance, BoardMainlineIntegrator auto-merge, and PlanStatusMainlineFinalizer.
required_capabilities: [read, vcsRead]
---
# ao-dev-kanban — カンバン前提プラン文書開発スキル（Light / Full 専用）

> **適用範囲**: 本スキルは **`card:*` 文脈かつ Light / Full のみ** を対象とします。**Patch は対象外**（従来単発カード運用とし、本スキルや `progress/<cardId>.md`・`Kind: acceptance` 別カードは必須にしません。ただし、ランタイム側の `done` 時自動本流マージ・中間 `empty` 掃除・コンフリクト保護・`ws-card-*` 自動回収は Patch 通常カードにも同様に適用されます）。**グループチャット相談ターンでは起動せず**、要件・方針を固めてカード一括起票を行うまでにとどめてください。
> **上流互換基準**: 上流 `ao-dev-*` スキル群（`ao-dev-framework`, `ao-dev-plan`, `ao-dev-implement`, `ao-dev-explorer`, `ao-dev-reviewer`, `ao-dev-worker`, `ao-dev-acceptance`）と出力書式互換を保ちます。

## 1. 位置づけ・権限・用語定義・自動本流統合・4 原則

- **目的**: 上流 `ao-dev-*` 7 本と **出力書式（`REQ`/`D`/`WP`/`RP`、`90_status.md`、`plan_index.md`、証跡区分 `E1`〜`E3`/`E4`/`EX`）を完全互換** に保ちつつ、実行モデルを FM Agent OS カンバンネイティブ（カード単位＋職務分掌＋自動本流統合パイプライン）へ最適化した単一ブリッジスキルです。
- **権限の委譲（重要）**: frontmatter は `required_capabilities: [read, vcsRead]` のみを要求し、`writeCow` や `procSpawn` を要求しません（減権セッションや review / acceptance 文脈で `EPERM` を踏まないため）。実際のファイル編集・コマンド実行・カード遷移の可否は **各カード本来の `cspace` に委ねます**。
- **参照テンプレート（2 本）**:
  - 計画・WP・再計画テンプレート: `/skills/ao-dev-kanban/references/templates_plan.md`
  - receipt・`90_status.md`・`plan_index.md` テンプレート: `/skills/ao-dev-kanban/references/templates_receipt_90.md`

### 用語分離とシステム自動本流統合パイプライン

- **カード `done`（独立承認）**: カンバンカード上で `reviewer` が独立承認し、カード状態が `done` へ遷移した状態。遷移自体は即座に返却されます。
- **本流統合済み（`BoardMainlineIntegrator`）**: `done` 遷移直後に非同期起動する `BoardMainlineIntegrator` が、単一 `.jj/repo` 単位の FIFO 直列キューで対象カードチェンジを `jj new` ベースにより本流 `@` へ自動マージ（途中に挟まる不要な中間 `empty` コミットを自動掃除し、ファイル変更ゼロのカードは `skipped_empty` として処理）し、`integratedCommitId` が確定した状態（`hasConflicts: false`）。
- **`PlanStatusMainlineFinalizer`（`Kind: acceptance` の 2 段階自動クローズ）**: `Kind: acceptance` カードが `done` 承認され本流マージされた直後に、LLM を介さない決定論的な `PlanStatusMainlineFinalizer` が全対象 `changeId` 本流到達・全 `今回実装` REQ `pass`・無競合を機械検証し、本流上で `90_status.md`（`state: done`＋本流統合状態 6 項目）と `docs/plan_index.md`（`state: done`＋`completed: YYYY-MM-DD`）を専用コミットで自動確定します。
- **`ws-card-*` 自動アーカイブ回収**: `done`・本流統合確定・本流履歴到達・（`acceptance` は Finalizer 完了）・未アーカイブ子孫 0 件・アクティブ実行 0 件の 6 条件 AND を満たした時点で、システムがチェンジを破棄せずに隔離ワークスペース `ws-card-<cardId>` を自動アーカイブ回収します（Stacked 親カードは子カード完了後に連鎖回収されます）。
- **人間手作業の非必須化**: 通常の本流マージ・中間 `empty` 掃除・WS 回収に人間の生 `jj` 手作業は不要です。コンフリクトや検証不備が発生した場合は、本流 `@` を `jj op restore` で無傷保護したままカードが `conflict` / `needs_input` / `blocked` へ自動遷移・通知されます（§5 参照）。

### 厳守する 4 原則

1. **ワークスペース系 `sys_spawn` の禁止と無菌 Web 調査の切り分け**:
   - 実装・ローカル調査・レビュー・受け入れの子プロセス起動（`workspace_worker` / `explorer` 等）は行わず、カンバンカードと別ペルソナへ委譲します。
     - ローカル調査（上流 `ao-dev-explorer` 相当）→ 事前のグループチャット検討＋カード内の Read-Only 調査（`sys_glob` / `sys_grep` / `sys_read_lines` / `sys_jj_*`）・`sys_ask_persona` 相談・必要時の調査 WP カード（`Kind: wp`）。
     - 独立計画/WP レビュー（上流 `ao-dev-reviewer` 相当）→ カンバンの **別ペルソナ `reviewer`** によるカードレビュー。
     - 独立受け入れ（上流 `ao-dev-acceptance` 相当）→ **別カード（`Kind: acceptance`）＋全 WP 実装者および `plan` 著者と別人の `assignee`**。
   - **唯一の例外（外部一次資料調査）**: FM Agent OS の `Workspace ⊕ Net` 隔離により `/workspace` マウントセッションからは `sys_web_search` / `sys_web_fetch` を直接呼べないため、外部 API・SDK・仕様の一次資料確認が必要な場合に限り、無菌 `sys_spawn(profile: "web_researcher", ...)`（または許可済み外部検索 MCP）の使用を認めます（秘密情報や生の内部コードを `taskPrompt` に含めないこと）。
2. **ゴール不変（基準緩和の禁止）**: 検証手段の差し替えはあっても、合意済みの受入条件・証跡区分（`E1`〜`E3`/`E4`/`EX`）・完了条件（**全対象 REQ が独立 `pass` または承認済み `EX`、かつ本流統合確定済み**）を緩めません。自己確認の緑で `Acceptance: pass` にしません。
3. **実行依存ゲートは `dependsOnCardIds` ＋ 自動 `ready` 昇格 ＋ 未着手ルート最新本流追従（`parentTaskId` をゲートにしない）**:
   - `parentTaskId` は Stacked Changes の VCS 系譜情報であり、実行順序ゲートではありません。
   - 実行順序の依存関係は **`dependsOnCardIds`** で指定します（`kanban_dispatch_card(dependsOnCardIds: [...])` やボードのカード起票操作）。
   - 要件確定後、リーダ（または人間）は `Kind: plan`、`dependsOnCardIds` を設定した `Kind: wp`、および `Kind: acceptance`（全 WP ID を `dependsOnCardIds` に指定）を **最初から一括起票** できます。ただし **グループチャット議論直後の起票では `Kind: plan` も含め `autoStart: false`（初期 `backlog`）を原則** とし、全員の決議事項がカード AC・共有ボードへ漏れなく反映されたことを確認してから `Kind: plan` を `ready` へ遷移させて着手します（合意確定済みの単独起票のみ初期 `ready` 可）。
   - 先行カードが **「カード `done` かつ 本流統合済み（`Kind: acceptance` は Finalizer 完了まで）」** を満たした瞬間、ランタイムが待機中の `backlog` カードを自動的に `backlog -> ready` へ昇格させ、未着手ルートカード（`parentTaskId == null` かつ初回着手）の作業チェンジを **その時点の最新確定本流ベースへ自動 `rebase` + `jj workspace update-stale`** してから起動します（人間や Bot が 1 枚ずつ `sys_jj_log` を目視確認して手動 `ready` 昇格する必要はありません）。
4. **仮想パスと保護領域**: すべてのパスは `/workspace/...` を使用し、`.jj` / `.git` / `.agent_os` / `.env*` は読み書きしません。生 `git` / `jj` コマンドは禁止（`sys_jj_*` を使用）。未実行・未検証の項目は伏せず「未実行 / 未検証（理由）」と明記します。

---

## 2. 全体フロー（4 段階＋自動本流確定）と `Kind` 識別

1. **方針検討（グループチャット）→ 一括起票（`autoStart: false` 原則）**:
   - 共有ボードに書きつつ討論し、目的・範囲・未決（A/B）・区分（Light / Full）を固めます（ここでは本スキルを起動しません）。**受け入れ時の人間確認は既定で「不要（自律完結）」** とし、ユーザーが明示的に要求した場合のみ人間確認ゲートを設けます。
   - 方針確定後、一括起票（議論直後の先走り起動を防ぐため **`Kind: plan` も含め `autoStart: false`（`backlog`）で起票し、全員の決議反映を確認してから `Kind: plan` を `ready` へ遷移**。先行依存を持つ `Kind: wp` 群および `Kind: acceptance` は `dependsOnCardIds` 付き `backlog` のまま待機）を行えます。
2. **計画ゲート（`Kind: plan` カード）**:
   - 共有ボードの内容を `/workspace/docs/plan_YYYYMMDD_<suffix>/` へ展開し、`90_status.md`（`state: ready`）と `plan_index.md` を初期化します。
   - `reviewer` 承認でカード `done` になると `BoardMainlineIntegrator` が自動で本流へマージし、`dependsOnCardIds: ["<planCardId>"]` の先頭 WP カードが自動で `ready` 昇格＋最新本流追従起動します。
3. **依存順 WP 進行（`Kind: wp` カード群）**:
   - 独立 WP は並列実行、依存 WP は先行カードの本流統合完了後に自動 `ready` 昇格・最新本流 `rebase` を経て着手します。
   - 各 WP が `docs/plan_*/` 配下で編集してよいのは自身の `progress/<cardId>.md`（receipt 9 項目）のみであり、**`90_status.md` 本体および共有計画文書（`40_specification.md` / `plan.md` / `env_manifest.md` 等）の編集は禁止** です。`reviewer` 承認 `done` 後に `BoardMainlineIntegrator` が自動本流マージ・中間 `empty` 掃除・条件充足時の `ws-card-*` 自動回収を実行します。
4. **独立受け入れ（`Kind: acceptance`）→ `PlanStatusMainlineFinalizer` 自動確定**:
   - 全対象 WP が本流統合完了すると `Kind: acceptance` が自動 `ready` 昇格・最新本流 `rebase` されて起動します。
   - `Kind: acceptance` カード内では全 `progress/*.md` を回収して独立検証を実施し、`90_status.md` を **`state: accepting`**（統合状態=`待ち`・対象 `changeId` リスト・各 REQ `Acceptance` 記入、`plan_index.md` は `accepting` / `—`）へ更新して `review -> done` へ提出します（**カード内で `state: done` や `plan_index.md` の完了日付を手動確定してはなりません**）。
   - `acceptance` カードが `done` 承認され本流マージされた直後、**`PlanStatusMainlineFinalizer`** が機械検証（前提・全対象 `changeId` 本流到達・全 `今回実装` REQ `pass`・無競合）を通過したうえで、本流上に専用コミットで `90_status.md`（`state: done`＋本流統合状態 6 項目確定）と `docs/plan_index.md`（`state: done`・`completed: YYYY-MM-DD`）を自動確定し、`ws-card-*` を自動回収します。

### カード冒頭ヘッダ規約（AC または Description 先頭 2 行・機械パース対象）

```text
Plan: docs/plan_YYYYMMDD_<suffix> | Kind: <plan|wp|acceptance|replan> | REQ-xx | WP-x | [D-xxx] [| Repeat: <n>/<max>]
Read skills: ao-dev-kanban
```

※ `AoDevCardHeader` パーサは `Plan: <planDir> | Kind: <plan|wp|acceptance|replan>` を先頭非空行から抽出し、先頭の `/workspace/` や `./` を `docs/plan_...` へ正規化します（`Plan: /workspace/docs/plan_... | Kind: ...` も同様に認識されます）。`Kind: plan` / `acceptance` / `replan` で WP が複数・全体対象の場合は `WP-all` 等と明記してください。二次ループで新規起票する修正 `wp`・再検証 `acceptance`・`replan` カードには末尾に **`| Repeat: <n>/3`**（`replan` は **`| Repeat: <m>/2`**）を必ず付与します（§5.1 参照）。

---

## 3. `Kind` 別ディスパッチ手順

| Kind | 役割 | 編集対象 | 禁止事項・独立性制約 | 完了条件 |
| --- | --- | --- | --- | --- |
| **`plan`** | 調査・`cheatsheet` 定着、計画文書展開、`env_manifest.md`、`90_status.md` 初期化（第 1 回コンパイル）、`plan_index.md` 登録 | `docs/plan_*/` 一式、`docs/plan_index.md`、必要時 `docs/cheatsheet/` | ワークスペース系 `sys_spawn` 禁止（無菌 `web_researcher` のみ例外）。製品コード編集禁止（一時試作は `.planworks/` のみとし完了前に破棄）。自己レビュー禁止（別ペルソナ `reviewer` 必須）。未決 B や `未確定` REQ を残して `ready` にしない | 全必須文書作成、`RV-xxx` 所見の `50_review_notes.md`（Light は `plan.md` Notes）記録と Full `60_review_packet.md` 同期、`90_status.md`（`state: ready`）初期化、`reviewer` 承認→`done`→本流統合完了 |
| **`wp`** | 対象 WP（実装・テスト・調査・現行文書/`cheatsheet` 反映）の遂行と Pre-Review Gate 自己確認、receipt 9 項目保存 | 計画指定の製品・テスト・現行文書/`cheatsheet` ファイル、`docs/plan_*/progress/<cardId>.md`（`docs/plan_*/` 内は自 receipt のみ） | ワークスペース系 `sys_spawn` 禁止。**`90_status.md` および計画正本文書（`plan.md` / `30`〜`60` 特に共有仕様書 `40_specification.md` / `env_manifest.md`）編集禁止**。`Acceptance` 記入禁止。期待値改ざん・テスト skip 化・計画正本との乖離黙殺禁止 | 指定 WP/REQ 遂行、Pre-Review Gate（テスト＋変更ファイル限定 lint/format 確認＋一時資産削除）、`progress/<cardId>.md` 作成、`sys_jj_diff` 非 empty かつ範囲外変更なし→`review`→`done`→自動本流統合完了 |
| **`acceptance`** | 独立受け入れ判定（`E1`〜`EX`）＋ 本流統合済み receipt 回収＋ `env_manifest.md` 最終照合＋ `90_status.md` 集約コンパイル（第 2 回：`state: accepting`） | `docs/plan_*/90_status.md`、`docs/plan_*/env_manifest.md`（§2・§3・§5・§6）、`docs/plan_index.md`（`state: accepting` まで） | **`assignee` は全 WP 実装者および `plan` 著者と別人**。実装系 hook を積まない。製品コード・テスト・現行文書の改変禁止（**`reviewer` は `sys_jj_diff` で変更が `docs/plan_*/` と `docs/plan_index.md` のみであることを必須確認**）。`progress/` 削除禁止。**`state: done` / `completed` を手動確定しない** | 全対象 REQ 独立判定（差分再判定時は無影響 REQ の保持根拠明記）、全 receipt `changeId`⇄`jj log` 確定 `commitId` 照合、`env_manifest.md` 更新、`90_status.md` を `state: accepting` へ更新→`review`→`done`→`PlanStatusMainlineFinalizer` 自動確定 |
| **`replan`** | 仕様・設計・WP（または検証手段）の範囲限定改訂（`RP-xxx`）、計画文書一括同期、例外コンパイル、未着手カード整理 | `docs/plan_*/` 対象文書一式（`41`・`50`・Full `60`・`env_manifest.md` §6）、`90_status.md`、`docs/plan_index.md` | ワークスペース系 `sys_spawn` 禁止。既存 `progress/` 削除や旧履歴消去禁止。ID の別意味再利用禁止。`Acceptance` の勝手な `pass` 維持禁止。累積 `RP` 上限（既定 2 回）超過の自動再計画禁止 | `RP-xxx` 記録、対象計画文書・WP 表・`60`・`plan_index.md` 一括同期、影響 REQ の `unverified` 戻しと累積カウント更新、待機中カードの `dependsOnCardIds` 張り替え/不要カード停止→`reviewer` 承認→`done`→自動本流統合完了 |

### 各 `Kind` の詳細ステップ

#### 3.1 `Kind: plan`（調査・計画執筆・第 1 回コンパイル）
1. **事前照合・3 段階調査・`cheatsheet` 定着・判断規律**:
   - 共有ボード・既存コード・`sys_jj_status`・既存 `/workspace/docs/cheatsheet/index.md`（版・環境が一致すれば再利用根拠を示して再調査省略）を確認します。
   - **調査（分類 A）**: ローカル Read-Only 調査や `sys_ask_persona` に加え、外部一次資料が必要な場合は無菌 `sys_spawn(profile: "web_researcher", ...)`（秘密情報・生コード投入禁止）で確認します。外部資料の記述をローカル実測済みと混同せず、API Smoke 等の最小試作を行う場合は `/workspace/.planworks/` 配下に隔離して確認後に破棄します。再利用価値のある事実・実測結果は `/workspace/docs/cheatsheet/`（`index.md`, `link.md`, `<topic>.md`）へ外部事実・ローカル実測・利用/失敗条件・未確認を区別して定着させます。計画時点で解消しきれない調査は **調査 WP（`Kind: wp`）** として「問い・観測対象・成功/不成立条件・後続 WP 開始条件・代替案」を定義します。
   - **実行・外部調査・自律検証ポリシーおよび人間確認ゲート（オプトイン原則）**: カード実行時に必要な `sys_exec`（`exec_policy`）・Web 調査（`web_researcher` 等）・検証手段を `env_manifest.md` §4 に明記します。**受け入れ時の人間確認は既定で「不要（自律完結）」** とし、ユーザーが起票時に明示的に指定した場合のみ「要」とします。**`plan` 担当はユーザー明示指定なしに人間確認が必須な AC（目視・手動実機操作待ち等）を新設してはならず**、エージェントが `sys_exec` / `sys_read_lines` / 自動テスト・ヘッドレス観測等で自律検証できる `E1`〜`E3` で AC を設計します。必要な検証コマンドが自動許可リストにない場合は、まず allowlist 内で実行可能な代替確認手段（`E1`〜`E3`）と制約を計画・`env_manifest.md` に明記して自律進行し、代替不能かつ環境設定追加が不可欠な場合のみ `sys_request_input` で依頼します。ユーザー明示指定により実機確認（`E2` / `E4` / 人間確認）を含む AC を設ける場合のみ、操作手順と証跡の粒度（ログ・画面・出力形式等）まで具体化します。
   - **根拠・未決（分類 B）・おまかせ規律**: 依頼や既存仕様に根拠のない数値目標・品質水準を勝手に新設しません。既存仕様・依頼文・リポジトリ規約から合理的に決められる細部は自律的に判断し、`選択肢 → 採用 → 理由 → 残る制約` を `90_status.md` に記録して進行します（`sys_request_input` は要件の根本方針や破壊的変更など本当に利用者判断が不可欠な未決 B のみに限定します）。「おまかせ」合意時は範囲縮小ではなく両立解釈または段階的実現を採り、同様に `90_status.md` に記録します。
2. `templates_plan.md` §1 の文書構成定義に従い、区分に応じた文書を `/workspace/docs/plan_YYYYMMDD_<suffix>/` へ執筆します。仕様書（`40_specification.md` / `plan.md`）に API シグネチャ・入出力例・データ標本を記載する際は、`templates_plan.md` §1 の分離枠に従い **実測済み事実（`[VERIFIED]`）と未検証の設計契約標本（`[UNVERIFIED]`）を明示分離** し、未統合チェンジの参照は不変の **`changeId` を一次キー**（`commitId` は本流確定済みの過去版のみ）とします。
   - **Light**: `plan.md`（5 節構成）+ `env_manifest.md` + `90_status.md`
   - **Full**: `10_claim.md` 〜 `60_review_packet.md`（複数 WP 時は `41_work_packages.md`、15KB 超仕様は `42_spec_*.md` 分割可）+ `env_manifest.md` + `90_status.md`
3. 各 WP に実行順・`dependsOnCardIds`（依存元カード ID）・変更対象・自己確認コマンドを明記します（`parentTaskId` をゲートにしません）。一括起票する場合は、依存を持つカードを `backlog`（`dependsOnCardIds` 指定、`autoStart: false`）として作成します。WP 構成時は以下の 2 点を必ず織り込みます：
   - **先頭（基盤）WP（`WP-1` 等）の必須 AC**: ①外部 FW / SDK / GUI 等を利用する場合は学習記憶に頼らず「ライフサイクル・イベント/更新規約の一次資料または実ソース `E3` 実読」を含めること、②「標準ビルド導線（タスク定義）とビルド生成物（実行バイナリ・付随マニフェスト・中間成果物を VCS 除外 / cleanup 対象にするか）の方針確定」を 1 行含めること。
   - **利用者向け現行文書（ルート `README.md` 等）と `docs/cheatsheet/` の要否判定**: 起動・ビルド手順を含むルート `README.md`・`/workspace/docs/`・`docs/cheatsheet/` の新規作成や更新が必要かを計画時点で判定し、必要な場合は `Kind: acceptance`（製品文書編集禁止）に混ぜず **完了前の実装/ドキュメント WP（`Kind: wp`）** として組み込みます（不要な場合は理由を計画に明記）。
4. **第 1 回コンパイル**: `templates_receipt_90.md` に従い `90_status.md` を `state: ready`（ハイフン無し行。全 REQ `Implementer state: todo`, `Acceptance: unverified`、反復累積上限 `REQ=3, RP=2`、ライブ進捗ポインタ `progress/` 参照、および本流統合状態欄 6 項目の初期値 `未統合` を含む）で初期化し、`/workspace/docs/plan_index.md` に該当行を登録します（`completed` は `—`）。
5. **独立レビューと所見定着**: `reviewer` は 6 観点（根拠と未決 A/B、REQ-設計 `[D-xxx]` 整合、代表シナリオ・反例・状態失効、確認可能性 `E1`〜`EX`、WP 粒度と `exec_policy` 適合、差分/RP 影響）で `Critical / Must-fix / Suggest` 判定を行います。出た所見（`RV-xxx`）と修正結果・`Suggest` 見送り理由はカードコメントだけに流さず **`50_review_notes.md`（Light は `plan.md` Notes）へ記録** し、Full では `60_review_packet.md` を確定内容へ同期します。
6. `reviewer` 承認でカード `done` になると、`BoardMainlineIntegrator` が本流へ自動マージし、依存していた先頭 WP カード群が自動で `ready` 昇格・最新本流追従起動します。

#### 3.2 `Kind: wp`（実装・調査・現行文書反映・receipt 出力）
1. ランタイムにより先行カードの本流統合完了後に `ready` 昇格し、未着手ルートカードは最新確定本流ベースへ自動 `rebase` された状態で起動します。冒頭ヘッダの対象プラン文書（`30_requirement.md` / `40_specification.md` / `41_work_packages.md` または `plan.md`、`env_manifest.md`）と先行成果物を `/workspace/...` 上で確認します。
2. 指定範囲内で作業・テスト作成を行い、`sys_exec`（allowlist 単一バイナリ＋引数配列、シェル禁止）で自己確認を実行します。
   - **Pre-Review Gate（`review` 提出前セルフレビューゲート）**: ①対象テストの実行、②（`env_manifest.md` §4 の allowlist で利用可能な場合）**変更ファイル限定の静的解析（linter / analyzer）およびフォーマッタ差分ゼロ検証**（無関係な既存ファイルの警告や整形差分を巻き込まないよう変更ファイルに限定）、③一時生成物（`/workspace/.planworks/`、一時バイナリ・ビルド成果物、検証用一時マニフェスト等）の cleanup を完了させます。再利用知見のみ `/workspace/docs/cheatsheet/`（変更対象に含まれる場合）または receipt の `notes` に残します。
   - **共有計画文書の編集禁止とドキュメントドリフト防止**: 並列 WP 間の本流マージ競合を防ぐため、`Kind: wp` が `40_specification.md` 等の計画正本文書を直接編集することは禁止です。実装・差し戻し中に計画正本（仕様・共有 IF・確認コマンド）と実態のズレが判明した場合、コードと `progress/<cardId>.md` だけで黙って辻褄を合わせず、下記ブロッカー報告でエスカレーションして `Kind: replan` で計画正本を改訂します。
   - **ブロッカー報告の 4 項目引き継ぎ**: 同一原因で 2 回詰まった場合や外的要因（仕様・設計・モジュール・`exec_policy`）が疑われる場合は、無理に期待値を改変せず、**①症状、②試した仮説と結果、③疑う外的要因、④無効になった資産と再現コマンド** を整理して `sys_report_blocked`（`blockerType: "replan_required"` 等）で上げます。
3. **`90_status.md` 本体および計画正本文書は編集せず**、`/workspace/docs/plan_*/progress/<cardId>.md` に `templates_receipt_90.md` の **receipt 9 項目** を書き出します（一次キーは `sys_jj_status` の不変な `changeId` に統一し、統合・rebase で変わる `commitId` は書かない）。**`/workspace` 外のソース（標準ライブラリ・外部 SDK 等）を `E3` 根拠とした場合は、パス名だけでなく「最小抜粋（該当数行）＋参照パス/版＋再現結果」** を `evidence` に貼ります。未実行の確認は `evidenceStatus` に未実行と理由を明示します。
4. `sys_jj_diff` で自チェンジが非 empty かつ範囲外変更なしを確認し、`review` へ上げます。`reviewer` 承認で `done` になると、`BoardMainlineIntegrator` が本流マージ・中間 `empty` 掃除・条件充足時の `ws-card-*` 自動回収を実行します。

#### 3.3 `Kind: acceptance`（独立受け入れ・第 2 回コンパイル → `PlanStatusMainlineFinalizer` 自動確定）
1. **独立性と依存ゲートの確認**: 自分が全 WP 実装者および `plan` 著者と別人であり、全対象 WP カードが **カード `done`（独立承認）かつ 本流統合済み**（`sys_jj_log` / `sys_jj_conflicts` で `hasConflicts: false`）であることを確認します。万一未統合の WP や競合が残っている場合は、`sys_report_blocked`（`blockerType: "dependency"`）等でエスカレーションします。
2. **receipt 回収と `changeId`⇄確定 `commitId` 照合**:
   - `docs/plan_*/progress/*.md` のうち **カード `done` かつ 本流統合済みカードの receipt のみ** を回収します（破棄・未統合カードの receipt は取り込まない）。
   - 各 receipt の `changeId` を `sys_jj_log` と照合し、本流統合後の確定 `commitId`（および実行順・依存元 WP）を特定します。照合不能・欠落がある場合は勝手に推測せず `unverified` として記録します。
3. **独立検証の実施（`E1`〜`EX`）と差分再判定**:
   - `env_manifest.md` の **§2（最終対象リビジョン）・§3（テスト資産/fixture 実測件数）** を現行ツリーで最新化・独立照合します（実比較できた項目のみ `照合済み`、比較不能は `自己申告のみ（未照合: 理由）` とし、資産があるはずなのに 0 件の場合は一致扱いしません）。
   - 実装者の自己確認ログを根拠に流用せず、自身のセッションで `E1` 自動テスト独立再実行、`E2` 観測照合、`E3` `sys_read_lines` 実内容確認（計画正本仕様からのドリフト有無を含む）、`E4`/`EX` 条件確認を行います。**未実行・未検証の項目は決して `pass` にしません**。
   - **削除検証と残物確認の定石**: ファイル・成果物・状態等の削除を検証する REQ や cleanup 確認は、**「削除前の存在確認 → 削除後の `ENOENT` / 一覧照合」** の 2 段階で実測します。あわせて隔離 WS および本流 `@`（実機確認等で汚れやすいワーキングコピー）上に一時生成物（`.planworks/`、一時バイナリ・ビルド成果物、検証用一時マニフェスト等）が残存していないことも確認します。
   - **2 回目以降の差分再判定（`差分再確認` と `前回保持` の厳格分離）**: 二次修正後の再受け入れ（`acc_rN`、`Repeat: 1/3` 以降）では、起点確定 `commitId` からの変更差分（`sys_jj_diff`）と依存関係を照合します。
     - **変更差分ファイルや依存先が絡む REQ**: `前回保持` に流用せず必ず独立再検証を実施し、合格時は `PlanStatusMainlineFinalizer` の先頭 `pass` 検証を満たす **`pass (差分再確認: base=<起点commitId>..fix=<確定commitId>, <確認内容>)`** と記載します。
     - **変更ファイル・前提・依存が一切絡まない REQ**: 無影響を確認できた場合に限り **`pass (前回保持: commit=<oldCommitId>, 理由=...)`** として保持できます（今回再実行したかのように偽装しないこと）。
   - **自律クローズ原則と `EX` 受理条件（人間待ち滞留の禁止）**: **受け入れ時の人間確認は既定で「不要（自律完結）」** です。`env_manifest.md` §4 にユーザー明示指定による「人間確認: 要」の記載がない限り、`sys_request_input` で人間に要否を尋ねたり `human-pending` で滞留させたりしてはなりません。環境制約等で直接確認できない項目がある場合も、代替確認結果・直接確認不能な理由・残るリスクを明記したうえで、独立 `acceptance` 担当（および別ペルソナ `reviewer` の承認）の権限で **`pass (EX承認: 理由=... / 代替=... / 残リスク=... / 判定=<acceptancePersonaId>)`** として自律クローズします。`human-pending` は **ユーザーが明示的に人間確認ゲートを指定した項目が未承認の場合のみ** 使用します（代替確認が不足している場合は `unverified` として差し戻しまたは修正カード化）。
   - **状態遷移履歴・ゴール変更承認の記録**: 対象プラン内で `blocked` / `paused` / 取り下げ・削除済みとなったカードの状態遷移と処置結果も `90_status.md` へ記録します。ゴール変更は原則 `Kind: replan`（`RP-xxx`）で計画正本を改訂しますが、人間承認によるゴール変更・スコープ縮小が発生した場合は、承認者・変更内容・残リスクを `90_status.md` に必ず記録します。
4. **第 2 回コンパイル・集約段階（`Kind: acceptance` カード内：全対象 REQ が `pass` または承認済み `EX` のとき）**:
   - `90_status.md` に回収済み receipt の確定 `commitId`・実行順・依存元 WP を履歴節へ転記し、各 `今回実装` REQ の `Acceptance` 列を記載します。
   - 先頭メタデータの `state` 行は **`state: accepting`**（ハイフン無し）とし、`## 本流統合状態` 6 項目のうち **統合状態=`待ち`**・**対象 `changeId`=`<統合順序付き changeId リスト（本 acceptance カード自身を含む）>`** を明記します。
   - `env_manifest.md` §2・§3・§5（独立照合結果）・§6（変更履歴）を更新します（§2 および `90_status.md` のリビジョン記述には、`PlanStatusMainlineFinalizer` 専用コミット後の文言ずれを防ぐため **「`state: accepting` 提出時点スナップショット（最終確定値は `## 本流統合状態` を正とする）」** 注記を残します）。`/workspace/docs/plan_index.md` は `state: accepting`・`completed: —` のままとし、**`state: done` や完了日付を手動確定してはなりません**。
   - **クローズ時の後処理チェック**: ルート `README.md` 等の利用者向け文書要否が計画どおり満たされているか（未対応の必須文書があれば勝手に `acceptance` で編集せず差し戻しまたは追加 WP へ回す）、本流 `@` の残物整理、および **踏んだ地雷の還流**（技術/環境知見の `docs/cheatsheet/` 定着状況または次計画メモ、ワークフロー改善提案の記録）を `90_status.md` のチェックリストで確認します。
   - **`progress/` 配下の receipt ファイルは一次生証跡として削除せず保持** します。
   - **`reviewer` によるコード無改変チェック（必須）**: `acceptance` カードの `reviewer` は承認前に `sys_jj_diff` を検査し、**変更ファイルが `docs/plan_*/` と `docs/plan_index.md` のみ（製品コード・テスト等の変更が 0 件）であること**を確認してから `done` 承認します。
   - 不合格（`fail`）・不足（`unverified`、またはユーザー明示指定の人間確認ゲート未了による `human-pending`）が残る場合は `state: accepting` 完了扱いにせず、§5.1 の上限ゲートを確認したうえで差し戻しまたは二次修正カードを起票します（ユーザー明示指定がないのに `human-pending` を付けて停止してはなりません）。
5. **本流統合確定・自動クローズ段階（`BoardMainlineIntegrator` ＋ `PlanStatusMainlineFinalizer`）**:
   - `Kind: acceptance` が `reviewer` 承認で `done` になると、`BoardMainlineIntegrator` が本流へマージし、直後に **`PlanStatusMainlineFinalizer`** が以下を機械検証して本流上に専用確定コミットを作成します：
     1) `90_status.md` が `state: accepting` であること、
     2) 記録・関連する全 `changeId`（本 `acceptance` カード含む）が本流履歴へ到達済みで `hasConflicts: false` であること、
     3) `今回実装` REQ の全行で `Acceptance` 列が `pass` 始まりであること、
     4) `docs/plan_index.md` に対象プラン行が存在し、人間 `@` 上の当該 2 ファイルと衝突しないこと。
   - 検証通過時は本流上で `90_status.md`（`state: done`＋本流統合状態 6 項目確定）と `docs/plan_index.md`（`state: done`, `completed: YYYY-MM-DD`）を自動クローズし、`ws-card-*` を自動回収します。
   - 万一前提未達や書式不正で Finalizer が失敗した場合は、`90_status.md` / `plan_index.md` を 0 バイト無改変のまま `done -> needs_input`（`PLAN_FINALIZER_FAILED`）へ安全停止し、`ws-card-*` を保持します。指摘内容を修正したうえで再統合（§5）を実行してください。

#### 3.4 `Kind: replan`（`RP-xxx` 改訂・計画文書一括同期・例外コンパイル・盤面整理）
1. **累積上限の確認**: `90_status.md` の累積 `RP` カウント（既定上限: ゴール全体で 2 回、`Repeat: 2/2` まで）を確認します。上限を超過する場合は再計画を進めず `sys_request_input` / `sys_report_blocked` で人間判断へ停止します。なお、**ゴール・受入基準を変えない「検証手段差し替え」** は `RP` 回数を消費せずに `Kind: replan` で実施できます。
2. **計画文書の一括メンテナンス**: `templates_plan.md` §3 の `RP-xxx` 形式で、基準版・対象 REQ/`D-xxx`/WP・維持条件・理由・無効資産・改訂内容を `50_review_notes.md`（Light は `plan.md` Notes）へ記録し、以下を一括同期します（ID の別意味再利用や旧履歴消去は禁止）：
   - 対象仕様書（`plan.md` または `30_requirement.md` / `40_specification.md`）の改訂
   - `41_work_packages.md`（Light は `plan.md` WP 表）における各 WP の **保持 / 差分修正 / 追加 / 取り下げ・置換 / 再確認** の仕分け反映
   - Full の `60_review_packet.md`（範囲・制約・判断事項の最新化）および `env_manifest.md` §6（変更履歴）の更新
3. **例外コンパイル**: `90_status.md` へ `RP-xxx`・新採用計画版（`r1 → r2`）・WP 実行順テーブル・反復累積カウント（`RP` / `REQ`）・影響 REQ の `Acceptance: unverified` 戻し（旧判定は履歴へ保持）を反映し、`/workspace/docs/plan_index.md` の `notes` を同期します。`progress/` の既存 receipt は削除しません。
4. **既存 `backlog` / 後続カードの盤面整理**: `kanban_board_list` で同一プランの未着手カードを確認します（カード本文・受入条件・最近の議論ログは `kanban_board_get(cardId)` で確認できます）。差分修正・追加 WP カードを `dependsOnCardIds: ["<replanCardId>"]`（および `| Repeat: <n>/3`）付きで `backlog` 起票するとともに、待機中の後続 WP および `Kind: acceptance` カードの `dependsOnCardIds`（と必要に応じた AC/説明）を **`kanban_board_update` で最新構成へ張り替え**、取り下げた旧未着手カードは `kanban_board_transition(toState: "paused", comment: "...")` 等で停止して誤起動を防ぎます。
5. **プラン中止時（`state: abandoned`）**: 利用者合意によりプラン自体を中止する場合は、未着手カードを同様に停止整理したうえで、`90_status.md` と `docs/plan_index.md` を `state: abandoned`（`completed: —`、中止理由を記録）へ更新して閉じます。

---

## 4. `90_status.md` コンパイル原則（2 回＋例外 1 回）と上流互換 `state` 遷移

並列カード編集による `90_status.md` の競合と `commitId` 自己参照矛盾、および隔離ワークスペースのまま完了扱いになる事故を防ぐため、本体編集と `state` 遷移を以下に厳格限定します。`state` 語彙は上流 `ao-dev-framework` と完全互換とし、先頭メタデータ行は **ハイフン無し（`state: ready` / `state: accepting` / `state: done`、中止時は `state: abandoned`）** の正規書式で記載します。

1. **第 1 回（`Kind: plan`）**: 計画確定時に `90_status.md` を `state: ready` で初期化し、ライブ進捗ポインタ行（`progress/` 参照案内）・`## 本流統合状態` 6 項目（初期値 `未統合`）・`## REQの実装・受け入れ`（`ID` 列ヘッダ）・反復累積上限（`REQ=3, RP=2`）・おまかせ合意記録（該当する場合）を書き、`plan_index.md` へ登録します（`completed: —`）。
2. **WP 実行中（`Kind: wp`）**: **`90_status.md` 本体は一切編集しません**。各カードは `docs/plan_*/progress/<cardId>.md`（1 カード 1 ファイル）へ receipt 9 項目のみを記録します。
3. **第 2 回（`Kind: acceptance` → `PlanStatusMainlineFinalizer` 自動確定の 2 段階）**:
   - **集約段階（`Kind: acceptance` カード内）**: カード `done` かつ 本流統合済みの receipt のみを回収し、`changeId`⇄`jj log` 確定 `commitId` 照合・実行順/依存元転記・独立 `Acceptance` 判定記入を行います。全対象 REQ が `pass`（または承認済み `EX`）に揃ったら **`state: accepting`** とし、`## 本流統合状態` 6 項目のうち `統合状態` を `` `待ち` ``、`対象 `changeId`` に統合順序付き `changeId` リストを明記します（`plan_index.md` の `completed` は `—` のまま未記入）。
   - **確定段階（本流マージ直後の `PlanStatusMainlineFinalizer`）**: `acceptance` カードが `done` 承認され本流マージされた直後、`PlanStatusMainlineFinalizer` が全前提を機械検証し、本流上の `90_status.md` を **`state: done`** ＋ `## 本流統合状態` 6 項目確定（`統合状態: 統合済み`・`確定 commitId`・`統合手段`・`統合者: system:auto_integrator`・`統合後検証結果`）へ更新し、`/workspace/docs/plan_index.md` の `state: done`・`completed: YYYY-MM-DD` を専用コミットで閉じます。
4. **唯一の例外（`Kind: replan` および中止クローズ）**: `RP-xxx` 改訂の反映（採用版更新・WP 実行順テーブル同期・反復累積カウント更新・影響 REQ の `unverified` 戻し・無効資産記録）、および利用者合意によるプラン中止（`state: abandoned` と `plan_index.md` 同期）に限って `90_status.md` 本体の更新を許可します。

---

## 5. レビュー `fail`・コンフリクト解消導線・任意のプラン一括 `squash`

### 5.1 レビュー `fail` 時のやり直しループ（一次／二次）

レビューまたは独立受け入れで `Critical` / `Must-fix` / `fail` が検出された場合、以下の二段階で対処します（任意改善 `Suggest` のみでは差し戻しません）。

#### 一次ループ：同一カードの `review → in_progress` 差し戻し
- **手順**: `reviewer` は **具体的な不一致箇所・再現手順または根拠アンカー・解消条件を含むコメントを必須** で添え、`kanban_board_transition(cardId, toState: "in_progress", comment: "...")` で差し戻します。
- **上限**: カード設定の `maxReworks`（既定 3）の範囲内で修正→再確認→再度 `review` へ上げます。
- **receipt 更新**: `Kind: wp` の差し戻し再修正時は、同一 `docs/plan_*/progress/<cardId>.md` を最新の結果・`recordedAtUtc` で上書き更新し、`notes` に差し戻し対応の要約（デバッグ 4 行証跡等）を追記します。

#### 二次ループ：修正用新規カードの起票（リピート回数付与と累積上限ゲート）
- **切り替え判断基準**: ① `maxReworks` 上限到達または同一原因の修正に 2 回連続失敗、② スコープ・仕様・設計・確認コマンドの変更（→ `Kind: replan`）、③ 元カードが既にカード `done` かつ本流統合済みで後から不具合・`acceptance` `fail` を発見、④ 独立性・権限分離が必要。
- **二次修正ループ（`fail` → `fixN` → `acc_rN`）の必須記載事項**: 新規起票する修正 `Kind: wp`（`WP-x-fix1` 等）・再検証 `Kind: acceptance`（`acc_r1` 等）・`Kind: replan` カードには、ヘッダ 1 行目末尾に **`| Repeat: <n>/3`**（`replan` は **`| Repeat: <m>/2`**）を付与し、本文に **①元 `fail` REQ ID（および引き継ぎ元カード ID）、②差分比較の基準となる起点確定 `commitId`、③対象 REQ の累積リピート回数（または累積 `RP` 回数）** を必ず記載します。
- **カードを跨ぐ累積上限ゲート（自動起票の停止線）**: 新規カード起票でカード単体の `maxReworks` がリセットされても、**同一 REQ の二次修正リピートは累積 3 回（`Repeat: 3/3`）まで**、**ゴール全体の `RP` は累積 2 回（`Repeat: 2/2`）まで** とし、`90_status.md` の `反復累積カウント` で追跡します。上限（`3/3` または `2/2`）到達後も `fail` / 未解決が残る場合は **さらなる修正・再計画カードの起票を禁止** し、失敗原因・試行履歴・選択肢を整理して `sys_request_input` / `sys_report_blocked` で人間判断へエスカレーションします。
- **起票と盤面依存の張り替え手順**: `templates_plan.md` §4 のテンプレートを用い、`dependsOnCardIds` に元カード ID（および先行 `Kind: replan` ID）を指定して `backlog` 起票します。あわせて `kanban_board_list` で待機中の後続 WP や `Kind: acceptance` カード（すでに完了済みの場合は新規再検証 `Kind: acceptance` カードを `Repeat: <n>/3` 付きで起票）を確認し、`kanban_board_update` で `dependsOnCardIds` に新カード ID を組み込みます。依存元の本流統合完了により自動で `ready` 昇格・最新本流追従起動します。

### 5.2 本流マージ競合・障害時のコンフリクト解消導線（`conflict` / `needs_input`）

本流統合時に問題が発生しても、自動リトライ暴走は行われず本流 `@` は無傷保護されます。状況に応じて以下の導線で解消・再統合してください。

1. **本流確定ベースとカード変更の競合（`done -> conflict`, `MAINLINE_MERGE_CONFLICT`）**:
   - 本流 `@` は `jj op restore` で無傷に保たれ、最新本流を取り込んだ上で `ws-card-<cardId>` 内にコンフリクトマーカーが隔離展開され、カードは `conflict` 状態・`ws-card-*` 保持になります。
   - **解消方法**:
     - エージェントによる再実行（`conflict -> in_progress -> review -> done`）で競合解消・テスト再実行を行えば、`done` 到達時に自動で本流統合されます。
     - または、カード WS 内で競合を解消した後に人間側でボードの再統合操作を実行すると、無競合確認後に `done` 復帰→即座に本流統合されます。
2. **人間の未確定本流 `@` との単独競合（`done -> needs_input`, `MAINLINE_WORKING_COPY_CONFLICT`）**:
   - 人間が本流 `@` で編集中の同一ファイルと衝突した状態です（本流 `@` もカード WS も無傷）。
   - 人間が本流 `@` の編集を確定・整理した後、ボードの再統合操作を実行して統合を完了してください。
3. **Finalizer 検証失敗（`done -> needs_input`, `PLAN_FINALIZER_FAILED`）またはシステム障害（`done -> blocked`, `MAINLINE_INTEGRATION_FAILED`）**:
   - `discussionLog` / `pendingInput` に記録された失敗理由（未達 REQ・書式不一致等）を修正し、ボードの再統合操作（または修正カード）で再実行してください。

### 5.3 プラン完了時の承認ゲート付き複数 WP 一括 `squash` オプション

- **既定の運用**: 各カード `done` 時は **1 カード = 1 確定コミット**（`Kind: acceptance` の Finalizer コミットまで個別履歴保持）のまま自動で本流に積まれます。
- **任意の一括 `squash`**: プラン全カードの本流統合および `PlanStatusMainlineFinalizer` クローズ完了後、プラン全体の変更を 1 つのクリーンな本流確定コミットにまとめたい場合は、人間側でボードのプラン一括 `squash` 操作を実行できます。
- **安全ガードと人間承認ゲート**:
  - 圧縮範囲に無関係な人間コミットや他プラン分岐が混入している場合は、`ECONFLICT: PLAN_SQUASH_UNSAFE_RANGE` により履歴無改変で安全拒否されます。
  - 安全範囲が確認されると、承認ゲート（`ApprovalGate`）経由で人間の承認確認が求められ、承認後に 1 コミット（`<squashedChangeId>` / `<squashedCommitId>`）へ圧縮されます。
  - 圧縮後、`90_status.md` の `## 本流統合状態`（`確定 commitId` と `統合手段`）には循環矛盾を避けるため不変の `squashedChangeId` が自動記録され、元カードの `changeId` リストは `対象 changeId` とカード `discussionLog` に保持されます。

### 5.4 例外運用：`reviewer` 承認なしで `done` へ直遷移した場合の必須記録

- **原則**: 各カードは別ペルソナ `reviewer` の独立承認を経て `review -> done` へ遷移し、ゴールや受入基準の変更は `Kind: replan`（`RP-xxx`）で合意・反映します。
- **例外直遷移時の必須記録**: 人間オーナーの判断により `reviewer` approval を省略して `done` へ直遷移させた場合でも、以下を **`90_status.md`（復元用履歴／`EX` 欄）およびカードコメント（WP の場合は `progress/<cardId>.md` の `notes`）に必ず記録** してください：
  1. 直遷移の承認者（誰の判断で `reviewer` を省略したか）
  2. ゴール変更・スコープ縮小の有無と、その承認内容
  3. 未実行・未検証のまま残った事項と残リスク
- **`PlanStatusMainlineFinalizer` との整合**: `Kind: acceptance` の自動クローズ時は全 `今回実装` REQ の `Acceptance` が `pass` 始まりであることを機械検証します。未検証事項を残してプランを閉じる場合は、人間承認済みの `pass (EX承認: 理由=... / 代替=... / 残リスク=... / 承認者=...)` として明示するか、未達のまま `state: abandoned` で閉じてください。
