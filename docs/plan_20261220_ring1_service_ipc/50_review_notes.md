# 50. 独立計画レビュー所見（50_review_notes.md — `r1` 初回レビュー ＋ `r2` 差分再レビュー確定）

- **対象プラン**: `docs/plan_20261220_ring1_service_ipc/`
- **レビュー区分 / 指摘対応モード**: `tier: Full` / 通常モード（`Critical` / `Must-fix` が進行阻害対象、合意済み要件への不一致に当たらない改善提案は `Suggest` として記録）
- **作業 ID / 担当ロール**: `PT-04`（初回 `r1`）・`PT-04b`（差分再確認 `r2`） / Lv.3 `fm-dev-reviewer`（独立計画レビュアー）
- **レビュー実施日**: `2026-12-20`
- **最終判定結果（Overall Readiness — `PT-04b` / `r2`）**: **`ready`（未解消 `Critical: 0 件` / 未解消 `Must-fix: 0 件` / 未解消 `Suggest: 0 件` — 初回所見 `RV-001`〜`RV-006` 全 6 件の解消・採用反映および新規問題 `0 件` を確認済み。詳細は §5 参照）**
  - _履歴（`PT-04` / `r1` 初回判定）_: `not_ready`（`Critical: 0 件` / `Must-fix: 4 件`［`RV-001`〜`RV-004`］ / `Suggest: 2 件`［`RV-005`〜`RV-006`］）
- **基準ソース版（実機照合済み）**:
  - Git `HEAD`: `53b2e3aea3049b26c69a3b444b6eb6a095aa86aa`（`git status --porcelain packages/` = `0 件`、`.planworks/` 残留ファイル `0 件`）
  - ソース／テスト件数: `packages/*/lib/**/*.dart` = `337` ファイル、`packages/*/test/**/*_test.dart` = `195` ファイル（`env_manifest.md` §2・§3 と完全一致）
  - `build/*.exe` 3 本のバイト数・SHA-256: `agent_os_daemon.exe`（`13,457,408` bytes / `0997E4B7FA3ADB394CEAB35DC127BB0EE4E2DCC6771FF7B8912554EE9E1C34DD`）、`acp_cli_client.exe`（`8,210,944` bytes / `94252CB1167C9AF7D54A3E4383CFEB1DA6D38824358B35501B16078B0370A018`）、`acp_kanban_app.exe`（`8,108,032` bytes / `75EB11DA9222DDBBCB598039A2BA713F91DD8DE0347BD5CA9FB0FC11AD1E83ED`）すべて `env_manifest.md` §2 の記載値および実体と 100% 一致
- **レビュー対象文書（計画初版 `r1`、全件実ファイル＆SHA-256 照合済み）**:
  - 原案・スコープ合意資料: `docs/plan_20261220_ring1_service_architect/{01_kanban_service_review.md, 02_ring1_service_architect.md, 03_ring1_inprocess_design_and_operations.md, 04_ring1_development_steps.md}`、`docs/service_architect.md`
  - 計画正本 8 文書＋補助 3 文書:
    - [10_claim.md](./10_claim.md)（`15,053` bytes / SHA-256 `6B79C982CD79FDA13F82257719CAA1DF7BB9DA7B2AF2D4960989E1868A197A4F`）
    - [20_app_requirement.md](./20_app_requirement.md)（`17,516` bytes / SHA-256 `CDE5CAD607CDF71294B6E7B4E6B7BDD063DEC22A953F4076F524BDF60776CDAA`）
    - [30_requirement.md](./30_requirement.md)（`37,384` bytes / SHA-256 `4A5A4738D61B4BEB4B928E49D74207D040C704EDA07E31B8B464CDBB7810D767`）
    - [40_specification.md](./40_specification.md)（`15,340` bytes = `14.98 KiB` ≤ `15 KiB` 制限遵守 / SHA-256 `71F22CF35BDD3D61DC08C4789D00C30AA4158BE1AEB79CCB640754F90229B0E1`）
    - [42_spec_ring0_service_ipc_and_gate.md](./42_spec_ring0_service_ipc_and_gate.md)（`31,105` bytes / SHA-256 `E72ECDB5DFF7944EE0E64A716C59F82602105878A0989F0E1A924DBBEA958F59`）
    - [42_spec_manifest_registry_and_runtime.md](./42_spec_manifest_registry_and_runtime.md)（`28,281` bytes / SHA-256 `F273E9C4D58D5B308AB2EDD225389451567001B5D2F823DBA8021C031922468E`）
    - [42_spec_kanban_migration_acp_and_verification.md](./42_spec_kanban_migration_acp_and_verification.md)（`24,075` bytes / SHA-256 `2D1EEFF2E77824D90C1A9CB87B4AA89099AACAEF35BFAC0E789FFB793B43DD86`）
    - [41_work_packages.md](./41_work_packages.md)（`67,007` bytes / SHA-256 `2C8DCF7E8D89E49C15DD75147685BB6B6E2D0C1EA79A8AC44D577B1F3D86ACEA`）
    - [60_review_packet.md](./60_review_packet.md)（`11,369` bytes / SHA-256 `2386349E209924C27586C90F268DC96025666C8C336121B9B932DE16629A8D0D`）、[env_manifest.md](./env_manifest.md)、[90_status.md](./90_status.md)

---

## 1. 総合判定サマリ

計画初版 `r1` は、利用者合意スコープ（1-exe / 8 パッケージ DAG 維持、Step 1 と Step 2〜4 の厳密分離、案 A による `kanban_*` 正規 6 `direct`＋`board_reorder` `discoverable`＋全 7 旧名 `legacyAliases` 移行完結、根拠なき数値目標の不新設）、`REQ-01`〜`REQ-10`・`D-2201`〜`D-2221`・`WP-1`〜`WP-4B` の一意対応、Ring 0 の 5 セキュリティ不変条件、および `WP-3A` ∥ `WP-3B` 並列ファイル排他・`WP-4A` 先行 `mise run build` 順序の設計において非常に高い完成度を備えています。要件自体や利用者合意事項（分類 A/B）に未決・矛盾はなく、**`Critical` 指摘は `0 件`** です。

一方で、現行実装コード（`packages/agent_kernel`, `packages/agent_runtime`, `packages/agent_kanban`, `packages/agent_acp`, `{misc,.agent_os}/skills`）および既存 195 テストファイルと行単位で突合した結果、そのまま `implement` 工程へ進むと **`WP-2` / `WP-3A` / `WP-3C` のコンパイル・テストゲート失敗や実行時不具合・隔離境界漏れを引き起こす具体的乖離が `4 件`（`Must-fix`: `RV-001`〜`RV-004`）**、および実装手戻りを防ぐ任意改善提案が **`2 件`（`Suggest`: `RV-005`〜`RV-006`）** 検出されました。

したがって、現時点のゲート判定は **`not_ready`** とします。いずれもアーキテクチャ骨格や `10` / `20` / `30` の要件変更を伴わず、設計仕様（`40`, `42_spec_*`）および WP 定義（`41_work_packages.md`、連動する `env_manifest.md` ハッシュ）の局所改訂（`r1 -> r2`）のみで解消可能です。

