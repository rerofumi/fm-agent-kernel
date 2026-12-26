# Ring 1 System Service アーキテクチャ設計 (`service_architect.md`)

本書は、エージェント基盤システム **『束石 (Tsuka-Ishi)』**（FM Agent OS / `fm-agent-kernel`）における **Ring 1 System Service 層** の設計原則・パッケージ境界・通信規約・LLM 公開戦略・運用ルールを定義するベースドキュメントです。

システム全体の構成については [アーキテクチャ設計 (`docs/architect.md`)](./architect.md) を参照してください。

> [!IMPORTANT]
> **本書のステータス（Living Document）**:
> **Step 1（Ring 0 汎用 IPC 基盤 ＋ `agent_kanban` 完全移行）、Step 2（`agent_shared_board` 分離 ＋ 狭小ファサード ＋ マルチサービス CLI プロファイル ＋ トークン診断 ＋ `E3-6` 相互 import ゼロ検査）、Step 3（`SystemEventBus` Plane 3 ＋ `packages/agent_observer` / `ObserverSystemService` ＋ 実 LLM `direct` vs `discoverable` 計測定着）、Step 4（`packages/agent_growth` / `GrowthSystemService` 分離 ＋ 汎用 `BackgroundJobStore` v2 / `BackgroundJobEngine` ＋ `SystemEventBus` 疎結合化）、Step 2-1（`packages/agent_conference` / `ConferenceSystemService` 分離 ＋ 3 議論プロトコル `brainstorm`/`delphi`/`debate` ＋ エージェント起点 `discoverable` コマンド `conference_convene` ＋ `GroupChatRpcDelegate` 共有 RPC 委譲境界 ＋ `hasActiveBotHomeJobs` デタッチ保護一本化）、Step 2-2（`packages/agent_mcp_hub` / `McpHubSystemService` 新設 ＋ `stdio` / `Streamable HTTP`［4 層 SSRF 防御・JSON/SSE・`MCP-Protocol-Version`/`Mcp-Session-Id`・`HTTP DELETE`］＋ Lazy Spawn/Connect・Clock DI アイドル回収・透過復旧・`tools/list_changed` ＋ Progressive Disclosure `discoverable` 4 コマンド［`list_servers`/`search_tools`/`describe_tool`/`call_tool`, `direct: 0`］＋ 宣言的設定ファイル＆VFS Read-Only 保護・ペルソナ別 ACL・出力検疫 ＋ コア `sys_mcp_*` 完全撤去［43 syscall 純化］＋ 13 パッケージ・6 Ring 1［30 順序対］`E3-1`〜`E3-7` 拡張）、および Step 2-3（`Kernel & Runtime Hook V2 基盤`: Ring 0 `HookAfterEnrichError`・Stage 1 `EINVAL` Stage 6 通知境界・事前 Fail-Closed `EPERM: HOOK_ERROR` / 事後 Fail-Open 例外隔離・`ServiceAttributed*Hook`・`HookInterventionRecord`、`LlmChatSyscallExecutor` `afterLlmResponse` 例外時クオータ計上＆`llm_io.jsonl` 絶対保証・`LlmHookAppendTailNote` 保護、`ServiceSessionContribution` 3 種 Hook 寄与・`ServiceRegistry` `serviceId` 昇順自動帰属ラップ＆`appliedServiceIds` 冪等合成・`deriveChildSession` 継承マトリクス・`EventBusAuditLogSink` `hookInterventions` 透過配信）は実装済み（As-Built）** です（**13 パッケージ構成・234 テストファイル**［1,440 テスト］・コア **43 syscall** 固定［`kAcpSyscallCatalog` 42］・6 本番 Ring 1 サービス・AcpServer フル構成 **64 RPC ルート**［コア 26 ＋ Ring 1 38: `kanban` 20 + `shared_board` 5 + `observer` 2 + `growth` 5 + `conference` 2 + `mcp_hub` 4］維持・4 狭小ファサード＋`ServiceHostContext`・`ScopedEventBus` トピック所有権強制・`ScopedBackgroundJobPort` 汎用永続ジョブ基盤・`Observer` / `Growth` は `hidden`［LLM ツール 0 件／Segment 0 増分 0］、`Conference` は `discoverable` 1 件 `conference_convene`［`estimatedToolSchemaTokens: 0` / `estimatedServiceIndexTokens: 129`、`coding` 増分 `0`］、`MCP Hub` は `discoverable` 4 件［`estimatedToolSchemaTokens: 0` / `estimatedServiceIndexTokens: 71`、`full`/`coding` 双方に既定組み込み］）。
> **後続の次世代候補（Phase C 以降）**（`tool_assist`, `verification`, `governor`, MCP Resources/Prompts/Sampling, Web UI MCP 管理パネル等）は**未実装の任意拡張候補（Target Architecture）**として明確に区別しています。全体の確定仕様は [docs/architect.md](./architect.md) および [docs/ref_kernel.md](./ref_kernel.md) も併せて参照してください。

---

## 1. 基本思想と 1-exe Framekernel 原則

### 1.1 Ring 0 と Ring 1 の責務分離

L4 マイクロカーネルの最小性原則と Framekernel（単一アドレス空間内での言語・型・パッケージ境界による特権分離）の考え方に基づき、FM Agent OS では「機構」と「機能」を次のとおり分離します。

> **Ring 0 は機構（Mechanism）を提供し、Ring 1 は機能・業務方針（Policy & Service）を提供する。Ring 1 のサービスやコマンドの増減によって、Ring 0 の実装およびコアシステムコール体系が変化してはならない。**

| レイヤー | 責務 | 該当コンポーネント例 |
| :--- | :--- | :--- |
| **Ring 0 (Kernel / TCB)** | プロセス管理、単一システムコール検問（`SyscallGate`）、`svc:*` スコープ分離 Capability、Quota 会計、承認ゲート、VFS 境界、出力上限・秘密マスク、構造化監査 | `packages/agent_kernel` |
| **Drivers & Core Runtime** | OS / VCS (`jj`) / LLM / Web / MCP ドライバ、基本 ReAct ループ、3 セグメントコンテキスト合成・ページング、Ring 1 ホスト契約 | `packages/agent_drivers`, `packages/agent_runtime` |
| **Ring 1 (System Services)** | 特定ドメインの状態管理・業務ルール・ワークフロー制御・協調基盤・観測・自律成長・マルチペルソナ合議・外部 MCP ブローカ（着脱可能なシステムサービス群） | `packages/agent_kanban`, `packages/agent_shared_board`, `packages/agent_observer`, `packages/agent_growth`, `packages/agent_conference`, `packages/agent_mcp_hub` |
| **Ring 2 / Ring 3 (Agents)** | 与えられた権限と公開ツールの範囲内で行う計画・探索・編集・サービス呼び出し（非信頼 LLM プロセス） | `LeadAgent` (Ring 2), `WorkspaceWorker` / `Explorer` / `WebResearcher` (Ring 3) |

### 1.2 単一実行ファイル（1-exe）内部区切り方針

FM Agent OS の Ring 1 サービスは、別 `.exe`（外部 OS プロセス）へ分割するのではなく、**内部的に厳格に区切った上で単一の `build/agent_os_daemon.exe`（および CLI / Workbench の計 3 `.exe`）へ AOT コンパイルする構成** を採ります。

- **脅威モデルとの整合**: 防波堤が守る対象は「勘違い・暴走する Ring 2/3 の LLM」および「外部コマンド（Win32 Job Object 隔離）」です。ホストがコンパイル時に信頼して組み込む Ring 1 コードを同一プロセスに置くことで、Windows 上での単一バイナリ配布性、ゾンビデーモン防止、および `JjRepositoryLockRegistry` / `ProviderExecutionQueue` の安全なインプロセス共有を維持します。
- **将来の分離余地の保持**: 同一プロセス内であっても、**① パッケージ DAG による直接参照の禁止** と **② JSON 互換データのみによる境界通信（クロージャや内部参照の受け渡し禁止）** を徹底することで、将来特定サービスを Dart `Isolate` や外部プロセスへ移す余地を構造的に保持します。

### 1.3 機能の配置判断基準

新しい機能を追加する際は、以下の順序で配置先を決定します。

