# 詳細仕様書 1: ドメインモデル・状態機械・Frontmatter コーデック・Jujutsu 0.48.0 本流マージ＆プラン一括 Squash 操作

- 親仕様書: `docs/plan_20261216_ao_dev_kanban_and_mainline_integration/40_specification.md`
- 対象設計項目: `[D-1801]`〜`[D-1808]`
- 対象要求項目: `REQ-01`, `REQ-02`, `REQ-03`, `REQ-04`, `REQ-05`, `REQ-06`, `REQ-09`
- 根拠チートシート: `docs/cheatsheet/jj_mainline_card_merge_and_plan_squash.md`（`jj 0.48.0` 実機検証済み）, `docs/cheatsheet/bot_kanban_workbench_boundaries.md`

---

## 1. `agent_domain` モデル・状態機械拡張（`[D-1801]`, `[D-1802]`）

対象ファイル: `packages/agent_domain/lib/src/board_card.dart`（Pure Dart 制約 `E3-1` 維持: `dart:io`・`package:yaml`・ドライバ／ランタイムへの import 0 件）

### 1.1 `BoardIntegrationStatus` と `BoardCard` 拡張フィールド（`[D-1801]`）

1. **`BoardIntegrationStatus` 列挙型**:
   ```dart
   enum BoardIntegrationStatus {
     notIntegrated('not_integrated'),
     integrating('integrating'),
     integrated('integrated'),
     skippedEmpty('skipped_empty'),
     conflict('conflict'),
     failed('failed');

     const BoardIntegrationStatus(this.wireValue);
     final String wireValue;

     /// 依存先カードの「本流統合完了」ゲート判定（REQ-03）。
     bool get isSatisfiedForDependency =>
         this == BoardIntegrationStatus.integrated ||
         this == BoardIntegrationStatus.skippedEmpty;

     static BoardIntegrationStatus? tryParse(String? raw);
   }
   ```
2. **`BoardCard` 追加フィールド（不変・`copyWith` に `_boardCardUnset` センチネル対応）**:
   | フィールド名 | 型 | 既定値 | 役割・不変条件 |
   |---|---|---|---|
   | `dependsOnCardIds` | `List<String>` | `const <String>[]` | 本流統合完了を待つ先行カード ID の順序保持・重複排除リスト（`List.unmodifiable`） |
   | `integrationStatus` | `BoardIntegrationStatus` | `BoardIntegrationStatus.notIntegrated` | 本流統合ライフサイクル状態 |
   | `integratedCommitId` | `String?` | `null` | 本流へ到達した確定 40 文字 commit SHA（1a FF 時は `<W_c>` の新 commit SHA、1b 並列マージ時は `<M>` の commit SHA、プラン一括 squash 後は `<squashedCommitId>`） |
   | `integrationMergeChangeId` | `String?` | `null` | 1b/1c 並列マージ時に生成した 2 親マージコミット `<M>` の 12 文字 `change_id`（`REQ-05` プラン所属集合 $P$ 判定用。FF または空スキップ時は `null`） |
   | `finalizerChangeId` | `String?` | `null` | `Kind: acceptance` カードで `PlanStatusMainlineFinalizer` が作成したクローズコミット `<F>` の 12 文字 `change_id`（`REQ-05` 所属集合 $P$ 判定用） |
   | `finalizerCommitId` | `String?` | `null` | `<F>` の確定 40 文字 commit SHA（`REQ-03` acceptance 依存充足および `REQ-06` 自動アーカイブ条件④の根拠） |
   | `squashedChangeId` | `String?` | `null` | `REQ-05` プラン一括 `squash` で生成された圧縮先コミット `<C_target>` の不変 12 文字 `change_id` |
   | `squashedCommitId` | `String?` | `null` | `<C_target>` の最終確定 40 文字 commit SHA |
   | `integratedAtUtc` | `String?` | `null` | 本流統合完了時刻（ISO-8601 UTC） |
   | `integratedBy` | `String?` | `null` | 統合実行主体（例: `'system:auto_integrator'`, `'human:user'`） |
   | `integrationOpId` | `String?` | `null` | 本流統合・Finalizer・Squash 確定時の `jj` operation ID |
   | `workspaceArchived` | `bool` | `false` | `ws-card-<cardId>` が `jj workspace forget`＋ディレクトリ削除済みであることを示す永続フラグ |

