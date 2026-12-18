# 50. 独立計画レビュー所見・対応履歴（50_review_notes.md）

- **プラン**: `docs/plan_20261218_kanban_bugfix_and_chat_session/`
- **区分 / 指摘対応モード**: `Full` / 通常（`Critical`・`Must-fix` を進行阻害条件とし、任意改善は `Suggest` として記録）
- **レビューID**: `PT-04`（初回独立計画準備完了レビュー）／`PT-04b`（Must-fix/Suggest 解消の差分確認）
- **レビュー担当役**: `ao-dev-reviewer`（Ring 3 Explorer、読み取り専用）
- **実施日**: `2026-12-18`
- **実行参照**: 初回起動 `pid=5`（`task_0004`）はステップ上限で所見未回収。再起動 `pid=6`（`task_0005`、model `ollama-cloud/deepseek-v4.1-flash:1214`）が独立レビューを完了し、所見 `RV-001`〜`RV-007` を返却。差分再確認 `PT-04b` は `pid=7`（`task_0006`、`plan-rereview`）が実施し、Must-fix 残存 0 件・最終判定 `ready` を確認。
- **現在の総合準備完了判定**: **`ready`**（`Critical` 0 件、`Must-fix` 2 件 `RV-001`, `RV-002` を計画文書修正で解消、`Suggest` 5 件 `RV-003`〜`RV-007` も反映済み。未解決阻害事項 0 件）
- **対象基準ソース版**:
  - 製品コード基準: `commitId=46e5463d1796a1fda9cc03f24f7d11e8707fec0b`（`changeId=zkkoomlsvuvt`、空チェンジ。親 `qouuolvstokt` / `014ad56b3e189e6cc7e544cce337716380c3dc45` と同一製品ツリー）
  - 計画作業チェンジ: `changeId=tknkorwpmqwz`（計画文書のみ追加、`packages/**` 変更 0）

---

## 1. 初回レビュー総合判定（`PT-04` 履歴保持）

- **判定結果（修正前ドラフト）**: **`not_ready`**
  - `Critical`: **0 件**
  - `Must-fix`: **2 件**（`RV-001`, `RV-002`）
  - `Suggest`: **5 件**（`RV-003`〜`RV-007`）
- **総評**: REQ-01〜REQ-08 は共有ボード報告の 4 課題＋QA 不変条件＋新規セッション要求を網羅し、設計 ID D-2101〜D-2123 は一意・連番（23 件）、REQ 状態に `未確定` なし。`board_dispatch` の判定順・`sys_board_get` のサマリ項目一致・`chat_new_session` のホスト API とストレージ API の実在確認・`E3-4`/`E3-5`/`E3-6` 境界・WP の Ring 3/Ring 2 実行分離は実コードと整合。ただし、作成ガードの挿入順序と既存回帰テスト（RV-001）、および `sys_board_get` 追加で破綻する既存カタログテストの WP 所有漏れ（RV-002）の 2 件を修正すれば `ready` 移行可能と判定された。

---

## 2. 観点別検証結果（`PT-04`）

### 観点 1: REQ 網羅性・受入条件・設計 ID 一意性

- **確認結果**: **適合**（RV-001 の優先順位規則の追記を除き阻害なし）
  - `30_requirement.md` の `REQ-01`〜`REQ-08` はすべて `状態: 今回実装` で、共有ボード報告の課題 1〜4（P0-2/P0-1/P1-1/P1-2）と利用者追加要求（1on1/group chat 新規セッション）をカバー。
  - `D-2101`〜`D-2123` は `40_specification.md` で一意定義され、`42_spec_*.md` は `[D-xxxx]` 参照のみで重複定義なし。`90_status.md` の REQ→設計ID→WP 対応も全 23 ID を被覆。
  - `20_app_requirement.md` はシナリオ S1〜S7、範囲、対象外、非目標を明記し、合意にない性能数値目標の新設なし。新規セッションの履歴削除と Mode A 対応は計画上の前提として `60_review_packet.md` で利用者レビュー可能にする方針を確認。

### 観点 2: 実コードとの整合（カンバン）

