tier: Full
state: done
worklog: disabled

# 進捗管理正本（90_status.md）— `plan_20261208_kanban_workbench_renewal`

## 基本情報

- **プランディレクトリ**: `docs/plan_20261208_kanban_workbench_renewal/`
- **区分**: `Full`（`acp_kanban_app`［`packages/agent_workbench`］の 3 ペイン UI 全面リニューアルに加え、プロジェクト切替・ハイブリッド進行グループチャット・タスク常時編集／順列編集／要件分析分解・完了チャット通知＆次アクション・共有テキストボード・プロファイル CRUD・自己改善デバッグ進行可視化を実現するための `agent_domain` / `agent_drivers` / `agent_runtime` / `agent_acp` / `agent_workbench` 横断のシステムコール・ACP `_fm_agent_os/*` RPC・ローカル HTTP/WS API 拡張を含むアーキテクチャ変更）
- **要求検討ベース文書**: `docs/plan_20261208_kanban_workbench_renewal/acp_kanban_app_renewal_requirements.md`（利用者指定により同ディレクトリ内に保存済み）
- **環境宣言**: `docs/plan_20261208_kanban_workbench_renewal/env_manifest.md`（初回計画版 `r1` 固定文書 11 本および基準ソース・既存 AOT `.exe` の SHA-256 記録済み）
- **指摘対応モード**: 通常（既定：`Critical` / `Must-fix` のみ修正対象、`Suggest` は `50_review_notes.md` に記録して見送り可）
- **反復上限（元のゴールに対して初回計画時に固定・累積）**:
  - 同一 REQ への差し戻し・確認再実行: REQ ごと累積 3 回
  - 再計画 `RP`: ゴール全体で累積 2 回（ゴール不変の検証手段差し替えは RP 回数に数えない）
- **事前合意事項（2026-12-08 利用者回答確定済み・`acp_kanban_app_renewal_requirements.md` §5 ＆ `30_requirement.md` §3.3 反映済み）**:
  1. **`U-01`（グループチャットの発言進行）**: 基本は `@mention` 連鎖で会話を繋ぎ、メンション指名なしで会話が止まった際はラウンドロビンで他 Bot に発言したい要素（口を挟む要素）があるかをチェックして発言または `PASS`（全員 `PASS` で自然収束）とするハイブリッド方式を採用し、常に回数上限（`maxBotTurns`）を強制する。
  2. **`U-02`（要件分析＆タスク分解の起票方針）**: チャット内からの相談起票・手動追加タスクからの要件分析＆分解ともに、分解案を一度プレビュー提示し確認・微調整を経てカンバンへ反映する方針とする。
  3. **`U-03`（カンバンカラム構成）**: マトリクス配置を廃止し、`needs_input` や問題発生で進行停止したタスクが一目でわかる独立カラム **`Blocked`**（`needs_input` / `blocked` / `conflict` / `failed`）を設けた横 1 列 6 カラム構成（`Backlog` / `Ready` / `In Progress` / `Blocked` / `Review` / `Done`）とする。
  4. **`U-04`（共有テキストボードの保存と履歴範囲）**: Bot フォルダ内に複数 Markdown ファイルとして保存し、過去のリストから呼び出し・閲覧・編集（および Markdown 装飾プレビュー切替）可能とする。リビジョン履歴管理機能は今回のスコープに含めない。
  5. **`U-05`（`--bot-home` 未指定起動時の扱い）**: マルチプロファイル前提の 3 ペイン UI に統一し、`--bot-home` 未指定時は単一 `default` プロファイルの縮退表示（＋UI からの Bot フォルダ選択・初期化導線）としつつ既存 CLI / API 後方互換を維持する。

## 現在の進行

| 項目 | 内容 |
| --- | --- |
| 現在の工程 / 担当 | `implement`（完了・返却済み） / Lv.2 implement leader（トップ agent `conversation://ca9d6308-2949-4f9d-aaf8-04fe32d90b8c`、Lv.1 process leader 兼任） |
| 担当 leader の実行参照 | `conversation://ca9d6308-2949-4f9d-aaf8-04fe32d90b8c` |
| 呼び出し元 / 返却先 | 利用者（`fm-dev-process` 指定） / 利用者 |
| 工程の結果 | **`complete`**（`WP-1`〜`WP-6` 全実装、`WP-7` 先行 AOT 3 `.exe` 再ビルド＆全 752 テスト・2 形態 `E2` 実機観測、`REQ-01`〜`REQ-10` 全 10 件独立受入 `pass`、`fm-dev-release` as-built 現行文書 7 本＋`50_review_notes.md` §7 反映完了） |
| 基準ソース版 | Git HEAD `da974672b6170a4d0a960779866890e8176157a8`（計画文書コミット後・製品コード `packages/**`, `pubspec.yaml`, `mise.toml` は `f9729a4fbbd6dd7965da2b2c1c380797009baaf3` から差分 0 件・作業ツリークリーン） |
| 採用計画 | `r1`（復元用参照: Git commit `da974672b6170a4d0a960779866890e8176157a8` ＆ `env_manifest.md` SHA-256 一覧。独立計画レビュー `PT-04`/`PT-06` 通過済み `ready` を採用） |
| 改訂案 | なし |
| 再計画要求 | なし |
| 現在の作業 / 次の作業 | 全工程完了（未了作業なし、未回収の専門役なし） / 利用者へ完了報告を返却（`git commit` / `git push` / 外部配布は依頼範囲外のため未実施） |
| 保留理由 / 再開条件 | なし |
| 反復累積カウント | REQ 差し戻し・確認再実行: `REQ-01`〜`REQ-10` 各 `0/3` / ゴール全体 RP: `0/2` |

