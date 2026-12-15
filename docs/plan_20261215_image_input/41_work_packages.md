# 41_work_packages.md — ワークパッケージ計画・排他ファイル所有権・依存 DAG・完了確認手順（Agent Kernel 画像入力＆仮想コンテキストメモリ管理拡張）

- **プラン**: `docs/plan_20261215_image_input/`（区分: `Full`、`worklog: disabled`）
- **基準ソース版**: Git `HEAD` `8c8265d8a046d1d838d0eae5473ab67412ee39fe`（`jj @-`: `oqqxwqwz 8c8265d8`、未コミット製品変更 `0` 件、既存 `*_test.dart` `125` 件）
- **入力正本**:
  - 要求・受入条件・検証範囲: [30_requirement.md](./30_requirement.md)（`REQ-01` 〜 `REQ-09`、検証区分 `E1` / `E2` / `E3`、`EX` `0` 件）
  - 全体構造・横断契約・変更影響マップ: [40_specification.md](./40_specification.md)
  - 詳細仕様①（Ring 0 IR・`[D-817]` スナップショット／Dirty Swap 互換・案 B 単一ステップ投影＆4 ガード・512px タイル見積り・`sys_mem_pagein` 再投影）: [42_spec_ir_memory_and_pagein.md](./42_spec_ir_memory_and_pagein.md)（`[D-1701]`, `[D-1708]`, `[D-1703]`, `[D-1711]`）
  - 詳細仕様②（`SessionKey.contextId` スコープ `FileMediaBlobStore`・OOM 防止 base64 検証・純 Dart 無劣化 EXIF 除去＆`Orientation`・`SecretRedactor` ＆ base64 `0` B 境界）: [42_spec_blob_validation_and_exif.md](./42_spec_blob_validation_and_exif.md)（`[D-1702]`, `[D-1709]`, `[D-1704]`, `[D-1710]`）
  - 詳細仕様③（全 7 LLM ドライバ画像 Wire 投影・2 段構え Vision 判定・ACP `session/prompt` ＆ `group_chat_send` 画像対応・Pure-Wire／AOT 維持）: [42_spec_drivers_vision_and_acp_chat.md](./42_spec_drivers_vision_and_acp_chat.md)（`[D-1705]`, `[D-1712]`, `[D-1706]`, `[D-1713]`, `[D-1707]`）
  - 一次仕様裏取りチートシート: [llm_vision_multimodal.md](../cheatsheet/llm_vision_multimodal.md)
- **進捗管理正本**: [90_status.md](./90_status.md)

> [!IMPORTANT]
> - 優先順位・副作用許容境界（Fail-Closed 無汚染）・状態失効／失敗時の振る舞い・各ドライバ Wire およびコンテナ無劣化除去の判断規則の単一正本は [40_specification.md](./40_specification.md) §2 および各 `42_spec_*.md` の該当設計 ID（`[D-1701]`〜`[D-1713]`）に置く。本計画書では判断規則を独自表現に書き直さず、正本仕様箇所への参照と各 WP の作業境界・実施手順・確認条件を定義する。
> - 各 WP（最終統合検証 `WP-7` を含む）の完了条件は要求に対する作業結果の確認であり、**それ自体で `REQ-01`〜`REQ-09` の `Acceptance: pass` を確定するものではない**。全 WP 完了後、Lv.2 `implement` leader は独立した `fm-dev-acceptance` 専門役へ成果版と証跡（`E1` / `E2` / `E3`）を引き渡して受け入れ判定を受けること。

---

## 1. WP 分割方針・段階別コンパイル成立性・依存 DAG・排他ファイル所有権

### 1.1 分割方針と各段階の単独コンパイル＆テスト成立性（全 7 WP 構成）

7 パッケージ依存 DAG（`agent_wire -> agent_kernel -> agent_domain -> agent_drivers -> agent_runtime -> agent_acp`、`agent_workbench -> agent_wire`）を下位から上位へ素直に積み上げ、すべての WP 完了時点で **リポジトリ全体の `dart analyze`（`0 issues`）と当該パッケージの全自動テストが単独でグリーンになる** 7 WP 構成とする。

1. **下位 TCB・ドメイン基盤の先行確定（`WP-1`: `agent_kernel` + `agent_domain`）**:
   - 後続の全ドライバ・ランタイム・ACP 層が共通参照する Ring 0 型（`ImageAttachmentRef`, `MediaBlobStore` IF, `InMemoryMediaBlobStore` / `NoopMediaBlobStore`, `VisionCapability`）、2 スロット分離 `EphemeralTailSegment`（`currentUserImages` / `pagedInImages`）、`CanonicalUserTurn.images`、`ProjectedMessage.images`、`CanonicalIrProjector` スタブ＆Segment 2 投影、`TokenEstimator` 512px タイル見積り、`DirtySwapRecord.images`、`LlmChatRequest.resolvedImages`、および `SessionKey.encodeContextDirectoryName` を最初に確定する。
   - 追加コンストラクタ・メソッド引数（`ProjectedMessage.images`, `DirtySwapRecord.images`, `VirtualContextMemory.appendUserTurn(images)`, `LlmChatRequest.resolvedImages` / `preflightVisionCapability`）はすべて既定値付きの任意名前付き引数とし、かつ既存テストで `const` 呼び出しが存在する **`CanonicalUserTurn`** は無名コンストラクタを `const CanonicalUserTurn({required this.text})`（引数追加なし・`images = const []`）のまま維持して画像付き構築用に名前付きコンストラクタ **`CanonicalUserTurn.withImages(...)`**（`List.unmodifiable` 強制）を分離するため（`RV-001`）、上位パッケージ（`agent_drivers`, `agent_runtime`, `agent_acp`）および変更禁止の既存テスト 125 件を 1 箇所も壊さず単独コンパイル・テストが通過する。
2. **共有作業ツリーで 100% 排他並列実行可能な 2 本の `agent_drivers` ストリーム（`WP-2` || `WP-3`）**:
   - 中間パッケージ `agent_drivers`（製品変更 18 ファイル）を、相互依存ゼロ・編集ファイル重複 **`0` 件（バレル export ファイルを含む）** の 2 ストリームに分割する：
     - **`WP-2`（メディア・永続化・`sys_mem_pagein` ドライバ層）**: `src/media/{file_media_blob_store,pure_dart_image_sanitizer,inline_image_ingestor}.dart`、`src/session/{session_snapshot_store,chat_timeline_store}.dart`、`src/memory/{jsonl_dirty_swap_store,workspace_page_freshness_checker}.dart`、およびバレル **`lib/agent_drivers.dart`**（`src/media/*` の export 追加のみ）。
     - **`WP-3`（全 7 LLM プロバイダ画像 Wire・`LlmChatSyscallExecutor`・2 段 Vision 判定層）**: `src/llm/{vision_capability_resolver,model_catalog_service,ollama_metadata_client,llm_http_transport,llm_chat_syscall_executor,openai_driver,open_ai_compat_driver,gemini_driver,ollama_driver}.dart`、およびバレル **`lib/llm_drivers.dart`**（`src/llm/vision_capability_resolver.dart` の export 追加のみ）。
   - **バレル export 非衝突と相互非依存の根拠**: 現行 `packages/agent_drivers/lib/agent_drivers.dart` の 8 行目には既に `export 'llm_drivers.dart';` が存在するため、`WP-3` は `llm_drivers.dart` のみを更新すれば自動的に `package:agent_drivers/agent_drivers.dart` からも `VisionCapabilityResolver` が公開され、`agent_drivers.dart` に触れる必要がない。さらに `WP-3` の `LlmChatSyscallExecutor` は `WP-1`（`agent_kernel`）の抽象 `MediaBlobStore` / `ImageAttachmentRef` / `VisionCapability` のみを参照し（テストも `InMemoryMediaBlobStore` で完結）、`WP-2` の `FileMediaBlobStore` 等を import しないため、`WP-2` と `WP-3` は共有作業ツリー上で同時並列に実装・テストできる。
3. **上位ランタイム統合（`WP-4`: `agent_runtime`）**:
   - `WP-2` と `WP-3` の合流後、`KernelBootstrap` / `KernelBootstrapConfig` 配線（`WebResearcher` 隔離含む）、`MemoryTurnRecorder`（Guard 3：Step 1 コミット＆`pagedInImages` 1 ステップ自動クリア＋`invalidateTokenAnchor()`）、`LeadAgent` / `IsolateWorkerHost`（Guard 4：`finally` `clearAllEphemeral()`）、`ActorSessionManager` / `TaskBoundTurnRunner`、`AgentPrompts`、および `GroupChatOrchestrator`（`chat:group` 無汚染保存・`lastCommittedImageIndexByPersona` 分離による未読画像投影・非 Vision 混在状態機械：`RV-002`）を統合する。`runTurn` / `runPrompt` / `sendGroupMessage` の拡張引数は既定値付きとし、かつ **`AgentTurnStartedEvent`** は無名コンストラクタを `const`（引数追加なし）のまま維持して **`AgentTurnStartedEvent.withImages(...)`** を分離するため（`RV-001`）、`WP-5` 着手前でも `agent_acp`（既存テスト含む）が `0 issues` でコンパイル通過する。
4. **ACP サーバー統合（`WP-5`: `agent_acp`）**:
   - `AcpServer`（共有 `ModelCatalogService` 配線）、`SessionRpcHandlers`（`initialize` `image: true`、`session/prompt` 画像抽出＆メンションルーティング確定後・副作用前の無汚染検証保存、`ChatTimelineEntry` メタ記録）、`ChatRpcHandlers`（`_fm_agent_os/group_chat_send` 画像受理＆エラー返却）、および `AcpEventMapper`（`sys_mem_pagein` `mediaId` タイトル・base64 `0` B 保証）を統合する。
5. **確定実装との照合に基づく現行ドキュメント As-Built 同期（`WP-6`）**:
   - 全製品実装（`WP-1`〜`WP-5`）完了後、`docs/` 直下の現行文書に確定済み仕様のみを反映する規律に従い、現行文書と 1 件ずつ照合した更新対象 7 文書（`README.md`, `README.en.md`, `docs/architect.md`, `docs/ref_kernel.md`, `docs/reference.md`, `docs/feature.md`, `docs/cheatsheet/acp_protocol.md`）を同期する（今回 `対象外` である CLI / Web UI フロントエンド仕様書 `docs/ref_cli.md` / `docs/ref_app.md` は非変更維持）。
6. **独立テスト専門役による最終統合検証・単体 AOT 3 `.exe` 再ビルド・実デーモン `E2` 観測・`55_verification_report.md` 作成（`WP-7`: `fm-dev-tester`）**:
   - `fm-dev-tester` が `web:check`、全 7 パッケージ `dart analyze`、`mise run build`（3 AOT `.exe` 再生成）、全 7 パッケージ `dart test`（既存 125 件＋新規 11 件＝計 136 件、`E3-1`〜`E3-5` 含む）、ローカルループバック HTTP モック LLM ＋ 実デーモンプロセス（`dart run` およびクリーン `PATH` `build/agent_os_daemon.exe`）での `E2` 実機観測、`E3` 構造・依存・文書照合、および [55_verification_report.md](./55_verification_report.md) 作成を実施する。

### 1.2 実行依存 DAG（Mermaid フローチャート）

```mermaid
flowchart LR
  BASE["基準版 Git HEAD<br/>8c8265d8... (既存 test 125 件)"]

  WP1["WP-1 (fm-dev-develop)<br/>agent_kernel & agent_domain 基盤<br/>IR・2-slot Tail・Projector・512px見積り<br/>DirtySwapRecord & SessionKey contextDir<br/>[D-1701, D-1702§1.1, D-1703, D-1705§1.1, D-1708]"]

  subgraph PARALLEL["共有作業ツリー完全並列可 (バレル含めファイル重複 0 件)"]
    WP2["WP-2 (fm-dev-develop)<br/>agent_drivers メディア・永続・pagein 層<br/>FileMediaBlobStore・OOM検証・純Dart EXIF除去<br/>Snapshot/DirtySwap/Timeline赤字化・sys_mem_pagein<br/>(agent_drivers.dart 所有)<br/>[D-1702, D-1704, D-1708..1711]"]
    WP3["WP-3 (fm-dev-develop)<br/>agent_drivers LLM Wire & Vision 2段判定層<br/>全7ドライバ画像Wire (OpenAI detail:high)<br/>LlmChatSyscallExecutor Guard1/2 & VisionResolver<br/>(llm_drivers.dart 所有)<br/>[D-1703§3.2, D-1705, D-1710§4.2, D-1712]"]
  end

  WP4["WP-4 (fm-dev-develop)<br/>agent_runtime 統合<br/>KernelBootstrap配線 (WebResearcher隔離)<br/>MemoryTurnRecorder & finally Guard3/4<br/>GroupChatOrchestrator 画像共有 & 非Vision状態機械<br/>[D-1702, D-1703, D-1706, D-1711..1713]"]

  WP5["WP-5 (fm-dev-develop)<br/>agent_acp サーバー統合<br/>initialize image:true・session/prompt 無汚染保存<br/>group_chat_send 画像RPC・AcpEventMapper 0B b64<br/>[D-1706, D-1710, D-1712, D-1713]"]

  WP6["WP-6 (fm-dev-develop)<br/>現行ドキュメント As-Built 同期<br/>README日英・architect・ref_kernel<br/>reference・feature・acp_protocol 実装突合<br/>[D-1702, D-1706, D-1707, D-1711, D-1713]"]

  WP7["WP-7 (fm-dev-tester)<br/>最終独立統合検証 & 55_verification_report.md<br/>全7pkg analyze/web:check/test(136件)・AOT 3 .exe<br/>ループバックHTTPモック+実デーモン E2 観測 & E3 照合<br/>[D-1701..1713 全件 / REQ-01..09]"]

  ACC["独立受け入れ判定<br/>(fm-dev-acceptance)<br/>REQ-01..REQ-09 合否判定"]

  BASE --> WP1
  WP1 --> WP2
  WP1 --> WP3
  WP2 --> WP4
  WP3 --> WP4
  WP4 --> WP5
  WP5 --> WP6
  WP6 --> WP7
  WP7 --> ACC
```

> [!NOTE]
> - 単一 worker で直列実行する場合は `WP-1 -> WP-2 -> WP-3 -> WP-4 -> WP-5 -> WP-6 -> WP-7` の順でそのまま実行できる。
> - `WP-2` と `WP-3` を並列実行する場合、Lv.2 `implement` leader は共有作業ツリーか分離ワークスペースか、各 WP の排他編集範囲・基準版（`WP-1` 完了状態）・統合担当（`WP-4` 開始前に leader が差分照合）を `90_status.md` に記録してから起動すること。

### 1.3 排他ファイル所有権マトリクス（[40_specification.md](./40_specification.md) §3 ＆ 3 本の `42_spec_*.md` 完全網羅照合）

全変更・新設対象ファイル（製品 `.dart` 35 件 ＋ 新規 `*_test.dart` 11 件 ＋ 現行文書 7 件 ＋ 検証報告書 1 件 ＝ 計 **54 ファイル**、および AOT 3 `.exe` 再ビルド成果物）はいずれか単一の WP に **1 対 1 で排他割り当て** されており、並列 WP 間（`WP-2` vs `WP-3`）はもちろん全 WP 間を通じても編集ファイルの重複は **`0` 件** である。

