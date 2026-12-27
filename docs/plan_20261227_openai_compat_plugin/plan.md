# plan.md — OpenAI-Compat プロバイダのプリセットテーブル化と複数動的プラグイン化

- **ステータス正本**: [90_status.md](90_status.md)
- **Tier**: `Light`
- **計画版**: `r2`（`r1` 独立計画レビュー `RV-001`〜`RV-005` 反映済み）
- **基準親コミット**: `30be3fe5`（change `rrxyukru`）
- **対象リポジトリ**: `E:\programming\AI_generative\fm-agent-kernel`

---

## 1. 目的・代表操作と成功結果・範囲／対象外

### 目的
1. 組み込み OpenAI-Compatible 系 3 プロバイダ（`nous-portal`・`opencode-go`・`openai-compat`）の重複実装を宣言プリセットテーブルと汎用ドライバ／ストラテジへ集約し、保守性と一貫性を高める。
2. 各層に散在する 8 個の `*BaseUrl` バケツリレーを `Map<String, String> providerBaseUrls` と CLI `--provider-url <id>=<url>` へ統合しつつ、既存の公開 API・CLI フラグの後方互換を完全維持する。
3. `LlmProviderId` を値オブジェクト化し、`.agent_os/models.json` の `"providers"` から複数の任意 ID 動的 `openai-compat` プロバイダ（ローカル／リモート問わず）を安全に宣言・推論・カタログ取得・コンテキスト長解決・キュー制御・オフライン診断・Decision 評価まで一貫して利用可能にする。

### 代表操作と成功結果
- **操作 1（複数動的 `openai-compat` 宣言と推論・カタログ・キュー）**: `.agent_os/models.json` に `"providers": { "my-vllm": { "type": "openai-compat", "baseUrl": "http://127.0.0.1:8000/v1", "apiKeyEnv": "MY_VLLM_KEY", "local": true, "models": ["qwen2.5-coder"] }, "remote-gw": { "type": "openai-compat", "baseUrl": "https://gw.example/v1", "apiKeyEnv": "REMOTE_GW_KEY", "local": false } }` を記述し、起動・`ModelCatalogService`・`LlmRouter`・`ContextWindowResolver`・`ProviderExecutionQueue`・`ContextInspectionService` を実行する。
  - **成功結果**: 両プロバイダが独立した ID・ベース URL・API キー（`SecretRedactor` 登録済み）・コンテキスト長キャッシュ・並列上限（`local: true` は既定 `1`、`local: false` は既定 `4`）で動作し、既存 8 組み込みプロバイダの挙動を壊さない。
- **操作 2（CLI `--provider-url` 指定と転送）**: `agent_os_daemon` / `acp_cli_client` / `acp_kanban_app` に `--provider-url my-vllm=http://127.0.0.1:8001/v1 --provider-url local-ollama=http://127.0.0.1:11435` を渡して起動する。
  - **成功結果**: 各プロバイダのベース URL が上書きされ、`acp_cli_client` / `acp_kanban_app` から子 `agent_os_daemon` へ転送される。不正形式（`=` なし、空 ID、不正 ID、空 URL）は終了コード `64`（または `FormatException`）で明示拒否される。既存の `--ollama-url` 等 8 フラグも従来どおり動作する。
- **操作 3（動的 `openai-compat` での Decision 評価）**: `.agent_os/models.json` に `"decision": { "model": "my-vllm/qwen2.5-decision", "wireFormat": "systemone" }`（または `"openai_decisions"`）を設定し、`DecisionAvailabilityResolver.inspectOffline`（0 HTTP / 0 DNS）と `DecisionRouter.evaluate` を実行する。
  - **成功結果**: オフライン診断で `available: true`・実効方言・キューバケットが解決され、評価時に SSRF 検証・`followRedirects = false`・`apiKeyEnv` 解決（`SecretRedactor` 登録）を経て正常に評価できる。`nous-portal` / `opencode-go` の 0 HTTP 拒否および `decision` 未設定時の 0 tok / 0 HTTP は維持される。

### 範囲 / 対象外
- **範囲**: `REQ-01`〜`REQ-07`（14 パッケージ構成内の既存層でのリファクタリングおよび動的 `openai-compat` プロバイダ対応、既存テスト追従、新規ユニット／統合テスト追加、`mise run check` 合格）。
- **対象外**:
  - `openai-compat` 以外の任意プロトコル（動的 Anthropic / Gemini / Ollama プラグイン等）の追加。
  - Web UI（`packages/agent_workbench/web/`）の新規設定画面追加（既存のモデル一覧・設定オプション経由で動的プロバイダモデルが表示されることは既存 Pure-Wire 契約のまま維持）。
  - 新規外部パッケージ依存の追加、`docs/` 配下の現行ドキュメント大規模改訂（完了時の必要最小限の更新は release 工程で判断）。

---

## 2. REQ 一覧表

