# 50_review_notes.md — 計画妥当性独立レビュー記録（`PT-05` / `PT-05b`）

- **対象プラン**: `docs/plan_20261215_image_input/`（Full 区分）
- **対象計画版**: `r1`（初回独立レビュー `PT-05` → 仕様・WP 改訂 `PT-03b` / `PT-04b` → 独立差分再確認 `PT-05b` 完了）
- **基準ソース版**: Git HEAD `8c8265d8a046d1d838d0eae5473ab67412ee39fe`（既存テストファイル 125 件）
- **レビュー担当**: Lv.3 `fm-dev-reviewer`（独立サブエージェント、`PT-05` / `PT-05b`）
- **指摘対応モード**: 通常モード（`Critical` / `Must-fix` が進行阻害条件、`Suggest` は任意の改善提案）
- **レビュー対象文書**:
  - 元要望・事前検討・合意事項: `board_1797308068088.md`、`90_status.md`（read-only 照合）
  - 要求定義一式: `10_claim.md`、`20_app_requirement.md`、`30_requirement.md`（`REQ-01`〜`REQ-09`）
  - 技術調査チートシート: `docs/cheatsheet/llm_vision_multimodal.md`、`docs/cheatsheet/index.md`、`docs/cheatsheet/link.md`
  - 設計仕様一式: `40_specification.md`（14,886 B < 15 KB）、`42_spec_ir_memory_and_pagein.md`、`42_spec_blob_validation_and_exif.md`、`42_spec_drivers_vision_and_acp_chat.md`（`D-1701`〜`D-1713`）
  - 作業計画書: `41_work_packages.md`（`WP-1`〜`WP-7`）

---

## 1. 総合判定サマリ

- **最終進行可否判定（`PT-05b` 独立差分再確認後）**: **進行可（`planStatus: ready` 遷移・`fm-dev-implement` による `WP-1` 着手可）**
  - **未解消 `Critical`**: **`0` 件**（初回 `0` 件 → 残 `0` 件）
  - **未解消 `Must-fix`**: **`0` 件**（初回 `2` 件：`RV-001`, `RV-002` → `PT-03b` / `PT-04b` 改訂により **全 `2` 件解消確認済**）
  - **`Suggest`（ゲート外・任意改善案）**: **`2` 件**（`RV-003`：通常モード見送り記録保持［実装時参考メモ］、`RV-004`：`RV-002` 修正文言内に包含反映済み）
- **初回判定履歴（`PT-05` 時点）**: 条件付き差し戻し（`Critical: 0`, `Must-fix: 2` [`RV-001`, `RV-002`], `Suggest: 2` [`RV-003`, `RV-004`]）
- **総評**:
  - 利用者の元要望および追加合意（`SessionKey.contextId` スコープ採用、Phase 1 ＋ Phase 1.5 ① `sys_mem_pagein` 画像再投影 ＋ ② `group_chat_send` グループチャット画像対応まで今回実装、EXIF ピクセル回転・Phase 2 画面取得 syscall・CLI/Web UI フロントエンド・外部 URI フェッチの後続移管／対象外線引き、合意にない SLA 数値目標の不新設）は `10`〜`30`・`40`/`42`・`41` の全文書間で一貫しており、`REQ-01`〜`REQ-09`（`未確定` `0` 件）・`D-1701`〜`D-1713`（リポジトリ全体で重複 `0` 件）・`WP-1`〜`WP-7` の ID 一意性と追跡性も完全に成立している。
  - 技術調査（全 7 LLM プロバイダの画像 Wire 仕様、`OpenAiDriver` `"detail": "high"` 明示、空テキストパート省略、`OllamaMetadataClient` の `thinkingNegativeUntilUtc` 非干渉、純 Dart PNG/JPEG/WebP 検証・EXIF 除去、`E3-1`〜`E3-5` 純度テスト正規表現回避、`WP-2` ‖ `WP-3` のファイル排他分割）も基準版実コードと高い精度で整合している。
  - 初回レビュー（`PT-05`）で検出した **`Must-fix` 2 件（`RV-001`, `RV-002`）** について、`PT-03b`（`fm-dev-architect`）および `PT-04b`（`fm-dev-taskplanner`）による 3 ファイル（`42_spec_ir_memory_and_pagein.md`, `42_spec_drivers_vision_and_acp_chat.md`, `41_work_packages.md`）の差分改訂を独立再確認（`PT-05b`）した結果、基準版実コード（`8c8265d8`）・既存テスト 125 件変更禁止ルール・`30_requirement.md` の `REQ-01` / `REQ-07` / `REQ-08` と矛盾なく 100% 解消されており、新たな退行・ID 衝突・ファイル所有権衝突も `0` 件であることを確認した（詳細は §5）。

---

## 2. 6 観点別チェック結果

