# コア層 4 大 OS プリミティブ・Ring 1 `SystemService` 契約・純粋 `JjDriver` 分離 詳細設計仕様（`PT-02a`）

- 対象プラン: `docs/plan_20261217_ring1_kanban_service`（Full 区分）
- 基準ソース版: Git `HEAD` `d9b534c6aa0eb0df483c311c190b2af088e18f8e`
- 対応要件: `REQ-01`, `REQ-02`, `REQ-03`, `REQ-04`, `REQ-05`（および `REQ-06`〜`REQ-09` が参照するコア／ホスト側契約）
- 定義する設計項目 ID: `D-2001` 〜 `D-2011`

---

## 0. 設計全体像と設計項目トレースマトリクス

本仕様書は、`BoardCard` / `StackedTaskNode` 等のカンバン・積層タスク管理一式をコア層 5 パッケージ（`agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`）から完全に除去し、純粋な OS 機構（Mechanism）と Ring 1 `SystemService` ホスト契約のみによってカンバン等のアプリケーションサービスを着脱可能にする詳細仕様を、実コードの正確な型・ファイルパス・シグネチャに基づいて定義する。

| 設計 ID | 設計項目名 | 対応要件 | 主対象パッケージ | 後続 `PT-02b`（`agent_kanban`）との接続点 |
| :--- | :--- | :--- | :--- | :--- |
| `D-2001` | 8 パッケージ Pub Workspace DAG と `agent_wire` / `agent_domain` カンバン完全分離境界 | `REQ-01` | 全 8 パッケージ（特に `agent_wire`, `agent_domain`） | `agent_kanban/pubspec.yaml` 依存境界・19 RPC / 通知定数配置 |
| `D-2002` | Ring 0 `resourceScope` 付き Capability 照合と `'svc:*'` 非アンビエント分離規則 | `REQ-02` | `agent_kernel`, `agent_runtime` | `requiredScope: 'svc:kanban'` による Ring 0 強制境界 |
| `D-2003` | 動的 `SyscallCatalog` 合成・スコープ対応フィルタ・`chat:group` CSpace 正常化・汎用 `[PASS]` ゲート | `REQ-02`, `REQ-04` | `agent_runtime` | `KanbanSystemService` の 6 種 syscall エントリ＆`'svc:kanban'` 付与 |
| `D-2004` | `JjDriver` 汎用名前付きワークスペース管理プリミティブとカンバンストア撤去 | `REQ-05` | `agent_drivers` | `.agent_os/ws/card_*`・`task_*`（`ws-card-*` / `ws-task-*`）管理と `BoardCardStore` 移設 |
| `D-2005` | `JjDriver` 非破壊ベース解決・競合検査・カスケード `update-stale`・履歴フォールバック `diff` | `REQ-05` | `agent_drivers` | `WorkspaceTaskLedger` / `StackedTaskManager` のカスケード同期と `diff` |
| `D-2006` | `JjTransactionSession` と `op restore` 付き非再入ロック安全原子トランザクション境界 | `REQ-05` | `agent_drivers` | `BoardMainlineIntegrator`・`PlanSquashService` の複合 `jj` 原子実行 |
| `D-2007` | 汎用 `SessionLifecyclePolicy`・自律タスクステップ上限区分・遅延事後学習投入 API | `REQ-04` | `agent_runtime` | `'card:*'` / `'task:*'` セッションの退避免除・軌道回収・完了時学習投入 |
| `D-2008` | `VfsAclPolicyBuilder` 保護パス寄与・`PersonaUsageGuard`・動的プロンプト断片合成 | `REQ-04` | `agent_runtime` | `/workspace/board` Read-Only 保護・担当中ペルソナ削除拒否・プロンプト分離 |
| `D-2009` | コア `SharedBoard` / `Persona` ディレクトリ再編と旧 `src/board/` 完全撤去 | `REQ-01`, `REQ-04` | `agent_domain`, `agent_drivers`, `agent_runtime` | コア 3 パッケージからの `src/board/` 完全消滅（全 32 ファイル仕分け） |
| `D-2010` | Ring 1 `SystemService` / `SystemServiceHost` マウント契約・動的 `AcpSyscallDescriptor`・`TaskBoundRpcDelegate` | `REQ-03` | `agent_runtime`, `agent_acp` | `KanbanSystemService` のマウント／19 RPC／通知／`taskId` 委譲実装 |
| `D-2011` | `AcpServerConfig`・`agent_os_daemon --no-kanban`・`acp_cli_client --no-kanban` ライフサイクル | `REQ-03`, `REQ-07` | `agent_acp`, `agent_wire`, `agent_workbench` | デフォルト有効・`--no-kanban` 完全無効・逆順 `dispose()` |

---

## 1. 8 パッケージ Pub Workspace DAG とコア層カンバン非依存境界（`REQ-01`）

D-2001: 8 パッケージ Pub Workspace DAG と `agent_wire` / `agent_domain` カンバン完全分離境界

### 1.1 Pub Workspace 8 パッケージ厳密依存表（有向非巡回グラフ）

ルート `pubspec.yaml` の `workspace:` に `packages/agent_kanban` を追加し、8 パッケージ間の依存関係を以下の厳密な単方向 DAG に固定する。**循環依存を構造的に不可能にするため、Ring 1 サービス抽象（`SystemService`, `SystemServiceHost`, `ServiceRpcRegistrar`, `ServiceSyscallDisplayDescriptor`, `TaskBoundRpcDelegate` 等）は `agent_runtime` に定義し、`agent_kanban` は `agent_acp` および `agent_workbench` に一切依存しない**。

| パッケージ | Ring / 役割 | Workspace 内依存（`pubspec.yaml` `dependencies`） | 外部パッケージ依存 | カンバン依存可否 |
| :--- | :--- | :--- | :--- | :--- |
| `packages/agent_wire` | 純粋ワイヤ契約・ランチャ共通部品 | （なし: 0 件） | `path` | **禁止**（`E3-6`） |
| `packages/agent_kernel` | Ring 0 TCB（VFS・CSpace・SyscallGate・PolicyPipeline） | `agent_wire` | `collection`, `crypto`, `meta`, `path` | **禁止**（`E3-1`, `E3-6`） |
| `packages/agent_domain` | コア純粋ドメインモデル（Session・Persona・SharedBoard・Context） | `agent_wire`, `agent_kernel` | `crypto`, `meta`, `path` | **禁止**（`E3-6`） |
| `packages/agent_drivers` | I/O・LLM・MCP・純粋 `JjDriver`・`SharedBoardStore` | `agent_wire`, `agent_kernel`, `agent_domain` | `crypto`, `ffi`, `glob`, `html`, `http`, `path`, `yaml` | **禁止**（`E3-2`, `E3-6`） |
| `packages/agent_runtime` | Ring 2 ランタイム・セッション管理・Ring 1 `SystemService` 契約 | `agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers` | `meta`, `path` | **禁止**（`E3-6`） |
| `packages/agent_kanban` | **新規 Ring 1 `SystemService`**（BoardCard・StackedTask・本流統合・RPC） | `agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime` | `meta`, `path`, `yaml` | **カンバン実装正本** |
| `packages/agent_acp` | ACP デーモン (`agent_os_daemon`) & CLI (`acp_cli_client`) Composition Root | `agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime`, `agent_kanban` | `args`, `path`, `stream_channel` | Composition Root / CLI クライアントのみ |
| `packages/agent_workbench` | Pure-Wire ローカル Web ワークベンチ (`bin/acp_kanban_app.dart` / `KanbanCliRunner`) | `agent_wire`（**これ以外の Workspace 依存禁止**: `E3-4`） | `args`, `path`, `stream_channel` | Pure-Wire クライアント表現のみ |

```mermaid
flowchart TD
  wire["agent_wire"]
  kernel["agent_kernel (Ring 0 TCB)"]
  domain["agent_domain"]
  drivers["agent_drivers (Pure JjDriver)"]
  runtime["agent_runtime (Ring 2 + Ring 1 Service Contracts)"]
  kanban["agent_kanban (Ring 1 SystemService)"]
  acp["agent_acp (agent_os_daemon & acp_cli_client)"]
  workbench["agent_workbench (acp_kanban_app Pure-Wire)"]

  kernel --> wire
  domain --> wire
  domain --> kernel
  drivers --> wire
  drivers --> kernel
  drivers --> domain
  runtime --> wire
  runtime --> kernel
  runtime --> domain
  runtime --> drivers
  kanban --> wire
  kanban --> kernel
  kanban --> domain
  kanban --> drivers
  kanban --> runtime
  acp --> wire
  acp --> kernel
  acp --> domain
  acp --> drivers
  acp --> runtime
  acp --> kanban
  workbench --> wire
```

### 1.2 `packages/agent_wire` からのカンバン固有要素完全除去仕様

コア 5 パッケージの `lib/**`（コメント除く実コード）から禁止識別子・ワイヤ文字列（`BoardCard`, `Kanban`, `kanban`, `_fm_agent_os/board_`, `_fm_agent_os/stack_`, `StackedTask`, `ws-card-` 等；ただしコア機能である `SharedBoard` / `shared_board_*` は除く）を 0 件にするため、`packages/agent_wire` に以下の 3 変更を加える。

#### (1) `packages/agent_wire/lib/src/acp_protocol_constants.dart`
- `AcpMethods` から以下 **19 個の実在メソッド定数**を**削除**する：
  - カンバン系 14 種（実コード L45-60）：
    1. `boardList` (`'_fm_agent_os/board_list'`)
    2. `boardCreate` (`'_fm_agent_os/board_create'`)
    3. `boardUpdate` (`'_fm_agent_os/board_update'`)
    4. `boardReorder` (`'_fm_agent_os/board_reorder'`)
    5. `boardDecomposePreview` (`'_fm_agent_os/board_decompose_preview'`)
    6. `boardBatchCreate` (`'_fm_agent_os/board_batch_create'`)
    7. `boardTransition` (`'_fm_agent_os/board_transition'`)
    8. `boardAnswerInput` (`'_fm_agent_os/board_answer_input'`)
    9. `boardRunReview` (`'_fm_agent_os/board_run_review'`)
    10. `boardRetryIntegrate` (`'_fm_agent_os/board_retry_integrate'`)
    11. `boardArchive` (`'_fm_agent_os/board_archive'`)
    12. `boardDelete` (`'_fm_agent_os/board_delete'`)
    13. `boardBatchDelete` (`'_fm_agent_os/board_batch_delete'`)
    14. `boardPlanSquash` (`'_fm_agent_os/board_plan_squash'`)
  - 積層タスク系 5 種（実コード L23-27）：
    1. `stackList` (`'_fm_agent_os/stack_list'`)
    2. `stackCreate` (`'_fm_agent_os/stack_create'`)
    3. `stackUpdate` (`'_fm_agent_os/stack_update'`)
    4. `stackEdit` (`'_fm_agent_os/stack_edit'`)
    5. `stackSync` (`'_fm_agent_os/stack_sync'`)
- `AcpNotifications` から `boardEvent`（`'_fm_agent_os/board_event'`、実コード L85）を**削除**する（`sharedBoardEvent = '_fm_agent_os/shared_board_event'` はコア `SharedBoard` 用として残留）。
- `AcpMetaKeys.taskId`（`'fm_agent_os/taskId'`、実コード L116）は**汎用タスク束縛メタキーとして `agent_wire` に残留**させる。これにより、`SessionPromptRpcHandlers.onSessionPrompt` はカンバンサービス非マウント時でも `_meta["fm_agent_os/taskId"]` 指定を検知し、副作用ゼロで Fail-Closed 拒否できる（[D-2010] §6.3）。
- 削除したワイヤ定数の移設先：
  1. `packages/agent_kanban/lib/src/wire/kanban_rpc_constants.dart` に `abstract final class KanbanRpcMethods`（上記 19 定数）および `abstract final class KanbanRpcNotifications`（`boardEvent = '_fm_agent_os/board_event'`）として定義し、`package:agent_kanban/agent_kanban.dart` から公開する。`packages/agent_acp` 内の CLI スラッシュコマンド（`cli_kanban_read_commands.dart`, `cli_kanban_mutation_commands.dart`, `cli_vcs_and_growth_commands.dart`）はこれを参照する。
  2. `packages/agent_workbench` は `E3-4`（`agent_wire` のみ依存可）を守るため、`packages/agent_workbench/lib/src/kanban_wire_constants.dart` に Pure-Wire クライアント定数として同一文字列リテラルを保持し、1:1 一致を自動テスト（`REQ-07` 条件 2）で担保する。

#### (2) `packages/agent_wire/lib/src/shared_daemon_launcher.dart`
実在の `SharedDaemonLauncher.resolve`（L29-83）から `int? kanbanMaxSteps` 引数を撤去し、汎用 `List<String> extraDaemonArgs = const <String>[]` に置き換える（L16 の doc comment 内の `KanbanCliRunner` 言及も汎用表記に改める）。

```dart
final class SharedDaemonLauncher {
  const SharedDaemonLauncher._();

  static SharedDaemonLaunchSpec? resolve({
    String? explicitDaemonPath,
    String? botHome,
    String? defaultModel,
    String? model,
    String? reasoningEffort,
    String? ollamaUrl,
    int? maxSteps,
    int? maxSyscalls,
    List<String> skillsDirs = const <String>[],
    int? maxContextTokens,
    List<String> mcpServerArgs = const <String>[],
    List<String> extraDaemonArgs = const <String>[],
    String? resolvedExecutableOverride,
    String? currentDirectoryOverride,
    Uri? scriptUriOverride,
  });
}
```
- `extraArgs` 構築時（L82 の `mcpServerArgs` 展開直後）に `for (final arg in extraDaemonArgs) if (arg.trim().isNotEmpty) arg.trim()` を順序保持で連結し、`SharedDaemonLaunchSpec(executable: ..., arguments: ...)` を返す。
- 呼び出し側の更新：
  - `AcpCliRunner.resolveDaemonLaunch`（`packages/agent_acp/lib/src/cli/acp_cli_runner.dart` L62）: 既存の `int? kanbanMaxSteps` 引数を維持しつつ新規 `bool noKanban = false` を追加し、`extraDaemonArgs: <String>[if (kanbanMaxSteps != null) ...<String>['--kanban-max-steps', '$kanbanMaxSteps'], if (noKanban) '--no-kanban']` として `SharedDaemonLauncher.resolve` に渡す。
  - `KanbanCliRunner.resolveDaemonLaunch`（`packages/agent_workbench/lib/src/kanban_cli_runner.dart` L33）: 既存の `int? kanbanMaxSteps` を `extraDaemonArgs: <String>[if (kanbanMaxSteps != null) ...<String>['--kanban-max-steps', '$kanbanMaxSteps']]` に変換して `SharedDaemonLauncher.resolve` に渡す（`acp_kanban_app` の CLI 引数互換を 100% 維持）。

#### (3) `packages/agent_wire/lib/src/wire_json_params_reader.dart`
`WireJsonParamsReader.requireCardId`（実コード L394-410）を撤去し、特定ドメイン語を含まない汎用フォールバック文字列読取メソッドへ置換する。

```dart
/// Reads a required non-empty string from [primaryKey], falling back to
/// [fallbackKey] when [primaryKey] is absent or blank.
String requirePrimaryOrFallbackString({
  required String primaryKey,
  required String fallbackKey,
  String? message,
  Object? data,
}) {
  final resolved =
      optionalNonEmptyString(primaryKey, message: message, data: data) ??
          optionalNonEmptyString(fallbackKey, message: message, data: data);
  if (resolved == null) {
    fail(
      message ?? '$errorPrefix${labelOf(primaryKey)} must be a non-empty string.',
      data: data,
    );
  }
  return resolved;
}
```
- `requireCardId` 拡張メソッドは `packages/agent_kanban` および `packages/agent_workbench` 側にのみ定義する。

### 1.3 `packages/agent_domain` の移設ファイルとコア残留モデル一覧

- `packages/agent_domain` から `packages/agent_kanban` へ移設・撤去する全 8 ファイル：
  1. `lib/src/board_card.dart`
  2. `lib/src/board/ao_dev_card_header.dart`
  3. `lib/src/board/board_card_model.dart`
  4. `lib/src/board/board_discussion_and_prompt.dart`
  5. `lib/src/board/board_enums.dart`
  6. `lib/src/board/board_state_machine.dart`
  7. `lib/src/board/card_budget.dart`
  8. `lib/src/stacked_task.dart`
