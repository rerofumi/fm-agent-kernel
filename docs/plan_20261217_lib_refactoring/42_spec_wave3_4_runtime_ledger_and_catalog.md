# 42_spec_wave3_4_runtime_ledger_and_catalog — Wave 3〜4 カンバン台帳解体・ランタイム実行系 & Syscall カタログ詳細設計

- **対象要求**: `REQ-06`（Wave 3: カンバン台帳 GodClass 解体）、`REQ-07`（Wave 4: ランタイム実行系 & Syscall カタログ化）
- **担当設計項目 ID**: `[D-1913]` 〜 `[D-1919]`（全 7 項目）
- **対象パッケージ**: `packages/agent_runtime`
- **基準ソース版**: Git `HEAD` `503ba4c1cba242646ae194ce47cbd29fc98279f6`

---

## 1. Wave 3〜4 共通不変契約（ロック階層・副作用許容境界・設定優先順位）

Wave 3・Wave 4 の全設計項目（`[D-1913]`〜`[D-1919]`）にわたって、他文書と食い違わない単一の正本として以下の 2 つの横断規則を定める。

### 1.1 ロック階層と副作用の許容境界（Persistence-Before-Swap & Post-Unlock Emission）

`packages/agent_runtime` 内のすべての状態変更・VCS 操作・イベント配信・承認待機・LLM 推論は、以下の単方向ロック階層と副作用境界を厳守する（逆順取得およびロック保持中の外部 I/O 待機は一切禁止）。

```mermaid
flowchart LR
  L0["Level 0: ロック外領域\n・ActorSessionManager.runPrompt / LLM 推論\n・ApprovalGate.evaluate (人間承認待機)\n・BoardEvent / TeamEvent / ChatNotification 配信\n・BoardTransitionSubscriber パイプライン実行"]
  L1["Level 1: LedgerStateStore._cardMutex\n・WorkspaceTaskLedger の論理カード DAG\n・BoardCardStore.save / delete\n・_cards / _childrenByParent インメモリ更新"]
  L2["Level 2: JjDriver._mutex\n(JjRepositoryLockRegistry 共有ロック)\n・同一 .jj/repo 単位の VCS 排他操作"]
  L3["Level 3: JjCliRunner\n・jj サブプロセス単発実行"]

  L0 --> L1 --> L2 --> L3
```

1. **永続化先行（Persistence-Before-Swap）**:
   - `BoardCardStore.save(candidate)`（または `delete(cardId)`）が `SyscallResult.ok == true` で完了するまで、インメモリの `_cards`・`_childrenByParent` を一切書き換えない。
   - `ApprovalGate.evaluate` による人間承認待機（例: `BoardCoordinator.squashPlanCommits`）の前には、いかなる永続変更もコミットせず、かつ Level 1 / Level 2 ロックを一切保持しない。承認通過後に必ず台帳状態の再検証（Stale 検査）を行ってから VCS 操作および台帳永続化へ進む。
2. **ロック解放後配信（Post-Unlock Notification）**:
   - `onEmitEvent(BoardEvent)`、`onCardStateChanged(previous, updated)`、`onTransitionCommitted(BoardTransitionOutcome)`、`TeamEvent` 配信は、**必ず Level 1 `_cardMutex` を解放した後** にのみ発火させる。これにより、リスナー内からの `ledger.getCard(...)` 参照や連鎖トランザクション（`tryAutoArchiveCompletedCard`・依存昇格後の `enqueueAutoDispatch` 等）での再入デッドロックを構造的に根絶する。

### 1.2 セッション設定・モデル・推論強度・実行上限の優先順位（競合時の勝敗規則）

`KernelBootstrapConfig` 派生（`[D-1917]`）およびカード／チャット実行時の競合解決優先順位は以下の通り一意に固定する（上位が下位に勝つ）。

| 解決対象 | 優先順位（左が最優先 → 右がフォールバック） | 備考・例外規定 |
| :--- | :--- | :--- |
| **使用モデル** (`ModelResolver`) | 1. ターン単位 `modelOverride`（または `card.assignedModel`）<br>2. セッション明示選択（`sessionSelectedModel`、`value: "default"` で解除）<br>3. CLI/起動時明示指定（`startupModel`）<br>4. ペルソナ推奨モデル（`PersonaManifest.preferredModel`）<br>5. ペルソナ代替モデル（`PersonaManifest.fallbackModel`）<br>6. 起動時代替モデル（`startupFallbackModel`）<br>7. 組み込み既定モデル | 全候補に対して `ModelPolicy.validateModel` を適用（違反時は Fail-Closed）。 |
| **推論強度** (`ReasoningEffortResolver`) | 1. ターン単位 `reasoningEffortOverride`（または `card.assignedReasoningEffort`）<br>2. セッション明示選択（`sessionSelectedEffort`）<br>3. 起動時明示指定（`startupReasoningEffort`）<br>4. ペルソナ推奨値（`PersonaManifest.preferredReasoningEffort`）<br>5. プロバイダ／モデル既定（`null` / `'default'`） | **`sys_ask_persona` 相談セッションの特例**: 呼び出し元の `startupReasoningEffort` は意図的に継承せず（`null` クリア）、相談先ペルソナ自身の `preferredReasoningEffort` を優先解決させる（`[D-1007]` 維持）。 |
| **実行優先度** (`ExecutionPriority`) | 1. 明示 `explicitPriority`（`sys_ask_persona` / GroupChat は `high`、内省ジョブは `low`）<br>2. タスク／カード束縛（`hasBoundTask` または `contextId` が `task:` / `card:` 始まり → `normal`）<br>3. 対話既定（`high`）。Ring 3 子プロセスは親が `low` なら `low`、それ以外は `normal`。 | `ActorSessionManager.resolveTurnPriority` と `IsolateWorkerHost` で一貫維持。 |
| **ターン内上限・予算** (`ResourceQuota` / `CardBudget`) | 1. カード実行時は `CardBudget` 残枠（`remaining*`）と `pcb.quota` の小さい方（`_minNullable`）＋ `kanbanMaxStepsPerTurn`<br>2. 相談セッションはホスト固定 `PersonaConsultBudget` ミニバケット（LLM 引数からの拡張不可）<br>3. 通常チャットは `chatMaxStepsPerTurn`（動的 `maxStepsPerTurnProvider` 優先） | `computeSyscallLimitForSteps` によりステップ上限拡大時は `maxSyscallCountPerTurn` も連動引き上げ。 |

---

## 2. Wave 3 詳細設計：カンバン台帳 GodClass 解体（`REQ-06` / `[D-1913]`〜`[D-1915]`）

### [D-1913] `LedgerTransaction`（Unit of Work）と `LedgerStateStore` 基盤設計（対応: `REQ-06`）

#### ① 現状課題と対象ファイル
- **対象ファイル**: `packages/agent_runtime/lib/src/board/workspace_task_ledger.dart`（7,160 行）
- **現状課題**:
  - `WorkspaceTaskLedger` 内の 30 箇所以上の更新メソッドで、`final pendingEvents = <BoardEvent>[];` / `BoardCard? prevCardForHook;` / `await _cardMutex.synchronized(() async { final saveRes = await store.save(...); if (!saveRes.ok) return ...; _putCard(saved); pendingEvents.add(...); });` / `_emitAll(pendingEvents);` / `_notifyStateChangeIfChanged(prev, next);` という同一の手書きトランザクション制御が繰り返されている。
  - 新規操作を追加・改修するたびに「`store.save` 前の `_cards` 誤更新」「ロック保持中のイベント誤発火」「複数カード一括更新時の一部状態遷移コールバック呼び忘れ」が混入しやすい構造になっている。

#### ② 変更後のファイル構成・クラス／主要メソッド IF・データフロー
- **新規作成ファイル**: `packages/agent_runtime/lib/src/board/ledger_state_store.dart`（パッケージ内部実装、`agent_runtime.dart` からは非公開または内部共有）
- **主要クラス・インターフェース**:
  ```dart
  /// WorkspaceTaskLedger の単一 SSOT インメモリ状態・インデックス・Level 1 ロックを保有する状態ストア ([D-1913])。
  class LedgerStateStore {
    LedgerStateStore({
      required this.agentHomeDir,
      required String initialDefaultTargetWorkspaceDir,
      required this.store,
      required this.repoLockRegistry,
      required this.jjExecutable,
      required this.clock,
      required this.onEmitEvent,
      required this.onCardStateChangedProvider,
      JjDriver? primaryJjDriver,
    });

    final String? agentHomeDir;
    final BoardCardStore store;
    final JjRepositoryLockRegistry repoLockRegistry;
    final String jjExecutable;
    final DateTime Function() clock;
    final void Function(BoardEvent event) onEmitEvent;
    final void Function(BoardCard previous, BoardCard updated)? Function()
        onCardStateChangedProvider;

    /// Level 1 排他ミューテックス（公開せず runTransaction / runReadLocked 経由でのみ操作）。
    final AsyncMutex _cardMutex = AsyncMutex();

    // SSOT インメモリ辞書・親子隣接リスト・連番・ドライバキャッシュ
    String defaultTargetWorkspaceDir;
    JjDriver primaryJjDriver;
    bool isRestored = false;
    final Map<String, Pid> activePidByTaskId = <String, Pid>{};

    // ロック外からも安全に読める不変ビュー／単一キー参照
    List<BoardCard> get cards;
    List<BoardCard> get rootCards;
    BoardCard? getCard(String cardId);
    BoardCard? findCardByWorkingChangeId(String changeId);
    List<String> childIdsOf(String parentCardId);
    bool containsCard(String cardId);

    String nextCardId();
    String nextLegacyTaskId();
    void absorbCardSeq(String cardId);
    JjDriver jjDriverForRepo(JjRepositoryIdentity identity);
    JjDriver? jjDriverForCard(BoardCard card);
    JjDriver jjDriverForCardOrPrimary(BoardCard card);
    JjDriver buildJjDriverForDirectory(String dir, {bool allowMissingJj = false});

    /// Unit of Work トランザクション実行エントリポイント。
    /// Level 1 `_cardMutex` を取得して [action] を実行し、ロック解放後に
    /// コミット済みイベントと状態遷移コールバックを FIFO 順で配信する。
    Future<R> runTransaction<R>(
      Future<R> Function(LedgerTransaction tx) action,
    );
  }

  /// Level 1 `_cardMutex` 保持中のみ有効な Unit of Work コンテキスト ([D-1913])。
  class LedgerTransaction {
    /// `store.save(candidate)` 成功後にのみ `_cards` と `_childrenByParent` をアトミック更新する。
    /// [suppressStateChangeHook] が `true` の場合（起動時 `in_progress -> paused` 降格等）、
    /// `onCardStateChanged` キューへの積みを抑止する ([D-1406] 互換)。
    Future<SyscallResult<BoardCard>> saveCard(
      BoardCard candidate, {
      bool indexParentEdge = true,
      bool suppressStateChangeHook = false,
      BoardEvent? eventOnCommit,
    });

    /// `store.delete(cardId)` 成功後にのみ `_cards` / `_childrenByParent` / `activePidByTaskId` から除去する。
    Future<SyscallResult<bool>> deleteCardRecord(
      String cardId, {
      BoardEvent? eventOnCommit,
    });

    /// `restoreAndReconcile` 専用のインメモリ全クリア＆再構築フック（`_cardMutex` 保持中のみ許可）。
    void resetIndexForRestore();
    void putRestoredCardInMemory(BoardCard card, {bool indexParentEdge = true});
    void rebuildParentEdgesAfterTopologicalLoad();

    /// コミット確定済みの操作に対するイベントをロック解放後配信キューへ追加する。
    void emit(BoardEvent event);
    void emitAll(Iterable<BoardEvent> events);
  }
  ```
