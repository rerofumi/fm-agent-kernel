import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_runtime/agent_runtime.dart';

import '../json_rpc_peer.dart';
import 'acp_rpc_params.dart';
import 'context_inspect_rpc_handlers.dart';

/// Handles retrospective growth, skills listing, timeline, revert, and shared skill promotion RPCs ([D-1921]):
/// `reflect`, `growth_status`, `skills_list`, `growth_timeline`, `growth_revert`, and `skill_promote_shared`.
class GrowthSkillsRpcHandlers {
  const GrowthSkillsRpcHandlers(
    this.host, {
    required ContextInspectRpcHandlers contextInspect,
  }) : _contextInspect = contextInspect;

  final AcpServerHost host;
  final ContextInspectRpcHandlers _contextInspect;

  /// Manually triggers a retrospective job; supports both live `sessionId` and
  /// offline `personaId` targeting (`TA-03`, [D-808], [D-811], [D-1410], [D-1415]).
  Future<Map<String, dynamic>> onReflect(Map<String, dynamic> params) async {
    final reader = AcpRpcParams(params);
    final wait = reader.optionalBool('wait', defaultValue: true);
    final rawSessionId = reader.optionalNonEmptyString('sessionId');
    final rawPersonaId = reader.optionalNonEmptyString('personaId');

    if (rawSessionId == null && rawPersonaId != null) {
      final homeDir = await host.resolveRequiredAgentHomeDir(
        params,
        missingReason: 'REFLECT_REQUIRES_BOT_MODE',
      );
      final canonicalPersona = resolveExistingPersonaIdInBotHome(
        homeDir,
        rawPersonaId,
      );
      if (canonicalPersona == null) {
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'ENOENT: PERSONA_NOT_FOUND: Persona "$rawPersonaId" does not exist in "$homeDir".',
          data: const <String, dynamic>{
            'code': 'ENOENT',
            'reason': 'PERSONA_NOT_FOUND',
          },
        );
      }

      String? activeSessionId;
      for (final active in host.actorManager.activeSessions) {
        final activeHome = active.bootstrap.executionRoots.agentHomeDir;
        if (activeHome != null &&
            acpPathsEqual(activeHome, homeDir) &&
            active.lifecyclePolicy.executionCategory !=
                SessionExecutionCategory.autonomousTask &&
            active.sessionKey.personaId.toLowerCase() ==
                canonicalPersona.toLowerCase()) {
          activeSessionId = active.sessionId;
          break;
        }
      }

      final job = await host.jobScheduler.triggerReflectForPersona(
        agentHomeDir: homeDir,
        personaId: canonicalPersona,
        originSessionId: activeSessionId,
        wait: wait,
      );
      final wsRoot = JjWorkspaceOps.retroWorkspaceRoot(homeDir, job.jobId);
      return _buildReflectResponse(job, wsRoot);
    }

    final session = await host.requireOrReloadSession(params);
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
    return _buildReflectResponse(job, wsRoot);
  }

  Map<String, dynamic> _buildReflectResponse(
    BackgroundJobRecord job,
    String wsRoot,
  ) {
    return <String, dynamic>{
      'jobId': job.jobId,
      'personaId': job.personaId,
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

  /// Returns a non-destructive, lock-free real-time growth progress snapshot ([D-1410], [D-1415]).
  Future<Map<String, dynamic>> onGrowthStatus(
    Map<String, dynamic> params,
  ) async {
    final homeDir = await host.resolveRequiredAgentHomeDir(
      params,
      missingReason: 'GROWTH_STATUS_REQUIRES_BOT_HOME',
    );
    final reader = AcpRpcParams(params);
    final recentJobLimit = reader.optionalInt(
          'recentJobLimit',
          min: 1,
          max: 200,
        ) ??
        reader.optionalInt('limit', min: 1, max: 200) ??
        30;
    return host.jobScheduler.inspectGrowthStatus(
      homeDir,
      recentJobLimit: recentJobLimit,
    );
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
    agentHomeDir ??= host.activeAgentHomeDir;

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
}
