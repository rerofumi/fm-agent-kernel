# `packages/agent_kanban` Ring 1 サービス・クライアント統合・純粋性検査 `E3-6`・テスト再配置 詳細設計仕様（`PT-02b`）

- 対象プラン: `docs/plan_20261217_ring1_kanban_service`（Full 区分）
- 基準ソース版: Git `HEAD` `d9b534c6aa0eb0df483c311c190b2af088e18f8e`
- 対応要件: `REQ-01` 〜 `REQ-10` 全件（先行 `PT-02a` `42_spec_core_primitives_and_jj.md` の `[D-2001]` 〜 `[D-2011]` と厳密接続）
- 定義する設計項目 ID: `D-2012` 〜 `D-2020`

---

## 0. 設計項目トレースマトリクス（`PT-02b`）

本仕様書は、先行 `PT-02a`（`42_spec_core_primitives_and_jj.md` `[D-2001]`〜`[D-2011]`）で確定したコア層 4 大 OS プリミティブ・Ring 1 `SystemService` 契約・純粋 `JjDriver` 機構の上に、新規 Ring 1 パッケージ `packages/agent_kanban`、ACP デーモン／CLI 配線、Pure-Wire `agent_workbench` 同期契約、アーキテクチャ純粋性自動検査 `E3-1`〜`E3-6`、既存 175 テストファイルの再配置、Windows AOT 3 バイナリビルド（`build/*.exe`）、および As-Built ドキュメント同期を実コード 100% 突合で定義する。

| 設計 ID | 設計項目名 | 対応要件 | 主対象パッケージ / 対象範囲 | 先行 `PT-02a` 接続点 |
| :--- | :--- | :--- | :--- | :--- |
| `D-2012` | `packages/agent_kanban` パッケージ構成・公開バレル・全移設ファイル 1:1 再配置マップと永続互換境界 | `REQ-01`, `REQ-06` | `packages/agent_kanban` | `[D-2001]`, `[D-2004]`, `[D-2008]`, `[D-2009]` |
| `D-2013` | 純粋 `JjDriver` プリミティブ・`runAtomicOps` 上でのカンバン VCS ポリシー再配線 | `REQ-05`, `REQ-06` | `packages/agent_kanban` | `[D-2004]`, `[D-2005]`, `[D-2006]` |
| `D-2014` | `KanbanSystemService` による Ring 1 `SystemService` & `TaskBoundRpcDelegate` 実装 | `REQ-02`, `REQ-03`, `REQ-04`, `REQ-06` | `packages/agent_kanban`, `packages/agent_runtime` | `[D-2002]`, `[D-2003]`, `[D-2007]`, `[D-2008]`, `[D-2010]` |
| `D-2015` | `acp_cli_client`（`/kanban`・`/stack`・`--no-kanban`）および `agent_acp` 配線仕様 | `REQ-03`, `REQ-07` | `packages/agent_acp` | `[D-2001]`, `[D-2010]`, `[D-2011]` |
| `D-2016` | `packages/agent_workbench`（Pure-Wire `acp_kanban_app`）のワイヤ定数分離と 1:1 同期保証 | `REQ-01`, `REQ-07` | `packages/agent_workbench`, `packages/agent_acp` | `[D-2001]`, `[D-2011]` |
| `D-2017` | アーキテクチャ純粋性自動検査 `E3-1`〜`E3-6` の拡張設計 | `REQ-01`, `REQ-08` | `packages/agent_acp/test` | `[D-2001]`, `[D-2009]` |
| `D-2018` | 既存 175 テストファイルのパッケージ境界整合・移設・分割マップ | `REQ-08` | 全 8 パッケージ `test/**` | `[D-2001]`〜`[D-2011]` |
| `D-2019` | `mise.toml` 8 パッケージ対応・単体 Windows AOT 3 `.exe` ビルド＆クリーン `PATH` 検証 | `REQ-09` | `mise.toml`, `build/*.exe` | `[D-2001]`, `[D-2011]` |
| `D-2020` | 現行ドキュメント（`docs/`）と `ao-dev-kanban` スキル互換の As-Built 同期仕様 | `REQ-06`, `REQ-10` | `docs/*.md`, `misc/skills/ao-dev-kanban` | `[D-2002]`, `[D-2011]`, `[D-2014]` |

---

## 1. `packages/agent_kanban` パッケージ構成・再配置マップ・永続互換境界（`REQ-01`, `REQ-06`）

D-2012: `packages/agent_kanban` パッケージ構成・公開バレル・全移設ファイル 1:1 再配置マップと永続互換境界

### 1.1 `packages/agent_kanban/pubspec.yaml` と公開バレル `lib/agent_kanban.dart`

新規パッケージ `packages/agent_kanban` は、コア 5 パッケージ（`agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`）のみに単方向依存し、`agent_acp` および `agent_workbench` への依存を一切持たない（`[D-2001]`）。

```yaml
# packages/agent_kanban/pubspec.yaml
name: agent_kanban
description: Ring 1 Kanban Board, StackedTask VCS orchestration, and mainline integration SystemService.
version: 0.1.0
publish_to: none

environment:
  sdk: ^3.10.0

resolution: workspace

dependencies:
  agent_domain: ^0.1.0
  agent_drivers: ^0.1.0
  agent_kernel: ^0.1.0
  agent_runtime: ^0.1.0
  agent_wire: ^0.1.0
  meta: ^1.15.0
  path: ^1.9.0
  yaml: ^3.1.2

dev_dependencies:
  lints: ">=5.0.0 <7.0.0"
  test: ^1.25.0
```

公開エントリ `packages/agent_kanban/lib/agent_kanban.dart` は以下を export する：

```dart
/// Ring 1 Kanban SystemService, BoardCard/StackedTask domain, store, JJ integration, and RPC routes ([D-2012]).
library;

export 'src/chat/chat_notification_bridge.dart';
export 'src/domain/ao_dev_card_header.dart';
export 'src/domain/board_card.dart';
export 'src/domain/board_card_model.dart';
export 'src/domain/board_discussion_and_prompt.dart';
export 'src/domain/board_enums.dart';
export 'src/domain/board_state_machine.dart';
export 'src/domain/card_budget.dart';
export 'src/domain/stacked_task.dart';
export 'src/integration/audited_approval_executor.dart';
export 'src/integration/board_mainline_integrator.dart';
export 'src/integration/card_mainline_integration_service.dart';
export 'src/integration/plan_squash_service.dart';
export 'src/integration/plan_status_mainline_finalizer.dart';
export 'src/jj/jj_mainline_card_integrator.dart';
export 'src/jj/jj_plan_squash_ops.dart';
export 'src/jj/kanban_workspace_paths.dart';
export 'src/kanban_system_service.dart';
export 'src/learning/board_learning_hooks.dart';
export 'src/ledger/board_coordinator.dart';
export 'src/ledger/board_dag_inspector.dart';
export 'src/ledger/board_events.dart';
export 'src/ledger/board_ledger_models.dart';
export 'src/ledger/board_restore_reconciler.dart';
export 'src/ledger/board_transition_pipeline.dart';
export 'src/ledger/card_crud_service.dart';
export 'src/ledger/card_deletion_archive_service.dart';
export 'src/ledger/card_governance_service.dart';
export 'src/ledger/card_resume_target_resolver.dart';
export 'src/ledger/card_validation_policy.dart';
export 'src/ledger/in_memory_board_card_store.dart';
export 'src/ledger/ledger_state_store.dart';
export 'src/ledger/stacked_cascade_service.dart';
export 'src/ledger/stacked_task_manager.dart';
export 'src/ledger/task_decomposition_service.dart';
export 'src/ledger/workspace_task_ledger.dart';
export 'src/prompts/kanban_prompts.dart';
export 'src/rpc/board_crud_rpc_handlers.dart';
export 'src/rpc/board_decompose_squash_rpc_handlers.dart';
export 'src/rpc/board_rpc_common.dart';
export 'src/rpc/board_rpc_handlers.dart';
export 'src/rpc/board_workflow_rpc_handlers.dart';
export 'src/rpc/kanban_rpc_params.dart';
export 'src/rpc/stack_rpc_handlers.dart';
export 'src/runner/board_card_session_binder.dart';
export 'src/runner/board_event_bus_runner.dart';
export 'src/runner/board_implementation_runner.dart';
export 'src/runner/board_review_runner.dart';
export 'src/runner/task_bound_turn_runner.dart';
export 'src/store/board_card_frontmatter_schema.dart';
export 'src/store/board_card_markdown_codec.dart';
export 'src/store/board_card_store.dart';
export 'src/syscalls/board_syscall_descriptors.dart';
export 'src/syscalls/persona_board_syscalls.dart';
export 'src/wire/kanban_rpc_constants.dart';
```

### 1.2 全移設ファイル・新設ファイルの 1:1 再配置マップ

コア 4 パッケージ（`agent_domain`, `agent_drivers`, `agent_runtime`, `agent_acp`）から移設する全 **49 ファイル**（＋廃止ファサード 1 ファイル＝計 50 旧ファイル処置）と `packages/agent_kanban` で抽出・新設する **6 ファイル** の 1:1 対応表を以下に確定する。

#### (A) `packages/agent_domain` からの移設（全 8 ファイル）

| 旧パス (`packages/agent_domain/lib/...`) | 新パス (`packages/agent_kanban/lib/...`) | 主な移動クラス / シンボル |
| :--- | :--- | :--- |
| `src/board_card.dart` | `src/domain/board_card.dart` | `board_card` 集約再エクスポート |
| `src/board/ao_dev_card_header.dart` | `src/domain/ao_dev_card_header.dart` | `AoDevCardKind`, `AoDevCardHeader` |
| `src/board/board_card_model.dart` | `src/domain/board_card_model.dart` | `BoardCard`（`workingChangeId`, `commitId`, `integrationStatus`, `workspaceArchived` 等） |
| `src/board/board_discussion_and_prompt.dart` | `src/domain/board_discussion_and_prompt.dart` | `BoardDiscussionEntry`, `PendingInputPrompt` |
| `src/board/board_enums.dart` | `src/domain/board_enums.dart` | `BoardIntegrationStatus`, `BoardCardState`, `BoardActorType`, `BoardColumnKind` |
| `src/board/board_state_machine.dart` | `src/domain/board_state_machine.dart` | `BoardStateMachine`, `BoardTransitionDecision` |
| `src/board/card_budget.dart` | `src/domain/card_budget.dart` | `CardBudget` |
| `src/stacked_task.dart` | `src/domain/stacked_task.dart` | `StackedTaskState`, `StackedTaskNode`, `StackedTaskRegistry` |

#### (B) `packages/agent_drivers` からの移設（5 ファイル移設 ＋ 1 ファサード廃止）

| 旧パス (`packages/agent_drivers/lib/...`) | 新パス (`packages/agent_kanban/lib/...`) | 主な移動クラス / 変更内容 |
| :--- | :--- | :--- |
| `src/board/board_card_frontmatter_schema.dart` | `src/store/board_card_frontmatter_schema.dart` | `FrontmatterValueStyle`, `BoardCardFrontmatterFieldSpec`, `BoardCardFrontmatterSchema`（`orderedFields` 全 43 項目） |
| `src/board/board_card_markdown_codec.dart` | `src/store/board_card_markdown_codec.dart` | `BoardCardMarkdownCodec`（`card.md` 双方向変換・`SecretRedactor` スクラブ） |
| `src/board/board_card_store.dart` | `src/store/board_card_store.dart` | `BoardCardStore`, `FileSystemBoardCardStore`（Mode B/C `card.md` ＋ Mode A `.json`） |
| `src/jj/jj_mainline_card_integrator.dart` | `src/jj/jj_mainline_card_integrator.dart` | `MainlineMergeOutcomeKind`, `MainlineMergeResult`, `RebaseUnstartedCardResult`, `JjMainlineCardIntegrator` |
| `src/jj/jj_plan_squash_ops.dart` | `src/jj/jj_plan_squash_ops.dart` | `PlanSquashPreflight`, `PlanSquashResult`, `JjPlanSquashOps` |
| `src/jj/jj_mainline_merge_ops.dart` | （廃止：`agent_kanban.dart` が上記 2 本を直接公開） | 旧 `JjDriver` 委譲ファサード廃止（`[D-2004]` §4.1） |

#### (C) `packages/agent_runtime` からの移設（全 31 ファイル）

