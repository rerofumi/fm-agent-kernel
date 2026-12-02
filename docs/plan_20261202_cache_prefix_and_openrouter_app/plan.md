# plan_20261202_cache_prefix_and_openrouter_app — プロンプトキャッシュ破壊修正・連続キャッシュミス警告・OpenRouter アプリ名表示

- **進捗正本**: [90_status.md](90_status.md)
- **区分**: `Light`（新規依存・外部 API・アーキテクチャ変更なし）
- **基準ソース HEAD**: `ad3d92f4b981b7f8635f13c472e9bee2df7c4cbd`
- **関連資料**: [llm_providers_and_cache.md](../cheatsheet/llm_providers_and_cache.md), [plan_20261128_prompt_cache_improve](../plan_20261128_prompt_cache_improve/42_spec_telemetry_and_runtime.md)

---

## 1. 目的・背景

実運用ログ（`openrouter` / `amazon/ergo-1.0`）および現行コードの調査から、以下の 3 つの課題・要望を解決する。

1. **STALE / 退避 Clean Page 発生時のプロンプトキャッシュ破壊の修正**
   - 現行実装では、`sys_tx_begin` 等の VCS 変更やファイル編集・Clean Page 退避により `stalePagesCount > 0`（または `!resident`）になると、`ContextPager.renderPageDirectorySummary`（`packages/agent_kernel/lib/src/context_pager.dart`）が `[Context Page Directory]` を `EphemeralTailSegment.pageDirectorySummary`（Segment 2）に設定し、`CanonicalIrProjector.project`（`packages/agent_kernel/lib/src/context_memory.dart`）が毎ステップ `messages` 末尾に一時的な `user` メッセージとして付加する。
   - 一方で `LeadAgent.runTurn`（`packages/agent_runtime/lib/src/process_runner.dart`）は `[D-606]` の契約により `pageDirectorySummary` を Segment 1 へコミットせず Segment 2 に残すため、Step 2 以降も毎ステップ末尾に一時 `user` メッセージが出現し、次ステップではその位置が Segment 1 の `assistant` / `tool` メッセージに置き換わって一時 `user` メッセージが後ろへずれる。
   - 末尾チェックポイント方式の自動キャッシュプロバイダ（`amazon/ergo-1.0` やトップレベル `cache_control` 適用モデル等）では、チェックポイントが毎ステップ一時末尾に打たれて前進できず、最後の有効キャッシュから所定メッセージ数（例: +20 メッセージ）離れた時点で `cachedTokens = 0` に転落し、実ログでは 107 回連続キャッシュミス（最大 305k tokens、約 \$24.65 消費）が発生した。
2. **大コンテキストでの連続キャッシュミス警告の追加**
   - キャッシュ破壊やプロバイダ側のルーティング不調等で、大きめなコンテキストのままキャッシュヒット率 0% が連続した場合、現状は通常の `[Usage]` 行や `llm_io.jsonl` に数値が出るだけで異常を警告する仕組みがなく、高額なトークン消費に気づくのが遅れる。
   - 一定以上のコンテキストサイズでキャッシュヒット率 0% が数回連続した場合に、利用者が即座に気付ける警告を出力・記録する。
3. **OpenRouter の使用アプリ名表示（`"fm-agent-kernel"`）**
   - 現行の `OpenRouterDriver`（`packages/agent_drivers/lib/src/llm/openrouter_driver.dart`）は `xTitle = 'FM Agent OS'` だが `httpReferer` のデフォルトが `null` である。
   - OpenRouter 公式仕様（App Attribution）では **`HTTP-Referer` ヘッダが必須**であり、`HTTP-Referer` を送らないと `X-Title` / `X-OpenRouter-Title` を送ってもアプリ名が表示されず無名扱いになる。デフォルトで `HTTP-Referer` とアプリ名 `"fm-agent-kernel"` を送信し、OpenRouter 上でアプリ名が表示されるようにする。

---

## 2. 代表操作と成功結果

| # | 利用場面・代表操作 | 現行動作 | 変更後の成功結果 |
| --- | --- | --- | --- |
| 1 | 同一セッション内でファイルを読み取り（Clean Page 登録）した後、ファイル編集や `sys_tx_begin` 等で `stalePagesCount > 0`（または Clean Page 退避済み）になり、続けて多ステップの ReAct ツール実行を行う | Step 2 以降の毎ステップで `messages` 末尾に Segment 2 の一時 `user` メッセージ（`[Context Page Directory]`）が付加され、次ステップで同位置が `assistant` / `tool` に置き換わるため Prefix が前進せずキャッシュが破壊される | STALE / 退避済みページが存在する状態でも、連続 ReAct ステップ間で `messages` の先頭〜前回末尾（Prefix）がバイト単位で一致・単調伸長し、一時メッセージによる毎ステップの末尾書き換えが発生しない。同時に STALE / 退避ページの検知とモデルへの通知機能は維持される |
| 2 | 大規模コンテキスト（例: 16,384 tokens 以上）のセッションで、キャッシュヒット率 0%（`cachedTokens == 0`、初回書き込み除く）が連続して発生したとき（例: 3 回連続） | 通常の `[Usage]` 行と `llm_io.jsonl` が記録されるのみで警告は出ない | 連続キャッシュミス検知により、(1) CLI 表示および ACP `usage_update` メタデータ経由で利用者へ警告が通知され、(2) `llm_io.jsonl` に警告発火が記録される。推論自体は中断せず継続し、その後 `cachedTokens > 0` に回復したら連続ミスカウンタがリセットされる |
| 3 | OpenRouter プロバイダ（デフォルト設定）で `sys_llm_chat` を実行する | `X-Title: FM Agent OS` のみ送信され `HTTP-Referer` が未送信のため、OpenRouter 上で無名アプリ扱いになる | デフォルトで `HTTP-Referer`（有効な既定 URL）と `X-Title` / `X-OpenRouter-Title: fm-agent-kernel` が送信され、OpenRouter 上でアプリ名 `"fm-agent-kernel"` として識別される。明示的な引数指定による上書きも維持される |

---

## 3. 範囲・対象外・維持する振る舞い

### 対象範囲
- `packages/agent_kernel`: `VirtualContextMemory` / `EphemeralTailSegment` / `CanonicalIrProjector` / `ContextPager` / `LlmIoAuditRecord` 等のうち、Segment 2 起因のキャッシュ Prefix 破壊修正およびキャッシュミス警告記録に必要な箇所。
- `packages/agent_drivers`: `LlmRouter`（`sys_llm_chat` のテレメトリ・警告検知・監査ログ出力）、`OpenRouterDriver`（App Attribution ヘッダのデフォルト値と送出）。
- `packages/agent_runtime`: `LeadAgent.runTurn`（Segment 2 の扱い・85% 予算警告等の確認、警告イベント伝搬が必要な場合）。
- `packages/agent_acp`: `AcpEventMapper`（`usage_update._meta["fm_agent_os/llmTelemetry"]` 等への警告付与）、`AcpCliRunner`（CLI への警告表示）。
- 関連テストおよび必要時の `docs/cheatsheet/llm_providers_and_cache.md` 更新。

