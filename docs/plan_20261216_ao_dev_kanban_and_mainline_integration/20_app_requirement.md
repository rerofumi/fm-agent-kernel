# 20_app_requirement.md — 利用場面・登場アクター・代表シナリオ・スコープ定義（`ao-dev-kanban` 完成化＆カンバン自動本流マージ統合）

- **プラン**: `docs/plan_20261216_ao_dev_kanban_and_mainline_integration/`
- **当初要望・サブエージェント比較・構造課題**: [10_claim.md](./10_claim.md)
- **詳細要求・受け入れ条件（正本）**: [30_requirement.md](./30_requirement.md)
- **進捗管理正本**: [90_status.md](./90_status.md)

---

## 1. 対象環境・起動形態・登場アクター

### 1.1 対象環境と起動形態

- **実行 OS**: Windows 11 (64-bit) — Win32 Job Object FFI（`kernel32.dll`）、NTFS 正規化・ジャンクション／シンボリックリンク境界検査、ファイルロックリトライ削除対応。
- **ツールチェイン・パッケージ構成**:
  - `mise` + Dart SDK `3.14.1`（Pub Workspaces 7 パッケージ構成: `agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`, `agent_acp`, `agent_workbench`）
  - Jujutsu (`jj`) `0.47.1`（colocated リポジトリ、隔離カードワークスペース `ws-card-<cardId>`、`jj new` 多親マージ、First-Class Conflicts、`jj workspace update-stale` 対応）
- **起動形態（開発用 `dart run` と単体 AOT 3 `.exe` の両対応維持）**:
  1. **単体 AOT バイナリ起動（主運用環境）**:
     - `build\acp_kanban_app.exe`（隣接 `build\agent_os_daemon.exe` を自動起動。CLI 操作用の `build\acp_cli_client.exe` を含む 3 `.exe` 構成）
  2. **開発・デバッグ起動（`dart run`）**:
     - `mise exec -- dart run packages/agent_workbench/bin/acp_kanban_app.dart [--bot-home <botRepo>] [--cwd <projectRepo>] [--skills-dir misc/skills] ...`
- **ローカル Web 境界・セキュリティ前提**:
  - `127.0.0.1`（`InternetAddress.loopbackIPv4`）限定バインド、全 `/api/*`（`GET` 含む）および `/ws` での CSRF トークン＋`Origin` 検証、厳格 CSP、外部 URL（`https?://`）ゼロ、`SecretRedactor` 秘密マスクを 100% 維持する。

### 1.2 登場アクターと責務分担

