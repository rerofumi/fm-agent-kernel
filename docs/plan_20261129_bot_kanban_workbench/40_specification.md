# 40_specification.md — マルチペルソナ仮 Bot ＆ カンバン統合ワークベンチ 全体設計仕様書

- **プラン**: `docs/plan_20261129_bot_kanban_workbench/`
- **プロセス区分**: `Full`（`worklog: disabled`）
- **基準ソース版**: Git / Jujutsu colocated `HEAD` commit `90e64b458d1318ff2e45654059387f6f2d6e9e1f` ＋ Phase 1〜3 受入完了済み作業ツリー
- **関連正本文書**:
  - 要望・利用場面・要求正本: [10_claim.md](./10_claim.md), [20_app_requirement.md](./20_app_requirement.md), [30_requirement.md](./30_requirement.md)
  - マスター計画・先行仕様参照: [00_nextplan.md](../plan_20261129_profiles_and_skills/00_nextplan.md), [先行 40_specification.md](../plan_20261129_profiles_and_skills/40_specification.md)（`D-801`〜`D-818`）
  - 実測技術リファレンス: [bot_kanban_workbench_boundaries.md](../cheatsheet/bot_kanban_workbench_boundaries.md), [personas_skills_and_session_resume.md](../cheatsheet/personas_skills_and_session_resume.md)
  - 進捗正本: [90_status.md](./90_status.md)
- **機能別詳細設計書（分割仕様）**:
  1. カンバン永続化・VFS 書込保護・再起動突合・職務分掌ガード・二階層実行予算（`REQ-01`〜`REQ-03`）: [42_spec_board_sod_and_budget.md](./42_spec_board_sod_and_budget.md)
  2. ペルソナ間連携システムコール・内部 `BoardEventBus`・スキル成熟度結線・ACP `_fm_agent_os/*` 拡張（`REQ-04`〜`REQ-05`）: [42_spec_persona_syscalls_and_acp.md](./42_spec_persona_syscalls_and_acp.md)
  3. Pure-Wire 仮 Bot ＆ カンバン統合 HTTP/WebSocket サーバー・マルチセッションブリッジ・3 ペイン Web UI・非回帰完結（`REQ-06`〜`REQ-08`）: [42_spec_pure_wire_workbench_app.md](./42_spec_pure_wire_workbench_app.md)

---

## 1. 全体アーキテクチャと 4 パッケージ責務境界・純粋性維持規約

D-901: 4 パッケージ責務境界と `E3-1`〜`E3-5` 純粋性維持・横断ロック階層・共通エラーコード規約（[REQ-01]〜[REQ-08]）

本計画（Phase 4）は、先行 Phase 1〜3（`D-801`〜`D-818`）で確立した 4 パッケージ単方向依存 DAG（`agent_kernel` ← `agent_drivers` ← `agent_runtime` ← `agent_acp`）、保護リング（Ring 0 / Ring 2 / Ring 3）、7 LLM プロバイダ対応の 3 セグメントプロンプトキャッシュ、および `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` が強制する `E3-1`〜`E3-5` 機械検査を 100% 維持したまま、カンバン永続化・職務分掌・二階層予算・ペルソナ間連携・Pure-Wire 統合ワークベンチアプリケーションを完成させる。

```mermaid
flowchart TB
    subgraph UI["Browser / Test Harness (127.0.0.1 Loopback Only, Zero External URL, CSRF Protected)"]
        P1["Pane 1: Bot Chat & Team Room"]
        P2["Pane 2: Kanban Task Board"]
        P3["Pane 3: Persona & Growth Timeline"]
    end

    subgraph WIRE["packages/agent_acp/lib/src/kanban + wire (Pure-Wire App: ZERO Engine Imports [E3-4])"]
        KCLI["KanbanCliRunner (--bot-home / --default-model / VM-vs-AOT Daemon Resolver)"]
        KSRV["KanbanServer (127.0.0.1 HTTP REST + /ws + KanbanCsrfGuard)"]
        KBRG["KanbanAcpBridge (Multi-Actor Session Map + Mode A stack_* Fallback)"]
    end

    subgraph ACP["packages/agent_acp (ACP v1 stdio Daemon: agent_os_daemon)"]
        ASRV["AcpServer (persona_* / board_* / growth_revert / skill_promote_shared)"]
        AMAP["AcpEventMapper (session/update._meta['fm_agent_os/actor'])"]
    end

    subgraph RT["packages/agent_runtime (Orchestration / Board Pipeline / Two-Tier Quota)"]
        ASM["ActorSessionManager (card:* Telemetry Deferral + Resume)"]
        BCOORD["BoardCoordinator + BoardEventBus + BoardExecutionRunner"]
        STM["StackedTaskManager (Workspace Persistence on dispose + Topological Sync)"]
        BSYSC["Board & Persona Syscalls (sys_ask_persona / sys_dispatch_card / sys_board_transition)"]
        HOOK["CardImplementationTrackerHook + VfsAclPolicyBuilder (/workspace/board ACL)"]
        BJS["BackgroundJobScheduler + RetrospectiveRunner"]
    end

    subgraph DRV["packages/agent_drivers (YAML / Markdown / FS / JJ / LLM)"]
        BSTORE["BoardCardStore + BoardCardMarkdownCodec (card.md & Mode A .json)"]
        GDRV["GrowthRevertDriver (jj revert --onto 2-Stage) + SharedSkillPromoter"]
        JJ["JjDriver (sharedMutex + allocateCardWorkspace) + JjRepositoryLockRegistry"]
        LLM["LlmRouter (uncachedPromptTokens Accounting) + ProviderExecutionQueue"]
    end

    subgraph KRN["packages/agent_kernel (Ring 0 Pure TCB: collection, crypto, meta, path ONLY [E3-1])"]
        BCARD["BoardCard + BoardCardState + CardBudget + PendingInputPrompt + BoardStateMachine"]
        QUOTA["ResourceQuota + QuotaConsumption + QuotaLedger (uncachedPromptTokens Conservation)"]
        VFS["VfsNamespace (readOnlySubpaths + readOnlyExceptionSubpaths)"]
    end

    UI <-->|"HTTP / WS (127.0.0.1)"| KSRV
    KCLI --> KSRV --> KBRG
    KBRG <-->|"stdio NDJSON [E3-3]"| ASRV
    ASRV --> AMAP & ASM & BCOORD & GDRV
    BCOORD --> STM & BSTORE & ASM & BJS & JJ
    ASM --> BSYSC & HOOK
    BSTORE & GDRV & JJ & LLM --> BCARD & QUOTA & VFS
    BCOORD & STM & BSYSC & HOOK --> BCARD & QUOTA & VFS
```

