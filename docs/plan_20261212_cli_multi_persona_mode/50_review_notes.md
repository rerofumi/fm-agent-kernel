# 独立計画レビュー記録（Readiness Review Notes）— `acp_cli_client` マルチペルソナ Bot モード導入＆テスト CLI 実用拡張

- **対象計画**: `docs/plan_20261212_cli_multi_persona_mode/`（プロセス区分: `Full`、`worklog: disabled`、指摘対応モード: 通常）
- **レビュー実施日**: `2026-12-12`
- **担当作業 ID / レビュアー役**: `PT-04` / Lv.3 `fm-dev-reviewer`（`conversation://c9e0f033-16a7-4ecf-8ce8-b8c50a61d1b8`）
- **対象計画版**: 初回計画版 `r1` 候補
- **基準ソース版（Git HEAD）**: `aa53cbd0c4cbc6da99831cc94d3d2b2f73cab0bd`（製品コード未コミット変更 `0` 件、既存 `*_test.dart` `119` 件を実測照合済み）
- **次に進みたい作業**: 計画 `ready` 確定（Lv.2 plan leader による `env_manifest.md`・`60_review_packet.md` 作成および `90_status.md` 更新後、`fm-dev-implement` 工程にて `WP-1` から実装開始）
- **総合ゲート判定**: **`ready`（`Critical: 0 件` / `Must-fix: 0 件` / 任意改善 `Suggest: 2 件 [RV-001, RV-002]` — 計画文書の差し戻し不要）**
- **精読した計画文書（全 10 文書）**:
  - `00_memo.md`, `10_claim.md`, `20_app_requirement.md`, `30_requirement.md`（`REQ-01`〜`REQ-08`）
  - `40_specification.md`, `42_spec_mode_and_session_routing.md`（`D-1601`〜`D-1606`）, `42_spec_bot_board_kanban_commands.md`（`D-1607`〜`D-1611`）, `42_spec_cli_foundation_and_docs.md`（`D-1612`〜`D-1616`）
  - `41_work_packages.md`（`WP-1`〜`WP-6`）, `90_status.md`（`OMK-01`〜`OMK-06`）
- **直接突合した実コード・既存テスト・現行文書**:
  - Pure-Wire: `packages/agent_wire/{pubspec.yaml,lib/agent_wire.dart}`, `packages/agent_wire/lib/src/{shared_daemon_launcher.dart,json_rpc_peer.dart,command_splitter.dart}`
  - Domain / Drivers / Runtime: `packages/agent_domain/lib/{agent_domain.dart,src/board_card.dart,src/shared_board_document.dart,src/chat_timeline_entry.dart,src/persona_manifest.dart,src/stacked_task.dart}`, `packages/agent_drivers/lib/src/{board/shared_board_store.dart,fs/workspace_directory_browser.dart}`, `packages/agent_runtime/lib/src/{actor_session_manager.dart,persona_inspection_service.dart,persona_management_service.dart,context_inspection_service.dart,background_job_scheduler.dart,stacked_task_manager.dart}`, `packages/agent_runtime/lib/src/board/{board_coordinator.dart,board_event_bus_runner.dart,shared_board_coordinator.dart,workspace_task_ledger.dart,persona_board_syscalls.dart}`, `packages/agent_runtime/lib/src/chat/group_chat_orchestrator.dart`
  - ACP Daemon & CLI: `packages/agent_acp/{pubspec.yaml,lib/agent_acp.dart}`, `packages/agent_acp/bin/{agent_os_daemon.dart,acp_cli_client.dart}`, `packages/agent_acp/lib/src/{acp_server.dart,acp_event_mapper.dart,json_rpc_peer.dart}`, `packages/agent_acp/lib/src/server/{acp_rpc_params.dart,session_rpc_handlers.dart,board_rpc_handlers.dart,shared_board_rpc_handlers.dart,chat_rpc_handlers.dart,context_growth_rpc_handlers.dart,workspace_rpc_handlers.dart,vcs_stack_rpc_handlers.dart}`, `packages/agent_acp/lib/src/cli/{acp_cli_runner.dart,cli_slash_commands.dart,cli_session_renderer.dart,cli_permission_and_stdin.dart,context_inspect_formatter.dart}`
  - Workbench: `packages/agent_workbench/lib/src/kanban_cli_runner.dart`
  - 既存テスト: `packages/agent_acp/test/{stage3_architecture_and_purity_test.dart,acp_server_test.dart,acp_cli_and_purity_test.dart,acp_reasoning_effort_and_cli_test.dart,acp_stage3_team_and_cli_test.dart,acp_subprocess_permission_unit_test.dart,cli_context_inspect_and_bot_commands_test.dart,acp_heartbeat_and_exec_policy_test.dart}`, `packages/agent_workbench/test/{kanban_workbench_server_test.dart,kanban_improvement_bridge_and_server_test.dart}`
  - 現行文書: `README.md`, `README.en.md`, `docs/ref_cli.md`, `docs/cheatsheet/index.md`

