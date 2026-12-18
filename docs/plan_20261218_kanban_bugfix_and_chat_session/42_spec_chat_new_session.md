# 42. 詳細設計 — 1on1 / グループチャットの新規セッション（42_spec_chat_new_session.md）

- **プラン**: `docs/plan_20261218_kanban_bugfix_and_chat_session/`
- **関連設計 ID**: `[D-2112]`〜`[D-2117]`（定義は `40_specification.md` §2.3）
- **関連 REQ**: `REQ-05`, `REQ-06`

---

## 1. 用語と対象スコープ

| 用語 | 対象ストリーム | セッションキー | 備考 |
| --- | --- | --- | --- |
| Bot 1on1（シングル） | `chat:direct:<personaId>` | `SessionKey(personaId, 'chat:direct:<personaId>')` | Bot モード（`agentHomeDir` あり）。1 ペルソナ分のみリセット |
| グループ | `chat:group` | 各ペルソナの `SessionKey(personaId, 'chat:group')` | Bot モードのみ。全ペルソナのグループ文脈とグループ履歴をリセット |
| Mode A 単一 | `chat:direct:mode_a` | 主セッション（`('mode_a', 'session:<id>')` 等、`sessionId` で指定） | Bot Home なし。既存の主セッションを破棄し、ブリッジが新しい主セッションを開く |

- カード実行セッション（`card:<id>` / `card:<id>:review`）・`task:`・`retro:`・`consult:` は一切対象にしない。
- 1on1 のリセットは対象ペルソナの履歴・スナップショットのみを消し、他ペルソナの 1on1 履歴には触れない。

---

## 2. `_fm_agent_os/chat_new_session` RPC 契約（`[D-2112]`）

- **定数**: `packages/agent_wire/lib/src/acp_protocol_constants.dart` の `AcpMethods` に
  `static const String chatNewSession = '_fm_agent_os/chat_new_session';`
  を追加（`E3-6` の禁止語彙を含まない）。
- **登録**: `packages/agent_acp/lib/src/server/chat_rpc_handlers.dart` の `registerRoutes` に `router.registerRequest(AcpMethods.chatNewSession, onChatNewSession);` を追加。
- **入力**:
  - `mode`: `'single'`（既定）または `'group'`。それ以外は `-32602 Invalid params`（`EINVAL`）。
  - `personaId`: `mode == 'single'` のとき任意。Bot モードでは既存 `chat_history` と同様に `resolveExistingPersonaIdInBotHome(home, raw) ?? raw ?? 'default'` で正規化する。
  - `agentHomeDir`: 任意（`resolveOptionalAgentHomeDir` 相当）。
  - `cwd`: 任意。Mode A では `cwd ?? host.activeWorkspaceCwd` が必要。
  - `sessionId`: Mode A では必須（ブリッジの主セッション ID）。Bot モードでは任意（未指定なら scope 解決に利用しない）。
- **出力（成功）**:
  ```json
  {
    "ok": true,
    "mode": "single",
    "personaId": "implementer",
    "streamContextId": "chat:direct:implementer",
    "evictedSessionIds": ["sess_3_abcd"],
    "deletedSnapshotCount": 1,
    "clearedTimeline": true,
    "requiresPrimaryReopen": false
  }
  ```
  グループの場合は `personaId: null`, `streamContextId: "chat:group"`, `requiresPrimaryReopen: false`。Mode A の場合は `mode: "single"`, `streamContextId: "chat:direct:mode_a"`, `requiresPrimaryReopen: true`。
- **エラー（副作用ゼロ）**:
  - `EINVAL: GROUP_CHAT_REQUIRES_BOT_HOME`（group で Bot Home なし）
  - `EINVAL: CHAT_HOME_OR_CWD_REQUIRED` 等（Mode A で cwd 不明）
  - `EINVAL: CHAT_SESSION_ID_REQUIRED`（Mode A で sessionId なし）
  - `ECONFLICT: CHAT_PROMPT_ACTIVE`（対象 1on1 / Mode A セッションのいずれかが `isPromptActive` または子プロセス実行中）
  - `ECONFLICT: GROUP_CHAT_ALREADY_ACTIVE`（`GroupChatOrchestrator.isDiscussionActive(home)`）
  - `ENOENT: PERSONA_NOT_FOUND` 等は既存 `chat_history` と同様に厳格にしすぎない（存在しない persona は `default` フォールバックまたは raw を使用。既存挙動と整合させる）。

