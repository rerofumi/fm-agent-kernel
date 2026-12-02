# 41_work_packages — ワークパッケージ分解・依存関係・排他所有権・段階検証計画

- 対象プラン: `docs/plan_20261202_refactoring`（Full 区分）
- 基準ソース版: Git HEAD `d7f0417c54f74dde9152847a9992e303132519c9`（Phase 1 完了コミット `a7366d1` 反映済み）
- 参照する要求・設計正本（判断規則・受入条件の唯一の正本）:
  - 利用場面・対象外境界: [20_app_requirement.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/20_app_requirement.md)
  - 要求・受入条件・検証上限（`REQ-01`〜`REQ-10`, 合意 `B-01`〜`B-04`）: [30_requirement.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/30_requirement.md)
  - 全体 7 パッケージ構成・優先順位規則（§3）・副作用とロック階層（§4）・段階移行整合性（§5）: [40_specification.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/40_specification.md)
  - Phase 2 詳細仕様（`[D-1301]`〜`[D-1315]`）: [42_spec_phase2_core_and_splits.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/42_spec_phase2_core_and_splits.md)
  - Phase 3 詳細仕様（`[D-1316]`〜`[D-1323]`）: [42_spec_phase3_packages_and_ledger.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/42_spec_phase3_packages_and_ledger.md)
  - Phase 4 詳細仕様（`[D-1324]`〜`[D-1328]`）: [42_spec_phase4_cli_ui_and_tests.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/42_spec_phase4_cli_ui_and_tests.md)

> **正本参照規律**: モデル／推論強度／環境設定／スキル探索／MCP／Hook の優先順位規則は [40_specification.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/40_specification.md) §3、事前検証・`SyscallGate` パイプライン・台帳永続化順序・非再入 `AsyncMutex` ロック階層（Level 1 → Level 2 → Level 3）は [40_specification.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/40_specification.md) §4、各モジュールの詳細 IF は各 `42_spec_*.md` の `[D-1301]`〜`[D-1328]` を唯一の正本とする。本文書では判断規則を独自表現で再定義せず、作業範囲・依存順序・排他所有権・完了確認手順のみを規定する。

---

## 1. 実行体制・担当専門役と統制ルール

| 役割 | 担当主体 | 本プランでの責務範囲 |
| --- | --- | --- |
| 実装工程オーケストレーション・統合照合 | Lv.2 `fm-dev-implement` leader | 各 WP の起動判断、並列実行時の作業場所分離または共有ツリー排他範囲の宣言、返却差分の基準版照合、各 Phase 境界ゲート確認、[90_status.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/90_status.md) の継続更新 |
| 実装・単体／パッケージ回帰確認（`WP-1`〜`WP-12`） | Lv.3 `fm-dev-develop` | 割り当てられた WP の排他編集範囲の実装、既存・新規テスト更新、対象範囲の `dart analyze` / `dart test` 実行確認と自己確認証跡の返却（自己受入は行わない） |
| 最終独立統合・AOT 3 バイナリ検証（`WP-13`） | Lv.3 `fm-dev-tester` | 全実装 WP 完了後の成果版に対する独立ビルド（`mise run build` 先行）・全 7 パッケージ静的解析・全自動テスト・Web アセット同期検査・クリーン `PATH` 下での AOT 3 `.exe` 単体起動＆NDJSON 純度検証（`B-04` 上限） |
| 独立受入判定 | Lv.3 `fm-dev-acceptance` | `WP-13` 完了後、[30_requirement.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/30_requirement.md) の `REQ-01`〜`REQ-10` 受入条件と証跡・実コード（`E1` + `E3`）を read-only で独立照合し `Acceptance` 判定を返却 |
| 完了処理・現行文書確定 | Lv.3 `fm-dev-release` | 全 REQ 受入合格後の as-built 整合確認・引き渡し整理（未承認の外部公開・配布は行わない） |

---

## 2. 要求（`REQ-01`〜`REQ-10`）× 設計 ID（`[D-1301]`〜`[D-1328]`）× WP 完全対応マトリクス

以下の表は `REQ-01`〜`REQ-10` 全 10 件および `[D-1301]`〜`[D-1328]` 全 28 件の対応を漏れなく定義する（[90_status.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/90_status.md) の「REQ の実装・受け入れ」表 `WP` 列へそのまま転記可能）。

| REQ ID | 対象設計 ID（全 28 件） | 実装担当 WP（`fm-dev-develop`） | 独立統合検証 WP（`fm-dev-tester`） | `90_status.md` 「WP」列転記値 |
| --- | --- | --- | --- | --- |
| `REQ-01` | `[D-1301]`, `[D-1302]`, `[D-1303]` | `WP-4` | `WP-13` | `WP-4, WP-13` |
| `REQ-02` | `[D-1304]`, `[D-1305]`, `[D-1306]` | `WP-2`（ドライバ・`OllamaMetadataClient` 本体）, `WP-4`（`LlmRuntimeFactory` 共有結線） | `WP-13` | `WP-2, WP-4, WP-13` |
| `REQ-03` | `[D-1307]`, `[D-1308]`, `[D-1309]`, `[D-1310]` | `WP-1`（`[D-1309]`, `[D-1310]`）, `WP-3`（`[D-1307]` ドライバ側, `[D-1308]`）, `WP-5`（`[D-1307]` ランタイム側） | `WP-13` | `WP-1, WP-3, WP-5, WP-13` |
| `REQ-04` | `[D-1311]`, `[D-1312]`, `[D-1313]` | `WP-5`（`[D-1312]`, `[D-1313]`）, `WP-6`（`[D-1311]`） | `WP-13` | `WP-5, WP-6, WP-13` |
| `REQ-05` | `[D-1314]`, `[D-1315]` | `WP-1`（`[D-1314]` Ring 0 リーダ, `[D-1315]` サブ IF 3 組統合・同期 API 削除・テスト更新）, `WP-3`（`[D-1314]` ドライバ適用）, `WP-5`（`[D-1314]` ランタイム適用, `[D-1315]` `sys_proc_control` 削除）, `WP-6`（`[D-1314]` `AcpRpcParams` 導入・適用） | `WP-13` | `WP-1, WP-3, WP-5, WP-6, WP-13` |
| `REQ-06` | `[D-1316]`, `[D-1317]` | `WP-7` | `WP-13` | `WP-7, WP-13` |
| `REQ-07` | `[D-1318]`, `[D-1319]` | `WP-8` | `WP-13` | `WP-8, WP-13` |
| `REQ-08` | `[D-1320]`, `[D-1321]`, `[D-1322]`, `[D-1323]` | `WP-9`（`[D-1320]`, `[D-1321]`, `[D-1322]`）, `WP-10`（`[D-1323]`） | `WP-13` | `WP-9, WP-10, WP-13` |
| `REQ-09` | `[D-1324]`, `[D-1325]`, `[D-1326]` | `WP-11` | `WP-13` | `WP-11, WP-13` |
| `REQ-10` | `[D-1327]`, `[D-1328]` | `WP-12`（`[D-1327]`, `[D-1328]` ハーネス・`safeDeleteDir`・7 パッケージ文書/純度テスト最終化） | `WP-13`（`[D-1328]` 全 7 パッケージ＆AOT 3 `.exe` 独立検証） | `WP-12, WP-13` |

### 設計 ID 逆引きチェック（`[D-1301]`〜`[D-1328]` 抜け漏れゼロ確認）

| 設計 ID 範囲 | 割り当て先 WP |
| --- | --- |
| `[D-1301]`〜`[D-1303]` | `WP-4`（最終検証 `WP-13`） |
| `[D-1304]`〜`[D-1306]` | `WP-2`、`[D-1305]` ランタイム結線のみ `WP-4`（最終検証 `WP-13`） |
| `[D-1307]`〜`[D-1310]` | `[D-1309]`/`[D-1310]` → `WP-1`、`[D-1307]`（ドライバ 5 件＋6 分割）/`[D-1308]` → `WP-3`、`[D-1307]`（ランタイム 4 件） → `WP-5`（最終検証 `WP-13`） |
| `[D-1311]`〜`[D-1313]` | `[D-1312]`/`[D-1313]` → `WP-5`、`[D-1311]` → `WP-6`（最終検証 `WP-13`） |
| `[D-1314]`〜`[D-1315]` | `[D-1314]` → `WP-1`（基盤）＋`WP-3`/`WP-5`/`WP-6`（各層適用）、`[D-1315]` → `WP-1`（同期 API・サブ IF 3 組）＋`WP-5`（`sys_proc_control`）（最終検証 `WP-13`） |
| `[D-1316]`〜`[D-1317]` | `WP-7`（最終検証 `WP-13`） |
| `[D-1318]`〜`[D-1319]` | `WP-8`（最終検証 `WP-13`） |
| `[D-1320]`〜`[D-1323]` | `[D-1320]`〜`[D-1322]` → `WP-9`、`[D-1323]` → `WP-10`（最終検証 `WP-13`） |
| `[D-1324]`〜`[D-1326]` | `WP-11`（最終検証 `WP-13`） |
| `[D-1327]`〜`[D-1328]` | `WP-12`（実装）、`WP-13`（独立統合・AOT 検証） |

---

## 3. 全体依存 DAG・段階ゲートと並列実行時の排他ファイル所有権

### 3.1 実行順序フロー（Phase 2 → Phase 3 → Phase 4）

