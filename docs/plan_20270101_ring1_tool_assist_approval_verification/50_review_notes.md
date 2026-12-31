# 独立計画レビュー所見（50_review_notes.md）

> 対象プラン: `docs/plan_20270101_ring1_tool_assist_approval_verification/`（区分: `Full` / `worklog: disabled` / 指摘対応モード: 通常）
> 基準ソース版: `commitId=225cc101566f`（`changeId=qwzoqxrstlto`、`packages/**` 変更 0 件）
> レビュー対象文書: `10_claim.md`, `20_app_requirement.md`, `30_requirement.md`, `40_specification.md`, `42_spec_tool_assist.md`, `42_spec_auto_approval.md`, `42_spec_verification.md`, `41_work_packages.md`, `env_manifest.md`, `60_review_packet.md`（参照専用: `90_status.md`）
> レビュー担当: Lv.3 `fm-dev-reviewer`
> 次の作業: `implement` 工程（`WP-1` 開始）

---

## 1. 総合判定サマリ

- **総合判定**: **`needs_revision`**（`implement` 開始前に `Must-fix` 2 件の文書修正が必要）
- **指摘件数**:
  - `Critical`: **0 件**
  - `Must-fix`: **2 件**（`RV-001`, `RV-002`）
  - `Suggest`: **3 件**（`RV-003`, `RV-004`, `RV-005`）
- **全体所見**:
  - Ring 0（`packages/agent_kernel`）差分 0 行の実現性、17 パッケージ DAG（Ring 1 相互 import 0・`agent_workbench` Pure-Wire 10 ファイル・52 ルート維持）、Fail-Closed 境界、および Wave 1〜4 の排他並列 WP 構成は、実コードと照合して非常に堅牢に設計されている。
  - 一方で、実コード突合により **`agent_tool_assist` 柱 1 の `sys_edit_block` 引数名・エラーコード／reason・`VfsNamespace` メソッド名の不一致（`RV-001`）** と、**10 サービス化で失敗する既存 `agent_acp` テスト 2 ファイルの棚卸し漏れ（`RV-002`）** が検出された。これら 2 点は局所的な文書改訂で解消可能であり、解消確認後に即座に `ready`（`WP-1` 開始）へ進める状態である。

---

## 2. 観点別確認結果

| 観点 | 評価 | 確認根拠（実コード突合結果） |
| :--- | :---: | :--- |
| **1. Ring 0 差分 0 行の実現性** | 条件付き可（`RV-001` 解消後） | `SyscallHook`, `TxHook`, `LlmHook`, `HookAfterEnrichError`, `LlmHookAppendTailNote`, `HookBlock`, `ServiceAttributed*Hook`（`packages/agent_kernel/lib/src/syscall_hook.dart`）、`ApprovalHandler`/`ApprovalRequest`/`ApprovalDecision`（`approval_gate.dart`）、`VfsPathNormalizer.protectedSegments`（`.agent_os` 含有）、`SyscallPolicyPipeline` の Stage 1 `EINVAL` → Stage 6 `eligibleForStage6OnEarlyFailure` 通知および Stage 3.5 `onTxSquash` → Stage 4 順序はすべて実コードに存在し、Ring 0 差分 0 行は成立する。ただし `VfsNamespace.resolveReadPath` は存在しないため `resolveVirtualPath(..., forWrite: false)` へ合わせる必要がある（`RV-001`）。 |
| **2. DAG・Pure-Wire・既存契約整合** | 条件付き可（`RV-002` 解消後） | 17 パッケージ DAG（`ApprovalInterceptor` を `agent_runtime` に配置し Ring 1 相互 import 0）、`agent_workbench/web/` 10 ファイル実在、HTTP 52 ルート維持、`ServiceRegistry.sortedServices` / `applyContributionsToConfig` 実在、`kanban.card_transitioned` の `payload['state']` / `payload['toState']` 付与（`kanban_system_service.dart`）を実コード確認済み。既存 `agent_acp` テスト追従リストに 2 ファイルの漏れがある（`RV-002`）。 |
| **3. Fail-Closed・セキュリティ境界** | 良好 | `agent_auto_approval` の全 8 分岐 Fail-Closed・`allowOnce` 固定・`models.json` 生 API キー禁止、`agent_tool_assist` の `HookAfterReplace` 不使用・`SecretRedactor`・権限エラー非介入、`agent_verification` の `.agent_os` VFS 保護・`suites.json` 未配置 0 実行スキップ・引数注入拒否・`try/finally` `ws-verify-*` 回収に矛盾・抜け漏れなし。 |
| **4. WP 排他境界と実行可能性** | 良好 | `WP-1` で `pubspec.yaml`, `mise.toml`, `packages/agent_acp/pubspec.yaml`, `pubspec.lock`, 共通 3 基盤を確定させることで、Wave 2（`WP-2A`/`2B`/`2C` 3 並列）および Wave 3（`WP-3A`/`3B` 2 並列）の共有ツリー同時編集競合が構造的に排除されている。ID 一意性（`REQ-01`〜`17`, `[D-4001]`〜`[D-4305]`）重複 0 件を確認済み。 |

