# plan.md — カンバン再開時自動 rebase・自セッション `io_spill` 読取・テスト環境非依存化

- **進捗正本**: [90_status.md](90_status.md)
- **環境宣言**: [env_manifest.md](env_manifest.md)
- **プラン区分 / モード**: Light / normal（`worklog: disabled`）
- **基準リビジョン**: `yupkyvxyrmur` / commit `0639a05c256e`（`@` 空）

---

## 1. 目的・代表操作と成功結果

### 1.1 目的
日常運用・CI で顕在化している以下 3 点の運用・開発上の支障を解消する。
1. **カンバン再開・依存先統合後の既存ルートカード自動 rebase（REQ-01）**: 既に作業途中のルートカードが `needs_input` から再開または再実行される際、先行カード統合等で最新本流ベースが進んでいても古いベースのまま作業継続してしまう問題を解消する。
2. **自セッション限定 `io_spill` の安全な読み取り許可（REQ-02）**: `sys_exec` 等の長大出力が `/workspace/.agent_os/io_spill/<callerSafeSessionId>/<file>.txt` へスピルされた際、エージェント自身が `sys_read_lines` / `sys_grep` で中身を参照できない問題を、Ring 0 の `.agent_os` 全体保護を緩めずに解消する。
3. **環境依存モックテストの `envLoader` 隔離と全テスト横断点検（REQ-03）**: モック LLM ドライバを使用するユニットテストがホスト環境変数の API キー（`OPENAI_API_KEY` 等）へ暗黙依存し、API キー未設定環境で `MODEL_NOT_ALLOWED_BY_POLICY` 失敗する問題を解消し、全パッケージのテストを横断点検して同様に隔離する。

### 1.2 代表操作と現行／変更後の結果

| 対象 | 誰が・どの場面で何を行うか | 現行動作 | 変更後の成功結果 |
| --- | --- | --- | --- |
| **REQ-01** | カンバン運用中、既に作業済みの非空ルートカード（`parentTaskId == null`・`!workspaceArchived`）が `needs_input -> ready -> in_progress`（`executeImplementation`）または `needs_input -> in_progress`（`executeResumeAfterAnswer`、非 review 再開）で実行される。その間に他カード統合等で最新本流ベースがカードの `baseChangeId` より進んでいる。 | `executeImplementation` は未着手カード（`reworkCount == 0 && implementedByPersonaIds.isEmpty`）のみ `catchUpUnstartedRootCardToMainline` を実行し、既存作業済みカードは rebase されない。`executeResumeAfterAnswer` は本流 rebase を一切行わない。 | 非空の既存ルートカードでも最新本流ベースへ自動 rebase され、`baseChangeId` / `commitId` / `lastSyncedOpId` が更新される（`pubspec.*` 変更時はオフライン `dart pub get` 実行）。rebase で First-Class Conflict が発生した場合はロールバックも `needs_input` 停止も行わず、First-Class Conflict のままカードの `hasConflicts: true` / `conflictedFiles` を更新し、実装セッション（bot）を起動・再開してコンフリクト解消させる。 |
| **REQ-02** | Mode A または Mode C の実行中セッションで、Kernel I/O Cap により出力が `/workspace/.agent_os/io_spill/<callerSafeSessionId>/<file>.txt` へスピルされる。同一セッションのエージェントが `sys_read_lines` または `sys_grep` でそのスピルファイルを読み取り・検索する。 | Ring 0 の `VfsPathNormalizer.protectedSegments`（`.agent_os`）により一律拒否され、エージェントが自セッションのスピル内容を読めない（Ring 1 `agent_decision` のみ `OwnSessionIoSpillReader` 経由で読取可能）。 | 自セッションの `io_spill` ファイルに限り `sys_read_lines` / `sys_grep` で安全に読み取り・検索できる（Mode A・Mode C 両対応）。他セッションの `io_spill`、`.agent_os` 配下の他ファイル（`.env` / `sessions/` 等）、パストラバーサル（`..`/`.`/NUL）、シンボリックリンク、書き込み系（`sys_edit_block` / `sys_write_file`）はすべて引き続き拒否される。 |
| **REQ-03** | API キー環境変数（`OPENAI_API_KEY` 等）が空または未設定の環境で、モックドライバを用いるユニットテスト（`agent_conference` の該当 2 テストおよび全パッケージ横断点検で検出したテスト）を実行する。 | `envLoader` 未注入によりホスト環境変数を参照し、キー未設定環境で `MODEL_NOT_ALLOWED_BY_POLICY` でテストが失敗する。 | ダミー `LlmEnvLoader` が明示注入されており、実 API キー環境変数が空・未設定でもモックユニットテストがすべて pass する。 |

---

## 2. 範囲・対象外・維持条件

### 2.1 対象範囲（今回実装）
- **REQ-01**: `packages/agent_kanban` における `executeImplementation` および `executeResumeAfterAnswer`（非 review 再開）の自動本流 rebase と First-Class Conflict 状態のカード反映・実装セッション継続。
- **REQ-02**: コアパッケージ層（`agent_kernel` / `agent_drivers` / `agent_runtime` の必要箇所）における自セッション限定 `io_spill` の `sys_read_lines` / `sys_grep` 安全読取対応（Mode A・Mode C・各スピルバックエンド対応）。
- **REQ-03**: `packages/agent_conference/test/delphi_and_debate_protocols_test.dart`（L525–560 付近）・`packages/agent_conference/test/conference_convene_and_service_test.dart`（L1650 付近）の `LlmEnvLoader` 明示注入、および全パッケージ `packages/*/test/` の横断点検と環境依存モックテストの隔離。

### 2.2 対象外
- カンバンのレビュー再開セッション（`isReviewResume == true`、`:review` コンテキスト）に対する自動 rebase。
- 子カード（`parentTaskId != null`）およびアーカイブ済みカード（`workspaceArchived == true`）に対する本流 rebase（既存の stacked cascade / アーカイブ動作を維持）。
- `io_spill` に対する書き込み・編集・削除許可、または `sys_glob` 等による `.agent_os` 配下の一般探索許可。
- 実外部 LLM API へ疎通するライブ統合テストのモック化や、新規の品質数値目標・性能ベンチマークの追加（非機能の追加要求なし）。

