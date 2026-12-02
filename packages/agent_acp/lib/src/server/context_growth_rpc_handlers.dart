import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';

import '../json_rpc_peer.dart';
import 'acp_rpc_params.dart';

/// Handles context inspection/reload, retrospective growth governance, skills, and persona RPCs ([D-1311], [D-1314]).
///
/// Covers: `_fm_agent_os/context_inspect`, `_fm_agent_os/context_reload`, `_fm_agent_os/reflect`,
/// `_fm_agent_os/skills_list`, `_fm_agent_os/growth_timeline`, `_fm_agent_os/growth_revert`,
/// `_fm_agent_os/skill_promote_shared`, `_fm_agent_os/persona_list`, and `_fm_agent_os/persona_inspect`.
class ContextGrowthRpcHandlers {
  const ContextGrowthRpcHandlers(this.host);

  final AcpServerHost host;

  /// Offline context & model resolution inspection with strictly ZERO HTTP calls ([D-807], `TA-05`).
  Future<Map<String, dynamic>> onContextInspect(
    Map<String, dynamic> params,
  ) async {
    final req = await _buildContextInspectionRequest(params);
    final res = const ContextInspectionService().inspect(req);
    if (!res.ok) {
      throwSyscallRpcError(
        res.error!,
        mapEnoentToInvalidParams: true,
      );
    }
    return res.value!.toJson();
  }

