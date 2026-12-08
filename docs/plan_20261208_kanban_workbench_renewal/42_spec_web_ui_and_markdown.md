# 42_spec_web_ui_and_markdown.md — 詳細設計：3 ペイン統合 Web UI・内蔵セーフ Markdown レンダラ・アセット埋め込み（`packages/agent_workbench/web/**`）

- **親仕様書**: [40_specification.md](./40_specification.md)
- **達成条件の正本**: [30_requirement.md](./30_requirement.md)（`REQ-01` 〜 `REQ-10`、合意 `U-01` 〜 `U-05`、技術境界 `A-01`）
- **接続サーバー設計**: [42_spec_acp_and_workbench_server.md](./42_spec_acp_and_workbench_server.md)（`[D-1411]` 〜 `[D-1417]`）
- **本書で定義する設計 ID**: `[D-1418]` 〜 `[D-1424]`

---

## 1. 3 ペイン統合レイアウト・左ペイン 2 系統インジケーター・中央チャット UI（`[D-1418]` 〜 `[D-1419]`）

D-1418: 新 3 ペイン統合レイアウト、トップバー `cwd` 切替ダイアログ、左ペイン 2 系統インジケーター（Selected / Activity）、Mode A 縮退統一（`U-05`）
- **対応 REQ**: `REQ-01`, `REQ-02`, `REQ-10`（合意 `U-05`）
- **対象ファイル**:
  - `packages/agent_workbench/web/index.html`
  - `packages/agent_workbench/web/styles.css`
  - `packages/agent_workbench/web/js/03_pane_left_and_header.js`（新構成、`[D-1424]`）
- **トップバーとプロジェクトディレクトリ切替 UI（`REQ-02`）**:
  1. **常時表示要素**:
     - ブランドタイトル（インライン `<svg viewBox="0 0 24 24">` は `E3-4` 遵守のため **`xmlns` 属性を一切記述しない**）。
     - モードバッジ `#mode-badge`（`Mode A` / `Bot Workbench` / `Bootstrap`）。
     - **カレントディレクトリバー `#cwd-display-pill`**: 現在のアクティブ `cwd` パス（省略なし確認用 `title` 属性＋末尾パス強調）、ワンクリックパスコピーボタン `#btn-copy-cwd`、現在の `jj` Change ID バッジ `#change-pill`、接続中 `botHome` バッジ `#bothome-pill`（未接続時は `Bot Home: 未接続`）。
     - **「プロジェクト切替 / Bot 接続」ボタン `#btn-open-workspace-dialog`**。
     - グローバルモデル `#session-model`・推論強度 `#session-reasoning-effort`・レイアウト表示切替 `#pane-tabs`・全体一時停止 `#btn-global-stop`・再開 `#btn-global-cont`・終了 `#btn-shutdown`、および直下のツール実行承認バナー `#permission-banner`。
  2. **プロジェクト切替・Bot フォルダ接続 `<dialog id="workspace-switch-dialog">`**:
     - 作業対象プロジェクト `cwd` 入力欄 `#ws-cwd-input`、Bot ホームフォルダ `botHome` 入力欄 `#ws-bothome-input`、最近使ったプロジェクト履歴ピル一覧 `#ws-recent-list`。
     - ローカルディレクトリ階層ブラウザ `#ws-dir-browser`（`GET /api/workspace/browse` を呼び出し、親フォルダへ移動・ドライブルート表示・サブフォルダクリック選択が可能。各行に `.jj` リポジトリバッジ `[.jj]` や Bot ホームバッジ `[SOUL.md]` を表示）。
     - オプションチェックボックス `#ws-init-jj`（「`.jj` が未作成のフォルダを `jj git init --colocate` で初期化して接続する」）。
     - 確定時は `POST /api/workspace/switch` を呼び出し、エラー（`NOT_A_JJ_REPO` 等）時はダイアログ内に明確なエラーメッセージを表示して現在の作業状態を維持する。
