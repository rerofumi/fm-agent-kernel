# LLM 推論強度（Reasoning Effort / Thinking）プロバイダ仕様・ACP `thought_level` リファレンス

- **確認日**: `2026-12-01`（外部一次資料 `PT-02a` 確認 + ローカル実コード静精査 / 同日 `ynquplrl dafb4f7e` 実装・モック HTTP 検証完了確認）
- **関連プラン**: `docs/plan_20261201_reasoning_effort/`
- **対象範囲**: OpenAI Responses API / Chat Completions、OpenRouter、Google Gemini `v1beta`（Gemini 3+）、Ollama Native（`/api/chat`・`/api/show`）、Nous Portal、OpenAI 互換（`openai-compat`）、ACP v1 `configOptions`
- **証跡の区分**: 本文は「外部一次資料の事実」「ローカルコード確認事実」「判断・経験則」「未確認事項」を明示的に分離する。外部プロバイダ実機へのライブ疎通・パラメータ実測は未実施（§5 参照）。

---

## 1. 領域の前提とプロバイダ横断マトリクス（外部資料の事実）

推論モデル（Reasoning / Thinking モデル）は回答生成前の内部思考量（推論強度・思考トークン消費量）を制御するパラメータを持つが、プロバイダ・API・モデル世代ごとに **wire 表現・受理値域・無効化可否・非対応値時の挙動（400 エラー vs サイレントフォールバック）** が大きく異なる。

| プロバイダ / API | wire フィールド | 値域 / 型 | 思考オフ表現 | 非対応値・非対応モデル時の挙動 |
| --- | --- | --- | --- | --- |
| OpenAI Responses (`POST /v1/responses`) | `reasoning: { effort?, summary? }` | `"none" \| "minimal" \| "low" \| "medium" \| "high" \| "xhigh" \| "max" \| null` | `"none"`（一部モデル拒否） | 非 reasoning モデルは省略必須。モデル非対応値（例: `gpt-6-astra` へ `"none"`）は HTTP 400 |
| OpenAI Chat Completions (`POST /v1/chat/completions`) | トップレベル `reasoning_effort` | `"none" \| "minimal" \| "low" \| "medium" \| "high" \| "xhigh" \| "max" \| null` | `"none"`（モデル依存） | モデル非対応値・非 reasoning モデルで 400 |
| OpenRouter (`POST /api/v1/chat/completions`) | `reasoning: { effort?, enabled?, max_tokens?, exclude? }`（または `reasoning_effort`） | `effort`: OpenAI 同一 7 段階、`enabled`: `bool` | `effort: "none"` または `enabled: false` | `GET /api/v1/models` で `reasoning.mandatory: true` のモデルは `none` 拒否 |
| Gemini `v1beta`（**Gemini 3+ のみ**） | `generationConfig.thinkingConfig.{thinkingLevel, includeThoughts}` | `MINIMAL`〜`XHIGH`（REST 例は小文字 `"minimal"`〜`"xhigh"`） | **不可**（`"minimal"` が最小） | Gemini 2.5 以前へ `thinkingLevel` 送出はエラー。モデル非対応レベルもエラー |
| Ollama Native (`POST /api/chat`) | トップレベル `think` | `boolean \| string \| null`（モデルごとに `thinking.values` 定義） | `false`（モデルにより下限へ丸め） | 非思考モデルへ `think: true` は HTTP 400。boolean-only モデルへ文字列送出は **400 にならず `default` へサイレントフォールバック** |
| Nous Portal (`POST /v1/chat/completions`) | OpenAPI 上未定義 | — | — | Hermes 4 は system prompt 方式。他社モデルでの受理可否は未確認 |
| `openai-compat` (`llama-server` 等) | サーバー実装依存 | 実装依存 | 実装依存 | 未確認（サーバーごとに無視・受理・400 が分岐しうる） |

---

## 2. プロバイダ別 wire 仕様とモデル制約（外部資料の事実）

### 2.1 OpenAI API（Responses API / Chat Completions）
- **出典（確認日 `2026-12-01`）**: OpenAI Responses Create Reference、Reasoning Guide、GPT-5.4 Guide、Chat Completions Create Reference。
- **Responses API (`POST /v1/responses`)**:
  - `reasoning: { effort?: "none" | "minimal" | "low" | "medium" | "high" | "xhigh" | "max" | null, summary?: "auto" | "concise" | "detailed" | null }`。
  - **モデル世代別サポート値域**:
    - `o1` / `o3` / `o3-mini` / `o4-mini`: `low`, `medium`, `high`
    - `gpt-5`: `minimal`, `low`, `medium`, `high`
    - `gpt-5.1`: `none`, `low`, `medium`, `high`
    - `gpt-5.2` / `gpt-5.4`: `none`, `low`, `medium`, `high`, `xhigh`
    - `gpt-5.4-pro`: `medium`, `high`, `xhigh`
    - `gpt-5.5` / `gpt-6.*`: `max` が追加。ただし `gpt-6-astra` / `gpt-6.2-astra` / `gpt-6.2-sol` は `none` で HTTP 400、`gpt-6.1-sol` は `none` / `minimal` 双方を拒否する。
  - 非 reasoning モデル（`gpt-4o`, `gpt-4.1` 等）に対しては `reasoning` フィールド自体を省略しなければならない。
