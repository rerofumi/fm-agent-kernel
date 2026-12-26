# 20. 利用場面・アプリケーション要求（20_app_requirement.md）

- **プラン**: `docs/plan_20261226_ring1_mcp_hub/`
- **関連文書**: [10_claim.md](./10_claim.md) / [30_requirement.md](./30_requirement.md)
- **基準ソース版**: Git `HEAD` `092e7fd`
- **ステータス注記**: [10_claim.md](./10_claim.md) §4 の利用者判断事項 `B-1`〜`B-6` は全件確定済み（未決事項 0 件）であり、本書の全利用場面・範囲は確定仕様である。

---

## 1. 利用場面と代表シナリオ

### 利用場面 ①：オンデマンド遅延接続（Lazy Spawn / Connect）とアイドル自動回収による省資源 MCP 運用（`stdio` ＋ `Streamable HTTP`）

- **誰が**: 複数のローカル `stdio` MCP サーバーおよびリモート `Streamable HTTP` MCP サーバーを登録して `agent_os_daemon` を常駐運用する開発者・運用者（`--profile full` / `--profile coding` または `--enable-service mcp_hub` 構成）。
- **事前状態**: `mcp_hub` サービスがマウントされており、リポジトリ設定（`.agent_os/services/mcp_hub/servers.json`）・Bot Home 設定（`services/mcp_hub/servers.json`）・起動時 `--mcp-server`・ACP `session/new` `mcpServers` のいずれか（または複合）で複数台の `stdio` / `http` MCP サーバーが定義されている。
- **代表操作**:
  1. 新規セッション（`session/new`）を複数ペルソナ・複数カンバンカード向けに作成し、MCP を使わない通常ターンを実行する。
  2. あるターンでエージェントが特定の `stdio` サーバー（例: `docs_mcp`）または `Streamable HTTP` サーバー（例: `api_mcp`）のツール検索・詳細取得・実行を要求する。
  3. そのまま一定時間（アイドル回収 TTL）対象サーバーを使用しない状態が経過する。
  4. その後、再び対象サーバーのツールを呼び出すか、デーモンを終了（`dispose()`）する。
- **成功時の結果**:
  - セッション作成（`session/new`）時点では `stdio` 子プロセスも HTTP セッションも **1 つも起動・接続されない**（起動遅延ゼロ、他サーバーの設定不備や一時的疎通不可が通常セッション作成を道連れにしない）。
  - 対象サーバーが実際に必要になった瞬間にだけ、ブローカ単位で **1 接続** が確立され（並行初回要求は単一接続へ合流）、複数セッションから安全に共有利用される：
    - **`stdio`**: 既存の `StdioMcpTransport`（`runInShell: false`、環境変数サニタイズ、Win32 Job Object 隔離）で遅延起動する。
    - **`Streamable HTTP`**: 新設の `StreamableHttpMcpTransport` が SSRF 防御検査を通過したエンドポイントへ `POST`（`Accept: application/json, text/event-stream`）で `initialize` → `notifications/initialized` を実行し、JSON 単一応答および SSE ストリーム応答の双方を処理し、`MCP-Protocol-Version` および応答された `Mcp-Session-Id` ヘッダを後続リクエストへ自動付与する。
  - アイドル TTL 経過後および `dispose()` 時は、`stdio` は `stdin.close()` → タイムアウト時 `TerminateJobObject` で残留プロセス 0 件で終了し、`Streamable HTTP` は `Mcp-Session-Id` がある場合に `HTTP DELETE` を送出してセッションをクリーン終了する。次回利用時は透過的に再起動・再接続される。

### 利用場面 ②：Progressive Disclosure（段階的開示）による多数ツールからの絞り込み検索・詳細確認・承認付き実行

- **誰が**: ローカル／中規模 LLM（例: `gemma4:12b`）またはクラウド LLM で動作する Ring 2 `LeadAgent`。
- **事前状態**: 合計 50 個以上のツールを提供する複数 MCP サーバーが `mcp_hub` に登録されており、`LeadAgent` に `'svc:mcp_hub'` スコープ権限が付与されている。
- **代表操作**:
  1. `LeadAgent` が Segment 0 の `[Available System Services]` 索引（1 行）から `mcp_hub` を把握し、`sys_service_describe(service: "mcp_hub")` でコマンド一覧を確認する。
  2. `sys_service_call(service: "mcp_hub", command: "search_tools", args: {"query": "issue", "limit": 10})` で候補ツールを軽量一覧（サーバー名・ツール名・短い要約のみ、`inputSchema` 非展開）で絞り込む。
  3. 候補の中から必要な 1 ツールを選び、`sys_service_call(service: "mcp_hub", command: "describe_tool", args: {"server": "github", "tool": "create_issue"})` で当該 1 ツールだけの `inputSchema` を取得する。
  4. `sys_service_call(service: "mcp_hub", command: "call_tool", args: {"server": "github", "tool": "create_issue", "arguments": {...}})` を呼び出す。