- **メイン 3 ペイン画面骨格と左ペイン 2 系統インジケーター（`REQ-01`）**:
  1. **CSS Grid 3 ペイン配置**:
     - `main#workbench-layout.workbench`: `grid-template-columns: 236px minmax(360px, 1.1fr) minmax(460px, 1.45fr);`
     - **左ペイン `#pane-left-bots`（細め固定〜可変幅: Bot / Profile リスト）**
     - **中央ペイン `#pane-center-chat`（シングル／グループ切替チャットエリア）**
     - **右ペイン `#pane-right-workspace`（5 タブ動的ワークスペース）**
  2. **左ペイン各プロファイル項目の 2 系統独立インジケーター**:
     - 各プロファイルカード `.bot-list-item[data-persona-id="<id>"]` は、アバターアイコン（内蔵 SVG/絵文字プリセットまたは検証済み `data:image/*` `<img>`）、表示名、`@<personaId>`、役割要約、有効モデル名を表示し、以下の **2 系統の視覚インジケーターを完全に分離** して同時描画する：
       - **系統 1：選択中インジケーター（Selected）**:
         - クラス `.is-selected`（`aria-selected="true"`）＋左端の太いスカイブルーアクセントバー＋選択バッジ `選択中`。
         - クリックすると `selectedPersonaId` が切り替わり、中央ペインがシングルチャットモードなら即座にそのプロファイルとの 1 対 1 会話履歴へ切り替わり、右ペインが「プロファイル設定」タブなら編集対象がそのプロファイルに切り替わる。
       - **系統 2：発言中・稼働中インジケーター（Activity）**:
         - プロファイルごとのリアルタイム稼働状態 `activityByPersona.get(personaId)` に基づき、選択状態とは無関係に独立点灯するピルバッジ＆パルスドット：
           1. `speaking`（`.activity-speaking`）: エメラルド／アンバー発光ドット＋**`発言中`**（シングル応答生成中、またはグループ議論で現在ターン発言中）
           2. `checking_intent`（`.activity-checking`）: 点滅ドット＋**`確認中`**（グループ議論ラウンドロビンで口を挟む要素を確認中）
           3. `workingCards > 0`（`.activity-working`）: ブルーバッジ **`作業中 (<N>)`**（`in_progress` カンバンカード実装・レビュー稼働中）
           4. `reflecting`（`.activity-reflecting`）: パープルバッジ **`内省中`**（`ws-retro-*` 事後内省ジョブ実行中）
         - これにより、「左ペインで `@architect` を選択中だが、グループチャットでは `@reviewer` が発言中で、裏のカンバンでは `@implementer` が作業中・内省中」という複合状態が一目で同時識別できる。
  3. **`--bot-home` 未指定（Mode A）起動時の統一 3 ペイン縮退表示（`U-05`）**:
     - Mode A 起動時も別レイアウトへ崩さず同一 3 ペイン DOM を維持し、左ペインには単一エントリ `Default Agent (@mode_a)`（選択中・発言中インジケーター有効）と、下部に **「Bot フォルダを選択／初期化」** ボタン `#btn-connect-bothome` を表示する。
     - Bot ホーム必須機能（グループチャットの複数 Bot 議論、共有テキストボード保存、新規プロファイル追加、自己改善スキル進行）を開いた際は、クラッシュや空画面にせず「Bot フォルダ（`--bot-home`）を接続するとマルチプロファイル機能が有効になります」という案内バナーと `#workspace-switch-dialog` 起動ボタンを表示する。

D-1419: 中央ペイン：シングル／グループ別テーマ UI、`maxBotTurns`・停止制御、ストリーム混線排除、インラインタスク完了通知＆次アクション
- **対応 REQ**: `REQ-01`, `REQ-03`, `REQ-04`, `REQ-06`（合意 `U-01`）
- **対象ファイル**:
  - `packages/agent_workbench/web/index.html`
  - `packages/agent_workbench/web/styles.css`
  - `packages/agent_workbench/web/js/04_pane_center_chat.js`
- **モード切替タブと明確な視覚テーマ変化（UI要求 2）**:
  - 中央ペイン最上部にモード切替タブ `#tab-chat-single`（**`シングルチャット`**）と `#tab-chat-group`（**`グループチャット (全員参加)`**）を配置し、`#pane-center-chat` の `data-chat-mode="single" | "group"` 属性を切り替える：
    1. **シングルチャットモード（`data-chat-mode="single"`）**:
       - 落ち着いたダークスレート／スカイブルー基調（`--chat-accent: #38bdf8`）。
       - 専用ヘッダー帯に「1 対 1 対話相手: `<アイコン> <表示名> (@<selectedPersonaId>)`」と実効モデル・推論強度を大きく表示する。
    2. **グループチャットモード（`data-chat-mode="group"`）**:
       - 一目でルームモードと判別できるよう、ヘッダー帯・外枠ボーダー・入力エリア背景をウォームティール／アンバー基調（`--chat-accent: #14b8a6` / `--chat-room-tint: rgba(20, 184, 166, 0.09)`）へ明確に変化させる。
       - ヘッダー帯に参加中全プロファイルのミニアバターチップ列 `#group-participants-bar`（現在発言中のアバターがハイライト）を表示する。
       - 入力フォーム上部にグループ専用コントロールバー `#group-controls-bar` を表示：
         - **Bot 最大発言回数 `maxBotTurns` 入力 `#group-max-turns`**（`<input type="number" min="1" max="30" value="6">`）
         - 現在のラウンド発言カウント表示 `#group-turn-counter`（例: `発言 2 / 6`）
         - **「議論を一時停止／打ち切り」ボタン `#btn-group-stop`**（`POST /api/chat/group/cancel`）
         - 議論進行中にユーザーがテキスト送信した場合は `interrupt: true` で割り込み投稿が可能。