| 指摘 ID | レベル | 対象文書 | 要約 | 影響 WP / REQ | `r2` 状態（`PT-04b`） |
| :---: | :---: | :--- | :--- | :--- | :---: |
| **`RV-001`** | **`Must-fix`** | `42_spec_ring0_service_ipc_and_gate.md`, `42_spec_kanban_migration_acp_and_verification.md`, `41_work_packages.md` | `[D-2202]` が指定する `SyscallExposurePolicy(allowedInRetrospective: false)` は現行クラスに存在せず `dart analyze` エラーとなるほか、コア 3 種を `minStage: 1` 既定のまま追加すると `WP-2` 編集範囲外の `step1_2_integration_test.dart`（Stage 1 固定 14 ツール検証）および `defaultSyscallRequiredRights` 件数検証が破綻する | `WP-2` / `REQ-01`, `REQ-02` | **解消済み** |
| **`RV-002`** | **`Must-fix`** | `42_spec_kanban_migration_acp_and_verification.md` | `AcpEventMapper` の `recordBeforeSyscall` / `recordAfterSyscall` が `_activeToolArgs` を外側 `sys_service_call` 封筒で上書きするため、`direct` / `legacyAliases` 呼び出し完了時に `inspectServiceTarget(toolName, _activeToolArgs)` が外側封筒を `innerArgs` と誤認して `REQ-03.5` の 3 経路同一結果表示が崩れる（併せて `HOOK_TARGET_MUTATION_FORBIDDEN` の監査決定分類も要同期） | `WP-3C` / `REQ-01.4`, `REQ-03.5` | **解消済み** |
| **`RV-003`** | **`Must-fix`** | `42_spec_manifest_registry_and_runtime.md`, `42_spec_kanban_migration_acp_and_verification.md`, `41_work_packages.md` | スタンドアロン構成（`KanbanSystemService.applyContributionToConfig`：既存 8 テストファイル 21 箇所＋`BoardCardSessionBinder`）での `ServiceRegistry` 束縛・共存サービス非上書き契約が未規定であるほか、直接 `syscallGate.invoke` や旧ダミー権限（`CapRight.llmInfer` / `vcsTx`）を検証している既存 `agent_kanban/test/` 7 ファイルの移行方針が `[D-2218]` §5.2 から漏れており `WP-3A` テストゲートが失敗する | `WP-3A` / `REQ-04.1`, `REQ-05.1`, `REQ-05.3` | **解消済み** |
| **`RV-004`** | **`Must-fix`** | `42_spec_manifest_registry_and_runtime.md`, `41_work_packages.md` | `[D-2212]` §7.1 が `deriveChildSession` で全 `DerivedSessionKind` 無条件に `serviceRegistry` / `appliedServiceIds` を保持する記述になっており、`inheritsServiceContributions == false` の Stage 1 隔離セッション（`personaConsult` / `retrospective`、`[D-2007]`）へ `serviceRegistry` が漏洩する（併せて `ContextInspectionService.inspect` / `inspectBootstrap` の `ServiceRegistry` 経由化を明記要） | `WP-2` / `REQ-04.1`, `REQ-07.2` | **解消済み** |
| **`RV-005`** | `Suggest` | `42_spec_kanban_migration_acp_and_verification.md` | `[D-2216]` §3.2 のスキル更新一覧で、`templates_plan.md` 内の `sys_board_list` / `sys_board_update`（L173, L205）が列挙から省かれ、逆に実ファイル中に出現 0 件の `templates_receipt_90.md` に `sys_board_transition` 置換が記載されている | `WP-3B` / `REQ-06.2` | **採用・解消済み** |
| **`RV-006`** | `Suggest` | `42_spec_manifest_registry_and_runtime.md`, `40_specification.md` | `KernelBootstrap.create` では `SyscallGate` が `bootstrap = KernelBootstrap._(...)` の約 250 行前で生成されるため、`ServiceCommandBindingContext(bootstrap: ...)` の遅延束縛と `KernelBootstrap` フィールドへの `_serviceRegistry` / `toolCallNormalizer` 保持（`reloadContext`・`IsolateWorkerHost`・`inspectBootstrap` 用）を設計書に一言明記しておくと `WP-2` 実装の迷いを防げる | `WP-2` / `REQ-03.3`, `REQ-04.3` | **採用・解消済み** |

---

## 2. 重点 4 観点の独立検証結果

### 2.1 観点 1：要求・合意範囲との整合と未決（分類 A/B）の有無
- **確認結果**: **適合（問題なし / 未決事項 0 件）**
  - `10_claim.md`・`20_app_requirement.md`・`30_requirement.md`・`60_review_packet.md` を原案 4 文書（特に `04_ring1_development_steps.md` §2 Step 1）および `docs/service_architect.md` と照合した結果、① 単一バイナリ（現行 3 `.exe`）および 8 パッケージ DAG 維持、② Step 1（Plane 1 Service Call 基盤＋`kanban` 全面移行＋軽量テストモック 2 種実証）と Step 2〜4（`SharedBoard` パッケージ分離、`SystemEventBus`、`SystemServiceHost` 狭小ファサード分割、CLI `--profile` 等、`Observer` / `Growth`）の責務境界、③ 案 A による `kanban_*` 6 `direct`＋`board_reorder` `discoverable`＋全 7 旧名 `legacyAliases`＋プロンプト／スキル正規名同期、④ 合意なき新規性能数値目標の不新設がすべて矛盾なく反映されていることを確認しました。
  - 実コード全文検索により、`sys_board_reorder` が `KanbanPrompts`・`AgentPrompts`・`{misc,.agent_os}/skills/**`・Web Workbench の LLM 実行経路から一度も直接参照されていないことも裏付け済みであり、`board_reorder` を `discoverable` に置く判断に実運用上の齟齬はありません。

### 2.2 観点 2：`REQ-01`〜`REQ-10`・設計 ID（`D-2201`〜`D-2221`）・WP（`WP-1`〜`WP-4B`）の一意性と完全整合
- **確認結果**: **ID 一意性・トレーサビリティ適合（実コード API との細部乖離は `RV-001`, `RV-005` 参照）**
  - `REQ-01`〜`REQ-10`（全 10 件、すべて `今回実装`）、`D-2201`〜`D-2221`（全 21 件、重複・欠番なし）、`WP-1`・`WP-2`・`WP-3A`・`WP-3B`・`WP-3C`・`WP-4A`・`WP-4B`（全 7 WP）が `30`・`40`・`41`・`42_*`・`90_status.md` 間で 1 対 1 に整合しています。
  - `40_specification.md` のファイルサイズは実測 `15,340` bytes（`14.98 KiB` ≤ `15 KiB` = `15,360` bytes）であり、上限内に収まっています（`r2` 改訂時も `15,360` bytes 以下を維持してください）。

### 2.3 観点 3：代表シナリオ・反例・異常系・状態失効後の振る舞い
- **確認結果**: **Ring 0 の 5 不変条件は堅牢。`AcpEventMapper` 引数上書き（`RV-002`）および `deriveChildSession` 隔離境界（`RV-004`）のみ要修正**
  - **Ring 0 の 5 不変条件（`[D-2201]`〜`[D-2206]`）**:
    1. Stage 1 での封筒厳格検証・宛先ロックと Stage 2 `'svc:$lockedService'` 自動強制（アンビエント `/workspace` や `'svc:other'` での通過不可、不可視コマンドの候補名非漏洩 `ENOENT: SERVICE_COMMAND_NOT_AVAILABLE`）に抜け道はありません。
    2. Stage 3 `HookModifyArgs` の Hook Target Lock（`service` / `command` 書き換え時の `EPERM: HOOK_TARGET_MUTATION_FORBIDDEN`）と、内側 `args` 書き換え時の Quota 二重加算なし再検証（`validateArgs` → `normalizeArgs` → `checkPreconditions`）は現行 `SyscallGate.invoke` / `SyscallPolicyPipeline` の構造と整合しています。
    3. Stage 4 `allow_always` 署名の `'svc:$lockedService:$lockedCommand[:$rawSig]'` 強制プレフィックス化により、同名コマンドを持つ別サービス間・同一サービス別コマンド間の承認流用は確実に遮断されます。
    4. `sys_request_approval`（`ApprovalTicketSyscallHandler.execute`）の先頭で `targetNormalizer` を適用して `(pid, 'sys_service_call', canonicalOuterArgs)` に正規化・束縛し、`SyscallGate` の `precheckTarget` でも解決済み `ResolvedServiceCommand` の `approvalSignature` / `approvalPreviewBuilder` を用いる契約により、3 経路すべてでワンタイム `ApprovalGrant` が 1:1 消費されます。
    5. `SyscallRequest.invokedViaAlias` をホスト側 Dart 不変フィールド（JSON 引数外）として運搬し、Stage 8 `SyscallAuditRecord` に `serviceId` / `serviceCommand` / `invokedViaAlias` を全終了経路で記録する設計も偽造耐性・互換性の双方で妥当です。
  - **連携・状態失効面での検出事項**:
    - `ProcessRunner` → `AcpSyscallObserverHook` → `AcpEventMapper` の実イベント順序を追跡したところ、Stage 3/6 フックが `_activeToolArgs` を外側封筒で上書きするため、`direct` / `legacyAliases` 完了時の結果整形が破綻する問題（**`RV-002`**）を検出しました。
    - `KernelBootstrapConfig.deriveChildSession` で `personaConsult` / `retrospective` の隔離フラグ `inheritsServiceContributions` を考慮せず `serviceRegistry` を引き継ぐ記述（**`RV-004`**）を検出しました。

