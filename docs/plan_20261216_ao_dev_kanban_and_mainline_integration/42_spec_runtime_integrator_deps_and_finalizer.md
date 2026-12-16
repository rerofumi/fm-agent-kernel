# 詳細仕様書 2: `agent_runtime` 本流統合キュー・実行依存ゲート・Finalizer・承認付き Squash・自動 WS 回収

- 親仕様書: `docs/plan_20261216_ao_dev_kanban_and_mainline_integration/40_specification.md`
- 対象設計項目: `[D-1809]`〜`[D-1816]`
- 対象要求項目: `REQ-01`, `REQ-02`, `REQ-03`, `REQ-04`, `REQ-05`, `REQ-06`, `REQ-07`, `REQ-09`

---

## 1. `BoardCoordinator` 非同期分離と `BoardMainlineIntegrator`（`[D-1809]`, `[D-1810]`）

対象ファイル:
- `packages/agent_runtime/lib/src/board/board_mainline_integrator.dart`（新規）
- `packages/agent_runtime/lib/src/board/board_coordinator.dart`（統合キュー配線・`waitForIdle` 合算）
- `packages/agent_runtime/lib/src/board/workspace_task_ledger.dart`（`BoardEventKind` 追加・統合状態更新ヘルパ）
- `packages/agent_runtime/lib/src/chat/chat_notification_bridge.dart`（統合／コンフリクト／アーカイブ通知拡張）

### 1.1 `autoIntegrateOnDone` 既定値と既存単体テスト後方互換規則（`[D-1809]`）

1. **`BoardCoordinator` / `BoardCoordinatorRegistry` コンストラクタ拡張**:
   - `BoardCoordinator` に `bool? autoIntegrateOnDone` および `bool? autoArchiveOnIntegrated` を追加する:
     - `effectiveAutoIntegrateOnDone = autoIntegrateOnDone ?? store.isBotMode`（Mode B/C では単体生成でも既定 `true`、Mode A 単体テストで `BoardCoordinator` を直接 `new` する既存テストでは既定 `false` となり後方互換を維持）。
     - **`BoardCoordinatorRegistry`（`AcpServer` / Workbench / CLI デーモン共通レジストリ）では `bool autoIntegrateOnDone = true` を既定値として `BoardCoordinator` へ渡す**。これによりデーモン・Workbench 上では Mode A（Patch 通常カード）および Mode B/C の双方で既定 `autoIntegrateOnDone: true` となり、明示的に `autoIntegrateOnDone: false` を渡したテストでは無効化できる（`REQ-01` AC1 準拠）。
     - `effectiveAutoArchiveOnIntegrated = autoArchiveOnIntegrated ?? true`（統合完了条件を満たした際に自動アーカイブを実行）。
2. **`transitionCard(toState: done)` とのロック分離**:
   - `WorkspaceTaskLedger.transitionCard` で `toState == BoardCardState.done` が成立した際、Level 1 `_cardMutex` 内ではカード状態を `done` へ永続化して即アンロックする（`_cardMutex` 保持中に `BoardMainlineIntegrator` の `Future` 完了を `await` しない）。
   - `BoardCoordinator.transitionCard`（および `BoardEventBusRunner` 内のレビュアー承認 `done` 遷移経路すべて — `coordinator.onTransitionCommitted` フックまたは `transitionCard` 共通出口）は、アンロック直後に `if (autoIntegrateOnDone && card.state == BoardCardState.done) integrator.enqueue(card.cardId, triggeredBy: '${actorType.wireValue}:$actorId')` を非同期投入する。
3. **`isIdle` / `waitForIdle({Duration? timeout})` / `statusSummary()` の合算**:
   - `BoardCoordinator.isIdle`: `eventBus.isIdle && integrator.isIdle`（注: `BoardLearningHooks` は `transitionCard` 内で同期/完了処理されるため `learningHooks` に未定義の `isIdle` / `waitForIdle` は追加しない）。
   - `BoardCoordinator.waitForIdle({Duration? timeout})`: 既存テスト互換のためオプション名前付き引数 **`{Duration? timeout}`** シグネチャを厳格維持する。内部では `Stopwatch` で残り時間 `remaining` を管理しながら `eventBus.waitForIdle(timeout: remaining)` と `integrator.waitForIdle(timeout: remaining)` を `eventBus.isIdle && integrator.isIdle` に収束するまで交互にループ待機し、最後に `await chatNotificationBridge.waitForIdle()` を完了させて戻る（統合完了→依存カード `backlog -> ready` 自動昇格→`eventBus` 自動ディスパッチ→再度 `done`→統合…の連鎖が完了するまでテストから 1 回の `await coordinator.waitForIdle()` で決定論的に待機可能）。
   - `BoardCoordinator.statusSummary()`: `eventBus.statusSummary()` の返却マップに `'integratorIdle': integrator.isIdle`, `'integratingCardCount': integrator.activeCount`, `'queuedIntegrationCount': integrator.queuedCount` を合算する。

### 1.2 `BoardMainlineIntegrator` の単一リポジトリ FIFO と優先順位・3 重冪等（`[D-1809]`）

1. **リポジトリ単位直列化**:
   - `card.targetWorkspaceDir` の正規化リポジトリキー（`JjRepositoryLockRegistry.canonicalStoreKey(card.targetWorkspaceDir)`）ごとに 1 本の優先度付き FIFO 待機キューを持つ。
   - 同一リポジトリに対して同時に複数カードが `done` になった場合、現在走行中の 1 件が完了した時点で待機キュー内カードを以下の **決定的優先順コンパレータ** で取り出す:
     1. **親子順序**: `parentTaskId` が待機中の他カードを指している子カードは親カードの後に回す（親先行）。
     2. **`ao-dev-kanban` `Kind` 順序**: `card.parseAoDevHeader()?.kind` に従い `plan` (rank 0) → `wp` / `replan` / ヘッダなし通常カード (rank 1) → `acceptance` (rank 2) の順。
     3. **ボード優先順・`done` 到達順**: FIFO シーケンス番号 → `BoardCard.comparePriority`。
