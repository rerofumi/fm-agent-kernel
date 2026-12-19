# 詳細設計仕様 2: `ServiceManifest`・`ServiceRegistry`・3 段階露出制御・ランタイム整合（`[REQ-02]`〜`[REQ-04]` / `[D-2207]`〜`[D-2213]`）

- **親設計書**: [40_specification.md](./40_specification.md)
- **対象要求**: `[REQ-02]`, `[REQ-03]`, `[REQ-04]`（`[REQ-03.5]` の `AcpEventMapper` 詳細は [42_spec_kanban_migration_acp_and_verification.md](./42_spec_kanban_migration_acp_and_verification.md) §2 `[D-2215]` 参照）
- **対象パッケージ**: `packages/agent_runtime`, `packages/agent_acp`, `packages/agent_domain`

---

## 1. 目的と設計方針

従来、サービスがコマンドを 1 つ公開するには ① ツールスキーマ定義、② `SyscallCatalogEntry`、③ 実行時 `SyscallDefinition`（手動 `_withKanbanScope` 名前分岐付き）、④ `ServiceSyscallDisplayDescriptor` の **4 箇所への重複登録** が必要であり、さらに `AcpBootstrapWiring` 等にマーカー有無ヒューリスティックや `ws-card-` ハードコード分岐が残存していた。

本仕様は、これらを単一の宣言的 **`ServiceManifest`** と複数サービス統括 **`ServiceRegistry`** に集約し（`[REQ-02]`）、LLM コンテキスト肥大化と KV キャッシュ破棄を防ぐ **3 段階 Exposure Tier**・**`ToolCallNormalizer`**・**`LeadingPassStreamGate` 述語化**（`[REQ-03]`）、および **`appliedServiceIds` 冪等ガード**・**競合 Fail-Closed 検出**・**状態失効時の安全な再構成**（`[REQ-04]`）を規定する。

---

## 2. `[D-2207]` 単一ソース `ServiceManifest` / `ServiceCommandSpec` 契約（`[REQ-02.1]`）

### 2.1 新規ファイル `packages/agent_runtime/lib/src/services/service_manifest.dart`

`packages/agent_runtime/lib/agent_runtime.dart` からエクスポートする。

