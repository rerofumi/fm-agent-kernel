# 10. 当初の要望・背景・課題・解決済み判断記録（10_claim.md）

- **プラン**: `docs/plan_20261226_ring1_decision/`
- **プロセス区分**: `Full`（14 パッケージ目の新規ワークスペースパッケージ `packages/agent_decision`［7 つ目の本番 Ring 1 `SystemService`, `serviceId: 'decision'`］新設、`packages/agent_drivers` におけるマルチプロバイダ `DecisionDriver` 群追加、`.agent_os/models.json` スキーマ拡張とチャット用モデルカタログ非汚染、VFS／`io_spill`／`jj diff`／画像の参照渡しバルク選別・Rubric 採点コマンド、`ServiceHostRuntime` 疎結合ポートを介した `Conference` 発言者意図ゲート＆`Growth` 事後内省トリアージ配線、起動プロファイル・診断統合、14 パッケージ `E3-1`〜`E3-7`［7 Ring 1 = 42 順序対］拡張を伴うため）
- **参照資料**:
  - [docs/service_architect.md](../service_architect.md)
  - [docs/architect.md](../architect.md)
  - [docs/cheatsheet/llm_decisions_api.md](../cheatsheet/llm_decisions_api.md)（`PT-01a` 調査完了）
  - [docs/cheatsheet/llm_providers_extended.md](../cheatsheet/llm_providers_extended.md)
  - [docs/cheatsheet/llm_vision_multimodal.md](../cheatsheet/llm_vision_multimodal.md)
- **基準ソース版**: Git `HEAD` `41491cc`（`41491ccb16167c4d6752b54142f1d7b09581ca21` — Step 2-3 `Kernel & Runtime Hook V2` 完了時点・13 パッケージ構成・コア固定 **43 syscall**［`kAcpSyscallCatalog` **42** 記述子］・本番 Ring 1 サービス **6 種**・AcpServer フル構成 **64 RPC ルート**）

---

## 1. 背景と利用者との合意事項

### 1.1 解決したい課題とコア価値

従来の自己回帰（Autoregressive）チャット LLM による大量ファイル探索・テストログ選別・Rubric 採点・マルチペルソナ発言意図確認・事後内省トリアージには、以下の構造的課題がある：

1. **コンテキスト窓の汚染と KV キャッシュ効率低下**: 数十個の候補ファイル、`IoPayloadCapper` が `.agent_os/io_spill/` に退避した長大なコマンド出力、大きな `jj diff`、複数のスクリーンショット／UI 画像のどれが関連するかを調べるだけで、大量の生テキスト／画像トークンをメインエージェント（Segment 1/2）へ読み込む必要があり、トークン消費増大と過去ページの追い出し（Dirty Swap）を招く。
2. **プロンプトインジェクションへの露出**: 非信頼テキストを自己回帰 LLM に読ませて自由記述要約を受け取ると、対象データ内の悪性指示が要約テキスト経由でエージェントの思考へ混入する余地がある。
3. **判定・内部オーケストレーションのコストとレイテンシ**: Yes/No 選別、1〜5 段階の Rubric 採点、グループ議論（`brainstorm`）でのラウンドロビン発言要否確認、平凡なタスク終了後の自律成長（`ws-retro-*`）実行要否判定のたびに重い生成 LLM を起動するのは冗長であり、ローカル小型 Decisions モデル（`local-ollama/d3` 等）や専用 Decisions API を使えば出力トークン実質 `0`・単一フォワードパスで高速評価できる。

これに対し、利用者と事前議論および選択式判断カード（`B-1`〜`B-5`）の確認を経て、以下の前提と方針がすべて合意済みである：

1. **目的とコア価値**:
   - `d3` / `d1` / `d1-omni` / `clef` / `jev` / OpenAI `gpt-6-luna` / Gemini `gemini-decision-*` 等の **Decisions / System One モデル**（非自己回帰・単一パス多問評価・出力トークン実質 `0`・較正済み確率／選択肢／Rubric スコア返却）を、『束石 (Tsuka-Ishi)』のシステムコールおよびランタイム統治下で利用可能にする。
   - 最大の狙いは、コンテキスト上の文字列を再送するのではなく、**VFS パス（複数ファイル／`glob`）・自セッション `.agent_os/io_spill/` 退避出力・`jj diff`・画像（VFS 画像ファイルまたは自セッション `mediaId`）の参照を渡してドライバ／サービス側で直接読み取り一括スコアリング・選別する「コンテキスト無汚染のバルク選別＆Rubric 採点」**（自由記述テキストを一切返さない**意味的データダイオード検疫**）と、**`Conference` ラウンドロビン発言者ゲートおよび `Growth` 事後内省トリアージへの OS 内部疎結合活用**による全体コスト・レイテンシ削減を実現することにある。
