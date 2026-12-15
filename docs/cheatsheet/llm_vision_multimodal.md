# LLM 画像入力（Vision Multimodal）プロバイダ Wire 仕様・トークン見積り・画像コンテナ無劣化処理リファレンス

- **確認日**: `2026-12-15`（外部一次資料・RFC/標準仕様精査 + 基準版 Git HEAD `8c8265d8a046d1d838d0eae5473ab67412ee39fe` 現行ドライバ静的代码照合）
- **関連プラン**: `docs/plan_20261215_image_input/`（事前検討資料: `board_1797308068088.md` §3.3, §3.4, §3.5, §7.1, §7.3）
- **対象範囲**:
  1. 全 7 LLM プロバイダ（`openai`, `openrouter`, `nous-portal`, `openai-compat`, `gemini`, `local-ollama`, `ollama-cloud`）の画像入力 Wire スキーマ・Vision Capability メタデータ・非対応モデル送信時エラー挙動
  2. 画像トークン消費計算式（OpenAI タイル方式／32px パッチ方式、Gemini `768x768` タイル方式、Claude、Ollama）と保守的見積り式の妥当性
  3. 純 Dart で実装する PNG / JPEG / WebP コンテナ寸法検証・アニメーション検出・EXIF `Orientation` (`0x0112`) 読み取り・無劣化メタデータ除去仕様
- **証跡の区分**: 本文は「外部一次資料の事実」「ローカルコード確認事実」「判断・経験則（設計案との照合）」「未確認事項」を明示的に分離する。有料外部 LLM API へのライブ課金通信は未実施（§7 参照）。

---

## 1. 全 7 プロバイダ画像入力 Wire 仕様・Capability 横断マトリクス（外部資料の事実 + ローカルコード照合）

| プロバイダ (`LlmProviderId`) | ドライバ / エンドポイント | 画像付き User メッセージ Wire 構造 | Base64 形式 | 画像のみ（テキスト空）時の表現 | カタログ / API での Vision 事前検出手段 |
| --- | --- | --- | --- | --- | --- |
| `openai` | `OpenAiDriver`<br>`POST /v1/responses` | `input[]`: `{"type": "message", "role": "user", "content": [ {"type": "input_text", "text": ...}?, {"type": "input_image", "image_url": "data:<mime>;base64,<b64>", "detail": "high"} ]}` | `data:<mime>;base64,<b64>`<br>（**`image_url` は文字列**） | `input_text` 要素を省略し `content: [{"type": "input_image", ...}]` のみ送出可 | `GET /v1/models` に capability 無し（モデル名ファミリ表または `unknown` 扱い） |
| `openrouter` | `OpenRouterDriver` (`OpenAiCompatDriver`)<br>`POST /api/v1/chat/completions` | `messages[]`: `{"role": "user", "content": [ {"type": "text", "text": ...}?, {"type": "image_url", "image_url": {"url": "data:<mime>;base64,<b64>"}} ]}` | `data:<mime>;base64,<b64>`<br>（**`image_url` は `{url}` オブジェクト**） | `text` 要素を省略し `content: [{"type": "image_url", ...}]` のみ送出可（**空文字 `text: ""` 要素は禁止**） | `GET /api/v1/models` の `architecture.input_modalities` に `"image"` を含むかで確定判定可 |
| `nous-portal` | `NousPortalDriver` (`OpenAiCompatDriver`)<br>`POST /v1/chat/completions` | 同上（OpenAI Chat Completions 互換） | 同上 | 同上 | `GET /v1/models` が OpenRouter 互換 `architecture.input_modalities` を返却（`2026-11-21` 実測確認済み） |
| `openai-compat` | `LocalOpenAiCompatDriver` (`OpenAiCompatDriver`)<br>`POST /v1/chat/completions` | 同上（OpenAI Chat Completions 互換） | 同上 | `content: [{"type": "image_url", ...}]`（バックエンド実装依存） | `GET /v1/models` に標準 vision フラグ無し（`unknown` → 送信後エラー正規化） |
| `gemini` | `GeminiDriver`<br>`POST /v1beta/models/{m}:streamGenerateContent` | `contents[]`: `{"role": "user", "parts": [ {"text": ...}?, {"inlineData": {"mimeType": "<mime>", "data": "<raw_b64>"}} ]}` | **生 Base64**<br>（`data:` プレフィックス無し） | `text` パートを省略し `parts: [{"inlineData": ...}]` のみ送出可 | `GET /v1beta/models` に独立 input modality 配列無し（モデル名規則または `unknown` 扱い） |
| `local-ollama`<br>`ollama-cloud` | `OllamaDriver`<br>`POST /api/chat` | `messages[]`: `{"role": "user", "content": "<text_or_empty>", "images": ["<raw_b64>", ...]}` | **生 Base64 配列**<br>（`data:` プレフィックス絶対禁止） | `"content": ""` のまま `"images": ["<raw_b64>", ...]` を併記 | `GET /api/tags` の `models[].capabilities` および `POST /api/show` の `capabilities` に `"vision"` を含むかで確定判定可 |

> **全ドライバ共通の Base64 エンコード要件**: 改行（`\r`, `\n`）を含まない単一行の標準 RFC 4648 Base64 文字列であること。Dart 標準 `dart:convert` の `base64Encode(Uint8List)` は改行無しの標準 Base64 を出力するためそのまま適合する。

---

## 2. プロバイダ別詳細仕様（外部一次資料の事実）

### 2.1 OpenAI Responses API (`POST /v1/responses` — `OpenAiDriver`)
- **出典（確認日 `2026-12-15`）**: OpenAI Responses Create Reference (`create.md`)、Images and Vision Guide (`images-vision.md`)。
- **`ResponseInputImage` スキーマ**:
  - `type`: `"input_image"`（必須・固定文字列）。
  - `image_url`: `string | null`（`maxLength: 20971520`, `format: uri`）。公開 HTTPS URL または Base64 Data URL（`data:image/png;base64,...`, `data:image/jpeg;base64,...`, `data:image/webp;base64,...`）を**文字列として直接格納**する。Chat Completions のような `{"url": "..."}` オブジェクト形式ではない。
  - `file_id`: `string | null`（Files API 用。インライン送信時は省略）。
  - `detail`: `"low" | "high" | "auto" | "original"`（省略時のサーバー既定値は `"auto"`）。
