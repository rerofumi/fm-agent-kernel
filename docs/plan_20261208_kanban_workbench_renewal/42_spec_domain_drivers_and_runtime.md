# 42_spec_domain_drivers_and_runtime.md — 詳細設計：`agent_domain` / `agent_drivers` / `agent_runtime`

- **親仕様書**: [40_specification.md](./40_specification.md)
- **達成条件の正本**: [30_requirement.md](./30_requirement.md)（`REQ-01` 〜 `REQ-10`、技術境界 `A-02` 〜 `A-06`）
- **本書で定義する設計 ID**: `[D-1401]` 〜 `[D-1410]`

---

## 1. カンバンドメイン拡張・常時更新・順列編集・Bot システムコール（`[D-1401]` 〜 `[D-1403]`）

D-1401: `BoardCard` ドメイン拡張（`sortOrder`・チャット起点メタ・6 カラム分類）と旧 `card.md` / `.json` 後方互換コーデック
- **対応 REQ**: `REQ-05`, `REQ-06`, `REQ-10`（技術境界 `A-04`、合意 `U-03`）
- **対象ファイル**:
  - `packages/agent_domain/lib/src/board_card.dart`
  - `packages/agent_drivers/lib/src/board/board_card_markdown_codec.dart`
  - `packages/agent_drivers/lib/src/board/board_card_store.dart`
- **データ構造とインターフェース**:
  1. **横 1 列 6 カラム列挙型 `BoardColumnKind`（`agent_domain`）**:
     - 値: `backlog('backlog')`, `ready('ready')`, `inProgress('in_progress')`, `blocked('blocked')`, `review('review')`, `done('done')`。
     - 決定論的分類メソッド `BoardCard.resolveColumn()`（合意 `U-03` 準拠）:
       - `state == BoardCardState.done` → `BoardColumnKind.done`
       - `state == BoardCardState.needsInput || state == BoardCardState.blocked || state == BoardCardState.conflict || state == BoardCardState.failed || hasConflicts` → **`BoardColumnKind.blocked`**（理由バッジ: `NEEDS_INPUT` / `BLOCKED` / `CONFLICT` / `FAILED`）
       - `state == BoardCardState.review` → `BoardColumnKind.review`
       - `state == BoardCardState.inProgress` → `BoardColumnKind.inProgress`
       - `state == BoardCardState.ready` → `BoardColumnKind.ready`
       - `state == BoardCardState.backlog || state == BoardCardState.paused` → `BoardColumnKind.backlog`
  2. **イミュータブル `BoardCard` 追加フィールド**:
     - `final int sortOrder;`（既定値 `0`。カラム内の優先順列を表す整数。小さい値ほど先頭／高優先）
     - `final String? originChatContextId;`（チャット起点で作成または実行開始された場合の送信元チャットストリーム識別子。例: `'chat:direct:architect'`, `'chat:group'`。カンバン UI 単独操作時は `null`）
     - `final String? originPersonaId;`（チャット起点時の窓口プロファイル ID。グループチャット時は `'group'` または起票プロファイル ID）
     - `final String? decomposedFromCardId;`（要件分析・分解プレビュー `U-02` で元チケットから分解生成された場合の元 `cardId`）
     - すべての追加フィールドを `const`/`final` イミュータブルのままコンストラクタ・`copyWith`（nullable フィールドは既存の `_boardCardUnset` センチネル方式で明示 `null` クリア対応）・`toJson`（`column: resolveColumn().wireValue` も出力）・`fromJson` に追加する。
     - `BoardCard.comparePriority(BoardCard a, BoardCard b)`: `a.sortOrder.compareTo(b.sortOrder)` → 同値なら `a.createdAtUtc.compareTo(b.createdAtUtc)` → 同値なら `a.cardId.compareTo(b.cardId)` を返す純粋比較関数。
  3. **永続コーデックと後方互換性**:
     - `BoardCardMarkdownCodec`（Mode B/C `card.md`）の YAML Frontmatter に `sortOrder`、`originChatContextId`、`originPersonaId`、`decomposedFromCardId` を出力し、`redactCard` で文字列フィールドをマスクする。
     - **旧フォーマット互換（状態失効・移行）**: `sortOrder` 等が存在しない既存の `card.md`（`schemaVersion: 1`）および Mode A `.json` を読み込んだ場合、`sortOrder: 0`・他 `null` としてエラーなくデシリアライズし、`BoardCardStore.loadAll()` は `BoardCard.comparePriority` でソートして返す（全旧カードが `sortOrder == 0` のため従来の `(createdAtUtc, cardId)` 昇順と 100% 一致する）。

D-1402: `WorkspaceTaskLedger`・`BoardCoordinator`・`BoardEventBusRunner` による登録後カードの常時更新（`updateCard`）・順列変更（`reorderCards`）・稼働中検査・職務分掌保護
- **対応 REQ**: `REQ-05`, `REQ-06`, `REQ-10`（技術境界 `A-04`）
- **対象ファイル**:
  - `packages/agent_runtime/lib/src/board/board_event_bus_runner.dart`
  - `packages/agent_runtime/lib/src/board/workspace_task_ledger.dart`
  - `packages/agent_runtime/lib/src/board/board_coordinator.dart`
- **振る舞いとインターフェース**:
  1. **`BoardEventBusRunner` の稼働中カード照会 API 公開と `WorkspaceTaskLedger` への注入**:
     - `BoardEventBusRunner`（`board_event_bus_runner.dart`）の既存プライベート `_activeCardIds` / `_activeCardRunCount` に対し、公開メソッド `bool isCardActive(String cardId) => _activeCardIds.contains(cardId);` および `bool get hasActiveRuns => _activeCardRunCount > 0;` を追加する。
     - `WorkspaceTaskLedger` コンストラクタに `final bool Function(String cardId)? isCardActiveProbe;` を追加し、`BoardCoordinator` コンストラクタで `isCardActiveProbe: (id) => eventBus.isCardActive(id)` を配線する（`BoardCoordinator.updateCard` は `ledger.updateCard` へ委譲する）。
  2. **新規作成時の初期 `sortOrder` 採番**:
     - `createTaskOrCard` において明示 `sortOrder` が指定されなかった場合、現在台帳内の最大 `sortOrder` に対して `(maxSortOrder + 10)`（台帳が空なら `10`）を自動付与する。`position: 'top'` が指定された場合は `(minSortOrder - 10)` を付与する。
  3. **登録後カードの常時更新 `WorkspaceTaskLedger.updateCard`**:
     - シグネチャ:
       ```dart
       Future<SyscallResult<BoardCard>> updateCard({
         required String cardId,
         String? title,
         String? description,
         String? acceptanceCriteria,
         Object? assigneePersonaId = _unset,
         Object? reviewerPersonaId = _unset,
         String? targetWorkspaceDir,
         Object? parentTaskId = _unset,
         Object? assignedModel = _unset,
         Object? assignedReasoningEffort = _unset,
         int? maxReworks,
         int? maxReplans,
         CardBudget? budgetLimits,
         int? sortOrder,
         Object? originChatContextId = _unset,
         Object? originPersonaId = _unset,
         Map<String, dynamic>? rawPatchForGuardCheck,
         BoardActorType actorType = BoardActorType.human,
         String? actorId,
       })
       ```
     - **職務分掌・不変ガバナンス保護（異常系・Zero-Side-Effect）**:
       - `rawPatchForGuardCheck` に `'implementedByPersonaIds'` キーが含まれ、かつ現在の `card.implementedByPersonaIds` と異なる値が渡された場合は、更新を一切行わず `EINVAL: IMMUTABLE_GOVERNANCE_FIELD` で拒否する（未指定時は常に既存 `card.implementedByPersonaIds` を保持）。
       - 更新後の実効 `assigneePersonaId` と `reviewerPersonaId` がともに非 null かつ大文字小文字無視で同一の場合は `EINVAL: REVIEWER_SAME_AS_ASSIGNEE` で拒否する。
       - 更新後の実効 `reviewerPersonaId` が既に `card.hasImplementer(reviewerPersonaId)` に該当する場合（既に実装に関与した Bot を後からレビュアーに据えようとした場合）も `EINVAL: REVIEWER_ALREADY_IMPLEMENTER` で事前拒否する。
     - **親子・対象リポジトリ・`in_progress` 稼働中カードの安全な更新境界**:
       - `title`, `description`, `acceptanceCriteria`, `reviewerPersonaId`, `assignedModel`, `assignedReasoningEffort`, `maxReworks`, `maxReplans`, `sortOrder`, `originChatContextId`, `originPersonaId` および `budgetLimits` は、`backlog` / `ready` / `in_progress` / `paused` / `needs_input` / `blocked` / `conflict` / `failed` / `review` / `done` の **全状態で常時更新可能** とする。
       - **`budgetLimits` マージ規則**: 稼働中や再開後の累積消費カウンタ（`consumedTotalTokens`, `consumedUncachedPromptTokens`, `consumedCostMicroUsd`）を決してリセットしないよう、常に最新の `card.budget` に対して上限値（`maxTotalTokens`, `maxUncachedPromptTokens`, `maxCostMicroUsd`）のみを差し替えた `CardBudget` を構築して `validate()` する。
       - **`in_progress` 稼働中（または `done`）での構造変更保護**: カードが現在実行中（`card.state == BoardCardState.inProgress` または `isCardActiveProbe?.call(cardId) == true`）あるいは `done` のときに `targetWorkspaceDir` または `parentTaskId` を現在値から変更しようとした場合は、稼働中ワークスペース破壊を防ぐため `ECONFLICT: CANNOT_RETARGET_ACTIVE_CARD` で拒否する（同一値のまま他フィールドを編集する場合は正常に通過する）。
       - **非稼働カードの `parentTaskId` 変更**: `_wouldCreateCycle(cardId, newParentId)` を検査（違反時 `EINVAL: STACK_CYCLE_DETECTED`）し、同一リポジトリ検査（`CROSS_REPO_STACK_NOT_ALLOWED`）を通過した場合、`_childrenByParent` 隣接インデックスを更新し、対象 `JjDriver` でワークスペースの親チェンジを新親の `workingChangeId`（ルート化時は本線基準チェンジ）へ rebase してカスケード同期する。
       - **非稼働カードの `targetWorkspaceDir` 変更**: 新パスが有効な `.jj` リポジトリであることを検証（違反時 `EINVAL: NOT_A_JJ_REPO`）し、子孫カードを持たず旧ワークスペースが未変更（空コミット）である場合のみ旧 `ws-card-<id>` をクリーンアップして新リポジトリへ `allocateCardWorkspace` を再割当する（既にコミット変更または子孫がある場合は `ECONFLICT: WORKSPACE_HAS_CHANGES` で保護する）。
     - 永続ストア（`store.save`）成功後に `_cards[cardId]` を差し替え、`_cardMutex` 解放後に `BoardEvent(kind: BoardEventKind.cardUpdated, ...)` を送出する。
  4. **順列編集 `WorkspaceTaskLedger.reorderCards`**:
     - シグネチャ:
       ```dart
       Future<SyscallResult<List<BoardCard>>> reorderCards({
         List<String>? orderedCardIds,
         String? cardId,
         String? position, // 'top' | 'bottom' | 'up' | 'down'
         int? targetIndex,
         BoardColumnKind? scopeColumn,
         String? targetWorkspaceDirFilter,
       })
       ```
     - 動作: Level 1 `_cardMutex` 下で以下を実行する。
       - `orderedCardIds` が指定された場合：未知 ID は `ENOENT: CARD_NOT_FOUND`、重複 ID は `EINVAL: DUPLICATE_CARD_ID_IN_ORDER` で拒否。指定された順序を先頭に並べ、指定に含まれなかった残りカードは既存の `BoardCard.comparePriority` 順で後ろに維持した全カードリストを作る。
       - 単一 `cardId` + `position`（`'top'` / `'bottom'` / `'up'` / `'down'`）または `targetIndex` が指定された場合：同一カラム（`scopeColumn ?? targetCard.resolveColumn()`、および任意の `targetWorkspaceDirFilter`）内のカード列を `comparePriority` で整列した上で対象カードを指定位置へ移動し、全体順序を再計算する。
       - 順序が変化したカードに対して `10, 20, 30, ...` の正規化 `sortOrder` を割り当て、`store.save` で全変更カードを原子的に保存した後にメモリ台帳を更新し、`BoardEvent(kind: BoardEventKind.cardsReordered, ...)`（`BoardEventKind` に `cardsReordered('cards_reordered')` を追加）を 1 回送出する。
  5. **次 `Ready` 最優先カードの取得・開始ヘルパ `BoardCoordinator.dispatchNextReadyCard`**:
     - `cards.where((c) => c.state == BoardCardState.ready && (cwdFilter == null || pathsEqual(c.targetWorkspaceDir, cwdFilter)))` を `BoardCard.comparePriority` でソートし、先頭カードがあれば `originChatContextId`（指定時）を紐付けて `enqueueAutoDispatch(topCard.cardId)` を起動して返す（該当 `Ready` カードが 0 件なら `ENOENT: NO_READY_CARDS`）。

