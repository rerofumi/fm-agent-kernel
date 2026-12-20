# 50. 計画レビュー所見（`50_review_notes.md`）

- **対象プラン**: `docs/plan_20261220_ring1_shared_board/`（Tier: `Full`, `worklog: disabled`, 指摘対応モード: 通常）
- **作業ID**: `PT-04`（初回計画レビュー）
- **基準ソース版**: Git `HEAD` `a8cc6e4`（Step 1 完了時点）
- **レビュー対象文書（7 ファイル）**:
  - `10_claim.md`, `20_app_requirement.md`, `30_requirement.md`, `40_specification.md`, `41_work_packages.md`, `42_spec_shared_board_and_host_facades.md`, `42_spec_cli_inspect_purity_and_docs.md`
- **次に進みたい作業**: `fm-dev-implement` による `WP-1`〜`WP-4B` の実装および独立受け入れ
- **担当**: `fm-dev-reviewer`（Lv.3）

---

## 1. 進行可否の結論

**結論: 条件付き進行可（`Must-fix` 3 件の文書補完後に `implement` へ進行推奨）**

全体構成・Ring 0 差分 0 行前提・狭小ファサード 27 メンバー分類・`TokenEstimator` 再利用・`WP-3B` ∥ `WP-3C` 排他設計・ID 一意性は実ソースコードと整合している。一方で、実装工程（特に `WP-3A` / `WP-3B`）でそのまま進めるとテスト失敗・編集範囲不足・依存エラーを起こす **`Must-fix` 3 件** を検出したため、計画文書側で補完してから `implement` を開始すること。

---

## 2. 所見一覧（`RV-001`〜`RV-005`）

### `RV-001` — `acp_renewal_rpc_test.dart` の更新漏れ（`WP-3A` 編集対象・撤去一覧）

