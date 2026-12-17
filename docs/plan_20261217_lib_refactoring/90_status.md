tier: Full
state: done
worklog: disabled

# 進捗管理正本（90_status.md）— `plan_20261217_lib_refactoring`

## 基本情報

- **プランディレクトリ**: `docs/plan_20261217_lib_refactoring/`
- **区分**: `Full`（利用者指定：全 7 パッケージ `agent_wire` / `agent_kernel` / `agent_domain` / `agent_drivers` / `agent_runtime` / `agent_acp` / `agent_workbench` の手書き `lib/` 約 10.7 万行を対象に、①GodClass 解体・適正サイズ分解、②デザインパターン適用による重複構造集約、③変更ホットスポットの Open-Closed 化、④外部挙動不変・全 151 テストファイルおよび純粋性検査 `E3-1`〜`E3-5`・単体 AOT 3 `.exe` 完全互換を達成する Wave 1〜5 段階的リファクタリング計画）
- **元要望・事前調査根拠**:
  1. 利用者初期依頼（リファクタリング 4 目標：GodClass 解体、デザインパターン適用による集約、高頻度変更箇所の保守性向上、挙動一切不変＆全テストパス）
  2. 事前コードベース全量調査（全内容は `10_claim.md`〜`42_spec_*.md` へ正式転記完了、一時領域 `.planworks/` は削除・残留 `0` 件確認済み）
  3. 利用者合意（2026-12-17）：「リファクタリング調査を確認しました、方向性としてよさそうです。これを実装する手順 wave も妥当ですが、ここまでの調査内容と実際の作業計画を fm-dev-plan skill を使ってプランドキュメントにしてください。Tier は full です」
- **環境宣言**: `docs/plan_20261217_lib_refactoring/env_manifest.md`
- **指摘対応モード**: 通常（既定：`Critical` / `Must-fix` のみ修正対象、`Suggest` は `50_review_notes.md` に記録して見送り可）
- **利用者合意・採用前提記録**:
  - **C1（プロセス区分と段階構成）**: 選択肢［Full（Wave 1〜5 一括計画） / パッケージ別複数 Light 分割］ → **採用**: `Full`（Wave 1: `agent_wire`/`agent_kernel`/`agent_domain` → Wave 2: `agent_drivers` → Wave 3: `agent_runtime/board` → Wave 4: `agent_runtime` 実行系・Bootstrap → Wave 5: `agent_acp`/`agent_workbench`） → **理由**: 利用者明示指定および下位共通基盤（Wire パラメータリーダ・Quota 集約・カタログ基盤）から上位 GodClass 解体へ順次積み上げる依存整合のため → **残る制約**: 各 Wave / WP 完了ごとに静的解析・既存テストがグリーンを維持できる段階的構成とする。
  - **C2（公開 API・テスト・純粋性境界の維持条件）**: **採用**: 外部挙動・ワイヤプロトコル・永続化フォーマット・CLI フラグ・HTTP ルート・公開バレル（各パッケージ `lib/*.dart`）および既存テストが直接 `import` している 11 本の `src/` パス、`Stage 3 E3-1`〜`E3-5` 等のファイルパス／ソーススキャン純粋性検査を 100% 維持する（主要 GodClass は薄い Facade または `export` バレルとして残し、内部実装を単一責務クラスへ委譲分解する）。
- **反復上限（元のゴールに対して初回計画時に固定・累積）**:
  - 同一 REQ への差し戻し・確認再実行: REQ ごと累積 3 回
  - 再計画 `RP`: ゴール全体で累積 2 回（ゴール不変の検証手段差し替えは RP 回数に数えない）

## 現在の進行

| 項目 | 内容 |
| --- | --- |
| 現在の工程 / 担当 | `done`（全体完了） / Lv.1 process leader 兼 Lv.2 implement leader（トップ agent `conversation://a4bf95e6-2c5a-467e-b30e-b42ebeab63c4`） |
| 担当 leader の実行参照 | `conversation://a4bf95e6-2c5a-467e-b30e-b42ebeab63c4` |
| 呼び出し元 / 返却先 | 利用者（`fm-dev-process`） / 利用者へ `complete` 返却 |
| 工程の結果 | **`complete`**（Wave 1〜5 全 12 実装 WP＋最終統合 `WP-6`＋独立受入判定 `ACC-01` 全 10 REQ `pass`＋完了処理 `REL-01` 全完了） |
| 基準ソース版 | Git `HEAD` `503ba4c1cba242646ae194ce47cbd29fc98279f6`（"add delete kanban task"、既存テスト `151` ファイル、共有作業ツリー運用） |
| 採用計画 | **初回計画版 `r1`（`ready` 確定版を採用）**（復元・照合参照: `docs/plan_20261217_lib_refactoring/env_manifest.md` §2 記録の全 11 計画文書 SHA-256、`60_review_packet.md`、`50_review_notes.md` §3） |
| 利用可能な計画版 | **初回計画版 `r1`（`ready` 確定版）**（採用済み） |
| 改訂案 | なし |
| 再計画要求 | なし |
| 現在の作業 / 次の作業 | 全体完了（未了作業なし・稼働中 subagent 0 件）。利用者へ `complete` 完了報告と引き渡し成果物一覧を返却済み |
| 保留理由 / 再開条件 | なし（クォータ回復後に利用者指示により再開済み） |
| 反復累積カウント | REQ 差し戻し・確認再実行: `REQ-01`〜`REQ-10` 各 0/3 / ゴール全体 RP: 0/2 |

## 計画成果物マップ（Full 区分）