- **`detail` パラメータに関する 2 つの重要な仕様事実**:
  1. **OpenAPI スキーマ上の必須指定**: `create.md` の `ResponseInputImage` 定義では `detail: ImageDetail` が non-optional として記載されている（公式 Python/cURL 例では省略してサーバー既定 `"auto"` に委ねているが、Go/Java/Ruby 公式 SDK は明示送出している）。
  2. **`gpt-5.5` / `gpt-5.6-*` / `gpt-6-astra` における `"auto"` = `"original"` 挙動（重要）**: `images-vision.md` の Model Sizing Behavior 表により、`gpt-5.4` 以前およびタイル方式モデル（`gpt-5.1`, `gpt-4.1`, `gpt-4o`）では `"auto"` は `"high"` と同じリサイズ上限（長辺 `2048px`・最大 `2,500` パッチまたは 8 タイル）になる一方、**`gpt-5.5`, `gpt-5.6-sol/terra/luna`, `gpt-6-astra` では `"auto"` が `"original"` と同一挙動**になる。`"original"` では `2,500` パッチ縮小予算が適用されず、`4096x4096` 画像 1 枚で `128 * 128 = 16,384` パッチ × 係数 `1.2` = **`19,661` トークン**（4 枚で `78,644` トークン）を消費し、さらに `30,000` パッチ超ではリサイズされず API エラー拒否となる。これに対し **`"detail": "high"` を明示指定すれば全現行モデルで `2,500` パッチ予算（最大 `3,000` トークン）または 512px タイル上限（最大 `1,445` トークン）に収まる**。
- **テキスト無し（画像のみ）メッセージ**: `input[]` 内の user メッセージで `content` に `[{"type": "input_image", "image_url": "data:...", "detail": "high"}]` のみを渡す構成が有効（空の `input_text` ブロックは不要）。テキスト併記時は `[input_text, input_image, ...]` の順で格納する。
- **（将来 Phase 2 参考）`function_call_output` のマルチモーダル対応**: 2026-12 時点の `create.md` では `FunctionCallOutput.output` が `string` に加え `array of ResponseInputTextContent | ResponseInputImageContent | ResponseInputFileContent` を受理するよう拡張されている（ただし Chat Completions 互換層は `role: "tool"` 画像非対応のまま）。

### 2.2 OpenAI Chat Completions 互換 (`POST /v1/chat/completions` — OpenRouter / Nous Portal / `openai-compat`)
- **出典（確認日 `2026-12-15`）**: OpenAI Chat Completions Create Reference、OpenRouter Create Chat Completion Reference、OpenRouter Multimodal Image Inputs Guide、OpenRouter List Models Reference。
- **`ChatCompletionContentPartImage` (`ChatContentImage`) スキーマ**:
  - `type`: `"image_url"`（必須）。
  - `image_url`: `object`（必須）。プロパティは `url: string`（必須、`data:<mime>;base64,<b64>` 形式）および任意の `detail: "auto" | "low" | "high" | "original"`（`"original"` は OpenRouter 拡張、非対応プロバイダへは `"high"` に自動ダウングレード）。
- **要素順序と画像のみメッセージの注意点**:
  - OpenRouter 公式ガイドは「テキストパートを先、画像パートを後」（`[text, image_url, ...]`）の順序を推奨しており、かつ `system` メッセージへの画像混入を禁止している。
  - **テキストが空の場合、空文字列の `{"type": "text", "text": ""}` を送出してはならない**: OpenRouter 背後で Anthropic Messages API 等へ変換される際、空の `text` コンテンツブロックはプロバイダ側 400 エラーの原因となる。`msg.content.isEmpty` のときは `text` パート自体を省略し、`content: [{"type": "image_url", ...}]` のみとする。
- **対応 MIME**: OpenRouter 公式ガイド上のサポート画像 MIME は `image/png`, `image/jpeg`, `image/webp`, `image/gif`。
- **Vision Capability 検出（OpenRouter / Nous Portal）**:
  - OpenRouter `GET /api/v1/models` の OpenAPI 3.1 `ModelArchitecture` スキーマでは `required: [modality, input_modalities, output_modalities]` が定義されており、`architecture.input_modalities` 配列に `"image"` が含まれるモデルが画像入力対応である（クエリフィルタ `input_modalities=image` と同一語彙）。
  - Nous Portal `GET /v1/models` も同一の `architecture.input_modalities` スキーマを返却することを `2026-11-21` 実機観測（[llm_providers_extended.md](./llm_providers_extended.md) §3）で確認済み。

### 2.3 Google Gemini `v1beta` (`:streamGenerateContent` / `:generateContent` — `GeminiDriver`)
- **出典（確認日 `2026-12-15`）**: Google AI for Developers Caching & Content Reference (`Part` / `Blob`)、AI Studio Image Understanding Guide。
- **`Part.inlineData` (`Blob`) スキーマ**:
  - Proto3 JSON 正規フィールド名は camelCase の **`inlineData: { "mimeType": "<mime>", "data": "<raw_b64>" }`**。
  - Google REST サーバーの Protobuf JSON パーサは snake_case (`inline_data` / `mime_type`) も受理するため公式 cURL 例の一部で混용されているが、REST スキーマ定義および現行 `GeminiDriver` 全体の命名（`systemInstruction`, `functionDeclarations`, `functionResponse`, `generationConfig`, `thinkingConfig`, `cachedContent`）と一貫する **`inlineData` / `mimeType`** を使用する。
  - `data` には **`data:...;base64,` プレフィックスを含まない生 Base64 文字列**を指定する。
  - 対応画像 MIME には `image/png`, `image/jpeg`, `image/webp` がすべて含まれる。
  - インライン送信時のリクエスト全体上限（システム指示・テキスト・インラインバイト合計）は **20 MB**（それを超える用途のみ Files API `fileData` 推奨）。1 ターン合計 12 MiB（Base64 後約 16 MiB）以内であればインライン送信制限内に収まる。
- **テキスト無し画像のみ `parts` と配置順**:
  - `parts: [{"inlineData": {"mimeType": ..., "data": ...}}]` の単一要素配列（`text` パート無し）は有効。
  - 単一画像＋テキスト時の配置順について、現行 AI Studio ガイド（Gemini 3/4 世代）はテキストパートと画像パートの併用を案内している（注: `interactions` 新 API 例ではテキスト先、従来の Gemini 1.5 系ガイドでは単一画像先・テキスト後の推奨記載があったが、`generateContent` `parts` は双方の順序を受理する）。
- **`cachedContent` 併用時の仕様**:
  - ルートに `"cachedContent": "cachedContents/..."`（Segment 0 の `systemInstruction` + `tools` をキャッシュ済み）を指定しつつ、当ターンの `contents[]` に `inlineData` を含む `user` ターンを送出する構成は `v1beta` で正式に有効である。