D-1403: Bot 用カンバン操作システムコール（`sys_board_list`, `sys_board_update`, `sys_board_reorder`）・権限フィルタ整合・チャット起点コンテキスト自動記録
- **対応 REQ**: `REQ-03`, `REQ-04`, `REQ-05`, `REQ-06`
- **対象ファイル**:
  - `packages/agent_runtime/lib/src/board/persona_board_syscalls.dart`
  - `packages/agent_runtime/lib/src/process_syscalls.dart`
  - `packages/agent_runtime/lib/src/bootstrap/session_context_compiler.dart`
  - `packages/agent_acp/lib/src/acp_event_mapper.dart`
- **追加・拡張するシステムコール仕様と `requiredRight` 統一規則**:
  - 既存の `sys_dispatch_card` / `sys_board_transition` が `CapRight.vcsTx` を要求し、`sys_ask_persona` が `CapRight.llmInfer` を要求する実装と 100% 整合させるため、**参照系は `CapRight.llmInfer`、台帳・共有ボード変更系は `CapRight.vcsTx`** に統一し、`process_syscalls.dart` の `defaultSyscallRequiredRights` にも同一の `CapRight` を登録する（グループチャットの `CSpace` とツール除外規則は `[D-1407]` で定義）。
  1. **`sys_board_list`**（`requiredRight: CapRight.llmInfer`, `kind: 'read'`）:
     - 引数: `column`（任意: `'backlog'|'ready'|'in_progress'|'blocked'|'review'|'done'`）、`state`（任意）、`assigneePersonaId`（任意）、`onlyCurrentWorkspace`（任意 `bool`, 既定 `false`）。
     - 戻り値: `BoardCard.comparePriority` 順のカード要約配列（`cardId`, `title`, `state`, `column`, `sortOrder`, `assigneePersonaId`, `reviewerPersonaId`, `targetWorkspaceDir`, `parentTaskId`, `hasConflicts`, `diagnosticReason`）と利用可能なプロファイル ID 一覧。シングルチャット・グループチャット・通常タスクの Mode B/C Task Phase で呼び出し可。
  2. **`sys_board_update`**（`requiredRight: CapRight.vcsTx`, `kind: 'edit'`）:
     - 引数: `cardId`（必須）、`title`, `description`, `acceptanceCriteria`, `assigneePersonaId`, `reviewerPersonaId`, `parentTaskId`, `assignedModel`, `assignedReasoningEffort`, `maxReworks`, `maxReplans`, `budget`（いずれも任意。`implementedByPersonaIds` はスキーマに含めず、万一生引数で渡されても `[D-1402]` で拒否）。
     - 振る舞い: `BoardCoordinator.updateCard` を `actorType: BoardActorType.bot, actorId: callerPersonaId` で呼び出す。
  3. **`sys_board_reorder`**（`requiredRight: CapRight.vcsTx`, `kind: 'edit'`）:
     - 引数: `orderedCardIds`（文字列配列、任意）または `cardId` + `position`（`'top'|'bottom'|'up'|'down'`） / `targetIndex`（整数）。
     - 振る舞い: `BoardCoordinator.reorderCards` を呼び出し、更新後のカラム順列一覧を返す。
  4. **`process_syscalls.dart` およびハンドラ層の共通ガード規則（`[D-1404]`, `[D-1407]` 横断）**:
     - `defaultSyscallRequiredRights` に以下 6 件を追加登録する：
       - `'sys_board_list': CapRight.llmInfer`
       - `'sys_board_update': CapRight.vcsTx`
       - `'sys_board_reorder': CapRight.vcsTx`
       - `'sys_shared_board_list': CapRight.llmInfer`
       - `'sys_shared_board_read': CapRight.llmInfer`
       - `'sys_shared_board_write': CapRight.vcsTx`
     - **`isConsultSession == true`（`sys_ask_persona` / 要件分解プレビューの短命 Read-Only 相談セッション）**: `SessionContextCompiler.buildAllToolSchemas` と `filterToolSchemasForPcb` の双方で上記 6 ツール＋既存 `sys_ask_persona` / `sys_dispatch_card` / `sys_board_transition` をすべて除外し、万一直接呼ばれた場合もハンドラ冒頭で `EPERM: CONSULT_MUTATION_DENIED` を返す。
     - **`pcb.ring == ProtectionRing.ring3`（Ring 3 子ワーカープロセス）**: `filterToolSchemasForPcb` の Ring 3 除外分岐で新設 6 ツールすべてを除外し、各ハンドラ冒頭でも `pcb.ring == ProtectionRing.ring3` の場合は `EPERM: RING3_SYSCALL_DENIED` で拒否する。
  5. **チャット起点コンテキストの自動記録と双方向実行開始**:
     - `buildPersonaBoardSyscallDefinitions` に呼び出し元セッションの `String Function()? sessionContextIdProvider`（例: `'chat:direct:architect'`, `'chat:group'`, `'card:card_01'`）を渡す。
     - 呼び出し元の `contextId` が `'chat:'` で始まるチャットセッション（または Mode A チャットセッション）である場合：
       - `sys_dispatch_card`（新オプション引数 `position: 'top' | 'bottom'` 対応）で作成されるカードには、自動的に `originChatContextId: callerContextId` および `originPersonaId: callerPersonaId` を記録する。
       - チャット内の Bot が既存の `backlog` / `ready` / `paused` カードに対して `sys_board_transition(cardId, toState: 'ready' | 'in_progress')` を呼んで実行開始させた場合も、当該カードの `originChatContextId` が未設定であれば `callerContextId` を紐付けてからディスパッチする。これによりチャットから開始したあらゆるタスクの完了・停止通知が元のチャットルームへ確実に届く（`[D-1406]`）。
  6. **`AcpEventMapper` 登録**:
     - `mapToolKind`: `sys_board_list` → `'read'`, `sys_board_update` / `sys_board_reorder` → `'edit'`。
     - `formatToolTitle`: 人間可読なタイトル（`'List board cards'`, `'Update card <cardId>'`, `'Reorder board cards'`）を追加。

