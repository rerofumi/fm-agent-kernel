# リファレンス・共通設定ガイド (Reference)

エージェント基盤システム **『束石 (Tsuka-Ishi)』**（FM Agent OS）に同梱される 3 つのツールの使い分け、環境セットアップ、全ツール共通の設定ファイル（`.env` / `models.json` / `exec_policy.json` / 外部スキル）、Single モード（実装プロジェクト）での `.agent_os/` の扱い、およびマルチペルソナ運用の中核となる **Bot リポジトリ（Bot Home）** の構造・作り方について説明します。

---

## 1. 3 つのツールと使い分け

| ツール | 役割 | こんなときに使う | 詳細ドキュメント |
| :--- | :--- | :--- | :--- |
| **`agent_os_daemon.exe`** | ACP v1 `stdio` デーモン（カーネル本体） | Zed 等の外部 ACP クライアントから直接起動する、または CLI / Web アプリのバックエンドとして稼働させる | [docs/ref_kernel.md](./ref_kernel.md) |
| **`acp_cli_client.exe`** | 対話 REPL・バッチ実行・オフライン診断 CLI | ターミナルから対話操作する、バッチ検証する、`context inspect` で起動前診断する | [docs/ref_cli.md](./ref_cli.md) |
| **`acp_kanban_app.exe`** | 3 ペイン統合ローカル Web ワークベンチ | ブラウザからシングル／グループチャット・6 カラムカンバン・共有テキストボード・プロファイル CRUD・自己改善モニター・ログ／プロセスを操作する | [docs/ref_app.md](./ref_app.md) |

---

## 2. 前提ツール（動作確認済み環境）

- **OS**: Windows 11 (64-bit) — `sys_exec` が Win32 Job Object FFI（`kernel32.dll`）を使用
- **`mise` + Dart SDK**: `3.14.1`（[mise.toml](../mise.toml) で指定、パッケージ要件 `^3.10.0`）
- **Jujutsu (`jj`)**: `0.47.1`（`0.46.0` 互換・colocated リポジトリ対応）

> ビルド済みの 3 つの `.exe`（`build/` 配下）は、`dart` や `mise` が `PATH` に含まれない Windows 環境でも単体で動作します（対象リポジトリ操作のため `jj` のみ必要）。

---

## 3. 共通設定

### 3.1 LLM 接続先と `.agent_os/.env`

計 8 種の組み込みプロバイダ（`local-ollama`, `ollama-cloud`, `openrouter`, `openai`, `gemini`, `nous-portal`, `opencode-go`, `openai-compat`）に加え、`.agent_os/models.json` の `"providers"` で任意の ID を持つ複数の動的 `openai-compat` プロバイダを追加宣言できます。各プロバイダのベース URL は起動時オプション `--provider-url <id>=<url>`（複数指定可・後勝ち、従来の個別 `--*-url` フラグより優先）でも上書き可能です。

1. **Local Ollama**
   - 未指定時の既定 URL は `http://localhost:11434`（環境変数 `OLLAMA_HOST` または起動時 `--ollama-url` で上書き可能。`OLLAMA_CONTEXT_LENGTH` でコンテキスト長の明示上書きも可）。
   - `/v1` サフィックスや `0.0.0.0` / `[::]` は自動正規化され、ネイティブ `/api/chat` へ接続します。
2. **外部 / 互換 LLM プロバイダ・Web 検索 API キー（任意）**
   - 利用するプロバイダのキーだけをプロセス環境変数または `.agent_os/.env` に設定します（未設定プロバイダは自動無効化）。
   ```dotenv
   OPENROUTER_API_KEY=<your_openrouter_api_key>
   OLLAMA_API_KEY=<your_ollama_cloud_api_key>    # または OLLAMA_CLOUD_API_KEY
   OPENAI_API_KEY=<your_openai_api_key>
   GEMINI_API_KEY=<your_gemini_api_key>          # または GOOGLE_API_KEY
   NOUS_API_KEY=<your_nous_portal_api_key>
   OPENCODE_API_KEY=<your_opencode_go_api_key>   # または OPENCODE_GO_API_KEY
   OPENAI_COMPAT_BASE_URL=http://127.0.0.1:8080/v1
   OPENAI_COMPAT_API_KEY=<optional_compat_api_key>

   # 各プロバイダのエンドポイント URL 上書き・コンテキスト長上書き（任意）
   # OLLAMA_HOST / OLLAMA_CLOUD_HOST / OPENROUTER_BASE_URL / OPENAI_BASE_URL /
   # GEMINI_BASE_URL / NOUS_BASE_URL / OPENCODE_BASE_URL / OLLAMA_CONTEXT_LENGTH

   # Gemini 明示的 Context Caching 制御（任意）
   GEMINI_EXPLICIT_CACHE=true                    # 既定 true（false/0/off/no で無効化）
   GEMINI_EXPLICIT_CACHE_TTL_SECONDS=300         # 既定 300 秒（範囲 60..3600）
   ```
   - `OLLAMA_API_KEY` は Ollama Cloud と `sys_web_search`（`https://ollama.com/api/web_search`）で共用されます。`sys_web_fetch` は API キー不要です。
   - 読込優先順: **1. プロセス環境変数 → 2. `<sessionCwd>/.agent_os/.env`（隔離ワークスペース `<targetRepoRoot>/.agent_os/ws/<wsName>` 実行時は親 `<targetRepoRoot>/.agent_os/.env` も探索） → 3. `<botHome>/.agent_os/.env`（モード B/C 時） → 4. `<fallbackConfigDir>/.agent_os/.env`（`--fallback-cwd` 指定時） → 5. `<Directory.current>/.agent_os/.env`**。
   - **注意（`--cwd <別repo>` 指定時）**: 子プロセス `agent_os_daemon.exe` は `<target_repo>` を作業ディレクトリとして起動されるため、別リポジトリを対象とする場合は親プロセスの環境変数または `<target_repo>/.agent_os/.env` にキーを配置してください。
   - 登録された秘密値は `SecretRedactor` により監査ログ・出力上で `<REDACTED>` に自動マスクされ、`sys_exec` 子プロセスおよび MCP サーバー環境から除去されます。