3. **`BoardCard.validate()`、`toStackedTaskNode()`、`fromJson()` / `toJson()`**:
   - `dependsOnCardIds` の各要素を `StackedTaskRegistry.validTaskIdPattern`（`^[a-zA-Z0-9_-]{1,48}$`）で検証し、不正 ID は `FormatException('EINVAL: INVALID_DEPENDENCY_CARD_ID: ...')`、自己依存（`dependsOnCardIds.contains(cardId)`）は `FormatException('EINVAL: DEPENDENCY_CYCLE_DETECTED: Card "$cardId" cannot depend on itself.')` を投げる。
   - コンストラクタ内で `dependsOnCardIds` は入力順を維持したまま重複除去し `List<String>.unmodifiable` として保持する。
   - `fromJson` は新規キー欠落時にすべて上記既定値へフォールバックし、未知の `integrationStatus` 文字列は `BoardIntegrationStatus.notIntegrated` へ安全フォールバックする。
   - **`toStackedTaskNode({Pid? activePid})` の有効リビジョン投影**: `BoardCard.workingChangeId` 自体は監査証跡として元のカード作業チェンジ ID を不変保持しつつ、`StackedTaskNode` への投影時は `workingChangeId: squashedChangeId ?? workingChangeId`、`commitId: squashedCommitId ?? commitId` を渡す。これにより `REQ-05` プラン一括 `squash` で元チェンジが `abandon` された後も、既存の `POST /api/diff` / `_fm_agent_os/jj_diff` / `focusTask` が圧縮後の有効コミットを透過的に参照できる。
   - **`isPostApprovalIntegrationEscalation` 純粋ゲッター**: 一度独立レビュー承認（`done`）を経た後に本流統合処理からエスカレーションされたカードであることを判定する純粋プロパティを提供する:
     ```dart
     bool get isPostApprovalIntegrationEscalation =>
         (state == BoardCardState.conflict ||
             state == BoardCardState.needsInput ||
             state == BoardCardState.blocked) &&
         (integrationStatus == BoardIntegrationStatus.conflict ||
             integrationStatus == BoardIntegrationStatus.failed ||
             diagnosticReason == 'MAINLINE_MERGE_CONFLICT' ||
             diagnosticReason == PendingInputPrompt.reasonMainlineWorkingCopyConflict ||
             diagnosticReason == PendingInputPrompt.reasonMainlineIntegrationFailed ||
             diagnosticReason == PendingInputPrompt.reasonPlanFinalizerFailed ||
             diagnosticReason == PendingInputPrompt.reasonIntegrationInterruptedOnRestart);
     ```