---

## 3. `ActorSessionManager` リセット設計（`[D-2113]` / `[D-2114]` / `[D-2115]`）

### 3.1 追加する API（案）

`packages/agent_runtime/lib/src/actor_session_manager.dart`:

```dart
class ChatSessionResetResult {
  final List<String> evictedSessionIds;
  final int deletedSnapshotCount;
  final bool matchedActiveSession;
}

Future<SyscallResult<ChatSessionResetResult>> resetChatSessions({
  required String stateRootDir,
  required String contextId,
  String? personaId,
  bool allPersonas = false,
}) async { ... }

Future<SyscallResult<ChatSessionResetResult>> resetChatSessionBySessionId({
  required String sessionId,
  required String stateRootDir,
}) async { ... }
```

- 命名に `kanban` / `board` を含めない（`E3-6` 維持）。チャット機能の一般 API とする。
- 状態ルート比較は `WorkspaceScopedRegistry.normalizePathKey(stateRootDir)` を使い、Windows の大文字小文字差を吸収する。
- `allPersonas == false`: `personaId` 必須。`_activeById.values` から `stateRootDir` 一致かつ `session.sessionKey.contextId == contextId` かつ `session.sessionKey.personaId == personaId` を抽出。
- `allPersonas == true`: `stateRootDir` 一致かつ `session.sessionKey.contextId == contextId` の全アクティブセッションを抽出（グループは `contextId = 'chat:group'`）。
- **実行中ガード**: 抽出した全セッションについて `session.isPromptActive || session.activeChildCount > 0` を検査し、1 件でも該当すれば **何も変更せず** `SyscallResult.failure(SyscallError(code: econflict, reason: 'CHAT_PROMPT_ACTIVE', message: '...', recoverable: true, details: {'sessionIds': [...], 'personas': [...]}))` を返す。
- **処理順序（`[D-2120]` と統一）**: ①入力検証・実行中ガード → ②アクティブセッションの unregister/dispose → ③スナップショット削除 → ④タイムライン削除 → ⑤ACP セッション登録除去 → ⑥成功応答。`resetChatSessions` / `resetChatSessionBySessionId` は ①〜③ を担当し、`ChatRpcHandlers` が ④〜⑤ を行う。
- **破棄**: 検査通過後、各セッションについて `await jobScheduler.onSessionEndedOrEvicted(session.sessionId)` → `_unregisterActive(session)` → `await session.bootstrap.dispose()`。`_evictedStateRootBySessionId` には追加しない（完全リセットのため再ロード対象にしない）。
- **スナップショット削除**:
  - 単一: `SessionSnapshotStore(stateRootDir: stateRootDir).deleteBySessionKey(SessionKey(personaId: personaId, contextId: contextId))`。アクティブセッションが無くてもファイルが残っていれば削除する。
  - グループ（全ペルソナ）: `SessionSnapshotStore` に追加する `deleteByContextId(contextId)`（または `listIndex()` + `deleteBySessionKey` ループ）で `canonicalKey` が `::$contextId` で終わる全スナップショットを削除する。`SessionKey.canonicalKey` は `<personaId>::<contextId>` 形式なので、`chat:group` では `endsWith('::chat:group')` で判定できる。persona ID に `::` を含む可能性は低いが、安全のため `listIndex()` の `canonicalKey` から `contextId` 部分を正規化して照合する。
- **Mode A の sessionId 指定**: `resetChatSessionBySessionId` は `getActiveById(sessionId)` でアクティブセッションを探し、無ければ `_evictedStateRootBySessionId` 等からスナップショット所在を探して `SessionSnapshotStore.deleteBySessionId(sessionId)` を試みる。アクティブなら `isPromptActive || activeChildCount > 0` を検査し、問題なければ `_unregisterActive` / `dispose` する。`SessionSnapshotStore.deleteBySessionId` は index の `bySessionId` / `entries` から stem を引いて削除する（追加実装）。
- **冪等性**: 対象が 0 件でも成功し `evictedSessionIds: []`, `deletedSnapshotCount: 0` を返す。`deleteBySessionKey` 等は不存在でも例外にしない。

