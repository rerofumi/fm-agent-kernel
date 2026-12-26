# Cheatsheet Links — 外部一次資料・出典台帳

すべての URL は公式一次資料の正規 URL である（`2026-11-19`〜`2026-12-15` 分は最終到達先 HTTP `200 OK` 実確認済み、`2026-12-26` 追加の §10 はネットワーク隔離サンドボックス環境のため各公式 `llms.txt`・公式ドキュメント索引にて正規 URL を確認済み）。ローカル実測のみの項目には架空 URL を付与せず、各トピック本文にコマンドと観測結果を記録している。

## 1. Dart SDK・Pub Workspaces・Windows FFI

| 出典 URL | 出典種別 | 確認日 | 関連ローカル資料 | 参照理由 |
| --- | --- | :---: | --- | --- |
| https://dart.dev/tools/pub/workspaces | 公式ドキュメント | `2026-11-19` | [env_and_dart_windows.md](./env_and_dart_windows.md) | Pub Workspaces の最小 SDK バージョン（`^3.6.0`）および `workspace:` / `resolution: workspace` 記法の確認 |
| https://dart.dev/tools/dart-compile | 公式ドキュメント | `2026-11-19` | [env_and_dart_windows.md](./env_and_dart_windows.md) | Windows での `dart compile exe` の単一バイナリ生成仕様・Build Hooks / `dart:mirrors` 制約の確認 |
| https://pub.dev/packages/win32 | 公式パッケージ仕様 | `2026-11-19` | [env_and_dart_windows.md](./env_and_dart_windows.md) | `package:win32` の対応 Dart SDK 要件および Win32 Job Object API バインディング有無の確認 |
| https://pub.dev/packages/ffi | 公式パッケージ仕様 | `2026-11-19` | [env_and_dart_windows.md](./env_and_dart_windows.md) | `calloc` / ネイティブ構造体メモリ確保・解放（`package:ffi`）の確認 |
| https://learn.microsoft.com/en-us/windows/win32/procthread/job-objects | OS 公式仕様 | `2026-11-19` | [env_and_dart_windows.md](./env_and_dart_windows.md) | Windows Job Object の親子プロセス継承・Nested Jobs 仕様の確認 |
| https://learn.microsoft.com/en-us/windows/win32/api/winnt/ns-winnt-jobobject_extended_limit_information | OS 公式仕様 | `2026-11-19` | [env_and_dart_windows.md](./env_and_dart_windows.md) | `JOBOBJECT_EXTENDED_LIMIT_INFORMATION` 構造体と `JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE` (`0x2000`) の定義確認 |
| https://learn.microsoft.com/en-us/windows/win32/api/jobapi2/nf-jobapi2-assignprocesstojobobject | OS 公式仕様 | `2026-11-19` | [env_and_dart_windows.md](./env_and_dart_windows.md) | `AssignProcessToJobObject` に必要なプロセスハンドルアクセス権（`PROCESS_SET_QUOTA \| PROCESS_TERMINATE`）と解除不可制約の確認 |

## 2. Jujutsu (`jj`)

| 出典 URL | 出典種別 | 確認日 | 関連ローカル資料 | 参照理由 |
| --- | --- | :---: | --- | --- |
| https://docs.jj-vcs.dev/latest/cli-reference/ | 公式ドキュメント | `2026-11-19` | [jujutsu_cli_046.md](./jujutsu_cli_046.md) | `jj` CLI サブコマンド・グローバルオプション（`--ignore-working-copy`, `--at-op`）の仕様照合 |
| https://docs.jj-vcs.dev/latest/templates/ | 公式ドキュメント | `2026-11-19` | [jujutsu_cli_046.md](./jujutsu_cli_046.md) | `-T` テンプレート言語の `Commit` / `Operation` メソッドおよび `json(...)` シリアライズ仕様の確認 |
| https://docs.jj-vcs.dev/latest/git-compatibility/ | 公式ドキュメント | `2026-11-19` | [jujutsu_cli_046.md](./jujutsu_cli_046.md) | `jj git init` における Colocated / Non-colocated ワークスペースの挙動差の確認 |

## 3. LLM プロバイダ（Ollama / Ollama Cloud / OpenRouter）

