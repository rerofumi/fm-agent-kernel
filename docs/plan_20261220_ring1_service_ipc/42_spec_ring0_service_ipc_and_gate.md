# 詳細設計仕様 1: Ring 0 汎用サービス IPC カーネルゲート（`[REQ-01]` / `[D-2201]`〜`[D-2206]`）

- **親設計書**: [40_specification.md](./40_specification.md)
- **対象要求**: `[REQ-01]`（関連維持条件: `[REQ-07]`, `[REQ-08]`）
- **対象パッケージ**: `packages/agent_kernel`, `packages/agent_runtime`, `packages/agent_acp`

---

## 1. 目的と境界原則

本仕様は、Ring 1 `SystemService` ごとにフラットな `SyscallDefinition` を増殖させていた従来の暫定経路を撤廃し、Ring 0（`packages/agent_kernel`）のシステムコール語彙を **コア 48 種（既存 45 種＋汎用サービス IPC 3 種）に永久固定** するための詳細契約を定める。

1. **Ring 0 知識ゼロ境界**: `packages/agent_kernel` は特定サービス名（`'kanban'` 等）・LLM・ACP・ドメイン型・`dart:io`（`vfs_namespace.dart` 単一境界を除く）を一切知らない純粋 TCB を維持する。
2. **単一セキュリティゲート**: サービスコマンド実行および探索（`sys_service_list`, `sys_service_describe`, `sys_service_call`）は必ず `SyscallGate`（`SyscallPolicyPipeline` Stage 0.5〜8）を **1 回だけ** 通過し、Capability・Hook・Approval・Quota・Stage 7 `IoPayloadCapper`・Stage 8 `SecretRedactor`・`AuditLogger` の保護をコア syscall と完全に同等に受ける。

---

## 2. `[D-2201]` Ring 0 サービス IPC 純粋契約と偽造不能 `invokedViaAlias`

### 2.1 新規ファイル `packages/agent_kernel/lib/src/service_ipc_contracts.dart`

`packages/agent_kernel/lib/agent_kernel.dart` から再エクスポートする純粋 Dart 契約として以下の型を新設する（外部 I/O・上位パッケージ依存ゼロ）。

