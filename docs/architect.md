# アーキテクチャ設計 (Architecture)

エージェント基盤システム **『束石 (Tsuka-Ishi)』**（FM Agent OS / `fm-agent-kernel`）は、従来の OS カーネル設計（マイクロカーネル・保護リング・Capability・仮想記憶・VFS）を LLM コーディングエージェントへ適用し、**「LLM が暴走・誤操作してもホストやリポジトリを破壊できない防波堤構造」** を実現しています。

---

## 1. 全体構成とパッケージ依存グラフ

Pub Workspaces（ルート [pubspec.yaml](../pubspec.yaml)）により、厳密な有向非巡回依存グラフ（DAG）を持つ **17 パッケージ**（262 テストファイル）に分離されています。コア 5 パッケージ（`agent_wire` / `agent_kernel` / `agent_domain` / `agent_drivers` / `agent_runtime`）および `agent_workbench` は全 **10** Ring 1 パッケージ（`agent_kanban` / `agent_shared_board` / `agent_observer` / `agent_growth` / `agent_conference` / `agent_mcp_hub` / `agent_decision` / `agent_tool_assist` / `agent_auto_approval` / `agent_verification`）に一切依存せず、Ring 1 パッケージ同士の相互依存も 0 件です（`E3-6` で全 **90** 順序対を自動検査）。コア固定 **43 syscall**（`kAcpSyscallCatalog` 42 記述子）・Ring 0 差分 0 行・**10 本番 Ring 1 サービス**（**68 RPC**）の構成のもと、Ring 0 / Drivers / Core Runtime の 3 層にまたがる **Hook V2 基盤**（例外隔離・エラー拡充・サービス帰属監査・`ServiceSessionContribution` 寄与合成・`deriveChildSession` 継承マトリクス）および `ServiceHostRuntime.decisionEvaluationPort` / `ApprovalInterceptor` 疎結合ポートを備え、各 Ring 1 サービスが `SystemService` プラグイン境界として `agent_acp` Composition Root からマウントされます。

```mermaid
graph TD
    wire["agent_wire<br/>(通信・共通 Wire 基盤)"]
    kernel["agent_kernel<br/>(Ring 0 TCB カーネルコア)"]
    domain["agent_domain<br/>(純粋上位ドメインモデル)"]
    drivers["agent_drivers<br/>(OS / VCS / LLM / Web / MCP ドライバ)"]
    runtime["agent_runtime<br/>(ユーザー空間ランタイム・汎用 Job 基盤)"]
    kanban["agent_kanban<br/>(Ring 1 カンバンサービス / 重量)"]
    sboard["agent_shared_board<br/>(Ring 1 共有ボードサービス / 軽量)"]
    observer["agent_observer<br/>(Ring 1 観測・集計 / hidden・ツール 0 件)"]
    growth["agent_growth<br/>(Ring 1 自律成長・内省 / hidden・ツール 0 件)"]
    conference["agent_conference<br/>(Ring 1 合議・3 プロトコル / discoverable 1 件)"]
    mcp_hub["agent_mcp_hub<br/>(Ring 1 MCP ブローカ・検疫 / discoverable 4 件)"]
    decision["agent_decision<br/>(Ring 1 Decisions 評価・選別 / discoverable 2 件・未設定 0 tok)"]
    tool_assist["agent_tool_assist<br/>(Ring 1 ツール実行自己修復・Doom-Loop 遮断 / hidden・0 tok)"]
    auto_approval["agent_auto_approval<br/>(Ring 1 Decision Fail-Closed 自動承認 / hidden・0 tok)"]
    verification["agent_verification<br/>(Ring 1 無菌室決定論的検証ゲート / discoverable 2 件)"]
    acp["agent_acp<br/>(ACP v1 サーバー & CLI)"]
    workbench["agent_workbench<br/>(Pure-Wire Web ワークベンチ)"]

    kernel --> wire
    domain --> kernel
    domain --> wire
    drivers --> domain
    drivers --> kernel
    drivers --> wire
    runtime --> drivers
    runtime --> domain
    runtime --> kernel
    runtime --> wire
    kanban --> runtime
    kanban --> drivers
    kanban --> domain
    kanban --> kernel
    kanban --> wire
    sboard --> runtime
    sboard --> drivers
    sboard --> domain
    sboard --> kernel
    sboard --> wire
    observer --> runtime
    observer --> domain
    observer --> kernel
    observer --> wire
    growth --> runtime
    growth --> drivers
    growth --> domain
    growth --> kernel
    growth --> wire
    conference --> runtime
    conference --> drivers
    conference --> domain
    conference --> kernel
    conference --> wire
    mcp_hub --> runtime
    mcp_hub --> drivers
    mcp_hub --> domain
    mcp_hub --> kernel
    mcp_hub --> wire
    decision --> runtime
    decision --> drivers
    decision --> domain
    decision --> kernel
    decision --> wire
    tool_assist --> runtime
    tool_assist --> kernel
    auto_approval --> runtime
    auto_approval --> drivers
    auto_approval --> kernel
    auto_approval --> wire
    verification --> runtime
    verification --> drivers
    verification --> domain
    verification --> kernel
    verification --> wire
    acp --> runtime
    acp --> kanban
    acp --> sboard
    acp --> observer
    acp --> growth
    acp --> conference
    acp --> mcp_hub
    acp --> decision
    acp --> tool_assist
    acp --> auto_approval
    acp --> verification
    acp --> drivers
    acp --> domain
    acp --> kernel
    acp --> wire
    workbench --> wire
```

### 各パッケージの責務

