# 10_claim.md — 要望・背景・現行コード調査で特定した課題と不確実性（Agent Kernel 画像入力＆仮想コンテキストメモリ管理拡張）

- **プラン**: `docs/plan_20261215_image_input/`
- **プロセス区分**: `Full`（Ring 0 `agent_kernel` の Canonical IR・仮想コンテキストメモリ管理拡張［案 B 単一ステップ Segment 2 投影＋`sys_mem_pagein` 過去画像再投影］、`SessionKey.contextId` スコープの `FileMediaBlobStore` と純 Dart 無劣化 EXIF/メタデータ除去、全 7 LLM プロバイダ画像 Wire 投影・2 段構え Vision Capability 判定、ACP `session/prompt` およびグループチャット `_fm_agent_os/group_chat_send` 画像対応を複数パッケージ横断で設計・検証する計画）
- **作成日**: `2026-12-15`
- **基準ソース版**: Git `HEAD` commit `8c8265d8a046d1d838d0eae5473ab67412ee39fe`（7 パッケージ構成、製品コード未コミット変更 `0` 件、既存テスト `125` ファイル）
- **主根拠**:
  - 事前検討ログ（調査リポート正本）: [board_1797308068088.md](./board_1797308068088.md)
  - 利用者との追加合意（`2026-12-15` スコープ拡張・`contextId` スコープ変更決定）: [90_status.md](./90_status.md) 基本情報参照
  - 現行アーキテクチャ・カーネル・ACP 仕様: [docs/architect.md](../architect.md), [docs/ref_kernel.md](../ref_kernel.md), [docs/cheatsheet/acp_protocol.md](../cheatsheet/acp_protocol.md), [docs/cheatsheet/dart_isolate_and_context_paging.md](../cheatsheet/dart_isolate_and_context_paging.md), [docs/cheatsheet/llm_providers_and_cache.md](../cheatsheet/llm_providers_and_cache.md)
- **関連文書**:
  - 利用場面・代表操作・スコープ定義: [20_app_requirement.md](./20_app_requirement.md)
  - 要求一覧・受け入れ条件・検証範囲（正本）: [30_requirement.md](./30_requirement.md)
  - 進捗管理正本: [90_status.md](./90_status.md)

---

## 1. 当初の問題意識と利用者合意によるスコープ発展の経緯

### 1.1 背景とミッション：外部クライアント連携に向けた画像入力と Prefix Cache を壊さないメモリ管理

`tsukaishi` 等の外部 ACP クライアントやマルチペルソナ対話環境から、UI モックアップ、エラー画面キャプチャ、設計図版などの画像をエージェントに見せて議論・調査させたいというニーズがある。しかし現行の `fm-agent-kernel`（基準版 `8c8265d8`）は、Ring 0 Canonical IR（`CanonicalUserTurn` / `EphemeralTailSegment` / `ProjectedMessage`）、全 7 LLM ドライバ、ACP `session/prompt`、およびグループチャット `_fm_agent_os/group_chat_send` のすべてがテキスト専用であり、画像入力を一切受け付けられない。

さらに、一般的な LLM エージェント実装のように会話履歴（Segment 1）やスナップショット JSONL に数 MiB の base64 画像文字列を直接保持して毎ステップ再送する構造を採ると、以下の重大な問題が生じる：
1. 1 ターン内の ReAct 複数ステップおよび次ターン以降で、すでに視覚確認を終えた過去画像のトークン（数千トークン/枚）と多大なペイロード転送が毎回課金・再送され続け、コンテキストウィンドウを急速に圧迫する。
2. 監査ログ（`llm_io.jsonl`, `syscalls.jsonl`）、セッションスナップショット（`.agent_os/sessions/*.jsonl`）、チャット履歴（`ChatTimelineEntry`）、ACP `session/update` 通知が巨大 base64 で肥大化・汚染され、さらに画像に埋め込まれた EXIF（GPS 位置情報等）が外部クラウド LLM へ漏洩するリスクがある。
3. 一方で、当ターン Step 1 終了後に履歴から画像バイナリを省く（案 B）だけでは、数ターン後や Dirty Page Swap 退避後にエージェントが「さっきの画像の詳細をもう一度確認したい」となった際に再参照する手段がない。