### 2.4 Ollama Native API (`/api/chat`, `/api/tags`, `/api/show` — `OllamaDriver`, `OllamaMetadataClient`)
- **出典（確認日 `2026-12-15`）**: Ollama Vision Docs (`capabilities/vision.md`)、Chat API OpenAPI (`api/chat.md`)、`ollama/ollama` 公式 `docs/api.md` および `server/routes.go`（`main` ブランチ一次ソース）。
- **`POST /api/chat` の `messages[].images` 仕様**:
  - メッセージオブジェクト構造: `{"role": "user", "content": "<string>", "images": ["<raw_b64>", ...]}`。
  - **`images` 要素は必ず `data:` プレフィックス無しの生 Base64 文字列配列**とする。Ollama サーバー（Go `api.ImageData` = `[]byte`）は JSON デコード時に直接標準 Base64 デコードを行うため、`data:image/png;base64,...` を渡すとデコードエラー（HTTP 400）になる。
  - 画像のみ時は `"content": ""` と `"images": ["<raw_b64>", ...]` を併記できる。画像が無いメッセージでは `"images"` キー自体を省略する。
  - 対応画像フォーマット: PNG, JPEG に加え、`server/routes.go` 起動時に `image.RegisterFormat("webp", "RIFF????WEBP", webp.Decode, webp.DecodeConfig)` が登録されており **`image/webp` もネイティブ対応**している。
  - モデル固有制約: 旧 `mllama` ファミリ（`llama3.2-vision`）のみ 1 リクエスト 1 枚制限（2 枚以上で HTTP 400 `"this model only supports one image while more than one image requested"`）が存在する。`gemma3`, `gemma4`, `qwen2.5vl` 等の現行マルチモーダルモデルは複数画像配列を受理する。
- **`capabilities: ["vision"]` メタデータ仕様**:
  - `POST /api/show`（`docs/api.md`・`routes.go` `ShowHandler` `m.publicCapabilities()`）はトップレベル `"capabilities": ["completion", "vision", ...]` を返却する。
  - `GET /api/tags`（Local Ollama および `https://ollama.com/api/tags` とも、`2026-11-21` 実機確認済み [llm_providers_extended.md](./llm_providers_extended.md) §5）も `models[].capabilities` に同一の文字列配列を返却する（なお `clef:27b` のように `["decision", "vision"]` で `"completion"` を持たない非チャットモデルが存在するため、既存の `"completion"` 必須フィルタを維持した上で `"vision"` の有無を読む必要がある）。
- **非対応モデルへ `images` を送出した際の Ollama サーバー内部挙動（重要発見）**:
  - `server/routes.go` の `ChatHandler` は、リクエスト受付時に `caps := []model.Capability{model.CapabilityCompletion}`（および `Tools` 指定時の `CapabilityTools`）のみを `scheduleRunnerForModel` で事前検査し、**`messages[].images` に対する `CapabilityVision` の事前 400 チェックを行っていない**（`/api/decision` 系のみ事前 400 チェックあり）。
  - そのため、事前 capability 検査をすり抜けて（例: `/api/show` 未取得 `unknown` 時、または `mmproj` 欠落のカスタム GGUF インポートモデルへ）画像を送信した場合、推論ランナー生成シーケンス処理で `"Failed to create new sequence: failed to process inputs: this model is missing data required for image input"` が発生し、`streamResponse`（ヘッダ未送出時）は **HTTP 500 (`Internal Server Error`)** JSON `{"error": "..."}` を返却する。

---

## 3. ローカルコード確認事実（基準版 `8c8265d8a046d1d838d0eae5473ab67412ee39fe`）

| ファイル | 確認した現行実装の構造と画像入力追加時の接合点 |
| --- | --- |
| `packages/agent_drivers/lib/src/llm/openai_driver.dart` | `buildRequestBody` 内の `ProjectedRole.user` は `{'type': 'message', 'role': 'user', 'content': msg.content}`（`String`）を生成。`chatStream` は `hasReplayedReasoning && statusCode == 400 && errorBody.contains('invalid_encrypted_content')` のとき 1 回だけ `stripReasoningReplay: true` で再送し、再送失敗時も `mapHttpError` を通る。 |
| `packages/agent_drivers/lib/src/llm/open_ai_compat_driver.dart` | `OpenRouterDriver`, `NousPortalDriver`, `LocalOpenAiCompatDriver` の共通基底。`buildMessages` の `ProjectedRole.user` は `{'role': 'user', 'content': msg.content}`（`String`）を生成。非 2xx 時は `mapHttpError` → `transport.mapHttpError` を呼ぶ。 |
| `packages/agent_drivers/lib/src/llm/gemini_driver.dart` | `buildRequestBody` の `ProjectedRole.user` は `{'role': 'user', 'parts': [{'text': msg.content}]}` を生成。`chatStream` で `cacheEntry != null && (statusCode == 404 \|\| statusCode == 400)` の場合、1 回だけ `cachedContentName: null` で透過再送し、その結果が非 2xx なら `_transport.mapHttpError` へ到達する。 |
| `packages/agent_drivers/lib/src/llm/ollama_driver.dart` | `buildRequestBody` の `ProjectedRole.user` は `{'role': 'user', 'content': msg.content}` を生成（`images` 未送出）。非 2xx 時は `_transport.mapHttpError(..., unauthorizedReason: 'UNAUTHORIZED', mapBadRequestAndServerError: false)` を呼んでおり、現状 `400` は `HTTP_400` (`recoverable: false`)、`500` は `HTTP_500` (`recoverable: true`) となる。また NDJSON ストリーム途中の `chunk['error'] != null` は `PROVIDER_ERROR` (`recoverable: true`) となる。 |
| `packages/agent_drivers/lib/src/llm/ollama_metadata_client.dart` | `_cache` に `(normalizedRootUri, modelName.toLowerCase())` キーで `showPayload`（10 分 positive TTL）と `thinkingNegativeUntilUtc`（30 秒 negative TTL）を保持。**注意点**: `resolveThinkingCapability` は `/api/show` が HTTP 200 成功しても `payload['thinking']` が無いモデルでは `thinkingNegativeUntilUtc` を設定する実装になっている（`showPayload` 自体は 10 分間保持されている）。 |
| `packages/agent_drivers/lib/src/llm/model_catalog_service.dart` | `ModelCatalogEntry` は現在 `supportsVision` フィールド未保持。しかし `_parseOllamaTags` は既に `final capabilities = item['capabilities']`（`List`）を取得済みであり、`_parseOpenRouterModels` と `_parseNousPortalModels` も既に `final arch = item['architecture']`（`Map`）を取得済みであるため、**追加 HTTP 通信 0 回で 4 プロバイダ（`local-ollama`, `ollama-cloud`, `openrouter`, `nous-portal`）の `bool? supportsVision` を採取可能**である。 |
| `packages/agent_drivers/lib/src/llm/llm_http_transport.dart` | `mapHttpError` は `401/403` → `unauthorizedReason`、`429` → `RATE_LIMITED`、`400/404/422`（フラグ true 時）→ `PROVIDER_BAD_REQUEST`、`>=500`（フラグ true 時）→ `PROVIDER_ERROR`、その他 → `HTTP_$statusCode` とし、`recoverable: statusCode == 429 \|\| statusCode >= 500` と判定している。 |
| `packages/agent_kernel/lib/src/memory/token_estimator.dart` | 純 Dart（`dart:convert`, `dart:math` のみ）。テキストを `ceil(utf8Bytes / 3.0)`、`messageOverheadTokens = 6` で見積もる。`estimateEphemeralSegmentTokens` は現状 `renderTailContent()` が空文字または `null` のとき `0` を返すため、画像のみターン対応時は `ephemeral.currentUserImages` が非空なら `messageOverheadTokens + sum(estimateImageTokens)` を計上する分岐が必要。 |

