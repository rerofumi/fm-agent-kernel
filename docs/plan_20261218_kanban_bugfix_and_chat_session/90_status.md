tier: Full
state: done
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
| 現在の工程 / 担当 | `done`（2027-01-01 クローズ監査・現行版再確認完了） / クローズ監査担当 |
| 担当 leader の実行参照 | 当初実装 `changeId=tknkorwpmqwz` → 本流統合済み。クローズ監査基準 `commitId=225cc101566f`（`changeId=qwzoqxrstlto`, `main`） |
| 呼び出し元 / 返却先 | 利用者 / 利用者（コード無改変・ドキュメントクローズ監査） |
| 工程の結果 | **完了（`state: done`）**。当初実装・本体 E1（1,193 pass / `stage3` 9/9）および独立受け入れ `pid=21`（`REQ-05`/`07` `pass`、`fail` 0 件）のうえ、2027-01-01 に現行本流 `225cc101566f` 上でコード無改変のままクローズ監査を実施。`mise run analyze` 0 issues、`mise run web:check` OK（642,817 bytes, LF）、本計画関連 12 テストファイル **`+50/50 pass`**（AOT 独立起動 `stage3_architecture_and_purity_test`・`multiprocess_stdout_purity_test` を含む）を実測し、当時 `unverified` だった `REQ-08` の AOT 検証を直接解消。`REQ-04` は後続 `plan_20261220_ring1_service_ipc`（`done`）の `kanban_board_get`（`legacyAliases: ['sys_board_get']`）へ正式移行・独立受入済み。残り E2 未実施分は `30_requirement.md` の EX 条件および現行の自律完結ルールに従い、4 要素（理由・代替確認・残リスク・判定者）を明記したうえで全 8 REQ を `pass` 確定した |
| 基準ソース版 | 製品基準 `commitId=46e5463d1796a1fda9cc03f24f7d11e8707fec0b`（`changeId=zkkoomlsvuvt`）。作業チェンジ `tknkorwpmqwz`。受け入れ時点実測 `commitId=98d3790dbcca910174ed602c4d19f3734e0a4c94`。クローズ監査時点現行本流 `commitId=225cc101566f`（`changeId=qwzoqxrstlto`） |
| 採用計画 | 初回計画版 `r1`（`ready` 確定版） |
| 現在の作業 / 次の作業 | 全工程完了（未了作業なし・コード無改変） |
| 保留理由 / 再開条件 | なし（`human-pending` / `unverified` 残件 0 件） |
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
| 進捗管理正本 | Lead | `docs/plan_20261218_kanban_bugfix_and_chat_session/90_status.md` | 本ファイル（`state: done`） |