2. **プロバイダ範囲（新規 `LlmProviderId` 追加なし）**:
   - `typesafe` 等の新規 `LlmProviderId` 列挙値追加は行わず（Ring 0 変更ゼロ）、**現在実装済みのプロバイダ（`local-ollama`, `ollama-cloud`, `openrouter`, `openai`, `gemini`, `openai-compat`；非対応の `nous-portal` は HTTP `0` 回の Fail-Fast 明示構造化エラー）** が提供・吸収できる範囲とする。
   - TypeSafe Jev / Cloudflare Clef / vLLM / LiteLLM 等は `openai-compat` の 2 方言（`/v1/systemone` および `/v1/decisions`）で吸収する。
3. **マルチモーダル範囲（テキスト＋静止画のみ、音声は対象外）**:
   - 音声入力は WAV 30 秒制限・画像スロットとの同時指定排他・プロバイダ間非対称性のため**対象外（後続移管）**とし、**テキスト＋静止画（`image/png`, `image/jpeg`, `image/webp`）のみ**を対象とする。
4. **設定・チャット一覧非汚染と「未設定時の悪影響ゼロ」要件**:
   - ペルソナ別の `profile.yaml` とは独立に、システム共通の Decision モデルを **`.agent_os/models.json`** のトップレベル `"decision"`（短縮文字列および詳細オブジェクト両対応）で指定できるようにする。既存の 4 段階パス解決優先順を継承し、`"decision"` 設定がチャット用 `providers.<id>.models` 手動リストに混入しないこと、およびチャット非対応の Decision 専用モデルファミリ（`d3*`, `d1`/`d1.*`/`d1-*`, `clef*`, `jev*`, `nimble*`, `tev1*`, `gemini-decision-*` 等）が capability 列を持たないチャット用モデル一覧（`openai-compat` / `openai` 等）へ混入しないことを保証する（※公式に `/v1/responses` 対話兼務モデルである OpenAI `gpt-6-luna` はチャット一覧から強制排除しない）。
   - Decision 機能は**任意利用オプション**であるため、**モデル未指定時（またはプロバイダ無効・資格情報／`baseUrl` 未設定で使えない状態のとき）はシステム全体に一切悪影響を出さないこと**：`contributeToSession` で `'svc:decision'` Capability 自体を付与せず（`ServiceSessionContribution.empty`）、**Segment 0 ツールスキーマ `0 tok`・サービス索引 `0 tok`・HTTP 通信 `0 回`・LLM の空振り呼び出し `0 回`** を保証し、`Conference` / `Growth` も追加 HTTP `0 回` で既存標準動作と 100% 同一に動くこと。
   - 設定済みモデルが実行時に到達不能・タイムアウト等のエラーになった場合も、エージェント呼び出しでは `recoverable: true` ＋標準探索ツールへのフォールバック `hint` を返し、`Conference` / `Growth` 内部ゲートでは例外を隔離して標準動作へ透過的に **Fail-Open フォールバック**し、セッション・議論・成長を決して止めないこと。
5. **アーキテクチャ・セキュリティ不変条件**:
   - **Ring 0（`packages/agent_kernel/`）差分 `0` 行**、コア固定 **43 syscall**（`kAcpSyscallCatalog` **42** 記述子）維持、単一実行ファイル群（3 AOT `.exe`）維持。
   - 14 パッケージ目 **`packages/agent_decision`**（7 つ目の本番 Ring 1 `SystemService`, `serviceId: 'decision'`）＋ `packages/agent_drivers` 内の Decision ドライバ群 ＋ `packages/agent_runtime` の疎結合内部評価ポートとして構成し、`E3-1`〜`E3-7`（コア 5 パッケージの Ring 1 非依存・全 7 Ring 1 サービス **42 順序対**の相互 import `0` 件・Pure-Wire `agent_workbench` のエンジン非依存）、`QuotaLedger`（メイン会話トークンアンカー非破壊）、`ProviderExecutionQueue`、`SecretRedactor`、SSRF 防御、および VFS Path ACL（`deniedSubpaths`・保護パス厳守・`io_spill`/`mediaId` 自セッション隔離）を維持する。

