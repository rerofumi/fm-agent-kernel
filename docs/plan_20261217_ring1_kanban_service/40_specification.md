# カンバン管理機能の Ring 1 `SystemService`（`packages/agent_kanban`）分離 全体統合仕様書

- 対象プラン: `docs/plan_20261217_ring1_kanban_service`（Full 区分） / 基準版: `d9b534c6aa0eb0df483c311c190b2af088e18f8e`
- 対応要件: `REQ-01` 〜 `REQ-10` 全件
- 詳細設計正本（分割 2 文書）:
  - [42_spec_core_primitives_and_jj.md](42_spec_core_primitives_and_jj.md)（コア 4 大 OS プリミティブ・Ring 1 契約・純粋 `JjDriver`：`[D-2001]`〜`[D-2011]`）
  - [42_spec_kanban_service_and_clients.md](42_spec_kanban_service_and_clients.md)（`agent_kanban`・クライアント統合・`E3-6`・テスト再配置：`[D-2012]`〜`[D-2020]`）

---

## 1. アーキテクチャ全体像・8 パッケージ単方向 DAG・Ring 0/1/2/3 責務配置

コア層 5 パッケージ（`agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`）からカンバン管理（`BoardCard`, `WorkspaceTaskLedger`, `BoardCoordinator`, 本流マージ, Plan Squash）と積層タスク管理（`StackedTaskNode`, `StackedTaskManager`, `TaskBoundTurnRunner`）を完全撤去し、着脱可能な新規 Ring 1 パッケージ **`packages/agent_kanban`（`KanbanSystemService`）** へ分離する。

コア層はカンバン固有知識を一切持たず、**4 大 OS プリミティブ**（① Ring 0 `resourceScope` 付き Capability、② 動的 `SyscallCatalog` 合成＆スコープ照合フィルタ、③ 汎用 `SessionLifecyclePolicy`＆遅延学習公開 API、④ 純粋 VCS 機構 `JjDriver` の汎用名前付きワークスペース＆`op restore` 付き `JjTransactionSession`）のみを提供する。

```mermaid
flowchart TD
  subgraph Clients["Clients & Composition Root (build/*.exe)"]
    WB["agent_workbench (Pure-Wire build/acp_kanban_app.exe)"]
    ACP["agent_acp (build/agent_os_daemon.exe & build/acp_cli_client.exe)"]
  end
  subgraph Ring1["Ring 1 Pluggable SystemService (--no-kanban で非マウント可)"]
    KANBAN["agent_kanban (KanbanSystemService / svc:kanban / 6 syscalls / 19 RPCs)"]
  end
  subgraph Core["Core OS Engine (5 Packages — Kanban 依存・識別子ゼロ: E3-6)"]
    RT["agent_runtime (Ring 2 Runtime / Ring 3 Worker Host + SystemService 契約)"]
    DRV["agent_drivers (Pure JjDriver / LlmDriver / McpDriver / SharedBoardStore)"]
    DOM["agent_domain (Session / Persona / SharedBoard / Context)"]
    KRN["agent_kernel (Ring 0 TCB: VFS / CSpace resourceScope / SyscallGate)"]
    WIRE["agent_wire (ACP v1 Core Wire & SharedDaemonLauncher)"]
  end
  WB -->|"E3-4: agent_wire のみ"| WIRE
  ACP --> KANBAN
  ACP --> RT
  KANBAN --> RT
  KANBAN --> DRV
  KANBAN --> DOM
  KANBAN --> KRN
  KANBAN --> WIRE
  RT --> DRV
  DRV --> DOM
  DOM --> KRN
  KRN --> WIRE
```

- **Ring 0（`agent_kernel`）**: VFS・CSpace `resourceScope` 照合・`SyscallGate`・Quota 台帳の最小 TCB。任意の `'svc:<id>'` を非アンビエント隔離する。
- **Ring 1（`agent_kanban`）**: `SystemService` / `TaskBoundRpcDelegate` を実装し、6 種 syscall（`requiredScope: 'svc:kanban'`）、19 種 RPC（`board_*` 14＋`stack_*` 5）、`board_event` 通知、`'card:*'` / `'task:*'` ポリシー、`cards/*/artifacts` VFS 書込例外、`PersonaUsageGuard` をホストへ登録する。
- **Ring 2（`agent_runtime` + `agent_drivers` + `agent_domain`）**: ReAct ループ、グループチャット（`SharedBoard` 含む）、自己成長、純粋 `JjDriver` を担い、`--no-kanban` でも 100% 単体稼働する。
- **Ring 3（`IsolateWorkerHost` 子ワーカー）**: `cspace.nonServiceRights` のみから縮小派生し、`'svc:*'` 権限の子ワーカー漏洩を構造的にゼロにする。

---