- **データフロー**:
  1. 各責務サービス（`[D-1914]`）は `stateStore.runTransaction((tx) async { ... })` を呼び出す。
  2. トランザクション内で Level 2 VCS 操作が必要な場合は、既に Level 1 `_cardMutex` を保持した状態で `jjDriver.*`（内部で Level 2 `JjDriver._mutex` → Level 3 `JjCliRunner`）を呼び出すため、**Level 1 → Level 2 → Level 3 の単方向ロック順序が 100% 維持**される。
  3. `await tx.saveCard(updated, eventOnCommit: ...)` は内部で `await store.save(updated)` を待ち、`saveRes.ok && saveRes.value != null` のときのみ ①旧カード `previous` の退避、②`_cards[id] = saved` と `_childrenByParent`（`parentTaskId` 付け替え時の旧親エッジ削除＋新親エッジ追加含む）の同期更新、③`absorbCardSeq(saved.cardId)`、④`eventOnCommit` の `_committedEvents` 追加、⑤`!suppressStateChangeHook && previous != null && previous.state != saved.state` の場合の `(previous, saved)` の `_committedTransitions` 追加を一括実行する。
  4. `_cardMutex.synchronized` ブロックを抜けた直後（ロック解放済み）の `finally` 節で、`_committedEvents` を FIFO 順に `onEmitEvent` へ配信し、続けて `_committedTransitions` を FIFO 順に `onCardStateChanged` へ配信する。

#### ③ エラー時・キャンセル時・状態失効時の振る舞い
1. **`store.save` / `store.delete` 失敗または例外発生時**:
   - `store.save` が `SyscallResult.failure` を返した、または I/O 例外をスローした場合、`_cards`・`_childrenByParent` は一切書き換わらず、`eventOnCommit` も `_committedTransitions` も積まれない（インメモリ状態汚染ゼロ・誤イベント発火ゼロ）。
2. **事前バリデーション／VCS プリフライト失敗時**:
   - `saveCard` 呼び出し前の検証エラー（SoD 違反、依存循環、アクティブ Run 競合等）で早期 return または例外送出した場合、コミット済みリストは空であるためイベント・コールバックは 0 件で終了する。
   - `batchCreateCards` のように複数ワークスペースを割り当てる処理で途中失敗した場合は、従来通り `tx.saveCard` 実行前に割り当て済み `jj workspace` をロールバック削除するため、ディスク・VCS・インメモリの 3 者が完全に初期状態へ戻る。
3. **複数カード順次保存の途中失敗時（`batchDeleteCards`・`restoreAndReconcile` 等）**:
   - 既に `store.save` / `store.delete` が成功してディスクへ確定した先行カード分のみが `_cards` と `_committedEvents` に反映されており、失敗したカード以降はメモリにもイベントにも入らないため、**常に「ディスク上の確定状態 == `_cards` メモリ状態 == 配信されるイベント列」の 1:1 整合**が保たれる。
4. **リスナーからの再入・例外隔離**:
   - ロック解放後のイベント配信中に外部リスナーの 1 つが同期例外を投げても後続イベント／状態遷移フックが脱落しないよう、各コールバック呼び出しを適切に保護（または既存契約どおり順次実行しつつトランザクション自体のロック状態を破壊しない）する。また、リスナー内から `ledger.getCard` や別トランザクションが呼ばれても `_cardMutex` は既に解放済みであるためデッドロックしない。

#### ④ 公開バレル／`src/` パス／純粋性テスト互換
- `LedgerStateStore` と `LedgerTransaction` は `packages/agent_runtime/lib/src/board/ledger_state_store.dart` に閉じ、`WorkspaceTaskLedger` の公開コンストラクタ・プロパティ（`isCardActiveProbe`, `onCardStateChanged` セッタ／ゲッタ含む）の型・挙動を一切変更しない。
- `E3-1`〜`E3-3` 準拠：`stdout` 参照 0 件。診断警告は `stderr.writeln` のみを使用する。

#### ⑤ `30_requirement.md` 受入条件の確認手順（`E1` / `E3`）
- **`E3`（コード照合）**:
  - `packages/agent_runtime/lib/src/board/` 配下で `_cardMutex` のフィールド宣言が `ledger_state_store.dart` の 1 箇所のみであり、すべての `store.save` / `store.delete` → メモリ反映 → ロック解放後イベント配信が `LedgerTransaction` 経由に一本化されていることを確認する。
- **`E1`（自動テスト）**:
  - 新規単体テスト `packages/agent_runtime/test/ledger_transaction_and_validator_test.dart` を追加し、① `store.save` 正常時のメモリ更新とロック解放後 FIFO イベント／`onCardStateChanged` 発火（コールバック内からの再入 `runTransaction` がデッドロックしないことの確認含む）、② `store.save` 失敗・例外時のインメモリ無変更＆イベント 0 件、③ `suppressStateChangeHook: true` 時の `onCardStateChanged` 非発火を自動検証する。

---

### [D-1914] `WorkspaceTaskLedger`（7,160 行）の 9 責務モジュール分解と `CardMutationValidator` 共通化・全 63 公開メンバ Facade 維持（対応: `REQ-06`）

#### ① 現状課題と対象ファイル
- **対象ファイル**: `packages/agent_runtime/lib/src/board/workspace_task_ledger.dart`（7,160 行・10 型＋`WorkspaceTaskLedger` 63 公開メンバ）
- **現状課題**:
  - ワークスペース全体で最大の 7,160 行 GodClass であり、イベント／DTO 定義、インメモリストア、3 色 DFS 循環検査、CRUD・一括作成、起動時 3-way 整合、Stacked Changes カスケード、ガバナンス遷移・予算精算、削除・6 条件ボトムアップ自動アーカイブ、本流統合・Plan Squash 入力解決の 9 責務が 1 ファイルに同居している。
  - さらに、カード ID／タイトル／上限値、Bot Home ペルソナ実在性、職務分掌（SoD）、`ModelPolicy`／`ReasoningEffort`、3 色 DFS 依存循環の検証ロジックが `WorkspaceTaskLedger`（`createTaskOrCard`, `updateCard`, `batchCreateCards`）、`persona_board_syscalls.dart`（`sys_dispatch_card`, `sys_board_update`）、`board_coordinator.dart`（`triggerCardReview`）、`board_rpc_handlers.dart` に重複実装されている。

#### ② 変更後のファイル構成・クラス／主要メソッド IF・データフロー
`packages/agent_runtime/lib/src/board/` 配下に以下の責務別モジュールを新設し、`workspace_task_ledger.dart` は全既存型を `export` しつつ全 63 公開メンバを 1:1 委譲する約 350〜450 行の Facade とする。

| 分解番号・責務 | ファイルパス（`packages/agent_runtime/lib/src/board/` 配下） | 収容クラス・主要メソッド |
| :--- | :--- | :--- |
| **① イベント・DTO・InMemoryStore** | `board_events.dart`<br>`board_ledger_models.dart`<br>`in_memory_board_card_store.dart` | ・`BoardEventKind`, `BoardEvent`, `BoardTransitionCommittedCallback`<br>・`BoardCascadeResult`, `TaskCascadeOutcome`, `PreparedCardAnswer`, `BoardBatchDeleteFailure`, `BoardBatchDeleteResult`, `BatchCreateCardItem`, `WorkspaceAllocationMode`<br>・`InMemoryBoardCardStore` |
| **② StateStore & Unit of Work** | `ledger_state_store.dart`（`[D-1913]`） | `LedgerStateStore`, `LedgerTransaction` |
| **③ DAG 検査器 & 共通検証ポリシー** | `board_dag_inspector.dart`<br>`card_validation_policy.dart` | ・`BoardDagInspector`: `childrenOf`, `hasDescendants`, `hasUnarchivedDescendantsLocked`, `isDependencySatisfiedLocked`, `unmetDependencyCardIds`, `unmetDependencyCardIdsLocked`, `descendantsInTopologicalOrder`, `wouldCreateParentCycle`, `detectDependencyCycle`（3 色 DFS）、`orderCardIdsForBatchDeletion`, `checkNoDescendants`<br>・`CardMutationValidator`（後述） |
| **④ CRUD・順列・一括作成** | `card_crud_service.dart` | `CardCrudService`: `updateDefaultTargetWorkspaceDir`, `createCard`, `createTaskOrCard`, `updateCard`, `reorderCards`, `batchCreateCards` |
| **⑤ 起動時 3-way 整合** | `board_restore_reconciler.dart` | `BoardRestoreReconciler`: `restoreAndReconcile`（`in_progress -> paused` 安全降格、親子トポロジカル登録、`jj workspace list` ＆ホストディレクトリ実在との 3-way 突合・再アタッチ／`WORKSPACE_MISSING_ON_RESTORE` 隔離、起動時自動アーカイブ収束） |
| **⑥ 積層タスク・カスケード同期** | `stacked_cascade_service.dart` | `StackedCascadeService`: `toTaskNode`, `getTaskNode`, `allTaskNodes`, `rootTaskNodes`, `syncWorkingCopyAndCascadeForPcb`, `listTasksRefreshed`, `focusTask`, `updateTaskMetadata`, `beginBoundTaskTurn`, `finishBoundTaskTurn`, `clearActivePid`, `editTaskFileAndCascade`, `integrateWorkers`, `syncCardAndCascade`, `syncAndCascade`, `syncCardAndCascadeLocked` |
| **⑦ ガバナンス遷移・再開・予算** | `card_governance_service.dart` | `CardGovernanceService`: `recordImplementer`, `transitionCard`, `prepareAnswerCardInput`, `pauseCardAtStepLimit`, `recordReviewFallbackNote`, `prepareTriggerCardReview`, `updateCardBudget`, `settleCardBudgetRun`, `markCardInProgressForDispatch`, `markCardConflict`, `updateCardCommitClean`, `recordRunFailure` |
| **⑧ 削除・自動アーカイブ** | `card_deletion_archive_service.dart` | `CardDeletionArchiveService`: `deleteCard`, `deleteCardWithCascade`, `batchDeleteCards`, `deleteLeafTask`, `archiveCard`, `archiveCardWithCascade`, `tryAutoArchiveCompletedCard`, `tryAutoArchiveCardAndAncestorsLocked`, `disposeWorkspaces`, `dispose` |
| **⑨ 本流統合・Plan Squash** | `card_mainline_integration_service.dart`<br>`plan_squash_service.dart` | ・`CardMainlineIntegrationService`: `beginCardIntegration`, `performCardMainlineIntegration`, `prepareRetryIntegrateCard`, `catchUpUnstartedRootCardToMainline`<br>・`PlanSquashService`: `readPlanSquashInputs`, `recordPlanSquashed` |

