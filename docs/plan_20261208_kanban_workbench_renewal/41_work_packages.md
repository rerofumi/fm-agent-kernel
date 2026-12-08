# 41_work_packages.md — ワークパッケージ分解・依存 DAG・排他ファイル所有権・統合検証計画（`acp_kanban_app` 統合ワークベンチ全面リニューアル）

- **対象プラン**: `docs/plan_20261208_kanban_workbench_renewal/`（プロセス区分: `Full`）
- **対象作業 ID**: `PT-03`（`PT-05b` レビュー指摘 `RV-001`〜`RV-005` 差分改訂反映済み）
- **基準ソース版**: Git HEAD `f9729a4fbbd6dd7965da2b2c1c380797009baaf3`（`jj` `@-` `unwpszzy f9729a4f`）
- **進捗管理正本**: [90_status.md](./90_status.md)
- **参照する要求・設計正本（達成条件・判断規則の唯一の正本）**:
  - 利用場面・スコープ定義: [20_app_requirement.md](./20_app_requirement.md)
  - 要求定義・受入条件・検証範囲（`REQ-01` 〜 `REQ-10`、事前合意 `U-01` 〜 `U-05`、技術境界 `A-01` 〜 `A-06`）: [30_requirement.md](./30_requirement.md)
  - 全体 7 パッケージ境界・設計 ID マップ・優先順位規則（§3）・ロック階層と状態失効（§4）・セキュリティ／後方互換契約（§5）: [40_specification.md](./40_specification.md)
  - ドメイン・ドライバ・ランタイム層詳細仕様（`[D-1401]` 〜 `[D-1410]`）: [42_spec_domain_drivers_and_runtime.md](./42_spec_domain_drivers_and_runtime.md)
  - ACP サーバー・Pure-Wire ブリッジ・ローカル HTTP/WS サーバー層詳細仕様（`[D-1411]` 〜 `[D-1417]`）: [42_spec_acp_and_workbench_server.md](./42_spec_acp_and_workbench_server.md)
  - 3 ペイン統合 Web UI・内蔵セーフ Markdown レンダラ・アセット埋め込み層詳細仕様（`[D-1418]` 〜 `[D-1424]`）: [42_spec_web_ui_and_markdown.md](./42_spec_web_ui_and_markdown.md)

> **正本参照規律**: 達成条件の正本は [30_requirement.md](./30_requirement.md) §2・§5、優先順位規則・ロック階層・状態失効後契約・セキュリティ境界は [40_specification.md](./40_specification.md) §3〜§5、各モジュール・RPC・UI の詳細インターフェースは各 `42_spec_*.md` の `[D-1401]` 〜 `[D-1424]` を唯一の正本とする。本文書では判断規則を独自表現で再定義せず、作業パッケージの境界・依存順序・排他ファイル所有権・完了確認コマンド・統合手順のみを規定する。また設計 ID 定義の一意性を保つため、本文書では角括弧付きの `[D-14xx]` 参照表記のみを使用する。

---

## 1. 実行体制・担当専門役と統制ルール

| 役割 | 担当主体 | 本プランでの責務範囲 |
| :--- | :--- | :--- |
| 実装工程統括・並列／直列ゲート管理 | Lv.2 `fm-dev-implement` leader | 各 WP の起動判断、並列区間（`WP-4` ∥ `WP-5`）の排他範囲宣言または直列実行制御、返却成果物・差分の基準版照合、[90_status.md](./90_status.md) の継続更新 |
| 実装・単体／パッケージ確認（`WP-1` 〜 `WP-6`） | Lv.3 `fm-dev-develop` | 割り当てられた WP の排他編集範囲の実装、単体・統合テストの追加・更新、対象範囲の `dart analyze` / `dart test` 実行と自己確認証跡の返却（自己受入判定は行わない） |
| 最終独立統合検証・AOT 再ビルド・実機 `E2` 観測（`WP-7`） | Lv.3 `fm-dev-tester` | 全実装 WP（`WP-1` 〜 `WP-6`）完了後の成果版に対する `embed_web_assets.dart --check` ＆ `mise run build`（AOT 3 `.exe` 先行再ビルド・SHA-256 採取）、全 7 パッケージ `dart analyze` / `dart test`、`dart run` ＆ SDK 除外クリーン `PATH` 単体 `build/acp_kanban_app.exe` 双方での `E2` 一気通貫実機観測＆別 PID 再起動復元検証 |
| 独立受入判定 | Lv.3 `fm-dev-acceptance` | `WP-7` 完了後、[30_requirement.md](./30_requirement.md) の `REQ-01` 〜 `REQ-10` 受入条件と証跡・実コード（`E1` / `E2` / `E3`）を read-only で独立照合し `Acceptance` 判定を返却 |
| 完了処理・現行文書確定 | Lv.3 `fm-dev-release` | 全 REQ 受入合格後の `docs/` 直下 current docs（as-built 確定反映）・引き渡し整理（未承認の外部公開・配布は行わない） |

---

## 2. 要求（`REQ-01` 〜 `REQ-10`）× 設計 ID（`[D-1401]` 〜 `[D-1424]`）× WP 完全対応マトリクス

以下の表は `REQ-01` 〜 `REQ-10` 全 10 件および `[D-1401]` 〜 `[D-1424]` 全 24 件の WP 割り当てを 1 件の漏れもなく定義する（右端列は [90_status.md](./90_status.md) の「REQ の実装・受け入れ」表 `WP` 列へそのまま転記する値）。

| REQ ID | 対象設計 ID（[40_specification.md](./40_specification.md) §7 準拠） | 実装担当 WP（`fm-dev-develop`） | 独立統合・`E2` 検証 WP（`fm-dev-tester`） | `90_status.md` 「WP」列転記値 |
| :---: | :--- | :--- | :---: | :--- |
| **`REQ-01`** | `[D-1407]`, `[D-1409]`, `[D-1410]`, `[D-1411]`, `[D-1416]`, `[D-1418]`, `[D-1419]`, `[D-1422]`, `[D-1423]`, `[D-1424]` | `WP-1`（`[D-1409]` ブラウザドライバ）, `WP-2`（`[D-1409]` 台帳既定 `cwd` 更新, `[D-1410]` 内省進行公開）, `WP-3`（`[D-1407]` 発言状態イベント, `[D-1409]` セッション再バインド）, `WP-4`（`[D-1411]`）, `WP-5`（`[D-1416]`）, `WP-6`（`[D-1418]`, `[D-1419]`, `[D-1422]`, `[D-1423]`, `[D-1424]`） | `WP-7` | `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7` |
| **`REQ-02`** | `[D-1409]`, `[D-1411]`, `[D-1416]`, `[D-1417]`, `[D-1418]` | `WP-1`（`[D-1409]` `WorkspaceDirectoryBrowser`）, `WP-2`（`[D-1409]` `updateDefaultTargetWorkspaceDir`）, `WP-3`（`[D-1409]` `rebindChatSessionsWorkspace`）, `WP-4`（`[D-1411]`）, `WP-5`（`[D-1416]`, `[D-1417]`）, `WP-6`（`[D-1418]`） | `WP-7` | `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7` |
| **`REQ-03`** | `[D-1403]`, `[D-1406]`, `[D-1408]`, `[D-1415]`, `[D-1416]`, `[D-1417]`, `[D-1419]` | `WP-1`（`[D-1406]` モデル・永続ストア）, `WP-2`（`[D-1403]` 定義, `[D-1406]` 通知ブリッジ, `[D-1408]` 一括作成）, `WP-3`（`[D-1403]` コンパイラ配線, `[D-1408]` 分解サービス）, `WP-4`（`[D-1403]` mapper, `[D-1415]`）, `WP-5`（`[D-1416]`, `[D-1417]`）, `WP-6`（`[D-1419]`） | `WP-7` | `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7` |
| **`REQ-04`** | `[D-1403]`, `[D-1406]`, `[D-1407]`, `[D-1415]`, `[D-1416]`, `[D-1417]`, `[D-1419]` | `WP-1`（`[D-1406]` モデル・永続ストア）, `WP-2`（`[D-1403]` 定義, `[D-1406]` 通知ブリッジ）, `WP-3`（`[D-1403]` 配線, `[D-1407]` `GroupChatOrchestrator`・権限境界）, `WP-4`（`[D-1403]` mapper, `[D-1415]`）, `WP-5`（`[D-1416]`, `[D-1417]`）, `WP-6`（`[D-1419]`） | `WP-7` | `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7` |
| **`REQ-05`** | `[D-1401]`, `[D-1402]`, `[D-1403]`, `[D-1408]`, `[D-1412]`, `[D-1416]`, `[D-1417]`, `[D-1420]` | `WP-1`（`[D-1401]`）, `WP-2`（`[D-1402]`, `[D-1403]` 定義, `[D-1408]` `batchCreateCards`）, `WP-3`（`[D-1403]` 配線, `[D-1408]` 分解サービス）, `WP-4`（`[D-1403]` mapper, `[D-1412]`）, `WP-5`（`[D-1416]`, `[D-1417]`）, `WP-6`（`[D-1420]`） | `WP-7` | `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7` |
| **`REQ-06`** | `[D-1401]`, `[D-1402]`, `[D-1403]`, `[D-1406]`, `[D-1408]`, `[D-1412]`, `[D-1415]`, `[D-1416]`, `[D-1417]`, `[D-1419]`, `[D-1420]` | `WP-1`（`[D-1401]`, `[D-1406]` ストア）, `WP-2`（`[D-1402]`, `[D-1403]` 定義, `[D-1406]` 通知ブリッジ, `[D-1408]` 一括起票）, `WP-3`（`[D-1403]` 配線, `[D-1408]` 分解サービス）, `WP-4`（`[D-1403]` mapper, `[D-1412]`, `[D-1415]`）, `WP-5`（`[D-1416]`, `[D-1417]`）, `WP-6`（`[D-1419]`, `[D-1420]`） | `WP-7` | `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7` |
| **`REQ-07`** | `[D-1404]`, `[D-1407]`, `[D-1413]`, `[D-1416]`, `[D-1417]`, `[D-1421]`, `[D-1424]` | `WP-1`（`[D-1404]` ドメイン・ストア）, `WP-2`（`[D-1404]` コーディネータ・syscall）, `WP-3`（`[D-1404]` VFS ACL・コンパイラ配線, `[D-1407]` グループ議論公開）, `WP-4`（`[D-1404]` mapper, `[D-1413]`）, `WP-5`（`[D-1416]`, `[D-1417]`）, `WP-6`（`[D-1421]`, `[D-1424]`） | `WP-7` | `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7` |
| **`REQ-08`** | `[D-1405]`, `[D-1414]`, `[D-1416]`, `[D-1417]`, `[D-1421]`, `[D-1422]` | `WP-1`（`[D-1405]` `PersonaManifest.icon`・`PersonaProfileWriter`）, `WP-2`（`[D-1405]` `PersonaInspectionService` `icon` 応答）, `WP-3`（`[D-1405]` `PersonaManagementService`・自動 `context_reload`）, `WP-4`（`[D-1414]`）, `WP-5`（`[D-1416]`, `[D-1417]`）, `WP-6`（`[D-1421]`, `[D-1422]`） | `WP-7` | `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7` |
| **`REQ-09`** | `[D-1410]`, `[D-1415]`, `[D-1416]`, `[D-1417]`, `[D-1423]`, `[D-1424]` | `WP-2`（`[D-1410]` `inspectGrowthStatus`・`GrowthEvent` 拡張・`triggerReflectForPersona`）, `WP-4`（`[D-1415]`）, `WP-5`（`[D-1416]`, `[D-1417]`）, `WP-6`（`[D-1423]`, `[D-1424]`） | `WP-7` | `WP-2, WP-4, WP-5, WP-6, WP-7` |
| **`REQ-10`** | `[D-1401]`, `[D-1402]`, `[D-1404]`, `[D-1405]`, `[D-1409]`, `[D-1411]`, `[D-1412]`, `[D-1413]`, `[D-1414]`, `[D-1416]`, `[D-1417]`, `[D-1418]`, `[D-1421]`, `[D-1424]` | `WP-1`, `WP-2`, `WP-3`, `WP-4`, `WP-5`, `WP-6`（各層の純粋性・VFS ACL・職務分掌・CSRF/CSP・秘密マスク・後方互換実装） | `WP-7`（AOT 3 `.exe` 先行再ビルド・`E3-1`〜`E3-5`・全 7 pkg 検証・実機 `E2` 観測） | `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7` |