| 出典 URL | 出典種別 | 確認日 | 関連ローカル資料 | 参照理由 |
| --- | --- | :---: | --- | --- |
| https://docs.ollama.com/api/introduction | 公式ドキュメント | `2026-11-19` | [llm_providers_and_cache.md](./llm_providers_and_cache.md) | Ollama ネイティブ `/api/chat` のリクエスト・NDJSON ストリーム・`prompt_eval_count` / `prompt_eval_cached_count` 仕様の確認 |
| https://docs.ollama.com/cloud | 公式ドキュメント | `2026-11-19` | [llm_providers_and_cache.md](./llm_providers_and_cache.md) | Ollama Cloud エンドポイント（`https://ollama.com/api/chat`, `https://ollama.com/v1`）と `OLLAMA_API_KEY` Bearer 認証の確認 |
| https://docs.ollama.com/api/openai-compatibility | 公式ドキュメント | `2026-11-19` | [llm_providers_and_cache.md](./llm_providers_and_cache.md) | Ollama `/v1/chat/completions` の対応パラメータ（`tools`, `stream_options`）の確認 |
| https://docs.ollama.com/capabilities/tool-calling | 公式ドキュメント | `2026-11-19` | [llm_providers_and_cache.md](./llm_providers_and_cache.md) | Ollama における Tool Calling（ストリーミング併用・`role: "tool"` 応答形式）の確認 |
| https://openrouter.ai/docs/guides/best-practices/prompt-caching | 公式ドキュメント | `2026-11-28` | [llm_providers_and_cache.md](./llm_providers_and_cache.md) | OpenRouter の Prompt Caching、Provider Sticky Routing（`session_id` / `x-session-id`）、トップレベル・ブロック単位 `cache_control` 仕様の確認 |
| https://openrouter.ai/docs/cookbook/administration/usage-accounting | 公式ドキュメント | `2026-11-19` | [llm_providers_and_cache.md](./llm_providers_and_cache.md) | OpenRouter `usage` オブジェクト（`cached_tokens`, `cache_write_tokens`, `cache_discount`, `cost`）の自動返却仕様確認 |
| https://openrouter.ai/docs/guides/best-practices/reasoning-tokens | 公式ドキュメント | `2026-11-28` | [llm_providers_and_cache.md](./llm_providers_and_cache.md) | `reasoning_details`（`reasoning.text` / `reasoning.summary` / `reasoning.encrypted`、`signature` / `data`）の SSE 構造・保存要件とモデル切替時の扱い確認 |

## 4. ACP (Agent Client Protocol)

| 出典 URL | 出典種別 | 確認日 | 関連ローカル資料 | 参照理由 |
| --- | --- | :---: | --- | --- |
| https://agentclientprotocol.com/protocol/v1/overview | 公式プロトコル仕様 | `2026-11-19` | [acp_protocol.md](./acp_protocol.md) | ACP v1 の全体アーキテクチャ・JSON-RPC 2.0 over `stdio` 仕様の確認 |
| https://agentclientprotocol.com/protocol/v1/initialization | 公式プロトコル仕様 | `2026-11-19` | [acp_protocol.md](./acp_protocol.md) | `initialize` ハンドシェイクと `protocolVersion: 1`・Capabilities 交渉の確認 |
| https://agentclientprotocol.com/protocol/v1/session-setup | 公式プロトコル仕様 | `2026-11-19` | [acp_protocol.md](./acp_protocol.md) | `session/new` パラメータ（`cwd`, `mcpServers`）および `sessionId` 発行仕様の確認 |
| https://agentclientprotocol.com/protocol/v1/prompt-turn | 公式プロトコル仕様 | `2026-11-19` | [acp_protocol.md](./acp_protocol.md) | `session/prompt`, `session/update` ストリーム通知、`session/cancel`, `stopReason` の確認 |
| https://agentclientprotocol.com/protocol/v1/tool-calls | 公式プロトコル仕様 | `2026-11-19` | [acp_protocol.md](./acp_protocol.md) | `tool_call` / `tool_call_update`、`diff` コンテンツ、`session/request_permission` の入出力スキーマ確認 |
| https://agentclientprotocol.com/protocol/v1/session-config-options | 公式プロトコル仕様 | `2026-11-19` | [acp_protocol.md](./acp_protocol.md) | `session/set_config_option`（予約カテゴリ `model`, `mode` 等）による標準モデル切替方式の確認 |
| https://agentclientprotocol.com/protocol/v1/extensibility | 公式プロトコル仕様 | `2026-11-19` | [acp_protocol.md](./acp_protocol.md) | `_meta` 拡張オブジェクトと `_` プレフィックス独自メソッドの厳格な互換性規則の確認 |

## 5. Stage 2：Dart `Isolate`・コンテキスト窓メタデータ・Web Search / SSRF・`SKILL.md`