---

## 2. 共有テキストボード永続ストア・VFS 境界・専用システムコール（`[D-1404]`）

D-1404: 共有テキストボード永続ストア（`<botHome>/shared_boards/*.md`）、VFS Read-Only 保護、専用 `sys_shared_board_list/read/write`
- **対応 REQ**: `REQ-07`, `REQ-10`（技術境界 `A-03`、合意 `U-04`）
- **対象ファイル**:
  - `packages/agent_domain/lib/src/shared_board_document.dart`（新設、`agent_domain.dart` export）
  - `packages/agent_drivers/lib/src/board/shared_board_store.dart`（新設、`agent_drivers.dart` export）
  - `packages/agent_runtime/lib/src/board/shared_board_coordinator.dart`（新設、`agent_runtime.dart` export）
  - `packages/agent_runtime/lib/src/board/shared_board_syscalls.dart`（新設）
  - `packages/agent_runtime/lib/src/process_syscalls.dart`
  - `packages/agent_runtime/lib/src/bootstrap/session_context_compiler.dart`
  - `packages/agent_acp/lib/src/acp_event_mapper.dart`
- **永続化フォーマットとドメインモデル（`U-04` 準拠）**:
  1. **識別子検証**:
     - `SharedBoardDocument.validBoardIdPattern = RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}$')`。
     - 空文字、`..`、`/`、`\`、`_index` 予約名、パターン不一致はすべて `EINVAL: INVALID_SHARED_BOARD_ID` で即時拒否する（パストラバーサル完全遮断）。
  2. **保存レイアウト（Bot ホーム配下）**:
     - ディレクトリ: `<botHome>/shared_boards/`
     - 各ボードファイル: `<botHome>/shared_boards/<boardId>.md`
       ```markdown
       ---
       schemaVersion: 1
       boardId: "2026-12-08_design_notes"
       title: "キャッシュ戦略アイディア＆議事録"
       createdAtUtc: "2026-12-08T03:00:00.000Z"
       updatedAtUtc: "2026-12-08T03:15:20.000Z"
       lastEditedByActorType: "bot"
       lastEditedById: "architect"
       ---
       # 議論メモ
       ...本文 Markdown...
       ```
     - アクティブボード管理ファイル: `<botHome>/shared_boards/_active.json`（`{"activeBoardId": "2026-12-08_design_notes"}`）。未作成または該当ファイル不在時は `updatedAtUtc` 最新のボードをアクティブとし、ボードが 0 件なら `activeBoardId: null` とする。
     - ※合意 `U-04` に従い、複数 Markdown ファイルとしての保存・一覧列挙（`updatedAtUtc` 降順）・過去ボード呼び出し・編集・削除を対象とし、単一ファイル内のリビジョン世代比較管理は設けない。
     - すべての書込（タイトル・本文）には `SecretRedactor` マスクと LF 正規化および `AtomicFileWriter.writeStringAtomic` を適用する。
- **排他制御とリアルタイムイベント（`SharedBoardCoordinator`）**:
  - `SharedBoardCoordinatorRegistry` が Bot ホーム（正規化パス）ごとに単一の `SharedBoardCoordinator`（専用 `AsyncMutex _boardMutex` 所有）を共有する。
  - 更新成功後（`_boardMutex` 解放後）に `SharedBoardEvent`（`eventKind`: `'board_created' | 'board_updated' | 'board_cleared' | 'board_activated' | 'board_deleted'`, `agentHomeDir`, `activeBoardId`, `board`: メタ＋全文、`actorType`, `actorId`, `timestampUtc`）を broadcast stream へ送出する。
- **VFS ACL 保護と専用システムコールの両立（技術境界 `A-03`）**:
  1. `VfsAclPolicyBuilder.botHomeTaskReadOnlySubpaths`（`session_context_compiler.dart` L39）に **`'/workspace/shared_boards'`** を追加する。これにより、Bot ホーム内を `/workspace` としてマウントしているセッションであっても、一般の `sys_write_file` / `sys_edit_block` による管理外書換・Frontmatter 破壊は `EACCES` で確実にブロックされる。
  2. 代わりに `executionRoots.agentHomeDir` を直接参照する以下 3 つの専用システムコールを Mode B/C Task Phase（シングルチャット・グループチャット・通常タスク、ただし `isConsultSession == true` と `ProtectionRing.ring3` 子ワーカーからは `[D-1403]` の共通規則に従い `filterToolSchemasForPcb` およびハンドラの双方で除外・`EPERM` 拒否）へ公開する：
     - **`sys_shared_board_list`**（`requiredRight: CapRight.llmInfer`, `kind: 'read'`）: `activeBoardId` と保存済み全ボードのメタ情報一覧（`boardId`, `title`, `updatedAtUtc`, `lastEditedByActorType`, `lastEditedById`, `charCount`）を返す。
     - **`sys_shared_board_read`**（`requiredRight: CapRight.llmInfer`, `kind: 'read'`）: `boardId`（省略時は現在の `activeBoardId`、アクティブ不在時は `ENOENT: SHARED_BOARD_NOT_FOUND`）のメタ情報と `contentMarkdown` を返す。
     - **`sys_shared_board_write`**（`requiredRight: CapRight.vcsTx`, `kind: 'edit'`）:
       - 引数:
         - `mode`（必須）: `'overwrite'`（全文置換） | `'append'`（末尾改行追記） | `'prepend'`（先頭追記） | `'replace_text'`（`oldText` を `newText` に一致置換、不一致時は `ECONFLICT: SHARED_BOARD_TEXT_NOT_FOUND`） | `'clear'`（本文を空文字 `''` に消去）
         - `boardId`（任意: 省略時は `activeBoardId`、ボードが 1 件も無い場合は `'default_notes'` 等を自動採番または新規作成）
         - `title`（任意: 新規作成時またはタイトル変更時）
         - `content`（`'overwrite' | 'append' | 'prepend'` 時に使用）
         - `oldText`, `newText`（`'replace_text'` 時に必須）
         - `setActive`（任意 `bool`, 既定 `true`）
       - 動作: `SharedBoardCoordinator` の `_boardMutex` 下で `lastEditedByActorType: 'bot'`, `lastEditedById: callerPersonaId` として原子的保存し、即座に `SharedBoardEvent` を発火する。
       - Mode A（`!executionRoots.isBotMode`）で呼ばれた場合は `EPERM: BOT_MODE_REQUIRED` を返す。

---

## 3. プロファイル（ペルソナ）管理ドライバ・CRUD・自動 `context_reload`（`[D-1405]`）

D-1405: プロファイル CRUD サービス（`PersonaManagementService`）、アイコン検証（プリセット / Data URI）、自動 `context_reload` 連動
- **対応 REQ**: `REQ-08`, `REQ-10`（技術境界 `A-01`, `A-03`）
- **対象ファイル**:
  - `packages/agent_domain/lib/src/persona_manifest.dart`
  - `packages/agent_drivers/lib/src/context/persona_context_loader.dart`
  - `packages/agent_drivers/lib/src/context/persona_profile_writer.dart`（新設）
  - `packages/agent_runtime/lib/src/persona_inspection_service.dart`
  - `packages/agent_runtime/lib/src/persona_management_service.dart`（新設、`agent_runtime.dart` export）
- **`PersonaManifest` アイコン拡張と検証契約**:
  1. `PersonaManifest` に `final String? icon;` を追加し、`PersonaContextLoader` で `profile.yaml`（および Frontmatter）の `icon` キーを読み取る。`PersonaInspectionService.listPersonas` / `inspectPersona` の応答にも `'icon': manifest?.icon` を含める。
  2. **アイコン形式の厳格バリデーション `PersonaProfileWriter.validateIcon(String? icon)`**:
     - `null` または空文字（未設定）は許容（`null` に正規化）。
     - **形式 A（内蔵プリセット ID）**: `preset:<name>`（`^preset:[a-z0-9_-]{1,32}$`、例: `preset:lead`, `preset:architect`, `preset:coder`, `preset:reviewer`, `preset:tester`, `preset:security`, `preset:docs`, `preset:spark`）。
     - **形式 B（短い絵文字／イニシャルバッジ）**: 制御文字・HTML タグ文字（`<`, `>`, `"`, `'`, `&`）・`:`・`/` を一切含まない 1〜4 コードポイントの短文字列。
     - **形式 C（検証済みラスター画像 Data URI）**: CSP `img-src 'self' data:;` に適合し、かつ SVG スクリプトインジェクションおよび `https?://` 混入を防止するため、`^data:image\/(png|jpeg|webp|gif);base64,[A-Za-z0-9+\/]+=*$` に完全一致し、文字列長が **`87,384` 文字以下（デコード後約 `64 KiB` 以下）** のもののみを許可する。
     - 上記以外（`data:image/svg+xml...`、外部 URL、サイズ超過等）は `EINVAL: INVALID_PERSONA_ICON` で拒否する。