- **確認結果**: **概ね適合、RV-001 の順序不一致 1 件**
  - `board_dispatch` の判定順（不在→active/review/queued/in_progress no-op→非 ready→担当→依存→コンフリクト→基盤→origin 更新＋enqueue 1 回）は、`BoardEventBusRunner.isCardActive` / `isCardReviewActive` / `_queuedCardEvents`（`_BoardDispatchTask.cardId`）、`BoardCoordinator.isBotMode` / `dispatchNextReadyCard` の origin 更新パターン、`BoardStateMachine` の自己遷移拒否、`AutoDispatchTransitionSubscriber` の発火条件（ready / rework / paused→in_progress）と整合。
  - 起動復元は `BoardRestoreReconciler` の `in_progress -> paused` 降格を維持し、再投入は `ready` のみ・`ActorSessionManager` 接続時のみ。既存復元テストの対象カードは `needs_input` 等で、`ready` 再投入による回帰は見当たらない（レビュー時点）。破損カード除外は RV-005 で明確化。
  - 作成ガードは `CardCrudService.createTaskOrCard` 経由で `board_create` / `sys_dispatch_card` / `batch_create` に一元適用され、Mode A は対象外。ただし挿入位置が実コードの「未充足依存チェックより前」と読める記述になっており、既存テスト 2 本（`board_card_dependencies_test.dart` / `acp_board_mainline_integration_rpc_test.dart`）と矛盾する（RV-001）。

### 観点 3: 実コードとの整合（`sys_board_get` / チャット）

- **確認結果**: **適合、RV-002（テスト所有漏れ）1 件**
  - `sys_board_get` のサマリ 21 項目は `board_syscall_descriptors.dart` の `sys_board_list` 実返却と一致。`personaBoardSyscallNames` 6 → 7、`buildCatalogEntries` 6 → 7、`sys_board_list` のみ read / 他 5 writeCow の `_withKanbanScope` を `{sys_board_list, sys_board_get}` read に更新する方針、`extendedBoardGuard` の Ring3/consult/Bot/TaskPhase 拒否、`coordinator.store.redactor`、表示記述子追加は既存構造と整合。
  - `io_payload_capper.dart` と `syscall_gate.dart` はレビューの `allowedSubpaths` 外のため直接未確認だが、計画は `capStructuredPayload` がトップレベル `textFields` を検査する制約を明記し、Stage 7 cap → Stage 8 redact の順序を記載済み。WP-1B の SyscallGate 経由 E1 テストで確認する条件で進行可（Lead は実コード `io_payload_capper.dart` §capStructuredPayload と `syscall_gate.dart` Stage 7/8 を確認済み）。
  - `chat_new_session` は `AcpServerHost` が `actorManager` / `groupChatOrchestrator.isDiscussionActive` / `activeWorkspaceCwd` / `removeSessionEntry` を公開し、`ChatTimelineStore.clearStream`、`SessionSnapshotStore.deleteBySessionKey` と index 構造、`ActorSessionManager` の `_activeById` / `getActiveById` / `isPromptActive` / `activeChildCount` / `jobScheduler.onSessionEndedOrEvicted` / `bootstrap.dispose`、`BridgeActorSessionPool` の `actorKey` マップと `reopenPrimarySessionAfterModeSwitch`、`BridgeRunQueue.hasActiveRun` / `queuedRunCount` が実在。Mode A は明示 context なし `session/new` で `session:<新規ID>` が新規作成されるため再オープン設計は成立。
  - `KanbanRpcErrorStatusMapper.conflictReasons` への `CARD_NOT_READY` / `CHAT_PROMPT_ACTIVE` 追加は既存 `mapException` と整合。

### 観点 4: UI・境界・WP・実行制約

- **確認結果**: **適合、RV-002 の所有漏れと RV-004 の参照・所有の曖昧さ**
  - Web `web/` は 10 ファイル固定、`https?://` 禁止、`btn-chat-new-session` 追加は既存 `chat-mode-header` 内でファイル数不変。`startOrResumeCard` / `validateCardEditorSegregation` / `ce-assignee` / `ce-autostart`（08 未結線）/ `showKanbanErrorBanner` / `04_pane_center_chat.js` の次 Ready ボタン / `timelinesByStreamKey` / `streamingBubbleByKey` / `groupChatRunning` / `activeGroupChat` / `groupTurnCurrent` / `refreshActiveChatHistory` / `scheduleStateOnlyRefresh` / `currentChatStreamKey` を確認。
  - 現行ルート数は ACP 56、Workbench 50（10 GET + 40 POST）、wire 19+1、Kanban syscall 6。追加後は ACP 58（+2）、Workbench 52（10 GET + 42 POST: `/api/board/dispatch` と `/api/chat/new_session` の 2 本追加）、wire 20+1、Kanban syscall 7 となる。レビュー時点で計画に「51」と記載していた箇所は Lead が 52 に訂正した（`PT-04b` 記録）。
  - Ring 3 自己確認は `dart analyze` / `dart test` のみ、`embed_web_assets` / `mise run web:check` / `mise run build` は WP-5（Ring 2 承認付き）へ分離済み。WP-1A/1B/2/3A/3B/4 の編集ファイル集合は RV-002 を除き非重複。
  - `41_work_packages.md` が参照する `40_specification.md §6.2` は存在せず（`40` は §6 に概要）、`env_manifest_and_exec.md` は Gate 1 で `env_manifest.md` を作成する旨の参照が不明確だった（RV-004）。

