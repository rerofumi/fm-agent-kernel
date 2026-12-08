# `acp_kanban_app` 詳細リファレンス

`acp_kanban_app`（ビルド成果物: `build/acp_kanban_app.exe`）は、`agent_os_daemon` へ ACP v1 `stdio` で接続する **Pure-Wire ローカル HTTP / WebSocket 統合ワークベンチアプリ** です。
エンジン層に一切依存せず（`agent_wire` のみ依存）、`127.0.0.1` ループバック限定・外部 URL ゼロ・同一オリジン CSRF トークン保護のもとで、ブラウザからシングル／グループチャット・6 カラムカンバンボード・共有テキストボード・プロファイル CRUD・自己改善モニター・ログ／プロセス・動的プロジェクト切替を操作できます。

---

## 1. 起動例

`dart run` での開発起動と、単体 AOT バイナリ `build\acp_kanban_app.exe` 起動の両方に対応しています。

```powershell
# モード B/C（3 ペイン統合ワークベンチ：dart run 起動）
mise exec -- dart run packages/agent_workbench/bin/acp_kanban_app.dart `
  --bot-home <bot_home_jj_repo> `
  --cwd <target_jj_repo> `
  --port 8765 `
  --model local-ollama/gemma4:12b

# モード B/C（単体 AOT .exe 起動：--cwd 省略時は --bot-home を作業対象として使用）
build\acp_kanban_app.exe `
  --bot-home <bot_home_jj_repo> `
  --port 8765 `
  --default-model local-ollama/gemma4:12b

# モード A（--bot-home 未指定：統一 3 ペインの縮退表示。起動後に UI から Bot フォルダ接続・初期化可能）
build\acp_kanban_app.exe `
  --cwd <jj_repo> `
  --port 8765 `
  --model local-ollama/gemma4:12b
```

- 起動完了すると `KANBAN_READY url=http://127.0.0.1:<port>/` を標準出力に出力し、既定でローカルブラウザを自動で開きます。
- **`--daemon` 省略時の自動探索順**:
  - `dart run` 実行時: 開発スクリプト `packages/agent_acp/bin/agent_os_daemon.dart` → `build/agent_os_daemon.exe` → 隣接 `agent_os_daemon.exe`
  - 単体 `acp_kanban_app.exe` 実行時: 隣接 `agent_os_daemon.exe` → `build/agent_os_daemon.exe`

---

## 2. CLI オプション一覧

| オプション | 短縮 | 既定値 | 説明 |
| :--- | :---: | :--- | :--- |
| `--bot-home <path>` | | なし | Bot ホーム（`.jj`）パス。指定時はマルチプロファイル構成（モード B/C）で起動（未指定時も統一 3 ペインの単一 `default` 縮退表示となり、起動後に UI から接続可） |
| `--cwd <path>` | `-c` | `--bot-home` またはカレントディレクトリ | 対象 `jj` リポジトリパス |
| `--daemon <path>` | | 自動探索 | `agent_os_daemon` の明示パス（不在時は Fail-Closed 終了コード `64`） |
| `--port <n>` | | `8765` | ループバック HTTP ポート（`0` 指定で空きポート自動割当） |
| `--no-open-browser` | | `false` | 起動時の自動ブラウザ起動を抑止 |
| `--model <provider>/<model>` | `-m` | なし | 初期モデル指定 |
| `--default-model <provider>/<model>` | | なし | マルチペルソナ時のフォールバック既定モデル |
| `--reasoning-effort <level>` | | なし | 起動時の推論強度（`default` \| `off` \| `minimal` \| `low` \| `medium` \| `high` \| `xhigh` \| `max`） |
| `--ollama-url <url>` | | 環境変数 | Local Ollama ベース URL 上書き |
| `--max-steps <n>` | | `64` | 1 ターンあたりの最大 ReAct ステップ数 |
| `--max-syscalls <n>` | | 自動算出 | 1 ターンあたりの最大システムコール数 |
| `--skills-dir <path>` | | なし | 外部 `<skill>/SKILL.md` ディレクトリ（複数指定可） |
| `--mcp-server <spec>` | | なし | `stdio` MCP サーバー登録（複数指定可） |
| `--max-context-tokens <n>` | | 自動解決 | 実効コンテキスト窓上限 |
| `--permission-policy <policy>` | | `interactive` | 承認ポリシー（`interactive` \| `allow_once` \| `allow_always` \| `reject_once`） |
| `--help` | `-h` | | ヘルプを表示して終了 |