- **プロファイル CRUD 操作とバリデーション（Zero-Side-Effect）**:
  1. **新規作成 `createPersona`（`<botHome>/profiles/<personaId>/`）**:
     - `personaId` 検証:
       - 予約語ブラックリスト `{'default', 'shared', 'mode_a', 'system', 'human', 'board', 'group', 'all'}`（大文字小文字無視）は `EINVAL: RESERVED_PERSONA_ID`（`'default'` が既に存在する場合は `EEXIST: PERSONA_ALREADY_EXISTS`）。
       - `!ExecutionRoots.isValidPersonaId(personaId)`（空、`..`、スラッシュ、先頭記号、65 文字以上等）は `EINVAL: INVALID_PERSONA_ID`。
       - `resolveExistingPersonaIdInBotHome(agentHomeDir, personaId) != null`（Windows 大文字小文字無視での重複含む）は `EEXIST: PERSONA_ALREADY_EXISTS`。
     - マニフェスト＆モデル検証:
       - `preferredModel` / `fallbackModel` が非空なら `ModelIdentifier.parse` および `ModelPolicy.validateModel`（指定スコープポリシー）で検証、違反時は `EINVAL`。
       - `preferredReasoningEffort` が非空なら `ReasoningEffort.parseOptional` で検証、違反時は `EINVAL`。
       - `temperature` が非 null なら `PersonaManifest.isValidTemperature`（`0.0 <= t <= 2.0`）を検証、範囲外は `EINVAL: INVALID_PERSONA_MANIFEST`。
       - `icon` を `validateIcon` で検証。
     - 原子的書込（Bot ホームの `repoLockRegistry.mutexForWorkspace(homeDir)` 排他下）:
       - `<botHome>/profiles/<personaId>/` と `skills/` サブディレクトリを作成し、`profile.yaml`（正規化 YAML）、`SOUL.md`（未指定時は表示名・役割入りの初期テンプレート）、`AGENTS.md`、`MEMORY.md` を `AtomicFileWriter` で書き込む。オプションで `workspaceMd` が指定された場合は `<botHome>/WORKSPACE.md` も更新する。
  2. **既存更新 `updatePersona`（`default` または `profiles/<personaId>/`）**:
     - 対象実在確認（未存在時は `ENOENT: PERSONA_NOT_FOUND`）。
     - 上記と同じ全フィールド事前検証を通過した後にのみ、指定された `manifest`（`profile.yaml`）および指定された Markdown ファイル群（`SOUL.md`, `AGENTS.md`, `MEMORY.md`, および任意の `WORKSPACE.md`）を `AtomicFileWriter` で原子的に更新する（未指定の Markdown ファイルは既存内容を保持する）。
  3. **安全なアーカイブ削除 `deletePersona`**:
     - `personaId.toLowerCase() == 'default'` は `EINVAL: CANNOT_DELETE_DEFAULT_PERSONA` で拒否。
     - 稼働中セッション検査（該当プロファイルのセッションで `isPromptActive == true`）および未完了カード検査（`BoardCoordinator` 上で `state` が `done` / `failed` 以外のカードの `assigneePersonaId` または `reviewerPersonaId` に設定されている）を行い、該当があれば `ECONFLICT: PERSONA_IN_USE` で拒否する。
     - 通過時は `<botHome>/profiles/<personaId>` を `<botHome>/.agent_os/archived_profiles/<personaId>_<timestamp>` へ移動（退避アーカイブ）し、メモリ上のアイドルセッションがあればクローズ退避する。
  4. **自動 `context_reload` と VFS 保護維持**:
     - `createPersona` / `updatePersona` / `deletePersona` 完了直後に、`ActorSessionManager.reloadActiveSessionsForBotHome(homeDir, personaId: updatedWorkspaceMd ? null : canonicalPersonaId)` を自動実行し、アクティブセッションの `snapshotGeneration` を `+1` 更新する（`default` に `SOUL.md` が作成された場合は `bootstrap -> task` フェーズ遷移も自動反映される）。
     - Task Phase の Bot セッションに対する `VfsAclPolicyBuilder` の `/workspace/profiles`・`SOUL.md`・`AGENTS.md` Read-Only 保護は一切緩和しない（エージェントの自己改ざん防止維持）。

---

## 4. チャット履歴永続化・完了通知連携・`U-01` グループ議論・`U-02` タスク分解（`[D-1406]` 〜 `[D-1408]`）

D-1406: チャットタイムライン永続ストア（`ChatTimelineStore`）によるプロファイル別／グループ／Mode A 履歴分離と `WorkspaceTaskLedger` 状態確定点での一元通知カード挿入
- **対応 REQ**: `REQ-03`, `REQ-04`, `REQ-06`（技術境界 `A-05`）
- **対象ファイル**:
  - `packages/agent_domain/lib/src/chat_timeline_entry.dart`（新設、`agent_domain.dart` export）
  - `packages/agent_drivers/lib/src/session/chat_timeline_store.dart`（新設、`agent_drivers.dart` export）
  - `packages/agent_runtime/lib/src/board/workspace_task_ledger.dart`
  - `packages/agent_runtime/lib/src/board/board_coordinator.dart`
  - `packages/agent_runtime/lib/src/chat/chat_notification_bridge.dart`（新設）
- **ストリーム分離規則と保存形式**:
  1. **正規ストリーム ID（`streamContextId`）と解決関数 `ChatTimelineStore.resolveStreamContextId`**:
     - シグネチャ: `static String? resolveStreamContextId({required bool isBotMode, required String personaId, required String contextId, bool hasTaskId = false})`
     - **非混入保証**: `hasTaskId == true`、または `contextId` が `'card:'`、`'retro:'`、`'consult:'`、`'task:'` で始まる場合は常に `null` を返し、チャットタイムラインへの記録・配信の対象外として 100% 分離する。
     - **Mode A シングルチャット（`isBotMode == false`）**: `session/new` 既定の `'session:<sessionId>'`、レガシー `'chat:main'`、および明示 `'chat:direct:mode_a'` のすべてを正規ストリーム **`'chat:direct:mode_a'`** に一元マップする（これにより Mode A セッションでもターン履歴と通知が漏れなく `<cwd>/.agent_os/chat_timelines/` に永続化される）。
     - **Mode B/C グループチャット（`isBotMode == true && contextId == 'chat:group'`）**: **`'chat:group'`**（全員参加ルーム）。
     - **Mode B/C シングルチャット（`isBotMode == true` の上記以外）**: `'chat:direct:<id>'` はそのまま正規化し、レガシー `'chat:main'` または `'session:<sessionId>'` は `'chat:direct:${personaId.isEmpty ? "default" : personaId}'`（例: `'chat:direct:default'`）へ正規化マップする。
  2. **保存場所**:
     - `<stateRootDir>/.agent_os/chat_timelines/<encodedStreamId>.jsonl`（Mode B/C は `<botHome>/.agent_os/chat_timelines/`、Mode A は `<cwd>/.agent_os/chat_timelines/`。`ensureAgentOsGitignoreSync` により VCS 非追跡）。
     - 1 行 1 JSON オブジェクト（`SecretRedactor` 適用済み）。読込時は末尾 `limit` 件（既定 `200` 件）を高速取得でき、破損行があってもスキップしてクラッシュしない。
  3. **`ChatTimelineEntry` スキーマ（`agent_domain`）**:
     - 共通フィールド: `entryId`, `streamContextId`, `kind` (`'user_message' | 'bot_message' | 'task_notification' | 'system_notice'`), `timestampUtc`, `personaId?`, `displayName?`, `text`, `cwd?`, `metadata` (`Map<String, dynamic>`)。
     - `kind == 'task_notification'` の `metadata` 構造:
       ```json
       {
         "cardId": "card_01",
         "cardTitle": "認証ミドルウェアのトークン期限切れ改善",
         "fromState": "in_progress",
         "toState": "review",
         "column": "review",
         "assigneePersonaId": "implementer",
         "reviewerPersonaId": "reviewer",
         "implementedByPersonaIds": ["implementer"],
         "targetWorkspaceDir": "C:\\repo",
         "workingChangeId": "kxyz12345678",
         "pendingInput": null,
         "diagnosticReason": null,
         "availableActions": ["view_diff", "approve_done", "request_rework", "start_next_ready"]
       }
       ```