### 2.3 維持条件・適用制約
- **14 パッケージ DAG 境界の厳守（`AGENTS.md`）**: コア 5 パッケージ（`agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`）および `agent_workbench` は、7 つの Ring 1 サービス（`agent_decision` 等）に依存してはならない。Ring 1 同士の相互依存も禁止。
- **Ring 0 `.agent_os` 全体保護の維持**: `VfsPathNormalizer.protectedSegments`（`.agent_os`, `.env*`, `.jj`, `.git` 等）の全体保護や、親ディレクトリ走査（`sys_glob` / `sys_grep`）での `.agent_os` 自動スキップは緩めない。
- **既存カンバン挙動の維持**: 未着手ルートカードの catch-up 動作、rebase 不要（既に最新本流）時の no-op、jj コマンド自体の失敗時の安全な失敗記録、およびコンフリクト解消後に `hasConflicts: false` となる通常フローを壊さない。
- **ツールチェーン・解析規律（`AGENTS.md`）**: コマンド実行は必ず `mise` 経由で行い、`mise run analyze`（Strict Analyzer）でエラー・警告ゼロを維持する。
- **検証範囲・上限**: 本プランのすべての要求は自動テストおよび静的解析（`E1`）で直接確認する。正常系に加え、REQ-01 のコンフリクト発生・非対象カード（review 再開 / 子カード / アーカイブ済み）、REQ-02 の異常・境界系（他セッション / `.env`・`sessions/` / パストラバーサル / シンボリックリンク / 書き込み拒否 / Mode C 隔離）、REQ-03 の API キー環境変数空状態でのテスト実行を確認範囲に含める。手動 GUI 操作や外部実 API 疎通は対象外。

---

## 3. 要求と受け入れ条件

| ID | 要求・根拠 | 受け入れ条件 | 確認方法 / 証跡区分 |
| --- | --- | --- | --- |
| **REQ-01** | `executeImplementation`（`needs_input -> ready -> in_progress` を含む）および `executeResumeAfterAnswer`（`needs_input -> in_progress`、非 review 再開）において、非空の既存ルートカード（`parentTaskId == null`・`!workspaceArchived`）の `baseChangeId` より最新本流ベースが進んでいる場合に自動で最新本流へ rebase できる。rebase で First-Class Conflict が発生した場合はロールバックや `needs_input` 停止をせず、First-Class Conflict のまま `hasConflicts: true` / `conflictedFiles` を更新して bot（実装セッション）にコンフリクト解消させる。根拠: 利用者合意要件①、現行 `BoardImplementationRunner` / `CardMainlineIntegrationService`。 | 1. `executeImplementation` および `executeResumeAfterAnswer`（非 review 再開）の両経路で、作業済み・非空の既存ルートカードの `baseChangeId` より本流が進んでいる場合、自動 rebase されて `baseChangeId`（および `commitId` / `lastSyncedOpId`）が最新本流ベースへ更新される（`pubspec.*` 変更時のオフライン `dart pub get` を含む）。<br>2. rebase でコンフリクトが発生した場合、ロールバックや `needs_input` への遷移を行わず、First-Class Conflict を保持したままカードの `hasConflicts: true` および `conflictedFiles` が更新され、実装セッション（bot）が起動・再開されてコンフリクト解消へ進める。<br>3. 既に最新本流ベースの場合は不要な rebase を行わず、また `:review` 再開・子カード（`parentTaskId != null`）・アーカイブ済みカード（`workspaceArchived == true`）では本流 rebase を実行しない。<br>4. 既存カンバンテストおよび新規追加テストが pass する。 | `mise exec -- dart test` で `packages/agent_kanban/test/` の新規・既存テスト（正常 rebase・コンフリクト時の継続・非対象カード）を実行し全件 pass を確認 / **E1** |
| **REQ-02** | 自セッションの `/workspace/.agent_os/io_spill/<callerSafeSessionId>/<file>.txt` にスピルされた長大出力を、同一セッションからの `sys_read_lines` / `sys_grep` で安全に読み取り・検索できる（Mode A・Mode C 両対応）。Ring 0 の `.agent_os` 全体保護、他セッション拒否、パストラバーサル・シンボリックリンク拒否、書き込み系拒否、および 14 パッケージ DAG 境界を厳守する。根拠: 利用者合意要件②、`AGENTS.md` パッケージ境界、現行 `VfsNamespace` / `FilePayloadSpillBackend` / `OwnSessionIoSpillReader`。 | 1. Mode A および Mode C（`agentHomeDir != targetWorkspaceDir`、スピル実体は `stateRootDir` 配下）の両方で、自セッションの `io_spill` ファイルに対し `sys_read_lines`（行範囲指定含む）および `sys_grep` が成功し、スピル内容を正しく取得・検索できる。<br>2. 他セッションの `io_spill`（`<dirSession> != callerSafeSessionId`）への `sys_read_lines` / `sys_grep` は拒否される。<br>3. `.agent_os` 配下の他ファイル（`.env`、`sessions/` 等）、パストラバーサル（`..` / `.` / NUL）、シンボリックリンク経由のアクセスはすべて拒否され、通常の親ディレクトリ走査（`sys_glob` / `sys_grep`）での `.agent_os` スキップが維持される。<br>4. `sys_edit_block` / `sys_write_file` による `io_spill` への書き込みは拒否される。<br>5. コア 5 パッケージおよび `agent_workbench` が `agent_decision` 等の Ring 1 パッケージに依存せず、`mise run analyze` がエラー・警告ゼロで通過する。 | `mise exec -- dart test` で `packages/agent_kernel/test/`・`packages/agent_drivers/test/`・`packages/agent_runtime/test/` の新規・既存テスト（Mode A/C 正常読取・各種拒否ケース）を実行し全件 pass、かつ `mise run analyze`（および `pubspec.yaml` 依存境界確認）を通過 / **E1** |
| **REQ-03** | `packages/agent_conference/test/delphi_and_debate_protocols_test.dart`（L525–560 付近）および `packages/agent_conference/test/conference_convene_and_service_test.dart`（L1650 付近）を含む、モックドライバ使用テストのホスト API キー環境変数への暗黙依存を、ダミー `LlmEnvLoader` の明示注入により解消する。全パッケージの `test/` を横断点検し、同様の環境依存テストがあれば併せて隔離する。根拠: 利用者合意要件③、現行 `agent_conference` テストコード。 | 1. 指摘された `agent_conference` の 2 テストにダミー `LlmEnvLoader` が明示注入され、ホスト環境変数に依存しない。<br>2. 全パッケージ `packages/*/test/` の横断点検結果（該当箇所の一覧と隔離対応の有無）が記録され、検出された環境依存モックテストがすべて隔離されている。<br>3. `OPENAI_API_KEY`・`ANTHROPIC_API_KEY`・`GEMINI_API_KEY` 等の API キー環境変数を空（未設定）にした実行環境で、対象テストおよび `mise run test`（回帰）と `mise run analyze` がすべて pass する。 | API キー環境変数を明示的に空にしたシェル環境で `mise exec -- dart test`（対象テスト）および `mise run check`（または `mise run test` + `mise run analyze`）を実行し全件 pass を確認、併せて横断点検結果を記録 / **E1** |