> ※ 旧 `packages/agent_runtime/lib/src/board/` 全 32 ファイルのうち、コア残留の 4 ファイル（`shared_board_coordinator.dart`, `shared_board_syscalls.dart`, `persona_consult_runner.dart`, `persona_directory_router.dart`）は `[D-2009]` に従い `lib/src/shared_board/` および `lib/src/persona/` へ移動し、残る **28 ファイル** ＋ `src/` 直下 2 ファイル ＋ `src/chat/` 1 ファイルの計 **31 ファイル** を移設する。

| 旧パス (`packages/agent_runtime/lib/...`) | 新パス (`packages/agent_kanban/lib/...`) | 主な移動クラス / 責務 |
| :--- | :--- | :--- |
| `src/board/board_coordinator.dart` | `src/ledger/board_coordinator.dart` | `BoardCoordinator`, `BoardCoordinatorRegistry` |
| `src/board/board_dag_inspector.dart` | `src/ledger/board_dag_inspector.dart` | `BoardDagInspector`（循環検出・`hasUnarchivedDescendantsLocked`） |
| `src/board/board_events.dart` | `src/ledger/board_events.dart` | `BoardEventKind`, `BoardEvent` |
| `src/board/board_ledger_models.dart` | `src/ledger/board_ledger_models.dart` | `BoardTransitionOutcome`, `BoardBatchDeleteResult` 等台帳モデル |
| `src/board/board_restore_reconciler.dart` | `src/ledger/board_restore_reconciler.dart` | `BoardRestoreReconciler`（起動時 `reconcile`・孤児 `ws-card-*` 掃除） |
| `src/board/board_transition_pipeline.dart` | `src/ledger/board_transition_pipeline.dart` | `BoardTransitionPipeline`（状態遷移・SoD・WIP 上限・自動ディスパッチ） |
| `src/board/card_crud_service.dart` | `src/ledger/card_crud_service.dart` | `CardCrudService`（作成・一括作成・更新・並び替え） |
| `src/board/card_deletion_archive_service.dart` | `src/ledger/card_deletion_archive_service.dart` | `CardDeletionArchiveService`（アーカイブ・削除・6 条件ボトムアップ自動アーカイブ） |
| `src/board/card_governance_service.dart` | `src/ledger/card_governance_service.dart` | `CardGovernanceService`（SoD・予算・承認検査） |
| `src/board/card_resume_target_resolver.dart` | `src/ledger/card_resume_target_resolver.dart` | `CardResumeTargetResolver` |
| `src/board/card_validation_policy.dart` | `src/ledger/card_validation_policy.dart` | `CardValidationPolicy`, `CardMutationValidator` |
| `src/board/in_memory_board_card_store.dart` | `src/ledger/in_memory_board_card_store.dart` | `InMemoryBoardCardStore` |
| `src/board/ledger_state_store.dart` | `src/ledger/ledger_state_store.dart` | `LedgerStateStore`, `LedgerTransaction`（Level 1 `_cardMutex` 保持） |
| `src/board/stacked_cascade_service.dart` | `src/ledger/stacked_cascade_service.dart` | `StackedCascadeService`（親カード／親タスク連動カスケード） |
| `src/board/task_decomposition_service.dart` | `src/ledger/task_decomposition_service.dart` | `TaskDecompositionService`, `DecomposedCardDraft` |
| `src/board/workspace_task_ledger.dart` | `src/ledger/workspace_task_ledger.dart` | `WorkspaceTaskLedger` |
| `src/stacked_task_manager.dart` | `src/ledger/stacked_task_manager.dart` | `StackedTaskManager`, `createSysTaskStackSyscall` |
| `src/board/board_card_session_binder.dart` | `src/runner/board_card_session_binder.dart` | `BoardCardSessionBinder`, `BoardExecutionRunner` |
| `src/board/board_event_bus_runner.dart` | `src/runner/board_event_bus_runner.dart` | `BoardEventBusRunner`, `BoardCardRunOutcome` |
| `src/board/board_implementation_runner.dart` | `src/runner/board_implementation_runner.dart` | `BoardImplementationRunner`, `CardImplementationTrackerHook` |
| `src/board/board_review_runner.dart` | `src/runner/board_review_runner.dart` | `BoardReviewRunner`, `ReviewSessionSourceWriteGuardHook` |
| `src/task_bound_turn_runner.dart` | `src/runner/task_bound_turn_runner.dart` | `TaskBoundTurnRunner`, `TaskBoundTurnOutcome` |
| `src/board/audited_approval_executor.dart` | `src/integration/audited_approval_executor.dart` | `AuditedApprovalExecutor` |
| `src/board/board_mainline_integrator.dart` | `src/integration/board_mainline_integrator.dart` | `BoardMainlineIntegrator`（非同期 FIFO 本流統合キュー） |
| `src/board/card_mainline_integration_service.dart` | `src/integration/card_mainline_integration_service.dart` | `CardMainlineIntegrationService` |
| `src/board/plan_squash_service.dart` | `src/integration/plan_squash_service.dart` | `PlanSquashService` |
| `src/board/plan_status_mainline_finalizer.dart` | `src/integration/plan_status_mainline_finalizer.dart` | `PlanStatusMainlineFinalizer` |
| `src/board/board_learning_hooks.dart` | `src/learning/board_learning_hooks.dart` | `BoardLearningHooks`（カード単位軌道蓄積＆確定発火） |
| `src/board/board_syscall_descriptors.dart` | `src/syscalls/board_syscall_descriptors.dart` | 6 種カンバン／積層タスク `SyscallCatalogEntry` 定義 |
| `src/board/persona_board_syscalls.dart` | `src/syscalls/persona_board_syscalls.dart` | `sys_dispatch_card`, `sys_board_transition`, `sys_board_list`, `sys_board_update`, `sys_board_reorder` |
| `src/chat/chat_notification_bridge.dart` | `src/chat/chat_notification_bridge.dart` | `ChatNotificationBridge`（`BoardEvent` → チャット通知整形） |

#### (D) `packages/agent_acp` からの移設（5 ファイル）および `packages/agent_kanban` 抽出・新設ファイル（6 ファイル）

| 区分 | 旧パス / 抽出元 | 新パス (`packages/agent_kanban/lib/...`) | 責務・設計内容 |
| :--- | :--- | :--- | :--- |
| 移設 | `agent_acp/lib/src/server/board_rpc_common.dart` | `src/rpc/board_rpc_common.dart` | `SystemServiceHost` 経由でスコープ／`BoardCoordinator` 解決、`throwKanbanSyscallRpcError`（`SyscallError` → `JsonRpcException` 変換；`package:agent_acp` 依存ゼロ化） |
| 移設 | `agent_acp/lib/src/server/board_rpc_handlers.dart` | `src/rpc/board_rpc_handlers.dart` | `BoardRpcHandlers`（`ServiceRpcRegistrar` への `board_*` 14 ルート登録ファサード） |
| 移設 | `agent_acp/lib/src/server/board_crud_rpc_handlers.dart` | `src/rpc/board_crud_rpc_handlers.dart` | `board_list`, `board_create`, `board_update`, `board_reorder`, `board_archive`, `board_delete`, `board_batch_delete` |
| 移設 | `agent_acp/lib/src/server/board_decompose_squash_rpc_handlers.dart` | `src/rpc/board_decompose_squash_rpc_handlers.dart` | `board_decompose_preview`, `board_batch_create`, `board_plan_squash` |
| 移設 | `agent_acp/lib/src/server/board_workflow_rpc_handlers.dart` | `src/rpc/board_workflow_rpc_handlers.dart` | `board_transition`, `board_answer_input`, `board_run_review`, `board_retry_integrate` |
| 新設（抽出） | `agent_acp/lib/src/server/vcs_stack_rpc_handlers.dart` の `stack_*` 5 種 | `src/rpc/stack_rpc_handlers.dart` | `StackRpcHandlers`: `stack_list`, `stack_create`, `stack_update`, `stack_edit`, `stack_sync`（コア側は `tx_rollback`, `tx_squash`, `jj_diff` の 3 メソッドのみの `vcs_rpc_handlers.dart` へ純化；`[D-2010]` §6.2） |
| 新設（抽出） | `agent_acp/lib/src/server/acp_rpc_params.dart` + `agent_wire` の `requireCardId` | `src/rpc/kanban_rpc_params.dart` | `KanbanRpcParams` extension on `WireJsonParamsReader`: `requireCardId()`（`requirePrimaryOrFallbackString(primaryKey: 'cardId', fallbackKey: 'taskId')`）、`optionalCardBudget([String key = 'budget'])`、`optionalModelId`、`optionalReasoningEffort` |
| 新設（抽出） | `agent_wire` の 19 メソッド＋1 通知定数 | `src/wire/kanban_rpc_constants.dart` | `KanbanRpcMethods`（`board_*` 14 種＋`stack_*` 5 種）および `KanbanRpcNotifications`（`boardEvent = '_fm_agent_os/board_event'`）（`[D-2001]` §1.2 完全一致） |
| 新設（抽出） | `agent_drivers` `jj_workspace_ops.dart` の命名・結果型 | `src/jj/kanban_workspace_paths.dart` | `KanbanWorkspacePaths`（`cardWorkspaceName`, `cardWorkspaceRoot`, `taskWorkspaceName`, `taskWorkspaceRoot`）および `StackedCascadeTaskResult` |
| 新設（抽出） | `agent_runtime` `AgentPrompts` のカード／分解プロンプト 5 メソッド | `src/prompts/kanban_prompts.dart` | `KanbanPrompts`: `buildCardImplementationPrompt`, `buildCardReviewPrompt`, `buildCardReviewDecisionReminderPrompt`, `taskDecompositionSystemInstruction`, `buildTaskDecompositionPrompt` |
| 新設 | Ring 1 サービスエントリ | `src/kanban_system_service.dart` | `KanbanSystemService implements SystemService, TaskBoundRpcDelegate`（`[D-2014]`） |

### 1.3 `KanbanWorkspacePaths` と永続フォーマット 100% 双方向互換保証（`REQ-06`）

1. **ワークスペース物理パス・論理名の不変維持**:
   - `KanbanWorkspacePaths.cardWorkspaceName(String cardId)` → `'ws-card-${JjWorkspaceOps.sanitizeIdToken(cardId)}'`
   - `KanbanWorkspacePaths.cardWorkspaceRoot(String repoRoot, String cardId)` → `p.join(repoRoot, '.agent_os', 'ws', 'card_${JjWorkspaceOps.sanitizeIdToken(cardId)}')`
   - `KanbanWorkspacePaths.taskWorkspaceName(String taskId)` → `'ws-task-$taskId'`
   - `KanbanWorkspacePaths.taskWorkspaceRoot(String repoRoot, String taskId)` → `p.join(repoRoot, '.agent_os', 'ws', 'task_$taskId')`
2. **Mode B/C `<botHome>/board/cards/<cardId>/card.md` ＋ `artifacts/` 互換**:
   - `BoardCardMarkdownCodec.currentSchemaVersion = 1`（`schemaVersion: 1`）および実在 `BoardCardFrontmatterSchema.orderedFields` 全 **43** フロントマター項目（YAML キー順: `cardId`, `title`, `state`, `sortOrder`, `originChatContextId`, `originPersonaId`, `decomposedFromCardId`, `parentTaskId`, `targetWorkspaceDir`, `workspaceName`, `workspaceRoot`, `baseChangeId`, `workingChangeId`, `commitId`, `lastSyncedOpId`, `hasConflicts`, `conflictedFiles`, `assigneePersonaId`, `reviewerPersonaId`, `implementedByPersonaIds`, `assignedModel`, `assigned_reasoning_effort` (`jsonKey: 'assignedReasoningEffort'`), `reworkCount`, `maxReworks`, `replanCount`, `maxReplans`, `budget`, `pendingInput`, `diagnosticReason`, `dependsOnCardIds`, `integrationStatus`, `integratedCommitId`, `integrationMergeChangeId`, `finalizerChangeId`, `finalizerCommitId`, `squashedChangeId`, `squashedCommitId`, `integratedAtUtc`, `integratedBy`, `integrationOpId`, `workspaceArchived`, `createdAtUtc`, `updatedAtUtc`）のキー名・順序・`FrontmatterValueStyle` 直列化規則・`SecretRedactor` スクラブを 1 バイトも変更しない。
   - Markdown 本文の HTML コメント境界（`<!-- fm-section:description -->`, `<!-- fm-section:acceptance_criteria -->`, `<!-- fm-section:discussion_log -->`）と `Plan: <dir> | Kind: <kind>` ヘッダ（`AoDevCardHeader`）、および `artifacts/` サブディレクトリ構造を完全維持する。
