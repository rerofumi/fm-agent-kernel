# 20_app_requirement.md — 利用場面・代表操作・成功結果・スコープ定義（`acp_cli_client` マルチペルソナ Bot モード導入＆テスト CLI 実用拡張）

- **プラン**: `docs/plan_20261212_cli_multi_persona_mode/`
- **当初要望・根本原因調査**: [10_claim.md](./10_claim.md)
- **詳細要求・受け入れ条件（正本）**: [30_requirement.md](./30_requirement.md)
- **進捗管理正本**: [90_status.md](./90_status.md)

---

## 1. 対象環境・起動形態・運用前提

- **実行 OS**: Windows 11 (64-bit) — Win32 Job Object FFI（`kernel32.dll`）および NTFS パス正規化・ジャンクション／シンボリックリンク境界検査を含む。
- **ツールチェイン・パッケージ構成**:
  - `mise` + Dart SDK `3.14.1`（Pub Workspaces 7 パッケージ構成: `agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`, `agent_acp`, `agent_workbench`）
  - Jujutsu (`jj`) `0.47.x`（`0.46.0` 互換、colocated リポジトリ、隔離カードワークスペース `ws-card-<cardId>` 対応）
- **起動形態（開発用 `dart run` と単体 AOT `.exe` の両対応維持）**:
  1. **開発・デバッグ起動（`dart run`）**:
     - `mise exec -- dart run packages/agent_acp/bin/acp_cli_client.dart [options]`
     - `mise exec -- dart run packages/agent_acp/bin/acp_cli_client.dart context inspect [options]`
  2. **単体 AOT バイナリ起動（Dart SDK / `mise` 非依存クリーン `PATH` 環境対応）**:
     - `build\acp_cli_client.exe [options]`（隣接 `build\agent_os_daemon.exe` を自動探索して子プロセス起動。`build\acp_kanban_app.exe` を含む 3 `.exe` 構成を維持）
- **運用前提（単一 daemon 直列化と監査境界）**:
  - **同一の Bot ホームに対して複数の `agent_os_daemon`（＝複数の `acp_cli_client` / `acp_kanban_app` / Zed ACP サーバー）を同時に起動しない** ことを運用前提とする（共有テキストボード等の書き込み直列化は単一 daemon プロセス内のみであり、複数 daemon 同時起動はサポート対象外）。
  - CLI から呼び出す `shared_board_*` / `board_*` RPC の記録属性（`actorType` / `actorId`）は現状 `'human'` / `'human'` 固定であり、実行者の認証・監査証明としては扱わない。

---

## 2. 2 つの CLI モードとコマンド体系

### 2.1 起動時のモード判定と `--mode` オーバーライド

| CLI モード | 対応するカーネル実行モード | 起動条件（`--mode auto` 既定時） | バナー・REPL プロンプト・既定送信先 |
| :--- | :--- | :--- | :--- |
| **Single Agent モード** (`single`) | **Mode A**（単一リポジトリ・単体エージェント） | `--bot-home` 未指定、かつカレントディレクトリおよび `--cwd` がいずれも Bot Home（`.jj` + ルート `SOUL.md` または `profile.yaml`）ではない場合（または `--mode single` 明示強制時） | - バナー: `Mode : single (mode_a)`<br>- REPL プロンプト: `> `<br>- 通常入力の送信先: 単一セッション `session/prompt` |
| **Multi-Persona Bot モード** (`bot`) | **Mode B**（`botHome == cwd`：代表／マルチペルソナ Bot Home 内作業）<br>**Mode C**（`botHome != cwd`：Bot Home のペルソナ群で外部対象リポジトリを作業） | `--bot-home <dir>` 指定時、または未指定でもカレントディレクトリもしくは `--cwd` が Bot Home として自動検出された場合（または `--mode bot` 明示指定時） | - バナー: `Mode : bot (mode_b \| mode_c)` + `Bot Home` + `Target`<br>- REPL プロンプト: `[bot:group]> `（既定）または `[bot:@<personaId>]> `<br>- 通常入力の送信先: `--persona` 未指定時はグループチャット（`_fm_agent_os/group_chat_send`）、`--persona <id>` 指定時または `/use <id>` 切替後は対象ペルソナ 1:1（`session/prompt`） |