2. **3 重冪等防御**:
   - **第 1 層（インメモリ重複抑止）**: 同一 `cardId` が既にキュー待機中または統合実行中（`_inFlightOrQueuedCardIds`）であれば二重投入を無視（または実行中 `Future` を共有返却）。
   - **第 2 層（永続メタデータ判定）**: 実行開始時の Level 1 `_cardMutex` 取得時点で `card == null || card.state != BoardCardState.done`、または既に `card.integrationStatus == BoardIntegrationStatus.integrated || card.integrationStatus == BoardIntegrationStatus.skippedEmpty`（かつ `Kind: acceptance` で `finalizerCommitId != null`）であれば VCS 操作を行わず正常スキップ（ただし `workspaceArchived == false` なら §5 の 6 条件チェックによるアーカイブのみ試行）。
   - **第 3 層（VCS 履歴祖先判定）**: `[D-1805]` の `(::@- ~ root()) & change_id(<W_c>)` により、クラッシュ再実行時も重複マージコミットを絶対に作らない。
3. **`BoardEventKind` 追加**:
   - `BoardEventKind.cardIntegrationStarted('card_integration_started')`
   - `BoardEventKind.cardIntegrated('card_integrated')`
   - `BoardEventKind.cardIntegrationFailed('card_integration_failed')`
   - `BoardEventKind.cardWorkspaceArchived('card_workspace_archived')`
   - `BoardEventKind.planSquashed('plan_squashed')`

### 1.3 統合実行パイプラインとコンフリクト／失敗エスカレーション（`[D-1809]`, `[D-1810]`）

1 カードあたりの統合ステップ（**自動リトライは一切行わない**）:

1. **統合開始記録**:
   - Level 1 `_cardMutex` 下で `integrationStatus: BoardIntegrationStatus.integrating`（`discussionLog` に `eventKind: 'integration_started'`）を保存し、`BoardEventKind.cardIntegrationStarted` を発火して一旦 `_cardMutex` を解放（または `WorkspaceTaskLedger` 内で Level 1 → Level 2 の順を守ってドライバ呼び出し）。
   - ※ ロック順序不変条件: Level 1 (`_cardMutex`) を保持したまま Level 2 (`jjDriver.runSerialized`) を呼ぶことは既存の `createCard` / `syncCardAndCascade` / `archiveCard` と同じ正規ロック階層（Level 1 → Level 2 → Level 3）であり安全。ただし統合前後の永続化と VCS 操作を明確にするため、単一カードの VCS マージ自体は Level 1 → Level 2 内で原子的に完結させ、他セッションからの並行 `transitionCard` / `updateCard` とのレースを防ぐ。
2. **VCS 本流マージ呼び出し（`[D-1805]`, `[D-1806]`）**:
   - `jjDriver.integrateCardIntoMainline(...)` を呼び出し、`MainlineMergeResult` で分岐する:
   - **分岐 A: `integrated` / `alreadyIntegrated` / `skippedEmpty`**:
     1. カードに `integrationStatus`（`integrated` または `skippedEmpty`）、`integratedCommitId`、`integrationMergeChangeId`、`integratedAtUtc`、`integratedBy`、`integrationOpId`、`hasConflicts: false`、`conflictedFiles: const []`、`diagnosticReason: null`、`discussionLog`（`eventKind: 'integrated'` または `'integration_skipped_empty'`）を記録。
     2. **Stacked 子カード追従**: 当該カードを `parentTaskId` とする未完了・未アーカイブの子カードが存在する場合、既存の `syncCardAndCascadeLocked` で子孫スタックを新しい親先頭へ追従させる（`[D-1813]`）。
     3. **`Kind: acceptance` の場合**: 続けて §3 の **`PlanStatusMainlineFinalizer`（`[D-1814]`）** を実行する。Finalizer が失敗した場合は Finalizer 側で `done -> needs_input` へ遷移し、以降の依存ゲート開放および自動アーカイブは **実行しない**。
     4. **`BoardEventKind.cardIntegrated` とチャット通知を発火**。
     5. **依存待機中カードの自動昇格**: §2.3（`[D-1812]`）に従い、全依存が充足した `backlog` カードを `backlog -> ready` へ自動遷移し、`assigneePersonaId != null`（または Mode A）なら `enqueueAutoDispatch` へ積む。
     6. **6 条件 AND 自動 WS アーカイブ**: §5（`[D-1816]`）に従い、当該カード（および親祖先連鎖）の `ws-card-*` 回収を試行する。
   - **分岐 B: `cardBaseConflict`（本流確定ベースとの競合・パターン B-1 隔離済み）**:
     1. 本流は `jj op restore` で無傷、コンフリクトマーカーは `ws-card-<cardId>` 内に展開済み。
     2. Stacked 子孫カードがある場合は `syncCardAndCascadeLocked` で子孫メタデータを更新。
     3. `BoardActorType.system` でカードを **`done -> BoardCardState.conflict`** へ遷移させ、`integrationStatus: BoardIntegrationStatus.conflict`, `hasConflicts: true`, `conflictedFiles: result.conflictedFiles`, `baseChangeId: result.newCardBaseChangeId ?? card.baseChangeId`, `commitId: result.latestCardCommitId ?? card.commitId`, `lastSyncedOpId: result.opId`, `diagnosticReason: 'MAINLINE_MERGE_CONFLICT'`, `discussionLog`（`eventKind: 'integration_conflict'`）を永続化する。
     4. `ws-card-<cardId>` は **絶対にアーカイブしない**。`BoardEventKind.cardIntegrationFailed` および `ChatNotificationBridge`（衝突ファイル一覧＋`retry_integrate` / 再実装アクション案内）を通知する。
   - **分岐 C: `mainlineWorkingCopyConflict`（人間の未確定本流 `@` (`H`) との単独競合）**:
     1. 本流 `H` もカード WS も `jj op restore` で無傷。
     2. `BoardActorType.system` でカードを **`done -> BoardCardState.needsInput`** へ遷移させ、`integrationStatus: BoardIntegrationStatus.conflict`, `conflictedFiles: result.conflictedFiles`, `diagnosticReason: PendingInputPrompt.reasonMainlineWorkingCopyConflict`, `pendingInput: PendingInputPrompt(question: '本流の未確定作業コピー (@) と競合しました。本流の変更を commit / stash / 整理した後に再統合を実行してください。', escalationReason: PendingInputPrompt.reasonMainlineWorkingCopyConflict, options: const <String>['本流を整理したので再統合する'], requestedAtUtc: nowUtc)` を永続化する。
     3. `BoardEventKind.cardIntegrationFailed` およびチャット通知を発火する。
   - **分岐 D: その他 `SyscallError` / `JjCliException`（ロック失敗・divergent change・本流既存競合等）**:
     1. `BoardActorType.system` でカードを **`done -> BoardCardState.blocked`**（本流既存競合等の人間介入案件は `needsInput`）へ遷移させ、`integrationStatus: BoardIntegrationStatus.failed`, `diagnosticReason: PendingInputPrompt.reasonMainlineIntegrationFailed`, エラー詳細を `discussionLog`（`eventKind: 'integration_failed'`）へ記録し、`BoardEventKind.cardIntegrationFailed` を発火する。