- `packages/agent_domain/pubspec.yaml` の `description` から `(BoardCard, StackedTask, ...)` 表記を除去し、`lib/agent_domain.dart` から `export 'src/board_card.dart';` と `export 'src/stacked_task.dart';` を除去する。
- **`packages/agent_domain/lib/` に残留するコア純粋モデル一覧（全 9 ファイル）**：
  1. `lib/agent_domain.dart`（下記 8 モジュール + `ExecutionPriority` 再公開）
  2. `lib/src/chat_timeline_entry.dart`（`ChatTimelineEntry`, `ChatTimelineEntryKind`）
  3. `lib/src/context_assembler.dart`（`ContextAssembler`, セグメント構築）
  4. `lib/src/execution_roots.dart`（`ExecutionMode`, `SessionRunPhase`, `ExecutionRoots`）
  5. `lib/src/persona_manifest.dart`（`PersonaManifest`）
  6. `lib/src/session_key.dart`（`SessionKey`）
  7. `lib/src/shared_board_document.dart`（`SharedBoardDocument` — Bot 協調用コア `SharedBoard`）
  8. `lib/src/skill_maturity_evaluator.dart`（`SkillMaturityEvaluator`）
  9. `lib/src/stop_reason.dart`（`StopReason`）

### 1.4 設計根拠と棄却した代替案
- **採用理由**: Ring 1 `SystemService` 契約を `agent_runtime` に置くことで、`agent_kanban` が `agent_acp` に依存せずに済み、`agent_acp`（`agent_os_daemon` / `acp_cli_client` の Composition Root）が既定で `agent_kanban` をマウントしつつ `--no-kanban` 時は未マウントで起動する単方向 DAG が成立する。また `agent_workbench`（`acp_kanban_app`）は `agent_wire` のみに依存し続けるため `E3-4` を完全に満たす。
- **棄却した代替案**: `SystemService` 契約を `agent_acp` に定義する案は、`agent_kanban -> agent_acp` と `agent_acp -> agent_kanban` の循環依存を生むため棄却した。

### 1.5 異常系・境界条件と `REQ-01` 確認手順
- **異常系・境界条件**:
  - コア 5 パッケージまたは `agent_workbench` が誤って `package:agent_kanban/...` を import した場合、Pub Workspace 依存解決および `dart analyze` で即座にエラーとなり、`E3-4` / `E3-6` 純粋性テストでも機械的に拒否される。
  - `SharedDaemonLauncher.resolve(extraDaemonArgs: const [])` に空リストまたは空白要素を渡した場合は空トークンを混入させず、従来と完全同一の引数配列を返す。
- **`REQ-01` 確認手順**:
  1. 全 8 パッケージに対する `dart pub get` および `dart analyze` がエラー・警告 0 件で成功することを確認する。
  2. `packages/agent_acp/test/stage3_architecture_and_purity_test.dart` の `E3-1`・`E3-4`・新規 `E3-6` を実行し、コア 5 パッケージおよび `agent_workbench` の `pubspec.yaml` と `lib/**`（コメント除去後）に `package:agent_kanban/` 依存および禁止シンボル（`BoardCard`, `BoardColumnKind`, `BoardStateMachine`, `AoDevCardHeader`, `CardBudget`, `BoardCoordinator`, `WorkspaceTaskLedger`, `StackedTask`, `Kanban`, `kanban`, `sys_dispatch_card`, `sys_board_`, `sys_task_stack`, `_fm_agent_os/board_`, `_fm_agent_os/stack_`, `ws-card-` 等）が 0 件であることを確認する。

---

## 2. Ring 0 `resourceScope` 付き Capability 照合と横昇格防止（`REQ-02`）

D-2002: Ring 0 `resourceScope` 付き Capability 照合と `'svc:*'` 非アンビエント分離規則

### 2.1 セキュリティ脅威分析（実コード `CapabilityTable` における横昇格経路の完全封鎖）

実コード `packages/agent_kernel/lib/src/capability.dart` および `packages/agent_runtime/lib/src/syscalls/` の精査により、`resourceScope` 導入時に必ず塞がなければならない **3 つの権限横昇格（Privilege Escalation）経路**が確認された：

1. **`CapabilityTable.hasRightForContext` の異スコープ横断フォールバック（`capability.dart` L210-224）**:
   実コード L218-222 は `primary = _entries[handle]` が `right` を持たない場合、`for (final entry in _entries.values) { if (entry.resourceScope != primary.resourceScope && entry.allows(right)) return true; }` を実行する。
   もし `chat:group` セッションの CSpace に `('/workspace', {read, vcsRead, llmInfer, memManage})` と `('svc:shared_board', {read, writeCow})`（または `'svc:kanban'` の `{read, writeCow}`）を同居させたまま、`requiredScope == null` の `sys_write_file` / `sys_edit_block`（`requiredRight: CapRight.writeCow`）を従来の条件で判定すると、`'svc:shared_board' != '/workspace'` のフォールバックが成立し、**`/workspace` 上の任意ファイル書込へ横昇格してしまう**。
2. **`CapabilityTable.allRights` の全スコープ単純和集合（`capability.dart` L168-174）**:
   - `deriveForChild`（`capability.dart` L254 `final parentUnion = allRights;`）
   - `SkillRegistry.checkAccess`（`skill_registry.dart` L357 `final granted = cspace.allRights;`）
   - `SyscallCatalog.filterSchemasForPcb`（`syscall_catalog.dart` L799 `final cspaceRights = pcb.cspace.allRights;` および L800 `hasWorkspaceOrSkillsOrExec`）
   これらが `'svc:*'` エントリの `CapRight.read` / `CapRight.writeCow` を含む単純和集合を参照すると、`/workspace` 書込権を持たない親から `/workspace` 書込権付き子プロセスを派生できたり、`W⊕N`（Workspace ⊕ Net）隔離判定が誤作動したり、権限外のツールスキーマが露出する。
3. **`SyscallAccessGuard.wrap` における `SyscallDefinition` 再構築（`syscall_access_guard.dart` L173-199）**:
   `SyscallAccessGuard.wrap` は全フィールドを明示コピーして新しい `SyscallDefinition` を返すため、`requiredScope: definition.requiredScope` の転記を必須としないとガード付き syscall の Ring 0 スコープ検査が失われる。

### 2.2 Ring 0 `'svc:*'` サービススコープ分離不変条件（Non-Ambient Service Scope Partition）

Ring 0 `CapRight` enum（`read`, `writeCow`, `exec`, `vcsRead`, `vcsTx`, `llmInfer`, `admin`, `memManage`, `procSpawn`, `procSelf`, `ipc`, `netRead`, `mcpCall`, `requestApproval`, `skillGrow` の全 15 値）にカンバン等のサービス固有 enum 値は一切追加せず、`CapabilityTable` の `resourceScope` を以下の 2 領域に直交分割する：

- **非サービス（アンビエント／コア資源）スコープ**: `'svc:'` で始まらないスコープ（`'/workspace'`, `'/workspace/...'`, `'net:public_readonly'`, `'mcp:session'`）。既存の `hasRightForContext` 異スコープ合成（例: `primary` が `'/workspace'` の LeadAgent が `'mcp:session'` エントリの `CapRight.mcpCall` を行使する動作）を 100% 維持する。
- **隔離サービススコープ（Isolated Service Scopes）**: `'svc:'` で始まるスコープ（例: `'svc:shared_board'`, `'svc:kanban'`, `'svc:echo_test'`）。
  - **不変条件 S-1（非アンビエント性）**: `isServiceScope(entry.resourceScope) == true` のエントリは、`requiredScope == null` の syscall に対しては **`handle` がそのエントリ自身を指している場合であっても絶対に権限を充足しない**。
  - **不変条件 S-2（厳密スコープ一致）**: `requiredScope != null` の syscall は、`context.capHandle` が CSpace 内の実在エントリを指し、かつ CSpace 内に `entry.resourceScope == requiredScope && entry.allows(requiredRight)` を満たすエントリが存在するときのみ許可される。
  - **不変条件 S-3（減衰派生とスキル検査のスコープ隔離）**: `nonServiceRights` は `!isServiceScope(entry.resourceScope)` のエントリのみの権限和集合を返す。`deriveForChild` は `isServiceScope(resourceScope)` が `false` のとき `nonServiceRights` を親上限とし、`true` のとき `rightsForScope(resourceScope)` のみを親上限とする。

### 2.3 Ring 0 型シグネチャと厳密判定アルゴリズム

#### (1) `packages/agent_kernel/lib/src/syscall_contracts.dart`
実在の `SyscallDefinition`（L99-129）にオプショナルな `this.requiredScope`（`String?`、既定 `null`）を追加する（`dart:io` 非依存、`E3-1` 厳守）。

```dart
class SyscallDefinition {
  const SyscallDefinition({
    required this.name,
    required this.requiredRight,
    this.requiredScope,
    required this.kind,
    this.applyIoCap = true,
    this.cappedTextFields = const <String>[],
    this.validateArgs,
    this.normalizeArgs,
    this.checkPreconditions,
    this.evaluatePolicy,
    this.approvalPreviewBuilder,
    this.approvalSignatureBuilder,
    this.resultSummaryBuilder,
    required this.handler,
  });

  final String name;
  final CapRight requiredRight;

  /// Optional isolated resource/service scope (e.g. `'svc:shared_board'`, `'svc:kanban'`).
  /// When non-null, CSpace must contain an entry with this exact `resourceScope`
  /// granting [requiredRight] ([D-2002]).
  final String? requiredScope;

  final String kind;
  final bool applyIoCap;
  final List<String> cappedTextFields;
  final SyscallArgValidator? validateArgs;
  final SyscallArgsNormalizer? normalizeArgs;
  final SyscallPreconditionChecker? checkPreconditions;
  final SyscallPolicyEvaluator? evaluatePolicy;
  final ApprovalPreviewBuilder? approvalPreviewBuilder;
  final String Function(Map<String, dynamic> args)? approvalSignatureBuilder;
  final SyscallResultSummaryBuilder? resultSummaryBuilder;
  final SyscallHandler handler;
}
```

#### (2) `packages/agent_kernel/lib/src/capability.dart` および `skill_registry.dart`

```dart
class CapabilityTable {
  /// Prefix identifying isolated Ring 1 / runtime service capability scopes ([D-2002]).
  static const String serviceScopePrefix = 'svc:';

  /// Returns `true` when [resourceScope] belongs to the isolated service partition (`'svc:*'`).
  static bool isServiceScope(String resourceScope) =>
      resourceScope.startsWith(serviceScopePrefix);

  /// Union of [CapRight]s across NON-service entries (`!isServiceScope(entry.resourceScope)`).
  Set<CapRight> get nonServiceRights {
    final out = <CapRight>{};
    for (final entry in _entries.values) {
      if (!isServiceScope(entry.resourceScope)) {
        out.addAll(entry.rights);
      }
    }
    return Set<CapRight>.unmodifiable(out);
  }

  /// Union of [CapRight]s granted specifically for an exact [resourceScope].
  Set<CapRight> rightsForScope(String resourceScope) {
    final out = <CapRight>{};
    for (final entry in _entries.values) {
      if (entry.resourceScope == resourceScope) {
        out.addAll(entry.rights);
      }
    }
    return Set<CapRight>.unmodifiable(out);
  }

  /// Returns `true` when this CSpace grants [right] under [requiredScope]
  /// (or under [nonServiceRights] when [requiredScope] is `null`).
  bool allowsScopedRight(CapRight right, {String? requiredScope}) {
    if (requiredScope != null) {
      return rightsForScope(requiredScope).contains(right);
    }
    return nonServiceRights.contains(right);
  }

  /// Scope-aware Ring 0 capability check ([D-2002]).
  ///
  /// - Rejects unknown [handle] (`_entries[handle] == null`).
  /// - When [requiredScope] != null: returns `true` iff an entry in this CSpace has
  ///   `entry.resourceScope == requiredScope && entry.allows(right)`.
  /// - When [requiredScope] == null: evaluates only non-service entries
  ///   (`!isServiceScope(entry.resourceScope)`), preserving exact [hasRightForContext]
  ///   semantics across `'/workspace'`, `'net:public_readonly'`, and `'mcp:session'`
  ///   while guaranteeing `'svc:*'` entries NEVER escalate to ambient syscalls.
  bool hasScopedRightForContext(
    CapHandle handle,
    CapRight right, {
    String? requiredScope,
  }) {
    final primary = _entries[handle];
    if (primary == null) {
      return false;
    }

    if (requiredScope != null) {
      if (primary.resourceScope == requiredScope && primary.allows(right)) {
        return true;
      }
      for (final entry in _entries.values) {
        if (entry.resourceScope == requiredScope && entry.allows(right)) {
          return true;
        }
      }
      return false;
    }

    if (!isServiceScope(primary.resourceScope) && primary.allows(right)) {
      return true;
    }
    for (final entry in _entries.values) {
      if (!isServiceScope(entry.resourceScope) &&
          entry.resourceScope != primary.resourceScope &&
          entry.allows(right)) {
        return true;
      }
    }
    return false;
  }

  /// Backward-compatible ambient check; delegates to [hasScopedRightForContext]
  /// with `requiredScope: null` so `'svc:*'` entries cannot satisfy ambient checks
  /// (including `SyscallGate` Stage 4 `CapRight.requestApproval`).
  bool hasRightForContext(CapHandle handle, CapRight right) =>
      hasScopedRightForContext(handle, right);
}
```
- `CapabilityTable.deriveForChild`（`capability.dart` L231-289）の更新：
  - L238 の `STAGE2_READONLY_CHILD_LOCK` 検査（`EPERM: STAGE2_READONLY_CHILD_LOCK`）は完全維持する。
  - L254 の `final parentUnion = allRights;` を `final parentUnion = isServiceScope(resourceScope) ? rightsForScope(resourceScope) : nonServiceRights;` に変更する。不足時は従来どおり `EPERM: CAPABILITY_ATTENUATION_VIOLATION` を返す。
- `SkillRegistry.checkAccess`（`packages/agent_kernel/lib/src/skill_registry.dart` L357）の更新：
  - `final granted = cspace.nonServiceRights;` を参照する（`misc/skills/ao-dev-kanban/SKILL.md` の `required_capabilities: [read, vcsRead]` は `/workspace` の `nonServiceRights` で正当に充足される）。

#### (3) `packages/agent_kernel/lib/src/syscall_policy_pipeline.dart` および `syscall_access_guard.dart`
- `SyscallPolicyPipeline.evaluateStages1To4` の **Stage 2 初回検査**（L182-199）および **`_applyHookBeforeResult` の `HookModifyArgs` 適用後 Stage 1/2 再検証**（L384-403）の双方を `hasScopedRightForContext` に統一する：
  ```dart
  final hasCapability = pcb.cspace.hasScopedRightForContext(
    context.capHandle,
    definition.requiredRight,
    requiredScope: definition.requiredScope,
  );
  if (!hasCapability) {
    final scopeSuffix = definition.requiredScope != null
        ? ' in scope "${definition.requiredScope}"'
        : '';
    return SyscallPolicyEvaluation.failure(
      error: SyscallError(
        code: SyscallErrorCode.eperm,
        reason: 'CAPABILITY_DENIED',
        message:
            'Capability "${context.capHandle.id}" lacks right "${definition.requiredRight.name}"$scopeSuffix for $syscallName.',
        recoverable: false,
        details: definition.requiredScope == null
            ? null
            : <String, dynamic>{
                'syscall': syscallName,
                'requiredRight': definition.requiredRight.name,
                'requiredScope': definition.requiredScope,
              },
      ),
      errorDecision: AuditDecision.deniedByPolicy,
      definition: definition,
      normalizedArgs: currentArgs, // (`nextArgs` inside HookModifyArgs branch)
    );
  }
  ```
- **副作用ゼロ・監査保証**: Stage 2 / `HookModifyArgs` 再検証の拒否は `AuditDecision.deniedByPolicy` として `SyscallGate` Stage 8 `syscalls.jsonl` に記録され、Stage 4（承認待ち）および Stage 5（ハンドラ実行）には一切到達しない。
- `SyscallAccessGuard.wrap`（`packages/agent_runtime/lib/src/syscalls/syscall_access_guard.dart` L173-199）の返却 `SyscallDefinition(...)` に **`requiredScope: definition.requiredScope`** を追加する。

### 2.4 設計根拠と棄却した代替案
- **採用理由**: Ring 0 `CapRight` を純粋な操作権 15 種に保ったまま `'svc:*'` 非アンビエント分離規則を導入することで、Ring 0 TCB（`agent_kernel`）は将来追加される任意の Ring 1 サービス名を知ることなく、サービス間および `/workspace` への横昇格を数学的に阻止できる。
- **棄却した代替案**: `CapRight` に `kanbanRead` / `kanbanWrite` を追加する案は `REQ-01`（Ring 0 からのカンバン知識完全排除）に反するため棄却した。

