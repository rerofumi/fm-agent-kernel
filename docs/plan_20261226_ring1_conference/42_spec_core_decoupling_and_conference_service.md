# 42-1. 詳細設計書 — コア純化・共有 RPC 委譲境界・`agent_conference` 新設と `brainstorm` 互換（42_spec_core_decoupling_and_conference_service.md）

- **親仕様書**: [40_specification.md](./40_specification.md)
- **対象要求**: [30_requirement.md](./30_requirement.md) `REQ-01`, `REQ-02`
- **定義する設計項目 ID**: `[D-2701]`〜`[D-2705]`
- **基準ソース版**: Git `HEAD` `28162b6`

---

## 1. コアからのグループ進行実装撤去と全数影響棚卸し（`REQ-01`, `REQ-07`）

D-2701: コア（`agent_runtime` / `agent_acp`）からのグループ進行実装・固有プロンプト撤去と全影響ファイル／テスト移設・追従マップ

### 1.1 撤去・移設するシンボルの機械検索全数棚卸し（`git grep` 根拠）

基準版 `28162b6` の `packages/` 全体に対して機械検索（`git grep`）を実施し、削除・移設対象シンボルの実装側（`lib/`）およびテスト側（`test/`）の全ヒット箇所と追従方針を以下のとおり確定する。

| 対象シンボル / ファイル | `lib/` ヒット件数・箇所 | `test/` ヒット件数・箇所 | 変更・移設・追従方針 |
| :--- | :--- | :--- | :--- |
| `packages/agent_runtime/lib/src/chat/group_chat_orchestrator.dart`（`GroupChatOrchestrator`, `GroupChatEvent`, `GroupChatResult`） | `agent_runtime` `lib/`: 2 ファイル（本体 37 ヒット、`lib/agent_runtime.dart:14` export 1 ヒット）<br/>`agent_acp` `lib/`: 7 ファイル・19 ヒット（後述） | `agent_runtime/test/group_chat_and_rebind_test.dart`: 6 ヒット（L499-739）<br/>`agent_runtime/test/group_chat_image_and_mixed_vision_test.dart`: 10 ヒット（ファイル全体）<br/>`agent_kanban/test/board_step_limit_resume_and_auto_review_test.dart`: 1 ヒット（L335）<br/>`agent_workbench/test/kanban_improvement_ui_test.dart`: 1 ヒット（L122 コメントのみ） | 1. `packages/agent_runtime/lib/src/chat/` ディレクトリごと完全削除し、`lib/agent_runtime.dart` の export を削除する（`E3-6` Check 2 で `lib/src/chat` 不在を強制）。<br/>2. 本体クラス群は `packages/agent_conference/lib/src/{group_chat_models,group_chat_orchestrator}.dart` へ移設する。<br/>3. `group_chat_and_rebind_test.dart` L499-739 は `packages/agent_conference/test/brainstorm_orchestrator_test.dart` へ切り出し、`group_chat_image_and_mixed_vision_test.dart` は `packages/agent_conference/test/` へ丸ごと移設（元ファイル削除）。<br/>4. `agent_kanban/test/board_step_limit_resume_and_auto_review_test.dart` L333-355 は `agent_kanban` が `agent_conference` に依存できない（`E3-6` Check 4）ため、`ActorSessionManager.openOrRestoreSession(contextId: 'chat:group', personaId: 'architect')`＋`runPrompt` による 1on1 GUI モデル非漏洩アサートへ置換し、オーケストレータ経由の同等テストを `packages/agent_conference/test/brainstorm_orchestrator_test.dart` にも追加する。 |
| `AgentPrompts.buildGroupMentionTurnPrompt` / `buildGroupRoundRobinIntentPrompt` | `agent_runtime` `lib/`: 2 ファイル・4 ヒット（`agent_prompts.dart` L303, L350 定義、`group_chat_orchestrator.dart` L682, L689 呼出） | `test/`: 0 ヒット | `AgentPrompts` から 2 メソッドを削除し、`packages/agent_conference/lib/src/prompts/conference_prompts.dart`（`ConferencePrompts`）へ移設する。コアの汎用 Read-Only 隔離ノート `AgentPrompts.groupChatExecutionPolicyNote` および `buildLeadInstruction(isGroupChatSession:)` はコア機構として維持する。 |
| `groupChatOrchestrator` プロパティ / `emitGroupChatEventNotification` | `agent_acp` `lib/`: 6 ファイル・18 ヒット（`acp_runtime_container.dart` L96,117,127、`acp_host_interfaces.dart` L20、`acp_server.dart` L311-312、`acp_notification_broadcaster.dart` L55、`chat_rpc_handlers.dart` 9 箇所、`workspace_rpc_handlers.dart` L126） | `test/`: 0 ヒット | `AcpRuntimeContainer`, `AcpRuntimeServicesHost`, `AcpServer`, `AcpNotificationBroadcaster` から `GroupChatOrchestrator` / `GroupChatEvent` 参照を全撤去する。通知は `ServiceHostCore.sendNotification(AcpNotifications.chatEvent, payload)` に統一する。 |
| `GroupChatOrchestrator.groupStreamContextId` 参照（`SessionPromptRpcHandlers` / `ChatRpcHandlers`） | `agent_acp` `lib/`: `session_prompt_rpc_handlers.dart` L537（1 ヒット）、`chat_rpc_handlers.dart` L65,69,212,275（4 ヒット） | `test/`: 0 ヒット | `packages/agent_drivers/lib/src/session/chat_timeline_store.dart` に `ChatTimelineStore.groupStreamContextId = 'chat:group'` を定義し、コア側の `'chat:group'` 定数参照をこれへ統一する。 |