3. **解消後の手動／RPC 再統合（`BoardCoordinator.retryIntegrateCard`）**:
   - 対象カードの状態に応じ以下の 2 パターンのみを受け付け、**一度も独立レビュー承認を経ていない通常の `in_progress -> conflict` / `blocked` カード（`!card.isPostApprovalIntegrationEscalation`）は `ECONFLICT: INVALID_BOARD_TRANSITION` で拒否して職務分掌（SoD）を厳格維持する**:
     1. **既に `state == BoardCardState.done` で `integrationStatus != integrated && integrationStatus != skippedEmpty`**（手動統合モードや一時失敗後）: そのまま `integrator.enqueueAndWait(cardId, triggeredBy: ...)` を実行して統合結果を返す。
     2. **`card.isPostApprovalIntegrationEscalation == true`（一度承認 `done` を経て本流統合から `conflict` / `needsInput` / `blocked` へエスカレーションされたカード）で、競合・阻害要因が解消済みの場合**:
        - `!card.workspaceArchived && Directory(card.workspaceRoot).existsSync()` の場合、カード WS をスナップショットして `<W_c>` の `conflict == false` を確認。まだ `conflict == true` の場合は `ECONFLICT: CARD_STILL_HAS_CONFLICTS`（未解消ファイル一覧付き）で拒否する。
        - 解消確認後、まずカード上の `hasConflicts: false, conflictedFiles: const <String>[]` を反映したうえで、`[D-1802]` の統合エスカレーション復帰ルールに従い `BoardStateMachine.evaluateTransition`（`actorType: actorType`, `toState: BoardCardState.done`、`clearPendingInput: true`, `clearDiagnosticReason: true`）で `conflict | needsInput | blocked -> done` へ復帰保存し、続けて `integrator.enqueueAndWait(cardId, ...)` を実行する。パターン B-1 後は既に最新本流ベース上にリベース済みのため、1a Fast-Forward で即座に統合完了する。
        - なお、Bot にコンフリクト解消を再実装させる標準経路（`conflict -> in_progress -> review -> done`）でも、`done` 到達時に自動的に `BoardMainlineIntegrator` が起動して 1a FF 統合される。

---

## 2. `dependsOnCardIds` 実行依存グラフ・遷移ゲート・着手時最新本流追従（`[D-1811]`〜`[D-1813]`）

対象ファイル:
- `packages/agent_runtime/lib/src/board/workspace_task_ledger.dart`
- `packages/agent_runtime/lib/src/board/board_event_bus_runner.dart`

### 2.1 無副作用バリデーションと DFS 循環検出（`[D-1811]`）

すべての検証は `jj workspace add`（`allocateCardWorkspace`）や `store.save` を行う **前**（Phase 1 事前検査）に完結させ、違反時はファイル・VCS 副作用ゼロでエラーを返す:

1. **単票作成（`createCard` / `createTaskOrCard`）**:
   - `dependsOnCardIds` 内の各 `depId` について:
     - `depId == effectiveCardId` → `EINVAL: DEPENDENCY_CYCLE_DETECTED`
     - `!_cards.containsKey(depId)` → `EINVAL: DEPENDENCY_CARD_NOT_FOUND`
2. **一括作成（`batchCreateCards` / `BatchCreateCardItem`）**:
   - `BatchCreateCardItem` に `final List<String> dependsOnCardIds;`（既存 `cardId` **または** 同一バッチ内の `tempId` を指定可能、さらに明示フィールド `dependsOnTempIds` が渡された場合はマージ）を追加する。
   - Phase 1（無副作用事前検査）:
     1. 各アイテムの `dependsOnCardIds` 要素が「既存 `_cards` の `cardId`」または「バッチ内 `tempId`（`itemByTempId`）」のいずれかに一致することを確認。どちらにも無ければ `EINVAL: DEPENDENCY_CARD_NOT_FOUND`。
     2. バッチ内 `tempId` と既存 `_cards` を合わせた有向グラフ（辺: `card -> dep`、および `stackOnTempId` の親子辺）に対して 3 色 DFS（`unvisited` / `visiting` / `visited`）を実行し、閉路があれば `EINVAL: DEPENDENCY_CYCLE_DETECTED`（閉路パス `cyclePath` を `details` に格納）で拒否。
     3. Phase 2 の作成順序トポロジカルソート（現行 `stackOnTempId` 用の `visit(String tId)`）にバッチ内 `dependsOn` 辺も加えることで、先行カードの確定 `cardId` が必ず先に採番され、後続カードの `BoardCard.dependsOnCardIds` には解決済みの実 `cardId` リストが格納される！
