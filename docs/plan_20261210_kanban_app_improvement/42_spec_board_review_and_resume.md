# 42_spec_board_review_and_resume.md — 詳細仕様②：ループ上限到達時の非破壊一時停止・ワンアクション継続再開・自動レビュー遷移＆履歴記録（`D-1506` 〜 `D-1512`）

- **親設計書**: [40_specification.md](./40_specification.md)
- **対象要求 ID**: `REQ-06`, `REQ-07`（ドメイン・ドライバ・ランタイム層）, `REQ-08`
- **主対象パッケージ**: `packages/agent_domain`, `packages/agent_drivers`, `packages/agent_runtime`

---

## 1. 一時停止理由・ディスカッション履歴・レビュー状態のドメイン語彙と永続化互換

### D-1506: `PendingInputPrompt.reasonStepLimitReached`（`STEP_LIMIT_REACHED`）および自動レビュー所見・一時停止用 `BoardDiscussionEntry` 語彙定義と既存 `card.md`/`.json` 後方互換

- **対応 REQ**: `REQ-06`, `REQ-07`, `REQ-08`
- **変更対象ファイル**:
  - `packages/agent_domain/lib/src/board_card.dart`
  - `packages/agent_drivers/lib/src/board/board_card_markdown_codec.dart`
  - `packages/agent_drivers/lib/src/board/board_card_store.dart`
- **仕様詳細**:
  1. **`PendingInputPrompt` 停止理由定数の追加**:
     - `packages/agent_domain/lib/src/board_card.dart` の `PendingInputPrompt` に以下を追加する:
       ```dart
       static const String reasonStepLimitReached = 'STEP_LIMIT_REACHED';
       ```
     - `PendingInputPrompt.isStepLimitPause` ゲッター（`escalationReason == reasonStepLimitReached`）を追加し、既存の `USER_QUESTION`（エージェントからの質問待ち）、`QUOTA_EXCEEDED`（`CardBudget` トークン／コスト予算超過）、`MAX_REWORKS_EXCEEDED`、`MAX_REPLANS_EXCEEDED` と機械的に 100% 判別可能にする。
  2. **`BoardDiscussionEntry.eventKind` 標準語彙の追加**:
     - 既存の `'transition'`, `'rework'`, `'answer'`, `'quota_exceeded'`, `'error'` に加え、以下の標準 `eventKind` 定数を `BoardDiscussionEntry` に定義する（`eventKind` 自体は任意の `String` を保持する既存スキーマのため、`BoardCardMarkdownCodec` / `BoardCardStore` の YAML frontmatter・Markdown セクション・Mode A `.json` すべてと 100% 後方互換）:
       - `'step_limit_paused'`: ターン内ステップ上限またはターン内システムコール上限に到達して一時停止した記録
       - `'resumed_continue'`: 「続けて」ワンアクション（または補足指示付き継続）により再開した記録
       - `'review_findings_pending'`: 自動レビュアーが `sys_board_transition` を呼ばずに所見テキストを返した（リマインド後も未遷移だった）ため、`Review` に留めたままレビュー所見全文を保存した記録
       - `'review_error'`: 自動レビュー実行中にモデル／ポリシー／職務分掌等のエラーが発生した記録
       - `'review_retriggered'`: 人間が `[自動レビューを実行 / 再実行]` を起動した記録
  3. **`BoardCard.diagnosticReason` のレビュー状態識別プレフィックス**:
     - 自動レビュー判定保留時は `'AUTO_REVIEW_DECISION_PENDING'`、自動レビューエラー保留時は `'AUTO_REVIEW_FAILED: <errorCodeOrReason>'` を `card.diagnosticReason` に記録する。
     - カードが次の有効遷移（`done` / `in_progress` 差し戻し / 新規自動レビュー再実行開始）に入った際、古い `'AUTO_REVIEW_*'` `diagnosticReason` はクリアする。

---

## 2. ループ上限到達時の非破壊一時停止とスナップショット保存（Mode B/C・Mode A 共通）

