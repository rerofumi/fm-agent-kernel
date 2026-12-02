tier: Full
state: done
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
| 現在の工程 / 担当 | `implement`（全工程完了・返却済み） / Lv.2 implement leader（トップ agent `conversation://6cb49a7c-7182-4184-b33c-6a7e2abe9aff`、Lv.1 process leader 兼任） |
| 担当 leader の実行参照 | `conversation://6cb49a7c-7182-4184-b33c-6a7e2abe9aff` |
| 呼び出し元 / 返却先 | 利用者（`fm-dev-process`） / Lv.1 process → 利用者 |
| 工程の結果 | **`complete`**（`WP-1`〜`WP-13` 実装・独立統合検証完了、`ACC-01` 独立受け入れ `REQ-01`〜`REQ-10` 全 10 件 `pass`［`Critical: 0`, `Must-fix: 0`, `Suggest: 1`］、`REL-01` 完了処理・as-built 文書整合＆`.planworks/` 清掃完了） |
| 基準ソース版 | Git HEAD `52a163b36d4b5d2de3695022781cd731ce9660d3`（＋ `WP-1`〜`WP-12` 実装完了作業ツリー ＋ 最新 Windows AOT 3 `.exe` 生成済み。詳細は `env_manifest.md` 参照） |
| 採用計画 | **`r1`**（Git HEAD `52a163b36d4b5d2de3695022781cd731ce9660d3` の `docs/plan_20261202_refactoring/` 一式。全計画文書 11 本の SHA-256 は `docs/plan_20261202_refactoring/env_manifest.md` を参照） |
| 改訂案 | なし |
| 再計画要求 | なし |
| 現在の作業 / 次の作業 | 全工程完了（稼働中・未回収 subagent 0 件、未了作業なし。VCS コミット／プッシュ等は利用者判断） |
| 保留理由 / 再開条件 | なし |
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

（未了作業および稼働中・未回収 subagent なし。完了済みの計画作業 `PT-01`〜`PT-07` および実装・検証・受け入れ・完了処理 `WP-1`〜`WP-13`, `ACC-01`, `REL-01` は下部「履歴」`H-01`〜`H-24` に記録済み）

## REQ の実装・受け入れ

| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `REQ-01` | Bootstrap / LLM Router / Context 合成共通化と仕様乖離（#4）解消 | `D-1301, D-1302, D-1303` | 今回実装 | `RetrospectiveRunner` 設定反映・Stage 1 / Mode A 診断一致・`reloadContext` 自動テスト＋抽出確認 | `E1` / `E3` | `WP-4, WP-13` | `implemented` | `H-13`, `docs/plan_20261202_refactoring/evidence_wp13_test_report.md:"1. 検証結果サマリ"`, `packages/agent_runtime/lib/src/bootstrap/session_context_compiler.dart:"class SessionContextCompiler"` | `pass`（`fm-dev-acceptance` / `ACC-01` `H-23`、対象版 `r1`/HEAD `52a163b3`+WP-1〜12） |
| `REQ-02` | LLM ドライバ HTTP/SSE/Endpoint/Ollama `/api/show` 共通化と仕様乖離（#7）解消 | `D-1304, D-1305, D-1306` | 今回実装 | 7 プロバイダ回帰・`/api/show` 単一通信（`[D-204]`/`[D-1005]` 維持）・`PROVIDER_UNREACHABLE` テスト＋構造確認 | `E1` / `E3` | `WP-2, WP-4, WP-13` | `implemented` | `H-11`, `H-13`, `packages/agent_drivers/lib/src/llm/ollama_metadata_client.dart:"class OllamaMetadataClient"`, `packages/agent_drivers/test/ollama_metadata_and_transport_test.dart:"PROVIDER_UNREACHABLE"` | `pass`（`fm-dev-acceptance` / `ACC-01` `H-23`、対象版 `r1`/HEAD `52a163b3`+WP-1〜12） |
| `REQ-03` | `jj` CLI 実行基盤集約と `agent_drivers` / `agent_kernel` God クラス責務分割 | `D-1307, D-1308, D-1309, D-1310` | 今回実装 | 各パッケージ回帰・`E3-1`/`E3-2` テスト＋生 `Process.run('jj', ...)` 0 件・分割構造確認 | `E1` / `E3` | `WP-1, WP-3, WP-5, WP-13` | `implemented` | `H-10`, `H-12`, `H-14`, `docs/plan_20261202_refactoring/evidence_wp13_test_report.md:"5. Step 6 実行詳細"`, `packages/agent_drivers/lib/src/jj/jj_cli_runner.dart:"class JjCliRunner"` | `pass`（`fm-dev-acceptance` / `ACC-01` `H-23`、対象版 `r1`/HEAD `52a163b3`+WP-1〜12） |
| `REQ-04` | `acp_server` / `board_coordinator` / `isolate_worker_host` 分割とループ・軌跡記録共通化 | `D-1311, D-1312, D-1313` | 今回実装 | マルチプロセス・Supervisor・カンバン・ACP 全 RPC テスト＋分割・`MemoryTurnRecorder` 確認 | `E1` / `E3` | `WP-5, WP-6, WP-13` | `implemented` | `H-14`, `H-15`, `packages/agent_runtime/lib/src/memory_turn_recorder.dart:"class MemoryTurnRecorder"`, `packages/agent_acp/lib/src/acp_server.dart:"import 'server/session_rpc_handlers.dart';"` | `pass`（`fm-dev-acceptance` / `ACC-01` `H-23`、対象版 `r1`/HEAD `52a163b3`+WP-1〜12） |
| `REQ-05` | 型付きリーダー導入と Stage 1〜3 レガシー移行コード完全削除・単一 IF 統合 | `D-1314, D-1315` | 今回実装 | 引数検証テスト・正規 API へ更新した既存テスト 12 本合格＋レガシー削除・単一 IF 統合確認 | `E1` / `E3` | `WP-1, WP-3, WP-5, WP-6, WP-13` | `implemented` | `H-10`, `H-12`, `H-14`, `H-15`, `packages/agent_kernel/lib/src/json_map_reader.dart:"class SyscallArgsReader"`, `docs/plan_20261202_refactoring/evidence_wp13_test_report.md:"5. Step 6 実行詳細"` | `pass`（`fm-dev-acceptance` / `ACC-01` `H-23`、対象版 `r1`/HEAD `52a163b3`+WP-1〜12） |
| `REQ-06` | `packages/agent_wire` 新設と JSON-RPC 3 重実装・`SecretRedactor`・Wire 共通部品統合 | `D-1316, D-1317` | 今回実装 | `agent_wire` 単体・MCP/ACP/Kanban 統合・`E3-3` テスト＋単一実装化確認 | `E1` / `E3` | `WP-7, WP-13` | `implemented` | `H-16`, `packages/agent_wire/pubspec.yaml:"path: ^1.9.0"`, `packages/agent_wire/lib/src/json_rpc_peer.dart:"class JsonRpcPeer"`, `docs/plan_20261202_refactoring/evidence_wp13_test_report.md:"4. Step 5 実行詳細"` | `pass`（`fm-dev-acceptance` / `ACC-01` `H-23`、対象版 `r1`/HEAD `52a163b3`+WP-1〜12） |
| `REQ-07` | `packages/agent_workbench` 独立分離（`bin/acp_kanban_app.dart` 完全移設）と Pure-Wire コンパイラ強制 | `D-1318, D-1319` | 今回実装 | `dart pub get`/`analyze`/`test`・`E3-4`/`E3-5`＋`pubspec.yaml` エンジン依存 0 件・`agent_acp` 非依存確認 | `E1` / `E3` | `WP-8, WP-13` | `implemented` | `H-17`, `packages/agent_workbench/pubspec.yaml:"agent_wire: ^0.1.0"`, `mise.toml:"packages/agent_workbench/bin/acp_kanban_app.dart"`, `docs/plan_20261202_refactoring/evidence_wp13_test_report.md:"4. Step 5 実行詳細"` | `pass`（`fm-dev-acceptance` / `ACC-01` `H-23`、対象版 `r1`/HEAD `52a163b3`+WP-1〜12） |
| `REQ-08` | `packages/agent_domain` 新設による Ring 0 8 ドメイン分離・I/O シンク抽象化・単一 DAG 台帳統合（`BoardCard` 不変化） | `D-1320, D-1321, D-1322, D-1323` | 今回実装 | 7 パッケージ単体/統合テスト（積層 `rebase`・復元・耐障害）＋`agent_domain` 分離・不変化・単一台帳確認 | `E1` / `E3` | `WP-9, WP-10, WP-13` | `implemented` | `H-18`, `H-19`, `packages/agent_domain/lib/src/board_card.dart:"@immutable"`, `packages/agent_runtime/lib/src/board/workspace_task_ledger.dart:"class WorkspaceTaskLedger"`, `docs/plan_20261202_refactoring/evidence_wp13_test_report.md:"5. Step 6 実行詳細"` | `pass`（`fm-dev-acceptance` / `ACC-01` `H-23`、対象版 `r1`/HEAD `52a163b3`+WP-1〜12） |
| `REQ-09` | `acp_cli_runner` 4 分割と Kanban Web UI 実アセット分離・バンドル生成・重複 RPC 削減 | `D-1324, D-1325, D-1326` | 今回実装 | CLI 統合・アセット同期・Kanban UI/Server・`E3-4`/`E3-5` 自動テスト＋分割・生成スクリプト・RPC 削減確認 | `E1` / `E3` | `WP-11, WP-13` | `implemented` | `H-20`, `packages/agent_acp/lib/src/cli/cli_slash_commands.dart:"class CliSlashCommandHandler"`, `packages/agent_workbench/tool/embed_web_assets.dart:"expectedWebJsFiles"`, `docs/plan_20261202_refactoring/evidence_wp13_test_report.md:"2. Step 1〜Step 3 実行詳細"` | `pass`（`fm-dev-acceptance` / `ACC-01` `H-23`、対象版 `r1`/HEAD `52a163b3`+WP-1〜12） |
| `REQ-10` | `test/support/` 共通ハーネス整備・Windows 削除フレーク解消・7 パッケージ品質/純度＆AOT 3 `.exe` 検証 | `D-1327, D-1328` | 今回実装 | 全 7 パッケージ `pub get`/`analyze`/`test`・`E3-1`〜`E3-5`・`mise run build` 3 `.exe` クリーン PATH テスト＋構造確認 | `E1` / `E3` | `WP-12, WP-13` | `implemented` | `H-21`, `H-22`, `docs/plan_20261202_refactoring/evidence_wp13_test_report.md:"3. Step 4 実行詳細"`, `docs/plan_20261202_refactoring/env_manifest.md:"受け入れ対象版"` | `pass`（`fm-dev-acceptance` / `ACC-01` `H-23`、対象版 `r1`/HEAD `52a163b3`+WP-1〜12+最新 AOT 3 `.exe`） |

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

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-10 / WP-1 Ring 0 (`agent_kernel`) 分割・型安全リーダ基盤・レガシー API 完全削除と単一 IF 統合（REQ-03, REQ-05 / D-1309, D-1310, D-1314, D-1315）
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://f4b7629e-4431-469a-bbae-a2641059208a / Git HEAD 52a163b36d4b5d2de3695022781cd731ce9660d3 ＋ WP-1 作業ツリー差分
結果 / 証跡への参照: 完了（leader にて git status・境界差分・旧シンボル 0 件を照合済み。`dart analyze` 0 issues、`agent_kernel/test` 177 pass、追従テスト `agent_drivers` 7 本 48 pass・`agent_runtime` 3 本 31 pass、`E3-1` 1 pass） / packages/agent_kernel/lib/src/memory/context_pager.dart:"prepareFrameForModelAsync", packages/agent_kernel/lib/src/json_map_reader.dart:"class SyscallArgsReader", packages/agent_kernel/lib/src/approval_ticket_syscalls.dart:"class ApprovalTicketSyscallHandler"
未了・次の引き渡し: なし（`sys_proc_control` 削除は WP-5 担当） / WP-2 ∥ WP-3 へ引き渡し
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-11 / WP-2 LLM ドライバ共通基盤・OllamaMetadataClient・#7 解消（REQ-02 / D-1304, D-1305, D-1306）
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://23f28f44-f26b-40eb-bde1-7242e7a0d336 / Git HEAD 52a163b ＋ WP-1〜WP-3 統合作業ツリー
結果 / 証跡への参照: 完了（WP-3 回収後に leader にて差分非重複・全ワークスペース `dart analyze` 0 issues・`packages/agent_drivers/test` 245/245 pass を統合確認済み） / packages/agent_drivers/lib/src/llm/llm_http_transport.dart:"class LlmHttpTransport", packages/agent_drivers/lib/src/llm/ollama_metadata_client.dart:"class OllamaMetadataClient", packages/agent_drivers/lib/src/llm/llm_chat_syscall_executor.dart:"class LlmChatSyscallExecutor", packages/agent_drivers/test/ollama_metadata_and_transport_test.dart:"PROVIDER_UNREACHABLE"
未了・次の引き渡し: LlmRuntimeFactory への共有 OllamaMetadataClient 結線は WP-4 担当 / WP-4 へ引き渡し
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-12 / WP-3 JjDriver 6 分割・HostFsDriver 5 分割・SkillMutationDriver 4 分割・ドライバ生 jj 排除・SyscallArgsReader 適用（REQ-03, REQ-05 / D-1307, D-1308, D-1314）
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://5cadd851-7e31-491f-a2ca-18fc0132f3dc / Git HEAD 52a163b ＋ WP-1〜WP-3 統合作業ツリー
結果 / 証跡への参照: 完了（leader にて差分非重複・全ワークスペース `dart analyze` 0 issues・`packages/agent_drivers/test` 245/245 pass・`E3-1`〜`E3-5` 5/5 pass・`agent_drivers/lib/` 生 `jj` 0 件を統合確認済み） / packages/agent_drivers/lib/src/jj/jj_cli_runner.dart:"class JjCliRunner", packages/agent_drivers/lib/src/fs/cas_file_editor.dart:"class CasFileEditor", packages/agent_drivers/lib/src/jj/jj_driver.dart:"diffStatSnapshot"
未了・次の引き渡し: agent_runtime 側 4 ファイルの生 jj 排除は WP-5 担当 / WP-4・WP-5 へ引き渡し
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-13 / WP-4 ランタイム初期化・モデル解決・コンテキスト合成一本化・KernelBootstrapConfig 構造化・#4 解消（REQ-01, REQ-02 / D-1301, D-1302, D-1303, D-1305）
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://5b7981c3-c289-4ba9-9e60-82fa70539e1c / Git HEAD 52a163b ＋ WP-1〜WP-4 作業ツリー差分
結果 / 証跡への参照: 完了（leader にて変更範囲・acp_server 差分照合済み。`dart analyze` 0 issues、`agent_runtime/test` + `cli_context_inspect` 146/146 pass、`acp_reasoning_effort` 4/4 pass） / packages/agent_runtime/lib/src/model_resolver.dart:"class ModelResolver", packages/agent_runtime/lib/src/bootstrap/llm_runtime_factory.dart:"class LlmRuntimeFactory", packages/agent_runtime/lib/src/bootstrap/session_context_compiler.dart:"class SessionContextCompiler", packages/agent_runtime/lib/src/bootstrap/bootstrap_config.dart:"class KernelBootstrapConfig"
未了・次の引き渡し: なし / WP-5 へ引き渡し
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-14 / WP-5 IsolateWorkerHost・BoardCoordinator 分割、MemoryTurnRecorder・TrajectoryAccumulator 統合、agent_runtime 生 jj 排除、sys_proc_control 撤去（REQ-03, REQ-04, REQ-05 / D-1307, D-1312, D-1313, D-1314, D-1315）
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://cc67cbf0-3624-4127-ad82-e8459cb7217c / Git HEAD 52a163b ＋ WP-1〜WP-5 作業ツリー差分
結果 / 証跡への参照: 完了（leader にて全パッケージ `sys_proc_control` 0 件・本番 `lib/` 生 `jj` が `jj_cli_runner.dart` のみであることを独立検索照合済み。`dart analyze` 0 issues、`agent_runtime/test` 143/143 pass、`E3-1`〜`E3-5` 5/5 pass） / packages/agent_runtime/lib/src/memory_turn_recorder.dart:"class MemoryTurnRecorder", packages/agent_runtime/lib/src/worker/isolate_worker_host.dart:"class IsolateWorkerHost", packages/agent_runtime/lib/src/board/board_ledger_ops.dart:"class BoardLedgerOps", packages/agent_runtime/lib/src/trajectory_distiller.dart:"class TrajectoryAccumulator"
未了・次の引き渡し: なし / WP-6（Phase 2 完了ゲート）へ引き渡し
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-15 / WP-6 AcpServer ランタイム還流・server/* 4 分割・AcpRpcParams・Phase 2 完了ゲート（REQ-04, REQ-05 / D-1311, D-1314）
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://be00119d-9162-4e3f-b924-8fd569eaafd4 / Git HEAD 52a163b ＋ WP-1〜WP-6 作業ツリー差分（Phase 2 完了ベースライン）
結果 / 証跡への参照: 完了（leader にて新規 9 ファイル実在照合済み。全 4 pkg `dart analyze` 0 issues、`dart test -j 4` 全 4 pkg 672/672 pass、`acp_rpc_params_test` 9/9 pass、`agent_acp/test` 107/107 pass、Phase 2 §6 全項目達成） / packages/agent_runtime/lib/src/persona_inspection_service.dart:"class PersonaInspectionService", packages/agent_acp/lib/src/server/acp_rpc_params.dart:"class AcpRpcParams", packages/agent_acp/lib/src/acp_server.dart:"class AcpServer", packages/agent_acp/test/acp_rpc_params_test.dart:"throwSyscallRpcError"
未了・次の引き渡し: なし / Phase 3 WP-7（packages/agent_wire 創設）へ引き渡し
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-16 / WP-7 packages/agent_wire 創設・JSON-RPC 2.0 3 重実装＆SecretRedactor・Wire 共通部品統合（REQ-06 / D-1316, D-1317）
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://57bf48b0-374d-4308-b40d-868a636475d8 / Git HEAD 52a163b ＋ WP-1〜WP-7 作業ツリー差分（5 パッケージ構成）
結果 / 証跡への参照: 完了（leader にて `packages/agent_wire/pubspec.yaml` の `path` 単一依存・7 モジュール実在・旧 `packages/agent_acp/lib/src/wire` 不在を照合済み。5 pkg `dart pub get`/`analyze` 0 issues、関連テスト 132/132 + 29/29 pass、`E3-1`〜`E3-5` 全 pass） / packages/agent_wire/pubspec.yaml:"path: ^1.9.0", packages/agent_wire/lib/src/json_rpc_peer.dart:"class JsonRpcPeer", packages/agent_wire/lib/src/secret_redactor.dart:"class SecretRedactor"
未了・次の引き渡し: なし / WP-8（packages/agent_workbench 独立分離）へ引き渡し
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-17 / WP-8 packages/agent_workbench 独立分離・bin/acp_kanban_app.dart 完全移設・E3-4 二段構成化（REQ-07 / D-1318, D-1319, B-02）
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://c65d42e5-46a9-400f-9ee7-5443869c7d9c / Git HEAD 52a163b ＋ WP-1〜WP-8 作業ツリー差分（6 パッケージ構成）
結果 / 証跡への参照: 完了（leader にて `packages/agent_workbench/pubspec.yaml` エンジン非依存・`mise.toml` 更新・旧 `agent_acp/bin/acp_kanban_app.dart`＆`lib/src/kanban/` 不在を照合済み。6 pkg `dart analyze` 0 issues、`mise run build:kanban` 成功、`agent_workbench`+`agent_acp` 109/109 pass、`stage3_architecture_and_purity_test` 8/8 pass） / packages/agent_workbench/pubspec.yaml:"agent_wire: ^0.1.0", packages/agent_workbench/bin/acp_kanban_app.dart:"KanbanCliRunner", mise.toml:"packages/agent_workbench/bin/acp_kanban_app.dart"
未了・次の引き渡し: なし / WP-9（packages/agent_domain 新設）へ引き渡し
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-18 / WP-9 packages/agent_domain 新設（8 ドメイン要素分離）・Ring 0 I/O シンク抽象化・BoardCard 完全イミュータブル化（REQ-08 / D-1320, D-1321, D-1322, B-01）
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://76e27a1e-97f1-4d79-b2f5-1c7396e16097 / Git HEAD 52a163b ＋ WP-1〜WP-9 作業ツリー差分（最終 7 パッケージ構成）
結果 / 証跡への参照: 完了（leader にてルート `pubspec.yaml` 7 pkg 登録、`agent_kernel/lib/` 内 `dart:io`=`vfs_namespace.dart` のみ＆`agent_domain` 参照 0 件、`agent_domain/lib/` 内 `dart:io` 0 件を独立検索照合済み。7 pkg `dart pub get`/`analyze` 0 issues、577/577 pass、拡張 `E3-1` 含む全 pass） / pubspec.yaml:"packages/agent_domain", packages/agent_domain/lib/src/board_card.dart:"@immutable", packages/agent_drivers/lib/src/audit/file_audit_log_sink.dart:"class FileAuditLogSink", packages/agent_drivers/lib/src/audit/file_payload_spill_backend.dart:"class FilePayloadSpillBackend"
未了・次の引き渡し: なし / WP-10（単一 WorkspaceTaskLedger 統合・Phase 3 完了ゲート）へ引き渡し
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-19 / WP-10 単一 WorkspaceTaskLedger 統合・StackedTaskManager ファサード化・Phase 3 完了ゲート（REQ-08 / D-1323）
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://af42157f-afd6-44c0-bbb7-456781bf5a59 / Git HEAD 52a163b ＋ WP-1〜WP-10 作業ツリー差分（Phase 3 完了ベースライン・最終 7 pkg）
結果 / 証跡への参照: 完了（leader にて `workspace_task_ledger.dart` 実在・旧 `board_ledger_ops.dart` 削除・`syncFromTaskNode`/`onTaskMutated`/`onTaskRemoved`/`attachBoardSyncCallbacks`/`notifyTaskMutated`/`stackedTaskRegistry` 完全 0 件を独立検索照合済み。全 7 pkg `dart analyze` 0 issues、`dart test -j 4` 全 7 pkg 696/696 pass） / packages/agent_runtime/lib/src/board/workspace_task_ledger.dart:"class WorkspaceTaskLedger", packages/agent_runtime/lib/src/stacked_task_manager.dart:"class StackedTaskManager", packages/agent_runtime/test/board_persistence_and_restore_test.dart:"CASCADE_SYNC_FAILED"
未了・次の引き渡し: なし / Phase 4 WP-11（CLI 4 分割・Web UI 実アセット分離）へ引き渡し
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-20 / WP-11 AcpCliRunner 4 分割・Kanban Web UI 実アセット分離＆embed_web_assets.dart・WS 差分更新（REQ-09 / D-1324, D-1325, D-1326）
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://dd0446ca-8a18-41c6-a569-d97315458292 / Git HEAD 52a163b ＋ WP-1〜WP-11 作業ツリー差分
結果 / 証跡への参照: 完了（leader にて `embed_web_assets.dart --check` exit 0・旧 `kanban_ui_script`/`styles.dart` 不在・CLI 4 分割＆Web UI 7 実アセット実在を独立照合済み。全 7 pkg `dart analyze` 0 issues、`agent_workbench`+`agent_acp` 111/111 pass） / packages/agent_workbench/tool/embed_web_assets.dart:"--check", packages/agent_workbench/web/js/05_ws_and_init.js:"scheduleStateOnlyRefresh", packages/agent_acp/lib/src/cli/cli_slash_commands.dart:"class CliSlashCommandHandler"
未了・次の引き渡し: なし / WP-12（test/support/ 整備・safeDeleteDir 全置換・7 pkg 最終化）へ引き渡し
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-21 / WP-12 共通テストハーネス test/support/ 整備・safeDeleteDir 全置換・7 pkg 設定/README.md/純度最終化（REQ-10 / D-1327, D-1328）
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://db9f384a-9b6b-43c2-bab1-719b78c021fc / Git HEAD 52a163b ＋ WP-1〜WP-12 全実装完了作業ツリー
結果 / 証跡への参照: 完了（leader にて全 7 pkg テスト配下の `deleteSync(recursive` 0 件および 6 個の `*_test_support.dart` 実在を独立検索照合済み。全 7 pkg `dart pub get`/`analyze` 0 issues、`embed_web_assets --check` exit 0、`dart test -j 4` 全 7 pkg 698/698 pass） / packages/agent_drivers/test/support/driver_test_support.dart:"safeDeleteDir", packages/agent_workbench/test/support/workbench_test_support.dart:"safeDeleteDir", README.md:"packages/agent_workbench/bin/acp_kanban_app.dart", mise.toml:"[tasks.test]"
未了・次の引き渡し: なし / WP-13（fm-dev-tester による独立統合・AOT 3 .exe 先行ビルド検証）へ引き渡し
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-22 / WP-13 全 7 pkg 品質/純度＆Windows AOT 3 .exe 先行ビルド・クリーン PATH 独立統合検証（REQ-01〜REQ-10 / D-1328, B-04）
担当 / 実行参照 / 対象版: fm-dev-tester / conversation://b52bfcbc-f81a-4005-9c6d-265b5abb2c25 / Git HEAD 52a163b ＋ WP-1〜WP-12 完了作業ツリー・最新 AOT 3 .exe 生成済み（env_manifest.md 参照）
結果 / 証跡への参照: 完了（leader にて `evidence_wp13_test_report.md` 実在・最新 3 `.exe` SHA-256 一致を照合済み。`dart pub get` 0、`dart analyze` 0 issues、`embed_web_assets --check` 0、`mise run --force build` 全 3 本更新、隔離環境 7 pkg `dart test -j 4` 698/698 pass、`stage3_architecture_and_purity_test` 8/8 pass、横断 E3 違反 0 件） / docs/plan_20261202_refactoring/evidence_wp13_test_report.md:"1. 検証結果サマリ", docs/plan_20261202_refactoring/env_manifest.md:"受け入れ対象版"
未了・次の引き渡し: なし / ACC-01（fm-dev-acceptance 独立受け入れ判定）へ引き渡し
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-23 / ACC-01 独立受け入れ判定（REQ-01〜REQ-10 全 10 件 / D-1301〜D-1328）
担当 / 実行参照 / 対象版: fm-dev-acceptance / conversation://88ef4f7d-2fc1-437a-842c-ccc69212c0d7 / 採用計画版 r1 / Git HEAD 52a163b36d4b5d2de3695022781cd731ce9660d3 ＋ WP-1〜WP-12 完了作業ツリー ＋ 最新 Windows AOT 3 .exe（env_manifest.md 独立照合一致）
結果 / 証跡への参照: 完了（全 10 REQ pass、Critical: 0 / Must-fix: 0 / Suggest: 1［文書軽微記述差の任意整理、合否阻害なし］。read-only 維持。独立再実行: `dart analyze` 0 issues、`embed_web_assets --check` exit 0、`stage3_architecture_and_purity_test` 8/8 pass、隔離環境 7 pkg `dart test -j 4` 698/698 pass［0 fail / 0 skip］、全 E3 実コード確認一致） / docs/plan_20261202_refactoring/evidence_wp13_test_report.md:"1. 検証結果サマリ", docs/plan_20261202_refactoring/env_manifest.md:"受け入れ対象版"
未了・次の引き渡し: なし（B-04 対象外項目を除く全必須条件 pass） / REL-01（fm-dev-release 完了処理・as-built 整合＆引き渡し整理）へ引き渡し
```

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-24 / REL-01 完了処理・as-built 文書整合・Suggest-1 記録・.planworks/ 清掃・引き渡し整理（REQ-01〜REQ-10）
担当 / 実行参照 / 対象版: fm-dev-release / conversation://21200744-2425-4038-92ef-9c34442ce67a / 採用計画版 r1 / Git HEAD 52a163b36d4b5d2de3695022781cd731ce9660d3 ＋ WP-1〜WP-12 完了作業ツリー ＋ 最新 Windows AOT 3 .exe（製品コード・テスト・バイナリ非変更）
結果 / 証跡への参照: 完了（受け入れ対象版 SHA-256 照合一致確認、`README.md`・`docs/cheatsheet/{index,acp_protocol,bot_kanban_workbench_boundaries,personas_skills_and_session_resume}.md`・`env_manifest.md`・`50_review_notes.md` §7 を整備、空 `.planworks/` 削除、再確認不要） / docs/plan_20261202_refactoring/env_manifest.md:"照合済み（一致・受け入れ対象版", docs/plan_20261202_refactoring/50_review_notes.md:"## 7. 独立受け入れ判定記録", README.md:"純粋ドメイン層"
未了・次の引き渡し: なし（全体 complete 返却。B-04 対象外制約維持、VCS コミット／公開は利用者判断）
```