### 1.1 パッケージ別の新規・変更ファイルマップと `E3-1`〜`E3-5` 純粋性厳守規則

| パッケージ | 新規作成ファイル（`lib/src/` 配下） | 変更する既存ファイル | 厳守する依存・純粋性制約（[`bot_kanban_workbench_boundaries.md`](../cheatsheet/bot_kanban_workbench_boundaries.md) 実測確認済み） |
| :--- | :--- | :--- | :--- |
| **`packages/agent_kernel`** | `board_card.dart`（`BoardCard`, `BoardCardState`, `CardBudget`, `PendingInputPrompt`, `BoardDiscussionEntry`, `BoardActorType`, `BoardStateMachine`） | `agent_kernel.dart`, `pcb.dart`, `quota.dart`, `stacked_task.dart`, `vfs_namespace.dart` | **`E3-1` 厳守**: `pubspec.yaml` への `yaml`/`http`/`win32`/`html`/上位パッケージ追加禁止。`card.md` の YAML パースは一切含めず純粋データ契約・遷移関数のみ置く。コード・コメント・文字列リテラル内に裸の単語 `stdout` や `HttpClient`/`HttpServer` を含めない。 |
| **`packages/agent_drivers`** | `board/board_card_markdown_codec.dart`, `board/board_card_store.dart`, `skills/growth_revert_driver.dart`, `skills/shared_skill_promoter.dart` | `agent_drivers.dart`, `fs_jj_drivers.dart`, `skill_drivers.dart`, `jj/jj_driver.dart`, `jj/jj_workspace_ops.dart`, `skills/skill_telemetry_updater.dart`, `llm/llm_router.dart`, `exec/sys_exec_classifier.dart` | **`E3-2` / `E3-3` 厳守**: `package:yaml` 解析・YAML Frontmatter 生成は本パッケージに集約する。`jj_driver.dart` の `final AsyncMutex _mutex` 宣言は厳密に **1 箇所のみ** を維持する。直接 `stdout.*` や `: stdout` は禁止（警告は `stderr.writeln` のみ）。`jj` 検索は `description(substring:"[growth:")` を使い（`glob:` 禁止、`TA-P4-03`）、成長コミット確定はパス限定 `jj commit` とする。 |
| **`packages/agent_runtime`** | `board_coordinator.dart`（`BoardCoordinator`, `BoardEventBus`, `BoardExecutionRunner`, `CardImplementationTrackerHook`）, `persona_board_syscalls.dart`（`sys_ask_persona`, `sys_dispatch_card`, `sys_board_transition`） | `agent_runtime.dart`, `kernel_bootstrap.dart`（`VfsAclPolicyBuilder` 含む）, `process_syscalls.dart`, `actor_session_manager.dart`, `stacked_task_manager.dart`, `background_job_scheduler.dart`, `isolate_worker_host.dart`, `context_inspection_service.dart`, `prompts/agent_prompts.dart` | **`E3-2` / `E3-3` 厳守**: `process_runner.dart`（`LeadAgent`）と `prompts/agent_prompts.dart` は `agent_drivers` 非依存を維持。`child_isolate_bootstrap.dart` と `sub_agent_worker.dart` にはコメントを含め `JjDriver` / `jj_driver` の文字列を書かない。`stdout` 参照禁止。 |
| **`packages/agent_acp`** | `kanban/kanban_ui_styles.dart`, `kanban/kanban_ui_script.dart`（必要に応じて純粋文字列分割；`kanban_ui_assets.dart` から集約） | `lib/src/acp_server.dart`, `lib/src/acp_event_mapper.dart`, `lib/src/kanban/kanban_cli_runner.dart`, `lib/src/kanban/kanban_acp_bridge.dart`, `lib/src/kanban/kanban_server.dart`, `lib/src/kanban/kanban_ui_assets.dart` | **`E3-3` / `E3-4` / `E3-5` 厳守**: ① `bin/acp_kanban_app.dart` および `lib/src/kanban/**/*.dart`（＋ `lib/src/wire/*`）から `package:agent_kernel*` / `agent_drivers*` / `agent_runtime*` / `package:agent_acp/agent_acp.dart` を **1 件も import しない**。② `kanban_ui_assets.dart` と分割 UI ファイル全文・配信 HTML に `https?://` を **1 文字も含めない**（SVG `xmlns` も省略必須、`TA-P4-06`）。③ `kanban_server.dart` は `InternetAddress.loopbackIPv4` 限定とし `'0.0.0.0'` / `'anyIPv4'` を含めない。④ `KANBAN_READY url=http://127.0.0.1:<port>/` 出力を維持する。⑤ 禁止 CLI フラグ語彙を含めない。 |

---

## 2. 設計項目 ID 一覧（`D-901` 〜 `D-920`）と REQ 対応マトリクス

先行プランまでの全設計項目 ID（`D-001`〜`D-818`）と重複しない **`D-901` 〜 `D-920`**（計 20 件）を一意に付与する。機械照合で定義と参照を区別できるよう、各設計 ID の定義（行頭 `D-9xx: <項目名>`）は下表の「正式定義箇所」に **1 箇所のみ** 置き、他箇所での参照は `[D-9xx]` と記述する。

### 2.1 設計項目 ID 全一覧

