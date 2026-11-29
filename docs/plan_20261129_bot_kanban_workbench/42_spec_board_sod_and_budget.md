# 42_spec_board_sod_and_budget.md — カンバン永続化・VFS 改ざん防止・職務分掌・二階層実行予算 詳細設計書（`REQ-01`, `REQ-02`, `REQ-03`）

- **親設計書**: [40_specification.md](./40_specification.md)
- **対象要求**: [30_requirement.md](./30_requirement.md) `REQ-01`, `REQ-02`, `REQ-03`（および `REQ-08` 後方互換境界）
- **実測技術根拠**: [bot_kanban_workbench_boundaries.md](../cheatsheet/bot_kanban_workbench_boundaries.md) Q3, Q4 / [personas_skills_and_session_resume.md](../cheatsheet/personas_skills_and_session_resume.md) Q1〜Q3
- **本設計書で正式定義する設計項目 ID**: `D-902`, `D-903`, `D-904`, `D-905`, `D-906`, `D-907`, `D-908`

---

## 1. Ring 0 純粋契約 `BoardCard` / `BoardCardState` / `CardBudget` / `PendingInputPrompt`

D-902: Ring 0 純粋契約 `BoardCard` / `BoardCardState`（`todo`/`running` 互換）・`CardBudget`・`PendingInputPrompt`（[REQ-01], [REQ-02], [REQ-03]）

`packages/agent_kernel/lib/src/board_card.dart` を新設し（`agent_kernel.dart` から export）、`package:yaml` やファイル I/O を一切含まない純粋 Dart データ契約（`[D-901]` `E3-1` 準拠）として拡張カンバンカードモデルを定義する。

### 1.1 `BoardCardState` と `StackedTaskState` の双方向互換マッピング

- **正規状態値（10 状態）**:
  - 通常進行レーン: `backlog` (`'backlog'`), `ready` (`'ready'`), `in_progress` (`'in_progress'`), `review` (`'review'`), `done` (`'done'`)
  - 例外・待機状態: `needs_input` (`'needs_input'`), `blocked` (`'blocked'`), `conflict` (`'conflict'`), `paused` (`'paused'`), `failed` (`'failed'`)
- **レガシー互換エイリアス受理（双方向）**:
  - `BoardCardState.tryParse(String raw)`: 大文字小文字・前後空白を正規化した上で、上記 10 種の `wireValue` に加え、Stage 3 `StackedTaskState` の **`'todo'` → `BoardCardState.backlog`**（`stack_create` / モード A 既存 UI 互換として `toLegacyTaskState` では `todo` に射影）、**`'running'` → `BoardCardState.inProgress`** を双方向受理する。未知文字列は `null` を返し、上位で `EINVAL: INVALID_CARD_STATE` とする。
  - `BoardCardState.toStackedTaskState()`: 既存の `_fm_agent_os/stack_list` 呼び出し元や `StackedTaskNode` 同期のため、`backlog | ready -> StackedTaskState.todo`, `inProgress -> StackedTaskState.running`, `paused | needsInput | blocked -> StackedTaskState.paused`, `conflict -> StackedTaskState.conflict`, `review -> StackedTaskState.review`, `done -> StackedTaskState.done`, `failed -> StackedTaskState.failed` へ決定論的に射影する。

### 1.2 `CardBudget`・`PendingInputPrompt`・`BoardDiscussionEntry`・`BoardCard` データ構造

1. **`CardBudget`（カード固有実行予算・累積消費モデル）**:
   ```dart
   class CardBudget {
     const CardBudget({
       this.maxTotalTokens,
       this.maxUncachedPromptTokens,
       this.maxCostMicroUsd,
       this.consumedTotalTokens = 0,
       this.consumedUncachedPromptTokens = 0,
       this.consumedCostMicroUsd = 0,
     });

     final int? maxTotalTokens;
     final int? maxUncachedPromptTokens;
     final int? maxCostMicroUsd;
     final int consumedTotalTokens;
     final int consumedUncachedPromptTokens;
     final int consumedCostMicroUsd;
   }
   ```
   - **バリデーション（`CardBudget.validate()`）**:
     - `maxTotalTokens`, `maxUncachedPromptTokens`, `maxCostMicroUsd` のいずれかが非 `null` かつ **`<= 0`** の場合は **`EINVAL: INVALID_CARD_BUDGET`** を返す（`0` 以下の不正上限指定を機械拒否）。
     - `consumed* < 0` の場合も `EINVAL: INVALID_CARD_BUDGET` を返す。
   - **残り予算ゲッター**:
     - `int? get remainingTotalTokens => maxTotalTokens == null ? null : maxTotalTokens! - consumedTotalTokens;`
     - `int? get remainingUncachedPromptTokens => maxUncachedPromptTokens == null ? null : maxUncachedPromptTokens! - consumedUncachedPromptTokens;`
     - `int? get remainingCostMicroUsd => maxCostMicroUsd == null ? null : maxCostMicroUsd! - consumedCostMicroUsd;`
   - **増分加算メソッド**: `CardBudget addUsage({int totalTokens = 0, int uncachedPromptTokens = 0, int costMicroUsd = 0})`（負数入力は `max(0, ...)` で保護した不変コピーを返す）。

2. **`PendingInputPrompt`（`needs_input` 保留質問・エスカレーション情報）**:
   - フィールド: `question` (`String`, 非空), `options` (`List<String>`), `contextSummary` (`String`), `sessionKey` (`String?`, 例: `'implementer::card:card_01'`), `escalationReason` (`String?`, `'USER_QUESTION' | 'MAX_REWORKS_EXCEEDED' | 'MAX_REPLANS_EXCEEDED' | 'QUOTA_EXCEEDED'`), `requestedAtUtc` (`String`, ISO-8601)。
   - `toJson()` / `fromJson()` を備え、`card.md` Frontmatter の `pendingInput` およびモード A `.json` にそのまま格納する。

3. **`BoardDiscussionEntry`（カード議論・状態遷移タイムラインエントリ）**:
   - フィールド: `timestampUtc` (`String`), `actorType` (`'bot' | 'human' | 'system'`), `actorId` (`String`, 例: `'implementer'`, `'reviewer'`, `'human'`, `'kernel'`), `eventKind` (`'created' | 'transition' | 'rework' | 'needs_input' | 'answered' | 'escalation' | 'budget_exceeded' | 'note'`), `fromState` (`String?`), `toState` (`String?`), `message` (`String`)。

4. **`BoardCard` 全保持フィールド**:
   - 識別・基本情報: `cardId` (`StackedTaskRegistry.validTaskIdPattern = RegExp(r'^[a-zA-Z0-9_-]{1,48}$')` 必須、違反は **`EINVAL: INVALID_CARD_ID`** でパストラバーサル `../` 等を完全拒否), `title` (非空 `String`), `state` (`BoardCardState`)
   - 依存・VCS 情報: `parentTaskId` (`String?`), `targetWorkspaceDir` (`String`, 正規化絶対パス), `workspaceName` (`String`, 既定 `'ws-card-$cardId'`), `workspaceRoot` (`String`, `<targetWorkspaceDir>/.agent_os/ws/card_$cardId`), `baseChangeId` (`String`), `workingChangeId` (`String`), `commitId` (`String`), `lastSyncedOpId` (`String?`), `hasConflicts` (`bool`), `conflictedFiles` (`List<String>`)
   - 担当・職務分掌・モデル: `assigneePersonaId` (`String?`), `reviewerPersonaId` (`String?`), **`implementedByPersonaIds`** (`List<String>`, 重複なし順序保持；カーネル専用更新メソッド `recordImplementer(String personaId)` で追記), `assignedModel` (`String?`)
   - 反復カウンタ・上限: `reworkCount` (`int`, 初期 `0`), `maxReworks` (`int`, 既定 **`3`**, `>= 0` 必須), `replanCount` (`int`, 初期 `0`), `maxReplans` (`int`, 既定 **`2`**, `>= 0` 必須)
   - 予算・保留質問・診断: `budget` (`CardBudget`), `pendingInput` (`PendingInputPrompt?`), `diagnosticReason` (`String?`, 破損・ワークスペース喪失時の診断コード)
   - 本文・議論ログ: `description` (`String`), `acceptanceCriteria` (`String`), `discussionLog` (`List<BoardDiscussionEntry>`)
   - 時刻メタデータ: `createdAtUtc` (`String`), `updatedAtUtc` (`String`)
   - 互換 JSON 出力 `toJson()`: 上記全フィールドに加え、既存 UI / `stack_list` クライアント後方互換のため `'taskId': cardId` および `'legacyState': state.toStackedTaskState().wireValue` も併記する。

