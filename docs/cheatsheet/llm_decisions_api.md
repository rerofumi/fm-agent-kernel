# LLM Decisions / System One API マルチプロバイダ Wire 仕様・画像入力・`openai-compat` 吸収・現行コード境界リファレンス

- **確認日**: `2026-12-26`（外部公式一次資料精査 + ローカル CLI 実測 + 基準ソース版 Git HEAD `41491ccb16167c4d6752b54142f1d7b09581ca21` 静的コード照合 `E3`）
- **関連プラン**: `docs/plan_20261226_ring1_decision/`（作業 `PT-01a`）
- **対象範囲**:
  1. 束石に実装済みの全 7 LLM プロバイダ（`local-ollama`, `ollama-cloud`, `openrouter`, `openai`, `gemini`, `openai-compat`, `nous-portal`）における Decisions / System One 系 API 対応状況・リクエスト／レスポンス Wire 仕様・画像マルチモーダル仕様（および音声入力を今回除外する技術根拠）
  2. `openai-compat` による TypeSafe Jev / Cloudflare Clef / vLLM / LiteLLM の吸収可否（2 系統 `wireFormat` 切替・チャット用 `openai-compat` との専用 `baseUrl` 併用条件・API キー環境変数参照・SSRF／`SecretRedactor` 境界）
  3. 現行 `packages/agent_drivers` / `packages/agent_kernel` との干渉・再利用境界（チャット用 `ModelCatalogService` への混入有無、`models.json` 設定分離理由、`PureDartImageSanitizer`・`FileMediaBlobStore`・VFS/`io_spill` 読取境界、`QuotaConsumption.recordUsage` マッピング、最大質問数超過時のチャンク分割境界）
- **証跡の区分**: 本文は「外部資料の事実」「ローカルで確認した事実」「判断・経験則」「未確認」を明示的に区別する。実行環境がネットワーク隔離サンドボックス内のため、コマンドからの外部／LAN HTTP ライブ通信は未実施である（§4 参照）。

---

## 1. 領域の基本概念・対象範囲・音声除外の技術根拠

### 1.1 Decisions / System One 系 API の基本構造（外部資料の事実）
従来のチャット／生成 LLM（System Two：トークンを逐次自己回帰生成し、自由文や JSON 文字列を出力する方式）と異なり、**Decisions / System One 系 API** は以下の共通特性を持つ。

- **単一フォワードパス並列評価**: 共有の評価対象データ（`state` または `input`：テキスト、構造化 JSON、画像等）と、型付きの質問群（`questions`）を 1 リクエストで渡し、1 回のフォワードパスですべての質問に対する**較正済み確率（Calibrated Probabilities）・確信度（`confidence`）・選択結果・順序スコア**を同時に得る。
- **出力トークン実質ゼロと低レイテンシ**: 文章デコードを行わないため出力トークンが `0`（または構造オーバーヘッド `1`〜数トークン程度）であり、正規表現や JSON 再パース失敗が起きず、同クラスの生成エンドポイント比で約 5〜10 倍高速に応答する。
- **全プロバイダ共通の 3 基本質問プリミティブ**:
  1. **二値真偽判定（`noul` / `predicate`）**: 命題が真である確率（`0.0`〜`1.0`）を返す。
  2. **多肢単一選択（`choice`）**: 順序のない候補集合から最良の 1 つを選び、勝者キー・各候補の確率分布・確信度を返す。
  3. **順序尺度評価（`score`）**: 順序付きのルーブリック段階（`0 .. N-1`）に対する確率分布と確率加重平均スコア（$\sum_{i=0}^{N-1} i \cdot p_i$）・確信度を返す。

### 1.2 対象プロバイダとマルチモーダル範囲（音声入力を除外する技術根拠）
- **対象プロバイダ**: 新規プロバイダ ID（`typesafe` 等）は増設せず、現行 `LlmProviderId` の **7 プロバイダ**（`local-ollama`, `ollama-cloud`, `openrouter`, `openai`, `gemini`, `openai-compat`, `nous-portal`）を対象とする。
- **マルチモーダル対象範囲**: **テキスト（構造化 JSON 文字列を含む）＋静止画（`image/png`, `image/jpeg`, `image/webp`）のみ**を対象とし、**音声（Audio）は対象外**とする。
- **音声（Audio）を今回対象外とする技術事実（外部資料の事実 + ローカルで確認した事実）**:
  1. **フォーマット・尺の厳しい制約（外部資料の事実）**: Ollama 等で動作する軽量マルチモーダル Decision モデル `d1-omni`（Liquid AI 600M）の音声入力は WAV（`.wav`）形式前提かつ **最大 30 秒制限**（30 秒超は切り詰め、短尺はパディング）があり、また Ollama 標準の音声文字起こしパイプライン（`/v1/audio/transcriptions` 等）とは扱いが分離している。
  2. **`images` スロットとの同時指定排他（外部資料の事実）**: `d1-omni` では **1 リクエスト内で画像（`images`）と音声を同時に含めることができず排他**（テキスト＋画像、またはテキスト＋音声の二者択一）となる。
  3. **プロバイダ間の非対称性と現行メディア基盤の境界（外部資料の事実 + ローカル `E3` 事実）**: OpenAI `POST /v1/decisions`（`gpt-6-luna`）はテキスト・JSON・画像（`input_image`）対応で音声入力を持たず、束石の現行メディア基盤（`ImageAttachmentRef.allowedMimeTypes`, `PureDartImageSanitizer`, `FileMediaBlobStore`）も静止画 3 形式（PNG / JPEG / WebP）専用に検証・無劣化メタデータ除去が実装されているため、テキスト＋静止画に限定することで全対応プロバイダ横断の一貫した契約と安全境界を維持できる。

---

## 2. 既存 7 プロバイダ別 Decisions API 対応状況とワイヤー仕様詳細

### 2.1 全 7 プロバイダ横断マトリクス（外部資料の事実 + 判断・経験則）

| `LlmProviderId` | 対応状況 | エンドポイント | 認証ヘッダ（環境変数） | 入力フィールド & 画像 Wire 形式 | `questions` / `answers` 構造 | 二値型名 / 回答キー | 最大質問数 / req | Usage 主フィールド |
| --- | :---: | --- | --- | --- | --- | --- | :---: | --- |
| `local-ollama` | 対応<br>(`v0.35.0+`, `d3` は `v0.40.11+`) | `POST <root>/v1/systemone` | 不要 | `state` (`string \| object \| array`) + トップレベル `images: ["<raw_b64>"]` | **Map** (`questions` / `answers`) | `type: "noul"`<br>→ `noul: float` | `64` | `usage.{input_tokens, output_tokens}` |
| `ollama-cloud` | 対応<br>(`v0.40.5+`) | `POST https://ollama.com/v1/systemone` | `Authorization: Bearer` (`OLLAMA_API_KEY`, `OLLAMA_CLOUD_API_KEY`) | 同上（画像最大 4 枚・各 4 MiB・16 MP） | **Map** (`questions` / `answers`) | `type: "noul"`<br>→ `noul: float` | `64` | `usage.{input_tokens, output_tokens}` |
| `gemini` | 対応 | `POST https://generativelanguage.googleapis.com/v1beta/decisions` | **`x-goog-api-key`** (`GEMINI_API_KEY`, `GOOGLE_API_KEY`)<br>※`?key=` 禁止 | `input`: `string` または Parts 配列 `[{"text": ...}, {"inline_data": {"mime_type": ..., "data": "<raw_b64>"}}]` | **Map** (`questions` / `answers`) | `type: "noul"`<br>→ `noul: float`, `confidence: float` | `1,000` | `usage.total_input_tokens` または `usageMetadata.promptTokenCount` |
| `openai` | 対応 | `POST https://api.openai.com/v1/decisions` | `Authorization: Bearer` (`OPENAI_API_KEY`) | `input`: `string` または user message `content` 配列 (`input_text` + `input_image` Data URI, `"detail": "high"`) | **Array** (`questions[]` / `answers[]`, `name` 識別) | `type: "predicate"`<br>→ `probability: float` | `400` | `usage.{input_tokens, input_tokens_details.cached_tokens, output_tokens}` |
| `openrouter` | 対応 | `POST https://openrouter.ai/api/v1/decisions` | `Authorization: Bearer` (`OPENROUTER_API_KEY`) | `state`: `string \| object`、画像時は配列 `["<text>", {"type": "image_url", "image_url": {"url": "data:..."}}]` | **Map** (`questions` / `answers`) | `type: "noul"`<br>→ `noul` または `p_true` | モデル依存（安全値 `64`） | `usage.{prompt_tokens \| input_tokens, cost}` |
| `openai-compat` | 対応（2 方言切替） | `wireFormat`:<br>・`systemone`（既定）: `POST <base>/v1/systemone`<br>・`openai_decisions`: `POST <base>/v1/decisions` | `Authorization: Bearer`（任意・`apiKeyEnv` 指定可） | `systemone`: `state` + `images` 生 Base64 配列<br>`openai_decisions`: `input` + `input_image` Data URI | `systemone`: **Map**<br>`openai_decisions`: **Array** | 方言に従う（`noul` vs `predicate`） | `systemone`: `64`<br>`openai_decisions`: `400` | 両対応（`input_tokens ?? prompt_tokens`） |
| `nous-portal` | **未提供** | なし（`/v1/chat/completions`, `/v1/models` のみ） | — | — | — | — | — | 呼び出し前 Fail-Fast 拒否（`0` HTTP） |

