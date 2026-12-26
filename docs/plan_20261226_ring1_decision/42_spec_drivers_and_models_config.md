# 42. 詳細設計 — `ModelsConfig` 拡張・カタログ非汚染・マルチプロバイダ `DecisionDriver`（`42_spec_drivers_and_models_config.md`）

- **親仕様書**: [40_specification.md](./40_specification.md)
- **対象 REQ**: `REQ-01`, `REQ-02`
- **定義する設計項目**: `[D-3001]`〜`[D-3005]`
- **対象パッケージ**: `packages/agent_drivers`（Ring 0 `packages/agent_kernel/` 変更 **0 行**）

---

## 1. `.agent_os/models.json` トップレベル `"decision"` スキーマと 4 段階解決（`REQ-02`）

D-3001: `.agent_os/models.json` トップレベル `"decision"` スキーマ拡張・`"providers"` 省略対応・生 API キー拒否・4 段階解決継承

- **対応 REQ**: `REQ-02` (AC1, AC2, AC3a)
- **対象ファイル**:
  - `packages/agent_drivers/lib/src/llm/models_config.dart`
  - `packages/agent_drivers/lib/agent_drivers.dart`（`DecisionWireFormat`, `DecisionModelConfig` export）

### 1.1 型定義と `ModelsConfig` 後方互換拡張

`packages/agent_drivers/lib/src/llm/models_config.dart` に以下のイミュータブル設定モデルを追加し、`ModelsConfig` にオプショナルフィールド `final DecisionModelConfig? decision;`（既定 `null`）を追加する（既存の `ModelsConfig({providers})` 呼び出し箇所は 100% ソース互換）。

```dart
/// Wire dialect selector for `openai-compat` Decisions endpoints ([D-3001], [D-3004]).
enum DecisionWireFormat {
  /// Defaults to `systemone` for `openai-compat`; native wire for built-in providers.
  auto('auto'),

  /// `POST <base>/v1/systemone` (Ollama / TypeSafe Jev / vLLM v0.32.0+ / Self-hosted Clef / LiteLLM).
  systemone('systemone'),

  /// `POST <base>/v1/decisions` (OpenAI / LiteLLM unified `/v1/decisions` route).
  openaiDecisions('openai_decisions');

  const DecisionWireFormat(this.wireValue);
  final String wireValue;

  static DecisionWireFormat? tryParse(String raw) {
    return switch (raw.trim().toLowerCase()) {
      'auto' => DecisionWireFormat.auto,
      'systemone' => DecisionWireFormat.systemone,
      'openai_decisions' => DecisionWireFormat.openaiDecisions,
      _ => null,
    };
  }
}

/// System-wide Decision model configuration parsed from top-level `"decision"`
/// in `.agent_os/models.json` ([D-3001]).
final class DecisionModelConfig {
  const DecisionModelConfig({
    this.enable = true,
    required this.model,
    this.baseUrl,
    this.apiKeyEnv,
    this.wireFormat = DecisionWireFormat.auto,
    this.maxQuestionsPerCall,
    this.maxConcurrency,
  });

  final bool enable;
  final ModelIdentifier model;
  final String? baseUrl;
  final String? apiKeyEnv;
  final DecisionWireFormat wireFormat;
  final int? maxQuestionsPerCall;
  final int? maxConcurrency;

  /// Resolves the effective wire dialect (`auto` -> `systemone` on `openai-compat`).
  DecisionWireFormat get effectiveOpenAiCompatWireFormat =>
      wireFormat == DecisionWireFormat.openaiDecisions
          ? DecisionWireFormat.openaiDecisions
          : DecisionWireFormat.systemone;
}
```

### 1.2 パース規則・`"providers"` 省略対応・生キー直書き拒否

1. **`"providers"` 省略時の早期 return 解消**:
   - 現行 `ModelsConfig.parseJsonString`（`models_config.dart`）は `decoded['providers'] == null` で即 return している。これを改修し、`rawProviders == null` の場合は `parsedProviders` を空（全プロバイダ既定値）としたまま後続の `decoded['decision']` パースへ進む。`rawProviders != null && rawProviders is! Map` の場合も警告を記録して `providers` のみ既定値にフォールバックし、`decoded['decision']` パースは継続する。
