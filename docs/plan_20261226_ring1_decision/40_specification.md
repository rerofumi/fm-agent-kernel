# 40. 実装仕様書 — 全体構造・マスターマップ・変更影響完全台帳（`40_specification.md`）

- **プラン**: `docs/plan_20261226_ring1_decision/`
- **プロセス区分**: `Full`（`worklog: disabled`）
- **基準ソース版**: Git `HEAD` `41491cc`（`41491ccb16167c4d6752b54142f1d7b09581ca21` — 13 パッケージ・コア固定 **43 syscall**［`kAcpSyscallCatalog` **42** 記述子］・本番 Ring 1 サービス **6 種**・AcpServer フル構成 **64 RPC ルート**）
- **対象要求**: [30_requirement.md](./30_requirement.md) `REQ-01`〜`REQ-09`（全 9 件 `今回実装` 確定・残存未決事項 0 件）
- **設計項目 ID 帯域**: `[D-3001]`〜`[D-3016]`（直近 Step 2-3 の `D-2901`〜`D-2913` および過去全プランと重複ゼロを機械検索で確認済み）
- **入力正本・参照資料**: [10_claim.md](./10_claim.md) / [20_app_requirement.md](./20_app_requirement.md) / [30_requirement.md](./30_requirement.md) / [docs/cheatsheet/llm_decisions_api.md](../cheatsheet/llm_decisions_api.md) / [docs/service_architect.md](../service_architect.md)

---

## 1. 分割設計書マップ

`40_specification.md` の肥大化を防ぎ見通しを保つため、本書には全体構造・設計項目マスターマップ・一元規約（競合優先順位／副作用境界／状態失効）・機械検索に基づく変更／新規ファイル完全台帳・主要採用理由を置き、各設計項目の正式定義（行頭 `D-30xx:`）と受入確認手順は以下の 3 本へ分割する。

| 文書 | 担当 REQ | 定義する設計項目 ID | 主な内容 |
| :--- | :--- | :--- | :--- |
| [42_spec_drivers_and_models_config.md](./42_spec_drivers_and_models_config.md) | `REQ-01`, `REQ-02` | `[D-3001]`〜`[D-3005]` | `.agent_os/models.json` トップレベル `"decision"`（短縮文字列＋詳細オブジェクト・`"providers"` 省略対応・生キー直書き拒否・4 段階解決）、チャット用モデルカタログ非汚染（Decision 専用ファミリ除外＆対話兼務 `gpt-6-luna` 維持、`gemini-decision-*` 静的 Vision `true`）、Canonical Decision IR（3 質問型・テキスト＋静止画・正規化回答・Usage）、対応 6 プロバイダ Wire コーデック（`openai-compat` 2 方言吸収・`nous-portal` 0 HTTP Fail-Fast）、SSRF 防御（`0.0.0.0` 正規化順序整合）・`SecretRedactor`・`ProviderExecutionQueue` バケット分離＆1 HTTP チャンク単位 Lease 調停 |
| [42_spec_decision_service_and_security.md](./42_spec_decision_service_and_security.md) | `REQ-03`, `REQ-04`, `REQ-05`, `REQ-06` (AC2) | `[D-3006]`〜`[D-3011]` | `packages/agent_decision`（14 パッケージ目）新設・最小権限マウント・未設定／資格情報欠落時の `0 tok`＆0 HTTP 保証・実行時ソフトフォールバック、`discoverable` 2 コマンド `evaluate` / `rank`（`direct: 0`・意味的データダイオード応答・バッチパッキング・決定論的タイブレーク）、VFS Path ACL（`checkProtected: true` 不変）・自セッション専用 `io_spill` リーダー・`jj diff` ロック＆ACL 整合・VFS 画像 EXIF 除去＆自セッション `mediaId` 所属検証、`QuotaLedger` 計上＆`recordActualPromptTokensAnchor` 絶対非更新、Ring 2 + 非 `WebResearcher` Ring 3 + `chat:group`/`conference:*` + `consult:*` 汎用減衰委譲、`buildMountedServicesReport` の CSpace 可視性同期 |
| [42_spec_os_internal_ports_profiles_and_purity.md](./42_spec_os_internal_ports_profiles_and_purity.md) | `REQ-06`, `REQ-07`, `REQ-08`, `REQ-09` | `[D-3012]`〜`[D-3016]` | `ServiceHostRuntime` 疎結合内部評価ポート（`RuntimeDecisionEvaluationPort`・マウント順非依存・非マウント時 0 HTTP・全 7 実装／モック互換）、`GroupChatOrchestrator`（`brainstorm` ラウンドロビン意図確認）発言者ゲート（未読画像ポインタ維持・`@mention`/`delphi`/`debate` 非介入・Fail-Open）、`GrowthCoordinator` 自動 `retrospective` トリアージ（明示 `reflect`／ロールバック／`suspectTentativeSkills`／`card_rework` 強制バイパス・テレメトリ維持・Fail-Open）、確定プロファイル（`full` 7 / `coding` 5 / `core` 0）・`_fm_agent_os/decision/status`（フル 65 RPC）・`serviceStatus.decision`・`decision.*` EventBus、Ring 0 差分 0 行・14 pkg `E3-1`〜`E3-7`（42 順序対）・3 `.exe` クリーン `PATH` 検証・As-Built 5 文書同期 |