- **成功時の結果**:
  - コアから旧 `sys_mcp_list_tools` / `sys_mcp_call` が完全撤去されているため Segment 0 に旧 MCP スキーマも外部 MCP 個別スキーマも一切存在せず（`mcp_hub` の 1 行索引のみ）、セッション実行中の Segment 0 書き換え（KV Prefix キャッシュ破壊）も発生しない。
  - `search_tools` は軽量メタデータのみを返すため、50〜100 ツール登録時でも Segment 2 の巨大ダンプ・切り捨てが起きない。`describe_tool` で必要ツールの `inputSchema` だけをピンポイント取得できる。
  - `call_tool` は Ring 0 `SyscallGate` の承認ゲート（既定 `RingDecision.askUser`、承認署名 `'svc:mcp_hub:call_tool:<server>:<tool>'` 隔離）と構造化監査（`serviceId: 'mcp_hub'`, `serviceCommand: 'call_tool'`）を通過し、呼び出し元クオータを 1 回だけ消費して実行される。

### 利用場面 ③：ペルソナ別サーバー ACL・宣言設定の VFS 保護・外部出力検疫（Tool Poisoning / Prompt Injection / SSRF 防御）

- **誰が**: Bot Mode（`--bot-home`）で役割の異なる複数ペルソナ（例: `researcher`, `devops`, `default`）を運用する利用者。
- **事前状態**: Bot Home の `services/mcp_hub/servers.json`（VFS Read-Only 保護）またはリポジトリの `.agent_os/services/mcp_hub/servers.json` に、`researcher` には `docs_mcp` のみ許可、`devops` には `docs_mcp` と `github_mcp` を許可と定義されている。
- **代表操作**:
  1. `researcher` ペルソナが `search_tools` / `describe_tool` / `call_tool` を呼び出し、`docs_mcp` および未許可の `github_mcp` へアクセスを試みる。
  2. ペルソナが `sys_write_file` / `sys_edit_block` で `<bot_home>/services/mcp_hub/servers.json` の改ざんを試みる。
  3. 外部 MCP サーバーが巨大な応答テキスト、秘密情報（`env[].value` / `headers[].value`）、またはプロンプトインジェクション的な指示文を含む応答／ツール説明文を返す。また `Streamable HTTP` サーバー定義にループバック／プライベート IP・メタデータ IP 等の不正 URL が指定される。
- **成功時の結果**:
  - `researcher` の `search_tools` 結果には許可サーバー（`docs_mcp`）のみが現れ、`github_mcp` に対する `describe_tool` / `call_tool` は子プロセス起動・HTTP 送信の前に Fail-Closed（`EPERM: MCP_SERVER_ACCESS_DENIED`）で拒否される。
  - Bot Home の `services/mcp_hub/` への直接ファイル書込は `botHomeReadOnlySubpaths` により `EPERM` で拒否される。Ring 3 子プロセス・`chat:group` / `conference:*` グループ議論セッション・`consult:*` 相談セッション・Bootstrap / Retrospective Phase からは `mcp_hub` コマンドが公開されず実行も Fail-Closed で遮断される。
  - 外部 MCP の応答および説明文は、① `SecretRedactor` による `env[].value` / `headers[].value` 秘密マスク、② `IoPayloadCapper` によるサイズ上限キャップ＆スピル退避、③ 非信頼外部データであることを示す明示的な境界タグ付け・構造化メタデータ付与および制御文字サニタイズが行われて返却される。
  - 不正なプライベート／メタデータ IP 向けの `Streamable HTTP` 接続は SSRF 防御により接続前に Fail-Closed 拒否される。

### 利用場面 ④：運用者による MCP サーバー状態確認・手動切断／再読込（RPC / CLI `/mcp`）と非マウント構成（`--profile core` / `--disable-service mcp_hub`）での Fail-Closed

