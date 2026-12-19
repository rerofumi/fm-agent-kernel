# 41. ワークパッケージ分解・排他所有権・段階移行手順（41_work_packages.md）

- **対象プラン**: `docs/plan_20261220_ring1_service_ipc/`（区分: `Full`）
- **基準ソース版**: Git `HEAD` `53b2e3aea3049b26c69a3b444b6eb6a095aa86aa`（`packages/**` 未コミット変更 0 件）
- **関連正本**:
  - 要望・背景・事実確認: [10_claim.md](./10_claim.md)
  - 利用場面・代表操作・範囲: [20_app_requirement.md](./20_app_requirement.md)
  - 要求・受入条件正本: [30_requirement.md](./30_requirement.md)（`REQ-01`〜`REQ-10`）
  - 全体統合設計（優先順位・副作用境界・不変条件の一元正本）: [40_specification.md](./40_specification.md)（`[D-2201]`〜`[D-2221]`）
  - 詳細設計 1（Ring 0 汎用サービス IPC とゲート）: [42_spec_ring0_service_ipc_and_gate.md](./42_spec_ring0_service_ipc_and_gate.md)（`[D-2201]`〜`[D-2206]`）
  - 詳細設計 2（`ServiceManifest`・`ServiceRegistry`・ランタイム整合）: [42_spec_manifest_registry_and_runtime.md](./42_spec_manifest_registry_and_runtime.md)（`[D-2207]`〜`[D-2213]`）
  - 詳細設計 3（`agent_kanban` 移行・ACP 表示／診断・スキル・検証・文書）: [42_spec_kanban_migration_acp_and_verification.md](./42_spec_kanban_migration_acp_and_verification.md)（`[D-2214]`〜`[D-2221]`）
  - 環境宣言: [env_manifest.md](./env_manifest.md)
  - 進捗管理正本: [90_status.md](./90_status.md)

---

## 1. 分解方針・先行調査要否・コンパイル安全段階移行原則

### 1.1 先行技術調査 WP の要否判定（不要）
以下の根拠により技術前提・境界条件はすべて確定済みであるため、先行技術調査 WP は設けない。実装工程（`implement`）開始と同時に Wave 1（`WP-1`）へ直ちに着手できる：
1. **新規外部パッケージ・外部 CLI 追加ゼロ**: 既存の 8 パッケージ Pub Workspaces（Dart SDK `3.14.1`）および現行 3 AOT バイナリ構成の内部変更のみで完結する。
2. **既存検証済み cheatsheet 群との整合確認済み**: `docs/cheatsheet/`（`acp_protocol.md`, `bot_kanban_workbench_boundaries.md`, `personas_skills_and_session_resume.md`, `llm_providers_and_cache.md`, `kanban_dispatch_and_chat_session_ops.md`）の実行条件・環境制約に変更がない。
3. **基準版 `53b2e3ae` の実コード全数照合完了**: [10_claim.md](./10_claim.md) §2/§5 のとおり、`CapabilityTable` の `'svc:*'` パーティション、コア 45 syscall / `kAcpSyscallCatalog` 44 記述子、`SystemService` 実装箇所（本番 `KanbanSystemService` 1 件＋テストモック 2 件）、`sys_board_reorder` のプロンプト・スキル参照 0 件、および `misc/skills/` と `.agent_os/skills/` の 1 行差分まで実測確定済みであり、未解消の技術的不確実性（分類 A/B）は 0 件である。

### 1.2 全 WP 境界で全 8 パッケージ `dart analyze` 0 件・既存テスト無破壊を維持する 4-Wave（7 WP）移行設計

`agent_kernel` → `agent_runtime` → `agent_kanban` / `agent_acp` の依存鎖を横断して `SystemService` 契約を `ServiceManifest` へ刷新する際、過渡期に Workspace 全体の `dart analyze` や既存契約テストを 1 度も壊さないため、以下の **2 つの過渡整合境界** を厳格に設ける：

1. **Dart `implements SystemService` の非破壊移行境界（`WP-2` → `WP-3A` → `WP-3C`）**:
   - Dart では `abstract interface class SystemService` に直接 `ServiceManifest get manifest;` を追加すると、`implements SystemService` を宣言している下流クラス（`packages/agent_kanban` の `KanbanSystemService`、および `packages/agent_acp/test/no_kanban_mount_and_mock_service_test.dart` の `_RecordingSystemService`・`EchoTestSystemService`）がデフォルト実装を継承しないため、下流切替前に `dart analyze` が即座に失敗する。
   - **解決手順**:
     - **`WP-2`（Wave 2）**: `system_service.dart` に過渡サブインターフェース `abstract interface class ManifestSystemService implements SystemService { ServiceManifest get manifest; }` を新設して `ServiceRegistry` がこれを受理する一方、`SystemService` 本体の既存メンバ（`serviceId`, `syscallDisplayDescriptors`, `ServiceSessionContribution.catalogEntries`, `buildRuntimeSyscalls`）を非破壊残置する。これにより下流 `agent_kanban`・`agent_acp` 無変更のまま全 8 パッケージ `dart analyze` = 0 件を維持する。
     - **`WP-3A`（Wave 3 並列）**: `KanbanSystemService` が `ManifestSystemService` を実装して全 7 操作を `ServiceManifest` に一本化し、`_withKanbanScope()` と仮権限（`CapRight.vcsTx` / `llmInfer`）を撤去する。未切替の `agent_acp` を壊さないよう、`KanbanSystemService` 上の `syscallDisplayDescriptors` だけは `manifest.commands` から導出する薄い過渡ゲッターとして `WP-3C` まで残す。
     - **`WP-3C`（Wave 3 合流後・直列）**: `agent_acp` 本体およびモック 2 種を `ServiceRegistry` / `ServiceManifest` へ切り替えるのと **同一 WP 内** で、`ServiceManifest get manifest;` を `SystemService` 本体へ昇格し、過渡 `ManifestSystemService`・`ServiceSessionContribution.catalogEntries`・`buildRuntimeSyscalls`・`SystemService.syscallDisplayDescriptors`・`ServiceSyscallDisplayDescriptor` および `KanbanSystemService` の過渡ゲッターを一括完全撤去する（`[D-2207]` §2.2）。
2. **`SyscallCatalog.coreEntries`（45→48）・Stage 1 公開ツール（14→17）と `kAcpSyscallCatalog`（44→47）の同一 WP 同時整合（`WP-2`）**:
   - `packages/agent_acp/test/acp_rpc_router_and_syscall_catalog_test.dart`（L225, L234, L243〜L261）は `SyscallCatalog.coreEntries` 件数（45）と `kAcpSyscallCatalog` 件数（44）および両者の全キー 1:1 一致（`sys_llm_chat` 除外）を厳密検査しており、また `packages/agent_runtime/test/{step1_2_integration,syscall_catalog_and_access_guard}_test.dart` は Stage 1 公開ツール一覧（14 種）と `defaultSyscallRequiredRights`（43 種）を厳密検査している。
   - したがって直列稼働する **`WP-2`** において、`agent_runtime` の `SyscallCatalog.coreEntries` を 45→48 種（`minStage: 1` 公開に伴い Stage 1 ツール 14→17 種、`defaultSyscallRequiredRights` 43→46 種）へ拡張して上記ランタイム 2 テストを更新するのと **同時に**、`packages/agent_acp/lib/src/acp_syscall_catalog.dart` へコア 3 種表示記述子を追加して 44→47 種へ更新し、`acp_rpc_router_and_syscall_catalog_test.dart` のコア件数アサーションのみを 48 / 47 へ同期する（同テスト内の Kanban 記述子検証部は `WP-3C` で新 3 経路検証へ更新する）。

| Wave / WP 完了時点 | 全 8 パッケージ `dart analyze` | `SyscallCatalog.coreEntries` / `kAcpSyscallCatalog` | `SystemService` / `KanbanSystemService` の状態 |
| :--- | :---: | :---: | :--- |
| **Wave 1 (`WP-1`) 完了時** | エラー・警告 **0 件** | `45` / `44`（変更前） | 既存契約無変更（Ring 0 `agent_kernel` に純粋解決契約と 5 不変条件を非破壊追加） |
| **Wave 2 (`WP-2`) 完了時** | エラー・警告 **0 件** | **`48` / `47`（確定）** | `ServiceManifest` / `ServiceRegistry` / `ToolCallNormalizer` 稼働＋過渡 `ManifestSystemService` 併存 |
| **Wave 3 前半 (`WP-3A` ∥ `WP-3B`) 合流時** | エラー・警告 **0 件** | `48` / `47` | `KanbanSystemService` が単一 `ServiceManifest` 化（`_withKanbanScope` 撤去完了）＋プロンプト・スキル全 6 本が `kanban_*` 正規名化 |
| **Wave 3 後半 (`WP-3C`) 完了時** | エラー・警告 **0 件** | `48` / `47` | `agent_acp` 完全移行＋`SystemService.manifest` 本昇格・旧 `catalogEntries` / `buildRuntimeSyscalls` / `syscallDisplayDescriptors` 完全撤去 |
| **Wave 4 (`WP-4A` → `WP-4B`) 完了時** | エラー・警告 **0 件** | `48` / `47` | `E3-6`・Manifest JSON 往復検査・先行 3 `.exe` 再ビルド・`mise run check`・クリーン `PATH` 観測・現行 5 文書 As-Built 同期完了 |

> **注記**: 優先順位・名前空間・Ring 0 Stage 1〜8 評価順・副作用およびキャッシュ境界の判断規則は [40_specification.md](./40_specification.md) §4〜§5 および各 `42_spec_*.md` の安定設計 ID（`[D-2201]`〜`[D-2221]`）を唯一の正本とし、本書の各 WP は作業範囲・手順・確認条件のみを規定する。また、各 WP の完了確認は実装担当の引き渡しゲートであり、`REQ-01`〜`REQ-10` の最終受け入れ判定（`Acceptance`）は独立した `fm-dev-acceptance` が [30_requirement.md](./30_requirement.md) に照らして行う。

---

## 2. WP 一覧サマリ表

