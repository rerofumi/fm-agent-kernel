# 42. 詳細設計 — カンバン明示ディスパッチ・エラー表示・滞留防止（42_spec_kanban_dispatch_and_ui.md）

- **プラン**: `docs/plan_20261218_kanban_bugfix_and_chat_session/`
- **関連設計 ID**: `[D-2101]`〜`[D-2108]`（定義は `40_specification.md` §2.1）
- **関連 REQ**: `REQ-01`, `REQ-02`, `REQ-03`

---

## 1. `board_dispatch` 契約（`[D-2101]` / `[D-2102]` / `[D-2103]`）

### 1.1 レイヤー配線

| 層 | 変更 | 根拠 |
| --- | --- | --- |
| `agent_kanban` 定数 | `KanbanRpcMethods.boardDispatch = '_fm_agent_os/board_dispatch'` を追加（`packages/agent_kanban/lib/src/wire/kanban_rpc_constants.dart`） | 既存 14 board methods と同じ命名 |
| `agent_kanban` RPC | `BoardWorkflowRpcHandlers.onBoardDispatch` を追加し、`BoardRpcHandlers.register` で `KanbanRpcMethods.boardDispatch` に登録（14 → 15 board methods） | `board_transition` 等と同じ解決・エラー写像 |
| `agent_kanban` ドメイン | `BoardCoordinator.dispatchCard` と結果型（例: `BoardCardDispatchOutcome { card, dispatched, alreadyActive }`）を追加 | 既存 `dispatchNextReadyCard` の知見を再利用 |
| `agent_kanban` 実行 | `BoardEventBusRunner.isCardQueued(String cardId)` を追加 | キュー済み重複防止 |
| `agent_workbench` 定数 | `WorkbenchKanbanMethods.boardDispatch = '_fm_agent_os/board_dispatch'` を追加（`kanban_wire_constants.dart`） | `E3-4` のため文字列定数を 1:1 同期 |
| `agent_workbench` ブリッジ | `BridgeBoardRpcClient.dispatchBoardCard({cardId, originChatContextId?, originPersonaId?})`、`KanbanAcpBridge.dispatchBoardCard` を追加 | 既存 `transitionBoardCard` と同じ payload 規約 |
| `agent_workbench` HTTP | `POST /api/board/dispatch` を `registerKanbanBoardRoutes` に追加。`cardId`（`cardId`/`taskId` フォールバック）必須、`originChatContextId` / `originPersonaId` 任意 | 既存 `/api/board/transition` と同じバリデーション |

### 1.2 `BoardCoordinator.dispatchCard` の判定表

`dispatchCard({required String cardId, String? originChatContextId, String? originPersonaId})` は `ledger.getCard(cardId)` から順に判定する。`eventBus.isCardActive` は実装・レビュー双方のアクティブ実行を含む既存 API、`eventBus.isCardQueued(cardId)` は新設。

| 順 | 条件 | 結果 | 副作用 |
| --- | --- | --- | --- |
| 1 | `card == null` | `ENOENT: CARD_NOT_FOUND` | なし |
| 2 | `isCardActive(cardId) || isCardReviewActive(cardId) || isCardQueued(cardId) || card.state == BoardCardState.inProgress` | 成功 `{card, dispatched: false, alreadyActive: true}`（冪等 no-op） | なし（可能なら最新カードを返すのみ） |
| 3 | `card.state != BoardCardState.ready` | `ECONFLICT: CARD_NOT_READY`（`Card "<id>" is in state "<state>", not "ready".`） | なし |
| 4 | `isBotMode && (card.assigneePersonaId == null \|\| trim().isEmpty)` | `EINVAL: MISSING_ASSIGNEE_PERSONA` | なし |
| 5 | `ledger.unmetDependencyCardIds(cardId).isNotEmpty` | `ECONFLICT: UNMET_CARD_DEPENDENCIES`（`details: {cardId, unmetDependencyCardIds}`） | なし |
| 6 | `card.hasConflicts` | `ECONFLICT: CARD_HAS_CONFLICTS`（`details: {cardId, conflictedFiles}`） | なし |
| 7 | `_actorSessionManager == null` | `EIO: BOARD_COORDINATOR_UNAVAILABLE`（`recoverable: false`） | なし |
| 8 | 成功。`originChatContextId` が非空かつ `card.originChatContextId` が未設定なら `ledger.updateCard(..., actorType: system, actorId: 'board_coordinator')` で 1 回だけ更新 | 成功 `{card: updated, dispatched: true, alreadyActive: false}` | `origin` 更新（必要な場合）＋ `enqueueAutoDispatch(cardId)` 1 回 |

