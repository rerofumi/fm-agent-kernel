# 42_spec_acp_and_workbench_server.md — 詳細設計：`agent_acp` / `agent_workbench`（ACP RPC・Pure-Wire ブリッジ・ローカル HTTP/WS サーバー）

- **親仕様書**: [40_specification.md](./40_specification.md)
- **達成条件の正本**: [30_requirement.md](./30_requirement.md)（`REQ-01` 〜 `REQ-10`、技術境界 `A-02`, `A-05`, `A-06`）
- **下位ランタイム設計**: [42_spec_domain_drivers_and_runtime.md](./42_spec_domain_drivers_and_runtime.md)（`[D-1401]` 〜 `[D-1410]`）
- **本書で定義する設計 ID**: `[D-1411]` 〜 `[D-1417]`

---

## 1. `agent_acp` サーバー拡張：新設・拡張 `_fm_agent_os/*` JSON-RPC 2.0 ＆ 通知スキーマ（`[D-1411]` 〜 `[D-1415]`）

ACP v1 の Extensibility 規約（`acp_server_test.dart` の `allowedUpdateKeys` 検査）を 100% 遵守するため、すべての拡張 RPC・通知は `_fm_agent_os/` プレフィックスを持ち、`session/update` 通知の `params.update` 直下には独自キーを一切追加せず `update._meta['fm_agent_os/actor']` 等に格納する。エラー送出は `throwSyscallRpcError`（`EINVAL` / 指定 `ENOENT` → `-32602 invalidParams`、`ECONFLICT` / `EPERM` / `EEXIST` / `EIO` → `-32000 serverError`、`data` に `{code, reason, message, details}` 格納、`SecretRedactor` 適用）で統一する。

D-1411: ACP ワークスペース動的切替・ローカルディレクトリ一覧ブラウズ RPC（`_fm_agent_os/workspace_switch`, `workspace_browse`, `workspace_event`）
- **対応 REQ**: `REQ-01`, `REQ-02`, `REQ-10`（技術境界 `A-02`、合意 `U-05`）
- **対象ファイル**:
  - `packages/agent_acp/lib/src/acp_server.dart`
  - `packages/agent_acp/lib/src/server/acp_rpc_params.dart`
  - `packages/agent_acp/lib/src/server/workspace_rpc_handlers.dart`（新設）
- **可変アクティブスコープ保持**:
  - `AcpServer` に `String? _activeAgentHomeDir`（初期値: `config.defaultAgentHomeDir`）および `String? _activeWorkspaceCwd` を持たせ、`resolveOptionalAgentHomeDir` は明示 `params['agentHomeDir']` > セッションバインド値 > `_activeAgentHomeDir` > `config.defaultAgentHomeDir` の順で解決する。
- **JSON-RPC メソッド仕様**:
  1. **`_fm_agent_os/workspace_browse`**（ローカルディレクトリ一覧ブラウズ補助、`[D-1409]`）:
     - Request `params`: `{ "path": "<optional abs path or '__roots__'>" }`
     - Response `result`:
       ```json
       {
         "currentPath": "C:\\Users\\user\\develop",
         "parentPath": "C:\\Users\\user",
         "isJjRepo": false,
         "entries": [
           {
             "name": "project_b",
             "path": "C:\\Users\\user\\develop\\project_b",
             "isJjRepo": true,
             "isGitRepo": true,
             "hasBotSoul": false
           }
         ]
       }
       ```
     - 異常系: 未存在パスは `ENOENT: DIRECTORY_NOT_FOUND`（`-32602`）、通常ファイルは `EINVAL: NOT_A_DIRECTORY`（`-32602`）。
  2. **`_fm_agent_os/workspace_switch`**（プロジェクト `cwd` および `botHome` の無再起動動的切替、`[D-1409]`）:
     - Request `params`:
       - `cwd`: `String?`（新しい作業対象プロジェクトパス。省略時は現在の `_activeWorkspaceCwd` または新 `agentHomeDir`）
       - `agentHomeDir`: `String?`（Bot ホームの動的アタッチまたは切替パス。省略時は現在の `_activeAgentHomeDir` を維持。明示空文字または `detachBotHome: true` は稼働中 Bot ジョブが無い場合のみ Mode A へ切替）
       - `initJjIfMissing`: `bool`（既定 `false`。`true` かつ対象ディレクトリが存在して `.jj` が無い場合、`jj --no-pager git init --colocate` を実行してから検証する）
       - `cancelActiveChat`: `bool`（既定 `true`。進行中のチャットターンがあれば安全にキャンセルしてから再バインドする）
     - 処理手順（Zero-Side-Effect 保証）:
       1. 対象 `cwd`（および指定時 `agentHomeDir`）のディレクトリ実在と `.jj` リポジトリ実体（`JjRepositoryIdentity.tryResolve`）を **状態変更前にすべて検証** する。失敗時は `ENOENT: WORKSPACE_NOT_FOUND` / `EINVAL: NOT_A_JJ_REPO` を投げ、旧 `_activeWorkspaceCwd` / `_activeAgentHomeDir` および既存セッションを 100% 無傷で維持する。
       2. 新スコープの `ModelPolicy` を再ロードし、`BoardCoordinator` を取得・復元（同一 `botHome` で `cwd` のみ変更時は `coordinator.ledger.updateDefaultTargetWorkspaceDir(newCwd)` を適用、稼働中の旧 `cwd` `card:*` セッションは非破壊継続）。
       3. `actorManager.rebindChatSessionsWorkspace(newCwd: resolvedCwd, newAgentHomeDir: resolvedHome, cancelActiveChat: cancelActiveChat)`（`[D-1409]` の会話履歴引き継ぎ・旧リポジトリ `VfsCleanPage` パージ付きクリーン再ブートストラップ）を実行する。再生成された各チャットセッションの `sessionId` について、`AcpServer._sessions` 上の旧 `AcpSessionEntry.eventSubscription` を `cancel()` した上で、新 `bootstrap.namespace`・`bootstrap.pcb.jjContext`・`bootstrap.redactor`・新 `AcpActorDescriptor` にバインドした新規 `AcpEventMapper` を生成し、`bootstrap.approvalGate.onGrantConsumed` と `bootstrap.processRunner.events` 購読を再配線した新 `AcpSessionEntry` へ差し替える（アイドル退避された非プライマリチャットセッションは `_sessions` から除去し次回 `openOrRestoreWithAcpWiring` で新スコープ下に遅延再生成する）。その後、新 `cwd` の `jjChangeId` / `jjOpId` を非破壊取得する。
       4. サーバー発通知 **`_fm_agent_os/workspace_event`**（`{cwd, agentHomeDir, botMode, mode, needsBootstrap, jjChangeId, jjOpId, timestampUtc}`）を送出する。
     - Response `result`:
       ```json
       {
         "ok": true,
         "cwd": "C:\\repo_b",
         "agentHomeDir": "C:\\bot_home",
         "botMode": true,
         "mode": "mode_c",
         "needsBootstrap": false,
         "jjChangeId": "vxyz98765432",
         "jjOpId": "0123456789ab",
         "reboundChatSessionCount": 2,
         "activeCardRunsPreserved": 1
       }
       ```