---

## 1. 総合判定と進められる範囲・開始条件

- **ゲート判定**: **`ready`**
- **所見件数サマリ**:
  - **`Critical`**: **`0` 件**
  - **`Must-fix`**: **`0` 件**
  - **`Suggest`（任意改善）**: **`2` 件**（`RV-001`, `RV-002` — いずれも現行要求・既存仕様に違反しないエッジケース堅牢化・ヘルプ表記同期の提案であり、通常モードの規律に従いゲート阻害事項としない）
- **未確認事項**: **`0` 件**（設計が依存する全 RPC ハンドラ・DTO シリアライズキー・`ActorSessionManager` 引数・`JsonRpcPeer` timeout 実装・純粋性テスト正規表現を基準版実コードで全件直接確認済み）

### 進められる範囲と開始条件
1. **Lv.2 `plan` leader における `ready` 完了処理**:
   - `10_claim.md`〜`42_spec_*.md` および `41_work_packages.md` は現状のまま初回計画版 `r1` として確定可能である。
   - 工程返却（`ready`）の前に、文書の役割契約に従い **`docs/plan_20261212_cli_multi_persona_mode/env_manifest.md`**（環境宣言）および **`docs/plan_20261212_cli_multi_persona_mode/60_review_packet.md`**（利用者向けレビュー案内）を作成し、`90_status.md` と `docs/plan_index.md` を同期すること。
2. **Lv.2 `implement` 工程への引き渡し後の進行範囲**:
   - **`WP-1`**: 基準版 `aa53cbd0c4cbc6da99831cc94d3d2b2f73cab0bd` から前提依存なしで即時開始可能。
   - **`WP-2` || `WP-3`**: `WP-1` の完了（`dart analyze` `0 issues` ＆ `WP-1` 単体テスト pass）を確認後、排他ファイル重複 `0` 件のため共有作業ツリー上での並列実行（または直列実行）が可能。
   - **`WP-4` → `WP-5` → `WP-6`**: `WP-2`・`WP-3` 完了後に順次実行し、`WP-6`（`fm-dev-tester`）完了後に独立した `fm-dev-acceptance` へ証跡を引き渡す。

---

## 2. レビュー 6 観点の評価結果

### 2.1 資料・根拠・ID 一意性
- **ID 定義一意性（重複ゼロ確認）**:
  - `REQ-01`〜`REQ-08`（全 8 件一意、すべて `今回実装`、`未確定` `0` 件）。
  - `D-1601`〜`D-1616`（全 16 件一意。リポジトリ全体の `docs/`・`packages/` 横断検索により過去プランとの ID 衝突も `0` 件であることを実測確認）。
  - `WP-1`〜`WP-6`（全 6 件一意）、`OMK-01`〜`OMK-06`（全 6 件一意、`90_status.md` に「選択肢 → 採用 → 理由 → 残る制約」を記録済み）。
- **トレーサビリティ整合**:
  - `30_requirement.md` §2/§3、`40_specification.md` §4.1/§4.2、`41_work_packages.md` §2/§4.1/§4.2、および `90_status.md` の「REQ の実装・受け入れ」表における `対象設計ID` 列・`WP` 列・`Evidence class` 列が 100% 一致している。

### 2.2 目的・要求・設計の対応（`00_memo.md` 合意事項の網羅と非機能規律）

