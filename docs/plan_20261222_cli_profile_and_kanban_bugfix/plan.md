# plan.md — CLI プロファイル転送 & Kanban App 不具合修正

- **区分**: Light（既存仕様・挙動の不具合修正と UI 整理。新規依存・外部 API・アーキテクチャ変更なし）
- **進捗正本**: [90_status.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261222_cli_profile_and_kanban_bugfix/90_status.md)
- **環境宣言**: [env_manifest.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261222_cli_profile_and_kanban_bugfix/env_manifest.md)
- **対象基準版**: `e0bfac1`（`ring1 step4 growth service`）
- **worklog**: `disabled`（判断経緯・変更履歴は本ファイル第 7 節へ記録）

---

## 1. 目的・背景

`e0bfac1` 時点で報告された 4 件の CLI / Kanban App 不具合・改善を、既存 DAG 制約（`E3-4` / `E3-6`）を守った最小変更で解消する。

1. **REQ-01（CLI プロファイル引数未実装・Usage ズレ）**:
   - `agent_os_daemon`（`packages/agent_acp/bin/agent_os_daemon.dart`）および `ContextInspectSubcommand`（`packages/agent_acp/lib/src/cli/context_inspect_subcommand.dart`）は `ServiceProfileResolver` で `--profile` / `--enable-service` / `--disable-service` / `--no-kanban` を受理しているが、ランチャー側の `AcpCliRunner`（`packages/agent_acp/lib/src/cli/acp_cli_runner.dart`）と `KanbanCliRunner`（`packages/agent_workbench/lib/src/kanban_cli_runner.dart`）に同フラグが登録・転送されていない。
   - `AcpCliRunner` 内の `context inspect` 用 Usage / ヘルプ文字列（`acp_cli_runner.dart:"Usage: acp_cli_client context inspect"` 等）が `ContextInspectSubcommand` 側の定義（`[--profile full|coding|core] [--enable-service <id>] [--disable-service <id>] [--no-kanban]` を含む）と乖離している。
2. **REQ-02（`review` 遷移時に自動レビュー開始ボタン待ちになる問題）**:
   - **なぜこの状態があるのか（原因）**: 状態遷移後の自動ディスパッチを担う `AutoDispatchTransitionSubscriber`（`packages/agent_kanban/lib/src/ledger/board_transition_pipeline.dart`）には `ready` / rework `in_progress` / `paused -> in_progress` の分岐しかなく、`toState == BoardCardState.review` の分岐がない。現在は `BoardImplementationRunner._finalizeImplementationOutcome` だけが直呼び出しで `onEnqueueReviewDispatch(cardId)` を呼んでおり、Bot の `kanban_board_transition`・人間の `board_transition`・`TaskBoundTurnRunner`（`finishBoundTaskTurn`）経由の `review` 遷移では自動レビューがキューに積まれない。
   - さらに `BoardImplementationRunner` が `onEnqueueReviewDispatch(cardId)` を呼ぶ時点では `_activeCardIds` に実装実行中の `cardId` がまだ残っているため、キュー積み直後に `_activeReviewCardIds` は空のままになり、UI 上で手動「レビュー開始」ボタンが一瞬表示されるタイミング差が発生する（`packages/agent_workbench/web/js/05_pane_right_kanban.js` の `!activeReviewCardIds.has(cid)` 判定）。
3. **REQ-03（`Blocked` / `needs_input` 等で担当者変更してもリトライ実行者が旧担当者のまま）**:
   - カード編集保存（`/api/board/update` → `board_crud_rpc_handlers.dart` → `card_crud_service.dart`）では `assigneePersonaId` は正しく永続化される。
   - しかし `resolveCardResumeTarget`（`packages/agent_kanban/lib/src/ledger/card_resume_target_resolver.dart`）が、`pendingInput.sessionKey` の owner（`pendingPersona`）を常に最優先して返すため、非レビュー再開（`!contextId.endsWith(':review')`）であっても `card.assigneePersonaId` の変更が反映されない。
4. **REQ-04（グループチャット上部の bot 名簿削除）**:
   - 3 ペイン表示では左ペイン Bot リストで十分なため、チャット領域を圧迫している `#group-participants-bar`（HTML / JS 描画・呼び出し / 専用 CSS / 埋め込み資産 / UI アンカーテスト）を削除する。

