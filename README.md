# FM Agent OS

Windows 上で動作する、**防波堤カーネル内蔵・Jujutsu (`jj`) ネイティブのマルチプロセス＆マルチワークスペース対応コーディングエージェント OS** です。

### 主な機能

- **保護リング・権限分離・隔離実行**: 保護リング（Ring 0 / Ring 2 / Ring 3）、Capability（`CapRight.requestApproval` によるカーネル承認要求権管理・`CapRight.skillGrow` による内省専用スキル/記憶成長権分離含む） / Quota 会計、VFS（`/workspace`・`/skills`）多層 Path ACL（`deniedSubpaths` / `readOnlySubpaths`、`withSkillsMount` / `withWorkspaceHostRoot` / `boundTask` 単調継承、シンボリックリンク・NTFS ジャンクション迂回遮断）と SHA-256 CAS 付きファイル編集、Win32 Job Object による外部コマンド隔離実行、セッション単位の `.agent_os/exec_policy.json` 直接実行許可・サブプロセス承認オプトイン設定（Ring 3 既定オフ、`workspace_worker`/`conflict_resolver` 限定オプトイン、明示的 `sys_request_approval`＋Stage 4 暗黙承認の両立、`allow_always` 当該 PID 内限定、並列承認 FIFO 直列化、共通ハードガード維持）、Pre/Post Hook。
- **マルチペルソナ・3 運用モード・5 階層スキル・コンテキスト合成・`context inspect` 診断**:
  - モード A（`--bot-home` 未指定の従来単体コーディングエージェント、100% 後方互換）、モード B（代表 Bot：`--bot-home <dir>`）、モード C（サブ Bot：`--bot-home <dir> --persona <id>`）の 3 運用モードを提供。`.jj/repo` 実体同一性判定により Bot ホーム派生ワークスペースでの代表 `AGENTS.md` 誤読を防止。
  - `PersonaManifest` 抽出＋6 スロット `ContextAssembler`（前処理・トランケート・Segment 2 劣化通知・キャッシュ世代管理）、5 階層スキル探索（First-Win・CSpace 権限フィルタ一貫適用・Run 内本文スナップショット固定・利用追跡）、`ModelResolver` 6 段階優先順＋`ModelPolicy` 強制、`ReasoningEffortResolver` 6 段階優先順（`turnOverride > sessionSelected > cliExplicit > personaPreferred > daemonDefault > none`）、LLM 通信ゼロのオフライン `acp_cli_client context inspect`（および ACP `_fm_agent_os/context_inspect` / REPL `/context`）診断に対応。
- **自律成長（永続バックグラウンド内省）・Bootstrap 誕生モード**:
  - 親ターン終了（`PARENT_TURN_ENDED`）から独立した永続バックグラウンドジョブキュー（`.agent_os/jobs/`）、決定論的 `TrajectoryDistiller`（摩擦抽出・秘密マスク）、`CapRight.skillGrow` 限定の 7 種スキル/記憶システムコール＋Kernel Validator（CSpace 昇格禁止・サイズ上限・類似度乱立ガード・統計自動保護）、隔離 `ws-retro-<jobId>` での `RetrospectiveRunner` と `[growth:<personaId>]` 自動統合・`tentative -> verified` 自動昇格、および未初期化 Bot ホーム（`SOUL.md` 不在）の Bootstrap（誕生）モード（`sys_persona_bootstrap_commit` → `[genesis:default]` 確定・通常モード自動遷移）を実装。
- **常駐アクター・プロバイダ別優先度実行キュー・構造化停止＆再起動またぎ永続 Resume**:
  - `SessionKey(personaId, contextId)` による `ActorSessionManager`、プロバイダ別並列度セマフォ＋`sys_llm_chat` ステップ境界優先割り込み（`ProviderExecutionQueue`：ローカル/互換既定 `1`・クラウド既定 `4`）、構造化停止（`StopReason.needsInput` / `blocked` / `replanRequired`、`sys_request_input` / `sys_report_blocked`）と `agent_os_daemon.exe` プロセス再起動をまたぐ永続 Suspend / Resume（`.agent_os/sessions/` JSONL・暗号署名非破壊マスク）を実装。
- **`jj` ネイティブトランザクション・並列ワークスペース・Stacked Changes**:
  - `jj` Copy-on-Write トランザクションと `WorkspaceWorker` による独立 `jj workspace`（セッション横断一意命名 `ws-<sessionShort>-p<pid>` / `ws-retro-<jobId>` 等・無名 `Change ID`・Pub Workspaces オフライン解決・終了時自動クリーンアップ）、`.jj/repo` 実体単位の共有ロック `JjRepositoryLockRegistry`＋単一 `JjDriver._mutex` 直列化による `jj op log` 一本道維持、同一ペルソナ内省直列化および手編集競合時 `conflict_pending` 安全保留。
  - 多親マージ（`sys_jj_merge`）・機械可読な競合検査（`sys_jj_conflicts`）・未解消誤 `squash` 防止（`ECONFLICT` ガード）・専任 `ConflictResolver` 子ワーカーによる非停止解消＆単一親平坦化（`sys_jj_integrate`）。
  - Stacked Changes（`sys_task_stack`）によるタスク積層（`c_A -> c_B`）＆親タスク修正時の自動リベース・`workspace update-stale` 自動追従。
- **マルチプロセス制御・Heartbeat・Supervisor 自動回復**:
  - Dart `Isolate` 有界 IPC・権限単調減少・シグナル制御（`sys_kill`: `SIGSTOP` 協調サスペンド / `SIGCONT` 追加制約注入再開 / `SIGKILL` プロセスツリー＆一時ワークスペース一括回収）。
  - `ProcessSupervisor` 自動回復（異常終了・タイムアウト・フォーマット崩壊時の汚染ワークスペース破棄＋クリーン再試行／`fallbackModel` 切替・クオータ保存則維持）。
  - サブプロセス上限拡張（`maxWallTimeMs` 既定 10 分 / 最大 60 分、`maxSteps` 既定 `32` / 最大 `128`）、ホスト側 Heartbeat 監視（`heartbeatTimeoutMs` 既定 5 分 / 最大 10 分、無進行時 `HEARTBEAT_TIMEOUT` 終了、`SIGSTOP`・`waitingApproval` 承認待ち連動タイマー一時停止）、非破壊 `sys_wait` タイムアウト（`running` スナップショット返却・再 `sys_wait` / `sys_kill` 可能）、ACP `_fm_agent_os/processes`・CLI `/ps` 進捗表示。
- **コンテキストページング・Dirty Page Swap・プロンプトキャッシュ自動最適化**:
  - Prefix 保持コンテキストページングおよび Dirty Page Swap（Turn Group 原子単位での `.agent_os/swap/` 秘密マスク退避＋決定論的構造化 `SummaryPage` 圧縮・`sys_mem_pagein` 再展開、`--max-context-tokens` 上限キャップ対応）。
  - 計 7 LLM プロバイダ対応・プロンプトキャッシュ自動最適化・統一推論強度制御（`ReasoningEffort`）：OpenRouter / Nous Portal 向けトップレベル `cache_control: {"type": "ephemeral"}` 自動付与・Sticky Routing（`x-session-id` / `session_id`）・SSE `delta.reasoning_details` 正規化マージ（OpenRouter は App Attribution 既定ヘッダ `HTTP-Referer` / `X-Title`・`X-OpenRouter-Title: fm-agent-kernel` 送出）、OpenAI `prompt_cache_key` 付与、Gemini `v1beta/cachedContents` 明示的 Context Caching（Segment 0 自動キャッシュ・TTL 延長・終了時 `DELETE`・透過フォールバック）、`LeadAgent` ターン集計（`turnSummary`）の全ステップキャッシュ合算・`dynamicContextSummary` Prefix 維持・`[Context Page Directory]` 差分ワンショット安定コミット通知・大コンテキスト連続キャッシュミス警告（`PromptCacheMissMonitor` / `[WARN:CacheMiss]`）・子プロセス固有 `sessionUuid` 引き回しに加え、共通 7 段階（`off` / `minimal` / `low` / `medium` / `high` / `xhigh` / `max`）＋未指定 `default` による推論強度制御（未指定時ペイロード完全不変、モデル切替時の抽象値保持＋送信時最近傍自動シフト、Gemini 3+ `thinkingLevel`［2.5 系非対象］、Ollama `off -> think: false` ＆ `/api/show` `thinking.values` 解決、サブエージェント継承・`sys_spawn` 上書き・`PersonaManifest`・`StackedTask`・`BoardCard` 連携）に対応。