| `00_memo.md` の利用者合意項目 | 対応 REQ / 設計 ID / WP | 評価 |
| :--- | :--- | :--- |
| 1. Single（Mode A）／Bot（Mode B/C）の 2 モード導入、Bot Home 自動検出、バナー・プロンプト・`/help`・コマンド分離、`--mode` 強制切替 | `REQ-01` / `D-1601`〜`D-1603`, `D-1606`, `D-1610` / `WP-1`, `WP-2`, `WP-4`, `WP-6` | **適合**。`KanbanCliRunner.isBotHomeDirectory`（`.jj` + ルート `SOUL.md` または `profile.yaml`、`AGENTS.md` 単独除外）と完全同一の規則を `agent_wire` の `WorkspaceModeResolver` に共通化し、通常起動・`context inspect`・`acp_kanban_app` で共有する設計が一貫している。 |
| 2. Bot モード既定 `group`、`--persona` 指定時 `1:1`、`/use <id\|@id\|group>` 動的切替＆ペルソナ別セッション保持、既存 `--bot-home` バッチ互換 | `REQ-02` / `D-1603`〜`D-1605` / `WP-1`, `WP-2`, `WP-4`, `WP-6` | **適合**。`--persona` 未指定時も基準 `'default'` セッション（`chat:direct:default`）を保持することで、通常入力の `group_chat_send` ルーティングと既存バッチ（`/context`, `/reload`, `/skills`, `/growth`）後方互換を矛盾なく両立している。 |
| 3. カンバン作成・遷移・実行・確認を Mode B / Mode C 両方（Bot モード全般）で提供 | `REQ-03` / `D-1607`, `D-1611` / `WP-3`, `WP-4`, `WP-6` | **適合**。全 9 サブコマンドと `board_event` 通知描画が `mode_b`・`mode_c` の双方で有効化され、検証計画（`WP-3`, `WP-6`）でも両モードが確認対象になっている。 |
| 4. 共有テキストボード議事録（`board_1796819202009`）の実用要素取り込みと合意済みスコープ外 4 項目の仕分け | `REQ-04`, `REQ-07` / `D-1608`, `D-1611`, `D-1615` / `WP-3`〜`WP-6` | **適合**。`mode=append`・`setActive=false` 既定、`created` 明示、CLI 側 D-3 本文非露出、D-2 timeout 再試行禁止、`--fail-on-error` 連携、および運用前提 3 点（複数 daemon 同時起動禁止・`read` ログ露出注意・`human/human` 非監査性）＋「未再現＝安全」断定禁止が漏れなく反映され、見送り 4 項目（全般 JSONL P1、複数 daemon ロック、Web UI 共通化・`read` マスキング、認証監査）も `対象外` として明確に分離されている。 |
| 5. テスト CLI 足回り改善・既存バグ修正、および未要求の非機能数値目標を新設しない規律 | `REQ-05`, `REQ-06`, `REQ-08` / `D-1609`〜`D-1614`, `D-1616` / `WP-1`, `WP-2`, `WP-4`, `WP-6` | **適合**。未知 `/` fail-closed、汎用 `/rpc`、`/diff`・`/reflect`・`--resume-session`・`/answer` 修正、バッチ補助 4 フラグが網羅され、かつ未要求のレイテンシ SLA 等の数値目標新設や明示要求の勝手な縮小は一切ない。 |

### 2.3 実コード（基準版 `aa53cbd0...`）との厳密照合結果

1. **`D-1613` §2.3（`--resume-session` コールド復元補強と `agent_runtime` 非変更の成立性）**:
   - `packages/agent_runtime/lib/src/actor_session_manager.dart:"Future<SyscallResult<ManagedActorSession>> getOrReloadBySessionId("` を確認した結果、`getOrReloadBySessionId` は既に任意名前付き引数 `String? hintStateRootDir` を実装済みである。
   - `packages/agent_acp/lib/src/acp_server.dart:"Future<AcpSessionEntry> requireOrReloadSession("` が現行コードでは `hintStateRootDir` を渡していないことがコールドデーモン時の `SESSION_SNAPSHOT_NOT_FOUND` の真因であり、`acp_server.dart` での `hintStateRootDir` 受け渡し＋`ensureAcpSession(..., initialCatalog: defaultModelCatalog, ...)`（`identical(existing.managed, managed)` 分岐により二重イベント購読なしで `mergeModelOptions` のみ適用）と `packages/agent_acp/lib/src/server/session_rpc_handlers.dart:"Future<Map<String, dynamic>> onStatus("` への `'configOptions': session.buildConfigOptions()` 追加のみで、**`agent_runtime` を一切編集せずに完結する**ことを確認した（エッジケースの任意改善のみ `RV-001` として記録）。
