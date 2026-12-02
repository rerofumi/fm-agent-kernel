# 42_spec_phase2_core_and_splits — Phase 2 詳細設計（初期化・ドライバ共通化・God クラス分割・レガシー撤去）

- 親仕様書: [40_specification.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/40_specification.md)
- 対象要求: `REQ-01` 〜 `REQ-05`（確定合意 `B-03` 含む）
- 定義する設計ID: `[D-1301]` 〜 `[D-1315]`

---

## 1. `REQ-01`: ランタイム初期化・コンテキスト合成・モデル解決の一本化

D-1301: `LlmRuntimeFactory` と `model_resolver.dart` 分離による 7 プロバイダ・ルータ構築一本化
- **対応 REQ**: `REQ-01`
- **変更対象ファイル**:
  - 新規 `packages/agent_runtime/lib/src/model_resolver.dart`（`packages/agent_runtime/lib/src/process_runner.dart` 先頭 L10〜L471 に定義されている `ModelPolicyValidator`, `ModelResolutionLayer`, `ModelResolutionDetail`, `ModelResolver` および `ReasoningEffortResolutionLayer`, `ReasoningEffortResolutionDetail`, `ReasoningEffortResolver` を独立モジュールへ分離し、`packages/agent_runtime/lib/agent_runtime.dart` から export して既存公開 API 互換を維持する。なお `ModelIdentifier` は `packages/agent_kernel/lib/src/llm_driver.dart` に留まり、`persona_manifest.dart` は純粋マニフェスト型として Phase 3 `[D-1320]` で `packages/agent_domain` へ移動する）
  - 新規 `packages/agent_runtime/lib/src/bootstrap/llm_runtime_factory.dart`（`lib/agent_runtime.dart` から export）
  - 更新 `packages/agent_runtime/lib/src/process_runner.dart`, `packages/agent_runtime/lib/src/kernel_bootstrap.dart`, `packages/agent_runtime/lib/src/retrospective_runner.dart`
- **構造と IF**:
  ```dart
  class LlmRuntimeBundle {
    const LlmRuntimeBundle({
      required this.envLoader,
      required this.modelPolicy,
      required this.router,
      required this.contextWindowResolver,
      required this.ollamaMetadataClient,
      required this.ownedDrivers,
    });
    final LlmEnvLoader envLoader;
    final ModelPolicy modelPolicy;
    final LlmRouter router;
    final ContextWindowSource contextWindowResolver;
    final OllamaMetadataClient ollamaMetadataClient;
    final List<LlmDriver> ownedDrivers;
    Future<void> dispose();
  }
  ```
  - `LlmRuntimeFactory.build(...)` が `KernelBootstrap.create` と `RetrospectiveRunner._resolveRouter` の唯一の構築経路となる。
  - **設定乖離の完全解消**:
    1. `modelPolicy` 未注入時は `ModelsConfigLoader(sessionCwd: workspaceHostRoot, agentHomeDir: agentHomeDir).load()` を評価して `ModelPolicy(..., explicitOpenAiCompatBaseUrl: openAiCompatBaseUrl)` を構築する。
    2. `LocalOpenAiCompatDriver` と `ContextWindowResolver` の `openAiCompatBaseUrl` には必ず `effectivePolicy.resolveOpenAiCompatBaseUrl()` を渡す（現行 `RetrospectiveRunner._resolveRouter` の `.agent_os/models.json` `baseUrl` 無視バグを解消）。
    3. `OllamaDriver.local` / `OllamaDriver.cloud` の両方に `keepAlive` と共有 `OllamaMetadataClient`（`[D-1305]`）を一貫注入する（現行 `RetrospectiveRunner` の `keepAlive` 欠落を解消）。
    4. 7 プロバイダ（`local-ollama`, `ollama-cloud`, `openrouter`, `openai`, `gemini`, `nous-portal`, `openai-compat`）の登録と `dispose()` 時の `GeminiDriver` 明示キャッシュ `DELETE` 解放を一括管理する。

D-1302: `SessionContextCompiler` による Segment 0・CSpace・スキーマ合成と再読込失効規則
- **対応 REQ**: `REQ-01`
- **変更対象ファイル**:
  - 新規 `packages/agent_runtime/lib/src/bootstrap/session_context_compiler.dart`
  - 更新 `packages/agent_runtime/lib/src/kernel_bootstrap.dart`, `packages/agent_runtime/lib/src/context_inspection_service.dart`