- **ストリーム混線排除とリロード履歴復元（`REQ-03`, `REQ-04`）**:
  - クライアント状態は単一配列ではなく `timelinesByStreamKey = new Map()`（キー: `'chat:direct:<personaId>'` および `'chat:group'`）で分離管理する。
  - WebSocket `session_update` 受信時、`actor.contextId` が `'card:*'` / `'retro:*'` / `'consult:*'` のチャンクはチャットタイムラインへ **一切追加しない**（ツール呼出概要のみ右ペイン「ログ / プロセス」タブへ送る）。
  - 初回表示・左ペインのプロファイル切替・WebSocket 再接続（リロード）時は `GET /api/chat/history?mode=...&personaId=...` を呼び出し、デーモン永続履歴（`[D-1406]`）から会話とタスク通知カードを忠実に再描画する。
- **インライン構造化タスク完了・停止通知カードと次アクション（`REQ-06`）**:
  - チャットタイムライン内の `kind === 'task_notification'` エントリは、通常の会話バブルとは区別された構造化カード `.chat-task-notify-card` として描画し、カード ID・タイトル・遷移先状態バッジ（`REVIEW` / `DONE` / `NEEDS INPUT` / `BLOCKED` / `CONFLICT` / `FAILED`）・担当者／実装関与者を表示する。
  - 通知カード上に状態に応じたワンクリックアクションボタンを配置する：
    1. **`[差分 (jj diff) を確認]`**: `POST /api/diff` を取得して差分ビューアダイアログ `<dialog id="diff-viewer-dialog">` を開く。
    2. **`[承認して Done へ]`**（`toState === 'review'` 時）: `POST /api/board/transition`（`toState: 'done', actorType: 'human'`）を実行する。
    3. **`[差し戻し (Rework)]`**（`toState === 'review'` 時）: インライン入力欄で必須コメントを受け取り、`POST /api/board/transition`（`toState: 'in_progress'`）を実行する。
    4. **`[回答して再開]`**（`toState === 'needs_input'` 時）: `pendingInput.question` と選択肢ボタン＋自由回答欄を通知カード内にそのまま表示し、`POST /api/board/answer` で即 Resume させる。
    5. **`[次の Ready タスクを開始]`**（`toState === 'done'` 時、`Ready` カラムに待機カードが存在する場合に活性表示）: `Ready` カラム先頭（`sortOrder` 最小）カードを現在のチャットコンテキスト（`originChatContextId`）紐付けで `toState: 'ready'` / 実行開始させる。
  - またチャット入力欄横の **`[🔍 要件を分析してタスク分解]`** ボタン `#btn-chat-decompose` から、現在の入力要件（または直近の議論内容）を `POST /api/board/decompose` へ送り、`[D-1420]` の分解プレビューダイアログを直接開くこともできる。

---

## 2. 右ペイン 5 タブ構成と内蔵セーフ Markdown レンダラ（`[D-1420]` 〜 `[D-1423]`）

右ペイン `#pane-right-workspace` のヘッダーには以下の 5 タブと未読更新バッジ `.tab-unread-dot` を常設する（`REQ-01`）：
1. `#rtab-kanban` — **`カンバン`**
2. `#rtab-shared-board` — **`共有テキスト`**
3. `#rtab-profiles` — **`プロファイル設定`**
4. `#rtab-growth` — **`自己改善・スキル`**
5. `#rtab-logs` — **`ログ / プロセス`**

D-1420: 右ペイン［カンバン］：マトリクス廃止・横 1 列 6 カラム（独立 `Blocked` `U-03`）、常時編集 `<dialog>`、分解プレビュー一括起票 `<dialog>`（`U-02`）
- **対応 REQ**: `REQ-05`, `REQ-06`（合意 `U-02`, `U-03`）
- **対象ファイル**:
  - `packages/agent_workbench/web/index.html`
  - `packages/agent_workbench/web/styles.css`
  - `packages/agent_workbench/web/js/05_pane_right_kanban.js`
- **マトリクス配置の完全廃止と横 1 列 6 カラム CSS / DOM 設計（`U-03`）**:
  - 旧 `grid-template-columns: repeat(3, ...)` および旧下部固定 `#card-detail-panel` を廃止する。
  - `#kanban-lanes.kanban-lanes` のスタイルを **`display: flex; flex-direction: row; flex-wrap: nowrap; overflow-x: auto; gap: 10px; flex: 1; min-height: 0; align-items: stretch;`**（各 `.lane` は `flex: 0 0 230px; display: flex; flex-direction: column;`、内部 `.lane-body` は独立縦スクロール `overflow-y: auto;`）とする。ビューポート幅が狭い場合でも **決して 2 段・3 段のマトリクスへ折り返さず**、1 カラム 1 項目の横 1 列 6 カラムを厳守する。
  - **6 カラム DOM（`data-lane` 属性）と分類関数 `canonicalLaneForCard(card)`**:
    1. `data-lane="backlog"`（**`Backlog`**）: `backlog`, `paused`
    2. `data-lane="ready"`（**`Ready`**）: `ready`（旧互換 `todo`）
    3. `data-lane="in_progress"`（**`In Progress`**）: `in_progress`（旧互換 `running` および `card.queued === true`）
    4. `data-lane="blocked"`（**`Blocked`** — 独立警告カラム、アンバー／レッド強調枠）: **`needs_input`, `blocked`, `conflict`, `failed`**（および `card.hasConflicts === true`）。カード先頭に停止理由バッジ（`NEEDS INPUT` / `BLOCKED` / `CONFLICT` / `FAILED`）を強調表示する。
    5. `data-lane="review"`（**`Review`**）: `review`（未解決競合なし）
    6. `data-lane="done"`（**`Done`**）: `done`