### D-1507: ループ上限到達時（`MAX_STEPS_EXCEEDED` / `SYSCALL_QUOTA_EXCEEDED`）の非破壊 `needs_input` 一時停止と Mode B/C・Mode A 横断の `SessionSnapshot` 保存

- **対応 REQ**: `REQ-06`
- **変更対象ファイル**:
  - `packages/agent_runtime/lib/src/board/board_event_bus_runner.dart`（`BoardExecutionRunner`）
  - `packages/agent_runtime/lib/src/board/workspace_task_ledger.dart`
  - `packages/agent_runtime/lib/src/task_bound_turn_runner.dart`
  - `packages/agent_runtime/lib/src/actor_session_manager.dart`
- **背景と設計目的**:
  - 旧実装では、(a) Mode B/C の `BoardExecutionRunner.executeCardRun` が `SYSCALL_QUOTA_EXCEEDED` を `CardBudget` トークン予算超過（`QUOTA_EXCEEDED`）と混同し、`MAX_STEPS_EXCEEDED` をエラー失敗または予算超過扱いにしていた。(b) Mode A の `TaskBoundTurnRunner.runTurn` は `!turnResult.ok` を一律に終端 `BoardCardState.failed` に落とし、さらに `isBotMode == false` のため会話スナップショットも保存していなかった。
  - ターン内ループ上限到達（`const Set<String> kTurnStepLimitReasons = {'MAX_STEPS_EXCEEDED', 'SYSCALL_QUOTA_EXCEEDED'}`）は **失敗でもカード総予算破綻でもなく、継続可能なチェックポイント一時停止** として統一処理する。

#### 2.1 判定条件（`CardBudget` 超過との厳密分離）

1. まずターン終了後に累積 `CardBudgetUsage` を加算し、`card.budget.checkExceeded()` を評価する:
   - **`CardBudget`（カード全体の `maxUncachedPromptTokens` / `maxTotalTokens` / `maxCostMicros`）が実際に超過している場合**: 既存契約どおり `escalationReason: PendingInputPrompt.reasonQuotaExceeded`（`'QUOTA_EXCEEDED'`）として `needs_input` へ遷移する（二階層クォータ保護を維持）。
2. `CardBudget` が未超過であり、かつ `turnResult.error?.reason` が `'MAX_STEPS_EXCEEDED'` または `'SYSCALL_QUOTA_EXCEEDED'`（または `turnResult.stopReason == StopReason.maxSteps`）である場合:
   - **`STEP_LIMIT_REACHED` 一時停止** と判定する（`BoardCardState.failed` へは絶対に遷移させない）。

#### 2.2 Mode B/C（`BoardExecutionRunner.executeCardRun` & `WorkspaceTaskLedger`）の振る舞い

- **`executeCardRun` における `quotaError`（`QUOTA_EXCEEDED`）からのステップ上限除外（重要）**:
  - 現行 `BoardExecutionRunner.executeCardRun`（`board_event_bus_runner.dart` L1003–1025）は `turnResult.stopReason == StopReason.quotaExceeded || turnResult.error?.code == SyscallErrorCode.edquot` を一律にトークン／コスト予算超過 `quotaError` へ分類して `coordinator.settleCardBudgetRun(quotaExceededError: quotaError)` を呼び、カードを `escalationReason: 'QUOTA_EXCEEDED'` へ先行遷移させてしまう。
  - これを防ぐため、`final bool isStepLimitStop = turnResult != null && (turnResult.stopReason == StopReason.maxSteps || kTurnStepLimitReasons.contains(turnResult.error?.reason));` を先に判定する:
    - `cardBudgetErr != null || pcbPostRunErr != null`（真のトークン／未キャッシュトークン／コスト／ウォールタイム予算超過が併発している場合）は従来どおり `quotaError = cardBudgetErr ?? pcbPostRunErr`（`budgetExceeded: true`）として `QUOTA_EXCEEDED` へ遷移させる。
    - `isStepLimitStop && cardBudgetErr == null && pcbPostRunErr == null` の場合は、**`quotaError = null`（`budgetExceeded: false`）** としてトークン／コスト消費差分のみを `settleCardBudgetRun(quotaExceededError: null)` で精算し、`BoardCardRunOutcome` に `stepLimitReached: true`（および `stepLimitError: turnResult.error`）を載せて返す（または直後に下記 `pauseCardAtStepLimit` を実行する）。これにより `_finalizeImplementationOutcome` / `_finalizeReviewOutcome` が `if (outcome.budgetExceeded) return;` で早期終了せず、確実に `STEP_LIMIT_REACHED` 一時停止分岐を実行する。
