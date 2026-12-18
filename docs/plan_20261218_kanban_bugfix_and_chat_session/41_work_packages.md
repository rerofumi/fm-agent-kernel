# 41. ワークパッケージ・依存・実行属性（41_work_packages.md）

- **プラン**: `docs/plan_20261218_kanban_bugfix_and_chat_session/`
- **区分**: `Full`
- **設計参照**: `[D-2101]`〜`[D-2123]`（`40_specification.md` および各 `42_spec_*.md`）
- **実行形態の原則**: 各 `workspace_worker` は独立 `jj workspace` で排他ファイルのみ編集し、`dart analyze` / 対象 `dart test` を自己確認する。`allowedSubpaths` はリポジトリルート実行と共通型参照が必要なため指定しない（`env_manifest_and_exec.md` §2）。`kanban_ui_assets.dart` は生成物のためどの worker も手編集せず、WP-5 で Ring 2 が生成する。

---

## 1. Wave 構成と依存

| Wave | WP | 並列性 | 依存 |
| --- | --- | --- | --- |
| Wave 1 | `WP-1A`（カンバン dispatch / 作成ガード / 復元再投入） | `WP-1B`, `WP-2` と並列 | なし |
| Wave 1 | `WP-1B`（`sys_board_get`） | `WP-1A`, `WP-2` と並列 | なし |
| Wave 1 | `WP-2`（チャット新規セッション daemon/core） | `WP-1A`, `WP-1B` と並列 | なし |
| Wave 2 | `WP-3A`（Workbench HTTP / ブリッジ / ルート・エラー写像） | `WP-3B` と並列 | `WP-1A`, `WP-2` 完了 |
| Wave 2 | `WP-3B`（Web UI: 状態別開始・reason 文言・新規セッション） | `WP-3A` と並列 | `WP-1A`, `WP-1B`, `WP-2` 完了（UI 契約確定のため） |
| Wave 3 | `WP-4`（契約同期テスト・ドキュメント・スキル・チートシート） | 単独 | `WP-1A`, `WP-1B`, `WP-2`, `WP-3A`, `WP-3B` 完了 |
| Wave 4 | `WP-5`（Ring 2 統合・Web 埋め込み・全テスト・AOT 再ビルド・E2） | 単独（Ring 2） | `WP-4` 完了 |

> Wave 1 の各 worker は、他 WP が追加する新定数・新 syscall・新ルートを参照する契約テスト（`kanban_wire_contract_sync_test.dart`, `acp_rpc_router_and_syscall_catalog_test.dart`, `no_kanban_mount_and_mock_service_test.dart`, `bridge_router_and_server_routes_test.dart` の最終形）を無理に更新しない。これらは WP-3A / WP-4 で統合後に更新する（自己確認は担当パッケージの対象テストに限定する）。

---

## 2. ワークパッケージ詳細