---

## 4. 画像トークン見積り式の比較と妥当性検証（外部資料の事実 + 判断・経験則）

### 4.1 主要プロバイダ公式の画像トークン計算方式（`2026-12-15` 時点）

| 方式 / 対象モデル | 公式リサイズ・分割アルゴリズム | 1 枚あたり消費トークン範囲 |
| --- | --- | --- |
| **OpenAI タイル方式**<br>(`gpt-4o`, `gpt-4.1`, `gpt-5.1`, `o1`/`o3`) | `detail: "low"` は固定 `base`。`"high"` / `"auto"` は ① `2048x2048` 枠内へ縮小 → ② **短辺が `768px` 超なら短辺 `768px` へ再縮小** → ③ `512x512` タイル数 `T = ceil(w/512)*ceil(h/512)`（最大 `4 * 2 = 8` タイル）を数え `base + tile * T`。<br>・`gpt-4o`, `gpt-4.1`: `85 + 170 * T`<br>・`gpt-5.1`: `70 + 140 * T` | `gpt-4o`/`4.1`: **`85`〜`1,445`** tokens<br>（`1024x1024` → `768x768` 4 タイル = `765` tokens）<br>※例外 `gpt-4o-mini` のみ単価調整のため課金トークン数を `2833 + 5667 * T`（最大 `48,169`）へ約 33.3 倍換算して `usage` に計上 |
| **OpenAI 32px パッチ方式**<br>(`gpt-5.4*`, `gpt-5.5`, `gpt-5.6*`, `gpt-6-astra`, `gpt-5.2`, `gpt-4.1-mini`) | `32x32` px パッチ数 `P = ceil(w/32)*ceil(h/32)` をモデル・`detail` 別のパッチ予算内へ面積比例縮小し `ceil(P_resized * multiplier)`。<br>・`gpt-5.4*` (`auto`/`high`), `gpt-5.5`/`5.6*`/`6-astra` (**`high` 指定時**): 最大 `2,500` パッチ × `1.2`<br>・`gpt-5.2` / `gpt-4.1-mini`: 長辺 `2048px`・最大 `6,144` パッチ（`2048x2048` は `4,096` パッチ）× `1.2` / `1.62`<br>・`gpt-5.5`/`5.6*`/`6-astra` (**`auto`/`original` 時**): パッチ縮小無し（最大 `30,000` パッチ超で拒否） | **`detail: "high"` 時 (`gpt-5.4`〜`6-astra`)**:<br>・`1024x1024` (`1024` パッチ): **`1,229`** tokens<br>・`>=1600x1600` (`2500` パッチ上限): **`3,000`** tokens<br>※`auto`(=`original`) 放置時は `4096x4096` で **`19,661`** tokens<br>※`gpt-5.2` は最大 `4,916`、`gpt-4.1-mini` は最大 `6,636` |
| **Google Gemini `v1beta`** | 両辺 `<= 384px` は固定 **`258` tokens**。それ以上は `cropUnit = floor(min(w, h) / 1.5)` を目安に `768x768` タイルへ分割し **`258 * tiles` tokens**（Gemini 3+ は `media_resolution` で上限調整可）。 | 小画像: **`258`** tokens<br>標準画像（`1:1`〜`16:9`、4〜6 タイル）: **`1,032`〜`1,548`** tokens |
| **Anthropic Claude**（OpenRouter 経由） | 長辺 `1568px` 以内へ縮小後、概算 `(width * height) / 750` tokens。 | 最大約 **`1,600`** tokens |
| **Ollama Native** (`server/routes.go`) | サーバー内部のコンテキスト切り詰め計算（`truncateNativeChatMessages`）では **1 枚あたり固定 `768` tokens** として加算（実モデルの視覚トークンも概ね `256`〜`2,048`）。 | 内部基準 **`768`** tokens / 枚 |

### 4.2 保守的 512px タイル式（`85 + 170 * (tilesX * tilesY)`、最大 `2,805` tokens）の評価
- **式の定義（`board_1797308068088.md` §3.3）**:
  - 長辺が `2048px` を超える場合のみ長辺 `2048px` へアスペクト比維持縮小（**短辺 `768px` 再縮小をあえて省略**）。
  - `tilesX = ceil(scaledW / 512)`（`1..4`）、`tilesY = ceil(scaledH / 512)`（`1..4`）、`tokens = 85 + 170 * (tilesX * tilesY)`（最小 `255`〜最大 `2,805` tokens）。
- **妥当性の結論**:
  1. **`OpenAiDriver` で `"detail": "high"` を明示指定することを前提条件として、Phase 1 の純 Dart ヒューリスティックとして妥当**である。
     - OpenAI タイル方式上限（`1,445`）、Claude 上限（`~1,600`）、Gemini 標準画像（`258`〜`1,548`）、Ollama 内部基準（`768`）のすべてに対して安全側（または同水準）に立つ。
     - OpenAI 最新パッチ方式（`gpt-5.4`〜`gpt-6-astra` `detail: "high"` 上限 `3,000` tokens）に対しても最大解像度時は `2,805` vs `3,000`（差 `195` tokens = 6.5%）に収まる。中解像度正方形（例: `1024x1024` で式 `765` vs パッチ方式 `1,229` / Gemini `1,032`〜`1,548`）では 1 枚あたり `450`〜`780` tokens 程度低く出る場合があるが、クラウドモデルのコンテキスト窓（`128k`〜`1M`）および `PagerWatermarkConfig(highWatermarkRatio: 0.85)` + `reservedOutputTokens`（15%・最大 `8,192` tokens）の安全マージンに対して十分吸収可能であり、逆にコンテキスト窓が小さいローカル Ollama モデル（8k〜32k、1 枚 `768` tokens）で過剰退避を起こさないバランスが良い。
  2. **もし `OpenAiDriver` で `detail` を省略（`"auto"`）したままにすると破綻する**: `gpt-5.5` / `gpt-5.6-*` / `gpt-6-astra` で `4096x4096` 画像 4 枚を送った場合、見積り `11,220` tokens に対し実消費 `78,644` tokens となり約 `67,000` tokens の過小見積りが発生する。したがって **`OpenAiDriver` の `input_image` には `"detail": "high"` を明示付与する設計補足が強く推奨される**。
  3. **Step 1 完了後のアンカー無効化必須性**: `gpt-4o-mini` のように課金換算で `usage.promptTokens` が 1 枚数万トークンに膨らむモデルや、実画像の視覚トークンが `usage.promptTokens` に含まれて返る全モデルにおいて、Step 2 で画像バイナリを Segment 2 から外した直後に **`memory.invalidateTokenAnchor()` を呼ばないと、Step 1 の大きな `promptTokens` が次ステップ以降のアンカーに残り続けて不要な Clean Page 退避を引き起こす**（`board_1797308068088.md` §3.2 ガード 3 の正当性が一次資料からも裏付けられた）。