- **永続カンバンボード・職務分掌・二階層実行予算・ペルソナ間連携**:
  - カンバンカード永続化（モード B/C: `<botHome>/board/cards/<cardId>/card.md`、モード A: `<cwd>/.agent_os/kanban/cards/<cardId>.json`）、`/workspace/board` 書込保護（`artifacts/` 例外許可）、終了時ワークスペース保持とデーモン再起動整合復元（`in_progress -> paused` 安全降格・Stacked 親子差分復元・`stale working copy` 自動回復）。
  - カーネル強制の職務分掌ガード（`implementedByPersonaIds` 自動記録・実装者自身による `review -> done` 自己承認を `EPERM: SEGREGATION_OF_DUTIES_VIOLATION` で拒否、差し戻し上限到達時の `needs_input` 自動エスカレーション）。
  - 二階層実行予算（カード内親子 `QuotaLedger` 保存則を維持しつつ代表 Bot 調整予算とカード予算 `CardBudget`／相談ミニバケットを分離、`uncachedPromptTokens` 監視および超過時 `EDQUOT: UNCACHED_TOKEN_QUOTA_EXCEEDED` による `needs_input` 停止）。
  - ペルソナ間連携 3 システムコール（Read-Only・再帰禁止の `sys_ask_persona`、非同期カード投入の `sys_dispatch_card`、職務分掌付き状態遷移の `sys_board_transition`）、内部 `BoardEventBus` による自律ディスパッチ、`review -> done` / 差し戻し連動のスキル成熟度昇格・内省結線（パス限定 `[growth:*]` コミット）。
- **外部連携・無菌室 Web 調査・ACP サーバー / CLI / 3 ペイン統合ローカル Web ワークベンチ**:
  - 無菌室 `WebResearcher`（SSRF 完全遮断）、外部 `SKILL.md` `/skills` マウント、`stdio` MCP クライアント（ACP `mcpServers` / CLI `--mcp-server` 対応、Segment 0 固定スキーマによる Prefix キャッシュ保護、Ring 2 承認ゲート連携・資格情報秘匿・終了時回収）。
  - ACP v1 `stdio` サーバー（`agent_os_daemon.exe`：`configOptions` `category: "thought_level"` による推論強度切替・`session/prompt` `_meta["fm_agent_os/reasoningEffortOverride"]`・`session/update._meta['fm_agent_os/actor']` によるルート純度維持アクター識別、`_fm_agent_os/{board_event,team_event,growth_event,permission_cancelled}` 通知、および `persona_{list,inspect}` / `board_{list,create,transition,answer_input}` / `growth_{timeline,revert}`［`jj revert --onto` 2 段階無競合保護］ / `skill_promote_shared` / `context_{inspect,reload}` / `reflect` / `skills_list` / `session_resume` 等の `_fm_agent_os/*` ワークベンチ RPC 拡張対応）、対話 CLI（`acp_cli_client.exe`：`--reasoning-effort`・`/effort` 対応）、`127.0.0.1` 限定・外部 URL ゼロ・同一オリジン CSRF 保護付きの Pure-Wire ローカル HTTP/WS 仮 Bot＆カンバン統合 Web アプリ（`acp_kanban_app`：`--bot-home` / `--reasoning-effort` 対応 3 ペイン統合 UI、`dart run` ＆ 単体 `build/acp_kanban_app.exe` 両対応、モード A 後方互換）を同梱。

---

## 1. パッケージ構成

Pub Workspaces（ルート [pubspec.yaml](./pubspec.yaml)）により、厳密な有向非巡回依存グラフ（`agent_wire <- agent_kernel <- agent_domain <- agent_drivers <- agent_runtime <- agent_acp` および `agent_workbench -> agent_wire`）を持つ以下の **7 パッケージ** で構成されています。

| パッケージ | 責務 | 主なコンポーネント |
| :--- | :--- | :--- |
| [`packages/agent_wire`](./packages/agent_wire/pubspec.yaml) | エンジン非依存の通信・共通 Wire 基盤（`path` 依存のみ・外部通信/FFI 依存ゼロ） | `JsonRpcPeer`（NDJSON フレーミング・BOM 処理・ID 戦略・`stdout` 単一境界）、`WireAsyncMutex`、`SecretRedactor`（`[D-817] §5.3` 暗号署名バイト保護・ソートキャッシュ）、`CommandSplitter`、`McpServerSpec` / `McpEnvVar`、`ReasoningEffort` wire 定数、`SharedDaemonLauncher`（6 階層親遡及探索） |
| [`packages/agent_kernel`](./packages/agent_kernel/pubspec.yaml) | Ring 0 TCB カーネルコア（ホスト書込・外部通信・FFI・`agent_domain` 依存ゼロ） | `SyscallGate` / `ApprovalTicketSyscalls`、`ApprovalGate`、`ProcessControlBlock` / `ProtectionRing`（Ring 0/2/3）・`ProcessProfile` / `SpawnSpec` / `ChildHeartbeatSnapshot`、Capability（`CapRight.skillGrow` 含む） / `QuotaLedger`（`uncachedPromptTokens` 監視含む）、`VfsNamespace`（多層 Path ACL・`/workspace`・`/workspace/board` 保護＆`artifacts/` 例外・`/skills`）、`ExecutionPriority`、`ReasoningEffort`、`ContextPager` / `PageTable` / `DirtyPageSwapper`（`memory/*` 分割）、`BoundedMailbox`、`SkillRegistry`、`SyscallHook` / `LlmHook` / `TxHook`、Canonical IR、`SyscallArgsReader` / `JsonMapReader`、`IoPayloadCapper`（`PayloadSpillBackend` 抽象化）、`AuditLogger`（`AuditLogSink` 抽象化） |
| [`packages/agent_domain`](./packages/agent_domain/pubspec.yaml) | 純粋上位ドメインモデル層（`dart:io`・ドライバ・ランタイム依存ゼロ） | イミュータブル `BoardCard` / `BoardStateMachine`（職務分掌・差し戻し上限） / `CardBudget`、`StackedTaskNode` / `StackedTaskStatus`、`PersonaManifest`、`ContextAssembler`（6 スロット合成）、`StopReason`、`ExecutionRoots`、`SessionKey`、`SkillMaturityEvaluator` |
| [`packages/agent_drivers`](./packages/agent_drivers/pubspec.yaml) | OS・VCS・LLM・Web・MCP・Skill・Board・監査シンク・Hook・永続ストアの具体ドライバ | `HostFsDriver`（5 分割・`CasFileEditor` 共有）、`JjDriver`（6 分割・`JjCliRunner` 唯一 `jj` 実行層・単一 `_mutex` 直列化・`JjRepositoryIdentity` / `JjRepositoryLockRegistry`・多親マージ・First-Class Conflicts・`squash` / `op restore`）、`LlmHttpTransport` / `LlmSseDecoder` / `ProviderEndpointRegistry` / `OllamaMetadataClient` / `LlmChatSyscallExecutor` / 7 プロバイダドライバ / `LlmRouter` / `ReasoningEffortMapper` / `ProviderExecutionQueue` / `LlmEnvLoader` / `ModelCatalogService` / `ModelsConfigLoader`、`PersonaContextLoader`、`ContextWindowResolver`、`WorkspacePageFreshnessChecker`、`ExecPolicyConfigLoader` / `SysExecClassifier` / `Win32JobExecDriver`、`OllamaWebSearchBackend` / `WebFetchDriver`（`SsrfGuard` + `HtmlMarkdownExtractor`）、`McpStdioClient`（`JsonRpcPeer` 委譲）、`SkillDirectoryLoader` / `SkillMutationDriver` / `SkillTelemetryUpdater` / `SharedSkillPromoter` / `GrowthRevertDriver`、`BoardCardStore`、`BackgroundJobStore` / `SessionSnapshotStore`、`FileAuditLogSink` / `FilePayloadSpillBackend`、`AntiGitHabitGuardHook` |
| [`packages/agent_runtime`](./packages/agent_runtime/pubspec.yaml) | ユーザー空間ランタイム・単一 DAG 台帳・コンパイル時配線 | `LeadAgent`（ReAct ループ・構造化停止）、`ModelResolver` / `ReasoningEffortResolver`、`LlmRuntimeFactory` / `SessionContextCompiler` / `KernelBootstrapConfig`（構造化＋完全 `copyWith`） / `KernelBootstrap`、`MemoryTurnRecorder`、`ActorSessionManager`、`PersonaInspectionService` / `TaskBoundTurnRunner` / `ProcessSignalDispatcher`、`WorkspaceTaskLedger`（単一 SSOT DAG 台帳） / `BoardCoordinator` / `BoardEventBus` / `PersonaBoardSyscalls`、`StackedTaskManager`（`WorkspaceTaskLedger` ファサード）、`TrajectoryDistiller` / `RetrospectiveRunner` / `BackgroundJobScheduler`、`IsolateWorkerHost`（5 分割） / `ChildIsolateBootstrap` / `SubAgentWorker`、`ProcessSupervisor`、`AgentPrompts`（[`agent_prompts.dart`](./packages/agent_runtime/lib/src/prompts/agent_prompts.dart)） |
| [`packages/agent_acp`](./packages/agent_acp/pubspec.yaml) | ACP v1（JSON-RPC 2.0 over `stdio`）サーバー・対話 CLI クライアント | `AcpServer`（`server/*` 4 ドメイン RPC ハンドラ分割・`AcpRpcParams`） / `AcpApprovalHandler` / `AcpEventMapper`、`bin/agent_os_daemon.dart`、`bin/acp_cli_client.dart`（`cli/*` 4 分割 `AcpCliRunner`・スラッシュコマンド・ANSI 描画・承認/stdin ルーター・`context inspect` 診断） |
| [`packages/agent_workbench`](./packages/agent_workbench/pubspec.yaml) | Pure-Wire ローカル Web 仮 Bot＆カンバン統合ワークベンチ（エンジン層非依存・`agent_wire` のみ依存） | `bin/acp_kanban_app.dart`、`KanbanServer`（`127.0.0.1` 限定・CSRF 保護・WS 差分更新） / `KanbanAcpBridge` / `KanbanCliRunner`、実 Web UI アセット（`web/{index.html,styles.css,js/*.js}`）＋決定論的埋め込み生成スクリプト（`tool/embed_web_assets.dart` → `lib/src/kanban_ui_assets.dart`） |

