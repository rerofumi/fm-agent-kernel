# カンバン `ready` ディスパッチ・`sys_board_get`・チャット新規セッション実装境界チートシート

- **確認日**: `2026-12-18`
- **対象版**: 製品ツリー `commitId=46e5463d1796a1fda9cc03f24f7d11e8707fec0b`（`changeId=zkkoomlsvuvt`、親 `qouuolvstokt` / `014ad56b3e189e6cc7e544cce337716380c3dc45` と同一）＋計画 `docs/plan_20261218_kanban_bugfix_and_chat_session/`
- **対象環境**: Windows 11 / Dart SDK `3.14.1` / `jj 0.47.1+` / 8 パッケージ Pub Workspaces
- **実コード根拠**:
  - `packages/agent_kanban/lib/src/domain/board_state_machine.dart`（自己遷移拒否・許可遷移表）
  - `packages/agent_kanban/lib/src/ledger/board_transition_pipeline.dart`（`AutoDispatchTransitionSubscriber` 発火条件）
  - `packages/agent_kanban/lib/src/ledger/board_coordinator.dart` / `runner/board_event_bus_runner.dart` / `ledger/card_crud_service.dart` / `ledger/board_restore_reconciler.dart`
  - `packages/agent_kanban/lib/src/rpc/{board_workflow_rpc_handlers.dart,board_rpc_handlers.dart}` / `wire/kanban_rpc_constants.dart`
  - `packages/agent_kanban/lib/src/syscalls/{board_syscall_descriptors.dart,persona_board_syscalls.dart}` / `kanban_system_service.dart`
  - `packages/agent_kernel/lib/src/{io_payload_capper.dart,syscall_gate.dart}`
  - `packages/agent_wire/lib/src/acp_protocol_constants.dart`
  - `packages/agent_drivers/lib/src/session/{chat_timeline_store.dart,session_snapshot_store.dart}`
  - `packages/agent_runtime/lib/src/actor_session_manager.dart` / `chat/group_chat_orchestrator.dart`
  - `packages/agent_acp/lib/src/server/{chat_rpc_handlers.dart,acp_bootstrap_wiring.dart,acp_host_interfaces.dart}`
  - `packages/agent_workbench/lib/src/**` および `packages/agent_workbench/web/**`

## 1. カンバン開始経路の実測境界

- `BoardStateMachine._guardCardPresenceAndSelfTransition` は `card.state == toState` を `ECONFLICT: INVALID_BOARD_TRANSITION` で拒否する。許可遷移表では `paused -> inProgress`、`backlog/blocked/failed -> ready` は許可済み。
- `AutoDispatchTransitionSubscriber` は `toState == ready`、`wasRework && toState == inProgress`、`fromState == paused && toState == inProgress` で `enqueueAutoDispatch` を呼ぶ。`ready -> ready` は状態機械で拒否されるため、`ready` カードの再着火には別操作（計画の `board_dispatch`）が必要。
- `BoardEventBusRunner` は `_activeCardIds` / `_activeReviewCardIds` と private `_queuedCardEvents` を持つ。`isCardActive` / `isCardReviewActive` は既存公開、キュー済み判定は未公開のため `isCardQueued` を追加する。
- `CardCrudService.createTaskOrCard` の順序は `validateDependencyGraph` → `effectiveState` 決定 → 未充足依存チェック（`UNMET_CARD_DEPENDENCIES`）→ workspace 確保 → 保存。Bot モードの `MISSING_ASSIGNEE_PERSONA` ガードは既存の依存チェックの後、workspace 確保前に置く（既存テスト `board_card_dependencies_test.dart` / `acp_board_mainline_integration_rpc_test.dart` を維持）。
- `BoardRestoreReconciler` は `in_progress` を `paused` に降格し、破損カードに `diagnosticReason` `CORRUPTED_CARD_FILE` を付ける。`ready` 再投入は `BoardCoordinator.restoreAndReconcile` 側で行い、`ActorSessionManager` 接続時のみ、`ready`＋担当（Bot）＋依存充足＋非コンフリクト＋非破損＋非 active/queued を対象にする。

## 2. `sys_board_get` 実装の落とし穴

- `sys_board_list` の実返却サマリは 21 項目（`cardId`〜`workspaceArchived`）。`sys_board_get` はこれと同一のトップレベル項目＋`description` / `acceptanceCriteria` / `discussionLog` / `discussionTotalCount` / `discussionTruncated` / `pendingInput` / `originChatContextId` / `originPersonaId` をトップレベルに返す。
- `IoPayloadCapper.capStructuredPayload` は **トップレベル** の `textFields` のみを検査する。本文系を `card: {...}` にネストすると `cappedTextFields` が効かないため、必ずトップレベルに置く。
- `SyscallGate` は Stage 7 で `applyIoCap && cappedTextFields` を cap し、Stage 8 で `redactor.redactJson` を全成功 payload に適用する。ハンドラ内でも `coordinator.store.redactor` でマスクする。
- `KanbanSystemService.buildCatalogEntries` は `CapRight.read` / `allowedInGroupChat: true` / `opensPassGateOnMutation: false` で登録する。`_withKanbanScope` は `sys_board_list` のみ `read` にしていたため、`sys_board_get` も `read` 集合に追加する必要がある。`kanban_system_service_lifecycle_test.dart` は 6 件固定のため 7 件・read 集合更新が必要。
- `personaBoardSyscallNames` は 6 → 7、`buildExtendedBoardToolSchemas` は 3 → 4（合計 7）、`syscallDisplayDescriptors` は 6 → 7、`no_kanban_mount_and_mock_service_test.dart` の 6 件リストも 7 件へ更新する。