### 対象外
- 新規外部依存の追加、ACP プロトコル自体の破壊的変更（独自ルートキー追加は禁止、`_meta` 規約を遵守）。
- 各 LLM プロバイダ側のキャッシュアルゴリズム・TTL・最小トークン閾値仕様の変更。
- 警告発生時の自動リトライ・自動セッションリセット・強制中断（今回は警告のみとし実行は継続）。
- 非機能要件（性能数値・スループット目標等）の新設。
- 外部サービス（OpenRouter ダッシュボード UI）上のリアルタイム反映確認の必須化（ヘッダ送出の正確性を自動テストで保証する）。

### 維持する振る舞い（回帰禁止）
1. **Clean Page / STALE / DELETED 検知と `sys_mem_pagein`**: `PageTable` の鮮度判定、`stalePagesCount` / `evictedCleanPagesCount` の監査ログ記録、退避済みページの `sys_mem_pagein` 復元動作を壊さないこと。
2. **既存の Prefix 維持契約（`[D-606]` 等）**:
   - Step 1 の `dynamicContextSummary` と `currentUserInput` の Segment 1 コミット一致を維持すること。
   - `SubAgentWorker` の子固有 `sessionUuid` 導出・引き回しを維持すること。
   - 既存キャッシュ対応プロバイダ（OpenRouter / Nous Portal / OpenAI / Gemini 明示キャッシュ / Local Ollama / Ollama Cloud）のキャッシュ動作とヘッダ・ボディ互換性を壊さないこと。
3. **既存テスト互換と非破壊動作**:
   - `cachedTokens == null`（キャッシュ統計未返却プロバイダ）や小コンテキスト、正常な初回キャッシュウォームアップ（1 回目のみミスし 2 回目以降ヒットするケース）で誤警告しないこと（※Anthropic / Bedrock 系では連続ミス中も毎回 `cacheWriteTokens > 0` となる実測事実があるため、`cacheWriteTokens > 0` のステップ自体はカウント除外せず、連続回数閾値 `>= 3` により初回ウォームアップ誤報を防ぐ）。
   - `OpenRouterDriver` のコンストラクタ引数（`httpReferer`, `xTitle`）による明示的上書き・空文字無効化の互換性を維持すること。

---

## 4. 要求と受け入れ条件・確認方法

| ID | 要求・根拠 | 受け入れ条件 | 確認方法 / 証跡区分 |
| --- | --- | --- | --- |
| `REQ-01` | **Segment 2（`[Context Page Directory]` 等）起因のプロンプトキャッシュ Prefix 破壊を解消する**。<br>根拠: 利用者要望 1 および実ログ（`openrouter` / `amazon/ergo-1.0` で `stalePagesCount > 0` 後に 107 回連続キャッシュミス）。 | 1. Clean Page が `STALE` / `DELETED` または退避済みになった後の連続 ReAct ステップ（Step $k \to k+1 \to \dots$）において、送信される `ProjectedPrompt.messages` の先頭から前回ステップの安定末尾までが毎回完全一致（単調伸長）し、毎ステップ末尾に使い捨ての `user` メッセージが付加・置換されて Prefix が前進不能になる現象が発生しないこと。<br>2. Clean Page の `STALE` / `DELETED` / 退避検知（`PageTable`・`stalePagesCount`・`sys_mem_pagein`）およびモデルへの状態伝達機能が引き続き動作すること。<br>3. 既存の `dynamicContextSummary` Step 1 コミット一致（`[D-606]`）・SIGCONT 制約注入・85% 予算警告・既存プロバイダ互換を壊さないこと。 | ユニット / 統合テスト（`packages/agent_kernel/test/context_pager_test.dart`, `packages/agent_runtime/test/lead_agent_loop_test.dart` 等）で、`stalePagesCount > 0` および退避済み Clean Page が存在する多ステップ ReAct 実行時の各ステップ送信 `messages` 配列を比較し、Prefix 単調伸長と STALE 通知・既存回帰の合格を確認 / **E1** |
| `REQ-02` | **大きめなコンテキストでキャッシュヒット率 0% が連続した場合に警告を発出する**。<br>根拠: 利用者要望 2。 | 1. 同一セッション（および同一プロセス・同一モデル）において、`promptTokens` が既定の「大コンテキスト閾値」（推奨デフォルト: `16,384` tokens）以上、かつ `cachedTokens == 0`（`cacheHitRate == 0.0`、`cachedTokens == null` は除外、初回キャッシュ書き込み `cacheWriteTokens > 0` の扱いは設計で明記）が既定の連続回数（推奨デフォルト: `3` 回）続いたとき、警告が発火すること。<br>2. 警告発火時、少なくとも以下へ出力・記録されること：<br>  (a) 監査ログ `llm_io.jsonl`（該当ステップのレコードから警告発火・連続回数・トークン数が判別可能）。<br>  (b) ACP `session/update`（`usage_update._meta["fm_agent_os/llmTelemetry"]` 等、ACP `_meta` 規約準拠）および CLI（`AcpCliRunner`）への視認可能な警告行出力。<br>3. 警告発火後も LLM 推論・ターン実行はエラー終了せず継続すること。<br>4. 閾値未満のコンテキスト、`cachedTokens == null`、モデル切替直後、`cachedTokens > 0` 回復後（カウンタリセット）では誤発火しないこと。 | 自動テスト（`packages/agent_drivers/test/`, `packages/agent_acp/test/`）で、(a) 閾値以上×連続 0% での発火と監査ログ・ACP・CLI 出力、(b) 閾値未満・`cachedTokens == null`・回復リセット・モデル切替時の非発火、(c) 実行継続性を検証 / **E1** |
| `REQ-03` | **OpenRouter リクエストでアプリ名 `"fm-agent-kernel"` が表示されるヘッダを既定送信する**。<br>根拠: 利用者要望 3 および OpenRouter App Attribution 公式仕様（`HTTP-Referer` 必須 + `X-Title` / `X-OpenRouter-Title`）。 | 1. デフォルト設定で生成した `OpenRouterDriver`（`kernel_bootstrap.dart`, `llm_router.dart`, `retrospective_runner.dart` 経由を含む）の `buildHeaders` / 実 HTTP リクエストヘッダに、非空の既定 `HTTP-Referer` と値が `"fm-agent-kernel"` のタイトルヘッダ（`X-Title` および/または `X-OpenRouter-Title`）が含まれること。<br>2. コンストラクタ引数で `httpReferer` / `xTitle` を明示指定した場合はその値が優先され、空文字指定時の抑止など既存契約を壊さないこと。<br>3. `docs/cheatsheet/llm_providers_and_cache.md` の OpenRouter ヘッダ記述と矛盾しないこと。 | 自動テスト（`packages/agent_drivers/test/llm_drivers_test.dart`）でデフォルトおよび明示上書き時の送信ヘッダを検証 / **E1**（※OpenRouter 側ダッシュボード上の実反映確認は外部サービス依存のため合格必須対象外。必要に応じ任意実機確認） |