### 実装済みシステムコール（全 45 種）

- **Read-Only 探索（6 種）**: `sys_glob`, `sys_grep`, `sys_read_lines`, `sys_jj_status`, `sys_jj_log`, `sys_jj_diff`
- **CAS 編集・`jj` トランザクション・多親マージ／競合統合（10 種）**: `sys_edit_block`, `sys_write_file`, `sys_tx_begin`, `sys_tx_describe`, `sys_tx_squash`, `sys_tx_rollback`, `sys_jj_merge`, `sys_jj_conflicts`, `sys_jj_integrate`, `sys_task_stack`
- **隔離コマンド実行（1 種）**: `sys_exec`（Win32 Job Object 内で実行）
- **LLM 推論（1 種）**: `sys_llm_chat`（実効コンテキスト窓解決・プロバイダ別優先度実行キュー・ページング・Dirty Page Swap・Pre/Post `LlmHook` 統合）
- **仮想コンテキストメモリ（1 種）**: `sys_mem_pagein`（退避済み Clean Page / Dirty Swap / `sys_skill_read` の再展開）
- **マルチプロセス・有界 IPC・シグナル制御（6 種）**: `sys_spawn`, `sys_wait`, `sys_exit`, `sys_send`, `sys_recv`, `sys_kill`
- **ユーザー承認要求（1 種）**: `sys_request_approval`（`CapRight.requestApproval` 保持プロセス向け事前検証＋ワンタイム承認チケット発行）
- **構造化停止（2 種・永続 Suspend 対応）**: `sys_request_input`, `sys_report_blocked`
- **ペルソナ間連携・カンバン制御（3 種）**: `sys_ask_persona`（同期 Read-Only・再帰禁止相談）、`sys_dispatch_card`（カード起票＋`BoardEventBus` 非同期投入）、`sys_board_transition`（職務分掌・差し戻し上限エスカレーション付き状態遷移）
- **外部 Web 読取（2 種・無菌室 `WebResearcher` 専用）**: `sys_web_search`, `sys_web_fetch`
- **外部スキル参照（2 種・Read-Only `/skills`）**: `sys_skill_list`, `sys_skill_read`
- **スキル・記憶成長（7 種・`CapRight.skillGrow` 保持の内省フェーズ専用）**: `sys_skill_noop`, `sys_skill_create`, `sys_skill_patch`, `sys_skill_consolidate`, `sys_skill_propose_shared`, `sys_memory_journal_append`, `sys_memory_consolidate`
- **ペルソナ誕生（1 種・未初期化 Bot ホーム Bootstrap モード専用）**: `sys_persona_bootstrap_commit`
- **`stdio` MCP クライアント連携（2 種・Ring 2 専用）**: `sys_mcp_list_tools`, `sys_mcp_call`

---

## 2. 前提ツールと環境セットアップ

### 必須ツール（動作確認済み環境）

- **OS**: Windows 11 (64-bit) — `sys_exec` が Win32 Job Object FFI（`kernel32.dll`）を使用
- **`mise` + Dart SDK**: `3.14.1`（[mise.toml](./mise.toml) で `dart = "3.14.1"` を指定、パッケージ要件 `^3.10.0`）
- **Jujutsu (`jj`)**: `0.47.1`（`0.46.0` 互換・colocated リポジトリ・`--ignore-working-copy` / `--at-op` / `workspace add --no-colocate` / `update-stale` 対応）

### LLM 接続先・Web 検索 API キー・外部スキル設定

1. **Local Ollama**
   - [mise.toml](./mise.toml) で既定値 `OLLAMA_HOST = "http://192.168.0.5:11434/v1"` が設定されています（未指定時の既定は `http://localhost:11434`、起動時 `--ollama-url` で上書き可）。
   - `OllamaDriver` は `/v1` サフィックスや `0.0.0.0` / `[::]` を自動的に正規化し、ネイティブ `/api/chat`（NDJSON ストリーム）へ接続します。実効コンテキスト窓は `/api/ps` → `/api/show` の順に解決します（`--max-context-tokens` で上限キャップ可）。
