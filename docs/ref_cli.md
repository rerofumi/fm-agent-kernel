# `acp_cli_client` 詳細リファレンス

`acp_cli_client`（ビルド成果物: `build/acp_cli_client.exe`）は、エージェント基盤システム『束石 (Tsuka-Ishi)』／FM Agent OS の `agent_os_daemon` へ ACP v1 `stdio` で接続する **対話 REPL・バッチ実行・オフライン診断 CLI クライアント** です。通常リポジトリ向けの **Single Agent モード（`mode_a`）** と、Bot ホーム向けの **Multi-Persona Bot モード（`mode_b` / `mode_c`）** の 2 モードを備えます。

---

## 1. 起動モード判定と起動例

### 1.1 2 モード判定規則（`--mode` と Bot Home 自動検出）

`acp_cli_client`（通常起動および `context inspect` の双方）は `agent_wire` の共通 `WorkspaceModeResolver` により、起動前にモードと作業パスを解決します（`acp_kanban_app` と同一規則）。

- **Bot Home 判定規則**: 対象ディレクトリが存在する Jujutsu（`.jj`）リポジトリであり、かつルート直下に **`SOUL.md` または `profile.yaml`** が存在する場合のみ Bot Home とみなします（`AGENTS.md` 単独は通常リポジトリとして扱います）。
- **`--mode auto`（既定）**:
  - `--bot-home <dir>` が明示指定された場合、またはカレントディレクトリ／`--cwd <dir>` が Bot Home として自動検出された場合は **Multi-Persona Bot モード** で起動します（`botHome == cwd` なら `mode_b`、`botHome != cwd` なら `mode_c`）。
  - それ以外の通常 `.jj` リポジトリでは **Single Agent モード（`mode_a`）** で起動します。
- **`--mode single`**: Bot Home ディレクトリ内であっても自動検出を抑止し、強制的に Single Agent モード（`mode_a`, `botHome: null`）で起動します（`--bot-home` または `--persona` との同時指定は終了コード `64` で拒否）。
- **`--mode bot`**: Multi-Persona Bot モードを強制します（`--bot-home` 未指定かつ `--cwd`／カレントディレクトリも Bot Home でない場合は終了コード `64` で拒否）。
- **起動時の初期対話ターゲット（Bot モード）**:
  - `--persona` 未指定時: Ring 1 `conference` サービスが有効な構成（既定 `--profile full` 等）では初期ターゲットは **`group`（グループチャット、初期プロトコル `brainstorm`）** となり、通常テキスト入力は `_fm_agent_os/group_chat_send` にルーティングされます（代表ペルソナ `default` の基準セッションも保持するため `/context`, `/reload`, `/skills`, `/growth`, `/status` 等の既存バッチコマンドはそのまま動作します）。一方、`conference` 非有効構成（`--profile coding`, `--profile core`, `--disable-service conference` 等）では初期ターゲットが安全に **`direct:@default`（1:1 対話）** へ自動フォールバックし、起動直後の通常発話が `-32601` で破綻しません。
  - `--persona <id>`（先頭 `@` 付き可）指定時: 初期ターゲットは **`direct:@<canonicalId>`（1:1 対話）** となり、通常テキスト入力は該当ペルソナの 1:1 セッションに対する `session/prompt` にルーティングされます。
- **プロンプトとバナーの分離**:
  - Single モード: バナーに `Mode : single (mode_a)`、REPL プロンプトは `> `。
  - Bot モード: バナーに `Mode : bot (mode_b)` または `bot (mode_c)`・`Bot Home`・`Target` を表示し、REPL プロンプトは `[bot:group]> ` または `[bot:@<personaId>]> `。

### 1.2 起動例

`--daemon` を省略した場合、同ディレクトリまたは `build\agent_os_daemon.exe` を自動探索します。

```powershell
# 1. Single Agent モード（mode_a：通常 .jj リポジトリ）
build\acp_cli_client.exe --cwd <jj_repo> --model local-ollama/qwen3.8:27b --skills-dir C:\path\to\skills

# 2. Multi-Persona Bot モード（mode_b：Bot Home 内で --bot-home 省略による自動検出起動）
cd <bot_home_jj_repo>
build\acp_cli_client.exe --default-model local-ollama/gemma4:12b

# 3. Multi-Persona Bot モード（mode_c：Bot Home と外部対象リポジトリを分離指定）
build\acp_cli_client.exe --bot-home <bot_home_jj_repo> --cwd <target_jj_repo> --default-model local-ollama/gemma4:12b

# 4. Bot モードで特定サブペルソナとの 1:1 対話を初期ターゲットとして起動
build\acp_cli_client.exe --bot-home <bot_home_jj_repo> --persona reviewer --cwd <target_jj_repo> --context-id review:pr-1

# 5. Bot Home 内で Single Agent モードを強制起動（自動検出を抑止）
build\acp_cli_client.exe --mode single --cwd <bot_home_jj_repo>

# 6. Bot モードを明示強制（非 Bot 環境なら起動前に終了コード 64 で終了）
build\acp_cli_client.exe --mode bot --cwd <bot_home_jj_repo>

# 7. 保存済み／サスペンド済みセッションの復元起動（バナー前に状態を自動同期）
build\acp_cli_client.exe --bot-home <bot_home_jj_repo> --cwd <target_jj_repo> --resume-session <sessionId>

# 8. バッチ検証（UTF-8 ファイル指定・# コメント行スキップ・静音・初回失敗で即停止）
build\acp_cli_client.exe --bot-home <bot_home_jj_repo> --cwd <target_jj_repo> `
  --batch-file script.txt --permission-policy allow_once --quiet --fail-fast