---

## 3. 3 ペイン統合 Web UI の機能

ブラウザで `http://127.0.0.1:<port>/` を開くと、ヘッダーのワークスペース制御バーと以下の 3 ペイン構成で操作できます（`--bot-home` 未指定時も統一 3 ペインの縮退表示で起動し、UI から Bot フォルダの接続・初期化が可能です）。

- **ヘッダー（動的ワークスペース制御）**:
  - 現在の `cwd`・`jj` change ID・Bot ホーム接続状態を常時表示。
  - デーモン再起動なしで対象 `.jj` リポジトリ（`cwd`）を動的切替（非 `.jj` パスは拒否し旧状態を維持、稼働中カードは非破壊継続）、および UI からの Bot ホーム選択・初期化接続。
  - セッション全体のモデル／推論強度（Reasoning Effort）切替、`Pause All` / `Resume All` / `Shutdown`。

1. **左ペイン: Bots / Profiles**
   - プロファイル一覧表示と、**選択中**・**発言中（活動中）**の 2 系統インジケーター。
   - `+ 追加` からの新規プロファイル作成、および Bot フォルダ選択／初期化導線。
2. **中央ペイン: シングル／グループチャット**
   - **シングルチャット**: プロファイル別に独立したチャット履歴を保持（リロード・再起動後に復元、`card:*` 実行ストリームは混入しません）。要件分析からの他プロファイル相談（`sys_ask_persona`）・作業依頼（`sys_dispatch_card`）に対応。
   - **グループチャット（全員参加）**: シングルチャットと視覚テーマを分離したハイブリッド進行制御（基本は `@mention` 連鎖、指名なしで停止時にラウンドロビンで口挟み確認し発言または無言 `PASS` で自然収束、`maxBotTurns` 上限強制・手動停止対応）。
   - **要件分析＆タスク分解・完了通知**: チャット入力から分解案プレビューを起動でき、カード完了・停止時にはチャット内通知カードから差分確認・承認・差し戻し・回答 Resume・次タスク開始を操作可能。未初期化 Bot ホームの Bootstrap（誕生）対話もここで完結。
3. **右ペイン: 5 タブ動的ワークスペース**
   - **カンバン**: 横 1 列 6 カラム構成（`Backlog` / `Ready` / `In Progress` / `Blocked`［`needs_input`・`blocked`・`conflict`・`failed` を独立集約］ / `Review` / `Done`）。登録後チケットの常時ダイアログ編集、UI・チャット双方からの順列（`sortOrder`）変更、手動タスク追加＆要件分析・タスク分解プレビュー一括起票、職務分掌ガード付き状態遷移、Stacked Changes 依存積層（`parentTaskId`）、`jj diff` 確認・`squash` 確定。
   - **共有テキスト**: Bot ホーム内（`<botHome>/shared_boards/*.md`）に複数 Markdown ボードを保存し、過去リストから呼び出し・ユーザー編集・全 Bot 共同読み書き/消去が可能。外部 URL ゼロの内蔵サニタイズ Markdown 装飾プレビュー切替に対応。
   - **プロファイル設定**: ペルソナの確認・新規作成・編集・削除、アイコン設定、`profile.yaml` および `{SOUL,AGENTS,MEMORY,WORKSPACE}.md` の編集と自動 `context_reload` による無再起動反映（VFS による Bot 自己改ざん防止と両立）。
   - **自己改善・スキル**: 個人スキル成熟度（`tentative` / `verified`）確認・共有昇格（`[growth:shared]`）、内省パイプラインのリアルタイム進行モニター（未蒸留バッファ・タイマー・稼働中ジョブ・`noopReason`・手動 `Reflect Now`）、成長履歴（`[growth:*]` / `[genesis:*]`）閲覧および 2 段階安全打ち消し（`growth_revert`）。
   - **ログ / プロセス**: 稼働ワーカープロセス一覧、Heartbeat 進捗、`SIGSTOP` / `SIGCONT` / `SIGKILL` 送信、Ring 2 およびオプトイン子プロセスの承認応答（1 回許可 / 常に許可 / 拒否）、イベントログ表示。