| アクター | 実行文脈 / 階層 | 主な役割・権限境界 |
| :--- | :--- | :--- |
| **1. 利用者（人間）** | 3 ペイン Web UI / CLI | グループチャットでの要件議論・未決（区分 B）判断・区分（Light / Full）合意、必要時の承認応答（プラン完了一括 `squash` の `askUser` やコンフリクト対応確認）、UI / CLI での監視と例外時の手動操作。**通常フローで生 `jj` コマンド手作業を行う必要は一切ない**。 |
| **2. グループチャット Bot 群** | `contextId == 'chat:group'` | 共有テキストボード（`board_*.md`）上で方針・仕様のたたき台を議論し、要件が固まったら `sys_dispatch_card`（または UI/RPC の一括起票）で `dependsOnCardIds` 付きの `Kind: plan` / `Kind: wp` / `Kind: acceptance` カード群を起票する（`groupChatDeniedSyscalls` `[D-1407]` によりチャットからの直接ファイル編集や生 VCS トランザクション禁止は維持）。 |
| **3. カンバン担当ペルソナ（`assignee`）** | `card:<cardId>`（隔離 `ws-card-<cardId>`） | `ao-dev-kanban` スキルに従い、`Kind: plan`（計画文書一式・`env_manifest.md`・初期 `90_status.md`・`plan_index.md` 作成）、`Kind: wp`（実装・テスト・自己確認・`progress/<cardId>.md` receipt 9 項目出力）、`Kind: replan`（`RP-xxx` 範囲改訂）を遂行して `review` へ上げる（全 `Kind` でカード内 `sys_spawn` 禁止）。 |
| **4. カンバン独立レビュアー（`reviewer`）** | `card:<cardId>:review` | 職務分掌（SoD：`assignee` および `implementedByPersonaIds` と別人）のもとで計画または実装成果物を独立検証し、承認（`done`）または具体的根拠付き差し戻し（`in_progress`）を行う。 |
| **5. 独立 `acceptance` ペルソナ** | `Kind: acceptance` の `card:<cardId>` | **全 WP 実装者および `plan` 著者と別人**の担当ペルソナ。全依存 WP の本流統合完了後に自動起動し、`progress/*.md` receipt 回収・`changeId` ⇄ 本流確定 `commitId` 照合・独立 `E1`〜`EX` 再検証を行い、隔離 WS 内で `90_status.md` を **`state: accepting`**（統合状態=`待ち`）へ集約コンパイルする。 |
| **6. `BoardMainlineIntegrator`（新規システム機構）** | `agent_runtime` デーモン常駐（非同期 FIFO キュー） | カード `done` 確定後に承認トランザクションとは分離して非同期起動し、単一 `.jj/repo` 単位の FIFO 直列化のもとで **`jj new` による本流 `@` とカード workspace のマージ＋中間 `empty` コミット自動掃除**、コンフリクト検出と解消アクションへの遷移、親統合後の子カード `syncCardAndCascade` 追従、`dependsOnCardIds` 充足による後続 `backlog -> ready` 自動昇格、および `ws-card-*` の安全な自動アーカイブ回収を実行する。 |
| **7. `PlanStatusMainlineFinalizer`（新規システム機構）** | `agent_runtime` デーモン常駐（純粋 Dart 決定論的処理） | `Kind: acceptance` カードの本流マージ直後に LLM トークン消費ゼロで発火し、全対象 `changeId` の本流到達と全対象 REQ の `pass` / 承認済み `EX` を機械検証したうえで、本流上の `90_status.md`（本流統合状態 6 項目・`state: done`）と `docs/plan_index.md`（`state: done`, `completed: YYYY-MM-DD`）を決定論的にクローズする。 |

---

## 2. 代表利用シナリオ（現行動作 vs 改善後の成功結果）

### シナリオ 1: グループチャット要件確定からの一括起票・自動本流マージ・依存順自動昇格・自動クローズ完走（`REQ-01`, `REQ-03`, `REQ-04`, `REQ-06`, `REQ-07`, `REQ-08`）

- **場面**: 利用者と複数 Bot がグループチャット＋共有テキストボードで Full プランの要件を固め、`Kind: plan`、直列・並列の `Kind: wp`（`WP-1`, `WP-2`［並列］, `WP-3`［`WP-1` & `WP-2` 依存］）、および `Kind: acceptance`（全 WP 依存）を一括起票して最後まで自律実行させる。
- **代表入力・操作**:
  1. グループチャットで要件・区分・未決事項を確定した後、以下の依存グラフ（`dependsOnCardIds`）を持つカード群を一括起票する：
     - `card_plan`（`Kind: plan`, `dependsOnCardIds: []`, 初期状態 `ready`）
     - `card_wp1`（`Kind: wp`, `dependsOnCardIds: ["card_plan"]`, 初期状態 `backlog`）
     - `card_wp2`（`Kind: wp`, `dependsOnCardIds: ["card_plan"]`, 初期状態 `backlog`）
     - `card_wp3`（`Kind: wp`, `dependsOnCardIds: ["card_wp1", "card_wp2"]`, 初期状態 `backlog`）
     - `card_acc`（`Kind: acceptance`, `dependsOnCardIds: ["card_wp1", "card_wp2", "card_wp3"]`, 初期状態 `backlog`, `assignee` は `plan` 著者・全 WP 実装者と別人）
  2. `card_plan` が実装・独立レビューを経て `done` になり、続いて各カードが自律進行する様子をカンバン画面で観察する。
- **現行動作**:
  - `card_plan` が `done` になっても計画文書は `ws-card-card_plan` に閉じ込められたまま本流 `@` に現れない。
  - 後続カード（`card_wp1`〜`card_acc`）は一括起票時点の古い `baseChangeId` に固定されており、また `dependsOnCardIds` が無いため自動で `ready` にもならず、人間が生 `jj` で手動マージし手動で作り直すか rebase しない限り進行できない。
  - 完了後も全カードの `.agent_os/ws/card_*` ディレクトリがディスク上に残留し続ける。
