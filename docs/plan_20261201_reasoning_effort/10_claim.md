# 10_claim.md — 要望・背景・当初の課題と仮説

関連文書:
- 利用場面・代表操作・範囲: [20_app_requirement.md](./20_app_requirement.md)
- 要求・受け入れ条件・調査/決定記録: [30_requirement.md](./30_requirement.md)
- LLM プロバイダ・ACP 技術知見: [llm_providers_and_cache.md](../cheatsheet/llm_providers_and_cache.md), [llm_providers_extended.md](../cheatsheet/llm_providers_extended.md), [acp_protocol.md](../cheatsheet/acp_protocol.md), [llm_reasoning_effort.md](../cheatsheet/llm_reasoning_effort.md)
- 進捗正本: [90_status.md](./90_status.md)

---

## 1. 当初の要望と背景

### 1.1 利用者が求めたこと
現行の `fm-agent-kernel` では、CLI フラグ・ACP `configOptions`・スラッシュコマンド・ペルソナ定義・サブエージェント起動・Kanban カード等の全レイヤにわたって **LLM モデル（`<providerId>/<modelName>`）の指定・切替・永続化** が整備されている一方、**Reasoning Effort（推論強度・思考レベル）の指定手段が一切存在しない**。

推論モデル（OpenAI `o3`/`o4`/`gpt-5+`、Gemini 3+、OpenRouter 経由の各種推論モデル、Ollama の思考対応モデル、Nous Portal / ローカル OpenAI 互換サーバー等）を運用する際、単純な探索・定型編集では推論強度を下げてレイテンシとトークン消費を抑え、複雑な設計・競合解消・デバッグでは推論強度を引き上げて精度を高める使い分けができない状態にある。

これを単一ドライバの場当たり的なパラメータ追加で済ませるのではなく、モデル指定と同等の **全 4 パッケージ横断（`agent_kernel`・`agent_drivers`・`agent_runtime`・`agent_acp`）のフル適用・実装** として以下を実現したい：

1. **共通抽象契約と最小段階 `off` の導入**:
   - プロバイダ非依存の共通 `ReasoningEffort` 段階（最小段階 `off` を含む）と、未指定（`null` / `default`）状態をカーネル契約として定式化する。
   - 未指定時は全プロバイダで reasoning/thinking 関連フィールドを一切送信せず、現行動作を 100% 維持する（`B-01`）。
2. **全 7 プロバイダドライバ対応とモデル切替時の自動最近傍シフト**:
   - `openai`（Responses API）、`openrouter`、`gemini`（3+ 系の `thinkingLevel` のみ対象、2.5 系 `thinkingBudget` は対象外：`B-03`）、`local-ollama` / `ollama-cloud`（`off` 時は `think: false`：`B-04`）、`nous-portal`、`openai-compat` の全 7 プロバイダで適切にリクエスト JSON へマッピングする。
   - モデル／プロバイダ切替時にサポート段階に差がある場合でもエラーで拒否せず、ユーザーの指定値を保持したまま送信時に対象モデル／プロバイダが対応する最も近い値へ自動シフトする（`B-02`）。
3. **優先順位付き解決・セッション永続化・サブエージェント／ペルソナ／Kanban フル統合**:
   - 現行の 6 段階 `ModelResolver` と整合する優先順位（ターン上書き > セッション選択 > CLI 明示 > ペルソナ定義 > 既定未指定）で解決し、セッションスナップショットへ後方互換に永続化する。
   - サブエージェント（`sys_spawn` 継承・上書き）、`PersonaManifest`、`StackedTaskNode`、`BoardCard`、ACP `configOptions` / `_meta` / `_fm_agent_os/*`、`agent_os_daemon`、`acp_cli_client`、`acp_kanban_app`（Web UI 含む）まで一貫して指定・観測・表示できるようにする。

### 1.2 現行実装の課題（基準 commit `829905128290ecfa0130e11988d5291d60b60576` / change `nnsyklypqxuz`）

1. **`agent_kernel` の共通契約・データモデルにおける reasoning effort 欠如**:
   - `LlmChatRequest`（`packages/agent_kernel/lib/src/llm_driver.dart` L214-233）には `model`, `temperature`, `maxTokens`, `stream` しかなく、reasoning effort を運ぶフィールドがない。
   - `PersonaManifest`（`persona_manifest.dart`）、`SpawnSpec` / `ChildRunningSnapshot`（`process_profile.dart`）、`StackedTaskNode`（`stacked_task.dart`）、`BoardCard`（`board_card.dart`）、`LlmHookContext`（`syscall_hook.dart`）、`LlmIoAuditRecord`（`audit_logger.dart`）のいずれもモデル指定は保持できるが reasoning effort フィールドを持たない。