---

## 5. PNG / JPEG / WebP コンテナ構造・EXIF `Orientation`・無劣化メタデータ除去仕様（外部一次資料の事実 + 実装必須ガード）

純 Dart（外部画像デコードライブラリ・FFI 不使用、`E3-1` 準拠）で安全にヘッダ寸法取得・アニメーション拒否・EXIF `Orientation` 抽出・無劣化メタデータ除去を行うためのバイトレベル仕様を整理する。

### 5.1 PNG（W3C PNG Specification 3rd Edition）
- **シグネチャ（先頭 8 bytes）**: `89 50 4E 47 0D 0A 1A 0A`。
- **チャンク共通構造**:
  - `[Length: uint32 BE (4B)][Type: ASCII (4B)][Data: Length B][CRC: uint32 BE (4B)]`（合計 `12 + Length` bytes）。
  - **境界ガード**: `Length > 0x7FFFFFFF` または `offset + 12 + Length > bytes.length` の場合は即座に破損（`EINVAL: INVALID_IMAGE_FORMAT`）として拒否する。
- **`IHDR` 寸法取得（必須先頭チャンク・offset `8`）**:
  - 先頭チャンクは必ず `Type == 'IHDR'` かつ `Length == 13` でなければならない。
  - `width = uint32BE(data, 0)`、`height = uint32BE(data, 4)`（PNG 仕様上 `0` は不正値）。
- **EXIF 抽出対象と除去対象チャンク**:
  - **除去前に読み取るチャンク**: `eXIf`（W3C PNG 3rd Ed. §11.3.2.5 標準 Exif チャンク。正規仕様では `"Exif\0\0"` なしの生 TIFF ヘッダ `II` / `MM` から始まるが、非準拠エンコーダ対策として先頭 `"Exif\0\0"` の有無を両方許容して §5.4 パーサへ渡す）。
  - **無劣化除去するメタデータチャンク**:
    - `eXIf`（Exif バイナリ）
    - `tEXt`（非圧縮 Latin-1 テキスト：作成ソフト・プロンプト・ホストパス等）
    - `zTXt`（zlib 圧縮テキスト）
    - `iTXt`（UTF-8 国際化テキスト：**PNG の XMP メタデータ `XML:com.adobe.xmp` も `iTXt` 内に格納されるため、`iTXt` 除去で XMP も同時に除去される**）
  - **保持すべき主要チャンク**: `IHDR`, `PLTE`, `tRNS`, `gAMA`, `cHRM`, `sRGB`, `iCCP`, `sBIT`, `pHYs`, `IDAT`, `IEND` 等の描画・色空間チャンクはそのままバイト単位で保持する（再圧縮ゼロ・画質劣化ゼロ）。
- **CRC-32 検証と終端検証**:
  - PNG の CRC-32（IEEE 802.3 多項式 `0xEDB88320`, 初期値 `0xFFFFFFFF`, 最終 XOR `0xFFFFFFFF`）は **`Length` を除いた `Type (4B) + Data (Length B)`** に対して計算される。
  - 保持チャンクは元バイト列（元の `CRC` を含む）をそのままコピーできるため再計算不要だが、破損・ポリグロット混入を Fail-Closed で弾くため、**少なくとも `IHDR`（推奨は全チャンク）の CRC-32 一致検証**、少なくとも 1 個の `IDAT` 存在確認、および **`IEND`（`Length == 0`, CRC `AE 42 60 82`）直後でファイルが過不足なく終了していること（末尾ゴミバイト禁止）** を検証する。

### 5.2 JPEG（ITU-T T.81 / ISO/IEC 10918-1）
- **シグネチャ**: 先頭 2 bytes が `SOI` (`FF D8`)、直後のバイトが `0xFF`。
- **マーカー走査規則（純 Dart パーサの必須落とし穴対策）**:
  1. **連続 `0xFF` パディング**: マーカー開始 `0xFF` の後に `0xFF` が連続する場合（`FF FF ... XX`）は仕様上合法な fill byte であり、`0xFF` 以外のマーカー識別バイト `marker` が出るまで読み飛ばす。`marker == 0x00` がヘッダ領域に出現した場合は不正データとして拒否する。
  2. **長さフィールドを持たない単独マーカー**: `SOI` (`0xD8`), `EOI` (`0xD9`), `TEM` (`0x01`), `RST0`〜`RST7` (`0xD0`〜`0xD7`) は 2 バイト単独であり後続 length を読んではならない。
  3. **セグメント長の検証**: 上記以外のマーカーは `segLen = uint16BE(bytes, pos)` を持つ。**`segLen` は自身の 2 バイトを含むため `segLen < 2` または `pos + segLen > bytes.length` は即座に `EINVAL: INVALID_IMAGE_FORMAT` で拒否**する（無限ループ・範囲外参照防止）。さらに異常に細切れな悪성マーカー列対策として、最大走査セグメント数上限（例: `4,096` セグメント以内）を設ける。
- **`SOFn`（Start of Frame）からの寸法取得（最重要トラップ）**:
  - **`0xFFC0`〜`0xFFCF` のうち、`0xFFC4` (`DHT`: ハフマンテーブル)、`0xFFC8` (`JPG` 予約)、`0xFFCC` (`DAC`: 算術符号条件) の 3 つは `SOFn` ではない！** 特に `DHT` (`0xFFC4`) は多くの JPEG で `SOF0`/`SOF2` より前に出現するため、`0xC4`/`0xC8`/`0xCC` を除外しないとハフマンテーブル値を画像の縦横サイズとして誤読する致命的バグになる。
  - 有効な `SOFn` は `marker` が `0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF` のいずれかであり、`segLen >= 8` を満たすもの。
  - **縦・横の順序に注意**: `SOFn` ペイロード先頭（`segLen` 2B の直後）は `[precision: 1B][height: uint16 BE (2B)][width: uint16 BE (2B)][numComponents: 1B]...` であり、**PNG/WebP と逆で `height` が先、`width` が後**である（`height == 0 || width == 0` は DNL 未解決・不正画像として拒否）。
