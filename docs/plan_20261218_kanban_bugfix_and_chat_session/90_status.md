tier: Full
state: accepting
worklog: disabled
env_manifest: /workspace/docs/plan_20261218_kanban_bugfix_and_chat_session/env_manifest.md
mode: normal

# 進捗管理正本（90_status.md）— `plan_20261218_kanban_bugfix_and_chat_session`

## 基本情報

- **プランディレクトリ**: `docs/plan_20261218_kanban_bugfix_and_chat_session/`
- **区分**: `Full`（`agent_kanban` / `agent_acp` / `agent_runtime` / `agent_drivers` / `agent_wire` / `agent_workbench` の複数パッケージ横断。新規 RPC 2 本・HTTP ルート 2 本・Read-Only syscall 1 本・Web UI 操作・E3 契約テスト更新を伴う）
- **元要望・合意前提**:
  1. 利用者依頼（2026-12-18）: 共有ボード `E:\ao_bots\shared_boards\board_1797599074349.md` の報告内容の不具合修正と、kanban app の 1on1/group chat における新しいセッションを開始する手段の追加。`ao-dev-plan` skill による修正プラン作成後、`ao-dev-framework` による実装依頼。
  2. 共有ボード報告の要約: `docs/plan_20261218_kanban_bugfix_and_chat_session/00_source_board.md`。
- **環境宣言**: `docs/plan_20261218_kanban_bugfix_and_chat_session/env_manifest.md`
- **指摘対応モード**: 通常（`Critical` / `Must-fix` のみ進行阻害、`Suggest` は記録して見送り可）
- **計画上の前提**:
  - 新しいセッションは現在の表示履歴と daemon のセッション文脈（タイムライン＋スナップショット＋in-memory セッション）を確認ダイアログ付きで削除する（旧履歴アーカイブ／復元 UI は対象外）。
  - Mode A のシングルチャットも新規セッション対象に含める（Mode A のグループチャットは対象外）。
- **反復上限（初回計画時に固定・累積）**:
  - 同一 REQ への差し戻し・確認再実行: REQ ごと累積 3 回
  - 再計画 `RP`: ゴール全体で累積 2 回

## 現在の進行

| 項目 | 内容 |
| --- | --- |
| 現在の工程 / 担当 | `accept`（実装・本体 E1 完了。独立受け入れ結果を転記済み、EX 承認待ち） / Ring 2 LeadAgent |
| 担当 leader の実行参照 | 本セッション `/workspace` 仮想ルート、作業チェンジ `changeId=tknkorwpmqwz` |
| 呼び出し元 / 返却先 | 利用者（`ao-dev-framework` 経由） / 残件は E2/EX 承認と AOT 独立再確認 |
| 工程の結果 | 実装完了・本体 E1 全合格（`dart analyze` 0 issues、全 8 パッケージ `dart test -j 4` **1,193 pass / 0 fail**、`stage3_architecture_and_purity_test.dart` **9/9 pass**、`mise run build` 成功）。独立受け入れ `pid=21` 判定: `REQ-05`/`REQ-07` **pass**、`REQ-01/02/03/04/06` **human-pending**（E1/E3 合格、E2 実ブラウザ観測の EX 承認待ち）、`REQ-08` **unverified**（隔離 WS に AOT `.exe` 不在で再現不可）。`fail` 0 件 |
| 基準ソース版 | 製品基準 `commitId=46e5463d1796a1fda9cc03f24f7d11e8707fec0b`（`changeId=zkkoomlsvuvt`）。作業チェンジ `tknkorwpmqwz`。受け入れ時点実測 `commitId=98d3790dbcca910174ed602c4d19f3734e0a4c94` |
| 採用計画 | 初回計画版 `r1`（`ready` 確定版） |
| 現在の作業 / 次の作業 | 利用者による E2/EX（実ブラウザ／実 UI 観測の代替承認）と、独立受け入れプロセスからの AOT 依存 E1 再確認（本体環境で再実行ログを提示）を待つ。承認後に `state: done`・`plan_index.md` 更新・`sys_tx_describe`/`sys_tx_squash` へ進む |
| 保留理由 / 再開条件 | `human-pending`（EX 承認待ち）と Ring 3 隔離 WS の AOT 再現不能。解消条件: 利用者が EX を承認し、本体ワークスペースの `stage3` 9/9・全 1,193 pass（記録済み）を独立受け入れに提示する |
| 反復累積カウント | REQ 差し戻し・確認再実行: 全 REQ 0/3 / ゴール全体 RP: 0/2 |