---

## 2. 対象者・想定利用主体

| 対象者・主体 | 主な課題と期待する効果 |
| :--- | :--- |
| **Ring 2 `LeadAgent` および非 `WebResearcher` Ring 3 サブエージェント（`Explorer` / `WorkspaceWorker` / `ConflictResolver`）、合議・相談セッション** | 大量の候補ファイル・自セッション `io_spill` 退避ログ・`jj diff`・スクリーンショット群を自らのコンテキスト窓へページインすることなく、参照指定 1 回で関連上位ファイルや Rubric 採点値（確率・選択肢・スコア）だけを取得し、コンテキスト消費と探索ステップ数を削減する。 |
| **Bot Mode マルチペルソナ運用者（`Conference` ＆ `Growth` 利用者）** | `brainstorm` グループ議論のラウンドロビン意図確認で発言不要なペルソナの重い LLM 起動を省き、また平凡なターン終了後の不要な `ws-retro-*` 作成・内省 LLM 実行をトリアージで削減しつつ、明示 `/reflect`・ロールバック・手戻り時は確実に内省を走らせ、障害時も Fail-Open で安全に継続できる。 |
| **ローカル／ハイブリッド LLM 運用者・セキュリティ管理者** | `.agent_os/models.json` に `"decision": "local-ollama/d3:4b"` や Jev/Clef（`openai-compat`）を 1 箇所書くだけでシステム全体の選別・採点を有効化でき、未設定環境では `0 tok`・通信ゼロで動作し、評価時も自由記述テキスト `0` 文字の意味的データダイオードと VFS `deniedSubpaths` 強制により情報漏洩・インジェクションを防げる。 |

---

## 3. 基準版（`git HEAD 41491cc`）E3 調査および `PT-01a` 技術調査で確認した事実（調査 `A` 全件完了）

1. **全 7 プロバイダの Decisions Wire 仕様と `openai-compat` 2 方言吸収（`PT-01a`: [llm_decisions_api.md](../cheatsheet/llm_decisions_api.md) §2）**:
   - 対応 6 プロバイダは ① **System One Map 方式**（`local-ollama` / `ollama-cloud` `POST <root>/v1/systemone`［最大 64 問・生 Base64 `images`］、`gemini` `POST <base>/v1beta/decisions`［`x-goog-api-key` ヘッダ必須・`?key=` 禁止・JSON ボディ `model`・`inline_data`・最大 1,000 問・`usage.total_input_tokens` と `usageMetadata.promptTokenCount` 両対応］、`openrouter` `POST <base>/api/v1/decisions`［Data URI `image_url`・`noul ?? p_true ?? probability` および `score.probabilities` Map/List・`prompt_tokens ?? input_tokens` 両対応・安全上限 64 問］）と、② **OpenAI Decisions Array 方式**（`openai` `POST <base>/v1/decisions`、`gpt-6-luna`、`input_image` Data URI に `"detail": "high"` 明示必須、`questions[]`/`answers[]` Array、`predicate` → `probability`、要素単位 `type: "refusal"` 検出、最大 400 問）の 2 系統に整理される。
   - `openai-compat` は `wireFormat: "systemone"`（`POST <base>/v1/systemone`：TypeSafe Jev 本家・vLLM `v0.32.0+`・Self-hosted Clef・LiteLLM 対応）と `wireFormat: "openai_decisions"`（`POST <base>/v1/decisions`：LiteLLM `/v1/decisions` 統一ルート等対応）の 2 方言切替（`Ollama` / `OpenAI` コーデック共有）だけで新規 `LlmProviderId` 追加なしに全系統を吸収できる。
   - `nous-portal` は `/v1/chat/completions` と `/v1/models` のみで Decisions API を未提供のため、HTTP `0` 回の Fail-Fast 構造化エラー（`recoverable: false`、標準探索ツールへのフォールバック `hint` 付き）とする。