| WP | 目的・対応REQ・設計ID | 入力・排他編集対象箇所 | 成果・完了条件 | 依存・統合・確認コマンド |
| :--- | :--- | :--- | :--- | :--- |
| **WP-1** | Ring 0 汎用サービス IPC 純粋解決契約と `SyscallGate` 5 セキュリティ不変条件の実装<br/>対応: `REQ-01`<br/>設計: `[D-2201]`, `[D-2203]`〜`[D-2206]` | 基準版 `53b2e3ae`、[42_spec_ring0 §2, §4〜§9](./42_spec_ring0_service_ipc_and_gate.md)<br/>対象: `packages/agent_kernel/**` | `service_ipc_contracts.dart` 新設、`SyscallRequest.invokedViaAlias`、Stage 1〜8 不変条件①〜⑤（`'svc:$serviceId'` 強制・Hook Target Lock・承認署名隔離・`SyscallGate.approvalTargetNormalizer` → `ApprovalTicketSyscallHandler` 転送・`SyscallAuditRecord` 3 フィールド）、`service_ipc_gate_test.dart` 新設・全件合格 | 依存: なし（即時開始可・単独直列）<br/>確認: `dart analyze`、`dart test packages/agent_kernel/test` |
| **WP-2** | `ServiceManifest`・`ServiceRegistry`・コア 48 syscall・`ToolCallNormalizer`・`LeadingPassStreamGate` 述語化・`appliedServiceIds` 基盤構築<br/>対応: `REQ-01`〜`REQ-04`, `REQ-07`<br/>設計: `[D-2202]`, `[D-2205]`, `[D-2207]`〜`[D-2213]`, `[D-2215]`(§2.1), `[D-2217]`(§4.1 RT分) | `WP-1` 完了ツリー、[42_spec_ring0 §3, §6.2](./42_spec_ring0_service_ipc_and_gate.md)、[42_spec_manifest §2〜§9](./42_spec_manifest_registry_and_runtime.md)<br/>対象: `packages/agent_runtime/**`、`packages/agent_acp/lib/src/acp_syscall_catalog.dart`、`packages/agent_acp/test/acp_rpc_router_and_syscall_catalog_test.dart` | `service_manifest.dart`・`service_registry.dart`・`tool_call_normalizer.dart`・`service_ipc_syscall_descriptors.dart` 新設、コア 48 種（Stage 1 `14→17`・権限表 `43→46`）／ACP 47 種同時整合、過渡 `ManifestSystemService`、`buildLeadToolSchemas` 全経路辞書順＆1 行索引、`LeadingPassStreamGate` 述語、`appliedServiceIds`（`deriveChildSession` 隔離維持・`KernelBootstrap` 遅延束縛＆保持）、`ContextInspectionService` 両経路 `ServiceRegistry` 導出、新規 2 テスト＋`step1_2_integration_test` 等全既存テスト合格 | 依存: `WP-1`<br/>確認: `dart analyze`、`dart test packages/agent_runtime/test packages/agent_acp/test/acp_rpc_router_and_syscall_catalog_test.dart` |
| **WP-3A** | `agent_kanban` 全 7 操作の単一 `ServiceManifest` 移行・`_withKanbanScope` 撤去・`BoardLearningHooks` 封筒対応・内蔵プロンプト正規名化<br/>対応: `REQ-04`, `REQ-05`, `REQ-06`<br/>設計: `[D-2212]`, `[D-2214]`, `[D-2216]`(§3.1), `[D-2218]`(Kanban分) | `WP-2` 完了ツリー、[42_spec_kanban §1, §3.1, §5.1(3), §5.2](./42_spec_kanban_migration_acp_and_verification.md)<br/>対象: `packages/agent_kanban/**` | `KanbanSystemService` 単一 `ServiceManifest`（6 `direct` `kanban_*`＋`board_reorder` `discoverable`＋7 `legacyAliases`）、`_withKanbanScope`・仮権限撤去＆`persona_board_syscalls` / `StackedTaskManager` 一本化、`applyContributionToConfig` 2 モード契約（スタンドアロン構築／マウント共存非上書き）、`BoardLearningHooks` 封筒対応、`KanbanPrompts`・ランナー正規名化、影響 11 テスト移行＆単一 Manifest 拡張実証を含む `agent_kanban` 全テスト合格 | 依存: `WP-2`（`WP-3B` と共有ツリー並列可）<br/>確認: `dart analyze`、`dart test packages/agent_kanban/test` |
| **WP-3B** | 組み込みスキル（`misc/skills/`・`.agent_os/skills/` 全 6 ファイル）の正規名 `kanban_*` 一括同期とスキル監査テスト検証<br/>対応: `REQ-06`<br/>設計: `[D-2216]`(§3.2), `[D-2218]`(§5.2 スキル監査分) | `WP-2` 完了ツリー、[42_spec_kanban §3.2, §5.2](./42_spec_kanban_migration_acp_and_verification.md)<br/>対象: `{misc,.agent_os}/skills/{README.md,ao-dev-plan/SKILL.md,ao-dev-implement/SKILL.md,ao-dev-kanban/SKILL.md,ao-dev-kanban/references/templates_plan.md,ao-dev-kanban/references/templates_receipt_90.md}`、`packages/agent_drivers/test/ao_dev_kanban_skill_audit_test.dart` | `misc/skills/` 対象ファイルの正規名更新（`templates_plan.md` の `dispatch_card`/`board_list`/`board_update`、`board_reorder` の `sys_service_call` 案内、`templates_receipt_90.md` の旧名 0 件確認含む）、`.agent_os/skills/` ミラーとの全 6 ペアバイト完全一致、`ao_dev_kanban_skill_audit_test.dart` 全件合格 | 依存: `WP-2`（`WP-3A` と共有ツリー並列可）<br/>確認: `dart analyze`、`dart test packages/agent_drivers/test/ao_dev_kanban_skill_audit_test.dart` |
| **WP-3C** | `agent_acp` ホスト配線・`AcpEventMapper` 3 経路統一表示・診断 `mountedServices`・軽量モック 2 種共存テストと旧 `SystemService` 過渡 API 完全撤去<br/>対応: `REQ-02`〜`REQ-05`, `REQ-07`<br/>設計: `[D-2207]`(§2.2確定), `[D-2208]`, `[D-2212]`〜`[D-2215]`, `[D-2217]`, `[D-2218]` | Gate G1（`WP-3A`・`WP-3B` 合流済みツリー）、[42_spec_manifest §2.2, §7, §8](./42_spec_manifest_registry_and_runtime.md)、[42_spec_kanban §2.2, §4, §5](./42_spec_kanban_migration_acp_and_verification.md)<br/>対象: `packages/agent_acp/**`（`stage3_architecture_and_purity_test.dart` 除く）、`packages/agent_runtime/lib/src/services/{system_service,service_registry}.dart`、`packages/agent_kanban/lib/src/kanban_system_service.dart` | `AcpServer` / `AcpBootstrapWiring` の `ServiceRegistry`・`appliedServiceIds`・競合 Fail-Closed・`ws-card-` 分岐撤去・復元失効再構成、`AcpEventMapper` 3 経路統一表示（Stage 3/6 `serviceInnerArgs` 保持＆`HOOK_TARGET_MUTATION_FORBIDDEN` → `'HOOK_BLOCKED'` 分類）、`context inspect` & `status` `mountedServices`、`multi_service_coexistence_test.dart` 新設、`SystemService.manifest` 本昇格＆旧過渡メンバ完全撤去、`agent_acp` / `agent_workbench` テスト合格 | 依存: Gate G1（`WP-3A`, `WP-3B` 完了後・単独直列）<br/>確認: `dart analyze`、`dart test packages/agent_acp/test`（`stage3_*` 除く）`packages/agent_workbench/test` |
| **WP-4A** | 純粋性検査 `E3-6` 拡張・`ServiceManifest` 契約／JSON 往復検査・Windows AOT 3 `.exe` 先行再ビルド＆クリーン `PATH` 最終統合検証<br/>対応: `REQ-08`, `REQ-09`（および全体統合確認）<br/>設計: `[D-2219]`, `[D-2220]` | `WP-3C` 完了ツリー、[42_spec_kanban §6, §7](./42_spec_kanban_migration_acp_and_verification.md)<br/>対象: `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`（＋ビルド出力 `build/*.exe`） | `E3-6` への `kanban_*` 3 パターン追加、共通 `ServiceManifest` 契約・JSON ラウンドトリップ検査実装、先行 `mise run build`（3 `.exe` 更新）→ `stage3_*` 単体通過 → `mise run check` 全 8 パッケージ完走 → SDK 除外クリーン `PATH` 5 項目＆NDJSON 純粋性実測合格 | 依存: `WP-3C`（単独直列）<br/>確認（順序厳守）: **`mise run build`** → `dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart` → `mise run check` → クリーン `PATH` 実プロセス観測 |
| **WP-4B** | 現行アーキテクチャ・リファレンス 5 文書（`docs/{architect,service_architect,ref_kernel,ref_cli,ref_app}.md`）の Step 1 As-Built 同期<br/>対応: `REQ-10`<br/>設計: `[D-2221]` | `WP-4A` 完了ツリー＆確定 CLI / AOT / テスト結果、[42_spec_kanban §8](./42_spec_kanban_migration_acp_and_verification.md)<br/>対象: `docs/{architect,service_architect,ref_kernel,ref_cli,ref_app}.md` | コア 48 syscall・Ring 0 5 不変条件・`ServiceManifest` / `ServiceRegistry` / 3 Tier / `ToolCallNormalizer`・`kanban_*` 正規 6 `direct`＋`board_reorder` `discoverable`＋`legacyAliases`・`mountedServices` 診断を現行 5 文書へ矛盾なく反映（Step 2〜4 予定と明確区分、製品コード変更ゼロ） | 依存: `WP-4A`（確定実装・AOT 検証完了後・単独直列）<br/>確認: 実装定数・`context inspect` / `status` 実出力・テスト結果との突合（`E3`） |

---

## 3. Wave 依存関係 DAG と排他ファイル所有権マトリクス

### 3.1 Wave / WP 依存関係 DAG