### 2.4 観点 4：WP 分解のコンパイル安全性・排他所有権・確認可能性
- **確認結果**: **並列排他性・先行ビルド順序・`env_manifest.md` は完全一致。`WP-2` と `WP-3A` の過渡テスト境界のみ要補強（`RV-001`, `RV-003`）**
  - 並列実行される `WP-3A`（`packages/agent_kanban/**`）と `WP-3B`（`{misc,.agent_os}/skills/**` 6 ペア＋`packages/agent_drivers/test/ao_dev_kanban_skill_audit_test.dart`）の編集ファイル集合の交差は厳密に空集合（$\emptyset$）であり、`pubspec.*` / `build/*` 競合も発生しません。
  - `WP-2` → `WP-3A` → `WP-3C` の過渡インターフェース `ManifestSystemService` により、未切替パッケージを含む全 8 パッケージ `dart analyze` の型整合戦略は成立しています（ただし **`RV-001`** の未定義引数 `allowedInRetrospective` の解消が必須）。
  - 一方、各 WP 完了時の `dart test` ゲートを実行コードと照合した結果、`WP-2` で `step1_2_integration_test.dart` が失敗する問題（**`RV-001`**）、および `WP-3A` でスタンドアロン `applyContributionToConfig` 経由の 8 テストファイルと直接 `syscallGate.invoke` / 旧権限検証を持つ 7 テストファイルが失敗する問題（**`RV-003`**）が確認されたため、計画段階で明示しておく必要があります。
  - `WP-4A` における **`mise run build` → `stage3_architecture_and_purity_test.dart` → `mise run check` → クリーン `PATH` 観測** の順序強制、および `env_manifest.md` の全ハッシュ・件数は実体と 100% 一致しています。

---

## 3. 指摘詳細（`RV-001`〜`RV-006`）

### `RV-001` [`Must-fix`] `[D-2202]` `SyscallExposurePolicy.allowedInRetrospective` 未存在によるコンパイルエラーと、コア 3 種追加に伴う Stage 1 既存統合テスト（`step1_2_integration_test.dart` 等）および `defaultSyscallRequiredRights` の未整合

- **対象文書・箇所**:
  - `docs/plan_20261220_ring1_service_ipc/42_spec_ring0_service_ipc_and_gate.md`:"`allowedInBootstrapPhase: false`, `allowedInRetrospective: false`, `opensPassGateOnMutation: false`"
  - `docs/plan_20261220_ring1_service_ipc/42_spec_kanban_migration_acp_and_verification.md`:"### 5.2 既存テストスイートの期待値更新マップ"
  - `docs/plan_20261220_ring1_service_ipc/41_work_packages.md`:"`dart test packages/agent_runtime/test packages/agent_acp/test/acp_rpc_router_and_syscall_catalog_test.dart` が新規 2 テストを含め全件合格すること"
- **根拠（Evidence class: `E3` — 実コード・既存テスト照合）**:
  1. **未存在コンストラクタ引数**: `packages/agent_runtime/lib/src/syscalls/syscall_catalog.dart`:"class SyscallExposurePolicy {" の実定義には `allowedInBootstrapPhase` は存在するものの **`allowedInRetrospective` フィールドが存在しません**（`SessionRunPhase.retrospective` および `memoryConsolidate` は `packages/agent_runtime/lib/src/syscalls/syscall_catalog.dart`:"static List<SyscallToolSchema> buildSchemasForPhase(" の先頭分岐で専用ツールのみを返す実装になっています）。このため、`[D-2202]` 表どおり `SyscallExposurePolicy(..., allowedInRetrospective: false)` を記述すると即座に `dart analyze` の `undefined_named_parameter` エラーとなります。
  2. **`WP-2` 完了テストゲートの既存 Stage 1 テスト破綻と編集許可範囲漏れ**: `[D-2202]` ではコア 3 種（`sys_service_list`, `sys_service_describe`, `sys_service_call`）に `minStage` 指定がなく既定の `minStage: 1`（`exposeSchemaToLlm: true`）となります。しかし `WP-2` 完了条件である `dart test packages/agent_runtime/test` には以下の既存テストが含まれています：
     - `packages/agent_runtime/test/step1_2_integration_test.dart`:"KernelBootstrap registers all 13 Step 1-1/1-2 tool schemas sorted by name" — Stage 1 既定の `KernelBootstrapConfig(workspaceHostRoot: repoDir.path)` を生成し、Segment 0 の `pinned.tools` が固定 14 種（`sys_edit_block`〜`sys_write_file`）と完全一致することを検証しています。`minStage: 1` で 3 種が公開されると 17 種となって失敗しますが、`step1_2_integration_test.dart` は `41_work_packages.md` `WP-2` の編集許可範囲にも `[D-2218]` §5.2 にも含まれていません。
     - `packages/agent_runtime/test/syscall_catalog_and_access_guard_test.dart`:"defaultSyscallRequiredRights covers all 43 Stage 1-4 syscalls with exact CapRight" および `"Stage 1 schemas match legacy buildStage1ToolSchemas (14 tools)"` — コア非 MCP 3 種追加により `SyscallAccessGuard.defaultSyscallRequiredRights`（`packages/agent_runtime/lib/src/syscalls/syscall_access_guard.dart`:"static const Map<String, CapRight> defaultSyscallRequiredRights"）は `43 → 46` 件に増加し、`minStage: 1` なら Stage 1 ツール数期待値（`14 → 17`）および `consultExcludedNames` 検証も連動して変化します。
     - さらに `packages/agent_runtime/lib/src/bootstrap/session_context_compiler.dart`:"if (extensionCatalogEntries.isEmpty &&" の Stage 1 高速経路は `allSchemas` を未ソートのまま返すため、`[REQ-02.4]`（Segment 0 ツールスキーマ一覧の辞書順ソート）を `buildLeadToolSchemas` 単体呼び出しでも保証するには `serviceRegistry` 考慮および名前昇順ソートが必要です。
- **次工程への影響**:
  - `WP-2` 実装時にコンパイルエラーまたは編集許可範囲外の `step1_2_integration_test.dart` テスト失敗で確実にブロックし、スコープ外ファイル編集や無断仕様判断を誘発します。
- **対応方針案**:
  1. `[D-2202]` §3.1 において、`SyscallExposurePolicy` の扱いを明確化する（`buildSchemasForPhase` が既に `retrospective` / `memoryConsolidate` を専用スキーマへ限定しているため不要な `allowedInRetrospective` 指定を削除するか、または `SyscallExposurePolicy` に `this.allowedInRetrospective = false` を正式追加するかを明記）。
  2. コア 3 種（`sys_service_list`, `sys_service_describe`, `sys_service_call`）の Segment 0 スキーマ公開条件（`minStage: 1` で全 Stage 公開とし `step1_2_integration_test.dart`・`syscall_catalog_and_access_guard_test.dart` の Stage 1 期待値 `14 → 17` と `defaultSyscallRequiredRights` `43 → 46` を更新するのか、あるいは `SyscallCatalog.coreEntries` 48 種常時登録を維持したまま `minStage` / マウント有無条件を設定するのか）を `[D-2202]`・`[D-2209]` に明記し、`minStage: 1` とする場合は `packages/agent_runtime/test/step1_2_integration_test.dart` を `41_work_packages.md` `WP-2` の編集許可範囲および `[D-2218]` §5.2 に追加する。併せて `SessionContextCompiler.buildLeadToolSchemas` が全経路でツール名辞書順ソート済みリストを返すことを `[D-2209]` §4.2 に明記する。
- **解消確認基準**:
  - `[D-2202]` の `SyscallExposurePolicy` 指定が実クラス定義（または明示された追加フィールド）と一致し、`WP-2` 編集許可範囲内の変更のみで `dart analyze` と `dart test packages/agent_runtime/test` 全件が矛盾なく通過する仕様になっていること。