---

## 2. 代表操作と成功結果

| 対象 | 代表操作 | 成功結果 |
| --- | --- | --- |
| REQ-01 | `acp_cli_client` / `acp_kanban_app` に `--profile coding`・`--enable-service` / `--disable-service`・`--no-kanban`（順序付き）や不正値、`--help` を渡す | 正常値は左から右の last-write-wins 順序を保ったまま子 `agent_os_daemon` へ転送される。不正値は exit code `64` で失敗する。`acp_cli_client --help` と `context inspect` Usage が `ContextInspectSubcommand` と一致する |
| REQ-02 | `reviewerPersonaId` を持つカードが `coordinator.transitionCard(..., toState: review)`（実装完了・Bot 遷移・人間遷移）で `review` に遷移する | 遷移経路にかかわらず `BoardTransitionPipeline` から 1 回だけ `enqueueReviewDispatch(cardId)` が呼ばれ、手動ボタンを押さずに自動レビューが開始される |
| REQ-03 | 実装セッションで `needs_input` に停止したカードの `assigneePersonaId` を `alice` → `bob` に変更し、回答 / 「続けて」で再開する | `resolveCardResumeTarget` が `bob` を返し、`bob` のセッションで実行される（`bob` の既存スナップショットがない場合は新規セッションを作成し、カード情報を含むプロンプトで継続する）。`:review` 再開時は従来通り `pendingPersona` / `reviewerPersonaId` 優先を維持する |
| REQ-04 | Kanban App を開きグループチャットタブへ切り替える | `#group-participants-bar` が DOM に存在せず、左ペイン Bot リスト・`@mention` 候補・`#group-controls-bar`・`#single-chat-header`・チャット内ストリーム表示は従来通り動作する |

---

## 3. 範囲 / 対象外

### 今回実装
- `AcpCliRunner` と `KanbanCliRunner` へのプロファイルフラグ登録・バリデーション・順序保持転送、`context inspect` Usage 文字列同期（`agent_wire` 無変更）
- `AutoDispatchTransitionSubscriber` への `toState == BoardCardState.review` 自動レビューエンキュー一本化と、`BoardImplementationRunner` 直呼び出し整理、`BoardEventBusRunner.enqueueReviewDispatch` の二重エンキュー抑止
- `resolveCardResumeTarget` の非レビュー再開時 `assigneePersonaId` 優先化と、`executeResumeAfterAnswer` で新担当者セッションが未復元（新規作成）時のカード文脈補完
- `#group-participants-bar` の HTML / JS / CSS / UI テスト / 埋め込み資産（`kanban_ui_assets.dart`）削除

### 対象外 / 後続移管
- **対象外（REQ-02）: `restoreAndReconcile` での未着手 `review` カード自動再エンキュー**
  - 理由: 既存 `BoardRestoreReconciler` / `BoardCoordinator.restoreAndReconcile` は起動時に `ready` カードのみ再ディスパッチする設計であり、未着手 `review` カードを起動直後に一斉再エンキューすると意図しない LLM コスト消費や人間の確認待ちレビューの勝手な実行を招くため、今回は対象外とする。
- **対象外（REQ-02）: UI でのキュー待ち状態表示（`queuedReviewCardIds` 等の新設）**
  - 理由: Wire/API 契約の拡張を伴い Light の最小修正範囲を超える。今回はバックエンド側のエンキュー一本化と二重抑止のみを実施する。
- **対象外（REQ-01）: `agent_wire` へのプロファイル解析ロジック移設**
  - 理由: `E3-4`（`agent_workbench` の Pure-Wire 境界）および `E3-6` Check 3（`agent_wire/lib/` に `kanban` 文字列禁止）を維持するため、`agent_wire` は変更しない（案 A を採用）。
- **対象外（REQ-04）: 左ペイン Bot リスト、`@mention` 候補、チャット内ストリーム、`#group-controls-bar`、`#single-chat-header`、共通クラス `.chat-subbar` の変更**

---

## 4. 要求と受け入れ条件

