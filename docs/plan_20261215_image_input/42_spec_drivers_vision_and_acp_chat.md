# 42_spec_drivers_vision_and_acp_chat.md — 詳細仕様③：全 7 LLM ドライバ画像 Wire 投影・2 段構え Vision Capability 判定・ACP `session/prompt` ＆グループチャット画像対応・Pure-Wire／AOT 維持（`[D-1705]`, `[D-1712]`, `[D-1706]`, `[D-1713]`, `[D-1707]`）

- **親設計書**: [40_specification.md](./40_specification.md)
- **対象要求 ID**: `REQ-06`, `REQ-07`, `REQ-08`, `REQ-09`（技術引き継ぎ事項 `A-01`, `A-06`, `A-08`）
- **参照チートシート**: [docs/cheatsheet/llm_vision_multimodal.md](../cheatsheet/llm_vision_multimodal.md) §1〜§4, §6
- **主対象パッケージ**: `packages/agent_kernel`, `packages/agent_drivers`, `packages/agent_runtime`, `packages/agent_acp`

---

## 1. 送信直前インメモリ Blob 解決と全 7 LLM プロバイダ Wire 投影

D-1705: `LlmChatSyscallExecutor` 送信直前インメモリ Blob 解決と全 7 LLM プロバイダ Wire 投影（最小変更原則・`OpenAiDriver` `"detail": "high"`・空 text 省略・Gemini `cachedContent` 併用・Ollama 生 base64）

- **対応 REQ**: `REQ-06`（`A-01`, `A-08`、[docs/cheatsheet/llm_vision_multimodal.md](../cheatsheet/llm_vision_multimodal.md) §1, §2, §6.2 #1）
- **変更対象ファイル**:
  - `packages/agent_kernel/lib/src/llm_driver.dart`（`LlmChatRequest.resolvedImages`, `preflightVisionCapability`, `hasImageInput`, `requireImageBytes`）
  - `packages/agent_drivers/lib/src/llm/llm_chat_syscall_executor.dart`（送信直前 `MediaBlobStore.readBlob` 解決）
  - `packages/agent_drivers/lib/src/llm/openai_driver.dart`（Responses API `input_image` + `"detail": "high"`）
  - `packages/agent_drivers/lib/src/llm/open_ai_compat_driver.dart`（`openrouter`, `nous-portal`, `openai-compat` 共通 `image_url` + 空 text パート省略）
  - `packages/agent_drivers/lib/src/llm/gemini_driver.dart`（`v1beta` `inlineData` + 空 text パート省略 + `cachedContent` 併用）
  - `packages/agent_drivers/lib/src/llm/ollama_driver.dart`（`local-ollama`, `ollama-cloud` 共通 `/api/chat` 生 base64 `images`）

### 1.1 `LlmChatRequest` 拡張と `LlmChatSyscallExecutor` 送信直前解決

1. **`LlmChatRequest`（Ring 0 `llm_driver.dart`）**:
   ```dart
   class LlmChatRequest {
     LlmChatRequest({
       required this.sessionId,
       required this.sessionUuid,
       required this.model,
       required this.prompt,
       this.turnIndex = 0,
       this.temperature,
       this.maxTokens,
       this.stream = true,
       this.reasoningEffort,
       Map<String, Uint8List> resolvedImages = const <String, Uint8List>{},
       this.preflightVisionCapability = VisionCapability.unknown,
     }) : resolvedImages = Map<String, Uint8List>.unmodifiable(resolvedImages);

     // ... existing fields ...
     final Map<String, Uint8List> resolvedImages;
     final VisionCapability preflightVisionCapability;

     bool get hasImageInput =>
         resolvedImages.isNotEmpty ||
         prompt.messages.any((m) => m.images.isNotEmpty);

     Uint8List requireImageBytes(ImageAttachmentRef ref) {
       final bytes = resolvedImages[ref.mediaId];
       if (bytes == null) {
         throw LlmDriverException(
           SyscallError(
             code: SyscallErrorCode.enoent,
             reason: 'MEDIA_BLOB_NOT_FOUND',
             message:
                 'Image blob bytes for "${ref.mediaId}" were not resolved prior to request encoding.',
             recoverable: false,
           ),
         );
       }
       return bytes;
     }
   }
   ```
   - `buildRequestBody` を全 7 ドライバで **純同期（`Map<String, dynamic> buildRequestBody(...)`）のまま 100% 維持** する。
2. **`LlmChatSyscallExecutor` でのインメモリ解決と状態失効（Blob 欠損）時ハンドリング**:
   - `LlmChatSyscallExecutor` に `MediaBlobStore? mediaBlobStore` と `String Function()? contextIdProvider` を注入する。
   - `_runBeforeLlmHooks` 通過後の `projected.messages` から `msg.images` を収集する。
   - `projectedImages` が空なら `resolvedImages = const {}` として `MediaBlobStore` を一切呼ばない。
   - `projectedImages` が非空の場合：
     - `execContext.pcb.profile == ProcessProfileId.webResearcher` なら `EPERM: MEDIA_ACCESS_DENIED`（`recoverable: false`）で即拒否する。
     - `mediaBlobStore == null` なら `EIO: MEDIA_BLOB_STORE_UNAVAILABLE`（`recoverable: false`）で即拒否する。
     - `contextId = contextIdProvider?.call() ?? 'session:${execContext.context.sessionId}'` に対し、各ユニーク `ref` を `await mediaBlobStore!.readBlob(contextId: contextId, sha256: ref.sha256, mimeType: ref.mimeType)` で解決する。
     - **万一 Blob が外部削除または symlink 差し替えされていた場合**: `caseAGuard?.rollback()` を実行し、`llm_io.jsonl` にエラー監査レコード（base64 `0` B）を残して `ENOENT: MEDIA_BLOB_NOT_FOUND` / `EPERM: MEDIA_SYMLINK_DENIED` を返し、HTTP リクエストは `0` 回とする。