### 検証範囲の要約
- **合格必須**: 全 REQ（`REQ-01`〜`REQ-03`）に対する `E1` 自動テスト（新規追加テスト＋影響パッケージの既存回帰テスト `dart test`）。
- **対象外**: 実 API 課金を伴う長時間 E2E、OpenRouter 公開ランキングページへの反映確認、性能ベンチマーク。

---

## 5. 不明点・設計で吸収する前提（推奨デフォルト案）

今回の 3 要望に目的・範囲を変える矛盾はなく、**利用者判断待ち（ブロッキング）はなし**とする。設計フェーズ（`fm-dev-architect`）で以下の推奨デフォルト案を具体化し、確定させる。

1. **大コンテキスト連続キャッシュミス警告の閾値（`REQ-02`、設計で確定・定数化）**
   - 最小プロンプトトークン閾値: **`16,384` tokens**（プロバイダ最小キャッシュ閾値 1,024〜4,096 tokens より十分大きく、コスト影響が顕著な領域）。
   - 連続ミス回数: **`3` 回連続**（初回ウォームアップや一時的なキャッシュ再構築での誤報を防止）。
   - 初回書き込みの扱い（実ログ照合による補正）: Anthropic / Bedrock 系（例: `amazon/ergo-1.0`）ではキャッシュミスが発生するたびに全量 `cacheWriteTokens > 0` が書き込まれる（実ログでは 107 回連続ミスの全ステップが `cachedTokens == 0` かつ `cacheWriteTokens == promptTokens - 4`）。したがって `cacheWriteTokens > 0` をカウント除外すると今回の事故を一切検知できない。初回ウォームアップ（1 回目）の除外は連続回数閾値（`>= 3` 回連続）自体で自然に達成し、`cachedTokens == 0`（かつ `cachedTokens != null`、`promptTokens >= 16384`）をそのままカウント対象とする（詳細: §6 `[D-1102]`）。
   - 再通知間隔: 連続ミスが 4 回目以降も続く場合のログ・表示スパム抑止として、3 回目で初回警告を発火し、以降は 5 回ごと（8, 13, 18, ... 回目）に再通知する（`defaultRepeatInterval = 5`、詳細: §6 `[D-1102]`）。
2. **`[Context Page Directory]` および Step 2 以降の Segment 2 注入方式（`REQ-01`、設計で確定）**
   - Segment 2 を毎ステップ使い捨て `user` メッセージとして末尾に付加する構造をやめ、Prefix の単調伸長を壊さずに STALE / 退避ページ情報をモデルへ伝える方式（例: 差分発生時のみ Segment 1 へ安定追記、またはツール結果・次ターン開始時への統合等）および、Step 2 以降の 85% 予算警告（`process_runner.dart`）等の他 Segment 2 利用箇所の扱いを設計で明確化する。
3. **OpenRouter `HTTP-Referer` の既定値（`REQ-03`、設計で確定）**
   - リポジトリの git remote はローカルネットワーク上の URL のため、OpenRouter App Attribution 用の既定 `HTTP-Referer` として有効な HTTPS URL（例: `https://github.com/rerofumi/fm-agent-kernel`、または設定・環境変数で上書き可能な定数）を採用する。希望の公開 URL がある場合は後から差し替え可能とする。

---

## 6. 変更方法・設計

本設計では `D-1101`〜`D-1104` の 4 項目により `REQ-01`〜`REQ-03` を実現する。既存パッケージ間の依存方向（`agent_kernel` ← `agent_drivers` / `agent_runtime` ← `agent_acp`）および外部依存ゼロの制約を維持する。

---

D-1101: Segment 2 `[Context Page Directory]` 毎ステップ一時注入の廃止と差分コミット通知

- **対応 REQ**: `REQ-01`
- **対象ファイル**:
  - `packages/agent_kernel/lib/src/context_memory.dart`
  - `packages/agent_kernel/lib/src/context_pager.dart`
  - `packages/agent_drivers/lib/src/llm/llm_router.dart`
  - `packages/agent_runtime/lib/src/isolate_worker_host.dart`（子プロセス Step 1 コミットの `[D-606]` 整合）
  - 参照のみ（維持確認）: `packages/agent_runtime/lib/src/process_runner.dart`