3. **カード更新（`updateCard`）**:
   - `List<String>? dependsOnCardIds` パッチ引数を追加（`null` は変更なし、空リスト `[]` は依存クリア）。
   - 指定時は存在確認（`EINVAL: DEPENDENCY_CARD_NOT_FOUND`）および `_cards` 全体の仮想更新後グラフに対する 3 色 DFS 循環検査（`EINVAL: DEPENDENCY_CYCLE_DETECTED`）を実行する。
   - さらに当該カードが既に `state == ready || state == inProgress` であるときに未充足の依存先を追加しようとした場合は、`ECONFLICT: UNMET_CARD_DEPENDENCIES` で拒否する。

### 2.2 「`done` かつ本流統合完了」遷移ゲートと自動 `ready` 昇格（`[D-1812]`）

1. **依存充足判定関数 `bool isDependencySatisfiedLocked(BoardCard dep)`**:
   - `if (dep.state != BoardCardState.done) return false;`
   - **自動統合有効時（標準）**:
     - `if (!dep.integrationStatus.isSatisfiedForDependency) return false;`（`not_integrated` / `integrating` / `conflict` / `failed` の間は `false`！）
     - `if (dep.parseAoDevHeader()?.kind == 'acceptance' && dep.finalizerCommitId == null) return false;`（`acceptance` カードは Finalizer コミット完了まで `false`）
   - ※ 旧版から読み込んだレガシー完了カードへの配慮: `restoreAndReconcile` 時に `state == done && integrationStatus == notIntegrated` のカードがあれば、本流 `jj log` で `<W_c>` 到達または `empty` を確認して `integrated` / `skippedEmpty` へ自動補完するため、旧版 `done` カードへの依存も正しく機能する。
2. **遷移ゲートの強制箇所**:
   - `createTaskOrCard`: `effectiveState == BoardCardState.ready || effectiveState == BoardCardState.inProgress`（`autoStart: true` を含む）かつ未充足依存がある場合、WS 作成前に `SyscallError(code: SyscallErrorCode.econflict, reason: 'UNMET_CARD_DEPENDENCIES', message: '...', details: {'cardId': ..., 'unmetDependencyCardIds': unmet})` で拒否。
   - `batchCreateCards`: 明示的に `initialState: ready` / `inProgress` が指定されたアイテムに未充足依存（同一バッチ内先行アイテムへの依存を含む）がある場合は Phase 1 で `ECONFLICT: UNMET_CARD_DEPENDENCIES` を返す。`autoStartFirst: true` の場合は「未充足依存が 0 件の先頭アイテム」のみを `ready` として起動対象にし、依存付きの後続アイテムは `backlog` で作成する。
   - `transitionCard` および `markCardInProgressForDispatch`: `toState == BoardCardState.ready || toState == BoardCardState.inProgress` の際、`unmetDependencyCardIdsLocked(card)` が 1 件以上あれば `ECONFLICT: UNMET_CARD_DEPENDENCIES`（`details['unmetDependencyCardIds']` 付き）で拒否。
3. **統合確定直後の `backlog -> ready` 自動昇格**:
   - `BoardMainlineIntegrator` でカード統合（＋`acceptance` なら Finalizer）が確定した直後、`_cards.values`（`BoardCard.comparePriority` 順）から `c.state == BoardCardState.backlog && c.dependsOnCardIds.isNotEmpty && unmetDependencyCardIdsLocked(c).isEmpty` を満たす全カードを抽出する。
   - 各カードを `actorType: BoardActorType.system`, `actorId: 'auto_integrator'` で `backlog -> BoardCardState.ready` へ遷移（`discussionLog` に `eventKind: 'dependency_ready_promoted'` を記録）し、`BoardEventKind.cardTransitioned` を発火する。
   - `promoted.assigneePersonaId != null || !isBotMode` のカードについては、`coordinator.enqueueAutoDispatch(promoted.cardId)` を呼び出して自動的に実行を開始する。

### 2.3 着手時の未着手ルートカード最新本流追従リベース（`[D-1813]`）

`packages/agent_runtime/lib/src/board/board_event_bus_runner.dart` の `_executeCardImplementation(BoardCard initialCard)` 冒頭（`markCardInProgressForDispatch` 成功直後、アクターセッション `openOrRestoreSession` / `turnRunner` 起動前）に以下を組み込む:

1. **対象条件**:
   - `card.parentTaskId == null`（ルートカード。Stacked 子カードは親統合時の `syncCardAndCascade` および既存の `_ensureCardWorkspaceUpToDate` で親に追従するため除外）
   - `card.reworkCount == 0 && card.implementedByPersonaIds.isEmpty`（初回着手であり再作業・レビュー差し戻しではない）
   - `!card.workspaceArchived`
2. **実行内容**:
   - `WorkspaceTaskLedger.catchUpUnstartedRootCardToMainline(cardId)` を呼び出す。
   - 内部で `[D-1807]` `jjDriver.rebaseUnstartedCardToLatestMainline(...)` を実行し、`rebased == true` の場合:
     - `card.baseChangeId = newBaseChangeId`, `card.commitId = latestCommitId`, `card.lastSyncedOpId = opId` を `store.save` で永続化。
     - `pubspecChanged == true && resolvePubOffline` の場合、`_cardMutex` 外で `JjWorkspaceOps.runDartPubGetOfflineSafe(card.workspaceRoot)` をベストエフォート実行する。
   - 更新後の最新 `BoardCard` インスタンスを後続の `_attachCardRuntimeToConfig` / `_bindCardWorkspaceToSession` へ渡すことで、エージェントの初回ターン開始時点で先行カードの全本流マージ成果物が `ws-card-<cardId>` ディスク上に 100% 存在する状態を保証する。