---

## 4. ローカル HTTP API・WebSocket・セキュリティ境界

- **バインド制限**: `127.0.0.1`（ループバック）のみ待受。外部ネットワークへの公開は行いません。
- **CSRF / 同一オリジン保護**: `GET /` 配信時にトークンを HTML へ埋め込み、すべての `/api/*`（GET 含む）および `/ws` アップグレードで Origin と CSRF トークンを検証します。外部 CDN や外部 URL へのアクセスはゼロです。

### 主なエンドポイント

| 種別 | パス | 用途 |
| :--- | :--- | :--- |
| **UI / WS** | `GET /`, `GET /ws` | Web UI 本体配信、リアルタイム状態・イベント差分配信 |
| **参照系 (GET)** | `/api/state`, `/api/workspace/browse`, `/api/chat/history`, `/api/personas`, `/api/personas/inspect`, `/api/shared_boards`, `/api/shared_boards/get`, `/api/growth/timeline`, `/api/growth/status` | 全体状態・ディレクトリ参照・チャット履歴・ペルソナ一覧/詳細・共有テキストボード・成長履歴/内省進行状態の取得 |
| **ワークスペース・チャット (POST)** | `/api/workspace/switch`, `/api/chat/send`, `/api/chat/cancel`, `/api/chat/group/send`, `/api/chat/group/cancel` | 無再起動プロジェクト／Bot ホーム切替、シングル・グループチャット送信/中断 |
| **カンバン・タスク (POST)** | `/api/board/create`, `/api/board/update`, `/api/board/reorder`, `/api/board/decompose`, `/api/board/batch_create`, `/api/board/transition`, `/api/board/answer`, `/api/cards`, `/api/cards/run`, `/api/cards/edit` | カード起票・常時編集・順列変更・要件分析分解プレビュー・一括起票・状態遷移・`needs_input` 回答・タスク実行/編集 |
| **共有テキスト・ペルソナ (POST)** | `/api/shared_boards/save`, `/api/shared_boards/activate`, `/api/shared_boards/delete`, `/api/personas/create`, `/api/personas/update`, `/api/personas/delete`, `/api/personas/reload` | 共有テキストボード保存/切替/削除、プロファイル CRUD・再読込 |
| **実行制御・VCS (POST)** | `/api/model`, `/api/reasoning_effort`, `/api/signal`, `/api/diff`, `/api/permissions/respond`, `/api/squash`, `/api/shutdown` | モデル/推論強度切替・シグナル・差分・承認応答・`squash`・終了 |
| **成長管理 (POST)** | `/api/growth/reflect`, `/api/growth/revert`, `/api/skills/promote` | 手動内省実行（`Reflect Now`）・成長コミット打ち消し・個人スキルの共有昇格 |

---

## 5. Web UI アセットの編集と再埋め込み

単体 `.exe` でも動作するよう、実アセット（`packages/agent_workbench/web/` 配下の全 10 ファイル: `index.html`, `styles.css`, `js/01_state_and_api.js` 〜 `js/08_ws_and_init.js`）は決定論的スクリプトで Dart ソース（`packages/agent_workbench/lib/src/kanban_ui_assets.dart`）へ埋め込まれます。

```powershell
# Web UI アセット編集後に再埋め込み（mise run build / build:kanban でも自動実行）
mise run web:embed

# 埋め込み内容が実アセットと一致しているか検証
mise run web:check
```