---

## 2. セッション予約プレフィックス精緻化と `'conference:'` Read-Only 安全隔離（`REQ-01`, `REQ-06`）

D-2702: `ServiceRegistry` コア予約セッションプレフィックス精緻化（`'chat:direct:'` / `'chat:main'`）と `SessionKey.isGroupChatContextId`（`'chat:group'` ＆ `'conference:'`）Read-Only 安全隔離・`sys_ask_persona` 遮断

### 2.1 `ServiceRegistry._reservedSessionKeyPrefixes` の精緻化

`packages/agent_runtime/lib/src/services/service_registry.dart` の `_reservedSessionKeyPrefixes` を以下のように更新する：

```dart
static const Set<String> _reservedSessionKeyPrefixes = <String>{
  'chat:direct:',
  'chat:main',
  'consult:',
  'default',
};
```

- **不変条件**:
  - 1:1 対話セッションが使用する `'chat:direct:<personaId>'`・`'chat:direct:mode_a'`・レガシー `'chat:main'`、ならびに `'consult:'`・`'default'` は引き続きコア予約として双方向前方一致検査で保護される（例: サービスが `'chat:direct:sub'` や `'chat:'` や `'chat:main'` を宣言すると `ServiceRegistrationError(reason: 'OWNED_PREFIX_COLLISION')` で起動時 Fail-Fast 拒否される）。
  - 一方、`'chat:group'` および `'conference:'` は `'chat:direct:'` / `'chat:main'` のいずれとも前方一致しないため、`ConferenceSystemService` が `ownedSessionKeyPrefixes: const <String>{'chat:group', 'conference:'}` を正規に排他所有できる。
  - 既存テスト `packages/agent_runtime/test/service_registry_validation_test.dart` L328-339 のコア衝突ケースは `'chat:direct:sub'` および `'chat:main'` の衝突検証＋`'chat:group'` / `'conference:'` の登録成功検証へ更新する。

### 2.2 `'chat:group'` と `'conference:'` に一貫適用される Read-Only 議論セッション隔離

1. **`SessionKey.isGroupChatContextId`（`packages/agent_domain/lib/src/session_key.dart`）**:
   ```dart
   /// マルチペルソナ議論・合議セッション（`'chat:group'` または `'conference:*'`）かを判定する。
   static bool isGroupChatContextId(String contextId) {
     final normalized = contextId.trim();
     return normalized == 'chat:group' || normalized.startsWith('conference:');
   }

   bool get isGroupChatContext => isGroupChatContextId(contextId);
   ```