2. **「未設定時 Segment 0 増分 `0 tok`」の成立機構（`E3`）**:
   - `packages/agent_runtime/lib/src/services/service_registry.dart:"String buildServiceIndexBlock({"` および `packages/agent_runtime/lib/src/bootstrap/session_context_compiler.dart:"serviceRegistry.buildServiceIndexBlock("` は呼び出し元 `cspace` の `'svc:$sid'` 権限を検査するため、`packages/agent_shared_board/lib/src/shared_board_system_service.dart:"ServiceSessionContribution contributeToSession("` と同様に `DecisionSystemService.contributeToSession` がローカル設定検査（HTTP `0` 回）のみで `ServiceSessionContribution.empty` を返せば、Segment 0 スキーマ `0 tok`・サービス索引 `0 tok`・`sys_service_list` 非表示・直接呼び出し `EPERM: CAPABILITY_DENIED` が機械的に成立する。
3. **`.agent_os/models.json` パーサとチャット用モデルカタログ混入境界（`E3` + `PT-01a` §3.1）**:
   - `packages/agent_drivers/lib/src/llm/models_config.dart:"static ModelsConfigLoadResult parseJsonString("` は `decoded['providers'] == null` で早期 return しているため、`"providers"` 省略時にもトップレベル `"decision"` を読めるよう改修が必要である（4 段階パス解決は `packages/agent_drivers/lib/src/llm/models_config.dart:"class ModelsConfigLoader {"` をそのまま継承）。
   - 自動取得カタログでは、`local-ollama`/`ollama-cloud`（`'completion'` 必須）、`openrouter`（`'text'` 必須）、`gemini`（`'generateContent'` 必須）は既に Decision 専用モデルを自動除外している。一方、`packages/agent_drivers/lib/src/llm/llm_provider_strategy.dart:"final class _OpenAiCompatStrategy extends LlmProviderStrategy"` は `embed`/`rerank` のみ除外しており vLLM 等の `/v1/models` から `d3`/`clef`/`jev` 等のチャット非対応 Decision 専用モデルが混入しうる。なお OpenAI `gpt-6-luna` は公式一次資料により `/v1/responses` 対話も可能な兼務モデルと確認されたためチャット一覧から排除せず、チャット非対応 Decision 専用モデルファミリのみを `ModelFamilyCatalog` で除外する。また `packages/agent_drivers/lib/src/llm/model_family_catalog.dart:"static bool? lookupStaticVisionCapability("` の `gemini` 分岐に `gemini-decision-`（静的 Vision `true`）を追加する。
4. **VFS Path ACL・自セッション `io_spill` 専用リーダー・`MediaBlobStore` 所属検証（`E3` + `PT-01a` §3.2）**:
   - `packages/agent_kernel/lib/src/vfs_namespace.dart:"SyscallResult<VfsPathResolution> resolveVirtualPath("` は `checkProtected: true` で `.agent_os` 全般を拒否する。Ring 0 差分 0 行と秘密保護（`.agent_os/models.json`, `.env`, 他セッションログ保護）を両立するため、汎用 VFS の `checkProtected: true` は一切緩めず、`packages/agent_kernel/lib/src/io_payload_capper.dart:"abstract interface class PayloadSpillBackend"` が生成する `/workspace/.agent_os/io_spill/<callerSafeSessionId>/<singleFileName>.txt` に正規化後パスが厳密一致しかつ非 symlink の場合のみ自セッション専用リーダーで読み取る。
   - VFS 画像は `packages/agent_drivers/lib/src/media/pure_dart_image_sanitizer.dart:"static SyscallResult<SanitizedImageResult> validateAndStrip({"` で検証・EXIF 除去し、`mediaId` は `packages/agent_drivers/lib/src/media/file_media_blob_store.dart:"Future<SyscallResult<Uint8List>> readBlob({"` 呼び出し前に呼び出し元セッション履歴／スワップ内の `ImageAttachmentRef` 所属を検証して他セッション横断参照を遮断する。