```mermaid
flowchart TD
  subgraph P2["Phase 2: コア統合・仕様乖離解消・Godクラス分割・レガシー撤去"]
    WP1["WP-1: Ring 0 分割・型安全リーダ基盤・レガシー撤去<br/>[D-1309][D-1310][D-1314][D-1315]"]
    WP2["WP-2: LLM ドライバ共通基盤・#7 解消<br/>[D-1304][D-1305][D-1306]"]
    WP3["WP-3: JjDriver 6分割・HostFs 5分割・ドライバ生jj排除<br/>[D-1307][D-1308][D-1314]"]
    WP4["WP-4: Bootstrap/Context/ModelResolver 共通化・#4 解消<br/>[D-1301][D-1302][D-1303][D-1305]"]
    WP5["WP-5: Worker/Board 分割・記憶/軌跡統合・ランタイム生jj排除<br/>[D-1307][D-1312][D-1313][D-1314][D-1315]"]
    WP6["WP-6: AcpServer ランタイム還流・server/* 4分割・AcpRpcParams<br/>[D-1311][D-1314]"]
    WP1 --> WP2
    WP1 --> WP3
    WP2 --> WP4
    WP3 --> WP4
    WP4 --> WP5
    WP5 --> WP6
  end

  subgraph P3["Phase 3: 7パッケージ物理再編・Ring 0 純粋化・単一DAG台帳化"]
    WP7["WP-7: agent_wire 創設・JSON-RPC 3重実装＆Redactor統合<br/>[D-1316][D-1317]"]
    WP8["WP-8: agent_workbench 分離・acp_kanban_app 移設・E3-4二段化<br/>[D-1318][D-1319]"]
    WP9["WP-9: agent_domain 新設(8要素)・Ring0 I/O分離・BoardCard不変化<br/>[D-1320][D-1321][D-1322]"]
    WP10["WP-10: 単一 WorkspaceTaskLedger 統合・StackedTaskManager ファサード化<br/>[D-1323]"]
    WP6 --> WP7
    WP7 --> WP8
    WP8 --> WP9
    WP9 --> WP10
  end

  subgraph P4["Phase 4: CLI/Web UI モジュール化・共通テスト基盤・最終独立検証"]
    WP11["WP-11: AcpCliRunner 4分割・Web UI 実アセット＆WS差分更新<br/>[D-1324][D-1325][D-1326]"]
    WP12["WP-12: test/support/ 整備・safeDeleteDir 全置換・7pkg文書/純度最終化<br/>[D-1327][D-1328]"]
    WP13["WP-13 (fm-dev-tester): 最終独立統合・AOT 3 .exe 先行ビルド＆純度検証<br/>[D-1328] / REQ-01〜REQ-10"]
    WP10 --> WP11
    WP11 --> WP12
    WP12 --> WP13
  end
```

### 3.2 並列実行可否と共有ファイル競合防止ルール

1. **安全に並列実行できる区間（`WP-2` ∥ `WP-3`）**:
   - `WP-1` 完了後、`WP-2` と `WP-3` は同じ `packages/agent_drivers` 内を扱うが、サブバレル構造により編集対象ファイルを **100% 非重複** に分離している:
     - **`WP-2` 排他所有**: `packages/agent_drivers/lib/llm_drivers.dart`、`packages/agent_drivers/lib/src/llm/**`、および LLM 系テストファイル群（`page_freshness_and_window_test.dart` の編集権を含む）。`packages/agent_drivers/lib/agent_drivers.dart` は既に `export 'llm_drivers.dart';` を持つため `WP-2` は編集しない。
     - **`WP-3` 排他所有**: `packages/agent_drivers/lib/fs_jj_drivers.dart`、`packages/agent_drivers/lib/skill_drivers.dart`、`packages/agent_drivers/lib/agent_drivers.dart`、`packages/agent_drivers/lib/src/{jj,fs,skills,memory}/**`、および FS/JJ/Skill 系テストファイル群。
   - Lv.2 `fm-dev-implement` leader が `WP-2` と `WP-3` を同時起動する場合は、上記排他範囲を各 Worker へ明示し、両方回収後に `dart analyze` と `packages/agent_drivers/test` 全件を実行して統合確認する（順次実行してもよい）。
2. **直列実行を必須とする区間と理由**:
   - **`WP-4` → `WP-5` → `WP-6`**: `packages/agent_runtime/lib/agent_runtime.dart`、`actor_session_manager.dart`、`board_coordinator.dart`、`acp_server.dart` を横断するため直列化し、バレル競合・マージ破綻を防止する。
   - **`WP-7` → `WP-8` → `WP-9` → `WP-10`**: ルート `pubspec.yaml`・`pubspec.lock`・パッケージ間 `export`・`stage3_architecture_and_purity_test.dart` を段階的に更新するため、必ず直列実行し各 WP ごとに `dart pub get` → `dart analyze` → 関連 `dart test` を通過させる。
   - **`WP-11` → `WP-12` → `WP-13`**: 本番 CLI／Web UI 分割（`WP-11`）を確定させてから全 7 パッケージの `test/` 横断整備と `README.md` 更新（`WP-12`）を行い、最後に実装者から独立した `fm-dev-tester`（`WP-13`）が最終成果版を一括検証する。
3. **中間ゲートでの純度テスト破綻防止**:
   - `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` はハードコードされたファイルパスを参照しているため、ファイルを移動・統合する WP（`WP-5`, `WP-7`, `WP-8`, `WP-9`, `WP-11`, `WP-12`）の担当内で該当アサーションパスも同時更新し、どの WP 完了時点でも純度テストが壊れたまま後続へ渡らないようにする。

---

## 4. ワークパッケージ詳細定義（`WP-1` 〜 `WP-13`）

### Phase 2: コアロジック統合・仕様乖離解消・God クラス分割・レガシー完全撤去

---

#### `WP-1`: Ring 0 (`agent_kernel`) 分割・型安全リーダ基盤・レガシー API 完全削除と単一 IF 統合

- **WP-ID / 目的 / 対応REQ・設計ID / 担当役**:
  - `WP-1` / Ring 0 のメモリ・VFS・SyscallGate を責務分割し、型安全リーダ基盤を導入するとともに、Stage 1〜3 レガシー同期 API・単一実装サブ IF 3 組を完全撤去して後続全 WP の共通 IF を確定する / `REQ-03`, `REQ-05`（`[D-1309]`, `[D-1310]`, `[D-1314]`, `[D-1315]`） / 担当専門役: `fm-dev-develop`
- **必要な入力・参照版**:
  - 基準ソース版: Git HEAD `d7f0417c54f74dde9152847a9992e303132519c9`
  - 必読仕様: [40_specification.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/40_specification.md) §3.6・§4.1・§4.2、[42_spec_phase2_core_and_splits.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/42_spec_phase2_core_and_splits.md) `[D-1309]`, `[D-1310]`, `[D-1314]`（Ring 0 側）, `[D-1315]`（サブ IF 3 組・同期版 `prepareFrameForModel` 側）
- **変更する範囲（排他所有ファイル/ディレクトリ）と維持する振る舞い**:
  - 主編集範囲:
    - `packages/agent_kernel/lib/agent_kernel.dart`
    - `packages/agent_kernel/lib/src/memory/{page_types,token_estimator,dirty_page_swapper,context_pager}.dart`（現行 `lib/src/context_pager.dart`・`lib/src/dirty_swap.dart`・`lib/src/context_memory.dart` の循環 import 解消と分割）
    - `packages/agent_kernel/lib/src/vfs_namespace.dart`, `packages/agent_kernel/lib/src/syscall_gate.dart`, `packages/agent_kernel/lib/src/approval_ticket_syscalls.dart`（新規）, `packages/agent_kernel/lib/src/syscall_hook.dart`
    - `packages/agent_kernel/lib/src/json_map_reader.dart`（新規：`SyscallArgsReader`, `JsonMapReader`, `tryParseEnumByWire`）
    - `packages/agent_kernel/test/**`
  - 単一 IF 統合・同期 API 削除に伴う機械的署名追従範囲（他ロジック変更禁止）:
    - `packages/agent_drivers/lib/src/memory/workspace_page_freshness_checker.dart`（`implements PageFreshnessChecker` 統一、および `WorkspacePageFreshnessChecker.checkFreshnessForProcess` 廃止・`checkFreshness(..., {ProcessControlBlock? pcb})` 一本化）
    - `packages/agent_runtime/lib/src/kernel_bootstrap.dart`, `packages/agent_runtime/lib/src/retrospective_runner.dart`（`jjAuditInfoProvider: ({pcb}) => ...` 署名追従）
    - 既存テスト 12 ファイル:
      - `packages/agent_kernel/test/{context_pager_test,stage3_kernel_contracts_test,syscall_gate_and_approval_test}.dart`
      - `packages/agent_drivers/test/{five_tier_skills_and_snapshot_test,fs_cas_test,jj_read_test,jj_tx_test,jj_workspace_merge_stacked_test,page_freshness_and_window_test,win32_job_exec_test}.dart`（`five_tier_skills_and_snapshot_test.dart` L368 および `jj_workspace_merge_stacked_test.dart` L171/L181 の `checkFreshnessForProcess` → `checkFreshness(..., pcb: ...)` 更新を含む）
      - `packages/agent_runtime/test/{lead_agent_loop_test,signals_and_supervisor_test,subprocess_heartbeat_and_wait_test}.dart`
  - 維持する振る舞い:
    - [40_specification.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/40_specification.md) §3.6・§4.1・§4.2 の `SyscallGate` Stage 1〜8 評価順（Pre-Hook 変形後の Stage 2/3.5 再検証必須）、`/workspace` 多層 ACL・`/workspace/board` 保護＆`artifacts/` 例外・シンボリックリンク／NTFS ジャンクション実体検査、不正引数時の `SyscallErrorCode.einval` を 100% 維持する。
- **作る成果**:
  1. `memory/*` 4 モジュール分割と `context_memory.dart` ⇄ `context_pager.dart` 循環 import 解消（`[D-1309]`）。
  2. `VfsNamespace` パス正規化・ACL 検査パイプライン統合、`approval_ticket_syscalls.dart` 分離、`SyscallGate._validateAndEvaluatePolicy` 共通化（`[D-1310]`）。
  3. `SyscallArgsReader`・`JsonMapReader`・`tryParseEnumByWire` の創設と単体テスト追加、および `approval_ticket_syscalls.dart` 等への適用（`[D-1314]`）。
  4. 同期版 `ContextPager.prepareFrameForModel` の完全削除と Clean Page 退避重複約 150 行の解消、および単一実装サブ IF 3 組（`JjProcessAuditInfoProvider` → `JjAuditInfoProvider`, `ProcessAwarePageFreshnessChecker` / `WorkspacePageFreshnessChecker.checkFreshnessForProcess` → `PageFreshnessChecker.checkFreshness`, `SyscallAfterTransformHook` → `SyscallHook`）の統合・参照テスト 12 ファイル更新（`[D-1315]`、`B-03`）。
- **開始条件・依存**:
  - なし（本プランで最初に開始可能）。
- **完了条件・確認方法**:
  - `mise exec -- dart analyze` が全 4 パッケージでエラー・警告 0 件であること（`E1`）。
  - `mise exec -- dart test packages/agent_kernel/test`、および署名更新した `packages/agent_drivers/test`・`packages/agent_runtime/test` の対象テスト群と `stage3_architecture_and_purity_test.dart`（`E3-1`）が pass すること（`E1`）。
  - リポジトリ全体検索で `JjProcessAuditInfoProvider`, `ProcessAwarePageFreshnessChecker`, `checkFreshnessForProcess`, `SyscallAfterTransformHook`, および同期 `prepareFrameForModel(` が `lib/`・`test/` ともに 0 件であり、`memory/` 内の逆 import が 0 件であることを確認（`E3`）。