| 出典 URL | 出典種別 | 確認日 | 関連ローカル資料 | 参照理由 |
| --- | --- | :---: | --- | --- |
| https://api.dart.dev/dart-isolate/Isolate/spawn.html | 公式 API リファレンス | `2026-11-19` | [dart_isolate_and_context_paging.md](./dart_isolate_and_context_paging.md) | AOT (`dart compile exe`) で利用可能な `Isolate.spawn`、`onError` / `onExit`、`errorsAreFatal` 仕様の確認 |
| https://api.dart.dev/dart-isolate/TransferableTypedData-class.html | 公式 API リファレンス | `2026-11-19` | [dart_isolate_and_context_paging.md](./dart_isolate_and_context_paging.md) | Isolate 間での大容量バイト列の O(1) 所有権移転仕様の確認 |
| https://api.dart.dev/dart-async/ZoneSpecification-class.html | 公式 API リファレンス | `2026-11-19` | [dart_isolate_and_context_paging.md](./dart_isolate_and_context_paging.md) | `print` 捕捉用 `ZoneSpecification` と、新規生成 `Isolate` が独立 Root Zone を持つ仕様の確認 |
| https://docs.ollama.com/context-length | 公式ドキュメント | `2026-11-19` | [dart_isolate_and_context_paging.md](./dart_isolate_and_context_paging.md) | Ollama の VRAM 容量別既定コンテキスト長（4k / 32k / 256k）、`OLLAMA_CONTEXT_LENGTH`、実効窓確認方法の確認 |
| https://github.com/ollama/ollama/blob/main/docs/api.md | 公式 API 仕様 | `2026-11-19` | [dart_isolate_and_context_paging.md](./dart_isolate_and_context_paging.md) | Ollama `POST /api/show`（`model_info`, `parameters`）および `GET /api/ps`（`context_length`）のフィールド仕様確認 |
| https://openrouter.ai/docs/api/api-reference/models/list-all-models-and-their-properties | 公式 API 仕様 | `2026-11-19` | [dart_isolate_and_context_paging.md](./dart_isolate_and_context_paging.md) | OpenRouter `GET /api/v1/models` の `context_length` および `top_provider.max_completion_tokens` スキーマ確認 |
| https://openrouter.ai/docs/guides/overview/models | 公式ドキュメント | `2026-11-19` | [dart_isolate_and_context_paging.md](./dart_isolate_and_context_paging.md) | OpenRouter モデルカタログおよびコンテキスト上限の扱い確認 |
| https://docs.ollama.com/capabilities/web-search | 公式ドキュメント | `2026-11-19` | [web_research_ssrf_and_skills.md](./web_research_ssrf_and_skills.md) | Ollama 公式 `POST https://ollama.com/api/web_search` / `POST https://ollama.com/api/web_fetch` と `OLLAMA_API_KEY` Bearer 認証仕様の確認 |
| https://api-dashboard.search.brave.com/app/documentation/web-search/get-started | 公式ドキュメント | `2026-11-19` | [web_research_ssrf_and_skills.md](./web_research_ssrf_and_skills.md) | 代替候補 Brave Search API のエンドポイントと `X-Subscription-Token` 認証要件の確認 |
| https://docs.tavily.com/documentation/api-reference/endpoint/search | 公式 API 仕様 | `2026-11-19` | [web_research_ssrf_and_skills.md](./web_research_ssrf_and_skills.md) | 代替候補 Tavily Search API のエンドポイントと Bearer 認証要件の確認 |
| https://api.dart.dev/dart-io/HttpClient/connectionFactory.html | 公式 API リファレンス | `2026-11-19` | [web_research_ssrf_and_skills.md](./web_research_ssrf_and_skills.md) | `HttpClient.connectionFactory` による検証済み公開 IP ピン留め（DNS Rebinding 防止）仕様の確認 |
| https://api.dart.dev/dart-io/SecureSocket/secure.html | 公式 API リファレンス | `2026-11-19` | [web_research_ssrf_and_skills.md](./web_research_ssrf_and_skills.md) | 検証済み IP への生 TCP ソケット上で元ホスト名の TLS SNI・X.509 証明書検証を維持する `SecureSocket.secure` 仕様の確認 |
| https://pub.dev/packages/yaml | 公式パッケージ仕様 | `2026-11-19` | [web_research_ssrf_and_skills.md](./web_research_ssrf_and_skills.md) | `SKILL.md` フロントマター解析用 pure-Dart `package:yaml` の仕様確認 |
| https://pub.dev/packages/html | 公式パッケージ仕様 | `2026-11-19` | [web_research_ssrf_and_skills.md](./web_research_ssrf_and_skills.md) | HTML5 DOM 解析・ノイズ要素除去用 pure-Dart `package:html` の仕様確認 |
| https://pub.dev/packages/html2md | パッケージ仕様 | `2026-11-19` | [web_research_ssrf_and_skills.md](./web_research_ssrf_and_skills.md) | pure-Dart HTML→Markdown 変換ライブラリの仕様・オプション確認 |

## 6. Stage 3：Jujutsu (`jj`) 複数ワークスペース・競合解消・MCP (Model Context Protocol)