---

### 2.2 `local-ollama` / `ollama-cloud` (`POST /v1/systemone`)

- **外部資料の事実（出典: Ollama `capabilities/decision`・`api/systemone`・`api.md`、確認日 `2026-12-26`）**:
  - **エンドポイント**:
    - Local: `POST http://localhost:11434/v1/systemone`
    - Cloud: `POST https://ollama.com/v1/systemone`（`Authorization: Bearer <OLLAMA_API_KEY>`）
    - ストリーミング・テキスト生成・ツール呼び出しパラメータは非対応であり、単一 JSON レスポンス（HTTP `200 OK`）を返す。
  - **必須ランタイム版**:
    - ローカル `/v1/systemone` 基本対応: Ollama `v0.35.0+`
    - 画像対応 Decision モデル（`clef` 等）: Ollama `v0.35.1+`
    - Ollama Cloud `/v1/systemone` 対応: Ollama `v0.40.5+`
    - **`d3`（Decision 3.0）モデルファミリ対応**: Ollama **`v0.40.11+`**
  - **代表モデルとモダリティ**:
    - **`d3:2b` / `d3:4b` / `d3:9b` / `d3:27b`**: vLLM Semantic Router 由来のマルチモーダル Decision 3.0 モデル群（テキスト・JSON・画像対応。`d3:2b` は約 2.6〜3.1 GB と軽量でローカル常駐向き）。
    - **`d1` / `d1-omni`**: Liquid AI 製 Decision モデル（`d1` は 3B でテキスト・JSON・画像、`d1-omni` は 600M でテキスト・画像対応［音声は排他のため対象外］）。
    - **`clef` / `clef-flash`**: Cloudflare 製オープンウェイト Decision モデル（27B / 9B、テキスト・JSON・画像対応）。
    - **`nimble` / `tev1`**: Bespoke Labs `nimble`、Together AI `tev1`（`tev1:0.8b`, `tev1:4b` 等、テキスト・JSON 対応）。
  - **リクエスト JSON スキーマとペイロード制約**:
    - `model` (`string`, 必須): モデル名（例: `"d3:4b"`, `"clef-flash"`, `"nimble"`）。
    - `state` (`string | object | array`, 必須): 評価対象のテキストまたは JSON データ。自動トランケーションは行われず、モデルのコンテキスト窓内に収まる必要がある。ローカル実行時は画像を除くテキスト＋質問スキーマ合計が **`64 KiB` 以内**、リクエストボディ全体が **`32 MiB` 以内**。
    - `images` (`array<string>`, 任意): **`data:` URI プレフィックスを含まない生 Base64 文字列配列**（PNG / JPEG / WebP 対応）。Ollama Cloud では **最大 4 枚・1 枚あたり最大 `4 MiB` かつ `16 MP` 以内**。
    - `questions` (`Map<String, Object>`, 必須、1 リクエスト最大 **`64` 問**):
      ```json
      {
        "model": "d3:4b",
        "state": "Checkout returned HTTP 500 since 09:00 UTC.",
        "images": ["<raw_base64_without_data_prefix>"],
        "questions": {
          "is_outage": {
            "type": "noul",
            "instructions": "Does this report indicate a production outage?",
            "criteria": {
              "true": "Service or endpoint is failing for users.",
              "false": "General question or feature request."
            }
          },
          "team": {
            "type": "choice",
            "instructions": "Which team should handle this ticket?",
            "criteria": {
              "billing": "Payments, invoices, and refunds",
              "sre": "Outages, HTTP 5xx errors, and infrastructure",
              "account": null
            }
          },
          "urgency": {
            "type": "score",
            "instructions": "Rate the operational urgency.",
            "criteria": ["Routine", "Soon", "Immediate"]
          }
        }
      }
      ```
      - **既知のモデル実装注意（Ollama Issue `#19949`）**: 一部の Decision モデル（`autotrust-*` 等）で `noul` の `criteria` 文言や `score` の補助文言がプロンプト展開時に無視される不具合報告があるため、判定条件の核心は省略せず必ず `instructions` 自体に明記する運用が安全である。
  - **レスポンス JSON スキーマ**:
    ```json
    {
      "model": "d3:4b",
      "answers": {
        "is_outage": {
          "type": "noul",
          "noul": 0.9805
        },
        "team": {
          "type": "choice",
          "choice": "sre",
          "probabilities": {
            "billing": 0.0125,
            "sre": 0.9781,
            "account": 0.0094
          },
          "confidence": 0.8906
        },
        "urgency": {
          "type": "score",
          "score": 1.8771,
          "legend": {
            "0": "Routine",
            "1": "Soon",
            "2": "Immediate"
          },
          "probabilities": {
            "0": 0.0216,
            "1": 0.0797,
            "2": 0.8987
          },
          "confidence": 0.6537
        }
      },
      "usage": {
        "input_tokens": 174,
        "output_tokens": 3
      }
    }
    ```
    - `noul` 回答は `noul`（真の確率 `0.0..1.0`）のみを持ち、専用の `confidence` フィールドは持たない。
    - `score` 回答の `score` は `0`-based インデックスの確率加重平均（範囲 `0.0 .. N-1`）であり、`legend` と `probabilities` のキーは文字列化された `0`-based インデックス（`"0"`, `"1"`, ...）となる。
  - **`/api/tags`・`/api/show` の `capabilities` 配列**:
    - Decision モデルは `"capabilities": ["decision"]` または `["decision", "vision"]` を返す（`2026-11-21` Ollama Cloud 実測でも `clef:27b` が `["decision", "vision"]` を返すことを確認済み：[llm_providers_extended.md](./llm_providers_extended.md) §5）。