- **Chat Completions (`POST /v1/chat/completions`)**: トップレベル `reasoning_effort` に同 7 値（または `null`）を指定する。

### 2.2 OpenRouter (`POST /api/v1/chat/completions`)
- **出典（確認日 `2026-12-01`）**: OpenRouter Reasoning Tokens Guide、Create Chat Completion Reference、Parameters Reference。
- `reasoning: { effort?: "none" | "minimal" | "low" | "medium" | "high" | "xhigh" | "max", enabled?: bool, max_tokens?: int, exclude?: bool }`。
- トップレベル `reasoning_effort` は `reasoning.effort` と等価なショートハンド。
- 推論無効化は `effort: "none"` と `enabled: false` の双方で表現可能。ただし `GET /api/v1/models` が返すメタデータで `reasoning.mandatory: true` となっているモデルは `none` を拒否する。

### 2.3 Google Gemini API (`POST /v1beta/models/{model}:streamGenerateContent`)
- **出典（確認日 `2026-12-01`）**: AI Studio GenerateContent Reference、Thinking Guide、Gemini 3 Pro / 3.1 Pro Model Docs。
- **対象世代制約**: 本仕様（`thinkingLevel`）は **Gemini 3 系以降のみ対象**。Gemini 2.5 系以前へ `thinkingLevel` を送出するとエラーとなる（2.5 系は別機構であり本設計の対象外）。
- **wire 構造**: `generationConfig.thinkingConfig` に以下を指定する。
  - `thinkingLevel`: Protobuf enum は `MINIMAL` / `LOW` / `MEDIUM` / `HIGH` / `XHIGH`（公式 REST 例では小文字 `"minimal"`, `"low"`, `"medium"`, `"high"`, `"xhigh"` を使用）。
  - `includeThoughts`: `boolean`（既定 `false`）。思考パートをレスポンスへ含めるかの制御。
- **モデル別対応値域**:
  - `gemini-3-pro-preview`: `low`, `high`
  - `gemini-3.1-pro-preview`: `low`, `medium`, `high`
  - `gemini-3-flash-preview` / `3.1-flash-lite` / `3.5-flash-lite` / `3.6-flash`: `minimal`, `low`, `medium`, `high`
  - `gemini-3.8-flash` / `4-carbon` / `4-argon`: `low`, `medium`, `high`
  - `gemini-4-neon` / `4-hydrogen`: `low`, `medium`, `high`, `xhigh`
- 思考の完全無効化は不可（最小は対応モデルでの `"minimal"`、非対応 Pro 系では `"low"`）。

### 2.4 Ollama Native API (`POST /api/chat`・`POST /api/show`)
- **出典（確認日 `2026-12-01`）**: Ollama Thinking Docs、Chat API Docs、および `ollama/ollama` ソース（`types/model/thinking.go`, `model/renderers/thinking.go`, `server/routes.go`, `model/renderers/{gemma4,qwen35,deepseek3}.go`）。
- **wire 構造**: トップレベル `think`: `boolean | string | null`。
- **能力判別**: `POST /api/show` のレスポンス内 `thinking: { values, default }` からモデルごとの受理値一覧と既定値を取得できる。
- **最重要な落とし穴（サイレントフォールバック）**:
  - `gemma4` / `qwen3.5` / `deepseek3.1` 等の **boolean-only renderer モデル**（`thinking.values: [false, true]`）へ `"low"` / `"medium"` / `"high"` のような文字列を送出すると、**HTTP 400 エラーにならず `thinking.values` 不一致として `default` へサイレントフォールバックする**。
  - `gemma4` / `deepseek3.1` では `default` が `false` のため、文字列レベルを指定すると意図に反して **思考がサイレントにオフになる**。
  - 一方、文字列レベル対応モデルの例として `gpt-oss` は `["low", "medium", "high"]`（`false` を指定しても `"low"` へ解決）、`qwen3.8` は `[false, "low", "medium", "xhigh"]` を持つ。
  - 非思考モデルへ `think: true` を送出した場合は HTTP 400 が返却される。