| 出典 URL | 出典種別 | 確認日 | 関連ローカル資料 | 参照理由 |
| --- | --- | :---: | --- | --- |
| https://docs.jj-vcs.dev/latest/working-copy/ | 公式ドキュメント | `2026-11-20` | [jj_workspace_merge_and_stacked.md](./jj_workspace_merge_and_stacked.md) | `jj workspace` の複数ワーキングコピー構造および `stale working copy` / `update-stale` 仕様の確認 |
| https://docs.jj-vcs.dev/latest/conflicts/ | 公式ドキュメント | `2026-11-20` | [jj_workspace_merge_and_stacked.md](./jj_workspace_merge_and_stacked.md) | First-Class Conflicts の木構造保持・コンフリクトマーカー形式・競合解消フロー仕様の確認 |
| https://modelcontextprotocol.io/specification/2025-11-25/basic/lifecycle | 公式プロトコル仕様 | `2026-11-20` | [mcp_and_supervisor_signals.md](./mcp_and_supervisor_signals.md) | MCP ハンドシェイク（`initialize` → `notifications/initialized`）・バージョン交渉・終了規則の確認 |
| https://modelcontextprotocol.io/specification/2025-11-25/basic/transports | 公式プロトコル仕様 | `2026-11-20` | [mcp_and_supervisor_signals.md](./mcp_and_supervisor_signals.md) | MCP `stdio`（UTF-8 NDJSON）および `Streamable HTTP`（`MCP-Protocol-Version` / `Mcp-Session-Id` / SSE）仕様の確認 |
| https://modelcontextprotocol.io/specification/2025-11-25/server/tools | 公式プロトコル仕様 | `2026-11-20` | [mcp_and_supervisor_signals.md](./mcp_and_supervisor_signals.md) | MCP `tools/list`（`cursor` ページネーション）および `tools/call`（`CallToolResult` / `isError`）スキーマの確認 |
| https://modelcontextprotocol.io/specification/2026-07-28/basic/versioning | 公式プロトコル仕様 | `2026-11-20` | [mcp_and_supervisor_signals.md](./mcp_and_supervisor_signals.md) | MCP Modern (`2026-07-28`) と Legacy (`2025-11-25` 以前) の Dual-era 互換性マトリクス確認 |
| https://modelcontextprotocol.io/specification/2026-07-28/basic/transports/stdio | 公式プロトコル仕様 | `2026-11-20` | [mcp_and_supervisor_signals.md](./mcp_and_supervisor_signals.md) | Windows での `stdio` MCP サーバー終了手順（`stdin` EOF + Win32 Job Objects / `TerminateProcess`）の確認 |

## 7. 新規 LLM プロバイダ（OpenAI / Google AI Studio / Nous Portal / llama.cpp / Strata）

| 出典 URL | 出典種別 | 確認日 | 関連ローカル資料 | 参照理由 |
| --- | --- | :---: | --- | --- |
| https://platform.openai.com/docs/api-reference/chat | 公式 API リファレンス | `2026-11-21` | [llm_providers_extended.md](./llm_providers_extended.md) | OpenAI `POST /v1/chat/completions`、`stream_options.include_usage`、`max_completion_tokens` 仕様の確認 |
| https://platform.openai.com/docs/api-reference/models | 公式 API リファレンス | `2026-11-21` | [llm_providers_extended.md](./llm_providers_extended.md) | OpenAI `GET /v1/models` のレスポンススキーマ（capability フィールドなし・非チャットモデル混在）の確認 |
| https://platform.openai.com/docs/guides/reasoning | 公式ドキュメント | `2026-11-21` | [llm_providers_extended.md](./llm_providers_extended.md) | Reasoning モデル（o1/o3/gpt-5 等）の `max_completion_tokens`, `temperature`, `reasoning_effort`, `developer` ロール制約の確認 |
| https://platform.openai.com/docs/guides/prompt-caching | 公式ドキュメント | `2026-11-21` | [llm_providers_extended.md](./llm_providers_extended.md) | OpenAI 自動 Prefix キャッシュと `usage.prompt_tokens_details.cached_tokens` の仕様確認 |
| https://ai.google.dev/api/generate-content | 公式 API リファレンス | `2026-11-21` | [llm_providers_extended.md](./llm_providers_extended.md) | Gemini ネイティブ REST `:streamGenerateContent?alt=sse`、`x-goog-api-key` ヘッダ、Tool Calling 仕様の確認 |
| https://ai.google.dev/api/models | 公式 API リファレンス | `2026-11-21` | [llm_providers_extended.md](./llm_providers_extended.md) | Gemini `GET /v1beta/models` の `inputTokenLimit`, `outputTokenLimit`, `supportedGenerationMethods` 仕様確認 |
| https://ai.google.dev/gemini-api/docs/openai | 公式ドキュメント | `2026-11-21` | [llm_providers_extended.md](./llm_providers_extended.md) | Gemini OpenAI 互換エンドポイント（`/v1beta/openai/`）、Bearer 認証、`extra_content` / `cached_tokens` 挙動の確認 |
| https://ai.google.dev/gemini-api/docs/thought-signatures | 公式ドキュメント | `2026-11-21` | [llm_providers_extended.md](./llm_providers_extended.md) | `thoughtSignature`（ネイティブ）および `extra_content.google.thought_signature`（OpenAI 互換）のマルチターン必須エコーバック要件の確認 |
| https://ai.google.dev/api/caching | 公式 API リファレンス | `2026-11-28` | [llm_providers_and_cache.md](./llm_providers_and_cache.md) | Gemini `v1beta/cachedContents` の REST API（`POST` 作成・`PATCH` TTL 延長・`DELETE` 削除、`x-goog-api-key` 認証、重複指定禁止制約）の確認 |
| https://ai.google.dev/gemini-api/docs/caching | 公式ドキュメント | `2026-11-28` | [llm_providers_extended.md](./llm_providers_extended.md), [llm_providers_and_cache.md](./llm_providers_and_cache.md) | Gemini 暗黙的・明示的コンテキストキャッシュと `usageMetadata.cachedContentTokenCount`・最小トークン閾値の確認 |
| https://portal.nousresearch.com/ | 公式ポータル | `2026-11-21` | [llm_providers_extended.md](./llm_providers_extended.md) | Nous Research Portal（API キー発行、`inference-api.nousresearch.com/v1` の起点）の確認 |
| https://github.com/ggml-org/llama.cpp/blob/master/tools/server/README.md | 公式ドキュメント | `2026-11-21` | [llm_providers_extended.md](./llm_providers_extended.md) | `llama-server` の `/v1/models` (`meta.n_ctx_train`)、`/props` (`default_generation_settings.n_ctx`)、`timings.cache_n` / `cached_tokens` 仕様の確認 |
| https://stratallm.org/ | 公式ドキュメント | `2026-11-21` | [llm_providers_extended.md](./llm_providers_extended.md) | Strata ローカル LLM サーバーの既定 URL（`http://127.0.0.1:8080/v1`）、OpenAI / Anthropic 互換エンドポイント、ダミー API キー接続の確認 |

