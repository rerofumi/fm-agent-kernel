# 41_work_packages.md — 作業計画書（WP 分解・依存・所有権・統合手順）

関連文書:
- 要求・受入条件正本: [30_requirement.md](./30_requirement.md)（`REQ-01`〜`REQ-07`）
- 全体仕様・横断判断規則正本: [40_specification.md](./40_specification.md)（`D-1001`〜`D-1012`・§3 単一正本）
- 詳細仕様（Kernel / Drivers）: [42_spec_kernel_and_drivers.md](./42_spec_kernel_and_drivers.md)（`D-1001`〜`D-1006`）
- 詳細仕様（Runtime / ACP / CLI / Kanban）: [42_spec_runtime_and_acp.md](./42_spec_runtime_and_acp.md)（`D-1007`〜`D-1012`）
- 技術一次資料: [llm_reasoning_effort.md](../cheatsheet/llm_reasoning_effort.md)
- 進捗正本: [90_status.md](./90_status.md)
- 基準ソース版: Jujutsu 親チェンジ `nnsyklypqxuz` / commit `829905128290ecfa0130e11988d5291d60b60576`

> **記述規約**: 優先順位・副作用境界・状態失効・シフト同距離規則などの判断規則は [40_specification.md](./40_specification.md) §3 および `42_spec_*.md` の安定 ID（`[D-1001]`〜`[D-1012]`）を正本として参照し、本計画書では独自表現へ書き直さない。各 WP の完了条件は作業結果の確認であり、REQ の最終受け入れ判定は `fm-dev-acceptance` が担う。

---

## 1. 全体実行依存グラフと並列境界

### 1.1 パッケージ依存に基づく安全な実行 DAG

```text
[WP-1: agent_kernel]  (D-1001..D-1003 / REQ-01)
          │
          ▼
[WP-2: agent_drivers] (D-1001, D-1002, D-1004..D-1006 / REQ-02, REQ-03/04 codec)
          │
          ▼
[WP-3: agent_runtime] (D-1007..D-1009 / REQ-03, REQ-04)
          │
          ├──────────────────────────────┐
          ▼                              ▼
[WP-4: agent_acp Server/Daemon/CLI]  [WP-5: agent_acp Kanban CLI/Bridge/Server/UI]
  (D-1010, D-1011 / REQ-05, REQ-06)    (D-1012 / REQ-06, REQ-07 E3-4)
          │                              │
          └──────────────┬───────────────┘
                         ▼
[WP-6: 統合・3 .exe AOT ビルド・独立総合検証] (D-1001..D-1012 / REQ-07, REQ-01..06 E1/E2/E3)
```

### 1.2 並列境界と先に確定すべき共有 IF
- **直列必須区間（`WP-1` → `WP-2` → `WP-3`）**:
  - `WP-2` は `WP-1` の `ReasoningEffort`・`LlmChatRequest`・`PersonaManifest`・`BoardCard`・`LlmHookContext`・`LlmIoAuditRecord` 公開契約にコンパイル依存する。
  - `WP-3` は `WP-1` の全 8 契約型および `WP-2` の `LlmRouter.resolveReasoningEffortStatic` / `ReasoningEffortMapper.resolveStatic` / `SessionModelState` / `PersonaContextLoader` / `BoardCardMarkdownCodec` にコンパイル依存する。
- **並列可能区間（`WP-4` // `WP-5`）**:
  - `WP-4`（`acp_server.dart`, `bin/agent_os_daemon.dart`, `lib/src/cli/*`）と `WP-5`（`lib/src/wire/wire_reasoning_effort.dart`, `lib/src/kanban/*`）は編集ファイルおよびテストファイルが **100% 非重複** であり、共有バレル `packages/agent_acp/lib/agent_acp.dart` の変更も不要である。
  - さらに `E3-4`（`stage3_architecture_and_purity_test.dart` L287・`kanban_unit_and_security_test.dart` L250）により `acp_kanban_app` は `agent_kernel` / `agent_drivers` / `agent_runtime` / `agent_acp.dart` を推移的に import 禁止のため、`WP-5` の単体・モックデーモン実装自体は `[D-1002]`/`[D-1010]`/`[D-1012]` 確定済み IF に基づき `WP-4` と並列実行可能である（ただし実デーモン起動を伴う `kanban_daemon_e2e_test.dart` / `kanban_bot_workbench_e2e_test.dart` の総合確認は `WP-4`・`WP-5` 統合後の `WP-6` で実施する）。
  - 単一担当で逐次実行する場合も `WP-1 → WP-2 → WP-3 → WP-4 → WP-5 → WP-6` の順でそのまま実行可能（並列数・特定モデル非依存）。

---

## 2. REQ・設計 ID・WP 対応マップ（`90_status.md` 転記正本）

全 `REQ-01`〜`REQ-07` および全 `D-1001`〜`D-1012` が漏れなく 1 つ以上の WP に割り当てられている。