| # | レビュー観点 | 初回 (`PT-05`) | 再確認後 (`PT-05b`) | 確認結果の要約（基準版 `8c8265d8` 実コード照合） |
| :---: | :--- | :---: | :---: | :--- |
| 1 | **要求・合意との整合・ID 一意性** | 適合 | **適合（保持）** | `board_1797308068088.md` と追加合意（`contextId` スコープ、Phase 1 + Phase 1.5 ①②、対象外／後続移管線引き、無根拠 SLA 不新設）が `10`〜`30`・`40`/`42`・`41` に漏れなく反映済み。`REQ-01`〜`REQ-09`、`D-1701`〜`D-1713`、`WP-1`〜`WP-7` の全 ID が一意であり、`40_specification.md` も無変更（14,886 B < 15 KB）を維持。 |
| 2 | **技術的根拠（チートシートとの整合）** | 適合 | **適合（保持）** | `docs/cheatsheet/llm_vision_multimodal.md`（無変更）の一次仕様（OpenAI Responses `input_image` 文字列 `image_url` + `"detail": "high"`、Chat Completions / Gemini 空テキストパート省略、Gemini `inlineData` + `cachedContent` 併用、Ollama 生 Base64 + `showPayload['capabilities']` 直接参照 + HTTP 500 `"missing data required for image input"` 正規化、PNG/JPEG/WebP バイナリ構造、512px タイル天井式）と完全整合。 |
| 3 | **実コード境界・段階的コンパイル整合** | 要修正（`RV-001`） | **適合（解消確認済）** | `42_spec_ir_memory_and_pagein.md`（§1.3, §2.1, §5）、`42_spec_drivers_vision_and_acp_chat.md`（§3.2）、`41_work_packages.md`（§1.1, `WP-1`, `WP-2`, `WP-4`）にて、`const CanonicalUserTurn({required this.text})` および `const AgentTurnStartedEvent({...})` の無名 `const` コンストラクタ維持と `.withImages(...)`（`List.unmodifiable` 強制）分離が統一され、既存テスト 125 件変更 `0` 件のまま全中間 WP の `dart analyze` と `REQ-01 (1)` 不変性が両立することを確認。 |
| 4 | **反例・失敗時・状態失効後の安全性** | 要修正（`RV-002`） | **適合（解消確認済）** | `42_spec_drivers_vision_and_acp_chat.md`（§4.2, §4.3 Mermaid 図・本文, §6）および `41_work_packages.md`（`WP-4`, `WP-5`）にて、非 `[PASS]` 正常コミット完了時のみ更新される `lastCommittedImageIndexByPersona` 分離と、`transcript.sublist(imageUnseenStart)` 内 `userMessage.metadata['images']` からの未コミット（Segment 1 ＆ DirtySwap 双方照合）かつ `existsBlob == true` 画像抽出（末尾＝最新最大 4 枚）が明記され、反例 A・B・C すべてが解消されたことを確認。 |
| 5 | **WP 分割と並列排他所有権** | 適合 | **適合（保持）** | `PT-04b` 更新後も全 54 ファイルの 1 対 1 排他所有権（`WP-2` ‖ `WP-3` の重複 `0` 件、既存テスト 125 件変更全面禁止）に変更・崩れがないことを確認。 |
| 6 | **検証可能性（`E1` / `E2` / `E3`）** | 適合 | **適合（強化・保持）** | `REQ-01`〜`REQ-09` 全受入条件に対する `E1`/`E2`/`E3` 確認手順に加え、`RV-001`（`const` 互換＋`.withImages` 不変性）および `RV-002`（反例 A/B/C＋複数未読ラウンド末尾最大 4 枚優先）の検証項目が `42_spec_*.md` §5/§6 および `41_work_packages.md` `WP-1`/`WP-4`/`WP-5` に明記されたことを確認。 |

---

## 3. レビュー所見一覧（`RV-001`〜`RV-004`）

### `RV-001`: `CanonicalUserTurn`（`WP-1`）および `AgentTurnStartedEvent`（`WP-4`）の非 `const` 化による既存テスト 3 箇所のコンパイル破綻

- **所見ID**: `RV-001`
- **指摘レベル**: **`Must-fix`**
- **分類**: 既存コード・段階ゲート（`dart analyze`）との不整合 / 変更禁止境界との衝突
- **対象版**: `r1` 候補
- **対象箇所**:
  - `docs/plan_20261215_image_input/42_spec_ir_memory_and_pagein.md`（§1.3 `1. CanonicalUserTurn` コンストラクタ定義、§2.1 `3. redactTurnPreservingSignatures`）
  - `docs/plan_20261215_image_input/42_spec_drivers_vision_and_acp_chat.md`（§3 変更対象ファイル `process_runner.dart` / §3.2 `3. タイムライン記録とターン実行` `AgentTurnStartedEvent`）
  - `docs/plan_20261215_image_input/41_work_packages.md`（§1.3「既存 `*_test.dart` 全 125 件 → 変更なし / 全面禁止」、`WP-1`・`WP-4` 完了チェック）