```dart
/// Fixed core syscall names for Ring 1 service IPC ([D-2201], [D-2202]).
const String kSysServiceListName = 'sys_service_list';
const String kSysServiceDescribeName = 'sys_service_describe';
const String kSysServiceCallName = 'sys_service_call';

/// Per-service summary entry returned by `sys_service_list` ([REQ-01.2], [D-2201]).
final class ServiceSummaryRecord {
  const ServiceSummaryRecord({
    required this.id,
    required this.version,
    required this.description,
    required this.whenToUse,
    required this.visibleCommandCount,
  });

  /// Canonical service identifier matching `^[a-z][a-z0-9_]{1,31}$`.
  final String id;
  final String version;
  final String description;
  final String whenToUse;
  final int visibleCommandCount;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'version': version,
        'description': description,
        'whenToUse': whenToUse,
        'visibleCommandCount': visibleCommandCount,
      };
}

/// Overview entry for one visible command in `sys_service_describe(service)` ([REQ-01.2]).
final class ServiceCommandOverviewRecord {
  const ServiceCommandOverviewRecord({
    required this.name,
    required this.description,
    required this.effect,
    required this.exposureTier,
  });

  final String name;
  final String description;

  /// `'read'`, `'write'`, or `'admin'`.
  final String effect;

  /// `'direct'` or `'discoverable'` (`'hidden'` commands are never emitted).
  final String exposureTier;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'description': description,
        'effect': effect,
        'exposureTier': exposureTier,
      };
}

/// Full schema & example record for `sys_service_describe(service, command)` ([REQ-01.2], [REQ-05.2b]).
final class ServiceCommandDetailRecord {
  const ServiceCommandDetailRecord({
    required this.name,
    required this.description,
    required this.effect,
    required this.exposureTier,
    required this.inputSchema,
    required this.example,
  });

  final String name;
  final String description;
  final String effect;
  final String exposureTier;
  final Map<String, dynamic> inputSchema;
  final Map<String, dynamic> example;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'description': description,
        'effect': effect,
        'exposureTier': exposureTier,
        'inputSchema': inputSchema,
        'example': example,
      };
}

/// Response payload returned by [ServiceCommandResolver.describeVisibleService] ([REQ-01.2]).
///
/// - When `command` was omitted: [commands] is populated (sorted by `name`) and [commandDetail] is `null`.
/// - When `command` was specified: [commandDetail] is populated and [commands] is `null`.
final class ServiceDescriptionRecord {
  const ServiceDescriptionRecord.serviceOverview({
    required this.id,
    required this.version,
    required this.description,
    required this.whenToUse,
    required List<ServiceCommandOverviewRecord> this.commands,
  }) : commandDetail = null;

  const ServiceDescriptionRecord.singleCommand({
    required this.id,
    required this.version,
    required ServiceCommandDetailRecord this.commandDetail,
  })  : description = null,
        whenToUse = null,
        commands = null;

  final String id;
  final String version;
  final String? description;
  final String? whenToUse;
  final List<ServiceCommandOverviewRecord>? commands;
  final ServiceCommandDetailRecord? commandDetail;

  Map<String, dynamic> toJson() {
    if (commandDetail != null) {
      return <String, dynamic>{
        'service': id,
        'version': version,
        'command': commandDetail!.toJson(),
      };
    }
    return <String, dynamic>{
      'id': id,
      'version': version,
      'description': description,
      'whenToUse': whenToUse,
      'commands': commands!.map((c) => c.toJson()).toList(growable: false),
    };
  }
}

/// Kernel-resolved execution descriptor for a single `(serviceId, command)` target ([D-2201]).
///
/// Intentionally omits `requiredScope`: Ring 0 mechanically enforces `'svc:$serviceId'`
/// in Stage 2 so service authors cannot forget or override scope isolation ([D-2203]).
final class ResolvedServiceCommand {
  const ResolvedServiceCommand({
    required this.serviceId,
    required this.command,
    required this.requiredRight,
    required this.kind,
    required this.handler,
    this.applyIoCap = true,
    this.cappedTextFields = const <String>[],
    this.validateArgs,
    this.normalizeArgs,
    this.checkPreconditions,
    this.evaluatePolicy,
    this.approvalPreviewBuilder,
    this.approvalSignatureBuilder,
    this.resultSummaryBuilder,
  });

  final String serviceId;
  final String command;
  final CapRight requiredRight;
  final String kind;
  final bool applyIoCap;
  final List<String> cappedTextFields;
  final SyscallArgValidator? validateArgs;
  final SyscallArgsNormalizer? normalizeArgs;
  final SyscallPreconditionChecker? checkPreconditions;
  final SyscallPolicyEvaluator? evaluatePolicy;
  final ApprovalPreviewBuilder? approvalPreviewBuilder;
  final String Function(Map<String, dynamic> innerArgs)? approvalSignatureBuilder;
  final SyscallResultSummaryBuilder? resultSummaryBuilder;

  /// Invoked at Stage 5 with [SyscallExecutionContext.args] set to the normalized
  /// inner `args` map (never the outer `{service, command, args}` envelope).
  final SyscallHandler handler;
}

/// Pure Ring 0 lookup port implemented in `agent_runtime` by `ServiceRegistry` ([D-2201], [D-2208]).
abstract interface class ServiceCommandResolver {
  /// Lists mounted services that expose >= 1 executable non-`hidden` command to [callerPcb]
  /// (checking CSpace `'svc:$id'`, Ring, session kind, and execution phase), sorted ascending by `id`.
  List<ServiceSummaryRecord> listVisibleServices(ProcessControlBlock callerPcb);

  /// Describes visible (`direct` + `discoverable`) executable commands of [serviceId] for [callerPcb],
  /// or a single visible executable [command] (`inputSchema`, `example`, `effect`, `exposureTier`)
  /// when [command] is non-null, without invoking any business handler.
  ///
  /// Returns `null` if [serviceId] is unmounted, has 0 visible executable commands, or if [command]
  /// is unknown, `hidden`, or not executable by [callerPcb].
  ServiceDescriptionRecord? describeVisibleService({
    required String serviceId,
    String? command,
    required ProcessControlBlock callerPcb,
  });

  /// Resolves a target command for `sys_service_call`.
  ///
  /// Returns `null` when [serviceId] is unmounted, [command] is unknown, [command] has
  /// `exposureTier == hidden`, or [command]'s session/ring/phase exposure policy rejects [callerPcb].
  /// Stage 2 CSpace capability verification (`'svc:$serviceId'` + `requiredRight`) is always
  /// enforced by Ring 0 `SyscallPolicyPipeline` ([D-2203]).
  ResolvedServiceCommand? resolveCommand({
    required String serviceId,
    required String command,
    required ProcessControlBlock callerPcb,
  });
}
```

