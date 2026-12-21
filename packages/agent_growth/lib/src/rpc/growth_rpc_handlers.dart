import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart';

import '../drivers/growth_revert_driver.dart';
import '../drivers/shared_skill_promoter.dart';
import '../growth_coordinator.dart';
import '../growth_job_models.dart';
import '../retro_workspace_naming.dart';
import '../runner/growth_status_inspector.dart';

/// Canonical JSON-RPC method names registered by `GrowthSystemService` ([D-2508], [D-2510]).
abstract final class GrowthRpcMethods {
  static const Set<String> all = <String>{
    AcpMethods.reflect,
    AcpMethods.growthStatus,
    AcpMethods.growthTimeline,
    AcpMethods.growthRevert,
    AcpMethods.skillPromoteShared,
  };
}

/// Converts a kernel/runtime [SyscallError] into a structured [JsonRpcException]
/// matching core `AcpServer` error-code mapping ([D-2510]).
Never throwGrowthSyscallRpcError(
  SyscallError err, {
  SecretRedactor? redactor,
  bool mapEnoentToInvalidParams = false,
}) {
  final isInvalidParams = err.code == SyscallErrorCode.einval ||
      (mapEnoentToInvalidParams &&
          err.code == SyscallErrorCode.enoent &&
          err.reason != 'WORKSPACE_MISSING_ON_RESUME');
  final rpcCode = isInvalidParams
      ? JsonRpcErrorCodes.invalidParams
      : JsonRpcErrorCodes.serverError;
  final message =
      redactor != null ? redactor.redactString(err.message) : err.message;
  final data =
      redactor != null ? redactor.redactJson(err.toJson()) : err.toJson();
  throw JsonRpcException(rpcCode, message, data: data);
}

/// Ring 1 JSON-RPC handlers for the 5 autonomous growth endpoints ([D-2510]):
/// `reflect`, `growth_status`, `growth_timeline`, `growth_revert`, and `skill_promote_shared`.
///
/// `_fm_agent_os/skills_list` remains in core `agent_acp` so it stays available even when
/// `growth` is not mounted.
class GrowthRpcHandlers {
  const GrowthRpcHandlers({
    required this.core,
    required this.workspace,
    required this.runtime,
    required this.coordinator,
    required this.emitGrowthEvent,
    this.redactor,
  });

  final ServiceHostCore core;
  final ServiceHostWorkspace workspace;
  final ServiceHostRuntime runtime;
  final GrowthCoordinator coordinator;
  final void Function(GrowthEvent event) emitGrowthEvent;
  final SecretRedactor? redactor;

  /// Registers all 5 growth JSON-RPC request routes onto [registrar].
  void registerRoutes(ServiceRpcRegistrar registrar) {
    registrar.registerRequest(AcpMethods.reflect, onReflect);
    registrar.registerRequest(AcpMethods.growthStatus, onGrowthStatus);
    registrar.registerRequest(AcpMethods.growthTimeline, onGrowthTimeline);
    registrar.registerRequest(AcpMethods.growthRevert, onGrowthRevert);
    registrar.registerRequest(
      AcpMethods.skillPromoteShared,
      onSkillPromoteShared,
    );
  }