- **Evidence class / Evidence**:
  - `E3`（基準版実コードおよび計画文書の直接照合）:
    - `packages/agent_kernel/lib/src/memory/page_types.dart`（アンカー: `"const CanonicalUserTurn({required this.text});"`）
    - `packages/agent_runtime/lib/src/process_runner.dart`（アンカー: `"const AgentTurnStartedEvent({"`）
    - `packages/agent_drivers/test/new_providers_driver_test.dart`（アンカー: `"memory.historySegment.append(const CanonicalUserTurn(text: 'Read file'));"`）
    - `packages/agent_drivers/test/session_snapshot_and_job_store_test.dart`（アンカー: `"const CanonicalUserTurn("`）
    - `packages/agent_acp/test/acp_server_test.dart`（アンカー: `"const AgentTurnStartedEvent("`）
    - `docs/plan_20261215_image_input/42_spec_ir_memory_and_pagein.md`（アンカー: `"CanonicalUserTurn({required this.text, List<ImageAttachmentRef> images = const <ImageAttachmentRef>[]}) : images = List<ImageAttachmentRef>.unmodifiable(images);"`）
    - `docs/plan_20261215_image_input/41_work_packages.md`（アンカー: `"既存 `*_test.dart` 全 125 件"`）
- **問題の詳細（反例）**:
  - `42_spec_ir_memory_and_pagein.md` §1.3 は `CanonicalUserTurn` の無名コンストラクタに `: images = List<ImageAttachmentRef>.unmodifiable(images)` 初期化子を導入するため `const` 修飾子を外している。同様に `AgentTurnStartedEvent` に `userImages` リストを `List.unmodifiable` 付きで追加すると `const` 修飾子が外れる。
  - しかし Dart では `List.unmodifiable(...)` は定数式ではないため、無名コンストラクタが非 `const` になった瞬間に、変更が全面禁止されている既存テスト 3 箇所（`new_providers_driver_test.dart`、`session_snapshot_and_job_store_test.dart`、`acp_server_test.dart`）の `const CanonicalUserTurn(...)` および `const AgentTurnStartedEvent(...)` が **`const_with_non_const` コンパイルエラー** となり、`WP-1` および `WP-4` の完了ゲート（全対象パッケージ `dart analyze` `No issues found!`）が確実に失敗する。
  - かといって無名コンストラクタを単純に `const CanonicalUserTurn({required this.text, this.images = const <ImageAttachmentRef>[]});` にすると、非 `const` 文脈で可変リストを渡された際に外部からのミューテーションを防げず、`REQ-01 (1)`（「`CanonicalUserTurn.images`、`ProjectedMessage.images` はいずれも `List.unmodifiable` により変更不能であること」）に違反する。
- **未実施・未解決**:
  - 既存 `const` 呼び出し互換（既存テスト 125 件変更 `0` 件）と `List.unmodifiable` 不変保証を両立するコンストラクタシグネチャの明文化。
- **次の作業への影響**:
  - `WP-1` 実装直後の `dart analyze packages/agent_drivers` および `WP-4` の `dart analyze packages/agent_acp` で開発者が仕様書か既存テスト禁止ルールかの板挟みとなり停止する。
- **対応候補**:
  - `CanonicalUserTurn` および `AgentTurnStartedEvent` の **無名コンストラクタは引数を増やさず `const` のまま維持**（フィールドを定数空リスト `const <ImageAttachmentRef>[]` で初期化；`const []` は Dart ランタイム上変更不能であるため `REQ-01 (1)` の不変性も維持される）し、画像リストを受け取る経路には **名前付き非 `const` コンストラクタ `.withImages(...)`**（内部で `List<ImageAttachmentRef>.unmodifiable(...)` を強制）を設けるよう `42_spec_ir_memory_and_pagein.md`（§1.3, §2.1）および `42_spec_drivers_vision_and_acp_chat.md`（§3.2）を更新する：
    ```dart
    // CanonicalUserTurn (page_types.dart)
    const CanonicalUserTurn({required this.text})
        : images = const <ImageAttachmentRef>[];

    CanonicalUserTurn.withImages({
      required this.text,
      List<ImageAttachmentRef> images = const <ImageAttachmentRef>[],
    }) : images = List<ImageAttachmentRef>.unmodifiable(images);

    // AgentTurnStartedEvent (process_runner.dart)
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
    ```
  - `CanonicalUserTurn.fromJson`、`VirtualContextMemory.appendUserTurn`、`redactTurnPreservingSignatures`、`LeadAgent.runTurn` の `AgentTurnStartedEvent` 発火箇所では `images.isEmpty` 分岐または `.withImages(...)` を使用する（※なお `LlmChatRequest`・`ProjectedMessage`・`DirtySwapRecord` についてはリポジトリ全体の全呼び出し箇所を走査し、既存の `const` 呼び出しが `0` 件であることを確認済み）。
- **解消を確認する方法**:
  - `42_spec_ir_memory_and_pagein.md` と `42_spec_drivers_vision_and_acp_chat.md` で `const CanonicalUserTurn({required this.text})` および `const AgentTurnStartedEvent({...})` が `const` 維持され、かつ画像付き構築経路（`.withImages`）が `List<ImageAttachmentRef>.unmodifiable` を強制していることを確認する。

---

### `RV-002`: `[D-1713]` `GroupChatOrchestrator` の未読画像抽出規則が、`[PASS]` ロールバック後・Vision 非対応スキップ後の再メンション時・ラウンド跨ぎ未読参照時に `REQ-08 (2)(3)` に違反する