- 隔離ワークスペース（`ws-card-*`）内の全編集ファイル・未コミット変更を一切ロールバックせずそのまま保持する。
- `WorkspaceTaskLedger.pauseCardAtStepLimit(...)` を呼び出し、`_cardMutex` 下でアトミックに以下を更新・永続化する:
  - `state`: `BoardCardState.needsInput`（6 カラム表示上は `Blocked` カラム）
  - `activePid`: `null`
  - `diagnosticReason`: `turnResult.error?.reason ?? 'MAX_STEPS_EXCEEDED'`
  - `pendingInput`:
    ```dart
    PendingInputPrompt(
      question: 'エージェントループ上限に到達したため一時停止しました（途中成果物は保持されています）。確認後「続けて」で再開できます。',
      options: const <String>['続けて'],
      contextSummary: turnResult.error?.message ?? '',
      sessionKey: sessionKey, // 実装中なら `<assignee>::card:<id>`、レビュー中なら `<reviewer>::card:<id>:review`
      escalationReason: PendingInputPrompt.reasonStepLimitReached,
      requestedAtUtc: nowUtc,
    )
    ```
  - `discussionLog`: `BoardDiscussionEntry(timestampUtc: nowUtc, actorType: 'system', actorId: personaId, eventKind: 'step_limit_paused', fromState: prevState.wireValue, toState: 'needs_input', message: ...)` を追記する。
- `BoardCoordinator` から `BoardEventKind.cardInputRequested` イベントを発火し、`ChatNotificationBridge` が `escalationReason: 'STEP_LIMIT_REACHED'` 付きタスク通知カードを `originChatContextId` へ記録する。

#### 2.3 Mode A（`TaskBoundTurnRunner.runTurn` & `ActorSessionManager`）の振る舞いと分離 `ws-task-*` 束縛保護

1. **`ActorSessionManager.runPrompt` のスナップショット保存条件拡張**:
   - `actor_session_manager.dart` のターン終了時保存条件を `if (session.bootstrap.executionRoots.isBotMode || session.isCardBoundSession || session.isSuspended)` に拡張する。これにより Mode A の `mode_a::card:<cardId>` セッションも各ターン境界で `card.workspaceRoot` 配下の `SessionSnapshotStore` に自動保存される。