- **成功時の期待結果**:
  1. **`plan` の自動本流マージと中間 `empty` 掃除**: `card_plan` が独立レビューで `done` になると、承認完了通知とは非同期に `BoardMainlineIntegrator` が起動し、`jj new` マージ＋途中に挟まった `empty` コミットの自動掃除によって `docs/plan_*/` 一式と `docs/plan_index.md` が本流 `@` 履歴へクリーンに反映され、`card_plan` の統合ステータスが `integrated`（確定 `commitId` 記録済み）となる。
  2. **後続並列 WP の自動 `ready` 昇格と最新本流追従**: `card_plan` が「`done` かつ本流統合済み」になった瞬間、`dependsOnCardIds: ["card_plan"]` を満たした `card_wp1` と `card_wp2` が自動的に `backlog -> ready` へ昇格し自動ディスパッチされる。さらに未着手ルートカード（`empty == true`）である両カードのワークスペースは実行開始時に最新の本流ベースへ自動 `rebase` + `update-stale` されるため、両 WP とも本流に入ったばかりの計画文書一式を参照して実装を開始できる。
  3. **N 対 1 待ち合わせと直列後続 WP 進行**: `card_wp1` と `card_wp2` の片方だけが `done`・本流統合されても `card_wp3` は `backlog` で待機し、**両方**が「`done` かつ本流統合済み」になった時点で初めて `card_wp3` が最新本流（`WP-1` と `WP-2` の両成果を含む状態）へ追従して自動 `ready` 昇格・実行される。なお依存未達のまま手動・Bot から `card_wp3` を `ready` / `in_progress` に上げようとしてもカーネルが明確なエラーでブロックする。
  4. **`Kind: acceptance` の 2 段階確定と決定論的 Finalizer クローズ**: 全 WP 統合後に `card_acc` が自動起動し、全 `progress/<cardId>.md` の `changeId` ⇄ 本流確定 `commitId` 照合と独立検証を行って隔離 WS 内の `90_status.md` を `state: accepting` に更新し、独立レビュアーが `card_acc` を `done` 承認する。直後に `BoardMainlineIntegrator` が `card_acc` を本流へマージし、続けて `PlanStatusMainlineFinalizer` が本流上で `90_status.md`（統合状態 6 項目＝`統合済み`、`state: done`）と `docs/plan_index.md`（`state: done`, `completed: YYYY-MM-DD`）を自動クローズする。
  5. **隔離 WS の自動回収**: 本流到達・Finalizer 完了・子カード無しが確認された各カードの `ws-card-*` は `archiveCard(abandonChange: false)` により自動回収（`jj workspace forget`＋ディレクトリ削除、`workspaceArchived: true` 記録）され、本流コミット履歴を一切失わずにディスク領域がクリーンに保たれる。

### シナリオ 2: 本流 `@` の人間編集中変更との共存マージおよび並列 WP 競合時のコンフリクト解消フロー（A2 / `REQ-01`, `REQ-02`, `REQ-07`）

- **場面 A（非競合共存）**: 利用者または別作業が本流ワークスペース `@` で別ファイルを編集中（`@` が非 `empty`）のときに、カンバンカードが `done` に到達する。
- **場面 B（競合発生と解消）**: 並列に走った `card_wp1` と `card_wp2`（または本流 `@` の人間編集とカード変更）が同一ファイルの同一箇所を異なる内容に編集し、後発カードの `done` マージ時にコンフリクトが発生する。
- **現行動作**:
  - 自動マージ自体が存在しない。仮に単純 rebase を行うと人間の編集中 `@` を汚すか、`empty` コミットが履歴の途中にゴミとして残る。
