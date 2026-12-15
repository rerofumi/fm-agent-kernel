# 60_review_packet.md — 利用者向けレビュー案内（Agent Kernel 画像入力＆仮想コンテキストメモリ管理拡張）

- **プランディレクトリ**: `docs/plan_20261215_image_input/`
- **計画版 / 状態**: 初回計画版 `r1` / **`ready`**（初回独立レビュー `PT-05` の `Must-fix` 2 件を解消し、独立差分再確認 `PT-05b` 通過：`Critical: 0 件 / Must-fix: 0 件 / Suggest: 2 件`）
- **基準ソース版**: Git HEAD `8c8265d8a046d1d838d0eae5473ab67412ee39fe`（`jj @-`: `oqqxwqwz 8c8265d8`、既存テスト `125` ファイル）

---

## 1. 利用者の判断事項（最初にご確認ください）

- **実装開始前に必要な新規のご判断**: **なし（`0` 件）**
  - 事前検討ログ（[board_1797308068088.md](./board_1797308068088.md)）および開始時のご指示（① `SessionKey.contextId` スコープによる Blob 管理、② Phase 1 全範囲 ＋ Phase 1.5 ① `sys_mem_pagein` 過去画像再投影 ＋ Phase 1.5 ② `_fm_agent_os/group_chat_send` グループチャット画像対応までを今回実装範囲、③ `Full` 区分）に基づき、外部プロバイダ一次仕様の裏取り（`PT-01`）と基準版実コード・既存 125 テストとの突合レビュー（`PT-05` / `PT-05b`）まで完了しています。
  - このまま次工程 `fm-dev-implement`（`WP-1` から着手）へ進行可能です。

- **計画工程で一次資料・実コード照合により確定した主要技術判断（確認のみ・変更希望がある場合のみお知らせください）**:

| 論点 | 確定した設計（推奨・採用案） | 理由・利用者への効果 | 見送った代案 |
| :--- | :--- | :--- | :--- |
| **`contextId` スコープの Blob 保存とクオータ**（`REQ-02`, `[D-1702]`） | `<stateRootDir>/.agent_os/media/<safeContextPrefix>__<sha256_12>/<sha256>.<ext>` に格納し、コンテキスト単位で `100 MiB / 50 枚`（`EDQUOT: MEDIA_QUOTA_EXCEEDED`）を台帳レス判定 | 1:1 チャットやカード間の物理隔離を保ちつつ、`chat:group` では全ペルソナが同一 Blob をゼロコピー共有・`sys_mem_pagein` 再参照できる | `<safeSessionId>` 単位保存（グループチャットでペルソナごとに重複保存が必要になるため不採用） |
| **単一ステップ Segment 2 投影＋`sys_mem_pagein` 再投影の 2 スロット分離**（`REQ-03`, `REQ-04`, `[D-1701]`, `[D-1703]`, `[D-1711]`） | `EphemeralTailSegment` を Step 1 初期入力用の `currentUserImages` と `sys_mem_pagein` 再投影用の `pagedInImages` に分離し、どちらも 1 LLM ステップ送信直後に自動クリア＋`invalidateTokenAnchor()`。Segment 1 は `[ImageRef <mediaId>: ...]` テキストスタブのみ保持 | KV Prefix Cache を 1 バイトも壊さず毎ステップの画像トークン課金を抑えつつ、必要な瞬間だけ過去画像（Dirty Swap 退避後含む）を再確認できる | Segment 1 常駐案（毎ステップ数千トークン再課金）、`role: tool` 画像返却案（プロバイダ非互換＆キャッシュ破壊） |
| **OpenAI Responses API `"detail": "high"` 明示と 2 段 Vision 判定**（`REQ-06`, `[D-1705]`, `[D-1712]`） | `OpenAiDriver` の `input_image` に `"detail": "high"` を明示付与。Vision 判定はカタログ／Ollama 10 分 `showPayload['capabilities']` 直接参照による事前 `EINVAL: VISION_NOT_SUPPORTED` と、未知モデル 400/422 および画像拒否本文（Ollama HTTP 500 `"missing data required for image input"` 含む）の `EPROVIDER: VISION_NOT_SUPPORTED`（リトライ `0` 回）正規化の 2 段構え | OpenAI 最新世代（`gpt-5.5`〜`gpt-6-astra`）で `detail` 省略時に `"original"`（最大 19,661 tokens/枚）へ膨張する問題を防ぎ、非 Vision モデルでのハルシネーションと無意味リトライをゼロにする | `detail` 省略（トークン見積りを約 7 倍超過）、HTTP 400 のみ正規化（Ollama の HTTP 500 非対応応答を取り逃がすため不採用） |
| **グループチャットの未読画像コミット境界と非 Vision 混在制御**（`REQ-08`, `[D-1713]`, `RV-002`） | テキスト既読位置とは別に非 `[PASS]` コミット完了時のみ進める `lastCommittedImageIndexByPersona` を持ち、未コミット画像を最大 4 枚抽出。非 Vision モデルは `checking_intent` で非消費スキップ、一部非対応時は `system_notice` 明示＋対応ペルソナ継続、有効応答者 `0` 人時は `VISION_NOT_SUPPORTED` で明示停止 | `[PASS]` ロールバック後やラウンド跨ぎの `@mention` でも画像を見落とさず、非 Vision ペルソナが 1 人混在していても議論がクラッシュせず幻覚発言も起きない | 1 人のエラーでラウンド全体を即異常終了する現行動作、または画像を黙って剥がしてテキストのみ渡す案（幻覚防止違反のため却下） |