2. **トップレベル `"decision"` の 2 形式パース**:
   - `decoded['decision'] == null`: `decision: null`（未設定・警告 0 件）。
   - **形式 ① 短縮文字列**（例: `"decision": "local-ollama/d3:4b"`）:
     - `ModelIdentifier.tryParse(raw.trim())`（`<provider>/<model>` 形式必須、`modelName` 非空）で検証する。不正文字列の場合は `warnings` に `INVALID_DECISION_MODEL` を記録し、`decision: null`（Fail-Safe 無効）とする。
   - **形式 ② 詳細オブジェクト**:
     ```json
     {
       "decision": {
         "enable": true,
         "model": "openai-compat/jev-latest",
         "baseUrl": "https://api.typesafe.ai/v1",
         "apiKeyEnv": "TYPESAFE_API_KEY",
         "wireFormat": "systemone",
         "maxQuestionsPerCall": 64,
         "maxConcurrency": 2
       }
     }
     ```
     - **生 API キー直書き拒否（Fail-Safe）**: オブジェクト内に禁止キー（大文字小文字無視で `'apikey'`, `'api_key'`, `'token'`, `'access_token'`, `'secret'`, `'authorization'`, `'bearer'`）が存在する場合、**その生値は警告文へ一切埋め込まず**（ログ漏洩防止）、`warnings` に `'RAW_API_KEY_FORBIDDEN_IN_MODELS_JSON: Raw secret key "$rawKey" is forbidden in decision config; use "apiKeyEnv" referencing an environment variable instead. Disabling decision.'` を記録し、**`decision: null`（Fail-Safe 無効）** とする。
     - `enable`: 省略時 `true`。非 `bool` 型の場合は警告を記録し `decision: null`（Fail-Safe 無効）。`enable == false` かつ `model` 省略時は無効明示として `decision: null`（警告なし）として扱う。
     - `model`: 必須非空文字列（`<provider>/<model>`）。型不正・欠落・未知 `<provider>` の場合は警告 `INVALID_DECISION_MODEL` を記録し `decision: null`。
     - `baseUrl`: 任意文字列（トリム後空文字は `null`；非 `String` 型は警告を記録して `decision: null`）。
     - `apiKeyEnv`: 任意文字列。`^[A-Za-z_][A-Za-z0-9_]{0,127}$` に一致する環境変数名のみ受理する（`sk-...` 等の秘密値誤記入や不正形式は警告 `INVALID_DECISION_API_KEY_ENV` を記録し `decision: null`）。
     - `wireFormat`: 省略時 `DecisionWireFormat.auto`。`'auto' | 'systemone' | 'openai_decisions'` 以外は警告 `INVALID_DECISION_WIRE_FORMAT` を記録し `decision: null`。
     - `maxQuestionsPerCall`: 任意の正の整数（`1..1000`）。範囲外または非 `int` は警告を記録し `null`（プロバイダ既定上限を使用）。
     - `maxConcurrency`: 任意の正の整数（`1..64`）。範囲外または非 `int` は警告を記録し `null`（バケット既定値を使用）。
   - 上記以外の型（配列・数値・真偽値単体等）が `"decision"` に置かれた場合も例外を送出せず、警告 `INVALID_DECISION_CONFIG` を記録して `decision: null` とする。
3. **4 段階パス解決とチャット設定との完全分離**:
   - `ModelsConfigLoader.load()` の既存 4 段階優先順（`<sessionCwd>/.agent_os/models.json` ＞ `<inferredMainRepoRoot(sessionCwd)>/.agent_os/models.json` ＞ `<agentHomeDir>/.agent_os/models.json` ＞ `<Directory.current>/.agent_os/models.json`）をそのまま継承する。
   - `ModelsConfig.decision` は `ProviderModelsConfig.models`・`ModelCatalogService.resolveOptions`・`ModelPolicy.validateModel` から完全に独立しているため、① Decision 専用モデルがチャットモデル候補に混入せず、② チャット側で `providers.<id>.autoFetch: false` かつ `models` 手動ホワイトリスト運用をしていても Decision モデル解決を一切阻害せず、③ チャット用 `providers.openai-compat`（例: ローカル `llama-server`）と Decision 用 `openai-compat`（専用 `baseUrl` / `apiKeyEnv`）が非干渉で同時稼働する。

---

## 2. チャット用モデルカタログ非汚染と静的 Vision 判定拡張（`REQ-01`, `REQ-02`）

D-3002: チャット用モデルカタログ非汚染（Decision 専用ファミリ除外・対話兼務 `gpt-6-luna` 維持・`gemini-decision-*` 静的 Vision `true`）