  /// Manually triggers a retrospective job; supports both live `sessionId` and offline `personaId` targeting.
  Future<Map<String, dynamic>> onReflect(Map<String, dynamic> params) async {
    final reader = WireJsonParamsReader.jsonRpc(params);
    final wait = reader.optionalBool('wait', defaultValue: true);
    final rawSessionId = reader.optionalNonEmptyString('sessionId');
    final rawPersonaId = reader.optionalNonEmptyString('personaId');

    if (rawSessionId == null && rawPersonaId != null) {
      final homeDir = await _resolveRequiredAgentHomeDir(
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
      for (final active in runtime.actorManager.activeSessions) {
        final activeHome = active.bootstrap.executionRoots.agentHomeDir;
        if (activeHome != null &&
            HostPathUtils.pathsEqual(activeHome, homeDir) &&
            active.lifecyclePolicy.executionCategory !=
                SessionExecutionCategory.autonomousTask &&
            active.sessionKey.personaId.toLowerCase() ==
                canonicalPersona.toLowerCase()) {
          activeSessionId = active.sessionId;
          break;
        }
      }

      final job = await coordinator.triggerReflectForPersona(
        agentHomeDir: homeDir,
        personaId: canonicalPersona,
        originSessionId: activeSessionId,
        wait: wait,
      );
      final wsRoot = RetroWorkspaceNaming.retroWorkspaceRoot(
        homeDir,
        job.jobId,
      );
      return _buildReflectResponse(job, wsRoot);
    }

    final session = await runtime.requireOrReloadManagedSession(params);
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

    final job = await coordinator.triggerReflectNow(
      agentHomeDir: roots.agentHomeDir!,
      personaId: roots.personaId ?? 'default',
      originSessionId: session.sessionId,
      wait: wait,
    );
    final wsRoot = RetroWorkspaceNaming.retroWorkspaceRoot(
      roots.agentHomeDir!,
      job.jobId,
    );
    return _buildReflectResponse(job, wsRoot);
  }

  Map<String, dynamic> _buildReflectResponse(
    BackgroundJobRecord job,
    String wsRoot,
  ) {
    final result = GrowthJobRecordCodec.resultOf(job);
    return <String, dynamic>{
      'jobId': job.jobId,
      'personaId': GrowthJobRecordCodec.personaIdOf(job),
      'status': job.status.wireValue,
      'action': result.action,
      'mutatedSkills': result.mutatedSkills,
      'journalAppended': result.journalAppended,
      'integratedChangeId': result.integratedChangeId,
      'conflictedChangeId': result.conflictedChangeId,
      'conflictedFiles': result.conflictedFiles,
      'noopReason': result.noopReason,
      'errorMessage': result.errorMessage,
      'workspaceCleanedUp': !Directory(wsRoot).existsSync(),
    };
  }

  /// Returns a non-destructive, lock-free real-time growth progress snapshot ([D-1410], [D-2510]).
  Future<Map<String, dynamic>> onGrowthStatus(
    Map<String, dynamic> params,
  ) async {
    final homeDir = await _resolveRequiredAgentHomeDir(
      params,
      missingReason: 'GROWTH_STATUS_REQUIRES_BOT_HOME',
    );
    final reader = WireJsonParamsReader.jsonRpc(params);
    final recentJobLimit = reader.optionalInt(
          'recentJobLimit',
          min: 1,
          max: 200,
        ) ??
        reader.optionalInt('limit', min: 1, max: 200) ??
        30;
    return coordinator.inspectGrowthStatus(
      homeDir,
      recentJobLimit: recentJobLimit,
    );
  }

  /// Returns non-destructive `[growth:*]` / `[genesis:*]` commit history and `conflict_pending` jobs.
  Future<Map<String, dynamic>> onGrowthTimeline(
    Map<String, dynamic> params,
  ) async {
    final reader = WireJsonParamsReader.jsonRpc(params);
    String? agentHomeDir;
    final sessionId = reader.optionalString(
      'sessionId',
      trim: true,
      rejectEmpty: true,
    );
    if (sessionId != null) {
      final session = await runtime.requireOrReloadManagedSession(
        <String, dynamic>{'sessionId': sessionId},
      );
      agentHomeDir = session.bootstrap.executionRoots.agentHomeDir;
    }

    agentHomeDir ??= reader.optionalString(
      'agentHomeDir',
      trim: true,
      rejectEmpty: true,
    );
    agentHomeDir ??= core.activeAgentHomeDir;

    if (agentHomeDir == null || agentHomeDir.trim().isEmpty) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'EINVAL: GROWTH_TIMELINE_REQUIRES_BOT_HOME: agentHomeDir or Bot sessionId is required.',
      );
    }