3. **Mode A `<repo>/.agent_os/kanban/cards/<cardId>.json` および `<repo>/.agent_os/tasks/stacked_tasks.json` 互換**:
   - `BoardCard.toJson()` / `BoardCard.fromJson()` および `StackedTaskRegistry.toJson()` / `fromJson()` の JSON スキーマ・フォールバック解決を 100% 維持する。

---

## 2. 純粋 `JjDriver` プリミティブ上でのカンバン VCS ポリシー再配線（`REQ-05`, `REQ-06`）

D-2013: 純粋 `JjDriver` プリミティブ・`runAtomicOps` 上でのカンバン VCS ポリシー再配線

### 2.1 台帳・カスケード・復元・削除サービスの `JjDriver` 呼び出しマッピング

`packages/agent_kanban` 内の各サービスは、`[D-2004]`〜`[D-2006]` で確定した純粋 `JjDriver` の汎用プリミティブのみを厳密な引数名で呼び出し、独自 `Process.run('jj', ...)` やロック外 CLI 実行を一切行わない。

| `agent_kanban` クラス | 旧 `JjDriver` 呼び出し | 新 `JjDriver` プリミティブ呼び出し（`[D-2004]`〜`[D-2006]` 完全一致） |
| :--- | :--- | :--- |
| `CardCrudService` / `StackedTaskManager` | `allocateCardWorkspace` / `allocateTaskWorkspace` | `KanbanWorkspacePaths` で名前・パスを算出し、`jjDriver.allocateNamedWorkspace(workspaceName: wsName, workspaceRoot: wsRoot, baseChangeId: baseChangeId, defaultBaseStrategy: ..., description: desc, resolvePubOffline: ...)` を呼ぶ |
| `BoardRestoreReconciler` | `reattachCardWorkspace` | `jjDriver.reattachNamedWorkspace(workspaceName: card.workspaceName, workspaceRoot: card.workspaceRoot, targetChangeId: card.workingChangeId)` ＋ `jjDriver.inspectWorkspaceRevision(target: JjWorkspaceTarget(id: card.cardId, workspaceRoot: card.workspaceRoot, workingChangeId: card.workingChangeId, commitId: card.commitId))` |
| `StackedCascadeService` / `StackedTaskManager` | `syncTaskWorkspaceAndCascade` | 起点ノードを `primary`、下流 DAG トポロジ順リストを `descendants`（`List<JjWorkspaceTarget>`）へ射影し、`jjDriver.syncWorkspaceAndCascade(primary: primaryTarget, descendants: descendantTargets, alreadySnapshottedOpId: opId)` の `({primary, cascaded, opId})` を `StackedCascadeTaskResult` / `BoardCard` へ逆射影 |
| `WorkspaceTaskLedger.syncWorkingCopyAndCascadeForPcb` | `integrateWorkerChangesIntoTask` | `jjDriver.integrateChangesIntoWorkspaceAndCascade(target: taskTarget, sourceChangeIds: [workerChangeId], abandonSourceChanges: true, descendants: descendantTargets)` |
| `TaskBoundTurnRunner` / `StackRpcHandlers` | `diffForTask` | `jjDriver.diffTargetWithFallback(workspaceRoot: node.workspaceRoot, workingChangeId: node.workingChangeId, commitId: node.commitId)` |
| `CardDeletionArchiveService` | `removeCardWorkspace` / `removeTaskWorkspace` | `jjDriver.removeNamedWorkspace(workspaceName: wsName, workspaceRoot: wsRoot, workingChangeId: card.workingChangeId, abandonChange: abandonChange)` |

### 2.2 `CardMainlineIntegrationService` / `BoardMainlineIntegrator` / `JjMainlineCardIntegrator` の原子トランザクション配線

1. **非同期 FIFO 本流統合とロック階層厳守**:
   - `BoardMainlineIntegrator` は `review -> done` 遷移完了後に `enqueueCardIntegration(cardId)` を非同期 FIFO キューで直列処理する。
   - **ロック階層**: `Level 1 (LedgerStateStore._cardMutex) -> Level 2 (JjDriver._mutex)` の単方向のみを許容する。Level 2（`jjDriver.runAtomicOps` / `runSerializedSession`）コールバック内から Level 1 ロックを新規取得することは絶対に行わない（`[D-2006]`）。
2. **3 ステップ分離実行フロー**:
   - **Step A（Level 1 `beginCardIntegration`）**: `CardMainlineIntegrationService.beginCardIntegration` が Level 1 `_cardMutex` 下で冪等性を確認し、`integrationStatus = BoardIntegrationStatus.integrating` を永続化して **Level 1 ロックを解放** する。
   - **Step B（Level 2 `jjDriver.runAtomicOps` 原子トランザクション）**:
     ```dart
     final mergeRes = await jjDriver.runAtomicOps<MainlineMergeResult>(
       repositoryPath: jjDriver.workspaceHostRoot,
       refreshWorkspacesOnRollback: <String>[
         if (card.workspaceRoot.isNotEmpty) card.workspaceRoot,
       ],
       // 既定 `shouldRollback: (r) => !r.ok` により、SyscallResult.failure または例外時は自動 `jj op restore <preOpId>`
       action: (JjTransactionSession tx, String preOpId) async {
         final integrator = JjMainlineCardIntegrator(
           cliRunner: tx.cliRunner,
           workspaceManager: tx.workspaceManager,
           workspaceHostRoot: tx.workspaceHostRoot,
         );
         return integrator.integrateCardIntoMainlineLocked(
           cardId: card.cardId,
           cardTitle: card.title,
           workingChangeId: card.workingChangeId,
           cardWorkspaceRoot: card.workspaceRoot,
         );
       },
     );
     ```
     - `integrateCardIntoMainlineLocked` は `docs/cheatsheet/jj_mainline_card_merge_and_plan_squash.md` の手順どおり、中間 `empty && description == ""` リビジョン掃除、本流 `@` 上の人間の未コミット WIP 保全、2 親マージコミット統合（または `skippedEmpty` / `alreadyIntegrated`）を実行する。
     - **競合 B-1 隔離**: `cardBaseConflict` / `mainlineWorkingCopyConflict` 検出時は `integrateCardIntoMainlineLocked` 内で一時マージ試行をクリーンアップして本流 `@` を無傷（`conflict=false`）に保った上で `SyscallResult.success(MainlineMergeResult(outcome: MainlineMergeOutcomeKind.cardBaseConflict, ...))` を返す（`r.ok == true` のため `op restore` せず確定検査結果を返却）。一方、CLI 異常や `PlanStatusMainlineFinalizer`（Acceptance カード完了時の `90_status.md` 確定コミット）の途中失敗（`!r.ok` または例外）時は `runAtomicOps` が `jj op restore <preOpId>` を自動実行し、本流汚染をゼロにする（`[D-2006]`）。
   - **Step C（Level 1 結果確定＋6 条件ボトムアップ `ws-card-*` 自動アーカイブ）**:
     - Level 1 `_cardMutex` を再取得して `integrationStatus`（`integrated` / `skippedEmpty` / `conflict` / `failed`）、`integratedCommitId`、`integrationMergeChangeId`、`finalizerChangeId`、`finalizerCommitId`、`integrationOpId` を `card.md` / `.json` に永続化する。
     - 競合時は `integrationStatus = BoardIntegrationStatus.conflict`（および `conflictedFiles`）を記録して `ws-card-*` を保持し、解消後の `board_retry_integrate` を可能にする。
     - 統合完了時は `CardDeletionArchiveService.tryAutoArchiveCardAndAncestorsLocked` が実コードどおり以下の **6 条件 AND ゲート** をボトムアップ評価し、すべて満たす場合のみ `jjDriver.removeNamedWorkspace` で `.agent_os/ws/card_*` を自動削除して `workspaceArchived = true` を記録する：
       1. `!c.workspaceArchived && c.state == BoardCardState.done`
       2. `c.integrationStatus.isSatisfiedForDependency`（`integrated` または `skippedEmpty`）
       3. `c.integrationStatus == BoardIntegrationStatus.skippedEmpty` または有効 Change ID（`squashedChangeId ?? workingChangeId`）が本流履歴 `((::@- ~ root()) | (::@ ~ root())) & (change_id(<id>) ~ root())` に到達済み（`jjDriver.runSerializedSession((tx) => tx.cliRunner.logJson(...))` で検証）
       4. `c.parseAoDevHeader()?.isAcceptance == true`（`Kind: acceptance`）の場合、`c.finalizerCommitId` が非空で確定済み
       5. `!_dagInspector.hasUnarchivedDescendantsLocked(c.cardId)`（未アーカイブの子孫ワークスペースなし）
       6. `!_stateStore.isCardActive(c.cardId)`（アクティブ実行・レビューなし）

### 2.3 `PlanSquashService` / `JjPlanSquashOps` のロック外承認ゲートと `op restore` 配線

`board_plan_squash` は人間の `ApprovalGate` 待機を含むため、**承認待機中は Level 1・Level 2 のいずれのロックも一切保持しない** 6 ステップ構造とする：

1. **Step 1（Level 1 `PlanSquashService.readPlanSquashInputs`）**: `Plan: docs/plan_...`（`AoDevCardHeader`）に属する全カードが `BoardCardState.done` かつ `integrationStatus.isSatisfiedForDependency`（Acceptance カードは `finalizerCommitId` 確定済み）であることを検証し、`planChangeIds` を収集して Level 1 ロックを解放する。
2. **Step 2（Level 2 `jjDriver.runSerializedSession` 事前検査）**: `JjPlanSquashOps(cliRunner: tx.cliRunner, workspaceHostRoot: tx.workspaceHostRoot).preflightPlanSquashLocked(planChangeIds: planChangeIds)` で **Guard 1**（連続・非汚染・非分岐の本流レンジ）および **Guard 2**（対象外変更混入・競合ゼロ）を非破壊検証し、`PlanSquashPreflight` プレビューを取得して Level 2 ロックを解放する。
3. **Step 3（ロック外 `AuditedApprovalExecutor` 承認待機）**: Level 1 = 解放、Level 2 = 解放の状態で `ApprovalGate` に対象コミット一覧・差分プレビューを提示して承認を待つ（デッドロック構造的ゼロ）。
4. **Step 4（Level 1 短時間再検証）**: 承認待機中にプラン内カード状態が変化していないことを再確認して Level 1 ロックを解放する。
5. **Step 5（Level 2 `jjDriver.runAtomicOps<PlanSquashResult>` 原子 Squash 実行）**:
   - `action: (tx, preOpId) => JjPlanSquashOps(cliRunner: tx.cliRunner, workspaceHostRoot: tx.workspaceHostRoot).executePlanSquashLocked(...)` によりプラン全コミット＋`90_status.md` パス限定折り込みを単一コミットへ圧縮する。
   - 途中で競合・失敗（`!r.ok`）または例外が発生した場合は、`runAtomicOps` が `jj op restore <preOpId>` で Squash 前の Operation へ 100% 原子ロールバックする。
6. **Step 6（Level 1 完了記録）**: プラン対象カードに `squashedChangeId` と `squashedCommitId` を記録し、`BoardEvent` を通知する。

---

## 3. `KanbanSystemService`（Ring 1 `SystemService` & `TaskBoundRpcDelegate`）設計（`REQ-02`, `REQ-03`, `REQ-04`, `REQ-06`）

D-2014: `KanbanSystemService` による Ring 1 `SystemService` & `TaskBoundRpcDelegate` 実装

### 3.1 クラス構造と `onMount` 配線

`packages/agent_kanban/lib/src/kanban_system_service.dart` に `[D-2010]` の `SystemService` および `TaskBoundRpcDelegate` を実装する `KanbanSystemService` を定義する。

```dart
class KanbanSystemService implements SystemService, TaskBoundRpcDelegate {
  KanbanSystemService({
    BoardCoordinatorRegistry? boardRegistry,
    BoardCardStore? customCardStore,
    String? jjExecutable,
    DateTime Function()? clock,
  })  : _injectedRegistry = boardRegistry,
        _customCardStore = customCardStore,
        _jjExecutable = jjExecutable,
        _clock = clock;

  static const String kServiceId = 'kanban';
  static const String kCapabilityScope = 'svc:kanban';
  static const CapHandle kCapabilityHandle = CapHandle('cap_svc_kanban');

  late SystemServiceHost _host;
  late BoardCoordinatorRegistry _boardRegistry;
  late TaskDecompositionService _decompositionService;
  late TaskBoundTurnRunner _taskBoundTurnRunner;
  final BoardCoordinatorRegistry? _injectedRegistry;
  final BoardCardStore? _customCardStore;
  final String? _jjExecutable;
  final DateTime Function()? _clock;
  final Map<String, StreamSubscription<BoardEvent>> _boardEventSubs =
      <String, StreamSubscription<BoardEvent>>{};
  bool _disposed = false;

  @override
  String get serviceId => kServiceId;

  BoardCoordinatorRegistry get boardRegistry => _boardRegistry;
}
```