### 2.1 設計 ID 逆引きチェック表（`[D-1401]` 〜 `[D-1424]` 全 24 件網羅確認）

| 設計 ID | 対象パッケージ層 | 実装担当 WP | 最終独立検証 WP | 分担範囲の内訳 |
| :---: | :--- | :--- | :---: | :--- |
| `[D-1401]` | `agent_domain`, `agent_drivers` | `WP-1` | `WP-7` | `BoardColumnKind`, `BoardCard` 拡張, 旧 `card.md`/`.json` 後方互換コーデック＆ストア |
| `[D-1402]` | `agent_runtime` | `WP-2` | `WP-7` | `BoardEventBusRunner.isCardActive`/`hasActiveRuns` 公開、`WorkspaceTaskLedger.updateCard`/`reorderCards`, `BoardCoordinator.dispatchNextReadyCard`, 職務分掌保護 |
| `[D-1403]` | `agent_runtime`, `agent_acp` | `WP-2`, `WP-3`, `WP-4` | `WP-7` | `WP-2`: `sys_board_list` (`llmInfer`) / `update`・`reorder` (`vcsTx`) 定義・ハンドラガード・起点記録 / `WP-3`: `process_syscalls.dart` 登録 & `SessionContextCompiler` 配線 / `WP-4`: `AcpEventMapper` 登録 |
| `[D-1404]` | `agent_domain`, `agent_drivers`, `agent_runtime`, `agent_acp` | `WP-1`, `WP-2`, `WP-3`, `WP-4` | `WP-7` | `WP-1`: `SharedBoardDocument` & `SharedBoardStore` / `WP-2`: `SharedBoardCoordinator` & `sys_shared_board_*` (`llmInfer`/`vcsTx`) / `WP-3`: `process_syscalls.dart` 登録・VFS `/workspace/shared_boards` Read-Only ACL & コンパイラ配線 / `WP-4`: `AcpEventMapper` 登録 |
| `[D-1405]` | `agent_domain`, `agent_drivers`, `agent_runtime` | `WP-1`, `WP-2`, `WP-3` | `WP-7` | `WP-1`: `PersonaManifest.icon`, `PersonaContextLoader`, `PersonaProfileWriter` / `WP-2`: `PersonaInspectionService` `icon` 応答 / `WP-3`: `PersonaManagementService` & 自動 `context_reload` |
| `[D-1406]` | `agent_domain`, `agent_drivers`, `agent_runtime` | `WP-1`, `WP-2` | `WP-7` | `WP-1`: `ChatTimelineEntry` & `ChatTimelineStore`（`resolveStreamContextId` Mode A 正規化含む） / `WP-2`: `WorkspaceTaskLedger.onCardStateChanged` 一元フック & `ChatNotificationBridge` 結線 |
| `[D-1407]` | `agent_runtime` | `WP-3` | `WP-7` | `GroupChatOrchestrator`（`U-01` ハイブリッド進行・`agent_runtime` 単一層 `suppressLeadingPassStream` ゲート・`maxBotTurns`）、`isGroupChatSession` 専用権限境界（`CSpace` `vcsTx` 保持＋3 重除外） |
| `[D-1408]` | `agent_runtime` | `WP-2`, `WP-3` | `WP-7` | `WP-2`: `WorkspaceTaskLedger.batchCreateCards`（事前一括検証・補償ロールバック） / `WP-3`: `TaskDecompositionService` Read-Only 調査＆分解プレビュー生成（`U-02`） |
| `[D-1409]` | `agent_drivers`, `agent_runtime` | `WP-1`, `WP-2`, `WP-3` | `WP-7` | `WP-1`: `WorkspaceDirectoryBrowser` / `WP-2`: `updateDefaultTargetWorkspaceDir` / `WP-3`: 会話履歴（旧 `VfsCleanPage` パージ）引き継ぎ付き新規 `KernelBootstrap` クリーン再生成・差し替え |
| `[D-1410]` | `agent_runtime` | `WP-2` | `WP-7` | `BackgroundJobScheduler.inspectGrowthStatus`、`GrowthEvent` 拡張、`triggerReflectForPersona` |
| `[D-1411]` | `agent_acp` | `WP-4` | `WP-7` | `_fm_agent_os/workspace_switch`（`AcpSessionEntry` / `AcpEventMapper` 新 `KernelBootstrap` 再バインド含む）, `workspace_browse`, `workspace_event` |
| `[D-1412]` | `agent_acp` | `WP-4` | `WP-7` | `_fm_agent_os/board_update`, `board_reorder`, `board_decompose_preview`, `board_batch_create`, 既存 `stack_*` 互換 |
| `[D-1413]` | `agent_acp` | `WP-4` | `WP-7` | `_fm_agent_os/shared_board_list/get/save/set_active/delete` & `shared_board_event` |
| `[D-1414]` | `agent_acp` | `WP-4` | `WP-7` | `_fm_agent_os/persona_create`, `persona_update`, `persona_delete` & `persona_event` |
| `[D-1415]` | `agent_acp` | `WP-4` | `WP-7` | Mode A 含む自動履歴記録＆`chat:direct:*` 先頭 `@mention` 非乗っ取り、`_fm_agent_os/chat_history`, `group_chat_send/cancel`, `growth_status`, オフライン `personaId` 対応 `reflect` |
| `[D-1416]` | `agent_workbench` | `WP-5` | `WP-7` | `KanbanAcpBridge` 可変 `cwd`/`botHome`・プロファイル別セッション解決（`chat:direct:*` 先頭 `@mention` 非書換・Mode A `'chat:direct:mode_a'`）・新通知単一マスク中継 |
| `[D-1417]` | `agent_workbench` | `WP-5` | `WP-7` | `KanbanServer` 新設 19 REST ルート・全 `/api/*`（`GET` 含む）CSRF & `Origin` 保護・既存全ルート後方互換 |
| `[D-1418]` | `agent_workbench/web` | `WP-6` | `WP-7` | 新 3 ペイン統合骨格、トップバー `cwd` 切替ダイアログ、左ペイン 2 系統インジケーター、Mode A 縮退統一（`U-05`） |
| `[D-1419]` | `agent_workbench/web` | `WP-6` | `WP-7` | 中央ペイン：シングル／グループ別テーマ、`maxBotTurns`・停止制御、混線排除、インライン完了通知＆次アクション |
| `[D-1420]` | `agent_workbench/web` | `WP-6` | `WP-7` | 右ペイン［カンバン］：マトリクス廃止・横 1 列 6 カラム（独立 `Blocked` `U-03`）、常時編集 `<dialog>`、分解プレビュー `<dialog>`（`U-02`） |
| `[D-1421]` | `agent_workbench/web` | `WP-6` | `WP-7` | 右ペイン［共有テキスト］（`U-04`）＆ `https?://` ゼロ・`.innerHTML` ゼロ内蔵セーフ Markdown DOM レンダラ |
| `[D-1422]` | `agent_workbench/web` | `WP-6` | `WP-7` | 右ペイン［プロファイル設定］CRUD UI（アイコン設定・`profile.yaml`・定義 Markdown 編集＆プレビュー・アーカイブ削除） |
| `[D-1423]` | `agent_workbench/web` | `WP-6` | `WP-7` | 右ペイン［自己改善・スキル］リアルタイム内省進行モニター＆`Reflect Now`／昇格／Revert と［ログ / プロセス］タブ独立分離 |
| `[D-1424]` | `agent_workbench` | `WP-6` | `WP-7` | `web/js/` 8 モジュール構成（`expectedWebJsFiles` 更新）、WS 限定リフレッシュ、`kanban_ui_assets.dart` 再生成、AOT 3 `.exe` ＆ `E3-4` 純粋性統合 |

---

## 3. 全体依存 DAG・並列実行ルール・排他ファイル所有権

### 3.1 ワークパッケージ依存 DAG

```mermaid
flowchart TD
    WP1["WP-1 (fm-dev-develop)<br/>agent_domain & agent_drivers 基盤拡張<br/>[D-1401][D-1404][D-1405][D-1406][D-1409]"]
    WP2["WP-2 (fm-dev-develop)<br/>agent_runtime 台帳・共有ボード・完了通知・内省進行公開<br/>[D-1402][D-1403][D-1404][D-1405][D-1406][D-1408][D-1409][D-1410]"]
    WP3["WP-3 (fm-dev-develop)<br/>agent_runtime コンテキスト統合・動的再バインド・分解・グループ議論<br/>[D-1403][D-1404][D-1405][D-1407][D-1408][D-1409]"]
    WP4["WP-4 (fm-dev-develop)<br/>agent_acp 新設/拡張 _fm_agent_os/* RPC & 通知配線<br/>[D-1403][D-1404][D-1411]..[D-1415]"]
    WP5["WP-5 (fm-dev-develop)<br/>agent_workbench Pure-Wire ブリッジ & REST API 拡張<br/>[D-1416][D-1417]"]
    WP6["WP-6 (fm-dev-develop)<br/>agent_workbench 3ペイン Web UI・セーフ Markdown・アセット生成<br/>[D-1418]..[D-1424]"]
    WP7["WP-7 (fm-dev-tester)<br/>先行 AOT 3 .exe 再ビルド・全7pkg検証・実機 E2 観測・再起動復元検証<br/>REQ-01..REQ-10 / [D-1401]..[D-1424]"]

    WP1 --> WP2
    WP2 --> WP3
    WP3 --> WP4
    WP3 --> WP5
    WP4 --> WP6
    WP5 --> WP6
    WP6 --> WP7
```

### 3.2 並列実行可否と段階ゲートルール

1. **直列ゲート区間 A（`WP-1` → `WP-2` → `WP-3`）**:
   - パッケージ依存 DAG（`agent_domain -> agent_drivers -> agent_runtime`）およびランタイム内部の型参照（`WP-3` の `SessionContextCompiler` / `GroupChatOrchestrator` / `TaskDecompositionService` が `WP-2` の台帳・共有ボード・syscall 定義を参照する）に従い、必ず `WP-1` 完了 → `WP-2` 完了 → `WP-3` 完了の順で直列実行する。