- **ツールバー・プロジェクトフィルタ・順列（優先順）操作**:
  - カンバン上部バーに **`[＋ タスク追加]`** ボタン `#btn-new-card`、**プロジェクト絞り込みセレクト `#board-workspace-filter`**（`現在のプロジェクト (cwd) のみ` / `全プロジェクトのカード`）、例外状態フィルタ `#board-exception-filter` を配置する。
  - 各カラム内のカードは `(sortOrder, createdAtUtc, cardId)` 昇順で描画し、各カード上にワンクリック順列移動ボタン（`⤒` 先頭へ、`▲` 上へ、`▼` 下へ → `POST /api/board/reorder`）および `▶ 開始` ボタン（`backlog` / `ready` / `paused` 時、現在のチャットまたはボードから実行開始）を備える（HTML5 ドラッグ＆ドロップ並び替えも同一 `POST /api/board/reorder` に結線）。
- **登録後も常時編集可能なチケット作成・詳細・編集統合 `<dialog id="card-editor-dialog">`（UI要求 6, 7）**:
  - 新規作成（`mode = 'create'`）と、登録済みカードクリック時の詳細確認・常時編集（`mode = 'edit'`）をポップアップ `<dialog>` で行う。
  - **常時編集可能フィールド**: `title`, `description`, `acceptanceCriteria`, `assigneePersonaId`, `reviewerPersonaId`（同一プロファイル選択時は UI バリデーション警告＋サーバー `EINVAL` 拒否）, `targetWorkspaceDir`, `parentTaskId`, `assignedModel`, `assignedReasoningEffort`, `maxReworks`, `maxReplans`, `CardBudget`（`maxTotalTokens`, `maxUncachedPromptTokens`, `maxCostMicroUsd`）。
  - **ガバナンス保護・詳細操作セクション（編集モード時）**:
    - カーネル記録の `implementedByPersonaIds`、`workingChangeId`、`reworkCount`、累積消費トークンメーターは **Read-Only 表示のみ**（入力フォームを持たず改ざん不可）。
    - ダイアログ内アクションバーから、`[保存 (Update)]`（`POST /api/board/update`）、`[🔍 要件分析＆タスク分解]`（当該チケットを `sourceCardId` として分解プレビューを起動）、`[▶ 実行開始]`、`[差分 (jj diff)]`、`[Approve -> Done]`、`[Rework 差し戻し]`、`[needs_input 回答 & Resume]`、`[ワークスペースファイル編集]`（既存 `#edit-dialog` / `stack_edit` 連携）をすべて実行できる。
- **要件分析＆タスク分解プレビュー `<dialog id="decompose-preview-dialog">`（`U-02`）**:
  - `POST /api/board/decompose` の応答（`analysisSummary` と `subtasks` 配列）を表示する。
  - ユーザーは各サブタスク行について、① 採用チェックボックス（除外可能）、② タイトル、③ 説明・受入条件、④ 担当プロファイル（`assigneePersonaId`）、⑤ 独立レビュアー（`reviewerPersonaId`）、⑥ 順序（上下移動）および Stacked 依存有無を自由に微調整できる。
  - **`[カンバンへ一括反映]`** ボタン押下時に採用チェック済みのサブタスク配列を `POST /api/board/batch_create` へ送信して一括起票する（キャンセル時はカードを 1 枚も作成せず閉じる）。

D-1421: 右ペイン［共有テキスト］（`U-04`）と、`https?://` ゼロ・`.innerHTML` ゼロ・XSS 完全無害化の内蔵セーフ Markdown DOM レンダラ
- **対応 REQ**: `REQ-07`, `REQ-08`, `REQ-10`（技術境界 `A-01`、合意 `U-04`）
- **対象ファイル**:
  - `packages/agent_workbench/web/js/02_markdown_renderer.js`
  - `packages/agent_workbench/web/js/06_pane_right_boards_profiles.js`
  - `packages/agent_workbench/web/styles.css`