| REQ | 対応設計 ID | 担当 WP | 証跡区分 | 確認ゲート概要 |
| :--- | :--- | :--- | :--- | :--- |
| **REQ-01** | `D-1001`, `D-1002`, `D-1003` | `WP-1`, `WP-6` | `E1`, `E3` | `agent_kernel` テスト（7 段階・パース・最近傍シフト・8 契約型 JSON 往復/互換）＋`E3-1` |
| **REQ-02** | `D-1002`, `D-1004`, `D-1005` | `WP-1`, `WP-2`, `WP-6` | `E1`, `E3` | `sys_llm_chat` `EINVAL`/監査・全 7 ドライバ `null` 不変/シフト/Gemini 2.5 非生成/Ollama `/api/show` モック HTTP＋一次資料突合 |
| **REQ-03** | `D-1006`, `D-1007` | `WP-2`, `WP-3`, `WP-6` | `E1`, `E3` | 6 段階優先順位・ターン上書き非永続・`PersonaContextLoader`・スナップショット復元/CLI 非復活・ゼロ HTTP `/context`・`RetrospectiveRunner` |
| **REQ-04** | `D-1006`, `D-1008`, `D-1009` | `WP-2`, `WP-3`, `WP-6` | `E1`, `E3` | `sys_spawn` 継承/上書き/`default`/`EINVAL`・Isolate/GreenTask 伝搬・Supervisor 保持・`StackedTask`/`BoardCard`/`BoardCoordinator`/`sys_dispatch_card` |
| **REQ-05** | `D-1010` | `WP-4`, `WP-6` | `E1`, `E3` | ACP `configOptions`（`thought_level`/未知キー 0）・モデル切替保持・`_meta` 単ターン上書き・`_fm_agent_os/*`・daemon `--reasoning-effort`（exit `64`/`stdout` 0） |
| **REQ-06** | `D-1011`, `D-1012` | `WP-4`, `WP-5`, `WP-6` | `E1`, `E3` | `acp_cli_client`（フラグ・`/effort`・`/status`・`/context`）・`acp_kanban_app`（CLI・Bridge・Server CSRF・UI/WS 同期）＋`E3-4` |
| **REQ-07** | `D-1001`, `D-1012` | `WP-1`〜`WP-6`（総合 `WP-6`） | `E1`, `E2` | 全ワークスペース `dart analyze` 0 件・全 4 パッケージ `dart test` 全件 pass・`E3-1`〜`E3-5`・Windows 3 `.exe` AOT ビルド＆SDK 除外 PATH 起動確認 |

---

## 3. 各 WP の詳細定義（WP-1 〜 WP-6）

### WP-1: `agent_kernel` 共通 `ReasoningEffort` 契約と 8 データモデル拡張

```text
WP-ID / 目的 / 対応REQ・設計ID:
  WP-1 / プロバイダ非依存の ReasoningEffort 順序型・パース・最近傍シフト純粋契約と、agent_kernel 8 契約型の後方互換拡張を実装する
  対応REQ: REQ-01, REQ-02(契約基盤), REQ-07(E3-1) / 対応設計ID: [D-1001], [D-1002], [D-1003]

必要な入力・参照版:
  - 基準ソース版: commit 829905128290ecfa0130e11988d5291d60b60576 (change nnsyklypqxuz)
  - 30_requirement.md §1 (REQ-01, REQ-07), §3.2 (B-01, B-02, B-04)
  - 40_specification.md §1.1-1.2, §2 ([D-1001]..[D-1003]), §3.2
  - 42_spec_kernel_and_drivers.md §1, §2, §3, §7

変更する範囲と維持する振る舞い:
  - 変更範囲: packages/agent_kernel 配下のみ（他パッケージは変更しない）。
  - 維持する振る舞い:
    1. E3-1 純粋性維持（[D-1001]）：外部パッケージ依存・stdout 参照・新規 dart:io import を一切追加しない。
    2. B-01 後方互換（[D-1003]）：新規フィールドが null の場合は既存 toJson() からキーを省略し、旧 JSON でキー欠落時はエラーなく null 復元する。
    3. 既存 packages/agent_kernel/test/* 全 19 テストファイルの挙動を不変に保つ。

作る成果:
  - 新規: packages/agent_kernel/lib/src/reasoning_effort.dart（[D-1002] enum/ParseResult/ShiftResult）
  - 変更: packages/agent_kernel/lib/agent_kernel.dart（export 追加）
  - 変更（8 契約型 [D-1003]）:
    packages/agent_kernel/lib/src/llm_driver.dart
    packages/agent_kernel/lib/src/persona_manifest.dart
    packages/agent_kernel/lib/src/process_profile.dart
    packages/agent_kernel/lib/src/stacked_task.dart
    packages/agent_kernel/lib/src/board_card.dart
    packages/agent_kernel/lib/src/syscall_hook.dart
    packages/agent_kernel/lib/src/audit_logger.dart
  - 新規テスト: packages/agent_kernel/test/reasoning_effort_test.dart（42_spec_kernel_and_drivers.md §7 の REQ-01 項目全件）

開始条件・依存:
  - 計画採用（PT-07 差分再レビュー通過・ready 整備完了・implement 開始指示）後に即開始可能。他 WP 依存なし。

完了条件・確認方法:
  - packages/agent_kernel 配下で `dart analyze` 0 件、および `dart test`（既存 19 ファイル＋新規 reasoning_effort_test.dart）が全件 pass すること。
  - [D-1002] の 7 段階順序・パース区別（omitted / explicitDefault / value / EINVAL）・最近傍シフト（空集合 ArgumentError・同距離低側タイブレーク）および [D-1003] の 8 契約型 JSON 往復・null 省略・SpawnSpec.hasExplicitReasoningEffort がテストで実証されていること。

統合先・後続への引き渡し:
  - 担当役: fm-dev-develop → 統合先: ワークスペース共通 change（leader 確認後 WP-2 へ引き渡し）。
  - 引き渡し契約: ReasoningEffort 公開 API と 8 契約型シグネチャ（[D-1002], [D-1003]）。

未実施・未解決:
  - なし（計画段階の仕様は確定済み）。
```

