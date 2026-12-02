tier: Full
state: planned
worklog: disabled

# 進捗管理正本（90_status.md）— `plan_20261202_refactoring`

## 基本情報

- **プランディレクトリ**: `docs/plan_20261202_refactoring/`
- **区分**: `Full`（利用者指定：`refactoring_audit.md` の Phase 1 完了後における残り Phase 2, 3, 4 リファクタリング計画。コアロジック統合・God クラス分割、7 パッケージ境界再編 `agent_wire` / `agent_domain` / `agent_workbench`、単一 DAG 台帳化、CLI・Kanban UI・テスト基盤整備を含む広範囲アーキテクチャ変更）
- **環境宣言**: `docs/plan_20261202_refactoring/env_manifest.md`
- **指摘対応モード**: 通常（既定：`Critical` / `Must-fix` のみ修正対象、`Suggest` は `50_review_notes.md` に記録して見送り可）
- **反復上限（元のゴールに対して初回計画時に固定・累積）**:
  - 同一 REQ への差し戻し・確認再実行: REQ ごと累積 3 回
  - 再計画 `RP`: ゴール全体で累積 2 回（ゴール不変の検証手段差し替えは RP 回数に数えない）
- **利用者合意事項（2026-12-02 確定・`30_requirement.md` §4.2 反映済み）**:
  1. **`B-01`（Ring 0 ドメイン分離方針 / `REQ-08`）**: `packages/agent_domain` を新設し、全 8 ドメイン要素（`board_card`, `stacked_task`, `persona_manifest`, `context_assembler`, `stop_reason`, `execution_roots`, `session_key`, `SkillMaturityEvaluator`）を Ring 0 (`agent_kernel`) から完全分離する（計 7 パッケージ構成: `agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`, `agent_acp`, `agent_workbench`）。
  2. **`B-02`（`acp_kanban_app` 起動パス方針 / `REQ-07`）**: `packages/agent_workbench/bin/acp_kanban_app.dart` へ完全移設する（`build/acp_kanban_app.exe` の出力先・CLI オプション互換は維持し、`agent_acp -> agent_workbench` の不要依存・互換シムは作らない）。
  3. **`B-03`（レガシー API・死分岐の整理方針 / `REQ-05`）**: 本番未参照の同期版 `ContextPager.prepareFrameForModel`・単一実装サブインターフェース 3 組・未実装 `case 'sys_proc_control':` 分岐は完全削除・単一インターフェースへ統合し、参照している既存テスト（12 ファイル）を正規 API（`prepareFrameForModelAsync` 等）へ更新する。
  4. **`B-04`（合格必須な検証の上限と対象外 / 全体・`REQ-09`・`REQ-10`）**: 全 7 パッケージ `dart pub get` / `dart analyze` / `dart test` ＋ アーキテクチャ純度テスト `E3-1`〜`E3-5` ＋ Windows AOT 3 `.exe` 再ビルド（`mise run build`）＆クリーン `PATH` 単体起動・NDJSON 純度テスト（`E1 + E3`）までを必須上限とし、実 LLM ライブ通信と実ブラウザ操作（`E2`）は対象外とする。

## 現在の進行

| 項目 | 内容 |
| --- | --- |
| 現在の工程 / 担当 | `plan`（全計画作業完了・返却済み） / Lv.2 plan leader（トップ agent `conversation://88ab48a7-5a9c-4bba-8aba-7eef09408b55`） |
| 担当 leader の実行参照 | `conversation://88ab48a7-5a9c-4bba-8aba-7eef09408b55` |
| 呼び出し元 / 返却先 | 利用者 / 利用者（`fm-dev-plan` 単独実行完了・`implement` 未起動） |
| 工程の結果 | **`ready`**（初回計画版 `r1` 確定。独立レビュー `PT-04` の `Must-fix` 4 件 `RV-001`〜`RV-004` 全件解消・独立差分再レビュー `PT-06` にて残存 `Critical: 0` / `Must-fix: 0` 確認済み） |
| 基準ソース版 | Git HEAD `d7f0417c54f74dde9152847a9992e303132519c9`（Phase 1 完了コミット `a7366d1` 反映済み、製品コード未変更） |
| 採用計画 | 未採用（利用可能な確定計画版: **`r1`**。全計画文書 11 本の SHA-256 は `docs/plan_20261202_refactoring/env_manifest.md`、利用者向け要約は `docs/plan_20261202_refactoring/60_review_packet.md` を参照） |
| 改訂案 | なし |
| 再計画要求 | なし |
| 現在の作業 / 次の作業 | 計画工程の未了作業なし（稼働中・未回収 subagent 0 件） / 次工程: Lv.2 `fm-dev-implement` にて計画版 `r1` を採用し、`WP-1`（`fm-dev-develop`）から段階ゲートに従って `WP-1`〜`WP-13` を実行 |
| 保留理由 / 再開条件 | なし（直ちに `WP-1` から実装開始可能） |
| 反復累積カウント | REQ 差し戻し・確認再実行: `REQ-01`〜`REQ-10` 各 `0/3` / ゴール全体 RP: `0/2` |