- **`CardMutationValidator`（`card_validation_policy.dart`）の共通 IF**:
  ```dart
  /// 台帳 CRUD・一括作成・Syscall・BoardCoordinator・RPC ハンドラで共有する単一カード検証器 ([D-1914])。
  final class CardMutationValidator {
    const CardMutationValidator._();

    /// Bot Home 内のペルソナ実在性を検証し、正規化済みディレクトリ名を返す（不在時は `ENOENT: PERSONA_NOT_FOUND`）。
    static SyscallResult<String?> validateOptionalPersona({
      required String? rawPersonaId,
      required String? agentHomeDir,
      required bool isBotMode,
      String roleLabel = 'Persona',
    });

    /// 職務分掌（SoD: assignee != reviewer、および既存 implementer 履歴との非重複）を検証する
    /// （違反時は `EPERM: SEGREGATION_OF_DUTIES_VIOLATION`）。
    static SyscallError? validateSegregationOfDuties({
      required String cardId,
      required String? assigneePersonaId,
      required String? reviewerPersonaId,
      Iterable<String> implementedByPersonaIds = const <String>[],
    });

    /// `assignedModel` と `assignedReasoningEffort` を `ModelIdentifier.parse`・[modelPolicy]・
    /// `ReasoningEffort.parseOptional` で一括検証する。
    static SyscallResult<({Object? canonicalModel, Object? canonicalEffort})>
        validateModelAndEffortPatch({
      required Object? rawModelOrUnset,
      required Object? rawEffortOrUnset,
      ModelPolicy? modelPolicy,
    });

    /// `maxReworks >= 0`, `maxReplans >= 0`, および `CardBudget` 整合性を検証する。
    static SyscallError? validateLimitsAndBudget({
      int? maxReworks,
      int? maxReplans,
      CardBudget? budget,
    });

    /// `dependsOnCardIds` の ID 書式正規化・重複排除・自己依存拒否・対象カード実在確認・
    /// 3 色 DFS 循環検査（`EINVAL: DEPENDENCY_CYCLE_DETECTED`）を一括実行する。
    static SyscallResult<List<String>> validateDependencyGraph({
      required String subjectCardId,
      required Iterable<String> rawDependsOnIds,
      required Map<String, List<String>> existingDepsByCardId,
      required bool Function(String id) cardExists,
    });

    /// Bot アクターによる `updateCard` パッチの保護フィールド変更ガードを検証する。
    static SyscallError? validateBotPatchGuard({
      required BoardActorType actorType,
      required String? actorId,
      required BoardCard existingCard,
      Map<String, dynamic>? rawPatch,
    });
  }
  ```

- **`WorkspaceTaskLedger` Facade が 100% 維持する全公開メンバ一覧**:
  - **静的メンバ（2）**: `WorkspaceTaskLedger.unset`, `WorkspaceTaskLedger.normalizeOptional`
  - **公開フィールド／コールバックプロパティ（13）**: `agentHomeDir`, `store`, `repoLockRegistry`, `jjExecutable`, `clock`, `resolvePubOffline`, `onEmitEvent`, `persistWorkspacesOnDispose`, `autoIntegrateOnDone`, `autoArchiveOnIntegrated`, `isCardActiveProbe`（get/set: `LedgerStateStore` 経由で全サービスが動的参照）, `onCardStateChanged`（get/set: `LedgerStateStore.onCardStateChangedProvider` が動的参照）, `stackedTaskManager`
  - **公開ゲッタ（7）**: `defaultTargetWorkspaceDir`, `isRestored`, `primaryJjDriver`, `cards`, `rootCards`, `allTaskNodes`, `rootTaskNodes`
  - **公開同期メソッド（14）**: `getCard`, `findCardByWorkingChangeId`, `toTaskNode`, `getTaskNode`, `childrenOf`, `hasDescendants`, `hasUnarchivedDescendantsLocked`, `isDependencySatisfiedLocked`, `unmetDependencyCardIds`, `unmetDependencyCardIdsLocked`, `descendantsInTopologicalOrder`, `jjDriverForRepo`, `jjDriverForCard`, `clearActivePid`
  - **公開非同期メソッド（44）**: `updateDefaultTargetWorkspaceDir`, `syncWorkingCopyAndCascadeForPcb`, `createCard`, `createTaskOrCard`, `updateCard`, `reorderCards`, `batchCreateCards`, `restoreAndReconcile`, `listTasksRefreshed`, `focusTask`, `updateTaskMetadata`, `beginBoundTaskTurn`, `finishBoundTaskTurn`, `editTaskFileAndCascade`, `integrateWorkers`, `syncCardAndCascade`, `syncAndCascade`, `recordImplementer`, `transitionCard`, `prepareAnswerCardInput`, `pauseCardAtStepLimit`, `recordReviewFallbackNote`, `prepareTriggerCardReview`, `deleteCard`, `deleteCardWithCascade`, `batchDeleteCards`, `deleteLeafTask`, `archiveCard`, `archiveCardWithCascade`, `tryAutoArchiveCompletedCard`, `beginCardIntegration`, `performCardMainlineIntegration`, `prepareRetryIntegrateCard`, `catchUpUnstartedRootCardToMainline`, `readPlanSquashInputs`, `recordPlanSquashed`, `updateCardBudget`, `settleCardBudgetRun`, `markCardInProgressForDispatch`, `markCardConflict`, `updateCardCommitClean`, `recordRunFailure`, `disposeWorkspaces`, `dispose`
  （※既存の公開シグネチャ・引数名・デフォルト値・戻り値レコード型を 1 つも欠かさず Facade 上に保持する。）

#### ③ エラー時・キャンセル時・状態失効時の振る舞い
- **アクティブカード変更・削除競合（状態失効／実行中保護）**:
  - `isCardActiveProbe?.call(cardId) == true` のカードに対する `targetWorkspaceDir` 再ターゲット（`CANNOT_RETARGET_ACTIVE_CARD`）、`force: false` での削除（`CARD_IS_ACTIVE`）、および自動アーカイブ 6 条件判定（アクティブ Run 中はアーカイブ不可）は、`LedgerStateStore` に渡されたプローブクロージャを各サービスがロック内で評価することで現行と同一のエラーコード（`ECONFLICT`）を返す。
- **起動時クラッシュ復元と欠損ワークスペース（状態失効後の再構成）**:
  - `BoardRestoreReconciler.restoreAndReconcile` は、クラッシュ前に `in_progress` だったカードを `paused` へ安全降格（無断 LLM 再開防止、`onCardStateChanged` 通知は抑止）し、`ws-card-<id>` ディレクトリが消失していても `.jj/repo` に `workingChangeId` コミットが残っていれば自動再アタッチ、コミット自体が失効していれば当該カードのみ `blocked`（`WORKSPACE_MISSING_ON_RESTORE`）へ隔離して他カードの復元を継続する。
- **本流統合失敗・競合発生時の隔離（本流無傷保証）**:
  - `CardMainlineIntegrationService.performCardMainlineIntegration` は、本流マージで競合や `PlanStatusMainlineFinalizer` 失敗が起きた場合、本流 `@` は `JjMainlineMergeOps` 側の `op restore` により無傷維持された状態で、カード側のみ `BoardActorType.system` エスカレーション遷移（`conflict` / `needs_input` / `blocked`）と `cardIntegrationFailed` イベントを記録する。

#### ④ 公開バレル／`src/` パス／純粋性テスト互換
- `packages/agent_runtime/lib/src/board/workspace_task_ledger.dart` から `board_events.dart`、`board_ledger_models.dart`、`in_memory_board_card_store.dart`、`card_validation_policy.dart` を `export` し、`packages/agent_runtime/lib/agent_runtime.dart` の `export 'src/board/workspace_task_ledger.dart';` 経由で全既存公開シンボルがそのまま解決される。
- `StackedTaskManager`（`packages/agent_runtime/lib/src/stacked_task_manager.dart`）および `BoardMainlineIntegrator` は引き続き `WorkspaceTaskLedger` Facade を受け取るため呼び出し側の変更は不要である。

#### ⑤ `30_requirement.md` 受入条件の確認手順（`E1` / `E3`）
- **`E3`（コード照合）**:
  - `workspace_task_ledger.dart` が上記 9 責務モジュールへ分割され、本体が Facade 化されていること、および `CardMutationValidator` が台帳・Syscall・Coordinator・RPC で共有されていることを確認する。
- **`E1`（自動テスト）**:
  - `packages/agent_runtime/test/` 配下の全カンバン・DAG・クラッシュ復元・SoD・本流統合・Plan Squash・自動アーカイブ・削除テスト（`board_persistence_and_restore_test.dart`, `kanban_ledger_shared_board_and_growth_status_test.dart` 等）および新規 `ledger_transaction_and_validator_test.dart` を実行し全件 pass を確認する。

---

### [D-1915] `persona_board_syscalls.dart` 依存逆転解消と `BoardCoordinator`・`BoardEventBusRunner` の責務分離（対応: `REQ-06`）

#### ① 現状課題と対象ファイル
- **対象ファイル**:
  - `packages/agent_runtime/lib/src/board/persona_board_syscalls.dart`（2,206 行、単一関数 `buildPersonaBoardSyscallDefinitions` 1,537 行）
  - `packages/agent_runtime/lib/src/board/board_coordinator.dart`（1,477 行）
  - `packages/agent_runtime/lib/src/board/board_event_bus_runner.dart`（1,674 行）
  - `packages/agent_runtime/lib/src/actor_session_manager.dart`（`CardResumeTarget` / `resolveCardResumeTarget`）
