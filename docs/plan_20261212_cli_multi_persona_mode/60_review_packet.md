# 60_review_packet.md — 利用者向けレビュー案内（`acp_cli_client` マルチペルソナ Bot モード導入＆テスト CLI 実用拡張）

- **プランディレクトリ**: `docs/plan_20261212_cli_multi_persona_mode/`
- **計画版 / 状態**: 初回計画版 `r1` / **`ready`**（独立計画レビュー `PT-04` 通過：`Critical: 0 件 / Must-fix: 0 件 / Suggest: 2 件`）
- **基準ソース版**: Git HEAD `aa53cbd0c4cbc6da99831cc94d3d2b2f73cab0bd`

---

## 1. 利用者の判断事項（最初にご確認ください）

- **実装開始前に必要な新規のご判断**: **なし（`0` 件）**
  - ご指示いただいた方針（Single / Bot 2 モード分離と Bot Home 自動検出、`--persona` 未指定時 `group`／指定時 `1:1` と `/use` 動的切替、Mode B/C 両対応カンバン操作、共有ボード議事録からの実用要素取り込み）および細部「おまかせ」合意に基づき、現行 7 パッケージ実装・既存 119 テストと矛盾なく全仕様が確定しています。このまま実装工程（`fm-dev-implement`：`WP-1` から着手）へ進めます。
- **おまかせ合意に基づき採用した主要な設計決定（`OMK-01`〜`OMK-06` — 変更をご希望の場合のみお知らせください）**:

| ID | 論点 | 採用設計（推奨案） | 採用理由・利用者への効果 | 検討・見送った代案 |
| :---: | :--- | :--- | :--- | :--- |
| `OMK-01` | **`--mode` 明示切替と矛盾指定の扱い**（`REQ-01`） | `--mode auto\|single\|bot`（既定 `auto`）。`--mode bot` で Bot Home 不在、または `--mode single` と `--bot-home` / `--persona` 同時指定時は終了コード `64` で即エラー。Bot Home 内での `--mode single` 単独指定は自動検出抑止（Mode A 強制起動）として許容 | テストで意図したモードを確実に強制でき、誤指定による意図せぬモードフォールバック事故を防げる | 矛盾指定を無視して自動フォールバックする案（テスト結果の誤認を招くため却下） |
| `OMK-02` | **モード別コマンド分離と `/kanban`・`/stack` の扱い**（`REQ-01`, `REQ-03`） | `/use`, `/personas`, `/kanban`, `/board` を Bot モード（Mode B / Mode C 両方）コマンドとし、Single モードではモード外として明示エラー拒否。Single モードは既存の `/stack` を維持し、低レベル RPC 直接検証は両モード共通の `/rpc` で提供。`/workspace switch` でモード変化時は CLI モードも連動更新 | モード分離の明快さと Mode B/C カンバン対応を満たしつつ、既存の Single モード `/stack` 互換も維持できる | `/kanban` を Single モードでも常時開放する案（モード分離の意図が薄れるため見送り） |
| `OMK-03` | **Bot モード `group` 既定時の基準セッション保持**（`REQ-02`） | `--persona` 未指定（対話送信先＝`group`）で起動した際も代表ペルソナ（`default`）の基準セッションを保持し、通常テキスト入力は `group_chat_send` へ送りつつ `/context`, `/reload`, `/skills`, `/growth`, `/status` 等の既存バッチコマンドをそのまま動作させる | 「既定グループチャット送信」と「既存 `--bot-home` バッチテスト 100% 後方互換」を両立できる | `group` 中はセッションを持たず `/context` 等をエラーにする案（既存バッチ互換を壊すため却下） |
| `OMK-04` | **`/board append` の入力方式と安全既定値**（`REQ-04`） | `StdinLineRouter`（承認確認・mid-turn 制御）と競合しない `/board append [boardId] --file <path>`（UTF-8）を採用し、CLI 既定を `mode=append`, `setActive=false` に固定 | サーバー既定（`overwrite` / `setActive=true`）による誤上書きを防ぎ、REPL・バッチ双方で決定論的に追記できる | stdin 複数行読込案（REPL・承認プロンプトの stdin ルーティングと競合するため却下） |
| `OMK-05` | **`/diff` のリビジョン vs タスク ID 解決**（`REQ-06`） | `/diff [--rev <rev> \| --task <taskId> \| <revOrTaskId>]` とし、単一引数 `<arg>` は既知タスク／カードに存在すれば `taskId`、それ以外は `rev` として `_fm_agent_os/jj_diff` に渡す | 既存の `/diff <taskId>` を壊さずに、`/diff @-` が `TASK_NOT_FOUND` で失敗していた不具合を解消できる | 常に `rev` として送る案（既存の `/diff <taskId>` 互換を壊すため却下） |
| `OMK-06` | **`/board read` の `--raw` と `--resume-session` コールド復元**（`REQ-04`, `REQ-06`） | `/board read` は既定でメタデータヘッダ付き、`--raw` 指定時は余分な文字なしの完全生本文出力とする。併せて新規子デーモン起動時の `--resume-session <id>` を成立させる最小補強を `AcpServer.requireOrReloadSession` / `onStatus` に入れる | REPL での視認性と厳密文字一致検証を両立し、ダミーセッション生成なしで再起動後 Resume が機能する | ヘッダなし固定案（複数行バッチ出力で境界判別が困難になるため見送り） |