### WP-2: `agent_drivers` `sys_llm_chat`・全 7 プロバイダマッピング・永続化コーデック

```text
WP-ID / 目的 / 対応REQ・設計ID:
  WP-2 / sys_llm_chat 引数検証と監査記録、全 7 プロバイダドライバのペイロードマッピング＋最近傍シフト＋Ollama /api/show キャッシュ解決、および永続化・読込コーデック 3 種を実装する
  対応REQ: REQ-02, REQ-03(永続化/ペルソナ), REQ-04(BoardCard コーデック), REQ-07 / 対応設計ID: [D-1001], [D-1002], [D-1004], [D-1005], [D-1006]

必要な入力・参照版:
  - WP-1 完了後の agent_kernel 成果物
  - 40_specification.md §2 ([D-1004]..[D-1006]), §3.2, §3.3
  - 42_spec_kernel_and_drivers.md §4, §5, §6, §7
  - docs/cheatsheet/llm_reasoning_effort.md（一次資料突合用）

変更する範囲と維持する振る舞い:
  - 変更範囲: packages/agent_drivers 配下のみ。
  - 維持する振る舞い:
    1. B-01 未指定不変（[D-1005]）：request.reasoningEffort == null 時は全 7 ドライバで reasoning/thinking キーを一切出力せず既存 JSON と完全一致させる。
    2. B-03（[D-1005]）：Gemini 2.5 系で thinkingBudget/thinkingConfig を生成しない。
    3. B-04（[D-1005]）：Ollama off 指定時は think: false を送信し、boolean-only/未知モデルへ文字列を誤送出しない。
    4. ゼロ HTTP 境界（40_specification.md §3.2）：resolveReasoningEffortStatic / ReasoningEffortMapper.resolveStatic は外部 HTTP を一切発行しない。
    5. E3-3（stdout 0）・SessionSnapshotHeader.currentSchemaVersion = 1 維持・旧形式ファイル後方互換（[D-1006]）。

作る成果:
  - 新規: packages/agent_drivers/lib/src/llm/reasoning_effort_mapper.dart（[D-1004], [D-1005] 共有純粋リゾルバ＆モデルファミリ表）
  - 変更: packages/agent_drivers/lib/llm_drivers.dart（reasoning_effort_mapper.dart export 追加）
  - 変更（Router / 7 ドライバ [D-1004], [D-1005]）:
    packages/agent_drivers/lib/src/llm/llm_router.dart
    packages/agent_drivers/lib/src/llm/openai_driver.dart
    packages/agent_drivers/lib/src/llm/openrouter_driver.dart
    packages/agent_drivers/lib/src/llm/gemini_driver.dart
    packages/agent_drivers/lib/src/llm/ollama_driver.dart
    packages/agent_drivers/lib/src/llm/open_ai_compat_driver.dart
    packages/agent_drivers/lib/src/llm/nous_portal_driver.dart（継承確認・必要時明示オーバーライド）
    packages/agent_drivers/lib/src/llm/local_openai_compat_driver.dart（継承確認・必要時明示オーバーライド）
  - 変更（永続化・読込コーデック [D-1006]）:
    packages/agent_drivers/lib/src/session/session_snapshot_store.dart
    packages/agent_drivers/lib/src/context/persona_context_loader.dart
    packages/agent_drivers/lib/src/board/board_card_markdown_codec.dart
  - 新規・更新テスト（42_spec_kernel_and_drivers.md §7）:
    新規: packages/agent_drivers/test/llm_router_reasoning_effort_test.dart
    新規: packages/agent_drivers/test/provider_reasoning_effort_test.dart
    更新: packages/agent_drivers/test/session_snapshot_and_job_store_test.dart
    更新: packages/agent_drivers/test/execution_roots_and_config_fallback_test.dart（既存 PersonaContextLoader テスト群へ追記）
    更新: packages/agent_drivers/test/board_card_store_test.dart

開始条件・依存:
  - WP-1 完了（agent_kernel `dart analyze` / `dart test` pass 済み）。

完了条件・確認方法:
  - packages/agent_drivers 配下で `dart analyze` 0 件、および `dart test`（既存 27 ファイル＋新規 2 ファイル）が全件 pass すること。
  - 全 7 ドライバの buildRequestBody 出力（OpenRouterDriver 既知サブファミリ `openai/*`・`google/gemini-3+*` の最近傍シフト確認 [D-1005] を含む）および Ollama /api/show 正/負キャッシュ TTL（モック clock）・静的フォールバックが docs/cheatsheet/llm_reasoning_effort.md と整合していること。

統合先・後続への引き渡し:
  - 担当役: fm-dev-develop → 統合先: ワークスペース共通 change（leader 確認後 WP-3 へ引き渡し）。
  - 引き渡し契約: LlmRouter.resolveReasoningEffortStatic / ReasoningEffortMapper.resolveStatic / SessionModelState / PersonaContextLoader / BoardCardMarkdownCodec。

未実施・未解決:
  - なし（`RV-008` にて実在テストファイル名へ同期済み）。
```

### WP-3: `agent_runtime` 優先順位解決・サブエージェント継承・StackedTask/BoardCard 統合

```text
WP-ID / 目的 / 対応REQ・設計ID:
  WP-3 / ReasoningEffortResolver・ランタイム全経路・ゼロ HTTP 診断・サブエージェント継承/上書き/再試行保持・StackedTask/BoardCard/Prompts 統合を実装する
  対応REQ: REQ-03, REQ-04, REQ-07(E3-2/E3-3) / 対応設計ID: [D-1007], [D-1008], [D-1009]

必要な入力・参照版:
  - WP-1, WP-2 完了後の agent_kernel / agent_drivers 成果物
  - 40_specification.md §2 ([D-1007]..[D-1009]), §3.1, §3.2, §3.3
  - 42_spec_runtime_and_acp.md §1, §2, §3, §7

変更する範囲と維持する振る舞い:
  - 変更範囲: packages/agent_runtime 配下のみ。
  - 維持する振る舞い:
    1. 優先順位・副作用境界・失効規則は 40_specification.md §3.1–§3.3 に厳密準拠（ターン上書き非永続、再起動時 cliExplicit 非復活、Supervisor fallbackModel 切替時の抽象値保持）。
    2. ゼロ HTTP 境界（[D-1007]）：ContextInspectionService は外部 HTTP を一切呼ばず静的解決関数のみ使用する。
    3. E3-2（子 Isolate へ JjDriver を複製せず rawInit プリミティブ文字列のみ伝搬）・E3-3（stdout 0）。
    4. AgentPrompts Segment 0 の既存 Prefix キャッシュ構造および filterToolSchemasForPcb ソート順を維持する（[D-1009]）。

作る成果:
  - 変更（[D-1007] 解決・セッション・診断・Retrospective）:
    packages/agent_runtime/lib/src/process_runner.dart
    packages/agent_runtime/lib/src/kernel_bootstrap.dart（KernelBootstrapConfig.startupReasoningEffort と copyWith、および KernelBootstrap.create 内 consultConfigCustomizer での意図的省略 [D-1007]）
    packages/agent_runtime/lib/src/actor_session_manager.dart（_cloneConfigWithHooks への startupReasoningEffort 引き継ぎ、および runPrompt / resumeSession の modelOverride・reasoningEffortOverride・hasReasoningEffortOverride 対応 [D-1007]）
    packages/agent_runtime/lib/src/context_inspection_service.dart
    packages/agent_runtime/lib/src/retrospective_runner.dart
  - 変更（[D-1008] サブエージェント継承・Isolate/GreenTask・Supervisor）:
    packages/agent_runtime/lib/src/process_syscalls.dart
    packages/agent_runtime/lib/src/isolate_worker_host.dart
    packages/agent_runtime/lib/src/sub_agent_worker.dart
  - 変更（[D-1009] StackedTask・BoardCard・Prompts）:
    packages/agent_runtime/lib/src/stacked_task_manager.dart
    packages/agent_runtime/lib/src/board_coordinator.dart（_executeCardImplementation・_executeCardReview、および _executeResumeAfterAnswer の session.isSuspended 分岐・非サスペンド分岐双方での card.assignedReasoningEffort 伝搬 [D-1009]）
    packages/agent_runtime/lib/src/persona_board_syscalls.dart
    packages/agent_runtime/lib/src/prompts/agent_prompts.dart
  - 新規・更新テスト（42_spec_runtime_and_acp.md §7 の REQ-03/REQ-04 観点全件）:
    新規: packages/agent_runtime/test/reasoning_effort_runtime_integration_test.dart（優先順位・_cloneConfigWithHooks 引き継ぎと consultConfigCustomizer 省略・スナップショット復元/CLI 非復活・ゼロ HTTP 診断・Retrospective/sys_ask_persona・sys_spawn 継承/上書き/default/EINVAL・Isolate/GreenTask 伝搬・ChildRunningSnapshot・Supervisor fallbackModel 保持・StackedTask/BoardCoordinator［resumeSession サスペンド/非サスペンド両分岐含む］/sys_dispatch_card）
    既存回帰確認: packages/agent_runtime/test/*（全 25 既存テストファイル）

開始条件・依存:
  - WP-1 および WP-2 完了（agent_kernel / agent_drivers `dart analyze` / `dart test` pass 済み）。

完了条件・確認方法:
  - packages/agent_runtime 配下で `dart analyze` 0 件、および `dart test`（既存 25 ファイル＋新規 1 ファイル）が全件 pass すること。
  - 42_spec_runtime_and_acp.md §7 の REQ-03・REQ-04 全観点（_cloneConfigWithHooks / consultConfigCustomizer、ActorSessionManager.resumeSession および BoardCoordinator._executeResumeAfterAnswer の isSuspended 分岐・非サスペンド分岐双方での card.assignedReasoningEffort 伝搬を含む）が自動テストで確認されていること。

統合先・後続への引き渡し:
  - 担当役: fm-dev-develop → 統合先: ワークスペース共通 change（leader 確認後 WP-4 / WP-5 へ引き渡し）。
  - 引き渡し契約: ReasoningEffortResolver・KernelBootstrapConfig.startupReasoningEffort（copyWith / _cloneConfigWithHooks 引き継ぎ・consultConfigCustomizer 省略）・ActorSessionManager.runPrompt & resumeSession(modelOverride / reasoningEffortOverride / hasReasoningEffortOverride)・ContextInspectionRequest/Report・StackedTaskManager・BoardCoordinator 公開シグネチャ。

未実施・未解決:
  - なし（計画段階の仕様は確定済み）。
```

### WP-4: `agent_acp` ACP Server・`agent_os_daemon`・`acp_cli_client` 統合

```text
WP-ID / 目的 / 対応REQ・設計ID:
  WP-4 / ACP v1 configOptions (thought_level)・session/set_config_option・_meta 一時上書き・_fm_agent_os/*・agent_os_daemon --reasoning-effort・acp_cli_client (/effort, /status, /context) を実装する
  対応REQ: REQ-05, REQ-06(CLI), REQ-07(E3-3/E3-5) / 対応設計ID: [D-1010], [D-1011]

必要な入力・参照版:
  - WP-3 完了後の agent_runtime 成果物
  - 40_specification.md §1.2, §2 ([D-1010], [D-1011]), §3.1-§3.3
  - 42_spec_runtime_and_acp.md §4, §5, §7
  - docs/cheatsheet/acp_protocol.md, docs/cheatsheet/llm_reasoning_effort.md

変更する範囲と維持する振る舞い:
  - 変更範囲: packages/agent_acp の ACP Server / Daemon / CLI 配下のみ（lib/src/kanban/*・lib/src/wire/*・bin/acp_kanban_app.dart は一切編集しない）。
  - 維持する振る舞い:
    1. ACP v1 Extensibility 規約（[D-1010]）：標準応答ルート直下に未知独自プロパティを追加せず、category: 'thought_level' を使用する。
    2. E3-3（stdout 純度）：agent_os_daemon 不正引数は stderr のみ出力・stdout 0 バイト・終了コード 64。
    3. E3-5：SSRF 緩和フラグ・クラッシュ注入バックドアを一切追加しない。
    4. 優先順位・副作用境界・状態保持（40_specification.md §3.1–§3.3, [D-1010]）：AcpServer._customizeBootstrapConfig での startupReasoningEffort 転送、_onSetConfigOption のスナップショット保存ガード（isBotMode || isSuspended 時のみ保存し Mode A 作業コピーを汚さないこと）、_onStackUpdate の全フィールド事前検証による失敗時副作用 0、モデル切替（configId: 'model'）時の effort 抽象値保持（B-02）、_meta 上書きの単ターン限定、および _onSessionPrompt での boundTask.assignedReasoningEffort フォールバック補完と _fm_agent_os/session_resume 対応を守る。

作る成果:
  - 変更（[D-1010] ACP Server / Daemon）:
    packages/agent_acp/lib/src/acp_server.dart
    packages/agent_acp/bin/agent_os_daemon.dart
  - 変更（[D-1011] CLI Runner / Context Formatter）:
    packages/agent_acp/lib/src/cli/acp_cli_runner.dart
    packages/agent_acp/lib/src/cli/context_inspect_formatter.dart
  - 新規・更新テスト（42_spec_runtime_and_acp.md §7 の REQ-05 / REQ-06 CLI 観点全件）:
    新規: packages/agent_acp/test/acp_reasoning_effort_and_cli_test.dart（_customizeBootstrapConfig の startupReasoningEffort 転送・session/new & set_config_option の currentValue［セッション選択値、未選択時 'default'］と "default" 下位継承ラベル・Mode A スナップショット非汚染ガード・_onStackUpdate 事前検証副作用 0・モデル切替保持・_meta 単ターン上書き・_onSessionPrompt の boundTask.assignedReasoningEffort 補完・_fm_agent_os/*［session_resume 含む］・daemon exit 64/stdout 0・AcpCliRunner --reasoning-effort / /effort / /status / /context text&JSON）
    既存回帰確認（Kanban E2E と build/*.exe 依存テストを除く）: acp_server_test.dart, acp_workbench_rpc_test.dart, acp_cli_and_purity_test.dart, cli_context_inspect_and_bot_commands_test.dart, acp_stage3_team_and_cli_test.dart, multiprocess_stdout_purity_test.dart

開始条件・依存:
  - WP-3 完了（agent_runtime `dart analyze` / `dart test` pass 済み）。
  - WP-5 と同時並列実行可能（編集ファイル 0 重複・agent_acp.dart 無変更）。

完了条件・確認方法:
  - packages/agent_acp 配下で `dart analyze` 0 件。
  - 新規 acp_reasoning_effort_and_cli_test.dart および上記 ACP/CLI 既存テスト群が全件 pass すること。
  - AcpServer._customizeBootstrapConfig の startupReasoningEffort 転送、_onSetConfigOption のスナップショット保存ガード（isBotMode || isSuspended のみ保存・Mode A 非汚染）、_onStackUpdate の全フィールド事前検証（失敗時副作用 0）、configOptions（id: 'reasoning_effort'）の currentValue（未選択時 'default'）および "default" 選択肢の下位継承ラベル表示、_onSessionPrompt の boundTask.assignedReasoningEffort フォールバック補完と _fm_agent_os/session_resume 対応、CLI `/effort`・`/status` 表示（[D-1010], [D-1011]）、ならびに daemon 不正引数時 exit 64・stdout 0・stderr 非空・configOptions ルート未知キー 0 がテストで実証されていること。

統合先・後続への引き渡し:
  - 担当役: fm-dev-develop → 統合先: WP-6（WP-5 と合流して Kanban-Daemon E2E・3 .exe AOT ビルド・全テストを実行）。

未実施・未解決:
  - なし（計画段階の仕様は確定済み）。
```

### WP-5: `agent_acp` Kanban（CLI・Bridge・Server・Web UI）＋ Wire 純粋ヘルパ

```text
WP-ID / 目的 / 対応REQ・設計ID:
  WP-5 / acp_kanban_app の --reasoning-effort 転送、KanbanAcpBridge/KanbanServer API (POST /api/reasoning_effort・カード作成/実行/チャット伝搬)、および Web UI ドロップダウン・バッジを E3-3/E3-4 純粋性を維持して実装する
  対応REQ: REQ-06(Kanban), REQ-07(E3-3/E3-4/E3-5) / 対応設計ID: [D-1012]

必要な入力・参照版:
  - 基準ソース版（および WP-3 完了後のワークスペース状態；WP-4 と並列実行可）
  - 40_specification.md §1.2 (E3-3, E3-4), §2 ([D-1002], [D-1010], [D-1012]), §3.2
  - 42_spec_runtime_and_acp.md §6, §7

変更する範囲と維持する振る舞い:
  - 変更範囲: packages/agent_acp/lib/src/wire/wire_reasoning_effort.dart（新規）および packages/agent_acp/lib/src/kanban/*・test/kanban_*_test.dart のみ（acp_server.dart・bin/agent_os_daemon.dart・lib/src/cli/*・lib/agent_acp.dart は一切編集しない）。
  - 維持する振る舞い:
    1. E3-3 / E3-4 厳守（stage3_architecture_and_purity_test.dart L287・kanban_unit_and_security_test.dart L250）：wire_reasoning_effort.dart は stdout 参照 0（E3-3）かつ package:agent_kernel を import しない Dart 標準ライブラリのみの純粋実装とし、acp_kanban_app 推移 import グラフに package:agent_kernel / agent_drivers / agent_runtime / package:agent_acp/agent_acp.dart を一切含めない（E3-4）。
    2. 外部 CDN URL（http(s)://）0・InternetAddress.loopbackIPv4 (127.0.0.1) 固定・既存 CSRF 検証維持・E3-5 バックドア 0。

作る成果:
  - 新規（E3-3 / E3-4 準拠 Wire 純粋バリデータ）:
    packages/agent_acp/lib/src/wire/wire_reasoning_effort.dart（[D-1002] と同一の許可トークン集合 default/off/minimal/low/medium/high/xhigh/max を検証する Dart stdlib のみ・stdout 参照 0・package:agent_kernel 非 import の純粋関数）
  - 変更（[D-1012] Kanban CLI / Bridge / Server / Web UI）:
    packages/agent_acp/lib/src/kanban/kanban_cli_runner.dart
    packages/agent_acp/lib/src/kanban/kanban_acp_bridge.dart（KanbanAcpBridge.getState() への状態反映、および setReasoningEffort の任意 personaId / contextId 対応 [D-1012]）
    packages/agent_acp/lib/src/kanban/kanban_server.dart（POST /api/reasoning_effort の任意 personaId / contextId 受理を含む [D-1012]）
    packages/agent_acp/lib/src/kanban/kanban_ui_assets.dart
    packages/agent_acp/lib/src/kanban/kanban_ui_script.dart（[Start Card] / [Resume Card] / [Run] 実行時の reasoningEffort 送信、および "default" 選択時にドロップダウン表示が巻き戻らない同期処理 [D-1012]）
  - 更新テスト（42_spec_runtime_and_acp.md §7 の REQ-06 Kanban 観点）:
    packages/agent_acp/test/kanban_unit_and_security_test.dart（--reasoning-effort 転送・不正値 exit 64・wire_reasoning_effort.dart の stdout 0 / E3-4 import 境界）
    packages/agent_acp/test/kanban_workbench_server_test.dart（KanbanAcpBridge.getState()・POST /api/reasoning_effort［任意 personaId/contextId 含む］・CSRF・400・カード作成/実行/チャット伝搬）
    packages/agent_acp/test/kanban_workbench_ui_test.dart（#session-reasoning-effort・"default" 選択時の非巻き戻り・#nc-reasoning-effort・[Start Card]/[Resume Card]/[Run] 実行時 reasoningEffort 送信・effort バッジ・外部 CDN 0）

開始条件・依存:
  - 推奨開始点: WP-3 完了後、WP-4 と並列開始（ACP JSON-RPC 契約 [D-1010]・[D-1012] は確定済みでありコンパイル依存も非重複）。
  - 注記: 実デーモンを起動する kanban_daemon_e2e_test.dart / kanban_bot_workbench_e2e_test.dart の合流検証は WP-4・WP-5 双方完了後の WP-6 で実施する。

完了条件・確認方法:
  - packages/agent_acp 配下で `dart analyze` 0 件。
  - kanban_unit_and_security_test.dart・kanban_workbench_server_test.dart・kanban_workbench_ui_test.dart が全件 pass し、wire_reasoning_effort.dart の E3-3（stdout 0）/ E3-4（package:agent_kernel 等エンジン推移 import 0・外部 CDN 0・loopbackIPv4 固定）、CSRF 保護、KanbanAcpBridge.getState() 同期、setReasoningEffort / POST /api/reasoning_effort の任意 personaId/contextId 対応、[Start Card]/[Resume Card]/[Run] の reasoningEffort 送信、および "default" 選択時に UI ドロップダウンが巻き戻らないこと（[D-1012]）が確認されていること。

統合先・後続への引き渡し:
  - 担当役: fm-dev-develop → 統合先: WP-6（WP-4 と合流して Kanban-Daemon E2E・3 .exe AOT ビルド・全パッケージ総合検証を実行）。

未実施・未解決:
  - なし（`RV-002` にて `42_spec_runtime_and_acp.md` §6 と整合済み）。
```

### WP-6: 統合・Windows 3 `.exe` AOT ビルド・独立総合検証（`fm-dev-tester`）

```text
WP-ID / 目的 / 対応REQ・設計ID:
  WP-6 / WP-1〜WP-5 の全成果を統合し、Windows 3 .exe AOT ビルドを先行生成した上で全 4 パッケージ回帰テスト・E3-1〜E3-5 純粋性検査・Kanban-Daemon E2E・実バイナリ起動確認および一次資料突合の独立証跡（E1/E2/E3）を採取する
  対応REQ: REQ-07（および REQ-01〜REQ-06 の統合・回帰確認） / 対応設計ID: [D-1001]〜[D-1012] 全件

必要な入力・参照版:
  - WP-1〜WP-5 完了・統合後のワークスペース全体
  - 30_requirement.md §1-§2, 40_specification.md §5, 42_spec_kernel_and_drivers.md §7, 42_spec_runtime_and_acp.md §7
  - docs/cheatsheet/llm_reasoning_effort.md

変更する範囲と維持する振る舞い:
  - 変更範囲: 本 WP は原則として検証専用（ソース改変は行わない）。必要時のみ Kanban-Daemon 結合テスト（kanban_daemon_e2e_test.dart / kanban_bot_workbench_e2e_test.dart）の検証ケース追加を leader 承認下で実施し、不具合発見時は担当 WP へ差し戻す。
  - 維持する振る舞い: 既存 89 テストファイル全件 pass・dart analyze 0 件・E3-1〜E3-5 全件 pass・3 .exe AOT ビルド＆SDK 除外 PATH 起動成功。

作る成果:
  - ビルド成果物（build/ 配下、テスト実行前に生成）:
    build/agent_os_daemon.exe
    build/acp_cli_client.exe
    build/acp_kanban_app.exe
  - 独立検証証跡レポート（E1: analyze/test 全ログ、E2: 3 .exe ビルド＆SDK 除外 PATH --help/stdout 純度ログ、E3: E3-1〜E3-5 および cheatsheet 突合結果）→ fm-dev-acceptance へ引き渡し。

開始条件・依存:
  - WP-1, WP-2, WP-3, WP-4, WP-5 のすべてが完了し、個別パッケージの analyze/test が通過していること。

完了条件・確認方法:
  - §4.2 の実行順序（1. 全ワークスペース dart analyze → 2. 3 .exe dart compile exe → 3. 全 4 パッケージ dart test [stage3_architecture_and_purity_test.dart / multiprocess_stdout_purity_test.dart / kanban_*_e2e_test.dart 含む] → 4. 3 .exe SDK 除外 PATH --help 起動確認）がすべてエラー 0・全件 pass で完了すること。
  - クラウド 5 プロバイダ実機ライブ疎通は 30_requirement.md §2 の対象外扱いとし、モック HTTP＋一次資料突合結果を明記すること。

統合先・後続への引き渡し:
  - 担当役: fm-dev-tester（検証実行・証跡採取）＋ leader（統合管理） → 引き渡し先: fm-dev-acceptance（REQ-01〜REQ-07 最終受け入れ判定）および 90_status.md 更新。

未実施・未解決:
  - なし（WP-1〜WP-5 完了後に開始）。
```

---

## 4. 同時編集ゼロ（ファイル所有権）マトリクスと統合手順

### 4.1 ファイル所有権マトリクス（同時編集 0 件保証）

| 所有 WP | 専有対象ディレクトリ・ファイル（他 WP は読取専用） | 共有バレル変更 |
| :--- | :--- | :--- |
| **WP-1** | `packages/agent_kernel/lib/src/reasoning_effort.dart`（新規）、`lib/agent_kernel.dart`、`lib/src/{llm_driver,persona_manifest,process_profile,stacked_task,board_card,syscall_hook,audit_logger}.dart`、`test/reasoning_effort_test.dart` | `agent_kernel.dart`（WP-1 専有） |
| **WP-2** | `packages/agent_drivers/lib/src/llm/{reasoning_effort_mapper,llm_router,openai_driver,openrouter_driver,gemini_driver,ollama_driver,open_ai_compat_driver,nous_portal_driver,local_openai_compat_driver}.dart`、`lib/llm_drivers.dart`、`lib/src/session/session_snapshot_store.dart`、`lib/src/context/persona_context_loader.dart`、`lib/src/board/board_card_markdown_codec.dart`、`test/{llm_router_reasoning_effort,provider_reasoning_effort,session_snapshot_and_job_store,execution_roots_and_config_fallback,board_card_store}_test.dart` | `llm_drivers.dart`（WP-2 専有） |
| **WP-3** | `packages/agent_runtime/lib/src/{process_runner,kernel_bootstrap,actor_session_manager,context_inspection_service,retrospective_runner,process_syscalls,isolate_worker_host,sub_agent_worker,stacked_task_manager,board_coordinator,persona_board_syscalls}.dart`、`lib/src/prompts/agent_prompts.dart`、`test/reasoning_effort_runtime_integration_test.dart` | `agent_runtime.dart`（変更不要） |
| **WP-4** | `packages/agent_acp/lib/src/acp_server.dart`、`bin/agent_os_daemon.dart`、`lib/src/cli/{acp_cli_runner,context_inspect_formatter}.dart`、`test/acp_reasoning_effort_and_cli_test.dart` | `agent_acp.dart`（変更不要） |
| **WP-5** | `packages/agent_acp/lib/src/wire/wire_reasoning_effort.dart`（新規）、`lib/src/kanban/{kanban_cli_runner,kanban_acp_bridge,kanban_server,kanban_ui_assets,kanban_ui_script}.dart`、`test/kanban_{unit_and_security,workbench_server,workbench_ui}_test.dart` | なし（`agent_acp.dart` 非参照） |
| **WP-6** | `build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe`（生成物のみ）。ソース変更なし（結合テスト追記時のみ `test/kanban_*_e2e_test.dart`） | なし |

### 4.2 最終統合・AOT ビルド・全回帰テストの必須実行順序（`WP-6`）

> **重要制約**: `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（L83–85, L378–550）は `build/agent_os_daemon.exe`・`build/acp_cli_client.exe`・`build/acp_kanban_app.exe` を直接参照して単体起動・`initialize`・`KANBAN_READY`・AOT `stdout` 純度を検証する。**必ず全パッケージ回帰テスト（特に `agent_acp`）の実行前に 3 `.exe` を最新ソースから `dart compile exe` で再生成すること。**

1. **統合・静的解析ゲート（leader / `fm-dev-tester`）**:
   - WP-1〜WP-5 の差分統合後、リポジトリルートおよび全 4 パッケージで `dart analyze` を実行し警告・エラー 0 件を確認する。
2. **Windows 3 `.exe` AOT ビルド（テスト実行前必須）**:
   ```powershell
   New-Item -ItemType Directory -Force build | Out-Null
   dart compile exe packages/agent_acp/bin/agent_os_daemon.dart -o build/agent_os_daemon.exe
   dart compile exe packages/agent_acp/bin/acp_cli_client.dart  -o build/acp_cli_client.exe
   dart compile exe packages/agent_acp/bin/acp_kanban_app.dart  -o build/acp_kanban_app.exe
   ```
3. **全 4 パッケージ回帰・新規・純粋性テスト（`E1`）**:
   - `packages/agent_kernel`: `dart test`
   - `packages/agent_drivers`: `dart test`
   - `packages/agent_runtime`: `dart test`
   - `packages/agent_acp`: `dart test`（`stage3_architecture_and_purity_test.dart`, `multiprocess_stdout_purity_test.dart`, `kanban_daemon_e2e_test.dart`, `kanban_bot_workbench_e2e_test.dart` 全件含む）
4. **実バイナリ `--help`・SDK 除外 PATH・`stdout` 純度確認（`E2`）**:
   - `dart` / `mise` を除外したクリーン `PATH` 下で 3 `.exe` の `--help` に `--reasoning-effort` が表示され、`agent_os_daemon.exe --reasoning-effort invalid` が終了コード `64`・`stdout` 0 バイト・`stderr` 非空で終了することを確認する。
5. **一次資料・設計突合と受け入れ引き渡し（`E3`）**:
   - `docs/cheatsheet/llm_reasoning_effort.md` と全 7 ドライバ・ACP 仕様を突合し、`WP-6` 証跡一式を `fm-dev-acceptance` へ引き渡す。

---

## 5. 今開始できる作業 / 開始できない作業と条件

### 5.1 今開始できる作業（計画フェーズ内）
- **`PT-07`（`fm-dev-reviewer` 独立差分再レビュー）**: `PT-06a`（`40_specification.md`, `42_spec_kernel_and_drivers.md`, `42_spec_runtime_and_acp.md`）および `PT-06b`（本 `41_work_packages.md`）への `RV-002`〜`RV-009` 反映が揃い次第、差分再レビューを即開始可能。
- **計画最終整備（`RV-001` 解消・`ready` 確定）**: `PT-07` で残存阻害事項 0 件を確認後、plan leader が `60_review_packet.md`, `env_manifest.md`, `docs/plan_index.md`, `90_status.md` を整備して `ready` を返却可能。

### 5.2 今開始できない作業と開始条件（`implement` フェーズ）
- **`WP-1`（`agent_kernel`）**: 現在は `fm-dev-plan` 単独実行中のため着手不可。開始条件＝`PT-07` 差分再レビュー通過・計画 `ready` 整備完了・利用者からの `implement` 開始指示（仕様上の未決事項は 0 件のため、指示後ただちに開始可能）。
- **`WP-2`（`agent_drivers`）**: `WP-1` 完了・テスト pass 後。
- **`WP-3`（`agent_runtime`）**: `WP-1`・`WP-2` 完了・テスト pass 後。
- **`WP-4`（`agent_acp` Server/Daemon/CLI）**: `WP-3` 完了・テスト pass 後。
- **`WP-5`（`agent_acp` Kanban）**: `WP-3` 完了後（`WP-4` と同時並列開始可）。
- **`WP-6`（統合・3 `.exe` ビルド・独立総合検証）**: `WP-1`〜`WP-5` 全完了後。

### 5.3 実装前の未決事項（解消状況：未決 0 件）
初回策定（`PT-04`）および初回レビュー（`PT-05`）で挙がっていた以下 2 件の整合確認事項は、`PT-06a` / `PT-06b` にてすべて解消済みであり、未決事項は **0 件** である。
1. **`[D-1012]` `KanbanCliRunner` の import 規約整合（`RV-002` — 解消済み）**: `42_spec_runtime_and_acp.md` §6 と `WP-5` の双方を `packages/agent_acp/lib/src/wire/wire_reasoning_effort.dart`（Dart stdlib のみ・`stdout` 参照 0［`E3-3`］・`package:agent_kernel` 非 import［`E3-4`］）採用へ同期済み。
2. **`42_spec_kernel_and_drivers.md` §7 の既存テストファイル名（`RV-008` — 解消済み）**: `42_spec_kernel_and_drivers.md` §7 と `WP-2` の双方を実在テストファイル `packages/agent_drivers/test/execution_roots_and_config_fallback_test.dart`（および `KanbanAcpBridge.getState()` 表記）へ同期済み。