```mermaid
flowchart TD
  subgraph Wave1["Wave 1: Ring 0 サービス IPC 純粋契約と 5 不変条件 (既存破壊ゼロ)"]
    WP1["WP-1: agent_kernel ServiceCommandResolver + Stage 1..8 不変条件①..⑤ (D-2201, D-2203..D-2206)"]
  end

  subgraph Wave2["Wave 2: ServiceManifest / ServiceRegistry / ランタイム正規化とコア 48 種固定"]
    WP2["WP-2: agent_runtime Manifest/Registry/Normalizer/PassGate + コア 48 / ACP 47 同時整合 (D-2202, D-2207..D-2213)"]
  end

  subgraph Wave3["Wave 3: Kanban & スキル並列移行 → ACP ホスト切替・旧過渡 API 撤去"]
    WP3A["WP-3A: agent_kanban 単一 ServiceManifest + _withKanbanScope 撤去 + KanbanPrompts (D-2214, D-2216)"]
    WP3B["WP-3B: misc/skills & .agent_os/skills 6 ファイル正規名同期 + スキル監査テスト (D-2216, D-2218)"]
    G1["Gate G1: Lv.2 implement 合流確認 (8-pkg dart analyze = 0 & Kanban/Skill テスト通過)"]
    WP3C["WP-3C: agent_acp 配線/表示/診断/共存モック 2 種 + SystemService 旧過渡 API 完全撤去 (D-2212..D-2218)"]
  end

  subgraph Wave4["Wave 4: 純粋性・Manifest 契約・先行 AOT 再ビルド統合検証・As-Built 文書同期"]
    WP4A["WP-4A: E3-6 & Manifest 往復検査 + mise run build 先行 + mise run check + クリーン PATH 観測 (D-2219, D-2220)"]
    WP4B["WP-4B: docs/{architect,service_architect,ref_kernel,ref_cli,ref_app}.md As-Built 同期 (D-2221)"]
  end

  WP1 --> WP2
  WP2 --> WP3A
  WP2 --> WP3B
  WP3A --> G1
  WP3B --> G1
  G1 --> WP3C
  WP3C --> WP4A
  WP4A --> WP4B
```

### 3.2 共有作業ツリーにおける並列実行グループと排他ファイル所有権マトリクス

`workflow-contract.md`（「並列作業を依頼する場合は、leader が共有作業ツリーか分離した作業場所かを宣言し、各 WP の編集範囲・基準版・統合担当を記録してください。同一ファイルを複数 worker が同時編集しないでください」）に従い、共有作業ツリーを前提とする全 Wave の排他ファイル所有権を以下に定める。

| 実行フェーズ | 実行形態・対象 WP | 厳密な書き込み許可範囲（排他ファイル所有権） | 集合交差・ロック競合の不在証明 | 統合ゲート担当役と合流確認コマンド |
| :--- | :--- | :--- | :--- | :--- |
| **Wave 1** | 直列単独: `WP-1` | `packages/agent_kernel/lib/**`、`packages/agent_kernel/test/**` | 単独稼働（同時 worker なし） | **Lv.2 `implement` leader**: 許可範囲外の差分 0 件を確認し、`dart analyze` および `dart test packages/agent_kernel/test` 合格を確認して `WP-2` へ進行 |
| **Wave 2** | 直列単独: `WP-2` | `packages/agent_runtime/lib/**`、`packages/agent_runtime/test/**`、`packages/agent_acp/lib/src/acp_syscall_catalog.dart`、`packages/agent_acp/test/acp_rpc_router_and_syscall_catalog_test.dart` | 単独稼働（同時 worker なし） | **Lv.2 `implement` leader**: 許可範囲外の差分 0 件を確認し、`dart analyze` および `dart test packages/agent_runtime/test packages/agent_acp/test/acp_rpc_router_and_syscall_catalog_test.dart` 合格を確認して `WP-3A`・`WP-3B` を起動 |
| **Wave 3 前半（並列）** | **共有作業ツリー並列**:<br/>`WP-3A` ∥ `WP-3B` | - **`WP-3A`**: `packages/agent_kanban/lib/**`、`packages/agent_kanban/test/**`<br/>- **`WP-3B`**: `misc/skills/{README.md,ao-dev-plan/SKILL.md,ao-dev-implement/SKILL.md,ao-dev-kanban/SKILL.md,ao-dev-kanban/references/templates_plan.md,ao-dev-kanban/references/templates_receipt_90.md}`、`.agent_os/skills/{README.md,ao-dev-plan/SKILL.md,ao-dev-implement/SKILL.md,ao-dev-kanban/SKILL.md,ao-dev-kanban/references/templates_plan.md,ao-dev-kanban/references/templates_receipt_90.md}`、`packages/agent_drivers/test/ao_dev_kanban_skill_audit_test.dart` | **$\text{Files}(\text{WP-3A}) \cap \text{Files}(\text{WP-3B}) = \emptyset$（重複 0 件）**<br/>双方とも `pubspec.yaml` / `pubspec.lock` / `build/*` を一切変更しないため、`dart pub get` やパッケージ解決の競合も発生しない | **Lv.2 `implement` leader（Gate G1）**: 両 worker の変更ファイル集合が上記許可範囲内かつ交差 `∅` であることを `git status` / `jj diff --summary` で照合後、`dart analyze`、`dart test packages/agent_kanban/test`、`dart test packages/agent_drivers/test/ao_dev_kanban_skill_audit_test.dart` の全件通過を確認してから `WP-3C` を起動 |
| **Wave 3 後半** | 直列単独: `WP-3C` | `packages/agent_acp/lib/**`、`packages/agent_acp/test/**`（`stage3_architecture_and_purity_test.dart` 除く）、`packages/agent_runtime/lib/src/services/{system_service,service_registry}.dart`、`packages/agent_kanban/lib/src/kanban_system_service.dart`（過渡ゲッター除去のみ） | 単独稼働（Gate G1 通過後のみ開始、同時 worker なし） | **Lv.2 `implement` leader**: `dart analyze`（全 8 パッケージ 0 件）および `dart test packages/agent_kanban/test packages/agent_acp/test/acp_rpc_router_and_syscall_catalog_test.dart packages/agent_acp/test/no_kanban_mount_and_mock_service_test.dart packages/agent_acp/test/multi_service_coexistence_test.dart packages/agent_workbench/test` 通過を確認して `WP-4A` へ進行 |
| **Wave 4 前半** | 直列単独: `WP-4A` | `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`、およびビルド生成物 `build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe` | 単独稼働（同時 worker なし） | **Lv.2 `implement` leader**: **`mise run build` → `stage3_*` テスト → `mise run check` → クリーン `PATH` 観測** の実行順序と全件合格・新 `.exe` ハッシュを確認して `WP-4B` へ進行 |
| **Wave 4 後半** | 直列単独: `WP-4B` | `docs/{architect,service_architect,ref_kernel,ref_cli,ref_app}.md` | 単独稼働（製品コード `packages/**`・スキル・`build/*.exe` の変更禁止により `WP-4A` 証跡を 100% 保持） | **Lv.2 `implement` leader**: `packages/**` 無変更を確認後、`env_manifest.md` を受け入れ対象版へ更新し、独立 `fm-dev-acceptance` へ引き渡す |

---

## 4. 要件（`REQ-01`〜`REQ-10`）および設計 ID（`D-2201`〜`D-2221`）完全トレーサビリティ表

### 4.1 要件（`REQ-01`〜`REQ-10`）→ 対応設計 ID → 担当 WP → 主要確認テスト・完了検証手段（全 10 件・漏れゼロ）

| REQ ID | 要件要約（正本: `30_requirement.md` §1） | 対応設計 ID（正本: `40_specification.md` §3/§6） | 担当 WP（`90_status.md` `WP` 列反映値） | 主要確認テスト・完了検証手段（証跡区分） |
| :--- | :--- | :--- | :--- | :--- |
| **`REQ-01`** | Ring 0 汎用 Service Call 解決契約と固定 3 syscall（コア 45→48・ACP 44→47 固定）・5 セキュリティ不変条件 | `D-2201, D-2202, D-2203, D-2204, D-2205, D-2206` | `WP-1, WP-2` | `packages/agent_kernel/test/service_ipc_gate_test.dart`、`packages/agent_runtime/test/{syscall_catalog_and_access_guard,step1_2_integration}_test.dart`、`packages/agent_acp/test/acp_rpc_router_and_syscall_catalog_test.dart`（`E1`）、Ring 0 & カタログ実装照合（`E3`） |
| **`REQ-02`** | 単一ソース `ServiceManifest` / `ServiceCommandSpec` と `ServiceRegistry`（起動時 Fail-Fast 衝突検査・同名コマンド別サービス許容・`serviceId` 昇順合成） | `D-2207, D-2208` | `WP-2, WP-3C` | `packages/agent_runtime/test/service_registry_validation_test.dart`、`packages/agent_acp/test/multi_service_coexistence_test.dart`（`E1`）、`packages/agent_runtime/lib/src/services/{service_manifest,service_registry,system_service}.dart` 実装照合（`E3`） |
| **`REQ-03`** | 3 段階 Exposure Tier・`ToolCallNormalizer`（単一 Gate 通過・Quota 単一消費・Segment 0 不変・履歴 `toolName` 保持）・`LeadingPassStreamGate` 述語化・`AcpEventMapper` 3 経路統一表示 | `D-2209, D-2210, D-2211, D-2215` | `WP-2, WP-3C` | `packages/agent_runtime/test/tool_call_normalizer_and_memory_pairing_test.dart`、`packages/agent_acp/test/{acp_rpc_router_and_syscall_catalog,acp_renewal_rpc,multi_service_coexistence}_test.dart`（`E1`）、`process_runner.dart`・`leading_pass_stream_gate.dart`・`acp_event_mapper.dart` 実装照合（`E3`） |
| **`REQ-04`** | ホスト配線の `appliedServiceIds` 冪等ガード・`resolveSessionPolicy` 競合 Fail-Closed・`ws-card-` ハードコード撤去・復元／リロード／切替時の失効再構成 | `D-2212, D-2213` | `WP-2, WP-3A, WP-3C` | `packages/agent_acp/test/{no_kanban_mount_and_mock_service,multi_service_coexistence}_test.dart`、`packages/agent_kanban/test/kanban_system_service_lifecycle_test.dart`（`E1`）、`bootstrap_config.dart`・`acp_bootstrap_wiring.dart`・`acp_server.dart` 実装照合（`E3`） |
| **`REQ-05`** | `agent_kanban` 全 7 操作の `ServiceManifest` 一本化（6 `direct` `kanban_*`＋`board_reorder` `discoverable`＋7 `legacyAliases`）・`_withKanbanScope` 撤去・既存業務ガード維持・単一パッケージ拡張実証 | `D-2214, D-2218` | `WP-3A, WP-3C` | `packages/agent_kanban/test/` 全テストスイート（`kanban_system_service_lifecycle_test.dart`, `sys_board_get_test.dart` 等の 3 経路・`board_reorder` `describe`→`call`・単一 Manifest コマンド追加実証）（`E1`）、`kanban_system_service.dart` 実装照合（`E3`） |
| **`REQ-06`** | 内蔵プロンプト（`KanbanPrompts` / セッションヒント / ランナー案内）および組み込みスキル（`misc/skills/`・`.agent_os/skills/` 全 6 ファイル）の正規名 `kanban_*` 同期 | `D-2216` | `WP-3A, WP-3B` | `packages/agent_kanban/test/{kanban_prompts,board_step_limit_resume_and_auto_review}_test.dart`、`packages/agent_drivers/test/ao_dev_kanban_skill_audit_test.dart`、`misc/skills/` vs `.agent_os/skills/` バイト一致確認（`E1`, `E3`） |
| **`REQ-07`** | 軽量テストモック 2 種による複数サービス共存・逆順 `dispose` 実証、`context inspect` / `_fm_agent_os/status` `mountedServices` 拡張、`--no-kanban`・CLI・Pure-Wire Web 互換 | `D-2217, D-2218` | `WP-2, WP-3C, WP-4A` | `packages/agent_acp/test/{multi_service_coexistence,no_kanban_mount_and_mock_service}_test.dart`、CLI 回帰＆`packages/agent_workbench/test/` 全 E2E（`E1`）、`acp_cli_client.exe context inspect [--no-kanban] [--json]` 実実行観測（`E2`） |
| **`REQ-08`** | 純粋性自動検査（`E3-1`〜`E3-6` 新正規名 `kanban_*` 追加）および共通 `ServiceManifest` 契約・JSON ラウンドトリップ自動検査 | `D-2219` | `WP-4A` | `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` 自動テスト実行（`E1`）、検査コード実装照合（`E3`） |
| **`REQ-09`** | Windows AOT 3 `.exe` 先行再ビルド（`mise run build`）と `mise run check`、SDK 除外クリーン `PATH`・`stdout` NDJSON 純粋性検証 | `D-2220` | `WP-4A` | `mise run build` → `stage3_architecture_and_purity_test.dart` → `mise run check`（`E1`）、SDK 除外クリーン `PATH` での 3 `.exe` `--help`・既定／`--no-kanban` 往復・`context inspect`・`KANBAN_READY`・NDJSON 純粋性実測（`E1`, `E2`） |
| **`REQ-10`** | 現行アーキテクチャ・リファレンス 5 文書（`docs/{architect,service_architect,ref_kernel,ref_cli,ref_app}.md`）の Step 1 As-Built 同期 | `D-2221` | `WP-4B` | 更新された現行 5 文書と確定実装・CLI 実出力・テスト結果との突合確認（Step 2〜4 予定との区分確認含む）（`E3`） |