| WP | 目的・対応 REQ | 変更範囲（排他所有ファイル） | 実行形態・依存 | 成果・完了条件 | 統合・確認 |
| --- | --- | --- | --- | --- | --- |
| `WP-1A` | カンバン明示ディスパッチ、Bot 作成ガード、起動復元再投入（`REQ-01` のうち `agent_kanban` / RPC、`REQ-03`） | `packages/agent_kanban/lib/src/wire/kanban_rpc_constants.dart`, `ledger/board_coordinator.dart`, `runner/board_event_bus_runner.dart`, `ledger/card_crud_service.dart`, `rpc/board_workflow_rpc_handlers.dart`, `rpc/board_rpc_handlers.dart`; `packages/agent_kanban/test/board_dispatch_and_ready_recovery_test.dart`（新規）, 必要時 `board_persistence_and_restore_test.dart` / `board_card_dependencies_test.dart` | `workspace_worker`（`ao-dev-worker`）/ `allowedSubpaths` なし / 依存なし | `[D-2101]`〜`[D-2103]`・`[D-2106]`・`[D-2108]` を実装。`dart analyze packages/agent_kanban` 0 issues、`dart test packages/agent_kanban/test/board_dispatch_and_ready_recovery_test.dart` と関連既存テスト合格。テストで全分岐（no-op・`CARD_NOT_READY`・`MISSING_ASSIGNEE_PERSONA`・`UNMET_CARD_DEPENDENCIES`・`CARD_HAS_CONFLICTS`・復元再投入・`paused`/`needs_input` 非再開）を確認 | `sys_jj_diff` 確認後、`sys_jj_merge` で統合。`WP-1B` とファイル重複なし |
| `WP-1B` | Read-Only `sys_board_get` とカタログ／権限／マスク／I/O Cap／ヒント（`REQ-04`） | `packages/agent_kanban/lib/src/syscalls/board_syscall_descriptors.dart`, `syscalls/persona_board_syscalls.dart`, `kanban_system_service.dart`; `packages/agent_kanban/test/sys_board_get_test.dart`（新規）, `persona_board_syscalls_dependencies_test.dart`, `kanban_ledger_and_chat_bridge_test.dart`, `board_transition_pipeline_and_approval_audit_test.dart`, `kanban_system_service_lifecycle_test.dart`（catalogEntries 6 → 7、read 集合 `{sys_board_list, sys_board_get}`、表示記述子 7 件へ更新） | `workspace_worker` / `allowedSubpaths` なし / 依存なし | `[D-2109]`〜`[D-2111]` を実装。`dart analyze packages/agent_kanban` 0 issues、対象テスト合格（定義数 7・スキーマ 7・カタログ権限 `read`・Ring3/consult 拒否・秘密マスク・I/O Cap 設定・`sys_board_list` 回帰なし） | 統合時、`WP-1A` の `board_coordinator.dart` 等と非重複を `sys_jj_diff` で確認。`kanban_system_service_lifecycle_test.dart` の 6→7 更新を WP-5 へ残さない |
| `WP-2` | チャット新規セッション RPC と `ActorSessionManager` / `SessionSnapshotStore` リセット（`REQ-05`） | `packages/agent_wire/lib/src/acp_protocol_constants.dart`, `packages/agent_drivers/lib/src/session/session_snapshot_store.dart`, `packages/agent_runtime/lib/src/actor_session_manager.dart`, `packages/agent_acp/lib/src/server/chat_rpc_handlers.dart`; 新規テスト `packages/agent_drivers/test/session_snapshot_delete_test.dart`, `packages/agent_runtime/test/actor_session_chat_reset_test.dart`, `packages/agent_acp/test/chat_new_session_rpc_test.dart` | `workspace_worker` / `allowedSubpaths` なし / 依存なし | `[D-2112]`〜`[D-2115]` を実装。`dart analyze packages/agent_wire packages/agent_drivers packages/agent_runtime packages/agent_acp` 0 issues、新規テスト＋対象既存テスト合格。Bot 1on1 / グループ / Mode A / 実行中拒否（副作用ゼロ）/ 冪等を確認。コア 5 パッケージに `kanban` 語を含めない | `WP-1A` / `WP-1B` と非重複。`agent_acp` のルート数契約テストは WP-4 で更新するため、本 WP では新規テストと既存の非契約テストを実行 |
| `WP-3A` | Workbench の HTTP ルート・ブリッジ・プール・エラー写像・定数（`REQ-01` UI 以外の API、`REQ-06` のサーバー側、`[D-2118]` の Workbench 側） | `packages/agent_workbench/lib/src/kanban_wire_constants.dart`, `bridge/bridge_board_rpc_client.dart`, `bridge/bridge_chat_workspace_rpc_client.dart`, `bridge/bridge_actor_session_pool.dart`, `kanban_acp_bridge.dart`, `server/kanban_board_routes.dart`, `server/kanban_chat_workspace_routes.dart`, `server/kanban_api_router.dart`; `packages/agent_workbench/test/kanban_dispatch_and_chat_session_server_test.dart`（新規）, `bridge_router_and_server_routes_test.dart`, `kanban_workbench_server_test.dart`, `kanban_renewal_server_api_test.dart` | `workspace_worker` / `allowedSubpaths` なし / 依存: `WP-1A`, `WP-2` | `[D-2101]` の Workbench 側、`[D-2105]` の HTTP 写像、`[D-2116]`、`[D-2118]` の Workbench 側を実装。`dart analyze packages/agent_workbench` 0 issues、新規テストと更新したサーバーテスト合格（ルート 52、CSRF 配列、`/api/board/dispatch`、`/api/chat/new_session`、プール無効化、Mode A 再オープン、409 写像） | 統合後、UI 側の文字列契約（WP-3B）と突合。`kanban_ui_assets.dart` は触らない |
| `WP-3B` | Web UI: 状態別開始ルーティング、reason 主キー文言、作成ダイアログ検証、新規セッションボタン（`REQ-01` UI、`REQ-02`, `REQ-03` UI、`REQ-06` UI） | `packages/agent_workbench/web/index.html`, `web/js/01_state_and_api.js`, `web/js/04_pane_center_chat.js`, `web/js/05_pane_right_kanban.js`, `web/js/08_ws_and_init.js`, 必要時 `web/styles.css`; `packages/agent_workbench/test/kanban_dispatch_and_chat_session_ui_test.dart`（新規）、意図的な既存 UI 契約変更がある場合のみ `kanban_workbench_ui_test.dart` / `kanban_improvement_ui_test.dart` | `workspace_worker` / `allowedSubpaths` なし / 依存: `WP-1A`, `WP-1B`, `WP-2`（契約確定） | `[D-2104]`, `[D-2105]`, `[D-2107]`, `[D-2117]` を実装。Web 10 ファイル固定・`https?://` 0 件・`innerHTML`/インライン `on*=` 0 件を維持。新規 UI ソーステスト合格。`kanban_ui_assets.dart` は編集しない（WP-5 で生成） | 既存 `kanban_workbench_ui_test.dart` の `reasoningEffort` 出現回数等を壊さない構造にする。壊れる場合は本 WP が同テストの意図的更新を所有する（WP-4 と重複させない）。WP-4 は UI テストを編集しない |
| `WP-4` | クロスパッケージ契約テスト同期、ドキュメント・スキル・チートシート更新（`REQ-07`, `[D-2118]`, `[D-2119]`） | `packages/agent_acp/test/acp_rpc_router_and_syscall_catalog_test.dart`, `no_kanban_mount_and_mock_service_test.dart`, `kanban_wire_contract_sync_test.dart`（必要時 `acp_renewal_rpc_test.dart`）; `docs/ref_app.md`, `docs/feature.md`, `docs/architect.md`, `docs/cheatsheet/kanban_dispatch_and_chat_session_ops.md`（新規）, `docs/cheatsheet/index.md`, `misc/skills/ao-dev-kanban/SKILL.md` | `workspace_worker` / `allowedSubpaths` なし / 依存: Wave 1・2 全 WP | ルート数 58、Kanban syscall 7、Kanban RPC 20+1、Workbench ルート 52、`--no-kanban` 非マウント一覧、ドキュメント記述、スキル追記を同期。`dart test packages/agent_acp/test/acp_rpc_router_and_syscall_catalog_test.dart` / `no_kanban_mount_and_mock_service_test.dart` / `kanban_wire_contract_sync_test.dart` 合格、`dart analyze` 0 issues | 統合後、WP-5 で全体テスト |
| `WP-5` | Ring 2 統合・Web 埋め込み生成・全体検証・AOT 再ビルド・E2 観測（`REQ-08`, `[D-2122]`, `[D-2123]`） | 生成物 `packages/agent_workbench/lib/src/kanban_ui_assets.dart`、レポート `docs/plan_20261218_kanban_bugfix_and_chat_session/acceptance_report.md`（任意）、`env_manifest.md` 更新、AOT `build/*.exe` | Ring 2 `LeadAgent` 直接実行（承認付き `sys_exec`）/ 依存: `WP-4` | ① `dart run packages/agent_workbench/tool/embed_web_assets.dart` → `--check` / `mise run web:check` 一致、② `dart analyze` 0 issues、③ 6 パッケージ以上 `dart test` 全合格、④ `mise run build` 後 `stage3_architecture_and_purity_test.dart` 合格、⑤ E2 観測記録 | `sys_tx_describe` / 受け入れ（`ao-dev-acceptance`）へ引き渡し |