---

## 2. 誰のどんな操作・結果がどう変わるか

1. **起動するだけで Single Agent モードと Multi-Persona Bot モードが自動判別・分離される（`REQ-01`）**
   - `acp_kanban_app` と共通化された Bot Home 判定（`packages/agent_wire` の `WorkspaceModeResolver`：`.jj` + `SOUL.md` / `profile.yaml`）により、Bot リポジトリ内で `--bot-home` を省略しても自動で **Bot モード（`mode_b` / `mode_c`）** で起動します。
   - バナー・REPL プロンプト（`> ` vs `[bot:group]> ` / `[bot:@chato]> `）・`/help` がモードごとに整理され、Single モードで Bot 専用コマンドを打った場合は LLM へ誤送信せず明示エラーを返します。
2. **グループチャットと各ペルソナ 1:1 対話を `/use` で自在に往復できる（`REQ-02`）**
   - Bot モードで `--persona` 未指定時はグループチャット（`group_chat_send`）が既定となり、誰の発言・ツール実行かが `[@<personaId>]` 付きでリアルタイム表示され、`Ctrl+C` / `/cancel` で協調停止（`group_chat_cancel`）できます。
   - `/use @chato` → `/use group` → `/use @chato` のように動的に切り替えられ、ペルソナごとの 1:1 セッション文脈が保持されます。
3. **Mode B / Mode C 両対応のカンバン操作と共有テキストボード安全操作が CLI で完結する（`REQ-03`, `REQ-04`）**
   - `/kanban`（`list`, `show`［`discussionLog` レビュー履歴全文含む］, `create`, `update`, `transition`, `next`, `answer`, `continue`, `review`）と `board_event` 通知表示により、ターミナルからタスク投入〜自律実行〜レビュー確認まで一気通貫で操作・観測できます。
   - `/board`（`list`, `read [--raw]`, `append --file`, `active`）により、安全な既定値（`mode=append`, `setActive=false`）、新規作成時の `created=true` 明示、`append` 応答・エラー・イベント通知での本文非露出、timeout 時の自動再試行禁止を徹底した共有ボード操作が可能になります。
4. **ペルソナ検査・履歴・ワークスペース切替・汎用 `/rpc`・テスト事故防止が揃う（`REQ-05`, `REQ-06`）**
   - `/personas [list | inspect]`（HTTP 通信ゼロ）、`/history`、`/workspace [status | browse | switch]`、任意の daemon RPC を生 JSON で直接叩ける `/rpc`、未知 `/` コマンドの fail-closed 拒否（タイポの LLM 誤送信ゼロ）、バッチ検証用 `--quiet` / `--fail-fast` / `--batch-file` / `--kanban-max-steps`、および既存 4 不具合（`/diff`, `/reflect`, `--resume-session`, `/answer` mid-turn）の修正が入ります。
5. **運用前提と CLI 正本リファレンスが日英・チートシート込みで整備される（`REQ-07`）**
   - `README.md` / `README.en.md`（同一 Bot Home への複数 daemon 同時起動禁止・`read` 出力の CI ログ露出注意・`human/human` 監査非証明）、`docs/ref_cli.md`、`docs/cheatsheet/shared_board_cli_ops.md` を実装と完全一致させて更新します。

---

## 3. 範囲・対象外・主要な技術制約

