/// Pure Ring 0 service IPC lookup contracts and discovery records ([D-2201]).
library;

import 'approval_gate.dart';
import 'capability.dart';
import 'pcb.dart';
import 'syscall_contracts.dart';

/// Fixed core syscall names for Ring 1 service IPC ([D-2201], [D-2202]).
const String kSysServiceListName = 'sys_service_list';
const String kSysServiceDescribeName = 'sys_service_describe';
const String kSysServiceCallName = 'sys_service_call';

/// Canonical format for Ring 1 service identifiers (`^[a-z][a-z0-9_]{1,31}$`).
final RegExp kServiceIdPattern = RegExp(r'^[a-z][a-z0-9_]{1,31}$');

/// Canonical format for Ring 1 service command names (`^[a-z][a-z0-9_]{1,47}$`).
final RegExp kServiceCommandPattern = RegExp(r'^[a-z][a-z0-9_]{1,47}$');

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
  final String Function(Map<String, dynamic> innerArgs)?
      approvalSignatureBuilder;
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
