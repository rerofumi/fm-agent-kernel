# 独立計画レビュー記録（Readiness Review Notes）— カンバンアプリ UX・モデル解決・自律実行体験の改善

- **対象計画**: `docs/plan_20261210_kanban_app_improvement/`
- **レビュー実施日**: 2026-12-10
- **レビュアー役**: Lv.3 `fm-dev-reviewer`（初回独立計画ゲートレビュー `PT-04` ＋ 改訂差分再確認 `PT-07`）
- **最新ゲート判定（`PT-07` 差分再確認完了時点）**: **`ready`（未解消 `Critical: 0 件` / 未解消 `Must-fix: 0 件` / 実装時補足 `Suggest: 1 件 [RV-010]` — このまま `fm-dev-implement` の `WP-1`〜`WP-5` へ安全に着手可能）**
- **参照リポジトリ版（Git HEAD）**: `0fd86710adcff3882b6bd03631b38d42cdc4d866`
- **検査対象文書**:
  - `00_memo.md`, `10_claim.md`, `20_app_requirement.md`, `30_requirement.md`
  - `40_specification.md`, `42_spec_model_and_runtime_limits.md`, `42_spec_board_review_and_resume.md`, `42_spec_acp_workbench_and_ui.md`
  - `41_work_packages.md`, `90_status.md`
- **直接照合した現行コード・既存テスト**:
  - Ring 0 / Domain / Wire: `packages/agent_kernel/lib/src/approval_gate.dart`, `packages/agent_domain/lib/src/board_card.dart`, `packages/agent_wire/lib/src/shared_daemon_launcher.dart`
  - Ring 1 Drivers: `packages/agent_drivers/lib/src/llm/{llm_env_loader.dart,models_config.dart}`, `packages/agent_drivers/test/execution_roots_and_config_fallback_test.dart`
  - Ring 2 Runtime: `packages/agent_runtime/lib/src/{model_resolver.dart,context_inspection_service.dart,persona_inspection_service.dart,kernel_bootstrap.dart,bootstrap/bootstrap_config.dart,process_runner.dart,task_bound_turn_runner.dart,actor_session_manager.dart}`, `packages/agent_runtime/lib/src/board/{board_event_bus_runner.dart,board_coordinator.dart,workspace_task_ledger.dart,board_learning_hooks.dart}`, `packages/agent_runtime/lib/src/chat/{chat_notification_bridge.dart,group_chat_orchestrator.dart}`, `packages/agent_runtime/test/{model_resolver_six_stage_and_inspect_test.dart,actor_session_and_resume_test.dart}`
  - ACP Server: `packages/agent_acp/bin/agent_os_daemon.dart`, `packages/agent_acp/lib/src/{acp_server.dart,acp_event_mapper.dart,acp_approval_handler.dart}`, `packages/agent_acp/lib/src/server/{acp_rpc_params.dart,session_rpc_handlers.dart,context_growth_rpc_handlers.dart,board_rpc_handlers.dart}`, `packages/agent_acp/test/{stage3_architecture_and_purity_test.dart,acp_server_test.dart}`
  - Workbench / Web UI: `packages/agent_workbench/tool/embed_web_assets.dart`, `packages/agent_workbench/lib/src/{kanban_cli_runner.dart,kanban_acp_bridge.dart,kanban_acp_bridge_renewal.dart,kanban_server.dart,kanban_csrf.dart}`, `packages/agent_workbench/web/{index.html,styles.css}`, `packages/agent_workbench/web/js/{01_state_and_api.js,03_pane_left_and_header.js,04_pane_center_chat.js,05_pane_right_kanban.js,07_pane_right_growth_logs.js,08_ws_and_init.js}`, `packages/agent_workbench/test/{kanban_workbench_ui_test.dart,kanban_workbench_server_test.dart,kanban_renewal_server_api_test.dart,kanban_unit_and_security_test.dart}`

---

## 1. 初回レビュー総合判定（`PT-04` 時点履歴 — 改訂前）

> [!NOTE]
> 本節〜第 7 節は初回レビュー（`PT-04`）時点の記録を履歴として保持したものである。`PT-05`（`fm-dev-architect`）および `PT-06`（`fm-dev-taskplanner`）による改訂後の最新判定（**`ready`**）および `RV-001`〜`RV-009` の全件解消確認結果は **第 8 節（`PT-07` 差分再確認記録）** を参照のこと。

- **ゲート判定**: **`not_ready`（`Must-fix` 7 件の文書修正および差分再確認後に `fm-dev-implement` 着手可）**
- **所見件数サマリ**:
  - **`Critical`**: **0 件**（Ring 0/1/2/3 純粋性境界・`agent_wire` 不変契約・承認ゲート安全性・全体アーキテクチャに破綻なし）
  - **`Must-fix`**: **7 件**（`RV-001`〜`RV-007`）
  - **`Suggest`**: **2 件**（`RV-008`〜`RV-009`）

### 判定理由の要約
1. **利用者の元要望（`00_memo.md` 全 6 項目）の網羅性と根本原因特定は極めて高品質**:
   - `10_claim.md` 〜 `30_requirement.md`（`REQ-01`〜`REQ-08`）は、`00_memo.md` の全不満点に対し現行コード上の真因（`ApprovalGate` の PID 単位 `_allowAlwaysByPid` キャッシュ罠、`ModelResolver` 優先順逆転と `personaPreferredModel == null` 時の `personaFallbackModel` スキップ、`ws-card-*` 分離時の親 `<repo>/.agent_os` 未探索、`KernelBootstrap.create` の `config.modelPolicy` 参照バグ、`_executeCardReview` の `card.assignedModel` 誤注入、`GroupChatEvent` ワイヤキー不一致、`_executeCardReview` の戻り値破棄と `:review` への `CardImplementationTrackerHook` 誤装着による自己承認ブロック）を正確に捉えており、要件定義（`10`/`20`/`30`）への手戻りは不要である。
2. **一方で、詳細設計書（`42_spec_*.md`）とワークパッケージ（`41_work_packages.md`）に現行コード・既存テストと食い違う具体的記述が 7 件あり、このまま `WP-1`〜`WP-4` を並列起動するとビルドエラー・既存テスト破壊・並列ストリーム間のワイヤ不整合・再開時バグが発生する**:
   - `ModelResolutionLayer.wireValue` の文字列誤記による既存テスト破壊または `WP-1` × `WP-4` 並列統合不整合（`RV-001`）
   - `AcpServerConfig` / `AcpServerHost` が定義されている `acp_rpc_params.dart` の `WP-3` 排他ファイル所有権漏れ（`RV-002`）
   - 正本仕様書 `42_spec_acp_workbench_and_ui.md` の非実在分割 CSS パス指定、および `meta.rawState`（実在は `meta.toState`）・`#ce-answer-text`（実在は `#ce-needs-input-answer`）誤記による 3 箇所目「続けて」ボタン不表示（`RV-003`）
   - Mode A `TaskBoundTurnRunner` で `finally` の `pcb` 復元後にスナップショット保存を行う順序バグによる分離 `ws-task-*` 束縛消失（`RV-004`）
   - `LlmEnvLoader` / `ModelsConfigLoader` の探索階層誤記（直下 `.env`・`~/.agent_os`）による既存テスト破壊リスク（`RV-005`）
   - CSRF ヘッダ名誤記（`X-Kanban-Token` vs 実在 `X-CSRF-Token`）と `_sendRpcError` の `EPERM` マッピング変更（`403` → `400`）による既存セキュリティ契約破壊リスク（`RV-006`）
   - `BoardCard.hasBeenImplementedBy`（実在は `hasImplementer`）の未定義メソッド名、`BoardExecutionRunner.executeCardRun` における `MAX_STEPS_EXCEEDED` の `QUOTA_EXCEEDED` 誤分類、および `:review` ステップ上限停止からの再開時に `prepareAnswerCardInput` が `BoardCardState.inProgress` に強制遷移させて `review -> done` を `INVALID_BOARD_TRANSITION` で破綻させる状態遷移不整合（`RV-007`）