2. **`D-1607` / `D-1611`（`BoardRpcHandlers`・`BoardCard`・`BoardEvent` キー照合）**:
   - `packages/agent_acp/lib/src/server/board_rpc_handlers.dart:"class BoardRpcHandlers"` の `onBoardList`（`targetWorkspaceDirFilter` → `{mode, cards, isIdle, activeCardRuns, queuedCardEvents}`）、`onBoardCreate`（`{card, autoStarted}`）、`onBoardUpdate`（`null` による `assigneePersonaId` / `reviewerPersonaId` / `assignedModel` / `assignedReasoningEffort` / `parentTaskId` クリア対応 → `{card}`）、`onBoardTransition`（`dispatchNextReady: true` 単独呼び出し時の `{card, dispatchedNextReady: true}`、通常遷移時の `{card, fromState, toState, wasRework, wasEscalatedToNeedsInput, escalationReason?, nextDispatchedCard?}`）、`onBoardAnswerInput`（`continueRun`, `wait` → `{card, resumed, waited}`）、`onBoardRunReview`（`reviewerPersonaId`, `wait` → `{ok, card, waited}`）の全キーが `D-1607` §1.1 と 100% 一致している。
   - `packages/agent_domain/lib/src/board_card.dart:"class BoardDiscussionEntry"`（`{timestampUtc, actorType, actorId, eventKind, fromState, toState, message}`）および `packages/agent_runtime/lib/src/board/workspace_task_ledger.dart:"class BoardEvent"`（`{kind, eventKind, cardId, card?, fromState?, toState?, personaId, contextId, runPhase, actor, timestampUtc, details?}`）も `D-1607` / `D-1611` と完全一致している。
3. **`D-1608` / `D-1611`（`SharedBoardRpcHandlers`・`SharedBoardEvent`・D-3 本文非露出反例・D-2 timeout）**:
   - `packages/agent_acp/lib/src/server/shared_board_rpc_handlers.dart:"class SharedBoardRpcHandlers"` の全 4 メソッド、`packages/agent_domain/lib/src/shared_board_document.dart:"Map<String, dynamic> toSummaryJson()"` / `toJson()`、および `packages/agent_runtime/lib/src/board/shared_board_coordinator.dart:"class SharedBoardEvent"` の全 JSON キーが `D-1608` / `D-1611` と完全一致している。
   - **D-3 反例確認**: `SharedBoardCoordinator` および `packages/agent_drivers/lib/src/board/shared_board_store.dart:"class SharedBoardStore"` の全エラー生成箇所を精査し、どの `SyscallError.message` / `details` にもボード本文 `contentMarkdown` が含まれないこと、また `AcpCliRunner` の `--verbose` モードも正常 JSON-RPC フレームを `stderr` にダンプしないことを確認した。したがって CLI の `/board append`・`/board active`・エラー出力・`handleSharedBoardEvent` で `board['contentMarkdown']` を参照しない設計により、本文非露出が確実に保証される。
   - **D-2 timeout 確認**: `packages/agent_wire/lib/src/json_rpc_peer.dart:"Future<Object?> sendRequest("` が `Duration? timeout` を備え、フレーム送信完了後に `TimeoutException` を送出することを確認した。