| ID | 要求・根拠 | 受け入れ条件 | 確認方法 | Evidence class |
| --- | --- | --- | --- | --- |
| REQ-01 | `AcpCliRunner`・`KanbanCliRunner` で `--profile` / `--enable-service` / `--disable-service` / `--no-kanban` を受理して子デーモンへ転送し、`context inspect` Usage を同期する。根拠: ユーザー依頼 1、DAG 制約 `E3-4` / `E3-6` | 1. 両ランナーの `buildArgParser()` が 4 フラグを受理する。<br>2. `--profile` / `--enable-service` / `--disable-service` / `--no-kanban` が `extraDaemonArgs` 経由で左から右の順序を保って子デーモンへ転送される。<br>3. 不正値（未知プロファイル・未知サービス ID・空値・値欠落）は exit code `64` を返す。<br>4. `AcpCliRunner` の `context inspect` Usage / `--help` 出力が `ContextInspectSubcommand` と一致する。<br>5. `agent_wire/lib/` は無変更（`kanban` 文字列 0 件）かつ `agent_workbench` は engine 非依存を維持する。 | `agent_acp` / `agent_workbench` のユニットテスト追加・実行 + `dart analyze` +  purity テスト（`E3-4`/`E3-6`） | E1 |
| REQ-02 | `review` 遷移時に経路を問わず自動でレビューがエンキューされるようにする。根拠: ユーザー依頼 2、`board_transition_pipeline.dart` 欠落 | 1. `AutoDispatchTransitionSubscriber` が `toState == BoardCardState.review`（かつ `reviewerPersonaId` 非空・`pendingInput == null`・未実行/未キュー）で `enqueueReviewDispatch(cardId)` を 1 回呼ぶ。<br>2. 実装完了経由（`BoardImplementationRunner`）・人間/Bot の `transitionCard(..., toState: review)` 経由のいずれでも自動レビューが開始される。<br>3. `BoardImplementationRunner` からの直呼び出しを除去し二重エンキューされない。<br>4. `BoardEventBusRunner.enqueueReviewDispatch` が同一カードの重複 review エンキューを抑止する。<br>5. `restoreAndReconcile` で `review` カードは自動再エンキューされない。 | `agent_kanban` の `board_transition_pipeline_and_approval_audit_test.dart` と `board_step_limit_resume_and_auto_review_test.dart` の追加・実行 | E1 |
| REQ-03 | `needs_input` 等で `assigneePersonaId` を変更後に回答 / リトライすると、新担当者で実行される。根拠: ユーザー依頼 3、`card_resume_target_resolver.dart` の優先順位不具合 | 1. `!contextId.endsWith(':review')` かつ `card.assigneePersonaId` が非空の場合、`resolveCardResumeTarget` は `pendingInput.sessionKey` の旧 owner より `card.assigneePersonaId` を優先して返す。<br>2. `contextId.endsWith(':review')` の場合は従来通り `pendingPersona`（なければ `reviewerPersonaId` → `assigneePersonaId` → `'default'`）優先（`[D-1508]`）を維持する。<br>3. `!isReviewResume` で **旧 `pendingPersona` と `resumeTarget.personaId` が異なる場合（担当者交代）または `!openRes.value!.restored` の場合**、エラーなく新担当者セッションで実行され、カードの目的・AC・ワークスペース文脈と人間の回答を含むプロンプトで実行される。<br>4. 担当者交代がない通常の `restored: true` および `:review` 再開時は従来プロンプトを維持し、`implementedByPersonaIds` の SoD 不変履歴が維持される。 | `agent_kanban` のユニットテスト（`card_resume_target_resolver` 優先順位・`:review` 回帰・担当者変更後／再交代後の再開実行）追加・実行 | E1 |
| REQ-04 | グループチャット上部の bot 名簿 `#group-participants-bar` を削除する。根拠: ユーザー依頼 4 | 1. `index.html` に `#group-participants-bar` が存在しない。<br>2. `04_pane_center_chat.js` に `renderGroupParticipantsBar` 定義・呼び出しおよび `group-participants-bar` 参照がない。<br>3. `styles.css` から `.group-participant-chip*` / `.chip-model-label` / `.chip-status-label` が削除され、`.chat-subbar` は維持される。<br>4. `embed_web_assets.dart` 再生成後の `kanban_ui_assets.dart` に同識別子がない。<br>5. 左ペイン Bot リスト・`@mention` 候補・`#group-controls-bar`・`#single-chat-header`・チャットストリームは維持され、`kanban_workbench_ui_test.dart` が通過する。 | `embed_web_assets.dart` 実行 + `git grep` 残存確認 + `agent_workbench` UI テスト・`dart analyze` | E1 / E3 |