```dart
/// Segment 0 / discovery exposure tier for a Ring 1 service command ([REQ-02.1], [REQ-03.1], [D-2207]).
enum ServiceExposureTier {
  /// Projected as `<serviceId>_<name>` into Segment 0 tool schemas AND
  /// inspectable/callable via `sys_service_list` / `sys_service_describe` / `sys_service_call`.
  direct,

  /// Omitted from Segment 0 individual tool schemas; listed via 1-line Segment 0 service index,
  /// inspectable via `sys_service_describe`, and callable via `sys_service_call`.
  discoverable,

  /// Internal/reserved: omitted from Segment 0, `sys_service_list`, and `sys_service_describe`,
  /// and rejected Fail-Closed by `sys_service_call` without leaking command names.
  hidden,
}

/// Side-effect classification of a service command ([REQ-02.1], [D-2207]).
enum ServiceCommandEffect {
  read,
  write,
  admin,
}

/// Per-session runtime binding context supplied when building a `ResolvedServiceCommand`
/// for a concrete `KernelBootstrap` session ([D-2207]).
final class ServiceCommandBindingContext {
  const ServiceCommandBindingContext({
    required this.bootstrap,
    this.sessionId,
    this.sessionKey,
  });

  final KernelBootstrap bootstrap;
  final String? sessionId;
  final SessionKey? sessionKey;
}

typedef SessionBoundSyscallHandler = Future<SyscallResult<Map<String, dynamic>>>
    Function(
  ServiceCommandBindingContext sessionContext,
  SyscallExecutionContext execContext,
);

typedef SessionBoundPreconditionChecker = Future<SyscallError?> Function(
  ServiceCommandBindingContext sessionContext,
  ProcessControlBlock pcb,
  Map<String, dynamic> innerArgs,
);

typedef SessionBoundPolicyEvaluator = Future<RingDecision> Function(
  ServiceCommandBindingContext sessionContext,
  ProcessControlBlock pcb,
  Map<String, dynamic> innerArgs,
);

/// Single declarative specification of one Ring 1 service command ([REQ-02.1], [D-2207]).
final class ServiceCommandSpec {
  const ServiceCommandSpec({
    required this.name,
    required this.description,
    required this.inputSchema,
    required this.effect,
    required this.requiredRight,
    required this.exposureTier,
    required this.exposurePolicy,
    required this.displayKind,
    required this.formatDisplayTitle,
    required this.handler,
    this.example,
    this.opensPassGateOnMutation = false,
    this.applyIoCap = true,
    this.cappedTextFields = const <String>[],
    this.legacyAliases = const <String>[],
    this.validateArgs,
    this.normalizeArgs,
    this.checkPreconditions,
    this.evaluatePolicy,
    this.approvalPreviewBuilder,
    this.approvalSignatureBuilder,
    this.resultSummaryBuilder,
    this.buildDisplayResultContent,
  });

  /// Command identifier within the service (`^[a-z][a-z0-9_]{1,47}$`, e.g. `'board_get'`).
  final String name;

  /// Human/LLM-readable summary (required non-empty for all non-`hidden` commands).
  final String description;

  /// Pure JSON-serializable JSON Schema (`type: "object"`).
  final Map<String, dynamic> inputSchema;

  /// Concrete invocation example `args` payload returned by `sys_service_describe(service, command)`.
  /// Required non-`null` and JSON-round-trippable for all non-`hidden` commands ([REQ-02.1], [REQ-08.2c]).
  final Map<String, dynamic>? example;

  final ServiceCommandEffect effect;
  final CapRight requiredRight;
  final ServiceExposureTier exposureTier;

  /// Session / ring / mode filtering policy (reuses `SyscallExposurePolicy`).
  final SyscallExposurePolicy exposurePolicy;

  /// Must be `false` whenever `effect == ServiceCommandEffect.read` (enforced Fail-Fast).
  final bool opensPassGateOnMutation;

  final bool applyIoCap;
  final List<String> cappedTextFields;

  /// Backward-compatibility flat aliases (e.g. `['sys_board_get']`).
  /// Accepted by `ToolCallNormalizer`, `LeadingPassStreamGate`, `sys_request_approval`,
  /// and `AcpEventMapper`, but NEVER emitted into Segment 0 tool schemas ([REQ-03.1d]).
  final List<String> legacyAliases;

  // Stage 1-4 & Stage 8 policy/validation hooks (operate on inner `args`)
  final SyscallArgValidator? validateArgs;
  final SyscallArgsNormalizer? normalizeArgs;
  final SessionBoundPreconditionChecker? checkPreconditions;
  final SessionBoundPolicyEvaluator? evaluatePolicy;
  final ApprovalPreviewBuilder? approvalPreviewBuilder;
  final String Function(Map<String, dynamic> innerArgs)? approvalSignatureBuilder;
  final SyscallResultSummaryBuilder? resultSummaryBuilder;

  // Stage 5 execution handler (receives session binding + inner `args`)
  final SessionBoundSyscallHandler handler;

  // ACP / CLI tool display metadata (receives inner `args`)
  final String displayKind; // 'read' | 'edit' | 'search' | 'fetch' | 'execute' | 'think' | 'other'
  final ServiceToolTitleFormatter formatDisplayTitle;
  final ServiceToolResultContentBuilder? buildDisplayResultContent;

  /// Canonical Segment 0 promoted tool name (`'<serviceId>_<name>'`) when `exposureTier == direct`,
  /// or `null` for `discoverable` / `hidden`.
  String? directToolNameFor(String serviceId) =>
      exposureTier == ServiceExposureTier.direct ? '${serviceId}_$name' : null;
}

/// Complete single-source declarative contract of a Ring 1 `SystemService` ([REQ-02.1], [D-2207]).
final class ServiceManifest {
  const ServiceManifest({
    required this.serviceId,
    required this.version,
    required this.description,
    required this.whenToUse,
    this.displayName,
    this.commands = const <ServiceCommandSpec>[],
    this.rpcMethods = const <String>{},
    this.rpcNotifications = const <String>{},
    this.ownedSessionKeyPrefixes = const <String>{},
    this.ownedWorkspacePrefixes = const <String>{},
    this.botHomeReadOnlySubpaths = const <String>[],
    this.botHomeWritableExceptions = const <String>[],
    this.usesServiceMaxStepsForOwnedWorkspaces = false,
  });

  /// Unique service identifier matching `^[a-z][a-z0-9_]{1,31}$` (e.g. `'kanban'`).
  final String serviceId;

  /// Non-empty semantic version string (e.g. `'1.0.0'`).
  final String version;

  /// Optional human-friendly title (defaults to [serviceId] when omitted).
  final String? displayName;

  /// Non-empty concise service description returned by `sys_service_list` and diagnostics.
  final String description;

  /// Non-empty 1-line usage trigger guidance returned by `sys_service_list` and Segment 0 index.
  final String whenToUse;

  final List<ServiceCommandSpec> commands;

  /// Exact `_fm_agent_os/*` request method names registered by this service.
  final Set<String> rpcMethods;
  final Set<String> rpcNotifications;

  /// Exclusive `SessionKey.contextId` prefixes owned by this service (e.g. `{'card:', 'task:'}`).
  final Set<String> ownedSessionKeyPrefixes;

  /// Exclusive named Jujutsu workspace prefixes owned by this service (e.g. `{'ws-card-'}`).
  final Set<String> ownedWorkspacePrefixes;

  /// Declarative Bot Home read-only VFS subpaths (e.g. `['board']`), synthesized in `serviceId` order.
  final List<String> botHomeReadOnlySubpaths;

  /// Declarative Bot Home writable VFS exception patterns (e.g. `['board/cards/*/artifacts']`).
  final List<String> botHomeWritableExceptions;

  /// When `true`, sessions running inside [ownedWorkspacePrefixes] use `kanbanMaxStepsPerTurn`
  /// (autonomous task step limit) instead of `chatMaxStepsPerTurn`.
  final bool usesServiceMaxStepsForOwnedWorkspaces;

  /// Serializes all declarative manifest metadata to a pure JSON map for diagnostics
  /// and contract round-trip testing ([REQ-08.2d], [D-2219]).
  Map<String, dynamic> toManifestSchemaJson();
}
```

### 2.2 `SystemService` インターフェースの更新（`system_service.dart`）

- `SystemService` に `ServiceManifest get manifest;` を必須プロパティとして定義し、`String get serviceId => manifest.serviceId;` を導出する。
- 旧来のフラット `ServiceSessionContribution.catalogEntries`・`buildRuntimeSyscalls`・`SystemService.syscallDisplayDescriptors` の二重管理を撤去し、発見・スキーマ生成・実行・承認・表示・監査の全メタデータを `manifest` の単一宣言から導出する（`[REQ-02.1]`, `[REQ-05.1]`）。

---

## 3. `[D-2208]` `ServiceRegistry`：0..N サービス管理・Fail-Fast 検査・ライフサイクル（`[REQ-02.2]`〜`[REQ-02.4]`）

### 3.1 新規ファイル `packages/agent_runtime/lib/src/services/service_registry.dart`

`ServiceRegistry` は 0..N 個の `SystemService` を受け付け、コンストラクタ時点で全サービスの `ServiceManifest` を一括検証する。違反時は `ServiceRegistrationError extends StateError`（または不正識別子に対する `ArgumentError`）を即座に送出して Fail-Fast 拒否する。

```dart
final class ServiceRegistrationError extends StateError {
  ServiceRegistrationError({
    required this.reason,
    required String message,
  }) : super('[$reason] $message');