---

## 2. 全体アーキテクチャ（14 パッケージ構成・7 Ring 1 = 42 順序対・Ring 0 差分 0 行）

```mermaid
flowchart TD
  subgraph Core["Core 5 パッケージ（Ring 1 依存ゼロ・コア固定 43 syscall / kAcpSyscallCatalog 42）"]
    wire["agent_wire<br/>AcpMethods.decisionStatus"]
    kernel["agent_kernel (Ring 0 TCB)<br/>差分 0 行厳守・LlmProviderId 7 種不変<br/>SyscallGate / CapabilityTable ('svc:decision') / QuotaLedger"]
    domain["agent_domain<br/>(変更なし)"]
    drivers["agent_drivers<br/>ModelsConfig.decision / ModelFamilyCatalog 除外<br/>DecisionDriver 6 プロバイダ (+ openai-compat 2 方言)<br/>DecisionBaseUrlValidator / ProviderExecutionQueue"]
    runtime["agent_runtime<br/>ServiceRegistry (Ring 3 / consult 汎用減衰・0 tok 診断同期)<br/>RuntimeDecisionEvaluationPort (ServiceHostRuntime)"]
  end

  subgraph Ring1["Ring 1 System Services（7 サービス・横の相互 import 0 件・全 42 順序対 E3-6 強制）"]
    kanban["agent_kanban"]
    sboard["agent_shared_board"]
    observer["agent_observer<br/>* 購読 (decision.* 含む)"]
    growth["agent_growth<br/>自動内省トリアージ (強制バイパス + Fail-Open)"]
    conf["agent_conference<br/>brainstorm RR 発言ゲート (Fail-Open)"]
    mcphub["agent_mcp_hub"]
    decision["agent_decision (新規 14 pkg 目・discoverable 2 cmd / direct 0)<br/>DecisionSystemService (Core + Workspace + Runtime 最小権限)<br/>evaluate / rank (意味的データダイオード・自由文 0 文字)<br/>VFS ACL / 自セッション io_spill・mediaId / _fm_agent_os/decision/status"]
  end

  subgraph Root["Composition Root (1-exe)"]
    acp["agent_acp<br/>AcpServer (フル 65 RPC)<br/>ServiceProfile (core 0 / coding 5 / full 7)<br/>ContextInspectSubcommand"]
  end

  workbench["agent_workbench<br/>(Pure-Wire・agent_wire のみ依存・_allowedServiceIds 7 種)"]

  kernel --> wire
  domain --> kernel
  drivers --> domain
  drivers --> kernel
  drivers --> wire
  runtime --> drivers
  runtime --> domain
  runtime --> kernel

  kanban --> runtime
  sboard --> runtime
  observer --> runtime
  growth --> runtime
  conf --> runtime
  mcphub --> runtime
  decision --> runtime

  acp --> runtime
  acp --> kanban
  acp --> sboard
  acp --> observer
  acp --> growth
  acp --> conf
  acp --> mcphub
  acp --> decision
  workbench --> wire
```

### 変更箇所と既存維持箇所の境界