---

## 3. 所見一覧と対応（`RV-001`〜`RV-007`）

```text
所見ID: RV-001
分類 / 対象版 / 対象箇所: Must-fix（作成ガードの挿入順序・優先順位と既存回帰テストの不整合） / 計画ドラフト r1（製品基準 46e5463d） / 42_spec_kanban_dispatch_and_ui.md §4.1, 30_requirement.md REQ-03, 41_work_packages.md WP-1A
指摘レベル: Must-fix
Evidence class / Evidence: E3 / packages/agent_kanban/lib/src/ledger/card_crud_service.dart（validateDependencyGraph → effectiveState 決定 → 未充足依存チェック → workspace 確保）、packages/agent_kanban/test/board_card_dependencies_test.dart:134-142（Bot coordinator で createCard(autoStart:true, dependsOn:[cardA], assignee なし) が UNMET_CARD_DEPENDENCIES を期待）、packages/agent_acp/test/acp_board_mainline_integration_rpc_test.dart:158-174（Bot board_create(autoStart:true, dependsOn:['card_1'], assignee なし) が UNMET_CARD_DEPENDENCIES を期待）
未実施・未解決: 計画の「effectiveState 決定の直後（依存グラフ検証・workspace 確保より前）」にガードを置くと、既存の UNMET_CARD_DEPENDENCIES 優先のテスト 2 本が MISSING_ASSIGNEE_PERSONA に反転して失敗する。後者のテストはどの WP の所有ファイルにも含まれていなかった。
対応候補 / 解消確認方法: 既存の未充足依存チェックの直後（workspace 確保・カード保存前）にガードを置き、UNMET_CARD_DEPENDENCIES を優先して維持する。REQ-03 の受入条件に優先順位と両方成立時の期待（UNMET 優先）を追加し、WP-1A の自己確認に acp_board_mainline_integration_rpc_test.dart を追加する。
解消結果（PT-04b）: 解消済み。42_spec_kanban_dispatch_and_ui.md §4.1 に「既存の未充足依存チェックの直後、workspace 確保・カード保存前」と明記し、30_requirement.md REQ-03 要求 1・E1 に優先順位と両方成立時の期待を追加。41_work_packages.md WP-1A の自己確認コマンドへ `dart test packages/agent_acp/test/acp_board_mainline_integration_rpc_test.dart` を追加。
```

```text
所見ID: RV-002
分類 / 対象版 / 対象箇所: Must-fix（`sys_board_get` 追加で破綻する既存カタログテストの WP 所有漏れ） / 計画ドラフト r1 / 41_work_packages.md WP-1B, 42_spec_board_get_syscall.md §6
指摘レベル: Must-fix
Evidence class / Evidence: E3 / packages/agent_kanban/test/kanban_system_service_lifecycle_test.dart:239 `expect(stage3.catalogEntries, hasLength(6))`、L251-254 `sysBoardListName 以外は writeCow`
未実施・未解決: `sys_board_get` を 7 件目（CapRight.read）として追加すると同テストが失敗するが、WP-1B の排他所有ファイル・自己確認コマンドに含まれていなかった。
対応候補 / 解消確認方法: WP-1B の変更範囲に `kanban_system_service_lifecycle_test.dart` を追加し、6→7 件・read 集合 `{sys_board_list, sys_board_get}` へ更新、自己確認コマンドへ追加する。
解消結果（PT-04b）: 解消済み。41_work_packages.md WP-1B の変更範囲・完了条件・自己確認コマンドへ追加し、42_spec_board_get_syscall.md §6 の該当行も 6→7・read 集合・WP-1B 所有を明記。
```