- **`WorkspaceTaskLedger` 状態確定点での一元チャット通知フック**:
  - `BoardEventBusRunner` が `BoardCoordinator` を経由せず直接 `ledger.settleCardBudgetRun` / `ledger.markCardConflict` / `ledger.recordRunFailure` を呼び出す経路でも通知漏れが一切発生しないよう、通知フックは **`WorkspaceTaskLedger` の単一コールバック `void Function(BoardCard previous, BoardCard updated)? onCardStateChanged`** に一元化する。
  - `WorkspaceTaskLedger` 内の全状態変更メソッド（`transitionCard`、予算超過時の `settleCardBudgetRun` による `needs_input` 遷移、競合検出時の `markCardConflict` による `conflict` 遷移、実行異常時の `recordRunFailure` による `failed` 遷移）において、`store.save` が成功し **Level 1 `_cardMutex` を解放した直後** に `previous.state != updated.state` であれば `onCardStateChanged(previous, updated)` を発火する（再起動時の `in_progress -> paused` 安全降格は通知対象外）。
  - `BoardCoordinator` は `ledger.onCardStateChanged` を `ChatNotificationBridge` に接続する。`updated.originChatContextId` が非空（正規化 `streamContextId` 解決済み）であり、かつ到達状態 `updated.state` が以下の通知対象集合に含まれる場合：
    - 通知対象状態: **`review`、`done`、`needs_input`、`blocked`、`conflict`、`failed`**
  - `ChatNotificationBridge` が状態に応じた `availableActions` を算出する：
    - `review`: `['view_diff', 'approve_done', 'request_rework']`
    - `done`: `['view_diff', 'start_next_ready']`
    - `needs_input`: `['answer_resume', 'view_diff']`
    - `blocked` / `conflict` / `failed`: `['view_diff', 'open_card_editor']`
  - 当該 `originChatContextId` の `ChatTimelineStore` に `task_notification` エントリを永続追記した直後、ACP 通知 `_fm_agent_os/chat_event`（`eventKind: 'task_notification'`, `entry: ...`）を配信する。

D-1407: `GroupChatOrchestrator`（`U-01`：`@mention` 連鎖＋停止時ラウンドロビン意思判定／無言 `PASS` 自然収束＋`maxBotTurns` 上限＋権限分離）
- **対応 REQ**: `REQ-01`, `REQ-04`, `REQ-07`（技術境界 `A-05`、合意 `U-01`）
- **対象ファイル**:
  - `packages/agent_runtime/lib/src/chat/group_chat_orchestrator.dart`（新設、`agent_runtime.dart` export）
  - `packages/agent_runtime/lib/src/process_runner.dart`
  - `packages/agent_runtime/lib/src/kernel_bootstrap.dart`
  - `packages/agent_runtime/lib/src/actor_session_manager.dart`
  - `packages/agent_runtime/lib/src/process_syscalls.dart`
  - `packages/agent_runtime/lib/src/bootstrap/session_context_compiler.dart`
  - `packages/agent_runtime/lib/src/prompts/agent_prompts.dart`
- **定数・パラメータ境界**:
  - `defaultMaxBotTurns = 6`、`minMaxBotTurns = 1`、`maxAllowedBotTurns = 30`。`maxBotTurns < 1 || maxBotTurns > 30` は `EINVAL: INVALID_MAX_BOT_TURNS` で事前拒否する。
  - Mode A（`agentHomeDir == null`）での実行は `EINVAL: GROUP_CHAT_REQUIRES_BOT_HOME` で拒否する。
  - 同一 `agentHomeDir` のグループルームで既に議論が進行中の場合、`interrupt: false`（既定）なら `ECONFLICT: GROUP_CHAT_ALREADY_ACTIVE` で拒否し、`interrupt: true`（ユーザーの割り込み送信）なら進行中ラウンドをキャンセル完了待機してから新ラウンドを開始する。
- **決定論的ハイブリッド進行状態機械（`U-01`）**:
  1. **初期化**:
     - `participants = listPersonaIdsInBotHome(agentHomeDir)`（例: `['default', 'architect', 'implementer', 'reviewer']`）。
     - ユーザー発言を `ChatTimelineStore`（`streamContextId: 'chat:group'`）へ保存し、`_fm_agent_os/chat_event`（`eventKind: 'message_appended'`）を送出。`botTurnCount = 0`、`transcriptLog` に直近会話履歴を読み込む。
     - ユーザー発言から有効な `@<id>`（`id in participants`、出現順・重複除去）を抽出。あれば `mentionQueue` に格納し、なければ `initialSpeaker = (defaultResponderPersonaId != null && participants.contains(defaultResponderPersonaId)) ? defaultResponderPersonaId : 'default'` を `mentionQueue` に 1 件入れる。
  2. **ループ（`while (!cancelToken.isCancelled && botTurnCount < maxBotTurns)`）**:
     - **分岐 1: `mentionQueue.isNotEmpty`（メンション連鎖フェーズ）**:
       - `speaker = mentionQueue.removeFirst()`。
       - `_emitSpeakingState(personaId: speaker, activity: 'speaking', botTurnCount: botTurnCount + 1, maxBotTurns: maxBotTurns)` を通知（左ペイン発言インジケーターが `speaker` に移動）。
       - `speaker` のグループ専用セッション（`SessionKey(personaId: speaker, contextId: 'chat:group')`）に対し、前回自分が発言した以降の新規ルーム発言一覧＋指名プロンプトを渡して `ExecutionPriority.high` でターンを実行する。
       - 完了時：応答テキスト（トリム後）を `ChatTimelineStore` に保存し、`botTurnCount += 1`、`lastSpeaker = speaker` とする。
       - 応答テキストから実在する他者メンション `@<target>`（`target != speaker && participants.contains(target)`）を出現順・重複除去で抽出し、存在する場合は `mentionQueue` に追加する。
       - `participants.length <= 1` の場合は他参加者がいないため `stopReason = 'single_participant_completed'` でループを抜ける。
     - **分岐 2: `mentionQueue.isEmpty`（会話停止 → ラウンドロビン口挟み意思確認フェーズ）**:
       - `lastSpeaker` の次のインデックスから一巡する順序で、他プロファイル列 `rrOrder = rotateParticipantsAfter(participants, lastSpeaker)`（長さ `participants.length - 1`）を作る。
       - `var someoneSpokeInRound = false;`
       - `for (final candidate in rrOrder)`:
         - `if (cancelToken.isCancelled || botTurnCount >= maxBotTurns) break;`
         - `_emitSpeakingState(personaId: candidate, activity: 'checking_intent', botTurnCount: botTurnCount, maxBotTurns: maxBotTurns)` を通知。
         - **意思確認ターン実行と `agent_runtime` 単一層での `[PASS]` 先頭保留ストリームゲート**:
           - `candidate` の `chat:group` セッションに対し、`AgentPrompts.buildGroupRoundRobinIntentPrompt(recentTranscript)`（「直前の議論に対し、あなたの専門役割から補足・異論・リスク指摘・共有ボード更新・タスク整理など口を挟むべき実質的貢献があればそのまま発言してください。追加すべき点がない場合は、他の語を一切付けず `[PASS]` とだけ返してください」）を `ActorSessionManager.runPrompt(..., suppressLeadingPassStream: true)` で実行する。
           - **実装層の一意確定（`agent_runtime` 完結・`AcpEventMapper` 変更不要）**: `LeadAgent.runTurn(..., bool suppressLeadingPassStream = false)`（`process_runner.dart`）および `KernelBootstrap` の `onProcessStreamEvent` 中継部（`kernel_bootstrap.dart`）において、`suppressLeadingPassStream == true` のターン開始時は `AgentTextDeltaEvent` / `AgentThoughtDeltaEvent` および `config.onLlmStreamEvent` の送出をインメモリ `_leadingPassStreamBuffer` に一時保留する。
             1. 累積テキスト先頭（左トリム後）が `'PASS'` / `'[PASS]'`（大文字小文字無視）の接頭辞であり得なくなった瞬間（または右トリム後 8 文字超過、あるいは変更系ツール `sys_shared_board_write` / `sys_dispatch_card` / `sys_board_transition` / `sys_board_update` / `sys_board_reorder` の呼び出しが開始された瞬間）に保留ゲートを即座に開通し、バッファ済みの全デルタイベントを元の順序でフラッシュした上で残りのストリームをリアルタイム通過させる。
             2. ターン完了時点で `isPassToken(finalText)`（トリム・大文字化後に `'[PASS]'` または `'PASS'` であり、かつ変更系ボード／共有ボードツールの実行が `0` 回）と確定した場合は、保留していた全デルタイベントを破棄（下流 `AcpEventMapper` への `agent_message_chunk` / `agent_thought_chunk` 送出 **`0` 件**）し、当該意思確認ターンのエフェメラル入出力を `pcb.memory` 履歴から巻き戻すとともに `BackgroundJobScheduler.notifyTurnCompleted` の内省バッファ加算もスキップする。その上で **`ChatTimelineStore` 保存ゼロ・`botTurnCount` 消費ゼロ** として `_emitSpeakingState(personaId: candidate, activity: 'passed', ...)` のみを通知し、次の `candidate` へ進む。
         - **口を挟む実質発言があった場合**:
           - 発言を `ChatTimelineStore` に保存・配信し、`botTurnCount += 1`、`lastSpeaker = candidate`、`someoneSpokeInRound = true` とする。
           - その発言内に有効な他者 `@<target>` メンションがあれば `mentionQueue` に積んで `break`（直ちにメンション連鎖フェーズへ復帰）。
           - メンションがなくても、新しい意見が投下されたため `break` して外側の `while` ループ先頭へ戻り（まだ `botTurnCount < maxBotTurns` なら新しい `lastSpeaker` 起点で他メンバーへのラウンドロビン確認を行う）。
       - `if (!someoneSpokeInRound)`（他メンバー全員が一巡連続で `PASS` した）：**`stopReason = 'converged_all_pass'`** として自然収束・完了する。
  3. **終了・異常系保証（`finally`）**:
     - `botTurnCount >= maxBotTurns` で終了した場合は `stopReason = 'max_bot_turns_reached'` とし、`ChatTimelineStore` に `system_notice`（「発言上限 `maxBotTurns` 回に到達したため議論を一時停止しました」）を記録する。
     - いずれかの Bot ターンでキャンセル（`StopReason.cancelled`）された場合は `'cancelled'`、LLM エラー時は `'error'` として `system_notice` を残して安全停止し、`finally` で必ず `_emitSpeakingState(personaId: null, activity: 'idle', ...)` を送出して左ペインの発言インジケーターをクリアする。