### 1.2 全 7 プロバイダの Wire 変換規則と最小変更原則

- **最小変更原則（全 7 プロバイダ共通）**:
  - **`msg.images.isEmpty` のすべてのメッセージ**（Segment 0 `system`、テキストのみ `user` ターン、Segment 1 の `[ImageRef ...]` スタブ `user` ターン、`assistant`、`tool`）は、**現行の String `content`（Gemini は単一 `[{'text': msg.content}]`）形式から 1 バイトも変更しない**。これにより既存プロンプトキャッシュと単体テストの Wire 互換を 100% 維持する。
  - `base64Encode(Uint8List)` は `dart:convert` 標準関数（改行なしの単一行 RFC 4648 Base64 出力）を使用する。

| プロバイダ (`LlmProviderId`) | ドライバ実装箇所 | `msg.role == ProjectedRole.user && msg.images.isNotEmpty` 時の正確な Wire 変換仕様 |
| :--- | :--- | :--- |
| **`openai`** | `OpenAiDriver.buildRequestBody`<br>(`POST /v1/responses`) | `input[]` に `{'type': 'message', 'role': 'user', 'content': parts}` を追加する。<br>- `msg.content.isNotEmpty` のときのみ先頭に `{'type': 'input_text', 'text': msg.content}` を置く（画像のみ時は `input_text` を省略）。<br>- 各画像につき **`{'type': 'input_image', 'image_url': 'data:${img.mimeType};base64,$b64', 'detail': 'high'}`** を追加する。<br>- **必須契約（チートシート §2.1 / §6.2 #1）**: `image_url` はオブジェクトではなく**文字列**とし、かつ `gpt-5.5` / `gpt-5.6-*` / `gpt-6-astra` で `"auto"` が `"original"`（最大 19,661 tokens/枚）に化けるのを防ぐため **`"detail": "high"` を明示付与**する。 |
| **`openrouter`**<br>**`nous-portal`**<br>**`openai-compat`** | `OpenAiCompatDriver.buildMessages`<br>(`POST .../chat/completions`) | `messages[]` に `{'role': 'user', 'content': parts}` を追加する。<br>- **`msg.content.isNotEmpty` のときのみ**先頭に `{'type': 'text', 'text': msg.content}` を置く（**`msg.content.isEmpty` 時は空文字 `text` ブロックを絶対に出力しない** — OpenRouter 背後 Anthropic 変換等の 400 防止）。<br>- 各画像につき `{'type': 'image_url', 'image_url': {'url': 'data:${img.mimeType};base64,$b64'}}` を追加する。 |
| **`gemini`** | `GeminiDriver.buildRequestBody`<br>(`v1beta` `:streamGenerateContent`) | `contents[]` に `{'role': 'user', 'parts': parts}` を追加する。<br>- `msg.content.isNotEmpty` のときのみ先頭に `{'text': msg.content}` を置く（画像のみ時は省略）。<br>- 各画像につき **`{'inlineData': {'mimeType': img.mimeType, 'data': b64}}`**（camelCase・**`data:` プレフィックス無しの生 Base64**）を追加する。<br>- ルート `cachedContent`（Segment 0 キャッシュ）との併用をそのまま維持する。 |
| **`local-ollama`**<br>**`ollama-cloud`** | `OllamaDriver.buildRequestBody`<br>(`POST /api/chat`) | `messages[]` に `{'role': 'user', 'content': msg.content, 'images': [b64_1, ...]}` を追加する。<br>- `content` は `String` のまま（画像のみ時は `""`）。<br>- `images` は **`data:` プレフィックスを一切含まない生 Base64 文字列リスト**とする（Ollama Go `[]byte` JSON デコーダ仕様）。 |

---

## 2. 2 段構え Vision Capability 判定とエラー正規化

D-1712: 2 段構え Vision Capability 判定（`ModelCatalogEntry.supportsVision` HTTP 0 回採取・`OllamaMetadataClient.resolveVisionCapability` `showPayload['capabilities']` 直接参照・`VisionCapabilityResolver` 事前 `EINVAL`・未知/画像エラー 400/422/Ollama 500/NDJSON エラーの `EPROVIDER: VISION_NOT_SUPPORTED` リトライ `0` 回正規化＆既知 `supported` モデル無関係 400 保護）

- **対応 REQ**: `REQ-06`（`A-01`、[docs/cheatsheet/llm_vision_multimodal.md](../cheatsheet/llm_vision_multimodal.md) §2.4, §6.2 #2）
- **変更・新設ファイル**:
  - `packages/agent_drivers/lib/src/llm/model_catalog_service.dart`（`ModelCatalogEntry.supportsVision`, `cachedSupportsVision`）
  - `packages/agent_drivers/lib/src/llm/ollama_metadata_client.dart`（`resolveVisionCapability`, `cachedVisionCapability`）
  - `packages/agent_drivers/lib/src/llm/vision_capability_resolver.dart`（新設；`llm_drivers.dart` から export）
  - `packages/agent_drivers/lib/src/llm/llm_http_transport.dart`（`mapHttpError` 画像エラー優先正規化、`isVisionUnsupportedErrorBody`）
  - `packages/agent_drivers/lib/src/llm/ollama_driver.dart`（`resolveVisionCapability` 委譲、HTTP 非 2xx および NDJSON `chunk['error']` 正規化）
  - `packages/agent_drivers/lib/src/llm/openai_driver.dart` / `open_ai_compat_driver.dart` / `gemini_driver.dart`（`mapHttpError` への `hasImageInput` & `preflightVisionCapability` 伝播；Gemini `cachedContent` 400 フォールバック再送後の非 2xx を含む）
  - `packages/agent_runtime/lib/src/bootstrap/bootstrap_config.dart` / `kernel_bootstrap.dart` / `packages/agent_acp/lib/src/acp_server.dart`（デーモン共有 `ModelCatalogService` の `VisionCapabilityResolver` 配線）