```

### 1.3 オフライン診断サブコマンド（`context inspect`）

LLM や外部 HTTP 通信を一切行わずに、コンテキスト 6 スロット・`.jj/repo` 同一性判定・5 階層スキル解決結果・モデル選択結果・推論強度解決＆シフト予測を検査できます。通常起動と同じ Bot Home 自動検出および `--mode` 指定に対応します。

```powershell
# Bot Home 自動検出または --bot-home 明示指定によるオフライン診断
build\acp_cli_client.exe context inspect `
  --mode auto `
  --bot-home <bot_home_jj_repo> `
  --persona reviewer `
  --cwd <target_jj_repo> `
  --reasoning-effort high `
  --json
```

`context inspect` で利用できるオプション: `--mode`（既定 `auto`）, `--cwd` (`-c`), `--bot-home`, `--persona`, `--model` (`-m`), `--default-model`, `--reasoning-effort`, `--skills-dir`（複数指定可）, `--json`, `--profile <full|coding|core>`（既定 `full`: 全 10 サービス、`coding`: `auto_approval` + `decision` + `kanban` + `mcp_hub` + `observer` + `shared_board` + `tool_assist` + `verification` 8 種［`growth` / `conference` なし］、`core`: 0 件）, `--enable-service <id>`, `--disable-service <id>`（既知 ID 10 種: `kanban`, `shared_board`, `observer`, `growth`, `conference`, `mcp_hub`, `decision`, `tool_assist`, `auto_approval`, `verification`、左から右後勝ち）, `--no-kanban`（`--disable-service kanban` 互換）, `--help` (`-h`)。未知のプロファイル名またはサービス ID 指定時は `exitCode = 64` で終了します。`--profile core` 指定時は Ring 1 全サービス非マウント状態（コア **43 syscall**）の診断結果を返します。

マウント済みサービス一覧（`mountedServices`）のテキスト出力形式（`id`, `version`, Tier 別件数, **Segment 0 推定トークン内訳**, `'svc:*'` スコープ・権限を表示）：

```text
# --profile full（既定起動時・全 10 サービス: auto_approval + conference + decision + growth + kanban + mcp_hub + observer + shared_board + tool_assist + verification）
--- Mounted Services (10) ---
  * auto_approval v1.0.0 (direct=0, discoverable=0, hidden=0, ~0 tok [tools=0, index=0]) scopes=[] rights=[]
  * conference v1.0.0 (direct=0, discoverable=1, hidden=0, ~129 tok [tools=0, index=129]) scopes=[svc:conference] rights=[read]
  * decision v1.0.0 (direct=0, discoverable=2, hidden=0, ~0 tok [tools=0, index=0]) scopes=[] rights=[]   # .agent_os/models.json "decision" 未設定時（有効設定時は index>0, scopes=[svc:decision] rights=[read]）
  * growth v1.0.0 (direct=0, discoverable=0, hidden=0, ~0 tok [tools=0, index=0]) scopes=[] rights=[]
  * kanban v1.0.0 (direct=6, discoverable=1, hidden=0, ~<N> tok [tools=<T>, index=<I>]) scopes=[svc:kanban] rights=[read, writeCow]
  * mcp_hub v1.0.0 (direct=0, discoverable=4, hidden=0, ~71 tok [tools=0, index=71]) scopes=[svc:mcp_hub] rights=[mcpCall, read]
  * observer v1.0.0 (direct=0, discoverable=0, hidden=0, ~0 tok [tools=0, index=0]) scopes=[] rights=[]
  * shared_board v1.0.0 (direct=3, discoverable=0, hidden=0, ~<M> tok [tools=<M>, index=0]) scopes=[svc:shared_board] rights=[read, writeCow]
  * tool_assist v1.0.0 (direct=0, discoverable=0, hidden=0, ~0 tok [tools=0, index=0]) scopes=[] rights=[]
  * verification v1.0.0 (direct=0, discoverable=2, hidden=0, ~<V> tok [tools=0, index=<V>]) scopes=[svc:verification] rights=[read]

# --profile coding（auto_approval + decision + kanban + mcp_hub + observer + shared_board + tool_assist + verification: growth / conference 非マウント）
--- Mounted Services (8) ---