2. **共有ツリー上で安全に並列実行可能な区間（`WP-4` ∥ `WP-5`）**:
   - `packages/agent_workbench` は Pure-Wire パッケージ（依存は `agent_wire`, `args`, `path` のみであり、`agent_acp` / `agent_runtime` / `agent_drivers` / `agent_domain` を一切 import しない）であり、JSON-RPC メソッド名・ペイロード契約は [42_spec_acp_and_workbench_server.md](./42_spec_acp_and_workbench_server.md) の `[D-1411]` 〜 `[D-1417]` で確定済みである。
   - **`WP-4` の編集範囲は `packages/agent_acp/**` のみ**、**`WP-5` の編集範囲は `packages/agent_workbench/lib/**`（`kanban_ui_assets.dart` 除く）および `packages/agent_workbench/test/` のサーバー／ブリッジ系テストのみ** であり、編集対象ファイルが **パッケージ単位で 100% 非重複** である。
   - したがって、`WP-3` 完了後に Lv.2 `fm-dev-implement` leader は共有作業ツリー（または分離ワークスペース）上で `WP-4` と `WP-5` を同時並列起動してよい（順次直列で実行してもよい）。なお Pure-Wire 性質上、`WP-5` は技術的には `WP-1`〜`WP-3` ともファイル非重複だが、管理の一貫性と中間 `dart analyze` 統合確認の容易さのため `WP-3` 完了後の `WP-4 ∥ WP-5` 並列（または直列）を標準フローとする。
3. **直列合流ゲート区間 B（`{WP-4, WP-5}` → `WP-6` → `WP-7`）**:
   - `WP-6` は `WP-5` で実装された `KanbanServer` 新 REST ルート群および `WP-4` の ACP バックエンドと整合した状態で Web UI バンドル再生成と UI テストを行うため、`WP-4` と `WP-5` の双方が完了・照合された後に開始する。
   - `WP-7`（`fm-dev-tester`）は全実装 WP（`WP-1` 〜 `WP-6`）が完了しコード変更が凍結された後に開始し、実装者とは独立したセッションで再ビルド・全回帰・実機 `E2` 観測を行う。

### 3.3 バレルファイル・主要共有ファイルの編集担当 WP 一意所有マトリクス

本プランでは、直列・並列を問わず **リポジトリ内のすべての本番ファイルについて編集担当 WP を厳密に 1 つの WP のみに固定（1 ファイル = 1 オーナー WP）** する。指定 WP 以外の worker がこれらを編集することを禁じる。

| 対象ファイルパス | 唯一の編集担当 WP | 他 WP からの扱い |
| :--- | :---: | :--- |
| `packages/agent_wire/**`, `packages/agent_kernel/**`, `pubspec.yaml`, `packages/*/pubspec.yaml` | **変更禁止（なし）** | 全 WP で編集禁止（外部依存追加ゼロ・Ring 0 不変） |
| `packages/agent_domain/lib/agent_domain.dart` | **`WP-1` のみ** | `WP-2` 〜 `WP-7` は Read-Only |
| `packages/agent_drivers/lib/agent_drivers.dart`, `packages/agent_drivers/lib/fs_jj_drivers.dart` | **`WP-1` のみ** | `WP-2` 〜 `WP-7` は Read-Only |
| `packages/agent_runtime/lib/src/board/{workspace_task_ledger,board_coordinator,board_event_bus_runner,persona_board_syscalls}.dart` | **`WP-2` のみ** | `WP-3` 〜 `WP-7` は Read-Only |
| `packages/agent_runtime/lib/src/{background_job_scheduler,persona_inspection_service}.dart` | **`WP-2` のみ** | `WP-3` 〜 `WP-7` は Read-Only |
| `packages/agent_runtime/lib/agent_runtime.dart` | **`WP-3` のみ** | `WP-2` の新設クラスも含め `WP-3` が一括 export 公開 |
| `packages/agent_runtime/lib/src/bootstrap/{session_context_compiler,bootstrap_config}.dart` | **`WP-3` のみ** | `WP-2` では編集せず `WP-3` が一括結線 |
| `packages/agent_runtime/lib/src/{kernel_bootstrap,actor_session_manager,process_syscalls,process_runner}.dart` | **`WP-3` のみ** | `WP-2` では編集せず `WP-3` が一括結線（権限登録・`[PASS]` ゲート・再ブートストラップ） |
| `packages/agent_runtime/lib/src/prompts/agent_prompts.dart` | **`WP-3` のみ** | `[D-1407]`・`[D-1408]` プロンプトを `WP-3` が一括追加 |
| `packages/agent_acp/lib/agent_acp.dart`, `lib/src/acp_server.dart`, `lib/src/acp_event_mapper.dart` | **`WP-4` のみ** | `WP-4` 以外の全 WP は Read-Only |
| `packages/agent_workbench/lib/agent_workbench.dart`, `lib/src/kanban_acp_bridge.dart`, `lib/src/kanban_server.dart` | **`WP-5` のみ** | `WP-6` を含む他 WP は編集禁止 |
| `packages/agent_workbench/tool/embed_web_assets.dart`, `lib/src/kanban_ui_assets.dart`, `web/**`, `test/kanban_workbench_ui_test.dart` | **`WP-6` のみ** | `WP-5` は一切編集禁止（`WP-7` は `--check` 検証のみ） |

---

## 4. ワークパッケージ詳細定義（`WP-1` 〜 `WP-7`）

---

### `WP-1`: `agent_domain` & `agent_drivers` ドメインモデル・永続ストア・ディレクトリブラウザ基盤

- **目的・対応REQ・対応設計ID**:
  - カンバン 6 カラム分類・`sortOrder`・チャット起点メタデータ（`[D-1401]`）、共有テキストボード値オブジェクト＆永続ストア（`[D-1404]` ドメイン／ドライバ部）、プロファイル `icon` マニフェスト拡張＆原子的プロファイルライタ（`[D-1405]` ドメイン／ドライバ部）、チャットタイムライン値オブジェクト＆ JSONL ストア（`[D-1406]` ドメイン／ドライバ部）、およびローカルディレクトリ一覧ブラウザ（`[D-1409]` ドライバ部）を実装し、上位ランタイム層が依存する全データモデルと I/O ドライバを確立する。
  - **対応 REQ**: `REQ-01`, `REQ-02`, `REQ-03`, `REQ-04`, `REQ-05`, `REQ-06`, `REQ-07`, `REQ-08`, `REQ-10`
  - **対応設計 ID**: `[D-1401]`, `[D-1404]`（ドメイン・ストア部）, `[D-1405]`（ドメイン・ライタ部）, `[D-1406]`（ドメイン・ストア部）, `[D-1409]`（ディレクトリブラウザ部）
- **担当専門役**: `fm-dev-develop`
- **必要な入力・参照版**:
  - 基準ソース版: Git HEAD `f9729a4fbbd6dd7965da2b2c1c380797009baaf3`
  - 必読仕様: [40_specification.md](./40_specification.md) §1.1・§3.4・§4.1・§5、[42_spec_domain_drivers_and_runtime.md](./42_spec_domain_drivers_and_runtime.md) `[D-1401]`, `[D-1404]`, `[D-1405]`, `[D-1406]`, `[D-1409]`
- **前提・開始条件（依存 WP）**:
  - なし（本プランで最初に開始可能）。
- **排他編集範囲（対象ファイル一覧）と維持する振る舞い**:
  - **新規作成ファイル**:
    - `packages/agent_domain/lib/src/shared_board_document.dart`
    - `packages/agent_domain/lib/src/chat_timeline_entry.dart`
    - `packages/agent_drivers/lib/src/board/shared_board_store.dart`
    - `packages/agent_drivers/lib/src/context/persona_profile_writer.dart`
    - `packages/agent_drivers/lib/src/session/chat_timeline_store.dart`
    - `packages/agent_drivers/lib/src/fs/workspace_directory_browser.dart`
    - `packages/agent_domain/test/renewal_domain_models_test.dart`
    - `packages/agent_drivers/test/renewal_stores_and_browser_test.dart`
  - **変更許可ファイル**:
    - `packages/agent_domain/lib/agent_domain.dart`
    - `packages/agent_domain/lib/src/board_card.dart`
    - `packages/agent_domain/lib/src/persona_manifest.dart`
    - `packages/agent_drivers/lib/agent_drivers.dart`
    - `packages/agent_drivers/lib/fs_jj_drivers.dart`
    - `packages/agent_drivers/lib/src/board/board_card_markdown_codec.dart`
    - `packages/agent_drivers/lib/src/board/board_card_store.dart`
    - `packages/agent_drivers/lib/src/context/persona_context_loader.dart`
    - 必要に応じて既存の `packages/agent_domain/test/**` および `packages/agent_drivers/test/**`
  - **変更禁止範囲**:
    - `packages/agent_wire/**`, `packages/agent_kernel/**`, `packages/agent_runtime/**`, `packages/agent_acp/**`, `packages/agent_workbench/**`, 全 `pubspec.yaml`, `docs/**`
  - **維持する振る舞い**:
    - `agent_domain` の完全純粋性（`dart:io` / `package:yaml` 依存ゼロ、全モデル `const`/`final` イミュータブル、`E3-1`）、`AtomicFileWriter` 原子的保存、`SecretRedactor` 秘密マスク、旧 `card.md` / `.json`（`sortOrder` 省略データ）の 100% 後方互換読込を維持する。
- **具体的な実施内容と成果・完了条件**:
  1. **`[D-1401]` 実装**: `BoardColumnKind`（6 カラム、`needs_input`/`blocked`/`conflict`/`failed`/`hasConflicts` を `blocked` に集約する `resolveColumn()`）、`BoardCard` 新規イミュータブルフィールド（`sortOrder`, `originChatContextId`, `originPersonaId`, `decomposedFromCardId`）、`BoardCard.comparePriority`、および `BoardCardMarkdownCodec` / `BoardCardStore` の Frontmatter 出力・マスク・旧形式フォールバック読込を実装する。
  2. **`[D-1404]`（ドメイン・ストア部）実装**: `SharedBoardDocument`（`validBoardIdPattern` によるトラバーサル遮断）および `SharedBoardStore`（`<botHome>/shared_boards/<boardId>.md` Frontmatter 読み書き、`_active.json` 管理、`updatedAtUtc` 降順一覧、`SecretRedactor` + LF 正規化 + `AtomicFileWriter`）を実装する。
  3. **`[D-1405]`（ドメイン・ライタ部）実装**: `PersonaManifest.icon` 追加と `PersonaContextLoader` での読取、`PersonaProfileWriter`（`validateIcon`：プリセット / 安全短文字列 / `64 KiB` 以下 PNG・JPEG・WEBP・GIF Data URI のみ許可し SVG Data URI や URL を拒否、正規化 `profile.yaml` および `{SOUL,AGENTS,MEMORY,WORKSPACE}.md` の原子的書込・アーカイブ退避補助）を実装する。
  4. **`[D-1406]`（ドメイン・ストア部）実装**: `ChatTimelineEntry`（`user_message`, `bot_message`, `task_notification`, `system_notice`）および `ChatTimelineStore`（`ChatTimelineStore.resolveStreamContextId({required bool isBotMode, required String personaId, required String contextId, bool hasTaskId = false})` による `hasTaskId`/`card:*`/`retro:*`/`consult:*`/`task:*` の `null` 非混入保証・**Mode A `'session:<id>'` / `'chat:main'` / `'chat:direct:mode_a'` → `'chat:direct:mode_a'` 一元正規化**・Mode B/C `'chat:group'` および `'chat:direct:<personaId>'` 正規化、`.agent_os/chat_timelines/<encodedStreamId>.jsonl`、ストリーム別 `AsyncMutex`、破損行スキップ末尾 `limit` 取得、`SecretRedactor` 適用）を実装する。
  5. **`[D-1409]`（ドライバ部）実装**: `WorkspaceDirectoryBrowser.browse`（`followLinks: false` 非再帰列挙、Windows `__roots__` 論理ドライブ列挙、権限エラー握り潰し、`.jj` / `.git` / `SOUL.md` フラグ判定）を実装する。
  6. 上記全正常系・異常系・境界値・旧フォーマット互換を検証する単体テストを作成し全件 pass させる。