- **現状課題**:
  1. **依存の逆転（循環的結合）**:
     - ドメイン基盤である `WorkspaceTaskLedger`・`BoardCoordinator`・`GroupChatOrchestrator`・`PersonaInspectionService`・ACP サーバーが、上位の Syscall 定義ファイル `persona_board_syscalls.dart` を import して `resolveExistingPersonaIdInBotHome`・`listPersonaIdsInBotHome`・`resolveChatTargetPersona`・`TeamEvent`・`PersonaConsultBudget` を参照している。
     - また `WorkspaceTaskLedger.prepareAnswerCardInput` が `CardResumeTarget` と純粋計算関数 `ActorSessionManager.resolveCardResumeTarget` のためだけに上位の `actor_session_manager.dart` を import している。
  2. **`BoardCoordinator` の遷移後副作用直書きと Squash 監査ログ 5 重記述**:
     - `transitionCard` 成功後の学習フック・外部コールバック・`done` 時自動本流統合・`ready`/`rework`/`paused->in_progress` 自動ディスパッチが `if` 連鎖で直書きされ、`squashPlanCommits`（280 行）内に `SyscallAuditRecord` 生成コードが 5 箇所重複している。
  3. **`BoardEventBusRunner` の肥大化**:
     - 非同期キュー管理と、実装ターン実行・回答再開ターン実行・独立レビューターン実行・セッションへのカードワークスペース束縛ロジックが単一 1,674 行ファイルに混在している。

#### ② 変更後のファイル構成・クラス／主要メソッド IF・データフロー
1. **依存逆転の解消（単方向 DAG 確立）**:
   - `packages/agent_runtime/lib/src/board/persona_directory_router.dart`（新設）:
     - `defaultConsultMaxStepsPerTurn`, `defaultConsultMaxSyscallsPerTurn`, `defaultConsultMaxTotalTokens`, `PersonaConsultBudget`
     - `TeamEventKind`, `TeamEvent`
     - `ChatRouteResolution`, `listPersonaIdsInBotHome`, `resolveExistingPersonaIdInBotHome`, `personaExistsInBotHome`, `resolveChatTargetPersona`
     - 依存先は `dart:io`, `package:path`, `package:agent_kernel`, `package:agent_drivers` のみとし、`KernelBootstrap` や `BoardCoordinator` への依存を **0 件** とする。
   - `packages/agent_runtime/lib/src/board/card_resume_target_resolver.dart`（新設、または `board_ledger_models.dart` から再エクスポート）:
     - `CardResumeTarget` クラスおよび純粋静的関数 `resolveCardResumeTarget({required BoardCard card, String? agentHomeDir})` を配置する。
     - `ActorSessionManager.resolveCardResumeTarget` は同関数への 1 行委譲ラッパとして維持し、`actor_session_manager.dart` から `CardResumeTarget` を `export` することで既存呼び出し互換を 100% 保ちつつ、`WorkspaceTaskLedger` 群から `actor_session_manager.dart` と `persona_board_syscalls.dart` への逆方向 import を完全に除去する。
2. **`persona_board_syscalls.dart` の 3 分割**:
   - `persona_directory_router.dart`: 上記ペルソナ探索・メンション解決・`TeamEvent`・`PersonaConsultBudget`。
   - `persona_consult_runner.dart`: `PersonaConsultRunner`（`sys_ask_persona` の自己相談拒否、対象ペルソナ実在確認、読取専用 CSpace `{read, vcsRead, llmInfer, memManage}` と `PersonaConsultBudget`、`deriveChildSession` `[D-1917]` による短命 `KernelBootstrap` 構築、`TeamEvent` 発火、クォータ非合算の構造化 `usage` 返却）。
   - `board_syscall_descriptors.dart`: `sys_dispatch_card`, `sys_board_transition`, `sys_board_list`, `sys_board_update`, `sys_board_reorder` のスキーマ・`CardMutationValidator`（`[D-1914]`）検証・`SyscallAccessGuard`（`[D-1916]`）ガード・ハンドラ群。
   - `persona_board_syscalls.dart`: 定数（`sysAskPersonaName`〜`personaBoardSyscallNames`）、`export 'persona_directory_router.dart';`、`buildPersonaBoardToolSchemas`、`buildPersonaBoardSyscallDefinitions` を維持する薄い Facade。
3. **`BoardCoordinator` のパイプライン整理と `AuditedApprovalExecutor` 分離**:
   - `packages/agent_runtime/lib/src/board/board_transition_pipeline.dart`（新設）:
     ```dart
     class BoardTransitionContext {
       const BoardTransitionContext({
         required this.outcome,
         required this.actorType,
         required this.actorPersonaId,
         required this.comment,
       });
       final BoardTransitionOutcome outcome;
       final BoardActorType actorType;
       final String? actorPersonaId;
       final String? comment;
     }

     abstract interface class BoardTransitionSubscriber {
       Future<void> onTransitionCommitted(BoardTransitionContext context);
     }
     ```
     `BoardCoordinator` は既定で ① `LearningTransitionSubscriber`（`learningHooks.handleConfirmedTransitionLearning`）→ ② `CallbackTransitionSubscriber`（`onTransitionCommitted`）→ ③ `MainlineIntegrationTransitionSubscriber`（`autoIntegrateOnDone && toState == done` で `integrator.enqueue`）→ ④ `AutoDispatchTransitionSubscriber`（`ready` / `rework` / `paused -> in_progress` で `enqueueAutoDispatch`）を登録順序どおりに直列実行する。なお全カード状態変化に対する `ChatNotificationBridge.onCardStateChanged` は引き続き `ledger.onCardStateChanged` に結線し、`transitionCard` 以外の状態変化（`markCardConflict`, `pauseCardAtStepLimit`, 依存自動昇格等）でも通知が漏れない既存契約を維持する。
   - `packages/agent_runtime/lib/src/board/audited_approval_executor.dart`（新設）:
     - `AuditedApprovalExecutor`: Ring 2 `ApprovalGate` 承認要求・ロック非保持待機・承認後 Stale 再検証・本体実行・`AuditLogger.logSyscall` 記録（① Gate 不在 `deniedByPolicy`、② ユーザー拒否／キャンセル `deniedByUser`、③ 承認後 Stale 検知 `approvedByUser` + `ok: false`、④ 実行失敗 `approvedByUser` + `ok: false`、⑤ 実行成功 `approvedByUser` + `ok: true`）を単一テンプレートメソッドに統合し、`BoardCoordinator.squashPlanCommits` の 5 重監査ボイラープレートを解消する。
4. **`BoardEventBusRunner` の実行ランナー分割**:
   - `board_card_session_binder.dart`: `BoardCardSessionBinder`（カード用 `JjTxContext` 構築・ワークスペース `update-stale`・セッション束縛）および `BoardExecutionRunner`（`CardBudget` 残枠からの当 Run `ResourceQuota` 導出・実行後 `delta` 精算・`EDQUOT` / `kTurnStepLimitReasons` 判定）。
   - `board_implementation_runner.dart`: `BoardImplementationRunner`（`implement` / `resumeAnswer` ディスパッチ実行と完了後状態遷移・自動レビュー連鎖）。
   - `board_review_runner.dart`: `BoardReviewRunner`（独立 `:review` セッション実行、完了時フォールバック検証・注意喚起イベント発火）。
   - `board_event_bus_runner.dart`: `kTurnStepLimitReasons`, `BoardCardRunOutcome`, `BoardEventBusRunner`（カード別非重複ディスパッチキュー・キャンセル管理・完了後 6 条件自動アーカイブ試行）を保持し、`export 'board_card_session_binder.dart' show BoardExecutionRunner;` で全既存公開型を維持する。

#### ③ エラー時・キャンセル時・状態失効時の振る舞い
- **`squashPlanCommits` 承認待機中のキャンセル・状態失効**:
  - `ApprovalGate.evaluate` 待機中に `cancelToken` がキャンセルされた場合、`decision.cancelled == true` となり `EPERM: APPROVAL_DENIED`（`AuditDecision.deniedByUser`, `resultSummary: {'cancelled': true}`）を記録して本流・台帳無変更で終了する。
  - 承認待機中（ロック非保持）に別アクターがプラン所属カードを追加・変更・再統合した場合、承認直後の `ledger.readPlanSquashInputs` 再読取でカード集合または `planChangeIds` の不一致を検知し、`ECONFLICT: PLAN_SQUASH_STALE_STATE` で Fail-Closed 中断する。
- **カード実行中の削除・キャンセル（`cancelCardRun`）**:
  - キュー待機中のタスクは即座に除去して `completionCompleter` にキャンセル `StateError` を返し、実行中タスクは `CancellationTokenSource.cancel` で中断させた上で `finally` で `_activeCardIds` 等を確実に解放して `_idleWaiters` を起床させる。

#### ④ 公開バレル／`src/` パス／純粋性テスト互換
- `packages/agent_runtime/lib/agent_runtime.dart` の `export 'src/board/persona_board_syscalls.dart';`、`export 'src/board/board_coordinator.dart';`、`export 'src/board/board_event_bus_runner.dart';`、および `persona_directory_router.dart` の再エクスポートにより、公開 API は 100% 不変。

#### ⑤ `30_requirement.md` 受入条件の確認手順（`E1` / `E3`）
- **`E3`（コード照合）**:
  - `packages/agent_runtime/lib/src/board/` 内の台帳モジュール群（`workspace_task_ledger.dart` および 9 分割サービス）に `persona_board_syscalls.dart` および `actor_session_manager.dart` への import が **0 件** であることを確認する。
  - `BoardCoordinator.squashPlanCommits` の監査ログ生成が `AuditedApprovalExecutor` に集約され、`transitionCard` 後処理が `BoardTransitionSubscriber` パイプライン化されていることを確認する。
- **`E1`（自動テスト）**:
  - `packages/agent_runtime/test/` および `packages/agent_acp/test/` のペルソナ相談（`sys_ask_persona` 再帰拒否・予算分離）、メンション解決、カード自動ディスパッチ／自動レビュー／回答再開、Plan Squash 承認拒否・Stale 検知・監査ログテストが全件 pass することを確認する。

---

## 3. Wave 4 詳細設計：ランタイム実行系 & Syscall カタログ化（`REQ-07` / `[D-1916]`〜`[D-1919]`）

### [D-1916] `SyscallCatalog`（`SyscallCatalogEntry`）と宣言的 `SyscallAccessGuard` 設計（対応: `REQ-07`）

#### ① 現状課題と対象ファイル
- **対象ファイル**:
  - `packages/agent_runtime/lib/src/process_syscalls.dart`（`defaultSyscallRequiredRights`, `groupChatDeniedSyscalls`, `_consultAndRing3ExcludedBoardSyscalls`, `webResearcherAllowedToolNames`, `filterToolSchemasForPcb`）
  - `packages/agent_runtime/lib/src/bootstrap/session_context_compiler.dart`（`SessionContextCompiler.buildAllToolSchemas`, `buildLeadToolSchemas`）
  - `packages/agent_runtime/lib/src/kernel_bootstrap.dart`（`KernelBootstrap.create` 内の個別 `registerIfAllowed` 列挙）
  - `packages/agent_runtime/lib/src/process_runner.dart`（`LeadAgent.passGateMutatingBoardTools`）
  - `packages/agent_runtime/lib/src/board/persona_board_syscalls.dart` & `shared_board_syscalls.dart`（手書きの `checkNewBoardSyscallAccess` / `checkBotTaskAccess` ガード重複）