### 3.2 モデル一覧と `.agent_os/models.json`（任意）

デーモン起動時は通信を行わず、初回 `session/new` 時に有効プロバイダからチャット対応モデル一覧を並列取得してキャッシュします。プロバイダごとの有効化・自動取得抑止・許可リスト・`baseUrl`・最大同時リクエスト数（`maxConcurrentRequests`：既定はローカル/互換 `1`・クラウド `4`）を制御する場合は `.agent_os/models.json` を配置します。

読込優先順: `<sessionCwd>/.agent_os/models.json`（隔離ワークスペース実行時は親 `<targetRepoRoot>/.agent_os/models.json` も探索） → `<botHome>/.agent_os/models.json` → `<fallbackConfigDir>/.agent_os/models.json`（`--fallback-cwd` 指定時） → `<Directory.current>/.agent_os/models.json`

```json
{
  "providers": {
    "local-ollama": { "enable": true, "autoFetch": true, "models": ["gemma4:12b"] },
    "openrouter": { "enable": true, "autoFetch": false, "models": ["anthropic/claude-sonnet-4"] },
    "openai-compat": { "enable": true, "autoFetch": true, "baseUrl": "http://127.0.0.1:8080/v1", "models": [] }
  }
}
```

- `enable: false`: 当該プロバイダを無効化。
- `autoFetch: false`: 初回 `session/new` 時のモデル一覧 API 呼び出しを抑止し、`models` リストのみ許可（リスト外は `EINVAL` 拒否）。
- 既定モデル（`local-ollama/gemma4:12b`）が無効またはリスト外になった場合はエラー停止するため、`--model <provider>/<model>` の明示指定が必要です。
- モデル指定形式の例: `local-ollama/gemma4:12b`, `openrouter/openai/gpt-4o-mini`, `ollama-cloud/gpt-oss:120b`, `openai/gpt-4o-mini`, `gemini/gemini-2.5-flash`, `nous-portal/Hermes-3-Llama-3.1-70B`, `opencode-go/deepseek-v4-pro`, `openai-compat/<model>`、動的プロバイダ `<providerId>/<model>`。

#### 動的 `openai-compat` プロバイダ宣言（`"providers.<id>"`・複数可）

組み込み 8 種以外の任意プロバイダ ID（パターン `^[a-z0-9][a-z0-9_-]{0,63}$`）に対し `"type": "openai-compat"` を指定することで、複数のローカル／リモート OpenAI 互換エンドポイントを独立したプロバイダ（URL・API キー・コンテキスト長キャッシュ・並列キュー）として併用できます。

```json
{
  "providers": {
    "my-vllm": {
      "type": "openai-compat",
      "baseUrl": "http://127.0.0.1:8000/v1",
      "apiKeyEnv": "MY_VLLM_API_KEY",
      "local": true,
      "enable": true,
      "autoFetch": true,
      "models": ["qwen2.5-coder:32b"],
      "maxConcurrentRequests": 2,
      "echoReasoningContent": false
    }
  }
}
```

- `type`: 動的プロバイダでは `"openai-compat"` が必須（未指定・未知の `type` は警告して無視し、他プロバイダには影響しません）。
- `baseUrl`: 接続先ベース URL。省略して起動時 `--provider-url <id>=<url>` のみで供給することも可能です（優先順は `--provider-url` > `models.json` `baseUrl`。複数動的プロバイダ間の衝突防止のためグローバル環境変数へはフォールバックしません）。
- `apiKeyEnv`: 認証用環境変数名（パターン `^[A-Za-z_][A-Za-z0-9_]{0,127}$` のみ受理）。指定時は `.agent_os/.env` またはプロセス環境変数から解決し、値は自動的に `SecretRedactor` へ登録されます（未指定時は認証任意）。
- `local`: 既定値 `true`（ローカル／セルフホスト扱い：既定並列数 `1`・ローカルタイムアウト・loopback 正規化・既定コンテキスト長フォールバック `32768`）。リモートゲートウェイの場合は `"local": false` を明示すると、既定並列数 `4`・クラウドタイムアウト・loopback 非書換え・既定コンテキスト長フォールバック `131072` になります。
- `echoReasoningContent`: 既定値 `false`。`true` の場合、同一モデル継続ターンで `reasoning_content` / `reasoning_details` をエコーバックします。
- **セキュリティ注意（生 API キー直書き禁止）**: `"providers.<id>"` 内に `apiKey`, `api_key`, `token`, `access_token`, `secret`, `authorization`, `bearer`（大小文字不問）などの生秘密キーを記述すると、Fail-Safe で当該プロバイダが無効化されます（警告に秘密値は一切出力されません）。必ず `apiKeyEnv` と `.agent_os/.env`／プロセス環境変数を使用してください。