### 2.2 `SyscallRequest.invokedViaAlias` の偽造不能キャリア（`syscall_contracts.dart`）

LLM が送信する生の JSON 引数マップ内には一切メタキーを持たせず、ホスト側 Dart オブジェクト `SyscallRequest` の不変フィールドとしてのみ旧名エイリアス情報を運搬する。

```dart
class SyscallRequest {
  SyscallRequest({
    required this.name,
    Map<String, dynamic> args = const <String, dynamic>{},
    this.invokedViaAlias,
  }) : args = Map<String, dynamic>.unmodifiable(args);

  final String name;
  final Map<String, dynamic> args;

  /// Trusted legacy alias name populated exclusively by host-side `ToolCallNormalizer`
  /// when an LLM invokes a `legacyAliases` tool name (e.g. `'sys_board_get'`).
  /// Direct `kanban_*` calls and explicit `sys_service_call` invocations leave this `null`.
  final String? invokedViaAlias;
}
```

- **偽造防止保証**: LLM が直接 `sys_service_call(service: "kanban", command: "board_get", args: {"invokedViaAlias": ...})` を呼んでも、外側封筒検証または内側 `validateArgs` で未知キーは無視／拒否され、`SyscallRequest.invokedViaAlias` は常に `null` となる。

---

## 3. `[D-2202]` コア固定 3 種サービス IPC Syscall と不変 48 種カタログ

### 3.1 コア 3 種 Syscall の仕様（`packages/agent_runtime`）

`packages/agent_runtime/lib/src/syscalls/service_ipc_syscall_descriptors.dart` を新設し、`SyscallCatalog.coreEntries`（45 → **48 種固定**）および `KernelBootstrap` 標準定義へ常時登録する。3 種とも `SyscallGate` を通過するため、Stage 7 `IoPayloadCapper`・Stage 8 `SecretRedactor`・`AuditLogger` が常時適用される。

| Syscall 名 | `requiredRight` | `applyIoCap` | `SyscallExposurePolicy` | 入力スキーマ | 成功応答 / 失敗応答 |
| :--- | :--- | :---: | :--- | :--- | :--- |
| `sys_service_list` | `CapRight.llmInfer` | `true` | `minStage: 1`, `allowedInRing3: true`, `allowedInWebResearcher: false`, `allowedInConsultSession: true`, `allowedInGroupChat: true`, `allowedInBootstrapPhase: false`, `opensPassGateOnMutation: false` | `{type: "object", properties: {}, additionalProperties: false}` | `{"services": [{"id": "...", "version": "...", "description": "...", "whenToUse": "...", "visibleCommandCount": N}, ...]}`（`id` 昇順、0 件時は `{"services": []}` で正常成功） |
| `sys_service_describe` | `CapRight.llmInfer` | `true` | 同上 | `{type: "object", properties: {"service": {"type": "string"}, "command": {"type": "string"}}, required: ["service"], additionalProperties: false}` | ① `command` 省略時: 可視コマンド一覧 `{id, version, description, whenToUse, commands: [{name, description, effect, exposureTier}]}`。<br/>② `command` 指定時: 単一可視コマンド詳細 `{service, version, command: {name, description, effect, exposureTier, inputSchema, example}}`（業務ハンドラ未起動）。<br/>③ 未マウント・不可視・未知・`hidden` 指定時: 非公開候補名を一切漏らさず **`ENOENT: SERVICE_NOT_AVAILABLE`** または **`ENOENT: SERVICE_COMMAND_NOT_AVAILABLE`** で Fail-Closed 拒否（形式不正時は `EINVAL`）。 |
| `sys_service_call` | 外側定義は `CapRight.llmInfer`（Stage 2 で `'svc:$service'` + `cmd.requiredRight` を強制検証） | コマンド別 `resolved.applyIoCap` | 同上（`opensPassGateOnMutation` は `LeadingPassStreamGate` の `(toolName, args)` 述語 `[D-2211]` でコマンド別に動的判定） | `{type: "object", properties: {"service": {"type": "string"}, "command": {"type": "string"}, "args": {"type": "object"}}, required: ["service", "command"], additionalProperties: false}` | 解決済み `ResolvedServiceCommand.handler` の戻り値。未マウント／未知／`hidden`／フェーズ不許可時は **`ENOENT: SERVICE_COMMAND_NOT_AVAILABLE`**、権限不足時は **`EPERM: CAPABILITY_DENIED`** |