## 8. LLM 推論強度制御（Reasoning Effort / Thinking）・ACP `thought_level`

| 出典 URL | 出典種別 | 確認日 | 関連ローカル資料 | 参照理由 |
| --- | --- | :---: | --- | --- |
| https://developers.openai.com/api/reference/resources/responses/methods/create.md | 公式 API リファレンス | `2026-12-01` | [llm_reasoning_effort.md](./llm_reasoning_effort.md) | OpenAI Responses API (`POST /v1/responses`) の `reasoning.effort` / `reasoning.summary` スキーマと値域の確認 |
| https://developers.openai.com/api/docs/guides/reasoning | 公式ドキュメント | `2026-12-01` | [llm_reasoning_effort.md](./llm_reasoning_effort.md) | OpenAI モデル世代別（`o1`/`o3`/`o4`/`gpt-5*`/`gpt-6*`）の対応 `effort` 値域・非対応値 400・非 reasoning モデル省略要件の確認 |
| https://developers.openai.com/api/docs/guides/latest-model/gpt-5.4.md | 公式ドキュメント | `2026-12-01` | [llm_reasoning_effort.md](./llm_reasoning_effort.md) | `gpt-5.4` / `gpt-5.4-pro` の推論強度対応値域（`none`〜`xhigh`、`pro` は `medium`〜`xhigh`）の確認 |
| https://developers.openai.com/api/reference/resources/chat/subresources/completions/methods/create.md | 公式 API リファレンス | `2026-12-01` | [llm_reasoning_effort.md](./llm_reasoning_effort.md) | OpenAI Chat Completions (`POST /v1/chat/completions`) トップレベル `reasoning_effort` スキーマの確認 |
| https://openrouter.ai/docs/guides/best-practices/reasoning-tokens | 公式ドキュメント | `2026-12-01` | [llm_reasoning_effort.md](./llm_reasoning_effort.md), [llm_providers_and_cache.md](./llm_providers_and_cache.md) | OpenRouter `reasoning`（`effort`, `enabled`, `max_tokens`, `exclude`）および `reasoning.mandatory: true` 制約の確認 |
| https://openrouter.ai/docs/api/api-reference/chat/create-a-chat-completion | 公式 API リファレンス | `2026-12-01` | [llm_reasoning_effort.md](./llm_reasoning_effort.md) | OpenRouter `POST /api/v1/chat/completions` の `reasoning` オブジェクトおよび `reasoning_effort` ショートハンドの確認 |
| https://openrouter.ai/docs/api_reference/parameters | 公式 API リファレンス | `2026-12-01` | [llm_reasoning_effort.md](./llm_reasoning_effort.md) | OpenRouter 推論制御パラメータの型・受理値域・無効化表現（`effort: "none"` / `enabled: false`）の確認 |
| https://aistudio.google.com/api-reference/generate-content/generate-content | 公式 API リファレンス | `2026-12-01` | [llm_reasoning_effort.md](./llm_reasoning_effort.md) | Gemini `v1beta` `generationConfig.thinkingConfig`（`thinkingLevel`, `includeThoughts`）の REST スキーマ確認 |
| https://aistudio.google.com/docs/thinking.md?generate-content=true | 公式ドキュメント | `2026-12-01` | [llm_reasoning_effort.md](./llm_reasoning_effort.md) | Gemini 3+ モデル別 `thinkingLevel` 対応値域・完全無効化不可・Gemini 2.5 以前への送信エラー仕様の確認 |
| https://aistudio.google.com/docs/models/gemini-3-pro-preview.md | 公式ドキュメント | `2026-12-01` | [llm_reasoning_effort.md](./llm_reasoning_effort.md) | `gemini-3-pro-preview` の `thinkingLevel` 対応値域（`low` / `high`）の確認 |
| https://aistudio.google.com/docs/models/gemini-3.1-pro-preview.md | 公式ドキュメント | `2026-12-01` | [llm_reasoning_effort.md](./llm_reasoning_effort.md) | `gemini-3.1-pro-preview` の `thinkingLevel` 対応値域（`low` / `medium` / `high`）の確認 |
| https://docs.ollama.com/capabilities/thinking | 公式ドキュメント | `2026-12-01` | [llm_reasoning_effort.md](./llm_reasoning_effort.md) | Ollama Thinking 機能（`think` パラメータ、`boolean` vs 文字列レベル対応モデル、`/api/show` メタデータ）の確認 |
| https://docs.ollama.com/api/chat | 公式 API リファレンス | `2026-12-01` | [llm_reasoning_effort.md](./llm_reasoning_effort.md) | Ollama `POST /api/chat` トップレベル `think: boolean \| string \| null` および非思考モデル 400 仕様の確認 |
| https://portal.nousresearch.com/api/openapi | 公式 OpenAPI 仕様 | `2026-12-01` | [llm_reasoning_effort.md](./llm_reasoning_effort.md) | Nous Portal 推論 API 上に `reasoning_effort` / `reasoning` パラメータが未定義であることの確認 |
| https://agentclientprotocol.com/protocol/v1/session-config-options | 公式プロトコル仕様 | `2026-12-01` | [llm_reasoning_effort.md](./llm_reasoning_effort.md), [acp_protocol.md](./acp_protocol.md) | ACP v1 `configOptions` の標準予約カテゴリ `thought_level` および `session/set_config_option` 全配列返却仕様の確認 |