- **所見ID**: `RV-002`
- **指摘レベル**: **`Must-fix`**
- **分類**: 要求（`REQ-08`）と詳細設計（`[D-1713]`）および基準版実コード状態遷移の不整合
- **対象版**: `r1` 候補
- **対象箇所**:
  - `docs/plan_20261215_image_input/42_spec_drivers_vision_and_acp_chat.md`（§4.2 `1. 当ラウンド未読画像の抽出規則`、§4.3 `1. ① ラウンドロビン checking_intent 時（非消費スキップ）`）
  - `docs/plan_20261215_image_input/30_requirement.md`（`REQ-08` 受入条件 `(2)`, `(3)`）
- **Evidence class / Evidence**:
  - `E3`（基準版実コードおよび要求・設計文書の直接照合）:
    - `packages/agent_runtime/lib/src/process_runner.dart`（アンカー: `"if (isSuppressedPass)"` および `"pcb.memory.restoreFromSnapshot("`）
    - `packages/agent_runtime/lib/src/chat/group_chat_orchestrator.dart`（アンカー: `"final lastSeenIndexByPersona = <String, int>{};"`、`"transcript.length > 10 ? transcript.length - 10 : 0"`、`"lastSeenIndexByPersona[candidate] = transcript.length;"`）
    - `docs/plan_20261215_image_input/30_requirement.md`（アンカー: `"当該ペルソナの未読トランスクリプト範囲に含まれるユーザー投稿画像参照（1 ステップ上限 `4 枚`）を抽出し、Step 1（`Segment 2`）に投影すること"` および `"画像をサイレントに剥がしてテキストのみで応答（幻覚誘発）してはならない"`）
    - `docs/plan_20261215_image_input/42_spec_drivers_vision_and_acp_chat.md`（アンカー: `"unseenStart <= roundUserEntryIndex（当ラウンドの userEntry をまだ視覚処理していない）"` および `"lastSeenIndexByPersona[candidate] = transcript.length に更新し"`）
- **問題の詳細（反例 3 シナリオ）**:
  - 基準版実コードでは、(a) ラウンドロビン `checking_intent` でペルソナが `[PASS]` を返すと `LeadAgent.runTurn` が `pcb.memory.restoreFromSnapshot(...)` を呼んで `historySegment.turns` をターン開始前へ完全ロールバックする（画像スタブは Segment 1 に残らない）一方、`GroupChatOrchestrator` は `lastSeenIndexByPersona[candidate] = transcript.length`（`> roundUserEntryIndex`）へ進める。また (b) `lastSeenIndexByPersona` は `sendGroupMessage` 呼び出しごとのローカル Map であり、各ラウンド初回ターンでは `unseenStart = max(0, transcript.length - 10)` により過去ラウンド（`priorEntries`）を含む直近未読エントリ群が渡される。
  - これに対し、`42_spec_drivers_vision_and_acp_chat.md` §4.2 / §4.3 の現記述をそのまま実装すると、以下の **3 つの具体的反例** が発生する：
    1. **反例 A（同一ラウンド内：`[PASS]` 後の他ペルソナからの `@mention` で画像消失＋`sys_mem_pagein` `ENOENT`）**:
       ユーザーが画像 `img_1` を投稿（`roundUserEntryIndex = 0`）→ `@p1` が発言（`transcript.length = 2`）→ `checking_intent` で `@p2` が一旦 `[PASS]`（`pcb.memory` がロールバックされ `@p2` の Segment 1 に `img_1` は未コミット、一方で `lastSeenIndexByPersona['p2'] = 2`）→ 直後に `@p3` が `"@p2 画像の右下の数値も見て"` とメンション → `@p2` が `mentionQueue` から `speaking` 実行される際、`unseenStart (2) <= roundUserEntryIndex (0)` が **`false`** となるため `unreadImages = []` となる。しかも `@p2` の Segment 1 にも `img_1` が存在しないため、`@p2` が `_formatTranscript` 中の `mediaId` を見て `sys_mem_pagein({"mediaId": "img_1"})` を呼んでも `[D-1711]` §4.2 #2 の自履歴所属検査で **`ENOENT: MEDIA_NOT_IN_CONTEXT_HISTORY`** となり、`@p2` は画像を一切参照できなくなる。
    2. **反例 B（同一ラウンド内：`checking_intent` で `VISION_NOT_SUPPORTED` スキップされた非対応ペルソナへの後続 `@mention` でサイレントテキスト幻覚応答）**:
       §4.3 #1 で非対応モデルの `@p_text` が `checking_intent` 時に `VISION_NOT_SUPPORTED` でスキップされた際、`lastSeenIndexByPersona['p_text'] = transcript.length`（`> roundUserEntryIndex`）へ更新してしまうと、同じラウンドの直後に他ペルソナが `"@p_text これどう思う？"` と `@p_text` をメンションした際、`unseenStart > roundUserEntryIndex` のため **`unreadImages = []`（画像なしテキストのみ）** で `@p_text` の `runPrompt` が実行されてしまい、Vision 非対応モデルが画像を見ないまま幻覚応答を返してしまう（`REQ-08 (3)`「画像をサイレントに剥がしてテキストのみで応答（幻覚誘発）してはならない」への直接違反）。
    3. **反例 C（ラウンド跨ぎの未読画像参照脱落）**:
       Round 1 でユーザーが `@p1` 指定で画像 `img_1` を投稿（`@p2` は未実行または `[PASS]`）、続く Round 2 でユーザーがテキストのみ `"@p2 上の画像について意見は？"`（`ingestedImages = []`）を投稿した場合、`transcript.sublist(unseenStart)` には Round 1 の画像付き `ChatTimelineEntry`（`metadata['images']`）が含まれているにもかかわらず、§4.2 が当ラウンドの `ingestedImages` のみを抽出源としているため `@p2` の `unreadImages` が `[]` となり、`REQ-08 (2)` の「未読トランスクリプト範囲に含まれるユーザー投稿画像参照（1 ステップ上限 `4 枚`）を抽出し、Step 1（`Segment 2`）に投影すること」を満たさず、`sys_mem_pagein` も `MEDIA_NOT_IN_CONTEXT_HISTORY` で失敗する。