| 設計 ID | 設計項目名 | 対応 REQ | 正式定義箇所 |
| :--- | :--- | :--- | :--- |
| **`D-901`** | 4 パッケージ責務境界と `E3-1`〜`E3-5` 純粋性維持・横断ロック階層・共通エラーコード規約 | `REQ-01`〜`REQ-08` | 本書 §1 |
| **`D-902`** | Ring 0 純粋契約 `BoardCard` / `BoardCardState`（`todo`/`running` 互換）・`CardBudget`・`PendingInputPrompt` | `REQ-01`, `REQ-02`, `REQ-03` | [42_spec_board_sod_and_budget.md](./42_spec_board_sod_and_budget.md) §1 |
| **`D-903`** | `BoardCardStore`（モード B/C `card.md` 原子的保存 ＆ モード A `.json` VCS 非汚染保存・破損隔離） | `REQ-01` | [42_spec_board_sod_and_budget.md](./42_spec_board_sod_and_budget.md) §2 |
| **`D-904`** | `VfsNamespace` / `VfsAclPolicyBuilder` による `/workspace/board` 書込保護と `artifacts/` 例外許可（改ざん・ジャンクション迂回防止） | `REQ-01`, `REQ-02` | [42_spec_board_sod_and_budget.md](./42_spec_board_sod_and_budget.md) §3 |
| **`D-905`** | デーモン共有ボード管理（`BoardCoordinator` / `StackedTaskManager`）・外部 `.jj` 配線・終了時ワークスペース保持・再起動非破壊突合 | `REQ-01`, `REQ-08` | [42_spec_board_sod_and_budget.md](./42_spec_board_sod_and_budget.md) §4 |
| **`D-906`** | 職務分掌ガード（`implementedByPersonaIds` カーネル自動記録・自己承認 `SEGREGATION_OF_DUTIES_VIOLATION`・差し戻し/再計画上限エスカレーション） | `REQ-02` | [42_spec_board_sod_and_budget.md](./42_spec_board_sod_and_budget.md) §5 |
| **`D-907`** | `uncachedPromptTokens` 計測・親子 `QuotaLedger` 保存則維持・`SessionSnapshotStore` 往復拡張 | `REQ-03` | [42_spec_board_sod_and_budget.md](./42_spec_board_sod_and_budget.md) §6 |
| **`D-908`** | 二階層実行予算（代表 Bot 非減算・`CardBudget` 増分精算と `EDQUOT` 超過時 `needs_input` ワークスペース保持・相談ミニバケット分離） | `REQ-03` | [42_spec_board_sod_and_budget.md](./42_spec_board_sod_and_budget.md) §7 |
| **`D-909`** | ペルソナ間連携システムコール 3 種（`sys_ask_persona`, `sys_dispatch_card`, `sys_board_transition`）スキーマ・CSpace・再帰禁止契約 | `REQ-04` | [42_spec_persona_syscalls_and_acp.md](./42_spec_persona_syscalls_and_acp.md) §1 |
| **`D-910`** | 内部 `BoardEventBus` 自律パイプライン・`@<personaId>` メンションルーティング・アイドル待機観測アンカー（`TA-P4-05`） | `REQ-04` | [42_spec_persona_syscalls_and_acp.md](./42_spec_persona_syscalls_and_acp.md) §2 |
| **`D-911`** | カードセッション（`card:*`）のターン終了時テレメトリ/3分内省抑止と `done` 昇格・`rework` 失敗回避内省への確定イベント結線 | `REQ-04` | [42_spec_persona_syscalls_and_acp.md](./42_spec_persona_syscalls_and_acp.md) §3 |
| **`D-912`** | ACP `_fm_agent_os/{persona_list, persona_inspect, board_list, board_create, board_transition, board_answer_input}` と再起動 Resume 連動 | `REQ-05` | [42_spec_persona_syscalls_and_acp.md](./42_spec_persona_syscalls_and_acp.md) §4 |
| **`D-913`** | ACP `_fm_agent_os/{growth_timeline, growth_revert, skill_promote_shared}`（`jj revert --onto` 2段階無傷保護・提案 JSON 連携） | `REQ-05` | [42_spec_persona_syscalls_and_acp.md](./42_spec_persona_syscalls_and_acp.md) §5 |
| **`D-914`** | マルチペルソナ並列ストリーム通知の識別属性規約（`session/update._meta["fm_agent_os/actor"]` ルート純度厳守 ＆ イベント通知統一） | `REQ-05` | [42_spec_persona_syscalls_and_acp.md](./42_spec_persona_syscalls_and_acp.md) §6 |
| **`D-915`** | `KanbanCliRunner` 更新（`--bot-home` / `--default-model` 追加、`cwd` 解決、`TA-P4-01` VM `devScript` vs AOT `siblingExe` 解決順） | `REQ-06`, `REQ-08` | [42_spec_pure_wire_workbench_app.md](./42_spec_pure_wire_workbench_app.md) §1 |
| **`D-916`** | `KanbanAcpBridge` マルチセッション Pure-Wire 拡張（並行チャット非ブロック・モード A / `-32601` `stack_*` 透過フォールバック） | `REQ-06`, `REQ-08` | [42_spec_pure_wire_workbench_app.md](./42_spec_pure_wire_workbench_app.md) §2 |
| **`D-917`** | `KanbanServer` HTTP REST ＆ WebSocket `/ws` 拡張（`KANBAN_READY` 維持・新設 API・`daemonPid` 露出 `TA-P4-02`・全ルート CSRF/Redactor） | `REQ-06` | [42_spec_pure_wire_workbench_app.md](./42_spec_pure_wire_workbench_app.md) §3 |
| **`D-918`** | 3 ペイン自己完結 Web ワークベンチ UI（① Chat & Team Room / ② Kanban Board / ③ Persona & Growth、XSS 無害化、`https?://` ゼロ） | `REQ-07` | [42_spec_pure_wire_workbench_app.md](./42_spec_pure_wire_workbench_app.md) §4 |
| **`D-919`** | `E3-1`〜`E3-5` 純粋性検査拡張（全 UI ファイル＆実配信 HTML `https?://` ゼロ `TA-P4-06`）および 7 プロバイダキャッシュ・モード A 非回帰 | `REQ-07`, `REQ-08` | [42_spec_pure_wire_workbench_app.md](./42_spec_pure_wire_workbench_app.md) §5 |
| **`D-920`** | 単体 AOT 3 `.exe` 先行再ビルド手順（`TA-P4-01`）と SDK 除外単体起動 ＆ `dart run` 両対応 E2 検証プロトコル（`TA-P4-02`） | `REQ-06`, `REQ-08` | [42_spec_pure_wire_workbench_app.md](./42_spec_pure_wire_workbench_app.md) §6 |