| 判定基準 | 配置先 | 具体例 |
| :--- | :--- | :--- |
| プロセス安全境界・権限・承認・クオータ・監査の **強制機構** か？ | **Ring 0 (`agent_kernel`)** | `SyscallGate`, `CapabilityTable`, `ServiceCommandResolver` |
| OS・ファイル・`jj`・LLM・HTTP・MCP の **低レベル I/O プリミティブ** か？ | **Driver (`agent_drivers`)** | `HostFsDriver`, `JjDriver`, 7 LLM ドライバ |
| あらゆるエージェントの実行に必須の **基本ランタイム制御** か？ | **Core Runtime (`agent_runtime`)** | `ProcessRunner`, `SessionContextCompiler`, `ActorSessionManager` |
| 特定分野の状態管理・業務進行ルール・着脱可能な補助／観測／学習／合議／外部ツール連携機能か？ | **Ring 1 Service (`packages/agent_*`)** | `kanban`, `shared_board`, `observer`, `growth`, `conference`, `mcp_hub` |
| 既存ツールの組み合わせ手順・開発規約・プロンプト上の行動指針か？ | **Skill (`.agent_os/skills/`)** | `ao-dev-kanban`, `ao-dev-plan`, `ao-dev-reviewer` |

---

## 2. パッケージ依存構造と境界ガードレール

1-exe 構成において内部境界が浸食されるのを防ぐため、Dart Pub Workspaces のパッケージ依存グラフ（DAG）をコンパイル時の防波堤として使用します。

```mermaid
graph TD
    subgraph Core["Core 5 パッケージ（Ring 1 依存ゼロ）"]
        wire["agent_wire<br/>(共通 Wire・通信基盤)"]
        kernel["agent_kernel<br/>(Ring 0 TCB・ServiceCommandResolver IF)"]
        domain["agent_domain<br/>(純粋コアドメイン)"]
        drivers["agent_drivers<br/>(OS / VCS / LLM / Web / MCP ドライバ)"]
        runtime["agent_runtime<br/>(基本ランタイム・SystemService 契約・Registry・EventBus)"]
    end

    subgraph Ring1["Ring 1 System Services（横の相互 import ゼロ・E3-6 強制）"]
        kanban["agent_kanban<br/>(カンバン・積層タスク / 重量)"]
        sboard["agent_shared_board<br/>(共有ボード / 軽量)"]
        observer["agent_observer<br/>(観測・集計 / hidden・ツール 0 件)"]
        growth["agent_growth<br/>(自律成長・内省 / hidden・ツール 0 件)"]
        conference["agent_conference<br/>(マルチペルソナ合議・3 プロトコル / discoverable 1 件)"]
        mcp_hub["agent_mcp_hub<br/>(オンデマンド MCP ブローカ・検疫 / discoverable 4 件)"]
    end

    subgraph Root["Composition Root（1-exe 組み立て点）"]
        acp["agent_acp<br/>(agent_os_daemon.exe / acp_cli_client.exe)"]
    end

    workbench["agent_workbench<br/>(Pure-Wire Web ワークベンチ)"]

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
    conference --> runtime
    mcp_hub --> runtime

    acp --> runtime
    acp --> kanban
    acp --> sboard
    acp --> observer
    acp --> growth
    acp --> conference
    acp --> mcp_hub
    workbench --> wire
```

### 構造上の必須ルール（`mise run check` 自動検査対象）

1. **コアから Ring 1 への逆依存禁止**: コア 5 パッケージ（`agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`）は、いかなる Ring 1 サービスパッケージも import してはなりません（`E3-6`）。
2. **Ring 1 サービス間の相互依存禁止**: ある Ring 1 サービスが別の Ring 1 サービスを直接 import することを禁止します（`E3-6` Check 4 で `agent_kanban` ⇄ `agent_shared_board` ⇄ `agent_observer` ⇄ `agent_growth` ⇄ `agent_conference` ⇄ `agent_mcp_hub` 全 6 サービス間・全 30 順序対の `pubspec.yaml` 依存・`lib/` 配下 `package:` import **0 件**を自動検証済み）。サービス間の連携は後述する Plane 3（`SystemEventBus`）を介して疎結合に行います。
3. **Pure-Wire クライアント境界の維持**: `agent_workbench` は `agent_wire` のみに依存し、Ring 1 サービスパッケージへ直接依存しません（`E3-4`）。
4. **単一 Composition Root**: どの Ring 1 サービスをバイナリに組み込み、起動時にマウントするかは `agent_acp`（`AcpServer`）のみが決定します。

---

## 3. 4 プレーン通信アーキテクチャ

1-exe 内でエージェント・外部 UI・複数サービスが安全に協調できるよう、通信経路を以下の **4 つのプレーン** に分離します。

```text
  [Plane 2: External Client RPC]
  CLI / Workbench / Zed ──(_fm_agent_os/*)──▶ AcpRpcRouter ──────▶ Ring 1 Service
                                                                       ▲   │
  [Plane 1: Agent Service Call]                                        │   │ [Plane 3: In-Process Event]
  Ring 2/3 Agent ──(sys_service_*)──────────▶ Ring 0 SyscallGate ──────┘   ▼
                                                                    SystemEventBus
                                                                       │   │
  [Plane 4: Host Lifecycle & Jobs]                                     ▼   ▼
  AcpServer / Runtime ──(onMount/session/switch/dispose)─────────▶ Ring 1 Services
```

| プレーン | 経路 | 用途・設計規約 |
| :--- | :--- | :--- |
| **Plane 1: Agent IPC (`Service Call`)** | Ring 2/3 → `SyscallGate` → Ring 1 | **LLM からの要求・応答**。非信頼入力として扱い、必ず Ring 0 `SyscallGate` で宛先解決・`svc:<id>` 権限・Quota・Hook・承認・出力上限・秘密マスク・監査を通過させる。ペイロードは JSON 互換値のみ。 |
| **Plane 2: External RPC** | CLI / Workbench / Zed → `AcpRpcRouter` → Ring 1 | **人間・外部クライアント向けの管理／UI 操作**。LLM のターン Quota を消費しない。新規サービスは `_fm_agent_os/<serviceId>/*` 名前空間を使用する（既存の `board_*` / `stack_*` 等はワイヤ互換を維持）。 |
| **Plane 3: Service Event (`SystemEventBus`)** | Ring 0（`EventBusAuditLogSink`） / Runtime・ACP / Ring 1 → 購読サービス | **発生した事実の一方向通知（Pub/Sub・Step 3〜2-3 実装済み）**。`ScopedEventBus` で `<serviceId>.*` 所有権を強制し（`kernel.*` はコア専用）、`kernel.syscall.audited` / `kernel.llm.io`（Hook V2 介入時は秘密マスク済みの `hookInterventions` を透過配信、0 件時はキー省略で後方互換維持） / `kernel.turn.completed` / `kernel.bot_home.attached` / `kernel.session.{prompt_started,turn_settled,evicted,rollback_completed,persona_bootstrapped}` / `kanban.*`（`kanban.learning_confirmed` 含む） / `shared_board.*` / `conference.round.{started,completed}` / `mcp_hub.{server.connected,server.disconnected,server.error,tools_refreshed}` トピックを JSON 互換ペイロード（ディープコピー）・同期 FIFO 順で配信する。購読者ごとの例外は隔離して `stderr` へ記録する。 |
| **Plane 4: Lifecycle & Signal / Job** | Host → Ring 1 | 起動時 `onMount`、セッションへの権限・VFS ACL 寄与、`workspace_switch` 事前検査（`hasActiveBotHomeJobs` 等）、ペルソナ削除ガード、終了時の逆順 `dispose()`、および汎用永続バックグラウンドジョブ実行基盤（`BackgroundJobEngine` / `BackgroundJobPort` / `ScopedBackgroundJobPort`、`BackgroundJobStore` `schemaVersion: 2` + `schemaVersion: 1` ロスレス互換・Step 4 実装済み）。 |

---

## 4. Service Manifest と Host 契約

### 4.1 単一ソース宣言（`ServiceManifest` / `ServiceCommandSpec`）

コマンドを 1 つ追加するためにカタログ・権限判定・スキーマ・ACP 表示・プロンプトを別々に編集する二重管理を排し、各 Ring 1 サービスは自身の仕様を **単一の `ServiceManifest`** として宣言します（**Step 1 実装済み**）。