### 4.2 安定設計 ID（`D-2201`〜`D-2221`）→ 担当 WP 完全逆引き表（全 21 件・漏れゼロ）

| 設計 ID | 設計主題（正本: `40_specification.md` §3 / 各 `42_spec_*.md`） | 導入・実装 WP | 下流接続・旧過渡撤去・統合検証 WP |
| :---: | :--- | :---: | :---: |
| `D-2201` | Ring 0 サービス IPC 純粋契約（`ServiceCommandResolver` / `ResolvedServiceCommand` / 探索レコード）と偽造不能 `SyscallRequest.invokedViaAlias` | `WP-1` | `WP-2`（`ServiceRegistry` 実装接続） |
| `D-2202` | コア固定 3 種 syscall（`sys_service_list`, `sys_service_describe`, `sys_service_call`）追加とコア 48 種・ACP 47 種固定 | `WP-2` | `WP-3C`（0/1/3 サービス構成での不変確認）, `WP-4A` |
| `D-2203` | Stage 1 外側封筒検証・宛先ロック・解決と Stage 2 `'svc:$serviceId'` スコープ自動強制（不変条件①） | `WP-1` | `WP-2`, `WP-3C` |
| `D-2204` | Stage 3 `SyscallHookContext` 構造化アクセサと `HookModifyArgs` Hook Target Lock・内側 `args` 再検証（不変条件②） | `WP-1` | `WP-3A`（`BoardLearningHooks` 利用） |
| `D-2205` | Stage 4 `allow_always` 署名 `'svc:$serviceId:$command[:$rawSig]'` 隔離（不変条件③）と `sys_request_approval` 共通正規化（不変条件④） | `WP-1`（Ring 0 機構）, `WP-2`（`KernelBootstrap` での `ToolCallNormalizer.normalize` 配線） | `WP-3C`（複数サービス同名コマンド非流用実証） |
| `D-2206` | Stage 5〜8 内側 `args` 実行・`IoPayloadCapper`・`SecretRedactor`・全終了経路 `SyscallAuditRecord` 3 フィールド出力（不変条件⑤） | `WP-1` | `WP-3A`, `WP-3C` |
| `D-2207` | 単一ソース `ServiceManifest` / `ServiceCommandSpec` 契約と `SystemService` インターフェース刷新 | `WP-2`（`ServiceManifest` 定義＋過渡 `ManifestSystemService`） | `WP-3C`（`SystemService.manifest` 本昇格＆旧 `catalogEntries` / `buildRuntimeSyscalls` / `syscallDisplayDescriptors` 完全撤去） |
| `D-2208` | `ServiceRegistry`（0..N 管理・起動時 Fail-Fast 7 検査・別サービス同名コマンド共存・`serviceId` 昇順合成・例外隔離付き逆順 `disposeAll()`） | `WP-2` | `WP-3C`（`AcpServer` マウント・逆順 `disposeAll()` 統合） |
| `D-2209` | 3 段階 Exposure Tier 投影（`direct` 辞書順・二重公開禁止）・1 行サービス索引・探索応答 Segment 2 返却による Segment 0 不変 | `WP-2` | `WP-3A`, `WP-3C` |
| `D-2210` | `ToolCallNormalizer` 単一変換（`ProcessRunner` & `WorkerIpcRouter`）・Quota 単一消費・`VirtualContextMemory` 元 `toolName` 保持 | `WP-2` | `WP-3A`, `WP-3C` |
| `D-2211` | `LeadingPassStreamGate` の `(toolName, args)` 述語化（Read-Only `[PASS]` 抑制維持・更新系即時開放・不正宛先非開放） | `WP-2` | `WP-3A`（Kanban 7 操作フラグ設定） |
| `D-2212` | `KernelBootstrapConfig.appliedServiceIds` 冪等ガード、`resolveSessionPolicy` 競合 Fail-Closed、`ownedWorkspacePrefixes` ステップ上限解決 | `WP-2`（`bootstrap_config` & `ServiceRegistry`） | `WP-3A`（Kanban 補助ヘルパ切替）, `WP-3C`（`AcpBootstrapWiring` マーカー判定＆`ws-card-` 分岐撤去・`AcpServer` 競合検出） |
| `D-2213` | スナップショット復元・`/reload`・`workspace_switch` 時の現行マウント構成＆CSpace ベース再構築と失効拒否契約 | `WP-2`（`KernelBootstrap.reloadContext` & コンパイラ再構築） | `WP-3C`（`session/resume`・`workspace_switch`・サービス解除後失効拒否テスト） |
| `D-2214` | `KanbanSystemService` 単一 `ServiceManifest(serviceId: 'kanban', version: '1.0.0')` 全 7 操作統合、`_withKanbanScope` 撤去、`BoardLearningHooks` 封筒対応 | `WP-3A` | `WP-3C`（過渡 `syscallDisplayDescriptors` 除去完了） |
| `D-2215` | `kAcpSyscallCatalog` 47 種化と `AcpEventMapper` における 3 経路 `(serviceId, command, innerArgs)` 統一表示解決 | `WP-2`（`kAcpSyscallCatalog` 44→47） | `WP-3C`（`AcpEventMapper` `ToolCallNormalizer` 配線＆3 経路表示一致検証） |
| `D-2216` | 内蔵プロンプト（`KanbanPrompts`・ヒント・ランナー案内）および組み込みスキル（`{misc,.agent_os}/skills/` 全 6 ファイル）の正規名同期 | `WP-3A`（Dart 内蔵プロンプト）, `WP-3B`（スキル全 6 ファイル＆ミラー同期） | `WP-4A`（`mise run check` 全体回帰） |
| `D-2217` | `context inspect` / `_fm_agent_os/status` の `mountedServices` 診断拡張、および `--no-kanban`・CLI・Pure-Wire Web 互換維持 | `WP-2`（`ContextInspectionReport.mountedServices`） | `WP-3C`（`ContextInspectFormatter`・`status` RPC・`--no-kanban`・Web E2E）, `WP-4A`（実 `.exe` `context inspect` 観測） |
| `D-2218` | 軽量モック 2 種（`MockNotesService`＋`MockSilentTelemetryService`）共存・逆順 `dispose`・単一パッケージ拡張実証・既存テスト期待値更新 | `WP-3A`（Kanban テスト＆単一拡張実証）, `WP-3B`（スキル監査テスト）, `WP-3C`（`multi_service_coexistence_test.dart`＆ACP 既存テスト更新） | `WP-4A`（全 8 パッケージテスト一括実行） |
| `D-2219` | `stage3_architecture_and_purity_test.dart` の `E3-6` 拡張（`kanban_*` 禁止追加）と共通 `ServiceManifest` 契約・JSON ラウンドトリップ検査 | `WP-4A` | `WP-4A` |
| `D-2220` | `mise run build`（先行 3 `.exe` 再ビルド）→ `mise run check` → SDK 除外クリーン `PATH`・`stdout` NDJSON 純粋性実機検証 | `WP-4A` | `WP-4A` |
| `D-2221` | 現行アーキテクチャ・リファレンス 5 文書（`docs/{architect,service_architect,ref_kernel,ref_cli,ref_app}.md`）の As-Built 同期 | `WP-4B` | `WP-4B` |

---

## 5. 各ワークパッケージ詳細定義

### WP-1: Ring 0 汎用サービス IPC 純粋解決契約と `SyscallGate` 5 セキュリティ不変条件の実装