- **構造と IF**:
  - `SessionContextCompiler.compile(...)` は以下の 3 経路で完全共有される純粋オフライン合成器（HTTP 通信ゼロ）とする:
    1. `KernelBootstrap.create`（初回起動）
    2. `KernelBootstrap.reloadContext`（`_fm_agent_os/context_reload` / スキル学習反映）
    3. `ContextInspectionService.inspect`（オフライン `context inspect` 診断）
  - **乖離修正契約**:
    - Lead CSpace 合成を単一メソッド `SessionContextCompiler.buildLeadCSpace({required int stage, required SessionRunPhase runPhase, ...})` に集約し、`stage == 1` でも `KernelBootstrap.create` と同じ `CapRight.memManage` 付与規則を適用する（現行 `context_inspection_service.dart` の `CapRight.memManage` 欠落を修正）。
    - ツールスキーマ構築を `SessionContextCompiler.buildLeadToolSchemas(...)` に集約し、`ContextInspectionRequest` に `bool enableStructuredStopSyscalls = true`（Mode A の既定値と一致）を持たせることで、Mode A の `sys_request_input` / `sys_report_blocked` スキーマ有無と推定トークン数が本番起動と 1 トークン単位で一致する。
  - **状態失効と再合成規則**:
    - 失効トリガ: (a) 明示的 `reloadContext()` 呼び出し、(b) `growth_revert` / `skill_promote_shared` による `ActorSessionManager.reloadActiveSessionsForBotHome`、(c) アイドル閾値超過後の再開。
    - 失効時の動作: 5 階層 `SkillDirectoryLoader` と `PersonaContextLoader` をディスクから再走査して `SkillRegistry` スナップショットと Segment 0（`ContextAssembler` 6 スロット）を再合成し、`snapshotGeneration` を `+1` 単調増加させる。プロンプト実行中（`isPromptActive == true`）のセッションは途中ステップで Segment 0 Prefix キャッシュを壊さないよう `markPendingContextUpdates` で保留し、次ターン開始境界で再合成する。

D-1303: `KernelBootstrapConfig` の関心別値オブジェクト構造化と完全 `copyWith`
- **対応 REQ**: `REQ-01`
- **変更対象ファイル**:
  - 新規 `packages/agent_runtime/lib/src/bootstrap/bootstrap_config.dart`（`kernel_bootstrap.dart` から分離・re-export）
  - 更新 `packages/agent_runtime/lib/src/actor_session_manager.dart`, `packages/agent_runtime/lib/src/board_coordinator.dart`, `packages/agent_acp/lib/src/acp_server.dart`
- **構造と IF**:
  - 60 超のフラット設定項目を以下の不変サブ設定値オブジェクトへ関心別に整理する:
    - `WorkspaceRootsConfig`（`workspaceHostRoot`, `agentHomeDir`, `personaId`, `executionRoots`, `jjWorkspaceName`, `jjWorkspaceRoot`, `initialJjTxContext`, `jjExecutable`）
    - `ModelRuntimeConfig`（`startupModel`, `startupFallbackModel`, `startupReasoningEffort`, `ollamaBaseUrl`, `ollamaKeepAlive`, `openAiCompatBaseUrl`, `maxContextTokens`, `modelPolicy`, `llmDriver`, `llmRouter`, `contextWindowResolver`）
    - `QuotaAndStepConfig`（`stage`, `maxStepsPerTurn`, `maxSyscallsPerTurn`, `maxTotalTokens`, `maxWallTimeMs`, `maxChildProcesses`, `contextReloadIdleThreshold`）
    - `McpAndSkillsConfig`（`skillsDirs`, `skillsDirEnv`, `mcpServers`, `mcpManager`, `execPolicy`）
    - `RuntimeCollaboratorsConfig`（`repoLockRegistry`, `providerExecutionQueue`, `boardCoordinator`, `stackedTaskManager`, `hooks`, `llmHooks`, `txHooks`, `approvalHandler`, `enableStructuredStopSyscalls`, `onTeamEvent`, `clock`）
  - 既存テスト・呼び出し元の破壊を防ぐため、`KernelBootstrapConfig({...})` の名前付きファクトリ／コンストラクタ互換ゲッタを維持しつつ、**全フィールドを網羅する単一 `copyWith(...)`** を提供する。`ActorSessionManager._cloneConfigWithHooks` や `AcpServer._customizeBootstrapConfig` の手書き部分コピーを廃止し、すべて `config.copyWith(...)` に統一する（フィールド脱落バグの根絶）。

---

## 2. `REQ-02`: LLM ドライバ共通トランスポート・SSE・Ollama 二重通信解消

D-1304: `LlmHttpTransport`・共通 SSE デコーダ・`ProviderEndpointRegistry`・互換認証統合
- **対応 REQ**: `REQ-02`
- **変更対象ファイル**:
  - 新規 `packages/agent_drivers/lib/src/llm/llm_http_transport.dart`
  - 新規 `packages/agent_drivers/lib/src/llm/llm_sse_decoder.dart`
  - 新規 `packages/agent_drivers/lib/src/llm/provider_endpoint_registry.dart`
  - 更新 `open_ai_compat_driver.dart`, `openrouter_driver.dart`, `nous_portal_driver.dart`, `local_openai_compat_driver.dart`, `openai_driver.dart`, `gemini_driver.dart`, `ollama_driver.dart`, `model_catalog_service.dart`, `context_window_resolver.dart`