- **共有テキストボード UI（`#rtab-panel-shared-board`、`U-04`）**:
  1. **ヘッダー＆過去ボード呼び出しバー**:
     - 保存済みボード一覧ドロップダウン（およびサイドリスト切替）`#shared-board-selector`（`updatedAtUtc` 降順で過去リストを表示し、選択すると `POST /api/shared_boards/activate` または `GET /api/shared_boards/get` で即座に呼び出し閲覧・編集可能）。
     - **`[＋ 新規ボード]`** ボタン `#btn-shared-board-new`（タイトルと任意 `boardId` 指定）、ボードタイトル編集欄 `#shared-board-title`、最終更新メタバッジ `#shared-board-meta`（例: `最終更新: @architect (2026-12-08 12:15:20)`）。
  2. **表示モード切替とユーザー編集**:
     - モード切替ボタングループ：`[編集]`（`edit`） / **`[Markdown プレビュー]`**（`preview`） / `[左右分割]`（`split`）。
     - アクションボタン：`[保存]`（`POST /api/shared_boards/save`、`mode: 'overwrite'`）、`[本文をクリア]`（確認後 `mode: 'clear'`）、`[ボード削除]`（確認後 `POST /api/shared_boards/delete`）。
     - WebSocket で `shared_board_event` を受信した際：
       - ユーザーが未保存の手編集中（`sharedBoardDirty === true`）でなければエディタとプレビューを即座に最新本文へ自動更新し、右ペインタブが非アクティブなら「共有テキスト」タブに更新ドットを点灯する。
       - ユーザーが未保存の手編集中に Bot 更新が到着した場合は、手入力を勝手に上書き消去せず「` reload` 通知バナー（`@<actorId> がボードを更新しました [最新を読み込む]`）」を表示して入力保護と共同編集性を両立する。
- **内蔵セーフ Markdown DOM レンダラ `renderSafeMarkdown(containerEl, markdownSource)` の厳密仕様（技術境界 `A-01`）**:
  1. **外部ライブラリゼロ・`.innerHTML` 完全ゼロ**:
     - `containerEl.replaceChildren()` で既存ノードをクリアした後、行単位のブロックパーサとインライントークナイザから **`document.createElement(tag)` と `node.textContent = text` のみ** を使って DOM ツリーを構築する（`innerHTML`, `outerHTML`, `insertAdjacentHTML`, `DOMParser` は一切使用しない）。
     - これにより、Markdown 原文中に `<script>alert(1)</script>`, `<img src=x onerror=alert(1)>`, `<svg onload=alert(1)>` 等のいかなる悪意ある生 HTML 文字列が含まれていても、すべてプレーンな Text ノードとして描画され、**XSS 発火の可能性が物理的にゼロ** となる（同時に既存 `kanban_workbench_ui_test.dart` の `.innerHTML` ゼロ検査にも 100% 合格する）。
  2. **`https?://` 文字列リテラル完全ゼロの URL スキーム検証規則（`E3-4` 絶対遵守）**:
     - `stage3_architecture_and_purity_test.dart` の `RegExp(r'https?://', caseSensitive: false)` 全文検査に抵触しないよう、`02_markdown_renderer.js` を含む全 `web/**` ファイル（コメント・正規表現・文字列定数すべて）に **`http://` や `https://` という連続文字列を 1 箇所たりとも記述してはならない**。
     - Markdown リンク `[label](rawHref)` の安全性判定は以下の `sanitizeLinkHref(rawHref)` ロジック（`://` を含まない `URL.protocol` 比較）で実装する：
       ```javascript
       function sanitizeLinkHref(rawHref) {
         const trimmed = String(rawHref || '').trim();
         if (!trimmed) return null;
         if (trimmed.startsWith('#') || trimmed.startsWith('/') || trimmed.startsWith('./') || trimmed.startsWith('../')) {
           return trimmed;
         }
         try {
           const parsed = new URL(trimmed);
           const proto = parsed.protocol.toLowerCase();
           if (proto === 'http:' || proto === 'https:' || proto === 'mailto:') {
             return parsed.href;
           }
         } catch (_) {
           return null;
         }
         return null;
       }
       ```
     - `sanitizeLinkHref` が非 null を返した場合のみ `<a rel="noopener noreferrer" target="_blank">` を生成し、`javascript:`, `data:`, `vbscript:`, `file:` 等で `null` となった場合はリンク化せず `<span>` に `textContent` として出力する。
  3. **サポートする Markdown 装飾構文**:
     - 見出し（`#` 〜 `######` → `h1` 〜 `h6`）、水平線（`---` / `***` → `hr`）
     - フェンスドコードブロック（`` ```lang ... ``` `` → `pre.md-code > code`、言語ラベルバッジ付き）
     - 引用ブロック（`> ...` → `blockquote.md-quote`）
     - 箇条書きリスト・チェックリスト（`- ` / `* ` / `- [x] ` / `- [ ] ` → `ul > li`、チェックボックス装飾付き）および番号付きリスト（`1. ` → `ol > li`）
     - GFM テーブル（`| A | B |` + `|---|---|` → `table.md-table > thead / tbody > tr > th / td`）
     - 段落およびインライン装飾（`` `code` `` → `code`, `**bold**` → `strong`, `*italic*` → `em`, `~~strike~~` → `del`, `[label](url)` → 安全検証済み `a`）

D-1422: 右ペイン［プロファイル設定］CRUD UI（アイコン設定・`profile.yaml`・定義 Markdown エディタ＆プレビュー・アーカイブ削除）
- **対応 REQ**: `REQ-01`, `REQ-08`
- **対象ファイル**:
  - `packages/agent_workbench/web/js/06_pane_right_boards_profiles.js`
  - `packages/agent_workbench/web/index.html`