2. **全セッション生成・復元・再束縛経路への一括適用**:
   実コード検索で確認した全 3 箇所の `== 'chat:group'` 直書きを `SessionKey.isGroupChatContextId`（`sessionKey.isGroupChatContext`）へ置換する：
   - `ActorSessionManager.openOrRestoreSession`（`packages/agent_runtime/lib/src/actor_session_manager.dart` L389）
   - `SessionSnapshotMapper.materialize`（`packages/agent_runtime/lib/src/session/session_snapshot_mapper.dart` L148）
   - `ChatWorkspaceRebindService.rebind`（`packages/agent_runtime/lib/src/session/chat_workspace_rebind_service.dart` L387）
3. **非チャットタイムライン隔離（1:1 タイムライン混入防止）**:
   - `ChatTimelineStore`（`packages/agent_drivers/lib/src/session/chat_timeline_store.dart`）に `static const String groupStreamContextId = 'chat:group';` を追加し、`resolveStreamContextId` の非チャット除外条件（`card:`, `retro:`, `consult:`, `task:`）に `trimmedContext.startsWith('conference:')` を追加して `null` を返させる。
   - Web UI `packages/agent_workbench/web/js/04_pane_center_chat.js` の `isNonChatContextId(contextId)` にも `ctx.startsWith('conference:')` を追加する。
4. **議論セッションからの `sys_ask_persona` 遮断（`30_requirement.md` §2.2・`REQ-06` AC2）**:
   - `SyscallCatalog`（`packages/agent_runtime/lib/src/syscalls/syscall_catalog.dart` L522）の `sysAskPersonaName` エントリに `allowedInGroupChat: false` を設定し、`groupChatDeniedNames` に `'sys_ask_persona'` を含める。
   - `PersonaConsultRunner`（`packages/agent_runtime/lib/src/persona/persona_consult_runner.dart`）にも `isGroupChatSession` フラグを渡し（`KernelBootstrap` L754 で `isGroupChatSession: config.isGroupChatSession` を注入）、`_checkAccess()` で `isGroupChatSession == true` の場合は `SyscallError(code: SyscallErrorCode.eperm, reason: 'GROUP_CHAT_SYSCALL_DENIED', ...)` で Fail-Closed 拒否する。
   - `packages/agent_runtime/test/syscall_catalog_and_access_guard_test.dart` L97 の `groupChatDeniedSyscalls` 期待集合に `'sys_ask_persona'` を追加する。
5. **`_BoundServiceCommandResolver` のセッション種別伝播**:
   - `ServiceRegistry._resolveCommandWithBinding`（`service_registry.dart` L509）において、`bindingContextProvider?.call()` から取得できる `bootstrap.isConsultSession` / `bootstrap.isGroupChatSession` を `isCommandExecutableForPcb` へ渡し、`allowedInGroupChat: false` / `allowedInConsultSession: false` の Ring 1 コマンドを Stage 1 でも確実に解決拒否する。

---

## 3. 1:1 / Group 共有 RPC 委譲境界とデタッチ保護一本化（`REQ-01`, `REQ-04`）

D-2703: `ServiceHostExtensions.registerGroupChatRpcDelegate`（`GroupChatRpcDelegate`）導入・`ChatRpcHandlers` 1:1/Group 共有 RPC 委譲境界・`WorkspaceRpcHandlers` `hasActiveBotHomeJobs` デタッチ保護一本化

### 3.1 `GroupChatRpcDelegate` と `ServiceHostExtensions` 契約

`packages/agent_runtime/lib/src/services/system_service.dart` に `TaskBoundRpcDelegate` と同型の最小インターフェースを追加する（`agent_conference` 固有シンボルを一切含まない）：

```dart
/// マウント済みのグループ議論サービスが登録する狭小 RPC 委譲契約 ([D-2703]).
abstract interface class GroupChatRpcDelegate {
  /// 指定 [agentHomeDir] で人間向け `chat:group` 議論ラウンドが実行中なら `true` を返す。
  bool isGroupDiscussionActive(String agentHomeDir);

  /// `chat_new_session(mode: 'group')` によるセッション退避・タイムライン消去完了後に呼ばれるフック。
  FutureOr<void> onGroupChatSessionReset(String agentHomeDir) {}
}
```