4. **`Plan / Kind` ヘッダ純粋パーサ（`AoDevCardHeader`）**:
   - `acceptanceCriteria` の先頭非空行（見つからない場合は `description` の先頭非空行）から、正規表現 `^Plan:\s*([^|\r\n]+?)\s*\|\s*Kind:\s*(plan|wp|acceptance|replan)\b`（大文字小文字区別なし）を純粋関数 `AoDevCardHeader? parseAoDevHeader()` で抽出する。
   - `planDir` は先頭の `/workspace/` または `./`、末尾の `/`、`\` を正規化し、`docs/plan_...` 形式の相対 POSIX パス（`normPlanDir`）として返す。`..` セグメントや絶対ドライブレターを含む値は `null`（無効ヘッダ）として弾く。
   - これにより `BoardMainlineIntegrator` の `Kind` 順序ソート（`plan` → `wp`/`replan` → `acceptance`）、`PlanStatusMainlineFinalizer` の起動判定、およびプラン一括 `squash` の対象カード抽出が単一の決定的ロジックを共有する。

5. **`BoardDiscussionEntry` / `PendingInputPrompt` 定数追加**:
   - `BoardDiscussionEntry` 標準 `eventKind`:
     - `'integration_started'`, `'integrated'`, `'integration_skipped_empty'`, `'integration_conflict'`, `'integration_failed'`
     - `'plan_finalized'`, `'plan_finalizer_failed'`, `'workspace_archived'`, `'dependency_ready_promoted'`, `'plan_squashed'`
   - `PendingInputPrompt` 追加 `escalationReason`:
     - `reasonMainlineWorkingCopyConflict = 'MAINLINE_WORKING_COPY_CONFLICT'`
     - `reasonMainlineIntegrationFailed = 'MAINLINE_INTEGRATION_FAILED'`
     - `reasonPlanFinalizerFailed = 'PLAN_FINALIZER_FAILED'`
     - `reasonIntegrationInterruptedOnRestart = 'INTEGRATION_INTERRUPTED_ON_RESTART'`

### 1.2 `BoardStateMachine` の `BoardActorType.system` 限定 `done` 後エスカレーションと統合復帰ガード（`[D-1802]`）

- 現行 `BoardStateMachine.evaluateTransition` では `card.state == BoardCardState.done` からの全遷移を終端状態として `ECONFLICT: INVALID_BOARD_TRANSITION` で拒否し、また `toState == BoardCardState.done` の遷移元を `human` で `{review, inProgress, paused, needsInput}`、`bot` / `system` で `{review}` に限定している。
- 以下のとおり **アクター種別および承認済み統合エスカレーション履歴に応じた厳密な境界** へ拡張する:
  1. `fromState == BoardCardState.done` の場合:
     - `actorType == BoardActorType.human` または `actorType == BoardActorType.bot`: 従来どおり `done` からのいかなる状態遷移も `ECONFLICT: INVALID_BOARD_TRANSITION`（`Card is already in terminal state "done".`）で拒否する（Bot の `sys_board_update` や人間の誤操作で `done` が巻き戻ることを防止）。
     - `actorType == BoardActorType.system` の場合のみ、`done` から以下の 3 遷移を許可する:
       - `done -> BoardCardState.conflict`: 本流確定ベースとカード変更 `<W_c>` のマージ競合発生時（パターン B-1 隔離後）。
       - `done -> BoardCardState.needsInput`: 人間の未確定作業コピー `@` (`H`) との単独競合（`MAINLINE_WORKING_COPY_CONFLICT`）、`PlanStatusMainlineFinalizer` 検証失敗（`PLAN_FINALIZER_FAILED`）、または再起動時 `integrating` 中断検知（`INTEGRATION_INTERRUPTED_ON_RESTART`）時。
       - `done -> BoardCardState.blocked`: `jj` CLI 非ゼロ終了・ロック／I/O 障害等のシステム統合失敗（`MAINLINE_INTEGRATION_FAILED`）時。
  2. `toState == BoardCardState.done` の統合エスカレーション復帰許可と職務分掌（SoD）厳格維持:
     - **`card.isPostApprovalIntegrationEscalation == true` のカード**（既に一度独立レビュー承認 `done` を通過した後に上記 1 で `conflict` / `needsInput` / `blocked` へエスカレーションされたカード）に限り、カード WS 上の競合解消確認後（`!card.hasConflicts && card.conflictedFiles.isEmpty`）に `BoardActorType.human` または `BoardActorType.system`（`retryIntegrateCard`）による **`conflict | needsInput | blocked -> BoardCardState.done` 復帰遷移を許可** する。
     - 逆に、**一度も独立レビュー承認を経ていない通常の `in_progress -> conflict` や `in_progress -> blocked` カード（`card.isPostApprovalIntegrationEscalation == false`）からの直接 `done` 遷移は、従来どおり `ECONFLICT: INVALID_BOARD_TRANSITION` で拒否** し、職務分掌（SoD）の迂回を 100% 防止する。
  3. これらから問題解消後に再度 `done` へ到達した際（`conflict -> in_progress -> review -> done`、または解消済み `board_retry_integrate` での `conflict | needsInput | blocked -> done` 復帰時）は、`BoardCard.copyWith` の実フィールド名に従い `hasConflicts: false`, `conflictedFiles: const <String>[]`, `clearPendingInput: true`（`pendingInput == null`）, `clearDiagnosticReason: true`（`diagnosticReason == null`）へクリアし、再統合または統合完了確定を妨げない。

---

## 2. `BoardCardMarkdownCodec` Frontmatter 拡張と後方互換（`[D-1803]`）

対象ファイル: `packages/agent_drivers/lib/src/board/board_card_markdown_codec.dart`

1. **スキーマバージョン維持と追加 YAML キー**:
   - `currentSchemaVersion = 1` を維持し、既存バージョンのリーダが `EINVAL: UNSUPPORTED_CARD_SCHEMA` で拒絶しないようにする。
   - `encode()` 時に Frontmatter マップへ以下のキーを書き出す:
     - `dependsOnCardIds`（文字列配列）、`integrationStatus`（`wireValue`）、`integratedCommitId`、`integrationMergeChangeId`、`finalizerChangeId`、`finalizerCommitId`、`squashedChangeId`、`squashedCommitId`、`integratedAtUtc`、`integratedBy`、`integrationOpId`、`workspaceArchived`（真偽値）。
2. **後方互換デコード**:
   - 旧版 `.md` ファイル（上記キーが存在しないカード）を `decode()` した際、`BoardCard.fromJson` の既定値（`dependsOnCardIds: const []`, `integrationStatus: notIntegrated`, `workspaceArchived: false`, 各 nullable ID `null`）で 100% 損失なく復元する。
3. **秘密情報レダクション（`redactCard`）**:
   - `redactCard(BoardCard card)` で既存の文字列フィールドに加え、`integratedBy` 等の自由文字列属性にも `SecretRedactor.redact` を通す（`changeId` / `commitId` / `opId` は ID 形式のため保持またはレダクタ通過後も安全）。

---

## 3. `agent_drivers` Jujutsu 0.48.0 本流マージ・リベース・一括 Squash 操作（`[D-1804]`〜`[D-1808]`）

対象ファイル:
- `packages/agent_drivers/lib/src/jj/jj_workspace_manager.dart`（修正）
- `packages/agent_drivers/lib/src/jj/jj_cli_runner.dart`（CLI プリミティブ追加）
- `packages/agent_drivers/lib/src/jj/jj_mainline_merge_ops.dart`（新規）
- `packages/agent_drivers/lib/src/jj/jj_driver.dart`（`runSerialized` 直列化ファサード公開）
- `packages/agent_drivers/lib/agent_drivers.dart`（結果型・ファサード export）

> **並行制御と Pure CLI 原則（`E3-2`）**: すべての `jj` サブプロセス起動は `JjCliRunner` に閉じ込め、`JjDriver` 単一の `AsyncMutex _mutex`（および `JjRepositoryLockRegistry` の正規化 `.jj/repo` 単位ロック）下で直列実行する。Colocated Git の `main` 等のローカル bookmark は一切移動しない。

### 3.1 `resolveNonDestructiveBaseChangeIdLocked` の 2 親 `@` 防御（`[D-1804]`）

`packages/agent_drivers/lib/src/jj/jj_workspace_manager.dart` の `resolveNonDestructiveBaseChangeIdLocked()`（現行 L31–74）を `PT-01` §2.2 / §6.1 の実測知見に従い修正する:

```dart
final isEmpty = wc['empty'] == true;
final hasConflict = wc['conflict'] == true;
final parents = wc['parents'] is List ? (wc['parents'] as List) : const <Object?>[];

