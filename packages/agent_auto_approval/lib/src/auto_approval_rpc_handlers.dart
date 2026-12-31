import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_runtime/agent_runtime.dart'
    show ServiceHostWorkspace, ServiceRpcRegistrar;
import 'package:agent_wire/agent_wire.dart';

import 'auto_approval_evaluator.dart';

/// Plane 2 RPC handlers for `_fm_agent_os/auto_approval/status` and
/// `_fm_agent_os/auto_approval/set_mode` ([D-4204]).
final class AutoApprovalRpcHandlers {
  const AutoApprovalRpcHandlers({
    required this.workspace,
    required this.isMounted,
    required this.getMode,
    required this.setMode,
    required this.inspectScope,
    required this.onModeChanged,
  });

  final ServiceHostWorkspace? workspace;
  final bool Function() isMounted;
  final String Function() getMode;
  final void Function(String mode) setMode;
  final AutoApprovalScopeSnapshot Function({
    required String cwd,
    String? agentHomeDir,
  }) inspectScope;
  final void Function({
    required String previousMode,
    required String newMode,
    required AutoApprovalScopeSnapshot snapshot,
  }) onModeChanged;

  void registerRoutes(ServiceRpcRegistrar registrar) {
    registrar.registerRequest(AcpMethods.autoApprovalStatus, onStatus);
    registrar.registerRequest(AcpMethods.autoApprovalSetMode, onSetMode);
  }

  /// `_fm_agent_os/auto_approval/status` ([D-4204] §4.1(1)).
  Future<Map<String, dynamic>> onStatus(Map<String, dynamic> params) async {
    final (cwd, agentHomeDir) = await _resolveScope(params);
    final snapshot = inspectScope(cwd: cwd, agentHomeDir: agentHomeDir);
    return buildStatusPayload(
      mounted: isMounted(),
      mode: getMode(),
      snapshot: snapshot,
    );
  }

  /// `_fm_agent_os/auto_approval/set_mode` ([D-4204] §4.1(2)).
  Future<Map<String, dynamic>> onSetMode(Map<String, dynamic> params) async {
    final reader = WireJsonParamsReader.jsonRpc(params);
    final rawMode = params['mode'];
    if (rawMode is! String) {
      throw JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Field "mode" must be one of "interactive", "decision", or "allow_once".',
        data: const <String, dynamic>{
          'reason': 'INVALID_APPROVAL_MODE',
        },
      );
    }
    final mode = rawMode.trim();
    if (!AutoApprovalStaticConfig.validModes.contains(mode)) {
      throw JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Unsupported approval mode "$mode". Expected one of "interactive", "decision", or "allow_once".',
        data: <String, dynamic>{
          'reason': 'INVALID_APPROVAL_MODE',
          'mode': mode,
        },
      );
    }

    // Validate optional scope params with standard JSON-RPC param typing.
    reader.optionalNonEmptyString('cwd');
    final (cwd, agentHomeDir) = await _resolveScope(params);
    final snapshot = inspectScope(cwd: cwd, agentHomeDir: agentHomeDir);

    if (mode == 'decision' && !snapshot.decisionAvailable) {
      throw JsonRpcException(
        JsonRpcErrorCodes.serverError,
        'Cannot switch approval mode to "decision": Decision model is unavailable.',
        data: <String, dynamic>{
          'reason': 'DECISION_MODEL_UNAVAILABLE',
          'unavailableReason':
              snapshot.unavailableReason ?? 'DECISION_MODEL_UNAVAILABLE',
        },
      );
    }

    final previousMode = getMode();
    setMode(mode);
    onModeChanged(
      previousMode: previousMode,
      newMode: mode,
      snapshot: snapshot,
    );

    return buildStatusPayload(
      mounted: isMounted(),
      mode: mode,
      snapshot: snapshot,
    );
  }

  /// Builds the canonical status JSON map shared by `_fm_agent_os/auto_approval/status`,
  /// `_fm_agent_os/auto_approval/set_mode`, and `_fm_agent_os/status` (`contributeStatus`).
  static Map<String, dynamic> buildStatusPayload({
    required bool mounted,
    required String mode,
    required AutoApprovalScopeSnapshot snapshot,
  }) {
    final redactor = snapshot.redactor;
    final payload = <String, dynamic>{
      'mounted': mounted,
      'mode': mode,
      'decisionAvailable': snapshot.decisionAvailable,
      'unavailableReason': snapshot.unavailableReason,
      'decisionModel': snapshot.decisionModel != null
          ? redactor.redactString(snapshot.decisionModel!)
          : null,
      'safetyThreshold': snapshot.config.safetyThreshold,
      'timeoutMs': snapshot.config.timeoutMs,
      'alwaysRequireHumanSyscalls':
          snapshot.config.sortedAlwaysRequireHumanSyscalls,
    };
    return redactor.redactJson(payload) as Map<String, dynamic>;
  }

  Future<(String, String?)> _resolveScope(Map<String, dynamic> params) async {
    final reader = WireJsonParamsReader.jsonRpc(params);
    final explicitCwd = reader.optionalNonEmptyString('cwd');
    final explicitHome = reader.optionalNonEmptyString('agentHomeDir');

    final ws = workspace;
    final cwd = explicitCwd ?? ws?.resolveActiveWorkspaceCwd(params) ?? '';
    final agentHomeDir = explicitHome ??
        (ws != null ? await ws.resolveOptionalAgentHomeDir(params) : null);
    return (cwd, agentHomeDir);
  }
}