`ServiceHostExtensions` に以下を追加する：

```dart
abstract interface class ServiceHostExtensions {
  void registerPersonaUsageGuard(PersonaUsageGuard guard);
  void registerTaskBoundRpcDelegate(TaskBoundRpcDelegate delegate);

  /// 単一の [GroupChatRpcDelegate] を登録する（重複登録は [StateError]）。
  void registerGroupChatRpcDelegate(GroupChatRpcDelegate delegate);
}
```

- **全 `SystemServiceHost` / `AcpRuntimeServicesHost` 実装・モック追従先（機械検索全 5 クラス）**:
  1. `AcpRuntimeServicesHost`（`acp_host_interfaces.dart`）: `GroupChatRpcDelegate? get groupChatRpcDelegate;` を追加（`groupChatOrchestrator` を削除）。
  2. `AcpServer`（`acp_server.dart`）: `GroupChatRpcDelegate? _groupChatRpcDelegate;` フィールド・getter・`registerGroupChatRpcDelegate`（重複時 `StateError`）を実装。
  3. `_ScopedSystemServiceHost`（`acp_server.dart`）: `_delegate.registerGroupChatRpcDelegate(delegate)` へ委譲。
  4. `packages/agent_kanban/test/kanban_system_event_bus_test.dart`（`_CapturingSystemServiceHost`）および `packages/agent_kanban/test/kanban_system_service_lifecycle_test.dart`（`_MockSystemServiceHost`）: `void registerGroupChatRpcDelegate(GroupChatRpcDelegate delegate) {}` を追加（`service_registry_validation_test.dart` の `_FullStubSystemServiceHost` は `noSuchMethod` 実装済み）。

### 3.2 コア `ChatRpcHandlers` と `WorkspaceRpcHandlers` の振る舞い

1. **`ChatRpcHandlers`（`packages/agent_acp/lib/src/server/chat_rpc_handlers.dart`）**:
   - ルート登録は `AcpMethods.chatHistory` と `AcpMethods.chatNewSession` の **2 ルートのみ** とする（`groupChatSend` / `groupChatCancel` は `[D-2710]` の `ConferenceRpcHandlers` へ移設）。
   - `throwConferenceServiceNotMountedError()` ヘルパ（`acp_rpc_params.dart`）：
     ```dart
     Never throwConferenceServiceNotMountedError() {
       throw const JsonRpcException(
         JsonRpcErrorCodes.invalidParams, // -32602
         'EINVAL: CONFERENCE_SERVICE_NOT_MOUNTED: Group chat requires the "conference" Ring 1 service to be mounted.',
         data: <String, dynamic>{
           'code': 'EINVAL',
           'reason': 'CONFERENCE_SERVICE_NOT_MOUNTED',
         },
       );
     }
     ```
   - `onChatHistory`:
     - `mode == 'group'`: `final delegate = host.groupChatRpcDelegate; if (delegate == null) throwConferenceServiceNotMountedError();`。マウント時は従来どおり `homeDir` を検証（欠落時 `-32602 GROUP_CHAT_REQUIRES_BOT_HOME`）し、`ChatTimelineStore.groupStreamContextId` を読み出して `'isGroupActive': delegate.isGroupDiscussionActive(homeDir)` を返す。
     - `mode == 'single'`（Bot Mode）: `'isGroupActive': host.groupChatRpcDelegate?.isGroupDiscussionActive(homeDir) ?? false` を返し、`conference` 非マウント時も 100% 正常応答する。
     - `mode == 'single'`（Mode A）: `'isGroupActive': false` を返す。
   - `onChatNewSession`:
     - `mode == 'group'`: `final delegate = host.groupChatRpcDelegate; if (delegate == null) throwConferenceServiceNotMountedError();`。マウント時は `homeDir` 検証 → `if (delegate.isGroupDiscussionActive(homeDir))` なら `ECONFLICT: GROUP_CHAT_ALREADY_ACTIVE` → `actorManager.resetChatSessions(stateRootDir: homeDir, contextId: ChatTimelineStore.groupStreamContextId, allPersonas: true)` → `ChatTimelineStore(stateRootDir: homeDir).clearStream(ChatTimelineStore.groupStreamContextId)` → `host.removeSessionEntry` → `await delegate.onGroupChatSessionReset(homeDir)` を実行する。
     - `mode == 'single'`: 現行動作を 100% 維持する。