- **成功時の期待結果**:
  1. **非競合時（場面 A）**: `BoardMainlineIntegrator` が本流 `@` とカードチェンジを `jj new` 相当でマージし、途中に挟まる `empty` コミットを自動掃除するため、**人間の編集中変更を一切破棄・中断することなく**カードの成果物が本流へ統合され、不要な空コミットも残らない。
  2. **競合検出時（場面 B）**:
     - コンフリクトが発生した場合、**自動リトライ暴走は一切行わない**。
     - 本流ワークスペースに未解決コンフリクトマーカーを無防備に放置して他の作業を壊すことを防ぎつつ、当該カードを適切な**コンフリクト解消アクション待ち状態**（`integrationStatus: conflict`、システム遷移による `conflict` / `blocked` / `needs_input` 等、および隔離 `ws-card-*` 保持）へ遷移させる。
     - カードの `discussionLog`、`BoardEvent`、カンバン UI バッジ、およびチャット通知に「コンフリクト発生・対象 `changeId`・競合ファイル一覧（`conflictedFiles`）・次に取るべき解消アクション」が明示される。
  3. **コンフリクト解消と再統合完走**:
     - 利用者または担当ペルソナがカンバン UI / RPC のコンフリクト解消アクション（本流最新を取り込んだカード WS での競合解消→再レビュー承認、または解消後の `board_retry_integrate`）を実行すると、解消済みチェンジが本流へクリーンにマージされ、保留されていた後続依存カードの自動昇格もそのまま再開・完走する。

### シナリオ 3: プラン完了時の人間承認ゲート（`askUser`）付き複数 WP 一括 `squash` オプション（A3 / `REQ-05`, `REQ-07`）

- **場面**: シナリオ 1 で各カード（`plan`, `WP-1`, `WP-2`, `WP-3`, `acceptance`, Finalizer）が本流へ順次マージされてプランが完了した際、利用者が「途中経過の細かいカード単位コミット群を、このプランを表す 1 つの確定コミットにまとめたい」と判断し、プラン一括 `squash` オプションを実行する。
- **代表入力・操作**:
  1. カンバン UI（または ACP RPC / CLI）から、対象プラン（または完了した `Kind: acceptance` カード）に対する **「プランコミット一括 Squash」** アクションを選択し、コミットメッセージを確認して実行を要求する。
  2. ワークベンチが手動承認モード（`interactive`）の場合は表示された承認バナーで承認をクリックする（自動承認スイッチ ON 時は `allow_once` で通過し監査ログに記録）。
- **現行動作**:
  - 複数カードの多親マージ履歴をプラン単位で安全に 1 コミットへ圧縮する機能が存在しない。
- **成功時の期待結果**:
  1. 実行前に、圧縮対象範囲に当該プラン以外の無関係な人間コミットや未解決コンフリクトが混入していないかを機械検査し、安全に圧縮可能な場合のみ Ring 2 `sys_tx_squash` と同等の人間承認ゲート（`askUser`）を要求する（混入や不整合がある場合は履歴を書き換えず明示エラーで拒否する）。
  2. 承認通過後、対象プランのコミット群が 1 つのクリーンな確定コミットへ圧縮され、本流上の `90_status.md` の確定 `commitId` 記録とも矛盾なく整合した状態で完了する。
  3. 利用者が一括 `squash` を使わない（または承認を拒否・見送る）場合は、各カード 1 確定コミットの履歴と `state: done` がそのまま安全に維持される。

### シナリオ 4: 失敗時・デーモン再起動時の冪等収束と手動フォールバック操作（`REQ-01`, `REQ-06`, `REQ-07`）

- **場面**: 本流統合の途中でデーモンが再起動した場合、アーカイブ済みカードを含むボードを再起動復元した場合、子カードを持つ親カードが先に `done` になった場合、または失敗後に UI / CLI から手動操作を行う場合。
- **成功時の期待結果**:
  1. **再起動時の冪等収束と誤 `blocked` 化防止**:
     - デーモン再起動時の `restoreAndReconcile` において、既に自動アーカイブ済み（`workspaceArchived: true`）の `done` カードは、ホストディレクトリ `.agent_os/ws/card_*` が存在しなくても**誤って再アタッチしたり `WORKSPACE_MISSING_ON_RESTORE` で `blocked` 降格させたりせず `done` のまま正常維持**される。
     - 統合途中（`integrationStatus: integrating`）でクラッシュ中断していたカードは、再起動時に黙って自動リトライ暴走せず、本流 `jj log` 実測で既に到達済みなら `integrated` へ冪等収束し、未到達なら `needs_input` へ安全停止する。重複リクエストに対しても二重統合は絶対に起きない。
  2. **親子 Stacked カードの追従と連鎖アーカイブ**:
     - `parentTaskId` を持つ親カードが先に `done` になった場合、本流マージと子カード群への `syncCardAndCascade` 追従は即座に行われる一方、親の `ws-card-*` アーカイブは子カードが存在する間は保留され、後から子の葉カードが完了・アーカイブされた時点で親も安全に回収可能となる。
  3. **UI / CLI / RPC 手動操作**:
     - カンバン UI・CLI・ACP RPC（`_fm_agent_os/board_retry_integrate`, `_fm_agent_os/board_archive`, `_fm_agent_os/board_delete`）から、再統合・手動 WS アーカイブ・不要な葉カードの削除をいつでも実行できる。