### 2.1 第 1 段（送信前 Fail-Fast 判定：`EINVAL: VISION_NOT_SUPPORTED`）

1. **`ModelCatalogService` からの追加 HTTP `0` 回採取**:
   - `ModelCatalogEntry` に `final bool? supportsVision;`（既定 `null`）を追加する。
   - `_parseOllamaTags`: `capabilities is List` のとき `supportsVision: capabilities.contains('vision')`（`"completion"` 必須フィルタ通過後）。
   - `_parseOpenRouterModels` / `_parseNousPortalModels`: `arch is Map && arch['input_modalities'] is List` のとき `supportsVision: (arch['input_modalities'] as List).contains('image')`。
   - `resolveOptions`: `models.json` 手動指定モデル（`manualEntries`）が `_fetchedCache[provider]` にも存在する場合は、フェッチ済みの `supportsVision` を引き継ぐ。さらに `bool? cachedSupportsVision(ModelIdentifier model)` メソッドを公開し、HTTP を一切発行せず `_fetchedCache` から参照可能にする。
2. **`OllamaMetadataClient.resolveVisionCapability`（`thinkingNegativeUntilUtc` 非干渉）**:
   - **重要契約（チートシート §6.2 #2）**: 非思考 Vision モデル（例: `gemma3`, `llava`）では `/api/show` が HTTP 200 成功しても `thinkingNegativeUntilUtc`（30 秒）が立つため、`resolveVisionCapability` は **`thinkingNegativeUntilUtc` を絶対に参照しない**。
   - 有効期限内（10 分 TTL）の `existing.showPayload` があれば **追加 HTTP `0` 回** で `showPayload['capabilities']`（`List`）を直接読み、`'vision'` を含めば `VisionCapability.supported`、含まなければ `VisionCapability.unsupported`（`capabilities` キー自体が無い旧版のみ `VisionCapability.unknown`）を返す。
   - 未キャッシュ時のみ `POST /api/show` を 1 回実行し、2xx なら `showPayload` を 10 分キャッシュして判定する。通信失敗・非 2xx 時は `showPayload` を汚染せず `VisionCapability.unknown` を返す。
3. **`VisionCapabilityResolver.resolve(ModelIdentifier model, ...)` の判定優先順位**:
   - **優先度 1**: `modelCatalogService?.cachedSupportsVision(model)` が `true` → `supported`、`false` → `unsupported`。
   - **優先度 2**: `local-ollama` / `ollama-cloud` の場合、登録 `OllamaDriver`（または `OllamaMetadataClient`）の `resolveVisionCapability` を呼び、`supported` または `unsupported` が得られれば確定。
   - **優先度 3**: オフライン静的ファミリ判定 `VisionCapabilityResolver.resolveStaticFamily(model)`：
     - `openai`: `o1-mini*`, `o1-preview*`, `o3-mini*`, `gpt-3.5*`, `babbage*`, `davinci*`, `*-tts*`, `*-audio*`, `*-realtime*`, `*-transcribe*` は `unsupported`；`gpt-4o*`, `gpt-4.1*`, `gpt-4.5*`, `gpt-5*`, `gpt-6*`, `o1`（mini/preview 除く）, `o3`（mini 除く）, `o4-mini*` は `supported`；その他は `unknown`。
     - `gemini`: `*-tts*`, `lyria-*`, `text-embedding-*`, `embedding-*`, `aqa` は `unsupported`；標準 `gemini-1.5-*`, `gemini-2.*`, `gemini-3*`, `gemini-4*`（`-tts` 除く）は `supported`；その他は `unknown`。
     - その他プロバイダ（カタログ未取得時・Ollama `/api/show` 失敗時）: `*embed*` のみ `unsupported`、それ以外は `VisionCapability.unknown`。
4. **送信前ブロック境界**:
   - `LlmChatSyscallExecutor.execute` は `pcb.memory.ephemeralSegment.activeProjectedImages.isNotEmpty` のとき、**Clean Page 退避・Dirty Swap・HTTP 送信を行う前**に `VisionCapabilityResolver.resolve` を呼ぶ。
   - 結果が `VisionCapability.unsupported` であれば、HTTP リクエスト `0` 回のまま `SyscallError(code: SyscallErrorCode.einval, reason: 'VISION_NOT_SUPPORTED', message: 'Model "${parsed.model.canonicalId}" does not support image (vision) input.', recoverable: false)` を返す。

### 2.2 第 2 段（送信後 HTTP 400/422/Ollama 500/NDJSON エラー正規化と既知 `supported` モデル保護）

`LlmHttpTransport.mapHttpError` に `bool hasImageInput = false` と `VisionCapability preflightVisionCapability = VisionCapability.unknown` を追加し、`OllamaDriver` の `mapBadRequestAndServerError: false` より **前** に以下の規則を評価する：

1. **画像/Vision 拒否本文マッチャ `LlmHttpTransport.isVisionUnsupportedErrorBody(String errorBody)`**:
   - 小文字化した `errorBody` が以下のいずれかを含むとき `true`：
     - `'missing data required for image input'`（Ollama `ChatHandler` 推論ランナー HTTP 500 一次ソース文字列）
     - `'does not support vision'` / `"doesn't support vision"` / `'vision is not supported'` / `'vision not supported'`
     - `'does not support image'` / `"doesn't support image"` / `'image input is not supported'` / `'image inputs are not supported'` / `'images are not supported'`
     - `'no endpoints found that support image'`（OpenRouter ルーティング 404/400）
     - `'only supports one image'`（Ollama `mllama` 複数画像 400）
     - `('modality' || 'multimodal')` かつ `('image' || 'vision')` かつ `('not support' || 'unsupported' || 'invalid')`