- **UI 構成と操作フロー（`#rtab-panel-profiles`）**:
  1. **モードと対象選択**:
     - 左ペインのプロファイル選択と同期して既存プロファイルの確認・編集フォームを表示する。左ペインの「＋ 新規プロファイル」または本タブ上部の「＋ 新規作成モード」を押すと空の新規作成フォームに切り替わる。
  2. **フォーム入力項目**:
     - `personaId`（新規作成時のみ編集可、`[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}` パターンガイド付き；既存編集時は Read-Only 表示）。
     - `displayName`（表示名）。
     - **アイコン設定**: 内蔵プリセットアイコンピッカー（`preset:lead`, `preset:architect`, `preset:coder`, `preset:reviewer`, `preset:tester`, `preset:security`, `preset:docs`, `preset:spark`）＋ローカル画像ファイル選択（`<input type="file" accept="image/png,image/jpeg,image/webp,image/gif">`、`64 KiB` 超の場合はクライアント側でも警告トーストを出し、`FileReader.readAsDataURL` で `data:image/...;base64,...` 化してプレビュー表示）＋アイコンクリアボタン。
     - **マニフェスト設定（`profile.yaml`）**: `preferredModel`（利用可能モデル候補 `<datalist>` 付き入力）、`fallbackModel`、`preferredReasoningEffort`（`default`/`off`〜`max` セレクト）、`temperature`（`0.0`〜`2.0` step `0.05` 数値入力）、`allowedTools`（カンマ／改行区切り、空欄は制限なし）、`writableSubpaths`（改行区切り、空欄は制限なし）。
     - **定義 Markdown ファイルタブエディタ**: `[SOUL.md]` `[AGENTS.md]` `[MEMORY.md]` `[共通 WORKSPACE.md]` を切り替えられるテキストエリアと、`[編集]` / `[Markdown プレビュー]`（`[D-1421]` `renderSafeMarkdown` 共用）トグル。
  3. **保存・即時反映・アーカイブ削除**:
     - `[保存して即時反映]` 押下時、新規なら `POST /api/personas/create`、既存なら `POST /api/personas/update` を呼び出す。成功するとデーモン側で自動 `context_reload` が完了しており、`refreshStateOnly()` により左ペイン一覧・グループチャット参加者・カンバン担当者ドロップダウンへ無再起動で即時反映される。
     - サブプロファイル（`personaId !== 'default'`）表示時のみ `[アーカイブ削除]` ボタン（確認ダイアログ付き → `POST /api/personas/delete`）を表示する。

D-1423: 右ペイン［自己改善・スキル］リアルタイム内省進行モニター＆`Reflect Now`／昇格／Revert と、［ログ / プロセス］監視タブ独立分離
- **対応 REQ**: `REQ-01`, `REQ-09`
- **対象ファイル**:
  - `packages/agent_workbench/web/js/07_pane_right_growth_logs.js`
  - `packages/agent_workbench/web/index.html`
- **タブ 4：［自己改善・スキル］（`#rtab-panel-growth`）**:
  1. **セクション A：内省パイプライン進行モニター（デバッグ用、`GET /api/growth/status` 接続）**:
     - 上部にプロファイル選択（既定は左ペイン `selectedPersonaId`）＋ **`[🧠 今すぐ内省を実行 (Reflect Now)]`** ボタン `#btn-reflect-now`（`POST /api/growth/reflect`、`wait: false` で非同期起動しリアルタイム遷移を観測可能、または完了イベントで自動再取得）＋ `[状態更新]` ボタンを配置。
     - **プロファイル別バッファ＆タイマー一覧テーブル**: 各プロファイルの「稼働状態（`IDLE` / `TIMER WAITING` / `REFLECTING`）」「未蒸留ターン数（`bufferedTurnCount`）」「摩擦イベント数（`bufferedFrictionCount`）」「アイドルタイマー予定発火時刻／残り秒」「直近結果要約」を一覧表示する。
     - **内省ジョブキュー＆デバッグ結果リスト（`recentJobs`）**: `pending` / `running`（隔離 `ws-retro-<jobId>` 稼働バッジ付き）/ `completed` / `noop` / `conflict_pending` / `failed` の各ジョブについて、`jobId`・`personaId`・`triggerReason`（`idle_after_task` / `card_done` / `card_rework` / `rollback` / `manual_reflect`）・変更スキル名、および **なぜスキル化されなかったかを示す `noopReason`**・失敗時の `errorMessage`・競合時の `conflictedFiles`（その場で破棄ボタン付き）を明確に表示する。
  2. **セクション B：スキル成熟度・統計・共有昇格（既存インスペクタ進化）**:
     - 選択中プロファイルの個人スキル（`tentative` / `verified` / `core`）・共有スキル（`shared`）・未承認の共有昇格提案（`proposals`）を一覧表示し、発動統計（`activated` / `success` / `rework`）、`SKILL.md` 本文のセーフ Markdown プレビュー、および `verified`/`core` スキルの **`[共有スキルへ昇格 (Promote to Shared)]`**（`POST /api/skills/promote`）を提供する。
  3. **セクション C：成長タイムライン＆ 2 段階安全 Revert**:
     - `[growth:*]` / `[genesis:*]` コミット一覧（`changeId`, 対象プロファイル, 変更ファイル, `diffStat`）と **`[Revert Growth]`** ボタン（`POST /api/growth/revert`）を提供する。