| 階層 | 主な宣言項目 |
| :--- | :--- |
| **`ServiceManifest`**（サービス単位） | `serviceId`（`^[a-z][a-z0-9_]{1,31}$`）、`version`、`description`（概要）、`whenToUse`（利用場面）、`commands`、排他所有プレフィックス（`ownedSessionKeyPrefixes`, `ownedWorkspacePrefixes`）、Bot ホーム VFS 保護パス（`botHomeReadOnlySubpaths`, `botHomeWritableExceptions`） |
| **`ServiceCommandSpec`**（コマンド単位） | `name`（サービス内一意）、`description`、`inputSchema`、`example`、`effect`（`read` / `write` / `admin`）、`requiredRight`（`CapRight`）、`exposureTier`（`direct` / `discoverable` / `hidden`）、公開条件（Ring 3 / 相談 / グループチャット / Bot Mode 制約）、`opensPassGateOnMutation`、`applyIoCap` / `cappedTextFields`、`legacyAliases`、検証・承認プレビュー・ACP 表示記述子、`handler` |

- **Capability スコープの自動導出**: サービスの権限スコープは `serviceId` から機械的に **`svc:<serviceId>`**（例: `svc:kanban`, `svc:shared_board`, `svc:conference`, `svc:mcp_hub`）と決定されます。`'svc:*'` スコープは通常の `/workspace` アンビエント権限から完全に分離されており、明示的に付与されたセッションでのみ有効です。
- **起動時 Fail-Fast 衝突検査**: `serviceId`、同一サービス内の `command`、公開ツール名、`legacyAliases`、RPC メソッド名、排他所有プレフィックスの重複はすべてデーモン起動時に検出し、暗黙の先勝ち上書き（シャドーイング）を許さず即座にエラーとします。コア予約セッションプレフィックスは 1:1 保護向けに `{'chat:direct:', 'chat:main', 'consult:', 'default'}` へ精緻化されており、`conference` が `{'chat:group', 'conference:'}` を衝突なく排他所有できます。
- **決定論的合成**: 複数サービスがセッションに寄与する VFS サブパス・プロンプトヒント・ツール定義・Hook は `serviceId` 昇順（ツールスキーマは最終辞書順）で合成し、マウント順に依存しない Prefix KV キャッシュ安定性と決定論的実行順を保証します。

### 4.1.1 Ring 1 サービス Hook V2 寄与合成と `deriveChildSession` 継承マトリクス（Step 2-3 実装済み）

Ring 1 サービスがコマンドを公開せずに（Segment 0 増分 `0 tok` で）システムコール・トランザクション・LLM 推論へ安全に介入できるよう、`agent_runtime` に以下の寄与・合成・継承契約を実装しています（既存 6 本番サービスは新フィールド未指定＝既定 `const []` で 100% ソース互換）。

- **`ServiceSessionContribution` 3 種 Hook 寄与口**: `extraSyscallHooks`（`List<SyscallHook>`）、`extraTxHooks`（`List<TxHook>`）、`extraLlmHooks`（`List<LlmHook>`）を追加。
- **`ServiceRegistry.applyContributionsToConfig` の決定論的合成・自動帰属・冪等適用**:
  - マウント順に依存せず `serviceId` 昇順（`_sortedManifestServices`）で走査し、`appliedServiceIds` による冪等スキップで重複登録を防止。
  - 各寄与 Hook は既存の偽装ラッパーを `unwrapAttributed*Hook` で除去したうえで所有 `serviceId` の `ServiceAttributed{Syscall,Tx,Llm}Hook` で強制ラップし、監査ログおよび `EventBusAuditLogSink`（`hookInterventions`）の帰属改ざんを防止。
- **`KernelBootstrapConfig` 分離と `KernelBootstrap.create` 実行順・`onHookError` 配線**:
  - セッション固有 Hook（`hooks` / `txHooks` / `llmHooks`）とサービス寄与 Hook（`serviceSyscallHooks` / `serviceTxHooks` / `serviceLlmHooks`）を分離保持し、`KernelBootstrap.create` で「コア Hook → セッション固有 Hook → サービス寄与 Hook（`serviceId` 昇順）」の決定論的順序で合成する。
  - `SyscallGate` および `buildLlmChatSyscallDefinition` の双方へ秘密マスク済み `stderr` 出力を行う `onHookError` を配線し、`stdout` の NDJSON 純粋性を維持する。
- **`KernelBootstrapConfig.deriveChildSession` の継承マトリクス**:
  - セッション固有 Hook（`hooks` / `txHooks` / `llmHooks`）は全 4 種 `DerivedSessionKind` でリセット（明示引数のみ採用）。
  - サービス寄与 Hook（`serviceSyscallHooks` / `serviceTxHooks` / `serviceLlmHooks`）は `inheritsServiceContributions` と同期し、**`autonomousTaskExecution` / `rehydratedActor` では継承**、**`personaConsult` / `retrospective` では隔離（空 `const []`）** する。

### 4.2 役割別 Host ファサード（`SystemServiceHost` の最小権限化・Step 2〜4 実装済み）

すべての Ring 1 サービスにランタイム内部の全オブジェクトを渡すのではなく、サービスの性質に応じて必要なホスト機能だけを参照できる **4 つの狭小ファサード＋`ServiceHostContext`** に分割しました（`SystemServiceHost` はこれら 4 ファサードを `implements` する後方互換構成）。

- **`ServiceHostCore`（6 メンバー）**: `clock`, `isDisposed`, `activeWorkspaceCwd`, `activeAgentHomeDir`, `sendNotification`, `eventBus`（`SystemEventPort` — `ScopedEventBus` 注入）（全サービス必須）
- **`ServiceHostWorkspace`（5 メンバー）**: `repoLockRegistry`, `jjExecutable`, `knownAgentHomeDirs`, `resolveOptionalAgentHomeDir`, `resolveActiveWorkspaceCwd`（VCS・ファイル連携サービス向け）
- **`ServiceHostRuntime`（15 メンバー）**: `actorManager`, `backgroundJobs`（`BackgroundJobPort` — `ScopedBackgroundJobPort` 注入）, `providerQueue`, `modelCatalogService`, `personaInspectionService`, `processSignalDispatcher`, `bootstrapFactory`, `chatMaxStepsPerTurn`, `autonomousMaxStepsPerTurn`, `requireActiveSession`, `requireOrReloadManagedSession`, `resolvePolicyForScope`, `customizeAuxiliaryBootstrapConfig`, `emitTeamEvent`, `emitChatTaskNotification`（自律実行・オーケストレーション系サービス向け）
- **`ServiceHostExtensions`（3 メンバー）**: `registerPersonaUsageGuard`, `registerTaskBoundRpcDelegate`, `registerGroupChatRpcDelegate`（ホスト拡張フック登録）
- **`ServiceHostContext`**: `{required core, workspace?, runtime?, extensions?}`（`ServiceHostContext.fromHost(host)` 提供）

> **実例（最小権限の適用）**: **`ObserverSystemService`** は **`ServiceHostCore` のみ**を `mountWith(core:)` で受領し、軽量な `SharedBoardSystemService` および **`McpHubSystemService`** は **`ServiceHostCore` + `ServiceHostWorkspace` のみ**を `mountWith(...)` で受領して `ServiceHostRuntime` / `ServiceHostExtensions` を一切参照しません。**`GrowthSystemService`** は **`ServiceHostCore` + `ServiceHostWorkspace` + `ServiceHostRuntime`** を `mountWith(...)` で受領し、`ServiceHostExtensions` を参照しません。重量な `KanbanSystemService` と **`ConferenceSystemService`** は 4 ファサードすべてを利用します（`ConferenceSystemService` は `GroupChatRpcDelegate` と `PersonaUsageGuard` を登録し、`hasActiveBotHomeJobs` で `workspace_switch` デタッチ保護へ統合されます）。

---

## 5. Ring 0 汎用 Service Call とセキュリティ不変条件

### 5.1 固定する 3 種類のコアシステムコール

Ring 1 サービス向けの汎用システムコールは以下の **3 種類のみ** を Ring 0 / コア側に固定します。これにより、Ring 1 サービスやコマンドが今後どれだけ増えてもコアのシステムコール体系（**現在 43 種**、`kAcpSyscallCatalog` 42 記述子）は変化しません（**Step 1〜2-2 実装済み**）。