> [!NOTE]
> - **内省フェーズ隔離**: `SyscallCatalog.buildSchemasForPhase` の先頭分岐が既に `SessionRunPhase.retrospective` / `memoryConsolidate` を専用成長ツールのみへ隔離しているため、`SyscallExposurePolicy` には実在しない `allowedInRetrospective` 引数は指定しない。
> - **Stage 1〜4 共通公開と権限マップ件数**: コア 3 種は `minStage: 1` の全 Stage 共通コアツールとして公開される。これに伴い `SyscallAccessGuard.defaultSyscallRequiredRights`（非 MCP コア権限表）は `43 → 46` 件（`CapRight.llmInfer` 3 件追加）、Stage 1 既定公開ツール数は `14 → 17` 件となる。

### 3.2 カタログ件数の不変条件（`[REQ-01.1]`）

- `SyscallCatalog.coreEntries.length == 48`（マウント済み Ring 1 サービスが 0 件・1 件・複数件のいずれでも完全不変の 48 種であり、サービス固有の `SyscallDefinition` は `SyscallGate` に個別登録されない）。
- `kAcpSyscallCatalog.length == 47`（内部 LLM 推論用 `sys_llm_chat` を除く全 47 種の標準 ACP ツール表示記述子を網羅）。

---

## 4. `[D-2203]` Stage 1 宛先解決と Stage 2 `'svc:$serviceId'` 自動強制（不変条件①）

`SyscallGate` および `SyscallPolicyPipeline` コンストラクタに `ServiceCommandResolver? serviceCommandResolver` を注入する。`syscallName == kSysServiceCallName` の場合、`SyscallPolicyPipeline.evaluateStages1To4` は以下の順序で評価する。

### 4.1 Stage 1: 外側封筒検証・宛先ロック・内側引数検証

1. **外側キー厳格検証**:
   - `rawArgs.keys` に `'service'`, `'command'`, `'args'` 以外のキーが含まれる場合 → `SyscallError(code: SyscallErrorCode.einval, reason: 'INVALID_SERVICE_CALL_ENVELOPE', message: 'sys_service_call accepts only "service", "command", and optional "args".', recoverable: true)`（`AuditDecision.invalidArgs`）。
   - `rawArgs['service']` が非空文字列でない、または `^[a-z][a-z0-9_]{1,31}$` に不一致 → `EINVAL: INVALID_SERVICE_ID`。
   - `rawArgs['command']` が非空文字列でない、または `^[a-z][a-z0-9_]{1,47}$` に不一致 → `EINVAL: INVALID_SERVICE_COMMAND`。
   - `rawArgs['args']` が `null` 以外かつ `Map` でない → `EINVAL: INVALID_SERVICE_CALL_ARGS`。
2. **宛先ロック**:
   - `final lockedService = (rawArgs['service'] as String).trim();`
   - `final lockedCommand = (rawArgs['command'] as String).trim();`
   - `var currentInnerArgs = rawArgs['args'] == null ? <String, dynamic>{} : Map<String, dynamic>.from(rawArgs['args'] as Map);`
   - この時点で `lockedService` と `lockedCommand` を `SyscallPolicyEvaluation` に保持し、以降のどの Stage で失敗しても Stage 8 監査レコードに `serviceId` / `serviceCommand` を記録可能にする。
3. **コマンド解決**:
   - `final resolved = _serviceCommandResolver?.resolveCommand(serviceId: lockedService, command: lockedCommand, callerPcb: pcb);`
   - `resolved == null` の場合（`serviceCommandResolver == null`・サービス未マウント・未知コマンド・`exposureTier == hidden`・対象 PCB のリング／セッション種別／フェーズ不許可）:
     - `SyscallError(code: SyscallErrorCode.enoent, reason: 'SERVICE_COMMAND_NOT_AVAILABLE', message: 'Service command "$lockedService.$lockedCommand" is not available in this session.', recoverable: false)`（`AuditDecision.deniedByPolicy`）を返してハンドラ到達前に遮断する。**エラー文言に有効コマンド一覧や `hidden` コマンド名を含めてはならない**。