### 2.2 `REQ-01` 〜 `REQ-08` 対応マトリクス（`90_status.md` 転記正本）

| REQ ID | 要求要約 | 対象設計 ID | 証跡区分 | 詳細仕様・確認手順参照先 |
| :--- | :--- | :--- | :---: | :--- |
| **`REQ-01`** | カンバンカード永続化（モード B/C `board/cards/<cardId>/card.md`・モード A `.agent_os/kanban/cards/<cardId>.json`）と終了時ワークスペース保持・再起動整合復元 | `D-901`, `D-902`, `D-903`, `D-904`, `D-905` | `E1, E2, E3` | [42_spec_board_sod_and_budget.md](./42_spec_board_sod_and_budget.md) §1〜§4, §8.1 |
| **`REQ-02`** | 職務分掌ガード（`implementedByPersonaIds` カーネル自動記録・自己承認 `SEGREGATION_OF_DUTIES_VIOLATION` 拒否）と差し戻し上限 `needs_input` エスカレーション | `D-901`, `D-902`, `D-904`, `D-906` | `E1, E2, E3` | [42_spec_board_sod_and_budget.md](./42_spec_board_sod_and_budget.md) §1, §3, §5, §8.2 |
| **`REQ-03`** | 二階層実行予算（カード内親子 `QuotaLedger` 保存則維持＋代表 Bot 調整予算と `CardBudget`／相談ミニバケット分離）および `uncachedPromptTokens` 監視 | `D-901`, `D-902`, `D-907`, `D-908` | `E1` | [42_spec_board_sod_and_budget.md](./42_spec_board_sod_and_budget.md) §1, §6, §7, §8.3 |
| **`REQ-04`** | ペルソナ間連携システムコール（`sys_ask_persona`, `sys_dispatch_card`, `sys_board_transition`）と内部 `BoardEventBus` 自動ディスパッチ・スキル成熟度結線 | `D-901`, `D-909`, `D-910`, `D-911` | `E1` | [42_spec_persona_syscalls_and_acp.md](./42_spec_persona_syscalls_and_acp.md) §1〜§3, §7.1 |
| **`REQ-05`** | ACP `_fm_agent_os/*` ワークベンチ拡張（`persona_*`, `board_*`, `board_answer_input`, `growth_timeline` / `growth_revert`, `skill_promote_shared`、通知識別属性） | `D-901`, `D-912`, `D-913`, `D-914` | `E1` | [42_spec_persona_syscalls_and_acp.md](./42_spec_persona_syscalls_and_acp.md) §4〜§6, §7.2 |
| **`REQ-06`** | `acp_kanban_app` 更新による Dart ローカル HTTP/WebSocket 仮 Bot＆カンバン統合サーバー基盤（`--bot-home` 対応・マルチセッション Pure-Wire ブリッジ・モード A 互換） | `D-901`, `D-915`, `D-916`, `D-917`, `D-920` | `E1, E2` | [42_spec_pure_wire_workbench_app.md](./42_spec_pure_wire_workbench_app.md) §1〜§3, §6, §7.1 |
| **`REQ-07`** | 3 ペイン統合 Web ワークベンチ UI（① Bot Chat & Team Room / ② Kanban Task Board / ③ Persona & Growth Timeline） | `D-901`, `D-918`, `D-919` | `E1, E2, E3` | [42_spec_pure_wire_workbench_app.md](./42_spec_pure_wire_workbench_app.md) §4, §5, §7.2 |
| **`REQ-08`** | 既存全機能非回帰（76 ファイル 470 件）・モード A 100% 互換・7 プロバイダキャッシュ維持・`E3-1`〜`E3-5` 純粋性・単体 AOT 3 `.exe` ＆ `dart run` 両対応完結 | `D-901`, `D-905`, `D-915`, `D-916`, `D-919`, `D-920` | `E1, E2, E3` | [42_spec_pure_wire_workbench_app.md](./42_spec_pure_wire_workbench_app.md) §1, §2, §5, §6, §7.3 |

---

## 3. 新規・拡張インターフェース総覧（Syscall / ACP / HTTP・WS）

### 3.1 新規システムコール 3 種（既存 42 種 ＋ 新規 3 種 ＝ 計 45 種）

モード A（`agentHomeDir == null`）では下記 3 ツールすべてを Segment 0 ツールスキーマから除外し、モード A の既存 32 ツール構成とプロンプトキャッシュ Prefix 不変性を 100% 維持する（`[D-909]`, `[D-919]`）。

| システムコール名 | 必須 `CapRight` | ACP `kind` | 公開対象フェーズ | 役割・主要制約 | 詳細定義 |
| :--- | :---: | :---: | :--- | :--- | :--- |
| `sys_ask_persona` | `CapRight.llmInfer` | `think` | Mode B/C Task Phase のみ（相談セッション自身には非公開） | 短命 Read-Only PCB・独立ミニバケット・`ExecutionPriority.high` で他ペルソナへ同期相談。再帰呼び出し・自己相談・書込禁止 | `[D-908]`, `[D-909]` |
| `sys_dispatch_card` | `CapRight.vcsTx` | `edit` | Mode B/C Task Phase のみ | `card.md` と隔離 `ws-card-<cardId>` を作成し、`autoStart: true` 時は `BoardEventBus` へ非同期発行して即時復帰 | `[D-905]`, `[D-909]` |
| `sys_board_transition` | `CapRight.vcsTx` | `edit` | Mode B/C Task Phase（実装・レビュー・統括セッション） | 呼び出し元 `personaId`（`actorType: bot`）で状態遷移を実行。自己承認 `SEGREGATION_OF_DUTIES_VIOLATION` 機械拒否 | `[D-906]`, `[D-909]` |