### 6.1.1 原因と設計方針
- 現行の `EphemeralTailSegment.renderTailContent()`（`context_memory.dart`）は `pageDirectorySummary` を毎ステップ Segment 2 の末尾 `user` メッセージとして射影する。しかし `LeadAgent.runTurn` は `[D-606]` により `pageDirectorySummary` を Segment 1 へコミットせず Segment 2 に残すため、Step 2 以降は「前回ステップ末尾の使い捨て `user(pageDirectorySummary)`」が次ステップで Segment 1 の `assistant` に置換され、一時メッセージが毎回後ろへずれる。これにより末尾チェックポイント方式の自動キャッシュ／トップレベル `cache_control` のチェックポイントが前進不能となり、+20 メッセージ超過時点で `cachedTokens = 0` に転落する。
- **採用方針（差分ワンショット・安定コミット方式）**:
  1. **`EphemeralTailSegment.renderTailContent()` から `pageDirectorySummary` を除外**:
     - `renderTailContent()` は `dynamicContextSummary` と `currentUserInput` のみを結合する。
     - `EphemeralTailSegment.pageDirectorySummary` フィールド自体は廃止せず、`ContextPager.refreshFreshness()` / `prepareFrameForModel*()` が更新する**最新の診断・検査用スナップショット**として維持する（既存の `context_pager_test.dart`, `page_freshness_and_window_test.dart`, `lead_agent_loop_test.dart` `[D-606]` Part 2 との 100% 互換を保つ）。
  2. **通知済みページ状態の追跡（`VirtualContextMemory`）**:
     - `VirtualContextMemory` に非永続の通知済み状態マップを追加する：
       - 型: `final Map<String, ({bool resident, PageFreshnessStatus freshness})> _notifiedPageDirectoryStates = <String, ({bool resident, PageFreshnessStatus freshness})>{};`（公開読み取り・更新ヘルパを提供）。
     - 論理ユーザーターン番号（`_currentTurnNumber`）を増やさずに Segment 1 へ通知ターンを安定追記するヘルパ `void appendContextNoticeTurn(String text)` を `VirtualContextMemory` に追加する（内部で `CanonicalUserTurn(text: text)` を `historySegment.append` し、`pageTable.registerHistoryPage(kind: PageKind.conversation, ..., dirty: true)` を登録する）。
  3. **未通知差分の生成と回復済みエントリの即時 prune（`ContextPager`）**:
     - `ContextPager` に以下の 3 メソッドを追加する：
       - `void pruneRecoveredNotifiedPageStates(VirtualContextMemory memory)`:
         - `memory.notifiedPageDirectoryStates` を走査し、(a) `memory.pageTable` から消滅した `pageId`、または (b) `(resident: true, freshness: PageFreshnessStatus.fresh)` へ回復した Clean Page（例: `sys_mem_pagein` 等による回復）のエントリを通知済みマップから**無条件に除去**する。
         - これにより、回復ステップで新たな差分が無く `buildPendingPageDirectoryDelta` が `null` を返した場合でも、後続ステップで同ページが再度 `STALE` / 退避化した際に確実に再通知される（`RV-001` 対応）。
       - `({String text, Map<String, ({bool resident, PageFreshnessStatus freshness})> nextStates})? buildPendingPageDirectoryDelta(VirtualContextMemory memory)`:
         - `memory.pageTable.cleanPages` を走査し、`(!p.resident || p.freshness != PageFreshnessStatus.fresh)` かつ `memory.notifiedPageDirectoryStates[p.pageId] != (resident: p.resident, freshness: p.freshness)` のページを差分対象として抽出する。
         - 差分対象が空なら `null` を返す（毎ステップの余分なトークン・メッセージ生成ゼロ）。
         - 差分対象がある場合、既存の `_formatPageDirectoryLabel` / `_formatPageDirectoryStatus` を使って以下形式で描画する：
           ```text
           [Context Page Directory Update]
           - pg_0001: /workspace/a.dart (L1-50) [RESIDENT | STALE: modified since read — call sys_mem_pagein or re-read]
           ```
       - `void commitNotifiedPageDirectoryStates(VirtualContextMemory memory, Map<String, ({bool resident, PageFreshnessStatus freshness})> nextStates)`:
         - `memory` の通知済み状態マップへ `nextStates` を反映し、併せて `pruneRecoveredNotifiedPageStates(memory)` を実行する。
     - **重要**: `ContextPager.refreshFreshness()` 自体は `memory.historySegment` を一切変更しない（`[D-208]` 既存テスト契約の維持）。
  4. **推論直前の安定コミット（`buildLlmChatSyscallDefinition` in `llm_router.dart`）および子プロセス Step 1 コミット整合（`isolate_worker_host.dart`）**:
     - `buildLlmChatSyscallDefinition` では、`refreshAndPrepareFrame(...)` / `refreshFreshness(...)` の直後、`projector.project(...)` の直前に、まず **`effectivePager.pruneRecoveredNotifiedPageStates(pcb.memory)`** を毎ステップ無条件に実行し、続けて `effectivePager.buildPendingPageDirectoryDelta(pcb.memory)` を評価する。
     - 差分 `pendingDelta != null` のとき、現在のステップ種別に応じて分岐する：
       - **Case A（Step 1: `pcb.memory.ephemeralSegment.currentUserInput != null`）**:
         - 追記前の `prevDynamicContextSummary = pcb.memory.ephemeralSegment.dynamicContextSummary` をローカル退避したうえで、`pendingDelta.text` を `pcb.memory.ephemeralSegment.dynamicContextSummary` の末尾へ `'\n\n'` 結合する（`dynamicContextSummary` が空ならそのまま代入）。
         - 連続 `user` メッセージを発生させず、かつ Step 1 完了後に `LeadAgent.runTurn`（`[D-606]`）および `IsolateWorkerHost`（下記）が `'$dynSummary\n\n$baseInput'` をそのまま Segment 1 へコミットするため、Step 1 送信内容と Step 2 Segment 1 が**バイト単位で完全一致**する。
         - `commitNotifiedPageDirectoryStates` は `sys_llm_chat` の推論成功（`doneResponse != null` かつ `afterLlmResponse` フック通過）後に実行する。推論失敗時（`LlmDriverException` / `EMPTY_STREAM` / Hook ブロック等）は `pcb.memory.ephemeralSegment.dynamicContextSummary = prevDynamicContextSummary` へ復元する（`RV-003` 対応: `buildLlmChatSyscallDefinition` 単体リトライ時の二重追記防止）。
       - **Case B（Step 2 以降: `pcb.memory.ephemeralSegment.currentUserInput == null`）**:
         - `pcb.memory.appendContextNoticeTurn(pendingDelta.text)` で Segment 1 末尾へ直接コミットし、即座に `commitNotifiedPageDirectoryStates` を実行する。
         - これにより Step $k$ の送信 `messages` は `[..., tool_{k-1}, user(delta)]`、Step $k+1$ は `[..., tool_{k-1}, user(delta), assistant_k, tool_k]` となり、Prefix は常に単調伸長する。以降のステップで新たな状態変化がなければ `buildPendingPageDirectoryDelta` は `null` を返し、Segment 2 は空のままとなる。
     - **子プロセス Step 1 コミット整合（`packages/agent_runtime/lib/src/isolate_worker_host.dart` L1558〜1565, `RV-002` 対応）**:
       - `if (!child.userTurnCommitted)` のコミット処理を `LeadAgent.runTurn`（`process_runner.dart` L1114〜1129）と完全に揃え、`dynamicContextSummary` が非空なら `'$dynSummary\n\n$baseInput'` を Segment 1 へコミットし、`child.pcb.memory.ephemeralSegment.dynamicContextSummary = null` および `currentUserInput = null` をクリアする。これにより子プロセス Step 1 で Case A が `dynamicContextSummary` へ追記した場合も、Step 2 以降に Segment 2 へ残留せず Prefix が一致する。
  5. **他の Segment 2 利用箇所の扱い（維持判断）**:
     - **Step 2 以降の 85% 予算警告**（`process_runner.dart` L1022〜1035）: ターンの残り 15%（例: 64 ステップ中の 55 ステップ目以降）でのみ発動する有界な終端警告であり、`lead_agent_loop_test.dart` が「Segment 1 へコミットされないこと・`ephemeralSegment.dynamicContextSummary` に入ること」を明示テストしているため現行動作を維持する（`REQ-01` 受入条件 3 準拠）。
     - **SIGCONT 制約注入**（`process_runner.dart` L982〜1000、`isolate_worker_host.dart` L1478〜1497）: Step 1 では `currentUserInput` へ結合して `[D-606]` コミット、Step 2 以降では既に `appendUserTurn` で Segment 1 コミットされているため Prefix 破壊はなく現行維持。
     - **`LlmHookAppendTailNote`**（`llm_router.dart` L409〜410）: `[D-220]` の明示的オプトイン契約のため現行維持。

### 6.1.2 失敗時および状態失効後の振る舞い
- **Step 1 の `sys_llm_chat` 失敗（ネットワークエラー・キャンセル・Hook ブロック等）**:
  - Case A では失敗時に `ephemeralSegment.dynamicContextSummary` を追記前の値へ復元し、かつ `commitNotifiedPageDirectoryStates` を呼ばないため、`LeadAgent.runTurn` 経由でも `buildLlmChatSyscallDefinition` 単体リトライでも二重追記や通知漏れが発生しない。