いずれも `42_spec_*.md` と `41_work_packages.md` の局所改訂（担当: `fm-dev-architect` および `fm-dev-taskplanner`）のみで迅速かつ確定的に解消できる。

---

## 2. `00_memo.md` 元要望 6 項目 × `REQ-01`〜`REQ-08` 網羅性・妥当性検証

| `00_memo.md` 元要望 | 対応要件 ID | 設計 ID | 現行コード照合結果と網羅性評価 |
|---|---|---|---|
| 1. 自動承認モード（`--auto-approve`）を GUI で設定・解除の両方できるようにする | `REQ-01` | `D-1514`, `D-1516` | **妥当（問題なし）**。`ApprovalGate`（`packages/agent_kernel/lib/src/approval_gate.dart:"final Set<int> _allowAlwaysByPid"`）が `'allow_always'` 応答時に PID 単位で恒久キャッシュする事実を確認。Ring 0 を変更せず `KanbanAcpBridge` が自動承認 ON 時に `'allow_once'` で即時応答＋OFF→ON 切替時に保留中 `_pendingPermissions` を一括ドレインする設計により、ON 即時反映と OFF 即時解除の双方が確実に機能する。 |
| 2. チャット / グループチャット / カンバンのモデル選択順序統一、未設定カードが `gemma4:12b` になる原因解消、選択モデルの視認性向上 | `REQ-02`, `REQ-03` | `D-1501`〜`D-1504`, `D-1509`, `D-1517`, `D-1518` | **根本原因特定は完全だが仕様細部に `Must-fix` あり（`RV-001`, `RV-002`, `RV-005`）**。5 つの真因すべてが設計でカバーされている。ただし `ModelResolutionLayer.wireValue` 名、`LlmEnvLoader` 探索階層、`acp_rpc_params.dart` 所有権の修正が必要。 |
| 3. エージェントループ上限（現行 64 固定）を GUI からチャット用・カンバン用別に設定変更可能にし、カンバン初期値を大きめ（200）にする | `REQ-04` | `D-1505`, `D-1513`, `D-1514`, `D-1516` | **妥当（`RV-002` の所有権追記のみ必要）**。`maxStepsPerTurn` だけでなく `maxSyscallCountPerTurn = max(baseMaxSyscalls, effectiveMaxSteps * 4)` を連動引き上げする設計により、200 ステップ時に従来の `256` システムコール上限へ先に衝突する罠が防がれている。`KanbanCliRunner.resolveDaemonLaunch` も `SharedDaemonLauncher.resolve` の戻り値 `SharedDaemonLaunchSpec.arguments` に `['--kanban-max-steps', '$kanbanMaxSteps']` を後置連結すれば `agent_wire` 無変更で実装可能。 |
| 4. 無言ツールコール連打・サブプロセス実行中にエージェントが作業中か止まっているか分からない問題をアイコン＋ターン表示で解消する | `REQ-05` | `D-1513`, `D-1517` | **概ね妥当（`RV-003` の `personaId: null` クリア条件補強を要す）**。`acp_server_test.dart:"const allowedUpdateKeys"` がルートキーを厳格検査しているのに対し、拡張情報を `_meta['fm_agent_os/turnActivity']` に格納する設計は既存契約と完全両立し、WS イベントごとの追加 HTTP 呼び出しも `0` 回に保たれている。 |
| 5. カンバンでループ上限に達しても変更を破棄せず一時停止し、「続けて」ワンアクション（3 箇所）で続きから再開できるようにする | `REQ-06` | `D-1506`〜`D-1508`, `D-1518` | **設計方針は妥当だが 3 件の `Must-fix` あり（`RV-003`, `RV-004`, `RV-007`）**。チャット通知カードでの `meta.rawState` 誤記、Mode A の `finally` 復元後スナップショット保存順序、`executeCardRun` の `QUOTA_EXCEEDED` 誤分類および `:review` 再開時の状態遷移を修正する必要がある。 |
| 6. カンバンで `Review` に進んだ後止まり、レビュー結果も分からない問題を調査・解決し、結果を可視化する | `REQ-07`, `REQ-08` | `D-1509`〜`D-1512`, `D-1515`, `D-1518`, `D-1519` | **真因特定は的確だが 2 件の `Must-fix` あり（`RV-006`, `RV-007`）**。`_executeCardReview` の結果確定、`:review` からの `CardImplementationTrackerHook` 除外、`discussionLog` 記録・UI タイムライン表示、レビュアー変更 API に加え、`hasImplementer` メソッド名・CSRF ヘッダ名・`EPERM -> 403` 既存契約との整合修正が必要。 |

---

## 3. 代表シナリオ・反例・状態失効トレース（Representative Scenarios & Counterexamples）

1. **反例トレース A（並列 `WP-1` × `WP-4` でのモデル採用理由バッジ不整合 — `RV-001`）**:
   - `WP-1` が既存テスト `model_resolver_six_stage_and_inspect_test.dart` を壊さないよう既存の `wireValue = 'persona_preferred_model'` を維持し、並列の `WP-4` が `42_spec_model_and_runtime_limits.md` §4.2 の表どおり `'persona_preferred': 'Profile 既定'` で実装した場合、`WP-5` 結合時に UI の `formatLayerLabel('persona_preferred_model')` がフォールバック文字列に落ち、`REQ-03`（選択理由表示）が破綻する。
2. **反例トレース B（チャット通知カード内の 3 箇所目「続けて」ボタン不発 — `RV-003`）**:
   - カードがステップ上限で `needs_input` に遷移すると、`ChatNotificationBridge._onBoardEvent` は `metadata: {'toState': 'needs_input', 'cardTitle': ...}` を送出する（`rawState` キーは存在しない）。`WP-4` が `42_spec_acp_workbench_and_ui.md` §4.5 の記述どおり `meta.rawState === 'needs_input'` で分岐すると、チャット通知カード内に「続けて」ボタンが一切描画されず `REQ-06`（AC-06-3 の 3 箇所要件）が不合格となる。
3. **状態失効トレース C（Mode A タスク上限停止 → デーモン再起動 →「続けて」再開時のワークスペース誤束縛 — `RV-004`）**:
   - Mode A の `TaskBoundTurnRunner.runTurn` は `finally` 冒頭（L151-154）で `pcb.namespace = origNamespace`・`pcb.jjWorkspaceName = origWsName (null)`・`pcb.jjWorkspaceRoot = origWsRoot (null)` に戻す。L189 で `saveCardBoundSnapshotFromSession` が `sourceSession.bootstrap.pcb` から `SnapshotWorkspaceBinding` を生成すると、スナップショットヘッダの `jjWorkspaceRoot` が分離 `ws-task-<id>` ではなくメインリポジトリルートになり、再起動後の `_materializeFromSnapshot` がメイン作業ツリー上でタスクを再開して分離境界を破壊する。
4. **状態遷移トレース D（`:review` セッションがステップ上限に到達 →「続けて」再開時の `INVALID_BOARD_TRANSITION` — `RV-007`）**:
   - レビュアーが `:review` 実行中にステップ上限へ達して `review -> needs_input`（`sessionKey: '<reviewer>::card:<id>:review'`）で一時停止した後、利用者が「続けて」を押すと、現行 `WorkspaceTaskLedger.prepareAnswerCardInput`（L3560）は再開先コンテキストに関わらず無条件で `state: BoardCardState.inProgress` に遷移させる。そのまま再開された `:review` セッションが `sys_board_transition(toState: 'done')` または `_finalizeReviewOutcome` で承認しようとすると、Ring 0 `BoardStateMachine.evaluateTransition`（L1425: Bot の `done` 遷移元は `review` のみ許可）が `ECONFLICT: INVALID_BOARD_TRANSITION` で拒絶し、差し戻し（`toState: 'in_progress'`）も `fromState == toState` で拒絶される。

---

## 4. `WP-1`〜`WP-5` 排他ファイル所有権・途中テスト健全性・検証計画（`E1`/`E2`/`E3`）評価