- **未実施・未解決**:
  - テキスト用 `lastSeenIndexByPersona` と画像コミット済み境界の分離、および `transcript` 内の未読 `ChatTimelineEntry.metadata['images']` からの未コミット画像抽出規則の定義。
- **次の作業への影響**:
  - `WP-4`（`GroupChatOrchestrator` 実装）および `WP-5`（`acp_image_prompt_and_group_chat_test.dart`）で `REQ-08 (2)(3)` の受入判定が破綻する。
- **対応候補**:
  - `42_spec_drivers_vision_and_acp_chat.md` §4.2 および §4.3（必要に応じて `41_work_packages.md` `WP-4` / `WP-5` のテスト項目）を以下の規則に修正する：
    1. **テキスト既読位置と画像コミット位置の分離**:
       - テキスト差分用の `lastSeenIndexByPersona[p]` は従来通り更新してよいが、画像抽出用には別途 **`lastCommittedImageIndexByPersona[p]`** を保持し、**当該ペルソナ `p` が非 `[PASS]`（`!turnResult.suppressedPass`）の通常ターンを正常完了（`Segment 1` へコミット完了）した時点でのみ `transcript.length` へ更新する**（`[PASS]` ロールバック時および `VISION_NOT_SUPPORTED` スキップ時は `lastCommittedImageIndexByPersona[p]` を更新しない）。
    2. **未読トランスクリプト範囲からの未コミット画像抽出（重複再送ゼロ＆上限 4 枚）**:
       - ペルソナ `p` のターン実行前、`imageUnseenStart = lastCommittedImageIndexByPersona[p] ?? (transcript.length > 10 ? transcript.length - 10 : 0)` に対し、`transcript.sublist(imageUnseenStart)` 内の `kind == ChatTimelineEntryKind.userMessage` の `metadata['images']` から `ImageAttachmentRef` を時系列順に抽出する。
       - 当該ペルソナ `p` の `pcb.memory.historySegment.turns`（`CanonicalUserTurn.images`）**または** `DirtySwapBackend`（退避済み `DirtySwapRecord.images`）に既に同一 `mediaId` がコミットされている画像を除外する（これにより既読ラウンド画像の二重再投影は `0` 回となる）。
       - `mediaBlobStore.existsBlob(contextId: 'chat:group', ...)` が `true` の画像のみを残し（外部削除済み古画像の混入によるラウンド異常終了を防止）、`mediaId` で重複排除した上で末尾（最新）最大 `4 枚` を `unreadImages` として採用する。
    3. これにより反例 A（`[PASS]` 後 `@mention`）、反例 B（`VISION_NOT_SUPPORTED` スキップ後 `@mention` での `system_notice` スキップ発火・幻覚ゼロ）、反例 C（Round 1 `@p1` 画像 → Round 2 `@p2` テキストメンション）のすべてが一貫した単一規則で解決する。
- **解消を確認する方法**:
  - `42_spec_drivers_vision_and_acp_chat.md` §4.2 / §4.3 に上記抽出・更新規則が明記され、`42_spec_drivers_vision_and_acp_chat.md` §6（`REQ-08` 確認手順）または `41_work_packages.md` `WP-5` に反例 A・B・C の検証ケースが含まれていることを確認する。

---

### `RV-003`: `buildLlmChatSyscallDefinition`（`WP-3`）および `KernelBootstrapConfig.copyWith` 5 セクション（`WP-4`）への新規注入引数中継の明記

- **所見ID**: `RV-003`
- **指摘レベル**: **`Suggest`**
- **分類**: モジュール間配線（`WP-3` → `WP-4`）の実装手戻り防止・明確化
- **対象版**: `r1` 候補
- **対象箇所**:
  - `docs/plan_20261215_image_input/42_spec_drivers_vision_and_acp_chat.md`（§1.1 #2, §2.1 #4）
  - `docs/plan_20261215_image_input/41_work_packages.md`（`WP-3`, `WP-4`）
