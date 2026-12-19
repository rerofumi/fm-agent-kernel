# 設計仕様書（`40_specification.md`）：Ring 1 サービス汎用 IPC 基盤と宣言的 `ServiceManifest` への移行

- **プラン**: `docs/plan_20261220_ring1_service_ipc/`（`tier: Full`） / **基準版**: Git `HEAD` `53b2e3aea3049b26c69a3b444b6eb6a095aa86aa`
- **入力正本**: [10_claim.md](./10_claim.md) / [20_app_requirement.md](./20_app_requirement.md) / [30_requirement.md](./30_requirement.md)
- **詳細設計仕様書（分割正本）**:
  1. [42_spec_ring0_service_ipc_and_gate.md](./42_spec_ring0_service_ipc_and_gate.md)（`[REQ-01]`：`[D-2201]`〜`[D-2206]`）
  2. [42_spec_manifest_registry_and_runtime.md](./42_spec_manifest_registry_and_runtime.md)（`[REQ-02]`〜`[REQ-04]`：`[D-2207]`〜`[D-2213]`）
  3. [42_spec_kanban_migration_acp_and_verification.md](./42_spec_kanban_migration_acp_and_verification.md)（`[REQ-03.5]`, `[REQ-05]`〜`[REQ-10]`：`[D-2214]`〜`[D-2221]`）

---

## 1. 設計概要とスコープ境界

Ring 1 `SystemService` ごとにフラットな `sys_*` 定義と重複登録表を増殖させていた構造を刷新し、**Ring 0 のシステムコール語彙をコア 48 種に永久固定したまま、複数 Ring 1 サービスを安全・決定論的・省コンテキストに共存させる汎用サービス IPC 基盤** を確立する。

- **対象（Step 1）**: Ring 0 固定 3 syscall（`sys_service_list`, `sys_service_describe(service, command?)`, `sys_service_call`）と 5 不変条件、単一ソース `ServiceManifest` / `ServiceCommandSpec`、`ServiceRegistry`（Fail-Fast・`serviceId` 昇順・逆順 `dispose`）、3 段階 Exposure Tier＋Segment 0 不変索引、`ToolCallNormalizer`・`LeadingPassStreamGate` 述語・`AcpEventMapper` 統一表示、`appliedServiceIds` 冪等配線・競合検出・失効再構成、`KanbanSystemService` 全 7 操作移行（6 `direct` `kanban_*`＋`board_reorder` `discoverable`＋7 `legacyAliases`）、診断 `mountedServices`、プロンプト・スキル・現行 5 文書同期、純粋性＆AOT 検証。
- **対象外（Step 2〜4）**: `SharedBoard` 分離（`sys_shared_board_*` はコア 48 種内維持）、`SystemEventBus`、`SystemServiceHost` 完全分割、CLI `--profile` 等、`Observer` / `Growth` サービス、別 `.exe` 分割。

---

## 2. 全体アーキテクチャ

```mermaid
flowchart LR
    subgraph Seg0["Segment 0 (不変・KV Cache 保護)"]
        CoreTools["コア 48 種 (+ sys_service_list/describe/call)"]
        DirectTools["direct スキーマ (辞書順・kanban_* 6 種)"]
        SvcIndex["1 行サービス索引 (serviceId 昇順)"]
    end
    subgraph Runtime["agent_runtime / agent_acp"]
        Runner["ProcessRunner / WorkerIpcRouter"]
        Norm["ToolCallNormalizer"]
        Mem["VirtualContextMemory (元 toolName 保持)"]
        PassGate["LeadingPassStreamGate (toolName, args)"]
        AcpMap["AcpEventMapper (serviceId, command)"]
        Reg["ServiceRegistry (0..N, Fail-Fast)"]
    end
    subgraph Ring0["Ring 0: agent_kernel (TCB)"]
        Gate["SyscallGate / SyscallPolicyPipeline<br/>① svc:$service 強制 ② Hook Target Lock<br/>③ allow_always 分離 ④ pre-approval 統合 ⑤ 構造化監査"]
    end
    subgraph Ring1["Ring 1: SystemService"]
        Kanban["KanbanSystemService ('kanban' v1.0.0)<br/>6 direct + 1 discoverable + 7 aliases"]
    end
    Runner --> Mem & AcpMap & PassGate & Norm
    Norm -->|"sys_service_call + invokedViaAlias"| Gate
    Gate -->|"ServiceCommandResolver"| Reg --> Kanban
```

---

## 3. 設計項目定義カタログ（`D-2201`〜`D-2221`）

> [!IMPORTANT]
> 前回プラン（`D-2101`〜`D-2123`）と重複しない `D-2201`〜`D-2221` を不変 ID として採番する。詳細シグネチャは各 `42_spec_*.md` を正本とする。

