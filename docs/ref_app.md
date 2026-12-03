# `acp_kanban_app` 詳細リファレンス

`acp_kanban_app`（ビルド成果物: `build/acp_kanban_app.exe`）は、`agent_os_daemon` へ ACP v1 `stdio` で接続する **Pure-Wire ローカル HTTP / WebSocket 統合ワークベンチアプリ** です。
エンジン層に一切依存せず（`agent_wire` のみ依存）、`127.0.0.1` ループバック限定・外部 URL ゼロ・同一オリジン CSRF トークン保護のもとで、ブラウザから Bot 対話・カンバンボード・ペルソナ成長履歴を操作できます。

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

# モード A（単体リポジトリカンバン：--bot-home 未指定、後方互換）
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
| `--bot-home <path>` | | なし | Bot ホーム（`.jj`）パス。指定時は 3 ペイン Bot ワークベンチ（モード B/C）で起動 |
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

ブラウザで `http://127.0.0.1:<port>/` を開くと、以下の 3 ペイン構成で操作できます。

1. **Bot Chat & Team Room**
   - 未初期化 Bot ホームの Bootstrap（誕生）対話・確定。
   - 代表 Bot および `@<personaId>` メンションによる個別ペルソナ対話。
   - アクター識別（`personaId` / `contextId` / `runPhase`）付きのリアルタイム WebSocket ストリーム表示（バックグラウンドでカードが自律実行中でもチャット入力をブロックしません）。
2. **Kanban Task Board**
   - 永続カードの作成・編集・Stacked Changes 依存積層（`parentTaskId`）。
   - 職務分掌ガード付きの状態遷移、`needs_input` 停止カードへの回答投入・予算調整による再起動またぎ Resume。
   - セッション／カード単位のモデル切替および推論強度（Reasoning Effort）切替。
   - 稼働ワーカーへの `SIGSTOP` / `SIGCONT` / `SIGKILL` 送信、Ring 2 およびオプトイン子プロセスの承認応答（1 回許可 / 常に許可 / 拒否）、`jj diff` 確認、`squash` 確定、連鎖シャットダウン。
3. **Persona & Growth Timeline**
   - ペルソナ一覧・詳細・コンテキスト再読込（`reload`）。
   - 個人スキルの成熟度（`tentative` / `verified`）確認と、`verified` スキルの `shared/skills/` 共有昇格（`[growth:shared]`）。
   - 成長履歴（`[growth:*]` / `[genesis:*]`）の閲覧と、並行カードを傷つけない 2 段階安全打ち消し（`growth_revert`）。

---

## 4. ローカル HTTP API・WebSocket・セキュリティ境界

- **バインド制限**: `127.0.0.1`（ループバック）のみ待受。外部ネットワークへの公開は行いません。
- **CSRF / 同一オリジン保護**: `GET /` 配信時にトークンを HTML へ埋め込み、すべての `/api/*`（GET 含む）および `/ws` アップグレードで Origin と CSRF トークンを検証します。外部 CDN や外部 URL へのアクセスはゼロです。

### 主なエンドポイント

| 種別 | パス | 用途 |
| :--- | :--- | :--- |
| **UI / WS** | `GET /`, `GET /ws` | Web UI 本体配信、リアルタイム状態・イベント差分配信 |
| **参照系 (GET)** | `/api/state`, `/api/personas`, `/api/personas/inspect`, `/api/growth/timeline` | 全体状態・ペルソナ一覧/詳細・成長履歴の取得 |
| **チャット・ペルソナ (POST)** | `/api/chat/send`, `/api/chat/cancel`, `/api/personas/reload` | チャット送信・中断・ペルソナ再読込 |
| **カンバン・タスク (POST)** | `/api/board/create`, `/api/board/transition`, `/api/board/answer`, `/api/cards`, `/api/cards/run`, `/api/cards/edit` | カード起票・状態遷移・`needs_input` 回答・タスク実行/編集 |
| **実行制御・VCS (POST)** | `/api/model`, `/api/reasoning_effort`, `/api/signal`, `/api/diff`, `/api/permissions/respond`, `/api/squash`, `/api/shutdown` | モデル/推論強度切替・シグナル・差分・承認応答・`squash`・終了 |
| **成長管理 (POST)** | `/api/growth/revert`, `/api/skills/promote` | 成長コミット打ち消し・個人スキルの共有昇格 |

---

## 5. Web UI アセットの編集と再埋め込み

単体 `.exe` でも動作するよう、実アセット（`packages/agent_workbench/web/`）は決定論的スクリプトで Dart ソース（`packages/agent_workbench/lib/src/kanban_ui_assets.dart`）へ埋め込まれます。

```powershell
# Web UI アセット編集後に再埋め込み（mise run build / build:kanban でも自動実行）
mise run web:embed

# 埋め込み内容が実アセットと一致しているか検証
mise run web:check
```