# --profile core 指定時
Mounted Services: none
```

> ゼロ HTTP `context inspect`（クリーン `PATH` 実測）において、`--profile full`（10 サービス）では `tool_assist` / `auto_approval` がともに `0 tok`（`hidden`）、`verification` が `direct: 0, discoverable: 2, estimatedToolSchemaTokens: 0`、`conference` が `estimatedToolSchemaTokens: 0`・`estimatedServiceIndexTokens: 129`、`mcp_hub` が `estimatedToolSchemaTokens: 0`・`estimatedServiceIndexTokens: 71`、`decision` が `.agent_os/models.json` 未設定時 `estimatedToolSchemaTokens: 0`・`estimatedServiceIndexTokens: 0` として報告され、`--profile coding`（8 サービス）では `conference` / `growth` 非マウント、`--profile core`（0 サービス）では `Mounted Services: none` です。

---

## 2. CLI オプション一覧と終了コード

### 2.1 共通・モード・セッション制御オプション（`AcpCliRunner.buildArgParser()`）

| オプション | 短縮 | 既定値 | 説明 |
| :--- | :---: | :--- | :--- |
| `--mode <auto\|single\|bot>` | | `auto` | CLI モード（`auto`: Bot Home 自動検出、`single`: 単体強制、`bot`: Bot モード強制） |
| `--cwd <path>` | `-c` | カレントディレクトリ | 対象 `jj` リポジトリパス（非存在・非 `.jj` は終了コード `64`） |
| `--daemon <path>` | | 自動探索 | `agent_os_daemon.exe` の明示パス（不在時は Fail-Closed 終了コード `64`） |
| `--model <provider>/<model>` | `-m` | なし | 初期モデル指定（Single モードでセッション初期化時に適用、Bot モードではデーモン側優先順へ連携） |
| `--default-model <provider>/<model>` | | なし | ペルソナ・CLI 指定がない場合のフォールバック既定モデル |
| `--reasoning-effort <level>` | | なし | 初期推論強度（`default` \| `off` \| `minimal` \| `low` \| `medium` \| `high` \| `xhigh` \| `max`） |
| `--bot-home <path>` | | なし | Bot ホーム（`.jj`）ディレクトリ（モード B/C） |
| `--persona <id>` | | なし | Bot モード時の初期 1:1 対話対象ペルソナ ID（`<bot-home>/profiles/<id>`、先頭 `@` 可） |
| `--context-id <id>` | | なし | `SessionKey(personaId, contextId)` 用の論理コンテキスト ID |
| `--resume-session <sessionId>` | | なし | ディスク上の保存／サスペンド済みセッションを復元（バナー描画前に `_fm_agent_os/status` でモデル・推論強度・`jj`・Bot モード状態を同期、不在 ID は終了コード `1`） |
| `--ollama-url <url>` | | 環境変数 | Local Ollama ベース URL 上書き |
| `--provider-url <id>=<url>` | | なし | プロバイダ ID 単位のベース URL 上書き（組み込み・動的 `openai-compat` 両対応、複数指定可・後勝ち、子デーモンへ転送。不正形式は終了コード `64`） |
| `--max-steps <n>` | | `64` | 1 ターンあたりの最大 ReAct ステップ数（正の整数） |
| `--kanban-max-steps <n>` | | なし | カンバンカード 1 ターンあたりの最大自律 ReAct ステップ数（`1..1000`、子デーモンへ転送） |
| `--profile <full\|coding\|core>` | | `full` | 組み込み Ring 1 サービス起動プロファイル（`full`: 全 10 種, `coding`: `auto_approval` + `decision` + `kanban` + `mcp_hub` + `observer` + `shared_board` + `tool_assist` + `verification` 8 種［`growth` / `conference` なし］, `core`: 0 件。未知値は終了コード `64`） |
| `--enable-service <id>` | | なし | 組み込み Ring 1 サービス ID（`kanban`, `shared_board`, `observer`, `growth`, `conference`, `mcp_hub`, `decision`, `tool_assist`, `auto_approval`, `verification`）を有効化（複数指定可、左から右の後勝ち増減。未知値は終了コード `64`） |
| `--disable-service <id>` | | なし | 組み込み Ring 1 サービス ID（`kanban`, `shared_board`, `observer`, `growth`, `conference`, `mcp_hub`, `decision`, `tool_assist`, `auto_approval`, `verification`）を無効化（複数指定可、左から右の後勝ち増減。未知値は終了コード `64`） |
| `--no-kanban` | | 無効 | `--disable-service kanban` の後方互換エイリアス。子デーモンで Ring 1 `agent_kanban` を非マウントにする（コア **43 syscall**）。`/kanban`・`/stack` は Fail-Closed 表示、`/diff <rev>` は `jj` revset へ自動フォールバック |
| `--max-syscalls <n>` | | 自動算出 | 1 ターンあたりの最大システムコール数（正の整数、既定 `max(256, maxSteps * 8)`） |
| `--skills-dir <path>` | | なし | 外部 `<skill>/SKILL.md` ディレクトリ（複数指定可、先指定優先、`splitCommas: false`） |
| `--max-context-tokens <n>` | | 自動解決 | セッション共通の実効コンテキスト窓上限（正の整数） |
| `--mcp-server <spec>` | | なし | `stdio` / `Streamable HTTP` MCP サーバー登録（`stdio`/`http` JSON オブジェクト［例: `'{"type":"http","name":"docs","url":"https://mcp.example.com/mcp"}'`］または `"name=command [args...]"`、複数指定可。`"sse"` は拒否） |

### 2.2 バッチ・出力・承認制御オプション

| オプション | 短縮 | 既定値 | 説明 |
| :--- | :---: | :--- | :--- |
| `--batch-file <path>` | | なし | UTF-8 バッチコマンドファイル（複数指定可、空行と `#` 先頭コメント行をスキップ。不在・ディレクトリ・不正 UTF-8 はデーモン起動前に終了コード `64`） |
| `--batch-commands <file_or_lines>` | | なし | 入力プロンプト／スラッシュコマンドのファイルパスまたは複数行文字列（複数指定可、`#` 先頭コメント行をスキップ。`--batch-file` と併用時は `--batch-file` → `--batch-commands` の順で実行） |
| `--permission-policy <policy>` | | `interactive` | 承認ポリシー（下記 §4 参照） |
| `--quiet` | `-q` | `false` | 起動時の自動検出通知・バナー・REPL ガイダンス・バックグラウンド非同期イベント雑音を抑止し、コマンド出力・応答本文・明示エラーのみ出力 |
| `--verbose` | `-v` | `false` | 詳細なツールメタデータとデーモンの `stderr` 診断ログを表示 |
| `--fail-on-error` | | `false` | バッチ／実行中に 1 件でも失敗があれば全行実行後に終了コード `1` で終了 |
| `--fail-fast` | | `false` | バッチ実行中にある 1 行が失敗した時点で後続行を実行せず即座にクリーンシャットダウンし終了コード `1` で終了 |
| `--no-color` | | `false` | ANSI カラー出力を無効化 |
| `--help` | `-h` | `false` | ヘルプを表示して終了（終了コード `0`） |