### 3.1 Ring 0 サービス IPC とゲート（[42_spec_ring0_service_ipc_and_gate.md](./42_spec_ring0_service_ipc_and_gate.md)）

D-2201: Ring 0 サービス IPC 純粋契約（`ServiceCommandResolver`［`describeVisibleService(serviceId, command?, callerPcb)`］/ `ResolvedServiceCommand` / 探索レコード）と偽造不能 `SyscallRequest.invokedViaAlias`
D-2202: コア固定 3 種 syscall（`sys_service_list`, `sys_service_describe`, `sys_service_call`）追加と `SyscallCatalog.coreEntries` 48 種・`kAcpSyscallCatalog` 47 種（`sys_llm_chat` 除外）固定
D-2203: Stage 1 外側封筒検証・宛先ロック・解決と Stage 2 `'svc:$serviceId'` スコープ自動強制（不足時は `EPERM: CAPABILITY_DENIED` / `AuditDecision.deniedByPolicy`、不変条件①）
D-2204: Stage 3 `SyscallHookContext` 構造化アクセサと `HookModifyArgs` Hook Target Lock（`EPERM: HOOK_TARGET_MUTATION_FORBIDDEN`・`AuditDecision.hookBlocked`・内側 `args` Stage 1/2 再検証、不変条件②）
D-2205: Stage 4 `RingDecision.askUser` 時の `allow_always` 署名 `'svc:$serviceId:$command[:$rawSig]'` 隔離（不変条件③）と `sys_request_approval` 共通正規化（不変条件④）
D-2206: Stage 5〜8 内側 `args` 実行・`IoPayloadCapper`・`SecretRedactor` と全終了経路での `SyscallAuditRecord`（`serviceId`/`serviceCommand`/`invokedViaAlias`）出力（不変条件⑤）

### 3.2 `ServiceManifest`・`ServiceRegistry`・ランタイム整合（[42_spec_manifest_registry_and_runtime.md](./42_spec_manifest_registry_and_runtime.md)）

D-2207: 単一ソース `ServiceManifest`（`serviceId` `^[a-z][a-z0-9_]{1,31}$`, `version`, `description`, `whenToUse`, `botHome*`, 所有プレフィックス）と `ServiceCommandSpec`（`name`, `inputSchema`, `example`, `effect` `read`/`write`/`admin`, `exposureTier`）契約
D-2208: `ServiceRegistry`（0..N 管理・起動時 Fail-Fast 衝突検査・別サービス間同名コマンド共存・`serviceId` 昇順合成・例外隔離付きマウント逆順 `disposeAll()`）
D-2209: 3 段階 Exposure Tier 投影（`direct` 辞書順ソート・新旧二重公開禁止）、可視 ≥ 1 件限定の 1 行サービス索引、探索応答の Segment 2 返却による Segment 0 完全不変
D-2210: `ToolCallNormalizer` 単一変換（`ProcessRunner` & `WorkerIpcRouter`）・単一 Gate 通過／Quota 単一消費・`VirtualContextMemory` 元 `toolName`/`canonicalCallId` 保持
D-2211: `LeadingPassStreamGate` の `(toolName, args)` 述語化（`PassGateOpeningPredicate`）による Read-Only `[PASS]` 抑制維持・更新系即時開放・不正宛先非開放
D-2212: `KernelBootstrapConfig.appliedServiceIds` 冪等ガード（マーカー判定撤去）、`resolveSessionPolicy` 競合 Fail-Closed 検出、`ownedWorkspacePrefixes` ステップ上限・同期解決
D-2213: スナップショット復元・`/reload`・`workspace_switch` 時に会話履歴を許可根拠とせず現行マウント構成・CSpace から公開範囲と `ServiceCommandResolver` を再構築する失効契約

### 3.3 `agent_kanban` 移行・診断・検証・文書同期（[42_spec_kanban_migration_acp_and_verification.md](./42_spec_kanban_migration_acp_and_verification.md)）