---

### `RV-002` [`Must-fix`] `[D-2215]` `AcpEventMapper` における Stage 3/6 フック引数上書き（`_activeToolArgs` の外側封筒置換）による `direct` / `legacyAliases` 完了通知の結果コンテンツ崩れと Hook Target Lock 監査分類の同期漏れ

- **対象文書・箇所**:
  - `docs/plan_20261220_ring1_service_ipc/42_spec_kanban_migration_acp_and_verification.md`:"`AcpEventMapper` に `ToolCallNormalizer? toolCallNormalizer` を配線し、`direct`（`kanban_board_get`）・`legacyAliases`（`sys_board_get`）・`sys_service_call`（`{service: 'kanban', command: 'board_get', args: ...}`）の **3 経路すべて** で `toolCallNormalizer.inspectServiceTarget(toolName, args)` を評価する"
  - `docs/plan_20261220_ring1_service_ipc/42_spec_manifest_registry_and_runtime.md`:"Runner->>ACP: AgentToolCallCompletedEvent(callId: \"c1\", toolName: \"kanban_board_get\", result)"
- **根拠（Evidence class: `E3` — 実コード実行経路トレース）**:
  1. `packages/agent_acp/lib/src/acp_event_mapper.dart` の実イベント順序を追跡すると以下の状態不整合が発生します：
     - 開始時（`packages/agent_acp/lib/src/acp_event_mapper.dart`:"case AgentToolCallStartedEvent("）：`toolName` は `'kanban_board_get'`（または `'sys_board_get'`）、`_activeToolArgs` は内側引数 `{'cardId': 'k1'}` です。
     - Gate 実行中（`packages/agent_acp/lib/src/acp_event_mapper.dart`:"void recordBeforeSyscall(SyscallHookContext context)" および `"void recordAfterSyscall("`）：`ToolCallNormalizer.normalize` 後の `SyscallGate` Stage 3 / Stage 6 で `AcpSyscallObserverHook` が発火し、`_activeToolArgs = context.args;` によって **`_activeToolArgs` が外側 `sys_service_call` 封筒 `{'service': 'kanban', 'command': 'board_get', 'args': {'cardId': 'k1'}}` に上書き** されます。
     - 完了時（`packages/agent_acp/lib/src/acp_event_mapper.dart`:"case AgentToolCallCompletedEvent("）：`ProcessRunner` から渡される `event.toolName` は元の `'kanban_board_get'`（フラット名）のまま、`_buildToolResultContent(toolName: 'kanban_board_get', args: _activeToolArgs, ...)` が呼ばれます。このとき `toolCallNormalizer.inspectServiceTarget('kanban_board_get', _activeToolArgs)` を呼ぶと、第 1 引数が `'sys_service_call'` ではなくフラット名であるため、上書きされた外側封筒 `{'service': 'kanban', ...}` 全体がそのまま `innerArgs` として扱われ、`buildDisplayResultContent` が実引数を参照できなくなります（`[REQ-03.5]` 違反）。
  2. あわせて `packages/agent_acp/lib/src/acp_event_mapper.dart`:"String _resolveAuditDecision({" では、Stage 3 フックリスト（FIFO）で `AcpSyscallObserverHook.beforeSyscall` が先に走った後に後続フックが `HookBlock`（`HOOK_BLOCKED`）または `[D-2204]` の Hook Target Lock（`EPERM: HOOK_TARGET_MUTATION_FORBIDDEN`, `AuditDecision.hookBlocked`）で遮断した場合、`_beforeHookReached == true` かつ `errorCode == 'EPERM'` となるため、`_afterSyscallResult?.error?.reason` を参照しないと ACP `_meta.jj.decision` が `'HOOK_BLOCKED'` ではなく `'DENIED_BY_POLICY'` に誤分類されます。
- **次工程への影響**:
  - `WP-3C` で `direct`・`legacyAliases`・`sys_service_call` の 3 経路 `tool_call_update` 一致検証および Hook Target Lock 時の ACP 通知検証を行う際、完了通知コンテンツと `decision` が不一致となり `[REQ-03.5]` / `[REQ-01.4]` を満たせません。
- **対応方針案**:
  - `[D-2215]` §2.2 に以下 2 点を明記する：
    1. `AcpEventMapper.recordBeforeSyscall` / `recordAfterSyscall` では、`context.serviceId != null` の場合に正規化済み内側引数 `context.serviceInnerArgs` も保持（または元の `toolName != kSysServiceCallName` のときは `_activeToolArgs = context.serviceInnerArgs ?? context.args` を採用）し、完了時の `_buildToolResultContent` が 3 経路すべてで確実に正規化済み `innerArgs` を受け取るようにする。
    2. `_resolveAuditDecision` で `_afterSyscallResult?.error?.reason` が `'HOOK_BLOCKED'` または `'HOOK_TARGET_MUTATION_FORBIDDEN'` の場合は `'HOOK_BLOCKED'` を返すように同期する。
- **解消確認基準**:
  - `[D-2215]` §2.2 に `AcpSyscallObserverHook`（Stage 3/6 `context.args` vs `context.serviceInnerArgs`）と `AgentToolCallCompletedEvent.toolName` の整合規則および `HOOK_TARGET_MUTATION_FORBIDDEN` の `decision` 解決規則が明記されていること。

---

### `RV-003` [`Must-fix`] `WP-3A` におけるスタンドアロン `KanbanSystemService.applyContributionToConfig` の `ServiceRegistry` 束縛・共存非上書き契約の欠落と、未列挙の既存 `agent_kanban/test/` 7 ファイルの移行方針不足

- **対象文書・箇所**:
  - `docs/plan_20261220_ring1_service_ipc/42_spec_manifest_registry_and_runtime.md`:"`AcpBootstrapWiring.customizeBootstrapConfig` およびスタンドアロン補助ヘルパ（`KanbanSystemService.applyContributionToConfig`, `BoardCardSessionBinder.attachCardRuntimeToConfig`）から従来のマーカー有無ヒューリスティック"
  - `docs/plan_20261220_ring1_service_ipc/42_spec_kanban_migration_acp_and_verification.md`:"1. **撤去する暫定実装**:" および "### 5.2 既存テストスイートの期待値更新マップ"
  - `docs/plan_20261220_ring1_service_ipc/41_work_packages.md`:"- `dart test packages/agent_kanban/test` が全件合格すること（`E1`）。"