- **統合先・後続への引き渡し**:
  - 確定した `agent_kernel` 公開 IF（`SyscallArgsReader`, `JsonMapReader`, 単一化された 3 IF, `prepareFrameForModelAsync`）を `WP-2`・`WP-3`（並列可能）へ引き渡す。
- **未実施・未解決**:
  - なし。

---

#### `WP-2`: LLM ドライバ共通基盤（HTTP/SSE/Endpoint/`OllamaMetadataClient`/`LlmChatSyscallExecutor`）と仕様乖離（#7）解消

- **WP-ID / 目的 / 対応REQ・設計ID / 担当役**:
  - `WP-2` / LLM ドライバの HTTP キャンセル・SSE 復元・エンドポイント解決・互換 API キー解決を共通化し、`[D-204]` と `[D-1005]` を両立する `OllamaMetadataClient` 導入・`PROVIDER_UNREACHABLE` 統一・`LlmChatSyscallExecutor` クラス分離を行う / `REQ-02`（`[D-1304]`, `[D-1305]`, `[D-1306]`） / 担当専門役: `fm-dev-develop`
- **必要な入力・参照版**:
  - `WP-1` 完了時点のワークスペース版
  - 必読仕様: [40_specification.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/40_specification.md) §3.2・§3.3・§6.2、[42_spec_phase2_core_and_splits.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/42_spec_phase2_core_and_splits.md) `[D-1304]`, `[D-1305]`, `[D-1306]`
- **変更する範囲（排他所有ファイル/ディレクトリ）と維持する振る舞い**:
  - 排他所有範囲（`WP-3` と完全非重複；`packages/agent_drivers/lib/agent_drivers.dart` は編集しない）:
    - `packages/agent_drivers/lib/llm_drivers.dart`
    - 新規 `packages/agent_drivers/lib/src/llm/{llm_http_transport,llm_sse_decoder,provider_endpoint_registry,ollama_metadata_client,llm_chat_syscall_executor}.dart`
    - 更新 `packages/agent_drivers/lib/src/llm/{open_ai_compat_driver,openrouter_driver,nous_portal_driver,local_openai_compat_driver,openai_driver,gemini_driver,ollama_driver,model_catalog_service,context_window_resolver,llm_router,models_config}.dart`
    - テスト: `packages/agent_drivers/test/{llm_drivers_test,llm_router_reasoning_effort_test,models_config_and_catalog_test,new_providers_driver_test,open_ai_compat_base_test,page_freshness_and_window_test,provider_reasoning_effort_test,gemini_explicit_cache_test}.dart`（および必要に応じた新規単体テスト `packages/agent_drivers/test/ollama_metadata_and_transport_test.dart`）
  - 維持する振る舞い:
    - 7 プロバイダの Prompt Cache 最適化（OpenRouter/Nous `cache_control`・Sticky Routing・App Attribution ヘッダ、OpenAI `prompt_cache_key`、Gemini `cachedContents` TTL/DELETE）、`ReasoningEffort` 最近傍シフトと未指定（`null`）時 JSON キー非出力・Ollama `/api/show` 非発行、[42_spec_phase2_core_and_splits.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/42_spec_phase2_core_and_splits.md) `[D-1305]` に規定する `[D-204]`（コンテキスト窓解決は `/api/show` 失敗を負キャッシュしない）と `[D-1005]`（思考能力解決は成功 10 分正キャッシュ・失敗 30 秒負キャッシュ）の厳密両立を維持する。
    - `OllamaDriver` 接続失敗時のエラー理由コードのみ合意どおり `'CONNECTION_FAILED' -> 'PROVIDER_UNREACHABLE'`（`SyscallErrorCode.eprovider`）へ統一する。
- **作る成果**:
  1. `LlmHttpTransport`・`LlmSseDecoder`・`StreamingChatAccumulator`・`ProviderEndpointRegistry`・`OpenAiCompatDriver.resolveApiKey()` 統合（`[D-1304]`）。
  2. `OllamaMetadataClient` 実装と `ContextWindowResolver` / `OllamaDriver` への組み込み、および `PROVIDER_UNREACHABLE` 統一（`[D-1305]`）。
  3. `LlmChatSyscallExecutor` 抽出と `buildLlmChatSyscallDefinition` の整理（`[D-1306]`）。
- **開始条件・依存**:
  - `WP-1` 完了済みであること（`WP-3` とは並列実行可能）。
- **完了条件・確認方法**:
  - `mise exec -- dart analyze packages/agent_drivers` がエラー・警告 0 件であること（`E1`）。
  - 上記 LLM 系全テストスイートが pass し、特に (a) `reasoningEffort != null` 時の `ContextWindowResolver` + `OllamaDriver` 併用で `POST /api/show` が 1 回の HTTP 通信で共有されること、(b) `reasoningEffort == null` かつ `/api/ps` ヒット時に `/api/show` が 0 回であること、(c) `/api/show` 一時失敗時に窓解決は次回即時再試行（`[D-204]`）し思考判定は 30 秒負キャッシュ（`[D-1005]`）すること、(d) `OllamaDriver` 接続失敗で `PROVIDER_UNREACHABLE` が返ることを自動テストで確認（`E1`）。
  - 4 ドライバからの `_sendWithCancellation` 重複解消および `LlmChatSyscallExecutor` 分離をコード確認（`E3`）。
- **統合先・後続への引き渡し**:
  - `llm_drivers.dart` から公開した `OllamaMetadataClient`・`ProviderEndpointRegistry` を `WP-4`（`LlmRuntimeFactory` 結線）へ引き渡す。
- **未実施・未解決**:
  - なし。

---

#### `WP-3`: `JjDriver` 6 分割・`agent_drivers` 内生 `jj` 排除・`HostFsDriver` 5 分割・`CasFileEditor` 共有化

- **WP-ID / 目的 / 対応REQ・設計ID / 担当役**:
  - `WP-3` / `JjDriver`（4,074 行）を 6 モジュールへ分割して `agent_drivers` 内 5 ファイルの生 `jj` 呼び出しを非再入ロック規則に従って一掃し、`HostFsDriver` 5 分割と `SkillMutationDriver` への `CasFileEditor` 共有化および Syscall 型付きリーダ適用を行う / `REQ-03`, `REQ-05`（`[D-1307]`, `[D-1308]`, `[D-1314]`） / 担当専門役: `fm-dev-develop`
- **必要な入力・参照版**:
  - `WP-1` 完了時点のワークスペース版
  - 必読仕様: [40_specification.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/40_specification.md) §4.1・§4.2（非再入 `AsyncMutex` ロック階層 Level 2 → Level 3）、[42_spec_phase2_core_and_splits.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/42_spec_phase2_core_and_splits.md) `[D-1307]`（表 #1〜#5 および `agent_runtime` 側 #6〜#9 向け API 提供）, `[D-1308]`, `[D-1314]`
- **変更する範囲（排他所有ファイル/ディレクトリ）と維持する振る舞い**:
  - 排他所有範囲（`WP-2` と完全非重複）:
    - バレル: `packages/agent_drivers/lib/fs_jj_drivers.dart`, `packages/agent_drivers/lib/skill_drivers.dart`, `packages/agent_drivers/lib/agent_drivers.dart`
    - `packages/agent_drivers/lib/src/jj/{jj_driver,jj_cli_runner,jj_workspace_manager,jj_tx_manager,jj_stacked_merge_ops,jj_syscalls,jj_workspace_ops,jj_repository_identity,jj_repository_lock_registry}.dart`
    - `packages/agent_drivers/lib/src/fs/{host_fs_driver,fs_glob_matcher,fs_search_ops,cas_file_editor,fs_syscalls}.dart`
    - `packages/agent_drivers/lib/src/skills/{bootstrap_commit_driver,growth_revert_driver,shared_skill_promoter,skill_mutation_driver,skill_telemetry_updater}.dart`（および `skill_mutation_driver` 分割サブファイル）
    - `packages/agent_drivers/lib/src/memory/workspace_page_freshness_checker.dart`（生 `Process.run` 置換）
    - テスト: `packages/agent_drivers/test/{fs_cas_test,fs_read_test,jj_lock_registry_and_workspace_naming_test,jj_read_test,jj_tx_test,jj_workspace_merge_stacked_test,growth_revert_and_promote_driver_test,skill_mutation_validator_test,skills_and_hooks_test}.dart`
  - 維持する振る舞い:
    - `jj_driver.dart` 内の `final AsyncMutex _mutex` 単一宣言（`E3-2` 契約）、[40_specification.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/40_specification.md) §4.2 の `runSerialized` 内からの自己再ロック禁止（必ずロック非所有の `cliRunner` を呼ぶ）、CRLF/LF 改行保持 CAS 編集、スキル変異バリデータ（CSpace 昇格禁止・サイズ上限・類似度ガード・統計保護）を 100% 維持する。
- **作る成果**:
  1. `JjDriver` 6 分割（`jj_cli_runner.dart` 等）および後続 `WP-5` でも利用する `diffStatSnapshot` / `cliRunner` 公開 API と、`agent_drivers` 内本番 5 ファイル（`[D-1307]` 表 #1〜#5）の生 `Process.run(jjExecutable, ...)` 完全排除。
  2. `HostFsDriver` 5 分割、`CasFileEditor` 抽出、`SkillMutationDriver` の分割および独自 SHA-256 ブロック編集の `CasFileEditor` 再利用化（`[D-1308]`）。
  3. 分割した FS / JJ / Skill Syscall ハンドラへの `SyscallArgsReader` 適用（`[D-1314]`）。
- **開始条件・依存**:
  - `WP-1` 完了済みであること（`WP-2` とは並列実行可能）。
- **完了条件・確認方法**:
  - `mise exec -- dart analyze packages/agent_drivers` がエラー・警告 0 件であること（`E1`）。
  - 上記 FS/JJ/Skill 全テストおよび `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` の `E3-2` チェックがデッドロックなく pass すること（`E1`）。
  - `packages/agent_drivers/lib/` 内で `jj` を実行する `Process.run` / `Process.start` が `lib/src/jj/jj_cli_runner.dart` 以外の全ファイルで 0 件であることを検索確認（`E3`）。