D-1412: ACP カンバン拡張 RPC（`board_update`, `board_reorder`, `board_decompose_preview`, `board_batch_create`）と既存 `stack_*` 後方互換
- **対応 REQ**: `REQ-05`, `REQ-06`, `REQ-10`（合意 `U-02`, `U-03`）
- **対象ファイル**:
  - `packages/agent_acp/lib/src/server/board_rpc_handlers.dart`
  - `packages/agent_acp/lib/src/acp_server.dart`
- **既存メソッドの拡張**:
  - `_fm_agent_os/board_list`: カード配列を `BoardCard.comparePriority`（`sortOrder` 昇順）で返却し、各カード JSON に `sortOrder`, `column`, `originChatContextId`, `originPersonaId`, `decomposedFromCardId` を含める。オプション引数 `targetWorkspaceDirFilter` 指定時は対象リポジトリのカードのみに絞り込む（省略時は全カード返却）。
  - `_fm_agent_os/board_create` / `board_transition`: オプション引数 `sortOrder`, `position` (`'top'|'bottom'`), `originChatContextId`, `originPersonaId` を受け付け、チャット UI からのカード作成・実行開始時に開始元チャットストリームを記録できるようにする。また `board_transition` に `dispatchNextReady: true`（または専用アクション）が渡された場合、`BoardCoordinator.dispatchNextReadyCard` とも連携可能にする。