### 2.5 異常系・権限不足時の振る舞いと `REQ-02` 確認手順
- **異常系・境界条件**:
  - 無効な `CapHandle` を渡した場合: `primary == null` により `requiredScope` の有無にかかわらず `EPERM: CAPABILITY_DENIED` で拒否される。
  - `'svc:kanban'` に `{CapRight.read, CapRight.writeCow}` を持つ `chat:group` プロセスが `sys_edit_block` / `sys_write_file`（`requiredRight: CapRight.writeCow, requiredScope: null`）を呼び出した場合: `isServiceScope('svc:kanban') == true` のため横昇格せず Stage 2 で `EPERM: CAPABILITY_DENIED` となる。
  - `'svc:kanban'` を持たない Ring 3 子ワーカーや `isConsultSession` セッションが `sys_board_list`（`requiredRight: CapRight.read, requiredScope: 'svc:kanban'`）を直接 `SyscallGate.invoke` した場合: `/workspace` の `CapRight.read` を持っていても `EPERM: CAPABILITY_DENIED` で Fail-Closed 拒否される。
- **`REQ-02` 確認手順**:
  1. `packages/agent_kernel/test/` にて、(a) `requiredScope: null` の既存テスト全件通過、(b) `'svc:kanban'` / `'svc:shared_board'` からの `requiredScope: null` 横昇格拒否と `deriveForChild('/workspace', {writeCow})` の `EPERM: CAPABILITY_ATTENUATION_VIOLATION` 拒否、(c) `SyscallPolicyPipeline.evaluateStages1To4` の Stage 2 初回検査および `HookModifyArgs` 書き換え後再検証での `EPERM: CAPABILITY_DENIED` を単体テストで検証する。
  2. `packages/agent_kernel/lib/` 内の `dart:io` import が `vfs_namespace.dart` 単一境界のみ（`E3-1`）であることを確認する。

---

## 3. 動的ツールスキーマ投影・CSpace スコープフィルタ・`chat:group` 権限正常化（`REQ-02`, `REQ-04`）

D-2003: 動的 `SyscallCatalog` 合成・スコープ対応スキーマフィルタ・`chat:group` CSpace 正常化・汎用 `[PASS]` ゲート

### 3.1 `SyscallCatalog` のコア純化と動的 `SyscallCatalogEntry` 合成

`packages/agent_runtime/lib/src/syscalls/syscall_catalog.dart` から以下を完全に撤去する：
- カンバン・積層タスク系 6 エントリ：`sys_task_stack`, `sys_dispatch_card` (`sysDispatchCardName`), `sys_board_transition` (`sysBoardTransitionName`), `sys_board_list` (`sysBoardListName`), `sys_board_update` (`sysBoardUpdateName`), `sys_board_reorder` (`sysBoardReorderName`)
- `SyscallExposurePolicy.requiresStackedTaskManagerOrStage3`、`SyscallSchemaBuildContext.hasStackedTaskManager`、`_staticStackedTaskSchema`、`_staticPersonaBoardSchemas`
- **コアに残留するペルソナ相談エントリ**: `sys_ask_persona`（`sysAskPersonaName`）は `PersonaConsultRunner.buildToolSchema()` を直接参照して `SyscallCatalog.entries` に残留させる。

#### (1) 実コード準拠の `SyscallExposurePolicy` / `SyscallCatalogEntry` 拡張

```dart
class SyscallExposurePolicy {
  const SyscallExposurePolicy({
    this.minStage = 1,
    this.allowedInBootstrapPhase = false,
    this.bootstrapPhaseOnly = false,
    this.allowedInRing2 = true,
    this.allowedInRing3 = true,
    this.allowedInWebResearcher = false,
    this.requiresWorkspaceNetIsolation = false,
    this.allowedInConsultSession = true,
    this.allowedInGroupChat = true,
    this.requiresBotModeTaskPhase = false,
    this.requiresSkillsMounted = false,
    this.requiresMcpManagerOrStage3 = false,
    this.requiresStructuredStopEnabled = false,
    this.opensPassGateOnMutation = false,
    this.exposeSchemaToLlm = true,
    this.includeInDefaultRequiredRights = true,
    this.customSchemaPredicate,
  });

  ...
  /// Optional predicate allowing a Ring 1 [SystemService] entry to express
  /// service-specific phase/stage visibility (e.g. `(ctx) => ctx.isStage3Team || ctx.roots.isBotMode`)
  /// without adding service-specific booleans to core [SyscallExposurePolicy] ([D-2003]).
  final bool Function(SyscallSchemaBuildContext ctx)? customSchemaPredicate;
}

class SyscallCatalogEntry {
  const SyscallCatalogEntry({
    required this.name,
    required this.requiredRight,
    this.requiredScope,
    required this.exposure,
    this.schemaBuilder,
    this.definitionBuilder,
  });

  final String name;
  final CapRight requiredRight;

  /// Optional capability scope matched via `pcb.cspace.allowsScopedRight` ([D-2002], [D-2003]).
  final String? requiredScope;

  final SyscallExposurePolicy exposure;
  final SyscallToolSchema? Function(SyscallSchemaBuildContext ctx)?
      schemaBuilder;
  final SyscallDefinition? Function(SyscallRuntimeBindContext ctx)?
      definitionBuilder;
}
```
- `SyscallSchemaBuildContext`（L54-94）および `SyscallRuntimeBindContext`（L98-110）に `final List<SyscallCatalogEntry> extensionEntries;`（既定 `const <SyscallCatalogEntry>[]`）を追加する。
- コア `SharedBoard` 3 ツール（`SyscallCatalog.entries` L593-623 および `buildSharedBoardSyscallDefinitions`）の権限・スコープ更新：
  - `sys_shared_board_list` (`sysSharedBoardListName`): `requiredRight: CapRight.read`, `requiredScope: 'svc:shared_board'`
  - `sys_shared_board_read` (`sysSharedBoardReadName`): `requiredRight: CapRight.read`, `requiredScope: 'svc:shared_board'`
  - `sys_shared_board_write` (`sysSharedBoardWriteName`): **`requiredRight: CapRight.writeCow`, `requiredScope: 'svc:shared_board'`**, `opensPassGateOnMutation: true`

#### (2) `SyscallCatalog` の動的合成・スコープ対応フィルタ・ゲート登録
```dart
final class SyscallCatalog {
  /// Core-only immutable ordered catalog (zero Kanban/StackedTask entries).
  static final List<SyscallCatalogEntry> entries = ...;

  /// Merges core [entries] with mounted Ring 1 service [extensionEntries].
  /// Throws [StateError] if any `entry.name` duplicates a core or prior extension name.
  static List<SyscallCatalogEntry> composeEntries([
    List<SyscallCatalogEntry> extensionEntries = const <SyscallCatalogEntry>[],
  ]);

  /// Builds phase- and stage-appropriate [SyscallToolSchema]s across
  /// `composeEntries(ctx.extensionEntries)` + `ctx.extraToolSchemas`.
  static List<SyscallToolSchema> buildSchemasForPhase(
    SyscallSchemaBuildContext ctx,
  );

  /// Deterministically filters [allSchemas] to the exact subset callable by [pcb]
  /// checking `(requiredRight, requiredScope)` via `pcb.cspace.allowsScopedRight(...)`
  /// and returning schemas sorted lexicographically (`a.name.compareTo(b.name)`).
  static List<SyscallToolSchema> filterSchemasForPcb({
    required ProcessControlBlock pcb,
    required List<SyscallToolSchema> allSchemas,
    Map<String, CapRight>? requiredRightsBySyscall,
    Map<String, String?>? requiredScopesBySyscall,
    List<SyscallCatalogEntry> extensionEntries = const <SyscallCatalogEntry>[],
    bool alwaysExposeSkillReadTools = false,
    bool isConsultSession = false,
    bool isGroupChatSession = false,
  });

  /// Registers active [SyscallDefinition]s from `composeEntries(ctx.extensionEntries)`
  /// plus `ctx.definitions` and [extraSyscalls] onto [gate].
  static void registerDefinitionsToGate({
    required SyscallGate gate,
    required SyscallRuntimeBindContext ctx,
    List<SyscallDefinition> extraSyscalls = const <SyscallDefinition>[],
  });

  /// Derives the set of tool names with `exposure.opensPassGateOnMutation == true`
  /// across core [entries] and [extensionEntries].
  static Set<String> passGateOpeningToolNames([
    List<SyscallCatalogEntry> extensionEntries = const <SyscallCatalogEntry>[],
  ]);
}
```
- **`filterSchemasForPcb` における `W⊕N` 隔離とスコープ検査の重要修正（L799-870）**:
  1. L800 の `hasWorkspaceOrSkillsOrExec` 判定は `pcb.cspace.nonServiceRights` を使用する（万一サービススコープエントリが存在しても `webResearcher` 等の `W⊕N` 判定と干渉しない）。
  2. L866-869 の権限照合を以下に変更する：
     ```dart
     final reqRight = rightsMap[name] ?? entry?.requiredRight;
     final reqScope = scopesMap?[name] ?? entry?.requiredScope;
     if (reqRight != null &&
         !pcb.cspace.allowsScopedRight(reqRight, requiredScope: reqScope)) {
       continue;
     }
     ```
  3. L874 の `filtered.sort((a, b) => a.name.compareTo(b.name));` を維持し、Prefix KV キャッシュ安定性を保証する。
- **`SessionContextCompiler.buildLeadToolSchemas`（`session_context_compiler.dart` L418-423）の更新**:
  `extensionEntries.isEmpty && !isStage2 && phase != SessionRunPhase.bootstrap && !isConsultSession && !isGroupChatSession` のときのみ既存の Stage 1 非フィルタ順序 `allSchemas` を返し、`extensionEntries.isNotEmpty` の場合は Stage 1 でも必ず `SyscallCatalog.filterSchemasForPcb` を通して `requiredScope` フィルタリングを強制する。

### 3.2 `SessionContextCompiler.buildLeadCSpace`・`chat:group` 権限正常化・Genesis `bootstrap -> task` 昇格規則

`packages/agent_runtime/lib/src/bootstrap/session_context_compiler.dart` の `buildLeadCSpace`（L273-325）および `compile` / `KernelBootstrap.reloadContext`（`kernel_bootstrap.dart` L803-855）を以下のように更新する：

```dart
static const CapHandle defaultSharedBoardCapHandle =
    CapHandle('cap_svc_shared_board');

/// Idempotently grants Bot Mode `'svc:shared_board'` and Ring 1 [extraServiceCapabilities]
/// onto [cspace] when transitioning into (or starting in) `SessionRunPhase.task` ([D-2003], RV-002).
static void grantTaskPhaseServiceCapabilities({
  required CapabilityTable cspace,
  required ExecutionRoots? roots,
  required SessionRunPhase runPhase,
  required bool isConsultSession,
  List<CapabilityEntry> extraServiceCapabilities = const <CapabilityEntry>[],
}) {
  if (runPhase != SessionRunPhase.task || isConsultSession) {
    return;
  }
  if (roots?.isBotMode ?? false) {
    cspace.grant(
      CapabilityEntry(
        handle: defaultSharedBoardCapHandle,
        resourceScope: 'svc:shared_board',
        rights: const <CapRight>{CapRight.read, CapRight.writeCow},
      ),
    );
  }
  for (final serviceCap in extraServiceCapabilities) {
    if (!CapabilityTable.isServiceScope(serviceCap.resourceScope)) {
      throw ArgumentError.value(
        serviceCap.resourceScope,
        'extraServiceCapabilities',
        'SystemService capability entries MUST use an isolated "svc:*" resourceScope.',
      );
    }
    cspace.grant(serviceCap);
  }
}

static CapabilityTable buildLeadCSpace({
  required int stage,
  ExecutionRoots? roots,
  SessionRunPhase runPhase = SessionRunPhase.task,
  CapabilityTable? customCspace,
  bool promoteServiceCapabilitiesOnCustomCspace = false,
  CapHandle workspaceHandle = defaultWorkspaceCapHandle,
  bool isConsultSession = false,
  bool isGroupChatSession = false,
  List<CapabilityEntry> extraServiceCapabilities = const <CapabilityEntry>[],
}) {
  if (customCspace != null) {
    if (promoteServiceCapabilitiesOnCustomCspace) {
      grantTaskPhaseServiceCapabilities(
        cspace: customCspace,
        roots: roots,
        runPhase: runPhase,
        isConsultSession: isConsultSession,
        extraServiceCapabilities: extraServiceCapabilities,
      );
    }
    return customCspace;
  }

  final CapabilityTable cspace;
  if (isConsultSession) {
    cspace = CapabilityTable(
      initialEntries: <CapabilityEntry>[
        CapabilityEntry(
          handle: workspaceHandle,
          resourceScope: '/workspace',
          rights: const <CapRight>{
            CapRight.read,
            CapRight.vcsRead,
            CapRight.llmInfer,
          },
        ),
      ],
    );
    return cspace;
  }

  if (isGroupChatSession) {
    // Group-chat sessions hold ZERO CapRight.vcsTx and ZERO CapRight.writeCow on '/workspace' ([D-2003]).
    cspace = CapabilityTable(
      initialEntries: <CapabilityEntry>[
        CapabilityEntry(
          handle: workspaceHandle,
          resourceScope: '/workspace',
          rights: const <CapRight>{
            CapRight.read,
            CapRight.vcsRead,
            CapRight.llmInfer,
            CapRight.memManage,
          },
        ),
      ],
    );
  } else if (stage >= 3) {
    cspace = CapabilityTable.stage3LeadAgent(workspaceHandle: workspaceHandle);
  } else if (stage == 2) {
    cspace = CapabilityTable.stage2LeadAgent(workspaceHandle: workspaceHandle);
  } else {
    cspace = CapabilityTable.stage1LeadAgent(handle: workspaceHandle);
    final baseEntry = cspace.lookup(workspaceHandle)!;
    cspace.grant(
      CapabilityEntry(
        handle: workspaceHandle,
        resourceScope: baseEntry.resourceScope,
        rights: <CapRight>{...baseEntry.rights, CapRight.memManage},
      ),
    );
  }

  grantTaskPhaseServiceCapabilities(
    cspace: cspace,
    roots: roots,
    runPhase: runPhase,
    isConsultSession: false,
    extraServiceCapabilities: extraServiceCapabilities,
  );

  return cspace;
}
```
- **Genesis `SessionRunPhase.bootstrap -> SessionRunPhase.task` 自動遷移時の `'svc:*'` 昇格付与規則（`RV-002`）**:
  - `KernelBootstrap` インスタンスに `final bool _hasExplicitCustomLeadCspace;`（`config.leadCspace != null` で初期化）ならびにサービス寄与フィールド一式（`_extraServiceCapabilities`, `_extensionCatalogEntries`, `_extraBotHomeReadOnlySubpaths`, `_extraBotHomeWritableExceptionSubpaths`, `_extraStage3ToolBullets`, `_customPostWorkerHint`, `_extraGroupChatActionHints`）を保持する。
  - `KernelBootstrap.reloadContext()` は `leadCspace: pcb.cspace` とあわせて **`promoteServiceCapabilitiesOnCustomCspace: !_hasExplicitCustomLeadCspace`** および上記サービス寄与フィールド一式を `contextCompiler.compile(...)` に渡す。
  - これにより、未初期化 Mode B Bot Home（Turn 1: `SessionRunPhase.bootstrap`、サービス Capability 未付与）で `sys_persona_bootstrap_commit` が成功し、Turn 2 開始時の `_handleBeforeTurnStart()` → `reloadContext()` で `SessionRunPhase.task` へ自動遷移する際、`!_hasExplicitCustomLeadCspace` が `true` であるため **`buildLeadToolSchemas` 実行前に `pcb.cspace` へ `defaultSharedBoardCapHandle`（`'svc:shared_board'`）および `_extraServiceCapabilities`（マウント時の `'svc:kanban'`）が `pcb.cspace.grant(...)` で冪等付与**され、遷移直後の Turn 2 から共有ボード・カンバンツールスキーマ露出と実行権限が欠落なく有効化される。
  - 反対に、`RetrospectiveRunner`・`PersonaConsultRunner`・`TaskDecompositionService` のように呼び出し元が明示的な減衰 CSpace（`config.leadCspace != null`）を指定して構築したセッションは `_hasExplicitCustomLeadCspace == true` となるため、`reloadContext()` が呼ばれても `'svc:shared_board'` や `_extraServiceCapabilities` が減衰 CSpace へ昇格付与されることは一切ない。
- **セキュリティ保証**:
  - `chat:group` セッションから `/workspace` の `CapRight.vcsTx` 間借りが完全に消滅する。`sys_tx_*`, `sys_jj_merge`, `sys_jj_integrate`, `sys_write_file`, `sys_edit_block` は `chat:group` の CSpace 自体に権限が存在しないため、スキーマ非露出かつ直接呼び出し時も Ring 0 `EPERM: CAPABILITY_DENIED` で拒否される。
  - Ring 1 サービスが誤って `'svc:*'` 以外のスコープ（例: `'/workspace'`）を `extraServiceCapabilities` に渡した場合は `ArgumentError` で即座に Fail-Closed 拒否される。