- **根拠（Evidence class: `E3` — 実コード・既存テスト横断照合）**:
  1. **スタンドアロン構成と `AcpServer` マウント構成の双方で呼ばれる `applyContributionToConfig` の契約未定義**:
     - `packages/agent_kanban/lib/src/kanban_system_service.dart`:"static KernelBootstrapConfig applyContributionToConfig(" は、① `AcpServer` を起動しないスタンドアロン単体／結合テスト（`packages/agent_kanban/test/` 内 8 ファイル計 21 箇所：`two_tier_quota_and_uncached_tokens_test.dart`, `segregation_of_duties_test.dart`, `persona_syscalls_and_event_bus_test.dart`, `kanban_system_service_lifecycle_test.dart`, `kanban_reasoning_effort_test.dart`, `board_card_dependencies_test.dart`, `board_step_limit_resume_and_auto_review_test.dart`, `board_persistence_and_restore_test.dart`）で `boardCoordinatorProvider` / `stackedTaskManagerProvider` を直接渡して呼ばれると同時に、② 本番カード実行時の `packages/agent_kanban/lib/src/runner/board_card_session_binder.dart`:"final contributedBase = KanbanSystemService.applyContributionToConfig(" からも呼ばれます。
     - `WP-3A` で `buildCatalogEntries()` と `_buildRuntimeSyscalls()` を撤去した際、スタンドアロン呼び出し（`base.serviceRegistry == null`）では当該 `boardCoordinatorProvider` / `stackedTaskManagerProvider` を束縛したスタンドアロン `KanbanSystemService` を持つ `ServiceRegistry` を生成して `base` に設定しなければ、`ToolCallNormalizer` も `ServiceCommandResolver` も機能せず全 8 テストが失敗します。逆に、`AcpServer` 稼働中（`base.serviceRegistry != null`、たとえば `WP-3C` の 3 サービス同時マウント時）に `BoardCardSessionBinder` が `base.serviceRegistry` を単一 `kanban` レジストリで上書きしてしまうと、他サービス（`MockNotesService` 等）がカードセッションから消失します。
  2. **`[D-2218]` §5.2 に未列挙の既存 `packages/agent_kanban/test/` 7 ファイルの破壊箇所**:
     - **直接 `bootstrap.syscallGate.invoke` に旧フラット名を渡している既存テスト（4 ファイル）**: `[REQ-01.1]` / `[D-2202]` により `SyscallGate` には `sys_service_call` のみが登録され、旧名／昇格名の脱糖は `LeadAgent` / `WorkerIpcRouter` 側の `ToolCallNormalizer` で行われます。そのため `SyscallGate.invoke` を直接呼んでいる以下の既存テストは、`WP-3A` で `EINVAL: UNKNOWN_SYSCALL` となって失敗します：
       - `packages/agent_kanban/test/segregation_of_duties_test.dart`:"name: 'sys_task_stack',"
       - `packages/agent_kanban/test/kanban_reasoning_effort_test.dart`:"final bad = await bootstrap.syscallGate.invoke("（`name: sysDispatchCardName` 2 箇所）
       - `packages/agent_kanban/test/persona_syscalls_and_event_bus_test.dart`:"final badAssignee = await rootSession.bootstrap.syscallGate.invoke("（`name: sysDispatchCardName` 3 箇所）
       - `packages/agent_kanban/test/stacked_task_manager_actions_test.dart`:"name: 'sys_task_stack',"（ローカル `SyscallGate` への `StackedTaskManager.buildSyscallDefinition` 登録および `SyscallCatalogEntry(name: 'sys_task_stack', ...)` フィルタ検証）
     - **撤去対象の仮権限（`CapRight.llmInfer` / `CapRight.vcsTx`）や旧 `buildPersonaBoardToolSchemas` を直接検証している既存テスト（3 ファイル）**: `[D-2214]` §1.3 で元定義側の `CapRight.vcsTx` / `CapRight.llmInfer` 仮設定を撤去すると、以下の既存テストがそのままでは失敗または旧契約のまま残存します：
       - `packages/agent_kanban/test/kanban_ledger_and_chat_bridge_test.dart`:"expect(byName[sysBoardListName]!.requiredRight, CapRight.llmInfer);"（および `CapRight.vcsTx` 検証）
       - `packages/agent_kanban/test/board_transition_pipeline_and_approval_audit_test.dart`:"test('buildPersonaBoardToolSchemas exposes core 3 and extended 6 schemas',"
       - `packages/agent_kanban/test/persona_board_syscalls_dependencies_test.dart`:"final schemas = buildPersonaBoardToolSchemas("
- **次工程への影響**:
  - `WP-3A` の完了ゲート `dart test packages/agent_kanban/test` が失敗するか、または `AcpServer` 複数サービスマウント時にカード実行セッションで共存サービスが上書き消失します。
- **対応方針案**:
  1. `[D-2212]` §7.1 および `[D-2214]` §1.2/§1.3 に `KanbanSystemService.applyContributionToConfig` の 2 モード契約を明記する：
     - `base.serviceRegistry == null`（スタンドアロン実行／単体テスト）のときは、`boardCoordinatorProvider` / `stackedTaskManagerProvider` を束縛した `KanbanSystemService` インスタンスで `ServiceRegistry` を構成し、`registry.applyContributionsToConfig(base)` を適用する。
     - `base.serviceRegistry != null`（`AcpServer` マウント実行）のときは、**既存の `base.serviceRegistry`（他サービスを含む）を決して上書きせず**、`base.serviceRegistry!.applyContributionsToConfig(base)` による `appliedServiceIds` 冪等適用を維持しつつ、カード固有の `customWorkingCopySyncForPcb` 等のセッション束縛のみを補完する。
  2. `persona_board_syscalls.dart` / `StackedTaskManager` の公開ヘルパの扱い（内部コマンドビルダーへ統合するか、テスト補助として正規 `CapRight.read` / `CapRight.writeCow` & `ServiceManifest` 導出へ更新するか）を `[D-2214]` §1.3 に明記し、上記 7 テストファイルを `[D-2218]` §5.2 の更新対象マップに追記する（直接 `syscallGate.invoke` 箇所は `sys_service_call` 封筒または `ToolCallNormalizer.normalize` 経由へ更新）。
- **解消確認基準**:
  - スタンドアロン／サーバーマウント双方での `applyContributionToConfig` の振る舞いと、既存 `packages/agent_kanban/test/` 影響ファイルの移行方針が `[D-2212]`・`[D-2214]`・`[D-2218]` §5.2 に明記されていること。

---

### `RV-004` [`Must-fix`] `[D-2212]` `KernelBootstrapConfig.deriveChildSession` における Stage 1 隔離セッション（`personaConsult` / `retrospective`）への `serviceRegistry` 漏洩防止と、`ContextInspectionService` の `ServiceRegistry` 接続明記

- **対象文書・箇所**:
  - `docs/plan_20261220_ring1_service_ipc/42_spec_manifest_registry_and_runtime.md`:"`KernelBootstrapConfig`（`bootstrap_config.dart`）に `final Set<String> appliedServiceIds;`（既定 `const <String>{}`）と `final ServiceRegistry? serviceRegistry;` を追加し、`copyWith` と `deriveChildSession` で保持する。"
  - `docs/plan_20261220_ring1_service_ipc/42_spec_kanban_migration_acp_and_verification.md`:"1. **`ContextInspectionReport.toJson()`（`_fm_agent_os/context_inspect` および `acp_cli_client context inspect [--json]`、ゼロ HTTP 維持）と `ContextInspectFormatter.formatText`（`[REQ-07.2a]`）**:"
- **根拠（Evidence class: `E3` — 実コード照合）**:
  1. **`deriveChildSession` の隔離境界（`[D-2007]`）との不整合**:
     - `packages/agent_runtime/lib/src/bootstrap/bootstrap_config.dart`:"final inheritsServiceContributions = isIsolatedStage1 ? false : true;" では、`DerivedSessionKind.personaConsult`（`sys_ask_persona` 読み取り専用相談セッション）および `DerivedSessionKind.retrospective`（振り返りセッション）において `inheritsServiceContributions = false` とし、全サービス寄与（`extraServiceCapabilities`, `extensionCatalogEntries`, `runtimeSyscallBuilders`, `customWorkingCopySyncForPcb` 等）を遮断しています。
     - `[D-2212]` §7.1 の記述どおり無条件に `deriveChildSession` で `serviceRegistry` と `appliedServiceIds` を保持すると、特に `[D-2202]` で `sys_service_list` / `sys_service_describe` / `sys_service_call` に `allowedInConsultSession: true` が設定されているため、将来 `allowedInConsultSession: true` を持つサービスや `ownedWorkspacePrefixes` ベースのステップ上限／同期解決が追加された際に Stage 1 隔離子セッションへ親の `serviceRegistry` が漏洩します（また、相談セッションに対する冪等性テストと実運用の隔離契約の境界が曖昧になります）。
  2. **`ContextInspectionService.inspect` / `inspectBootstrap` の `ServiceRegistry` 移行**:
     - 現行 `packages/agent_runtime/lib/src/context_inspection_service.dart`:"for (final service in request.services) {"（L243〜259）は `contribution.catalogEntries`（`WP-3C` で削除対象）を直接読み取って `SessionContextCompiler.compile` に渡しており、また同ファイルの `inspectBootstrap(KernelBootstrap bootstrap)`（L374〜455）は `bootstrap` から直接 `ContextInspectionReport` を組み立てています。`WP-2` で両経路とも `ServiceRegistry`（`request.services` から構築、および `bootstrap.serviceRegistry` を参照）経由で `direct` ツール・1 行サービス索引・VFS サブパス・`mountedServices`（セッション CSpace の `'svc:*'` 権限反映済み）を導出する契約を明記しておく必要があります。