| パッケージ | 責務・境界制約 | 主なコンポーネント |
| :--- | :--- | :--- |
| [`packages/agent_wire`](../packages/agent_wire/pubspec.yaml) | エンジン非依存の通信・共通 Wire 基盤（`path` 依存のみ、外部通信・FFI ゼロ） | `JsonRpcPeer`（NDJSON フレーミング・`stdout` 単一境界）、`AcpMethods`（`_fm_agent_os/mcp_hub/*` 4 定数・`_fm_agent_os/decision/status` 定数含む） / `AcpNotifications` / `AcpMetaKeys`（ACP／拡張 RPC 定数）、`WireJsonParamsReader`、`WireConfigOptionsSnapshot`、`WireAsyncMutex`、`SecretRedactor`（暗号署名非破壊マスク）、`splitWireCommandArgs` / `parseWireMcpServerSpec`（`command_splitter.dart`: `stdio`/`http` 対応・`"sse"` 拒否）、`McpServerSpec` / `McpHttpHeader`（`headers` 秘密マスク）、`ReasoningEffort` 定数、`SharedDaemonLauncher` |
| [`packages/agent_kernel`](../packages/agent_kernel/pubspec.yaml) | **Ring 0 TCB カーネルコア**（ホスト書込・外部通信・FFI・`agent_domain` 依存ゼロ、`dart:io` は `vfs_namespace.dart` 単一境界） | `SyscallGate`（`SyscallPolicyPipeline`・`syscall_contracts.dart`・Stage 1 `EINVAL` Stage 6 通知境界・事前 Fail-Closed `EPERM: HOOK_ERROR` / 事後 Fail-Open 例外隔離）、`ServiceCommandResolver`（`service_ipc_contracts.dart`・Ring 0 5 不変条件）、`ApprovalGate`、`ProcessControlBlock` / `ProtectionRing`（Ring 0/2/3）、`Capability` / `QuotaLedger`（3 軸共通クォータ演算）、`VfsNamespace`（純粋パス正規化・多層 Path ACL 分離）、`ExecutionPriority`、`ReasoningEffort`、`ContextPager` / `DirtyPageSwapper`（`page_table.dart`・`memory_segments.dart`・`canonical_turns.dart` 分割）、`ImageAttachmentRef` / `MediaBlobStore` IF / `VisionCapability`、`BoundedMailbox`、`SkillRegistry`、`SyscallHook` / `LlmHook` / `TxHook`（`HookAfterEnrichError`・`ServiceAttributed*Hook`）、`IoPayloadCapper`、`AuditLogger`（`HookInterventionRecord`・0 件時省略） |
| [`packages/agent_domain`](../packages/agent_domain/pubspec.yaml) | 純粋上位ドメインモデル層（`dart:io`・ドライバ・ランタイム・Ring 1 非依存） | `ChatTimelineEntry`、`PersonaManifest`、`ContextAssembler`（6 スロット合成）、`StopReason`、`ExecutionRoots`、`SessionKey`（`isGroupChatContextId` で `'chat:group'` / `'conference:'` 合議コンテキストを統一判定） |
| [`packages/agent_drivers`](../packages/agent_drivers/pubspec.yaml) | OS・VCS・LLM・Decisions・Web・MCP・基本 Skill・汎用永続ストアのドライバ（Ring 1 非依存） | `HostFsDriver`（`CasFileEditor` 共有）、`WorkspaceDirectoryBrowser`、`JjDriver`（`JjCliRunner` 唯一 `jj` 実行層・単一 `_mutex`・`JjRepositoryLockRegistry`・汎用名前付きワークスペース・`runAtomicOps` `op restore`）、`LlmProviderStrategy` & `ModelFamilySpec` 宣言カタログ（チャット非対応 Decision 専用ファミリ除外＆対話兼務 `gpt-6-luna` 維持＆`gemini-decision-*` 静的 Vision `true`）、8 LLM プロバイダドライバ（`local-ollama` / `ollama-cloud` / `openrouter` / `openai` / `gemini` / `nous-portal` / `opencode-go` / `openai-compat`）・`LlmChatSyscallExecutor`（`LlmHook` 例外隔離・`afterLlmResponse` 例外時も `finally` 経路でクオータ計上＆`llm_io.jsonl` 記録を優先実行・`LlmHookAppendTailNote` 保護［2,048/4,096/`SecretRedactor`/Segment 0・1 不変］）・`LlmRouter`・`VisionCapabilityResolver`・`ReasoningEffortMapper`・`ProviderExecutionQueue`（Decision 専用バケット分離＆1 HTTP チャンク単位 Lease 調停）・`ModelCatalogService`・`ModelsConfigLoader`（トップレベル `"decision"` 短縮文字列＋詳細オブジェクト両対応・`"providers"` 省略対応・生キー直書き禁止・4 段階解決）、マルチプロバイダ `DecisionDriver` / `DecisionRouter`（6 対応プロバイダ `local-ollama` / `ollama-cloud` / `openrouter` / `openai` / `gemini` / `openai-compat`［`systemone`/`openai_decisions` 2 方言吸収］、`nous-portal` / `opencode-go` は 0 HTTP Fail-Fast 拒否、`DecisionBaseUrlValidator` SSRF 防御）、`FileMediaBlobStore`・`InlineImageIngestor`・`PureDartImageSanitizer`、`ExecPolicyConfigLoader`・`SysExecClassifier`・`Win32JobExecDriver`、`WorkspacePageFreshnessChecker`、`OllamaWebSearchBackend`・`WebFetchDriver`（`SsrfGuard`）、`StdioMcpClient`（`stdio`/`http` 両対応）・`StdioMcpTransport`・`StreamableHttpMcpTransport`（JSON/SSE・`MCP-Protocol-Version`/`Mcp-Session-Id`・`404`・`HTTP DELETE`）・`McpSseDecoder`・`McpHttpSsrfPolicy`（4 層 SSRF 防御）、`SkillDirectoryLoader`・`SkillFrontmatterCodec`・`SkillSyscallDriver`・`BootstrapCommitDriver`、`ChatTimelineStore`（`'conference:'` 非チャット隔離）、汎用 `BackgroundJobStore`（`schemaVersion: 2` + `schemaVersion: 1` ロスレス互換）・`SessionSnapshotStore`、`FileAuditLogSink`、`AntiGitHabitGuardHook` |
| [`packages/agent_runtime`](../packages/agent_runtime/pubspec.yaml) | ユーザー空間ランタイム・Ring 1 `SystemService` 契約・Plane 3 `SystemEventBus`・汎用永続ジョブ基盤・4 狭小ファサード・コンパイル時配線（Ring 1 非依存コア） | `SyscallCatalog`（コア **43 種**・`sys_mcp_*` 完全撤去・`sys_ask_persona` グループチャット遮断）& `SyscallAccessGuard`、`ServiceManifest` / `ServiceCommandSpec` / `ServiceSessionContribution`（3 種 Hook 寄与） / `ServiceRegistry`（`serviceId` 昇順自動帰属ラップ・`appliedServiceIds` 冪等・Ring 3 / `consult:*` / `conference:*` 汎用 Read-Only `'svc:*'` 減衰派生・`ServiceSessionCompilationContext.sessionMcpServers`・予約プレフィックス `{'chat:direct:', 'chat:main', 'consult:', 'default'}`・`buildMountedServicesReport` CSpace 可視性同期＆推定トークン算出含む）/ `ToolCallNormalizer`、`RuntimeDecisionEvaluationPort`、`SystemEventBus` / `ScopedEventBus`（トピック所有権強制・JSON 互換検証・同期 FIFO・購読者例外隔離 `stderr`）、`EventBusAuditLogSink`（`kernel.syscall.audited` / `kernel.llm.io`・`hookInterventions` 透過配信）、`BackgroundJobEngine` / `BackgroundJobPort` / `ScopedBackgroundJobPort`（FIFO 直列化・Clock DI アイドル遅延・復旧フック委譲・未登録ジョブ非破壊保持・`dispose()` `pending` 復帰）、4 狭小ファサード（`ServiceHostCore` [6: `eventBus` 含む] / `ServiceHostWorkspace` [5] / `ServiceHostRuntime` [17: `backgroundJobs`・`decisionEvaluationPort` 含む] / `ServiceHostExtensions` [3: `GroupChatRpcDelegate` 含む] + `ServiceHostContext`）、`KernelBootstrap`（`deriveChildSession` サービス寄与 Hook 継承マトリクス［`autonomousTaskExecution`/`rehydratedActor` 継承、`personaConsult`/`retrospective` 隔離］ / `deriveIsolatedReadOnlyChildConfig`・`appliedServiceIds` 冪等ガード・`onHookError` `stderr` 配線・`onTurnCompleted` `kernel.turn.completed` 配信）、`TrajectoryAccumulator` / `TrajectoryCollectorHook`（`turn_trajectory_collector.dart`）、`SkillUsageTrackerHook`、`WorkspaceScopedRegistry` / `DrainableAsyncQueue`、`LeadAgent`、`ModelResolver`、`ReasoningEffortResolver`、`ActorSessionManager`（`'chat:group'` / `'conference:'` Read-Only 隔離統一・`kernel.bot_home.attached` / `kernel.session.{prompt_started,turn_settled,evicted}` 配信）、`persona/persona_directory_router.dart`、`PersonaInspectionService`、`PersonaManagementService`、`ProcessRunner`、`LeadingPassStreamGate`（`(toolName, args)` 述語化）、`ProcessSignalDispatcher`、`IsolateWorkerHost`、`SubAgentWorker`、`SupervisedTaskRunner`、`AgentPrompts` |
| [`packages/agent_kanban`](../packages/agent_kanban/pubspec.yaml) | Ring 1 カンバン／積層タスク `SystemService` プラグイン（重量: 全 4 ファサード利用、他 Ring 1 非依存・`E3-6`） | `KanbanSystemService`（単一 `ServiceManifest(serviceId: 'kanban', version: '1.0.0')`・`svc:kanban` Capability・6 `direct` `kanban_*` ＋ 1 `discoverable` `board_reorder` ＋ 7 `legacyAliases`・`kanban.*` EventBus 配信）、`BoardCoordinator` / `BoardEventBusRunner` / `BoardLearningHooks`（`kanban.learning_confirmed` EventBus 配信疎結合化）/ `WorkspaceTaskLedger`（Unit of Work・9 台帳サービス）、`BoardCard` ドメイン（`card.md` 全 43 項目フロントマター・`.json` 互換）、`JjMainlineCardIntegrator` / `JjPlanSquashOps` / `PlanSquashService`（本流統合・Plan Squash ポリシー）、`TaskBoundTurnRunner` / `TaskDecompositionService` / `StackedTaskManager`、`BoardCardStore` / `BoardCardMarkdownCodec`、`KanbanRpcMethods`（`board_*` 15・`stack_*` 5・`board_event`）、`KanbanPrompts` |
| [`packages/agent_shared_board`](../packages/agent_shared_board/pubspec.yaml) | Ring 1 共有 Markdown ボード `SystemService` プラグイン（軽量: `ServiceHostCore` + `ServiceHostWorkspace` のみ、他 Ring 1 非依存・`E3-6`） | `SharedBoardSystemService`（単一 `ServiceManifest(serviceId: 'shared_board', version: '1.0.0')`・`svc:shared_board` Capability・3 `direct` `shared_board_*` ＋ 3 `legacyAliases` `sys_shared_board_*`・`applyIoCap: false`・`botHomeReadOnlySubpaths: ['shared_boards']`・`kGroupChatHint`・`shared_board.*` EventBus 配信）、`SharedBoardDocument`、`SharedBoardStore`（`AtomicFileWriter` / `SecretRedactor` / LF 正規化）、`SharedBoardCoordinator` / `SharedBoardCoordinatorRegistry`（`AsyncMutex`・persistence-before-notification）、`SharedBoardRpcHandlers`（5 RPC + `shared_board_event`） |
| [`packages/agent_observer`](../packages/agent_observer/pubspec.yaml) | Ring 1 パッシブ観測・集計 `SystemService` プラグイン（最小権限: `ServiceHostCore` のみ・`hidden`・LLM ツール 0 件・Segment 0 トークン増分 0、他 Ring 1 非依存・`E3-6`） | `ObserverSystemService`（単一 `ServiceManifest(serviceId: 'observer', version: '1.0.0')`・`commands: []`・`mountWith(core:)`・`serviceStatus.observer`）、`ObserverAggregator`（全体／セッション／ペルソナ別のトークン・KV キャッシュ・ページング、およびサービス別 `byService` の syscall 件数・`INVALID_ARGS` 率・拒否・所要時間、反復呼び出し兆候検出・`kanban.*`/`shared_board.*` 件数・有界メモリ FIFO）、`ObserverRpcHandlers`（`_fm_agent_os/observer/{summary,reset}`）、`ExposureBenchmarkAnalyzer`（`direct` vs `discoverable` 比較集計） |
| [`packages/agent_growth`](../packages/agent_growth/pubspec.yaml) | Ring 1 自律成長・事後内省 `SystemService` プラグイン（`ServiceHostCore` + `Workspace` + `Runtime`、`Extensions` 非参照・`hidden`・LLM ツール 0 件・Segment 0 トークン増分 0、他 Ring 1 非依存・`E3-6`） | `GrowthSystemService`（単一 `ServiceManifest(serviceId: 'growth', version: '1.0.0')`・`commands: []`・`ownedSessionKeyPrefixes: {'retro:'}`・`ownedWorkspacePrefixes: {'ws-retro-'}`・6 EventBus トピック購読［`kernel.session.*` + `kanban.learning_confirmed`］・`serviceStatus.growth`）、`GrowthCoordinator`（`RuntimeDecisionEvaluationPort` 経由の自動 `retrospective` トリアージ［明示 `reflect`／ロールバック＆`suspectTentativeSkills`／`card_rework` 強制バイパス・非 LLM テレメトリ維持・完全 Fail-Open］）、`GrowthRpcHandlers`（5 RPC + `_fm_agent_os/growth_event`）、`TrajectoryDistiller`、`RetrospectiveRunner`、`RetroVcsIntegrator`、`RetroJobRecoveryService`、`GrowthStatusInspector`、`SkillMutationDriver` / `SkillMutationValidator` / `SkillMutationSyscalls` / `SkillMemoryOps` / `SkillTelemetryUpdater` / `SkillMaturityEvaluator`、`GrowthRevertDriver`、`SharedSkillPromoter`、`GrowthPrompts`、`RetroWorkspaceNaming` |
| [`packages/agent_conference`](../packages/agent_conference/pubspec.yaml) | Ring 1 マルチペルソナ合議・3 議論プロトコル `SystemService` プラグイン（全 4 ファサード利用・`discoverable` 1 件 `conference_convene`［ツールスキーマ 0 tok / 推定索引 129 tok］、他 Ring 1 非依存・`E3-6`） | `ConferenceSystemService`（単一 `ServiceManifest(serviceId: 'conference', version: '1.0.0')`・`ownedSessionKeyPrefixes: {'chat:group', 'conference:'}`・`svc:conference` `CapRight.read`・`GroupChatRpcDelegate`・`PersonaUsageGuard`・`hasActiveBotHomeJobs`・`conference.round.{started,completed}` EventBus 配信）、`ConferenceProtocol`（`brainstorm` / `delphi` / `debate`）、`GroupChatOrchestrator`（3 プロトコル実行・`RuntimeDecisionEvaluationPort` 経由の `brainstorm` ラウンドロビン発言者意図ゲート［低スコア軽量 `[PASS]`・未読画像ポインタ維持・`@mention`/`delphi`/`debate` 非介入・完全 Fail-Open］・`chat:group` リアルタイム出力・画像混在保護）、`ConferenceConveneRunner`（Bot Mode Task Phase Ring 2 専用・3 層再帰遮断・隔離 `conference:convene:*`・`chat:group` 無汚染・ミニ予算・単一スロット `ProviderExecutionQueue` 非デッドロック）、`ConferencePrompts`、`ConferenceRpcHandlers`（`_fm_agent_os/group_chat_{send,cancel}` + `_fm_agent_os/chat_event`［`protocol` 併記］） |
| [`packages/agent_mcp_hub`](../packages/agent_mcp_hub/pubspec.yaml) | Ring 1 オンデマンド外部 MCP ブローカ・出力検疫 `SystemService` プラグイン（軽量: `ServiceHostCore` + `ServiceHostWorkspace` のみ・`discoverable` 4 件［ツールスキーマ 0 tok / 推定索引 71 tok］、他 Ring 1 非依存・`E3-6`） | `McpHubSystemService`（単一 `ServiceManifest(serviceId: 'mcp_hub', version: '1.0.0')`・`botHomeReadOnlySubpaths: ['services/mcp_hub']`・`svc:mcp_hub` `CapRight.read`/`CapRight.mcpCall`・`serviceStatus.mcp_hub`・`mcp_hub.*` EventBus 配信）、`McpHubBroker`（Lazy Spawn/Connect・単一接続共有・Clock DI アイドル回収・クラッシュ/`404` 透過復旧・`tools/list_changed`・`dispose()` 0 残留）、`McpHubConfigLoader` / `McpHubEffectiveConfig`（`.agent_os/services/mcp_hub/servers.json` & Bot Home `services/mcp_hub/servers.json` ＋ `--mcp-server` / `session/new` 4 ソース優先順位統合）、`McpHubAclEvaluator`（ペルソナ別サーバー／ツール ACL・Ring 3/グループ/相談/Bootstrap/Retrospective 遮断）、`McpOutputQuarantine`（秘密マスク・`IoPayloadCapper` 上限＆スピル・`<untrusted_mcp_output>` 境界タグ＆サニタイズ）、`buildMcpHubCommandSpecs`（`list_servers`/`search_tools`/`describe_tool`/`call_tool`）、`McpHubRpcHandlers`（`_fm_agent_os/mcp_hub/{status,servers,reload,disconnect}`） |
| [`packages/agent_decision`](../packages/agent_decision/pubspec.yaml) | Ring 1 コンテキスト無汚染 Decisions 評価・選別 `SystemService` プラグイン（`ServiceHostCore` + `Workspace` + `Runtime`、`Extensions` 非参照・`discoverable` 2 件［未設定時 `0 tok`＆0 HTTP、有効時ツールスキーマ `0 tok`＋索引］、他 Ring 1 非依存・`E3-6`） | `DecisionSystemService`（単一 `ServiceManifest(serviceId: 'decision', version: '1.0.0')`・`svc:decision` `CapRight.read`・未設定時 `ServiceSessionContribution.empty`・実行時ソフトフォールバック・`serviceStatus.decision`・`decision.{evaluated,error}` EventBus・`RuntimeDecisionEvaluationPort` 登録／`dispose()` 失効）、`DecisionAvailabilityResolver`（ゼロ HTTP オフライン判定）、`OwnSessionIoSpillReader`（自セッション非 symlink `io_spill` 限定）、`DecisionTargetResolver`（VFS Path ACL `checkProtected: true`・`jj diff`・VFS 静止画 EXIF 除去・自セッション `mediaId` 所属検証）、`DecisionRankBatcher`（決定論タイブレーク＆チャンク分割・Fail-Closed）、`buildDecisionCommandSpecs`（`evaluate`/`rank`・自由記述 0 文字データダイオード・`QuotaLedger` 計上＆アンカー非更新）、`DecisionRpcHandlers`（`_fm_agent_os/decision/status`） |
| [`packages/agent_tool_assist`](../packages/agent_tool_assist/pubspec.yaml) | Ring 1 ツール実行自己修復・Doom-Loop 遮断 `SystemService` プラグイン（`hidden`・LLM ツール 0 件・Segment 0 増分 `0 tok`・Hook V2 `SyscallHook` + `LlmHook` 注入、他 Ring 1 非依存・`E3-6`） | `ToolAssistSystemService`（単一 `ServiceManifest(serviceId: 'tool_assist', version: '1.0.0')`・`commands: []`・`tool_assist.{hint_enriched,doom_loop_warned,doom_loop_blocked}` EventBus）、`ToolAssistSessionState`（`(sessionId, pid)` 分離・LRU 256 上限）、`EditBlockAnchorSuggester`（`sys_edit_block` ファジー近傍アンカー提示・VFS 読取境界＋`SecretRedactor`）、`EinvalHintSuggester`（Stage 1 `EINVAL`・未知サービス／コマンド訂正案・`HookAfterEnrichError` のみで非偽装／非バイパス）、`DoomLoopBreaker`（2 段階: `LlmHookAppendTailNote` ソフト警告 → `SyscallHook` `HookBlock` 実行前遮断・成功／別引数リセット） |
| [`packages/agent_auto_approval`](../packages/agent_auto_approval/pubspec.yaml) | Ring 1 Decision 連携 Fail-Closed 自動承認 `SystemService` プラグイン（`hidden`・LLM ツール 0 件・Segment 0 増分 `0 tok`・Ring 0 実行時 state 0・`ApprovalInterceptor` 登録、他 Ring 1 非依存・`E3-6`） | `AutoApprovalSystemService`（単一 `ServiceManifest(serviceId: 'auto_approval', version: '1.0.0')`・`commands: []`・`serviceStatus.auto_approval`・`auto_approval.{evaluated,mode_changed}` EventBus）、`AutoApprovalEvaluator`（`RuntimeDecisionEvaluationPort` 経由で `.agent_os/models.json` `"decision"`＋`"autoApproval"` に基づき高確信安全範囲のみ `allowOnce` 自動許可・固定除外／不確実／未設定／エラー時は完全 Fail-Closed 人間承認フォールバック・Bot モデル非流用）、`AutoApprovalRpcHandlers`（`_fm_agent_os/auto_approval/{status,set_mode}`） |
| [`packages/agent_verification`](../packages/agent_verification/pubspec.yaml) | Ring 1 無菌室決定論的検証ゲート `SystemService` プラグイン（`discoverable` 2 件 `verification_run` / `verification_status`・`ownedWorkspacePrefixes: {'ws-verify-'}`・`botHomeReadOnlySubpaths: ['services/verification']`、他 Ring 1 非依存・`E3-6`） | `VerificationSystemService`（単一 `ServiceManifest(serviceId: 'verification', version: '1.0.0')`・`svc:verification` `CapRight.read`・`serviceStatus.verification`・`verification.{started,completed,skipped}` EventBus・モード A `TxHook.onTxSquash` Pre-Squash ゲート［`fast` 失敗時 `HookBlock`］・モード B `kanban.card_transitioned` 購読非同期 `BackgroundJobPort`［`standard`］・モード C オンデマンドコマンド）、`VerificationSuitesConfig`（`.agent_os/services/verification/suites.json` VFS RO 保護・未配置 0 実行スキップ・任意引数注入禁止）、`VerificationSandboxRunner`（隔離 `ws-verify-*`＋`Win32JobExecDriver` 無承認実行・`finally` 確実回収）、`VerificationReportStore`、`VerificationRpcHandlers`（`_fm_agent_os/verification/status`） |
| [`packages/agent_acp`](../packages/agent_acp/pubspec.yaml) | ACP v1（JSON-RPC 2.0 over `stdio`）サーバー・対話 CLI クライアント。単一 Composition Root として全 **10** Ring 1 サービス（`agent_kanban` / `agent_shared_board` / `agent_observer` / `agent_growth` / `agent_conference` / `agent_mcp_hub` / `agent_decision` / `agent_tool_assist` / `agent_auto_approval` / `agent_verification`）をプロファイル解決してマウント | `ServiceProfileResolver`（`--profile full\|coding\|core`, `--enable-service`, `--disable-service`, `--no-kanban` 互換、**10** サービス ID、未知値 `exitCode = 64`）、`AcpServer`（`AcpRpcRouter` 自己登録ルータ **68 RPC ルート**［コア 26 ＋ Ring 1 42: `kanban` 20 + `shared_board` 5 + `observer` 2 + `growth` 5 + `conference` 2 + `mcp_hub` 4 + `decision` 1 + `auto_approval` 2 + `verification` 1］・`initialize` `agentCapabilities.mcpCapabilities: {"http": true, "sse": false}`［`mcp_hub` マウント時のみ］・`InterceptingApprovalHandler`［`ApprovalInterceptor` 接続］・`ChatRpcHandlers` `GroupChatRpcDelegate` 委譲・`WorkspaceRpcHandlers` `hasActiveBotHomeJobs` デタッチ保護一本化・`AcpRuntimeContainer` 単一 `SystemEventBus` & `BackgroundJobEngine` 所有・`_ScopedSystemServiceHost`［`decisionEvaluationPort` 委譲含む］・`_mergeServiceStatus` ディープマージ・`ServiceRegistry` マウント）、`VcsRpcHandlers` / `SessionPromptRpcHandlers`（`kernel.session.{rollback_completed,persona_bootstrapped}` 配信）、`AcpApprovalHandler`、`AcpEventMapper`（`kAcpSyscallCatalog` **42 記述子**＋`(serviceId, command)` 3 経路統一表示解決）、`bin/agent_os_daemon.dart`（`--permission-policy` 対応）、`bin/acp_cli_client.dart`（`AcpCliRunner`・`CliSlashRegistry`・`--permission-policy decision` / `/permission decision`・`/use group [brainstorm\|delphi\|debate]` ＆ `conference` 非有効時 `@default` フォールバック・`CliObserverCommands` `/observer`・`CliMcpCommands` `/mcp`・`CliArgsCursor`・`CliTurnExecutor`・オフライン `context inspect`［10 サービス・Decision 未設定 `0 tok` 診断対応］） |
| [`packages/agent_workbench`](../packages/agent_workbench/pubspec.yaml) | Pure-Wire ローカル Web ワークベンチ（エンジン層・全 **10** Ring 1 非依存、`agent_wire` のみ依存） | `bin/acp_kanban_app.dart`、`KanbanServer`（宣言的 `KanbanApiRouter` & `KanbanRpcErrorStatusMapper`、`POST /api/chat/group/send` `protocol` 検証＆転送）、`KanbanAcpBridge`（`BridgeTransportState` コンポジション 6 コンポーネント構成・`decision` ポリシー同期・`getGrowthTimeline` `-32601` フォールバック）、`KanbanCliRunner`（**10** サービス ID 転送対応、Decision/Verification 専用 Web UI パネルは対象外・Web UI MCP 管理パネルは後続移管）、3 ペイン Web UI アセット（`web/` 全 10 ファイル・統合設定ダイアログ「実行・承認」3 択承認スイッチ［手動 / AI判定 / 全自動］・`#group-protocol` `<select>`・内蔵セーフ Markdown レンダラ含む）＋埋め込み生成ツール（`tool/embed_web_assets.dart`） |