`onMount(SystemServiceHost host)` での同期初期化内容：
1. `_host = host` を保持し、`_boardRegistry`（スコープキーごとの `BoardCoordinator` 管理・生成時に `BoardEvent` ストリームを購読して `host.sendNotification(KanbanRpcNotifications.boardEvent, event.toJson())` と `ChatNotificationBridge` → `host.emitChatTaskNotification(...)` へ転送）を構築する。
2. `_decompositionService` および `_taskBoundTurnRunner` を構築し、`host.registerTaskBoundRpcDelegate(this)` を登録する。
3. **`PersonaUsageGuard` 登録（`[D-2008]`）**:
   `host.registerPersonaUsageGuard(_checkPersonaInUse)` を登録する。`_checkPersonaInUse` は既知の Bot Home / アクティブスコープの `BoardCoordinator`（未ロード時はディスク上の `BoardCardStore` も走査）を検査し、`!card.state.isTerminal`（`done` / `failed` 以外の未完了状態）かつ `card.assigneePersonaId` または `card.reviewerPersonaId` が `canonicalPersonaId` に大文字小文字無視で一致するカードが 1 件でも存在する場合、アーカイブ副作用を実行する前に `SyscallError(code: SyscallErrorCode.econflict, reason: 'PERSONA_IN_USE', message: ...)` を返す。
4. **コア `PersonaConsultRunner` からの逆参照除去**:
   コア `packages/agent_runtime/lib/src/persona/persona_consult_runner.dart` にあった `final BoardCoordinator? Function()? boardCoordinatorProvider;` フィールドと `boardCoordinatorProvider?.call()?.emitTeamEvent(event)` 呼び出しを削除し、コア既存の `onTeamEvent?.call(event)` コールバック一本に統一する（カードセッション側は `BoardCardSessionBinder` が `onTeamEvent: coordinator.onTeamEvent` を渡すため挙動 100% 同一）。

### 3.2 `'svc:kanban'` Capability 付与規則・6 種 Syscall・セッション寄与（`contributeToSession`）

`contributeToSession(ServiceSessionCompilationContext ctx)` は以下の厳密な最小権限・ポリシー寄与を返す：

1. **`'svc:kanban'` Capability 付与条件（`[D-2002]`, `[D-2003]`）**:
   - 以下の条件を満たす場合に限り、`CapabilityEntry(handle: kCapabilityHandle, resourceScope: 'svc:kanban', rights: const <CapRight>{CapRight.read, CapRight.writeCow})` を `extraServiceCapabilities` に寄与する：
     - `!ctx.isConsultSession`（`sys_ask_persona` 読み取り専用相談セッションには **絶対付与しない**）
     - かつ `(ctx.roots.isBotMode || (ctx.stage >= 3 && !ctx.isGroupChatSession))`（Mode B/C Bot セッション、`chat:group` オーケストレータ／ペルソナ、および Mode A Stage 3 Lead セッションの `sys_task_stack` 用）
   - `SessionContextCompiler.buildLeadCSpace`（`[D-2003]` §3.2）は `runPhase == SessionRunPhase.task` のときのみ `extraServiceCapabilities` をマージするため、`bootstrap` フェーズ・`retrospective` フェーズには `'svc:kanban'` が一切付与されない。また Ring 3 子ワーカーは `cspace.nonServiceRights` のみから縮小派生（`[D-2002]` §2.2）するため、子ワーカーへ `'svc:kanban'` が漏洩することも構造的にゼロである。

2. **6 種 Syscall の `(requiredRight, requiredScope: 'svc:kanban')` と `SyscallExposurePolicy` 一覧**:

| Syscall 名 | `requiredRight` | `requiredScope` | `requiresBotModeTaskPhase` | `allowedInGroupChat` | `opensPassGateOnMutation` | 追加公開条件 / 備考 |
| :--- | :--- | :--- | :---: | :---: | :---: | :--- |
| `sys_board_list` | `CapRight.read` | `'svc:kanban'` | `true` | `true` | `false` | Mode B/C `task` フェーズのみ公開（読取系のため `[PASS]` ゲートを開かない） |
| `sys_dispatch_card` | `CapRight.writeCow` | `'svc:kanban'` | `true` | `true` | `true` | Mode B/C `task` フェーズのみ公開；成功時 `chat:group` `[PASS]` ゲート開放 |
| `sys_board_transition` | `CapRight.writeCow` | `'svc:kanban'` | `true` | `true` | `true` | 同上（SoD・WIP 上限・完了条件をパイプライン検証） |
| `sys_board_update` | `CapRight.writeCow` | `'svc:kanban'` | `true` | `true` | `true` | 同上 |
| `sys_board_reorder` | `CapRight.writeCow` | `'svc:kanban'` | `true` | `true` | `true` | 同上 |
| `sys_task_stack` | `CapRight.writeCow` | `'svc:kanban'` | `false` | `false` | `false` | `minStage: 3`, `customSchemaPredicate: (c) => c.isStage3Team \|\| c.roots.isBotMode`（`chat:group` 非公開） |

   - `buildRuntimeSyscalls` では全 6 個の `SyscallDefinition` にも `requiredScope: 'svc:kanban'` を設定し、`KernelBootstrapConfig.runtimeSyscallBuilders`（`KernelBootstrap.create` 内で `bootstrap = KernelBootstrap._(...)` 構築直後に評価され `bootstrap.syscallGate` へ登録；`[D-2007]`）を通じて登録する。したがってスキーマ非公開セッションから LLM がツール名をハルシネーション直叩きしても、Ring 0 `SyscallGate.invoke` が `EPERM (CAPABILITY_DENIED)` で確実に遮断する。

3. **VFS 保護パス・カスケード同期・動的プロンプト寄与（`RV-001` 整合）**:
   - コア `VfsAclPolicyBuilder.botHomeTaskReadOnlySubpaths` は、Mode B `--no-kanban` 起動時にもコア自己成長機能の `/workspace/board/proposals/*.json` および既存 `card.md` 資産を改ざんから守る（`TA-P4-06`）ため、`'/workspace/board'` 自体をコア既定 Read-Only 保護パスとして保持する（`[D-2008]`）。その上で `KanbanSystemService.contributeToSession` は、`ctx.roots.isBotMode` のときに書込例外 **`extraBotHomeWritableExceptionSubpaths: const <String>['/workspace/board/cards/*/artifacts']`**（および冪等な `extraBotHomeReadOnlySubpaths: const <String>['/workspace/board']`）を寄与する。これにより、マウント時は `card.md` と `proposals/*.json` を Read-Only 保護したまま `artifacts/` 出力のみを許可し、`--no-kanban` 非マウント時は `artifacts/` 書込例外が開かず `/workspace/board` 全体が Read-Only 保護（`EACCES: READ_ONLY_SUBPATH`）される。
   - `customWorkingCopySyncForPcb`: アクティブスコープに `BoardCoordinator` が存在する場合、`coordinator.ledger.syncWorkingCopyAndCascadeForPcb` を返し、ワーカー完了時のカスケード同期を有効化する。
   - `extraStage3ToolBullets` / `customPostWorkerHint` / `extraGroupChatActionHints`: Stage 3 非グループチャット時に `- sys_task_stack: Create/list/switch/sync/integrate/diff/abandon stacked task workspaces.` および積層タスク統合ヒントを、Mode B/C `chat:group` 時に `'sys_board_* / sys_dispatch_card'` を寄与する。
   - `suppressDefaultTeamEventForwarding`: `'card:*'` セッションで `BoardCardSessionBinder` が専用 `onTeamEvent` 転送を担う場合 `true` を返す。

4. **単体セッションおよび `BoardCardSessionBinder` 用の冪等寄与適用ヘルパ（`RV-003` 対応）**:
   - `packages/agent_kanban/test/**`（全 28 テスト）など `AcpServer` を経由せず `BoardCoordinator` / `ActorSessionManager` / `KernelBootstrapConfig` を直接構築する単体経路、ならびに `BoardCardSessionBinder.attachCardRuntimeToConfig` からの子セッション派生経路の双方でサービス寄与が漏れなく配線されるよう、`KanbanSystemService` に以下の静的冪等ヘルパを定義する：
     ```dart
     static KernelBootstrapConfig applyContributionToConfig(
       KernelBootstrapConfig base, {
       required BoardCoordinator? Function() boardCoordinatorProvider,
       StackedTaskManager? Function()? stackedTaskManagerProvider,
       bool isConsultSession = false,
     });
     ```
   - `applyContributionToConfig` は `base` 上の `extraServiceCapabilities`・`extensionCatalogEntries`・`runtimeSyscallBuilders`・`extraBotHomeReadOnlySubpaths`・`extraBotHomeWritableExceptionSubpaths`・`customWorkingCopySyncForPcb`・`extraStage3ToolBullets`・`customPostWorkerHint`・`extraGroupChatActionHints`（`[D-2007]` / `[D-2008]` 拡張フィールド群）に対し、`'svc:kanban'` および 6 種 syscall が未適用の場合のみ重複なしで冪等マージした `KernelBootstrapConfig` を返す。
   - `BoardCardSessionBinder.attachCardRuntimeToConfig` は、`base.deriveChildSession(kind: DerivedSessionKind.autonomousTaskExecution, ...)` を呼ぶ直前に `KanbanSystemService.applyContributionToConfig(base, boardCoordinatorProvider: () => coordinator, stackedTaskManagerProvider: () => ledger.stackedTaskManager)` を冪等適用する。`[D-2007]` の `deriveChildSession` 継承規則により `DerivedSessionKind.autonomousTaskExecution`（および `rehydratedActor`）は上記サービス寄与フィールド一式を完全継承するため、**カード実装セッション `'card:<id>'` と自動レビューセッション `'card:<id>:review'`（`sys_board_transition` による判定遷移を含む）の双方**で `'svc:kanban'`・6 種 syscall・`artifacts/` VFS 書込例外・カスケード同期が確実に機能する（一方 `personaConsult` と `retrospective` は `'svc:*'`・`runtimeSyscallBuilders`・`customWorkingCopySyncForPcb` を非継承隔離する）。

### 3.3 セッションポリシー（`resolveSessionPolicy`）とカード完了・差し戻し時遅延学習フック

`resolveSessionPolicy(SessionKey sessionKey, ExecutionRoots roots)` は、`sessionKey.contextId.startsWith('card:') || sessionKey.contextId.startsWith('task:')` のセッションに対して以下の `SessionLifecyclePolicy`（`[D-2007]`）を返す（該当しないセッションには `null`；単体テスト経路用に同等の静的 `KanbanSystemService.buildSessionPolicyResolver(...)` も提供する）：

- `executionCategory: SessionExecutionCategory.autonomousTask`（`LeadAgent.defaultAutonomousMaxStepsPerTurn = 200`、すなわち `max(200, chatMaxStepsPerTurn)` を適用。`BoardCardSessionBinder.attachCardRuntimeToConfig` も `DerivedSessionKind.autonomousTaskExecution` を使用する）
- `defaultPriority: ExecutionPriority.normal`
- `forcePersistSnapshotOnTurnEnd: true`（Mode A でもターン終了ごとにワークスペース束縛スナップショットを保存）
- `preserveOnWorkspaceSwitch: true`（`_fm_agent_os/workspace_switch` 実行時もアクティブ自律カード／タスクセッションを破棄しない）
- `deferImmediateTurnLearning: true`（ターン単位での即時スキル telemetry 更新／3 分アイドル自動内省タイマを抑制）
- `onTurnTrajectoryCaptured`: `sessionKey.contextId` が `':review'` で終わらない実装セッションの `CapturedTurnTrajectory` を `BoardLearningHooks.recordCardTurnTrajectory(trajectory)` に蓄積する。その後 `BoardTransitionPipeline` で確定遷移（`BoardTransitionOutcome`）がコミットされた際、`BoardLearningHooks.handleConfirmedTransitionLearning` が `[D-2007]` の `BackgroundJobScheduler` 公開 API を呼び出す：
  - **`review -> done` 承認完了時**（`outcome.fromState == BoardCardState.review && outcome.toState == BoardCardState.done`）:
    `host.jobScheduler.recordSupervisedSkillOutcome(agentHomeDir: agentHomeDir, personaId: personaId, originSessionId: 'card:${card.cardId}', activatedSkillNames: ..., succeeded: true)` および条件合致時 `enqueueSupervisedRetrospective(agentHomeDir: agentHomeDir, personaId: personaId, originSessionId: 'card:${card.cardId}', triggerReason: 'card_done', distillInput: ...)`
  - **差し戻し（Rework: `review -> in_progress` 等、`outcome.wasRework == true`）時**:
    `recordSupervisedSkillOutcome(..., succeeded: false)` および `enqueueSupervisedRetrospective(..., triggerReason: 'card_rework', outcomeOverride: 'rework_requested', distillInput: ...)`

