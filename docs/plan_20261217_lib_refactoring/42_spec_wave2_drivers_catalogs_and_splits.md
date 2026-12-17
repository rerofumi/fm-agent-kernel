# Wave 2 詳細設計仕様書 — `packages/agent_drivers` LLM カタログ戦略化・非 LLM ドライバ分割・永続フィールド同期

- **プラン**: `docs/plan_20261217_lib_refactoring/`
- **対象要求 ID**: `REQ-04`, `REQ-05`（および `[D-1912]` における `REQ-03` 連携）
- **割当設計項目 ID**: `[D-1907]` 〜 `[D-1912]`
- **基準ソース版**: Git `HEAD` `503ba4c1cba242646ae194ce47cbd29fc98279f6`
- **関連文書**:
  - 要求正本: `docs/plan_20261217_lib_refactoring/30_requirement.md`
  - Wave 1 基盤仕様（`BoardCard` 分割等）: `docs/plan_20261217_lib_refactoring/42_spec_wave1_foundation_wire_kernel_domain.md`（`[D-1906]`）

---

## 1. Wave 2 設計方針と `packages/agent_drivers` 互換性・排他制約

Wave 2 はホスト I/O・外部 LLM プロバイダ・Jujutsu VCS・Win32 Job Object・スキル・セッション永続化を担う `packages/agent_drivers` を対象とし、プロバイダ／モデル系統ルールの宣言的カタログ集約と 1,000 行級ドライバファイルの単一責務分割を行う。

全設計項目 `[D-1907]` 〜 `[D-1912]` は以下の不変条件を厳守する。

1. **6 つの公開バレルの完全維持**:
   - `lib/agent_drivers.dart`, `lib/fs_jj_drivers.dart`, `lib/llm_drivers.dart`, `lib/mcp_drivers.dart`, `lib/skill_drivers.dart`, `lib/web_drivers.dart` から現在公開されている全シンボルを維持する。
2. **テスト直接 `src/` import パス 9 本の 100% 維持**:
   - `lib/src/common/{atomic_file_writer,ip_address_guard,shell_tokenizer,utf8_text_guard,yaml_frontmatter_parser}.dart`（5 ファイル、`packages/agent_drivers/test/common_foundation_test.dart` が直接 import。なお `host_path_utils.dart` と `win32_job_object.dart` も公開バレル経由で完全維持）
   - `lib/src/llm/{llm_env_loader,model_catalog_service,models_config,open_ai_compat_driver}.dart`（4 ファイル）
   - これら 9 ファイルのパス・公開クラス・公開メソッドは移動・改名せず、そのまま維持する。
3. **`E3-2` Jujutsu 直列化ミューテックス境界**:
   - `packages/agent_drivers/lib/src/jj/jj_driver.dart` 内の単一 `final AsyncMutex _mutex`（リポジトリ単位 `JjRepositoryLockRegistry` 共有ミューテックス）宣言を維持する。分割後の `JjMainlineCardIntegrator` / `JjPlanSquashOps` / `JjCliRunner` に別個の `AsyncMutex` を新設してはならず、すべてのミューテーション操作は `JjDriver` の `_mutex.synchronized` ロック下で実行する。

---

## 2. LLM プロバイダ戦略・モデル系統カタログ・共通コーデック・ドライバ分割設計（`REQ-04`）

### [D-1907] `LlmProviderStrategy` とモデル系統別宣言的スペック表（`ModelFamilySpec`）への集約

- **対応要求 ID**: `REQ-04`

#### ① 現状課題と対象ファイル
1. **7 プロバイダ分岐と BaseURL 引数バケツリレーの散在**:
   - 7 つの `LlmProviderId`（`openrouter`, `openai`, `gemini`, `ollamaCloud`, `localOllama`, `openaiCompat`, `nousPortal`）ごとのエンドポイント仕様、既定同時実行数（ローカル `1` vs クラウド `4`）、ローカル／クラウドタイムアウト選択、モデル一覧取得 HTTP ヘッダ＆JSON パース規則、コンテキスト窓プローブ戦略、既定 `LlmDriver` 生成が `provider_endpoint_registry.dart`, `model_catalog_service.dart`, `context_window_resolver.dart`, `llm_router.dart` に個別の `switch (provider)` として分散している。
2. **モデル名プレフィックス知識の 6 ファイル分散**:
   - モデル系統（`gpt-5*`, `gpt-6*`, `o1/o3/o4`, `gemini-2.5*`, `gemini-3*`, `anthropic/*`, `qwen*`, `gemma4*`, `deepseek*`, `whisper-*`, `embed*` 等）に関する知識が、`ReasoningEffortMapper`（推論段階＆ワイヤ表現）、`VisionCapabilityResolver.resolveStaticFamily`（画像入力可否）、`GatewayExplicitCachePolicy`（トップレベル `cache_control` 対応）、`GeminiDriver.resolveMinCacheTokens`（`flash` `1024` / `pro` `2048`）、`ContextWindowResolver._resolveOpenAi`（既定コンテキスト長）、`ModelCatalogService`（非チャットモデル除外プレフィックス）に個別ハードコードされている。
3. **対象ファイル**:
   - 新規: `packages/agent_drivers/lib/src/llm/model_family_catalog.dart`
   - 新規: `packages/agent_drivers/lib/src/llm/llm_provider_strategy.dart`
   - 更新: `packages/agent_drivers/lib/src/llm/{provider_endpoint_registry,model_catalog_service,context_window_resolver,reasoning_effort_mapper,vision_capability_resolver,gateway_cache_policy,gemini_driver,llm_router}.dart`
   - 更新: `packages/agent_drivers/lib/llm_drivers.dart`

#### ② 変更後のファイル構成・クラス／主要メソッド IF・データフロー