2. **正規化真理値表（`hasImageInput == true` 時）**:
   - **条件 A**: `(statusCode == 400 || statusCode == 422) && preflightVisionCapability == VisionCapability.unknown`
     → **`EPROVIDER: VISION_NOT_SUPPORTED`（`recoverable: false`）** へ正規化する（未知モデルの画像拒否 400/422 を全 7 ドライバで確実捕捉）。
   - **条件 B**: `(statusCode == 400 || statusCode == 404 || statusCode == 422 || statusCode == 500) && isVisionUnsupportedErrorBody(errorBody)`
     → **`EPROVIDER: VISION_NOT_SUPPORTED`（`recoverable: false`）** へ正規化する（Ollama `unknown` / `mmproj` 欠落 GGUF の **HTTP 500**、OpenRouter 404、および既知 `supported` モデルでの枚数制限等も捕捉）。
   - **条件 C（Ollama NDJSON ストリームエラーチャンク）**: `OllamaDriver.chatStream` で `chunk['error'] != null` かつ `request.hasImageInput && isVisionUnsupportedErrorBody(chunk['error'].toString())`
     → **`EPROVIDER: VISION_NOT_SUPPORTED`（`recoverable: false`）** を送出する。
   - **条件 D（既知 `VisionCapability.supported` モデルの無関係 400 保護 — チートシート §6.2 #2）**:
     `preflightVisionCapability == VisionCapability.supported` かつ `!isVisionUnsupportedErrorBody(errorBody)` の HTTP 400/422（コンテキスト長超過・不正ツール引数等）は `VISION_NOT_SUPPORTED` に誤変換せず、既存の `PROVIDER_BAD_REQUEST` / `HTTP_400`（`recoverable: false`）を維持する。
3. **リトライ `0` 回とサイレント握りつぶし禁止**:
   - 正規化された `VISION_NOT_SUPPORTED` は常に `recoverable: false` であるため、`LlmRetryPolicy.shouldRetry`（`llm_retry_policy.dart:91`）が即 `false` を返し、Ollama HTTP 500 を含め **リトライは `0` 回** となる。
   - どの層も、画像を剥がしてテキストだけで再送するフォールバックを一切行わない。

---

## 3. ACP `initialize` / `session/prompt` 画像対応と無汚染順序

D-1706: ACP `initialize` (`promptCapabilities.image: true`)・`session/prompt` 画像抽出（画像のみターン許可）・`effectiveSession` 確定後かつ副作用前の無汚染検証＆保存順序・`ChatTimelineEntry` / `AgentTurnStartedEvent` メタ記録

- **対応 REQ**: `REQ-07`
- **変更対象ファイル**:
  - `packages/agent_acp/lib/src/server/session_rpc_handlers.dart`（`onInitialize`, `onSessionPrompt`, `extractPromptInput`）
  - `packages/agent_runtime/lib/src/task_bound_turn_runner.dart`（`runTurn` `userImages` 引数伝播）
  - `packages/agent_runtime/lib/src/actor_session_manager.dart`（`runPrompt` `userImages` 引数伝播）
  - `packages/agent_runtime/lib/src/process_runner.dart`（`LeadAgent.runTurn` `userImages` セット、`const AgentTurnStartedEvent` 維持＋`AgentTurnStartedEvent.withImages` 追加）

### 3.1 `initialize` 能力宣言と `extractPromptInput`

1. **`SessionRpcHandlers.onInitialize`**:
   `agentCapabilities.promptCapabilities` を `{'embeddedContext': true, 'image': true}` に更新する。
2. **`SessionRpcHandlers.extractPromptInput(List<dynamic> rawPrompt)`**:
   - `rawPrompt` 各要素が `Map` でない場合は `JsonRpcException(JsonRpcErrorCodes.invalidParams, 'Invalid params: each prompt element must be a ContentBlock object.')` で拒否する。
   - `type == 'text'` / `type == 'resource'` は既存 `extractPromptText` と同一規則でテキスト結合する。
   - `type == 'image'` は生マップを `rawImageBlocks` リストへ収集する。
   - その他の未知 `type` でテキストも画像も `0` 件の場合、または `userInput.isEmpty && rawImageBlocks.isEmpty` の場合は JSON-RPC `invalidParams`（`-32602`, `'Invalid params: prompt must contain at least one non-empty text or image block.'`）を送出する。**画像が 1 枚以上あれば `userInput == ""`（画像のみターン）を正式に受理する**。

### 3.2 メンションルーティング確定後・副作用前の無汚染順序（Fail-Closed）

`SessionRpcHandlers.onSessionPrompt` は厳密に以下の順序で実行する：

1. **ルーティング解決（`effectiveSession` 確定）**:
   - `_meta["fm_agent_os/targetPersonaId"]` 指定時は対象ペルソナの `effectiveSession` を解決する。
   - レガシー `@<personaId>` 先頭メンションルーティング分岐（`!isDirectFixedChat`）は **`userInput.isNotEmpty` のときのみ** `resolveChatTargetPersona` を実行し、画像のみターン（`userInput.isEmpty`）では安全にスキップして現在の `session` を維持する。
2. **副作用ゼロ境界での画像一括検証・EXIF 除去・Blob 保存**:
   - `rawImageBlocks.isNotEmpty` の場合、**`ChatTimelineStore.append` および `host.taskBoundTurnRunner.runTurn` を呼ぶ前** に、`effectiveBlobContextId = effectiveSession.managed.sessionKey.contextId` と `effectiveSession.bootstrap.mediaBlobStore` に対して `InlineImageIngestor.ingestBatch`（`[D-1709]`, `[D-1704]`, `[D-1702]`）を実行する。
   - 失敗時（`EINVAL` → JSON-RPC `-32602`、`EDQUOT: MEDIA_QUOTA_EXCEEDED` → JSON-RPC `-32000`）は `throwSyscallRpcError` で即座に中断する。この時点で **`ChatTimelineStore` 追記 `0` 件・新規 Blob 残留 `0` 個・セッション履歴追加 `0` 件・LLM 送信 `0` 回** が構造的に保証される。