### 3.4 RPC ルート登録・表示記述子・`TaskBoundRpcDelegate`・ワークスペース切替・`dispose()`

1. **`registerRpcRoutes(ServiceRpcRegistrar registrar)`**:
   - `BoardRpcHandlers(host: _host, service: this).register(registrar)` により `KanbanRpcMethods.board*` 全 **14** メソッドを登録する。
   - `StackRpcHandlers(host: _host, service: this).register(registrar)` により `KanbanRpcMethods.stack*` 全 **5** メソッドを登録する。
2. **`syscallDisplayDescriptors`**:
   - 旧 `acp_syscall_catalog.dart` から抽出した 6 件の `ServiceSyscallDisplayDescriptor`（`sys_task_stack`, `sys_dispatch_card`, `sys_board_transition`, `sys_board_list`, `sys_board_update`, `sys_board_reorder`）を返し、`AcpEventMapper` がハードコード無しで ACP `ToolKind`・タイトルへ変換できるようにする（`[D-2010]` §6.1〜§6.2）。
3. **`TaskBoundRpcDelegate` 4 メソッド実装**:
   - `runTaskBoundPromptTurn`: `TaskBoundTurnRunner` に委譲し、`taskId` に紐づく `StackedTaskNode` または `BoardCard` ワークスペースへバインドしてプロンプトを実行し、完了後に `_host.actorManager.saveWorkspaceBoundSnapshotFromSession(...)` でスナップショットを保存する。
   - `handleTaskDiff`: `StackedTaskNode` / `BoardCard` を解決し、`jjDriver.diffTargetWithFallback(workspaceRoot: ..., workingChangeId: ..., commitId: ...)` の差分ペイロードを返す。
   - `handleTaskSquash`: `StackedTaskManager` のタスク squash 統合と下流カスケード同期を実行して結果を返す。
   - `handleTaskSignal`: `taskId` から対象アクティブセッション（`card:$taskId`, `card:$taskId:review`, `task:$taskId` 等）または `BoardEventBusRunner` のアクティブ `CancellationTokenSource` を特定し、`_host.processSignalDispatcher.dispatch(...)` をラップしてシグナル配送とタスク状態更新を実行する。
4. **`contributeStatus` / `hasActiveBotHomeJobs` / `onBeforeWorkspaceSwitch` / `dispose()`**:
   - `contributeStatus`: `_fm_agent_os/status` 応答に対し、アクティブスコープに `BoardCoordinator` があれば `{'board': coordinator.buildStatusSummaryJson()}` を寄与する。
   - `hasActiveBotHomeJobs(previousAgentHomeDir, {activeWorkspaceCwd})`: 対象 Bot Home の `BoardCoordinator` で `coordinator.eventBus.hasActiveRuns || !coordinator.integrator.isIdle` のとき `true` を返し、`_fm_agent_os/workspace_switch`（`detachBotHome: true`）を状態変更前に **`ECONFLICT: BOT_JOBS_ACTIVE`** で Fail-Closed 拒否させる（`[D-2010]` §6.1, `[D-2011]` §6.6）。
   - `onBeforeWorkspaceSwitch({required newCwd, required newAgentHomeDir, required detachBotHome})`: `_fm_agent_os/workspace_switch` の事前検証後・チャットセッション Rebind 前に呼ばれ、切替先スコープの `BoardCoordinator` を取得／生成して `await coordinator.restoreAndReconcile()` および `coordinator.updateDefaultTargetWorkspaceDir(newCwd)` を実行する（失敗時は `SyscallError` を返して切替を中断）。
   - `dispose()`: `_disposed = true` とし、全 `_boardEventSubs` を `cancel()` した上で `await _boardRegistry.disposeAll()`（進行中ランナーの協調停止・ドレイン待機を行い、未完了 `ws-card-*` 物理ディレクトリは次回 `restoreAndReconcile` 用に保全）を完了させる。

---

## 4. `acp_cli_client` および `agent_acp` Composition Root 配線（`REQ-03`, `REQ-07`）

D-2015: `acp_cli_client`（`/kanban`・`/stack`・`--no-kanban`）および `agent_acp` 配線仕様

### 4.1 `packages/agent_acp` サーバ・ブートストラップ側の変更箇所一覧

| ファイル (`packages/agent_acp/...`) | 変更内容（`[D-2010]`, `[D-2011]` 100% 整合） |
| :--- | :--- |
| `bin/agent_os_daemon.dart` | `ArgParser` に `--no-kanban`（`negatable: false`）を追加（既存の `--kanban-max-steps` フラグ名は互換維持し、不要な別名フラグは新設しない）。`AcpServerConfig(..., enableKanban: !parsed.flag('no-kanban'))` を渡す |
| `lib/src/server/acp_rpc_params.dart` / `lib/src/acp_server.dart` | `AcpServerConfig` から `boardCoordinatorRegistry` を撤去し、`enableKanban`（既定 `true`）、`services`、`extraServices` を追加。`AcpServer` コンストラクタで同期マウントし、`dispose()` で `_mountedServices.reversed` を先行 `await service.dispose()` してからコアを逆順破棄 |
| `lib/src/acp_syscall_catalog.dart` / `lib/src/acp_event_mapper.dart` | `kAcpSyscallCatalog` からカンバン系 6 種を撤去し、`AcpEventMapper` に `extraSyscallDescriptors` を動的合成 |
| `lib/src/server/acp_runtime_container.dart` / `acp_bootstrap_wiring.dart` | `BoardCoordinatorRegistry` / `TaskDecompositionService` / `TaskBoundTurnRunner` 直接保持および `ws-card-` ハードコードを撤去し、`SystemServiceHost`・`mountedServices` の `resolveSessionPolicy` / `contributeToSession` 合成へ置換 |
| `lib/src/server/vcs_rpc_handlers.dart`（旧 `vcs_stack_rpc_handlers.dart`） | `stack_*` 5 ハンドラを `agent_kanban` へ移設し、実在コア 3 メソッド **`_fm_agent_os/tx_rollback`, `_fm_agent_os/tx_squash`, `_fm_agent_os/jj_diff`** のみを保持。`tx_squash` / `jj_diff` で `params['taskId']` 指定時は `taskBoundRpcDelegate` へ委譲し、未マウント時は `-32602` (`EINVAL: TASK_SERVICE_NOT_MOUNTED`) を返す |
| `lib/src/server/session_prompt_rpc_handlers.dart` / `session_process_rpc_handlers.dart` | `session/prompt` の **`_meta["fm_agent_os/taskId"]`**（`AcpMetaKeys.taskId`）および `_fm_agent_os/signal` の `params['taskId']` 指定時に `taskBoundRpcDelegate` へ委譲。未マウント時は画像 Blob 保存や履歴追記の前に `-32602` (`EINVAL: TASK_SERVICE_NOT_MOUNTED`) で即拒否 |
| `lib/src/server/workspace_rpc_handlers.dart` / `context_inspect_rpc_handlers.dart` | `_fm_agent_os/workspace_switch` で全 `mountedServices` の `hasActiveBotHomeJobs`（`true` なら `ECONFLICT: BOT_JOBS_ACTIVE`）と `onBeforeWorkspaceSwitch` を呼び、`_fm_agent_os/status` に `contributeStatus()` をマージ、`_fm_agent_os/context_inspect` に `host.mountedServices` を渡す |

### 4.2 `acp_cli_client`（`/kanban`・`/stack`・`/diff`・`context inspect`・`--no-kanban`）配線と Fail-Closed 挙動

`packages/agent_acp` は Composition Root 兼 CLI パッケージとして `package:agent_kanban/agent_kanban.dart` を import できるため、CLI コマンド群のワイヤ定数参照を `KanbanRpcMethods` / `KanbanRpcNotifications` へ切り替える：

1. **`lib/src/cli/acp_cli_runner.dart`**:
   - `buildArgParser()` に `--no-kanban`（`negatable: false`）を追加する。
   - `resolveDaemonLaunch` に `bool noKanban = false` を追加し、`SharedDaemonLauncher.resolve(..., extraDaemonArgs: <String>[if (kanbanMaxSteps != null) ...<String>['--kanban-max-steps', '$kanbanMaxSteps'], if (noKanban) '--no-kanban'])` で子デーモンへ転送する（`[D-2001]` §1.2）。
   - `peer.onNotification` の通知分岐 `case AcpNotifications.boardEvent:` を `case KanbanRpcNotifications.boardEvent:` に更新する。
2. **`lib/src/cli/context_inspect_subcommand.dart`**:
   - `ArgParser` に `--no-kanban`（`negatable: false`）を追加し、オフライン検査時に `services: parsed.flag('no-kanban') ? const <SystemService>[] : <SystemService>[KanbanSystemService()]` を `ContextInspectionRequest` へ渡す。
3. **`lib/src/cli/cli_kanban_read_commands.dart` / `cli_kanban_mutation_commands.dart` / `cli_vcs_and_growth_commands.dart`**:
   - `AcpMethods.board*` / `AcpMethods.stack*` 参照をすべて `KanbanRpcMethods.*` に置換する。
4. **`--no-kanban` 起動時の CLI Fail-Closed 挙動表**:

| CLI 操作 | `--no-kanban` 時のデーモン応答 | `acp_cli_client` の表示・終了挙動 |
| :--- | :--- | :--- |
| `/kanban`（`list`, `show`, `create`, `update`, `transition`, `next`, `answer`, `continue`, `review`, `integrate`, `archive`, `delete`, `plan-squash`） | JSON-RPC `-32601 Method not found` | 既存の `on JsonRpcException catch (e)` により `[Kanban Error] ... (-32601 Method not found)` を出力し、`const CliLineAction(failed: true)` で REPL をクラッシュさせず安全に失敗応答 |
| `/stack`（`list`, `create`, `edit`, `sync`） | JSON-RPC `-32601 Method not found` | `[Stack Error] ... (-32601 Method not found)` を出力し、`const CliLineAction(failed: true)` で REPL 継続 |
| `/diff <revOrTaskId>`（位置引数） | 内部の `stack_list` 照会が `-32601` を返すが、`handleDiff` の既存 `on JsonRpcException { matchedTask = false; }` が捕捉 | 自動的に通常リビジョン `params['rev'] = arg` としてコア `_fm_agent_os/jj_diff` へフォールバック実行 |
| `/diff --task <id>`（明示タスク指定） | コア `_fm_agent_os/jj_diff` が `-32602` (`EINVAL: TASK_SERVICE_NOT_MOUNTED`) を返却 | `[Diff Error] ... TASK_SERVICE_NOT_MOUNTED` を出力し、`const CliLineAction(failed: true)` で Fail-Closed 応答 |
| 通常チャット・`/board`（共有ボード）・`/personas`・`/skills`・`/growth`・`/reflect`・`/rollback`・`/workspace`・`/context`・MCP | 全コア RPC 正常稼働 | 影響ゼロで 100% 正常動作 |

---

## 5. `packages/agent_workbench` の Pure-Wire 分離と 1:1 同期保証（`REQ-01`, `REQ-07`）

D-2016: `packages/agent_workbench`（Pure-Wire `acp_kanban_app`）のワイヤ定数分離と 1:1 同期保証

### 5.1 `packages/agent_workbench` 内の変更対象実ファイル一覧（`lib/` 6 ファイル・29 箇所 ＋ `test/` 1 ファイル・2 箇所）

`packages/agent_workbench` は `E3-4` により Workspace 内依存が `agent_wire` のみに厳格制限されており、`agent_kanban` を import してはならない。実コード `packages/agent_workbench/{bin,lib,test}/**/*.dart` 全 34 ファイル（`bin`/`lib` 21 本＋`test` 13 本）を走査した結果、`[D-2001]` の `agent_wire` 純化に伴い更新するファイルは以下の **計 7 ファイル（`lib/` 6 ファイル 29 箇所 ＋ `test/` 1 ファイル 2 箇所）** のみである：