2. **`TaskBoundTurnRunner.runTurn` での上限到達一時停止と `SnapshotWorkspaceBinding` 消失防止（順序厳守）**:
   - **重要制約**: `TaskBoundTurnRunner.runTurn`（`task_bound_turn_runner.dart` L150–155）は `finally` 冒頭で `bootstrap.pcb.namespace` / `pcb.jjWorkspaceName` / `pcb.jjWorkspaceRoot` / `pcb.jjContext.workingChangeId` をプライマリチャットセッションの元の値（メインリポジトリルート / `null`）へ復元する。復元後の `session.bootstrap.pcb` からそのままスナップショットを生成すると、`SnapshotWorkspaceBinding` が分離ワークスペース `ws-task-<taskId>` ではなくメインリポジトリを指して保存され、再起動後の `_materializeFromSnapshot` がメインリポジトリ上で再開してしまう。
   - したがって、`boundTask != null` のターンで `turnResult?.error?.reason` が `kTurnStepLimitReasons`（または `turnResult?.stopReason == StopReason.maxSteps`）に該当した場合は:
     1. **`finally` で `pcb` を `orig*` に復元する前** にスナップショットを採取し、かつ `actorManager.saveCardBoundSnapshotFromSession` に以下の分離ワークスペース束縛パラメータを **明示渡し** してスナップショットヘッダを上書き構築する:
        - `sourceSession: session`
        - `targetStateRootDir: boundTask.workspaceRoot`
        - `targetSessionKey: SessionKey(personaId: 'mode_a', contextId: 'card:${boundTask.taskId}')`
        - `workspaceName: boundTask.workspaceName`（`header.workspaceBinding.jjWorkspaceName` に格納）
        - `workspaceRoot: boundTask.workspaceRoot`（`header.workspaceBinding.jjWorkspaceRoot` および `ExecutionRoots(targetWorkspaceDir: boundTask.workspaceRoot)` に格納）
        - `workingChangeId: bootstrap.pcb.jjContext.workingChangeId ?? boundTask.workingChangeId`（`header.jjTxContext.workingChangeId` に格納）
        （同キーの古いメモリ常駐セッションがあれば evict／同期更新し、次回 `openOrRestoreSession` / `_materializeFromSnapshot` で確実に `pcb.jjWorkspaceRoot == boundTask.workspaceRoot` が束縛されることを保証する。）
     2. `pcb` をプライマリチャット用に `orig*` へ復元した後、`nextBoardState = BoardCardState.failed` 分岐には入らず、`ledger.clearActivePid(boundTask.taskId)` を呼び、`boardCoord.transitionCard`（または `ledger.pauseCardAtStepLimit`）で `BoardCardState.needsInput`（`escalationReason: PendingInputPrompt.reasonStepLimitReached`, `sessionKey: 'mode_a::card:${boundTask.taskId}'`, `options: const ['続けて']`）へ遷移させる。
   - これにより Mode A でもデーモン再起動をまたいで `ActorSessionManager.resolveCardResumeTarget`（`personaId: 'mode_a'`, `contextId: 'card:<id>'`, `stateRootDir: card.workspaceRoot`）から分離ワークスペース境界を 100% 維持したまま継続再開できる。

---

## 3. ワンアクション「続けて」継続再開と `:review` 再開ルーティング修正

### D-1508: テキスト省略可能なワンアクション継続再開（`BoardCoordinator.answerCardInput` `continueRun`・`409 ECONFLICT` 二重実行防止・`resolveCardResumeTarget` プロファイル優先修正・`:review` 再開ルーティング）

- **対応 REQ**: `REQ-06`, `REQ-07`
- **変更対象ファイル**:
  - `packages/agent_runtime/lib/src/board/board_coordinator.dart`
  - `packages/agent_runtime/lib/src/board/workspace_task_ledger.dart`
  - `packages/agent_runtime/lib/src/board/board_event_bus_runner.dart`
  - `packages/agent_runtime/lib/src/actor_session_manager.dart`