- **新設 JSON-RPC メソッド仕様**:
  1. **`_fm_agent_os/board_update`**（登録後カードの常時更新、`[D-1402]`）:
     - Request `params`: `{ "cardId": "...", "agentHomeDir?": "...", "cwd?": "...", "title?": "...", "description?": "...", "acceptanceCriteria?": "...", "assigneePersonaId?": "...|null", "reviewerPersonaId?": "...|null", "targetWorkspaceDir?": "...", "parentTaskId?": "...|null", "assignedModel?": "...|null", "assignedReasoningEffort?": "...|null", "maxReworks?": 3, "maxReplans?": 2, "budget?": {...}, "originChatContextId?": "..." }`
     - 保護検査: `params.containsKey('implementedByPersonaIds')` の不正変更要求、`assignee == reviewer`、未存在ペルソナ、モデルポリシー違反、親子サイクルは `WorkspaceTaskLedger.updateCard`（`[D-1402]`）で拒否し `-32602` / `-32000` を返す。
     - Response `result`: `{ "card": { ...updated BoardCard JSON... } }`
  2. **`_fm_agent_os/board_reorder`**（タスク順列変更、`[D-1402]`）:
     - Request `params`: `{ "agentHomeDir?": "...", "cwd?": "...", "orderedCardIds?": ["card_02", "card_01"], "cardId?": "card_02", "position?": "top|bottom|up|down", "targetIndex?": 0, "column?": "ready" }`
     - Response `result`: `{ "cards": [ ...sorted BoardCard JSONs... ] }`
  3. **`_fm_agent_os/board_decompose_preview`**（要件分析＆タスク分解プレビュー生成、`U-02` / `[D-1408]`）:
     - Request `params`: `{ "agentHomeDir?": "...", "cwd?": "...", "sourceCardId?": "card_01", "requirementText?": "...", "analyzerPersonaId?": "architect", "originChatContextId?": "chat:direct:architect" }`
     - 動作: `TaskDecompositionService.generateDecompositionPreview` を実行し、カードを 1 枚も作成せずに構造化サブタスク分解案を返す。
     - Response `result`: `{ "preview": { "previewId": "dec_...", "sourceCardId": "...", "targetWorkspaceDir": "...", "analyzerPersonaId": "...", "analysisSummary": "...", "subtasks": [ ... ] } }`
  4. **`_fm_agent_os/board_batch_create`**（プレビュー確認・微調整後の一括カード起票、`U-02` / `[D-1408]`）:
     - Request `params`: `{ "agentHomeDir?": "...", "cwd?": "...", "sourceCardId?": "card_01", "linkSourceAsParent?": false, "originChatContextId?": "...", "originPersonaId?": "...", "autoStartFirst?": false, "items": [ { "tempId?": "sub_1", "title": "...", "description": "...", "acceptanceCriteria": "...", "assigneePersonaId?": "...", "reviewerPersonaId?": "...", "stackOnTempId?": null, "parentTaskId?": null, "assignedModel?": null, "assignedReasoningEffort?": null, "budget?": null } ] }`
     - 異常系: `items` 空配列は `EINVAL: EMPTY_DECOMPOSITION_COMMIT`（`-32602`）、1 件でもバリデーション失敗時は作成カード `0` 件で拒否。
     - Response `result`: `{ "cards": [ ...created BoardCard JSONs... ], "autoStartedCardId": "..." }`
  5. **既存 `_fm_agent_os/stack_*` 互換**: `VcsStackRpcHandlers` の `stack_list`, `stack_create`, `stack_update`, `stack_edit`, `stack_sync` は一切変更せず維持する。

D-1413: ACP 共有テキストボード管理 RPC（`shared_board_list/get/save/set_active/delete`）と `_fm_agent_os/shared_board_event` 通知
- **対応 REQ**: `REQ-07`, `REQ-10`（技術境界 `A-03`、合意 `U-04`）
- **対象ファイル**:
  - `packages/agent_acp/lib/src/server/shared_board_rpc_handlers.dart`（新設）
  - `packages/agent_acp/lib/src/acp_server.dart`
- **共通前提**: いずれの RPC も `host.resolveRequiredAgentHomeDir(params, missingReason: 'SHARED_BOARD_REQUIRES_BOT_HOME')` で Bot ホームを解決し、Mode A 時は `EINVAL: SHARED_BOARD_REQUIRES_BOT_HOME` を返す。`SharedBoardCoordinator` のイベントストリームを購読し、人間編集・Bot `sys_shared_board_*` 更新の双方で **`_fm_agent_os/shared_board_event`** 通知をクライアントへリアルタイム配信する。
- **JSON-RPC メソッド仕様**:
  1. **`_fm_agent_os/shared_board_list`**:
     - Request `params`: `{ "agentHomeDir?": "..." }`
     - Response `result`: `{ "activeBoardId": "2026-12-08_notes", "boards": [ { "boardId": "...", "title": "...", "createdAtUtc": "...", "updatedAtUtc": "...", "lastEditedByActorType": "bot", "lastEditedById": "architect", "charCount": 412 } ] }`
  2. **`_fm_agent_os/shared_board_get`**:
     - Request `params`: `{ "agentHomeDir?": "...", "boardId?": "..." }`（`boardId` 省略時は `activeBoardId`）
     - Response `result`: `{ "activeBoardId": "...", "board": { "boardId": "...", "title": "...", "contentMarkdown": "...", "createdAtUtc": "...", "updatedAtUtc": "...", "lastEditedByActorType": "...", "lastEditedById": "..." } }`
  3. **`_fm_agent_os/shared_board_save`**（新規作成・ユーザー編集・全文消去）:
     - Request `params`: `{ "agentHomeDir?": "...", "boardId?": "...", "title?": "...", "contentMarkdown": "...", "mode?": "overwrite|append|clear", "setActive?": true }`
     - 異常系: 不正 `boardId`（`../` 等）は `EINVAL: INVALID_SHARED_BOARD_ID`（`-32602`）。
     - Response `result`: `{ "activeBoardId": "...", "board": { ... } }`
  4. **`_fm_agent_os/shared_board_set_active`**:
     - Request `params`: `{ "agentHomeDir?": "...", "boardId": "..." }`
     - Response `result`: `{ "activeBoardId": "...", "board": { ... } }`
  5. **`_fm_agent_os/shared_board_delete`**:
     - Request `params`: `{ "agentHomeDir?": "...", "boardId": "..." }`
     - Response `result`: `{ "deleted": true, "boardId": "...", "activeBoardId": "..." }`