// 重要: 2親以上のマージコミット @ は tree 差分ゼロでも `empty == true` になる。
// ここで `@- & ~root()` へ降りると複数親を先頭1件に切り落としてマージ祖先を喪失するため、
// `@-` 降下は「単一親以下の空 @」かつ「競合なし」のときのみ行う。
if (isEmpty && parents.length <= 1 && !hasConflict) {
  final parentLogs = await _cliRunner.logJson(revset: '@- & ~root()', limit: 1);
  if (parentLogs.isNotEmpty) {
    final parentChangeId = (parentLogs.first['change_id']?.toString() ?? '').trim();
    if (parentChangeId.isNotEmpty) {
      return parentChangeId;
    }
  }
}
return wcChangeId;
```

- 併せて `JjDriver` に `Future<SyscallResult<String>> resolveNonDestructiveBaseChangeId()` および `Future<SyscallResult<String>> resolveLatestCommittedMainlineBase()` を公開する。
- **人間が単一親 `@` で未確定編集中（`isEmpty == false && parents.length <= 1`、または Mode B で `botHome` 直下に `board/cards/.../card.md` がスナップショットされた状態）の確定本流ベース統一（`PT-01` §4 準拠）**:
  - 単一親の未確定 WIP `H` の上にカード `<W_c>` を乗せると、`H` の途中編集をカードが引きずるうえ、マージ時に `H -> W_c` 親子関係が生じる原因となる。そのため `resolveLatestCommittedMainlineBaseLocked()` ヘルパを以下の規則で定義し、**ルートカードの新規割当（`allocateCardWorkspaceLocked` で明示 `baseChangeId == null` の場合、`WorkspaceTaskLedger._resolveMainlineBaseChangeId` を含む）・本流マージ（Case 1c）・未着手ルートカードの最新本流追従リベース（`[D-1807]`）のすべてで共通使用する**（注: Ring 3 サブエージェント用の `allocateWorkerWorkspaceLocked` は親アクティブトランザクション `@` から分岐するため既存の `resolveNonDestructiveBaseChangeIdLocked` を維持する）:
    1. `@` が `parents.length >= 2 && !hasConflict` のとき → `@` の `change_id`（マージコミット自体が確定先端）。
    2. それ以外のとき → `@- & ~root()` の `change_id` を返す。
    3. 0 コミットの初期リポジトリ（`@-` が `root()` のみ）のとき → `@` が `empty == true` なら `@` の `change_id`、非空 `H`（`empty == false`）なら `'root()'` を返す（`allocateCardWorkspaceLocked` で `'root()'` が返った場合は `jj workspace add -r root()` で `H` の兄弟として `root()` 直下から分岐させ、カードを `H` の子孫にしない）。

### 3.2 `JjCliRunner` 追加プリミティブと `change_id` 検証ガード

1. **Change ID バリデーション正規表現**:
   - `static final RegExp validJjChangeIdPattern = RegExp(r'^[k-z]{8,32}$');`
   - revset 文字列へ `<changeId>` を埋め込む前に必ず `validJjChangeIdPattern.hasMatch(id)` を検査し、不一致時は `jj` 実行前に `EINVAL: INVALID_CHANGE_ID` を返す（`root()` の `zzzzzzzzzzzz` は常に `~ root()` で除外する）。
2. **`JjCliRunner` 追加メソッド**:
   - `newRevision({required List<String> parentRevs, String? message, bool noEdit = false, String? repositoryPath})`: `jj new [--no-edit] [-m <msg>] <p1> <p2> ...`
   - `simplifyParents({required String rev, String? repositoryPath})`: `jj simplify-parents -r <rev>`
   - `opRestore({required String opId, String? repositoryPath})`: `jj op restore <opId>`
   - `rebaseSource({required String sourceRev, required List<String> destinationRevs, String? repositoryPath})`: `jj rebase -s <sourceRev> -d <d1> [-d <d2> ...]`
   - `rebaseRevision({required String rev, required List<String> destinationRevs, String? repositoryPath})`: `jj rebase -r <rev> -d <d1> [-d <d2> ...]`（単一リビジョン移動用。子孫を巻き込まず、`H -> W_c` の親子関係がある場合でも循環エラーなしで穴埋め並べ替えを行う）
   - `squashRangeInto({required String fromRevset, required String intoRev, List<String> paths = const [], String? repositoryPath})`: `jj squash --from <fromRevset> --into <intoRev> -u [-- <paths...>]`（`-r` と `--into` の同時指定は `jj 0.48.0` で syntax error となるため禁止）
   - `readConflictedFiles({required String rev, String? repositoryPath})`: `conflictsJsonTemplate` を評価し、`conflict == true` かつ `conflicted_files` リストを構造化返却する。

### 3.3 `JjMainlineMergeOps.integrateCardIntoMainlineLocked`（`[D-1805]`, `[D-1806]`）

入力:
- `cardId` (`String`), `cardTitle` (`String`), `workingChangeId` (`String` = `<W_c>`), `cardWorkspaceRoot` (`String?`)

返却型 `MainlineMergeResult`:
- `outcome`: `enum MainlineMergeOutcomeKind { integrated, alreadyIntegrated, skippedEmpty, cardBaseConflict, mainlineWorkingCopyConflict }`
- `integratedCommitId` (`String?`), `mergeChangeId` (`String?`), `newCardBaseChangeId` (`String?`), `latestCardCommitId` (`String?`), `conflictedFiles` (`List<String>`), `opId` (`String`)

決定論的ステップ（すべて `JjDriver.runSerialized` 内）:

1. **事前検証とカード WS スナップショット**:
   - `validJjChangeIdPattern.hasMatch(workingChangeId)` を検証。
   - `cardWorkspaceRoot != null && Directory(cardWorkspaceRoot).existsSync()` の場合、`readCurrentOpId(ignoreWorkingCopy: false, autoUpdateStale: true, repositoryPath: cardWorkspaceRoot)` でカード WS 側の未スナップショット変更を取り込む。
   - 本流リポジトリから `logJson(revset: 'change_id($workingChangeId) ~ root()', limit: 2)` を取得。0 件なら `ENOENT: WORKING_CHANGE_NOT_FOUND`、2 件以上（divergent change）なら `ECONFLICT: DIVERGENT_CARD_CHANGE` を返す。
   - `<W_c>` の競合状態を検査し、既に `conflict == true` であれば本流を一切触らず `cardBaseConflict`（`conflictedFiles` 付き）を返す。

2. **VCS レベル冪等判定（`PT-01` §2.4 準拠）**:
   - 本流 `@` をスナップショット（`readCurrentOpId(ignoreWorkingCopy: false, autoUpdateStale: true)`）し、`preOpId` と本流 `@` のログ（`wcId`, `wcCommitId`, `wcEmpty`, `wcParents`, `wcConflict`）を取得する。
   - 本流 `@` が既に `wcConflict == true` の場合は Fail-Closed で `ECONFLICT: MAINLINE_ALREADY_HAS_CONFLICTS` を返す。
   - 冪等 revset を評価:
     - 基本: `(::@- ~ root()) & change_id($workingChangeId)`
     - 本流 `@` が `wcParents.length >= 2 && !wcConflict` の場合は `(::@ ~ root()) & change_id($workingChangeId)` も併せて確認。
   - 1 件ヒットした場合、既に本流履歴へ到達済みであるため、新規マージコミットを作らず `alreadyIntegrated`（ヒットした `commit_id` と現在 `opId`）を即返却する。

3. **空カード（変更ゼロ）スキップ判定**:
   - `<W_c>` の `empty == true`（かつ `diffSummary(rev: 'change_id($workingChangeId)')` が空）の場合、空マージコミットで本流履歴を汚さず `skippedEmpty`（`opId: preOpId`）を返す。

4. **ケース 1a / 1b: 本流 `@` が単一親以下の空作業コピー（`wcEmpty == true && wcParents.length <= 1`）**:
   - 実行コマンド列:
     1. `jj new $wcId change_id($workingChangeId)`
     2. `jj abandon $wcId`（本流側に浮いていた旧空 `@` を破棄し中間 `empty` ノード残存を防止）
     3. `jj simplify-parents -r @`（直列 FF 時に冗長な祖先親辺を除去し単一親へ簡約）
   - 新しい `@`（`<M>`）を `readConflictedFiles(rev: '@')` と `logJson(revset: '@', limit: 1)` で検査:
     - **競合あり（`conflict == true`）→ パターン B-1 隔離（`[D-1806]`）**:
       1. `jj op restore $preOpId` を実行し、本流 `@` と作業ツリーを 100% 無傷で統合前状態へ戻す。
       2. 本流確定ベース `<mainBase>`（`@- & ~root()`、無ければ `@`）を取得。
       3. `jj rebase -s change_id($workingChangeId) -d $mainBase` を実行し、コンフリクトを `<W_c>` 側へ移す。
       4. `cardWorkspaceRoot` が存在する場合は `jj -R $cardWorkspaceRoot workspace update-stale` を実行し、`ws-card-<cardId>` 作業ツリーにコンフリクトマーカーを展開する。
       5. `<W_c>` の `conflictedFiles`・最新 `commit_id`・現在 `opId` を取得し、`cardBaseConflict(newCardBaseChangeId: mainBase, ...)` を返す。
     - **競合なし かつ 2 親以上（`parents.length >= 2`、ケース 1b 並列マージ）**:
       1. `jj describe -r @ -m "merge card($cardId): $sanitizedTitle"` でマージコミット `<M>` に説明を付与。
       2. `<M>` の `change_id`（`mergeChangeId`）と `commit_id`（`integratedCommitId`）を読み取る。
       3. **`jj new @`** を実行し、`<M>` の直上に単一親の新しい空 `@` を切って終了する（次の操作や `resolveNonDestructiveBaseChangeIdLocked` が 2 親 `@` を直接編集しないようにする）。
     - **競合なし かつ 単一親（`parents.length == 1`、ケース 1a Fast-Forward）**:
       - `@` は既に `<W_c>` 直上の単一親空コミットとなっているため、`@-`（`<W_c>`）の `commit_id` を `integratedCommitId`（`mergeChangeId: null`）として読み取り `integrated` を返す。

5. **ケース 1c: 本流 `@` が非空（人間の未確定編集 `H` あり）または既存の空 2 親マージ `@`**:
   - 最初に `wcEmpty == true && wcParents.length >= 2` の場合は `jj new @` で単一親の空 `@` を切り、上記ケース 1a/1b と同等に処理できる。したがって以下は `wcEmpty == false`（人間の未確定編集 `H` = `wcId`）を扱う:
   - 確定本流ベース `<mainBase>` を `resolveLatestCommittedMainlineBaseLocked()` で解決（`@- & ~root()` の `change_id`、初期リポジトリで `@-` が `root()` の場合は `'root()'`）。
   - `<mainBase>` と `<W_c>` の関係を判定:
     - `<mainBase> == 'root()'` または `(::change_id($workingChangeId) ~ root()) & change_id($mainBase)` が非空（FF 可能）のとき:
       - `<mergedTipRev> = 'change_id($workingChangeId)'`, `mergeChangeId = null`。
     - 分岐あり（並列マージ必要）のとき:
       - `jj new --no-edit $mainBase change_id($workingChangeId) -m "merge card($cardId): $sanitizedTitle"` で `@` (`H`) を動かさず裏でマージコミット `<M>` を生成。
       - `children(change_id($mainBase)) & children(change_id($workingChangeId)) ~ change_id($wcId)` から `<M>` の `change_id` / `commit_id` を取得し競合を検査。
       - `<M>` が `conflict == true` なら、**`<mainBase>` と `<W_c>` の確定ベース間競合**であるため、`jj op restore $preOpId`（`H` も完全無傷）→ 上記 **パターン B-1**（`rebase -s <W_c> -d <mainBase>` + `update-stale`）を実行し `cardBaseConflict` を返す！
       - `<M>` が競合なしなら `<mergedTipRev> = 'change_id($mChangeId)'`, `mergeChangeId = mChangeId`。
   - 確定先端 `<mergedTipRev>` が無競合であることを確認した上で、人間の未確定編集 `H`（`wcId`）を **単一リビジョン指定（`-r`）** で `<mergedTipRev>` の直上へ移動する:
     - **`jj rebase -r change_id($wcId) -d $mergedTipRev`**
     - ※ `-s` ではなく **`-r`** を使う理由: 万一明示 `baseChangeId` 指定や旧データ等で `H -> W_c` の親子関係が存在していても、`jj rebase -r H -d W_c` は循環エラーを起こさず `<W_c>` を `<mainBase>` へ穴埋めリベースした上で `H` を `<W_c'>` 直上へ安全に並べ替え、さらに `H` から分岐していた無関係な他ブランチも一切巻き込まない。
   - リベース後の `<mergedTipRev>`（`<W_c'>` または `<M>`）と `H`（`change_id($wcId)`）の双方の競合を検査:
     - **`<mergedTipRev>` が `conflict == true` の場合（`H -> W_c` 穴埋め時に `<mainBase>` と `<W_c>` が衝突した場合を含む）**:
       - `jj op restore $preOpId`（`H` を無傷復元）→ 上記 **パターン B-1**（`rebase -s <W_c> -d <mainBase>` + `update-stale`）を実行し `cardBaseConflict` を返す。
     - **`<mergedTipRev>` は無競合だが `H` が `conflict == true` の場合（確定本流とは無競合だが人間の未確定編集 `H` とだけ衝突）**:
       - 即座に **`jj op restore $preOpId`** を実行し、人間の作業コピー `H` とディスク上の未確定ファイルを 1 バイトのマーカー混入もなく復元する。
       - `mainlineWorkingCopyConflict(conflictedFiles: hConflicts, opId: restoredOpId)` を返す（カード WS 側も汚さない。ランタイム側で `done -> needs_input` / `MAINLINE_WORKING_COPY_CONFLICT` へ遷移）。
     - **双方とも `conflict == false` の場合**:
       - `@` は `H` のまま人間作業が一切分断されず、直下の親 `@-` が `<mergedTipRev>` へ更新完了している。リベース後の `<mergedTipRev>` の確定 `commit_id` と `mergeChangeId`、最新 `opId` を `integrated` として返す。