---

## 3. 進められる範囲と阻害事項

### 進められる範囲（`RV-001` / `RV-002` に非依存）
- `WP-1`（17 パッケージ構成同期・共通基盤配線）、`WP-2B`（`agent_auto_approval`）、`WP-2C`（`agent_verification`）、`WP-3B`（`agent_workbench`）の設計・WP 定義は開始条件・完了確認・実コード契約ともに充足している。
- ただし、プラン全体の `ready` 判定および `WP-2A` / `WP-3A` の確実な遂行のため、通常モードの規定どおり `Must-fix` 2 件（`RV-001`, `RV-002`）を解消してから `implement` へ進むことを推奨する。

---

## 4. 指摘一覧（`Must-fix`）

### RV-001
- **分類 / 対象版 / 対象箇所**: `Must-fix` / 基準ソース版 `225cc101566f` / `42_spec_tool_assist.md` §2.1, §2.2（関連表記: `20_app_requirement.md` シナリオ A、`30_requirement.md` `REQ-04`）
- **Evidence class / Evidence**:
  - E3 / `packages/agent_drivers/lib/src/fs/fs_syscalls.dart:"oldBlock: r.requireString("`
  - E3 / `packages/agent_drivers/lib/src/fs/cas_file_editor.dart:"SyscallErrorCode notFoundCode = SyscallErrorCode.econflict,"`
  - E3 / `packages/agent_drivers/lib/src/fs/cas_file_editor.dart:"String notFoundReason = 'TARGET_BLOCK_NOT_FOUND',"`
  - E3 / `packages/agent_drivers/lib/src/fs/cas_file_editor.dart:"reason: 'FILE_NOT_FOUND',"`
  - E3 / `packages/agent_kernel/lib/src/vfs_namespace.dart:"SyscallResult<VfsPathResolution> resolveVirtualPath("`
  - E4 / `docs/plan_20270101_ring1_tool_assist_approval_verification/42_spec_tool_assist.md:"result.error!.code == SyscallErrorCode.enoent || result.error!.reason == 'OLD_TEXT_NOT_FOUND'"`
  - E4 / `docs/plan_20270101_ring1_tool_assist_approval_verification/42_spec_tool_assist.md:"context.namespace!.resolveReadPath(rawPath)"`
- **未実施・未解決（観測した不足・矛盾）**:
  1. `42_spec_tool_assist.md` §2.1 は `sys_edit_block` の近傍アンカー発動条件を `result.error!.code == SyscallErrorCode.enoent || result.error!.reason == 'OLD_TEXT_NOT_FOUND' || result.error!.reason == 'EDIT_ANCHOR_NOT_FOUND'`、検索対象引数を `context.args['oldText']` としている。しかし現行実コード（`fs_syscalls.dart` / `cas_file_editor.dart`）では引数名は **`oldBlock`** であり、ブロック不一致時のエラーは **`code == SyscallErrorCode.econflict`**, **`reason == 'TARGET_BLOCK_NOT_FOUND'`** である（`SyscallErrorCode.enoent` は `FILE_NOT_FOUND`＝ファイル不在時）。
  2. `42_spec_tool_assist.md` §2.2 は `context.namespace!.resolveReadPath(rawPath)` を呼び出す設計としているが、`VfsNamespace`（Ring 0・変更禁止）に `resolveReadPath` メソッドは存在しない。実在する読取解決メソッドは `resolveVirtualPath(rawPath, allowRoot: false, checkProtected: true, checkSymlinks: true, forWrite: false)` である。
- **次の作業への影響**:
  - 仕様通りに `WP-2A` を実装すると、実際の `sys_edit_block` ブロック不一致時に柱 1 が一切発動せず `REQ-04` を満たせない。また `resolveReadPath` はコンパイルエラーとなり、Ring 0 差分 0 行（`REQ-01`）と矛盾する。
