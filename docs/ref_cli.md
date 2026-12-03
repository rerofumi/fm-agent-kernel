# `acp_cli_client` 詳細リファレンス

`acp_cli_client`（ビルド成果物: `build/acp_cli_client.exe`）は、`agent_os_daemon` へ ACP v1 `stdio` で接続する **対話 REPL・バッチ実行・オフライン診断 CLI クライアント** です。

---

## 1. 起動例

対象となる Jujutsu（`.jj`）リポジトリを指定して起動します。`--daemon` を省略した場合、同ディレクトリまたは `build\agent_os_daemon.exe` を自動探索します。

```powershell
# モード A（単体コーディングエージェント：--bot-home 未指定）
build\acp_cli_client.exe --cwd <jj_repo> --model local-ollama/qwen3.8:27b --skills-dir C:\path\to\skills

# モード B（代表 Bot：SOUL.md 不在時は Bootstrap 誕生モードで自動起動）
build\acp_cli_client.exe --bot-home <bot_home_jj_repo> --cwd <target_jj_repo> --context-id chat:main --default-model local-ollama/gemma4:12b

# モード C（サブ Bot：--bot-home 配下の profiles/<id> ペルソナを指定）
build\acp_cli_client.exe --bot-home <bot_home_jj_repo> --persona reviewer --cwd <target_jj_repo> --context-id review:pr-1

# 中断・サスペンド済みセッションの再起動後 Resume
build\acp_cli_client.exe --bot-home <bot_home_jj_repo> --cwd <target_jj_repo> --resume-session <sessionId>

# バッチ実行（自動検証・スクリプト連携）
build\acp_cli_client.exe --cwd <jj_repo> --batch-commands commands.txt --permission-policy allow_once --fail-on-error
```

### オフライン診断サブコマンド（`context inspect`）

LLM や外部 HTTP 通信を一切行わずに、コンテキスト 6 スロット・`.jj/repo` 同一性判定・5 階層スキル解決結果・モデル選択結果・推論強度解決＆シフト予測を検査できます。

```powershell
build\acp_cli_client.exe context inspect `
  --bot-home <bot_home_jj_repo> `
  --persona reviewer `
  --cwd <target_jj_repo> `
  --reasoning-effort high `
  --json
