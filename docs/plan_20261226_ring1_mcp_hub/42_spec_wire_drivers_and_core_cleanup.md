# 42. 詳細設計 — Wire・Streamable HTTP ドライバ・SSRF 防御・コア 43 Syscall 純化

- **親文書**: [40_specification.md](./40_specification.md)
- **対応 REQ**: `REQ-02`, `REQ-06`, `REQ-08`（一部）
- **定義する設計項目**: `[D-2801]`〜`[D-2805]`
- **技術前提**: [docs/cheatsheet/mcp_and_supervisor_signals.md](../cheatsheet/mcp_and_supervisor_signals.md) §1.1〜§1.5

---

## D-2801: `McpServerSpec` / `McpHttpHeader` / `parseWireMcpServerSpec` の `Streamable HTTP` 拡張と秘密マスク

- **対応 REQ**: `REQ-02` (AC1), `REQ-05` (AC1)
- **対象ファイル**:
  - `packages/agent_wire/lib/src/mcp_server_spec.dart`
  - `packages/agent_wire/lib/src/command_splitter.dart`
  - `packages/agent_wire/lib/agent_wire.dart`
  - `packages/agent_wire/test/secret_redactor_and_wire_utils_test.dart`

### 1. データモデルと契約

1. **`McpHttpHeader` 新設**（ACP v1 `HttpHeader[]` 準拠、`typedef WireMcpHttpHeader = McpHttpHeader` を併設）:
   - フィールド: `final String name;`, `final String value;`
   - `factory McpHttpHeader.fromJson(Map<String, dynamic> json)` / `Map<String, dynamic> toJson()`
2. **`McpServerSpec` 拡張**（既存の `stdio` 呼び出し箇所とソース互換を維持）:
   - フィールド構成:
     - `final String name;`
     - `final String transportType;`（既定 `'stdio'`、許容値 `'stdio'` / `'http'`）
     - `final String command;`（既定 `''` — `stdio` 時は非空必須、`http` 時は `''` 許容）
     - `final List<String> args;`（既定 `const <String>[]`）
     - `final List<McpEnvVar> env;`（既定 `const <McpEnvVar>[]`）
     - `final String? cwd;`
     - `final String? url;`（`http` 時は非空 `http://` / `https://` 必須）
     - `final List<McpHttpHeader> headers;`（既定 `const <McpHttpHeader>[]`）
     - `final bool allowPrivateNetwork;`（既定 `false` — `[D-2803]` のプライベート LAN オプトイン）
     - `final int? idleTimeoutSeconds;`（任意 — サーバー別アイドル回収 TTL 上書き、`[D-2807]`）
   - 便利ゲッタ: `bool get isHttp => transportType.trim().toLowerCase() == 'http';`、`bool get isStdio => transportType.trim().toLowerCase() == 'stdio';`
   - 名前付きファクトリ `McpServerSpec.http({required String name, required String url, List<McpHttpHeader> headers = const [], bool allowPrivateNetwork = false, int? idleTimeoutSeconds})` を追加し、`command: ''`, `transportType: 'http'` を設定する。
   - **Ring 0 非影響の確認**: `packages/agent_kernel/lib/src/mcp_contract.dart` は `export 'package:agent_wire/agent_wire.dart' show McpEnvVar, McpServerSpec;` のみであり、既存引数（`required name`, `command` を optional default `''` 化しても既存名前付き呼び出し `McpServerSpec(name: ..., command: ...)` は 100% 互換）を壊さないため **`packages/agent_kernel/` は 0 行変更**。
3. **シリアライズと秘密マスク**:
   - `toWireJson()`:
     - `isHttp`: `{'type': 'http', 'name': name, 'url': url, if (headers.isNotEmpty) 'headers': headers.map((h) => h.toJson()).toList()}`
     - `isStdio`: 従来通り `{'type': 'stdio', 'name': name, 'command': command, 'args': args, if (env.isNotEmpty) 'env': ..., if (cwd != null) 'cwd': cwd}`
   - `toJson({bool redactEnvValues = true})`:
     - `redactEnvValues == true`（既定）のとき、`env[].value` **および `headers[].value` の双方**を `SecretRedactor.redactedToken`（`'***REDACTED***'`）でマスクする。
   - `registerSecrets(SecretRedactor redactor)`:
     - すべての `env[].value` および `headers[].value` を `redactor.registerSecret(...)` へ一括登録するヘルパを提供する。