- **ローカルで確認した事実（`2026-12-26` 実測 + 基準版 `41491cc` `E3` 照合）**:
  1. **ローカル CLI バージョン確認**: Windows 11 開発環境にて `ollama --version` を実行し、`client version is 0.40.26`（exit code `0`、サンドボックス内からのデーモン接続は未接続警告）を観測。`v0.35.0+` および `d3` 必須条件 `v0.40.11+` を満たしている。
  2. **`mise.toml` の `OLLAMA_HOST` `/v1` サフィックスと二重付与防止（`E3`）**:
     - リポジトリ直下の `mise.toml` には `OLLAMA_HOST = "http://192.168.0.5:11434/v1"` のように末尾 `/v1` 付き URL が定義されている。
     - 現行 `ProviderEndpointRegistry.normalizeOllamaRootUri`（`packages/agent_drivers/lib/src/llm/provider_endpoint_registry.dart`）は、`0.0.0.0` / `[::]` → `127.0.0.1` 正規化に加え、末尾の `/`、`/api/chat`、および **`/v1` を剥がした正規ルート URI** を返す。
     - したがって **`ProviderEndpointRegistry.normalizeOllamaEndpoint(rawBaseUrl, '/v1/systemone')`** を呼び出せば、`OLLAMA_HOST` が `http://192.168.0.5:11434` でも `http://192.168.0.5:11434/v1` でも `/v1/v1/systemone` 二重付与を起こさず `http://192.168.0.5:11434/v1/systemone` へ一意に正規化される（※`rawBaseUrl` に `/v1/systemone` まで書かれた場合も吸収するなら `/v1/systemone` サフィックス除去を `normalizeOllamaRootUri` に 1 分岐追加すると完全冪等になる）。
  3. **ローカル併用時の VRAM 同時常駐・`ProviderExecutionQueue` 単一スロット境界（`E3` + 判断・経験則）**:
     - `ProviderModelsConfig.defaultMaxConcurrentRequests(LlmProviderId.localOllama)` は **`1`**（`packages/agent_drivers/lib/src/llm/models_config.dart`）であり、`ProviderExecutionQueue` はプロバイダ ID 単位（`'local-ollama'`）でスロットを調停する。
     - **自己デッドロック回避条件**: ReAct ステップの `sys_llm_chat` はレスポンス受信完了時点で `ProviderQueueLease.release()` を終えてからツール（syscall）実行フェーズへ入るため、ツール実行中（Ring 1 サービスコマンド内）に `'local-ollama'` の lease を取得しても自己デッドロックは発生しない。ただし **`LlmHook`（`beforeLlmRequest` / `afterLlmResponse`）やストリーム保持中に同一プロバイダキューの lease を再帰取得してはならない**（`LlmChatSyscallExecutor` では `beforeLlmRequest` は lease 取得前、`afterLlmResponse` は lease 解放後に走る構造だが、将来の呼び出し経路でも lease ネスト禁止を不変条件とすること）。
     - **VRAM スラッシング回避（経験則）**: 同一ローカル GPU 上で 12B〜27B のメインチャットモデルと大型 Decision モデル（例: `d3:27b`, `clef:27b`）を交互に呼び出すと、VRAM 容量や `OLLAMA_MAX_LOADED_MODELS` 上限を超えて毎ステップモデルのアンロード／再ロード（数秒〜十数秒の遅延＋メインチャットモデルの KV キャッシュ消失）を招く。ローカル同一ホスト併用時は **`d3:2b` / `d3:4b` / `d1-omni` / `d1` 等の軽量モデル**を選ぶか、クラウドプロバイダ／別ホスト `openai-compat` を Decision モデルに割り当てる構成が適する。

---

### 2.3 `gemini` (`POST https://generativelanguage.googleapis.com/v1beta/decisions`)

- **外部資料の事実（出典: Google AI Studio `decisions-api.md`、確認日 `2026-12-26`）**:
  - **エンドポイント・認証**:
    - `POST https://generativelanguage.googleapis.com/v1beta/decisions`
    - 認証ヘッダ: **`x-goog-api-key: <GEMINI_API_KEY>`**（フォールバック `GOOGLE_API_KEY`）。
    - URL パスにモデル名を埋め込む `generateContent`（`/v1beta/models/{model}:generateContent`）とは異なり、**固定パス `/v1beta/decisions` に対してリクエスト JSON ボディの `"model"` フィールドでモデルを指定**する。
    - セキュリティ原則として URL クエリ `?key=...` の付与は禁止（[llm_providers_extended.md](./llm_providers_extended.md) §2.2 および現行 `ProviderEndpointRegistry._stripKeyQueryParam` と同一）。
  - **対応モデルと仕様差**:
    - **`gemini-decision-1`**: 最大入力 `262,144` トークン、出力トークン常に `0`。`noul` の確率値が `0.01..0.99` にクランプされる。
    - **`gemini-decision-2`**: 後継高速・高精度版。最大入力 `262,144` トークン、出力トークン常に `0`。`noul` が **`0.0..1.0` 全域**に拡張され、`score` で分布の広がりを反映した spread-aware `confidence` を返す。
    - 明示的 Context Caching（`cachedContents`）および Batch API は現時点で非対応。
  - **リクエスト JSON スキーマ**:
    - `model` (`string`, 必須): `"gemini-decision-2"` または `"gemini-decision-1"`（`models/` プレフィックスが付いている場合は剥がして送出可）。
    - `input` (`string | array<Part>`, 必須):
      - テキスト単体時は文字列 `"..."`、マルチモーダル（テキスト＋画像、または画像単体）時は Parts 配列を渡す。
      - Decisions API 公式 REST 例ではインライン画像を **`inline_data: { "mime_type": "image/png", "data": "<raw_b64>" }`**（`data:` プレフィックス無しの生 Base64、リクエスト全体インライン上限 20 MB）で指定する。
    - `questions` (`Map<String, Object>`, 必須、1 リクエスト最大 **`1,000` 問**):
      - `noul`: `{"type": "noul", "instructions": "...", "criteria"?: {"true_description": "...", "false_description": "..."}}`
      - `choice`: `{"type": "choice", "instructions": "...", "criteria": {"<optionId>": "<description_or_empty>", ...}}`（選択肢数 **`2..255`**）
      - `score`: `{"type": "score", "instructions": "...", "criteria": ["<lowest_level_desc>", ..., "<highest_level_desc>"]}`（順序配列、段階数 **`2..255`**）
      ```json
      {
        "model": "gemini-decision-2",
        "input": [
          { "text": "Inspect this product return photo and customer note." },
          {
            "inline_data": {
              "mime_type": "image/png",
              "data": "<raw_base64_without_data_prefix>"
            }
          }
        ],
        "questions": {
          "is_damaged": {
            "type": "noul",
            "instructions": "Does the photo show physical damage?",
            "criteria": {
              "true_description": "Cracks, dents, or broken parts are visible.",
              "false_description": "Item appears intact."
            }
          },
          "queue": {
            "type": "choice",
            "instructions": "Select the handling queue.",
            "criteria": {
              "replacements": "Damaged or defective physical goods.",
              "returns": "Undamaged preference returns."
            }
          },
          "clarity": {
            "type": "score",
            "instructions": "Rate the photo evidence clarity.",
            "criteria": ["Blurry / unusable", "Partially visible", "Clear evidence"]
          }
        }
      }
      ```
  - **レスポンス JSON スキーマ**:
    ```json
    {
      "model": "models/gemini-decision-2",
      "answers": {
        "is_damaged": {
          "type": "noul",
          "noul": 0.97,
          "confidence": 0.97
        },
        "queue": {
          "type": "choice",
          "choice": "replacements",
          "probabilities": {
            "replacements": 0.95,
            "returns": 0.05
          },
          "confidence": 0.95
        },
        "clarity": {
          "type": "score",
          "score": 1.82,
          "probabilities": {
            "0": 0.02,
            "1": 0.16,
            "2": 0.82
          },
          "legend": {
            "0": "Blurry / unusable",
            "1": "Partially visible",
            "2": "Clear evidence"
          },
          "confidence": 0.82
        }
      },
      "usage": {
        "total_input_tokens": 284,
        "total_output_tokens": 0,
        "total_tokens": 284,
        "input_tokens_by_modality": [
          { "modality": "text", "tokens": 26 },
          { "modality": "image", "tokens": 258 }
        ]
      }
    }
    ```
  - **Usage フィールドの両対応注意点（判断・経験則）**:
    - 公式 `decisions-api.md` の REST JSON レスポンスでは `"usage": {"total_input_tokens": ..., "total_output_tokens": 0, "total_tokens": ...}` が返却される一方、Gemini `v1beta` 共通構造／SDK・プロキシ投影では `"usageMetadata": {"promptTokenCount": ..., "candidatesTokenCount": 0, "totalTokenCount": ..., "cachedContentTokenCount"?: ...}` が用いられる。トークン会計漏れ（`0` 計上）を防ぐため、デコーダは **`usage.total_input_tokens` と `usageMetadata.promptTokenCount` の両方を受理**すること。