| ID | 要求・根拠 | 対象設計ID | 状態 | 受け入れ条件 | 確認方法 / 証跡区分 |
| --- | --- | --- | --- | --- | --- |
| REQ-01 | 組み込み OpenAI-Compat 系 3 プロバイダ（`nous-portal`・`opencode-go`・`openai-compat`）を宣言プリセットテーブルと汎用ドライバ／ストラテジで駆動し、既存公開クラス名・静的定数の互換を維持する。根拠: 確定方針 1 | [D-3202] | 今回実装 | 1. `OpenAiCompatProviderPreset` テーブルと汎用ドライバ／ストラテジで 3 組み込みプロバイダが駆動される。<br>2. `NousPortalDriver`（`GatewayOpenAiCompatDriver` 継承含む）・`OpenCodeGoDriver`・`LocalOpenAiCompatDriver`・`defaultBaseUrl`・`normalizeChatEndpoint`・`deriveRootUri` が互換維持される。<br>3. 既存ドライバ／ストラテジテストがすべて pass する。 | 既存テスト（`new_providers_driver_test.dart`, `opencode_go_driver_test.dart`, `gateway_open_ai_compat_driver_test.dart`, `llm_provider_strategy_test.dart`）＋プリセット新規テスト実行 / E1 |
| REQ-02 | `*BaseUrl` バケツリレーを `Map<String, String> providerBaseUrls` へ統合し、repeatable `--provider-url <id>=<url>` を `agent_os_daemon` / `acp_cli_client` / `acp_kanban_app` へ追加・転送しつつ既存 API・8 フラグの後方互換を維持する。根拠: 確定方針 2 | [D-3203] | 今回実装 | 1. `ProviderBaseUrlOverrides`・`ModelPolicy`・`ModelCatalogService`・`ContextWindowResolver`・`LlmRouter.withDefaults`・`LlmRuntimeFactory`・`ModelRuntimeConfig`・`AcpServerConfig`・`Growth` 系が `providerBaseUrls` を受け入れ、既存 `*BaseUrl` 引数・getter が互換動作する。<br>2. `--provider-url <id>=<url>` が複数指定可能で、`acp_cli_client` / `acp_kanban_app` から `SharedDaemonLauncher` 経由で転送される。<br>3. 不正形式（`=` なし、空 ID、不正 ID、空 URL）が明示エラー（CLI 終了コード `64` / `FormatException`）になる。<br>4. 既存 8 フラグ（`--ollama-url` 等）が従来どおり動作する。 | `agent_wire` / `agent_drivers` / `agent_acp` / `agent_workbench` のユニット・CLI テスト実行 / E1 |
| REQ-03 | `LlmProviderId` を `enum` から `final class` 値オブジェクトへ変更し、既存 8 組み込み定数・`values`・`isBuiltin`・等値性を維持しつつ、案 A（構文妥当な任意 ID 受理＋下流での未宣言拒否）を実現する。根拠: 確定方針 3 | [D-3201] | 今回実装 | 1. 既存 8 定数・`id`・`values`（組み込み 8 件）・`isBuiltin`・`==`/`hashCode`/`toString` が維持される。<br>2. `LlmProviderId.tryParseBuiltin(raw)` が組み込み 8 件のみ受理し、`LlmProviderId.tryParse(raw)` と `ModelIdentifier.parse(raw)` が `^[a-z0-9][a-z0-9_-]{0,63}$` を受理・不正構文を `EINVAL` 拒否する。<br>3. 未宣言動的プロバイダが `ModelPolicy` / `ModelResolver`（`modelValidator` 有効時） / `LlmRouter` で明示拒否される。 | `context_memory_and_llm_test.dart`・`lead_agent_loop_test.dart`・`models_config_and_catalog_test.dart` 等実行 / E1 |
| REQ-04 | `.agent_os/models.json` の `"providers.<id>"` で複数動的 `openai-compat` プロバイダを宣言可能にし、生秘密キー禁止・`apiKeyEnv` パターン検証・`SecretRedactor` 登録・Fail-Safe 警告を徹底する。根拠: 確定方針 4 | [D-3204] | 今回実装 | 1. `type: "openai-compat"`, `baseUrl`, `apiKeyEnv`, `local`（既定 `true`）, `enable`, `autoFetch`, `models`, `maxConcurrentRequests`, `echoReasoningContent` が解析・反映される。<br>2. 生秘密キー（`apiKey`, `api_key`, `token`, `access_token`, `secret`, `authorization`, `bearer` 大小文字不問）を含むプロバイダは Fail-Safe 無効化され、警告に秘密値が一切含まれない。<br>3. `apiKeyEnv` は `^[A-Za-z_][A-Za-z0-9_]{0,127}$` のみ受理し、解決値は必ず `SecretRedactor.registerSecret` へ登録される。<br>4. 未知 `type` や不正 `baseUrl` / `apiKeyEnv` は警告のみで他プロバイダを壊さない。 | `open_ai_compat_preset_and_dynamic_providers_test.dart`・`models_config_and_catalog_test.dart` 実行 / E1 |
| REQ-05 | 動的 `openai-compat` プロバイダが推論・カタログ・コンテキスト長・キュー・ReasoningEffort・Vision・オフライン診断のすべてで動作する。根拠: 確定方針 5 | [D-3205] | 今回実装 | 複数動的 `openai-compat` プロバイダ（例: `my-vllm` と `remote-gw`）に対し、`ModelCatalogService`・`ModelResolver`・`LlmRouter`・`LlmRuntimeFactory`・`ContextWindowResolver`（キャッシュ非衝突含む）・`ProviderExecutionQueue`（独立バケット・`local` 既定並列数）・`ReasoningEffortMapper`・`VisionCapabilityResolver`・`ContextInspectionService`（0 HTTP）がすべて正常動作する。 | `agent_drivers` / `agent_runtime` の統合テスト実行 / E1 |
| REQ-06 | 動的 `openai-compat` プロバイダで Decision のオフライン診断および評価が動作し、既存セキュリティ・0 HTTP 制約を維持する。根拠: 確定方針 6 | [D-3206] | 今回実装 | 1. `DecisionAvailabilityResolver.inspectOffline` が動的 `openai-compat` を 0 HTTP / 0 DNS で診断し、`apiKeyEnv`（`decision` 優先・`providers.<id>` フォールバック）・`baseUrl`・`wireFormat`・`queueBucketId` を解決する。<br>2. `DecisionRouter.evaluate` が SSRF 検証・`followRedirects = false`・`systemone` / `openai_decisions` 両方言・`SecretRedactor` 登録を経て評価できる。<br>3. `nous-portal` / `opencode-go` の 0 HTTP 拒否、未宣言動的プロバイダの `INVALID_DECISION_MODEL` 拒否、`decision` 未設定時の 0 tok & 0 HTTP が維持される。 | `decision_driver_multi_provider_test.dart`・`decision_service_evaluate_and_rank_test.dart`・`decision_models_config_and_catalog_test.dart` 実行 / E1 |
| REQ-07 | 全体回帰・厳格静的解析・14 パッケージ DAG 境界を維持する。根拠: 確定方針 7 | [D-3207] | 今回実装 | 1. `mise run check`（`analyze` + 全パッケージ `test`）がエラー・警告ゼロで完走する。<br>2. 14 パッケージ DAG 境界（コア 5 非 Ring1 依存、Ring1 相互非依存、`agent_workbench` は `agent_wire` のみ依存）が維持される。 | `mise run check` および `stage3_architecture_and_purity_test.dart` 実行 / E1 |

---

## 3. 設計詳細

### D-3201: `LlmProviderId` 値オブジェクト化と `ModelIdentifier` 構文受理（REQ-03）

#### 公開インターフェース（`packages/agent_kernel/lib/src/llm_driver.dart`）
- `enum LlmProviderId` を `final class LlmProviderId` へ置換する。
- フィールド・定数・メソッド:
  - `final String id;`
  - `final bool isBuiltin;`
  - `static final RegExp idPattern = RegExp(r'^[a-z0-9][a-z0-9_-]{0,63}$');`
  - 既存 8 組み込み定数（`const LlmProviderId._('<id>', isBuiltin: true)`）:
    `localOllama`, `ollamaCloud`, `openRouter`, `openai`, `gemini`, `nousPortal`, `opencodeGo`, `openaiCompat`
  - `static const List<LlmProviderId> values = <LlmProviderId>[localOllama, ollamaCloud, openRouter, openai, gemini, nousPortal, opencodeGo, openaiCompat];`（既存順序・8 件維持）
  - `static LlmProviderId? tryParseBuiltin(String raw)`: 組み込み 8 件と完全一致する場合のみ該当定数を返す。
  - `static LlmProviderId? tryParse(String raw)`:
    1. `tryParseBuiltin(raw)` が非 `null` なら組み込み定数を返す。
    2. `idPattern.hasMatch(raw)` なら `LlmProviderId._(raw, isBuiltin: false)` を返す。
    3. それ以外は `null`。
  - `operator ==(Object other) => other is LlmProviderId && other.id == id;`
  - `int get hashCode => id.hashCode;`
  - `String toString() => 'LlmProviderId($id)';`
- `ModelIdentifier.parse(String raw)`:
  - 先頭 `/` で分割し、`LlmProviderId.tryParse(providerStr)` で検証する。
  - `provider == null` の場合は `SyscallError(code: SyscallErrorCode.einval, reason: 'INVALID_PROVIDER_ID', ...)` を返す（空文字・大文字・空白・許可外記号・65 文字超を拒否）。
  - 構文妥当な任意 ID（例: `my-vllm/qwen2.5`）は `ModelIdentifier` として受理する。未宣言・無効プロバイダの拒否責務は `ModelPolicy.validateModel`（`UNKNOWN_PROVIDER` / `PROVIDER_DISABLED`）、`ModelResolver`（`modelValidator`）、`LlmRouter.chatStream`（`UNREGISTERED_PROVIDER`）、`ModelsConfig._parseDecisionConfig`（`INVALID_DECISION_MODEL`）が担う。