### 3.4 未着手ルートカードの最新確定本流追従リベース（`[D-1807]`）

`JjMainlineMergeOps.rebaseUnstartedCardToLatestMainlineLocked`:
- 入力: `workingChangeId`, `currentBaseChangeId`, `cardWorkspaceRoot`
- 手順:
  1. `cardWorkspaceRoot` が存在しない場合は `EINVAL: WORKSPACE_NOT_FOUND` を返す。
  2. `ws-card-<cardId>` をスナップショット（`autoUpdateStale: true`）し、`logJson(revset: 'change_id($workingChangeId)', limit: 1)` で `<W_c>` を確認。
  3. **無変更ガード**: `wc['empty'] != true || wc['conflict'] == true` または `diffSummary` が非空の場合は、既に作業痕跡があるため **リベースをスキップ**（`rebased: false`）して現在のメタデータを返す。
  4. 本流の最新確定ベース `<latestBase>` を `resolveLatestCommittedMainlineBaseLocked()` で取得（人間の未確定単一親 WIP `H` は除外し `@-` を使う）。
  5. `<latestBase> == 'root()'` または `<latestBase> == currentBaseChangeId` の場合は `rebased: false` で即返却。
  6. `<currentBaseChangeId>` と `<latestBase>` の間の変更ファイル一覧（`diffSummary` between `change_id($currentBaseChangeId)` and `change_id($latestBase)`）から、`pubspec.yaml` または `pubspec.lock` の変更有無 `pubspecChanged` を判定する。
  7. `jj rebase -s change_id($workingChangeId) -d change_id($latestBase)` → `jj -R $cardWorkspaceRoot workspace update-stale` を実行。
  8. 更新後の `<W_c>` の `commit_id` と `opId`、`newBaseChangeId: latestBase`、`pubspecChanged` を返す。