- **WP-ID / 目的 / 対応REQ**: `WP-1` / Ring 0 TCB（`packages/agent_kernel`）に特定サービス・LLM・ACP 非依存のサービス IPC 解決契約と Stage 1〜8 の 5 セキュリティ不変条件（不変条件①〜⑤）を非破壊導入する（担当役: `fm-dev-develop`） / `REQ-01`
- **必要な入力・参照版**:
  - 基準ソース版 Git `HEAD` `53b2e3aea3049b26c69a3b444b6eb6a095aa86aa`
  - [40_specification.md](./40_specification.md) §4.2, §5
  - [42_spec_ring0_service_ipc_and_gate.md](./42_spec_ring0_service_ipc_and_gate.md) §2 (`[D-2201]`), §4 (`[D-2203]`), §5 (`[D-2204]`), §6 (`[D-2205]`), §7 (`[D-2206]`), §8, §9
- **変更する範囲と維持する振る舞い**:
  - 編集許可範囲（`packages/agent_kernel/**` のみ）:
    - 新規作成: `packages/agent_kernel/lib/src/service_ipc_contracts.dart`, `packages/agent_kernel/test/service_ipc_gate_test.dart`
    - 更新: `packages/agent_kernel/lib/agent_kernel.dart`, `packages/agent_kernel/lib/src/{syscall_contracts,syscall_gate,syscall_policy_pipeline,syscall_hook,approval_ticket_syscalls,audit_logger}.dart`
  - 維持する振る舞い:
    - `packages/agent_kernel` の純粋 TCB 境界（`vfs_namespace.dart` 単一箇所を除く `dart:io` 非依存・上位パッケージ非依存・個別サービス名ハードコードゼロ：`E3-1`）を厳守する。
    - 追加するコンストラクタ引数（`serviceCommandResolver`, `approvalTargetNormalizer`, `targetNormalizer`, `invokedViaAlias`, `serviceId`, `serviceCommand`）はすべてオプショナル既定値 `null` とし、既存の全コア syscall 評価および下流 7 パッケージのコンパイル・既存テストを無変更で 100% 維持する。
- **作る成果**:
  1. `[D-2201]` に従う `service_ipc_contracts.dart`（`kSysServiceListName`, `kSysServiceDescribeName`, `kSysServiceCallName`, `ServiceSummaryRecord`, `ServiceCommandOverviewRecord`, `ServiceCommandDetailRecord`, `ServiceDescriptionRecord`, `ResolvedServiceCommand`, `ServiceCommandResolver`）の実装・バレル公開と、`SyscallRequest.invokedViaAlias` 不変フィールド追加。
  2. `[D-2203]` に従う `SyscallGate` / `SyscallPolicyPipeline` への `ServiceCommandResolver? serviceCommandResolver` 注入、`sys_service_call` の Stage 1 外側封筒検証・宛先ロック・`resolveCommand` 解決（不可視／未知時は候補名非漏洩の `ENOENT: SERVICE_COMMAND_NOT_AVAILABLE`）・内側 `args` 検証／正規化、および Stage 2 `'svc:$lockedService'` 自動強制（不保持時は `EPERM: CAPABILITY_DENIED`・`AuditDecision.deniedByPolicy`）。
  3. `[D-2204]` に従う `SyscallHookContext` への `serviceId` / `serviceCommand` / `serviceInnerArgs` 追加と、Stage 3 `HookModifyArgs` における Hook Target Lock（宛先変更時は `EPERM: HOOK_TARGET_MUTATION_FORBIDDEN`・`AuditDecision.hookBlocked` で即時拒否、内側 `args` 変更時は Quota 二重加算なしでロック済み `ResolvedServiceCommand` の Stage 1/2 を再検証）。
  4. `[D-2205]` に従う Stage 4 `RingDecision.askUser` 時の `'svc:$lockedService:$lockedCommand[:$rawSignature]'` 承認署名強制プレフィックス化、`ApprovalTicketSyscallHandler`（`sys_request_approval`）への `ApprovalTargetNormalizer? targetNormalizer` 追加による共通正規化・ワンタイム `ApprovalGrant` 束縛、および `SyscallGate` コンストラクタへの `ApprovalTargetNormalizer? approvalTargetNormalizer` 追加と内部 `ApprovalTicketSyscallHandler.execute` 呼び出しへの転送。
  5. `[D-2206]` に従う Stage 5〜8 の内側 `args` ハンドラ実行・`resolved.applyIoCap` / `cappedTextFields` 適用・`SyscallAuditRecord` への `serviceId` / `serviceCommand` / `invokedViaAlias` 追加（非 `null` 時のみ JSON 出力・全終了経路で `SecretRedactor` 適用出力）。
  6. `[D-2201]`〜`[D-2206]`（[42_spec_ring0_service_ipc_and_gate.md](./42_spec_ring0_service_ipc_and_gate.md) §9 の全 6 観点）を網羅検証する `packages/agent_kernel/test/service_ipc_gate_test.dart`。
- **開始条件・依存**: なし（実装工程開始と同時に着手可能）。
- **完了条件・確認方法**:
  - Workspace ルートでの `dart analyze` が全 8 パッケージでエラー・警告 0 件であること（`E1`）。
  - `dart test packages/agent_kernel/test` が新規 `service_ipc_gate_test.dart` を含め全件合格すること（`E1`）。
- **統合先・後続への引き渡し**: Lv.2 `implement` leader が許可範囲外の変更ゼロと確認結果を確認し、`WP-2` へ引き渡す。
- **未実施・未解決**: なし。

---

### WP-2: `ServiceManifest`・`ServiceRegistry`・コア 48 syscall・`ToolCallNormalizer`・`LeadingPassStreamGate` 述語化・`appliedServiceIds` 基盤構築

- **WP-ID / 目的 / 対応REQ**: `WP-2` / `packages/agent_runtime` に単一ソース `ServiceManifest` / `ServiceRegistry`、コア固定 3 種サービス IPC syscall（コア 48 種・ACP 47 種同時整合）、3 段階 Exposure Tier、`ToolCallNormalizer`、`LeadingPassStreamGate` 述語化、`appliedServiceIds` 冪等基盤、`ContextInspectionReport.mountedServices` を構築する（担当役: `fm-dev-develop`） / `REQ-01`, `REQ-02`, `REQ-03`, `REQ-04`, `REQ-07`
- **必要な入力・参照版**:
  - `WP-1` 完了済み作業ツリー
  - [42_spec_ring0_service_ipc_and_gate.md](./42_spec_ring0_service_ipc_and_gate.md) §3 (`[D-2202]`), §6.2 (`[D-2205]` `targetNormalizer` 配線)
  - [42_spec_manifest_registry_and_runtime.md](./42_spec_manifest_registry_and_runtime.md) §2〜§9 (`[D-2207]`〜`[D-2213]`)
  - [42_spec_kanban_migration_acp_and_verification.md](./42_spec_kanban_migration_acp_and_verification.md) §2.1 (`[D-2215]` `kAcpSyscallCatalog` 47 種化), §4.1 (`[D-2217]` `ContextInspectionReport.toJson()` スキーマ)
- **変更する範囲と維持する振る舞い**:
  - 編集許可範囲:
    - 新規作成: `packages/agent_runtime/lib/src/services/{service_manifest,service_registry,tool_call_normalizer}.dart`, `packages/agent_runtime/lib/src/syscalls/service_ipc_syscall_descriptors.dart`, `packages/agent_runtime/test/{service_registry_validation,tool_call_normalizer_and_memory_pairing}_test.dart`
    - 更新: `packages/agent_runtime/lib/agent_runtime.dart`, `packages/agent_runtime/lib/src/services/system_service.dart`, `packages/agent_runtime/lib/src/syscalls/{syscall_catalog,syscall_access_guard}.dart`, `packages/agent_runtime/lib/src/{kernel_bootstrap,process_runner,context_inspection_service}.dart`, `packages/agent_runtime/lib/src/bootstrap/{bootstrap_config,session_context_compiler}.dart`, `packages/agent_runtime/lib/src/runner/leading_pass_stream_gate.dart`, `packages/agent_runtime/lib/src/worker/worker_ipc_router.dart`, `packages/agent_runtime/lib/src/prompts/agent_prompts.dart`, `packages/agent_runtime/test/{syscall_catalog_and_access_guard,step1_2_integration}_test.dart`
    - コア 48 / ACP 47 同時整合用（2 ファイルのみ）: `packages/agent_acp/lib/src/acp_syscall_catalog.dart`, `packages/agent_acp/test/acp_rpc_router_and_syscall_catalog_test.dart`（コア件数 `45→48` / `44→47` 更新のみ；Kanban 記述子検証部は `WP-3C` まで維持）
  - 維持する振る舞い（§1.2 過渡境界の厳守）:
    - 下流の `KanbanSystemService`（`WP-3A` で切替）および `agent_acp` テストモック（`WP-3C` で切替）が未切替の段階で `dart analyze` を一切壊さないよう、`system_service.dart` には過渡サブインターフェース `abstract interface class ManifestSystemService implements SystemService { ServiceManifest get manifest; }` を定義し、`SystemService` 既存の `serviceId`・`syscallDisplayDescriptors`・`ServiceSessionContribution.catalogEntries`・`buildRuntimeSyscalls` および `KernelBootstrapConfig` の低レベル拡張フィールドは `WP-3C` まで非破壊で併存させる。
    - `sys_shared_board_*` 3 種は Step 1 スコープ合意どおりコア 48 種の一部として現行どおり維持する。