#### Decision モデル設定（トップレベル `"decision"`・任意）

Ring 1 `agent_decision` サービス（`evaluate` / `rank`）および OS 内部配線（`Conference` 発言者意図ゲート・`Growth` 自動内省トリアージ）で使用するシステム共通の Decision モデルを、`.agent_os/models.json` のトップレベル `"decision"` で設定できます（`"providers"` を省略して `"decision"` のみ記述することも可能です）。

- **未設定・`enable: false`・対応 API キー未設定時**: 起動時／セッション構築時に外部 HTTP 通信を一切行わず、Segment 0 トークン増分 `0 tok`・ツール非公開となり、既存チャットや `Conference` / `Growth` へ影響しません。
- **対応プロバイダ**: 組み込み 6 種（`local-ollama`, `ollama-cloud`, `openrouter`, `openai`, `gemini`, `openai-compat`）および `"providers"` で宣言済みの動的 `openai-compat` プロバイダ（`nous-portal`, `opencode-go` は Decisions API 非対応のため 0 HTTP で拒否されます。未宣言の動的 ID は `INVALID_DECISION_MODEL` で拒否されます）。動的プロバイダでは `baseUrl` は `decision.baseUrl` > `--provider-url` > `providers.<id>.baseUrl` の順、`apiKeyEnv` は `decision.apiKeyEnv` > `providers.<id>.apiKeyEnv` の順で解決されます。
- **チャット設定との独立共存**: `"decision"` はチャット用 `providers.<id>`（特に `openai-compat` や `autoFetch: false`）と干渉しません。また Decision 専用ファミリ（`d3`, `d1`, `clef`, `jev`, `nimble`, `tev1`, `gemini-decision`, `autotrust`）はチャットモデル一覧から自動除外されます（対話兼務モデル `gpt-6-luna` は維持）。

**1. 短縮文字列形式**（既定の接続先・環境変数 API キーをそのまま使う場合）

```json
{
  "decision": "local-ollama/d3:4b"
}
```

プロバイダ別の指定例: `local-ollama/d3:4b`, `ollama-cloud/d3:4b`, `openrouter/google/gemini-decision-2.5-flash`, `openai/gpt-6-luna`, `gemini/gemini-decision-2.5-flash`, `openai-compat/d3-4b`

**2. 詳細オブジェクト形式**（カスタム `baseUrl`・専用 API キー環境変数・Wire 方言・上限を指定する場合）

```json
{
  "decision": {
    "enable": true,
    "model": "openai-compat/jev-4b",
    "baseUrl": "http://127.0.0.1:8081/v1",
    "apiKeyEnv": "DECISION_API_KEY",
    "wireFormat": "systemone",
    "maxQuestionsPerCall": 64,
    "maxConcurrency": 2
  }
}
```

| フィールド | 必須 | 型 / 値 | 説明 |
| :--- | :---: | :--- | :--- |
| `enable` | 任意 | `bool`（既定 `true`） | `false` で Decision 機能全体を無効化（`0 tok`・0 HTTP）。 |
| `model` | 必須* | `string`（`<provider>/<model>`） | 使用する Decision モデル識別子（`enable: false` の場合のみ省略可）。 |
| `baseUrl` | 任意 | `string` | カスタムエンドポイント URL（チャット用 `providers.openai-compat.baseUrl` と別エンドポイントを指定可能。SSRF 保護対象）。 |
| `apiKeyEnv` | 任意 | `string`（`^[A-Za-z_][A-Za-z0-9_]{0,127}$`） | 認証に使う環境変数名（`.env` またはプロセス環境変数から解決）。未指定時はプロバイダ既定の環境変数を使用。 |
| `wireFormat` | 任意 | `"auto"` \| `"systemone"` \| `"openai_decisions"` | 主に `openai-compat` 用の Wire 方言選択。`auto` は `openai-compat` で `systemone`（`POST <base>/v1/systemone`、Ollama / TypeSafe Jev / vLLM / Self-hosted Clef 等）、`openai_decisions` は `POST <base>/v1/decisions`（OpenAI / LiteLLM 互換）を使用。 |
| `maxQuestionsPerCall` | 任意 | `int`（`1`〜`1000`） | 1 回の HTTP チャンクあたり最大質問数（省略時はプロバイダ既定値）。 |
| `maxConcurrency` | 任意 | `int`（`1`〜`64`） | Decision 専用キューバケットの最大同時実行数（省略時は既定値）。 |