4. **内側 `args` のスキーマ／バリデータ検証と正規化**:
   - `resolved.validateArgs?.call(currentInnerArgs)` が非 `null` なら `AuditDecision.invalidArgs` で失敗返却。
   - `currentInnerArgs = resolved.normalizeArgs != null ? Map<String, dynamic>.from(resolved.normalizeArgs!(currentInnerArgs)) : currentInnerArgs;`
   - 正規化済み外側引数 `currentOuterArgs = <String, dynamic>{'service': lockedService, 'command': lockedCommand, 'args': Map<String, dynamic>.unmodifiable(currentInnerArgs)}` を構築する。

### 4.2 Stage 2: `'svc:$lockedService'` スコープ自動強制と事前条件・Quota 記録（`[REQ-01.3]`）

1. **スコープ付き Capability の自動強制**:
   - Ring 0 が機械的に `final requiredScope = 'svc:$lockedService';` を強制導出し、現行 `syscall_policy_pipeline.dart` L182 と同一契約で以下を検証する：
     ```dart
     final hasCapability = pcb.cspace.hasScopedRightForContext(
       context.capHandle,
       resolved.requiredRight,
       requiredScope: requiredScope,
     );
     ```
   - アンビエント `/workspace` 権限や他サービス `'svc:other'` 権限では通過できず、不保持時は現行 Stage 2 と同一の **`EPERM: CAPABILITY_DENIED`**・**`AuditDecision.deniedByPolicy`** でハンドラ到達前に遮断する：
     ```dart
     SyscallError(
       code: SyscallErrorCode.eperm,
       reason: 'CAPABILITY_DENIED',
       message:
           'Capability "${context.capHandle.id}" lacks right "${resolved.requiredRight.name}" '
           'in scope "$requiredScope" for sys_service_call ($lockedService.$lockedCommand).',
       recoverable: false,
       details: <String, dynamic>{
         'syscall': kSysServiceCallName,
         'service': lockedService,
         'command': lockedCommand,
         'requiredRight': resolved.requiredRight.name,
         'requiredScope': requiredScope,
       },
     )
     ```
2. **コマンド固有 `checkPreconditions` & Quota 記録**:
   - `await resolved.checkPreconditions?.call(pcb, Map<String, dynamic>.unmodifiable(currentInnerArgs))` を評価し、エラー時は遮断する。
   - `checkQuotaAndRecord == true` の場合、`pcb.quotaUsage.recordSyscall()` を **1 回のみ** 呼び出す。

---

## 5. `[D-2204]` Stage 3 `SyscallHookContext` 契約と Hook Target Lock（不変条件②）

### 5.1 `SyscallHookContext` への構造化アクセサ追加（`syscall_hook.dart`）

`SyscallHookContext.syscallName` は `'sys_service_call'`、`SyscallHookContext.args` は不変の外側封筒 `{'service': lockedService, 'command': lockedCommand, 'args': currentInnerArgs}` とする。さらに Hook 実装での型安全な参照のため、以下の読み取り専用フィールド／ゲッターを追加する。

```dart
/// Non-null only when [syscallName] is `'sys_service_call'` and target was parsed.
final String? serviceId;
final String? serviceCommand;

/// Normalized inner `args` map when [syscallName] is `'sys_service_call'`, else `null`.
Map<String, dynamic>? get serviceInnerArgs {
  if (syscallName != kSysServiceCallName) return null;
  final inner = args['args'];
  return inner is Map<String, dynamic> ? inner : null;
}
```

### 5.2 `HookModifyArgs` 時の Hook Target Lock と内側 `args` 再検証（`[REQ-01.4]`）

Stage 3 でいずれかの `SyscallHook.beforeSyscall` が `HookModifyArgs(newArgs)` を返した場合、Ring 0 は以下を強制する。

1. **Hook Target Lock 検証**:
   - `newArgs` のキー集合が `{'service', 'command'}` または `{'service', 'command', 'args'}` 以外である場合、または `newArgs['service'] != lockedService`、または `newArgs['command'] != lockedCommand`、または `(newArgs['args'] != null && newArgs['args'] is! Map)` の場合:
   - **即時拒否**:
     ```dart
     SyscallError(
       code: SyscallErrorCode.eperm,
       reason: 'HOOK_TARGET_MUTATION_FORBIDDEN',
       message:
           'SyscallHook "${hook.name}" attempted to mutate locked service target '
           '("$lockedService.$lockedCommand").',
       recoverable: false,
     )
     ```
   - `errorDecision: AuditDecision.hookBlocked` を監査記録し、後続 Hook・Stage 4・Stage 5 へは一切進まない。