D-1414: ACP プロファイル CRUD RPC（`persona_create`, `persona_update`, `persona_delete`）と `_fm_agent_os/persona_event` 通知
- **対応 REQ**: `REQ-08`, `REQ-10`（技術境界 `A-03`）
- **対象ファイル**:
  - `packages/agent_acp/lib/src/server/context_growth_rpc_handlers.dart`
  - `packages/agent_acp/lib/src/acp_server.dart`
- **JSON-RPC メソッド仕様（`PersonaManagementService` `[D-1405]` 呼び出し）**:
  1. **`_fm_agent_os/persona_create`**:
     - Request `params`:
       ```json
       {
         "agentHomeDir": "C:\\bot_home",
         "cwd": "C:\\project",
         "personaId": "security_auditor",
         "displayName": "Security Auditor",
         "icon": "preset:security",
         "preferredModel": "local-ollama/qwen3.8:27b",
         "fallbackModel": null,
         "preferredReasoningEffort": "high",
         "temperature": 0.2,
         "allowedTools": null,
         "writableSubpaths": null,
         "soulMd": "# Security Auditor\n...",
         "agentsMd": "脆弱性・境界条件・権限漏れを専門に監査する...",
         "memoryMd": "",
         "workspaceMd": null
       }
       ```
     - Response `result`: `{ "created": true, "persona": { ...inspectPersona summary... } }`
     - 完了時に **`_fm_agent_os/persona_event`**（`{eventKind: 'persona_created', agentHomeDir, personaId, timestampUtc}`）を送出する。
  2. **`_fm_agent_os/persona_update`**:
     - Request `params`: `personaId`（`'default'` または既存サブプロファイル ID）＋更新対象フィールド（`displayName`, `icon`, `preferredModel`, `fallbackModel`, `preferredReasoningEffort`, `temperature`, `allowedTools`, `writableSubpaths`, および任意で `soulMd`, `agentsMd`, `memoryMd`, `workspaceMd`）。
     - 動作: 原子的保存後、自動 `context_reload` を適用し、更新後の `reloadedSessionCount` と最新 `inspectPersona` データを返し、`_fm_agent_os/persona_event`（`eventKind: 'persona_updated'`）を送出する。
  3. **`_fm_agent_os/persona_delete`**:
     - Request `params`: `{ "agentHomeDir?": "...", "personaId": "security_auditor" }`
     - 動作: `default` 削除は `EINVAL`、稼働中／カード担当中は `ECONFLICT: PERSONA_IN_USE` で拒否し、成功時は `.agent_os/archived_profiles/` へ退避して `_fm_agent_os/persona_event`（`eventKind: 'persona_deleted'`）を送出する。

D-1415: ACP チャット履歴・グループ議論・内省進行診断 RPC（`chat_history`, `group_chat_send/cancel`, `growth_status`, オフライン `personaId` 対応 `reflect`）
- **対応 REQ**: `REQ-03`, `REQ-04`, `REQ-06`, `REQ-09`（技術境界 `A-05`, `A-06`）
- **対象ファイル**:
  - `packages/agent_acp/lib/src/server/chat_rpc_handlers.dart`（新設）
  - `packages/agent_acp/lib/src/server/context_growth_rpc_handlers.dart`
  - `packages/agent_acp/lib/src/server/session_rpc_handlers.dart`
  - `packages/agent_acp/lib/src/acp_server.dart`
- **シングルチャット永続履歴連携と先頭 `@mention` 乗っ取り抑止（`SessionRpcHandlers.onSessionPrompt` 拡張）**:
  1. **Mode A / Mode B/C 横断の自動タイムライン永続化**:
     - `SessionRpcHandlers.onSessionPrompt` において、`ChatTimelineStore.resolveStreamContextId(isBotMode: roots.isBotMode, personaId: effectivePersonaId, contextId: effectiveContextId, hasTaskId: taskId != null)`（`[D-1406]`）を呼び出す。
     - 戻り値が非 `null` の場合（Mode B/C の `'chat:direct:<personaId>'` / レガシー `'chat:main'` に加え、**Mode A 既定の `'session:<sessionId>'` や `'chat:direct:mode_a'` も `'chat:direct:mode_a'` として対象に含まれる**。一方 `'card:*'` / `'retro:*'` / `'consult:*'` / `taskId != null` は `null` となり除外）、ユーザー入力（`user_message`）と確定アシスタント応答（`bot_message`）を自動的に該当 `ChatTimelineStore`（Mode B/C は `<botHome>/.agent_os/chat_timelines/`、Mode A は `<cwd>/.agent_os/chat_timelines/`）へ記録する。
  2. **プロファイル固定シングルチャット（`chat:direct:*`）での先頭 `@mention` 乗っ取り抑止と後方互換**:
     - `effectiveContextId` が `'chat:direct:'` で始まる場合、または `_meta['fm_agent_os/targetPersonaId']` が明示指定されている場合は、**本文先頭の `@<personaId>` による暗黙の他プロファイルセッション切り替え（`routedByMention`）を実行しない**。これにより、例えば `architect` とのシングルチャット（`chat:direct:architect`）で `@implementer の懸念も確認して` と送信しても会話ストリームが勝手に `implementer` に乗っ取られず、窓口の `architect` が `sys_ask_persona` や `sys_dispatch_card` を使って連携する契約（`REQ-03`, `40_specification.md` §3.3）が厳密に守られる。
     - 一方、`targetPersonaId` 未指定かつレガシー `contextId`（`'chat:main'` または `'session:*'`）で呼ばれた場合のみ既存の先頭 `@<personaId>` ルーティングを維持し、既存の `acp_server_test.dart` / `acp_workbench_rpc_test.dart` を 100% 後方互換で通過させる。