---

### 2.4 `openai` (`POST https://api.openai.com/v1/decisions`)

- **外部資料の事実（出典: OpenAI `guides/decisions.md`・`reference/resources/decisions/methods/create`、確認日 `2026-12-26`）**:
  - **エンドポイント・認証・対応モデル**:
    - `POST https://api.openai.com/v1/decisions`
    - `Authorization: Bearer <OPENAI_API_KEY>`
    - 対応モデル: **`gpt-6-luna`**（現時点で `/v1/decisions` エンドポイントが受理する唯一のモデル。なお `gpt-6-luna` 自体は汎用 Responses API `POST /v1/responses` でも利用可能な GPT-6 軽量ティアモデルだが、`/v1/decisions` 経由では文章生成を行わず最大約 10 倍高速・入力トークン課金主体で動作する）。
  - **リクエスト JSON スキーマ（他社と異なる Array 方式）**:
    - `model` (`string`, 必須): `"gpt-6-luna"`。
    - `input` (`string | array<Message>`, 必須):
      - テキストのみ時: 文字列 `"..."`。
      - 画像併用（または画像のみ）時: Responses API と同型のメッセージ配列。画像は `type: "input_image"` の **`image_url` 文字列**に Base64 Data URI（`data:image/png;base64,...` 等）を渡す（`/v1/decisions` では Files API の `file_id` は非対応）。
      - **重要（`detail: "high"` 明示）**: [llm_vision_multimodal.md](./llm_vision_multimodal.md) §2.1 のとおり、`gpt-6-*` 系では `detail` 省略（`"auto"`）が `"original"`（最大 30,000 パッチ無縮小）挙動になり高解像度画像でトークン急増または上限エラーを起こすため、**`"detail": "high"` を明示付与**する。テキスト空時は `input_text` パートを省略する。
    - `questions` (**`Array<Question>`**, 必須、**Map ではない**。1 リクエスト **`1..400` 問**、各要素の `name` はリクエスト内一意必須):
      - **`predicate`**（System One の `noul` に相当）: `{"type": "predicate", "name": "<id>", "instructions": "..."}`
      - **`choice`**: `{"type": "choice", "name": "<id>", "instructions": "...", "choices": [{"value": "<key>", "description": "..."}, ...]}`
      - **`score`**: `{"type": "score", "name": "<id>", "instructions": "...", "levels": [{"label": "<levelName>", "description": "..."}, ...]}`
      ```json
      {
        "model": "gpt-6-luna",
        "input": [
          {
            "role": "user",
            "content": [
              { "type": "input_text", "text": "Evaluate the attached UI screenshot." },
              {
                "type": "input_image",
                "image_url": "data:image/png;base64,<base64>",
                "detail": "high"
              }
            ]
          }
        ],
        "questions": [
          {
            "type": "predicate",
            "name": "has_error_banner",
            "instructions": "Is a red error banner visible in the UI?"
          },
          {
            "type": "choice",
            "name": "screen_type",
            "instructions": "Which screen is shown?",
            "choices": [
              { "value": "login", "description": "Sign-in or authentication form." },
              { "value": "dashboard", "description": "Main metrics or kanban board." }
            ]
          },
          {
            "type": "score",
            "name": "severity",
            "instructions": "Assess user-facing impact.",
            "levels": [
              { "label": "None", "description": "UI renders normally." },
              { "label": "Minor", "description": "Cosmetic layout glitch." },
              { "label": "Blocking", "description": "Core action cannot be completed." }
            ]
          }
        ]
      }
      ```
  - **レスポンス JSON スキーマ（`answers` Array & `probabilities` Array）**:
    ```json
    {
      "model": "gpt-6-luna",
      "answers": [
        {
          "type": "predicate",
          "name": "has_error_banner",
          "probability": 0.94
        },
        {
          "type": "choice",
          "name": "screen_type",
          "choice": "dashboard",
          "confidence": 0.91,
          "probabilities": [
            { "value": "login", "probability": 0.09 },
            { "value": "dashboard", "probability": 0.91 }
          ]
        },
        {
          "type": "score",
          "name": "severity",
          "score": 1.85,
          "confidence": 0.88,
          "probabilities": [
            { "value": 0, "label": "None", "probability": 0.03 },
            { "value": 1, "label": "Minor", "probability": 0.09 },
            { "value": 2, "label": "Blocking", "probability": 0.88 }
          ]
        }
      ],
      "usage": {
        "input_tokens": 812,
        "input_tokens_details": {
          "cached_tokens": 512,
          "cache_write_tokens": 0
        },
        "output_tokens": 0,
        "output_tokens_details": {
          "reasoning_tokens": 0
        },
        "total_tokens": 812
      }
    }
    ```
    - **重要差異 1**: `predicate` の確率キーは `noul` ではなく **`probability`** である。
    - **重要差異 2**: `choice` / `score` の **`probabilities` は Map ではなく Array**（`choice` は `{value, probability}`、`score` は `{value: <0-based int>, label, probability}`）として返却される（※一部ゲートウェイ変換層が Map を返すケースにも備え、正規化層は Array / Map 両対応で内部表現へ変換するのが堅牢）。
    - **重要差異 3（個別 `refusal`）**: 安全性ポリシー等で特定質問のみ評価不能な場合、HTTP エラーではなく `answers[]` の当該要素が `type: "refusal"` として返却されるため、要素単位の `refusal` 検出が必要である。

---

### 2.5 `openrouter` (`POST https://openrouter.ai/api/v1/decisions`)