4. **`D-1605` / `D-1609` / `D-1610` / `D-1611` / `D-1613`（チャット・ペルソナ・ワークスペース・内省・差分）**:
   - `packages/agent_acp/lib/src/server/chat_rpc_handlers.dart:"class ChatRpcHandlers"`（`onChatHistory` 上限 `1..1000`、`onGroupChatSend` の戻り値と `group_round_finished` 通知の双方送出、`onGroupChatCancel`）、`packages/agent_runtime/lib/src/chat/group_chat_orchestrator.dart:"class GroupChatEvent"`、`packages/agent_acp/lib/src/acp_event_mapper.dart:"mergedMeta['fm_agent_os/actor'] = currentActor.toJson();"` の構造が `D-1605` §5.3 の二重出力防止ロジックと完全整合している。
   - `packages/agent_runtime/lib/src/persona_inspection_service.dart:"class PersonaInspectionService"` の `listPersonas`（`directChatEffectiveModel`, `directChatModelResolutionLayer`, `personalSkillCount`, `sharedSkillCount`, `needsBootstrap`）および `inspectPersona`（`modelResolutionReason`, `reasoningEffortResolution`, `files`）のキー名が `D-1609` §3.1 と完全一致している。
   - `packages/agent_acp/lib/src/server/context_growth_rpc_handlers.dart:"if (rawSessionId == null && rawPersonaId != null)"` の実コード分岐に対し、`D-1613` §2.2 が `--persona` 指定時に `sessionId` を送信しない設計を明記している点も的確である。
   - `packages/agent_acp/lib/src/server/workspace_rpc_handlers.dart:"Future<Map<String, dynamic>> onWorkspaceSwitch("` が非プライマリ待機チャットセッションを `removeSessionEntry` で退避する実動作に対し、`D-1610` §4.1 が CLI 側の非アクティブ `directSessionsByLowerPersona` を破棄し `_fm_agent_os/status` で再同期する状態失効処理を備えていることを確認した。
   - `packages/agent_acp/lib/src/server/vcs_stack_rpc_handlers.dart:"Future<Map<String, dynamic>> onJjDiff("` および `onStackList`（`WorkspaceTaskLedger` 単一 SSOT 上で `/stack` タスクと `/kanban` カードの双方を返却）と `D-1613` §2.1 のハイブリッド解決が整合していることを確認した。

### 2.4 代表シナリオ・独立反例・状態失効トレース
- **代表シナリオ**: S1（Bot Home 自動検出・`--mode` 切替）、S2（`group` ⇔ `/use @<persona>` 往復セッション保持・`group_chat_cancel`）、S3（Mode B/C `/kanban` 一連操作・`discussionLog`）、S4（`/board` 安全追記ラウンドトリップ・本文非露出）、S5（`/personas`, `/history`, `/workspace switch`, 未知 `/` fail-closed, `/rpc`, 4 バグ修正）すべてを開始から終了コードまで仕様上切れ目なく追跡できる。
- **独立反例・状態失効トレース**:
  1. *反例 1（`/rpc` へのクォートなし生 JSON 入力）*: `/rpc _fm_agent_os/board_list {"cwd":"E:\\repo"}` を従来の `splitWireCommandArgs` に直接通すと `"` が剥がれて JSON パース不能になるが、`D-1612` §1.2 は `{` / `[` 開始時の括弧バランス切り出しを先行させる 2 段階パーサを規定しており破綻しない。
  2. *反例 2（不正 UTF-8 ファイルやクォート未閉鎖での `/board append`）*: `Utf8Decoder(allowMalformed: false)` により RPC 送信前にファイルパスのみを含む `EINVAL: INVALID_UTF8` で失敗し、ファイル断片も漏洩しない。
  3. *状態失効トレース（`/use` 先ペルソナの削除・`/workspace switch` による退避）*: `_fm_agent_os/persona_event`（`persona_deleted`）受信時の `evictDeletedPersona` による `group` フォールバック、および `/workspace switch` 時の退避セッションキャッシュ破棄（失敗時は変更ゼロ）が漏れなく定義されている。

### 2.5 設計・タスクの粒度・排他ファイル所有権・中間コンパイル成立性
- `40_specification.md` §3 の変更対象全ファイル（製品 12・現行文書 5）＋新規テスト 6 ファイル＝計 23 ファイルが `41_work_packages.md` §1.3 で `WP-1`〜`WP-5` に 1 対 1 で排他割り当てされており、所有漏れ・WP 間衝突ともに **`0` 件**。
- `packages/agent_acp/lib/src/json_rpc_peer.dart:"export 'package:agent_wire/agent_wire.dart'"` により `agent_acp` 内の `JsonRpcPeer` / `JsonRpcException` は `agent_wire` と同一型であるため、`WP-2`・`WP-3` が `package:agent_wire/agent_wire.dart` と `WP-1` の `cli_mode_and_session_state.dart` のみを import して単体コンパイル・実 `AcpServer` 接続テストを実行し、後から `WP-4` で既存 CLI コア 3 ファイルを一括切替する構成は中間ビルドエラーを完全に回避できている。