3. **タイムライン記録とターン実行（`RV-001` 対応：`const AgentTurnStartedEvent` 維持＋`.withImages` 分離）**:
   - チャットタイムライン対象ストリームでは、`text: userInput.isEmpty ? '[Attached ${ingestedImages.length} image(s)]' : userInput`、`metadata: ingestedImages.isEmpty ? const {} : {'images': ingestedImages.map((e) => e.toJson()).toList(growable: false)}` で `ChatTimelineStore.append` を記録する。
   - `AgentTurnStartedEvent`（`process_runner.dart`）は変更禁止の既存テスト（`acp_server_test.dart` の `const AgentTurnStartedEvent(...)`）との完全互換と `List.unmodifiable` 不変性を両立するため、無名コンストラクタは引数を追加せず `const` のまま維持し、画像付き経路には名前付きコンストラクタ `AgentTurnStartedEvent.withImages` を定義する：
     ```dart
     class AgentTurnStartedEvent extends AgentLoopEvent {
       const AgentTurnStartedEvent({
         required super.sessionId,
         required super.turnIndex,
         required this.model,
         required this.userInput,
       }) : userImages = const <ImageAttachmentRef>[];

       AgentTurnStartedEvent.withImages({
         required super.sessionId,
         required super.turnIndex,
         required this.model,
         required this.userInput,
         List<ImageAttachmentRef> userImages = const <ImageAttachmentRef>[],
       }) : userImages = List<ImageAttachmentRef>.unmodifiable(userImages);

       final ModelIdentifier model;
       final String userInput;
       final List<ImageAttachmentRef> userImages;
     }
     ```
   - `TaskBoundTurnRunner.runTurn` → `ActorSessionManager.runPrompt` → `LeadAgent.runTurn(..., userImages: ingestedImages)` へ `List<ImageAttachmentRef>` を渡し、`LeadAgent.runTurn` は `pcb.memory.ephemeralSegment.currentUserImages = ingestedImages` をセットした上で、`userImages.isEmpty ? AgentTurnStartedEvent(...) : AgentTurnStartedEvent.withImages(..., userImages: userImages)` を発火する。

---

## 4. グループチャット画像対応と Vision 非対応混在時の安全状態機械

D-1713: グループチャット `_fm_agent_os/group_chat_send` / `GroupChatOrchestrator` 画像対応（`chat:group` ゼロコピー無汚染保存・各ペルソナ未読画像抽出［最大 4 枚］＆ Step 1 投影・Vision 非対応モデル混在時の安全スキップ／明示通知／有効応答者 0 人停止状態機械）

- **対応 REQ**: `REQ-08`（Phase 1.5 ② 同梱、`A-06`）
- **変更対象ファイル**:
  - `packages/agent_acp/lib/src/server/chat_rpc_handlers.dart`（`onGroupChatSend` の `message` 任意化・`images` 引数抽出・`error` フィールド返却）
  - `packages/agent_runtime/lib/src/chat/group_chat_orchestrator.dart`（`sendGroupMessage` 画像検証・`chat:group` 事前保存・未読画像投影・Vision 非対応混在状態機械）

### 4.1 `_fm_agent_os/group_chat_send` RPC 引数仕様と無汚染順序

1. **RPC 引数（`ChatRpcHandlers.onGroupChatSend`）**:
   - `message`: 任意文字列（省略または空文字 `""` を許容；非 String 型指定時は `-32602`）。
   - `images`: 任意リスト（省略時は空配列；各要素は `{"type": "image"?, "mimeType": "<string>", "data": "<base64>", "caption": "<string>"?, "uri": "<rejected>"?}` の Map、非 List / 非 Map 要素は `-32602`）。
2. **`GroupChatOrchestrator.sendGroupMessage` の副作用前検証順序**:
   - ① `agentHomeDir` 必須検査（`EINVAL: GROUP_CHAT_REQUIRES_BOT_HOME`）→ ② `maxBotTurns`（`1..30`）検査 → ③ `cleanUserText.isEmpty && rawImages.isEmpty` のときのみ `EINVAL: EMPTY_MESSAGE` → ④ アクティブ議論排他検査（`!interrupt` 時 `ECONFLICT: GROUP_CHAT_ALREADY_ACTIVE`）。
   - ⑤ **`ChatTimelineStore.append`・`_activeRoundsByHome` 登録・`GroupChatEvent` 発火・ペルソナセッション起動のすべてより前** に、`FileMediaBlobStore(stateRootDir: normHome)` の **`contextId: 'chat:group'`** に対して `InlineImageIngestor.ingestBatch` を 1 回だけ実行する。失敗時はタイムライン追記 `0` 件・新規 Blob `0` 個・イベント発火 `0` 件で即 `SyscallResult.failure` を返す。
   - ⑥ 成功後、`ChatTimelineEntry`（`streamContextId: 'chat:group'`, `text: cleanUserText.isEmpty ? '[Attached ${ingestedImages.length} image(s)]' : cleanUserText`, `metadata: {'images': ...}`）を 1 回追記する。**初期 `@<personaId>` メンション抽出は必ず `cleanUserText`（元の入力文字列）に対してのみ実行**し、`"[Attached ...]"` プレースホルダからは抽出しない。

### 4.2 各参加ペルソナへの未読投稿画像抽出と `sys_mem_pagein` ゼロコピー連携（`RV-002` 対応）

1. **テキスト既読位置と画像コミット位置の明確分離**:
   - テキスト差分整形用の `lastSeenIndexByPersona[p]` とは別に、画像コミット境界用の **`final lastCommittedImageIndexByPersona = <String, int>{};`** を保持する。
   - **`lastCommittedImageIndexByPersona[p]` の更新タイミング**: 当該ペルソナ `p` が **非 `[PASS]`（`!turnResult.suppressedPass`）の通常ターンを正常完了（Step 1 が `Segment 1` へコミット完了）した時点でのみ `transcript.length` へ更新する**。
   - **`[PASS]` ロールバック時（`turnResult.suppressedPass == true`、`pcb.memory.restoreFromSnapshot` で履歴が巻き戻される）および `VISION_NOT_SUPPORTED` スキップ時には、`lastSeenIndexByPersona[p]` は更新しても `lastCommittedImageIndexByPersona[p]` は絶対に更新しない**。