- **対応 REQ**: `REQ-01` (AC3), `REQ-02` (AC3b)
- **対象ファイル**:
  - `packages/agent_drivers/lib/src/llm/model_family_catalog.dart`
  - `packages/agent_drivers/lib/src/llm/llm_provider_strategy.dart`

### 2.1 チャット非対応 Decision 専用ファミリ除外関数

`ModelFamilyCatalog` に `static bool isExcludedDecisionOnlyFamily(String modelId)` を新設する。

1. **ベース名正規化**:
   - `normalizeOllamaBaseName(cleanGeminiModelName(modelId))` と同様に、前後空白除去・小文字化・`models/` 除去・最終 `/` 以降の抽出（例: `liquid/d1.2` → `d1.2`, `typesafe/jev-1.16` → `jev-1.16`, `cloudflare/clef-flash` → `clef-flash`）・`@digest` 除去・`:tag` 除去（例: `d3:4b` → `d3`, `tev1:0.8b` → `tev1`）を行い `base` を得る。
2. **Decision 専用ファミリ一致規則**:
   - `matchesTokenPrefix(base, 'd3')`（`d3`, `d3-2b`, `d3.1` 等）
   - `matchesTokenPrefix(base, 'd1')`（`d1`, `d1.2`, `d1-omni`, `d1-ultra` 等に一致し、`deepseek-r1` 等には誤一致しない）
   - `matchesTokenPrefix(base, 'clef')`（`clef`, `clef-flash` 等）
   - `matchesTokenPrefix(base, 'jev')`（`jev`, `jev-latest`, `jev-1.13`, `jev-1.16` 等）
   - `matchesTokenPrefix(base, 'nimble')`
   - `matchesTokenPrefix(base, 'tev1')`
   - `matchesTokenPrefix(base, 'gemini-decision')`（`gemini-decision-1`, `gemini-decision-2`, `gemini-decision-latest` 等）
   - `matchesTokenPrefix(base, 'autotrust')`
3. **対話兼務モデルの維持不変条件**:
   - OpenAI **`gpt-6-luna`** は公式 `/v1/responses` でも対話可能な兼務モデルであるため、`isExcludedDecisionOnlyFamily('gpt-6-luna') == false` かつ `isExcludedNonChatOpenAiFamily('gpt-6-luna') == false` を厳守し、チャット一覧から強制排除しない。
4. **各プロバイダのカタログパーサ適用**:
   - `_OpenAiCompatStrategy.parseCatalogResponse`（`llm_provider_strategy.dart`）: 既存の `ModelFamilyCatalog.isExcludedEmbeddingOrRerankFamily(id)` に加え `ModelFamilyCatalog.isExcludedDecisionOnlyFamily(id)` が `true` のエントリを除外する。
   - `ModelFamilyCatalog.isExcludedNonChatOpenAiFamily(id)`: `isExcludedDecisionOnlyFamily(id)` が `true` の場合も `true` を返す（将来の OpenAI Decision 専用モデル混入予防）。
   - `_OllamaBaseStrategy.parseCatalogResponse` および `_NousPortalStrategy.parseCatalogResponse`: `capabilities` / `architecture.output_modalities` フィールドが欠落した古い／互換応答時のフォールバック分岐でも `ModelFamilyCatalog.isExcludedDecisionOnlyFamily` を除外する。

### 2.2 `gemini-decision-*` 静的 Vision `true` 判定

`ModelFamilyCatalog.lookupStaticVisionCapability(LlmProviderId provider, String bareModel)` の `case LlmProviderId.gemini:` 分岐において、`true` を返すプレフィックス条件に **`clean.startsWith('gemini-decision-')`** を追加する（`models/gemini-decision-1`・`gemini-decision-2` ともに `true` → `VisionCapability.supported`）。

---

## 3. Canonical Decision IR と Usage 正規化（`REQ-01`）

D-3003: Canonical Decision IR（3 質問プリミティブ・テキスト＋静止画入力・正規化回答・Usage マッピング）

- **対応 REQ**: `REQ-01` (AC2, AC3)
- **対象ファイル**:
  - `packages/agent_drivers/lib/src/decision/decision_models.dart`（新規）

### 3.1 入力・質問・回答・Usage の厳密データモデル（自由記述テキスト 0 文字）