D-2214: `KanbanSystemService` 単一 `ServiceManifest(serviceId: 'kanban', version: '1.0.0')` 全 7 操作統合（6 `direct` `kanban_*`＋`board_reorder` `discoverable`＋7 `legacyAliases`）、`_withKanbanScope`／仮権限／二重管理撤去、`BoardLearningHooks` 封筒対応
D-2215: `AcpEventMapper` における `direct`・`legacyAliases`・`sys_service_call` 3 経路の `(serviceId, command, innerArgs)` 統一表示解決
D-2216: `KanbanPrompts`・サービスヒント・`TaskBoundTurnRunner`・`BoardReviewRunner` および組み込みスキル（`{misc,.agent_os}/skills/` 全 6 ファイル、`sys_task_stack`→`kanban_task_stack` 含む）の正規名同期
D-2217: `context inspect`（`id`, `version`, Tier 別件数, `'svc:*'` 権限）と `_fm_agent_os/status` `mountedServices` 追加、および `--no-kanban`・CLI・Pure-Wire Web 互換維持
D-2218: 軽量モック 2 種（同名コマンド保持 `MockNotesService`＋可視 0 件 `MockSilentTelemetryService`）による共存・逆順 `dispose`・単一 Manifest コマンド追加実証と既存テスト更新
D-2219: `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` の `E3-6` 拡張（`kanban_*` 逆依存遮断）と共通 `ServiceManifest` 契約・JSON ラウンドトリップ検査
D-2220: `mise run build`（先行 3 `.exe` 再ビルド）→ `mise run check` → SDK 除外クリーン `PATH`・`stdout` NDJSON 純粋性実機検証
D-2221: 現行アーキテクチャ・リファレンス 5 文書（`docs/{architect,service_architect,ref_kernel,ref_cli,ref_app}.md`）の As-Built 同期

---

## 4. 優先順位・副作用境界・セキュリティ不変条件（一元定義）

1. **名前空間と合成順**: コア 48 種名と予約プレフィックス（`'sys'`, `'chat:'`, `'consult:'`, `'default'`）が最優先。違反・衝突は起動時 Fail-Fast（`ArgumentError`/`StateError`）で即拒否する（`[D-2208]`）。VFS サブパス・ヒント・索引は **`serviceId` 昇順**、Segment 0 ツール一覧は **ツール名辞書順** で合成する（`[D-2208]`, `[D-2209]`）。
2. **Ring 0 評価順（Stage 1〜8）**: Stage 1（封筒検証 → 宛先ロック → 解決［`hidden`／不許可は `ENOENT`］ → 内側 `args` 検証・正規化） → Stage 2（`'svc:$lockedService'` 強制［不足は `EPERM: CAPABILITY_DENIED`、①］＋ `checkPreconditions` ＋ Quota +1） → Stage 3（Hook：宛先変更は `EPERM: HOOK_TARGET_MUTATION_FORBIDDEN`、内側変更は Stage 1/2 再検証［②］） → Stage 4（`sys_request_approval` チケット照合［④］または `RingDecision.askUser` 時の `'svc:$lockedService:$lockedCommand[:$rawSig]'` 署名［③］） → Stage 5〜8（内側 `args` 実行 → `afterSyscall` → `IoPayloadCapper` → `SecretRedactor`＋構造化監査［⑤］）。
3. **副作用・履歴・キャッシュ境界**: `effect == read` は非変更権限・`opensPassGateOnMutation == false` を強制し `[PASS]` 抑制を維持する（`[D-2208]`, `[D-2211]`）。`ToolCallNormalizer` は Gate 直前で 1 回のみ変換し、`VirtualContextMemory` には元 `toolName`・`canonicalCallId` を保持する（`[D-2210]`）。`list`/`describe` 応答は Segment 2 のみへ返し Segment 0 を変更しない（`[D-2209]`）。

---

## 5. 失敗時・状態失効時の安全側挙動サマリ

| 区分 | 発生条件 | 安全側（Fail-Fast / Fail-Closed）の挙動 |
| :--- | :--- | :--- |
| **起動異常** | ID 不正、`read`+更新フラグ／権限、名前／RPC／プレフィックス衝突 | `ArgumentError` / `StateError` で起動時即時拒否（`[D-2208]`）。 |
| **不可視** | `--no-kanban`、`hidden`、フェーズ不許可、`consult` 等 | `list` 除外（0 件は `[]`）、`describe`/`call` は候補名非漏洩で `ENOENT` 拒否（`[D-2202]`, `[D-2217]`）。 |
| **改ざん・競合** | Hook 宛先変更、複数サービスの `SessionLifecyclePolicy` 競合 | Hook は `EPERM: HOOK_TARGET_MUTATION_FORBIDDEN`（`[D-2204]`）、競合は `StateError`（`[D-2212]`）。 |
| **復元・切替** | サービス解除／減権後の復元、`/reload`、`workspace_switch` | 履歴を許可根拠とせず現行構成・CSpace で再構築し、失効済み呼び出しを拒否（`[D-2213]`）。 |

---

## 6. 要求（`REQ-01`〜`REQ-10`）追跡マトリクス（`30_requirement.md` 準拠）