## 2. 安定設計 ID マップ（`[D-2001]` 〜 `[D-2020]` 全 20 件）

| 設計 ID | 設計項目要約 | 対応要件 | 主対象パッケージ | 詳細設計正本（アンカー節） |
| :--- | :--- | :--- | :--- | :--- |
| `[D-2001]` | 8 パッケージ単方向 DAG と `agent_wire` / `agent_domain` カンバン完全分離 | `REQ-01` | `agent_wire`, `agent_domain` | [42_core §1](42_spec_core_primitives_and_jj.md) (`D-2001`) |
| `[D-2002]` | Ring 0 `CapabilityEntry.resourceScope` と `'svc:*'` 非アンビエント隔離 | `REQ-02` | `agent_kernel`, `agent_runtime` | [42_core §2](42_spec_core_primitives_and_jj.md) (`D-2002`) |
| `[D-2003]` | 動的 `SyscallCatalog`・スコープ投影・`chat:group` CSpace 正常化・`[PASS]` ゲート | `REQ-02`, `REQ-04` | `agent_runtime` | [42_core §3](42_spec_core_primitives_and_jj.md) (`D-2003`) |
| `[D-2004]` | `JjDriver` 汎用名前付きワークスペース管理とカンバンストア撤去 | `REQ-05` | `agent_drivers` | [42_core §4.1](42_spec_core_primitives_and_jj.md) (`D-2004`) |
| `[D-2005]` | `JjDriver` 非破壊ベース解決・競合検査・カスケード同期・履歴 `diff` | `REQ-05` | `agent_drivers` | [42_core §4.3](42_spec_core_primitives_and_jj.md) (`D-2005`) |
| `[D-2006]` | `JjTransactionSession` と失敗時 `jj op restore` 非再入ロック原子境界 | `REQ-05` | `agent_drivers` | [42_core §4.4](42_spec_core_primitives_and_jj.md) (`D-2006`) |
| `[D-2007]` | 汎用 `SessionLifecyclePolicy`・自律ステップ上限 `200`・遅延事後学習公開 API | `REQ-04` | `agent_runtime` | [42_core §5.1](42_spec_core_primitives_and_jj.md) (`D-2007`) |
| `[D-2008]` | `VfsAclPolicyBuilder` 保護パス寄与・`PersonaUsageGuard`・動的プロンプト合成 | `REQ-04` | `agent_runtime` | [42_core §5.2](42_spec_core_primitives_and_jj.md) (`D-2008`) |
| `[D-2009]` | コア `SharedBoard` / `Persona` 再編とコア 3 パッケージ `src/board/` 撤去 | `REQ-01`, `REQ-04` | `agent_domain`, `agent_drivers`, `agent_runtime` | [42_core §5.3](42_spec_core_primitives_and_jj.md) (`D-2009`) |
| `[D-2010]` | Ring 1 `SystemService` / `SystemServiceHost`・表示記述子・`TaskBoundRpcDelegate` | `REQ-03` | `agent_runtime`, `agent_acp` | [42_core §6.1](42_spec_core_primitives_and_jj.md) (`D-2010`) |
| `[D-2011]` | `AcpServerConfig`・デーモン／CLI `--no-kanban` 起動・逆順 `dispose()` | `REQ-03`, `REQ-07` | `agent_acp`, `agent_wire` | [42_core §6.4](42_spec_core_primitives_and_jj.md) (`D-2011`) |
| `[D-2012]` | `agent_kanban` 構成・公開バレル・移設 49 本（＋廃止 1 本）対応表・永続互換 | `REQ-01`, `REQ-06` | `agent_kanban` | [42_kanban §1](42_spec_kanban_service_and_clients.md) (`D-2012`) |
| `[D-2013]` | 純粋 `JjDriver` / `runAtomicOps` 上での本流マージ・6 条件アーカイブ・Plan Squash | `REQ-05`, `REQ-06` | `agent_kanban` | [42_kanban §2](42_spec_kanban_service_and_clients.md) (`D-2013`) |
| `[D-2014]` | `KanbanSystemService` による `SystemService` & `TaskBoundRpcDelegate` 実装 | `REQ-02`, `REQ-03`, `REQ-04`, `REQ-06` | `agent_kanban`, `agent_runtime` | [42_kanban §3](42_spec_kanban_service_and_clients.md) (`D-2014`) |
| `[D-2015]` | `acp_cli_client`（`/kanban`・`/stack`・`--no-kanban`）と `agent_acp` 配線 | `REQ-03`, `REQ-07` | `agent_acp` | [42_kanban §4](42_spec_kanban_service_and_clients.md) (`D-2015`) |
| `[D-2016]` | `agent_workbench` Pure-Wire ワイヤ定数分離と 1:1 同期契約テスト | `REQ-01`, `REQ-07` | `agent_workbench`, `agent_acp` | [42_kanban §5](42_spec_kanban_service_and_clients.md) (`D-2016`) |
| `[D-2017]` | アーキテクチャ純粋性検査 `E3-1`〜`E3-5` 更新と新設 `E3-6` 検査仕様 | `REQ-01`, `REQ-08` | `agent_acp/test` | [42_kanban §6](42_spec_kanban_service_and_clients.md) (`D-2017`) |
| `[D-2018]` | 既存 175 テストの境界整合・移設（18 本）・分割／適合更新（37 本）・新規検証 | `REQ-08` | 全 8 パッケージ `test/**` | [42_kanban §7](42_spec_kanban_service_and_clients.md) (`D-2018`) |
| `[D-2019]` | `mise.toml` 8 パッケージ対応・Windows AOT `build/*.exe`・クリーン `PATH` 検証 | `REQ-09` | `mise.toml`, `build/*.exe` | [42_kanban §8](42_spec_kanban_service_and_clients.md) (`D-2019`) |
| `[D-2020]` | 現行仕様書 4 文書（`docs/*.md`）As-Built 同期と `ao-dev-kanban` 互換保証 | `REQ-06`, `REQ-10` | `docs/*.md`, `misc/skills` | [42_kanban §9](42_spec_kanban_service_and_clients.md) (`D-2020`) |