---

## 3. ファイル排他所有権の確認

- `WP-1A` と `WP-1B` は同じ `packages/agent_kanban/lib/src` 配下だが、編集ファイル集合は非重複（`WP-1A`: coordinator / event bus / crud / workflow RPC / RPC facade / wire constants、`WP-1B`: descriptors / persona syscalls / kanban_system_service）。テストファイルも非重複。
- `WP-2` は `agent_wire` / `agent_drivers` / `agent_runtime` / `agent_acp` の単一ファイルずつで、他 WP と非重複。
- `WP-3A` と `WP-3B` は `agent_workbench/lib` と `agent_workbench/web` で分離。`WP-3A` が `kanban_workbench_server_test.dart` 等を更新し、`WP-3B` は新規 UI テストのみ追加する（既存 UI テストの更新が必要なら WP-3B 側で実施し、WP-4 と重複させない）。
- `WP-4` は `agent_acp/test` の契約テストと `docs/` / `misc/skills` のみ。`WP-5` は生成物 `kanban_ui_assets.dart` と `build/*.exe` のみ。

---

## 4. 各 WP の自己確認コマンド（Ring 3 自動実行可）

```powershell
# WP-1A
dart analyze packages/agent_kanban
dart test packages/agent_kanban/test/board_dispatch_and_ready_recovery_test.dart
dart test packages/agent_kanban/test/board_persistence_and_restore_test.dart
dart test packages/agent_kanban/test/board_card_dependencies_test.dart
dart test packages/agent_acp/test/acp_board_mainline_integration_rpc_test.dart

# WP-1B
dart analyze packages/agent_kanban
dart test packages/agent_kanban/test/sys_board_get_test.dart
dart test packages/agent_kanban/test/persona_board_syscalls_dependencies_test.dart
dart test packages/agent_kanban/test/kanban_ledger_and_chat_bridge_test.dart
dart test packages/agent_kanban/test/board_transition_pipeline_and_approval_audit_test.dart
dart test packages/agent_kanban/test/kanban_system_service_lifecycle_test.dart

# WP-2
dart analyze packages/agent_wire packages/agent_drivers packages/agent_runtime packages/agent_acp
dart test packages/agent_drivers/test/session_snapshot_delete_test.dart
dart test packages/agent_runtime/test/actor_session_chat_reset_test.dart
dart test packages/agent_acp/test/chat_new_session_rpc_test.dart

# WP-3A
dart analyze packages/agent_workbench
dart test packages/agent_workbench/test/kanban_dispatch_and_chat_session_server_test.dart
dart test packages/agent_workbench/test/bridge_router_and_server_routes_test.dart
dart test packages/agent_workbench/test/kanban_workbench_server_test.dart
dart test packages/agent_workbench/test/kanban_renewal_server_api_test.dart

# WP-3B（web:embed は実行しない。ソース契約テストのみ）
dart test packages/agent_workbench/test/kanban_dispatch_and_chat_session_ui_test.dart

# WP-4
dart analyze
dart test packages/agent_acp/test/acp_rpc_router_and_syscall_catalog_test.dart
dart test packages/agent_acp/test/no_kanban_mount_and_mock_service_test.dart
dart test packages/agent_acp/test/kanban_wire_contract_sync_test.dart
```

## 5. Ring 2 承認付き実行（WP-5）

```powershell
dart run packages/agent_workbench/tool/embed_web_assets.dart
dart run packages/agent_workbench/tool/embed_web_assets.dart --check
mise run web:check
dart analyze
dart test packages/agent_wire/test
dart test packages/agent_kernel/test
dart test packages/agent_domain/test
dart test packages/agent_drivers/test
dart test packages/agent_runtime/test
dart test packages/agent_kanban/test
dart test packages/agent_acp/test
dart test packages/agent_workbench/test
mise run build
dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart
```

- 実機 E2 観測手順は `30_requirement.md` `REQ-08` と `40_specification.md` §6 に従う。
- 途中でコンフリクトが発生した場合、Ring 2 は `sys_jj_conflicts` で確認し、`conflict_resolver` または直接編集で解消してからテストする。`sys_tx_squash` は利用者承認後に実行する。