### 3.2 新規・拡張 ACP v1 メソッド・通知総覧

| 種別 | メソッド / 通知名 | 概要 | 詳細定義 |
| :--- | :--- | :--- | :--- |
| ACP 新規 Request | `_fm_agent_os/persona_list` | Bot ホームの Bootstrap 要否と全ペルソナ（`default` + `profiles/*`）一覧・モデル・スキル数・稼働状態を返却 | `[D-912]` |
| ACP 新規 Request | `_fm_agent_os/persona_inspect` | 指定 `personaId` の `{WORKSPACE, SOUL, AGENTS, MEMORY}.md` 全文・`PersonaManifest`・スキル統計＆本文・共有昇格提案一覧を返却 | `[D-912]` |
| ACP 新規 Request | `_fm_agent_os/board_list` | 永続ボードの全 `BoardCard` 一覧（最新 `workingChangeId` / `hasConflicts` 同期済み）を返却 | `[D-912]` |
| ACP 新規 Request | `_fm_agent_os/board_create` | 新規 `BoardCard` と隔離 `ws-card-<cardId>` を作成し、`autoStart: true` なら `BoardEventBus` を起動 | `[D-912]` |
| ACP 新規 Request | `_fm_agent_os/board_transition` | 職務分掌・競合・差し戻し上限ガード付きでカード状態を遷移（既定 `actorType: 'human'`） | `[D-906]`, `[D-912]` |
| ACP 新規 Request | `_fm_agent_os/board_answer_input` | `needs_input` カードの対象セッションを（再起動後でも `.agent_os/sessions/` から）Resume し回答投入して再開実行 | `[D-912]` |
| ACP 新規 Request | `_fm_agent_os/growth_revert` | `JjRepositoryLockRegistry` 排他下で `jj revert -r <target> --onto <base>` 2段階ステージング（競合時 `abandon` 無傷拒否）または `conflict_pending` 破棄を実行 | `[D-913]` |
| ACP 新規 Request | `_fm_agent_os/skill_promote_shared` | `verified` / `core` 個人スキルを検証し `shared/skills/<name>/`（付随ディレクトリ含む）へ昇格＋提案 JSON 更新＋`[growth:shared]` 確定 | `[D-913]` |
| ACP 既存拡張 | `_fm_agent_os/growth_timeline` | `description(substring:"[growth:") \| description(substring:"[genesis:")` コミット一覧＋変更ファイル差分＋`conflictPendingJobs`＋未承認共有提案一覧を返却 | `[D-913]` |
| ACP 既存拡張 | `_fm_agent_os/status` | デーモン `pid`（`daemonPid`）および `board: {activeCardRuns, queuedCardEvents, isIdle}` 観測アンカーを追加（`TA-P4-02`, `TA-P4-05`） | `[D-910]`, `[D-917]` |
| ACP 標準通知拡張 | `session/update` | ルート直下キー不変（`allowedUpdateKeys` 厳守）。`update['_meta']['fm_agent_os/actor'] = {personaId, contextId, runPhase}` を全通知へ付与 | `[D-914]` |
| ACP 拡張通知 | `_fm_agent_os/board_event` / `team_event` / `growth_event` | カード状態遷移・相談/起票イベント・成長/昇格/Revert イベントを `personaId`, `contextId`, `runPhase` 付きで通知 | `[D-914]` |

### 3.3 `KanbanServer` HTTP REST ＆ WebSocket ルート総覧

既存の全 9 ルート（`GET /`, `GET /ws`, `GET /api/state`, `POST /api/{cards,cards/run,cards/edit,model,signal,diff,permissions/respond,squash,shutdown}`）を 100% 維持した上で、ワークベンチ用の `/api/chat/{send,cancel}`, `/api/personas`, `/api/personas/{inspect,reload}`, `/api/board/{create,transition,answer}`, `/api/growth/{timeline,revert}`, `/api/skills/promote` を追加する（詳細は `[D-917]`）。

---

## 4. 横断優先順位契約・ロック階層・失敗／失効／再起動時の横断不変条件

### 4.1 競合時の勝敗規則（上位が常に勝つ）

1. **`KanbanCliRunner.resolveDaemonLaunch` の子デーモン解決順（`[D-915]`, `TA-P4-01`）**:
   - `1. --daemon <path> 明示指定`（未存在時は暗黙フォールバックせず終了コード `64`）
   - `2. AOT 実行時（Platform.resolvedExecutable が dart / dart.exe 以外）`: `siblingExe` → `buildExe`
   - `3. Dart VM 実行時（Platform.resolvedExecutable が dart / dart.exe）`: ワークスペース内 `devScript`（`packages/agent_acp/bin/agent_os_daemon.dart`）実在時は **`devScript` が `buildExe` に優先** し、不在時のみ `buildExe` → `siblingExe` へフォールバックする。
2. **`--cwd` と `--bot-home` の解決順（`[D-915]`）**:
   - `--bot-home <B>` かつ `--cwd <C>` 明示 → `botHome = <B>`, `cwd = <C>`（外部リポジトリ併用）
   - `--bot-home <B>` のみ（`--cwd` 省略） → `botHome = <B>`, `cwd = <B>`（Bot ホーム内完結）
   - `--bot-home` 省略 → `botHome = null`, `cwd = --cwd ?? Directory.current.path`（従来モード A）
3. **チャット宛先ペルソナ解決順（`[D-910]`）**:
   - `1. API リクエストの明示 targetPersonaId`（未存在時は `ENOENT: PERSONA_NOT_FOUND`） > `2. メッセージ先頭の @<personaId> トークン（実在ペルソナと一致する場合のみ）` > `3. 代表 Bot 'default'`。
4. **カード実行時のモデル解決順（`[D-807]`, `[D-910]`）**:
   - `card.assignedModel` が指定されている場合は `ModelResolver` Priority 1（`turnOverride`）として適用し、未指定時は担当ペルソナの `PersonaManifest.preferredModel`（Priority 4）→ `--default-model`（Priority 5）→ 既定モデル（Priority 6）に従う。