- **Evidence class / Evidence**:
  - `E3`（基準版実コード照合）:
    - `packages/agent_drivers/lib/src/llm/llm_chat_syscall_executor.dart`（アンカー: `"SyscallDefinition buildLlmChatSyscallDefinition({"`）
    - `packages/agent_runtime/lib/src/kernel_bootstrap.dart`（アンカー: `"buildLlmChatSyscallDefinition("`）
    - `packages/agent_runtime/lib/src/bootstrap/bootstrap_config.dart`（アンカー: `"KernelBootstrapConfig copyWith({"` および `"class ModelRuntimeConfig {"`）
- **詳細**:
  - `KernelBootstrap.create` は `LlmChatSyscallExecutor` コンストラクタを直接呼ばず、同ファイル末尾のトップレベル関数 `buildLlmChatSyscallDefinition(...)` を呼んで `sys_llm_chat` を登録している。`WP-3` で `LlmChatSyscallExecutor` に `mediaBlobStore`・`contextIdProvider`・`visionCapabilityResolver` を追加する際、`buildLlmChatSyscallDefinition` にも同名の任意名前付き引数を追加して中継することを明記しておくと、`WP-4` での `KernelBootstrap` 配線時にシグネチャ不足が起きない。
  - 同様に `KernelBootstrapConfig`（`bootstrap_config.dart`）は `[D-1303]` の 5 セクション構成（`ModelRuntimeConfig` 等は `const` コンストラクタ）であり、`ActorSessionManager` が `baseConfig.copyWith(...)` でセッション設定を派生させるため、`WP-4` で `modelCatalogService`（およびテスト注入用の任意 `mediaBlobStore` 等を設ける場合）を追加する際はセクションクラス側の `copyWith` と `KernelBootstrapConfig.copyWith` の双方へ中継することを意識しておくと `copyWith` 脱落バグを防げる。
- **未実施・未解決**: なし（任意の記述補強）。
- **次の作業への影響**: 進行阻害なし（`WP-3` / `WP-4` 実装時の手戻りリスク低減）。
- **対応候補**:
  - `42_spec_drivers_vision_and_acp_chat.md` §1.1 #2（または `41_work_packages.md` `WP-3` / `WP-4`）に、`buildLlmChatSyscallDefinition` への任意引数中継と `ModelRuntimeConfig` / `KernelBootstrapConfig.copyWith` への `modelCatalogService` 中継を 1 行追記する。
- **解消を確認する方法**: `42_spec_drivers_vision_and_acp_chat.md` または `41_work_packages.md` の該当箇所で引数中継が確認できること（または `Suggest` として実装時留意事項に記録）。

---

### `RV-004`: `GroupChatOrchestrator` で複数未読ラウンドに跨り未コミット画像が合計 5 枚以上存在する場合の決定論的切り詰め順序の補足

- **所見ID**: `RV-004`
- **指摘レベル**: **`Suggest`**
- **分類**: 境界条件の明確化
- **対象版**: `r1` 候補
- **対象箇所**:
  - `docs/plan_20261215_image_input/42_spec_drivers_vision_and_acp_chat.md`（§4.2）
- **Evidence class / Evidence**:
  - `E3`（要求・設計照合）:
    - `docs/plan_20261215_image_input/30_requirement.md`（アンカー: `"当該ペルソナの未読トランスクリプト範囲に含まれるユーザー投稿画像参照（1 ステップ上限 `4 枚`）を抽出し"`）
- **詳細**:
  - 単一ラウンドの `group_chat_send` は `REQ-05 (1)` により最大 `4 枚` に制限されるが、`RV-002` の修正により複数ラウンド分の未読 `ChatTimelineEntry` から未コミット画像を収集する場合（例: Round 1 で `@p1` 宛に 3 枚投稿、Round 2 で `@p2` 宛に 3 枚投稿された際の `@p2` 初回ターン）、ユニーク未コミット画像が合計 6 枚となり 1 ステップ上限 `4 枚` を超えるケースがあり得る。
  - 直近のユーザー発話（当ラウンドの添付画像）が欠落しないよう、「時系列順で `mediaId` 重複排除した後、**末尾（最新）最大 `4 枚`** を採用する」と明記しておくと、最新ラウンドの画像が常に優先投影され決定論的になる。
- **未実施・未解決**: なし（`RV-002` の修正文言に統合可能）。
- **次の作業への影響**: 進行阻害なし。
- **対応候補**:
  - `RV-002` で `42_spec_drivers_vision_and_acp_chat.md` §4.2 を更新する際、「`mediaId` 重複排除の上で末尾（最新）最大 `4 枚` を `unreadImages` とする」旨を併記する。
- **解消を確認する方法**: `42_spec_drivers_vision_and_acp_chat.md` §4.2 の抽出規則に超過時の選択順序（末尾最大 4 枚）が明記されていること。

---

## 4. 処置記録および `PT-05b` 独立解消確認サマリ