```text
所見ID: RV-001
分類 / 対象版 / 対象箇所: Must-fix / 基準 a8cc6e4 / 42_spec_shared_board_and_host_facades.md §2.1, 41_work_packages.md WP-3A (L194-202)
Evidence class / Evidence: E3 / packages/agent_acp/test/acp_renewal_rpc_test.dart:93-101, 145-166
未実施・未解決: `packages/agent_acp/test/acp_renewal_rpc_test.dart` は `// Shared-board syscalls remain core descriptors: no extra needed.` のコメントのもと、`coreMapper = _buildTestMapper()` に対して `sys_shared_board_{list,read,write}` の `mapToolKind` / `formatToolTitle` を検証している。`kAcpSyscallCatalog` を 47 → 44 へ削減すると同テストが確実に失敗するが、§2.1 の修正一覧および `WP-3A` の編集許可範囲に同ファイルが含まれていない。
次の作業への影響: `WP-3A` 完了時の回帰および `WP-4A` の `mise run check` が失敗する。
対応候補 / 解消を確認する方法: `42_spec_shared_board_and_host_facades.md` §2.1 と `41_work_packages.md` の `WP-3A` 編集許可範囲に `packages/agent_acp/test/acp_renewal_rpc_test.dart` を追加し、`kanbanMapper` と同様に `ToolCallNormalizer` / `SharedBoardSystemService` 経由の検証へ更新する旨を明記する。
```

### `RV-002` — `SharedBoardRpcHandlers` の `agent_acp` 内部ヘルパ依存の移植方針未明記

```text
所見ID: RV-002
分類 / 対象版 / 対象箇所: Must-fix / 基準 a8cc6e4 / 42_spec_shared_board_and_host_facades.md §1.2, §6, §7.2
Evidence class / Evidence: E3 / packages/agent_acp/lib/src/server/shared_board_rpc_handlers.dart:4-5, 29-37, packages/agent_acp/lib/src/server/acp_workspace_scope_state.dart:264-280, packages/agent_kanban/lib/src/rpc/{kanban_rpc_params,board_rpc_common}.dart
未実施・未解決: 現行 `SharedBoardRpcHandlers` は `agent_acp` 内部の `AcpRpcParams` / `throwSyscallRpcError` および `AcpServerHost.resolveRequiredAgentHomeDir` に依存しているが、移設先 `packages/agent_shared_board` は `agent_acp` に依存せず、新ファサード `ServiceHostWorkspace` も `resolveOptionalAgentHomeDir` のみを持つ。
次の作業への影響: `WP-2` 実装時に `AcpRpcParams` / `throwSyscallRpcError` / `resolveRequiredAgentHomeDir` の扱いで解釈が分かれ、コンパイル不能やエラーコード／`reason` 不一致（`SHARED_BOARD_REQUIRES_BOT_HOME`）を招く恐れがある。
対応候補 / 解消を確認する方法: `agent_kanban` と同じパターン（`agent_wire` の `WireJsonParamsReader` と `JsonRpcException` を用いたパッケージ内ローカルヘルパ＋`throwSyscallRpcError` 移植、および `_workspace.resolveOptionalAgentHomeDir(params)` が `null` / 空文字のときに `INVALID_PARAMS` / `SHARED_BOARD_REQUIRES_BOT_HOME` を送出するローカル `_resolveCoordinator`）を `42_spec_shared_board_and_host_facades.md` §1.2 または §6 に明記する。
```

### `RV-003` — `service_profile_resolver.dart` の配置先と `agent_acp.dart` エクスポート範囲の不整合

```text
所見ID: RV-003
分類 / 対象版 / 対象箇所: Must-fix / 基準 a8cc6e4 / 42_spec_cli_inspect_purity_and_docs.md §1.1, 41_work_packages.md WP-3B (L225)
Evidence class / Evidence: E3 / packages/agent_acp/bin/agent_os_daemon.dart:4, packages/agent_acp/lib/agent_acp.dart:1-17, packages/agent_acp/lib/src/cli/context_inspect_formatter.dart:5-6
未実施・未解決: `42_spec_cli_inspect_purity_and_docs.md` §1.1 は `lib/src/cli/service_profile_resolver.dart`（または `lib/src/server/service_profile_resolver.dart`）と併記し、`agent_os_daemon.dart` と `context_inspect_subcommand.dart` の双方で共通利用するとしている。しかし `bin/agent_os_daemon.dart` は `package:agent_acp/agent_acp.dart` を import しており、`lib/src/cli/` 配下は `agent_acp.dart` から非公開とする既存規約がある。また `WP-3B` の編集許可範囲に `packages/agent_acp/lib/agent_acp.dart` が含まれていない。
次の作業への影響: `WP-3B` で `bin/agent_os_daemon.dart` が `lib/src/cli/` を直接 import すると `implementation_imports` や既存境界規約と衝突する。
対応候補 / 解消を確認する方法: 配置先を `packages/agent_acp/lib/src/server/service_profile_resolver.dart` に確定し、`packages/agent_acp/lib/agent_acp.dart` から export するよう `42_spec_cli_inspect_purity_and_docs.md` §1.1 と `41_work_packages.md` `WP-3B` 編集許可範囲へ明記する（`WP-3C` との排他交差は変わらず `∅`）。
```

### `RV-004` — `E3-1` 禁止リストと `E3-3` `engineDirs` への `agent_shared_board` 追加（任意改善）

```text
所見ID: RV-004
分類 / 対象版 / 対象箇所: Suggest / 基準 a8cc6e4 / 42_spec_cli_inspect_purity_and_docs.md §4, 41_work_packages.md WP-3C
Evidence class / Evidence: E3 / packages/agent_acp/test/stage3_architecture_and_purity_test.dart:205, 227, 245, 398
未実施・未解決: 現行 `stage3_architecture_and_purity_test.dart` の `E3-1`（`agent_kernel` / `agent_domain` / `commonForbiddenPatterns`）および `E3-3`（`engineDirs` の `stdout` 純粋性検査）には `agent_kanban` が列挙されているが、設計文書では `E3-1` のパッケージ数更新のみ記載され、`E3-3` の `agent_shared_board/lib` 追加が言及されていない。
次の作業への影響: 必須要件（`REQ-07`）は `E3-6` でも担保されるため阻害はしないが、`agent_shared_board` に対する `stdout` 純粋性検査が自動対象から外れる。
対応候補 / 解消を確認する方法: `WP-3C` で `E3-1` の禁止依存/import 配列と `E3-3` の `engineDirs` に `agent_shared_board` を追加し、`agent_kanban` と対称なガードレールとする。
```

### `RV-005` — `WP-3A` における `packages/agent_runtime/test/` 影響ファイル一覧の補足（任意改善）

```text
所見ID: RV-005
分類 / 対象版 / 対象箇所: Suggest / 基準 a8cc6e4 / 41_work_packages.md WP-3A
Evidence class / Evidence: E3 / Select-String 検索結果（`packages/agent_runtime/test/`）
未実施・未解決: `WP-3A` の編集許可範囲 `packages/agent_runtime/test/**` には包含されているため阻害ではないが、実際に `SharedBoard*` / `sys_shared_board_*` を参照している以下の 5 ファイルが手順内で個別列挙されていない:
  - `derive_child_session_and_primitives_test.dart:207`
  - `group_chat_and_rebind_test.dart:144-337`
  - `runtime_execution_splits_test.dart:97`
  - `shared_board_and_growth_status_test.dart`
  - `syscall_catalog_and_access_guard_test.dart:85-492`