---

## 2. `BoardCardStore`（モード B/C `card.md` ＆ モード A `.json` 原子的永続化）

D-903: `BoardCardStore`（モード B/C `card.md` 原子的保存 ＆ モード A `.json` VCS 非汚染保存・破損隔離）（[REQ-01]）

`packages/agent_drivers/lib/src/board/board_card_markdown_codec.dart` および `board_card_store.dart` を新設し、運用モードに応じたディスク永続化を担う。

### 2.1 モード別の保存先と VCS 境界

| 運用モード | 保存先ファイルパス | VCS 追跡と非汚染保証 |
| :--- | :--- | :--- |
| **モード B / C**（`agentHomeDir != null`） | `<agentHomeDir>/board/cards/<cardId>/card.md`<br>（成果物ディレクトリ: `<agentHomeDir>/board/cards/<cardId>/artifacts/`） | Bot ホームの `jj` 追跡対象となる。`targetWorkspaceDir` が外部 `.jj` リポジトリであっても、カード定義は常に `agentHomeDir` 側に保存されるため、外部開発リポジトリのコミットツリーは一切汚染しない。 |
| **モード A**（`agentHomeDir == null`） | `<targetWorkspaceDir>/.agent_os/kanban/cards/<cardId>.json` | `JjWorkspaceOps.ensureAgentOsGitignoreSync(targetWorkspaceDir)` により `.agent_os/.gitignore`（`*`）が自動配置されるため、対象開発リポジトリの本線（`.agent_os` 外）および Git/Jujutsu 追跡ツリーを 1 ファイルも汚さない。 |

### 2.2 `card.md` の YAML Frontmatter ＋ Markdown 構造と往復可逆シリアライズ

`BoardCardMarkdownCodec` は `package:yaml`（読取）と決定論的 YAML エミッタ（書込）を用いて以下の構造で可逆変換する：

```markdown
---
schemaVersion: 1
cardId: card_01
title: IsolateWorkerHost shared lock wiring
state: review
parentTaskId: null
targetWorkspaceDir: E:/repo/target
workspaceName: ws-card-card_01
workspaceRoot: E:/repo/target/.agent_os/ws/card_card_01
baseChangeId: kpqxywon1234
workingChangeId: mzrtsuvp5678
commitId: a1b2c3d4e5f6
lastSyncedOpId: 998877665544
hasConflicts: false
conflictedFiles: []
assigneePersonaId: implementer
reviewerPersonaId: reviewer
implementedByPersonaIds:
  - implementer
assignedModel: null
reworkCount: 0
maxReworks: 3
replanCount: 0
maxReplans: 2
budget:
  maxTotalTokens: 200000
  maxUncachedPromptTokens: 80000
  maxCostMicroUsd: 500000
  consumedTotalTokens: 48200
  consumedUncachedPromptTokens: 14100
  consumedCostMicroUsd: 92000
pendingInput: null
diagnosticReason: null
createdAtUtc: "2026-11-29T12:00:00.000Z"
updatedAtUtc: "2026-11-29T12:15:00.000Z"
---
## Description

<!-- fm-section:description -->
<description 全文（複数行・Markdown 見出しを含む場合も境界マーカーで完全可逆復元）>
<!-- /fm-section:description -->

## Acceptance Criteria

<!-- fm-section:acceptance_criteria -->
<acceptanceCriteria 全文>
<!-- /fm-section:acceptance_criteria -->

## Discussion Timeline

<!-- fm-section:discussion_log -->
- `[2026-11-29T12:00:00.000Z]` **[bot:default | created -> ready]** Dispatched to implementer
<!-- /fm-section:discussion_log -->
```

- 人間がエディタで `<!-- fm-section:... -->` コメントを消して通常の `## Description` / `## Acceptance Criteria` / `## Discussion Timeline` 見出しのみにした場合でも、見出し単位のフォールバックパーサで本文を読み取れる設計とする。
- 保存時は全テキストフィールド（`title`, `description`, `acceptanceCriteria`, `discussionLog[].message`, `pendingInput`）に `SecretRedactor` を適用し、API キー等の平文混入を防ぐ。

### 2.3 原子的書込と破損ファイルの非クラッシュ隔離

1. **原子的書込（Atomic Write）**:
   - 保存前に `StackedTaskRegistry.validTaskIdPattern` を必ず再検証し、不正 `cardId` は `EINVAL: INVALID_CARD_ID` で即時拒否する（ディレクトリ外への書込を構造的に防止）。
   - 親ディレクトリ（モード B/C では `board/cards/<cardId>/artifacts/` も同時作成）を用意した上で、同一ディレクトリ内の `<file>.tmp.<pid>.<seq>` に UTF-8 書込・`flush()` し、`File.rename`（Windows 上で既存ファイルと競合した際のリトライフォールバック付き）で置換する。
2. **破損ファイルの非クラッシュ隔離（`loadAll()`）**:
   - ディスク上の `board/cards/*/card.md`（または `.agent_os/kanban/cards/*.json`）を走査中、不正 UTF-8・壊れた YAML Frontmatter・必須フィールド欠損・JSON 構文エラーに遭遇した場合、**例外でデーモン起動を止めない**。
   - ディレクトリ名（またはファイル名ステム）が有効な `cardId` であれば、`state: BoardCardState.failed`, `diagnosticReason: 'CORRUPTED_CARD_FILE: <要約>'`, `title: '[Corrupted Card] <cardId>'` を持つ隔離 `BoardCard` レコードとしてメモリ上に生成（元の破損ファイルは人間調査用に `.corrupt` 退避または上書き抑止）し、`stderr.writeln` に警告を出力して他カードの復元を継続する。

---

## 3. `VfsNamespace` / `VfsAclPolicyBuilder` による `card.md` 直接改ざん・ジャンクション迂回防止

D-904: `VfsNamespace` / `VfsAclPolicyBuilder` による `/workspace/board` 書込保護と `artifacts/` 例外許可（改ざん・ジャンクション迂回防止）（[REQ-01], [REQ-02]）

Task Phase の Bot が `sys_write_file` / `sys_edit_block` / `sys_exec` を用いて `<agentHomeDir>/board/cards/<cardId>/card.md` を直接書き換え、`implementedByPersonaIds` を消去したり `state: done` や `budget` を偽装したりする職務分掌バイパスを Ring 0 VFS 境界で機械的に遮断する。

### 3.1 `VfsNamespace` への `readOnlyExceptionSubpaths`（単一セグメント `*` 対応）導入

`packages/agent_kernel/lib/src/vfs_namespace.dart` の `VfsNamespace` を以下のように拡張する：

1. **新フィールド**: `final List<String> readOnlyExceptionSubpaths;`（既定 `const <String>[]`）。
   - パターン内の単一パスセグメント `' * '`（例: `'/workspace/board/cards/*/artifacts'`）を許容するよう `_normalizeSubpathPatternOrThrow` を設ける（`..`・NUL・ドライブレター・保護ディレクトリ `.jj`/`.git`/`.agent_os`/`.env*` は引き続き拒否）。
2. **セグメントパターン照合関数 `_matchesSubpathPattern(String virtualPath, String pattern)`**:
   - `virtualPath` と `pattern` を `'/'` で分割（Windows では小文字比較）。
   - `pattern` の各セグメント `pSeg` について、`pSeg == '*'` なら任意の単一非空セグメント（`.` / `..` 除く）にマッチし、それ以外は文字列一致とする。`virtualPath` のセグメント長 `>= pattern` のセグメント長で先頭全セグメントが一致すれば「パターン配下（自身または子孫）」と判定する。
   - 例: パターン `'/workspace/board/cards/*/artifacts'` に対し：
     - `'/workspace/board/cards/card_01/artifacts'` → **一致（書込可）**
     - `'/workspace/board/cards/card_01/artifacts/report.md'` → **一致（書込可）**
     - `'/workspace/board/cards/card_01/card.md'` → **不一致（Read-Only のまま → `EACCES: READ_ONLY_SUBPATH`）**
     - `'/workspace/board/cards/evil/card.md'` → **不一致（偽造カード作成も `EACCES: READ_ONLY_SUBPATH`）**
     - `'/workspace/board/proposals/shared_skill_x.json'` → **不一致（提案偽装も `EACCES: READ_ONLY_SUBPATH`）**
     - `'/workspace/board'` または `'/workspace/board/cards'` 自体への削除／書込 → **不一致（`EACCES: READ_ONLY_SUBPATH`）**