### 3.3 `LeadAgent` / `LeadingPassStreamGate` の `[PASS]` 抑制ゲート開放一般化

- `packages/agent_runtime/lib/src/runner/leading_pass_stream_gate.dart`（L28-33）:
  コンストラクタ引数名を `LeadingPassStreamGate({Set<String>? passGateOpeningTools})`（内部フィールド `_passGateOpeningTools`、既定値 `SyscallCatalog.passGateOpeningToolNames()`）に一般化する。
- `packages/agent_runtime/lib/src/process_runner.dart`（`LeadAgent` L23-39, L85-90）:
  `LeadAgent` コンストラクタに `Set<String>? passGateOpeningTools` を追加して `_passGate = LeadingPassStreamGate(passGateOpeningTools: passGateOpeningTools)` に渡す。`KernelBootstrap.create` は `SyscallCatalog.passGateOpeningToolNames(config.extensionCatalogEntries)` を渡す。これにより、コアに `Board` 名の静的ゲッターを持たずに `opensPassGateOnMutation: true` の全動的ツールで `[PASS]` ゲート開放が機能する。

### 3.4 異常系・状態失効時の振る舞いと `REQ-02` / `REQ-04` 確認手順
- **異常系・境界条件**:
  - 重複 syscall 名を登録する `SystemService` は `SyscallCatalog.composeEntries` の `StateError` でブートストラップ時に即時拒否される。
  - `--no-kanban` 時に `sys_dispatch_card` / `sys_board_*` / `sys_task_stack` を `SyscallGate.invoke` した場合、未登録のため Stage 1 で `EINVAL: UNKNOWN_SYSCALL`（`AuditDecision.invalidArgs`）が返る。
  - `KernelBootstrap.reloadContext()` 実行時は、保持しているサービス寄与フィールド一式（`_extraServiceCapabilities`, `_extensionCatalogEntries`, `_extraBotHomeReadOnlySubpaths`, `_extraBotHomeWritableExceptionSubpaths`, `_extraStage3ToolBullets`, `_customPostWorkerHint`, `_extraGroupChatActionHints`）を `SessionContextCompiler.compile` に引き継ぎ、かつ `!_hasExplicitCustomLeadCspace && compiled.runPhase == SessionRunPhase.task` の場合は `pcb.cspace` に `'svc:shared_board'`（Bot Mode 非相談時）および `_extraServiceCapabilities` を `grant` で冪等昇格させてから `buildLeadToolSchemas` を構築する（`RV-002`）。これにより、Mode B Genesis `bootstrap -> task` 自動遷移時にも世代リロード時にも CSpace スコープやツールスキーマが欠落せず、明示減衰 `config.leadCspace` セッションも昇格汚染されない。
- **`REQ-02` / `REQ-04` 確認手順**:
  1. `chat:group` セッションの CSpace で `cspace.rightsForScope('/workspace')` が `{read, vcsRead, llmInfer, memManage}` のみ（`vcsTx` 不在）であり、`cspace.rightsForScope('svc:shared_board')` が `{read, writeCow}` であることをテストで確認する。
  2. `KanbanSystemService` マウント時のみ `'svc:kanban'` が付与されて 6 ツールが辞書順露出し、未マウント時・Ring 3 子プロセス・`isConsultSession` セッションでは `'svc:kanban'` が付与されず 6 ツールが非露出＆`CAPABILITY_DENIED` / `UNKNOWN_SYSCALL` となることを確認する。
  3. 未初期化 Mode B Bot Home（Turn 1: `SessionRunPhase.bootstrap`）で `sys_persona_bootstrap_commit` を実行し、Turn 2 で `SessionRunPhase.task` に自動遷移した直後に、`pcb.cspace` に `'svc:shared_board'`（およびマウント時は `'svc:kanban'`）が付与され、`sys_shared_board_*` / `sys_board_*` が露出・実行可能になることを確認する。

---

## 4. `JjDriver` の純粋 VCS 機構（Mechanism）化（`REQ-05`）

### 4.1 `packages/agent_drivers` から撤去・移動するファイル一覧

D-2004: `JjDriver` 汎用名前付きワークスペース管理プリミティブとカンバンストア撤去

`packages/agent_drivers` からカンバンカード・積層タスク・本流マージ方針・プラン一括 Squash 方針をすべて撤去する。

| 現ファイルパス（`packages/agent_drivers/lib/`） | 処置 | 移設・変更先 |
| :--- | :--- | :--- |
| `src/board/board_card_frontmatter_schema.dart` | **撤去（移設）** | `packages/agent_kanban/lib/src/store/board_card_frontmatter_schema.dart` |
| `src/board/board_card_markdown_codec.dart` | **撤去（移設）** | `packages/agent_kanban/lib/src/store/board_card_markdown_codec.dart` |
| `src/board/board_card_store.dart` | **撤去（移設）** | `packages/agent_kanban/lib/src/store/board_card_store.dart` |
| `src/board/shared_board_store.dart` | **コア内移動** | `packages/agent_drivers/lib/src/shared_board/shared_board_store.dart`（`src/board/` 完全削除、[D-2009]） |
| `src/jj/jj_mainline_card_integrator.dart` | **撤去（移設）** | `packages/agent_kanban/lib/src/jj/jj_mainline_card_integrator.dart`（[D-2006] の `JjDriver.runAtomicOps` / `runSerializedSession` 経由で実行） |
| `src/jj/jj_mainline_merge_ops.dart` | **撤去** | `JjDriver` からのファサード委譲を廃止し、`agent_kanban` 側へ統合 |
| `src/jj/jj_plan_squash_ops.dart` | **撤去（移設）** | `packages/agent_kanban/lib/src/jj/jj_plan_squash_ops.dart`（[D-2006] の `JjDriver.runAtomicOps` / `runSerializedSession` 経由で実行） |
| `src/common/{atomic_file_writer,host_path_utils,utf8_text_guard,yaml_frontmatter_parser}.dart` | **公開維持／追加** | `package:agent_drivers/agent_drivers.dart` から公開し、`agent_kanban` の `BoardCardStore` 等が再利用する |

### 4.2 汎用名前付きワークスペース管理 API（実在 `AllocatedWorkspace` 準拠）

- `packages/agent_drivers/lib/src/jj/jj_workspace_ops.dart` の変更：
  - `AllocatedWorkspace`（`workspaceName`, `workspaceRoot`, `baseChangeId`, `workingChangeId`, `commitId`, `currentOpId`）および `WorkspaceCleanupResult`、Ring 3 ワーカー用の `workspaceNameForPid` / `workspaceRootForPid`、事後内省用の `retroWorkspaceName` / `retroWorkspaceRoot`（`<agentHomeDir>/.agent_os/ws/retro_<sanitizedJobId>`）、`sanitizeIdToken`、`ensureAgentOsGitignoreSync`、`runDartPubGetOfflineSafe`（L276 の stderr 接頭辞 `[board]` は `[jj_workspace]` に変更）を**コアに残留**させる。
  - `StackedCascadeTaskResult`、`taskWorkspaceName`（`'ws-task-$taskId'`）、`taskWorkspaceRoot`（`<mainWorkspaceRoot>/.agent_os/ws/task_$taskId`）、`cardWorkspaceName`（`'ws-card-${sanitizeIdToken(cardId)}'`）、`cardWorkspaceRoot`（`<mainWorkspaceRoot>/.agent_os/ws/card_${sanitizeIdToken(cardId)}'`）を **`jj_workspace_ops.dart` から撤去し、`packages/agent_kanban` のワークスペースパスヘルパへ移設**する（既存物理パス `.agent_os/ws/card_*` / `.agent_os/ws/task_*` 互換を 100% 維持）。
- `JjDriver`（および `JjWorkspaceManager`）から `allocateCardWorkspace`, `reattachCardWorkspace`, `allocateTaskWorkspace`, `removeTaskWorkspace`, `BoardCard.validateCardId` 参照を撤去し、以下の**汎用名前付きワークスペース API**に一本化する（すべて単一 `AsyncMutex _mutex` 直列化、`E3-2` 厳守）：

```dart
/// Safe named Jujutsu workspace identifier pattern (`[a-zA-Z0-9][a-zA-Z0-9_-]{0,79}`).
static final RegExp validWorkspaceNamePattern =
    RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_-]{0,79}$');

/// Mode for resolving the base change when `baseChangeId` is omitted in [allocateNamedWorkspace] ([D-2004]).
enum JjDefaultBaseStrategy {
  /// Non-destructively resolves the latest committed mainline base without advancing `@`
  /// (`resolveLatestCommittedMainlineBaseLocked(ignoreWorkingCopy: false)`).
  latestCommittedMainline,

  /// Ensures an active CoW transaction on `txContext` and branches from `txContext.workingChangeId`
  /// (`ensureActiveTransactionLocked`).
  activeTransactionWorkingChange,
}

/// Allocates an isolated `--no-colocate` named `jj workspace` at [workspaceRoot] ([D-2004]).
///
/// 1. Validates [workspaceName] against [validWorkspaceNamePattern] (`EINVAL: INVALID_WORKSPACE_NAME`)
///    and verifies normalized [workspaceRoot] is non-empty and distinct from [workspaceHostRoot]
///    (`EINVAL: INVALID_WORKSPACE_ROOT`).
/// 2. Inside `_mutex`: calls `ensureAgentOsGitignoreSync(workspaceHostRoot)`, resolves
///    [baseChangeId] (or uses [defaultBaseStrategy] when omitted), creates the workspace via
///    `JjWorkspaceOps.buildWorkspaceAddArgs`, and returns [AllocatedWorkspace].
/// 3. Outside `_mutex`: when [resolvePubOffline] is `true`, runs
///    `JjWorkspaceOps.runDartPubGetOfflineSafe`. On `PUB_GET_OFFLINE_FAILED`, rolls back via
///    `removeNamedWorkspace(workspaceName: ..., workspaceRoot: ..., workingChangeId: ..., abandonChange: true)`.
Future<SyscallResult<AllocatedWorkspace>> allocateNamedWorkspace({
  required String workspaceName,
  required String workspaceRoot,
  String? baseChangeId,
  JjDefaultBaseStrategy defaultBaseStrategy =
      JjDefaultBaseStrategy.latestCommittedMainline,
  String? description,
  bool resolvePubOffline = false,
  String dartExecutable = 'dart',
  Map<String, String>? pubGetEnvironment,
});

/// Re-attaches a missing/archived [workspaceRoot] directory onto an existing [targetChangeId]
/// (`jj workspace forget` -> `jj workspace add --no-colocate --name <workspaceName> -r <targetChangeId> <workspaceRoot>`).
Future<SyscallResult<AllocatedWorkspace>> reattachNamedWorkspace({
  required String workspaceName,
  required String workspaceRoot,
  required String targetChangeId,
});

/// Forgets [workspaceName] and optionally abandons [workingChangeId] inside `_mutex`,
/// then deletes [workspaceRoot] with Windows retry backoff (`JjWorkspaceManager.deleteDirectoryWithRetry`).
Future<({bool cleanedUp, String opId})> removeNamedWorkspace({
  required String workspaceName,
  required String workspaceRoot,
  String? workingChangeId,
  bool abandonChange = false,
});

/// Existing core methods retained unchanged on JjDriver:
Future<SyscallResult<AllocatedWorkspace>> allocateWorkerWorkspace({...});
Future<WorkspaceCleanupResult> cleanupWorkerWorkspace({...});
Future<SyscallResult<List<Map<String, dynamic>>>> listWorkspaces();
Future<SyscallResult<String>> updateStaleWorkspace({String? repositoryPath});
```

---

### 4.3 非破壊ベース解決・競合検査・カスケード同期・履歴フォールバック `diff`

D-2005: `JjDriver` 非破壊ベース解決・競合検査・カスケード `update-stale`・履歴フォールバック `diff` プリミティブ

`JjDriver` および `JjStackedMergeOps` から `package:agent_domain/agent_domain.dart` の `StackedTaskNode` / `StackedTaskState` への依存および `integrateCardIntoMainline` / `rebaseUnstartedCardToLatestMainline` / `preflightPlanSquash` / `executePlanSquash` / `syncTaskWorkspaceAndCascade` / `integrateWorkerChangesIntoTask` / `inspectTaskNodeMetadata` / `diffForTask` をすべて撤去し、純粋な VCS ターゲット記述子 `JjWorkspaceTarget` と状態スナップショット `JjWorkspaceRevisionStatus` による機構 API に置換する（状態遷移 `todo` / `conflict` 等の決定は呼び出し側の `agent_kanban` が担う）。

```dart
/// Pure VCS descriptor of a tracked named workspace and its working revision ([D-2005]).
@immutable
final class JjWorkspaceTarget {
  const JjWorkspaceTarget({
    required this.id,
    required this.workspaceRoot,
    required this.workingChangeId,
    required this.commitId,
  });

  /// Opaque caller correlation ID (never interpreted by `JjDriver`).
  final String id;
  final String workspaceRoot;
  final String workingChangeId;
  final String commitId;
}

/// Pure VCS revision metadata & conflict snapshot after inspection or `update-stale` ([D-2005]).
@immutable
final class JjWorkspaceRevisionStatus {
  JjWorkspaceRevisionStatus({
    required this.id,
    required this.workingChangeId,
    required this.commitId,
    required this.hasConflicts,
    List<String> conflictedFiles = const <String>[],
  }) : conflictedFiles = List<String>.unmodifiable(conflictedFiles);

  final String id;
  final String workingChangeId;
  final String commitId;
  final bool hasConflicts;
  final List<String> conflictedFiles;
}
```

`JjDriver` 上の純粋 VCS 検査・カスケード・差分メソッド：

```dart
/// Existing non-destructive base resolvers retained (doc comments generalized):
Future<SyscallResult<String>> resolveNonDestructiveBaseChangeId();
Future<SyscallResult<String>> resolveLatestCommittedMainlineBase();

/// Existing single/subtree rebase retained:
Future<SyscallResult<String>> rebaseRevision({
  required String sourceRev,
  required String destinationRev,
  String? workspaceRoot,
});

/// Non-destructively inspects [target]'s current `commitId`, `hasConflicts`,
/// and `/workspace/...`-normalized `conflictedFiles` under `_mutex` ([D-2005]).
Future<SyscallResult<JjWorkspaceRevisionStatus>> inspectWorkspaceRevision({
  required JjWorkspaceTarget target,
});

/// Snapshots [primary.workspaceRoot] (unless [alreadySnapshottedOpId] is supplied)
/// and cascades `jj workspace update-stale` + conflict inspection across [descendants]
/// in caller-supplied topological order under `_mutex` ([D-2005]).
Future<
    SyscallResult<
        ({
          JjWorkspaceRevisionStatus primary,
          List<JjWorkspaceRevisionStatus> cascaded,
          String opId,
        })>> syncWorkspaceAndCascade({
  required JjWorkspaceTarget primary,
  required List<JjWorkspaceTarget> descendants,
  String? alreadySnapshottedOpId,
});

/// Integrates one or more [sourceChangeIds] (e.g. completed worker changes) into
/// [target.workingChangeId] via temporary multi-parent merge + `jj restore --from ... --into ...`,
/// optionally abandons [sourceChangeIds], runs `update-stale` on [target.workspaceRoot],
/// and cascades `update-stale` across [descendants] under `_mutex` ([D-2005]).
Future<
    SyscallResult<
        ({
          JjWorkspaceRevisionStatus primary,
          List<JjWorkspaceRevisionStatus> cascaded,
          String opId,
        })>> integrateChangesIntoWorkspaceAndCascade({
  required JjWorkspaceTarget target,
  required List<String> sourceChangeIds,
  bool abandonSourceChanges = true,
  List<JjWorkspaceTarget> descendants = const <JjWorkspaceTarget>[],
});

/// Reads Git-format unified diff for [workspaceRoot] (`rev: '@'`) when present on disk,
/// falling back under `_mutex` to `change_id(<workingChangeId>) ~ root()` and then `<commitId>`
/// in `workspaceHostRoot` (returns `ENOENT: JJ_TARGET_NOT_FOUND` when neither resolves; [D-2005]).
Future<SyscallResult<String>> diffTargetWithFallback({
  String? workspaceRoot,
  String? workingChangeId,
  String? commitId,
});
```

---

### 4.4 非再入ロック安全 `JjTransactionSession` と `op restore` 原子トランザクション境界

D-2006: `JjTransactionSession` と `op restore` 付き非再入ロック安全原子トランザクション境界