## 計画成果物マップ（Full 区分）

| 文書 | 担当役 | 保存先 | 状態 |
| --- | --- | --- | --- |
| 共有ボード報告（入力要約） | 利用者／Lead | `docs/plan_20261218_kanban_bugfix_and_chat_session/00_source_board.md` | 完成（SHA-256 記録済み） |
| 要望・背景・課題と仮説 | Lead | `docs/plan_20261218_kanban_bugfix_and_chat_session/10_claim.md` | 完成（SHA-256 記録済み） |
| 利用場面・範囲・対象外 | Lead | `docs/plan_20261218_kanban_bugfix_and_chat_session/20_app_requirement.md` | 完成（SHA-256 記録済み） |
| 要求・受入条件・検証 | Lead | `docs/plan_20261218_kanban_bugfix_and_chat_session/30_requirement.md` | 完成（実装補正反映・SHA-256 記録済み） |
| 全体設計・設計 ID マップ | Lead | `docs/plan_20261218_kanban_bugfix_and_chat_session/40_specification.md` | 完成（14,984 bytes・SHA-256 記録済み） |
| カンバン詳細設計 | Lead | `docs/plan_20261218_kanban_bugfix_and_chat_session/42_spec_kanban_dispatch_and_ui.md` | 完成（実装補正反映・SHA-256 記録済み） |
| `sys_board_get` 詳細設計 | Lead | `docs/plan_20261218_kanban_bugfix_and_chat_session/42_spec_board_get_syscall.md` | 完成（SHA-256 記録済み） |
| チャット新規セッション詳細設計 | Lead | `docs/plan_20261218_kanban_bugfix_and_chat_session/42_spec_chat_new_session.md` | 完成（SHA-256 記録済み） |
| ワークパッケージ分解 | Lead | `docs/plan_20261218_kanban_bugfix_and_chat_session/41_work_packages.md` | 完成（SHA-256 記録済み） |
| 独立計画レビュー所見 | Lead（reviewer 所見転記） | `docs/plan_20261218_kanban_bugfix_and_chat_session/50_review_notes.md` | 完成（`PT-04`/`PT-04b`、実装メモ追記） |
| 利用者向けレビュー案内 | Lead | `docs/plan_20261218_kanban_bugfix_and_chat_session/60_review_packet.md` | 完成（SHA-256 記録済み） |
| 環境宣言 | Lead | `docs/plan_20261218_kanban_bugfix_and_chat_session/env_manifest.md` | 完成（実装・AOT SHA-256・受け入れ結果反映済み） |
| 進捗管理正本 | Lead | `docs/plan_20261218_kanban_bugfix_and_chat_session/90_status.md` | 本ファイル（`state: accepting`） |

## 依頼中・予定作業（実装工程：完了、受け入れ結果転記済み・EX 承認待ち）