### 3.2 グループ実行中ガード（`[D-2114]`）

`ChatRpcHandlers.onChatNewSession` の `mode == 'group'` 分岐で、`host.groupChatOrchestrator.isDiscussionActive(home)` を先に確認し、true なら `ECONFLICT: GROUP_CHAT_ALREADY_ACTIVE` を投げる（`throwSyscallRpcError` 等で data.code/reason を設定）。`cancelActiveDiscussion` は呼ばない（ユーザーが先に停止する）。その後 `resetChatSessions(stateRootDir: home, contextId: 'chat:group', allPersonas: true)` を呼ぶ。各ペルソナのグループセッションが `isPromptActive` の場合は `CHAT_PROMPT_ACTIVE` を返す（通常はオーケストレータの実行中判定で先に拒否されるが、防御的に二重確認）。

### 3.3 Mode A 主セッション再オープン（`[D-2115]`）

- `ChatRpcHandlers.onChatNewSession` の Bot Home なし `mode: 'single'`:
  1. `cwd = reader.optionalNonEmptyString('cwd') ?? host.activeWorkspaceCwd` を解決。無ければ `EINVAL: CHAT_HOME_OR_CWD_REQUIRED`。
  2. `sessionId = reader.optionalNonEmptyString('sessionId')` が無ければ `EINVAL: CHAT_SESSION_ID_REQUIRED`。
  3. `resetChatSessionBySessionId(sessionId: sessionId, stateRootDir: cwd)` を実行（実行中なら `CHAT_PROMPT_ACTIVE` で副作用ゼロ）。
  4. `ChatTimelineStore(stateRootDir: cwd).clearStream('chat:direct:mode_a')`。
  5. `await host.removeSessionEntry(sessionId)` で ACP セッション登録を除去（`resetChatSessions` が返した evicted ID に対しても同様に呼ぶ）。
  6. `{ok:true, mode:'single', streamContextId:'chat:direct:mode_a', evictedSessionIds:[sessionId], deletedSnapshotCount, clearedTimeline:true, requiresPrimaryReopen:true}` を返す。
- ブリッジ側の `BridgeChatWorkspaceRpcClient.newChatSession` が `requiresPrimaryReopen == true` の場合、`BridgeActorSessionPool.reopenPrimarySessionForNewSession()`（新設、または既存 `reopenPrimarySessionAfterModeSwitch` の Mode A 経路を共通化）を呼ぶ:
  - `session/new` を `cwd`・`mcpServers`・`_meta.maxContextTokens`（persona/contextId なし）で送信する。`openOrRestoreSession` は explicit context なしのため新規セッションを作成する。
  - 返却の `sessionId` / `configOptions` / `_meta.runPhase` を `_state` に反映し、`_state.primaryRunPhase = 'task'`, `_state.needsBootstrap = false` とする。
  - `_actorBySessionId[newSid] = {personaId: 'mode_a', contextId: 'chat:direct:mode_a', runPhase: 'task'}` を登録し、旧 sessionId のエントリを削除する。`_sessionsByActorKey` には Mode A では登録しない（既存 `connect()` と同じ）。
  - 新 `sessionId` を返却 JSON に含める。

---

## 4. ワークベンチ HTTP・ブリッジ設計（`[D-2116]`）

### 4.1 HTTP ルート

`packages/agent_workbench/lib/src/server/kanban_chat_workspace_routes.dart` に追加:

```dart
router.registerPost('/api/chat/new_session', (ctx) {
  final mode = (ctx.body.optionalString('mode') ?? 'single').trim().toLowerCase();
  if (mode != 'single' && mode != 'group') {
    throw FormatException(
      'Invalid field "mode": "$mode". Expected "single" or "group".',
    );
  }
  return ctx.bridge.newChatSession(
    mode: mode,
    personaId: ctx.body.optionalString('personaId'),
  );
});
```