- **次工程への影響**:
  - `personaConsult` / `retrospective` の Stage 1 隔離不変条件（`[D-2007]`）の弱体化、および `WP-3A` で `KanbanSystemService` が `catalogEntries` を廃止した直後にオフライン `context inspect` で `kanban_*` が消える不整合を防ぎます。
- **対応方針案**:
  1. `[D-2212]` §7.1 において、`KernelBootstrapConfig.deriveChildSession` は既存の `inheritsServiceContributions`（`autonomousTaskExecution` および `rehydratedActor` のみ `true`、`personaConsult` および `retrospective` は `false`）に従い、`serviceRegistry: inheritsServiceContributions ? serviceRegistry : null`、`appliedServiceIds: inheritsServiceContributions ? appliedServiceIds : const <String>{}` とすることを明記する（なお、トップレベルで `isConsultSession: true` の `KernelBootstrapConfig` に対して `ServiceRegistry.applyContributionsToConfig` を 2 回適用した場合の `appliedServiceIds` 冪等ガードはそのまま維持する）。
  2. `[D-2217]` §4.1（および `41_work_packages.md` `WP-2` 成果 5）において、`ContextInspectionService.inspect(ContextInspectionRequest)` が旧 `contribution.catalogEntries` ループではなく `ServiceRegistry(request.services)` を構築して `SessionContextCompiler.compile` と `mountedServices` 生成を行い、`ContextInspectionService.inspectBootstrap(KernelBootstrap)` も `bootstrap` 保持の `ServiceRegistry` と `bootstrap.pcb.cspace` から同一の `mountedServices` を出力することを明記する。
- **解消確認基準**:
  - `deriveChildSession` の `inheritsServiceContributions` 分岐と、`ContextInspectionService` の `inspect` / `inspectBootstrap` 両経路における `ServiceRegistry` 導出が設計書に明記されていること。

---

### `RV-005` [`Suggest`] `[D-2216]` §3.2 組み込みスキル 6 ファイルの置換対象記述と実ファイル内容の精緻化

- **対象文書・箇所**:
  - `docs/plan_20261220_ring1_service_ipc/42_spec_kanban_migration_acp_and_verification.md`:"5. `{misc,.agent_os}/skills/ao-dev-kanban/references/templates_plan.md`: `sys_dispatch_card` → `kanban_dispatch_card`。" および "6. `{misc,.agent_os}/skills/ao-dev-kanban/references/templates_receipt_90.md`: `sys_board_transition` → `kanban_board_transition`。"
- **根拠（Evidence class: `E3` — 実スキルファイル全文検索）**:
  - `misc/skills/` および `.agent_os/skills/` 配下を全文検索した結果：
    1. `misc/skills/ao-dev-kanban/references/templates_plan.md`（および `.agent_os` ミラー）には、`sys_dispatch_card`（`"要件確定後、`sys_dispatch_card`（またはボードの一括起票操作）で全カードを最初に一括起票できます:"`）だけでなく、**`sys_board_update`（2 箇所）および `sys_board_list`（1 箇所）**（`"sys_board_update による後続 WP・acceptance の dependsOnCardIds 張り替え"`、`"`sys_board_list` で待機中の後続 WP・`Kind: acceptance` カードを確認し、`sys_board_update` で `dependsOnCardIds` に本カード ID を追加・更新する"`）も実在します。
    2. 一方、`misc/skills/ao-dev-kanban/references/templates_receipt_90.md`（および `.agent_os` ミラー、全 162 行）には `sys_jj_status` / `sys_jj_log` / `sys_jj_diff` のみが記載されており、**`sys_board_transition` を含む旧 Kanban syscall 名は 1 箇所も存在しません**（両ミラーは現時点でバイト単位一致済み）。
- **次工程への影響**:
  - `41_work_packages.md` `WP-3B` 成果 1 では「全 6 ファイルにおける全 6 旧名の更新」と包括記載されているため致命的阻害ではありませんが、`[D-2216]` §3.2 項目 5 だけを見て機械置換した worker が `templates_plan.md` 内の `sys_board_list` / `sys_board_update` を見落とすリスクがあります。
- **対応方針案**:
  - `[D-2216]` §3.2 項目 5 に `sys_board_list` → `kanban_board_list`・`sys_board_update` → `kanban_board_update` を追記し、項目 6（`templates_receipt_90.md`）は「旧 Kanban ツール名の出現 0 件確認および `misc/skills` ⇄ `.agent_os/skills` バイト一致確認対象」と実態どおりに整えることを推奨します。
- **解消確認基準**:
  - 任意改善（採用する場合は `[D-2216]` §3.2 項目 5・6 の記述が実ファイルの出現箇所と一致していること）。

---

### `RV-006` [`Suggest`] `KernelBootstrap.create` における `SyscallGate` 先行生成と `ServiceCommandBindingContext(bootstrap: ...)` の遅延束縛・`_serviceRegistry` 保持の明記

- **対象文書・箇所**:
  - `docs/plan_20261220_ring1_service_ipc/42_spec_manifest_registry_and_runtime.md`:"final class ServiceCommandBindingContext {"
  - `docs/plan_20261220_ring1_service_ipc/42_spec_manifest_registry_and_runtime.md`:"| **`/reload`**（`reloadContext`） | Segment 0 コンパイル済み指示・スキル・ツール配列 |"
- **根拠（Evidence class: `E3` — 実コード構造確認）**:
  - `packages/agent_runtime/lib/src/kernel_bootstrap.dart` では、`final gate = SyscallGate(...)`（`"final gate = SyscallGate("`）が生成された後、`IsolateWorkerHost`（`"final isolateWorkerHost = IsolateWorkerHost("`）等を経て約 250 行後に `bootstrap = KernelBootstrap._(...)`（`"bootstrap = KernelBootstrap._("`）が代入されます。また `KernelBootstrap` は生成後に `KernelBootstrapConfig` 自体を保持せず、`reloadContext()` や `IsolateWorkerHost.toolSchemaProvider` 用に個別プライベートフィールド（`_extraServiceCapabilities` 等）を保持する構造です。
- **次工程への影響**:
  - `WP-2` 実装者がコードを読めば解決可能ですが、① `SyscallGate.serviceCommandResolver` に渡すアダプタは `late final KernelBootstrap bootstrap` をクロージャ参照して `ServiceCommandBindingContext(bootstrap: bootstrap, sessionId: effectiveSessionId, ...)` を遅延解決すること、② `SyscallGate` コンストラクタに `ApprovalTargetNormalizer? approvalTargetNormalizer`（`WP-1` で追加し `ApprovalTicketSyscallHandler.execute` へ転送）を持たせて `ToolCallNormalizer.normalize` を配線すること、③ `KernelBootstrap` に `_serviceRegistry` と `toolCallNormalizer` を保持して `reloadContext()`・`IsolateWorkerHost.toolSchemaProvider`・`inspectBootstrap` で共用することを一言添えておくと、`WP-1` ⇄ `WP-2` の受け渡しがさらに確実になります。
- **解消確認基準**:
  - 任意改善（`WP-1` の `SyscallGate` 引数または `WP-2` の `KernelBootstrap` 配線節に補足されていれば十分）。

---

## 4. `ready` 到達（計画承認・`implement` 移行）のための修正条件と再レビュー範囲

### 4.1 修正対象文書（製品コード・`10` / `20` / `30` の要件変更は不要）
以下の計画文書を局所更新（`r1 -> r2`）し、更新後のサイズ・SHA-256 を `env_manifest.md` §2（および `60_review_packet.md` / `90_status.md`）へ同期してください（**`40_specification.md` を編集する場合は `15,360` bytes = `15 KiB` 以下を必ず維持すること**）：

1. [42_spec_ring0_service_ipc_and_gate.md](./42_spec_ring0_service_ipc_and_gate.md):
   - **`RV-001`**: `[D-2202]` §3.1 の `SyscallExposurePolicy`（`allowedInRetrospective` の扱いと `minStage` / 公開条件）を実クラス契約と整合させる（必要に応じ **`RV-006`** の `SyscallGate` への `approvalTargetNormalizer` コンストラクタ引数転送を §6.2 に一言明記）。