---

## 2. システムコール体系（コア 43 種 ＋ Ring 1 `ServiceManifest`）

エージェントのすべての外界操作は Ring 0 の `SyscallGate` を通過し、Capability・Path ACL・Quota・Pre/Post Hook・承認ゲートの検証を受けます。

| カテゴリ | 数 | システムコール | 主な権限・対象 |
| :--- | :---: | :--- | :--- |
| **Read-Only 探索** | 6 | `sys_glob`, `sys_grep`, `sys_read_lines`, `sys_jj_status`, `sys_jj_log`, `sys_jj_diff` | `/workspace` 読取権限保持プロセス |
| **CAS 編集・`jj` Tx・マージ** | 9 | `sys_edit_block`, `sys_write_file`, `sys_tx_begin`, `sys_tx_describe`, `sys_tx_squash`, `sys_tx_rollback`, `sys_jj_merge`, `sys_jj_conflicts`, `sys_jj_integrate` | 書込権限保持プロセス（`squash` は承認必須） |
| **隔離コマンド実行** | 1 | `sys_exec` | Win32 Job Object 実行（許可ポリシー外は承認必須） |
| **LLM 推論** | 1 | `sys_llm_chat` | 優先度実行キュー・ページング・Hook 統合 |
| **仮想コンテキストメモリ** | 1 | `sys_mem_pagein` | 退避済み Clean Page / Dirty Swap / スキル再展開（`pageId`）、または過去画像の単一ステップ Segment 2 再投影（`mediaId`） |
| **マルチプロセス・IPC・シグナル** | 6 | `sys_spawn`, `sys_wait`, `sys_exit`, `sys_send`, `sys_recv`, `sys_kill` | Ring 2 による Ring 3 制御・有界 IPC |
| **ユーザー承認要求** | 1 | `sys_request_approval` | `CapRight.requestApproval` 保持プロセス専用 |
| **構造化停止** | 2 | `sys_request_input`, `sys_report_blocked` | 永続 Suspend / Resume 対応 |
| **ペルソナ間連携** | 1 | `sys_ask_persona` | Read-Only 相談（Bot Mode Task Phase 専用・グループチャット／`conference:` 合議セッションでは遮断） |
| **外部 Web 読取** | 2 | `sys_web_search`, `sys_web_fetch` | 無菌室 `WebResearcher` 専用（Workspace ⊕ Net 隔離） |
| **外部スキル参照** | 2 | `sys_skill_list`, `sys_skill_read` | Read-Only `/skills` マウント |
| **スキル・記憶成長** | 7 | `sys_skill_noop`, `sys_skill_create`, `sys_skill_patch`, `sys_skill_consolidate`, `sys_skill_propose_shared`, `sys_memory_journal_append`, `sys_memory_consolidate` | `CapRight.skillGrow` 保持の内省フェーズ専用 |
| **ペルソナ誕生** | 1 | `sys_persona_bootstrap_commit` | 未初期化 Bot ホームの Bootstrap モード専用 |
| **Ring 1 汎用 Service IPC** | 3 | `sys_service_list`, `sys_service_describe`, `sys_service_call` | `CapRight.llmInfer`（`sys_service_call` は Ring 0 Stage 1/2 で `'svc:<serviceId>'` スコープ＋コマンド固有 `requiredRight` を強制） |