#### 失敗時・既存コードへの影響
- `enum` からの変更により、全 `switch (provider)` 箇所（機械検索で全 11 ファイル特定済み、§3.8 参照）に `default` / `_ =>` 分岐を追加する。`.name` / `.index` の利用は全リポジトリ 0 件であることを機械検索で確認済み。
- **Dart `const Map` / `const Set` 非 primitive equality 制約への対応（`RV-001`）**: `LlmProviderId` がカスタム `operator ==` を持つため、`LlmProviderId` をキー／要素とする非空の `const Map` / `const Set` はコンパイルエラーとなる。既存の以下 3 ファイル（および必要に応じ `models_config.dart:138` の空 `const` デフォルト引数）を非 `const`（`static final Map.unmodifiable(...)` / `static final List<...>`＋非 `const` Set リテラル）へ移行する:
  1. `packages/agent_drivers/lib/src/llm/provider_endpoint_registry.dart`（`static final Map<LlmProviderId, ProviderEndpointSpec> specs = Map<LlmProviderId, ProviderEndpointSpec>.unmodifiable(...)`）
  2. `packages/agent_drivers/lib/src/llm/llm_provider_strategy.dart`（`static final Map<LlmProviderId, LlmProviderStrategy> _strategies = Map<LlmProviderId, LlmProviderStrategy>.unmodifiable(...)`）
  3. `packages/agent_drivers/lib/src/llm/model_family_catalog.dart`（`providerScope: <LlmProviderId>{...}` 全 25 箇所およびそれを内包する `static final` スペックリスト）
- 既存テスト追従先（機械検索済み）:
  - `packages/agent_kernel/test/context_memory_and_llm_test.dart`: `LlmProviderId.tryParse('unknown-provider')` → `LlmProviderId.tryParseBuiltin('unknown-provider')` へ変更し、動的 ID 受理と不正構文拒否を追加。
  - `packages/agent_runtime/test/lead_agent_loop_test.dart:56`: `modelValidator` 未指定の `ModelResolver` に対する不正入力テストを構文不正 ID（例: `'INVALID_PROVIDER/gpt-4o'`）へ更新し、併せて `modelValidator` 付きでの未宣言動的プロバイダ拒否ケースを追加。

---

### D-3202: 組み込み OpenAI-Compat プリセットテーブルと汎用ドライバ／ストラテジ（REQ-01）

#### 新設ファイル・型（`packages/agent_drivers/lib/src/llm/open_ai_compat_preset.dart`、`llm_drivers.dart` で export）
- `final class OpenAiCompatProviderPreset`:
  - `final LlmProviderId providerId;`
  - `final String displayName;`
  - `final String? defaultBaseUrl;`
  - `final String? baseUrlEnvVar;`（動的プロバイダは `null`）
  - `final List<String> apiKeyEnvVars;`
  - `final bool requiresApiKey;`
  - `final bool isLocal;`（タイムアウト・既定並列数・既定コンテキスト長フォールバック・loopback 正規化を制御）
  - `final String? sessionHeaderName;`（`nous-portal`: `'x-session-id'`、`opencode-go`: `'x-opencode-session'`、その他: `null`）
  - `final bool includeSessionIdInBody;`（`nous-portal`: `true`、その他: `false`）
  - `final bool enableGatewayCacheControl;`（`nous-portal`: `true`、その他: `false`）
  - `final bool echoReasoningContent;`（`nous-portal` / `opencode-go`: `true`、`openai-compat`: `false`、動的: `cfg.echoReasoningContent`）
  - `final bool excludeBatchSuffixInCatalog;`（`nous-portal`: `true`、その他: `false`）
  - `final bool includeModelDisplayNameInCatalog;`（`opencode-go`: `true`、その他: `false`）
  - `final bool useOpenCodeGoEndpoints;`（`opencode-go`: `true`、その他: `false`）
  - `final bool normalizeLoopback;`（`openai-compat` および `local: true` 動的プロバイダ: `true`、クラウドプリセット: `false`）
  - `final bool supportsDecisions;`（`nous-portal` / `opencode-go`: `false`、`openai-compat` / 動的: `true`）
  - `static final Map<LlmProviderId, OpenAiCompatProviderPreset> builtinPresets = Map<LlmProviderId, OpenAiCompatProviderPreset>.unmodifiable(...)`: `nousPortal`, `opencodeGo`, `openaiCompat` の 3 件を宣言定義（カスタム `operator ==` を持つ `LlmProviderId` キーのため `const Map` ではなく `static final Map.unmodifiable` を使用する、`RV-001`）。
  - `factory OpenAiCompatProviderPreset.forDynamicProvider(ProviderModelsConfig cfg)`: 動的 `type: "openai-compat"` 設定からプリセットを生成（`apiKeyEnvVars: cfg.apiKeyEnv != null ? [cfg.apiKeyEnv!] : const []`, `requiresApiKey: cfg.apiKeyEnv != null`, `isLocal: cfg.isLocal`, `normalizeLoopback: cfg.isLocal`, `echoReasoningContent: cfg.echoReasoningContent`, `supportsDecisions: true`）。
- `class PresetOpenAiCompatDriver extends OpenAiCompatDriver`:
  - `final OpenAiCompatProviderPreset preset;` を受け取り、`providerId`, `providerDisplayName`, `apiKeyEnvVarName`, `requiresApiKey`, `resolveApiKey()`（複数環境変数フォールバック対応）, `resolveEndpoint()`, `buildHeaders()`, `buildRequestBody()`, `buildRawReasoningDetails()`, `buildMessages()` をプリセット駆動で統一実装する。
- `class OpenAiCompatProviderStrategy extends LlmProviderStrategy`:
  - `final OpenAiCompatProviderPreset preset;` を受け取り、旧 `_NousPortalStrategy` / `_OpenCodeGoStrategy` / `_OpenAiCompatStrategy` の 3 クラスを 1 クラスへ統合し、動的プロバイダにも共通利用する。

#### 既存公開クラスの互換維持（重要制約）
- `NousPortalDriver`: `gateway_open_ai_compat_driver_test.dart` が `expect(nous, isA<GatewayOpenAiCompatDriver>())` を検証しているため、**`GatewayOpenAiCompatDriver` の継承を維持**しつつ、プリセット定義（`OpenAiCompatProviderPreset.nousPortal`）と共通ヘルパ（`OpenAiCompatPresetCodec.buildRawReasoningDetails` / `applyReasoningEcho`）へ委譲する薄いラッパーとする。`static const String defaultBaseUrl` 維持。
- `OpenCodeGoDriver`: `PresetOpenAiCompatDriver` を継承する薄いサブクラスとし、`static const String defaultBaseUrl` および既存コンストラクタを維持する。
- `LocalOpenAiCompatDriver`: `PresetOpenAiCompatDriver` を継承する薄いサブクラス（`GatewayOpenAiCompatDriver` は継承しない、`isNot(isA<GatewayOpenAiCompatDriver>())` 維持）とし、`static Uri normalizeChatEndpoint(String)`・`static Uri deriveRootUri(String)`・既存コンストラクタを維持する。

---

### D-3203: `providerBaseUrls` マップ統合と CLI `--provider-url <id>=<url>`（REQ-02）