- **仕様詳細**:
  1. **テキスト省略可能なワンアクション継続（既定継続プロンプト補完）**:
     - `BoardCoordinator.answerCardInput` に `bool continueRun = false` パラメータを追加する。
     - 対象カードを取得し、まず状態・排他チェックを行う:
       - カードが存在しない → `ENOENT: CARD_NOT_FOUND`
       - `card.state != BoardCardState.needsInput`（既に `in_progress` / `review` / `done` 等）または `isCardRunActive(cardId)` が `true` → **`ECONFLICT: CARD_NOT_AWAITING_INPUT`**（HTTP `409` / JSON-RPC エラー）で即座に拒否し、二重起動を防止する。
     - `answerText.trim().isEmpty && (selectedOption == null || selectedOption.trim().isEmpty)` の場合:
       - `continueRun == true` または `card.pendingInput?.escalationReason == PendingInputPrompt.reasonStepLimitReached`（または `reasonQuotaExceeded` で `updatedBudget != null`）であればエラーにせず、既定継続プロンプト定数:
         `static const String defaultContinuationPrompt = '前回の作業状態（ワークスペース内の変更とこれまでの調査・実行履歴）を引き継ぎ、残りの作業をそのまま継続して完了させてください。';`
         を自動補完し、`discussionLog` に `eventKind: 'resumed_continue'` を記録する。
       - それ以外（通常の `USER_QUESTION` で選択肢も回答文も空かつ `continueRun == false`）の場合は既存の `EINVAL: EMPTY_ANSWER` を維持する。
  2. **`ActorSessionManager.resolveCardResumeTarget` のセッション所有者優先修正**:
     - 旧 `actor_session_manager.dart:334` は `card.assigneePersonaId` を `pendingPersona`（`card.pendingInput.sessionKey` から抽出した `<personaId>`）より先に評価していたため、レビュアーセッション（`<reviewer>::card:<id>:review`）が一時停止した際に誤って実装担当 `assigneePersonaId` を解決していた。
     - 以下の優先順に修正する:
       - `pendingPersona != null && pendingPersona.isNotEmpty` の場合: **`pendingPersona` を最優先** する。
       - `pendingPersona` が空で `contextId.endsWith(':review')` の場合: `card.reviewerPersonaId ?? card.assigneePersonaId ?? 'default'`。
       - それ以外: `card.assigneePersonaId ?? 'default'`。
  3. **`:review` セッション一時停止からの正確な状態復帰（`BoardStateMachine` 整合）と完了処理ルーティング**:
     - **背景**: `BoardStateMachine.evaluateTransition`（`board_card.dart`）は Bot による `done` 承認遷移を `fromState == BoardCardState.review` のみに厳格制限しており（`in_progress -> done` は `ECONFLICT: INVALID_BOARD_TRANSITION`）、差し戻し `-> in_progress` も `fromState != in_progress` を要求する。
     - **`WorkspaceTaskLedger.prepareAnswerCardInput`（`workspace_task_ledger.dart` L3540–3597）**:
       - `final bool isReviewResume = resumeTarget.contextId.endsWith(':review');`
       - `final BoardCardState nextState = isReviewResume ? BoardCardState.review : BoardCardState.inProgress;`
       - `updatedCard`: `state: nextState`, `pendingInput: null` とし、追記する `BoardDiscussionEntry` の `toState` も `nextState.wireValue` に設定する。
       - 発火する `pendingEvent`（`BoardEventKind.cardTransitioned`）も `fromState: BoardCardState.needsInput`, **`toState: nextState`**, **`personaId: isReviewResume ? resumeTarget.personaId : (savedCard.assigneePersonaId ?? resumeTarget.personaId)`**, `contextId: resumeTarget.contextId`, **`runPhase: isReviewResume ? 'review' : 'task'`** に設定する。
     - **`BoardEventBusRunner._executeResumeAfterAnswer`**:
       - `final bool isReviewResume = target.contextId.endsWith(':review');` を判定する。
       - `_attachCardRuntimeToConfig` に `isReviewSession: isReviewResume` を渡す（[D-1509]）。
       - `isReviewResume == true` の場合、`modelOverride: null`, `reasoningEffortOverride: null`, `hasReasoningEffortOverride: false` で実行し（[D-1503]）、実行完了後は `_finalizeImplementationOutcome` ではなく **`_finalizeReviewOutcome`**（[D-1510]：1 回リマインド＋フォールバック記録を含むレビュー完了処理）へルーティングする。

---

## 4. 自動レビューセッションの誤実装者登録防止と確実な遷移・フォールバック

### D-1509: 自動レビュー専用セッション（`card:<cardId>:review`）における誤 `implementedByPersonaIds` 汚染防止・非 `artifacts/` 直接編集ガードと真の職務分掌（`SEGREGATION_OF_DUTIES_VIOLATION`）維持

- **対応 REQ**: `REQ-07`, `REQ-08`
- **変更対象ファイル**:
  - `packages/agent_runtime/lib/src/board/board_event_bus_runner.dart`
  - `packages/agent_runtime/lib/src/board/board_learning_hooks.dart`