5. **Ring 3（非 `WebResearcher` 3 プロファイル）・`chat:group`・`conference:*`・`consult:*` への減衰委譲とメイン会話アンカー保護（`E3` + `PT-01a` §3.3）**:
   - Ring 3 プロファイル（`packages/agent_kernel/lib/src/process_profile.dart:"enum ProcessProfileId {"`）のうちワークスペースを持つ 3 種（`explorer`, `workspaceWorker`, `conflictResolver`；隔離 `webResearcher` を除く）、および `chat:group` / `conference:*` / `consult:*` への `'svc:decision'`（`CapRight.read`）付与は、Ring 0 の `packages/agent_kernel/lib/src/capability.dart:"final parentUnion = isServiceScope(resourceScope)"` を利用して `packages/agent_runtime`（`ChildAttemptLauncher`, `SessionContextCompiler`, `isolatedReadOnlyChildConfigFactory`）側のみで Ring 0 差分 0 行で実現できる。
   - トークン会計では `packages/agent_kernel/lib/src/quota.dart:"class QuotaLedger {"`（`QuotaConsumption.recordUsage`）のみを呼び、**`pcb.memory.recordActualPromptTokensAnchor` は絶対に呼ばない**（メイン会話 `ContextPager` のトークンアンカー破壊防止）。また質問数上限超過チャンク分割時は 1 HTTP リクエスト単位で `packages/agent_drivers/lib/src/llm/provider_execution_queue.dart:"Future<ProviderQueueLease> acquire({"` を取得・解放する。
6. **`Conference` ＆ `Growth` への OS 内部疎結合配線境界（`E3`）**:
   - `packages/agent_conference/lib/src/group_chat_orchestrator.dart:"Future<void> _runBrainstormLoop("` および `packages/agent_growth/lib/src/growth_coordinator.dart:"class GrowthCoordinator {"` はどちらも `agent_runtime`（および `agent_drivers`）に依存しており、`agent_decision` パッケージを一切 import せずに `ServiceHostRuntime`（`packages/agent_runtime/lib/src/services/system_service.dart:"abstract interface class ServiceHostRuntime"`）上のオプショナルな内部 Decision 評価ポート経由で発言意図ゲートと事後内省トリアージを実行でき、`E3-6`（全 7 Ring 1・42 順序対の相互 import 0 件）と完全 Fail-Open フォールバックを両立できる。

---

## 4. 解決済み判断事項記録（`A-1`〜`A-2`・`B-1`〜`B-5` 全件確定・未決事項 0 件）

初回要求整理（`PT-01b`）で整理した技術調査 `A-1`〜`A-2` は `PT-01a`（[docs/cheatsheet/llm_decisions_api.md](../cheatsheet/llm_decisions_api.md)）にて完了し、利用者判断カード `B-1`〜`B-5` についても利用者から以下の確定回答を受領し、[20_app_requirement.md](./20_app_requirement.md) および [30_requirement.md](./30_requirement.md) の全 REQ（`REQ-01`〜`REQ-09`）へ確定反映済みである。

### 解決済み判断 `B-1`: 本プランのスコープ境界 — OS 内部反射神経配線の扱い（**採用：案 2**）

- **採用内容**: 本プラン内で `DecisionDriver` 基盤 ＋ エージェント向け Ring 1 `agent_decision` サービスに加え、**`Conference` ラウンドロビン発言者意図ゲート（`packages/agent_conference`）および `Growth` 事後内省トリアージ（`packages/agent_growth`）の OS 内部配線も同時実装**する（`REQ-09`）。
- **必須設計・安全条件**:
  1. `E3-6`（全 7 Ring 1・42 順序対の相互 import 0 件）および Ring 0 差分 0 行を厳守し、`packages/agent_runtime`（`ServiceHostRuntime` 等）が公開するオプショナルな内部 Decision 評価ポートを介して疎結合に呼び出す。
  2. `Conference`: `GroupChatOrchestrator` の `brainstorm` ラウンドロビン意図確認フェーズのみを対象とし（明示 `@mention` 指名時および `delphi` / `debate` は対象外で既存動作維持）、閾値未満の候補ペルソナを生成 LLM 起動前に軽量 `[PASS]` 扱いにする。
  3. `Growth`: 自動 `retrospective` ジョブ投入／実行前に `DistilledTrajectory` から学びの有無を判定して平凡なターンの `ws-retro-*` 作成・LLM 内省をスキップ可能とする。ただし **明示 `reflect` 要求・ロールバック／`suspectTentativeSkills` 非空ターン・`kanban.learning_confirmed` の `card_rework`** は絶対にスキップせず必ず内省を実行する。
  4. 未設定・資格情報不足・`decision` 非マウント時は追加 HTTP `0` 回で既存標準動作と 100% 同一とし、実行時エラー・タイムアウト時も例外を隔離して既存標準動作へ完全 Fail-Open フォールバックする。