3. **評価順序とシンボリックリンク・NTFS ジャンクション実体検査**:
   - `resolveVirtualPath` の Stage 4（`readOnlySubpaths` 検査）において：
     ```dart
     final isReadOnlySubpath = readOnlySubpaths.isNotEmpty &&
         _isPathWithinSubpaths(virtualPath, readOnlySubpaths) &&
         !_isPathWithinPatterns(virtualPath, readOnlyExceptionSubpaths);
     ```
   - さらに `_verifyRealPathBoundary`（L1022 付近）でも、シンボリックリンクおよび **Windows NTFS ディレクトリジャンクション（`cmd /c mklink /J`）** を解決した後の実体パス `effectiveResolvedVirtual` に対して全く同じ `readOnlySubpaths && !readOnlyExceptionSubpaths` 判定を実行する。
   - これにより、たとえ Bot が `/workspace/board/cards/card_01/artifacts/junc` という書込許可パス配下にジャンクションを作って親の `board/cards/card_01` を指させ、`/workspace/board/cards/card_01/artifacts/junc/card.md` 経由で書き込もうとしても、解決後の `effectiveResolvedVirtual` が `/workspace/board/cards/card_01/card.md` となるため **`EACCES: READ_ONLY_SUBPATH` で 100% 拒否される**（`TA-P4-06`）。
4. **`deriveForChild` における単調減衰保証**:
   - 子プロセス派生時は親の `readOnlyExceptionSubpaths` をそのまま継承（または部分集合へ縮小のみ可）し、子が新たな書込例外を追加することは禁止する。`withSkillsMount` / `withWorkspaceHostRoot` でも `readOnlyExceptionSubpaths` を保持する。
5. **`SysExecClassifier.validateCommandAcl` 連携**:
   - `SysExecClassifier` は既に `ns.resolveVirtualPath(..., forWrite: true)` を呼び出して出力先・インプレース変更対象を検査しているため、`VfsNamespace` 側の更新だけで `sys_exec` の `-o board/cards/card_01/card.md` 等も自動的に `EACCES: READ_ONLY_SUBPATH` で拒否される。

### 3.2 `VfsAclPolicyBuilder`（`packages/agent_runtime/lib/src/kernel_bootstrap.dart`）の更新

`VfsAclPolicy` に `final List<String> readOnlyExceptionSubpaths;` を追加し、`VfsAclPolicyBuilder` を以下のように更新する：
- `botHomeTaskReadOnlySubpaths` に **`'/workspace/board'`** を追加する（これにより `board/cards/*/card.md` も `board/proposals/*` も一括で一般書込から保護される）。
- Task Phase かつ `roots.isTargetDerivedFromAgentHome == true` のとき、`readOnlyExceptionSubpaths: const <String>['/workspace/board/cards/*/artifacts']` を設定する。

---

## 4. デーモン共有永続ボード管理・外部 `.jj` 配線・終了時ワークスペース保持・再起動突合

D-905: デーモン共有ボード管理（`BoardCoordinator` / `StackedTaskManager`）・外部 `.jj` 配線・終了時ワークスペース保持・再起動非破壊突合（[REQ-01], [REQ-08]）

### 4.1 セッション横断のボード共有と `dispose()` / アイドル退避時のワークスペース保持

1. **セッション分断の解消と `StackedTaskManager` 双方向同期**:
   - `packages/agent_runtime/lib/src/board_coordinator.dart` にデーモン単位の `BoardCoordinatorRegistry`（キー: モード B/C は正規化 `agentHomeDir`、モード A は正規化 `targetWorkspaceDir`）を設ける。
   - 同一 Bot ホーム（または同一モード A リポジトリ）に属する全セッション（代表 Bot・`implementer`・`reviewer`・ACP 直接 RPC）は単一の `BoardCoordinator`・`BoardCardStore`・`StackedTaskManager`（および `StackedTaskRegistry`）を共有する（`AcpServer._customizeBootstrapConfig` から全セッションの `KernelBootstrapConfig.stackedTaskManager` に共有インスタンスを注入する）。
   - **レガシー `stack_*` / `session/prompt(taskId)` / `tx_squash` との双方向永続同期**:
     - `board_create` / `restoreAndReconcile` で生成・復元された各 `BoardCard` は対応する `StackedTaskNode`（`taskId: card.cardId`, `workspaceName: card.workspaceName`, `workspaceRoot: card.workspaceRoot`, `state: card.state.toStackedTaskState()`）として共有 `StackedTaskRegistry` にも登録されるため、既存の `jj_diff(taskId)`・`stack_list`・`stack_edit`・`signal`・`session/prompt`（`fm_agent_os/taskId`）からそのまま `TASK_NOT_FOUND` なく解決できる。
     - 逆に既存の `stack_create` / `stack_update`（モデル変更等） / `stack_edit` / `_onSessionPrompt(boundTask)` 完了時の状態更新（`review` / `conflict` / `failed` 反映） / `tx_squash`（`done` 反映）が実行された際も、`BoardCoordinator.syncFromTaskNode(taskId)` フックを通じて対応する `BoardCard` を即座に生成・更新し `BoardCardStore.save`（モード A `.json` / モード B・C `card.md`）へ原子的永続化する。これによりモード A で既存 `POST /api/cards` → `POST /api/cards/run` を使った場合も再起動時に `review` / `done` 状態と変更差分が 100% 保持される。
2. **終了時・アイドル退避時の `jj workspace` 保持**:
   - `StackedTaskManager` に `final bool persistWorkspacesOnDispose;`（`BoardCoordinator` 配下および永続カンバン有効時は `true`、単発テスト用インメモリ構成のみ `false` 選択可）を追加する。
   - `StackedTaskManager.dispose()` において `persistWorkspacesOnDispose == true` の場合、**`jjDriver.removeTaskWorkspace` を一切呼ばない**。
   - 同様に `ActorSessionManager.sweepIdleSessions()`（30 分アイドル退避）や `AcpServer.dispose()` / `KanbanServer.shutdown()` が走っても、未完了カードの `ws-card-<cardId>`（`.agent_os/ws/card_<cardId>`）はディスクと `jj workspace list` 上に無傷で保持される。
3. **ワークスペース削除回収が許される唯一の条件と親子保護**:
   - 隔離ワークスペース `ws-card-<cardId>` を `removeTaskWorkspace` で削除してよいのは、① カードが `done` 統合後に明示アーカイブ（`archiveCard` / `tx_squash` 回収）された時、または ② `deleteCard(cardId)` が呼ばれた時のみである。
   - **子孫保持中の親削除拒否**: `StackedTaskRegistry.childrenOf(cardId)` に未削除の子カードが 1 件でも残っている状態で親カードの削除・ワークスペース破棄が要求された場合は、**`ECONFLICT: TASK_HAS_DESCENDANTS`** で拒否し、子孫のベースチェンジ破損を防ぐ。葉カード（子孫 0 件）の削除時のみワークスペースとカードファイルを回収する。

### 4.2 Bot ホーム内作業 vs 外部 `.jj` リポジトリ作業の `JjDriver` 配線とメイン `@` 前進防止