補足:
- 判定 2 を判定 3 より先に行うことで、`in_progress` の再ディスパッチは QA 必須ケース「no-op」を満たす。`blocked` / `done` / `conflict` / `paused` / `review` / `needs_input` / `failed` は判定 2 に該当しない限り `CARD_NOT_READY` となる。
- `enqueueAutoDispatch` は非同期着火であり、RPC 応答時点の `card.state` は `ready` のままになり得る（既存 `board_transition(toState: 'ready')` と同じ）。`in_progress` への遷移は `BoardImplementationRunner` の開始時に行われるため、受入テストは `coordinator.waitForIdle()` 後に確認する。
- `BoardEventBusRunner._queuedCardEvents` は private のため、`isCardQueued` は `bool isCardQueued(String cardId) => _queuedCardEvents.any((t) => t.cardId == cardId);` として公開する。`BoardCoordinator` から `eventBus.isCardQueued` を参照する。
- RPC ハンドラのエラーは既存 `throwSyscallRpcError(error, mapEnoentToInvalidParams: true)` を通す。`CARD_NOT_FOUND` は `ENOENT` のため `-32602` かつ HTTP 404、`CARD_NOT_READY` 等の `ECONFLICT` は `-32000` かつ HTTP 409、`MISSING_ASSIGNEE_PERSONA` の `EINVAL` は `-32602` かつ HTTP 400 になる（`KanbanRpcErrorStatusMapper` に `CARD_NOT_READY` を追加）。
- `BoardRpcHandlers` のコメント「all 14 board_*」を 15 に更新する。

### 1.3 応答 JSON（`_fm_agent_os/board_dispatch`）

```json
{
  "card": { "cardId": "card_01", "state": "ready", "assigneePersonaId": "implementer", "...": "..." },
  "dispatched": true,
  "alreadyActive": false
}
```

`card` は `BoardRpcCommon.cardJson(coordinator, outcome.card)`（`BoardCard.toJson()` ＋ `unmetDependencyCardIds`）でシリアライズする。`alreadyActive: true` の場合は `dispatched: false`。

---

## 2. UI 状態別開始ルーティング（`[D-2104]`）

### 2.1 `startOrResumeCard` の変更仕様

`packages/agent_workbench/web/js/05_pane_right_kanban.js` の `startOrResumeCard(card)` を次のように変更する（Bot モードのみ。Mode A は既存 `/api/cards/run` を維持）:

```js
const st = String(card.rawState || card.state || '').toLowerCase();
if (state.botMode) {
  const origin = {
    originChatContextId: currentChatStreamKey(),
    originPersonaId: selectedPersonaId
  };
  if (st === 'ready') {
    await api('/api/board/dispatch', 'POST', { cardId: cid, ...origin });
  } else if (st === 'paused') {
    await api('/api/board/transition', 'POST', {
      cardId: cid,
      toState: 'in_progress',
      actorType: 'human',
      ...origin,
      reasoningEffort: card.assignedReasoningEffort || undefined
    });
  } else {
    // backlog / failed / blocked / todo 等（ready 以外の開始可能状態）
    await api('/api/board/transition', 'POST', {
      cardId: cid,
      toState: 'ready',
      actorType: 'human',
      ...origin,
      reasoningEffort: card.assignedReasoningEffort || undefined
    });
  }
} else {
  await api('/api/cards/run', 'POST', {
    taskId: cid,
    prompt: card.description || card.title,
    model: card.assignedModel || undefined,
    reasoningEffort: card.assignedReasoningEffort || undefined
  });
}
```