- **WP 完了時の自己確認コマンド**:
  ```powershell
  mise exec -- dart analyze
  mise exec -- dart test packages/agent_domain/test packages/agent_drivers/test
  mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart
  ```
- **統合先・後続への引き渡し / 未決事項**:
  - `agent_domain.dart` および `agent_drivers.dart` から新規モデル・ストア群を export 済み状態で `WP-2` へ引き渡す。実行前に決める未決事項は `0` 件。

---

### `WP-2`: `agent_runtime` カンバン台帳常時更新・順列変更・一括作成・共有テキスト・完了通知ブリッジ・内省進行公開

- **目的・対応REQ・対応設計ID**:
  - カンバンカードの登録後常時更新・順列変更・次 `Ready` ディスパッチ・職務分掌保護（`[D-1402]`）、Bot 用ボード syscall 定義と起点コンテキスト自動記録（`[D-1403]` 定義部）、共有テキスト排他コーディネータと `sys_shared_board_*` 定義（`[D-1404]` ランタイム定義部）、`PersonaInspectionService` の `icon` 出力（`[D-1405]` 検査部）、カード状態遷移時の自動チャット完了／停止通知ブリッジ（`[D-1406]` ランタイム部）、事前一括検証・補償ロールバック付き `batchCreateCards`（`[D-1408]` 台帳部）、台帳の既定 `targetWorkspaceDir` 動的更新（`[D-1409]` 台帳部）、および非破壊リアルタイム内省進行スナップショット `inspectGrowthStatus`（`[D-1410]`）を実装する。
  - **対応 REQ**: `REQ-01`, `REQ-02`, `REQ-03`, `REQ-04`, `REQ-05`, `REQ-06`, `REQ-07`, `REQ-08`, `REQ-09`, `REQ-10`
  - **対応設計 ID**: `[D-1402]`, `[D-1403]`（syscall 定義部）, `[D-1404]`（コーディネータ・syscall 定義部）, `[D-1405]`（`PersonaInspectionService` `icon` 出力部）, `[D-1406]`（`ChatNotificationBridge` 結線部）, `[D-1408]`（`WorkspaceTaskLedger.batchCreateCards` 部）, `[D-1409]`（`updateDefaultTargetWorkspaceDir` 部）, `[D-1410]`
- **担当専門役**: `fm-dev-develop`
- **必要な入力・参照版**:
  - `WP-1` 完了後の作業ツリー
  - 必読仕様: [40_specification.md](./40_specification.md) §3.4・§4.1・§4.2、[42_spec_domain_drivers_and_runtime.md](./42_spec_domain_drivers_and_runtime.md) `[D-1402]`, `[D-1403]`, `[D-1404]`, `[D-1405]`, `[D-1406]`, `[D-1408]`, `[D-1409]`, `[D-1410]`
- **前提・開始条件（依存 WP）**:
  - `WP-1` が完了し、`agent_domain` / `agent_drivers` のテストと `dart analyze` が通過していること。
- **排他編集範囲（対象ファイル一覧）と維持する振る舞い**:
  - **新規作成ファイル**:
    - `packages/agent_runtime/lib/src/board/shared_board_coordinator.dart`
    - `packages/agent_runtime/lib/src/board/shared_board_syscalls.dart`
    - `packages/agent_runtime/lib/src/chat/chat_notification_bridge.dart`
    - `packages/agent_runtime/test/kanban_ledger_shared_board_and_growth_status_test.dart`
  - **変更許可ファイル**:
    - `packages/agent_runtime/lib/src/board/board_event_bus_runner.dart`
    - `packages/agent_runtime/lib/src/board/workspace_task_ledger.dart`
    - `packages/agent_runtime/lib/src/board/board_coordinator.dart`
    - `packages/agent_runtime/lib/src/board/persona_board_syscalls.dart`
    - `packages/agent_runtime/lib/src/persona_inspection_service.dart`
    - `packages/agent_runtime/lib/src/background_job_scheduler.dart`
  - **変更禁止範囲**:
    - `packages/agent_runtime/lib/agent_runtime.dart`、`packages/agent_runtime/lib/src/bootstrap/**`、`packages/agent_runtime/lib/src/{kernel_bootstrap,actor_session_manager,process_syscalls,process_runner}.dart`、`packages/agent_runtime/lib/src/prompts/**`（これらはすべて `WP-3` 排他所有）、他パッケージ全ファイル、`docs/**`
  - **維持する振る舞い**:
    - 単方向ロック階層（Level 1 `_cardMutex` / `_boardMutex` / `_timelineMutex` → Level 2 `JjDriver._mutex`、LLM 推論中のロック保持厳禁）、職務分掌 `SEGREGATION_OF_DUTIES_VIOLATION`、`CardBudget` 累積消費カウンタ非リセット、直接 `stdout` 参照ゼロ（`E3-3`）を維持する。
- **具体的な実施内容と成果・完了条件**:
  1. **`[D-1402]` / `[D-1408]`（台帳部） / `[D-1409]`（台帳部）実装**:
     - `BoardEventBusRunner`（`board_event_bus_runner.dart`）に稼働中照会 `bool isCardActive(String cardId)` および `bool get hasActiveRuns` を公開し、`BoardCoordinator` コンストラクタから `WorkspaceTaskLedger` の `isCardActiveProbe: (id) => eventBus.isCardActive(id)` へ配線する。
     - `WorkspaceTaskLedger` に初期 `sortOrder` 採番、`BoardEventKind.cardsReordered`、`updateCard`（全 10 状態対応、`implementedByPersonaIds` 改ざん `IMMUTABLE_GOVERNANCE_FIELD` 拒否、`REVIEWER_SAME_AS_ASSIGNEE` / `REVIEWER_ALREADY_IMPLEMENTER` 拒否、`budgetLimits` 上限のみ差し替え、`in_progress` または `isCardActiveProbe(cardId) == true` あるいは `done` カードの `CANNOT_RETARGET_ACTIVE_CARD` 保護、非稼働カードの `STACK_CYCLE_DETECTED` 検証＋rebase）、`reorderCards`（`orderedCardIds` および単一カード `top`/`bottom`/`up`/`down`/`targetIndex`）、`batchCreateCards`（事前一括検証＋途中失敗時の作成済みカード・`ws-card-*` 補償ロールバック）、および `updateDefaultTargetWorkspaceDir` を実装し、`BoardCoordinator` に委譲メソッドと `dispatchNextReadyCard` を追加する。
  2. **`[D-1403]`（syscall 定義部）実装**: `persona_board_syscalls.dart` に `sys_board_list`（`requiredRight: CapRight.llmInfer`）、`sys_board_update`（`requiredRight: CapRight.vcsTx`）、`sys_board_reorder`（`requiredRight: CapRight.vcsTx`）を追加し、各ハンドラ冒頭で `isConsultSession`（`EPERM: CONSULT_MUTATION_DENIED`）および `pcb.ring == ProtectionRing.ring3`（`EPERM: RING3_SYSCALL_DENIED`）を拒否する。また `buildPersonaBoardSyscallDefinitions` に optional named 引数 `sessionContextIdProvider` を追加してチャットセッションからの `sys_dispatch_card`（`position` 対応）および開始系 `sys_board_transition` 時に `originChatContextId` / `originPersonaId` を自動記録する。
  3. **`[D-1404]`（コーディネータ・syscall 定義部）実装**: `SharedBoardCoordinator` / `SharedBoardCoordinatorRegistry`（Bot ホーム単位 `_boardMutex`、解放後 `SharedBoardEvent` broadcast）と `buildSharedBoardSyscallDefinitions`（`sys_shared_board_list` / `sys_shared_board_read`［`CapRight.llmInfer`］、`sys_shared_board_write`［`CapRight.vcsTx`、`overwrite`/`append`/`prepend`/`replace_text`/`clear`］、Mode A 時 `BOT_MODE_REQUIRED`、`isConsultSession` / `ProtectionRing.ring3` 時 `EPERM` 拒否）を実装する。
  4. **`[D-1406]`（一元状態確定フック＆通知ブリッジ部）実装**: `WorkspaceTaskLedger` に単一コールバック `void Function(BoardCard previous, BoardCard updated)? onCardStateChanged` を設け、`transitionCard` のみならず `BoardEventBusRunner` が直接呼ぶ `settleCardBudgetRun`（予算超過 `needs_input`）・`markCardConflict`（`conflict`）・`recordRunFailure`（`failed`）を含む全状態変更箇所で `store.save` 成功・**Level 1 `_cardMutex` 解放直後** に `previous.state != updated.state` であれば一元発火させる（再起動時の `in_progress -> paused` 安全降格は除外）。`BoardCoordinator` でこれを `ChatNotificationBridge` に接続し、`originChatContextId` 付きカードが `review` / `done` / `needs_input` / `blocked` / `conflict` / `failed` に到達した際に状態別 `availableActions` 付き `task_notification` を `ChatTimelineStore` へ追記して通知コールバック／ストリームを送出する。
  5. **`[D-1405]`（検査部） & `[D-1410]` 実装**: `PersonaInspectionService.listPersonas` / `inspectPersona` に `'icon': manifest?.icon` を追加し、`BackgroundJobScheduler` にロック非取得の `inspectGrowthStatus`、`GrowthEvent` 拡張（`job_started`, `noopReason`, `errorMessage`、既存フィールド 100% 互換）、および `triggerReflectForPersona` を実装する。
  6. 新規テストファイル（同一パッケージ内 `package:agent_runtime/src/...` import で検証）を作成し、既存 `packages/agent_runtime/test` 全件とともに pass させる。
- **WP 完了時の自己確認コマンド**:
  ```powershell
  mise exec -- dart analyze
  mise exec -- dart test packages/agent_runtime/test
  mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart
  ```
- **統合先・後続への引き渡し / 未決事項**:
  - 台帳・共有ボード・通知ブリッジ・syscall ビルダー・内省進行スナップショットを `WP-3` へ引き渡す。未決事項 `0` 件。

---

### `WP-3`: `agent_runtime` プロファイル CRUD・コンテキスト統合・動的再バインド・タスク分解・`U-01` グループチャットオーケストレータ