#### Pure-Dart 引数パーサ（`packages/agent_wire/lib/src/provider_url_arg_parser.dart`、`agent_wire.dart` で export）
- `final class ProviderUrlArgParser`:
  - `static final RegExp providerIdPattern = RegExp(r'^[a-z0-9][a-z0-9_-]{0,63}$');`
  - `static ({String providerId, String baseUrl}) parseSingle(String raw)`:
    - 最初の `=` で分割（URL にクエリ文字列の `=` が含まれても壊れない）。
    - `=` が無い、左辺（trim 後）が空または `providerIdPattern` 不一致、右辺（trim 後）が空の場合は `FormatException` を送出する。
  - `static Map<String, String> parseAll(Iterable<String> rawValues)`: 左から順に適用（同一 ID は後勝ち / last-write-wins）。
- `agent_wire` に配置することで、`agent_workbench`（Pure-Wire 制約）も `agent_acp` と同一の検証ロジックを共有できる。

#### 優先順位規則（競合時の勝敗規則・一元定義）
1. **CLI フラグ間**: 同一プロバイダに対し旧個別フラグ（例: `--ollama-url`）と `--provider-url local-ollama=...` が同時指定された場合、**`--provider-url` が勝つ**。複数の `--provider-url <sameId>=...` がある場合は**後勝ち**。
2. **プロバイダ URL 解決全体**:
   - `openai-compat`（組み込み）: `providerBaseUrls['openai-compat']` > legacy `openAiCompatBaseUrl` > `OPENAI_COMPAT_BASE_URL` > `models.json` `baseUrl`（従来優先順を維持）。
   - その他組み込み 7 件: `providerBaseUrls[id]` > legacy `*BaseUrl` > （`configBeforeEnv` 時は `models.json` `baseUrl` > 環境変数、それ以外は環境変数 > `models.json` `baseUrl`） > `defaultBaseUrl`。
   - 動的 `openai-compat`: `providerBaseUrls[id]` > `models.json` `providers.<id>.baseUrl`（グローバル環境変数フォールバックなし＝複数動的プロバイダ間の衝突防止）。

#### 各層への伝播と後方互換マトリクス
| コンポーネント | 追加引数／プロパティ | 既存互換維持 |
| --- | --- | --- |
| `SharedDaemonLauncher.resolve` (`agent_wire`) | `List<String> providerUrls = const []`（各要素を `--provider-url <spec>` として転送） | `ollamaUrl` 維持 |
| `ProviderBaseUrlOverrides` (`agent_drivers`) | `Map<String, String> providerBaseUrls = const {}` | 既存 8 名前付き引数・フィールド維持、`forProvider(id)` は `providerBaseUrls[id.id]` 優先で旧フィールドへフォールバック |
| `ModelPolicy` (`agent_drivers`) | `Map<String, String> providerBaseUrls = const {}` | `explicitOpenAiCompatBaseUrl` 維持 |
| `ModelCatalogService` / `ContextWindowResolver` / `LlmRouter.withDefaults` (`agent_drivers`) | `Map<String, String> providerBaseUrls = const {}`（`baseUrlOverrides` 未指定時に legacy 引数とマージ） | 既存 8 名前付き引数・`baseUrlOverrides` 維持 |
| `ModelRuntimeConfig` / `KernelBootstrapConfig` / `LlmRuntimeFactory.build` (`agent_runtime`) | `Map<String, String> providerBaseUrls = const {}` | 既存 8 名前付き引数・getter・`copyWith` 維持 |
| `ContextInspectionRequest` / `PersonaInspectionService` (`agent_runtime`) | `Map<String, String> providerBaseUrls = const {}` | `explicitOpenAiCompatBaseUrl` / `openAiCompatBaseUrl` 維持 |
| `GrowthSystemService` / `GrowthCoordinator` / `RetrospectiveRunner` (`agent_growth`) | `Map<String, String> providerBaseUrls = const {}` | 既存 8 名前付き引数維持 |
| `AcpServerConfig` / `AcpBootstrapWiring` / `AcpRuntimeContainer` / RPC Handlers (`agent_acp`) | `Map<String, String> providerBaseUrls = const {}`（`effectiveProviderBaseUrls` getter で旧 8 引数＋`providerBaseUrls` を統合し、`DecisionSystemService` へも転送） | 既存 8 名前付き引数・フィールド維持 |
| `DecisionSystemService` / `DecisionAvailabilityResolver.inspectOffline` / `DecisionRouter` / `ProviderExecutionQueue.resolveDecisionQueueBucket` (`agent_decision`, `agent_drivers`) | `Map<String, String> providerBaseUrls = const {}` を受け取り、`AcpServer` → `DecisionSystemService` → `DecisionAvailabilityResolver.inspectOffline` / `DecisionRouter` / `resolveDecisionQueueBucket` へ一貫伝播（`RV-002`） | 省略時は空マップで従来どおり動作 |
| `agent_os_daemon.dart` / `acp_cli_runner.dart` / `kanban_cli_runner.dart` | repeatable `--provider-url`（`splitCommas: false`）。不正形式時は `stderr` 出力＋終了コード `64` | 既存 8 `--*-url` フラグ（daemon）および `--ollama-url`（CLI / Kanban）維持 |

---

### D-3204: `.agent_os/models.json` `"providers"` 動的 `openai-compat` 宣言とセキュリティ（REQ-04）

#### スキーマ（`.agent_os/models.json` の `"providers.<id>"`）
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
- `type`: 非組み込み ID では `"openai-compat"` が必須。未指定または他値の場合は Fail-Safe で無視し警告を出力（既存テスト `models_config_and_catalog_test.dart:132` の `'unknown-provider': {'enable': false}` も従来どおり警告して無視される）。
- `local`: 既定値 **`true`**（動的 `openai-compat` の主用途はローカル／セルフホスト推論サーバであり、並列数 `1`・ローカルタイムアウト・保守的コンテキスト長 `32768`・loopback 正規化が安全側）。リモートクラウドゲートウェイの場合は `"local": false` を明示することで並列数 `4`・クラウドタイムアウト・コンテキスト長フォールバック `131072`・loopback 非書換えになる。`ProviderModelsConfig.effectiveMaxConcurrentRequests` は `maxConcurrentRequests` 未指定時に `defaultMaxConcurrentRequests(provider, isLocal: isLocal)` を呼び出し、非組み込みプロバイダに対して `isLocal ? 1 : 4` を返す（`RV-004`）。
- `echoReasoningContent`: 既定値 `false`（安全な非秘密オプション）。`true` の場合、`reasoning_content` / `reasoning_details` を同一モデル継続ターンでエコーバックする。
- `apiKeyEnv`: 環境変数名パターン `^[A-Za-z_][A-Za-z0-9_]{0,127}$` のみ受理。

#### セキュリティ・Fail-Safe 規則（`packages/agent_drivers/lib/src/llm/models_config.dart`）
1. **生秘密キー禁止の共通化**: `_forbiddenSecretKeys`（`{'apikey', 'api_key', 'token', 'access_token', 'secret', 'authorization', 'bearer'}`、trim + lowerCase 照合）を `"providers.<id>"` と `"decision"` の双方で共通適用する。検出時は `RAW_API_KEY_FORBIDDEN_IN_MODELS_JSON` 警告を出力し（**値文字列は絶対に警告へ含めない**）、当該プロバイダを Fail-Safe 無効化（組み込みは `enable: false`、動的は未登録扱い）しつつ他プロバイダの読み込みは継続する。
2. **不正 `apiKeyEnv` / 不正 `baseUrl` の Fail-Safe**:
   - `apiKeyEnv` が非文字列またはパターン不一致 → `INVALID_PROVIDER_API_KEY_ENV` 警告を出し、当該動的プロバイダを無効化（未登録）。
   - `baseUrl` が非文字列、または空でなく URI 構文不正（`local: false` でスキーム欠如・`http`/`https` 以外、あるいはホスト空） → `INVALID_PROVIDER_BASE_URL` 警告を出し、当該動的プロバイダを無効化（未登録）。なお `baseUrl` 省略自体は許容し、CLI `--provider-url` でのみ供給する運用も可能とする（実行時に実効 URL が無ければ `ModelPolicy.isProviderEnabled` が `false`）。