- **対応候補 / 解消を確認する方法**:
  - `42_spec_tool_assist.md` §2.1 の発動条件を `result.error!.code == SyscallErrorCode.econflict && result.error!.reason == 'TARGET_BLOCK_NOT_FOUND'`、抽出引数を `context.args['oldBlock']` に修正する（`20_app_requirement.md` / `30_requirement.md` の `oldText` 記述も誤読防止のため `oldBlock` へ揃えるのが望ましい）。
  - `42_spec_tool_assist.md` §2.2 の VFS 解決呼び出しを `context.namespace!.resolveVirtualPath(rawPath, allowRoot: false, checkProtected: true, checkSymlinks: true, forWrite: false)` へ修正する。
  - 解消確認: 修正後の `42_spec_tool_assist.md` と `cas_file_editor.dart` / `vfs_namespace.dart` の差分照合。

### RV-002
- **分類 / 対象版 / 対象箇所**: `Must-fix` / 基準ソース版 `225cc101566f` / `40_specification.md` §6.2 および `41_work_packages.md` `WP-3A`
- **Evidence class / Evidence**:
  - E3 / `packages/agent_acp/test/acp_cli_profile_forwarding_test.dart:"expect(helpOut.toString(), contains('all 7'));"`
  - E3 / `packages/agent_acp/test/context_inspect_tokens_test.dart:"fullServices.map((e) => e['id']).toList(),"`
  - E4 / `docs/plan_20270101_ring1_tool_assist_approval_verification/40_specification.md:"packages/agent_acp/test/{stage3_architecture_and_purity_test.dart,service_profile_resolver_test.dart,acp_rpc_router_and_syscall_catalog_test.dart,four_config_matrix_test.dart}"`
  - E4 / `docs/plan_20270101_ring1_tool_assist_approval_verification/41_work_packages.md:"既存契約テスト 4 ファイル追従"`
- **未実施・未解決（観測した不足・矛盾）**:
  - 10 サービス化（`REQ-02`）により影響を受ける既存 `agent_acp` テストの棚卸しに、以下の 2 ファイルが漏れている:
    1. `packages/agent_acp/test/acp_cli_profile_forwarding_test.dart`（ヘルプ文言 `'all 7'` を直接アサート）
    2. `packages/agent_acp/test/context_inspect_tokens_test.dart`（`--profile full` 7 サービス、`--disable-service shared_board` 6 サービス等の完全一致を直接アサート）
- **次の作業への影響**:
  - `WP-3A` 実装時に 4 ファイルのみ追従すると、`packages/agent_acp/test` および `mise run check`（`REQ-02`, `REQ-15`）が上記 2 ファイルで確実に回帰失敗する。
- **対応候補 / 解消を確認する方法**:
  - `40_specification.md` §6.2 および `41_work_packages.md` `WP-3A` の既存テスト追従リストに `acp_cli_profile_forwarding_test.dart` と `context_inspect_tokens_test.dart` を追加する（計 6 ファイル。いずれも `WP-3A` の排他所有範囲 `packages/agent_acp/**` 内であり並列境界への影響なし）。
  - 解消確認: `40_specification.md` §6.2 と `41_work_packages.md` `WP-3A` に 6 ファイルすべてが記載されていることを確認。

---

## 5. 任意改善一覧（`Suggest` — 通常モードでは進行阻害しない）

### RV-003
- **分類 / 対象版 / 対象箇所**: `Suggest` / 基準ソース版 `225cc101566f` / `42_spec_verification.md` §2.1
- **Evidence class / Evidence**:
  - E3 / `packages/agent_drivers/lib/src/jj/jj_driver.dart:"Future<SyscallResult<AllocatedWorkspace>> allocateNamedWorkspace({"`
  - E3 / `packages/agent_drivers/lib/src/jj/jj_driver.dart:"Future<({bool cleanedUp, String opId})> removeNamedWorkspace({"`
  - E3 / `packages/agent_drivers/lib/src/exec/win32_job_exec_driver.dart:"final effectiveWorkingDir ="`
- **観測内容・改善の利点**:
  - `42_spec_verification.md` §2.1 は `allocateNamedWorkspace(workspaceName: wsName, baseRev: targetRev)` と記載しているが、実コードの引数名は `workspaceName`, `workspaceRoot`, `baseChangeId` であり、後片付けにも既存の `removeNamedWorkspace(...)` が利用できる。また `Win32JobExecDriver.execute` の `workingDir` は `/workspace` 仮想パスを期待するため、`suites.json` の相対 `workingDir`（例: `"."`）を `/workspace`（または `/workspace/<rel>`）へ変換して渡す旨を補記しておくと `WP-2C` 実装時の手戻りを防げる。

### RV-004
- **分類 / 対象版 / 対象箇所**: `Suggest` / 基準ソース版 `225cc101566f` / `42_spec_verification.md` §3.1
- **Evidence class / Evidence**:
  - E3 / `packages/agent_kernel/lib/src/syscall_gate.dart:"isApprovalPrecheck: true,"`
  - E3 / `packages/agent_kernel/lib/src/syscall_policy_pipeline.dart:"if (syscallName == 'sys_tx_squash' && _txHooks.isNotEmpty) {"`