- **矛盾指定の Fail-Closed**:
  - `--mode bot` 指定時に `--bot-home` も自動検出可能な Bot Home も存在しない場合、または `--mode single` と `--bot-home` / `--persona` を同時指定した場合は、終了コード `64` で明示エラー終了する。
  - `acp_cli_client context inspect` サブコマンドでも同一の Bot Home 自動検出ロジックを適用する。

### 2.2 スラッシュコマンド体系とモード別分離

| 区分 | コマンド | Single (`mode_a`) | Bot (`mode_b` / `mode_c`) | 概要 |
| :--- | :--- | :---: | :---: | :--- |
| **対話切替** | `/use [group \| <personaId> \| @<personaId>]` | 拒否（モード外エラー） | **有効** | 対話送信先をグループチャット（`group`）または指定ペルソナ 1:1（`chat:direct:<id>`）へ動的切替（引数なしは現在値表示） |
| **ペルソナ** | `/personas [list \| inspect <personaId>]` | 拒否（モード外エラー） | **有効** | Bot Home 内の全ペルソナ一覧（実効モデル・解決層・スキル数・Bootstrap 状態）または個別詳細を表示 |
| **カンバン** | `/kanban list \| show \| create \| update \| transition \| next \| answer \| continue \| review` | 拒否（モード外エラー） | **有効（Mode B/C 両対応）** | カンバンカードの一覧・詳細（`discussionLog` 含む）・作成・更新・状態遷移・`needs_input` 回答／ステップ上限継続・自動レビュー実行 |
| **共有ボード** | `/board list \| read [id] \| append [id] --file <path> [...] \| active [id]` | 拒否（モード外エラー） | **有効** | 共有テキストボードの一覧・本文読取・ファイルからの安全追記（既定 `mode=append`, `setActive=false`, 本文非露出, `created` 明示）・アクティブ確認／変更 |
| **履歴** | `/history [group \| single [<personaId>]] [--limit <n>]` | **有効**（`mode_a` 単一履歴） | **有効**（現在ターゲットに応じた `group` / `single` 履歴） | 永続チャットタイムライン履歴を表示（Mode A で `group` 指定時は明示エラー） |
| **ワークスペース** | `/workspace [status \| browse [path] \| switch <cwd> [--bot-home <dir> \| --detach-bot-home] [--init-jj]]` | **有効** | **有効** | 現在の `cwd` / `botHome` 確認、ディレクトリ一覧、無再起動ワークスペース切替（モード変化時は CLI モードも連動更新） |
| **汎用 RPC** | `/rpc <method> [<jsonParams> \| --file <path>] [--timeout-ms <ms>]` | **有効** | **有効** | 任意のデーモン JSON-RPC メソッドを直接呼び出し、整形 JSON 結果またはエラーを表示 |
| **タスク積層** | `/stack list \| create \| edit \| sync` | **有効** | **有効**（互換維持） | Stacked Changes タスクツリー操作 |
| **共通制御・診断** | `/model`, `/models`, `/effort` (`/reasoning`), `/status`, `/diff`, `/rollback`, `/context [--json]`, `/reload`, `/skills`, `/growth`, `/reflect`, `/answer`, `/permission`, `/ps`, `/pause` (`/stop`), `/resume` (`/cont`), `/kill`, `/cancel`, `/help`, `/quit` (`/exit`) | **有効**（※ `/growth`, `/reflect` はデーモン契約通り Bot Home 必須） | **有効** | セッション設定・`jj` 差分／ロールバック・コンテキスト診断・プロセス制御・承認ポリシー・モード別ヘルプ・終了 |
| **未知 `/` 入力** | `/...`（未定義コマンド・タイポ） | **即時エラー拒否** | **即時エラー拒否** | LLM（`session/prompt` / `group_chat_send`）へは絶対に送信せず、`Unknown slash command` エラーとして `failed: true` を返す |

