# 詳細設計書 1（`42_spec_shared_board_and_host_facades.md`）：`agent_shared_board` 分離と `SystemServiceHost` 狭小ファサード

- **親仕様書**: [40_specification.md](./40_specification.md)（対象: `[REQ-01]`〜`[REQ-04]`, `[D-2301]`〜`[D-2307]`）
- **基準版**: Git `HEAD` `a8cc6e4`

---

## 1. `packages/agent_shared_board` パッケージ構造（`[D-2301]` / `[REQ-01]`）

### 1.1 `pubspec.yaml` とワークスペース構成

`packages/agent_kanban/pubspec.yaml` を手本に、`packages/agent_shared_board/pubspec.yaml` を新設する。`agent_kanban` への依存は持たせない。

```yaml
name: agent_shared_board
description: Ring 1 collaborative Markdown SharedBoard SystemService.
version: 0.1.0
publish_to: none

environment:
  sdk: ^3.10.0

resolution: workspace

dependencies:
  agent_domain: ^0.1.0
  agent_drivers: ^0.1.0
  agent_kernel: ^0.1.0
  agent_runtime: ^0.1.0
  agent_wire: ^0.1.0
  meta: ^1.15.0
  path: ^1.9.0

dev_dependencies:
  lints: ">=5.0.0 <7.0.0"
  test: ^1.25.0
```

> **依存の最小化メモ**: `SharedBoardStore` は `agent_drivers` が既にエクスポートしている `AtomicFileWriter`, `HostPathUtils`, `Utf8TextGuard`, `YamlFrontmatterParser`, `AsyncMutex` を再利用するため、`yaml` への直接依存は不要。`agent_runtime` は `WorkspaceScopedRegistry`, `SyscallAccessGuard`, `SystemService`, `ServiceManifest` を既にエクスポートしている（`SyscallArgsReader` が未エクスポートの場合は `agent_runtime.dart` からエクスポート追加せず、`agent_shared_board` 内で直接読むか `agent_runtime.dart` の既存公開シンボルへ寄せる）。

### 1.2 ディレクトリ構成とエクスポート API

```text
packages/agent_shared_board/
  pubspec.yaml
  lib/
    agent_shared_board.dart              # 公開バレル
    src/
      domain/
        shared_board_document.dart       # SharedBoardDocument（agent_domain から移設）
      store/
        shared_board_store.dart          # SharedBoardStore（agent_drivers から移設）
      coordinator/
        shared_board_coordinator.dart    # SharedBoardEventKind, SharedBoardEvent,
                                         # SharedBoardCoordinatorRegistry, SharedBoardCoordinator
      syscalls/
        shared_board_command_specs.dart  # buildSharedBoardCommandSpecs(...)（旧 shared_board_syscalls.dart 置換）
      rpc/
        shared_board_rpc_handlers.dart   # SharedBoardRpcHandlers（agent_acp から移設・ServiceRpcRegistrar 対応）
                                         # ＋ パッケージ内ローカルヘルパ（agent_wire の WireJsonParamsReader / JsonRpcException
                                         #    および throwSyscallRpcError 移植、`agent_acp` 非依存）
      shared_board_system_service.dart   # SharedBoardSystemService（SystemService 実装）
  test/
    shared_board_system_service_test.dart # Manifest, 3経路実行, アクセスガード, 最小モックホスト, VFS, 通知, dispose
    shared_board_store_and_document_test.dart # 移設した永続・バリデーション単体テスト
```

`lib/agent_shared_board.dart` は上記 6 ファイルをエクスポートする。`agent_acp` のみ `agent_shared_board` に依存する。

### 1.3 `pubspec.yaml` / `mise.toml` 変更点

- ルート `pubspec.yaml` の `workspace:` に `- packages/agent_shared_board` を追加（計 9 パッケージ）。
- `mise.toml`:
  - `pub:get`, `analyze`, `test` の説明文を `8` → `9` パッケージへ更新。
  - `build:daemon` と `build:cli` の `sources` に `"packages/agent_shared_board/**/*.dart"` を追加。
  - `test` の `run` コマンドに `packages/agent_shared_board/test` を追加。

---

## 2. コア 4 パッケージ撤去マップと Ring 0 無変更（`[D-2302]` / `[REQ-01]`）

### 2.1 撤去・修正一覧