#### (1) 非再入 `_mutex` デッドロックと Op-Head 分岐の同時防止
`JjDriver._mutex`（`AsyncMutex`、`JjRepositoryLockRegistry` で同一物理 `.jj/repo` 単位に共有；`E3-2`）は**非再入（non-reentrant）**である。
`packages/agent_kanban` へ移設される `JjMainlineCardIntegrator`（本流マージ・未着手カード rebase）および `JjPlanSquashOps`（Guards 1 & 2 事前検査・1 コミット Squash・`90_status.md` 折り込み・失敗時 `op restore`）が、単一 `_mutex` を保持したまま安全に複合 `jj` 操作を実行できるよう、**`JjDriver` 自身を公開せずロック獲得済みの `JjCliRunner` / `JjWorkspaceManager` プリミティブのみを提供する `JjTransactionSession`** と、Zone ベースの再入検知ガードを備えた `runSerializedSession` / `runAtomicOps` を `JjDriver` に定義する。

#### (2) `JjTransactionSession` と `JjDriver.runSerializedSession` / `runAtomicOps` シグネチャ

```dart
/// Lock-held low-level Jujutsu execution session ([D-2006]).
///
/// Constructed exclusively by [JjDriver.runSerializedSession] and [JjDriver.runAtomicOps]
/// while `JjDriver._mutex` is held. Does NOT expose [JjDriver], preventing accidental
/// recursive lock acquisition deadlocks.
final class JjTransactionSession {
  // Package-private constructor inside `packages/agent_drivers/lib/src/jj/jj_driver.dart`:
  // const JjTransactionSession._({required this.cliRunner, required this.workspaceManager, required this.workspaceHostRoot});

  /// Lock-free `jj` CLI runner (`run`, `runWithAutoUpdateStale`, `logJson`, `logLines`,
  /// `readCurrentOpId`, `readCurrentCommitId`, `readShortChangeId`, `resolveSingleShortChangeId`,
  /// `readConflictedFiles`, `readTextFileAtRevIgnoreWc`, `diffStat`, `diffSummary`,
  /// `newWorkingCopy`, `commitPaths`, `squashPaths`, `rebase`, `abandon`,
  /// `updateStale`, `workspaceForget`, `opRestore`, `withOpRestoreRollback`).
  final JjCliRunner cliRunner;

  /// Lock-free workspace manager (`resolveLatestCommittedMainlineBaseLocked`,
  /// `resolveNonDestructiveBaseChangeIdLocked`, `updateStaleWorkspaceLocked`, etc.).
  final JjWorkspaceManager workspaceManager;

  final String workspaceHostRoot;
}
```

```dart
// On JjDriver (packages/agent_drivers/lib/src/jj/jj_driver.dart):

/// Acquires `_mutex` once and executes [action] with a lock-held [JjTransactionSession].
///
/// Throws [StateError] (`'JJ_DRIVER_LOCK_REENTRY_FORBIDDEN'`) immediately instead of
/// deadlocking if any method attempting to acquire the same `_mutex` is called inside [action].
Future<T> runSerializedSession<T>(
  Future<T> Function(JjTransactionSession tx) action,
);

/// Acquires `_mutex` once, snapshots [repositoryPath] (when [snapshotWorkingCopy] is `true`,
/// via `cliRunner.readCurrentOpId(ignoreWorkingCopy: false, autoUpdateStale: true)`),
/// captures `preOpId`, and executes [action] inside `cliRunner.withOpRestoreRollback` ([D-2006]).
///
/// If [action] throws or returns a result where `shouldRollback(result)` is `true`
/// (default: `(r) => !r.ok`), automatically executes `jj op restore <preOpId>` and
/// best-effort `jj workspace update-stale` on [refreshWorkspacesOnRollback] before releasing `_mutex`.
Future<SyscallResult<T>> runAtomicOps<T>({
  String? repositoryPath,
  bool snapshotWorkingCopy = true,
  List<String> refreshWorkspacesOnRollback = const <String>[],
  bool Function(SyscallResult<T> result)? shouldRollback,
  required Future<SyscallResult<T>> Function(
    JjTransactionSession tx,
    String preOpId,
  ) action,
});
```
- **Zone 再入検知ガード**: `JjDriver` 内の全 `_mutex.synchronized(...)` 呼び出しを内部ヘルパ `_withRepositoryLock<T>(Future<T> Function() body)` に集約する。`_withRepositoryLock` は `identical(Zone.current[_jjMutexZoneKey], _mutex)` を検査し、一致した場合は待機せず即座に `throw StateError('JJ_DRIVER_LOCK_REENTRY_FORBIDDEN: Nested JjDriver lock acquisition detected; use JjTransactionSession inside runSerializedSession/runAtomicOps.');` を送出する。
- **2 階層ロック順序不変条件**:
  - Level 1: Ring 1 サービス側状態ロック（`agent_kanban` の `WorkspaceTaskLedger` / `BoardCoordinator` ミューテックス）
  - Level 2: `JjDriver._mutex`（`JjRepositoryLockRegistry` 共有ロック）
  - `JjTransactionSession` コールバック内（Level 2 保持中）から Level 1 ロックを新規獲得することは厳禁とする（常に `Level 1 -> Level 2` または Level 2 単独獲得）。

### 4.5 失敗時・競合時・ロールバック時の振る舞いと `REQ-05` 確認手順
- **異常系・状態失効時の振る舞い**:
  - `allocateNamedWorkspace(resolvePubOffline: true)` で `dart pub get --offline` が非 0 終了した場合（SDK 除外 AOT 環境で `dart` が `PATH` に存在しない `ProcessException` 時は従来どおり警告を `stderr` に出して `success(false)` で継続）：直ちに `removeNamedWorkspace(..., abandonChange: true)` でロールバックし、`EIO: PUB_GET_OFFLINE_FAILED` を返す。
  - `runAtomicOps` 実行中に例外または失敗 `SyscallResult` が返った場合：ロック解放前に `jj op restore <preOpId>` が完遂するため、部分的な `rebase` / `squash` や未放棄の一時マージコミットがリポジトリに残らない。
- **`REQ-05` 確認手順**:
  1. `packages/agent_drivers/lib/` から `src/board/` および `jj_mainline_card_integrator.dart`, `jj_mainline_merge_ops.dart`, `jj_plan_squash_ops.dart` が消滅し、`BoardCard` / `StackedTaskNode` 参照が 0 件であることを確認する。
  2. `packages/agent_drivers/test/` の実 `jj` テストにて、`allocateNamedWorkspace` / `reattachNamedWorkspace` / `removeNamedWorkspace`、`syncWorkspaceAndCascade`、`integrateChangesIntoWorkspaceAndCascade`、`diffTargetWithFallback`、`runAtomicOps` の `op restore` 自動ロールバック、および再入時の即時 `StateError` 送出を確認する。

---

## 5. 汎用 Supervisor / Session Lifecycle / Runtime 拡張フック（`REQ-04`）

### 5.1 `packages/agent_runtime` から移設する全 31 カンバンファイルと汎用 `SessionLifecyclePolicy`

D-2007: 汎用 `SessionLifecyclePolicy`・自律タスクステップ上限区分・遅延事後学習投入 API

#### (1) `packages/agent_runtime/lib/` から `packages/agent_kanban/lib/` へ移設する全 31 実在ファイル一覧
`packages/agent_runtime/lib/src/board/` 配下の全 32 ファイルのうち、コア機能である 4 ファイル（[D-2009] で `src/shared_board/` および `src/persona/` へ移動）を除く **28 ファイル**と、ルート／`chat` 配下の **3 ファイル**の計 **31 ファイル**を `packages/agent_kanban` へ完全移設する：

1. `src/board/audited_approval_executor.dart`
2. `src/board/board_card_session_binder.dart`
3. `src/board/board_coordinator.dart`
4. `src/board/board_dag_inspector.dart`
5. `src/board/board_event_bus_runner.dart`
6. `src/board/board_events.dart`
7. `src/board/board_implementation_runner.dart`
8. `src/board/board_learning_hooks.dart`
9. `src/board/board_ledger_models.dart`
10. `src/board/board_mainline_integrator.dart`
11. `src/board/board_restore_reconciler.dart`
12. `src/board/board_review_runner.dart`
13. `src/board/board_syscall_descriptors.dart`
14. `src/board/board_transition_pipeline.dart`
15. `src/board/card_crud_service.dart`
16. `src/board/card_deletion_archive_service.dart`
17. `src/board/card_governance_service.dart`
18. `src/board/card_mainline_integration_service.dart`
19. `src/board/card_resume_target_resolver.dart`
20. `src/board/card_validation_policy.dart`
21. `src/board/in_memory_board_card_store.dart`
22. `src/board/ledger_state_store.dart`
23. `src/board/persona_board_syscalls.dart`
24. `src/board/plan_squash_service.dart`
25. `src/board/plan_status_mainline_finalizer.dart`
26. `src/board/stacked_cascade_service.dart`
27. `src/board/task_decomposition_service.dart`
28. `src/board/workspace_task_ledger.dart`
29. `src/chat/chat_notification_bridge.dart`
30. `src/stacked_task_manager.dart`
31. `src/task_bound_turn_runner.dart`

#### (2) `SessionExecutionCategory`・`CapturedTurnTrajectory`・`SessionLifecyclePolicy`
`ManagedActorSession`（`actor_session_manager.dart` L177-195 の `isCardBoundSession`, `isCardReviewSession`, `boundCardId`）、`CardTurnTrajectoryRecord`（L46-79）、`ActorSessionManager.resolveTurnPriority` の `'task:'` / `'card:'` 文字列ハードコード（L311-312）、`ActorSessionManager.resolveCardResumeTarget`（L320）、`DerivedSessionKind.cardExecution`（`bootstrap_config.dart` L24）をすべて撤去し、以下の汎用ポリシーモデルへ置換する：

```dart
/// Step-limit and scheduling category of a Ring 2 session ([D-2007]).
enum SessionExecutionCategory {
  /// Human-facing interactive chat (`LeadAgent.defaultChatMaxStepsPerTurn = 64`, `ExecutionPriority.high`).
  interactiveChat,

  /// Autonomous / task-bound execution (`LeadAgent.defaultAutonomousMaxStepsPerTurn = 200`, `ExecutionPriority.normal`).
  autonomousTask,
}

/// Generic per-turn trajectory snapshot emitted when `SessionLifecyclePolicy.deferImmediateTurnLearning`
/// is `true` ([D-2007]; replaces `CardTurnTrajectoryRecord`).
class CapturedTurnTrajectory {
  CapturedTurnTrajectory({
    required this.sessionKey,
    required this.personaId,
    required this.sessionId,
    required this.turnIndex,
    required this.userInput,
    required this.finalResponse,
    required this.succeeded,
    required this.suspended,
    List<ActivatedSkillRecord> activatedSkills = const <ActivatedSkillRecord>[],
    List<TrajectoryFrictionEvent> frictionEvents =
        const <TrajectoryFrictionEvent>[],
    List<String> editedFiles = const <String>[],
    this.jjDiffStat = '',
  })  : activatedSkills =
            List<ActivatedSkillRecord>.unmodifiable(activatedSkills),
        frictionEvents =
            List<TrajectoryFrictionEvent>.unmodifiable(frictionEvents),
        editedFiles = List<String>.unmodifiable(editedFiles);

  final SessionKey sessionKey;
  final String personaId;
  final String sessionId;
  final int turnIndex;
  final String userInput;
  final String finalResponse;
  final bool succeeded;
  final bool suspended;
  final List<ActivatedSkillRecord> activatedSkills;
  final List<TrajectoryFrictionEvent> frictionEvents;
  final List<String> editedFiles;
  final String jjDiffStat;
}

/// Declarative lifecycle, step-budget, workspace-rebind, and learning policy
/// attached to a [ManagedActorSession] ([D-2007]).
class SessionLifecyclePolicy {
  const SessionLifecyclePolicy({
    this.executionCategory = SessionExecutionCategory.interactiveChat,
    this.defaultPriority = ExecutionPriority.high,
    this.forcePersistSnapshotOnTurnEnd = false,
    this.preserveOnWorkspaceSwitch = false,
    this.deferImmediateTurnLearning = false,
    this.onTurnTrajectoryCaptured,
  });

  static const SessionLifecyclePolicy interactiveDefault =
      SessionLifecyclePolicy();

  final SessionExecutionCategory executionCategory;
  final ExecutionPriority defaultPriority;

  /// Forces `saveSessionSnapshot` at turn boundary even in Mode A (`!isBotMode`).
  final bool forcePersistSnapshotOnTurnEnd;

  /// Leaves this session untouched during `ChatWorkspaceRebindService.rebind`.
  final bool preserveOnWorkspaceSwitch;

  /// Suppresses immediate `jobScheduler.onTurnCompleted` telemetry & 3-minute idle timer,
  /// delivering [CapturedTurnTrajectory] to [onTurnTrajectoryCaptured] instead.
  final bool deferImmediateTurnLearning;

  final void Function(CapturedTurnTrajectory record)? onTurnTrajectoryCaptured;
}

typedef SessionLifecyclePolicyResolver = SessionLifecyclePolicy Function(
  SessionKey sessionKey,
  ExecutionRoots roots,
);
```

#### (3) コア各クラスの更新シグネチャ（実コード完全整合）
1. **`LeadAgent`（`packages/agent_runtime/lib/src/process_runner.dart` L51）**:
   - `defaultKanbanMaxStepsPerTurn = 200` を `static const int defaultAutonomousMaxStepsPerTurn = 200;` に改名する。
   - `AcpWorkspaceScopeState`（`packages/agent_acp/lib/src/server/acp_workspace_scope_state.dart` L78-86, L114-125）は、ワイヤ互換のため JSON キー `'chatMaxStepsPerTurn'` / `'kanbanMaxStepsPerTurn'` を完全維持しつつ、`effectiveMaxStepsForSession(ManagedActorSession session, {bool hasBoundTask = false})` の判定を `if (hasBoundTask || session.lifecyclePolicy.executionCategory == SessionExecutionCategory.autonomousTask) return _kanbanMaxStepsPerTurn;` に一般化する。