| 層 / パッケージ | 本プランで追加・変更する責務 | 変更せず維持する責務（不変条件） |
| :--- | :--- | :--- |
| **`agent_kernel` (Ring 0)** | **なし（差分 `0` 行）** | `E3-1` 純粋性、`LlmProviderId` 7 列挙値、`SyscallGate` Stage 1〜8、`VfsNamespace`（`checkProtected: true`）、`CapabilityTable.deriveForChild`、`QuotaLedger` |
| **`agent_domain`** | **なし（差分 `0` 行）** | 既存ドメインモデル全般 |
| **`agent_wire`** | `AcpMethods.decisionStatus` 1 定数追加のみ | 既存 RPC / Notification / `McpServerSpec` 契約 |
| **`agent_drivers`** | `ModelsConfig.decision` パース・`"providers"` 省略対応・生キー拒否、Decision 専用ファミリのチャットカタログ除外＆`gemini-decision-*` 静的 Vision `true`、マルチプロバイダ `DecisionDriver`・SSRF・チャンク単位 Queue 調停 | 既存 7 チャット `LlmDriver`、対話兼務 `gpt-6-luna` のチャット利用、`PureDartImageSanitizer`、`FileMediaBlobStore`、`FilePayloadSpillBackend`、`JjDriver` 単一ミューテックス |
| **`agent_runtime`** | `ServiceSessionCompilationContext` オプション環境伝播、`ServiceRegistry` の汎用 Ring 3／隔離 Read-Only セッション減衰派生と `buildMountedServicesReport` 可視性同期、`ServiceHostRuntime` のオプショナル `RuntimeDecisionEvaluationPort` | コア固定 **43 syscall**、Hook V2 `[D-2910]` 継承マトリクス（`personaConsult`/`retrospective` でのサービス Hook 隔離）、既存 6 サービスの Ring 3／`consult:*` 非公開境界 |
| **`agent_decision` (新規)** | `DecisionSystemService`（未設定 `0 tok`・ソフトフォールバック・`evaluate`/`rank`・意味的データダイオード・ACL／自セッション `io_spill`/`mediaId`・Quota 計上＆アンカー非更新・`_fm_agent_os/decision/status`・内部評価ポート提供） | 他 6 Ring 1 パッケージへの依存 `0` 件、`ServiceHostExtensions` 非参照 |
| **`agent_conference` / `agent_growth`** | `RuntimeDecisionEvaluationPort` 経由の `brainstorm` ラウンドロビン発言者ゲート＆自動 `retrospective` トリアージ | `agent_decision` 非 import（`E3-6`）、`@mention`/`delphi`/`debate` 非介入、未読画像ポインタ保護、明示 `reflect`／ロールバック／`suspectTentativeSkills`／`card_rework` 強制内省、非 LLM テレメトリ更新、未設定 0 HTTP ＆障害時完全 Fail-Open |
| **`agent_acp` / `agent_workbench`** | 7 サービスプロファイル（`full` 7 / `coding` 5 / `core` 0）、`--enable/disable-service decision`、フル **65 RPC ルート**、14 pkg `E3-1`〜`E3-7` | デーモン `stdout` 100% NDJSON 純粋性（`E3-3`）、Pure-Wire `agent_workbench` エンジン非依存（`E3-4`）、CLI バックドアゼロ（`E3-5`） |

---

## 3. 設計項目マスターマップ（`REQ-01`〜`REQ-09` 全受入条件対応表）

| 設計 ID | 項目名 | 対応 REQ | 対象パッケージ | 定義文書 |
| :--- | :--- | :---: | :--- | :--- |
| `[D-3001]` | `.agent_os/models.json` トップレベル `"decision"` スキーマ拡張・`"providers"` 省略対応・生 API キー拒否・4 段階解決継承 | `REQ-02` | `agent_drivers` | [42_spec_drivers_and_models_config.md](./42_spec_drivers_and_models_config.md) §1 |
| `[D-3002]` | チャット用モデルカタログ非汚染（Decision 専用ファミリ除外・対話兼務 `gpt-6-luna` 維持・`gemini-decision-*` 静的 Vision `true`） | `REQ-01`, `REQ-02` | `agent_drivers` | [42_spec_drivers_and_models_config.md](./42_spec_drivers_and_models_config.md) §2 |
| `[D-3003]` | Canonical Decision IR（3 質問プリミティブ・テキスト＋静止画入力・正規化回答・Usage マッピング） | `REQ-01` | `agent_drivers` | [42_spec_drivers_and_models_config.md](./42_spec_drivers_and_models_config.md) §3 |
| `[D-3004]` | 6 対応プロバイダ Wire コーデック（System One Map / Gemini / OpenRouter / OpenAI Array / `openai-compat` 2 方言）と `nous-portal` 0 HTTP Fail-Fast | `REQ-01` | `agent_drivers` | [42_spec_drivers_and_models_config.md](./42_spec_drivers_and_models_config.md) §4 |
| `[D-3005]` | カスタム `baseUrl` の SSRF 防御（`0.0.0.0` 正規化順序整合）・`SecretRedactor`・`ProviderExecutionQueue` バケット分離と 1 HTTP チャンク単位 Lease 調停 | `REQ-01`, `REQ-04` | `agent_drivers` | [42_spec_drivers_and_models_config.md](./42_spec_drivers_and_models_config.md) §5 |
| `[D-3006]` | 新規 Ring 1 パッケージ `packages/agent_decision`（14 パッケージ目）新設・最小権限マウント・未設定時 `0 tok` 保証・実行時ソフトフォールバック | `REQ-03` | `agent_decision` | [42_spec_decision_service_and_security.md](./42_spec_decision_service_and_security.md) §1 |
| `[D-3007]` | `discoverable` 2 コマンド（`evaluate` / `rank`, `direct: 0`）の JSON Schema・`example`・意味的データダイオード応答・決定論的スコアリング | `REQ-03`, `REQ-04` | `agent_decision` | [42_spec_decision_service_and_security.md](./42_spec_decision_service_and_security.md) §2 |
| `[D-3008]` | VFS Path ACL 完全強制・自セッション専用 `io_spill` リーダー・`jj diff` ロック＆ACL 整合・VFS 画像 EXIF 除去＆自セッション `mediaId` 所属検証 | `REQ-04`, `REQ-05` | `agent_decision` | [42_spec_decision_service_and_security.md](./42_spec_decision_service_and_security.md) §3 |
| `[D-3009]` | `QuotaLedger` 会計・メイン会話トークンアンカー絶対非更新・単一 `SyscallGate` 通過と構造化監査帰属 | `REQ-05` | `agent_decision` | [42_spec_decision_service_and_security.md](./42_spec_decision_service_and_security.md) §4 |
| `[D-3010]` | Ring 2・非 `WebResearcher` Ring 3・`chat:group` / `conference:*`・`consult:*` への汎用 Read-Only 減衰委譲と `WebResearcher` / `Bootstrap` / `Retrospective` / `MemoryConsolidate` 完全遮断 | `REQ-05` | `agent_runtime`, `agent_acp` | [42_spec_decision_service_and_security.md](./42_spec_decision_service_and_security.md) §5 |
| `[D-3011]` | `ServiceRegistry.buildMountedServicesReport` の CSpace / Schema 可視性同期（未設定時 `context inspect` `0 tok` の厳密一致） | `REQ-03`, `REQ-06` | `agent_runtime` | [42_spec_decision_service_and_security.md](./42_spec_decision_service_and_security.md) §6 |
| `[D-3012]` | `ServiceHostRuntime` の疎結合内部 Decision 評価ポート（`RuntimeDecisionEvaluationPort`）契約とマウント連動・全モック互換設計 | `REQ-09` | `agent_runtime`, `agent_acp`, `agent_decision` | [42_spec_os_internal_ports_profiles_and_purity.md](./42_spec_os_internal_ports_profiles_and_purity.md) §1 |
| `[D-3013]` | `Conference` `brainstorm` ラウンドロビン発言者意図ゲート（`GroupChatOrchestrator`）と非介入・未読画像ポインタ維持・Fail-Open 契約 | `REQ-09` | `agent_conference` | [42_spec_os_internal_ports_profiles_and_purity.md](./42_spec_os_internal_ports_profiles_and_purity.md) §2 |
| `[D-3014]` | `Growth` 事後内省トリアージ（`GrowthCoordinator`）と必須 3 系統強制バイパス・非 LLM テレメトリ維持・Fail-Open 契約 | `REQ-09` | `agent_growth` | [42_spec_os_internal_ports_profiles_and_purity.md](./42_spec_os_internal_ports_profiles_and_purity.md) §3 |
| `[D-3015]` | 確定 3 段階プロファイル（`full` 7 / `coding` 5 / `core` 0）・CLI フラグ・`_fm_agent_os/decision/status` RPC（フル 65 RPC）・`serviceStatus.decision`・`decision.*` EventBus | `REQ-06` | `agent_wire`, `agent_decision`, `agent_acp`, `agent_workbench` | [42_spec_os_internal_ports_profiles_and_purity.md](./42_spec_os_internal_ports_profiles_and_purity.md) §4 |
| `[D-3016]` | Ring 0 差分 0 行・コア 43 syscall 不変・`E3-1`〜`E3-7` 14 パッケージ（7 Ring 1 = 42 順序対）拡張・3 AOT `.exe` クリーン `PATH` 実観測・As-Built 5 文書同期 | `REQ-07`, `REQ-08` | 全 14 pkg, `docs/` | [42_spec_os_internal_ports_profiles_and_purity.md](./42_spec_os_internal_ports_profiles_and_purity.md) §5 |