---

## 2. 誰のどんな操作・結果がどう変わるか

1. **ACP `session/prompt` で画像付き質問・画像のみ投稿が可能になる（`REQ-05`, `REQ-06`, `REQ-07`）**
   - `initialize` が `promptCapabilities: {embeddedContext: true, image: true}` を返し、`tsukaishi` 等の ACP クライアントから PNG / JPEG / WebP（1 枚 5 MiB・1 ターン最大 4 枚／合計 12 MiB、解像度 4096px・16MP・比率 20:1 以内）をインライン base64 で送信できます。
   - 保存・送信前に純 Dart で EXIF（GPS 等）・XMP・テキストチャンクが無劣化除去され（`Orientation = 2..8` は検知して注記付与）、全 7 LLM プロバイダ（`openai`, `openrouter`, `nous-portal`, `openai-compat`, `gemini`, `local-ollama`, `ollama-cloud`）へ投影されます。
   - 不正画像やクオータ超過時は `base64Decode` 前ガードを含む事前検証で弾かれ、タイムライン `0` 件・新規 Blob `0` 個・LLM 送信 `0` 回の完全無汚染が保証されます。
2. **Prefix Cache を維持したまま、`sys_mem_pagein` で過去画像をいつでも再確認できる（`REQ-01`, `REQ-03`, `REQ-04`）**
   - 画像バイナリは当ターン Step 1 のみ Segment 2 で送られ、Step 2 以降・次ターン以降は軽量な `[ImageRef <mediaId>: ...]` スタブになるため、過去ターンのプロンプトキャッシュが維持されます。
   - 数ターン後や Dirty Page Swap 退避後にコードと画像を突き合わせたくなった際は、エージェントが `sys_mem_pagein({"mediaId": "<mediaId>"})` を呼ぶことで、次の 1 ステップだけ Segment 2 に画像を再投影して視覚確認できます（既存の `{"pageId": "pg_XXXX"}` も 100% 互換維持）。
3. **マルチペルソナのグループチャット（`_fm_agent_os/group_chat_send`）で画像を囲んだ議論ができる（`REQ-02`, `REQ-08`）**
   - 1 回の検証・EXIF 除去で `chat:group` スコープに保存された画像を、発言・メンション連鎖する複数ペルソナがそれぞれのターン Step 1 でゼロコピー共有して視覚確認し、後から各自 `sys_mem_pagein` で再参照できます。
4. **全監査ログ・スナップショット・通知への base64 露出ゼロとカーネル純度維持（`REQ-01`, `REQ-05`, `REQ-09`）**
   - `llm_io.jsonl`, `syscalls.jsonl`, セッションスナップショット（`[D-817]` `schemaVersion == 1` 後方互換）, `ChatTimelineEntry`, ACP `session/update` 通知のいずれにも画像 base64 は 1 バイトも出力されません。外部画像パッケージ・FFI 追加も `0` 件です。

---

## 3. 範囲・後続移管・対象外・維持制約

- **今回実装範囲**: `REQ-01`〜`REQ-09`（設計 ID `D-1701`〜`D-1713`、ワークパッケージ `WP-1`〜`WP-7`：`WP-1 -> {WP-2 || WP-3} -> WP-4 -> WP-5 -> WP-6 -> WP-7`、全 54 ファイル排他所有権重複 `0` 件）。
- **後続移管（合意済み分離事項）**:
  1. EXIF `Orientation`（`2..8`）に基づくピクセル物理回転（デコード・再エンコード）
  2. スクリーンショット等のツール結果画像・画面キャプチャ syscall（旧 Phase 2：`CanonicalToolResultTurn` 画像 / `CapRight.uiCapture` / Tier 1〜3 / Ring 2 承認）
- **対象外（今回実装・検証に含めないもの）**:
  1. `acp_cli_client` および `agent_workbench` Web UI の画像添付・プレビュー表示フロントエンド UI
  2. 外部画像 URI（`http(s)://`, `file://`）のフェッチ機能（`EINVAL: IMAGE_URI_NOT_SUPPORTED` 拒否のみ実装）、外部有償クラウド API への実課金ライブ通信テスト、未要求の非機能 SLA 数値目標の新設
- **必須維持制約（`REQ-09`）**:
  - 7 パッケージ Pure-Wire 境界（`E3-1`〜`E3-5`）、外部画像パッケージ・FFI 追加 `0` 件、デーモン `stdout` 100% NDJSON 純度、既存 125 テストファイルの無変更 100% pass、単体 AOT 3 `.exe` 再ビルド＆クリーン `PATH` 起動、`web:check` 維持。

---

## 4. 独立レビューの結論と今回固有の確認点