- **コア 43 種（固定）**: `SyscallCatalog.coreEntries`（`agent_runtime`）に静的登録された **43 種**（`kAcpSyscallCatalog` **42 記述子**［内部 `sys_llm_chat` 除外］）は、マウント済み Ring 1 サービスの件数に関わらず不変です（旧 `sys_mcp_list_tools` / `sys_mcp_call` は完全撤去され Ring 1 `agent_mcp_hub` へ一本化）。`agent_kanban` / `agent_shared_board` / `agent_observer` / `agent_growth` / `agent_conference` / `agent_mcp_hub` / `agent_decision` の各 Ring 1 サービスは個別 `SyscallDefinition` を `SyscallGate` に登録せず、単一 `ServiceManifest` を介して `ServiceRegistry` に登録されます。
- **3 段階 Exposure Tier と 10 本番 Ring 1 サービス構成**:
  - **`kanban`**（`packages/agent_kanban`）:
    - `direct`（6 操作）: `kanban_board_get`, `kanban_board_list`, `kanban_board_transition`, `kanban_board_update`, `kanban_dispatch_card`, `kanban_task_stack`（`requiredScope: 'svc:kanban'`）
    - `discoverable`（1 操作）: `board_reorder`（`sys_service_describe` → `sys_service_call`）
    - `hidden`: 0 件 / `legacyAliases`（7 名）: 旧 `sys_board_get`, `sys_board_list`, `sys_board_transition`, `sys_board_update`, `sys_board_reorder`, `sys_dispatch_card`, `sys_task_stack`
  - **`shared_board`**（`packages/agent_shared_board`）:
    - `direct`（3 操作）: `shared_board_list`, `shared_board_read`, `shared_board_write`（`requiredScope: 'svc:shared_board'`, `applyIoCap: false`）
    - `discoverable`: 0 件 / `hidden`: 0 件 / `legacyAliases`（3 名）: 旧 `sys_shared_board_list`, `sys_shared_board_read`, `sys_shared_board_write`
  - **`observer`**（`packages/agent_observer`）:
    - **LLM 公開コマンド 0 件**（`direct`: 0 / `discoverable`: 0 / `hidden`: 0、`legacyAliases`: 0 件 → Segment 0 トークン増分 **`0`**）。`SystemEventBus` 購読と RPC（`_fm_agent_os/observer/{summary,reset}`）・`serviceStatus.observer`・CLI `/observer` のみを提供するパッシブ診断サービス。
  - **`growth`**（`packages/agent_growth`）:
    - **LLM 公開コマンド 0 件**（`direct`: 0 / `discoverable`: 0 / `hidden`: 0、`legacyAliases`: 0 件 → Segment 0 トークン増分 **`0`**）。`SystemEventBus`（`kernel.session.*`, `kanban.learning_confirmed`）購読と汎用 `BackgroundJobPort` を用い、5 RPC（`reflect`, `growth_status`, `growth_timeline`, `growth_revert`, `skill_promote_shared`）・`_fm_agent_os/growth_event`・`serviceStatus.growth` を提供する自律成長サービス（`kanban` とは完全疎結合、`ws-retro-*` 所有）。
  - **`conference`**（`packages/agent_conference`）:
    - `direct`: 0 件 / **`discoverable`（1 操作）**: `conference_convene`（`CapRight.read` / `'svc:conference'` / Bot Mode Task Phase Ring 2 専用 / 3 層再帰遮断 / 隔離 `conference:convene:*`・`chat:group` 無汚染・Read-Only・ミニ予算、`estimatedToolSchemaTokens: 0` / `estimatedServiceIndexTokens: 129`、`coding` 増分 `0`） / `hidden`: 0 件 / `legacyAliases`: 0 件。
    - `ownedSessionKeyPrefixes: {'chat:group', 'conference:'}`、3 議論プロトコル（`brainstorm` / `delphi` / `debate`）、2 RPC（`_fm_agent_os/group_chat_{send,cancel}`）、通知 `_fm_agent_os/chat_event`（`protocol` 併記）、`conference.round.{started,completed}` EventBus、`GroupChatRpcDelegate`・`PersonaUsageGuard`・`hasActiveBotHomeJobs` を提供。
  - **`mcp_hub`**（`packages/agent_mcp_hub`）:
    - `direct`: 0 件 / **`discoverable`（4 操作）**: `list_servers`, `search_tools`, `describe_tool`, `call_tool`（`'svc:mcp_hub'`、`CapRight.read` / `CapRight.mcpCall`、Segment 0 ツールスキーマ 0 tok・推定索引 71 tok、承認署名 `'svc:mcp_hub:call_tool:<server>:<tool>'` 隔離、`applyIoCap: true`・出力検疫 `<untrusted_mcp_output>`） / `hidden`: 0 件 / `legacyAliases`: 0 件。
    - `stdio` ＋ `Streamable HTTP`（4 層 SSRF 防御・JSON/SSE・`MCP-Protocol-Version`/`Mcp-Session-Id`・`HTTP DELETE`・`"sse"` 非対応）、Lazy Spawn/Connect・共有・Clock DI アイドル回収・クラッシュ/`404` 透過復旧・`tools/list_changed`、宣言的設定（`.agent_os/services/mcp_hub/servers.json` & Bot Home `services/mcp_hub/servers.json`［VFS Read-Only］）＋ `--mcp-server` / `session/new` 統合、ペルソナ別 ACL・Ring 3/グループ/相談/Bootstrap/Retrospective 遮断、4 RPC（`_fm_agent_os/mcp_hub/{status,servers,reload,disconnect}`）、`serviceStatus.mcp_hub`、`mcp_hub.*` EventBus、ACP `initialize` `mcpCapabilities: {"http": true, "sse": false}`、CLI `/mcp` を提供。
  - **`decision`**（`packages/agent_decision`）:
    - `direct`: 0 件 / **`discoverable`（2 操作）**: `evaluate`, `rank`（`'svc:decision'`、`CapRight.read`、無承認 Read-Only、未設定・資格情報不足時は `ServiceSessionContribution.empty` により `0 tok`＆0 HTTP、有効設定時のみツールスキーマ `0 tok`＋索引公開、自由記述 0 文字の意味的データダイオード応答） / `hidden`: 0 件 / `legacyAliases`: 0 件。
    - VFS Path ACL（`checkProtected: true`）・自セッション `io_spill`・`jj diff`・VFS 静止画（PNG/JPEG/WebP、EXIF 除去）／自セッション `mediaId` 境界、許可 Ring／セッション範囲（Ring 2 + 非 `WebResearcher` Ring 3 + `chat:group`/`conference:*` + `consult:*`、`WebResearcher`/`Bootstrap`/`Retrospective`/`MemoryConsolidate` 遮断）、`QuotaLedger` 計上＆メイン会話アンカー非更新、1 RPC（`_fm_agent_os/decision/status`）、`serviceStatus.decision`、`decision.{evaluated,error}` EventBus、および `ServiceHostRuntime.decisionEvaluationPort` 経由の `Conference` 発言者意図ゲート・`Growth` 事後内省トリアージ・`AutoApproval` 判定を提供。
  - **`tool_assist`**（`packages/agent_tool_assist`）:
    - **LLM 公開コマンド 0 件**（`hidden`・Segment 0 トークン増分 **`0`**）。Hook V2（`SyscallHook` + `LlmHook`）で ① `sys_edit_block` ファジー近傍アンカー提示（VFS 読取権限内・`SecretRedactor`）、② Stage 1 `EINVAL`・未知サービス／コマンド訂正案（`HookAfterEnrichError` のみで非偽装／非バイパス）、③ 2 段階 Doom-Loop Breaker（`LlmHookAppendTailNote` ソフト警告 → `HookBlock` 実行前遮断）を提供。
  - **`auto_approval`**（`packages/agent_auto_approval`）:
    - **LLM 公開コマンド 0 件**（`hidden`・Segment 0 トークン増分 **`0`**）。Ring 0 実行時 state 0 のまま `ApprovalInterceptor` を登録し、`RuntimeDecisionEvaluationPort` と `.agent_os/models.json`（`"decision"` + `"autoApproval"`）に基づき高確信安全範囲のみ `allowOnce` 自動許可（判定不能・固定除外・不確実・未設定・エラー時は完全 Fail-Closed で人間承認へフォールバック）。2 RPC（`_fm_agent_os/auto_approval/{status,set_mode}`）・`serviceStatus.auto_approval` を提供。
  - **`verification`**（`packages/agent_verification`）:
    - `direct`: 0 件 / **`discoverable`（2 操作）**: `verification_run`, `verification_status`（`'svc:verification'`、`CapRight.read`、ツールスキーマ `0 tok`＋索引）。`.agent_os/services/verification/suites.json`（VFS Read-Only 保護・未配置 0 実行スキップ・任意引数注入禁止）を隔離 `ws-verify-*`＋Win32 Job Object で無承認実行し、モード A（`TxHook.onTxSquash` 同期 Pre-Squash ゲート）、モード B（`kanban.card_transitioned` 購読非同期 `BackgroundJobPort`）、モード C（オンデマンドコマンド）・1 RPC（`_fm_agent_os/verification/status`）を提供。
  - `ToolCallNormalizer` が `SyscallGate` 進入前に `sys_service_call` へ 1 回だけ正規化するため、Quota や監査シーケンスの二重消費はありません。
  - **マルチサービス CLI 起動プロファイル**: `--profile full|coding|core`（既定 `full`: `kanban` + `shared_board` + `observer` + `growth` + `conference` + `mcp_hub` + `decision` + `tool_assist` + `auto_approval` + `verification` 全 **10** 種、`coding`: `kanban` + `shared_board` + `observer` + `mcp_hub` + `decision` + `tool_assist` + `auto_approval` + `verification` **8** 種［`growth` / `conference` 非マウント］、`core`: `{}`）、`--enable-service <id>` / `--disable-service <id>`（左から右の後勝ち増減）、`--no-kanban`（`--disable-service kanban` 互換エイリアス）、未知値 `exitCode = 64`。`--profile core` では `mountedServices: []` となりコア **43 種** のみが公開されます。