- **外部資料の事実（出典: OpenRouter `decisions.md`・`decisions-schema.md`・`submit-a-decisions-request.md`、確認日 `2026-12-26`）**:
  - **エンドポイント・認証**:
    - `POST https://openrouter.ai/api/v1/decisions`
    - `Authorization: Bearer <OPENROUTER_API_KEY>`
  - **代表モデル**:
    - `liquid/d1.2`, `liquid/d1`, `liquid/d1-ultra`（Liquid AI、テキスト＋画像対応モデルを含む）
    - `typesafe/jev-1.13`, `typesafe/jev-1.14`, `typesafe/jev-1.16`（TypeSafe Jev 系）
    - `~google/gemini-decision-latest`（先頭 `~` 付きの OpenRouter 動的エイリアス。最新の Gemini Decision モデルへルーティングされる）
    - その他 Cloudflare Clef、OpenAI GPT-6 Luna Decisions 系等を統一エンドポイントで中継。
  - **リクエスト JSON スキーマ**:
    - `model` (`string`, 必須): `"liquid/d1.2"` 等。
    - `state`:
      - テキストのみ時: 文字列 `"..."` または JSON オブジェクト `{...}`。
      - **画像マルチモーダル時**: Chat Completions コンテンツと同形の配列形式を渡す（`image_url` は **`{ "url": "data:<mime>;base64,<b64>" }` オブジェクト**）。テキストが空の場合は空文字列要素を入れず `image_url` パートのみの配列とする。
        ```json
        {
          "model": "liquid/d1.2",
          "state": [
            "Listing: vintage red bicycle, light scratches on the frame",
            {
              "type": "image_url",
              "image_url": {
                "url": "data:image/png;base64,<base64>"
              }
            }
          ],
          "questions": {
            "matches_listing": {
              "type": "noul",
              "instructions": "Does the attached image show the listed item?"
            },
            "category": {
              "type": "choice",
              "instructions": "Select the product category.",
              "criteria": {
                "bikes": "Complete bicycles",
                "parts": "Replacement components"
              }
            },
            "wear": {
              "type": "score",
              "instructions": "Rate physical wear.",
              "criteria": ["Like new", "Light wear", "Heavy wear"]
            }
          }
        }
        ```
    - （参考）OpenRouter は `extract_text` / `extract_number` 等（回答キー `"value"`・`"p_null"`）や `"box"` も同一エンドポイントに統合しているが、これらは `image_url` の扱いや対応モデルが限定されるため、7 プロバイダ共通契約は `noul` / `choice` / `score` の 3 プリミティブを核とする。
  - **レスポンスの正規化差異と `usage`（重要）**:
    - **`noul` 回答キーの揺れ**: 公式ドキュメントおよびバックエンドプロバイダ間で、`answers.<key>` の真確率フィールドとして **`"noul": 0.95`** と **`"p_true": 0.985`**（および `"refusal": false`）の表記が混在している（なお `"value"` は `extract_*` 抽出型の戻り値キー）。デコーダは **`answer['noul'] ?? answer['p_true'] ?? answer['probability']`** の順で数値を抽出し、`answer['refusal'] == true` を拒否として扱うべきである。
    - **`score` の `probabilities` 型揺れ**: `{"0": 0.1, "1": 0.9}`（Map）と `[0.1, 0.9]`（`0`-based 数値配列）の双方が観測されるため、Map / List 両対応で正規化する。
    - **`usage` のキー揺れ**: Chat 互換の `{"prompt_tokens": 42, "completion_tokens": 1, "total_tokens": 43, "prompt_tokens_details": {"cached_tokens": 0}, "cost": 0.000012}` と、Decisions スキーマ表記の `{"input_tokens": 42, "output_tokens": 0, "input_tokens_details": {"cached_tokens": 0}, "cost": 0.000012}` の双方に対応するため、**`prompt_tokens ?? input_tokens`**・**`completion_tokens ?? output_tokens`** で読み取る。
  - **モデル一覧 API 上の扱い**:
    - 既定の `GET https://openrouter.ai/api/v1/models` はテキスト出力モデルのみを返し、Decision モデルは除外される（一覧取得には明示クエリ `GET /api/v1/models?output_modalities=decisions` が必要）。

---

### 2.6 `openai-compat` による TypeSafe Jev / Cloudflare Clef / vLLM / LiteLLM の吸収可否

利用者の明示質問「新規プロバイダ ID を増やさず既存の `openai-compat` で TypeSafe Jev / Cloudflare Clef / vLLM / LiteLLM をどこまで吸収できるか」に対する技術調査結論は以下のとおりである。

#### ① 結論：2 系統の `wireFormat` 切替のみで新規プロバイダ ID 追加なしに全系統を吸収可能
サードパーティおよびセルフホストの Decisions エコシステムは、乱立しているように見えて実は以下の **2 つの標準ワイヤー方言** に完全に収束している（外部資料の事実：TypeSafe `api-reference/system-one`、Cloudflare `workers-ai/models/clef`、vLLM `structured_decisions.html`、LiteLLM `docs/decisions`、確認日 `2026-12-26`）。

| `wireFormat` 設定値 | エンドポイント解決規則 | リクエスト / レスポンス仕様 | そのまま接続できる対象サービス・基盤 |
| --- | --- | --- | --- |
| **`"systemone"`**<br>（既定推奨） | `POST <normalizedBase>/v1/systemone`<br>（末尾が既に `/systemone` ならそのまま使用） | **System One Map 方式**（§2.2 Ollama `/v1/systemone` と同一コーデック）:<br>・入力: `model`, `state`, `images`（生 Base64 配列）<br>・質問: `questions` **Map** (`noul` / `choice` / `score`)<br>・応答: `answers` **Map** + `usage` | 1. **TypeSafe Jev 本家 API** (`https://api.typesafe.ai/v1/systemone`, `jev-latest` / `jev-1.16` 等, Bearer 認証)<br>2. **vLLM (`v0.32.0+`)** ネイティブ `/v1/systemone` (`d3`, `clef`, Qwen 系判定モデル等)<br>3. **Cloudflare Clef 互換ゲートウェイ / Self-hosted Clef** (`/v1/systemone` 公開時)<br>4. **LiteLLM Proxy** (`/v1/systemone` パススルー／変換ルート) |
| **`"openai_decisions"`**<br>（選択指定） | `POST <normalizedBase>/v1/decisions`<br>（末尾が既に `/decisions` ならそのまま使用） | **OpenAI Decisions Array 方式**（§2.4 OpenAI `/v1/decisions` と同一コーデック）:<br>・入力: `model`, `input` (`input_text` + `input_image` Data URI)<br>・質問: `questions` **Array** (`predicate` / `choice` / `score`)<br>・応答: `answers` **Array** + `usage` | 1. **LiteLLM Proxy** (`/v1/decisions` 統一ルート：背後の OpenAI / TypeSafe Jev / Cloudflare Clef / `hosted_vllm` 等へ自動変換＆コスト集計)<br>2. **vLLM / 社内 AI ゲートウェイ** で OpenAI `/v1/decisions` 互換スキーマを公開する環境 |

- **実装上の利点（判断・経験則）**: `"systemone"` は `OllamaDriver` 用コーデックを、`"openai_decisions"` は `OpenAiDriver` 用コーデックを **100% そのまま共有**できるため、`openai-compat` のために第 3 の独自ワイヤーパーサを実装する必要がない。
- **Cloudflare Workers AI ネイティブ REST 直叩き時の補足制約（外部資料の事実）**:
  - Cloudflare Clef モデル自体は Jev / System One リクエストスキーマ互換（＋`images` 拡張）で設計されているが、Workers AI の個別モデル実行 URL（`https://api.cloudflare.com/client/v4/accounts/<ACCOUNT_ID>/ai/run/@cf/cloudflare/clef-flash`）を直接叩く場合のみ、URL 末尾が `/v1/systemone` ではなくモデルパスになり、かつ Cloudflare 標準封筒 `{"result": { ... }, "success": true}` でラップされる場合がある。したがって Cloudflare Clef を利用する場合は **Ollama（`local-ollama` / `ollama-cloud` の `clef` / `clef-flash`）・vLLM・OpenRouter・LiteLLM Proxy 経由**（いずれも標準 `/v1/systemone` または `/v1/decisions` 応答）を第一推奨とし、もしネイティブ URL 直指定も許す場合は応答トップレベルが `answers` を持たず `result.answers` を持つ場合の 1 段アンラップを設ければ吸収できる。

#### ② チャット用 `openai-compat`（`llama-server` 等）との併用条件とセキュリティ境界
- **なぜ専用 `baseUrl` 分離が必須か（ローカル `E3` 事実）**:
  - 現行 `LocalOpenAiCompatDriver` および `_OpenAiCompatStrategy` は、環境変数 `OPENAI_COMPAT_BASE_URL` または `.agent_os/models.json` の `providers.openai-compat.baseUrl` を単一の接続先として参照する。
  - 利用者がチャット用に `llama.cpp`（`llama-server`）や Strata を `OPENAI_COMPAT_BASE_URL`（例: `http://192.168.0.5:11838/v1`）に設定している場合、`llama-server` は `/v1/systemone` も `/v1/decisions` も持たないため HTTP 404/501 で失敗する。逆に `providers.openai-compat.baseUrl` を `https://api.typesafe.ai/v1` に書き換えると、チャット側の `openai-compat` と起動時の `ModelCatalogService`（`GET /v1/models`）が破綻する。