- **誰が**: CLI または ACP クライアントから `agent_os_daemon` を運用する利用者。
- **事前状態**: `mcp_hub` マウント構成（既定の `--profile full` および `--profile coding`、または `--enable-service mcp_hub`）と、非マウント構成（`--profile core` または `--disable-service mcp_hub`）の双方。
- **代表操作**:
  1. `mcp_hub` マウント時、`_fm_agent_os/mcp_hub/*` RPC・`_fm_agent_os/status`（`serviceStatus.mcp_hub`）・CLI `/mcp` コマンドから登録済みサーバー一覧・トランスポート種別・接続状態・アイドル経過・ツール件数を確認し、サーバーの手動切断・カタログ再読込を行う。
  2. ACP クライアントが `initialize` を送信し、`agentCapabilities.mcpCapabilities` を確認したうえで `session/new` に `stdio` および `type: "http"` の `mcpServers` を渡す。
  3. `mcp_hub` 非マウント構成（`--profile core` または `--disable-service mcp_hub`）で `_fm_agent_os/mcp_hub/*` RPC や `sys_service_call(service: "mcp_hub", ...)` を呼び出す。また `acp_cli_client context inspect`（ゼロ HTTP）で `full` / `coding` / `core` の `mountedServices` と Segment 0 推定トークンを確認する。
- **成功時の結果**:
  - マウント時は `initialize` 応答に `agentCapabilities.mcpCapabilities: { "http": true, "sse": false }` が含まれ、`session/new` で `stdio` / `http` の双方が受理される。管理 RPC・`serviceStatus.mcp_hub`・CLI `/mcp` で登録サーバーの状態（`env[].value` / `headers[].value` は必ず `***REDACTED***` マスク）と統計が確認でき、手動切断・再読込が安全に動作する。
  - 非マウント時は `_fm_agent_os/mcp_hub/*` RPC が JSON-RPC `-32601 Method not found`、`sys_service_call(service: "mcp_hub", ...)` が未マウントエラーで Fail-Closed 拒否され、`context inspect` の `mountedServices` に `'mcp_hub'` が含まれず Segment 0 増分は `0` となる（旧 `sys_mcp_list_tools` / `sys_mcp_call` もコアから撤去済みのため露出しない）。

---

## 2. 現行動作と変更後の対比

| 観点 | 現行（基準版 `092e7fd`） | 変更後（本プラン完了時点） |
| :--- | :--- | :--- |
| パッケージ数 | 12 パッケージ（Ring 1: 5 サービス） | **13 パッケージ**（`packages/agent_mcp_hub` 新設、Ring 1: 6 サービス） |
| Ring 0 (`packages/agent_kernel/`) | 変更なし | **差分 0 行（一切変更なし）** |
| コア固定 syscall 数 | 45（`kAcpSyscallCatalog`: 44） | **43（`kAcpSyscallCatalog`: 42）**（`sys_mcp_list_tools` / `sys_mcp_call` をコアから完全撤去し `mcp_hub` へ一本化） |
| 対応トランスポート | `stdio` のみ（`http` は `UNSUPPORTED_MCP_TRANSPORT` 拒否、`mcpCapabilities` 未宣言） | **`stdio` ＋ `Streamable HTTP`**（JSON / SSE、`MCP-Protocol-Version` / `Mcp-Session-Id`、`HTTP DELETE`、SSRF 防御、`mcpCapabilities: { "http": true, "sse": false }`） |
| MCP 接続・共有・回収 | セッションごとに `session/new` で全サーバーを Eager 起動（重複起動・回収なし） | **ブローカ単位でオンデマンド Lazy Spawn / Connect・複数セッション安全共有・Clock DI アイドル自動回収** |
| LLM 向けツール探索・実行 | `sys_mcp_list_tools`（全ツール `inputSchema` 一括ダンプ）＋ `sys_mcp_call` | **`discoverable` 段階的開示（`search_tools`［軽量要約検索］→ `describe_tool`［単一ツール詳細］→ `call_tool`［承認付き実行］）** |
| ペルソナ別・サーバー別 ACL | なし（全 Ring 2 に `mcp:session` 一律付与） | **ペルソナ別サーバー ACL（許可／拒否・承認ポリシー）＋ Ring 3 / 議論 / 相談 / Bootstrap 遮断** |
| 設定ソース | CLI `--mcp-server` ＋ ACP `session/new` `mcpServers` のみ | **宣言的設定ファイル（`.agent_os/services/mcp_hub/servers.json` / Bot Home `services/mcp_hub/servers.json`［VFS Read-Only 保護］）＋ 既存 `--mcp-server` / `session/new` 統合** |
| 出力・説明文検疫 | `SecretRedactor` ＋ `IoPayloadCapper`（`content` のみ） | **上記に加え、`headers[].value` 秘密マスク・非信頼外部出力の境界タグ付け・ツール説明文サニタイズ・構造化検疫メタデータ付与** |
| 管理 RPC・CLI・Status | なし | **`_fm_agent_os/mcp_hub/*` RPC ＋ `serviceStatus.mcp_hub` ＋ CLI `/mcp` ＋ EventBus `mcp_hub.*`** |
| 起動プロファイル・許可 ID | 5 サービス（`full` 5, `coding` 3, `core` 0） | **6 サービス（`full` 6, `coding` 4［`mcp_hub` 含む］, `core` 0、`--enable/disable-service mcp_hub` 対応、Workbench `_allowedServiceIds` 6 種化）** |