---

## 5. 設計・変更方法

### D-2601: CLI プロファイル引数の登録・検証・順序保持転送（REQ-01）
- **方針**: `agent_wire` には一切触れず（案 A）、`agent_acp` と `agent_workbench` の最小変更で対応する。
- **`packages/agent_acp/lib/src/cli/acp_cli_runner.dart`**:
  - `buildArgParser()` に `ServiceProfileResolver.addProfileFlags(parser)` を接続し、既存の重複 `--no-kanban` 登録を削除する。
  - `run(args)` で `ServiceProfileResolver.resolveFromArgs(args)` を実行し、`FormatException` は `Argument error: ...` を stderr に出して exit code `64` で終了する。
  - `resolveDaemonLaunch(...)` に `List<String> profileArgs = const <String>[]` を追加し、`extraDaemonArgs` へ転送する（既存の `noKanban` 引数は互換のため残すが、`profileArgs` が渡された場合は二重出力しない）。
  - **順序保持**: `args` を先頭から走査（`--` で停止）して `--profile` / `--profile=...` / `--enable-service` / `--enable-service=...` / `--disable-service` / `--disable-service=...` / `--no-kanban` を出現順にそのまま抽出して `profileArgs` に渡す。これにより `ServiceProfileResolver` の左から右の last-write-wins 意味論が子デーモン起動時も保たれる。
  - L260 および L280 の `context inspect` Usage / ヘルプ文字列を `ContextInspectSubcommand`（`[--profile full|coding|core] [--enable-service <id>] [--disable-service <id>] [--no-kanban]` を含む）と一致させる。
- **`packages/agent_workbench/lib/src/kanban_cli_runner.dart`**:
  - Pure-Wire 境界（`E3-4`）を保つため `agent_acp` を import せず、`buildArgParser()` に `--profile`（`defaultsTo: 'full'`）・`--enable-service`（`addMultiOption`, `splitCommas: false`）・`--disable-service`（`addMultiOption`, `splitCommas: false`）・`--no-kanban`（`addFlag`, `negatable: false`）を登録する。
  - `run(args)` 内に軽量な順序付き走査ヘルパーを置き、許可プロファイル（`full`, `coding`, `core`）と許可サービス ID（`kanban`, `shared_board`, `observer`, `growth`）を検証（不正・空・値欠落は exit code `64`）しつつ、出現順の `profileArgs` を抽出して `resolveDaemonLaunch(..., profileArgs: profileArgs)` → `SharedDaemonLauncher.resolve(extraDaemonArgs: ...)` へ転送する。
- **失敗時 / 互換性**:
  - 既存の `resolveDaemonLaunch(noKanban: true)` 呼び出し（テスト含む）は後方互換を維持する。
  - 未知フラグ値や `--profile` 末尾の値欠落はデーモンを起動せずに exit code `64` で即終了する。

### D-2602: `review` 遷移時の自動レビューエンキュー一本化（REQ-02）
- **`packages/agent_kanban/lib/src/ledger/board_transition_pipeline.dart`**:
  - `AutoDispatchTransitionSubscriber` に以下のオプション引数を追加する（既存コンストラクタ呼び出し互換またはデフォルト null / 明示配線。全呼び出し箇所を同期）:
    - `enqueueReviewDispatch`: `void Function(String cardId)?`（または `Future<BoardCard?> Function(String cardId)?`）
    - `isCardReviewActive`: `bool Function(String cardId)?`
    - `isCardQueued`: `bool Function(String cardId)?`
  - `onTransitionCommitted` 内のガード構造を整理する:
    - 先頭の `assigneePersonaId == null` 早期 return を、`review` 遷移時には **適用しない**（`reviewerPersonaId` が設定されていれば `assigneePersonaId` が空でもレビューを開始できるようにする）。
    - `if (!hasActorSessionManager()) return;`
    - **実装自動ディスパッチ**（`assigneePersonaId != null` 時）: 既存の `ready` / `wasRework && inProgress` / `paused -> inProgress` を維持。
    - **レビュー自動ディスパッチ**: `committed.toState == BoardCardState.review` かつ `committed.card.reviewerPersonaId?.trim().isNotEmpty == true` かつ `committed.card.pendingInput == null` かつ `!(isCardReviewActive?.call(cardId) ?? false)` かつ `!(isCardQueued?.call(cardId) ?? false)` の場合に `enqueueReviewDispatch?.call(cardId)` を呼ぶ。