この課題を解決するため、本プランのミッションを **「agent kernel に画像入力を付け、メモリ管理を拡張する」** と定めた。

### 1.2 事前検討ログ（`board_1797308068088.md`）からの追加合意と変更点

事前検討ログ（`board_1797308068088.md` §3, §5, §7）では当初 Phase 1（ACP `session/prompt` シングル/1:1 のみ、`<safeSessionId>` 単位の Blob 保存）までを確定範囲とし、Phase 1.5 を将来枠としていたが、計画策定にあたり利用者との間で以下の **3 点の重要変更・スコープ確定** を合意した：

1. **Blob 格納スコープを `<safeSessionId>` から `SessionKey.contextId` スコープへ変更**:
   - `SessionKey(personaId, contextId)` の **`contextId`（会話・作業コンテキスト単位）** でスコープを切り、`<stateRootDir>/.agent_os/media/<encodedContextId>/<sha256>.<ext>`（`SessionKey.encodedFileStem` と同等の衝突ゼロ安全な `<safePrefix>__<sha256_12>` 形式）に格納する。
   - これにより、1:1 チャット（`chat:direct:<persona>` / Mode A `session:<id>`）や将来のカード（`card:<id>`）間の厳格なディレクトリ隔離を維持しつつ、グループチャット（`contextId == 'chat:group'`）では複数ペルソナ（`kurumi::chat:group`, `chato::chat:group` 等）が同一ディレクトリ上の検証・EXIF 除去済み Blob を **ゼロコピーで共有** でき、かつ台帳レス（ディレクトリ走査のみ）でコンテキスト単位クオータ（`100 MiB / 50 枚` → `EDQUOT: MEDIA_QUOTA_EXCEEDED`）を一貫強制できる。
2. **Phase 1.5 のうち「① `sys_mem_pagein` による過去画像の Segment 2 再投影」と「② グループチャット（`_fm_agent_os/group_chat_send`）の画像対応」を今回の実装スコープ（`今回実装`）へ同梱**:
   - **① `sys_mem_pagein` 画像再投影**: Segment 1 に `[ImageRef <mediaId>: ...]` スタブとしてコミット済み（または Dirty Swap 退避済み）の過去画像を、エージェントが `sys_mem_pagein` で指定して **次の 1 LLM ステップ（Segment 2）だけバイナリ再投影** し、そのステップ成功直後に自動クリア＋`invalidateTokenAnchor()` することで、Segment 0 + Segment 1 の KV Prefix Cache を 1 バイトも壊さずに過去画像のオンデマンド再確認を可能にする。
   - **② グループチャット画像対応**: `_fm_agent_os/group_chat_send` / `GroupChatOrchestrator.sendGroupMessage` で画像添付（テキスト併記および画像のみ投稿）を受理し、複数ペルソナが順番に発言・メンション連鎖する際に各ペルソナが未読投稿画像を自分のターン Step 1 で視覚確認・履歴保持・`sys_mem_pagein` 再参照できるようにする。あわせて Vision 非対応モデルを使うペルソナがグループ内に混在する場合でもラウンド全体を不当にクラッシュさせず、かつサイレント握りつぶしも行わない安全動作を定義する。
3. **後続移管および対象外の明確な線引き**:
   - **後続移管**: Phase 1.5 ③（EXIF `Orientation` に基づくピクセル物理回転：デコード・再エンコードが必要となるため今回は削除前 `Orientation != 1` 検知＋テキスト注記で対応）および Phase 2（スクリーンショット等のツール結果画像 `CanonicalToolResultTurn` / `CapRight.uiCapture` / Ring 2 承認）。
   - **対象外**: `acp_cli_client` および `agent_workbench` Web UI 側の画像ファイルピッカー・ドラッグ＆ドロップ・プレビュー表示フロントエンド UI（外部 ACP クライアントや RPC からの `session/prompt` / `_fm_agent_os/group_chat_send` サーバー側契約までを今回の範囲としつつ、7 パッケージ Pure-Wire 境界・単体 AOT 3 `.exe` ビルド・`web:check` 維持を必須制約とする）。