### REQ 単位の対応設計 ID 一覧（`90_status.md` 転記用）

- **`REQ-01`**: `[D-3002]`, `[D-3003]`, `[D-3004]`, `[D-3005]`
- **`REQ-02`**: `[D-3001]`, `[D-3002]`
- **`REQ-03`**: `[D-3006]`, `[D-3007]`, `[D-3011]`
- **`REQ-04`**: `[D-3005]`, `[D-3007]`, `[D-3008]`
- **`REQ-05`**: `[D-3008]`, `[D-3009]`, `[D-3010]`
- **`REQ-06`**: `[D-3011]`, `[D-3015]`
- **`REQ-07`**: `[D-3016]`
- **`REQ-08`**: `[D-3016]`
- **`REQ-09`**: `[D-3012]`, `[D-3013]`, `[D-3014]`

---

## 4. 競合優先順位・副作用境界・状態失効の一元規約

| 規約 | 一元定義 |
| :--- | :--- |
| **`.agent_os/models.json` パス解決優先順位** | ① `<sessionCwd>/.agent_os/models.json` ＞ ② `<inferredMainRepoRoot(sessionCwd)>/.agent_os/models.json`（隔離 `.agent_os/ws/*` ワークスペース時） ＞ ③ `<agentHomeDir>/.agent_os/models.json` ＞ ④ `<Directory.current>/.agent_os/models.json` ＞ ⑤ 未設定既定（`decision: null`）。 |
| **Decision 接続先 `baseUrl`・API キー解決優先順位** | ・**`baseUrl`**: `decision.baseUrl`（指定時最優先） ＞ `providers.<id>.baseUrl` ＞ プロバイダ標準環境変数（`OLLAMA_HOST`, `OPENAI_COMPAT_BASE_URL` 等） ＞ `ProviderEndpointRegistry.defaultBaseUrl(provider)`。LLM ツール引数からの URL 指定口は設けない。<br/>・**API キー**: `decision.apiKeyEnv` 指定時は当該環境変数名のみを `LlmEnvLoader` から解決（チャット用環境変数へ混線フォールバックしない）；未指定時は `ProviderEndpointRegistry.apiKeyEnvVars(provider)` 優先順で解決。`models.json` への生キー直書きは無条件拒否して Decision 無効化（`[D-3001]`）。 |
| **`wireFormat`・質問上限・Queue バケット優先順位** | ・**`wireFormat`**: 固有プロバイダ 5 種は各ネイティブ Wire 固定；`openai-compat` は `decision.wireFormat == openai_decisions` なら `/v1/decisions` Array、`auto`（既定）または `systemone` なら `/v1/systemone` Map。<br/>・**1 HTTP チャンク上限**: `min(プロバイダ上限 M, decision.maxQuestionsPerCall ?? M)`。<br/>・**Queue バケット**: `decision.baseUrl` がチャット側と別 origin の場合は専用バケット `'decision:<provider>:<origin>'`、同一 origin（または省略）かつ `maxConcurrency == null` の場合は既存 `'<provider>'` バケットを共有して単一ローカル GPU を直列保護（`[D-3005]`）。 |
| **サービスマウント優先順位** | `AcpServerConfig.services != null` ＞ `config.enabledServiceIds != null`（CLI `--profile`＋左から右後勝ち `--enable-service` / `--disable-service` / `--no-kanban`、かつ `enableKanban: false` なら `'kanban'` 除外）＞ デフォルト全 7 ビルトイン（`enableKanban: false` なら `'kanban'` を除く 6 種）＋`extraServices`。 |
| **副作用の許容境界** | 1) セッション起動・`contributeToSession`・`context inspect`・`_fm_agent_os/status`・`_fm_agent_os/decision/status` は **HTTP 通信 `0` 回・ファイル書込 `0` 回** で完結する。<br/>2) `evaluate` / `rank` は完全 Read-Only（VFS 書込ゼロ、`FileMediaBlobStore` 永続化ゼロ、Segment 0 変更ゼロ、承認プロンプトゼロ）とし、すべての引数・VFS Path ACL・`io_spill` 自セッション一致・`mediaId` 所属・画像サニタイズ・SSRF・クオータ事前残量検査が **HTTP 送信前に Fail-Closed で完了** する。<br/>3) トークン・コスト消費の `QuotaConsumption.recordUsage` 計上は完了 HTTP チャンク分のみを `finally` で実行し、**`pcb.memory.recordActualPromptTokensAnchor` は一切変更しない**（`[D-3009]`）。 |
| **状態・キャッシュ失効条件と失効後動作** | 1) **セッション Segment 0 の単調性**: セッション開始時の `contributeToSession` 判定結果は当該世代（`snapshotGeneration`）中固定とし、セッション実行中に Segment 0 のツール配列・サービス索引を動的変更しない。`.agent_os/models.json` 更新後は新規セッションまたは `/reload`（`KernelBootstrap.reloadContext` 世代境界）で再評価する。<br/>2) **Ollama `/api/show` Vision/Capability キャッシュ**: 既存 `OllamaMetadataClient` の 10 分 TTL positive キャッシュを共有し、期限切れ後は次回画像付き呼び出し時に再取得、非 2xx 時はキャッシュ汚染せず `VisionCapability.unknown` へフォールバックする。<br/>3) **`workspace_switch` / `dispose()`**: ワークスペース／Bot Home 切替時は新スコープの `(cwd, agentHomeDir)` で `ModelsConfigLoader` / `LlmEnvLoader` を都度解決するため旧スコープ設定は残留しない。`DecisionSystemService.dispose()` 時は `ServiceHostRuntime.setDecisionEvaluationPort(null)` により内部評価ポートを即座に失効させ、所有 HTTP クライアントを冪等に解放する。 |