- **統合先・後続への引き渡し**:
  - `WP-2` と合流し、`packages/agent_drivers/test` 全件グリーンを確認した上で `WP-4` および `WP-5`（`JjCliRunner` / `diffStatSnapshot` 利用）へ引き渡す。
- **未実施・未解決**:
  - なし。

---

#### `WP-4`: ランタイム初期化・モデル解決・コンテキスト合成一本化と `KernelBootstrapConfig` 構造化（仕様乖離 #4 解消）

- **WP-ID / 目的 / 対応REQ・設計ID / 担当役**:
  - `WP-4` / `ModelResolver` / `ReasoningEffortResolver` の独立モジュール分離、`LlmRuntimeFactory`（共有 `OllamaMetadataClient` 結線含む）と `SessionContextCompiler` の抽出、`KernelBootstrapConfig` の関心別値オブジェクト構造化＋完全 `copyWith` により仕様乖離 #4 を解消する / `REQ-01`, `REQ-02`（`[D-1301]`, `[D-1302]`, `[D-1303]`, `[D-1305]` 結線） / 担当専門役: `fm-dev-develop`
- **必要な入力・参照版**:
  - `WP-2` および `WP-3` 統合完了時点のワークスペース版
  - 必読仕様: [40_specification.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/40_specification.md) §3.1〜§3.5・§5.1、[42_spec_phase2_core_and_splits.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/42_spec_phase2_core_and_splits.md) `[D-1301]`, `[D-1302]`, `[D-1303]`, `[D-1305]`
- **変更する範囲（排他所有ファイル/ディレクトリ）と維持する振る舞い**:
  - 排他所有範囲:
    - 新規 `packages/agent_runtime/lib/src/model_resolver.dart`
    - 新規 `packages/agent_runtime/lib/src/bootstrap/{llm_runtime_factory,session_context_compiler,bootstrap_config}.dart`
    - 更新 `packages/agent_runtime/lib/agent_runtime.dart`, `packages/agent_runtime/lib/src/{process_runner,kernel_bootstrap,retrospective_runner,context_inspection_service,actor_session_manager,board_coordinator}.dart`
    - 更新 `packages/agent_acp/lib/src/acp_server.dart`（`_customizeBootstrapConfig` 等の `config.copyWith(...)` 置換箇所のみ）
    - テスト: `packages/agent_runtime/test/{kernel_bootstrap_and_model_policy_test,model_resolver_six_stage_and_inspect_test,retrospective_runner_and_maturity_test,context_generation_cache_test,reasoning_effort_runtime_integration_test}.dart`
  - 維持する振る舞い:
    - [40_specification.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/40_specification.md) §3.1〜§3.4 の優先順位規則（`ModelPolicy` ハードゲート、`'default'` トークンによるフォールスルー停止、5 階層スキル First-Win＋CSpace フィルタ）、プロンプト実行中セッションの次ターン境界へのコンテキスト再合成保留（`[D-1302]`）、および `package:agent_runtime/agent_runtime.dart` の既存公開 API・`KernelBootstrapConfig({...})` 名前付きコンストラクタ／ゲッタ互換を維持する。
- **作る成果**:
  1. `process_runner.dart` 先頭からの `model_resolver.dart` 分離と `LlmRuntimeFactory` 抽出・`KernelBootstrap`／`RetrospectiveRunner` 共有（`openai-compat` `baseUrl`・`keepAlive`・共有 `OllamaMetadataClient` 一致、`[D-1301]`, `[D-1305]`）。
  2. `SessionContextCompiler` 抽出と `KernelBootstrap.create`・`reloadContext`・`ContextInspectionService.inspect` の完全共有（Stage 1 `CapRight.memManage`・Mode A 構造化停止スキーマ一致、`[D-1302]`）。
  3. `KernelBootstrapConfig` サブ値オブジェクト化と全フィールド網羅 `copyWith` 導入、手動部分コピー廃止（`[D-1303]`）。
  4. 仕様乖離 #4 解消と `copyWith` 完全保持を検証する自動テスト追加。
- **開始条件・依存**:
  - `WP-2` および `WP-3` の両方が完了していること。
- **完了条件・確認方法**:
  - `mise exec -- dart analyze` が全パッケージでエラー・警告 0 件であること（`E1`）。
  - `mise exec -- dart test packages/agent_runtime/test`（特に上記 5 スイートの新規ケース含む）および `packages/agent_acp/test/cli_context_inspect_and_bot_commands_test.dart` が全件 pass すること（`E1`）。
  - `KernelBootstrap`・`RetrospectiveRunner`・`ContextInspectionService` が `LlmRuntimeFactory` / `SessionContextCompiler` を共有し、手動全フィールド転記が除去されていることをコード確認（`E3`）。
- **統合先・後続への引き渡し**:
  - 整理された `KernelBootstrapConfig`・`model_resolver.dart`・`lib/agent_runtime.dart` を直列後続の `WP-5` へ引き渡す。
- **未実施・未解決**:
  - なし。

---

#### `WP-5`: `IsolateWorkerHost`・`BoardCoordinator` 分割、`MemoryTurnRecorder`・`TrajectoryAccumulator` 統合、`agent_runtime` 生 `jj` 排除、`sys_proc_control` 撤去

- **WP-ID / 目的 / 対応REQ・設計ID / 担当役**:
  - `WP-5` / `agent_runtime` 内の巨大クラス（`IsolateWorkerHost`, `BoardCoordinator`）を責務分割し、Ring 2/3 共通 `MemoryTurnRecorder` と単一 `TrajectoryAccumulator` への統合、ランタイム残り 4 ファイルの生 `jj` 呼び出し一掃、および未実装 `sys_proc_control` 分岐の完全撤去を完了する / `REQ-03`, `REQ-04`, `REQ-05`（`[D-1307]`, `[D-1312]`, `[D-1313]`, `[D-1314]`, `[D-1315]`） / 担当専門役: `fm-dev-develop`
- **必要な入力・参照版**:
  - `WP-4` 完了時点のワークスペース版
  - 必読仕様: [40_specification.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/40_specification.md) §4.1・§4.2・§5.2、[42_spec_phase2_core_and_splits.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/42_spec_phase2_core_and_splits.md) `[D-1307]`（表 #6〜#9）, `[D-1312]`, `[D-1313]`, `[D-1314]`（ランタイム Syscall 側）, `[D-1315]`（`sys_proc_control` 削除側）