- **Step 2 以降の `sys_llm_chat` 失敗**:
  - Case B では差分通知が既に Segment 1 へ追記済みかつ通知済みマーク済みであるため、リトライ時に二重追記されず同一の通知が保持される。
- **Suspend / Resume（`VirtualContextMemory.restoreFromSnapshot`）**:
  - `restoreFromSnapshot` 実行時に `_notifiedPageDirectoryStates.clear()` を行う。再開後の初回推論ステップで現在の `STALE` / `DELETED` / 退避済みページが一度だけ差分通知され、以降は単調伸長する。
- **回復後の再変化（`STALE` → `FRESH` 回復 → 再 `STALE`）および状態再変化（`STALE` → `DELETED`、`RESIDENT` → `EVICTED`）**:
  - 毎ステップ先頭の `pruneRecoveredNotifiedPageStates` により `FRESH` 回復済みエントリは差分ゼロのステップでも即座に除去されるため、後続で再 `STALE` 化した際に確実に再通知される。また `(resident, freshness)` タプルが前回通知値と異なる遷移時のみ再通知され、同一状態のままのページは二度と再送されない。

### 6.1.3 採用理由と見送った代案
- **採用理由**: 既存の `[D-208]`（`refreshFreshness` の Segment 1 非破壊・`pageDirectorySummary` 更新）および `[D-606]`（Step 1 コミット一致）と衝突せず、実運用で 100 ステップ以上続く ReAct ループの Prefix を完全に単調伸長できる。
- **見送った代案**:
  - *代案 1（`sys_edit_block` 等のツール結果 JSON に STALE 一覧を埋め込む）*: 外部編集や `sys_tx_begin` 等すべての変更経路・ツール結果スキーマに横断変更が必要になり、`PageFreshnessChecker` による統一検知責務と乖離するため見送り。
  - *代案 2（Segment 2 に置いたまま `cache_control` を手動で `messages[len-2]` に打つ）*: `amazon/ergo-1.0` のような自動末尾チェックポイント型プロバイダではクライアントからチェックポイント位置を制御できず根本解決にならないため見送り。

---

D-1102: 大コンテキスト連続キャッシュミス検知器（`PromptCacheMissMonitor`）と状態遷移

- **対応 REQ**: `REQ-02`
- **対象ファイル**:
  - 新規: `packages/agent_kernel/lib/src/prompt_cache_miss_monitor.dart`
  - 更新: `packages/agent_kernel/lib/agent_kernel.dart`（export 追加）

### 6.2.1 データ構造と既定定数
- **`PromptCacheMissWarning`**（不変データクラス）:
  - フィールド:
    - `provider` (`String`)
    - `model` (`String`)
    - `promptTokens` (`int`)
    - `consecutiveMisses` (`int`)
    - `minPromptTokensThreshold` (`int`)
    - `consecutiveThreshold` (`int`)
    - `cacheWriteTokens` (`int?`)
  - `String get message`:
    `'Prompt cache miss streak ($consecutiveMisses consecutive steps with 0 cached tokens at $promptTokens prompt tokens >= $minPromptTokensThreshold) on $provider/$model.'`
  - `Map<String, dynamic> toJson()`:
    ```json
    {
      "code": "CONSECUTIVE_PROMPT_CACHE_MISS",
      "provider": "openrouter",
      "model": "amazon/ergo-1.0",
      "promptTokens": 45000,
      "consecutiveMisses": 3,
      "minPromptTokensThreshold": 16384,
      "consecutiveThreshold": 3,
      "cacheWriteTokens": 44996,
      "message": "Prompt cache miss streak (3 consecutive steps with 0 cached tokens at 45000 prompt tokens >= 16384) on openrouter/amazon/ergo-1.0."
    }
    ```
    （※`cacheWriteTokens` は `null` のときキー省略）
- **`PromptCacheMissMonitor`**（状態機械）:
  - 既定定数:
    - `defaultMinPromptTokens = 16384`
    - `defaultConsecutiveThreshold = 3`
    - `defaultRepeatInterval = 5`
  - コンストラクタ:
    ```dart
    PromptCacheMissMonitor({
      this.minPromptTokens = defaultMinPromptTokens,
      this.consecutiveThreshold = defaultConsecutiveThreshold,
      this.repeatInterval = defaultRepeatInterval,
    })
    ```
    （`minPromptTokens >= 1`, `consecutiveThreshold >= 1`, `repeatInterval >= 1` を `assert` で検証）
  - 追跡スコープ:
    - キー: `(String sessionId, Pid pid)`
    - 保持状態: `({ModelIdentifier lastModel, int consecutiveMisses})`

### 6.2.2 状態遷移・判定規則（実ログ照合済み）
メソッド: `PromptCacheMissWarning? observe({required String sessionId, required Pid pid, required ModelIdentifier model, required LlmUsageTelemetry usage})`

1. **モデル切替チェック**:
   - 既存状態があり `state.lastModel != model` の場合、`consecutiveMisses = 0` へリセットし `lastModel = model` に更新してから以下を評価する。
2. **統計未返却・負値異常値の除外（`cachedTokens == null || cachedTokens < 0`）**:
   - キャッシュ統計を返さないプロバイダや Gemini 暗黙キャッシュの `null` 応答、またはプロバイダ異常値（`cachedTokens < 0`、`RV-004` 対応）では誤報防止のため `consecutiveMisses = 0` にリセットし `null` を返す。
3. **キャッシュ回復（`cachedTokens! > 0`）**:
   - キャッシュヒットが確認できたため `consecutiveMisses = 0` にリセットし `null` を返す。
4. **小コンテキスト（`promptTokens < minPromptTokens`）**:
   - 大コンテキスト連続ミスの対象外であるため `consecutiveMisses = 0` にリセットし `null` を返す。
5. **大コンテキストかつキャッシュミス（`promptTokens >= minPromptTokens && cachedTokens == 0`）**:
   - **`cacheWriteTokens > 0` は除外しない**（実ログ照合結果: Anthropic / Bedrock 系ではキャッシュミス毎に全量 `cacheWriteTokens > 0` が書き込まれるため、除外すると連続キャッシュミスを検知できない。正常な初回ウォームアップは 1 回目のみで 2 回目に `cachedTokens > 0` へ回復するため、`consecutiveThreshold = 3` で誤報を自然に防ぐ）。
   - `consecutiveMisses += 1`。
   - 発火・間引き条件:
     `consecutiveMisses >= consecutiveThreshold && (consecutiveMisses == consecutiveThreshold || (consecutiveMisses - consecutiveThreshold) % repeatInterval == 0)`
     - 既定値（`threshold=3, repeatInterval=5`）では **3, 8, 13, 18, ... 回目**に `PromptCacheMissWarning` を返し、間のステップ（4〜7, 9〜12, ...）では内部カウンタを進めつつ `null` を返す（ログ・CLI スパム抑止）。