- **作る成果**:
  1. `[D-2207]` に従う `ServiceExposureTier`, `ServiceCommandEffect`, `ServiceCommandBindingContext`, `ServiceCommandSpec`, `ServiceManifest`（`toManifestSchemaJson()` 含む）の実装・公開と、`system_service.dart` への過渡 `ManifestSystemService` 追加。
  2. `[D-2208]` に従う `ServiceRegistry`（`ServiceCommandResolver` 実装、0..N 登録、§3.2 全 7 項目の起動時 Fail-Fast 検証、別サービス間同名コマンド許容、`serviceId` 昇順でのセッション寄与・VFS サブパス・プロンプト合成、`resolveSessionPolicy` の複数非 `null` 競合 `StateError('SESSION_POLICY_CONFLICT: ...')` 検出、例外隔離付きマウント逆順 `disposeAll()`）。
  3. `[D-2202]`・`[D-2215]` §2.1 に従う `service_ipc_syscall_descriptors.dart`（`sys_service_list`, `sys_service_describe`, `sys_service_call`；`minStage: 1` 全 Stage 共通公開、実在しない `allowedInRetrospective` は非指定）、`SyscallCatalog.coreEntries` 48 種化（`SyscallAccessGuard.defaultSyscallRequiredRights` `43→46` 件・Stage 1 既定公開ツール `14→17` 種）、`acp_syscall_catalog.dart` 47 種化、および `syscall_catalog_and_access_guard_test.dart`（`defaultSyscallRequiredRights` `43→46`、Stage 1 `14→17`、`consultExcludedNames` 整合）・`step1_2_integration_test.dart`（Stage 1 固定ツール一覧 `14→17` 種・辞書順）・`acp_rpc_router_and_syscall_catalog_test.dart`（コア件数部）の更新。
  4. `[D-2209]`・`[D-2210]`・`[D-2211]` に従う 3 段階 Exposure Tier 投影（Stage 1 高速経路を含む `SessionContextCompiler.buildLeadToolSchemas` 全経路でのツール名辞書順ソート保証・`legacyAliases` 非展開・可視 ≥ 1 件サービスの Segment 0 末尾 1 行サービス索引・探索応答 Segment 2 返却による Segment 0 完全不変）、`ToolCallNormalizer`、`ProcessRunner`・`WorkerIpcRouter`・`KernelBootstrap`（`late final KernelBootstrap bootstrap` クロージャ捕獲による `ServiceCommandBindingContext` 遅延束縛、`SyscallGate(approvalTargetNormalizer: toolCallNormalizer?.normalize)` 配線、`_serviceRegistry` / `toolCallNormalizer` フィールド保持）への単一変換配線、`VirtualContextMemory` の元 `toolName` / `canonicalCallId` 保持、および `LeadingPassStreamGate` の `(toolName, args)` 述語化。
  5. `[D-2212]`・`[D-2213]`・`[D-2217]` §4.1 に従う `KernelBootstrapConfig` への `appliedServiceIds`・`serviceRegistry` 追加（`copyWith` 保持、`deriveChildSession` での `inheritsServiceContributions` 分岐厳守による Stage 1 隔離子セッション `personaConsult` / `retrospective` への `serviceRegistry` 非継承、`reloadContext` 再構築時の現行マウント・CSpace 基準再構成）と、`ContextInspectionService.inspect(ContextInspectionRequest)`（`ServiceRegistry(request.services)` 構築へ一本化）および `ContextInspectionService.inspectBootstrap(KernelBootstrap)`（`bootstrap` 保持の `ServiceRegistry` と `bootstrap.pcb.cspace` 参照）両経路での `mountedServices` 出力実装。
  6. [42_spec_manifest_registry_and_runtime.md](./42_spec_manifest_registry_and_runtime.md) §9 (1)(2) を網羅する `service_registry_validation_test.dart` および `tool_call_normalizer_and_memory_pairing_test.dart`。
- **開始条件・依存**: `WP-1` の完了・照合済み。
- **完了条件・確認方法**:
  - Workspace ルートでの `dart analyze` が全 8 パッケージでエラー・警告 0 件であること（`E1`）。
  - `dart test packages/agent_runtime/test packages/agent_acp/test/acp_rpc_router_and_syscall_catalog_test.dart` が新規 2 テストおよび更新済み `step1_2_integration_test.dart`・`syscall_catalog_and_access_guard_test.dart` を含め全件合格すること（`E1`）。
- **統合先・後続への引き渡し**: Lv.2 `implement` leader が確認後、共有作業ツリー上で排他並列可能な `WP-3A` と `WP-3B` を起動する。
- **未実施・未解決**: なし。

---

### WP-3A: `agent_kanban` 全 7 操作の単一 `ServiceManifest` 移行・`_withKanbanScope` 撤去・`BoardLearningHooks` 封筒対応・内蔵プロンプト正規名化

- **WP-ID / 目的 / 対応REQ**: `WP-3A` / `packages/agent_kanban` の全 7 操作を単一 `ServiceManifest(serviceId: 'kanban', version: '1.0.0')` に一本化して `_withKanbanScope()` 等の重複・名前分岐負債を撤去し、`BoardLearningHooks` 封筒対応・内蔵プロンプト正規名 `kanban_*` 化・単一パッケージ拡張実証を完了する（担当役: `fm-dev-develop`） / `REQ-04`, `REQ-05`, `REQ-06`
- **必要な入力・参照版**:
  - `WP-2` 完了済み作業ツリー
  - [42_spec_manifest_registry_and_runtime.md](./42_spec_manifest_registry_and_runtime.md) §7.1 (`[D-2212]` 補助ヘルパのマーカー判定撤去)
  - [42_spec_kanban_migration_acp_and_verification.md](./42_spec_kanban_migration_acp_and_verification.md) §1 (`[D-2214]`), §3.1 (`[D-2216]` Dart 内蔵プロンプト・ランナー案内), §5.1 (3) (`[REQ-05.4]` 単一パッケージ拡張実証), §5.2 (`agent_kanban/test/` 更新対象)
- **変更する範囲と維持する振る舞い**:
  - 編集許可範囲（`packages/agent_kanban/**` のみ — `WP-3B` と完全排他）:
    - `packages/agent_kanban/lib/src/kanban_system_service.dart`
    - `packages/agent_kanban/lib/src/syscalls/{board_syscall_descriptors,persona_board_syscalls}.dart`
    - `packages/agent_kanban/lib/src/ledger/stacked_task_manager.dart`
    - `packages/agent_kanban/lib/src/learning/board_learning_hooks.dart`
    - `packages/agent_kanban/lib/src/prompts/kanban_prompts.dart`
    - `packages/agent_kanban/lib/src/runner/{board_card_session_binder,task_bound_turn_runner,board_review_runner}.dart`
    - `packages/agent_kanban/test/**`（[42_spec_kanban §5.2](./42_spec_kanban_migration_acp_and_verification.md) の影響対象 全 11 ファイル：`kanban_system_service_lifecycle_test.dart`, `sys_board_get_test.dart`, `kanban_prompts_test.dart`, `board_step_limit_resume_and_auto_review_test.dart`, `segregation_of_duties_test.dart`, `kanban_reasoning_effort_test.dart`, `persona_syscalls_and_event_bus_test.dart`, `stacked_task_manager_actions_test.dart`, `kanban_ledger_and_chat_bridge_test.dart`, `board_transition_pipeline_and_approval_audit_test.dart`, `persona_board_syscalls_dependencies_test.dart`）
  - 維持する振る舞い:
    - Ring 3 拒否（`RING3_SYSCALL_DENIED`）、相談セッション拒否（`CONSULT_SESSION_READ_ONLY` / `CONSULT_MUTATION_DENIED`）、Bot Mode / Task Phase 制約、職務分掌（`SEGREGATION_OF_DUTIES_VIOLATION`）、`dependsOnCardIds` 先行依存ゲート、`BoardMainlineIntegrator`、`PlanStatusMainlineFinalizer`、承認付き `board_plan_squash`、`StackedTaskManager` 全 7 アクション、Plane 2 RPC 20 種（`board_*` 15 種・`stack_*` 5 種）＋`board_event`、永続 `card.md` / `.json` 互換を 100% 維持する（`[REQ-05.3]`）。
    - 未切替の `packages/agent_acp/**`（`WP-3C` で更新）での `dart analyze` エラー 0 件を保つため、`KanbanSystemService` は `ManifestSystemService` を実装し、`WP-3C` で `SystemService.syscallDisplayDescriptors` が削除されるまでの過渡措置として `syscallDisplayDescriptors` ゲッターのみ `manifest.commands` からの薄い導出として残す（個別 `SyscallCatalogEntry`・`buildRuntimeSyscalls`・`_withKanbanScope` は本 WP で完全撤去する）。
- **作る成果**:
  1. `[D-2214]` §1.1〜§1.2 に従う `KanbanSystemService.manifest`（`serviceId: 'kanban'`, `version: '1.0.0'`, 所有プレフィックス, Bot Home VFS サブパス, RPC 宣言、および 6 `direct` `kanban_*`＋`board_reorder` `discoverable`＋全 7 旧名 `legacyAliases`＋全 7 `example`）への一本化。
  2. `[D-2214]` §1.3・`[D-2212]` §7.1 (2)(3) に従う `_withKanbanScope()`・`buildCatalogEntries()`・`_buildRuntimeSyscalls()`・元定義側の `CapRight.vcsTx` / `CapRight.llmInfer` 仮設定の完全撤去、`persona_board_syscalls.dart`（旧 `buildPersonaBoardToolSchemas` 等）および `StackedTaskManager` コマンド定義の正規 `ServiceCommandSpec` 内部ビルダへの一本化、`KanbanSystemService.applyContributionToConfig` / `BoardCardSessionBinder.attachCardRuntimeToConfig` の 2 モード冪等契約（`base.serviceRegistry == null` 時はスタンドアロン `ServiceRegistry` を構築・設定、`base.serviceRegistry != null` 時は共存他サービスを含む既存 `serviceRegistry` を非上書きで保持しつつ `appliedServiceIds` 冪等適用＋カード固有 `customWorkingCopySyncForPcb` 補完のみ実施）、および `BoardLearningHooks`（`CardImplementationTrackerHook` 等）の `sys_service_call` 封筒対応。
  3. `[D-2216]` §3.1 に従う `KanbanPrompts`、`KanbanSystemService` ヒント定数（`kStage3TaskStackBullet`, `kPostWorkerHint`, `kGroupChatHint`）、`TaskBoundTurnRunner`、`BoardReviewRunner` の正規名 `kanban_*`（および `board_reorder` の `sys_service_describe` → `sys_service_call` 案内）への同期。
  4. `[D-2218]` §5.1 (3)・§5.2 に従う `packages/agent_kanban/test/` 影響全 11 スイート更新（6 `direct` `kanban_*` 実行、`board_reorder` の `sys_service_describe` → `sys_service_call` 実行、全 7 `legacyAliases` 互換と `invokedViaAlias` 監査出力、直接 `syscallGate.invoke` 4 ファイルの `sys_service_call` 封筒／`toolCallNormalizer` 経由化、旧仮権限／旧スキーマビルダ 3 ファイルの `ServiceManifest` 正規契約検証化、およびコアパッケージ無編集での Manifest 1 コマンド追加動作実証）。
- **開始条件・依存**: `WP-2` の完了・照合済み（共有作業ツリー上で `WP-3B` と同時並列実行可能）。
- **完了条件・確認方法**:
  - Workspace ルートでの `dart analyze` が全 8 パッケージでエラー・警告 0 件であること（`E1`）。
  - `dart test packages/agent_kanban/test` が全件合格すること（`E1`）。
  - `packages/agent_kanban/lib/**` 内に `_withKanbanScope` が残存していないこと（`E3`）。
