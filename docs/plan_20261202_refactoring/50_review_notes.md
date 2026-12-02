# 50_review_notes — 独立計画レビュー記録（`plan_20261202_refactoring`）

## 1. 初回計画レビュー概要（`PT-04`）

- **対象プラン**: `docs/plan_20261202_refactoring`（Full 区分）
- **担当役**: Lv.3 `fm-dev-reviewer`
- **基準ソース版**: Git HEAD `d7f0417c54f74dde9152847a9992e303132519c9`（Phase 1 完了コミット `a7366d1` 反映済み）＋計画文書一式（`refactoring_audit.md`, `10_claim.md`, `20_app_requirement.md`, `30_requirement.md`, `40_specification.md`, `42_spec_phase2_core_and_splits.md`, `42_spec_phase3_packages_and_ledger.md`, `42_spec_phase4_cli_ui_and_tests.md`, `41_work_packages.md`）
- **次に進みたい作業**:
  1. 計画工程（`fm-dev-plan`）内での `Must-fix` 解消・必要に応じた差分再レビュー・`60_review_packet.md` および `env_manifest.md` 作成を経た `ready` 返却
  2. 次工程 `fm-dev-implement` による `WP-1` 〜 `WP-13` の実装・独立統合検証・独立受け入れ
- **今回の確認ゴール**:
  `refactoring_audit.md` の Phase 2・3・4 残課題および利用者確定合意 `B-01`〜`B-04` が `REQ-01`〜`REQ-10`・`[D-1301]`〜`[D-1328]`・`WP-1`〜`WP-13` に過不足なく無矛盾に落とし込まれ、実コード構造・依存関係・ロック階層に照らして `fm-dev-implement` を安全に開始できる状態か判定する。

### 1.1 判定サマリ（指摘件数・現在状況）

| 区分 | 初回（`PT-04`） | 差分再レビュー後（`PT-06` 現在） | 所見 ID と状態 | 計画進行への扱い（通常モード） |
| --- | ---: | ---: | --- | --- |
| `Critical` | **0 件** | **0 件**（新規 0） | — | — |
| `Must-fix` | **4 件** | **残存 0 件**（解消 4 / 継続 0 / 新規 0） | `RV-001`（解消）, `RV-002`（解消）, `RV-003`（解消）, `RV-004`（解消） | **全件解消済み（設計・WP 上の進行阻害 0 件）** |
| `Suggest` | **4 件** | **4 件**（新規 0） | `RV-005`, `RV-006`, `RV-007`, `RV-008`（見送り記録保持） | 任意の改善提案（通常モードのためゲート外・見送り可） |
| 未確認事項 | **0 件** | **0 件**（技術前提） | — | Lv.2 plan leader が `60_review_packet.md`・`env_manifest.md` を作成・照合して `ready` 返却可能 |

---

## 2. 観点別確認結果と進められる範囲

### 2.1 監査レポート（Phase 2・3・4）および合意 `B-01`〜`B-04` の網羅性・境界規律
- **網羅性（漏れ 0 件）**:
  - Phase 2 対象（監査 §2 残項目 #4 Bootstrap/Context 乖離・#7 Ollama `/api/show` 二重通信＆`CONNECTION_FAILED`、LLM 共通 HTTP/SSE/Endpoint/`LlmChatSyscallExecutor`、生 `jj` 呼び出し 9 ファイル排除、God クラス分割、型付きリーダ 3 種、Stage 1〜3 レガシー 3 種完全削除 `B-03`）は `REQ-01`〜`REQ-05`（`[D-1301]`〜`[D-1315]`, `WP-1`〜`WP-6`）に漏れなく対応している。
  - Phase 3 対象（`packages/agent_wire` 創設＋JSON-RPC 3 重実装＆`SecretRedactor` 一本化、`packages/agent_workbench` 分離＋`bin/acp_kanban_app.dart` 完全移設 `B-02`、`packages/agent_domain` 新設による 8 ドメイン要素分離 `B-01`、`AuditLogSink` / `PayloadSpillBackend` 抽象化、`BoardCard` 完全不変化＋単一 DAG 台帳化）は `REQ-06`〜`REQ-08`（`[D-1316]`〜`[D-1323]`, `WP-7`〜`WP-10`）に漏れなく対応している。
  - Phase 4 対象（`acp_cli_runner.dart` 4 分割、Kanban Web UI 実 `.html`/`.css`/`.js` 分離＋決定論的生成スクリプト＋重複 RPC 削減、`test/support/` 共通ハーネス＋Windows `safeDeleteDir` 統一、7 パッケージ全体解析・テスト・純度検査・AOT 3 `.exe` クリーン `PATH` 検証 `B-04`）は `REQ-09`〜`REQ-10`（`[D-1324]`〜`[D-1328]`, `WP-11`〜`WP-13`）に漏れなく対応している。
- **過剰ゲート・対象外混入の有無（混入 0 件）**:
  - 合意にない性能数値目標やハードな行数上限ゲートの新設はなく、`B-04` で対象外と合意された実 LLM ライブ通信・実ブラウザ操作（`E2`）も必須条件へ昇格していない（`30_requirement.md` §1.3・§3.2、`42_spec_phase4_cli_ui_and_tests.md` §3、`41_work_packages.md` `WP-13` で一貫維持）。

### 2.2 ID 一意性・`pubspec.yaml` 依存・WP 並列排他・ビルド順序の検証結果
- **ID 定義一意性（重複 0 件）**:
  - `30_requirement.md` の `REQ-01`〜`REQ-10`（計 10 件）および `42_spec_*.md` 内の行頭定義 `D-1301`〜`D-1328`（Phase 2: 15 件、Phase 3: 8 件、Phase 4: 5 件、計 28 件）はすべて一意であり重複 0 件であることを機械確認した。
- **7 パッケージ `pubspec.yaml` 外部依存の妥当性**:
  - 実コード全 `import 'package:...'` を走査した結果、`agent_wire`（`path`）、`agent_kernel`（`collection`, `crypto`, `meta`, `path`）、`agent_domain`（`crypto`, `meta`, `path`；`context_assembler.dart` と `session_key.dart` が `package:crypto/crypto.dart` を使用）、`agent_drivers`（`crypto`, `ffi`, `glob`, `html`, `http`, `path`, `yaml`；`web_fetch_driver.dart` の `meta` は既存の `// ignore: depend_on_referenced_packages` 付き）、`agent_runtime`（`meta`, `path`；`kernel_bootstrap.dart` の `@visibleForTesting` に対応する `meta` 追加済み）、`agent_acp`（`args`, `path`）、`agent_workbench`（`args`, `path`）のすべてで不足依存・禁止エンジン依存ともに 0 件である。また移設対象の Kanban テスト全 5 本（`kanban_*_test.dart`）も実コード上でエンジンパッケージ import が 0 件であることを確認した。
