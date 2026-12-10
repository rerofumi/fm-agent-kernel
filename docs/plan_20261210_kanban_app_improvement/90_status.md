tier: Full
state: done
worklog: disabled

# 進捗管理正本（90_status.md）— `plan_20261210_kanban_app_improvement`

## 基本情報

- **プランディレクトリ**: `docs/plan_20261210_kanban_app_improvement/`
- **区分**: `Full`（`00_memo.md` の 6 課題［GUI 自動承認スイッチ、モデル解決優先順刷新と選択モデル可視化・不具合修正、チャット／カンバン別のエージェントループ上限 UI 設定、グループチャット等での無言ツール／サブプロセス実行中アイコン可視化、ループ上限到達時の停止状態とワンアクション「続けて」再開、カンバンタスク Review 後停滞・レビュー結果欠落不具合の根本解消］を実現するため、`agent_domain` / `agent_drivers` / `agent_runtime` / `agent_acp` / `agent_workbench` の複数パッケージ横断でモデル優先順・セッション／ボード実行設定・ACP `_fm_agent_os/*` RPC・ローカル HTTP/WS API・Web UI を変更・拡張する広い影響の計画）
- **元要望メモ**: `docs/plan_20261210_kanban_app_improvement/00_memo.md`
- **環境宣言**: `docs/plan_20261210_kanban_app_improvement/env_manifest.md`
- **指摘対応モード**: 通常（既定：`Critical` / `Must-fix` のみ修正対象、`Suggest` は `50_review_notes.md` に記録して見送り可 ※本計画では初回 `Suggest` 2 件 `RV-008`,`RV-009` も反映済み、非ブロッカー実装補足 `RV-010` のみ `50_review_notes.md` に記録保持）
- **反復上限（元のゴールに対して初回計画時に固定・累積）**:
  - 同一 REQ への差し戻し・確認再実行: REQ ごと累積 3 回
  - 再計画 `RP`: ゴール全体で累積 2 回（ゴール不変の検証手段差し替えは RP 回数に数えない）

## 現在の進行

| 項目 | 内容 |
| --- | --- |
| 現在の工程 / 担当 | `implement`（完了・返却） / Lv.1 process & Lv.2 implement leader（トップ agent `conversation://b54ae49a-40f1-4e27-87dd-6000dbcb8d80`） |
| 担当 leader の実行参照 | `conversation://b54ae49a-40f1-4e27-87dd-6000dbcb8d80` |
| 呼び出し元 / 返却先 | 利用者（`fm-dev-process` 経由 `fm-dev-implement` 実行） / 利用者 |
| 工程の結果 | **`complete`**（`WP-1`〜`WP-5` 実装・結合・AOT 3 `.exe` 再ビルド・全 7 pkg 119 ファイル 786/786 pass・形態 A/B 実機観測完了、独立 `fm-dev-acceptance` にて `REQ-01`〜`REQ-08` 全 8 件 **`pass`**、`fm-dev-release` による現行文書 6 本反映・清掃確認完了） |
| 基準ソース版 | Git HEAD `0fd86710adcff3882b6bd03631b38d42cdc4d866`（＋`WP-1`〜`WP-5` 統合差分・単体 AOT 3 `.exe` 最新版・現行文書 6 本更新済み、詳細は `env_manifest.md`） |
| 採用計画 | 初回計画版 `r1`（復元・同一性照合参照: `docs/plan_20261210_kanban_app_improvement/env_manifest.md` および `50_review_notes.md` §8） |
| 利用可能な計画版 | 初回計画版 `r1`（採用・完了済み） |
| 改訂案 | なし |
| 再計画要求 | なし |
| 現在の作業 / 次の作業 | 全工程完了・未了作業なし・稼働中子 agent 0 件 / 引き渡し済み（`git commit` / `git push` は明示依頼外のため未実施、必要に応じて利用者判断で実施） |
| 保留理由 / 再開条件 | なし |
| 反復累積カウント | REQ 差し戻し・確認再実行: 全 REQ 0/3 / ゴール全体 RP: 0/2 |

## 計画成果物マップ（Full 区分）