- **`packages/agent_kanban/lib/src/ledger/board_coordinator.dart`**:
  - `AutoDispatchTransitionSubscriber` 配線時に `enqueueReviewDispatch: (cardId) => eventBus.enqueueReviewDispatch(cardId)`（`unawaited` 扱いで同期登録）、`isCardReviewActive: eventBus.isCardReviewActive`、`isCardQueued: eventBus.isCardQueued` を渡す。
- **`packages/agent_kanban/lib/src/runner/board_implementation_runner.dart`**:
  - `_finalizeImplementationOutcome` 末尾の直呼び出し `onEnqueueReviewDispatch(cardId)` を削除する（`coordinator.transitionCard(..., toState: BoardCardState.review)` 後の `transitionPipeline.dispatch` で必ず発火するため二重エンキューを回避）。
  - `onEnqueueReviewDispatch` フィールド自体は既存テストや呼び出し元の影響範囲を最小にするため削除または optional 化を検討する（実利用箇所は `board_event_bus_runner.dart` 1 箇所のみのため、テストへの影響を確認して不要なら削除・必要なら未使用維持はせず整理する）。
- **`packages/agent_kanban/lib/src/runner/board_event_bus_runner.dart`**:
  - `enqueueReviewDispatch(String cardId, {bool wait = false})` で、`!wait` かつすでに同カードが review で実行中（`_activeReviewCardIds.contains(cardId)`）または `_queuedCardEvents` に `kind == _BoardDispatchKind.review && task.cardId == cardId` が存在する場合は二重追加せず早期 return する（`wait == true` の明示待機呼び出しは完了通知の整合性を壊さないため既存挙動を維持、ただし `_queuedCardEvents` の重複チェック時は注意）。
- **失敗時 / 状態失効後の扱い**:
  - `transitionCard` が `toState: review` の永続化に失敗した場合（`!res.ok`）、`transitionPipeline.dispatch` は呼ばれないため誤エンキューは起きない。
  - エンキュー後にカード状態が変わっていた場合は `BoardReviewRunner.executeReview` 冒頭で `card.state != BoardCardState.review` を再検証して安全に no-op 終了する。
  - `BoardImplementationRunner` が `transitionCard` 内でエンキューした直後は `_activeCardIds` に実装実行中の `cardId` がまだ含まれるが、`_pumpEventBus` は `skipped` へ退避し、実装 runner の `finally` で `_activeCardIds.remove(cardId)` された直後に再度 `_pumpEventBus()` が自動起動するため（`board_event_bus_runner.dart:399-400`）、レビューは確実に開始される。
  - `restoreAndReconcile` では `review` カードを自動再エンキューしない（対象外として明記）。

### D-2603: 非レビュー `needs_input` 再開時の新担当者優先と文脈補完（REQ-03）
- **`packages/agent_kanban/lib/src/ledger/card_resume_target_resolver.dart`**:
  - `isReviewResume = contextId.endsWith(':review')` を先に判定する。
  - `normalizedHome != null` 分岐の優先順位を以下に確定する:
    1. `isReviewResume == true`: 従来通り `pendingPersona`（非空時）→ `card.reviewerPersonaId`（非空時）→ `card.assigneePersonaId`（非空時）→ `'default'`（`[D-1508]` 維持）。
    2. `isReviewResume == false`: `card.assigneePersonaId`（非空時）→ `pendingPersona`（非空時）→ `'default'`。
  - Mode A（`agentHomeDir == null`）は従来通り `'mode_a'`。