- **統合先・後続への引き渡し**: Wave 3 合流ゲート **Gate G1**（Lv.2 `implement` leader）にて `WP-3B` と合流照合し、`WP-3C` へ引き渡す。
- **未実施・未解決**: なし。

---

### WP-3B: 組み込みスキル（`misc/skills/`・`.agent_os/skills/` 全 6 ファイル）の正規名 `kanban_*` 一括同期とスキル監査テスト検証

- **WP-ID / 目的 / 対応REQ**: `WP-3B` / Git 追跡下の組み込みスキル正本 `misc/skills/` 全 6 ファイルおよびローカルミラー `.agent_os/skills/` 全 6 ファイルを正規名 `kanban_*` へ同期し、既存の 1 行ミラー差分も含めて完全一致させたうえでスキル監査テストを通過させる（担当役: `fm-dev-develop`） / `REQ-06`
- **必要な入力・参照版**:
  - `WP-2` 完了済み作業ツリー
  - [20_app_requirement.md](./20_app_requirement.md) §2.1, §2.2
  - [42_spec_kanban_migration_acp_and_verification.md](./42_spec_kanban_migration_acp_and_verification.md) §3.2 (`[D-2216]`), §5.2 (`ao_dev_kanban_skill_audit_test.dart`)
- **変更する範囲と維持する振る舞い**:
  - 編集許可範囲（`WP-3A` と完全排他）:
    - `misc/skills/README.md`, `.agent_os/skills/README.md`
    - `misc/skills/ao-dev-plan/SKILL.md`, `.agent_os/skills/ao-dev-plan/SKILL.md`
    - `misc/skills/ao-dev-implement/SKILL.md`, `.agent_os/skills/ao-dev-implement/SKILL.md`
    - `misc/skills/ao-dev-kanban/SKILL.md`, `.agent_os/skills/ao-dev-kanban/SKILL.md`
    - `misc/skills/ao-dev-kanban/references/templates_plan.md`, `.agent_os/skills/ao-dev-kanban/references/templates_plan.md`
    - `misc/skills/ao-dev-kanban/references/templates_receipt_90.md`, `.agent_os/skills/ao-dev-kanban/references/templates_receipt_90.md`
    - `packages/agent_drivers/test/ao_dev_kanban_skill_audit_test.dart`
  - 維持する振る舞い:
    - 各スキルの YAML フロントマター（`required_capabilities: [read, vcsRead]` 等）、外部 URL ゼロ、環境依存禁止語ゼロ、相対リンク整合を 100% 維持する（`[REQ-06.4]`）。
- **作る成果**:
  1. `[D-2216]` §3.2 の項目 1〜5 に従う対象ファイルの正規名更新（`README.md`, `ao-dev-plan/SKILL.md`, `ao-dev-implement/SKILL.md`, `ao-dev-kanban/SKILL.md` における `sys_dispatch_card` / `sys_board_list` / `sys_board_get` / `sys_board_update` / `sys_board_transition` / `sys_task_stack` → `kanban_*` および `board_reorder` の `sys_service_call(service: "kanban", command: "board_reorder", args: ...)` 案内化、ならびに `ao-dev-kanban/references/templates_plan.md` における `sys_dispatch_card` / `sys_board_list` / `sys_board_update` → `kanban_*` 更新）と、項目 6 `ao-dev-kanban/references/templates_receipt_90.md` における旧 Kanban ツール名出現 0 件確認。
  2. `misc/skills/` と `.agent_os/skills/` 全 6 ペアのバイト単位完全一致同期（既存の `ao-dev-kanban/SKILL.md` 1 行差分を含む不一致 0 件化・`templates_receipt_90.md` の両ミラー完全一致維持）。
  3. `[D-2218]` §5.2 に従う `packages/agent_drivers/test/ao_dev_kanban_skill_audit_test.dart` の正規名アサーション・ミラー一致確認の更新と全件合格。
- **開始条件・依存**: `WP-2` の完了・照合済み（共有作業ツリー上で `WP-3A` と同時並列実行可能）。
- **完了条件・確認方法**:
  - Workspace ルートでの `dart analyze` が全 8 パッケージでエラー・警告 0 件であること（`E1`）。
  - `dart test packages/agent_drivers/test/ao_dev_kanban_skill_audit_test.dart` が全件合格すること（`E1`）。
  - `misc/skills/` と `.agent_os/skills/` のハッシュ比較で内容不一致が 0 件であること（`E1`, `E3`）。
- **統合先・後続への引き渡し**: Wave 3 合流ゲート **Gate G1**（Lv.2 `implement` leader）にて `WP-3A` と合流照合し、`WP-3C` へ引き渡す。
- **未実施・未解決**: なし。

---

### WP-3C: `agent_acp` ホスト配線・`AcpEventMapper` 3 経路統一表示・診断 `mountedServices`・軽量モック 2 種共存テストと旧 `SystemService` 過渡 API 完全撤去

- **WP-ID / 目的 / 対応REQ**: `WP-3C` / `packages/agent_acp` を `ServiceRegistry`・`appliedServiceIds`・`ToolCallNormalizer`・`mountedServices` 診断へ完全移行して軽量モック 2 種共存テストを新設するとともに、下流切替完了に伴い `SystemService.manifest` 本昇格と旧過渡 API（`ManifestSystemService` / `catalogEntries` / `buildRuntimeSyscalls` / `syscallDisplayDescriptors`）の完全撤去を完遂する（担当役: `fm-dev-develop`） / `REQ-02`, `REQ-03`, `REQ-04`, `REQ-05`, `REQ-07`
- **必要な入力・参照版**:
  - Gate G1（`WP-3A` および `WP-3B` 合流・確認済み作業ツリー）
  - [42_spec_manifest_registry_and_runtime.md](./42_spec_manifest_registry_and_runtime.md) §2.2 (`[D-2207]` 旧二重管理撤去), §3.3 (`[D-2208]` 逆順 `disposeAll`), §7 (`[D-2212]`), §8 (`[D-2213]`), §9 (3)
  - [42_spec_kanban_migration_acp_and_verification.md](./42_spec_kanban_migration_acp_and_verification.md) §2.2 (`[D-2215]`), §4 (`[D-2217]`), §5 (`[D-2218]`)
- **変更する範囲と維持する振る舞い**:
  - 編集許可範囲（Gate G1 後の単独直列稼働）:
    - 新規作成: `packages/agent_acp/test/multi_service_coexistence_test.dart`
    - 更新（`agent_acp`、`stage3_architecture_and_purity_test.dart` を除く）: `packages/agent_acp/lib/src/{acp_server,acp_event_mapper}.dart`, `packages/agent_acp/lib/src/server/{acp_bootstrap_wiring,session_process_rpc_handlers,acp_runtime_container}.dart`（および関連サーバー配線ファイル）, `packages/agent_acp/lib/src/cli/context_inspect_formatter.dart`, `packages/agent_acp/test/{acp_rpc_router_and_syscall_catalog,acp_renewal_rpc,no_kanban_mount_and_mock_service}_test.dart`（および旧名／記述子直参照を持つ既存 ACP テスト）
    - 旧過渡 API 完全撤去（3 ファイル）: `packages/agent_runtime/lib/src/services/{system_service,service_registry}.dart`, `packages/agent_kanban/lib/src/kanban_system_service.dart`
  - 維持する振る舞い:
    - 既定起動時の CLI `/kanban`（14 サブコマンド）・`/stack`（4 サブコマンド）、`acp_kanban_app`（Pure-Wire `packages/agent_workbench` 全 20 RPC・`board_event`・`taskId` 付きコア RPC）、`_fm_agent_os/status` の既存 `board` 互換キー、および `--no-kanban` 時の `-32601` / `-32602`（`TASK_SERVICE_NOT_MOUNTED`）Fail-Closed 契約を 100% 維持する（`[REQ-07.2b]`, `[REQ-07.3]`）。
- **作る成果**:
  1. `[D-2207]` §2.2 に従う `SystemService.manifest` 必須プロパティ昇格（`String get serviceId => manifest.serviceId;` 導出）と、過渡 `ManifestSystemService`・`ServiceSessionContribution.catalogEntries`・`ServiceSessionContribution.buildRuntimeSyscalls`・`SystemService.syscallDisplayDescriptors`・`ServiceSyscallDisplayDescriptor`・`KanbanSystemService` 過渡ゲッターの完全撤去。
  2. `[D-2208]`・`[D-2212]`・`[D-2213]` に従う `AcpServer` / `AcpBootstrapWiring` の `ServiceRegistry` 統合、マーカー有無ヒューリスティックおよび `wsName.startsWith('ws-card-')` ハードコード分岐の完全撤去、`appliedServiceIds` 冪等適用、`resolveSessionPolicy` 競合 Fail-Closed、`dispose()` での例外隔離付き逆順 `disposeAll()`＋監査ログ `flush()` 完遂、および `session/resume`・`/reload`・`workspace_switch` における現行マウント＆CSpace 基準再構築。
  3. `[D-2215]` §2.2 に従う `AcpEventMapper` への `ToolCallNormalizer` 配線（`direct`・`legacyAliases`・`sys_service_call` 3 経路すべてで `(serviceId, command, innerArgs)` の同一 `kind`・タイトル・結果コンテンツを解決するとともに、Stage 3/6 `AcpSyscallObserverHook` の `recordBeforeSyscall` / `recordAfterSyscall` で `context.serviceId != null` 時に正規化済み内側引数 `context.serviceInnerArgs` を保持して完了通知 `_buildToolResultContent` の外側封筒誤認を防ぎ、`_resolveAuditDecision` で `'HOOK_TARGET_MUTATION_FORBIDDEN'` を `'HOOK_BLOCKED'` として分類）。
  4. `[D-2217]` に従う `ContextInspectFormatter.formatText` および `SessionProcessRpcHandlers`（`_fm_agent_os/status` デーモン全体／セッション指定の双方）への `mountedServices` 出力追加。
  5. `[D-2218]` §5.1・§5.2 に従う `packages/agent_acp/test/multi_service_coexistence_test.dart`（第 2 サービス `MockNotesService`［同名 `board_get` / `board_reorder` 保持］＋第 3 サービス `MockSilentTelemetryService`［可視 0 件 `hidden` のみ＋`dispose` 例外隔離検証］と `KanbanSystemService` の 0/1/3 サービス構成共存・コア 48 種不変・権限／承認／チケット／ACP 表示／監査の完全非混線・冪等性・復元失効拒否の総合実証）および既存 `no_kanban_mount_and_mock_service_test.dart`・`acp_rpc_router_and_syscall_catalog_test.dart`・`acp_renewal_rpc_test.dart` の更新。