---

## 2. 対象利用者（ステークホルダー）

1. **外部 ACP クライアント（`tsukaishi`・エディタ拡張等）およびそのエンドユーザー（主対象）**:
   - ACP 標準 `initialize` の `promptCapabilities.image == true` を確認した上で、`session/prompt`（Mode A 単体および Mode B/C 1:1 ペルソナチャット）や `_fm_agent_os/group_chat_send`（マルチペルソナグループ議論）に PNG / JPEG / WebP 画像をインライン base64 で添付（画像のみ投稿を含む）し、EXIF 漏洩の心配なく視覚情報に基づいた回答・議論を得たい利用者。
   - Vision 非対応モデルを選択していた場合に、画像を黙って無視された推測回答（ハルシネーション）ではなく、明確な `VISION_NOT_SUPPORTED` エラーまたは非対応ペルソナの明示スキップ通知を受け取りたい利用者。
2. **FM Agent OS 上で動作するエージェントプロセス（Ring 2 `LeadAgent` / グループ参加ペルソナ）**:
   - ユーザーから渡された画像を当ターン Step 1 で視覚確認し、以降のステップ・次ターンでは軽量な `[ImageRef <mediaId>: ...]` スタブで KV Prefix Cache とコンテキスト予算を節約しつつ、必要になった時点だけ `sys_mem_pagein` を呼んで次の 1 ステップで画像を再確認したいエージェント。
3. **FM Agent OS カーネル・セキュリティ・アーキテクチャ保守者**:
   - 7 パッケージ Pure-Wire 境界（`E3-1`〜`E3-5`）、外部画像デコードパッケージ／ネイティブ FFI 追加ゼロ、`base64Decode` 前の OOM 早期拒否、`.agent_os/media` の VFS 遮断と symlink Fail-Closed、全監査ログ・スナップショット・タイムライン・ACP 通知への base64 混入 `0` バイト、および `[D-817]` スナップショット後方互換が厳格に守られることを求める保守者。

---

## 3. 現行コードとの照合で特定した事実・課題・根本原因

基準ソース版（`8c8265d8a046d1d838d0eae5473ab67412ee39fe`）を read-only で精査し、以下の技術的事実と設計上の必須対処ポイントを特定した。