| 所見ID | 指摘レベル | 要約 | 処置区分 | 反映先文書・`PT-05b` 独立確認結果 |
| :---: | :---: | :--- | :---: | :--- |
| `RV-001` | **`Must-fix`** | `CanonicalUserTurn` / `AgentTurnStartedEvent` の `const` 維持＋`.withImages` 分離による既存テスト互換と `List.unmodifiable` 両立 | **修正反映（解消確認済）** | `42_spec_ir_memory_and_pagein.md`（§1.3, §2.1, §5）、`42_spec_drivers_vision_and_acp_chat.md`（§3.2）、`41_work_packages.md`（§1.1, `WP-1`, `WP-2`, `WP-4`）に反映済み。既存 3 テストの `const` 呼び出し互換と `REQ-01 (1)` `List.unmodifiable` 不変性の完全両立を確認。 |
| `RV-002` | **`Must-fix`** | `[D-1713]` グループチャット未読画像抽出の `[PASS]` ロールバック後・`VISION_NOT_SUPPORTED` スキップ後再メンション・ラウンド跨ぎ整合 | **修正反映（解消確認済）** | `42_spec_drivers_vision_and_acp_chat.md`（§4.2, §4.3, §6）および `41_work_packages.md`（§1.1, `WP-4`, `WP-5`）に反映済み。`lastCommittedImageIndexByPersona` 分離と `transcript.sublist(imageUnseenStart)` 未コミット・実在 Blob 抽出により反例 A/B/C が完全解消されたことを確認。 |
| `RV-003` | `Suggest` | `buildLlmChatSyscallDefinition` および `KernelBootstrapConfig.copyWith` への新規フィールド中継明記 | **見送り記録保持（通常モード・ゲート外）** | 通常モード規律に従いゲート外（実装時の参考メモとして本書 §3 に保持）。対象ファイル自体は既に `WP-3`（`llm_chat_syscall_executor.dart`）および `WP-4`（`bootstrap_config.dart`）の排他編集対象に含まれており進行阻害なし。 |
| `RV-004` | `Suggest` | グループチャット複数未読ラウンド合算時に 4 枚を超えた場合の末尾（最新）4 枚優先規則の明記 | **包含反映記録（通常モード・ゲート外）** | `42_spec_drivers_vision_and_acp_chat.md` §4.2 #2.3（「`5 枚以上ある場合は末尾＝最新最大 4 枚`」）および §6（`REQ-08` 確認表）に `RV-002` 対応の一部として明確に包含済み。 |

---

## 5. 独立差分再確認記録（`PT-05b`）

`workflow-contract.md`「差分に応じた再確認」に従い、`PT-03b`（`fm-dev-architect`）および `PT-04b`（`fm-dev-taskplanner`）による改訂差分・影響条件・保持可能な前回判定・再確認範囲を以下のとおり独立に検証した。

1. **変更点の確認（3 ファイルのみ）**:
   - `docs/plan_20261215_image_input/42_spec_ir_memory_and_pagein.md`: §1.3 #1（`const CanonicalUserTurn({required this.text})` 維持＋`CanonicalUserTurn.withImages(...)` 追加、`appendUserTurn` 分岐）、§2.1 #2・#3（`fromJson` および `redactTurnPreservingSignatures` の `.withImages` 整合）、§5（`REQ-01 (1)` 確認表への `const` 互換検証追加）。
   - `docs/plan_20261215_image_input/42_spec_drivers_vision_and_acp_chat.md`: §3.2 #3（`const AgentTurnStartedEvent` 維持＋`AgentTurnStartedEvent.withImages(...)` 追加、`LeadAgent.runTurn` 発火分岐）、§4.2（`lastCommittedImageIndexByPersona` 分離、`transcript.sublist(imageUnseenStart)` 内 `userMessage.metadata['images']` からの Segment 1 / DirtySwap 未コミット＆`existsBlob == true` 画像の末尾最大 4 枚抽出、反例 A/B/C 解消根拠）、§4.3（Mermaid 図 `RRSKIP` ノードおよび ① 本文での `lastCommittedImageIndexByPersona` 非更新整合）、§6（`REQ-08` 確認表への反例 A/B/C 検証追加）。
   - `docs/plan_20261215_image_input/41_work_packages.md`: §1.1（#1, #3）、`WP-1`、`WP-2`、`WP-4`、`WP-5` のガードレール・成果物・検証必須ケースへの上記 `RV-001`・`RV-002` 同期。