---

## 5. 機械検索に基づく影響棚卸しと変更・新規ファイル完全台帳

基準版 `41491cc` に対し `git grep` で変更対象シンボル・固定件数アサーションを全数棚卸しした結果は以下のとおり：
- `ServiceHostRuntime` / `SystemServiceHost` 実装・モッククラス: `lib/` 2 件（`AcpServer`, `_ScopedSystemServiceHost`）、`test/` 5 件（`_FullStubSystemServiceHost`, `_FakeConferenceHost`, `_FakeRuntimeHost`, `_CapturingSystemServiceHost`, `_MockSystemServiceHost`）＝ **計 7 クラス全数確認**。
- `buildMountedServicesReport` / `estimatedServiceIndexTokens`: `lib/` 4 ファイル、`test/` 5 ファイル。
- `kKnownBuiltinServiceIds` / `_allowedServiceIds` / `ServiceProfile`: `lib/bin/` 6 ファイル、`test/` 9 ファイル。
- `"mcp_hub"`（既存 6 サービス全列挙箇所の網羅照合）および `registeredRequestMethods`（`64` → `65` RPC ルート数検査）: `test/` 計 10 ファイル（下記 §5.2 に全数記載）。

### 5.1 新規作成ファイル（17 ファイル）

- **`packages/agent_drivers`（6 ファイル）**:
  - `packages/agent_drivers/lib/src/decision/decision_models.dart`（`[D-3003]`）
  - `packages/agent_drivers/lib/src/decision/decision_base_url_validator.dart`（`[D-3005]`）
  - `packages/agent_drivers/lib/src/decision/system_one_decision_codec.dart`（`[D-3004]`）
  - `packages/agent_drivers/lib/src/decision/openai_decisions_codec.dart`（`[D-3004]`）
  - `packages/agent_drivers/lib/src/decision/decision_driver.dart`（`[D-3004]`, `[D-3005]`）
  - `packages/agent_drivers/test/decision_models_config_and_catalog_test.dart`（`REQ-02`, `REQ-01` AC3）
  - `packages/agent_drivers/test/decision_driver_multi_provider_test.dart`（`REQ-01`, `REQ-04` AC3）