2. **`WorkspaceRpcHandlers.onWorkspaceSwitch`（`workspace_rpc_handlers.dart` L114-142）**:
   - `host.groupChatOrchestrator.isDiscussionActive(previousHome)` の個別分岐を完全削除し、`host.mountedServices` に対する `await service.hasActiveBotHomeJobs(previousHome, activeWorkspaceCwd: host.activeWorkspaceCwd)` ループ＋`host.backgroundJobEngine.hasActiveJobsForAgentHome(previousHome)` のみに一本化する。

---

## 4. `packages/agent_conference` 新設と `ConferenceSystemService`（`REQ-02`）

D-2704: 12 パッケージ目 `packages/agent_conference` 新設・`ConferenceSystemService` Manifest（`serviceId: 'conference'`, `ownedSessionKeyPrefixes: {'chat:group', 'conference:'}`, 2 RPC, `_fm_agent_os/chat_event`）・ライフサイクル・`PersonaUsageGuard`・`SystemEventBus`（`conference.round.*`）配線

### 4.1 パッケージ構成と依存境界

`packages/agent_conference/pubspec.yaml`:
- `resolution: workspace`
- `dependencies`: `agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`, `path` のみ（`agent_kanban`, `agent_shared_board`, `agent_observer`, `agent_growth`, `agent_acp`, `agent_workbench` への依存 **0 件**）。

### 4.2 `ConferenceSystemService` の Manifest・Host ファサード・ガード契約

- **Manifest 定義**:
  - `serviceId`: `'conference'`
  - `version`: `'1.0.0'`
  - `displayName`: `'Multi-Persona Conference & Discussion Protocols'`
  - `description`: `'Multi-persona read-only conference orchestration supporting brainstorm, delphi (anti-anchoring independent synthesis), and debate (proponent/opponent/adjudicator) protocols.'`
  - `whenToUse`: `'Convening an isolated read-only multi-persona conference (`conference_convene`) when trade-offs, design options, or root-cause hypotheses benefit from structured specialist deliberation.'`
  - `ownedSessionKeyPrefixes`: `const <String>{'chat:group', 'conference:'}`
  - `ownedWorkspacePrefixes`: `const <String>{}`
  - `botHomeReadOnlySubpaths`: `const <String>[]`
  - `botHomeWritableExceptions`: `const <String>[]`
  - `usesServiceMaxStepsForOwnedWorkspaces`: `false`
  - `rpcMethods`: `const <String>{AcpMethods.groupChatSend, AcpMethods.groupChatCancel}`（2 ルート。フル構成時 AcpServer 合計 **60 ルート**不変）
  - `rpcNotifications`: `const <String>{AcpNotifications.chatEvent}`
  - `commands`: `[buildConferenceConveneCommandSpec(...)]`（`discoverable` 1 件、`[D-2708]`）