2. **外部 / 互換 LLM プロバイダ・Web 検索 API キー（任意：利用する機能のみ設定）**
   - 計 7 プロバイダ（`local-ollama`, `ollama-cloud`, `openrouter`, `openai`, `gemini`, `nous-portal`, `openai-compat`）に対応しています。
   - リポジトリ配下の `.agent_os/.env`（またはプロセス環境変数）に、利用するプロバイダの環境変数を設定します（未設定のプロバイダは自動的に無効扱いになります）。
     ```dotenv
     OPENROUTER_API_KEY=<your_openrouter_api_key>
     OLLAMA_API_KEY=<your_ollama_cloud_api_key>
     OPENAI_API_KEY=<your_openai_api_key>
     GEMINI_API_KEY=<your_gemini_api_key>          # または GOOGLE_API_KEY
     NOUS_API_KEY=<your_nous_portal_api_key>
     OPENAI_COMPAT_BASE_URL=http://127.0.0.1:8080/v1
     OPENAI_COMPAT_API_KEY=<optional_compat_api_key> # 任意
     ```
   - `OLLAMA_API_KEY` は Ollama Cloud および `sys_web_search` の標準バックエンド（`https://ollama.com/api/web_search`）で共用されます。`sys_web_fetch` は API キー不要です。
   - `LlmEnvLoader` は **1. プロセス環境変数 → 2. `<sessionCwd>/.agent_os/.env` → 3. `<botHome>/.agent_os/.env`（モード B/C 時） → 4. `<Directory.current>/.agent_os/.env`** の優先順で読み込み、登録された秘密値は `AuditLogger` / `SecretRedactor` により出力・ログ上で `<REDACTED>` へ自動マスクされます。また `sys_exec` 子プロセスおよび外部 MCP サーバー環境からは秘密環境変数が除去されます。
   - `.agent_os/.gitignore`（`*`）はセッション初期化時に自動生成され、`.env`・監査ログ・退避ファイル・一時ワークスペース（`.agent_os/ws/`）・Swap（`.agent_os/swap/`）を VCS 追跡対象から除外します。
   - **プロンプトキャッシュ自動最適化と関連環境変数**:
     - **OpenRouter / Nous Portal**: 全モデルで `x-session-id` ヘッダおよび `session_id` ボディによる Sticky Routing を送信し、`anthropic/` 系および Qwen 明示キャッシュ対象モデル（`qwen/qwen3-coder-flash`, `qwen/qwen3.7`, `qwen/qwen3.5`, `qwen/qwen3-max`, `qwen/qwen-plus`, `qwen/qwen-turbo`）にはトップレベル `cache_control: {"type": "ephemeral"}` を自動付与します。推論モデルの SSE `delta.reasoning_details` は `(index, type, id, format)` 単位で正規化マージしてエコーバックします。また OpenRouter では既定で App Attribution ヘッダ（`HTTP-Referer: https://github.com/rerofumi/fm-agent-kernel`、`X-Title` / `X-OpenRouter-Title: fm-agent-kernel`）を送出します（コンストラクタ引数で明示上書き・抑止可）。
     - **OpenAI 直接 API**: セッション単位で `prompt_cache_key` を自動付与します。
     - **Gemini 直接 API（明示的 Context Caching）**: `v1beta/cachedContents` により Segment 0（`systemInstruction` + `tools`）を既定で自動キャッシュ化します（最小トークン閾値: Flash 系 `1,024` / Pro 系 `2,048`、認証は `x-goog-api-key` ヘッダのみ・`?key=` 禁止、TTL 自動延長および終了時 `DELETE`、閾値未満・失敗時は通常の非キャッシュ経路へ透過フォールバック）。以下の環境変数（プロセス環境変数または `.agent_os/.env`）で挙動を制御できます。
       ```dotenv
       GEMINI_EXPLICIT_CACHE=true               # 既定 true。false / 0 / off / no で無効化
       GEMINI_EXPLICIT_CACHE_TTL_SECONDS=300    # 既定 300 秒（許容範囲 60..3600 秒）
       ```
     - **マルチステップ集計・Prefix 保護・連続キャッシュミス警告**: `LeadAgent` のマルチステップターン結果（`AgentTurnResult.usage` / ACP `turnSummary`）は全ステップの `cachedTokens`・`cacheWriteTokens` を合算して `cacheHitRate` を算出します。また `dynamicContextSummary` の Step 1 同一表現コミットおよび `[Context Page Directory]` の差分ワンショット安定コミット通知により、STALE / 退避 Clean Page 存在下でも Prefix の単調伸長を維持し、Ring 3 子プロセス（`SubAgentWorker`）は子固有の `sessionUuid` を引き回します。さらに `PromptCacheMissMonitor` が大コンテキスト（既定 `16,384` tokens 以上）での連続キャッシュミス（既定 3 回連続、以後 5 回間隔）を検知した際、推論を中断せず `llm_io.jsonl`・ACP `usage_update._meta["fm_agent_os/llmTelemetry"]["cacheMissWarning"]`・CLI `[WARN:CacheMiss]` へ警告を通知します。
   - **統一推論強度（Reasoning Effort）のプロバイダ別マッピング**:
     - 共通 7 段階（`off < minimal < low < medium < high < xhigh < max`）＋未指定 `default` に対応し、**未指定時は全 7 プロバイダで reasoning/thinking キーを一切出力しません**（現行動作を 100% 維持）。
     - モデルやプロバイダを切り替えてもセッション／カード上の抽象指定値は保持され、送信直前に対象モデルがサポートする最近傍段階へ自動シフト（同距離時は低側へ丸め）します。OpenAI Responses（`reasoning.effort`、非 reasoning モデルは省略）、OpenRouter（`reasoning.effort`、既知 `openai/*`・`google/gemini-3+*` サブファミリのゼロ HTTP シフト対応）、Gemini 3+（`generationConfig.thinkingConfig.thinkingLevel`、2.5 系 `thinkingBudget` 非対象）、Ollama（`off -> think: false`、`/api/show` `thinking.values` 10 分キャッシュ解決＋boolean-only モデルのサイレント思考オフ回避）、Nous Portal / `openai-compat`（明示指定時のみ `reasoning_effort`）に対応します。
3. **モデル一覧の自動取得と `.agent_os/models.json` による制御（任意）**
   - 起動時に 1 回のみ、有効なプロバイダから並列にチャット対応モデル一覧を自動取得してメモリキャッシュします（埋め込み・音声・画像等の非チャットモデルは自動除外され、一部プロバイダが未到達・タイムアウトしても他プロバイダの起動は継続します）。
   - `<sessionCwd>/.agent_os/models.json`（不在時は `<botHome>/.agent_os/models.json` → `<Directory.current>/.agent_os/models.json`）でプロバイダごとの有効化・自動取得抑止・手動許可モデル・`baseUrl`・最大同時リクエスト数（`maxConcurrentRequests`、省略時はローカル/互換 `1`・クラウド `4`）を制御できます（`.agent_os/` 配下のため VFS 保護によりエージェントのファイルツールからは遮断されます）。
     ```json
     {
       "providers": {
         "local-ollama": { "enable": true, "autoFetch": true, "models": ["gemma4:12b"] },
         "openrouter": { "enable": true, "autoFetch": false, "models": ["anthropic/claude-sonnet-4"] },
         "openai-compat": { "enable": true, "autoFetch": true, "baseUrl": "http://127.0.0.1:8080/v1", "models": [] }
       }
     }
     ```
   - `enable: false` で当該プロバイダを無効化、`autoFetch: false` で起動時 API 呼び出しを抑止して `models` リストのみ許可します（リスト外モデルは `EINVAL` で拒否）。
   - 既定モデル（`local-ollama/gemma4:12b`）が無効またはリスト外になった場合は他モデルへ自動フォールバックせずエラー停止するため、`--model <providerId>/<modelName>` の明示指定が必須です。
4. **外部 `SKILL.md` ディレクトリと 5 階層スキル探索（任意）**
   - モード A（`--bot-home` 未指定）では **1. `--skills-dir <path>`（複数指定可・指定順） → 2. 環境変数 `AGENT_OS_SKILLS_DIR`（Windows は `;` 区切り） → 3. `<cwd>/.agent_os/skills`** の優先順で `<skill>/SKILL.md` をスキャンし、Read-Only の `/skills` へマウントします（同名スキルは先指定優先）。
   - モード B / C（`--bot-home` 指定）では、ペルソナ固有スキル → 共有スキル（`<botHome>/shared/skills`）→ 外部プロジェクトスキル（`<cwd>/.agents/skills` / `<cwd>/.agent_os/skills`）→ `--skills-dir` → `AGENT_OS_SKILLS_DIR` の 5 階層 First-Win 探索・CSpace 権限フィルタ・Run 内本文スナップショット固定を自動適用します。
   - `required_capabilities` を省略した一般的な既存 `SKILL.md` も、追加特権なし・権限昇格ゼロでそのままマウント可能です。