- **`packages/agent_kanban/lib/src/runner/board_implementation_runner.dart`（`executeResumeAfterAnswer`）**:
  - 確認済みの既存挙動: `ActorSessionManager.openOrRestoreSession(..., resume: true)`（`packages/agent_runtime/lib/src/actor_session_manager.dart:357-387`）は、`SessionKey(newPersonaId, 'card:<id>')` のスナップショットが存在しない（`SESSION_SNAPSHOT_NOT_FOUND`）場合、エラーにせず新規セッション（`restored: false`, `session.isSuspended == false`）を生成して成功を返す。
  - 一方、`alice → bob → alice → bob` のように担当者交代を経た場合、新担当者 `bob` の古いスナップショットが残っていると `restored: true` が返り、`!openRes.value!.restored` だけでは直近の停止・変更文脈を補完できない（`RV-001`）。
  - そこで `!isReviewResume` において、**旧 `pendingPersona` と `resumeTarget.personaId` が異なる場合（担当者交代）または `!openRes.value!.restored` の場合** は、`KanbanPrompts.buildCardImplementationPrompt(card: card, isExternalRepo: isExternalRepo)` をベースにし、末尾へ `[Human Guidance / Resume]` セクション（`selectedOption` / `answerText`）を連結して送信する（`pendingInput` は `prepareCardAnswer` 時にクリアされるため、交代有無または旧 `pendingPersona` は `CardResumeTarget` 等で `executeResumeAfterAnswer` へ引き渡す）。
  - `!isReviewResume` で担当者交代がない通常の `restored: true` および `:review` 再開時は従来プロンプトをそのまま維持する。
- **不変条件 / 失敗時**:
  - `implementedByPersonaIds` は append-only の SoD 履歴として維持し、担当者変更でも既存エントリは消さない。
  - `openOrRestoreSession` が `SESSION_SNAPSHOT_NOT_FOUND` 以外のエラーで失敗した場合は従来通り `ledger.recordRunFailure` / `reviewRunner.recordReviewErrorFallback` へフォールバックする。

### D-2604: `#group-participants-bar` の完全削除と埋め込み資産再生成（REQ-04）
- 機械検索（`git grep -n "group-participants-bar\|renderGroupParticipantsBar\|group-participant-chip\|chip-model-label\|chip-status-label\|group-subbar" packages/agent_workbench/`）で確認済みの全ヒット箇所:
  - **実装側（`web/`・`lib/`）**:
    - `packages/agent_workbench/web/index.html` L101: `<div id="group-participants-bar" class="chat-subbar group-subbar hidden" aria-label="Group Participants"></div>` を削除。
    - `packages/agent_workbench/web/js/04_pane_center_chat.js`:
      - L163-165: `if (activeChatMode === 'group') { renderGroupParticipantsBar(); }` を削除。
      - L586: `const groupBar = document.getElementById('group-participants-bar');` を削除。
      - L599: `if (groupBar) groupBar.classList.toggle('hidden', activeChatMode !== 'group');` を削除。
      - L625: `renderGroupParticipantsBar();` を削除。
      - L687-748: `function renderGroupParticipantsBar() { ... }` 本体を削除。
      - コメント L584 `// Single header vs Group participants bar` を整理。
    - `packages/agent_workbench/web/styles.css`:
      - L430-444: `.group-participant-chip`, `.group-participant-chip.is-speaking` を削除。
      - L1157-1172: `.group-participant-chip.is-active-turn`, `.chip-model-label`, `.chip-status-label` を削除。
      - 共通クラス `.chat-subbar` および `#single-chat-header`, `#group-controls-bar` 関連スタイルは維持する。
    - `packages/agent_workbench/lib/src/kanban_ui_assets.dart`: 手編集せず `dart run packages/agent_workbench/tool/embed_web_assets.dart` で再生成する（上記 3 ファイル分の埋め込みヒットがすべて解消される）。
  - **テスト側（`test/`）**:
    - `packages/agent_workbench/test/kanban_workbench_ui_test.dart` L647: `'id="group-participants-bar"'` アンカー期待を削除（必要に応じて `isNot(contains('id="group-participants-bar"'))` へ置換可）。
  - 備考: `packages/agent_workbench/web/js/04_pane_center_chat.js` 以外の JS/Dart ファイルに上記シンボルの参照はないことを確認済み。

### 変更対象ファイル一覧