### 4.1 排他ファイル所有権と変更禁止境界の検査
- **禁止境界の遵守**: `packages/agent_kernel/**`（Ring 0）、`packages/agent_domain/**`、`packages/agent_wire/**` を変更対象外とした境界設計は妥当。
- **WP 間ファイル衝突**: `WP-1`・`WP-2`・`WP-3`・`WP-4` の所有ファイル集合に重複（衝突）は **0 件**。
- **所有権の漏れ**: **`packages/agent_acp/lib/src/server/acp_rpc_params.dart`**（および必要に応じ `packages/agent_acp/test/acp_rpc_params_test.dart`）が `WP-3` の排他所有リストから漏れている（**`RV-002` `Must-fix`**）。
- **テストファイル所有権の明確化**: `WP-1`〜`WP-4` で新規テストファイルを追加する場合の命名・所有権は明確だが、`WP-4` が既存 `packages/agent_workbench/test/kanban_renewal_server_api_test.dart` のルート一覧（19 ルート検査）を更新する場合は所有リストに含めるか新規テスト側で検証するかを明記するとよい（`RV-009` `Suggest`）。

### 4.2 途中 WP 完了時点での既存テスト健全性
- `RV-001`（`wireValue` 維持）、`RV-003`（`web/styles.css` 単一維持による 10 ファイル検査遵守）、`RV-005`（`LlmEnvLoader` 既存階層維持）、`RV-006`（`_sendRpcError` の `403` マッピング維持）を反映すれば、`WP-1`〜`WP-4` の各完了時点で既存テストスイートを壊さずグリーンを維持できる。

### 4.3 `E1` / `E2` / `E3` 検証計画の妥当性
- `30_requirement.md` §4 および `41_work_packages.md` `WP-5` において、`E1`（純粋性検査・単体／結合テスト・`embed_web_assets.dart --check`）だけでなく、`E2` として **JIT モード（`dart run bin/acp_kanban_app.dart`）** と **クリーン `PATH` 環境での単体 AOT `.exe`（`agent_os.exe` / `acp_kanban_app.exe` のペア配置起動、`--kanban-max-steps` 引数転送と Web アセット埋め込み確認）** の双方を含めている点は、`REQ-08` および全受入条件の実証として十分かつ適切である。

---

## 5. 詳細レビュー所見一覧（Findings）

### `RV-001` [`Must-fix`] `ModelResolutionLayer.wireValue` の文字列不一致による既存テスト破壊または並列 WP（`WP-1` × `WP-4`）間のワイヤ契約乖離

- **所見ID**: `RV-001`
- **分類**: 設計文書 × 既存実装／テスト契約不一致・並列 WP 境界不整合
- **対象版**: Git HEAD `0fd86710adcff3882b6bd03631b38d42cdc4d866` / 初版計画一式
- **対象箇所**:
  - `42_spec_model_and_runtime_limits.md` §1.1（`D-1501` 優先順表）、§1.3（`ContextInspectionService` 記述）、§4.1〜§4.2（`D-1504` カタログ応答と UI ラベル対応表）
  - `41_work_packages.md` §2.1 `WP-1`（作業内容 1・完了チェック）
- **修正担当役**: `fm-dev-architect`, `fm-dev-taskplanner`
- **Evidence class**: `[code]`
- **Evidence**:
  - `packages/agent_runtime/lib/src/model_resolver.dart:"cliExplicitModel('cli_explicit_model')"` — 現行 `ModelResolutionLayer` の実在 `wireValue` は `'turn_override'`, `'session_selected'`, `'persona_preferred_model'`, `'persona_fallback_model'`, `'cli_explicit_model'`, `'startup_fallback_model'`, `'default_model'`（末尾 `_model` 付き）。
  - `packages/agent_runtime/test/model_resolver_six_stage_and_inspect_test.dart:"expect(modelRes['selectedLayer'], equals('persona_preferred_model'))"` — 既存テストが `'persona_preferred_model'` 等の `wireValue` を直接検証している。
  - `packages/agent_runtime/lib/src/persona_inspection_service.dart:"'effectiveModelLayer': report.selectedModelLayer.wireValue"` — `personas_list` の既存フィールドも同 `wireValue` を返している。
  - `packages/agent_runtime/lib/src/context_inspection_service.dart:"'modelResolution': bootstrap.modelResolver.toJson"` — `42_spec_model_and_runtime_limits.md` §1.3 が言及している `ContextInspectionService._buildModelResolution` および `1_turnOverride`〜`7_defaultModel` マップは実コードに存在せず、`ModelResolver.toJson` が直接出力される。
- **未実施・未解決**:
  - `42_spec_model_and_runtime_limits.md` と `41_work_packages.md` が `wireValue` を `'persona_preferred'`, `'persona_fallback'`, `'cli_explicit'`, `'startup_fallback'`, `'default'`（`_model` なし）と記載しており、既存の `*_model` 契約と矛盾している。
- **次の作業への影響**:
  - `WP-1` が仕様書どおり `wireValue` を変更すると既存の `ContextInspectionService` / `PersonaInspectionService` テストが壊れる。逆に `WP-1` が既存 `*_model` を維持したまま並列ストリームの `WP-4` が仕様書 §4.2 のキー名で `formatLayerLabel` を実装すると、UI のモデル選択理由バッジ（`REQ-03`）が一致せず表示崩れを起こす。
- **対応候補**:
  1. `ModelResolutionLayer.wireValue` は既存互換を保ち `'turn_override'`, `'session_selected'`, `'persona_preferred_model'`, `'persona_fallback_model'`, `'cli_explicit_model'`, `'startup_fallback_model'`, `'default_model'` に統一する（変更するのは enum 宣言順／解決優先順のみとする）。
  2. `42_spec_model_and_runtime_limits.md` §1.1・§4.1・§4.2 および `41_work_packages.md` `WP-1` の `wireValue` 表記を上記実在値へ修正し、§1.3 の存在しない `_buildModelResolution` 記述を `ModelResolver.toJson` の実構造に合わせて修正する。
- **解消を確認する方法**:
  - `42_spec_model_and_runtime_limits.md` と `41_work_packages.md` 内の全 `selectedLayer` / `effectiveModelLayer` 文字列が `model_resolver.dart` の実在 `wireValue` と完全一致していることを確認する。
- **指摘レベル**: `Must-fix`

---

### `RV-002` [`Must-fix`] `packages/agent_acp/lib/src/server/acp_rpc_params.dart` の変更対象および `WP-3` 排他ファイル所有権からの欠落

- **所見ID**: `RV-002`
- **分類**: ワークパッケージ排他所有権漏れ・クラス定義箇所不一致
- **対象版**: Git HEAD `0fd86710adcff3882b6bd03631b38d42cdc4d866` / 初版計画一式
- **対象箇所**:
  - `42_spec_model_and_runtime_limits.md` §4.3（`D-1504`）、§5.1（`D-1505`）
  - `42_spec_acp_workbench_and_ui.md` §1.1〜§1.2（`D-1513`）
  - `41_work_packages.md` §1.3（排他所有権マトリクス）、§2.3 `WP-3`
- **修正担当役**: `fm-dev-architect`, `fm-dev-taskplanner`
- **Evidence class**: `[code]`
- **Evidence**:
  - `packages/agent_acp/lib/src/server/acp_rpc_params.dart:"class AcpServerConfig"` — `AcpServerConfig` は `acp_server.dart` ではなく `acp_rpc_params.dart` に定義されている。
  - `packages/agent_acp/lib/src/server/acp_rpc_params.dart:"abstract class AcpServerHost"` — `SessionRpcHandlers`（`packages/agent_acp/lib/src/server/session_rpc_handlers.dart:"final AcpServerHost host;"`）および `ContextGrowthRpcHandlers`（`packages/agent_acp/lib/src/server/context_growth_rpc_handlers.dart:"final AcpServerHost host;"`）は具象 `AcpServer` ではなく `AcpServerHost` 抽象インターフェース経由でのみサーバー機能へアクセスする。また `42_spec_model_and_runtime_limits.md` §4.3 が参照する `host.resolveActiveWorkspaceCwd` も現行 `AcpServerHost` には未定義である。