- **構造と IF**:
  1. **`LlmHttpTransport`**: `http.Client` 所有フラグ（注入時は `close` しない）、リクエストタイムアウト、`CancellationToken` 連動の `_sendWithCancellation` / ストリーム中断 `_withStreamCancellation`、ネットワーク例外（`SocketException`, `HandshakeException`, `ClientException`, `TimeoutException`）から `SyscallError(code: eprovider, reason: 'PROVIDER_UNREACHABLE' | 'TIMEOUT' | 'CANCELLED')` への変換を 1 クラスに統合する。
  2. **共通 SSE デコーダ＆応答アキュムレータ**: `Utf8Decoder(allowMalformed: true)` → `LineSplitter` → `event:` / `data:` / `[DONE]` フレーム復元を行う `LlmSseDecoder` と、TTFT（最初の有意チャンク到達時刻）計測・`delta.content` 連結・OpenAI 互換 `tool_calls` インデックス別断片結合・`(index, type, id, format)` 単位の `reasoning_details` 正規化マージを担う `StreamingChatAccumulator` を抽出し、SSE 5 ドライバ（OpenRouter / Nous / LocalCompat / OpenAI / Gemini）で共有する。
  3. **`OpenAiCompatDriver` 認証統合**: 基底クラスに `SyscallResult<String?> resolveApiKey()`（必須キー欠落時は `EPERM: MISSING_API_KEY`、任意キーの `openai-compat` は `null` 許容）を実装し、派生 3 ドライバの重複 `resolveApiKey` 実装を廃止する。
  4. **`ProviderEndpointRegistry`**: 7 プロバイダの既定ベース URL・環境変数キー名・ループバック正規化（`0.0.0.0` / `[::]` → `127.0.0.1`、末尾 `/v1` 除去/付与）を一元定義し、`ModelCatalogService`・`ContextWindowResolver`・各ドライバから参照する。

D-1305: `OllamaMetadataClient`（`[D-204]` + `[D-1005]` 両立キャッシュ）と `PROVIDER_UNREACHABLE` 統一
- **対応 REQ**: `REQ-02`
- **変更対象ファイル**:
  - 新規 `packages/agent_drivers/lib/src/llm/ollama_metadata_client.dart`
  - 更新 `packages/agent_drivers/lib/src/llm/ollama_driver.dart`, `packages/agent_drivers/lib/src/llm/context_window_resolver.dart`
- **構造・二重契約の両立設計**:
  - `ContextWindowResolver` と `OllamaDriver`（local / cloud）に同一の `OllamaMetadataClient` インスタンスを注入する（未注入時は内部生成し単体利用互換も維持）。
  - キャッシュキーは `(normalizedRootUri, modelName.trim().toLowerCase())`。注入可能な `DateTime Function() clock` を持つ。
  - エントリ構造 `_OllamaModelShowCacheEntry`:
    - `Map<String, dynamic>? showPayload`（2xx JSON 応答の正キャッシュ）
    - `DateTime? positiveExpiresAtUtc`（`fetchedAt + Duration(minutes: 10)`）
    - `DateTime? thinkingNegativeUntilUtc`（非 2xx・通信失敗・`thinking` フィールド欠落時の負キャッシュ期限 `now + Duration(seconds: 30)`）
  - **2 つの既存契約の厳密な両立**:
    1. **コンテキスト窓解決経路（`[D-204]` 維持）**: `ContextWindowResolver` は `/api/ps` ミス時に `metadataClient.fetchShowForContextWindow(baseUri, model, headers: ...)` を呼ぶ。このメソッドは **正キャッシュ（未期限切れ）があれば 0 HTTP で返し、負キャッシュ（`thinkingNegativeUntilUtc`）は一切参照しない**。通信失敗・非 2xx 時は `showPayload` を保存しないため、次回 `resolve` 時に即座に再試行される（`[D-204]` 非永続失敗契約を 100% 維持）。2xx 成功時は `showPayload` と `positiveExpiresAtUtc = now + 10m` を保存し、`thinkingNegativeUntilUtc = null` にクリアする。
    2. **思考能力解決経路（`[D-1005]` 維持）**:
       - `request.reasoningEffort == null` の場合、`OllamaDriver` は `metadataClient` を一切呼ばず `/api/show` HTTP 通信 0 回を維持する。
       - `request.reasoningEffort != null` の場合、`metadataClient.resolveThinkingCapability(baseUri, model, headers: ...)` を呼ぶ。Step 1 で `ContextWindowResolver` が既に `/api/show` を取得済みなら正キャッシュがヒットし **追加 HTTP 通信 0 回** で解決される。未取得時は `thinkingNegativeUntilUtc > now` なら 30 秒負キャッシュにより HTTP なしで非対応フォールバックを返し、期限切れなら `/api/show` を 1 回発行して成功時 10 分正キャッシュ／失敗・非対応時 30 秒負キャッシュを更新する。
  - **キャッシュ失効規則**: 10 分経過（正キャッシュ失効）、30 秒経過（思考負キャッシュ失効）、または `invalidateAll()` 呼び出し時に失効し、次回要求時に再取得する。
  - **エラーコード統一**: `ollama_driver.dart` L505 のネットワーク接続失敗時の `reason: 'CONNECTION_FAILED'` を他 6 プロバイダと同じ `reason: 'PROVIDER_UNREACHABLE'`（`SyscallErrorCode.eprovider`, `recoverable: true`）に統一する。

D-1306: `LlmChatSyscallExecutor` による `sys_llm_chat` 実行パイプラインのクラス分離
- **対応 REQ**: `REQ-02`
- **変更対象ファイル**:
  - 新規 `packages/agent_drivers/lib/src/llm/llm_chat_syscall_executor.dart`
  - 更新 `packages/agent_drivers/lib/src/llm/llm_router.dart`
- **構造と IF**:
  - `llm_router.dart` 後半の約 400 行のクロージャ実装を `LlmChatSyscallExecutor` クラスへ分離し、8 ステップ（①モデル検証 → ②実効コンテキスト窓解決 → ③`ContextPager.prepareFrameForModelAsync`（Dirty Swap 含む）→ ④Pre-`LlmHook` → ⑤`ReasoningEffort` 最近傍シフト → ⑥`ProviderExecutionQueue.withPermit` 下でのドライバ呼び出し → ⑦Post-`LlmHook`・`PromptCacheMissMonitor` → ⑧`QuotaLedger` 計上と `AuditLogger.logLlmIo` 記録）を名前付きメソッドに分解する。公開ファクトリ関数 `buildLlmChatSyscallDefinition(...)` の署名は維持する。