### 3.5 プラン一括 Squash の事前安全検査と非対話圧縮操作（`[D-1808]`）

`PT-01` §5.1 / §5.2 の実測結果に基づき、2 段階の直列化ドライバ操作を提供する:

1. **事前検査＆プレビュー生成（`preflightPlanSquashLocked`、履歴改変ゼロ）**:
   - 入力: `planChangeIds`（プラン所属カード群の `workingChangeId` + `integrationMergeChangeId` + `finalizerChangeId` の重複排除リスト $P$、`validJjChangeIdPattern` 検証済み）。
   - 本流 `@` をスナップショットし `precheckOpId` と `@` 情報（`wcChangeId`, `wcConflict`）を取得。`wcConflict == true` なら `ECONFLICT: PLAN_SQUASH_UNSAFE_RANGE`（理由: 本流 `@` に未解決競合あり）。
   - `<knownUnion>` = `change_id(p1) | change_id(p2) | ...`（本流履歴 `(::@- ~ root())` 内に実在するコミット集合を解決。divergent change があれば拒否）。
   - `<planTip>`: `heads(<knownUnion>)` を評価。結果が **ちょうど 1 コミット** でなければ `ECONFLICT: PLAN_SQUASH_UNSAFE_RANGE`（未統合ブランチ分裂または対象 0 件）。
   - `<C_base>`: `roots(parents(<knownUnion>) ~ (<knownUnion>))` を評価。結果が **ちょうど 1 コミット**（`root()` を含む場合はその commit ID）でなければ `ECONFLICT: PLAN_SQUASH_UNSAFE_RANGE`。
   - **ガード①（範囲内プラン外コミット混入検査、`PT-01` §5.2）**:
     - revset: `((commit_id($cBaseCommitId)::change_id($planTipChangeId)) ~ commit_id($cBaseCommitId)) ~ ($knownUnion)`
     - 1 件でも返った場合、プラン期間中に無関係な本流コミットが混入しているため `ECONFLICT: PLAN_SQUASH_UNSAFE_RANGE`（混入コミット一覧を `details['unrelatedCommits']` に格納）で拒否。
   - **ガード②（中間／先端コミットからの外部分岐検査、`PT-01` §5.2 強化版）**:
     - 中間外部分岐 revset: `children(((commit_id($cBaseCommitId)::change_id($planTipChangeId)) ~ commit_id($cBaseCommitId)) ~ change_id($planTipChangeId)) ~ (((commit_id($cBaseCommitId)::change_id($planTipChangeId)) ~ commit_id($cBaseCommitId)) | @)` が 0 件であること。
     - 先端直上の別コミット検査: `children(change_id($planTipChangeId)) ~ @` が 0 件（すなわち `<planTip>` が現在の確定本流先端 `@-` であり、後続の別プラン確定コミットがまだ上に積まれていないこと）。1 件でもあれば `ECONFLICT: PLAN_SQUASH_UNSAFE_RANGE`（`details['externalChildCommits']`）で拒否。
   - 範囲内全コミットに `conflict == true` が 0 件であることを確認。
   - `<C_base>` から `<planTip>` までの `gitDiff` / `diffSummary` と対象コミット一覧、`precheckOpId`、`cBaseCommitId`、`planTipChangeId` を `PlanSquashPreflight` として返す。

