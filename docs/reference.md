# リファレンス・共通設定ガイド (Reference)

FM Agent OS に同梱される 3 つのツールの使い分け、環境セットアップ、および全ツール共通の設定ファイル（`.env` / `models.json` / `exec_policy.json` / 外部スキル）について説明します。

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

計 7 プロバイダ（`local-ollama`, `ollama-cloud`, `openrouter`, `openai`, `gemini`, `nous-portal`, `openai-compat`）に対応しています。

1. **Local Ollama**
   - 未指定時の既定 URL は `http://localhost:11434`（リポジトリ内の [mise.toml](../mise.toml) では開発環境向け既定値 `OLLAMA_HOST` を設定）。起動時 `--ollama-url` で上書き可能です。
   - `/v1` サフィックスや `0.0.0.0` / `[::]` は自動正規化され、ネイティブ `/api/chat` へ接続します。
2. **外部 / 互換 LLM プロバイダ・Web 検索 API キー（任意）**
   - 利用するプロバイダのキーだけをプロセス環境変数または `.agent_os/.env` に設定します（未設定プロバイダは自動無効化）。
   ```dotenv
   OPENROUTER_API_KEY=<your_openrouter_api_key>
   OLLAMA_API_KEY=<your_ollama_cloud_api_key>
   OPENAI_API_KEY=<your_openai_api_key>
   GEMINI_API_KEY=<your_gemini_api_key>          # または GOOGLE_API_KEY
   NOUS_API_KEY=<your_nous_portal_api_key>
   OPENAI_COMPAT_BASE_URL=http://127.0.0.1:8080/v1
   OPENAI_COMPAT_API_KEY=<optional_compat_api_key>

   # Gemini 明示的 Context Caching 制御（任意）
   GEMINI_EXPLICIT_CACHE=true                    # 既定 true（false/0/off/no で無効化）
   GEMINI_EXPLICIT_CACHE_TTL_SECONDS=300         # 既定 300 秒（範囲 60..3600）
   ```
   - `OLLAMA_API_KEY` は Ollama Cloud と `sys_web_search`（`https://ollama.com/api/web_search`）で共用されます。`sys_web_fetch` は API キー不要です。
   - 読込優先順: **1. プロセス環境変数 → 2. `<sessionCwd>/.agent_os/.env`（隔離ワークスペース `<targetRepoRoot>/.agent_os/ws/<wsName>` 実行時は親 `<targetRepoRoot>/.agent_os/.env` も探索） → 3. `<botHome>/.agent_os/.env`（モード B/C 時） → 4. `<Directory.current>/.agent_os/.env`**。
   - **注意（`--cwd <別repo>` 指定時）**: 子プロセス `agent_os_daemon.exe` は `<target_repo>` を作業ディレクトリとして起動されるため、別リポジトリを対象とする場合は親プロセスの環境変数または `<target_repo>/.agent_os/.env` にキーを配置してください。
   - 登録された秘密値は `SecretRedactor` により監査ログ・出力上で `<REDACTED>` に自動マスクされ、`sys_exec` 子プロセスおよび MCP サーバー環境から除去されます。

### 3.2 モデル一覧と `.agent_os/models.json`（任意）

起動時に有効プロバイダからチャット対応モデル一覧を並列取得してキャッシュします。プロバイダごとの有効化・自動取得抑止・許可リスト・`baseUrl`・最大同時リクエスト数（`maxConcurrentRequests`：既定はローカル/互換 `1`・クラウド `4`）を制御する場合は `.agent_os/models.json` を配置します。

読込優先順: `<sessionCwd>/.agent_os/models.json`（隔離ワークスペース実行時は親 `<targetRepoRoot>/.agent_os/models.json` も探索） → `<botHome>/.agent_os/models.json` → `<Directory.current>/.agent_os/models.json`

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
- `autoFetch: false`: 起動時 API 呼び出しを抑止し、`models` リストのみ許可（リスト外は `EINVAL` 拒否）。
- 既定モデル（`local-ollama/gemma4:12b`）が無効またはリスト外になった場合はエラー停止するため、`--model <provider>/<model>` の明示指定が必要です。
- モデル指定形式の例: `local-ollama/gemma4:12b`, `openrouter/openai/gpt-4o-mini`, `ollama-cloud/gpt-oss:120b`, `openai/gpt-4o-mini`, `gemini/gemini-2.5-flash`, `nous-portal/Hermes-3-Llama-3.1-70B`, `openai-compat/<model>`。

### 3.3 外部 `SKILL.md` と 5 階層スキル探索（任意）

- **モード A（`--bot-home` 未指定）**: `1. --skills-dir`（指定順） → `2. 環境変数 AGENT_OS_SKILLS_DIR`（Windows は `;` 区切り） → `3. <cwd>/.agent_os/skills` の優先順で `<skill>/SKILL.md` を Read-Only `/skills` にマウント。
- **モード B / C（`--bot-home` 指定）**: ペルソナ固有 → 共有（`<botHome>/shared/skills`） → プロジェクト（`<cwd>/.agents/skills` / `<cwd>/.agent_os/skills`） → `--skills-dir` → `AGENT_OS_SKILLS_DIR` の 5 階層 First-Win 探索を適用。
- `required_capabilities` を省略した一般的な既存 `SKILL.md` も権限昇格ゼロでそのまま利用できます。

### 3.4 `.agent_os/exec_policy.json`（任意）

ビルトイン既定（`dart test` / `dart analyze` / `dart format --output=none`）に加え、承認なしで直接実行できるコマンドや Ring 3 サブプロセスの承認オプトインを設定できます。

読込優先順: `<sessionCwd>/.agent_os/exec_policy.json` → `<Directory.current>/.agent_os/exec_policy.json` → ビルトイン既定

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

- 構文不正や未知キーを含む場合は **Fail-Closed** で警告出力のうえ既定へフォールバックします。
- シェル実行ファイル（`cmd`, `powershell`, `pwsh`, `sh`, `bash`, `wsl` 等）・生 `git`/`jj`・ネットワークコマンド・メタ文字・`/workspace` 外や保護パス指定は共通ハードガードにより設定でも上書きできず無条件拒否されます。

---

## 4. 3 つの運用モード

| モード | 起動フラグ | 特徴 |
| :--- | :--- | :--- |
| **モード A（単体エージェント）** | `--cwd <jj_repo>`（`--bot-home` 未指定） | 従来の単体コーディングエージェントとして動作。カンバンは `<cwd>/.agent_os/kanban/` に保存。 |
| **モード B（代表 Bot）** | `--bot-home <bot_home_jj_repo> [--cwd <target_jj_repo>]` | Bot ホームの人格・記憶・スキル・永続カンバンを統括。`SOUL.md` 不在時は自動で Bootstrap 誕生モード起動。 |
| **モード C（サブ Bot）** | `--bot-home <bot_home_jj_repo> --persona <id> --cwd <target_jj_repo>` | `<bot_home>/profiles/<id>` 配下の特化ペルソナ（レビュアー等）として起動。 |

---

## 5. 監査ログ・出力退避・永続ファイル一覧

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
| `<root>/.agent_os/sessions/` | 再起動またぎ永続 Suspend / Resume セッションスナップショット（JSONL） |