3. **シークレット登録**: `apiKeyEnv` 経由で解決された API キーは、`ProviderEndpointRegistry.resolveApiKey(..., overrideEnvVars: [apiKeyEnv], redactor: redactor)` を通じて**必ず `SecretRedactor.registerSecret` に登録**する。
4. **`ModelsConfig` の未宣言プロバイダ扱い**:
   - `bool hasProvider(LlmProviderId id) => id.isBuiltin || _providers.containsKey(id);`
   - `List<LlmProviderId> get configuredProviderIds`（組み込み 8 件＋宣言済み動的プロバイダ一覧）
   - `List<ProviderModelsConfig> get dynamicProviders`
   - `forProvider(LlmProviderId id)`: 未宣言の非組み込み ID に対しては `ProviderModelsConfig(provider: id, enable: false, autoFetch: false)` を返し、誤って有効扱いされないことを保証する。
5. **`_parseDecisionConfig` での未宣言動的プロバイダ拒否**:
   - `decision.model` のプロバイダが `!provider.isBuiltin && !parsedProviders.containsKey(provider)` の場合、`INVALID_DECISION_MODEL` 警告を出して `null` を返す（既存テスト `decision_models_config_and_catalog_test.dart:190` 互換）。

---

### D-3205: 動的 `openai-compat` の推論・カタログ・コンテキスト長・キュー・オフライン診断（REQ-05）

- **`ProviderEndpointRegistry` の null 安全化**（`provider_endpoint_registry.dart`）:
  - `specFor(LlmProviderId provider)`: `specs[provider] ?? ProviderEndpointSpec.dynamicOpenAiCompat(provider)` を返し、動的 ID で null-bang クラッシュしないようにする（`baseUrlEnvVar` は `''` とし、`resolveRawBaseUrl` は空環境変数名時に env 参照をスキップ）。
- **`ModelPolicy`**（`models_config.dart`）:
  - `isProviderEnabled(LlmProviderId provider)`:
    - `!config.hasProvider(provider)` または `!configFor(provider).enable` → `false`。
    - 動的 `openai-compat`: `resolveProviderBaseUrl(provider) != null` かつ（`cfg.apiKeyEnv == null || envLoader.isConfigured(cfg.apiKeyEnv!)`）。
  - `validateModel(ModelIdentifier model)`:
    - `!config.hasProvider(model.provider)` → `SyscallError(code: einval, reason: 'UNKNOWN_PROVIDER', ...)`。
    - 以降既存の `PROVIDER_DISABLED`・`MODEL_NOT_ALLOWED` チェックを適用。
- **`LlmProviderRegistry`**（`llm_provider_strategy.dart`）:
  - `strategyFor(LlmProviderId id, {ProviderModelsConfig? config})`: 組み込みは定数ストラテジ、動的は `OpenAiCompatProviderStrategy(preset: OpenAiCompatProviderPreset.forDynamicProvider(config ?? ...))` を返す。
- **`ModelCatalogService`**（`model_catalog_service.dart`）:
  - `resolveOptions(ModelPolicy policy)` の走査対象を `LlmProviderId.values` から `policy.config.configuredProviderIds` へ変更。
  - `_fetchProviderWithGuard` は `LlmProviderRegistry.strategyFor(provider, config: policy.configFor(provider))` を使用し、`localTimeout` / `cloudTimeout` を `strategy.usesLocalTimeout`（＝`cfg.isLocal`）で切り替える。
  - 動的プロバイダの `apiKeyEnv` は `buildCatalogHeaders` 内で `ProviderEndpointRegistry.resolveApiKey(..., overrideEnvVars: preset.apiKeyEnvVars, redactor: redactor)` により解決・Redactor 登録される。
- **`LlmRouter` / `LlmRuntimeFactory`**（`llm_router.dart`, `llm_runtime_factory.dart`）:
  - `LlmRouter.withDefaults` と `LlmRuntimeFactory.build` が `ModelsConfig.dynamicProviders` に対して `OpenAiCompatProviderPreset.forDynamicProvider(cfg)` で `PresetOpenAiCompatDriver` を生成・登録し、`ownedDrivers` に加えて `dispose()` 時に確実に `close()` する。
- **`ContextWindowResolver`**（`context_window_resolver.dart`）:
  - `ModelsConfig? modelsConfig` と `Map<String, String> providerBaseUrls` を受け入れる。
  - キャッシュキーを bare `model.modelName` から **`model.canonicalId`** へ変更し、同名モデルを提供する複数動的プロバイダ間のキャッシュ衝突を防止する。
  - 動的プロバイダのプローブ順:
    1. `cfg.isLocal == true` の場合: `/props` → `/v1/models`（`meta.n_ctx` / `meta.n_ctx_train` / `context_length` / `top_provider.context_length` 対応） → Ollama 互換 `/api/ps` / `/api/show` → フォールバック `config.defaultOpenAiCompatFallback`（`32768`）。
    2. `cfg.isLocal == false` の場合: `/v1/models`（`context_length` / `top_provider.context_length` / `meta.n_ctx`） → フォールバック `config.defaultCloudFallback`（`131072`）。
- **`ProviderExecutionQueue`**（`provider_execution_queue.dart`）:
  - `applyModelsConfig` の走査対象を `config.configuredProviderIds` へ変更し、動的プロバイダごとに独立したバケット（既定並列数: `local: true` → `1`、`local: false` → `4`、または `maxConcurrentRequests` 明示値）を構成する。
  - `defaultMaxConcurrentFor(String providerId)`: 組み込み以外は安全側 `1`。
- **`ReasoningEffortMapper` / `ModelFamilyCatalog` / `VisionCapabilityResolver` / `ContextInspectionService`**:
  - `ReasoningEffortMapper.resolveStatic`: `_ => resolveOpenAiCompat(requested)`。
  - `ModelFamilyCatalog.lookupReasoningSpec`: `_ => null`。
  - `ModelFamilyCatalog.lookupStaticVisionCapability`: `_ => lower.contains('embed') ? false : null`。
  - `ContextInspectionService.providerMinCacheTokens`: `_ => 0`（ローカル／未知互換プロバイダの安全側既定値）。`ContextInspectionService.inspect` は `request.providerBaseUrls` を `ModelPolicy` へ渡して 0 HTTP で診断する。

---

### D-3206: 動的 `openai-compat` の Decision 評価対応（REQ-06）

- **`providerBaseUrls` 伝播経路（`RV-002`）**:
  - `AcpServer`（`config.effectiveProviderBaseUrls`） → `DecisionSystemService(providerBaseUrls: ...)` → `DecisionAvailabilityResolver.inspectOffline(..., providerBaseUrls: ...)` および `DecisionRouter(..., providerBaseUrls: ...)` → `ProviderExecutionQueue.resolveDecisionQueueBucket(..., providerBaseUrls: ...)`。
  - CLI `--provider-url <id>=<url>` で指定した動的プロバイダ URL も Decision のオフライン診断・実行・キューバケット解決へ一貫して反映される。