5. **`.agent_os/exec_policy.json` による `sys_exec` 直接実行許可・サブプロセス承認オプトイン設定（任意）**
   - ビルトイン既定の `dart test` / `dart analyze` / `dart format --output=none` に加え、任意の直接実行コマンドを承認なしで即時実行できるよう設定できます。あわせて、既定オフの Ring 3 サブプロセスユーザー承認権（`CapRight.requestApproval`）のセッションオプトインも構成できます。
   - **1. `<sessionCwd>/.agent_os/exec_policy.json` → 2. `<Directory.current>/.agent_os/exec_policy.json` → 3. ビルトイン既定**の優先順で読み込み、セッション単位で不変保持してプロンプト・ツールスキーマへ反映します（`.agent_os/` 配下のため VFS 保護によりエージェントのファイルツールからは `EACCES: PROTECTED_INTERNAL_PATH` で遮断）。
     ```json
     {
       "allow": [
         {
           "command": "v",
           "allowedSubcommands": ["test", "check-md", "fmt"],
           "maxTimeoutMs": 180000
         },
         {
           "command": "mise",
           "allowedArgPrefixes": [["exec", "--"], ["run"]],
           "maxTimeoutMs": 300000
         },
         {
           "command": "cargo",
           "maxTimeoutMs": 300000
         }
       ],
       "allowSubprocessUserApproval": true,
       "subprocessApprovalProfiles": ["workspace_worker"]
     }
     ```
   - `command` はパス区切り・ドライブレター・空白・メタ文字を含まない実行ファイル名を指定します（`.exe`/`.cmd`/`.bat`/`.ps1`/`.com` および末尾ドットは反復正規化）。`allowedSubcommands`（第 1 引数制限）または `allowedArgPrefixes`（先頭引数トークン列制限）を省略した場合は任意の安全な引数リストを許可し、`maxTimeoutMs` の既定は `120000`（許容範囲 `100..600000`）です。
   - `allowSubprocessUserApproval`（既定 `false`）を `true` にすると、`workspace_worker` / `conflict_resolver` プロファイルへ既定で `CapRight.requestApproval` を付与できます（`subprocessApprovalProfiles` を併記すると対象プロファイルを絞り込み可能。`explorer` / `web_researcher` は指定しても Fail-Closed で除外されます）。また、`sys_spawn(allowUserApproval: true)` で子プロセス単位の明示オプトインも可能です。
   - 構文不正や未知キー・不正値を含む場合は **Fail-Closed** で警告出力のうえ当該ルールまたはファイル全体を無効化して既定へフォールバックします。またシェル実行ファイル（`cmd`, `powershell`, `pwsh`, `sh`, `bash`, `wsl` 等）・生 `git`/`jj`（`--` 後続含む）・ネットワークコマンド（`curl`, `wget`, `iwr` 等）・シェルメタ文字・`/workspace` 外や保護パスへの引数・`workingDir` 指定は共通ハードガードにより設定・承認オプトインで上書きできず拒否されます。
   - Ring 3 子プロセス（`workspace_worker` / `conflict_resolver`）でも許可コマンドは承認不要で即時実行でき、`/workspace/...` 仮想パス引数（`--out=/workspace/...` 形式含む）は隔離ワークスペース基準の相対パスへ自動解決されます。

---

## 3. ビルド・テスト手順

リポジトリルートで `mise` 経由で実行します。

```powershell
# 1. 依存解決（初回または変更時）
mise exec -- dart pub get

# 2. 静的解析
mise exec -- dart analyze

# 3. Web UI 実アセット（packages/agent_workbench/web/**）の埋め込み同期確認
mise exec -- dart run packages/agent_workbench/tool/embed_web_assets.dart --check
# Web UI アセット編集後の再生成:
# mise exec -- dart run packages/agent_workbench/tool/embed_web_assets.dart

# 4. 全 7 パッケージ自動テスト（mise run test でも実行可）
mise exec -- dart test packages/agent_wire/test packages/agent_kernel/test packages/agent_domain/test packages/agent_drivers/test packages/agent_runtime/test packages/agent_acp/test packages/agent_workbench/test

# 5. ネイティブ実行ファイル（AOT .exe 全 3 本）ビルド
mise run build

# 個別にビルドする場合:
# mise run build:daemon
# mise run build:cli
# mise run build:kanban
```

- ビルドされた `build/agent_os_daemon.exe`、`build/acp_cli_client.exe`、`build/acp_kanban_app.exe` は、`dart` / `mise` が `PATH` に含まれない環境でも単体で動作します。
- 自動テストはリポジトリルートから実行してください（シェルに `GEMINI_API_KEY` / `OPENROUTER_API_KEY` / `OLLAMA_API_KEY` / `AGENT_OS_SKILLS_DIR` を設定している場合、クリーンな隔離環境で実行すると外部環境変数の干渉を避けられます）。

---

## 4. 最小実行例と操作ガイド

### 対話 REPL（CLI クライアント）の起動と 3 運用モード

対象となる `jj` リポジトリ（`.jj` ディレクトリが存在するリポジトリ）を指定して起動します。

```powershell
# モード A（従来単体コーディングエージェント：--bot-home 未指定、100% 後方互換）
build\acp_cli_client.exe --daemon build\agent_os_daemon.exe --cwd <jj_repo> --model local-ollama/qwen3.8:27b --skills-dir C:\path\to\skills

# モード B（代表 Bot：未初期化時は SOUL.md 不在を自動検知して Bootstrap 誕生モードで起動）
build\acp_cli_client.exe --daemon build\agent_os_daemon.exe --bot-home <bot_home_jj_repo> --cwd <target_jj_repo> --context-id chat:main --default-model local-ollama/gemma4:12b

# モード C（サブ Bot：--bot-home 配下の profiles/<id> ペルソナを指定）
build\acp_cli_client.exe --daemon build\agent_os_daemon.exe --bot-home <bot_home_jj_repo> --persona reviewer --cwd <target_jj_repo> --context-id review:pr-1

# 中断・サスペンド済みセッションの再起動後 Resume
build\acp_cli_client.exe --daemon build\agent_os_daemon.exe --bot-home <bot_home_jj_repo> --cwd <target_jj_repo> --resume-session <sessionId>
```

### オフライン診断（`context inspect`・LLM 通信ゼロ）

起動前にコンテキスト 6 スロット・`.jj/repo` 同一性判定・5 階層スキル解決結果・`ModelResolver` 6 段階選択結果・`ReasoningEffortResolver` 解決結果と実効モデル向けシフト予測値を、LLM / 外部 HTTP 通信を一切行わずに検査できます。

```powershell
build\acp_cli_client.exe context inspect --bot-home <bot_home_jj_repo> --persona reviewer --cwd <target_jj_repo> --reasoning-effort high --json
```

- `--daemon` を省略した場合、`acp_cli_client.exe` と同ディレクトリの `agent_os_daemon.exe` または `build\agent_os_daemon.exe` を自動探索します。
- `agent_os_daemon.exe` 単体を Zed 等の ACP v1 クライアントから直接起動する場合も `--bot-home <path>` / `--default-model <provider>/<model>` / `--reasoning-effort <level>` / `--skills-dir <path>` / `--mcp-server <spec>` / `--max-context-tokens <n>` / `--model` / `--ollama-url` / `--max-steps` / `--max-syscalls` / `--system-file` を指定できます。
- モデルは `<provider>/<model>` 形式で指定します（例：`local-ollama/gemma4:12b`, `openrouter/openai/gpt-4o-mini`, `ollama-cloud/gpt-oss:120b`, `openai/gpt-4o-mini`, `gemini/gemini-2.5-flash`, `nous-portal/Hermes-3-Llama-3.1-70B`, `openai-compat/<model>`）。

### ローカル Web 仮 Bot＆カンバン統合ワークベンチ（`acp_kanban_app`）の起動

`acp_kanban_app` は `agent_os_daemon` へ ACP v1 `stdio` で接続する Pure-Wire ローカル HTTP/WebSocket サーバーアプリです（`127.0.0.1` ループバック限定・外部 URL ゼロ・同一オリジン CSRF トークン保護・`dart run` 開発起動および単体 AOT `build\acp_kanban_app.exe` の両対応）。

```powershell
# モード B/C（仮 Bot＆カンバン 3 ペイン統合ワークベンチ：dart run 起動）
mise exec -- dart run packages/agent_workbench/bin/acp_kanban_app.dart --bot-home <bot_home_jj_repo> --cwd <target_jj_repo> --port 8765 --model local-ollama/gemma4:12b

# モード B/C（単体 AOT .exe 起動：--cwd 省略時は --bot-home を作業対象として使用）
build\acp_kanban_app.exe --bot-home <bot_home_jj_repo> --port 8765 --default-model local-ollama/gemma4:12b

# モード A（従来単体リポジトリカンバン：--bot-home 未指定、100% 後方互換）
build\acp_kanban_app.exe --daemon build\agent_os_daemon.exe --cwd <jj_repo> --port 8765 --model local-ollama/gemma4:12b
```