- **目的・対応REQ・対応設計ID**:
  - `PersonaManagementService` と自動 `context_reload`（`[D-1405]` 管理サービス部）、`SessionContextCompiler` への `/workspace/shared_boards` VFS Read-Only 保護＆新 syscall 配線＆グループ議論セッション権限境界（`[D-1403]` / `[D-1404]` / `[D-1407]` 配線部）、`U-01` ハイブリッド進行 `GroupChatOrchestrator`（`[D-1407]`）、`U-02` Read-Only 調査ベースの `TaskDecompositionService`（`[D-1408]` プレビュー生成部）、および稼働中 `card:*` を壊さないチャットセッション動的 `cwd`/`botHome` 再バインド（`[D-1409]` セッション再バインド部）を実装し、`agent_runtime.dart` バレルから一括公開する。
  - **対応 REQ**: `REQ-01`, `REQ-02`, `REQ-03`, `REQ-04`, `REQ-05`, `REQ-06`, `REQ-07`, `REQ-08`, `REQ-10`
  - **対応設計 ID**: `[D-1403]`（コンパイラ配線部）, `[D-1404]`（VFS ACL・コンパイラ配線部）, `[D-1405]`（`PersonaManagementService`・自動 `context_reload` 部）, `[D-1407]`, `[D-1408]`（`TaskDecompositionService` 部）, `[D-1409]`（セッション動的再バインド部）
- **担当専門役**: `fm-dev-develop`
- **必要な入力・参照版**:
  - `WP-2` 完了後の作業ツリー
  - 必読仕様: [40_specification.md](./40_specification.md) §3.1〜§3.5・§4.1〜§4.3、[42_spec_domain_drivers_and_runtime.md](./42_spec_domain_drivers_and_runtime.md) `[D-1403]`, `[D-1404]`, `[D-1405]`, `[D-1407]`, `[D-1408]`, `[D-1409]`
- **前提・開始条件（依存 WP）**:
  - `WP-2` が完了し、`packages/agent_runtime/test` 全件と `dart analyze` が通過していること。
- **排他編集範囲（対象ファイル一覧）と維持する振る舞い**:
  - **新規作成ファイル**:
    - `packages/agent_runtime/lib/src/persona_management_service.dart`
    - `packages/agent_runtime/lib/src/board/task_decomposition_service.dart`
    - `packages/agent_runtime/lib/src/chat/group_chat_orchestrator.dart`
    - `packages/agent_runtime/test/group_chat_decomposition_and_rebind_test.dart`
  - **変更許可ファイル**:
    - `packages/agent_runtime/lib/agent_runtime.dart`（`WP-2`・`WP-3` で新設した公開クラス・サービスの一括 export）
    - `packages/agent_runtime/lib/src/bootstrap/session_context_compiler.dart`
    - `packages/agent_runtime/lib/src/bootstrap/bootstrap_config.dart`
    - `packages/agent_runtime/lib/src/kernel_bootstrap.dart`
    - `packages/agent_runtime/lib/src/actor_session_manager.dart`
    - `packages/agent_runtime/lib/src/process_syscalls.dart`
    - `packages/agent_runtime/lib/src/process_runner.dart`
    - `packages/agent_runtime/lib/src/prompts/agent_prompts.dart`
  - **変更禁止範囲**:
    - `WP-2` が所有する `packages/agent_runtime/lib/src/board/{workspace_task_ledger,board_coordinator,board_event_bus_runner,persona_board_syscalls,shared_board_*}.dart`、`persona_inspection_service.dart`、および `background_job_scheduler.dart`（万一シグネチャ調整が必要な場合は leader 確認）、他パッケージ全ファイル、`docs/**`
  - **維持する振る舞い**:
    - Task Phase Bot からの `/workspace/profiles`・`SOUL.md`・`AGENTS.md`・`card.md`・他ペルソナ `MEMORY.md`/`journal` への直接書込 `EACCES` 保護、7 LLM プロバイダ Segment 0 プロンプトキャッシュ不変性、`ExecutionPriority` 3 段階優先度を維持する。
- **具体的な実施内容と成果・完了条件**:
  1. **`process_syscalls.dart` / `SessionContextCompiler` / `KernelBootstrap` 権限・スキーマ統合配線（`[D-1403]`, `[D-1404]`, `[D-1407]`）**:
     - `process_syscalls.dart` の `defaultSyscallRequiredRights` に新設 6 ツール（`sys_board_list` / `sys_shared_board_list` / `sys_shared_board_read` → `CapRight.llmInfer`、`sys_board_update` / `sys_board_reorder` / `sys_shared_board_write` → `CapRight.vcsTx`）を登録し、`filterToolSchemasForPcb(..., bool isGroupChatSession = false)` において `isConsultSession == true` および `pcb.ring == ProtectionRing.ring3` から新設 6 ツールを除外する。
     - `VfsAclPolicyBuilder.botHomeTaskReadOnlySubpaths` に `'/workspace/shared_boards'` を追加し、Mode B/C Task Phase（`!isConsultSession`）へ `buildSharedBoardSyscallDefinitions` と `sessionContextIdProvider` 付き `buildPersonaBoardSyscallDefinitions` を配線する。
     - `isGroupChatSession: true`（`contextId == 'chat:group'`）時は、Lead `CSpace` に `{CapRight.read, CapRight.vcsRead, CapRight.vcsTx, CapRight.llmInfer, CapRight.memManage}` を付与（`writeCow` / `exec` / `procSpawn` / `skillGrow` は除外し、`sys_dispatch_card` / `sys_board_transition` / `sys_board_update` / `sys_board_reorder` / `sys_shared_board_write` が `EPERM` にならないよう `CapRight.vcsTx` を保持）、`VfsAclPolicy` で `/workspace` 全体を例外なしの Read-Only（他ペルソナ `MEMORY.md` / `journal` は `deniedSubpaths`）、`shouldEnableStructuredStop: false` とした上で、`SessionContextCompiler.buildAllToolSchemas`・`filterToolSchemasForPcb(..., isGroupChatSession: true)`・`KernelBootstrap.create` の `SyscallGate` 登録の **全 3 箇所** で `groupChatDeniedSyscalls`（`sys_write_file`, `sys_edit_block`, `sys_exec`, `sys_tx_begin/describe/squash/rollback`, `sys_jj_merge`, `sys_jj_integrate`, `sys_task_stack`, `sys_spawn/wait/kill`, `sys_request_input`, `sys_report_blocked`, `sys_persona_bootstrap_commit`）を厳格除外する。
  2. **`[D-1405]` `PersonaManagementService` 実装**: `createPersona` / `updatePersona` / `deletePersona`（予約語・重複・`ModelPolicy`・`temperature`・`icon` 事前検証、Bot ホーム Level 2 mutex 排他書込、稼働中セッション／担当中カードの `PERSONA_IN_USE` 保護、`.agent_os/archived_profiles/` 退避）と `ActorSessionManager.reloadActiveSessionsForBotHome` 自動呼び出しを実装する。
  3. **`[D-1409]` 会話履歴引き継ぎ付きクリーン再ブートストラップ（動的 `cwd` / `botHome` 切替）実装**: インプレースの部分フィールド書換は行わず、`ActorSessionManager.rebindChatSessionsWorkspace` において ① 非カード系アクティブチャットの協調キャンセル完了待ち（または `cancelActiveChat == false` 時の `409` 保護、および `detachBotHome` 時の `BOT_JOBS_ACTIVE` 検査）、② プライマリ／アクティブチャットセッションからの `CanonicalTurn` 会話履歴（**旧リポジトリ `/workspace/...` 由来の `VfsCleanPage` キャッシュページはすべて退避／パージ**）・ターンカウンタ・選択モデル／推論強度（新 `ModelPolicy` 適合時）の抽出とアイドル非プライマリチャットのスナップショット保存退避、③ 旧 `KernelBootstrap.dispose()` 後に新 `ExecutionRoots`・新 `BoardCoordinator`・新 `JjDriver` による新規 `KernelBootstrap` をクリーン再生成・履歴復元登録して `onSessionMaterialized(..., restored: true)` を発火する方式を実装する（稼働中 `card:*` セッションは一切触らず各自の隔離 `card.workspaceRoot` 上で非破壊継続）。
  4. **`[D-1408]` `TaskDecompositionService` 実装**: 短命 Read-Only 調査セッション（`ExecutionPriority.high`, ステップ上限 12）による対象コード調査・構造化 JSON 分解プレビュー生成・`assignee == reviewer` 自動補正（この時点で作成カード `0` 枚）を実装し、`WP-2` の `batchCreateCards` と結合確認する。
  5. **`[D-1407]` `GroupChatOrchestrator`（`U-01`）と `agent_runtime` 単一層 `[PASS]` 先頭保留ストリームゲート実装**:
     - `LeadAgent.runTurn(..., bool suppressLeadingPassStream = false)`（`process_runner.dart`）、`KernelBootstrap`（`kernel_bootstrap.dart`）、および `ActorSessionManager.runPrompt(..., suppressLeadingPassStream: true)` にインメモリ `_leadingPassStreamBuffer` ゲートを実装し、ラウンドロビン意思確認ターン先頭が `'PASS'` / `'[PASS]'` であり得なくなった瞬間（または変更系ボード／共有ボードツール呼び出し開始時）に保留デルタを順序通りフラッシュする一方、`isPassToken(finalText)` 確定時は下流へのチャンク送出 **`0` 件** で破棄し、`pcb.memory` からの当該エフェメラル入出力巻き戻しと `BackgroundJobScheduler.notifyTurnCompleted` の内省バッファ加算スキップを `agent_runtime` 単一層で完結させる。
     - `@mention` 連鎖 → 会話停止時ラウンドロビン発言意思チェック → `[PASS]` 非配信・非保存・`botTurnCount` 非消費抑制 → 実質発言時の連鎖復帰または一巡全員 `PASS` での `converged_all_pass` 自然収束、`maxBotTurns`（`1..30`）強制停止、手動キャンセル／割り込み再開、および発言状態イベント送出を決定論的フェイク LLM テストで厳密検証する。
  6. `agent_runtime.dart` から `SharedBoardCoordinator`, `SharedBoardCoordinatorRegistry`, `PersonaManagementService`, `ChatNotificationBridge`, `GroupChatOrchestrator`, `TaskDecompositionService` 等を export する。
- **WP 完了時の自己確認コマンド**:
  ```powershell
  mise exec -- dart analyze
  mise exec -- dart test packages/agent_runtime/test
  mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart
  ```
- **統合先・後続への引き渡し / 未決事項**:
  - `agent_runtime` の全公開 API が確定し、`WP-4`（および並列可能な `WP-5`）へ引き渡す。未決事項 `0` 件。

---

### `WP-4`: `agent_acp` 可変スコープ管理・新設／拡張 `_fm_agent_os/*` RPC ハンドラ群・通知＆ `AcpEventMapper` 配線

- **目的・対応REQ・対応設計ID**:
  - `AcpServer` の可変 `_activeWorkspaceCwd` / `_activeAgentHomeDir` スコープ管理と、ワークスペース切替／ブラウズ（`[D-1411]`）、カンバン常時更新／順列／分解プレビュー／一括起票（`[D-1412]`）、共有テキストボード管理＆通知（`[D-1413]`）、プロファイル CRUD ＆通知（`[D-1414]`）、チャット履歴／シングル自動記録／グループ議論／内省進行ステータス／オフライン `personaId` 対応 `reflect`（`[D-1415]`）、および `AcpEventMapper` の新 syscall 表示マッピング（`[D-1403]`, `[D-1404]` mapper 部）を実装する。
  - **対応 REQ**: `REQ-01` 〜 `REQ-10`
  - **対応設計 ID**: `[D-1403]`（mapper 部）, `[D-1404]`（mapper 部）, `[D-1411]`, `[D-1412]`, `[D-1413]`, `[D-1414]`, `[D-1415]`