    final timeline = await coordinator.growthTimeline(agentHomeDir.trim());
    return timeline.toJson();
  }

  /// Safely reverts a `[growth:*]` commit (2-stage `jj revert --onto`) or discards a `conflict_pending` job.
  Future<Map<String, dynamic>> onGrowthRevert(
    Map<String, dynamic> params,
  ) async {
    final homeDir = await _resolveRequiredAgentHomeDir(
      params,
      missingReason: 'GROWTH_REVERT_REQUIRES_BOT_HOME',
    );
    final reader = WireJsonParamsReader.jsonRpc(params);
    final changeId = reader.optionalString('changeId');
    final jobId = reader.optionalString('jobId');
    final reason = reader.optionalString('reason');

    final driver = GrowthRevertDriver(
      lockRegistry: workspace.repoLockRegistry,
      jjExecutable: workspace.jjExecutable,
      clock: core.clock,
    );
    final res = await driver.revert(
      agentHomeDir: homeDir,
      changeId: changeId,
      jobId: jobId,
      reason: reason,
    );
    if (!res.ok) {
      throwGrowthSyscallRpcError(
        res.error!,
        redactor: redactor,
        mapEnoentToInvalidParams: true,
      );
    }

    final outcome = res.value!;
    final notice = outcome.kind == 'commit_reverted'
        ? 'Growth commit ${outcome.revertedChangeId} reverted (${outcome.revertCommitChangeId}).'
        : 'Discarded conflicted growth job ${outcome.discardedJobId}.';
    runtime.actorManager.reloadActiveSessionsForBotHome(
      homeDir,
      personaId: outcome.personaId,
      growthNotice: notice,
    );

    if (!core.isDisposed) {
      emitGrowthEvent(
        GrowthEvent(
          agentHomeDir: homeDir,
          personaId: outcome.personaId,
          jobId: outcome.discardedJobId ??
              'revert_${outcome.revertCommitChangeId ?? 'op'}',
          kind: 'growth_reverted',
          jjChangeId:
              outcome.revertCommitChangeId ?? outcome.discardedChangeId,
          contextId: 'growth:governance',
          runPhase: 'retrospective',
        ),
      );
    }

    return outcome.toJson();
  }

  /// Validates and promotes a `verified`/`core` personal skill into `<agentHomeDir>/shared/skills/`.
  Future<Map<String, dynamic>> onSkillPromoteShared(
    Map<String, dynamic> params,
  ) async {
    final homeDir = await _resolveRequiredAgentHomeDir(
      params,
      missingReason: 'SKILL_PROMOTE_REQUIRES_BOT_HOME',
    );
    final reader = WireJsonParamsReader.jsonRpc(params);
    final personaId = reader.requireString('personaId');
    final skillName = reader.requireString('skillName');

    final promoter = SharedSkillPromoter(
      lockRegistry: workspace.repoLockRegistry,
      jjExecutable: workspace.jjExecutable,
      clock: core.clock,
    );
    final res = await promoter.promoteShared(
      agentHomeDir: homeDir,
      personaId: personaId,
      skillName: skillName,
    );
    if (!res.ok) {
      throwGrowthSyscallRpcError(
        res.error!,
        redactor: redactor,
        mapEnoentToInvalidParams: true,
      );
    }

    final outcome = res.value!;
    runtime.actorManager.reloadActiveSessionsForBotHome(
      homeDir,
      personaId: 'shared',
      growthNotice:
          'Shared skill "${outcome.skillName}" promoted from @${outcome.personaId}.',
    );

    if (!core.isDisposed) {
      emitGrowthEvent(
        GrowthEvent(
          agentHomeDir: homeDir,
          personaId: 'shared',
          jobId: 'promote_${outcome.skillName}',
          kind: 'skill_promoted_shared',
          skills: <String>[outcome.skillName],
          jjChangeId: outcome.jjChangeId,
          contextId: 'growth:governance',
          runPhase: 'retrospective',
        ),
      );
    }

    return outcome.toJson();
  }

  Future<String> _resolveRequiredAgentHomeDir(
    Map<String, dynamic> params, {
    required String missingReason,
  }) async {
    final resolved = await workspace.resolveOptionalAgentHomeDir(params);
    if (resolved == null || resolved.trim().isEmpty) {
      throw JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'EINVAL: $missingReason: agentHomeDir or Bot Home session is required.',
        data: <String, dynamic>{
          'code': 'EINVAL',
          'reason': missingReason,
        },
      );
    }
    return resolved.trim();
  }
}