2. **ロック済みコマンドに対する内側 `args` 再検証**:
   - `final rewrittenInner = newArgs['args'] == null ? <String, dynamic>{} : Map<String, dynamic>.from(newArgs['args'] as Map);`
   - ロック済みの同一 `resolved`（再解決しない）に対して、**Stage 1（`resolved.validateArgs` → `resolved.normalizeArgs`）および Stage 2（`'svc:$lockedService'` Capability 確認＋`resolved.checkPreconditions`）を再実行**する（`pcb.quotaUsage.recordSyscall()` の二重加算は行わない）。
   - 再検証を通過した新しい `currentInnerArgs` で `SyscallHookContext` を更新し、次の Hook へ進む。

---

## 6. `[D-2205]` Stage 4 承認署名名前空間の強制分離と `sys_request_approval` 統合（不変条件③・④）

### 6.1 `allow_always` 承認署名の `'svc:$serviceId:$command'` 強制プレフィックス（不変条件③、`[REQ-01.5]`）

Stage 4 で `resolved.evaluatePolicy`（未指定時は `RingDecision.allow`）を評価し、**`RingDecision.askUser`** が返された場合（`RingDecision.deny` の場合は `EPERM`・`AuditDecision.deniedByPolicy` で即拒否）、Ring 0 はサービス提供の `approvalSignatureBuilder` 出力をそのまま使わず、必ず以下の正規化署名を組み立てる。

```dart
final rawSignature =
    resolved.approvalSignatureBuilder?.call(unmodifiableInnerArgs).trim() ?? '';
final scopedSignature = rawSignature.isEmpty
    ? 'svc:$lockedService:$lockedCommand'
    : 'svc:$lockedService:$lockedCommand:$rawSignature';
```

- `ApprovalGate` のセッションキャッシュキーは `'$pid::sys_service_call::$scopedSignature'` となる。
- **分離保証**:
  - サービス A の `board_get` / `deploy`（`svc:alpha:deploy`）への `allow_always` は、サービス B の同名コマンド `deploy`（`svc:beta:deploy`）や、サービス A の別コマンド `destroy`（`svc:alpha:destroy`）に **絶対に流用されない**。
  - サービス開発者が `approvalSignatureBuilder` を省略（`null`）または空文字返却しても、最低限 `'svc:$serviceId:$command'` 単位に隔離される。
- `ApprovalPreview` が `resolved.approvalPreviewBuilder` で未指定の場合も、既定タイトルを `'sys_service_call ($lockedService.$lockedCommand)'` として明示する。

### 6.2 `ApprovalTicketSyscallHandler`（`sys_request_approval`）の共通ターゲット正規化（不変条件④、`[REQ-01.6]`）

`packages/agent_kernel/lib/src/approval_ticket_syscalls.dart` に以下の正規化コールバック型を導入する。`SyscallGate` コンストラクタはオプショナル引数 `ApprovalTargetNormalizer? approvalTargetNormalizer` を受け取って内部の `ApprovalTicketSyscallHandler.execute` 呼び出しへ転送し、`KernelBootstrap.create` から `toolCallNormalizer?.normalize` を配線する。

```dart
typedef ApprovalTargetNormalizer = SyscallRequest Function(
  String targetSyscall,
  Map<String, dynamic> targetArgs,
);
```

`sys_request_approval(syscall: rawTarget, args: rawTargetArgs, reason: reason)` 実行フロー:

1. `final normalizedReq = targetNormalizer != null ? targetNormalizer!(rawTarget, rawTargetArgs) : SyscallRequest(name: rawTarget, args: rawTargetArgs);`
   - これにより、LLM が以下の **どの呼び方** で事前承認を要求しても、同一の `SyscallRequest(name: 'sys_service_call', args: {'service': 'kanban', 'command': 'task_stack', 'args': rawTargetArgs})` に正規化される：
     - `direct` 昇格名: `syscall: "kanban_task_stack", args: {...}`
     - 旧名 `legacyAliases`: `syscall: "sys_task_stack", args: {...}`
     - 汎用 IPC 名: `syscall: "sys_service_call", args: {"service": "kanban", "command": "task_stack", "args": {...}}`