---

## 3. `PlanStatusMainlineFinalizer`（`[D-1814]`）

対象ファイル: `packages/agent_runtime/lib/src/board/plan_status_mainline_finalizer.dart`（新規、LLM 呼び出しゼロ・`CardBudget` 消費ゼロの決定論的 Pure Dart コンポーネント）

### 3.1 起動条件と 5 段階事前検証（Fail-Closed）

`BoardMainlineIntegrator` でカード `<card>` の本流マージ（`integrated` または `skippedEmpty`）が完了した直後、`final header = card.parseAoDevHeader()` が非 `null` かつ `header.kind == 'acceptance'` である場合に起動する。

1. **パス境界検証**:
   - `normPlanDir` が `docs/plan_` で始まり、`..` やシンボリックリンク脱出を含まず、`targetWorkspaceDir` 配下の `<targetWorkspaceDir>/<normPlanDir>/90_status.md` および `<targetWorkspaceDir>/docs/plan_index.md` が通常ファイルとして実在することを確認。
2. **`90_status.md` 状態検証（実書式 `state: accepting` 準拠）**:
   - UTF-8 として読み込み、先頭メタデータ領域に `RegExp(r'^(?:-\s*)?state:\s*accepting\b', multiLine: true)`（正規形は箇条書き無しの `state: accepting`、旧 `- state: accepting` も読み取り許容。既に `^(?:-\s*)?state:\s*done\b` かつ `card.finalizerCommitId != null` なら冪等成功）が存在することを確認。`planning` / `planned` / `ready` / `implementing` / `replanning` 等の場合は前提未達エラーとする。
3. **全対象 `changeId` の本流到達・無競合検証**:
   - 対象プランの `changeId` 集合を以下から収集する:
     - ボード上で `c.parseAoDevHeader()?.planDir == normPlanDir && c.state == BoardCardState.done && c.integrationStatus == BoardIntegrationStatus.integrated` である全カードの `workingChangeId`（および当該 `acceptance` カードの `workingChangeId`、`skippedEmpty` カードは除外）。
     - `90_status.md` の `## 本流統合状態` 内 `- **対象 \`changeId\`**:` 行（正規表現 `^-\s*(?:\*\*対象\s*`?changeId`?\*\*|対象\s*`?changeId`?)\s*:\s*(.+)$`）に明記された有効な `[k-z]{8,32}` トークン（バッククォート `` ` ``・カンマ・空白を除去して抽出し、`-` や `未定` 等のプレースホルダは除外）。
   - `jjDriver` で本流履歴 `(::@- ~ root()) | (::@ ~ root())` 内に上記全 `changeId` が到達済みであり、かつ本流 `@` / `@-` に `conflict == true` が無いことを検証する。
4. **全 `今回実装` REQ の Acceptance 合格検証（`ID` / `REQ` 列およびセル装飾対応）**:
   - `90_status.md` 内の `RegExp(r'^##\s+REQ\s*の実装・受け入れ', multiLine: true)` セクション直下の Markdown 表をパースする。
   - ヘッダ行の各セルから前後の空白・バッククォート `` ` ``・太字 `**` を除去したうえで、要件識別子列（**`ID` または `REQ`**、大文字小文字区別なし）・`状態` 列・`Acceptance` 列のインデックスを動的に特定する。
   - 各データ行のセル値からも前後の空白・バッククォート `` ` ``・太字 `**` を除去して正規化し、`状態` 列が `今回実装` である行が 1 行以上存在し、かつそのすべての行で `Acceptance` 列の正規化値（小文字化）が `pass` で始まる（例: `` `pass` ``, `pass`, `pass (EX-01承認)`, `pass（EX承認済み）`）ことを検証する。`unverified`, `fail`, `human-pending`, `-`, 空欄が 1 件でもあれば失敗とする（`対象外` / `後続移管` 行は検査対象外）。
5. **`docs/plan_index.md` 対象プラン行検証**:
   - `docs/plan_index.md` の 6 列テーブル（`| plan | tier | summary | state | completed | notes |`）から、`plan` 列が `<planFolderName>`（`p.posix.basename(normPlanDir)`、バッククォート `` `plan_...` `` やリンク記法 `[plan_...](...)` も許容）に一致する行がちょうど 1 行存在することを確認。
6. **人間の未確定 `@` 衝突保護**:
   - `jj diff --summary -r @ -- <normPlanDir>/90_status.md docs/plan_index.md` を確認し、人間の未確定 `@` 上でこの 2 ファイル自体が編集中であれば上書き事故防止のため `MAINLINE_WORKING_COPY_CONFLICT` として失敗させる。

### 3.2 原子的 2 ファイル更新とパス限定クローズコミット・失敗時無改変保証

- **検証失敗時**:
  - ディスク上の `90_status.md` および `docs/plan_index.md` への書き込みは **0 バイト**。
  - `BoardActorType.system` で `acceptance` カードを **`done -> BoardCardState.needsInput`** へ遷移させ、`diagnosticReason: PendingInputPrompt.reasonPlanFinalizerFailed`、具体的な失敗理由を含む `pendingInput: PendingInputPrompt(..., escalationReason: PendingInputPrompt.reasonPlanFinalizerFailed, requestedAtUtc: nowUtc)` と `discussionLog`（`eventKind: 'plan_finalizer_failed'`）を保存する。`ws-card-*` はアーカイブせず保持する。
- **検証合格時**:
  1. `90_status.md` のテキストを `templates_receipt_90.md`（`[D-1821]` §5.3）と完全一致する正規書式で決定論的に更新:
     - 先頭 `state` 行（`^(?:-\s*)?state:\s*accepting\b.*$`）→ 正規形 **`state: done`** へ更新。
     - `RegExp(r'^##\s+本流統合状態.*$', multiLine: true)` セクション（括弧注記付き見出し `## 本流統合状態（6 項目必須...）` をそのまま維持。セクション自体が無い場合のみ `## 現在の進行` / `## 現在の状態` 直後または末尾へ `## 本流統合状態` を補完）配下の 6 項目を以下の太字＋バッククォート正規フォーマットで更新する:
       - ``- **統合状態**: `統合済み` ``
       - ``- **対象 `changeId`**: `<カンマ区切り changeId 一覧>` ``
       - ``- **確定 `commitId`**: `<card.integratedCommitId ?? '-'>` ``
       - ``- **統合手段**: `BoardMainlineIntegrator (jj new + PlanStatusMainlineFinalizer)` ``
       - ``- **統合者**: `system:auto_integrator` ``
       - ``- **統合後検証結果**: `全対象changeId本流到達: OK / 全今回実装REQ pass: OK / hasConflicts=false: OK` ``
     - `<normPlanDir>/progress/*.md` は一切削除・改変せず監査証跡として残す。
  2. `docs/plan_index.md` の該当プラン行の `state` 列を `done`、`completed` 列を `YYYY-MM-DD`（`clock().toUtc()`）へ更新。
  3. `JjDriver.runSerialized` 下で `preFinalizerOpId` を記録し、2 ファイルを一時ファイル経由で書き出した上で、**パス限定コミット**:
     `jj commit -m "finalize(${card.cardId}): close $planFolderName 90_status.md and plan_index.md" -- <normPlanDir>/90_status.md docs/plan_index.md`
     を実行する。
     - ※ `jj commit <paths...>` は `@` が空のときは `<F>` を確定コミット化して直上に新しい単一親空 `@` を切り、`@` に人間の別ファイル未確定編集 `H`（例: `human_wip.txt`）があるときも指定 2 ファイルだけを `@-`（`<F>`）として確定コミットし `human_wip.txt` を `@` に無傷で残す！万一失敗時は `jj op restore $preFinalizerOpId` で完全復元する。
  4. 生成された `@-`（`<F>`）の `change_id` と `commit_id`、最新 `opId` を取得し、`acceptance` カードに `finalizerChangeId`, `finalizerCommitId`, `integrationOpId` および `discussionLog`（`eventKind: 'plan_finalized'`）を記録する。