- **変更する範囲（排他所有ファイル/ディレクトリ）と維持する振る舞い**:
  - 排他所有範囲:
    - `packages/agent_runtime/lib/agent_runtime.dart`
    - `packages/agent_runtime/lib/src/worker/{isolate_worker_host,child_ipc_protocol,child_process_timers,supervised_task_runner,child_isolate_bootstrap}.dart`（旧 `lib/src/isolate_worker_host.dart`・`lib/src/child_isolate_bootstrap.dart` の移設または re-export 整理）
    - `packages/agent_runtime/lib/src/board/{board_coordinator,board_ledger_ops,board_event_bus_runner,board_learning_hooks,persona_board_syscalls}.dart`（旧 `lib/src/board_coordinator.dart`・`lib/src/persona_board_syscalls.dart` の分割整理）
    - 新規 `packages/agent_runtime/lib/src/memory_turn_recorder.dart`
    - 更新 `packages/agent_runtime/lib/src/{process_runner,sub_agent_worker,process_syscalls,structured_stop_syscalls,trajectory_distiller,actor_session_manager,background_job_scheduler,retrospective_runner}.dart`
    - 純度テストパス追従: `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（`child_isolate_bootstrap.dart` を `lib/src/worker/` へ移動した場合の `E3-2` 検査パス追従のみ）
    - テスト: `packages/agent_runtime/test/{segregation_of_duties_test,isolate_multiprocess_ipc_test,signals_and_supervisor_test,subprocess_heartbeat_and_wait_test,subprocess_approval_runtime_test,lead_agent_loop_test,board_persistence_and_restore_test,persona_syscalls_and_event_bus_test,background_job_queue_and_distiller_test,actor_session_and_resume_test,workspace_worker_and_conflict_resolver_test}.dart`
  - 維持する振る舞い:
    - [40_specification.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/40_specification.md) §4.2 のロック階層（LLM ターン中のロック非保持、`repoMutex.synchronized` 内での `JjCliRunner` 使用による二重ロック防止）、Supervisor の汚染ワークスペース破棄＋再試行・クオータ保存則、`SIGSTOP`/`waitingApproval` 連動 Heartbeat 一時停止、職務分掌ガードと二階層予算精算を維持する。
- **作る成果**:
  1. `agent_runtime` 内 4 ファイル（`actor_session_manager.dart`, `background_job_scheduler.dart`, `board_coordinator.dart`, `retrospective_runner.dart`、`[D-1307]` 表 #6〜#9）の生 `Process.run(jjExecutable, ...)` 完全排除（リポジトリ全体で `jj_cli_runner.dart` 以外 0 件達成）。
  2. `BoardCoordinator` の `board/*` 5 分割（Phase 3 `WP-10` で `WorkspaceTaskLedger` へ昇格する `board_ledger_ops.dart` 境界確立、`[D-1312]`）。
  3. `IsolateWorkerHost` 5 分割、`MemoryTurnRecorder` 共通化（Ring 2 / Ring 3 共有）、単一 `TrajectoryAccumulator` 統合（`[D-1313]`）。
  4. ランタイム Syscall（`process_syscalls`, `persona_board_syscalls`, `structured_stop_syscalls`）への `SyscallArgsReader` 適用（`[D-1314]`）。
  5. 未登録 `case 'sys_proc_control':` の完全削除と `segregation_of_duties_test.dart` の正規経路（`sys_kill` / `sys_task_stack(action: 'integrate_worker')`）への更新（`[D-1315]`、`B-03`）。
- **開始条件・依存**:
  - `WP-4` 完了済みであること。
- **完了条件・確認方法**:
  - `mise exec -- dart analyze` エラー・警告 0 件、`mise exec -- dart test packages/agent_runtime/test` 全件 pass、および `stage3_architecture_and_purity_test.dart`（`E3-2`）pass（`E1`）。
  - リポジトリ全体の `packages/*/lib/` で `jj` に対する生 `Process.run` / `Process.start` が `packages/agent_drivers/lib/src/jj/jj_cli_runner.dart` 以外 **0 件** であり、`sys_proc_control` が `lib/`・`test/` ともに **0 件** であることを検索確認（`E3`）。
- **統合先・後続への引き渡し**:
  - 分割完了した `agent_runtime` を直列後続の `WP-6`（`AcpServer` 分割）へ引き渡す。
- **未実施・未解決**:
  - なし。

---

#### `WP-6`: `AcpServer` からのランタイム制御還流・`server/*` 4 分割・`AcpRpcParams` 型安全化（Phase 2 完了ゲート）

- **WP-ID / 目的 / 対応REQ・設計ID / 担当役**:
  - `WP-6` / `acp_server.dart`（4,378 行）からペルソナ検査・`boundTask` PCB 切替・シグナル遷移を `agent_runtime` へ還流し、ACP サーバーを 4 ドメイン RPC ハンドラへ分割して `AcpRpcParams` と `throwSyscallRpcError` を全面適用することで Phase 2 全体を完了させる / `REQ-04`, `REQ-05`（`[D-1311]`, `[D-1314]`） / 担当専門役: `fm-dev-develop`
- **必要な入力・参照版**:
  - `WP-5` 完了時点のワークスペース版
  - 必読仕様: [40_specification.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/40_specification.md) §3・§4.1・§5.3、[42_spec_phase2_core_and_splits.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/42_spec_phase2_core_and_splits.md) `[D-1311]`, `[D-1314]`（ACP 側）、および §6（Phase 2 受入確認手順）
- **変更する範囲（排他所有ファイル/ディレクトリ）と維持する振る舞い**:
  - 排他所有範囲:
    - 新規 `packages/agent_runtime/lib/src/{persona_inspection_service,task_bound_turn_runner,process_signal_dispatcher}.dart`（および `packages/agent_runtime/lib/agent_runtime.dart` への export 追加）
    - 更新 `packages/agent_acp/lib/src/acp_server.dart`
    - 新規 `packages/agent_acp/lib/src/server/{acp_rpc_params,session_rpc_handlers,vcs_stack_rpc_handlers,context_growth_rpc_handlers,board_rpc_handlers}.dart`
    - テスト: `packages/agent_acp/test/**`（新規 `AcpRpcParams` 境界値テスト含む）
  - 維持する振る舞い:
    - ACP v1 全メソッドと `_fm_agent_os/*` 全拡張 RPC のリクエスト／レスポンス／通知 JSON スキーマ、不正パラメータ時の `-32602`（`JsonRpcErrorCodes.invalidParams`）、`SyscallError` 変換時の `SecretRedactor` マスク（`[D-1314]`）、および [40_specification.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/40_specification.md) §4.1 のパラメータ不正時副作用ゼロ契約を 100% 維持する。
- **作る成果**:
  1. `PersonaInspectionService`・`TaskBoundTurnRunner`・`ProcessSignalDispatcher` の `agent_runtime` 抽出（`[D-1311]`）。
  2. `acp_server.dart` ファサード化と `server/*` 4 ドメイン RPC ハンドラ分割（`[D-1311]`）。
  3. `AcpRpcParams` および `throwSyscallRpcError` の導入と全 RPC ハンドラへの適用（`[D-1314]`）。
- **開始条件・依存**:
  - `WP-5` 完了済みであること。
- **完了条件・確認方法（Phase 2 完了ゲート）**:
  - 全 4 パッケージで `mise exec -- dart analyze` エラー・警告 0 件、および `mise exec -- dart test packages/agent_kernel/test packages/agent_drivers/test packages/agent_runtime/test packages/agent_acp/test` が全件 pass すること（`E1`）。
  - [42_spec_phase2_core_and_splits.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/42_spec_phase2_core_and_splits.md) §6 の `REQ-01`〜`REQ-05` 全確認項目（分割構成・レガシー残存 0 件・生 `jj` 0 件）が満たされていることを確認（`E3`）。
- **統合先・後続への引き渡し**:
  - Phase 2 完了ベースラインとして Phase 3 の `WP-7`（`packages/agent_wire` 創設）へ引き渡す。
- **未実施・未解決**:
  - なし。

---

### Phase 3: 7 パッケージ境界刷新・Ring 0 純粋化・単一ワークスペース DAG 台帳統合

---

#### `WP-7`: `packages/agent_wire` 創設と JSON-RPC 2.0 3 重実装・`SecretRedactor`・Wire 共通部品統合

- **WP-ID / 目的 / 対応REQ・設計ID / 担当役**:
  - `WP-7` / エンジン依存ゼロの `packages/agent_wire` を創設し、3 箇所に重複していた JSON-RPC 2.0 NDJSON ピア、2 箇所の `SecretRedactor`、`CommandSplitter`、`McpServerSpec`、`ReasoningEffort` wire 定数、`SharedDaemonLauncher` を単一実装へ統合する / `REQ-06`（`[D-1316]`, `[D-1317]`） / 担当専門役: `fm-dev-develop`
- **必要な入力・参照版**:
  - `WP-6`（Phase 2 完了ゲート）通過時点のワークスペース版
  - 必読仕様: [40_specification.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/40_specification.md) §1.1〜§1.3・§3.5、[42_spec_phase3_packages_and_ledger.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/42_spec_phase3_packages_and_ledger.md) `[D-1316]`, `[D-1317]`
- **変更する範囲（排他所有ファイル/ディレクトリ）と維持する振る舞い**:
  - 排他所有範囲:
    - ルート `pubspec.yaml`（`packages/agent_wire` を `workspace:` に追加）
    - 新規 `packages/agent_wire/{pubspec.yaml,lib/agent_wire.dart,lib/src/wire_async_mutex.dart,lib/src/json_rpc_peer.dart,lib/src/secret_redactor.dart,lib/src/command_splitter.dart,lib/src/mcp_server_spec.dart,lib/src/reasoning_effort_wire.dart,lib/src/shared_daemon_launcher.dart,test/**}`
    - 更新 `packages/agent_kernel/{pubspec.yaml,lib/agent_kernel.dart,lib/src/audit_logger.dart,lib/src/mcp_contract.dart,lib/src/reasoning_effort.dart}`（`SecretRedactor` / `McpServerSpec` / `McpEnvVar` を `agent_wire` へ移設し `agent_kernel.dart` から re-export）
    - 更新 `packages/agent_drivers/{pubspec.yaml,lib/src/common/async_mutex.dart,lib/src/mcp/stdio_mcp_client.dart}`（`StdioMcpTransport` の JSON-RPC 層を `JsonRpcPeer(idStrategy: JsonRpcIdStrategy.sequentialInt(), ...)` へ委譲）
    - 更新 `packages/agent_runtime/pubspec.yaml`（`agent_wire: ^0.1.0` 追加）
    - 更新 `packages/agent_acp/{pubspec.yaml,lib/agent_acp.dart,lib/src/json_rpc_peer.dart,lib/src/wire/**,lib/src/acp_server.dart,lib/src/cli/acp_cli_runner.dart,lib/src/kanban/**}`（旧重複実装の撤廃と `agent_wire` 利用への切替）
    - 純度テスト更新: `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（`E3-1` に `agent_wire` 純粋性検査を追加、`E3-3` の `engineDirs` に `agent_wire` を追加し旧 `allowedStdoutFiles` 参照を更新）
  - 維持する振る舞い:
    - Phase 1 `[D-1201]`・`[D-1203]`・`[D-1211]` で確立した `[D-817] §5.3` 暗号署名バイト保護・`_sortedSecretsCache` 遅延キャッシュ・書込失敗時のミューテックス非ポイズニング・MCP `notifications/cancelled` 送出・`E3-3` 直接 `stdout` 参照ゼロ・`SharedDaemonLauncher` の 6 階層親遡及探索を 100% 維持する。
- **作る成果**:
  1. `packages/agent_wire` パッケージ一式と単体テストスイート（BOM、ID 採番戦略、タイムアウト、切断時 Completer 一括失敗、非ポイズニング、暗号署名保護、サブディレクトリからの `SharedDaemonLauncher.resolve` 検証）。
  2. ACP Server/CLI・Kanban Bridge・`StdioMcpTransport` の単一 `JsonRpcPeer` 統合と旧 `agent_acp/lib/src/wire/*` コピー撤廃。
- **開始条件・依存**:
  - `WP-6` 完了済みであること。
- **完了条件・確認方法**:
  - `mise exec -- dart pub get`、`mise exec -- dart analyze` が全 5 パッケージでエラー・警告 0 件であること（`E1`）。
  - `mise exec -- dart test packages/agent_wire/test packages/agent_kernel/test/audit_logger_and_redactor_test.dart packages/agent_drivers/test/dirty_swap_and_mcp_drivers_test.dart packages/agent_drivers/test/stdio_mcp_poisoning_test.dart packages/agent_acp/test`（`E3-1`, `E3-3` 含む）が全件 pass すること（`E1`）。
  - `packages/agent_wire/pubspec.yaml` の `dependencies` が `path` のみであり、JSON-RPC フレーミングと `SecretRedactor` が `agent_wire` に一本化されていることをコード確認（`E3`）。
- **統合先・後続への引き渡し**:
  - 確定した `packages/agent_wire` を直列後続の `WP-8`（`packages/agent_workbench` 独立分離）へ引き渡す。
- **未実施・未解決**:
  - なし。

---

#### `WP-8`: `packages/agent_workbench` 独立分離・`bin/acp_kanban_app.dart` 完全移設・`E3-4` 二段構成化

- **WP-ID / 目的 / 対応REQ・設計ID / 担当役**:
  - `WP-8` / Pure-Wire Kanban Web ワークベンチを独立パッケージ `packages/agent_workbench` へ分離し、`bin/acp_kanban_app.dart` と全 Kanban テスト 5 本を完全移設して Pub コンパイラによるエンジン非依存強制と `E3-4` 二段構成を確立する / `REQ-07`（`[D-1318]`, `[D-1319]`、合意 `B-02`） / 担当専門役: `fm-dev-develop`
- **必要な入力・参照版**:
  - `WP-7` 完了時点のワークスペース版
  - 必読仕様: [40_specification.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/40_specification.md) §1.1・§1.2、[42_spec_phase3_packages_and_ledger.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/42_spec_phase3_packages_and_ledger.md) `[D-1318]`, `[D-1319]`
- **変更する範囲（排他所有ファイル/ディレクトリ）と維持する振る舞い**:
  - 排他所有範囲:
    - ルート `pubspec.yaml`（`packages/agent_workbench` を `workspace:` に追加）、`mise.toml`（`[tasks."build:kanban"]` のコンパイル元を `packages/agent_workbench/bin/acp_kanban_app.dart` に更新）
    - 新規・移設先 `packages/agent_workbench/{pubspec.yaml,bin/acp_kanban_app.dart,lib/agent_workbench.dart,lib/src/**,test/**}`
    - 削除 `packages/agent_acp/bin/acp_kanban_app.dart`（転送シム残置禁止、`B-02`）、削除 `packages/agent_acp/lib/src/kanban/**`、削除 `packages/agent_acp/test/kanban_*_test.dart`（全 5 本を `packages/agent_workbench/test/` へ移設）
    - 更新 `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（`kanban_ui_assets.dart` の Dart import 削除、`E3-4` のファイルシステム横断検査化 `[D-1319]`、および `E3-5` の検査対象パスを `packages/agent_workbench/bin/acp_kanban_app.dart`・`packages/agent_workbench/lib/src/kanban_cli_runner.dart` へ追従）
  - 維持する振る舞い:
    - `build/acp_kanban_app.exe` の出力パス・全 CLI フラグ（`--bot-home`, `--reasoning-effort`, `--port`, `--daemon` 等）・`127.0.0.1` 限定バインド・CSRF トークン保護・外部 URL ゼロ・`agent_acp` ⇄ `agent_workbench` 相互非依存を 100% 維持する。
- **作る成果**:
  1. `packages/agent_workbench` パッケージ一式（`dependencies: agent_wire, args, path` のみ）と `bin/acp_kanban_app.dart` 完全移設（`[D-1318]`）。
  2. Kanban テスト全 5 本（`kanban_unit_and_security_test.dart`, `kanban_workbench_ui_test.dart`, `kanban_workbench_server_test.dart`, `kanban_daemon_e2e_test.dart`, `kanban_bot_workbench_e2e_test.dart`）の `packages/agent_workbench/test/` 移設・実行時 `E3-4` 純度検査、および `stage3_architecture_and_purity_test.dart` の静的 `E3-4`/`E3-5` 更新（`[D-1319]`）。
- **開始条件・依存**:
  - `WP-7` 完了済みであること。
- **完了条件・確認方法**:
  - `mise exec -- dart pub get`、`mise exec -- dart analyze` が全 6 パッケージでエラー・警告 0 件であること（`E1`）。
  - `mise run build:kanban` で `build/acp_kanban_app.exe` が正常生成され、`mise exec -- dart test packages/agent_workbench/test packages/agent_acp/test`（`E3-4`, `E3-5` 含む）が全件 pass すること（`E1`）。
  - `packages/agent_workbench/pubspec.yaml` のエンジン依存 0 件、`packages/agent_acp/pubspec.yaml` の `agent_workbench` 依存 0 件、および旧 `packages/agent_acp/bin/acp_kanban_app.dart` 不在を確認（`E3`）。
- **統合先・後続への引き渡し**:
  - Pure-Wire 分離が完了した 6 パッケージ構成を直列後続の `WP-9`（`packages/agent_domain` 新設）へ引き渡す。
- **未実施・未解決**:
  - なし。

---

#### `WP-9`: `packages/agent_domain` 新設（8 ドメイン要素分離）・Ring 0 I/O シンク抽象化・`BoardCard` 完全イミュータブル化

- **WP-ID / 目的 / 対応REQ・設計ID / 担当役**:
  - `WP-9` / `packages/agent_domain` を創設して Ring 0 (`agent_kernel`) から上位 8 ドメイン要素を完全分離し、`AuditLogSink` / `PayloadSpillBackend` により Ring 0 のホストファイル書込 I/O を排除するとともに、`BoardCard` を完全イミュータブル値オブジェクトへ刷新する / `REQ-08`（`[D-1320]`, `[D-1321]`, `[D-1322]`、合意 `B-01`） / 担当専門役: `fm-dev-develop`
- **必要な入力・参照版**:
  - `WP-8` 完了時点のワークスペース版
  - 必読仕様: [20_app_requirement.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/20_app_requirement.md) §4.2 #4、[40_specification.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/40_specification.md) §1.1〜§1.3・§4.1・§6.1、[42_spec_phase3_packages_and_ledger.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/42_spec_phase3_packages_and_ledger.md) `[D-1320]`, `[D-1321]`, `[D-1322]`
- **変更する範囲（排他所有ファイル/ディレクトリ）と維持する振る舞い**:
  - 排他所有範囲:
    - ルート `pubspec.yaml`（`packages/agent_domain` を追加し最終全 7 パッケージ登録完了）
    - 新規 `packages/agent_domain/{pubspec.yaml,lib/agent_domain.dart,lib/src/board_card.dart,lib/src/stacked_task.dart,lib/src/persona_manifest.dart,lib/src/context_assembler.dart,lib/src/stop_reason.dart,lib/src/execution_roots.dart,lib/src/session_key.dart,lib/src/skill_maturity_evaluator.dart,test/**}`
      - ※実コード境界の厳守: `packages/agent_kernel/lib/src/execution_priority.dart`（`ExecutionPriority`）は Ring 0 の `pcb.dart`・`syscall_gate.dart` が直接参照するため `agent_kernel` に残し、`session_key.dart`（`SessionKey`）のみを `agent_domain` へ移設する（`agent_domain.dart` から `ExecutionPriority` を透過参照させる場合は下位 `agent_kernel` からの show export 可；`agent_kernel` から `agent_domain` への逆依存・re-export は厳禁）。また `skill_registry.dart` は `SkillMaturityEvaluator` のみを `agent_domain` へ分離する（`[D-1320]`）。
    - 更新 `packages/agent_kernel/{lib/agent_kernel.dart,lib/src/skill_registry.dart,lib/src/audit_logger.dart,lib/src/io_payload_capper.dart,test/**}`（8 ドメイン要素の削除、`AuditLogger` / `IoPayloadCapper` からの `dart:io` 完全除去、ドメイン専用単体テストの `packages/agent_domain/test/` 移設）
      - ※[20_app_requirement.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/20_app_requirement.md) §4.2 #4 の通り、`vfs_namespace.dart` のシンボリックリンク・NTFS ジャンクション実体解決（読取専用 `dart:io`）は Ring 0 TCB セキュリティ境界 `[D-008]` として維持し、`vfs_namespace.dart` 以外の全 `agent_kernel/lib/**` ファイルで `dart:io` import 0 件とする。
    - 新規 `packages/agent_drivers/lib/src/audit/{file_audit_log_sink,file_payload_spill_backend}.dart`、更新 `packages/agent_drivers/{pubspec.yaml,lib/agent_drivers.dart,lib/src/board/board_card_markdown_codec.dart,lib/src/board/board_card_store.dart,lib/src/skills/skill_telemetry_updater.dart}`
    - 更新 `packages/agent_runtime/{pubspec.yaml,lib/agent_runtime.dart,lib/src/kernel_bootstrap.dart,lib/src/retrospective_runner.dart,lib/src/board/**}`（`FileAuditLogSink` / `FilePayloadSpillBackend` 配線、および `BoardCard` 不変化に伴う `copyWith` / `withAppendedDiscussion` / `withRecordedImplementer` 追従）
    - 更新 `packages/agent_acp/{pubspec.yaml,lib/agent_acp.dart,test/stage3_architecture_and_purity_test.dart}`（`agent_domain` 追加、`E3-1` 拡張：7 パッケージ境界・`agent_domain` 純粋性・`agent_kernel` の `vfs_namespace.dart` 以外 `dart:io` 0 件および書込/Process/Socket/stdout 0 件）
  - 維持する振る舞い:
    - Phase 1 `[D-1203]`〜`[D-1205]` の監査ログ・スピル安全性（初回 `.gitignore` 生成・パスセグメントサニタイズ・書込失敗時ポイズニング防止・`SyscallGate` `finally` 例外隔離）および `card.md` / `.json` 永続化フォーマット互換を 100% 維持する。
- **作る成果**:
  1. `packages/agent_domain` 創設・8 ドメイン要素の完全分離・ドメイン単体テストスイート整備（`[D-1320]`）。
  2. `AuditLogSink` / `PayloadSpillBackend` インターフェース分離と `FileAuditLogSink` / `FilePayloadSpillBackend` 実装・配線（`[D-1321]`）。
  3. `BoardCard` 全フィールド `final` 化・`List.unmodifiable` 防御・センチネル方式 `copyWith` 化と不変性単体テスト（`[D-1322]`）。
- **開始条件・依存**:
  - `WP-8` 完了済みであること。
- **完了条件・確認方法**:
  - `mise exec -- dart pub get`、`mise exec -- dart analyze` が全 7 パッケージでエラー・警告 0 件であること（`E1`）。
  - `mise exec -- dart test packages/agent_kernel/test packages/agent_domain/test packages/agent_drivers/test packages/agent_runtime/test packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（拡張 `E3-1` 含む）が全件 pass すること（`E1`）。
  - `agent_kernel` からの `agent_domain` 参照 0 件、`vfs_namespace.dart` 以外の `agent_kernel/lib/` 内 `dart:io` import 0 件、`BoardCard` 非 `final` フィールド 0 件をコード確認（`E3`）。
- **統合先・後続への引き渡し**:
  - 完全イミュータブル化された `BoardCard` と 7 パッケージ構成を直列後続の `WP-10`（単一 `WorkspaceTaskLedger` 統合）へ引き渡す。
- **未実施・未解決**:
  - なし。

---

#### `WP-10`: 単一 `WorkspaceTaskLedger`（SSOT）統合と `StackedTaskManager` ファサード化（Phase 3 完了ゲート）

- **WP-ID / 目的 / 対応REQ・設計ID / 担当役**:
  - `WP-10` / `BoardCoordinator` と `StackedTaskManager` が二重保持していたインメモリ `jj` ワークスペース DAG を単一 `WorkspaceTaskLedger`（SSOT）へ統合し、双方向コールバック同期を全廃して `StackedTaskManager` を薄いファサードへ置換することで Phase 3 全体を完了させる / `REQ-08`（`[D-1323]`） / 担当専門役: `fm-dev-develop`
- **必要な入力・参照版**:
  - `WP-9` 完了時点のワークスペース版
  - 必読仕様: [40_specification.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/40_specification.md) §4.1・§4.2・§5.2・§6.1、[42_spec_phase3_packages_and_ledger.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/42_spec_phase3_packages_and_ledger.md) `[D-1323]` および §4（Phase 3 受入確認手順）
- **変更する範囲（排他所有ファイル/ディレクトリ）と維持する振る舞い**:
  - 排他所有範囲:
    - 新規 `packages/agent_runtime/lib/src/board/workspace_task_ledger.dart`（`WP-5` の `board_ledger_ops.dart` を昇格・統合）
    - 更新 `packages/agent_domain/lib/src/stacked_task.dart`（必要に応じた不変射影補助）
    - 更新 `packages/agent_drivers/lib/src/jj/*`（`JjDriver` からの可変 `stackedTaskRegistry` 参照撤去と不変カスケード結果 `StackedCascadeTaskResult` 返却への純化；`agent_runtime` への逆依存ゼロ維持）
    - 更新 `packages/agent_runtime/lib/agent_runtime.dart`, `packages/agent_runtime/lib/src/board/**`, `packages/agent_runtime/lib/src/stacked_task_manager.dart`, `packages/agent_runtime/lib/src/kernel_bootstrap.dart`（`HostFsDriver` / `Win32JobExecDriver` の `syncWorkingCopySnapshotForPcb` への `WorkspaceTaskLedger.syncWorkingCopyAndCascadeForPcb` 順方向ロック配線）, `packages/agent_runtime/lib/src/actor_session_manager.dart`, `packages/agent_runtime/lib/src/task_bound_turn_runner.dart`
    - 更新 `packages/agent_acp/lib/src/acp_server.dart`, `packages/agent_acp/lib/src/server/{vcs_stack_rpc_handlers,board_rpc_handlers,session_rpc_handlers}.dart`
    - テスト: `packages/agent_drivers/test/jj_workspace_merge_stacked_test.dart`, `packages/agent_runtime/test/{board_persistence_and_restore_test,persona_syscalls_and_event_bus_test,reasoning_effort_runtime_integration_test,segregation_of_duties_test,workspace_worker_and_conflict_resolver_test,two_tier_quota_and_uncached_tokens_test}.dart`（`reasoning_effort_runtime_integration_test.dart` の旧 `coordinator.syncFromTaskNode` / `onTaskMutated` 直接呼び出しの単一台帳 API 移行を含む）, `packages/agent_acp/test/{acp_stage3_team_and_cli_test,acp_workbench_rpc_test}.dart`, `packages/agent_workbench/test/{kanban_daemon_e2e_test,kanban_bot_workbench_e2e_test}.dart`
  - 維持する振る舞い:
    - `sys_task_stack` システムコールおよび `_fm_agent_os/stack_*` / `board_*` RPC の公開スキーマ（`task: StackedTaskNode.toJson()`, `cascadedTasks`）、Mode A / Mode B/C の永続化互換、[40_specification.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/40_specification.md) §4.1 #3・§4.2 の単方向ロック階層（`Level 1 -> Level 2`）・永続化完了後の台帳差替＆ロック解放後イベント送出・補償ロールバック、および [42_spec_phase3_packages_and_ledger.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/42_spec_phase3_packages_and_ledger.md) `[D-1323]` の `HostFsDriver` / `Win32JobExecDriver` 書込時自動カスケード反映・再起動復元・子孫カスケード `rebase` 途中失敗／競合時の状態遷移規則を 100% 維持する。
- **作る成果**:
  1. 単一 SSOT `WorkspaceTaskLedger` 実装、`JjDriver` からの可変 `stackedTaskRegistry` 撤去と純粋不変カスケード結果返却化、`KernelBootstrap` における `WorkspaceTaskLedger.syncWorkingCopyAndCascadeForPcb` 順方向ロック配線、および `syncFromTaskNode` / `onTaskMutated` / `onTaskRemoved` / `attachBoardSyncCallbacks` / `notifyTaskMutated` 双方向同期コールバック機構の完全撤去（`[D-1323]`）。
  2. `StackedTaskManager` の `WorkspaceTaskLedger` 委譲ファサード化と Mode A / Mode B/C 共通配線。
  3. 積層タスク作成・`HostFsDriver` 書込および親編集時の自動カスケード `rebase`・競合遷移・クラッシュ再起動復元の単一台帳統合テスト。
- **開始条件・依存**:
  - `WP-9` 完了済みであること。
- **完了条件・確認方法（Phase 3 完了ゲート）**:
  - 全 7 パッケージで `mise exec -- dart analyze` エラー・警告 0 件、および全 7 パッケージの `dart test`（Kanban デーモン E2E 含む）が pass すること（`E1`）。
  - リポジトリ全体検索で `syncFromTaskNode`, `onTaskMutated`, `onTaskRemoved`, `attachBoardSyncCallbacks`, `notifyTaskMutated`, および `JjDriver.stackedTaskRegistry`（`stackedTaskRegistry` フィールド参照）が 0 件であり、[42_spec_phase3_packages_and_ledger.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/42_spec_phase3_packages_and_ledger.md) §4 の `REQ-06`〜`REQ-08` 全確認項目を満たしていることを確認（`E3`）。
- **統合先・後続への引き渡し**:
  - Phase 3（7 パッケージ境界＋単一 DAG 台帳）完了ベースラインとして Phase 4 の `WP-11` へ引き渡す。
- **未実施・未解決**:
  - なし。

---

### Phase 4: CLI・Web UI モジュール化・共通テスト基盤整備・最終独立統合検証

---

#### `WP-11`: `AcpCliRunner` 4 分割、Kanban Web UI 実アセット分離・`embed_web_assets.dart`・WS イベント種別限定リフレッシュ

- **WP-ID / 目的 / 対応REQ・設計ID / 担当役**:
  - `WP-11` / `acp_cli_runner.dart`（2,280 行）を 4 モジュールへ分割して `E3-5` スキャン対象を拡張し、Kanban Web UI を実 `.html`/`.css`/`.js` ソース＋決定論的生成スクリプト `tool/embed_web_assets.dart` へ分離した上で WebSocket イベント種別ごとの最小限リフレッシュを実現する / `REQ-09`（`[D-1324]`, `[D-1325]`, `[D-1326]`） / 担当専門役: `fm-dev-develop`
- **必要な入力・参照版**:
  - `WP-10`（Phase 3 完了ゲート）通過時点のワークスペース版
  - 必読仕様: [40_specification.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/40_specification.md) §5.3・§6.3、[42_spec_phase4_cli_ui_and_tests.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/42_spec_phase4_cli_ui_and_tests.md) `[D-1324]`, `[D-1325]`, `[D-1326]`
- **変更する範囲（排他所有ファイル/ディレクトリ）と維持する振る舞い**:
  - 排他所有範囲:
    - `packages/agent_acp/lib/src/cli/{acp_cli_runner,cli_slash_commands,cli_session_renderer,cli_permission_and_stdin}.dart`
    - `packages/agent_acp/test/{stage3_architecture_and_purity_test,acp_cli_and_purity_test,acp_reasoning_effort_and_cli_test,acp_stage3_team_and_cli_test,cli_context_inspect_and_bot_commands_test}.dart`（`E3-5` の `packages/agent_acp/lib/src/cli/*.dart` 全件走査＋`E3-4` の `packages/agent_workbench/web/**` 外部 URL 検査追加を含む）
    - 新規 `packages/agent_workbench/web/{index.html,styles.css,js/01_state_and_api.js,js/02_pane_chat_team.js,js/03_pane_kanban_board.js,js/04_pane_persona_growth.js,js/05_ws_and_init.js}`
    - 新規 `packages/agent_workbench/tool/embed_web_assets.dart`
    - 生成・整理 `packages/agent_workbench/lib/src/kanban_ui_assets.dart`（旧 `kanban_ui_script.dart` / `kanban_ui_styles.dart` は統合削除しバレル更新）
    - テスト: `packages/agent_workbench/test/{kanban_workbench_ui_test,kanban_workbench_server_test,kanban_unit_and_security_test}.dart`
  - 維持する振る舞い:
    - `AcpCliRunner` の公開メソッド署名（`run`, `writeProcessesSnapshot`, `writeTurnEndedSummary`）・18 種スラッシュコマンド・承認プロンプト・`context inspect`、単一 `.exe` の実行時 `web/` 非依存性、外部 `https?://` URL 0 件、インライン `on*=` 0 件、CSP 準拠、`escapeHtml` XSS 防御、および [42_spec_phase4_cli_ui_and_tests.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/42_spec_phase4_cli_ui_and_tests.md) `[D-1326]` のキャッシュ失効トリガ（ペルソナ切替・`Reload Context`・昇格／Revert・WS 再接続 `snapshot`）を 100% 維持する。
- **作る成果**:
  1. `AcpCliRunner` 4 ファイル分割と `E3-5` 全分割 CLI ファイル走査拡張（`[D-1324]`）。
  2. `packages/agent_workbench/web/**` 実アセット分割、CRLF→LF 正規化・決定論的バンドル生成＆`--check` 付き `tool/embed_web_assets.dart`、および生成一致自動テスト（`[D-1325]`）。
  3. WS イベント種別限定リフレッシュ（`board_event` / `session_update` 時の Pane 3 重複 API ゼロ化、`growth_event` 対象判定、`[D-1326]`）とその自動テスト。
- **開始条件・依存**:
  - `WP-10` 完了済みであること。
- **完了条件・確認方法**:
  - `mise exec -- dart run packages/agent_workbench/tool/embed_web_assets.dart --check` が終了コード `0` で成功すること（`E1`）。
  - `mise exec -- dart analyze` がエラー・警告 0 件であり、`packages/agent_workbench/test` および `packages/agent_acp/test`（`E3-4`, `E3-5` 含む）が全件 pass すること（`E1`）。
  - CLI 4 分割、実 `.html`/`.css`/`.js` 構成、WS イベント種別ごとの RPC 発行整理をコード確認（`E3`）。
- **統合先・後続への引き渡し**:
  - 全製品機能・UI リファクタリング完了状態として直列後続の `WP-12`（テスト共通基盤・最終文書整備）へ引き渡す。
- **未実施・未解決**:
  - なし。

---

#### `WP-12`: 共通テストハーネス（`test/support/`）整備・`safeDeleteDir` 全置換・7 パッケージ設定／`README.md`／純度テスト最終化

- **WP-ID / 目的 / 対応REQ・設計ID / 担当役**:
  - `WP-12` / 各パッケージの `test/support/` に共通テストハーネスを整備して重複モックを統合し、Windows 一時ディレクトリ削除フレーク要因である生の `deleteSync(recursive: true)` を全パッケージで `safeDeleteDir` へ統一した上で、`README.md`・`mise.toml`・ルート `pubspec.yaml`・`stage3_architecture_and_purity_test.dart` を最終 7 パッケージ構成へ完全整合させる / `REQ-10`（`[D-1327]`, `[D-1328]` 実装側） / 担当専門役: `fm-dev-develop`
- **必要な入力・参照版**:
  - `WP-11` 完了時点のワークスペース版
  - 必読仕様: [30_requirement.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/30_requirement.md) §1.2・§2 `REQ-10`、[40_specification.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/40_specification.md) §1.2、[42_spec_phase4_cli_ui_and_tests.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/42_spec_phase4_cli_ui_and_tests.md) `[D-1327]`, `[D-1328]`
- **変更する範囲（排他所有ファイル/ディレクトリ）と維持する振る舞い**:
  - 排他所有範囲:
    - 新規 `packages/agent_wire/test/support/wire_test_support.dart`
    - 新規 `packages/agent_kernel/test/support/kernel_test_support.dart`（必要時）および `packages/agent_domain/test/support/domain_test_support.dart`（必要時）
    - 新規 `packages/agent_drivers/test/support/driver_test_support.dart`
    - 新規 `packages/agent_runtime/test/support/runtime_test_support.dart`
    - 新規 `packages/agent_acp/test/support/acp_test_support.dart`
    - 新規 `packages/agent_workbench/test/support/workbench_test_support.dart`
    - 更新 `packages/*/test/**_test.dart`（`agent_drivers/test/` 内の一時ディレクトリ `deleteSync(recursive: true)` 全 22 ファイルをはじめ、全 7 パッケージの一時ディレクトリ再帰 `deleteSync` を `safeDeleteDir` へ置換し、散在する重複 Fake `LlmDriver` / `FixedContextWindowSource` / `jj` 初期化ボイラープレートを `test/support/` へ統合。単一通常ファイル削除 `File(...).deleteSync()` やジャンクション単体削除テストは対象外として維持）
    - 最終整合更新: ルート `pubspec.yaml`, `mise.toml`, `README.md`（7 パッケージ構成表・`dart run packages/agent_workbench/bin/acp_kanban_app.dart` 起動例・全 7 パッケージ `dart test` 手順）, `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（`E3-1`〜`E3-5` 全項目の最終点検）
  - 維持する振る舞い:
    - 製品公開 `lib/` にテスト用サポートコードを混入させないこと、および既存の全テストケースの検証意図・カバレッジを一切削らないこと。
- **作る成果**:
  1. パッケージ別 `test/support/` 共通ハーネス群と重複モック統合（`[D-1327]`）。
  2. 全 7 パッケージのテストにおける一時ディレクトリ生 `deleteSync(recursive: true)` の `safeDeleteDir` 統一（`[D-1327]`）。
  3. ルート `pubspec.yaml`・`mise.toml`・`README.md`・`stage3_architecture_and_purity_test.dart` の最終 7 パッケージ完全整合（`[D-1328]`）。
- **開始条件・依存**:
  - `WP-11` 完了済みであること。
- **完了条件・確認方法**:
  - `mise exec -- dart pub get`、`mise exec -- dart analyze` がエラー・警告 0 件であること（`E1`）。
  - `packages/*/test/` 配下で一時ディレクトリに対する `.deleteSync(recursive: true)` が 0 件であることを検索確認し、実装者の内側確認として全 7 パッケージの `dart test` が pass することを確認（`E1` + `E3`）。
- **統合先・後続への引き渡し**:
  - 全実装完了（`Implementer state: implemented` 候補）の確定コミット／スナップショットを、独立検証担当 `fm-dev-tester` の `WP-13` へ引き渡す。
- **未実施・未解決**:
  - なし。

---

#### `WP-13`: 全 7 パッケージ品質・純度および Windows AOT 3 バイナリ先行ビルド＆クリーン `PATH` 独立統合検証

- **WP-ID / 目的 / 対応REQ・設計ID / 担当役**:
  - `WP-13` / 実装担当から独立した専門試験役として、最終 7 パッケージ構成に対する依存解決・静的解析・Web アセット決定論同期・Windows AOT 3 `.exe` 先行再ビルド・全 7 パッケージ自動テスト・`E3-1`〜`E3-5` 純度検証・クリーン `PATH` 単体起動＆NDJSON 純度検証を一貫実行し、受入判定用の実行証跡を確定する / `REQ-01`〜`REQ-10` 全件（特に `REQ-10`, `[D-1328]`, 合意 `B-04` 上限） / 担当専門役: **`fm-dev-tester`**
- **必要な入力・参照版**:
  - `WP-12` 完了・Lv.2 `fm-dev-implement` leader による全 WP 差分照合済みのワークスペース版
  - 必読仕様: [30_requirement.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/30_requirement.md) §2（`REQ-01`〜`REQ-10`）・§3（`B-04` 検証上限と対象外）、[42_spec_phase4_cli_ui_and_tests.md](file:///e:/programming/AI_generative/fm-agent-kernel/docs/plan_20261202_refactoring/42_spec_phase4_cli_ui_and_tests.md) §3
- **変更する範囲（排他所有ファイル/ディレクトリ）と維持する振る舞い**:
  - **製品コード・計画文書・テストコードの変更は原則行わない**（ビルド成果物 `build/*.exe` の再生成および独立実行観測のみ。不具合・回帰を検出した場合は自分で製品コードを修正せず、再現コマンドと期待／実際の差分を Lv.2 `fm-dev-implement` leader へ返却する）。
  - 検証の対象外（`B-04` 合意遵守）: 実クラウド／実ローカル LLM サーバーへのライブ通信、実ブラウザ GUI/Headless 操作（`E2`）、性能ベンチマーク（`E4`）は実施しない。
- **作る成果**:
  - 対象ソース版（Git commit / 作業ツリー状態）に紐付いた以下の独立実行証跡レポート（`90_status.md` 転記用アンカー付き結果）:
    1. 依存解決・静的解析結果（全 7 パッケージ エラー・警告 0 件）
    2. Web UI アセット同期チェック結果（`embed_web_assets.dart --check` 終了コード `0`）
    3. Windows AOT 3 バイナリ最新ビルド生成結果（`build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe` の生成と更新時刻／サイズ確認）
    4. 全 7 パッケージ単体・統合テスト全件実行結果（`E3-1`〜`E3-5` およびクリーン `PATH` AOT 3 バイナリ単体起動・NDJSON 純度テストを含む）
    5. 横断構造検査（`E3`：生 `jj` 0 件、レガシー 3 種残存 0 件、一時ディレクトリ生 `deleteSync(recursive: true)` 0 件、7 パッケージ `pubspec.yaml` 依存上限一致）の独立確認結果
- **開始条件・依存**:
  - `WP-1` 〜 `WP-12` がすべて完了し、Lv.2 `fm-dev-implement` leader により成果物実体が照合されていること。
- **完了条件・確認方法（厳守すべき実行順序）**:
  > **重要（ビルド先行順序の厳守）**: `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` 内の `Stage 3 E1 AOT 3-Binary Standalone & NDJSON Purity` グループはディスク上の `build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe` を直接起動して検査する。古いバイナリの誤検査や不在失敗を防ぐため、**必ずステップ 3 の `mise run build` を先に実行してからステップ 4 の `stage3_architecture_and_purity_test.dart`（および全パッケージ `dart test`）を実行すること**。
  1. `mise exec -- dart pub get`（終了コード `0`）
  2. `mise exec -- dart analyze`（全 7 パッケージで issue 0 件）
  3. `mise exec -- dart run packages/agent_workbench/tool/embed_web_assets.dart --check`（終了コード `0`）
  4. **`mise run build`**（または `--force` 相当で `build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe` の全 3 本を最新ソースから再コンパイル成功させる）
  5. 外部 API キー干渉を除いた隔離環境で全 7 パッケージのテストを実行し全件 pass すること:
     `mise exec -- dart test packages/agent_wire/test packages/agent_kernel/test packages/agent_domain/test packages/agent_drivers/test packages/agent_runtime/test packages/agent_acp/test packages/agent_workbench/test`
     （うち `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` にて `E3-1`〜`E3-5` および `dart`/`mise` 除外クリーン `PATH` での 3 `.exe` 単体起動・`--help`・`initialize`・`KANBAN_READY`・並列 `WorkspaceWorker` + `stdio` MCP 下の `stdout` 100% NDJSON 純度＆秘密非漏洩が pass することを個別にも明示確認する）
- **統合先・後続への引き渡し**:
  - 全確認の実行コマンド・期待／実際・証跡参照を Lv.2 `fm-dev-implement` leader へ返却する。leader は `90_status.md` と `env_manifest.md` を照合・更新した上で、独立受入判定役 **`fm-dev-acceptance`** を起動し、全 REQ `pass` 後に完了処理役 **`fm-dev-release`** へ引き渡す。
- **未実施・未解決**:
  - なし。

---

## 5. 現在の着手可否と段階進行サマリ

| 区分 | 対象 WP | 条件・理由 |
| --- | --- | --- |
| **implement 開始時に直ちに着手可能な作業** | `WP-1`（`fm-dev-develop`） | 前提となる要求（`REQ-01`〜`REQ-10`、合意 `B-01`〜`B-04`）および詳細設計（`[D-1301]`〜`[D-1328]`）はすべて確定済みであり、外部依存なく最初に開始できる（計画工程としては `PT-04` `fm-dev-reviewer` レビュー完了・利用者計画承認後に `implement` 工程で起動）。 |
| **先行 WP 完了待ちの作業（Phase 2）** | `WP-2` ∥ `WP-3` → `WP-4` → `WP-5` → `WP-6` | `WP-1` で Ring 0 の単一 IF・`prepareFrameForModelAsync`・`SyscallArgsReader` を確定させてから `WP-2` / `WP-3`（並列可）へ進み、両者完了後に `WP-4` → `WP-5` → `WP-6` を直列実行する。 |
| **先行 Phase ゲート完了待ちの作業（Phase 3）** | `WP-7` → `WP-8` → `WP-9` → `WP-10` | Phase 2 全ゲート（`WP-6`）通過後、ルート `pubspec.yaml` とパッケージ間 import の競合を防ぐため厳密直列で実行する。 |
| **先行 Phase ゲート完了待ちの作業（Phase 4）** | `WP-11` → `WP-12` → `WP-13` | Phase 3 全ゲート（`WP-10`）通過後、`WP-11`（CLI/UI）→ `WP-12`（`test/support/`・最終整合）を完了させ、最後に `WP-13`（`fm-dev-tester`）が `mise run build` 先行で全 7 パッケージ＋AOT 3 `.exe` を独立検証する。 |