---

## 3. `REQ-03`: VCS・ファイルシステム・メモリ・カーネルゲートの責務分割

D-1307: `JjDriver` 6 分割・単一 `_mutex` 維持・本番 9 ファイルの生 `jj` プロセス呼び出し排除
- **対応 REQ**: `REQ-03`
- **変更対象ファイル**:
  - `packages/agent_drivers/lib/src/jj/`:
    - `jj_driver.dart`（公開ファサード＋**`final AsyncMutex _mutex` 宣言 1 箇所維持**［`E3-2` 必須契約］＋`final JjCliRunner cliRunner` 公開）
    - `jj_cli_runner.dart`（**ロック非所有**。`Process.run(jjExecutable, ...)` の唯一の発行箇所。`buildNonInteractiveEnvironment()`, `--no-pager`, `-R`, `--ignore-working-copy` / `--at-op`, JSON テンプレート行解析, `diffStat`, `diffSummary`, `commitPaths`, `gitInitColocated` 等を提供）
    - `jj_workspace_manager.dart`（ワークスペース作成/削除/再接続/`update-stale`/Pub Workspaces オフライン解決；旧 `jj_workspace_ops.dart` のパス規則も統合または委譲）
    - `jj_tx_manager.dart`（`JjTxContext` 状態遷移、`txBegin` / `txDescribe` / `txSquash` / `txRollback`、チェックポイント検証）
    - `jj_stacked_merge_ops.dart`（多親マージ `merge`、非破壊競合検査 `inspectConflictsNonDestructive`、統合平坦化 `integrate`、積層カスケード `syncTaskWorkspaceAndCascade` / `rebaseRevision`）
    - `jj_syscalls.dart`（`buildJjReadSyscallDefinitions`, `buildJjTxSyscallDefinitions` 等の Syscall 定義ビルダー）
- **デッドロック防止規則と本番 9 ファイルの生 `Process.run(jjExecutable, ...)` 置換対応表**:
  - `AsyncMutex` は非再入 FIFO であるため、**既に `jjDriver.runSerialized(...)` または `repoMutex.synchronized(...)` の内側にいる呼び出し元は、必ずロック非所有の `jjDriver.cliRunner.*`（または `JjCliRunner` 直接）を呼び、二重ロックを起こさない**。ロック外からの単発呼び出しのみ `jjDriver.*` の直列化メソッドを呼ぶ。

  | # | 対象ファイル（現行箇所） | 現行の生 `Process.run` 用途とロック保持状態 | 置換後の呼び出し API（ロック要否） |
  | --- | --- | --- | --- |
  | 1 | `agent_drivers/.../workspace_page_freshness_checker.dart` (L157, L198) | `jjDriver == null` 時の `op log` / `diff --summary`（読取 `--ignore-working-copy`、ロック外） | `JjCliRunner(jjExecutable: jjExecutable).readCurrentOpId(...)` / `readDiffSummaryRange(...)`（読取専用 `--ignore-working-copy` のためロック不要） |
  | 2 | `agent_drivers/.../bootstrap_commit_driver.dart` (L128, L147, L166) | `diff --summary`・パス指定 `squash`・`new`（**`jjDriver.runSerialized` 内部でロック保持中**） | `jjDriver.cliRunner.diffSummary(...)` / `squashPaths(...)` / `newWorkingCopy(...)`（外側 `runSerialized` がロック保持のため内部再ロック禁止） |
  | 3 | `agent_drivers/.../growth_revert_driver.dart` (L678 `_runJj`) | `log`・`revert --onto`・`rebase`・`abandon`（**`driver.runSerialized` 内部でロック保持中**） | `driver.cliRunner.run(...)`（外側 `runSerialized` がロック保持のため内部再ロック禁止） |
  | 4 | `agent_drivers/.../shared_skill_promoter.dart` (L264, L289) | パス指定 `squash`・`new`（**`driver.runSerialized` 内部でロック保持中**） | `driver.cliRunner.squashPaths(...)` / `newWorkingCopy(...)`（内部再ロック禁止） |
  | 5 | `agent_drivers/.../skill_telemetry_updater.dart` (L204, L229) | スキルパス限定 `squash`・`new`（**`jjDriver.runSerialized` 内部でロック保持中**） | `jjDriver.cliRunner.squashPaths(...)` / `newWorkingCopy(...)`（内部再ロック禁止） |
  | 6 | `agent_runtime/.../actor_session_manager.dart` (L1230) | セッション再開時の `diff --stat --ignore-working-copy`（現行は `repoMutex.synchronized` 内） | `JjCliRunner(jjExecutable: jjExecutable).diffStat(repoDir, ignoreWorkingCopy: true)`（`--ignore-working-copy` 読取専用） |
  | 7 | `agent_runtime/.../background_job_scheduler.dart` (L750, L822, L860, L1198, L1240, L1264, L1273) | 内省ワークスペース統合・`log`・`rebase`・`squash`・`diff --stat`（**`repoMutex.synchronized` 内部でロック保持中**） | 共有 `JjCliRunner(jjExecutable: jjExecutable)` の `logRevisions` / `rebase` / `squash` / `diffStat` 等（外側 `repoMutex` が同一 `.jj/repo` ロックを保持中のため内部再ロック禁止） |
  | 8 | `agent_runtime/.../board_coordinator.dart` (L2784, L3117) | レビュー用 `diff --stat`（`mutex.synchronized` 内）と `CardImplementationTrackerHook` の `diff --stat`（`driver.runSerialized` 内） | `jjDriver.diffStatSnapshot(workspaceRoot: ...)`（1 メソッド内で `runSerialized` + `cliRunner.diffStat` を完結させ、呼び出し側の手動ロック＋生実行を撤去） |
  | 9 | `agent_runtime/.../retrospective_runner.dart` (L1038 `_runJj`) | 内省隔離ワークスペース作成・破棄（**`repoMutex.synchronized` 内部でロック保持中**） | `JjCliRunner(jjExecutable: jjExecutable).run(...)` または `JjWorkspaceManager` の unlocked ヘルパ（外側 `repoMutex` 保持中のため再ロック禁止） |