> **セキュリティ注意（生 API キー直書き禁止）**: `"decision"` オブジェクト内に `apiKey`, `api_key`, `token`, `access_token`, `secret`, `authorization`, `bearer` などの生秘密キーを記述すると、Fail-Safe で Decision 設定全体が無効化されます（警告に秘密値は出力されません）。必ず `apiKeyEnv` に環境変数名を指定し、キー本体は `.agent_os/.env` またはプロセス環境変数へ配置してください。
>
> **設定の動作確認**: `build\acp_cli_client.exe context inspect`（オフライン 0 HTTP）または起動中デーモンへの `/rpc _fm_agent_os/decision/status` で、現在の `configured` / `available` / `effectiveWireFormat` / `baseUrlOrigin` 等を確認できます（詳細は [docs/ref_cli.md](./ref_cli.md)・[docs/ref_kernel.md](./ref_kernel.md) を参照）。

#### Decision 自動承認設定（トップレベル `"autoApproval"`・任意）

Ring 1 `agent_auto_approval` サービスによる AI 判定自動承認（`decision` モード）の静的パラメータを `.agent_os/models.json` のトップレベル `"autoApproval"` に集約できます。判定モデルには既存 `"decision"` を使用し、実行中 Bot の LLM モデルは流用しません。

```json
{
  "decision": {
    "enable": true,
    "model": "local-ollama/d3:4b"
  },
  "autoApproval": {
    "defaultMode": "interactive",
    "safetyThreshold": 0.90,
    "timeoutMs": 4000,
    "alwaysRequireHumanSyscalls": [
      "sys_tx_squash",
      "sys_tx_rollback",
      "sys_spawn"
    ]
  }
}
```

| フィールド | 必須 | 型 / 既定値 | 説明 |
| :--- | :---: | :--- | :--- |
| `defaultMode` | 任意 | `"interactive"` \| `"decision"` \| `"allow_once"`（既定 `"interactive"`） | 起動時の既定承認モード（CLI `--permission-policy` が優先）。不正値は警告のうえ `"interactive"` へフォールバック。 |
| `safetyThreshold` | 任意 | `double`（`0.50`〜`0.99`、既定 `0.90`） | 自動許可（`allow_once` 相当）に必要な最小安全確率閾値。未満・不確実・判定不能時は必ず Fail-Closed で人間承認へ回す。 |
| `timeoutMs` | 任意 | `int`（`500`〜`30000`、既定 `4000`） | 1 回の Decision 評価タイムアウト（ms）。タイムアウト時は人間承認へフォールバック。 |
| `alwaysRequireHumanSyscalls` | 任意 | `string[]` | 自動承認の固定除外 syscall 追加リスト。システム固定除外（`sys_tx_squash`, `sys_tx_rollback`, `sys_spawn`）との和集合で評価され、設定で固定除外を解除することはできません。 |

> **セキュリティ注意**: `"autoApproval"` 内に生 API キー等の秘密キーを記述した場合も Fail-Safe で設定全体が無効化されます。また `"decision"` が未設定・利用不可の場合は `decision` モードへの切替が拒否され、実行時も常に人間承認へ Fail-Closed フォールバックします。

### 3.3 外部 `SKILL.md` と 5 階層スキル探索（任意）

- **モード A（`--bot-home` 未指定）**: `1. --skills-dir`（指定順） → `2. 環境変数 AGENT_OS_SKILLS_DIR`（Windows は `;` 区切り） → `3. <cwd>/.agents/skills` → `4. <cwd>/.agent_os/skills` の優先順で `<skill>/SKILL.md` を Read-Only `/skills` にマウント。
- **モード B / C（`--bot-home` 指定）**: `1. --skills-dir`（指定順） → `2. 環境変数 AGENT_OS_SKILLS_DIR` → `3. ペルソナ固有`（Mode B: `<botHome>/skills`、Mode C: `<botHome>/profiles/<id>/skills`） → `4. 共有`（`<botHome>/shared/skills`） → `5. プロジェクト`（`<cwd>/.agents/skills` → `<cwd>/.agent_os/skills`、Bot Home 外のリポジトリを対象とする場合のみ）の 5 階層 First-Win 探索を適用。
- `required_capabilities` を省略した一般的な既存 `SKILL.md` も権限昇格ゼロでそのまま利用できます。

### 3.4 `.agent_os/exec_policy.json`（任意）

ビルトイン既定（`dart test` / `dart analyze` / `dart format --output=none`）に加え、承認なしで直接実行できるコマンドや Ring 3 サブプロセスの承認オプトインを設定できます。

読込優先順:
- Mode A: `<sessionCwd>/.agent_os/exec_policy.json` → `<Directory.current>/.agent_os/exec_policy.json` → ビルトイン既定
- Mode B / C（Bot Home 派生対象）: `<sessionCwd>/.agent_os/exec_policy.json` → `<botHome>/.agent_os/exec_policy.json` → ビルトイン既定
- Mode B / C（外部リポジトリ対象）: `<sessionCwd>/.agent_os/exec_policy.json` のみ → ビルトイン既定（Bot Home や `<Directory.current>` は継承しない）

