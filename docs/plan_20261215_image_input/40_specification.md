# 40_specification.md — 全体アーキテクチャ・横断契約・設計 ID マップ（Agent Kernel 画像入力＆仮想コンテキストメモリ管理拡張）

- **プラン**: `docs/plan_20261215_image_input/`（`Full`） / **基準版**: Git `HEAD` `8c8265d8a046d1d838d0eae5473ab67412ee39fe`
- **入力正本**: [30_requirement.md](./30_requirement.md)（[10_claim.md](./10_claim.md), [20_app_requirement.md](./20_app_requirement.md), [board_1797308068088.md](./board_1797308068088.md)） / **裏取り**: [llm_vision_multimodal.md](../cheatsheet/llm_vision_multimodal.md) / **進捗正本**: [90_status.md](./90_status.md)
- **分割詳細仕様書マップ**:
  1. [42_spec_ir_memory_and_pagein.md][42_ir] — Ring 0 IR・`[D-817]` スナップショット／Dirty Swap 互換・案 B 単一ステップ投影＆4 ガード・512px タイル見積り・`sys_mem_pagein` 再投影（`REQ-01`, `REQ-03`, `REQ-04`：`[D-1701]`, `[D-1708]`, `[D-1703]`, `[D-1711]`）
  2. [42_spec_blob_validation_and_exif.md][42_blob] — `SessionKey.contextId` スコープ `FileMediaBlobStore`・OOM 防止 base64 検証・純 Dart 無劣化 EXIF 除去＆`Orientation` 抽出・`SecretRedactor` ＆ base64 `0` B 境界（`REQ-02`, `REQ-05`：`[D-1702]`, `[D-1709]`, `[D-1704]`, `[D-1710]`）
  3. [42_spec_drivers_vision_and_acp_chat.md][42_drv] — 全 7 ドライバ Wire 投影・2 段 Vision 判定・ACP `session/prompt` ＆ `group_chat_send` 画像対応・Pure-Wire／AOT 維持（`REQ-06`〜`REQ-09`：`[D-1705]`, `[D-1712]`, `[D-1706]`, `[D-1713]`, `[D-1707]`）

---

## 1. アーキテクチャ全体像・7 パッケージ境界と主要採用判断

7 パッケージ依存 DAG と Pure-Wire 純度（`E3-1`〜`E3-5`、[docs/architect.md](../architect.md)）および「新規外部 Pub 依存・画像 FFI 追加 `0` 件」を維持して `REQ-01`〜`REQ-09` を実現する。

```mermaid
flowchart LR
  subgraph ACP["packages/agent_acp"]
    SRH["SessionRpcHandlers [D-1706]"]
    CRH["ChatRpcHandlers [D-1713]"]
    MAP["AcpEventMapper (0 B b64) [D-1710]"]
  end

  subgraph RT["packages/agent_runtime"]
    GCO["GroupChatOrchestrator [D-1713]"]
    ASM["ActorSessionManager + TaskBoundTurnRunner"]
    LA["LeadAgent + MemoryTurnRecorder [D-1703]"]
  end

  subgraph DRV["packages/agent_drivers"]
    ING["InlineImageIngestor + PureDartImageSanitizer [D-1709][D-1704]"]
    FBS["FileMediaBlobStore (.agent_os/media/<ctx>/) [D-1702]"]
    PGI["sys_mem_pagein (pageId | mediaId) [D-1711]"]
    LCE["LlmChatSyscallExecutor + VisionResolver + 7 Drivers [D-1705][D-1712]"]
    SNAP["SessionSnapshotStore + JsonlDirtySwapStore [D-1708]"]
  end

  subgraph DOM["packages/agent_domain (0 dart:io)"]
    SK["SessionKey.encodeContextDirectoryName [D-1702]"]
    CTE["ChatTimelineEntry.metadata.images [D-1706]"]
  end

  subgraph KRN["packages/agent_kernel (Ring 0 — 0 dart:io / 0 agent_domain)"]
    IR["ImageAttachmentRef + MediaBlobStore IF + VisionCapability [D-1701]"]
    VCM["VirtualContextMemory (2-slot Tail) + Projector + TokenEstimator [D-1703]"]
  end

  SRH & CRH --> ING --> FBS
  SRH --> ASM --> LA --> VCM
  CRH --> GCO --> ASM
  LA --> PGI & LCE
  PGI & LCE --> FBS & VCM
  FBS --> SK & IR
  SNAP --> VCM & IR
  LA --> MAP
```