| 文書 | 担当役 | 保存先 | 状態 |
| --- | --- | --- | --- |
| 要望・背景・課題と仮説 | `fm-dev-requirement` | `docs/plan_20261217_lib_refactoring/10_claim.md` | 完成・照合済み（`PT-01`） |
| 利用場面（保守・拡張シナリオ）・範囲・対象外 | `fm-dev-requirement` | `docs/plan_20261217_lib_refactoring/20_app_requirement.md` | 完成・照合済み（`PT-01`） |
| 要求・受入条件・確認方法・制約 | `fm-dev-requirement` | `docs/plan_20261217_lib_refactoring/30_requirement.md` | 完成・照合済み（`PT-01`） |
| 全体設計・設計 ID マップ（`D-1901`〜`D-1925`） | `fm-dev-architect` | `docs/plan_20261217_lib_refactoring/40_specification.md` | 確定・SHA-256 記録済み（`PT-02c`, `PT-02d`） |
| 分割詳細設計書（Wave 1〜2: Wire/Kernel/Domain/Drivers） | `fm-dev-architect` | `docs/plan_20261217_lib_refactoring/{42_spec_wave1_foundation_wire_kernel_domain.md,42_spec_wave2_drivers_catalogs_and_splits.md}` | 確定・SHA-256 記録済み（`PT-02a`, `PT-02c`, `PT-02d`） |
| 分割詳細設計書（Wave 3〜5: Runtime/ACP/CLI/Workbench） | `fm-dev-architect` | `docs/plan_20261217_lib_refactoring/{42_spec_wave3_4_runtime_ledger_and_catalog.md,42_spec_wave5_acp_cli_and_workbench.md}` | 確定・SHA-256 記録済み（`PT-02b`） |
| ワークパッケージ分解・排他所有権・Wave 手順 | `fm-dev-taskplanner` | `docs/plan_20261217_lib_refactoring/41_work_packages.md` | 確定・SHA-256 記録済み（`PT-03`, `PT-03b`） |
| 独立計画レビュー所見・対応履歴 | `fm-dev-reviewer` / leader | `docs/plan_20261217_lib_refactoring/50_review_notes.md` | 確定・`ready` 判定確認済み（`PT-04`, `PT-04b`） |
| 利用者向けレビュー案内 | Lv.2 plan leader | `docs/plan_20261217_lib_refactoring/60_review_packet.md` | 完成・SHA-256 記録済み（`PT-05`） |
| 環境宣言 | Lv.2 plan leader | `docs/plan_20261217_lib_refactoring/env_manifest.md` | 完成・全成果物 SHA-256 照合済み（`PT-05`） |
| 進捗管理正本 | Lv.2 plan leader | `docs/plan_20261217_lib_refactoring/90_status.md` | `plan` 完了・`ready` 返却同期済み |

## 依頼中・予定作業（実装工程：共有作業ツリー・排他所有権分離、統合担当: Lv.2 implement leader）

| 作業ID | 作業 / 対象REQ・設計ID・排他範囲 | 担当役 / 子agent実行参照 | 開始条件 | 状況 | 成果・次の条件 |
| --- | --- | --- | --- | --- | --- |
| `ACC-01` | 独立受入判定: `REQ-01`〜`REQ-10` 全 10 件の受入条件・証跡（`E1`/`E3`）・純粋性・互換性独立検証 | `fm-dev-acceptance` / `conversation://2234bbfa-c959-4253-a133-59a009dfc9e1` | `WP-6` 完了 | 完了（`H-30`） | 全 10 REQ `pass`（Critical 0 / Must-fix 0 / Suggest 1 見送り） |
| `REL-01` | 完了処理・引き渡し準備: `docs/architect.md` As-Built 精査・リポジトリ清掃・引き渡し一覧＆AOT 3 `.exe` SHA-256 確認 | `fm-dev-release` / `conversation://3f93e0ec-89fe-4d27-abb4-01d2fd6e9c82` | `ACC-01` 全件 `pass` | 完了（`H-31`） | 全体完了・利用者へ `complete` 返却 |

## REQ の実装・受け入れ

| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `REQ-01` | `agent_wire` 共通プロトコル定数・JSON パラメータリーダ・`configOptions` 解析ユーティリティ集約と純粋性維持 | `D-1901, D-1902` | 今回実装 | `agent_wire` / `agent_acp` / `agent_workbench` 自動テスト・`E3-1`/`E3-3`/`E3-4` 実行と共有利用コード照合 | `E1, E3` | `WP-1A, WP-5A, WP-5B, WP-5C` | `implemented` | `H-11`, `H-25`, `H-26`, `H-27`, `H-28`, `H-30` | `pass` |
| `REQ-02` | `agent_kernel` 3 次元クォータ演算集約と `VfsNamespace`（単一 `dart:io` 境界維持）・`page_types.dart`・`SyscallGate` 責務分割 | `D-1903, D-1904, D-1905` | 今回実装 | `agent_kernel` 単体テスト・`E3-1` 実行と `vfs_namespace.dart` 単一 `dart:io` 境界・分割構造照合 | `E1, E3` | `WP-1B` | `implemented` | `H-13`, `H-14`, `H-30` | `pass` |
| `REQ-03` | `agent_domain` `board_card.dart`（11 型）の `src/board/` 責務別分割と JSON/`copyWith` ボイラープレート整理 | `D-1906, D-1912` | 今回実装 | `agent_domain` 単体・カンバン回帰テスト・`E3-1` 実行と `board_card.dart` 再エクスポート・不変構造照合 | `E1, E3` | `WP-1C, WP-2B` | `implemented` | `H-12`, `H-15`, `H-30` | `pass` |
| `REQ-04` | `agent_drivers` LLM プロバイダ／モデル系統スペック集約、共通 JSON/Gateway 統合、`LlmChatSyscallExecutor`/`GeminiDriver`/`OpenAiDriver` 分解 | `D-1907, D-1908, D-1909` | 今回実装 | `agent_drivers` 全 LLM テスト実行とスペック集約・単一監査ログ終端・ドライバ分割照合 | `E1, E3` | `WP-2A` | `implemented` | `H-16`, `H-17`, `H-30` | `pass` |
| `REQ-05` | `agent_drivers` `JjMainlineMergeOps` 2 分割・`jj` 共通ヘルパ統合・`SysExecClassifier` 分離・Clean Page Strategy 化・`BoardCardMarkdownCodec` 同期化 | `D-1910, D-1911, D-1912` | 今回実装 | `agent_drivers` JJ/Exec/Memory/Board テスト・`E3-2` 実行と分割・Strategy/同期構造照合 | `E1, E3` | `WP-2B` | `implemented` | `H-15`, `H-17`, `H-30` | `pass` |
| `REQ-06` | `WorkspaceTaskLedger`（7,160 行）への `LedgerTransaction` 導入・9 責務分解、`CardMutationValidator` 共通化、`PersonaBoardSyscalls` 依存逆転解消 | `D-1913, D-1914, D-1915` | 今回実装 | `agent_runtime` / `agent_acp` 全カンバン・本流統合・Plan Squash テスト実行と UoW・Facade・依存方向照合 | `E1, E3` | `WP-3A, WP-3B` | `implemented` | `H-19`, `H-20`, `H-21`, `H-30`（`Suggest` 1 件 `ACC-S-01` 見送り記録） | `pass` |
| `REQ-07` | `SyscallCatalog`・`deriveChildSession`・共通 Registry/Queue 導入と `agent_runtime` 実行系・Bootstrap GodClass 群の責務分解 | `D-1916, D-1917, D-1918, D-1919` | 今回実装 | `agent_runtime` 全実行系テスト・`E3-2` 実行と単一カタログ参照・派生設定ビルダー・分割構造照合 | `E1, E3` | `WP-4A, WP-4B` | `implemented` | `H-22`, `H-23`, `H-24`, `H-30` | `pass` |
| `REQ-08` | `AcpServer` 分離と自己登録型 `AcpRpcRouter` 化、RPC ハンドラ分割、`AcpEventMapper` カタログ化、CLI `CliSlashRegistry` 化 | `D-1920, D-1921, D-1922` | 今回実装 | `agent_acp` 全 26 テストファイル（`E3-3`/`E3-5` 含む）実行とルータ／レジストリ／`src/cli/*` 互換パス照合 | `E1, E3` | `WP-5A, WP-5B` | `implemented` | `H-26`, `H-27`, `H-28`, `H-30` | `pass` |
| `REQ-09` | `KanbanAcpBridge` `part` 廃止＋6 コンポーネント分解と `KanbanServer` 宣言的ルートテーブル化 | `D-1923, D-1924` | 今回実装 | `agent_workbench` 全 12 テストファイル・`mise run web:check`・`E3-4`/`E3-5` 実行と `part` 廃止・Facade・制約遵守照合 | `E1, E3` | `WP-5C` | `implemented` | `H-25`, `H-28`, `H-30` | `pass` |
| `REQ-10` | 全 Wave 横断の外部契約・全 12 公開バレル・テスト直接 17 `src/` パス・`E3-1`〜`E3-5` 維持、`mise run check` および単体 AOT 3 `.exe` クリーン `PATH` 稼働合格 | `D-1925`（＋全 Wave 設計ID） | 今回実装 | `mise run check`、`mise run build`、`stage3_architecture_and_purity_test.dart`（単体 AOT & NDJSON 純度含む）全件実行と互換差分照合 | `E1, E3` | `WP-1A〜WP-5C, WP-6` | `implemented` | `H-29`, `H-30`（全 7 パッケージ 1,157 pass、AOT 3 `.exe` 再ビルド＆`stage3` 8/8 pass） | `pass` |