4. **`parseWireMcpServerSpec` 拡張**（`packages/agent_wire/lib/src/command_splitter.dart`）:
   - JSON 形式で `type == 'http'` を受理：`url`（非空文字列）を必須とし、任意 `headers`（`[{name, value}]` 配列、`value` は `redactor?.registerSecret(val)` 登録）、任意 `allowPrivateNetwork`（`bool`）、任意 `idleTimeoutSeconds`（正の整数）をパースする。
   - `type == 'sse'` 等の未対応トランスポートは `FormatException('Unsupported MCP transport type "$rawType".')` で Fail-Closed 拒否する。
   - 従来の `name=command [args...]` 短縮記法は `stdio` として 100% 互換維持。

### 2. 失敗時の振る舞い
- `type: "http"` で `url` 欠落・空文字、または `headers` が配列でない・要素に `name` / 文字列 `value` が欠落している場合は `FormatException` を送出し、部分登録を行わない。

### 3. 確認手順（`REQ-02` AC1, `REQ-05` AC1）
- `packages/agent_wire/test/secret_redactor_and_wire_utils_test.dart` に以下を追加し `dart test` 実行（`E1`）：
  - `McpServerSpec.http` の `fromJson` / `toWireJson` / `toJson(redactEnvValues: true)` で `headers[].value` が `***REDACTED***` へマスクされること。
  - `parseWireMcpServerSpec` が `type: "http"` JSON を正しくパースし `headers[].value` を `SecretRedactor` へ登録すること、`type: "sse"` および `url` 欠落を `FormatException` で拒否すること。

---

## D-2802: `StreamableHttpMcpTransport`（JSON / WHATWG SSE・セッション管理・`HTTP DELETE`・キャンセル）

- **対応 REQ**: `REQ-02` (AC2a〜2d)
- **対象ファイル**:
  - `packages/agent_drivers/lib/src/mcp/mcp_sse_decoder.dart`（新規）
  - `packages/agent_drivers/lib/src/mcp/streamable_http_mcp_transport.dart`（新規）
  - `packages/agent_drivers/lib/agent_drivers.dart`
  - `packages/agent_drivers/test/streamable_http_mcp_transport_test.dart`（新規）

### 1. WHATWG 準拠 SSE デコーダ（`McpSseDecoder`）
- cheatsheet §1.5 A の知見に基づき、既存 `LlmSseDecoder`（1 行 1 JSON 前提）とは独立した純 Dart デコーダ `McpSseDecoder` を新設する。
- 仕様：
  - UTF-8（`allowMalformed: true`）＋ `LineSplitter` でストリームを行分割。
  - 空行（`line.isEmpty`）で蓄積した `data:` 行群を `\n` で連結し、`McpSseEvent(event: ..., id: ..., data: ...)` を `yield` してバッファをリセットする。
  - `:` で始まるコメント行（keep-alive 等）は無視する。
  - `data:` / `event:` / `id:` のコロン直後の先頭スペース 1 文字のみを WHATWG 規約に従い除去する。
  - ストリーム終端時に未フラッシュの `data:` バッファがあれば最後に 1 件 `yield` する。
  - **累積バイト上限**: 1 HTTP レスポンスあたりの読み取りバイト上限（既定 `4 * 1024 * 1024` = 4 MiB、コンストラクタ注入可）を超過した場合はストリーム購読を即時中断し `McpTransportException(code: SyscallErrorCode.efbig, reason: 'MCP_HTTP_RESPONSE_TOO_LARGE', recoverable: false)` を送出する。