- **今回の範囲（すべて `今回実装`）**: `REQ-01`〜`REQ-08`（設計 ID `D-1601`〜`D-1616`、ワークパッケージ `WP-1`〜`WP-6`）。先送り（`後続移管`）は `0` 件です。
- **対象外（合意済み見送り事項）**:
  - 全 CLI コマンド横断の JSON Lines バッチ出力プロトコル策定（元議事録 P1）
  - 同一 Bot Home を共有する複数 `agent_os_daemon` プロセス間の OS ファイルロック／単一 daemon 化（元議事録 U-2）
  - `acp_kanban_app`（Web UI）との共有テキスト操作共通化・`/board read` 実装レベルマスキング（元議事録 `card_06`）
  - 認証ベースの実行者監査証明（元議事録 D-3）、新規外部 Pub パッケージ追加、未要求の非機能数値目標の新設
- **維持する主要制約（`REQ-08`）**:
  - 7 パッケージ Pure-Wire 境界（`E3-1`〜`E3-5`）、デーモン `stdout` 100% NDJSON 純度、秘密マスク、既存 119 テストファイルの非破壊 100% pass、単体 AOT 3 `.exe`（クリーン `PATH` 起動）と `dart run` の両対応。

---

## 4. 独立レビューの結論と残課題

- **未確認の技術前提・ブロッカー**: **`0` 件**。
- **独立計画レビュー（[50_review_notes.md](./50_review_notes.md) `PT-04`）の結論**:
  - 全 10 計画文書と基準版実コードを直接突合した結果、**`Critical: 0 件 / Must-fix: 0 件`（総合ゲート判定 `ready`）** を確認済みです。
  - 任意改善 `Suggest` 2 件（`RV-001`: Bot Home 自動検出環境からの外部 Mode A セッション `--resume-session` 時の `hintCwd` フォールバック補足、`RV-002`: `context inspect` ハードコード Usage 行への `--mode` 表記追記）は、通常モード規律に従い必須完了条件へは昇格させず `50_review_notes.md` に記録保持（実装工程 `WP-1` / `WP-4` で任意参照可）としています。

---

## 5. 正本文書への案内リンク

| 文書 | 役割 | リンク |
| :--- | :--- | :--- |
| 元要望・議論決定メモ | 利用者との合意方針・議事録取捨選択の整理 | [00_memo.md](./00_memo.md) |
| 要望・根本原因調査 | 背景と現行コード照合による技術的事実（A）・おまかせ解釈 | [10_claim.md](./10_claim.md) |
| 利用場面・スコープ | 2 モード定義、コマンド一覧表、代表シナリオ S1〜S5、対象外 | [20_app_requirement.md](./20_app_requirement.md) |
| 要求・受入条件正本 | `REQ-01`〜`REQ-08` の受入条件・確認方法（`E1`/`E2`/`E3`） | [30_requirement.md](./30_requirement.md) |
| 全体設計・横断契約 | アーキテクチャ全体像・優先順位・失効規則・`D-1601`〜`D-1616` マップ | [40_specification.md](./40_specification.md) |
| 詳細仕様① | `agent_wire` モード解決・状態機械・`/use`・グループ対話（`D-1601`〜`D-1606`） | [42_spec_mode_and_session_routing.md](./42_spec_mode_and_session_routing.md) |
| 詳細仕様② | `/kanban`・`/board`（D-2/D-3）・`/personas`・`/history`・`/workspace`・全通知（`D-1607`〜`D-1611`） | [42_spec_bot_board_kanban_commands.md](./42_spec_bot_board_kanban_commands.md) |
| 詳細仕様③ | 未知 `/` 拒否・汎用 `/rpc`・4 不具合修正・バッチ補助・文書・Pure-Wire（`D-1612`〜`D-1616`） | [42_spec_cli_foundation_and_docs.md](./42_spec_cli_foundation_and_docs.md) |
| ワークパッケージ計画 | `WP-1`〜`WP-6` の依存 DAG・排他ファイル所有権（23 件重複ゼロ）・検証手順 | [41_work_packages.md](./41_work_packages.md) |
| 独立計画レビュー記録 | 実コード厳密突合結果と `RV-001`・`RV-002`（`Suggest`）記録 | [50_review_notes.md](./50_review_notes.md) |
| 環境宣言 | 基準ソース版・計画文書 SHA-256・テスト資産（119 件）照合基準 | [env_manifest.md](./env_manifest.md) |
| 進捗管理正本 | 現在の工程・REQ 対応表・おまかせ記録・実行履歴（SSOT） | [90_status.md](./90_status.md) |