```json
{
  "allow": [
    {
      "command": "v",
      "allowedSubcommands": ["test", "check-md", "fmt"],
      "maxTimeoutMs": 180000
    },
    {
      "command": "mise",
      "allowedArgPrefixes": [["exec", "--"], ["run"]],
      "maxTimeoutMs": 300000
    },
    {
      "command": "cargo",
      "maxTimeoutMs": 300000
    }
  ],
  "allowSubprocessUserApproval": true,
  "subprocessApprovalProfiles": ["workspace_worker"]
}
```

- JSON 構文不正や型不正時は **Fail-Closed** で警告出力のうえ既定へフォールバックします（ルートレベルの未知キーは警告して無視し他キーを継続、`allow[i]` 内の未知キーは当該ルールのみスキップ）。
- シェル実行ファイル（`cmd`, `powershell`, `pwsh`, `sh`, `bash`, `wsl` 等）・生 `git`/`jj`・ネットワークコマンド・メタ文字・`/workspace` 外や保護パス指定は共通ハードガードにより `exec_policy.json` で自動許可（`allow`）へ上書きできません（Ring 3 では無条件拒否 `deny`、Ring 2 ではユーザー承認要求 `askUser`。なお生 `git`/`jj` コマンドは `AntiGitHabitGuardHook` により Ring 2 でも無条件拒否されます）。

### 3.5 `.agent_os/services/verification/suites.json`（任意）

Ring 1 `agent_verification` サービスが使用する決定論的検証スイートを `<targetRepoRoot>/.agent_os/services/verification/suites.json` に宣言できます（隔離ワークスペース実行時は親リポジトリ側へフォールバック解決）。

```json
{
  "version": 1,
  "suites": {
    "fast": {
      "timeoutMs": 60000,
      "steps": [
        { "name": "analyze", "executable": "mise", "args": ["run", "analyze"], "workingDir": ".", "timeoutMs": 30000 }
      ]
    },
    "standard": {
      "timeoutMs": 180000,
      "steps": [
        { "name": "check", "executable": "mise", "args": ["run", "check"] }
      ]
    }
  }
}
```

- **VFS 保護と未配置時スキップ**: `.agent_os` 配下は Ring 0 VFS 保護によりエージェントからの改ざんが `EPERM` で遮断されます。`suites.json` が未配置の場合はモード A（`TxHook.onTxSquash` Pre-Squash ゲート `fast`）・モード B（カンバン `review` 遷移連動非同期 `standard`）・モード C（オンデマンド `verification_run`）のいずれもエラーにせず自動スキップ（0 実行）します。構文・スキーマ不正時は Fail-Closed（`EINVAL: INVALID_VERIFICATION_SUITES_CONFIG`）となります。
- **無菌室隔離と任意引数注入禁止**: 宣言済みコマンドは隔離 `jj workspace`（`ws-verify-*`）上の Win32 Job Object 隔離下で承認プロンプトなしに実行され、終了後に `ws-verify-*` は必ず回収されます。エージェントからの `executable` / `args` / `workingDir` 注入はスキーマレベルで拒否されます。

---

## 4. 3 つの運用モード

| モード | 起動フラグ | 特徴 |
| :--- | :--- | :--- |
| **モード A（単体エージェント）** | `--cwd <jj_repo>`（`--bot-home` 未指定） | 従来の単体コーディングエージェントとして動作。カンバンは `<cwd>/.agent_os/kanban/` に保存。 |
| **モード B（代表 Bot）** | `--bot-home <bot_home_jj_repo> [--cwd <target_jj_repo>]` | Bot ホームの人格・記憶・スキル・永続カンバンを統括。`SOUL.md` 不在時は自動で Bootstrap 誕生モード起動。 |
| **モード C（サブ Bot）** | `--bot-home <bot_home_jj_repo> --persona <id> --cwd <target_jj_repo>` | `<bot_home>/profiles/<id>` 配下の特化ペルソナ（レビュアー等）として起動。 |

---

## 5. Single モード（実装プロジェクト）の始め方と `.agent_os/` の扱い

### 5.1 最小スタート（事前ファイル 0 個で開始可能）

Single モード（モード A）で既存の実装プロジェクトに対して起動する場合、**必須なのは Jujutsu リポジトリ（`.jj/`）だけ**です。`.agent_os/` ディレクトリ自体も事前に作成する必要はなく、起動・実行時に必要なサブディレクトリが自動生成されます。

```powershell
# 1. 実装プロジェクトを jj リポジトリとして初期化（既存の Git リポジトリなら colocated 初期化）
cd E:\path\to\your_project
jj git init --colocate   # 新規リポジトリなら jj git init

# 2. Local Ollama を使う場合は設定ファイル 0 個でそのまま起動可能
build\acp_cli_client.exe --cwd E:\path\to\your_project
# または Web ワークベンチ:
build\acp_kanban_app.exe --cwd E:\path\to\your_project
```

### 5.2 `.agent_os/` に事前に用意すると良いもの vs 自動生成されるもの