次の作業への影響: なし（参考情報として残すことで `WP-3A` 実装時の見落としを防げる）。
対応候補 / 解消を確認する方法: `WP-3A` 実施時に上記 5 ファイルの更新・移設を確認する。
```

---

## 3. 確認済み事項（OK 項目）

| 観点 | 確認結果 | 根拠（実コード照合） |
| :--- | :---: | :--- |
| **`E3-6` 禁止パターンと `agent_kernel` 差分 0 行の整合** | **OK** | `packages/agent_kernel/lib/src/syscall_contracts.dart:126` の `'svc:shared_board'` は `///` ドキュメントコメントであり、`stage3_architecture_and_purity_test.dart:712` の `E3-6` は `_stripDartCommentsPreservingStrings(...)` でコメントを除去して検査するため衝突しない（同コメント行の `'svc:kanban'` と同様に安全）。 |
| **`SystemServiceHost` 狭小ファサード分割** | **OK** | `packages/agent_runtime/lib/src/services/system_service.dart:157-218` の全 27 メンバー（16 getter + 11 method）を 4 ファサード（5+5+15+2=27）へ漏れなく分類しており、`SystemEventBus` は含まれていない。`SharedBoardSystemService` は `ServiceHostCore` + `ServiceHostWorkspace` のみで完結する。 |
| **`TokenEstimator` 再利用と `buildMountedServicesReport` 配線** | **OK** | `packages/agent_kernel/lib/src/memory/token_estimator.dart:8-34` に `estimateTextTokens`・`toolSchemaOverheadTokens = 4` が実在し、`service_registry.dart:839` と `context_inspection_service.dart:375, 460` の 2 呼出箇所も設計どおり。 |
| **CLI / `context inspect` / `AcpServerConfig` 実在ファイル** | **OK** | `agent_os_daemon.dart`, `context_inspect_subcommand.dart`, `context_inspect_formatter.dart`, `acp_rpc_params.dart`（`enableKanban`, `services`, `extraServices`）は実在し、設計と整合している（`service_profile_resolver.dart` のみ `RV-003`）。 |
| **ID 一意性・トレーサビリティ・並列排他性** | **OK** | `REQ-01`〜`REQ-09`（9 件）、`D-2301`〜`D-2314`（14 件）、`WP-1`〜`WP-4B`（7 件）に重複定義なし。`WP-3B` と `WP-3C` の編集ファイル集合は完全に排他（`∅`）で、`pubspec.yaml` / `pubspec.lock` / `build/*` を双方とも編集禁止としている。 |

---

## 4. 差分再確認結果（`PT-06`）

- **確認対象**: `42_spec_shared_board_and_host_facades.md`, `42_spec_cli_inspect_purity_and_docs.md`, `41_work_packages.md`（`PT-05a` / `PT-05b` 修正差分）
- **保持範囲**: `PT-04` §3 の確認済み OK 項目（`E3-6` と `agent_kernel` コメントの整合、27 メンバー狭小ファサード分類、`TokenEstimator` / `buildMountedServicesReport` 配線、ID 一意性）をそのまま保持。

### 4.1 所見ステータス更新

| 所見ID | レベル | 結果 | 照合根拠 |
| :--- | :---: | :---: | :--- |
| **`RV-001`** | `Must-fix` | **解消** | `42_spec_shared_board_and_host_facades.md` §2.1 L112 および `41_work_packages.md` `WP-3A`（L50, L104, L202, L209, L216）に `packages/agent_acp/test/acp_renewal_rpc_test.dart` の追加と `ToolCallNormalizer` / `SharedBoardSystemService` 経由更新が明記されている。 |
| **`RV-002`** | `Must-fix` | **解消** | `42_spec_shared_board_and_host_facades.md` §1.2 L59-61 および §6 L179-182 に、`agent_wire` の `WireJsonParamsReader` / `JsonRpcException` を用いたローカルヘルパ・`throwSyscallRpcError` 移植と、`_workspace.resolveOptionalAgentHomeDir(params)` が空/null 時の `SHARED_BOARD_REQUIRES_BOT_HOME` Fail-Closed 送出が明記されている。 |
| **`RV-003`** | `Must-fix` | **解消** | `42_spec_cli_inspect_purity_and_docs.md` §1.1 L12 および `41_work_packages.md` `WP-3B`（L51, L105, L225, L228）に、`packages/agent_acp/lib/src/server/service_profile_resolver.dart` 配置確定と `packages/agent_acp/lib/agent_acp.dart` からの export が明記され、`WP-3C` との排他交差は `∅` を維持している。 |
| **`RV-004`** | `Suggest` | **見送り記録維持** | 通常モードの任意改善として見送り（`REQ-07` は `E3-6` で担保済み）。 |
| **`RV-005`** | `Suggest` | **見送り記録維持** | 通常モードの参考メモとして見送り（`WP-3A` の `packages/agent_runtime/test/**` 編集範囲に包含済み）。 |

- **新規所見**: なし（修正に伴う新たな矛盾・排他崩れなし）。

### 4.2 最終進行可否結論

**結論: `ready`（`implement` 工程による `WP-1`〜`WP-4B` 着手可）**

`PT-04` で検出した `Must-fix` 3 件（`RV-001`〜`RV-003`）はすべて解消され、`Critical` / `Must-fix` の残件は **0 件**。