- **タブ 5：［ログ / プロセス］（`#rtab-panel-logs`）**:
  1. **稼働プロセス監視＆シグナル制御**:
     - `/api/state` の `processes`（Lead PID 1 および Ring 3 `WorkspaceWorker` / `Explorer` / `WebResearcher` / `ConflictResolver` 子プロセス）の PID・プロファイル・状態・Heartbeat `step`/`idle` を表示し、プロセス単位の `SIGSTOP`（一時停止）・`SIGCONT`（追加制約メッセージ注入再開）・`SIGKILL`（強制終了）ボタンを提供する。
  2. **統合イベントログビューア**:
     - 旧中央ペイン横の `Team Room` から完全分離したイベントストリーム（`tool_call`, `tool_call_update`, `team_event`, `board_event`, `growth_event`, `shared_board_event`, `workspace_event`）を種別フィルタ（`すべて` / `ツール・Syscall` / `チーム連携` / `カンバン` / `自己改善`）とクリアボタン付きで時系列表示する。

---

## 3. Web アセットモジュール構成・`embed_web_assets.dart`・差分更新規則（`[D-1424]`）

D-1424: `web/js/` 8 モジュール構成（`expectedWebJsFiles` 更新）、WebSocket イベント限定リフレッシュ拡張、AOT 3 `.exe` ＆ `E3-4` 純粋性統合
- **対応 REQ**: `REQ-01`, `REQ-07`, `REQ-09`, `REQ-10`（技術境界 `A-01`）
- **対象ファイル**:
  - `packages/agent_workbench/tool/embed_web_assets.dart`
  - `packages/agent_workbench/web/index.html`
  - `packages/agent_workbench/web/styles.css`
  - `packages/agent_workbench/web/js/01_state_and_api.js` 〜 `08_ws_and_init.js`（旧 `02`〜`05` を再編置換）
  - `packages/agent_workbench/lib/src/kanban_ui_assets.dart`（`embed_web_assets.dart` による自動生成物）
  - `packages/agent_workbench/test/kanban_workbench_ui_test.dart`
- **`expectedWebJsFiles` の確定リスト（計 8 JS ファイル、Web 実ファイル総計 10 ファイル）**:
  `packages/agent_workbench/tool/embed_web_assets.dart` の `expectedWebJsFiles` 定数を以下の 8 ファイルに更新する（`stage3_architecture_and_purity_test.dart` L494 の `greaterThanOrEqualTo(7)` 条件を無修正で満たす）：
  ```dart
  const List<String> expectedWebJsFiles = <String>[
    '01_state_and_api.js',
    '02_markdown_renderer.js',
    '03_pane_left_and_header.js',
    '04_pane_center_chat.js',
    '05_pane_right_kanban.js',
    '06_pane_right_boards_profiles.js',
    '07_pane_right_growth_logs.js',
    '08_ws_and_init.js',
  ];
  ```
- **WebSocket イベント種別限定リフレッシュとキャッシュ失効規則（`[D-1326]` の拡張継承）**:
  不要な HTTP 多重リクエストを防ぎつつ UI のリアルタイム性を保つため、`08_ws_and_init.js` の `handleWsMessage(msg)` は以下のスコープ限定更新を行う：
  1. **`snapshot`**（初回・WS 再接続）: `state = msg` を反映し、アクティブなチャット履歴（`refreshActiveChatHistory()`）を復元。Mode B/C 時は `personaInspectorStale = true`, `growthTimelineStale = true`, `growthStatusStale = true`, `sharedBoardsStale = true` とし、現在開いている右ペインタブのデータ（およびバックグラウンドの `growthStatus` / `sharedBoards` 一覧）を取得する。
  2. **`session_update`**:
     - `actor.contextId` が `'chat:direct:*'` または `'chat:group'` の `agent_message_chunk`: 該当チャットストリームへチャンク追記＋左ペイン `speaking` インジケーター更新＋中央チャット再描画のみ（**HTTP API 呼び出し `0` 回**）。
     - `tool_call` / `tool_call_update`: 右ペイン「ログ / プロセス」配列への追記のみ（**HTTP API 呼び出し `0` 回**）。
  3. **`chat_event`**:
     - `speaking_state`: 左ペインの `speaking` / `checking_intent` / `idle` インジケーターとグループ進行カウンタを即時更新（**HTTP API 呼び出し `0` 回**）。
     - `message_appended` / `task_notification` / `group_round_finished`: 該当チャットストリームへエントリをインプレース反映して中央ペインを更新（**HTTP API 呼び出し `0` 回**）。
  4. **`team_event`**: 右ペイン「ログ / プロセス」ログ追記のみ（**HTTP API 呼び出し `0` 回**）。
  5. **`board_event`**: `msg.card` が完全カードペイロードなら `upsertCardInState(card)` でインプレース更新し、左ペインの `workingCards` カウントと右ペイン「カンバン」を再描画する（`cards_reordered` やヘッダー同期が必要な遷移時のみデバウンス `scheduleStateOnlyRefresh()` を呼び、`inspectSelectedPersona` や `refreshGrowthTimeline` は一切呼ばない）。
  6. **`shared_board_event`**: `sharedBoards` キャッシュと表示中ボード（未編集中時）をインプレース更新し、非アクティブタブなら未読ドットを点灯する（**HTTP API 呼び出し `0` 回**）。
  7. **`persona_event`**: `personaInspectorStale = true` とし、`scheduleStateOnlyRefresh()`（左ペイン Bot 一覧更新）および選択中プロファイル該当時は `inspectSelectedPersona({ force: true })` を実行する。
  8. **`growth_event`**:
     - `msg.kind === 'job_started'` の場合は該当 `msg.personaId` の左ペイン `reflecting` インジケーターを即点灯し、`growthStatusStale = true` として `refreshGrowthStatus({ force: true })` を実行。
     - 完了系イベント（`skill_created`, `skill_patched`, `skill_promoted`, `skill_promoted_shared`, `growth_reverted`, `noop`, `conflict_pending`, `job_failed`, `persona_bootstrapped`）時は左ペイン `reflecting` を更新し、`growthStatusStale = true` / `growthTimelineStale = true` として進行状況とタイムライン（および該当プロファイル選択時は `inspectSelectedPersona`）を更新する。
  9. **`workspace_event` / `workspace_switched`**: 全ストリームキャッシュとボードフィルタを新スコープへ切り替え、`refresh()` ＋ `refreshActiveChatHistory()` を実行する。