2. **`agent_drivers` の `sys_llm_chat`・全 7 プロバイダドライバ・スナップショットの未対応**:
   - `buildLlmChatSyscallDefinition`（`packages/agent_drivers/lib/src/llm/llm_router.dart` L185-220, L417-426）は `model`, `turnIndex`, `temperature`, `maxTokens`, `stream` のみを検証・受け渡ししており、reasoning effort 引数を受け付けない。
   - 7 プロバイダドライバ（`OpenAiDriver`, `OpenRouterDriver`, `GeminiDriver`, `OllamaDriver`, `NousPortalDriver`, `LocalOpenAiCompatDriver` / `OpenAiCompatDriver`）の `buildRequestBody()` はいずれも reasoning/thinking 強度パラメータを出力しない（`OpenAiDriver` は `isReasoningModel` で `include: ["reasoning.encrypted_content"]` と `temperature` 省略のみ実施、`GeminiDriver` は `generationConfig` に `temperature` / `maxOutputTokens` のみ設定、`OllamaDriver` は `think` 未設定）。
   - `SessionModelState`（`session_snapshot_store.dart` L266-286）、`PersonaContextLoader`（`persona_context_loader.dart` L284-396）、`BoardCardMarkdownCodec`（`board_card_markdown_codec.dart` L132）にも reasoning effort 永続化・読込フィールドがない。
3. **`agent_runtime` の解決器・サブエージェント伝搬・タスク/ボード連携の未対応**:
   - `ModelResolver` / `LeadAgent.runTurn` / `ProcessRunner`（`process_runner.dart`）、`KernelBootstrap`（`kernel_bootstrap.dart`）、`ActorSessionManager`（`actor_session_manager.dart`）、`ContextInspectionService`（`context_inspection_service.dart`）、`RetrospectiveRunner`（`retrospective_runner.dart`）は 6 段階モデル解決のみを行い、reasoning effort の解決・伝搬・診断を行わない。
   - `IsolateWorkerHost`（`isolate_worker_host.dart`）-> `ChildWorkerLaunchConfig` / `IsolateChildWorkerBackend` / `SubAgentWorker`（`sub_agent_worker.dart`）および `sys_spawn`（`process_syscalls.dart`）は `model` のみを子へ伝搬し、reasoning effort の継承・上書きができない。
   - `StackedTaskManager`、`BoardCoordinator`、`persona_board_syscalls.dart`（`sys_dispatch_card`）は `assignedModel` のみをカード／タスクへ紐づけ、実行時 `modelOverride` のみを渡している。
4. **`agent_acp` のプロトコル・Daemon・CLI・Kanban UI の未対応**:
   - `AcpServer`（`packages/agent_acp/lib/src/acp_server.dart` L990-1021, L4026-4041）の `buildConfigOptions()` は `id: 'model'` のみを返却し、`_onSetConfigOption` は `configId != 'model'` をすべて `InvalidParams` で拒否している。`_onSessionPrompt` の `_meta` も `fm_agent_os/modelOverride` のみ対応している。
   - `agent_os_daemon.dart`、`AcpCliRunner`（`acp_cli_runner.dart`）、`ContextInspectFormatter`（`context_inspect_formatter.dart`）、および `acp_kanban_app`（`KanbanCliRunner`, `KanbanAcpBridge`, `KanbanServer`, `kanban_ui_assets.dart`, `kanban_ui_script.dart`）には reasoning effort の起動フラグ・スラッシュコマンド・API・Web UI ドロップダウンが存在しない。

---

## 2. 対象利用者

- **主対象者**: Windows 環境上で `agent_os_daemon`（ACP サーバー）、`acp_cli_client`（CLI クライアント）、`acp_kanban_app`（Bot & Kanban Workbench UI）、または一般の ACP v1 対応クライアントを用い、ローカル／クラウドの複数 LLM プロバイダを使い分けながら、タスクの難易度やコスト・速度要件に応じて reasoning effort を柔軟に調整したい **開発者本人**。

---

## 3. 当初の仮説と不確実性

1. **外部プロバイダ API 仕様および ACP v1 標準仕様の一次資料確認（技術確認 A — [30_requirement.md](./30_requirement.md) §3.1 参照）**:
   - 7 プロバイダそれぞれの最新公式仕様における reasoning/thinking フィールド名・型・許容段階値（OpenAI Responses `reasoning.effort`、OpenRouter `reasoning` オブジェクト、Gemini 3+ `generationConfig.thinkingConfig.thinkingLevel`、Ollama `/api/chat` `think` の bool/文字列切替条件、Nous Portal / ローカル OpenAI 互換の `reasoning_effort`）、および ACP v1 `configOptions` の標準カテゴリ名（`thought_level`）は推測で決めず、`PT-02a`（`web_researcher`）と `PT-02b`（`fm-dev-cheatsheet`：`docs/cheatsheet/llm_reasoning_effort.md`）で一次資料を確認したうえで設計へ反映する。
   - 現行コードベースにおける 4 パッケージ純粋性制約（`E3-1`〜`E3-5`）、スナップショット復元時の `cliExplicitModel` 非復活方針（`actor_session_manager.dart` L1066-1072）、および Gemini 明示的 Context Caching（`cachedContent` 併用時の `generationConfig` 共存）については実コード確認および一次資料照合を行う。
2. **製品仕様・ポリシーの判断事項（利用者判断 B — [30_requirement.md](./30_requirement.md) §3.2 にて `B-01`〜`B-04` 確定済み）**:
   - 未指定時のペイロード不変（`B-01`）、モデル／プロバイダ切替時の最近傍自動シフト（`B-02`）、Gemini 2.5 系非対象（`B-03`）、最小段階 `off` と Ollama `think: false` 送信（`B-04`）はいずれも利用者合意済みであり、追加の未決 B 項目は発生していない。