| 文書 | 担当役 | 保存先 | 状態 |
| --- | --- | --- | --- |
| 元要望タスクリスト | 利用者 | `docs/plan_20261210_kanban_app_improvement/00_memo.md` | 受領済み |
| 要望・背景・仮説 | `fm-dev-requirement` | `docs/plan_20261210_kanban_app_improvement/10_claim.md` | 完成・照合済み（`PT-01`） |
| 利用場面・範囲・対象外 | `fm-dev-requirement` | `docs/plan_20261210_kanban_app_improvement/20_app_requirement.md` | 完成・照合済み（`PT-01`） |
| 要求・受入条件・確認方法 | `fm-dev-requirement` | `docs/plan_20261210_kanban_app_improvement/30_requirement.md` | 完成・照合済み（`PT-01`） |
| 全体設計・分割設計書 | `fm-dev-architect` | `docs/plan_20261210_kanban_app_improvement/{40_specification.md,42_spec_model_and_runtime_limits.md,42_spec_board_review_and_resume.md,42_spec_acp_workbench_and_ui.md}` | 完成・改訂照合済み（`PT-02`, `PT-05`） |
| ワークパッケージ・依存・手順 | `fm-dev-taskplanner` | `docs/plan_20261210_kanban_app_improvement/41_work_packages.md` | 完成・改訂照合済み（`PT-03`, `PT-06`） |
| レビュー所見・対応履歴 | `fm-dev-reviewer` / leader | `docs/plan_20261210_kanban_app_improvement/50_review_notes.md` | 完成・`ready` 確認済み（`PT-04`, `PT-07`） |
| 利用者向けレビュー案内 | Lv.2 plan leader | `docs/plan_20261210_kanban_app_improvement/60_review_packet.md` | 完成・保存済み |
| 環境宣言 | Lv.2 plan leader | `docs/plan_20261210_kanban_app_improvement/env_manifest.md` | 完成・保存済み |
| 進捗管理正本 | Lv.2 plan leader | `docs/plan_20261210_kanban_app_improvement/90_status.md` | 完成・`ready` 返却同期済み |

## 依頼中・予定作業

| 作業ID | 作業 / 対象REQ・WP | 担当役 / 子agent実行参照 | 開始条件 | 状況 | 成果・次の条件 |
| --- | --- | --- | --- | --- | --- |
| （未了作業なし） | 全工程完了（`IMP-01`〜`IMP-07` すべて完了回収済み。詳細は下記「履歴」節 `H-08`〜`H-14` を参照） | — | — | 完了 | 引き渡し済み（`state: done`） |

## REQ の実装・受け入れ

| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `REQ-01` | GUI 自動承認スイッチ（設定・解除の動的切替、`allow_once` による保留中承認の即時解消と OFF 解除効力保証） | `D-1514`, `D-1515`, `D-1516` | 今回実装 | 自動承認 ON/OFF 往復単体・API テスト、実機 HTTP/WS 切替観測、Ring 0 非バイパス構造確認（詳細は `30_requirement.md` §2 REQ-01） | `E1`, `E2`, `E3` | `WP-4, WP-5` | `implemented` | E1: `packages/agent_workbench/test/kanban_improvement_bridge_and_server_test.dart`, `kanban_improvement_daemon_e2e_test.dart`; E2: 形態 A/正規形態 B (b) & 独立 AOT 観測 (`allow_once/True`→`interactive/False`); E3: `kanban_acp_bridge.dart:"setPermissionPolicy"` & `kanban_improvement_ui_test.dart` | `pass`（`fm-dev-acceptance` `conversation://6f625a30-64d3-48e6-88d4-f5e6f02b8483` / `r1`＋統合版＋AOT `6ABE7578...`） |
| `REQ-02` | 4 利用文脈（1on1 / Group / カンバン実行者 / レビュアー）のモデル解決優先順刷新と `ws-card-*` 親 `.env` / `models.json` 解決・誤 `gemma4:12b` 解消 | `D-1501`, `D-1502`, `D-1503`, `D-1504`, `D-1513`, `D-1514`, `D-1515` | 今回実装 | `ModelResolver` 全階層単体テスト、4 文脈統合テスト、実機カンバンモデル解決観測（詳細は `30_requirement.md` §2 REQ-02） | `E1`, `E2` | `WP-1, WP-2, WP-3, WP-4, WP-5` | `implemented` | E1: `ws_parent_repo_config_resolution_test.dart`, `model_resolver_six_stage_and_inspect_test.dart`, `actor_session_and_resume_test.dart`, `acp_profiles_skills_and_actor_server_test.dart`, `board_step_limit_resume_and_auto_review_test.dart`, `kanban_improvement_daemon_e2e_test.dart`; E2: 形態 A/正規形態 B (c)(f) | `pass`（`fm-dev-acceptance` `conversation://6f625a30-64d3-48e6-88d4-f5e6f02b8483` / `r1`＋統合版＋AOT `13C39E75...`） |
| `REQ-03` | 選択モデル・実効モデル・解決理由（優先階層）の GUI 明示（アクティブ `cwd` 連動診断、1on1 自動リセット導線、カンバン実行者／レビュアー予定モデル明示） | `D-1501`, `D-1502`, `D-1504`, `D-1513`, `D-1514`, `D-1515`, `D-1516`, `D-1518` | 今回実装 | アクティブ `cwd` 連動 `persona_list` / `/api/state` テスト、1on1 モデル設定・リセットテスト、UI アセット構造テスト、実機 API 往復観測（詳細は `30_requirement.md` §2 REQ-03） | `E1`, `E2` | `WP-1, WP-3, WP-4, WP-5` | `implemented` | E1: `persona_inspection_and_split_step_limits_test.dart`, `acp_kanban_improvement_rpc_test.dart`, `kanban_improvement_ui_test.dart`, `kanban_improvement_daemon_e2e_test.dart`; E2: 形態 A/正規形態 B (c) | `pass`（`fm-dev-acceptance` `conversation://6f625a30-64d3-48e6-88d4-f5e6f02b8483` / `r1`＋統合版＋AOT `6ABE7578...`） |
| `REQ-04` | エージェントループ上限のチャット（既定 `64`）／カンバン（既定 `200`）分離 UI 設定・無再起動反映と `maxSyscallCountPerTurn` 自動連動 | `D-1505`, `D-1513`, `D-1515`, `D-1516` | 今回実装 | チャット／カンバン別動的更新・64 超ステップ完走・不正値 `EINVAL` 自動テスト、実機設定変更観測（詳細は `30_requirement.md` §2 REQ-04） | `E1`, `E2` | `WP-1, WP-2, WP-3, WP-4, WP-5` | `implemented` | E1: `persona_inspection_and_split_step_limits_test.dart`, `acp_kanban_improvement_rpc_test.dart`, `kanban_improvement_daemon_e2e_test.dart`; E2: 形態 A/正規形態 B (d) & 独立 AOT 観測 (`64/200`→`48/250`) | `pass`（`fm-dev-acceptance` `conversation://6f625a30-64d3-48e6-88d4-f5e6f02b8483` / `r1`＋統合版＋AOT `6ABE7578...`） |
| `REQ-05` | 無言ツールコール・サブプロセス実行中の作業アイコンとグループチャット現在ターン可視化（`GroupChatEvent` 整合・ACP ルートキー純度維持） | `D-1513`, `D-1517` | 今回実装 | 無言ツールコール＆サブプロセスシナリオテスト、終了／キャンセル時クリア検証、`session/update` ルートキー検査、実機 WS 観測（詳細は `30_requirement.md` §2 REQ-05） | `E1`, `E2` | `WP-3, WP-4, WP-5` | `implemented` | E1: `acp_kanban_improvement_rpc_test.dart`, `acp_server_test.dart`, `kanban_improvement_ui_test.dart`, `kanban_improvement_daemon_e2e_test.dart`; E2: 形態 A/正規形態 B (e) | `pass`（`fm-dev-acceptance` `conversation://6f625a30-64d3-48e6-88d4-f5e6f02b8483` / `r1`＋統合版＋AOT `6ABE7578...`） |
| `REQ-06` | カンバンタスクのループ上限到達時における非破壊一時停止（`needs_input`: `STEP_LIMIT_REACHED`、`failed` 遷移防止）と 3 箇所ワンアクション「続けて」再開 | `D-1506`, `D-1507`, `D-1508`, `D-1513`, `D-1515`, `D-1518` | 今回実装 | Mode B/C・Mode A・再起動またぎ・レビュー中のステップ上限一時停止＆ワンアクション継続完走テスト、実機再開 API 観測（詳細は `30_requirement.md` §2 REQ-06） | `E1`, `E2` | `WP-2, WP-3, WP-4, WP-5` | `implemented` | E1: `board_card_and_state_machine_test.dart`, `board_card_store_test.dart`, `board_step_limit_resume_and_auto_review_test.dart`, `acp_kanban_improvement_rpc_test.dart`, `kanban_improvement_daemon_e2e_test.dart`; E2: 形態 A/正規形態 B (f) | `pass`（`fm-dev-acceptance` `conversation://6f625a30-64d3-48e6-88d4-f5e6f02b8483` / `r1`＋統合版＋AOT `13C39E75...`） |
| `REQ-07` | カンバン自動レビュー完了後の確実な状態遷移・1 回リマインド＆未遷移フォールバックと `discussionLog`／チャット通知／手動再レビュー可視化 | `D-1506`, `D-1508`, `D-1509`, `D-1510`, `D-1511`, `D-1512`, `D-1513`, `D-1515`, `D-1518` | 今回実装 | 正常承認・差し戻し再実装・未遷移リマインド＆フォールバック保存・手動再レビュー・UI `discussionLog` 描画＆XSS テスト、実機レビュー観測（詳細は `30_requirement.md` §2 REQ-07） | `E1`, `E2` | `WP-2, WP-3, WP-4, WP-5` | `implemented` | E1: `board_step_limit_resume_and_auto_review_test.dart`, `acp_kanban_improvement_rpc_test.dart`, `kanban_improvement_ui_test.dart`, `kanban_improvement_daemon_e2e_test.dart`; E2: 形態 A/正規形態 B (f)(g); E3: `board_card.dart:"card.hasImplementer"` & `board_event_bus_runner.dart:"ReviewSessionSourceWriteGuardHook"` | `pass`（`fm-dev-acceptance` `conversation://6f625a30-64d3-48e6-88d4-f5e6f02b8483` / `r1`＋統合版＋AOT `13C39E75...`） |
| `REQ-08` | 7 パッケージ Pure-Wire 純度（`E3-1`〜`E3-5`）・セキュリティ境界（CSRF/CSP/秘密マスク）・後方互換・単体 AOT 3 `.exe` ＆ `dart run` 両対応維持 | `D-1506`, `D-1509`, `D-1513`, `D-1514`, `D-1515`, `D-1517`, `D-1518`, `D-1519` | 今回実装 | `embed_web_assets --check`、全 7 パッケージ `dart analyze` / `dart test`、全 3 AOT `.exe` 再ビルド、形態 A/B 実機起動・シャットダウン観測（詳細は `30_requirement.md` §2 REQ-08） | `E1`, `E2`, `E3` | `WP-1, WP-2, WP-3, WP-4, WP-5` | `implemented` | E1: `embed_web_assets --check` OK / `mise run analyze` 0 issues / `mise run build` 3 `.exe` SHA-256 一致 / 全 7 pkg 119 ファイル 786/786 pass / 独立 14 スイート 93/93 pass; E2: 形態 A/正規形態 B & 独立クリーン `PATH` AOT 実機観測 `exitCode==0`; E3: `stage3_architecture_and_purity_test.dart` 8/8 & Pure-Wire/CSRF/XSS 構造確認 | `pass`（`fm-dev-acceptance` `conversation://6f625a30-64d3-48e6-88d4-f5e6f02b8483` / `r1`＋統合版＋AOT 3 `.exe` 一致） |