- **EXIF 抽出・無劣化メタデータ除去・`SOS` 停止規則**:
  - **除去対象セグメント**:
    - `APP1` (`0xFFE1`): 先頭 6 bytes が `"Exif\0\0"` (`45 78 69 66 00 00`) の場合は除去前に §5.4 で `Orientation` を読み取る。なお JPEG の XMP (`"http://ns.adobe.com/xap/1.0/\0"`) も同じく `APP1` に格納されるため、**全 `APP1` セグメントを除去することで Exif と XMP の両方が確実に消去される**。
    - `COM` (`0xFFFE`): コメントセグメントをすべて除去する。
  - **保持すべき `APPn` セグメント**: `APP0` (`0xFFE0`, JFIF 解像度/サムネイル無害ヘッダ — ※もし JFIF サムネイル埋め込みも避けたい場合でも色空間に影響しない)、特に **`APP2` (`0xFFE2`, ICC プロファイル) と `APP14` (`0xFFEE`, Adobe 色空間変換フラグ YCbCr/CMYK/YCCK)** は除去すると色反転が起きるため必ず保持する。
  - **`SOS` (`0xFFDA`, Start of Scan) 到達時の停止**:
    - `SOS` に到達するまでに有効な `SOFn` 寸法が取得できていなければ不正 JPEG として拒否する。
    - `SOS` ヘッダ長（`segLen`）の境界検証を通過したら、**`SOS` マーカー先頭（`0xFF 0xDA`）からファイル末尾までを一切マーカー走査せずそのままバイナリコピーする**（スキャンデータ内のエントロピー符号化領域には `FF 00` バイトスタッフィングや `FF D0..D7` リスタートマーカー、プログレッシブ後続 `SOS` が含まれ、かつ圧縮ストリームには Exif/コメントは入らないため無劣化・高速に完結する。末尾または末尾付近に `EOI` `FF D9` が存在しない極端な途中切断ファイルは拒否できるよう最小限チェックする）。

### 5.3 WebP（IETF RFC 9649 & RFC 6386）
- **RIFF / WEBP コンテナヘッダ（先頭 12 bytes）**:
  - Offset `0..3`: `'RIFF'` (`52 49 46 46`)
  - Offset `4..7`: `riffSize = uint32LE(bytes, 4)`（Offset `8` 以降のバイト数 = `fileLength - 8`）
  - Offset `8..11`: `'WEBP'` (`57 45 42 50`)
  - **厳格整合条件**: `bytes.length >= 20`、`riffSize >= 12`、**`riffSize` は偶数**、かつ `8 + riffSize == bytes.length`（不足＝切断破損、超過＝末尾ポリグロット付加として Fail-Closed 拒否を推奨）。
- **RIFF チャンク構造と偶数バイトパディング規則（最重要）**:
  - 各チャンク: `[FourCC: 4B][chunkSize: uint32 LE (4B)][payload: chunkSize B][padding: (chunkSize & 1) B]`。
  - **`chunkSize` が奇数の場合、ペイロード直後に必ず 1 バイトの `0x00` パディングが付く**。ファイル上の物理チャンク消費長は `8 + chunkSize + (chunkSize & 1)` だが、**ヘッダの `chunkSize` 整数値自体にはパディングバイトを絶対に含めない**（RFC 9649 §2.3）。
- **3 種類の WebP レイアウトからの寸法取得とアニメーション拒否**:
  1. **Simple Lossy (`'VP8 '` — 4 文字目は ASCII スペース `0x20`)**:
     - `chunkSize >= 10` 必須。
     - ペイロード `p[0]`: `(p[0] & 0x01) == 0`（RFC 6386 §9.1 Keyframe ビット、`1` はインターフレームのため静止画不正）。
     - ペイロード `p[3..5]`: スタートコード **`9D 01 2A`** 必須。
     - `width = uint16LE(p, 6) & 0x3FFF`、`height = uint16LE(p, 8) & 0x3FFF`（上位 2 bit はスケールフラグのため `0x3FFF` マスク必須）。
  2. **Simple Lossless (`'VP8L'`)**:
     - `chunkSize >= 5` かつ先頭シグネチャ **`p[0] == 0x2F`** 必須。
     - `bits = uint32LE(p, 1)`:
       - `width = (bits & 0x3FFF) + 1`（14-bit + 1、最大 `16384`）
       - `height = ((bits >> 14) & 0x3FFF) + 1`（14-bit + 1、最大 `16384`）
       - `version = (bits >> 29) & 0x07` — RFC 9649 §3.4 により **`version == 0` 以外はエラー拒否必須**。
  3. **Extended Format (`'VP8X'` — 必ず先頭チャンク offset `12`、`chunkSize == 10`)**:
     - **フラグバイト `flags = p[0]`（ファイル offset `20`）の正確なビットマスク（RFC 9649 Figure 7 MSB-first 図 `|Rsv(2)|I|L|E|X|A|R|` ＝ `libwebp/mux_types.h` LSB ビット値）**:
       - `0x20` (`1 << 5`): `ICCP_FLAG` (`I` — `ICCP` チャンク存在)
       - `0x10` (`1 << 4`): `ALPHA_FLAG` (`L` — アルファ透過存在)
       - **`0x08` (`1 << 3`): `EXIF_FLAG` (`E` — `EXIF` チャンク存在)**
       - **`0x04` (`1 << 2`): `XMP_FLAG` (`X` — `XMP ` チャンク存在)**
       - **`0x02` (`1 << 1`): `ANIMATION_FLAG` (`A` — アニメーション WebP)**
       - `0xC1` (`0xC0 | 0x01`): 予約ビット
       - ※注意: 一部の非公式解説記事で RFC 図の左からのビット番号 `3, 4` を `1<<3, 1<<4` と取り違えて `XMP=0x10` と誤記している例があるが、RFC 9649 Figure 7 および Google `libwebp` `mux_types.h` の正規値は **`ANIMATION = 0x02`, `XMP = 0x04`, `EXIF = 0x08`, `ALPHA = 0x10`, `ICCP = 0x20`** である。
     - **アニメーション WebP 拒否**: `(flags & 0x02) != 0`、**またはチャンク走査中に `'ANIM'` / `'ANMF'` チャンクが 1 個でも出現した場合**は `EINVAL: INVALID_IMAGE_FORMAT` で拒否する（フラグ偽装対策）。
     - **キャンバス寸法（24-bit LE + 1）**:
       - `canvasWidth = 1 + (p[4] | (p[5] << 8) | (p[6] << 16))`
       - `canvasHeight = 1 + (p[7] | (p[8] << 8) | (p[9] << 16))`
     - **デコンプレッションボム偽装防止クロスチェック**: `VP8X` キャンバス寸法を `100x100` と偽りつつ内部の `'VP8 '` / `'VP8L'` ビットストリームに `16383x16383` を格納する攻撃を防ぐため、`VP8X` ファイルでも後続の静止画ビットストリームチャンク（`'VP8 '` または `'VP8L'` が最低 1 個必須）のヘッダ寸法を併せて検証し、キャンバス寸法とビットストリーム寸法の双方が制限値（`1..4096`, `<= 16MP`, `<= 20:1`）を満たすことを確認する。