D-1308: `HostFsDriver` 5 分割と `CasFileEditor` の `SkillMutationDriver` 再利用
- **対応 REQ**: `REQ-03`
- **変更対象ファイル**:
  - `packages/agent_drivers/lib/src/fs/`:
    - `host_fs_driver.dart`（公開ファサード）
    - `fs_glob_matcher.dart`（グロブ正規表現変換・除外ディレクトリ走査）
    - `fs_search_ops.dart`（`glob` / `grep` / `readLines` 実装）
    - `cas_file_editor.dart`（SHA-256 検証・改行コード保持ブロック置換・`AtomicFileWriter` 書込）
    - `fs_syscalls.dart`（`sys_glob`, `sys_grep`, `sys_read_lines`, `sys_edit_block`, `sys_write_file` 定義）
  - 更新 `packages/agent_drivers/lib/src/skills/skill_mutation_driver.dart`（独自の SHA-256 比較＋文字列置換ロジックを廃止し、`CasFileEditor` を直接呼び出して `sys_skill_patch` / `sys_memory_consolidate` を実行する）

D-1309: `ContextPager` の `memory/*` 4 分割と循環 import 解消
- **対応 REQ**: `REQ-03`
- **変更対象ファイル**:
  - `packages/agent_kernel/lib/src/memory/`:
    - `page_types.dart`（`ContextPage`, `PageState`, `PageTable`, `CleanPageSourceMeta`, `TurnRecord`, `PageFreshnessStatus` 等の純粋データ型）
    - `token_estimator.dart`（`TokenEstimator` とメッセージ枠トークン見積り）
    - `dirty_page_swapper.dart`（Turn Group 境界抽出・決定論的 `SummaryPage` 生成・`DirtySwapBackend` I/O 契約；`page_types.dart` のみに依存し `context_pager.dart` を逆 import しない）
    - `context_pager.dart`（3 セグメント仮想メモリオーケストレータ・Clean Page 退避・Dirty Swap 起動・`PageDirectory` 差分ワンショット通知）
  - 互換維持: 旧 `lib/src/context_pager.dart` と `lib/src/dirty_swap.dart` は `lib/agent_kernel.dart` から `memory/*` を export することで公開 API（`DirtySwapBackend` 等含む）を完全維持し、旧トップレベル重複ファイルは削除（または薄い re-export）として循環 import をゼロにする。

D-1310: `VfsNamespace` パス/ACL 統合と `SyscallGate` 承認・Hook 再検証ヘルパ分離
- **対応 REQ**: `REQ-03`
- **変更対象ファイル**:
  - 更新 `packages/agent_kernel/lib/src/vfs_namespace.dart`（仮想パス正規化 `_normalizeVirtualPath` と `/workspace` 多層 ACL 検査 `deniedSubpaths` / `readOnlySubpaths` / `allowedWorkspaceSubpaths` / `/workspace/board` 保護＆`artifacts/` 例外を単一内部パイプライン `_evaluateWorkspaceAccess` に統合）
  - 新規 `packages/agent_kernel/lib/src/approval_ticket_syscalls.dart`（`syscall_gate.dart` から `sys_request_approval` の対象検証・ワンタイム承認チケット発行ビルダーを分離）
  - 更新 `packages/agent_kernel/lib/src/syscall_gate.dart`（Stage 2 引数検証＋Stage 3 Pre-Hook 変形後の Stage 2/3.5 再検証を単一ヘルパ `_validateAndEvaluatePolicy` に統合）

---

## 4. `REQ-04`: ランタイム・オーケストレータ分割・記憶記録・軌跡集計の共通化