- `reasoningEffort: card.assignedReasoningEffort || undefined` の既存 UI テスト（`kanban_workbench_ui_test.dart` の出現回数 ≥2）を維持するため、`startOrResumeCard` の Bot モード分岐内に 1 箇所、Mode A 分岐内に 1 箇所を残す構造にする（または意図的変更としてテストを更新する）。
- ドラッグ＆ドロップ（`Ready` レーンへドロップ時）とカード詳細ダイアログの「実行開始」も同じ `startOrResumeCard` を呼ぶため自動的に新ルーティングになる。
- ボタン表示条件（`backlog`/`ready`/`paused`/`todo`）は既存を維持する。`blocked`/`failed` はボタン表示対象外だが、ドラッグ＆ドロップ等で `startOrResumeCard` が呼ばれた場合は上記 `else` 分岐で `toState: 'ready'` を送る（状態機械の許可遷移に従い、依存未充足等は daemon が拒否する）。
- エラー時は `[D-2105]` の共通文言解決を使い、`showKanbanErrorBanner(...)` と `showToast(...)` を呼ぶ。`err.status === 409` による一律判定は削除する。
- `04_pane_center_chat.js` の「次の Ready タスクを開始」ボタン（`findNextReadyCard()` が返すカードは `canonicalLaneForCard === 'ready'` のため、Bot モードでは `st === 'ready'` になり得る）は、Bot モードでは `/api/board/dispatch` を呼ぶ（Mode A は既存どおり `/api/board/transition` または `/api/cards/run` の既存挙動を維持）。エラー時も共通文言解決＋トーストを使う。
- `showKanbanErrorBanner` のメッセージには `cid` と解決済み理由を含める（例: `resolveBoardActionErrorMessage(err, { cardId: cid, action: 'start' })`）。

---

## 3. UI エラー文言解決（`[D-2105]`）

### 3.1 関数仕様

`packages/agent_workbench/web/js/01_state_and_api.js` に以下を追加する。

```js
const BOARD_ACTION_REASON_MESSAGES = {
  UNMET_CARD_DEPENDENCIES: '依存未充足により開始できません',
  INVALID_BOARD_TRANSITION: '現在の状態からは遷移できません',
  CARD_NOT_READY: 'カードが Ready 状態ではないため開始できません',
  CARD_HAS_CONFLICTS: '未解消のコンフリクトがあるため操作できません',
  CARD_ACTIVE: 'このカードは現在実行中です',
  CARD_IS_ACTIVE: 'このカードは現在実行中です',
  MISSING_ASSIGNEE_PERSONA: '担当ペルソナが未設定のため開始できません',
  MISSING_REVIEWER_PERSONA: '独立レビュアーが未設定のため実行できません',
  SEGREGATION_OF_DUTIES_VIOLATION: '職務分掌違反のため操作できません',
  CARD_NOT_FOUND: 'カードが見つかりません',
  CARD_NOT_IN_REVIEW: 'カードが Review 状態ではありません',
  CARD_REVIEW_ALREADY_ACTIVE: 'このカードは自動レビュー実行中です',
  CARD_NOT_AWAITING_INPUT: 'このカードは回答待ちではありません',
  EMPTY_REWORK_COMMENT: '差し戻し理由を入力してください',
  EMPTY_ANSWER: '回答を入力してください',
  CARD_ALREADY_EXISTS: '同じ ID のカードが既に存在します',
  INVALID_CARD_TITLE: 'カードタイトルが不正です',
  INVALID_CARD_ID: 'カード ID が不正です',
  INVALID_CARD_STATE: 'カード状態が不正です',
  INVALID_CARD_LIMITS: 'カード上限値が不正です',
  INVALID_CARD_BUDGET: 'カード予算が不正です',
  INVALID_ARGS: '入力内容が不正です'
};
```

`resolveBoardActionErrorMessage(err, opts)` は `err && err.reason` を主キーとし、上表に一致すれば「<個別文言> (<cardId>): <err.message>」、未知 reason は「カード操作に失敗しました (<reason>): <message>」を返す。reason が無い場合は `err.message` または `Status <status>` を返す。`UNMET_CARD_DEPENDENCIES` のときは `err.data.unmetDependencyCardIds` があれば従来どおり未完了先行カード一覧を付記する（`api()` が既に `err.message` に付記している場合は重複しないよう調整）。

- 呼び出し箇所: `05_pane_right_kanban.js` の `startOrResumeCard`、`openCardEditorDialog`/`renderCardEditorGovernance` の開始・承認・差し戻し・レビュー操作、`04_pane_center_chat.js` の次 Ready 開始・承認・差し戻し等の `catch (err)`。少なくとも開始導線は必須、その他は共通関数へ寄せられる箇所を置き換える。
- 既知 reason は `packages/agent_kanban/lib/src/` の実コード返却値と最終照合する（`00_source_board.md` §2.3）。
- テストは既存の UI 静的文字列テスト方式に合わせ、上表の各 reason キーと個別文言、`err.status === 409` の孤立判定が無いこと、共通関数経由で `showKanbanErrorBanner` が呼ばれることを検証する。