2. **承認通過後の圧縮実行（`executePlanSquashLocked`）**:
   - 入力: `expectedPrecheckOpId`（または再検査用の `planChangeIds`）、`commitMessage`、`relStatusMdPath`（例: `docs/plan_.../90_status.md`）、`statusMdUpdater`（`String Function(String currentContent, String squashedChangeId)` コールバック）。
   - **状態失効（Stale State）再検証**:
     - 人間の承認待機中に別カード統合や手動コミットが走った可能性に備え、再度 `preflightPlanSquashLocked` と同一の `<C_base>`・`<planTip>`・ガード①・ガード②を再実行する。`<C_base>` または `<planTip>` が承認前プレビューから変化していた場合は履歴無改変で `ECONFLICT: PLAN_SQUASH_STALE_STATE` を返す。
     - また `@` に `<relStatusMdPath>` の未確定人間編集があるか `jj diff --summary -r @ -- <relStatusMdPath>` で検査し、非空なら人間編集保護のため `ECONFLICT: MAINLINE_WORKING_COPY_CONFLICT` で拒否する。
   - `preSquashOpId` と本流 `@` の `wcChangeId` を記録し、以下のコマンド列を実行（途中いずれかのステップが失敗または `conflict == true` を生じた場合は即 `jj op restore $preSquashOpId` で完全ロールバックする）:
     1. `jj new --no-edit $cBaseCommitId -m "$commitMessage"` で `<C_base>` 直上に単一親の圧縮先コミット `<C_target>` を生成し、`children(commit_id($cBaseCommitId)) ~ ($knownUnion | change_id($wcChangeId))` から不変 `squashedChangeId` を取得する。
     2. `jj squash --from "(commit_id($cBaseCommitId)::change_id($planTipChangeId)) ~ commit_id($cBaseCommitId)" --into change_id($squashedChangeId) -u` で多親マージを含む範囲全変更を `<C_target>` へ一括圧縮（元コミット群は自動 abandon）。
     3. **必須（`@` 落下罠の防止、`PT-01` §5.1 Step 4）**: `jj rebase -s change_id($wcChangeId) -d change_id($squashedChangeId)` を実行し、本流 `@`（空でも人間の未確定編集 `H` 付きでも）を `<C_target>` の直上へ乗せ直す。
     4. **`90_status.md` への不変 `squashedChangeId` 整合記録（SHA-1 自己参照矛盾の排除）**:
        - 本流ディスク上の `<relStatusMdPath>` が存在する場合、`statusMdUpdater(currentContent, squashedChangeId)` で `統合手段` / `圧縮後 changeId`（および元カード `changeId` リスト）を更新して書き出し、パス限定の `jj squash --from @ --into change_id($squashedChangeId) -u -- <relStatusMdPath>` で `<C_target>` にのみ折り込む（`@` 内の他ファイル `human_wip.txt` 等は一切触らない。また `<C_target>` の 40 文字 SHA を `90_status.md` 内に書かないため SHA-1 循環が起きない）。
     5. `<C_target>` と `@` の双方が `conflict == false` かつ `<C_target>` が単一親であることを検証し、`<C_target>` の最終 40 文字 `commit_id`（`squashedCommitId`）と現在 `opId` を返す。