2. [42_spec_manifest_registry_and_runtime.md](./42_spec_manifest_registry_and_runtime.md):
   - **`RV-001`**: `[D-2209]` §4.2 に `SessionContextCompiler.buildLeadToolSchemas` 全経路でのツール名辞書順ソート保証を明記。
   - **`RV-003` & `RV-004`**: `[D-2212]` §7.1 に ① `deriveChildSession` の `inheritsServiceContributions` 連動（`personaConsult` / `retrospective` への `serviceRegistry` 非継承）、および ② `KanbanSystemService.applyContributionToConfig` のスタンドアロン時 `ServiceRegistry` 構築 vs サーバーマウント時 `base.serviceRegistry` 非上書き契約を明記（必要に応じ **`RV-006`** の `KernelBootstrap` 遅延束縛・フィールド保持を補足）。
3. [42_spec_kanban_migration_acp_and_verification.md](./42_spec_kanban_migration_acp_and_verification.md):
   - **`RV-002`**: `[D-2215]` §2.2 に `AcpEventMapper` の Stage 3/6 `context.serviceInnerArgs` 保持規則と `HOOK_TARGET_MUTATION_FORBIDDEN` の `HOOK_BLOCKED` 決定分類を明記。
   - **`RV-003`**: `[D-2214]` §1.3 にスタンドアロン補助ヘルパ／旧 `persona_board_syscalls` ヘルパの扱いを明記し、`[D-2218]` §5.2 の既存テスト更新マップに不足テストファイル（`RV-001` の `step1_2_integration_test.dart` および `RV-003` の `agent_kanban/test/` 7 ファイル）を追記。
   - **`RV-004`**: `[D-2217]` §4.1 に `ContextInspectionService.inspect` / `inspectBootstrap` 両経路の `ServiceRegistry` 導出を明記。
   - **`RV-005`（任意）**: `[D-2216]` §3.2 項目 5・6 のスキル内ツール名記述を実ファイル出現箇所に合わせる。
4. [41_work_packages.md](./41_work_packages.md):
   - **`RV-001`**: `WP-2` の編集許可範囲（または `minStage` 方針に応じた更新対象）に `packages/agent_runtime/test/step1_2_integration_test.dart` を反映し、`defaultSyscallRequiredRights`（43→46）更新を明記。
   - **`RV-003` & `RV-004`**: `WP-2` / `WP-3A` / `WP-3C` の成果記述に上記 `RV-001`〜`RV-004` の確定契約を同期。

### 4.2 差分再レビュー（`r2`）の確認境界
- 次回再レビューでは、無変更の `10_claim.md`・`20_app_requirement.md`・`30_requirement.md` および既に適合確認済みの設計項目を蒸し返さず、上記 **`RV-001`〜`RV-004`（および採用された `RV-005`〜`RV-006`）の解消確認、`40_specification.md` の 15 KiB 制限維持、`env_manifest.md` §2 の更新ハッシュ一致** に絞って迅速に `ready` ゲート判定を行います。

---

## 5. 差分再レビュー所見（`PT-04b` — `r1` → `r2` 解消確認・最終判定 `ready`）

- **作業 ID / 実施日**: `PT-04b` / `2026-12-20`
- **対象計画版**: `r2`（`PT-02b` `fm-dev-architect` および `PT-03b` `fm-dev-taskplanner` 改訂版）
- **基準ソース版再確認**: Git `HEAD` `53b2e3aea3049b26c69a3b444b6eb6a095aa86aa`（`git status --porcelain packages/` = `0 件`、製品コード・スキル・既存テスト無改変）
- **差分再レビュー最終判定**: **`ready`（未解消 `Critical: 0 件` / 未解消 `Must-fix: 0 件` / 新規指摘: `0 件`）**

### 5.1 `env_manifest.md`（`r2`）および全計画成果物の実測バイト数・SHA-256 独立突合結果

PowerShell `Get-ChildItem` / `Get-FileHash -Algorithm SHA256` により実ファイルを独立再計測し、`env_manifest.md` §2 の記載値および `r1` からの変更境界と **100% 完全一致** することを確認しました（`E3`）：

| 文書 | 区分 | 実測バイト数 | 実測 SHA-256 | `env_manifest.md` §2 突合・制約確認 |
| :--- | :---: | ---: | :--- | :--- |
| [10_claim.md](./10_claim.md) | `r1` から不変 | `15,053` | `6B79C982CD79FDA13F82257719CAA1DF7BB9DA7B2AF2D4960989E1868A197A4F` | 完全一致（`PT-04` 適合判定を保持） |
| [20_app_requirement.md](./20_app_requirement.md) | `r1` から不変 | `17,516` | `CDE5CAD607CDF71294B6E7B4E6B7BDD063DEC22A953F4076F524BDF60776CDAA` | 完全一致（`PT-04` 適合判定を保持） |
| [30_requirement.md](./30_requirement.md) | `r1` から不変 | `37,384` | `4A5A4738D61B4BEB4B928E49D74207D040C704EDA07E31B8B464CDBB7810D767` | 完全一致（`PT-04` 適合判定を保持） |
| [60_review_packet.md](./60_review_packet.md) | `r1` から不変 | `11,369` | `2386349E209924C27586C90F268DC96025666C8C336121B9B932DE16629A8D0D` | 完全一致（`PT-04` 適合判定を保持） |
| [40_specification.md](./40_specification.md) | `r2` 改訂 | `15,333` | `D42E374E1EC4A7285C65EA289495897060757F753C4E3C526867CA3B9DAC6C84` | 完全一致（`14.97 KiB` ≤ `15 KiB` = `15,360` bytes 制限遵守） |
| [42_spec_ring0_service_ipc_and_gate.md](./42_spec_ring0_service_ipc_and_gate.md) | `r2` 改訂 | `31,995` | `6FC82674A9AFE4176899C8904B40DEF0FD58E83068341B6B7A3FAF2B3CB7BD07` | 完全一致 |
| [42_spec_manifest_registry_and_runtime.md](./42_spec_manifest_registry_and_runtime.md) | `r2` 改訂 | `31,598` | `10D33E2B8C0044D818A0471C0B1773A638160C771A764F832D0724D3EA20BA4B` | 完全一致 |
| [42_spec_kanban_migration_acp_and_verification.md](./42_spec_kanban_migration_acp_and_verification.md) | `r2` 改訂 | `29,652` | `3A7A5EC85C57C7957C5D1ED1D0BC86B83F89AA913C78E2F87BE842DC39464E57` | 完全一致 |
| [41_work_packages.md](./41_work_packages.md) | `r2` 改訂 | `71,436` | `5CDB3ACDB8CE18C16D4DF61FFE074B226767880D7ABF490FBADA78638378677E` | 完全一致 |

### 5.2 各所見（`RV-001`〜`RV-006`）の解消確認結果（`E3`）

1. **`RV-001` [`Must-fix` → 解消確認済み]**:
   - **確認根拠**:
     - `docs/plan_20261220_ring1_service_ipc/42_spec_ring0_service_ipc_and_gate.md`:"`minStage: 1`, `allowedInRing3: true`, `allowedInWebResearcher: false`, `allowedInConsultSession: true`, `allowedInGroupChat: true`, `allowedInBootstrapPhase: false`, `opensPassGateOnMutation: false`" および `"SyscallAccessGuard.defaultSyscallRequiredRights`（非 MCP コア権限表）は `43 → 46` 件（`CapRight.llmInfer` 3 件追加）、Stage 1 既定公開ツール数は `14 → 17` 件となる。"` — 実在しない `allowedInRetrospective: false` が撤去され、現行 `SyscallExposurePolicy` フィールドと 100% 一致するとともに、Stage 1 スキーマ数（`14 → 17`）と `defaultSyscallRequiredRights`（`43 → 46`）が確定しています。
     - `docs/plan_20261220_ring1_service_ipc/42_spec_manifest_registry_and_runtime.md`:"`SessionContextCompiler.buildLeadToolSchemas` は、`serviceRegistry == null` かつ拡張エントリ空の **Stage 1 高速経路を含む全コードパス** で `name` 辞書順（昇順）にソート済みのリストを返し" — `buildLeadToolSchemas` 全経路での辞書順ソート保証が明記されました。
     - `docs/plan_20261220_ring1_service_ipc/40_specification.md`:"`test/{syscall_catalog_and_access_guard,step1_2_integration}_test.dart`"、`docs/plan_20261220_ring1_service_ipc/42_spec_kanban_migration_acp_and_verification.md`:"| `packages/agent_runtime/test/step1_2_integration_test.dart` |"、および `docs/plan_20261220_ring1_service_ipc/41_work_packages.md`:"`packages/agent_runtime/test/{syscall_catalog_and_access_guard,step1_2_integration}_test.dart`" — `WP-2` の編集許可範囲と完了検証に実在テスト 2 本が漏れなく追加され、`WP-2` ゲート阻害要因は解消されました。