- **`DecisionAvailabilityResolver.inspectOffline`**（`packages/agent_decision/lib/src/decision_availability_resolver.dart`）:
  - 0 HTTP / 0 DNS を厳守。
  - `provider` が動的 `openai-compat`（`!provider.isBuiltin && modelsConfig.hasProvider(provider)`）の場合:
    - `_effectiveWireFormatName`: `decision.effectiveOpenAiCompatWireFormat.wireValue`（`'systemone'` または `'openai_decisions'`）。
    - `effectiveApiKeyEnv`: `decision.apiKeyEnv ?? modelsConfig.forProvider(provider).apiKeyEnv`。
    - `requiresApiKey`: `effectiveApiKeyEnv != null`（未指定なら認証任意、指定時のみ環境変数未設定で `MISSING_API_KEY`）。
    - `rawBaseUrl`: `decision.baseUrl ?? providerBaseUrls[provider.id] ?? modelsConfig.forProvider(provider).baseUrl`（いずれもカスタム URL 扱いとして loopback 書換え前に `DecisionBaseUrlValidator.validateStaticSyntaxAndLiteralIp` を適用）。
    - `queueBucketId`: `ProviderExecutionQueue.resolveDecisionQueueBucket(..., providerBaseUrls: providerBaseUrls)` で解決（同一オリジンなら動的プロバイダのチャットバケットと共有、異オリジンなら `decision:<id>:<origin>` 専用バケット）。
  - `nous-portal` / `opencode-go` は引き続き `UNSUPPORTED_DECISION_PROVIDER`（0 HTTP）、`decision == null` は `NOT_CONFIGURED`（0 tok / 0 HTTP）を維持。
- **`DecisionRouter`**（`packages/agent_drivers/lib/src/decision/decision_driver.dart`）:
  - `Map<String, String> providerBaseUrls = const <String, String>{}` を受け入れる。
  - `defaultMaxQuestionsFor`: 動的プロバイダは `wireFormat == DecisionWireFormat.openaiDecisions ? 400 : 64`。
  - `evaluate(request)`:
    - `nous-portal` / `opencode-go` の 0 HTTP Fail-Fast を維持。
    - `isOpenAiCompatFamily = provider == LlmProviderId.openaiCompat || !provider.isBuiltin`。
    - `apiKeyEnvOverride = effectiveDecisionCfg?.apiKeyEnv ?? modelsConfig?.forProvider(provider).apiKeyEnv`。解決した秘密値は HTTP 構築前に `redactor.registerSecret` へ登録。
    - `rawBaseUrl` 優先順: `decision.baseUrl` > `providerBaseUrls[provider.id]` > `modelsConfig?.forProvider(provider).baseUrl` >（組み込みのみ）`ProviderEndpointRegistry.resolveRawBaseUrl(...)`。
    - `rawBaseUrl` に対し `_baseUrlValidator.validate(rawBaseUrl)` で SSRF 検証（`0.0.0.0` / `[::]` / メタデータ IP / DNS Rebinding 遮断）を行い、`followRedirects = false` を維持。
    - `_resolveEndpointUri`: `_ => ProviderEndpointRegistry.normalizeOpenAiCompatDecisionsUri(rawBaseUrl, openAiDecisionsDialect: useOpenAiArrayDialect, normalizeLoopback: normalizeLoopbackForCompat)`。

---

### D-3207: 全体回帰・厳格静的解析・14 パッケージ DAG 境界維持（REQ-07）

- `pubspec.yaml` および `mise.toml` へのパッケージ追加・依存追加は行わない。
- 依存境界の検証:
  - `agent_wire`: `dart:*` + `package:path` のみ。
  - `agent_workbench`: `agent_wire` のみ依存（`ProviderUrlArgParser` を `agent_wire` から参照するため境界違反なし）。
  - コア 5 パッケージは Ring 1 の 7 パッケージへ非依存。Ring 1 同士は相互非依存。
- 厳格静的解析（`strict-casts`, `strict-inference`, `strict-raw-types`）および全パッケージテストを `mise run check` で検証する。

---

### 3.8 機械検索による全数影響ファイル棚卸し（IF 変更・`enum` → `class` 移行）

基準コミット `30be3fe5` に対する `rg` 全数検索結果:

1. **`LlmProviderId` `switch` 文・`.values` 走査・`const Map`/`const Set`（`lib/` / `bin/` 全 11 ファイル）**:
   - `packages/agent_kernel/lib/src/llm_driver.dart`（定義変更）
   - `packages/agent_drivers/lib/src/llm/provider_endpoint_registry.dart`（`static const Map specs` → `static final Map.unmodifiable`、`RV-001`）
   - `packages/agent_drivers/lib/src/llm/models_config.dart`（`switch` + `LlmProviderId.values`）
   - `packages/agent_drivers/lib/src/llm/llm_provider_strategy.dart`（`switch` + `LlmProviderId.values` + `static const Map _strategies` → `static final Map.unmodifiable`、`RV-001`）
   - `packages/agent_drivers/lib/src/llm/model_catalog_service.dart`（`LlmProviderId.values` ×2）
   - `packages/agent_drivers/lib/src/llm/context_window_resolver.dart`（`switch`）
   - `packages/agent_drivers/lib/src/llm/provider_execution_queue.dart`（`LlmProviderId.values`）
   - `packages/agent_drivers/lib/src/llm/reasoning_effort_mapper.dart`（`switch`）
   - `packages/agent_drivers/lib/src/llm/model_family_catalog.dart`（`switch` ×2 + `const <LlmProviderId>{...}` 全 25 箇所を非 `const` 化、`RV-001`）
   - `packages/agent_drivers/lib/src/decision/decision_driver.dart`（`switch` ×2）
   - `packages/agent_decision/lib/src/decision_availability_resolver.dart`（`switch`）
   - `packages/agent_runtime/lib/src/context_inspection_service.dart`（`switch`）
   - （補足: `.name` / `.index` 参照は `lib/`・`test/` ともに 0 件）
2. **`*BaseUrl` / `ProviderBaseUrlOverrides` / CLI URL フラグ（`lib/` / `bin/` 全 23 ファイル）**:
   - `agent_wire`: `shared_daemon_launcher.dart`（＋新設 `provider_url_arg_parser.dart`, `agent_wire.dart`）
   - `agent_drivers`: `llm_provider_strategy.dart`, `models_config.dart`, `model_catalog_service.dart`, `llm_router.dart`, `context_window_resolver.dart`, `provider_execution_queue.dart`, `decision/decision_driver.dart`
   - `agent_decision`: `decision_availability_resolver.dart`, `decision_system_service.dart`
   - `agent_runtime`: `bootstrap_config.dart`, `bootstrap_driver_wiring.dart`, `llm_runtime_factory.dart`, `context_inspection_service.dart`, `persona_inspection_service.dart`
   - `agent_growth`: `growth_system_service.dart`, `growth_coordinator.dart`, `retrospective_runner.dart`
   - `agent_acp`: `acp_server.dart`, `acp_rpc_params.dart`, `acp_runtime_container.dart`, `acp_bootstrap_wiring.dart`, `session_lifecycle_rpc_handlers.dart`, `persona_rpc_handlers.dart`, `context_inspect_rpc_handlers.dart`, `bin/agent_os_daemon.dart`, `cli/acp_cli_runner.dart`
   - `agent_workbench`: `kanban_cli_runner.dart`