---

## 3. 代表利用シナリオ（現行動作 vs 改善後の成功結果）

### シナリオ S1: Bot リポジトリ内での自動検出起動と明示 `--mode` 切替（`REQ-01`）
- **場面**: 利用者が Bot Home ディレクトリ（`.jj` + `SOUL.md` / `profile.yaml` を持つ `e:\ao_bots` 等）で `--bot-home` を省略して `acp_cli_client --cwd e:\target_repo` を起動する。また検証時に `--mode single` で単体モードを強制する。
- **現行動作**:
  - `--bot-home` を省略すると Bot Home が検出されず Mode A で起動し、ペルソナ設定や `preferredModel` が無視される。
- **成功時の期待結果**:
  1. `acp_kanban_app` と同一基準で Bot Home が自動検出され、バナーに `Mode : bot (mode_c)`・`Bot Home`・`Workspace` が明示され、Bot モード用の `/help` とプロンプト `[bot:group]> ` で起動する。
  2. `--cwd <non_bot_jj_repo>`（カレントも非 Bot リポジトリ）で起動した場合は `Mode : single (mode_a)`・プロンプト `> ` で起動し、Single モード用の簡潔な `/help` が表示される。Single モードで `/board` や `/use` を打つと LLM へ送信されず「Bot モード専用コマンドである」旨のエラーが返る。
  3. `--mode single` を指定して非 Bot 作業を強制した場合は自動検出を抑止して Mode A で起動し、`--mode bot` を非 Bot 環境で指定した場合は終了コード `64` で即座に失敗する。

### シナリオ S2: Bot モードでのグループチャット ⇔ 1:1 ペルソナ対話の `/use` 動的切替（`REQ-02`）
- **場面**: Bot モード起動直後にグループチャットで全員に議題を投げ、続いて `/use @chato` で特定ペルソナと 1:1 で詳細を詰め、さらに `/use @tillhi` → `/use @chato` → `/use group` と往復する。
- **現行動作**:
  - CLI から `group_chat_send` を呼べず、起動後にペルソナを切り替える `/use` コマンドも存在しない。
- **成功時の期待結果**:
  1. `--persona` 未指定の Bot モード起動時はターゲットが `group` となり、通常テキストを入力すると `_fm_agent_os/group_chat_send` が実行される。各ペルソナの発言開始・ツール実行・発言本文・ラウンド収束理由（`converged_all_pass` 等）がどのペルソナによるものか判別できる形でリアルタイム表示され、実行中の `Ctrl+C` または `/cancel` で `_fm_agent_os/group_chat_cancel` により協調停止できる。
  2. `/use @chato`（または `/use chato`）を実行すると、プロンプトが `[bot:@chato]> ` に切り替わり、`chat:direct:chato` セッションが開かれて以降の通常入力が `@chato` との 1:1 対話（`session/prompt`）になる。別ペルソナに切り替えた後に再度 `/use chato` へ戻っても同じ 1:1 セッションが再利用され会話文脈が維持される。
  3. `--persona reviewer` 付きで起動した場合は最初から `[bot:@reviewer]> ` の 1:1 ターゲットで起動し、後から `/use group` でグループチャットへ切り替えられる。
  4. 既存の `--bot-home <dir> --batch-commands "/context\n/reload\n/skills\n/growth\n/quit"` バッチ実行も従来通り終了コード `0` で動作する。

### シナリオ S3: Mode B / Mode C 双方でのカンバンタスク作成・自律実行・回答・レビュー確認（`REQ-03`）
- **場面**: 代表 Bot 単独の Mode B、または複数サブプロファイルを持つ Mode C において、CLI からカンバンカードを作成して `ready` に遷移させ、自律実行の進行イベントやレビュー結果を確認する。
- **現行動作**:
  - CLI にカンバン操作コマンドも `board_event` 表示も無く、Web ワークベンチを開かないと操作・観測できない。