### 6.2.3 失敗時および状態失効後の振る舞い
- **LLM 呼び出し失敗（`ok == false`、ネットワークエラー・タイムアウト・Hook ブロック等）**:
  - `observe` を呼ばない（カウンタは増減させず警告も発火しない）。
- **プロセス切替・複数セッション**:
  - `(sessionId, pid)` で分離されているため、子プロセス（`pid > 1`）と親プロセス（`pid == 1`）や別セッション間でカウンタが干渉しない。
- **モデル切替 / キャッシュ回復**:
  - 即座に `consecutiveMisses = 0` にリセットされるため、切替直後や回復直後の 1〜2 回目で誤発火しない。

---

D-1103: キャッシュミス警告の監査ログ・ACP・CLI 伝搬と非中断継続

- **対応 REQ**: `REQ-02`
- **対象ファイル**:
  - `packages/agent_kernel/lib/src/llm_driver.dart`
  - `packages/agent_kernel/lib/src/audit_logger.dart`
  - `packages/agent_drivers/lib/src/llm/llm_router.dart`
  - `packages/agent_acp/lib/src/acp_event_mapper.dart`
  - `packages/agent_acp/lib/src/cli/acp_cli_runner.dart`

### 6.3.1 IF と伝搬フロー
1. **`LlmUsageTelemetry`（`packages/agent_kernel/lib/src/llm_driver.dart`）**:
   - オプショナルフィールド `final PromptCacheMissWarning? cacheMissWarning;` とヘルパ `LlmUsageTelemetry withCacheMissWarning(PromptCacheMissWarning? warning)` を追加する（既存コンストラクタ呼び出しは 100% 互換）。
2. **`LlmIoAuditRecord`（`packages/agent_kernel/lib/src/audit_logger.dart`）**:
   - オプショナルフィールド `final PromptCacheMissWarning? cacheMissWarning;` を追加する。
   - `toJson()` では `if (cacheMissWarning != null) 'cacheMissWarning': cacheMissWarning!.toJson(),` を出力する（非発火時はキーを出力せず既存ログ構造を破壊しない）。
3. **`buildLlmChatSyscallDefinition`（`packages/agent_drivers/lib/src/llm/llm_router.dart`）**:
   - オプショナル引数 `PromptCacheMissMonitor? cacheMissMonitor` を追加（省略時はデフォルト設定の `PromptCacheMissMonitor()` を内部生成）。
   - `router.chatStream(...)` の `await for` ループ内で `event is LlmDoneEvent` を受信した際、`onProcessStreamEvent` / `onStreamEvent` へ転送する**直前**に `effectiveCacheMissMonitor.observe(...)` を実行する。
   - 警告が返った場合:
     - `doneResponse` を `usage.withCacheMissWarning(warning)` を持つ `LlmChatResponse` へ差し替え、`LlmDoneEvent(enrichedResponse)` を `onProcessStreamEvent` / `onStreamEvent` へ渡す。
     - `auditLogger.logLlmIo(LlmIoAuditRecord(..., cacheMissWarning: warning))` で `llm_io.jsonl` に記録する（`afterLlmResponse` フックでブロックされた経路でも実使用量が記録されるため同様に `cacheMissWarning: warning` を渡す）。
     - `sys_llm_chat` の成功返却マップ内 `usage` にも `if (warning != null) 'cacheMissWarning': warning.toJson()` を含める。
     - **非中断継続**: 警告発火を理由に例外スロー・`SyscallResult.failure` 返却を行わず、通常通り `SyscallResult.success` でターンを継続する。
4. **`AcpEventMapper._emitUsageUpdate`（`packages/agent_acp/lib/src/acp_event_mapper.dart`）**:
   - `update['_meta']['fm_agent_os/llmTelemetry']` 内に以下を追加する：
     ```dart
     if (usage.cacheMissWarning != null)
       'cacheMissWarning': usage.cacheMissWarning!.toJson(),
     ```
   - ACP 標準ルートキーには一切独自キーを追加せず、既存の `_meta["fm_agent_os/llmTelemetry"]` 規約を遵守する。
5. **`AcpCliRunner`（`packages/agent_acp/lib/src/cli/acp_cli_runner.dart`）**:
   - `case 'usage_update':` の `[Usage] ...` 出力直後に `meta['cacheMissWarning']` を検査し、非空マップであれば以下を 1 行出力する：
     ```dart
     final cacheWarn = _asStringMap(meta['cacheMissWarning']);
     if (cacheWarn.isNotEmpty) {
       final warnMsg = (cacheWarn['message'] as String?) ??
           'Prompt cache miss streak (${cacheWarn['consecutiveMisses']} consecutive steps, prompt=${cacheWarn['promptTokens']}) on $provider/$model.';
       out.writeln('[WARN:CacheMiss] $warnMsg');
     }
     ```

### 6.3.2 採用理由
- `LlmDoneEvent.response.usage` へ `cacheMissWarning` を載せて単一箇所（`buildLlmChatSyscallDefinition`）で判定することで、既存のコールバック署名（`LlmStreamObserver`, `LlmPidStreamObserver`, `KernelBootstrapConfig`, `AcpServer`）を変更せずに `llm_io.jsonl`・ACP `usage_update`・CLI 表示の 3 経路で 100% 一貫した警告発火を実現できる。

---

D-1104: OpenRouter App Attribution 既定ヘッダと `"fm-agent-kernel"` 表示

- **対応 REQ**: `REQ-03`
- **対象ファイル**:
  - `packages/agent_drivers/lib/src/llm/openrouter_driver.dart`
  - `docs/cheatsheet/llm_providers_and_cache.md`（§3.1 のヘッダ記述整合）
  - 参照のみ（既定引数継承確認）: `packages/agent_drivers/lib/src/llm/llm_router.dart`, `packages/agent_runtime/lib/src/kernel_bootstrap.dart`, `packages/agent_runtime/lib/src/retrospective_runner.dart`

### 6.4.1 変更仕様
- `OpenRouterDriver` に既定定数を追加し、コンストラクタ既定値を変更する：
  ```dart
  static const String defaultBaseUrl = 'https://openrouter.ai/api/v1';
  static const String defaultHttpReferer =
      'https://github.com/rerofumi/fm-agent-kernel';
  static const String defaultXTitle = 'fm-agent-kernel';

  OpenRouterDriver({
    super.baseUrl,
    super.apiKey,
    super.envLoader,
    super.redactor,
    super.httpClient,
    this.httpReferer = defaultHttpReferer,
    this.xTitle = defaultXTitle,
    super.requestTimeout,
  });
  ```