- **新設・拡張 JSON-RPC メソッド仕様**:
  1. **`_fm_agent_os/chat_history`**:
     - Request `params`: `{ "agentHomeDir?": "...", "cwd?": "...", "mode": "single|group", "personaId?": "architect", "limit?": 200 }`
     - Mode A 動作: `agentHomeDir` が未指定（Mode A）かつ `mode == 'single'` の場合は `<cwd>/.agent_os/chat_timelines/` から正規ストリーム `'chat:direct:mode_a'`（`personaId: 'mode_a'`）の履歴を読み出して返す。
     - Response `result`: `{ "streamContextId": "chat:direct:architect", "mode": "single", "personaId": "architect", "isGroupActive": false, "entries": [ ...ChatTimelineEntry JSONs... ] }`
  2. **`_fm_agent_os/group_chat_send`**（`U-01` ハイブリッド議論実行、`[D-1407]`）:
     - Request `params`: `{ "agentHomeDir?": "...", "cwd?": "...", "message": "...", "maxBotTurns?": 6, "defaultResponderPersonaId?": "default", "interrupt?": false }`
     - ストリーム通知: 進行中は各発言 Bot の `session/update`（`_meta['fm_agent_os/actor'] = {personaId, contextId: 'chat:group', runPhase: 'task'}`。ラウンドロビン意思確認時の `[PASS]` 先頭保留・破棄は `agent_runtime` 層の `suppressLeadingPassStream: true` ゲート `[D-1407]` で完結するため、`AcpEventMapper` 側の `[PASS]` バッファリング実装は不要かつ `[PASS]` ターンではチャンクが 1 件も送出されない）に加え、発言権移動・`PASS`・メッセージ確定・終了を **`_fm_agent_os/chat_event`**（`eventKind: 'speaking_state' | 'message_appended' | 'task_notification' | 'group_round_finished'`）としてリアルタイム通知する。
     - Response `result`: `{ "ok": true, "groupRunId": "grp_...", "botTurnsExecuted": 3, "maxBotTurns": 6, "stopReason": "converged_all_pass", "speakers": ["architect", "reviewer", "architect"] }`
  3. **`_fm_agent_os/group_chat_cancel`**:
     - Request `params`: `{ "agentHomeDir?": "..." }`
     - Response `result`: `{ "ok": true, "cancelled": true }`
  4. **`_fm_agent_os/growth_status`**（リアルタイム内省進行スナップショット、`[D-1410]`）:
     - Request `params`: `{ "agentHomeDir?": "...", "sessionId?": "...", "recentJobLimit?": 30 }`
     - Response `result`: `[D-1410]` で定義した非破壊スナップショット JSON（プロファイル別未蒸留バッファ・タイマー・実行中ジョブ・直近 `noopReason`/`errorMessage`/`conflictedFiles`）。
  5. **`_fm_agent_os/reflect` のオフライン `personaId` 指定拡張**:
     - 既存の `{ "sessionId": "..." }` 指定を 100% 維持した上で、`sessionId` が省略されても `{ "agentHomeDir?": "...", "personaId": "implementer", "wait?": true }` が指定されていれば、該当プロファイルのアクティブセッションまたは `jobScheduler.triggerReflectForPersona`（`[D-1410]`）を解決して手動内省を実行できるようにする。

---

## 2. `agent_workbench` Dart ブリッジ＆ローカル HTTP/WS サーバー拡張（`[D-1416]` 〜 `[D-1417]`）

`packages/agent_workbench` は引き続き `agent_wire`, `args`, `path` のみに依存し、エンジンパッケージを一切 import しない（`E3-4`）。肥大化を防ぐため、`kanban_acp_bridge.dart` と `kanban_server.dart` の追加ドメインメソッドは `packages/agent_workbench/lib/src/` 配下の補助ファイル（例: `workbench_rpc_extensions.dart`, `workbench_api_routes.dart`）へ分割配置してよい（`E3-4` と `E3-5` は `lib/src/` 全 `.dart` ファイルを自動走査対象に含めるため、分割ファイルにもバックドア語や `0.0.0.0` / `anyIPv4` / エンジン import を一切含めないこと）。

D-1416: `KanbanAcpBridge` の可変 `cwd`/`botHome` 管理、プロファイル別シングルチャットセッション解決、新通知ストリーム単一マスク中継
- **対応 REQ**: `REQ-01` 〜 `REQ-10`（技術境界 `A-02`, `E3-4`）
- **対象ファイル**:
  - `packages/agent_workbench/lib/src/kanban_acp_bridge.dart`（および必要に応じた `lib/src/` 分割モジュール）