## 計画成果物マップ（Full 区分 — 計画版 `r1` 確定）

| 文書 | 担当役 | 保存先 | 状態 |
| --- | --- | --- | --- |
| 要望・背景・仮説 | `fm-dev-requirement` | `docs/plan_20261202_refactoring/10_claim.md` | 確定・SHA-256 記録済み |
| 利用場面・範囲・対象外 | `fm-dev-requirement` | `docs/plan_20261202_refactoring/20_app_requirement.md` | 確定・SHA-256 記録済み（`B-01`〜`B-04` 反映済み） |
| 要求・受入条件・確認方法 | `fm-dev-requirement` | `docs/plan_20261202_refactoring/30_requirement.md` | 確定・SHA-256 記録済み（`REQ-01`〜`REQ-10`、未決 A=0 / B=0） |
| 全体設計・分割設計書 | `fm-dev-architect` | `docs/plan_20261202_refactoring/40_specification.md`, `42_spec_phase2_core_and_splits.md`, `42_spec_phase3_packages_and_ledger.md`, `42_spec_phase4_cli_ui_and_tests.md` | 確定・SHA-256 記録済み（`D-1301`〜`D-1328` 全 28 件一意・`RV-001`〜`RV-004` 反映済み） |
| ワークパッケージ・依存・手順 | `fm-dev-taskplanner` | `docs/plan_20261202_refactoring/41_work_packages.md` | 確定・SHA-256 記録済み（`WP-1`〜`WP-13`・`RV-003`/`RV-004` 反映済み） |
| レビュー所見・対応履歴 | `fm-dev-reviewer` / leader | `docs/plan_20261202_refactoring/50_review_notes.md` | 確定・SHA-256 記録済み（`PT-04` 初回＋`PT-06` 独立差分再レビュー完了、残存阻害 0 件） |
| 利用者向けレビュー案内 | Lv.2 plan leader | `docs/plan_20261202_refactoring/60_review_packet.md` | 確定・SHA-256 記録済み |
| 環境宣言 | Lv.2 plan leader | `docs/plan_20261202_refactoring/env_manifest.md` | 作成・全成果物照合済み |
| 進捗管理正本 | Lv.2 plan leader | `docs/plan_20261202_refactoring/90_status.md` | 確定（`ready` 返却同期済み） |

## 依頼中・予定作業

（計画工程の未了作業および稼働中 subagent なし。完了済みの `PT-01`〜`PT-07` は下部「履歴」`H-01`〜`H-09` に記録。次工程 `fm-dev-implement` での実装作業順序は `41_work_packages.md` `WP-1`〜`WP-13` を参照）

## REQ の実装・受け入れ

| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `REQ-01` | Bootstrap / LLM Router / Context 合成共通化と仕様乖離（#4）解消 | `D-1301, D-1302, D-1303` | 今回実装 | `RetrospectiveRunner` 設定反映・Stage 1 / Mode A 診断一致・`reloadContext` 自動テスト＋抽出確認 | `E1` / `E3` | `WP-4, WP-13` | `todo` | — | `unverified` |
| `REQ-02` | LLM ドライバ HTTP/SSE/Endpoint/Ollama `/api/show` 共通化と仕様乖離（#7）解消 | `D-1304, D-1305, D-1306` | 今回実装 | 7 プロバイダ回帰・`/api/show` 単一通信（`[D-204]`/`[D-1005]` 維持）・`PROVIDER_UNREACHABLE` テスト＋構造確認 | `E1` / `E3` | `WP-2, WP-4, WP-13` | `todo` | — | `unverified` |
| `REQ-03` | `jj` CLI 実行基盤集約と `agent_drivers` / `agent_kernel` God クラス責務分割 | `D-1307, D-1308, D-1309, D-1310` | 今回実装 | 各パッケージ回帰・`E3-1`/`E3-2` テスト＋生 `Process.run('jj', ...)` 0 件・分割構造確認 | `E1` / `E3` | `WP-1, WP-3, WP-5, WP-13` | `todo` | — | `unverified` |
| `REQ-04` | `acp_server` / `board_coordinator` / `isolate_worker_host` 分割とループ・軌跡記録共通化 | `D-1311, D-1312, D-1313` | 今回実装 | マルチプロセス・Supervisor・カンバン・ACP 全 RPC テスト＋分割・`MemoryTurnRecorder` 確認 | `E1` / `E3` | `WP-5, WP-6, WP-13` | `todo` | — | `unverified` |
| `REQ-05` | 型付きリーダー導入と Stage 1〜3 レガシー移行コード完全削除・単一 IF 統合 | `D-1314, D-1315` | 今回実装 | 引数検証テスト・正規 API へ更新した既存テスト 12 本合格＋レガシー削除・単一 IF 統合確認 | `E1` / `E3` | `WP-1, WP-3, WP-5, WP-6, WP-13` | `todo` | — | `unverified` |
| `REQ-06` | `packages/agent_wire` 新設と JSON-RPC 3 重実装・`SecretRedactor`・Wire 共通部品統合 | `D-1316, D-1317` | 今回実装 | `agent_wire` 単体・MCP/ACP/Kanban 統合・`E3-3` テスト＋単一実装化確認 | `E1` / `E3` | `WP-7, WP-13` | `todo` | — | `unverified` |
| `REQ-07` | `packages/agent_workbench` 独立分離（`bin/acp_kanban_app.dart` 完全移設）と Pure-Wire コンパイラ強制 | `D-1318, D-1319` | 今回実装 | `dart pub get`/`analyze`/`test`・`E3-4`/`E3-5`＋`pubspec.yaml` エンジン依存 0 件・`agent_acp` 非依存確認 | `E1` / `E3` | `WP-8, WP-13` | `todo` | — | `unverified` |
| `REQ-08` | `packages/agent_domain` 新設による Ring 0 8 ドメイン分離・I/O シンク抽象化・単一 DAG 台帳統合（`BoardCard` 不変化） | `D-1320, D-1321, D-1322, D-1323` | 今回実装 | 7 パッケージ単体/統合テスト（積層 `rebase`・復元・耐障害）＋`agent_domain` 分離・不変化・単一台帳確認 | `E1` / `E3` | `WP-9, WP-10, WP-13` | `todo` | — | `unverified` |
| `REQ-09` | `acp_cli_runner` 4 分割と Kanban Web UI 実アセット分離・バンドル生成・重複 RPC 削減 | `D-1324, D-1325, D-1326` | 今回実装 | CLI 統合・アセット同期・Kanban UI/Server・`E3-4`/`E3-5` 自動テスト＋分割・生成スクリプト・RPC 削減確認 | `E1` / `E3` | `WP-11, WP-13` | `todo` | — | `unverified` |
| `REQ-10` | `test/support/` 共通ハーネス整備・Windows 削除フレーク解消・7 パッケージ品質/純度＆AOT 3 `.exe` 検証 | `D-1327, D-1328` | 今回実装 | 全 7 パッケージ `pub get`/`analyze`/`test`・`E3-1`〜`E3-5`・`mise run build` 3 `.exe` クリーン PATH テスト＋構造確認 | `E1` / `E3` | `WP-12, WP-13` | `todo` | — | `unverified` |