- 起動すると `KANBAN_READY url=http://127.0.0.1:<port>/` を標準出力に出力し、既定でローカルブラウザを開きます（`--port 0` で空きポート自動割当、`--no-open-browser` でブラウザ自動起動を抑止）。`--daemon` 省略時は、`dart run` 実行時に開発スクリプト `packages/agent_acp/bin/agent_os_daemon.dart` を優先解決し、単体 `acp_kanban_app.exe` 実行時は隣接 `agent_os_daemon.exe` を優先解決します。
- ブラウザ上の **3 ペイン統合 Web ワークベンチ UI** から以下を操作できます：
  1. **Bot Chat & Team Room**: 未初期化 Bot ホームの Bootstrap（誕生）確定、代表 Bot および `@<personaId>` メンション対話、アクター識別（`personaId` / `contextId` / `runPhase`）付き WebSocket ストリーム表示（カード自律実行中もチャット入力をブロックしません）。
  2. **Kanban Task Board**: 永続カード作成・編集・Stacked Changes 依存積層（`parentTaskId`）、職務分掌ガード付き状態遷移、差し戻しエスカレーション／`needs_input` 回答による再起動またぎ Resume、モデル切替・セッション／カード単位の推論強度（Reasoning Effort）切替、ワーカーの `SIGSTOP`/`SIGCONT`/`SIGKILL`、Ring 2 およびオプトイン子プロセスの承認応答（1 回許可 / 常に許可 / 拒否の 3 選択肢）、`jj diff` 確認、連鎖シャットダウン。
  3. **Persona & Growth Timeline**: ペルソナ一覧・詳細・スキル成熟度（`tentative` / `verified`）確認、`verified` 個人スキルの `shared/skills/` 共有昇格（`[growth:shared]`）、成長履歴確認と並行カード無傷の 2 段階安全打ち消し（`growth_revert`）。

### REPL スラッシュコマンド

| コマンド | 動作 |
| :--- | :--- |
| `/model` / `/models` | 現在の選択モデルと既定モデル一覧を表示 |
| `/model <provider>/<model>` | `session/set_config_option` により同一セッション内でモデルを即時切替（小窓モデル切替時は自動で Clean Page を縮小、保持中の推論強度は維持） |
| `/effort` / `/effort <level\|default>`（エイリアス `/reasoning`） | 引数なしでセッション選択値・実効解決値・選択肢一覧を表示。値指定時は `session/set_config_option`（`thought_level`）で推論強度を即時切替（`default` でセッション選択をクリア） |
| `/rollback [opId]` | `_fm_agent_os/tx_rollback`（`sys_tx_rollback`）で開始前または指定 `opId` へ一発復元（監査ログは保持） |
| `/status` | セッション ID・モデル・推論強度（選択値・実効解決値・採用レイヤ）・`jjChange` / `jjOp`・トランザクション状態・累計トークン数を表示 |
| `/cancel` | 実行中ターンへ `session/cancel` 通知を送信（ターン実行中の `Ctrl+C` でも同様に中断） |
| `/ps` | 稼働中のプロセスツリー（`pid`, `profile`, `state`, `model`, `ws`, `change` および Heartbeat 進捗 `step`/`idle`）を表示（ACP `_fm_agent_os/processes` 連携） |
| `/pause`（または `/stop`） | 稼働中ワーカーへ `SIGSTOP` を送信して協調サスペンドゲートで一時凍結 |
| `/resume [msg]`（または `/cont [msg]`） | 一時凍結中のワーカーへ `SIGCONT` を送信して再開（`[msg]` 指定時は追加方針を Segment 1 末尾へ注入） |
| `/kill [pid]` | 指定 `pid`（省略時は全稼働子ワーカー）へ `SIGKILL` を送信し、プロセスツリーと一時 `jj workspace` を一括回収 |
| `/stack list` / `create` / `edit` / `sync` | Stacked Changes タスクツリーの一覧・作成・編集・`workspace update-stale` 自動リベース同期を実行 |
| `/diff [revOrTaskId]` | 指定リビジョンまたはタスクの `jj diff` を表示 |
| `/context [--json]` | 現行セッションのコンテキスト 6 スロット・スキル解決・モデル選択・推論強度解決＆シフト予測結果を診断表示（ACP `_fm_agent_os/context_inspect` 連携） |
| `/reload` | ペルソナ定義・5 階層スキルを再読込してコンテキスト世代を更新（ACP `_fm_agent_os/context_reload` 連携） |
| `/skills` | 現在のセッションで利用可能な 5 階層スキル一覧・成熟度（`tentative` / `verified`）・権限状態を表示（ACP `_fm_agent_os/skills_list` 連携） |
| `/growth` | ペルソナの成長履歴（`[growth:<personaId>]` / `[genesis:*]` コミット・内省ジョブ状態）を表示（ACP `_fm_agent_os/growth_timeline` 連携） |
| `/reflect [wait]` | 現在のペルソナに対するバックグラウンド事後内省を手動起動（`wait` 指定時は完了まで同期待機。ACP `_fm_agent_os/reflect` 連携） |
| `/answer <text>` | 構造化停止（`needs_input` 等）でサスペンド中のセッションへ回答を投入して再開（ACP `_fm_agent_os/session_resume` 連携） |
| `/permission <policy>` | 承認ポリシーを動的変更（例: `interactive`, `allow_once`, `allow_always`, `reject_once`） |
| `/help` | コマンド一覧を表示 |
| `/quit`（または `/exit`） | `stdin` を閉じてデーモンをクリーン終了 |

### CLI オプション一覧

- **共通・エージェント制御**:
  - `--cwd <path>` (`-c`): 対象 `jj` リポジトリパス（既定: `acp_kanban_app` で `--bot-home` 指定時は `--bot-home`、未指定時はカレントディレクトリ）
  - `--bot-home <path>`: Bot ホーム（`.jj` リポジトリ）パス。指定時はモード B（代表 Bot／3 ペイン統合ワークベンチ）、`--persona` 併記時はモード C（サブ Bot）で起動
  - `--persona <id>`: `<bot-home>/profiles/<id>` 配下のサブペルソナ ID（モード C、`acp_cli_client.exe`）
  - `--context-id <id>`: `SessionKey(personaId, contextId)` による永続セッション識別用論理コンテキスト ID（`acp_cli_client.exe`）
  - `--resume-session <sessionId>`: ディスク上の永続スナップショット（`.agent_os/sessions/`）からサスペンド済みセッションを起動時に復元（`acp_cli_client.exe`）
  - `--daemon <path>`: `agent_os_daemon.exe` の明示パス（存在しない場合は Fail-Closed で終了コード `64`）
  - `--model <provider>/<model>` (`-m`): 初期モデル指定（最優先レイヤー）
  - `--default-model <provider>/<model>`: ペルソナ・CLI 明示指定がない場合のフォールバック既定モデル（`agent_os_daemon` / `acp_cli_client` / `acp_kanban_app` 共通）
  - `--reasoning-effort <level>`: 起動時の推論強度指定（`default` / `off` / `minimal` / `low` / `medium` / `high` / `xhigh` / `max`、`agent_os_daemon` / `acp_cli_client` / `acp_kanban_app` 共通。不正値は `stderr` 出力・終了コード `64` で Fail-Closed 終了）
  - `--ollama-url <url>` / `--max-steps <n>` / `--max-syscalls <n>` / `--skills-dir <path>`（複数指定可、先指定優先）
  - `--max-context-tokens <n>`: セッション共通の実効コンテキスト窓上限（Dirty Page Swap / Clean Page 退避閾値のテストや長尺制御に使用）
  - `--mcp-server <spec>`: `stdio` MCP サーバーを登録（複数指定可。JSON オブジェクトまたは `"name=command [args...]"` 形式）
  - `--permission-policy <policy>`: `interactive`（既定） / `allow_once` / `allow_always` / `reject_once` / カンマ区切りシーケンス / ルール指定（例: `squash=reject_once,exec=allow_once`）
- **`acp_cli_client.exe` 専用**:
  - `--batch-commands <file_or_lines>`: 入力プロンプト／スラッシュコマンドを記載したファイルパスまたは複数行文字列（複数指定可）
  - `--fail-on-error`: いずれかのターンまたはスラッシュコマンドが失敗した場合に終了コード `1` で終了
  - `--no-color` / `--verbose` (`-v`)