  final String reason;
}
```

### 3.2 起動時 Fail-Fast 衝突・整合性検査項目一覧（`[REQ-02.2]`, `[REQ-08.2]`）

| # | 検査項目 | 拒否条件 | 例外型 / `reason` |
| :---: | :--- | :--- | :--- |
| 1 | `serviceId`・必須文字列形式 | `serviceId` が `^[a-z][a-z0-9_]{1,31}$` に不一致、`serviceId == 'sys'`、または `version` / `description` / `whenToUse` が空空白 | `ArgumentError` (`INVALID_SERVICE_MANIFEST`) |
| 2 | `effect == read` の副作用・権限矛盾禁止 | `effect == ServiceCommandEffect.read` なのに `opensPassGateOnMutation == true`（`[REQ-02.2a]`）、または `requiredRight` に変更系権限（`CapRight.writeCow` / `CapRight.vcsTx`）を指定（`[REQ-08.2b]`） | `ArgumentError` (`READ_COMMAND_MUTATION_CONFLICT`) |
| 3 | `serviceId` / `command.name` 重複 | 複数サービス間で `serviceId` が重複、または同一 `ServiceManifest` 内で `command.name`（`^[a-z][a-z0-9_]{1,47}$`）が不正／重複（`[REQ-02.2b]`） | `StateError` (`DUPLICATE_SERVICE_OR_COMMAND`) |
| 4 | 非 `hidden` コマンドのスキーマ・`example` 必須性 | `exposureTier != hidden` なのに `description` が空、`inputSchema['type'] != 'object'`、`example == null`、または `jsonDecode(jsonEncode(...))` が失敗／非等価（`[REQ-08.2c,d]`）、もしくは `exposureTier == hidden && legacyAliases.isNotEmpty` | `ArgumentError` (`INVALID_COMMAND_SCHEMA_OR_EXAMPLE`) |
| 5 | ツール名・`legacyAliases`・コア名衝突 | `direct` 昇格名（`<serviceId>_<name>`）、`legacyAliases`、およびコア 48 種 `SyscallCatalog.coreNames` の間で 1 件でも名前が重複（`[REQ-02.2c]`） | `StateError` (`TOOL_NAME_COLLISION`) |
| 6 | 拡張 JSON-RPC メソッド名衝突 | `manifest.rpcMethods` / `rpcNotifications` がコア常設 RPC 名または他サービスの宣言名と重複（および `registerRpcRoutes` で未宣言メソッドを登録試行）（`[REQ-02.2d]`） | `StateError` (`RPC_METHOD_COLLISION`) |
| 7 | 排他プレフィックス衝突 | `ownedSessionKeyPrefixes` がコア予約（`'chat:'`, `'consult:'`, `'default'`）や他サービスの `ownedSessionKeyPrefixes` と前方一致包含（`a.startsWith(b) \|\| b.startsWith(a)`）、または `ownedWorkspacePrefixes` が `'default'` や他サービスと前方一致包含（`[REQ-02.2d]`） | `StateError` (`OWNED_PREFIX_COLLISION`) |

- **別サービス間の同名コマンド許容（`[REQ-02.3]`）**:
  - `serviceId` が異なれば（例: `kanban` の `board_get` と第 2 サービス `notes` の `board_get`）、`(serviceId, command)` 組および `direct` 昇格名（`kanban_board_get` vs `notes_board_get`）・承認署名（`svc:kanban:board_get` vs `svc:notes:board_get`）がいずれも一意であるため衝突せず同時登録・共存できる。

### 3.3 決定論的合成順序とマウント逆順 `disposeAll()`（`[REQ-02.4]`, `[REQ-07.1c]`）

- **セッション合成順序（`serviceId` 昇順）**: `ServiceRegistry` はマウント登録順を内部保持しつつ、セッション寄与（`botHomeReadOnlySubpaths`, `botHomeWritableExceptions`, プロンプトヒント, Segment 0 サービス索引）を **マウント順に関わらず常に `serviceId` 昇順** で合成する。
- **マウント・アンマウント（逆順 `dispose` と例外隔離）**:
  - `mountAll(host)` は登録順に `service.onMount(host)` を実行する。
  - `disposeAll()` は **マウントの厳密な逆順** で各サービスの `onUnmount()` / `dispose()` を `try / catch` 付きで実行する。途中のあるサービスが例外を送出しても握り潰さず保持したまま **残余すべてのサービスの解放（およびホスト側の監査ログ `flush()`）を完遂** してから最後に集約エラーを報告する（`[REQ-07.1c]`）。

---

## 4. `[D-2209]` 3 段階 Exposure Tier 投影・1 行サービス索引・Segment 0 不変（`[REQ-03.1]`, `[REQ-03.2]`）

### 4.1 3 段階 Exposure Tier の露出マトリクス

すべての公開判定において、対象コマンドが呼び出し元セッション／PCB の公開条件（`spec.exposurePolicy`）と `'svc:$serviceId'` スコープ付き `requiredRight` の双方を満たすことを前提とする。

| `ServiceExposureTier` | Segment 0 個別 Tool Schema (`<serviceId>_<name>`) | Segment 0 1 行サービス索引への記載 | `sys_service_list` 計上 | `sys_service_describe` 公開 | `sys_service_call` 実行 |
| :--- | :---: | :---: | :---: | :---: | :---: |
| **`direct`** | **公開する**（`legacyAliases` は非公開） | 記載対象 | 計上する | **公開する** | **許可** |
| **`discoverable`** | **公開しない** | 記載対象 | 計上する | **公開する** | **許可** |
| **`hidden`** | **公開しない** | 記載しない | 計上しない | **公開しない** | **拒否（`ENOENT`・名前非漏洩）** |

### 4.2 ツールスキーマ辞書順ソートと新旧二重公開の禁止（`[REQ-02.4]`, `[REQ-03.1d]`）

- Segment 0 に渡す `LlmToolDefinition` / `SyscallToolSchema` 一覧（コア公開ツール＋各サービスの実行可能 `direct` 昇格ツール `<serviceId>_<name>`）は、**ツール名の辞書順（昇順）** で決定論的にソートする（`[REQ-02.4]`）。
- `SessionContextCompiler.buildLeadToolSchemas` は、`serviceRegistry == null` かつ拡張エントリ空の **Stage 1 高速経路を含む全コードパス** で `name` 辞書順（昇順）にソート済みのリストを返し、`buildLeadToolSchemas` 単体呼び出しと `compile` フル経路の双方でソート不変条件を保証する。
- `legacyAliases`（旧 `sys_board_*` 等）は互換受理専用であり、Segment 0 のツール一覧へ新名と旧名を重複公開することは一切ない（`[REQ-03.1d]`）。

### 4.3 Segment 0 の 1 行サービス索引と Segment 0 不変（Prefix KV Cache 保護、`[REQ-03.1b]`, `[REQ-03.2]`）

- **挿入条件**: 当該セッションで利用可能な非 `hidden`（`direct` または `discoverable`）コマンドが 1 件以上存在するサービスについてのみ、`PinnedSystemInstruction`（Segment 0）末尾に `serviceId` 昇順で短い 1 行サービス索引を記載する（`--no-kanban` や可視コマンド 0 件の `hidden` サービスでは **0 バイト**）。
  ```text
  [Available System Services]
  - kanban: Kanban board card lifecycle, review transitions, and stacked task workspaces. When to use: Managing or inspecting Kanban cards, stacked tasks, or card ordering (use `sys_service_describe(service: "kanban")` + `sys_service_call` for discoverable commands).
  ```
- **Segment 0 完全不変**: `sys_service_list` および `sys_service_describe` の応答は常に **Segment 2（ツール実行結果 → 次ステップで Segment 1 会話履歴へ編入）** としてのみ返却し、実行中ターンの Segment 0（`PinnedSystemInstruction` および `tools` 配列）は 1 バイトたりとも書き換えない（`[REQ-03.2]`）。

---

## 5. `[D-2210]` `ToolCallNormalizer` 単一変換・Quota 単一消費・`VirtualContextMemory` 整合（`[REQ-03.3]`）

### 5.1 新規ファイル `packages/agent_runtime/lib/src/services/tool_call_normalizer.dart`

```dart
final class ToolCallNormalizer {
  ToolCallNormalizer.fromRegistry(ServiceRegistry registry);