1. **質問プリミティブ（`sealed class DecisionQuestion`）**:
   - 共通フィールド: `final String id;`（リクエスト内一意、`^[A-Za-z0-9_.:-]{1,64}$`）, `final String instructions;`（非空文字列）。
   - `final class DecisionPredicateQuestion extends DecisionQuestion`:
     - 任意 `String? trueDescription`, `String? falseDescription`。
   - `final class DecisionChoiceQuestion extends DecisionQuestion`:
     - `final Map<String, String?> options;`（挿入順保持の unmodifiable Map、キー数 **`2..255`**、各キー非空 `<= 64` 文字）。
   - `final class DecisionScoreQuestion extends DecisionQuestion`:
     - `final List<DecisionScoreLevel> levels;`（段階数 **`2..255`**、`0`-based 昇順 `0 .. levels.length - 1`；`DecisionScoreLevel({required String label, String? description})`）。
2. **静止画入力（`final class DecisionImageInput`）**:
   - `{required String mimeType, required Uint8List bytes, required String sourceLabel}`。
   - `mimeType` は `ImageAttachmentRef.allowedMimeTypes`（`'image/png'`, `'image/jpeg'`, `'image/webp'`）のみ許可。それ以外（音声・GIF 等）はドライバ進入時点で `EINVAL: INVALID_IMAGE_FORMAT`（`recoverable: false`）で拒否する。
3. **正規化回答（`sealed class DecisionAnswer` — 自由記述テキストフィールド一切なし）**:
   - `final class DecisionPredicateAnswer extends DecisionAnswer`:
     - `{required String id, required double probability, double? confidence}`（`probability` は有限値かつ `[0.0, 1.0]`；範囲外 `[ -1e-6, 1.0 + 1e-6 ]` の微小浮動小数誤差は `0.0..1.0` にクランプし、NaN/大幅逸脱は `EPROVIDER: INVALID_DECISION_RESPONSE`）。
   - `final class DecisionChoiceAnswer extends DecisionAnswer`:
     - `{required String id, required String choice, required Map<String, double> probabilities, double? confidence}`（`choice` が要求した `options.keys` に含まれることを検証し、未知キー捏造を拒否する）。
   - `final class DecisionScoreAnswer extends DecisionAnswer`:
     - `{required String id, required double score, required double normalizedScore, required int scaleMax, required Map<String, double> probabilities, double? confidence}`
     - `scaleMax = levels.length - 1`（`>= 1`）、`score` ∈ `[0.0, scaleMax]`、`normalizedScore = (score / scaleMax).clamp(0.0, 1.0)`。`probabilities` のキーは `'0'`..`'$scaleMax'` のみとし、モデル応答中の `legend` 文字列等は破棄して返却しない（意味的データダイオード徹底）。
4. **Usage 正規化（`final class DecisionUsage`）**:
   - `{int promptTokens, int completionTokens, int totalTokens, int cachedTokens, int uncachedPromptTokens, int costMicroUsd}`、`DecisionUsage.zero` および `operator +(DecisionUsage other)` を備える。
   - `uncachedPromptTokens = math.max(0, promptTokens - math.max(0, cachedTokens))`、`totalTokens = rawTotal ?? (promptTokens + completionTokens)`、`costMicroUsd = rawCostUsd != null ? (rawCostUsd * 1000000).round() : 0`（[docs/cheatsheet/llm_decisions_api.md](../../cheatsheet/llm_decisions_api.md) §3.3 の全プロバイダ式に完全準拠）。

---

## 4. マルチプロバイダ `DecisionDriver` と Wire コーデック群（`REQ-01`）

D-3004: 6 対応プロバイダ Wire コーデック（System One Map / Gemini / OpenRouter / OpenAI Array / `openai-compat` 2 方言）と `nous-portal` 0 HTTP Fail-Fast

- **対応 REQ**: `REQ-01` (AC1, AC2, AC3)
- **対象ファイル**:
  - `packages/agent_drivers/lib/src/decision/decision_driver.dart`（新規：`DecisionDriver` IF・`DecisionRouter`・チャンク分割実行器）
  - `packages/agent_drivers/lib/src/decision/system_one_decision_codec.dart`（新規：Ollama / OpenRouter / Gemini / `openai-compat: systemone` Map 系エンコード・デコード）
  - `packages/agent_drivers/lib/src/decision/openai_decisions_codec.dart`（新規：OpenAI / `openai-compat: openai_decisions` Array 系エンコード・デコード）
  - `packages/agent_drivers/lib/src/llm/provider_endpoint_registry.dart`（Decisions エンドポイント正規化ヘルパ追加）