- **現状課題**:
  - 新しいシステムコールを 1 つ追加するたびに、①定義／スキーマ、②`defaultSyscallRequiredRights`、③`groupChatDeniedSyscalls` / `_consultAndRing3ExcludedBoardSyscalls` / `filterToolSchemasForPcb`、④`SessionContextCompiler.buildAllToolSchemas`、⑤`KernelBootstrap.create` の登録処理、⑥`LeadAgent.passGateMutatingBoardTools`（さらに Wave 5 の `AcpEventMapper`）の 6〜7 ファイルを横断修正する必要があり、露出フィルタの片側追記漏れリスクが高い。

#### ② 変更後のファイル構成・クラス／主要メソッド IF・データフロー
- **新規作成ファイル**:
  - `packages/agent_runtime/lib/src/syscalls/syscall_access_guard.dart`
  - `packages/agent_runtime/lib/src/syscalls/syscall_catalog.dart`
  - `packages/agent_runtime/lib/src/syscalls/process_syscall_descriptors.dart`（`process_syscalls.dart` から `sys_spawn` 16 項目検証・`SpawnSpec` パース・`sys_wait`/`sys_kill`/`sys_exit`/`sys_send`/`sys_recv` 記述子を分離）
- **宣言的 `SyscallAccessGuard` の設計**:
  ```dart
  /// validateArgs 時（pcb == null）と handler 実行時（pcb != null）の双方で一貫評価できる宣言的アクセスガード ([D-1916])。
  class SyscallAccessContext {
    const SyscallAccessContext({
      required this.executionRoots,
      required this.runPhase,
      required this.isConsultSession,
      required this.isGroupChatSession,
      this.pcb,
    });

    final ExecutionRoots executionRoots;
    final SessionRunPhase runPhase;
    final bool isConsultSession;
    final bool isGroupChatSession;
    final ProcessControlBlock? pcb;
  }

  final class SyscallAccessGuard {
    const SyscallAccessGuard(this._checks);

    static const SyscallAccessGuard none = SyscallAccessGuard(<SyscallError? Function(SyscallAccessContext)>[]);

    /// Ring 3 子プロセスからの呼び出しを拒否 (`EPERM: RING3_SYSCALL_DENIED`)。
    factory SyscallAccessGuard.denyRing3({String? message});

    /// `isConsultSession == true` での呼び出しを拒否
    /// （`sys_ask_persona` 用の `RECURSIVE_PERSONA_CONSULT_DENIED` 等、カスタム reason 指定対応）。
    factory SyscallAccessGuard.denyConsultSession({
      String reason = 'CONSULT_MUTATION_DENIED',
      String? message,
    });

    /// `isGroupChatSession == true` での呼び出しを拒否 (`EPERM: GROUP_CHAT_SYSCALL_DENIED`)。
    factory SyscallAccessGuard.denyGroupChat({String? message});

    /// Mode B/C (`executionRoots.isBotMode && agentHomeDir != null`) を必須化 (`EPERM: BOT_MODE_REQUIRED`)。
    factory SyscallAccessGuard.requireBotMode({String? message});

    /// `runPhase == SessionRunPhase.task` を必須化 (`EPERM: PHASE_SYSCALL_DENIED`)。
    factory SyscallAccessGuard.requireTaskPhase({String? message});

    /// 複数ガードを宣言的順序で合成し、`SyscallDefinition` の `validateArgs` と `handler` の先頭へラップ適用する。
    static SyscallAccessGuard compose(List<SyscallAccessGuard> guards);
    SyscallError? evaluate(SyscallAccessContext context);
    SyscallDefinition wrap(
      SyscallDefinition definition,
      SyscallAccessContext Function({ProcessControlBlock? pcb}) contextBuilder,
    );
  }
  ```
- **`SyscallCatalog` と `SyscallCatalogEntry`（`SyscallDescriptor`）の設計**:
  ```dart
  /// 単一システムコールの露出条件・必要権限・PassGate 特性を表す不変ポリシーフラグ ([D-1916])。
  class SyscallExposurePolicy {
    const SyscallExposurePolicy({
      this.minStage = 1,
      this.allowedInBootstrapPhase = false,
      this.bootstrapPhaseOnly = false,
      this.allowedInRing2 = true,
      this.allowedInRing3 = true,
      this.allowedInWebResearcher = false,
      this.requiresWorkspaceNetIsolation = false, // Workspace ⊕ Net 排他対象 (web_search / web_fetch)
      this.allowedInConsultSession = true,
      this.allowedInGroupChat = true,
      this.requiresBotModeTaskPhase = false,
      this.requiresSkillsMounted = false,
      this.requiresMcpManagerOrStage3 = false,
      this.requiresStackedTaskManagerOrStage3 = false,
      this.requiresStructuredStopEnabled = false,
      this.opensPassGateOnMutation = false,
      this.exposeSchemaToLlm = true, // sys_llm_chat, sys_request_approval, skill_mutation 等は false
    });
    // ...各 final フィールド
  }

  /// スキーマ構築・定義構築・必要 CapRight・露出ポリシーを一体化したカタログエントリ ([D-1916])。
  class SyscallCatalogEntry {
    const SyscallCatalogEntry({
      required this.name,
      required this.requiredRight,
      required this.exposure,
      this.schemaBuilder,
      this.definitionBuilder,
    });

    final String name;
    final CapRight requiredRight;
    final SyscallExposurePolicy exposure;
    final SyscallToolSchema? Function(SyscallSchemaBuildContext ctx)? schemaBuilder;
    final SyscallDefinition? Function(SyscallRuntimeBindContext ctx)? definitionBuilder;
  }

  /// 全標準システムコールを一元管理し、権限表・スキーマ列・PCB フィルタ・Gate 登録を導出する単一カタログ ([D-1916])。
  final class SyscallCatalog {
    static final List<SyscallCatalogEntry> entries = ...; // 全標準 Syscall を登録
    static final Map<String, SyscallCatalogEntry> entriesByName = ...;

    /// `defaultSyscallRequiredRights` と完全一致する不変マップを単一カタログから自動導出。
    static final Map<String, CapRight> requiredRightsByName = ...;

    /// `groupChatDeniedSyscalls` と完全一致する不変セットを自動導出。
    static final Set<String> groupChatDeniedNames = ...;

    /// `webResearcherAllowedToolNames`（5 ツール）を自動導出。
    static final Set<String> webResearcherAllowedNames = ...;

    /// `LeadAgent.passGateMutatingBoardTools`（5 ツール）を自動導出。
    static final Set<String> passGateMutatingBoardToolNames = ...;

    /// `SessionContextCompiler.buildAllToolSchemas` の導出実装（`extraToolSchemas` 合成対応）。
    static List<SyscallToolSchema> buildSchemasForPhase(SyscallSchemaBuildContext ctx);

    /// `filterToolSchemasForPcb` の導出実装（未知のカスタム `extraToolSchemas` も `requiredRightsBySyscall` で透過サポート）。
    static List<SyscallToolSchema> filterSchemasForPcb({
      required ProcessControlBlock pcb,
      required List<SyscallToolSchema> allSchemas,
      Map<String, CapRight>? requiredRightsBySyscall,
      bool alwaysExposeSkillReadTools = false,
      bool isConsultSession = false,
      bool isGroupChatSession = false,
    });

    /// `KernelBootstrap.create` 用のアクティブ `SyscallDefinition` 一括生成＆ `SyscallGate` 登録（`extraSyscalls` 対応）。
    static void registerDefinitionsToGate({
      required SyscallGate gate,
      required SyscallRuntimeBindContext ctx,
      List<SyscallDefinition> extraSyscalls = const <SyscallDefinition>[],
    });
  }
  ```
- **単一カタログからの自動導出と既存公開 API 互換ラッパ**:
  - `process_syscalls.dart`: `defaultSyscallRequiredRights`、`groupChatDeniedSyscalls`、`webResearcherAllowedToolNames`、`filterToolSchemasForPcb`、`buildProcessSyscallDefinitions`、`buildProcessToolSchemas` の既存公開シグネチャを維持し、すべて `SyscallCatalog` / `process_syscall_descriptors.dart` を参照・委譲する（定数マップ／セットとカタログ導出値の 100% 一致を単体テストで強制）。
  - `SessionContextCompiler.buildAllToolSchemas` / `buildLeadToolSchemas`、`KernelBootstrap.create`、`LeadAgent.passGateMutatingBoardTools` はすべて `SyscallCatalog` を唯一の情報源として参照する。なお、Prefix KV キャッシュ安定性のため、`filterSchemasForPcb` の辞書順ソート（`a.name.compareTo(b.name)`）と Stage 1 非フィルタ経路の順序は現行と 100% 同一に保つ。

#### ③ エラー時・キャンセル時・状態失効時の振る舞い
- **権限・リング・フェーズ違反時の Fail-Closed 拒否**:
  - LLM がプロンプトインジェクション等で露出外ツール名を直接指定して呼び出した場合でも、`SyscallGate` 未登録なら `ENOSYS`、登録済みで Ring / フェーズ / Bot モード / Consult 違反なら `SyscallAccessGuard` が `validateArgs`（承認ゲート到達前）および `handler` の双方で即座に既存の正確な `SyscallErrorCode.eperm`（`RING3_SYSCALL_DENIED`, `CONSULT_MUTATION_DENIED`, `RECURSIVE_PERSONA_CONSULT_DENIED`, `BOT_MODE_REQUIRED`, `PHASE_SYSCALL_DENIED`）を返して遮断する。
- **フェーズ遷移後（`bootstrap -> task`）のコンテキストリロード**:
  - `sys_persona_bootstrap_commit` 完了後の次ターン開始時、`KernelBootstrap.reloadContext()` が `SyscallCatalog.buildSchemasForPhase` を `SessionRunPhase.task` で再評価し、更新後のツールスキーマを Segment 0 へ反映する。

#### ④ 公開バレル／`src/` パス／純粋性テスト互換
- `packages/agent_runtime/lib/agent_runtime.dart` から `src/syscalls/syscall_catalog.dart` と `src/syscalls/syscall_access_guard.dart` を追加エクスポートしつつ、`process_syscalls.dart`・`session_context_compiler.dart`・`process_runner.dart` の全既存公開関数・定数を 100% 維持する。

#### ⑤ `30_requirement.md` 受入条件の確認手順（`E1` / `E3`）
- **`E3`（コード照合）**:
  - `KernelBootstrap`、`SessionContextCompiler`、`filterToolSchemasForPcb`、`defaultSyscallRequiredRights`、`LeadAgent.passGateMutatingBoardTools` が単一の `SyscallCatalog` 定義から導出されていることを確認する。