- ルート数は 50 → 52（GET 10 + POST 42: 既存 40 POST に `/api/board/dispatch` と `/api/chat/new_session` の 2 本を追加）。`bridge_router_and_server_routes_test.dart` の集合と件数、`kanban_workbench_server_test.dart` の CSRF 対象 POST 配列へ追加する。
- CSRF・Origin 検証は `KanbanServer` が全 `/api/*` に一律適用するため追加実装不要（回帰テストで確認）。

### 4.2 `BridgeChatWorkspaceRpcClient.newChatSession`

`packages/agent_workbench/lib/src/bridge/bridge_chat_workspace_rpc_client.dart` に追加:

- 共通: `_state.requireSessionId()` で `sessionId` を取得。
- `mode == 'group'`:
  - `_state.isBotMode` でない場合は `WireJsonRpcException(invalidParams, ... data: {code:'EINVAL', reason:'GROUP_CHAT_REQUIRES_BOT_HOME'})` を投げる（または daemon へ送って同エラーを受ける。ブリッジ事前ガードでもよい）。
  - `_state.peer.sendRequest(AcpMethods.chatNewSession, {sessionId, agentHomeDir: botHome, cwd, mode: 'group'})`。
  - 成功後 `_sessionPool.evictActorSessionsByContext('chat:group')`、`_state.isGroupChatActive = false`。
- `mode == 'single' && _state.isBotMode`:
  - `persona = (targetPersonaId.trim().isNotEmpty) ? targetPersonaId.trim() : 'default'`。
  - RPC に `{sessionId, agentHomeDir: botHome, cwd, mode: 'single', personaId: persona}`。
  - 成功後 `_sessionPool.evictActorSession(persona, 'chat:direct:$persona')`。
- `mode == 'single' && !_state.isBotMode`:
  - `_state.isGroupChatActive` は false。`_runQueue.hasActiveRun || _runQueue.queuedRunCount > 0` ならば `WireJsonRpcException`（内部エラーまたは `-32602`、`data: {code:'ECONFLICT', reason:'CHAT_PROMPT_ACTIVE', message:'...'}`）を投げ、RPC を送らない。HTTP マッパーが reason を 409 に変換する。
  - RPC に `{sessionId, cwd, mode: 'single'}`。
  - 成功後 `await _sessionPool.reopenPrimarySessionForNewSession()`。返却に新 `sessionId` を入れる。
- 返却マップは RPC 応答をそのまま返しつつ、Mode A では `sessionId` を新主セッション ID に差し替える。

### 4.3 `BridgeActorSessionPool` 追加メソッド

`packages/agent_workbench/lib/src/bridge/bridge_actor_session_pool.dart`:

- `String? evictActorSession(String personaId, String contextId)`:
  - `key = actorKey(personaId, contextId)` を `_sessionsByActorKey.remove` し、旧 sessionId の `_actorBySessionId` エントリを削除して旧 sessionId を返す。`_openingActorSessions` に進行中があれば完了を待つか、完了後に再登録されないよう注意（UI 操作は通常 idle 時。実装では removal を記録し、進行中の `ensureActorSession` 完了時にキャッシュへ戻さないチェックを入れるのが安全）。
- `List<String> evictActorSessionsByContext(String contextId)`:
  - `_sessionsByActorKey` からキーが `::$contextId` で終わるものを除去し、対応する `_actorBySessionId` を削除して旧 sessionId 一覧を返す。
- `Future<String?> reopenPrimarySessionForNewSession()`:
  - Mode A 用（Bot モードでは使用しない）。`session/new` を `cwd`, `mcpServers`, `_meta: {maxContextTokens?}`（persona/contextId なし）で送信し、新 `sessionId` を `_state.sessionId` に設定、`applyConfigOptions`、`primaryRunPhase='task'`、`needsBootstrap=false`、`_actorBySessionId` 更新（旧主セッション ID のエントリ削除）を行い、新 sessionId を返す。
  - 既存 `reopenPrimarySessionAfterModeSwitch` と重複する処理は private ヘルパへ抽出して共有してよい。

### 4.4 `KanbanAcpBridge` ファサード

`packages/agent_workbench/lib/src/kanban_acp_bridge.dart` に `Future<Map<String, dynamic>> newChatSession({required String mode, String? personaId}) => _chatWorkspaceRpc.newChatSession(mode: mode, personaId: personaId);` を追加する（既存 `sendChatPrompt` 等と同じ配置）。