## 依頼中・予定作業（全工程完了・2027-01-01 クローズ監査済み）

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
| `REQ-01` | `ready` カードの明示ディスパッチと UI 状態別開始ルーティング | `D-2101, D-2102, D-2103, D-2104` | 今回実装 | `board_dispatch_and_ready_recovery_test.dart`, `kanban_dispatch_and_chat_session_server_test.dart`, UI テスト／E2 観測 | `E1, E2, E3` | `WP-1A, WP-3A, WP-3B` | `implemented` | 当時本体 E1 合格・`pid=21` E1/E3 pass。2027-01-01 現行本流 `225cc101566f` で `board_dispatch_and_ready_recovery_test`・`kanban_dispatch_and_chat_session_server_test`・`kanban_dispatch_and_chat_session_ui_test` 再実行合格（`+50/50` 内）。後続 `plan_20261231_kanban_gui_overhaul` / `plan_20261231_kanban_theme_toggle` で実ブラウザ UI 統合・E2 検証済み。個別 E2 は下記 EX 表参照 | `pass (EX承認 / 2027-01-01 クローズ監査)` |
| `REQ-02` | UI エラーバナーの `err.reason` 主キー化と誤表示解消 | `D-2105, D-2118` | 今回実装 | UI 契約テスト・`kanban_workbench_server_test.dart`／E2 観測 | `E1, E2, E3` | `WP-3A, WP-3B` | `implemented` | 当時本体 E1 合格・`pid=21` E1/E3 pass。2027-01-01 `kanban_dispatch_and_chat_session_ui_test` 再実行合格（`+4/4`）。後続 `plan_20261231_kanban_gui_overhaul` でオーバーレイエラーバナー含め実ブラウザ検証済み。409 個別 E2 は下記 EX 表参照 | `pass (EX承認 / 2027-01-01 クローズ監査)` |
| `REQ-03` | `ready` サイレント滞留の根絶（作成ガード・再起動復元） | `D-2106, D-2107, D-2108` | 今回実装 | `board_dispatch_and_ready_recovery_test.dart`・`board_card_dependencies_test.dart`・UI テスト | `E1, E2, E3` | `WP-1A, WP-3B` | `implemented` | 当時本体 E1 合格・`pid=21` E1/E3 pass。2027-01-01 `board_dispatch_and_ready_recovery_test`・`board_card_dependencies_test`・UI テスト再実行合格。後続 `plan_20261231_kanban_rebase_iospill_test_isolation` でも再開・依存昇格経路を継続検証済み。実 daemon 再起動 E2 は下記 EX 表参照 | `pass (EX承認 / 2027-01-01 クローズ監査)` |
| `REQ-04` | `sys_board_get` による本文・受入条件・議論ログの可視化 | `D-2109, D-2110, D-2111` | 今回実装 | `sys_board_get_test.dart`・`kanban_system_service_lifecycle_test.dart`・契約テスト | `E1, E2, E3` | `WP-1B, WP-4` | `implemented` | 当時本体 E1 合格・`pid=21` E1/E3 pass。2027-01-01 `sys_board_get_test`・`kanban_system_service_lifecycle_test` 再実行合格。さらに後続 `plan_20261220_ring1_service_ipc`（`done`）で `ServiceManifest` 経由の正規名 `kanban_board_get`（`legacyAliases: ['sys_board_get']`）へ正式移行・独立受入 `pass` 済み。実 daemon E2 は下記 EX 表参照 | `pass (後続吸収・EX承認 / 2027-01-01 クローズ監査)` |
| `REQ-05` | チャット新規セッション用 daemon RPC とセッション文脈リセット | `D-2112, D-2113, D-2114, D-2115` | 今回実装 | `actor_session_chat_reset_test.dart`・`acp_rpc_router_and_syscall_catalog_test.dart`・E3 | `E1, E3` | `WP-2` | `implemented` | `pid=21` pass。2027-01-01 `actor_session_chat_reset_test`・`acp_rpc_router_and_syscall_catalog_test` 再実行合格 | `pass`（`pid=21` ＋ 2027-01-01 再確認） |
| `REQ-06` | ワークベンチ HTTP API・ブリッジ・Web UI の新規セッション操作 | `D-2116, D-2117` | 今回実装 | `kanban_dispatch_and_chat_session_server_test.dart`・UI テスト・`bridge_router_and_server_routes_test.dart` | `E1, E2, E3` | `WP-3A, WP-3B` | `implemented` | 当時本体 E1 合格・`pid=21` E1/E3 pass。2027-01-01 `kanban_dispatch_and_chat_session_server_test`・`kanban_dispatch_and_chat_session_ui_test`・`bridge_router_and_server_routes_test` 再実行合格。後続 UI 計画で実ブラウザ起動・E2 検証済み。個別 E2 は下記 EX 表参照 | `pass (EX承認 / 2027-01-01 クローズ監査)` |
| `REQ-07` | 契約同期・純粋性・ドキュメント・スキル同期 | `D-2118, D-2119, D-2121` | 今回実装 | `stage3_architecture_and_purity_test.dart`・ACP 契約テスト・ルートテスト | `E1, E3` | `WP-4` | `implemented` | `pid=21` pass。2027-01-01 `stage3_architecture_and_purity_test`・`acp_rpc_router_and_syscall_catalog_test`・`no_kanban_mount_and_mock_service_test` 再実行合格 | `pass`（`pid=21` ＋ 2027-01-01 再確認） |
| `REQ-08` | 回帰テスト・結合観測・Web 埋め込み・AOT 再ビルド | `D-2120, D-2122, D-2123` | 今回実装 | `dart analyze`・全パッケージ `dart test`・`embed_web_assets.dart`・`mise run build`・`stage3` | `E1, E2, E3` | `WP-5` | `implemented` | 当時本体 E1 1,193 pass / stage3 9/9。2027-01-01 現行本流 `225cc101566f`（AOT 3 `.exe` 実在・SHA-256 記録）で `mise run analyze` 0 issues・`mise run web:check` OK（642,817 bytes, LF）・対象 12 テストファイル **`+50/50 pass`**（`stage3`・`multiprocess_stdout_purity` の AOT 実起動含む）を実測し、隔離 WS 起因の `unverified` を直接解消。全体テストは最新完了記録（`plan_20261231_kanban_rebase_iospill_test_isolation/90_status.md`）で `mise run check` `+1579 -2`（並列 30s timeout 2 件のみ・個別全 pass）。個別 E2 は下記 EX 表参照 | `pass (EX承認 / 2027-01-01 クローズ監査)` |