- `buildHeaders(LlmChatRequest request, {String? apiKey})` を以下のように更新する：
  ```dart
  @override
  Map<String, String> buildHeaders(
    LlmChatRequest request, {
    String? apiKey,
  }) {
    final referer = httpReferer?.trim();
    final title = xTitle?.trim();
    return <String, String>{
      ...super.buildHeaders(request, apiKey: apiKey),
      if (request.sessionUuid.trim().isNotEmpty)
        'x-session-id': request.sessionUuid,
      if (referer != null && referer.isNotEmpty) 'HTTP-Referer': referer,
      if (title != null && title.isNotEmpty) ...<String, String>{
        'X-Title': title,
        'X-OpenRouter-Title': title,
      },
    };
  }
  ```
- **既存呼び出し箇所への適用**:
  - `LlmRouter.withDefaults`（`llm_router.dart:83`）、`KernelBootstrap`（`kernel_bootstrap.dart:1172`）、`RetrospectiveRunner`（`retrospective_runner.dart:790`）はいずれも `httpReferer` / `xTitle` を省略して `OpenRouterDriver` を生成しているため、追加変更なしで新既定値が全経路に適用される。
- **互換性・優先順位**:
  - 引数省略: `HTTP-Referer: https://github.com/rerofumi/fm-agent-kernel`、`X-Title: fm-agent-kernel`、`X-OpenRouter-Title: fm-agent-kernel` を送出。
  - 明示上書き（非空文字列）: 指定値（trim 後）を優先送出。
  - 明示抑止（`null`、`''`、または空白のみ）: 対応ヘッダを一切送出しない（`xTitle` 抑止時は `X-Title` と `X-OpenRouter-Title` の両方を省略）。
- **cheatsheet 更新**:
  - `docs/cheatsheet/llm_providers_and_cache.md` §3.1 の認証・識別ヘッダ記述を「App Attribution には `HTTP-Referer` が必須、表示名は `X-Title` / `X-OpenRouter-Title`（既定: `https://github.com/rerofumi/fm-agent-kernel` / `fm-agent-kernel`）」へ更新する。

### 6.4.2 既存テスト影響の確認結果
- リポジトリ全体の調査により、既存テスト（`packages/agent_drivers/test/llm_drivers_test.dart` 等）で `OpenRouterDriver` のヘッダに `'FM Agent OS'` を期待している箇所は存在しないことを確認済み。

---

## 7. 確認手順

すべての受入条件は `E1`（自動テスト）で確認する。

### 7.1 REQ ごとのテストケースと対応表

| REQ | 対象設計 ID | 受入条件 | 追加・更新テストファイルと確認ケース |
| --- | --- | --- | --- |
| `REQ-01` | `[D-1101]` | AC 1: STALE / DELETED / 退避済み Clean Page 存在下の多ステップ ReAct で `ProjectedPrompt.messages` の Prefix が単調伸長し、毎ステップ使い捨て `user` メッセージで末尾が置換されないこと | 1. `packages/agent_kernel/test/context_pager_test.dart`: `EphemeralTailSegment.renderTailContent()` が `pageDirectorySummary` を出力しないこと、`buildPendingPageDirectoryDelta` が状態変化時のみ 1 回差分を返し同一状態連続時は `null` であること、**`STALE` 通知 → `FRESH` 回復 → 差分なしステップ（`pruneRecoveredNotifiedPageStates`）→ 再 `STALE` 化で再通知されること**（`RV-001`）、および `restoreFromSnapshot` 後に通知済みマップがクリアされることを検証。<br>2. `packages/agent_drivers/test/page_freshness_and_window_test.dart`（または `packages/agent_runtime/test/lead_agent_loop_test.dart`）: `buildLlmChatSyscallDefinition` + `LeadAgent.runTurn` を組み合わせ、Step 1 で Clean Page 読取 → Step 2 でファイル編集（`STALE` 化）→ Step 3〜6 で連続ツール実行する 6 ステップ ReAct を実行。各ステップでドライバが受信した `ProjectedPrompt.messages` について、Step $k$ の全メッセージ `[0 .. len(k)-1]` が Step $k+1$ の先頭 `[0 .. len(k)-1]` と完全一致（ロール・内容・toolCalls すべて一致）すること、Step 1 開始前に既に `STALE` があるケース（Case A）でも Step 1 → Step 2 の Prefix が完全一致すること、および Step 1 失敗リトライ時に `dynamicContextSummary` が二重追記されないこと（`RV-003`）を検証。<br>3. 子プロセス経路（`packages/agent_runtime/test/sub_agent_worker_test.dart` または `isolate_worker_host` 関連テスト、`RV-002`）: 子プロセス Step 1 で `ephemeralSegment.dynamicContextSummary` が非空の場合、`!child.userTurnCommitted` のコミットで Segment 1 へ結合コミットされ `ephemeralSegment.dynamicContextSummary` が `null` にクリアされることを検証。 |
| `REQ-01` | `[D-1101]` | AC 2: Clean Page の `STALE` / `DELETED` / 退避検知・`stalePagesCount`・`sys_mem_pagein`・モデルへの状態伝達が動作すること | 上記多ステップ統合テスト内で、(a) `STALE` 化直後のステップに `[Context Page Directory Update]` と該当 `pageId` が 1 回だけモデルへ伝達されること、(b) `PageTable.stalePagesCount` と `llm_io.jsonl` の `stalePagesCount` が正確であること、(c) 既存の `context_pager_test.dart` と `page_freshness_and_window_test.dart`（`sys_mem_pagein` 含む）が全件 pass することを検証。 |
| `REQ-01` | `[D-1101]` | AC 3: `[D-606]`・SIGCONT 制約注入・85% 予算警告・既存プロバイダ互換を壊さないこと | `packages/agent_runtime/test/lead_agent_loop_test.dart` の既存回帰テスト（85% 予算警告テスト、`[D-606]` テスト、SIGCONT テスト）が変更なしで全件 pass することを確認。 |
| `REQ-02` | `[D-1102]`, `[D-1103]` | AC 1, 2, 3: 閾値以上（`>= 16384`）× 連続 3 回 `cachedTokens == 0`（`cacheWriteTokens > 0` を含む）で警告発火し、`llm_io.jsonl`・ACP `usage_update._meta["fm_agent_os/llmTelemetry"]["cacheMissWarning"]`・CLI `[WARN:CacheMiss]` へ出力され、推論が中断せず継続すること。また 4〜7 回目は間引かれ 8 回目で再通知されること | 1. `packages/agent_kernel/test/prompt_cache_miss_monitor_test.dart`（新規）: 境界値テスト（16383 vs 16384、2 回 vs 3 回、`cacheWriteTokens > 0` 連続 3 回での発火、正常初回ウォームアップ 1 回目 `cacheWriteTokens > 0` → 2 回目 `cachedTokens > 0` での非発火、3/8/13 回目の間引き再通知、回復リセット、モデル切替リセット、`cachedTokens == null` リセット、PID・セッション分離）。<br>2. `packages/agent_drivers/test/llm_drivers_test.dart`: `buildLlmChatSyscallDefinition` 経由で 3 連続大コンテキストミス（`promptTokens: 20000, cachedTokens: 0, cacheWriteTokens: 19996`）を実行し、(a) 3 回目の `sys_llm_chat` が `ok: true` で継続すること、(b) `llm_io.jsonl` の 1〜2 行目には `cacheMissWarning` が無く 3 行目に `cacheMissWarning`（`consecutiveMisses: 3, promptTokens: 20000`）が記録されること、(c) `onStreamEvent` に渡る 3 回目の `LlmDoneEvent.response.usage.cacheMissWarning` が非 `null` であることを検証。<br>3. `packages/agent_acp/test/acp_server_test.dart`（または新規ユニットテスト）: `AcpEventMapper.onLlmStreamEvent` に `cacheMissWarning` 付き `LlmDoneEvent` を渡したとき `session/update`（`usage_update`）の `_meta['fm_agent_os/llmTelemetry']['cacheMissWarning']` に出力されルートキーが増えないこと、および `AcpCliRunner` の `usage_update` 表示で `[Usage]` 行の直後に `[WARN:CacheMiss]` 行が出力されることを検証。 |
| `REQ-02` | `[D-1102]` | AC 4: 閾値未満・`cachedTokens == null`・モデル切替直後・`cachedTokens > 0` 回復後で誤発火しないこと | 上記 `prompt_cache_miss_monitor_test.dart` および `llm_drivers_test.dart` の非発火ケース（閾値未満 `16383`、統計未返却 `cachedTokens: null`、2 回ミス後にモデル切替→1 回ミス、2 回ミス後に `cachedTokens: 1000` 回復→2 回ミス、LLM エラー `ok: false` 挟み込み）で全件 `cacheMissWarning == null` であることを検証。 |
| `REQ-03` | `[D-1104]` | AC 1, 2: `OpenRouterDriver` の既定ヘッダに `HTTP-Referer: https://github.com/rerofumi/fm-agent-kernel`、`X-Title: fm-agent-kernel`、`X-OpenRouter-Title: fm-agent-kernel` が含まれ、明示上書き・空文字/`null` 抑止が機能すること | `packages/agent_drivers/test/llm_drivers_test.dart` の `OpenRouterDriver [D-009]` グループに以下を追加：(a) デフォルト生成時の `buildHeaders` およびローカル `HttpServer` 実受信ヘッダで `http-referer`・`x-title`・`x-openrouter-title` を検証、(b) 明示指定（`httpReferer`, `xTitle`）での上書きを検証、(c) `''` / `'   '` / `null` 指定時にこれら 3 ヘッダが送出されないことを検証。 |
| `REQ-03` | `[D-1104]` | AC 3: `docs/cheatsheet/llm_providers_and_cache.md` の記述整合 | `docs/cheatsheet/llm_providers_and_cache.md` §3.1 の記述が `OpenRouterDriver` の既定値・仕様と一致することを目視照合（E3 補助）。 |