### 2.6 既存テスト（119 件）・Pure-Wire 純度（`E3-1`〜`E3-5`）への変更影響と確認可能性
- `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` の `E3-1`（`agent_wire` の禁止依存・`\bstdout\b` 禁止）、`E3-3`（エンジン／デーモン経路の直接 `stdout` 禁止）、`E3-4`（`agent_workbench` のエンジン非依存）、`E3-5`（CLI 必須 4 ファイル存在＆コメント未除去全文でのバックドア語禁止）を実コードで確認し、`42_spec_mode_and_session_routing.md` §1.1/§3.1 および `41_work_packages.md` §1.4 のガードレールと完全一致していることを確認した。
- 既存 CLI / Workbench テスト全件のアサーション文字列（バナー先頭行 `'=== FM Agent OS — ACP CLI Client ==='`、`/help` 内の `'/effort [<level|default>]'`、`[Model] Switched to ...`、`[Status] session=sess_`、`[Usage] ...` 直後の `[WARN:CacheMiss]`、`AcpCliRunner.resolveDaemonLaunch` / `writeProcessesSnapshot` / `writeTurnEndedSummary`、`KanbanCliRunner.isBotHomeDirectory` / `resolveWorkspacePaths` / `resolveDaemonLaunch`、`--bot-home` バッチでの `/context`, `/reload`, `/skills`, `/growth`）をすべて照合し、**「既存 119 テストファイル編集禁止」方針のまま全件非回帰で通過する設計である**ことを確認した。
- `WP-6`（`fm-dev-tester`）に `E1` 全 7 パッケージテスト・`mise run build` 3 `.exe` 再生成に加え、形態 A（`dart run`）と形態 B（`dart` / `mise` 除外クリーン `PATH` 下の単体 `build/acp_cli_client.exe`）双方での Single / Bot 両モード実機観測（`E2`）が含まれており、確認可能性も十分である。

---

## 3. 詳細レビュー所見一覧（`Suggest` 2 件 — ゲート阻害なし）

### `RV-001` [`Suggest`] Bot Home 自動検出環境下で外部 Mode A セッションを `--resume-session` 再開する際の `hintCwd` フォールバックと Single モード同期

```text
所見ID: RV-001
分類 / 対象版 / 対象箇所:
  Suggest（任意改善） / Git HEAD aa53cbd0c4cbc6da99831cc94d3d2b2f73cab0bd・計画版 r1 候補 /
  42_spec_cli_foundation_and_docs.md §2.3 [D-1613]（WP-1: acp_server.dart、WP-4: acp_cli_runner.dart）
Evidence class / Evidence:
  E3 / packages/agent_acp/lib/src/acp_server.dart:"Future<AcpSessionEntry> requireOrReloadSession("
  E3 / packages/agent_runtime/lib/src/actor_session_manager.dart:"String get stateRootDir => bootstrap.executionRoots.isBotMode"
未実施・未解決:
  [D-1613] §2.3 は `AcpServer.requireOrReloadSession` で `hintStateRootDir: hintHome ?? hintCwd` を渡す仕様としており、Bot セッション再開や `--mode single` 指定時の Mode A セッション再開はこれで正常に機能する。
  ただし、カレントディレクトリが Bot Home である状態で `--mode` を省略（`auto` による Bot Home 自動検出で `hintHome != null`）し、`--cwd <modeARepo> --resume-session <modeASessionId>` により外部通常リポジトリ上の Mode A サスペンドセッションを再開しようとした場合、`hintHome` のみを探索すると `<modeARepo>/.agent_os/sessions/` 上のスナップショットに到達せず、また復元後に `executionRoots['agentHomeDir'] == null` が返った際の CLI `state` 側の Single モード同期分岐が明記されていない。
次の作業への影響:
  合意済み要件（REQ-01, REQ-06）および既存テストには違反しないためゲート進行は妨げない（`--mode single` 指定または対象リポジトリ起点では現設計のまま動作する）。実装時に数行補えば自動検出環境下での異モード再開の堅牢性がさらに向上する。
対応候補 / 解消を確認する方法:
  （任意・実装時判断可）
  1. WP-1 の `AcpServer.requireOrReloadSession` で `hintHome != null` のリロードが `SESSION_SNAPSHOT_NOT_FOUND` かつ `hintCwd != null && !acpPathsEqual(hintHome, hintCwd)` の場合、`hintStateRootDir: hintCwd` でもう 1 回 `actorManager.getOrReloadBySessionId` を試行する。
  2. WP-4 の `AcpCliRunner.run`（`resumeSessionId != null`）で、復元された `executionRoots['agentHomeDir'] == null` の場合は、`--mode bot` または `--bot-home` 明示指定時なら矛盾エラー（exit `1`）、`--mode auto` 自動検出由来なら `state` を Single モード（`cliMode = ResolvedCliMode.single`, `agentHomeDir = null`, `targetKind = CliTargetKind.single`）へ同期する。
指摘レベル: Suggest
```