---

## 4. `ApprovalGate` 連携プラン一括 Squash オーケストレーション（`[D-1815]`）

対象メソッド: `BoardCoordinator.squashPlanCommits({String? planDir, String? cardId, String? message, required ApprovalGate? approvalGate, AuditLogger? auditLogger, required String sessionId, Pid pid = 1, CancellationToken? cancelToken})`

1. **対象カードと所属集合 $P$ の解決（Level 1 `_cardMutex` 短時間読み取り）**:
   - 引数 `planDir` または `cardId` から正規化 `normPlanDir` を特定し、ボード上の `c.parseAoDevHeader()?.planDir == normPlanDir` に一致する全カード `planCards` を収集（0 件なら `ENOENT: PLAN_CARDS_NOT_FOUND`）。
   - `planCards` 内に未完了カード（`state != done` または `!integrationStatus.isSatisfiedForDependency`、または `Kind: acceptance` で `finalizerCommitId == null`）が 1 枚でもあれば `ECONFLICT: PLAN_NOT_FULLY_INTEGRATED` で拒否。
   - 既に `planCards.every((c) => c.squashedCommitId != null)` の場合は `ECONFLICT: PLAN_ALREADY_SQUASHED` で拒否。
   - 所属 Change ID 集合 $P$: 各 `planCards` から非 `null` の `workingChangeId`（`integrationStatus == integrated` のもの）、`integrationMergeChangeId`、`finalizerChangeId` を収集。
2. **事前安全検査とプレビュー生成（履歴無改変）**:
   - `[D-1808]` `jjDriver.preflightPlanSquash(planChangeIds: P)` を実行。ガード①・②違反または未解決競合時は `ECONFLICT: PLAN_SQUASH_UNSAFE_RANGE` を即返却。
   - 既定コミットメッセージ（引数 `message` 未指定時）: `"feat(${p.posix.basename(normPlanDir)}): squash ${preflight.commitCount} plan commits"`。
3. **`ApprovalGate`（`RingDecision.askUser`）承認要求と監査ログ記録（`_cardMutex`・`jjDriver._mutex` の双方を解放した状態で待機！）**:
   - `ApprovalGate` が未接続（`null`）の場合は Fail-Closed で `EPERM: APPROVAL_GATE_REQUIRED` を返す。
   - `packages/agent_kernel/lib/src/approval_gate.dart` の実コンストラクタ型に完全準拠して `ApprovalRequest` を構築し、`approvalGate.evaluate(request, cancelToken: cancelToken)`（`RingDecision.askUser` 直通）を呼び出す:
     ```dart
     final approvalReq = ApprovalRequest(
       requestId: 'sq_${clock().toUtc().microsecondsSinceEpoch}_$pid',
       sessionId: sessionId,
       pid: pid,
       syscallName: 'board_plan_squash',
       title: 'Squash plan commits (${p.posix.basename(normPlanDir)}: ${preflight.commitCount} commits -> 1)',
       kind: 'edit',
       argsSummary: <String, dynamic>{
         'planDir': normPlanDir,
         'baseCommitId': preflight.shortBaseCommitId,
         'planTipChangeId': preflight.planTipChangeId,
         'commitCount': preflight.commitCount,
       },
       content: <Map<String, dynamic>>[
         <String, dynamic>{
           'type': 'content',
           'content': <String, dynamic>{
             'type': 'text',
             'text': preflight.diffPreview,
           },
         },
       ],
       metadata: <String, dynamic>{
         'planDir': normPlanDir,
         'commitCount': preflight.commitCount,
         'planChangeIds': P,
       },
     );
     ```
   - `interactive` 時は `AcpApprovalHandler` がクライアントへ `session/request_permission` を送出して人間承認を待ち、`allow_once` 自動承認モード時は Workbench ブリッジ（`kanban_acp_bridge.dart`）が `allow_once` 応答＋`'type': 'permission_auto_approved'`（`'autoApproved': true` 明示付与）を送出する。
   - `auditLogger != null`（`onBoardPlanSquash` から `session.bootstrap.auditLogger` を注入）の場合、承認応答時および圧縮完了／失敗時に `auditLogger.logSyscall(SyscallAuditRecord(..., syscall: 'board_plan_squash', decision: decision.isAllowed ? AuditDecision.approvedByUser : AuditDecision.deniedByUser, ...))` で承認オプション（`decision.option.wireValue`）と圧縮結果をデーモン監査シンク（`syscalls.jsonl`）へ確実に記録する。
   - 拒否（`!decision.isAllowed`）またはキャンセル時は履歴無改変で `EPERM: APPROVAL_DENIED` を返す。