1. **`lib/src/llm/model_family_catalog.dart`（宣言的モデル系統スペック表）**:
   モデル名（小文字正規化済み bare model ID または `vendor/model` ID）に対する静的ルールを単一テーブル `ModelFamilyCatalog` に集約する。

   ```dart
   /// Declarative capability and default limit specification for a model family ([D-1907]).
   final class ModelFamilySpec {
     const ModelFamilySpec({
       required this.familyId,
       this.providerScope,
       required this.matchesModel,
       this.supportedEfforts,
       this.openAiReasoningSummaryMode = OpenAiReasoningSummaryMode.none,
       this.geminiThinkingWireKind = GeminiThinkingWireKind.none,
       this.ollamaThinkWireKind = OllamaThinkWireKind.none,
       this.staticVisionSupported,
       this.defaultContextWindowTokens,
       this.minExplicitCacheTokens,
       this.supportsGatewayTopLevelCacheControl = false,
       this.isExcludedNonChatModel = false,
     });

     final String familyId;
     final Set<LlmProviderId>? providerScope;
     final bool Function(String lowerModel) matchesModel;
     final Set<ReasoningEffort>? supportedEfforts;
     final OpenAiReasoningSummaryMode openAiReasoningSummaryMode;
     final GeminiThinkingWireKind geminiThinkingWireKind;
     final OllamaThinkWireKind ollamaThinkWireKind;
     final bool? staticVisionSupported;
     final int? defaultContextWindowTokens;
     final int? minExplicitCacheTokens;
     final bool supportsGatewayTopLevelCacheControl;
     final bool isExcludedNonChatModel;
   }

   /// Single source of truth for static model-family capabilities and exclusions ([D-1907]).
   abstract final class ModelFamilyCatalog {
     /// Returns `true` if [modelId] matches a non-chat exclusion prefix/substring
     /// (`whisper-`, `tts-`, `-tts`, `-realtime`, `-transcribe`, `:batch`, `embed`, `rerank`, `moderation`, `dall-e`, `gpt-image`, `sora`, `babbage`, `davinci`).
     static bool isExcludedNonChatOpenAiFamily(String modelId);

     /// Resolves OpenAI / Gemini / Ollama static reasoning capabilities & wire mode.
     static ModelFamilySpec? lookupReasoningSpec(LlmProviderId provider, String bareModel);

     /// Resolves static vision capability (`true`, `false`, or `null` when dynamic probe/default applies).
     static bool? lookupStaticVisionCapability(LlmProviderId provider, String bareModel);

     /// Resolves OpenAI static fallback context window (`gpt-4.1` -> 1047576, `gpt-6` -> 272000, `o1/o3/o4/gpt-5` -> 200000, `gpt-4o/4-turbo` -> 128000).
     static int? lookupStaticContextWindow(LlmProviderId provider, String bareModel);

     /// Resolves Gemini minimum explicit cache tokens (`flash` -> 1024, `pro`/default -> 2048).
     static int lookupGeminiMinCacheTokens(String bareModel);

     /// Resolves whether a gateway model (`anthropic/*`, explicit `qwen/*` prefixes) accepts top-level `cache_control`.
     static bool supportsGatewayTopLevelCacheControl(String rawOrBareModel);
   }
   ```
   - `ReasoningEffortMapper`, `VisionCapabilityResolver.resolveStaticFamily`, `GatewayExplicitCachePolicy.supportsTopLevelCacheControl`, `GeminiDriver.resolveMinCacheTokens`, `ContextWindowResolver`, `ModelCatalogService` は既存の公開メソッドシグネチャを維持したまま `ModelFamilyCatalog` の参照へ置き換える。これにより新モデル系統（例: 新世代 GPT / Gemini / Qwen モデル）追加時の変更箇所が `model_family_catalog.dart` 1 ファイルに局所化される。

2. **`lib/src/llm/llm_provider_strategy.dart`（プロバイダ別戦略オブジェクトと BaseURL 束ね値オブジェクト）**:

   ```dart
   /// Bundles optional per-provider base URL overrides while preserving legacy named parameters ([D-1907]).
   final class ProviderBaseUrlOverrides {
     const ProviderBaseUrlOverrides({
       this.openRouterBaseUrl,
       this.openAiBaseUrl,
       this.geminiBaseUrl,
       this.ollamaCloudBaseUrl,
       this.localOllamaBaseUrl,
       this.openAiCompatBaseUrl,
       this.nousPortalBaseUrl,
     });

     final String? openRouterBaseUrl;
     final String? openAiBaseUrl;
     final String? geminiBaseUrl;
     final String? ollamaCloudBaseUrl;
     final String? localOllamaBaseUrl;
     final String? openAiCompatBaseUrl;
     final String? nousPortalBaseUrl;

     String? forProvider(LlmProviderId provider);
   }

   /// Encapsulates per-provider endpoint defaults, concurrency, catalog parsing,
   /// context-window probing, and default driver construction ([D-1907]).
   abstract class LlmProviderStrategy {
     const LlmProviderStrategy();

     LlmProviderId get providerId;
     ProviderEndpointSpec get endpointSpec;
     int get defaultMaxConcurrency; // 1 for localOllama & openaiCompat; 4 for cloud providers
     bool get usesLocalTimeout;     // true for localOllama & openaiCompat

     String resolveEffectiveBaseUrl({
       required Map<String, String> environment,
       ProviderBaseUrlOverrides overrides = const ProviderBaseUrlOverrides(),
     });

     /// Builds request URI and headers for `ModelCatalogService.listModels`.
     ({Uri uri, Map<String, String> headers})? buildCatalogRequest({
       required String baseUrl,
       required String? apiKey,
     });

     /// Parses provider-specific catalog JSON into sorted `CatalogModelEntry` items.
     List<CatalogModelEntry> parseCatalogResponse(Map<String, dynamic> json);

     /// Probes provider-specific dynamic model metadata for context window tokens (or returns `null`).
     Future<int?> probeContextWindowTokens({
       required String bareModel,
       required String baseUrl,
       required String? apiKey,
       required LlmHttpTransport transport,
       required Duration timeout,
     });

     /// Creates the default `LlmDriver` when credentials/endpoints are available.
     LlmDriver? createDefaultDriver({
       required String baseUrl,
       required String? apiKey,
       required LlmHttpTransport transport,
       required LlmTimeoutConfig timeouts,
       required SecretRedactor redactor,
     });
   }

   abstract final class LlmProviderRegistry {
     static LlmProviderStrategy strategyFor(LlmProviderId id);
     static List<LlmProviderStrategy> get allStrategies;
   }
   ```
   - `LlmRouter.withDefaults`, `ModelCatalogService`, `ContextWindowResolver` は既存の 7 個の `*BaseUrl` 名前付き引数をそのまま維持し、コンストラクタ冒頭で `ProviderBaseUrlOverrides(...)` に変換して `LlmProviderRegistry.strategyFor(provider)` へ委譲する。任意で `ProviderBaseUrlOverrides? baseUrlOverrides` も受け取れるようにし、内部バケツリレーを解消する。

#### ③ エラー時・キャンセル時・状態失効時の振る舞い
- **カタログ取得・コンテキスト窓プローブ失敗時の非致命フォールバック**:
  - `ModelCatalogService.listModels` は API キー未設定時や HTTP 非 200／タイムアウト／JSON パース失敗時も既存の `CatalogFetchResult` エラー契約を維持し、未捕捉例外でデーモンをクラッシュさせない。
  - `ContextWindowResolver.resolve` は動的プローブ（OpenRouter `/models`、Gemini `/models/{model}`、Ollama `/api/show`、OpenAI `/models`）がタイムアウトまたは失敗した場合、`ModelFamilyCatalog.lookupStaticContextWindow` → `defaultFallbackContextTokens`（`32768`）の順で確実にフォールバックし、解決値に安全上限クランプと `safetyMarginRatio` を適用する。

#### ④ 公開バレル／`src/` パス／純粋性テスト互換
- `packages/agent_drivers/lib/llm_drivers.dart`（およびそれを再エクスポートする `lib/agent_drivers.dart`）から `model_family_catalog.dart` と `llm_provider_strategy.dart` を公開する。
- テストが直接 import している `lib/src/llm/{llm_env_loader,model_catalog_service,models_config,open_ai_compat_driver}.dart` のファイルパスと既存コンストラクタ引数（7 個の `*BaseUrl` を含む）は 100% 維持する。

#### ⑤ `30_requirement.md` の受入条件を確かめる具体的な確認手順（`E1` / `E3`）
- **`E1`**:
  - `packages/agent_drivers/test/` に `model_family_catalog_test.dart` と `llm_provider_strategy_test.dart` を追加し、全 7 プロバイダの既定同時実行数・エンドポイント解決・カタログ応答パース、および既存 `ReasoningEffortMapper` / `VisionCapabilityResolver` / `ContextWindowResolver` / `ModelCatalogService` / `LlmRouter` テスト全件との出力完全一致を検証する。
  - `mise run analyze` および `dart test packages/agent_drivers` が exit code `0` で通過することを確認する。
- **`E3`**:
  - モデル系統プレフィックス判定が `model_family_catalog.dart` に一元化され、各リゾルバ／マッパから重複リストが除去されていることをコード照合で確認する。

---

### [D-1908] `LlmWireJsonCodec` と `GatewayOpenAiCompatDriver` 共通中間基底への集約

- **対応要求 ID**: `REQ-04`

#### ① 現状課題と対象ファイル
1. **非ストリーミング JSON デコード＆ツール引数 JSON デコードの 5 重実装**:
   - UTF-8 バイトストリームを結合して `jsonDecode` + `Map<String, dynamic>` 検証を行い失敗時に `SecretRedactor` 適用済みの `LlmDriverException(reason: 'INVALID_RESPONSE_FORMAT', ...)` を送出する処理、およびツール呼び出し `arguments` 文字列を `Map<String, dynamic>` にデコードし失敗時に `LlmDriverException(reason: 'INVALID_TOOL_ARGUMENTS', ...)` を送出する処理が、`open_ai_compat_driver.dart`, `gemini_driver.dart`, `openai_driver.dart`, `llm_sse_decoder.dart`（`StreamingChatAccumulator`）, `ollama_driver.dart` に重複している。
2. **`OpenRouterDriver` と `NousPortalDriver` のゲートウェイ注入ロジック重複**:
   - `openrouter_driver.dart` と `nous_portal_driver.dart` はともに `OpenAiCompatDriver` を継承し、① `request.sessionId` 非空時の `x-session-id` HTTP ヘッダ注入、② リクエストボディへの `'session_id'` 注入、③ `GatewayExplicitCachePolicy.shouldInjectTopLevelCacheControl` 成立時のトップレベル `'cache_control': const <String, dynamic>{'type': 'ephemeral'}` 注入を重複実装している。
3. **対象ファイル**:
   - 新規: `packages/agent_drivers/lib/src/llm/llm_wire_json_codec.dart`
   - 新規: `packages/agent_drivers/lib/src/llm/gateway_open_ai_compat_driver.dart`
   - 更新: `packages/agent_drivers/lib/src/llm/{open_ai_compat_driver,openrouter_driver,nous_portal_driver,llm_sse_decoder,ollama_driver,gemini_driver,openai_driver}.dart`
   - 更新: `packages/agent_drivers/lib/llm_drivers.dart`

#### ② 変更後のファイル構成・クラス／主要メソッド IF・データフロー

1. **`lib/src/llm/llm_wire_json_codec.dart`**:
   秘密情報漏洩防止（`SecretRedactor`）を組み込んだ共通ワイヤ JSON デコーダを提供する。

   ```dart
   /// Shared UTF-8 JSON object & tool-call argument decoder for LLM wire drivers ([D-1908]).
   final class LlmWireJsonCodec {
     const LlmWireJsonCodec._();

     /// Collects [byteStream], decodes UTF-8 JSON, and validates a root JSON object.
     /// Throws `LlmDriverException(code: SyscallErrorCode.eio, reason: 'INVALID_RESPONSE_FORMAT', recoverable: true)` on failure.
     static Future<Map<String, dynamic>> decodeResponseJsonObjectStream(
       Stream<List<int>> byteStream, {
       required String providerLabel,
       required SecretRedactor redactor,
     });

     /// Decodes a raw JSON string into a root `Map<String, dynamic>`.
     static Map<String, dynamic> decodeResponseJsonObjectString(
       String rawBody, {
       required String providerLabel,
       required SecretRedactor redactor,
     });

     /// Decodes tool/function call `arguments` (`Map` or JSON `String`; empty/blank string -> `{}`).
     /// Throws `LlmDriverException(code: SyscallErrorCode.einval, reason: 'INVALID_TOOL_ARGUMENTS', recoverable: true)`
     /// when decoding fails or produces a non-object value.
     static Map<String, dynamic> decodeToolArgumentsObject(
       Object? rawArguments, {
       required String toolName,
       required SecretRedactor redactor,
       bool allowEmptyAsEmptyMap = true,
     });
   }
   ```

2. **`lib/src/llm/gateway_open_ai_compat_driver.dart`**:
   `OpenAiCompatDriver` を継承し、`OpenRouterDriver` と `NousPortalDriver` の共通ゲートウェイ拡張（セッション親和性ヘッダ／ボディと明示的プロンプトキャッシュ制御）を担う抽象中間基底クラスを定義する。

   ```dart
   /// Shared intermediate base class for OpenAI-compatible cloud gateways
   /// (`OpenRouterDriver`, `NousPortalDriver`) ([D-1908]).
   abstract class GatewayOpenAiCompatDriver extends OpenAiCompatDriver {
     GatewayOpenAiCompatDriver({
       required super.providerId,
       required super.baseUrl,
       super.apiKey,
       super.chatPath = '/chat/completions',
       super.transport,
       super.timeouts,
       super.redactor,
       super.allowEmptyChoices = false,
     });

     @override
     @mustCallSuper
     Map<String, String> buildHeaders(LlmDriverRequest request) {
       final headers = super.buildHeaders(request);
       final sid = request.sessionId;
       if (sid != null && sid.isNotEmpty) {
         headers['x-session-id'] = sid;
       }
       return headers;
     }

     @override
     @mustCallSuper
     Map<String, dynamic> buildRequestBody(LlmDriverRequest request) {
       final body = super.buildRequestBody(request);
       final sid = request.sessionId;
       if (sid != null && sid.isNotEmpty) {
         body['session_id'] = sid;
       }
       if (GatewayExplicitCachePolicy.shouldInjectTopLevelCacheControl(
         model: request.model,
         messages: request.frame.messages,
       )) {
         body['cache_control'] = const <String, dynamic>{'type': 'ephemeral'};
       }
       return body;
     }
   }
   ```
   - `OpenRouterDriver extends GatewayOpenAiCompatDriver` は `super.buildHeaders` / `super.buildRequestBody` を呼んだ上で、OpenRouter 固有の App Attribution ヘッダ（`HTTP-Referer`, `X-OpenRouter-Title`, `X-OpenRouter-Categories`）と `reasoning: {'effort': ...}` / `reasoning_details` 再生のみを記述する。
   - `NousPortalDriver extends GatewayOpenAiCompatDriver` は `super.buildHeaders` / `super.buildRequestBody` を呼んだ上で、Nous Portal 固有の `reasoning_content` / `reasoning_details` 再生のみを記述する。
   - `LocalOpenAiCompatDriver` は引き続き `OpenAiCompatDriver` を直接継承するため、ローカルサーバに不要な `cache_control` や `x-session-id` が混入することはない。

#### ③ エラー時・キャンセル時・状態失効時の振る舞い
- **不正 JSON 応答・壊れたツール引数に対する秘密情報保護**:
  - プロバイダが HTML エラーページや途中切断された JSON を返した場合、または LLM が構文エラーのツール引数 JSON を生成した場合、`LlmWireJsonCodec` は例外メッセージや詳細スニペットを生成する前に必ず `redactor.redactString(...)` を通し、`recoverable: true` の `LlmDriverException` として上位リトライ／自己修復ループへ伝達する。

#### ④ 公開バレル／`src/` パス／純粋性テスト互換
- `GatewayOpenAiCompatDriver` は `OpenAiCompatDriver` のサブクラスであるため、`driver is OpenAiCompatDriver` の型判定および `lib/src/llm/open_ai_compat_driver.dart` へのテスト直接 import は 100% 互換を維持する。
- `llm_wire_json_codec.dart` と `gateway_open_ai_compat_driver.dart` を `lib/llm_drivers.dart` に export する。

#### ⑤ `30_requirement.md` の受入条件を確かめる具体的な確認手順（`E1` / `E3`）
- **`E1`**:
  - `packages/agent_drivers/test/` に `llm_wire_json_codec_test.dart` と `gateway_open_ai_compat_driver_test.dart` を追加し、非オブジェクト JSON・不正 UTF-8・空文字列ツール引数・壊れたツール引数 JSON（秘密文字列マスク確認）・`x-session-id` / `session_id` / `cache_control` 注入条件（Anthropic/Qwen モデル＋最小トークン閾値）を検証する。
  - 既存の OpenRouter / NousPortal / OpenAICompat / Ollama / Gemini / OpenAI ドライバテスト全件が `dart test packages/agent_drivers` で通過することを確認する。
- **`E3`**:
  - `OpenRouterDriver` と `NousPortalDriver` から重複した `x-session-id` / `session_id` / `cache_control` 注入ブロックが除去され、`GatewayOpenAiCompatDriver` に一元化されていることを照合する。

---

### [D-1909] `LlmChatSyscallExecutor`（単一終端監査出力）・`GeminiDriver`・`OpenAiDriver` の責務分割

- **対応要求 ID**: `REQ-04`

#### ① 現状課題と対象ファイル
1. **`llm_chat_syscall_executor.dart`（961 行）の複合オーケストレーションと 7 箇所の `_logLlmIoAudit` 分散**:
   - `LlmChatSyscallExecutor.execute` 内に、① コンテキスト窓解決＆`ContextPager.refreshAndPrepareFrame`＋Case A（直接 `messages` オーバーライド時の Segment 2 差分一時注入・失敗時ロールバック）vs Case B（標準 Segment 1 追記）の準備、② Vision 事前検査＆`WebResearcher` メディア拒否＆`MediaBlobStore` バイト解決、③ `ProviderExecutionQueue` リース取得＋`LlmRetryPolicy` バックオフ再試行＋`PromptCacheMissMonitor` 監視、④ 7 つの早期 `return` 経路ごとに個別呼び出しされている `_logLlmIoAudit(...)` が同居しており、将来の経路追加時に Case A ロールバック漏れや `LlmIoAuditRecord` 出力漏れを起こしやすい。
2. **`gemini_driver.dart`（1,055 行）のキャッシュ状態機械とワイヤ変換の同居**:
   - Gemini Explicit Caching（`/cachedContents` の SHA-256 キー導出、最小トークン閾値、single-flight `_inFlightCreates`、ネガティブキャッシュ `_rejectedKeys`、TTL 更新 `PATCH`、LRU 退避 `DELETE`、404/400 無効化、`dispose` 全削除）と、Gemini 固有のリクエスト／レスポンス変換（連続 `tool` ロールの単一 `user` ターン合体、`sanitizeSchemaForGemini`、`thoughtSignature` 結合、SSE チャンク解析）が単一クラスに混在している。
3. **`openai_driver.dart`（918 行）の Responses API ワイヤ構築と SSE ストリームパーサの同居**:
   - OpenAI Responses API（`/responses`）の入力アイテム変換（`stripReasoningReplay`、`detail: 'high'` 画像変換、`call_id` エイリアスマッピング、usage 抽出）と、SSE イベント状態機械（`response.output_item.*`, `response.function_call_arguments.*`, `response.completed` ハイドレーション、EOF フォールバック）が単一ファイルに混在している。
4. **対象ファイル**:
   - `LlmChatSyscallExecutor` 分割:
     - 新規: `packages/agent_drivers/lib/src/llm/llm_context_frame_preparer.dart`
     - 新規: `packages/agent_drivers/lib/src/llm/llm_media_input_resolver.dart`
     - 新規: `packages/agent_drivers/lib/src/llm/llm_queued_retry_invoker.dart`
     - 更新: `packages/agent_drivers/lib/src/llm/llm_chat_syscall_executor.dart`
   - `GeminiDriver` 分割:
     - 新規: `packages/agent_drivers/lib/src/llm/gemini_explicit_cache_manager.dart`
     - 新規: `packages/agent_drivers/lib/src/llm/gemini_wire_codec.dart`
     - 更新: `packages/agent_drivers/lib/src/llm/gemini_driver.dart`
   - `OpenAiDriver` 分割:
     - 新規: `packages/agent_drivers/lib/src/llm/openai_responses_wire_codec.dart`
     - 新規: `packages/agent_drivers/lib/src/llm/openai_responses_stream_parser.dart`
     - 更新: `packages/agent_drivers/lib/src/llm/openai_driver.dart`
   - 更新: `packages/agent_drivers/lib/llm_drivers.dart`

#### ② 変更後のファイル構成・クラス／主要メソッド IF・データフロー

1. **`LlmChatSyscallExecutor` の 4 モジュール構成と単一終端 `LlmIoAuditRecord` 出力**:
   - **`llm/llm_context_frame_preparer.dart`**:
     - `CaseAPageDeltaTransaction`: Case A（`overrideMessages != null`）で `pcb.memory.ephemeralSegment.pageDirectoryText` を一時差し替えた際のスナップショットを保持し、`commit(ContextPager pager, ContextMemorySegments memory)` または冪等な `rollback()` を提供する（未 `commit` のまま `disposeRollbackIfUncommitted()` が呼ばれれば確実に元の `pageDirectoryText` を復元し `notifiedPageDirectoryStates` を汚染しない）。
     - `LlmContextFramePreparer`: `prepareFrame(...)` で `ContextWindowResolver.resolve` → `ContextPager.refreshAndPrepareFrame` → Case A / Case B 分岐 → `CanonicalIrProjector.project` を実行し、`PreparedLlmFrame`（`ProjectedPromptFrame`, `PagingStats`, `CaseAPageDeltaTransaction?`, `resolvedMaxContextTokens`）を返す。
   - **`llm/llm_media_input_resolver.dart`**:
     - `LlmMediaInputResolver`:
       - `checkVisionPreflight(...)`: `activeImages` が存在する場合に `pcb.profile == ProcessProfileId.webResearcher` なら `EPERM: MEDIA_ACCESS_DENIED` を、`VisionCapabilityResolver.supportsVision` が `false` なら `EINVAL: VISION_UNSUPPORTED_BY_MODEL` を返す。
       - `resolveMediaBlobs(...)`: `MediaBlobStore.readBlobBytes` で `Map<String, Uint8List>` を解決する（`WebResearcher` 再検査およびストア未設定時 `EIO: MEDIA_BLOB_STORE_UNAVAILABLE` を含む）。
   - **`llm/llm_queued_retry_invoker.dart`**:
     - `LlmQueuedRetryInvoker`: `ProviderExecutionQueue.acquire`（キャンセル競合付き、`finally` で確実な `lease.release()`）、`LlmRetryPolicy` 指数バックオフ再試行ループ、ストリームチャンク／思考デルタ通知、および `PromptCacheMissMonitor.inspectAndRecord` によるテレメトリ付与を担う。
   - **`llm/llm_chat_syscall_executor.dart` の単一終端監査構造**:
     - 引数基本検証と `maxContextTokens` 事前上限検査（既存の `llmSeq` 採番前エラー）を通過した直後に `final currentLlmSeq = ++_llmSeqCounter;` と `CaseAPageDeltaTransaction? caseATx;` および監査結果ホルダ `_LlmAuditAttemptState auditState` を初期化する。
     - 以降の全ステップ（Vision 事前検査、フレーム準備、`beforeLlmCall` Hook、メディア Blob 解決、ドライバ呼び出し＆リトライ、クォータ事後計上、`afterLlmCall` Hook、Case B 応答ターン追記＆Case A `caseATx.commit`）を **単一の `try { ... } finally { caseATx?.disposeRollbackIfUncommitted(); await _emitTerminalLlmIoAudit(auditState); }`** ブロックで囲む。これにより、従来 7 箇所に散在していた `_logLlmIoAudit` 呼び出しが **1 箇所の終端出力** に統合される。

2. **`GeminiDriver` の 3 モジュール構成**:
   - **`llm/gemini_explicit_cache_manager.dart`**:
     - `GeminiCachedContentEntry`（既存公開クラス、再エクスポート維持）
     - `GeminiExplicitCacheManager`: Segment 0 プレフィックスの SHA-256 キャッシュキー計算、`ModelFamilyCatalog.lookupGeminiMinCacheTokens` による最小トークン判定、`_entriesByKey`、single-flight `_inFlightCreates`、ネガティブキャッシュ `_rejectedKeys`（HTTP 400 時 5 分・HTTP 429 時 60 秒再試行抑止）、TTL 残量閾値での `PATCH` 更新、`maxEntries` 超過時の LRU 退避 `DELETE`、`invalidateKey(String key)`、`dispose()` 時の全キャッシュ `DELETE` を担当する。
   - **`llm/gemini_wire_codec.dart`**:
     - `GeminiWireCodec`: `buildRequestBody`（`cachedContentName != null` 時の `systemInstruction` / `tools` / `toolConfig` 省略、連続 `ProjectedRole.tool` メッセージの単一 `user` `functionResponse` ターンへの合体、メディア `inlineData` 構築、`ModelFamilyCatalog` 連携の `thinkingConfig` 付与）、`sanitizeSchemaForGemini`、および `LlmWireJsonCodec` を使った非ストリーミング／SSE レスポンス解析（`thought: true` パート・`thoughtSignature` の `rawReasoningDetails` 保全）を担当する。
   - **`llm/gemini_driver.dart`**:
     - `GeminiDriver` 公開 API（コンストラクタ、`complete`, `buildRequestBody`, `sanitizeSchemaForGemini`, `resolveMinCacheTokens`, `resolveEndpoint`, `resolveCachedContentsEndpoint`, `resolveCachedContentResourceEndpoint`, `dispose`, `close`）を維持し、`cachedContent` 利用時に HTTP `404` または `400` が返った場合の **1 回限りのキャッシュ無効化＋インラインフォールバック再送** をオーケストレートする。

3. **`OpenAiDriver` の 3 モジュール構成**:
   - **`llm/openai_responses_wire_codec.dart`**:
     - `OpenAiResponsesWireCodec`: `buildTools`, `buildRequestBody`（`stripReasoningReplay` フラグ対応、`input_image` `detail: 'high'` エンコード、`openai-responses-v1` 暗号化推論アイテムの verbatim 再生と `call_id` エイリアスマッピング、`ReasoningEffortMapper` による `reasoning` パラメータ構築）、`extractUsage`, `hasReplayedReasoningItem` を担当する。
   - **`llm/openai_responses_stream_parser.dart`**:
     - `OpenAiResponsesStreamParser`: `parseResponsesSseStream`（`response.output_text.delta`, `response.reasoning_summary_text.delta`, `response.output_item.added/done`, `response.function_call_arguments.delta/done`, `response.completed`, `error`/`response.failed` 処理、`LlmWireJsonCodec.decodeToolArgumentsObject` 利用、ストリーム途中終了時の `_hydrateMissingFromOutput` 補完）および `parseNonStreamingResponse` を担当する。
   - **`llm/openai_driver.dart`**:
     - `OpenAiDriver` 公開 API（コンストラクタ、`complete`, `isReasoningModel`, `buildTools`, `buildRequestBody`, `extractUsage`, `parseResponsesSseStream`, `mapHttpError`, `close`）を維持し、再生した暗号化推論アイテム起因で HTTP `400`（`invalid_encrypted_content` 等）が返った場合の **`stripReasoningReplay: true` 1 回限り自動フォールバック再送** をオーケストレートする。

#### ③ エラー時・キャンセル時・状態失効時の振る舞い
- **Case A ロールバックと反クォータ回避（Anti-Quota-Evasion）の絶対保証**:
  - `LlmChatSyscallExecutor` で `beforeLlmCall` Hook 拒否、メディア読込失敗、429/5xx リトライ枯渇、キャンセル、または `afterLlmCall` Hook 拒否が発生した場合、`finally` で `caseATx.disposeRollbackIfUncommitted()` が必ず走り、Segment 2 の `pageDirectoryText` と `notifiedPageDirectoryStates` は呼び出し前の状態へ正確に巻き戻る。
  - ドライバ呼び出しが成功して実トークンを消費した後に `afterLlmCall` Hook が拒否した場合は、現行仕様どおり `pcb.quota.recordUsage(...)` を先に計上してから拒否結果を返し、かつ終端 `LlmIoAuditRecord` にも実消費 usage を記録する。
- **`ProviderExecutionQueue` リース解放とキャンセル即時応答**:
  - キュー待機中またはバックオフ待機中に `CancellationToken` が発火した場合、タイマ／待機 Future を即座に解除して `ECANCELLED` を返し、獲得済みセマフォリースは `finally` で漏れなく解放する（デッドロック・スロット枯渇防止）。
- **プロバイダ側状態失効（Gemini キャッシュ 404/400・OpenAI 暗号化推論 400）時の透過フォールバック**:
  - Gemini `cachedContent` がサーバ側期限切れ等で `404`/`400` を返した際は当該キャッシュキーを即時無効化して `cachedContent` なしリクエストで 1 回だけ透過再送する。OpenAI `/responses` が `400`（`invalid_encrypted_content`）を返した際は `stripReasoningReplay: true` で 1 回だけ透過再送する。いずれも無限再帰は発生しない。

#### ④ 公開バレル／`src/` パス／純粋性テスト互換
- `gemini_driver.dart` から `GeminiCachedContentEntry` を再エクスポートし、`GeminiDriver` / `OpenAiDriver` / `LlmChatSyscallExecutor` の既存公開静的メソッド・インスタンスメソッドをすべて委譲ラッパとして維持する。
- 新設 7 ファイルを `lib/llm_drivers.dart` に export する。

#### ⑤ `30_requirement.md` の受入条件を確かめる具体的な確認手順（`E1` / `E3`）
- **`E1`**:
  - `packages/agent_drivers/test/` の既存 `llm_chat_syscall_executor` / `gemini_driver` / `openai_driver` テスト一式に加え、分離した各サブコンポーネント（`LlmContextFramePreparer` の Case A ロールバック、全失敗経路での `LlmIoAuditRecord` 1 回出力、`GeminiExplicitCacheManager` の single-flight / ネガティブ TTL / 404 フォールバック、`OpenAiResponsesStreamParser` の SSE 復元と 400 フォールバック）の単体テストを実行し、`mise run analyze` と `dart test packages/agent_drivers` が通過することを確認する。
- **`E3`**:
  - `llm_chat_syscall_executor.dart` 内の `auditLogger?.logLlmIo` 呼び出しが単一終端ヘルパ 1 箇所に集約されていることをコード照合で確認する。

---

## 3. 非 LLM ドライバ分割・重複解消・`BoardCardMarkdownCodec` 同期設計（`REQ-05`, `REQ-03`）

### [D-1910] `JjMainlineMergeOps` の 2 分割と `JjCliRunner` 共通ヘルパへの重複集約

- **対応要求 ID**: `REQ-05`

#### ① 現状課題と対象ファイル
1. **`jj_mainline_merge_ops.dart`（1,465 行）の 2 大ワークフロー同居**:
   - カード単位の本線統合・未着手カード最新化（`integrateCardIntoMainlineLocked`［Cases 1a/1b/1c/1d＋Pattern B-1 コンフリクト隔離］、`rebaseUnstartedCardToLatestMainlineLocked`）と、プラン完了時の複数カード一括履歴圧縮（`preflightPlanSquashLocked`［Guard 1 トポロジ検証・Guard 2 コンテンツ等価検証］、`executePlanSquashLocked`［`90_status.md` 折り畳み込み］）が 1 ファイルに同居している。
2. **Jujutsu 操作パターンの複数ファイル間重複**:
   - **コンフリクトファイル一覧取得の 3 重実装**: `JjCliRunner.readConflictedFiles`, `JjStackedMergeOps.inspectConflictsNonDestructiveLocked`, `GrowthRevertDriver._inspectConflicts` が同じ `\x1f` 区切りテンプレートで `conflict_files` をパースしている。
   - **新規生成子リビジョン `change_id` 特定パターンの 3 重実装**: 操作前の `children(<rev>)` 集合と操作後の `children(<rev>)` 集合の差集合から新規 `change_id` を特定する処理が、`JjMainlineMergeOps._integratePreservingMainlineWip`, `JjMainlineMergeOps.executePlanSquashLocked`, `GrowthRevertDriver._revertGrowthCommitLocked` に重複している。
   - **`op restore` ロールバック保護ラッパの反復**: `preOpId` を記録し失敗・例外時に `cli.opRestore(preOpId)` を実行するパターンが本線統合と Plan Squash の各ステップに反復している。
   - **単一リビジョン存在・一意性検証の重複**: `jj log --no-graph -r <rev>` から一意な short `change_id` を解決し 0 件なら `JJ_TARGET_NOT_FOUND`、複数件なら `AMBIGUOUS_REVISION` を返す処理が `JjWorkspaceManager` と `JjStackedMergeOps` に重複している。
   - **`JjDriver` Facade 内の業務バリデーション残存**: `jj_driver.dart` の `status`, `log`, `diff`, `reattachCardWorkspace`, `rebaseRevision`, `integrateWorkerChangesIntoTask` に引数／リビジョン文字列検証ロジックが残り、純粋なミューテックス直列化 Facade としての凝集度を下げている。
3. **対象ファイル**:
   - 新規: `packages/agent_drivers/lib/src/jj/jj_mainline_card_integrator.dart`
   - 新規: `packages/agent_drivers/lib/src/jj/jj_plan_squash_ops.dart`
   - 更新（再エクスポート＋委譲 Facade 維持）: `packages/agent_drivers/lib/src/jj/jj_mainline_merge_ops.dart`
   - 更新: `packages/agent_drivers/lib/src/jj/{jj_cli_runner,jj_driver,jj_stacked_merge_ops,jj_workspace_manager,jj_tx_manager}.dart`
   - 更新: `packages/agent_drivers/lib/src/skills/growth_revert_driver.dart`
   - 更新: `packages/agent_drivers/lib/fs_jj_drivers.dart`

#### ② 変更後のファイル構成・クラス／主要メソッド IF・データフロー

1. **`JjCliRunner`（`lib/src/jj/jj_cli_runner.dart`）への共通ヘルパ集約（ロック非保持・純 CLI 実行補助）**:
   ```dart
   // JjCliRunner に追加・拡張する共通メソッド ([D-1910]):

   /// Unifies all 3 conflict file inspections (`--ignore-working-copy` optional, VFS virtual path projection optional).
   Future<SyscallResult<List<String>>> readConflictedFiles({
     required String rev,
     String? workingDirectory,
     bool ignoreWorkingCopy = false,
     VfsNamespace? projectToNamespace,
   });

   /// Captures `children(parentRevset)` before running [command], executes [command],
   /// and resolves the newly created child short `change_id` via set difference.
   Future<SyscallResult<String>> runAndDiscoverNewChildChangeId({
     required String parentRevset,
     required List<String> commandArgs,
     String? workingDirectory,
   });

   /// Resolves [rev] to exactly one short `change_id` (`ENOENT: JJ_TARGET_NOT_FOUND` if 0, `EINVAL: AMBIGUOUS_REVISION` if >1).
   Future<SyscallResult<String>> resolveSingleShortChangeId({
     required String rev,
     String? workingDirectory,
     bool ignoreWorkingCopy = false,
     String notFoundReason = 'JJ_TARGET_NOT_FOUND',
   });

   /// Executes [action] and automatically runs `jj op restore <preOpId>` if [action] throws
   /// or returns a result matching [shouldRollback] (`default: (r) => !r.ok`).
   Future<SyscallResult<T>> withOpRestoreRollback<T>({
     required String preOpId,
     required Future<SyscallResult<T>> Function() action,
     bool Function(SyscallResult<T> result)? shouldRollback,
     String? workingDirectory,
   });
   ```

2. **`JjMainlineMergeOps` の 2 モジュール分割**:
   - **`lib/src/jj/jj_mainline_card_integrator.dart`**:
     - 収録型: `MainlineMergeOutcomeKind`, `MainlineMergeResult`, `RebaseUnstartedCardResult`, `JjMainlineCardIntegrator`
     - 主要メソッド: `integrateCardIntoMainlineLocked(...)`（Cases 1a/1b/1c/1d と Pattern B-1 クリーン本線復元＆カード側コンフリクト残置）、`rebaseUnstartedCardToLatestMainlineLocked(...)`
   - **`lib/src/jj/jj_plan_squash_ops.dart`**:
     - 収録型: `PlanSquashPreflight`, `PlanSquashResult`, `JjPlanSquashOps`
     - 主要メソッド: `preflightPlanSquashLocked(...)`（Guard 1 線形／マージトポロジ検査・Guard 2 ツリー等価検査）、`executePlanSquashLocked(...)`（ドリフト再検査・単一 Squash リビジョン生成・本線 `@` リベース・`90_status.md` パス限定折り畳み）
   - **`lib/src/jj/jj_mainline_merge_ops.dart`**:
     - 上記 2 ファイルを `export` しつつ、既存の `JjMainlineMergeOps` クラスを `JjMainlineCardIntegrator` と `JjPlanSquashOps` へ委譲する薄いラッパとして維持する。

3. **`JjDriver` から `*Manager` / `*Ops` への業務検証移管と `E3-2` 維持**:
   - `JjDriver` に書かれていた `status` / `log` / `diff` のリビジョン・`limit` 検証は `JjTxManager` 側の `validate*Args` 静的メソッドへ、`reattachCardWorkspace` の検証は `JjWorkspaceManager` へ、`rebaseRevision` / `integrateWorkerChangesIntoTask` の事前検証は `JjStackedMergeOps` へ移管する。
   - `JjDriver` は事前バリデーション呼び出し＋`_mutex.synchronized(...)`（または `--ignore-working-copy` 読み取り専用経路のロックフリー呼び出し）のみを担うスリムな直列化ゲートウェイとなり、**`jj_driver.dart` 内の単一 `final AsyncMutex _mutex;` 宣言（`E3-2`）を完全維持** する。

#### ③ エラー時・キャンセル時・状態失効時の振る舞い
- **Pattern B-1 コンフリクト隔離と `op restore` 原子性の完全維持**:
  - `JjMainlineCardIntegrator.integrateCardIntoMainlineLocked` で本線マージ試行にコンフリクトが検出された場合、`withOpRestoreRollback` 相当の `opRestore(preOpId)` によって本線 default ワークスペースを統合前のクリーン状態へ確実に復元した上で、カード専用ワークスペース側を最新本線上にリベースしてコンフリクトマーカーをカード側のみに隔離する（本線汚染ゼロ保証）。
  - `JjPlanSquashOps.executePlanSquashLocked` の途中ステップ（`jj new --no-edit`, `jj squash`, `jj rebase`, `90_status.md` 折り畳み）でエラーが発生した場合は即座に `opRestore(preOpId)` で全履歴を Squash 開始前へロールバックする。

#### ④ 公開バレル／`src/` パス／純粋性テスト互換
- `jj_mainline_merge_ops.dart` が分割先 2 ファイルの全公開型を再エクスポートし、`lib/fs_jj_drivers.dart` からも公開されるため、下流の `agent_runtime` / `agent_acp` / 既存テストの import は無変更で動作する。
- `E3-2`（`packages/agent_drivers/lib/src/jj/jj_driver.dart` の単一 `final AsyncMutex _mutex` 宣言）に 100% 準拠する。

#### ⑤ `30_requirement.md` の受入条件を確かめる具体的な確認手順（`E1` / `E3`）
- **`E1`**:
  - `packages/agent_drivers/test/` 内の既存 Jujutsu 本線統合（Cases 1a〜1d、コンフリクト隔離）・Plan Squash（Guard 1/2、ドリフト拒否、`90_status.md` 折り畳み）・Stacked Merge・Growth Revert テスト一式および `JjCliRunner` 新規共通ヘルパの単体テストを実行し、`mise run analyze` と `dart test packages/agent_drivers` が通過することを確認する。
- **`E3`**:
  - `dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart` を実行し、`E3-2`（`jj_driver.dart` ミューテックス検査）が通過することを確認する。

---

### [D-1911] `sys_exec` 分類器／ドライバ・`sys_mem_pagein` 戦略・スキル／セッション永続化モジュールの責務分割

- **対応要求 ID**: `REQ-05`

#### ① 現状課題と対象ファイル
1. **`sys_exec_classifier.dart`（1,231 行）と `win32_job_exec_driver.dart`（793 行）の責務過密**:
   - `sys_exec_classifier.dart` に、① クォート分割＆シェルラッパ剥がし正規化（`SysExecCommandNormalizer`）、② VFS パス抽出＆サブパス ACL 検証＆ホストパス引数解決、③ 組み込み `dart test/analyze/format` 安全判定、④ 承認キャッシュスコープ導出（`SysExecApprovalScope`）と読み取り専用ネットワークコマンド検査（`curl`/`Invoke-WebRequest` 等）の 5 責務が同居している。
   - `win32_job_exec_driver.dart` に、Win32 Job Object プロセス実行本体と `SyscallGate` 向けの `SyscallDefinition` / `SyscallToolSchema` / Stage 1 引数正規化ビルダーが同居している。
2. **`workspace_page_freshness_checker.dart`（972 行）の責務混在と巨大 `switch`**:
   - ファイル鮮度チェッカ `WorkspacePageFreshnessChecker`（1〜175 行）と同じファイルに、`sys_mem_pagein` システムコール定義（177〜972 行：8 種のソース syscall を分岐する巨大 `switch (meta.syscallName)` と画像メディア Page-In `_handleMediaPagein`）が同居している。
3. **スキル／セッション系ドライバの同居とバリデータ重複**:
   - `skill_directory_loader.dart`（995 行）に 5 階層ディレクトリローダ `SkillDirectoryLoader` と `sys_skill_list` / `sys_skill_read` ドライバ `SkillSyscallDriver` が同居している。
   - `shared_skill_promoter.dart`（509 行）が `SkillMutationValidator`（`skill_mutation_validator.dart`）と重複する `description` 長さ／改行検査・本文 300 行上限検査・`references/|templates/|scripts/` リソース検証を独自実装している。
   - `session_snapshot_store.dart`（990 行）に、暗号署名保全リダクション関数群、7 つのスナップショットモデルクラス、および JSONL ストア I/O＆インデックス管理が単一ファイルに同居している。
4. **対象ファイル**:
   - `exec/` 分割:
     - 新規: `packages/agent_drivers/lib/src/exec/{exec_command_normalizer,exec_path_acl_validator,builtin_dart_exec_rules,sys_exec_approval_scope,sys_exec_syscall}.dart`
     - 更新: `packages/agent_drivers/lib/src/exec/{sys_exec_classifier,win32_job_exec_driver}.dart`
   - `memory/` 分割:
     - 新規: `packages/agent_drivers/lib/src/memory/{mem_pagein_syscall,mem_pagein_media_handler}.dart`
     - 更新: `packages/agent_drivers/lib/src/memory/workspace_page_freshness_checker.dart`
   - `skills/` 分割・共通化:
     - 新規: `packages/agent_drivers/lib/src/skills/skill_read_syscalls.dart`
     - 更新: `packages/agent_drivers/lib/src/skills/{skill_directory_loader,skill_mutation_validator,shared_skill_promoter}.dart`
   - `session/` 分割:
     - 新規: `packages/agent_drivers/lib/src/session/{session_snapshot_redactor,session_snapshot_models}.dart`
     - 更新: `packages/agent_drivers/lib/src/session/session_snapshot_store.dart`
   - バレル更新: `packages/agent_drivers/lib/{agent_drivers,fs_jj_drivers,skill_drivers}.dart`

#### ② 変更後のファイル構成・クラス／主要メソッド IF・データフロー

1. **`src/exec/` の責務分離**:
   - `exec/exec_command_normalizer.dart`: `NormalizedExecCommand`, `SysExecCommandNormalizer`（`containsShellMetacharacters`, `splitQuotedCommand`, `normalize`）を収容。
   - `exec/exec_path_acl_validator.dart`: `ExecPathAclValidator`（コマンド引数からの仮想／相対パス候補抽出、VFS ACL & 保護パス検証 `validateCommandAcl`、ホスト引数変換 `resolveHostCommandArg`）を収容。
   - `exec/builtin_dart_exec_rules.dart`: `abstract interface class ExecCommandRule` と組み込み Dart ルール群（`DartTestExecRule`, `DartAnalyzeExecRule`, `DartFormatDryRunExecRule` — 危険フラグ `-r/--concurrency` や出力書き換えオプションの拒否を含む）を宣言的に定義。
   - `exec/sys_exec_approval_scope.dart`: `ApprovalScopeSpec`, `SysExecApprovalScope`, および `ReadOnlyNetCommandInspector`（`curl`, `Invoke-WebRequest`, `Invoke-RestMethod` 等の読み取り専用 GET 判定と送出系フラグ拒否）を収容。
   - `exec/sys_exec_classifier.dart`: 上記 4 ファイルを再エクスポートし、`ExecClassification` と `SysExecClassifier`（Ring 3 シェル拒否 → 禁止 VCS CLI 拒否 → ACL 検査 → 組み込み `ExecCommandRule` 評価 → `.agent_os/exec_policy.json` 評価 → `ask` フォールバック）をオーケストレートする。
   - `exec/sys_exec_syscall.dart`: `sys_exec` の `SyscallDefinition` ビルダー、`toolSchemas`, `validateRawArgs`, `normalizeRawArgs` を収容し、`Win32JobExecDriver` の既存同名メソッドから委譲する（`win32_job_exec_driver.dart` は Win32 Job Object 生成・プロセス起動・タイムアウト／キャンセル強制終了・作業コピー同期に専念）。

2. **`src/memory/` の `sys_mem_pagein` Strategy レジストリ化とメディアハンドラ分離**:
   - `memory/mem_pagein_media_handler.dart`: `MemPageinMediaHandler.handleMediaPagein(...)`（`WebResearcher` `EPERM: MEDIA_ACCESS_DENIED` 拒否、自セッション `historySegment` / `DirtySwapBackend` 履歴所属確認［未所属なら `MediaBlobStore` をプローブせず `ENOENT: MEDIA_NOT_IN_CONTEXT_HISTORY`］、1 ステップ最大 4 枚上限 `EDQUOT: STEP_IMAGE_LIMIT_EXCEEDED`、`existsBlob` 検証、`ephemeral.enqueuePagedInImage` 登録）を収容。
   - `memory/mem_pagein_syscall.dart`:
     - `buildMemPageinToolSchema()` と `buildMemPageinSyscallDefinition(...)` を収容。
     - 従来の 270 行の `switch (meta.syscallName)` を、リプレイ戦略インターフェース `CleanPageReplayHandler` の `Map<String, CleanPageReplayHandler>` レジストリ（`'sys_read_lines'`, `'sys_skill_read'`, `'sys_glob'`, `'sys_grep'`, `'sys_jj_status'`, `'sys_jj_log'`, `'sys_jj_diff'`, `'sys_jj_conflicts'`）と、**共通リフレッシュ更新テンプレート**（`wasStale` 判定 → `page.cleanSource = meta.copyWith(...)` 更新 → `page.freshness = PageFreshnessStatus.fresh` → `memory.pageTable.touchPage(pageId, memory.currentTurnNumber)`）に統合する。
   - `memory/workspace_page_freshness_checker.dart`: `WorkspacePageFreshnessChecker` 本体のみを保持し、後方互換のため `export 'mem_pagein_syscall.dart';` を再エクスポートする。

3. **`src/skills/` と `src/session/` の分割・共通化**:
   - `skills/skill_read_syscalls.dart`: `skill_directory_loader.dart` から `SkillSyscallDriver`（`listSkills`, `readSkill`, `registerSyscalls`, `buildSyscallDefinitions`, `toolSchemas`）を分離し、`skill_directory_loader.dart` から `export 'skill_read_syscalls.dart';` で再エクスポートする。
   - `skills/skill_mutation_validator.dart` & `shared_skill_promoter.dart`:
     - `SkillMutationValidator.validateDescription` がトリム前の生文字列に対しても `\n` / `\r` 混入を確実に拒否するよう統一し、`validateSkillBodyLines(String body, {bool allowEmpty = false})` およびディレクトリ内リソース走査・検証ヘルパ `collectAndValidateDirectoryResources(Directory skillDir, {String invalidReason = 'INVALID_SKILL_RESOURCE'})` を `SkillMutationValidator` に集約する。
     - `SharedSkillPromoter` は独自の `_validateSkillDocument` / `_collectAndValidateResources` / `_isProtectedSegment` を廃止し、`SkillMutationValidator` を再利用する（既存のエラーコード・`reason`［`INVALID_SKILL_DESCRIPTION`, `INVALID_UTF8_OR_NUL`, `SKILL_BODY_TOO_LONG`, `SYMLINK_NOT_ALLOWED`, `INVALID_SKILL_RESOURCE`］を 100% 維持）。
   - `session/` 3 分割:
     - `session/session_snapshot_redactor.dart`: `redactTurnPreservingSignatures`, `redactPagePreservingMeta`, `redactSnapshotHeader`（暗号署名キー `signature`, `thoughtSignature`, `thought_signature`, `encrypted_content` および `reasoning.encrypted.data` を 1 バイトも改変せず平文のみマスクするロジック）。
     - `session/session_snapshot_models.dart`: `SessionSnapshotCounters`, `SessionWorkspaceBinding`, `SessionModelState`, `SessionSuspendState`, `SessionSnapshotHeader`, `SessionSnapshot`, `SessionIndexEntry`。
     - `session/session_snapshot_store.dart`: 上記 2 ファイルを `export` し、`SessionSnapshotStore`（アトミック JSONL 保存・読込・`index.json` 更新・フォールバックスキャン・削除）を保持する。

#### ③ エラー時・キャンセル時・状態失効時の振る舞い
- **`sys_exec` の Win32 Job Object 終了保証とトランザクション同期**:
  - タイムアウト（`ETIMEDOUT: EXEC_TIMEOUT`）やキャンセル（`ECANCELLED: CANCELLED`）発生時は即座に `job.terminate(exitCode: 137)` で子孫プロセスツリー全体を強制終了し、最外殻 `finally` で必ず `job.close()` と作業コピースナップショット同期（`_syncWorkingCopySnapshotForPcb` / `_syncWorkingCopySnapshot`）を実行する。
- **`sys_mem_pagein` の権限・スコープ再検証とソース削除検知**:
  - Clean Page リロード時は必ず現在の PCB `cspace`（`CapRight.read` / `CapRight.vcsRead`）と `pcb.namespace.resolveVirtualPath` を再検証し、権限剥奪後の古い `pageId` による不正読み取り（`EPERM: MISSING_SOURCE_CAPABILITY`）を防止する。またホスト側でファイルが削除されていた場合は `page.freshness = PageFreshnessStatus.deleted` に遷移させた上で `ENOENT` を返す。
- **セッションスナップショットの破損検知と署名保全**:
  - 空ファイル・不正 JSONL 行・未知の `schemaVersion` / `recordType` はすべて `EIO: CORRUPTED_SESSION_SNAPSHOT` として Fail-Closed に拒否し、保存時は `AtomicFileWriter.writeStringAtomic` により途中クラッシュでも既存 `.jsonl` / `index.json` を破損させない。

#### ④ 公開バレル／`src/` パス／純粋性テスト互換
- `sys_exec_classifier.dart`, `workspace_page_freshness_checker.dart`, `skill_directory_loader.dart`, `session_snapshot_store.dart` がそれぞれ分割先ファイルを `export` するため、`packages/agent_drivers/lib/` の全 6 公開バレル（`lib/agent_drivers.dart`, `lib/fs_jj_drivers.dart`, `lib/llm_drivers.dart`, `lib/mcp_drivers.dart`, `lib/skill_drivers.dart`, `lib/web_drivers.dart`）の公開 API は 100% 維持される。
- `lib/src/common/{atomic_file_writer,ip_address_guard,shell_tokenizer,utf8_text_guard,yaml_frontmatter_parser}.dart` の 5 ファイル（およびバレル経由公開の `host_path_utils.dart`, `win32_job_object.dart`）は一切移動・変更しないため、テストからの直接 `src/common/*` import は完全に維持される。

#### ⑤ `30_requirement.md` の受入条件を確かめる具体的な確認手順（`E1` / `E3`）
- **`E1`**:
  - `packages/agent_drivers/test/` の既存 `sys_exec` / `win32_job_exec_driver` / `workspace_page_freshness` / `mem_pagein` / `skill_directory_loader` / `shared_skill_promoter` / `session_snapshot_store` テスト一式に加え、分離した `BuiltinDartExecRules`, `SysExecApprovalScope`, `MemPageinSyscall` 各 Strategy、`SessionSnapshotRedactor` 署名保全テストを実行し、`mise run analyze` と `dart test packages/agent_drivers` が全件通過することを確認する。
- **`E3`**:
  - `src/common/*` 5 ファイルおよび `src/llm/*` 4 ファイルのテスト直接 import が無変更で解決されることを `dart test` で確認する。

---

### [D-1912] `BoardCard` と `BoardCardMarkdownCodec` の宣言的フィールド同期機構

- **対応要求 ID**: `REQ-03`, `REQ-05`

#### ① 現状課題と対象ファイル
1. **`BoardCard`（`agent_domain`）と `BoardCardMarkdownCodec`（`agent_drivers`）の二重フィールド列挙によるサイレント欠落リスク**:
   - `packages/agent_drivers/lib/src/board/board_card_markdown_codec.dart`（615 行）の `encode` および `redactCard` は、`BoardCard` の全 46 永続フィールド（フロントマター 43 項目＋Markdown 本文 3 項目）を手書きで個別に `buf.writeln(...)` / `card.copyWith(...)` している（`decode` は既にフロントマター解析マップと本文 3 セクションをマージして `BoardCard.fromJson(merged)` へ委譲している）。
   - そのため、将来 `BoardCard` に新規永続フィールドを追加して `toJson()` / `fromJson()` を更新しても、`BoardCardMarkdownCodec.encode` / `redactCard` 側の手書き出力行・マスク処理を追加し忘れると、`board/cards/<cardId>/card.md` への保存時に当該フィールドがサイレントに欠落する構造的リスクがある。
   - 一方で、現行の `card.md` フォーマットには既存リポジトリデータおよびテストが依存する厳密なワイヤ仕様がある：
     - フロントマター先頭行（`---` の直後）には `BoardCard.toJson()` 外の Codec 固定ヘッダ `schemaVersion: 1`（`BoardCardMarkdownCodec.currentSchemaVersion`）が出力され、`decode` で `1 <= schemaInt <= currentSchemaVersion` が検証される。
     - `BoardCard.toJson()` に含まれる派生専用キー 3 個（`taskId`, `column`, `legacyState`）と Markdown 本文セクションキー 3 個（`description`, `acceptanceCriteria`, `discussionLog`）は YAML フロントマターに出力しない。
     - `toJson()` では camelCase かつ `null` 省略される `assignedReasoningEffort` が、YAML フロントマターでは snake_case の `assigned_reasoning_effort` キーとして `null` 時も常に出力され、非 `null` 時は `_yamlNullableScalar` により **ダブルクォート付き文字列**（例: `assigned_reasoning_effort: "high"`）として出力される。クォートなしの bare wire token として出力されるのは **`state` と `integrationStatus` の 2 キーのみ** である。
     - フロントマター全 43 カードキーの出力順序（`cardId` .. `diagnosticReason` → `dependsOnCardIds` .. `workspaceArchived` → `createdAtUtc`, `updatedAtUtc`）および本文 3 見出し（`## Description`, `## Acceptance Criteria`, **`## Discussion Timeline`**［HTML コメントマーカーは `<!-- fm-section:discussion_log -->`］）が厳密に定まっている。
2. **対象ファイル**:
   - 更新: `packages/agent_domain/lib/src/board/board_card_model.dart`（`[D-1906]` で新設するモデルファイルに `BoardCard.derivedJsonKeys` / `BoardCard.markdownBodyJsonKeys` を公開）
   - 新規: `packages/agent_drivers/lib/src/board/board_card_frontmatter_schema.dart`
   - 更新: `packages/agent_drivers/lib/src/board/board_card_markdown_codec.dart`

#### ② 変更後のファイル構成・クラス／主要メソッド IF・データフロー

1. **`BoardCard.toJson()` を単一データソースとする順序付きフロントマター記述子テーブル（`board_card_frontmatter_schema.dart`）**:
   手書きのフィールド別 `buf.writeln` を廃止し、`BoardCard.toJson()` マップと 1:1 対応する宣言的記述子リスト `BoardCardFrontmatterSchema` を導入する。

   ```dart
   /// Formatting rule for a YAML frontmatter field in `card.md` ([D-1912]).
   enum FrontmatterValueStyle {
     quotedString,              // Always jsonEncode double-quoted string (`cardId`, `title`, `targetWorkspaceDir`, `workspaceName`, `workspaceRoot`, `baseChangeId`, `workingChangeId`, `commitId`, `createdAtUtc`, `updatedAtUtc`)
     unquotedWireToken,         // Bare enum wire token (`state`, `integrationStatus` ONLY)
     nullableQuotedString,      // `null` literal or jsonEncode double-quoted string (all nullable String fields AND `assigned_reasoning_effort`)
     scalarIntOrBool,           // Unquoted integer or boolean literal (`sortOrder`, `hasConflicts`, `reworkCount`, `maxReworks`, `replanCount`, `maxReplans`, `workspaceArchived`)
     stringList,                // Inline `key: []` when empty, or block `  - "..."` list (`conflictedFiles`, `implementedByPersonaIds`, `dependsOnCardIds`)
     nestedBudgetMap,           // Always emitted 6-key indented map (`budget`: nullable ints `maxTotalTokens`/`maxUncachedPromptTokens`/`maxCostMicroUsd` + ints `consumed*`)
     nestedPendingInputOrNull,  // `pendingInput: null` or 6-key indented map (`question`, `options`, `contextSummary`, `sessionKey`, `escalationReason`, `requestedAtUtc`)
   }

   /// Declarative mapping between a `BoardCard.toJson()` key and its `card.md` YAML frontmatter representation ([D-1912]).
   final class BoardCardFrontmatterFieldSpec {
     const BoardCardFrontmatterFieldSpec({
       required this.jsonKey,
       String? yamlKey,
       required this.style,
       this.redactSecretText = false,
     }) : yamlKey = yamlKey ?? jsonKey;

     final String jsonKey;
     final String yamlKey; // `'assigned_reasoning_effort'` for `jsonKey: 'assignedReasoningEffort'`; identical otherwise
     final FrontmatterValueStyle style;
     final bool redactSecretText;
   }

   abstract final class BoardCardFrontmatterSchema {
     /// Ordered descriptors matching the exact existing `card.md` frontmatter line order
     /// (all 43 persistent frontmatter keys emitted right after `schemaVersion: 1`, `board_card_markdown_codec.dart` L115–237):
     ///  1. cardId, 2. title (redact), 3. state (unquoted), 4. sortOrder,
     ///  5. originChatContextId (redact), 6. originPersonaId (redact), 7. decomposedFromCardId (redact),
     ///  8. parentTaskId, 9. targetWorkspaceDir, 10. workspaceName, 11. workspaceRoot,
     /// 12. baseChangeId, 13. workingChangeId, 14. commitId, 15. lastSyncedOpId,
     /// 16. hasConflicts, 17. conflictedFiles, 18. assigneePersonaId, 19. reviewerPersonaId,
     /// 20. implementedByPersonaIds, 21. assignedModel,
     /// 22. assignedReasoningEffort (yamlKey: 'assigned_reasoning_effort', style: nullableQuotedString),
     /// 23. reworkCount, 24. maxReworks, 25. replanCount, 26. maxReplans,
     /// 27. budget (nestedBudgetMap), 28. pendingInput (nestedPendingInputOrNull, redact question/options/contextSummary),
     /// 29. diagnosticReason (redact), 30. dependsOnCardIds,
     /// 31. integrationStatus (unquoted), 32. integratedCommitId, 33. integrationMergeChangeId,
     /// 34. finalizerChangeId, 35. finalizerCommitId, 36. squashedChangeId, 37. squashedCommitId,
     /// 38. integratedAtUtc, 39. integratedBy (redact), 40. integrationOpId,
     /// 41. workspaceArchived, 42. createdAtUtc, 43. updatedAtUtc.
     static const List<BoardCardFrontmatterFieldSpec> orderedFields = <BoardCardFrontmatterFieldSpec>[
       // Exact 43 entries in the order listed above.
     ];

     /// Verifies that every key in [cardJson] (plus optional `'assignedReasoningEffort'` when omitted on null)
     /// is accounted for by exactly one of:
     /// - `BoardCard.derivedJsonKeys` (`taskId`, `column`, `legacyState`),
     /// - `BoardCard.markdownBodyJsonKeys` (`description`, `acceptanceCriteria`, `discussionLog`), or
     /// - `orderedFields` (`jsonKey`).
     /// Any unmapped extra key in `cardJson` is appended deterministically at the end of frontmatter
     /// AND flagged by `assertCompleteSchemaCoverage` in tests so zero fields can ever be silently dropped.
     static void assertCompleteSchemaCoverage(Map<String, dynamic> cardJson);
   }
   ```

2. **`BoardCardMarkdownCodec` の既存公開シグネチャ完全維持と `encode` / `decode` / `redactCard` データフロー統合**:
   - **`static String encode(BoardCard card, {SecretRedactor? redactor})`**:
     1. `final safe = redactCard(card, redactor: redactor);` と `final cardJson = safe.toJson();` を取得する。
     2. 先頭に `---\nschemaVersion: $currentSchemaVersion` を書き出した後、`BoardCardFrontmatterSchema.orderedFields`（全 43 項目）を順に走査し、`cardJson[spec.jsonKey]`（`assignedReasoningEffort` が `null` で `toJson()` から省略されている場合は `null`）を `spec.style` に従って YAML フロントマターへ出力する。
     3. 万一 `cardJson` に `orderedFields` / `derivedJsonKeys` / `markdownBodyJsonKeys` のいずれにも未登録の新規キーが存在した場合、サイレントに捨てるのではなくフロントマター末尾へ汎用 YAML シリアライザで自動出力し、かつ `assert` で開発時に即座に順序登録漏れを通知する。
     4. 本文 3 セクション（`## Description` + `<!-- fm-section:description -->`、`## Acceptance Criteria` + `<!-- fm-section:acceptance_criteria -->`、**`## Discussion Timeline`** + `<!-- fm-section:discussion_log -->`）を現行と同一フォーマットで出力する。
   - **`static BoardCard decode(String rawContent)`**（単一位置引数シグネチャを完全維持）:
     1. `YamlFrontmatterParser.split` / `parseYamlMap` でフロントマターを解析し、`schemaVersion` が存在する場合は `1 <= schemaInt <= currentSchemaVersion` を検証する。
     2. `orderedFields` の `yamlKey != jsonKey` マッピング（`assigned_reasoning_effort` → `assignedReasoningEffort`、なお `BoardCard.fromJson` 側も両方を受理）と本文 3 セクション（`description`, `acceptanceCriteria`, `discussionLog`［HTML マーカー優先・`## Discussion Timeline` 見出しフォールバック対応］）を合流させた `merged` マップを構築し、現行どおり `BoardCard.fromJson(merged)` に一括委譲する。
   - **`static BoardCard redactCard(BoardCard card, {SecretRedactor? redactor})`**（`BoardCardStore.save` が呼び出す名前付きオプション引数 `{SecretRedactor? redactor}` シグネチャを完全維持）:
     - スキーマ定義と連動して、現行の実在マスク対象全 10 箇所——フロントマターの `title`, `pendingInput`（`question`, `options`, `contextSummary`）, `diagnosticReason`, `originChatContextId`, `originPersonaId`, `decomposedFromCardId`, `integratedBy` の 7 項目および本文の `description`, `acceptanceCriteria`, `discussionLog[].message` の 3 項目——を漏れなく `effectiveRedactor.redactString` でマスクした不変 `BoardCard` を返す。

#### ③ エラー時・キャンセル時・状態失効時の振る舞い
- **破損・改ざん `card.md` の Fail-Closed 検証維持**:
  - `BoardCardMarkdownCodec.decode` は `---` フロントマター区切り欠落・未終端・空ブロック（`'Missing YAML frontmatter opening fence ("---") in card.md.'` / `'Unterminated YAML frontmatter block in card.md.'` / `'Empty YAML frontmatter in card.md.'`）、YAML 構文エラー（`'Invalid YAML frontmatter in card.md: ...'`）、未対応 `schemaVersion`（`'Unsupported card.md schemaVersion: ...'`）、および `BoardCard.fromJson` が検査する全フィールド制約違反に対して従来と同一の `FormatException` を送出する。またディレクトリ名 `expectedCardId` と `parsed.cardId` の不一致検査および `CORRUPTED_CARD_FILE` 隔離は引き続き `BoardCardStore` 側で維持される。

#### ④ 公開バレル／`src/` パス／純粋性テスト互換
- `BoardCardMarkdownCodec`（`currentSchemaVersion`, `encode`, `decode`, `redactCard`）の公開クラス・メソッドシグネチャおよび `lib/agent_drivers.dart` / `lib/fs_jj_drivers.dart` からのエクスポートは 100% 無変更。
- 既存全 46 永続フィールド（フロントマター `schemaVersion` + 43 キー、および本文 3 セクション）に対する `BoardCardMarkdownCodec.encode` の出力文字列は、現行実装と **バイト単位で完全一致** する。

#### ⑤ `30_requirement.md` の受入条件を確かめる具体的な確認手順（`E1` / `E3`）
- **`E1`**:
  - `packages/agent_drivers/test/` に `board_card_schema_sync_test.dart` を追加し、① 全 46 永続フィールドを非デフォルト値で埋めた `BoardCard`（`assignedReasoningEffort` 非 `null` 時の `"high"` ダブルクォート出力・`null` 時の `null` 出力双方を含む）のゴールデン Markdown 出力 byte-for-byte 一致＆`encode -> decode` 完全一致、② `BoardCardFrontmatterSchema.assertCompleteSchemaCoverage` による `BoardCard.toJson().keys` 100% 網羅アサーション（将来 `BoardCard` にフィールドが追加された瞬間に CI で検知される契約テスト）、③ `redactCard(card, redactor: ...)` による実在マスク対象全 10 箇所の秘密情報マスク検証を実行する。
  - `mise run analyze` および `dart test packages/agent_drivers` が exit code `0` で通過することを確認する。
- **`E3`**:
  - `BoardCardMarkdownCodec.encode` が手書きの 43 項目列挙ではなく `BoardCardFrontmatterSchema.orderedFields` 走査に統一され、`decode(String rawContent)` および `redactCard(BoardCard card, {SecretRedactor? redactor})` の公開シグネチャが `BoardCardStore` と完全整合していることをコード照合で確認する。

---

## 4. Wave 2 要求トレーサビリティ一覧（`REQ-04`, `REQ-05`, `REQ-03`）

| 要求 ID | 設計項目 ID | 対象領域 | 新規・更新対象ファイル（`packages/agent_drivers/`） | 検証区分 |
|---|---|---|---|---|
| `REQ-04` | `[D-1907]` | LLM プロバイダ戦略＆モデル系統スペック表 | `lib/src/llm/{model_family_catalog,llm_provider_strategy}.dart`（新規）、`lib/src/llm/{provider_endpoint_registry,model_catalog_service,context_window_resolver,reasoning_effort_mapper,vision_capability_resolver,gateway_cache_policy,gemini_driver,llm_router}.dart`（更新）、`lib/llm_drivers.dart`（更新） | `E1`, `E3` |
| `REQ-04` | `[D-1908]` | LLM JSON コーデック＆ゲートウェイ中間基底 | `lib/src/llm/{llm_wire_json_codec,gateway_open_ai_compat_driver}.dart`（新規）、`lib/src/llm/{open_ai_compat_driver,openrouter_driver,nous_portal_driver,llm_sse_decoder,ollama_driver,gemini_driver,openai_driver}.dart`（更新）、`lib/llm_drivers.dart`（更新） | `E1`, `E3` |
| `REQ-04` | `[D-1909]` | `LlmChatSyscallExecutor` / `GeminiDriver` / `OpenAiDriver` 分割 | `lib/src/llm/{llm_context_frame_preparer,llm_media_input_resolver,llm_queued_retry_invoker,gemini_explicit_cache_manager,gemini_wire_codec,openai_responses_wire_codec,openai_responses_stream_parser}.dart`（新規）、`lib/src/llm/{llm_chat_syscall_executor,gemini_driver,openai_driver}.dart`（更新）、`lib/llm_drivers.dart`（更新） | `E1`, `E3` |
| `REQ-05` | `[D-1910]` | Jujutsu 本線統合／Plan Squash 分割＆`JjCliRunner` 共通化 | `lib/src/jj/{jj_mainline_card_integrator,jj_plan_squash_ops}.dart`（新規）、`lib/src/jj/{jj_mainline_merge_ops,jj_cli_runner,jj_driver,jj_stacked_merge_ops,jj_workspace_manager,jj_tx_manager}.dart`（更新）、`lib/src/skills/growth_revert_driver.dart`（更新）、`lib/fs_jj_drivers.dart`（更新） | `E1`, `E3` (`E3-2`) |
| `REQ-05` | `[D-1911]` | `sys_exec` / `sys_mem_pagein` / スキル / セッション分割 | `lib/src/exec/{exec_command_normalizer,exec_path_acl_validator,builtin_dart_exec_rules,sys_exec_approval_scope,sys_exec_syscall}.dart`（新規）、`lib/src/memory/{mem_pagein_syscall,mem_pagein_media_handler}.dart`（新規）、`lib/src/skills/skill_read_syscalls.dart`（新規）、`lib/src/session/{session_snapshot_redactor,session_snapshot_models}.dart`（新規）、対応既存ファイル＆バレル更新 | `E1`, `E3` |
| `REQ-03`, `REQ-05` | `[D-1912]` | `BoardCard` ⇔ `BoardCardMarkdownCodec` 永続フィールド同期 | `lib/src/board/board_card_frontmatter_schema.dart`（新規）、`lib/src/board/board_card_markdown_codec.dart`（更新）、`packages/agent_domain/lib/src/board/board_card_model.dart`（連携定数） | `E1`, `E3` |