D-1311: `AcpServer` からのランタイム制御移設（`PersonaInspectionService` 等）と `server/*` 4 分割
- **対応 REQ**: `REQ-04`
- **変更対象ファイル**:
  - `packages/agent_runtime/lib/src/` 新規抽出（ドメイン・プロセス制御を `agent_acp` から `agent_runtime` へ還流）:
    1. `persona_inspection_service.dart`: `acp_server.dart` 末尾のペルソナ一覧列挙・定義ファイル読取・スキル成熟度集計（`_onPersonaList`, `_onPersonaInspect`, `_onSkillsList` の実体）を `PersonaInspectionService` として実装。
    2. `task_bound_turn_runner.dart`（または `actor_session_manager.dart` 拡張）: `_onSessionPrompt` 内の `boundTask` 束縛時の PCB 一時切替（`namespace.withWorkspaceHostRoot`, `jjWorkspaceName/Root`, `workingChangeId`）、`try / finally` 復元、終了時 `syncTasks` と状態遷移を一元実行するランタイム API。
    3. `process_signal_dispatcher.dart`: `_onSignal` 内の `targetPid == 1`（`rootPcb.suspendController`・`killActiveTurnAndTree`・子カスケード）および `targetPid > 1`（`workerHost.sendSignal`）のシグナル状態遷移を一元実行するランタイム API。
  - `packages/agent_acp/lib/src/server/` 4 ドメインハンドラ分割:
    - `acp_server.dart`（JSON-RPC ルーティング・セッション束管理・通知購読の薄いファサード）
    - `server/session_rpc_handlers.dart`（`initialize`, `session/new`, `session/set_config_option`, `session/set_mode`, `session/prompt`, `session_resume`, `status`, `signal`, `processes`）
    - `server/vcs_stack_rpc_handlers.dart`（`tx_rollback`, `tx_squash`, `jj_diff`, `stack_list`, `stack_create`, `stack_update`, `stack_edit`, `stack_sync`）
    - `server/context_growth_rpc_handlers.dart`（`context_inspect`, `context_reload`, `reflect`, `skills_list`, `growth_timeline`, `growth_revert`, `skill_promote_shared`, `persona_list`, `persona_inspect`）
    - `server/board_rpc_handlers.dart`（`board_list`, `board_create`, `board_transition`, `board_answer_input`）

D-1312: `BoardCoordinator` の `board/*` 分割（Phase 3 単一台帳接続構造）
- **対応 REQ**: `REQ-04`
- **変更対象ファイル**:
  - `packages/agent_runtime/lib/src/board/`:
    - `board_coordinator.dart`（公開ファサード・`BoardCoordinatorRegistry`）
    - `board_ledger_ops.dart`（`_cardMutex`、カード CRUD、`restoreAndReconcile`、`syncCardAndCascade`、`transitionCard`、`settleCardBudgetRun` を保持。**Phase 3 `[D-1323]` でそのまま `WorkspaceTaskLedger` へ昇格する境界**）
    - `board_event_bus_runner.dart`（非同期ディスパッチキュー `_pumpEventBus`、`_executeCardImplementation`、`_executeCardReview`、`_executeResumeAfterAnswer`、`BoardExecutionRunner`）
    - `board_learning_hooks.dart`（`CardImplementationTrackerHook`、`_handleConfirmedTransitionLearning`）
    - `persona_board_syscalls.dart`（`sys_ask_persona`, `sys_dispatch_card`, `sys_board_transition` ビルダー）

D-1313: `IsolateWorkerHost` 分割・`MemoryTurnRecorder` 共通化・単一 `TrajectoryAccumulator` 統合
- **対応 REQ**: `REQ-04`
- **変更対象ファイル**:
  - `packages/agent_runtime/lib/src/worker/`:
    - `isolate_worker_host.dart`（ワーカープール・プロセス表・`sys_spawn`/`sys_wait`/`sys_kill` 公開ホスト）
    - `child_ipc_protocol.dart`（Isolate 間メッセージ封筒・シリアライズ契約）
    - `child_process_timers.dart`（Wall-time タイマー・Heartbeat 無進行監視・`SIGSTOP`/`waitingApproval` 連動一時停止）
    - `supervised_task_runner.dart`（`_LogicalSupervisedTask`、`ProcessSupervisor` リトライ、汚染ワークスペース破棄＋再割当、`fallbackModel` 切替、Quota 保存則精算）
    - `child_isolate_bootstrap.dart`（子 Isolate 側エントリ）
  - 新規 `packages/agent_runtime/lib/src/memory_turn_recorder.dart`:
    - Ring 2（`LeadAgent.runTurn`）と Ring 3（`IsolateWorkerHost._executeChildSyscall`）が共通実行する **5 つの記憶操作**を単一クラス `MemoryTurnRecorder` に集約する:
      1. `awaitSuspendAndInjectConstraints(pcb, {onPaused, onResumed, isPromptCommitted})`（`SIGSTOP` 待機＋`SIGCONT` 追加制約の Segment 2 未確定時追記／確定後 `appendUserTurn` 注入；Ring 3 の `ManagedChildTimers` 一時停止は `onPaused`/`onResumed` フックで吸収）
      2. `commitInitialUserPromptIfNeeded(memory)`（初回 `sys_llm_chat` 成功後の Segment 2 → Segment 1 コミット）
      3. `recordAssistantStep(memory, response, {required int Function() nextCallSeq})`（`sc_XXXX` 正規化 ID 採番・`CanonicalToolCall` 構築・`appendAssistantTurn`＋Ring 3 向け wire tool call ペイロード生成）
      4. `recordToolResult(memory, {callId, toolName, args, result, namespace, currentOpId})`（`buildCleanPageSourceMeta` 付与＋`appendToolResultTurn`）
      5. `appendAbortedToolResults(memory, pendingCalls, {reason, message})`（中断・クオータ超過時の未実行ツール合成エラー閉鎖）
  - 単一 `TrajectoryAccumulator`（`packages/agent_runtime/lib/src/trajectory_distiller.dart` 内または `trajectory_accumulator.dart`）:
    - `BoardCoordinator` の `_CardTrajectoryAccumulator`、`BackgroundJobScheduler` の `_PendingSessionTrajectory`、`ActorSessionManager` のターン活動集約が重複実装していた「`ActivatedSkillRecord` 小文字重複排除追加・`TrajectoryFrictionEvent` 追記・`editedFiles` 重複排除追加・最新 `jjDiffStat` / `finalResponse` 更新」を単一 `TrajectoryAccumulator` クラスに統合する。