- **担当専門役**: `fm-dev-develop`
- **必要な入力・参照版**:
  - `WP-3` 完了後の作業ツリー
  - 必読仕様: [40_specification.md](./40_specification.md) §1.1・§3.2・§4.1・§5、[42_spec_acp_and_workbench_server.md](./42_spec_acp_and_workbench_server.md) §1（`[D-1411]` 〜 `[D-1415]`）、[42_spec_domain_drivers_and_runtime.md](./42_spec_domain_drivers_and_runtime.md) `[D-1403]`, `[D-1404]`
- **前提・開始条件（依存 WP）**:
  - `WP-3` が完了していること。**`WP-5` とは編集ファイルがパッケージ単位で 100% 非重複のため並列実行可能**。
- **排他編集範囲（対象ファイル一覧）と維持する振る舞い**:
  - **新規作成ファイル**:
    - `packages/agent_acp/lib/src/server/workspace_rpc_handlers.dart`
    - `packages/agent_acp/lib/src/server/shared_board_rpc_handlers.dart`
    - `packages/agent_acp/lib/src/server/chat_rpc_handlers.dart`
    - `packages/agent_acp/test/acp_renewal_rpc_test.dart`
  - **変更許可ファイル**:
    - `packages/agent_acp/lib/agent_acp.dart`（追加 export が必要な場合のみ）
    - `packages/agent_acp/lib/src/acp_server.dart`
    - `packages/agent_acp/lib/src/acp_event_mapper.dart`
    - `packages/agent_acp/lib/src/server/acp_rpc_params.dart`
    - `packages/agent_acp/lib/src/server/board_rpc_handlers.dart`
    - `packages/agent_acp/lib/src/server/context_growth_rpc_handlers.dart`
    - `packages/agent_acp/lib/src/server/session_rpc_handlers.dart`
    - 必要に応じて既存の `packages/agent_acp/test/**`（ただし `stage3_architecture_and_purity_test.dart` の純度条件を緩和することは厳禁）
  - **変更禁止範囲**:
    - `packages/agent_workbench/**`（`WP-5` / `WP-6` 排他所有）、`packages/agent_wire/**`, `packages/agent_kernel/**`, `packages/agent_domain/**`, `packages/agent_drivers/**`, `packages/agent_runtime/**`, 全 `pubspec.yaml`, `docs/**`
  - **維持する振る舞い**:
    - ACP v1 Extensibility 規約（`session/update` の `params.update` 直下に未知キーを追加せず `_meta` 配下に格納）、デーモン `stdout` の 100% NDJSON 純度（`E3-3`）、CLI バックドア語 `0` 件（`E3-5`）、既存 `_fm_agent_os/stack_*` および既存 `acp_server_test.dart` 全件互換を維持する。
- **具体的な実施内容と成果・完了条件**:
  1. **`AcpEventMapper` 更新（`[D-1403]`, `[D-1404]`）**: `sys_board_list/update/reorder` および `sys_shared_board_list/read/write` の `mapToolKind`・`formatToolTitle` を登録する（※ラウンドロビン `[PASS]` 先頭保留・破棄は `WP-3` `agent_runtime` 層の `suppressLeadingPassStream` ゲートで完結するため、`AcpEventMapper` 側の `[PASS]` バッファリング実装は不要）。
  2. **`[D-1411]` 実装**: `AcpServer` の可変アクティブスコープ解決（`resolveOptionalAgentHomeDir` / アクティブ `cwd`）と、`workspace_rpc_handlers.dart`（`_fm_agent_os/workspace_browse`, `_fm_agent_os/workspace_switch`［オプション `initJjIfMissing`・事前 `.jj` 実体検証・失敗時 Zero-Side-Effect］、`_fm_agent_os/workspace_event` 通知）を実装する。`workspace_switch` でクリーン再生成された各チャットセッションについては、`AcpServer._sessions` 上の旧 `AcpSessionEntry.eventSubscription` を `cancel()` した上で、新 `bootstrap.namespace`・`bootstrap.pcb.jjContext`・`bootstrap.redactor`・新 `AcpActorDescriptor` にバインドした新規 `AcpEventMapper` と `onGrantConsumed` / `processRunner.events` 再購読を持つ新 `AcpSessionEntry` へ差し替える（アイドル退避セッションは `_sessions` から除去し次回遅延再生成）。
  3. **`[D-1412]` 実装**: `board_rpc_handlers.dart` の `board_list`（`sortOrder` 整列・`targetWorkspaceDirFilter`）、`board_create` / `board_transition`（チャット起点コンテキスト・`dispatchNextReady` 対応）、および新設 `board_update`, `board_reorder`, `board_decompose_preview`, `board_batch_create` を実装する。
  4. **`[D-1413]` 実装**: `shared_board_rpc_handlers.dart`（`shared_board_list/get/save/set_active/delete`）と `SharedBoardCoordinator` イベントからの `_fm_agent_os/shared_board_event` リアルタイム通知を実装する。
  5. **`[D-1414]` 実装**: `context_growth_rpc_handlers.dart` に `persona_create`, `persona_update`, `persona_delete` と `_fm_agent_os/persona_event` 通知を追加する。
  6. **`[D-1415]` 実装**: `SessionRpcHandlers.onSessionPrompt` において `ChatTimelineStore.resolveStreamContextId` を用いて Mode B/C `'chat:direct:*'` のみならず **Mode A（`'session:<sessionId>'` / `'chat:direct:mode_a'` → `'chat:direct:mode_a'`）も自動的に `ChatTimelineStore` へ記録** するとともに、`effectiveContextId` が `'chat:direct:'` で始まる場合または `_meta['fm_agent_os/targetPersonaId']` 明示指定時は本文先頭 `@<personaId>` による暗黙の他プロファイル乗っ取り（`routedByMention`）を実行しない制御（`targetPersonaId` 未指定かつレガシー `'chat:main'` / `'session:*'` 時のみ既存互換維持）を実装する。併せて `chat_rpc_handlers.dart`（Mode A `'chat:direct:mode_a'` 対応 `chat_history`, `group_chat_send`, `group_chat_cancel`、および `_fm_agent_os/chat_event` 通知）、`growth_status`、オフライン `personaId` 指定対応 `reflect` を実装する。
  7. 新設全 RPC・通知・エラーコード変換（`throwSyscallRpcError`）・`allowedUpdateKeys` 純度を検証する ACP 統合テストを作成し pass させる。
- **WP 完了時の自己確認コマンド**:
  ```powershell
  mise exec -- dart analyze
  mise exec -- dart test packages/agent_acp/test
  ```
- **統合先・後続への引き渡し / 未決事項**:
  - `WP-5` と合流して `WP-6`（フルスタック Web UI 統合）へ引き渡す。未決事項 `0` 件。

---

### `WP-5`: `agent_workbench` Pure-Wire ブリッジ（`KanbanAcpBridge`）＆ ローカル HTTP/WS サーバー（`KanbanServer`）拡張

- **目的・対応REQ・対応設計ID**:
  - Pure-Wire 境界（`agent_wire`, `args`, `path` のみ依存）を維持したまま、`KanbanAcpBridge` の可変 `cwd`/`botHome` 管理・プロファイル別シングルチャットセッション解決・新設 RPC 呼び出し・新通知ストリーム単一マスク中継（`[D-1416]`）、および `KanbanServer` の新設 19 REST エンドポイント・全 `/api/*`（`GET` 含む）CSRF & `Origin` 保護・既存全 22 ルート後方互換（`[D-1417]`）を実装する。
  - **対応 REQ**: `REQ-01` 〜 `REQ-10`
  - **対応設計 ID**: `[D-1416]`, `[D-1417]`
- **担当専門役**: `fm-dev-develop`
- **必要な入力・参照版**:
  - `WP-3` 完了後の作業ツリー（`WP-4` と並列起動時は `WP-3` 完了時点の基準版）
  - 必読仕様: [40_specification.md](./40_specification.md) §1.1・§3.2・§5、[42_spec_acp_and_workbench_server.md](./42_spec_acp_and_workbench_server.md) §2〜§3（`[D-1416]`, `[D-1417]`）
- **前提・開始条件（依存 WP）**:
  - `WP-3` 完了後、**`WP-4` と 100% ファイル非重複で並列実行可能**（または `WP-4` の直後に直列実行）。
- **排他編集範囲（対象ファイル一覧）と維持する振る舞い**:
  - **新規作成ファイル**:
    - 必要に応じて `packages/agent_workbench/lib/src/` 配下の分割補助ファイル（例: `workbench_rpc_extensions.dart`, `workbench_api_routes.dart` ※名前が `kanban_ui_*` で始まるファイルは `E3-4` 単一アセット検査に抵触するため作成禁止！）
    - `packages/agent_workbench/test/kanban_renewal_server_api_test.dart`
  - **変更許可ファイル**:
    - `packages/agent_workbench/lib/agent_workbench.dart`
    - `packages/agent_workbench/lib/src/kanban_acp_bridge.dart`
    - `packages/agent_workbench/lib/src/kanban_server.dart`
    - `packages/agent_workbench/test/kanban_unit_and_security_test.dart`
    - `packages/agent_workbench/test/support/workbench_test_support.dart`
  - **変更禁止範囲**:
    - **`packages/agent_workbench/web/**`、`packages/agent_workbench/tool/embed_web_assets.dart`、`packages/agent_workbench/lib/src/kanban_ui_assets.dart`、`packages/agent_workbench/test/kanban_workbench_ui_test.dart`（これらはすべて `WP-6` 排他所有）**
    - `packages/agent_acp/**` を含む他 6 パッケージ全ファイル、全 `pubspec.yaml`、`docs/**`
  - **維持する振る舞い**:
    - `E3-4`（エンジン 5 パッケージ import ゼロ、`InternetAddress.loopbackIPv4` 限定バインド、コード・コメント中に `'0.0.0.0'` や `'anyIPv4'` 記述ゼロ）、`E3-5`（バックドア／SSRF 緩和フラグ語ゼロ）、`KANBAN_READY url=http://127.0.0.1:<port>/`（CSRF トークン非露出）、`_emitEvent` 単一 `SecretRedactor` マスク境界、および旧モックデーモン（`-32601` 応答）に対する既存 22 ルート後方互換を 100% 維持する。
- **具体的な実施内容と成果・完了条件**:
  1. **`[D-1416]` `KanbanAcpBridge` 拡張**:
     - `cwd` / `botHome` の可変プライベートフィールド＋公開 getter 化、`_recentWorkspaces`（最大 12 件）管理、`switchWorkspace`（失敗時非破壊、成功時のスコープ＆プライマリセッション同期・非プライマリ `_sessionsByActorKey` キャッシュクリア＋`workspace_switched` イベント）を実装する。
     - `sendChatPrompt` でのプロファイル別専用ストリーム解決（`targetPersonaId` 明示または `'chat:direct:*'` 指定時は先頭 `@other` による `resolvedPersonaId` 書換を抑止し、Mode B/C では `_meta` に `'fm_agent_os/targetPersonaId'` と `'chat:direct:$resolvedPersonaId'` を明示付与、Mode A では `'chat:direct:mode_a'` を明示付与；未指定かつレガシー `'chat:main'` 呼び出し時のみ既存の先頭 `@mention` フォールバックを維持）を実装する。
     - ワークスペース・チャット履歴／グループ議論・カンバン拡張・共有テキスト・プロファイル CRUD・自己改善デバッグの全ブリッジメソッド、`_handleIncomingNotification` の 4 新通知（`chat_event`, `shared_board_event`, `persona_event`, `workspace_event`）単一マスク中継、および `getState()` の `recentWorkspaces` / `activeGroupChat` 追加を実装する。
  2. **`[D-1417]` `KanbanServer` 拡張**:
     - [42_spec_acp_and_workbench_server.md](./42_spec_acp_and_workbench_server.md) `[D-1417]` 表の全 19 新設エンドポイント（`GET` 5 ルート＋`POST` 14 ルート）をすべて `KanbanCsrfGuard` 検証ブロックの内側に実装し、`_sendRpcError` の HTTP ステータス変換（`403` / `409` / `404` / `400`）を拡張する。
  3. **セキュリティ＆互換単体テスト実装**:
     - 全 19 新設ルートに対する CSRF トークン欠落・改ざん・不正 `Origin` の `403 Forbidden` 網羅テスト、秘密文字列 `[REDACTED]` マスクテスト、新設全 API のモックピア往復テスト、および既存 `kanban_unit_and_security_test.dart` の全件 pass を確認する。