| # | 課題領域 | 現行コードで確認した事実と根本原因（ファイル・シンボル根拠） |
| :---: | :--- | :--- |
| **1** | **Ring 0 Canonical IR・スナップショット赤字化・Dirty Swap の画像欠落境界** | - `CanonicalUserTurn`（`packages/agent_kernel/lib/src/memory/page_types.dart:107-125`）は `text` のみを持ち、`EphemeralTailSegment`（同 `L327-358`）と `ProjectedMessage`（`context_memory.dart:267-289`）にも画像参照フィールドが無い。<br>- **重要事実①（スナップショット赤字化時の消失リスク）**: `SessionSnapshotStore.save` が呼ぶ `redactTurnPreservingSignatures`（`packages/agent_drivers/lib/src/session/session_snapshot_store.dart:30-37`）は `CanonicalUserTurn(text: redactor.redactString(turn.text))` と新規インスタンスを再構築している。ここに `images`（自由テキスト `caption` のみ `redactString`、構造化 ID/ハッシュ/寸法は不変保持）の引き継ぎを入れないと、スナップショット保存時に `images` が消滅する。<br>- **重要事実②（Dirty Swap 時の消失リスク）**: `DirtySwapRecord`（`packages/agent_kernel/lib/src/memory/dirty_page_swapper.dart:8-93`）および `DirtyPageSwapper.buildDirtySwapRecord`（同 `L285-310`）も `content: text` のみを保存している。任意 `'images'` メタ配列を保存・復元しないと、Dirty Swap 退避後に `DeterministicDirtyPageSummarizer` で画像要約が出せないだけでなく、退避済み過去画像に対する `sys_mem_pagein` 所属確認が不可能になる。<br>- **純度制約 (`E3-1`)**: `packages/agent_acp/test/stage3_architecture_and_purity_test.dart:184-230` により、`agent_kernel/lib/` は `vfs_namespace.dart` 以外の `dart:io` import・ファイル書込メソッド・`agent_domain` import が禁止されている。 |
| **2** | **`SessionKey.contextId` と `stateRootDir` における Blob 格納境界** | - `SessionKey`（`packages/agent_domain/lib/src/session_key.dart:55-71`）は `encodedFileStem` で `<safePersona>__<safeCtx>__<sha256_12>` 形式の決定論的かつ衝突ゼロな単一ファイルステムを生成している。一方、`io_payload_capper.dart:10-28` の `sanitizeSinglePathSegment` 単体では `chat:direct:a` と `chat_direct_a` が衝突し、`JsonlDirtySwapStore.safeSessionId`（`jsonl_dirty_swap_store.dart:27-30`）は `..` を残すためディレクトリ名生成への流用は危険である。よって `contextId` 単体に対して `<safeContextPrefix>__<sha256_12>` 形式の衝突ゼロ単一セグメントエンコーダを定義する必要がある。<br>- `ManagedActorSession.stateRootDir`（`packages/agent_runtime/lib/src/actor_session_manager.dart:170-172`）は Mode B/C で `agentHomeDir`、Mode A で `workspaceHostRoot` を返す。また `.agent_os` は `VfsNamespace._protectedDirs`（`vfs_namespace.dart:197-201`）によりエージェントの VFS ツールから完全遮断されている。 |
| **3** | **案 B（単一ステップ Segment 2 投影）における 4 つの実装契約落とし穴** | - ① `LlmChatSyscallExecutor._appendEphemeralTailNote`（`packages/agent_drivers/lib/src/llm/llm_chat_syscall_executor.dart:1227-1255`）は `LlmHookAppendTailNote` 適用時に `ProjectedMessage(role: existingTail.role, content: combined, segmentIndex: 2)` を新規生成するため、`images: existingTail.images` を引き継がないと Pre-LLM Hook 発火時に添付画像が消失する。<br>- ② `CanonicalIrProjector.project`（`context_memory.dart:403-411`）は `tailText != null` のときしか Segment 2 メッセージを作らず、`_prepareContextFrame`（`llm_chat_syscall_executor.dart:640`）も `currentUserInput != null` で Step 1 Case A を判定している。画像のみターンや画像再投影ステップを成立させるには Segment 2 有無判定の統一が不可欠である。<br>- ③ `MemoryTurnRecorder.commitInitialUserPromptIfNeeded`（`packages/agent_runtime/lib/src/memory_turn_recorder.dart:76-94`）は `LeadAgent.runTurn`（`process_runner.dart:779`）と `IsolateWorkerHost`（`isolate_worker_host.dart:1471`）の双方から呼ばれる。Step 1 で Segment 2 に実体画像のタイル見積り＋実測 `promptTokens` アンカーが記録された直後、Step 2 で画像が消えてスタブのみになるため、クリア直後に `memory.invalidateTokenAnchor()` を呼ばないと Step 2 以降のトークン推定が数千トークン過大になる。<br>- ④ `LeadAgent.runTurn` の `finally`（`process_runner.dart:1080-1081`）は現在 `dynamicContextSummary` と `currentUserInput` のみを `null` クリアしている。ここで Segment 2 の一時画像スロット（初期入力画像および `sys_mem_pagein` 再投影画像の双方）を無条件クリアしないと、Step 1 失敗・キャンセル時に次ターンへ画像が漏洩する。 |
| **4** | **`sys_mem_pagein` の現行制約と過去画像 Segment 2 再投影境界** | - `buildMemPageinToolSchema` / `buildMemPageinSyscallDefinition`（`packages/agent_drivers/lib/src/memory/workspace_page_freshness_checker.dart:178-299`）は `CapRight.memManage` を要求し（`Stage 2/3 LeadAgent`, `explorer`, `workspace_worker`, `conflict_resolver`, `personaConsult`, `chat:group` で保持、`web_researcher` は非保持）、現在は `required: ['pageId']` かつ `^pg_[0-9]+$` のみを受け付けて `CanonicalToolResultTurn`（`role: tool`）へテキストを返している。<br>- OpenAI Chat Completions / OpenRouter 等の `role: tool` メッセージは画像パーツ非対応であり、かつ Segment 1 の `CanonicalToolResultTurn` に画像バイナリを格納すると以降毎ステップ再送されて案 B の Prefix Cache 保全が崩れる。そのため、`sys_mem_pagein` で `mediaId` を受理した際は、`CanonicalToolResultTurn` にはメタ確認テキストのみを返し、実体バイナリは **次の 1 `sys_llm_chat` ステップの Segment 2 にのみ一時投影してステップ成功直後に自動クリア＋`invalidateTokenAnchor()` する** 方式が必要である。 |
| **5** | **ACP `session/prompt` とグループチャット `GroupChatOrchestrator` の入口・Vision 非対応混在境界** | - `SessionRpcHandlers.onInitialize`（`packages/agent_acp/lib/src/server/session_rpc_handlers.dart:35-39`）は `promptCapabilities: {'embeddedContext': true}` のみで `'image': true` が未宣言。`onSessionPrompt`（同 `L396-402, 1274-1299`）は `extractPromptText` が空文字だと即 `invalidParams` を投げるため画像のみターンが通らない。また `@<personaId>` メンションルーティング（同 `L495-648`）によって `effectiveSession`（および保存先 `contextId`）が切り替わるため、Blob 保存は必ず `effectiveSession` 確定後かつ `ChatTimelineStore.append`（同 `L674`）/ `taskBoundTurnRunner.runTurn`（同 `L692`）より前に行う必要がある。<br>- `ChatRpcHandlers.onGroupChatSend`（`chat_rpc_handlers.dart:121`）と `GroupChatOrchestrator.sendGroupMessage`（`group_chat_orchestrator.dart:260-270`）も非空 `message` / `userText` を必須としており、画像添付引数を持たない。<br>- **重要事実③（グループチャットでの複数ペルソナ投影と Vision 非対応混在）**: `GroupChatOrchestrator`（`group_chat_orchestrator.dart:381-631`）は各参加ペルソナを `SessionKey(speaker, 'chat:group')` で順次起動するが、現在はメンション発言（`L433-443`）でもラウンドロビン `checking_intent`（`L548-559`）でも 1 人の `runPrompt` がエラーを返すと即座に `fatalError = err; stopReason = 'error'; break;` でラウンド全体を異常終了させる。グループ内に Vision 非対応モデルのペルソナが 1 人でも混在すると、ラウンドロビン意図確認で順番が回った瞬間に議論全体がクラッシュするため、非対応の事実を隠蔽（サイレント握りつぶし）せずに非対応候補を安全スキップして他の対応ペルソナとの議論を継続する制御が不可欠である。 |
| **6** | **全 7 LLM ドライバの Wire 形式差と `OllamaDriver` HTTP 400 マッピング境界** | - `OpenAiDriver`（`/v1/responses`）、`OpenAiCompatDriver` 系 3 ドライバ（`openrouter`, `nous-portal`, `openai-compat` `/chat/completions`）、`GeminiDriver`（`v1beta` `contents[].parts` + `cachedContent` 400 フォールバック）、`OllamaDriver`（`local-ollama`, `ollama-cloud` `/api/chat`）はすべて `ProjectedMessage.content` を単一 String としてシリアライズしている。<br>- `ModelCatalogService`（`model_catalog_service.dart:255-451`）は既に OpenRouter / Nous Portal の `architecture` オブジェクトおよび Ollama `/api/tags` の `capabilities` 配列をパースしており、追加 HTTP リクエスト `0` 回で `supportsVision` を採取可能である。また `OllamaMetadataClient`（`ollama_metadata_client.dart`）は 10 分間の `/api/show` 正キャッシュを共有している。<br>- `LlmHttpTransport.mapHttpError`（`llm_http_transport.dart:224-251`）において、`OllamaDriver` は `mapBadRequestAndServerError: false` を渡しているため現行では HTTP 400 が `HTTP_400` になる。画像付きリクエスト時の 400 / 422 を `EPROVIDER: VISION_NOT_SUPPORTED`（`recoverable: false`、リトライ `0` 回）へ正規化する際は、このフラグより画像エラー判定を優先させる必要がある。 |