- **既存公開 API 後方互換と可変スコープ化**:
  1. `KanbanAcpBridge.spawn(...)` および `KanbanAcpBridge.fromPeer(...)` の既存コンストラクタ引数・既存全メソッドシグネチャ・`hasActiveRun`・`daemonExitCode` を完全維持する。
  2. `final String cwd;` / `final String? botHome;` をプライベート可変フィールド `String _cwd;` / `String? _botHome;` と公開 getter `String get cwd => _cwd;` / `String? get botHome => _botHome;` に置き換え、最近使ったワークスペース履歴 `final List<String> _recentWorkspaces`（最大 12 件、重複除去）を保持する。
  3. **`switchWorkspace({String? cwd, String? botHome, bool initJjIfMissing = false})`**:
     - `_peer.sendRequest('_fm_agent_os/workspace_switch', ...)` を呼び出す。
     - **失敗時の非破壊保証**: 例外発生時は `_cwd` / `_botHome` / `_sessionsByActorKey` を一切書き換えずそのまま呼び出し元へ例外を伝播する。
     - **成功時の同期**: `_cwd = res['cwd']`、`_botHome = res['agentHomeDir']`、`_jjChangeId = res['jjChangeId']`、`_needsBootstrap = res['needsBootstrap'] == true` を更新し、`_recentWorkspaces` 先頭に新 `_cwd` を追加する。また Mode A ⇔ Mode B/C が変化した場合は必要に応じてプライマリ `session/new`（`chat:direct:default`）を再確保し、`_emitEvent({'type': 'workspace_switched', ...res})` を通知する。
- **プロファイル別シングルチャットセッション解決・先頭 `@mention` 乗っ取り抑止・ストリーム混線防止**:
  - `sendChatPrompt` において：
    - **新 3 ペイン UI のシングルチャット送信（`targetPersonaId` 明示指定、または `contextId` が `'chat:direct:'` で始まる場合）**:
      - Mode B/C では `resolvedPersonaId` を指定された `targetPersonaId`（または `'chat:direct:<id>'` の `<id>`）に厳密固定し、**本文先頭に `@other` が含まれていても `resolvedPersonaId` を書き換えない**。`effectiveContextId` は `'chat:direct:$resolvedPersonaId'`（Bootstrap フェーズ中のみ `'chat:direct:default'`）とし、`_meta` に必ず `'fm_agent_os/targetPersonaId': resolvedPersonaId` と `'fm_agent_os/contextId': effectiveContextId` を付与してプロファイル専用 `sessionId`（`_sessionsByActorKey['$resolvedPersonaId::$effectiveContextId']`）へ送信する。
      - Mode A では `resolvedPersonaId = 'mode_a'`、`effectiveContextId = 'chat:direct:mode_a'`（既存プライマリ `_sessionId`）を使用し、`_meta['fm_agent_os/contextId'] = 'chat:direct:mode_a'` を付与して送信する。
    - **既存互換フォールバック**: `targetPersonaId` が未指定（空）かつ `contextId` がレガシー `'chat:main'`（または省略）で呼ばれた場合のみ、従来の先頭 `@mention` 解決フォールバックを維持する。
    - また `switchWorkspace` 成功時は、アイドル退避された非プライマリの `_sessionsByActorKey` キャッシュエントリをクリア（プライマリセッション ID のみ新スコープに同期）し、切替後の各プロファイルチャットが新スコープのセッションへ確実にバインドされるようにする。
- **新設ブリッジメソッド一覧**:
  - ワークスペース: `browseWorkspace({String? path})`, `switchWorkspace({String? cwd, String? botHome, bool initJjIfMissing = false})`
  - チャット・グループ議論: `getChatHistory({required String mode, String? personaId, int limit = 200})`, `sendGroupChat({required String message, int maxBotTurns = 6, String? defaultResponderPersonaId, bool interrupt = false})`, `cancelGroupChat()`
  - カンバン拡張: `updateBoardCard(Map<String, dynamic> patch)`, `reorderBoardCards(Map<String, dynamic> params)`, `decomposeBoardPreview(Map<String, dynamic> params)`, `batchCreateBoardCards(Map<String, dynamic> params)`
  - 共有テキストボード: `listSharedBoards()`, `getSharedBoard({String? boardId})`, `saveSharedBoard(Map<String, dynamic> params)`, `activateSharedBoard({required String boardId})`, `deleteSharedBoard({required String boardId})`
  - プロファイル CRUD: `createPersona(Map<String, dynamic> params)`, `updatePersona(Map<String, dynamic> params)`, `deletePersona({required String personaId})`
  - 自己改善デバッグ: `getGrowthStatus({int recentJobLimit = 30})`, `triggerReflect({String? personaId, bool wait = false})`