- **WP 完了時の自己確認コマンド**:
  ```powershell
  mise exec -- dart analyze
  mise exec -- dart test packages/agent_workbench/test
  mise exec -- dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart
  ```
- **統合先・後続への引き渡し / 未決事項**:
  - `WP-4` と合流し、`WP-6`（3 ペイン Web UI 全面刷新）へ引き渡す。未決事項 `0` 件。

---

### `WP-6`: `agent_workbench` 3 ペイン統合 Web UI・内蔵セーフ Markdown レンダラ・アセット再生成＆フルスタック UI テスト

- **目的・対応REQ・対応設計ID**:
  - `packages/agent_workbench/web/**` を新 3 ペイン統合ワークベンチ UI（トップバー `cwd` 切替ダイアログ・左ペイン Selected/Activity 2 系統インジケーター・Mode A 縮退統一 `[D-1418]`、中央シングル／グループ別テーマ＆`maxBotTurns`＆インライン完了通知次アクション `[D-1419]`、右ペイン横 1 列 6 カラム独立 `Blocked` カンバン＆常時編集 `<dialog>`＆分解プレビュー `<dialog>` `[D-1420]`、共有テキスト＆`https?://` ゼロ・`.innerHTML` ゼロ内蔵セーフ Markdown DOM レンダラ `[D-1421]`、プロファイル CRUD UI `[D-1422]`、自己改善リアルタイム進行モニター＆独立ログ／プロセスタブ `[D-1423]`）へ全面刷新し、`tool/embed_web_assets.dart`（8 JS モジュール＝計 10 Web ファイル）を更新して `kanban_ui_assets.dart` を再生成し、UI 純粋性・XSS・フルスタック連携テストを完成させる（`[D-1424]`）。
  - **対応 REQ**: `REQ-01`, `REQ-02`, `REQ-03`, `REQ-04`, `REQ-05`, `REQ-06`, `REQ-07`, `REQ-08`, `REQ-09`, `REQ-10`
  - **対応設計 ID**: `[D-1418]`, `[D-1419]`, `[D-1420]`, `[D-1421]`, `[D-1422]`, `[D-1423]`, `[D-1424]`
- **担当専門役**: `fm-dev-develop`
- **必要な入力・参照版**:
  - `WP-4` および `WP-5` の双方が完了・統合された作業ツリー
  - 必読仕様: [40_specification.md](./40_specification.md) §4.3・§5.1、[42_spec_web_ui_and_markdown.md](./42_spec_web_ui_and_markdown.md) 全節（`[D-1418]` 〜 `[D-1424]`）
- **前提・開始条件（依存 WP）**:
  - `WP-4` と `WP-5` がともに完了し、全 7 パッケージの `dart analyze` が通過していること。
- **排他編集範囲（対象ファイル一覧）と維持する振る舞い**:
  - **新規作成・置換ファイル（`packages/agent_workbench/web/` 配下全 10 ファイル構成、旧 `02`〜`05` JS ファイルは削除して以下の 8 JS に置換）**:
    - `packages/agent_workbench/web/index.html`
    - `packages/agent_workbench/web/styles.css`
    - `packages/agent_workbench/web/js/01_state_and_api.js`
    - `packages/agent_workbench/web/js/02_markdown_renderer.js`
    - `packages/agent_workbench/web/js/03_pane_left_and_header.js`
    - `packages/agent_workbench/web/js/04_pane_center_chat.js`
    - `packages/agent_workbench/web/js/05_pane_right_kanban.js`
    - `packages/agent_workbench/web/js/06_pane_right_boards_profiles.js`
    - `packages/agent_workbench/web/js/07_pane_right_growth_logs.js`
    - `packages/agent_workbench/web/js/08_ws_and_init.js`
  - **変更許可ファイル**:
    - `packages/agent_workbench/tool/embed_web_assets.dart`（`expectedWebJsFiles` 8 ファイル更新、`dart:io` / `dart:convert` のみ依存維持）
    - `packages/agent_workbench/lib/src/kanban_ui_assets.dart`（**手編集禁止**：必ず `embed_web_assets.dart` 実行により LF 自動生成すること）
    - `packages/agent_workbench/test/kanban_workbench_ui_test.dart`（新 10 ファイル数・新 3 ペイン DOM アンカー・6 カラム分類・セーフ Markdown XSS 無害化・WS キャッシュ失効検査へ同期更新）
    - 必要に応じて実 `AcpServer` ⇄ `KanbanAcpBridge` ⇄ `KanbanServer` をインメモリ／パイプ接続して全機能を結合検証するテストファイル（例: `packages/agent_acp/test/kanban_workbench_fullstack_integration_test.dart`）
  - **変更禁止範囲**:
    - `WP-5` 所有の `packages/agent_workbench/lib/src/{kanban_acp_bridge,kanban_server,kanban_csrf,kanban_cli_runner}.dart`（万一 UI 結合で軽微な不整合が見つかった場合のみ leader へ報告または最小修正を明示記録）、`agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`, 全 `pubspec.yaml`, `docs/**`
  - **維持する振る舞い（`A-01` 絶対厳守）**:
    - `packages/agent_workbench/web/**` 全 10 ファイル（コード・コメント・正規表現・SVG 属性すべて）および生成物 `kanban_ui_assets.dart` において、**`RegExp(r'https?://', caseSensitive: false)` マッチ `0` 件**、`xmlns=` `0` 件、インライン `on*=` イベントハンドラ `0` 件、`.innerHTML` / `outerHTML` / `insertAdjacentHTML` `0` 件を厳守する。
- **具体的な実施内容と成果・完了条件**:
  1. **`[D-1418]` 実装**: トップバー（`#cwd-display-pill`, `#btn-copy-cwd`, `#change-pill`, `#bothome-pill`, `#btn-open-workspace-dialog`, `#workspace-switch-dialog`）、3 ペイン CSS Grid（`#pane-left-bots`, `#pane-center-chat`, `#pane-right-workspace`）、左ペイン 2 系統独立インジケーター（Selected `.is-selected` ＆ Activity `speaking`/`checking_intent`/`workingCards`/`reflecting`）、および Mode A 統一 3 ペイン縮退表示＆ `#btn-connect-bothome` 導線を実装する。
  2. **`[D-1419]` 実装**: 中央ペインのシングル／グループ切替タブと `data-chat-mode="single"|"group"` 別配色テーマ、`#group-participants-bar`、`#group-max-turns`（`1..30`）、`#group-turn-counter`、`#btn-group-stop`、`timelinesByStreamKey` 分離（`card:*` / `retro:*` 混入完全排除）、`GET /api/chat/history` 復元、インライン `.chat-task-notify-card`（`jj diff` / `Approve -> Done` / `Rework` / `回答 Resume` / `次 Ready 開始`）、および `#btn-chat-decompose` を実装する。
  3. **`[D-1420]` 実装**: マトリクス折り返し廃止・`flex-wrap: nowrap` 横 1 列 6 カラム（`backlog`, `ready`, `in_progress`, **`blocked`**［停止理由バッジ付き］, `review`, `done`）、プロジェクト絞り込み `#board-workspace-filter`、順列移動ボタン＆ドラッグ並び替え、常時編集可能な `<dialog id="card-editor-dialog">`（`implementedByPersonaIds` 等は Read-Only 表示）、および `<dialog id="decompose-preview-dialog">`（サブタスク採用除外・編集・順序調整・一括反映）を実装する。
  4. **`[D-1421]` 実装**: `02_markdown_renderer.js` に `createElement` + `textContent` のみによる `renderSafeMarkdown` と `://` 文字列不使用の `URL.protocol` 比較 `sanitizeLinkHref` を実装し、右ペイン［共有テキスト］タブ（過去ボード一覧呼び出し・新規・編集／Markdown プレビュー／分割・未保存編集中バナー保護）を構築する。
  5. **`[D-1422]` & `[D-1423]` 実装**: 右ペイン［プロファイル設定］タブ（新規／編集切替、プリセット＆`64 KiB` 以下画像 Data URI アイコン、`profile.yaml` 項目、4 種定義 Markdown エディタ＆セーフプレビュー、アーカイブ削除）、［自己改善・スキル］タブ（プロファイル別バッファ／タイマー一覧、ジョブキュー＆`noopReason`/`errorMessage`/`conflictedFiles`、`#btn-reflect-now`、スキル統計・共有昇格、`Revert Growth`）、および独立［ログ / プロセス］タブ（PID ツリー・`SIGSTOP`/`SIGCONT`/`SIGKILL`・種別フィルタ付き統合イベントログ）を実装する。
  6. **`[D-1424]` 実装**: `08_ws_and_init.js` のイベント限定リフレッシュと `window.__fmWorkbenchHelpers` 公開を実装し、`embed_web_assets.dart` を更新・実行して `kanban_ui_assets.dart` を生成し、`kanban_workbench_ui_test.dart`（およびフルスタック統合テスト）を更新して全 7 パッケージのテストを通過させる。
- **WP 完了時の自己確認コマンド**:
  ```powershell
  mise exec -- dart run packages/agent_workbench/tool/embed_web_assets.dart
  mise exec -- dart run packages/agent_workbench/tool/embed_web_assets.dart --check
  mise exec -- dart analyze
  mise run test
  ```
- **統合先・後続への引き渡し / 未決事項**:
  - 全実装 WP のコード・埋め込みアセット・自動テストが揃った成果版を、独立検証役 `fm-dev-tester`（`WP-7`）へ引き渡す。未決事項 `0` 件。

---

### `WP-7`: 最終独立統合検証・AOT 3 `.exe` 先行再ビルド＆ `dart run` ／クリーン `PATH` 単体 `.exe` 双方での `E2` 実機観測・再起動復元検証

- **目的・対応REQ・対応設計ID**:
  - 実装担当（`fm-dev-develop`）から独立した `fm-dev-tester` セッションにおいて、**必ず最初に埋め込みアセット同期検査と AOT 3 実行バイナリの最新ソースからの強制再ビルド＆ハッシュ記録を行い（古い `build/*.exe` 参照罠の完全排除）**、全 7 パッケージの `dart analyze`・`dart test`（`E1`, `E3`）を独立実行した上で、決定論的ローカル LLM HTTP ハーネスと実 `jj` 隔離リポジトリを用いて **`dart run` 形態および Dart SDK / `mise` 除外クリーン `PATH` 単体 `build/acp_kanban_app.exe` 形態の双方で `REQ-01` 〜 `REQ-10` の全主要シナリオ・異常系・別 PID 再起動復元（`E2`）を実機観測** し、独立受入判定（`fm-dev-acceptance`）がそのまま照合可能な検証証跡を揃える。
  - **対応 REQ**: `REQ-01` 〜 `REQ-10`（全 10 件）
  - **対応設計 ID**: `[D-1401]` 〜 `[D-1424]`（全 24 件）