- **観測内容・改善の利点**:
  - `sys_request_approval(syscall: 'sys_tx_squash', ...)` 経由の事前承認検査でも `SyscallPolicyPipeline` は `isApprovalPrecheck: true` で Stage 3.5 `onTxSquash` を呼び出す。`fast` 失敗時に事前承認前にブロックされること自体は Fail-Closed で安全だが、事前承認時と実実行時の 2 回走ることを意図通りとするか（あるいは `isApprovalPrecheck` 時の動作を明記するか）を注記しておくと、`WP-2C` テスト設計が明確になる。

### RV-005
- **分類 / 対象版 / 対象箇所**: `Suggest` / 基準ソース版 `225cc101566f` / `42_spec_auto_approval.md` §1.2
- **Evidence class / Evidence**:
  - E3 / `packages/agent_acp/lib/src/server/acp_bootstrap_wiring.dart:"final approvalHandler = base.approvalHandler ??"`
- **観測内容・改善の利点**:
  - `AcpBootstrapWiring.customizeBootstrapConfig` で `base.approvalHandler` が既に注入されているケース（単体テスト等）にも `InterceptingApprovalHandler` でラップするか、`AcpApprovalHandler` 生成時のみラップするかを 1 行明記しておくと、`WP-3A` のテスト配線時に解釈ブレを防げる。

---

## 6. 未確認事項

- なし（対象文書 10 本と実コードの主要契約・既存テストをすべて直接突合済み）。

---

## 7. 差分再確認結果（`PT-04b` / 計画版 `r2`）

- **再確認日時 / 担当**: `2027-01-01` / Lv.3 `fm-dev-reviewer`
- **対象差分**: `RV-001`〜`RV-005` に対する計画版 `r2` の改訂 5 ファイル（前回の有効な確認結果［観点 1〜4 の非変更範囲］はそのまま保持）
- **前回所見の解消状況**:

| 所見 ID | 指摘レベル | 判定 | 解消確認根拠（`Evidence`） |
| :--- | :---: | :---: | :--- |
| `RV-001` | `Must-fix` | **解消** | E4 / `42_spec_tool_assist.md:"result.error!.code == SyscallErrorCode.econflict && result.error!.reason == 'TARGET_BLOCK_NOT_FOUND'"`、`42_spec_tool_assist.md:"context.args['oldBlock']"`、`42_spec_tool_assist.md:"context.namespace!.resolveVirtualPath(rawPath, allowRoot: false, checkProtected: true, checkSymlinks: true, forWrite: false)"`（実コード `cas_file_editor.dart` / `fs_syscalls.dart` / `vfs_namespace.dart` と完全一致） |
| `RV-002` | `Must-fix` | **解消** | E4 / `40_specification.md:"acp_cli_profile_forwarding_test.dart,context_inspect_tokens_test.dart"`、`41_work_packages.md:"既存契約テスト 6 ファイル追従"`（`WP-3A` 排他所有範囲 `packages/agent_acp/**` 内で整合） |
| `RV-003` | `Suggest` | **解消** | E4 / `42_spec_verification.md:"allocateNamedWorkspace(workspaceName: wsName, workspaceRoot: wsRoot, baseChangeId: targetRev)"`、`42_spec_verification.md:"JjDriver.removeNamedWorkspace(workspaceName: wsName, workspaceRoot: wsRoot)"`、`42_spec_verification.md:"workingDir` には `/workspace` 仮想パス"` |
| `RV-004` | `Suggest` | **解消** | E4 / `42_spec_verification.md:"context.isApprovalPrecheck == true"` |
| `RV-005` | `Suggest` | **解消** | E4 / `42_spec_auto_approval.md:"デフォルトの `AcpApprovalHandler` を生成する場合のみ `InterceptingApprovalHandler`"` |

- **新規指摘**: **0 件**（`Critical: 0`, `Must-fix: 0`, `Suggest: 0`）
- **最終総合判定（`r2`）**: **`ready`**
  - 全 15 件の `今回実装` REQ（`REQ-01`〜`REQ-15`）、17 設計 ID（`[D-4001]`〜`[D-4305]`）、および 7 WP / 4 Wave（`WP-1`〜`WP-4`）について、Ring 0 差分 0 行・17 パッケージ DAG・Fail-Closed 境界・排他並列境界・実コード契約のすべてが整合しており、`implement` 工程（`WP-1`）を開始可能な状態である。