### 4.5 エラー写像

`packages/agent_workbench/lib/src/server/kanban_api_router.dart` の `KanbanRpcErrorStatusMapper.conflictReasons` に `CHAT_PROMPT_ACTIVE` と `CARD_NOT_READY` を追加する。`MISSING_ASSIGNEE_PERSONA` は `data.code == 'EINVAL'` により 400（invalidParams）になる。`group` の `GROUP_CHAT_ALREADY_ACTIVE` は既存どおり 409。

---

## 5. Web UI 設計（`[D-2117]`）

### 5.1 ボタン配置

`packages/agent_workbench/web/index.html` のチャットヘッダー（`.pane-header.chat-mode-header`）にボタンを追加する:

```html
<button id="btn-chat-new-session" type="button" class="subtle small" title="現在の会話履歴とセッション文脈をリセットして新しいセッションを開始">
  新しいセッション
</button>
```

- 既存タブ（`tab-chat-single` / `tab-chat-group`）と `chat-stream-badge` の近くに配置する。新規 CSS が不要なら `styles.css` は変更しない（変更する場合も 10 ファイル構成内）。
- `renderCenterChat()` で `btn-chat-new-session.disabled = (activeChatMode === 'group' && !state.botMode)` とし、無効時は title を「グループチャットには Bot フォルダの接続が必要です」に変更する。

### 5.2 クリックハンドラ（`08_ws_and_init.js`）

```js
document.getElementById('btn-chat-new-session')?.addEventListener('click', () => {
  startNewChatSession();
});
```

### 5.3 `startNewChatSession()`（`04_pane_center_chat.js`）

```js
async function startNewChatSession() {
  if (activeChatMode === 'group' && !state.botMode) {
    showToast('グループチャットには Bot フォルダの接続が必要です', 'error');
    return;
  }
  const ok = window.confirm(
    '現在の会話履歴とセッション文脈をリセットして新しいセッションを開始します。よろしいですか？'
  );
  if (!ok) return;

  const btn = document.getElementById('btn-chat-new-session');
  if (btn) btn.disabled = true;
  const mode = activeChatMode === 'group' ? 'group' : 'single';
  const targetPid = state.botMode ? (selectedPersonaId || 'default') : 'mode_a';
  const payload = { mode };
  if (mode === 'single' && state.botMode) payload.personaId = targetPid;
  try {
    const res = await api('/api/chat/new_session', 'POST', payload);
    if (mode === 'group') {
      timelinesByStreamKey.delete('chat:group');
      clearBubblesForStreamPrefix('chat:group::');
      clearAllGroupChatActivity();
      groupChatRunning = false;
      groupTurnCurrent = 0;
      state.activeGroupChat = false;
    } else {
      const streamKey = currentChatStreamKey();
      timelinesByStreamKey.delete(streamKey);
      clearBubblesForStreamPrefix(streamKey + '::');
      clearPersonaChatActivity(targetPid);
    }
    renderLeftBotList();
    renderCenterChat();
    await refreshActiveChatHistory();
    scheduleStateOnlyRefresh();
    showToast('新しいセッションを開始しました', 'ok');
  } catch (err) {
    if (err && (err.reason === 'CHAT_PROMPT_ACTIVE' || err.reason === 'GROUP_CHAT_ALREADY_ACTIVE')) {
      showToast('実行中のため新しいセッションを開始できません。先にキャンセルしてください', 'error');
    } else {
      showToast('新しいセッション開始エラー: ' + ((err && err.message) || String(err)), 'error');
    }
  } finally {
    renderCenterChat();
  }
}
```