- **`packages/agent_runtime`（1 ファイル）**:
  - `packages/agent_runtime/lib/src/services/decision_evaluation_port.dart`（`[D-3012]`）
- **`packages/agent_decision`（新規 14 パッケージ目 — 11 ファイル）**:
  - `packages/agent_decision/pubspec.yaml`（`[D-3006]`）
  - `packages/agent_decision/lib/agent_decision.dart`（`[D-3006]`）
  - `packages/agent_decision/lib/src/decision_system_service.dart`（`[D-3006]`, `[D-3012]`, `[D-3015]`）
  - `packages/agent_decision/lib/src/decision_availability_resolver.dart`（`[D-3006]`）
  - `packages/agent_decision/lib/src/resolvers/own_session_io_spill_reader.dart`（`[D-3008]`）
  - `packages/agent_decision/lib/src/resolvers/decision_target_resolver.dart`（`[D-3008]`）
  - `packages/agent_decision/lib/src/evaluation/decision_rank_batcher.dart`（`[D-3007]`）
  - `packages/agent_decision/lib/src/syscalls/decision_command_specs.dart`（`[D-3007]`, `[D-3009]`）
  - `packages/agent_decision/lib/src/rpc/decision_rpc_handlers.dart`（`[D-3015]`）
  - `packages/agent_decision/test/decision_service_evaluate_and_rank_test.dart`（`REQ-03`, `REQ-04`）
  - `packages/agent_decision/test/decision_security_acl_and_quota_test.dart`（`REQ-05`）
- **`packages/agent_acp`（1 ファイル）**:
  - `packages/agent_acp/test/decision_service_integration_test.dart`（`REQ-03`, `REQ-05`, `REQ-06`, `REQ-09`）

### 5.2 既存編集ファイル（実装・モック・既存契約テスト・ビルド・文書）

- **`packages/agent_wire`**:
  - `lib/src/acp_protocol_constants.dart`（`[D-3015]`：`AcpMethods.decisionStatus` 追加）
  - `test/secret_redactor_and_wire_utils_test.dart`（`AcpMethods.decisionStatus` 定数テスト追加）
- **`packages/agent_drivers`**:
  - `lib/agent_drivers.dart`（新規 `decision/*` 型の export 追加）
  - `lib/src/llm/models_config.dart`（`[D-3001]`：`DecisionWireFormat`, `DecisionModelConfig`, `ModelsConfig.decision`, `"providers"` 省略対応, 生キー直書き拒否）
  - `lib/src/llm/model_family_catalog.dart`（`[D-3002]`：`isExcludedDecisionOnlyFamily`, `gemini-decision-*` 静的 Vision `true`）
  - `lib/src/llm/llm_provider_strategy.dart`（`[D-3002]`：カタログパーサへの `isExcludedDecisionOnlyFamily` 適用）
  - `lib/src/llm/provider_endpoint_registry.dart`（`[D-3004]`：`/v1/systemone`, `/v1beta/decisions`, `/v1/decisions`, `/api/v1/decisions` 正規化ヘルパ）
  - `lib/src/llm/provider_execution_queue.dart`（`[D-3005]`：`configureBucket` ＆ `applyModelsConfig` Decision 専用バケット同期）