- **成功時の期待結果**:
  1. Mode B・Mode C の双方で `/kanban create`（担当者・レビュアー・自動開始等の指定可）、`/kanban list`、`/kanban show <cardId>`（`discussionLog` レビュー履歴含む）、`/kanban transition <cardId> <toState> [--comment ...]`、`/kanban answer <cardId> <text>` / `/kanban continue <cardId>`、`/kanban review <cardId>` が実行できる。
  2. バックグラウンドでカード状態が変化すると `_fm_agent_os/board_event` が `[Kanban Event]` として表示され、職務分掌違反（自己承認 `EPERM`）や存在しないカード指定（`ENOENT`）時は明示エラーと非ゼロ終了連携（`--fail-on-error`）が機能する。

### シナリオ S4: 共有テキストボードの安全追記ラウンドトリップと本文非露出（`REQ-04`）
- **場面**: REPL またはバッチスクリプトから共有テキストボードの一覧を確認し、UTF-8 ファイルの内容を既存ボードまたは新規ボードへ追記して読み直す。
- **代表入力・操作**:
  ```text
  /board list
  /board append memo_01 --file note_part1.md --title "調査メモ"
  /board append memo_01 --file note_part2.md
  /board read memo_01
  /board active memo_01
  ```
- **現行動作**:
  - `/board` コマンド自体が存在しない。また仮に生の `shared_board_save` を既定値のまま呼ぶと `mode=overwrite`・`setActive=true` で既存本文を上書きしてアクティブボードまで奪ってしまい、応答とイベント通知に全文が露出する。
- **成功時の期待結果**:
  1. `/board append` は既定で `mode=append`, `setActive=false` として動作し、新規 `boardId` 指定時は **`created: true`**、既存 `boardId` 追記時は **`created: false`** を明示出力する。
  2. `/board append` の応答表示、エラー表示、および `_fm_agent_os/shared_board_event` 通知表示には **ボード本文（`contentMarkdown`）が一切出力されない**。
  3. `/board read memo_01` を実行したときのみ本文が出力され、日本語・複数行・前後空白が `SharedBoardCoordinator` の自動改行仕様込みで完全一致する。存在しない `boardId` への `/board read` は `ENOENT` で失敗し、`--fail-on-error` / `--fail-fast` 指定時は終了コード `1` となる。また送信後 timeout 発生時は自動再試行せず結果不明エラーとして停止する。

### シナリオ S5: ペルソナ確認・チャット履歴・動的ワークスペース切替と汎用 `/rpc`・不具合解消（`REQ-05`, `REQ-06`）
- **場面**: テスターが CLI バッチや対話で `/personas`、`/history`、`/workspace switch`、`/rpc`、`/diff @-`、未知スラッシュコマンド入力、`--resume-session`、`/answer` 中の `/cancel` を検証する。
- **現行動作**:
  - `/borad` のようなタイポが LLM プロンプトとして誤送信される。`/diff @-` が `TASK_NOT_FOUND` で失敗する。`--resume-session` でモデル情報等が復元されず、`/answer` 中に `/cancel` が効かない。任意の RPC を直接叩く `/rpc` がない。
- **成功時の期待結果**:
  1. `/personas` で全ペルソナの実効モデル・解決階層・スキル数が一覧でき、`/history` でグループ／個別履歴が確認でき、`/workspace switch` でデーモン再起動なしに対象リポジトリや Bot Home を切り替えられる。
  2. `/borad` 等の未知 `/` コマンドは即座にエラー拒否されて LLM リクエストが `0` 回に抑止され、`--fail-fast` 指定時はその行で即座にバッチが終了コード `1` で停止する。
  3. `/rpc _fm_agent_os/runtime_settings_get` や `/rpc board_list {"cwd":"..."}` で任意の daemon RPC を直接呼び出して JSON 応答を確認できる。
  4. `/diff @-` でリビジョン差分が正常取得でき、`/reflect`・`--resume-session`・`/answer` 中の mid-turn 制御がすべて期待通り動作する。