## 9. LLM 画像入力（Vision Multimodal）・画像コンテナ仕様（PNG / JPEG / WebP / Exif）

| 出典 URL | 出典種別 | 確認日 | 関連ローカル資料 | 参照理由 |
| --- | --- | :---: | --- | --- |
| https://developers.openai.com/api/reference/resources/responses/methods/create.md | 公式 API リファレンス | `2026-12-15` | [llm_vision_multimodal.md](./llm_vision_multimodal.md) | OpenAI Responses API (`POST /v1/responses`) の `ResponseInputImage`（`type: "input_image"`, `image_url` 文字列型, `detail` スキーマ）および画像のみ `content` 配列仕様の確認 |
| https://developers.openai.com/api/docs/guides/images-vision.md | 公式ドキュメント | `2026-12-15` | [llm_vision_multimodal.md](./llm_vision_multimodal.md) | OpenAI Vision のモデル別リサイズ挙動（`gpt-5.5+`/`gpt-6*` での `auto`=`original` vs `high` 2,500 パッチ予算）、32px パッチ計算式および 512px タイル計算式（`85 + 170 * tiles`）の確認 |
| https://developers.openai.com/api/reference/resources/chat/subresources/completions/methods/create.md | 公式 API リファレンス | `2026-12-15` | [llm_vision_multimodal.md](./llm_vision_multimodal.md) | OpenAI Chat Completions (`POST /v1/chat/completions`) の `ChatCompletionContentPartImage`（`type: "image_url"`, `image_url: {url, detail}` オブジェクト構造）の確認 |
| https://openrouter.ai/docs/guides/overview/multimodal/image-understanding | 公式ドキュメント | `2026-12-15` | [llm_vision_multimodal.md](./llm_vision_multimodal.md) | OpenRouter 画像入力の Data URL 形式、対応 MIME（`image/png`, `image/jpeg`, `image/webp`, `image/gif`）、テキスト先・画像後の推奨配置順の確認 |
| https://openrouter.ai/docs/api/api-reference/chat/create-a-chat-completion | 公式 API リファレンス | `2026-12-15` | [llm_vision_multimodal.md](./llm_vision_multimodal.md) | OpenRouter `POST /api/v1/chat/completions` の `ChatContentImage` スキーマおよび `detail` 値域の確認 |
| https://openrouter.ai/docs/api/api-reference/models/list-all-models-and-their-properties | 公式 API 仕様 | `2026-12-15` | [llm_vision_multimodal.md](./llm_vision_multimodal.md) | OpenRouter `GET /api/v1/models` の `ModelArchitecture.input_modalities`（必須配列・`"image"` 値）仕様の確認 |
| https://aistudio.google.com/docs/image-understanding | 公式ドキュメント | `2026-12-15` | [llm_vision_multimodal.md](./llm_vision_multimodal.md) | Gemini 画像入力の 20MB インライン上限、トークン計算規則（`<=384px` 固定 258 tokens・`768x768` タイルあたり 258 tokens）および `media_resolution` 仕様の確認 |
| https://ai.google.dev/api/caching | 公式 API リファレンス | `2026-12-15` | [llm_vision_multimodal.md](./llm_vision_multimodal.md) | Gemini `v1beta` `Part` / `Blob` の Proto3 JSON 正規フィールド名（`inlineData: {mimeType, data}` 生 Base64）および `cachedContent` 併用仕様の確認 |
| https://docs.ollama.com/capabilities/vision | 公式ドキュメント | `2026-12-15` | [llm_vision_multimodal.md](./llm_vision_multimodal.md) | Ollama REST API の `images` 生 Base64 文字列配列要件（`data:` URI プレフィックス無し）の確認 |
| https://docs.ollama.com/api/chat | 公式 API リファレンス | `2026-12-15` | [llm_vision_multimodal.md](./llm_vision_multimodal.md) | Ollama `POST /api/chat` の `messages[].images`（`array<string>`）および `content` スキーマの確認 |
| https://docs.ollama.com/api/tags | 公式 API リファレンス | `2026-12-15` | [llm_vision_multimodal.md](./llm_vision_multimodal.md) | Ollama `GET /api/tags` レスポンススキーマの確認 |
| https://github.com/ollama/ollama/blob/main/docs/api.md | 公式 API 仕様 | `2026-12-15` | [llm_vision_multimodal.md](./llm_vision_multimodal.md) | Ollama `POST /api/show` レスポンスの `capabilities: ["completion", "vision"]` 配列仕様および `/api/chat` 画像入力例の確認 |
| https://github.com/ollama/ollama/blob/main/server/routes.go | 公式実装ソース | `2026-12-15` | [llm_vision_multimodal.md](./llm_vision_multimodal.md) | Ollama サーバーの WebP デコーダ登録、内部 768 tokens/image 計算、`/api/show` `publicCapabilities()`、および `/api/chat` 非 Vision ランナー失敗時の HTTP 500 挙動の確認 |
| https://www.w3.org/TR/png-3/ | 標準仕様 (W3C) | `2026-12-15` | [llm_vision_multimodal.md](./llm_vision_multimodal.md) | W3C PNG 3rd Edition のチャンク構造、`IHDR`、`eXIf`、`tEXt`/`zTXt`/`iTXt`（XMP 格納）、CRC-32 計算範囲、`IEND` 仕様の確認 |
| https://www.w3.org/Graphics/JPEG/itu-t81.pdf | 標準仕様 (ITU-T) | `2026-12-15` | [llm_vision_multimodal.md](./llm_vision_multimodal.md) | ITU-T T.81 (JPEG) のマーカー構造、`SOFn`（`0xC4` `DHT` / `0xC8` `JPG` / `0xCC` `DAC` 除外、height→width 順）、`APP1`/`COM`、`SOS` 以降エントロピー領域仕様の確認 |
| https://home.jeita.or.jp/tsc/std-pdf/CP3451C.pdf | 標準仕様 (JEITA/CIPA) | `2026-12-15` | [llm_vision_multimodal.md](./llm_vision_multimodal.md) | Exif 2.3 (JEITA CP-3451C / CIPA DC-008) の `"Exif\0\0"` + TIFF ヘッダ（`II`/`MM`, `0x002A`）、0th IFD `Orientation` (`0x0112`, `SHORT` `1..8`, 左詰めインライン値) 仕様の確認 |
| https://www.rfc-editor.org/rfc/rfc9649.html | 標準仕様 (IETF RFC) | `2026-12-15` | [llm_vision_multimodal.md](./llm_vision_multimodal.md) | RFC 9649 (WebP) の RIFF ファイルサイズ定義、奇数チャンク 1B `0x00` パディング、`VP8L` (`0x2F`)、`VP8X` フラグビットマスク（`ANIM=0x02`, `XMP=0x04`, `EXIF=0x08`）、`EXIF`/`XMP ` チャンク仕様の確認 |
| https://www.rfc-editor.org/rfc/rfc6386.html | 標準仕様 (IETF RFC) | `2026-12-15` | [llm_vision_multimodal.md](./llm_vision_multimodal.md) | RFC 6386 (VP8 Bitstream) §9.1 の Keyframe タグ、スタートコード `9D 01 2A`、14-bit 幅・高さ（`& 0x3FFF`）仕様の確認 |