- `clearBubblesForStreamPrefix(prefix)` は `streamingBubbleByKey` のキーで `prefix` から始まるものを削除するヘルパ（`01_state_and_api.js` または `04_pane_center_chat.js` に追加）。
- `refreshActiveChatHistory()` は成功後にサーバーから空の `entries` を取得して `timelinesByStreamKey` を空配列に更新する。`groupChatRunning` は履歴応答の `isGroupActive` でも更新されるが、明示的に false にしておく。
- `state.activeGroupChat` は WS `snapshot` の値や `handleChatEvent` でも更新されるが、ローカル表示の即時整合のため false にし、`scheduleStateOnlyRefresh()` でサーバー状態を再取得する。
- 失敗時は `timelinesByStreamKey` / `streamingBubbleByKey` / 作業中表示を変更しない。
- `window.confirm` は CSP `script-src 'self' 'unsafe-inline'` の範囲で動作し、外部 URL を含まない。UI テストの禁止パターン（`innerHTML` / インライン `on*=`）には該当しない。
- 既存の `btn-chat-new-session` はインラインイベント属性を持たず、`08_ws_and_init.js` で `addEventListener` する。

---

## 6. 失敗・状態失効の詳細（`[D-2120]`）

- **実行中拒否**: `ChatRpcHandlers` は対象セッション／グループの実行中を `resetChatSessions` または `GroupChatOrchestrator.isDiscussionActive` で確認し、1 件でも該当すれば `ECONFLICT` を返す。`ActorSessionManager` は検査を全対象に対して行ってから破棄する。拒否時は履歴・スナップショット・セッション・ACP 登録・UI キャッシュを変更しない。
- **途中失敗**: タイムライン削除は `ChatTimelineStore.clearStream`（対象ファイル不存在は no-op）、スナップショット削除は `deleteBySessionKey` / `deleteByContextId`（不存在は false/0 件）。IO エラー時は例外を `EIO` 系に変換して返し、再実行可能にする。再実行時は既に消えた対象をスキップして収束する。
- **ACP セッション登録**: 破棄した sessionId すべてについて `host.removeSessionEntry(evictedId)` を呼ぶ（`workspace_rpc_handlers.dart` の既存パターンと同じ）。これにより `AcpServer._sessions` の古いイベント購読が残らない。
- **ブリッジキャッシュ**: Bot 1on1/グループは成功後にプールから該当マッピングを削除する。削除しないと次回送信が旧 sessionId を再利用し、daemon 側で破棄済みのため失敗する。Mode A は新主セッション ID へ差し替える。
- **UI キャッシュ**: 成功応答時のみ対象ストリームのキャッシュをクリアする。Mode A の新 `sessionId` は `scheduleStateOnlyRefresh()` で `/api/state` から再取得される。

---

## 7. テスト計画（`REQ-05`, `REQ-06`）

| 層 | テストファイル（新規/更新） | 検証内容 |
| --- | --- | --- |
| `agent_drivers` | `packages/agent_drivers/test/renewal_stores_and_browser_test.dart` または新規 `session_snapshot_delete_test.dart` | `deleteByContextId` / `deleteBySessionId` の削除・index 更新・不存在時冪等 |
| `agent_runtime` | 新規 `packages/agent_runtime/test/actor_session_chat_reset_test.dart` | 単一リセット、グループ全ペルソナリセット、他ペルソナ不干渉、実行中拒否・副作用ゼロ、冪等、sessionId 指定リセット |
| `agent_acp` | 新規 `packages/agent_acp/test/chat_new_session_rpc_test.dart`（または `acp_renewal_rpc_test.dart` へ追加） | 実 `AcpServer` + in-memory peer で Bot 1on1 / グループ / 実行中拒否 / グループ実行中拒否 / Mode A リセットと `requiresPrimaryReopen`、履歴空・スナップショット削除・次回送信で新セッション |
| `agent_workbench` サーバー | 新規 `kanban_dispatch_and_chat_session_server_test.dart`＋`bridge_router_and_server_routes_test.dart` / `kanban_workbench_server_test.dart` / `kanban_renewal_server_api_test.dart` | `/api/chat/new_session` ルーティング、RPC パラメータ、プール無効化、Mode A 再オープン、409 写像、CSRF、ルート数 52 |
| `agent_workbench` UI | 新規 `kanban_dispatch_and_chat_session_ui_test.dart`＋`kanban_workbench_ui_test.dart` | `btn-chat-new-session`、確認、`/api/chat/new_session`、キャッシュクリア、エラー文言、ボタン無効条件、既存アンカー回帰 |
| E2 | 実 daemon / `acp_kanban_app` 観測 | 1on1・グループで履歴作成→新規セッション→空履歴＋次発言が新文脈、実行中拒否で履歴保持 |