| パッケージ | ファイル | 操作 | 撤去・修正シンボル / 内容 |
| :--- | :--- | :---: | :--- |
| **`agent_kernel`** | （全ファイル） | **変更なし** | **差分 0 行**（`git diff a8cc6e4 -- packages/agent_kernel/` が空）。 |
| **`agent_domain`** | `lib/src/shared_board_document.dart` | **削除** | `SharedBoardDocument` を `agent_shared_board` へ移設。 |
| **`agent_domain`** | `lib/agent_domain.dart` | 修正 | `export 'src/shared_board_document.dart';` を削除。 |
| **`agent_domain`** | `test/renewal_domain_models_test.dart` | 修正 | `SharedBoardDocument` テストを `agent_shared_board/test/` へ移設。 |
| **`agent_drivers`** | `lib/src/shared_board/shared_board_store.dart` | **削除** | `SharedBoardStore` を `agent_shared_board` へ移設。ディレクトリごと削除。 |
| **`agent_drivers`** | `lib/fs_jj_drivers.dart` | 修正 | `export 'src/shared_board/shared_board_store.dart';` を削除。 |
| **`agent_drivers`** | `test/renewal_stores_and_browser_test.dart` | 修正 | `SharedBoardStore` テストを `agent_shared_board/test/` へ移設。 |
| **`agent_runtime`** | `lib/src/shared_board/shared_board_coordinator.dart` | **削除** | `SharedBoardCoordinator*`, `SharedBoardEvent*` を `agent_shared_board` へ移設。 |
| **`agent_runtime`** | `lib/src/shared_board/shared_board_syscalls.dart` | **削除** | `sysSharedBoard*Name`, `buildSharedBoard*` を移設・Manifest 化。ディレクトリごと削除。 |
| **`agent_runtime`** | `lib/agent_runtime.dart` | 修正 | `src/shared_board/*` の 2 export を削除。 |
| **`agent_runtime`** | `lib/src/syscalls/syscall_catalog.dart` | 修正 | `_staticSharedBoardSchemas` と `sys_shared_board_{list,read,write}` の 3 エントリを削除（**`coreEntries`: 48 → 45**）。 |
| **`agent_runtime`** | `lib/src/bootstrap/session_context_compiler.dart` | 修正 | 固定 `'/workspace/shared_boards'`・`defaultSharedBoardCapHandle`・`'svc:shared_board'` 自動付与を削除（すべて `ServiceManifest` / `contributeToSession` 経由へ一本化）。 |
| **`agent_runtime`** | `lib/src/bootstrap/bootstrap_config.dart` | 修正 | `sharedBoardCoordinator` フィールド・引数・getter・`copyWith` を削除。 |
| **`agent_runtime`** | `lib/src/kernel_bootstrap.dart` | 修正 | `sharedBoardCoordinator` と `buildSharedBoardSyscallDefinitions(...)` 登録を削除。 |
| **`agent_runtime`** | `lib/src/session/chat_workspace_rebind_service.dart` | 修正 | `newSharedBoardCoordinator` パラメータと受け渡しを削除。 |
| **`agent_runtime`** | `lib/src/actor_session_manager.dart` | 修正 | `newSharedBoardCoordinator` パラメータを削除。 |
| **`agent_runtime`** | `lib/src/prompts/agent_prompts.dart` | 修正 | `buildGroupMentionTurnPrompt` 内の `` `sys_shared_board_*` `` 直書き 2 か所を削除（`[D-2305]`）。 |
| **`agent_acp`** | `lib/src/acp_syscall_catalog.dart` | 修正 | `sys_shared_board_{list,read,write}` の 3 記述子を削除（**`kAcpSyscallCatalog`: 47 → 44**）。 |
| **`agent_acp`** | `lib/src/server/shared_board_rpc_handlers.dart` | **削除** | `SharedBoardRpcHandlers` を `agent_shared_board` へ移設。 |
| **`agent_acp`** | `lib/src/server/acp_host_interfaces.dart` | 修正 | `sharedBoardRegistry`, `getOrCreateSharedBoardCoordinator`, `emitSharedBoardEventNotification` を削除。 |
| **`agent_acp`** | `lib/src/server/acp_runtime_container.dart` | 修正 | `sharedBoardRegistry` のフィールド・初期化・`disposeAll()` 呼出を削除。 |
| **`agent_acp`** | `lib/src/server/acp_workspace_scope_state.dart` | 修正 | `getOrCreateSharedBoardCoordinator` を削除。 |
| **`agent_acp`** | `lib/src/server/acp_notification_broadcaster.dart` | 修正 | `emitSharedBoardEventNotification` を削除（`SharedBoardSystemService` が `ServiceHostCore.sendNotification(AcpNotifications.sharedBoardEvent, event.toJson())` で直接送信）。 |
| **`agent_acp`** | `lib/src/server/acp_bootstrap_wiring.dart` | 修正 | `resolvedSharedBoard` と `sharedBoardCoordinator:` 受け渡しを削除。 |
| **`agent_acp`** | `lib/src/server/workspace_rpc_handlers.dart` | 修正 | `getOrCreateSharedBoardCoordinator` / `newSharedBoardCoordinator` 呼出を削除（`onBeforeWorkspaceSwitch` 経由へ統一、`[D-2306]`）。 |
| **`agent_acp`** | `lib/src/acp_server.dart` | 修正 | `SharedBoardRpcHandlers(this)` 登録と `sharedBoardRegistry` / `getOrCreateSharedBoardCoordinator` / `emitSharedBoardEventNotification` を削除。`SharedBoardSystemService` をマウント対象へ追加（`[D-2309]`）。 |
| **`agent_acp`** | `test/acp_renewal_rpc_test.dart` | 修正 | `kAcpSyscallCatalog` 47 → 44 削減に伴い、`sys_shared_board_{list,read,write}` の `mapToolKind` / `formatToolTitle` 検証を `kanbanMapper` と同様に `ToolCallNormalizer` / `SharedBoardSystemService` 経由へ更新する（`RV-001`）。 |