| 対象ファイル (`packages/agent_workbench/...`) | 現行の参照シンボル（実コード突合） | 更新内容 |
| :--- | :--- | :--- |
| `lib/src/bridge/bridge_board_rpc_client.dart` | `AcpMethods.{stackCreate, stackEdit, stackSync, boardCreate, boardUpdate, boardReorder, boardDecomposePreview, boardBatchCreate, boardTransition, boardAnswerInput, boardRunReview, boardRetryIntegrate, boardArchive, boardDelete, boardBatchDelete, boardPlanSquash}`（16 箇所） | `WorkbenchKanbanMethods.*` へ置換 |
| `lib/src/bridge/bridge_notification_router.dart` | `AcpNotifications.boardEvent`（2 箇所） | `WorkbenchKanbanNotifications.boardEvent` へ置換 |
| `lib/src/bridge/bridge_persona_growth_rpc_client.dart` | `AcpMethods.boardUpdate`（1 箇所）、`AcpMethods.stackUpdate`（2 箇所） | `WorkbenchKanbanMethods.{boardUpdate, stackUpdate}` へ置換 |
| `lib/src/bridge/bridge_snapshot_builder.dart` | `AcpMethods.boardList`（1 箇所）、`AcpMethods.stackList`（1 箇所） | `WorkbenchKanbanMethods.{boardList, stackList}` へ置換 |
| `lib/src/server/kanban_board_routes.dart` | `ctx.body.requireCardId(...)`（5 箇所: L120, L222, L233, L244, L258） | `WorkbenchCardIdReader.requireCardId(...)` 拡張（`agent_wire` の `requirePrimaryOrFallbackString(primaryKey: 'cardId', fallbackKey: 'taskId')` 呼び出し）へ置換 |
| `lib/src/kanban_cli_runner.dart` | `SharedDaemonLauncher.resolve(..., kanbanMaxSteps: kanbanMaxSteps)`（1 箇所: L50） | `SharedDaemonLauncher.resolve(..., extraDaemonArgs: <String>[if (kanbanMaxSteps != null) ...<String>['--kanban-max-steps', '$kanbanMaxSteps']])` へ置換 |
| `test/bridge_router_and_server_routes_test.dart` | `AcpNotifications.boardEvent`（1 箇所）、`AcpMethods.boardList`（1 箇所） | `WorkbenchKanbanNotifications.boardEvent` および `WorkbenchKanbanMethods.boardList` へ置換（残り 12 テストファイルは変更ゼロ） |

### 5.2 `kanban_wire_constants.dart` の設計と `E3-4` 準拠 1:1 ワイヤ契約同期テスト

1. **新設ファイル `packages/agent_workbench/lib/src/kanban_wire_constants.dart`**（`lib/agent_workbench.dart` からも export）:
   - `abstract final class WorkbenchKanbanMethods`: `KanbanRpcMethods` と完全に同一の定数名・文字列値で `boardList`〜`boardPlanSquash`（14 個）および `stackList`〜`stackSync`（5 個）の全 **19** `static const String` 定数を定義する。
   - `abstract final class WorkbenchKanbanNotifications`: `static const String boardEvent = '_fm_agent_os/board_event';` を定義する。
   - `extension WorkbenchCardIdReader on WireJsonParamsReader`: `String requireCardId({String? message, Object? data}) => requirePrimaryOrFallbackString(primaryKey: 'cardId', fallbackKey: 'taskId', message: message, data: data);` を定義する。
2. **1:1 ワイヤ定数完全一致の自動契約テスト（`E3-4` 違反ゼロ設計）**:
   - `E3-4` は `packages/agent_acp/pubspec.yaml` が `agent_workbench` に依存することも禁止している（`expect(acpPubspec, isNot(contains('agent_workbench:')))`）。
   - したがって `packages/agent_acp/test/kanban_wire_contract_sync_test.dart` を新設し、`package:agent_kanban/agent_kanban.dart` の `KanbanRpcMethods`（全 19 定数マップ）および `KanbanRpcNotifications`（全 1 定数マップ）と、`packages/agent_workbench/lib/src/kanban_wire_constants.dart` ソーステキストから抽出した `static const String <name> = '<value>'` マップが **定数名集合・ワイヤ文字列値ともに 1:1 完全一致（19 + 1 件、過不足ゼロ）** であることを自動アサートする。

---

## 6. アーキテクチャ純粋性自動検査 `E3-1`〜`E3-6` の拡張設計（`REQ-01`, `REQ-08`）

D-2017: アーキテクチャ純粋性自動検査 `E3-1`〜`E3-6` の拡張設計

### 6.1 既存 `E3-1`〜`E3-5`（`packages/agent_acp/test/stage3_architecture_and_purity_test.dart`）の更新仕様

1. **`E3-1`（Ring 0 `agent_kernel`・`agent_domain`・Workspace 構成検査）**:
   - ルート `pubspec.yaml` の `workspace:` に全 **8 パッケージ**（`packages/agent_kanban` 追加）が登録されていることを検証する。
   - `agent_kernel` および `agent_domain` の禁止依存アサートに `agent_kanban:` / `package:agent_kanban/` を追加する。
2. **`E3-2`（`JjDriver` 単一非再入 `AsyncMutex _mutex` 直列化検査）**:
   - `packages/agent_drivers/lib/src/jj/jj_driver.dart` が単一の `AsyncMutex _mutex` と Zone 再入検知（`JJ_DRIVER_LOCK_REENTRY_FORBIDDEN`, `[D-2006]`）を保持していることを継続検証する。
3. **`E3-3`（エンジン層 `stdout` 直接書込ゼロ強制）**:
   - `engineDirs` リスト（現行コア 5 パッケージの `lib`）に **`packages/agent_kanban/lib` を追加** し、Ring 1 カンバンサービス内でも `stdout.` / `print(` による ACP NDJSON ストリーム汚染が **0 件** であることを強制する。
4. **`E3-4`（`agent_workbench` Pure-Wire 独立性＆`KANBAN_READY url=` 契約強制）**:
   - `packages/agent_workbench/pubspec.yaml` の禁止依存リストに **`agent_kanban:`** を追加し、`packages/agent_workbench/{lib,bin}` 全 Dart ファイルの禁止 import リストに **`package:agent_kanban`** を追加する（`KANBAN_READY url=http://127.0.0.1:` 出力検証も維持）。
5. **`E3-5`（テスト用バックドア CLI フラグ・環境変数ゼロ強制）**:
   - 本番正当フラグ `--no-kanban` は許容し、SSRF バイパスやフォールト注入フラグが存在しないことを継続検証する。

### 6.2 新設 `E3-6`（コア 5 パッケージのカンバン完全非依存・誤検知ゼロ検査）の厳密アルゴリズム

`packages/agent_acp/test/stage3_architecture_and_purity_test.dart` に **`E3-6: Core 5 packages have zero Kanban / StackedTask dependencies, symbols, or wire literals`** を新設する。

1. **検査対象コア 5 パッケージ**:
   `const corePackages = ['agent_wire', 'agent_kernel', 'agent_domain', 'agent_drivers', 'agent_runtime'];`
2. **Check 1 — `pubspec.yaml` 依存ゼロ検査（`dependencies` および `dev_dependencies` 双方）**:
   - `corePackages` 全 5 パッケージ（および `agent_workbench`）の `pubspec.yaml` 全文に `RegExp(r'\bagent_kanban\s*:')` が **0 件** であること（コア単体 `dart test` でも `agent_kanban` への逆依存を一切許さない）。
3. **Check 2 — 旧 `lib/src/board/` ディレクトリ完全消滅検査**:
   - `agent_domain`, `agent_drivers`, `agent_runtime` の 3 パッケージすべてで `Directory('packages/$pkg/lib/src/board').existsSync() == false` であること。
4. **Check 3 — `lib/**/*.dart`（コメント除去後）の禁止 import・禁止識別子・禁止ワイヤ文字列ゼロ検査**:
   - 文字列リテラルを保護しつつブロックコメント `/* ... */` と行コメント `// ...` を除去する `stripDartCommentsPreservingStrings(String source)` を適用した上で、以下の正規表現すべてが **0 マッチ** であることをアサートする（コア正当識別子 `SharedBoard*`, `shared_board_*`, `sys_shared_board_*`, `AcpMetaKeys.taskId`, `autonomousTask*`, `StackTrace` 等に対して誤検知 **0 件** を実コードで確認済み）：
     - **禁止 import**: `RegExp(r'''package:agent_kanban\b''')`
     - **禁止ドメイン・ランタイム型／識別子**:
       `RegExp(r'\b(BoardCard\w*|BoardColumn\w*|BoardIntegrationStatus|BoardActorType|BoardStateMachine|BoardTransition\w*|BoardDiscussion\w*|PendingInputPrompt|CardBudget|AoDevCard\w*|MainlineMerge\w*|RebaseUnstartedCardResult|StackedTask\w*|StackedCascade\w*|WorkspaceTaskLedger|BoardCoordinator\w*|BoardEvent\w*|BoardMainline\w*|PlanSquash\w*|PlanStatusMainline\w*|BoardCardStore|FileSystemBoardCardStore|BoardCardMarkdownCodec|BoardCardFrontmatter\w*|JjMainline\w*|JjPlanSquash\w*|TaskDecompositionService|TaskBoundTurnRunner|ChatNotificationBridge|KanbanSystemService|KanbanRpc\w*|KanbanPrompts|kanbanMaxSteps\w*)\b')`
     - **禁止旧 `JjDriver` カンバン固有メソッド名**:
       `RegExp(r'\b(allocateCardWorkspace|reattachCardWorkspace|removeCardWorkspace|allocateTaskWorkspace|removeTaskWorkspace|syncTaskWorkspaceAndCascade|integrateWorkerChangesIntoTask|diffForTask|cardWorkspaceName|cardWorkspaceRoot|taskWorkspaceName|taskWorkspaceRoot)\b')`
     - **禁止ワイヤ／スコープ／ワークスペースプレフィックス文字列リテラルおよび `kanban` 語幹**:
       `RegExp(r'''['"](_fm_agent_os/board_|_fm_agent_os/stack_|sys_board_|sys_dispatch_card|sys_task_stack|svc:kanban|cap_svc_kanban|--kanban-max-steps|ws-card-|ws-task-)''')` および `RegExp(r'kanban', caseSensitive: false)`（コア 5 パッケージのコメント除去後ソースに正当な `kanban` 識別子・リテラルは 0 件）

---

## 7. 既存 175 テストファイルのパッケージ境界整合・移設・分割マップ（`REQ-08`）

D-2018: 既存 175 テストファイルのパッケージ境界整合・移設・分割マップ

### 7.1 全 175 テストファイル＋サポートファイルの実コード実測サマリ

現行リポジトリの全 `packages/*/test/**/*_test.dart` を実走査した総数は **175 ファイル**（内訳: `agent_wire: 6`, `agent_kernel: 26`, `agent_domain: 6`, `agent_drivers: 52`, `agent_runtime: 44`, `agent_acp: 28`, `agent_workbench: 13`；加えて `test/support/*.dart` サポートファイルはいずれもカンバン参照ゼロ）である。パッケージ別の分類集計を以下に示す：

| パッケージ | 現行実測テスト数 | ① `agent_kanban/test/` へ移設 | ② 分割または新境界 API／`as kanban` へ更新 | ③ 無変更で当該パッケージに残留 | 移設・分割後の当該パッケージテスト数 |
| :--- | :---: | :---: | :---: | :---: | :---: |
| `agent_wire` | **6** | 0 | **3**（コア更新＋定数検証 1 本抽出） | **3** | **6** |
| `agent_kernel` | **26** | 0 | **0**（全件カンバン import ゼロ） | **26** | **26＋新規 1** |
| `agent_domain` | **6** | 2 | **2**（コア残留＋カンバン抽出） | **2** | **4** |
| `agent_drivers` | **52** | 3 | **5**（分割 2＋純粋化更新 3） | **44** | **49＋新規 1** |
| `agent_runtime` | **44** | 13 | **10**（分割 5＋純粋化更新 5） | **21** | **31** |
| `agent_kanban`（新設） | **0** | （上記 ① 18 本受入） | （上記 ② から抽出 9 本＋新規統合テスト） | — | **27＋新規 1** |
| `agent_acp` | **28** | 0 | **16**（`WP-3A` 既存 15 適合＋`WP-4A` `E3-1`〜`E3-6` 更新 1） | **12** | **28＋新規 2** |
| `agent_workbench` | **13** | 0 | **1**（`bridge_router_and_server_routes_test.dart` 定数置換） | **12** | **13** |
| **合計** | **175** | **18** | **37** | **120** | **184＋新規 5** |