### 解決済み判断 `B-2`: `.agent_os/models.json` の設定スキーマと `openai-compat` 専用接続先・方言指定（**採用：案 1**）

- **採用内容**: トップレベル `"decision"` フィールドを新設し、① 短縮文字列（例: `"decision": "local-ollama/d3:4b"`）と ② 詳細オブジェクト（`{"enable"?: bool, "model": "<provider>/<model>", "baseUrl"?: string, "apiKeyEnv"?: string, "wireFormat"?: "auto" | "systemone" | "openai_decisions", "maxQuestionsPerCall"?: int, "maxConcurrency"?: int}`）の両形式に対応する（生 API キー直書き禁止、専用 `baseUrl` / `apiKeyEnv` によるチャット用 `openai-compat` との非干渉共存、SSRF ガード強制）。

### 解決済み判断 `B-3`: 公開コマンド構成・Exposure Tier・無承認 Read-Only 許可範囲（**採用：案 1**）

- **採用内容**: `discoverable` のみ（`direct: 0`）で **`evaluate`**（単一対象の多問採点）＋ **`rank`**（複数候補の一括ランキング選別）の 2 コマンドを公開する。無承認 Read-Only（`CapRight.read` / `RingDecision.allow`）実行を **Ring 2 `LeadAgent` ＋ 非 `WebResearcher` Ring 3（`Explorer` / `WorkspaceWorker` / `ConflictResolver`）＋ `chat:group` / `conference:*` ＋ `consult:*`** で許可し、`WebResearcher` および `Bootstrap` / `Retrospective` / `MemoryConsolidate` フェーズは完全遮断する。

### 解決済み判断 `B-4`: 起動プロファイル既定組込・Plane 2 RPC／CLI 診断範囲（**採用：案 1**）

- **採用内容**: **`--profile full`（7 サービス）と `--profile coding`（5 サービス：`kanban`, `shared_board`, `observer`, `mcp_hub`, `decision`）の双方に既定組み込み**（`core` は `{}` = 0 サービス維持、未設定時 `0 tok`）、3 バイナリ＋`context inspect` で `--enable/disable-service decision` 対応（`KanbanCliRunner._allowedServiceIds` 7 種化）。診断はゼロ HTTP `context inspect` ＋ `_fm_agent_os/status`（`serviceStatus.decision`）＋ `SystemEventBus`（`decision.*`）＋ 読み取り専用 `_fm_agent_os/decision/status` 1 RPC（AcpServer フル構成 **65 RPC ルート**、非マウント時 `-32601`）とし、CLI `/decision` スラッシュコマンドおよび Web Workbench 専用管理 UI パネルは対象外とする。

### 解決済み判断 `B-5`: 確認の重さ・対象外・Evidence class（**採用：案 1**）

- **採用内容**: ローカル `HttpServer` モックによる全プロバイダ Wire・画像・ACL・未設定 `0 tok`・`Conference`/`Growth` OS 内部配線（有効時ゲート動作＆未設定 0 HTTP＆障害時 Fail-Open フォールバック）自動検証 ＋ 全 14 パッケージ `mise run check` ＋ Ring 0 差分 0 行 ＆ `E3-1`〜`E3-7`（42 順序対）＋ 3 AOT `.exe` 再ビルド＆SDK 除外クリーン `PATH` 実起動観測により、**`E1` / `E2` / `E3` のみで完結（`EX` なし）** とする。外部有料 API 実通信・実機モデル主観精度評価・非 Windows OS 検証は対象外とする。

### 残存未決事項

- 未決の技術調査事項（`A`）および利用者判断事項（`B`）はともに **0 件（すべて解決済み）**。詳細設計工程（`PT-02`: `fm-dev-architect`）へ即座に進める状態である。