- **`svc:*` 非アンビエント分離**: `CapabilityEntry.resourceScope` が `'svc:*'` の権限は通常の `/workspace` 権利に含まれず、`'svc:shared_board'`・`'svc:kanban'`・`'svc:conference'`・`'svc:mcp_hub'`・`'svc:decision'`・`'svc:verification'`（いずれも Ring 1）が個別に付与された場合のみ有効です。`chat:group` および `conference:` 合議セッションの `/workspace` 権限は `read / vcsRead / llmInfer / memManage` のみで `CapRight.vcsTx` / `CapRight.writeCow` を持たず、共有ボード書き込みは `'svc:shared_board'` スコープ権限で行います。
- **Hook V2 基盤（3 層責務境界・Step 2-3 実装済み）**: コア 43 syscall を維持したまま、Ring 1 サービス（`tool_assist` / `verification` 等）やセッション固有 Hook が安全に介入できる共通基盤を提供しています。
  - **Ring 0（`agent_kernel`）**: `HookAfterEnrichError`（不変フィールド保護・`hint` FIFO 上限 2,048・`details` 非破壊追記 16 キー/1,024 文字・`SecretRedactor`）、Stage 1 `EINVAL` 早期失敗のみの Stage 6 通知境界（Stage 2/3/3.5/4 拒否除外）、事前 Fail-Closed（`EPERM: HOOK_ERROR`）／事後 Fail-Open 例外隔離、`ServiceAttributed*Hook` 帰属契約、`HookInterventionRecord`（`syscalls.jsonl` / `llm_io.jsonl` の `hookInterventions`・0 件時キー省略）。
  - **Drivers（`agent_drivers`）**: `LlmChatSyscallExecutor` での `beforeLlmRequest` Fail-Closed / `afterLlmResponse` Fail-Open、`afterLlmResponse` 例外時も `finally` 経路で `_recordUsageAndAnchor` クオータ計上＆`llm_io.jsonl` 記録を優先実行、`LlmHookAppendTailNote` 保護（単一 2,048 / 累積 4,096 / `SecretRedactor` / Segment 0・1 不変）。
  - **Core Runtime（`agent_runtime`）**: `ServiceSessionContribution` 3 種 Hook 寄与（`extraSyscallHooks` / `extraTxHooks` / `extraLlmHooks`）、`ServiceRegistry.applyContributionsToConfig` の `serviceId` 昇順・偽装防止アンラップ＆所有 `serviceId` 強制ラップ・`appliedServiceIds` 冪等合成、`KernelBootstrap.create` の決定論的合成順＆`onHookError` `stderr` 配線、`deriveChildSession` のサービス寄与 Hook 継承マトリクス（`autonomousTaskExecution` / `rehydratedActor` 継承、`personaConsult` / `retrospective` 隔離）、`EventBusAuditLogSink` の `hookInterventions` 透過配信。詳細は [docs/ref_kernel.md](./ref_kernel.md) §6.3 および [docs/service_architect.md](./service_architect.md) §4.1.1 を参照。