> **互換維持（変更しないもの）**:
> - `packages/agent_wire/lib/src/acp_protocol_constants.dart`: `AcpMethods.sharedBoard*`（5 種）・`AcpNotifications.sharedBoardEvent` は通信定数としてそのまま維持。
> - `packages/agent_workbench/`: Pure-Wire クライアントのため変更不要。
> - `packages/agent_acp/lib/src/cli/cli_shared_board_commands.dart`・`cli_session_renderer.dart`・`acp_cli_runner.dart`: Wire 経由のため変更不要。

---

## 3. `SharedBoardSystemService` 単一 `ServiceManifest`（`[D-2303]` / `[REQ-02]`）

### 3.1 `ServiceManifest` 宣言

- `serviceId`: `'shared_board'`
- `version`: `'1.0.0'`
- `displayName`: `'Shared Markdown Boards'`
- `description`: `'Collaborative Bot-home Markdown shared boards with serialized atomic persistence.'`
- `whenToUse`: `'Listing, reading, creating, appending, replacing text in, or clearing shared Markdown notes under Bot Home.'`
- `ownedSessionKeyPrefixes`: `const <String>{}`
- `ownedWorkspacePrefixes`: `const <String>{}`
- `botHomeReadOnlySubpaths`: `const <String>['shared_boards']`
- `botHomeWritableExceptions`: `const <String>[]`
- `usesServiceMaxStepsForOwnedWorkspaces`: `false`
- `rpcMethods`: `const <String>{AcpMethods.sharedBoardList, AcpMethods.sharedBoardGet, AcpMethods.sharedBoardSave, AcpMethods.sharedBoardSetActive, AcpMethods.sharedBoardDelete}`（5 種）
- `rpcNotifications`: `const <String>{AcpNotifications.sharedBoardEvent}`（1 種）

### 3.2 `commands`（3 操作）

| `name` | `exposureTier` | 正規 `direct` 名 | `legacyAliases` | `effect` / `requiredRight` | `opensPassGateOnMutation` | `applyIoCap` |
| :--- | :---: | :--- | :--- | :--- | :---: | :---: |
| `list` | `direct` | `shared_board_list` | `['sys_shared_board_list']` | `read` / `CapRight.read` | `false` | `false` |
| `read` | `direct` | `shared_board_read` | `['sys_shared_board_read']` | `read` / `CapRight.read` | `false` | `false` |
| `write` | `direct` | `shared_board_write` | `['sys_shared_board_write']` | `write` / `CapRight.writeCow` | `true` | `false` |