### 2. `StreamableHttpMcpTransport implements McpTransport` のプロトコル実装
- **コンストラクタ**:
  - `required McpServerSpec spec`（`spec.isHttp` 必須）
  - `SecretRedactor? redactor`（生成時に `spec.registerSecrets(redactor)` を即時実行）
  - `McpHttpSsrfPolicy? ssrfPolicy`（既定 `const McpHttpSsrfPolicy()`、`[D-2803]`）
  - `DnsLookupCallback? dnsLookup`（テスト用 DI）
  - `HttpClient Function()? httpClientFactory`（テスト用 DI。本番は `dart:io` `HttpClient`）
  - `int maxResponseBytes = 4 * 1024 * 1024`
- **リクエスト送信（`sendRequest`）**:
  1. クローズ済みなら `McpTransportException(code: eio, reason: 'MCP_SERVER_DISCONNECTED')`。`cancelToken?.isCancelled == true` なら `ecancelled: CANCELLED`。
  2. 接続先 URL を `[D-2803]` の `McpHttpSsrfPolicy.resolveAndValidate(spec.url!, allowPrivateNetwork: spec.allowPrivateNetwork)` で検証し、ピン留め IP 向け `HttpClient`（`findProxy = (_) => 'DIRECT'`、TCP は `pinnedAddress` へ直結、HTTPS は `SecureSocket.secure(raw, host: uri.host)` で SNI/X.509 検証維持）を準備する。
  3. 順次採番 ID（`++_nextId`）の JSON-RPC 2.0 Request を `POST` 送信する：
     - 必須ヘッダ:
       - `Content-Type: application/json; charset=utf-8`
       - `Accept: application/json, text/event-stream`
       - `spec.headers` の全カスタムヘッダ（ただし `Content-Type` / `Accept` / `Mcp-Session-Id` / `MCP-Protocol-Version` はプロトコル整合のためシステム側制御を優先）
       - `_negotiatedProtocolVersion != null` のとき `MCP-Protocol-Version: $_negotiatedProtocolVersion`
       - `_sessionId != null` のとき `Mcp-Session-Id: $_sessionId`
     - **リダイレクト厳禁**: `req.followRedirects = false` を必ず設定する。
  4. 応答ステータス判定（**すべての非 `200` 応答で `await res.drain<void>()` を必ず実行し keep-alive ソケットリークを防ぐ** — cheatsheet §1.5 C）：
     - `301/302/303/307/308`: `await res.drain<void>()` → `McpTransportException(code: eacces, reason: 'SSRF_BLOCKED_REDIRECT', recoverable: false)`。
     - `404`: `await res.drain<void>()` → `_sessionId = null; _negotiatedProtocolVersion = null;` → `McpTransportException(code: eio, reason: 'MCP_SESSION_EXPIRED', recoverable: true)`（上位ブローカ `[D-2807]` が 1 回再 `initialize` を試行する契機）。
     - `401/403`: `await res.drain<void>()` → `McpTransportException(code: eacces, reason: 'MCP_HTTP_UNAUTHORIZED', recoverable: false)`。
     - その他非 `2xx`: `await res.drain<void>()` → `McpTransportException(code: eio, reason: 'MCP_HTTP_STATUS_ERROR', message: redactor.redactString('HTTP ${res.statusCode} ...'))`。
  5. `200 OK` のヘッダおよび本文解析：
     - `res.headers.value('mcp-session-id')` が非空なら `_sessionId` を更新する。
     - `Content-Type` が `application/json` 系: 本文を上限付きで読み取り JSON デコードし、JSON-RPC `error` なら `McpTransportException(code: eprovider, reason: 'MCP_JSONRPC_ERROR', jsonRpcCode: ...)`、`result` マップを返却。
     - `Content-Type` が `text/event-stream` 系: `McpSseDecoder` でイベントを順次処理。`id` を持たない JSON-RPC Notification は `_notificationController.add(...)` へ配信し、送信した `requestId` と一致する `id` を持つ JSON-RPC Response を受信した時点で `result`（または `error` 例外）を確定してストリーム購読を終了する。応答前に SSE ストリームが EOF した場合は `McpTransportException(code: eio, reason: 'MCP_SSE_PREMATURE_EOF', recoverable: true)`。
     - **既存 `McpTransport` IF 非破壊でのプロトコル版保持**: `method == 'initialize'` の応答 `result['protocolVersion']` が文字列であれば `_negotiatedProtocolVersion` に自動保存する（cheatsheet §1.5 A）。