---

## 5. `REQ-05`: 型安全引数リーダ導入とレガシー互換負債の完全撤去（`B-03`）

D-1314: `SyscallArgsReader`・`JsonMapReader`・`parseEnumByWire`・`AcpRpcParams` 型安全デコード基盤
- **対応 REQ**: `REQ-05`
- **変更対象ファイル**:
  - 新規 `packages/agent_kernel/lib/src/json_map_reader.dart`（`lib/agent_kernel.dart` から export）
  - 新規 `packages/agent_acp/lib/src/server/acp_rpc_params.dart`
- **構造とエラー互換契約**:
  1. **`SyscallArgsReader`（Syscall `validateArgs` / `handler` 向け）**:
     - `requireString(key, {bool trim = true, bool allowEmpty = false})`, `optionalString(key, {bool trim = true})`, `requireInt(key, {int? min, int? max})`, `optionalInt(...)`, `optionalBool(key, {bool defaultValue = false})`, `optionalStringList(key)`, `optionalMap(key)`, `requireEnum<T extends Enum>(key, Iterable<T> values, String Function(T) wireOf)` を提供。
     - 型不一致・範囲外時は `SyscallError(code: SyscallErrorCode.einval, reason: reasonOverride ?? 'INVALID_ARGS', message: ..., recoverable: true)` を返し（または軽量 `SyscallArgValidationException(SyscallError)` を捕捉して `SyscallResult.failure` へ変換）、既存のエラーコード `EINVAL` と `reason` 文字列を維持する。
  2. **`JsonMapReader` + `parseEnumByWire<T>`（永続 JSON / 設定デコード向け）**:
     - `Map<dynamic, dynamic>` からの安全な型変換とフォールバック既定値解決を提供し、全パッケージに散在する `switch` ベースの enum 変換を `T? tryParseEnumByWire<T>(Iterable<T> values, String? raw, String Function(T) wireOf, {bool caseSensitive = false})` で共通化する。
  3. **`AcpRpcParams` + `throwSyscallRpcError`（ACP JSON-RPC ハンドラ向け）**:
     - パラメータ不正時は一律 `JsonRpcException(JsonRpcErrorCodes.invalidParams /* -32602 */, 'Invalid params: ...')` を送出する。
     - `SyscallError` からの RPC 例外変換を単一関数 `Never throwSyscallRpcError(SyscallError err, {SecretRedactor? redactor})`（`SyscallErrorCode.einval` → `-32602`、それ以外 → `-32000`、`data` と `message` を `redactor` でマスク）に集約し、`acp_server.dart` 内の重複マッピングを全廃する。

D-1315: レガシー互換分岐・同期 API・単一実装サブ IF 3 種の完全削除とテスト移行（`B-03`）
- **対応 REQ**: `REQ-05`（確定合意 `B-03`）
- **削除・単一化する対象（本番コードにシムや `@Deprecated` を残さない）**:
  1. `packages/agent_runtime/lib/src/board/persona_board_syscalls.dart`（旧 `board_coordinator.dart` L3055）から未登録の旧ツール名分岐 `case 'sys_proc_control':` を完全削除する（正規ツール名は `sys_kill` のみ）。
  2. `packages/agent_kernel/lib/src/memory/context_pager.dart` から同期版 `ContextPager.prepareFrameForModel(...)` を完全削除し、非同期正規 API `prepareFrameForModelAsync(...)` に一本化する。
  3. 単一実装サブインターフェース 3 対の親 IF への直接統合:
     - **`JjAuditInfoProvider` 単一化**（`syscall_gate.dart`）: `JjProcessAuditInfoProvider` を削除し、`typedef JjAuditInfoProvider = Future<JjAuditInfo> Function({ProcessControlBlock? pcb});` に統一。`SyscallGate` コンストラクタから `jjProcessAuditInfoProvider` 引数を削除し `jjAuditInfoProvider` 1 つに統一する。
     - **`PageFreshnessChecker` 単一化**（`context_pager.dart`, `workspace_page_freshness_checker.dart`）: `ProcessAwarePageFreshnessChecker` および `WorkspacePageFreshnessChecker.checkFreshnessForProcess` を削除し、`PageFreshnessChecker.checkFreshness(Iterable<ContextPage> cleanPages, {ProcessControlBlock? pcb})` に一本化する。
     - **`SyscallHook` 単一化**（`syscall_hook.dart`）: `SyscallAfterTransformHook` を削除し、`Future<HookAfterAction> transformAfterSyscall(SyscallHookContext context, SyscallResult<Map<String, dynamic>> result)` を `SyscallHook` 本体へ統合する（`BaseSyscallHook` が既定実装 `HookAfterKeep()` を提供しているため、`BaseSyscallHook` 継承クラスは変更不要）。