2. `normalizedReq.name == kSysRequestApprovalName` の再帰指定は `EINVAL` で拒否する。
3. `policyPipeline.evaluateStages1To4(..., syscallName: normalizedReq.name, rawArgs: normalizedReq.args, isApprovalPrecheck: true, checkQuotaAndRecord: false)` を実行し、不変条件①〜③と正規化 `normalizedOuterArgs` 生成を実行時と **100% 同一ロジック** で通過させる。
4. 承認取得後、`canonicalArgsJson = canonicalJsonEncode(precheck.normalizedArgs)` を用いて `(pcb.pid, 'sys_service_call', canonicalArgsJson)` に束縛されたワンタイム `ApprovalGrant` を発行する。
5. 直後の本実行で LLM が `kanban_task_stack` / `sys_task_stack` / `sys_service_call` のいずれを呼んでも同一 `(pid, 'sys_service_call', canonicalArgsJson)` に到達するため 1:1 で消費され、`service`・`command`・内側 `args` が 1 箇所でも異なれば再利用されない。

---

## 7. `[D-2206]` Stage 5〜8 実行・出力上限・秘匿マスク・`SyscallAuditRecord` 拡張（不変条件⑤）

### 7.1 Stage 5〜7 の実行契約

| Stage | `sys_service_call` における挙動 |
| :--- | :--- |
| **Stage 4.5** | 協調的 `SIGSTOP` サスペンドバリアを通過（既存共通）。 |
| **Stage 5** | `resolved.handler` に渡す `SyscallExecutionContext` の `syscallName` は `'sys_service_call'`、**`args` は正規化済み内側引数 `unmodifiableInnerArgs`** とする。ハンドラ未捕捉例外発生時も `SyscallGate` が捕捉して Stage 8 監査出力を保証する。 |
| **Stage 6** | 全登録 `SyscallHook.afterSyscall(hookContext, rawResult)` を実行する（`hookContext` は `serviceId`, `serviceCommand`, `serviceInnerArgs` を保持）。 |
| **Stage 7** | `resolved.applyIoCap == true` の場合、`IoPayloadCapper` を `cappedTextFields: resolved.cappedTextFields` 付きで適用する（Kanban `board_get` の `['description', 'acceptanceCriteria', 'discussionLog']` フィールド別上限を完全維持）。 |

### 7.2 Stage 8: `SyscallAuditRecord` の構造化拡張（`audit_logger.dart`、`[REQ-01.7]`）

`packages/agent_kernel/lib/src/audit_logger.dart` の `SyscallAuditRecord` に 3 個のオプショナル構造化フィールドを追加し、**成功・権限拒否・引数不正・Hook 拒否・承認拒否／キャンセル・ハンドラ例外の全終了経路** で `SecretRedactor` 適用済みレコードを `syscalls.jsonl` に出力する。

```dart
class SyscallAuditRecord {
  const SyscallAuditRecord({
    required this.timestampUtc,
    required this.seq,
    required this.sessionId,
    required this.pid,
    required this.ring,
    required this.syscallName,
    required this.decision,
    required this.durationMs,
    this.serviceId,
    this.serviceCommand,
    this.invokedViaAlias,
    this.errorCode,
    this.errorReason,
    this.argsSummary,
    this.resultSummary,
    this.jjChangeId,
    this.jjOpId,
  });

  final String? serviceId;
  final String? serviceCommand;
  final String? invokedViaAlias;
```

- **JSON シリアライズ規則**: `toJson()` は `serviceId` / `serviceCommand` / `invokedViaAlias` が非 `null` のときのみ該当キーを出力し（通常コア syscall では従来と完全互換）、`fromJson()` で 3 キーを復元する。
- **呼び出し経路別の監査記録マトリクス**:

| LLM の呼び出し形式 | `syscallName` | `serviceId` | `serviceCommand` | `invokedViaAlias` |
| :--- | :--- | :--- | :--- | :--- |
| `kanban_board_get({"cardId": "c1"})` | `'sys_service_call'` | `'kanban'` | `'board_get'` | `null` |
| `sys_board_get({"cardId": "c1"})`（旧名互換） | `'sys_service_call'` | `'kanban'` | `'board_get'` | `'sys_board_get'` |
| `sys_service_call({"service": "kanban", "command": "board_reorder", "args": ...})` | `'sys_service_call'` | `'kanban'` | `'board_reorder'` | `null` |
| `sys_service_describe({"service": "kanban", "command": "board_reorder"})` | `'sys_service_describe'` | `null` | `null` | `null` |