- **通知送信（`sendNotification`）**:
  - `POST` で `id` 無し JSON-RPC Notification を送信（`MCP-Protocol-Version` / `Mcp-Session-Id` 付与、`followRedirects = false`）。
  - `202 Accepted` / `200 OK` / `204 No Content` を正常受理し、必ず `await res.drain<void>()` を実行する。`404` 時は `MCP_SESSION_EXPIRED`。
- **タイムアウト・キャンセル**:
  - `timeout` 超過または `cancelToken.onCancel` 発火時は進行中 HTTP 要求／SSE 購読を即時中断（`req.abort()` / `sub.cancel()`）し、接続が有効なら best-effort で別 `POST` の `notifications/cancelled` を送出してから `etimedout: MCP_REQUEST_TIMEOUT` または `ecancelled: CANCELLED` を送出する。
- **セッション終了（`close()`）**:
  - 冪等。`_sessionId != null` の場合は `HTTP DELETE`（`Mcp-Session-Id` および `MCP-Protocol-Version` 付与、`followRedirects = false`、タイムアウト 3 秒、`await res.drain<void>()`）を送出する。`200` / `202` / `204` / `404` / `405 Method Not Allowed` や通信エラーは安全に無視してクローズを完了し、`HttpClient.close(force: true)` と `_notificationController.close()` を必ず実行する。

### 3. 確認手順（`REQ-02` AC2a〜2d）
- `packages/agent_drivers/test/streamable_http_mcp_transport_test.dart` にてローカル `HttpServer`（`127.0.0.1:0`）に対して以下を自動検証（`E1`）：
  - `initialize` → `notifications/initialized`（`202`）→ `tools/list`（JSON 2 ページ）→ `tools/call`（SSE: keep-alive コメント＋先行 `notifications/progress`＋複数行 pretty-printed JSON 応答、`isError: false` / `isError: true`）の全往復。
  - `MCP-Protocol-Version` と `Mcp-Session-Id` が後続リクエスト・`DELETE` へ自動付与されること。
  - `404` 時に `MCP_SESSION_EXPIRED` が送出され `_sessionId` がクリアされること。
  - `close()` で `HTTP DELETE` が送出され、`405` 応答時も例外なくクローズ完了すること。
  - `headers[].value`（例: `Bearer secret-token-xyz`）がエラー応答・例外メッセージに一切露出しないこと。
  - タイムアウトおよび `CancellationToken` キャンセルが SSE 応答途中で即時中断されること。

---

## D-2803: MCP HTTP 向け 4 層 SSRF 防御・DNS ピン留めポリシー（`McpHttpSsrfPolicy`）

- **対応 REQ**: `REQ-02` (AC2e)
- **対象ファイル**:
  - `packages/agent_drivers/lib/src/mcp/mcp_http_ssrf_policy.dart`（新規）
  - `packages/agent_drivers/lib/src/common/ip_address_guard.dart`（再利用・必要に応じループバック／プライベート判定静的ヘルパ追加のみ、既存 `isPublicGlobalAddress` の挙動は 100% 不変）

### 1. 4 層 SSRF 防御規則（cheatsheet §1.5 B 準拠）
1. **第 1 層（絶対禁止ターゲット — いかなる設定でも無条件ブロック）**:
   - スキームが `http` / `https` 以外（`file:`, `ftp:`, `gopher:` 等）→ `eacces: DISALLOWED_URL_SCHEME`。
   - ホスト空、または `uri.userInfo.isNotEmpty` → `einval: INVALID_URL` / `eacces: DISALLOWED_URL_USERINFO`。
   - IPv6 ゾーン識別子（`%` を含むホスト）→ `eacces: SSRF_BLOCKED_HOST`。
   - **クラウドメタデータ／リンクローカル**: `169.254.0.0/16`（`169.254.169.254` 等）、`fe80::/10`、`fec0::/10`。
   - **未指定・マルチキャスト・予約**: `0.0.0.0/8`、`::`、`224.0.0.0/4` 以降、`ff00::/8`、および IPv4-mapped（`::ffff:0:0/96` 等）・NAT64・6to4 等の埋め込み IPv4 が上記に該当する場合（`IpAddressGuard` のバイト展開ロジックを再利用）。
