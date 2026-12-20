import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';

import '../kernel_bootstrap.dart';
import '../syscalls/syscall_catalog.dart';
import 'system_service.dart';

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

/// Per-session runtime binding context supplied when building a [ResolvedServiceCommand]
/// for a concrete [KernelBootstrap] session ([D-2207]).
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

typedef SessionBoundSyscallHandler
    = Future<SyscallResult<Map<String, dynamic>>> Function(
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

  /// Session / ring / mode filtering policy (reuses [SyscallExposurePolicy]).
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
  final String Function(Map<String, dynamic> innerArgs)?
      approvalSignatureBuilder;
  final SyscallResultSummaryBuilder? resultSummaryBuilder;

  // Stage 5 execution handler (receives session binding + inner `args`)
  final SessionBoundSyscallHandler handler;

  // ACP / CLI tool display metadata (receives inner `args`)
  final String displayKind;
  final ServiceToolTitleFormatter formatDisplayTitle;
  final ServiceToolResultContentBuilder? buildDisplayResultContent;

  /// Canonical Segment 0 promoted tool name (`'<serviceId>_<name>'`) when `exposureTier == direct`,
  /// or `null` for `discoverable` / `hidden`.
  String? directToolNameFor(String serviceId) =>
      exposureTier == ServiceExposureTier.direct ? '${serviceId}_$name' : null;

  /// Serializes declarative metadata of this command to a pure JSON map.
  Map<String, dynamic> toSchemaJson() => <String, dynamic>{
        'name': name,
        'description': description,
        'inputSchema': inputSchema,
        if (example != null) 'example': example,
        'effect': effect.name,
        'requiredRight': requiredRight.name,
        'exposureTier': exposureTier.name,
        'opensPassGateOnMutation': opensPassGateOnMutation,
        'applyIoCap': applyIoCap,
        'cappedTextFields': cappedTextFields,
        'legacyAliases': legacyAliases,
        'displayKind': displayKind,
      };
}

/// Complete single-source declarative contract of a Ring 1 [SystemService] ([REQ-02.1], [D-2207]).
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

  /// When `true`, sessions running inside [ownedWorkspacePrefixes] use `autonomousMaxStepsPerTurn`
  /// instead of `chatMaxStepsPerTurn`.
  final bool usesServiceMaxStepsForOwnedWorkspaces;

  /// Serializes all declarative manifest metadata to a pure JSON map for diagnostics
  /// and contract round-trip testing ([REQ-08.2d], [D-2219]).
  Map<String, dynamic> toManifestSchemaJson() {
    final sortedRpcMethods = rpcMethods.toList(growable: false)..sort();
    final sortedRpcNotifications = rpcNotifications.toList(growable: false)
      ..sort();
    final sortedSessionPrefixes = ownedSessionKeyPrefixes.toList(growable: false)
      ..sort();
    final sortedWorkspacePrefixes =
        ownedWorkspacePrefixes.toList(growable: false)..sort();
    return <String, dynamic>{
      'serviceId': serviceId,
      'version': version,
      'displayName': displayName ?? serviceId,
      'description': description,
      'whenToUse': whenToUse,
      'commands':
          commands.map((c) => c.toSchemaJson()).toList(growable: false),
      'rpcMethods': sortedRpcMethods,
      'rpcNotifications': sortedRpcNotifications,
      'ownedSessionKeyPrefixes': sortedSessionPrefixes,
      'ownedWorkspacePrefixes': sortedWorkspacePrefixes,
      'botHomeReadOnlySubpaths': botHomeReadOnlySubpaths,
      'botHomeWritableExceptions': botHomeWritableExceptions,
      'usesServiceMaxStepsForOwnedWorkspaces':
          usesServiceMaxStepsForOwnedWorkspaces,
    };
  }
}