---

### `RV-002` [`Suggest`] `acp_cli_client context inspect --help` Usage 文字列への `--mode` 等の反映

```text
所見ID: RV-002
分類 / 対象版 / 対象箇所:
  Suggest（任意改善） / Git HEAD aa53cbd0c4cbc6da99831cc94d3d2b2f73cab0bd・計画版 r1 候補 /
  42_spec_mode_and_session_routing.md §2.2 [D-1602]（WP-4: acp_cli_runner.dart、WP-5: docs/ref_cli.md）
Evidence class / Evidence:
  E3 / packages/agent_acp/lib/src/cli/acp_cli_runner.dart:"Usage: acp_cli_client context inspect [--cwd <dir>]"
未実施・未解決:
  [D-1602] §2.2 で `_runContextInspectSubcommand` の `ArgParser` に `--mode` オプションを追加するが、`acp_cli_runner.dart` 内の 3 箇所のハードコード Usage 文字列（`context` 単独エラー時・メイン `--help` の `Subcommands:` 行・`context inspect --help` 先頭行）の更新が明記されていない。
次の作業への影響:
  `ArgParser.usage` 自体には `--mode` が自動出力され、既存テストにも当該 Usage 文字列の完全一致アサーションはないため阻害事項ではないが、WP-4 で Usage 行にも `[--mode <auto|single|bot>]`（および既実装の `[--default-model <id>] [--skills-dir <dir>]`）を揃えておくと WP-5 の `docs/ref_cli.md` 同期（REQ-07）と一貫する。
対応候補 / 解消を確認する方法:
  （任意・WP-4 実装時対応可）`acp_cli_runner.dart` の `context inspect` Usage 案内文字列 3 箇所に `[--mode <auto|single|bot>]` を追記し、`--help` 出力と `docs/ref_cli.md` の書式を一致させる。
指摘レベル: Suggest
```

---

## 4. 指摘採否・改訂履歴管理欄（Lv.2 `plan` leader 確定記録）

| 所見 ID | レベル | 推奨修正先 | 採否・扱い（通常モード既定） | 対応記録 |
| :---: | :---: | :---: | :--- | :--- |
| `RV-001` | `Suggest` | `WP-1` / `WP-4` 実装時任意補足 | **見送り記録保持（必須完了条件へは昇格させず計画差し戻しなし）** — 合意済み要件（`REQ-01`, `REQ-06`）への不一致ではないため初回計画版 `r1` をそのまま `ready` 確定。実装工程 `WP-1` / `WP-4` での任意補足メモとして保持 | 初回レビュー `PT-04` で記録・leader 処遇確定（`2026-12-12`） |
| `RV-002` | `Suggest` | `WP-4` 実装時任意補足 | **見送り記録保持（必須完了条件へは昇格させず計画差し戻しなし）** — `ArgParser.usage` には `--mode` が自動出力され合意要件への不一致ではないため計画差し戻しなし。実装工程 `WP-4` での任意補足メモとして保持 | 初回レビュー `PT-04` で記録・leader 処遇確定（`2026-12-12`） |