`.agent_os/` は **実装プロジェクト（`<cwd>`）** にも **Bot Home（`<bot_home>`）** にも配置・生成されます。手動で用意する「設定ファイル」と、実行時に自動生成される「状態・ログ」は以下のように分かれます。

| 区分 | パス（`.agent_os/` 配下） | 用意の要否・役割 |
| :--- | :--- | :--- |
| **手動で用意（任意）** | `.env` | クラウド LLM（OpenRouter / OpenAI / Gemini 等）や `sys_web_search` を使う場合に配置（プロセス環境変数で渡す場合は不要）。 |
| **手動で用意（任意）** | `models.json` | プロバイダの有効化・自動取得抑止・許可モデル・同時実行数、およびシステム共通 Decision モデル（`"decision"`）・自動承認設定（`"autoApproval"`）を制御したい場合に配置。 |
| **手動で用意（任意）** | `exec_policy.json` | 既定の `dart test` / `dart analyze` / `dart format` 以外に、承認なしで許可したいテスト・ビルドコマンド（`mise`, `cargo`, `npm` 等）がある場合に配置。 |
| **手動で用意（任意）** | `skills/<skill>/SKILL.md` | そのプロジェクト固有のスキルを自動で読み込ませたい場合に配置。 |
| **手動で用意（任意）** | `services/mcp_hub/servers.json` | プロジェクト固有の外部 MCP サーバー定義・ACL（`stdio` / `Streamable HTTP`）を宣言的に設定する場合に配置（Bot Home 側は `<bot_home>/services/mcp_hub/servers.json`）。 |
| **手動で用意（任意）** | `services/verification/suites.json` | 決定論的検証スイート（`fast` / `standard` 等）を宣言する場合に配置（VFS Read-Only 保護・未配置時は自動スキップ）。 |
| **実行時に自動生成** | `logs/`, `io_spill/`, `swap/` | 監査ログ（`syscalls.jsonl`, `llm_io.jsonl`）、長大出力退避、Dirty Page Swap 退避先。無くても自動作成される。 |
| **実行時に自動生成** | `ws/` | 並列作業・タスク実行用の隔離 `jj workspace` 配置先。無くても自動作成される。 |
| **実行時に自動生成** | `kanban/`（Mode A のみ） | Single モード時の永続カンバンデータ。無くても自動作成される。 |
| **実行時に自動生成** | `sessions/`, `chat_timelines/` | セッションスナップショット・チャット履歴（Mode A は `<cwd>/.agent_os/`、Mode B/C は `<bot_home>/.agent_os/` に自動作成）。 |
| **実行時に自動生成** | `media/<encodedContextId>/` | コンテキスト単位の EXIF 除去済み画像 Blob（`<sha256>.<ext>`、コンテキスト単位クオータ `100 MiB / 50 枚`。Mode A は `<cwd>/.agent_os/`、Mode B/C は `<bot_home>/.agent_os/` に自動作成、VFS からは遮断）。 |
| **実行時に自動生成** | `jobs/`（Mode B/C のみ） | Bot Home 側の永続バックグラウンド内省ジョブキュー（`<bot_home>/.agent_os/jobs/` に自動作成）。 |

### 5.3 実装プロジェクトでの `.gitignore` 推奨設定

実装プロジェクトの `.agent_os/` には API キー（`.env`）や大量の監査ログ・隔離ワークスペース（`ws/`）が生成されるため、**実装プロジェクトの `.gitignore` に `.agent_os/` を追加しておくことを強く推奨**します。

```gitignore
# ローカルの実行ログ・API キー・隔離ワークスペースをリポジトリ履歴へ混入させない
.agent_os/
```

チームで `exec_policy.json` / `models.json` / `skills/` だけをリポジトリ共有したい場合は、以下のように設定ファイルのみ例外許可します（`.env` は絶対にコミットしないでください）。

```gitignore
.agent_os/*
!.agent_os/exec_policy.json
!.agent_os/models.json
!.agent_os/skills/
```

> **Mode C（Bot Home + 別実装プロジェクト）での `.agent_os/` の使われ方**: `.env` と `models.json` は `<cwd>/.agent_os/` が優先され、存在しない場合は `<bot_home>/.agent_os/` へフォールバックします（§3.1 / §3.2 参照）。そのため共通の API キーは Bot Home 側（または OS 環境変数）に 1 箇所だけ置き、プロジェクト固有の `exec_policy.json` だけを実装プロジェクトの `.agent_os/` に置く運用も可能です。

---

## 6. Bot リポジトリ（Bot Home）の解説と作り方

### 6.1 Bot リポジトリ（Bot Home）とは

**Bot リポジトリ（Bot Home）** は、代表 Bot（`default`）と任意のサブペルソナ群の人格・役割・記憶・モデル設定・スキル・永続カンバン・共有テキストボードを **1 つの Jujutsu (`.jj`) リポジトリ** としてまとめて管理するホームディレクトリです。