5. **二階層予算の天井（Ceiling）規則（`[D-907]`, `[D-908]`）**:
   - カード Run の実効クオータ上限は `min(sessionDefaultQuota, card.budget.remaining)` で決定する。カード内の Ring 3 子ワーカーは `QuotaLedger` により当該カード Run の残り予算から予約（`donateToChild`）・精算（`settleChildExit`）されるため、親＋全子ワーカー合計が `CardBudget` を超えることはない。

### 4.2 非デッドロック保証のためのロック獲得階層規約

Phase 3 のロック階層（`[D-801]` §4.2）に `BoardCoordinator` を統合し、以下の単方向順序を厳守する（逆順獲得・リーフ間ネストは絶対禁止）：

1. **`BoardCoordinator._cardMutex[boardScopeKey]`（ボード台帳・`card.md` 更新ロック）**: カードの状態検証・メモリ台帳更新・`card.md`/`.json` 原子的書込の短時間のみ保持する。**このロックを保持したまま `ActorSessionManager.runPrompt`（LLM ターン実行）を待機してはならない**（状態遷移確定後にロックを解放してから `BoardEventBus` 経由で非同期 Run を起動する）。
2. **`ManagedActorSession.isPromptActive`（同一 `(personaId, contextId)` 即時排他フラグ）**: 待機せず即座に `ECONFLICT: PROMPT_ALREADY_ACTIVE` を返す。
3. **`BackgroundJobScheduler._personaJobLocks[personaId]`（同一ペルソナ内省 FIFO 直列ロック）**。
4. **リーフ排他ロック（相互ネスト禁止）**:
   - `ProviderExecutionQueue`（`sys_llm_chat` 1 ステップ HTTP 推論中のみ保持）
   - `JjRepositoryLockRegistry`（`.jj/repo` 実体単位 FIFO `AsyncMutex`：`jj` CLI 実行・`growth_revert` 2 段階ステージング・`skill_promote_shared` ファイルコピー＆確定中のみ保持）

### 4.3 副作用許容境界および失敗・状態失効・再起動時の横断不変条件

| シナリオ / 保持状態 | 副作用許容境界・失効条件 | 失敗時・失効後・再起動後の決定論的振る舞い |
| :--- | :--- | :--- |
| **職務分掌違反（自己承認試行）** | `BoardStateMachine` の遷移許可判定を通過するまで、ディスク書込・イベント発火・テレメトリ更新は一切行わない | `EPERM: SEGREGATION_OF_DUTIES_VIOLATION` で即時拒否。`card.md` の `state` は `review` のまま 1 バイトも変化せず、`SkillTelemetryUpdater` も `BackgroundJobScheduler` も発火しない（`[D-906]`, `[D-911]`）。 |
| **カード予算超過（`EDQUOT`）** | 推論完了時点で実消費を計上し、次ステップ／後続ツール実行前に `SyscallGate` が遮断する。さらに最終テキスト応答ステップ（`canonicalCalls.isEmpty`）完了直後にもポスト Run 予算超過検査を実施する | 既存のカード用 `jj workspace`（`ws-card-<cardId>`）上の編集済みファイルはロールバックせず**完全に保持**し、`card.md` に消費実績を記録して `review` へは進めず `state: needs_input`（`escalationReason: 'QUOTA_EXCEEDED'`）へ安全遷移する（`[D-907]`, `[D-908]`, `[D-910]`）。 |
| **セッション `dispose()` / 30分アイドル退避 / サーバー終了** | 未完了カードの `ws-card-<cardId>` はセッション寿命と切り離して永続保持する | `StackedTaskManager.dispose()` および `sweepIdleSessions()` は未完了カードの `jj workspace` を削除しない。再アクセス時または `board_answer_input` 時に `.agent_os/sessions/` と既存 `ws-card-<cardId>` から透過復元する（`[D-905]`, `[D-912]`）。 |
| **デーモン強制終了・再起動後の `in_progress` カード** | プロセス消失により進行中だったインメモリ ReAct ループは失効する | 再起動時の `BoardCoordinator.restoreAndReconcile` が `in_progress`（`running`）カードを自動的に **`paused`** へ降格保存し、勝手に裏で LLM Run を暴走再開させない。`jj workspace list` と非破壊突合して `workingChangeId` と競合状態を最新化する（`[D-905]`）。 |
| **`card.md`/`.json` 破損または外部ワークスペース手動削除** | 起動時・一覧取得時のスキーマ／実体検証で失効を検知 | デーモン全体をクラッシュさせず、破損カードは `failed`（`CORRUPTED_CARD_FILE`）、ワークスペース喪失カードはチェンジ残存なら再アタッチ・チェンジ不在なら `blocked`（`WORKSPACE_MISSING_ON_RESTORE`）として隔離し、他カードとチャットは正常稼働させる（`[D-903]`, `[D-905]`）。 |
| **`growth_revert` 実行時の後続コミットとの競合** | 本線 `@` へ反映する前の別枝ステージングチェンジ `<revChangeId>` 上で競合検査を行う | `conflicts == true` 検出時は即座に `jj abandon <revChangeId>` を実行し、本線 `@` も並行稼働中の全 `ws-card-*` も無傷のまま `ECONFLICT: GROWTH_REVERT_CONFLICT` を返す（`[D-913]`）。 |
| **`KanbanAcpBridge` のモード A / 旧デーモン接続** | モード A（`botHome == null`）または `-32601 Method not found` 検出時 | 新設 `board_*` / `persona_*` 非対応環境では既存の `_fm_agent_os/stack_*` RPC へ透過フォールバックし、既存の単体カンバンテスト・モックデーモン互換を 100% 保つ（`[D-916]`）。 |

---

## 5. 共通エラーコード体系（Phase 4 新規・主要 `reason` 一覧）