| 項目 | ① `targetWorkspaceDir` が Bot ホーム自身（または省略時） | ② `targetWorkspaceDir` が外部 `.jj` リポジトリ | ③ モード A（`agentHomeDir == null`） |
| :--- | :--- | :--- | :--- |
| **対象リポジトリ検証** | `JjRepositoryIdentity.resolve(agentHomeDir)` | `JjRepositoryIdentity.resolve(targetWorkspaceDir)`（非 `.jj` や未存在は `EINVAL: NOT_A_JJ_REPO` で拒否） | `JjRepositoryIdentity.resolve(cwd)` |
| **使用する `JjDriver`** | `JjDriver.forWorkspace(agentHomeDir, lockRegistry: repoLockRegistry)` | `JjDriver.forWorkspace(targetWorkspaceDir, lockRegistry: repoLockRegistry)` | `JjDriver.forWorkspace(cwd, lockRegistry: repoLockRegistry)` |
| **隔離ワークスペース配置** | `<agentHomeDir>/.agent_os/ws/card_<safeId>`（名: `ws-card-<safeId>`） | `<targetWorkspaceDir>/.agent_os/ws/card_<safeId>`（名: `ws-card-<safeId>`） | `<cwd>/.agent_os/ws/card_<safeId>`（`stack_create` 経由時は `ws-task-<id>` も互換受理） |
| **Stacked 親カード制約** | `parentTaskId` 指定時は親カードの `targetWorkspaceDir` と同一 `.jj/repo` 実体であることを検証（異なるリポジトリ間の親子指定は `EINVAL: CROSS_REPO_STACK_NOT_ALLOWED`） | 同左 | 同一リポジトリ内 `parentTaskId` |

- **`allocateCardWorkspace` とメイン `@` 空前進の防止（`PT-02` Q3 反映）**:
  - `JjDriver` に `allocateCardWorkspace({required String cardId, required String baseChangeId, required String description})`（内部で既存の `JjWorkspaceOps.cardWorkspaceName` / `cardWorkspaceRoot` を使用し、親ディレクトリ `.agent_os/ws` を事前 `createSync(recursive: true)`）を追加する。
  - カード作成時に `parentTaskId` があれば `baseChangeId = parentCard.workingChangeId` とする。`parentTaskId == null` かつ `baseChangeId` 省略時は、対象リポジトリの `jj log -r @ --no-graph --ignore-working-copy` から現在の `@`（`@` が空コミットかつ親 `@-` が `root()` でない場合は `@-`、それ以外は `@`）の `change_id` を非破壊取得して **必ず非 `null` の `baseChangeId` を明示渡しする**。これにより `_ensureActiveTransactionLocked()` によるメイン `@` 上の不要な `jj new` 前進を完全に防ぐ。
- **AOT 単体環境（`dart` 不在 `PATH`）での `dart pub get --offline` 安全フォールバック**:
  - 新規ワークスペース直下に `pubspec.yaml` が存在する際のオフライン依存解決において、SDK 除外 AOT 環境などで `'dart'` 実行ファイルが見つからない `ProcessException` が発生した場合は、カードを失敗破棄せず `stderr.writeln('[board] Skipped dart pub get --offline (dart executable not in PATH).')` の警告に留めてワークスペース作成を成功継続させる（`dart` が存在し非ゼロ終了した場合のみ従来通りエラーまたは警告詳細を記録する）。
- **親カード編集時の Stacked 子孫トポロジカル `update-stale` カスケード維持**:
  - 親カード `P` のワークスペース上で変更が発生（編集完了・レビュー到達・`stack_edit`・`board_sync`）した際、`StackedTaskRegistry.descendantsInTopologicalOrder(P.cardId)` の BFS 順（子 → 孫）で各子孫カード `C` を親の最新 `workingChangeId` 上へ `jj rebase -s <C.workingChangeId> -d <parent.workingChangeId>` ＋ `jj workspace update-stale`（対象ワークスペース上）し、`inspectConflictsNonDestructive` で競合が発生した子孫のみ `state = BoardCardState.conflict` へ更新して永続化する。

### 4.3 デーモン再起動時の非破壊突合（`restoreAndReconcile()`）アルゴリズム

デーモン（または `BoardCoordinator`）の初回ロード時、以下の 5 ステップを決定論的に実行する：

1. **ディスク読込**: `BoardCardStore.loadAll()` で全 `BoardCard`（破損隔離レコード含む）を取得する。
2. **`in_progress`（`running`）カードの安全降格**:
   - 前回終了・クラッシュ時点で `card.state == BoardCardState.inProgress` だったカードは、インメモリ実行プロセスが既に失われているため自動的に **`card.state = BoardCardState.paused`** へ遷移させ、`discussionLog` に `system: Demoted in_progress -> paused on daemon restart` を追記して即座に `BoardCardStore.save(card)` する。
   - `needs_input`（`pendingInput` 保持）、`blocked`、`review`、`conflict`、`done`、`backlog`、`ready`、`paused`、`failed` の各状態はそのまま維持する。
3. **親→子トポロジカル順での DAG 登録**:
   - `parentTaskId == null` のルートカードから順に BFS トポロジカルソートを行い、`StackedTaskRegistry.register` へ登録する。親カードが存在しない孤立カードや循環が検出されたカードはデーモンを止めず `state = BoardCardState.blocked`, `diagnosticReason = 'BROKEN_PARENT_LINK'` として隔離する。
4. **`targetWorkspaceDir` ごとの `jj workspace list` ＆ 非破壊競合突合**:
   - `state != done && state != failed` のカードを正規化 `targetWorkspaceDir` ごとにグループ化し、各リポジトリの `JjDriver.listWorkspaces()` を 1 回ずつ呼んで `workspaceName -> WorkspaceInfo(changeId, commitId, empty)` 辞書を得る。
   - **ケース A（`jj workspace list` に存在 かつ `Directory(card.workspaceRoot).existsSync() == true`）**:
     - `card.workingChangeId = wsInfo.changeId`, `card.commitId = wsInfo.commitId` に同期する。
     - `jjDriver.inspectConflictsNonDestructive(rev: card.workingChangeId, repositoryPath: card.workspaceRoot)` を呼び（`inspectTaskNodeMetadata` のような `todo` への勝手な状態書き換えは行わない！）、`card.hasConflicts` と `card.conflictedFiles` を更新する。`hasConflicts == true` かつ `card.state != conflict` なら `card.state = BoardCardState.conflict` とする。
   - **ケース B（`workspaceRoot` ディレクトリが外部で手動削除されているが、リポジトリ内に `card.workingChangeId` コミットが生存している場合）**:
     - `jj workspace forget <workspaceName>`（残存登録があれば整理）の後、`jj workspace add --no-colocate --name <workspaceName> -r <workingChangeId> <workspaceRoot>` で自動再アタッチを試み、成功すればそのまま復旧、失敗すればケース C へ移る。
   - **ケース C（対象リポジトリ自体やチェンジが消失している場合）**:
     - デーモンをクラッシュさせず、`card.state = BoardCardState.blocked`, `card.diagnosticReason = 'WORKSPACE_MISSING_ON_RESTORE'` として永続化する。
5. **同期結果の保存**: 変更があったカードを `BoardCardStore.save` で永続化し、メモリ台帳を確定させる。

---

## 5. 職務分掌ガード（Segregation of Duties）と差し戻し上限エスカレーション

D-906: 職務分掌ガード（`implementedByPersonaIds` カーネル自動記録・自己承認 `SEGREGATION_OF_DUTIES_VIOLATION`・差し戻し/再計画上限エスカレーション）（[REQ-02]）

### 5.1 実装関与ペルソナ（`implementedByPersonaIds`）のカーネル自動記録フック

プロンプトでの自己申告やツール引数に一切頼らず、以下の **全 5 経路** でカード用ワークスペースに変更を加えた Bot セッションの `personaId` をカーネル／ランタイムが自動捕捉し、`card.implementedByPersonaIds` へ追記して即座に `BoardCardStore.save(card)` する：

1. **`CardImplementationTrackerHook`（`SyscallHook.afterSyscall`：カードバインドセッションに強制装着）**:
   - `sys_write_file` / `sys_edit_block`: `result.ok == true` かつ書込先仮想パスが `/workspace/board/cards/*/artifacts/` 以外のワークスペースファイルである場合、当セッションの `personaId` を `recordImplementer(personaId)` する。
   - `sys_exec`: 実行前にワークスペースの `(workingChangeId, commitId)`（または `jj status` スナップショット後の `commitId`）を控え、実行後に `commitId` が変化した（＝コマンドがワークスペース上のファイルを生成・変更・削除した）場合、当セッションの `personaId` を `recordImplementer(personaId)` する（単なる `dart test` 等の読取専用コマンドでは記録しないため、レビュアーがテスト実行してもレビュアー資格を失わない！）。
   - `sys_proc_control(action: "integrate_worker")`（または Ring 3 `WorkspaceWorker` の変更統合時）: `result.ok == true` のとき、統合を実行した親カードセッションの `personaId` を `recordImplementer(personaId)` する。