- **WP 排他所有権と `WP-13` ビルド先行順序**:
  - 唯一の並列可能区間である `WP-2` ∥ `WP-3` は、`WP-2` が `llm_drivers.dart`・`lib/src/llm/**`・LLM 系テスト 8 本（`page_freshness_and_window_test.dart` 含む）、`WP-3` が `fs_jj_drivers.dart`・`skill_drivers.dart`・`agent_drivers.dart`・`lib/src/{jj,fs,skills,memory}/**`・FS/JJ/Skill 系テスト 9 本を所有しており、同時編集ファイルの重複は 0 件である（`WP-1` による `page_freshness_and_window_test.dart` 署名追従は `WP-2` 開始前に直列完了する）。
  - `WP-13` で `mise run build` を `dart test` より先に実行する順序規定は、`stage3_architecture_and_purity_test.dart` 後半の AOT 3 バイナリ単体起動グループが `build/*.exe` を直接実行する実コード構造と完全に整合している。

### 2.3 代表シナリオ・反例・状態失効後の扱い
- 代表シナリオ **S-1, S-2, S-3, S-6**、および反例（非再入 `AsyncMutex` 保持中の `jj` 呼び出しにおける `JjCliRunner` 分離、`/api/show` 一時失敗時の `[D-204]` 即時再試行と `[D-1005]` 30 秒負キャッシュの両立、プロンプト実行中 `isPromptActive == true` の `reloadContext` 次ターン境界保留、切断時の未決 JSON-RPC `Completer` 一括 `JsonRpcPeerClosedException` 失敗、Windows CRLF 下での `embed_web_assets.dart --check` LF 正規化比較）は仕様上破綻なく追跡できる。
- 一方、**S-4**（Ring 0 純度検査 `E3-1` と `agent_domain` 分離境界）には `RV-001`・`RV-002`、**S-5**（単一 `WorkspaceTaskLedger` と `JjDriver` の積層カスケード接続）には `RV-003`、**S-3/Phase 2 初期テスト移行**には `RV-004` の具体的な文書間・実コード不一致があるため、これら 4 件の `Must-fix` 解消を開始条件とする。

### 2.4 進められる範囲と開始条件

| 対象範囲 | 判定 | 開始条件 |
| --- | --- | --- |
| `WP-2`, `WP-3`, `WP-4`, `WP-5`, `WP-6`, `WP-7`, `WP-8`, `WP-11`, `WP-12`, `WP-13` の基本設計骨格 | 妥当 | 先行する `PT-04` の `Must-fix` 4 件（`RV-001`〜`RV-004`）を計画文書上で解消し、Lv.2 plan leader が `60_review_packet.md`・`env_manifest.md` を作成して `ready` を確定させること |
| `WP-1`（Ring 0 分割・レガシー単一 IF 統合） | 要修正後 `ready` | `RV-004`（`D-1315` / `WP-1` の実在テストパス修正と `five_tier_skills_and_snapshot_test.dart` 追加、`D-1309` の `dirty_swap.dart` 表記統一）反映後に着手可 |
| `WP-9`（`agent_domain` 8 要素分離・Ring 0 I/O 分離） | 要修正後 `ready` | `RV-001`（`vfs_namespace.dart` の読取専用 `dart:io` 例外規定の `40`/`42` 統一）および `RV-002`（`D-1320` からの `ExecutionPriority` 除外）反映後に着手可 |
| `WP-10`（単一 `WorkspaceTaskLedger` 統合） | 要修正後 `ready` | `RV-003`（`JjDriver` ⇄ `WorkspaceTaskLedger` の逆依存なし接続 IF・自動カスケード結果反映経路・ロック階層整合、`WP-10` 編集範囲拡張、`onTaskRemoved` 名称修正）反映後に着手可 |

---

## 3. 指摘一覧 — 進行を妨げる不足・矛盾（`Must-fix`：4 件）

### `RV-001`: Ring 0 (`packages/agent_kernel/lib/`) における `dart:io` 許容範囲の文書間矛盾（`VfsNamespace` シンボリックリンク実体解決との衝突）