| 作業ID | 作業 / 対象REQ・設計ID・排他範囲 | 実行形態 / 依存 | 開始条件 | 状況 | 成果・次の条件 |
| --- | --- | --- | --- | --- | --- |
| `WP-1A` | カンバン dispatch / 作成ガード / 復元再投入（`REQ-01`, `REQ-03`, `[D-2101]`〜`[D-2103]`, `[D-2106]`, `[D-2108]`） | Lead 直接実装（worker `pid=8/11` は `MAX_STEPS_EXCEEDED`）/ 依存なし | 計画 `ready` | 完了（implemented） | `board_dispatch` RPC/HTTP/UI 配線、`dispatchCard`、`isCardQueued`、Bot 作成ガード、Bot 復元再投入。新規 `board_dispatch_and_ready_recovery_test.dart` 合格 |
| `WP-1B` | `sys_board_get` とカタログ／権限／マスク／I/O Cap（`REQ-04`, `[D-2109]`〜`[D-2111]`） | Lead 直接実装（worker `pid=9/12` は `MAX_STEPS_EXCEEDED`）/ 依存なし | 計画 `ready` | 完了（implemented） | `sys_board_get` 定義・スキーマ・カタログ 7 件・read 再スコープ・表示記述子。新規 `sys_board_get_test.dart`、`kanban_system_service_lifecycle_test.dart` 等合格 |
| `WP-2` | チャット新規セッション daemon/core（`REQ-05`, `[D-2112]`〜`[D-2115]`） | Lead 直接実装（worker `pid=10/13` は `MAX_STEPS_EXCEEDED`）/ 依存なし | 計画 `ready` | 完了（implemented） | `AcpMethods.chatNewSession`、`SessionSnapshotStore` 削除ヘルパ、`ActorSessionManager` リセット、`ChatRpcHandlers.onChatNewSession`。新規 `actor_session_chat_reset_test.dart` 合格 |
| `WP-3A` | Workbench HTTP / ブリッジ / ルート・エラー写像（`REQ-01`, `REQ-06`, `[D-2116]`, `[D-2118]`） | Lead 直接実装 / `WP-1A`, `WP-2` | Wave 1 完了 | 完了（implemented） | `/api/board/dispatch`・`/api/chat/new_session`、ブリッジ・プール無効化・Mode A 主セッション再オープン、ルート 52・CSRF 配列更新。新規 `kanban_dispatch_and_chat_session_server_test.dart` 合格 |
| `WP-3B` | Web UI（状態別開始・reason 文言・作成ダイアログ検証・新規セッション）（`REQ-01`, `REQ-02`, `REQ-03`, `REQ-06`, `[D-2104]`, `[D-2105]`, `[D-2107]`, `[D-2117]`） | Lead 直接実装 / Wave 1 | 計画 `ready` | 完了（implemented） | `startOrResumeCard` 状態分岐、`resolveBoardActionErrorMessage`、作成ダイアログ検証、`btn-chat-new-session` / `startNewChatSession`。`kanban_ui_assets.dart` 再生成済み。新規 UI テスト・既存 UI テスト合格 |
| `WP-4` | 契約同期テスト・ドキュメント・スキル・チートシート（`REQ-07`, `[D-2118]`, `[D-2119]`） | Lead 直接実装 / Wave 2 | Wave 2 完了 | 完了（implemented） | ACP 58 ルート、Kanban syscall 7、20+1 wire、Workbench 52 ルート、`no_kanban` 一覧、`docs/architect.md` / `feature.md` / `ref_app.md` / skill 同期 |
| `WP-5` | Ring 2 統合・Web 埋め込み生成・全テスト・AOT 再ビルド・E2（`REQ-08`, `[D-2120]`, `[D-2122]`, `[D-2123]`） | Ring 2（承認付き `sys_exec`）/ `WP-4` | WP-4 完了 | 完了（implemented） | `embed_web_assets.dart` 再生成、`mise run build` 成功（AOT 3 exe SHA-256 更新）、`dart analyze` 0 issues、全 8 パッケージ `dart test -j 4` **1,193 pass / 0 fail**、`stage3` **9/9 pass**。E2 実ブラウザ観測は EX 承認待ち |

## REQ の実装・受け入れ

| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `REQ-01` | `ready` カードの明示ディスパッチと UI 状態別開始ルーティング | `D-2101, D-2102, D-2103, D-2104` | 今回実装 | `board_dispatch_and_ready_recovery_test.dart`, `kanban_dispatch_and_chat_session_server_test.dart`, UI テスト／E2 観測 | `E1, E2, E3` | `WP-1A, WP-3A, WP-3B` | `implemented` | 本体 E1 合格（1,193 pass）・受け入れ E1/E3 pass（`pid=21`）。E2 実 daemon/ブラウザ観測未実施（EX） | `human-pending`（E2/EX 承認待ち） |
| `REQ-02` | UI エラーバナーの `err.reason` 主キー化と誤表示解消 | `D-2105, D-2118` | 今回実装 | UI 契約テスト・`kanban_workbench_server_test.dart`／E2 観測 | `E1, E2, E3` | `WP-3A, WP-3B` | `implemented` | 本体 E1 合格・受け入れ E1/E3 pass（`01_state_and_api.js:200-246` 21 reason＋未知フォールバック）。E2 409 文言観測未実施（EX） | `human-pending`（E2/EX 承認待ち） |
| `REQ-03` | `ready` サイレント滞留の根絶（作成ガード・再起動復元） | `D-2106, D-2107, D-2108` | 今回実装 | `board_dispatch_and_ready_recovery_test.dart`・`board_card_dependencies_test.dart`・UI テスト | `E1, E2, E3` | `WP-1A, WP-3B` | `implemented` | 本体 E1 合格・受け入れ E1/E3 pass（Bot 作成ガード・Bot 限定復元再投入）。E2 再起動復元観測未実施（EX） | `human-pending`（E2/EX 承認待ち） |
| `REQ-04` | `sys_board_get` による本文・受入条件・議論ログの可視化 | `D-2109, D-2110, D-2111` | 今回実装 | `sys_board_get_test.dart`・`kanban_system_service_lifecycle_test.dart`・契約テスト | `E1, E2, E3` | `WP-1B, WP-4` | `implemented` | 本体 E1 合格・受け入れ E1/E3 pass（`sys_board_get` 7 件カタログ/read スコープ/ガード、SyscallGate cap/redact）。E2 実 daemon 取得観測未実施（EX） | `human-pending`（E2/EX 承認待ち） |
| `REQ-05` | チャット新規セッション用 daemon RPC とセッション文脈リセット | `D-2112, D-2113, D-2114, D-2115` | 今回実装 | `actor_session_chat_reset_test.dart`・`acp_rpc_router_and_syscall_catalog_test.dart`・E3 | `E1, E3` | `WP-2` | `implemented` | 本体 E1 合格・受け入れ E1/E3 pass（`chat_rpc_handlers.dart:239-396`, `actor_session_manager.dart:1139` 以降） | `pass`（`pid=21`） |
| `REQ-06` | ワークベンチ HTTP API・ブリッジ・Web UI の新規セッション操作 | `D-2116, D-2117` | 今回実装 | `kanban_dispatch_and_chat_session_server_test.dart`・UI テスト・`bridge_router_and_server_routes_test.dart` | `E1, E2, E3` | `WP-3A, WP-3B` | `implemented` | 本体 E1 合格・受け入れ E1/E3 pass（ルート 52/CSRF/UI 配線）。E2 `acp_kanban_app` 実起動観測未実施（EX） | `human-pending`（E2/EX 承認待ち） |
| `REQ-07` | 契約同期・純粋性・ドキュメント・スキル同期 | `D-2118, D-2119, D-2121` | 今回実装 | `stage3_architecture_and_purity_test.dart`・ACP 契約テスト・ルートテスト | `E1, E3` | `WP-4` | `implemented` | 本体 E1 合格（stage3 9/9）・受け入れ E3-1〜E3-6 と契約テスト 3 本 pass（AOT 2 件は隔離 WS 要因） | `pass`（`pid=21`） |
| `REQ-08` | 回帰テスト・結合観測・Web 埋め込み・AOT 再ビルド | `D-2120, D-2122, D-2123` | 今回実装 | `dart analyze`・全パッケージ `dart test`・`embed_web_assets.dart`・`mise run build`・`stage3` | `E1, E2, E3` | `WP-5` | `implemented` | 本体 E1: `dart analyze` 0 issues、全 8 パッケージ `dart test -j 4` **1,193 pass / 0 fail**、`stage3` **9/9 pass**、`mise run build` 成功・AOT 3 exe SHA-256 記録済み。受け入れ: 隔離 WS に `build/*.exe` が無く AOT 依存 3 テスト再現不可（`+1190 -3` / stage3 `+7 -2`）。E2 実操作未実施（EX） | `unverified`（AOT 独立再確認・E2/EX 承認待ち） |

## 復元用履歴