- **未実施・未解決**:
  - `acp_rpc_params.dart` が `42_spec_*.md` の変更対象および `41_work_packages.md` `WP-3` の排他所有ファイルに含まれていない。
- **次の作業への影響**:
  - `41_work_packages.md` §1.3 は「各 WP は割り当てられたファイルのみを作成・編集でき、リスト外ファイルの変更は禁止する」と定めているため、`WP-3` 実装者が `AcpServerConfig.kanbanMaxStepsPerTurn` や `AcpServerHost` のランタイム上限取得・変更メソッドを追加できずコンパイル不能またはルール違反でブロックする。
- **対応候補**:
  - `42_spec_model_and_runtime_limits.md` §4.3/§5.1、`42_spec_acp_workbench_and_ui.md` §1.1〜§1.2、および `41_work_packages.md` §1.3 / §2.3（`WP-3` 排他所有ファイル）に `packages/agent_acp/lib/src/server/acp_rpc_params.dart`（必要に応じて `packages/agent_acp/test/acp_rpc_params_test.dart` も）を追加する。
- **解消を確認する方法**:
  - `WP-3` の排他所有ファイル一覧に `acp_rpc_params.dart` が明記され、他 WP と重複していないことを確認する。
- **指摘レベル**: `Must-fix`

---

### `RV-003` [`Must-fix`] `42_spec_acp_workbench_and_ui.md` の非実在分割 CSS パス指定、および `meta.rawState` / `#ce-answer-text` / グループチャット終了判定の実装事実との不一致

- **所見ID**: `RV-003`
- **分類**: 設計文書 × 実在ファイル／DOM／イベント契約不一致
- **対象版**: Git HEAD `0fd86710adcff3882b6bd03631b38d42cdc4d866` / 初版計画一式
- **対象箇所**:
  - `42_spec_acp_workbench_and_ui.md` §2.3（`D-1514`）、§4.1（`D-1516`）、§4.2（`D-1517`）、§4.4〜§4.6（`D-1518`）
- **修正担当役**: `fm-dev-architect`
- **Evidence class**: `[code]`
- **Evidence**:
  1. **CSS パスと 10 ファイル厳密検査**:
     - `packages/agent_workbench/tool/embed_web_assets.dart:"final cssFile = File(p.join(webDir.path, 'styles.css'));"`（単一 `web/styles.css` のみバンドル対象）。
     - `packages/agent_workbench/test/kanban_workbench_ui_test.dart:"expect(webFiles.length, equals(10))"`（`web/` 配下が厳密に 10 ファイルでないとテスト失敗）。
     - これに対し `42_spec_acp_workbench_and_ui.md` §4.1 / §4.2 / §4.4 は実在しない `packages/agent_workbench/web/css/01_tokens_and_shell.css`・`02_panes_and_components.css` を変更対象として指定しており、「`42_spec_*.md` を正本とする」とした `41_work_packages.md` §0 と矛盾している。
  2. **チャット通知カードの「続けて」ボタン表示条件（`REQ-06` 3 箇所目）**:
     - `packages/agent_runtime/lib/src/chat/chat_notification_bridge.dart:"'toState': event.toState"` — タスク通知エントリの `metadata` に格納される遷移先状態キーは `toState`（およびタイトルは `cardTitle`）であり、`42_spec_acp_workbench_and_ui.md` §4.5 が指定する `meta.rawState` や関数名 `renderTaskNotificationCard` は存在しない（実在関数は `packages/agent_workbench/web/js/04_pane_center_chat.js:"function buildTaskNotificationCardEl(entry)"`）。
  3. **カード詳細モーダル回答欄の DOM ID**:
     - `packages/agent_workbench/web/index.html:"id=\"ce-needs-input-answer\""` および `packages/agent_workbench/web/js/05_pane_right_kanban.js:"$('#ce-needs-input-answer')"` — 実在 ID は `#ce-needs-input-answer` であり、`42_spec_acp_workbench_and_ui.md` §4.5 の `#ce-answer-text` は存在しない。
  4. **グループチャットラウンド終了時の活動フラグ解除**:
     - `packages/agent_runtime/lib/src/chat/group_chat_orchestrator.dart:"activity: 'idle'"` — ラウンド終了時は `group_round_finished` ではなく `eventKind: 'speaking_state', personaId: null, activity: 'idle', streamContextId: 'chat:group'` が送出される。
     - 現行 `packages/agent_workbench/web/js/04_pane_center_chat.js:"const pid = payload.personaId || 'default';"` は先に `'default'` へフォールバックしており、また `packages/agent_workbench/lib/src/kanban_acp_bridge.dart:"if (eventKind == 'group_round_finished')"` も `params['contextId']`（実在は `streamContextId`）を見ているため、`personaId == null && activity == 'idle'` で全ペルソナおよび `_isGroupChatActive` をリセットする契約を明記しないと非 `default` ペルソナの作業中スピナーが残留する。
- **未実施・未解決**:
  - 正本仕様書 `42_spec_acp_workbench_and_ui.md` に上記 4 点の誤記が残っている。
- **次の作業への影響**:
  - `WP-4` が正本 `42_spec_acp_workbench_and_ui.md` に従って実装すると、`kanban_workbench_ui_test.dart` の 10 ファイル検査失敗、チャット通知カードへの「続けて」ボタン未描画（`REQ-06` AC-06-3 不達成）、モーダル DOM 参照失敗、グループチャット終了後のスピナー残留を引き起こす。
- **対応候補**:
  1. `42_spec_acp_workbench_and_ui.md` 内の CSS パスをすべて `packages/agent_workbench/web/styles.css` に統一する。
  2. §4.5 / §4.6 の関数名を `buildTaskNotificationCardEl(entry)`、状態判定を `(meta.toState || meta.rawState) === 'needs_input'`（加えて `escalationReason === 'STEP_LIMIT_REACHED'` または当該カードの最新 `S.cards` 状態との整合）、モーダル入力欄 ID を `#ce-needs-input-answer` に修正する。
  3. §2.3 / §4.2 で `speaking_state` の `payload.personaId == null`（`|| 'default'` 評価前）かつ `activity === 'idle'` の場合に全ペルソナの活動状態と `KanbanAcpBridge._isGroupChatActive`（`streamContextId == 'chat:group'` 対応含む）をクリアすることを明記する。
- **解消を確認する方法**:
  - `42_spec_acp_workbench_and_ui.md` から `web/css/`・`#ce-answer-text`・単独 `meta.rawState` 参照が消え、`index.html` / `04_pane_center_chat.js` / `chat_notification_bridge.dart` の実識別子と一致していることを確認する。
- **指摘レベル**: `Must-fix`

---

### `RV-004` [`Must-fix`] Mode A `TaskBoundTurnRunner` における `finally` 復元後のスナップショット保存順序バグ（分離 `ws-task-*` 束縛消失）

- **所見ID**: `RV-004`
- **分類**: ランタイム状態保存順序・ワークスペース分離境界バグ
- **対象版**: Git HEAD `0fd86710adcff3882b6bd03631b38d42cdc4d866` / 初版計画一式
- **対象箇所**:
  - `42_spec_board_review_and_resume.md` §1.2（`D-1506`）、§2.3（`D-1507` Mode A 対応）
- **修正担当役**: `fm-dev-architect`
- **Evidence class**: `[code]`
- **Evidence**:
  - `packages/agent_runtime/lib/src/task_bound_turn_runner.dart:"bootstrap.pcb.namespace = origNamespace;"` — `TaskBoundTurnRunner.runTurn` は `finally` ブロック冒頭（L151-154）で `pcb.namespace`・`pcb.jjWorkspaceName`・`pcb.jjWorkspaceRoot`・`pcb.jjContext.workingChangeId` をプライマリチャットセッション元の値（メインリポジトリルート / `null`）へ復元する。
  - `packages/agent_runtime/lib/src/actor_session_manager.dart:"workspaceHostRoot: header.workspaceBinding.jjWorkspaceRoot"` — `_materializeFromSnapshot`（L1626-1638, L1703-1715）はスナップショットヘッダの `workspaceBinding.jjWorkspaceRoot` と `jjWorkspaceName` を使って再開セッションの `KernelBootstrap` と `pcb` を構築する。