| `SyscallErrorCode` | `reason` コード | 発生条件 | ACP JSON-RPC / HTTP ステータス |
| :---: | :--- | :--- | :--- |
| `EINVAL` | `INVALID_CARD_ID` / `INVALID_CARD_STATE` / `INVALID_CARD_BUDGET` / `EMPTY_REWORK_COMMENT` | `cardId` 形式違反（`../` 等）、未知状態、`<= 0` の予算上限、空コメントでの差し戻し | `-32602` (`invalidParams`) / HTTP `400` |
| `ENOENT` | `CARD_NOT_FOUND` / `PERSONA_NOT_FOUND` / `SKILL_NOT_FOUND` | 指定 `cardId`・`personaId`・個人スキルが存在しない | `-32602` (`invalidParams`) / HTTP `400` (`404` 相当エラー JSON) |
| `EACCES` | `READ_ONLY_SUBPATH` | Task Phase の Bot が `board/cards/<cardId>/card.md` や `board/proposals/*` に直接書込／ジャンクション経由書込を試行 | ツールエラー返却 (`recoverable: true`) |
| `EPERM` | `SEGREGATION_OF_DUTIES_VIOLATION` | `implementedByPersonaIds` に含まれる Bot セッション自身が `review -> done` 遷移を要求 | ツールエラー (`recoverable: false`) / `-32000` / HTTP `403` または `400`（`reason` 保持） |
| `EPERM` | `RECURSIVE_PERSONA_CONSULT_DENIED` / `BOT_MODE_REQUIRED` | `sys_ask_persona` 内からの再帰相談試行、またはモード A での Bot 連携 syscall 呼び出し | ツールエラー返却 (`recoverable: false`) |
| `EINVAL` | `SELF_CONSULT_NOT_ALLOWED` | 呼び出し元と同一の `personaId` に対する `sys_ask_persona` 呼び出し | ツールエラー返却 (`recoverable: true`) |
| `EPERM` | `SKILL_NOT_VERIFIED_FOR_SHARED` / `NOT_A_GROWTH_COMMIT` | `tentative` スキルへの `skill_promote_shared`、または `[growth:` を含まないチェンジへの `growth_revert` | `-32000` / HTTP `400` |
| `ECONFLICT` | `CARD_HAS_CONFLICTS` / `INVALID_BOARD_TRANSITION` / `CARD_NOT_AWAITING_INPUT` / `TASK_HAS_DESCENDANTS` / `GROWTH_REVERT_CONFLICT` | 未解消競合のまま `done` 要求、不正状態短絡、非 `needs_input` カードへの回答、子孫保持中の親削除、Revert 競合 | ツールエラー / `-32000` / HTTP `409` または `400`（構造化 `data` 付き） |
| `EDQUOT` | `UNCACHED_TOKEN_QUOTA_EXCEEDED`（および既存 `TOKEN_QUOTA_EXCEEDED` / `COST_QUOTA_EXCEEDED`） | 非キャッシュ入力トークン上限（または総トークン・コスト上限）到達 | ターン停止 → カードは変更保持のまま `needs_input` へ自動遷移 |

---

## 6. 不採用とした過剰防御・代替案とその理由（採否判断記録）

| 論点 | 採用した設計 | 見送った代替案・過剰防御と不採用理由 |
| :--- | :--- | :--- |
| **`card.md` 改ざんによる職務分掌バイパス防止** | 既存の `VfsNamespace` に軽量な `readOnlyExceptionSubpaths`（`/workspace/board` を Read-Only とし `/workspace/board/cards/*/artifacts` のみ書込可）を追加して既存 ACL パイプラインで一括遮断する（`[D-904]`） | `card.md` ごとに HMAC 電子署名を付与して毎回鍵検証する案は、鍵管理の複雑化と手動編集（人間がエディタで `card.md` を直す運用）の破壊を招き、既存の Ring 0 VFS 境界強制で十分に機械防止できるため不採用。 |
| **二階層実行予算の実現方式** | カード内 Ring 3 子ワーカーには既存の `QuotaLedger` をそのまま使い、カード間・代表 Bot 間は独立セッション PCB と `BoardExecutionRunner` の Run 前後差分精算（`delta`）で分離する（`[D-908]`） | `QuotaLedger` 自体を多階層グラフ対応へ全面書き換えする案は、Stage 2〜3 の既存マルチプロセステスト資産への回帰リスクが高く、セッション分離構造を活かせば既存の保存則を無変更で再利用できるため不採用。 |
| **カード完了時のスキル実績・内省トリガー** | `card:*` セッションでは `runPrompt` 終了時の即時テレメトリ更新と 3 分タイマーを抑止し、`BoardStateMachine` の `review -> done` / `review -> in_progress` 確定イベントから直接発火させる（`[D-911]`） | 毎ターン終了時に仮カウントして差し戻し時に減算補正する案は、レビュー待ちで 3 分経過すると未承認コードから誤学習スキルが生成され、`verified` 誤昇格を起こすため不採用。 |
| **`growth_revert` の実装コマンド** | `jj 0.47.1` 実測済みの `jj revert -r <target> --onto <base>` 2 段階ステージング＋競合時 `jj abandon` 無傷破棄を採用する（`[D-913]`） | ① `jj op restore` で過去 op に戻す案は並行稼働中の他カンバンカード `ws-card-*` まで巻き添え破壊するため不採用。② `00_nextplan.md` 参考記載の `jj backout` は `jj 0.47.1` で廃止済み（`exit=2`）であり、`--insert-before @` 直接実行も競合時に本線 `@` を汚染するため不採用。 |
| **統合 Web UI の構成と配信方式** | 既存の `acp_kanban_app`（`lib/src/kanban/*`）を更新し、外部ビルドツール・外部 URL ゼロの組み込み HTML/CSS/Vanilla ES2022 JS を `GET /` から単一 CSP/CSRF 境界で配信する（`[D-918]`） | React / Vite 等の Node.js フロントエンドビルドや外部 CDN フォント／アイコンを導入する案は、利用者指示（「カンバン仮アプリを更新する形で」）に反し、単体 AOT `.exe` 完結性と `E3-4`（`https?://` ゼロ制約）を破壊するため不採用。 |

---

## 7. `30_requirement.md` 受入条件の具体的確認手順マスターマップ

達成条件の正本は [30_requirement.md](./30_requirement.md) §2・§5 に置く。各 REQ の全受入条件に対する具体的な確認コマンド・テスト構成・観測アンカーの詳細は、以下の分割設計書の確認手順節に定義する。