| ファイル | 関連 REQ / 設計 ID | 変更概要 |
| --- | --- | --- |
| `packages/agent_acp/lib/src/cli/acp_cli_runner.dart` | REQ-01 / `[D-2601]` | `ServiceProfileResolver` 接続、順序保持転送、Usage 文字列同期 |
| `packages/agent_workbench/lib/src/kanban_cli_runner.dart` | REQ-01 / `[D-2601]` | 4 フラグ登録・検証・順序保持転送（Pure-Wire 維持） |
| `packages/agent_kanban/lib/src/ledger/board_transition_pipeline.dart` | REQ-02 / `[D-2602]` | `AutoDispatchTransitionSubscriber` に `review` 分岐追加 |
| `packages/agent_kanban/lib/src/ledger/board_coordinator.dart` | REQ-02 / `[D-2602]` | `AutoDispatchTransitionSubscriber` への review コールバック配線 |
| `packages/agent_kanban/lib/src/runner/board_event_bus_runner.dart` | REQ-02 / `[D-2602]` | `enqueueReviewDispatch` の重複エンキュー抑止 |
| `packages/agent_kanban/lib/src/runner/board_implementation_runner.dart` | REQ-02, REQ-03 / `[D-2602]`, `[D-2603]` | 直呼び出し除去、`!restored` 時のカード実装文脈補完 |
| `packages/agent_kanban/lib/src/ledger/card_resume_target_resolver.dart` | REQ-03 / `[D-2603]` | 非レビュー再開時に `card.assigneePersonaId` を優先 |
| `packages/agent_workbench/web/index.html` | REQ-04 / `[D-2604]` | `#group-participants-bar` 要素削除 |
| `packages/agent_workbench/web/js/04_pane_center_chat.js` | REQ-04 / `[D-2604]` | `renderGroupParticipantsBar` と呼び出し箇所削除 |
| `packages/agent_workbench/web/styles.css` | REQ-04 / `[D-2604]` | `.group-participant-chip*`, `.chip-model-label`, `.chip-status-label` 削除 |
| `packages/agent_workbench/lib/src/kanban_ui_assets.dart` | REQ-04 / `[D-2604]` | `embed_web_assets.dart` による再生成 |
| `packages/agent_workbench/test/kanban_workbench_ui_test.dart` | REQ-04 / `[D-2604]` | `#group-participants-bar` アンカー検査更新 |
| `packages/agent_acp/test/...`（新規または既存テスト追記） | REQ-01 / `[D-2601]` | `AcpCliRunner` プロファイル転送・Usage 同期・exit 64 テスト |
| `packages/agent_workbench/test/...`（新規または既存テスト追記） | REQ-01 / `[D-2601]` | `KanbanCliRunner` プロファイル転送・順序保持・exit 64 テスト |
| `packages/agent_kanban/test/board_transition_pipeline_and_approval_audit_test.dart` | REQ-02 / `[D-2602]` | `AutoDispatchTransitionSubscriber` の `review` 分岐テスト |
| `packages/agent_kanban/test/board_step_limit_resume_and_auto_review_test.dart` | REQ-02, REQ-03 / `[D-2602]`, `[D-2603]` | 経路別自動レビュー開始・二重抑止・担当者変更後再開テスト |

---

## 6. 確認手順

1. **Web 埋め込み資産の再生成（REQ-04）**:
   ```powershell
   dart run packages/agent_workbench/tool/embed_web_assets.dart
   ```
   - 実行後、`git grep -n "group-participants-bar\|renderGroupParticipantsBar\|group-participant-chip\|chip-model-label\|chip-status-label\|group-subbar" packages/agent_workbench/` で、テストの否定アサーション（追加した場合）以外にヒット 0 件であることを確認する。
2. **DAG / Pure-Wire 制約チェック（REQ-01）**:
   ```powershell
   git diff --stat packages/agent_wire/
   ```
   - 差分が空であること。また purity テスト（`stage3_architecture_and_purity_test.dart` 等）を実行して `E3-4` / `E3-6` が緑であることを確認する。
3. **対象パッケージの静的解析**:
   ```powershell
   dart analyze packages/agent_acp packages/agent_kanban packages/agent_workbench
   ```
   - 新規エラー・警告がないこと。