- **未実施・未解決**:
  - `42_spec_board_review_and_resume.md` §2.3 は `task_bound_turn_runner.dart` L189（`finally` で `pcb` がメインリポジトリへ復元された後）に `saveCardBoundSnapshotFromSession(sourceSession: session, ...)` を呼ぶよう記述しており、スナップショットヘッダの `SnapshotWorkspaceBinding` / `JjTxContext` に何を書き込むかが明示されていない。
- **次の作業への影響**:
  - `sourceSession.bootstrap.pcb` の現在値からそのままヘッダを生成すると、`workspaceBinding` が `ws-task-<taskId>` ではなくメインリポジトリルートを指して保存され、デーモン再起動後の「続けて」再開（`REQ-06` AC-06-4）で分離ワークスペースではなくメインリポジトリを直接書き換える重大な分離漏れを招く。
- **対応候補**:
  - `TaskBoundTurnRunner.runTurn` では `pcb` を `orig*` に復元する**前**にカード用スナップショットを採取するか、または `saveCardBoundSnapshotFromSession` の引数で `workspaceName: boundTask.workspaceName`・`workspaceRoot: boundTask.workspaceRoot`・`workingChangeId: boundTask.workingChangeId` を明示的に上書き指定して `SnapshotWorkspaceBinding` / `ExecutionRoots(targetWorkspaceDir: boundTask.workspaceRoot)` を構築する仕様を `D-1506` / `D-1507` に明記する。
- **解消を確認する方法**:
  - `42_spec_board_review_and_resume.md` §1.2・§2.3 に Mode A スナップショットヘッダの `workspaceBinding`（`jjWorkspaceName: boundTask.workspaceName`, `jjWorkspaceRoot: boundTask.workspaceRoot`）保証条件が明記され、`WP-2` の単体テスト項目に Mode A ステップ上限停止→スナップショット復元時の `pcb.jjWorkspaceRoot == boundTask.workspaceRoot` 検証が含まれていることを確認する。
- **指摘レベル**: `Must-fix`

---

### `RV-005` [`Must-fix`] `LlmEnvLoader` / `ModelsConfigLoader` の探索階層仕様と既存実装・既存単体テストとの不一致

- **所見ID**: `RV-005`
- **分類**: 設計文書 × 既存実装／テスト契約不一致
- **対象版**: Git HEAD `0fd86710adcff3882b6bd03631b38d42cdc4d866` / 初版計画一式
- **対象箇所**:
  - `42_spec_model_and_runtime_limits.md` §2.2（`D-1502` 探索順序）
- **修正担当役**: `fm-dev-architect`
- **Evidence class**: `[code]`
- **Evidence**:
  - `packages/agent_drivers/lib/src/llm/llm_env_loader.dart:"final candidates = <String?>["` — 現行 `LlmEnvLoader` は `[_sessionCwd, _agentHomeDir, _currentDirectoryPath]` の各ルート配下の `.agent_os/.env` のみを探索し、`{sessionCwd}/.env`（`.agent_os` なし直下）やユーザーホーム `~/.agent_os/.env` は探索しない。
  - `packages/agent_drivers/lib/src/llm/models_config.dart:"final roots = <String?>[_sessionCwd, _agentHomeDir, _currentDirectoryPath];"` — 現行 `ModelsConfigLoader` も第 3 階層は `_currentDirectoryPath` であり `~/.agent_os/models.json` ではない。
  - `packages/agent_drivers/test/execution_roots_and_config_fallback_test.dart:"LlmEnvLoader respects processEnvironment > sessionCwd > agentHomeDir > currentDir and redacts secrets"` — 既存の 4 階層（`processEnvironment > sessionCwd > agentHomeDir > currentDirectoryPath`）が単体テストで固定されている。
- **未実施・未解決**:
  - `42_spec_model_and_runtime_limits.md` §2.2 が第 1 階層に `{sessionCwd}/.env` を含め、最終階層を `_currentDirectoryPath` ではなく `ユーザーホーム ~/.agent_os/.env / ~/.agent_os/models.json` と記載している。
- **次の作業への影響**:
  - `WP-1` が §2.2 の文面どおり `_currentDirectoryPath` を `~/.agent_os` に置き換えたり直下 `.env` を読んだりすると、`execution_roots_and_config_fallback_test.dart` が失敗し、かつテスト実行ホストの `~/.agent_os` 設定がクリーンテストへ混入する。
- **対応候補**:
  - `42_spec_model_and_runtime_limits.md` §2.2 の探索順を現行コード準拠の `processEnvironment`（`LlmEnvLoader` のみ）→ `{sessionCwd}/.agent_os/...` → **`{parentWorkspaceDir}/.agent_os/...`（新規挿入・非 null かつ `sessionCwd` と異なる場合）** → `{agentHomeDir}/.agent_os/...` → `{currentDirectoryPath}/.agent_os/...` に修正する。
- **解消を確認する方法**:
  - §2.2 から直下 `{sessionCwd}/.env` と `~/.agent_os` の記述が除かれ、既存の `currentDirectoryPath` 階層維持と `parentWorkspaceDir` 挿入のみであることが明記されていることを確認する。
- **指摘レベル**: `Must-fix`

---

### `RV-006` [`Must-fix`] `42_spec_acp_workbench_and_ui.md` §3.1 における CSRF ヘッダ名誤記（`X-Kanban-Token`）と `EPERM` HTTP ステータス変更（`403` → `400`）による既存契約破壊リスク

- **所見ID**: `RV-006`
- **分類**: セキュリティ／HTTP エラーマッピング契約不一致
- **対象版**: Git HEAD `0fd86710adcff3882b6bd03631b38d42cdc4d866` / 初版計画一式
- **対象箇所**:
  - `42_spec_acp_workbench_and_ui.md` §3.1（`D-1515` `POST /api/board/reviewer`）
- **修正担当役**: `fm-dev-architect`
- **Evidence class**: `[code]`
- **Evidence**:
  - `packages/agent_workbench/lib/src/kanban_csrf.dart:"final headerToken = request.headers.value('x-csrf-token');"` および `packages/agent_workbench/test/kanban_renewal_server_api_test.dart:"headers: <String, String>{'X-CSRF-Token': mutatedToken}"` — 実装および全 API テストで使用されているヘッダ名は `X-CSRF-Token` であり、`X-Kanban-Token` は存在しない。
  - `packages/agent_workbench/lib/src/kanban_server.dart:"if (reason == 'SEGREGATION_OF_DUTIES_VIOLATION' ||"` — `KanbanServer._sendRpcError` は `SEGREGATION_OF_DUTIES_VIOLATION` / `BOT_MODE_REQUIRED`（`EPERM`）を **`HttpStatus.forbidden`（`403`）**、`CONFLICT` を `409`、`EINVAL` / `-32602` を `400` にマッピングしている。
- **未実施・未解決**:
  - `42_spec_acp_workbench_and_ui.md` §3.1 が `X-Kanban-Token` と誤記し、かつ `_sendRpcError` で `'EINVAL' / 'EPERM'`（職務分掌違反を含む）を `400 Bad Request` にマッピングするよう指示している。
- **次の作業への影響**:
  - 共通ヘルパー `_sendRpcError` の `SEGREGATION_OF_DUTIES_VIOLATION` マッピングを `403` から `400` に変更すると既存の職務分掌 HTTP テストと API 契約を破壊する。
- **対応候補**:
  - `42_spec_acp_workbench_and_ui.md` §3.1 のヘッダ名を `X-CSRF-Token` に修正し、エラー応答は既存 `KanbanServer._sendRpcError` の標準マッピング（`EINVAL` → `400`、`SEGREGATION_OF_DUTIES_VIOLATION` / `EPERM` → `403`、`ECONFLICT` → `409`、`ENOENT` → `404`）をそのまま利用する仕様に統一する。
- **解消を確認する方法**:
  - §3.1 が `X-CSRF-Token` と既存 `_sendRpcError`（`EPERM` → `403`）に整合していることを確認する。