| システムコール | 役割 |
| :--- | :--- |
| **`sys_service_list()`** | 呼び出し元プロセス（PCB / CSpace / セッション種別）から利用可能なサービス一覧（`id`, `description`, `whenToUse`）を返す。 |
| **`sys_service_describe(service, command?)`** | `command` 省略時は対象サービスの利用可能コマンド一覧と概要・`effect` を返し、`command` 指定時は `inputSchema`・`example`・副作用を含む詳細仕様を返す。業務ハンドラは起動しない。 |
| **`sys_service_call(service, command, args)`** | 指定された `(service, command)` を解決し、Ring 0 `SyscallGate` の Stage 1〜8 監視下で実行して結果を返す。 |

### 5.2 Ring 0 `SyscallGate` が強制する 5 つの不変条件

`agent_kernel` には個別サービスを知らない最小解決インターフェース（`ServiceCommandResolver`）のみを置き、汎用 IPC 経由であっても既存の個別 syscall と同等の防波堤強度を維持します。

1. **権限検査前の宛先確定と `'svc:<serviceId>'` 強制**:
   - Stage 1 で `(service, command)` から実行定義を確定し、未マウント・非公開コマンドはハンドラに一切到達させません（エラーメッセージにも非公開コマンド候補を漏らしません）。
   - 要求スコープは Ring 0 が `'svc:$serviceId'` を強制適用し、各コマンド固有の `requiredRight`（`read` / `writeCow` 等）を Stage 2 で厳密に照合します。
2. **Stage 3 Hook の Target Lock（宛先改ざん禁止）**:
   - `beforeSyscall` Hook（`HookModifyArgs`）が変更できるのはコマンド内側の `args` のみに限定します。`service` や `command` の書き換えは `EPERM: HOOK_TARGET_MUTATION_FORBIDDEN` で拒否し、引数変更後は同一コマンド定義で Stage 1/2 再検証を行います。
3. **承認署名のサービス名前空間隔離**:
   - `ApprovalGate` の `allow_always` 署名は Ring 0 が自動的に `'svc:$serviceId:$command:<sig>'` へ名前空間付けし、別サービスや別コマンドへの承認流用を防止します。
4. **`sys_request_approval` との完全一貫性**:
   - 明示的事前承認（ワンタイム `ApprovalGrant` チケット）でも同じ宛先解決・正規化を通し、本実行と同一の `(pid, 'sys_service_call', canonicalArgsJson)` で照合します。
5. **構造化監査ログ（`syscalls.jsonl`）へのサービス帰属記録**:
   - `SyscallAuditRecord` に `serviceId`・`serviceCommand`（および別名経由時の `invokedViaAlias`）を記録し、どのサービスのどの操作が許可／拒否されたかを文字列パースなしで追跡可能にします。

---

## 6. LLM に対するツール公開戦略と KV キャッシュ保護

FM Agent OS はクラウド大規模モデルだけでなく、`local-ollama/gemma4:12b` や `qwen3.8:27b` などのローカル／中規模 LLM も主要ターゲットとしています。また、Segment 0（不変 Prefix）の単調維持による **KV Prefix キャッシュヒット率最大化** を重視しています。

そのため、「Ring 0 のシステムコール数を絞ること」と「LLM に見せる Tool Schema を最適化すること」を分離し、`/skills` と同様の **3 段階 Exposure Tier** を併用します。

### 6.1 3 段階の Exposure Tier

| Tier | Segment 0 への公開形態 | 呼び出し経路 | 主な対象 |
| :--- | :--- | :--- | :--- |
| **`direct`**（昇格フラットツール） | Manifest から `<serviceId>_<command>`（例: `kanban_board_get`）の型付きフラット Tool Schema を生成して Segment 0 に常設 | LLM はフラット引数で直接呼出 → `ProcessRunner` 直前の `ToolCallNormalizer` が `sys_service_call` へ自動変換 | 利用頻度が高く、ネスト JSON での引数ミスを避けたい主要操作 |
| **`discoverable`**（探索・汎用呼出） | 個別 Tool Schema は展開せず、Segment 0 のシステム指示に **1 行のサービス索引** のみ記載 | 必要時に `sys_service_describe` で仕様を確認し、`sys_service_call` で実行 | 低頻度操作・管理操作・将来追加される多数の拡張コマンド |
| **`hidden`**（LLM 非公開） | Segment 0 に一切公開しない | 外部 RPC（Plane 2）や `SystemEventBus` 購読（Plane 3）、汎用 Job Port（Plane 4）のみで動作 | `observer`, `growth` 等の監視・自律成長サービス、UI 専用操作 |

### 6.2 変換フローと KV キャッシュ・グループチャット規約

```text
  kanban_board_get(cardId: "card_01")        [direct 昇格ツール]
  sys_board_get(cardId: "card_01")           [legacyAliases 互換名]
  sys_service_call(service: "kanban",        [汎用呼び出し]
    command: "board_get", args: {...})
                  │
                  ▼  ToolCallNormalizer（Gate 進入前に 1 回だけ正規化）
  SyscallRequest("sys_service_call", {service: "kanban", command: "board_get", args: ...})
                  │
                  ▼
        Ring 0 SyscallGate（Stage 1〜8 単一通過・Quota 二重消費なし）
                  │
                  ▼
        Ring 1 Kanban Service
```

- **Segment 0 不変の鉄則**: `sys_service_list` / `sys_service_describe` の結果は常に **Segment 2（ツール実行結果）** として返却し、セッション実行中に Segment 0 のツール定義配列を動的に書き換えることはしません。これにより Prefix KV キャッシュの破壊を完全に防ぎます。
- **新旧名の二重公開禁止**: `legacyAliases`（旧 `sys_board_*` 等）は過去の会話スナップショットや移行期スキルの互換受理専用とし、Segment 0 には正規名のみを公開します。
- **グループチャット `[PASS]` 抑制との連携**: `LeadingPassStreamGate` は `(toolName, args)` から対象コマンドの `opensPassGateOnMutation` 属性を参照します。これにより、`sys_service_call` 経由であっても参照系（`board_get` 等）では先頭 `[PASS]` のストリーム抑制を維持し、更新系（`board_update` 等）でのみ即座に抑制を解除します。
- **ACP 表示の統一**: `AcpEventMapper` は `(serviceId, command)` 単位で表示記述子を解決するため、3 経路のどれで呼ばれても CLI・Web ワークベンチ・Zed 上で同一のツールタイトル・整形結果が表示されます。

---

## 7. 運用・永続化・診断・障害隔離

### 7.1 1-exe の起動プロファイルとサービス選択

単一の `agent_os_daemon.exe` に標準 Ring 1 サービス群を同梱し、起動時のオプションで構成を選択します。

- **現行（Step 2〜Step 2-2 実装済み）**: 既定で `--profile full`（`kanban` + `shared_board` + `observer` + `growth` + `conference` + `mcp_hub`）をマウントします。`ServiceProfileResolver`（`agent_acp` から export）により、以下のフラグを `agent_os_daemon`・`acp_cli_client`（`context inspect` 含む）・`acp_kanban_app`（Pure-Wire 転送）の 3 バイナリすべてで共通利用できます：
  - `--profile <full|coding|core>`（既定: `full`）:
    - `full`: `{'kanban', 'shared_board', 'observer', 'growth', 'conference', 'mcp_hub'}`（全 6 サービス・自律成長＋マルチペルソナ合議＋オンデマンド MCP ブローカフル機能）
    - `coding`: `{'kanban', 'shared_board', 'observer', 'mcp_hub'}`（4 サービス: 協調ボード＋観測＋外部 MCP 連携あり・`growth` / `conference` 非マウント・裏側 LLM 内省ゼロ）
    - `core`: `{}`（Ring 1 サービス 0 件・コア 43 syscall のみ）
  - `--enable-service <id>` / `--disable-service <id>`（複数指定可、`splitCommas: false`、左から右への**後勝ち**増減。既知 ID 6 種: `kanban`, `shared_board`, `observer`, `growth`, `conference`, `mcp_hub`）
  - `--no-kanban`（`--disable-service kanban` の後方互換エイリアス）
  - 未知のプロファイル名・サービス ID・欠落値は起動せず **`exitCode = 64`** で即終了します。
  - **解決優先順位**: プログラム明示指定（`AcpServerConfig.services != null`）＞ CLI `--profile`＋増減（`enabledServiceIds`、＋ `enableKanban: false` による `'kanban'` 除外）＞ デフォルト互換（6 ビルトイン＋`extraServices`）。