## 計画成果物マップ（Full 区分）

| 文書 | 担当役 | 保存先 | 状態 |
| --- | --- | --- | --- |
| 事前要求検討書 | Lv.2 plan leader（利用者合意反映） | `docs/plan_20261208_kanban_workbench_renewal/acp_kanban_app_renewal_requirements.md` | 確定・SHA-256 記録済み（`r1`） |
| 要望・背景・仮説 | `fm-dev-requirement` | `docs/plan_20261208_kanban_workbench_renewal/10_claim.md` | 確定・SHA-256 記録済み（`r1`, `H-01`） |
| 利用場面・範囲・対象外 | `fm-dev-requirement` | `docs/plan_20261208_kanban_workbench_renewal/20_app_requirement.md` | 確定・SHA-256 記録済み（`r1`, `H-01`） |
| 要求・受入条件・確認方法 | `fm-dev-requirement` | `docs/plan_20261208_kanban_workbench_renewal/30_requirement.md` | 確定・SHA-256 記録済み（`r1`, `REQ-01`〜`REQ-10`, 未決 B = 0 件, `H-01`） |
| 全体設計・分割設計書 | `fm-dev-architect` | `docs/plan_20261208_kanban_workbench_renewal/40_specification.md`, `42_spec_domain_drivers_and_runtime.md`, `42_spec_acp_and_workbench_server.md`, `42_spec_web_ui_and_markdown.md` | 確定・SHA-256 記録済み（`r1`, `D-1401`〜`D-1424`, `H-02`, `H-05`） |
| ワークパッケージ・依存・手順 | `fm-dev-taskplanner` | `docs/plan_20261208_kanban_workbench_renewal/41_work_packages.md` | 確定・SHA-256 記録済み（`r1`, `WP-1`〜`WP-7`, `H-03`, `H-06`） |
| レビュー所見・対応履歴 | `fm-dev-reviewer` / leader | `docs/plan_20261208_kanban_workbench_renewal/50_review_notes.md` | 確定・SHA-256 記録済み（`r1`, 残存阻害 0 件, `H-04`, `H-07`） |
| 利用者向けレビュー案内 | Lv.2 plan leader | `docs/plan_20261208_kanban_workbench_renewal/60_review_packet.md` | 確定・SHA-256 記録済み（`r1`, `H-08`） |
| 環境宣言 | Lv.2 plan leader | `docs/plan_20261208_kanban_workbench_renewal/env_manifest.md` | 確定（`r1`, `H-08`） |
| 進捗管理正本 | Lv.2 plan leader | `docs/plan_20261208_kanban_workbench_renewal/90_status.md` | 確定（`ready` 返却同期済み, `H-08`） |

## 依頼中・予定作業

現在、依頼中または予定している作業はありません（全実装 `WP-1`〜`WP-6`、独立検証 `WP-7`、独立受入判定、および `fm-dev-release` 完了処理がすべて完了・履歴 `H-09`〜`H-17` へ転記済み）。

## REQ の実装・受け入れ

| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `REQ-01` | 3 ペイン統合 UI 再設計（左 Bot/Profile リスト＆選択中・発言中 2 系統インジケーター、中央シングル/グループモード別テーマ、右 5 タブ動的ワークスペース）と `--bot-home` 未指定時の統一 3 ペイン縮退表示・Bot フォルダ接続導線（`U-05`） | `D-1407, D-1409, D-1410, D-1411, D-1416, D-1418, D-1419, D-1422, D-1423, D-1424` | 今回実装 | `GET /` DOM/テーマ/インジケーター/XSS テスト、`--bot-home` 有無双方の実起動 HTTP/WS 観測、`embed_web_assets.dart --check` ＆ CSP 照合 | `E1, E2, E3` | `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7` | `implemented` | `docs/plan_20261208_kanban_workbench_renewal/55_wp7_verification_report.md:"1.1 Web アセット同期検査"`, `55_wp7_verification_report.md:"3.1 必須 6 項目チェックリスト実測結果"`, `packages/agent_workbench/web/index.html:"pane-left-bots"` | `pass`（`fm-dev-acceptance` `conversation://136b1136-9133-4e25-9f2d-4472311f8dca` / `r1` `da974672`+WP-1〜6凍結ツリー / `H-16`） |
| `REQ-02` | カレントディレクトリ（`cwd`）・`jj` 状態の常時表示、無再起動でのプロジェクト `cwd`（`.jj` 検証付き）動的切り替え、および UI からの Bot ホーム動的選択・初期化接続 | `D-1409, D-1411, D-1416, D-1417, D-1418` | 今回実装 | 複数 `.jj` リポジトリ間の動的 `cwd` 切替・Bot ホーム動的接続・非 `.jj` 拒否＆旧状態維持・稼働中カード非破壊の自動テストおよび実プロセス切替観測 | `E1, E2` | `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7` | `implemented` | `docs/plan_20261208_kanban_workbench_renewal/55_wp7_verification_report.md:"2.2 全 7 パッケージ自動テスト"`, `55_wp7_verification_report.md:"3.1 必須 6 項目チェックリスト実測結果"`, `packages/agent_workbench/lib/src/kanban_server.dart:"/api/workspace/browse"` | `pass`（`fm-dev-acceptance` `conversation://136b1136-9133-4e25-9f2d-4472311f8dca` / `r1` `da974672`+WP-1〜6凍結ツリー / `H-16`） |
| `REQ-03` | プロファイル切替シングルチャット分離（`card:*` ストリーム混線排除・リロード/再起動履歴復元）と要件分析からの他プロファイル相談・作業依頼 | `D-1403, D-1406, D-1408, D-1415, D-1416, D-1417, D-1419` | 今回実装 | プロファイル別履歴分離・`card:*` 非混入・再起動履歴復元・`sys_ask_persona`＋`sys_dispatch_card` 連携・異常系/キャンセルの自動テストおよび実サーバー往復観測 | `E1, E2` | `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7` | `implemented` | `docs/plan_20261208_kanban_workbench_renewal/55_wp7_verification_report.md:"2.2 全 7 パッケージ自動テスト"`, `55_wp7_verification_report.md:"3.1 必須 6 項目チェックリスト実測結果"`, `packages/agent_workbench/lib/src/kanban_server.dart:"/api/chat/history"` | `pass`（`fm-dev-acceptance` `conversation://136b1136-9133-4e25-9f2d-4472311f8dca` / `r1` `da974672`+WP-1〜6凍結ツリー / `H-16`） |
| `REQ-04` | 全プロファイル参加グループチャットとハイブリッド発言進行制御（`U-01`：`@mention` 連鎖＋会話停止時ラウンドロビン口挟みチェック／無言 `PASS` 自然収束＋回数上限 `maxBotTurns` 強制・手動停止） | `D-1403, D-1406, D-1407, D-1415, D-1416, D-1417, D-1419` | 今回実装 | 決定論的フェイク LLM によるメンション連鎖→停止→ラウンドロビン発言/再メンション→全員 `PASS` 収束・`maxBotTurns` 境界停止・手動中断・ツール権限境界テストおよび実サーバー WS 観測 | `E1, E2` | `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7` | `implemented` | `docs/plan_20261208_kanban_workbench_renewal/55_wp7_verification_report.md:"2.2 全 7 パッケージ自動テスト"`, `55_wp7_verification_report.md:"3.1 必須 6 項目チェックリスト実測結果"`, `packages/agent_runtime/lib/src/chat/group_chat_orchestrator.dart:"class GroupChatOrchestrator"` | `pass`（`fm-dev-acceptance` `conversation://136b1136-9133-4e25-9f2d-4472311f8dca` / `r1` `da974672`+WP-1〜6凍結ツリー / `H-16`） |
| `REQ-05` | 横 1 列 6 カラム（独立 `Blocked` カラム・マトリクス禁止 `U-03`）カンバンボード、登録後チケットの常時ダイアログポップアップ編集、および UI／チャット双方からの順列（`sortOrder`）編集 | `D-1401, D-1402, D-1403, D-1408, D-1412, D-1416, D-1417, D-1420` | 今回実装 | 10 状態→6 カラム（`Blocked` 集約）分類・ダイアログ常時編集・職務分掌 `implementedByPersonaIds` 保護・`board_update`/`board_reorder`/`sys_board_*` 順列永続テスト、再起動復元実観測、イミュータブル/VFS 保護照合 | `E1, E2, E3` | `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7` | `implemented` | `docs/plan_20261208_kanban_workbench_renewal/55_wp7_verification_report.md:"2.3 アーキテクチャ純度・実装構造の独立照合"`, `55_wp7_verification_report.md:"3.1 必須 6 項目チェックリスト実測結果"`, `packages/agent_domain/lib/src/board_card.dart:"BoardColumnKind resolveColumn()"` | `pass`（`fm-dev-acceptance` `conversation://136b1136-9133-4e25-9f2d-4472311f8dca` / `r1` `da974672`+WP-1〜6凍結ツリー / `H-16`） |
| `REQ-06` | 手動タスク追加＆要件分析・タスク分解プレビュー一括起票（`U-02`）、チャット／カンバン双方向タスク実行開始、および完了・停止時チャット通知カードからの次アクション（差分・承認・差し戻し・回答 Resume・次開始） | `D-1401, D-1402, D-1403, D-1406, D-1408, D-1412, D-1415, D-1416, D-1417, D-1419, D-1420` | 今回実装 | 手動タスク/チャットからの分解案プレビュー編集・一括起票テスト、双方向実行開始＆重複開始拒否テスト、完了/停止チャット通知からの承認・差分・回答 Resume E2E テストおよび実サーバー観測 | `E1, E2` | `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7` | `implemented` | `docs/plan_20261208_kanban_workbench_renewal/55_wp7_verification_report.md:"2.2 全 7 パッケージ自動テスト"`, `55_wp7_verification_report.md:"3.1 必須 6 項目チェックリスト実測結果"` | `pass`（`fm-dev-acceptance` `conversation://136b1136-9133-4e25-9f2d-4472311f8dca` / `r1` `da974672`+WP-1〜6凍結ツリー / `H-16`） |
| `REQ-07` | 共有テキストボード（Bot フォルダ内複数 Markdown 保存・過去リスト呼び出し閲覧・ユーザー編集・外部 URL ゼロ内蔵サニタイズ Markdown 装飾プレビュー・全 Bot 共同読み書き/消去 `U-04`） | `D-1404, D-1407, D-1413, D-1416, D-1417, D-1421, D-1424` | 今回実装 | 複数ボード保存/過去呼び出し・外部 `cwd` 時を含む複数 Bot `sys_shared_board_*` 排他共同編集・内蔵 Markdown 装飾＆XSS 無害化・トラバーサル拒否テスト、実ファイル保存＆WS 同期観測、`https?://` ゼロ照合 | `E1, E2, E3` | `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7` | `implemented` | `docs/plan_20261208_kanban_workbench_renewal/55_wp7_verification_report.md:"2.3 アーキテクチャ純度・実装構造の独立照合"`, `55_wp7_verification_report.md:"3.1 必須 6 項目チェックリスト実測結果"`, `packages/agent_workbench/web/js/02_markdown_renderer.js:"function renderSafeMarkdown"` | `pass`（`fm-dev-acceptance` `conversation://136b1136-9133-4e25-9f2d-4472311f8dca` / `r1` `da974672`+WP-1〜6凍結ツリー / `H-16`） |
| `REQ-08` | プロファイル（ペルソナ）の確認・編集・新規追加（CRUD・アイコン設定・`profile.yaml` ＆ `{SOUL,AGENTS,MEMORY,WORKSPACE}.md` 編集・自動 `context_reload` 無再起動反映と VFS 自己改ざん防止両立） | `D-1405, D-1414, D-1416, D-1417, D-1421, D-1422` | 今回実装 | `persona_create`/`persona_update` によるプロファイル作成・編集・アイコン保存・自動 `context_reload`・バリデーション拒否・Bot 直接書込 `EACCES` 維持テストおよび実サーバー即時チャット反映観測 | `E1, E2` | `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7` | `implemented` | `docs/plan_20261208_kanban_workbench_renewal/55_wp7_verification_report.md:"2.2 全 7 パッケージ自動テスト"`, `55_wp7_verification_report.md:"3.1 必須 6 項目チェックリスト実測結果"`, `packages/agent_runtime/lib/src/bootstrap/session_context_compiler.dart:"'/workspace/profiles'"` | `pass`（`fm-dev-acceptance` `conversation://136b1136-9133-4e25-9f2d-4472311f8dca` / `r1` `da974672`+WP-1〜6凍結ツリー / `H-16`） |
| `REQ-09` | 自己改善スキルの確認・内省パイプラインリアルタイム進行状況モニター（未蒸留バッファ・タイマー・稼働中ジョブ・`noopReason`・手動 `Reflect Now` デバッグ用）と「ログ / プロセス」タブ独立分離 | `D-1410, D-1415, D-1416, D-1417, D-1423, D-1424` | 今回実装 | `_fm_agent_os/growth_status` での未蒸留バッファ/タイマー/`running` ジョブ/`noopReason`/`conflict_pending` 取得・手動 `Reflect Now`・昇格/Revert・プロセス/ログ分離テストおよび実サーバー観測 | `E1, E2` | `WP-2, WP-4, WP-5, WP-6, WP-7` | `implemented` | `docs/plan_20261208_kanban_workbench_renewal/55_wp7_verification_report.md:"2.2 全 7 パッケージ自動テスト"`, `55_wp7_verification_report.md:"3.1 必須 6 項目チェックリスト実測結果"`, `packages/agent_workbench/lib/src/kanban_server.dart:"/api/growth/status"` | `pass`（`fm-dev-acceptance` `conversation://136b1136-9133-4e25-9f2d-4472311f8dca` / `r1` `da974672`+WP-1〜6凍結ツリー / `H-16`） |
| `REQ-10` | 7 パッケージ Pure-Wire 純度（`E3-1`〜`E3-5`）・外部依存追加ゼロ・全 `/api/*` CSRF/CSP/秘密マスク・職務分掌・二階層 `CardBudget`・既存 API 後方互換・単体 AOT 3 `.exe` ＆ `dart run` 両対応維持 | `D-1401, D-1402, D-1404, D-1405, D-1409, D-1411, D-1412, D-1413, D-1414, D-1416, D-1417, D-1418, D-1421, D-1424` | 今回実装 | `embed_web_assets.dart --check`、全 7 パッケージ `dart analyze`（0 issues）・`dart test`・`stage3_architecture_and_purity_test`、AOT 3 `.exe` 再ビルド、および `dart run` ＆ SDK 除外クリーン `PATH` 単体 `.exe` 実起動・再起動復元観測 | `E1, E2, E3` | `WP-1, WP-2, WP-3, WP-4, WP-5, WP-6, WP-7` | `implemented` | `docs/plan_20261208_kanban_workbench_renewal/55_wp7_verification_report.md:"1.2 AOT 3"`, `55_wp7_verification_report.md:"2.1 全 7 パッケージ静的解析"`, `55_wp7_verification_report.md:"3.1 必須 6 項目チェックリスト実測結果"` | `pass`（`fm-dev-acceptance` `conversation://136b1136-9133-4e25-9f2d-4472311f8dca` / `r1` `da974672`+WP-1〜6凍結ツリー+AOT3`.exe` / `H-16`） |