4. **状態失効再検証と圧縮実行・非循環メタデータ記録**:
   - `[D-1808]` `jjDriver.executePlanSquash(...)` を呼び出す（承認待機中にリポジトリ状態が変化していた場合は `ECONFLICT: PLAN_SQUASH_STALE_STATE` で無改変中断）。
   - `statusMdUpdater` コールバックは `90_status.md` の `## 本流統合状態` 内へ `[D-1814]` と同一の太字＋バッククォート正規書式で以下を記録する（40 文字 `squashedCommitId` は SHA-1 自己参照矛盾を防ぐため `90_status.md` 本文には書かず、不変の `squashedChangeId` と元カード `changeId` リストを記録する）:
     - ``- **確定 `commitId`**: `change_id:<squashedChangeId>`（確定 40 文字 `commitId` はカード討論ログ `plan_squashed` を参照）``
     - ``- **統合手段**: `Plan Squash (1確定コミット圧縮: squashedChangeId=<squashedChangeId>)` ``
   - 成功後、Level 1 `_cardMutex` 下で全 `planCards` に `squashedChangeId`, `squashedCommitId`, `integratedCommitId: squashedCommitId`, `commitId: squashedCommitId`, `integrationOpId: result.opId` と `discussionLog`（`eventKind: 'plan_squashed'`, 確定 40 文字 `squashedCommitId` 明記）を保存し、`BoardEventKind.planSquashed` を発火して結果を返す。

---

## 5. 6 条件 AND 自動・連鎖 `ws-card-*` アーカイブと再起動収束（`[D-1816]`）

対象ファイル: `packages/agent_runtime/lib/src/board/workspace_task_ledger.dart`

### 5.1 未アーカイブ子孫判定（`hasUnarchivedDescendantsLocked`）の分離

- **現行コードの課題と解決**:
  - 現行 `_checkNoDescendants(cardId)` は `_cards` 内に `c.parentTaskId == cardId` のレコードが存在する限り常にエラーを返す。これはカードレコード自体を消す `deleteLeafTask` には正しいが、`archiveCard` はカードレコードを `_cards` に残すため、子カードを先に `archiveCard` しても親カードが永遠にアーカイブ不能になる。
  - そこで 2 つの判定を明確に分離する:
    1. `deleteLeafTask(cardId)` / `deleteCard(cardId)` 用: 既存コードおよび既存テスト契約（`board_persistence_and_restore_test.dart` / `kanban_server.dart`）どおり、`_cards` 上に子カードレコードが 1 件でも残っていれば **`ECONFLICT: TASK_HAS_DESCENDANTS`** で削除拒否。
    2. `archiveCard(cardId)` 用: **`hasUnarchivedDescendantsLocked(cardId)`** — 子孫カード（直接の子および再帰的孫以降）のうち **`!descendant.workspaceArchived`（隔離 WS が未アーカイブで生存中、またはカード自体が未完了）のものが 1 件でもある場合のみ `ECONFLICT: HAS_UNARCHIVED_DESCENDANT_WORKSPACES` で拒否** し、全子孫が `workspaceArchived == true`（または削除済み）であれば親 WS のアーカイブを許可する！

### 5.2 自動アーカイブの 6 つの AND 条件と親祖先連鎖回収

`tryAutoArchiveCardAndAncestorsLocked(String leafOrTargetCardId)`:
対象カード `c` について以下の **6 条件すべてが `true`** のときのみ `archiveCardLocked(c.cardId, abandonChange: false, actorType: BoardActorType.system, actorId: 'auto_integrator')` を実行する:
1. `!c.workspaceArchived` かつ `c.state == BoardCardState.done`
2. `c.integrationStatus == BoardIntegrationStatus.integrated || c.integrationStatus == BoardIntegrationStatus.skippedEmpty`（ストア永続化済み）
3. `c.integrationStatus == BoardIntegrationStatus.skippedEmpty`、または本流 `jj log`（`(::@- ~ root()) | (::@ ~ root())`）に `c.workingChangeId` が実在到達していること
4. `c.parseAoDevHeader()?.kind != 'acceptance' || c.finalizerCommitId != null`（`acceptance` カードでは Finalizer 完了済みであること）
5. `!hasUnarchivedDescendantsLocked(c.cardId)`（未アーカイブの子孫カードが 0 件であること）
6. `!eventBus.isCardActive(c.cardId)`（`WorkspaceTaskLedger.isCardActiveProbe`: 当該カードを実行中のアクティブセッション／レビュー／再開ジョブが 0 件であること）