2. **第 2 層（リダイレクト禁止）**:
   - `followRedirects = false` と `findProxy = (_) => 'DIRECT'` を強制。`3xx` 応答はすべて `eacces: SSRF_BLOCKED_REDIRECT` で即時遮断。
3. **第 3 層（DNS ピン留め接続とローカル許可階層化）**:
   - 解決された全 IP を検査したうえで、検証済み `pinnedAddress` へ `HttpClient.connectionFactory` で直結し DNS Rebinding（TOCTOU）を防ぐ。
   - **公開グローバル IP**（`IpAddressGuard.isPublicGlobalAddress(addr) == true`）: 許可。
   - **ループバック**（`127.0.0.0/8`, `::1`, `localhost`）: 利用者／管理者が明示設定した MCP URL かつ **解決された全 IP がループバックのみ** の場合に許可（ローカル MCP サーバーおよびローカル `HttpServer` モック検証用）。ループバックと非ループバック（例: `169.254.169.254`）が混在する場合は拒否。
   - **プライベート LAN**（`10.0.0.0/8`, `172.16.0.0/12`, `192.168.0.0/16`, `fc00::/7`, `100.64.0.0/10`）: 既定では `eacces: SSRF_BLOCKED_ADDRESS` で拒否。サーバー設定で明示的に `allowPrivateNetwork: true` が指定された場合のみ許可（ただし第 1 層のメタデータ／リンクローカル絶対禁止は常に優先し絶対に解除しない）。
   - **本番 CLI に SSRF 緩和フラグを追加しない**（`E3-5` 厳守）。
4. **第 4 層（資格情報保護＋レスポンスサイズ上限）**:
   - `headers[].value` は `SecretRedactor` へ登録、レスポンスは 4 MiB 上限で強制打切り。

### 2. 確認手順（`REQ-02` AC2e）
- `packages/agent_drivers/test/streamable_http_mcp_transport_test.dart` にて以下を自動検証（`E1`）：
  - `http://169.254.169.254/latest/meta-data/`、`http://[::ffff:169.254.169.254]/`、`file:///etc/passwd`、`http://user:pass@127.0.0.1:8080/mcp` が `allowPrivateNetwork: true` でも確実に拒否されること。
  - `http://10.0.0.5/mcp` / `http://192.168.1.10/mcp` が既定（`allowPrivateNetwork: false`）で拒否され、`allowPrivateNetwork: true` 時のみ DNS モック経由で許可されること。
  - `302 Location: http://169.254.169.254/...` を返すローカル `HttpServer` に対して自動追従せず `SSRF_BLOCKED_REDIRECT` で遮断されること。

---

## D-2804: `StdioMcpClient` のトランスポート汎用化と旧 `McpServerManager` / `buildMcp*` 撤去

- **対応 REQ**: `REQ-01` (AC4), `REQ-02` (AC2), `REQ-06` (AC1, AC2)
- **対象ファイル**:
  - `packages/agent_drivers/lib/src/mcp/stdio_mcp_client.dart`
  - `packages/agent_drivers/test/dirty_swap_and_mcp_drivers_test.dart`