---

## 3. 既存 `docs/cheatsheet/` の適用根拠と採用条件

本計画は新規外部パッケージ・外部 CLI を一切追加せず（外部依存増加 **0 件**）、現行環境（Windows 11 / Dart `3.14.1`（SDK 制約 `^3.10.0`）/ Jujutsu `jj 0.47.1+` / ACP v1）で実測済みの既存 cheatsheet 4 件をそのまま適用する：

1. **`bot_kanban_workbench_boundaries.md`**: Mode A/B/C ルート契約、`card.md` 全 43 フロントマター項目＋HTML セクション区切り、`/workspace/board` Read-Only＋`artifacts/` 書込例外、および `agent_workbench` Pure-Wire 独立境界（`[D-2008]`, `[D-2012]`, `[D-2016]`）。
2. **`jj_mainline_card_merge_and_plan_squash.md`**: `jj 0.47.1+` での 2 親マージコミット・中間空リビジョン掃除・競合 B-1 隔離・6 条件 `ws-card-*` 自動アーカイブ・Plan Squash Guard 1/2・`jj op log` / `jj op restore` 原子復元（`[D-2006]`, `[D-2013]`）。
3. **`jj_workspace_merge_and_stacked.md`**: 単一リポジトリ単一 `AsyncMutex` 直列化・`workspace add/forget`・トポロジ順 `jj workspace update-stale` カスケード同期（`[D-2004]`, `[D-2005]`, `[D-2013]`）。
4. **`acp_protocol.md`**: ACP v1 `stdio` NDJSON 純粋性（エンジン層 `stdout` 直接書込ゼロ：`E3-3`）および未登録 RPC メソッドに対する標準 `-32601 Method not found` 規約（`[D-2010]`, `[D-2015]`, `[D-2017]`）。

---

## 4. 全層横断の不変条件・ロック階層・セキュリティ境界・互換原則

1. **2 層ロック階層と承認待機の完全ロック外分離（デッドロックゼロ保証）**:
   - ロック順序は **`Level 1 (LedgerStateStore._cardMutex) -> Level 2 (JjDriver._mutex)`** の単方向のみとし、Step 分離により原則 Level 1 解放後に Level 2 `runAtomicOps` を実行する。
   - `JjDriver._mutex` は Zone トークン（`_jjMutexZoneKey`）で再入を即時 `StateError('JJ_DRIVER_LOCK_REENTRY_FORBIDDEN: ...')` 拒否し、`runAtomicOps` 内からの `JjDriver` 二重ロックを構造的に遮断する（`[D-2006]`）。
   - LLM 推論待機および `ApprovalGate`（`AuditedApprovalExecutor`）承認待機中は、**Level 1・Level 2 ともに一切ロックを保持しない**（`[D-2013]`）。
2. **Ring 0 `'svc:*'` 非アンビエント Capability 隔離と多層防御**:
   - `resourceScope == null` の通常権利（ファイル用 `writeCow` 等）は `'svc:*'` スコープを満たさない。`chat:group` から余剰 `writeCow` を撤去し、`'svc:shared_board'` と `'svc:kanban'` を個別付与することでファイル書込権なしのボード操作と横昇格防止を Ring 0 `SyscallGate` で強制する（`[D-2002]`, `[D-2003]`）。
   - `'svc:kanban'` は `isConsultSession`、`bootstrap`、`retrospective`、Ring 3 子ワーカーには一切付与しない（`[D-2014]`）。