- **開始条件・依存**: Gate G1（`WP-3A`・`WP-3B` の双方完了・合流確認済み）。
- **完了条件・確認方法**:
  - Workspace ルートでの `dart analyze` が全 8 パッケージでエラー・警告 0 件であること（`E1`）。
  - `dart test packages/agent_runtime/test packages/agent_kanban/test packages/agent_workbench/test` および `packages/agent_acp/test`（`stage3_architecture_and_purity_test.dart` を除く全件）が全件合格すること（`E1`）。
  - リポジトリ全体（`packages/**`）に `ServiceSyscallDisplayDescriptor`・`syscallDisplayDescriptors`・`_withKanbanScope`・`hasContributionMarkers`・`startsWith('ws-card-')` が残存していないこと（`E3`）。
- **統合先・後続への引き渡し**: Lv.2 `implement` leader が確認後、最終検証 Wave 4 の `WP-4A` へ引き渡す。
- **未実施・未解決**: なし。

---

### WP-4A: 純粋性検査 `E3-6` 拡張・`ServiceManifest` 契約／JSON 往復検査・Windows AOT 3 `.exe` 先行再ビルド＆クリーン `PATH` 最終統合検証

- **WP-ID / 目的 / 対応REQ**: `WP-4A` / `stage3_architecture_and_purity_test.dart` に `E3-6` 新正規名逆依存遮断と共通 `ServiceManifest` 契約・JSON ラウンドトリップ検査を追加し、**先行 AOT 3 `.exe` 再ビルド（`mise run build`）→ `stage3_*` 単体検査 → `mise run check` 全 8 パッケージ一括検証 → SDK 除外クリーン `PATH` 実プロセス追加観測** を完遂する（担当役: `fm-dev-develop` または `fm-dev-tester`） / `REQ-08`, `REQ-09`（および `REQ-01`〜`REQ-07` 全体統合回帰）
- **必要な入力・参照版**:
  - `WP-3C` 完了済み作業ツリー
  - [30_requirement.md](./30_requirement.md) §1 (`REQ-08`, `REQ-09`), §2, §4
  - [42_spec_kanban_migration_acp_and_verification.md](./42_spec_kanban_migration_acp_and_verification.md) §6 (`[D-2219]`), §7 (`[D-2220]`)
- **変更する範囲と維持する振る舞い**:
  - 編集許可範囲:
    - `packages/agent_acp/test/stage3_architecture_and_purity_test.dart`
    - `mise run build` による再生成バイナリ: `build/agent_os_daemon.exe`, `build/acp_cli_client.exe`, `build/acp_kanban_app.exe`
  - 維持する振る舞い:
    - 既存の `E3-1`〜`E3-6` 純粋性検査条件を 1 件も緩和・削除しない。
    - `stage3_architecture_and_purity_test.dart` が `build/*.exe` を起動検査するため、古い `.exe` を誤検査しないよう **必ず `mise run build` を先に実行してから** `stage3_architecture_and_purity_test.dart` および `mise run check` を実行する（`[D-2220]` 順序厳守）。
- **作る成果**:
  1. `[D-2219]` (1) に従う `E3-6`（コア 5 パッケージ＋`agent_workbench` カンバン非依存検査）の禁止識別子パターンへの新正規名 `kanban_board_`, `kanban_dispatch_card`, `kanban_task_stack` 追加。
  2. `[D-2219]` (2) a〜d に従う共通 `ServiceManifest` 契約・JSON ラウンドトリップ自動検査（`serviceId` 正規表現・非空メタデータ・コマンド名一意性、`effect == read` の `opensPassGateOnMutation == false` かつ非変更権限強制、全非 `hidden` コマンドの非空 `description`・`object` 型 `inputSchema`・非 `null` `example`、および `sys_service_list` / `sys_service_describe` / `example` / 代表応答の `jsonDecode(jsonEncode(x))` 完全ラウンドトリップ検証）。
  3. `[D-2220]` に従う **厳密 4 段階統合検証の実行と証跡取得**:
     - **手順 1**: `mise run build` 実行（`build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe` 3 AOT バイナリのエラーなし再生成とバイト数・SHA-256 採取）。
     - **手順 2**: `dart test packages/agent_acp/test/stage3_architecture_and_purity_test.dart` 実行（全検査合格）。
     - **手順 3**: `mise run check` 実行（`web:check`、全 8 パッケージ `dart analyze` エラー・警告 0 件、全 8 パッケージ `dart test` 全件通過）。
     - **手順 4**: `dart` および `mise` を除外したクリーン `PATH` 環境での実プロセス追加観測（`E2`：① 3 `.exe` `--help` exit `0`、② `agent_os_daemon.exe` 既定／`--no-kanban` での ACP `initialize`・`_fm_agent_os/status`［`mountedServices` 確認］・サービス RPC 往復と exit `0`、③ `acp_cli_client.exe context inspect` 既定／`--no-kanban`・`--json`／テキスト出力のゼロ HTTP 単体実行、④ `acp_kanban_app.exe`＋隣接 `agent_os_daemon.exe` の `KANBAN_READY` 起動往復、⑤ `agent_os_daemon.exe` の `stdout` 100% NDJSON 純粋性）。
- **開始条件・依存**: `WP-3C` の完了・照合済み。
- **完了条件・確認方法**:
  - 上記手順 1 → 手順 2 → 手順 3 → 手順 4 がこの順序どおりにすべてエラー 0 件で完走・合格し、再生成された 3 `.exe` のサイズ・SHA-256 とコマンド実行ログ（`E1`, `E2`）が記録されていること。
- **統合先・後続への引き渡し**: Lv.2 `implement` leader が全ビルド・テスト・クリーン `PATH` 観測結果を確認後、As-Built 文書同期 `WP-4B` へ引き渡す。
- **未実施・未解決**: なし。

---

### WP-4B: 現行アーキテクチャ・リファレンス 5 文書（`docs/{architect,service_architect,ref_kernel,ref_cli,ref_app}.md`）の Step 1 As-Built 同期

- **WP-ID / 目的 / 対応REQ**: `WP-4B` / `WP-4A` で確定した Step 1 実装・CLI 出力・検証結果（As-Built）に合わせて現行ドキュメント 5 文書を矛盾なく同期する（担当役: `fm-dev-release` または `fm-dev-develop`） / `REQ-10`
- **必要な入力・参照版**:
  - `WP-4A` 完了済み作業ツリーおよび実測 CLI / RPC 出力証跡
  - [30_requirement.md](./30_requirement.md) §1 (`REQ-10`), §3（後続 Step 2〜4 移管境界）
  - [42_spec_kanban_migration_acp_and_verification.md](./42_spec_kanban_migration_acp_and_verification.md) §8 (`[D-2221]`)
- **変更する範囲と維持する振る舞い**:
  - 編集許可範囲（現行仕様書 5 ファイルのみ）:
    - `docs/architect.md`
    - `docs/service_architect.md`
    - `docs/ref_kernel.md`
    - `docs/ref_cli.md`
    - `docs/ref_app.md`
  - 維持する振る舞い:
    - `packages/**`・`{misc,.agent_os}/skills/**`・`build/*.exe` は **1 バイトも変更しない**（これにより `WP-4A` で取得した AOT バイナリ・全テスト証跡の有効性を完全に保持する）。
    - 未実装の後続ステップ項目（`SharedBoard` パッケージ分離、`SystemEventBus`、`SystemServiceHost` 全面分割、CLI `--profile` 等、`Observer` / `Growth`）を実装済みと誤記せず、Step 1 確定仕様と Step 2〜4 予定を明確に区別する（`document-roles.md` current docs 原則）。
- **作る成果**:
  1. `[D-2221]` 表の 5 文書更新（`docs/architect.md` のコア 48 syscall・Ring 1 `ServiceManifest` / `ServiceRegistry` / `ToolCallNormalizer` / 3 Tier / `kanban_*` 構成反映、`docs/service_architect.md` の Step 1 実装完了ステータス同期、`docs/ref_kernel.md` の固定 3 syscall・5 不変条件・`syscalls.jsonl` 3 フィールド・`kanban_*` & `legacyAliases`・`mountedServices` 仕様反映、`docs/ref_cli.md` の `context inspect` サービス診断表示同期、`docs/ref_app.md` の Ring 1 `kanban` サービス＆正規ツール名記述同期）。
- **開始条件・依存**: `WP-4A` の全ビルド・テスト・クリーン `PATH` 観測完了済み。
- **完了条件・確認方法**:
  - 更新した 5 文書の記述が、確定コードの定数・スキーマおよび `WP-4A` で実測した `acp_cli_client.exe context inspect` / `_fm_agent_os/status` 出力と矛盾なく一致していること（`E3`）。
  - `git status --porcelain packages/ misc/ build/` により製品コード・スキル・バイナリへの変更が 0 件であること。
- **統合先・後続への引き渡し**: Lv.2 `implement` leader が `env_manifest.md` と `90_status.md` を更新し、独立した `fm-dev-acceptance` による全 `REQ-01`〜`REQ-10` 受け入れ判定へ引き渡す。
- **未実施・未解決**: なし。

---

## 6. 現在の着手可能状態と未解決事項

- **今すぐ開始できる作業（計画 `ready` 承認・`implement` 移行後）**:
  - **`WP-1`**（前提未決事項 0 件、先行調査 WP 不要）。
- **開始条件待ちの後続作業**:
  - **`WP-2`**: `WP-1` 完了・照合後に開始。
  - **`WP-3A` ∥ `WP-3B`**: `WP-2` 完了・照合後に共有作業ツリー上で同時並列開始可能。
  - **`WP-3C`**: Gate G1（`WP-3A`・`WP-3B` 双方の完了・合流確認）後に開始。
  - **`WP-4A`**: `WP-3C` 完了・照合後に開始（`mise run build` 先行厳守）。
  - **`WP-4B`**: `WP-4A` 全検証合格後に開始。
- **未実施・未解決事項**: **0 件**（実行前に追加で決めるべき仕様・技術前提の不足なし）。