### 2.5 Nous Portal & OpenAI 互換（`openai-compat`）
- **Nous Portal**（出典: `https://portal.nousresearch.com/api/openapi`、確認日 `2026-12-01`）: OpenAPI スキーマ上 `reasoning_effort` / `reasoning` は未定義。Hermes 4 の思考切替は system prompt 方式が案内されている。
- **ローカル `openai-compat`**（`llama-server`, Strata, vLLM 等）: OpenAI Chat Completions 互換エンドポイントだが、`reasoning_effort` の受理・無視・エラー挙動はサーバー実装に依存する。

### 2.6 ACP v1 `configOptions`
- **出典（確認日 `2026-12-01`）**: ACP v1 Session Config Options 仕様（`protocol/v1/session-config-options`）。
- 標準予約 `category` は `mode`, `model`, `model_config`, `speed`, **`thought_level`** の 5 種。推論強度選択には **`category: "thought_level"`** を用いるのがプロトコル標準である。
- `session/set_config_option` の応答は変更対象単体ではなく、**更新後の全 `configOptions` 配列** を返却する仕様となっている（モデル切替に伴って選択可能な `thought_level` 候補を動的再構成し、即座にクライアントへ同期できる）。

---

## 3. ローカルコード確認事実（`2026-12-01` 静的代码精査・実装完了後追記）

以下は計画時点（基準 `commit 82990512`）の静的代码精査結果である。なお、同日 `ynquplrl dafb4f7e` にて全 4 パッケージ（`ReasoningEffort`・`ReasoningEffortMapper`・全 7 ドライバ・`ReasoningEffortResolver`・ACP `configOptions` `id: 'reasoning_effort'` / `category: 'thought_level'`・CLI/Kanban）が実装され、全 94 テストファイル・600 テストケース（モック HTTP・ユニット・統合・AOT 3 `.exe` 起動確認）の pass を確認済み（外部クラウド実機ライブ疎通は引き続き §5 の未確認事項として管理）。

| 層 / ファイル | 観測した現行実装の事実 |
| --- | --- |
| `packages/agent_kernel/lib/src/llm_driver.dart` | `LlmChatRequest` のフィールドは `sessionId`, `sessionUuid`, `model`, `prompt`, `turnIndex`, `temperature`, `maxTokens`, `stream` のみ。推論強度フィールド未定義。全パッケージで `reasoning_effort` / `thinkingConfig` の参照は 0 件。 |
| `packages/agent_drivers/lib/src/llm/openai_driver.dart` | `OpenAiDriver` は `/v1/responses` を使用。`isReasoningModel` は `RegExp(r'^(o1\|o3\|o4\|gpt-[5-9]\|gpt-[1-9]\d+)(?:$\|[-._])', caseSensitive: false)` で判定。該当時は `temperature` を省略し `include: ['reasoning.encrypted_content']` のみ送出（`reasoning` キー未送出）。 |
| `packages/agent_drivers/lib/src/llm/gemini_driver.dart` | `GeminiDriver` は `v1beta` ネイティブ REST を使用。`buildRequestBody` は `temperature`/`maxTokens` のみで `generationConfig` を生成（`thinkingConfig` 未送出）。明示キャッシュ使用時は `cachedContent` を設定し `systemInstruction`/`tools` を省略するが `generationConfig` は独立送出。 |
| `packages/agent_drivers/lib/src/llm/ollama_driver.dart` | `OllamaDriver` は `/api/chat` を使用。`buildRequestBody` は `model`, `messages`, `tools`, `stream`, `keep_alive`, `options`（`temperature`, `num_predict`）のみ送出（`think` 未送出）。既存 `context_window_resolver.dart` の `_probeOllamaShow` が既に `POST /api/show` を呼ぶ経路を保持。 |
| `packages/agent_drivers/lib/src/llm/open_ai_compat_driver.dart` および継承 3 種 | 基底 `OpenAiCompatDriver.buildRequestBody` は `model`, `messages`, `tools`, `stream`, `stream_options`, `temperature`, `max_tokens` のみ送出。`OpenRouterDriver` / `NousPortalDriver` は `session_id`・`cache_control` を追加するが推論制御未送出。`LocalOpenAiCompatDriver` は基底をそのまま継承。 |
| `packages/agent_acp/lib/src/acp_server.dart` | `buildConfigOptions()` は `id: 'model'`, `category: 'model'` の 1 要素のみ返却。`thought_level` オプションは未実装。 |

---

## 4. 設計・実装に向けた判断と経験則

本節は外部一次資料と現行コード境界から導いた実装上の判断材料であり、製品スコープの採否決定はプラン正本に従う。