- **`acp_kanban_app.exe` 専用**:
  - `--port <n>`: ループバック HTTP ポート（既定 `8765`、`0` で空きポート自動割当）
  - `--no-open-browser`: 起動時の自動ブラウザ起動を抑止

### 監査ログ・出力退避・Swap・永続ジョブ／セッション保存先

セッションごとにターゲットリポジトリ（`<cwd>`）または Bot ホーム（`<botHome>`）の `.agent_os/` 配下へ記録されます。

- `<cwd>/.agent_os/logs/<sessionId>/syscalls.jsonl`: 全システムコールのプロセス帰属（`pid`, `parentPid`, `ring`）・引数要約・承認判定（`ALLOWED` / `APPROVED_BY_USER` / `DENIED_BY_USER` / `HOOK_BLOCKED`）・`jjOpId`・所要時間の監査ログ
- `<cwd>/.agent_os/logs/<sessionId>/llm_io.jsonl`: 各 LLM 呼び出しのプロセス帰属・トークン数・`cachedTokens`・`cacheHitRate`・`cacheMissWarning`・推論強度テレメトリ（`requestedReasoningEffort`, `effectiveReasoningEffort`, `reasoningEffortShifted`）・ページング／Swap 統計（`effectiveWindowTokens`, `evictedPagesInStep`, `swappedDirtyPagesInStep`, `residentCleanPages`, `stalePagesCount`）・`costMicroUsd`・`ttftMs` 等のテレメトリ
- `<cwd>/.agent_os/io_spill/<sessionId>/`: `IoPayloadCapper`（既定 200 行 / 16,384 UTF-8 bytes）超過時の全文退避ファイル
- `<cwd>/.agent_os/swap/<sessionId>/`: Dirty Page Swap 退避ファイル（秘密マスク済み全文）
- `<botHome>/.agent_os/jobs/`: 親ターン終了から独立して実行・再起動回復される永続バックグラウンド内省ジョブキュー
- `<botHome>/board/cards/<cardId>/card.md`: モード B/C の永続カンバンカード定義（YAML Frontmatter＋本文。`/workspace/board` 配下はエージェントの直接書込から VFS Read-Only 保護され、`cards/<cardId>/artifacts/` のみ例外許可）
- `<cwd>/.agent_os/kanban/cards/<cardId>.json`: モード A（`--bot-home` 未指定）の永続カンバンカード定義（`.agent_os/.gitignore` により対象リポジトリの VCS 非追跡）
- `<root>/.agent_os/sessions/`: 構造化停止およびデーモン再起動をまたぐ永続 Suspend / Resume 用セッションスナップショット（JSONL・暗号署名非破壊の選択的秘密マスク適用）

---

## 5. 既知の制約・仕様境界

- **プロセス階層・権限分離**:
  - プロセス階層深さは `1`（Ring 2 `LeadAgent` → Ring 3 子プロセス）に固定されています。
  - `Explorer` / `WebResearcher` は Read-Only（または `/workspace` 権限ゼロ）かつ `CapRight.requestApproval` 無条件禁止（TTY 独占）です。`WorkspaceWorker` / `ConflictResolver` は独立 `jj workspace`（`.agent_os/ws/<pid>`）内でのみ編集可能で、`CapRight.requestApproval` は既定オフ（`sys_spawn(allowUserApproval: true)` または `.agent_os/exec_policy.json` による明示オプトイン時のみ付与）です。
- **MCP トランスポート範囲**:
  - 本番バイナリの MCP クライアントは **`stdio` トランスポート** を実装しています（リモート `Streamable HTTP` / 旧 `SSE` は対象外）。`sys_mcp_call` は Ring 2 承認ゲートを必須とし、Ring 3 子プロセスからは既定非公開です。
- **ローカル Web カンバン GUI の公開範囲**:
  - `acp_kanban_app.exe` は開発機ローカルループバック（`127.0.0.1`）専用であり、外部ホスト（`0.0.0.0`）公開や認証付きマルチテナント運用は対象外です。
- **Workspace ⊕ Net 隔離と `sys_web_fetch` 制約**:
  - `/workspace` 権限を持つ `LeadAgent` / `WorkspaceWorker` から `sys_web_search` / `sys_web_fetch` を直接実行することはできません（無菌室 `WebResearcher` 子プロセスへの委譲が必須）。
  - `sys_web_fetch` は本番バイナリに SSRF 緩和・バイパスオプションを持たず、公開 IP のテキスト系 MIME（ストリーミング受信上限 `2 MiB`）のみ取得します（ヘッドレスブラウザ非同梱のため JS 描画専用 SPA は対象外）。
- **マルチペルソナ権限境界・内省隔離・Bootstrap・永続 Resume**:
  - 通常タスク実行中の `LeadAgent` および Ring 3 子プロセス（全 4 プロファイル）には `CapRight.skillGrow` は付与されません（`sys_skill_*` / `sys_memory_*` の 7 種成長システムコールは隔離 `ws-retro-<jobId>` 上の `RetrospectiveRunner` のみに限定され、非保持時は `EPERM` 拒否）。
  - Bot ホーム内タスクフェーズでは他ペルソナの記憶・日誌（`profiles/<other>/MEMORY.md`, `profiles/<other>/journal`）が `deniedSubpaths`、人格・記憶・スキル資産（`WORKSPACE.md`, `SOUL.md`, `AGENTS.md`, `MEMORY.md`, `skills`, `shared/skills`, `profiles`）が `readOnlySubpaths` として強制され、シンボリックリンク・NTFS ジャンクションや `boundTask`（`stack_*`）ワークスペース切替・スキル再マウントを通じても迂回・脱落しません。
  - 未初期化 Bot ホーム（`SOUL.md` 不在）での Bootstrap（誕生）モードと `sys_persona_bootstrap_commit` は初回初期化限定であり、初期化済み Bot ホームに対する再実行は `EPERM` で拒否されます。
  - 同一ペルソナの事後内省は直列化され、ユーザーの手編集と競合した場合は自動強制上書きせず `conflict_pending` として安全保留されます。
  - プロバイダ別並列度（`ProviderExecutionQueue`）の既定上限はローカル/互換 2 プロバイダ（`local-ollama`, `openai-compat`）が `1`、クラウド 5 プロバイダ（`openrouter`, `openai`, `gemini`, `ollama-cloud`, `nous-portal`）が `4` です（`.agent_os/models.json` の `maxConcurrentRequests` で上書き可能）。
- **永続カンバン・職務分掌・二階層予算・ペルソナ間連携・成長打ち消し**:
  - モード B/C では `/workspace/board` 配下を VFS Read-Only 保護し（`/workspace/board/cards/*/artifacts` のみ例外許可）、エージェントのファイル編集ツールによる `card.md` や `implementedByPersonaIds` の直接改ざんを `EACCES` で遮断します。
  - `review -> done` 遷移は純粋ドメイン層（`agent_domain`）の `BoardStateMachine` で検査され、`implementedByPersonaIds` に含まれる実装ペルソナ自身の承認は `EPERM: SEGREGATION_OF_DUTIES_VIOLATION` で拒否されます。差し戻し回数が上限（`maxReworks`）または再計画上限（`maxReplans`）に達した場合は自動的に `needs_input` へエスカレーションします。
  - デーモン再起動時は未完了カードの隔離ワークスペースを保持したまま `jj workspace list` と突合し、中断時点で `in_progress` だったカードは安全のため自動的に `paused` へ降格復元します（自動再開暴走を防止）。
  - カード実行は独立セッション上の `CardBudget` に計上され（代表 Bot の調整予算を減算しません）、`uncachedPromptTokens` 等の予算上限超過（`EDQUOT: UNCACHED_TOKEN_QUOTA_EXCEEDED` 等）時はカードを `needs_input` へ停止します。`sys_ask_persona` は Read-Only・再帰禁止・独立ミニバケットで動作します。
  - `_fm_agent_os/growth_revert` は `[growth:*]` コミットのみを対象とし、`jj revert --onto` 2 段階ステージングにより後続パッチと競合する際は本線を一切汚染せず `ECONFLICT` で安全中止します。またスキル自動昇格・共有昇格はパス限定 `jj commit` により本線 `@` の未コミット `card.md` を巻き込みません。