| パッケージ / 領域 | 対象ファイルパス | 区分 | 所有 WP | 他 WP の編集 |
| :--- | :--- | :---: | :---: | :---: |
| 変更禁止領域（不変境界） | ルートおよび全 7 パッケージの `pubspec.yaml`<br>`packages/agent_wire/**` 全ファイル<br>`packages/agent_workbench/**` 全ファイル<br>`packages/agent_domain/lib/agent_domain.dart` および `session_key.dart` 以外の全製品ファイル<br>`packages/agent_runtime/lib/agent_runtime.dart`<br>`packages/agent_acp/lib/{agent_acp.dart,src/cli/**}` および `packages/agent_acp/bin/*.dart`<br>既存 `*_test.dart` 全 `125` 件、`docs/{ref_cli.md,ref_app.md}`、`docs/cheatsheet/{llm_vision_multimodal.md,index.md,link.md}` | 変更なし | — | **全面禁止** |
| `agent_kernel`（Ring 0 IR・投影・見積り・DirtySwap・LLM Request） | `packages/agent_kernel/lib/src/memory/media_types.dart`<br>`packages/agent_kernel/lib/src/memory/page_types.dart`<br>`packages/agent_kernel/lib/src/context_memory.dart`<br>`packages/agent_kernel/lib/src/memory/token_estimator.dart`<br>`packages/agent_kernel/lib/src/memory/dirty_page_swapper.dart`<br>`packages/agent_kernel/lib/src/llm_driver.dart`<br>`packages/agent_kernel/lib/agent_kernel.dart`<br>`packages/agent_kernel/test/image_ir_and_projection_test.dart` | 新設<br>拡張<br>拡張<br>拡張<br>拡張<br>拡張<br>拡張（export）<br>新規テスト | **WP-1** | 禁止 |
| `agent_domain`（`contextId` 単一セグメントエンコーダ） | `packages/agent_domain/lib/src/session_key.dart`<br>`packages/agent_domain/test/session_key_context_dir_test.dart` | 拡張<br>新規テスト | **WP-1** | 禁止 |
| `agent_drivers` ストリーム A（メディア・スナップショット／DirtySwap／Timeline・`sys_mem_pagein`） | `packages/agent_drivers/lib/src/media/file_media_blob_store.dart`<br>`packages/agent_drivers/lib/src/media/pure_dart_image_sanitizer.dart`<br>`packages/agent_drivers/lib/src/media/inline_image_ingestor.dart`<br>`packages/agent_drivers/lib/src/session/session_snapshot_store.dart`<br>`packages/agent_drivers/lib/src/session/chat_timeline_store.dart`<br>`packages/agent_drivers/lib/src/memory/jsonl_dirty_swap_store.dart`<br>`packages/agent_drivers/lib/src/memory/workspace_page_freshness_checker.dart`<br>`packages/agent_drivers/lib/agent_drivers.dart`（※`src/media/*` export のみ）<br>`packages/agent_drivers/test/file_media_blob_store_test.dart`<br>`packages/agent_drivers/test/image_validation_and_sanitizer_test.dart`<br>`packages/agent_drivers/test/session_snapshot_image_compat_test.dart`<br>`packages/agent_drivers/test/dirty_swap_image_summary_test.dart` | 新設<br>新設<br>新設<br>拡張<br>拡張<br>拡張<br>拡張<br>拡張（export）<br>新規テスト<br>新規テスト<br>新規テスト<br>新規テスト | **WP-2** | 禁止（**WP-3 も編集禁止**） |
| `agent_drivers` ストリーム B（全 7 LLM 画像 Wire・`LlmChatSyscallExecutor`・2 段 Vision 判定） | `packages/agent_drivers/lib/src/llm/vision_capability_resolver.dart`<br>`packages/agent_drivers/lib/src/llm/model_catalog_service.dart`<br>`packages/agent_drivers/lib/src/llm/ollama_metadata_client.dart`<br>`packages/agent_drivers/lib/src/llm/llm_http_transport.dart`<br>`packages/agent_drivers/lib/src/llm/llm_chat_syscall_executor.dart`<br>`packages/agent_drivers/lib/src/llm/openai_driver.dart`<br>`packages/agent_drivers/lib/src/llm/open_ai_compat_driver.dart`<br>`packages/agent_drivers/lib/src/llm/gemini_driver.dart`<br>`packages/agent_drivers/lib/src/llm/ollama_driver.dart`<br>`packages/agent_drivers/lib/llm_drivers.dart`（※`vision_capability_resolver.dart` export のみ）<br>`packages/agent_drivers/test/llm_multimodal_wire_and_vision_test.dart` | 新設<br>拡張<br>拡張<br>拡張<br>拡張<br>拡張<br>拡張<br>拡張<br>拡張<br>拡張（export）<br>新規テスト | **WP-3** | 禁止（**WP-2 も編集禁止**） |
| `agent_runtime`（ブートストラップ配線・案 B 記録＆`finally`・グループチャット画像＆非 Vision 状態機械） | `packages/agent_runtime/lib/src/bootstrap/bootstrap_config.dart`<br>`packages/agent_runtime/lib/src/kernel_bootstrap.dart`<br>`packages/agent_runtime/lib/src/memory_turn_recorder.dart`<br>`packages/agent_runtime/lib/src/process_runner.dart`<br>`packages/agent_runtime/lib/src/worker/isolate_worker_host.dart`<br>`packages/agent_runtime/lib/src/actor_session_manager.dart`<br>`packages/agent_runtime/lib/src/task_bound_turn_runner.dart`<br>`packages/agent_runtime/lib/src/prompts/agent_prompts.dart`<br>`packages/agent_runtime/lib/src/chat/group_chat_orchestrator.dart`<br>`packages/agent_runtime/test/image_turn_lifecycle_and_guards_test.dart`<br>`packages/agent_runtime/test/image_mem_pagein_reprojection_test.dart`<br>`packages/agent_runtime/test/group_chat_image_and_mixed_vision_test.dart` | 拡張<br>拡張<br>拡張<br>拡張<br>拡張<br>拡張<br>拡張<br>拡張<br>拡張<br>新規テスト<br>新規テスト<br>新規テスト | **WP-4** | 禁止 |
| `agent_acp`（`initialize`・`session/prompt` 無汚染保存・`group_chat_send`・`AcpEventMapper`） | `packages/agent_acp/lib/src/acp_server.dart`<br>`packages/agent_acp/lib/src/acp_event_mapper.dart`<br>`packages/agent_acp/lib/src/server/session_rpc_handlers.dart`<br>`packages/agent_acp/lib/src/server/chat_rpc_handlers.dart`<br>`packages/agent_acp/test/acp_image_prompt_and_group_chat_test.dart` | 拡張<br>拡張<br>拡張<br>拡張<br>新規テスト | **WP-5** | 禁止 |
| 現行ドキュメント As-Built 同期 | `README.md`<br>`README.en.md`<br>`docs/architect.md`<br>`docs/ref_kernel.md`<br>`docs/reference.md`<br>`docs/feature.md`<br>`docs/cheatsheet/acp_protocol.md` | 更新<br>更新<br>更新<br>更新<br>更新<br>更新<br>更新 | **WP-6** | 禁止 |
| 最終統合検証成果物・AOT バイナリ・一時検証領域 | `docs/plan_20261215_image_input/55_verification_report.md`<br>`build/agent_os_daemon.exe`<br>`build/acp_cli_client.exe`<br>`build/acp_kanban_app.exe`<br>`.planworks/`（一時検証用のみ・完了時清掃） | 新設<br>AOT 再生成<br>AOT 再生成<br>AOT 再生成<br>一時作業 | **WP-7** | `WP-1`〜`WP-6` 完了後 |

### 1.4 現行ドキュメント（As-Built）更新要否の照合結果（`WP-6` 対象根拠）

`document-roles.md`「`docs/` 直下の現行文書は、確認済みの実装・運用に合わせてください。完了時は実装で確定した内容だけを現行文書へ取り込んでください」に従い、現行リポジトリの全主要文書を照合した更新要否は以下のとおりである。

| 現行文書パス | As-Built 更新要否 | 現行記載との照合事実と反映範囲 |
| :--- | :---: | :--- |
| `docs/architect.md` | **要（`WP-6`）** | §1 コンポーネント表に `ImageAttachmentRef`/`FileMediaBlobStore`/`VisionCapabilityResolver`、§2 `sys_mem_pagein` 行に `mediaId` 過去画像再投影、§3 に単一ステップ Segment 2 画像投影＆Segment 1 `[ImageRef]` スタブ、§4 `.agent_os/` ディレクトリ木（`<target_repo>` と `<bot_home>` 両方）に `media/`、§6 チートシート一覧に `llm_vision_multimodal.md` が未記載のため追記する。 |
| `docs/ref_kernel.md` | **要（`WP-6`）** | §3 標準 ACP v1 メソッドの `initialize`（`promptCapabilities.image: true`）および `session/prompt`（インライン base64 `type: "image"` ContentBlock、PNG/JPEG/WebP、5 MiB/枚・4 枚/12 MiB、EXIF 除去、画像のみ可、`uri` 非対応）、ならびに拡張 RPC `_fm_agent_os/group_chat_send`（`images` 添付対応）・`chat_history`（`metadata.images`）を確定実装に合わせて追記する。 |
| `docs/reference.md` | **要（`WP-6`）** | §5.2 `.agent_os/` 自動生成ディレクトリ表および §7 永続ファイル一覧に `<root>/.agent_os/media/<encodedContextId>/`（コンテキスト単位の EXIF 除去済み画像 Blob、`100 MiB / 50 枚` クオータ）が未記載のため、`docs/architect.md` §4 と整合するよう追記する。 |
| `docs/feature.md` | **要（`WP-6`）** | §4 コンテキスト管理節（全 7 プロバイダ画像入力＆2 段 Vision 判定、Prefix Cache を壊さない単一ステップ Segment 2 投影＆`sys_mem_pagein` `mediaId` 再投影、純 Dart 無劣化 EXIF 除去）および §7 グループチャット画像共有を簡潔に追記する。 |
| `docs/cheatsheet/acp_protocol.md` | **要（`WP-6`）** | §2 コアメソッド表の `initialize` / `session/prompt` に `promptCapabilities: {embeddedContext: true, image: true}` および `type: "image"` インライン base64 受理・`uri` Fail-Closed 拒否・通知/ログ base64 `0` B 境界を追記する。 |
| `README.md` / `README.en.md` | **要（最小同期・`WP-6`）** | `build/agent_os_daemon.exe` の役割説明（および Zed ACP 利用節の補足）に、ACP v1 マルチモーダル画像入力（純 Dart EXIF 除去・コンテキスト単位仮想メモリ＆`sys_mem_pagein` 再投影）対応を日英同義で簡潔に反映する（※CLI / Web UI フロントエンド画像 UI は対象外のため、`acp_cli_client` / `acp_kanban_app` 側に未実装の画像 UI 機能があるかのような記述は厳禁）。 |
| `docs/ref_cli.md` / `docs/ref_app.md` | **不要（編集禁止）** | [30_requirement.md](./30_requirement.md) §1・§4.2 により `acp_cli_client` および `agent_workbench` Web UI の画像添付・プレビューフロントエンド UI は今回 `対象外` であり、両ツールの CLI フラグ・スラッシュコマンド・Web UI 仕様に変更はないため無変更を維持する。 |
| `docs/cheatsheet/{llm_vision_multimodal.md,index.md,link.md}` | **不要（編集禁止）** | 計画工程 `PT-01` で既に一次資料調査・リンク検証・索引登録が完了しているため無変更を維持する。 |

### 1.5 全実装 WP 共通アーキテクチャ・セキュリティガードレール（必守）

1. **新規外部 Pub パッケージ・ネイティブ FFI 追加ゼロ（`[D-1707]`）**:
   - ルートおよび全 7 パッケージの `pubspec.yaml` を一切変更せず、既存の標準ライブラリ（`dart:typed_data`, `dart:convert`, `dart:math`, `dart:io`）と既存ワークスペース依存（`crypto`, `path`, `http`）のみで実装すること。
2. **`E3-1`（`agent_kernel` および `agent_domain` 純度：`stage3_architecture_and_purity_test.dart` 準拠）**:
   - `packages/agent_kernel/lib/**`（`vfs_namespace.dart` 除く）および `packages/agent_domain/lib/**` には `import 'dart:io'` を一切含めないこと。
   - `packages/agent_kernel/lib/**` には `package:agent_domain` import/export、`HttpClient`/`HttpServer`、非コメント行での単語 `\bstdout\b`（文字列リテラル内にもマッチする正規表現 `(?<![.\w'])\bstdout\b(?![\w'])` に注意）、および **禁止メソッド呼び出し正規表現 `\.\s*(writeAsString|writeAsStringSync|writeAsBytes|writeAsBytesSync|openWrite|create|createSync|delete|deleteSync|rename|renameSync|copy|copySync)\s*\(`** に一致する呼び出し・メソッド名を 1 件も含めないこと（`MediaBlobStore` / `InMemoryMediaBlobStore` のメソッド名は [42_spec_ir_memory_and_pagein.md](./42_spec_ir_memory_and_pagein.md) §1.1〜§1.2 のとおり `putBlobsBatch`, `putBlob`, `readBlob`, `existsBlob`, `removeBlobForTest` とすること）。
3. **`E3-2` / `E3-3` / `E3-4` / `E3-5`（Isolate・`stdout` NDJSON 純度・Pure-Wire・CLI 純度）**:
   - エンジン・デーモン経路（`agent_wire` の `json_rpc_peer.dart` 以外）で `stdout.write*` や `: stdout` を一切使用しないこと（診断出力が必要な場合は `stderr` または `AuditLogger` のみ）。
   - 子 Isolate（`child_isolate_bootstrap.dart` / `sub_agent_worker.dart`）へ `JjDriver` を複製せず、また `WebResearcher` には `MediaBlobStore` を一切渡さないこと。
4. **`SecretRedactor` 境界と全出力チャネルでの Base64 `0` バイト保証（`[D-1710]`）**:
   - 画像バイナリ・LLM 送信直前 base64・`ImageAttachmentRef` の構造化フィールド（`mediaId`, `sha256`, `mimeType`, 数値）には `SecretRedactor` を適用せず（短い秘密値の hex 偶然一致による `sha256` 破損防止）、自由テキスト `caption` のみを `ImageAttachmentRef.redactCaption(redactor)` でマスクすること。
   - `llm_io.jsonl`, `syscalls.jsonl`, ACP `session/update`, `ChatTimelineEntry`, スナップショット, Dirty Swap, RPC エラー応答のいずれにも画像 base64 文字列を 1 バイトも出力しないこと。

---

## 2. WP 一覧サマリ表