- **根本原因と設計**:
  - 旧 `_attachCardRuntimeToConfig` は実装セッションにも自動レビューセッション（`card:<cardId>:review`）にも無条件で `CardImplementationTrackerHook` を装着していた。そのため独立レビュアー `@reviewer` がレビュー中に検証テスト（`sys_exec` で一時ファイルやキャッシュが生成され `jj status` が変化）を実行しただけで `ledger.recordCardImplementation` が発火し、`@reviewer` が `card.implementedByPersonaIds` に登録され、直後の `sys_board_transition(toState: 'done')` が `EPERM: SEGREGATION_OF_DUTIES_VIOLATION` で自己ブロックされていた。
  - 解決策として、`_attachCardRuntimeToConfig` に `bool isReviewSession = false` を導入し、以下のように厳密分離する:
    1. **`isReviewSession == false`（実装セッション `card:<cardId>`）**:
       - 従来どおり `CardImplementationTrackerHook` を装着し、実装を行ったプロファイルを `card.implementedByPersonaIds` に漏らさず記録する。
    2. **`isReviewSession == true`（自動レビューセッション `card:<cardId>:review`）**:
       - `CardImplementationTrackerHook` を **装着しない**（レビュアーが `sys_exec` でテストや静的解析を走らせても `implementedByPersonaIds` に誤登録されない）。
       - 代わりに軽量フック **`ReviewSessionSourceWriteGuardHook`**（`board_learning_hooks.dart`）を装着し、レビューセッションからの `sys_write_file` / `sys_edit_block` のうち `artifacts/` 配下（レビュー証跡出力用）以外の製品ソースファイル直接書き換えを `SyscallError(code: SyscallErrorCode.eperm, reason: 'REVIEW_SESSION_READ_ONLY', message: 'Reviewers cannot directly modify workspace source files during automated review. Report findings and call sys_board_transition(toState: "in_progress", comment: "...") to request rework.', recoverable: true)` で拒否する（`sys_read_*` / `sys_grep` / `sys_glob` / `jj status` / `jj diff` / テスト実行用 `sys_exec` / `sys_board_*` は通常どおり許可）。
    3. **真の職務分掌ガードの 100% 維持**:
       - `BoardStateMachine.evaluateTransition` の `review -> done` チェック（`card.hasImplementer(actorPersonaId)`）は一切緩和しない。過去に実装セッションで実際に当該カードを編集・実装した同一プロファイルがレビュアーに指定された場合は、引き続き厳格に `EPERM: SEGREGATION_OF_DUTIES_VIOLATION` で拒否され、後述 [D-1510] によりエラー理由が `card.discussionLog` とチャット通知へ明示記録される。

---

### D-1510: `BoardEventBusRunner._executeCardReview` 実行結果検査・未遷移 `endTurn` 時の 1 回構造化判定リマインド・`card.discussionLog` ＆ `AUTO_REVIEW_*` 確実保存フォールバック

- **対応 REQ**: `REQ-07`
- **変更対象ファイル**:
  - `packages/agent_runtime/lib/src/board/board_event_bus_runner.dart`
  - `packages/agent_runtime/lib/src/board/workspace_task_ledger.dart`
  - `packages/agent_runtime/lib/src/prompts/agent_prompts.dart`
- **仕様詳細**:
  `_executeCardReview`（および `:review` セッションの `_executeResumeAfterAnswer` から呼ばれる共通メソッド `_finalizeReviewOutcome`）は以下の決定論的ステートフローを実行する:

```
_executeCardReview(card)
  ├─ activeReviewCardIds.add(card.cardId) ＋ BoardEvent(cardReviewStarted) 発火
  ├─ openOrRestoreSession(personaId: reviewerId, contextId: 'card:<id>:review', isReviewSession: true)
  │    └─ 失敗時 → recordReviewFallbackNote(eventKind: 'review_error', diagnostic: 'AUTO_REVIEW_FAILED: ...')
  ├─ Turn 1: runSessionPrompt(modelOverride: null, prompt: buildCardReviewPrompt(...))
  └─ _finalizeReviewOutcome(cardId, session, reviewerId, runRes)
       ├─ 1) latestCard = ledger.getCard(cardId)
       ├─ 2) latestCard.state != BoardCardState.review の場合:
       │     (a) done へ遷移済み → 完了 (承認コメントは transitionCard により discussionLog & Chat 記録済み)
       │     (b) in_progress へ遷移済み → 完了 (transitionCard が既に rework 自動ディスパッチを enqueue 済み)
       │     (c) needs_input へ遷移済み (STEP_LIMIT_REACHED / QUOTA_EXCEEDED / maxReworks) → 一時停止保持
       ├─ 3) latestCard.state == BoardCardState.review かつ runRes.ok かつ turnResult.ok かつ stopReason == endTurn の場合:
       │     └─ initialReviewText = turnResult.finalText.trim() を保持した上で、同一 session に最大 1 回だけ
       │        AgentPrompts.buildCardReviewDecisionReminderPrompt(cardId: cardId) を送信 (Turn 2)
       │        ├─ Turn 2 で done / in_progress / needs_input へ遷移成立 → 完了！
       │        └─ Turn 2 後も latestCard.state == BoardCardState.review → 4) フォールバック記録へ
       └─ 4) フォールバック永続記録 (未遷移のまま終了、または runRes/turnResult エラー発生時):
             ├─ combinedFindingsText = initialReviewText と Turn 2 finalText / エラー詳細を結合（既存の所見本文を絶対破棄しない）
             ├─ ledger.recordReviewFallbackNote(...) で BoardDiscussionEntry
             │    (eventKind: 'review_findings_pending' または 'review_error') と
             │    diagnosticReason: 'AUTO_REVIEW_DECISION_PENDING' または 'AUTO_REVIEW_FAILED: <reason>' を永続化
             └─ ChatNotificationBridge.notifyReviewAttentionRequired(...) で originChatContextId にレビュー本文入り通知を配信
  finally:
  └─ activeReviewCardIds.remove(card.cardId) ＋ BoardEvent(cardReviewFinished) 発火
```

- **プロンプト強化（`AgentPrompts.buildCardReviewPrompt` & `buildCardReviewDecisionReminderPrompt`）**:
  - 初回レビュープロンプト末尾で「テキスト所見を書くだけで終了してはならない。必ずターン終了前に `sys_board_transition` を 1 回呼び出し、全受入基準を満たせば `toState: "done"`（承認理由コメント付き）、修正が必要なら `toState: "in_progress"`（具体的な差し戻し指示コメント付き）を実行せよ」と明記する。
  - 1 回目のリマインドプロンプトでは「直前のターンでレビュー所見が出力されましたが、`sys_board_transition` が呼ばれていないためカードが `review` に留まっています。今すぐ `sys_board_transition`（`cardId: "<cardId>"`, `toState: "done"` または `"in_progress"`, `comment: "<判定要約と根拠>"`）を呼び出して判定を確定してください」と指示する。
- **フォールバック保存メッセージの保証**:
  - 万一リマインドでも遷移しなかった場合（例: 自己承認禁止エラー `SEGREGATION_OF_DUTIES_VIOLATION` で遷移ツールが拒否された場合や、小型ローカル LLM がツール呼び出しに失敗した場合）、初回ターンの `initialReviewText` とリマインドターンの `reminderText` および発生エラー理由を欠落なく結合して `BoardDiscussionEntry` に保存する（文字が空の場合でも `'自動レビューが遷移未確定で終了しました（理由: ...）'` を記録し、無言停止をゼロにする）。

---

## 5. 手動自動レビュー起動・稼働状態公開・チャット通知コメント拡充

### D-1511: `BoardCoordinator.triggerCardReview` による手動自動レビュー実行／再実行と `activeReviewCardIds` 稼働状態公開

- **対応 REQ**: `REQ-07`
- **変更対象ファイル**:
  - `packages/agent_runtime/lib/src/board/board_coordinator.dart`
  - `packages/agent_runtime/lib/src/board/board_event_bus_runner.dart`