- **WebP 無劣化メタデータ除去と RIFF 再構築の 3 必須手順**:
  1. **`'EXIF'` および `'XMP '`（4 文字目は ASCII スペース `0x20`！）チャンクの除去**:
     - `'EXIF'` チャンクがあれば除去前に §5.4 パーサで `Orientation` を抽出する（RFC 9649 上は生 TIFF だが、`Exif\0\0` プレフィックス付きで書き出す実装が広く存在するため両方対応必須）。
     - `'EXIF'` と `'XMP '` チャンク本体（`8 + chunkSize`）および奇数長時の直後 1 バイトパディングを出力から除外する。
  2. **`VP8X` フラグビットのクリア（必須）**:
     - `VP8X` が存在する場合、ペイロード先頭バイト `p[0]` から `EXIF_FLAG (0x08)` と `XMP_FLAG (0x04)` を必ずクリアする（`p[0] = p[0] & ~0x0C`）。これを忘れると `libwebp` 等の厳格デマルチプレクサが「フラグ ON なのにチャンク欠落」としてデコードエラーを起こす。なおフラグクリア後に `VP8X` チャンク自体を残す構造は RFC 9649 Figure 16 で正式に合法である。
  3. **RIFF `File Size`（offset `4..7`, `uint32 LE`）の再計算とパディング維持**:
     - 保持する各チャンクを書き出す際、`chunkSize` が奇数のチャンクには必ず `0x00` パディング 1 バイトを付与する。
     - 最終出力バイト列長 `out.length` に対し、`newRiffSize = out.length - 8` を offset `4..7` に Little-Endian 32-bit 整数で書き戻す。

### 5.4 EXIF TIFF ヘッダおよび `Orientation` (`0x0112`) 共通パーサ仕様（JEITA CP-3451C / Exif 2.3）
- **入力**: JPEG `APP1`（`"Exif\0\0"` 確認済み）、PNG `eXIf`、WebP `EXIF` のチャンクペイロード `Uint8List`。
- **手順**:
  1. **プレフィックス正規化**: 先頭 6 bytes が `45 78 69 66 00 00` (`"Exif\0\0"`) なら `tiffStart = 6`、そうでなければ `tiffStart = 0`。残り長が `8` 未満なら終了（`null`）。
  2. **バイトオーダーと TIFF マジック確認**:
     - `bytes[tiffStart..tiffStart+1]` が `49 49` (`"II"`) → Little-Endian、`4D 4D` (`"MM"`) → Big-Endian、それ以外は非 Exif TIFF として終了。
     - `uint16(tiffStart + 2) == 0x002A`（42）を確認。
     - `ifd0Offset = uint32(tiffStart + 4)`。`ifd0Offset < 8` または `tiffStart + ifd0Offset + 2 > bytes.length` なら終了。
  3. **0th IFD (IFD0) エントリ走査**:
     - `entryCount = uint16(tiffStart + ifd0Offset)`。
     - 各エントリ `i`（`0 <= i < entryCount`、`entryPos = tiffStart + ifd0Offset + 2 + i * 12`、`entryPos + 12 <= bytes.length` で境界保護）について:
       - `tag = uint16(entryPos)` が **`0x0112`** (`Orientation`) のとき:
       - `fieldType = uint16(entryPos + 2)`, `count = uint32(entryPos + 4)`。
       - 正規仕様は `fieldType == 3` (`SHORT`, 2B) かつ `count == 1`。**重要（Big-Endian 左詰め規則）**: TIFF の 4 バイト値オフセット欄（`entryPos + 8 .. entryPos + 11`）に 4 バイト以下の値をインライン格納する際、値は先頭（左）詰めになるため、**Little-Endian (`"II"`) でも Big-Endian (`"MM"`) でも `uint16(entryPos + 8)` を指定エンディアンで読むのが正解**である（Big-Endian で `uint32(entryPos + 8)` を読むと `val << 16` に化ける）。非準拠カメラの `fieldType == 4` (`LONG`, `count == 1`) のみ `uint32(entryPos + 8)` を読む。
       - 読み取った値が `1..8` の範囲内であればその整数を返し、範囲外は無視（または `null`）とする。
- **異常 EXIF への耐性方針**: コンテナ自体のチャンク境界が健全である限り、内部 EXIF IFD ポインタが壊れていても例外クラッシュさせず `Orientation` 未検出（`null`）として安全に該当メタデータチャンクごと除去する（画像の本体ピクセルは健全かつ EXIF は保存前に完全削除されるため）。

---

## 6. `board_1797308068088.md`（§3.3 / §3.4 / §3.5）との照合まとめ（判断・経験則）

### 6.1 そのまま確定できる設計事項（一次資料・実コード双方と完全一致）
1. **7 プロバイダの基本 Wire 構造（§3.5）**:
   - OpenAI Responses API (`/v1/responses`) の `{"type": "input_image", "image_url": "data:<mime>;base64,<b64>"}`（**`image_url` が文字列**であること）および画像のみ `content` 配列。
   - OpenAI Chat Completions 互換 3 ドライバ（OpenRouter / Nous Portal / `openai-compat`）の `{"type": "image_url", "image_url": {"url": "data:<mime>;base64,<b64>"}}`、およびテキスト空時に `text` ブロックを省略する規則。
   - Gemini `v1beta` の `{"inlineData": {"mimeType": ..., "data": "<raw_b64>"}}`（camelCase・`data:` 無し）、画像のみ `parts`、`cachedContent` との併用、および `cachedContent` 400 フォールバック再送後の 400 エラー正規化到達経路（`gemini_driver.dart:539-564`）。
   - Ollama `/api/chat` の `images: ["<raw_b64>", ...]`（`data:` プレフィックス無し・生 Base64 配列、PNG/JPEG/WebP 全対応、画像のみ時 `content: ""`）。
2. **追加 HTTP 0 回でのカタログ Vision Capability 採取（§3.5）**:
   - OpenRouter / Nous Portal の `architecture.input_modalities.contains("image")`、および Local Ollama / Ollama Cloud `/api/tags`・`/api/show` の `capabilities.contains("vision")` はすべて一次仕様と現行 `ModelCatalogService` / `OllamaMetadataClient` の既存取得ペイロードにそのまま存在する。