2. **未読トランスクリプト範囲からの未コミット画像抽出規則（重複再送ゼロ・ラウンド跨ぎ整合・上限 4 枚保護）**:
   - 各ペルソナ `p`（`SessionKey(p, 'chat:group')`）のターン（`speaking` / `checking_intent` 共通）を実行する直前、`imageUnseenStart = lastCommittedImageIndexByPersona[p] ?? (transcript.length > 10 ? transcript.length - 10 : 0)` を算出する。
   - `transcript.sublist(imageUnseenStart)` 内の `entry.kind == ChatTimelineEntryKind.userMessage` の各エントリから `entry.metadata['images']` を走査し、`ImageAttachmentRef.fromJson` で時系列順に候補画像を収集する。
   - 以下の 3 フィルタを順に適用して `unreadImages` を決定する：
     1. **既コミット画像の除外（重複再送ゼロ）**: 当該ペルソナ `p` の `session.bootstrap.pcb.memory.historySegment.turns`（`CanonicalUserTurn.images`）**または** `DirtySwapBackend`（退避済み `DirtySwapRecord.images`、`readSwappedPages(sessionId: session.sessionId, ...)`）に既に同一 `mediaId` がコミット済みの画像を除外する。
     2. **実在 Blob のみ残存**: `await mediaBlobStore.existsBlob(contextId: 'chat:group', sha256: ref.sha256, mimeType: ref.mimeType)` が `ok && value == true` の画像のみを残す（外部削除済み古画像によるラウンド異常停止を防止）。
     3. **`mediaId` 重複排除と 1 ステップ上限 `4 枚`（末尾＝最新優先）**: 時系列順を保って `mediaId` で重複排除した上で、`REQ-08 (2)` の 1 ステップ上限 **`4 枚`（5 枚以上ある場合は末尾＝最新最大 4 枚）** を `unreadImages` として採用する。
   - `transcript` テキスト整形（`_formatTranscript`）でも、画像付き `ChatTimelineEntry` には `[Attached images: <mediaId> (<mimeType> <w>x<h>), ...]` を添え、上限超過や過去ラウンドの文脈でも `mediaId` が識別できるようにする。
   - `sessionManager.runPrompt(..., userImages: unreadImages)` を呼ぶことで、各ペルソナは自分の未コミット画像に対する初回有効ターン Step 1（Segment 2）で `<normHome>/.agent_os/media/<encoded('chat:group')>/` 上の同一 Blob をゼロコピーで視覚確認する。
   - 非 `[PASS]` 発言を完了したペルソナの Segment 1 には `[ImageRef <mediaId>: ...]` がコミットされ、`lastCommittedImageIndexByPersona[p] = transcript.length` へ進むため：
     - 同一ラウンド内の 2 回目発言や次ラウンド以降ではバイナリが重複再送されず、以降いつでも `sys_mem_pagein({"mediaId": "<mediaId>"})` で共有 Blob を再投影できる。
     - **反例 A 解消**: `checking_intent` で一旦 `[PASS]` した `@p2` が同一ラウンド直後に他ペルソナから `@p2` メンションされた際、`lastCommittedImageIndexByPersona['p2']` が未更新かつ Segment 1 未コミットのため `unreadImages` に当ラウンド画像が確実に含まれ、視覚確認＋Segment 1 コミット＋後続 `sys_mem_pagein` がすべて成立する。
     - **反例 B 解消**: `checking_intent` で `VISION_NOT_SUPPORTED` スキップされた非対応 `@p_text` が同一ラウンド直後に `@p_text` メンションされた際、`lastCommittedImageIndexByPersona['p_text']` が未更新のため `unreadImages` が空にならず、画像を剥がしたテキストのみの幻覚応答（`REQ-08 (3)` 違反）を起こさず §4.3 #2 の `system_notice` スキップへ確実に遷移する。
     - **反例 C 解消**: Round 1 で `@p1` 宛に画像が投稿され（`@p2` は未実行または `[PASS]`）、続く Round 2 でテキストのみ `"@p2 上の画像について意見は？"` が投稿された場合も、`transcript.sublist(imageUnseenStart)` 内の Round 1 `userMessage.metadata['images']` から未コミット画像が抽出され、`@p2` の Step 1 に正しく投影される。

### 4.3 Vision 非対応モデル混在時の状態機械（サイレント握りつぶし禁止 × ラウンド不当崩壊防止）

`unreadImages.isNotEmpty` のターンで `err?.reason == 'VISION_NOT_SUPPORTED'`（第 1 段 `EINVAL` または第 2 段 `EPROVIDER`）が返った場合、画像を剥がしたテキストのみ再実行（幻覚応答）は絶対に行わず、以下の状態遷移を適用する：

```mermaid
flowchart TD
  ERR["persona turn returns VISION_NOT_SUPPORTED (unreadImages.isNotEmpty)"]
  PHASE{"Execution phase?"}
  RR["Round-Robin checking_intent"]
  MQ["Mention Queue (initial / @mention)"]
  RRSKIP["Do NOT increment botTurnCount\nlastSeenIndex[candidate] = transcript.length\nKeep lastCommittedImageIndex[candidate] unchanged\nEmit speaking_state(activity='skipped_vision_unsupported')\nContinue to next candidate / converged_all_pass"]
  FALLBACK{"userMentions.isEmpty && botTurnCount == 0\n&& mentionQueue.isEmpty?"}
  ENQ["Enqueue remaining untried participants once"]
  HASNEXT{"mentionQueue.isNotEmpty\n|| botTurnCount > 0?"}
  NOTICE["Append & emit system_notice:\n'@persona (model) skipped: VISION_NOT_SUPPORTED'\nContinue loop to remaining responders"]
  HALT["fatalError = err (VISION_NOT_SUPPORTED)\nstopReason = 'error'\nAppend & emit terminal system_notice with errorReason='VISION_NOT_SUPPORTED'"]

  ERR --> PHASE
  PHASE -->|"checking_intent"| RR --> RRSKIP
  PHASE -->|"speaking (mentionQueue)"| MQ --> FALLBACK
  FALLBACK -->|"Yes (unmentioned default was non-vision)"| ENQ --> HASNEXT
  FALLBACK -->|"No (explicit @mention or already queued)"| HASNEXT
  HASNEXT -->|"Yes (other responders exist / spoke)"| NOTICE
  HASNEXT -->|"No (0 vision-capable responders succeeded)"| HALT
```