3. **`NousPortalDriver` / `OpenCodeGoDriver` / `LocalOpenAiCompatDriver` / `GatewayOpenAiCompatDriver`**:
   - `lib/`: `nous_portal_driver.dart`, `opencode_go_driver.dart`, `local_openai_compat_driver.dart`, `gateway_open_ai_compat_driver.dart`, `llm_provider_strategy.dart`, `llm_runtime_factory.dart`
   - `test/`: `gateway_open_ai_compat_driver_test.dart`（`isA<GatewayOpenAiCompatDriver>()` 維持）, `new_providers_driver_test.dart`, `opencode_go_driver_test.dart`, `llm_provider_strategy_test.dart`, `provider_reasoning_effort_test.dart`, `ollama_metadata_and_transport_test.dart`, `llm_multimodal_wire_and_vision_test.dart`, `kernel_bootstrap_and_model_policy_test.dart`, `retrospective_runner_and_maturity_test.dart`
4. **`UNKNOWN_PROVIDER` / `unknown-provider` 既存テスト追従先（全 4 テストファイル確認済み）**:
   - `packages/agent_kernel/test/context_memory_and_llm_test.dart`（案 A に合わせ更新）
   - `packages/agent_runtime/test/lead_agent_loop_test.dart:56`（構文不正テスト＋`modelValidator` 付き未宣言拒否へ更新）
   - `packages/agent_drivers/test/models_config_and_catalog_test.dart:132`（`type` 未指定の未知プロバイダ警告としてそのまま互換維持）
   - `packages/agent_drivers/test/decision_models_config_and_catalog_test.dart:190`（未宣言動的プロバイダの `INVALID_DECISION_MODEL` 拒否としてそのまま互換維持）

---

## 4. 作業パッケージ（WP 分割・依存・並列計画）

Dart パッケージのコンパイル依存 DAG に沿って Wave を構成し、各 WP 完了時点で対象パッケージが単独でコンパイル・テスト完走できる構造とする（`RV-003`）。

| WP | 目的・対応REQ | 排他編集ファイル範囲 | 成果・完了条件 | 依存・並列可否・確認 |
| --- | --- | --- | --- | --- |
| **WP-1** | `LlmProviderId` 値オブジェクト化＋Pure-Dart `--provider-url` パーサ＆転送基盤 / REQ-02, REQ-03 | `packages/agent_wire/lib/src/provider_url_arg_parser.dart`（新設）, `packages/agent_wire/lib/src/shared_daemon_launcher.dart`, `packages/agent_wire/lib/agent_wire.dart`, `packages/agent_kernel/lib/src/llm_driver.dart`, `packages/agent_wire/test/provider_url_and_daemon_launcher_test.dart`（新設）, `packages/agent_kernel/test/context_memory_and_llm_test.dart` | `LlmProviderId` が値オブジェクト化され、`ProviderUrlArgParser`・`SharedDaemonLauncher` が `--provider-url` を検証・転送する。`agent_wire` / `agent_kernel` テスト全 pass | Wave 1（先行）。完了後 WP-2 開始。`mise exec -- dart test packages/agent_wire/test packages/agent_kernel/test` |
| **WP-2** | `agent_drivers` 全域（組み込み OpenAI-Compat プリセットテーブル化＋`models.json` 動的宣言・セキュリティ＋推論／カタログ／コンテキスト長／キュー＋`DecisionRouter` 対応） / REQ-01, REQ-02, REQ-04, REQ-05, REQ-06 | `packages/agent_drivers/lib/src/llm/open_ai_compat_preset.dart`（新設）, `packages/agent_drivers/lib/llm_drivers.dart`, `packages/agent_drivers/lib/src/llm/{provider_endpoint_registry,nous_portal_driver,opencode_go_driver,local_openai_compat_driver,models_config,llm_provider_strategy,model_catalog_service,llm_router,context_window_resolver,provider_execution_queue,reasoning_effort_mapper,model_family_catalog}.dart`, `packages/agent_drivers/lib/src/decision/decision_driver.dart`, `packages/agent_drivers/test/open_ai_compat_preset_and_dynamic_providers_test.dart`（新設）, `packages/agent_drivers/test/decision_driver_multi_provider_test.dart` | 3 組み込みプロバイダがプリセット駆動になり、複数動的 `openai-compat` が設定・セキュリティ・カタログ・推論・コンテキスト長・キュー・`DecisionRouter` で動作する。`agent_drivers` 全テスト pass | Wave 2（依存: WP-1）。完了後 **WP-3 と WP-4a を並列開始可能**。`mise exec -- dart test packages/agent_drivers/test` |
| **WP-3** | `agent_decision` 動的 `openai-compat` 対応（`inspectOffline`・`DecisionSystemService` への `providerBaseUrls` 配線） / REQ-02, REQ-06 | `packages/agent_decision/lib/src/decision_availability_resolver.dart`, `packages/agent_decision/lib/src/decision_system_service.dart`, `packages/agent_decision/test/decision_service_evaluate_and_rank_test.dart` | 動的 `openai-compat` で `inspectOffline`（0 HTTP / 0 DNS）と `DecisionSystemService`（`providerBaseUrls` 転送含む）が動作し、既存制約を維持。`agent_decision` 全テスト pass | Wave 3（依存: WP-2、**WP-4a と並列実行可**）。`mise exec -- dart test packages/agent_decision/test` |
| **WP-4a** | `agent_runtime` + `agent_growth` + `agent_workbench` 統合（`providerBaseUrls`・動的ドライバ生成／破棄・オフライン診断・Kanban CLI `--provider-url` 転送） / REQ-02, REQ-03, REQ-05 | `packages/agent_runtime/lib/src/{bootstrap/bootstrap_config,bootstrap/bootstrap_driver_wiring,bootstrap/llm_runtime_factory,context_inspection_service,persona_inspection_service}.dart`, `packages/agent_growth/lib/src/{growth_system_service,growth_coordinator,runner/retrospective_runner}.dart`, `packages/agent_workbench/lib/src/kanban_cli_runner.dart`, 関連テスト（`lead_agent_loop_test.dart`, `kernel_bootstrap_and_model_policy_test.dart`, `agent_workbench/test` CLI 転送テスト） | `LlmRuntimeFactory` が動的ドライバを生成・破棄し、`ContextInspectionService`・`Growth`・`acp_kanban_app`（Pure-Wire 維持）が `providerBaseUrls` / `--provider-url` を一貫処理する | Wave 3（依存: WP-2、**WP-3 と並列実行可**、`agent_decision` 非依存）。`mise exec -- dart test packages/agent_runtime/test packages/agent_growth/test packages/agent_workbench/test` |
| **WP-4b** | `agent_acp` 統合（`AcpServerConfig`・`DecisionSystemService` への `providerBaseUrls` 配線・`agent_os_daemon` / `acp_cli_runner` の `--provider-url` 実装） / REQ-02, REQ-05, REQ-06 | `packages/agent_acp/lib/src/{acp_server,server/acp_rpc_params,server/acp_runtime_container,server/acp_bootstrap_wiring,server/session_lifecycle_rpc_handlers,server/persona_rpc_handlers,server/context_inspect_rpc_handlers,cli/acp_cli_runner}.dart`, `packages/agent_acp/bin/agent_os_daemon.dart`, `packages/agent_acp/test/` CLI・統合テスト | `agent_os_daemon` / `acp_cli_client` が `--provider-url` を検証・転送し、`AcpServer` が `providerBaseUrls` を全サブシステム（`DecisionSystemService` 含む）へ一貫伝播する | Wave 4（依存: WP-3, WP-4a）。`mise exec -- dart test packages/agent_acp/test` |
| **WP-5** | 全体回帰・厳格静的解析・14 パッケージ DAG 境界検証 / REQ-07 | 編集なし（検証専用。不具合時のみ該当 WP へ差し戻し） | `mise run check` エラー・警告ゼロ、DAG 境界・Pure-Wire テスト pass | Wave 5 Gate（依存: WP-4b）。`mise run check` |