- **Host ファサードとライフサイクル**:
  - `mountWith({required ServiceHostCore core, required ServiceHostWorkspace workspace, required ServiceHostRuntime runtime, required ServiceHostExtensions extensions})`（`onMount(SystemServiceHost host)` から委譲）:
    1. `GroupChatOrchestrator`（人間向け `chat:group` オーケストレータ）と `ConferenceConveneRunner`（エージェント向け `conference:convene:*` ランナー）を初期化する。
    2. `extensions.registerGroupChatRpcDelegate(this)` を登録する。
    3. `extensions.registerPersonaUsageGuard(_checkPersonaInUse)` を登録する。`_checkPersonaInUse` は、指定 `agentHomeDir` で実行中の `chat:group` ラウンドまたは `conference_convene` 実行の参加ペルソナ集合（代表役含む、大文字小文字無視）に `canonicalPersonaId` が含まれている場合、`SyscallError(code: SyscallErrorCode.econflict, reason: 'PERSONA_IN_USE', message: 'Persona "$canonicalPersonaId" is currently participating in an active conference discussion.', recoverable: true)` を返して削除をゼロ副作用で拒否する。
  - `hasActiveBotHomeJobs(String previousAgentHomeDir, {String? activeWorkspaceCwd})`:
    - `orchestrator.isDiscussionActive(previousAgentHomeDir) || conveneRunner.hasActiveRunsForHome(previousAgentHomeDir)` を返す。`true` の場合、`WorkspaceRpcHandlers` が `ECONFLICT: BOT_JOBS_ACTIVE` で Bot Home デタッチを拒否する。
  - `contributeStatus({ManagedActorSession? session})`:
    - `{'serviceStatus': {'conference': {'activeGroupDiscussions': orchestrator.activeDiscussionCount, 'activeConveneRuns': conveneRunner.activeRunCount}}}` を返す。
  - `SystemEventBus`（Plane 3）配信:
    - `core.eventBus`（`ScopedEventBus('conference')`）を通じて、ラウンド開始時に `'conference.round.started'`、終了時に `'conference.round.completed'`（`source: 'group_chat' | 'convene'`, `runId`, `protocol`, `agentHomeDir`, `streamContextId`, `participants`, `speakers`, `botTurnsExecuted`, `maxBotTurns`, `passCount`, `stopReason`, `timestampUtc`）を JSON 互換マップで発行する。
  - `dispose()`:
    - 冪等（`_disposed` ガード）。実行中の全 `chat:group` ラウンドおよび全 `conference_convene` 実行を協調キャンセルし、一時セッション／ストリームを閉じてクリーンアップする。

---

## 5. 既定プロトコル `brainstorm`（旧 `U-01`）100% 後方互換（`REQ-02`）

D-2705: 既定プロトコル `brainstorm`（旧 `U-01`）100% 後方互換オーケストレーション・`extraGroupChatActionHints` 疎結合合成・画像添付＆`VISION_NOT_SUPPORTED` 未読画像インデックス保護

1. **既存全仕様の完全維持**:
   - `protocol` 省略または `protocol: 'brainstorm'` 指定時は、旧 `GroupChatOrchestrator`（`packages/agent_runtime/lib/src/chat/group_chat_orchestrator.dart`）の振る舞いを一切劣化なく再現する：
     - ゼロ副作用事前検証（`GROUP_CHAT_REQUIRES_BOT_HOME`, `INVALID_CONFERENCE_PROTOCOL`［`[D-2706]`］, `INVALID_MAX_BOT_TURNS`［`1..30`、既定 `6`］, `EMPTY_MESSAGE`）。
     - 同一 `agentHomeDir` 重複実行時の `ECONFLICT: GROUP_CHAT_ALREADY_ACTIVE` 拒否と、`interrupt: true` 時の協調キャンセル＆前ラウンド `completion.future` 完了待機。
     - `InlineImageIngestor` + `FileMediaBlobStore` による事前 EXIF 除去＆`chat:group` メディア原子保存（検証失敗時はタイムライン書込 0・イベント送出 0）。
     - `@mention` 抽出（`extractValidMentions`：出現順・自己メンション除外・大文字小文字正規化）＋未指定時の初期話者解決（有効な `defaultResponderPersonaId` ＞ `'default'`）＋連鎖停止時の `rotateParticipantsAfter` ラウンドロビン意思確認。
     - ラウンドロビンターンでの `suppressLeadingPassStream: true` による `[PASS]` 応答のストリーム抑制・タイムライン書込 0 件・`botTurnCount` 非消費・`passCount` 加算・全員 `[PASS]` 時の `converged_all_pass` 自然収束（参加者 1 名時は `single_participant_completed`）。
     - `VISION_NOT_SUPPORTED` 時の非消費スキップ・未指定時のフォールバック話者自動投入・日本語スキップ `system_notice` 記録・`lastCommittedImageIndexByPersona` 非更新による未読画像保護（RV-002 反例 A/B/C すべて維持）。
     - `max_bot_turns_reached` / `cancelled` / `error` 到達時の日本語 `system_notice` タイムライン記録と通知送出、`finally` での `speaking_state(activity: 'idle', personaId: null)` 送出。