```text
所見ID: RV-001
指摘レベル: Must-fix
分類 / 対象版 / 対象箇所: 進行を妨げる不足・矛盾（Must-fix） / Git HEAD d7f0417c54f74dde9152847a9992e303132519c9 / 40_specification.md §1.1 #2、42_spec_phase3_packages_and_ledger.md §4 #3、42_spec_phase4_cli_ui_and_tests.md D-1328 #4（対照: 20_app_requirement.md §4.2 #4、41_work_packages.md WP-9）
Evidence class / Evidence: E3 / docs/plan_20261202_refactoring/20_app_requirement.md:"VfsNamespace` のホストシンボリックリンク解決 I/O の廃止", docs/plan_20261202_refactoring/40_specification.md:"dart:io` の `File` / `Directory` / `Process` / `HttpClient` / `Socket` および `dart:ffi` を `lib/` 内に一切 import しない", docs/plan_20261202_refactoring/42_spec_phase3_packages_and_ledger.md:"`packages/agent_kernel/lib/` 内の `dart:io`（`File`/`Directory`/`Process`/`Socket`/`HttpClient`）および `agent_domain` import が **0 件**", docs/plan_20261202_refactoring/42_spec_phase4_cli_ui_and_tests.md:"`dart:io` ホストファイル/プロセス I/O ゼロ", docs/plan_20261202_refactoring/41_work_packages.md:"`vfs_namespace.dart` 以外の全 `agent_kernel/lib/**` ファイルで `dart:io` import 0 件とする", packages/agent_kernel/lib/src/vfs_namespace.dart:"import 'dart:io';"
未実施・未解決: 20_app_requirement.md §4.2 #4 および 41_work_packages.md WP-9 では「vfs_namespace.dart のシンボリックリンク・NTFS ジャンクション実体検査（読取専用 dart:io、[D-008]）は Ring 0 TCB の必須責務として維持し、I/O 分離対象は AuditLogger と IoPayloadCapper のみ」と定めている一方、設計正本である 40_specification.md §1.1 #2・42_spec_phase3 §4 #3・42_spec_phase4 D-1328 #4 は「packages/agent_kernel/lib/ 内に dart:io の File / Directory 等を一切 import しない（0 件であることを E3-1 で確認）」と規定しており、実コードの vfs_namespace.dart（import 'dart:io'; Directory / File / Link / FileSystemEntity 使用）と直接矛盾している。
次の作業への影響: WP-9・WP-12 で E3-1 純度テストを 40 / 42_spec_phase3 の記述どおり実装すると vfs_namespace.dart が必ず違反となってテストが失敗し、逆に vfs_namespace.dart を除外すると WP-13・Acceptance で 40 / 42 の確認条件と不一致になる。
対応候補 / 解消を確認する方法: 【対応担当候補: fm-dev-architect】40_specification.md §1.1 #2、42_spec_phase3_packages_and_ledger.md §4 #3、42_spec_phase4_cli_ui_and_tests.md D-1328 #4 を修正し、「packages/agent_kernel/lib/ 内での dart:io import は vfs_namespace.dart の読取専用パス・シンボリックリンク実体解決（[D-008]）のみを唯一の許容例外とし、vfs_namespace.dart 以外の全ファイルで dart:io import 0 件、かつ agent_kernel/lib/ 全体でホストファイル書込・Process・HttpClient・HttpServer・Socket・stdout 参照 0 件」へ 20_app_requirement.md・WP-9 と完全統一する。改訂後の 3 文書該当箇所を照合して解消を確認する。
```

---

### `RV-002`: `42_spec_phase3_packages_and_ledger.md` `D-1320` における `ExecutionPriority` 移設記述と実コード Ring 0 依存の矛盾

```text
所見ID: RV-002
指摘レベル: Must-fix
分類 / 対象版 / 対象箇所: 進行を妨げる不足・矛盾（Must-fix） / Git HEAD d7f0417c54f74dde9152847a9992e303132519c9 / 42_spec_phase3_packages_and_ledger.md D-1320 #7（対照: 41_work_packages.md WP-9、実コード session_key.dart / execution_priority.dart / pcb.dart / syscall_gate.dart）
Evidence class / Evidence: E3 / docs/plan_20261202_refactoring/42_spec_phase3_packages_and_ledger.md:"7. `session_key.dart`（`SessionKey`, `ExecutionPriority`）", docs/plan_20261202_refactoring/41_work_packages.md:"`packages/agent_kernel/lib/src/execution_priority.dart`（`ExecutionPriority`）は Ring 0 の `pcb.dart`・`syscall_gate.dart` が直接参照するため `agent_kernel` に残し", packages/agent_kernel/lib/src/session_key.dart:"final class SessionKey {", packages/agent_kernel/lib/src/execution_priority.dart:"enum ExecutionPriority implements Comparable<ExecutionPriority>", packages/agent_kernel/lib/src/pcb.dart:"ExecutionPriority executionPriority;", packages/agent_kernel/lib/src/syscall_gate.dart:"ExecutionPriority get effectivePriority =>"
未実施・未解決: 42_spec_phase3_packages_and_ledger.md D-1320 は packages/agent_domain へ移設する第 7 要素を「session_key.dart（SessionKey, ExecutionPriority）」と記述しているが、実コードでは session_key.dart に ExecutionPriority は存在せず別ファイル execution_priority.dart に定義されており、かつ Ring 0 コアの pcb.dart と syscall_gate.dart が ExecutionPriority を直接参照している。41_work_packages.md WP-9 には注記があるものの、詳細 IF の唯一の正本と位置付けられた 42_spec_phase3 D-1320 が未修正のまま食い違っている。
次の作業への影響: D-1320 の記述に従って ExecutionPriority を agent_domain へ移設すると、pcb.dart / syscall_gate.dart から agent_domain への禁止逆依存（REQ-08 受入条件 1 および E3-1 違反）またはコンパイルエラーが発生する。
対応候補 / 解消を確認する方法: 【対応担当候補: fm-dev-architect】42_spec_phase3_packages_and_ledger.md D-1320 #7 を「7. session_key.dart（SessionKey のみ。なお execution_priority.dart の ExecutionPriority は pcb.dart および syscall_gate.dart が直接参照するため agent_kernel に残す）」へ修正し、WP-9 および実コードと一致させる。
```

---

### `RV-003`: 単一 `WorkspaceTaskLedger` 統合（`D-1323` / `WP-10`）における `JjDriver` 層間接続 IF・カスケード結果反映経路・ロック階層・対象テスト／識別子の不整合

```text
所見ID: RV-003
指摘レベル: Must-fix
分類 / 対象版 / 対象箇所: 進行を妨げる不足・矛盾（Must-fix） / Git HEAD d7f0417c54f74dde9152847a9992e303132519c9 / 42_spec_phase3_packages_and_ledger.md D-1323、41_work_packages.md WP-10（排他編集範囲・成果物・完了確認条件）
Evidence class / Evidence: E3 / docs/plan_20261202_refactoring/42_spec_phase3_packages_and_ledger.md:"D-1323: 単一 `WorkspaceTaskLedger`（SSOT）による `BoardCoordinator` と `StackedTaskManager` ファサード統合", docs/plan_20261202_refactoring/41_work_packages.md:"#### `WP-10`: 単一 `WorkspaceTaskLedger`（SSOT）統合と `StackedTaskManager` ファサード化", packages/agent_drivers/lib/src/jj/jj_driver.dart:"if (stackedTaskRegistry != null && changeId.isNotEmpty) {", packages/agent_drivers/lib/src/jj/jj_driver.dart:"Future<SyscallError?> _refreshTaskNodeMetadataLocked(", packages/agent_runtime/lib/src/stacked_task_manager.dart:"StackedTaskRemovedCallback? onTaskRemoved,", packages/agent_runtime/test/reasoning_effort_runtime_integration_test.dart:"coordinator.syncFromTaskNode("
未実施・未解決: 実コードとの照合により、D-1323 および WP-10 に以下の 4 点の具体的な設計・範囲不整合が確認された。
  1. 層境界と逆依存制約: D-1323 #1 は「JjDriver 等が参照する読み取りビュー（または StackedTaskNode 射影）は ledger.getTaskProjection(taskId) / ledger.descendantsInTopologicalOrder(taskId) からオンデマンド導出する」と記述しているが、JjDriver は下位パッケージ packages/agent_drivers に属し、WorkspaceTaskLedger は上位 packages/agent_runtime に属するため、JjDriver から WorkspaceTaskLedger を直接参照することはできない（逆依存禁止）。現在 JjDriver は StackedTaskRegistry? stackedTaskRegistry フィールド（agent_domain 移設対象）を保持している。
  2. 射影インプレース更新の消失とロック逆転リスク: 実コードの JjDriver.syncWorkingCopySnapshotForPcb(pcb) は Level 2 ロック（JjDriver._mutex.synchronized）内部で stackedTaskRegistry!.findByWorkingChangeId(changeId) と descendantsInTopologicalOrder を引き、_syncTaskNodeAndCascadeLocked -> _refreshTaskNodeMetadataLocked 内で StackedTaskNode の可変フィールド（commitId, hasConflicts, conflictedFiles, lastSyncedOpId, state）をインプレース変更している。StackedTaskRegistry の二重保持を廃止し一時的な StackedTaskNode 射影を返すだけにすると、HostFsDriver 書込時等の自動カスケードで更新された子孫メタデータと conflict 遷移が単一正本 WorkspaceTaskLedger._cards（イミュータブル BoardCard）へ書き戻されず消失する。逆に Level 2 ロック内から Level 1 ロック（WorkspaceTaskLedger._cardMutex）を取得して書き戻すと、40_specification.md §4.2 のロック階層（Level 1 -> Level 2）に違反しデッドロックを起こす。
  3. WP-10 排他編集範囲の不足: D-1323・WP-10 の変更対象ファイルに packages/agent_domain（必要に応じたトポロジ読取 IF 定義等）や packages/agent_drivers/lib/src/jj/*（JjDriver 側の stackedTaskRegistry 依存整理）が含まれていない。さらに実コードで coordinator.syncFromTaskNode(...) と onTaskMutated を直接呼んでいる packages/agent_runtime/test/reasoning_effort_runtime_integration_test.dart が WP-10 の編集対象テスト一覧から漏れており、syncFromTaskNode 削除時にコンパイルエラーとなる。
  4. 削除対象コールバック名の誤記: D-1323 #1 および WP-10（成果物・完了確認検索語）は「StackedTaskManager.onTaskDeleted」の削除と 0 件検索を指定しているが、実コード（stacked_task_manager.dart）の識別子名は「onTaskRemoved」（StackedTaskRemovedCallback / _onTaskRemoved / _handleLegacyTaskRemoved）であり、onTaskDeleted は存在しない。
次の作業への影響: WP-10 の実装時に、agent_drivers -> agent_runtime の逆依存禁止・Level 1 -> Level 2 ロック階層・HostFsDriver 書込後の自動カスケード同期維持を同時に満たす IF が未確定となり、かつ排他所有範囲外のファイル（agent_drivers/jj/* や reasoning_effort_runtime_integration_test.dart）を編集できず WP-10 完了ゲートが通過できない。
対応候補 / 解消を確認する方法: 【対応担当候補: fm-dev-architect + fm-dev-taskplanner】
  (a) D-1323 に JjDriver（agent_drivers）と WorkspaceTaskLedger（agent_runtime）の逆依存なし・ロック階層順守の接続設計を明記する（例: JjDriver は台帳ミューテーション責務や StackedTaskRegistry 直接書き換えを持たず純粋に VCS スナップショット・カスケード結果値 StackedCascadeTaskResult 等を返す API とし、HostFsDriver の書込完了後カスケード同期や stack_*/board_* 操作は runtime 側の WorkspaceTaskLedger が Level 1 _cardMutex -> Level 2 JjDriver._mutex の順で結果を受け取って BoardCard 台帳＋BoardCardStore を更新する構造、または agent_domain にロック非取得スナップショット参照 IF を置いて Level 1 -> Level 2 順を崩さない反映手続きを規定する）。
  (b) WP-10 の排他所有範囲に、必要な packages/agent_domain/lib/src/stacked_task.dart・packages/agent_drivers/lib/src/jj/*・packages/agent_drivers/test/jj_workspace_merge_stacked_test.dart、および packages/agent_runtime/test/reasoning_effort_runtime_integration_test.dart を追加する。
  (c) D-1323 と WP-10 の削除確認識別子を「onTaskDeleted」から実コードの「onTaskRemoved」（および attachBoardSyncCallbacks, notifyTaskMutated）へ修正する。
```

---

### `RV-004`: Phase 2 仕様書（`42_spec_phase2_core_and_splits.md` `D-1301` / `D-1309` / `D-1315`）および `WP-1` における実在ファイルパス誤記と更新対象テスト漏れ

```text
所見ID: RV-004
指摘レベル: Must-fix
分類 / 対象版 / 対象箇所: 進行を妨げる不足・矛盾（Must-fix） / Git HEAD d7f0417c54f74dde9152847a9992e303132519c9 / 42_spec_phase2_core_and_splits.md D-1301・D-1309・D-1315、41_work_packages.md WP-1
Evidence class / Evidence: E3 / docs/plan_20261202_refactoring/42_spec_phase2_core_and_splits.md:"6. `packages/agent_runtime/test/jj_workspace_merge_stacked_test.dart` (L221): `ProcessAwarePageFreshnessChecker` 型参照を `PageFreshnessChecker` へ更新。", docs/plan_20261202_refactoring/42_spec_phase2_core_and_splits.md:"旧 `lib/src/context_pager.dart` と `lib/src/dirty_page_swapper.dart` は", docs/plan_20261202_refactoring/42_spec_phase2_core_and_splits.md:"なお `ModelIdentifier` は `agent_kernel` の `canonical_ir.dart` に留まり", docs/plan_20261202_refactoring/41_work_packages.md:"- 既存テスト 11 ファイル:", packages/agent_drivers/test/jj_workspace_merge_stacked_test.dart:"final fresh1 = await checker.checkFreshnessForProcess(", packages/agent_drivers/test/five_tier_skills_and_snapshot_test.dart:"final freshnessMap = await checker.checkFreshnessForProcess(", packages/agent_kernel/lib/src/dirty_swap.dart:"abstract interface class DirtySwapBackend {", packages/agent_kernel/lib/src/llm_driver.dart:"class ModelIdentifier {"
未実施・未解決: 実ファイルと照合した結果、以下の具体的な不一致・漏れがある。
  1. D-1315 更新対象テスト #6 のパッケージパス・変更内容の誤記: `packages/agent_runtime/test/jj_workspace_merge_stacked_test.dart` は存在せず、実在パスは `packages/agent_drivers/test/jj_workspace_merge_stacked_test.dart` である。また同テストは `ProcessAwarePageFreshnessChecker` 型参照ではなく `checker.checkFreshnessForProcess(<ContextPage>[page], pcb: childPcb)`（2 箇所）を呼び出している。
  2. `five_tier_skills_and_snapshot_test.dart` の漏れ: `packages/agent_drivers/test/five_tier_skills_and_snapshot_test.dart` も `checker.checkFreshnessForProcess(...)` を直接呼び出しているが、D-1315 の更新対象一覧にも WP-1（および WP-2 / WP-3）の排他編集テスト一覧にも含まれていない。`ProcessAwarePageFreshnessChecker` 削除に伴い `checkFreshness(cleanPages, {ProcessControlBlock? pcb})` へ一本化すると、同テストが未更新のままコンパイルエラーとなる。
  3. D-1309・D-1301 の実在ファイル名・IF 名誤記: D-1309 は現行ファイルを「旧 `lib/src/dirty_page_swapper.dart`」・契約を「`DirtySwapStore`」と記載しているが、実在ファイルは `packages/agent_kernel/lib/src/dirty_swap.dart`・IF 名は `DirtySwapBackend` である（WP-1 側は `lib/src/dirty_swap.dart` と記載されており文書間でも不一致）。また D-1301 の `ModelIdentifier` 所在は `canonical_ir.dart`（未存在）ではなく `packages/agent_kernel/lib/src/llm_driver.dart` である。
次の作業への影響: WP-1 の実装時に、排他編集範囲外の `five_tier_skills_and_snapshot_test.dart` で `agent_drivers` テストがコンパイル不能になるか、`checkFreshnessForProcess` の残置有無をめぐって REQ-05（B-03 完全削除・単一化）との解釈ずれが生じる。
対応候補 / 解消を確認する方法: 【対応担当候補: fm-dev-architect + fm-dev-taskplanner】
  (a) 42_spec_phase2_core_and_splits.md D-1315 #6 を `packages/agent_drivers/test/jj_workspace_merge_stacked_test.dart`（`checkFreshnessForProcess` → `checkFreshness(..., pcb: ...)` 更新）へ修正し、`packages/agent_drivers/test/five_tier_skills_and_snapshot_test.dart` を D-1315 および 41_work_packages.md WP-1 の追従テスト一覧に追加する（`WorkspacePageFreshnessChecker.checkFreshnessForProcess` も廃止して `checkFreshness` に一本化する旨を明記）。
  (b) 42_spec_phase2_core_and_splits.md D-1309 の旧ファイル名を `lib/src/dirty_swap.dart`（IF 名 `DirtySwapBackend`）、D-1301 の `ModelIdentifier` 所在を `llm_driver.dart` に修正する。
```

---

## 4. 任意改善提案（`Suggest`：4 件）

現行の合意条件に反する阻害事項ではないが、採用すると実装時の手戻りや環境差リスクをさらに減らせる改善点として記録する（通常モードでは見送り可）。

### `RV-005`: `D-1303` `KernelBootstrapConfig` 値オブジェクト整理における実フィールド名との対応と nullable クリア対応 `copyWith`

```text
所見ID: RV-005
指摘レベル: Suggest
分類 / 対象版 / 対象箇所: Suggest（任意改善） / Git HEAD d7f0417c54f74dde9152847a9992e303132519c9 / 42_spec_phase2_core_and_splits.md D-1303
Evidence class / Evidence: E3 / docs/plan_20261202_refactoring/42_spec_phase2_core_and_splits.md:"D-1303: `KernelBootstrapConfig` の関心別値オブジェクト構造化と完全 `copyWith`", packages/agent_runtime/lib/src/kernel_bootstrap.dart:"consultConfigCustomizer: (baseConsult) => KernelBootstrapConfig("
未実施・未解決: D-1303 のサブ設定例示フィールド名（ollamaBaseUrl, ollamaKeepAlive, llmDriver, mcpManager, maxChildProcesses 等）は実コードの KernelBootstrapConfig フィールド名（localOllamaBaseUrl〜openAiCompatBaseUrl の 7 種、keepAlive、llmDrivers、mcpServerManager、quota、maxActiveProcesses 等）を要約した表記になっている。また kernel_bootstrap.dart 内の consultConfigCustomizer は親セッションの startupReasoningEffort や jjWorkspaceName/Root を意図的に null へ落として相談セッションを構築しているため、単純な `??` 方式の copyWith だけでは明示的な null クリアを表現できない。
次の作業への影響: 名前付きコンストラクタ／ゲッタ互換を維持する方針は既に明記されているため阻害にはならないが、copyWith が nullable フィールドの明示 null 上書きに対応していないと consultConfigCustomizer 等で copyWith を使えず手動構築が残る可能性がある。
対応候補 / 解消を確認する方法: 【対応担当候補: fm-dev-architect または WP-4 fm-dev-develop】D-1303（または WP-4 実装時）で KernelBootstrapConfig.copyWith にもセンチネル方式（D-1322 の BoardCard.copyWith と同様）を採用し、startupReasoningEffort / jjWorkspaceName / jjWorkspaceRoot / initialJjTxContext / personaId 等の明示 null クリアを可能にすると、全箇所を安全に copyWith へ統一できる。
```

---

### `RV-006`: `D-1307` 表 #8 `CardImplementationTrackerHook` の範囲指定 `diff --summary` と `JjDriver.buildNonInteractiveEnvironment` 互換維持

```text
所見ID: RV-006
指摘レベル: Suggest
分類 / 対象版 / 対象箇所: Suggest（任意改善） / Git HEAD d7f0417c54f74dde9152847a9992e303132519c9 / 42_spec_phase2_core_and_splits.md D-1307 表 #8、41_work_packages.md WP-3
Evidence class / Evidence: E3 / docs/plan_20261202_refactoring/42_spec_phase2_core_and_splits.md:"8 | `agent_runtime/.../board_coordinator.dart` (L2784, L3117)", packages/agent_runtime/lib/src/board_coordinator.dart:"Future<bool> _confirmNonArtifactTreeDiff(", packages/agent_drivers/test/page_freshness_and_window_test.dart:"final env = JjDriver.buildNonInteractiveEnvironment();"
未実施・未解決: D-1307 表 #8 では board_coordinator.dart の 2 箇所を両方とも `diff --stat`（`jjDriver.diffStatSnapshot`）と要約しているが、実コードの 2 箇所目（`_confirmNonArtifactTreeDiff`）は職務分掌判定のために `jj --no-pager diff --summary --from <beforeCommitId> --to <afterCommitId> --ignore-working-copy` を実行して変更パス一覧を検査している。また WP-2 所有の `page_freshness_and_window_test.dart` 等が静的メソッド `JjDriver.buildNonInteractiveEnvironment()` を呼んでいる。
次の作業への影響: D-1307 の `JjCliRunner` には `readDiffSummaryRange` が既に列挙されているため `driver.runSerialized(() => driver.cliRunner.readDiffSummaryRange(...))` で実装可能であり進行は妨げないが、WP-3 と WP-5 の受け渡しでメソッド粒度を揃えておくと確実である。
対応候補 / 解消を確認する方法: 【対応担当候補: fm-dev-architect または WP-3 fm-dev-develop】WP-3 で `JjDriver` ファサードに `static Map<String, String> buildNonInteractiveEnvironment()` の委譲を維持し、範囲指定 `diffSummaryRange`（または `cliRunner.readDiffSummaryRange`）を `WP-5` 向けに公開しておくと、`WP-2` ∥ `WP-3` 並列統合および `WP-5` での置換が手戻りなく完了する。
```

---

### `RV-007`: `WP-9`（`agent_domain` 分離）における `agent_kernel/test/` 内の混在テスト 3 ファイルの分割整理

```text
所見ID: RV-007
指摘レベル: Suggest
分類 / 対象版 / 対象箇所: Suggest（任意改善） / Git HEAD d7f0417c54f74dde9152847a9992e303132519c9 / 42_spec_phase3_packages_and_ledger.md D-1320、41_work_packages.md WP-9
Evidence class / Evidence: E3 / docs/plan_20261202_refactoring/42_spec_phase3_packages_and_ledger.md:"旧 `packages/agent_kernel/test/` 内のドメイン専用単体テスト", packages/agent_kernel/test/phase1_to_3_kernel_contracts_test.dart:"final keyA = SessionKey(", packages/agent_kernel/test/reasoning_effort_test.dart:"final legacyManifest = PersonaManifest(", packages/agent_kernel/test/stage3_kernel_contracts_test.dart:"group('StackedTaskRegistry & Contracts"
未実施・未解決: `packages/agent_kernel/test/` のうち、`board_card_and_state_machine_test.dart` と `context_assembler_test.dart` は丸ごと `packages/agent_domain/test/` へ移動できるが、`phase1_to_3_kernel_contracts_test.dart`（Ring 0 契約＋`ExecutionRoots`/`PersonaManifest`/`SkillMaturityEvaluator`/`SessionKey`/`StopReason`）、`reasoning_effort_test.dart`（`ReasoningEffort` 本体＋`PersonaManifest`/`StackedTaskNode`/`BoardCard`）、`stage3_kernel_contracts_test.dart`（`SyscallGate` 等＋末尾 `StackedTaskRegistry` グループ）の 3 本は Ring 0 テストとドメイン型テストが同一ファイル内に同居している。
次の作業への影響: WP-9 は `packages/agent_kernel/test/**` と `packages/agent_domain/test/**` の双方を排他所有しているため WP-9 担当内で完結可能であり進行阻害ではないが、`agent_kernel` は `agent_domain` を `dev_dependencies` にも持たない設計のため、上記 3 ファイルは単純移動ではなくグループ単位での分割が必要になる。
対応候補 / 解消を確認する方法: 【対応担当候補: fm-dev-taskplanner または WP-9 fm-dev-develop】WP-9 の作業メモに上記混在 3 テストファイルのグループ分割（ドメイン型検証グループのみ `packages/agent_domain/test/` へ切り出し）を明記しておくと実装がスムーズになる。
```

---

### `RV-008`: `D-1325` / `D-1326` / `D-1328` における純粋 Dart UI 検証方法の明確化と `mise.toml` `build:kanban` の `sources` 追従

```text
所見ID: RV-008
指摘レベル: Suggest
分類 / 対象版 / 対象箇所: Suggest（任意改善） / Git HEAD d7f0417c54f74dde9152847a9992e303132519c9 / 42_spec_phase4_cli_ui_and_tests.md D-1325・D-1326・D-1328・§3 #1、mise.toml
Evidence class / Evidence: E3 / docs/plan_20261202_refactoring/42_spec_phase4_cli_ui_and_tests.md:"`board_event` 処理時に `/api/personas/inspect`・`/api/growth/timeline` が呼ばれず", packages/agent_acp/test/kanban_workbench_ui_test.dart:"expect(kanbanUiScript, contains('function escapeHtml(raw)'));", mise.toml:"[tasks.\"build:kanban\"]"
未実施・未解決: (1) 42_spec_phase4 §3 #1 は `kanban_workbench_ui_test.dart` で WS イベント別の再取得抑止・再取得発火を検証するとしているが、B-04 合意（実ブラウザ E2 対象外）および外部ツール非依存原則のもとでは、外部 `node` バイナリ等に依存せず純粋 Dart テスト（生成された `kanbanUiScript` / `kanbanUiStyles` / `kanbanIndexHtml` 定数の公開維持＋`05_ws_and_init.js` ハンドラ分岐の静的構造検証＋`KanbanServer` HTTP API テスト）で完結させる必要がある。(2) 現行 `mise.toml` の `[tasks."build:kanban"]` は `sources = ["packages/**/*.dart", "pubspec.yaml", "pubspec.lock"]` のみを監視しているため、`packages/agent_workbench/web/**` 編集後に生成スクリプト未実行のまま `mise run build` するとキャッシュ判定や古い埋め込み定数が残り得る。
次の作業への影響: WP-13 では `embed_web_assets.dart --check` を先行実行するため受け入れ判定自体は守られるが、日常開発時のビルド体験とテスト実装方針を明確にしておくとより堅牢になる。
対応候補 / 解消を確認する方法: 【対応担当候補: fm-dev-architect または WP-11/WP-12 fm-dev-develop】(1) `embed_web_assets.dart` が生成する `kanban_ui_assets.dart` に既存の `kanbanUiStyles`・`kanbanUiScript`・`kanbanIndexHtml` の 3 定数を出力して既存 UI 純度テスト互換を保ち、WS イベント分岐テストも外部 JS ランタイム非依存で記述する。(2) `mise.toml` に `embed:web` タスク追加または `build:kanban` の `sources` への `"packages/agent_workbench/web/**"` 追加を行う。
```

---

## 5. 未確認事項・残リスクの確認

- **計画段階における技術的未確認事項（A / B）**: **0 件**（利用者判断 `B-01`〜`B-04` は確定反映済みであり、実コード構造・依存・テスト構成もすべて現行 HEAD `d7f0417c54f74dde9152847a9992e303132519c9` で直接確認済み）。
- **`ready` 返却前に必要な管理成果物（Lv.2 plan leader 担当範囲）**:
  - 上記 `Must-fix` 4 件（`RV-001`〜`RV-004`）の計画文書への反映・確認後、`90_status.md` の予定通り `docs/plan_20261202_refactoring/60_review_packet.md` および `docs/plan_20261202_refactoring/env_manifest.md` を作成・照合することで `ready` へ進行可能となる。

---

## 6. 独立差分再レビュー記録（`PT-06`：`PT-05a` / `PT-05b` 修正反映確認）

- **作業ID / 担当役**: `PT-06` / Lv.3 `fm-dev-reviewer`
- **対象版**: Git HEAD `d7f0417c54f74dde9152847a9992e303132519c9` ＋ `PT-05a`（`fm-dev-architect`）・`PT-05b`（`fm-dev-taskplanner`）反映後の `40_specification.md`, `42_spec_phase2_core_and_splits.md`, `42_spec_phase3_packages_and_ledger.md`, `42_spec_phase4_cli_ui_and_tests.md`, `41_work_packages.md`
- **今回確認した差分範囲**:
  1. `RV-001` 対応差分（`40_specification.md` §1.1 #2、`42_spec_phase3_packages_and_ledger.md` §4 #3、`42_spec_phase4_cli_ui_and_tests.md` `D-1328` #4）
  2. `RV-002` 対応差分（`42_spec_phase3_packages_and_ledger.md` `D-1320` #7）
  3. `RV-003` 対応差分（`40_specification.md` §4.2、`42_spec_phase3_packages_and_ledger.md` `D-1323`・§4 #3、`41_work_packages.md` `WP-10`）
  4. `RV-004` 対応差分（`42_spec_phase2_core_and_splits.md` `D-1301`・`D-1309`・`D-1315`・§6 #5、`41_work_packages.md` `WP-1`）
  5. 改訂後の設計 ID（`D-1301`〜`D-1328`）行頭定義一意性の維持確認
- **前回結果を保持した範囲（今回再実行せず旧証跡を保持）**:
  - **保持対象**: `10_claim.md`・`20_app_requirement.md`・`30_requirement.md`（`REQ-01`〜`REQ-10`、合意 `B-01`〜`B-04`）、7 パッケージ `pubspec.yaml` 依存上限表、`WP-2`〜`WP-9`・`WP-11`〜`WP-13` の構成・排他所有権・`WP-13` ビルド先行順序、および代表シナリオ S-1 / S-2 / S-6。
  - **保持理由と旧証跡**: `PT-05a`・`PT-05b` でこれらに対応する要求定義・パッケージ外部依存・並列排他境界への変更はなく、前提条件が有効なまま維持されているため、初回レビュー証跡（`docs/plan_20261202_refactoring/50_review_notes.md:"## 2. 観点別確認結果と進められる範囲"`）をそのまま保持する。

### 6.1 前回 `Must-fix` 所見（`RV-001`〜`RV-004`）の解消確認結果

| 所見 ID | 前回レベル | 差分再レビュー判定 | 確認根拠（Evidence class: `E3`） |
| --- | --- | --- | --- |
| `RV-001` | `Must-fix` | **解消（Resolved）** | `40_specification.md` §1.1 #2・`42_spec_phase3` §4 #3・`42_spec_phase4` `D-1328` #4 の全 3 箇所が、「`packages/agent_kernel/lib/` 内での `dart:io` import は `vfs_namespace.dart` の読取専用パス・シンボリックリンク実体解決（`[D-008]`）のみを唯一の許容例外とし、`vfs_namespace.dart` 以外の全ファイルで `dart:io` import 0 件、かつ `agent_kernel/lib/` 全体でホストファイル書込・`Process`・`HttpClient`・`HttpServer`・`Socket`・`stdout`・`dart:ffi`・`agent_domain` import 0 件」へ統一され、`20_app_requirement.md` §4.2 #4・`41_work_packages.md` `WP-9`・実コード `vfs_namespace.dart` と完全に整合した。<br>参照: `docs/plan_20261202_refactoring/40_specification.md:"読取専用パス・シンボリックリンク／NTFS ジャンクション実体解決"`, `docs/plan_20261202_refactoring/42_spec_phase3_packages_and_ledger.md:"`vfs_namespace.dart` 以外の全ファイルで `dart:io` import **0 件**"`, `docs/plan_20261202_refactoring/42_spec_phase4_cli_ui_and_tests.md:"`vfs_namespace.dart`（読取専用パス・シンボリックリンク実体解決 `[D-008]`）以外の全ファイルで `dart:io` import ゼロ"` |
| `RV-002` | `Must-fix` | **解消（Resolved）** | `42_spec_phase3_packages_and_ledger.md` `D-1320` #7 が「`session_key.dart`（`SessionKey` のみ。なお `execution_priority.dart` の `ExecutionPriority` は `pcb.dart` および `syscall_gate.dart` が直接参照するため `agent_kernel` に残す）」へ修正され、Ring 0 からの逆依存リスクと `WP-9` との不一致が解消された。<br>参照: `docs/plan_20261202_refactoring/42_spec_phase3_packages_and_ledger.md:"7. `session_key.dart`（`SessionKey` のみ。"` |
| `RV-003` | `Must-fix` | **解消（Resolved）** | ① `JjDriver`（`agent_drivers`）から可変 `StackedTaskRegistry? stackedTaskRegistry` と暗黙的インプレース書き換えを撤去して不変 `StackedCascadeTaskResult` 返却に純化し、② `KernelBootstrap`（`HostFsDriver` / `Win32JobExecDriver` の `syncWorkingCopySnapshotForPcb` 注入点：実コード `kernel_bootstrap.dart` で両ドライバが同コールバックを受け取ることを確認済み）で `WorkspaceTaskLedger.syncWorkingCopyAndCascadeForPcb(pcb, jjDriver)` を配線することで、逆依存ゼロかつ `Level 1 (_cardMutex) -> Level 2 (JjDriver._mutex)` の順方向ロックでファイル変更時の自動子孫カスケード結果が `_cards`（`BoardCard.copyWith`）と `BoardCardStore` に原子的に反映される構造となった。③ `WP-10` の排他編集範囲に `agent_domain/lib/src/stacked_task.dart`・`agent_drivers/lib/src/jj/*`・`jj_workspace_merge_stacked_test.dart`・`reasoning_effort_runtime_integration_test.dart` が追加され（`WP-10` は直列区間のため他 WP との競合ゼロ）、④ 削除確認識別子も実コード通り `onTaskRemoved` / `attachBoardSyncCallbacks` / `notifyTaskMutated` / `JjDriver.stackedTaskRegistry` へ修正された。<br>参照: `docs/plan_20261202_refactoring/40_specification.md:"WorkspaceTaskLedger.syncWorkingCopyAndCascadeForPcb"`, `docs/plan_20261202_refactoring/42_spec_phase3_packages_and_ledger.md:"2. **逆依存ゼロ・ロック階層順守（`Level 1 -> Level 2`）の `JjDriver` 接続と自動カスケード反映経路**:"`, `docs/plan_20261202_refactoring/41_work_packages.md:"reasoning_effort_runtime_integration_test"`, `packages/agent_runtime/lib/src/kernel_bootstrap.dart:"syncWorkingCopySnapshotForPcb: jjDriver.syncWorkingCopySnapshotForPcb,"` |
| `RV-004` | `Must-fix` | **解消（Resolved）** | ① `42_spec_phase2_core_and_splits.md` `D-1315` で `WorkspacePageFreshnessChecker.checkFreshnessForProcess` の削除・`checkFreshness(..., {ProcessControlBlock? pcb})` 一本化が明記され、② #6 のパスが実在する `packages/agent_drivers/test/jj_workspace_merge_stacked_test.dart` へ修正され、③ #7 および `41_work_packages.md` `WP-1` の追従テスト一覧（計 12 ファイル）に `packages/agent_drivers/test/five_tier_skills_and_snapshot_test.dart` が追加され（完了確認の 0 件検索語にも `checkFreshnessForProcess` 追加）、④ `D-1309` の `lib/src/dirty_swap.dart` / `DirtySwapBackend` および `D-1301` の `packages/agent_kernel/lib/src/llm_driver.dart` も実コードと一致した。<br>参照: `docs/plan_20261202_refactoring/42_spec_phase2_core_and_splits.md:"`WorkspacePageFreshnessChecker.checkFreshnessForProcess` を削除し"`, `docs/plan_20261202_refactoring/42_spec_phase2_core_and_splits.md:"7. `packages/agent_drivers/test/five_tier_skills_and_snapshot_test.dart` (L368):"`, `docs/plan_20261202_refactoring/41_work_packages.md:"- 既存テスト 12 ファイル:"` |

### 6.2 新規所見・ID 一意性・`Suggest` の扱い

- **新規の `Critical` / `Must-fix` / `Suggest`**: **0 件**（差分反映に伴う新たな矛盾・境界破綻・排他競合は発生していない）。
- **ID 一意性の再確認**: 計画文書全体で行頭定義 `^D-\d+:` を機械走査した結果、修正後も `D-1301`〜`D-1328` の **全 28 件が一意（重複 0 件）** であることを確認した（`E1` / `E3`）。
- **前回 `Suggest` 4 件（`RV-005`〜`RV-008`）**: 指摘対応モード「通常」に従い、必須ゲートには含めず実装時の任意参考知見として §4 の記録を保持・見送りとする。

### 6.3 最終進行判断（`ready` への移行可否）

- **判定**: **設計・作業計画上の進行阻害事項は 0 件であり、`ready` 確定へ進める状態にある。**
- **進められる範囲と開始条件**:
  1. **Lv.2 `fm-dev-plan` 完了条件**: `60_review_packet.md` および `env_manifest.md` を作成し、`90_status.md` を更新して利用者へ `ready` を返却できる。
  2. **次工程 `fm-dev-implement` 開始条件**: 利用者の計画承認（または継続指示）後、直ちに `WP-1` から順次（`WP-2` ∥ `WP-3` のみ並列可、他は直列ゲート、`WP-13` は `mise run build` 先行）`WP-1`〜`WP-13` の実装・独立検証・独立受け入れを開始できる。

---

## 7. 独立受け入れ判定記録（`ACC-01`）および `Suggest-1` as-built 注記

- **作業ID / 担当役**: `ACC-01` / Lv.3 `fm-dev-acceptance`（`conversation://88ef4f7d-2fc1-437a-842c-ccc69212c0d7`）、完了記録整理 `REL-01` / Lv.3 `fm-dev-release`
- **採用計画 / 受け入れ対象版**: 採用計画版 `r1` / Git HEAD `52a163b36d4b5d2de3695022781cd731ce9660d3` ＋ `WP-1`〜`WP-12` 全実装完了作業ツリー ＋ 最新 Windows AOT 3 `.exe`（`docs/plan_20261202_refactoring/env_manifest.md:"受け入れ対象版"` および `docs/plan_20261202_refactoring/evidence_wp13_test_report.md:"1. 検証結果サマリ"` と独立照合一致）
- **独立受け入れ判定結果**:
  - **Acceptance**: **`REQ-01`〜`REQ-10` 全 10 件 `pass`**
  - **指摘件数**: `Critical: 0 件` / `Must-fix: 0 件` / `Suggest: 1 件`
  - **独立再実行結果（read-only 維持）**: `dart analyze` `0 issues`、`embed_web_assets.dart --check` exit `0`、`stage3_architecture_and_purity_test.dart` `8/8 pass`、隔離環境での全 7 パッケージ `dart test -j 4` **`698/698 pass`（`0 fail` / `0 skip`）**、および全 `E3` 実コード境界確認一致。
  - **対象外（`B-04` 合意維持）**: 実クラウド／実ローカル LLM サーバーへのライブ通信、実ブラウザ操作（`E2`）、性能ベンチマーク計測（`E4`）。

### 7.1 `ACC-01` `Suggest-1` に対する as-built 注記（通常モード・見送り完了整理）

計画版 `r1` の固定設計書（`42_spec_phase2_core_and_splits.md`）は SHA-256 固定のまま変更せず、以下の軽微記述差 2 箇所について実装が正本 `30_requirement.md` および既存後方互換契約を優先して維持されている事実を as-built 注記として記録する（いずれも合否阻害なし・既存 `pass` 判定保持）。

1. **`42_spec_phase2_core_and_splits.md` L56（`D-1302` `ContextInspectionRequest.enableStructuredStopSyscalls` 既定値表記）**:
   - **仕様書記述**: `ContextInspectionRequest` に `bool enableStructuredStopSyscalls = true`（Mode A の既定値と一致）と記載。
   - **as-built 実装と判断根拠**: 実際の `KernelBootstrapConfig`（`packages/agent_runtime/lib/src/bootstrap/bootstrap_config.dart`）における Mode A の既存既定値は `enableStructuredStopSyscalls = false` である。正本 `30_requirement.md`（`REQ-01` 受入条件 2：Mode A の本番起動と `ContextInspectionService` の完全一致）および既存契約を優先し、`packages/agent_runtime/lib/src/context_inspection_service.dart` は `this.enableStructuredStopSyscalls = false` として実装を維持している（`false` 既定・`true` 明示指定の双方で本番起動と一致確認済み）。
2. **`42_spec_phase2_core_and_splits.md` L89（`D-1304` #3 必須 API キー欠落時エラーコード表記）**:
   - **仕様書記述**: `OpenAiCompatDriver.resolveApiKey()` の必須キー欠落時を `EPERM: MISSING_API_KEY` と記載。
   - **as-built 実装と判断根拠**: 既存ドライバ契約および実装（`packages/agent_drivers/lib/src/llm/open_ai_compat_driver.dart:"SyscallErrorCode.eprovider"`）は `SyscallErrorCode.eprovider`（`EPROVIDER: MISSING_API_KEY`）を返却する。正本 `30_requirement.md` §1.1（既存 `SyscallErrorCode` 応答構造の後方互換維持）を優先し、実装を維持している。