3. **非マウント時（`--no-kanban`）の Fail-Closed 原則と逆順ライフサイクル**:
   - `agent_os_daemon --no-kanban` 時は `board_*` 14 種・`stack_*` 5 種が未登録（`-32601 Method not found`）、`session/prompt` の `_meta["fm_agent_os/taskId"]` および `jj_diff` / `tx_squash` / `signal` の `params["taskId"]` 指定が `-32602 (EINVAL: TASK_SERVICE_NOT_MOUNTED)` となり、LLM スキーマ・`SyscallGate` からも 6 種 syscall が消滅し、コア `/workspace/board` Read-Only 保護（`proposals/*.json` 等）は維持されたまま `artifacts/` 書込例外も開かない（`[D-2008]`, `[D-2010]`, `[D-2011]`, `[D-2015]`）。
   - `_fm_agent_os/workspace_switch`（`detachBotHome: true`）時に実行中ジョブがあれば `ECONFLICT: BOT_JOBS_ACTIVE` で拒否し、破棄時は `_mountedServices.reversed`（Ring 1 先行ドレイン）→ Ring 2 コア破棄の逆順を厳守する（`[D-2011]`）。
4. **永続データ・ワイヤ・3 `.exe` 100% 互換原則**:
   - デフォルト起動では `KanbanSystemService` が自動マウントされ、Mode B/C `card.md`（43 項目＋本文 3 セクション＋`artifacts/`）、Mode A `.json`、`.agent_os/ws/card_*`・`task_*`、19 RPC＋`board_event`、および `build/{agent_os_daemon,acp_cli_client,acp_kanban_app}.exe` の既存挙動を 100% 維持する（`[D-2012]`, `[D-2016]`, `[D-2019]`）。

---

## 5. `REQ-01` 〜 `REQ-10` 検証マトリクス要約

| 要件 | 主題 | 対応設計 ID | 主要検証手段（自動テスト / AOT 実測） |
| :--- | :--- | :--- | :--- |
| `REQ-01` | 8 パッケージ DAG・コア 5 層カンバン非依存 | `[D-2001]`, `[D-2009]`, `[D-2012]`, `[D-2016]`, `[D-2017]` | `stage3_architecture_and_purity_test.dart`（`E3-1`〜`E3-6`）、コア単体 `analyze` & `test` |
| `REQ-02` | Ring 0 `resourceScope` と `'svc:kanban'` 隔離 | `[D-2002]`, `[D-2003]`, `[D-2014]` | `resource_scope_capability_isolation_test.dart`（横昇格 `EPERM`・子ワーカー／相談非付与） |
| `REQ-03` | Ring 1 マウント契約と `--no-kanban` 着脱 | `[D-2010]`, `[D-2011]`, `[D-2014]`, `[D-2015]` | `no_kanban_mount_and_mock_service_test.dart`（`-32601`・第 2 モックサービス・逆順 `dispose`） |
| `REQ-04` | セッションポリシー・VFS 保護・ガード・遅延学習 | `[D-2003]`, `[D-2007]`, `[D-2008]`, `[D-2009]`, `[D-2014]` | `group_chat_and_rebind_test.dart`, `kanban_system_service_lifecycle_test.dart` |
| `REQ-05` | 純粋 `JjDriver` と `op restore` 原子境界 | `[D-2004]`, `[D-2005]`, `[D-2006]`, `[D-2013]` | `jj_workspace_merge_stacked_test.dart`, `jj_transaction_session_op_restore_test.dart` |
| `REQ-06` | `agent_kanban` 機能・永続・スキル 100% 互換 | `[D-2012]`, `[D-2013]`, `[D-2014]`, `[D-2020]` | `packages/agent_kanban/test/**` 全スイート、`ao_dev_kanban_skill_audit_test.dart` |
| `REQ-07` | Pure-Wire ワークベンチ同期・CLI `--no-kanban` | `[D-2011]`, `[D-2015]`, `[D-2016]` | `kanban_wire_contract_sync_test.dart`（19+1 定数 1:1）、`agent_workbench/test/**` 全 13 本 |
| `REQ-08` | `E3-1`〜`E3-6` ＆全 8 パッケージテスト完走 | `[D-2017]`, `[D-2018]` | `mise run check`（全 8 パッケージ `dart analyze` エラー 0・`web:check`・全 `dart test` 合格） |
| `REQ-09` | Windows AOT `build/*.exe` ＆クリーン `PATH` 検証 | `[D-2019]` | `mise run build` ＋ クリーン `PATH` 単体起動・`KANBAN_READY url=`・`/api/state`・NDJSON 実測 |
| `REQ-10` | 現行仕様書 4 文書（`docs/*.md`）As-Built 同期 | `[D-2020]` | `docs/{architect,ref_kernel,ref_cli,ref_app}.md` の 8 パッケージ構成・`--no-kanban` 突合 |