- 非マウント時はコア **43 syscall** のみ公開され、非マウント側サービスの RPC は `-32601`、ツール／`sys_service_call` はハンドラ未到達で Fail-Closed 拒否されます（`--profile coding` / `--profile core` / `--disable-service growth` 時も成長 5 RPC は `-32601` で Fail-Closed かつ裏側 LLM 推論・`ws-retro-*` 作成・テレメトリ書込は 0 回、`--disable-service observer` 時も `_fm_agent_os/observer/{summary,reset}` は `-32601` で Fail-Closed、`--disable-service conference` / `--profile coding` / `--profile core` 時は `_fm_agent_os/group_chat_{send,cancel}` が `-32601`・コア共有 `chat_history` / `chat_new_session` の `mode: 'group'` が `-32602 (EINVAL: CONFERENCE_SERVICE_NOT_MOUNTED)` で Fail-Closed となる一方、1:1 `mode: 'single'` は 100% 正常動作し、`--disable-service mcp_hub` / `--profile core` 時は `_fm_agent_os/mcp_hub/{status,servers,reload,disconnect}` 4 RPC が `-32601`・`initialize` `mcpCapabilities` 非宣伝・旧 `sys_mcp_list_tools` / `sys_mcp_call` も未知 syscall として Fail-Closed 拒否されます）。

### 7.2 永続データ配置と VFS 保護規約

複数サービスがファイルシステム上で衝突したり、LLM が `sys_write_file` でサービス管理ファイルを直接改ざんしたりするのを防ぐため、以下の配置ルールを適用します。

- **既存互換パス（維持）**:
  - `kanban`: `<target_repo>/.agent_os/kanban/cards/`（モード A）、`<bot_home>/board/`（モード B/C：`card.md` は VFS Read-Only、`artifacts/` のみ書込例外許可）
  - `shared_board`: `<bot_home>/shared_boards/<boardId>.md`（VFS Read-Only 保護）
- **新規サービスの標準パス**:
  - リポジトリ単位状態・設定: `<target_repo>/.agent_os/services/<serviceId>/`（VCS 非追跡。`mcp_hub` 実例: `.agent_os/services/mcp_hub/servers.json`）
  - Bot ホーム VCS 追跡データ・設定: `<bot_home>/services/<serviceId>/`（必ず `ServiceManifest.botHomeReadOnlySubpaths` に登録して直接ファイル書込から保護する。`mcp_hub` 実例: `<bot_home>/services/mcp_hub/servers.json`、`botHomeReadOnlySubpaths: ['services/mcp_hub']`）
  - Bot ホーム一時・統計データ: `<bot_home>/.agent_os/services/<serviceId>/`（VCS 非追跡）

### 7.3 可観測性と 1-exe 内の障害隔離

- **オフライン・オンライン診断（Step 1〜Step 2-2 実装済み）**:
  - `acp_cli_client context inspect` および `_fm_agent_os/status` にて、マウント済みサービス一覧（`id`, `version`, Tier 別コマンド数 `direct` / `discoverable` / `hidden`, `grantedScopes`, `grantedRights`, `directTools`, `discoverableCommands`）に加え、**Segment 0 推定トークン消費量**（`estimatedToolSchemaTokens`, `estimatedServiceIndexTokens`, `estimatedSegment0Tokens`）を `mountedServices` として確認できます（`TokenEstimator` の `ceil(utf8Bytes / 3.0) + 4` を再利用）。`observer` および `growth` はいずれも LLM 公開コマンド 0 件のためトークン増分は **`0`**、`conference` は `discoverable` 1 件（`conference_convene`）のみのため **`estimatedToolSchemaTokens: 0`・`estimatedServiceIndexTokens: 129`**（`coding` 構成では非マウントのため増分 **`0`**）、**`mcp_hub`** は `discoverable` 4 件（`list_servers` / `search_tools` / `describe_tool` / `call_tool`、`direct: 0`）のみのため **`estimatedToolSchemaTokens: 0`・`estimatedServiceIndexTokens: 71`**（外部 MCP サーバーに何十ものツールが登録されていても Segment 0 へのツールスキーマ展開は **0 トークン**）です。
  - `_fm_agent_os/status` は各サービスが返す `serviceStatus` 名前空間をディープマージして返却し、`observer` / `growth` / `mcp_hub` マウント時はそれぞれ `serviceStatus.observer` / `serviceStatus.growth` / `serviceStatus.mcp_hub` にコンパクト集計を含めます。さらにデーモン全体スナップショットでは `backgroundJobs`（`pending`, `running`, `conflictPending`）を返却します。
  - ゼロ HTTP `context inspect`（クリーン `PATH` 実測）において、`--profile full`（6 サービス）では `conference` が `estimatedToolSchemaTokens: 0`・`estimatedServiceIndexTokens: 129`、`mcp_hub` が `estimatedToolSchemaTokens: 0`・`estimatedServiceIndexTokens: 71` として報告され、`--profile coding`（4 サービス：`kanban`, `shared_board`, `observer`, `mcp_hub`）では `conference` / `growth` 非マウント・`mcp_hub` 搭載、`--profile core`（0 サービス）では `Mounted Services: none` であることを確認済みです。
- **障害隔離の 4 原則**:
  1. **起動時**: ID・コマンド名・RPC・排他プレフィックスの衝突や不正なサービス指定は **Fail-Fast** で起動拒否する。
  2. **コマンド実行時**: サービスハンドラ内の未捕捉例外は `SyscallGate` Stage 5 が捕捉・秘密マスク・監査記録して `EIO` エラー結果へ変換し、デーモンプロセス自体はクラッシュさせない。
  3. **イベント配信時**: `SystemEventBus` 購読者の例外は購読者単位で隔離して `stderr` へ記録し、イベント発行元の処理を阻害しない。
  4. **シャットダウン時**: マウントと逆順で `dispose()` を非同期実行し、一部サービスの解放失敗時も残りのサービス解放と監査ログのフラッシュを完遂する。

---

## 8. Ring 1 サービスカタログ（現行および移行・拡張候補）