- `inputSchema` / `validateArgs` / `resultSummaryBuilder` / `handler` は現行 `shared_board_syscalls.dart` と 100% 同等。
- **アクセスガード**: 3 コマンドすべてで `exposurePolicy`（および必要に応じた `checkPreconditions`）により、① Ring 3 子ワーカー拒否、② 読み取り専用相談セッション拒否（`CONSULT_MUTATION_DENIED`）、③ Mode A（`--bot-home` なし）拒否、④ 非 Task Phase 拒否を従来どおり Fail-Closed で強制する。
- **Capability 付与**: `contributeToSession(ctx)` は、`ctx.roots.isBotMode && !ctx.isConsultSession` のとき `CapabilityEntry(handle: CapHandle('cap_svc_shared_board'), resourceScope: 'svc:shared_board', rights: {CapRight.read, CapRight.writeCow})` を返す（Task Phase 昇格時は既存の `SessionContextCompiler.grantTaskPhaseServiceCapabilities` により `extraServiceCapabilities` として付与される）。

---

## 4. 永続互換・VFS Read-Only 保護（`[D-2304]` / `[REQ-03]`）

- `<bot_home>/shared_boards/<boardId>.md` および `_active.json` の形式、`SecretRedactor`、BOM 除去・LF 正規化、`AtomicFileWriter`、単一 daemon 内 `AsyncMutex`（`_boardMutex`）直列化は現行 `SharedBoardStore` / `SharedBoardCoordinator` をそのまま移設して 100% 維持する。
- `SharedBoardCoordinator._mutateBoard` / `setActiveBoard` / `deleteBoard` は **必ず `_boardMutex` 解放後** に `_emitEvent(pendingEvent)` を呼び出し、登録された `onEvent` コールバックが `_core.sendNotification(AcpNotifications.sharedBoardEvent, event.toJson())` を送出する。
- `ServiceManifest.botHomeReadOnlySubpaths: ['shared_boards']` は `ServiceRegistry.applyContributionsToConfig` が `'/workspace/shared_boards'` へ正規化して `extraBotHomeReadOnlySubpaths` へ追加するため、マウント時のみ VFS Read-Only 保護が有効になり、非マウント時は保護対象から外れる。

---

## 5. グループチャットプロンプト移設配線（`[D-2305]` / `[REQ-03]`）

実コード確認結果：`ServiceRegistry.applyContributionsToConfig` → `KernelBootstrapConfig.extraGroupChatActionHints` → `KernelBootstrap.extraGroupChatActionHints` → `GroupChatOrchestrator.extraGroupChatActionHints` → `AgentPrompts.buildGroupMentionTurnPrompt(extraGroupChatActionHints: ...)` の配線は **既に完成している**。

そのため、変更は以下の 2 点のみで完結する：

1. `packages/agent_runtime/lib/src/prompts/agent_prompts.dart` の `buildGroupMentionTurnPrompt` から ``'You may inspect `/workspace` read-only or update shared notes via `sys_shared_board_*`. '`` の 2 か所を ``'You may inspect `/workspace` read-only. '`` へ変更する。
2. `SharedBoardSystemService` に定数を定義し、`contributeToSession(ctx)` が `ctx.roots.isBotMode && ctx.isGroupChatSession` のときに `extraGroupChatActionHints` へ寄与する：
   ```dart
   static const String kGroupChatHint =
       'You may update shared notes via `shared_board_list`, `shared_board_read`, or `shared_board_write`.';
   ```
   これにより、`shared_board` 非マウント時はグループチャットプロンプトに共有ボード案内が一切露出しない。

---

## 6. `workspace_switch` 再束縛・破棄・Fail-Closed（`[D-2306]` / `[REQ-03]`）