- **担当専門役**: `fm-dev-tester`
- **必要な入力・参照版**:
  - `WP-1` 〜 `WP-6` がすべて完了した統合済み作業ツリー（対象 commit / `jj` change ID / 未コミット差分状態を最初に採取）
  - 必読文書: [30_requirement.md](./30_requirement.md) §2・§5、[40_specification.md](./40_specification.md) §4.3・§5、[42_spec_domain_drivers_and_runtime.md](./42_spec_domain_drivers_and_runtime.md) §6、[42_spec_acp_and_workbench_server.md](./42_spec_acp_and_workbench_server.md) §3、[42_spec_web_ui_and_markdown.md](./42_spec_web_ui_and_markdown.md) §4
- **前提・開始条件（依存 WP）**:
  - `WP-1` 〜 `WP-6` がすべて完了していること。
- **排他編集範囲（対象ファイル一覧）と維持する振る舞い**:
  - **一時検証ハーネス・ログ出力先**:
    - 一時スクリプト（決定論的ローカル LLM HTTP モックサーバー・HTTP/WS `E2` 観測ドライバ等）を作る場合は、リポジトリルートの `.planworks/` 配下のみを使用し、検証完了後に不要な一時プロセス・一時ディレクトリを確実にクリーンアップする（`docs/` 配下に一時スクリプトを作ることは禁止）。
    - 永続証跡レポートを保存する場合は、leader が指定するプラン内パス（または返却報告＋leader による `90_status.md` / `env_manifest.md` 記録）に従う。
  - **変更禁止範囲**:
    - **`packages/**` の製品コード・Web アセット・既存テストの改変は禁止**（`fm-dev-tester` は検証専任であり、万一不具合・不一致を発見した場合は自分で製品コードを直さず再現コマンドと観測結果を添えて `Must-fix` / `Critical` として leader へ返却する。ただし `mise run build` による `build/*.exe` の最新ビルド出力更新は必須作業に含む）。
- **具体的な実施内容と完了条件（順序厳守の 3 段階）**:
  1. **【ステップ 1：先行必須】Web アセット一致確認 ＆ AOT 3 `.exe` 最新再ビルド・SHA-256 採取**:
     - `embed_web_assets.dart --check` が終了コード `0` で一致することを確認する。
     - 既存の古い `build/*.exe` を残したまま試験することを防ぐため、**他のテストや `E2` 観測を始める前に必ず `mise run build`（または 3 本すべての `dart compile exe`）を実行** し、`build/agent_os_daemon.exe`、`build/acp_cli_client.exe`、`build/acp_kanban_app.exe` の生成時刻と SHA-256 ハッシュを採取・記録する。
  2. **【ステップ 2：`E1` / `E3`】全 7 パッケージ静的解析 ＆ 全自動テスト・純粋性検査の独立実行**:
     - 全 7 パッケージに対する `mise exec -- dart analyze` がエラー・警告ともに **`0` 件（`No issues found!`）** であることを確認する。
     - 全 7 パッケージの自動テスト（`mise run test`、`stage3_architecture_and_purity_test.dart` `E3-1`〜`E3-5` 含む）を実行し、**`0 fail / 0 skip`** で全件合格することを確認する。
     - 構造照合（`E3`）：7 パッケージの `pubspec.yaml` に新規外部 Pub パッケージ依存が追加されていないこと、`packages/agent_workbench/web/**` 全 10 ファイル・`kanban_ui_assets.dart`・配信 `GET /` HTML に `https?://` が `0` 件・`.innerHTML` が `0` 件であること、`BoardCard` がイミュータブルであり `VfsAclPolicyBuilder` が `/workspace/board`・`/workspace/profiles`・`/workspace/shared_boards` を保護していることを照合する。
  3. **【ステップ 3：`E2`】決定論的ローカル LLM ハーネス＋実 `jj` 隔離リポジトリによる 2 形態実機観測＆別 PID 再起動復元検証**:
     - ローカルループバック上で動作する決定論的 LLM HTTP ハーネス（OpenAI 互換または Ollama `/v1/chat/completions` エンドポイント）と、一時作成した実 `.jj` リポジトリ `<repoA>`, `<repoB>`, `<botHome>` を用意し、以下の **形態 A・形態 B の双方** で HTTP + WebSocket 実通信を一気通貫観測する：
       - **形態 A（開発実行形態）**: `mise exec -- dart run packages/agent_workbench/bin/acp_kanban_app.dart ...`
       - **形態 B（単体 AOT 配布形態）**: `PATH` から Dart SDK および `mise` シムディレクトリを除外し（実 `jj` とシステム標準パスのみ残したクリーン `PATH`、`where.exe dart` が失敗することを事前確認）、`build/acp_kanban_app.exe`（隣接 `build/agent_os_daemon.exe` 自動起動）を直接起動する形態。
     - **実観測必須チェックリスト（`REQ-01` 〜 `REQ-10` 網羅）**:
       1. **`--bot-home` 未指定起動（Mode A `U-05`）と動的接続（`REQ-01`, `REQ-02`）**: `--bot-home` なしで起動し、`KANBAN_READY url=http://127.0.0.1:<port>/` 出力（トークン非露出）、`GET /` の統一 3 ペイン DOM、CSRF なし `/api/state` の `403` 拒否を確認後、`POST /api/workspace/switch` で `<botHome>` と `<repoA>` を動的接続し、さらに `<repoA> -> <repoB>` への無再起動 `cwd` 切替と非 `.jj` パス指定時の `400 (NOT_A_JJ_REPO)` ＆ `<repoB>` 維持を観測する。
       2. **プロファイル CRUD とシングルチャット分離（`REQ-03`, `REQ-08`）**: `POST /api/personas/create` / `update` で複数プロファイル（例: `architect`, `implementer`, `reviewer`、アイコン付き）を追加・更新し、再起動なしで `/api/personas` に反映され、プロファイル別シングルチャット送信と `GET /api/chat/history?mode=single&personaId=...` 分離保持を観測する。
       3. **グループチャット `U-01` ハイブリッド進行と共有テキスト共同編集 `U-04`（`REQ-04`, `REQ-07`）**: `POST /api/chat/group/send` で `@mention` 連鎖 → 会話停止時ラウンドロビン口挟み＆Bot による共有テキスト更新 → 無言 `[PASS]`（チャット非露出・カウント非消費）全員収束、および `maxBotTurns` 上限停止を WebSocket `chat_event` / `shared_board_event` で観測し、人間側からの `POST /api/shared_boards/save` と過去ボード一覧再呼び出し、``<botHome>/shared_boards/*.md`` 実ファイル存在を確認する。
       4. **タスク分解 `U-02`・6 カラム常時編集・順列変更・完了チャット通知＆次アクション（`REQ-05`, `REQ-06`）**: `POST /api/board/decompose`（この時点でカード増加 `0` 件を確認）→ `POST /api/board/batch_create` 一括起票 → `POST /api/board/update` 常時編集（および `implementedByPersonaIds` 改ざん/`assignee == reviewer` の `400` 拒否）→ `POST /api/board/reorder` 順列変更 → チャット起点でのカード実行開始 → `review` 到達時の WebSocket `chat_event`（`task_notification`）受信 → 通知アクション相当の `POST /api/diff` ＆人間 `Approve -> Done` 遷移を観測する。
       5. **自己改善デバッグ進行モニター（`REQ-09`）**: `GET /api/growth/status` でプロファイル別バッファ・ジョブ状態を取得し、`POST /api/growth/reflect` 手動実行後に `growth_event` と完了結果（スキル更新または `noopReason`）が `GET /api/growth/status` で取得できることを観測する。
       6. **クリーンシャットダウンと別 PID 再起動復元（`REQ-02` 〜 `REQ-10`）**: 初回起動の `daemonPid1` を記録した上で `POST /api/shutdown` により `exitCode == 0` で終了させ、同一 `<botHome>` / `<repoB>` で再起動（`daemonPid2 != daemonPid1`）した直後に、カード編集内容・`sortOrder` 順列・共有テキスト一覧と本文・追加プロファイル・シングル／グループチャット履歴＆タスク通知カードが欠損なく一致復元されることを観測する。
- **WP 完了時の確認コマンド骨格**:
  ```powershell
  # 1. Web アセット同期検査 & AOT 3 バイナリの強制最新再ビルド + SHA-256 記録
  mise exec -- dart run packages/agent_workbench/tool/embed_web_assets.dart --check
  Remove-Item -Force build\agent_os_daemon.exe, build\acp_cli_client.exe, build\acp_kanban_app.exe -ErrorAction SilentlyContinue
  mise run build
  Get-FileHash build\agent_os_daemon.exe, build\acp_cli_client.exe, build\acp_kanban_app.exe -Algorithm SHA256

  # 2. 全 7 パッケージ静的解析 & 全自動テスト
  mise exec -- dart analyze
  mise run test

  # 3. E2 実機観測（dart run 形態 & Dart/mise 除外クリーン PATH 単体 build/acp_kanban_app.exe 形態）
  # (.planworks/ 配下の決定論的ローカル LLM HTTP ハーネス + E2 観測スクリプトで実行し、終了後に一時資産を掃除)
  ```
- **統合先・後続への引き渡し / 未決事項**:
  - `E1` / `E2` / `E3` の実行結果・対象 commit / SHA-256・観測サマリを Lv.2 `fm-dev-implement` leader へ返却し、独立受入判定（`fm-dev-acceptance`）へ引き渡す。未決事項 `0` 件。

---

## 5. 現時点での開始可能判定と `90_status.md` への反映事項

1. **計画完了後（`implement` 工程移行時）に直ちに開始できる作業**:
   - **`WP-1`**（前提条件すべて充足、技術的未決事項 `0` 件、利用者判断待ち `0` 件）。
2. **先行 WP の完了を待って開始する作業**:
   - **`WP-2`**: `WP-1` 完了・照合後に開始。
   - **`WP-3`**: `WP-2` 完了・照合後に開始。
   - **`WP-4` および `WP-5`**: `WP-3` 完了・照合後に開始（パッケージ単位で編集ファイルが 100% 分離されているため **`WP-4` ∥ `WP-5` 並列実行可能**）。
   - **`WP-6`**: `WP-4` と `WP-5` の双方が完了・照合後に開始。
   - **`WP-7`（`fm-dev-tester`）**: `WP-6` 完了・全実装凍結後に開始。
3. **`90_status.md` の「REQ の実装・受け入れ」表 `WP` 列への転記一覧**:
   - `REQ-01`: `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7`
   - `REQ-02`: `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7`
   - `REQ-03`: `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7`
   - `REQ-04`: `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7`
   - `REQ-05`: `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7`
   - `REQ-06`: `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7`
   - `REQ-07`: `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7`
   - `REQ-08`: `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7`
   - `REQ-09`: `WP-2, WP-4, WP-5, WP-6, WP-7`
   - `REQ-10`: `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7`