| WP | 目的・担当役・対応REQ・設計ID | 入力・排他編集対象 | 成果・単独完了条件 | 依存・統合・引き渡し |
| :---: | :--- | :--- | :--- | :--- |
| **WP-1** | **下位基盤：Ring 0 画像メタ IR・2 スロット Tail・スタブ投影・512px タイル見積り・`DirtySwapRecord` 画像拡張・`SessionKey.contextId` エンコーダ**<br>担当役: `fm-dev-develop`<br>REQ: `REQ-01`〜`REQ-06`, `REQ-09`<br>設計ID: `D-1701`, `D-1702`(§1.1), `D-1703`(§3.1, §3.3), `D-1705`(§1.1), `D-1707`, `D-1708`(§2.1, §2.2), `D-1710`(§4.1) | [42_ir](./42_spec_ir_memory_and_pagein.md) §1〜§3、[42_blob](./42_spec_blob_validation_and_exif.md) §1.1、[42_drv](./42_spec_drivers_vision_and_acp_chat.md) §1.1<br>`agent_kernel` 7 件、`agent_domain` `session_key.dart`＋新規テスト 2 件 | Ring 0 型・`InMemoryMediaBlobStore`・2 スロット Tail・`CanonicalIrProjector` スタブ・512px タイル見積り・`DirtySwapRecord.images`・`LlmChatRequest.resolvedImages`・`SessionKey.encodeContextDirectoryName` を実装し、`agent_kernel` / `agent_domain` `dart analyze` `0 issues` ＆ 全テスト・`E3-1` pass | **依存なし（即時開始可）**<br>完了後 `WP-2` および `WP-3`（完全並列可）へ引き渡し |
| **WP-2** | **`agent_drivers` メディア・永続化・`sys_mem_pagein` 層：`FileMediaBlobStore`・OOM 防止 base64 検証・純 Dart 無劣化 EXIF 除去・選択的赤字化・`sys_mem_pagein` `mediaId`**<br>担当役: `fm-dev-develop`<br>REQ: `REQ-01`, `REQ-02`, `REQ-04`, `REQ-05`, `REQ-07`〜`REQ-09`<br>設計ID: `D-1702`(§1.2, §1.3), `D-1704`, `D-1707`〜`D-1711` | [42_blob](./42_spec_blob_validation_and_exif.md) §1.2〜§4、[42_ir](./42_spec_ir_memory_and_pagein.md) §2, §4<br>`src/media/*` 3 件、`session_snapshot_store.dart`, `chat_timeline_store.dart`, `jsonl_dirty_swap_store.dart`, `workspace_page_freshness_checker.dart`, `agent_drivers.dart`＋新規テスト 4 件 | `FileMediaBlobStore`（`100 MiB/50 枚`・symlink 拒否）、`PureDartImageSanitizer`（PNG/JPEG/WebP・`Orientation`）、`InlineImageIngestor`（OOM 前拒否）、Snapshot/DirtySwap/Timeline の `caption` 選択赤字化、`sys_mem_pagein` `mediaId`＆所属認可を実装し、`dart analyze` `0 issues` ＆ `agent_drivers` 全テスト pass | **`WP-1` 完了後（`WP-3` と完全並列可・重複ファイル `0` 件）**<br>完了後 `WP-4` へ引き渡し |
| **WP-3** | **`agent_drivers` LLM マルチモーダル・Vision 判定層：全 7 プロバイダ画像 Wire 投影・`LlmChatSyscallExecutor` Guard 1/2 ＆ Blob 解決・2 段 Vision 判定＆エラー正規化**<br>担当役: `fm-dev-develop`<br>REQ: `REQ-03`, `REQ-05`, `REQ-06`, `REQ-09`<br>設計ID: `D-1703`(§3.2 Guard 1/2), `D-1705`, `D-1707`, `D-1710`(§4.2), `D-1712` | [42_drv](./42_spec_drivers_vision_and_acp_chat.md) §1, §2、[42_ir](./42_spec_ir_memory_and_pagein.md) §3.2、[llm_vision_multimodal.md](../cheatsheet/llm_vision_multimodal.md) §1〜§3<br>`src/llm/*` 9 件、`llm_drivers.dart`＋新規テスト 1 件 | 全 7 プロバイダ画像 Wire（OpenAI `"detail": "high"`・空 text 省略・生 base64 等）、`VisionCapabilityResolver`（カタログ HTTP 0 回・Ollama `showPayload` 直接参照）、未知 400/422 ＆ 画像エラー 400/422/500/NDJSON 正規化（リトライ 0 回・既知 `supported` 無関係 400 保護）、`LlmChatSyscallExecutor` Guard 1/2 ＆ `readBlob` ＆ `requestDebug` base64 0B を実装し、`dart analyze` `0 issues` ＆ 全テスト pass | **`WP-1` 完了後（`WP-2` と完全並列可・重複ファイル `0` 件）**<br>完了後 `WP-4` へ引き渡し |
| **WP-4** | **`agent_runtime` 統合：ブートストラップ配線（`WebResearcher` 隔離）・案 B Guard 3/4（Step 1 コミット／再投影自動クリア／`finally`）・`GroupChatOrchestrator` 画像共有＆非 Vision 状態機械**<br>担当役: `fm-dev-develop`<br>REQ: `REQ-02`〜`REQ-04`, `REQ-06`〜`REQ-09`<br>設計ID: `D-1702`, `D-1703`(Guard 3/4), `D-1706`, `D-1707`, `D-1710`〜`D-1713` | [42_ir](./42_spec_ir_memory_and_pagein.md) §3.2, §4、[42_blob](./42_spec_blob_validation_and_exif.md) §1.3、[42_drv](./42_spec_drivers_vision_and_acp_chat.md) §2.1, §3.2, §4<br>`agent_runtime` 9 件＋新規テスト 3 件 | `FileMediaBlobStore` / `VisionCapabilityResolver` 配線（`WebResearcher` 非保持）、`commitInitialUserPromptIfNeeded` ＆ `invalidateTokenAnchor()`、`LeadAgent`/`IsolateWorkerHost` `finally` `clearAllEphemeral()`、`GroupChatOrchestrator` `chat:group` 無汚染保存・未読画像投影・非 Vision 混在 3 遷移を実装し、`agent_runtime` / `agent_acp` `dart analyze` `0 issues` ＆ `agent_runtime` 全テスト pass | **`WP-2` かつ `WP-3` 完了後**<br>完了後 `WP-5` へ引き渡し |
| **WP-5** | **`agent_acp` サーバー統合：`initialize` (`image: true`)・`session/prompt` ルーティング後無汚染保存・`group_chat_send` 画像 RPC・`AcpEventMapper` base64 `0` B 保証**<br>担当役: `fm-dev-develop`<br>REQ: `REQ-05`〜`REQ-09`<br>設計ID: `D-1706`, `D-1707`, `D-1710`, `D-1712`, `D-1713` | [42_drv](./42_spec_drivers_vision_and_acp_chat.md) §2.1, §3, §4.1、[42_blob](./42_spec_blob_validation_and_exif.md) §4.2<br>`acp_server.dart`, `acp_event_mapper.dart`, `session_rpc_handlers.dart`, `chat_rpc_handlers.dart`＋新規テスト 1 件 | `initialize` `promptCapabilities.image: true`、`session/prompt` 画像抽出（画像のみ可）＆ `effectiveSession` 確定後・副作用前の無汚染検証保存＆Timeline 記録、`group_chat_send` 画像引数＆`error` 返却、`AcpEventMapper` タイトル＆base64 `0` B を実装し、`agent_acp` 全テスト（`E3-1..5` 含む）pass | **`WP-4` 完了後**<br>完了後 `WP-6` へ引き渡し |
| **WP-6** | **現行ドキュメント As-Built 同期：`README.md`/`README.en.md`・`docs/architect.md`・`docs/ref_kernel.md`・`docs/reference.md`・`docs/feature.md`・`acp_protocol.md` 更新と実装突合**<br>担当役: `fm-dev-develop`<br>REQ: `REQ-02`, `REQ-04`, `REQ-07`〜`REQ-09`<br>設計ID: `D-1702`, `D-1706`, `D-1707`, `D-1711`, `D-1713` | 本書 §1.4、[40_specification.md](./40_specification.md)、各 `42_spec_*.md`、および `WP-1`〜`WP-5` 確定実装コード<br>現行 Markdown 文書 7 件（製品 `.dart` 編集禁止） | 対象 7 文書へ確定済み仕様（`.agent_os/media/`、`sys_mem_pagein` `mediaId`、ACP `image: true` / `session/prompt` / `group_chat_send` 画像契約、制限値、base64 非露出）のみを反映し、実コードとの不一致 `0` 件・対象外フロントエンド UI 誤記 `0` 件を確認 | **`WP-5` 完了後**<br>完了後 `WP-7` 全体検証へ引き渡し |
| **WP-7** | **最終独立統合検証：`web:check`・全 7 pkg `dart analyze`・単体 AOT 3 `.exe` 再ビルド・全 `dart test`（136 件）・ループバック HTTP モック＋実デーモン `E2` 観測・`55_verification_report.md` 作成**<br>担当役: `fm-dev-tester`<br>REQ: `REQ-01`〜`REQ-09` 全件<br>設計ID: `D-1701`〜`D-1713` 全件 | [30_requirement.md](./30_requirement.md) §2, §4、[40_specification.md](./40_specification.md) §2〜§4、各 `42_spec_*.md` 確認手順節<br>全 7 pkg、`build/*.exe`、`55_verification_report.md`、`.planworks/` | `web:check` pass、全 7 pkg `dart analyze` `0 issues`、`mise run build` 3 `.exe` 最新再生成、全 136 テスト `0 fail / 0 skip`、ローカル HTTP モック＋実デーモン（`dart run` ＆クリーン `PATH` `agent_os_daemon.exe`）での `E2` 実観測、`E3` 照合、`55_verification_report.md` 保存、`.planworks/` 清掃完了 | **`WP-6` 完了後**<br>完了後、独立 `fm-dev-acceptance` へ証跡一式を引き渡し |

---

## 3. 各 WP の詳細実施手順

### WP-1: 下位基盤（`agent_kernel` Ring 0 画像 IR・2 スロット投影・512px タイル見積り・`DirtySwapRecord` 拡張 ＆ `agent_domain` `SessionKey` コンテキストディレクトリエンコーダ）