### 1. 変更内容
1. **`StdioMcpClient` のトランスポート汎用化**:
   - コンストラクタで `spec.registerSecrets(this.redactor)` を呼び出し、`spec.env` だけでなく `spec.headers` の値も接続前に `SecretRedactor` へ登録する。
   - ファクトリ `StdioMcpClient.http({required McpServerSpec spec, SecretRedactor? redactor, McpHttpSsrfPolicy? ssrfPolicy, DnsLookupCallback? dnsLookup, HttpClient Function()? httpClientFactory})` を追加し、`StreamableHttpMcpTransport` を生成して注入する。
   - `StdioMcpClient.fromSpec(...)` ファクトリ（`spec.isHttp` → `http`、`spec.isStdio` → `stdio`、その他 → `McpTransportException(einval, 'UNSUPPORTED_MCP_TRANSPORT')`）を提供する。
   - `connect()` / `listTools()` / `callTool()` / `refreshTools()` / `notifications/tools/list_changed` 処理は `StdioMcpTransport` / `StreamableHttpMcpTransport` の双方で共通利用する。
   - `callTool` / `listTools` で `McpTransportException(reason: 'MCP_SESSION_EXPIRED')` が発生した場合は `_initialized = false` にリセットして呼び出し元（`McpHubBroker` `[D-2807]`）へ `SyscallError(code: eio, reason: 'MCP_SESSION_EXPIRED', recoverable: true)` を伝播する。
   - `StdioMcpTransport` の `runInShell: false`、環境変数サニタイズ、Win32 Job Object 隔離、`stderr` リングバッファ、終了時 `stdin.close()` → 1500ms 後 `TerminateJobObject` はそのまま維持する。
2. **旧コア直結コードの撤去**:
   - `McpServerManager`、`buildMcpListToolsToolSchema`、`buildMcpCallToolSchema`、`buildMcpToolSchemas`、`buildMcpSyscallDefinitions` を `stdio_mcp_client.dart` から完全撤去する（ライフサイクル・検索・実行はすべて Ring 1 `packages/agent_mcp_hub` へ一本化）。

### 2. 確認手順
- `packages/agent_drivers/test/dirty_swap_and_mcp_drivers_test.dart` の旧 `McpServerManager` / `buildMcp*` テストを `StdioMcpClient.stdio` / `StdioMcpClient.http` の直接テストへ更新し通過を確認（`E1`）。

---

## D-2805: コアからの `sys_mcp_list_tools` / `sys_mcp_call` 完全撤去（43 Syscall 化）と Ring 0 差分 0 行維持