---

## 3. コンテキスト・キャッシュ・推論強度の設計

### 3 セグメント構造とプロンプトキャッシュ保護

LLM へ送信するプロンプトは以下の 3 セグメントで構成し、Prefix の単調伸長を維持することでキャッシュヒット率を最大化します。

1. **Segment 0（不変 Prefix）**: システムプロンプト、ペルソナ人格・ルール、固定ツールスキーマ（外部 MCP ツールのスキーマは Segment 0 に展開せず、`mcp_hub` の `discoverable` 索引のみを固定配置して KV Prefix キャッシュを保護）。Gemini では `v1beta/cachedContents` の自動キャッシュ対象。
2. **Segment 1（準安定コンテキスト）**: ワークスペース要約・`SIGCONT` 追加制約・会話履歴・Clean Page / Dirty Page Swap サマリ・過去添付画像の `[ImageRef]` テキストスタブ。`[Context Page Directory]` は差分ワンショットで安定コミット。
3. **Segment 2（動的テール）**: 直近のターン・ツール結果・劣化通知・単一ステップ限定の画像バイナリ投影（当ターン Step 1 の新規画像または `sys_mem_pagein({"mediaId": ...})` で予約された過去画像。Step 1 完了直後に Segment 1 へ `[ImageRef]` スタブとしてコミットし、Segment 2 画像は自動クリアして KV Prefix Cache を保護）。