- **指摘レベル**: `Must-fix`

---

### `RV-007` [`Must-fix`] `BoardCard.hasImplementer` メソッド名誤記、`executeCardRun` におけるステップ上限の `QUOTA_EXCEEDED` 誤分類、および `:review` ステップ上限停止→再開時の `BoardStateMachine` 遷移破綻

- **所見ID**: `RV-007`
- **分類**: 設計文書 × Ring 0 ドメイン契約・状態機械整合バグ
- **対象版**: Git HEAD `0fd86710adcff3882b6bd03631b38d42cdc4d866` / 初版計画一式
- **対象箇所**:
  - `42_spec_board_review_and_resume.md` §2.1〜§2.2（`D-1507`）、§3.2（`D-1508`）、§4.3〜§4.4（`D-1510`）、§5.3（`D-1511`）
- **修正担当役**: `fm-dev-architect`
- **Evidence class**: `[code]`
- **Evidence**:
  1. **未定義メソッド名**:
     - `packages/agent_domain/lib/src/board_card.dart:"bool hasImplementer(String personaId)"` — `BoardCard` の実在メソッド名は `hasImplementer` である（`42_spec_board_review_and_resume.md` §4.3 L145 および §5.3 L219 の `card.hasBeenImplementedBy(...)` は存在せず、`agent_domain` は変更禁止のためコンパイルエラーとなる）。
  2. **`BoardExecutionRunner.executeCardRun` での `QUOTA_EXCEEDED` 先行上書き**:
     - `packages/agent_runtime/lib/src/board/board_event_bus_runner.dart:"turnResult.error?.code == SyscallErrorCode.edquot"`（L1003-1025）— `MAX_STEPS_EXCEEDED` と `SYSCALL_QUOTA_EXCEEDED` はどちらも `SyscallErrorCode.edquot` / `StopReason.quotaExceeded` を返すため、現行 `executeCardRun` は `finally` 内でこれらを `quotaError`（トークン／コスト予算超過 `budgetExceeded: true`）として `coordinator.settleCardBudgetRun` に渡し、カードを `escalationReason: 'QUOTA_EXCEEDED'` で `needs_input` へ遷移させてしまう。その後 `_finalizeImplementationOutcome`（L595: `if (outcome.budgetExceeded) return;`）が早期リターンするため、`executeCardRun` 側で `MAX_STEPS_EXCEEDED` / `SYSCALL_QUOTA_EXCEEDED` を `quotaError`（トークン／コスト予算超過）から明確に除外しないと `STEP_LIMIT_REACHED` 分岐に到達しない。
  3. **`:review` セッションのステップ上限停止→「続けて」再開時の状態遷移破綻**:
     - `packages/agent_runtime/lib/src/board/workspace_task_ledger.dart:"state: BoardCardState.inProgress,"`（`prepareAnswerCardInput` L3556-3594）— 現行 `prepareAnswerCardInput` は `needs_input` からの回答／再開時に遷移先を `BoardCardState.inProgress`（`runPhase: 'task'`）へハードコードしている。
     - `packages/agent_domain/lib/src/board_card.dart:"const <BoardCardState>{BoardCardState.review}"`（`BoardStateMachine.evaluateTransition` L1422-1442, L1404-1419）— Ring 0 `BoardStateMachine`（変更禁止）は Bot による `done` 遷移を `fromState == BoardCardState.review` のみに厳格制限しており、`in_progress` からの `done` 遷移も `in_progress` からの差し戻し（`in_progress -> in_progress`）も `ECONFLICT: INVALID_BOARD_TRANSITION` で拒絶する。したがって `:review` セッション（`resumeTarget.contextId.endsWith(':review')`）を再開する際、`prepareAnswerCardInput` が `BoardCardState.review`（`runPhase: 'review'`, `personaId: resumeTarget.personaId`）へ戻さない限り、再開後のレビュー完了処理（`D-1508` + `D-1510`）が必ず失敗する。
- **未実施・未解決**:
  - 上記 3 点が `42_spec_board_review_and_resume.md` に反映されていない。
- **次の作業への影響**:
  - `WP-2` 実装時にコンパイルエラー（`hasBeenImplementedBy`）、ステップ上限到達時に `STEP_LIMIT_REACHED` ではなく予算超過 `QUOTA_EXCEEDED` になる不具合、および `:review` 再開後に承認も差し戻しもできなくなる状態遷移バグが発生する。
- **対応候補**:
  1. `42_spec_board_review_and_resume.md` §4.3・§5.3 の `card.hasBeenImplementedBy(...)` を `card.hasImplementer(...)` に修正する。
  2. §2.2 で `BoardExecutionRunner.executeCardRun`（L1003-1025）において `turnResult.error?.reason` が `'MAX_STEPS_EXCEEDED'` または `'SYSCALL_QUOTA_EXCEEDED'` の場合は（`cardBudgetErr` / `pcbPostRunErr` が併発していない限り）トークン予算超過 `quotaError`（`QUOTA_EXCEEDED`）に含めず、`stepLimitReached: true` として呼び出し元（`_finalizeImplementationOutcome` / `_finalizeReviewOutcome` または `pauseCardAtStepLimit`）へ引き渡すことを明記する。
  3. §3.2 で `WorkspaceTaskLedger.prepareAnswerCardInput` が `resumeTarget.contextId.endsWith(':review')` の場合に `state: BoardCardState.review`・`toState: BoardCardState.review`・`runPhase: 'review'`・`personaId: resumeTarget.personaId` へ復帰させる仕様を明記する。
- **解消を確認する方法**:
  - `42_spec_board_review_and_resume.md` に上記 3 点が明記され、`WP-2` のテスト観点に「実装ターンの上限停止→再開」と「`:review` ターンの上限停止→再開→`done` 遷移成功」の双方が含まれていることを確認する。
- **指摘レベル**: `Must-fix`

---

### `RV-008` [`Suggest`] Ring 3 子プロセス非同期実行中（`sys_spawn` 完了〜`sys_wait` 呼び出しの合間）のサブプロセス表示維持と、過去通知カードの「続けて」ボタン非活性化

- **所見ID**: `RV-008`
- **分類**: UX 堅牢性の任意改善
- **対象版**: Git HEAD `0fd86710adcff3882b6bd03631b38d42cdc4d866` / 初版計画一式
- **対象箇所**:
  - `42_spec_acp_workbench_and_ui.md` §1.1（`D-1513`）、§4.2（`D-1517`）、§4.5（`D-1518`）
- **修正担当役**: `fm-dev-architect`（任意採用）
- **Evidence class**: `[code]`
- **Evidence**:
  - `packages/agent_acp/lib/src/acp_event_mapper.dart:"if (pid != 1) {"` — `tool_call` / `tool_call_update` は `LeadAgent`（`pid == 1`）のシステムコールのみ通知する。`sys_spawn` 自体は `childPid` を返して即座に `completed` となり、その後 `LeadAgent` が `sys_wait` を呼んでいる間は `sys_wait`（`isSubprocess: true`）が進行中となるが、`sys_spawn` と `sys_wait` の間に別ツールや思考が入る瞬間は `activeTools` 上の `isSubprocess` が一旦空になり得る。
  - `packages/agent_workbench/web/js/04_pane_center_chat.js:"function buildTaskNotificationCardEl(entry)"` — チャット履歴内の通知カードは履歴エントリとして残るため、カードが再開・完了した後も古い通知カード上の「続けて」ボタンが押下可能のままだと `409 CARD_NOT_AWAITING_INPUT` を返す可能性がある。
- **未実施・未解決**:
  - 現計画のままでも `sys_wait` 実行中のサブプロセス表示および再開エラー時のトースト通知は機能するためゲートブロッカーではない。
- **次の作業への影響**:
  - 採用すれば表示のちらつき防止と二重クリック防止がより洗練される。
- **対応候補**:
  - （任意）`sys_spawn` 完了〜対応 `sys_wait` 完了（またはターン終了）まで `spawnedChildCount > 0` を保持してサブプロセスバッジを維持する。またチャット通知カードの「続けて」ボタンは `S.cards` 上で当該カードの現在 `state === 'needs_input'` のときのみ有効（または押下後に `disabled` 化）とする。