| サービス ID | パッケージ | 主な責務 | 主な公開形態 | 状態 |
| :--- | :--- | :--- | :--- | :--- |
| **`kanban`** | `packages/agent_kanban` | 6 カラムカンバン、職務分掌レビュー、`BoardMainlineIntegrator` 本流自動統合、Plan Squash、`StackedTaskManager` | 6 `direct` (`kanban_*`) + 1 `discoverable` (`board_reorder`) + 7 `legacyAliases` + RPC (`board_*`, `stack_*`) | **Step 1 移行完了（実装済み）** |
| **`shared_board`** | `packages/agent_shared_board` | マルチペルソナ共有 Markdown ボードの直列化読み書き・更新通知（`Core` + `Workspace` 最小権限） | 3 `direct` (`shared_board_*`) + 3 `legacyAliases` (`sys_shared_board_*`) + 5 RPC (`shared_board_*`) + `shared_board_event` | **Step 2 移行完了（実装済み）** |
| **`observer`** | `packages/agent_observer` | セッション・ペルソナ・サービス別のトークン／KV キャッシュ／エラー率／反復呼び出し兆候／`kanban.*`・`shared_board.*` 件数のリアルタイム集計（`ServiceHostCore` 最小権限） | `hidden`（LLM ツール 0 件・Segment 0 増分 0）+ `SystemEventBus` 購読 + 2 RPC (`_fm_agent_os/observer/{summary,reset}`) + `serviceStatus.observer` + CLI `/observer` | **Step 3 実装完了（実装済み）** |
| **`growth`** | `packages/agent_growth` | 軌跡蒸留、隔離 `ws-retro-*` 事後内省、スキルテレメトリ・成熟度昇格、`growth_revert`、共有スキル昇格（`ServiceHostCore` + `Workspace` + `Runtime`、`Extensions` 非参照） | `hidden`（LLM ツール 0 件・Segment 0 増分 0）+ `SystemEventBus` 購読（6 トピック）+ 汎用 `BackgroundJobPort` + 5 RPC（`reflect`, `growth_status`, `growth_timeline`, `growth_revert`, `skill_promote_shared`）+ `_fm_agent_os/growth_event` + `serviceStatus.growth` | **Step 4 実装完了（実装済み）** |
| **`conference`** | `packages/agent_conference` | マルチペルソナ Read-Only 合議（`brainstorm` / `delphi` / `debate` 3 プロトコル）、`{'chat:group', 'conference:'}` セッション所有、エージェント起点隔離小会議 `conference_convene`（3 層再帰遮断・ミニ予算・非デッドロック）、`GroupChatRpcDelegate`・`PersonaUsageGuard`・`hasActiveBotHomeJobs`（全 4 ファサード利用） | 1 `discoverable` (`conference_convene`、`CapRight.read` / `'svc:conference'`、Segment 0 索引 129 tok・ツールスキーマ 0 tok) + 2 RPC (`_fm_agent_os/group_chat_{send,cancel}`) + `_fm_agent_os/chat_event`（`protocol` 併記）+ `conference.round.{started,completed}` EventBus | **Step 2-1 移行・実装完了（実装済み）** |
| **`mcp_hub`** | `packages/agent_mcp_hub` | オンデマンド外部 MCP ブローカ（`stdio` ＋ `Streamable HTTP`［4 層 SSRF 防御・JSON/SSE・`MCP-Protocol-Version`/`Mcp-Session-Id`・`HTTP DELETE`・`"sse"` 非対応］、Lazy Spawn/Connect・単一接続共有・Clock DI アイドル回収・クラッシュ/`404` 透過復旧・`tools/list_changed`）、宣言的設定ファイル（`.agent_os/services/mcp_hub/servers.json` & Bot Home `services/mcp_hub/servers.json`［VFS Read-Only］＋ `--mcp-server` / `session/new` 統合）、ペルソナ別 ACL・セッション種別遮断、出力検疫（秘密マスク・`IoPayloadCapper` 上限＆スピル・`<untrusted_mcp_output>` 境界タグ＆サニタイズ、`Core` + `Workspace` 最小権限） | 4 `discoverable` (`list_servers`, `search_tools`, `describe_tool`, `call_tool`、`direct: 0`、Segment 0 索引 71 tok・ツールスキーマ 0 tok、承認署名 `'svc:mcp_hub:call_tool:<server>:<tool>'` 隔離) + 4 RPC (`_fm_agent_os/mcp_hub/{status,servers,reload,disconnect}`) + `serviceStatus.mcp_hub` + `mcp_hub.*` EventBus + ACP `initialize` `mcpCapabilities: {"http": true, "sse": false}` + CLI `/mcp` | **Step 2-2 移行・実装完了（実装済み）** |
| **`Kernel & Runtime Hook V2 基盤`** | `packages/agent_kernel` / `agent_drivers` / `agent_runtime` | Ring 0 `HookAfterEnrichError`・Stage 1 `EINVAL` Stage 6 通知境界・フェーズ別ハイブリッド例外隔離・`ServiceAttributed*Hook`・`HookInterventionRecord`、Drivers `LlmHook` クオータ計上＆`llm_io.jsonl` 絶対保証・Tail Note 保護、Runtime `ServiceSessionContribution` 3 種 Hook 寄与・`ServiceRegistry` `serviceId` 昇順自動帰属ラップ＆冪等合成・`deriveChildSession` 継承マトリクス・`EventBusAuditLogSink` `hookInterventions` 透過配信 | 共通基盤（コマンド 0 件・Segment 0 増分 `0 tok`・コア 43 syscall / 6 本番サービス / 64 RPC 不変） | **Step 2-3 実装完了（実装済み）** |
| **`tool_assist`** | 拡張候補（未実装） | ローカル／中規模 LLM のパッチ不一致・JSON 引数エラーに対する修正ヒント提示（Hook V2 基盤利用） | Gate Hook / Event 連携 | 未実装（次世代候補） |
| **`verification`** | 拡張候補（未実装） | 隔離 `jj workspace` での独立ビルド・テスト・別モデル自動検証（Hook V2 `TxHook` 等利用） | `discoverable` / Gate Hook / Event 連携 | 未実装（次世代候補） |
| **`governor`** | 拡張候補（未実装） | Soft/Hard Cap 予算・ステップ制御および Tail Note 介入（Hook V2 `LlmHook` 利用） | `hidden` / Gate Hook / Event 連携 | 未実装（次世代候補） |

---

## 9. 段階的施工ロードマップ（各 `fm-dev-plan` 1 回単位）

本アーキテクチャは以下のステップに分割し、各ステップごとに `fm-dev-plan` による詳細設計・実装・AOT 検証・本書および `docs/architect.md` の As-Built 更新を行います。各ステップの詳細な In Scope / Out of Scope は [04_ring1_development_steps.md](./plan_20261220_ring1_service_architect/04_ring1_development_steps.md) を参照してください。

1. **Step 1（✅ 実装済み：Ring 1 汎用 IPC 基盤 ＋ `agent_kanban` 完全移行）**:
   - Ring 0 の固定 3 syscall（`sys_service_list` / `sys_service_describe` / `sys_service_call`、コア 48 種固定・`kAcpSyscallCatalog` 47 記述子）＋5 不変条件、`ServiceManifest` / `ServiceRegistry` / `ToolCallNormalizer`、`agent_kanban` 7 操作の Manifest 一本化と正規名 `kanban_*` 切替（`board_reorder` は `discoverable`、旧 `sys_*` 7 種は `legacyAliases` 互換）、モック複数サービスによる共存証明、`mountedServices` 診断、`E3-6` 拡張と JSON ラウンドトリップ検査。
2. **Step 2（✅ 実装済み：`SharedBoard` の Ring 1 分離 ＋ 狭小ファサード ＋ CLI プロファイル運用）**:
   - `packages/agent_shared_board` 分離（9 パッケージ化、**Ring 0 `packages/agent_kernel/` 差分 0 行**、コア固定 **45 syscall** / `kAcpSyscallCatalog` 44）、4 狭小ファサード＋`ServiceHostContext` 分割、`ServiceProfile` / `--profile` / `--enable-service` / `--disable-service` / `--no-kanban` 互換、`context inspect` サービス別推定トークン、`E3-1`（9 pkg）・`E3-6`（全 Ring 1 非依存＋相互 import ゼロ）・`E3-7`（`SharedBoardSystemService` 追加）。
3. **Step 3（✅ 実装済み：`SystemEventBus` 導入 ＋ `Observer` 実装 ＆ LLM 露出計測）**:
   - Plane 3 インプロセス `SystemEventBus` / `ScopedEventBus`（トピック所有権強制・JSON 互換・FIFO・購読者例外隔離 `stderr`）、`EventBusAuditLogSink`（`kernel.syscall.audited` / `kernel.llm.io`）＋ `onTurnCompleted`（`kernel.turn.completed`）、`kanban.*` / `shared_board.*` 配信、10 パッケージ目 `packages/agent_observer`（`ObserverSystemService` `hidden`・ツール 0 件・最小権限 `mountWith(core:)`・RPC `_fm_agent_os/observer/{summary,reset}`・`serviceStatus.observer`・CLI `/observer`・`--disable-service observer` Fail-Closed `-32601`）、`E3-1`（10 pkg）/ `E3-6`（3 Ring 1 相互 import 0）/ `E3-7` 拡張、および `local-ollama/gemma4:12b` 実測に基づく `direct` / `discoverable` 既定 Tier 妥当性確認（[ring1_tool_exposure_benchmarks.md](./cheatsheet/ring1_tool_exposure_benchmarks.md)）。