### 4.1 プロバイダ別エンドポイント正規化と認証・Wire 変換規則

| プロバイダ | エンドポイント正規化（`/v1` 重複防止） | 認証ヘッダ | 入力・画像 Wire 形式 | 質問・応答形式 & 既定上限 `M` | 特殊吸収・拒否規則 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`local-ollama`** | `ProviderEndpointRegistry.normalizeOllamaEndpoint(rawBaseUrl, '/v1/systemone')`（`normalizeOllamaRootUri` で末尾 `/v1/systemone` も剥離） | なし | `state` + 画像あり時トップレベル `images: ["<raw_b64>"]`（`data:` なし） | Map (`noul`/`choice`/`score`), `M = 64` | `/api/show` キャッシュに `capabilities` があり `'decision'` 不在なら `MODEL_NOT_DECISION_CAPABLE` (`recoverable: false`) |
| **`ollama-cloud`** | 同上（既定 `https://ollama.com/v1/systemone`） | `Authorization: Bearer` (`OLLAMA_API_KEY` / `OLLAMA_CLOUD_API_KEY`) | 同上（**最大 4 枚・各 `<= 4 MiB` 事前検査**） | Map (`noul`/`choice`/`score`), `M = 64` | 1 枚 `> 4 MiB` または `> 4` 枚は送信前に `EINVAL: IMAGE_SIZE_EXCEEDED` (`recoverable: false`) |
| **`gemini`** | `ProviderEndpointRegistry.normalizeGeminiDecisionsUri(rawBaseUrl)` → `POST <base>/v1beta/decisions`（`_stripKeyQueryParam` で **`?key=` 完全禁止**） | **`x-goog-api-key`** (`GEMINI_API_KEY` / `GOOGLE_API_KEY`) | ボディ `"model": cleanGeminiModelName(...)`、`"input"`: 文字列または Parts 配列 `[{"text": ...}, {"inline_data": {"mime_type": ..., "data": "<raw_b64>"}}]` | Map (`noul` の criteria は `true_description`/`false_description`), `M = 1000` | `usage.total_input_tokens` と `usageMetadata.promptTokenCount` の **両方** をデコード受理 |
| **`openai`** | `ProviderEndpointRegistry.normalizeOpenAiDecisionsUri(rawBaseUrl)` → `POST <base>/v1/decisions` | `Authorization: Bearer` (`OPENAI_API_KEY`) | `"input"`: 文字列または `[{"role": "user", "content": [{"type": "input_text", ...}, {"type": "input_image", "image_url": "data:<mime>;base64,...", "detail": "high"}]}]`（**`"detail": "high"` 必須**） | **Array** (`questions[]`/`answers[]`, `name` 識別, `predicate` → `probability`), `M = 400` | `probabilities` Array/Map 両対応、要素 `type == "refusal"` は `EPROVIDER: DECISION_REFUSAL` (`recoverable: false`) |
| **`openrouter`** | `ProviderEndpointRegistry.normalizeOpenRouterDecisionsUri(rawBaseUrl)` → `POST <base>/api/v1/decisions` | `Authorization: Bearer` (`OPENROUTER_API_KEY`) | `"state"`: 文字列／JSON または `[if (text.isNotEmpty) text, {"type": "image_url", "image_url": {"url": "data:<mime>;base64,..."}}]` | Map (`noul`/`choice`/`score`), 安全既定 `M = 64` | `noul ?? p_true ?? probability`・`refusal == true`・`score.probabilities` Map/List・`prompt_tokens ?? input_tokens` + `cost` 全揺れ吸収 |
| **`openai-compat`** | `wireFormat == openaiDecisions` → `POST <base>/v1/decisions`<br/>`auto` / `systemone` → `POST <base>/v1/systemone`（末尾が既に `/systemone`・`/decisions` または個別実行パスの場合は二重付与防止） | `Authorization: Bearer`（任意・`decision.apiKeyEnv` 優先 → `OPENAI_COMPAT_API_KEY`） | `systemone`: Ollama と同一コーデック共有<br/>`openai_decisions`: OpenAI と同一コーデック共有 | `systemone`: Map, `M = 64`<br/>`openai_decisions`: Array, `M = 400` | トップレベルに `answers` が無く `result` Map 内に `answers` がある場合は 1 段アンラップ（Cloudflare 封筒互換） |
| **`nous-portal`** | —（**HTTP 送信 `0` 回**） | — | — | — | 即座に `SyscallError(code: eprovider, reason: 'UNSUPPORTED_DECISION_PROVIDER', recoverable: false, hint: ...)` を返却（チャット擬似エミュレーション絶対禁止） |