- **解消を確認する方法**:
  - 任意改善のためゲート判定対象外。
- **指摘レベル**: `Suggest`

---

### `RV-009` [`Suggest`] `kanban_renewal_server_api_test.dart` の全ルート CSRF／Origin 網羅テストへの新規 2 API 追加

- **所見ID**: `RV-009`
- **分類**: 回帰テスト網羅性の任意改善
- **対象版**: Git HEAD `0fd86710adcff3882b6bd03631b38d42cdc4d866` / 初版計画一式
- **対象箇所**:
  - `41_work_packages.md` §2.4 `WP-4`（または §2.5 `WP-5`）
- **修正担当役**: `fm-dev-taskplanner`（任意採用）
- **Evidence class**: `[code]`
- **Evidence**:
  - `packages/agent_workbench/test/kanban_renewal_server_api_test.dart:"expect(routes, hasLength(19));"` — 現行テストが全 POST エンドポイントに対する `X-CSRF-Token` 欠落・改ざん・外部 `Origin` の 403 拒否を一括検証している。
- **未実施・未解決**:
  - `WP-4` の新規テスト（`kanban_runtime_settings_and_ui_test.dart`）側で検証してもよいが、既存マトリクスにも `POST /api/settings/runtime` と `POST /api/board/reviewer` を追加するとセキュリティ回帰保護が一元化される。
- **次の作業への影響**:
  - 現計画でも新規テストで検証可能でありゲートブロッカーではない（編集する場合は所有権リストへの追加のみ注意）。
- **対応候補**:
  - `WP-4` の新規テスト内で両エンドポイントの CSRF／Origin 403 テストを実施するか、`kanban_renewal_server_api_test.dart` を `WP-4`（または `WP-5`）の所有に含めてルート一覧を 21 件へ拡張する。
- **解消を確認する方法**:
  - 任意改善のためゲート判定対象外。
- **指摘レベル**: `Suggest`

---

## 6. 未確定事項・残課題（Unknowns / Residuals）

- **外部未確定事項（Unknowns）**: **0 件**。すべての指摘は現行リポジトリ内の実在コードと既存テスト（`[code]` 根拠）から確定済みであり、追加の外部技術調査（`fm-dev-cheatsheet`）や利用者への要件再質問（`fm-dev-requirement`）は不要である。

---

## 7. `90_status.md` への反映材料（リーダー引き渡し用）

- **現在のゲート判定**: `not_ready`（`Critical: 0 件 / Must-fix: 7 件 / Suggest: 2 件`）
- **`PT-04` 完了記録案**:
  - 独立計画レビュー完了（`50_review_notes.md` 作成）。`00_memo.md` 全 6 項目の要件網羅性（`10`〜`30`）および Ring 0/1/2/3 アーキテクチャ境界は妥当と確認。一方で詳細設計書（`42_spec_*.md`）と `41_work_packages.md` に現行コード・既存テストと不整合な箇所を `Must-fix` 7 件（`RV-001`〜`RV-007`）検出。
- **次アクション（Scoped Revision & Re-check）**:
  1. **`fm-dev-architect`**:
     - `42_spec_model_and_runtime_limits.md` 改訂（`RV-001`: `ModelResolutionLayer.wireValue` を既存 `*_model` に統一・§1.3 `ModelResolver.toJson` 整合、`RV-002`: `acp_rpc_params.dart` 明記、`RV-005`: `LlmEnvLoader` / `ModelsConfigLoader` 探索順を現行 `currentDirectoryPath` 維持＋`parentWorkspaceDir` 挿入に修正）
     - `42_spec_board_review_and_resume.md` 改訂（`RV-004`: Mode A `TaskBoundTurnRunner` スナップショットの `workspaceBinding` 保存順序保証、`RV-007`: `card.hasImplementer` メソッド名修正・`executeCardRun` での `MAX_STEPS_EXCEEDED`/`SYSCALL_QUOTA_EXCEEDED` と `QUOTA_EXCEEDED` の分離・`prepareAnswerCardInput` での `:review` 再開時の `BoardCardState.review` 復帰）
     - `42_spec_acp_workbench_and_ui.md` 改訂（`RV-002`: `acp_rpc_params.dart` 明記、`RV-003`: CSS パスを `web/styles.css` に統一・`buildTaskNotificationCardEl` の `meta.toState === 'needs_input'`・`#ce-needs-input-answer`・`speaking_state` `personaId == null` クリア明記、`RV-006`: `X-CSRF-Token` と `_sendRpcError` `EPERM -> 403` 既存契約維持）
  2. **`fm-dev-taskplanner`**:
     - `41_work_packages.md` 改訂（`RV-001`: `WP-1` 完了チェックの `wireValue` 修正、`RV-002`: `WP-3` 排他所有ファイルへの `packages/agent_acp/lib/src/server/acp_rpc_params.dart` 追加、`RV-004`/`RV-007` に伴う `WP-2` 完了チェック補足）
  3. **`fm-dev-reviewer`**:
     - 上記改訂差分の解消確認（Delta Readiness Check）を実施し、`Must-fix` 0 件を確認して実装工程（`fm-dev-implement`）へゲート通過させる。

---

## 8. 改訂差分再確認記録（`PT-07` Delta Readiness Check — 最新判定）

- **再確認実施日**: 2026-12-10
- **確認対象改訂文書**:
  - `docs/plan_20261210_kanban_app_improvement/42_spec_model_and_runtime_limits.md`（`PT-05` 改訂版）
  - `docs/plan_20261210_kanban_app_improvement/42_spec_board_review_and_resume.md`（`PT-05` 改訂版）
  - `docs/plan_20261210_kanban_app_improvement/42_spec_acp_workbench_and_ui.md`（`PT-05` 改訂版）
  - `docs/plan_20261210_kanban_app_improvement/41_work_packages.md`（`PT-06` 改訂版）
  - 横断整合照合: `docs/plan_20261210_kanban_app_improvement/40_specification.md` および現行リポジトリコード（Git HEAD `0fd86710adcff3882b6bd03631b38d42cdc4d866`）

### 8.1 最新ゲート総合判定

- **最終ゲート判定**: **`ready`（`fm-dev-implement` の `WP-1`〜`WP-5` へ安全に着手可）**
- **未解消所見件数サマリ**:
  - **未解消 `Critical`**: **0 件**
  - **未解消 `Must-fix`**: **0 件**（初回 `Must-fix` 7 件 `RV-001`〜`RV-007` すべて解消確認済み）
  - **初回 `Suggest` 反映状況**: 2 件とも反映済み（`RV-008`, `RV-009`）
  - **新規 `Suggest`（非ブロッカー実装補足）**: **1 件**（`RV-010`）

### 8.2 `RV-001`〜`RV-009` 解消確認マトリクス（根拠箇所付き）