- **外部スキルマウントのタイミング**:
  - 外部 `--skills-dir` のルート構成はデーモン起動時に確定します（モード B/C の Bot ホーム内スキルやペルソナ定義の更新は `/reload` または次セッション起動時に反映され、実行中 Run 内の `SKILL.md` 本文スナップショットは不変保持されます）。
- **`--cwd <別repo>` 指定時の `.env` 参照仕様**:
  `acp_cli_client.exe` / `acp_kanban_app.exe` で `--cwd <target_repo>` を指定すると、子プロセス `agent_os_daemon.exe` は `<target_repo>` を作業ディレクトリ（`workingDirectory: cwd`）として起動されます。そのため、別リポジトリを対象として OpenRouter / Ollama Cloud / Ollama Web Search を利用する場合は、**親プロセスの環境変数に `OPENROUTER_API_KEY` / `OLLAMA_API_KEY` を設定する**か、**`<target_repo>/.agent_os/.env` にキーを配置**してください。
- **OS 依存性**: `sys_exec` のプロセス隔離およびタイムアウト時子孫プロセス一括強制終了は Windows（Win32 Job Object FFI）専用です。単発コマンドの実行タイムアウト上限は `600,000`ms（10 分）です。
- **サブプロセス実行制限・Heartbeat・非破壊 `sys_wait`**:
  - `sys_spawn` の実行上限は `maxWallTimeMs` 既定 `600,000`ms（10 分）／最大 `3,600,000`ms（60 分）、`maxSteps` 既定 `32`／最大 `128`、無進行検知 `heartbeatTimeoutMs` 既定 `300,000`ms（5 分）／最大 `600,000`ms（10 分）です。無進行タイムアウト超過時は `HEARTBEAT_TIMEOUT` (`ETIMEDOUT`, `exitCode: 124`) で強制終了します。
  - `SIGSTOP` サスペンド中および `waitingApproval` 承認待ち中は壁時計タイマーと Heartbeat タイマーの双方を一時停止し、解除後に残余時間から再開します（`SIGSTOP` と承認待ちの競合時も安全に合成制御されます）。
  - `sys_wait`（`timeoutMs` 既定 `120,000`ms / 最大 `600,000`ms）のタイムアウト時は子プロセスを kill せず `running` 配列（`ChildRunningSnapshot` と `heartbeat` を含む）を返却し、後続の `sys_wait` / `sys_kill` を継続できます。未完了の子を残したまま親ターンが終了した場合は `PARENT_TURN_ENDED` で自動回収されます。
- **承認ゲート（`CapRight.requestApproval`）と Hook 制約**:
  - `sys_tx_squash`・`sys_mcp_call` および一般の `sys_exec` はユーザー承認（`WAITING_APPROVAL`）を要求します（自動許可はビルトインの `dart test` / `dart analyze` / `dart format --output=none`、および `.agent_os/exec_policy.json` で許可され共通ハードガードを通過した直接実行コマンドのみ）。
  - 承認要求権は `CapRight.requestApproval` で管理され、Ring 2 `LeadAgent`（`pid == 1`）は標準保持、Ring 3 子プロセスは既定オフです。`sys_spawn(allowUserApproval: true)` または `.agent_os/exec_policy.json` の `allowSubprocessUserApproval` / `subprocessApprovalProfiles` により `workspace_worker` / `conflict_resolver` に限りオプトインでき、保持プロセスは明示的 `sys_request_approval`（事前検証＋ワンタイム承認チケット）と Stage 4 暗黙承認の両方を利用できます（非保持時の Stage 4 は `EPERM: TTY_MONOPOLY_DENIED`）。
  - 並列実行される子プロセスからの承認要求は `ApprovalGate` が FIFO 直列化し、待機中の個別キャンセル時は即時解除して ACP `_fm_agent_os/permission_cancelled` 通知で CLI / Kanban の保留表示をクリアします（ACP `session/request_permission` の `_meta` に `pid` / `processName` / `profile` / `requestId` を付与）。`allow_always` は当該 PID 内限定であり、他子 PID・親 PID・Supervisor 再試行後の新 PID へは波及しません。
  - `AntiGitHabitGuardHook` および Ring 3 共通ハードガードにより、`sys_exec` 経由の生 `git` / `jj` コマンド実行（`mise exec -- git ...` 等の `--` 経由を含む）・シェル実行ファイル・メタ文字・ネットワークコマンド・ワークスペース外／保護パス指定は承認オプトイン有無にかかわらず無条件拒否されます（`sys_jj_*` / `sys_tx_*` を使用してください）。
- **プロンプトキャッシュの適用条件**:
  - プロンプト長が各プロバイダ／モデルの最小トークン閾値（例: OpenAI / Gemini Flash `1,024`、Gemini Pro `2,048`、Anthropic Haiku 4.5 `4,096` 等）未満の場合は、仕様上キャッシュ対象外（`cachedTokens: 0`）となります。
  - Gemini 明示的 Context Caching はキャッシュ保持時間に応じたストレージ課金が発生するため、セッション終了時に自動で `DELETE` クリーンアップを実行します。無効化したい場合は `GEMINI_EXPLICIT_CACHE=false` を設定してください。
- **推論強度（Reasoning Effort）の適用条件・制約**:
  - 未指定（`null` / `default`）時は全 7 プロバイダで reasoning/thinking キーを送信しません。モデル別対応段階に差がある場合はエラー拒否せず、抽象値を保持したまま送信時に最近傍対応値（同距離は低側）へ自動シフトします。
  - Gemini 2.5 系（`thinkingBudget` 整数指定）は対象外であり、Gemini 3+ 系の `thinkingLevel` のみを対象とします。
  - クラウド 5 プロバイダ（OpenAI / OpenRouter / Gemini / Ollama Cloud / Nous Portal）の推論強度パラメータは公式一次資料とモック HTTP テストで検証済みですが、有償実機ライブ API 疎通は自動テスト対象外です（残リスクと確認条件は [docs/cheatsheet/llm_reasoning_effort.md](./docs/cheatsheet/llm_reasoning_effort.md) §5 を参照）。

---

## 6. 関連ドキュメント

- 技術調査・実測リファレンス索引: [docs/cheatsheet/index.md](./docs/cheatsheet/index.md)
- LLM プロバイダ・キャッシュ実測知見: [docs/cheatsheet/llm_providers_and_cache.md](./docs/cheatsheet/llm_providers_and_cache.md)
- 拡張 LLM プロバイダ仕様・実測知見: [docs/cheatsheet/llm_providers_extended.md](./docs/cheatsheet/llm_providers_extended.md)
- ACP プロトコル仕様・拡張境界: [docs/cheatsheet/acp_protocol.md](./docs/cheatsheet/acp_protocol.md)
- Dart AOT `Isolate`・コンテキストページング実測知見: [docs/cheatsheet/dart_isolate_and_context_paging.md](./docs/cheatsheet/dart_isolate_and_context_paging.md)
- Web 調査・SSRF 完全遮断・`SKILL.md` 実測知見: [docs/cheatsheet/web_research_ssrf_and_skills.md](./docs/cheatsheet/web_research_ssrf_and_skills.md)
- Jujutsu 並列ワークスペース・多親マージ・Stacked Changes 実測知見: [docs/cheatsheet/jj_workspace_merge_and_stacked.md](./docs/cheatsheet/jj_workspace_merge_and_stacked.md)
- MCP クライアント・シグナル・Supervisor・Dirty Swap 実測知見: [docs/cheatsheet/mcp_and_supervisor_signals.md](./docs/cheatsheet/mcp_and_supervisor_signals.md)
- Jujutsu `.jj/repo` 同一性解決・セッション JSONL 永続 Resume・`E3` 純粋性境界実測知見: [docs/cheatsheet/personas_skills_and_session_resume.md](./docs/cheatsheet/personas_skills_and_session_resume.md)
- マルチペルソナ Bot＆カンバン統合ワークベンチ境界・実測知見: [docs/cheatsheet/bot_kanban_workbench_boundaries.md](./docs/cheatsheet/bot_kanban_workbench_boundaries.md)
- LLM 推論強度（Reasoning Effort）・ACP `thought_level` 仕様知見: [docs/cheatsheet/llm_reasoning_effort.md](./docs/cheatsheet/llm_reasoning_effort.md)
- プラン一覧: [docs/plan_index.md](./docs/plan_index.md)