### 4.2 `instructions` への criteria 補足統合と Vision Preflight

- Ollama Issue `#19949` 対策および OpenAI `predicate`（専用 `criteria` オブジェクトを持たない）での情報欠落ゼロを保証するため、`DecisionPredicateQuestion` に `trueDescription` / `falseDescription` が指定されている場合、OpenAI `predicate` では `instructions` に `\nTrue when: ...\nFalse when: ...` を決定論的に付与し、System One / Gemini でも `criteria` オブジェクトと併せて確実に伝達する。
- 画像入力（`request.images.isNotEmpty`）時の Vision Preflight:
  1. `local-ollama` / `ollama-cloud`: `OllamaMetadataClient.resolveVisionCapability`（既存の 10 分 positive キャッシュ再利用、`thinkingNegativeUntilUtc` 非参照）を呼び、`VisionCapability.unsupported` なら Decision HTTP 送信前に `EPROVIDER: VISION_NOT_SUPPORTED`（`recoverable: false`）を返す。
  2. `openai` / `gemini`: `ModelFamilyCatalog.lookupStaticVisionCapability` が `false` のモデルを事前拒否し、`gpt-6-luna` / `gemini-decision-*` は `true`（`VisionCapability.supported`）として通過させる。
  3. `openrouter` / `openai-compat`: `VisionCapability.unknown` として送信し、非 2xx 応答時に `LlmHttpTransport.mapHttpError(..., hasImageInput: true, preflightVisionCapability: VisionCapability.unknown)` により `EPROVIDER: VISION_NOT_SUPPORTED`（`recoverable: false`、リトライ 0 回）へ正規化する。

---

## 5. SSRF 防御・`SecretRedactor`・`ProviderExecutionQueue` バケット＆チャンク調停（`REQ-01`, `REQ-04`）

D-3005: カスタム `baseUrl` の SSRF 防御（`0.0.0.0` 正規化順序整合）・`SecretRedactor`・`ProviderExecutionQueue` バケット分離と 1 HTTP チャンク単位 Lease 調停

- **対応 REQ**: `REQ-01` (AC4), `REQ-04` (AC3)
- **対象ファイル**:
  - `packages/agent_drivers/lib/src/decision/decision_base_url_validator.dart`（新規）
  - `packages/agent_drivers/lib/src/decision/decision_driver.dart`
  - `packages/agent_drivers/lib/src/llm/provider_execution_queue.dart`

### 5.1 カスタム `baseUrl` の `IpAddressGuard` SSRF 防御と `0.0.0.0` 正規化順序

`DecisionBaseUrlValidator`（テスト用 `DnsLookupCallback? dnsLookup` DI 対応）は以下の順序で URL を検証する：

1. **検証順序の不変条件（`0.0.0.0` / `[::]` すり抜け防止）**:
   - **`.agent_os/models.json` のカスタム `baseUrl`（`decision.baseUrl` または `providers.<id>.baseUrl`）が指定されている場合、`ProviderEndpointRegistry._normalizeLoopbackHost`（`0.0.0.0` / `::` / `[::]` → `127.0.0.1` 書き換え）を適用する「前」の生 URL 文字列に対して `DecisionBaseUrlValidator` を実行する**。これにより、カスタム `baseUrl` に `http://0.0.0.0:8000/v1`、`http://0.0.0.1:8000/v1`、`http://[::]:8000/v1` が指定された場合は `IpAddressGuard.isAlwaysBlockedMetadataOrReservedAddress` により確実に **`EACCES: SSRF_BLOCKED_ADDRESS`（`recoverable: false`, HTTP 0 回）** で遮断される。
   - カスタム `baseUrl` が未指定であり、かつ `local-ollama` が環境変数 `OLLAMA_HOST`（例: サーバー bind 慣例の `OLLAMA_HOST=0.0.0.0:11434`）から解決された場合のみ、`ProviderEndpointRegistry.normalizeOllamaRootUri` による `0.0.0.0` / `[::]` → `127.0.0.1` 正規化後の URI を検証する（`0.0.0.1` 等の他の `0.0.0.0/8` は正規化されないため遮断される）。