## 10. LLM Decisions / System One API（Ollama / Gemini / OpenAI / OpenRouter / TypeSafe / Clef / vLLM / LiteLLM）

| 出典 URL | 出典種別 | 確認日 | 関連ローカル資料 | 参照理由 |
| --- | --- | :---: | --- | --- |
| https://docs.ollama.com/capabilities/decision | 公式ドキュメント | `2026-12-26` | [llm_decisions_api.md](./llm_decisions_api.md) | Ollama Decision モデル機能ガイド（`d3` / `d1` / `d1-omni` / `clef` / `nimble` / `tev1`、対応バージョン `v0.35.0+` / `v0.40.11+`、CLI `--ask`）の確認 |
| https://docs.ollama.com/api/systemone | 公式 API リファレンス | `2026-12-26` | [llm_decisions_api.md](./llm_decisions_api.md) | Ollama `POST /v1/systemone` のリクエスト（`state`, `images` 生 Base64 配列, `questions` Map 最大 64 問・64 KiB/32 MiB/Cloud 画像 4 MiB 上限）およびレスポンス（`answers`, `usage`）仕様の確認 |
| https://aistudio.google.com/docs/decisions-api.md | 公式ドキュメント | `2026-12-26` | [llm_decisions_api.md](./llm_decisions_api.md) | Google Gemini Decisions API (`POST https://generativelanguage.googleapis.com/v1beta/decisions`) の `gemini-decision-1` / `gemini-decision-2`、`input` (`inline_data`)、`questions` Map（最大 1,000 問、`choice`/`score` 2..255 `criteria`）、`answers` / `usage` スキーマの確認 |
| https://developers.openai.com/api/docs/guides/decisions.md | 公式ドキュメント | `2026-12-26` | [llm_decisions_api.md](./llm_decisions_api.md) | OpenAI Decisions API ガイド（`gpt-6-luna`、`predicate` / `choice` / `score` 質問設計、画像 `input_image` Data URI 対応、最大 400 問）の確認 |
| https://developers.openai.com/api/reference/resources/decisions/methods/create | 公式 API リファレンス | `2026-12-26` | [llm_decisions_api.md](./llm_decisions_api.md) | OpenAI `POST /v1/decisions` の `questions` Array（`choices: [{value, description}]`, `levels: [{label, description}]`）、`answers` Array（`probability`, `probabilities` Array, `refusal`）、`usage.input_tokens` / `input_tokens_details.cached_tokens` 仕様の確認 |
| https://openrouter.ai/docs/guides/features/decisions.md | 公式ドキュメント | `2026-12-26` | [llm_decisions_api.md](./llm_decisions_api.md) | OpenRouter Decisions API ガイド（`liquid/d1.2`, `typesafe/jev-*`, `~google/gemini-decision-latest`、および `GET /api/v1/models?output_modalities=decisions` フィルタ仕様）の確認 |
| https://openrouter.ai/docs/guides/features/decisions-schema.md | 公式 API スキーマ仕様 | `2026-12-26` | [llm_decisions_api.md](./llm_decisions_api.md) | OpenRouter `POST /api/v1/decisions` のマルチモーダル `state`（`image_url` オブジェクト配列）、`questions` / `answers`（`noul` / `p_true`, `choice`, `score`, `value`）、`usage`（`cost` 含む）スキーマの確認 |
| https://openrouter.ai/docs/api/api-reference/decisions/submit-a-decisions-request.md | 公式 API リファレンス | `2026-12-26` | [llm_decisions_api.md](./llm_decisions_api.md) | OpenRouter `POST /api/v1/decisions` エンドポイントの OpenAPI リファレンス確認 |
| https://docs.typesafe.ai/api-reference/system-one | 公式 API リファレンス | `2026-12-26` | [llm_decisions_api.md](./llm_decisions_api.md) | TypeSafe Jev 本家 `POST https://api.typesafe.ai/v1/systemone` の System One リクエスト・レスポンス仕様確認 |
| https://developers.cloudflare.com/workers-ai/models/clef/ | 公式ドキュメント | `2026-12-26` | [llm_decisions_api.md](./llm_decisions_api.md) | Cloudflare `clef` / `clef-flash` の System One API 互換スキーマおよび画像入力拡張仕様の確認 |
| https://docs.vllm.ai/en/latest/serving/structured_decisions.html | 公式ドキュメント | `2026-12-26` | [llm_decisions_api.md](./llm_decisions_api.md) | vLLM (`v0.32.0+`) における `/v1/systemone` 構造化判定サービング仕様の確認 |
| https://docs.litellm.ai/docs/decisions | 公式ドキュメント | `2026-12-26` | [llm_decisions_api.md](./llm_decisions_api.md) | LiteLLM Proxy における `/v1/decisions`（OpenAI Array 形式）および `/v1/systemone`（System One Map 形式）の相互変換・ルーティング仕様の確認 |
| https://portal.nousresearch.com/api/openapi | 公式 OpenAPI 仕様 | `2026-12-26` | [llm_decisions_api.md](./llm_decisions_api.md) | Nous Portal 推論 API 上に `/v1/decisions`・`/v1/systemone` エンドポイントが未定義であることの確認 |