- **特徴**: 人格や記憶・カンバン・共有ボードが通常のテキスト／Markdown・YAML ファイルとして `.jj` で履歴管理されるため、変更履歴の追跡・巻き戻し・別プロジェクト（`--cwd <target_jj_repo>`）への持ち回りが容易です。
- **自動検出ルール（CLI / Web ワークベンチ共通）**: `.jj/` が存在し、かつルート直下に **`SOUL.md` または `profile.yaml`** があるディレクトリを Bot Home として自動検出します（通常の開発リポジトリにも置かれやすい `AGENTS.md` 単独では Bot Home と見なしません）。
- **Bootstrap 誕生モード**: `--bot-home <dir>` を明示指定した場合、`.jj/` さえあれば `SOUL.md` がまだ存在しない空リポジトリでも起動でき、対話を通じて代表 Bot の `SOUL.md` を作成する **Bootstrap 誕生モード** で始まります。

### 6.2 ディレクトリ構成と各ファイルの役割

```text
<bot_home>/
├── .jj/                       # [必須] Jujutsu リポジトリ（jj git init で作成）
├── SOUL.md                    # [代表 Bot] 人格・価値観・口調（不在時は Bootstrap 誕生モード）
├── profile.yaml               # [任意] 代表 Bot のメタ設定（モデル・推論強度・表示名・アイコン等）
├── AGENTS.md                  # [任意] 代表 Bot の役割・行動規約
├── MEMORY.md                  # [任意] 代表 Bot のエピソード記憶（自己改善でも更新）
├── journal/                   # [自動生成] 代表 Bot の日次ジャーナル（自己改善で追記）
├── WORKSPACE.md               # [任意] 全ペルソナ共通のワークスペース規約
├── skills/<skill>/SKILL.md    # [任意] 代表 Bot 固有スキル
├── shared/
│   └── skills/<skill>/SKILL.md # [任意] 全ペルソナ共有スキル
├── profiles/
│   └── <persona_id>/          # [任意] サブペルソナ（複数作成可）
│       ├── profile.yaml       #        サブペルソナのメタ設定
│       ├── SOUL.md            #        サブペルソナの人格
│       ├── AGENTS.md          #        サブペルソナの役割
│       ├── MEMORY.md          #        サブペルソナの記憶
│       ├── journal/           #        サブペルソナの日次ジャーナル
│       └── skills/<skill>/SKILL.md
├── services/
│   └── mcp_hub/servers.json   # [任意] Bot Home 共通の外部 MCP サーバー定義（VFS Read-Only 保護）
├── .agent_os/                 # [自動生成/任意設定] .env, models.json, jobs/, sessions/, chat_timelines/ 等
├── board/cards/<cardId>/      # [自動生成] モード B/C の永続カンバンカード
└── shared_boards/<boardId>.md # [自動生成] 全 Bot 共同編集の共有テキストボード
```

> **VFS Path ACL 保護境界**: Bot Home を作業対象とする Task Phase では、`WORKSPACE.md`, `SOUL.md`, `AGENTS.md`, `MEMORY.md`, `journal`, `skills`, `shared/skills`, `profiles`, `board`（`artifacts/` 除く）, `shared_boards`, `services/mcp_hub` が `readOnlySubpaths` で保護されます。さらに他ペルソナの `MEMORY.md`・`journal`（および Mode C サブペルソナから見た代表ペルソナの `/workspace/MEMORY.md`・`/workspace/journal`）は `deniedSubpaths` により読取・書込ともに遮断されます。

> **予約語について**: サブペルソナ ID（`profiles/<persona_id>/`）は `^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}$` を満たす必要があり、`default`, `shared`, `mode_a`, `system`, `human`, `board`, `group`, `all` は予約語のため使用できません。

### 6.3 最低ファイルでのスタート方法

#### 方法 A: 最小 0 ファイルから Bootstrap 誕生モードで始める

空の `.jj` リポジトリだけを作り、対話で代表 Bot（`default`）の `SOUL.md` を生成して始める方法です。

```powershell
# 1. Bot Home 用の空 jj リポジトリを作成
mkdir my-bot
cd my-bot
jj git init

# 2. --bot-home を明示指定して起動（SOUL.md 不在のため Bootstrap 誕生モードで起動）
# CLI の場合:
..\build\acp_cli_client.exe --bot-home .
# Web ワークベンチの場合:
..\build\acp_kanban_app.exe --bot-home .
```

※ 初回はまだ `SOUL.md` も `profile.yaml` もないため自動検出されません。`--bot-home .` を明示指定して起動してください。`SOUL.md` が作成された次回以降は引数なしで自動検出されます。

#### 方法 B: 最小 1 ファイル（`SOUL.md`）を置いて自動検出で即スタートする（最短・おすすめ）

`SOUL.md` を 1 つだけ作成しておくと、Bootstrap をスキップし、次回から引数なしの自動検出ですぐに Bot モード（Mode B / C）として起動できます。

```powershell
# 1. Bot Home 用の jj リポジトリを作成
mkdir my-bot
cd my-bot
jj git init

# 2. 最小の SOUL.md を作成（これ 1 ファイルだけで Bot Home として自動検出される）
@"
# Default Bot

あなたは開発チームを統括する親切で的確なアシスタントです。
日本語で簡潔かつ正確に回答してください。
"@ | Set-Content -Encoding UTF8 SOUL.md

# 3. 引数なしで起動（Bot Home が自動検出され Bot モード［mode_b］で起動）
..\build\acp_cli_client.exe
# または Web ワークベンチ:
..\build\acp_kanban_app.exe
```