- **`models.json` Decision 設定側で満たすべき 4 つの条件と制約（判断・経験則 + `E3` 境界照合）**:
  1. **Decision 専用 `baseUrl` オーバーライド**:
     - `.agent_os/models.json` の Decision 設定ブロック内で任意の専用 `baseUrl`（例: `"https://api.typesafe.ai/v1"` や `"http://192.168.0.5:8000/v1"`）を指定可能とし、未指定時のみ `providers.<id>.baseUrl` → プロバイダ標準環境変数（`OPENAI_COMPAT_BASE_URL` 等）へフォールバックさせる。
     - URL 正規化では `/v1` の二重付与（`/v1/v1/systemone` 等）を防止する。
  2. **API キーは「環境変数名参照（`apiKeyEnv`）」のみ許可し、秘密値の JSON 直書きを禁止**:
     - `.agent_os/models.json` に生の API キー文字列（`apiKey`）を持たせてはならない。代わりに参照する環境変数名（例: `"apiKeyEnv": "TYPESAFE_API_KEY"`、未指定時はプロバイダ既定の `OPENAI_COMPAT_API_KEY`、ローカル vLLM 等はキー未設定での無認証送信も許容）を指定させ、`LlmEnvLoader` から解決する。
     - 解決した秘密値は `ProviderEndpointRegistry.resolveApiKey`（`provider_endpoint_registry.dart`）と同様に、**通信前に必ず `SecretRedactor.registerSecret` へ登録**し、非 2xx エラー本文・タイムアウト例外・監査ログへの漏洩を防ぐ。
  3. **ツール引数からの URL / 認証先上書き禁止と SSRF 防止境界**:
     - `.agent_os/models.json` は `VfsPathNormalizer.protectedSegments`（`'.agent_os'`）により Ring 2 / Ring 3 エージェントから完全に不可視・書込不能（`EACCES: PROTECTED_INTERNAL_PATH`）である。**エージェントが呼び出すツール引数には `baseUrl` や `apiKeyEnv` を一切公開せず**、人間が管理する `.agent_os/models.json` からのみ解決することで、プロンプトインジェクションによる認証ヘッダ窃取や任意ホスト SSRF を根絶する。
     - 加えて `models.json` の `baseUrl` に対しても、`McpHttpSsrfPolicy` / `IpAddressGuard`（`packages/agent_drivers/lib/src/common/ip_address_guard.dart`, `mcp_http_ssrf_policy.dart`）と同様に、① スキームは `http` / `https` のみ、② URL `userInfo` 埋め込み拒否、③ クラウドメタデータ・リンクローカル（`169.254.0.0/16`, `fe80::/10`）・未指定（`0.0.0.0/8`, `::`）・マルチキャスト宛て（`IpAddressGuard.isAlwaysBlockedMetadataOrReservedAddress`）の無条件拒否を適用する。
  4. **実行キューバケット分離の考慮**:
     - チャット用 `openai-compat`（ローカル `llama-server`、既定同時実行 `1`）と Decision 用 `openai-compat`（例: クラウド `https://api.typesafe.ai/v1`）でホストが異なる場合や、逆に同一ローカル GPU を共有する場合があるため、`ProviderExecutionQueue` 上のバケット共有／分離（または `maxConcurrentRequests`）を設計時に明示すること。

---

### 2.7 `nous-portal`（未提供の事実と Fail-Fast 拒否方針）

- **外部資料の事実（出典: Nous Portal `https://portal.nousresearch.com/api/openapi`、確認日 `2026-12-26`）**:
  - Nous Research Inference API（`https://inference-api.nousresearch.com/v1`）は OpenAI Chat Completions 互換エンドポイント（`POST /v1/chat/completions`, `GET /v1/models`）のみを提供しており、`POST /v1/decisions`・`POST /v1/systemone` のいずれも提供していない。
- **判断・経験則（Fail-Fast 拒否方針）**:
  - Decision モデルとして `nous-portal/<model>` が指定された場合、外部への HTTP リクエストを一切送信せず（`0` HTTP）、ドライバ解決段階で即座に構造化エラー（例: `EINVAL` または `EPROVIDER: DECISIONS_NOT_SUPPORTED`, `recoverable: false`）を返して Fail-Fast 拒否する。
  - `POST /v1/chat/completions` のプロンプト生成で擬似エミュレーションする暗黙フォールバックは、出力トークン課金発生・非較正確率・10 倍規模の遅延を招き Decisions API の設計前提を壊すため行わない。

---

## 3. 現行 `agent_drivers` / `agent_kernel` との干渉・再利用境界（ローカル `E3` 照合）

基準ソース版 Git HEAD `41491ccb16167c4d6752b54142f1d7b09581ca21` の実コードと照合した結果を以下に整理する。

### 3.1 チャット用モデルカタログへの混入有無と `models.json` 設定分離の根拠

#### ① 現行 `LlmProviderStrategy` / `ModelFamilyCatalog` における自動取得時の混入状況（ローカル `E3` 事実）

| プロバイダ | 現行カタログパーサ箇所 | Decision 専用モデルのチャット一覧への混入有無とコード上の根拠 |
| --- | --- | --- |
| `local-ollama`<br>`ollama-cloud` | `_OllamaBaseStrategy.parseCatalogResponse`<br>(`llm_provider_strategy.dart`) | **混入しない**。`capabilities` リストに `'completion'` を含まないモデルを `continue` で除外しているため、`["decision"]` / `["decision", "vision"]` のみのモデル（`d3`, `d1`, `clef`, `nimble`, `tev1` 等）は自動除外される。 |
| `openrouter` | `_OpenRouterStrategy.parseCatalogResponse`<br>(`llm_provider_strategy.dart`) | **混入しない**。既定の `GET /api/v1/models` 自体が `output_modalities=decisions` を返さない上、コード側でも `!modalities.contains('text')` を除外している。（なお `ModelIdentifier.parse` は最初の `/` で分割するため、`openrouter/~google/gemini-decision-latest` も `modelName: "~google/gemini-decision-latest"` として改修なしで正常パース可能：`llm_driver.dart`）。 |
| `gemini` | `_GeminiStrategy.parseCatalogResponse`<br>(`llm_provider_strategy.dart`) | **混入しない**。`supportedGenerationMethods` に `'generateContent'` を含むモデルのみを通過させるため、`gemini-decision-1` / `gemini-decision-2` は自動除外される。 |
| `openai` | `_OpenAiStrategy.parseCatalogResponse` & `ModelFamilyCatalog.isExcludedNonChatOpenAiFamily`<br>(`model_family_catalog.dart`) | **`gpt-6-luna` が通過する**。`_openAiExcludedPrefixes`（`whisper-`, `tts-`, `dall-e-`, `text-embedding-`, `gpt-image-`, `gpt-audio`, `gpt-live-` 等）および `_openAiExcludedSubstrings`（`-tts`, `-realtime`, `-transcribe`）のどれにも `gpt-6-luna` は一致せず、かつ `_openAiReasoningModelPattern`（`^gpt-[5-9]`）に一致する。※なお §2.4 のとおり `gpt-6-luna` は `/v1/responses` でも対話可能な兼務モデルであるためチャット一覧に残ること自体は破綻しないが、今後 OpenAI が Decision 専用モデル（例: `*-decision*`）を `GET /v1/models` に追加した場合は capability 列が無いため混入しうる。 |
| `openai-compat` | `_OpenAiCompatStrategy.parseCatalogResponse`<br>(`llm_provider_strategy.dart`) | **混入しうる**。`isExcludedEmbeddingOrRerankFamily`（`embed` / `rerank` 部分一致）のみを除外しているため、同一 vLLM / LiteLLM の `GET /v1/models` に `d3`, `clef`, `jev` 等の Decision 専用モデルが公開されているとチャットモデル一覧へ混入する。 |