### コンテキストページング & Dirty Page Swap

- 実効コンテキスト窓（Ollama `/api/ps` → `/api/show` 等から自動解決、`--max-context-tokens` で上限キャップ可能）に近づくと、`ContextPager` が古い Clean Page を退避し、さらに逼迫時は `DirtyPageSwapper` が Turn Group 原子単位で `.agent_os/swap/<sessionId>/` へ秘密マスク済み全文を退避して構造化 `SummaryPage` へ圧縮します。
- 必要になった情報はエージェントが `sys_mem_pagein` で再展開できます。

### 統一推論強度（Reasoning Effort）の解決とシフト

- 解決優先順（6 段階）: `turnOverride > sessionSelected > cliExplicit > personaPreferred > daemonDefault > none`
- 共通 7 段階（`off < minimal < low < medium < high < xhigh < max`）＋未指定 `default` を抽象値として保持し、送信直前に `ReasoningEffortMapper` が主要 5 プロバイダ（`openai` / `openrouter`［`openai/*`・`google/gemini-3+*` 系］/ `gemini` / `local-ollama` / `ollama-cloud`）で対象プロバイダ／モデルの対応段階へ最近傍自動シフト（同距離時は低側へ丸め）します（`nous-portal` / `opencode-go` / `openai-compat` および `openrouter` のその他モデルでは抽象値をそのまま `reasoning_effort` としてパススルー送信）。未指定時は全プロバイダで reasoning/thinking キーを一切出力しません。

---

## 4. 永続化・ディレクトリ構造

- **VCS 責務分離**: コア `JjDriver` は汎用名前付きワークスペース（`ws-sess-*` / `ws-worker-*` 等）、単一 `AsyncMutex _mutex`、`runAtomicOps`（`op restore` による原子ロールバック）・`squashWorkspaceAndCascade` 等の純粋 VCS プリミティブのみを提供し、本流統合（`JjMainlineCardIntegrator`）・Plan Squash（`JjPlanSquashOps` / `PlanSquashService`）・`ws-card-*` / `ws-task-*` ワークスペース命名は Ring 1 `agent_kanban` 側が所有します。
- **カード永続フォーマット互換**: `card.md` の全 43 フロントマター項目および `.json` カードストア形式は `agent_kanban` が所有し、既存データとの 100% 双方向互換を維持します。

セッションや Bot ホームのデータは、原則として `.agent_os/` 配下（自動生成される `.agent_os/.gitignore` により VCS 非追跡）と Bot ホームの `jj` 管理領域に分離保存されます。

```text
<target_repo>/
└── .agent_os/
    ├── .gitignore                 # 自動生成 ("*")
    ├── .env                       # 任意の API キー設定
    ├── models.json                # 任意のモデル・並列度制御およびシステム共通 "decision" / "autoApproval" 設定（生 API キー禁止）
    ├── exec_policy.json           # 任意の直接実行・子承認ポリシー
    ├── services/mcp_hub/servers.json # 任意のリポジトリ単位 MCP Hub サーバー・ACL 設定
    ├── services/verification/suites.json # 任意の決定論的検証スイート定義（VFS Read-Only 保護・未配置時は自動スキップ）
    ├── logs/<sessionId>/
    │   ├── syscalls.jsonl         # 全システムコール監査ログ
    │   └── llm_io.jsonl           # LLM 推論・キャッシュ・推論強度テレメトリ
    ├── io_spill/<sessionId>/      # 出力上限超過時の全文退避
    ├── swap/<sessionId>/          # Dirty Page Swap 退避（秘密マスク済み）
    ├── ws/                        # 一時 jj workspace
    ├── kanban/cards/<cardId>.json # モード A 永続カンバンカード
    ├── chat_timelines/            # モード A 永続チャットタイムライン
    ├── media/<encodedContextId>/  # モード A コンテキスト単位の画像 Blob（EXIF 除去済み、<sha256>.<ext>）
    └── sessions/                  # 再起動またぎ永続 Suspend / Resume スナップショット

<bot_home>/                        # モード B / C の Bot ホーム（.jj リポジトリ）
├── SOUL.md / AGENTS.md / MEMORY.md / WORKSPACE.md
├── skills/                        # 代表 Bot 固有スキル
├── shared/skills/                 # 共有昇格済みスキル（[growth:shared]）
├── shared_boards/<boardId>.md     # 共有テキストボード（複数 Markdown 保存・VFS Read-Only 保護）
├── services/mcp_hub/servers.json  # 任意の Bot ホーム単位 MCP Hub 設定・ペルソナ別 ACL（VFS Read-Only 保護）
├── profiles/<personaId>/          # サブペルソナ定義・アイコン・固有スキル・記憶・日誌
├── board/cards/<cardId>/
│   ├── card.md                    # 永続カンバンカード（VFS Read-Only 保護）
│   └── artifacts/                 # エージェント書込例外許可ディレクトリ
└── .agent_os/
    ├── chat_timelines/            # プロファイル別シングル／グループチャット永続履歴
    ├── jobs/                      # 汎用永続バックグラウンドジョブキュー（schemaVersion: 2、v1 ロスレス互換）
    ├── media/<encodedContextId>/  # コンテキスト単位の画像 Blob（EXIF 除去済み・chat:group は複数ペルソナ共有）
    └── sessions/                  # 永続セッションスナップショット
```

---

## 5. 既知の制約・仕様境界

- **OS 依存性**: `sys_exec` のプロセス隔離およびタイムアウト時の子孫プロセス一括強制終了は Windows（Win32 Job Object FFI / `kernel32.dll`）専用です。単発コマンドのタイムアウト上限は `600,000`ms（10 分）。
- **プロセス階層と権限分離**:
  - プロセス階層深さは `1`（Ring 2 `LeadAgent` → Ring 3 子プロセス）に固定。
  - `Explorer` / `WebResearcher` は Read-Only（または `/workspace` 権限ゼロ）かつ `CapRight.requestApproval` 無条件禁止。
  - `WorkspaceWorker` / `ConflictResolver` は独立 `jj workspace` 内のみ編集可能で、`CapRight.requestApproval` は既定オフ（明示オプトイン時のみ付与）。`allow_always` は当該 PID 内限定。