---

## 4. 作成時ガードと UI 事前検証（`[D-2106]` / `[D-2107]`）

### 4.1 `CardCrudService.createTaskOrCard`

- 既存の実コード順序を確認済み: `validateDependencyGraph` → `effectiveState` 決定 → 未充足依存チェック（`UNMET_CARD_DEPENDENCIES`）→ target 解決・workspace 確保 → カード保存。
- **挿入位置（優先順位を確定）**: `cleanAssignee` / `cleanReviewer` と SOD 検証の後、`effectiveState` 決定後の **既存の未充足依存チェックの直後**（workspace 確保・カード保存より前）にガードを置く。これにより、Bot モードで `autoStart: true`・担当未設定・依存未充足が同時に成立する場合は、既存どおり `ECONFLICT: UNMET_CARD_DEPENDENCIES` を優先して返す（既存テスト `board_card_dependencies_test.dart` / `acp_board_mainline_integration_rpc_test.dart` の期待を維持する）。依存が充足している場合に限り `MISSING_ASSIGNEE_PERSONA` を返す。
- 条件: `_stateStore.store.isBotMode && autoStart && effectiveState == BoardCardState.ready && (cleanAssignee == null || cleanAssignee.isEmpty)`（`initialState: ready` のみの明示作成は既存テスト・状態機械検証を維持するため対象外）。
- 返却: `SyscallResult.failure(SyscallError(code: SyscallErrorCode.einval, reason: 'MISSING_ASSIGNEE_PERSONA', message: 'Bot mode cards cannot be created in "ready" without assigneePersonaId. Specify an assignee or create in "backlog".', recoverable: true))`。
- 効果: `createCard` / `createTaskOrCard` の全経路（`board_create`、`sys_dispatch_card`、`batch_create` の各項目）に一元的に適用される。workspace 確保・カード保存・イベント emit は行われない。Mode A（`isBotMode == false`）は対象外。
- `batchCreateCards` は項目ごとに `createCard` を呼ぶためガードが効く。事前の Phase 1 依存チェックと合わせ、失敗時は既存の補償ロールバックで作成済み項目を戻す。
- `board_crud_rpc_handlers.dart` の `onBoardCreate` は `autoStarted` の計算を既存のまま（成功時のみ到達するため、Bot モード担当未設定は上記エラーで返る）。

### 4.2 UI 作成ダイアログ

- `validateCardEditorSegregation()`（`05_pane_right_kanban.js`）に以下を追加する:
  - 編集モード（`cardEditorMode === 'edit'`）は対象外。
  - `state.botMode && autoStartChecked && !assignee` の場合、`ce-validation-warn` に「Bot モードで『作成と同時に実行開始』を使うには担当プロファイル (Assignee) を選択してください。」を表示し `false` を返す。
- 追加で `ce-autostart` の `change` イベント（`08_ws_and_init.js`）にも `validateCardEditorSegregation()` を結線する。
- `submitCardEditorForm()` の先頭で `if (!validateCardEditorSegregation()) return;` を呼ぶ（既存呼び出しを維持）。
- API から返った `MISSING_ASSIGNEE_PERSONA` も `ce-validation-warn` に表示される（既存 `catch` が `err.message` を表示）。

---

## 5. 起動復元時の `ready` 再ディスパッチ（`[D-2108]`）

### 5.1 `BoardCoordinator.restoreAndReconcile`

現行は `ledger.restoreAndReconcile(onCorruptedFile: onCorruptedFile)` に委譲するのみ。これを次のように変更する:

```dart
Future<List<BoardCard>> restoreAndReconcile({
  void Function(String filePath, String error)? onCorruptedFile,
}) async {
  final cards = await ledger.restoreAndReconcile(
    onCorruptedFile: onCorruptedFile,
  );
  if (!_disposed && _actorSessionManager != null && isBotMode) {
    _recoverReadyCardsAfterRestore();
  }
  return cards;
}

void _recoverReadyCardsAfterRestore() {
  final candidates = ledger.cards
      .where((c) =>
          isBotMode &&
          c.state == BoardCardState.ready &&
          (c.assigneePersonaId != null && c.assigneePersonaId!.trim().isNotEmpty) &&
          !c.hasConflicts &&
          !(c.diagnosticReason?.startsWith('CORRUPTED_CARD_FILE') ?? false) &&
          ledger.unmetDependencyCardIds(c.cardId).isEmpty &&
          !eventBus.isCardActive(c.cardId) &&
          !eventBus.isCardReviewActive(c.cardId) &&
          !eventBus.isCardQueued(c.cardId))
      .toList(growable: false)
    ..sort(BoardCard.comparePriority);
  for (final card in candidates) {
    eventBus.enqueueAutoDispatch(card.cardId);
  }
}
```

- `BoardCard.comparePriority` 順に投入する（既存 `dispatchNextReadyCard` と同じ優先順位）。
- `BoardRestoreReconciler` は `in_progress -> paused` 降格・破損隔離・workspace 再照合を既存どおり行う。`paused` / `needs_input` / `review` / `blocked` / `conflict` / `failed` / `done` は候補に含めない。
- `BoardCoordinator.restoreAndReconcile` は `KanbanSystemService` の初回解決時に呼ばれるため、daemon 起動後に最初のボード RPC またはセッション寄与で復元される。`actorSessionManager` 未接続の単体テストでは再投入しない（既存テストへの影響を局所化）。
- 破損カードの除外（確定）: `BoardRestoreReconciler` が破損カードを隔離した場合、そのカードは `ready` のままでも `diagnosticReason` が `CORRUPTED_CARD_FILE` で始まる。候補条件に `!(card.diagnosticReason?.startsWith('CORRUPTED_CARD_FILE') ?? false)` を含め、破損カードは再投入しない。
- 二重呼び出し対策: `isCardQueued` / `isCardActive` により重複投入しない。初回 `enqueueAutoDispatch` 後、`_pumpEventBus` が走り `_activeCardIds` に載るため、直後の再呼び出しでも no-op になる。

---

## 6. テスト計画（`REQ-01`〜`REQ-03`）

| テスト種別 | 対象ファイル（新規/更新） | 検証内容 |
| --- | --- | --- |
| `agent_kanban` 単体 | 新規 `packages/agent_kanban/test/board_dispatch_and_ready_recovery_test.dart`（または既存 `board_card_and_state_machine_test.dart` / `kanban_ledger_and_chat_bridge_test.dart` へ追加） | `dispatchCard` の全分岐・冪等 no-op・副作用ゼロ・origin バインド・`waitForIdle` 後の `in_progress`、作成ガード、再起動復元再投入 |
| `agent_kanban` 既存更新 | `board_card_dependencies_test.dart` / `board_persistence_and_restore_test.dart` / 必要時のみ他 | 既存 `autoStart: true` テストが Bot モードで担当ありのまま成功すること、Bot モードで担当未設定＋依存未充足が従来どおり `UNMET_CARD_DEPENDENCIES` を返すこと、復元テストで `paused`/`needs_input` が自動再開しないことの回帰確認。`board_step_limit_resume_and_auto_review_test.dart` / `two_tier_quota_and_uncached_tokens_test.dart` は担当設定済みまたは `needs_input` 復元のため変更不要と確認済み（テスト実行のみ） |
| `agent_workbench` サーバー | 新規 `packages/agent_workbench/test/kanban_dispatch_and_chat_session_server_test.dart`＋既存 `bridge_router_and_server_routes_test.dart` / `kanban_workbench_server_test.dart` | `/api/board/dispatch` のルーティング・エラー写像・モック daemon 送信、ルート数 52・CSRF 配列 |
| `agent_workbench` UI 静的 | 新規 `packages/agent_workbench/test/kanban_dispatch_and_chat_session_ui_test.dart`＋既存 `kanban_workbench_ui_test.dart` | 状態別分岐文字列、`err.status === 409` 不在、既知 reason 表・共通関数、作成ダイアログ検証、`btn-chat-new-session` ほか新規 UI 契約 |
| 結合 / E2 | `packages/agent_workbench/test/kanban_daemon_e2e_test.dart` 等の実 daemon テスト、または手動 HTTP 観測 | `ready` カード開始→`in_progress`、再起動後の自動再投入、reason 別エラー表示、新規セッション後の空履歴と新文脈応答 |