---

## 4. 設計・WP

### 4.1 設計詳細

#### D-001: 再開・依存先統合後の既存ルートカード自動 rebase（対応: REQ-01）

##### 1. 現行構造と変更点
- 現行の `BoardImplementationRunner.executeImplementation`（`packages/agent_kanban/lib/src/runner/board_implementation_runner.dart`）は、Step 1.5 で `card.parentTaskId == null && card.reworkCount == 0 && card.implementedByPersonaIds.isEmpty && !card.workspaceArchived` の未着手カードのみ `ledger.catchUpUnstartedRootCardToMainline` を呼んでいる。
- 現行の `BoardImplementationRunner.executeResumeAfterAnswer` は、非 review 再開であっても本流 rebase を一切行っていない。
- 現行の `CardMainlineIntegrationService.catchUpUnstartedRootCardToMainline`（`card_mainline_integration_service.dart`）は `reworkCount != 0 || implementedByPersonaIds.isNotEmpty` でスキップし、`JjMainlineCardIntegrator.rebaseUnstartedCardToLatestMainlineLocked`（`jj_mainline_card_integrator.dart`）は `!isEmpty || hasConflict` および `diffSummary.isNotEmpty` で `CARD_NOT_EMPTY` / `CARD_HAS_CONFLICT` としてスキップしている。
- 一方、既存テスト `packages/agent_kanban/test/jj_mainline_merge_ops_test.dart` は `rebaseUnstartedCardToLatestMainlineLocked` の未着手限定挙動（`skipReason == 'CARD_NOT_EMPTY'`）を直接検証しており、`packages/agent_acp/test/stage3_architecture_and_purity_test.dart` は `RebaseUnstartedCardResult` シンボル名を参照している。

##### 2. 変更後の構造・IF・振る舞い
1. **`RebaseUnstartedCardResult` の後方互換拡張（`packages/agent_kanban/lib/src/jj/jj_mainline_card_integrator.dart`）**:
   - 既存クラス名・既存フィールド（`rebased`, `baseChangeId`, `commitId`, `opId`, `pubspecChanged`, `skipReason`）を維持しつつ、オプショナルフィールドを追加する:
     - `final bool hasConflicts;`（既定値 `false`）
     - `final List<String> conflictedFiles;`（既定値 `const <String>[]`）
2. **`JjMainlineCardIntegrator.rebaseUnstartedCardToLatestMainlineLocked` の拡張**:
   - オプショナル引数 `bool allowNonEmpty = false` を追加する（既定値 `false` で既存呼び出し元・既存テストと 100% 互換）。
   - `allowNonEmpty == true` の場合:
     - `!isEmpty` および `diffSummary.trim().isNotEmpty` によるスキップを**行わない**（作業済み・非空カードでも rebase 対象とする）。
     - 既にワークスペース自体がコンフリクト状態（`hasConflict == true`）である場合は、多重コンフリクトを防ぐため従来通り `rebased: false, skipReason: 'CARD_HAS_CONFLICT'` でスキップする（既存の未解消コンフリクト解消を優先）。
     - `latestBase == 'root()' || latestBase == trimmedBase` の場合は従来通り no-op（`rebased: false`, `MAINLINE_AT_ROOT` / `ALREADY_ON_LATEST`）。
     - `cliRunner.rebaseSource(sourceRev: wcRevset, destinationRevs: <String>[toRev])` と `cliRunner.updateStale(repositoryPath: cardWorkspaceRoot)` を実行する。
     - **First-Class Conflict 検査（ロールバック禁止）**: `updateStale` 成功後に `cliRunner.readConflictedFiles(rev: wcRevset)` を実行し、`hasConflicts` / `conflictedFiles` / `commitId` を取得する。Jujutsu はコンフリクト発生時も exit 0 で First-Class Conflict を保持するため、**`op restore` によるロールバックは一切行わず**、`RebaseUnstartedCardResult(rebased: true, baseChangeId: latestBase, commitId: updatedCommitId, opId: ..., pubspecChanged: pubspecChanged, hasConflicts: conflictInfo.hasConflicts, conflictedFiles: conflictInfo.conflictedFiles)` を成功結果として返す。
     - `jj` コマンド自体の失敗（`rebaseSource` / `updateStale` / `readConflictedFiles` 等が `!ok`）は従来通り `SyscallResult.failure(...)` を返す。
3. **`CardMainlineIntegrationService` / `WorkspaceTaskLedger` の拡張**:
   - `CardMainlineIntegrationService.catchUpRootCardToMainline(String cardId, {bool allowNonEmpty = true, String dartExecutable = 'dart', Map<String, String>? pubGetEnvironment})` を新設し、`WorkspaceTaskLedger.catchUpRootCardToMainline` から委譲する。既存の `catchUpUnstartedRootCardToMainline` は後方互換のため維持し、内部実装を共有する（`allowNonEmpty: false` かつ `reworkCount == 0 && implementedByPersonaIds.isEmpty` ガード維持）。
   - `catchUpRootCardToMainline` の対象ガード:
     - `card.workspaceArchived || card.parentTaskId != null || card.workingChangeId.trim().isEmpty || card.workspaceRoot.trim().isEmpty || !Directory(p.join(card.workspaceRoot, '.jj')).existsSync()` なら no-op（`SyscallResult.success(card)`）。`reworkCount` と `implementedByPersonaIds` は制限しない。
   - rebase 成功時（`r.rebased == true`）のカード永続化:
     - `baseChangeId: r.baseChangeId`、`commitId: r.commitId.isNotEmpty ? r.commitId : card.commitId`、`lastSyncedOpId: r.opId.isNotEmpty ? r.opId : card.lastSyncedOpId`、`hasConflicts: r.hasConflicts`、`conflictedFiles: r.hasConflicts ? r.conflictedFiles : const <String>[]`、`updatedAtUtc: nowUtc` を保存する。
     - **状態遷移の維持**: `r.hasConflicts == true` でもカードを `conflict` や `needs_input` へ遷移させず、`in_progress` のまま維持する。
     - `BoardEventKind.cardUpdated` の `details` に `rebasedToMainlineBase`, `pubspecChanged`, `hasConflicts`, `conflictedFiles` を含める。
     - `r.pubspecChanged && _stateStore.resolvePubOffline` の場合、Level 1 ロック外で `JjWorkspaceOps.runDartPubGetOfflineSafe(...)` を実行する（`pubspec.*` 自体がコンフリクトしていても best-effort で安全に継続する）。