### 7.2 カテゴリ ①：`packages/agent_kanban/test/` へ丸ごと移設する全 18 ファイル

1. **`agent_domain/test/` から移設（2 ファイル）**:
   - `board_card_and_state_machine_test.dart` → `packages/agent_kanban/test/board_card_and_state_machine_test.dart`
   - `board_card_split_and_state_machine_pipeline_test.dart` → `packages/agent_kanban/test/board_card_split_and_state_machine_pipeline_test.dart`
2. **`agent_drivers/test/` から移設（3 ファイル）**:
   - `board_card_markdown_codec_test.dart` → `packages/agent_kanban/test/board_card_markdown_codec_test.dart`
   - `board_card_schema_sync_test.dart` → `packages/agent_kanban/test/board_card_schema_sync_test.dart`
   - `jj_mainline_merge_ops_test.dart` → `packages/agent_kanban/test/jj_mainline_merge_ops_test.dart`（※先頭の純粋 `JjWorkspaceManager` 2 親 `@` 検証ケースは `agent_drivers/test/jj_workspace_merge_stacked_test.dart` にも保持）
3. **`agent_runtime/test/` から移設（13 ファイル）**:
   - `board_card_dependencies_test.dart`
   - `board_card_force_and_batch_delete_test.dart`
   - `board_mainline_integrator_test.dart`
   - `board_persistence_and_restore_test.dart`
   - `board_step_limit_resume_and_auto_review_test.dart`
   - `board_transition_pipeline_and_approval_audit_test.dart`
   - `board_workspace_auto_archive_test.dart`
   - `ledger_transaction_and_validator_test.dart`
   - `persona_board_syscalls_dependencies_test.dart`
   - `plan_status_mainline_finalizer_and_squash_test.dart`
   - `segregation_of_duties_test.dart`（※純粋 `IsolateWorkerHost [D-907]` `maxUncachedPromptTokens` ケースはコア既存ワーカーテストへ統合保持）
   - `two_tier_quota_and_uncached_tokens_test.dart`（※Check 3 `sys_ask_persona` 相談ミニバケット隔離ケースはコア `persona_consult_syscall_test.dart` にも保持）
   - `persona_syscalls_and_event_bus_test.dart`（※Check 1 `sys_ask_persona` ケースをコアに残し、Check 2〜4 `sys_dispatch_card` / `BoardEventBus` を `agent_kanban/test/` へ移設）

### 7.3 カテゴリ ②：分割または新境界 API／`as kanban`／`cfg.copyWith`／Pure-Wire 定数へ適合更新する全 37 ファイル

| パッケージ | 対象テストファイル | 処置（コア／クライアント更新内容 vs `agent_kanban/test/` 抽出部分） |
| :--- | :--- | :--- |
| `agent_wire` | `acp_protocol_constants_test.dart` | コア残留 `_fm_agent_os/*` メソッド数（`32`）・通知数（`9`）の検証へ更新；カンバン 19 メソッド＋1 通知の検証を `agent_kanban/test/kanban_rpc_constants_test.dart` へ抽出 |
| `agent_wire` | `wire_json_params_reader_test.dart` | `requireCardId` テストを汎用 `requirePrimaryOrFallbackString(primaryKey: 'cardId', fallbackKey: 'taskId')` の検証へ更新 |
| `agent_wire` | `workspace_mode_resolver_test.dart` | `SharedDaemonLauncher.resolve` の `kanbanMaxSteps: 250` を `extraDaemonArgs: ['--kanban-max-steps', '250']` 検証へ更新 |
| `agent_domain` | `domain_contracts_test.dart` | `ExecutionRoots`, `SkillMaturityEvaluator`, `SessionKey`, `PersonaManifest` をコアに残留；`StackedTaskRegistry`, `StackedTaskNode`, `BoardCard` グループを `agent_kanban/test/stacked_task_and_card_contracts_test.dart` へ抽出 |
| `agent_domain` | `renewal_domain_models_test.dart` | `SharedBoardDocument`, `PersonaManifest.icon`, `ChatTimelineEntry` をコアに残留；`[D-1401] BoardColumnKind & BoardCard` グループを `agent_kanban/test/board_column_and_priority_test.dart` へ抽出 |
| `agent_drivers` | `board_card_store_test.dart` | `BoardCardMarkdownCodec & BoardCardStore` / `[D-1506]` グループを `agent_kanban/test/board_card_store_test.dart` へ抽出；コア側は `llm_uncached_and_named_workspace_test.dart` に改名し `allocateNamedWorkspace`, `SysExecClassifier`, `LlmRouter uncachedPromptTokens` を保持 |
| `agent_drivers` | `renewal_stores_and_browser_test.dart` | `SharedBoardStore`, `PersonaProfileWriter`, `ChatTimelineStore`, `WorkspaceDirectoryBrowser` をコアに残留；`BoardCardStore backward compat` グループを上記 `agent_kanban/test/board_card_store_test.dart` へ統合 |
| `agent_drivers` | `growth_revert_and_promote_driver_test.dart` | コアに残留：`GrowthRevertDriver` の前提セットアップで使っていた `BoardCardStore` / `allocateCardWorkspace` を生ファイル書込（`board/cards/card_01/card.md`）＋ `allocateNamedWorkspace(workspaceName: 'ws-ext-01', ...)` に置換しカンバン import ゼロ化 |
| `agent_drivers` | `jj_workspace_merge_stacked_test.dart` | コアに残留：`StackedTaskNode` / `allocateTaskWorkspace` / `syncTaskWorkspaceAndCascade` を `[D-2004]`〜`[D-2006]` の `JjWorkspaceTarget` / `allocateNamedWorkspace` / `syncWorkspaceAndCascade` / `integrateChangesIntoWorkspaceAndCascade` / `runAtomicOps` 検証へ更新 |
| `agent_drivers` | `jj_lock_registry_and_workspace_naming_test.dart` | コアに残留：`JjWorkspaceOps.cardWorkspaceName('card-42')` アサート 1 箇所を `agent_kanban/test/board_card_store_test.dart`（`KanbanWorkspacePaths.cardWorkspaceName` 検証）へ移し、コア側は汎用ワークスペース命名・`JjRepositoryLockRegistry` 検証のみ保持 |
| `agent_runtime` | `kanban_ledger_shared_board_and_growth_status_test.dart` | コア側は `shared_board_and_growth_status_test.dart` に改名し `[D-1404] SharedBoardCoordinator` と `[D-1405]/[D-1410] GrowthStatus` を残留；`[D-1402] WorkspaceTaskLedger`, `[D-1403] Bot Board Syscalls`, `[D-1406] ChatNotificationBridge` を `agent_kanban/test/kanban_ledger_and_chat_bridge_test.dart` へ抽出 |
| `agent_runtime` | `group_chat_decomposition_and_rebind_test.dart` | コア側は `group_chat_and_rebind_test.dart` に改名し SharedBoard ACL・汎用 `PersonaUsageGuard`・`GroupChatOrchestrator` `[PASS]` ゲート・`SessionLifecyclePolicy(preserveOnWorkspaceSwitch: true)` による動的 Rebind を残留；`TaskDecompositionService & batchCreateCards` を `agent_kanban/test/task_decomposition_and_kanban_rebind_test.dart` へ抽出 |
| `agent_runtime` | `signals_and_supervisor_test.dart` | `Signals (SIGSTOP/SIGCONT/SIGKILL)` と `Supervisor Automatic Recovery` をコアに残留；`StackedTaskManager & sys_task_stack 7 Actions` を `agent_kanban/test/stacked_task_manager_actions_test.dart` へ抽出 |
| `agent_runtime` | `reasoning_effort_runtime_integration_test.dart` | `[D-1007]`, `[D-1008]` をコアに残留；`[D-1009] StackedTaskManager, BoardCoordinator, sys_dispatch_card` を `agent_kanban/test/kanban_reasoning_effort_test.dart` へ抽出 |
| `agent_runtime` | `image_turn_lifecycle_and_guards_test.dart` | `ActorSessionManager` / `LeadAgent` 画像ライフサイクルをコアに残留；`TaskBoundTurnRunner` 画像伝播ケース 1 件を `agent_kanban/test/task_bound_turn_runner_test.dart` へ抽出 |
| `agent_runtime` | `agent_prompts_test.dart` | コア `AgentPrompts`（`extraStage3ToolBullets`, `customIntegrationStep`）の検証へ更新し、`KanbanPrompts` 5 メソッド検証を `agent_kanban/test/kanban_prompts_test.dart` へ抽出 |
| `agent_runtime` | `derive_child_session_and_primitives_test.dart` | `DerivedSessionKind.cardExecution` → `DerivedSessionKind.autonomousTaskExecution`（および 4 分岐サービス寄与継承規則）へ更新し `BoardCoordinator` 参照を除去 |
| `agent_runtime` | `kernel_bootstrap_and_model_policy_test.dart` | `KernelBootstrapConfig.copyWith` 検証を新拡張フィールド（`extraServiceCapabilities`, `extensionCatalogEntries`, `runtimeSyscallBuilders` 等）へ更新 |
| `agent_runtime` | `runtime_execution_splits_test.dart` | `LeadingPassStreamGate` テストの `passGateOpeningTools` 引数に `{'sys_shared_board_write', 'sys_custom_mutate'}` を渡す純粋検証へ更新 |
| `agent_runtime` | `syscall_catalog_and_access_guard_test.dart` | コア 43 エントリ（＋動的 2 種＝コア 45 種）と `requiredScope: 'svc:shared_board'` / モック `'svc:test_ext'` の `filterSchemasForPcb` 検証へ更新 |
| `agent_acp` | `acp_rpc_params_test.dart` | `optionalCardBudget` / `requireCardId` の import 先を `package:agent_kanban/agent_kanban.dart as kanban`（`KanbanRpcParams`）へ更新 |
| `agent_acp` | `acp_rpc_router_and_syscall_catalog_test.dart` | `AcpMethods.board*`/`stack*` を `kanban.KanbanRpcMethods.*` へ置換し、コア `kAcpSyscallCatalog`（45 種）＋サービス `extraSyscallDescriptors`（6 種）動的合成検証へ更新 |
| `agent_acp` | `acp_board_mainline_integration_rpc_test.dart` | `as kanban` import 追加、および `server.boardRegistry` 参照を `server.findService<kanban.KanbanSystemService>()!.boardRegistry` へ更新 |
| `agent_acp` | `acp_kanban_improvement_rpc_test.dart` | `as kanban` import 追加、および `server.boardRegistry` 参照を `findService<kanban.KanbanSystemService>()!.boardRegistry` へ更新 |
| `agent_acp` | `acp_renewal_rpc_test.dart` | `as kanban` import 追加、`server.boardRegistry` → `findService<kanban.KanbanSystemService>()!.boardRegistry`、および `AcpEventMapper` テストへの `extraSyscallDescriptors` 注入 |
| `agent_acp` | `cli_kanban_mainline_commands_test.dart` | `as kanban` import 追加、および `server.boardRegistry` 参照を `findService<kanban.KanbanSystemService>()!.boardRegistry` へ更新 |
| `agent_acp` | `acp_workbench_rpc_test.dart` | `as kanban` import 追加、`server.boardRegistry` → `findService<kanban.KanbanSystemService>()!.boardRegistry`、および `bootstrapFactory` 内 5 箇所の手動 `KernelBootstrapConfig(...)`（`cfg.stackedTaskManager`/`cfg.boardCoordinator` 指定含む）を `cfg.copyWith(...)` へ更新して `KanbanSystemService` 寄与を保持 |
| `agent_acp` | `acp_reasoning_effort_and_cli_test.dart` | `as kanban` import 追加、および `bootstrapFactory` の手動 `KernelBootstrapConfig(..., stackedTaskManager: cfg.stackedTaskManager, boardCoordinator: cfg.boardCoordinator)` を `cfg.copyWith(...)` へ更新 |
| `agent_acp` | `acp_stage3_team_and_cli_test.dart` | `bootstrapFactory` 内 3 箇所の手動 `KernelBootstrapConfig(...)` を `cfg.copyWith(...)` へ更新し、Stage 3 セッションへの `'svc:kanban'` / `sys_task_stack` / カスケード同期寄与を保持 |
| `agent_acp` | `acp_profiles_skills_and_actor_server_test.dart` | `bootstrapFactory` の手動 `KernelBootstrapConfig(...)` を `cfg.copyWith(...)` へ更新し、Bot Mode `stack_create` / `'svc:kanban'` 寄与を保持 |
| `agent_acp` | `acp_server_test.dart`, `acp_heartbeat_and_exec_policy_test.dart`, `acp_model_catalog_integration_test.dart`, `acp_subprocess_approval_integration_test.dart`, `multiprocess_stdout_purity_test.dart`（計 5 本） | `bootstrapFactory` 内の手動 `KernelBootstrapConfig(...)` 再構築をすべて `cfg.copyWith(...)` へ統一し、`AcpBootstrapWiring` が注入した `SystemService` 寄与フィールド一式（`extraServiceCapabilities`, `extensionCatalogEntries`, `runtimeSyscallBuilders`, VFS ACL 等）の脱落を防止（`WP-3A` 適合対象は上記と合わせ計 **15 本**） |
| `agent_acp` | `stage3_architecture_and_purity_test.dart` | `WP-4A` にて `E3-1`〜`E3-5` の 8 パッケージ更新・新設 `E3-6`・AOT 単体 `--no-kanban` 検証を追加（`[D-2017]`, `[D-2019]`） |
| `agent_workbench` | `bridge_router_and_server_routes_test.dart` | `AcpNotifications.boardEvent` / `AcpMethods.boardList` の 2 箇所を `WorkbenchKanbanNotifications.boardEvent` / `WorkbenchKanbanMethods.boardList` へ置換 |