| 要求 ID | 正本定義要約 | 対応設計 ID | 詳細仕様書アンカー | 証跡 |
| :---: | :--- | :--- | :--- | :---: |
| `[REQ-01]` | Ring 0 解決契約・固定 3 syscall・5 不変条件 | `[D-2201]`〜`[D-2206]` | `42_spec_ring0_*` §2〜§9 | `E1`, `E3` |
| `[REQ-02]` | 単一ソース `ServiceManifest` と `ServiceRegistry` | `[D-2207]`, `[D-2208]` | `42_spec_manifest_*` §2, §3 | `E1`, `E3` |
| `[REQ-03]` | 3 Tier・`ToolCallNormalizer`・PassGate・ACP 表示 | `[D-2209]`〜`[D-2211]`, `[D-2215]` | `42_spec_manifest_*` §4〜§6 / `42_spec_kanban_*` §2 | `E1`, `E3` |
| `[REQ-04]` | `appliedServiceIds` 冪等・競合検出・失効再構成 | `[D-2212]`, `[D-2213]` | `42_spec_manifest_*` §7, §8 | `E1`, `E3` |
| `[REQ-05]` | `agent_kanban` 全 7 操作移行・互換・単一拡張実証 | `[D-2214]`, `[D-2218]` | `42_spec_kanban_*` §1, §5.1 | `E1`, `E3` |
| `[REQ-06]` | 内蔵プロンプトと組み込みスキル群の正規名同期 | `[D-2216]` | `42_spec_kanban_*` §3 | `E1`, `E3` |
| `[REQ-07]` | 複数サービス共存実証・`--no-kanban`・診断・外部互換 | `[D-2217]`, `[D-2218]` | `42_spec_kanban_*` §4, §5 | `E1`, `E2` |
| `[REQ-08]` | 純粋性検査（`E3-1`〜`E3-6`）更新・Manifest 往復検査 | `[D-2219]` | `42_spec_kanban_*` §6 | `E1`, `E3` |
| `[REQ-09]` | AOT 3 `.exe` 再ビルド・クリーン `PATH`・NDJSON 検証 | `[D-2220]` | `42_spec_kanban_*` §7 | `E1`, `E2` |
| `[REQ-10]` | 現行アーキテクチャ・リファレンス 5 文書同期 | `[D-2221]` | `42_spec_kanban_*` §8 | `E3` |

---

## 7. 変更対象ファイルマップ

| 層 | 新規作成 | 更新 |
| :--- | :--- | :--- |
| **`agent_kernel`** | `lib/src/service_ipc_contracts.dart`, `test/service_ipc_gate_test.dart` | `lib/agent_kernel.dart`, `lib/src/{syscall_contracts,syscall_gate,syscall_policy_pipeline,syscall_hook,approval_ticket_syscalls,audit_logger}.dart` |
| **`agent_drivers`** | — | `test/ao_dev_kanban_skill_audit_test.dart` |
| **`agent_runtime`** | `lib/src/services/{service_manifest,service_registry,tool_call_normalizer}.dart`, `lib/src/syscalls/service_ipc_syscall_descriptors.dart`, `test/{service_registry_validation,tool_call_normalizer_and_memory_pairing}_test.dart` | `lib/agent_runtime.dart`, `lib/src/services/system_service.dart`, `lib/src/syscalls/{syscall_catalog,syscall_access_guard}.dart`, `lib/src/{kernel_bootstrap,process_runner,context_inspection_service}.dart`, `lib/src/bootstrap/{bootstrap_config,session_context_compiler}.dart`, `lib/src/runner/leading_pass_stream_gate.dart`, `lib/src/worker/worker_ipc_router.dart`, `lib/src/prompts/agent_prompts.dart`, `test/{syscall_catalog_and_access_guard,step1_2_integration}_test.dart` |
| **`agent_kanban`** | — | `lib/src/kanban_system_service.dart`, `lib/src/syscalls/{board_syscall_descriptors,persona_board_syscalls}.dart`, `lib/src/ledger/stacked_task_manager.dart`, `lib/src/learning/board_learning_hooks.dart`, `lib/src/prompts/kanban_prompts.dart`, `lib/src/runner/{board_card_session_binder,task_bound_turn_runner,board_review_runner}.dart`, `test/*_test.dart`（`42_spec_kanban_*` §5.2 の対象 11 本） |
| **`agent_acp`** | `test/multi_service_coexistence_test.dart` | `lib/src/{acp_server,acp_event_mapper,acp_syscall_catalog}.dart`, `lib/src/server/{acp_bootstrap_wiring,session_process_rpc_handlers,acp_runtime_container}.dart`, `lib/src/cli/context_inspect_formatter.dart`, `test/{acp_rpc_router_and_syscall_catalog,no_kanban_mount_and_mock_service,stage3_architecture_and_purity}_test.dart` |
| **Skills & Docs** | — | `{misc,.agent_os}/skills/{README.md,ao-dev-plan/SKILL.md,ao-dev-implement/SKILL.md,ao-dev-kanban/SKILL.md,ao-dev-kanban/references/templates_plan.md,ao-dev-kanban/references/templates_receipt_90.md}`, `docs/{architect,service_architect,ref_kernel,ref_cli,ref_app}.md` |