## 履歴

```text
H-01 / PT-01（要求整理・現行実装事実照合・A/B 判定・REQ-01〜REQ-08 定義 / 10_claim.md, 20_app_requirement.md, 30_requirement.md）:
担当 / 実行参照 / 対象版: fm-dev-requirement / conversation://14be98b2-c277-4f95-8ee2-c8d0137be26b / Git HEAD 0fd86710adcff3882b6bd03631b38d42cdc4d866
結果 / 証跡への参照: 完了。docs/plan_20261210_kanban_app_improvement/{10_claim.md,20_app_requirement.md,30_requirement.md} を保存・照合済み。REQ-01〜REQ-08（全て「今回実装」）を一意確定し、利用者判断待ち（区分 B）= 0 件、設計引き継ぎ技術境界 A-01〜A-05 を特定。
未了・次の引き渡し: PT-02（fm-dev-architect による 40_specification.md / 42_spec_*.md 設計策定）へ引き渡し。

H-02 / PT-02（全体設計・分割詳細仕様・D-1501〜D-1519 策定 / 40_specification.md, 42_spec_model_and_runtime_limits.md, 42_spec_board_review_and_resume.md, 42_spec_acp_workbench_and_ui.md）:
担当 / 実行参照 / 対象版: fm-dev-architect / conversation://03abecea-4556-4ef5-a222-cf7d2d061acf / Git HEAD 0fd86710adcff3882b6bd03631b38d42cdc4d866
結果 / 証跡への参照: 完了。40_specification.md（14.89 KB）および 3 本の 42_spec_*.md を保存・照合済み。全設計 ID D-1501〜D-1519 の一意性・REQ-01〜REQ-08 網羅・Pure-Wire 境界・既存テスト更新箇所（2 ファイル）を確認。
未了・次の引き渡し: PT-03（fm-dev-taskplanner による 41_work_packages.md ワークパッケージ分解）へ引き渡し。

H-03 / PT-03（ワークパッケージ分解・排他ファイル所有権・依存 DAG・確認手順策定 / 41_work_packages.md）:
担当 / 実行参照 / 対象版: fm-dev-taskplanner / conversation://d29fa9cc-fc25-48ff-bae5-d75784ba002c / Git HEAD 0fd86710adcff3882b6bd03631b38d42cdc4d866
結果 / 証跡への参照: 完了。docs/plan_20261210_kanban_app_improvement/41_work_packages.md を保存・照合済み。WP-1〜WP-5（ストリーム A: WP-1 -> WP-2 -> WP-3、並列ストリーム B: WP-4、統合・AOT 再ビルド・実機観測: WP-5）を確定。
未了・次の引き渡し: PT-04（fm-dev-reviewer による独立計画レビューと 50_review_notes.md 作成）へ引き渡し。

H-04 / PT-04（初回独立計画レビュー / 50_review_notes.md）:
担当 / 実行参照 / 対象版: fm-dev-reviewer / conversation://d1c6d8fa-d786-4f74-924c-480377f426a1 / Git HEAD 0fd86710adcff3882b6bd03631b38d42cdc4d866
結果 / 証跡への参照: 完了（初回判定 not_ready: Critical 0 件 / Must-fix 7 件 [RV-001〜RV-007] / Suggest 2 件 [RV-008〜RV-009]）。要件定義（10〜30）と全体境界は妥当と確認。42_spec_*.md と 41_work_packages.md の実コード識別子・所有権・保存順序・状態遷移整合を修正対象として採用。詳細は 50_review_notes.md §1〜§7 を参照。
未了・次の引き渡し: PT-05（fm-dev-architect 局所改訂）→ PT-06（fm-dev-taskplanner 局所改訂）→ PT-07（fm-dev-reviewer 差分再確認）へ引き渡し。

H-05 / PT-05（RV-001〜RV-008 に対する詳細設計書 3 本の局所改訂 / 42_spec_model_and_runtime_limits.md, 42_spec_board_review_and_resume.md, 42_spec_acp_workbench_and_ui.md）:
担当 / 実行参照 / 対象版: fm-dev-architect / conversation://03abecea-4556-4ef5-a222-cf7d2d061acf / Git HEAD 0fd86710adcff3882b6bd03631b38d42cdc4d866
結果 / 証跡への参照: 完了。RV-001〜RV-007 の全 Must-fix および RV-008 を実コード契約に合わせて改訂・照合済み。
未了・次の引き渡し: PT-06（fm-dev-taskplanner による 41_work_packages.md 局所改訂）へ引き渡し。

H-06 / PT-06（RV-001〜RV-007, RV-009 に対するワークパッケージ計画の局所改訂 / 41_work_packages.md）:
担当 / 実行参照 / 対象版: fm-dev-taskplanner / conversation://d29fa9cc-fc25-48ff-bae5-d75784ba002c / Git HEAD 0fd86710adcff3882b6bd03631b38d42cdc4d866
結果 / 証跡への参照: 完了。WP-1 wireValue 整合、WP-3 排他所有への acp_rpc_params.dart 追加、WP-2/WP-4 検証必須ケース・CSRF 網羅方針を反映・照合済み。
未了・次の引き渡し: PT-07（fm-dev-reviewer による差分再確認）へ引き渡し。

H-07 / PT-07（差分再確認 Delta Readiness Check / 50_review_notes.md §8）:
担当 / 実行参照 / 対象版: fm-dev-reviewer / conversation://d1c6d8fa-d786-4f74-924c-480377f426a1 / Git HEAD 0fd86710adcff3882b6bd03631b38d42cdc4d866
結果 / 証跡への参照: 完了（最終判定 ready: 未解消 Critical 0 件 / 未解消 Must-fix 0 件 / 非ブロッカー実装補足 Suggest 1 件 [RV-010]）。RV-001〜RV-009 の全件解消・反映および WP 間排他ファイル衝突 0 件を独立確認済み。詳細は docs/plan_20261210_kanban_app_improvement/50_review_notes.md §8 を参照。
未了・次の引き渡し: Lv.2 plan leader が 60_review_packet.md・env_manifest.md・90_status.md・docs/plan_index.md を整備し、利用者へ ready を返却。

H-08 / IMP-01（WP-1: モデル 7 階層優先順・隔離 WS 親探索・分離上限基盤・既存 2 テスト更新 / REQ-02, REQ-03, REQ-04, REQ-08）:
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://e597bd25-44ec-43ea-9b6f-1c345051aa27 / 採用計画 r1 / Git HEAD 0fd86710... + WP-1 差分（13 ファイル）
結果 / 証跡への参照: 完了（dart analyze 0 issues、packages/agent_drivers/test 269/269 pass、packages/agent_runtime/test 168/168 pass、0 fail / 0 skip）。
未了・次の引き渡し: WP-2 へ引き渡し。

H-09 / IMP-04（WP-4: Pure-Wire Workbench 自動承認・REST/WS API・3 ペイン Web UI・アセット生成 / REQ-01〜REQ-08）:
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://35405aaf-94e8-457b-9f21-8f6a5bc834be / 採用計画 r1 / Git HEAD 0fd86710... + WP-4 差分（14 ファイル、WP-1 と完全並列）
結果 / 証跡への参照: 完了（embed_web_assets --check OK 463,681 bytes LF、dart analyze packages/agent_workbench 0 issues、6 テストスイート 48/48 pass、0 fail / 0 skip）。
未了・次の引き渡し: WP-3 完了後に WP-5 へ合流。

H-10 / IMP-02（WP-2: ループ上限一時停止・継続再開・自動レビュー保護＆履歴保存・4 文脈統合 / REQ-02, REQ-04, REQ-06, REQ-07, REQ-08）:
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://012a45aa-3740-47bc-b25a-b654cc11dc97 / 採用計画 r1 / Git HEAD 0fd86710... + WP-1/WP-2/WP-4 差分（旧 [D-1009] reasoning_effort_runtime_integration_test.dart 1 ケース整合含む）
結果 / 証跡への参照: 完了（dart analyze 0 issues、agent_domain 39/39、agent_drivers 270/270、agent_runtime 176/176 pass、0 fail / 0 skip）。
未了・次の引き渡し: WP-3 へ引き渡し。

H-11 / IMP-03（WP-3: ACP RPC 拡張・分離上限同期・session/update._meta ツール情報 / REQ-02〜REQ-08）:
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://19484f6a-b042-4b38-8071-be7803250f1d / 採用計画 r1 / Git HEAD 0fd86710... + WP-1〜WP-4 差分（acp_server_test.dart 1 行・acp_profiles_skills_and_actor_server_test.dart 期待値整合含む）
結果 / 証跡への参照: 完了（dart analyze packages/agent_acp 0 issues、指定 4 RPC テスト 23/23、E3-1〜E3-5 5/5、acp_profiles_skills_and_actor_server_test.dart 5/5 pass）。
未了・次の引き渡し: WP-4 と統合差分照合後、WP-5 へ引き渡し。

H-12 / IMP-05（WP-5: 実デーモン結合 E2E・全 7 パッケージ回帰・AOT 3 .exe 再ビルド・形態 A/B 実機観測 / REQ-01〜REQ-08）:
担当 / 実行参照 / 対象版: fm-dev-tester / conversation://bdcf6ff7-f519-464f-8f88-2bd5ab06b3e8 / 採用計画 r1 / Git HEAD 0fd86710... + WP-1〜WP-5 統合版 + 最新 AOT 3 .exe（env_manifest.md 記載 SHA-256）
結果 / 証跡への参照: 全 5 ゲート完全 PASS（embed_web_assets --check OK、mise run analyze 0 issues、mise run build 3 .exe 再ビルド成功、全 7 パッケージ 119 ファイル 786 pass / 0 fail / 0 skip、形態 A JIT・形態 B 正規 build/acp_kanban_app.exe クリーン PATH 実機観測 (a)〜(h) 全項目 PASS ＆ exitCode == 0、.planworks/ 完全削除）。
未了・次の引き渡し: 独立 fm-dev-acceptance へ引き渡し。

H-13 / IMP-06（独立受け入れ判定 / REQ-01〜REQ-08）:
担当 / 実行参照 / 対象版: fm-dev-acceptance / conversation://6f625a30-64d3-48e6-88d4-f5e6f02b8483 / 採用計画 r1 / Git HEAD 0fd86710... + WP-1〜WP-5 統合版 + 単体 AOT 3 .exe（SHA-256 独立照合一致）
結果 / 証跡への参照: REQ-01〜REQ-08 全 8 件 pass（Critical 0 / Must-fix 0 / Suggest 0）。env_manifest.md 対象版・119 テストファイル・10 Web アセット・AOT 3 .exe SHA-256 独立照合一致、embed_web_assets --check OK、mise run analyze 0 issues、主要 14 スイート 93/93 pass、E3 構造確認、独立クリーン PATH 単体 AOT 実機観測（CSRF 403・API 往復・exitCode == 0）PASS。
未了・次の引き渡し: fm-dev-release へ引き渡し。

H-14 / IMP-07（完了処理・as-built 現行文書反映・清掃確認・引き渡し）:
担当 / 実行参照 / 対象版: fm-dev-release / conversation://6e084dfe-9649-4fad-b971-0adf48a8187d / 受け入れ済み対象版（製品コード・テスト・build/*.exe 不変確認済み）
結果 / 証跡への参照: 完了。現行文書 4 本（README.md, docs/ref_app.md, docs/ref_kernel.md, docs/reference.md）および cheatsheet 2 本（docs/cheatsheet/acp_protocol.md, docs/cheatsheet/index.md）へ as-built 反映（+39/-29 行）、.planworks/ 不在・build/*.exe SHA-256 不変・リンク実在を確認。git commit / push は依頼範囲外のため未実施。
未了・次の引き渡し: Lv.2 implement / Lv.1 process leader が 90_status.md を done、docs/plan_index.md を同期して利用者へ complete 返却。

H-15 / PATCH-01（BoardCoordinatorRegistry.scopeKey の Mode A / Bot Mode 衝突バグ修正）:
担当 / 実行参照 / 対象版: patch / conversation://42866a07-0d7e-4e03-ab24-9a4bf38dbaac / Git HEAD 538b121e33e7 + PATCH-01 差分
結果 / 証跡への参照: 完了。BoardCoordinatorRegistry.scopeKey（packages/agent_runtime/lib/src/board/board_coordinator.dart）にモード接頭辞（bot: / mode_a:）を付与し、Mode A で Bot Home ディレクトリを開いた後に workspace_switch で Bot Mode へ切り替えた際に Mode A の BoardCoordinator が使い回されてカードレビューが mode_a / local-ollama/gemma4:12b に落ちる不具合を解消。回帰テスト 2 件を追加し、dart analyze 0 issues・関連 3 スイート 22/22 pass・build/agent_os_daemon.exe および build/acp_cli_client.exe 再ビルド完了。
未了・次の引き渡し: なし（完了・引き渡し済み）。

H-16 / PATCH-02（acp_kanban_app の Bot Home 自動検出）:
担当 / 実行参照 / 対象版: patch / conversation://42866a07-0d7e-4e03-ab24-9a4bf38dbaac / Git HEAD 538b121e33e7 + PATCH-01/PATCH-02 差分
結果 / 証跡への参照: 完了。KanbanCliRunner.isBotHomeDirectory / resolveWorkspacePaths（packages/agent_workbench/lib/src/kanban_cli_runner.dart）にて --bot-home 未指定時にカレント（または --cwd）が .jj リポジトリかつ SOUL.md / profile.yaml を持つ場合に Bot Home として自動認識・ログ出力するよう拡張（AGENTS.md 単体では誤爆しない）。単体テスト追加・dart analyze packages/agent_workbench 0 issues・kanban_workbench_server_test.dart 14/14 pass・build/acp_kanban_app.exe 再ビルド完了。
未了・次の引き渡し: なし（完了・引き渡し済み）。
```