- **対応 REQ**: `REQ-06` (AC1〜AC4), `REQ-08` (AC1)
- **対象ファイル（機械検索全数棚卸し済み）**:
  - **実装（7 ファイル）**:
    1. `packages/agent_runtime/lib/src/syscalls/syscall_catalog.dart`：`sys_mcp_list_tools` / `sys_mcp_call` エントリおよび `_staticMcpSchemas` / `hasMcpManager` 引数を撤去 → **`SyscallCatalog.coreEntries.length == 43`**。
    2. `packages/agent_acp/lib/src/acp_syscall_catalog.dart`：`sys_mcp_list_tools` / `sys_mcp_call` 記述子を撤去 → **`kAcpSyscallCatalog.length == 42`**。
    3. `packages/agent_runtime/lib/src/prompts/agent_prompts.dart`：L66-67 の `sys_mcp_list_tools` / `sys_mcp_call` 箇条書きを撤去し、L80 のグループチャットポリシー文言の ``(`sys_mcp_call`)`` を汎用表現（`external MCP tool calls` 等）へ更新。
    4. `packages/agent_runtime/lib/src/bootstrap/bootstrap_config.dart`：`mcpServerManager` フィールド撤去（`mcpServers` は `session/new` からの受け渡しキャリアとして維持）。
    5. `packages/agent_runtime/lib/src/bootstrap/bootstrap_driver_wiring.dart`：`mcpServerManager` 生成・保持撤去。
    6. `packages/agent_runtime/lib/src/kernel_bootstrap.dart`：`mcpServerManager`, `connectMcpServers`, `buildMcpSyscallDefinitions`, `renderDynamicContextSummary` 撤去。`config.mcpServers` の `env`/`headers` 秘密登録（`spec.registerSecrets(redactor)`）と `initialMcpServers` フィールドは維持する（`ServiceSessionCompilationContext(sessionMcpServers: ...)` の実組立は `packages/agent_acp/lib/src/server/acp_bootstrap_wiring.dart` で行う、`[D-2813]`）。
    7. `packages/agent_acp/lib/src/server/acp_bootstrap_wiring.dart`（`ServiceSessionCompilationContext(sessionMcpServers: ...)` 組立）、`packages/agent_acp/lib/src/server/session_lifecycle_rpc_handlers.dart`（`connectMcpServers` 呼び出し撤去・`sessionMcpSpecs` のみ受け渡し）、`packages/agent_acp/lib/src/server/session_prompt_rpc_handlers.dart`（`renderDynamicContextSummary()` 呼び出し撤去）、`packages/agent_kanban/lib/src/runner/task_bound_turn_runner.dart`（`renderDynamicContextSummary()` 呼び出し撤去）。
  - **既存テスト追従（10 ファイル）**:
    1. `packages/agent_runtime/test/syscall_catalog_and_access_guard_test.dart`（`sys_mcp_*` 期待撤去・43 確認）
    2. `packages/agent_runtime/test/agent_prompts_test.dart`（`sys_mcp_list_tools` / `sys_mcp_call` アサーション撤去）
    3. `packages/agent_runtime/test/kernel_bootstrap_and_model_policy_test.dart`（`mcpManager` アサーション撤去）
    4. `packages/agent_acp/test/acp_rpc_router_and_syscall_catalog_test.dart`（`coreEntries` `45 -> 43`、`kAcpSyscallCatalog` `44 -> 42`）
    5. `packages/agent_acp/test/acp_stage3_team_and_cli_test.dart`（旧 `sys_mcp_call` テストを `mcp_hub` テストへ移行・追従）
    6. `packages/agent_acp/test/multi_service_coexistence_test.dart`（`coreEntries` `45 -> 43`）
    7. `packages/agent_acp/test/conference_service_integration_test.dart`（`coreEntries` `45 -> 43`）
    8. `packages/agent_acp/test/four_config_matrix_test.dart`（`coreEntries` `45 -> 43`、`kAcpSyscallCatalog` `44 -> 42`）
    9. `packages/agent_acp/test/growth_service_integration_test.dart`（`kAcpSyscallCatalog` `44 -> 42`）
    10. `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（`sys_mcp_call` 参照箇所更新）

### 2. Ring 0 (`packages/agent_kernel/`) 差分 0 行の根拠
- `packages/agent_kernel/lib/src/mcp_contract.dart`（`McpToolDescriptor`, `McpCallOutcome` および `agent_wire` 再エクスポート）と `packages/agent_kernel/lib/src/capability.dart`（`CapRight.mcpCall`）は Ring 0 に残置する。`packages/agent_kernel/` 内に `sys_mcp_list_tools` / `sys_mcp_call` への参照は 0 件であり、`McpHubSystemService` は既存 Ring 0 `SyscallGate` の `'svc:mcp_hub'` スコープおよび `CapRight.read` / `CapRight.mcpCall` をそのまま利用するため、**`git diff 092e7fd -- packages/agent_kernel/` は 0 行を維持**する。

### 3. 失敗時・非マウント時の振る舞い
- `--profile core` または `--disable-service mcp_hub` で `mcp_hub` が非マウントの場合、Segment 0 に MCP 関連ツール・サービス索引は一切露出せず、`sys_mcp_list_tools` / `sys_mcp_call` は未知 syscall として Ring 0 `SyscallGate` が `ENOSYS` / `EINVAL` で Fail-Closed 拒否し、`sys_service_call(service: 'mcp_hub', ...)` も未マウントエラーで Fail-Closed 拒否する。

### 4. 確認手順（`REQ-06` AC1〜AC4）
1. `dart test` で `SyscallCatalog.coreEntries.length == 43`、`kAcpSyscallCatalog.length == 42`、および `--profile core` での `sys_mcp_list_tools` / `sys_mcp_call` / `sys_service_call(service: 'mcp_hub', ...)` Fail-Closed 拒否を検証（`E1`）。
2. `git diff 092e7fd -- packages/agent_kernel/` の出力が空であることを確認（`E1`, `E3`）。
3. `git grep -n "sys_mcp_list_tools\|sys_mcp_call" -- packages/` が `lib/`・`bin/` で 0 件であることを確認（`E3`）。