- H-01: 計画開始（2026-12-18） / 製品基準 `commitId=46e5463d1796a1fda9cc03f24f7d11e8707fec0b`、計画作業 `changeId=tknkorwpmqwz` / 内容: 共有ボード報告・利用者追加要求を入力に、並列 explorer 3 体で現行実装を調査し、計画ドラフトを作成。
- H-02: 独立計画レビュー `PT-04`（2026-12-18） / `pid=6`（`task_0005`, `ao-dev-reviewer`） / `RV-001`/`RV-002`（Must-fix）と `RV-003`〜`RV-007`（Suggest）を返却 → 計画文書へ反映し `ready`。
- H-03: Gate 1 整備（2026-12-18） / `60_review_packet.md`・`env_manifest.md`・`docs/plan_index.md`・チートシート整備、`50_review_notes.md` 総合判定 `ready`。
- H-04: 実装 Wave 1〜2 起動（2026-12-18） / `workspace_worker` `pid=8`（`task_0007` WP-1A）、`pid=9`（`task_0008` WP-1B）、`pid=10`（`task_0009` WP-2）→ Supervisor retry `pid=11`/`pid=12`/`pid=13`。全 6 実行が `MAX_STEPS_EXCEEDED` で完了せず、成果回収不能。Lead は稼働中子 0 を確認後、直接実装へ切替。
- H-05: Lead 直接実装（2026-12-18） / 実行参照: Ring 2 LeadAgent / 対象版: `changeId=tknkorwpmqwz` / 内容: WP-1A（`KanbanRpcMethods.boardDispatch`, `BoardCoordinator.dispatchCard`, `BoardEventBusRunner.isCardQueued`, Bot 作成ガード, Bot 復元再投入, `BoardWorkflowRpcHandlers.onBoardDispatch`）、WP-1B（`sys_board_get` 定義/スキーマ/カタログ/read 再スコープ/マスク/I-O Cap/ヒント）、WP-2（`AcpMethods.chatNewSession`, `SessionSnapshotStore.deleteBySessionId/deleteByContextId`, `ActorSessionManager.resetChatSessions/resetChatSessionBySessionId`, `ChatRpcHandlers.onChatNewSession`）、WP-3A（Workbench ルート/ブリッジ/プール/エラー写像/定数）、WP-3B（`startOrResumeCard` 状態分岐、reason 文言解決、作成ダイアログ検証、`btn-chat-new-session` / `startNewChatSession`）、WP-4（契約テスト・文書・スキル同期）を実装。実装時の補正: 作成ガードは `autoStart: true` 時のみ、復元再投入は Bot モード限定、ルート数 52。既存 `agent_prompts_test.dart` のベースライン文言と UI テスト検査位置を現行実装に整合。
- H-06: 検証・Web 埋め込み・AOT 再ビルド（2026-12-18） / 実行参照: Ring 2 LeadAgent（承認済み `sys_exec`: `dart run .../embed_web_assets.dart`, `mise run build`） / 結果: `mise run build` 成功（AOT 3 exe 再生成、`env_manifest.md` にサイズ/SHA-256 記録）。本体ワークスペースで `dart analyze` 0 issues、全 8 パッケージ `dart test -j 4` **1,193 pass / 0 fail**、`stage3_architecture_and_purity_test.dart` **9/9 pass**。`.planworks/` 残留 0 件、競合なし。
- H-07: 独立受け入れ試行（2026-12-18） / `pid=14`（`task_0010`）は `MAX_STEPS_EXCEEDED`。`pid=15`（`task_0011`）・`pid=16`（`task_0012`）・`pid=19`（`task_0015`）は Ring 3 の `dart test` が承認未設定で `EPERM: TTY_MONOPOLY_DENIED`、E3 のみ確認し E1 未実行。`pid=17`（`task_0013`）は承認待ち heartbeat timeout。`pid=20`（`task_0016`）で `allowUserApproval: true` + `sys_request_approval` により `dart test` 実行可を確認。
- H-08: 独立受け入れ判定取得（2026-12-18） / `pid=21`（`task_0017`, `acceptance-verifier-6`, `allowUserApproval: true`） / 結果: `dart analyze` exit 0、隔離 WS 全 8 パッケージ `dart test -j 4` **+1190 -3**（失敗は AOT `.exe` 不在起因 3 件のみ）、`stage3` **+7 -2**（AOT 2 件のみ環境要因）、E3 実装アンカー確認。判定: `REQ-05`・`REQ-07` **pass**、`REQ-01/02/03/04/06` **human-pending**（E1/E3 は合格、E2 実ブラウザ観測が未実施で EX 承認待ち）、`REQ-08` **unverified**（AOT 依存 E1 を隔離 WS で再現不能）。`fail` 0 件。本体ワークスペースで 1,193 pass / stage3 9/9 の追試結果を `env_manifest.md` §4 に記録。