- **`E1`（自動テスト）**:
  - 新規単体テスト `packages/agent_runtime/test/syscall_catalog_and_access_guard_test.dart` を追加し、① 全標準 Syscall の `requiredRight`・Bootstrap Phase 露出集合・Ring 3 露出集合・`WebResearcher` 5 ツール集合・Consult 除外集合・GroupChat 除外集合・`passGateMutatingBoardTools` 5 ツール集合が基準版と完全一致すること、② `SyscallAccessGuard` 合成のエラーコード一致を検証する。

---

### [D-1917] `KernelBootstrapConfig.deriveChildSession` と共通プリミティブ（`WorkspaceScopedRegistry<T>`・`DrainableAsyncQueue`）設計（対応: `REQ-07`）

#### ① 現状課題と対象ファイル
- **対象ファイル**:
  - `packages/agent_runtime/lib/src/bootstrap/bootstrap_config.dart`（1,033 行）
  - `packages/agent_runtime/lib/src/kernel_bootstrap.dart`（`consultConfigCustomizer` の 35+ フィールド手動転記）
  - `packages/agent_runtime/lib/src/retrospective_runner.dart`（内省ミニ `KernelBootstrapConfig` 構築時のプロバイダ URL・ランタイム設定手動転記）
  - `packages/agent_runtime/lib/src/actor_session_manager.dart`・`board_event_bus_runner.dart`（セッション復元／カード束縛時の設定派生）
  - `packages/agent_runtime/lib/src/board/board_coordinator.dart`（`BoardCoordinatorRegistry`）、`shared_board_coordinator.dart`（`SharedBoardCoordinatorRegistry`）、`board_event_bus_runner.dart`、`board_mainline_integrator.dart`、`background_job_scheduler.dart`（Windows パス正規化レジストリと `_idleWaiters` 待機ロジックの重複）
- **現状課題**:
  - 新しいプロバイダ `baseUrl` や `modelCatalogService`、`visionCapabilityResolver` 等のランタイム設定フィールドが増えるたびに、相談セッション・内省セッション・カード束縛セッション・再バインドセッションの手動コピー箇所で転記漏れが発生するリスクがある。
  - Windows 大文字小文字非区別パス正規化（または `.jj/repo` `canonicalStoreKey`）をキーとする Singleton レジストリと、`waitForIdle({Duration? timeout})` の `Completer<void>` 通知ループが 5 クラス以上に重複実装されている。

#### ② 変更後のファイル構成・クラス／主要メソッド IF・データフロー
1. **`KernelBootstrapConfig.deriveChildSession`（`packages/agent_runtime/lib/src/bootstrap/bootstrap_config.dart`）**:
   - `KernelBootstrapConfig` は既に 5 つのセクションオブジェクト（`workspaceRoots`, `modelRuntime`, `quotaAndSteps`, `mcpAndSkills`, `collaborators`）を内部保持している。これを活かし、**親の `modelRuntime`（全 7 プロバイダ URL、`llmRouter`、`envLoader`、`redactor`、`modelPolicy`、`modelCatalogService`、`visionCapabilityResolver`、`ollamaMetadataClient`、`contextWindowSource`、`contextWindowConfig`、`keepAlive`、`requestTimeout` 等）と共有インフラ（`repoLockRegistry`, `providerExecutionQueue`, `jjExecutable`, `clock`, `skillsDirs`, `skillsDirEnv`, `execPolicy`）をセクション単位で自動継承しつつ、派生セッション種別ごとに隔離すべき項目（`sessionId`, `sessionUuid`, `initialJjTxContext`, `hooks`, `mcpServers`, `isConsultSession`, `quota` 等）を明示上書き・リセットする** `deriveChildSession` メソッドを追加する。
   ```dart
   enum DerivedSessionKind {
     /// `sys_ask_persona`: 読取専用 CSpace・PersonaConsultBudget・Stage1 単一プロセス・
     /// `ExecutionPriority.high`・`startupReasoningEffort` リセット（相談先ペルソナ優先 [D-1007]）。
     personaConsult,

     /// `RetrospectiveRunner`: 隔離 `ws-retro-*`・スキル成長専用 CSpace・`ExecutionPriority.low`・Stage1。
     retrospective,

     /// カード実行／レビューセッション束縛: `ws-card-*`・カード `JjTxContext`・残余 `CardBudget`。
     cardExecution,

     /// スナップショット復元／ワークスペース Rebind 時の同一インフラ継承再構築。
     rehydratedActor,
   }

   // KernelBootstrapConfig に追加するメソッド:
   KernelBootstrapConfig deriveChildSession({
     required DerivedSessionKind kind,
     String? workspaceHostRoot,
     String? agentHomeDir,
     Object? personaId = _unset,
     ExecutionRoots? executionRoots,
     SessionRunPhase? runPhaseOverride,
     String? sessionId,
     String? sessionUuid,
     String? jjWorkspaceName,
     String? jjWorkspaceRoot,
     JjTxContext? initialJjTxContext,
     bool clearStartupReasoningEffort = false,
     ResourceQuota? quota,
     int? maxStepsPerTurn,
     int Function()? maxStepsPerTurnProvider,
     ExecutionPriority? executionPriority,
     CapabilityTable? leadCspace,
     String? systemInstruction,
     List<SyscallDefinition>? extraSyscalls,
     List<SyscallToolSchema>? extraToolSchemas,
     List<SyscallHook>? hooks,
     ApprovalHandler? approvalHandler,
     String? Function()? sessionContextIdProvider,
     bool? isGroupChatSession,
   });
   ```
   - **継承と隔離の不変ルール**:
     - `deriveChildSession` は親セッション固有のミュータブル状態（`sessionId`, `sessionUuid`, `jjWorkspaceName`, `jjWorkspaceRoot`, `initialJjTxContext`, `hooks`, `llmHooks`, `txHooks`, `onLlmStreamEvent`, `onProcessLlmStreamEvent`, `onPagingReport`）を既定でクリーン初期値にリセットするため、親の `SkillUsageTrackerHook` や `AcpEventMapper` ストリーム通知へ子／相談／内省のイベントが誤混入することがない。
     - `kind == DerivedSessionKind.personaConsult` の場合は自動的に `clearStartupReasoningEffort: true`、`enableStage2Multiprocess: false`、`enableStage3Team: false`、`enableStructuredStopSyscalls: false`、`isConsultSession: true`、`isGroupChatSession: false`、`executionPriority: ExecutionPriority.high` を強制適用する。
2. **共通ランタイムプリミティブ（新設）**:
   - `packages/agent_runtime/lib/src/common/workspace_scoped_registry.dart`:
     ```dart
     /// Windows パス正規化および `.jj/repo` canonicalStoreKey 解決に対応したスコープ別レジストリ ([D-1917])。
     class WorkspaceScopedRegistry<T> {
       WorkspaceScopedRegistry({this.resolveJjCanonicalStore = false});

       final bool resolveJjCanonicalStore;

       /// パスを `p.normalize(p.absolute(raw))`（Windows では小文字化）へ正規化する。
       /// [resolveJjCanonicalStore] が `true` かつ有効な `.jj` リポジトリの場合は
       /// `JjRepositoryIdentity.canonicalStoreKey` を返す。
       static String normalizePathKey(
         String rawPath, {
         bool resolveJjCanonicalStore = false,
       });

       /// `prefix`（例: `'bot'` / `'mode_a'`）付きの複合スコープキーを生成する。
       static String scopedKey(String rawPath, {String? prefix, bool resolveJjCanonicalStore = false});

       T getOrCreate(String key, T Function() create, {void Function(T existing)? onAccess});
       T? getExisting(String key);
       T? remove(String key);
       List<T> get values;
       Future<void> disposeAll(FutureOr<void> Function(T value) disposer);
     }
     ```
     適用先：`BoardCoordinatorRegistry`（`bot:<pathKey>` / `mode_a:<pathKey>`）、`SharedBoardCoordinatorRegistry`（`<botHomeKey>`）、`ActorSessionManager` の `_snapshotLocksByStateRoot`、`GroupChatOrchestrator` の `_activeRoundsByHome`、`BackgroundJobScheduler` のホーム／ペルソナロック管理。
   - `packages/agent_runtime/lib/src/common/drainable_async_queue.dart`:
     ```dart
     /// キー別直列化（または並列アクティブ追跡）と決定論的 `waitForIdle({Duration? timeout})` を提供する共通非同期キュー ([D-1917])。
     class DrainableAsyncQueue {
       bool get isIdle;
       int get activeCount;
       int get queuedCount;

       /// 指定 [laneKey] 内で FIFO 直列実行し、異なる [laneKey] 間は並行実行する。
       Future<R> enqueueInLane<R>(
         String laneKey,
         Future<R> Function() task,
       );

       /// 外部キュー構造（優先度ソート等）と組み合わせるための Idle 待機トラッカー（`IdleWaiterGroup`）。
       Future<void> waitForIdle({Duration? timeout});
       void notifyStateChanged();
       void closeAllWaiters();
     }
     ```
     適用先：`BoardMainlineIntegrator`（リポジトリ別優先度キュー＋Idle 待機）、`BoardEventBusRunner`（カード別非重複ディスパッチ＋Idle 待機）、`BackgroundJobScheduler`（ペルソナ別内省ジョブ直列化＋`waitForIdle`）。

#### ③ エラー時・キャンセル時・状態失効時の振る舞い
- **`waitForIdle` タイムアウト・破棄時の振る舞い**:
  - `timeout` 超過時は `TimeoutException` を送出し、登録した待機 `Completer` を `_idleWaiters` から確実に除去する（メモリリーク防止）。
  - `dispose()` 呼び出し時は未完了の待機 `Completer` を即時完了させてシャットダウンハングを防止する。
- **ワークスペース移動・削除後の `canonicalStoreKey` 解決フォールバック**:
  - `resolveJjCanonicalStore: true` 指定時にディレクトリが削除済み等で `JjRepositoryIdentity.tryResolve` が失敗した場合は、例外でクラッシュせず正規化パスキー `normalizePathKey(rawPath)` へ安全にフォールバックする。

#### ④ 公開バレル／`src/` パス／純粋性テスト互換
- `bootstrap_config.dart` の既存フラットコンストラクタ・`fromSections`・全ゲッタ・`copyWith` を 100% 維持し、`deriveChildSession` と `DerivedSessionKind` を追加公開する。
- `BoardCoordinatorRegistry` / `SharedBoardCoordinatorRegistry` の公開メソッド（`scopeKey`, `getOrCreate`, `getExisting`, `allCoordinators`, `disposeAll`）のシグネチャとキー文字列形式は 1 文字も変えない。

#### ⑤ `30_requirement.md` 受入条件の確認手順（`E1` / `E3`）
- **`E3`（コード照合）**:
  - `KernelBootstrap`（`sys_ask_persona` 設定）、`RetrospectiveRunner`、`BoardCardSessionBinder` 等が `deriveChildSession` を使用し、プロバイダ URL 等の長大な手動転記が解消されていることを確認する。
  - `WorkspaceScopedRegistry` と `DrainableAsyncQueue`（/ `IdleWaiterGroup`）が各レジストリ・キューで利用されていることを確認する。
