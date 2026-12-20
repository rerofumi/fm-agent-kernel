import 'package:agent_kernel/agent_kernel.dart';

import 'service_manifest.dart';
import 'service_registry.dart';

/// Host-side single-pass normalizer converting `direct` (`<serviceId>_<name>`) and
/// `legacyAliases` tool calls into `sys_service_call` envelopes with trusted
/// [SyscallRequest.invokedViaAlias] attribution ([REQ-03.3], [D-2210]).
final class ToolCallNormalizer {
  ToolCallNormalizer.fromRegistry(this._registry);

  final ServiceRegistry _registry;

  /// Inspects `(toolName, rawArgs)` across all 3 forms (`direct`, `legacyAliases`,
  /// and explicit `sys_service_call`) and returns the target metadata + inner `args`,
  /// or `null` if [toolName] is a core non-service syscall or targets an unknown/`hidden` command.
  ({
    String serviceId,
    String command,
    ServiceCommandSpec spec,
    Map<String, dynamic> innerArgs,
    String? invokedViaAlias,
  })? inspectServiceTarget(String toolName, Map<String, dynamic> rawArgs) {
    if (toolName == kSysServiceCallName) {
      final serviceId = rawArgs['service'];
      final command = rawArgs['command'];
      if (serviceId is! String || command is! String) {
        return null;
      }
      final trimmedService = serviceId.trim();
      final trimmedCommand = command.trim();
      final registered = _registry.lookupCommand(trimmedService, trimmedCommand);
      if (registered == null ||
          registered.spec.exposureTier == ServiceExposureTier.hidden) {
        return null;
      }
      final rawInner = rawArgs['args'];
      final innerArgs = rawInner is Map
          ? Map<String, dynamic>.from(rawInner)
          : const <String, dynamic>{};
      return (
        serviceId: trimmedService,
        command: trimmedCommand,
        spec: registered.spec,
        innerArgs: innerArgs,
        invokedViaAlias: null,
      );
    }

    final direct = _registry.lookupByDirectToolName(toolName);
    if (direct != null && direct.spec.exposureTier != ServiceExposureTier.hidden) {
      return (
        serviceId: direct.serviceId,
        command: direct.spec.name,
        spec: direct.spec,
        innerArgs: rawArgs,
        invokedViaAlias: null,
      );
    }

    final legacy = _registry.lookupByLegacyAlias(toolName);
    if (legacy != null && legacy.spec.exposureTier != ServiceExposureTier.hidden) {
      return (
        serviceId: legacy.serviceId,
        command: legacy.spec.name,
        spec: legacy.spec,
        innerArgs: rawArgs,
        invokedViaAlias: toolName,
      );
    }

    return null;
  }

  /// Desugars `direct` (`kanban_board_get`) and `legacyAliases` (`sys_board_get`) once into
  /// `SyscallRequest(name: 'sys_service_call', args: {'service': serviceId, 'command': command, 'args': rawArgs}, invokedViaAlias: ...)`.
  /// Leaves explicit `sys_service_call` and all core syscalls untouched (`invokedViaAlias: null`).
  SyscallRequest normalize(String toolName, Map<String, dynamic> rawArgs) {
    if (toolName == kSysServiceCallName) {
      return SyscallRequest(name: toolName, args: rawArgs);
    }

    final direct = _registry.lookupByDirectToolName(toolName);
    if (direct != null && direct.spec.exposureTier != ServiceExposureTier.hidden) {
      return SyscallRequest(
        name: kSysServiceCallName,
        args: <String, dynamic>{
          'service': direct.serviceId,
          'command': direct.spec.name,
          'args': rawArgs,
        },
      );
    }

    final legacy = _registry.lookupByLegacyAlias(toolName);
    if (legacy != null && legacy.spec.exposureTier != ServiceExposureTier.hidden) {
      return SyscallRequest(
        name: kSysServiceCallName,
        args: <String, dynamic>{
          'service': legacy.serviceId,
          'command': legacy.spec.name,
          'args': rawArgs,
        },
        invokedViaAlias: toolName,
      );
    }

    return SyscallRequest(name: toolName, args: rawArgs);
  }
}