1. **案 B 単一ステップ投影＋`sys_mem_pagein` 再投影（`[D-1703]`, `[D-1711]`）**: 新規画像は Step 1、過去画像は `sys_mem_pagein` 直後の 1 ステップのみ `EphemeralTailSegment`（`currentUserImages` / `pagedInImages` 2 スロット分離）で投影し、Segment 1 は `[ImageRef <mediaId>: ...]` 文字列のみとする（Segment 1 常駐案は課金・肥大化、`role: tool` 画像案は互換欠如・Prefix Cache 破壊のため不採用）。
2. **`SessionKey.contextId` スコープ格納（`[D-1702]`）**: `<stateRootDir>/.agent_os/media/<encodedContextId>/<sha256>.<ext>`（`<safePrefix>__<sha256_12>`）により、1:1／Mode A／カードの物理隔離と `chat:group` ゼロコピー共有・台帳レス `100 MiB / 50 枚` バッチクオータを両立する（`<safeSessionId>` 単位案はグループ重複保存のため不採用）。
3. **純 Dart 無劣化チャンク除去＋`Orientation` 注記（`[D-1704]`, `[D-1709]`）**: `base64Decode` 前の文字数上限（`6,990,508` chars/枚）で OOM を防ぎ、再エンコード無しで PNG/JPEG/WebP の EXIF/XMP/コメントを除去し `Orientation (2..8)` を注記する（物理回転は外部依存・劣化回避のため後続移管）。
4. **OpenAI `"detail": "high"` 明示と 2 段 Vision 判定（`[D-1705]`, `[D-1712]`）**: `gpt-5.5`〜`gpt-6-astra` の `"auto" == "original"`（19,661 tokens/枚）爆発を `"detail": "high"` で防ぎ 512px タイル見積り（上限 `2,805` tokens）と整合させる。Vision 判定はカタログ／Ollama 10 分 `showPayload` 直接参照（`thinkingNegativeUntilUtc` 非干渉）による事前 `EINVAL` と、未知モデル 400/422・画像拒否本文付き 400/422/Ollama 500/NDJSON エラーの `EPROVIDER: VISION_NOT_SUPPORTED`（リトライ `0` 回）正規化で行い、既知 `supported` モデルの無関係 400 は保護する。

---

## 2. 横断優先順位・副作用境界・失敗／状態失効時の振る舞い（単一正本）

1. **優先順位**:
   - **Vision Capability（`[D-1712]`）**: ① `ModelCatalogService` 採取値（追加 HTTP `0` 回） ＞ ② `OllamaMetadataClient.resolveVisionCapability`（10 分 `showPayload['capabilities']`） ＞ ③ 静的ファミリ表 ＞ ④ `unknown`（送信後第 2 段正規化）。
   - **`pendingPageDelta` と Hook（`[D-1703]`）**: Step 1 未コミット時（`hasInitialUserTurnPending == true`、画像のみターン含む）は **Case A**（Segment 2 合流）、Step 2+（`sys_mem_pagein` 再投影ステップ含む）は **Case B**（Segment 1 末尾単調追記）。`LlmHookAppendTailNote` は Segment 2 の `images` を保持する。
2. **副作用許容境界（Fail-Closed 無汚染：`[D-1702]`, `[D-1706]`, `[D-1709]`, `[D-1713]`）**:
   - `session/prompt`（`effectiveSession` 確定直後）および `group_chat_send`（排他確認直後）とも、**`ChatTimelineStore.append`・イベント発火・メモリ更新・LLM 送信より前**に全画像の文字数／デコード／コンテナ検証・EXIF 除去・バッチクオータ判定・アトミック保存を完了する。失敗時はタイムライン `0` 件・新規 Blob（`.tmp` 含む）`0` 個・履歴汚染 `0` 件・LLM `0` 回で即エラー返却する。
3. **失敗・キャンセル・状態失効時の振る舞い**:
   - **失敗／キャンセル・アンカー失効（`[D-1703]`）**: `LeadAgent.runTurn` ＆ `IsolateWorkerHost` 子終了の `finally` で `clearAllEphemeral()` を無条件実行し、Step 1 画像コミット直後および `sys_mem_pagein` 再投影ステップ成功直後に必ず `memory.invalidateTokenAnchor()` を呼ぶ。
   - **モデル切替／Resume ／ Dirty Swap ／ Blob 外部削除（`[D-1708]`, `[D-1711]`）**: Segment 1 はテキストスタブのみのため、非 Vision モデル切替後や Blob 外部削除後の Resume でも通常テキスト対話は非クラッシュで継続する。Dirty Swap 後も `DirtySwapRecord.images` で所属確認が機能し、Blob 欠損時に `sys_mem_pagein`（または送信直前 `readBlob`）が呼ばれた時点でのみ `ENOENT: MEDIA_BLOB_NOT_FOUND` を返す。
   - **グループチャット非 Vision 混在（`[D-1713]`）**: 画像無断破棄は禁止し、① `checking_intent` では非消費スキップ、② 複数候補の一部非対応時は `system_notice` 記録＋対応ペルソナ継続、③ 有効応答者 `0` 人時は `stopReason: 'error'`（`VISION_NOT_SUPPORTED`）＋`system_notice` で停止する。