- **`E1`（自動テスト）**:
  - 新規単体テスト `packages/agent_runtime/test/derive_child_session_and_primitives_test.dart` を追加し、① 7 プロバイダ全 `baseUrl` や `modelPolicy` を設定した親 `KernelBootstrapConfig` から `personaConsult` / `retrospective` / `cardExecution` を派生させた際に全ランタイム設定が漏れなく継承され、かつ `personaConsult` では `startupReasoningEffort` と親 `hooks` が確実にクリアされること、② Windows 大文字／小文字・スラッシュ混在パスの正規化一致と `DrainableAsyncQueue.waitForIdle` のタイムアウト／連鎖投入完了待機を検証する。

---

### [D-1918] `ActorSessionManager` と `GroupChatOrchestrator` の責務分解・ターン実行テンプレート化（対応: `REQ-07`）

#### ① 現状課題と対象ファイル
- **対象ファイル**:
  - `packages/agent_runtime/lib/src/actor_session_manager.dart`（1,998 行）
  - `packages/agent_runtime/lib/src/chat/group_chat_orchestrator.dart`（1,059 行）
- **現状課題**:
  1. `ActorSessionManager` に ①アクティブセッション辞書・並行実行排他（`PROMPT_ALREADY_ACTIVE`）・アイドル退避（`sweepIdleSessions`）、②チャットワークスペース動的切り替え `rebindChatSessionsWorkspace`（単一メソッド 427 行：アクティブセッション走査・アイドル退避・Clean Page パージ・プライマリセッション再構築）、③通常セッション保存 `saveSessionSnapshot` とカード束縛保存 `saveCardBoundSnapshotFromSession` の重複スナップショット組み立て＋復元 `_materializeFromSnapshot` が同居している。
  2. `GroupChatOrchestrator.sendGroupMessage`（625 行）の内部で、「メンションキュー消化ターン（L424–L600）」と「ラウンドロビン発言意図確認ターン（L601–L810）」が、セッション取得・未読画像収集・`runPrompt` 実行・キャンセル判定・`VISION_NOT_SUPPORTED` スキップ通知記録・発言エントリ保存・連鎖メンション抽出のほぼ同一ロジックを二重に実装している。

#### ② 変更後のファイル構成・クラス／主要メソッド IF・データフロー
1. **`ActorSessionManager` の 3 モジュール分離（`packages/agent_runtime/lib/src/` 配下）**:
   - `session/session_snapshot_mapper.dart`（新設 `SessionSnapshotMapper`）:
     - `SessionSnapshotRecord buildSnapshotFromSession(ManagedActorSession session, {SessionKey? overrideKey, String? overrideCwd, JjTxContext? overrideJjTxContext})`（`saveSessionSnapshot` と `saveCardBoundSnapshotFromSession` の重複スナップショット構築を単一ビルダに統合。`PageTable` 全エントリ・単調増加カウンタ `turnCounter`/`canonicalCallSeq`/`syscallSeq`/`llmSeq`・`QuotaConsumption`・`ModelResolver.sessionSelectedModel`・`ReasoningEffortResolver.sessionSelectedEffort`・`JjTxContext`・`SessionSuspendState` を一元抽出）。
     - `Future<SyscallResult<ManagedActorSession>> materializeFromSnapshot({...})`（ディスク上の `.agent_os/sessions/*.jsonl` からの `KernelBootstrap` 再構築、カウンタ・`PageTable`・履歴ターン・選択モデル復元、ワークスペース `.jj` 整合検証）。
   - `session/chat_workspace_rebind_service.dart`（新設 `ChatWorkspaceRebindService`）:
     - `Future<SyscallResult<RebindChatWorkspaceResult>> rebind({...})`（進行中チャットターン／バックグラウンドジョブ／カード Run の事前検証、旧ワークスペースのアイドルチャットセッションスナップショット保存＆退避、継続セッション内の旧ワークスペース由来 Clean Page パージ、カード束縛セッションの無傷保護、プライマリチャットセッションの新 `cwd`/`agentHomeDir` への再バインド）。
   - `actor_session_manager.dart`（本体を約 550〜650 行に整理）:
     - `ManagedActorSession`、関連 DTO（`CardTurnTrajectoryRecord`, `OpenActorSessionResult`, `ActorTurnExecutionResult`, `RebindChatWorkspaceResult`、および `[D-1915]` の `CardResumeTarget` 再エクスポート）と `ActorSessionManager` の全公開 API を 100% 維持し、スナップショット操作を `SessionSnapshotMapper`、Rebind を `ChatWorkspaceRebindService` へ委譲する。
2. **`GroupChatOrchestrator` の共通ターンテンプレート化（`packages/agent_runtime/lib/src/chat/group_chat_orchestrator.dart`）**:
   - メンション消化ターンとラウンドロビン発言ターンを単一の内部テンプレートメソッド `_executeParticipantTurn` に統合する：
     ```dart
     enum _ParticipantTurnMode { mention, roundRobinIntent }

     Future<_ParticipantTurnOutcome> _executeParticipantTurn({
       required _ParticipantTurnMode mode,
       required String speakerPersonaId,
       required bool addressedByMention,
       required _ActiveGroupRound round,
       // transcript, lastSeenIndexByPersona, lastCommittedImageIndexByPersona, store 等
     });
     ```
   - `_executeParticipantTurn` の単一フロー：
     1. `_emitSpeakingState`（`mention` 時は `'speaking'`、`roundRobinIntent` 時は `'checking_intent'`）を発火。
     2. `sessionManager.openOrRestoreSession(contextId: 'chat:group', ...)` でセッションを取得し `round.currentSessionId` に登録。
     3. `_collectUnreadImagesForPersona` で当該ペルソナ未読の添付画像を収集し、モード別のプロンプト（`buildGroupMentionTurnPrompt` または `buildGroupRoundRobinTurnPrompt`）を生成。
     4. `sessionManager.runPrompt(..., explicitPriority: ExecutionPriority.high, cancelToken: round.cancelSource.token)` を実行し、完了直後に `round.currentSessionId = null` へ戻す。
     5. エラー／キャンセル／`VISION_NOT_SUPPORTED`／`[PASS]` 抑制（`roundRobinIntent` で `turnResult.suppressedPass || LeadAgent.isPassToken(replyText)` の場合は `botMessage` を追記せず `lastSeenIndexByPersona` と `lastCommittedImageIndexByPersona` のみ進めてパスカウント加算）／通常発言追記＆連鎖メンション抽出を一元処理する。

#### ③ エラー時・キャンセル時・状態失効時の振る舞い
- **アイドル退避済みセッションの再読込（状態失効後の透過復元）**:
  - `sweepIdleSessions()` や `evictIdleSessionsForPersona()` でインメモリから退避（`_evictedStateRootBySessionId` 記録）された `sessionId` に対し `getOrReloadBySessionId` / `runPrompt` / `resumeSession` が呼ばれた場合、`SessionSnapshotMapper.materializeFromSnapshot` が `_snapshotLocksByStateRoot` 排他下で JSONL から `sessionId`・`sessionUuid`・全単調増加カウンタ・`PageTable` を完全復元する。退避後にワークスペースディレクトリ自体が削除されていた場合は `_validateResumeWorkspace` が Fail-Closed エラーを返す。
- **GroupChat の `VISION_NOT_SUPPORTED` スキップと未読画像インデックス保護**:
  - 画像付きラウンドで非 Vision モデルのペルソナが `VISION_NOT_SUPPORTED` となった際、代替発言者が残っている（または既に 1 ターン以上進行済み）場合は `systemNotice` を追記してスキップしつつ、**`lastCommittedImageIndexByPersona[speaker]` は更新しない**（後からユーザーが当該ペルソナを Vision 対応モデルへ切り替えた際に未読画像を正しく受け取れる `[D-1713]` `RV-002` 不変条件を維持）。全員が非 Vision で誰も発言できない場合のみ `fatalError` としてエラー終了する。
- **GroupChat 進行中キャンセル時の状態整合**:
  - `cancelActiveDiscussion` が呼ばれた場合、`round.cancelSource.cancel` と実行中 `currentSessionId` への `sessionManager.cancelPrompt` を連動発火し、進行中ターン中断後に必ず `_emitSpeakingState(activity: 'idle')` と `_activeRoundsByHome.remove(key)`、`round.completion.complete()` を実行して次回ラウンドが `GROUP_CHAT_ALREADY_ACTIVE` で詰まらないことを保証する。

#### ④ 公開バレル／`src/` パス／純粋性テスト互換
- `packages/agent_runtime/lib/agent_runtime.dart` の `export 'src/actor_session_manager.dart';` および `export 'src/chat/group_chat_orchestrator.dart';` から公開される全クラス・メソッド・typedef は一切変更しない。

#### ⑤ `30_requirement.md` 受入条件の確認手順（`E1` / `E3`）
- **`E3`（コード照合）**:
  - `ActorSessionManager` から `SessionSnapshotMapper` と `ChatWorkspaceRebindService` が分離され、2 箇所のスナップショット構築重複が統合されていること、および `GroupChatOrchestrator` のメンション／ラウンドロビンターンが `_executeParticipantTurn` に統合されていることを確認する。
- **`E1`（自動テスト）**:
  - `packages/agent_runtime/test/` および `packages/agent_acp/test/` のセッション Suspend/Resume・暗号署名保護・アイドル退避再読込・ワークスペース Switch/Rebind・グループチャット（連鎖メンション・`[PASS]` 抑制・Vision 非対応スキップ・キャンセル）テストが全件 pass することを確認する。

---

### [D-1919] `KernelBootstrap`・`IsolateWorkerHost`・`SupervisedTaskRunner`・`BackgroundJobScheduler`・`RetrospectiveRunner`・`ProcessRunner`（`LeadAgent`）の責務分解（対応: `REQ-07`）

#### ① 現状課題と対象ファイル
- **対象ファイル**:
  - `packages/agent_runtime/lib/src/kernel_bootstrap.dart`（1,208 行）
  - `packages/agent_runtime/lib/src/worker/isolate_worker_host.dart`（1,628 行）
  - `packages/agent_runtime/lib/src/worker/supervised_task_runner.dart`（720 行）
  - `packages/agent_runtime/lib/src/background_job_scheduler.dart`（1,625 行）
  - `packages/agent_runtime/lib/src/retrospective_runner.dart`（985 行）
  - `packages/agent_runtime/lib/src/process_runner.dart`（1,361 行）