2. **他サービス `extraGroupChatActionHints` の疎結合プロンプト注入**:
   - `ActorSessionManager.openOrRestoreSession(..., contextId: 'chat:group')` で開かれた `ManagedActorSession` の `session.bootstrap.extraGroupChatActionHints` には、その時点でマウントされている他 Ring 1 サービス（`kanban` の `KanbanSystemService.kGroupChatHint`、`shared_board` の `SharedBoardSystemService.kGroupChatHint` 等）が `ServiceRegistry.applyContributionsToConfig` で合成済みのヒント配列が保持されている。
   - `GroupChatOrchestrator` は `this.extraGroupChatActionHints`（コンストラクタ注入、単体テスト用）が空でない場合はそれを使用し、空の場合は `session.bootstrap.extraGroupChatActionHints` を参照して `ConferencePrompts` へ渡す。これにより `agent_conference` が `agent_kanban` や `agent_shared_board` を一切 import せずにマウント済みサービスの行動ヒントを自動反映する。

---

## 6. `REQ-01`・`REQ-02` の確認手順（Verification Mapping）

| 対象 REQ | 確認手段・テストファイル | 確認すべき具体的期待結果（証跡区分） |
| :--- | :--- | :--- |
| **REQ-01** | `packages/agent_runtime/test/service_registry_validation_test.dart`<br/>`packages/agent_runtime/test/group_chat_and_rebind_test.dart`<br/>`packages/agent_runtime/test/syscall_catalog_and_access_guard_test.dart`<br/>`packages/agent_acp/test/conference_service_integration_test.dart` | 1. `ServiceRegistry` が `'chat:direct:*'` / `'chat:main'` 衝突を `OWNED_PREFIX_COLLISION` で拒否し、`'chat:group'` / `'conference:'` 所有を受理する（`E1`）。<br/>2. `'chat:group'` と `'conference:*'` セッションの双方（新規作成・スナップショット復元・`workspace_switch` 再束縛）で `/workspace` 完全 Read-Only・他ペルソナ `MEMORY.md`/`journal` 遮断・`groupChatDeniedNames`（`sys_ask_persona` 含む）除外が適用される（`E1`）。<br/>3. `conference` 非マウント時に `chat_history(mode: 'single')` が `isGroupActive: false` で成功し、`mode: 'group'` が `-32602 CONFERENCE_SERVICE_NOT_MOUNTED` で拒否され、アクティブ合議中の `workspace_switch(detachBotHome: true)` が `hasActiveBotHomeJobs` ループのみで `BOT_JOBS_ACTIVE` 拒否される（`E1`, `E3`）。 |
| **REQ-02** | `packages/agent_conference/test/brainstorm_orchestrator_test.dart`<br/>`packages/agent_conference/test/group_chat_image_and_mixed_vision_test.dart`<br/>`packages/agent_conference/test/conference_convene_and_service_test.dart` | 1. `ConferenceSystemService` Manifest が `serviceId: 'conference'`, `ownedSessionKeyPrefixes: {'chat:group', 'conference:'}`, 2 RPC, `chat_event` 通知を宣言し、アクティブ議論中の参加ペルソナ削除を `PersonaUsageGuard`（`PERSONA_IN_USE`）で拒否する（`E1`, `E3`）。<br/>2. `protocol` 省略および `protocol: 'brainstorm'` で `@mention` 連鎖・ラウンドロビン `[PASS]`・`maxBotTurns`・キャンセル／`interrupt`・画像添付＆`VISION_NOT_SUPPORTED` 未読画像保護・`extraGroupChatActionHints` 注入・`_fm_agent_os/chat_event` 送出が 100% 互換動作する（`E1`）。 |