---

## 3. スコープ定義（対象範囲と明示的な対象外）

### 3.1 今回の対象範囲（`今回実装`：`REQ-01` 〜 `REQ-09`）

1. カード `done` 時の非同期 `jj new` 自動本流マージ・中間 `empty` コミット自動掃除・FIFO 直列化・3 重冪等ガード（`REQ-01`）
2. 本流マージ時のコンフリクト検出・本流保護・コンフリクト解消アクション遷移と解消後の再統合（`REQ-02`）
3. 実行依存ゲート `dependsOnCardIds`（循環検証・未達遷移ブロック・依存達成時の `backlog -> ready` 自動昇格）と未着手ルートカードの最新本流追従・親統合時の子 `syncCardAndCascade`（`REQ-03`）
4. `Kind: acceptance` の 2 段階確定と純粋 Dart `PlanStatusMainlineFinalizer` による本流 `90_status.md` / `docs/plan_index.md` 自動クローズ（`REQ-04`）
5. プラン完了時の人間承認ゲート（`askUser`）付き複数 WP 一括 `squash` オプション（`REQ-05`）
6. 隔離ワークスペース `ws-card-*` の AND 条件付き自動アーカイブ回収と `workspaceArchived` 再起動保護（`REQ-06`）
7. Bot システムコール・ACP `_fm_agent_os/*` RPC・CLI・`acp_kanban_app` Web UI への `dependsOnCardIds`／統合ステータス／再統合・コンフリクト解消／アーカイブ・削除／プラン一括 `squash` 露出（`REQ-07`）
8. `misc/skills/ao-dev-kanban/` 3 ファイルの暫定版から完成版への全面改訂（`REQ-08`）
9. 7 パッケージ Pure-Wire 境界（`E3-1`〜`E3-5`）・セキュリティ境界・既存互換・全テスト＆単体 AOT 3 `.exe` 再ビルド＆実デーモン `E2` 確認（`REQ-09`）

### 3.2 明示的な対象外（Out of Scope）

1. **スキルディレクトリの可視性・常時自動マウント機構の製品改修（利用者回答 `A4` 確定）**:
   - `--skills-dir misc/skills` 等の起動引数・環境設定によるスキル常時マウントは**ユーザー環境設定・運用事項**とし、今回のカーネル／デーモン／ワークベンチの製品改修対象外とする（`ao-dev-kanban` 側の `/workspace/misc/skills/ao-dev-kanban/...` 直接読み取りフォールバック手順は引き続き維持する）。
2. **上流 `misc/skills/ao-dev-*` 7 本の変更**:
   - 上流の `misc/skills/ao-dev-{framework,plan,implement,explorer,reviewer,worker,acceptance}/`（およびその `references/`）は Ring 2 `LeadAgent` + Ring 3 `sys_spawn` モデルの参照正本として**完全無改変で維持**する。
3. **Patch 区分の単発カードに対する `ao-dev-kanban` 必須化**:
   - 新規依存・仕様変更を伴わない局所修正（Patch 区分）の従来単発カード運用では、`ao-dev-kanban`（計画文書展開や `progress/<cardId>.md` receipt・`Kind: acceptance` 別カード）を必須としない。**ただし、カードが `done` になった際の自動本流マージ・中間 `empty` 掃除・コンフリクト保護・`ws-card-*` 自動回収のランタイム機能は、Patch の通常カードも同様に恩恵を受ける**。
4. **カーネル保護境界・外部依存の緩和**:
   - Ring 0 ハードガード（生 `git`/`jj` コマンド実行禁止、職務分掌 SoD の自己承認禁止、`groupChatDeniedSyscalls`、VFS 保護領域 ACL）の緩和、新規外部 Pub パッケージや npm / 外部 CDN（`https?://`）の追加、および別件バックログの Gemini Protobuf 配列型スキーマ改修は対象外とする。