### 7.2 実行コマンド

```powershell
# 1. agent_kernel 単体テスト（REQ-01, REQ-02）
dart test packages/agent_kernel/test/context_pager_test.dart packages/agent_kernel/test/prompt_cache_miss_monitor_test.dart

# 2. agent_drivers 単体・統合テスト（REQ-01, REQ-02, REQ-03）
dart test packages/agent_drivers/test/llm_drivers_test.dart packages/agent_drivers/test/page_freshness_and_window_test.dart

# 3. agent_runtime 回帰テスト（REQ-01）
dart test packages/agent_runtime/test/lead_agent_loop_test.dart

# 4. agent_acp テスト（REQ-02）
dart test packages/agent_acp/test/acp_server_test.dart packages/agent_acp/test/acp_cli_and_purity_test.dart

# 5. 影響パッケージ全体の回帰確認
dart test packages/agent_kernel/test
dart test packages/agent_drivers/test
dart test packages/agent_runtime/test
dart test packages/agent_acp/test
```

---

## 8. 所見・変更履歴

### 計画レビュー所見と対応（2026-12-02 / `fm-dev-reviewer` 初回レビュー）

| ID | レベル | 対象 | 所見の要約 | 採否・対応内容 |
| --- | --- | --- | --- | --- |
| `RV-001` | `Must-fix` | `[D-1101]` §6.1.1 / §7.1 | `STALE` 通知済みのページが `sys_mem_pagein` 等で `FRESH` に回復した際、次ステップで他差分がなく `buildPendingPageDirectoryDelta` が `null` を返すと `commitNotifiedPageDirectoryStates` が呼ばれず旧 `STALE` がマップに残留し、再 `STALE` 化時に二度と通知されない。 | **採用・反映済み**: `ContextPager.pruneRecoveredNotifiedPageStates(memory)` を新設し、`buildLlmChatSyscallDefinition` で毎ステップ無条件実行する仕様を §6.1.1 へ追記。§7.1 の `context_pager_test.dart` に `STALE → FRESH 回復 → 差分なしステップ → 再 STALE 化` の自動テストケースを追加。 |
| `RV-002` | `Must-fix` | `[D-1101]` §6.1.1 / §7.1 | `packages/agent_runtime/lib/src/isolate_worker_host.dart` の `if (!child.userTurnCommitted)` が `currentUserInput` のみをコミット・クリアし `dynamicContextSummary` を未コミット・未クリアのまま残すため、子プロセス Step 1 で Case A が追記した内容が Step 2 以降も Segment 2 に残留する。 | **採用・反映済み**: `[D-1101]` の対象ファイルへ `isolate_worker_host.dart` を追加し、子プロセス Step 1 コミットを `LeadAgent.runTurn`（`[D-606]`）と同じ `dynamicContextSummary` 結合コミット＋`dynamicContextSummary = null` クリアに揃える仕様を §6.1.1 へ追記。§7.1 にも子プロセス経路テストを追加。 |
| `RV-003` | `Suggest` | `[D-1101]` §6.1.1 / §6.1.2 / §7.1 | `buildLlmChatSyscallDefinition` 単体呼び出しで Step 1 失敗後に `ephemeralSegment` をクリアせずリトライした場合、`dynamicContextSummary` へ差分が二重追記される可能性がある。 | **採用・反映済み**: Case A で追記前の `dynamicContextSummary` を退避し、推論失敗時に復元する仕様を §6.1.1・§6.1.2・§7.1 へ追記。 |
| `RV-004` | `Suggest` | `[D-1102]` §6.2.2 | `PromptCacheMissMonitor.observe` にプロバイダ異常値 `cachedTokens < 0` が渡された場合の扱いが未明記。 | **採用・反映済み**: §6.2.2 で `cachedTokens == null || cachedTokens < 0` を誤報防止のためリセット・非発火とする仕様を明記。 |