  /// Inspects `(toolName, rawArgs)` across all 3 forms (`direct` `<serviceId>_<name>`,
  /// `legacyAliases`, and `sys_service_call`) and returns the target metadata + inner `args`,
  /// or `null` if [toolName] is a core non-service syscall or targets an unknown/hidden command.
  ({
    String serviceId,
    String command,
    ServiceCommandSpec spec,
    Map<String, dynamic> innerArgs,
    String? invokedViaAlias,
  })? inspectServiceTarget(String toolName, Map<String, dynamic> rawArgs);

  /// Desugars `direct` (`kanban_board_get`) and `legacyAliases` (`sys_board_get`) once into
  /// `SyscallRequest(name: 'sys_service_call', args: {'service': serviceId, 'command': command, 'args': rawArgs}, invokedViaAlias: ...)`.
  /// Leaves explicit `sys_service_call` and all core syscalls untouched (`invokedViaAlias: null`).
  SyscallRequest normalize(String toolName, Map<String, dynamic> rawArgs);
}
```

### 5.2 `ProcessRunner`（`LeadAgent`）および Ring 3 `WorkerIpcRouter` での実行・履歴契約

```mermaid
sequenceDiagram
    participant LLM as LLM Driver
    participant Runner as ProcessRunner (LeadAgent)
    participant Mem as VirtualContextMemory (Segment 1)
    participant ACP as AcpEventMapper
    participant Norm as ToolCallNormalizer
    participant Gate as Ring 0 SyscallGate

    LLM->>Runner: CanonicalToolCall(callId: "c1", name: "kanban_board_get", args: {"cardId": "k1"})
    Runner->>Mem: recordAssistantStep(toolCalls: [callId: "c1", name: "kanban_board_get"])
    Runner->>ACP: AgentToolCallStartedEvent(callId: "c1", toolName: "kanban_board_get", args: {"cardId": "k1"})
    Runner->>Norm: normalize("kanban_board_get", {"cardId": "k1"})
    Norm-->>Runner: SyscallRequest("sys_service_call", {service: "kanban", command: "board_get", args: {"cardId": "k1"}})
    Runner->>Gate: invoke(ctx, SyscallRequest) [単一 Gate 通過・syscallCountInTurn +1・seq +1]
    Gate-->>Runner: SyscallResult<Map<String, dynamic>>
    Runner->>Mem: recordToolResult(callId: "c1", toolName: "kanban_board_get", args: {"cardId": "k1"}, result)
    Runner->>ACP: AgentToolCallCompletedEvent(callId: "c1", toolName: "kanban_board_get", result)