- **仕様詳細**:
  1. **アクティブレビュー稼働集合の公開**:
     - `BoardEventBusRunner` に `Set<String> get activeReviewCardIds`（読み取り専用ビュー）と `bool isCardReviewActive(String cardId)`、`bool isCardImplementationActive(String cardId)` を追加し、`BoardCoordinator.statusJson()`（`_fm_agent_os/status` の `board` オブジェクトおよび `GET /api/state` の `boardStatus`）に `'activeReviewCardIds': List<String>` と `'activeCardIds': List<String>` を含める。
     - さらにレビュー開始・終了時に `BoardEvent`（`kind: 'card_review_started'` / `'card_review_finished'`）を配信し、Web UI がポーリングなしで「自動レビュー実行中 (`@reviewer`)」バッジを即時点灯・消灯できるようにする。
  2. **手動 `[自動レビューを実行 / 再実行]` メソッド `BoardCoordinator.triggerCardReview`**:
     ```dart
     Future<SyscallResult<BoardCard>> triggerCardReview({
       required String cardId,
       String? reviewerPersonaId,
       bool wait = false,
     })
     ```
     - バリデーション:
       - カード未存在 → `ENOENT: CARD_NOT_FOUND`
       - `card.state != BoardCardState.review` → `ECONFLICT: CARD_NOT_IN_REVIEW`（HTTP `409`）
       - `eventBusRunner.isCardReviewActive(cardId)` が `true` → `ECONFLICT: CARD_REVIEW_ALREADY_ACTIVE`（HTTP `409`）
       - `effectiveReviewer = reviewerPersonaId?.trim() ?? card.reviewerPersonaId?.trim()` が空または存在しないプロファイル → `EINVAL: MISSING_REVIEWER_PERSONA` / `ENOENT: PERSONA_NOT_FOUND`
       - `card.hasImplementer(effectiveReviewer)` が `true` → 実行前に即座に `EPERM: SEGREGATION_OF_DUTIES_VIOLATION` を返して利用者に別レビュアーの指定を促す。
     - `reviewerPersonaId` が新たに渡された場合はカードへ保存し、既存の `'AUTO_REVIEW_*'` `diagnosticReason` をクリアして `BoardDiscussionEntry(eventKind: 'review_retriggered', actorType: 'human', actorId: 'human', ...)` を記録した上で、`eventBusRunner.enqueueReviewDispatch(cardId)` をディスパッチする（`wait: true` なら完了まで待機して最新 `BoardCard` を返す）。

---

### D-1512: `ChatNotificationBridge` における最新レビュー／差し戻し `discussionLog` コメント含有と判定保留フォールバック通知配信

- **対応 REQ**: `REQ-07`
- **変更対象ファイル**:
  - `packages/agent_runtime/lib/src/chat/chat_notification_bridge.dart`
- **仕様詳細**:
  1. **状態遷移通知への最新ディスカッションコメント含有**:
     - `ChatNotificationBridge._handleBoardEvent` で `card.discussionLog` の末尾エントリ（当該遷移または直近のレビュー／差し戻し／一時停止エントリ）を参照し、`latestComment`（最大 `1200` 文字に安全トリム、全文は `card.discussionLog` に保持）、`latestActorId`、`latestEventKind` を抽出する。
     - `ChatHistoryEntry.metadata` に以下を追加する:
       - `'escalationReason': card.pendingInput?.escalationReason`（チャット通知カードが `STEP_LIMIT_REACHED` を判別して「続けて」ボタンを出すために使用）
       - `'reviewComment': latestComment`（非空時）
       - `'latestDiscussionEventKind': latestEventKind`
       - `'diagnosticReason': card.diagnosticReason`
     - `_formatNotificationText(card)` も更新し、`done`（承認コメント）、`in_progress`（差し戻し理由）、`needs_input`（一時停止理由または質問）の本文にコメント抜粋を含める。
  2. **状態未遷移の自動レビュー所見／エラー通知（`notifyReviewAttentionRequired`）**:
     - [D-1510] のフォールバック時は `card.state` が `review -> review` で変化しないため、従来の状態遷移フックだけではチャットへ通知が出ない。
     - `BoardEventKind.cardReviewAttentionRequired`（または `ChatNotificationBridge.recordReviewFeedbackNotification`）を追加し、`originChatContextId` に対して `[Task <cardId>] <title> -> REVIEW (自動レビュー所見あり・確認待ち)\nReviewer (@<reviewer>): <findingsExcerpt>` の `task_notification` エントリを確実に追記・WS 配信する。