## 履歴

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-01 / PT-01 利用者要求・事前合意 U-01〜U-05・現行 7 パッケージ実装照合に基づく要求定義作成と A/B 分類確認（10_claim.md, 20_app_requirement.md, 30_requirement.md / REQ-01〜REQ-10）
担当 / 実行参照 / 対象版: fm-dev-requirement / conversation://3be618a0-88a0-4df4-88ae-475e7ffa62a2 / Git HEAD f9729a4fbbd6dd7965da2b2c1c380797009baaf3
結果 / 証跡への参照: 完了（REQ-01〜REQ-10 全 10 件一意・今回実装、やりたいこと 11 項目＋UI要求 9 項目＋U-01〜U-05 の 100% トレーサビリティ、技術境界 A-01〜A-06 整理、未決 B = 0 件を leader にて実ファイル全文照合済み） / docs/plan_20261208_kanban_workbench_renewal/10_claim.md, docs/plan_20261208_kanban_workbench_renewal/20_app_requirement.md, docs/plan_20261208_kanban_workbench_renewal/30_requirement.md:"## 2. `今回実装` 要求一覧と受け入れ条件（`REQ-01` 〜 `REQ-10`）"
未了・次の引き渡し: なし / PT-02（fm-dev-architect）へ引き渡し
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-02 / PT-02 全体アーキテクチャおよび 3 層分割詳細仕様書の策定（40_specification.md, 42_spec_domain_drivers_and_runtime.md, 42_spec_acp_and_workbench_server.md, 42_spec_web_ui_and_markdown.md / D-1401〜D-1424）
担当 / 実行参照 / 対象版: fm-dev-architect / conversation://690462aa-818c-4bd2-8e04-f71c8c052c58 / Git HEAD f9729a4fbbd6dd7965da2b2c1c380797009baaf3
結果 / 証跡への参照: 完了（D-1401〜D-1424 全 24 項目の定義一意性［重複 0・欠番 0］、REQ-01〜REQ-10 ＆ U-01〜U-05 ＆ A-01〜A-06 全件カバー、createElement+textContent 内蔵セーフ Markdown・GroupChatOrchestrator・TaskDecompositionService・SharedBoardStore・PersonaManagementService・可変 cwd/botHome・inspectGrowthStatus 設計を leader にて実ファイル照合確認済み） / docs/plan_20261208_kanban_workbench_renewal/40_specification.md:"## 2. 安定設計 ID マップ（`[D-1401]` 〜 `[D-1424]`）"
未了・次の引き渡し: なし / PT-03（fm-dev-taskplanner）へ引き渡し
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-03 / PT-03 ワークパッケージ分解・依存 DAG・排他ファイル所有権策定（41_work_packages.md / WP-1〜WP-7）
担当 / 実行参照 / 対象版: fm-dev-taskplanner / conversation://6a4839c7-9918-407c-b3a0-5d6e1dd21f29 / Git HEAD f9729a4fbbd6dd7965da2b2c1c380797009baaf3
結果 / 証跡への参照: 完了（REQ-01〜REQ-10 全 10 件・[D-1401]〜[D-1424] 全 24 件を WP-1〜WP-7 へ漏れなく割当、1 本番ファイル = 1 オーナー WP 排他所有権、WP-4∥WP-5 並列可能境界、WP-7 先行 AOT 3 .exe 強制再ビルド＆2形態 E2 実機観測手順を leader にて実ファイル照合確認済み） / docs/plan_20261208_kanban_workbench_renewal/41_work_packages.md:"## 2. 要求（`REQ-01` 〜 `REQ-10`）× 設計 ID（`[D-1401]` 〜 `[D-1424]`）× WP 完全対応マトリクス"
未了・次の引き渡し: なし / PT-04（fm-dev-reviewer）へ引き渡し
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-04 / PT-04 初回独立計画レビュー（50_review_notes.md / RV-001〜RV-007）
担当 / 実行参照 / 対象版: fm-dev-reviewer / conversation://fc5b030f-1bfb-44e5-a8dc-75e091d0d38f / Git HEAD f9729a4fbbd6dd7965da2b2c1c380797009baaf3
結果 / 証跡への参照: 完了（Critical: 0 件、Must-fix: 5 件［RV-001〜RV-005］、Suggest: 2 件［RV-006, RV-007］。通常モードに従い Must-fix 5 件を設計・WP 差分修正対象とし、Suggest 2 件は 50_review_notes.md に記録保持して見送りと判断） / docs/plan_20261208_kanban_workbench_renewal/50_review_notes.md:"### 判定サマリ"
未了・次の引き渡し: PT-05a（fm-dev-architect）・PT-05b（fm-dev-taskplanner）にて RV-001〜RV-005 を解消し、PT-06 で差分再レビューを実施
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-05 / PT-05a 初回レビュー Must-fix RV-001〜RV-005 に対する設計仕様書差分改訂（40_specification.md, 42_spec_domain_drivers_and_runtime.md, 42_spec_acp_and_workbench_server.md）
担当 / 実行参照 / 対象版: fm-dev-architect / conversation://690462aa-818c-4bd2-8e04-f71c8c052c58 / Git HEAD f9729a4fbbd6dd7965da2b2c1c380797009baaf3
結果 / 証跡への参照: 完了（グループチャット CSpace CapRight.vcsTx 保持＋3重除外フィルタ［RV-001］、会話履歴引き継ぎ＆旧 VfsCleanPage パージ付きクリーン再ブートストラップ＋AcpEventMapper 再バインド［RV-002］、BoardEventBusRunner.isCardActive 公開＋WorkspaceTaskLedger.onCardStateChanged 一元通知フック［RV-003］、Mode A chat:direct:mode_a 自動永続化＋chat:direct:* 先頭 @mention 乗っ取り抑止［RV-004］、agent_runtime 単一層 suppressLeadingPassStream ゲート確定［RV-005/RV-007］、D-1401〜D-1424 定義 24 件一意を leader にて実ファイル照合確認済み） / docs/plan_20261208_kanban_workbench_renewal/42_spec_domain_drivers_and_runtime.md:"D-1407:", docs/plan_20261208_kanban_workbench_renewal/42_spec_acp_and_workbench_server.md:"D-1415:"
未了・次の引き渡し: PT-05b（fm-dev-taskplanner）へ引き渡し済み
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-06 / PT-05b 初回レビュー Must-fix RV-001〜RV-005 および PT-05a 改訂に伴う作業計画書差分改訂（41_work_packages.md / WP-1〜WP-5）
担当 / 実行参照 / 対象版: fm-dev-taskplanner / conversation://6a4839c7-9918-407c-b3a0-5d6e1dd21f29 / Git HEAD f9729a4fbbd6dd7965da2b2c1c380797009baaf3
結果 / 証跡への参照: 完了（board_event_bus_runner.dart を WP-2 単独オーナー、process_syscalls.dart と process_runner.dart を WP-3 単独オーナーとして追加し 1 本番ファイル = 1 オーナー WP 排他所有権を維持したまま WP-1〜WP-5 の全タスク記述を RV-001〜RV-005 と完全同期したことを leader にて実ファイル照合確認済み） / docs/plan_20261208_kanban_workbench_renewal/41_work_packages.md:"### 3.3 バレルファイル・主要共有ファイルの編集担当 WP 一意所有マトリクス"
未了・次の引き渡し: PT-06（fm-dev-reviewer 差分再レビュー）へ引き渡し
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-07 / PT-06 改訂差分に対する独立差分再レビュー（50_review_notes.md §6 / RV-001〜RV-007）
担当 / 実行参照 / 対象版: fm-dev-reviewer / conversation://fc5b030f-1bfb-44e5-a8dc-75e091d0d38f / Git HEAD f9729a4fbbd6dd7965da2b2c1c380797009baaf3
結果 / 証跡への参照: 完了（RV-001〜RV-005 全 5 件の Must-fix および RV-007 が現行コード境界と矛盾なく完全解消されていること、新規 Critical / Must-fix = 0 件、残存阻害 0 件を独立確認し ready 承認。RV-006 は通常モードに従い Suggest として記録保持） / docs/plan_20261208_kanban_workbench_renewal/50_review_notes.md:"## 6. 差分再レビュー記録（`PT-06`）"
未了・次の引き渡し: なし / PT-07（leader 最終化・ready 返却）へ引き渡し
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-08 / PT-07 計画最終化・環境宣言＆レビュー案内作成・ready 確定（60_review_packet.md, env_manifest.md, 90_status.md, docs/plan_index.md / 計画版 r1）
担当 / 実行参照 / 対象版: Lv.2 plan leader / conversation://adaeb64a-e1a2-4221-b246-cbc4a6f07ea8 / Git HEAD f9729a4fbbd6dd7965da2b2c1c380797009baaf3
結果 / 証跡への参照: 完了（60_review_packet.md および env_manifest.md を作成し全 11 固定文書の SHA-256 を記録、packages/** 未変更［git status クリーン］を確認し初回計画版 r1 を ready として確定） / docs/plan_20261208_kanban_workbench_renewal/60_review_packet.md, docs/plan_20261208_kanban_workbench_renewal/env_manifest.md
未了・次の引き渡し: なし（計画工程完了） / 利用者へ ready 返却（次工程: fm-dev-implement にて WP-1 から実装開始可能）
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-09 / WP-1 agent_domain & agent_drivers 基盤拡張（[D-1401],[D-1404],[D-1405],[D-1406],[D-1409] / REQ-01..08, REQ-10）
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://d8dc86ef-66b2-471c-8de7-ebf9852dfb9a / Git HEAD da974672b6170a4d0a960779866890e8176157a8 + WP-1 差分
結果 / 証跡への参照: 完了（排他編集範囲 16 ファイル［新規 8・変更 8］を git status で照合確認。mise exec -- dart analyze 0 issues、agent_domain/agent_drivers test +304 pass、stage3_architecture_and_purity_test +8 pass） / packages/agent_domain/test/renewal_domain_models_test.dart, packages/agent_drivers/test/renewal_stores_and_browser_test.dart
未了・次の引き渡し: なし / WP-2（fm-dev-develop）へ引き渡し
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-10 / WP-2 agent_runtime 台帳・共有ボード・完了通知・内省進行公開（[D-1402]..[D-1406],[D-1408]..[D-1410] / REQ-01..10）
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://662d20be-e7b9-4d42-8d1e-8cbe73e01fe1 / Git HEAD da974672b6170a4d0a960779866890e8176157a8 + WP-1, WP-2 差分
結果 / 証跡への参照: 完了（排他編集範囲 10 ファイル［新規 4・変更 6］を git status で照合確認。mise exec -- dart analyze 0 issues、agent_runtime test 新規9件含む154/155一括pass＋負荷時Flake Event 1-2-3 単独pass、stage3_architecture_and_purity_test +8 pass） / packages/agent_runtime/test/kanban_ledger_shared_board_and_growth_status_test.dart
未了・次の引き渡し: なし / WP-3（fm-dev-develop）へ引き渡し（agent_runtime.dart 一括 export、process_syscalls.dart 登録および SessionContextCompiler の includeExtendedBoardTools: true 配線を引き継ぎ）
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-11 / WP-3 agent_runtime コンテキスト統合・再バインド・分解・グループ議論（[D-1403]..[D-1405],[D-1407]..[D-1409] / REQ-01..08, REQ-10）
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://c2a2b744-efc2-4229-898d-9ea8eb866b5c / Git HEAD da974672b6170a4d0a960779866890e8176157a8 + WP-1〜WP-3 差分
結果 / 証跡への参照: 完了（排他編集範囲 12 ファイル［新規 4・変更 8］を git status で照合確認。mise exec -- dart analyze エラー/警告 0 件、agent_runtime test +164 pass、stage3_architecture_and_purity_test +8 pass） / packages/agent_runtime/test/group_chat_decomposition_and_rebind_test.dart
未了・次の引き渡し: WP-2 テストファイルの unnecessary_import 2 行整理を WP-2 担当へ依頼 / 共有作業ツリー上で WP-4（packages/agent_acp/**）と WP-5（packages/agent_workbench/lib/**）を並列開始
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-12 / WP-5 agent_workbench Pure-Wire ブリッジ＆REST API 拡張（[D-1416],[D-1417] / REQ-01..10）および WP-2 テスト不要 import 整理
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://e6d5f536-6806-4f68-bbe8-d4c33f18fdaa（WP-2 整理: conversation://662d20be-e7b9-4d42-8d1e-8cbe73e01fe1） / Git HEAD da974672b6170a4d0a960779866890e8176157a8 + WP-1〜WP-3, WP-5 差分
結果 / 証跡への参照: 完了（WP-5 排他編集範囲 4 ファイル［新規 2・変更 2］を照合確認。dart analyze packages/agent_workbench 0 issues、agent_workbench/test +42 pass、stage3_architecture_and_purity_test +8 pass。WP-2 テスト不要 import 2 行除去済み・dart analyze packages/agent_runtime 0 issues） / packages/agent_workbench/test/kanban_renewal_server_api_test.dart
未了・次の引き渡し: WP-4 完了待ち / WP-4 完了・統合確認後に WP-6 を開始
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-13 / WP-4 agent_acp RPC・通知・AcpEventMapper 配線（[D-1403],[D-1404],[D-1411]..[D-1415] / REQ-01..10）および WP-4 ∥ WP-5 統合照合
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://26181877-4add-4413-9e11-6f7c10d15a2c / Git HEAD da974672b6170a4d0a960779866890e8176157a8 + WP-1〜WP-5 差分
結果 / 証跡への参照: 完了（WP-4 排他編集範囲 10 ファイル［新規 4・変更 6］を照合確認。agent_acp/test +80 pass。WP-4・WP-5 統合後の全 7 パッケージ mise exec -- dart analyze → No issues found! を leader で確認済み） / packages/agent_acp/test/acp_renewal_rpc_test.dart
未了・次の引き渡し: なし / WP-6（fm-dev-develop）へ引き渡し
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-14 / WP-6 agent_workbench 3ペイン統合 Web UI・内蔵セーフ Markdown・アセット再生成＆UI テスト（[D-1418]..[D-1424] / REQ-01..10）
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://76634efc-89ca-4483-a2ab-1a5a7fa360a9 / Git HEAD da974672b6170a4d0a960779866890e8176157a8 + WP-1〜WP-6 差分
結果 / 証跡への参照: 完了（web/ 10 ファイル構成・embed_web_assets.dart --check OK［377,838 bytes LF］、mise exec -- dart analyze 0 issues、mise run test 全 7 パッケージ +752 pass［0 fail / 0 skip］を確認。git status で全 WP-1〜WP-6 変更が排他範囲内であることを照合済み） / packages/agent_workbench/test/kanban_workbench_ui_test.dart
未了・次の引き渡し: なし / WP-7（fm-dev-tester）へ引き渡し（先行 AOT 3 .exe 再ビルド・全7pkg独立検証・2形態 E2 実機観測）
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-15 / WP-7 最終独立統合検証・AOT 3 .exe 先行再ビルド・2形態 E2 実機観測＆別 PID 再起動復元検証（REQ-01..10 / [D-1401]..[D-1424]）
担当 / 実行参照 / 対象版: fm-dev-tester / conversation://97054a20-a202-404f-afa9-689109e38972 / Git HEAD da974672b6170a4d0a960779866890e8176157a8 + WP-1〜WP-6 凍結ツリー
結果 / 証跡への参照: 完了（embed_web_assets.dart --check exit 0、AOT 3 .exe 再ビルド＆SHA-256 照合済み、dart analyze 0 issues、全 7 パッケージ 752 pass / 0 fail / 0 skip［stage3_purity 8/8 PASS］、E3 構造純度照合、形態 A dart run ＆形態 B Dart/mise 除外クリーン PATH 単体 build\acp_kanban_app.exe 双方で必須 6 項目＆別 PID 再起動復元全 PASS。Critical 0 / Must-fix 0 / Suggest 1） / docs/plan_20261208_kanban_workbench_renewal/55_wp7_verification_report.md:"3.1 必須 6 項目チェックリスト実測結果"
未了・次の引き渡し: なし / 独立受入判定（fm-dev-acceptance）へ引き渡し（state: accepting）
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-16 / 独立受入判定（REQ-01..REQ-10 全 10 件 / 採用計画版 r1）
担当 / 実行参照 / 対象版: fm-dev-acceptance / conversation://136b1136-9133-4e25-9f2d-4472311f8dca / Git HEAD da974672b6170a4d0a960779866890e8176157a8 + WP-1〜WP-6 凍結ツリー + WP-7 再ビルド AOT 3 .exe
結果 / 証跡への参照: 完了（REQ-01〜REQ-10 全 10 件 pass。read-only 独立照合で r1 固定文書 11 本 SHA-256、AOT 3 .exe SHA-256、embed_web_assets --check exit 0、dart analyze 0 issues、全 7 パッケージ 752 pass / 0 fail / 0 skip、E3 実コード照合、WP-7 2 形態 E2 実観測の妥当性を確認。Critical 0 / Must-fix 0 / Suggest 2［通常モードのため修正ループ外］） / docs/plan_20261208_kanban_workbench_renewal/55_wp7_verification_report.md:"3.1 必須 6 項目チェックリスト実測結果"
未了・次の引き渡し: なし / 完了処理（fm-dev-release）へ引き渡し
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-17 / 完了処理・as-built 現行文書反映＆引き渡し整理（README.md, README.en.md, docs/ref_app.md, docs/ref_kernel.md, docs/architect.md, docs/feature.md, docs/reference.md, 50_review_notes.md §7）
担当 / 実行参照 / 対象版: fm-dev-release / conversation://68aacfe8-1c96-4b52-bfc2-5909fc2ea0bc / Git HEAD da974672b6170a4d0a960779866890e8176157a8 + WP-1〜WP-6 凍結ツリー + WP-7 再ビルド AOT 3 .exe
結果 / 証跡への参照: 完了（as-built 現行文書 7 本および 50_review_notes.md §7［残存 Suggest 2 件クローズ］を更新、相対リンク検証 BROKEN_LINKS=0、packages/**・build/*.exe 無改変を確認。AOT 3 .exe SHA-256 照合済み、未承認の commit/push/配布は未実施） / docs/plan_20261208_kanban_workbench_renewal/50_review_notes.md:"## 7. 実装検証（`WP-7`）・独立受入判定（`H-16`）の残存 `Suggest` 記録クローズ"
未了・次の引き渡し: なし（全工程完了、90_status.md を state: done・工程結果 complete へ更新、docs/plan_index.md を done / 2026-12-08 へ同期）
```