```

1. **単一変換・二重消費防止**: `SyscallGate.invoke` の直前で 1 回だけ `normalize` を実行するため、`SyscallGate` は **1 回のみ** 通過し、`pcb.quotaUsage.syscallCountInTurn` および監査シーケンス `seq` が二重消費されることはない。
2. **Segment 1 履歴ペアリング保持**: `VirtualContextMemory` の `CanonicalToolResultTurn` には LLM が呼んだ元の `toolName`（`'kanban_board_get'` または `'sys_board_get'` または `'sys_service_call'`）と `canonicalCallId` をそのまま記録し、全 LLM プロバイダへの次ステップ投影で `tool_call_id` / `name` 不整合を起こさない。
3. **Ring 3 ワーカー経路**: `WorkerIpcRouter` の親側 `SyscallGate.invoke` 直前でも同一の `toolCallNormalizer.normalize` を適用し、Ring 3 からの不正呼び出しも `'sys_service_call'` 経由で一貫拒否・監査記録する。

---

## 6. `[D-2211]` `LeadingPassStreamGate` の `(toolName, args)` 述語化（`[REQ-03.4]`）

`packages/agent_runtime/lib/src/runner/leading_pass_stream_gate.dart` を単一ツール名集合から `(String toolName, Map<String, dynamic> toolArgs)` 述語へ拡張する。

```dart
typedef PassGateOpeningPredicate = bool Function(
  String toolName,
  Map<String, dynamic> toolArgs,
);