4. **ユニット / 結合テスト実行**:
   ```powershell
   dart test packages/agent_acp/test/service_profile_resolver_test.dart packages/agent_acp/test/cli_context_inspect_and_bot_commands_test.dart packages/agent_acp/test/stage3_architecture_and_purity_test.dart packages/agent_acp/test/acp_cli_and_purity_test.dart
   dart test packages/agent_kanban/test/board_transition_pipeline_and_approval_audit_test.dart packages/agent_kanban/test/board_step_limit_resume_and_auto_review_test.dart packages/agent_kanban/test/board_dispatch_and_ready_recovery_test.dart
   dart test packages/agent_workbench/test/kanban_workbench_ui_test.dart packages/agent_workbench/test/kanban_improvement_bridge_and_server_test.dart
   ```
   - 上記に加え、REQ-01 テストを追加した `agent_acp` / `agent_workbench` のテストファイルを実行する。
5. **任意（必要時のみ）**:
   - AOT ビルドを配布先で使う場合は `agent_acp` / `agent_workbench` の `dart compile exe` を実行する（本プランの自動受け入れは `E1` テスト + `E3` コード確認で判定）。

---

## 7. 所見・変更履歴（notes）

- `worklog: disabled` のため、今後の判断・方針転換・デバッグ 4 行証跡（`症状 → 仮説 → 修正 → 確認`）は本節へ追記する。
- **2026-12-22（初版設計 r1）**:
  - `board_transition_pipeline.dart` / `board_implementation_runner.dart` / `board_event_bus_runner.dart` / `card_resume_target_resolver.dart` / `actor_session_manager.dart` / `card_governance_service.dart` / `board_restore_reconciler.dart` / `acp_cli_runner.dart` / `kanban_cli_runner.dart` / `context_inspect_subcommand.dart` / `service_profile_resolver.dart` / `04_pane_center_chat.js` / `index.html` / `styles.css` / `kanban_workbench_ui_test.dart` の実コードを読み、事実ベースで設計を確定。
  - `[D-2601]`: `ServiceProfileResolver` の左から右の last-write-wins を壊さないため、`parsed.multiOption(...)` 経由の再構築ではなく生 `args` から順序付きで抽出して `extraDaemonArgs` へ転送する設計を採用。
  - `[D-2603]`: `openOrRestoreSession(..., resume: true)` が別ペルソナで `SESSION_SNAPSHOT_NOT_FOUND` を受けた場合、エラーではなく新規セッション（`restored: false`）を生成することを確認。新担当者にタスク目的を伝えるため、`!isReviewResume && !openRes.value!.restored` の場合のみ `KanbanPrompts.buildCardImplementationPrompt` を付与する設計を採用（下記 r2 で担当者交代時も対象へ拡張）。
- **2026-12-22（r2 — 独立計画レビュー反映）**:
  - 結果: `Critical` 0 / `Must-fix` 1（`RV-001`）/ `Suggest` 3（`RV-002`〜`RV-004`）。
  - **`RV-001`（REQ-03 / `[D-2603]`・Must-fix 解消）**: `alice → bob → alice → bob` 等の古いスナップショット残存ケースに対応するため、`!isReviewResume` において「旧 `pendingPersona` と `resumeTarget.personaId` が異なる場合（担当者交代）または `!openRes.value!.restored` の場合」に `KanbanPrompts.buildCardImplementationPrompt` + `[Human Guidance / Resume]` を送信するよう受入条件 3 と `[D-2603]` を更新（通常 `restored: true` および `:review` 再開時は従来維持）。
  - **`RV-002`（REQ-02・Suggest / 見送り）**: `isCardQueued` 判定粒度（`isCardReviewQueued` の検討）と `triggerCardReview(wait: true)` 競合。今回の必須範囲外として見送り。
  - **`RV-003`（REQ-01・Suggest / 実装メモ）**: `AcpCliRunner.run` では `parser.parse` → `--help` → `ServiceProfileResolver.resolveFromArgs` の評価順を維持し、`../server/service_profile_resolver.dart` を import する。
  - **`RV-004`（REQ-03・Suggest / 実装メモ）**: `isExternalRepo` は `executeImplementation` 内のローカル変数であるため、`executeResumeAfterAnswer` でも同算出ロジックを共有／算出する。