#### ② `models.json` の `providers.<id>.models` 手動リストと Decision 設定を必ず分離すべき 3 つの理由（ローカル `E3` 事実）
1. **チャット UI への強制露出汚染**: `ModelCatalogService.resolveOptions`（`packages/agent_drivers/lib/src/llm/model_catalog_service.dart`）は、`providers.<id>.models` に列挙されたモデルを **`capabilities` や `supportedGenerationMethods` を一切検査せず `isManual: true` のチャット用モデルとして先頭に無条件追加**する。もし Decision 専用モデル（`d3:4b`, `gemini-decision-2`, `liquid/d1.2` 等）を `providers.<id>.models` に登録させると、ACP `configOptions` のチャットモデル選択肢に非チャットモデルが並び、選択時に `sys_llm_chat` が HTTP 400 で失敗する。
2. **`autoFetch: false` 時の `ModelPolicy.validateModel` 拒否**: `ModelPolicy.validateModel`（`packages/agent_drivers/lib/src/llm/models_config.dart`）は、`autoFetch: false` のプロバイダに対して `providers.<id>.models.contains(model.modelName)` を強制する。Decision モデルの許可判定を `ModelPolicy.validateModel` と共用してしまうと、上記 1 と矛盾する。したがって Decision 機能は `.agent_os/models.json` 内に独立した設定セクション（例: トップレベル `"decision": { ... }`）を持ち、チャット用 `providers.<id>.models` とは独立に解決・検証すべきである。
3. **未使用時ゼロオーバーヘッド契約との整合**: `.agent_os/models.json` で Decision モデルが未設定（省略または無効）のときは、Ring 1 `SystemService.contributeToSession` が **`ServiceSessionContribution.empty`**（`packages/agent_runtime/lib/src/services/system_service.dart`）を返し、Segment 0 トークン増分 `0 tok`・追加 HTTP `0` 回を保証できる。

---

### 3.2 画像入力・VFS / `io_spill` 読取の再利用境界と Vision 対応可否判定（ローカル `E3` 照合）

#### ① 入力ソース別の既存コンポーネント再利用と必須セキュリティ境界

| 入力ソース種別 | 再利用する既存実装 (`agent_drivers` / `agent_kernel`) | 必須の検証・サニタイズ境界（`E3` 照合結果） |
| --- | --- | --- |
| **セッション添付済み `mediaId`**<br>(`img_<16hex>`) | `FileMediaBlobStore.readBlob`<br>(`file_media_blob_store.dart`)<br>+ `MemPageinMediaHandler` の履歴所属検査パターン (`mem_pagein_media_handler.dart`) | 1. `pcb.profile == ProcessProfileId.webResearcher` は `EPERM: MEDIA_ACCESS_DENIED` で拒否。<br>2. **他セッション横断参照防止**: `FileMediaBlobStore` を引く前に、必ず呼び出し元 `pcb.memory.historySegment.turns`（または自セッション `dirtySwapBackend`）内に当該 `mediaId` の `ImageAttachmentRef` が存在することを検証する。<br>3. 保存時に `InlineImageIngestor` → `PureDartImageSanitizer.validateAndStrip` 通過済みのため再ストリップ不要。 |
| **VFS 画像ファイルパス**<br>(`/workspace/...`, `/skills/...`) | `VfsNamespace.resolveVirtualPath` (`vfs_namespace.dart`)<br>+ `FsSearchOps.checkSkillsReadAccess` (`fs_search_ops.dart`)<br>+ **`PureDartImageSanitizer.validateAndStrip`** (`pure_dart_image_sanitizer.dart`) | 1. `callerPcb.vfs.resolveVirtualPath(path, allowRoot: false, checkProtected: true, checkSymlinks: true)` で解決し、保護パス（`.jj`, `.git`, `.agent_os`, `.env*`）・ペルソナ `deniedSubpaths`・シンボリックリンク脱出を Fail-Closed で遮断する。<br>2. 読取前に `FileStat.size` 上限検査（単一画像 `<= 5 MiB`、1 リクエスト合計 `<= 12 MiB`；なお `ollama-cloud` 送信時は Cloud 側上限 **`4 MiB`/枚** に注意）を行う。<br>3. VFS 上の生画像は未検証かつ GPS 等の EXIF/XMP/tEXt を含みうるため、**外部 API 送信前に必ずオンメモリで `PureDartImageSanitizer.validateAndStrip`（マジックバイト判定・寸法 `1..4096` px / `<= 16 MP` / アスペクト比 `<= 20:1`・APNG/アニメ WebP 拒否・無劣化メタデータ除去）を通す**（`FileMediaBlobStore` への永続保存は不要）。 |
| **VFS テキスト / `io_spill` パス**<br>(`/workspace/.agent_os/io_spill/...`) | `FilePayloadSpillBackend` 命名規約 (`file_payload_spill_backend.dart`)<br>+ `Utf8TextGuard` (`utf8_text_guard.dart`) | **【重要 `E3` 発見】** `FilePayloadSpillBackend` は切り詰めペイロードを `/workspace/.agent_os/io_spill/<safeSessionId>/<seq>_<syscall>[_<field>].txt` に保存するが、`.agent_os` は `VfsPathNormalizer.protectedSegments` に含まれるため、通常の `resolveVirtualPath(..., checkProtected: true)` では **`EACCES: PROTECTED_INTERNAL_PATH` で弾かれる**。<br>Ring 0（`packages/agent_kernel/`）変更 0 行を維持したまま `io_spill` 評価を許可する場合、汎用 VFS 読取の `checkProtected` を外してはならず（`.agent_os/.env` や他セッションログ漏洩防止）、**正規化後パスが `/workspace/.agent_os/io_spill/<callerSafeSessionId>/<singleFileName>.txt` に厳密一致し、かつシンボリックリンクを含まない場合のみ**自セッション専用リーダーで読み取ること。 |

#### ② モデル別 Vision 対応可否判定の再利用と補足点（ローカル `E3` 事実）
- **`local-ollama` / `ollama-cloud`**: `OllamaMetadataClient.resolveVisionCapability`（`ollama_metadata_client.dart`：`/api/show` の 10 分 positive キャッシュ `showPayload['capabilities']` を `thinkingNegativeUntilUtc` 非参照で読む実装）をそのまま再利用できる。さらに同一 `showPayload['capabilities']` に `"decision"` が含まれるかも追加 HTTP `0` 回で同時確認でき、チャット専用モデル（`gemma4` 等）を誤って `/v1/systemone` に指定した際の設定ミスを事前に明瞭なエラーで検出できる。
- **`gemini`**: 現行 `ModelFamilyCatalog.lookupStaticVisionCapability`（`model_family_catalog.dart`）は `gemini-1.5-` / `gemini-2.` / `gemini-3` / `gemini-4` プレフィックスのみ `true` を返すため、**`gemini-decision-1` / `gemini-decision-2` に対しては現状 `null`（`VisionCapability.unknown`）になる**。両モデルとも公式にマルチモーダル（画像対応）であるため、`gemini-decision-` を静的 Vision `true` 判定に含めるのが適切である。
- **`openai`**: `gpt-6-luna` は `lower.startsWith('gpt-6')` により現行実装のまま `true`（`VisionCapability.supported`）と判定される。
- **`openrouter` / `openai-compat`**: チャット用 `ModelCatalogService` キャッシュには Decision 専用モデルが含まれないため `VisionCapability.unknown` となる。現行 `LlmHttpTransport.mapHttpError(..., hasImageInput: true, preflightVisionCapability: VisionCapability.unknown)`（`llm_http_transport.dart`）を再利用すれば、画像非対応 Decision モデル（例: `nimble`, `tev1` 等）への画像送信時の HTTP `400` / `422` / `500` を自動的に **`EPROVIDER: VISION_NOT_SUPPORTED`（`recoverable: false`、リトライ 0 回）** へ正規化できる。