- **通知中継と単一マスク境界（`[D-1202]` 維持）**:
  - `_handleIncomingNotification` に `_fm_agent_os/chat_event`（→ `type: 'chat_event'`）、`_fm_agent_os/shared_board_event`（→ `type: 'shared_board_event'`）、`_fm_agent_os/persona_event`（→ `type: 'persona_event'`）、`_fm_agent_os/workspace_event`（→ `type: 'workspace_event'`）を追加し、すべて `_emitEvent` 内の `redactor.redactJson` を 1 回だけ通して WebSocket へ配信する。
  - `getState()` のレスポンスには既存キーをすべて維持したまま、`'recentWorkspaces': List<String>.unmodifiable(_recentWorkspaces)` と `'activeGroupChat': _isGroupChatActive` を追加する（旧モックデーモンに対する `-32601` フォールバックも維持）。

D-1417: `KanbanServer` の新設 REST API ルート群、全 `/api/*`（`GET` 含む）CSRF & `Origin` 保護、既存 20 ルート 100% 後方互換
- **対応 REQ**: `REQ-02` 〜 `REQ-10`
- **対象ファイル**:
  - `packages/agent_workbench/lib/src/kanban_server.dart`
- **セキュリティ不変条件**:
  - `HttpServer.bind(InternetAddress.loopbackIPv4, port)` 限定バインド（ソースコード・コメント中に `'0.0.0.0'` や `'anyIPv4'` を一切書かない）。
  - 起動完了マーカー `KANBAN_READY url=http://127.0.0.1:<port>/`（CSRF トークン非出力）。
  - すべての `/api/*` ルート（`GET` と `POST` の両方）は既存の `if (!_csrf.validateHttpRequest(request, port, requireToken: true)) { await _sendForbidden(request.response); return; }` ガードの内側に配置し、トークン未付与・不一致・不正 `Origin` を **`403 Forbidden`** で遮断する。
- **既存 20 ルートの完全維持**:
  - `GET`: `/api/state`, `/api/personas`, `/api/personas/inspect`, `/api/growth/timeline`
  - `POST`: `/api/cards`, `/api/cards/run`, `/api/cards/edit`, `/api/model`, `/api/reasoning_effort`, `/api/signal`, `/api/diff`, `/api/permissions/respond`, `/api/squash`, `/api/shutdown`, `/api/chat/send`, `/api/chat/cancel`, `/api/personas/reload`, `/api/board/create`, `/api/board/transition`, `/api/board/answer`, `/api/growth/revert`, `/api/skills/promote`（計 22 既存ルートすべて後方互換維持）。
- **新設 REST エンドポイント一覧**:

| HTTP メソッド & パス | 対応 Bridge / ACP RPC | 主なクエリ / JSON ボディ | 成功応答 / 主な異常系ステータス |
| :--- | :--- | :--- | :--- |
| `GET /api/workspace/browse` | `_fm_agent_os/workspace_browse` | `?path=<dir or __roots__>` | `200` ディレクトリ一覧 / 未存在 `404` or `400` |
| `POST /api/workspace/switch` | `_fm_agent_os/workspace_switch` | `{cwd?, botHome?, initJjIfMissing?}` | `200` 新スコープ情報 / 非 `.jj` `400` (`NOT_A_JJ_REPO`) |
| `GET /api/chat/history` | `_fm_agent_os/chat_history` | `?mode=single\|group&personaId=<id>&limit=200` | `200` `{streamContextId, entries, ...}` |
| `POST /api/chat/group/send` | `_fm_agent_os/group_chat_send` | `{message, maxBotTurns, defaultResponderPersonaId?, interrupt?}` | `200` 議論結果サマリ / 二重実行 `409` / 上限不正 `400` |
| `POST /api/chat/group/cancel` | `_fm_agent_os/group_chat_cancel` | `{}` | `200` `{ok: true, cancelled: true}` |
| `POST /api/board/update` | `_fm_agent_os/board_update` | `{cardId, title?, description?, ...}` | `200` `{card}` / 職務分掌・循環違反 `400` / 稼働中移動 `409` |
| `POST /api/board/reorder` | `_fm_agent_os/board_reorder` | `{orderedCardIds?, cardId?, position?, targetIndex?}` | `200` `{cards}` |
| `POST /api/board/decompose` | `_fm_agent_os/board_decompose_preview` | `{sourceCardId?, requirementText?, analyzerPersonaId?, originChatContextId?}` | `200` `{preview}` |
| `POST /api/board/batch_create` | `_fm_agent_os/board_batch_create` | `{items: [...], sourceCardId?, originChatContextId?, autoStartFirst?}` | `200` `{cards}` / 空配列・不正項目 `400` |
| `GET /api/shared_boards` | `_fm_agent_os/shared_board_list` | なし | `200` `{activeBoardId, boards}` |
| `GET /api/shared_boards/get` | `_fm_agent_os/shared_board_get` | `?boardId=<optional>` | `200` `{activeBoardId, board}` |
| `POST /api/shared_boards/save` | `_fm_agent_os/shared_board_save` | `{boardId?, title?, contentMarkdown, mode?, setActive?}` | `200` `{activeBoardId, board}` / 不正 ID `400` |
| `POST /api/shared_boards/activate` | `_fm_agent_os/shared_board_set_active` | `{boardId}` | `200` `{activeBoardId, board}` |
| `POST /api/shared_boards/delete` | `_fm_agent_os/shared_board_delete` | `{boardId}` | `200` `{deleted: true, activeBoardId}` |
| `POST /api/personas/create` | `_fm_agent_os/persona_create` | `{personaId, displayName?, icon?, preferredModel?, ..., soulMd?, agentsMd?, memoryMd?, workspaceMd?}` | `200` `{created: true, persona}` / 重複 `409` (`PERSONA_ALREADY_EXISTS`) / 不正値 `400` |
| `POST /api/personas/update` | `_fm_agent_os/persona_update` | `{personaId, ...fields...}` | `200` `{persona, reloadedSessionCount}` / 不正値 `400` |
| `POST /api/personas/delete` | `_fm_agent_os/persona_delete` | `{personaId}` | `200` `{deleted: true}` / 使用中 `409` (`PERSONA_IN_USE`) |
| `GET /api/growth/status` | `_fm_agent_os/growth_status` | `?limit=30` | `200` リアルタイム進行スナップショット |
| `POST /api/growth/reflect` | `_fm_agent_os/reflect` | `{personaId?, wait?}` | `200` ジョブ結果または起動レコード |