3. **512px タイル見積り式と Step 1 アンカー無効化（§3.2 / §3.3）**:
   - `85 + 170 * (tilesX * tilesY)`（`255`〜`2,805` tokens）＋ Step 1 コミット直後の `memory.invalidateTokenAnchor()` は、下記 §6.2(1) の `detail: "high"` 指定と組み合わせることで全プロバイダに対して安全に機能する。

### 6.2 設計書（`40_specification.md` 等）へ反映・補足すべき技術的注意点
1. **【重要・`D-1705` / `D-1703`】`OpenAiDriver` の `input_image` には `"detail": "high"` を明示指定する**:
   - 理由 ①: Responses API OpenAPI (`create.md`) の `ResponseInputImage` で `detail` が non-optional 表記である。
   - 理由 ②: `gpt-5.5` / `gpt-5.6-*` / `gpt-6-astra` では `detail` 省略（`"auto"`）が `"original"`（最大 `30,000` パッチ、`4096x4096` 1 枚で `19,661` tokens）になり、`2,805` tokens 見積りを最大約 7 倍超過する。`"detail": "high"` を指定すれば全モデルで最大 `3,000` tokens（または `1,445` tokens）以下に抑えられる。
2. **【重要・`D-1705`】`OllamaMetadataClient.resolveVisionCapability` と非対応モデル HTTP 500 正規化**:
   - `OllamaMetadataClient` では非思考モデル（`payload['thinking'] == null`）でも `/api/show` 成功時に `thinkingNegativeUntilUtc`（30 秒）が立つため、`resolveVisionCapability` は **`thinkingNegativeUntilUtc` を参照せず 10 分 positive `showPayload` キャッシュの `capabilities` リストを直接読む**こと（通信失敗時のみ負キャッシュまたは `unknown`）。
   - Ollama `ChatHandler` は `CapabilityVision` を事前 400 検査しないため、`unknown` モデル（`/api/show` タイムアウトや `mmproj` 欠落カスタム GGUF）へ画像を送ると **HTTP 500 (`"missing data required for image input"`)** が返る。`hasImageInput: true` 時は `400/422` だけでなく、**エラー本文が `"missing data required for image input"` / `"does not support vision"` / `"image input"` 等を含む HTTP 500（および NDJSON 初回 `error` チャンク）も `EPROVIDER: VISION_NOT_SUPPORTED` (`recoverable: false`, リトライ 0 回) へ正規化**すること。
   - 逆に、事前判定で **`VisionCapability.supported` が確定しているモデル**での `400/422`（コンテキスト長超過・推論強度値エラー・ツールスキーマ不正等）まで無条件に `VISION_NOT_SUPPORTED` へ潰さないよう、「無条件 `400/422` → `VISION_NOT_SUPPORTED` 正規化は `VisionCapability.unknown` のとき、または `errorBody` が vision/image/modality 非対応を示すときに限定する」条件分岐が安全である。
3. **【重要・`D-1704`】純 Dart 画像パーサ＆無劣化ストリッパの実装必須ガード**:
   - **WebP**: ① `EXIF`/`XMP `（4 文字目スペース `0x20`）除去時は奇数 `chunkSize` 直後の `0x00` パディング 1B も一緒に除去し、保持チャンク書き出し時も奇数長パディングを維持すること、② `VP8X` 存在時はペイロード byte 0（file offset `20`）のビットマスク **`EXIF_FLAG = 0x08` / `XMP_FLAG = 0x04` を必ずクリア**（`ANIMATION_FLAG = 0x02` または `ANIM`/`ANMF` チャンク出現でアニメ拒否）すること、③ 最後に RIFF ヘッダ offset `4..7` (`uint32 LE`) を `out.length - 8` で再計算し、④ `VP8X` キャンバス寸法と内部 `VP8 `/`VP8L` ビットストリーム寸法の双方を上限検証すること。
   - **JPEG**: ① `SOFn` 判定は `0xFFC0..0xFFCF` から **`0xFFC4` (`DHT`), `0xFFC8` (`JPG`), `0xFFCC` (`DAC`) を必ず除外**し、`height`（先）→ `width`（後）の順で読むこと、② `segLen >= 2` 境界と最大セグメント数上限を守り、`SOS` (`0xFFDA`) 到達後は末尾までそのままコピーすること、③ `APP1` + `COM` のみ除去し色空間用の `APP2`/`APP14` は保持すること。
   - **PNG**: ① `IHDR` が先頭チャンク（`Length == 13`）であること・CRC-32（`Type + Data` 対象）・`IEND` 終端一致（末尾ゴミ無し）を検証すること、② `eXIf`/`tEXt`/`zTXt`/`iTXt`（XMP 含む）を除去すること。
   - **EXIF `Orientation` (`0x0112`)**: `"Exif\0\0"` プレフィックス有無の両対応（JPEG/WebP/PNG 横断）と、TIFF `SHORT` (`type == 3`, `count == 1`) の Big-Endian 左詰め規則（`entryPos + 8` の `uint16` 読み取り）を守ること。

---

## 7. 未確認事項・残リスクと再確認条件

| 未確認項目 | 影響 / 残リスク | 次に必要な観測・再確認トリガー |
| --- | --- | --- |
| 各クラウド API 実機への画像インライン送信ライブ疎通（OpenAI `/v1/responses`、OpenRouter、Nous Portal、Gemini `v1beta`、Ollama Cloud） | 一次資料スキーマ・公式 SDK 実装で裏付け済みだが、実機 HTTP 200 と非対応モデル送信時の正確な 400 エラーメッセージ文字列は今回の無課金調査では未実測 | 実装工程（または利用者許可のある実機 E2 試験）でモック HTTP テストに加え、利用可能な環境（まず無課金の Local Ollama、必要に応じ各 API）で 1x1 PNG 等による最小疎通を確認 |
| ローカル `openai-compat`（`llama-server`, vLLM, LM Studio, Strata 等）における画像のみ `content: [{"type": "image_url", ...}]` の受理差 | 一部ローカルサーバーの古い Jinja チャットテンプレートが `text` パート欠落時にテンプレート評価エラーを返す可能性 | `openai-compat` 実サーバー起動時の疎通確認時（OpenAI / OpenRouter 標準どおり `text` 省略を基本とし、問題観測時のみ `openai-compat` 限定の扱いを検討） |
| Gemini `GET /v1beta/models` からの静的な非 Vision モデル識別精度 | `v1beta/models` には `input_modalities` 配列が無く、`*-tts` や `lyria-*` 等も `generateContent` を持つ（`2026-11-21` 実測） | 既知の音声/音楽専用サフィックス（`-tts`, `lyria-` 等）を `VisionCapabilityResolver` で `unsupported` 判定しつつ、未知モデルは `unknown` として送信時 400 → `VISION_NOT_SUPPORTED` 正規化で安全に捕捉する |