---

## 4. 不確実性の仕分け（区分 A / 区分 B）

### 4.1 利用者判断が必要な未決事項（区分 B）の有無

- **未解決の区分 B**: **`0` 件**。
- **判定理由**:
  - 本プランでは `90_status.md` にて「おまかせ合意: 未指定」であるため、目的・範囲・期待結果・維持条件を変える選択肢が残っていないかを厳密に点検した。
  - 利用者との事前合意により、① ミッションと今回実装範囲（Phase 1 全範囲 ＋ Phase 1.5 ① `sys_mem_pagein` 画像再投影 ＋ Phase 1.5 ② `group_chat_send` 画像対応）、② `SessionKey.contextId` スコープの Blob 管理とクオータ（`100 MiB / 50 枚`）、③ 案 B の寿命・セキュリティ制限値・EXIF 無劣化除去・Vision 非対応時の明示エラー方針、④ 後続移管項目（EXIF ピクセル回転、Phase 2 スクリーンショット syscall）および対象外項目（CLI / Web UI フロントエンド、外部有償クラウド API への実課金ライブ通信テスト）がすべて一意に確定しており、要求間の矛盾や判断待ち項目は存在しない。
  - 利用者から速度・レイテンシ等の新規性能改善目標は要求されていないため、合意にない非機能数値目標の新設も行わない。