- **Workspace ⊕ Net 隔離と `sys_web_fetch` 制約**:
  - `/workspace` 権限を持つプロセスから `sys_web_search` / `sys_web_fetch` は直接実行不可（`WebResearcher` への委譲が必須）。
  - `sys_web_fetch` に SSRF バイパスオプションはなく、公開 IP のテキスト系 MIME（上限 `2 MiB`）のみ取得（JS 描画専用 SPA は対象外）。
- **マルチペルソナ・内省・Bootstrap・カンバン境界**:
  - 通常タスク実行中のプロセスには `CapRight.skillGrow` は付与されない（隔離 `ws-retro-<jobId>` 上の `RetrospectiveRunner`［`packages/agent_growth`］のみ）。`growth` 非マウント時（`--profile coding` / `--profile core` / `--disable-service growth`）は成長 5 RPC が `-32601` で Fail-Closed となり、裏側 LLM 推論・`ws-retro-*` 作成・スキルテレメトリ書込は 0 回となる。
  - Bot ホーム内では他ペルソナの記憶・日誌（および Mode C サブペルソナから見た代表ペルソナの `/workspace/MEMORY.md`・`/workspace/journal`）が `deniedSubpaths`、人格・記憶・スキル資産・`/workspace/profiles`・`/workspace/shared_boards`・`/workspace/services/mcp_hub`・`/workspace/board`（`artifacts/` 除く）が `readOnlySubpaths` として強制される。グループチャット（`chat:group`）および隔離合議セッション（`conference:`、エージェント招集 `conference:convene:*` 含む）では `/workspace` 全体が Read-Only 保護され、`sys_ask_persona` および再帰 `conference_convene` が 3 層で遮断され、共有ボードおよびカンバン専用システムコール経由の許可操作のみ実行できる（`conference:convene:*` は人間向け `chat:group` タイムラインへ一切書込まない）。
  - Bootstrap モード（`sys_persona_bootstrap_commit`）は未初期化 Bot ホーム初回限定。
  - 同一ペルソナの事後内省は直列化され、ユーザー手編集と競合時は `conflict_pending` で安全保留。
  - `review -> done` での実装者自己承認は `EPERM: SEGREGATION_OF_DUTIES_VIOLATION` で拒否。
  - デーモン再起動時、`in_progress` カードは自動再開暴走を防ぐため `paused` へ安全降格。
  - `_fm_agent_os/growth_revert` は `[growth:*]` コミットのみ対象とし、競合時は `jj revert --onto` 2 段階ステージングにより本線を汚染せず `ECONFLICT` で安全中止。
- **MCP トランスポート・機能範囲**: Ring 1 `agent_mcp_hub` により `stdio` および `Streamable HTTP`（4 層 SSRF 防御・JSON/SSE・`MCP-Protocol-Version`/`Mcp-Session-Id`・`HTTP DELETE`）に対応します。非推奨の旧 HTTP+SSE（`"sse"`）は非対応（`EINVAL: UNSUPPORTED_MCP_TRANSPORT`、ACP `mcpCapabilities: {"http": true, "sse": false}`）、MCP Resources / Prompts / Sampling および Web UI MCP 管理パネルは後続移管です。`mcp_hub` の `call_tool` は Ring 2 承認必須（承認署名 `'svc:mcp_hub:call_tool:<server>:<tool>'` 隔離）・Ring 3／グループ／相談／Bootstrap／Retrospective 非公開です。
- **Decisions 評価・選別（Ring 1 `agent_decision`）の範囲・境界**: テキスト＋静止画（PNG / JPEG / WebP）のみ対応し、音声入力および `DirtySwap` / Hook V2 追加内部連携は後続移管、新規 `LlmProviderId` 追加・CLI `/decision` スラッシュコマンド・Web Workbench 専用管理 UI パネルは対象外です。既存 6 プロバイダ（`local-ollama`, `ollama-cloud`, `openrouter`, `openai`, `gemini`, `openai-compat`［`systemone`/`openai_decisions` 2 方言］）に対応し、`nous-portal` / `opencode-go` は 0 HTTP Fail-Fast 拒否とします。`.agent_os/models.json` `"decision"` 未設定または資格情報不足時は `0 tok`・0 HTTP を保証し、消費トークン・コストは `QuotaLedger` にのみ計上してメイン会話 `ContextPager` トークンアンカー（`recordActualPromptTokensAnchor`）は一切更新しません。`Conference` / `Growth` 内部配線は `ServiceHostRuntime.decisionEvaluationPort` 経由で未設定 0 HTTP・障害時完全 Fail-Open を保証します。
- **Web ワークベンチ公開範囲**: `acp_kanban_app` はローカルループバック（`127.0.0.1`）専用。外部公開やマルチテナント運用は対象外。
- **サブプロセス実行制限と Heartbeat**:
  - `maxWallTimeMs` 既定 10 分 / 最大 60 分、`maxSteps` 既定 32 / 最大 128、`heartbeatTimeoutMs` 既定 5 分 / 最大 10 分（超過時 `HEARTBEAT_TIMEOUT` / `exitCode: 124`）。
  - `sys_wait` タイムアウト（既定 2 分 / 最大 10 分）時は非破壊で `running` スナップショットを返却。親ターン終了時の未完了子は `PARENT_TURN_ENDED` で自動回収。
- **プロンプトキャッシュ・推論強度の適用条件**:
  - 最小トークン閾値未満のプロンプトはプロバイダ仕様上キャッシュ対象外。Gemini 明示キャッシュはストレージ課金が発生するため終了時に自動 `DELETE`（`GEMINI_EXPLICIT_CACHE=false` で無効化可）。
  - Gemini 2.5 系（`thinkingBudget` 整数指定）は統一推論強度の対象外（Gemini 3+ の `thinkingLevel` のみ対象）。
- **外部スキルマウントとペルソナ更新のタイミング**: `--skills-dir` ルート構成はデーモン起動時に確定。Bot ホーム内の手編集によるスキル・ペルソナ更新は `/reload` または次セッションで反映され、Web ワークベンチのプロファイル設定タブ（`_fm_agent_os/persona_create` / `persona_update`）からの更新時は自動で `context_reload` が実行されて無再起動反映される（実行中 Run の `SKILL.md` スナップショットは不変）。

---

## 6. 技術調査・計画ドキュメント

より詳細な実測知見や設計履歴は以下を参照してください。

- 技術調査・実測リファレンス索引: [docs/cheatsheet/index.md](./cheatsheet/index.md)
  - [LLM プロバイダ・キャッシュ実測知見](./cheatsheet/llm_providers_and_cache.md) / [拡張プロバイダ](./cheatsheet/llm_providers_extended.md) / [推論強度・ACP `thought_level`](./cheatsheet/llm_reasoning_effort.md) / [画像入力（Vision Multimodal）Wire・コンテナ処理](./cheatsheet/llm_vision_multimodal.md) / [LLM Decisions / System One API（プロバイダ別 Wire・設定・セキュリティ知見）](./cheatsheet/llm_decisions_api.md)
  - [ACP プロトコル仕様・拡張境界](./cheatsheet/acp_protocol.md)
  - [Dart AOT `Isolate`・コンテキストページング](./cheatsheet/dart_isolate_and_context_paging.md)
  - [Web 調査・SSRF 防御・`SKILL.md`](./cheatsheet/web_research_ssrf_and_skills.md)
  - [Jujutsu 並列ワークスペース・多親マージ・Stacked Changes](./cheatsheet/jj_workspace_merge_and_stacked.md)
  - [MCP・シグナル・Supervisor・Dirty Swap](./cheatsheet/mcp_and_supervisor_signals.md)
  - [`.jj/repo` 同一性・セッション永続 Resume](./cheatsheet/personas_skills_and_session_resume.md)
  - [Bot＆カンバン統合ワークベンチ境界](./cheatsheet/bot_kanban_workbench_boundaries.md)
  - [Ring 1 ツール露出方式（`direct` vs `discoverable`）比較計測](./cheatsheet/ring1_tool_exposure_benchmarks.md)
- 開発プラン一覧: [docs/plan_index.md](./plan_index.md)