## 3. チャット新規セッション実装の実測境界

- 履歴: `ChatTimelineStore` (`<stateRoot>/.agent_os/chat_timelines/<encodedStreamId>.jsonl`) に `clearStream(streamContextId)` が実在。ストリームは Bot 1on1 `chat:direct:<persona>`、グループ `chat:group`、Mode A `chat:direct:mode_a`。
- セッション: `SessionKey(personaId, contextId)`。`SessionSnapshotStore` に `deleteBySessionKey` が実在し、`index.json` に `bySessionId` / `byCanonicalKey` / `entries` を持つ。グループ全ペルソナ削除には `deleteByContextId` 等の追加ヘルパが必要。Mode A 主セッションは `session:<id>` で、明示 context なし `session/new` は新規セッションを作成する。
- `ActorSessionManager` は `_activeById` / `_activeByCanonicalKey` / `getActiveById` / `isPromptActive` / `activeChildCount` / `jobScheduler.onSessionEndedOrEvicted` / `bootstrap.dispose` を持つ。実行中は変更前に `ECONFLICT: CHAT_PROMPT_ACTIVE` を返す必要がある。
- `GroupChatOrchestrator.isDiscussionActive(home)` がグループ実行中の判定。true なら `ECONFLICT: GROUP_CHAT_ALREADY_ACTIVE` で副作用ゼロ。
- `AcpServerHost.removeSessionEntry(sessionId)` は `_sessions` から除去し `eventSubscription.cancel()` のみ行う（managed session の dispose はしない）。破棄した sessionId すべてに対して呼ぶ。
- `BridgeActorSessionPool` は `_sessionsByActorKey['personaId::contextId']` と `_actorBySessionId` を保持。リセット成功後に該当マッピングを削除しないと次回送信が旧 sessionId を再利用する。`reopenPrimarySessionAfterModeSwitch` が Mode A の `session/new` 再オープンの参考実装。`_openingActorSessions` の進行中 open がある場合の再登録に注意。
- Mode A は `BridgeRunQueue.hasActiveRun` / `queuedRunCount` を事前確認し、実行中／キュー済みなら `CHAT_PROMPT_ACTIVE`。`BridgeTransportState.sessionId`・configOptions・`_actorBySessionId` を新主セッションへ差し替える。

## 4. 契約・テスト・実行ポリシーの更新点

- ACP RPC ルート: 56 → 58（`board_dispatch`, `chat_new_session`）。`acp_rpc_router_and_syscall_catalog_test.dart` の expected set とテスト名を更新。
- Workbench HTTP ルート: 50 → 52（既存 GET 10 + POST 40 に `POST /api/board/dispatch` と `POST /api/chat/new_session` の 2 本を追加し、GET 10 + POST 42）。`bridge_router_and_server_routes_test.dart` の全ルート集合、`kanban_workbench_server_test.dart` の CSRF POST 配列を更新する。実装時は `KanbanServer.buildDefaultApiRouter().registeredRoutes` の実測で最終確認する。
- ワイヤ契約同期: `KanbanRpcMethods` / `WorkbenchKanbanMethods` は 19 methods + 1 notification → 20 + 1（`boardDispatch` 追加）。`kanban_wire_contract_sync_test.dart` の `_expectedMethods` と件数を更新。
- Web UI は `web/` 10 ファイル固定（`embed_web_assets.dart` の `expectedWebJsFiles` 8 本）。`https?://` 0 件、`innerHTML` / インライン `on*=` 0 件を維持。`kanban_ui_assets.dart` は生成物なので手編集せず、`dart run packages/agent_workbench/tool/embed_web_assets.dart`（要承認）→ `--check` / `mise run web:check` で一致確認する。
- Ring 3 自動実行可: `dart analyze` / `dart test` / `dart format --output=none` のみ。`dart run`・`mise run web:check`・`mise run build` は Ring 2 承認付き `sys_exec`。

## 5. 未確認事項・再確認トリガー

- 実装時に `buildDefaultApiRouter()` の実ルート数、`AcpRpcRouter` 登録数、syscall 定義数・スキーマ数・表示記述子数を実測し、テストと計画の数値を一致させること（上記ルート数 52 の可能性を含む）。
- `IoPayloadCapper` の実 cap 動作（`description` / `acceptanceCriteria` / `discussionLog`）は WP-1B の SyscallGate 経由 E1 テストで実測確認する。
- 実ブラウザでの目視 UI 確認は E2 で実施し、不能時は `EX` 記録とする。