| 所見 ID | 初回区分 | 現在の状態 | 解消確認結果と改訂文書上の根拠アンカー |
| :---: | :---: | :---: | :--- |
| **`RV-001`** | `Must-fix` | **解消済み (`resolved`)** | `42_spec_model_and_runtime_limits.md` §1.1 / §1.3 / §4.1〜§4.2（`"persona_preferred_model"` 等）、`42_spec_acp_workbench_and_ui.md` §1.2 / §4.1 `D-1516`（`formatLayerLabel` の 8 分岐）、および `41_work_packages.md` `WP-1`（`"ModelResolutionLayer.wireValue 文字列"`）・`WP-4` のすべてで、実在コード `model_resolver.dart` と同一の末尾 `_model` 付き `wireValue`（`'turn_override'`, `'session_selected'`, `'persona_preferred_model'`, `'persona_fallback_model'`, `'cli_explicit_model'`, `'startup_fallback_model'`, `'default_model'`）に完全統一された。未実在の `_buildModelResolution` 記述も `ContextInspectionReport.toJson()` の実スキーマへ修正済み。 |
| **`RV-002`** | `Must-fix` | **解消済み (`resolved`)** | `42_spec_model_and_runtime_limits.md` §4 `D-1504` / §5 `D-1505`、`42_spec_acp_workbench_and_ui.md` §1 `D-1513` に `packages/agent_acp/lib/src/server/acp_rpc_params.dart`（`AcpServerConfig.kanbanMaxStepsPerTurn` および `AcpServerHost` の `resolveActiveWorkspaceCwd` / `getRuntimeSettingsJson` / `updateRuntimeSettings`）が明記され、`41_work_packages.md` §1.3 および §3 `WP-3` の排他所有リストに追加された（他 WP とのファイル重複 0 件を確認）。 |
| **`RV-003`** | `Must-fix` | **解消済み (`resolved`)** | `42_spec_acp_workbench_and_ui.md` 全体から非実在の `web/css/*` が除去され単一 `packages/agent_workbench/web/styles.css`（10 ファイル厳密構成維持）に統一された。さらに §4.5 / §4.6 で実在関数 `buildTaskNotificationCardEl(entry)` と `(meta.toState \|\| meta.rawState) === 'needs_input'`・実在入力欄 ID `#ce-needs-input-answer` に修正され、§2.3（`KanbanAcpBridge._isGroupChatActive` の `streamContextId` & `personaId == null` リセット）および §4.2（`\|\| 'default'` 評価前の `!payload.personaId && speakingState === 'idle'` 全体クリア）も漏れなく規定された。 |
| **`RV-004`** | `Must-fix` | **解消済み (`resolved`)** | `42_spec_board_review_and_resume.md` §2.3 `D-1507` および `41_work_packages.md` `WP-2` において、`TaskBoundTurnRunner.runTurn` の `finally` で `pcb` を `orig*` へ復元する **前** にスナップショットを採取し、かつ `workspaceName: boundTask.workspaceName`・`workspaceRoot: boundTask.workspaceRoot`・`workingChangeId` を明示渡しして `SnapshotWorkspaceBinding` を構築する契約および再起動復元テスト要件（`pcb.jjWorkspaceRoot == boundTask.workspaceRoot`）が明記された。 |
| **`RV-005`** | `Must-fix` | **解消済み (`resolved`)** | `42_spec_model_and_runtime_limits.md` §2.2 `D-1502` および `41_work_packages.md` `WP-1` において、直下 `{sessionCwd}/.env` と `~/.agent_os` の記述が削除され、既存 4 階層（`_processEnvironment` > `{sessionCwd}/.agent_os/...` > `{agentHomeDir}/.agent_os/...` > `{_currentDirectoryPath}/.agent_os/...`）を維持したまま `sessionCwd` 直後に `{HostPathUtils.inferMainRepositoryRoot(sessionCwd)}/.agent_os/{.env,models.json}` のみを挿入する仕様へ修正された。 |
| **`RV-006`** | `Must-fix` | **解消済み (`resolved`)** | `42_spec_acp_workbench_and_ui.md` §3.1 `D-1515` および `41_work_packages.md` `WP-4` において、CSRF ヘッダ名が実在の `X-CSRF-Token` に修正され、`KanbanServer._sendRpcError` の既存 HTTP ステータスマッピング契約（`SEGREGATION_OF_DUTIES_VIOLATION` / `BOT_MODE_REQUIRED`［`EPERM`］→ `403 Forbidden`、`ECONFLICT` → `409`、`ENOENT` → `404`、`EINVAL` / `-32602` → `400`）を変更せず維持することが明記された。 |
| **`RV-007`** | `Must-fix` | **解消済み (`resolved`)** | `42_spec_board_review_and_resume.md` §4 `D-1509` / §5 `D-1511` で実在の `card.hasImplementer(...)` に統一され、§2.2 `D-1507` で `BoardExecutionRunner.executeCardRun` におけるステップ上限停止（`kTurnStepLimitReasons`）の `quotaError`（`QUOTA_EXCEEDED`）除外が規定され、§3.3 `D-1508` で `:review` 再開時（`resumeTarget.contextId.endsWith(':review')`）に `WorkspaceTaskLedger.prepareAnswerCardInput` が `BoardCardState.review`（`runPhase: 'review'`, `personaId: resumeTarget.personaId`）へ復帰させる仕様（および `WP-2` 必須検証ケース）が追加された。`BoardEventKind` も `WP-2` 排他所有の `workspace_task_ledger.dart` 内に実在することを確認済み。 |
| **`RV-008`** | `Suggest` | **反映済み (`adopted`)** | `42_spec_acp_workbench_and_ui.md` §4.1〜§4.2 に `spawnedChildCount`（`sys_spawn` 開始〜`sys_wait` 完了／ターン終了までの保持）が追加され、§4.5 に `state.cards` 上の `liveCard` 状態照合による過去履歴通知カード「続けて」ボタンの `disabled`（「再開済み」）化が織り込まれた。 |
| **`RV-009`** | `Suggest` | **反映済み (`adopted`)** | `41_work_packages.md` `WP-4` にて、既存 `kanban_renewal_server_api_test.dart`（19 ルート固定アサーション）は非編集で保護し、`WP-4` 所有の新規テスト `kanban_improvement_bridge_and_server_test.dart` 内で新設・拡張 6 ルートすべての `X-CSRF-Token` 欠落・改ざん・外部 `Origin` に対する HTTP `403` 拒否を網羅検証する方針が明記された。 |

### 8.3 改訂による新規退行・排他所有権衝突の再検査と非ブロッカー補足（`RV-010`）

- **文書間整合・所有権再検査**:
  - `40_specification.md`・`42_spec_*.md`（3 本）・`41_work_packages.md` 間でエンドポイント名（`POST /api/permissions/policy`, `POST /api/model`, `GET` / `POST /api/settings/runtime`, `POST /api/board/answer`, `POST /api/board/review`）、JSON-RPC メソッド名、`wireValue`、変更対象ファイル集合が 100% 一致しており、複数 WP 間の編集ファイル衝突は **0 件** であることを確認した。

#### `RV-010` [`Suggest`] `WP-2` 実装時の `StopReason` 列挙値参照に関する軽微な補足（ゲート非ブロッカー）
- **所見ID**: `RV-010`
- **対象箇所**: `42_spec_board_review_and_resume.md` §2.1〜§2.3（`D-1507`）
- **Evidence class**: `[code]`
- **Evidence**: `packages/agent_domain/lib/src/stop_reason.dart:"enum StopReason {"` — 現行 `StopReason` の列挙子は `endTurn`, `needsInput`, `blocked`, `replanRequired`, `quotaExceeded`, `cancelled`, `refusal` の 7 種であり、`LeadAgent`（`process_runner.dart`）のステップ上限超過および `SyscallGate` のシステムコール上限超過はいずれも `stopReason: StopReason.quotaExceeded` ＋ `error.reason`（`'MAX_STEPS_EXCEEDED'` | `'SYSCALL_QUOTA_EXCEEDED'`）を返す（`StopReason.maxSteps` という列挙子は未定義であり、`stop_reason.dart` は変更対象外）。
- **実装時の扱い**: `WP-2` 実装者は `D-1507` の主判定条件である `kTurnStepLimitReasons.contains(turnResult.error?.reason)` をそのまま用いれば追加ファイル編集なしで正確に判定でき、計画変更やゲート差し戻しは不要である。

### 8.4 `90_status.md` への最終反映材料（リーダー引き渡し用）

- **`PT-07` 状態**: `done`（差分再確認完了、最終ゲート判定 **`ready`**）
- **未解消件数**: `Critical: 0 件 / Must-fix: 0 件`（初回 `RV-001`〜`RV-007` 全件解消・`RV-008`〜`RV-009` 反映確認済み、非ブロッカー実装補足 `Suggest: 1 件 [RV-010]`）
- **次工程移行判断**: 計画工程（`fm-dev-plan`）の全完了条件を満たしたため、`41_work_packages.md` の DAG（`{WP-1 -> WP-2 -> WP-3}` および並列可能な `{WP-4}` → 統合検証 `{WP-5}` → 独立受け入れ `{fm-dev-acceptance}`）に従って安全に実装工程（`fm-dev-implement`）へ移行できる。