```text
WP-ID / 目的 / 対応REQ:
  WP-1 / Ring 0 (agent_kernel) にホスト I/O 非依存の画像メタ参照型・MediaBlobStore 抽象 IF・VisionCapability・2 スロット分離 EphemeralTailSegment・CanonicalIrProjector スタブ＆Segment 2 画像投影・TokenEstimator 512px タイル見積り・DirtySwapRecord 画像メタ保全・LlmChatRequest 画像解決フィールドを確立し、併せて agent_domain に衝突ゼロ・トラバーサル不可の SessionKey.encodeContextDirectoryName を実装する / REQ-01, REQ-02, REQ-03, REQ-04, REQ-05, REQ-06, REQ-09（対応設計ID: D-1701, D-1702§1.1, D-1703§3.1・§3.3, D-1705§1.1, D-1707, D-1708§2.1・§2.2, D-1710§4.1 / 担当役: fm-dev-develop）
必要な入力・参照版:
  - 基準版: Git HEAD 8c8265d8a046d1d838d0eae5473ab67412ee39fe
  - 仕様正本:
    - 40_specification.md §1, §2
    - 42_spec_ir_memory_and_pagein.md §1 [D-1701]（Ring 0 純度制約 §1.1、VisionCapability / ImageAttachmentRef / MediaBlobWriteItem / MediaBlobStore / NoopMediaBlobStore / InMemoryMediaBlobStore §1.2、CanonicalUserTurn.images / EphemeralTailSegment 2 スロット / ProjectedMessage.images §1.3）
    - 42_spec_ir_memory_and_pagein.md §2 [D-1708]（CanonicalUserTurn.toJson/fromJson §2.1、DirtySwapRecord.images / DirtyPageSwapper.buildDirtySwapRecord / DeterministicDirtyPageSummarizer §2.2）
    - 42_spec_ir_memory_and_pagein.md §3.1, §3.3 [D-1703]（CanonicalIrProjector.formatImageRefStub / renderUserTurnContent / Segment 2 投影、TokenEstimator.estimateImageTokens 512px タイル式＆セグメント別計上規則）
    - 42_spec_blob_validation_and_exif.md §1.1 [D-1702]（SessionKey.encodeContextDirectoryName / encodedContextDirectoryName）、§4.1 [D-1710]（ImageAttachmentRef.redactCaption）
    - 42_spec_drivers_vision_and_acp_chat.md §1.1 [D-1705]（LlmChatRequest.resolvedImages / preflightVisionCapability / hasImageInput / requireImageBytes）
  - 現行コード参照:
    - packages/agent_kernel/lib/{agent_kernel.dart,src/context_memory.dart,src/llm_driver.dart,src/memory/{page_types.dart,token_estimator.dart,dirty_page_swapper.dart}}
    - packages/agent_domain/lib/src/session_key.dart
    - packages/agent_acp/test/stage3_architecture_and_purity_test.dart（E3-1 正規表現確認用・read-only）
変更する範囲と維持する振る舞い:
  - 排他編集・新規作成ファイル:
    - packages/agent_kernel/lib/src/memory/media_types.dart（新設）
    - packages/agent_kernel/lib/src/memory/page_types.dart（拡張）
    - packages/agent_kernel/lib/src/context_memory.dart（拡張）
    - packages/agent_kernel/lib/src/memory/token_estimator.dart（拡張）
    - packages/agent_kernel/lib/src/memory/dirty_page_swapper.dart（拡張）
    - packages/agent_kernel/lib/src/llm_driver.dart（拡張）
    - packages/agent_kernel/lib/agent_kernel.dart（export 追加）
    - packages/agent_domain/lib/src/session_key.dart（拡張）
    - packages/agent_kernel/test/image_ir_and_projection_test.dart（新規テスト）
    - packages/agent_domain/test/session_key_context_dir_test.dart（新規テスト）
  - 維持する振る舞い・落とし穴ガード:
    - [E3-1 厳守] agent_kernel と agent_domain に `dart:io` import を一切入れない。また agent_kernel 内で `.delete(`, `.create(`, `.writeAsBytes(`, `.rename(`, `.copy(` 等の禁止メソッド名、および非コメント行での単語 `stdout` を一切使用しない（InMemoryMediaBlobStore のテスト補助削除メソッド名は `removeBlobForTest` / `clearAllForTest` とする）。
    - [後方互換] CanonicalUserTurn.toJson() および DirtySwapRecord.toJson() は `images.isEmpty` のとき `'images'` キー自体を出力せず、既存 JSONL 出力と 1 バイトも違わない構造を維持する。
    - [上位非破壊・既存 `const` 互換（RV-001 厳守）] 変更禁止の既存テスト（`new_providers_driver_test.dart`, `session_snapshot_and_job_store_test.dart`）にある `const CanonicalUserTurn(text: ...)` を壊さないよう、`CanonicalUserTurn`（`page_types.dart`）の無名コンストラクタは引数追加なしで `const CanonicalUserTurn({required this.text}) : images = const <ImageAttachmentRef>[];` を維持し、画像付き構築には `List<ImageAttachmentRef>.unmodifiable(images)` を強制する名前付きコンストラクタ `CanonicalUserTurn.withImages({required this.text, List<ImageAttachmentRef> images = const <ImageAttachmentRef>[]})` を設ける（`fromJson` および `VirtualContextMemory.appendUserTurn` は `images.isEmpty` 分岐または `.withImages(...)` を使用）。その他の追加引数（`ProjectedMessage.images`, `DirtySwapRecord.images`, `LlmChatRequest.resolvedImages` / `preflightVisionCapability`）はすべて既定値付きの任意名前付き引数とし、未変更の上位パッケージ（`agent_drivers`, `agent_runtime`, `agent_acp`）がそのまま `0 issues` で解析通過することを保証する。
作る成果:
  1. [D-1701], [D-1710]: `media_types.dart`（VisionCapability, ImageAttachmentRef［`exifOrientation: 1 -> null` 正規化、`2..8` 保持、`redactCaption` 構造化フィールド保護］, MediaBlobWriteItem, MediaBlobStore, NoopMediaBlobStore, InMemoryMediaBlobStore［100 MiB / 50 枚バッチ純増クオータ付き］）。
  2. [D-1701], [D-1703], [D-1708]: `page_types.dart` & `context_memory.dart`（`const CanonicalUserTurn` 維持＋`CanonicalUserTurn.withImages` 不変リスト保証 & JSON 厳格検証、EphemeralTailSegment の `currentUserImages` / `pagedInImages` 2 スロット分離・`enqueuePagedInImage` 4 枚上限・`hasInitialUserTurnPending`・`renderProjectedTailText`・`clearAllEphemeral`、ProjectedMessage.images、CanonicalIrProjector の `[ImageRef]` スタブ＆`[PagedInImage]`/`[ImageNote]` 投影）。
  3. [D-1703]: `token_estimator.dart`（512px タイル式 `estimateImageTokens`［255〜2805 tokens］、Segment 2 画像加算、Segment 1 スタブ文字列長のみ計上）。
  4. [D-1708]: `dirty_page_swapper.dart`（DirtySwapRecord.images JSON 往復、buildDirtySwapRecord 画像引き継ぎ、DeterministicDirtyPageSummarizer の画像メタ一覧＆`sys_mem_pagein` 案内出力）。
  5. [D-1705]: `llm_driver.dart`（LlmChatRequest.resolvedImages / preflightVisionCapability / hasImageInput / requireImageBytes）。
  6. [D-1702]: `session_key.dart`（`SessionKey.encodeContextDirectoryName` / `encodedContextDirectoryName`：`<safeContextPrefix>__<sha256_12>`）。
  7. 単体テスト 2 ファイル（`image_ir_and_projection_test.dart`, `session_key_context_dir_test.dart`）。
開始条件・依存:
  - 依存 WP なし（基準版 Git HEAD 8c8265d8a046d1d838d0eae5473ab67412ee39fe から即時開始可能）。
完了条件・確認方法（WP 完了自体は REQ の Acceptance: pass ではない）:
  1. 静的解析（E1 — 上位パッケージ非破壊確認を含む）:
     `mise exec -- dart analyze packages/agent_kernel packages/agent_domain packages/agent_drivers packages/agent_runtime packages/agent_acp` -> `No issues found!`
  2. 自動テスト（E1 & E3-1）:
     - `mise exec -- dart test packages/agent_kernel/test packages/agent_domain/test` -> 新規 2 テスト＋既存全テスト pass（`0 fail / 0 skip`）
     - `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "E3-1"` -> pass
  3. 検証必須ケース:
     - [42_ir §5 REQ-01(1), REQ-03(4)]: ImageAttachmentRef の全バリデーション（不正 mediaId / 非 64 桁小文字 hex sha256 / 未許可 MIME / `<=0` 寸法 / 範囲外 exifOrientation で FormatException、`exifOrientation: 1 -> null`、`2..8` 保持、`redactCaption` による sha256 不変＆caption 赤字化）、`const CanonicalUserTurn(text: ...)` の定数構築成立と `CanonicalUserTurn.withImages(...)` / `ProjectedMessage` の `List.unmodifiable` 不変保証、InMemoryMediaBlobStore の 50 枚 / 100 MiB バッチ純増クオータと重複 SHA-256 純増 0 判定、EphemeralTailSegment 2 スロット動作と 5 枚目 `STEP_IMAGE_LIMIT_EXCEEDED`、CanonicalIrProjector のテキスト併記／画像のみ／`exifOrientation: 6` 投影出力、TokenEstimator の `1x1`(`255`), `512x512`(`255`), `1024x1024`(`765`), `2048x2048`(`2805`), `4096x4096`(`2805`) と狭小予算下での `CONTEXT_FRAME_EXCEEDED`。
     - `SessionKey.encodeContextDirectoryName`: 空文字 `ArgumentError`、`chat:direct:a` vs `chat_direct_a` 非衝突、`../`, `..\`, `...`, `foo.`, `/`, `\x00` 入力での `[a-zA-Z0-9_-]` 単一セグメント収束。
統合先・後続への引き渡し:
  - WP-2（agent_drivers メディア・永続化・pagein 層）および WP-3（agent_drivers LLM マルチモーダル・Vision 判定層）へ並列引き渡し。
未実施・未解決:
  - 実行前に決める未決事項なし（0 件）。
```

---

### WP-2: `agent_drivers` メディア・永続化・`sys_mem_pagein` ドライバ層（並列ストリーム A）

```text
WP-ID / 目的 / 対応REQ:
  WP-2 / SessionKey.contextId スコープの FileMediaBlobStore（stateRootDir 準拠・symlink 拒否・台帳レス 100 MiB / 50 枚バッチ純増クオータ・VFS 遮断確認）、OOM 防止 base64 バリデータ InlineImageIngestor、純 Dart 無劣化 EXIF/メタデータ除去＆Orientation パーサ PureDartImageSanitizer、SessionSnapshotStore / JsonlDirtySwapStore / ChatTimelineStore の構造化フィールド保護付き選択赤字化、および sys_mem_pagein の mediaId 再投影予約＆自コンテキスト履歴所属認可を実装・検証する / REQ-01, REQ-02, REQ-04, REQ-05, REQ-07, REQ-08, REQ-09（対応設計ID: D-1702§1.2・§1.3, D-1704, D-1707, D-1708, D-1709, D-1710§4.1, D-1711 / 担当役: fm-dev-develop）
必要な入力・参照版:
  - WP-1 完了状態の作業ツリー
  - 仕様正本:
    - 42_spec_blob_validation_and_exif.md §1.2, §1.3 [D-1702]（FileMediaBlobStore の保存パス `<stateRootDir>/.agent_os/media/<encodedContextId>/<sha256>.<ext>`、symlink/境界 Fail-Closed、`_contextMutexes` 直列化、台帳レス 100 MiB / 50 枚バッチ純増判定、AtomicFileWriter 保存＆ロールバック）
    - 42_spec_blob_validation_and_exif.md §2 [D-1709]（InlineImageIngestor.ingestBatch の検査順序 1〜8：`1..4` 枚、`uri` 拒否、3 MIME、`data:` 拒否、`base64Decode` 前 `7,340,032` raw / `6,990,508` clean chars/枚 ＆ `16,777,216` total clean chars OOM 早期拒否、デコード後 `5 MiB` / `12 MiB`、`1..4096` / `16 MP` / `20:1` 整数交差乗算）
    - 42_spec_blob_validation_and_exif.md §3 [D-1704]（PureDartImageSanitizer：PNG `IHDR`/全チャンク CRC-32/APNG 拒否/`IDAT` 必須/`IEND` 終端完全一致/`eXIf`・`tEXt`・`zTXt`・`iTXt` 除去；JPEG `maxSegments=4096`/`0xC4`・`0xC8`・`0xCC` 除外 `SOFn` `height`→`width` 順/`APP1`・`COM` 除去/`APP2`・`APP14` 保持/`SOS` 以降無改変コピー；WebP RIFF 偶数長一致/アニメ `0x02`・`ANIM`・`ANMF` 拒否/`VP8 `・`VP8L`・`VP8X` キャンバス＆ビットストリーム寸法クロスチェック/`EXIF`・`XMP ` と奇数パディング除去/`VP8X` `~0x0C` フラグクリア/RIFF サイズ `out.length - 8` 再計算；共通 EXIF TIFF `0x0112` `"II"`/`"MM"` 左詰め `SHORT` パーサ）
    - 42_spec_blob_validation_and_exif.md §4.1 [D-1710] & 42_spec_ir_memory_and_pagein.md §2 [D-1708]（SessionSnapshotStore `redactTurnPreservingSignatures`、JsonlDirtySwapStore `writeBackTurnGroups`、ChatTimelineStore `_redactEntry` における `images` 構造化フィールド保護＆`caption` のみ赤字化）
    - 42_spec_ir_memory_and_pagein.md §4 [D-1711]（`workspace_page_freshness_checker.dart` の `buildMemPageinToolSchema` / `buildMemPageinSyscallDefinition` への任意 `mediaBlobStore`・`contextIdProvider` 追加、`pageId` 100% 後方互換、`WebResearcher` 遮断、Segment 1 ＆ 自セッション DirtySwap 履歴所属確認、4 枚上限、`existsBlob` 検査、`CanonicalToolResultTurn` base64 0B 応答、`_formatSwappedRecords` 画像スタブ併記）
    - docs/cheatsheet/llm_vision_multimodal.md §5
  - 現行コード参照:
    - packages/agent_drivers/lib/{agent_drivers.dart,src/session/{session_snapshot_store.dart,chat_timeline_store.dart},src/memory/{jsonl_dirty_swap_store.dart,workspace_page_freshness_checker.dart},src/audit/file_audit_log_sink.dart,src/common/{atomic_file_writer.dart,async_mutex.dart,host_path_utils.dart}}
変更する範囲と維持する振る舞い:
  - 排他編集・新規作成ファイル（バレルは `agent_drivers.dart` のみ所有し、`llm_drivers.dart` や `src/llm/*` は一切編集禁止）:
    - packages/agent_drivers/lib/src/media/file_media_blob_store.dart（新設）
    - packages/agent_drivers/lib/src/media/pure_dart_image_sanitizer.dart（新設）
    - packages/agent_drivers/lib/src/media/inline_image_ingestor.dart（新設）
    - packages/agent_drivers/lib/src/session/session_snapshot_store.dart（拡張）
    - packages/agent_drivers/lib/src/session/chat_timeline_store.dart（拡張）
    - packages/agent_drivers/lib/src/memory/jsonl_dirty_swap_store.dart（拡張）
    - packages/agent_drivers/lib/src/memory/workspace_page_freshness_checker.dart（拡張）
    - packages/agent_drivers/lib/agent_drivers.dart（`export 'src/media/file_media_blob_store.dart';`, `export 'src/media/inline_image_ingestor.dart';`, `export 'src/media/pure_dart_image_sanitizer.dart';` 追加のみ）
    - packages/agent_drivers/test/file_media_blob_store_test.dart（新規テスト）
    - packages/agent_drivers/test/image_validation_and_sanitizer_test.dart（新規テスト）
    - packages/agent_drivers/test/session_snapshot_image_compat_test.dart（新規テスト）
    - packages/agent_drivers/test/dirty_swap_image_summary_test.dart（新規テスト）
  - 維持する振る舞い・落とし穴ガード:
    - [並列排他厳守] WP-3 が所有する `packages/agent_drivers/lib/llm_drivers.dart` および `packages/agent_drivers/lib/src/llm/**` には 1 文字も触れない。
    - [上位非破壊] `buildMemPageinSyscallDefinition` に追加する `MediaBlobStore? mediaBlobStore` および `String Function()? contextIdProvider` は任意名前付き引数とし、既存の `kernel_bootstrap.dart` や `page_freshness_and_window_test.dart` が無修正でコンパイル・全件 pass することを維持する（両方未指定時および不正 `pageId` 時は従来通り `EINVAL: INVALID_PAGE_ID` を返す）。
    - [E3-3] `stdout` 直接参照を一切含めない。
    - [base64 非露出] バリデーションエラーメッセージに入力 `data`（base64 本文）をエコーバックしない。
作る成果:
  1. [D-1702]: `FileMediaBlobStore` 実装。
  2. [D-1704]: `PureDartImageSanitizer`（PNG / JPEG / WebP コンテナ検証・無劣化ストリップ・共通 EXIF `Orientation` パーサ）実装。
  3. [D-1709]: `InlineImageIngestor`（OOM 防止文字数事前ガード〜無劣化ストリップ〜バッチ保存の一貫パイプライン）実装。
  4. [D-1708], [D-1710]: `SessionSnapshotStore`（`schemaVersion == 1` 据え置き、`redactTurnPreservingSignatures` での `CanonicalUserTurn.withImages` を用いた `images` 保全＆`caption` 赤字化、Blob 欠損時非クラッシュ読込）、`JsonlDirtySwapStore`（`images` 構造化保護）、`ChatTimelineStore`（`metadata['images']` 構造化保護）。
  5. [D-1711]: `workspace_page_freshness_checker.dart` の `sys_mem_pagein` `mediaId` 対応＆自コンテキスト履歴所属確認＆`_formatSwappedRecords` スタブ併記。
  6. 単体・統合テスト 4 ファイル（`file_media_blob_store_test.dart`, `image_validation_and_sanitizer_test.dart`, `session_snapshot_image_compat_test.dart`, `dirty_swap_image_summary_test.dart`）。
開始条件・依存:
  - WP-1 が完了していること（WP-3 と共有作業ツリー上で完全並列実行可能）。
完了条件・確認方法（WP 完了自体は REQ の Acceptance: pass ではない）:
  1. 静的解析（E1）:
     `mise exec -- dart analyze packages/agent_drivers packages/agent_runtime packages/agent_acp` -> `No issues found!`
  2. 自動テスト（E1）:
     - `mise exec -- dart test packages/agent_drivers/test/file_media_blob_store_test.dart packages/agent_drivers/test/image_validation_and_sanitizer_test.dart packages/agent_drivers/test/session_snapshot_image_compat_test.dart packages/agent_drivers/test/dirty_swap_image_summary_test.dart` -> 全件 pass（`0 fail / 0 skip`）
     - `mise exec -- dart test packages/agent_drivers/test/page_freshness_and_window_test.dart packages/agent_drivers/test/session_snapshot_and_job_store_test.dart packages/agent_drivers/test/dirty_swap_and_mcp_drivers_test.dart packages/agent_drivers/test/renewal_stores_and_browser_test.dart` -> 既存テスト全件非回帰 pass
     - `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "E3-3"` -> pass
  3. 検証必須ケース:
     - [42_blob §5 REQ-02(1)..(4)]: Mode C 外部ターゲット非汚染、1:1 隔離 vs `chat:group` 共有、`.agent_os/.gitignore` 生成、重複 SHA-256 冪等保存、`.tmp` 非残留、symlink 差し替え `EPERM: MEDIA_SYMLINK_DENIED`、`50 枚`→`51 枚目`（および `49 枚 + 2 枚バッチ`）＆ `100 MiB ± 1 B` の無汚染 `EDQUOT: MEDIA_QUOTA_EXCEEDED`、既存同一 SHA-256 再送時の非超過、`HostFsDriver` からの `/workspace/.agent_os/media` アクセス遮断。
     - [42_blob §5 REQ-05(1)..(3)]: `5 MiB ± 1 B`・超長文字列の `base64Decode` 前拒否、`4/5 枚`、`12 MiB ± 1 B`、`4096x4096`（16MP 受理）vs `4097x4096` / `0px`、`2000x100` vs `2001x100`、WebP `VP8X` キャンバス寸法 vs 内部 `VP8 `/`VP8L` ビットストリーム寸法偽装拒否、MIME 偽装・SVG・アニメ WebP（`0x02` / `ANIM` / `ANMF`）・APNG・PNG CRC 不一致／`IEND` 後末尾ゴミ・JPEG `DHT`(`0xFFC4`) 先行時の正確な `SOFn` 縦横取得・`uri`（`IMAGE_URI_NOT_SUPPORTED`）・`data:` 拒否、PNG/JPEG/WebP メタチャンク完全消失（WebP 奇数パディング・`VP8X` `~0x0C` クリア・`riffSize` 再計算含む）＆`"II"`/`"MM"` `Orientation=6` 抽出（`1` は `null`）。
     - [42_ir §5 REQ-01(2)(3)]: 旧形式スナップショット互換、短い秘密値登録時でも `sha256`/`mediaId` が破壊されず `caption` のみ `<REDACTED>` になること、不正 `'images'` での `EIO: CORRUPTED_SESSION_SNAPSHOT`、Blob 削除後の非クラッシュ読込、`JsonlDirtySwapStore` 画像メタ往復。
統合先・後続への引き渡し:
  - WP-4（agent_runtime 統合）および WP-5（agent_acp サーバー統合）へ引き渡す。
未実施・未解決:
  - 実行前に決める未決事項なし（0 件）。
```

---

### WP-3: `agent_drivers` 全 7 LLM プロバイダ画像 Wire 投影・`LlmChatSyscallExecutor` ガード＆2 段 Vision Capability 判定層（並列ストリーム B）

```text
WP-ID / 目的 / 対応REQ:
  WP-3 / 全 7 LLM プロバイダ（4 ドライバ系統）の画像 Wire 投影（最小変更原則・OpenAiDriver "detail": "high" 明示・空 text パート省略・生 base64 規則）、2 段構え Vision Capability 判定（ModelCatalogService 追加 HTTP 0 回採取・OllamaMetadataClient showPayload 10 分キャッシュ直接参照・VisionCapabilityResolver 事前 EINVAL・未知 400/422 および画像エラー本文 400/404/422/500/NDJSON エラーの EPROVIDER: VISION_NOT_SUPPORTED リトライ 0 回正規化＆既知 supported 無関係 400 保護）、および LlmChatSyscallExecutor（Guard 1/2・送信直前 MediaBlobStore.readBlob・requestDebug base64 0B メタ記録）を実装・検証する / REQ-03, REQ-05, REQ-06, REQ-09（対応設計ID: D-1703§3.2 Guard 1・2, D-1705, D-1707, D-1710§4.2, D-1712 / 担当役: fm-dev-develop）
必要な入力・参照版:
  - WP-1 完了状態の作業ツリー
  - 仕様正本:
    - 42_spec_drivers_vision_and_acp_chat.md §1 [D-1705]（LlmChatSyscallExecutor 送信直前 `mediaBlobStore.readBlob` 解決・`WebResearcher` 拒否・Blob 欠損時 `caseAGuard?.rollback()` ＆ HTTP 0 回エラー返却；全 7 プロバイダ Wire 変換表 §1.2：OpenAiDriver `/v1/responses` 文字列 `image_url` + `"detail": "high"`、OpenAiCompatDriver 3 社 `image_url` + 空 text 省略、GeminiDriver `inlineData` 生 base64 + 空 text 省略 + `cachedContent` 併用、OllamaDriver `images` 生 base64 配列；`msg.images.isEmpty` 時の 100% 既存 String/parts 維持）
    - 42_spec_drivers_vision_and_acp_chat.md §2 [D-1712]（ModelCatalogEntry.supportsVision & `cachedSupportsVision` 追加 HTTP 0 回採取；OllamaMetadataClient.resolveVisionCapability の `thinkingNegativeUntilUtc` 非干渉・10 分 `showPayload['capabilities']` 直接参照；VisionCapabilityResolver 優先順位 1〜3；LlmHttpTransport.mapHttpError & `isVisionUnsupportedErrorBody` 正規化真理値表 条件 A〜D・リトライ 0 回；Gemini `cachedContent` 400 フォールバック再送後の非 2xx および Ollama NDJSON `chunk['error']` 正規化）
    - 42_spec_ir_memory_and_pagein.md §3.2 [D-1703] Guard 1 & Guard 2（`_appendEphemeralTailNote` での `images: existingTail.images` 引継ぎ、`_prepareContextFrame` での `pcb.memory.ephemeralSegment.hasInitialUserTurnPending` 分岐統一）
    - 42_spec_blob_validation_and_exif.md §4.2 [D-1710]（`llm_io.jsonl` `requestDebug` への `projectedImages.isNotEmpty` 時限定 `imageCount` / `imageTotalBytes` / `mediaIds` 記録、画像 0 枚ステップでの既存キー完全維持、base64 0B 構造保証）
    - docs/cheatsheet/llm_vision_multimodal.md §1〜§4, §6
  - 現行コード参照:
    - packages/agent_drivers/lib/{llm_drivers.dart,src/llm/{llm_chat_syscall_executor.dart,llm_http_transport.dart,model_catalog_service.dart,ollama_metadata_client.dart,openai_driver.dart,open_ai_compat_driver.dart,openrouter_driver.dart,nous_portal_driver.dart,local_openai_compat_driver.dart,gemini_driver.dart,ollama_driver.dart,llm_retry_policy.dart}}
変更する範囲と維持する振る舞い:
  - 排他編集・新規作成ファイル（バレルは `llm_drivers.dart` のみ所有し、`agent_drivers.dart` や `src/media/*`・`src/session/*`・`src/memory/*` は一切編集禁止）:
    - packages/agent_drivers/lib/src/llm/vision_capability_resolver.dart（新設）
    - packages/agent_drivers/lib/src/llm/model_catalog_service.dart（拡張）
    - packages/agent_drivers/lib/src/llm/ollama_metadata_client.dart（拡張）
    - packages/agent_drivers/lib/src/llm/llm_http_transport.dart（拡張）
    - packages/agent_drivers/lib/src/llm/llm_chat_syscall_executor.dart（拡張）
    - packages/agent_drivers/lib/src/llm/openai_driver.dart（拡張）
    - packages/agent_drivers/lib/src/llm/open_ai_compat_driver.dart（拡張）
    - packages/agent_drivers/lib/src/llm/gemini_driver.dart（拡張）
    - packages/agent_drivers/lib/src/llm/ollama_driver.dart（拡張）
    - packages/agent_drivers/lib/llm_drivers.dart（`export 'src/llm/vision_capability_resolver.dart';` 追加のみ）
    - packages/agent_drivers/test/llm_multimodal_wire_and_vision_test.dart（新規テスト）
  - 維持する振る舞い・落とし穴ガード:
    - [並列排他厳守] WP-2 が所有する `packages/agent_drivers/lib/agent_drivers.dart`、`src/media/**`、`src/session/**`、`src/memory/**` には 1 文字も触れない。単体・統合テストでの Blob 解決検証には WP-1（`agent_kernel`）の `InMemoryMediaBlobStore` を使用する。
    - [最小変更原則] `msg.images.isEmpty` の全メッセージは全 7 ドライバで既存 Wire 出力を 1 バイトも変えない。`projectedImages.isEmpty` 時は `llm_io.jsonl` の `requestDebug` キーも変更しない。
    - [上位非破壊] `LlmChatSyscallExecutor` に追加する `mediaBlobStore`, `contextIdProvider`, `visionCapabilityResolver`、および `LlmHttpTransport.mapHttpError` に追加する `hasImageInput`, `preflightVisionCapability` はすべて既定値付きの任意名前付き引数とし、未変更の `agent_runtime` / `agent_acp` および既存 LLM ドライバテスト群が無修正で 100% pass することを維持する。
    - [サイレント握りつぶし禁止] いかなる非対応エラー時も添付画像を剥がしてテキストのみで再送する処理を絶対に書かない。
作る成果:
  1. [D-1705]: `OpenAiDriver`、`OpenAiCompatDriver`（`OpenRouterDriver` / `NousPortalDriver` / `LocalOpenAiCompatDriver` 共通）、`GeminiDriver`、`OllamaDriver`（local/cloud）のマルチモーダル Wire 変換。
  2. [D-1712]: `ModelCatalogService.supportsVision` / `cachedSupportsVision`、`OllamaMetadataClient.resolveVisionCapability`、`VisionCapabilityResolver`、`LlmHttpTransport` ＆ 各ドライバの第 2 段エラー正規化。
  3. [D-1703], [D-1705], [D-1710]: `LlmChatSyscallExecutor` の Guard 1（`_appendEphemeralTailNote` 画像保持）・Guard 2（`_prepareContextFrame` `hasInitialUserTurnPending` 統一）・第 1 段送信前 `EINVAL: VISION_NOT_SUPPORTED`・送信直前 `MediaBlobStore.readBlob` 解決・`requestDebug` 画像メタ記録（base64 `0` B）。
  4. 単体・統合テスト `llm_multimodal_wire_and_vision_test.dart`。
開始条件・依存:
  - WP-1 が完了していること（WP-2 と共有作業ツリー上で完全並列実行可能）。
完了条件・確認方法（WP 完了自体は REQ の Acceptance: pass ではない）:
  1. 静的解析（E1）:
     `mise exec -- dart analyze packages/agent_drivers packages/agent_runtime packages/agent_acp` -> `No issues found!`
  2. 自動テスト（E1）:
     - `mise exec -- dart test packages/agent_drivers/test/llm_multimodal_wire_and_vision_test.dart` -> 全件 pass（`0 fail / 0 skip`）
     - `mise exec -- dart test packages/agent_drivers/test/llm_drivers_test.dart packages/agent_drivers/test/new_providers_driver_test.dart packages/agent_drivers/test/open_ai_compat_base_test.dart packages/agent_drivers/test/gemini_explicit_cache_test.dart packages/agent_drivers/test/ollama_metadata_and_transport_test.dart packages/agent_drivers/test/models_config_and_catalog_test.dart packages/agent_drivers/test/llm_retry_policy_test.dart packages/agent_drivers/test/llm_router_reasoning_effort_test.dart packages/agent_drivers/test/provider_reasoning_effort_test.dart` -> 既存 LLM テスト全件非回帰 pass
     - `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "E3-3"` -> pass
  3. 検証必須ケース:
     - [42_drv §6 REQ-06(1)(2)]: 全 7 プロバイダでのテキストのみ時 Wire 完全不変、テキスト＋画像および画像のみ時の正確な Wire JSON（OpenAI `/v1/responses` の文字列 `image_url` + `"detail": "high"`、Compat 3 社の空 text パート省略、Gemini `inlineData` 生 base64 + `cachedContent` 併用、Ollama `images` 生 base64 配列）。
     - [42_drv §6 REQ-06(3)]: ① OpenRouter/Nous `input_modalities` ＆ Ollama `/api/tags` `capabilities`（`models.json` 手動リスト併用含む）からの追加 HTTP `0` 回採取、② 非思考モデルで `thinkingNegativeUntilUtc` が立っていても `OllamaMetadataClient.resolveVisionCapability` が 10 分 `showPayload` キャッシュから追加 HTTP `0` 回で `capabilities` を判定すること、③ 既知 `unsupported` モデルでの HTTP `0` 回 `EINVAL: VISION_NOT_SUPPORTED`、④ `unknown` モデルの HTTP 400/422（Ollama `mapBadRequestAndServerError: false`・Gemini `cachedContent` フォールバック再送 400 含む）および画像拒否本文付き HTTP 400/404/422/500（Ollama `"missing data required for image input"` 等）・NDJSON `error` チャンクでの `EPROVIDER: VISION_NOT_SUPPORTED`（`recoverable: false`）正規化＆`LlmRetryPolicy` リトライ `0` 回、⑤ 既知 `supported` モデルの無関係 400（`context_length_exceeded` 等）が誤変換されないこと。
     - `LlmChatSyscallExecutor`: `LlmHookAppendTailNote` 適用時の Segment 2 `images` 維持、画像のみターン＋`pendingPageDelta` Case A 動作、Blob 欠損時の `ENOENT: MEDIA_BLOB_NOT_FOUND`（HTTP `0` 回＋Case A rollback）、`llm_io.jsonl` に画像 base64 が `0` B であること。
統合先・後続への引き渡し:
  - WP-4（agent_runtime 統合）へ引き渡す。
未実施・未解決:
  - 実行前に決める未決事項なし（0 件）。
```

---

### WP-4: `agent_runtime` 統合（`KernelBootstrap` 配線＆`WebResearcher` 隔離・案 B Guard 3/4・`sys_mem_pagein` ランタイム統合・`GroupChatOrchestrator` 画像共有＆非 Vision 状態機械）

```text
WP-ID / 目的 / 対応REQ:
  WP-4 / WP-2 と WP-3 の両ドライバ成果を agent_runtime へ統合し、FileMediaBlobStore / VisionCapabilityResolver のセッションコンテキスト配線と WebResearcher 隔離、案 B メモリ寿命の Guard 3（Step 1 コミット＆pagedInImages 1 ステップ自動クリア＋invalidateTokenAnchor）と Guard 4（LeadAgent / IsolateWorkerHost finally 無条件クリア）、AgentPrompts 更新、および GroupChatOrchestrator の chat:group 無汚染画像保存・複数ペルソナ未読画像ゼロコピー投影・Vision 非対応モデル混在時 3 パターン安全状態機械を完成させる / REQ-02, REQ-03, REQ-04, REQ-06, REQ-07, REQ-08, REQ-09（対応設計ID: D-1702§1.3, D-1703§3.2 Guard 3・4, D-1706§3.2, D-1707, D-1710, D-1711, D-1712§2.1, D-1713 / 担当役: fm-dev-develop）
必要な入力・参照版:
  - WP-1, WP-2, WP-3 すべてが完了した作業ツリー
  - 仕様正本:
    - 40_specification.md §2（横断優先順位・副作用許容境界・失敗／状態失効／非 Vision 混在時の振る舞い）
    - 42_spec_ir_memory_and_pagein.md §3.2 [D-1703] Guard 3 & Guard 4（`MemoryTurnRecorder.commitInitialUserPromptIfNeeded` の Step 1 コミット＆Step 2+ `pagedInImages` 自動クリア＋`memory.invalidateTokenAnchor()`、`LeadAgent.runTurn` ＆ `IsolateWorkerHost` `finally` での `clearAllEphemeral()`）
    - 42_spec_ir_memory_and_pagein.md §4 [D-1711]（`KernelBootstrap` からの `buildMemPageinSyscallDefinition` への `mediaBlobStore` / `contextIdProvider` 注入、`AgentPrompts` の `leadStage2Instruction` / `leadStage3Instruction` 更新）
    - 42_spec_blob_validation_and_exif.md §1.2, §1.3 [D-1702]（`stateRootDir` 準拠 `FileMediaBlobStore` 配線、`WebResearcher` 非保持、`ActorSessionManager` の `SessionKey.contextId` 連携）
    - 42_spec_drivers_vision_and_acp_chat.md §2.1 [D-1712]（`KernelBootstrapConfig` への `ModelCatalogService?` 受け渡しと `VisionCapabilityResolver` 配線）、§3.2 [D-1706]（`TaskBoundTurnRunner.runTurn` → `ActorSessionManager.runPrompt` → `LeadAgent.runTurn` `userImages` 伝播と `const AgentTurnStartedEvent` 維持＋`AgentTurnStartedEvent.withImages` 発火：`RV-001`）
    - 42_spec_drivers_vision_and_acp_chat.md §4 [D-1713]（`GroupChatOrchestrator.sendGroupMessage` の副作用前 `chat:group` 無汚染 `InlineImageIngestor.ingestBatch`、元テキスト限定メンション抽出、テキスト用 `lastSeenIndexByPersona` とは分離した非 `[PASS]` 正常コミット完了時のみ更新される `lastCommittedImageIndexByPersona` と `transcript.sublist(imageUnseenStart)` 内の `userMessage.metadata['images']` からの Segment 1 / DirtySwap 未コミットかつ `existsBlob == true` 画像の重複排除抽出［最大 4 枚・重複再送ゼロ：`RV-002`］、Vision 非対応混在時の ① `checking_intent` 非消費スキップ・② 一部非対応 `system_notice` 継続・③ 有効応答者 `0` 人 `stopReason: 'error'` 明示停止状態機械）
  - 現行コード参照:
    - packages/agent_runtime/lib/src/{bootstrap/bootstrap_config.dart,kernel_bootstrap.dart,memory_turn_recorder.dart,process_runner.dart,worker/isolate_worker_host.dart,actor_session_manager.dart,task_bound_turn_runner.dart,prompts/agent_prompts.dart,chat/group_chat_orchestrator.dart}
変更する範囲と維持する振る舞い:
  - 排他編集・新規作成ファイル:
    - packages/agent_runtime/lib/src/bootstrap/bootstrap_config.dart（拡張）
    - packages/agent_runtime/lib/src/kernel_bootstrap.dart（拡張）
    - packages/agent_runtime/lib/src/memory_turn_recorder.dart（拡張）
    - packages/agent_runtime/lib/src/process_runner.dart（拡張）
    - packages/agent_runtime/lib/src/worker/isolate_worker_host.dart（拡張）
    - packages/agent_runtime/lib/src/actor_session_manager.dart（拡張）
    - packages/agent_runtime/lib/src/task_bound_turn_runner.dart（拡張）
    - packages/agent_runtime/lib/src/prompts/agent_prompts.dart（拡張）
    - packages/agent_runtime/lib/src/chat/group_chat_orchestrator.dart（拡張）
    - packages/agent_runtime/test/image_turn_lifecycle_and_guards_test.dart（新規テスト）
    - packages/agent_runtime/test/image_mem_pagein_reprojection_test.dart（新規テスト）
    - packages/agent_runtime/test/group_chat_image_and_mixed_vision_test.dart（新規テスト）
  - 維持する振る舞い・落とし穴ガード:
    - [E3-2 / E3-3] 子 Isolate への `JjDriver` 非複製、`WebResearcher` の `MediaBlobStore` 非保持、および `stdout` 直接参照 `0` 件を維持する。
    - [上位非破壊・既存 `const` 互換（RV-001 厳守）] 変更禁止の既存テスト（`acp_server_test.dart`）にある `const AgentTurnStartedEvent(...)` を壊さないよう、`AgentTurnStartedEvent`（`process_runner.dart`）の無名コンストラクタは引数追加なしで `const` のまま維持（`userImages = const <ImageAttachmentRef>[]`）し、画像付き発火用に `List<ImageAttachmentRef>.unmodifiable(userImages)` を強制する名前付きコンストラクタ `AgentTurnStartedEvent.withImages({...})` を設ける。また `LeadAgent.runTurn`, `ActorSessionManager.runPrompt`, `TaskBoundTurnRunner.runTurn`, `GroupChatOrchestrator.sendGroupMessage`, `KernelBootstrapConfig` に追加する引数はすべて任意名前付き引数（既定値 `const []` / `null`）とし、`WP-5` 着手前の `packages/agent_acp` が無修正で `dart analyze` `0 issues` になることを維持する。
    - [Prefix Cache 不変] `sys_mem_pagein` 再投影ステップ（Step N+1）完了時に Segment 1 へ余分な `CanonicalUserTurn` を追加せず、`pagedInImages` のクリアと `memory.invalidateTokenAnchor()` のみを行うこと。
    - [グループチャット未読画像コミット境界とメンション安全性（RV-002 厳守）] `GroupChatOrchestrator` ではテキスト差分用 `lastSeenIndexByPersona` と画像コミット位置 `lastCommittedImageIndexByPersona` を明確に分離し、`lastCommittedImageIndexByPersona[p]` は非 `[PASS]`（`!turnResult.suppressedPass`）の通常ターンが正常コミット完了した時点でのみ `transcript.length` へ更新する（`[PASS]` ロールバック時および `VISION_NOT_SUPPORTED` スキップ時は絶対に更新しない）。未読画像は当ラウンド変数固定ではなく `transcript.sublist(imageUnseenStart)` 内の `ChatTimelineEntryKind.userMessage` の `metadata['images']` から収集し、当該ペルソナの Segment 1（`CanonicalUserTurn.images`）または `DirtySwapBackend`（`DirtySwapRecord.images`）に既コミットの `mediaId` を除外し、`existsBlob(contextId: 'chat:group', ...) == true` の画像のみ `mediaId` 重複排除（最大 4 枚）で抽出すること。また画像のみ投稿時の初期 `@<personaId>` メンション抽出は必ず `"[Attached N image(s)]"` 置換前の元テキスト `cleanUserText` に対してのみ行うこと。
作る成果:
  1. `KernelBootstrapConfig` / `KernelBootstrap` の `FileMediaBlobStore`（`stateRootDir` 準拠）＆ `VisionCapabilityResolver` ＆ `contextIdProvider` 配線（`WebResearcher` 遮断）。
  2. `MemoryTurnRecorder`（Guard 3）および `LeadAgent` / `IsolateWorkerHost`（Guard 4）による案 B ライフサイクル制御。
  3. `TaskBoundTurnRunner` / `ActorSessionManager` / `LeadAgent` の `userImages` 伝播、`const AgentTurnStartedEvent` 維持＋`AgentTurnStartedEvent.withImages` 定義、および `AgentPrompts` の `sys_mem_pagein` `mediaId` 案内。
  4. `GroupChatOrchestrator` の画像添付・`chat:group` 無汚染保存・`lastCommittedImageIndexByPersona` 分離による未読トランスクリプト未コミット画像 Step 1 投影・Vision 非対応混在状態機械。
  5. ランタイム統合テスト 3 ファイル（`image_turn_lifecycle_and_guards_test.dart`, `image_mem_pagein_reprojection_test.dart`, `group_chat_image_and_mixed_vision_test.dart`）。
開始条件・依存:
  - WP-2 および WP-3 が両方とも完了していること。
完了条件・確認方法（WP 完了自体は REQ の Acceptance: pass ではない）:
  1. 静的解析（E1）:
     `mise exec -- dart analyze packages/agent_runtime packages/agent_acp` -> `No issues found!`
  2. 自動テスト（E1 & E3-2/E3-3）:
     - `mise exec -- dart test packages/agent_runtime/test/image_turn_lifecycle_and_guards_test.dart packages/agent_runtime/test/image_mem_pagein_reprojection_test.dart packages/agent_runtime/test/group_chat_image_and_mixed_vision_test.dart` -> 全件 pass（`0 fail / 0 skip`）
     - `mise exec -- dart test packages/agent_runtime/test` -> 既存 30 テスト＋新規 3 テストの全 33 ファイル pass（`0 fail / 0 skip`）
     - `mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart --plain-name "Stage 3 E3"` -> pass
  3. 検証必須ケース:
     - [42_ir §5 REQ-03(1)(2)(3)]: マルチステップ ReAct（Step 1 画像＋ツール呼出＋`LlmHookAppendTailNote` → `commitInitialUserPromptIfNeeded` での `invalidateTokenAnchor()` → Step 2 最終回答 → 次ターン）における Step 1 限定実体投影と Step 2+ `[ImageRef]` スタブのみ投影（過去プレフィックス完全一致）、画像のみターン＋`pendingPageDelta`、`exifOrientation: 6` の `[ImageNote]`、Step 1 エラー／キャンセル時の `finally` クリア（次ターン漏洩ゼロ）。
     - [42_ir §5 REQ-04(1)(2)(3)]: 次ターン・Dirty Swap 退避後・スナップショット Resume 後の `sys_mem_pagein({"mediaId": ...})` で `CanonicalToolResultTurn` に base64 が `0` B であり、Step N+1 Segment 2 のみ再投影され Step N+2 で自動クリア＋`invalidateTokenAnchor()` されること、両方指定／不正 ID `EINVAL`、同一ステップ 5 枚目 `EDQUOT: STEP_IMAGE_LIMIT_EXCEEDED`、`CapRight.memManage` 不在/`WebResearcher` での `EPERM`、他コンテキスト／未登場 `mediaId` での `ENOENT: MEDIA_NOT_IN_CONTEXT_HISTORY`（ディスクオラクルゼロ）、Blob 外部削除後の `ENOENT: MEDIA_BLOB_NOT_FOUND`。
     - [42_drv §6 REQ-08(1)(2)(3) & RV-002 反例 A/B/C]: `sendGroupMessage`（テキスト＋画像、画像のみ）での `chat:group` 1 回保存、`@p1 -> @p2` 双方の初回 Step 1 視覚投影と 2 回目発言・次ラウンド重複再送ゼロ＆`sys_mem_pagein` 再参照、非 Vision `@p_text` 混在時の (a) `checking_intent` 非消費スキップ＆`converged_all_pass` 収束、(b) `@p_text` + `@p1` 同時メンションでの `system_notice` 記録＋`@p1` 応答継続、(c) `@p_text` 単独メンションでの幻覚応答ゼロ＆`stopReason == 'error'`（`VISION_NOT_SUPPORTED`）停止、さらに **`RV-002` の 3 反例** —— **反例 A**（同一ラウンドで `checking_intent` `[PASS]` ロールバックした `@p2` が直後に他ペルソナから `@mention` された際に未コミット画像が Step 1 投影され後続 `sys_mem_pagein` も成功すること）、**反例 B**（`checking_intent` で `VISION_NOT_SUPPORTED` スキップされた `@p_text` が同一ラウンド直後に他ペルソナから `@mention` された際にも画像なしテキスト幻覚応答を行わず `VISION_NOT_SUPPORTED` の `system_notice` スキップとなること）、**反例 C**（Round 1 画像投稿時に未実行／`[PASS]` だった `@p2` が Round 2 のテキストのみ `@p2` メンションで Round 1 の未読画像を Step 1 投影＆`sys_mem_pagein` 再参照できること）——、およびバリデーション／`EDQUOT` 失敗時の完全無汚染（タイムライン `0` 件・Blob `0` 個・イベント `0` 件）。
統合先・後続への引き渡し:
  - WP-5（agent_acp サーバー統合）へ引き渡す。
未実施・未解決:
  - 実行前に決める未決事項なし（0 件）。
```

---

### WP-5: `agent_acp` サーバー統合（`initialize` `image: true`・`session/prompt` ルーティング後無汚染保存・`group_chat_send` 画像 RPC・`AcpEventMapper` base64 `0` B 保証）

```text
WP-ID / 目的 / 対応REQ:
  WP-5 / ACP v1 サーバー（agent_acp）において initialize の promptCapabilities.image: true 宣言、session/prompt の画像 ContentBlock 抽出（画像のみターン対応）とメンションルーティング確定後・副作用前の無汚染検証＆Blob 保存＆ChatTimelineEntry メタ記録、_fm_agent_os/group_chat_send の画像添付 RPC 連携、AcpServer 共有 ModelCatalogService 配線、および AcpEventMapper を含む全出力チャネルでの base64 0B 保証を完成させる / REQ-05, REQ-06, REQ-07, REQ-08, REQ-09（対応設計ID: D-1706, D-1707, D-1710§4.2, D-1712§2.1, D-1713§4.1 / 担当役: fm-dev-develop）
必要な入力・参照版:
  - WP-4 完了状態の作業ツリー
  - 仕様正本:
    - 40_specification.md §2.2（副作用許容境界 Fail-Closed 無汚染）
    - 42_spec_drivers_vision_and_acp_chat.md §2.1 [D-1712]（`AcpServer` 共有 `ModelCatalogService` の `KernelBootstrapConfig` 配線）
    - 42_spec_drivers_vision_and_acp_chat.md §3 [D-1706]（`SessionRpcHandlers.onInitialize` の `{'embeddedContext': true, 'image': true}`、`extractPromptInput` の `text`/`resource`/`image` 抽出と空プロンプト `-32602`、`onSessionPrompt` の ① `effectiveSession` ルーティング確定［`userInput.isEmpty` 時のレガシー `@mention` 分岐スキップ］→ ② `ChatTimelineStore.append` / `runTurn` 前の `InlineImageIngestor.ingestBatch` 無汚染実行 → ③ `"[Attached N image(s)]"` ＆ `metadata['images']` 記録 → ④ `runTurn` 実行）
    - 42_spec_drivers_vision_and_acp_chat.md §4.1 [D-1713]（`ChatRpcHandlers.onGroupChatSend` の `message` 任意化・`images` 引数検証・`stopReason == 'error'` 時の `'error'` フィールド返却）
    - 42_spec_blob_validation_and_exif.md §4.2 [D-1710]（`AcpEventMapper.formatToolTitle` の `'Page in media ${args['mediaId']}'` 対応、ACP `session/update`・エラー応答・Timeline・監査ログにおける base64 `0` B 保証）
  - 現行コード参照:
    - packages/agent_acp/lib/src/{acp_server.dart,acp_event_mapper.dart,server/{session_rpc_handlers.dart,chat_rpc_handlers.dart}}
変更する範囲と維持する振る舞い:
  - 排他編集・新規作成ファイル:
    - packages/agent_acp/lib/src/acp_server.dart（拡張）
    - packages/agent_acp/lib/src/acp_event_mapper.dart（拡張）
    - packages/agent_acp/lib/src/server/session_rpc_handlers.dart（拡張）
    - packages/agent_acp/lib/src/server/chat_rpc_handlers.dart（拡張）
    - packages/agent_acp/test/acp_image_prompt_and_group_chat_test.dart（新規テスト）
  - 維持する振る舞い・落とし穴ガード:
    - [ACP 標準ルート純度（acp_protocol.md §3 / §5）] `initialize`, `session/prompt`, `session/update` の標準オブジェクト直下に未知の独自ルートキーを追加しない（`promptCapabilities: {'embeddedContext': true, 'image': true}` は ACP v1 標準キー）。
    - [CLI / バイナリ非変更（E3-5）] `packages/agent_acp/lib/agent_acp.dart`、`packages/agent_acp/lib/src/cli/**`、`packages/agent_acp/bin/*.dart` には一切触れない。
    - [E3-3] `stdout` 直接参照を一切含めない。
    - [エラーコード整合] `InlineImageIngestor.ingestBatch` の `EINVAL` 系失敗は `throwSyscallRpcError`（または JSON-RPC `-32602` / 構造化データ付きエラー）で既存の RPC エラー規約と一貫して返却し、入力 base64 文字列をエラーメッセージ・`data` に一切含めない。
作る成果:
  1. [D-1706]: `SessionRpcHandlers` の `initialize` `image: true`、`extractPromptInput`、メンションルーティング後・副作用前の無汚染画像取り込み＆タイムライン記録。
  2. [D-1713]: `ChatRpcHandlers.onGroupChatSend` の画像添付対応＆エラー情報返却。
  3. [D-1712]: `AcpServer` からセッション `KernelBootstrapConfig` への共有 `ModelCatalogService` 配線。
  4. [D-1710]: `AcpEventMapper` の `sys_mem_pagein` `mediaId` タイトル整形と `session/update` base64 `0` B 維持。
  5. ACP JSON-RPC 統合テスト `acp_image_prompt_and_group_chat_test.dart`。
開始条件・依存:
  - WP-4 が完了していること。
完了条件・確認方法（WP 完了自体は REQ の Acceptance: pass ではない）:
  1. 静的解析（E1）:
     `mise exec -- dart analyze` -> 全 7 パッケージで `No issues found!`
  2. 自動テスト（E1 & E3-1〜E3-5）:
     - `mise exec -- dart test packages/agent_acp/test/acp_image_prompt_and_group_chat_test.dart` -> 全件 pass（`0 fail / 0 skip`）
     - `mise exec -- dart test packages/agent_acp/test` -> 既存 22 テスト（`acp_server_test.dart`, `acp_rpc_params_test.dart`, `stage3_architecture_and_purity_test.dart` 等）＋新規 1 テストの全 23 ファイル pass（`0 fail / 0 skip`）
  3. 検証必須ケース:
     - [42_drv §6 REQ-07(1)(2)(3)]: ① `initialize` 応答の `agentCapabilities.promptCapabilities == {'embeddedContext': true, 'image': true}`、② Mode A・Mode B/C 直接 1:1・Mode B/C `@<personaId>` 先頭メンションルーティングの各経路でテキスト＋画像および画像のみ `session/prompt` が成功し、ルーティング確定後の `effectiveContextId` 配下にのみ EXIF 除去済み Blob が保存され、`_fm_agent_os/chat_history` で `metadata['images']` と画像のみ時 `"[Attached N image(s)]"` が取得できること、③ 空テキスト＋画像 0 枚・非オブジェクト要素・`uri` 指定・5 枚超過・破損画像・`EDQUOT: MEDIA_QUOTA_EXCEEDED` 時にタイムライン追記 `0` 件・新規 Blob `0` 個・セッションターン追加 `0` 件・LLM 送信 `0` 回であること。
     - [42_drv §6 REQ-08 & 42_blob §5 REQ-05(4) & RV-002]: JSON-RPC `_fm_agent_os/group_chat_send` 経由でのテキスト＋画像・画像のみグループ議論、次ラウンド `sys_mem_pagein` 再投影、Vision 非対応混在 3 パターン、ならびに `RV-002` 反例 A（`[PASS]` 後 `@mention` 画像投影）・反例 B（`VISION_NOT_SUPPORTED` スキップ後 `@mention` でのサイレント幻覚応答ゼロ）・反例 C（ラウンド跨ぎ未読画像投影）、および特徴的ピクセル列＋秘密文字列入り `caption` を投入した際の `llm_io.jsonl`・`syscalls.jsonl`・ACP `session/update` 全フレーム・`chat_history`・スナップショット・RPC エラー応答における **画像 base64 部分文字列出現 `0` 件** かつ秘密文字列の `<REDACTED>` マスク成立。
統合先・後続への引き渡し:
  - WP-6（確定実装との突合による現行ドキュメント As-Built 同期）および WP-7（最終独立統合検証・AOT 3 `.exe` 再ビルド・実デーモン `E2` 観測）へ引き渡す。
未実施・未解決:
  - 実行前に決める未決事項なし（0 件）。
```

---

### WP-6: 現行ドキュメント As-Built 同期（`README` 日英・`architect.md`・`ref_kernel.md`・`reference.md`・`feature.md`・`acp_protocol.md`）

```text
WP-ID / 目的 / 対応REQ:
  WP-6 / WP-1〜WP-5 で確定した実装コードと現行ドキュメントを照合し、本書 §1.4 で特定した更新対象 7 文書に確定済みの画像入力・コンテキスト単位 Blob 管理・sys_mem_pagein 過去画像再投影・グループチャット画像共有仕様を過不足なく反映する / REQ-02, REQ-04, REQ-07, REQ-08, REQ-09（対応設計ID: D-1702, D-1706, D-1707, D-1711, D-1713 / 担当役: fm-dev-develop）
必要な入力・参照版:
  - WP-5 完了状態の作業ツリー（確定実装コード：`SessionRpcHandlers`, `ChatRpcHandlers`, `FileMediaBlobStore`, `InlineImageIngestor`, `PureDartImageSanitizer`, `VisionCapabilityResolver`, `buildMemPageinToolSchema` を直接参照）
  - 仕様正本:
    - 本書 §1.4（現行ドキュメント As-Built 更新要否照合表）
    - 30_requirement.md §1（後続移管 2 件・対象外 2 件の境界）、§2（REQ-01〜REQ-09）
    - 40_specification.md §1〜§3、および 3 本の 42_spec_*.md
変更する範囲と維持する振る舞い:
  - 排他編集ファイル（すべて Markdown 文書のみ；製品 `.dart` コード・テスト・`docs/ref_cli.md`・`docs/ref_app.md`・`docs/plan_index.md`・プラン内文書の編集は一切禁止）:
    - README.md（更新）
    - README.en.md（更新）
    - docs/architect.md（更新）
    - docs/ref_kernel.md（更新）
    - docs/reference.md（更新）
    - docs/feature.md（更新）
    - docs/cheatsheet/acp_protocol.md（更新）
  - 維持する振る舞い・落とし穴ガード:
    - [確定実装のみ反映] 後続移管項目（EXIF ピクセル物理回転、Phase 2 スクリーンショット syscall）や今回対象外項目（`acp_cli_client` / `acp_kanban_app` の画像添付・プレビューフロントエンド UI、外部画像 URI フェッチ）があたかも実装済みであるかのような誤記を一切書かないこと。
    - [日英同義] `README.md` と `README.en.md` の更新箇所（`agent_os_daemon.exe` の ACP v1 画像入力対応補足）は日英同義に保つこと。
    - [数値・エラー理由の実装一致] 制限値（PNG/JPEG/WebP、1 枚 `5 MiB`、1 ターン `4 枚` / `12 MiB`、`4096px` / `16 MP` / `20:1`、コンテキストクオータ `100 MiB / 50 枚`）および RPC パラメータ名が確定コードの定数と 100% 一致していること。
作る成果:
  1. `docs/architect.md`: §1 パッケージ主要コンポーネント、§2 `sys_mem_pagein`（`mediaId` 再投影追記、総数 51 種維持）、§3 単一ステップ Segment 2 画像投影＆`[ImageRef]` スタブ、§4 `<target_repo>/.agent_os/media/` ＆ `<bot_home>/.agent_os/media/` 追加、§6 `llm_vision_multimodal.md` リンク追加。
  2. `docs/ref_kernel.md`: §3 `initialize`（`promptCapabilities.image: true`）、`session/prompt`（インライン base64 `type: "image"` 契約・制限値・画像のみターン可・`uri` 非対応）、`_fm_agent_os/group_chat_send`（`images` 添付・Vision 非対応混在時の安全挙動）、`_fm_agent_os/chat_history`（`metadata.images`）。
  3. `docs/reference.md`: §5.2 自動生成ディレクトリ表および §7 永続ファイル一覧への `.agent_os/media/` 追加。
  4. `docs/feature.md`: §4 マルチモーダル画像入力・Prefix Cache 保護単一ステップ投影・`sys_mem_pagein` 再投影・純 Dart 無劣化 EXIF 除去、§7 グループチャット画像共有の簡潔追記。
  5. `docs/cheatsheet/acp_protocol.md`: §2 `initialize` / `session/prompt` の ACP v1 画像 ContentBlock 受理境界・base64 非露出境界の追記。
  6. `README.md` & `README.en.md`: `build/agent_os_daemon.exe` 説明への ACP v1 画像入力＆コンテキスト仮想メモリ対応の日英同義簡潔追記。
開始条件・依存:
  - WP-5 が完了し、全製品コードが確定していること。
完了条件・確認方法（WP 完了自体は REQ の Acceptance: pass ではない）:
  1. 実装コードとの突合確認（E3）:
     - 更新した 7 文書に記載した RPC 名・フィールド名・制限値・保存パス（`.agent_os/media/<encodedContextId>/<sha256>.<ext>`）を確定実装コードと 1 項目ずつ突合し、不一致が `0` 件であること。
     - `docs/architect.md` §6 からの `./cheatsheet/llm_vision_multimodal.md` 相対リンクが実在ファイルを指していること。
     - `docs/ref_cli.md` / `docs/ref_app.md` が無変更であり、`README.md` / `README.en.md` に対象外フロントエンド UI の誤記がないこと。
統合先・後続への引き渡し:
  - WP-7（`fm-dev-tester` による最終独立統合検証・AOT 3 `.exe` 再ビルド・実機 `E2` 観測・`55_verification_report.md` 作成）へ引き渡す。
未実施・未解決:
  - 実行前に決める未決事項なし（0 件）。
```

---

### WP-7: 最終独立統合検証（全 7 パッケージ解析・テスト、単体 AOT 3 `.exe` 再ビルド、ローカルループバック HTTP モック＋実デーモン `E2` 観測、`55_verification_report.md` 作成）

```text
WP-ID / 目的 / 対応REQ:
  WP-7 / WP-1〜WP-6 の全成果が統合された作業ツリーに対して、Web アセット同期チェック、全 7 パッケージ静的解析、単体 AOT 3 .exe 最新再ビルド、全 7 パッケージ自動テスト一括実行（既存 125 件＋新規 11 件＝計 136 件、E3-1〜E3-5 純度＆クリーン PATH AOT 純度含む）、ローカルループバック HTTP モック LLM＋実デーモンプロセス（dart run およびクリーン PATH 単体 build/agent_os_daemon.exe）での E2 実機観測、ならびに E3 構造・依存・文書最終照合を実施し、検証報告書 55_verification_report.md を作成する / REQ-01, REQ-02, REQ-03, REQ-04, REQ-05, REQ-06, REQ-07, REQ-08, REQ-09 全件（対応設計ID: D-1701〜D-1713 全件 / 担当役: fm-dev-tester ※万一不具合が検出された場合は自分で製品コードを修正せず leader へ報告し、fm-dev-develop による修正後に再検証する）
必要な入力・参照版:
  - WP-1〜WP-6 すべてが完了した作業ツリー
  - 仕様・検証範囲正本:
    - 30_requirement.md §2（REQ-01〜REQ-09 受入条件・確認方法 / 証跡区分）、§4（必須確認範囲 E1 / E2 / E3 と対象外 §4.2）
    - 40_specification.md §2〜§4
    - 42_spec_ir_memory_and_pagein.md §5、42_spec_blob_validation_and_exif.md §5、42_spec_drivers_vision_and_acp_chat.md §6
変更する範囲と維持する振る舞い:
  - 生成・作業対象（製品 `.dart` コード・テスト・現行文書の書き換え禁止）:
    - build/agent_os_daemon.exe, build/acp_cli_client.exe, build/acp_kanban_app.exe（`mise run build` による最新 AOT 再生成）
    - docs/plan_20261215_image_input/55_verification_report.md（新設：E1 / E2 / E3 全検証コマンド・観測結果・検索アンカー付き証跡記録）
    - 実機観測（E2）用の一時 `.jj` リポジトリ・Bot Home・テスト画像生成／ローカルループバック HTTP モックハーネスを作る場合は `.planworks/` 配下（または OS 一時ディレクトリ）のみを使用し、`docs/` 配下には一時ファイルを一切作成せず、観測完了後に `.planworks/` 内の不要な一時ファイルを清掃すること。
  - 維持する振る舞い:
    - 外部有償クラウド LLM API への実課金ライブ通信は行わず、実機観測（E2）はローカルループバック（`127.0.0.1:<port>`）の決定論的 HTTP モック LLM サーバー（`--ollama-url` / `--openai-url` 等）を用いて 100% 再現可能に観測する（30_requirement.md §4.1 #2, §4.2）。
    - 既存テストの skip・緩和・削除を一切行わない。
作る成果:
  1. 最新ソースから再コンパイルされた単体 AOT 3 バイナリ（`build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe`）。
  2. 独立検証報告書 `docs/plan_20261215_image_input/55_verification_report.md`（対象ソース版・環境、①〜⑥ の全実行コマンド・期待値と実測値、`REQ-01`〜`REQ-09` ごとの `E1`/`E2`/`E3` 証跡アンカー対応表を記録）。
開始条件・依存:
  - WP-1〜WP-6 がすべて完了していること。
完了条件・確認方法（以下の ①〜⑥ をこの順序ですべて成功させること。WP 完了自体は REQ の Acceptance: pass ではない）:
  1. ① Web 埋め込みアセット同期チェック（E1 / REQ-09）:
     `mise exec -- dart run packages/agent_workbench/tool/embed_web_assets.dart --check` -> `exitCode == 0`
  2. ② 全 7 パッケージ静的解析（E1 / REQ-09）:
     `mise exec -- dart analyze` -> 全 7 パッケージで `No issues found!`（`0 issues`）
  3. ③ 単体 AOT 3 `.exe` の最新ソースからの一括再ビルド（E1 / REQ-09 / D-1707）:
     `mise run build` -> `build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe` の全 3 バイナリがエラーなく生成されること
  4. ④ 全 7 パッケージ自動テスト一括実行（E1 / E3-1〜E3-5 / REQ-01〜REQ-09）:
     `mise exec -- dart test packages/agent_wire/test packages/agent_kernel/test packages/agent_domain/test packages/agent_drivers/test packages/agent_runtime/test packages/agent_acp/test packages/agent_workbench/test`
     -> 既存 `125` ファイル＋新規 `11` ファイル（計 **`136` ファイル**、`stage3_architecture_and_purity_test.dart` の `E3-1`〜`E3-5` およびクリーン `PATH` AOT 純度テストを含む）が **`0 fail / 0 skip`** で 100% pass すること
  5. ⑤ ローカルループバック HTTP モック LLM ＋ 実デーモンプロセス実行観測（E2 / REQ-04, REQ-06, REQ-07, REQ-08, REQ-09）:
     - **形態 A（JIT）**: `mise exec -- dart run packages/agent_acp/bin/agent_os_daemon.dart ...`
     - **形態 B（クリーン `PATH` 単体 AOT）**: `PATH` から `dart` と `mise` を除外したクリーン環境（`where.exe dart != 0` かつ `where.exe mise != 0` を実行確認し、Windows `System32` と `jj` のみ保持）で `build\agent_os_daemon.exe`（および `build\acp_cli_client.exe --help` / `build\acp_kanban_app.exe --help` の単体起動確認）を起動し、stdio JSON-RPC 2.0 NDJSON でローカルループバック HTTP モック LLM（`127.0.0.1:<port>`）と接続して以下を実観測する:
       (a) `REQ-07` & `REQ-09`: `initialize` 応答で `agentCapabilities.promptCapabilities.image == true` が返り、デーモン `stdout` の全出力行が 100% 有効な JSON-RPC NDJSON フレームであること。
       (b) `REQ-06` & `REQ-07` & `REQ-04`: `session/new` → EXIF 付き画像の `session/prompt`（マルチステップ：Step 1 でモック LLM が EXIF 除去済み画像 Wire を実受信してツール呼出を返し、Step 2 では画像バイナリが消え `[ImageRef ...]` スタブのみ受信すること）→ 次ターンでモック LLM に `sys_mem_pagein({"mediaId": "<mediaId>"})` を呼ばせ、直後の Step N+1 で同一画像 Wire が再受信され Step N+2 で再び自動クリアされて最終回答が完了すること → `_fm_agent_os/chat_history` および `.agent_os/logs/<sessionId>/{llm_io,syscalls}.jsonl` に base64 が `0` B であること。
       (c) `REQ-06` & `REQ-07`（異常系・無汚染）: ① サイズ超過または不正画像・`uri` 指定の `session/prompt` がエラー拒否されタイムライン追記 `0` 件・新規 Blob `0` 個・モック LLM 受信 `0` 回であること、② Vision 非対応エラー（モックが HTTP 400 または Ollama HTTP 500 `"missing data required for image input"` を返却）時にリトライ `0` 回（モック受信 `1` 回のみ）で `VISION_NOT_SUPPORTED` エラー応答が返ること。
       (d) `REQ-08`: Bot Home（Vision 対応 `@p1`, `@p2` と Vision 非対応 `@p_text` 混在）に対する `_fm_agent_os/group_chat_send` で、`chat:group` スコープに Blob が 1 回保存され、`@p1` と `@p2` がそれぞれ Step 1 で画像を受信して議論し、`@p_text` がラウンドロビン `checking_intent` でエラー崩壊せず安全スキップ収束すること（および `@p_text` 単独メンション時は `stopReason == "error"` / `VISION_NOT_SUPPORTED` で明示停止すること）。
  6. ⑥ `E3` 構造・依存・文書最終照合と一時領域清掃（REQ-01, REQ-02, REQ-05, REQ-09）:
     - ルートおよび全 7 パッケージの `pubspec.yaml` が基準版から無変更（外部画像ライブラリ・FFI 追加 `0` 件）であることを確認。
     - `packages/agent_kernel/lib/**` の `E3-1` 境界、`WebResearcher` の `MediaBlobStore` 非保持、`LlmChatSyscallExecutor` / `AcpEventMapper` / `ChatTimelineStore` の base64 非混入構造、および `WP-6` 更新 7 文書の整合を確認。
     - `.planworks/` 内の不要な一時検証ディレクトリ・ファイルを削除清掃し、`55_verification_report.md` を保存する。
統合先・後続への引き渡し:
  - `55_verification_report.md` と `90_status.md` 転記用の `E1` / `E2` / `E3` Evidence アンカー一式を Lv.2 `implement` leader へ返却する。leader は結果照合・`90_status.md` 更新後、独立した `fm-dev-acceptance` を起動して `REQ-01`〜`REQ-09` の受け入れ判定を実施する。
未実施・未解決:
  - 実行前に決める未決事項なし（0 件）。
```

---

## 4. 網羅性クロスチェック（`REQ-01`〜`REQ-09` × `D-1701`〜`D-1713` × `WP` × テスト資産）

### 4.1 設計 ID（`D-1701` 〜 `D-1713`：全 13 件一意）× 担当 WP × 検証手段クロスチェック表

| 設計 ID | 設計項目要約（正本リンク） | 対応 REQ | 実装・文書 WP | 独立検証 WP | 主検証テストファイル / 確認手段 |
| :---: | :--- | :---: | :---: | :---: | :--- |
| **`D-1701`** | Ring 0 画像メタ参照型（`ImageAttachmentRef`, `MediaBlobStore`, `VisionCapability`）と 2 スロット IR（[42_ir](./42_spec_ir_memory_and_pagein.md) §1） | `REQ-01`, `REQ-03`, `REQ-04` | `WP-1` | `WP-7` | `packages/agent_kernel/test/image_ir_and_projection_test.dart`, `stage3_architecture_and_purity_test.dart` (`E3-1`) |
| **`D-1702`** | `SessionKey.contextId` エンコーダと `FileMediaBlobStore`（`stateRootDir`・symlink 拒否・`100 MiB/50 枚`・VFS/`WebResearcher` 隔離）（[42_blob](./42_spec_blob_validation_and_exif.md) §1） | `REQ-02` | `WP-1`(§1.1), `WP-2`(§1.2, §1.3), `WP-4`(配線), `WP-6`(文書) | `WP-7` | `packages/agent_domain/test/session_key_context_dir_test.dart`, `packages/agent_drivers/test/file_media_blob_store_test.dart`, `web_researcher_isolation_test.dart` (`E3`) |
| **`D-1703`** | 案 B 単一ステップ投影・`[ImageRef]`/`[ImageNote]` スタブ・4 契約ガード・512px タイル見積り（[42_ir](./42_spec_ir_memory_and_pagein.md) §3） | `REQ-03`, `REQ-04` | `WP-1`(§3.1, §3.3), `WP-3`(Guard 1/2), `WP-4`(Guard 3/4) | `WP-7` | `image_ir_and_projection_test.dart`, `llm_multimodal_wire_and_vision_test.dart`, `packages/agent_runtime/test/image_turn_lifecycle_and_guards_test.dart` |
| **`D-1704`** | 純 Dart 画像コンテナ検証・無劣化 EXIF/メタ除去（PNG/JPEG/WebP）＆ `Orientation` (`0x0112`) パーサ（[42_blob](./42_spec_blob_validation_and_exif.md) §3） | `REQ-05` | `WP-2` | `WP-7` | `packages/agent_drivers/test/image_validation_and_sanitizer_test.dart` |
| **`D-1705`** | `LlmChatSyscallExecutor` 送信直前 Blob 解決と全 7 ドライバ Wire 投影（OpenAI `"detail": "high"` 等）（[42_drv](./42_spec_drivers_vision_and_acp_chat.md) §1） | `REQ-06` | `WP-1`(§1.1), `WP-3`(§1.1, §1.2), `WP-4`(配線) | `WP-7` | `packages/agent_drivers/test/llm_multimodal_wire_and_vision_test.dart`, `WP-7` 実デーモン `E2` |
| **`D-1706`** | ACP `initialize` (`image: true`)・`session/prompt` 画像抽出・ルーティング後無汚染保存・Timeline 記録（[42_drv](./42_spec_drivers_vision_and_acp_chat.md) §3） | `REQ-07` | `WP-4`(伝播), `WP-5`(RPC 本体), `WP-6`(文書) | `WP-7` | `packages/agent_acp/test/acp_image_prompt_and_group_chat_test.dart`, `WP-7` 実デーモン `E2` |
| **`D-1707`** | 7 パッケージ Pure-Wire（`E3-1`〜`E3-5`）・外部依存/FFI ゼロ・既存 125 テスト非回帰・単体 AOT 3 `.exe` ＆ `web:check`（[42_drv](./42_spec_drivers_vision_and_acp_chat.md) §5） | `REQ-09` | `WP-1`〜`WP-6` | `WP-7` | `stage3_architecture_and_purity_test.dart`, 全 7 pkg 136 テスト, `embed_web_assets.dart --check`, `mise run build`, `WP-7` クリーン `PATH` AOT `E2` & `pubspec` `E3` |
| **`D-1708`** | `[D-817]` スナップショット互換（`schemaVersion == 1`・`redactTurnPreservingSignatures`・欠損 Resume）＆ `DirtySwapRecord`（[42_ir](./42_spec_ir_memory_and_pagein.md) §2） | `REQ-01`, `REQ-04`, `REQ-05` | `WP-1`(IR/Record), `WP-2`(Snapshot/SwapStore) | `WP-7` | `packages/agent_drivers/test/session_snapshot_image_compat_test.dart`, `dirty_swap_image_summary_test.dart`, `image_mem_pagein_reprojection_test.dart` |
| **`D-1709`** | インライン base64 入力バリデータ（`uri`/`data:` 拒否・`base64Decode` 前 `6,990,508` chars OOM 拒否・4 枚/`12 MiB`・`4096px`/`16MP`/`20:1`）（[42_blob](./42_spec_blob_validation_and_exif.md) §2） | `REQ-05` | `WP-2` | `WP-7` | `packages/agent_drivers/test/image_validation_and_sanitizer_test.dart`, `acp_image_prompt_and_group_chat_test.dart` |
| **`D-1710`** | `SecretRedactor` 構造化フィールド保護と全監査ログ・ACP 通知・Timeline・エラー応答での base64 `0` B 保証（[42_blob](./42_spec_blob_validation_and_exif.md) §4） | `REQ-01`, `REQ-05`〜`REQ-08` | `WP-1`, `WP-2`, `WP-3`, `WP-4`, `WP-5` | `WP-7` | `session_snapshot_image_compat_test.dart`, `llm_multimodal_wire_and_vision_test.dart`, `acp_image_prompt_and_group_chat_test.dart`, `WP-7` `E2`/`E3` |
| **`D-1711`** | `sys_mem_pagein` 過去画像単一ステップ再投影・`CapRight.memManage`＋自コンテキスト履歴所属認可・`pg_XXXX` 互換（[42_ir](./42_spec_ir_memory_and_pagein.md) §4） | `REQ-04` | `WP-2`(syscall 本体), `WP-4`(配線＆Prompts), `WP-6`(文書) | `WP-7` | `packages/agent_runtime/test/image_mem_pagein_reprojection_test.dart`, `page_freshness_and_window_test.dart`, `WP-7` 実デーモン `E2` |
| **`D-1712`** | 2 段構え Vision 判定（カタログ HTTP 0 回・Ollama `showPayload` 直接参照・事前 `EINVAL`・400/422/500/NDJSON `EPROVIDER` 正規化＆既知 `supported` 400 保護）（[42_drv](./42_spec_drivers_vision_and_acp_chat.md) §2） | `REQ-06` | `WP-3`(本体), `WP-4` & `WP-5`(カタログ配線) | `WP-7` | `packages/agent_drivers/test/llm_multimodal_wire_and_vision_test.dart`, `WP-7` 実デーモン `E2` |
| **`D-1713`** | グループチャット `group_chat_send` 画像対応・`chat:group` 無汚染保存・未読画像投影・非 Vision 混在状態機械（[42_drv](./42_spec_drivers_vision_and_acp_chat.md) §4） | `REQ-08` | `WP-4`(Orchestrator), `WP-5`(RPC), `WP-6`(文書) | `WP-7` | `packages/agent_runtime/test/group_chat_image_and_mixed_vision_test.dart`, `acp_image_prompt_and_group_chat_test.dart`, `WP-7` 実デーモン `E2` |

### 4.2 `REQ-01` 〜 `REQ-09` 逆引きトレーサビリティ表（`90_status.md` REQ 表 `WP` 列転記用）

| REQ ID | 要求要約 | 対象設計 ID（[40_specification.md](./40_specification.md) §4.2 一致） | 実装・文書 WP | 全体検証 WP | `90_status.md` `WP` 列転記値 | 証跡区分 | 主テスト・検証資産 |
| :---: | :--- | :--- | :--- | :---: | :--- | :---: | :--- |
| **`REQ-01`** | Ring 0 Canonical IR 拡張（`ImageAttachmentRef`, `MediaBlobStore` IF, `VisionCapability`, `CanonicalUserTurn`, `EphemeralTailSegment`, `ProjectedMessage`）と `[D-817]` スナップショット／`DirtySwapRecord` 後方互換 | `D-1701, D-1708, D-1710` | `WP-1`, `WP-2` | `WP-7` | `WP-1, WP-2, WP-7` | `E1`, `E3` | `image_ir_and_projection_test.dart`, `session_snapshot_image_compat_test.dart`, `dirty_swap_image_summary_test.dart`, `stage3_architecture_and_purity_test.dart` (`E3-1`) |
| **`REQ-02`** | `SessionKey.contextId` スコープ `FileMediaBlobStore`・衝突ゼロパス制御・台帳レス `100 MiB / 50 枚` クオータ・symlink Fail-Closed・VFS/`WebResearcher` 隔離 | `D-1702` | `WP-1`, `WP-2`, `WP-4`, `WP-6` | `WP-7` | `WP-1, WP-2, WP-4, WP-6, WP-7` | `E1`, `E3` | `session_key_context_dir_test.dart`, `file_media_blob_store_test.dart`, `image_mem_pagein_reprojection_test.dart`, `WebResearcher` 構造照合 (`E3`) |
| **`REQ-03`** | 案 B メモリ寿命（Step 1 Segment 2 実体投影 → `commitInitialUserPromptIfNeeded` クリア＋`invalidateTokenAnchor()` → Step 2+ `[ImageRef]` スタブ、4 契約ガード）と 512px タイル式見積り | `D-1701, D-1703` | `WP-1`, `WP-3`, `WP-4` | `WP-7` | `WP-1, WP-3, WP-4, WP-7` | `E1` | `image_ir_and_projection_test.dart`, `llm_multimodal_wire_and_vision_test.dart`, `image_turn_lifecycle_and_guards_test.dart` |
| **`REQ-04`** | `sys_mem_pagein` による過去画像（Segment 1 / Dirty Swap）単一ステップ Segment 2 再投影＋自動クリア、既存 `pg_XXXX` 互換、`CapRight.memManage`＋自コンテキスト所属認可＋Blob 欠損 `ENOENT` | `D-1701, D-1703, D-1708, D-1711` | `WP-1`, `WP-2`, `WP-4`, `WP-6` | `WP-7` | `WP-1, WP-2, WP-4, WP-6, WP-7` | `E1`, `E2` | `image_mem_pagein_reprojection_test.dart`, `page_freshness_and_window_test.dart`, `WP-7` 実デーモン `E2`（`55_verification_report.md`） |
| **`REQ-05`** | 画像バリデーション・`base64Decode` 前 OOM 早期拒否（5 MiB/枚・4 枚・12 MiB・4096px/16MP/20:1・PNG/JPEG/WebP 限定）・純 Dart 無劣化 EXIF 除去＆`Orientation`・`SecretRedactor` 境界＆全ログ base64 0 B | `D-1704, D-1708, D-1709, D-1710` | `WP-1`, `WP-2`, `WP-3`, `WP-5` | `WP-7` | `WP-1, WP-2, WP-3, WP-5, WP-7` | `E1`, `E3` | `image_validation_and_sanitizer_test.dart`, `session_snapshot_image_compat_test.dart`, `acp_image_prompt_and_group_chat_test.dart`, `LlmChatSyscallExecutor` 監査構造照合 (`E3`) |
| **`REQ-06`** | 全 7 LLM プロバイダ画像 Wire 投影（最小変更原則・OpenAI `"detail": "high"`）と 2 段構え Vision 判定・エラー正規化（リトライ 0 回・既知 `supported` 400 保護・握りつぶし禁止） | `D-1705, D-1710, D-1712` | `WP-1`, `WP-3`, `WP-4`, `WP-5` | `WP-7` | `WP-1, WP-3, WP-4, WP-5, WP-7` | `E1`, `E2` | `llm_multimodal_wire_and_vision_test.dart`, `WP-7` ループバック HTTP モック接続実デーモン `E2`（`55_verification_report.md`） |
| **`REQ-07`** | ACP `initialize` (`promptCapabilities.image: true`)・`session/prompt` 画像抽出（画像のみ可）・ルーティング確定後かつ副作用前の無汚染検証保存・`ChatTimelineEntry` メタ記録 | `D-1706, D-1710` | `WP-2`, `WP-4`, `WP-5`, `WP-6` | `WP-7` | `WP-2, WP-4, WP-5, WP-6, WP-7` | `E1`, `E2` | `acp_image_prompt_and_group_chat_test.dart`, `WP-7` 実デーモン stdio JSON-RPC `E2`（`55_verification_report.md`） |
| **`REQ-08`** | グループチャット（`_fm_agent_os/group_chat_send` / `GroupChatOrchestrator`）画像添付・`chat:group` ゼロコピー無汚染保存・未読画像 Step 1 投影＆`sys_mem_pagein` 連携・Vision 非対応混在安全制御 | `D-1710, D-1713` | `WP-2`, `WP-4`, `WP-5`, `WP-6` | `WP-7` | `WP-2, WP-4, WP-5, WP-6, WP-7` | `E1`, `E2` | `group_chat_image_and_mixed_vision_test.dart`, `acp_image_prompt_and_group_chat_test.dart`, `WP-7` 実デーモン `group_chat_send` `E2`（`55_verification_report.md`） |
| **`REQ-09`** | 7 パッケージ Pure-Wire 境界（`E3-1`〜`E3-5`）・外部画像パッケージ／FFI 追加ゼロ・デーモン `stdout` 純度・既存 125 テスト非回帰・単体 AOT 3 `.exe` ＆ `web:check` 維持 | `D-1707` | `WP-1`〜`WP-6` | `WP-7` | `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7` | `E1`, `E2`, `E3` | `stage3_architecture_and_purity_test.dart`, 既存 125＋新規 11＝全 136 テスト, `embed_web_assets.dart --check`, `mise run build`, `WP-7` クリーン `PATH` 単体 AOT `E2` ＆ `pubspec`/現行文書 `E3` |

---

## 5. `implement` 工程開始時の割り当て可能状態サマリ

| 区分 | 対象 WP | 条件・備考 |
| :--- | :---: | :--- |
| **計画 `ready` 確定直後に即時開始できる作業** | **`WP-1`** | 基準版 `8c8265d8a046d1d838d0eae5473ab67412ee39fe` から先行依存なしで即時開始可能。 |
| **先行 WP 完了待ちの作業（共有作業ツリー 2 並列実行可）** | **`WP-2`**, **`WP-3`** | `WP-1` 完了後、バレル export ファイル（`WP-2`: `agent_drivers.dart`、`WP-3`: `llm_drivers.dart`）を含め編集ファイル衝突 `0` 件で共有作業ツリー上での 2 並列実行（または `WP-2 -> WP-3` 直列実行）が可能。 |
| **合流後の上位統合・現行文書同期・最終独立検証作業** | **`WP-4`** → **`WP-5`** → **`WP-6`** → **`WP-7`** | `WP-2` かつ `WP-3` 完了後に `WP-4`（`agent_runtime` 統合）→ `WP-5`（`agent_acp` サーバー統合）→ `WP-6`（確定実装に基づく現行 7 文書 As-Built 同期）→ `WP-7`（`fm-dev-tester` による全 7 パッケージ回帰・単体 AOT 3 `.exe` 再ビルド・ループバック HTTP モック＋実デーモン `E2` 観測・`55_verification_report.md` 作成）の順で実行し、完了後に独立 `fm-dev-acceptance` へ引き渡す。 |