1. **① ラウンドロビン `checking_intent` 時（非消費スキップ）**:
   - `botTurnCount` を消費せず、テキスト差分用の `lastSeenIndexByPersona[candidate] = transcript.length` のみ更新し（**`lastCommittedImageIndexByPersona[candidate]` は更新しない**）、`speaking_state`（`activity: 'skipped_vision_unsupported'`）を通知して次の候補へ継続する。他全員が `[PASS]` またはスキップなら `stopReason = 'converged_all_pass'` で正常収束し、同一ラウンド内で後続 `@candidate` メンションが発生した場合は `unreadImages` が維持されるため ② の明示 `system_notice` スキップへ遷移する。
2. **② メンションキューで他の対応ペルソナが継続可能な場合（明示通知＋議論継続）**:
   - ユーザーが `@p_text`（非対応）と `@p1`（対応）の両方をメンションした場合、または既に `@p1` が発言済み（`botTurnCount > 0`）で `@p_text` にメンションが回った場合、またはメンション無し投稿で既定 `default` が非対応だが他に未試行の参加ペルソナがいる場合：
   - 非対応の事実を隠蔽せず、`ChatTimelineEntryKind.systemNotice`（`text: '@$speaker ($failedModel) は画像入力（Vision）非対応モデルのため発言をスキップしました (VISION_NOT_SUPPORTED)。'`, `metadata: {'reason': 'VISION_NOT_SUPPORTED', 'personaId': speaker, 'model': failedModel}`）をタイムラインへ記録＆`GroupChatEvent(eventKind: 'system_notice')` 通知した上で、残りの対応ペルソナへ議論を継続する。
3. **③ 有効な Vision 対応応答者が `0` 人の場合（明示エラー停止）**:
   - ユーザーが `@p_text` のみを単独明示メンションした（または候補全員が `VISION_NOT_SUPPORTED` となり `botTurnCount == 0` のまま `mentionQueue` が空になった）場合：
   - `fatalError = err`（`reason: 'VISION_NOT_SUPPORTED'`）、`stopReason = 'error'` とし、終端 `system_notice`（`metadata: {'stopReason': 'error', 'errorReason': 'VISION_NOT_SUPPORTED', 'personaId': speaker, 'model': failedModel, ...}`）を記録・通知し、RPC 応答にも `'stopReason': 'error'` と `'error': result.error!.toJson()` を含めて明示停止する（既存 `acp_cli_runner.dart:1059` の `stopReason == 'error'` 失敗検知とも完全整合）。

---

## 5. 7 パッケージ Pure-Wire 境界・外部依存ゼロ・単体 AOT 3 `.exe` 維持

D-1707: 7 パッケージ Pure-Wire 境界（`E3-1`〜`E3-5`）・外部画像パッケージ／FFI 追加ゼロ・デーモン `stdout` 純度・既存テスト全非回帰・単体 AOT 3 `.exe` ＆ `web:check` 維持

- **対応 REQ**: `REQ-09`
- **対象範囲**: 全 7 パッケージ（`agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`, `agent_acp`, `agent_workbench`）および `build/*.exe`

1. **外部 Pub パッケージ・ネイティブ FFI 追加ゼロ**:
   - ルートおよび全 7 パッケージの `pubspec.yaml` に外部パッケージ（`package:image` 等）や新規 FFI バインディングを 1 件も追加しない（既存の `crypto`, `path`, `http` と Dart SDK 標準ライブラリのみで完結）。
2. **`E3-1`〜`E3-5` 境界維持**:
   - `E3-1`: `packages/agent_wire/lib/**`, `packages/agent_kernel/lib/**`（`vfs_namespace.dart` 以外の `dart:io` `0` 件・書込メソッド名 `0` 件・`agent_domain` 非依存）, `packages/agent_domain/lib/**`（`dart:io` `0` 件）を維持する。
   - `E3-2`: 子 Isolate（`child_isolate_bootstrap.dart`, `sub_agent_worker.dart`）への `JjDriver` 非複製を維持する。
   - `E3-3`: デーモン／エンジン経路で `JsonRpcPeer` 以外の直接 `stdout` 出力 `0` 件を維持する。
   - `E3-4`: `agent_workbench` のエンジン非依存および `embed_web_assets.dart --check`（`web:check`）通過を維持する。
   - `E3-5`: 3 バイナリ CLI 引数の純度と行数分割規律を維持する。
3. **単体 AOT 3 `.exe` クリーン環境動作と全テスト非回帰**:
   - `mise run build` で `build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe` を最新ソースから再コンパイルし、`dart` / `mise` を `PATH` から除外したクリーン環境下で単体起動・JSON-RPC 画像ラウンドトリップが動作することを確認する。

---

## 6. `REQ-06`・`REQ-07`・`REQ-08`・`REQ-09` の具体的確認手順（[30_requirement.md](./30_requirement.md) §2 対応）