| REQ ID | 確認種別 | 主な検証対象・テストスイート・観測手順の要点 | 詳細確認手順（分割設計書） |
| :--- | :---: | :--- | :--- |
| **`REQ-01`** | `E1, E2, E3` | `board_card_store_test.dart`（モード B/C `card.md` ＆ モード A `.json` 往復・本線 VCS 非汚染・破損隔離）、`board_persistence_and_restore_test.dart`（`dispose()` 保持・外部 `.jj` 混在・Stacked カスケード・`in_progress -> paused` 再起動突合・`card.md` NTFS ジャンクション `EACCES`）、サーバー再起動 `daemonPid1 != daemonPid2` 実観測、Ring 0 純粋性照合 | [42_spec_board_sod_and_budget.md](./42_spec_board_sod_and_budget.md) §8.1 |
| **`REQ-02`** | `E1, E2, E3` | `segregation_of_duties_test.dart`（全編集経路での `implementedByPersonaIds` 自動記録・自己承認 `EPERM: SEGREGATION_OF_DUTIES_VIOLATION` と `state == review` 非破壊維持・独立 `reviewer`/非実装 `default`/`human` 許可・`maxReworks = 3` / `0` 境界と `maxReplans` での `needs_input` 自動遷移・`ECONFLICT` / `EINVAL` 異常系）、統合サーバー実観測 | [42_spec_board_sod_and_budget.md](./42_spec_board_sod_and_budget.md) §8.2 |
| **`REQ-03`** | `E1` | `two_tier_quota_and_uncached_tokens_test.dart`（決定論的固定トークン注入 `TA-P4-04` による代表 Bot `0` 減算等式・カード内 `sys_spawn` `QuotaLedger` 精算・相談ミニバケット上限隔離・`cachedTokens > promptTokens` の `0` クランプ・`EDQUOT: UNCACHED_TOKEN_QUOTA_EXCEEDED` 時のワークスペース変更保持＆`needs_input` 遷移・再起動後スナップショット一致） | [42_spec_board_sod_and_budget.md](./42_spec_board_sod_and_budget.md) §8.3 |
| **`REQ-04`** | `E1` | `persona_syscalls_and_event_bus_test.dart`（`Completer` ゲートと `waitForIdle()` アンカー `TA-P4-05` による `sys_ask_persona` Read-Only/再帰禁止/自己相談禁止、`sys_dispatch_card(autoStart: true)` 非同期即時復帰、`BoardEventBus` 全終端分岐、`@persona` ルーティング、`card:*` 中間ターン抑止と `done` での `tentative -> verified` 昇格／`rework` での `[Suspect Tentative Skill]` 内省投入） | [42_spec_persona_syscalls_and_acp.md](./42_spec_persona_syscalls_and_acp.md) §7.1 |
| **`REQ-05`** | `E1` | `acp_workbench_rpc_test.dart`（`persona_list`/`inspect`、`board_*`＆既存 `stack_*` 互換、再起動またぎ `board_answer_input` Resume、`description(substring:"[growth:")` `growth_timeline`、並行 `ws-card-*` 無傷の `growth_revert` と競合 `abandon`、`verified` `skill_promote_shared` と `tentative` 拒否、`session/update._meta['fm_agent_os/actor']` ルート純度検証） | [42_spec_persona_syscalls_and_acp.md](./42_spec_persona_syscalls_and_acp.md) §7.2 |
| **`REQ-06`** | `E1, E2` | `kanban_workbench_server_test.dart`（`--bot-home`/`--default-model`・終了コード `64`・`TA-P4-01` VM vs AOT 解決順、全 API ＆ `/ws` CSRF `403` 防御＆`WireSecretRedactor`、カード実行中の並行チャット非ブロック、モード A / `-32601` フォールバック）＋ `dart run` / `.exe` 単一ハーネス起動・再起動観測（`TA-P4-02`） | [42_spec_pure_wire_workbench_app.md](./42_spec_pure_wire_workbench_app.md) §7.1 |
| **`REQ-07`** | `E1, E2, E3` | `kanban_workbench_ui_test.dart`（3 ペイン DOM 構造・Bootstrap/回答 Resume/Approve/Rework/Promote/Revert 操作要素・悪性 `<script>` / `<img onerror>` ペイロード XSS 無害化・全 UI ファイル＆実配信 HTML `https?://` ゼロ `TA-P4-06`）＋ ローカルサーバー E2 一気通貫シナリオ実観測 | [42_spec_pure_wire_workbench_app.md](./42_spec_pure_wire_workbench_app.md) §7.2 |
| **`REQ-08`** | `E1, E2, E3` | **Step 1 先行 3 `.exe` 再ビルド＆SHA-256 記録（`TA-P4-01`）** → `mise exec -- dart analyze`（`0 issues`）→ 全 4 パッケージ直列 `dart test`（既存 76 ファイル・470 件＋新規テスト全件 `0 fail / 0 skip`）→ `stage3_architecture_and_purity_test.dart`（`E3-1`〜`E3-5` ＆ SDK 除外 `PATH` 単体起動）→ `dart run` ＆ `.exe` モード A / B / C 両対応実観測 | [42_spec_pure_wire_workbench_app.md](./42_spec_pure_wire_workbench_app.md) §7.3 |

---

## 8. 未解決事項・追加調査 WP の有無

- **未解決の設計判断・技術的未確認事項: `0` 件**。
  - [30_requirement.md](./30_requirement.md) §6.2 の区分 A（`A-01`〜`A-04`）、§6.3 の設計整合注記 5 点、§6.4 のテスト容易性要件（`TA-P4-01`〜`TA-P4-06`）、および [`bot_kanban_workbench_boundaries.md`](../cheatsheet/bot_kanban_workbench_boundaries.md) の Q1〜Q5 実測結果のすべてを本設計（`D-901`〜`D-920`）へ反映済みである。
  - 利用者判断待ち（区分 B）も `0` 件であり、追加の調査 WP を挟むことなく直ちに `PT-05`（`fm-dev-taskplanner` によるワークパッケージ分解）へ進むことができる。