- **`packages/agent_runtime`**:
  - `lib/agent_runtime.dart`（`decision_evaluation_port.dart` export 追加）
  - `lib/src/services/system_service.dart`（`[D-3010]`, `[D-3012]`：`ServiceSessionCompilationContext` オプション環境フィールド、`ServiceHostRuntime.decisionEvaluationPort` / `setDecisionEvaluationPort`）
  - `lib/src/services/service_registry.dart`（`[D-3010]`, `[D-3011]`：Ring 3 減衰 CSpace 派生、隔離 Read-Only セッション寄与、`buildMountedServicesReport` CSpace 可視性同期）
  - `lib/src/context_inspection_service.dart`（`[D-3010]`, `[D-3011]`：`ServiceSessionCompilationContext` への `environment`/`envLoader`/`modelsConfig` 受け渡しと `schemaContext` 連携）
  - `lib/src/bootstrap/session_context_compiler.dart`（`[D-3010]`：`isConsultSession` Read-Only サービス権限・索引ブロック連結整合）
  - `lib/src/worker/isolate_worker_host.dart`, `lib/src/worker/child_attempt_launcher.dart`, `lib/src/kernel_bootstrap.dart`（`[D-3010]`：Ring 3 / `consult:*` / `conference:*` 減衰委譲配線）
  - `test/service_registry_validation_test.dart`（`_FullStubSystemServiceHost` 追従＋`buildMountedServicesReport` CSpace 可視性テスト追加）
  - `test/derive_child_session_and_primitives_test.dart`（Ring 3 / `consult:*` 減衰委譲＆既存 Hook V2 隔離維持テスト追加）
- **`packages/agent_conference`**:
  - `lib/src/conference_system_service.dart`, `lib/src/group_chat_orchestrator.dart`（`[D-3013]`：`brainstorm` ラウンドロビン発言者意図ゲート＋完全 Fail-Open）
  - `test/conference_convene_and_service_test.dart`（`_FakeConferenceHost` モック追従＋発言者ゲート／未読画像ポインタ／非介入／Fail-Open テスト追加）
- **`packages/agent_growth`**:
  - `lib/src/growth_system_service.dart`, `lib/src/growth_coordinator.dart`（`[D-3014]`：自動 `retrospective` トリアージ＋3 系統強制バイパス＋完全 Fail-Open）
  - `test/growth_system_service_test.dart`（`_FakeRuntimeHost` モック追従＋トリアージ／強制バイパス／テレメトリ維持／Fail-Open テスト追加）
- **`packages/agent_kanban`（テストモック追従のみ）**:
  - `test/kanban_system_event_bus_test.dart`（`_CapturingSystemServiceHost` へ `decisionEvaluationPort` 1 行追加）
  - `test/kanban_system_service_lifecycle_test.dart`（`_MockSystemServiceHost` へ `decisionEvaluationPort` 1 行追加）
- **`packages/agent_acp`**:
  - `pubspec.yaml`（`agent_decision: ^0.1.0` 追加）
  - `lib/src/server/service_profile_resolver.dart`（`[D-3015]`：`full` 7 / `coding` 5 / `core` 0、`kKnownBuiltinServiceIds` 7 種）
  - `lib/src/acp_server.dart`（`[D-3012]`, `[D-3015]`：`DecisionSystemService` マウント、`decisionEvaluationPort` 保持・`_ScopedSystemServiceHost` 委譲）
  - `lib/src/server/acp_bootstrap_wiring.dart`（`[D-3010]`：`ServiceSessionCompilationContext` へ `effectivePolicy.config` / `envLoader` 受け渡し）
  - `lib/src/cli/context_inspect_subcommand.dart`（`[D-3015]`：`DecisionSystemService` 組込）
  - 既存契約テスト追従（`full` 7 / `coding` 5 サービス、フル 65 RPC、14 pkg `E3-1`〜`E3-7` 42 順序対）:
    - `test/acp_rpc_router_and_syscall_catalog_test.dart`（64 → **65** RPC ルート、`AcpMethods.decisionStatus` 追加）
    - `test/service_profile_resolver_test.dart`（`full` 7 / `coding` 5 マトリクス追従）
    - `test/four_config_matrix_test.dart`（各プロファイルの期待 `mountedServices` に `'decision'` 反映＋`_fm_agent_os/decision/status` 検証）
    - `test/context_inspect_tokens_test.dart`（7/5 サービス一覧、未設定時 `decision` `0 tok` および有効設定時 `index > 0` 検証）
    - `test/no_kanban_mount_and_mock_service_test.dart`（デフォルト `enableKanban: false` 時の期待マウント一覧へ `'decision'` 追加）
    - `test/conference_service_integration_test.dart`（フル RPC ルート数 `64` → `65` 追従）
    - `test/growth_service_integration_test.dart`（デフォルトマウント 7 種・`coding` 5 種・フル RPC `64` → `65` 追従）
    - `test/observer_integration_test.dart`（`--disable-service observer` 時の有効 ID 一覧へ `'decision'` 追加）
    - `test/acp_cli_profile_forwarding_test.dart`（`--help` `'decision'` 表記および転送テスト追加）
    - `test/stage3_architecture_and_purity_test.dart`（`[D-3016]`：14 pkg・42 順序対・`DecisionSystemService` Manifest・クリーン `PATH` 検証追加）
- **`packages/agent_workbench`**:
  - `lib/src/kanban_cli_runner.dart`（`[D-3015]`：`_allowedServiceIds` 7 種化、ヘルプ文言同期）
  - `test/kanban_cli_runner_profile_test.dart`（`'decision'` フラグ転送＆7/5 プロファイルヘルプ文言追従）