4. **Step 4（✅ 実装済み：`Growth` の Ring 1 分離 ＋ バックグラウンド Job 汎用化）**:
   - `BackgroundJobStore` の汎用化（`schemaVersion: 2` + 既存 `schemaVersion: 1` ロスレス互換）、`BackgroundJobEngine` / `BackgroundJobPort` / `ScopedBackgroundJobPort`（FIFO 直列化・Clock DI アイドル遅延・復旧フック委譲・未登録ジョブ非破壊保持・`dispose()` `pending` 原子復帰）、`ServiceHostRuntime.backgroundJobs` 置換。
   - コア（`kernel.bot_home.attached` / `kernel.session.{prompt_started,turn_settled,evicted,rollback_completed,persona_bootstrapped}`）と `agent_kanban`（`BoardLearningHooks` → `kanban.learning_confirmed`）の `SystemEventBus`（Plane 3）疎結合化。
   - 11 パッケージ目 `packages/agent_growth`（`GrowthSystemService` `hidden`・LLM 公開コマンド 0 件・`ownedWorkspacePrefixes: {'ws-retro-'}`・5 RPC・`_fm_agent_os/growth_event`・`serviceStatus.growth`）、`_fm_agent_os/skills_list` コア常設分離、確定 3 段階プロファイル（`core = {}`, `coding = {kanban, shared_board, observer}`, `full = {kanban, shared_board, observer, growth}`）、`E3-1`（11 pkg）/ `E3-6`（4 Ring 1 相互 import 0 件）/ `E3-7` 拡張、**Ring 0 差分 0 行・コア 45 syscall 不変・AcpServer フル構成 60 RPC 維持**、全 11 パッケージ 218 テストファイル 1,319 テスト全件合格・3 単体 AOT `.exe` 検証済み。
5. **Step 2-1（✅ 実装済み：`agent_conference` 分離 ＋ 3 議論プロトコル ＋ `conference_convene`）**:
   - コア（`agent_runtime` / `agent_acp`）から `GroupChatOrchestrator` およびグループ進行プロンプトを完全撤去し、予約セッションプレフィックスを `{'chat:direct:', 'chat:main', 'consult:', 'default'}` へ精緻化、`'conference:'` Read-Only 隔離と `sys_ask_persona` グループチャット遮断、`GroupChatRpcDelegate` 共有 RPC 委譲境界、`hasActiveBotHomeJobs` デタッチ保護一本化を確立。
   - 12 パッケージ目 `packages/agent_conference`（`ConferenceSystemService`, `serviceId: 'conference'`, `ownedSessionKeyPrefixes: {'chat:group', 'conference:'}`）を新設し、3 プロトコル（既定 `brainstorm` 100% 後方互換・`delphi` 独立評価→統合・`debate` 賛否議論→裁定）、`discoverable` 1 件 `conference_convene`（`CapRight.read` / `'svc:conference'` / Bot Mode Task Phase Ring 2 専用 / 3 層再帰遮断 / 隔離 `conference:convene:*`・`chat:group` 無汚染・ミニ予算・単一スロット `ProviderExecutionQueue` 非デッドロック）、2 RPC（`_fm_agent_os/group_chat_{send,cancel}`）、`_fm_agent_os/chat_event`（`protocol` 併記）、`conference.round.{started,completed}` EventBus を実装。
   - 確定 3 段階プロファイル（`core = {}`, `coding = {kanban, shared_board, observer}`, `full = {kanban, shared_board, observer, growth, conference}`）、3 バイナリの `--enable/disable-service conference`、CLI `/use group [brainstorm|delphi|debate]` ＆ 非有効時 `@default` フォールバック、Pure-Wire Web Workbench `#group-protocol` `<select>` UI・`web:embed` 同期、`E3-1`/`E3-3`/`E3-4`/`E3-6`（5 Ring 1 相互 import 0 件）/`E3-7` 拡張を完遂（**12 パッケージ 226 テストファイル・Ring 0 差分 0 行・コア固定 45 syscall 不変・AcpServer フル構成 60 RPC 維持**）。
6. **Step 2-2（✅ 実装済み：`agent_mcp_hub` 新設 ＋ `Streamable HTTP` / SSRF ＋ Progressive Disclosure ＋ コア 43 Syscall 純化）**:
   - コア（`agent_drivers` / `agent_runtime` / `agent_acp`）から旧 `McpServerManager` / `sys_mcp_list_tools` / `sys_mcp_call` およびセッション単位 Eager `connectMcpServers` を完全撤去してコア固定 **43 syscall**（`kAcpSyscallCatalog` **42 記述子**）へ純化（**Ring 0 `packages/agent_kernel/` 差分 0 行**維持）。
   - `agent_wire` へ `McpServerSpec.http` / `McpHttpHeader`（`headers` 秘密マスク）および `AcpMethods.mcpHub*` 4 定数を追加し、`agent_drivers` へ 4 層 SSRF 防御（`McpHttpSsrfPolicy`）・WHATWG SSE デコーダ（`McpSseDecoder`）・`StreamableHttpMcpTransport`（JSON/SSE・`MCP-Protocol-Version`/`Mcp-Session-Id`・`404`・`HTTP DELETE`・`"sse"` 非対応）と `StdioMcpClient.http`/`fromSpec` を実装。
   - 13 パッケージ目 `packages/agent_mcp_hub`（`McpHubSystemService`, `serviceId: 'mcp_hub'`, 最小権限 `Core` + `Workspace`, `botHomeReadOnlySubpaths: ['services/mcp_hub']`）を新設し、オンデマンドブローカ（Lazy Spawn/Connect・単一接続共有・Clock DI アイドル回収・クラッシュ/`404` 透過復旧・`tools/list_changed`・`dispose()` 0 残留）、宣言的設定ファイル（`.agent_os/services/mcp_hub/servers.json` & Bot Home `services/mcp_hub/servers.json`）＋ `--mcp-server` / `session/new` 統合、ペルソナ別 ACL・セッション種別遮断、出力検疫（秘密マスク・`IoPayloadCapper`・`<untrusted_mcp_output>` 境界タグ＆サニタイズ）、Progressive Disclosure `discoverable` 4 コマンド（`list_servers`, `search_tools`, `describe_tool`, `call_tool`、`direct: 0`、Segment 0 索引 71 tok、承認署名 `'svc:mcp_hub:call_tool:<server>:<tool>'` 隔離）、4 管理 RPC（`_fm_agent_os/mcp_hub/{status,servers,reload,disconnect}`）、`serviceStatus.mcp_hub`、`mcp_hub.*` EventBus を実装。
   - ACP `initialize` の `agentCapabilities.mcpCapabilities: {"http": true, "sse": false}`（`mcp_hub` マウント時のみ宣伝）、CLI `/mcp [status|servers|reload|disconnect [<server>|all]]`、確定 3 段階プロファイル（`core = {}`, `coding = {kanban, shared_board, observer, mcp_hub}`, `full = {kanban, shared_board, observer, growth, conference, mcp_hub}`）、3 バイナリの `--enable/disable-service mcp_hub`（Pure-Wire `KanbanCliRunner._allowedServiceIds` 6 種化、Web UI MCP 管理パネルは後続移管）、`E3-1`〜`E3-7` 13 パッケージ・6 Ring 1（全 30 順序対相互 import 0 件）拡張を完遂（**13 パッケージ 231 テストファイル・Ring 0 差分 0 行・コア固定 43 syscall・AcpServer フル構成 64 RPC**）。
7. **Step 2-3（✅ 実装済み：`Kernel & Runtime Hook V2 基盤`）**:
   - Ring 0（`agent_kernel`）へ `HookAfterEnrichError`（不変フィールド保護・FIFO `hint` 上限 2,048・非破壊 `details` 16 キー/1,024 文字・`SecretRedactor`）、Stage 1 `EINVAL` 早期失敗の Stage 6 通知境界（Stage 2/3/3.5/4 拒否除外）、フェーズ別ハイブリッド例外隔離（事前 Fail-Closed `EPERM: HOOK_ERROR` / 事後 Fail-Open）、`ServiceAttributed{Syscall,Tx,Llm}Hook`、`HookInterventionRecord`（`SyscallAuditRecord` / `LlmIoAuditRecord` 後方互換 `hookInterventions`・0 件時キー省略）を実装。
   - Drivers（`agent_drivers`）`LlmChatSyscallExecutor` へ `beforeLlmRequest` Fail-Closed / `afterLlmResponse` Fail-Open、`finally` 先頭多層防御による `afterLlmResponse` 例外時の `_recordUsageAndAnchor` クオータ計上＆`llm_io.jsonl` 絶対保証、`LlmHookAppendTailNote` 保護（単一 2,048 / 累積 4,096 / `SecretRedactor` / Segment 0・1 不変）を実装。
   - Core Runtime（`agent_runtime`）へ `ServiceSessionContribution` 3 種 Hook 寄与口、`ServiceRegistry.applyContributionsToConfig` の `serviceId` 昇順・偽装防止アンラップ＆所有 `serviceId` 強制ラップ・`appliedServiceIds` 冪等合成、`KernelBootstrapConfig` のセッション固有／サービス寄与分離と `deriveChildSession` 4 種継承マトリクス（`autonomousTaskExecution` / `rehydratedActor` 継承、`personaConsult` / `retrospective` 隔離）、`KernelBootstrap.create` 決定論的合成＆`onHookError` `stderr` 配線、`EventBusAuditLogSink` `hookInterventions` 透過配信を実装。
   - テスト専用モック Ring 1 サービス 3 種（`mock_governor`, `mock_tool_assist`, `mock_verification`）同時マウント E2E で全契約および Segment 0 増分 `0 tok` を実証（**13 パッケージ 234 テストファイル・1,440 テスト全件合格・コア固定 43 syscall・6 本番 Ring 1 サービス・AcpServer フル構成 64 RPC 維持**）。