---

## 5. 検証計画・確認手順

### 必須コマンド（リポジトリルートで `mise` 経由実行）
1. **全体静的解析＋全 14 パッケージテスト**:
   - `mise run check`（`mise run analyze` + 全パッケージ `test`）
2. **新規・重点確認テストケース**:
   - **REQ-01（プリセット化・互換）**: `gateway_open_ai_compat_driver_test.dart`（`NousPortalDriver isA<GatewayOpenAiCompatDriver>()` / `LocalOpenAiCompatDriver isNot`), `opencode_go_driver_test.dart`, `new_providers_driver_test.dart`, `llm_provider_strategy_test.dart` + `open_ai_compat_preset_and_dynamic_providers_test.dart`（プリセット一覧・`echoReasoningContent` 動作）。
   - **REQ-02（`providerBaseUrls`・`--provider-url`）**: `provider_url_and_daemon_launcher_test.dart`（正常系・複数指定・URL 内 `=` 含有・後勝ち・不正形式 5 パターン拒否・`SharedDaemonLauncher` 転送）、`acp_cli_runner` / `kanban_cli_runner` / `agent_os_daemon` CLI テスト（`--provider-url` 優先 vs 旧 `--*-url` 互換・不正時 exit 64）。
   - **REQ-03（`LlmProviderId` 値オブジェクト）**: `context_memory_and_llm_test.dart`（8 組み込み定数・`values.length == 8`・`isBuiltin`・`tryParseBuiltin` vs `tryParse`・等値性・不正構文 `EINVAL`）、`lead_agent_loop_test.dart`（構文不正拒否＋`modelValidator` による未宣言拒否）。
   - **REQ-04（`models.json` 動的宣言・セキュリティ）**: `open_ai_compat_preset_and_dynamic_providers_test.dart`（複数動的宣言、`local` 既定 `true` / 明示 `false`、生秘密キー 7 種すべてで Fail-Safe 無効化＋警告非漏洩、不正 `apiKeyEnv` / 不正 `baseUrl` / 未知 `type` で他プロバイダ非破壊、`SecretRedactor` 登録確認）。
   - **REQ-05（推論・カタログ・コンテキスト長・キュー・診断）**: 複数動的プロバイダでの `ModelCatalogService` 並列取得・`LlmRuntimeFactory` / `LlmRouter` 推論＆`dispose`・`ContextWindowResolver` 同名モデル非衝突・`ProviderExecutionQueue` 独立バケット＆既定並列数（1 vs 4）・`ReasoningEffortMapper`・`VisionCapabilityResolver`・`ContextInspectionService`（0 HTTP）。
   - **REQ-06（Decision 対応）**: `decision_service_evaluate_and_rank_test.dart`・`decision_driver_multi_provider_test.dart`・`decision_models_config_and_catalog_test.dart`（動的 `openai-compat` の `inspectOffline` 0 HTTP / 0 DNS、`systemone` & `openai_decisions` 両方言、SSRF `0.0.0.0` / metadata IP 遮断、`followRedirects = false`、`apiKeyEnv` 解決＋Redactor 登録、`nous-portal` / `opencode-go` 0 HTTP 拒否、未設定 0 tok & 0 HTTP）。
   - **REQ-07（DAG 境界・Pure-Wire）**: `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` および `mise run check`。

---

## 6. レビュー所見・変更履歴

### レビュー所見

| ID | レベル | 対象 | 所見概要 | 採否・対応内容（`r2`） |
| --- | --- | --- | --- | --- |
| **RV-001** | `Must-fix` | `[D-3201]`, `[D-3202]`, §3.8 | カスタム `operator ==` を持つ `LlmProviderId` をキー／要素とする `const Map` / `const Set` は Dart コンパイルエラーになる | **採用・反映済み**: `[D-3202]` の `builtinPresets` を `static final Map.unmodifiable` へ変更し、`[D-3201]`・§3.8 に既存 3 ファイル（`provider_endpoint_registry.dart` の `specs`、`llm_provider_strategy.dart` の `_strategies`、`model_family_catalog.dart` の `const <LlmProviderId>{...}` 全 25 箇所）の非 `const` 移行を明記 |
| **RV-002** | `Must-fix` | `[D-3203]`, `[D-3206]`, WP-3 / WP-4b | Decision 経路（`ProviderExecutionQueue.resolveDecisionQueueBucket` / `DecisionRouter` / `DecisionAvailabilityResolver.inspectOffline` / `DecisionSystemService` / `AcpServer`）の `providerBaseUrls` 配線と `decision_system_service.dart` の WP スコープが不足 | **採用・反映済み**: `[D-3203]`・`[D-3206]` に `AcpServer` → `DecisionSystemService` → `inspectOffline` / `DecisionRouter` / `resolveDecisionQueueBucket` の一貫伝播を明記し、`decision_system_service.dart` を `WP-3` の排他編集ファイルへ追加 |
| **RV-003** | `Must-fix` | §4 WP 分割 | `agent_drivers` が WP-2/WP-3 に分割され、`agent_acp` が `agent_decision` に依存するため Wave 完了時点で単独コンパイル不能になる箇所があった | **採用・反映済み**: パッケージ依存 DAG に合わせ `WP-1`（wire/kernel） → `WP-2`（`agent_drivers` 全域） → `WP-3`（`agent_decision`）∥`WP-4a`（`agent_runtime` + `agent_growth` + `agent_workbench`） → `WP-4b`（`agent_acp`） → `WP-5`（`mise run check`）の 5 Wave 構成へ再編 |
| **RV-004** | `Suggest` | `[D-3204]` | `ProviderModelsConfig.effectiveMaxConcurrentRequests` が非組み込みプロバイダで `isLocal ? 1 : 4` を返す契約を明記すると実装ブレを防げる | **採用・反映済み**: `[D-3204]` に `defaultMaxConcurrentRequests(provider, isLocal: isLocal)` 経由で `isLocal ? 1 : 4` を返す旨を明記 |
| **RV-005** | `Suggest` | `LlmContextFramePreparer` | `LlmContextFramePreparer.syncPostLoadLocalOllamaWindow` の動的ローカル `openai-compat` 対応 | **見送り（任意改善・ゲート外）**: 現行の組み込み `openai-compat` でも対象外（`local-ollama` 専用）であり REQ-01〜07 の合意範囲外のため、今回スコープでは見送りとして記録 |

### 変更履歴
- `r1`（2026-12-27、基準親コミット `30be3fe5`）: 初版作成（Lv.3 `architect`）。
- `r2`（2026-12-27、基準親コミット `30be3fe5`）: Lv.3 `reviewer` 所見 `RV-001`〜`RV-005` を反映（`const Map`/`const Set` 非 `const` 化、`DecisionSystemService` 含む `providerBaseUrls` 配線明記、Dart パッケージ依存に沿った `WP-1`〜`WP-5` / `WP-4a`・`WP-4b` 再編、`effectiveMaxConcurrentRequests` 明記）。