- **現状課題**:
  1. `KernelBootstrap.create` が単一ファクトリ（740 行）内でコンテキストコンパイル・LLM/ドライバ配線・WorkerHost 生成・全 Syscall 個別登録・`consultConfigCustomizer` 35 フィールド転記をすべて抱えている。
  2. `IsolateWorkerHost`（1,628 行）に子試行起動（ワークスペース割当・手書きオフライン `pub get`・CSpace/VFS 派生）、シグナル／ツリー強制終了制御（`SIGSTOP`/`SIGCONT`/`SIGKILL`）、および Isolate 双方向 IPC ルーティング（リモート Syscall 実行・Segment 1 ツール結果ペアリング記録・Heartbeat）が同居している。また `SupervisedTaskRunner` 内にリトライ残予算計算・非リトライ判定ロジックが埋め込まれている。
  3. `BackgroundJobScheduler`（1,625 行）に、本来のジョブキュー・アイドルタイマー制御だけでなく、読み取り専用の成長タイムライン／成長ステータス集計（`growthTimeline` / `inspectGrowthStatus` 等 約 400 行）と起動時クラッシュジョブ復旧（`recoverJobsForAgentHome` / `_cleanupStaleRetroWorkspace`）が同居し、`RetrospectiveRunner`（985 行）にも内省 LLM 実行と 2 段階ステージング `jj` 本線統合ロジックが同居している。
  4. `process_runner.dart`（1,361 行）に `AgentLoopEvent` 派生イベント／`AgentTurnResult` モデル群、グループチャット先頭 `[PASS]` ストリーム抑制ゲートバッファ、ターン累積 Usage 集計、および `LeadAgent` ReAct ループ本体が同居している（かつ既存テスト `lead_agent_loop_test.dart` が `package:agent_runtime/src/process_runner.dart` を直接 import している）。

#### ② 変更後のファイル構成・クラス／主要メソッド IF・データフロー

| 対象領域 | 新設・分割ファイル（`packages/agent_runtime/lib/src/` 配下） | 責務と主要クラス・互換維持方針 |
| :--- | :--- | :--- |
| **Bootstrap** | `kernel_bootstrap.dart`（整理）<br>`bootstrap/bootstrap_driver_wiring.dart`（新設） | ・`BootstrapDriverWiring`: Audit/Spill/HostFS/Jj/Exec/Web/Media/Freshness/ContextPager ドライバ束の組み立てを分離。<br>・`KernelBootstrap.create`: `[D-1916]` の `SyscallCatalog.registerDefinitionsToGate` と `[D-1917]` の `config.deriveChildSession(kind: DerivedSessionKind.personaConsult, ...)` を用いて配線コードを半減。`KernelBootstrap` の全公開フィールド・メソッドを 100% 維持。 |
| **Worker & Supervisor** | `worker/child_attempt_launcher.dart`（新設）<br>`worker/worker_signal_controller.dart`（新設）<br>`worker/worker_ipc_router.dart`（新設）<br>`worker/retry_budget_policy.dart`（新設）<br>`worker/isolate_worker_host.dart`（Facade 整理）<br>`worker/supervised_task_runner.dart`（整理） | ・`ChildAttemptLauncher`: CSpace 派生・`allocateWorkerWorkspace`・**オフライン依存解決の `JjWorkspaceOps.runDartPubGetOfflineSafe` への委譲**（`!pubRes.ok` 時はワークスペース回収＋`settleFailedSpawnQuota` で `PUB_GET_OFFLINE_FAILED` 返却、`dart` 不在 AOT 環境では安全スキップ）・子 PCB/Backend 起動。<br>・`WorkerSignalController`: `handleSysKill`, `sendSignal`（`SIGSTOP`/`SIGCONT`/`SIGKILL` とタイマー一時停止連動）, `killProcessTree`, `terminateActiveChildrenForParent`。<br>・`WorkerIpcRouter`: `_onIsolateMessage`, リモート Syscall 実行と Segment 1 記録, `_HostDirectSyscallInvoker`。<br>・`RetryBudgetPolicy`: `SupervisedTaskRunner` から失敗試行の消費トークン／未キャッシュ入力トークン／コスト差し引き後の残予算算出・`isNonRetryableFailure`・`checkPostUsageQuota` を純粋ポリシークラスへ分離。<br>・**`E3-2` 厳守**: `worker/child_isolate_bootstrap.dart` と `sub_agent_worker.dart` は同パスを維持し、コメントを含め `JjDriver` / `jj_driver` の文字列を 1 文字も含めない。 |
| **Growth & Retro** | `growth/growth_status_inspector.dart`（新設）<br>`growth/retro_job_recovery_service.dart`（新設）<br>`growth/retro_vcs_integrator.dart`（新設）<br>`background_job_scheduler.dart`（整理）<br>`retrospective_runner.dart`（整理） | ・`GrowthStatusInspector`: 読み取り専用の `GrowthEvent`, `GrowthTimelineEntry`, `GrowthTimelineSnapshot` モデルと `growthTimeline`, `statusCountsForAgentHome`, `inspectGrowthStatus`（共有スキル提案読取含む）を分離。<br>・`RetroJobRecoveryService`: `recoverJobsForAgentHome`, `_findIntegratedChangeId`, `_cleanupStaleRetroWorkspace`（クラッシュ中断ジョブの本線統合済み判定と残留 `ws-retro-*` 回収）を分離。<br>・`RetroVcsIntegrator`: `RetrospectiveRunner` から隔離 `ws-retro-*` 作成、2 段階ステージング `jj rebase` 競合非破壊検査（競合時は本線 `@` を汚さず `conflictPending` 記録）、およびクリーンアップを分離。`RetrospectiveRunner` のミニ Bootstrap 設定は `deriveChildSession(kind: DerivedSessionKind.retrospective)` を利用。 |
| **ProcessRunner & LeadAgent** | `runner/agent_loop_events.dart`（新設）<br>`runner/leading_pass_stream_gate.dart`（新設）<br>`runner/turn_usage_aggregator.dart`（新設）<br>`process_runner.dart`（整理＋再エクスポート） | ・`agent_loop_events.dart`: `AgentLoopEvent` 全派生イベントクラス（`AgentTurnStartedEvent`, `AgentStepStartedEvent`, `AgentSyscallStartedEvent`, `AgentSyscallCompletedEvent`, `AgentTurnCompletedEvent`, `AgentTurnFailedEvent`）と `AgentTurnResult`, `ProcessRunner` 抽象 IF。<br>・`LeadingPassStreamGate`: 先頭 `[PASS]` / `PASS` 判定（`isPassToken`, `couldStillBePassPrefix`）、変更系ボードツール（`SyscallCatalog.passGateMutatingBoardToolNames`）呼び出し時の即時ゲート開放・保留チャンクフラッシュ・ターン終了時抑制判定を単一ステートマシンに凝集。<br>・`TurnUsageAggregator`: ReAct 複数ステップにわたる `LlmUsageTelemetry` 合算と `EDQUOT` / 中断ツール合成エラーペアリング補助。<br>・**直接 import 互換厳守**: `packages/agent_runtime/lib/src/process_runner.dart` は `export 'runner/agent_loop_events.dart';` を宣言し、`LeadAgent`（`LeadAgent.passGateMutatingBoardTools`, `isPassToken`, `couldStillBePassPrefix` 静的メンバ含む）と `GreenTaskProcessRunner` を引き続き公開する。 |

#### ③ エラー時・キャンセル時・状態失効時の振る舞い
1. **Supervisor リトライ時のクォータ保存則と汚染ワークスペース破棄**:
   - 子ワーカーがクラッシュ・Heartbeat タイムアウト・ステップ超過等で失敗した際、`RetryBudgetPolicy` は失敗試行の実消費分（`totalTokensUsed`, `uncachedPromptTokensUsed`, `costMicroUsdUsed`）を `LogicalSupervisedTask.cumulativeConsumed*` に確定計上し、残予算が `<= 0` または `EDQUOT` / `killedBySignal` の場合はリトライせず即時終了する。リトライ可能な場合は旧 `ws-*` ワークスペースと未統合チェンジを `abandonChange: true` で完全破棄してから新試行を起動する。
2. **`SIGSTOP` 一時停止中の方針注入と `tool_call_id` 1:1 ペアリング保護**:
   - `GreenTaskProcessRunner` および `WorkerSignalController` で `SIGSTOP` → `SIGCONT(constraintMessage)` が行われた際、進行中ステップの `CanonicalAssistantTurn(toolCalls)` と `CanonicalToolResultTurn` の間にユーザーメッセージを割り込ませず、当該ステップの全ツール結果（または中断時の `_appendAbortedToolResults` 合成エラー結果）が記録された直後・次ステップ `sys_llm_chat` の直前に追記することで、全 LLM プロバイダでの孤立 `tool_call_id` `HTTP 400` を防止する。
3. **デーモン再起動時の残留内省ジョブ復旧（状態失効後の収束）**:
   - `RetroJobRecoveryService.recoverJobsForAgentHome` は起動時に `running` のまま残っていたジョブを検査し、既に `[growth:<personaId>]` コミット（`jobId` 一致）が本線に統合済みなら `succeeded` へ補正、未統合なら残留 `ws-retro-*` を安全に `workspace forget` ＋ディレクトリ削除した上で再キューイングする。

#### ④ 公開バレル／`src/` パス／純粋性テスト互換
- **テスト直接参照パス互換**: `packages/agent_runtime/test/lead_agent_loop_test.dart` が直接 import している `package:agent_runtime/src/process_runner.dart` から、分割前の全イベント型・`AgentTurnResult`・`LeadAgent`・`ProcessRunner`・`GreenTaskProcessRunner` が 100% そのまま参照可能であることを保証する。
- **`E3-2` 純粋性維持**: `packages/agent_runtime/lib/src/worker/child_isolate_bootstrap.dart` と `packages/agent_runtime/lib/src/sub_agent_worker.dart` のファイルパスを変更せず、ファイル全文（コメント含む）に `JjDriver` および `jj_driver` が 0 件であることを維持する。
- **`E3-3` 純粋性維持**: 新設する全ファイルで `stdout` 参照 0 件を厳守する。

#### ⑤ `30_requirement.md` 受入条件の確認手順（`E1` / `E3`）
- **`E3`（コード照合）**:
  - `KernelBootstrap`・`IsolateWorkerHost`・`SupervisedTaskRunner`・`BackgroundJobScheduler`・`RetrospectiveRunner`・`ProcessRunner` が上記単一責務モジュールへ分割されていること、`src/process_runner.dart` の再エクスポート互換が保たれていること、および `child_isolate_bootstrap.dart` / `sub_agent_worker.dart` に `JjDriver` / `jj_driver` 文字列が存在しないことを確認する。
- **`E1`（自動テスト）**:
  - `mise exec -- dart test packages/agent_runtime/test`（`lead_agent_loop_test.dart`、マルチプロセス／Supervisor／Heartbeat／シグナル／内省ジョブ復旧／成長タイムライン全テスト）および `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` の `E3-2`・`E3-3` を実行し、全件 pass を確認する。