---

### 3.3 `QuotaConsumption.recordUsage` マッピングと最大質問数チャンク分割境界

#### ① 各社 Usage → `QuotaConsumption.recordUsage` マッピング規則（ローカル `E3` 照合）
`QuotaConsumption.recordUsage({int tokens, int uncachedPromptTokens, int costMicroUsd})`（`packages/agent_kernel/lib/src/quota.dart`）に対する各プロバイダの正規化式は以下のとおりである。

| プロバイダ | `promptTokens` (`P`) | `completionTokens` (`C`) | `cachedTokens` (`H`) | `recordUsage` 引数 (`tokens`, `uncachedPromptTokens`, `costMicroUsd`) |
| --- | --- | --- | --- | --- |
| `local-ollama`<br>`ollama-cloud` | `usage.input_tokens ?? 0` | `usage.output_tokens ?? 0` | `usage.cached_tokens ?? 0` | `tokens: P + C`<br>`uncachedPromptTokens: max(0, P - max(0, H))`<br>`costMicroUsd: 0` |
| `gemini` | `usage.total_input_tokens ?? usageMetadata.promptTokenCount ?? 0` | `usage.total_output_tokens ?? usageMetadata.candidatesTokenCount ?? 0` (`0`) | `usageMetadata.cachedContentTokenCount ?? 0` | `tokens: usage.total_tokens ?? usageMetadata.totalTokenCount ?? (P + C)`<br>`uncachedPromptTokens: max(0, P - max(0, H))`<br>`costMicroUsd: 0` |
| `openai` | `usage.input_tokens ?? 0` | `usage.output_tokens ?? 0` (`0`) | `usage.input_tokens_details?.cached_tokens ?? 0` | `tokens: usage.total_tokens ?? (P + C)`<br>`uncachedPromptTokens: max(0, P - max(0, H))`<br>`costMicroUsd: 0` |
| `openrouter` | `usage.prompt_tokens ?? usage.input_tokens ?? 0` | `usage.completion_tokens ?? usage.output_tokens ?? 0` | `(usage.prompt_tokens_details ?? usage.input_tokens_details)?.cached_tokens ?? 0` | `tokens: usage.total_tokens ?? (P + C)`<br>`uncachedPromptTokens: max(0, P - max(0, H))`<br>`costMicroUsd: usage.cost != null ? (usage.cost * 1000000).round() : 0` |
| `openai-compat` | `usage.input_tokens ?? usage.prompt_tokens ?? 0` | `usage.output_tokens ?? usage.completion_tokens ?? 0` | `(usage.input_tokens_details ?? usage.prompt_tokens_details)?.cached_tokens ?? 0` | `tokens: usage.total_tokens ?? (P + C)`<br>`uncachedPromptTokens: max(0, P - max(0, H))`<br>`costMicroUsd: usage.cost != null ? (usage.cost * 1000000).round() : 0` |

> **【重要禁止事項（`E3` 照合）】メインチャットのトークンアンカーを絶対に更新しないこと**:
> `LlmChatSyscallExecutor._recordUsageAndAnchor`（`llm_chat_syscall_executor.dart`）は `pcb.quotaUsage.recordUsage(...)` の直後に `pcb.memory.recordActualPromptTokensAnchor(...)` を呼んでいるが、**Decisions API 呼び出しはメイン会話履歴（Segment 0/1/2）とは完全に独立した無汚染リクエストであるため、`pcb.quotaUsage.recordUsage(...)` のみを呼び、`pcb.memory.recordActualPromptTokensAnchor(...)` は絶対に呼んではならない**（呼ぶとメインセッションの `ContextPager` トークン推定アンカーが Decision 入力長で上書き破壊される）。

#### ② 1 リクエスト最大質問数超過時のチャンク分割境界（判断・経験則）
- **プロバイダ別 1 リクエスト質問数上限 `M`**:
  - `local-ollama` / `ollama-cloud` / `openai-compat (systemone)`: **`M = 64`**
  - `openrouter`: バックエンドモデル依存のため安全既定値 **`M = 64`**
  - `openai` / `openai-compat (openai_decisions)`: **`M = 400`**
  - `gemini`: **`M = 1,000`**
- **チャンク分割時の 4 つの必須境界規律**:
  1. **決定論的分割と結合**: 同一の共有 `state` / `input` に対する質問数 `Q` が `M` を超える場合、質問は互いに独立評価される仕様であるため、キー／定義順に `M` 問ずつの `ceil(Q / M)` チャンクへ分割して順次（またはプロバイダ同時実行枠内で）実行し、`answers` を統合できる。
  2. **Queue Lease は 1 HTTP チャンクごとに取得・解放**: 複数チャンク全体を 1 つの `ProviderQueueLease` で占有し続けると、`local-ollama` 等の単一スロットで `ExecutionPriority.high` の対話チャットを長時間ブロックする。必ず **1 HTTP リクエスト単位で `ProviderExecutionQueue.acquire` / `finally { lease.release(); }` を完結**させ、チャンク間で `cancelToken.isCancelled` とクオータ残量（`pcb.quotaUsage.checkBeforeSyscall(pcb.quota)`）を再検査する。
  3. **途中失敗時の Usage 累積計上（アンチ・クオータ回避）**: チャンクごとに共有 `state` / `input`（画像含む）が再送されるため、チャンク 1 が成功しチャンク 2 が失敗またはキャンセルされた場合でも、**完了済みチャンクで実際に消費したトークン・コストは必ず `finally` で `pcb.quotaUsage.recordUsage` に計上**する。また画像入力を伴うリクエストでの過剰なチャンク再送コストを防ぐため、サービス側の 1 コールあたり総質問数上限（例: 64〜256 問）を設ける設計が推奨される。
  4. **部分失敗の Fail-Closed 返却**: いずれかのチャンクが失敗した場合、一部質問が欠けた不完全な `answers` を成功応答として返さず、構造化エラーとして返す。

---

## 4. 未確認事項と再確認条件

- **未確認事項（ネットワーク隔離サンドボックス制約による未実測）**:
  1. **実機 HTTP ライブ疎通（`E2`）**: 本調査時のターミナル環境は外部ネットワークおよび LAN（`192.168.0.5:11434` 等）への通信が遮断された隔離サンドボックスであるため、各社 Decisions エンドポイント（Ollama `/v1/systemone`, Gemini `/v1beta/decisions`, OpenAI `/v1/decisions`, OpenRouter `/api/v1/decisions`, TypeSafe `/v1/systemone`）への実 HTTP リクエスト送信は未実施である。
  2. **実機レスポンス細部の揺れ**:
     - Gemini `POST /v1beta/decisions` 実機応答における `usage`（`total_input_tokens`）と `usageMetadata`（`promptTokenCount`）の返却有無、および `inline_data` vs `inlineData`（camelCase）の受理挙動差。
     - OpenRouter `POST /api/v1/decisions` におけるモデル別（`liquid/d1.2` vs `typesafe/jev-*` vs `~google/gemini-decision-latest`）の `noul` vs `p_true` および `score.probabilities`（Map vs List）の実返却形。
     - ローカル Ollama `0.40.26` 実機での `d3:2b` / `d3:4b` 画像入力時の VRAM 消費量と実レイテンシ。
- **設計・実装でのリスク緩和条件**:
  - 上記 2 のスキーマ揺れに対しては、§2.3・§2.4・§2.5・§3.3 に記載した **両対応デコーダ（`usage` / `usageMetadata` 両対応、`noul` / `p_true` / `probability` 両対応、`probabilities` Map / Array 両対応）** を決定論的単体テスト（モック HTTP `E1`）で網羅することで、実機差異によるパース失敗リスクを事前に排除できる。
- **再確認トリガー**:
  - ネットワーク接続が許可された実機環境での `E2` スモーク確認実施時、または各プロバイダの Decisions API バージョン更新時。