別の開発リポジトリに対してこの Bot に作業させたい場合は、`--cwd` で対象リポジトリを指定します（Mode C）：

```powershell
# Bot Home ディレクトリ内から別リポジトリを対象に起動（--bot-home 省略可・自動検出）
..\build\acp_cli_client.exe --cwd E:\path\to\your_project_jj_repo

# 別の場所から明示指定して起動
build\acp_cli_client.exe --bot-home E:\path\to\my-bot --cwd E:\path\to\your_project_jj_repo
```

### 6.4 `profile.yaml` の書き方（任意）

ペルソナごとに使うモデルや推論強度・表示名を変えたい場合は、`profile.yaml` を配置します（キーは `snake_case` / `camelCase` どちらも認識されます。また `profile.yaml` → `AGENTS.md` の YAML Frontmatter → `SOUL.md` の YAML Frontmatter の順で First-Win 解決されます）。

```yaml
display_name: "Reviewer Bot"
icon: "🔍"                                   # 1〜4 文字の絵文字/記号、preset:<name>、または 64 KiB 以下の画像 Data URI
preferred_model: "openrouter/openai/gpt-4o-mini"
fallback_model: "local-ollama/gemma4:12b"
preferred_reasoning_effort: "medium"         # off | minimal | low | medium | high | xhigh | max | default
temperature: 0.2                             # 0.0 〜 2.0
```

※ `profile.yaml` を省略した場合は起動時 `--model` またはシステム既定モデルが使用されます。

### 6.5 サブペルソナを追加してマルチペルソナ化する

代表 Bot（`default`）に加えて、`implementer` や `reviewer` などの専門ペルソナを追加すると、グループチャットでの協働やカンバンでの職務分掌レビュー（実装者と別ペルソナによるレビュー）が利用できます。

- **Web ワークベンチから追加（簡単・即時反映）**: `acp_kanban_app.exe` のプロファイル管理 UI からフォーム入力で作成・編集・削除できます（保存と同時に実行中セッションへホットリロードされます）。
- **ファイルを手動作成して追加**: `<bot_home>/profiles/<persona_id>/` ディレクトリを作り、最小限 `SOUL.md`（必要に応じて `profile.yaml` / `AGENTS.md`）を配置します。

```powershell
# 例: reviewer ペルソナを追加
mkdir profiles\reviewer
@"
# Reviewer

あなたは厳格なコードレビュアーです。変更点のリスク・エッジケース・テスト不足を指摘してください。
"@ | Set-Content -Encoding UTF8 profiles\reviewer\SOUL.md
```

追加後は CLI で `/personas` により一覧・実効モデルを確認でき、`/use @reviewer` で 1:1 対話、`/use group` で全ペルソナ参加のグループチャットへ切り替えられます（詳細は [docs/ref_cli.md](./ref_cli.md) および [docs/ref_app.md](./ref_app.md) を参照）。

---

## 7. 監査ログ・出力退避・永続ファイル一覧

| パス | 内容 |
| :--- | :--- |
| `<cwd>/.agent_os/logs/<sessionId>/syscalls.jsonl` | 全システムコールのプロセス帰属・引数要約・承認判定・`jjOpId`・所要時間の監査ログ |
| `<cwd>/.agent_os/logs/<sessionId>/llm_io.jsonl` | LLM 呼び出しのトークン数・キャッシュヒット率・推論強度・ページング／Swap 統計・コスト・TTFT |
| `<cwd>/.agent_os/io_spill/<sessionId>/` | `IoPayloadCapper`（既定 200 行 / 16,384 bytes）超過時の全文退避ファイル |
| `<cwd>/.agent_os/swap/<sessionId>/` | Dirty Page Swap の退避ファイル（秘密マスク済み全文） |
| `<botHome>/.agent_os/jobs/` | 永続バックグラウンド内省ジョブキュー |
| `<botHome>/shared_boards/<boardId>.md` | 共有テキストボード（複数 Markdown 保存・全 Bot 共同編集、VFS Read-Only 保護） |
| `<botHome>/board/cards/<cardId>/card.md` | モード B/C の永続カンバンカード（`artifacts/` 以外は VFS Read-Only 保護） |
| `<cwd>/.agent_os/kanban/cards/<cardId>.json` | モード A の永続カンバンカード |
| `<root>/.agent_os/chat_timelines/` | シングル／グループチャットの永続タイムライン履歴（JSONL） |
| `<root>/.agent_os/media/<encodedContextId>/<sha256>.<ext>` | コンテキスト単位の EXIF 除去済み画像 Blob（コンテキストあたり最大 `100 MiB` / `50 枚`、`chat:group` は複数ペルソナ間でゼロコピー共有） |
| `<root>/.agent_os/sessions/` | 再起動またぎ永続 Suspend / Resume セッションスナップショット（JSONL） |