4. **`BoardImplementationRunner` の 2 経路統合（`board_implementation_runner.dart`）**:
   - **`executeImplementation`**: Step 1.5 の条件を `if (card.parentTaskId == null && !card.workspaceArchived)` に変更し、`ledger.catchUpRootCardToMainline(card.cardId)` を呼ぶ。`!catchUpRes.ok` なら `ledger.recordRunFailure(...)` して return。成功時は `card = catchUpRes.value!` で更新して実装セッション起動へ進む。
   - **`executeResumeAfterAnswer`**: `!isReviewResume && card.parentTaskId == null && !card.workspaceArchived` の場合、`onEmitEvent(cardRunStarted)` の前に `ledger.catchUpRootCardToMainline(card.cardId)` を呼ぶ。`!catchUpRes.ok` なら `ledger.recordRunFailure(cardId: card.cardId, personaId: resumeTarget.personaId, contextId: resumeTarget.contextId, error: catchUpRes.error!)` して return。成功時は `card = catchUpRes.value!` へ更新し、以降の `cardRunStarted` / `ensureCardWorkspaceUpToDate(card)` / `attachCardRuntimeToConfig` / `bindCardWorkspaceToSession(session, card)` に最新 `card` を渡す。
   - `:review` 再開（`isReviewResume == true`）、子カード（`parentTaskId != null`）、アーカイブ済みカード（`workspaceArchived == true`）では本流 rebase を実行しない。
5. **bot へのコンフリクト情報伝達（`KanbanPrompts` & `BoardImplementationRunner`）**:
   - `KanbanPrompts` にヘルパー `buildRebaseConflictNotice(BoardCard card)`（`card.hasConflicts` が `true` の場合にコンフリクトファイル一覧 `card.conflictedFiles` と、Jujutsu コンフリクトマーカーを解消してテスト・検証を通したうえで完了する旨を指示する Markdown セクション）を追加する。
   - `KanbanPrompts.buildCardImplementationPrompt` は `card.hasConflicts == true` のとき `buildRebaseConflictNotice(card)` を本文に含める。
   - `executeResumeAfterAnswer` では、`!isReviewResume && card.hasConflicts` の場合に、**`shouldAttachCardContext == false`（既存セッション復元時）であっても**、以下の両分岐に必ず `buildRebaseConflictNotice(card)` を付与する（`shouldAttachCardContext == true` のときは `buildCardImplementationPrompt` に含まれるため二重付与しない）:
     - `session.isSuspended == true` 分岐（`actorManager.resumeSession(..., answerText: resumeAnswerText)`）
     - `session.isSuspended == false` 分岐（`BoardExecutionRunner.runSessionPrompt(..., userInput: userInput)`）
   - ターン終了後の `_finalizeImplementationOutcome` は現行どおり `jjDriver.inspectConflictsNonDestructive` で実ディスクを再検査するため、bot がコンフリクトを解消していれば `updateCardCommitClean`（`hasConflicts: false, conflictedFiles: []`）→ `review` へ自動遷移し、未解消のまま終了した場合は `ledger.markCardConflict` で安全に `conflict` へ記録される。

##### 3. 機械検索による影響棚卸し（[D-001]）
対象シンボル: `catchUpUnstartedRootCardToMainline`, `rebaseUnstartedCardToLatestMainlineLocked`, `RebaseUnstartedCardResult`
- `lib/`:
  - `packages/agent_kanban/lib/src/jj/jj_mainline_card_integrator.dart`（定義・実装）
  - `packages/agent_kanban/lib/src/integration/card_mainline_integration_service.dart`（定義・呼び出し）
  - `packages/agent_kanban/lib/src/ledger/workspace_task_ledger.dart`（委譲メソッド）
  - `packages/agent_kanban/lib/src/runner/board_implementation_runner.dart`（`executeImplementation` / `executeResumeAfterAnswer`）
  - `packages/agent_kanban/lib/src/prompts/kanban_prompts.dart`（プロンプト拡張）