```

---

## 2. CLI オプション一覧

### 共通・セッション制御オプション

| オプション | 短縮 | 既定値 | 説明 |
| :--- | :---: | :--- | :--- |
| `--cwd <path>` | `-c` | カレントディレクトリ | 対象 `jj` リポジトリパス |
| `--daemon <path>` | | 自動探索 | `agent_os_daemon.exe` の明示パス（不在時は Fail-Closed 終了コード `64`） |
| `--model <provider>/<model>` | `-m` | なし | 初期モデル指定（最優先レイヤー） |
| `--default-model <provider>/<model>` | | なし | ペルソナ・CLI 指定がない場合のフォールバック既定モデル |
| `--reasoning-effort <level>` | | なし | 初期推論強度（`default` \| `off` \| `minimal` \| `low` \| `medium` \| `high` \| `xhigh` \| `max`） |
| `--bot-home <path>` | | なし | Bot ホーム（`.jj`）ディレクトリ（モード B/C） |
| `--persona <id>` | | なし | `<bot-home>/profiles/<id>` 配下のサブペルソナ ID（モード C） |
| `--context-id <id>` | | なし | `SessionKey(personaId, contextId)` 用の論理コンテキスト ID |
| `--resume-session <sessionId>` | | なし | ディスク上の永続スナップショットからサスペンド済みセッションを復元 |
| `--ollama-url <url>` | | 環境変数 | Local Ollama ベース URL 上書き |
| `--max-steps <n>` | | `64` | 1 ターンあたりの最大 ReAct ステップ数 |
| `--max-syscalls <n>` | | 自動算出 | 1 ターンあたりの最大システムコール数 |
| `--skills-dir <path>` | | なし | 外部 `<skill>/SKILL.md` ディレクトリ（複数指定可、先指定優先） |
| `--max-context-tokens <n>` | | 自動解決 | セッション共通の実効コンテキスト窓上限 |
| `--mcp-server <spec>` | | なし | `stdio` MCP サーバー登録（複数指定可） |

### CLI 専用オプション

| オプション | 短縮 | 既定値 | 説明 |
| :--- | :---: | :--- | :--- |
| `--permission-policy <policy>` | | `interactive` | 承認ポリシー（下記参照） |
| `--batch-commands <file_or_lines>` | | なし | 入力プロンプト／スラッシュコマンドのファイルパスまたは複数行文字列（複数指定可） |
| `--fail-on-error` | | `false` | いずれかのターンまたはスラッシュコマンドが失敗した場合に終了コード `1` で終了 |
| `--verbose` | `-v` | `false` | 詳細なツールメタデータとデーモンの `stderr` 診断ログを表示 |
| `--no-color` | | `false` | ANSI カラー出力を無効化 |
| `--help` | `-h` | | ヘルプを表示して終了 |

---

## 3. REPL スラッシュコマンド一覧

| コマンド | 動作 |
| :--- | :--- |
| `/model` / `/models` | 現在の選択モデルと利用可能モデル一覧を表示 |
| `/model <provider>/<model>` | 同一セッション内でモデルを即時切替（小窓モデル切替時は自動で Clean Page を縮小、保持中の推論強度は維持） |
| `/effort` / `/effort <level\|default>` | 推論強度の確認・即時切替（エイリアス `/reasoning`。`default` でセッション選択をクリア） |
| `/status` | セッション ID・モデル・推論強度・`jjChange` / `jjOp`・トランザクション状態・累計トークン数を表示 |
| `/rollback [opId]` | 開始前または指定 `opId` へ一発復元（監査ログは保持） |
| `/cancel` | 実行中ターンを中断（ターン実行中の `Ctrl+C` でも同様に中断） |
| `/ps` | 稼働中プロセスツリー（`pid`, `profile`, `state`, `model`, `ws`, `change`, Heartbeat `step`/`idle`）を表示 |
| `/pause`（`/stop`） | 稼働中ワーカーへ `SIGSTOP` を送信して一時凍結 |
| `/resume [msg]`（`/cont [msg]`） | 一時凍結中ワーカーへ `SIGCONT` を送信して再開（`[msg]` 指定時は追加制約を注入） |
| `/kill [pid]` | 指定 `pid`（省略時は全子ワーカー）へ `SIGKILL` を送信し、一時 `jj workspace` を一括回収 |
| `/stack list \| create \| edit \| sync` | Stacked Changes タスクツリーの一覧・作成・編集・自動リベース同期 |
| `/diff [revOrTaskId]` | 指定リビジョンまたはタスクの `jj diff` を表示 |
| `/context [--json]` | 現行セッションのコンテキスト 6 スロット・スキル・モデル・推論強度を診断表示 |
| `/reload` | ペルソナ定義・5 階層スキルを再読込してコンテキスト世代を更新 |
| `/skills` | 利用可能な 5 階層スキル一覧・成熟度（`tentative` / `verified`）・権限状態を表示 |
| `/growth` | ペルソナの成長履歴（`[growth:*]` / `[genesis:*]` コミット・内省ジョブ状態）を表示 |
| `/reflect [wait]` | バックグラウンド事後内省を手動起動（`wait` 指定時は完了まで同期待機） |
| `/answer <text>` | 構造化停止（`needs_input` 等）でサスペンド中のセッションへ回答を投入して再開 |
| `/permission <policy>` | 承認ポリシーをセッション中に動的変更 |
| `/help` | コマンド一覧を表示 |
| `/quit`（`/exit`） | `stdin` を閉じてデーモンをクリーン終了 |

---

## 4. 承認ポリシー（`--permission-policy` / `/permission`）

`sys_tx_squash`・`sys_mcp_call`・未許可の `sys_exec` 等で承認要求が発生した際の振る舞いを制御します。

- **`interactive`**（既定）: ターミナル上で都度確認（1 回許可 / 常に許可 / 拒否）
- **`allow_once`** / **`allow_always`** / **`reject_once`**: すべての承認要求に対して自動応答
- **カンマ区切りシーケンス・ルール指定**: 例 `squash=reject_once,exec=allow_once` のように操作種別ごとにポリシーを記述可能