```text
所見ID: RV-003
分類 / 対象版 / 対象箇所: Suggest（チャット新規セッションの処理順序記述の二義性） / 計画ドラフト r1 / 40_specification.md D-2120, 42_spec_chat_new_session.md §3.1/§3.3/§6
指摘レベル: Suggest
Evidence class / Evidence: E3 / 40_specification.md D-2120「①検証→②タイムライン削除→③アクティブ破棄→④スナップショット削除→⑤ACP 除去」と 42_spec_chat_new_session.md §3.1/§3.3 の順序が不一致
未実施・未解決: 冪等再実行で収束するため機能影響は小さいが、失敗時挙動の記述が二義的。
対応候補 / 解消確認方法: 処理順序を「①検証・実行中ガード → ②アクティブセッション破棄 → ③スナップショット削除 → ④タイムライン削除 → ⑤ACP セッション登録除去 → ⑥成功応答」に統一する。
解消結果（PT-04b）: 解消済み。40_specification.md D-2120、42_spec_chat_new_session.md §3.1、20_app_requirement.md S5/S6、30_requirement.md REQ-05 の順序記述を統一。
```

```text
所見ID: RV-004
分類 / 対象版 / 対象箇所: Suggest（計画参照名・テスト所有範囲・変更不要テストの曖昧さ） / 計画ドラフト r1 / 41_work_packages.md, 30_requirement.md REQ-04 E3, 42_spec_kanban_dispatch_and_ui.md §6
指摘レベル: Suggest
Evidence class / Evidence: E3 / 41 の `40_specification.md §6.2` 参照（40 は §6 に概要のみ）、`env_manifest_and_exec.md` と Gate 1 の `env_manifest.md` の混同、30 REQ-04 E3 の `kanban_prompts.dart`（実変更は `kanban_system_service.dart` の `kGroupChatHint`）、WP-3B の既存 UI テスト所有が二義的、`board_step_limit_resume_and_auto_review_test.dart` / `two_tier_quota_and_uncached_tokens_test.dart` は変更不要と判断できる
未実施・未解決: WP 所有権と参照の曖昧さが実装時の余分な調整・WP-5 への残件を招く可能性。
対応候補 / 解消確認方法: 参照を `30_requirement.md REQ-08` / `40_specification.md §6` に修正、REQ-04 E3 から `kanban_prompts.dart` を除去、WP-3B の既存 UI テスト所有を明記、変更不要テストを「変更不要（実行のみ）」と明記する。
解消結果（PT-04b）: 解消済み。41_work_packages.md の参照・WP-3B 所有・自己確認を修正し、30_requirement.md REQ-04 E3 を `kanban_system_service.dart`（`kGroupChatHint`）に修正、42_spec_kanban_dispatch_and_ui.md §6 に変更不要テストを明記。
```

```text
所見ID: RV-005
分類 / 対象版 / 対象箇所: Suggest（復元時再投入の破損カード除外が未確定表現） / 計画ドラフト r1 / 42_spec_kanban_dispatch_and_ui.md §5.1
指摘レベル: Suggest
Evidence class / Evidence: E3 / packages/agent_kanban/lib/src/ledger/board_restore_reconciler.dart:42-50（`CORRUPTED_CARD_FILE` 隔離カードは ready のまま残り得る）
未実施・未解決: 「除外するか…確認」という未確定表現が残っていた。
対応候補 / 解消確認方法: `!(card.diagnosticReason?.startsWith('CORRUPTED_CARD_FILE') ?? false)` を候補条件に含めることを確定記載する。
解消結果（PT-04b）: 解消済み。42_spec_kanban_dispatch_and_ui.md §5.1、30_requirement.md REQ-03 要求 3、40_specification.md D-2108 に破損隔離カード除外を明記。
```