2. **`RV-002` [`Must-fix` → 解消確認済み]**:
   - **確認根拠**:
     - `docs/plan_20261220_ring1_service_ipc/42_spec_kanban_migration_acp_and_verification.md`:"`context.serviceId != null` の場合は正規化済み内側引数 `context.serviceInnerArgs` を専用保持（または `toolName != kSysServiceCallName` 時は `_activeToolArgs = context.serviceInnerArgs ?? context.args` を採用）し、`AgentToolCallCompletedEvent` の `_buildToolResultContent` が **3 経路すべてで確実に正規化済み `innerArgs` を受け取る** ようにする。" および "`AcpEventMapper._resolveAuditDecision` において、`_afterSyscallResult?.error?.reason` が `'HOOK_BLOCKED'` または **`'HOOK_TARGET_MUTATION_FORBIDDEN'`**（`[D-2204]`）である場合は、先行オブザーバフック通過後（`_beforeHookReached == true`）であっても `'DENIED_BY_POLICY'` に誤分類せず **`'HOOK_BLOCKED'`** を返す。"
     - `docs/plan_20261220_ring1_service_ipc/41_work_packages.md`（`WP-3C` 成果 3）にも同一契約が反映されており、`[REQ-03.5]` および `[REQ-01.4]` の実行時不整合は解消されました。

3. **`RV-003` [`Must-fix` → 解消確認済み]**:
   - **確認根拠**:
     - `docs/plan_20261220_ring1_service_ipc/42_spec_manifest_registry_and_runtime.md`:"3. **`KanbanSystemService.applyContributionToConfig` の 2 モード契約（スタンドアロン vs サーバーマウント共存）**:" および `docs/plan_20261220_ring1_service_ipc/42_spec_kanban_migration_acp_and_verification.md`:"`persona_board_syscalls.dart`（旧 `buildPersonaBoardToolSchemas` 等）および `StackedTaskManager` のコマンド定義は、`ServiceManifest` 内の正規 `ServiceCommandSpec`（`CapRight.read` / `CapRight.writeCow`、6 `direct` `kanban_*`＋1 `discoverable` `board_reorder`）を生成・導出する内部コマンドビルダへ一本化する。" — スタンドアロン時の `ServiceRegistry` 自動構築と `AcpServer` マウント時の既存共存 `ServiceRegistry` 非上書き契約、および内部コマンドビルダ一本化（`40_specification.md` §7 と `41_work_packages.md` `WP-3A` 編集対象への `persona_board_syscalls.dart` 追加を含む）が明確に規定されました。
     - `docs/plan_20261220_ring1_service_ipc/42_spec_kanban_migration_acp_and_verification.md` §5.2 および `docs/plan_20261220_ring1_service_ipc/41_work_packages.md` `WP-3A` に、未列挙だった `packages/agent_kanban/test/` 7 ファイル（`segregation_of_duties_test.dart`, `kanban_reasoning_effort_test.dart`, `persona_syscalls_and_event_bus_test.dart`, `stacked_task_manager_actions_test.dart`, `kanban_ledger_and_chat_bridge_test.dart`, `board_transition_pipeline_and_approval_audit_test.dart`, `persona_board_syscalls_dependencies_test.dart`）すべてを含む影響 11 ファイルの移行方針が漏れなく明記されました。

4. **`RV-004` [`Must-fix` → 解消確認済み]**:
   - **確認根拠**:
     - `docs/plan_20261220_ring1_service_ipc/42_spec_manifest_registry_and_runtime.md`:"- `serviceRegistry: inheritsServiceContributions ? serviceRegistry : null`" および `"- appliedServiceIds: inheritsServiceContributions ? appliedServiceIds : const <String>{}"` — `[D-2007]` の Stage 1 隔離子セッション（`personaConsult` / `retrospective`）への `serviceRegistry` 非継承とトップレベル `isConsultSession: true` 冪等ガードの両立が厳密に規定されました。
     - `docs/plan_20261220_ring1_service_ipc/42_spec_kanban_migration_acp_and_verification.md`:"- **両診断経路の `ServiceRegistry` 一本化**:" および `docs/plan_20261220_ring1_service_ipc/41_work_packages.md` `WP-2` 成果 5 — `ContextInspectionService.inspect(ContextInspectionRequest)` と `ContextInspectionService.inspectBootstrap(KernelBootstrap)` の双方が `ServiceRegistry` から同一スキーマの `mountedServices` を導出する契約が明記されました。

5. **`RV-005` [`Suggest` → 採用・解消確認済み]**:
   - **確認根拠**:
     - `docs/plan_20261220_ring1_service_ipc/42_spec_kanban_migration_acp_and_verification.md`:"5. `{misc,.agent_os}/skills/ao-dev-kanban/references/templates_plan.md`: `sys_dispatch_card` → `kanban_dispatch_card`、`sys_board_list` → `kanban_board_list`、`sys_board_update` → `kanban_board_update`。" および `"6. `{misc,.agent_os}/skills/ao-dev-kanban/references/templates_receipt_90.md`: 旧 Kanban ツール名の出現 0 件確認、および `misc/skills` ⇄ `.agent_os/skills` バイト単位完全一致の維持確認対象。"`（`41_work_packages.md` `WP-3B` 成果 1・2 にも同期済み）— 実スキルファイルの出現箇所と 100% 一致しました。

6. **`RV-006` [`Suggest` → 採用・解消確認済み]**:
   - **確認根拠**:
     - `docs/plan_20261220_ring1_service_ipc/42_spec_ring0_service_ipc_and_gate.md`:"`SyscallGate` コンストラクタはオプショナル引数 `ApprovalTargetNormalizer? approvalTargetNormalizer` を受け取って内部の `ApprovalTicketSyscallHandler.execute` 呼び出しへ転送し、`KernelBootstrap.create` から `toolCallNormalizer?.normalize` を配線する。"
     - `docs/plan_20261220_ring1_service_ipc/42_spec_manifest_registry_and_runtime.md`:"4. **`KernelBootstrap.create` における遅延束縛とインスタンス保持**:"（および `41_work_packages.md` `WP-1` 成果 4・`WP-2` 成果 4）— `late final KernelBootstrap bootstrap` クロージャ捕獲による `ServiceCommandBindingContext` 遅延束縛および `_serviceRegistry` / `toolCallNormalizer` フィールド保持が明記されました。

### 5.3 改訂差分（`r1 -> r2`）による副作用・新規不整合の有無確認
- **ID・境界・排他所有権**: `REQ-01`〜`REQ-10`・`D-2201`〜`D-2221`・`WP-1`〜`WP-4B` の ID 重複・欠番なし。並列 `WP-3A`（`packages/agent_kanban/**`）∥ `WP-3B`（`{misc,.agent_os}/skills/**` 6 ペア＋`packages/agent_drivers/test/ao_dev_kanban_skill_audit_test.dart`）の編集ファイル集合の交差は引き続き厳密に空集合（$\emptyset$）を維持。
- **ファイル実在性・サイズ制約**: `r2` で追加された全ファイルパス（`packages/agent_runtime/test/step1_2_integration_test.dart`, `packages/agent_kanban/lib/src/syscalls/persona_board_syscalls.dart`, `packages/agent_kanban/test/` 追加 7 ファイル）はすべて実在パスと一致し、`40_specification.md` も `15,333` bytes（≤ `15,360` bytes）を維持しています。
- **結論**: 実装工程（`implement`：`WP-1` 着手）への進行を阻害する未解消事項は **`0 件`** であり、本計画版 **`r2` を `ready`（実装進行可）と判定** します。