---

## 3. パッケージ別変更・新設ファイル全体マップ（外部依存・FFI 追加 `0` 件）

`agent_wire`・`agent_workbench` の製品コードおよび全 `pubspec.yaml` 依存は変更しない。

| パッケージ / パス | 区分 | 変更責務と純度境界 |
| :--- | :---: | :--- |
| `packages/agent_kernel/lib/{agent_kernel.dart,src/{context_memory.dart,llm_driver.dart},src/memory/{media_types.dart,page_types.dart,token_estimator.dart,dirty_page_swapper.dart}}` | 新設・拡張 | `ImageAttachmentRef`, `MediaBlobStore` IF, `VisionCapability`、2 スロット Tail、スタブ投影、512px タイル見積り、`LlmChatRequest.resolvedImages`、`DirtySwapRecord.images`（`E3-1` 厳守、`[D-1701]`, `[D-1703]`, `[D-1705]`, `[D-1708]`）。 |
| `packages/agent_domain/lib/src/session_key.dart` | 拡張 | `SessionKey.encodeContextDirectoryName`（`<safePrefix>__<sha256_12>`、`dart:io` `0` 件、`[D-1702]`）。 |
| `packages/agent_drivers/lib/{agent_drivers.dart,llm_drivers.dart,src/media/{file_media_blob_store.dart,inline_image_ingestor.dart,pure_dart_image_sanitizer.dart}}` | 新設・export | `FileMediaBlobStore`（`stateRootDir`・symlink 拒否・`100 MiB/50 枚`）、OOM 防御 base64 検証、純 Dart PNG/JPEG/WebP 検証＆無劣化 EXIF 除去＆`Orientation` パーサ（`[D-1702]`, `[D-1704]`, `[D-1709]`）。 |
| `packages/agent_drivers/lib/src/{session/{session_snapshot_store.dart,chat_timeline_store.dart},memory/{jsonl_dirty_swap_store.dart,workspace_page_freshness_checker.dart}}` | 拡張 | スナップショット・Dirty Swap・Timeline の `images` 構造化保護＆`caption` 赤字化、`sys_mem_pagein` `mediaId` 再投影＆所属認可（`[D-1708]`, `[D-1710]`, `[D-1711]`）。 |
| `packages/agent_drivers/lib/src/llm/{vision_capability_resolver.dart,llm_chat_syscall_executor.dart,llm_http_transport.dart,model_catalog_service.dart,ollama_metadata_client.dart,openai_driver.dart,open_ai_compat_driver.dart,gemini_driver.dart,ollama_driver.dart}` | 新設・拡張 | 送信直前 `readBlob`、`requestDebug` メタ記録、全 7 ドライバ Wire 投影（OpenAI `"detail": "high"` 等）、2 段 Vision 判定＆エラー正規化（`[D-1703]`, `[D-1705]`, `[D-1710]`, `[D-1712]`）。 |
| `packages/agent_runtime/lib/src/{kernel_bootstrap.dart,bootstrap/bootstrap_config.dart,memory_turn_recorder.dart,process_runner.dart,actor_session_manager.dart,task_bound_turn_runner.dart,worker/isolate_worker_host.dart,prompts/agent_prompts.dart,chat/group_chat_orchestrator.dart}` | 拡張 | `FileMediaBlobStore` / `ModelCatalogService` 配線（`WebResearcher` 遮断）、Step 1 コミット＆再投影自動クリア＋`invalidateTokenAnchor()`、`finally` クリア、グループ未読画像投影＆非 Vision 状態機械（`[D-1702]`, `[D-1703]`, `[D-1711]`〜`[D-1713]`）。 |
| `packages/agent_acp/lib/src/{acp_server.dart,acp_event_mapper.dart,server/{session_rpc_handlers.dart,chat_rpc_handlers.dart}}` | 拡張 | `initialize` `image: true`、`session/prompt` ＆ `group_chat_send` 無汚染画像受理、Timeline 記録、`AcpEventMapper` タイトル（`E3-3` `stdout` 純度、`[D-1706]`, `[D-1710]`, `[D-1713]`）。 |

---

## 4. 設計 ID 一覧（`D-1701` 〜 `D-1713`）と `REQ-01` 〜 `REQ-09` 対応表

### 4.1 設計 ID マップ（全 13 件一意・行頭定義正本はリンク先 `42_spec_*.md`）