- **HTTP エラーステータス変換（`_sendRpcError` 拡張）**:
  - `SEGREGATION_OF_DUTIES_VIOLATION` / `BOT_MODE_REQUIRED` → `403 Forbidden`
  - `PERSONA_ALREADY_EXISTS` / `CARD_ALREADY_EXISTS` / `PERSONA_IN_USE` / `GROUP_CHAT_ALREADY_ACTIVE` / `PROMPT_ALREADY_ACTIVE` / `CANNOT_RETARGET_ACTIVE_CARD` / `WORKSPACE_HAS_CHANGES` / `SHARED_BOARD_TEXT_NOT_FOUND` / 既存競合系 reason → `409 Conflict`
  - `CARD_NOT_FOUND` / `PERSONA_NOT_FOUND` / `SHARED_BOARD_NOT_FOUND` / `WORKSPACE_NOT_FOUND` / `DIRECTORY_NOT_FOUND` / `NO_READY_CARDS` → `404 Not Found`（または既存互換ルートでは `400` / JSON `reason` 明示）
  - その他 `EINVAL` → `400 Bad Request`

---

## 3. `30_requirement.md` 受入条件に対応する確認観点・テスト手順（ACP / Bridge / Server 層）

1. **全新設 `/api/*` ルートの CSRF / `Origin` 保護と秘密マスク検証（`REQ-10`, `E1`）**:
   - 上表の全 19 新設ルート（`GET` 5 ルート＋`POST` 14 ルート）に対し、① `X-CSRF-Token` 欠落、② 1 文字改변トークン、③ `Origin: http://evil.example` 付きリクエストを送信し、すべて副作用ゼロで `403 Forbidden` が返ることを自動テストで網羅検証する。
   - 環境変数または `.env` に登録したダミー API キー文字列がチャット履歴・共有テキストボード・内省エラーメッセージ・ディレクトリパス等に含まれた際、HTTP レスポンスと WebSocket イベントの双方で `[REDACTED]` にマスクされることを検証する。
2. **プロジェクト `cwd` / `botHome` 動的切替 API ラウンドトリップ検証（`REQ-02`, `E1`, `E2`）**:
   - `POST /api/workspace/switch` で `<repoA> -> <repoB>` への切替、`GET /api/state` の `session.cwd` と `jjChangeId` 更新、非 `.jj` フォルダ指定時の `400 (NOT_A_JJ_REPO)` と `<repoA>` 維持、および `--bot-home` 未指定起動サーバーへの `botHome` 動的アタッチ（`botMode: false -> true`）を検証する。
3. **ACP ルート純度と既存モック互換検証（`REQ-03`, `REQ-04`, `REQ-10`, `E1`）**:
   - シングルチャット・グループチャット・カード実行で流れるすべての `session/update` 通知の `params.update` 直下キーが標準 `allowedUpdateKeys` のみであることを検証する。
   - Stage 3 時点の RPC のみを実装した旧モックデーモン（未知 `_fm_agent_os/*` に `-32601` を返す）に対して `KanbanAcpBridge` と `KanbanServer` の既存ルートテスト（`kanban_unit_and_security_test.dart`）が 100% 無修正または完全後方互換で pass することを検証する。
4. **実プロセス起動・再起動復元観測（`REQ-02` 〜 `REQ-10`, `E2`）**:
   - `dart run` 形態と SDK 除外 `PATH` 単体 `build/acp_kanban_app.exe` 形態の双方で HTTP + WebSocket クライアントからプロファイル作成・グループ議論・共有ボード保存・分解一括起票・順列変更・完了チャット通知からの承認を実行し、`POST /api/shutdown`（`exitCode == 0`）後に別 PID で再起動して全データが `GET /api/*` で一致復元されることを観測する。