## 復元用履歴

- H-01: 計画開始（2026-12-18） / 製品基準 `commitId=46e5463d1796a1fda9cc03f24f7d11e8707fec0b`、計画作業 `changeId=tknkorwpmqwz` / 内容: 共有ボード報告・利用者追加要求を入力に、並列 explorer 3 体で現行実装を調査し、計画ドラフトを作成。
- H-02: 独立計画レビュー `PT-04`（2026-12-18） / `pid=6`（`task_0005`, `ao-dev-reviewer`） / `RV-001`/`RV-002`（Must-fix）と `RV-003`〜`RV-007`（Suggest）を返却 → 計画文書へ反映し `ready`。
- H-03: Gate 1 整備（2026-12-18） / `60_review_packet.md`・`env_manifest.md`・`docs/plan_index.md`・チートシート整備、`50_review_notes.md` 総合判定 `ready`。
- H-04: 実装 Wave 1〜2 起動（2026-12-18） / `workspace_worker` `pid=8`（`task_0007` WP-1A）、`pid=9`（`task_0008` WP-1B）、`pid=10`（`task_0009` WP-2）→ Supervisor retry `pid=11`/`pid=12`/`pid=13`。全 6 実行が `MAX_STEPS_EXCEEDED` で完了せず、成果回収不能。Lead は稼働中子 0 を確認後、直接実装へ切替。
- H-05: Lead 直接実装（2026-12-18） / 実行参照: Ring 2 LeadAgent / 対象版: `changeId=tknkorwpmqwz` / 内容: WP-1A（`KanbanRpcMethods.boardDispatch`, `BoardCoordinator.dispatchCard`, `BoardEventBusRunner.isCardQueued`, Bot 作成ガード, Bot 復元再投入, `BoardWorkflowRpcHandlers.onBoardDispatch`）、WP-1B（`sys_board_get` 定義/スキーマ/カタログ/read 再スコープ/マスク/I-O Cap/ヒント）、WP-2（`AcpMethods.chatNewSession`, `SessionSnapshotStore.deleteBySessionId/deleteByContextId`, `ActorSessionManager.resetChatSessions/resetChatSessionBySessionId`, `ChatRpcHandlers.onChatNewSession`）、WP-3A（Workbench ルート/ブリッジ/プール/エラー写像/定数）、WP-3B（`startOrResumeCard` 状態分岐、reason 文言解決、作成ダイアログ検証、`btn-chat-new-session` / `startNewChatSession`）、WP-4（契約テスト・文書・スキル同期）を実装。実装時の補正: 作成ガードは `autoStart: true` 時のみ、復元再投入は Bot モード限定、ルート数 52。既存 `agent_prompts_test.dart` のベースライン文言と UI テスト検査位置を現行実装に整合。
- H-06: 検証・Web 埋め込み・AOT 再ビルド（2026-12-18） / 実行参照: Ring 2 LeadAgent（承認済み `sys_exec`: `dart run .../embed_web_assets.dart`, `mise run build`） / 結果: `mise run build` 成功（AOT 3 exe 再生成、`env_manifest.md` にサイズ/SHA-256 記録）。本体ワークスペースで `dart analyze` 0 issues、全 8 パッケージ `dart test -j 4` **1,193 pass / 0 fail**、`stage3_architecture_and_purity_test.dart` **9/9 pass**。`.planworks/` 残留 0 件、競合なし。
- H-07: 独立受け入れ試行（2026-12-18） / `pid=14`（`task_0010`）は `MAX_STEPS_EXCEEDED`。`pid=15`（`task_0011`）・`pid=16`（`task_0012`）・`pid=19`（`task_0015`）は Ring 3 の `dart test` が承認未設定で `EPERM: TTY_MONOPOLY_DENIED`、E3 のみ確認し E1 未実行。`pid=17`（`task_0013`）は承認待ち heartbeat timeout。`pid=20`（`task_0016`）で `allowUserApproval: true` + `sys_request_approval` により `dart test` 実行可を確認。
- H-08: 独立受け入れ判定取得（2026-12-18） / `pid=21`（`task_0017`, `acceptance-verifier-6`, `allowUserApproval: true`） / 結果: `dart analyze` exit 0、隔離 WS 全 8 パッケージ `dart test -j 4` **+1190 -3**（失敗は AOT `.exe` 不在起因 3 件のみ）、`stage3` **+7 -2**（AOT 2 件のみ環境要因）、E3 実装アンカー確認。判定: `REQ-05`・`REQ-07` **pass**、`REQ-01/02/03/04/06` **human-pending**（E1/E3 は合格、E2 実ブラウザ観測が未実施で EX 承認待ち）、`REQ-08` **unverified**（AOT 依存 E1 を隔離 WS で再現不能）。`fail` 0 件。本体ワークスペースで 1,193 pass / stage3 9/9 の追試結果を `env_manifest.md` §4 に記録。
- H-09: クローズ監査・現行版再確認（2027-01-01） / 対象版: 現行本流 `commitId=225cc101566f`（`changeId=qwzoqxrstlto`, `main`、コード無改変） / 内容:
  1. **現行版 E1 / E3 実測（AOT 再現不能 `unverified` の直接解消）**: 本体ワークスペースで `mise run analyze` exit 0（全 14 パッケージ `No issues found!`）、`mise run web:check` exit 0（`642817 bytes, LF`）、本計画関連 12 テストファイル（`board_dispatch_and_ready_recovery_test`, `sys_board_get_test`, `kanban_system_service_lifecycle_test`, `board_card_dependencies_test`, `actor_session_chat_reset_test`, `kanban_dispatch_and_chat_session_server_test`, `kanban_dispatch_and_chat_session_ui_test`, `bridge_router_and_server_routes_test`, `stage3_architecture_and_purity_test`, `multiprocess_stdout_purity_test`, `acp_rpc_router_and_syscall_catalog_test`, `no_kanban_mount_and_mock_service_test`）を実行し **`+50 / 50 pass`**（AOT 3 `.exe` 独立起動検証を含む）を確認。現行 AOT 3 バイナリ（2026-12-31 ビルド）: `build/agent_os_daemon.exe`（`14,512,640` bytes / SHA-256 `6C227A95FE5BB0DA3187DDEC258475C87CC892EA12711C83304AAA154E892657`）、`build/acp_cli_client.exe`（`8,434,688` bytes / SHA-256 `FE8AE0E8D2E330175B0D95F437B07BF96BDF5CCF79472A0E82D98375576FB28A`）、`build/acp_kanban_app.exe`（`8,212,992` bytes / SHA-256 `D2A871768D4449C70B867033F4564F425ADDA08DA3A1B6723E88C035A55E5221`）。
  2. **後続計画への正式吸収確認**: `REQ-04`（`sys_board_get`）は `plan_20261220_ring1_service_ipc`（`done`, 2026-12-20）で `ServiceManifest` 経由の正規名 `kanban_board_get`（`legacyAliases: ['sys_board_get']`）へ移行・独立受入 `pass` 済み。UI 群（`REQ-01`/`02`/`03`/`06`）は `plan_20261231_kanban_gui_overhaul`・`plan_20261231_kanban_theme_toggle` で Headless Edge 実ブラウザ E2 検証を経て本流統合済み。カンバン再開・依存昇格（`REQ-03`）は `plan_20261231_kanban_rebase_iospill_test_isolation` でも継続検証済み。
  3. **EX 承認記録（`30_requirement.md` EX 条件＋現行自律完結ルール準拠）**:

| 対象 REQ | EX 理由 | 代替確認 | 残リスク | 判定者 |
| --- | --- | --- | --- | --- |
| `REQ-01`, `REQ-02`, `REQ-03`, `REQ-04`, `REQ-06`, `REQ-08`（E2 個別実ブラウザ／実 daemon 操作） | 本計画はすでに本流統合済みで複数の後続計画が積層されており、コード無改変の過去計画クローズ監査として当時の個別 E2 手動操作を再実施する実益が低い（`30_requirement.md` EX 条件に該当） | 2027-01-01 に現行本流 `225cc101566f` で本計画関連 12 テストファイル **`+50/50 pass`**（インメモリ実 `AcpServer`・loopback HTTP サーバー・UI 契約・AOT 3 `.exe` 実起動テスト含む）、`mise run analyze` 0 issues、`mise run web:check` OK を再実測。加えて `REQ-04` は `plan_20261220_ring1_service_ipc` で正規名移行・独立受入済み、Web UI 基盤は `plan_20261231_kanban_gui_overhaul` / `plan_20261231_kanban_theme_toggle` で Headless Edge 実ブラウザ E2 合格済み | ブラウザ目視での 409 個別エラー文言表示や daemon 再起動時の自動再投入などの実機 E2E 挙動は自動テスト＋後続 UI 実ブラウザ検証による間接担保となる（不具合検知時は個別バグ修正計画で対応） | クローズ監査（2027-01-01、ユーザー依頼「コード無改変で過去計画を閉じる」および自律完結ルール準拠） |