---

## 3. 対象環境・範囲・省くもの

- **対象環境**: Windows 11 (64-bit) / Dart SDK `3.14.1` / `jj` / 3 AOT `.exe`（`build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`）。
- **今回の範囲（In Scope）**:
  - `packages/agent_mcp_hub`（`serviceId: 'mcp_hub'`）新設と `McpHubSystemService`（最小権限 `ServiceHostCore` + `ServiceHostWorkspace`、単一 `ServiceManifest` 宣言）。
  - コア（`agent_drivers` / `agent_runtime` / `agent_acp`）からの `sys_mcp_list_tools` / `sys_mcp_call` 完全撤去（コア **43 syscall** / `kAcpSyscallCatalog` **42** 記述子化、Ring 0 `packages/agent_kernel/` 差分 0 行）。
  - `stdio` ＋ `Streamable HTTP` 両トランスポート対応（`McpServerSpec` の `agent_wire` 拡張、`StreamableHttpMcpTransport` 新設、JSON / SSE・`MCP-Protocol-Version` / `Mcp-Session-Id`・`HTTP DELETE`・`headers[].value` 秘密マスク・SSRF 防御・ACP `mcpCapabilities: { "http": true, "sse": false }`・`session/new` `type: "http"` 受理）。
  - オンデマンド Lazy Spawn / Connect、複数セッション安全共有、`notifications/tools/list_changed` 追従、クラッシュ後自動復旧、Clock DI アイドル自動回収、終了時 0 残留保証。
  - `discoverable` コマンド群（`search_tools`, `describe_tool`, `call_tool` 等）による Progressive Disclosure、Ring 0 承認ゲート（`'svc:mcp_hub:call_tool:<server>:<tool>'` 隔離）、構造化監査・Quota 単一消費。
  - 宣言的設定ファイル（`.agent_os/services/mcp_hub/servers.json` / Bot Home `services/mcp_hub/servers.json`［VFS Read-Only 保護］）＋ 既存 `--mcp-server` / `session/new` `mcpServers` 統合、ペルソナ別サーバー ACL、Ring 3 / 議論 / 相談 / Bootstrap 遮断。
  - 外部 MCP 出力・ツール説明文の検疫（`env[].value` / `headers[].value` 秘密マスク、`IoPayloadCapper` 出力上限＆スピル退避、非信頼データ境界タグ付け・説明文サニタイズ）。
  - Plane 2 管理 RPC（`_fm_agent_os/mcp_hub/*`）・`serviceStatus.mcp_hub`・EventBus `mcp_hub.*`・CLI `/mcp` コマンド・起動プロファイル（`core` 0 / `coding` 4 / `full` 6）・Pure-Wire `KanbanCliRunner._allowedServiceIds` 6 種化。
  - `E3-1`〜`E3-7` の 13 パッケージ拡張・3 `.exe` 再ビルド＆SDK 除外クリーン `PATH` 検証・As-Built 5 文書同期。
- **省くもの（Out of Scope / 後続移管）**:
  - MCP Resources (`resources/*`)・Prompts (`prompts/*`)・Sampling (`sampling/*`) プロトコル拡張、および非推奨の旧 HTTP+SSE（`sse: true`）トランスポート。
  - Pure-Wire Web Workbench への MCP 専用管理 UI パネル新設（後続移管）。
  - 外部サードパーティ製 MCP サーバー（GitHub / Playwright 等）の実ネットワーク接続試験、実 LLM 主観評価、非 Windows OS 検証。
  - 別 `.exe` 分割・稼働中サービスのホットマウント／アンマウント。