| 対象 REQ / 受入条件 | 確認手段・テストファイル（予定） | 具体的な検証操作と期待結果 |
| :--- | :--- | :--- |
| **`REQ-06` (1)(2)** 送信直前解決・最小変更原則・全 7 プロバイダ Wire JSON | `E1`: `packages/agent_drivers/test/llm_multimodal_wire_and_vision_test.dart` | 全 7 プロバイダ（`OpenAiDriver`, `OpenRouterDriver`, `NousPortalDriver`, `LocalOpenAiCompatDriver`, `GeminiDriver`, `OllamaDriver`［local/cloud］）について、① 画像無しメッセージが既存 String / parts 形式と完全一致すること、② テキスト＋画像および画像のみ時に各仕様（OpenAI `input_image` 文字列 `image_url` + `"detail": "high"`、Compat 3 社 `image_url` + 空 text 省略、Gemini `inlineData` 生 base64 + `cachedContent` 併用、Ollama `images` 生 base64 配列）通りの JSON が生成されることを検証する。 |
| **`REQ-06` (3)** 2 段構え Vision Capability 判定・リトライ `0` 回・既知 `supported` 400 保護 | `E1`: `llm_multimodal_wire_and_vision_test.dart`<br>`E2`: ローカルモック HTTP＋実デーモン観測 | ① `ModelCatalogService`（OpenRouter/Nous `input_modalities`、Ollama `/api/tags` `capabilities`、`models.json` 手動指定併用）および `OllamaMetadataClient.resolveVisionCapability`（`thinkingNegativeUntilUtc` が立っている非思考モデルでも 10 分 `showPayload` キャッシュから追加 HTTP `0` 回で `capabilities` 判定）を検証、② 既知非対応モデルで HTTP `0` 回のまま `EINVAL: VISION_NOT_SUPPORTED` となること、③ `unknown` モデルの 400/422、Ollama HTTP 500 `"missing data required for image input"`、Ollama NDJSON `error` チャンク、Gemini `cachedContent` フォールバック再送後の 400 がすべて `EPROVIDER: VISION_NOT_SUPPORTED`（`recoverable: false`, リトライ `0` 回）となり、④ 既知 `supported` モデルの無関係 400（`context_length_exceeded` 等）は `PROVIDER_BAD_REQUEST` / `HTTP_400` のまま保持されることを検証する。 |
| **`REQ-07` (1)(2)(3)** ACP `initialize` / `session/prompt` 画像・メンション後無汚染保存・タイムライン記録 | `E1`: `packages/agent_acp/test/acp_image_prompt_and_group_chat_test.dart`<br>`E2`: `agent_os_daemon` stdio 実プロセス観測 | ① `initialize` で `promptCapabilities == {'embeddedContext': true, 'image': true}`、② Mode A および Mode B/C（直接 1:1 ＆ `@<personaId>` ルーティング）でテキスト＋画像・画像のみターンの双方が成功し、ルーティング先 `contextId` 配下に EXIF 除去済み Blob が保存され、`ChatTimelineEntry`（`_fm_agent_os/chat_history`）にメタ参照と `"[Attached N image(s)]"` が記録されること、③ 不正画像・`uri`・5 枚超過・`EDQUOT` 超過時にタイムライン `0` 件・新規 Blob `0` 個・LLM `0` 回でエラー応答となることを検証する。 |
| **`REQ-08` (1)(2)(3)** `group_chat_send` 画像共有・複数ペルソナ連鎖・反例 A/B/C・Vision 非対応混在制御 | `E1`: `packages/agent_acp/test/acp_image_prompt_and_group_chat_test.dart`<br>`E1`: `packages/agent_runtime/test/group_chat_image_and_mixed_vision_test.dart`<br>`E2`: 実デーモン `group_chat_send` 観測 | ① `group_chat_send`（テキスト＋画像、画像のみ）で `chat:group` に Blob が 1 回保存され、`@p1` → `@p2` メンション連鎖の双方の Step 1 で同一画像が視覚投影され、2 回目発言・次ラウンドでは重複再送されず `sys_mem_pagein` で再参照できること、② **反例 A/B/C 検証**: (A) `checking_intent` で `[PASS]` ロールバックされた `@p2` が同一ラウンド直後に他ペルソナから `@p2` メンションされた際にも `unreadImages` が投影され後続 `sys_mem_pagein` も成功すること、(B) `checking_intent` で `VISION_NOT_SUPPORTED` スキップされた非対応 `@p_text` が同一ラウンド直後に `@p_text` メンションされた際、画像なしテキスト幻覚応答を返さず `system_notice` スキップとなること、(C) Round 1 で未発言／`[PASS]` だった `@p2` が Round 2 のテキストのみ `@p2` メンションで Round 1 の未読画像を Step 1 投影（未読複数ラウンド合算時は末尾＝最新最大 4 枚優先）＆以降 `sys_mem_pagein` 参照できること、③ Vision 非対応 `@p_text` 混在時に (a) `checking_intent` 非消費スキップ＋`converged_all_pass` 収束、(b) `@p_text` + `@p1` 同時メンションで `system_notice` 記録＋`@p1` 正常応答、(c) `@p_text` 単独メンションで幻覚応答ゼロ・`stopReason == 'error'`（`VISION_NOT_SUPPORTED`）明示停止となること、④ バリデーション／`EDQUOT` 失敗時の完全無汚染を検証する。 |
| **`REQ-09` (1)(2)** Pure-Wire `E3-1`〜`E3-5`・外部依存ゼロ・全テスト・AOT 3 `.exe`・`web:check` | `E1` / `E2` / `E3`: 全 7 パッケージ検査＆クリーン `PATH` AOT 実測 | ① `mise exec -- dart run packages/agent_workbench/tool/embed_web_assets.dart --check` 成功、② 全 7 パッケージ `dart analyze` `0 issues`、③ `mise run build` で 3 `.exe` 再ビルド成功、④ `stage3_architecture_and_purity_test.dart` 含む全 7 パッケージ `dart test` `0 fail / 0 skip`、⑤ `pubspec.yaml` 新規外部依存 `0` 件照合、⑥ クリーン `PATH` 下で `build/agent_os_daemon.exe`（および他 2 `.exe` 起動）を起動し `initialize` / 画像付き `session/prompt` / `sys_mem_pagein` / `group_chat_send` と `stdout` 100% NDJSON 純度を実観測する。 |
