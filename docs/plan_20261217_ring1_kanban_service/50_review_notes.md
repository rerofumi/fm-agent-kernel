# 50. 独立計画レビュー所見・対応履歴（50_review_notes.md）

- **プラン**: `docs/plan_20261217_ring1_kanban_service/`
- **区分 / 指摘対応モード**: `Full` / 通常（`Critical`・`Must-fix` を進行阻害条件とし、任意改善は `Suggest` として記録）
- **対象作業ID**: `PT-04`（初回独立計画準備完了レビュー） → `PT-04b`（独立差分再確認）
- **レビュー担当役**: `fm-dev-reviewer`（Lv.3 独立計画レビュー担当）
- **実施日**: `2026-12-17`
- **現在の総合準備完了判定**: **`ready`**（`PT-04b` にて `RV-001`〜`RV-004` 全 `Must-fix` 4 件および `RV-005`〜`RV-006` 全 `Suggest` 2 件の完全解消・新規阻害ゼロを確認；Lv.2 `plan` leader による `env_manifest.md`・`60_review_packet.md`・`90_status.md`・`docs/plan_index.md` 整備をもって計画工程 `ready` 返却可能。詳細は [§5 差分再確認記録（`PT-04b`）](#5-差分再確認記録pt-04b) を参照）
- **対象基準ソース版**: Git `HEAD` `d9b534c6aa0eb0df483c311c190b2af088e18f8e`（未コミット製品コード変更 0 件、既存テスト実測 175 ファイル）
- **検査対象計画成果物（`r1` ドラフト一式）**:
  - `docs/plan_20261217_ring1_kanban_service/10_claim.md`
  - `docs/plan_20261217_ring1_kanban_service/20_app_requirement.md`
  - `docs/plan_20261217_ring1_kanban_service/30_requirement.md`
  - `docs/plan_20261217_ring1_kanban_service/40_specification.md`
  - `docs/plan_20261217_ring1_kanban_service/41_work_packages.md`
  - `docs/plan_20261217_ring1_kanban_service/42_spec_core_primitives_and_jj.md`
  - `docs/plan_20261217_ring1_kanban_service/42_spec_kanban_service_and_clients.md`
- **次に進みたい作業**: `fm-dev-implement` による Wave 1（`WP-1A` ∥ `WP-1B` → `WP-1C`）〜 Wave 4（`WP-4A` → `WP-4B`）の段階実装開始

---

## 1. 初回レビュー時の総合準備完了判定（`PT-04` 履歴保持）

> **更新注記（`PT-04b`）**: 本節〜§4 は初回レビュー（`PT-04`）時点の判定と所見履歴をそのまま保持している。限定差分改訂（`PT-02a-fix`, `PT-02b-fix`, `PT-03-fix`）後の最新判定（**`ready`**）および全所見の解消検証結果は [§5 差分再確認記録（`PT-04b`）](#5-差分再確認記録pt-04b) に記録する。

- **初回判定結果（`PT-04`）**: **`not_ready`**（設計詳細・WP 分解における `Must-fix` 4 件の解消、および計画 `ready` 必須成果物である `env_manifest.md`・`60_review_packet.md` 作成後に `ready` 移行可能）
- **指摘件数サマリ**:
  - `Critical`: **0 件**
  - `Must-fix`: **4 件**（`RV-001`, `RV-002`, `RV-003`, `RV-004`）
  - `Suggest`: **2 件**（`RV-005`, `RV-006` — 通常モードでは見送り可・進行阻害外）
- **総評（進められる骨格と解消すべき境界不整合）**:
  - 利用者合意（案 A：単一 `agent_os_daemon.exe` を含む 3 `.exe` 構成維持、`packages/agent_kanban` への Ring 1 `SystemService` 分離、コア 5 パッケージからのカンバン依存完全除去、`--no-kanban` 非マウント動作、マウント時 100% 互換）に対する要求整理（`10` / `20` / `30` の `REQ-01`〜`REQ-10`）は漏れ・重複・架空数値目標ともにゼロであり、**要求文書（`10` / `20` / `30`）の改訂は不要**である。
  - Ring 0 `'svc:*'` 非アンビエント Capability 分離（`[D-2002]`）、純粋 `JjDriver` の Zone 再入検知付き `JjTransactionSession` / `runAtomicOps`（`jj op restore` 自動復元：`[D-2006]`）、および `Level 1 (LedgerStateStore._cardMutex) -> Level 2 (JjDriver._mutex)` 単方向ロック階層＋ロック外 `ApprovalGate` 承認待機（`[D-2013]`）の骨格も実コードと高い精度で整合している。
  - 一方、実コード全パッケージ（`lib/**` および全 175 テストファイル）との独立突合・反例検証により、① `--no-kanban` Mode B 起動時の `/workspace/board/proposals` VFS 書込保護欠落（`RV-001`）、② Mode B Genesis Bootstrap → Task フェーズ遷移時の `'svc:shared_board'` / `'svc:kanban'` 権限付与漏れ（`RV-002`）、③ `KernelBootstrapConfig` のランタイム syscall ビルダ受け皿／初期化順序および `deriveChildSession`（自動レビュー `'card:<id>:review'` 等）のサービス寄与継承規則欠落（`RV-003`）、④ 既存テスト 3 箇所のカンバン参照見落とし・`WP-1C` 過渡テストゲート矛盾・`[D-2019]` `--no-browser` フラグ名誤記（`RV-004`）の 4 件が確認された。これらはいずれも `42_spec_core`・`42_spec_kanban`・`41_work_packages`（および `40_specification.md` の件数表記 1 箇所）の局所改訂で解消可能である。

---

## 2. 重点観点別の独立検証結果

### 観点 1：利用者の目的・合意条件（案 A）と `30_requirement.md`（`REQ-01`〜`REQ-10`）・ID 一意性の整合
- **確認結果**: **適合（阻害事項なし）**
  - `30_requirement.md` の `REQ-01`〜`REQ-10`（全 10 件）はすべて状態 `今回実装`（`未確定` 0 件）で定義され、3 `.exe` 維持（`REQ-09`）、8 パッケージ単方向 DAG とコア 5 パッケージ＋`agent_workbench` カンバン非依存（`REQ-01`）、`resourceScope` 照合と `chat:group` 権限間借り解消（`REQ-02`）、Ring 1 `SystemService` と `--no-kanban` Fail-Closed 着脱（`REQ-03`）、汎用ランタイムフック化（`REQ-04`）、純粋 `JjDriver` 機構化（`REQ-05`）、`agent_kanban` 完全互換と `ao-dev-kanban` スキル互換（`REQ-06`）、CLI / Pure-Wire ワークベンチ互換（`REQ-07`）、`E3-1`〜`E3-6` とコア単体 `dart test` 独立完走（`REQ-08`）、現行文書 As-Built 同期（`REQ-10`）を検証可能な受入条件と Evidence class（`E1`/`E2`/`E3`）で網羅している。合意にない性能数値目標の新設もない。
  - ID 一意性検査：`REQ-01`〜`REQ-10`（`30_requirement.md` 定義 10 件・重複 0）、`D-2001`〜`D-2011`（`42_spec_core` 定義 11 件・重複 0）、`D-2012`〜`D-2020`（`42_spec_kanban` 定義 9 件・重複 0、`40_specification.md` §2 全 20 件 1:1 対応・サイズ 14,690 bytes < 15KB）、`WP-1A`〜`WP-4B`（`41_work_packages.md` 定義 10 件・重複 0）すべて一意であることを機械確認した。

### 観点 2：セキュリティ反例・権限横昇格・VFS 境界（`REQ-02`, `REQ-04`）
- **確認結果**: **基本機構は適合、反例 2 件要修正（`RV-001`, `RV-002`）**
  - **適合を確認した箇所**:
    - `CapabilityTable` の `'svc:*'` 非アンビエント分離（`[D-2002]`）を実コード `packages/agent_kernel/lib/src/capability.dart`・`skill_registry.dart`・`syscall_policy_pipeline.dart` および `packages/agent_runtime/lib/src/syscalls/{syscall_access_guard,syscall_catalog}.dart` と突合した。既存リポジトリ内に `'svc:'` プレフィックスの既存利用は 0 件であり、`hasScopedRightForContext`（`hasRightForContext` からの委譲を含む）により `'svc:kanban'` / `'svc:shared_board'` の `CapRight.writeCow` から `requiredScope == null` の `sys_write_file` / `sys_edit_block` / `sys_persona_bootstrap_commit` / Stage 4 `CapRight.requestApproval` への横昇格は完全に遮断される。
    - Ring 3 子ワーカー派生（`deriveForProfile` → `deriveForChild`）は `profile.primaryResourceScope`（`'/workspace'` または `'net:public_readonly'`）に対して `nonServiceRights` を上限とするため、`'svc:*'` 権限が Ring 3 子ワーカーへ漏洩することはない。
    - `SkillRegistry.checkAccess` の `cspace.nonServiceRights` 参照により、`/workspace` 書込権を持たない `chat:group` が `'svc:*'` の `writeCow` で書込系スキルを誤解禁する副作用を防ぎつつ、`misc/skills/ao-dev-kanban/SKILL.md` の `required_capabilities: [read, vcsRead]` は `/workspace` の `nonServiceRights` で従来どおり充足される。
    - `SyscallCatalog.filterSchemasForPcb` の `W⊕N`（Workspace ⊕ Net）隔離判定も `pcb.cspace.nonServiceRights` 参照により `webResearcher` 等への干渉ゼロが保たれる。また `RetrospectiveRunner`・`PersonaConsultRunner`・`TaskDecompositionService` の明示 `leadCspace` 注入セッションには `'svc:*'` が付与されないことも全 `leadCspace` 呼び出し箇所の走査で確認した。
  - **発見した反例（`Must-fix`）**:
    1. **`RV-001`**: `--no-kanban` で Mode B（`cwd == botHome`, `isTargetDerivedFromAgentHome == true`）を起動した場合、`[D-2008]` がコア `VfsAclPolicyBuilder.botHomeTaskReadOnlySubpaths` から `'/workspace/board'` を完全撤去しているため、コア自己成長機能が引き続き使用する `/workspace/board/proposals/*.json`（共有スキル昇格提案 JSON）および既存 Bot Home 上の `/workspace/board/cards/*/card.md` が Task Phase エージェントから直接 `sys_write_file` / `sys_edit_block` で改ざん・偽造可能になる（既存セキュリティ制約 `TA-P4-06` の回帰）。
    2. **`RV-002`**: 未初期化 Mode B Bot Home（Bootstrap フェーズ）で `sys_persona_bootstrap_commit` 実行後、Turn 2 開始時に `KernelBootstrap.reloadContext()` が `leadCspace: pcb.cspace` を渡して `SessionRunPhase.task` へ自動遷移する際、`buildLeadCSpace` が `if (customCspace != null) return customCspace;` で早期リターンするため、遷移後のセッションに `'svc:shared_board'` と `'svc:kanban'` が付与されずボード操作が `CAPABILITY_DENIED` となる。

### 観点 3：実コードとの細部整合・隠れた結合・IF 一致・175 テスト再配置マップ（`REQ-01`, `REQ-03`〜`REQ-08`）
- **確認結果**: **50 旧ソースファイル移設境界は完全網羅、コア／サービス間 IF・テスト資産マップに要修正 2 件（`RV-003`, `RV-004`）および任意改善 2 件（`RV-005`, `RV-006`）**
  - **適合を確認した箇所**:
    - 文字列保護付きコメント除去レキサを用いてコア 5 パッケージの `lib/**/*.dart` 全ファイルを走査した結果、移設対象 45 コアファイル（`agent_domain` 8 + `agent_drivers` 6 + `agent_runtime` 31；これに `agent_acp` 5 ファイルを加えて全 50 旧ファイル）以外の残留コアファイルでカンバン／積層タスク識別子を含む箇所は、`42_spec_core` で変更対象として明示された 17 ファイル（`acp_protocol_constants.dart`, `shared_daemon_launcher.dart`, `wire_json_params_reader.dart`, `jj_driver.dart`, `jj_stacked_merge_ops.dart`, `jj_workspace_manager.dart`, `jj_workspace_ops.dart`, `actor_session_manager.dart`, `background_job_scheduler.dart`, `context_inspection_service.dart`, `kernel_bootstrap.dart`, `persona_management_service.dart`, `process_runner.dart`, `process_signal_dispatcher.dart`, `persona_consult_runner.dart`, `bootstrap_config.dart`, `bootstrap_driver_wiring.dart`, `session_context_compiler.dart`, `agent_prompts.dart`, `chat_workspace_rebind_service.dart`, `syscall_catalog.dart`）に 100% 収まっており、隠れた未把握ソースファイルは **0 件** であった。
    - 新設 `E3-6` の 4 正規表現（`[D-2017]` §6.2）をコメント除去後の正当コアコード（`pcb.dart`, `trajectory_distiller.dart`, `shared_board_coordinator.dart`, `shared_board_syscalls.dart`, `shared_board_store.dart`, `shared_board_document.dart` 等）に適用し、誤検知（False Positive）が **0 件** であることも確認した。
    - 移設 49 ファイルのパッケージ境界横断 import を全件検査し、`agent_runtime.dart`（`drainable_async_queue.dart`, `workspace_scoped_registry.dart` 等既に公開済み）、`agent_drivers.dart`（`[D-2004]` で `src/common/*` 4 本を追加公開、`jj_cli_runner.dart` / `jj_workspace_manager.dart` は既に `fs_jj_drivers.dart` で公開済み）、`agent_wire.dart`（`JsonRpcException`, `JsonRpcErrorCodes` 公開済み）で解決可能であることを確認した。また `SystemServiceHost` の全メンバーが旧 `Board*RpcHandlers` / `StackRpcHandlers` の `host.*` 参照（`config.clock` → `host.clock` 含む）を過不足なくカバーしていることを確認した。
  - **発見した不整合（`Must-fix`）**:
    - **`RV-003`**: `[D-2010]` の `ServiceSessionContribution.buildRuntimeSyscalls`（および `extraGroupChatActionHints`）に対応する `KernelBootstrapConfig` フィールドと `KernelBootstrap.create` 内の初期化順序（`bootstrap = KernelBootstrap._(...)` より後での呼び出し）、`KernelBootstrapConfig.deriveChildSession`（特にカード実装／自動レビュー `'card:<id>:review'` 用の `autonomousTaskExecution` と `rehydratedActor`）でのサービス寄与継承規則、および `AcpServer` 非経由の `BoardCardSessionBinder` 単体セッションへの寄与適用ヘルパが未定義。
    - **`RV-004`**: 全 175 テストファイル＋6 `test/support/*.dart` を実走査した結果、`[D-2018]` で「③ 無変更で残留」とされたテストの中に削除対象シンボルを参照するファイル（`agent_workbench/test/bridge_router_and_server_routes_test.dart`, `agent_drivers/test/jj_lock_registry_and_workspace_naming_test.dart`, `agent_acp/test/acp_reasoning_effort_and_cli_test.dart` ほか `bootstrapFactory` 手動再構築テスト群）が残っており、さらに `[D-2019]` §8.2 の `acp_kanban_app.exe` フラグ名が `--no-browser`（実コードは `--no-open-browser`）と誤記されている。

### 観点 4：並行制御・ロック順序・失敗時／状態失効時の振る舞い（`REQ-03`, `REQ-05`, `REQ-06`）
- **確認結果**: **適合（`RV-001` の Mode B `--no-kanban` VFS 保護を除き阻害事項なし）**
  - `Level 1 (LedgerStateStore._cardMutex) -> Level 2 (JjDriver._mutex)` の単方向ロック順序が、`CardMainlineIntegrationService` の 3 Step 分離（Step A Level 1 解放 → Step B Level 2 `runAtomicOps` → Step C Level 1 確定＆6 条件自動アーカイブ）および `PlanSquashService` の 6 Step 分離（Step 3 `AuditedApprovalExecutor` 承認待機中は Level 1・Level 2 ともに非保持）で厳密に守られている。
  - `JjTransactionSession` は `JjDriver` 自体を公開せず、万一コールバック内から同一 `_mutex` を再取得するパスが呼ばれても Zone トークン（`_jjMutexZoneKey`）でデッドロックせず即座に `StateError('JJ_DRIVER_LOCK_REENTRY_FORBIDDEN: ...')` を送出する。また途中失敗・例外時はロック解放前に `jj op restore <preOpId>` と `refreshWorkspacesOnRollback` が実行され、Pattern B-1 競合検出（`r.ok == true`, `cardBaseConflict`）時は本流 `@` を無傷に保ったまま `ws-card-*` を保持して `board_retry_integrate` へ引き継ぐ設計が実コード `jj_mainline_card_integrator.dart` / `jj_plan_squash_ops.dart` と完全一致している。
  - 状態失効・切替時の安全性：`AcpServer.dispose()` は `_mountedServices.reversed` を先行 `dispose()` して進行中ランナーを協調停止・ドレインしつつ未完了 `ws-card-*` と `card.md`/`.json`・`.agent_os/sessions/` スナップショットを保全するため、`--no-kanban` 起動 ⇄ 通常起動の往復でも状態破損が起きない（Mode B `--no-kanban` 時の VFS 書込保護のみ `RV-001` で補強する）。

### 観点 5：段階移行 Wave / WP のコンパイル可能性・排他所有権・AOT 先行再ビルド順序（`41_work_packages.md`）
- **確認結果**: **排他所有権・`core_deps.dart` 過渡戦略・AOT 先行再ビルド順序は適合、WP 境界テストゲート 1 件要調整（`RV-004` に統合）**
  - 並列 WP ペア（`WP-1A` ∥ `WP-1B` および `WP-2A` ∥ `WP-2B`）の編集対象ファイル集合は交差が空集合（$\emptyset$）であり、`RV-004` で `WP-2B` に `packages/agent_workbench/test/bridge_router_and_server_routes_test.dart` を追加しても `WP-2A` との重複は 0 件のまま維持される。
  - `packages/agent_kanban/lib/src/core_deps.dart` への過渡 `hide` 集約と `WP-3A` `agent_acp/test/` での `as kanban` / `show` import 方針は、過渡期の `ambiguous_import` とパージ後の `undefined_hidden_name` を同時に防ぐ有効な設計である。
  - `WP-4A` で `mise run build` を最優先実行してから `stage3_architecture_and_purity_test.dart`・E2E・`mise run check` を走らせる順序規定も、古い `build/agent_os_daemon.exe` 優先解決罠を防ぐ上で適切である。
  - ただし `WP-1C`（`packages/agent_runtime/lib/**` のみ編集可・既存テスト全件合格必須）で `SyscallCatalog.entries` の 43 件化と `SharedBoard` の `'svc:shared_board'` 化を即座に既定経路へ適用すると既存 `agent_runtime/test/` 4 本と `agent_acp/test/` 1 本が失敗するため、`RV-004` のとおり過渡シム境界を整える必要がある。

---

## 3. レビュー所見一覧（`RV-001` 〜 `RV-006`）

### `Must-fix`（進行阻害事項：計 4 件）

```text
所見ID: RV-001
分類 / 対象版 / 対象箇所: Must-fix（セキュリティ反例・既存 VFS 保護回帰） / Git HEAD d9b534c6 / 42_spec_core_primitives_and_jj.md §5.2 (1) [D-2008] VfsAclPolicyBuilder
指摘レベル: Must-fix
Evidence class / Evidence: E3 / docs/plan_20261217_ring1_kanban_service/30_requirement.md:"維持すべき既存の安全性・不変制約", docs/plan_20261217_ring1_kanban_service/42_spec_core_primitives_and_jj.md:"botHomeTaskReadOnlySubpaths（L36-47）から '/workspace/board' を除去し", packages/agent_drivers/lib/src/skills/skill_mutation_driver.dart:"final proposalVirtualPath = '/workspace/board/proposals/$proposalFileName';", packages/agent_drivers/lib/src/skills/shared_skill_promoter.dart:"p.join(normHome, 'board', 'proposals', proposalFileName)", packages/agent_runtime/lib/src/growth/growth_status_inspector.dart:"Directory(p.join(normalizedHome, 'board', 'proposals'))", packages/agent_kernel/test/vfs_board_acl_exception_test.dart:"permits writes under /workspace/board/cards/*/artifacts while blocking card.md, proposals, and parent board paths"
未実施・未解決: [D-2008] §5.2 (1) がコア VfsAclPolicyBuilder.botHomeTaskReadOnlySubpaths から '/workspace/board' を完全に除去し KanbanSystemService マウント時のみ寄与する仕様としているため、Mode B（cwd == botHome, isTargetDerivedFromAgentHome == true）を --no-kanban で起動した場合、コア残留の自己成長・共有スキル昇格機能（SkillMutationDriver / SharedSkillPromoter / GrowthStatusInspector / PersonaInspectionService）が信頼済み制御パスとして参照する '/workspace/board/proposals/*.json'、および既存 Bot Home 上に存在する '/workspace/board/cards/*/card.md' が Task Phase エージェントの sys_write_file / sys_edit_block に対して書込可能になる（SKILL_NOT_VERIFIED_FOR_SHARED 成熟度ゲート迂回偽造および一時 --no-kanban 起動時の既存カード資産改ざんを許す TA-P4-06 回帰）。
次の作業への影響: WP-1C / WP-3B の実装で Mode B --no-kanban 運用時（REQ-03 受入条件 5）の Ring 0 VFS ACL セキュリティ境界が弱体化する。
対応候補 / 解消を確認する方法:
  - 対応候補: VfsAclPolicyBuilder.botHomeTaskReadOnlySubpaths のコア既定保護パスに '/workspace/board/proposals'（または Bot Home 制御ディレクトリ全体として '/workspace/board' をコア Read-Only に維持し、KanbanSystemService マウント時のみ extraBotHomeReadOnlySubpaths: ['/workspace/board'] と書込例外 extraBotHomeWritableExceptionSubpaths: ['/workspace/board/cards/*/artifacts'] を寄与；いずれも REQ-01 / E3-6 禁止パターンに非該当）を残すよう 42_spec_core §5.2 (1)（および関連記述）を更新する。
  - 解消確認方法: 42_spec_core §5.2 (1) において --no-kanban Mode B Task Phase でも '/workspace/board/proposals/*.json'（および既存 '/workspace/board' 制御ファイル）への直接書込が EACCES: READ_ONLY_SUBPATH で拒否され、かつ非マウント時は '/workspace/board/cards/*/artifacts' 書込例外が開かないことが明記されていることを確認する。
```

```text
所見ID: RV-002
分類 / 対象版 / 対象箇所: Must-fix（状態遷移反例・Genesis Bootstrap 完了後の権限欠落） / Git HEAD d9b534c6 / 42_spec_core_primitives_and_jj.md §3.2, §3.4 [D-2003] SessionContextCompiler.buildLeadCSpace & KernelBootstrap.reloadContext
指摘レベル: Must-fix
Evidence class / Evidence: E3 / docs/plan_20261217_ring1_kanban_service/30_requirement.md:"REQ-02", docs/plan_20261217_ring1_kanban_service/42_spec_core_primitives_and_jj.md:"if (customCspace != null) {", docs/plan_20261217_ring1_kanban_service/42_spec_core_primitives_and_jj.md:"if (runPhase == SessionRunPhase.task) {", packages/agent_runtime/lib/src/kernel_bootstrap.dart:"leadCspace: pcb.cspace,", packages/agent_runtime/lib/src/kernel_bootstrap.dart:"if (_pendingBootstrapTransition) {", packages/agent_runtime/test/persona_bootstrap_genesis_test.dart:"Turn 2 start boundary auto-transitions to Mode B (generation == 2, Task Phase)."
未実施・未解決: 未初期化 Mode B Bot Home（Turn 1: SessionRunPhase.bootstrap）では [D-2003] §3.2 の `if (runPhase == SessionRunPhase.task)` により pcb.cspace に `'svc:shared_board'` と `'svc:kanban'`（extraServiceCapabilities）が付与されない。その後 `sys_persona_bootstrap_commit` が成功して Turn 2 開始時に `_handleBeforeTurnStart()` → `reloadContext()` が呼ばれる際、実コード `reloadContext()` は `leadCspace: pcb.cspace`（非 null）を渡すため、`buildLeadCSpace` 冒頭の `if (customCspace != null) return customCspace;` で即座に旧 CSpace が返却され、`SessionRunPhase.task` へ遷移した後も同一セッションの `pcb.cspace` に `'svc:shared_board'` と `'svc:kanban'` が一切付与されない（ツールスキーマ非露出および `EPERM: CAPABILITY_DENIED` 発生）。
次の作業への影響: WP-1C / WP-3A / WP-3B において、未初期化 Bot Home を Genesis Bootstrap で初期化した直後のセッションから共有ボードおよびカンバンツールが利用不能となる。
対応候補 / 解消を確認する方法:
  - 対応候補: `KernelBootstrap` に呼び出し元が明示 `config.leadCspace` を指定したか（`_hasExplicitCustomLeadCspace`）と `_extraServiceCapabilities` / `_extensionCatalogEntries` 等を保持させ、`reloadContext()` で `!_hasExplicitCustomLeadCspace` かつ `compiled.runPhase == SessionRunPhase.task` へ遷移した際に、Bot Mode `'svc:shared_board'`（非相談セッション時）および `_extraServiceCapabilities` を `pcb.cspace.grant(...)` で昇格反映してから `buildLeadToolSchemas` をフィルタリングする手順を 42_spec_core §3.2 / §3.4 に明記する（明示 `config.leadCspace` が注入された `RetrospectiveRunner` / `PersonaConsultRunner` / `TaskDecompositionService` 等の減衰 CSpace は従来どおり保護される）。
  - 解消確認方法: 42_spec_core §3.2 / §3.4 に `SessionRunPhase.bootstrap -> SessionRunPhase.task` 自動遷移時の `pcb.cspace` サービススコープ付与と `reloadContext()` の全拡張フィールド引き継ぎが明記されていることを確認する。
```

```text
所見ID: RV-003
分類 / 対象版 / 対象箇所: Must-fix（コア／サービス間 IF 欠落・deriveChildSession 継承規則未定義） / Git HEAD d9b534c6 / 42_spec_core_primitives_and_jj.md §5.1 (3) [D-2007], §6.1 (1) [D-2010] および 42_spec_kanban_service_and_clients.md §3.2〜§3.3 [D-2014]
指摘レベル: Must-fix
Evidence class / Evidence: E3 / docs/plan_20261217_ring1_kanban_service/42_spec_core_primitives_and_jj.md:"KernelBootstrapConfig / RuntimeCollaboratorsConfig から boardCoordinator および stackedTaskManager フィールドを撤去し", docs/plan_20261217_ring1_kanban_service/42_spec_core_primitives_and_jj.md:"final List<SyscallDefinition> Function(KernelBootstrap bootstrap)?", packages/agent_runtime/lib/src/kernel_bootstrap.dart:"SyscallCatalog.registerDefinitionsToGate(", packages/agent_runtime/lib/src/bootstrap/bootstrap_config.dart:"final derivedMcpAndSkills = McpAndSkillsConfig(", packages/agent_runtime/lib/src/board/board_card_session_binder.dart:"kind: DerivedSessionKind.cardExecution,"
未実施・未解決: 以下の 3 点で `ServiceSessionContribution` と `KernelBootstrap` / `BoardCardSessionBinder` 間の結線仕様が不足している：
  1. `[D-2010]` §6.1 の `ServiceSessionContribution` にある `buildRuntimeSyscalls`（`List<SyscallDefinition> Function(KernelBootstrap)`）および `extraGroupChatActionHints` を保持するフィールドが `[D-2007]` §5.1 (3) の `KernelBootstrapConfig` 追加フィールド一覧に存在しない。また実コード `KernelBootstrap.create` では `SyscallCatalog.registerDefinitionsToGate` が `bootstrap = KernelBootstrap._(...)` より前に実行されるため、`buildRuntimeSyscalls(bootstrap)` を `bootstrap` 初期化前に呼ぶと `LateInitializationError` となる。
  2. 実コード `KernelBootstrapConfig.deriveChildSession` は `McpAndSkillsConfig` / `RuntimeCollaboratorsConfig` を新規構築するため、新設サービス寄与フィールド群の `DerivedSessionKind` 別継承規則が未定義である。特に `BoardCardSessionBinder.attachCardRuntimeToConfig` は `deriveChildSession(kind: DerivedSessionKind.autonomousTaskExecution, ...)` でカード実装セッション `'card:<id>'` と自動レビューセッション `'card:<id>:review'` を派生させるため、ここで `extraServiceCapabilities`（`'svc:kanban'`）・`extensionCatalogEntries`・`runtimeSyscallBuilders`・VFS ACL 追加パス・`customWorkingCopySyncForPcb` が継承されないと、自動レビューセッションから `sys_board_transition` が消滅してレビュー判定遷移（REQ-06）が動作しなくなる（逆に `personaConsult` と `retrospective` では `'svc:*'` Capability とサービス更新系ビルダを非継承にして隔離する必要がある）。
  3. `packages/agent_kanban/test/**`（全 28 テスト）など `AcpServer` を介さず `BoardCoordinator` / `ActorSessionManager` / `KernelBootstrapConfig` を直接構築する経路に対し、`KanbanSystemService`（または `BoardCardSessionBinder` 共通ヘルパ）から `'svc:kanban'`・6 種 syscall・`/workspace/board` VFS ACL・カスケード同期フックを `KernelBootstrapConfig` へ冪等適用する API が明示されていない。
次の作業への影響: WP-1C と WP-2A の間で共有 IF の解釈乖離が生じ、自動レビュー `'card:<id>:review'`・`workspace_switch` 再水和（`rehydratedActor`）・`agent_kanban` 単体テスト群で syscall 未登録または `LateInitializationError` が発生する。
対応候補 / 解消を確認する方法:
  - 対応候補:
    (a) 42_spec_core §5.1 (3) の `KernelBootstrapConfig` に `runtimeSyscallBuilders`（`List<List<SyscallDefinition> Function(KernelBootstrap)>`）等を追加し、`KernelBootstrap.create` では `bootstrap = KernelBootstrap._(...)` 構築直後に `runtimeSyscallBuilders` を評価して `bootstrap.syscallGate` へ登録（重複名は Fail-Closed 拒否）する順序を明記する。
    (b) `KernelBootstrapConfig.deriveChildSession` における 4 `DerivedSessionKind` ごとの継承規則（`autonomousTaskExecution` および `rehydratedActor` はサービス寄与フィールド一式を継承、`personaConsult` および `retrospective` は `'svc:*'` Capability・`runtimeSyscallBuilders`・`customWorkingCopySyncForPcb` を非継承隔離）を 42_spec_core §5.1 (3) に明記する。
    (c) 42_spec_kanban §3.2 / `BoardCardSessionBinder` に、`AcpServer` 非経由の単体セッションおよび `attachCardRuntimeToConfig` が `KernelBootstrapConfig` へカンバン寄与一式を冪等適用するヘルパメソッドを明記する。
  - 解消確認方法: 42_spec_core と 42_spec_kanban の双方でフィールド名・初期化順序・`deriveChildSession` 4 分岐・単体セッション適用ヘルパが一致して記述されていることを確認する。
```

```text
所見ID: RV-004
分類 / 対象版 / 対象箇所: Must-fix（既存テスト資産のカンバン参照見落とし・WP-1C 過渡ゲート矛盾・CLI フラグ名誤記） / Git HEAD d9b534c6 / 42_spec_kanban_service_and_clients.md §5.1 [D-2016], §7.1〜§7.4 [D-2018], §8.2 [D-2019]、40_specification.md §2 [D-2018] 行、および 41_work_packages.md §2, §3.2, §5 (WP-1C, WP-2B, WP-3A, WP-3C, WP-4A)
指摘レベル: Must-fix
Evidence class / Evidence: E3 / packages/agent_workbench/test/bridge_router_and_server_routes_test.dart:"AcpNotifications.boardEvent,", packages/agent_workbench/test/bridge_router_and_server_routes_test.dart:"case AcpMethods.boardList:", packages/agent_drivers/test/jj_lock_registry_and_workspace_naming_test.dart:"JjWorkspaceOps.cardWorkspaceName('card-42')", packages/agent_acp/test/acp_reasoning_effort_and_cli_test.dart:"stackedTaskManager: cfg.stackedTaskManager,", packages/agent_acp/test/acp_stage3_team_and_cli_test.dart:"KernelBootstrapConfig(", packages/agent_runtime/test/syscall_catalog_and_access_guard_test.dart:"defaultSyscallRequiredRights matches baseline 49 syscalls 1:1", packages/agent_workbench/lib/src/kanban_cli_runner.dart:"'no-open-browser'", docs/plan_20261217_ring1_kanban_service/42_spec_kanban_service_and_clients.md:"build\acp_kanban_app.exe --port 0 --no-browser"
未実施・未解決: 実テスト全 175 ファイルの突合により、WP 完了ゲートを阻害する以下 4 点の不整合が確認された：
  1. `packages/agent_workbench/test/bridge_router_and_server_routes_test.dart` が `AcpNotifications.boardEvent` と `AcpMethods.boardList` を直接参照しているが、`[D-2016]` / `[D-2018]` で「無変更残留」とされ、`WP-2B` の排他編集範囲も `packages/agent_workbench/lib/**` に限定されているため、`WP-3C` で `agent_wire` から定数を削除すると `dart analyze` がコンパイルエラーになる。
  2. `packages/agent_drivers/test/jj_lock_registry_and_workspace_naming_test.dart` が `JjWorkspaceOps.cardWorkspaceName('card-42')` を呼び出しているが、`[D-2018]` / `WP-3C` で「無変更残留」とされているため、`WP-3C` で `cardWorkspaceName` を撤去すると `dart test packages/agent_drivers/test`（REQ-08 受入条件 3）がコンパイルエラーになる。
  3. `packages/agent_acp/test/` において、`[D-2018]` §7.3 は `acp_rpc_params_test.dart` 1 本のみを更新対象としているが、実際には `acp_reasoning_effort_and_cli_test.dart`（`WP-3A` 列挙からも漏れ）と `acp_workbench_rpc_test.dart`（5 箇所）が `cfg.stackedTaskManager` / `cfg.boardCoordinator` を参照しており、さらに `acp_stage3_team_and_cli_test.dart`・`acp_profiles_skills_and_actor_server_test.dart` 等の `bootstrapFactory` が `cfg.copyWith(...)` を使わず新規 `KernelBootstrapConfig(...)` を手動構築しているため、`AcpBootstrapWiring` が付与した `KanbanSystemService` 寄与（`'svc:kanban'`・6 種 syscall・カスケード同期）が脱落する。
  4. `WP-1C` は編集範囲を `packages/agent_runtime/lib/**` のみ（テスト編集不可）としつつ `dart test packages/agent_runtime/test packages/agent_acp/test` 全件合格を完了条件としているが、同時に `WP-1C` で `SyscallCatalog.entries` を 43 件化し `SharedBoard` を `'svc:shared_board'`（`CapRight.read`/`writeCow`）へ切り替えると、未編集の既存 `syscall_catalog_and_access_guard_test.dart`（49 件一致アサート）・`group_chat_decomposition_and_rebind_test.dart`・`persona_board_syscalls_dependencies_test.dart`・`runtime_execution_splits_test.dart`・`acp_rpc_router_and_syscall_catalog_test.dart` が失敗する。また `[D-2019]` §8.2 項目 3 の `acp_kanban_app.exe --port 0 --no-browser` は実在フラグ `--no-open-browser` の誤記であり終了コード `64` で失敗する。
次の作業への影響: Wave 1 (`WP-1C`)・Wave 3 (`WP-3A`, `WP-3B`, `WP-3C`)・Wave 4 (`WP-4A`) の各 WP 完了確認コマンドが計画どおりに通過しない。
対応候補 / 解消を確認する方法:
  - 対応候補:
    (1) `WP-2B` の排他編集範囲に `packages/agent_workbench/test/bridge_router_and_server_routes_test.dart`（`WorkbenchKanbanNotifications.boardEvent` / `WorkbenchKanbanMethods.boardList` への 2 箇所置換；`WP-2A` との重複は 0 件のまま）を追加し、`[D-2016]` / `[D-2018]`（および `40_specification.md` §2 `[D-2018]` 行の分割／更新件数）を同期する。
    (2) `[D-2018]` §7.1/§7.3 および `WP-3C` の `agent_drivers` 更新対象に `jj_lock_registry_and_workspace_naming_test.dart`（`cardWorkspaceName` アサート 1 箇所の `agent_kanban` 側への移設）を追加する。
    (3) `[D-2018]` §7.1/§7.3 および `WP-3A` の `agent_acp/test/` 更新対象に `acp_reasoning_effort_and_cli_test.dart` ほか `bootstrapFactory` 利用テストの `cfg.copyWith(...)` 適合と `KanbanSystemService` 経由の `boardRegistry` 参照更新を明記する。
    (4) `WP-1C` では `SystemService` マウント経路用の `SyscallCatalog.coreEntries`（43 件）を先行追加しつつ既存の `SyscallCatalog.entries`（49 件）およびレガシー経路は既存 175 テスト無変更合格を保つ過渡構成とし、`WP-3B`（ランタイムテスト更新と同一 WP）で `SyscallCatalog.entries` 本体を 43 件へ確定切替するよう `41_work_packages.md` `WP-1C` / `WP-3B` を整理する。あわせて `[D-2019]` §8.2 の `--no-browser` を `--no-open-browser` に修正する。
  - 解消確認方法: `[D-2016]`・`[D-2018]`・`[D-2019]`・`40_specification.md`・`41_work_packages.md` のファイル一覧・件数表・排他編集範囲・CLI フラグ名が実コードと 100% 一致していることを確認する。
```

---

### `Suggest`（任意改善事項：計 2 件 — 進行阻害外）

```text
所見ID: RV-005
分類 / 対象版 / 対象箇所: Suggest（純粋性自動検査 E3-6 の検出網羅性向上） / Git HEAD d9b534c6 / 42_spec_kanban_service_and_clients.md §6.2 [D-2017] E3-6 Check 3
指摘レベル: Suggest
Evidence class / Evidence: E3 / docs/plan_20261217_ring1_kanban_service/30_requirement.md:"Kanban, kanban,", docs/plan_20261217_ring1_kanban_service/42_spec_kanban_service_and_clients.md:"KanbanSystemService|KanbanRpc\w*|KanbanPrompts|kanbanMaxSteps\w*"
未実施・未解決: 30_requirement.md REQ-01 受入条件 3 はコア 5 パッケージの `lib/**`（コメント除去後）における禁止シンボルとして `Kanban`, `kanban` を挙げているが、[D-2017] §6.2 の E3-6 正規表現は特定プレフィックス（`KanbanSystemService|KanbanRpc\w*|KanbanPrompts|kanbanMaxSteps\w*` 等）のみを列挙しているため、仮に `defaultKanbanMaxStepsPerTurn` やプロンプト文字列中の `'... Kanban ...'` が残っても E3-6 では検出されない。実コード走査の結果、パージ後のコア 5 パッケージ（コメント除去後）には `RegExp(r'kanban', caseSensitive: false)` にマッチする正当なコア識別子・文字列は 0 件である。
次の作業への影響: 必須阻害ではないが、採用すると REQ-01 受入条件 3 の機械保証がより完全になる。
対応候補 / 解消を確認する方法: [D-2017] §6.2 Check 3 の禁止パターンに `RegExp(r'kanban', caseSensitive: false)` を追加する（通常モードでは見送りも可）。
```

```text
所見ID: RV-006
分類 / 対象版 / 対象箇所: Suggest（agent_kanban RPC パラメータ／エラー変換ヘルパの自足化明記） / Git HEAD d9b534c6 / 42_spec_kanban_service_and_clients.md §1.2 (D) [D-2012] kanban_rpc_params.dart / board_rpc_common.dart
指摘レベル: Suggest
Evidence class / Evidence: E3 / packages/agent_acp/lib/src/server/board_decompose_squash_rpc_handlers.dart:"final modelOverride = reader.optionalModelId(", packages/agent_acp/lib/src/server/acp_rpc_params.dart:"Never throwSyscallRpcError("
未実施・未解決: 移設元の `board_*_rpc_handlers.dart` および `vcs_stack_rpc_handlers.dart` は `package:agent_acp` 内の `AcpRpcParams`（`optionalModelId`, `optionalReasoningEffort`, `optionalCardBudget`）と `throwSyscallRpcError` を利用している。[D-2012] §1.2 (D) は `board_rpc_common.dart` の `SyscallError -> JsonRpcException` 変換と `kanban_rpc_params.dart` の `requireCardId` / `optionalCardBudget` を記載しているが、`optionalModelId`・`optionalReasoningEffort` も `WireJsonParamsReader.jsonRpc` 上のヘルパとして `kanban_rpc_params.dart` に含める旨を補足しておくと WP-2A 実装時の手戻りを防ぎやすい。
次の作業への影響: WP-2A の内部実装判断で解決可能な範囲であり進行阻害ではない。
対応候補 / 解消を確認する方法: 42_spec_kanban §1.2 (D) の `kanban_rpc_params.dart` 説明に `optionalModelId` / `optionalReasoningEffort`（および `board_rpc_common.dart` の `throwSyscallRpcError`）を明記する（通常モードでは見送りも可）。
```

---

## 4. `ready` 移行に向けた解消条件と差分再レビュー範囲

1. **計画文書の修正対象（`Must-fix` 4 件のみ）**:
   - `10_claim.md`, `20_app_requirement.md`, `30_requirement.md`：**変更不要**（現行のままで `ready` 基準を満たしている）。
   - `42_spec_core_primitives_and_jj.md`：`RV-001`（§5.2 `[D-2008]`）、`RV-002`（§3.2/§3.4 `[D-2003]`）、`RV-003`（§5.1 `[D-2007]` `KernelBootstrapConfig` & `deriveChildSession`）。
   - `42_spec_kanban_service_and_clients.md`：`RV-003`（§3.2 `[D-2014]` 単体セッション寄与適用ヘルパ）、`RV-004`（§5.1 `[D-2016]`、§7.1〜§7.4 `[D-2018]`、§8.2 `[D-2019]` `--no-open-browser`）。
   - `40_specification.md`：`RV-004` に伴う §2 `[D-2018]` 行の分割／更新テスト件数表記の同期。
   - `41_work_packages.md`：`RV-004`（`WP-1C` 過渡 `SyscallCatalog` 境界、`WP-2B` 編集範囲への `bridge_router_and_server_routes_test.dart` 追加、`WP-3A` / `WP-3C` 更新対象テスト明記）。
2. **計画工程（Lv.2 `plan` leader）の完了必須成果物**:
   - `RV-001`〜`RV-004` の修正反映と差分再レビュー確認、ならびに `docs/plan_20261217_ring1_kanban_service/env_manifest.md`（環境宣言）および `docs/plan_20261217_ring1_kanban_service/60_review_packet.md`（利用者向けレビュー資料）の作成・`90_status.md` / `docs/plan_index.md` 更新が揃った時点で計画 `ready` へ移行可能である。
3. **次回差分再レビュー時の確認範囲**:
   - `workflow-contract.md`「差分に応じた再確認」に従い、次回再レビューは **`RV-001`〜`RV-004` の修正箇所と文書間参照・件数整合のみ**に限定し、今回適合を確認済みの `10` / `20` / `30` やロック階層・`JjTransactionSession`・パッケージ DAG 等の保持部分は再走査を省略してよい。

---

## 5. 差分再確認記録（`PT-04b`）

- **対象作業ID**: `PT-04b`（`PT-02a-fix`・`PT-02b-fix`・`PT-03-fix` 反映後の独立差分再確認）
- **実施日**: `2026-12-17`
- **基準ソース版**: Git `HEAD` `d9b534c6aa0eb0df483c311c190b2af088e18f8e`（未コミット製品コード・テスト変更 0 件を再確認）
- **差分確認対象文書**:
  - `docs/plan_20261217_ring1_kanban_service/42_spec_core_primitives_and_jj.md`
  - `docs/plan_20261217_ring1_kanban_service/42_spec_kanban_service_and_clients.md`
  - `docs/plan_20261217_ring1_kanban_service/40_specification.md`（実測 `14,837` bytes < 15KB 制限内）
  - `docs/plan_20261217_ring1_kanban_service/41_work_packages.md`
- **旧証跡を保持した範囲と保持理由（今回再実行扱いとしない項目）**:
  - `10_claim.md`, `20_app_requirement.md`, `30_requirement.md` は前回 `PT-04` から無変更であり、また `42_spec_core` / `42_spec_kanban` における 8 パッケージ単方向 DAG（`[D-2001]`）、Ring 0 `'svc:*'` 非アンビエント分離基本機構（`[D-2002]`）、純粋 `JjDriver` の Zone 再入検知付き `JjTransactionSession` / `runAtomicOps`（`[D-2004]`〜`[D-2006]`）、`Level 1 -> Level 2` 単方向ロック階層とロック外承認待機（`[D-2013]`）、および `WP-4A` の AOT 先行再ビルド順序は改訂差分の影響を受けないため、初回 `PT-04`（[§2 重点観点別の独立検証結果](#2-重点観点別の独立検証結果)）の適合確認結果をそのまま保持した。

### 5.1 前回所見（`RV-001`〜`RV-006`）の解消・継続・新規一覧

| 所見ID | 初回レベル | `PT-04b` 状態 | 独立再確認結果と根拠（文書アンカー・実コード突合） |
| :--- | :---: | :---: | :--- |
| **`RV-001`** | `Must-fix` | **解消** | `42_spec_core_primitives_and_jj.md` §5.2 (1) `[D-2008]`・§5.4・§7、`42_spec_kanban_service_and_clients.md` §3.2 (3) `[D-2014]`、`40_specification.md` §4 (3)、`41_work_packages.md` `WP-1C` / `WP-3B` にて、コア `VfsAclPolicyBuilder.botHomeTaskReadOnlySubpaths` が `'/workspace/board'` を含む全 10 パスをコア既定 Read-Only 保護として維持し、コア既定の書込例外のみ空リスト（`const <String>[]`）として `KanbanSystemService` マウント時のみ `extraBotHomeWritableExceptionSubpaths: const ['/workspace/board/cards/*/artifacts']` を寄与する仕様に統一されたことを確認。これにより Mode B `--no-kanban` 時でも `/workspace/board/proposals/*.json`（共有スキル昇格提案）および既存 `card.md` への直接書込が `EACCES: READ_ONLY_SUBPATH` で拒否され（`TA-P4-06` 維持）、かつ文字列 `'/workspace/board'` は強化後の `E3-6` 正規表現にも一切抵触しない。 |
| **`RV-002`** | `Must-fix` | **解消** | `42_spec_core_primitives_and_jj.md` §3.2 & §3.4 `[D-2003]` および `41_work_packages.md` `WP-1C` にて、`SessionContextCompiler.grantTaskPhaseServiceCapabilities` と `buildLeadCSpace(promoteServiceCapabilitiesOnCustomCspace: ...)` が定義され、`KernelBootstrap` が `_hasExplicitCustomLeadCspace`（`config.leadCspace != null`）とサービス寄与フィールド一式を保持し、`reloadContext()` で `promoteServiceCapabilitiesOnCustomCspace: !_hasExplicitCustomLeadCspace` を渡す仕様を確認。未初期化 Mode B Bot Home の `bootstrap -> task` 自動遷移時（Turn 2）に `'svc:shared_board'` と `'svc:kanban'` が `buildLeadToolSchemas` 実行前に `pcb.cspace.grant(...)` で冪等付与され、一方で `RetrospectiveRunner`・`PersonaConsultRunner`・`TaskDecompositionService` 等の明示減衰 `config.leadCspace` セッションには昇格汚染が起きないことを確認した。 |
| **`RV-003`** | `Must-fix` | **解消** | ① `42_spec_core_primitives_and_jj.md` §5.1 (3) `[D-2007]`・§6.1 `[D-2010]` にて `ServiceSessionContribution` と 1:1 対応する `KernelBootstrapConfig` 9 フィールド（`extraServiceCapabilities`, `extensionCatalogEntries`, `extraBotHomeReadOnlySubpaths`, `extraBotHomeWritableExceptionSubpaths`, `extraStage3ToolBullets`, `customPostWorkerHint`, `extraGroupChatActionHints`, `runtimeSyscallBuilders`, `customWorkingCopySyncForPcb`）が定義され、`KernelBootstrap.create` で `final bootstrap = KernelBootstrap._(...);` 構築完了直後に `runtimeSyscallBuilders(bootstrap)` を評価・重複名 `StateError` 検査のうえ `bootstrap.syscallGate` へ登録する順序（`LateInitializationError` 構造的ゼロ）を確認。<br/>② `deriveChildSession` の全 4 `DerivedSessionKind` 別マトリクス（`autonomousTaskExecution`・`rehydratedActor` は全 9 フィールド継承、`personaConsult`・`retrospective` は `extraBotHomeReadOnlySubpaths` を除くサービス権限・ビルダ・書込例外をリセット隔離）を確認。<br/>③ `42_spec_kanban_service_and_clients.md` §3.2 (4) `[D-2014]` にて `KanbanSystemService.applyContributionToConfig`（および §3.3 `buildSessionPolicyResolver`）が定義され、`BoardCardSessionBinder.attachCardRuntimeToConfig` および `AcpServer` 非経由の `packages/agent_kanban/test/**` 単体セッション双方で `'card:<id>'`・自動レビュー `'card:<id>:review'`（`sys_board_transition` 含む）が欠落なく動作することを確認した。 |
| **`RV-004`** | `Must-fix` | **解消** | ① `WP-2B` 編集範囲および `[D-2016]` §5.1 / `[D-2018]` §7.1・§7.3 に `packages/agent_workbench/test/bridge_router_and_server_routes_test.dart`（2 箇所置換）が追加され、`WP-2A` との編集ファイル重複が引き続き **0 件** であることを確認。<br/>② `[D-2018]` §7.1・§7.3 および `WP-3C` に `packages/agent_drivers/test/jj_lock_registry_and_workspace_naming_test.dart` が追加されたことを確認。<br/>③ `[D-2018]` §7.1・§7.3 および `WP-3A` に `packages/agent_acp/test/` 適合対象 15 本（`acp_reasoning_effort_and_cli_test.dart` および `bootstrapFactory` の `cfg.copyWith(...)` 統一 7 本を含む；`WP-4A` の `stage3_*` 1 本と合わせ計 16 本）が網羅され、残る `agent_acp/test/` カテゴリ ③ **12 本**（および全パッケージのカテゴリ ③ 計 **120 本**）を実コード再スキャンして削除対象シンボルおよび `KernelBootstrapConfig(` 手動再構築が **0 件** であることを機械確認。また全 175 テスト集計（`18 移設 + 37 分割/適合更新 + 120 無変更 = 175`、新設後計 `189` 本）が `40_specification.md` §2 `[D-2018]` 行・`42_spec_kanban` §7.1・`41_work_packages.md` 間で完全一致していることを確認。<br/>④ `WP-1C`（新経路用 `SyscallCatalog.coreEntries` 43 件並設＋既存 `entries` 49 件過渡維持により未編集 175 テスト全件合格）→ `WP-3B`（`entries` 43 件確定一本化＆テスト更新）の過渡ゲート整合、および `[D-2019]` §8.2 / `WP-4A` の実在フラグ `--no-open-browser` 修正を確認した。 |
| **`RV-005`** | `Suggest` | **解消（採用済）** | `42_spec_kanban_service_and_clients.md` §6.2 `[D-2017]` `E3-6` Check 3 に `RegExp(r'kanban', caseSensitive: false)` が追加されたことを確認。副作用検証として、コア 5 パッケージ全 `lib/**/*.dart`（文字列保護コメント除去後・移設 45 ファイル除外後）に対して `(?i)kanban` を実測走査した結果、ヒット箇所は `WP-3B`/`WP-3C` で撤去・改名される 3 ファイル（`shared_daemon_launcher.dart` の `kanbanMaxSteps`、`process_runner.dart` の `defaultKanbanMaxStepsPerTurn`、`agent_prompts.dart` の旧プロンプト文面）のみであり、**正当コアコードに対する誤検知（False Positive）が 0 件** であることを確認した。 |
| **`RV-006`** | `Suggest` | **解消（採用済）** | `42_spec_kanban_service_and_clients.md` §1.2 (D) `[D-2012]` にて、`board_rpc_common.dart` の `throwKanbanSyscallRpcError` および `kanban_rpc_params.dart` の `optionalModelId`・`optionalReasoningEffort`（`package:agent_acp` 依存ゼロ）が明記されたことを確認。 |

- **継続指摘**: **0 件**（`Critical`: 0 件 / `Must-fix`: 0 件 / `Suggest`: 0 件）
- **新規指摘**: **0 件**

### 5.2 最終準備完了判定と次工程（`fm-dev-implement`）の作業別開始根拠

- **計画文書一式（`10`〜`42`）の準備完了判定**: **`ready`**
- **計画工程（Lv.2 `plan` leader）の返却前完了手続き**:
  - `document-roles.md` の規定に従い、Lv.2 `plan` leader にて `docs/plan_20261217_ring1_kanban_service/env_manifest.md`（環境宣言）および `docs/plan_20261217_ring1_kanban_service/60_review_packet.md`（利用者向けレビュー資料）を作成し、`90_status.md` と `docs/plan_index.md` を同期した時点で、利用者へ `ready` を返却できる。
- **次工程（`fm-dev-implement` 実装作業）の開始根拠対応表**:

| 次に始める実装作業 | 開始可否・前提条件 | 確定済みの開始根拠（代表シナリオ・境界・技術前提・確認方法・共有 IF） |
| :--- | :--- | :--- |
| **Wave 1.1: `WP-1A` ∥ `WP-1B`** | **実装開始と同時に並列着手可**（前提未了なし・編集ファイル重複 0 件） | `[D-2001]` §1.2 汎用引数 API、`[D-2002]` Ring 0 `'svc:*'` 非アンビエント Capability 照合、`[D-2004]`〜`[D-2006]` 純粋 `JjDriver` 汎用ワークスペース＆`runAtomicOps`（`op restore` ロールバック＋Zone 再入検知）の型シグネチャ・単体確認コマンドがすべて確定済み。 |
| **Wave 1.2: `WP-1C`** | Gate G1（`WP-1A`・`WP-1B` 合流 `dart analyze` 0 件）通過後に開始 | `[D-2003]` 過渡 `coreEntries` 43 件＆`reloadContext` 昇格、`[D-2007]` `KernelBootstrapConfig` 9 フィールド・`runtimeSyscallBuilders` 初期化順序・`deriveChildSession` 4 分岐規則、`[D-2008]` VFS `/workspace/board` Read-Only 維持＋寄与引数、`[D-2010]` `SystemService` 契約が確定し、既存 175 テスト無変更通過と両立確認済み。 |
| **Wave 2: `WP-2A` ∥ `WP-2B`** | `WP-2A` は `WP-1C` 完了後、`WP-2B` は `WP-1A` 完了後に並列着手可（編集ファイル重複 0 件） | `[D-2012]`〜`[D-2014]` `packages/agent_kanban` 全 55 モジュール＋`applyContributionToConfig`＋`core_deps.dart` 過渡 `hide` 隔離＋全 28 テスト、および `[D-2016]` `agent_workbench` `lib/` 6 本＋`test/` 1 本の Pure-Wire 定数分離が確定済み。 |
| **Wave 3: `WP-3A` → `WP-3B` → `WP-3C`（直列）** | Gate G2（全 8 パッケージ `dart analyze` 0 件）通過後に順次実行 | `[D-2010]`/`[D-2011]`/`[D-2015]` `AcpServer` マウント＆`--no-kanban` Fail-Closed 応答、`agent_acp/test/` 15 本適合（`cfg.copyWith` 統一含む）、トップダウン旧カンバンパージ、およびコア 5 パッケージ単体 `dart test` 独立完走＋`ao-dev-kanban` 無変更合格手順が確定済み。 |
| **Wave 4: `WP-4A` → `WP-4B`（直列）** | `WP-3C` 完了後に順次実行 | `[D-2017]` `E3-1`〜`E3-6`、`[D-2019]` `mise.toml` 8 パッケージ化と **`mise run build` 先行再ビルド → クリーン `PATH` AOT 3 `.exe`（`--no-open-browser` / `--no-kanban` / NDJSON 純粋性）→ `mise run check`（全 189 テスト）**、`[D-2020]` 現行 4 文書 As-Built 同期手順が確定済み。 |