```text
所見ID: RV-006
分類 / 対象版 / 対象箇所: Suggest（基準ソース版の commitId/opId が現行 jj 状態と不一致） / 計画ドラフト r1 / 10_claim.md §1.3, 90_status.md 基本情報・履歴
指摘レベル: Suggest
Evidence class / Evidence: E3 / 10_claim/90_status の `commitId=62782b05…` は計画文書追加前の空チェンジ値であり、レビュー時点の `@`（計画文書追加済み）と一致しない
未実施・未解決: 製品コード基準版と作業チェンジの関係が読み取りにくい。
対応候補 / 解消確認方法: 製品コード基準を親 `commitId=46e5463d…`（`zkkoomlsvuvt`、空チェンジ）と明記し、計画作業チェンジ `changeId=tknkorwpmqwz` は計画文書のみ追加（`packages/**` 変更 0、作業チェンジの commitId/opId は編集ごとに変動）と注記する。Gate 1 の `env_manifest.md` に製品基準 commitId と計画文書 SHA-256 を記録する。
解消結果（PT-04b）: 解消済み。10_claim.md §1.3 を修正し、90_status.md と env_manifest.md も同方針で Gate 1 時に更新。
```

```text
所見ID: RV-007
分類 / 対象版 / 対象箇所: Suggest（40_specification.md のサイズ境界） / 計画ドラフト r1 / 40_specification.md
指摘レベル: Suggest
Evidence class / Evidence: E3 / 初回ドラフト 15,265 bytes（15 KiB 以内だが 10 進 15,000 bytes 基準では超過）
未実施・未解決: サイズ基準の解釈により超過の可能性。
対応候補 / 解消確認方法: §5/§6 の重複要約を圧縮し 15,000 bytes 未満にする。
解消結果（PT-04b）: 解消済み。40_specification.md は 14,967 bytes（< 15,000）へ圧縮。
```

---

## 4. `ready` 移行条件の確認（`PT-04b`）

- `Critical`: 0 件。
- `Must-fix`: `RV-001` / `RV-002` ともに計画文書へ反映済み。未解消 0 件。
- `Suggest`: `RV-003`〜`RV-007` すべて反映済み（残存 0 件）。
- Gate 1 必須成果物: `60_review_packet.md`、`env_manifest.md`（製品基準 commitId＋計画文書 SHA-256＋exec_policy 前提）、`90_status.md`（REQ 表 `Implementer state: todo` / `Acceptance: unverified`、反復上限、env_manifest パス）、`docs/plan_index.md` 行追加を完了。
- 未回収・稼働中の子プロセス: なし（`pid=5` は未回収サマリなしで終了、`pid=6` は回収済み）。

---

## 5. 未確認事項・実装工程への引き継ぎ

- `io_payload_capper.dart` / `syscall_gate.dart` の詳細はレビュー担当の `allowedSubpaths` 外だったため、独立レビューでは直接照合されていない。Lead が実コード（Stage 7 `capStructuredPayload` のトップレベル `textFields` 検査、Stage 8 `redactor.redactJson`）を確認済みであり、WP-1B の E1 で SyscallGate 経由の `truncated` / `capNotice` と秘密マスクを必ず検証する。
- 実機 E2 観測（実ブラウザでの目視 UI を含む）は実装・受入工程で実施する。実行不能な項目は `EX` として理由と代替確認を記録する。
- `WP-5` の `dart run .../embed_web_assets.dart`、`mise run web:check`、`mise run build` は Ring 2 の承認付き `sys_exec` で実行する（Ring 3 では実行しない）。

---

## 6. 実装工程メモ（2026-12-18）

- 独立実装 worker は 3 体（`pid=8/9/10`、Supervisor retry `pid=11/12/13`）がいずれも `MAX_STEPS_EXCEEDED` で完了せず、成果を回収できなかった。Ring 2 LeadAgent が計画に従い直接実装（`sys_edit_block` / `sys_write_file`）を実施した。
- 実装時の計画補正:
  - `D-2106` 作成ガードは `autoStart: true` 時のみ適用（既存テストの `initialState: ready` 検証を維持）。`30_requirement.md` / `40_specification.md` / `42_spec_kanban_dispatch_and_ui.md` を更新。
  - `D-2108` 起動復元再投入は Bot モード限定（Mode A の `TaskBoundTurnRunner` 実行経路と競合しないため）。同じ 3 文書を更新。
  - Workbench ルート数は実測 52（GET 10 + POST 42）、Kanban syscall 7、ACP ルート 58、wire 20+1 で実装・テスト一致。
  - 既存 `agent_prompts_test.dart` の Stage 3 文言期待値を現行 `agent_prompts.dart` に合わせて更新（ベースライン差分の回帰修復）。`kanban_mainline_integration_bridge_and_ui_test.dart` の `UNMET_CARD_DEPENDENCIES` 検査を `01_state_and_api.js` 側へ移設。
- 実行結果: `dart analyze` 0 issues、`mise run build` 成功（AOT 3 exe 再生成）、新規・更新テストおよび `stage3_architecture_and_purity_test.dart` 合格。全体再実行結果は受入判定で確認。