  Future<ContextInspectionRequest> _buildContextInspectionRequest(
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
        sessionSelectedReasoningEffort: b
            .reasoningEffortResolver.sessionSelectedReasoningEffort?.wireValue,
        daemonDefaultReasoningEffort:
            b.reasoningEffortResolver.daemonDefaultReasoningEffort?.wireValue,
        skillsDirs: host.config.skillsDirs,
        skillsDirEnv: host.config.skillsDirEnv,
        snapshotGeneration: b.snapshotGeneration,
        leadCspace: b.pcb.cspace,
        explicitOpenAiCompatBaseUrl: host.config.openAiCompatBaseUrl,
      );
    }

    return ContextInspectionRequest(
      cwd: cwd,
      agentHomeDir: agentHomeDir ?? host.config.defaultAgentHomeDir,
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

  /// Manually triggers a retrospective job; defaults to `wait: true` (`TA-03`, [D-808], [D-811]).
  Future<Map<String, dynamic>> onReflect(Map<String, dynamic> params) async {
    final session = await host.requireOrReloadSession(params);
    final reader = AcpRpcParams(params);
    final wait = reader.optionalBool('wait', defaultValue: true);
    final roots = session.bootstrap.executionRoots;
    if (!roots.isBotMode || roots.agentHomeDir == null) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'EINVAL: REFLECT_REQUIRES_BOT_MODE: /reflect requires a Bot Home session (Mode B/C).',
        data: <String, dynamic>{
          'code': 'EINVAL',
          'reason': 'REFLECT_REQUIRES_BOT_MODE',
        },
      );
    }

    final job = await host.jobScheduler.triggerReflectNow(
      agentHomeDir: roots.agentHomeDir!,
      personaId: roots.personaId ?? 'default',
      originSessionId: session.sessionId,
      wait: wait,
    );
    final wsRoot = JjWorkspaceOps.retroWorkspaceRoot(
      roots.agentHomeDir!,
      job.jobId,
    );
    return <String, dynamic>{
      'jobId': job.jobId,
      'status': job.status.wireValue,
      'action': job.result.action,
      'mutatedSkills': job.result.mutatedSkills,
      'journalAppended': job.result.journalAppended,
      'integratedChangeId': job.result.integratedChangeId,
      'conflictedChangeId': job.result.conflictedChangeId,
      'conflictedFiles': job.result.conflictedFiles,
      'noopReason': job.result.noopReason,
      'errorMessage': job.result.errorMessage,
      'workspaceCleanedUp': !Directory(wsRoot).existsSync(),
    };
  }

  /// Returns accessible skills, maturity/telemetry stats, hidden & skipped diagnostics ([D-806], [D-811]).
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
    final req = await _buildContextInspectionRequest(params);
    final res = host.personaInspectionService.listSkillsOffline(req);
    if (!res.ok) {
      throwSyscallRpcError(
        res.error!,
        mapEnoentToInvalidParams: true,
      );
    }
    return res.value!;
  }

  /// Returns non-destructive `[growth:*]` / `[genesis:*]` commit history and `conflict_pending` jobs ([D-811], [D-814]).
  Future<Map<String, dynamic>> onGrowthTimeline(
    Map<String, dynamic> params,
  ) async {
    final reader = AcpRpcParams(params);
    String? agentHomeDir;
    final sessionId = reader.optionalString(
      'sessionId',
      trim: true,
      rejectEmpty: true,
    );
    if (sessionId != null) {
      final session = await host.requireOrReloadSession(
        <String, dynamic>{'sessionId': sessionId},
      );
      agentHomeDir = session.bootstrap.executionRoots.agentHomeDir;
    }

    agentHomeDir ??= reader.optionalString(
      'agentHomeDir',
      trim: true,
      rejectEmpty: true,
    );
    agentHomeDir ??= host.config.defaultAgentHomeDir;

    if (agentHomeDir == null || agentHomeDir.trim().isEmpty) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'EINVAL: GROWTH_TIMELINE_REQUIRES_BOT_HOME: agentHomeDir or Bot sessionId is required.',
      );
    }

    final timeline = await host.jobScheduler.growthTimeline(agentHomeDir.trim());
    return timeline.toJson();
  }

  /// Safely reverts a `[growth:*]` commit (2-stage `jj revert --onto`) or discards a `conflict_pending` job ([D-913] §5.2).
  Future<Map<String, dynamic>> onGrowthRevert(
    Map<String, dynamic> params,
  ) async {
    final homeDir = await host.resolveRequiredAgentHomeDir(
      params,
      missingReason: 'GROWTH_REVERT_REQUIRES_BOT_HOME',
    );
    final reader = AcpRpcParams(params);
    final changeId = reader.optionalString('changeId');
    final jobId = reader.optionalString('jobId');
    final reason = reader.optionalString('reason');

    final driver = GrowthRevertDriver(
      lockRegistry: host.repoLockRegistry,
      jjExecutable: host.config.jjExecutable,
      clock: host.config.clock,
    );
    final res = await driver.revert(
      agentHomeDir: homeDir,
      changeId: changeId,
      jobId: jobId,
      reason: reason,
    );
    if (!res.ok) {
      throwSyscallRpcError(
        res.error!,
        mapEnoentToInvalidParams: true,
      );
    }

    final outcome = res.value!;
    final notice = outcome.kind == 'commit_reverted'
        ? 'Growth commit ${outcome.revertedChangeId} reverted (${outcome.revertCommitChangeId}).'
        : 'Discarded conflicted growth job ${outcome.discardedJobId}.';
    host.actorManager.reloadActiveSessionsForBotHome(
      homeDir,
      personaId: outcome.personaId,
      growthNotice: notice,
    );

    if (!host.isDisposed) {
      final event = GrowthEvent(
        agentHomeDir: homeDir,
        personaId: outcome.personaId,
        jobId: outcome.discardedJobId ??
            'revert_${outcome.revertCommitChangeId ?? 'op'}',
        kind: 'growth_reverted',
        jjChangeId: outcome.revertCommitChangeId ?? outcome.discardedChangeId,
        contextId: 'growth:governance',
        runPhase: 'retrospective',
      );
      host.emitGrowthEventNotification(event);
    }

    return outcome.toJson();
  }

  /// Validates and promotes a `verified`/`core` personal skill into `<agentHomeDir>/shared/skills/` ([D-913] §5.3).
  Future<Map<String, dynamic>> onSkillPromoteShared(
    Map<String, dynamic> params,
  ) async {
    final homeDir = await host.resolveRequiredAgentHomeDir(
      params,
      missingReason: 'SKILL_PROMOTE_REQUIRES_BOT_HOME',
    );
    final reader = AcpRpcParams(params);
    final personaId = reader.requireString('personaId');
    final skillName = reader.requireString('skillName');

    final promoter = SharedSkillPromoter(
      lockRegistry: host.repoLockRegistry,
      jjExecutable: host.config.jjExecutable,
      clock: host.config.clock,
    );
    final res = await promoter.promoteShared(
      agentHomeDir: homeDir,
      personaId: personaId,
      skillName: skillName,
    );
    if (!res.ok) {
      throwSyscallRpcError(
        res.error!,
        mapEnoentToInvalidParams: true,
      );
    }

    final outcome = res.value!;
    host.actorManager.reloadActiveSessionsForBotHome(
      homeDir,
      personaId: 'shared',
      growthNotice:
          'Shared skill "${outcome.skillName}" promoted from @${outcome.personaId}.',
    );

    if (!host.isDisposed) {
      final event = GrowthEvent(
        agentHomeDir: homeDir,
        personaId: 'shared',
        jobId: 'promote_${outcome.skillName}',
        kind: 'skill_promoted_shared',
        skills: <String>[outcome.skillName],
        jjChangeId: outcome.jjChangeId,
        contextId: 'growth:governance',
        runPhase: 'retrospective',
      );
      host.emitGrowthEventNotification(event);
    }

    return outcome.toJson();
  }

  /// Lists all personas in Bot Home, Bootstrap requirement, effective models, and skill counts with ZERO HTTP calls ([D-912] §4.1).
  Future<Map<String, dynamic>> onPersonaList(
    Map<String, dynamic> params,
  ) async {
    final homeDir = await host.resolveOptionalAgentHomeDir(params);
    return host.personaInspectionService.listPersonas(
      agentHomeDir: homeDir,
      activeSessions: host.actorManager.activeSessions,
      startupModel: host.config.startupModel,
      startupFallbackModel: host.config.startupFallbackModel,
      startupReasoningEffort: host.config.startupReasoningEffort,
      skillsDirs: host.config.skillsDirs,
      skillsDirEnv: host.config.skillsDirEnv,
      openAiCompatBaseUrl: host.config.openAiCompatBaseUrl,
    );
  }

  /// Inspects a specific persona's 4 definition files, manifest, effective model, skills, and proposals with ZERO HTTP calls ([D-912] §4.1).
  Future<Map<String, dynamic>> onPersonaInspect(
    Map<String, dynamic> params,
  ) async {
    final homeDir = await host.resolveRequiredAgentHomeDir(
      params,
      missingReason: 'PERSONA_INSPECT_REQUIRES_BOT_HOME',
    );
    final reader = AcpRpcParams(params);
    final personaId = reader.requireString('personaId');
    final cwd = reader.optionalNonEmptyString('cwd');

    final res = await host.personaInspectionService.inspectPersona(
      agentHomeDir: homeDir,
      personaId: personaId,
      cwd: cwd,
      startupModel: host.config.startupModel,
      startupFallbackModel: host.config.startupFallbackModel,
      startupReasoningEffort: host.config.startupReasoningEffort,
      skillsDirs: host.config.skillsDirs,
      skillsDirEnv: host.config.skillsDirEnv,
      openAiCompatBaseUrl: host.config.openAiCompatBaseUrl,
    );
    if (!res.ok) {
      throwSyscallRpcError(
        res.error!,
        mapEnoentToInvalidParams: true,
      );
    }
    return res.value!;
  }
}