2. **ホスト／ACP 編集操作経路**:
   - `stack_edit` / カードファイル編集を Bot セッション文脈から呼び出した場合も該当 `personaId` を記録する（人間が UI から編集した場合は `'human'` であり Bot の `personaId` には含めない）。
3. **改ざん不能性**:
   - `[D-904]` により Bot は `card.md` を直接編集できず、また `sys_board_transition` や `sys_dispatch_card` の引数にも `implementedByPersonaIds` を上書き・クリアするパラメータを設けないため、一度記録された実装関与履歴を Bot が消去する手段は存在しない。

### 5.2 `BoardStateMachine` の状態遷移ルールと自己承認ブロック・上限エスカレーション

Ring 0 `packages/agent_kernel/lib/src/board_card.dart` 内の純粋関数クラス `BoardStateMachine.evaluateTransition` で全遷移（`sys_board_transition` と ACP `board_transition` 共通）を一元判定する。

```mermaid
stateDiagram-v2
    [*] --> backlog
    [*] --> ready
    backlog --> ready
    ready --> in_progress : auto-dispatch / start
    in_progress --> review : endTurn (no conflict)
    in_progress --> needs_input : sys_request_input / EDQUOT / maxReplans
    in_progress --> blocked : sys_report_blocked
    in_progress --> conflict : merge conflict
    in_progress --> paused : daemon restart / user pause
    paused --> in_progress : resume / run
    paused --> ready : re-queue
    needs_input --> in_progress : board_answer_input (Resume)
    blocked --> ready : unblocked
    blocked --> needs_input : replanCount >= maxReplans
    conflict --> in_progress : conflict resolved
    review --> done : Approve (SoD Guard & !hasConflicts)
    review --> in_progress : Rework (reworkCount + 1 < maxReworks)
    review --> needs_input : Rework Escalation (reworkCount + 1 >= maxReworks)
```

1. **未存在 `cardId` 検査**: カードが存在しなければ **`ENOENT: CARD_NOT_FOUND`**。
2. **`toState == BoardCardState.done` の厳格ガード**:
   - **前提状態検査（状態短絡の禁止）**:
     - `actorType == BoardActorType.bot` の場合、遷移元 `card.state` は **`BoardCardState.review` でなければならない**（`backlog`, `ready`, `in_progress`, `needs_input`, `blocked`, `paused`, `failed`, `conflict` からの Bot 直接 `done` 短絡はすべて **`ECONFLICT: INVALID_BOARD_TRANSITION`** で拒否する）。
     - `actorType == BoardActorType.human` の場合も、`backlog`（未着手）や `conflict` / `failed` からの誤完了を防ぐため、`review`（または人間による明示完了確認時の `in_progress` / `paused` / `needs_input`）からのみ許可し、それ以外は `ECONFLICT: INVALID_BOARD_TRANSITION` で拒否する。
   - **未解消コンフリクト検査**:
     - `card.hasConflicts == true`（または直前の非破壊競合検査で `conflictedFiles.isNotEmpty`）の場合、`actorType` を問わず **`ECONFLICT: CARD_HAS_CONFLICTS`** を返して `done` 遷移を拒否する。
   - **職務分掌（Segregation of Duties）検査（最重要）**:
     - `actorType == BoardActorType.bot` のとき、呼び出し元セッションの `actorPersonaId`（大文字小文字正規化比較）が **`card.implementedByPersonaIds` に含まれている場合**（ルート代表ペルソナ `'default'` 自身がファイルを編集して `implementedByPersonaIds` に記録された場合を含む！）：
       - **`EPERM: SEGREGATION_OF_DUTIES_VIOLATION`**（`recoverable: false`）を返して遷移を機械的にブロックする。
       - カード状態は `review` のまま保持し、ディスク書込も `done` 副作用（スキル成功カウント加算・内省投入）も一切実行しない。
     - **許可される主体**:
       1. `actorType == BoardActorType.human`（Web UI の「Approve -> Done」ボタンや人間 CLI 操作）
       2. `card.implementedByPersonaIds` に含まれない独立レビュアー Bot（例: `'reviewer'`）
       3. 自身が当該カードの実装編集に一切関与していないルート代表 Bot（`'default'`）
3. **`review -> in_progress`（差し戻し `rework`）のカウントと上限自動エスカレーション**:
   - **空コメント拒否**: 差し戻し時の `comment` が `null` または `comment.trim().isEmpty` の場合は **`EINVAL: EMPTY_REWORK_COMMENT`** で拒否する（理由なき差し戻し防止）。
   - **カウンタ加算と境界分岐**:
     - `nextReworkCount = card.reworkCount + 1` とする。
     - **`nextReworkCount < card.maxReworks`**（既定 `maxReworks = 3` のとき、1 回目 `nextReworkCount == 1` および 2 回目 `nextReworkCount == 2`）の場合：
       - `card.reworkCount = nextReworkCount`
       - `card.state = BoardCardState.inProgress`（`BoardEventBus` が差し戻しコメントを添えて担当ペルソナを再実行する）
     - **`nextReworkCount >= card.maxReworks`**（既定 `maxReworks = 3` のとき **3 回目の差し戻し到達時**、また **`maxReworks == 0` 指定時は初回差し戻し時**）の場合：
       - `card.reworkCount = nextReworkCount`
       - `in_progress` へは戻さず、自動的に **`card.state = BoardCardState.needsInput`** へ遷移させる！
       - `card.pendingInput` に `PendingInputPrompt(question: 'Rework limit reached ($nextReworkCount/${card.maxReworks}). Please advise how to proceed.', options: ['Continue with guidance', 'Reassign / Adjust scope', 'Pause card'], contextSummary: comment.trim(), sessionKey: '${card.assigneePersonaId ?? "default"}::card:${card.cardId}', escalationReason: 'MAX_REWORKS_EXCEEDED', requestedAtUtc: nowUtc)` を設定する。
4. **`replanCount` 上限エスカレーション**:
   - サブ Bot が `sys_report_blocked(blockerType: 'replan_required', ...)` を報告した際、`nextReplanCount = card.replanCount + 1` とする。
   - `nextReplanCount >= card.maxReplans`（既定 `maxReplans = 2` のとき **2 回目到達時**、`maxReplans == 0` 指定時は初回）に達した場合は `blocked` ではなく自動的に **`BoardCardState.needsInput`**（`escalationReason: 'MAX_REPLANS_EXCEEDED'`）へエスカレーションする。未満の場合は `BoardCardState.blocked` へ遷移する。

---

## 6. `uncachedPromptTokens` 計測と親子 `QuotaLedger` 保存則の維持

D-907: `uncachedPromptTokens` 計測・親子 `QuotaLedger` 保存則維持・`SessionSnapshotStore` 往復拡張（[REQ-03]）

プロンプトキャッシュヒット分を除いた実質新規入力負荷を Ring 0 から Ring 3 子ワーカー・永続スナップショットまで一貫追跡し、上限到達時に `EDQUOT: UNCACHED_TOKEN_QUOTA_EXCEEDED` で確実に停止させる。

### 6.1 `ProcessControlBlock` / `ResourceQuota` / `QuotaConsumption` / `QuotaLedger`（`packages/agent_kernel/lib/src/{pcb,quota}.dart`）の拡張

0. **`ProcessControlBlock`（`packages/agent_kernel/lib/src/pcb.dart`）のクオータ更新手段追加**:
   - 現行 `final ResourceQuota quota;` をプライベートフィールド `ResourceQuota _quota;` ＋ 公開ゲッター `ResourceQuota get quota => _quota;` に変更し、Run 開始前・終了時に実効クオータ上限を安全に差し替えるためのメソッド **`void updateQuota(ResourceQuota next) { _quota = next; }`** を追加する（コンストラクタ引数 `required ResourceQuota quota` は `_quota = quota` 初期化で既存全呼び出しと 100% 互換を維持する）。