- **グループ議論セッション（`contextId == 'chat:group'`）の専用ツール権限境界（`CSpace`・`VfsAclPolicy`・`process_syscalls.dart` 完全整合）**:
  - `KernelBootstrapConfig`・`SessionContextCompiler`・`filterToolSchemasForPcb`（`process_syscalls.dart`）に `bool isGroupChatSession = false`（`sessionKey.contextId == 'chat:group'` 時に `true`）を導入し、権限矛盾ゼロで以下を強制する：
    1. **Lead `CSpace` と `VfsAclPolicy`**:
       - `SessionContextCompiler.buildLeadCSpace(..., isGroupChatSession: true)` は、グループ議論セッションに対して **`{CapRight.read, CapRight.vcsRead, CapRight.vcsTx, CapRight.llmInfer, CapRight.memManage}`** を付与する（`CapRight.writeCow`・`CapRight.exec`・`CapRight.procSpawn`・`CapRight.skillGrow` は付与しない。一方、`sys_dispatch_card` / `sys_board_transition` / `sys_board_update` / `sys_board_reorder` / `sys_shared_board_write` が要求する `CapRight.vcsTx` は保持するため `SyscallGate` で `EPERM` にならない）。
       - `VfsAclPolicyBuilder.build(..., isGroupChatSession: true)` は `/workspace` 全体を例外なしの `readOnlySubpaths: ['/workspace']`（かつ Bot ホーム内の他プロファイル `MEMORY.md` / `journal` を `deniedSubpaths`）に設定し、ワークスペースファイルの書換を Ring 0 VFS 境界でも物理遮断する。
    2. **スキーマ公開・フィルタ・システムコール登録の厳格な除外規則**:
       - `isGroupChatSession == true` のとき、`SessionContextCompiler.shouldEnableStructuredStop` は `false` を返し、`SessionContextCompiler.buildAllToolSchemas`・`filterToolSchemasForPcb(..., isGroupChatSession: true)`・および `KernelBootstrap.create` の `SyscallGate` 登録の **全 3 箇所** で以下の変更・実行・生 VCS Tx・子プロセス生成ツール群（`groupChatDeniedSyscalls`）を除外する：
         - 除外セット: `{'sys_write_file', 'sys_edit_block', 'sys_exec', 'sys_tx_begin', 'sys_tx_describe', 'sys_tx_squash', 'sys_tx_rollback', 'sys_jj_merge', 'sys_jj_integrate', 'sys_task_stack', 'sys_spawn', 'sys_wait', 'sys_kill', 'sys_request_input', 'sys_report_blocked', 'sys_persona_bootstrap_commit'}`。
         - これにより、`CapRight.vcsTx` を保持していても生 `jj` トランザクション操作（`sys_tx_*`, `sys_jj_merge`, `sys_jj_integrate`, `sys_task_stack`）はスキーマ非公開かつ `SyscallGate` 未登録（万一幻覚呼び出しされても拒否）となり、複数 Bot 同時議論中のワークスペース変更や VCS 競合を 100% 防止する。
    3. **グループ議論で有効な許可ツール集合**:
       - Read-Only コード・履歴探索（`sys_read_lines`, `sys_glob`, `sys_grep`, `sys_jj_status`, `sys_jj_log`, `sys_jj_diff`, `sys_jj_conflicts`, `sys_web_search`, `sys_web_fetch`, `sys_mem_pagein`, `sys_skill_list`, `sys_skill_read`）＋チーム相談・カンバン・共有テキストボード操作（`sys_ask_persona`, `sys_dispatch_card`, `sys_board_transition`, `sys_board_list`, `sys_board_update`, `sys_board_reorder`, `sys_shared_board_list`, `sys_shared_board_read`, `sys_shared_board_write`）のみが一貫して機能する。

D-1408: `TaskDecompositionService`（`U-02`：Read-Only コード調査に基づく構造化サブタスク分解プレビュー生成と事前検証付き一括起票 `batchCreateCards`）
- **対応 REQ**: `REQ-03`, `REQ-05`, `REQ-06`（合意 `U-02`）
- **対象ファイル**:
  - `packages/agent_runtime/lib/src/board/task_decomposition_service.dart`（新設、`agent_runtime.dart` export）
  - `packages/agent_runtime/lib/src/board/workspace_task_ledger.dart`
  - `packages/agent_runtime/lib/src/prompts/agent_prompts.dart`
- **フェーズ 1: 分解プレビュー生成 `generateDecompositionPreview`（副作用ゼロ）**:
  - 入力:
    - `sourceCardId`（任意: 手動登録済みカードから分解する場合。指定時は当該カードの `title`, `description`, `acceptanceCriteria`, `targetWorkspaceDir` を読み取る）
    - `requirementText`（任意: チャットやテキストから直接分解する場合。`sourceCardId` と両方空なら `EINVAL: MISSING_DECOMPOSITION_INPUT`）
    - `targetWorkspaceDir`（対象 `.jj` リポジトリ）
    - `agentHomeDir`（Mode B/C 時）
    - `analyzerPersonaId`（任意: 分析担当プロファイル、省略時は `'default'` / `'mode_a'`）
    - `originChatContextId`（任意: チャット起点時）
  - 実行方式:
    - `sys_ask_persona` と同様の短命 Read-Only 調査セッション（`CapRight.read`, `CapRight.vcsRead`, `CapRight.llmInfer`, `CapRight.memManage`、`ExecutionPriority.high`、ボード変更ツール非公開、ステップ上限 12）を対象 `targetWorkspaceDir` 上で起動する。
    - プロンプトには利用可能な全プロファイル一覧（`personaId`, `displayName`, `roleDescription`）を注入し、対象リポジトリを `sys_glob` / `sys_grep` / `sys_read_lines` で調査した上で、以下の JSON スキーマに従う分解案を出力させる：
      ```json
      {
        "analysisSummary": "認証ミドルウェアと設定画面の現状調査結果...",
        "subtasks": [
          {
            "tempId": "sub_1",
            "title": "バリデーションスキーマの実装",
            "description": "...",
            "acceptanceCriteria": "...",
            "assigneePersonaId": "implementer",
            "reviewerPersonaId": "reviewer",
            "stackOnTempId": null
          }
        ]
      }
      ```
    - **正規化と職務分掌自動補正**: LLM 出力から JSON ブロックを抽出・パースし（不正 JSON 時は `EIO: INVALID_DECOMPOSITION_OUTPUT`）、Mode B/C で複数プロファイルが存在する場合に `assigneePersonaId == reviewerPersonaId` となっていれば別の有効プロファイル（または `null`＝人間レビュー）へ自動補正し、`sortOrder` 候補（`10, 20, ...`）を付与した `DecompositionPreview` を返す。**この時点では台帳にカードを 1 枚も作成しない**。
- **フェーズ 2: 確認・微調整後の一括コミット起票 `WorkspaceTaskLedger.batchCreateCards`**:
  - 入力: `items`（ユーザーが UI プレビューで編集・除外フィルタした後の確定サブタスク配列）、`sourceCardId?`, `linkSourceAsParent`（既定 `false`、元カードを Stacked 親にするか、`discussionLog` への分解記録＋元カード `paused`/`done` 等のリンクに留めるかを選択可能）、`originChatContextId?`, `originPersonaId?`, `autoStartFirst`（既定 `false`）。
  - **厳格な事前一括検証（Zero-Side-Effect Rejection）**:
    1. `items.isEmpty` → `EINVAL: EMPTY_DECOMPOSITION_COMMIT`（0 件選択時は即拒否）。
    2. 全アイテムについて、`title` 非空、`assigneePersonaId != reviewerPersonaId`、実在プロファイル確認、モデル・推論強度・`CardBudget` 妥当性、バッチ内 `tempId` / 既存 `parentTaskId` の非循環トポロジカル順序を **1 つ目の `jj workspace` を切る前にすべて検証** する。1 件でも違反があれば副作用ゼロで `EINVAL` を返す。
  - **一括割当と失敗時補償ロールバック**:
    - トポロジカル順（親 `tempId` が先に作られ、子の `parentTaskId` に実 `cardId` を引き継ぐ）で順次 `createCard` を実行し、希望 `sortOrder` を設定する。万一 N 枚目の `jj workspace add` または `store.save` が失敗した場合は、1..N-1 枚目で作成したカードとワークスペースを `deleteCard(..., abandonChange: true)` で補償削除してからエラーを返す。
    - `sourceCardId` が指定されていた場合、元カードの `discussionLog` に分解生成された子カード ID 一覧を追記保存する。