---

## 4. スコープ定義（対象範囲と対象外）

### 4.1 今回の対象範囲（`今回実装`: 全 8 REQ）
1. CLI 2 モードアーキテクチャ（Single Agent モード／Multi-Persona Bot モード）、`agent_wire` での Bot Home 自動検出共通化、`--mode auto|single|bot`、バナー／プロンプト／`/help`／モード外コマンド拒否（`REQ-01`）
2. Bot モード対話ターゲット制御（既定 `group`、`--persona` 時 1:1、`/use` 動的切替＆ペルソナ別セッション保持、グループチャット実行・キャンセル、既存バッチ後方互換）（`REQ-02`）
3. カンバンタスク CLI 操作（Mode B / Mode C 両対応：`list`, `show`, `create`, `update`, `transition`, `next`, `answer`, `continue`, `review`）と `board_event` 可視化（`REQ-03`）
4. 共有テキストボード CLI 操作（`/board list | read | append | active` 等：既定 `mode=append`・`setActive=false`、`created` 明示、応答・エラー・通知での本文非露出、timeout 自動再試行なし、`--fail-on-error` 連携）と `shared_board_event` 可視化（`REQ-04`）
5. ペルソナ・チャット履歴・ワークスペース操作（`/personas`, `/history`, `/workspace`）と非同期イベント（`chat_event`, `persona_event`, `workspace_event`, `team_event`）可視化（`REQ-05`）
6. テスト CLI 足回り改善と既存不具合修正（未知 `/` fail-closed エラー化、汎用 `/rpc`、`/diff` リビジョン判定修正、`/reflect` 整合、`--resume-session` 設定同期、`/answer` mid-turn 制御、バッチ補助 `--quiet` / `--fail-fast` / `--batch-file` / `--kanban-max-steps`）（`REQ-06`）
7. 運用前提・現行ドキュメント＆チートシート整備（`README.md` / `README.en.md` 同義の複数 daemon 非サポート・`read` CI 露出注意・`human/human` 監査限界、`docs/ref_cli.md` 更新、`docs/cheatsheet/` 記録、「未再現＝安全」断定ゼロ）（`REQ-07`）
8. 7 パッケージ Pure-Wire 境界（`E3-1`〜`E3-5`）・デーモン `stdout` 純度・秘密マスク・既存テスト非回帰・単体 AOT 3 `.exe` ＆ `dart run` 両対応維持（`REQ-08`）

### 4.2 対象外（Out of Scope — 今回見送り・別タスク切り出し事項）
- **全般の JSON Lines バッチ出力プロトコル策定（元議事録 P1 見送り）**: 全 CLI コマンド・通知を単一の JSON Lines スキーマへ統一するバッチ出力モードの策定は今回対象外とする（既存の `context inspect --json`、`/context --json`、および汎用 `/rpc` の JSON 出力のみ対象）。
- **複数 `agent_os_daemon` 間のファイルロック／単一 daemon 化（元議事録 U-2 見送り）**: 同一 Bot Home を共有する別プロセス daemon 間の OS ファイルロックやプロセス単一化は今回対象外とし、単一 daemon 内の直列化を受入範囲とした上で運用前提を文書化する。
- **Web ワークベンチ（`acp_kanban_app`）UI との共有テキスト操作コード共通化・`/board read` 出力露出の実装レベル抑止オプション（元議事録 `card_06` 見送り）**: `agent_workbench` Web UI 側の変更や `read` 本文マスキング機構の新設は対象外とし、CLI 実装と文書上の注意喚起までを今回の範囲とする。
- **認証ベースの実行者監査証明（元議事録 D-3 見送り）**: ACP RPC における実行ユーザー認証や署名付き監査証跡の導入は対象外とする。
- **新規の外部 Pub パッケージ依存追加・未要求の非機能数値目標（性能・レイテンシ SLA 等）の新設・外部有償クラウド LLM への実課金ライブ通信テストの必須化**。