1. **`ResourceQuota` の拡張**:
   - `final int? maxUncachedPromptTokens;`（`assert(maxUncachedPromptTokens == null || maxUncachedPromptTokens > 0)`）を追加する。
2. **`QuotaConsumption` の拡張**:
   - フィールド追加:
     - `int uncachedPromptTokensUsed = 0;`
     - `int donatedUncachedPromptTokensOut = 0;`
   - 残余計算メソッド追加:
     ```dart
     int? availableUncachedPromptTokens(ResourceQuota quota) {
       final maxUncached = quota.maxUncachedPromptTokens;
       if (maxUncached == null) {
         return null;
       }
       return maxUncached - uncachedPromptTokensUsed - donatedUncachedPromptTokensOut;
     }
     ```
   - `checkBeforeSyscall(ResourceQuota quota)` への検査追加（`TOKEN_QUOTA_EXCEEDED` 検査の直後に配置）：
     ```dart
     final committedUncached =
         uncachedPromptTokensUsed + donatedUncachedPromptTokensOut;
     if (quota.maxUncachedPromptTokens != null &&
         committedUncached >= quota.maxUncachedPromptTokens!) {
       return SyscallError(
         code: SyscallErrorCode.edquot,
         reason: 'UNCACHED_TOKEN_QUOTA_EXCEEDED',
         message:
             'Uncached prompt token quota exceeded ($committedUncached/${quota.maxUncachedPromptTokens}, used=$uncachedPromptTokensUsed, donatedOut=$donatedUncachedPromptTokensOut).',
         recoverable: false,
         details: <String, dynamic>{
           'uncachedPromptTokensUsed': uncachedPromptTokensUsed,
           'donatedUncachedPromptTokensOut': donatedUncachedPromptTokensOut,
           'committedUncachedPromptTokens': committedUncached,
           'maxUncachedPromptTokens': quota.maxUncachedPromptTokens,
         },
       );
     }
     ```
   - `recordUsage` シグネチャ互換拡張:
     ```dart
     void recordUsage({
       int tokens = 0,
       int uncachedPromptTokens = 0,
       int costMicroUsd = 0,
     }) {
       totalTokensUsed += tokens;
       uncachedPromptTokensUsed += uncachedPromptTokens < 0 ? 0 : uncachedPromptTokens;
       costMicroUsdUsed += costMicroUsd;
     }
     ```
   - `toJson()` / `restoreFromJson()`（`SessionSnapshotStore` JSONL 往復互換）:
     - `toJson()` に `'uncachedPromptTokensUsed': uncachedPromptTokensUsed` を出力する。
     - `restoreFromJson()` で `uncachedPromptTokensUsed = readNonNegativeInt('uncachedPromptTokensUsed');`（旧スナップショットでキー未存在時は `0` フォールバック）を復元し、`donatedUncachedPromptTokensOut = 0` にリセットする。
3. **`QuotaLedger` の親子予約・精算保存則**:
   - 実コードの `QuotaDonation`（および `QuotaSettlement`）に `final int donatedUncachedPromptTokens;`（`QuotaSettlement` には `consumedUncachedPromptTokens`, `returnedUncachedPromptTokens` も）を追加する。
   - `donateToChild`: 親の `quota.maxUncachedPromptTokens != null` のとき、`avail = parent.quotaUsage.availableUncachedPromptTokens(parent.quota)!` を検査し、`avail <= 0` なら `EDQUOT: UNCACHED_TOKEN_QUOTA_EXCEEDED` で子生成を拒否する。`donatedUncached = requestedTokens != null ? min(requestedTokens, avail) : avail` を `parent.quotaUsage.donatedUncachedPromptTokensOut` に加算し、子の `ResourceQuota.maxUncachedPromptTokens` に設定する。
   - `settleChildExit`: 子プロセス終了時に 1 回だけ `parent.quotaUsage.donatedUncachedPromptTokensOut -= donation.donatedUncachedPromptTokens` し、`parent.quotaUsage.uncachedPromptTokensUsed += child.quotaUsage.uncachedPromptTokensUsed` を加算する。これにより **`parentUsed_after == parentUsed_before + sum(childrenActualUsed)` の保存則が 1 トークンの誤差もなく成立する**。

### 6.2 `LlmRouter` と `IsolateWorkerHost` のフック箇所

1. **`buildLlmChatSyscallDefinition`（`packages/agent_drivers/lib/src/llm/llm_router.dart` の全計上箇所）**:
   - `LlmUsageTelemetry usage` から以下を算出する（**`cachedTokens > promptTokens` の異常プロバイダ応答時も負数減算にならないよう `0` 下限クランプ必須**）：
     ```dart
     final rawCached = usage.cachedTokens ?? 0;
     final safeCached = rawCached < 0 ? 0 : rawCached;
     final uncachedPrompt =
         usage.promptTokens > safeCached ? usage.promptTokens - safeCached : 0;
     pcb.quotaUsage.recordUsage(
       tokens: usage.totalTokens,
       uncachedPromptTokens: uncachedPrompt,
       costMicroUsd: usage.costMicroUsd ?? 0,
     );
     ```
2. **`IsolateWorkerHost`（`packages/agent_runtime/lib/src/isolate_worker_host.dart`）**:
   - `_checkPostUsageQuota(child.pcb)` および Supervisor リトライ時の親残り予算チェックに `maxUncachedPromptTokens` 検査を追加し、子ワーカーが推論直後に上限到達した際も後続ツールを実行せず即座に終了・精算させる。

---

## 7. 二階層実行予算アーキテクチャ（代表 Bot 調整予算・`CardBudget`・相談ミニバケット）

D-908: 二階層実行予算（代表 Bot 非減算・`CardBudget` 増分精算と `EDQUOT` 超過時 `needs_input` ワークスペース保持・相談ミニバケット分離）（[REQ-03]）

### 7.1 第 1 階層と第 2 階層の分離会計モデル（`TA-P4-04` 算術等式契約）

```mermaid
flowchart LR
    subgraph Tier2_Coord["代表 Bot セッション ('default', 'chat:main')"]
        RootQ["Root PCB QuotaConsumption\n(調整・対話ターンのみ計上)"]
    end

    subgraph Consult["sys_ask_persona 短命セッション"]
        MiniQ["相談ミニバケット独立 PCB\n(既定 maxSteps:6, maxTotalTokens:16384)\n※RootQ は減算ゼロ"]
    end

    subgraph Tier1_Card["カード実行セッション ('implementer', 'card:card_01')"]
        CardB["CardBudget (card.md 永続)\nmaxTotal / maxUncached / maxCost"]
        LeadQ["Card LeadAgent PCB\n(残り CardBudget を上限注入)"]
        Child1["Ring 3 Explorer PCB"]
        Child2["Ring 3 WorkspaceWorker PCB"]
        LeadQ <-->|"QuotaLedger\ndonate & settle"| Child1 & Child2
        LeadQ -->|"Run 終了時 delta 加算"| CardB
    end

    RootQ -.->|"sys_ask_persona\n(予算分離)"| Consult
    RootQ -.->|"sys_dispatch_card\n(非同期 EventBus 起票・RootQ 減算ゼロ)"| Tier1_Card
```

1. **代表 Bot（起票元）の非減算保証**:
   - 代表 Bot セッションが `sys_dispatch_card` を呼んだ際、代表 Bot の `QuotaConsumption` には当該 `sys_dispatch_card` の 1 syscall カウント（および代表 Bot 自身の LLM 推論ステップ分）のみが記録される。
   - カードの本作業（`card:<cardId>`）とレビュー（`card:<cardId>:review`）は `ActorSessionManager` 上の別セッション（別 `KernelBootstrap`・別 `PCB`）で走るため、代表 Bot の `totalTokensUsed` / `uncachedPromptTokensUsed` / `costMicroUsdUsed` へのカード実行分の加算は **厳密に `0`** となる。