- `test/`:
  - `packages/agent_kanban/test/jj_mainline_merge_ops_test.dart`（`allowNonEmpty: false` 既定で既存テスト維持＋`allowNonEmpty: true` / コンフリクト保持テスト追加）
  - `packages/agent_kanban/test/board_card_dependencies_test.dart`（既存依存テスト互換維持）
  - `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（L774 に `RebaseUnstartedCardResult` 参照あり。クラス名維持のため変更不要）

##### 4. 確認手順（REQ-01 対応）
- `mise exec -- dart test packages/agent_kanban/test/jj_mainline_merge_ops_test.dart packages/agent_kanban/test/board_card_dependencies_test.dart` および新規追加する再開・コンフリクト rebase テストを実行し、以下を確認する（E1）:
  1. `executeImplementation`（作業済み・非空ルートカード）および `executeResumeAfterAnswer`（非 review 再開、`isSuspended: true` / `false`）で本流が進んでいる場合に自動 rebase され、`baseChangeId` / `commitId` / `lastSyncedOpId` が更新されること（`pubspec.*` 変更時のオフライン `dart pub get` 含む）。
  2. rebase でコンフリクトが発生した場合、ロールバックや `needs_input` 遷移を行わず、First-Class Conflict 保持＋`hasConflicts: true` / `conflictedFiles` 更新＋bot へのコンフリクト通知が行われ、bot が解消してターン終了すると `hasConflicts: false` かつ `review` へ進むこと。
  3. 既に最新本流ベースの場合は no-op、`:review` 再開・子カード・アーカイブ済みカードでは本流 rebase を実行しないこと。
  4. `packages/agent_kanban/test/` 全件が pass すること。

---

#### D-002: 自セッション限定 `io_spill` の `sys_read_lines` / `sys_grep` 安全読取（対応: REQ-02）

##### 1. 現行構造と DAG 境界
- Ring 0 の `VfsPathNormalizer.protectedSegments`（`packages/agent_kernel/lib/src/vfs/vfs_path_normalizer.dart`）および `VfsNamespace`（`packages/agent_kernel/lib/src/vfs_namespace.dart`）は `.agent_os` を保護対象としており、`shouldSkipEntry` で `sys_glob` / `sys_grep` 親ディレクトリ走査から `.agent_os` を除外している。**本設計では `agent_kernel`（`VfsNamespace` / `VfsPathNormalizer`）を一切変更・緩和しない。**
- Ring 1 の `OwnSessionIoSpillReader`（`packages/agent_decision/lib/src/resolvers/own_session_io_spill_reader.dart`）は `agent_decision` パッケージに属するため、14 パッケージ DAG 境界（`AGENTS.md`）によりコア 5 パッケージ（`agent_drivers` / `agent_runtime` 等）から依存できない。
- `BootstrapDriverWiring.wire`（`packages/agent_runtime/lib/src/bootstrap/bootstrap_driver_wiring.dart`）では `stateRootDir`（Mode A は `workspaceHostRoot`、Mode B/C は `roots.stateRootDir` = Bot Home）を用いて `ioCapper = IoPayloadCapper(config: ..., workspaceHostRoot: stateRootDir, spillBackend: FilePayloadSpillBackend(workspaceHostRoot: stateRootDir))` を生成し、`win32JobExecDriver` に配線しているが、`hostFsDriver` にはまだ渡されていない。
- `FsSyscalls.buildReadSyscallDefinitions`（`packages/agent_drivers/lib/src/fs/fs_syscalls.dart`）では、`sys_read_lines` に Stage 2 `checkPreconditions`（`host.checkReadPathPrecondition`、引数は `pcb` と `args` のみで `SyscallContext.sessionId` は渡らない）があり、Stage 5 `handler` には `SyscallExecutionContext`（`exec.context.sessionId` あり）が渡る。

##### 2. 変更後の構造・IF・振る舞い
1. **新規クラス `FsOwnSessionIoSpillReader`（`packages/agent_drivers/lib/src/fs/fs_own_session_io_spill_reader.dart`）**:
   - Ring 1 `agent_decision` の `OwnSessionIoSpillReader` とのシンボル衝突を避けるため `FsOwnSessionIoSpillReader` として `agent_drivers` 内部に配置する（DAG 境界完全遵守）。
   - **厳格パス判定（`tryParseSpillVirtualPath(String rawPath)`）**:
     - `\x00` 含有、または `trim().replaceAll('\\', '/')` 後のセグメントに `.` / `..` が含まれる場合は即座に拒否（`isSpillCandidate = false` ではなく明示エラーまたは非一致として Fail-Closed）。
     - 厳格正規表現 `^/workspace/\.agent_os/io_spill/([^/]+)/([A-Za-z0-9._-]+\.txt)$` に完全一致する単一ファイルパスのみを `io_spill` 対象として認識する。ディレクトリパス（`/workspace/.agent_os/io_spill` や `/workspace/.agent_os/io_spill/<session>`）や `.agent_os` 配下の他ファイル（`.env`, `sessions/` 等）は**一切一致させない**（通常の `VfsNamespace.resolveVirtualPath` に流れて `EACCES: PROTECTED_INTERNAL_PATH` で拒否）。
   - **セッション一致検証・バックエンド別読取（`readOwnSpillFile`）**:
     - 無菌名前空間ガード: `!effectiveNamespace.isWorkspaceMounted`（`WebResearcher` 等の `VfsNamespace.empty()`）の場合は `EACCES: WORKSPACE_NOT_MOUNTED` で拒否。
     - `callerSessionId` を `sanitizeSinglePathSegment(callerSessionId, fallback: '_')` で正規化し、空または `'_'` の場合は `EPERM: IO_SPILL_SESSION_UNAVAILABLE` で拒否。
     - `<dirSession> != callerSafeSessionId` の場合は `EPERM: IO_SPILL_ACCESS_DENIED` で拒否。
     - `ioCapper.spillBackend` による分岐:
       - `InMemoryPayloadSpillBackend`: `spillBackend.spilledFiles[normalizedVirtualPath]` から取得。存在しなければ `ENOENT: FILE_NOT_FOUND`。UTF-8 バイト化・NUL 検査を実施。`modifiedUtc` は決定的な UTC ISO 文字列（`DateTime.fromMillisecondsSinceEpoch(0, isUtc: true).toIso8601String()`）。
       - `NoopPayloadSpillBackend`: Fail-Closed `ENOENT: IO_SPILL_NOT_AVAILABLE`。
       - `FilePayloadSpillBackend` / その他ホストファイルバックエンド:
         - ルート解決優先順: `(spillBackend is FilePayloadSpillBackend ? spillBackend.workspaceHostRoot : null)` → `ioCapper.workspaceHostRoot` → `spillStateRootDir`。**Mode C でも決して `effectiveNamespace.workspaceHostRoot`（外部 `targetWorkspaceDir`）へフォールバックしない。**
         - 4 階層（`<root>/.agent_os`, `.../io_spill`, `.../<callerSafeSessionId>`, `.../<fileName>`）すべてで `FileSystemEntity.isLinkSync` が `false`、親 3 階層は `FileSystemEntityType.directory`（`followLinks: false`）、対象ファイルは `FileSystemEntityType.file`（`followLinks: false`）、かつ `p.isWithin(sessionSpillDir, fileHostPath)` を検証する。シンボリックリンク・ジャンクション・範囲外はすべて `EPERM: IO_SPILL_ACCESS_DENIED` で拒否。
         - `file.stat()` / `file.readAsBytes()` を取得し、`Utf8TextGuard` で厳格 UTF-8・非 NUL 検証（バイナリは `EINVAL: BINARY_FILE`）。
2. **`HostFsDriver` / `FsSearchOps` / `FsSyscallHost` の拡張**:
   - `HostFsDriver` コンストラクタおよび `HostFsDriver.forWorkspace` にオプショナル引数 `IoPayloadCapper? ioCapper` および `String? spillStateRootDir` を追加し、`FsSearchOps` へ渡す（既定 `null` で既存呼び出し元と 100% 互換）。
   - `FsSyscallHost`（`fs_syscalls.dart`）の `readLines` と `grep` にオプショナル引数 `String? callerSessionId` を追加し、`FsSyscalls.buildReadSyscallDefinitions` の `sys_read_lines` / `sys_grep` handler から `callerSessionId: exec.context.sessionId` を渡す。
   - **`checkReadPathPrecondition`（Stage 2）の扱い**:
     - `ioCapper != null` かつ `effectiveNamespace.isWorkspaceMounted` かつ `FsOwnSessionIoSpillReader.isStrictSpillVirtualPath(rawPath)`（NUL・`.`・`..` を含まず厳格正規表現に一致）の場合のみ、Stage 2 事前チェックでは `null` を返して Stage 5 `handler` でのセッション照合・4 階層シンボリックリンク検証・読取へ委譲する。
     - それ以外の `.agent_os` パス（`.env`, `sessions/`, `io_spill` ディレクトリ自体, `..` 含むトラバーサル）および `ioCapper == null` の構成では、従来通り Stage 2 で即座に `EACCES: PROTECTED_INTERNAL_PATH` を返す。
     - ※代案として `SyscallPreconditionChecker`（`agent_kernel`）のシグネチャに `SyscallContext` を追加する案も検討したが、全ドライバ・テストへの破壊的変更となるため見送り、`agent_kernel` 差分ゼロかつ Stage 5 で 100% Fail-Closed を保証する本方式を採用する。
   - **`FsSearchOps.readLines` の振る舞い**:
     - `ioCapper != null && FsOwnSessionIoSpillReader.isStrictSpillVirtualPath(path)` の場合、`FsOwnSessionIoSpillReader.readOwnSpillFile` を実行し、取得したテキスト・バイト列・SHA-256・`modifiedUtc` に対し `computeLineSpans` で行スライスして通常ファイルと同一の返却マップ（`path`, `sha256`, `modifiedUtc`, `byteLength`, `totalLines`, `startLine`, `endLine`, `content`）を返す。
     - `sys_read_lines` の `applyIoCap: true` は維持されるため、巨大スピルファイルも行範囲指定で安全に分割読取できる。
   - **`FsSearchOps.grep` の `subpath` 扱い**:
     - `ioCapper != null && subpath != null && FsOwnSessionIoSpillReader.isStrictSpillVirtualPath(subpath)` の場合（**単一ファイル指定時のみ**）、`FsOwnSessionIoSpillReader.readOwnSpillFile` で自セッションのスピル内容を取得する。
     - `includeGlob` 指定時は `FsGlobMatcher.validatePatternSafety`（`.agent_os` 参照拒否）を通過したうえでファイル名（`basename`）照合を行い、通常の `grep` と同一の行検索ロジック（`isRegex`, `caseSensitive`）で `{'matches': matches, 'totalMatches': matches.length, 'commitId': ?commitId}` を返す。
     - `subpath` 省略時やディレクトリ指定時（`/workspace`, `/workspace/.agent_os`, `/workspace/.agent_os/io_spill` 等）は一切この経路に入らず、従来通り `.agent_os` 自動スキップ／`PROTECTED_INTERNAL_PATH` 拒否が維持される。
   - **書き込み系・`sys_glob`**: `CasFileEditor`（`sys_edit_block` / `sys_write_file`）および `FsSearchOps.glob` は一切変更せず、引き続き 100% 拒否する。
3. **`BootstrapDriverWiring.wire` の配線（`packages/agent_runtime/lib/src/bootstrap/bootstrap_driver_wiring.dart`）**:
   - `HostFsDriver(...)` 生成時に `ioCapper: ioCapper, spillStateRootDir: stateRootDir` を渡す（Mode A・Mode B・Mode C すべて自動で配線される）。

##### 3. 機械検索による影響棚卸し（[D-002]）
対象シンボル: `FsSyscallHost`, `HostFsDriver`, `checkReadPathPrecondition`, `IoPayloadCapper`, `FilePayloadSpillBackend`
- `implements FsSyscallHost`: `packages/agent_drivers/lib/src/fs/host_fs_driver.dart` の 1 箇所のみ（`extends HostFsDriver` は 0 件）。
- `lib/` 変更対象:
  - `packages/agent_drivers/lib/src/fs/fs_own_session_io_spill_reader.dart`（新規）
  - `packages/agent_drivers/lib/src/fs/fs_syscalls.dart`
  - `packages/agent_drivers/lib/src/fs/fs_search_ops.dart`
  - `packages/agent_drivers/lib/src/fs/host_fs_driver.dart`
  - `packages/agent_runtime/lib/src/bootstrap/bootstrap_driver_wiring.dart`
- `packages/agent_kernel/` および Ring 1 パッケージ（`agent_decision` 等）: 変更なし（DAG 境界維持）。

##### 4. 確認手順（REQ-02 対応）
- `packages/agent_drivers/test/` および `packages/agent_runtime/test/` に新規テストを追加し、`mise exec -- dart test` と `mise run analyze` で以下を確認する（E1）:
  1. Mode A および Mode C（`agentHomeDir != targetWorkspaceDir`、スピル実体は `stateRootDir/.agent_os/io_spill/<safeSession>/...`）で自セッション `io_spill` ファイルへの `sys_read_lines`（行範囲指定含む）および `sys_grep`（文字列・正規表現・単一ファイル `subpath`）が成功すること。
  2. `InMemoryPayloadSpillBackend` 正常読取、`NoopPayloadSpillBackend` の Fail-Closed (`ENOENT: IO_SPILL_NOT_AVAILABLE`)。
  3. 他セッション `io_spill` の拒否（`sys_read_lines` / `sys_grep` 双方）、`.agent_os/.env`・`.agent_os/sessions/`・ディレクトリ `subpath` の拒否、パストラバーサル（`..`/`.`/NUL）拒否、4 階層いずれかのシンボリックリンク拒否、`VfsNamespace.empty()` 拒否。
  4. `sys_glob` および親ディレクトリ走査 `sys_grep` での `.agent_os` 自動スキップ維持、`sys_edit_block` / `sys_write_file` の書き込み拒否。
  5. `pubspec.yaml` の依存境界（コア 5 パッケージおよび `agent_workbench` が Ring 1 に非依存）と `mise run analyze` 警告・エラーゼロ。

---

#### D-003: 環境依存モックテストの `LlmEnvLoader` 隔離と全テスト横断点検（対応: REQ-03）

##### 1. 原因と `LlmEnvLoader` の仕様
- `LlmEnvLoader`（`packages/agent_drivers/lib/src/llm/llm_env_loader.dart`）は優先度順に以下を読み込む:
  1. `processEnvironment`（省略時は `Platform.environment`）
  2. `<sessionCwd>/.agent_os/.env` → `<inferredMainRepoRoot>/.agent_os/.env` → `<agentHomeDir>/.agent_os/.env` → `<fallbackConfigDir>/.agent_os/.env`
  3. `<currentDirectoryPath>/.agent_os/.env`（省略時は `Directory.current.path` = リポジトリルート）
- モック LLM ドライバを使うユニットテストで `envLoader` が未注入（または引数なし `LlmEnvLoader()`）の場合、開発環境の `Platform.environment` やリポジトリルートの `.agent_os/.env` に暗黙依存し、API キー未設定環境（CI 等）で `ModelPolicy` が `MODEL_NOT_ALLOWED_BY_POLICY` を返して失敗する。

##### 2. 全パッケージ `packages/*/test/` 機械検索・横断点検結果
全 14 パッケージ（247 テストファイル）を対象に、外部プロバイダモデル ID（`openai/`, `gemini/`, `openrouter/`, `ollama-cloud/`, `nous/`, `opencode-go/`, `openai-compat/`）とランタイム起動（`KernelBootstrap.create` / `ActorSessionManager` / `LlmRuntimeFactory.build` / `ModelPolicy`）および `LlmEnvLoader` 注入状況を全数棚卸しした結果、**環境依存の隔離が必要な箇所は以下の 5 ファイル**と確定した（その他のクラウドモデル参照テストは、`envLoader: LlmEnvLoader(processEnvironment: ...)` 明示注入済み、テスト専用一時 `.agent_os/.env` 生成済み、または純粋パーサ／ドライバ単体テストであり環境非依存であることを確認済み）。

| # | ファイル（行付近） | 検出内容（外部モデル / 未隔離箇所） | 隔離方法 |
| --- | --- | --- | --- |
| 1 | `packages/agent_conference/test/delphi_and_debate_protocols_test.dart`（L525–560） | `openai/gpt-3.5-turbo`, `openai/gpt-4o` を使用する Delphi mixed-vision テストで `customizeConfig` に `envLoader` 未注入 | `envLoader: LlmEnvLoader(processEnvironment: const {'OPENAI_API_KEY': 'sk-test-delphi'}, currentDirectoryPath: visionRoot.path)` を注入 |
| 2 | `packages/agent_conference/test/conference_convene_and_service_test.dart`（L1596–1650） | `modelOverride: 'openai/gpt-4o'` を使用する Brainstorm Decision intent gate テストで `bootstrapFactory` に `envLoader` 未注入 | `envLoader: LlmEnvLoader(processEnvironment: const {'OPENAI_API_KEY': 'sk-test-conference'}, currentDirectoryPath: tempDir.path)` を注入 |
| 3 | `packages/agent_runtime/test/reasoning_effort_runtime_integration_test.dart`（L894–950） | `startupModel: 'openai/gpt-5.4'`, `fallbackModel: 'gemini/gemini-3-pro-preview'` を使用する Supervisor fallback テストで `KernelBootstrapConfig` に `envLoader` 未注入 | `envLoader: LlmEnvLoader(processEnvironment: const {'OPENAI_API_KEY': 'sk-test-re', 'GEMINI_API_KEY': 'sk-test-gemini'}, currentDirectoryPath: repoDir)` を注入 |
| 4 | `packages/agent_runtime/test/web_researcher_isolation_test.dart`（L207–294） | `sys_spawn` で `'model': 'openrouter/openai/gpt-4.1-mini'` を使用する WebResearcher 隔離テストで `KernelBootstrapConfig` に `envLoader` 未注入 | `envLoader: LlmEnvLoader(processEnvironment: const {'OPENROUTER_API_KEY': 'sk-test-openrouter'}, currentDirectoryPath: repoDir.path)` を注入 |
| 5 | `packages/agent_runtime/test/derive_child_session_and_primitives_test.dart`（L101–104） | `ModelPolicy(config: ModelsConfig(), envLoader: LlmEnvLoader())` が引数なしでホスト `Platform.environment` と `Directory.current/.agent_os/.env` に暗黙依存 | `LlmEnvLoader(processEnvironment: const <String, String>{}, currentDirectoryPath: '/tmp/parent_ws')` へ変更 |

##### 3. 確認手順（REQ-03 対応）
- PowerShell で主要 API キー環境変数（`OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, `GEMINI_API_KEY`, `OPENROUTER_API_KEY`, `OLLAMA_API_KEY`, `NOUS_API_KEY`, `OPENCODE_GO_API_KEY`, `OPENAI_COMPAT_API_KEY`）をすべて空にした状態で、上記 5 テストファイルおよび `mise run check`（`analyze` + `web:check` + 全 14 パッケージ `test`）を実行し全件 pass を確認する（E1）。
- ※注記: 開発機のリポジトリルートに `.agent_os/.env` が存在する場合、`LlmEnvLoader` のデフォルト `currentDirectoryPath` 経由でフォールバック読込が起こりうるため、上記 5 箇所すべてで `currentDirectoryPath` にテスト専用の一時ディレクトリを明示指定し、ホスト環境変数・リポジトリ `.agent_os/.env` の双方から完全に隔離する。

---

### 4.2 WP 分解（並列実行可能な排他所有設計）

3 つの WP は編集対象ファイルが完全に排他分離されており、並列実行後に統合ゲート（`mise run check`）で全体検証する。

| WP | 対応 REQ / 設計 ID | 排他所有する編集対象ファイル | 完了条件 | 自己確認コマンド（`mise` 経由） |
| --- | --- | --- | --- | --- |
| **WP-1** | REQ-01 / [D-001] | `packages/agent_kanban/lib/src/jj/jj_mainline_card_integrator.dart`<br>`packages/agent_kanban/lib/src/integration/card_mainline_integration_service.dart`<br>`packages/agent_kanban/lib/src/ledger/workspace_task_ledger.dart`<br>`packages/agent_kanban/lib/src/prompts/kanban_prompts.dart`<br>`packages/agent_kanban/lib/src/runner/board_implementation_runner.dart`<br>`packages/agent_kanban/test/jj_mainline_merge_ops_test.dart`<br>`packages/agent_kanban/test/board_resume_rebase_test.dart`（新規） | ・非空ルートカードの自動 rebase が `executeImplementation` / `executeResumeAfterAnswer`（非 review 再開）の両経路で動作<br>・コンフリクト時はロールバック/`needs_input` せず First-Class Conflict 保持＋`hasConflicts`/`conflictedFiles` 更新＋bot への通知（`isSuspended` 両分岐含む）で解消継続<br>・最新本流 no-op および `:review`/子カード/アーカイブ済み非対象を確認<br>・`packages/agent_kanban/test/` 全件 pass & `mise run analyze` ゼロ警告 | `mise exec -- dart test packages/agent_kanban/test` && `mise run analyze` |
| **WP-2** | REQ-02 / [D-002] | `packages/agent_drivers/lib/src/fs/fs_own_session_io_spill_reader.dart`（新規）<br>`packages/agent_drivers/lib/src/fs/fs_syscalls.dart`<br>`packages/agent_drivers/lib/src/fs/fs_search_ops.dart`<br>`packages/agent_drivers/lib/src/fs/host_fs_driver.dart`<br>`packages/agent_runtime/lib/src/bootstrap/bootstrap_driver_wiring.dart`<br>`packages/agent_drivers/test/own_session_io_spill_fs_test.dart`（新規）<br>`packages/agent_runtime/test/own_session_io_spill_runtime_test.dart`（新規） | ・Mode A / Mode C・`InMemory`/`File`/`Noop` 各バックエンドで自セッション `io_spill` の `sys_read_lines`/`sys_grep` が仕様通り動作<br>・他セッション・`.agent_os` 他ファイル・ディレクトリ `subpath`・トラバーサル・シンボリックリンク・`VfsNamespace.empty()`・書込系すべて拒否<br>・`agent_kernel` 無変更・14 パッケージ DAG 境界厳守・関連テスト全件 pass & `mise run analyze` ゼロ警告 | `mise exec -- dart test packages/agent_drivers/test/own_session_io_spill_fs_test.dart packages/agent_runtime/test/own_session_io_spill_runtime_test.dart packages/agent_drivers/test/fs_read_test.dart packages/agent_drivers/test/fs_cas_test.dart` && `mise run analyze` |
| **WP-3** | REQ-03 / [D-003] | `packages/agent_conference/test/delphi_and_debate_protocols_test.dart`<br>`packages/agent_conference/test/conference_convene_and_service_test.dart`<br>`packages/agent_runtime/test/reasoning_effort_runtime_integration_test.dart`<br>`packages/agent_runtime/test/web_researcher_isolation_test.dart`<br>`packages/agent_runtime/test/derive_child_session_and_primitives_test.dart` | ・検出された 5 テストファイルすべてにダミー `LlmEnvLoader`（`processEnvironment` + `currentDirectoryPath`）を明示注入<br>・API キー環境変数空のシェル環境で 5 ファイルおよび `packages/agent_conference/test` が全件 pass & `mise run analyze` ゼロ警告 | `$env:OPENAI_API_KEY=''; $env:ANTHROPIC_API_KEY=''; $env:GEMINI_API_KEY=''; $env:OPENROUTER_API_KEY=''; $env:OLLAMA_API_KEY=''; $env:NOUS_API_KEY=''; $env:OPENCODE_GO_API_KEY=''; $env:OPENAI_COMPAT_API_KEY=''; mise exec -- dart test packages/agent_conference/test packages/agent_runtime/test/reasoning_effort_runtime_integration_test.dart packages/agent_runtime/test/web_researcher_isolation_test.dart packages/agent_runtime/test/derive_child_session_and_primitives_test.dart` && `mise run analyze` |

- **統合確認ゲート（全 WP 完了後）**: API キー環境変数を空にしたシェル環境で `mise run check`（`analyze` + `web:check` + 全 14 パッケージ `test`）を実行し、全件 pass を確認する。

---

## 5. Notes・レビュー所見・変更履歴

### 独立計画レビュー結果（2026-12-31 / `fm-dev-reviewer` `7778b5da-b72d-43e2-b978-29689c3c61cc`）
- **判定**: `ready` 進行可能（`Critical` 0 件 / `Must-fix` 0 件 / `Suggest` 2 件）。
- **RV-001 (`Suggest` / D-002)**: `stage3_architecture_and_purity_test.dart` がコア 5 パッケージの `lib/` で `\bOwnSessionIoSpillReader\b`（コメント除去後）を禁止しているため、WP-2 の実装・エラーメッセージ文字列リテラルに `OwnSessionIoSpillReader` を含めないこと。→ **採用（WP-2 依頼へ注意事項として引き継ぎ、`stage3_architecture_and_purity_test.dart` で自動確認）**。
- **RV-002 (`Suggest` / D-001)**: `CARD_HAS_CONFLICT` スキップ時は通常 `card.hasConflicts == true` 済みかつターン終了時 `_finalizeImplementationOutcome` が実ディスクを再検査するため、通常モードでは現行設計のまま **見送り**。

### 独立受け入れ結果（2026-12-31 / `fm-dev-acceptance` `8ac200b9-6bd5-40b7-96e4-dda5127452b1`）
- **評価対象版**: `@` `qwzoqxrstlto` / `b6d013003168`（採用計画 `r1`、差分 23 ファイル、テスト資産 250 件照合一致）
- **判定**: `REQ-01`・`REQ-02`・`REQ-03` 全 3 件 `pass`（`Critical` 0 件 / `Must-fix` 0 件 / `Suggest` 1 件）。
- **ACC-001 (`Suggest`)**: `mise run check` 並列実行時の `jj` 重負荷テストにおける 30s タイムアウト対策（該当 2 ファイルの個別実行は全 pass、API キー失敗 0 件）は、別タスクで検討する（本プランでは見送り）。

### 変更履歴
- `2026-12-31`: `r1` 初回計画 `ready` 確定（基準 commit `0639a05c256e`、`requirement` → `architect` → `reviewer` 完了）。`fm-dev-implement` へ移行。
- `2026-12-31`: WP-1〜WP-3 実装完了、`fm-dev-tester` 独立検証（`66d98d1c07aa`）、`fm-dev-acceptance` 独立受け入れ全 3 REQ `pass`（`qwzoqxrstlto` / `b6d013003168`）、`fm-dev-release` 完了処理（`env_manifest.md` 最終化・§5 追記・`docs/feature.md` 最小 as-built 反映）完了。