class LeadingPassStreamGate {
  LeadingPassStreamGate({
    Set<String>? passGateOpeningTools,
    PassGateOpeningPredicate? opensPassGatePredicate,
  });
```

- **ストリーム受信時（`LlmToolCallEvent`）と確定ステップ記録時（`CanonicalToolCall`）の共通評価**:
  1. コア更新系ツール集合（`SyscallCatalog.passGateOpeningToolNames()`）に `toolName` が含まれる場合 → `true`。
  2. `toolCallNormalizer.inspectServiceTarget(toolName, toolArgs)` が登録済み非 `hidden` コマンドに解決された場合（`direct`・`legacyAliases`・`sys_service_call` の全 3 形式に対応） → **`target.spec.opensPassGateOnMutation`** を返す。
     - `effect == read`（`opensPassGateOnMutation: false`、例: `board_list`, `board_get`）では先頭 `[PASS]` 抑制を維持する。
     - `opensPassGateOnMutation: true`（例: `dispatch_card`, `board_transition`, `board_update`, `board_reorder`）でのみ即座にゲートを開放・フラッシュする。
  3. **宛先不正・未登録・`hidden` の `sys_service_call` 保護**: `inspectServiceTarget` が `null` を返す宛先不正／未登録の `sys_service_call` は **`false`（誤って更新扱いしてゲート開放しない）** とする（`[REQ-03.4]`）。

---

## 7. `[D-2212]` `appliedServiceIds` 冪等ガードと暗黙シャドーイング排除（`[REQ-04.1]`, `[REQ-04.2]`）

### 7.1 `KernelBootstrapConfig.appliedServiceIds` 冪等ガード・子セッション隔離・遅延束縛（`[REQ-04.1]`）

1. **`KernelBootstrapConfig` フィールドと `deriveChildSession` の Stage 1 隔離維持（`[D-2007]` 整合）**:
   - `KernelBootstrapConfig`（`bootstrap_config.dart`）に `final Set<String> appliedServiceIds;`（既定 `const <String>{}`）と `final ServiceRegistry? serviceRegistry;` を追加し、`copyWith` で保持する。
   - `deriveChildSession` では既存の `inheritsServiceContributions` フラグ（`autonomousTaskExecution` / `rehydratedActor` は `true`、**Stage 1 隔離子セッションである `personaConsult` / `retrospective` は `false`**）に厳密に従い、以下を設定して隔離子セッションへの `serviceRegistry` 漏洩を遮断する：
     - `serviceRegistry: inheritsServiceContributions ? serviceRegistry : null`
     - `appliedServiceIds: inheritsServiceContributions ? appliedServiceIds : const <String>{}`
   - なお、トップレベルで `isConsultSession: true` の `KernelBootstrapConfig` に対して `ServiceRegistry.applyContributionsToConfig` が複数回呼ばれた場合の `appliedServiceIds` 冪等ガードはそのまま有効とする。
2. **マーカー有無ヒューリスティックの撤去とサービス単位冪等適用**:
   - `AcpBootstrapWiring.customizeBootstrapConfig` およびスタンドアロン補助ヘルパ（`KanbanSystemService.applyContributionToConfig`, `BoardCardSessionBinder.attachCardRuntimeToConfig`）から従来のマーカー有無ヒューリスティック（`hasContributionMarkers && hasAllCatalogEntries && hasAllCapabilityScopes` や `sys_dispatch_card` 名前検索）を **完全撤去** する。
   - 代わりに `ServiceRegistry.applyContributionsToConfig` が `appliedServiceIds.contains(service.serviceId)` を確認してサービス単位で厳密に 1 回だけ適用する。これにより **コマンド 0 件の `hidden` サービス** や **Capability 非付与セッション（`isConsultSession` 等）** でも `customizeBootstrapConfig` 複数回呼び出し時にランタイムビルダやフックが二重登録されない。
3. **`KanbanSystemService.applyContributionToConfig` の 2 モード契約（スタンドアロン vs サーバーマウント共存）**:
   - **`base.serviceRegistry == null`（スタンドアロン単体／結合テスト等）**: 引数で渡された `boardCoordinatorProvider` / `stackedTaskManagerProvider` を束縛したスタンドアロン `KanbanSystemService` インスタンスから `ServiceRegistry(<SystemService>[standaloneService])` を構築して `base` に設定・適用する。
   - **`base.serviceRegistry != null`（`AcpServer` マウント稼働中の `BoardCardSessionBinder` 等）**: **既存の `base.serviceRegistry`（同時マウントされた他サービスを含む）を決して単一サービスレジストリで上書きせず**、`base.serviceRegistry!.applyContributionsToConfig(base, ...)` による `appliedServiceIds` 冪等適用を維持したうえで、カードセッション固有の `customWorkingCopySyncForPcb` 等の束縛のみを補完する。
4. **`KernelBootstrap.create` における遅延束縛とインスタンス保持**:
   - `KernelBootstrap.create` では `final gate = SyscallGate(...)` が `bootstrap = KernelBootstrap._(...)` より先に生成されるため、`SyscallGate.serviceCommandResolver` に渡すセッションアダプタは `late final KernelBootstrap bootstrap` をクロージャ捕獲して `ServiceCommandBindingContext(bootstrap: bootstrap, sessionId: effectiveSessionId, ...)` を遅延解決し、併せて `SyscallGate(approvalTargetNormalizer: toolCallNormalizer?.normalize, ...)` を配線する。
   - 生成後の `KernelBootstrap` インスタンスフィールドとして `_serviceRegistry` および `toolCallNormalizer` を保持し、`reloadContext()`・`IsolateWorkerHost.toolSchemaProvider`・`LeadAgent` / `WorkerIpcRouter`・`ContextInspectionService.inspectBootstrap` で同一インスタンスを共用する。

### 7.2 暗黙シャドーイングの排除（`[REQ-04.2]`）

1. **`resolveSessionPolicy` の全サービス評価と競合 Fail-Closed**:
   - `AcpServer` / `ServiceRegistry.resolveSessionPolicy(sessionKey, roots)` は全マウントサービスを評価し、同一 `(sessionKey, roots)` に対して **2 つ以上のサービスが非 `null` の `SessionLifecyclePolicy` を返した場合は暗黙の先勝ちにせず `StateError('SESSION_POLICY_CONFLICT: ...')` で Fail-Closed** とする。
2. **`AcpBootstrapWiring` の `ws-card-` ハードコード撤去**:
   - `acp_bootstrap_wiring.dart` 内の `wsName.startsWith('ws-card-')` 分岐を撤去し、`ServiceRegistry` の `manifest.ownedWorkspacePrefixes` / `usesServiceMaxStepsForOwnedWorkspaces` および `SessionLifecyclePolicy`（`SessionExecutionCategory.autonomousTask`）経由で自律タスクステップ上限（`kanbanMaxStepsPerTurn`）と `customWorkingCopySyncForPcb` を決定論的に解決する。

---

## 8. `[D-2213]` 状態失効・再構成時の安全性（復元・切替・リロード、`[REQ-04.3]`）

セッションスナップショット復元（`session/resume` / アイドル退避からのリロード）、`/reload`（`reloadContext`）、および `workspace_switch` のいずれにおいても、**保存済み会話履歴内の古いツール呼び出し履歴を実行許可の根拠としてはならない**。

| イベント | 失効対象 | 安全な再構成規則（`[REQ-04.3]`） |
| :--- | :--- | :--- |
| **スナップショット復元**（`session/resume` / アイドルリロード） | 旧セッション実行時のマウント状態・CSpace・公開ツールリスト | ① `VirtualContextMemory` 内の過去ターン（旧 `sys_board_get` 等）はプロバイダ履歴整合のため `toolName` をそのまま復元する。<br/>② 一方、Segment 0 ツール一覧・CSpace・`ServiceCommandResolver`・`ToolCallNormalizer` は **現在のマウント構成と現在のセッション権限からゼロベースで再構築** する。<br/>③ したがって、サービスがアンマウント（`--no-kanban`）された後や権限剥奪後に復元セッションが履歴由来の旧名 `sys_board_*`・新名 `kanban_*`・`sys_service_call` を呼んでも、**現在の条件で確実にハンドラ未到達のまま Fail-Closed 拒否** される。現行マウント継続中であれば `legacyAliases` により透過的に継続実行できる。 |
| **`/reload`**（`reloadContext`） | Segment 0 コンパイル済み指示・スキル・ツール配列 | 現在のマウント構成と CSpace から `serviceId` 昇順・ツール名辞書順で Segment 0 を再合成し、`appliedServiceIds` によりフックやビルダの二重適用を防ぐ。 |
| **`workspace_switch`** | 前ワークスペーススコープのコンテキストキャッシュ | 切替先 `.jj` 妥当性検証通過後にのみ新スコープで `ServiceCommandResolver` とセッション寄与を再構築する（不正パス時は切替自体を拒否し旧状態を無傷保持、稼働中 `card:*` 自律タスクは非破壊継続）。 |

---

## 9. 検証アンカー（`packages/agent_runtime/test/`・`packages/agent_acp/test/`）

1. `packages/agent_runtime/test/service_registry_validation_test.dart`（新規・`E1`）:
   - 0 件・1 件・複数件・別サービス同名コマンドの正常登録、§3.2 全 7 項目の Fail-Fast 例外、マウント順入替時の Segment 0 バイト単位完全一致、逆順 `disposeAll()`（途中例外時の残余解放完遂）。
2. `packages/agent_runtime/test/tool_call_normalizer_and_memory_pairing_test.dart`（新規・`E1`）:
   - 3 経路（`direct` / `legacyAliases` / `sys_service_call`）同一実行、Quota 単一消費（`syscallCountInTurn == 1`）、`describe` 前後の Segment 0 完全不変、`LeadingPassStreamGate` の Read-Only `[PASS]` 維持／更新開放／不正宛先非開放。
3. `packages/agent_acp/test/` 冪等性・競合・失効テスト（`E1`）:
   - `AcpBootstrapWiring` 2 回適用時の冪等性（通常サービス＋0 コマンド `hidden` サービス＋`isConsultSession`）、`resolveSessionPolicy` 競合 Fail-Closed、サービス解除／減権後のセッション復元・`/reload` における旧名／`kanban_*`／`sys_service_call` 失効拒否。