- **既存テストの更新対象一覧と修正方針**:
  1. `packages/agent_runtime/test/segregation_of_duties_test.dart` (L330, L394-415): `'sys_proc_control'` のテストケースを正規の `'sys_kill'` 検証（または未登録ツール拒否検証）へ更新。
  2. `packages/agent_kernel/test/context_pager_test.dart` (L6 `_FakeFreshnessChecker`, L307, L420, L547, L599): `checkFreshness(..., {ProcessControlBlock? pcb})` 署名追加、および `prepareFrameForModel(...)` 4 箇所を `await pager.prepareFrameForModelAsync(...)` へ更新。
  3. `packages/agent_runtime/test/signals_and_supervisor_test.dart` (L1383): `await pager.prepareFrameForModelAsync(...)` へ更新。
  4. `packages/agent_runtime/test/subprocess_heartbeat_and_wait_test.dart` (L1094): `await pager.prepareFrameForModelAsync(...)` へ更新。
  5. `packages/agent_runtime/test/lead_agent_loop_test.dart` (L1407 `_ToggleFreshnessChecker`): `implements PageFreshnessChecker` に変更し `{ProcessControlBlock? pcb}` オプション引数を追加。
  6. `packages/agent_drivers/test/jj_workspace_merge_stacked_test.dart` (L171, L181): `checker.checkFreshnessForProcess(...)` 2 箇所を `checker.checkFreshness(..., pcb: childPcb)` へ更新。
  7. `packages/agent_drivers/test/five_tier_skills_and_snapshot_test.dart` (L368): `checker.checkFreshnessForProcess(...)` を `checker.checkFreshness(..., pcb: pcb)` へ更新。
  8. `packages/agent_kernel/test/stage3_kernel_contracts_test.dart` & `syscall_gate_and_approval_test.dart`: `jjProcessAuditInfoProvider:` 名前付き引数および `SyscallAfterTransformHook` 型参照を、統合後の `jjAuditInfoProvider: ({pcb}) async => ...` および `SyscallHook` へ更新。
  9. `packages/agent_drivers/test/{fs_cas_test,jj_read_test,jj_tx_test,page_freshness_and_window_test,win32_job_exec_test}.dart`: `SyscallGate(jjAuditInfoProvider: ({pcb}) => jjDriver.getAuditInfoForProcess(pcb))` 形式へ更新。

---

## 6. Phase 2 受入確認手順（`30_requirement.md` 対応）

1. **`REQ-01` 確認（`E1 + E3`）**:
   - `KernelBootstrap`・`RetrospectiveRunner`・`ContextInspectionService` の単体・統合テストを実行し、(a) `.agent_os/models.json` の `providers["openai-compat"].baseUrl` と `keepAlive` が内省ジョブでも一致すること、(b) Stage 1 および Mode A で `ContextInspectionService` の CSpace（`CapRight.memManage`）とツールスキーマ（`sys_request_input`/`sys_report_blocked`）が `KernelBootstrap.create` と一致すること、(c) `KernelBootstrapConfig.copyWith` の全フィールド保持単体テストが pass することを確認する。
2. **`REQ-02` 確認（`E1 + E3`）**:
   - モック HTTP トランスポートを用いたテストで、(a) `reasoningEffort != null` の初回ターンで `ContextWindowResolver` + `OllamaDriver` 合計の `POST /api/show` 発行回数が **1 回** であること、(b) `reasoningEffort == null` かつ `/api/ps` ヒット時の `/api/show` 発行回数が **0 回** であること、(c) `/api/show` 一時失敗時にコンテキスト窓解決は次回即時リトライ（`[D-204]`）し思考能力判定は 30 秒負キャッシュ（`[D-1005]`）すること、(d) `OllamaDriver` 接続失敗時の `error.reason == 'PROVIDER_UNREACHABLE'` を検証する。
3. **`REQ-03` 確認（`E1 + E3`）**:
   - リポジトリ全体検索で `packages/*/lib/` 内の `jj` に対する `Process.run` / `Process.start` が `packages/agent_drivers/lib/src/jj/jj_cli_runner.dart` 以外の本番ファイルで **0 件** であること、`packages/agent_kernel/lib/src/memory/` 間の循環 import が **0 件** であること、`jj_driver.dart` の `final AsyncMutex _mutex` が **1 件**（`E3-2` pass）であり内省・昇格・打ち消し・カンバンの `jj` 統合テストがデッドロックなく全件 pass することを確認する。
4. **`REQ-04` 確認（`E1 + E3`）**:
   - `acp_server.dart`, `board_coordinator.dart`, `isolate_worker_host.dart` の分割後ファイル構成と、`MemoryTurnRecorder` / `TrajectoryAccumulator` 共有をコード確認し、Ring 2 / Ring 3 の `SIGSTOP`/`SIGCONT`・Clean Page メタデータ・ツール中断合成応答・内省軌跡抽出テストが全件 pass することを確認する。
5. **`REQ-05` 確認（`E1 + E3`）**:
   - リポジトリ全体検索で `sys_proc_control`, `JjProcessAuditInfoProvider`, `ProcessAwarePageFreshnessChecker`, `checkFreshnessForProcess`, `SyscallAfterTransformHook`, および同期 `prepareFrameForModel(` が `lib/`・`test/` ともに **0 件** であり、全パッケージの `dart analyze` と `dart test`（不正引数時の `EINVAL` / `-32602` テスト含む）が全件 pass することを確認する。