8. **後続の次世代候補（未実装：任意の機能拡張サービス）**:
   - Phase C 候補サービス（`tool_assist`, `verification`, `governor`）、MCP Resources/Prompts/Sampling、Web UI MCP 管理パネル等を必要に応じて 1 テーマ 1 プランで追加。

---

## 10. 新規 Ring 1 サービス切り出し／追加の標準手順（プレイブック）

本節は、重量サービス **`agent_kanban`**（Step 1）と軽量サービス **`agent_shared_board`**（Step 2）の 2 つの本番実績に基づく、新規 Ring 1 サービスを切り出し／追加するための標準 7 ステップ手順です。**Ring 0（`packages/agent_kernel/`）を変更せず**にサービスを増設・分離することを基本原則とします。

| ステップ | 作業内容 | 重量実例 (`agent_kanban`) | 軽量実例 (`agent_shared_board`) |
| :---: | :--- | :--- | :--- |
| **1** | **要件・コマンド棚卸し**<br/>Exposure Tier（`direct` / `discoverable` / `hidden`）、`effect` / `requiredRight`、`opensPassGateOnMutation`、`applyIoCap`、`legacyAliases`、RPC／通知、VFS 保護サブパス、必要ファサードを確定する。 | 6 `direct` (`kanban_*`) + 1 `discoverable` (`board_reorder`) + 7 `legacyAliases`、`board_*` / `stack_*` RPC、`botHomeReadOnlySubpaths: ['board']` + `artifacts` 例外。必要ファサード: 全 4 種。 | 3 `direct` (`shared_board_*`) + 3 `legacyAliases` (`sys_shared_board_*`)、`applyIoCap: false`、5 RPC + `shared_board_event`、`botHomeReadOnlySubpaths: ['shared_boards']`。必要ファサード: `Core` + `Workspace` のみ。 |
| **2** | **`packages/agent_<id>` 新設とワークスペース登録**<br/>`pubspec.yaml`（他 Ring 1 非依存）、バレル `lib/agent_<id>.dart`、`src/{domain,store,coordinator,syscalls,rpc}/`、`<Name>SystemService` を作成し、ルート `pubspec.yaml`・`mise.toml`（`pub:get` / `analyze` / `test` / `build:daemon` / `build:cli` の `sources`）へ登録して `dart pub get` を実行する。 | `packages/agent_kanban`（`agent_shared_board` 非依存）。 | `packages/agent_shared_board`（`agent_kanban` 非依存、`yaml` 直接依存なし）。 |
| **3** | **単一 `ServiceManifest` 宣言と最小ファサード受領**<br/>`ServiceManifest(serviceId, version, ...)` へ全コマンド・RPC・通知・VFS 保護を集約し、`mountWith(...)` 等で必要な最小ファサードのみを保持する。`dispose()` は冪等＋`_disposed` ガードで通知送出を抑止する。 | `KanbanSystemService` が `ServiceHostCore` / `Workspace` / `Runtime` / `Extensions`（`TaskBoundRpcDelegate`, `PersonaUsageGuard`）をすべて利用。 | `SharedBoardSystemService` が `mountWith(core:, workspace:)` のみ保持し、`Runtime` / `Extensions` 非参照を保証。 |
| **4** | **コア撤去（切り出し時）・プロンプト移設・`workspace_switch` 再束縛**<br/>コア層（`agent_domain`, `agent_drivers`, `agent_runtime`, `agent_acp`）の旧実装・カタログ登録・固定プロンプト文を撤去し、プロンプト案内は `ServiceSessionContribution`（`extraStage3ToolBullets` / `extraGroupChatActionHints`）へ移設する。`workspace_switch` 時の検証・再束縛は `onBeforeWorkspaceSwitch` に寄せる。 | `JjMainlineCardIntegrator` / `BoardCoordinator` を移設し、コア `JjDriver` は純粋 VCS プリミティブのみ保持。 | `agent_prompts.dart` の直書きを `kGroupChatHint`（`extraGroupChatActionHints`）へ移設、`SharedBoardCoordinatorRegistry` をサービス所有化、`syscall_catalog.dart` 48→45 確定。 |
| **5** | **`agent_acp` Composition Root 配線**<br/>`packages/agent_acp/pubspec.yaml` に依存を追加し、`kKnownBuiltinServiceIds`・`ServiceProfile`（必要に応じて既定集合）・`AcpServer` のサービス生成スイッチへ登録する。`agent_workbench` 等の Pure-Wire クライアントには依存を追加しない。 | `kanban` を `ServiceProfile.full` 既定集合と `AcpServer` マウントへ登録（`--no-kanban` 互換維持）。 | `shared_board` を `kKnownBuiltinServiceIds`・`ServiceProfile.full` 既定集合・`AcpServer` マウントへ登録。 |
| **6** | **テスト・ガードレール更新**<br/>① 最小モックホストによる単体テスト、② 3 経路（`direct` / `legacyAliases` / `sys_service_call`）実行と Quota 単一消費・`invokedViaAlias` 監査・アクセスガード・`LeadingPassStreamGate`、③ `stage3_architecture_and_purity_test.dart` の `E3-1`（パッケージ数）・`E3-6`（コア 5 非依存＋Ring 1 相互 import 0 件）・`E3-7`（Manifest 契約＆JSON 往復）、④ プロファイル／4 構成マトリクス自動テストを追加する。 | `kanban_system_service_lifecycle_test.dart`・`E3-6` / `E3-7` 契約検査。 | `shared_board_system_service_test.dart`・`four_config_matrix_test.dart`・`context_inspect_tokens_test.dart`・`E3-1` (9 pkg) / `E3-6` Check 4（相互 import 0 件）/ `E3-7`。 |
| **7** | **ビルド・全体検証・クリーン `PATH` 観測・As-Built 同期**<br/>`mise run build`（3 `.exe`）→ `stage3_architecture_and_purity_test.dart` → `mise run check`（`web:check` + 全パッケージ analyze/test）→ `dart` / `mise` 除外クリーン `PATH` 観測（`--help`・NDJSON 純粋性・`status` `mountedServices`・ゼロ HTTP `context inspect`・`KANBAN_READY`）→ `git diff <base> -- packages/agent_kernel/` 空確認 → 本書含む As-Built 5 文書を同期する。 | Step 1 完了時に実施。 | Step 2 完了時に実施（全 9 パッケージ 1,254/1,254 合格、Ring 0 差分 0 行）。 |

---

## 関連ドキュメント

- [システム全体アーキテクチャ (`docs/architect.md`)](./architect.md)
- [`agent_os_daemon` 詳細リファレンス (`docs/ref_kernel.md`)](./ref_kernel.md)
- [初期検討・設計ノート (`docs/plan_20261220_ring1_service_architect/`)](./plan_20261220_ring1_service_architect/04_ring1_development_steps.md)
  - [01: Kanban 分離レビューと Ring 1 拡張構想](./plan_20261220_ring1_service_architect/01_kanban_service_review.md)
  - [02: Ring 1 Service の標準化と Ring 0 の汎用 IPC](./plan_20261220_ring1_service_architect/02_ring1_service_architect.md)
  - [03: 1-exe 前提の Ring 1 Service 設計・運用方針](./plan_20261220_ring1_service_architect/03_ring1_inprocess_design_and_operations.md)
  - [04: Ring 1 Service 制作ステップ計画](./plan_20261220_ring1_service_architect/04_ring1_development_steps.md)