2. **`DerivedSessionKind`・`KernelBootstrapConfig` 結線・`KernelBootstrap.create` 初期化順序・`deriveChildSession` 4 分岐継承規則（`bootstrap_config.dart`, `kernel_bootstrap.dart`；`RV-003`）**:
   - `DerivedSessionKind.cardExecution`（`bootstrap_config.dart` L24）を `DerivedSessionKind.autonomousTaskExecution` に改名する。
   - `bootstrap_config.dart`（`kernel_bootstrap.dart` / `agent_runtime.dart` から再公開）に作業コピー同期フック型を定義する：
     ```dart
     typedef CustomWorkingCopySyncHandler = Future<SyscallResult<JjAuditInfo>>
         Function(ProcessControlBlock pcb, JjDriver jjDriver);
     ```
   - `KernelBootstrapConfig`（および該当サブ設定クラス `McpAndSkillsConfig` / `RuntimeCollaboratorsConfig`、フラットコンストラクタ、トップレベル互換 getter、`copyWith`）から `boardCoordinator` および `stackedTaskManager` を撤去し、代わりに `ServiceSessionContribution`（[D-2010]）と 1:1 で対応する以下の **9 フィールド**を追加する：
     ```dart
     // On McpAndSkillsConfig (and exposed/forwarded on KernelBootstrapConfig & copyWith):
     final List<CapabilityEntry> extraServiceCapabilities; // default: const <CapabilityEntry>[]
     final List<SyscallCatalogEntry> extensionCatalogEntries; // default: const <SyscallCatalogEntry>[]
     final List<String> extraBotHomeReadOnlySubpaths; // default: const <String>[]
     final List<String> extraBotHomeWritableExceptionSubpaths; // default: const <String>[]
     final List<String> extraStage3ToolBullets; // default: const <String>[]
     final String? customPostWorkerHint; // default: null
     final List<String> extraGroupChatActionHints; // default: const <String>[]

     // On RuntimeCollaboratorsConfig (and exposed/forwarded on KernelBootstrapConfig & copyWith):
     final List<List<SyscallDefinition> Function(KernelBootstrap bootstrap)>
         runtimeSyscallBuilders; // default: const <List<SyscallDefinition> Function(KernelBootstrap)>[]
     final CustomWorkingCopySyncHandler? customWorkingCopySyncForPcb; // default: null
     ```
   - **`KernelBootstrap.create` における厳密な初期化順序（`LateInitializationError` 防止；`RV-003`）**:
     1. `contextCompiler.compile(...)` に `extraServiceCapabilities`, `extensionCatalogEntries`, `extraBotHomeReadOnlySubpaths`, `extraBotHomeWritableExceptionSubpaths`, `extraStage3ToolBullets` を渡してオフラインコンパイルを行う。
     2. コア `activeDefinitions` と `config.extraSyscalls` を `SyscallCatalog.registerDefinitionsToGate(gate: syscallGate, ctx: SyscallRuntimeBindContext(isGroupChatSession: config.isGroupChatSession, definitions: activeDefinitions, definitionsByName: definitionsByName, extensionEntries: config.extensionCatalogEntries), extraSyscalls: config.extraSyscalls)` で登録する。
     3. **`final bootstrap = KernelBootstrap._(...);` のインスタンス構築を先に完了**させる（`_hasExplicitCustomLeadCspace: config.leadCspace != null` および上記サービス寄与フィールド一式をフィールド保持）。
     4. **`bootstrap` 構築完了の直後に** `for (final builder in config.runtimeSyscallBuilders)` を順次評価し、返却された各 `SyscallDefinition def` について：
        - `config.isGroupChatSession` が `true` かつ対応する `extensionCatalogEntries` エントリの `exposure.allowedInGroupChat == false` の場合は登録をスキップする。
        - `bootstrap.syscallGate` に既に同名の syscall が登録済みの場合は **`StateError('Duplicate runtime syscall registration: "${def.name}".')` を即時送出（Fail-Closed）**する。
        - 未登録であれば `bootstrap.syscallGate.registerSyscall(def)` で登録する。その後 `return bootstrap;` する。
   - **`KernelBootstrapConfig.deriveChildSession` における全 4 `DerivedSessionKind` 別継承／隔離マトリクス（`RV-003`）**:
     `deriveChildSession` で子・派生セッション用 `KernelBootstrapConfig` を構築する際、上記 9 個のサービス寄与フィールドは以下の規則で決定論的に継承またはリセット（非継承隔離）する：

     | フィールド | `autonomousTaskExecution`（カード実装 `'card:<id>'`・自動レビュー `'card:<id>:review'`）および `rehydratedActor`（スナップショット再水和・`workspace_switch` 再バインド） | `personaConsult`（`sys_ask_persona` 読取専用相談）および `retrospective`（`RetrospectiveRunner` 自己成長） |
     | :--- | :--- | :--- |
     | `extraServiceCapabilities` | **親から継承**（自動レビューでも `'svc:kanban'` を保持） | **`const <CapabilityEntry>[]` にリセット（非継承隔離）** |
     | `extensionCatalogEntries` | **親から継承**（自動レビューでも `sys_board_transition` 等を投影） | **`const <SyscallCatalogEntry>[]` にリセット** |
     | `runtimeSyscallBuilders` | **親から継承**（自動レビューでも `sys_board_transition` ハンドラを登録） | **`const []` にリセット（サービス変更系ハンドラ非登録）** |
     | `extraBotHomeReadOnlySubpaths` | **親から継承** | **親から継承**（Bot Home Read-Only 保護は維持） |
     | `extraBotHomeWritableExceptionSubpaths` | **親から継承** | **`const <String>[]` にリセット（書込例外は一切開かない）** |
     | `customWorkingCopySyncForPcb` | **親から継承**（カスケード同期維持） | **`null` にリセット** |
     | `extraStage3ToolBullets` | **親から継承** | **`const <String>[]` にリセット** |
     | `customPostWorkerHint` | **親から継承** | **`null` にリセット** |
     | `extraGroupChatActionHints` | **親から継承** | **`const <String>[]` にリセット** |
3. **`ActorSessionManager` & `ChatWorkspaceRebindService`**:
   - `ManagedActorSession` に `SessionLifecyclePolicy lifecyclePolicy;` フィールドを持たせる。
   - `ActorSessionManager` コンストラクタから `onCardTurnTrajectory` を撤去し、`SessionLifecyclePolicyResolver? sessionPolicyResolver` を追加する。新規作成時および `_materializeAndRegister`（ディスクスナップショットからの復元時）の双方で `sessionPolicyResolver?.call(sessionKey, roots) ?? SessionLifecyclePolicy.interactiveDefault` を適用する。
   - `resolveTurnPriority` は `explicitPriority ?? (hasBoundTask ? ExecutionPriority.normal : session.lifecyclePolicy.defaultPriority)` で解決する。
   - `saveCardBoundSnapshotFromSession`（L951）を汎用 **`saveWorkspaceBoundSnapshotFromSession`**（引数 `sourceSession`, `targetStateRootDir`, `targetSessionKey`, `workspaceName`, `workspaceRoot`, `workingChangeId` は同一）に改名する。
   - `ChatWorkspaceRebindService.rebind`（`chat_workspace_rebind_service.dart` L37-207）から `BoardCoordinator? newBoardCoordinator` 引数を撤去し、`session.isCardBoundSession` 判定を `session.lifecyclePolicy.preserveOnWorkspaceSwitch` に、`RebindChatWorkspaceResult.preservedCardSessionIds` を **`preservedSessionIds`** に一般化する。
4. **`BackgroundJobScheduler`（`packages/agent_runtime/lib/src/background_job_scheduler.dart` L440-552）**:
   - カンバン専用の `recordCardOutcome` / `enqueueCardRetrospective`（L491 の `syscallName: 'sys_board_transition'`, `errorReason: 'CARD_REWORK_REQUESTED'` 等を含む）を撤去し、汎用 Supervisor 学習投入 API に置換する：
     ```dart
     /// Updates non-LLM skill telemetry & tentative->verified maturity promotions
     /// when an external supervisor confirms task completion or rework ([D-2007]).
     Future<SkillTelemetryUpdateResult?> recordSupervisedSkillOutcome({
       required String agentHomeDir,
       required String personaId,
       required String originSessionId,
       required Iterable<String> activatedSkillNames,
       required bool succeeded,
       bool rollbackCorrection = false,
     });

     /// Distills [distillInput] (with optional [outcomeOverride], e.g. `'rework_requested'`)
     /// and enqueues a persistent FIFO [BackgroundJobRecord] without any Kanban coupling ([D-2007]).
     Future<BackgroundJobRecord?> enqueueSupervisedRetrospective({
       required String agentHomeDir,
       required String personaId,
       required String originSessionId,
       required String triggerReason,
       required TrajectoryDistillInput distillInput,
       String? outcomeOverride,
       List<int> originTurnRange = const <int>[],
       bool wait = false,
     });
     ```
5. **`ProcessSignalDispatcher`（`packages/agent_runtime/lib/src/process_signal_dispatcher.dart` L51-176）**:
   - `bootstrap.boardCoordinator` / `bootstrap.stackedTaskManager` / `BoardCardState` / `StackedTaskState` への直接参照（L68-115）を撤去し、純粋なプロセスシグナル配送（`pid` 指定または既定 `1` + 子ワーカーカスケード）のみを担う。`taskId` 指定時の対象 PID 解決とタスク状態更新は `TaskBoundRpcDelegate.handleTaskSignal`（[D-2010]）が `ProcessSignalDispatcher.dispatch` をラップして実行する。

---

### 5.2 VFS ACL 寄与・作業コピー同期フック・`PersonaUsageGuard`・動的プロンプト断片

D-2008: `VfsAclPolicyBuilder` 保護パス寄与・`PersonaUsageGuard`・動的プロンプト断片合成

#### (1) `VfsAclPolicyBuilder`（`session_context_compiler.dart` L32-148；`RV-001`）
- **コア既定 Read-Only 保護パスの維持（`TA-P4-06`・スキル昇格提案 JSON 偽造防止）**:
  `botHomeTaskReadOnlySubpaths`（L36-47）には **`'/workspace/board'` を含む既存の全 10 パス（`'/workspace/WORKSPACE.md'`, `'/workspace/SOUL.md'`, `'/workspace/AGENTS.md'`, `'/workspace/MEMORY.md'`, `'/workspace/journal'`, `'/workspace/skills'`, `'/workspace/shared/skills'`, `'/workspace/profiles'`, `'/workspace/board'`, `'/workspace/shared_boards'`）をそのままコア既定として維持**する。
  - **理由**: Mode B（`cwd == botHome`, `isTargetDerivedFromAgentHome == true`）を `--no-kanban` で起動した場合でも、コア残留の自己成長・共有スキル昇格機能（`SkillMutationDriver` / `SharedSkillPromoter` / `GrowthStatusInspector`）が信頼済み制御パスとして参照する `'/workspace/board/proposals/*.json'`（成熟度ゲート `SKILL_NOT_VERIFIED_FOR_SHARED` の迂回偽造防止）および既存 Bot Home ディスク上の `'/workspace/board/cards/*/card.md'` が Task Phase エージェントの `sys_write_file` / `sys_edit_block` によって直接書き換えられることを防ぐ（`EACCES: READ_ONLY_SUBPATH` を維持）。なお文字列 `'/workspace/board'` は `REQ-01` / `E3-6` の禁止パターンに一切該当しない。
- **書込例外パスのカンバンサービス分離**:
  `botHomeTaskReadOnlyExceptionSubpaths`（L50-52）から `'/workspace/board/cards/*/artifacts'` を除去し、コア既定を `const <String>[]` とする。
- `VfsAclPolicyBuilder.build`（および `SessionContextCompiler.compile`）に汎用拡張引数を追加する：
  ```dart
  static VfsAclPolicy build({
    required ExecutionRoots roots,
    required SessionRunPhase phase,
    PersonaManifest? manifest,
    bool isConsultSession = false,
    bool isGroupChatSession = false,
    List<String> extraBotHomeReadOnlySubpaths = const <String>[],
    List<String> extraBotHomeWritableExceptionSubpaths = const <String>[],
  });
  ```
  - Task Phase かつ `roots.isTargetDerivedFromAgentHome == true`（かつ `!isConsultSession && !isGroupChatSession`）のとき、重複を除いた順序保持リストとして `readOnlySubpaths: <String>[...botHomeTaskReadOnlySubpaths, ...extraBotHomeReadOnlySubpaths]`、`readOnlyExceptionSubpaths: <String>[...botHomeTaskReadOnlyExceptionSubpaths, ...extraBotHomeWritableExceptionSubpaths]` を構築する。
  - **`KanbanSystemService` マウント時**: `extraBotHomeWritableExceptionSubpaths: const <String>['/workspace/board/cards/*/artifacts']` が寄与され、既存の成果物ディレクトリ書込例外が従来どおり有効となる。
  - **カンバン非マウント時（`--no-kanban`）**: `extraBotHomeWritableExceptionSubpaths` が空（`const <String>[]`）となるため、`artifacts/` 書込例外も一切開かず `'/workspace/board'` 配下全体（`proposals/*.json` および既存 `cards/**` を含む）が厳格に Read-Only 保護（`EACCES: READ_ONLY_SUBPATH`）される。

#### (2) `BootstrapDriverWiring`（`bootstrap_driver_wiring.dart` L15, L145-161）
- `BootstrapDriverBundle` から `final StackedTaskManager? stackedTaskManager;` フィールドを撤去する。
- L145-160 の `effectiveStackedManager` / `effectiveLedger` を撤去し、`config.customWorkingCopySyncForPcb != null ? (ProcessControlBlock targetPcb) => config.customWorkingCopySyncForPcb!(targetPcb, jjDriver) : jjDriver.syncWorkingCopySnapshotForPcb` を `HostFsDriver` および `Win32JobExecDriver` の `syncWorkingCopySnapshotForPcb` に配線する。

#### (3) `PersonaManagementService`（`persona_management_service.dart` L80-95, L420-448）
- コンストラクタから `this.boardCoordinatorProvider` を撤去し、外部ガード登録機構へ置換する：
  ```dart
  typedef PersonaUsageGuard = FutureOr<SyscallError?> Function({
    required String agentHomeDir,
    required String canonicalPersonaId,
  });

  class PersonaManagementService {
    PersonaManagementService({
      JjRepositoryLockRegistry? repoLockRegistry,
      this.actorSessionManager,
      List<PersonaUsageGuard> usageGuards = const <PersonaUsageGuard>[],
      PersonaProfileWriter? writer,
      SecretRedactor? redactor,
      DateTime Function()? clock,
      this.onEvent,
    });

    /// Registers an active-reference guard (invoked by Ring 1 services during `onMount`).
    void addUsageGuard(PersonaUsageGuard guard);
  }
  ```
- `deletePersona` 実行時、`_writer.archivePersonaDirectory` による**ファイル移動副作用の前に**登録済み全 `PersonaUsageGuard` を評価し、非 `null` の `SyscallError`（`KanbanSystemService` では未完了カードの `assigneePersonaId` / `reviewerPersonaId` 一致時に `ECONFLICT: PERSONA_IN_USE`）が返った場合は即座に `SyscallResult.failure` で拒否する。

#### (4) `AgentPrompts`（`packages/agent_runtime/lib/src/prompts/agent_prompts.dart`）
1. カンバン専用の以下 5 メソッド／定数を `packages/agent_kanban/lib/src/prompts/kanban_prompts.dart` へ移設する：
   - `buildCardImplementationPrompt`（L285）
   - `buildCardReviewPrompt`（L340）
   - `buildCardReviewDecisionReminderPrompt`（L383）
   - `taskDecompositionSystemInstruction`（L471）
   - `buildTaskDecompositionPrompt`（L479）
2. `leadStage3Instruction`（L63-71）から `- \`sys_task_stack\`: ...` の固定 1 行を除去し、`buildLeadInstruction`（L75）に `List<String> extraStage3ToolBullets = const <String>[]` を追加する（`stage == 3 && extraStage3ToolBullets.isNotEmpty` のとき決定論的に追記；`KanbanSystemService` マウント時は従来の `sys_task_stack` 説明行を寄与する）。
3. `buildParallelTeamInstruction`（L212-220）を `static String buildParallelTeamInstruction({String? customPostWorkerHint})` に一般化する（`KernelBootstrapConfig.customPostWorkerHint` と接続し、省略／`null` 時は `'merge and integrate their changes with sys_jj_merge + sys_jj_integrate'`）。
4. `personaConsultInstruction`（L280）から `dispatch/transition board cards,` を除去し、`You CANNOT modify files, run shell commands, spawn sub-agents, invoke orchestration tools, or recursively consult another persona.` とする。
5. `buildGroupMentionTurnPrompt`（L394-430）および `GroupChatOrchestrator` に `List<String> extraGroupChatActionHints = const <String>[]`（またはプロバイダ）を追加する：
   - コア既定文面: `'You may inspect `/workspace` read-only or update shared notes via `sys_shared_board_*`.'`
   - `extraGroupChatActionHints` が非空（例: `KanbanSystemService` が ``'manage Kanban cards via `sys_board_*` / `sys_dispatch_card`'`` を寄与）のときのみ連結し、`--no-kanban` 時はカンバンツール名を一切プロンプトに含めない（`REQ-03` 条件 3）。

---

### 5.3 コア `SharedBoard` / `Persona` ディレクトリ再編と旧 `src/board/` 完全撤去

D-2009: コア `SharedBoard` / `Persona` ディレクトリ再編と旧 `src/board/` 完全撤去

コア 3 パッケージ（`agent_domain`, `agent_drivers`, `agent_runtime`）から `lib/src/board/` ディレクトリを完全に消滅させる。コアに残留する 5 ファイルの移動先は以下のとおりとする：

| パッケージ | 現パス | 新パス（コア残留） | 公開クラス・関数 |
| :--- | :--- | :--- | :--- |
| `agent_drivers` | `lib/src/board/shared_board_store.dart` | `lib/src/shared_board/shared_board_store.dart` | `SharedBoardStore` |
| `agent_runtime` | `lib/src/board/shared_board_coordinator.dart` | `lib/src/shared_board/shared_board_coordinator.dart` | `SharedBoardCoordinator`, `SharedBoardCoordinatorRegistry`, `SharedBoardEvent` |
| `agent_runtime` | `lib/src/board/shared_board_syscalls.dart` | `lib/src/shared_board/shared_board_syscalls.dart` | `buildSharedBoardToolSchemas`, `buildSharedBoardSyscallDefinitions`, `sysSharedBoard*Name` |
| `agent_runtime` | `lib/src/board/persona_consult_runner.dart` | `lib/src/persona/persona_consult_runner.dart` | `PersonaConsultRunner`, `PersonaConsultBudget`, `sysAskPersonaName` |
| `agent_runtime` | `lib/src/board/persona_directory_router.dart` | `lib/src/persona/persona_directory_router.dart` | `PersonaDirectoryRouter`, `resolveExistingPersonaIdInBotHome` |

### 5.4 異常系・状態失効時の振る舞いと `REQ-04` 確認手順
- **異常系・状態失効時の振る舞い**:
  - `--no-kanban` で起動したデーモンの `.agent_os/sessions/` に過去の `'card:*'` スナップショットが存在しても、チャットセッションの `openOrRestoreSession` や `sweepIdleSessions` は干渉を受けず正常稼働し、次回通常起動（カンバン有効）時にスナップショットと `card.md` / `.json` から欠損なく復元される。
  - `PersonaUsageGuard` が `ECONFLICT: PERSONA_IN_USE` を返した場合、アーカイブ移動も既存セッション退避も一切実行されない（副作用ゼロ）。
