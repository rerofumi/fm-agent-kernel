import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';

import 'acp_rpc_params.dart';

/// Handles context inspection & live Segment 0 reload RPCs ([D-1921]):
/// `_fm_agent_os/context_inspect` and `_fm_agent_os/context_reload`.
class ContextInspectRpcHandlers {
  const ContextInspectRpcHandlers(this.host);

  final AcpServerHost host;

  /// Offline context & model resolution inspection with strictly ZERO HTTP calls ([D-807], `TA-05`).
  Future<Map<String, dynamic>> onContextInspect(
    Map<String, dynamic> params,
  ) async {
    final req = await buildContextInspectionRequest(params);
    final res = const ContextInspectionService().inspect(req);
    if (!res.ok) {
      throwSyscallRpcError(
        res.error!,
        mapEnoentToInvalidParams: true,
      );
    }
    return res.value!.toJson();
  }

  Future<ContextInspectionRequest> buildContextInspectionRequest(
    Map<String, dynamic> params,
  ) async {
    final reader = AcpRpcParams(params);
    final sessionIdStr = reader.optionalNonEmptyString('sessionId');
    final cwd = reader.optionalNonEmptyString('cwd');
    final agentHomeDir = reader.optionalNonEmptyString('agentHomeDir');
    final personaId = reader.optionalNonEmptyString('personaId');
    final modelOverride = reader.optionalNonEmptyString('modelOverride');

    String? reasoningEffortOverride;
    var hasReasoningEffortOverride = false;
    final parsedEffort = reader.optionalReasoningEffort(
      'reasoningEffortOverride',
      emptyAsNull: true,
      fieldName: 'reasoningEffortOverride',
    );
    if (parsedEffort != null) {
      hasReasoningEffortOverride = true;
      reasoningEffortOverride = parsedEffort.isExplicitDefault
          ? ReasoningEffort.defaultToken
          : parsedEffort.effort?.wireValue;
    }

    if (sessionIdStr != null) {
      final session = await host.requireOrReloadSession(
        <String, dynamic>{'sessionId': sessionIdStr},
      );
      final b = session.bootstrap;
      return ContextInspectionRequest(
        cwd: b.executionRoots.targetWorkspaceDir,
        agentHomeDir: b.executionRoots.agentHomeDir,
        personaId: b.executionRoots.personaId,
        modelOverride: modelOverride,
        cliExplicitModel: b.modelResolver.cliExplicitModel,
        sessionSelectedModel: b.modelResolver.sessionSelectedModel,
        startupFallbackModel: b.modelResolver.startupFallbackModel,
        reasoningEffortOverride: reasoningEffortOverride,
        hasReasoningEffortOverride: hasReasoningEffortOverride,
        cliExplicitReasoningEffort:
            b.reasoningEffortResolver.cliExplicitReasoningEffort?.wireValue,
        sessionSelectedReasoningEffort:
            b.reasoningEffortResolver.sessionSelectedReasoningEffort?.wireValue,
        daemonDefaultReasoningEffort:
            b.reasoningEffortResolver.daemonDefaultReasoningEffort?.wireValue,
        skillsDirs: host.config.skillsDirs,
        skillsDirEnv: host.config.skillsDirEnv,
        snapshotGeneration: b.snapshotGeneration,
        leadCspace: b.pcb.cspace,
        explicitOpenAiCompatBaseUrl: host.config.openAiCompatBaseUrl,
      providerBaseUrls: host.config.effectiveProviderBaseUrls,
        services: host.mountedServices,
      );
    }

    return ContextInspectionRequest(
      cwd: cwd ?? host.activeWorkspaceCwd,
      agentHomeDir: agentHomeDir ?? host.activeAgentHomeDir,
      personaId: personaId,
      modelOverride: modelOverride,
      cliExplicitModel: host.config.startupModel,
      startupFallbackModel: host.config.startupFallbackModel,
      reasoningEffortOverride: reasoningEffortOverride,
      hasReasoningEffortOverride: hasReasoningEffortOverride,
      cliExplicitReasoningEffort: host.config.startupReasoningEffort,
      skillsDirs: host.config.skillsDirs,
      skillsDirEnv: host.config.skillsDirEnv,
      explicitOpenAiCompatBaseUrl: host.config.openAiCompatBaseUrl,
      providerBaseUrls: host.config.effectiveProviderBaseUrls,
      services: host.mountedServices,
    );
  }

  /// Recompiles Segment 0 and `/skills` from disk and advances `snapshotGeneration` ([D-805]).
  Future<Map<String, dynamic>> onContextReload(
    Map<String, dynamic> params,
  ) async {
    final session = await host.requireOrReloadSession(params);
    final reader = AcpRpcParams(params);
    final res = session.bootstrap.reloadContext();
    if (!res.ok) {
      throwSyscallRpcError(
        res.error!,
        redactor: session.bootstrap.redactor,
      );
    }
    final snapshot = res.value!;
    final rawPersonaId = reader.optionalNonEmptyString('personaId');
    final homeDir = session.bootstrap.executionRoots.agentHomeDir ??
        reader.optionalNonEmptyString('agentHomeDir');
    if (homeDir != null && rawPersonaId != null) {
      host.actorManager.reloadActiveSessionsForBotHome(
        homeDir,
        personaId: rawPersonaId,
      );
    }
    final accessibleCount = session.bootstrap.skillRegistry
        .listAccessibleBy(
          session.bootstrap.pcb.cspace,
          session.bootstrap.namespace,
        )
        .length;
    return <String, dynamic>{
      'sessionId': session.sessionId,
      'snapshotGeneration': snapshot.generation,
      'runPhase': session.bootstrap.runPhase.wireValue,
      'accessibleSkillCount': accessibleCount,
      'truncationNotice': snapshot.truncationNotice,
    };
  }
}