- **独立計画レビュー（[50_review_notes.md](./50_review_notes.md) `PT-05` → `PT-05b`）の結論**:
  - 初回レビュー `PT-05` で検出された `Must-fix` 2 件（`RV-001`: 既存テスト互換のための `CanonicalUserTurn` / `AgentTurnStartedEvent` `const` 無名コンストラクタ維持と `.withImages` 分離、`RV-002`: グループチャット `[PASS]` ロールバック後・非 Vision スキップ後の再メンション・ラウンド跨ぎ未読画像抽出の整合）は `PT-03b` / `PT-04b` で修正反映され、独立差分再確認 `PT-05b` にて **未解消 `Critical: 0 件 / Must-fix: 0 件`（総合判定 `ready`）** を確認済みです。
  - 任意改善 `Suggest` 2 件（`RV-003`: `buildLlmChatSyscallDefinition` および `KernelBootstrapConfig.copyWith` 引数中継の実装時留意メモ、`RV-004`: 未読画像 5 枚以上蓄積時の末尾＝最新 4 枚優先［`RV-002` 本文へ包含済み］）は通常モード規律に従いゲート外として `50_review_notes.md` §4 に記録保持しています。
- **実装・検証工程（`fm-dev-implement`）での固有確認点**:
  - `WP-2` と `WP-3` を並列実行する際は、`41_work_packages.md` §1.3 のバレル分離（`agent_drivers.dart` = `WP-2`、`llm_drivers.dart` = `WP-3`）と既存 125 テスト変更禁止境界を厳守すること。
  - `WP-7`（最終統合検証）ではローカルループバック HTTP モック LLM サーバー＋クリーン `PATH` 下の単体 `build/agent_os_daemon.exe` プロセスを用い、Step 1 投影 → Step 2 スタブ化 → `sys_mem_pagein` 再投影、およびグループチャット複数ペルソナ画像共有・非 Vision 混在収束を実プロセス JSON-RPC（`E2`）で観測すること。

---

## 5. 正本文書への案内リンク

| 文書 | 役割 | リンク |
| :--- | :--- | :--- |
| 事前検討ログ | 事前調査タスク 3 件の統合レポート（出発点） | [board_1797308068088.md](./board_1797308068088.md) |
| マルチモーダル API チートシート | 全 7 プロバイダ一次仕様・512px タイル式・PNG/JPEG/WebP 無劣化処理仕様（`PT-01`） | [llm_vision_multimodal.md](../cheatsheet/llm_vision_multimodal.md) |
| 要望・根本原因調査 | ミッション背景・追加合意 3 点・現行コード 6 領域の事実照合（`PT-02`） | [10_claim.md](./10_claim.md) |
| 利用場面・スコープ | `contextId` 別 Blob/クオータ表、メモリ遷移表、代表シナリオ S1〜S6、対象外（`PT-02`） | [20_app_requirement.md](./20_app_requirement.md) |
| 要求・受入条件正本 | `REQ-01`〜`REQ-09` の受入条件・確認方法（`E1`/`E2`/`E3`）・検証範囲（`PT-02`/`PT-02b`） | [30_requirement.md](./30_requirement.md) |
| 全体設計・横断契約 | アーキテクチャ全体像・優先順位・失効規則・`D-1701`〜`D-1713` マップ（< 15 KB） | [40_specification.md](./40_specification.md) |
| 詳細仕様① | Ring 0 IR・`[D-817]` スナップショット/DirtySwap・案 B 2 スロット投影・`sys_mem_pagein`（`D-1701`,`D-1703`,`D-1708`,`D-1711`） | [42_spec_ir_memory_and_pagein.md](./42_spec_ir_memory_and_pagein.md) |
| 詳細仕様② | `contextId` スコープ `FileMediaBlobStore`・OOM 早期拒否・純 Dart 無劣化 EXIF 除去・base64 0 B（`D-1702`,`D-1704`,`D-1709`,`D-1710`） | [42_spec_blob_validation_and_exif.md](./42_spec_blob_validation_and_exif.md) |
| 詳細仕様③ | 全 7 ドライバ画像 Wire・2 段 Vision 判定・ACP `session/prompt`・グループチャット画像（`D-1705`,`D-1706`,`D-1707`,`D-1712`,`D-1713`） | [42_spec_drivers_vision_and_acp_chat.md](./42_spec_drivers_vision_and_acp_chat.md) |
| ワークパッケージ計画 | `WP-1`〜`WP-7` の依存 DAG・全 54 ファイル排他所有権・段階完了チェック（`PT-04`/`PT-04b`） | [41_work_packages.md](./41_work_packages.md) |
| 独立計画レビュー記録 | 初回レビュー `PT-05` 所見（`RV-001`〜`RV-004`）と差分再確認 `PT-05b` `ready` 判定 | [50_review_notes.md](./50_review_notes.md) |
| 環境宣言 | 基準ソース版・計画文書 SHA-256・テスト資産（125 件）同一性照合基準 | [env_manifest.md](./env_manifest.md) |
| 進捗管理正本 | 現在の工程・REQ 対応表・実行履歴（SSOT） | [90_status.md](./90_status.md) |