2. **遮断・許可ルール**:
   - スキームが `http` / `https` 以外（`file://`, `ftp://`, `gopher://`, スキーム欠落した不正カスタム URL 等）: `EACCES: DISALLOWED_URL_SCHEME` (`recoverable: false`)。
   - `uri.userInfo.isNotEmpty`（`http://user:pass@host/...`）: `EACCES: DISALLOWED_URL_USERINFO` (`recoverable: false`)。
   - `uri.host.isEmpty` または IPv6 zone ID（`%`）含有: `EINVAL: INVALID_URL` / `EACCES: SSRF_BLOCKED_HOST` (`recoverable: false`)。
   - IP リテラル（`InternetAddress.tryParse`）または DNS 解決（`dnsLookup ?? InternetAddress.lookup`）された **全 IP アドレス** に対し：
     - `IpAddressGuard.isAlwaysBlockedMetadataOrReservedAddress(addr)` が `true`（クラウドメタデータ／リンクローカル `169.254.0.0/16`, `fe80::/10`, `fec0::/10`、未指定 `0.0.0.0/8`, `::`、マルチキャスト／予約 `>= 224.0.0.0`, `ff00::/8`、Teredo `2001:0000::/32`、およびこれらを内包する IPv4-mapped / NAT64 / 6to4 IPv6 アドレス）なら無条件で **`EACCES: SSRF_BLOCKED_ADDRESS`（`recoverable: false`）**。
     - 同一ホスト名の解決結果にループバック（`127.0.0.0/8`, `::1`）と非ループバックが混在する場合も DNS リバインディング防御として `EACCES: SSRF_BLOCKED_ADDRESS` で遮断する。
     - 純粋なループバック、RFC 1918 / CGNAT / ULA プライベート LAN（ローカル／LAN Ollama・vLLM 用）、およびグローバル公開 IP は許可する。
   - リダイレクトによるメタデータ誘導（`302 -> http://169.254.169.254/`）を防ぐため、送信 `http.Request` は **`followRedirects = false`** を強制し、3xx 応答はリダイレクト追跡せずエラーとして扱う。

### 5.2 `SecretRedactor` 強制登録と `ProviderExecutionQueue` バケット＆チャンク Lease 調停

1. **API キー解決と `SecretRedactor` 事前登録**:
   - `decision.apiKeyEnv != null` の場合は `overrideEnvVars: <String>[decision.apiKeyEnv!]` のみを参照し（チャット用環境変数と混線させない）、未指定時は `ProviderEndpointRegistry.apiKeyEnvVars(provider)` を参照する。解決された API キーは **HTTP リクエスト生成前に必ず `redactor.registerSecret(apiKey)`** へ登録し、Gemini では `x-goog-api-key` ヘッダのみに設定する（URL クエリへの埋め込み絶対禁止）。
2. **`ProviderExecutionQueue` バケット分離規則（ローカル単一 GPU 保護と別ホスト非ブロッキングの両立）**:
   - `ProviderExecutionQueue` に `void configureBucket(String providerId, int maxConcurrent)` を追加し、`applyModelsConfig(ModelsConfig config)` でも `config.decision` の専用バケット上限を同期できるようにする。
   - 実効バケット ID `resolveDecisionQueueBucketId`:
     - **別ホスト分離**: `decision.baseUrl` が指定されており、その正規化 origin（`scheme://host:effectivePort`）がチャット側 `providers.<id>` の実効 baseUrl origin と異なる場合（例: チャット `openai-compat` はローカル `http://127.0.0.1:8080`、Decision `openai-compat` は `https://api.typesafe.ai`）は、専用バケット **`'decision:${provider.id}:$originKey'`**（上限 = `decision.maxConcurrency ?? (isLocalOrPrivateOrigin ? 1 : 4)`）を使用する。
     - **同一ホスト単一 GPU 保護**: `decision.baseUrl` 省略（またはチャット側と同一 origin）で `decision.maxConcurrency == null` の場合は、チャット推論と同じ既存バケット **`provider.id`**（例: `'local-ollama'` の単一スロット `1`）を共有し、同一ローカル GPU 上での同時推論衝突を防止する。
     - **明示 `maxConcurrency` 指定**: 同一 origin でも `decision.maxConcurrency != null` が明示指定された場合は専用バケット `'decision:${provider.id}'`（上限 = `decision.maxConcurrency!`）を使用する。
