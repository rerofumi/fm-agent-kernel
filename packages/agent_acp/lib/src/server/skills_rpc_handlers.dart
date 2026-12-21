import 'acp_rpc_params.dart';
import 'context_inspect_rpc_handlers.dart';

/// Handles core `_fm_agent_os/skills_list` RPC ([D-2510]).
///
/// Remains permanently mounted in core `agent_acp` so skill inspection stays
/// available even when the Ring 1 `growth` service is not mounted.
class SkillsRpcHandlers {
  const SkillsRpcHandlers(
    this.host, {
    required ContextInspectRpcHandlers contextInspect,
  }) : _contextInspect = contextInspect;

  final AcpServerHost host;
  final ContextInspectRpcHandlers _contextInspect;

  /// Returns accessible skills, maturity/telemetry stats, hidden & skipped diagnostics.
  Future<Map<String, dynamic>> onSkillsList(Map<String, dynamic> params) async {
    final reader = AcpRpcParams(params);
    final sessionIdStr = reader.optionalNonEmptyString('sessionId');
    if (sessionIdStr != null) {
      final session = await host.requireOrReloadSession(
        <String, dynamic>{'sessionId': sessionIdStr},
      );
      return host.personaInspectionService.listSkillsForSession(
        sessionId: session.sessionId,
        bootstrap: session.bootstrap,
      );
    }

    // Fallback: inspect via cwd / agentHomeDir / personaId.
    final req = await _contextInspect.buildContextInspectionRequest(params);
    final res = host.personaInspectionService.listSkillsOffline(req);
    if (!res.ok) {
      throwSyscallRpcError(
        res.error!,
        mapEnoentToInvalidParams: true,
      );
    }
    return res.value!;
  }
}