2. **`BoardExecutionRunner` による `CardBudget` 上限注入・ポスト Run 超過検査・増分（`delta`）永続精算**:
   - **Run 開始前**:
     1. `card.budget` の残り予算（`remTotal = card.budget.remainingTotalTokens`, `remUncached = card.budget.remainingUncachedPromptTokens`, `remCost = card.budget.remainingCostMicroUsd`）を計算する。
     2. いずれかの残り予算が既に `<= 0` の場合、LLM を 1 ステップも呼ばずに即座に該当 `EDQUOT`（`UNCACHED_TOKEN_QUOTA_EXCEEDED` / `TOKEN_QUOTA_EXCEEDED` / `COST_QUOTA_EXCEEDED`）停止として `needs_input` へ遷移させる。
     3. セッションの元の `baseQuota = pcb.quota` および `beforeTotal = pcb.quotaUsage.totalTokensUsed`, `beforeUncached = pcb.quotaUsage.uncachedPromptTokensUsed`, `beforeCost = pcb.quotaUsage.costMicroUsdUsed` を記録し、**`pcb.updateQuota(...)`**（`[D-907]` §6.1(0)）により当 Run 中の実効クオータ上限を以下のように設定する（セッション累積値をリセットせずにそのまま厳密な天井として機能する）：
        - `effectiveMaxTotalTokens = remTotal != null ? beforeTotal + remTotal : baseQuota.maxTotalTokens`
        - `effectiveMaxUncachedPromptTokens = remUncached != null ? beforeUncached + remUncached : baseQuota.maxUncachedPromptTokens`
        - `effectiveMaxCostMicroUsd = remCost != null ? beforeCost + remCost : baseQuota.maxCostMicroUsd`
   - **Run 終了時（`try / finally` 必須）とポスト Run 予算超過検査**:
     1. Run 終了時点では `LeadAgent` が全 Ring 3 子ワーカーを終了・回収して `QuotaLedger.settleChildExit` が完了しているため、`pcb.quotaUsage` には「親自身の消費 ＋ 全子ワーカーの実消費合計」が既に反映されている。
     2. `deltaTotal = pcb.quotaUsage.totalTokensUsed - beforeTotal`, `deltaUncached = pcb.quotaUsage.uncachedPromptTokensUsed - beforeUncached`, `deltaCost = pcb.quotaUsage.costMicroUsdUsed - beforeCost` を算出し、`card.budget = card.budget.addUsage(...)` で更新する。
     3. **最終テキスト応答ステップ（`canonicalCalls.isEmpty`）での上限超過すり抜け防止（重要）**: `LeadAgent.runTurn` はステップ先頭および `toolCalls` 実行時の `SyscallGate` Stage 2 で `checkBeforeSyscall` を行うため、最終ステップがツール呼び出しを含まないテキスト応答のみだった場合は `AgentTurnResult.success`（`StopReason.endTurn`）で復帰し得る。そこで `BoardExecutionRunner` は、`pcb.updateQuota(baseQuota)` へ戻す直前に **更新後の `card.budget`（`maxUncachedPromptTokens != null && consumedUncachedPromptTokens >= maxUncachedPromptTokens`、`maxTotalTokens != null && consumedTotalTokens >= maxTotalTokens`、`maxCostMicroUsd != null && consumedCostMicroUsd >= maxCostMicroUsd`）および `pcb.quotaUsage.checkBeforeSyscall(pcb.quota)` をポスト Run 評価** する。いずれかが上限以上に到達していた場合は、`turnResult.stopReason == StopReason.endTurn` であっても **`review` へは絶対に進めず、該当 `EDQUOT`（`UNCACHED_TOKEN_QUOTA_EXCEEDED` 等）到達として扱う**。
     4. 更新後の `card` を `BoardCardStore.save(card)` で原子的保存し、`pcb.updateQuota(baseQuota)` を復元する。同時に当該セッションがサスペンド／退避される場合は `SessionSnapshotStore` にも更新後の `QuotaConsumption`（`uncachedPromptTokensUsed` 含む）が保存されるため、デーモン再起動後も `card.md` と `.agent_os/sessions/` の双方で累積消費が一貫保持される。

3. **予算上限到達（`EDQUOT`）時のワークスペース変更保持と `needs_input` 安全停止**:
   - カード Run（実装またはレビュー）が `SyscallErrorCode.edquot`（`UNCACHED_TOKEN_QUOTA_EXCEEDED`, `TOKEN_QUOTA_EXCEEDED`, `COST_QUOTA_EXCEEDED`, `WALL_TIME_QUOTA_EXCEEDED`, `SYSCALL_QUOTA_EXCEEDED` 等）で停止した際：
     - **カードワークスペース `ws-card-<cardId>` 上の既存ファイル編集は一切ロールバック・破棄しない**。
     - カード状態を `failed` ではなく **`BoardCardState.needsInput`** へ遷移させ、`card.pendingInput` に超過理由コード（例: `'UNCACHED_TOKEN_QUOTA_EXCEEDED'`）と現在の消費／上限値・選択肢（`['Increase budget and continue', 'Wrap up with current changes', 'Pause card']`）を記録して永続化する。
     - 人間が `board_answer_input`（任意で `updatedBudget` による上限引き上げ指定付き、`[D-912]`）を送れば、途中までの変更と会話文脈を保ったまま作業を継続できる。

### 7.2 `sys_ask_persona` 相談ミニバケットの分離仕様

- **既定ミニバケット定数**:
  - `consultMaxStepsPerTurn = 6`
  - `consultMaxSyscallsPerTurn = 24`
  - `consultMaxTotalTokens = 16384`
  - （オプションで `maxUncachedPromptTokens` 等も構成注入可能とするが、LLM ツール引数からは上限拡大不可とする）
- **巻き添えクラッシュ防止**:
  - `sys_ask_persona` 内部の短命 `LeadAgent` は独立した `ProcessControlBlock` と新規 `QuotaConsumption` を持つ。
  - 相談先ペルソナが `6` ステップまたは `16,384` トークン上限に到達した場合、短命相談セッションのみが停止し、`sys_ask_persona` は呼び出し元セッションへ構造化結果（`status: 'quota_reached'`, `partialAnswer`, `usage: {totalTokensUsed, uncachedPromptTokensUsed, stepsExecuted}` — または `recoverable: true` の `EDQUOT: CONSULT_BUDGET_EXCEEDED`）を返す。呼び出し元（代表 Bot 等）の `pcb.quotaUsage` は減算されず、そのまま自身のターンを継続完走できる。

---

## 8. `30_requirement.md` 受入条件の具体的確認手順（`REQ-01` 〜 `REQ-03`）

### 8.1 `REQ-01` の確認手順（`E1`, `E2`, `E3`）

1. **自動単体・統合テスト（`E1`）**:
   - `packages/agent_drivers/test/board_card_store_test.dart`:
     - モード B/C `card.md`（全 Frontmatter フィールド、`CardBudget`、`PendingInputPrompt`、複数見出しを含む本文、`discussionLog`、および `'todo'` / `'running'` エイリアス読込）とモード A `.agent_os/kanban/cards/<cardId>.json` の往復シリアライズ完全一致を検証する。
     - モード A リポジトリ上でカード作成・更新・復元を行った後、`jj status` / `jj diff`（`.agent_os` 外の本線ツリー）が空であり対象リポジトリを一切汚染していないことを検証する。
     - パストラバーサル `cardId`（`'../evil'`, `'a/b'`, 空文字, 49 文字超）が `EINVAL: INVALID_CARD_ID` で拒否されること、および壊れた YAML / JSON 混入時にデーモンがクラッシュせず当該カードのみ `failed` (`CORRUPTED_CARD_FILE`) 隔離され他カードが正常ロードされることを検証する。
   - `packages/agent_runtime/test/board_persistence_and_restore_test.dart`:
     - Bot ホーム内作業カードと外部 `.jj` リポジトリ（`targetWorkspaceDir`）作業カードを混在作成し、カード作成でメインリポジトリの `@` が空コミット前進していないこと、`StackedTaskManager.dispose()` および `ActorSessionManager.sweepIdleSessions()` 実行後も未完了カードの `ws-card-<cardId>` ディレクトリと `jj workspace list` エントリが保持されることを検証する。
     - 親カード編集時に Stacked 子・孫カードへトポロジカル順で `update-stale` / rebase カスケードが伝播すること、子カードが存在する親カードの削除が `ECONFLICT: TASK_HAS_DESCENDANTS` で拒否され、葉カード削除時のみワークスペースが回収されることを検証する。
     - `in_progress`, `needs_input`（`pendingInput` 付き）, `review`, `conflict` の各カードを保存した状態から新規 `BoardCoordinator` を起動（再起動模擬）し、`in_progress -> paused` 自動降格と他状態・親子関係・`workingChangeId`・`conflictedFiles`・`pendingInput` の完全復元、および外部でワークスペースディレクトリを削除したケースの再アタッチ／`WORKSPACE_MISSING_ON_RESTORE` 非クラッシュ隔離を検証する。
     - Task Phase セッションから `/workspace/board/cards/<cardId>/artifacts/out.txt` への `sys_write_file` が成功する一方、`/workspace/board/cards/<cardId>/card.md`・`/workspace/board/proposals/x.json` への直接書込および **`cmd /c mklink /J`（NTFS ディレクトリジャンクション）経由の書込** がすべて `EACCES: READ_ONLY_SUBPATH` で拒否され、`card.md` が 1 バイトも変化しないことを検証する（`TA-P4-06`）。
   - 実行コマンド: `mise exec -- dart test packages/agent_kernel/test packages/agent_drivers/test/board_card_store_test.dart packages/agent_runtime/test/board_persistence_and_restore_test.dart`