---

## 5. プロジェクト `cwd` / `botHome` 動的切替と自己改善リアルタイム進行診断（`[D-1409]` 〜 `[D-1410]`）

D-1409: プロジェクト `cwd` および `botHome` の無再起動動的切替、会話履歴引き継ぎ付きクリーン再ブートストラップ、稼働中 `card:*` 非破壊保護、ディレクトリブラウズ検証
- **対応 REQ**: `REQ-01`, `REQ-02`, `REQ-10`（技術境界 `A-02`、合意 `U-05`）
- **対象ファイル**:
  - `packages/agent_drivers/lib/src/fs/workspace_directory_browser.dart`（新設、`agent_drivers.dart` export）
  - `packages/agent_runtime/lib/src/board/workspace_task_ledger.dart`
  - `packages/agent_runtime/lib/src/board/board_coordinator.dart`
  - `packages/agent_runtime/lib/src/kernel_bootstrap.dart`
  - `packages/agent_runtime/lib/src/actor_session_manager.dart`
- **ローカルディレクトリ一覧ブラウズ補助 `WorkspaceDirectoryBrowser.browse`**:
  - 引数: `directoryPath`（省略または空文字時は現在のアクティブ `cwd`。特殊値 `'__roots__'` 指定時、Windows では存在する論理ドライブ `A:\`〜`Z:\` 一覧を返す）。
  - 動作:
    - 対象パスが未存在なら `ENOENT: DIRECTORY_NOT_FOUND`、通常ファイルなら `EINVAL: NOT_A_DIRECTORY`。
    - `Directory(normPath).listSync(followLinks: false)`（**非再帰・シンボリックリンク非追跡** によりジャンクション無限ループを 100% 防止）で直下のサブディレクトリのみを列挙し、個別エントリの権限拒否（`FileSystemException`）は握り潰してスキップする（クラッシュゼロ）。
    - 各エントリに `{name, path, isJjRepo, isGitRepo, hasBotSoul}` フラグを付与し、`.jj` リポジトリ優先＋名前昇順でソートして返す（上限 500 エントリ）。
- **動的スコープ検証・初期化・切替手順**:
  1. **検証とオプション初期化**:
     - 新 `cwd`（および指定時は新 `botHome`）を正規化し、`Directory.existsSync()` を確認（不在時は `ENOENT: WORKSPACE_NOT_FOUND`、ファイル指定時は `EINVAL: NOT_A_DIRECTORY`）。
     - `initJjIfMissing == true` かつ `.jj` が存在しないディレクトリの場合は、`JjCliRunner` で `jj --no-pager git init --colocate` を実行し、終了コード `0` を確認する（失敗時は `EIO: JJ_INIT_FAILED`）。
     - `JjRepositoryIdentity.tryResolve(targetPath)` で有効な Jujutsu リポジトリ実体であることを検証する。非 `.jj` ディレクトリであれば **`EINVAL: NOT_A_JJ_REPO` で即時拒否し、切替前の `cwd` / `botHome`・セッション・台帳には一切触れない**。
  2. **`BoardCoordinator` スコープの非破壊更新**:
     - `WorkspaceTaskLedger.defaultTargetWorkspaceDir` を可変プロパティ（`updateDefaultTargetWorkspaceDir(String newDir)`）へ拡張する。
     - **同じ `botHome` のままプロジェクト `cwd` のみを `<repoA> -> <repoB>` へ切り替えた場合**: `BoardCoordinatorRegistry` のキーは `botHome` のままであるため既存の `BoardCoordinator` が継続使用され、`updateDefaultTargetWorkspaceDir(<repoB>)` により以降の新規カードの既定 `targetWorkspaceDir` と `_primaryJjDriver` が `<repoB>` に切り替わる。既に `<repoA>` で作成済み・`in_progress` 稼働中のカードは自身の `card.targetWorkspaceDir == <repoA>` と `card.workspaceRoot` を保持しているため **1 ミリも中断・破壊されない**。
     - **Mode A から新しく `botHome` を動的アタッチした場合（`U-05`）、または別 `botHome` へ切り替えた場合**: 新スコープの `BoardCoordinator` を `boardRegistry.getOrCreate` で取得・`restoreAndReconcile()` し、旧スコープで稼働中カードがあっても `dispose` せずバックグラウンド完走を許す。なお `detachBotHome: true`（Mode B/C → Mode A 離脱）が要求された場合は、旧 `botHome` で稼働中カード（`eventBus.hasActiveRuns`）・進行中グループ議論・走行中内省ジョブのいずれかが存在すれば `ECONFLICT: BOT_JOBS_ACTIVE` で事前拒否する。
  3. **会話履歴引き継ぎ付きクリーン再ブートストラップ `ActorSessionManager.rebindChatSessionsWorkspace`（不変 `final` 参照の完全刷新）**:
     - `KernelBootstrap` 内の `final ExecutionRoots executionRoots`、`final JjDriver jjDriver`（`defaultWorkingDirectory`, `namespace`, `sharedJjMutex`）、`Win32JobExecDriver`、`WorkspacePageFreshnessChecker`、および上位 `AcpEventMapper` の `namespace` / `jjContext` は生成時に固定されるため、インプレースの部分フィールド書換は行わず、**ポータブル会話状態のみを引き継いで新 `ExecutionRoots` の `KernelBootstrap` をクリーン再生成・差し替える方式** を採る：
       1. **事前アクティブ検査・協調キャンセル**: 非カード系セッション（`!session.isCardBoundSession`）のうち `session.isPromptActive == true` のものがある場合、`cancelActiveChat == false` なら状態変更前に `ECONFLICT: CHAT_PROMPT_ACTIVE` で拒否し、`cancelActiveChat == true` ならキャンセルを要求してターン終了を待機する。**稼働中の `card:*` セッション（`isCardBoundSession == true`）は一切触らず、各自の隔離 `card.workspaceRoot` 上で継続実行させる**。
       2. **引き継ぎ対象の抽出と旧リポジトリ固有 `VfsCleanPage` パージ**:
          - 現在クライアントが保持しているプライマリ／アクティブなチャットセッション（同じモード内での `cwd` 切替時は同一 `sessionId`・`SessionKey` を維持、Mode A → Mode B/C アタッチ時は `'mode_a'` → `'default'` へ昇格可能）から以下を抽出する：
            - `CanonicalTurn` 会話ターン履歴リスト。ただし、旧リポジトリ（`<repoA>`）の `/workspace/...` ファイル行スライスを参照する **`VfsCleanPage` キャッシュページはすべて退避／パージ** し、切替後に `ContextPager` や `sys_mem_pagein` が旧リポジトリのファイル内容を新リポジトリのものと誤認するリスクをゼロにする。
            - `leadAgent.turnCounter` / `leadAgent.canonicalCallSeq`、および明示選択されていた `modelResolver.sessionSelectedModel` / `reasoningEffortResolver.sessionSelectedReasoningEffort`（新スコープの `ModelPolicy` で許可されている場合のみ引き継ぎ、非許可ならクリアして既定解決へ戻す）。
          - 参照されていないアイドル中の他チャットセッションはスナップショット保存後にメモリから退避（`dispose`）し、次回アクセス時に新 `ExecutionRoots` で遅延オープンさせる。
       3. **旧 `KernelBootstrap` 破棄と新 `KernelBootstrap` クリーン生成**:
          - 旧セッションの未コミット `pcb.jjContext` を破棄し、旧 `_activeByCanonicalKey`（旧 `stateRootDir` スコープキー）を解除した上で旧 `KernelBootstrap.dispose()`（`ownedClosers` / `mcpServerManager` 等）を実行する。
          - 新しい `ExecutionRoots(cwd: newCwd, agentHomeDir: newBotHome, personaId: targetPersonaId)`、新 `BoardCoordinator`、および `repoLockRegistry.mutexForWorkspace(newCwd)` にバインドされた新 `JjDriver` を持つ新規 `KernelBootstrap` を `bootstrapFactory` / `KernelBootstrap.create` で生成する（これにより `VfsNamespace`・Slot 4 プロジェクト `AGENTS.md`・スキル階層・`WorkspacePageFreshnessChecker` がすべて新スコープで一括再構築される）。
          - 抽出した `CanonicalTurn` 履歴・カウンタ・選択モデル／推論強度を新 `KernelBootstrap` へ復元し、新 `ManagedActorSession` として `_activeById[sessionId]` と新 `stateRootDir` の `_activeByCanonicalKey` に再登録してスナップショットを保存する。
          - `onSessionMaterialized(newManagedSession, restored: true)` を呼び出し、上位 `AcpServer` 側で `AcpSessionEntry` と `AcpEventMapper` を新 `KernelBootstrap` に再バインドさせる（`[D-1411]`）。

D-1410: `BackgroundJobScheduler.inspectGrowthStatus` 非破壊リアルタイム進行スナップショット公開とジョブ開始／失敗／`noopReason` イベント拡張
- **対応 REQ**: `REQ-01`, `REQ-09`（技術境界 `A-06`）
- **対象ファイル**:
  - `packages/agent_runtime/lib/src/background_job_scheduler.dart`
- **インメモリ追跡メタデータの追加**:
  - `_IdleTimerMeta`: `_idleTimers[sessionId]` 登録時に `{sessionId, agentHomeDir, personaId, startedAtUtc, dueAtUtc}` を `_idleTimerMetas[sessionId]` に記録し、タイマー発火・キャンセル時に同時削除する。
  - `_runningJobIdsByHomePersona`: `_dispatchJob` で `status: running` をディスク保存した瞬間から終了まで `jobId` を保持する（`_personaJobLocks` をロックせずに外から O(1) で現在走行中ジョブを参照するため）。
- **非破壊 Read-Only 進行スナップショット `inspectGrowthStatus(String agentHomeDir, {int recentJobLimit = 30})`**:
  - **ロック非取得契約**: `_personaJobLocks` も `repoLockRegistry` も一切取得せず、内省 LLM 実行中であっても即座に以下の JSON マップを返す：
    ```json
    {
      "agentHomeDir": "C:\\bot_home",
      "timestampUtc": "2026-12-08T04:00:00.000Z",
      "inFlightJobCount": 1,
      "retrospectiveIdleDelaySeconds": 180,
      "personas": [
        {
          "personaId": "implementer",
          "isReflecting": true,
          "activeRunningJobId": "20261208T035950Z_0001_a1b2",
          "pendingJobCount": 0,
          "conflictPendingCount": 0,
          "pendingBuffer": {
            "hasBuffer": true,
            "sessionId": "sess_02",
            "bufferedTurnCount": 2,
            "bufferedFrictionCount": 1,
            "activatedSkills": ["jj-pointer-check"],
            "editedFileCount": 3
          },
          "idleTimer": {
            "active": true,
            "sessionId": "sess_02",
            "dueAtUtc": "2026-12-08T04:02:30.000Z",
            "remainingMs": 150000
          },
          "lastCompletedOrTerminalJob": {
            "jobId": "20261208T035000Z_0000_ff01",
            "status": "noop",
            "triggerReason": "card_done",
            "updatedAtUtc": "2026-12-08T03:50:12.000Z",
            "action": "noop",
            "mutatedSkills": [],
            "noopReason": "Routine edit with zero friction; existing skill already covers workflow.",
            "errorMessage": null,
            "conflictedFiles": []
          }
        }
      ],
      "recentJobs": [
        {
          "jobId": "20261208T035950Z_0001_a1b2",
          "personaId": "implementer",
          "kind": "retrospective",
          "status": "running",
          "triggerReason": "manual_reflect",
          "originSessionId": "sess_02",
          "createdAtUtc": "...",
          "updatedAtUtc": "...",
          "retroWorkspaceName": "ws-retro-20261208T035950Z_0001_a1b2",
          "retroWorkspaceExists": true,
          "result": { ... }
        }
      ]
    }
    ```
- **`GrowthEvent` リアルタイム進行通知の拡張（既存テスト完全互換）**:
  - `GrowthEvent` にオプションフィールド `final String? triggerReason;`, `final String? noopReason;`, `final String? errorMessage;` を追加（`toJson()` では non-null 時のみ出力し、既存の `personaId`, `contextId`, `runPhase`, `kind`, `skills`, `jjChangeId` を 100% 維持）。
  - `_dispatchJob` において：
    1. `runningRec` 保存直後に `GrowthEvent(kind: 'job_started', triggerReason: runningRec.triggerReason, ...)` を送出（左ペインの 🧠 内省中インジケーターを即時点灯）。
    2. `runResult.status == BackgroundJobStatus.noop` 時に `noopReason: runResult.noopReason` を添付して `kind: 'noop'` を送出。
    3. `runResult.status == BackgroundJobStatus.failed` 時に `errorMessage: runResult.errorMessage` を添付して `kind: 'job_failed'` を送出（いずれの完了イベントでも左ペインの内省中インジケーターが即座に消灯・更新される）。
- **オフラインプロファイル指定での手動内省サポート `triggerReflectForPersona`**:
  - まだチャットセッションを開いていないサブプロファイルに対しても UI から `Reflect Now` を実行できるよう、`originSessionId` が省略された場合は `_pendingBuffers` 内の該当 `(agentHomeDir, personaId)` バッファを優先検索し、なければ `'manual:<personaId>'` を `originSessionId` として `triggerReflectNow` を呼び出すヘルパを提供する。

---

## 6. `30_requirement.md` 受入条件に対応する確認観点・テスト手順（Domain / Drivers / Runtime 層）

1. **`REQ-05` / `[D-1401]`, `[D-1402]`, `[D-1403]` の確認手順（`E1`, `E3`）**:
   - 全 10 種の `BoardCardState` に対して `card.resolveColumn()` を呼び出し、`needs_input`, `blocked`, `conflict`, `failed`（および `hasConflicts: true` の `review`）がすべて `BoardColumnKind.blocked` になることを単体テストで検証する。
   - `sortOrder` を持たない旧 `card.md` と `.json` フィクスチャを `BoardCardStore.loadAll()` で読み込み、`createdAtUtc` 順に復元されることを確認した後、`reorderCards` と `updateCard` を実行し、別インスタンスで再 `loadAll()` しても新しい順列と編集内容が完全一致し、`implementedByPersonaIds` 改ざん要求や `assignee == reviewer`・親子循環が `EINVAL` で拒否されることを検証する。
   - `in_progress` 稼働中カードに対して `updateCard` でタイトル・受入条件・`CardBudget` 上限を更新しても `consumed*` カウンタと隔離 `ws-card-*` が破壊されないこと、および稼働中の `targetWorkspaceDir` 変更が `ECONFLICT` で拒否されることを検証する。
2. **`REQ-07` / `[D-1404]` の確認手順（`E1`, `E3`）**:
   - 外部 `.jj` リポジトリを `cwd` とする Mode C セッションを複数プロファイル（`default`, `architect`, `implementer`）で起動し、`sys_shared_board_write`（`overwrite`, `append`, `replace_text`, `clear`）を並行呼び出しして `<botHome>/shared_boards/<boardId>.md` が破損なく更新され、`SharedBoardEvent` が順序通り発火することを検証する。
   - パストラバーサル ID（`../SOUL` 等）の `EINVAL` 拒否、Bot ホーム内セッションからの一般 `sys_write_file('/workspace/shared_boards/x.md')` の `EACCES` 拒否、Mode A での `BOT_MODE_REQUIRED` 拒否を検証する。
3. **`REQ-08` / `[D-1405]` の確認手順（`E1`）**:
   - `PersonaManagementService.createPersona` で新規プロファイルを作成し、`profile.yaml`, `SOUL.md`, `AGENTS.md`, `MEMORY.md` が生成され `listPersonas` に即時出現することを検証する。
   - `updatePersona` で既存プロファイルおよび `WORKSPACE.md`・アイコン（プリセットおよび 64KiB 以下 PNG Data URI）を更新し、稼働中セッションの `snapshotGeneration` が自動インクリメントされること、重複 ID（`EEXIST`）・不正モデル・`temperature: 2.5`・SVG Data URI / 過大アイコン（`EINVAL`）・稼働中プロファイル削除（`ECONFLICT`）が既存ファイル無傷で拒否されることを検証する。
4. **`REQ-03`, `REQ-04`, `REQ-06` / `[D-1406]`, `[D-1407]`, `[D-1408]` の確認手順（`E1`）**:
   - 決定論的フェイク LLM を用い、`GroupChatOrchestrator` で ① User → `@architect` 発言（次メンションなし） → ラウンドロビンで `implementer` が `[PASS]`（`ChatTimelineStore` に保存されず `botTurnCount` も増えないこと） → `reviewer` が発言し `@architect` をメンション → `architect` 発言後に `implementer`・`reviewer` 双方が `[PASS]` で `maxBotTurns` 前に `converged_all_pass` 収束するシナリオ、② 相互メンション無限ループが `maxBotTurns = 1` および `3` で厳密に停止するシナリオ、③ 手動キャンセル停止、④ グループ議論中 Bot からの `/workspace` ファイル書込 `EACCES` 拒否と `sys_shared_board_write` / `sys_board_reorder` 成功を検証する。
   - `TaskDecompositionService` でプレビュー生成時点ではカード数が `0` のままであること、一部編集・1 件除外後の `batchCreateCards` で指定カード群のみが一括作成されること、チャット起点カードが `needs_input` / `review` / `done` に遷移した際に `ChatTimelineStore` へ `task_notification` が自動記録されることを検証する。
5. **`REQ-02`, `REQ-09` / `[D-1409]`, `[D-1410]` の確認手順（`E1`）**:
   - `<repoA>` で `card_01` が `in_progress` 実行中にアクティブ `cwd` を `<repoB>` へ切り替え、`chat:direct:default` が `<repoB>` のファイルを `sys_read_lines` で読める一方、`card_01` が `<repoA>` の隔離ワークスペースでエラーなく `review` まで完走すること、および非 `.jj` パス指定時に `EINVAL: NOT_A_JJ_REPO` で旧 `<repoA>` が維持されることを検証する。
   - 実質ターン実行直後のバッファ・タイマー待機状態、実行ゲート保持中の `running` 状態、完了後の `noopReason` / `mutatedSkills` / `errorMessage` / `conflictedFiles` が `inspectGrowthStatus` でブロックなく取得できることを検証する。