1. **`SharedBoardCoordinatorRegistry` の所有**: `SharedBoardSystemService` が `_coordinatorRegistry` を所有する（コンストラクタ注入も可）。`onEvent` は `_core.isDisposed` を検査してから `_core.sendNotification(AcpNotifications.sharedBoardEvent, event.toJson())` を呼ぶ。
2. **ハンドラ／RPC の動的解決とローカルヘルパ自前化（`RV-002`）**:
   - `SharedBoardSystemService` のコマンドハンドラと `SharedBoardRpcHandlers` は固定の `SharedBoardCoordinator` を握らず、呼び出し時の **`executionRoots.agentHomeDir`（コマンド）** または **`_workspace.resolveOptionalAgentHomeDir(params)`（RPC）** から `_coordinatorRegistry.getOrCreate(agentHomeDir: ...)` で都度解決する。
   - `packages/agent_shared_board` は `agent_acp` に依存しないため、`SharedBoardRpcHandlers` は `agent_kanban` と同様に **`agent_wire` の `WireJsonParamsReader` / `JsonRpcException` を用いたパッケージ内ローカルパラメータヘルパおよび `throwSyscallRpcError` を移植** する（`AcpRpcParams` 等の `agent_acp` 内部クラスへは依存しない）。
   - ローカル `_resolveCoordinator(Map<String, dynamic> params)` は `_workspace.resolveOptionalAgentHomeDir(params)` を呼び、戻り値が `null` または空文字の場合は `JsonRpcException(JsonRpcErrorCode.invalidParams, ..., data: const <String, dynamic>{'reason': 'SHARED_BOARD_REQUIRES_BOT_HOME'})` を送出して Fail-Closed とする。
3. **`workspace_switch` 時の再束縛と失効**:
   - `onBeforeWorkspaceSwitch({newCwd, newAgentHomeDir, detachBotHome})` を実装し、`detachBotHome == false && newAgentHomeDir != null` のときは新ホーム用コーディネータを事前取得（`getOrCreate`）し、`onEvent` を確実に束縛する。
   - `ChatWorkspaceRebindService` がセッションを再生成・リバインドする際、新しい `executionRoots.agentHomeDir` が `KernelBootstrap` に渡るため、コマンドハンドラが参照するコーディネータは自動的に新ホームへ切り替わる（旧ボットホームのコーディネータはセッションに残らない）。
4. **`dispose()`**: `SharedBoardSystemService.dispose()` は `_disposed = true` を設定してから `await _coordinatorRegistry.disposeAll()` を呼ぶ（冪等・複数回呼び出し安全）。
5. **非マウント時 Fail-Closed**: `SharedBoardSystemService` がマウントされていない場合、`registerRpcRoutes` は呼ばれないため 5 種 RPC は `AcpRpcRouter` により `-32601`（Method not found）で拒否され、3 経路ツール呼出も `ServiceRegistry` に存在しないためハンドラ未到達で拒否される。

---

## 7. `SystemServiceHost` の狭小ファサード分割（`[D-2307]` / `[REQ-04]`）

### 7.1 現行 27 メンバーの完全分類（実コード `system_service.dart` L157-218 基準）

> **注記**: 要望文書では概数「22 メンバー」と記載されていたが、基準 `a8cc6e4` の `SystemServiceHost` 実コードには **16 getter ＋ 11 method ＝ 計 27 メンバー** が存在する。全 27 メンバーを漏れなく以下 4 ファサードへ分類する。`SystemEventBus` は Step 3 移管のため含めない。

| ファサード | 必須/任意 | 含まれるメンバー（計 27） |
| :--- | :---: | :--- |
| **`ServiceHostCore`** | 全サービス必須 | `clock`, `isDisposed`, `activeWorkspaceCwd`, `activeAgentHomeDir`, `sendNotification`（5 メンバー） |
| **`ServiceHostWorkspace`** | 任意 | `repoLockRegistry`, `jjExecutable`, `knownAgentHomeDirs`, `resolveOptionalAgentHomeDir`, `resolveActiveWorkspaceCwd`（5 メンバー） |
| **`ServiceHostRuntime`** | 任意 | `actorManager`, `jobScheduler`, `providerQueue`, `modelCatalogService`, `personaInspectionService`, `processSignalDispatcher`, `bootstrapFactory`, `chatMaxStepsPerTurn`, `autonomousMaxStepsPerTurn`, `requireActiveSession`, `requireOrReloadManagedSession`, `resolvePolicyForScope`, `customizeAuxiliaryBootstrapConfig`, `emitTeamEvent`, `emitChatTaskNotification`（15 メンバー） |
| **`ServiceHostExtensions`** | 任意 | `registerPersonaUsageGuard`, `registerTaskBoundRpcDelegate`（2 メンバー） |

### 7.2 型階層と最小権限化

`packages/agent_runtime/lib/src/services/system_service.dart` に以下を定義する：