1. **既定値（未指定 / `default`）は「wire フィールド省略」を基本とする**
   - 非 reasoning モデル（OpenAI `gpt-4o`/`4.1`、Ollama 非思考モデル、Gemini 2.5 以前）や仕様未定義プロバイダ（Nous Portal、`openai-compat`）に対する 400 エラーや予期せぬ挙動変更を防ぐため、未指定時はパラメータを送出しない設計が最も安全である。
2. **Ollama は文字列を直接送らず、モデル種別／`/api/show` `thinking.values` 解決を挟む**
   - boolean-only モデル（`gemma4`, `qwen3.5`, `deepseek3.1`）へ文字列を送るとエラーなしに思考がオフになるため、`/api/show` の `thinking.values`（およびオフライン時のモデルファミリ既定表）に基づき「boolean-only なら `off`→`false` / 非 `off`→`true`」「文字列リストなら最近傍シフト」「非思考モデルなら `off` 時は `false` または省略、非 `off` 時は `think` 省略」と射影する必要がある。
3. **モデル別値域差の扱い（抽象値保持＋送信時最近傍シフト）**
   - 統一レベル（`off` / `minimal` / `low` / `medium` / `high` / `xhigh` / `max`）とプロバイダ・モデルごとの対応値域は一致しない（例: `gemini-3-pro-preview` は `medium` 非対応、`gpt-5.4` は `minimal`/`max` 非対応、`gpt-6-astra` や OpenRouter `reasoning.mandatory: true` は `none` 拒否）。セッションにはユーザー指定の抽象値を保持しつつ、送信時にドライバ側で対象モデルの許容集合へ最近傍シフトする責務分担が明快である。
4. **Gemini 3+ 判定と `includeThoughts` の分離**
   - `thinkingLevel` 送出対象は Gemini 3 系以降に限定するモデル判定ガードが必須。`includeThoughts` は推論強度ではなく思考トレース露出設定であり、既存 `thought` パート処理・署名エコーバックとの整合を保ちながら扱うのが望ましい。
5. **OpenAI `isReasoningModel` との整合**
   - 現行 `OpenAiDriver.isReasoningModel` は `o1`/`o3`/`o4`/`gpt-5+` を一括判定しているが、値域は `o*` / `gpt-5` / `gpt-5.1` / `gpt-5.2+` / `gpt-5.4-pro` / `gpt-6.*` で細分化されている。非 reasoning モデルへ `reasoning` を送らないガードとして既存判定を再利用しつつ、サブファミリ別の値域表と最近傍シフトを備える必要がある。

---

## 5. 未確認事項・残リスクと必要な追加観測

| 未確認項目 | 阻害する判断 / 残リスク | 次に必要な観測（検証条件） |
| --- | --- | --- |
| 各クラウド API 実機疎通（OpenAI Responses / OpenRouter / Gemini 3+） | ドキュメント記載の enum 文字列大小文字（特に Gemini REST の `"low"` vs `"LOW"`）・`gpt-6.*` / `mandatory` モデルの正確な 400 エラー形式が実機未確認 | 環境変数（`OPENAI_API_KEY`, `OPENROUTER_API_KEY`, `GEMINI_API_KEY`）で最小リクエストを送り、HTTP 200 / 400 と思考トークン変化を実測 |
| Ollama 実機（ローカル・Cloud）の `POST /api/show` `thinking` 構造 | 実運用環境の Ollama バージョンで `thinking: { values, default }` が全モデル（Cloud 含む）で返るか未確認 | ローカル Ollama および `ollama-cloud` に対し `/api/show` と `/api/chat`（`think` 変化）を実測し、未返却時のフォールバック条件を確認 |
| Nous Portal の他社ゲートウェイモデルでの `reasoning` / `reasoning_effort` 受理可否 | OpenAPI 未定義のため、送出時に無視されるか HTTP 400（厳格バリデーション）になるか不明 | `NOUS_API_KEY` で実機リクエストを 1 回送信し、受理・無視・400 の別を観測 |
| ローカル `openai-compat`（`llama-server`, Strata 等）の `reasoning_effort` 挙動 | サーバー種別・版により受理・無視・400 が異なるリスク | 対象ローカルサーバー起動環境で `reasoning_effort` 付きリクエストを実測し、挙動を確認 |
| Gemini 3+ の明示キャッシュ (`cachedContent`) と `generationConfig.thinkingConfig` 併用 | 明示キャッシュ作成後にターン単位で `thinkingLevel` を変更できるか一次資料上で未確認 | `GEMINI_API_KEY` 実機で `cachedContent` 指定リクエストに `thinkingConfig` を付与し HTTP 200 と思考変化を確認 |