---

## 8. 失敗時・異常系の状態遷移まとめ

| 失敗ケース | 検出 Stage | `SyscallErrorCode` / `reason` | `AuditDecision` | 副作用・監査 |
| :--- | :---: | :--- | :--- | :--- |
| 外側封筒の型不正・未知キー・不正 ID 形式 | Stage 1 | `EINVAL` / `INVALID_SERVICE_CALL_ENVELOPE` 等 | `invalidArgs` | ハンドラ未到達、解析可能な `serviceId`/`serviceCommand` を監査出力 |
| 未マウントサービス・未知コマンド・`hidden`・フェーズ不許可 | Stage 1 | `ENOENT` / `SERVICE_COMMAND_NOT_AVAILABLE` | `deniedByPolicy` | ハンドラ未到達、非公開候補名非漏洩、監査出力 |
| `sys_service_describe` で未マウント／不可視 `service` または未知／`hidden` `command` | Stage 5 | `ENOENT` / `SERVICE_NOT_AVAILABLE` または `SERVICE_COMMAND_NOT_AVAILABLE` | `allowed`（エラー結果）または `deniedByPolicy` | 業務ハンドラ未起動、非公開候補名非漏洩、`IoPayloadCapper`・`SecretRedactor`・監査通過 |
| `'svc:$serviceId'` または `requiredRight` 不保持 | Stage 2 | `EPERM` / `CAPABILITY_DENIED` | `deniedByPolicy` | ハンドラ未到達、監査出力 |
| Hook が `service` / `command` 書換を試行 | Stage 3 | `EPERM` / `HOOK_TARGET_MUTATION_FORBIDDEN` | `hookBlocked` | 即時中断、後続 Hook / Stage 4 / Stage 5 不実行 |
| Hook が内側 `args` を不正値へ書換 | Stage 3 再検証 | `EINVAL` または `EPERM` | `invalidArgs` / `deniedByPolicy` | ハンドラ未到達 |

---

## 9. 検証アンカー（`packages/agent_kernel/test/`・`packages/agent_runtime/test/`）

`packages/agent_kernel/test/service_ipc_gate_test.dart` を新設し、以下を自動テスト（`E1`）で検証する：

1. **コア 3 種契約**: `sys_service_list`（`{services: [{id, version, description, whenToUse, visibleCommandCount}]}`、`id` 昇順、0 件時空配列）、`sys_service_describe(service)`（可視コマンド一覧）および `sys_service_describe(service, command)`（`inputSchema` / `example` 詳細取得、未知／`hidden` 指定時の非漏洩 `ENOENT`）、`sys_service_call` の正常応答。
2. **不変条件①**: アンビエント `/workspace` 権限や `'svc:other'` 権限のみを持つ PCB が `sys_service_call` を呼ぶと Stage 2 で必ず `EPERM: CAPABILITY_DENIED`（`AuditDecision.deniedByPolicy`）となりハンドラに到達しないこと。
3. **不変条件②**: `HookModifyArgs` による `service` / `command` 変更が `EPERM: HOOK_TARGET_MUTATION_FORBIDDEN`（`AuditDecision.hookBlocked`）で拒否され、内側 `args` 変更時はロック済み `ResolvedServiceCommand` の Stage 1/2 再検証が走ること。
4. **不変条件③**: `RingDecision.askUser` 時に別サービス同名コマンド間・同一サービス別コマンド間で `allow_always` が一切流用されないこと。
5. **不変条件④**: `sys_request_approval` に `direct` 名・`legacyAliases`・`sys_service_call` のいずれを指定してもワンタイム `ApprovalGrant` が 1:1 消費され、引数改変時は不成立となること。
6. **不変条件⑤**: 全終了経路（成功・権限拒否・引数不正・Hook 拒否・承認拒否／取消・ハンドラ例外）で `SyscallAuditRecord` に `SecretRedactor` 適用済みの `serviceId` / `serviceCommand` / `invokedViaAlias` が出力されること。
