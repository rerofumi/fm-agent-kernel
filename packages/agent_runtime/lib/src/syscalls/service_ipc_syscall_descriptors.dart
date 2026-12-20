import 'package:agent_kernel/agent_kernel.dart';

/// Builds the immutable LLM tool schemas for the 3 fixed core service IPC syscalls
/// (`sys_service_list`, `sys_service_describe`, `sys_service_call`; [D-2202]).
List<SyscallToolSchema> buildServiceIpcToolSchemas() {
  return List<SyscallToolSchema>.unmodifiable(<SyscallToolSchema>[
    SyscallToolSchema(
      name: kSysServiceListName,
      description:
          'Lists mounted Ring 1 system services that expose at least one visible executable command in this session.',
      parametersJsonSchema: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{},
        'additionalProperties': false,
      },
    ),
    SyscallToolSchema(
      name: kSysServiceDescribeName,
      description:
          'Describes visible commands of a mounted service, or returns the full inputSchema and example for one command.',
      parametersJsonSchema: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'service': <String, dynamic>{
            'type': 'string',
            'description': 'Canonical service ID (from sys_service_list).',
          },
          'command': <String, dynamic>{
            'type': 'string',
            'description':
                'Optional command name to inspect full inputSchema and example.',
          },
        },
        'required': <String>['service'],
        'additionalProperties': false,
      },
    ),
    SyscallToolSchema(
      name: kSysServiceCallName,
      description:
          'Invokes a visible command on a mounted Ring 1 system service through the Ring 0 SyscallGate.',
      parametersJsonSchema: const <String, dynamic>{
        'type': 'object',
        'properties': <String, dynamic>{
          'service': <String, dynamic>{
            'type': 'string',
            'description': 'Canonical service ID.',
          },
          'command': <String, dynamic>{
            'type': 'string',
            'description': 'Canonical command name within the service.',
          },
          'args': <String, dynamic>{
            'type': 'object',
            'description': 'Optional inner command arguments object.',
          },
        },
        'required': <String>['service', 'command'],
        'additionalProperties': false,
      },
    ),
  ]);
}

/// Builds the [SyscallDefinition]s for `sys_service_list`, `sys_service_describe`,
/// and `sys_service_call` ([D-2202]).
///
/// Actual execution of `sys_service_call` is intercepted and resolved in Ring 0
/// `SyscallPolicyPipeline` / `SyscallGate`; its registered handler is a defensive fallback.
List<SyscallDefinition> buildServiceIpcSyscallDefinitions({
  required ServiceCommandResolver? Function() resolverProvider,
}) {
  return <SyscallDefinition>[
    SyscallDefinition(
      name: kSysServiceListName,
      requiredRight: CapRight.llmInfer,
      kind: 'read',
      applyIoCap: true,
      validateArgs: (args) {
        if (args.isNotEmpty) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message: 'sys_service_list accepts no arguments.',
            recoverable: true,
          );
        }
        return null;
      },
      handler: (exec) async {
        final resolver = resolverProvider();
        final services = resolver == null
            ? const <ServiceSummaryRecord>[]
            : resolver.listVisibleServices(exec.pcb);
        return SyscallResult<Map<String, dynamic>>.success(
          <String, dynamic>{
            'services':
                services.map((s) => s.toJson()).toList(growable: false),
          },
        );
      },
    ),
    SyscallDefinition(
      name: kSysServiceDescribeName,
      requiredRight: CapRight.llmInfer,
      kind: 'read',
      applyIoCap: true,
      validateArgs: (args) {
        for (final key in args.keys) {
          if (key != 'service' && key != 'command') {
            return SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_ARGS',
              message:
                  'sys_service_describe accepts only "service" and optional "command". Unexpected key: "$key".',
              recoverable: true,
            );
          }
        }
        final rawService = args['service'];
        if (rawService is! String ||
            !kServiceIdPattern.hasMatch(rawService.trim())) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_SERVICE_ID',
            message:
                '"service" must be a valid service ID matching ^[a-z][a-z0-9_]{1,31}\$.',
            recoverable: true,
          );
        }
        final rawCommand = args['command'];
        if (rawCommand != null &&
            (rawCommand is! String ||
                !kServiceCommandPattern.hasMatch(rawCommand.trim()))) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_SERVICE_COMMAND',
            message:
                '"command" must be a valid command name matching ^[a-z][a-z0-9_]{1,47}\$.',
            recoverable: true,
          );
        }
        return null;
      },
      handler: (exec) async {
        final serviceId = (exec.args['service'] as String).trim();
        final rawCommand = exec.args['command'] as String?;
        final command = rawCommand?.trim();
        final resolver = resolverProvider();
        final record = resolver?.describeVisibleService(
          serviceId: serviceId,
          command: command,
          callerPcb: exec.pcb,
        );
        if (record == null) {
          if (command != null) {
            return SyscallResult<Map<String, dynamic>>.failure(
              SyscallError(
                code: SyscallErrorCode.enoent,
                reason: 'SERVICE_COMMAND_NOT_AVAILABLE',
                message:
                    'Service command "$serviceId.$command" is not available in this session.',
                recoverable: false,
              ),
            );
          }
          return SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: SyscallErrorCode.enoent,
              reason: 'SERVICE_NOT_AVAILABLE',
              message:
                  'Service "$serviceId" is not available in this session.',
              recoverable: false,
            ),
          );
        }
        return SyscallResult<Map<String, dynamic>>.success(record.toJson());
      },
    ),
    SyscallDefinition(
      name: kSysServiceCallName,
      requiredRight: CapRight.llmInfer,
      kind: 'other',
      applyIoCap: true,
      handler: (exec) async {
        return const SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'SERVICE_COMMAND_NOT_AVAILABLE',
            message: 'Service call resolver is not configured.',
            recoverable: false,
          ),
        );
      },
    ),
  ];
}