### 7.4 カテゴリ ③：そのまま残留するテスト（120 本）と新規追加テスト（5 本）

- **そのまま残留（計 120 本）**: `agent_wire/test/` 3 本、`agent_kernel/test/` 全 26 本、`agent_domain/test/` 2 本、`agent_drivers/test/` 44 本（`ao_dev_kanban_skill_audit_test.dart` を含む全件カンバン import ゼロ）、`agent_runtime/test/` 21 本、`agent_acp/test/` 12 本、`agent_workbench/test/` 12 本。
- **新規追加する検証テスト（計 5 本）**:
  1. `agent_kernel/test/resource_scope_capability_isolation_test.dart`（`[D-2002]` `'svc:*'` 横昇格拒否・`nonServiceRights` 縮小派生・`chat:group` CSpace 正常化）
  2. `agent_drivers/test/jj_transaction_session_op_restore_test.dart`（`[D-2006]` `runAtomicOps` 失敗時 `op restore` 自動ロールバック＆Zone 再入 `JJ_DRIVER_LOCK_REENTRY_FORBIDDEN` 即時検知）
  3. `agent_kanban/test/kanban_system_service_lifecycle_test.dart`（`[D-2013]`, `[D-2014]` `'svc:kanban'` 付与境界・`recordSupervisedSkillOutcome` 遅延学習・`PersonaUsageGuard`・`dispose()`）
  4. `agent_acp/test/no_kanban_mount_and_mock_service_test.dart`（`[D-2010]`, `[D-2011]`, `[D-2015]` `--no-kanban` 時の `-32601` / `TASK_SERVICE_NOT_MOUNTED`・モック第 2 `SystemService` コア無改変マウント・逆順 `dispose()`）
  5. `agent_acp/test/kanban_wire_contract_sync_test.dart`（`[D-2016]` `agent_kanban` ⇔ `agent_workbench` 19+1 ワイヤ定数 1:1 一致）

---

## 8. `mise.toml` 8 パッケージ対応・単体 Windows AOT 3 `.exe` ビルド＆クリーン `PATH` 検証（`REQ-09`）

D-2019: `mise.toml` 8 パッケージ対応・単体 Windows AOT 3 `.exe` ビルド＆クリーン `PATH` 検証

### 8.1 `mise.toml` 各タスクの厳密更新仕様（実コード `mise.toml` 完全突合）

実在 `mise.toml` の出力先（`build/*.exe`）およびタスク依存構成を以下のとおり 8 パッケージ構成へ更新する。特に **`[tasks."build:kanban"]` は Pure-Wire `build/acp_kanban_app.exe` 用であるため、`sources` に `packages/agent_kanban` を絶対に含めず `agent_wire` + `agent_workbench` のみを維持する**：

| `mise.toml` タスク | 実コード準拠の更新内容 |
| :--- | :--- |
| `[tasks."pub:get"]` | `description = "Resolve dependencies across the 8-package Dart workspace"`、`sources = ["pubspec.yaml", "packages/*/pubspec.yaml"]`、`run = "dart pub get"` |
| `[tasks.analyze]` | `description = "Run dart analyze across all 8 workspace packages"`、`depends = ["pub:get"]`、**`run = "dart analyze"`**（全 8 パッケージでエラー・警告 0 件） |
| `[tasks."build:daemon"]` | `sources` に `"packages/agent_kanban/**/*.dart"` を追加、`outputs = ["build/agent_os_daemon.exe"]`、`run = "dart compile exe packages/agent_acp/bin/agent_os_daemon.dart -o build/agent_os_daemon.exe"` |
| `[tasks."build:cli"]` | `sources` に `"packages/agent_kanban/**/*.dart"` を追加、`outputs = ["build/acp_cli_client.exe"]`、`run = "dart compile exe packages/agent_acp/bin/acp_cli_client.dart -o build/acp_cli_client.exe"` |
| `[tasks."build:kanban"]` | **変更なし**（`depends = ["build:prep", "pub:get", "web:embed"]`、`sources` は `"packages/agent_wire/**/*.dart"`, `"packages/agent_workbench/**/*.dart"`, `"packages/agent_workbench/web/**/*"`, `"pubspec.yaml"`, `"pubspec.lock"` のみ維持）→ `outputs = ["build/acp_kanban_app.exe"]` |
| `[tasks.build]` | 変更なし（`depends = ["build:daemon", "build:cli", "build:kanban"]` → `build/` 配下に 3 AOT `.exe` 生成） |
| `[tasks.test]` | `description = "Run automated tests across all 8 workspace packages"`、`run = "dart test packages/agent_wire/test packages/agent_kernel/test packages/agent_domain/test packages/agent_drivers/test packages/agent_runtime/test packages/agent_kanban/test packages/agent_acp/test packages/agent_workbench/test"` |
| `[tasks.check]` | **`depends = ["analyze", "web:check", "test"]`**（`web:check` を維持したまま全 8 パッケージ一括検証） |

### 8.2 SDK 除外クリーン `PATH` 単体動作＆NDJSON 純粋性検証仕様

`packages/agent_acp/test/stage3_architecture_and_purity_test.dart` 内の AOT スタンドアロン検証を拡張し、Dart SDK / `mise` を除外した最小 Windows システム環境（`C:\Windows\System32;C:\Windows;C:\Windows\System32\Wbem` ＋ `jj.exe` 配置ディレクトリのみ、`where.exe dart != 0` かつ `where.exe mise != 0`）で以下を実測証明する：

1. `build\agent_os_daemon.exe --help`（`--no-kanban` 記載を含む）、`build\acp_cli_client.exe --help`（`--no-kanban` 記載を含む）、`build\acp_kanban_app.exe --help` がそれぞれ終了コード `0` で応答する。
2. `build\agent_os_daemon.exe`（デフォルト起動）に対し `initialize` → `_fm_agent_os/board_list` が正常 JSON-RPC 応答を返し、かつ `build\agent_os_daemon.exe --no-kanban` 起動に対し `initialize` は成功しつつ `_fm_agent_os/board_list` および `_fm_agent_os/stack_list` が `-32601 Method not found` で Fail-Closed 応答する。
3. `build\acp_kanban_app.exe --port 0 --no-open-browser` がクリーン `PATH` 下で隣接 `build\agent_os_daemon.exe` を自動解決・起動し、標準出力に **`KANBAN_READY url=http://127.0.0.1:<port>/`** を出力して REST エンドポイント **`GET /api/state`**（CSRF／ループバック保護準拠）取得まで完走する。
4. 並列 `WorkspaceWorker` ＋ `stdio` MCP ツール実行中のデーモン `stdout` 全行が 100% 有効な JSON-RPC NDJSON（`jsonDecode` 成功・非 JSON 混入 0 バイト）である。

---

## 9. 現行ドキュメント（`docs/`）と `ao-dev-kanban` スキル互換の As-Built 同期仕様（`REQ-06`, `REQ-10`）

D-2020: 現行ドキュメント（`docs/`）と `ao-dev-kanban` スキル互換の As-Built 同期仕様

### 9.1 現行仕様書 4 文書（`docs/*.md`）の更新対象節リスト

実装完了・検証通過後（リリース／As-Built 同期作業時）、以下の現行仕様書 4 文書を 8 パッケージ構成の実態と 100% 一致するよう更新する：

1. **`docs/architect.md`**:
   - **§1（レイヤ構成・依存関係図）**: 7 パッケージ図を **8 パッケージ単方向 DAG**（コア 5 パッケージ ＋ Ring 1 `packages/agent_kanban` ＋ Composition Root `packages/agent_acp` ＋ Pure-Wire `packages/agent_workbench`）に更新し、コア層からのカンバン完全分離（`E3-6`）と Ring 1 `SystemService` プラグイン境界を明記する。
   - **§2（Ring 0 Capability & Syscall 一覧）**: `CapabilityEntry.resourceScope` による `'svc:*'` 非アンビエント分離規則（`chat:group` の `writeCow` 撤去と `'svc:shared_board'` / `'svc:kanban'` 個別付与）、コア **45** 種 syscall と Ring 1 `agent_kanban` 寄与 **6** 種 syscall（`requiredScope: 'svc:kanban'`）の区分を明記する。
   - **§3 / §4（VCS & 永続データ構造）**: 純粋 `JjDriver`（汎用名前付きワークスペース・`runAtomicOps` `op restore`）と `agent_kanban` 側の本流統合／Plan Squash 責務分離、および `card.md` 全 43 フロントマター項目／`.json` フォーマット不変維持を明記する。
2. **`docs/ref_kernel.md`**:
   - **§1（デーモン CLI オプション）**: `agent_os_daemon --no-kanban`（および既存の `--kanban-max-steps` 維持）を追記する。
   - **§3〜§5（拡張 JSON-RPC `_fm_agent_os/*` 一覧）**: コア常設 RPC（32 メソッド＋9 通知）と Ring 1 `KanbanSystemService` マウント時のみ有効なカンバン／積層タスク RPC（`board_*` 14 種＋`stack_*` 5 種＋`board_event` 通知）を明確に区分し、`--no-kanban` 時の `-32601 Method not found` および `_meta["fm_agent_os/taskId"]` / `params["taskId"]` 指定時の `-32602 (EINVAL: TASK_SERVICE_NOT_MOUNTED)` 仕様を記載する。
3. **`docs/ref_cli.md`**:
   - **§1.3 / §2.1（起動オプション・オフライン検査）**: `acp_cli_client --no-kanban` および `acp_cli_client context inspect --no-kanban` を追記する。
   - **§3.3 / §3.5（`/kanban`・`/stack`・`/diff` スラッシュコマンド）**: Ring 1 `agent_kanban` サービス連携であること、および `--no-kanban` 接続時のエラー表示／`/diff <rev>` 自動フォールバック挙動（`/board`, `/personas`, `/skills` 等のコアコマンドは無影響で稼働すること）を追記する。
4. **`docs/ref_app.md`**:
   - **§4（パッケージ境界とワイヤ契約）**: `packages/agent_workbench`（`build/acp_kanban_app.exe`）が `agent_kanban` を含むエンジンパッケージに一切依存しない Pure-Wire クライアント（`agent_wire` のみ依存、`E3-4`＋`kanban_wire_constants.dart` 1:1 契約同期テストで保証）であることを明記する。

### 9.2 `misc/skills/ao-dev-kanban/SKILL.md` の無変更互換保証（`REQ-06`）

- 実コード `misc/skills/ao-dev-kanban/SKILL.md` のフロントマターは `required_capabilities: [read, vcsRead]` であり、本文が案内するツール名（`sys_board_list`, `sys_dispatch_card`, `sys_board_transition`, `sys_board_update`）・カード状態名・`<!-- fm-section:... -->` 構造・`Plan: <dir> | Kind: <kind>` ヘッダ形式はいずれも本リファクタリングで 1 文字も変更されない。
- `[D-2002]` §2.2 のとおり、`SkillDirectoryLoader` / スキル発動条件の権限照合には `cspace.nonServiceRights`（`resourceScope == null` の通常権利集合）が用いられるため、`[read, vcsRead]` の照合は従来どおり 100% 一致し、`packages/agent_drivers/test/ao_dev_kanban_skill_audit_test.dart` は **ファイル無変更のまま合格** する。