### 4.2 調査・設計工程（`PT-01` `fm-dev-cheatsheet` / `PT-03` `fm-dev-architect`）で確定・反映する技術境界条件（区分 A）

1. **`A-01`（並列調査 `PT-01` によるプロバイダ一次仕様の裏取り反映）**: `board_1797308068088.md` §7.3 で残検証とされていた ① OpenAI Responses API `/v1/responses` の `input_image`（`image_url` の型・data URL 形式）、② OpenRouter / OpenAI-Compat `image_url` と `architecture.input_modalities`、③ Gemini `v1beta` `inlineData` と `cachedContents` 併用時の制約、④ Ollama `/api/chat` の `images` raw base64 形式および `/api/tags`・`/api/show` の `capabilities` での `"vision"` 判定、⑤ 512px タイル見積り式の一次根拠は、並列実行中の `PT-01`（`docs/cheatsheet/llm_vision_multimodal.md`）の調査結果を `PT-03`（`40_specification.md`）の Wire 仕様へ正確に反映すること。
2. **`A-02`（Ring 0 純度 `E3-1` と `contextId` 衝突ゼロエンコードの配置）**: `ImageAttachmentRef`, `MediaBlobStore` 抽象 IF（＋`Noop`/`InMemory`）, `VisionCapability` は `packages/agent_kernel`（`dart:io` および `agent_domain` 非依存）に配置し、ホスト I/O を伴う `FileMediaBlobStore` は `packages/agent_drivers` に配置すること。`contextId` から単一ディレクトリ名への変換は `SessionKey.encodedFileStem` と同等の `<safePrefix>__<sha256_12>` 規則（`sanitizeSinglePathSegment` 準拠で `.` / `..` / 区切り文字 / 末尾ドットを完全排除）を用い、パストラバーサルと文字置換衝突を同時にゼロにすること。
3. **`A-03`（スナップショット赤字化および Dirty Swap における `images` 保全）**: `SessionSnapshotStore` の `redactTurnPreservingSignatures` および `DirtyPageSwapper.buildDirtySwapRecord` / `DirtySwapRecord` で `CanonicalUserTurn.images` を欠落なく引き継ぎ（自由テキスト `caption` のみ `SecretRedactor.redactString` を適用し、`mediaId` / `sha256` / `mimeType` / 寸法 / `exifOrientation` は不変保持）、スナップショット復元後や Dirty Swap 退避後でも `sys_mem_pagein` による過去画像再投影と所属検証が動作すること。
4. **`A-04`（Segment 2 一時画像スロットの二系統または統合管理と 4 契約ガード）**: 当ターン Step 1 の新規ユーザー入力画像と、`sys_mem_pagein` によって Step N（N >= 1）のツール実行中に予約され **次の Step N+1 のみ** Segment 2 で投影される再投影画像について、Step 1 の `commitInitialUserPromptIfNeeded`（新規画像を Segment 1 へコミットしてクリア）と Step N+1 完了直後の再投影画像クリア（Segment 1 へ重複ユーザーターンを作らず Segment 2 スロットのみクリア＋`invalidateTokenAnchor()`）が互いに干渉せず、`runTurn`（および必要に応じ Ring 3 ループ）の `finally` で確実に両方クリアされる状態遷移を設計すること。また Step 2+ で `_prepareContextFrame` の `pendingPageDelta`（Case B）が発生した際も Segment 1 の単調増加（KV Prefix Cache 不変）を壊さないこと。
5. **`A-05`（`sys_mem_pagein` の後方互換スキーマとコンテキスト所属検証）**: 既存の `sys_mem_pagein({"pageId": "pg_XXXX"})` 呼び出しを 100% 維持したまま、過去画像指定（例: `mediaId` パラメータ、または明確な排他バリデーション）を受け付けるスキーマとし、呼び出し元プロセスの自コンテキスト履歴（Segment 1 `CanonicalUserTurn.images` または自セッション `DirtySwapBackend` の `DirtySwapRecord.images`）に存在する `mediaId` のみを許可する Fail-Closed 認可を設計すること。
6. **`A-06`（グループチャットの未読画像受け渡しと Vision 非対応混在制御）**: `GroupChatOrchestrator.sendGroupMessage` から `ActorSessionManager.runPrompt` / `LeadAgent.runTurn` へ未読投稿画像の `List<ImageAttachmentRef>`（1 ステップ上限 4 枚保護込み）を渡す経路と、参加ペルソナが `VISION_NOT_SUPPORTED` となった場合に①ラウンドロビン `checking_intent` ではラウンド全体を落とさず非対応候補を安全スキップし、②複数参加者の一部のみ非対応の場合も明示通知を残して対応ペルソナでの議論を継続し、③有効な Vision 対応応答者が 0 人の場合のみ明示エラー／`system_notice` で停止する状態機械を設計すること。
7. **`A-07`（純 Dart コンテナチャンク走査の DoS 防御）**: PNG / JPEG / WebP のマジックバイト検証・寸法抽出・無劣化メタデータチャンク除去において、不正なチャンク長・無限ループマーカー・切り詰めデータに対して境界外アクセスや過大ループを起こさず定数メモリ・線形時間で即 `EINVAL: INVALID_IMAGE_FORMAT` を返す純 Dart パーサ／ストリッパを設計すること。
8. **`A-08`（送信直前バイナリ解決と監査ログ base64 0 B 保証）**: `LlmChatSyscallExecutor` が `MediaBlobStore` から `Uint8List` を解決して `LlmChatRequest` に渡す際、`AuditLogger`（`llm_io.jsonl` の `requestDebug` および `syscalls.jsonl`）、ACP `session/update`、`ChatTimelineEntry`、例外メッセージのいずれにも base64 文字列や生バイト配列がシリアライズされない構造的分離を設計すること。