```dart
abstract interface class ServiceHostCore { /* 5 members */ }
abstract interface class ServiceHostWorkspace { /* 5 members */ }
abstract interface class ServiceHostRuntime { /* 15 members */ }
abstract interface class ServiceHostExtensions { /* 2 members */ }

/// Role-scoped facade bundle for services that only need a subset of host capabilities.
class ServiceHostContext {
  const ServiceHostContext({
    required this.core,
    this.workspace,
    this.runtime,
    this.extensions,
  });

  factory ServiceHostContext.fromHost(SystemServiceHost host) =>
      ServiceHostContext(
        core: host,
        workspace: host,
        runtime: host,
        extensions: host,
      );

  final ServiceHostCore core;
  final ServiceHostWorkspace? workspace;
  final ServiceHostRuntime? runtime;
  final ServiceHostExtensions? extensions;
}

/// Full Ring 1 host surface implemented by `AcpServer` (composed of the 4 narrow facades).
abstract interface class SystemServiceHost
    implements
        ServiceHostCore,
        ServiceHostWorkspace,
        ServiceHostRuntime,
        ServiceHostExtensions {}
```

- **`SharedBoardSystemService`（最小権限）**:
  - フィールドは `late ServiceHostCore _core;` と `late ServiceHostWorkspace _workspace;` **のみ** を保持し、`ServiceHostRuntime` / `ServiceHostExtensions` への参照・import を一切持たない。
  - `mountWith({required ServiceHostCore core, required ServiceHostWorkspace workspace})` を公開し、`onMount(SystemServiceHost host)` は `mountWith(core: host, workspace: host)` へ委譲する。
  - 単体テストでは `ServiceHostCore` + `ServiceHostWorkspace` だけを実装した最小モックでマウント・全操作・通知・`dispose()` を検証できる。
- **`KanbanSystemService` と既存テストモック**:
  - `SystemServiceHost` が 4 ファサードを `implements` するため、`AcpServer` と既存 `_MockSystemServiceHost` はインターフェース整合を維持したまま動作する。
  - `KanbanSystemService` は `onMount(SystemServiceHost host)` で 4 ファサードを受け取る構造とし、将来の Step 3（`eventBus` 追加）・Step 4（`jobScheduler` 置換）へ無摩擦で移行できる。

---

## 8. `[REQ-01]`〜`[REQ-04]` の具体的な確認手順

1. **9 パッケージ・撤去・Ring 0 差分 0 行（`[D-2301]`, `[D-2302]`）**:
   - `git diff a8cc6e4 -- packages/agent_kernel/` が空であることを確認。
   - `packages/agent_acp/test/acp_rpc_router_and_syscall_catalog_test.dart` で `SyscallCatalog.coreEntries.length == 45`, `kAcpSyscallCatalog.length == 44` を確認。
   - コア 4 パッケージに `shared_board_document.dart`, `shared_board_store.dart`, `lib/src/shared_board/` が存在しないことを確認。
2. **Manifest・3 経路・ガード・最小モック（`[D-2303]`, `[D-2307]`）**:
   - `dart test packages/agent_shared_board/test/` を実行し、① `shared_board_*` / `sys_shared_board_*` / `sys_service_call` 3 経路一致・Quota 単一消費・`invokedViaAlias` 監査、② Ring 3 / consult / Mode A / 非 Task Phase 拒否、③ `LeadingPassStreamGate` 参照維持／更新開放、④ `ServiceHostCore` + `ServiceHostWorkspace` 最小モックでのマウント・通知・`dispose()` を検証。
   - `dart test packages/agent_kanban/test/kanban_system_service_lifecycle_test.dart` で重量サービス回帰を確認。
3. **永続互換・VFS 保護・プロンプト・CLI/Web 互換・`workspace_switch`（`[D-2304]`〜`[D-2306]`）**:
   - `dart test packages/agent_acp/test/cli_kanban_and_shared_board_test.dart`・`packages/agent_workbench/test/` を実行。
   - `shared_board` マウント／非マウント切替テストで、① `/workspace/shared_boards` VFS Read-Only 保護の有無、② グループチャットプロンプトの `shared_board_*` 案内の有無、③ `workspace_switch` 後の新ホーム書き込み先切替、④ 非マウント時 5 RPC `-32601` 拒否を確認。