- **テスト・ビルド同期契約**:
  - `web/**` 編集後は必ず `mise exec -- dart run packages/agent_workbench/tool/embed_web_assets.dart` で `lib/src/kanban_ui_assets.dart` を再生成し、`--check` で一致を確認してから `mise run build`（単体 AOT 3 `.exe` 再ビルド）を実行する。
  - `window.__fmWorkbenchHelpers` に `escapeHtml`, `renderSafeMarkdown`, `sanitizeLinkHref`, `canonicalLaneForCard`, `handleWsMessage`, `selectPersona`, `getCacheState` を公開し、`kanban_workbench_ui_test.dart` から純粋性・6 カラム分類・キャッシュ失効・DOM 構造を直接検証可能にする。

---

## 4. `30_requirement.md` 受入条件に対応する確認観点・テスト手順（Web UI / Markdown / Bundler 層）

1. **`E3-4` 純粋性・`https?://` 完全ゼロ・`.innerHTML` ゼロ・CSP 検証（`REQ-01`, `REQ-07`, `REQ-10`, `E1`, `E3`）**:
   - `dart run packages/agent_workbench/tool/embed_web_assets.dart --check` が終了コード `0` で成功すること。
   - `packages/agent_workbench/web/**` 全 10 ファイル、`lib/src/kanban_ui_assets.dart`、および実行中 `KanbanServer` の `GET /` レスポンス HTML 全文に対し、`RegExp(r'https?://', caseSensitive: false)` マッチが **`0` 件**、`xmlns=` が **`0` 件**、インライン `on*=` ハンドラが **`0` 件**、JS 内の `.innerHTML` が **`0` 件** であることを `stage3_architecture_and_purity_test.dart` および `kanban_workbench_ui_test.dart` で自動検証する。
2. **新 3 ペイン DOM 構造・2 系統インジケーター・シングル/グループテーマ・右 5 タブ検証（`REQ-01`, `REQ-05`, `REQ-09`, `E1`, `E2`）**:
   - `GET /` HTML に左ペイン `#pane-left-bots`（Selected / Activity 2 系統インジケータークラス定義）、中央ペイン `#pane-center-chat`（`#tab-chat-single`, `#tab-chat-group`, `#group-max-turns`, `#btn-group-stop`）、右ペイン `#pane-right-workspace` の 5 タブ（`#rtab-kanban`, `#rtab-shared-board`, `#rtab-profiles`, `#rtab-growth`, `#rtab-logs`）、横 1 列 6 カラム（`data-lane="backlog" | "ready" | "in_progress" | "blocked" | "review" | "done"`、CSS `flex-wrap: nowrap` でマトリクス `grid-template-columns: repeat(3` 不在）、および各 `<dialog>`（`#workspace-switch-dialog`, `#card-editor-dialog`, `#decompose-preview-dialog`, `#diff-viewer-dialog`）が存在することを自動テストで検証する。
3. **内蔵セーフ Markdown パーサ＆ XSS 完全無害化検証（`REQ-07`, `E1`）**:
   - 見出し・リスト・コードブロック・表・引用・`http:`/`https:` リンクの変換ロジックと、`<script>window.__xss=1</script>`, `<img src=x onerror=alert(1)>`, `[click](javascript:alert(1))`, `[click](data:text/html,<script>alert(1)</script>)` 入力時に危険スキームがすべて `null` 拒否され生タグが `textContent` に閉じ込められることを自動テストで検証する。