### 3.6 `JjDriver.diffForTask` の WS アーカイブ後・プラン一括 Squash 後フォールバック（`[D-1805]`, `[D-1808]`）

現行 `JjDriver.diffForTask({required StackedTaskNode taskNode})`（`jj_driver.dart` L688–700）は無条件に `repositoryPath: taskNode.workspaceRoot` で `rev: '@'` を参照するため、`REQ-06` で `ws-card-<cardId>` が自動アーカイブ削除された完了カードに対して既存の `POST /api/diff` / `_fm_agent_os/jj_diff` / `focusTask` を呼ぶと失敗する。これを以下の非破壊フォールバックで解決する:

1. `taskNode.workspaceRoot.trim().isNotEmpty && Directory(taskNode.workspaceRoot).existsSync()` の場合:
   - 従来どおり `diff(rev: '@', forceIgnoreWorkingCopy: true, repositoryPath: taskNode.workspaceRoot)` を実行する（後方互換 100% 維持）。
2. `taskNode.workspaceRoot` が空またはディスク上に存在しない場合（アーカイブ済み WS）:
   - メインリポジトリ（`repositoryPath: null` = `workspaceHostRoot`）に対し `forceIgnoreWorkingCopy: true` で履歴上の差分を取得する:
     - まず `validJjChangeIdPattern.hasMatch(taskNode.workingChangeId)`（§1.1 の `toStackedTaskNode()` により未 Squash 時は元 `<W_c>`、一括 Squash 後は `<squashedChangeId>` が投影されている）であれば `diff(rev: 'change_id(${taskNode.workingChangeId})', forceIgnoreWorkingCopy: true)` を試行する。
     - 上記が未検出（`ENOENT` / `JJ_COMMAND_FAILED`）かつ `taskNode.commitId.trim().isNotEmpty` の場合は `diff(rev: taskNode.commitId.trim(), forceIgnoreWorkingCopy: true)` へフォールバックする。

---

## 4. 失敗時・状態失効時の振る舞いと検証手順（`REQ-01`, `REQ-02`, `REQ-05` ドライバ層）

1. **失敗時ロールバック保証**:
   - `integrateCardIntoMainlineLocked` および `executePlanSquashLocked` は、操作開始直前の `preOpId` を必ず捕捉し、競合検知または任意の `JjCliException` 発生時に `jj op restore <preOpId>` で本流 `@`・`@` 上の未確定ファイル・履歴グラフを操作前とビット単位で同一の状態へ復元する。
2. **単体・実機検証手順（`E1` / `E3`）**:
   - `packages/agent_drivers/test/board_card_markdown_codec_test.dart`（および `packages/agent_domain/test/`）: 新規 12 属性のラウンドトリップ、旧版 Frontmatter（新規キー欠落）からの既定値デコード、自己依存 `validate()` 拒否、`parseAoDevHeader()` 正規化、`isPostApprovalIntegrationEscalation` による統合復帰 `conflict | needsInput | blocked -> done` 許可と未承認 `conflict` / `blocked` の SoD 拒否テスト。
   - `packages/agent_drivers/test/jj_mainline_merge_ops_test.dart`（実 `jj 0.48.0` 一時リポジトリ使用）:
     - 1a FF マージ＋中間 `empty` 0 件検証、1b 2 親並列マージ＋`jj new <M>` 後の単一親空 `@`＋`resolveNonDestructiveBaseChangeId` の 2 親 `@` 保護検証、1c 人間未確定 `@` (`H`) 維持マージ検証（**本流 `@` が非空 `H` の状態でルートカードを新規起票し、そのまま変更を加えて `done` にしたケース、および万一 `H -> W_c` 親子関係がある状態でも `jj rebase -r` により循環エラーなしで `<mainBase> -> <W_c> -> H(@)` へ統合される検証を含む**）、1d 冪等 revset（`root()` 誤マッチ 0 件）検証、空カード `skippedEmpty` 検証。
     - 同一行競合時のパターン B-1（本流 `conflict == false` 無傷、`ws-card-*` 側のみコンフリクトマーカー展開）と、人間未確定 `H` 単独競合時の無傷復元（`MAINLINE_WORKING_COPY_CONFLICT`）の分離検証。
     - 多親マージを含むプラン履歴に対するガード①（無関係コミット混入拒否）・ガード②（外部分岐拒否）・承認後 1 コミット `squash` 後の `@` 直上維持＆ツリー一致（`<planTip>` と `diff` 0 件、ただし `90_status.md` メタデータ行のみ期待差分）検証、および `ws-card-*` 削除後・一括 `squash` 後の `JjDriver.diffForTask` フォールバック取得検証。