3. **1 HTTP チャンク単位の Lease 取得・`finally` 解放と Fail-Closed 結合**:
   - 1 リクエストあたりの実効最大質問数 `chunkSize = math.min(providerMaxQuestions, decision.maxQuestionsPerCall ?? providerMaxQuestions)`。
   - `questions.length > chunkSize` の場合、質問定義順に `chunkSize` 問ずつのチャンクへ決定論的に分割する。
   - **各チャンクごと**に以下を実行する（複数チャンクを 1 つの lease で跨いで保持することは禁止、lease の再帰ネスト取得も禁止）：
     1. `if (cancelToken?.isCancelled ?? false)` → 即中断し `ECANCELLED`（完了済みチャンクの `accumulatedUsage` を添付）。
     2. `final quotaErr = beforeChunkQuotaCheck?.call(accumulatedUsage);` → 非 `null` なら即中断し `quotaErr`（`EDQUOT`）を返却。
     3. `final lease = await executionQueue.acquire(providerId: bucketId, priority: priority, cancelToken: cancelToken);`
     4. `try { chunkRes = await _sendSingleChunkHttp(...); } finally { lease.release(); }`
     5. `chunkRes` が失敗した場合、部分的な `answers` を成功として返さず、それまでに完了した `accumulatedUsage` を保持した失敗結果（Fail-Closed）として即座に返す。全チャンク成功時のみ全 `answersById` と合算 `DecisionUsage` を返す。

---

## 6. 確認手順（`REQ-01`, `REQ-02` 対応）

1. **`ModelsConfig` ＆ カタログ非汚染テスト（`packages/agent_drivers/test/decision_models_config_and_catalog_test.dart`、`E1`）**:
   - `"decision"` 短縮文字列・詳細オブジェクト・`"providers"` キー省略 `models.json`・4 段階パス解決優先順・型不正時の例外なし Fail-Safe 無効化・生 `"apiKey"` 直書き時の拒否＆警告文への秘密値非混入・チャット用 `providers.openai-compat` との独立 `baseUrl`/`apiKeyEnv` 共存・`providers.<id>.autoFetch: false` 非干渉を検証する。
   - `ModelCatalogService` / `ModelFamilyCatalog` にて `d3:4b`, `d1`, `liquid/d1.2`, `d1-omni`, `clef-flash`, `jev-latest`, `typesafe/jev-1.16`, `nimble`, `tev1:0.8b`, `gemini-decision-1`, `gemini-decision-2` がチャットカタログから除外され、かつ OpenAI `gpt-6-luna` がチャット一覧に維持され、`lookupStaticVisionCapability(gemini, 'gemini-decision-2') == true` であることを検証する。
2. **全プロバイダ Wire・画像・SSRF・Queue チャンク単体／結合テスト（`packages/agent_drivers/test/decision_driver_multi_provider_test.dart`、`E1`）**:
   - ローカル `HttpServer` モック（および `DnsLookupCallback` DI）を用い、対応 6 プロバイダ（`local-ollama` `/v1` 重複防止、`ollama-cloud` 4 MiB 上限、`gemini` `x-goog-api-key`＆`?key=` 不在＆`inline_data`＆`usage`/`usageMetadata` 両形式、`openai` `questions[]`/`answers[]` Array＆`"detail": "high"`＆`type: "refusal"`、`openrouter` `noul`/`p_true`・`score.probabilities` Map/List・`prompt_tokens`/`input_tokens`+`cost`、`openai-compat` `systemone`/`openai_decisions` 両方言＋`result.answers` 1 段アンラップ）のテキスト＋PNG/JPEG/WebP 往復を検証する。
   - `nous-portal` 指定時の HTTP リクエスト数 `0` 回・`UNSUPPORTED_DECISION_PROVIDER`（`recoverable: false`）検証、Vision 非対応モデルの `VISION_NOT_SUPPORTED`（`recoverable: false`）検証、カスタム `baseUrl` の SSRF 遮断（`ftp://`, `user:pass@`, `http://0.0.0.0:8000`, `http://[::]:8000`, `http://169.254.169.254`, `http://[fe80::1]`, `http://224.0.0.1`, `302` リダイレクト）とループバック／LAN 許可検証、API キーの `SecretRedactor` マスク検証、および質問チャンク分割時に 1 HTTP リクエスト単位で `ProviderExecutionQueue` lease が取得・解放され高優先度リクエストがチャンク間に割り込めることを検証する。
3. **コード突合（`E3`）**:
   - `packages/agent_drivers/lib/` の実装と [docs/cheatsheet/llm_decisions_api.md](../../cheatsheet/llm_decisions_api.md) §2〜§3 の全プロバイダ仕様・Usage マッピング式を突合する。