- **実行内容と連鎖回収**:
  - `archiveCard` 実行時は **必ず `abandonChange: false`** を強制し（`done` カードに対する `abandonChange: true` 指定は本流コミット保護のため `EINVAL: CANNOT_ABANDON_INTEGRATED_CHANGE` で拒否）、`jj workspace forget ws-card-<cardId>` と `ws-card-<cardId>` ディレクトリ削除後、`workspaceArchived: true`・`discussionLog`（`eventKind: 'workspace_archived'`）を保存し `BoardEventKind.cardWorkspaceArchived` を発火する。冪等性のため既に `workspaceArchived == true` かつディレクトリ不在の場合はエラーとせず `alreadyArchived: true` で正常返却する。
  - 葉カードの自動アーカイブ完了時、手動 `archiveCard` 完了時、および `deleteLeafTask` 完了時には、`var parentId = target.parentTaskId;` を親方向へ辿り、親祖先カードが上記 6 条件をすべて満たしていれば **子 → 親 → 祖父母のボトムアップ順** で連鎖的に自動アーカイブする！

### 5.3 `restoreAndReconcile` の `workspaceArchived` 保護・`focusTask` ガード・`integrating` クラッシュ収束

1. **`workspaceArchived == true` カードのスキップ（`focusTask` を含む）**:
   - `restoreAndReconcile` の Step 3（WS 存在確認・`reattachCardWorkspace`・`WORKSPACE_MISSING_ON_RESTORE` による `blocked` 降格）において、`if (card.workspaceArchived) continue;` を最優先で判定する。これによりアーカイブ済み `done` カードがデーモン再起動後に誤って `blocked` へ降格されたり `ws-card-*` が再生成されたりすることを 100% 防止する。
   - 同様に `syncCardAndCascadeLocked`、`listTasksRefreshed`、`disposeWorkspaces`、および **`focusTask` 内の `driver.inspectTaskNodeMetadata` 呼び出し** でも `card.workspaceArchived == true`（または `!Directory(card.workspaceRoot).existsSync()`）のカードに対して `jj -R <card.workspaceRoot>` を呼ばず永続済みメタデータを維持したまま `driver.diffForTask(taskNode: toTaskNode(candidate))`（`42_spec_domain_and_jj_mainline_ops.md` §3.6 のメインリポジトリ履歴フォールバック）へ委譲する。
2. **`integrationStatus == integrating` クラッシュ中断カードの再起動収束（自動再実行禁止）**:
   - `restoreAndReconcile` 時に `card.integrationStatus == BoardIntegrationStatus.integrating` のカードを検出した場合、勝手にマージを再実行せず本流 `jj log`（`(::@- ~ root()) & change_id(<W_c>)`）を照会する:
     - **本流に `<W_c>` が到達済み** かつ（`Kind: acceptance` でない、または `90_status.md` が `state: done` で Finalizer コミット済み）の場合: `integrationStatus: BoardIntegrationStatus.integrated`、`integratedCommitId` を補完して `state: done` に収束させ、続けて §5.2 の 6 条件自動アーカイブを試行する。
     - **本流未到達**（または `Kind: acceptance` で Finalizer 未完）の場合: `BoardActorType.system` で `done -> BoardCardState.needsInput`、`integrationStatus: BoardIntegrationStatus.failed`、`diagnosticReason: PendingInputPrompt.reasonIntegrationInterruptedOnRestart`、`pendingInput: PendingInputPrompt(..., escalationReason: PendingInputPrompt.reasonIntegrationInterruptedOnRestart, requestedAtUtc: nowUtc)`（再統合 `board_retry_integrate` 案内）へ安全に遷移させる。

---

## 6. 検証手順（`REQ-01`〜`REQ-06` ランタイム層）

- `packages/agent_runtime/test/board_mainline_integrator_test.dart`:
  - 直列・並列 `done` カードの FIFO 統合（`Kind` 順ソート `plan -> wp -> acceptance` 検証）、`waitForIdle()` 待機、3 重冪等（同一カード二重 `enqueue` でマージ 1 回のみ）、コンフリクト時の `done -> conflict`（パターン B-1）および人間 dirty `@` 競合時の `done -> needs_input`、解消後の `retryIntegrateCard` による 1a FF 統合テスト。
- `packages/agent_runtime/test/board_card_dependencies_test.dart`:
  - `createCard` / `batchCreateCards`（`tempId` 間依存含む） / `updateCard` での存在しない ID・自己依存・2/3 ノード循環の無副作用 `EINVAL` 拒否、未統合／コンフリクト中依存カードがある状態での `ready` / `in_progress` 遷移 `ECONFLICT: UNMET_CARD_DEPENDENCIES` 拒否、統合確定直後の `backlog -> ready` 自動昇格＋自動ディスパッチ＋未着手ルートカードの最新本流 `rebase` 追従テスト。
- `packages/agent_runtime/test/plan_status_mainline_finalizer_and_squash_test.dart`:
  - `Kind: acceptance` 統合直後の `90_status.md`（`state: accepting -> done` + 6 項目）と `docs/plan_index.md`（`done` + 日付）の原子的クローズ、`progress/*.md` 保持、dirty `@` 上の別ファイル無傷保護、未達 REQ 混入時の無書き換え `done -> needs_input` テスト。
  - `squashPlanCommits` の `ApprovalGate` 拒否時無改変、プラン外コミット混入時 `PLAN_SQUASH_UNSAFE_RANGE` 拒否、承認待機中の本流変化時 `PLAN_SQUASH_STALE_STATE` 拒否、承認通過時の 1 コミット圧縮＋`@` 直上維持＋`squashedChangeId` / `squashedCommitId` 記録テスト。
- `packages/agent_runtime/test/board_workspace_auto_archive_test.dart`:
  - 6 条件 AND 自動アーカイブ（`abandonChange: false` で本流コミット保持）、親先行 `done` → 子 `done` 時のボトムアップ連鎖アーカイブ、`workspaceArchived: true` カードおよび `integrating` 中断カードの `restoreAndReconcile` 再起動収束テスト。