```powershell
# バッチ実行での画像添付例（/attach と /send を 1 行ずつ記述可能）
build\acp_cli_client.exe --cwd <jj_repo> --batch-commands "/attach sample.png`n/send"
```

### 2.3 終了コード契約

| 終了コード | 意味 |
| :---: | :--- |
| **`0`** | 正常終了（REPL／バッチ／`--help`／`context inspect` 正常完了。`--fail-on-error`・`--fail-fast` 未指定時は個別コマンド失敗があっても終了コード `0`） |
| **`1`** | 実行時失敗（デーモン起動失敗・ACP RPC エラー・`--resume-session` 不在または `--mode single` 矛盾・`--fail-on-error` または `--fail-fast` 指定時のターン／スラッシュコマンド失敗・デーモン異常終了） |
| **`64`** | 引数／起動前提エラー（デーモン起動前に Fail-Closed 終了：未知オプション、`--mode` 不正値または矛盾指定、非 `.jj` パス、不正 `--persona` / `--model` / `--default-model` / `--reasoning-effort` / `--provider-url` / `--mcp-server` / `--permission-policy`、範囲外 `--max-steps` / `--kanban-max-steps` / `--max-syscalls` / `--max-context-tokens`、不在・非 UTF-8 `--batch-file`、`--daemon` 不在） |

---

## 3. REPL スラッシュコマンド一覧

### 3.1 モード別の利用可否と未知 `/` コマンドの扱い

- **未知の `/` コマンドは Fail-Closed**: 先頭が `/` で始まる入力行が既知のスラッシュコマンドに一致しない場合（タイポ等）、LLM（`session/prompt` / `group_chat_send`）へは一切送信せず、`[Command Error] Unknown slash command "..."` を表示して失敗（`failed: true`）とします。
- **Bot モード専用コマンドの Single モード拒否**: `/use`, `/personas`, `/kanban`, `/board` を Single Agent モードで入力した場合も LLM へ送信せず、`[Mode Error] Command "..." is only available in Multi-Persona Bot mode ...` を表示して失敗（`failed: true`）とします。
- **画像添付コマンドの両モード対応**: `/attach`, `/attachments`, `/detach`, `/send` は Bot モード専用コマンド（`CliSlashCommandSpec.botModeOnly: true`）に含まれず、Single Agent モード／Multi-Persona Bot モードの双方で利用できます（未知 `/` コマンドの Fail-Closed 規則の例外ではなく、既知コマンドとして処理されます）。

### 3.2 Bot 対話・ペルソナ・履歴・ワークスペースコマンド

| コマンド | モード | 動作 |
| :--- | :---: | :--- |
| `/use [group [brainstorm\|delphi\|debate] \| <personaId> \| @<personaId>]` | Bot 専用 | 引数なし時は現在の対話ターゲット・選択中グループプロトコル（`protocol=<brainstorm\|delphi\|debate>`）およびキャッシュ済み 1:1 セッション一覧を表示。`group` 指定でグループチャットへ切替（第 2 引数でプロトコル `brainstorm` / `delphi` / `debate` を選択・保持、省略時は既存プロトコル維持・初期値 `brainstorm`、未知プロトコル名は状態無変更で `[Use Error]` 失敗）、グループラウンド完了サマリにも実行 `protocol` を表示。`<personaId>` / `@<personaId>` で指定ペルソナの 1:1 セッション（`chat:direct:<id>`、初回遅延作成・往復時キャッシュ再利用）へ切替。不在ペルソナ時は直前のターゲットとセッションを破壊せずエラー |
| `/personas [list \| inspect <personaId>]` | Bot 専用 | Bot ホーム内の全ペルソナ一覧（実効モデル・解決層・推論強度・スキル数・`[BOOTSTRAP_REQUIRED]`・選択中マーカー）または指定ペルソナの定義ファイル・マニフェスト・モデル／推論強度・スキル詳細を表示（HTTP 通信ゼロ） |
| `/history [group \| single [<personaId>]] [--limit <n>]` | 両モード | チャット履歴を表示（省略時は現在のターゲット文脈：`group` / Bot 1:1 / Single `mode_a`）。`--limit` は `1..1000` の整数。`group` および `single <personaId>` は Bot モード専用 |
| `/workspace [status \| browse [path] \| switch <cwd> [--bot-home <dir> \| --detach-bot-home] [--init-jj]]` | 両モード | `status`: 現在のモード・`cwd`・`botHome`・ターゲット・`jj` 状態を表示。`browse`: 指定ディレクトリ配下の `[jj]`, `[bot]`, `[git]` タグ付き一覧を表示。`switch`: デーモン無再起動で作業対象を切替（Bot Home アタッチ／変更／デタッチに応じてモードとセッションキャッシュを同期更新、失敗時は状態不変） |

### 3.3 カンバンコマンド（`/kanban`：Bot 専用、Mode B / Mode C 両対応）

Ring 1 `agent_kanban` サービスマウント時にのみ利用可能です。`--no-kanban` 接続時は `-32601 Method not found` を Fail-Closed に表示し、コアコマンド（`/board`・`/personas`・`/skills`・`/status` 等）は無影響で継続動作します。

| サブコマンド | 動作・主なオプション |
| :--- | :--- |
| `/kanban` / `/kanban list [--state <state>] [--cwd-only]` | カード一覧とボード稼働サマリ（`mode`, `cards`, `idle`, `activeRuns`, `queued`）に加え、各カードの統合ステータス（`[integrated:<sha>]` / `[squashed:<sha>]` / `[conflict]` / `[archived]` 等）と `dependsOn` を表示。`--state` は `backlog\|ready\|in_progress\|review\|done\|needs_input\|blocked\|conflict\|paused\|failed`（エイリアス `todo`=`backlog`, `running`=`in_progress`）を事前検証 |
| `/kanban show <cardId>` | カード詳細メタデータ（`integrationStatus` / `dependsOnCardIds` / `workspaceArchived` 等）・競合・予算・保留中質問（`pendingInput`）・説明・受入条件、および **`discussionLog`（時系列の実装・レビュー・承認／差し戻し・統合コメント）全文** を表示 |
| `/kanban create <title> [options]` | カード作成。オプション: `--title <t>`, `--id <cardId>`, `--description`/`--desc <text>`, `--ac <text>`, `--assignee <personaId>`, `--reviewer <personaId>`, `--model <m>`, `--effort <level>`, `--parent <taskId>`, `--depends-on <id1,id2>`, `--target-cwd <dir>`, `--max-reworks <n>`, `--max-replans <n>`, `--auto-start` |
| `/kanban update <cardId> [options]` | カード更新（最低 1 オプション必須）。オプション: `--title`, `--description`/`--desc`, `--ac`, `--assignee <id\|none>`, `--reviewer <id\|none>`, `--model <m\|default\|none>`, `--effort <lvl\|default\|none>`, `--parent <id\|none>`, `--depends-on <id1,id2\|none>`, `--max-reworks <n>`, `--max-replans <n>`, `--sort-order <n>` |
| `/kanban transition <cardId> <toState> [options]` | 状態遷移。オプション: `--comment <text>`, `--dispatch-next`, `--actor-type <human\|bot\|system>`, `--actor-persona <id>`。実装者自身による `review -> done` 自己承認等は `EPERM`（職務分掌違反）エラー |
| `/kanban next [--cwd-only]` | 次の `ready` カードをディスパッチ実行 |
| `/kanban answer <cardId> <answerText> [--option <opt>] [--wait]` | `needs_input` 状態カードの質問に回答して再開 |
| `/kanban continue <cardId> [--text <note>] [--wait]` | `STEP_LIMIT_REACHED` 等で一時停止したカードの自律実行を継続再開 |
| `/kanban review <cardId> [--reviewer <personaId>] [--wait]` | `review` 状態カードに対する自動レビューを手動起動・再実行 |
| `/kanban integrate <cardId>` | コンフリクト／停止解消後のカードまたは未統合 `done` カードの本流再統合（`_fm_agent_os/board_retry_integrate`）を実行 |
| `/kanban archive <cardId>` | 統合済み葉カードの `ws-card-*` アーカイブ回収（`_fm_agent_os/board_archive`、親連鎖アーカイブ含む）を実行 |
| `/kanban delete <cardId> [--keep-change] [--force\|-f]` | 不要な葉カードを削除（`_fm_agent_os/board_delete`、`--keep-change` 指定時は `abandonChange: false` でチェンジを保持、`--force` / `-f` で強制削除） |
| `/kanban prune [--state <state>...] [--keep-change] [--force\|-f]` | 条件に一致するカードを一括削除（`_fm_agent_os/board_batch_delete`、既定 `states: ['done']`、`--keep-change` でチェンジ保持、`--force` / `-f` で強制削除） |
| `/kanban plan-squash <planDirOrCardId> [--message "<msg>"]` | 完了済みプランの本流コミット群を 1 確定コミットへ圧縮（`_fm_agent_os/board_plan_squash`、`session/request_permission` 承認プロンプト経由） |

### 3.4 共有テキストボードコマンド（`/board`：Bot 専用）

Ring 1 `agent_shared_board` サービスマウント時にのみ利用可能です。`--profile core` や `--disable-service shared_board` 接続時は `-32601 Method not found` を Fail-Closed に表示します。

| サブコマンド | 動作・安全仕様 |
| :--- | :--- |
| `/board` / `/board list` | アクティブボード ID と全共有ボードのメタデータ一覧（`boardId`, `chars`, `updated`, 最終編集アクター `by`, `title`）を表示 |
| `/board read [boardId] [--raw]` | 指定 `boardId`（省略時はアクティブボード）の本文 `contentMarkdown` を標準出力へ書き出す（`--raw` 指定時はヘッダ／フッタなしで本文のみ出力）。**※本文がそのまま標準出力へ出るため、CI ログや共有端末ログへの露出に注意してください** |
| `/board append [boardId] --file <path> [--title <title>] [--set-active] [--timeout-ms <ms>]` | 厳格 UTF-8 ファイルから読み込んだテキストを追記（**CLI 既定値は常に `mode=append`, `setActive=false`**。`--set-active` 明示時のみアクティブ切替）。不在 `boardId` は新規作成され応答に **`created=true`**（既存ボードへの追記時は **`created=false`**）を明示表示。**`append` 応答・エラー出力・`shared_board_event` 通知にはボード本文やファイル断片を 1 文字も出力しません**。送信後に `--timeout-ms` を超過した場合は `TIMEOUT: UNKNOWN_OUTCOME` を返し、二重追記防止のため **自動再試行は一切行いません** |
| `/board active [boardId]` | 引数なし時は現在のアクティブボード ID を表示、`boardId` 指定時はアクティブボードを切替（応答に本文は出力しません） |

### 3.5 セッション・VCS・成長・プロセス・汎用 RPC コマンド

| コマンド | モード | 動作 |
| :--- | :---: | :--- |
| `/model` / `/models` | 両モード | 現在の選択モデルと利用可能モデル一覧を表示 |
| `/model <provider>/<model>` | 両モード | 同一セッション内でモデルを即時切替（`default` 指定でセッション選択クリア、小窓モデル切替時は Clean Page 自動縮小） |
| `/effort` / `/effort <level\|default>` | 両モード | 推論強度の確認・即時切替（エイリアス `/reasoning`。`default` でセッション選択をクリア） |
| `/status` | 両モード | セッション ID・モデル・推論強度・`jjChange` / `jjOp`・トランザクション状態・累計トークン数を表示 |
| `/observer [summary\|reset]` | 両モード | Ring 1 `agent_observer` マウント時のテレメトリ診断（`_fm_agent_os/observer/{summary,reset}`、既定 `summary`）。全体／セッション／ペルソナ別のトークン・キャッシュヒット率・ページング、およびサービス別（`byService`）の syscall 件数・`INVALID_ARGS` 率・拒否数・所要時間、ターン統計・`kanban.*`/`shared_board.*` 件数・反復呼び出し兆候を表示。非マウント時（`--disable-service observer` 等）は `-32601` を受けて `Observer service is not mounted.` を表示し失敗（`failed: true`） |
| `/mcp [status\|servers\|reload\|disconnect [<server>\|all]]` | 両モード | Ring 1 `agent_mcp_hub` マウント時の外部 MCP ブローカ管理（`_fm_agent_os/mcp_hub/{status,servers,reload,disconnect}`、既定 `status`）。登録サーバー数・接続状態・キャッシュ済みツール数・設定ソース（秘密値マスク済み）・設定ファイル再読込・手動切断を実行。非マウント時（`--profile core` / `--disable-service mcp_hub` 等）は `-32601` を受けて `MCP Hub service is not mounted.` を表示し失敗（`failed: true`） |
| `/rollback [opId]` | 両モード | 開始前または指定 `opId` へ一発復元（監査ログは保持） |
| `/cancel` | 両モード | 実行中ターンを中断（グループチャット実行中は `_fm_agent_os/group_chat_cancel`、1:1／Single 実行中は `session/cancel`。ターン実行中の `Ctrl+C` でも同様に中断） |
| `/ps` | 両モード | 稼働中プロセスツリー（`pid`, `profile`, `state`, `model`, `ws`, `change`, Heartbeat `step`/`idle`）を表示（ターン実行中も入力可） |
| `/pause`（`/stop`） | 両モード | 稼働中ワーカーへ `SIGSTOP` を送信して一時凍結（ターン実行中も入力可） |
| `/resume [msg]`（`/cont [msg]`） | 両モード | 一時凍結中ワーカーへ `SIGCONT` を送信して再開（`[msg]` 指定時は追加制約を注入、ターン実行中も入力可） |
| `/kill [pid]` | 両モード | 指定 `pid`（省略時は全子ワーカー）へ `SIGKILL` を送信し一時 `jj workspace` を一括回収（ターン実行中も入力可） |
| `/stack [list \| create \| edit \| sync]` | 両モード | Ring 1 `agent_kanban` マウント時の Stacked Changes タスクツリー操作（`--no-kanban` 接続時は Fail-Closed 表示） |
| `/diff [--rev <rev> \| --task <taskId> \| <revOrTaskId>]` | 両モード | 指定リビジョンまたはタスク／カードの `jj diff` を表示。位置引数は `jj` revset（例: `@-`, `main..@`）と登録済みタスク／カード ID を自動判別してハイブリッド解決。`--no-kanban` 接続時は Ring 1 未マウントを検知し `jj` revset へ自動フォールバック |
| `/context [--json]` | 両モード | 現行セッションのコンテキスト 6 スロット・スキル・モデル・推論強度を診断表示 |
| `/reload` | 両モード | ペルソナ定義・5 階層スキルを再読込してコンテキスト世代を更新 |
| `/skills` | 両モード | 利用可能な 5 階層スキル一覧・成熟度（`tentative` / `verified`）・権限状態を表示（**コア常設** `_fm_agent_os/skills_list`: `growth` 非マウント時も利用可能） |
| `/growth` | 両モード | Ring 1 `agent_growth` マウント時にペルソナの成長履歴（`[growth:*]` / `[genesis:*]` コミット・内省ジョブ状態）を表示（Bot モード向け・Single モードの `/help` には非表示）。非マウント時（`--profile coding` / `--profile core` / `--disable-service growth`）は `-32601 Method not found` を受けて `[Growth Error]` を表示し失敗（`failed: true`） |
| `/reflect [wait \| --wait \| --no-wait] [--persona <personaId>]` | 両モード | Ring 1 `agent_growth` マウント時に事後内省を手動起動（Bot モード向け・Single モードの `/help` には非表示。既定は同期完了待機 `wait=true`、`--no-wait` で非同期起動、`--persona <id>` 指定時は対象ペルソナの内省を実行）。非マウント時は `-32601 Method not found` を受けて `[Reflect Error]` を表示し失敗（`failed: true`、裏側 LLM 推論・`ws-retro-*` 作成 0 件） |
| `/answer <text>` | 両モード | 構造化停止（`needs_input` 等）でサスペンド中のセッションへ回答を投入して再開（再開ターン中も `/cancel`, `/pause`, `/resume`, `/kill`, `/ps` の mid-turn 制御が有効） |
| `/permission [<policy>]` | 両モード | 現在の承認ポリシーを表示、またはセッション中に動的変更（`interactive` / `decision` / `allow_once` / `allow_always` / `reject_once` / ルール指定。`decision` 切替時はデーモン側 `_fm_agent_os/auto_approval/set_mode` と同期し、Decision モデル未設定時は Fail-Closed 拒否） |
| `/rpc <method> [<jsonObject> \| --file <jsonFilePath>] [--timeout-ms <ms>]` | 両モード | デーモン JSON-RPC メソッドを直接呼び出し整形 JSON で出力。`/` を含まない名前（`initialize` 除く）は `_fm_agent_os/<method>` へ自動補完。クォートなし生 JSON オブジェクト・`--file` 厳格 UTF-8 読込に対応し、非オブジェクト JSON や不正 JSON は送信前にエラー拒否。timeout 時は `TIMEOUT: UNKNOWN_OUTCOME` を返し **自動再試行なし**（Ring 1 `decision` / `auto_approval` / `verification` の状態確認は `/rpc _fm_agent_os/decision/status`・`/rpc _fm_agent_os/auto_approval/status`・`/rpc _fm_agent_os/verification/status` または `context inspect` を使用） |
| `/help` | 両モード | 現在のモード（Single / Bot）で有効なコマンド一覧を表示 |
| `/quit`（`/exit`） | 両モード | `stdin` を閉じてデーモンをクリーン終了 |

### 3.6 非同期イベント通知の可視化

デーモンから受信する全 9 種の通知（`session/update`, `_fm_agent_os/permission_cancelled`, `growth_event`, `board_event`, `shared_board_event`, `chat_event`, `persona_event`, `workspace_event`, `team_event`）を処理・描画します。

- `group` 対話中は各ペルソナのストリーム出力に `[@<personaId>]` プレフィックスを付与し、`chat_event` との二重出力を抑止します。
- `_fm_agent_os/board_event` は Ring 1 `agent_kanban` マウント時のみ、`_fm_agent_os/shared_board_event` は Ring 1 `agent_shared_board` マウント時のみ、`_fm_agent_os/growth_event` は Ring 1 `agent_growth` マウント時のみ、グループ進行の `_fm_agent_os/chat_event`（`protocol` 併記）は Ring 1 `agent_conference` マウント時のみ配信されます。`--profile core` 接続時はコア通知のみを受信します。
- `shared_board_event` の描画ではメタデータ（`eventKind`, `boardId`, `activeBoardId`, `actorType:actorId`, `charCount`）のみを表示し、ボード本文（`contentMarkdown`）は出力しません。
- `persona_event` で `persona_deleted` を受信した場合は、`--quiet` 指定時であっても対象ペルソナのセッションキャッシュを即座に破棄し、アクティブだった場合は `conference` 有効時 `group` へ、`conference` 非有効時は `@default`（1:1）へフォールバックします。
- `--quiet`（`-q`）指定時はバックグラウンド通知雑音を抑止します。

### 3.7 画像添付コマンド（両モード）

1:1（Single / Bot direct）およびグループチャット（`group`）の双方で、ローカル画像ファイルを添付して送信できます。添付バッファはセッション内メモリにのみ保持され、`/attach` 時点ではパスとメタ情報のみを保持し、送信時にファイルを再検証・base64 エンコードします。

| コマンド | 動作 |
| :--- | :--- |
| `/attach <path>` | ローカル画像ファイルを添付バッファに追加（事前検査に合格した場合のみ追加） |
| `/attachments` | 現在添付中の画像一覧（1 始まりの番号・正規化絶対パス・MIME・バイト数）と件数（`n/4`）を表示（base64 や画像バイトは非出力） |
| `/detach [index]` | 引数なしで全添付をクリア、1 始まりの整数 `<index>` 指定で該当 1 件のみ解除 |
| `/send` | テキスト本文なしで添付画像のみのターンを送信（現在のターゲットに従い `session/prompt` または `_fm_agent_os/group_chat_send` を送出） |

- **引数解析規則（`/attach`）**: `/attach` の後続全体を `trim` し、空白での分割は行いません（スペースを含むパスをそのまま受理）。前後が同一の引用符 1 対（`"..."` または `'...'`）のときのみ外側の 1 対を剥がします。バックスラッシュ（`\`）はエスケープ解釈しません。相対パスはプロセスのカレントディレクトリ（CWD）基準で正規化絶対パスへ解決します。
- **上限と対応形式**（正本は daemon 側の `InlineImageIngestor` / `ImageAttachmentRef.allowedMimeTypes` を直接参照）: 1 ターンあたり **1〜4 枚**、1 枚あたり最大 **5 MiB（5,242,880 バイト）**、1 ターン合計最大 **12 MiB（12,582,912 バイト）**。対応形式は `image/png`, `image/jpeg`, `image/webp`（拡張子 `.png`, `.jpg`, `.jpeg`, `.webp`）。
- **送信・空行規則・状態遷移**: 通常のテキスト行を入力すると、添付中の画像と一緒に送信されます。画像のみのターンは `/send` で送信します（REPL・バッチの空行読み飛ばし規則は従来どおり変更しません）。送信が成功した場合のみ添付バッファを自動クリアし、事前検査エラー・送信時失効・RPC 失敗時は添付バッファを保持します。
- **事前検査エラーコード**（いずれも `[Attach Error] (<ERRNO>: <CODE>) <message>` を出力し、RPC を送らず `failed: true` を返却）:
  - `MISSING_PATH`（パス省略）/ `INVALID_PATH`（空または不正な引用符）/ `TOO_MANY_IMAGES`（4 枚超過）/ `FILE_NOT_FOUND`（不在または通常ファイルでない）/ `EMPTY_FILE`（0 バイト）/ `IMAGE_TOO_LARGE`（5 MiB 超過）/ `INVALID_IMAGE_FORMAT`（非対応拡張子）/ `TURN_IMAGE_BYTES_EXCEEDED`（ターン合計 12 MiB 超過）/ `FILE_UNREADABLE`（読取不可）/ `NO_ATTACHMENTS`（添付なしで `/send`）/ `INVALID_INDEX`（`/detach` の不正・範囲外番号）/ `ATTACHMENT_CHANGED`（送信時のファイル消失またはサイズ変更）
- **サーバ拒否表示と base64 非露出**: daemon 側で拒否された場合（`-32602` / `EINVAL`、`-32000` / `EDQUOT` 等）は既存の `[Prompt Error <code>] ...` / `[Group Chat Error <code>] ...` 形式で表示し、添付バッファを保持します。CLI の出力（`--verbose` を含む）および `/attachments` に base64 や画像バイトは一切含まれません。

---

## 4. 承認ポリシー（`--permission-policy` / `/permission`）

`sys_tx_squash`・Ring 1 `mcp_hub` `call_tool`（承認署名 `'svc:mcp_hub:call_tool:<server>:<tool>'` 隔離）・未許可の `sys_exec` 等で承認要求が発生した際の振る舞いを制御します。

- **`interactive`**（既定）: ターミナル上で都度確認（1 回許可 / 常に許可 / 拒否）
- **`decision`**: Ring 1 `agent_auto_approval`（＋`agent_decision`）による AI 判定自動承認。高確信で安全と判定できた範囲のみ `allow_once` 相当で自動許可し、固定除外対象（`sys_tx_squash`, `sys_tx_rollback`, `sys_spawn` 等）・判定不能・不確実・Decision 未設定・評価失敗時は **必ず Fail-Closed でターミナルの人間承認プロンプトへフォールバック**します（`agent_os_daemon` 側 `_fm_agent_os/auto_approval/set_mode` と同期）。
- **`allow_once`** / **`allow_always`** / **`reject_once`**: すべての承認要求に対して自動応答
- **カンマ区切りシーケンス・ルール指定**: 例 `squash=reject_once,exec=allow_once` のように操作種別ごとにポリシーを記述可能

---

## 5. 運用上の前提・注意事項

1. **同一 Bot ホームへの複数 `agent_os_daemon` 同時起動禁止**: 共有テキストボード等の書き込み直列化は単一の `agent_os_daemon` プロセス内のミューテックス（`SharedBoardCoordinator._boardMutex`）でのみ行われます。同一の Bot ホームに対して複数の `agent_os_daemon`（複数の `acp_cli_client` / `acp_kanban_app` / 外部 ACP クライアント）を同時に起動しないでください。複数 daemon 共有構成は整合性保証およびサポートの対象外です（詳細は [docs/cheatsheet/shared_board_cli_ops.md](./cheatsheet/shared_board_cli_ops.md) を参照）。
2. **`/board read` の出力とログ露出注意**: `/board read` は共有テキストボード本文をそのまま標準出力へ出力します。本文を CI ログや共有端末ログに残したくない場合は出力リダイレクト先やログ収集の取り扱いに注意してください。
3. **記録アクター（`human/human`）の非監査性**: CLI から実行する共有ボード・カンバン操作の `actorType` / `actorId` は現状 `human` / `human` 固定であり、実行ユーザー本人を認証・証明するものではないため監査証跡としては使用しないでください。
4. **添付画像バイトの非露出**: `/attach` 等で添付・送信した画像のバイト列および base64 データは、CLI の出力（`--verbose` 指定時を含む）に一切出力されません。