2. **影響する条件と解消検証（`E3` 実ファイル＋基準版実コード照合）**:
   - **`RV-001` 解消確認**:
     - アンカー: `42_spec_ir_memory_and_pagein.md` `"const CanonicalUserTurn({required this.text})"` / `"CanonicalUserTurn.withImages({"`、`42_spec_drivers_vision_and_acp_chat.md` `"const AgentTurnStartedEvent({"` / `"AgentTurnStartedEvent.withImages({"`、`41_work_packages.md` `"[上位非破壊・既存 `const` 互換（RV-001 厳守）]"`。
     - 基準版既存テスト 3 箇所（`new_providers_driver_test.dart:797`, `session_snapshot_and_job_store_test.dart:196`, `acp_server_test.dart:1361`）の `const` 呼び出しシグネチャと 100% 一致し、既存テスト 125 件変更禁止ルールを維持したまま `WP-1`〜`WP-5` 各段階の `dart analyze` が成立し、かつ画像非空時の `List.unmodifiable` 不変保証（`REQ-01 (1)`）も欠落なく満たされることを確認した。
   - **`RV-002`（および `RV-004` 包含）解消確認**:
     - アンカー: `42_spec_drivers_vision_and_acp_chat.md` `"final lastCommittedImageIndexByPersona = <String, int>{};"` / `"Keep lastCommittedImageIndex[candidate] unchanged"` / `"5 枚以上ある場合は末尾＝最新最大 4 枚"`、`41_work_packages.md` `"[グループチャット未読画像コミット境界とメンション安全性（RV-002 厳守）]"`。
     - `LeadAgent.runTurn` の `isSuppressedPass` ロールバック（`process_runner.dart:804-818`）および `GroupChatOrchestrator.sendGroupMessage` の `transcript` 構築（`group_chat_orchestrator.dart:351-412`）と照合し、反例 A（同一ラウンド `[PASS]` 後の `@mention` での画像投影＆後続 `sys_mem_pagein` 成功）、反例 B（`checking_intent` で `VISION_NOT_SUPPORTED` スキップされた非対応ペルソナへの後続 `@mention` での `system_notice` スキップ発火・幻覚応答ゼロ：`REQ-08 (3)` 遵守）、反例 C（ラウンド跨ぎ未読画像投影：`REQ-08 (2)` 遵守）、ならびに既発言ペルソナの同一ラウンド 2 回目・次ラウンド以降での重複再送ゼロ（Segment 1 ＆ `DirtySwapBackend` 双方除外）と外部削除済み古 Blob の安全除外（`existsBlob == true`）がすべて矛盾なく成立することを確認した。
3. **保持した前回適合判定と旧証跡**:
   - 無変更の `10_claim.md`、`20_app_requirement.md`、`30_requirement.md`、`40_specification.md`（`14,886` B < 15 KB 実測確認済み）、`42_spec_blob_validation_and_exif.md`、`docs/cheatsheet/{llm_vision_multimodal.md,index.md,link.md}` については、今回の 3 ファイル改訂が要求 ID・設計 ID（`D-1701`〜`D-1713`）・WP 構成（`WP-1`〜`WP-7`）・排他ファイル所有権（全 54 ファイル、重複 `0` 件）を一切変更していないため、初回 `PT-05`（本書 §2 観点 1・2・5・6）の適合証跡をそのまま保持できることを確認した。
4. **最終結論**:
   - 未解消の `Critical` / `Must-fix` は **`0` 件** であり、計画版 `r1` は `planStatus: ready` として確定し、次工程 `fm-dev-implement`（`WP-1` 実装開始）へ進行可能である。

---

## 6. 実装工程 Help 要請と方針転換記録（`worklog: disabled` 対応）

### `HLP-01`（`WP-4` / `agent_prompts.dart` vs 変更禁止既存テスト `agent_prompts_test.dart`・`context_generation_cache_test.dart`）
- **症状**: `mise exec -- dart test packages/agent_runtime/test` 実行時に、既存テスト `packages/agent_runtime/test/agent_prompts_test.dart`（`LeadAgent Stage 1/2/3 constants match baseline verbatim and preserve KernelBootstrap aliases`）が `AgentPrompts.leadStage2Instruction` / `leadStage3Instruction` の byte-for-byte 完全一致アサーションで fail した。
- **試したこと**: `42_spec_ir_memory_and_pagein.md` §4 に従い `agent_prompts.dart` の定数を更新して `packages/agent_runtime/test` 全 33 ファイルを走らせ、当該 1 件のみが仕様と既存 125 テスト変更禁止制約の直接矛盾であることを特定。さらに leader 側で `context_generation_cache_test.dart`（Mode A の `AgentPrompts.buildLeadInstruction(stage: 3)` byte-for-byte 一致検証）も確認した。
- **疑っている外的要因**: 仕様・計画側の未検出矛盾（計画時に `agent_prompts_test.dart` / `context_generation_cache_test.dart` の verbatim 固定テストと `leadStage2Instruction` / `leadStage3Instruction` 更新指示の衝突を見落としていた）。
- **無効になった資産**: なし（`agent_prompts.dart` 以外の WP-4 変更 11 ファイル・新規 3 テスト 15 件・Stage 3 E3 はすべて有効）。再現コマンド: `mise exec -- dart test packages/agent_runtime/test/agent_prompts_test.dart`。
- **方針転換（Lv.2 implement leader 決定）**: **案 A を採用** — `AgentPrompts.leadStage2Instruction` / `leadStage3Instruction` は KV Prefix Cache 互換および既存 125 テスト無変更維持のためベースライン定数のまま維持し、`REQ-04` の LLM 向け `sys_mem_pagein({"mediaId": ...})` 案内は全ステップでツール定義として送信される `buildMemPageinToolSchema()`（`description` / `parametersJsonSchema.properties.mediaId`）および Segment 1 の各 `[ImageRef <mediaId>: ... Call sys_mem_pagein({"mediaId":"<mediaId>"}) ...]` スタブで提供する（ゴール・機能・安全制約への影響なし、既存 125 テスト 100% 無変更維持）。