- **ルート構成・As-Built 現行 5 文書**:
  - `pubspec.yaml`, `mise.toml`（`packages/agent_decision` 追加 — 14 パッケージ構成）
  - `docs/{service_architect,architect,ref_kernel,ref_cli,ref_app}.md`（`[D-3016]`：As-Built 同期）

### 5.3 編集禁止範囲（厳守）

- **`packages/agent_kernel/**`**（基準版 `41491cc` から **差分 0 行**、`REQ-07` AC1）。

---

## 6. 主要な採用理由と見送り案

| 設計論点 | 採用案 | 見送り案と見送り理由 |
| :--- | :--- | :--- |
| **`Conference` / `Growth` からの内部 Decision 呼び出し境界** | `ServiceHostRuntime` 上のオプショナルな `RuntimeDecisionEvaluationPort`（関数ゲッター `() => runtime.decisionEvaluationPort` によるマウント順非依存解決）を介し、未設定・非マウント時は 0 HTTP、エラー・タイムアウト時は `null` 返却で完全 Fail-Open とする（`[D-3012]`〜`[D-3014]`）。 | **代案 A**: `agent_conference` / `agent_growth` から `package:agent_decision` を直接 import する案 → `E3-6`（Ring 1 相互 import 0 件）に違反するため不可。<br/>**代案 B**: Plane 3 `SystemEventBus` の往復イベントで問い合わせる案 → Plane 3 は一方向通知専用でありリクエスト／レスポンス待ち合わせや `CancellationToken` 伝播に不適なため見送り。 |
| **`openai-compat` での Jev / Clef / vLLM / LiteLLM 吸収方式** | 新規 `LlmProviderId` を追加せず、`models.json` `decision` の専用 `baseUrl`・`apiKeyEnv`・`wireFormat`（`systemone`［`auto` 既定］/ `openai_decisions`）で既存の Ollama Map / OpenAI Array コーデックを 100% 共有し、別 origin 時は `ProviderExecutionQueue` バケットを分離する（`[D-3001]`, `[D-3004]`, `[D-3005]`）。 | **代案 A**: Ring 0 `LlmProviderId` に `typesafe` / `cloudflare` 等を追加する案 → Ring 0 差分 0 行不変条件に違反し、7 プロバイダ戦略全体に波及するため見送り。<br/>**代案 B**: チャット用 `providers.openai-compat.baseUrl` を流用する案 → ローカル `llama-server` チャット運用と同時利用できなくなるため不可。 |
| **自セッション `io_spill` の読み取り方式** | Ring 0 `VfsPathNormalizer.protectedSegments`（`'.agent_os'`）は一切緩めず、`/workspace/.agent_os/io_spill/<callerSafeSessionId>/<singleFile>.txt` に正規化一致しかつ全 4 階層が非 symlink の場合のみ読む専用 `OwnSessionIoSpillReader` を `agent_decision` に設ける（`[D-3008]`）。 | `VfsNamespace` で `.agent_os/io_spill` を一般 Read 開放する案 → Ring 0 変更が発生する上、`sys_read_lines` / `sys_glob` から他セッションの退避ログまで列挙可能になるリスクがあるため不可。 |
| **Ring 3・`consult:*`・`conference:*` への権限委譲方式** | `ServiceRegistry` で `ServiceCommandSpec.exposurePolicy` と Ring 0 既存 `CapabilityTable.deriveForChild` に基づく汎用 Read-Only `'svc:*'` 減衰派生を行い、`deriveChildSession` の Hook V2 隔離（`[D-2910]`）は無変更で維持する（`[D-3010]`）。 | `agent_runtime` 内に `if (serviceId == 'decision')` を直書きする案 → `E3-6`（コア層の個別 Ring 1 サービス非依存原則）に反するため不可。また `deriveChildSession(personaConsult)` で `inheritsServiceContributions = true` に変える案は `[D-2910]` のサービス Hook 隔離契約を壊すため見送り。 |

---

## 7. 未解決事項と次工程（`PT-03`: `fm-dev-taskplanner`）への引き渡し

- **未解決事項**: 目的・範囲・IF・セキュリティ境界・検証範囲に関する未解決事項は **0 件（すべて確定済み）**。
- **次工程への引き渡し要点**:
  1. §5.1〜§5.2 の全対象ファイルはパッケージ DAG 順（Wave 1: `agent_wire` + `agent_drivers` → Wave 2: `agent_runtime` + 新規 `agent_decision` → Wave 3: `agent_conference` + `agent_growth`［並列排他編集可］→ Wave 4: `agent_acp` + `agent_workbench` + ルート `pubspec.yaml`/`mise.toml` + AOT ビルド＆クリーン `PATH` 検証 + As-Built 5 文書同期）に自然な排他ファイル所有権へ分解可能である。
  2. `ServiceHostRuntime` に `decisionEvaluationPort` / `setDecisionEvaluationPort` を追加する WP では、コンパイル整合を保つため §5.2 に列挙したテストモック 5 ファイル＋`AcpServer`（または段階的統合順）の所有権整合を `41_work_packages.md` で明示すること。