| 設計 ID | 設計項目要約 | 対応 REQ | 正本 |
| :---: | :--- | :---: | :--- |
| `[D-1701]` | Ring 0 画像メタ型（`ImageAttachmentRef`, `MediaBlobStore`, `VisionCapability`）と 2 スロット IR | `REQ-01`, `REQ-03`, `REQ-04` | [42_ir] §1 |
| `[D-1702]` | `SessionKey.contextId` エンコーダと `FileMediaBlobStore`（`stateRootDir`・symlink 拒否・`100 MiB/50 枚`・隔離） | `REQ-02` | [42_blob] §1 |
| `[D-1703]` | 案 B 単一ステップ投影・`[ImageRef]`/`[ImageNote]` スタブ・4 契約ガード・512px タイル見積り | `REQ-03`, `REQ-04` | [42_ir] §3 |
| `[D-1704]` | 純 Dart コンテナ検証・無劣化 EXIF/メタ除去（PNG/JPEG/WebP）＆ `Orientation` (`0x0112`) パーサ | `REQ-05` | [42_blob] §3 |
| `[D-1705]` | `LlmChatSyscallExecutor` 送信直前 Blob 解決と全 7 ドライバ Wire 投影（OpenAI `"detail": "high"`） | `REQ-06` | [42_drv] §1 |
| `[D-1706]` | ACP `initialize` (`image: true`)・`session/prompt` 画像抽出・ルーティング後無汚染保存・Timeline | `REQ-07` | [42_drv] §3 |
| `[D-1707]` | 7 パッケージ Pure-Wire（`E3-1`〜`E3-5`）・外部依存/FFI ゼロ・非回帰・単体 AOT 3 `.exe` ＆ `web:check` | `REQ-09` | [42_drv] §5 |
| `[D-1708]` | `[D-817]` スナップショット互換（`schemaVersion == 1`・`redactTurnPreservingSignatures`・欠損 Resume）＆ Dirty Swap | `REQ-01`, `REQ-04`, `REQ-05` | [42_ir] §2 |
| `[D-1709]` | インライン base64 検証（`uri`/`data:` 拒否・`6,990,508` chars OOM 拒否・4 枚/`12 MiB`・`4096px`/`16MP`/`20:1`） | `REQ-05` | [42_blob] §2 |
| `[D-1710]` | `SecretRedactor` 構造化保護と全監査ログ・ACP 通知・Timeline・エラー応答での base64 `0` B 保証 | `REQ-01`, `REQ-05`〜`REQ-08` | [42_blob] §4 |
| `[D-1711]` | `sys_mem_pagein` 過去画像単一ステップ再投影・`CapRight.memManage`＋自コンテキスト所属認可・`pg_XXXX` 互換 | `REQ-04` | [42_ir] §4 |
| `[D-1712]` | 2 段 Vision 判定（カタログ HTTP 0 回・Ollama `showPayload` 直接参照・事前 `EINVAL`・400/422/500 `EPROVIDER` 正規化） | `REQ-06` | [42_drv] §2 |
| `[D-1713]` | グループチャット `group_chat_send` 画像対応・`chat:group` 無汚染保存・未読画像投影・非 Vision 状態機械 | `REQ-08` | [42_drv] §4 |

### 4.2 `REQ-01` 〜 `REQ-09` 逆引き対応表（`90_status.md` 転記用）

| REQ ID | 対象設計 ID | 確認手順 |
| :---: | :--- | :--- |
| `REQ-01` | `D-1701`, `D-1708`, `D-1710` | [42_ir] §5 |
| `REQ-02` | `D-1702` | [42_blob] §5 |
| `REQ-03` | `D-1701`, `D-1703` | [42_ir] §5 |
| `REQ-04` | `D-1701`, `D-1703`, `D-1708`, `D-1711` | [42_ir] §5 |
| `REQ-05` | `D-1704`, `D-1708`, `D-1709`, `D-1710` | [42_blob] §5 |
| `REQ-06` | `D-1705`, `D-1710`, `D-1712` | [42_drv] §6 |
| `REQ-07` | `D-1706`, `D-1710` | [42_drv] §6 |
| `REQ-08` | `D-1710`, `D-1713` | [42_drv] §6 |
| `REQ-09` | `D-1707` | [42_drv] §6 |

---

## 5. 後続移管・対象外の非復活確認と未解決事項

- **後続移管・対象外**: [30_requirement.md](./30_requirement.md) §1 で分離済みの「EXIF ピクセル回転」「Phase 2 スクリーンショット syscall」「CLI / Web UI 画像フロントエンド」「外部 URI フェッチ・有償クラウド課金ライブ試験」は必須条件へ復活させない。
- **未解決の設計判断**: **`0` 件**（`fm-dev-taskplanner` による WP 分解および `fm-dev-reviewer` レビューへ即進行可能）。

[42_ir]: ./42_spec_ir_memory_and_pagein.md
[42_blob]: ./42_spec_blob_validation_and_exif.md
[42_drv]: ./42_spec_drivers_vision_and_acp_chat.md