2. **ローカルサーバー／デーモン再起動実観測（`E2`、`TA-P4-02`）**:
   - 単一 E2 ハーネス内で `acp_kanban_app`（＋子 `agent_os_daemon`、`daemonPid1`）を起動し、複数状態（`in_progress` 相当、`needs_input`、`review`、親子 Stacked カード）を作成・ファイル編集した後、`POST /api/shutdown`（`exitCode == 0`）で完全終了させる。
   - 同一ディレクトリに対して新規プロセス（`daemonPid2 != daemonPid1`）を起動し、`GET /api/state` と `jj diff` で `in_progress -> paused` 降格および全カード・親子関係・差分・`pendingInput` が欠損なく復元されること（モード B/C とモード A の双方）を観測する。
3. **構造確認（`E3`）**:
   - `packages/agent_kernel/lib/src/board_card.dart` および `packages/agent_kernel/pubspec.yaml` に `package:yaml` や `dart:io` ファイル書込が含まれないことを `stage3_architecture_and_purity_test.dart`（`E3-1`）とソース照合で確認する。

### 8.2 `REQ-02` の確認手順（`E1`, `E2`, `E3`）

1. **自動テスト（`E1`）**:
   - `packages/agent_runtime/test/segregation_of_duties_test.dart`:
     - `sys_write_file`, `sys_edit_block`, ファイル変更を伴う `sys_exec`, `stack_edit`, および `integrate_worker` の各経路で作業セッションの `personaId` が自動的に `card.implementedByPersonaIds` へ記録・永続化されること（一方、読取専用の `sys_read_file` や無変更 `sys_exec` では記録されないこと）を検証する。
     - `implementedByPersonaIds` に含まれる `'implementer'`、および自ら実装編集を行ったルート代表 `'default'` が `sys_board_transition(toState: 'done')` または ACP `board_transition(actorType: 'bot')` を呼んだ際、**`EPERM: SEGREGATION_OF_DUTIES_VIOLATION`** で拒否され、拒否後の `card.md` が `state: review` のまま維持され、`SkillTelemetryUpdater` の `success_count` 加算が未発火であることを検証する。
     - 実装に関与していない独立 `'reviewer'`、非実装の `'default'`、および `'human'` からの `review -> done` が成功することを検証する。
     - 差し戻し境界テスト：`maxReworks = 3` で 1・2 回目の `review -> in_progress` は `in_progress` へ遷移し、**3 回目で自動的に `needs_input`（`MAX_REWORKS_EXCEEDED`）へ遷移**すること、**`maxReworks = 0` 指定時は初回差し戻しで即 `needs_input` へ遷移**すること、`replanCount >= maxReplans`（既定 `2`）で `needs_input` へ遷移することを検証する。
     - 異常系：未存在 `cardId`（`ENOENT: CARD_NOT_FOUND`）、`backlog` からの Bot 直接 `done` 短絡（`ECONFLICT: INVALID_BOARD_TRANSITION`）、`hasConflicts == true` のままでの `done` 要求（`ECONFLICT: CARD_HAS_CONFLICTS`）、空コメントでの差し戻し（`EINVAL: EMPTY_REWORK_COMMENT`）をすべて検証する。
   - 実行コマンド: `mise exec -- dart test packages/agent_runtime/test/segregation_of_duties_test.dart`
2. **実機観測（`E2`）**:
   - 統合 HTTP サーバー上でサブ Bot 実装 → 自己承認試行が `SEGREGATION_OF_DUTIES_VIOLATION` で拒否され `review` に留まること → 独立レビュアー／人間承認で `done` になること、および連続差し戻し 3 回目で `needs_input` レーンへ自動エスカレーションされることを実観測する。
3. **構造確認（`E3`）**:
   - `BoardStateMachine.evaluateTransition` と `CardImplementationTrackerHook` により、プロンプトではなく Ring 0 / Runtime 遷移ゲートで職務分掌が強制されていることをコード照合する。

### 8.3 `REQ-03` の確認手順（`E1`・決定論的トークン注入 `TA-P4-04`）

1. **自動テスト（`E1`）**:
   - `packages/agent_runtime/test/two_tier_quota_and_uncached_tokens_test.dart`:
     - モック／ローカルハーネス LLM ドライバから固定整数（例: 1 ステップあたり `promptTokens: 2000, completionTokens: 500, cachedTokens: 1200, costMicroUsd: 3000` → `totalTokens = 2500, uncachedPromptTokens = 800`）を返却させる。
     - **検証 ①（代表 Bot 非減算）**: 代表 Bot が 2 枚のカードを `sys_dispatch_card` で起票・完走させた後、代表 Bot セッションの `QuotaConsumption` にカード実行分が **`0` 加算** であり、各 `card.md` の `CardBudget.{consumedTotalTokens, consumedUncachedPromptTokens, consumedCostMicroUsd}` にのみ正確な算術合計が記録されていることを等式アサートする。
     - **検証 ②（カード内 Ring 3 子ワーカー `QuotaLedger` 保存則）**: カード実行中に `WorkspaceWorker` を `sys_spawn` させ、親＋子の実消費合計（`totalTokens`, `uncachedPromptTokens`, `costMicroUsd`）が `QuotaLedger.settleChildExit` を通じて `CardBudget` に 1 トークンの過不足なく合算され、残り予算上限が子にも強制されることを検証する。
     - **検証 ③（`sys_ask_persona` 相談ミニバケット分離）**: 相談先ペルソナが `maxSteps: 6` または `maxTotalTokens: 16384` に到達しても相談セッションのみ停止し、呼び出し元セッションのクオータは減算されずクラッシュなく次ステップを続行できることを検証する。
     - **検証 ④（境界値・`EDQUOT: UNCACHED_TOKEN_QUOTA_EXCEEDED`・再起動保持）**:
       - `cachedTokens: 3000 > promptTokens: 2000` の異常応答時に `uncachedPromptTokensUsed` が負数減算されず `0` クランプされること。
       - `maxTotalTokens: 0` / `maxUncachedPromptTokens: -10` 等の不正予算指定が `EINVAL: INVALID_CARD_BUDGET` で拒否されること。
       - `maxUncachedPromptTokens: 1500` のカードで 2 ステップ目（累積 `1600 >= 1500`）到達時に（2 ステップ目がツール呼び出しを含むケースと、`canonicalCalls.isEmpty` の最終テキスト応答のみのケースの双方で）`review` へすり抜けず **`EDQUOT: UNCACHED_TOKEN_QUOTA_EXCEEDED`** で安全停止し、Step 1 で書き込んだワークスペース内ファイルが無傷で保持されたままカードが `needs_input` へ永続遷移し、デーモン再起動後も `card.md` と `.agent_os/sessions/` スナップショットの `uncachedPromptTokensUsed` が一致保持されることを検証する。
   - 実行コマンド: `mise exec -- dart test packages/agent_kernel/test/quota_test.dart packages/agent_runtime/test/two_tier_quota_and_uncached_tokens_test.dart`