## 履歴

```text
履歴ID / 対象（作業・REQ/WP・文書）: H-01 / PT-01 リファクタリング要求整理・受入条件・検証範囲策定（10_claim.md, 20_app_requirement.md, 30_requirement.md / REQ-01〜REQ-10）
担当 / 実行参照 / 対象版: fm-dev-requirement / conversation://333e4964-2a03-4dbf-a2eb-6f87fbf84c80 / Git HEAD 503ba4c1cba242646ae194ce47cbd29fc98279f6
結果 / 証跡への参照: 完了。leader にて保存 3 文書の実体・REQ-01〜REQ-10 一意性（全 10 件「今回実装」）・未決 A=0 / B=0・.planworks 参照非残存・実コード制約（公開 12 バレル、テスト直接 17 src/ パス、Stage 3 E3-1〜E3-5）との一致を照合済み / docs/plan_20261217_lib_refactoring/10_claim.md, docs/plan_20261217_lib_refactoring/20_app_requirement.md, docs/plan_20261217_lib_refactoring/30_requirement.md:"## 2. 要求一覧（`REQ-01` 〜 `REQ-10`）"
未了・次の引き渡し: なし / PT-02a・PT-02b（fm-dev-architect 分割詳細仕様策定）へ引き渡し

履歴ID / 対象（作業・REQ/WP・文書）: H-02 / PT-02b Wave 3〜5 分割詳細仕様策定（42_spec_wave3_4_runtime_ledger_and_catalog.md, 42_spec_wave5_acp_cli_and_workbench.md / REQ-06〜REQ-10, D-1913〜D-1925）
担当 / 実行参照 / 対象版: fm-dev-architect / conversation://9b661aec-b916-4743-a0ba-8db2238414c1 / Git HEAD 503ba4c1cba242646ae194ce47cbd29fc98279f6
結果 / 証跡への参照: 完了。leader にて保存 2 文書の実体・D-1913〜D-1925 全 13 項目一意定義・ロック階層（L0→L1→L2→L3）と永続化先行/ロック解放後配信・公開 12 バレル＆17 src/ パス互換表・.planworks 非残存を照合済み / docs/plan_20261217_lib_refactoring/42_spec_wave3_4_runtime_ledger_and_catalog.md:"### [D-1913]", docs/plan_20261217_lib_refactoring/42_spec_wave5_acp_cli_and_workbench.md:"### [D-1920]"
未了・次の引き渡し: PT-02a 完了後に PT-02c（40_specification.md 全体統合）へ引き渡し

履歴ID / 対象（作業・REQ/WP・文書）: H-03 / PT-02a Wave 1〜2 分割詳細仕様策定（42_spec_wave1_foundation_wire_kernel_domain.md, 42_spec_wave2_drivers_catalogs_and_splits.md / REQ-01〜REQ-05, D-1901〜D-1912）
担当 / 実行参照 / 対象版: fm-dev-architect / conversation://dcda85b6-142e-42e9-8bee-cd51eb9fce88 / Git HEAD 503ba4c1cba242646ae194ce47cbd29fc98279f6
結果 / 証跡への参照: 完了。leader にて保存 2 文書の実体・D-1901〜D-1912 全 12 項目一意定義・vfs_namespace.dart 単一 dart:io 境界（E3-1）・.planworks 非残存を照合済み（42_spec_wave2 L19-22, L563 の 6 バレル数および common_foundation_test.dart 直接参照 5 パス名の表記ずれを発見したため PT-02c に軽微補正を指示） / docs/plan_20261217_lib_refactoring/42_spec_wave1_foundation_wire_kernel_domain.md:"### [D-1901]", docs/plan_20261217_lib_refactoring/42_spec_wave2_drivers_catalogs_and_splits.md:"### [D-1907]"
未了・次の引き渡し: PT-02c（40_specification.md 全体統合＋42_spec_wave2 該当 2 箇所の実パス名補正）へ引き渡し

履歴ID / 対象（作業・REQ/WP・文書）: H-04 / PT-02c 全体統合設計書策定および Wave 2 実コードパス表記整合（40_specification.md, 42_spec_wave2_drivers_catalogs_and_splits.md / REQ-01〜REQ-10, D-1901〜D-1925）
担当 / 実行参照 / 対象版: fm-dev-architect / conversation://dcda85b6-142e-42e9-8bee-cd51eb9fce88 / Git HEAD 503ba4c1cba242646ae194ce47cbd29fc98279f6
結果 / 証跡への参照: 完了。leader にて 40_specification.md（15,234 bytes < 15 KB）の全 REQ×D-1901〜D-1925 一意対応・横断ロック/純粋性/失敗時原則および 42_spec_wave2 の 6 公開バレル・common_foundation_test.dart 直接参照 5 パス一致を照合済み / docs/plan_20261217_lib_refactoring/40_specification.md:"## 2. 安定設計 ID マップ（`[D-1901]` 〜 `[D-1925]` 全 25 件）"
未了・次の引き渡し: なし / PT-03（fm-dev-taskplanner による 41_work_packages.md ワークパッケージ分解）へ引き渡し

履歴ID / 対象（作業・REQ/WP・文書）: H-05 / PT-03 Wave 1〜5 ワークパッケージ分解・排他ファイル所有権・段階検証計画策定（41_work_packages.md / WP-1A〜WP-6 全 13 WP）
担当 / 実行参照 / 対象版: fm-dev-taskplanner / conversation://9ea5f5dd-42d2-45b7-a6c0-f4cd7ddf64b3 / Git HEAD 503ba4c1cba242646ae194ce47cbd29fc98279f6
結果 / 証跡への参照: 完了。leader にて保存実体・REQ-01〜REQ-10 × D-1901〜D-1925 × WP-1A〜WP-6 完全対応・並列 Wave（Wave 1: 3 並列、Wave 2: 2 並列、Wave 5: 3 並列）間の編集対象ファイル重複 0 件・WP-6 における mise run check → mise run build → stage3_architecture_and_purity_test.dart 順序・.planworks 非残存を照合済み / docs/plan_20261217_lib_refactoring/41_work_packages.md:"## 2. WP 依存関係 DAG と Wave 構成概要"
未了・次の引き渡し: なし / PT-04（fm-dev-reviewer による独立計画レビューと 50_review_notes.md 作成）へ引き渡し

履歴ID / 対象（作業・REQ/WP・文書）: H-06 / PT-04 初回独立計画準備完了レビュー（50_review_notes.md / RV-001〜RV-006）
担当 / 実行参照 / 対象版: fm-dev-reviewer / conversation://b1f2cbd1-fbf3-4086-aa2f-52159d299805 / Git HEAD 503ba4c1cba242646ae194ce47cbd29fc98279f6・初回計画版 r1 候補
結果 / 証跡への参照: 完了（初回判定 not_ready: Critical 0 件 / Must-fix 3 件［RV-001〜RV-003］ / Suggest 3 件［RV-004〜RV-006］ / 未確認 0 件）。通常モード規律（workflow-contract.md「Must-fix と Suggest が混在する場合は Must-fix だけを修正し、残った Suggest は見送りとして記録して終了」）に従い、Must-fix 3 件（RV-001: [D-1906]/WP-1C/40 の BoardCardState・BoardStateMachine・62引数 copyWith 実コード一致、RV-002: [D-1912] の schemaVersion:1＋実在40キー・assigned_reasoning_effort クォート・Discussion Timeline・decode/redactCard シグネチャ一致、RV-003: [D-1902] WireJsonParamsReader の AcpRpcParams 上位互換契約一致）を修正対象として採用し、Suggest 3 件（RV-004〜RV-006）は見送りとして 50_review_notes.md に記録保持（ゲート外）とする / docs/plan_20261217_lib_refactoring/50_review_notes.md:"### 1.2 総合準備完了判定と重点観点の確認結果サマリ"
未了・次の引き渡し: PT-02d（fm-dev-architect）および PT-03b（fm-dev-taskplanner）へ限定差分改訂を排他並列委譲し、完了後に PT-04b（fm-dev-reviewer）で独立差分再確認を実施

履歴ID / 対象（作業・REQ/WP・文書）: H-07 / PT-02d Must-fix RV-001〜RV-003 に対する設計書限定差分改訂（40_specification.md, 42_spec_wave1_foundation_wire_kernel_domain.md, 42_spec_wave2_drivers_catalogs_and_splits.md）
担当 / 実行参照 / 対象版: fm-dev-architect / conversation://dcda85b6-142e-42e9-8bee-cd51eb9fce88 / Git HEAD 503ba4c1cba242646ae194ce47cbd29fc98279f6
結果 / 証跡への参照: 完了。leader にて [D-1902] WireJsonParamsReader の AcpRpcParams 上位互換化、[D-1906]/40 の BoardCard 46 永続項目・20 clear* copyWith・BoardStateMachine 実仕様整合、[D-1912] の schemaVersion:1＋実在43フロントマターキー順序・クォート・Discussion Timeline・decode/redactCard 実シグネチャ整合、旧誤記トークン 0 件、40_specification.md 15,243 bytes (<15KB) を照合済み / docs/plan_20261217_lib_refactoring/42_spec_wave1_foundation_wire_kernel_domain.md:"### [D-1902]", docs/plan_20261217_lib_refactoring/42_spec_wave2_drivers_catalogs_and_splits.md:"### [D-1912]"
未了・次の引き渡し: PT-03b と合流して PT-04b（fm-dev-reviewer 独立差分再確認）へ引き渡し

履歴ID / 対象（作業・REQ/WP・文書）: H-08 / PT-03b Must-fix RV-001〜RV-003 に対するワークパッケージ記述の限定差分同期（41_work_packages.md）
担当 / 実行参照 / 対象版: fm-dev-taskplanner / conversation://9ea5f5dd-42d2-45b7-a6c0-f4cd7ddf64b3 / Git HEAD 503ba4c1cba242646ae194ce47cbd29fc98279f6
結果 / 証跡への参照: 完了。leader にて WP-1A / WP-1C / WP-2B / WP-5A の記述同期および旧誤記トークン 0 件・排他ファイル所有権不変を照合済み / docs/plan_20261217_lib_refactoring/41_work_packages.md:"#### `WP-1C`"
未了・次の引き渡し: PT-04b（fm-dev-reviewer 独立差分再確認）へ引き渡し

履歴ID / 対象（作業・REQ/WP・文書）: H-09 / PT-04b RV-001〜RV-003 解消の独立差分再確認（50_review_notes.md §2・§3）
担当 / 実行参照 / 対象版: fm-dev-reviewer / conversation://b1f2cbd1-fbf3-4086-aa2f-52159d299805 / Git HEAD 503ba4c1cba242646ae194ce47cbd29fc98279f6・初回計画版 r1
結果 / 証跡への参照: 完了（最終総合準備完了判定 ready: 未解消 Critical 0 件 / 未解消 Must-fix 0 件［RV-001〜RV-003 全 3 件実コード突合解消確認済み］ / 新規指摘 0 件 / 未確認 0 件 / 見送り保持 Suggest 3 件［RV-004〜RV-006 通常モードゲート外］）。無変更 6 文書・無変更設計項目・並列 WP 排他所有権・E3-1〜E3-5 適合の保持妥当性も独立確認済み / docs/plan_20261217_lib_refactoring/50_review_notes.md:"## 3. 独立差分再確認記録（`PT-04b`）"
未了・次の引き渡し: PT-05（Lv.2 plan leader 最終整備・ready 返却）へ引き渡し

履歴ID / 対象（作業・REQ/WP・文書）: H-10 / PT-05 計画最終整備・環境宣言 SHA-256 記録・プラン索引同期・一時領域清掃・ready 返却（60_review_packet.md, env_manifest.md, 90_status.md, docs/plan_index.md）
担当 / 実行参照 / 対象版: Lv.2 plan leader / conversation://a4bf95e6-2c5a-467e-b30e-b42ebeab63c4 / Git HEAD 503ba4c1cba242646ae194ce47cbd29fc98279f6
結果 / 証跡への参照: 完了。60_review_packet.md 作成、env_manifest.md へ全 11 計画文書 SHA-256 記録、.planworks/ 完全削除（残留 0 件）、packages/**・misc/skills/** 未変更（差分 0 件）、docs/plan_index.md 同期、未回収・稼働中 subagent 0 件を確認の上、初回計画版 r1 を ready 確定 / docs/plan_20261217_lib_refactoring/60_review_packet.md, docs/plan_20261217_lib_refactoring/env_manifest.md
未了・次の引き渡し: なし / 利用者へ ready を返却（次工程: fm-dev-implement にて Wave 1［WP-1A, WP-1B, WP-1C 3 並列］から実装開始可能）

履歴ID / 対象（作業・REQ/WP・文書）: H-11 / WP-1A agent_wire プロトコル定数・WireConfigOptionsSnapshot・WireJsonParamsReader 集約（REQ-01, REQ-10 / D-1901, D-1902）
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://5856d687-35f5-4ea4-9b0d-68905deb8230 / r1（基準 503ba4c1 + WP-1A 排他差分）
結果 / 証跡への参照: 完了（implemented）。packages/agent_wire/lib/src/{acp_protocol_constants,wire_config_options,wire_json_params_reader}.dart 新設・agent_wire.dart 公開・新規 3 テスト追加。dart analyze packages/agent_wire 0 issues、dart test packages/agent_wire/test 48/48 pass、dart:io/外部 package:/stdout 参照 0 件 / packages/agent_wire/lib/src/wire_json_params_reader.dart:"factory WireJsonParamsReader.jsonRpc("
未了・次の引き渡し: WP-1B / WP-1C 完了合流後に Wave 1 節目検証ゲートを実施

履歴ID / 対象（作業・REQ/WP・文書）: H-12 / WP-1C agent_domain board_card.dart 6 分割・copyWith 整理・BoardStateMachine パイプライン化（REQ-03, REQ-10 / D-1906, D-1912 定数）
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://fb0dd131-effd-48c9-8c52-84b586e099c8 / r1（基準 503ba4c1 + WP-1C 排他差分）
結果 / 証跡への参照: 完了（implemented）。packages/agent_domain/lib/src/board/ 配下 6 モジュール分割・board_card.dart 純バレル化・derivedJsonKeys/markdownBodyJsonKeys 公開・新規テスト追加。dart analyze packages/agent_domain 0 issues、dart test packages/agent_domain/test 58/58 pass、dart:io 等禁止パターン 0 件 / packages/agent_domain/lib/src/board/board_card_model.dart:"static const Set<String> derivedJsonKeys"
未了・次の引き渡し: WP-1B 完了合流後に Wave 1 節目検証ゲートを実施、Wave 2 WP-2B へキー定数引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: H-13 / WP-1B agent_kernel クォータ集約・page_types 3 分割・VfsNamespace 単一 dart:io 分離・SyscallGate 3 分割（REQ-02, REQ-10 / D-1903〜D-1905）
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://eb37f5e5-d5d3-4f2a-9401-2247221dc069 / r1（基準 503ba4c1 + WP-1B 排他差分）
結果 / 証跡への参照: 完了（implemented）。quota.dart 集約、memory/{canonical_turns,page_table,memory_segments,context_page_directory_formatter}.dart・vfs/{vfs_path_normalizer,vfs_subpath_acl}.dart・syscall_{contracts,policy_pipeline}.dart 新設、新規 4 テスト追加。dart analyze packages/agent_kernel 0 issues、dart test packages/agent_kernel/test 174/174 pass、agent_kernel/lib/ 内 dart:io は vfs_namespace.dart 1 本のみ / packages/agent_kernel/lib/src/syscall_policy_pipeline.dart:"final class SyscallPolicyPipeline"
未了・次の引き渡し: Wave 1 合流ゲートへ引き渡し

履歴ID / 対象（作業・REQ/WP・文書）: H-14 / Wave 1 合流検証ゲート（WP-1A / WP-1B / WP-1C 排他境界照合＋全 7 パッケージ静的解析・Wave 1 テスト・Stage 3 E3）
担当 / 実行参照 / 対象版: Lv.2 implement leader / conversation://a4bf95e6-2c5a-467e-b30e-b42ebeab63c4 / r1（Wave 1 統合作業ツリー）
結果 / 証跡への参照: 合格。git status --short 排他逸脱 0 件、mise run analyze 0 issues（全 7 パッケージ）、mise run web:check OK（563279 bytes, LF）、agent_wire/agent_kernel/agent_domain 全 280 テスト pass、Stage 3 E3-1〜E3-5 5/5 pass
未了・次の引き渡し: Wave 2（WP-2A / WP-2B 2 並列）へ解放済み

履歴ID / 対象（作業・REQ/WP・文書）: H-15 / WP-2B agent_drivers 非 LLM 系分割（JJ 2 分割＆共通ヘルパ・Exec/PageIn/Skill/Session 分割・BoardCardFrontmatterSchema 同期 / REQ-05, REQ-03, REQ-10 / D-1910〜D-1912）
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://40650918-ca61-4fc6-98d5-918bdd645a9d / r1（Wave 1 統合後 + WP-2B 排他差分）
結果 / 証跡への参照: 完了（implemented）。既存 18 本更新・新規 13 本作成・新規テスト 3 本追加。scoped dart analyze 0 issues、非 LLM 17 テスト 123/123 pass、Stage 3 E3 5/5 pass、jj_driver.dart 単一 final AsyncMutex _mutex 維持 / packages/agent_drivers/lib/src/board/board_card_frontmatter_schema.dart:"assertCompleteSchemaCoverage"
未了・次の引き渡し: WP-2A 完了合流後に Wave 2 節目検証ゲートを実施

履歴ID / 対象（作業・REQ/WP・文書）: H-16 / WP-2A agent_drivers LLM 戦略・モデル系統カタログ・共通 JSON/Gateway 統合・3 大 LLM コンポーネント分解（REQ-04, REQ-10 / D-1907〜D-1909）
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://993451eb-82e3-4b12-8bbf-6481f4ac20ad / r1（Wave 1 統合後 + WP-2A 排他差分）
結果 / 証跡への参照: 完了（implemented）。既存 16 本更新・新規 11 本作成・新規テスト 5 本追加。scoped dart analyze 0 issues、LLM 16 テスト 131/131 pass、stdout 参照 0 件、logLlmIo 単一終端化（_emitTerminalLlmIoAudit）確認 / packages/agent_drivers/lib/src/llm/model_family_catalog.dart:"abstract final class ModelFamilyCatalog"
未了・次の引き渡し: Wave 2 合流ゲートへ引き渡し

履歴ID / 対象（作業・REQ/WP・文書）: H-17 / Wave 2 合流検証ゲート（WP-2A / WP-2B 統合・全 7 パッケージ静的解析・agent_drivers 全 354 テスト・Stage 3 E3）
担当 / 実行参照 / 対象版: Lv.2 implement leader / conversation://a4bf95e6-2c5a-467e-b30e-b42ebeab63c4 / r1（Wave 2 統合作業ツリー）
結果 / 証跡への参照: 合格。mise run analyze 0 issues（全 7 パッケージ）、mise run web:check OK、packages/agent_drivers/test 全 52 ファイル 354/354 pass（0 fail / 0 skip）、Stage 3 E3-1〜E3-5 5/5 pass
未了・次の引き渡し: Wave 3 第 1 段階 WP-3A へ解放済み

履歴ID / 対象（作業・REQ/WP・文書）: H-18 / WP-3A WorkspaceTaskLedger 7,160 行 UoW 化・9 サービス分解（REQ-06, REQ-10 / D-1913, D-1914, D-1915 基盤）— 途中中断
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://bf4eee77-83ef-4421-921b-db6a98712b30 / r1（Wave 2 統合後 + WP-3A 途中差分）
結果 / 証跡への参照: 中断（RESOURCE_EXHAUSTED code 429: Individual quota reached により subagent 停止）。保存済み途中成果（計 17 ファイル、無破損でディスク保全済み）: 新規 15 本全件（packages/agent_runtime/lib/src/board/{board_events,board_ledger_models,in_memory_board_card_store,ledger_state_store,board_dag_inspector,card_validation_policy,card_crud_service,board_restore_reconciler,stacked_cascade_service,card_governance_service,card_deletion_archive_service,card_mainline_integration_service,plan_squash_service,persona_directory_router,card_resume_target_resolver}.dart）および更新 2 本（actor_session_manager.dart, persona_board_syscalls.dart）。
未了・次の引き渡し: WP-3A 残作業（workspace_task_ledger.dart の Facade 化、agent_runtime.dart 更新、ledger_transaction_and_validator_test.dart 作成、agent_runtime/agent_acp analyze & test・E3 確認）→ WP-3B → Wave 4 → Wave 5 → WP-6 → 独立受入 ACC-01 → 完了処理 REL-01。クォータ回復またはモデル切替後に fm-dev-process で再開可能。

履歴ID / 対象（作業・REQ/WP・文書）: H-19 / WP-3A 継続実装完了（WorkspaceTaskLedger 7,160 行→約 530 行 Facade 化・9 サービス分解・LedgerTransaction・CardMutationValidator・逆依存除去 / REQ-06, REQ-10 / D-1913, D-1914）
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://86841c94-d444-4f26-8d91-05158df6a2ee / r1（Wave 2 統合後 + WP-3A 排他差分）
結果 / 証跡への参照: 完了（implemented）。既存 4 本更新・新規 15 本・新規テスト 1 本（ledger_transaction_and_validator_test.dart 15 テスト）。dart analyze packages/agent_runtime packages/agent_acp 0 issues、dart test -j 4 packages/agent_runtime/test 227/227 pass、Stage 3 E3 5/5 pass、_cardMutex 単一宣言（ledger_state_store.dart:60）・逆方向 import 0 件・stdout 参照 0 件 / packages/agent_runtime/lib/src/board/workspace_task_ledger.dart, packages/agent_runtime/lib/src/board/ledger_state_store.dart
未了・次の引き渡し: WP-3B（persona_board_syscalls 3 分割・BoardCoordinator 遷移パイプライン＆監査統合・BoardEventBusRunner 3 ランナー分離）へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: H-20 / WP-3B persona_board_syscalls 3 分割・BoardCoordinator 遷移パイプライン＆AuditedApprovalExecutor 統合・BoardEventBusRunner 3 ランナー分離（REQ-06, REQ-10 / D-1915）
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://38ed2792-0130-4552-9fb2-f2468c180907 / r1（WP-3A 統合後 + WP-3B 排他差分）
結果 / 証跡への参照: 完了（implemented）。既存 6 本更新・新規 7 本・新規テスト 1 本（board_transition_pipeline_and_approval_audit_test.dart 10 テスト）。dart analyze packages/agent_runtime packages/agent_acp 0 issues、dart test -j 4 packages/agent_runtime/test 237/237 pass、Stage 3 E3 5/5 pass、5 経路監査単一集約・逆方向 import 0 件・stdout 0 件 / packages/agent_runtime/lib/src/board/audited_approval_executor.dart, packages/agent_runtime/lib/src/board/board_transition_pipeline.dart
未了・次の引き渡し: Wave 3 合流検証ゲートへ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: H-21 / Wave 3 合流検証ゲート（WP-3A / WP-3B 統合・全 7 パッケージ静的解析・web:check・全テスト・Stage 3 E3）
担当 / 実行参照 / 対象版: Lv.2 implement leader / conversation://a4bf95e6-2c5a-467e-b30e-b42ebeab63c4 / r1（Wave 3 統合作業ツリー）
結果 / 証跡への参照: 合格。mise run analyze 0 issues（全 7 パッケージ）、mise run web:check OK（563279 bytes, LF）、mise run test 全 7 パッケージ 1,114 テスト中 1,111 pass＋高並列負荷タイムアウト 3 ファイルを -j 2 再実行で 16/16 pass（全件 pass、Stage 3 E3-1〜E3-5 含む）
未了・次の引き渡し: Wave 4 第 1 段階 WP-4A へ解放済み

履歴ID / 対象（作業・REQ/WP・文書）: H-22 / WP-4A SyscallCatalog & SyscallAccessGuard・deriveChildSession・共通 Registry/Queue 導入（REQ-07, REQ-10 / D-1916, D-1917）
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://d1283405-817a-4ee5-9ab3-1a94db3f92a5 / r1（Wave 3 統合後 + WP-4A 排他差分）
結果 / 証跡への参照: 完了（implemented）。既存 10 本更新・新規 5 本・新規テスト 2 本（14 テスト）。dart analyze packages/agent_runtime packages/agent_acp 0 issues、dart test -j 4 packages/agent_runtime/test 251/251 pass、Stage 3 E3 5/5 pass、単一カタログ導出・宣言的ガード統一・stdout 0 件確認 / packages/agent_runtime/lib/src/syscalls/syscall_catalog.dart, packages/agent_runtime/lib/src/common/workspace_scoped_registry.dart
未了・次の引き渡し: WP-4B（agent_runtime 実行系・Bootstrap・Worker・Growth・ProcessRunner 分解）へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: H-23 / WP-4B agent_runtime 実行系・Bootstrap・Worker・Growth・ProcessRunner（LeadAgent）責務分解（REQ-07, REQ-10 / D-1918, D-1919）
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://44c717fb-1fe4-4b40-a1a1-bc147e1fd397 / r1（WP-4A 統合後 + WP-4B 排他差分）
結果 / 証跡への参照: 完了（implemented）。既存 11 本更新・新規 13 本・新規テスト 1 本（runtime_execution_splits_test.dart 10 テスト）。dart analyze packages/agent_runtime packages/agent_acp 0 issues、dart test packages/agent_runtime/test 全 261 pass（うち 1 件 -j 4 競合タイムアウトは単独再実行 3/3 pass）、Stage 3 E3 5/5 pass、child_isolate_bootstrap.dart / sub_agent_worker.dart 無変更・src/process_runner.dart 互換維持 / packages/agent_runtime/lib/src/process_runner.dart, packages/agent_runtime/lib/src/bootstrap/bootstrap_driver_wiring.dart
未了・次の引き渡し: Wave 4 合流検証ゲートへ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: H-24 / Wave 4 合流検証ゲート（WP-4A / WP-4B 統合・全 7 パッケージ静的解析・web:check・全テスト・Stage 3 E3）
担当 / 実行参照 / 対象版: Lv.2 implement leader / conversation://a4bf95e6-2c5a-467e-b30e-b42ebeab63c4 / r1（Wave 4 統合作業ツリー）
結果 / 証跡への参照: 合格。mise run analyze 0 issues（全 7 パッケージ）、mise run web:check OK（563279 bytes, LF）、Stage 3 E3-1〜E3-5 5/5 pass、全 7 パッケージ dart test -j 4 1,138/1,138 pass（exit 0）
未了・次の引き渡し: Wave 5（WP-5A / WP-5B / WP-5C 3 並列・排他所有権分離）へ一斉解放済み

履歴ID / 対象（作業・REQ/WP・文書）: H-25 / WP-5C agent_workbench KanbanAcpBridge part 廃止＋6 分解・KanbanServer 50 ルート KanbanApiRouter 化（REQ-09, REQ-01, REQ-10 / D-1923, D-1924）
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://e276e2be-e99f-44ba-aa62-525437314000 / r1（Wave 4 統合後 + WP-5C 排他差分）
結果 / 証跡への参照: 完了（implemented）。既存 2 本更新・1 本削除（kanban_acp_bridge_renewal.dart）・新規 13 本・新規テスト 1 本。dart analyze packages/agent_workbench 0 issues、mise run web:check OK、dart test -j 2 packages/agent_workbench/test 96/96 pass、part/part of 0 件・kanban_ui_* 単一・loopbackIPv4 保持・禁止語 0 件 / packages/agent_workbench/lib/src/kanban_acp_bridge.dart, packages/agent_workbench/lib/src/server/kanban_api_router.dart
未了・次の引き渡し: WP-5A / WP-5B 完了合流後に Wave 5 節目検証ゲートを実施

履歴ID / 対象（作業・REQ/WP・文書）: H-26 / WP-5B agent_acp CLI CliSlashRegistry・CliArgsCursor・CliTurnExecutor 導入とコマンド分割（REQ-08, REQ-01, REQ-10 / D-1922）
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://06fb15d7-9a96-4e83-9fd5-bfaffa662d66 / r1（Wave 4 統合後 + WP-5B 排他差分）
結果 / 証跡への参照: 完了（implemented）。既存 5 本更新・新規 10 本（すべて lib/src/cli/ 配下）・新規テスト 1 本（8 ケース）。scoped dart analyze 0 issues、CLI 全 11 テスト 78/78 pass、Stage 3 E3 5/5 pass、テスト直接参照 7 パス＆E3-5 必須 4 ファイル維持・禁止語 0 件 / packages/agent_acp/lib/src/cli/cli_slash_registry.dart, packages/agent_acp/lib/src/cli/cli_args_cursor.dart
未了・次の引き渡し: WP-5A 完了合流後に Wave 5 節目検証ゲートを実施

履歴ID / 対象（作業・REQ/WP・文書）: H-27 / WP-5A agent_acp Server 4 分離・役割別 Host IF・AcpRpcRouter・3 大 RPC ハンドラ分割・AcpSyscallDescriptor 化（REQ-08, REQ-01, REQ-10 / D-1920, D-1921）
担当 / 実行参照 / 対象版: fm-dev-develop / conversation://15caf02b-5e39-41ff-ad0b-79e74cdaf2ac / r1（Wave 4 統合後 + WP-5A 排他差分）
結果 / 証跡への参照: 完了（implemented）。既存 11 本更新・新規 17 本・新規テスト 1 本。scoped dart analyze 0 issues、Server 全 10 テスト 57/57 pass、55 分岐 switch / _DeferredAcpObserverHook 消滅・stdout 0 件・AcpMethods/WireJsonParamsReader/CardMutationValidator/kAcpSyscallCatalog 統合確認 / packages/agent_acp/lib/src/server/acp_rpc_router.dart, packages/agent_acp/lib/src/acp_syscall_catalog.dart
未了・次の引き渡し: Wave 5 合流検証ゲートへ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: H-28 / Wave 5 合流検証ゲート（WP-5A / WP-5B / WP-5C 3 並列統合・全 7 パッケージ静的解析・web:check・Stage 3 E3）
担当 / 実行参照 / 対象版: Lv.2 implement leader / conversation://a4bf95e6-2c5a-467e-b30e-b42ebeab63c4 / r1（Wave 5 統合作業ツリー）
結果 / 証跡への参照: 合格。mise run analyze 0 issues（全 7 パッケージ、2.33s）、mise run web:check OK（563279 bytes, LF）、Stage 3 E3-1〜E3-5 5/5 pass
未了・次の引き渡し: 最終統合ゲート WP-6（docs/architect.md 同期・全 7 パッケージテスト・AOT 3 .exe 再ビルド・クリーン PATH & NDJSON 純度検証・互換マトリクス照合）へ解放済み

履歴ID / 対象（作業・REQ/WP・文書）: H-29 / WP-6 最終統合検証・Windows AOT 3 .exe 再ビルド・クリーン PATH & NDJSON 純度検証・docs/architect.md As-Built 同期（REQ-10 / D-1925）
担当 / 実行参照 / 対象版: fm-dev-develop & fm-dev-tester / conversation://8248a4c3-85f0-4c78-bc21-5aaf1b2f7cab / r1（Wave 1〜5 統合作業ツリー + WP-6）
結果 / 証跡への参照: 完了（implemented）。docs/architect.md §1 As-Built 同期完了、mise run analyze 0 issues（1.51s）、mise run web:check OK、全 7 パッケージ 1,157 テスト全件 pass（-j 4 1,156 pass + 競合タイムアウト 1 ファイル -j 2 再実行 3/3 pass）、mise run build exit 0（agent_os_daemon.exe 13,303,296B / acp_cli_client.exe 8,175,104B / acp_kanban_app.exe 8,087,552B 再生成）、stage3_architecture_and_purity_test.dart 8/8 pass（E3-1〜E3-5 + AOT 3 バイナリ単体起動＆NDJSON 純度）、最新 AOT 配置状態で agent_acp/agent_workbench 262/262 pass、公開 12 バレル欠落 0・パッケージ間 lib/src 参照 0・テスト直接 17 src/ パス欠落 0・既存 151 テスト変更 0・web/** 変更 0 / docs/architect.md, build/agent_os_daemon.exe, build/acp_cli_client.exe, build/acp_kanban_app.exe
未了・次の引き渡し: 独立受入判定 ACC-01（fm-dev-acceptance / conversation://2234bbfa-c959-4253-a133-59a009dfc9e1）へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: H-30 / ACC-01 独立受け入れ判定（REQ-01〜REQ-10 全 10 件）
担当 / 実行参照 / 対象版: fm-dev-acceptance / conversation://2234bbfa-c959-4253-a133-59a009dfc9e1 / r1（基準 503ba4c1 + Wave 1〜5 & WP-6 統合作業ツリー）
結果 / 証跡への参照: 全 10 件 pass（Critical 0 / Must-fix 0 / Suggest 1 件［ACC-S-01: task_decomposition_service.dart & bootstrap_config.dart の persona_directory_router.dart 直接 import 揃えは通常モード見送り］）。独立実行 E1: mise run analyze 0 issues (1.52s)、mise run web:check OK、stage3_architecture_and_purity_test.dart 8/8 pass、470/470 テスト pass＋H-29 全 1,157 テスト整合・既存 151 テスト非改変・公開 12 バレル＆17 src/ パス・build/*.exe 3 本・docs/architect.md 同期を確認
未了・次の引き渡し: 完了処理 REL-01（fm-dev-release）へ引き渡し済み

履歴ID / 対象（作業・REQ/WP・文書）: H-31 / REL-01 完了処理・As-Built 文書精査・リポジトリ清掃・引き渡し一覧確定
担当 / 実行参照 / 対象版: fm-dev-release / conversation://3f93e0ec-89fe-4d27-abb4-01d2fd6e9c82 / r1（H-30 受入済み作業ツリー）
結果 / 証跡への参照: 完了。docs/architect.md §1 計画経緯混入 0 件確認＆2 箇所の表記揺れ補正（syscall_contracts.dart / persona_directory_router.dart）、空 .planworks/ 削除確認、一時ファイル残留 0 件確認、変更 7 パッケージ・新規テスト 24 本・AOT 3 .exe SHA-256（agent_os_daemon.exe 797BA3D0... / acp_cli_client.exe 9306D179... / acp_kanban_app.exe B1BE595E...）を引き渡し成果物として確定（git commit/push は対象外）
未了・次の引き渡し: なし（90_status.md state: done・docs/plan_index.md 同期後、利用者へ complete 返却）
```