- **`REQ-04` 確認手順**:
  1. `packages/{agent_domain,agent_drivers,agent_runtime}/lib/src/board` が存在しないことを確認する。
  2. `packages/agent_runtime/test/` 単体テスト（`dev_dependencies` に `agent_kanban` を含まない状態）が全件通過し、自律タスク上限・`workspace_switch` 退避免除・軌道回収＆遅延学習投入・`PersonaUsageGuard`・`[PASS]` ゲート開放・`deriveChildSession` 4 分岐継承／隔離が検証されることを確認する。
  3. `--no-kanban` Mode B Task Phase において、`/workspace/board/proposals/*.json` および `/workspace/board/cards/**`（`artifacts/` を含む `/workspace/board` 配下全体）への直接書込が `EACCES: READ_ONLY_SUBPATH` で拒否され、`KanbanSystemService` マウント時のみ `/workspace/board/cards/*/artifacts` 書込例外が開くことを確認する（`RV-001`）。

---

## 6. Ring 1 `SystemService` & `AcpSystemServiceHost` マウント契約と `--no-kanban` ライフサイクル（`REQ-03`）

### 6.1 Ring 1 `SystemService` / `SystemServiceHost` / `TaskBoundRpcDelegate` 契約

D-2010: Ring 1 `SystemService` / `SystemServiceHost` マウント契約・動的 `AcpSyscallDescriptor`・`TaskBoundRpcDelegate`

[D-2001] の単方向 DAG を守るため、以下の Ring 1 サービス契約を `packages/agent_runtime/lib/src/services/system_service.dart` に定義して `package:agent_runtime/agent_runtime.dart` から公開し、`packages/agent_acp` の `AcpServer` がホスト実装を提供する。
**重要（既存 `AcpServer` 同期コンストラクタ互換）**: 実コードの `AcpServer({required JsonRpcPeer peer, this.config = const AcpServerConfig()})` は同期コンストラクタであり、生成直後から JSON-RPC リクエストを受け付けるため、`onMount` および `registerRpcRoutes` は**同期メソッド（`void`）**とし、`AcpServer` コンストラクタ内で即座に配線完了させる。終了時の `dispose()` は非同期（`Future<void>`）とし、`AcpServer.dispose()` で逆順待機する。

#### (1) ACP 表示記述子（実在 `AcpSyscallDescriptor` 1:1 整合）とセッション寄与バンドル

```dart
/// Formats a human-readable tool title for ACP `tool_call.title` ([D-2010]; matches `AcpToolTitleFormatter`).
typedef ServiceToolTitleFormatter = String Function(Map<String, dynamic> args);

/// Builds specialized ACP `tool_call_update.content` blocks ([D-2010]; matches `AcpToolResultContentBuilder`).
typedef ServiceToolResultContentBuilder = List<Map<String, dynamic>>? Function({
  required Map<String, dynamic> args,
  required Map<String, dynamic>? resultValue,
  required List<Map<String, dynamic>> approvalContent,
  required String? Function(String? virtualPath) resolveHostForwardSlash,
  required SecretRedactor redactor,
});

/// Ring 1 service-contributed tool display descriptor mapped 1:1 into `AcpSyscallDescriptor` ([D-2010]).
class ServiceSyscallDisplayDescriptor {
  const ServiceSyscallDisplayDescriptor({
    required this.name,
    required this.kind,
    required this.formatTitle,
    this.isSubprocess = false,
    this.buildResultContent,
  });

  final String name;
  final String kind;
  final ServiceToolTitleFormatter formatTitle;
  final bool isSubprocess;
  final ServiceToolResultContentBuilder? buildResultContent;
}

/// Session compilation context passed to [SystemService.contributeToSession]
/// during both live `KernelBootstrap` creation/reload and offline `ContextInspectionService.inspect` ([D-2010]).
class ServiceSessionCompilationContext {
  const ServiceSessionCompilationContext({
    required this.roots,
    required this.stage,
    required this.isGroupChatSession,
    required this.isConsultSession,
    this.sessionId,
    this.sessionKey,
    this.jjWorkspaceName,
    this.isOfflineInspection = false,
  });

  final ExecutionRoots roots;
  final int stage;
  final bool isGroupChatSession;
  final bool isConsultSession;
  final String? sessionId;
  final SessionKey? sessionKey;
  final String? jjWorkspaceName;
  final bool isOfflineInspection;
}

/// Bundle of capabilities, ACLs, catalog entries, runtime definitions, lifecycle policy,
/// and prompt hints contributed by a [SystemService] to a Ring 2 session ([D-2010]).
class ServiceSessionContribution {
  const ServiceSessionContribution({
    this.lifecyclePolicy,
    this.extraServiceCapabilities = const <CapabilityEntry>[],
    this.extraBotHomeReadOnlySubpaths = const <String>[],
    this.extraBotHomeWritableExceptionSubpaths = const <String>[],
    this.catalogEntries = const <SyscallCatalogEntry>[],
    this.buildRuntimeSyscalls,
    this.customWorkingCopySyncForPcb,
    this.extraStage3ToolBullets = const <String>[],
    this.customPostWorkerHint,
    this.extraGroupChatActionHints = const <String>[],
    this.suppressDefaultTeamEventForwarding = false,
  });

  static const ServiceSessionContribution empty = ServiceSessionContribution();

  final SessionLifecyclePolicy? lifecyclePolicy;
  final List<CapabilityEntry> extraServiceCapabilities;
  final List<String> extraBotHomeReadOnlySubpaths;
  final List<String> extraBotHomeWritableExceptionSubpaths;
  final List<SyscallCatalogEntry> catalogEntries;

  /// Invoked during `KernelBootstrap.create` immediately AFTER `KernelBootstrap._(...)`
  /// construction completes (skipped when `isOfflineInspection == true`) to instantiate
  /// live [SyscallDefinition]s bound to the session's [KernelBootstrap] ([D-2007], [D-2010], RV-003).
  final List<SyscallDefinition> Function(KernelBootstrap bootstrap)?
      buildRuntimeSyscalls;

  final CustomWorkingCopySyncHandler? customWorkingCopySyncForPcb;

  final List<String> extraStage3ToolBullets;
  final String? customPostWorkerHint;
  final List<String> extraGroupChatActionHints;
  final bool suppressDefaultTeamEventForwarding;
}
```

#### (2) RPC ルート登録器と `TaskBoundRpcDelegate`（実在 `SessionPromptRpcHandlers` / `VcsStackRpcHandlers` / `SessionProcessRpcHandlers` 完全整合）

```dart
typedef ServiceRpcRequestHandler = FutureOr<Object?> Function(
  Map<String, dynamic> params,
);

typedef ServiceRpcNotificationHandler = FutureOr<void> Function(
  Map<String, dynamic> params,
);

/// Adapter over `AcpRpcRouter` passed to [SystemService.registerRpcRoutes] ([D-2010]).
abstract interface class ServiceRpcRegistrar {
  /// Registers a JSON-RPC request route; throws [StateError] on duplicate method name.
  void registerRequest(String method, ServiceRpcRequestHandler handler);

  /// Registers a JSON-RPC notification route; throws [StateError] on duplicate method name.
  void registerNotification(
    String method,
    ServiceRpcNotificationHandler handler,
  );
}

/// Outcome returned by [TaskBoundRpcDelegate.runTaskBoundPromptTurn] to `SessionPromptRpcHandlers` ([D-2010]).
class TaskBoundPromptTurnOutcome {
  const TaskBoundPromptTurnOutcome({
    required this.execution,
    required this.phaseBefore,
  });

  final ActorTurnExecutionResult execution;
  final SessionRunPhase phaseBefore;
}

/// Optional delegate registered by a task-capable Ring 1 [SystemService] (`KanbanSystemService`)
/// to handle `taskId`-scoped operations on core RPC endpoints ([D-2010]).
abstract interface class TaskBoundRpcDelegate {
  /// Executes a `session/prompt` turn when `_meta["fm_agent_os/taskId"]` is non-null.
  Future<SyscallResult<TaskBoundPromptTurnOutcome>> runTaskBoundPromptTurn({
    required ManagedActorSession session,
    required String taskId,
    required String userInput,
    required List<ImageAttachmentRef> userImages,
    required String executionMode,
    ExecutionPriority? explicitPriority,
    String? modelOverride,
    String? reasoningEffortOverride,
    required bool hasReasoningEffortOverride,
    required bool hasExplicitReasoningEffortOverride,
    required void Function(Map<String, dynamic> teamEventPayload) emitSessionTeamEvent,
  });

  /// Handles `_fm_agent_os/jj_diff` when `params["taskId"]` is non-null.
  Future<SyscallResult<Map<String, dynamic>>> handleTaskDiff({
    required ManagedActorSession session,
    required String taskId,
  });

  /// Handles `_fm_agent_os/tx_squash` when `params["taskId"]` is non-null.
  Future<SyscallResult<Map<String, dynamic>>> handleTaskSquash({
    required ManagedActorSession session,
    required String taskId,
    String? message,
    required void Function(Map<String, dynamic> teamEventPayload) emitSessionTeamEvent,
  });

  /// Handles `_fm_agent_os/signal` when `params["taskId"]` is non-null.
  Future<SyscallResult<ProcessSignalDispatchResult>> handleTaskSignal({
    required ManagedActorSession session,
    required ProcessSignalKind signal,
    required String taskId,
    int? explicitPid,
    String? constraintMessage,
    required bool cascadeChildren,
  });
}
```

#### (3) `SystemServiceHost` と `SystemService` 本体インターフェース

```dart
/// Host runtime services exposed by `AcpServer` to mounted Ring 1 [SystemService]s ([D-2010]).
abstract interface class SystemServiceHost {
  ActorSessionManager get actorManager;
  BackgroundJobScheduler get jobScheduler;
  JjRepositoryLockRegistry get repoLockRegistry;
  ProviderExecutionQueue get providerQueue;
  ModelCatalogService get modelCatalogService;
  PersonaInspectionService get personaInspectionService;
  ProcessSignalDispatcher get processSignalDispatcher;
  ActorBootstrapFactory? get bootstrapFactory;
  String get jjExecutable;
  DateTime Function() get clock;
  bool get isDisposed;

  Set<String> get knownAgentHomeDirs;
  String? get activeWorkspaceCwd;
  String? get activeAgentHomeDir;

  int get chatMaxStepsPerTurn;
  int get autonomousMaxStepsPerTurn;

  /// Resolves an active in-memory [ManagedActorSession] by `params["sessionId"]`
  /// (throws `-32602` / `-32000` JsonRpcException matching `AcpServerHost.requireSession`).
  ManagedActorSession requireActiveSession(Map<String, dynamic> params);

  /// Resolves or reloads a [ManagedActorSession] by `params["sessionId"]`.
  Future<ManagedActorSession> requireOrReloadManagedSession(
    Map<String, dynamic> params,
  );

  /// Resolves optional `agentHomeDir` from `params`, `sessionId`, or active scope.
  Future<String?> resolveOptionalAgentHomeDir(Map<String, dynamic> params);

  /// Resolves active workspace `cwd` from `params`, `sessionId`, or active scope.
  String? resolveActiveWorkspaceCwd(Map<String, dynamic> params);

  /// Resolves `ModelPolicy` for `(agentHomeDir, cwd)`.
  ModelPolicy resolvePolicyForScope({
    required String? agentHomeDir,
    required String cwd,
  });

  /// Customizes a base [KernelBootstrapConfig] for auxiliary read-only analysis sessions
  /// (e.g. `TaskDecompositionService`).
  KernelBootstrapConfig customizeAuxiliaryBootstrapConfig(
    KernelBootstrapConfig base,
  );

  /// Emits a JSON-RPC notification (`method`, `params`) to the connected ACP peer.
  void sendNotification(String method, Map<String, dynamic> params);

  /// Emits `_fm_agent_os/team_event` (or session-scoped team event when [sessionId] is known).
  void emitTeamEvent(TeamEvent event, {String? sessionId});

  /// Emits `_fm_agent_os/chat_event` (`eventKind: 'task_notification'`) for [entry].
  void emitChatTaskNotification(ChatTimelineEntry entry);

  /// Registers a [PersonaUsageGuard] onto `PersonaManagementService`.
  void registerPersonaUsageGuard(PersonaUsageGuard guard);

  /// Registers the single optional [TaskBoundRpcDelegate] (throws [StateError] on duplicate).
  void registerTaskBoundRpcDelegate(TaskBoundRpcDelegate delegate);
}

/// Pluggable Ring 1 system service contract ([D-2010]).
abstract interface class SystemService {
  /// Unique identifier (e.g. `'kanban'`, `'echo_test'`).
  String get serviceId;

  /// Synchronously binds to [host] during `AcpServer` construction.
  void onMount(SystemServiceHost host);

  /// Synchronously registers extension JSON-RPC methods onto [registrar].
  void registerRpcRoutes(ServiceRpcRegistrar registrar);

  /// Tool display descriptors merged with core `kAcpSyscallCatalog` inside `AcpEventMapper`.
  List<ServiceSyscallDisplayDescriptor> get syscallDisplayDescriptors =>
      const <ServiceSyscallDisplayDescriptor>[];

  /// Resolves [SessionLifecyclePolicy] for [sessionKey] (used on both fresh creation and snapshot reload).
  SessionLifecyclePolicy? resolveSessionPolicy(
    SessionKey sessionKey,
    ExecutionRoots roots,
  ) =>
      null;

  /// Contributes capabilities, VFS ACLs, catalog entries, live syscalls, and prompt hints to a session.
  ServiceSessionContribution contributeToSession(
    ServiceSessionCompilationContext ctx,
  ) =>
      ServiceSessionContribution.empty;

  /// Contributes top-level status fields into `_fm_agent_os/status` (both daemon-wide and per-session).
  Map<String, dynamic> contributeStatus({ManagedActorSession? session}) =>
      const <String, dynamic>{};

  /// Pre-flight check invoked BEFORE `_fm_agent_os/workspace_switch` detaches [previousAgentHomeDir].
  /// Returning `true` causes `workspace_switch` to fail closed with `ECONFLICT: BOT_JOBS_ACTIVE`.
  FutureOr<bool> hasActiveBotHomeJobs(
    String previousAgentHomeDir, {
    String? activeWorkspaceCwd,
  }) =>
      false;

  /// Hook invoked during `_fm_agent_os/workspace_switch` after `cwd`/`agentHomeDir` pre-validation
  /// and before chat session rebind. Returning a non-null [SyscallError] aborts the switch fail-closed.
  Future<SyscallError?> onBeforeWorkspaceSwitch({
    required String newCwd,
    required String? newAgentHomeDir,
    required bool detachBotHome,
  }) async =>
      null;

  /// Asynchronously releases subscriptions, timers, and registries in reverse mount order during `AcpServer.dispose()`.
  Future<void> dispose();
}
```

### 6.2 `packages/agent_acp` 内の純化・移設ファイルと `AcpEventMapper` 動的合成

1. **`packages/agent_acp/lib/src/server/` から `packages/agent_kanban` へ移設する 5 ファイル**:
   - `board_crud_rpc_handlers.dart`
   - `board_decompose_squash_rpc_handlers.dart`
   - `board_rpc_common.dart`
   - `board_rpc_handlers.dart`
   - `board_workflow_rpc_handlers.dart`
2. **`vcs_stack_rpc_handlers.dart` の純化**:
   - `onStackList`, `onStackCreate`, `onStackUpdate`, `onStackEdit`, `onStackSync` の 5 ハンドラを `packages/agent_kanban` へ移設する。
   - コア側ファイルは `vcs_rpc_handlers.dart`（`VcsRpcHandlers`：`onTxRollback`, `onTxSquash`, `onJjDiff` の 3 メソッドのみ）へ改名・純化する。
3. **`acp_rpc_params.dart` / `acp_host_interfaces.dart` / `acp_notification_broadcaster.dart` / `acp_runtime_container.dart` の純化**:
   - `AcpRpcParams.optionalCardBudget` を `packages/agent_kanban` 側へ移設する。
   - `AcpRuntimeContainer` および `AcpServerHost` から `boardRegistry`, `taskDecompositionService`, `taskBoundTurnRunner`, `getOrCreateBoardCoordinatorForScope`, `resolveAndRestoreBoardCoordinator`, `buildBoardStatusSummary`, `requireStackedTaskManager` を撤去し、`AcpNotificationBroadcaster` から `_boardEventSubs` / `ensureSubscribedToBoard` / `emitBoardEventNotification` を撤去する（`KanbanSystemService` が `host.sendNotification(KanbanRpcNotifications.boardEvent, payload)` で直接送信する）。