## 履歴

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-01 / PT-01 実コード照合に基づく Phase 2/3/4 要求整理・境界確定・A/B 分類（10_claim.md, 20_app_requirement.md, 30_requirement.md / REQ-01〜REQ-10）
担当 / 実行参照 / 対象版: fm-dev-requirement / conversation://097608ce-e443-4911-be4f-c8e0d2797c20 / Git HEAD d7f0417c54f74dde9152847a9992e303132519c9
結果 / 証跡への参照: 完了（Phase 1 完了範囲と Phase 2〜4 残課題を実コード 129+98 テストファイルで切り分け、A=0 件・B=4 件［B-01〜B-04］を整理し leader にて保存実体を照合済み） / docs/plan_20261202_refactoring/10_claim.md, docs/plan_20261202_refactoring/20_app_requirement.md, docs/plan_20261202_refactoring/30_requirement.md:"## 2. 要求一覧（REQ-01 〜 REQ-10）"
未了・次の引き渡し: 利用者より B-01〜B-04 全件回答取得完了 → PT-01b へ引き渡し
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-02 / PT-01b 利用者合意（B-01〜B-04）の 20_app_requirement.md・30_requirement.md 確定反映
担当 / 実行参照 / 対象版: fm-dev-requirement / conversation://097608ce-e443-4911-be4f-c8e0d2797c20 / Git HEAD d7f0417c54f74dde9152847a9992e303132519c9
結果 / 証跡への参照: 完了（7 パッケージ構成・acp_kanban_app.dart 完全移設・レガシー 3 種完全削除＋テスト更新・E1+E3［AOT 3 .exe 含む］検証上限を確定反映し、未決 A=0 / B=0 を leader にて実ファイル照合確認済み） / docs/plan_20261202_refactoring/20_app_requirement.md, docs/plan_20261202_refactoring/30_requirement.md:"## 4. 未決事項と合意済み判断履歴"
未了・次の引き渡し: なし / PT-02（fm-dev-architect）へ引き渡し
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-03 / PT-02 全体アーキテクチャ・Phase 2〜4 分割詳細仕様策定および実コード整合補正（40_specification.md, 42_spec_phase2_core_and_splits.md, 42_spec_phase3_packages_and_ledger.md, 42_spec_phase4_cli_ui_and_tests.md / D-1301〜D-1328）
担当 / 実行参照 / 対象版: fm-dev-architect / conversation://e4d4a909-0a0d-4550-a038-0e1932bfe559 / Git HEAD d7f0417c54f74dde9152847a9992e303132519c9
結果 / 証跡への参照: 完了（D-1301〜D-1328 全 28 項目の行頭定義一意性・7 パッケージ pubspec 依存表・process_runner.dart からの ModelResolver 分離・9 ファイル非再入 jj 置換・E3-4 二段構成・単一 WorkspaceTaskLedger 設計を leader にて実コード照合確認済み） / docs/plan_20261202_refactoring/40_specification.md:"## 2. 安定設計 ID マップ（`[D-1301]`〜`[D-1328]`）"
未了・次の引き渡し: なし / PT-03（fm-dev-taskplanner）へ引き渡し
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-04 / PT-03 作業計画分解・依存 DAG・排他ファイル所有権策定（41_work_packages.md / WP-1〜WP-13）
担当 / 実行参照 / 対象版: fm-dev-taskplanner / conversation://5959e282-bc18-456c-8026-89b46ef27548 / Git HEAD d7f0417c54f74dde9152847a9992e303132519c9
結果 / 証跡への参照: 完了（REQ-01〜REQ-10 全 10 件・[D-1301]〜[D-1328] 全 28 件を WP-1〜WP-13 へ漏れなく割当、WP-2∥WP-3 排他所有権・Phase 3/4 直列ゲート・WP-13 mise run build 先行順序を確定し leader にて保存実体照合済み） / docs/plan_20261202_refactoring/41_work_packages.md:"## 2. 要求（`REQ-01`〜`REQ-10`）× 設計 ID（`[D-1301]`〜`[D-1328]`）× WP 完全対応マトリクス"
未了・次の引き渡し: なし / PT-04（fm-dev-reviewer）へ引き渡し
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-05 / PT-04 初回独立計画レビュー（50_review_notes.md / RV-001〜RV-008）
担当 / 実行参照 / 対象版: fm-dev-reviewer / conversation://d714f4ef-d6bb-4177-a78b-27f1ce51132e / Git HEAD d7f0417c54f74dde9152847a9992e303132519c9
結果 / 証跡への参照: 完了（Critical: 0 件、Must-fix: 4 件［RV-001〜RV-004］、Suggest: 4 件［RV-005〜RV-008］。通常モードに従い Must-fix 4 件を修正対象、Suggest 4 件は 50_review_notes.md に記録保持して見送りと判断） / docs/plan_20261202_refactoring/50_review_notes.md:"### 1.1 判定サマリ（指摘件数・現在状況）"
未了・次の引き渡し: PT-05a・PT-05b にて RV-001〜RV-004 を解消し、PT-06 で差分再レビューを実施
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-06 / PT-05a 設計仕様書への Must-fix RV-001〜RV-004 差分反映（40_specification.md, 42_spec_phase2_core_and_splits.md, 42_spec_phase3_packages_and_ledger.md, 42_spec_phase4_cli_ui_and_tests.md）
担当 / 実行参照 / 対象版: fm-dev-architect / conversation://e4d4a909-0a0d-4550-a038-0e1932bfe559 / Git HEAD d7f0417c54f74dde9152847a9992e303132519c9
結果 / 証跡への参照: 完了（vfs_namespace.dart 読取専用 dart:io 例外統一、ExecutionPriority の Ring 0 残留明記、WorkspaceTaskLedger.syncWorkingCopyAndCascadeForPcb 順方向ロック＆不変結果返却・onTaskRemoved 整合、five_tier_skills_and_snapshot_test 等パス整合を leader にて実ファイル照合確認済み） / docs/plan_20261202_refactoring/42_spec_phase3_packages_and_ledger.md:"D-1323:"
未了・次の引き渡し: PT-05b へ引き渡し済み
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-07 / PT-05b 作業計画書への Must-fix RV-003・RV-004 差分反映（41_work_packages.md / WP-1, WP-10）
担当 / 実行参照 / 対象版: fm-dev-taskplanner / conversation://5959e282-bc18-456c-8026-89b46ef27548 / Git HEAD d7f0417c54f74dde9152847a9992e303132519c9
結果 / 証跡への参照: 完了（WP-1 追従テスト 12 本化・checkFreshnessForProcess 廃止検索追加、WP-10 排他範囲への agent_domain/agent_drivers/jj/reasoning_effort_runtime_integration_test 追加・onTaskRemoved 検索整合を leader にて実ファイル照合確認済み） / docs/plan_20261202_refactoring/41_work_packages.md:"#### `WP-10`:"
未了・次の引き渡し: PT-06 へ引き渡し済み
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-08 / PT-06 改訂差分の独立再レビュー（50_review_notes.md §1.1・§6 / RV-001〜RV-004）
担当 / 実行参照 / 対象版: fm-dev-reviewer / conversation://d714f4ef-d6bb-4177-a78b-27f1ce51132e / Git HEAD d7f0417c54f74dde9152847a9992e303132519c9
結果 / 証跡への参照: 完了（RV-001〜RV-004 全 4 件の解消、新規 Critical/Must-fix/Suggest 0 件、D-1301〜D-1328 行頭定義 28 件一意を確認し ready 進行可と判定） / docs/plan_20261202_refactoring/50_review_notes.md:"## 6. 独立差分再レビュー記録（`PT-06`：`PT-05a` / `PT-05b` 修正反映確認）"
未了・次の引き渡し: Lv.2 plan leader 最終整備（PT-07）へ引き渡し
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-09 / PT-07 計画最終整備・環境宣言作成・ready 返却（60_review_packet.md, env_manifest.md, 90_status.md, docs/plan_index.md）
担当 / 実行参照 / 対象版: Lv.2 plan leader / conversation://88ab48a7-5a9c-4bba-8aba-7eef09408b55 / Git HEAD d7f0417c54f74dde9152847a9992e303132519c9
結果 / 証跡への参照: 完了（全計画成果物保存・SHA-256 記録・プラン索引同期・未回収/稼働中 subagent 0 件確認の上で初回計画版 r1 を ready 確定） / docs/plan_20261202_refactoring/60_review_packet.md, docs/plan_20261202_refactoring/env_manifest.md
未了・次の引き渡し: なし / 利用者へ ready 返却（次工程: fm-dev-implement による WP-1〜WP-13 実装）
```