4. **`acp_syscall_catalog.dart` と `acp_event_mapper.dart` の動的合成**:
   - `packages/agent_acp/lib/src/acp_syscall_catalog.dart` の `kAcpSyscallCatalog` からカンバン・積層タスク系 6 種（`sys_task_stack`, `sys_dispatch_card`, `sys_board_transition`, `sys_board_list`, `sys_board_update`, `sys_board_reorder`）を撤去し、`KanbanSystemService.syscallDisplayDescriptors` へ移設する。
   - `AcpEventMapper` コンストラクタに `Map<String, AcpSyscallDescriptor> extraSyscallDescriptors = const <String, AcpSyscallDescriptor>{}` を追加し、`_lookupDescriptor(String toolName) => kAcpSyscallCatalog[toolName] ?? extraSyscallDescriptors[toolName]` を `_buildToolMeta`, `title` 整形, `kind` 変換, `_buildToolResultContent` の全 4 箇所で使用する。

### 6.3 コア RPC における非マウント時（`--no-kanban`）の Fail-Closed 応答仕様

`TaskBoundRpcDelegate` が未登録（`--no-kanban` またはカンバン非マウント構成）の状態で各 RPC が呼ばれた場合の応答を以下に厳密固定する：

| RPC メソッド | 条件 | マウント時の動作 | **非マウント時の Fail-Closed 動作（副作用ゼロ）** |
| :--- | :--- | :--- | :--- |
| `_fm_agent_os/board_*`（全 14 種）<br/>`_fm_agent_os/stack_*`（全 5 種） | 任意の呼び出し | `KanbanSystemService` が登録したルートを実行 | `AcpRpcRouter.dispatchRequest` により JSON-RPC **`-32601` (`Method not found`)** |
| `session/prompt` | `_meta["fm_agent_os/taskId"]` 指定あり | `delegate.runTaskBoundPromptTurn(...)` へ委譲 | **画像 Blob 保存（`_ingestPromptImages`）およびチャット履歴追記（`_recordUserChatTimeline`）より前に検査**し、JSON-RPC **`-32602` (`Invalid params`)**, `data: {"code": "EINVAL", "reason": "TASK_SERVICE_NOT_MOUNTED"}` で即拒否 |
| `session/prompt` | `_meta["fm_agent_os/taskId"]` なし | コア `SessionPromptRpcHandlers` が直接 `host.actorManager.runPrompt(...)` を実行 | 同左（Single Mode A / Multi-Persona Bot Mode B/C とも 100% 正常動作） |
| `_fm_agent_os/jj_diff` | `params["taskId"]` 指定あり | `delegate.handleTaskDiff(...)` へ委譲 | JSON-RPC **`-32602` (`Invalid params`)**, `data: {"code": "EINVAL", "reason": "TASK_SERVICE_NOT_MOUNTED"}` |
| `_fm_agent_os/tx_squash` | `params["taskId"]` 指定あり | `delegate.handleTaskSquash(...)` へ委譲 | JSON-RPC **`-32602` (`Invalid params`)**, `data: {"code": "EINVAL", "reason": "TASK_SERVICE_NOT_MOUNTED"}`（`sys_tx_squash` 実行ゼロ） |
| `_fm_agent_os/signal` | `params["taskId"]` 指定あり | `delegate.handleTaskSignal(...)` へ委譲 | JSON-RPC **`-32602` (`Invalid params`)**, `data: {"code": "EINVAL", "reason": "TASK_SERVICE_NOT_MOUNTED"}` |
| `_fm_agent_os/status` | 任意の呼び出し | `KanbanSystemService.contributeStatus` が `'board': {...}` を寄与 | マウント済みサービスの寄与のみをマージ（カンバン非マウント時は `'board'` キー非含有または他サービスのキーのみ） |

---

### 6.4 `AcpServerConfig`・`agent_os_daemon --no-kanban`・`acp_cli_client --no-kanban` ライフサイクル

D-2011: `AcpServerConfig`・`agent_os_daemon --no-kanban`・`acp_cli_client --no-kanban` 起動／逆順破棄ライフサイクル

#### (1) `AcpServerConfig` サービス構成フィールドと起動／逆順破棄シーケンス
`packages/agent_acp/lib/src/server/acp_rpc_params.dart` の `AcpServerConfig`（L42-153）を更新する：
- `this.boardCoordinatorRegistry`（L75, L152）を `AcpServerConfig` から撤去する（テストで明示レジストリ注入が必要な場合は `KanbanSystemService(boardRegistry: ...)` を `services:` に渡せるようにする）。
- 以下の 3 フィールドを追加する：
  ```dart
  /// Mounts the default Ring 1 `KanbanSystemService` when `true` (default `true`;
  /// set to `false` by `agent_os_daemon --no-kanban`; [D-2011]).
  final bool enableKanban;

  /// Optional explicit list of [SystemService]s to mount. When non-null, overrides
  /// [enableKanban] completely (e.g. `services: const []` or `services: [MockEchoService()]`).
  final List<SystemService>? services;

  /// Additional [SystemService]s mounted after the default service list when [services] is `null`.
  final List<SystemService> extraServices;
  ```
- **`AcpServer` コンストラクタ内の同期マウント手順**:
  1. `final resolvedServices = config.services ?? <SystemService>[if (config.enableKanban) KanbanSystemService(jjExecutable: config.jjExecutable, clock: config.clock), ...config.extraServices];`
  2. コア 6 個の `AcpRpcModule`（`SessionRpcHandlers`, `VcsRpcHandlers`, `ContextGrowthRpcHandlers`, `WorkspaceRpcHandlers`, `SharedBoardRpcHandlers`, `ChatRpcHandlers`）を `_router` に登録する。
  3. `resolvedServices` を先頭から順に走査し、`serviceId` 重複があれば `StateError` を送出、`service.onMount(this)` → `service.registerRpcRoutes(_serviceRpcRegistrar)` → `syscallDisplayDescriptors` 登録（コア `kAcpSyscallCatalog` や他サービスとの名前衝突時は `StateError`）を同期実行する。
- **`AcpServer.dispose()` 内の厳密逆順破棄手順**:
  1. `_disposed = true; cancelActiveTurns('AcpServer.dispose');`
  2. マウント済み `_mountedServices.reversed` を **逆順（`N-1 .. 0`）** に `try { await service.dispose(); } catch (e) { stderr.writeln('[system_service:${service.serviceId}] dispose error: $e'); }` で破棄する。
  3. その後、`_container.dispose(disposeSessions: _wiring.disposeSessions)` でコアの `GroupChatOrchestrator` → `PersonaManagementService` → `SharedBoardCoordinatorRegistry` → `BackgroundJobScheduler` → セッション購読 → `ActorSessionManager` → `ModelCatalogService` を逆順破棄する。

#### (2) `agent_os_daemon`・`acp_cli_client`・`ContextInspectionService` の `--no-kanban` 配線
1. **`packages/agent_acp/bin/agent_os_daemon.dart`**:
   - `ArgParser`（L113 付近）に `..addFlag('no-kanban', negatable: false, help: 'Start without mounting the Ring 1 Kanban / StackedTask system service.')` を追加する。
   - `AcpServerConfig(..., enableKanban: !parsed.flag('no-kanban'))` を渡す。
   - `stdout` NDJSON 純粋性（`E3-3`）を 100% 維持する。
2. **`packages/agent_acp/lib/src/cli/acp_cli_runner.dart` および `context_inspect_subcommand.dart`**:
   - `AcpCliRunner.buildArgParser()` および `ContextInspectSubcommand` の `ArgParser` に `--no-kanban`（`negatable: false`）を追加する。
   - `AcpCliRunner` が子デーモンを起動する際、`AcpCliRunner.resolveDaemonLaunch(..., noKanban: parsed.flag('no-kanban'))` を通じて `--no-kanban` を子 `agent_os_daemon` に転送する。
   - `ContextInspectionRequest`（`packages/agent_runtime/lib/src/context_inspection_service.dart` L8）に `final List<SystemService> services;`（既定 `const <SystemService>[]`）を追加する。
     - デーモン RPC `_fm_agent_os/context_inspect`（`context_inspect_rpc_handlers.dart`）は現在マウント済みの `host.mountedServices` を渡す。
     - CLI オフラインサブコマンド `acp_cli_client context inspect` は `--no-kanban` 未指定時は `[KanbanSystemService()]`、指定時は `const <SystemService>[]` を渡す。これによりオフライン `context inspect` でも `sys_board_*` / `sys_dispatch_card` / `sys_task_stack` の露出有無・トークン見積もりがライブデーモンと完全一致する。
3. **`--no-kanban` 接続時の CLI `/kanban`・`/stack` Fail-Closed 動作（`REQ-07` 条件 3）**:
   - `CliKanbanReadCommands` / `CliKanbanMutationCommands` および `CliVcsAndGrowthCommands.handleStack` は `peer.sendRequest` が送出する `JsonRpcException`（`-32601 Method not found`）を捕捉し、`[Kanban Error]` / `[Stack Error]` を出力して `const CliLineAction(failed: true)` を返すため、クラッシュせず安全に失敗終了する。

### 6.5 設計根拠と棄却した代替案
- **採用理由**: `onMount` / `registerRpcRoutes` を同期、`dispose` を非同期逆順とすることで、既存の同期 `AcpServer(...)` テスト群を 1 行も壊さずにプラグイン着脱を実現できる。また `ContextInspectionRequest` にも `services` を通すことで、`REQ-03` 条件 5 の `context inspect` 整合をライブ／オフライン双方で保証できる。
- **棄却した代替案**: `AcpServer.createAsync(...)` に全面変更する案は、既存の全 ACP サーバーテストの初期化コードを不必要に破壊するため棄却した。

### 6.6 異常系・再起動・状態失効時の振る舞いと `REQ-03` 確認手順
- **異常系・状態失効時の振る舞い**:
  - `workspace_switch` で `detachBotHome: true` が指定された際、いずれかのマウント済みサービスの `hasActiveBotHomeJobs` が `true` を返した場合は、状態変更前に `ECONFLICT: BOT_JOBS_ACTIVE`（`-32000`）で即座に拒否される。`--no-kanban` 時はカンバンサービスが存在しないため、コアの `groupChatOrchestrator.isDiscussionActive` と `jobScheduler.statusCountsForAgentHome` のみでクリーンに判定される。
  - テスト用カスタムサービスと別サービスが同一 RPC 名または同一 syscall 名を登録した場合は `StateError` で即時検出される。
- **`REQ-03` 確認手順**:
  1. `AcpServerConfig(enableKanban: false)` および `agent_os_daemon --no-kanban` 実プロセスにて、(a) Segment 0 `leadToolSchemas`・グループチャットプロンプト・`SyscallGate`・`AcpRpcRouter` に 6 syscall / 19 RPC が一切存在しないこと、(b) カンバン syscall 直接呼び出しが `EINVAL: UNKNOWN_SYSCALL`、`board_list` / `stack_list` が `-32601`、`taskId` 付き `session/prompt`・`jj_diff`・`tx_squash`・`signal` が `-32602` (`TASK_SERVICE_NOT_MOUNTED`) となること、(c) Mode A および Bot Mode B/C の全コア機能（FS / `jj` Tx / `sys_exec` / Ring 3 `sys_spawn` + `sys_jj_merge` / `sys_ask_persona` / `SharedBoard` / `group_chat_send` / `RetrospectiveRunner` / `context inspect`）が完動することを確認する。
  2. カンバン非依存のモック `SystemService`（例: `EchoTestSystemService`, `requiredScope: 'svc:echo_test'`）を `AcpServerConfig(services: [EchoTestSystemService()])` でマウントし、専用スコープ付き syscall・`AcpEventMapper` 表示変換・拡張 RPC・逆順 `dispose()` がコア無改変で動作することを自動テストで確認する。

---

## 7. 後続 `PT-02b`（`packages/agent_kanban` 設計）への引き継ぎインターフェース要約

後続の `PT-02b` は、本仕様書の `[D-2001]`〜`[D-2011]` で確定した以下の実コード整合インターフェースを直接実装・呼び出して `packages/agent_kanban`（`KanbanSystemService`）を設計する：

1. **パッケージ構成とワイヤ定数（[D-2001]）**:
   - `packages/agent_kanban` は `agent_wire`, `agent_kernel`, `agent_domain`, `agent_drivers`, `agent_runtime` のみに依存する。
   - 実在 14 `board_*`（`boardList, boardCreate, boardUpdate, boardReorder, boardDecomposePreview, boardBatchCreate, boardTransition, boardAnswerInput, boardRunReview, boardRetryIntegrate, boardArchive, boardDelete, boardBatchDelete, boardPlanSquash`）＋ 5 `stack_*`（`stackList, stackCreate, stackUpdate, stackEdit, stackSync`）＋ `boardEvent` を `KanbanRpcMethods` / `KanbanRpcNotifications` として公開する。
2. **Ring 0 Capability スコープ（[D-2002], [D-2003]）**:
   - 6 種 syscall（`sys_dispatch_card`, `sys_board_transition`, `sys_board_list`, `sys_board_update`, `sys_board_reorder`, `sys_task_stack`）の `SyscallCatalogEntry` と `SyscallDefinition` に `requiredScope: 'svc:kanban'`（読取系 `sys_board_list` は `CapRight.read`、変更系 5 種は `CapRight.writeCow`；`sys_task_stack` は `customSchemaPredicate: (ctx) => ctx.isStage3Team || ctx.roots.isBotMode`）を設定する。
   - `contributeToSession` で非相談セッションに対し `CapabilityEntry(handle: const CapHandle('cap_svc_kanban'), resourceScope: 'svc:kanban', rights: const <CapRight>{CapRight.read, CapRight.writeCow})` を寄与する。
3. **純粋 `JjDriver` 呼び出し（[D-2004]〜[D-2006]）**:
   - 物理パス `.agent_os/ws/card_${JjWorkspaceOps.sanitizeIdToken(cardId)}`（`ws-card-...`）および `.agent_os/ws/task_$taskId`（`ws-task-...`）を `agent_kanban` 側で生成し、`jjDriver.allocateNamedWorkspace` / `reattachNamedWorkspace` / `removeNamedWorkspace` を呼ぶ。
   - カスケード同期・ワーカー統合・履歴 `diff` は `jjDriver.syncWorkspaceAndCascade` / `integrateChangesIntoWorkspaceAndCascade` / `diffTargetWithFallback` を使用する。
   - `JjMainlineCardIntegrator` および `JjPlanSquashOps` は `jjDriver.runSerializedSession` / `jjDriver.runAtomicOps` から受け取る `JjTransactionSession`（`tx.cliRunner`, `tx.workspaceManager`）上で実行し、`Level 1 (WorkspaceTaskLedger) -> Level 2 (JjDriver._mutex)` のロック順序を厳守する。
4. **セッションポリシー・ACL・ガード・学習連携・`KernelBootstrapConfig` 結線（[D-2007]〜[D-2009]）**:
   - `'card:*'` / `'task:*'` に `SessionLifecyclePolicy(executionCategory: SessionExecutionCategory.autonomousTask, defaultPriority: ExecutionPriority.normal, forcePersistSnapshotOnTurnEnd: true, preserveOnWorkspaceSwitch: true, deferImmediateTurnLearning: true, onTurnTrajectoryCaptured: ...)` を返し、カード確定時に `jobScheduler.recordSupervisedSkillOutcome` / `enqueueSupervisedRetrospective` を呼び出す。
   - コア `VfsAclPolicyBuilder.botHomeTaskReadOnlySubpaths` が `'/workspace/board'` 全体の Read-Only 保護（`proposals/*.json` 保護等）を維持した上で、`KanbanSystemService` マウント時のみ Bot Mode セッションに書込例外 `extraBotHomeWritableExceptionSubpaths: const ['/workspace/board/cards/*/artifacts']`（および `extraGroupChatActionHints`, `extraStage3ToolBullets`, `customPostWorkerHint`, `buildRuntimeSyscalls`, `customWorkingCopySyncForPcb`）を寄与し、`host.registerPersonaUsageGuard` で未完了カード担当ペルソナの削除を `ECONFLICT: PERSONA_IN_USE` で拒否する。
   - `KernelBootstrapConfig.deriveChildSession` の `DerivedSessionKind.autonomousTaskExecution`（`'card:<id>'` および `'card:<id>:review'`）と `rehydratedActor` は `extraServiceCapabilities` / `extensionCatalogEntries` / `runtimeSyscallBuilders` 等のサービス寄与フィールド一式を親から継承し、`personaConsult` / `retrospective` は非継承隔離する。
5. **ホストマウント（[D-2010], [D-2011]）**:
   - `KanbanSystemService implements SystemService, TaskBoundRpcDelegate` として同期 `onMount` / `registerRpcRoutes`、6 個の `ServiceSyscallDisplayDescriptor`、`TaskBoundRpcDelegate` 4 メソッド、`contributeStatus`（`'board'` サマリ）、`hasActiveBotHomeJobs` / `onBeforeWorkspaceSwitch`、および非同期 `dispose()` を実装する。
