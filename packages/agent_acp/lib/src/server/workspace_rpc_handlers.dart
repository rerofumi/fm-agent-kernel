import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:path/path.dart' as p;

import 'acp_rpc_params.dart';
import 'acp_rpc_router.dart';

/// Handles dynamic workspace browsing and live `cwd`/`botHome` switching RPCs ([D-1411], [D-1921]).
///
/// Covers: `_fm_agent_os/workspace_browse` and `_fm_agent_os/workspace_switch`.
class WorkspaceRpcHandlers implements AcpRpcModule {
  const WorkspaceRpcHandlers(this.host);

  final AcpServerHost host;

  @override
  void registerRoutes(AcpRpcRouter router) {
    router.registerRequest(AcpMethods.workspaceBrowse, onWorkspaceBrowse);
    router.registerRequest(AcpMethods.workspaceSwitch, onWorkspaceSwitch);
  }

  /// Lists immediate subdirectories of [path] (or `__roots__` for Windows drives)
  /// without following symlinks ([D-1409], [D-1411]).
  Future<Map<String, dynamic>> onWorkspaceBrowse(
    Map<String, dynamic> params,
  ) async {
    final reader = AcpRpcParams(params);
    final rawPath = reader.optionalString('path', trim: true);
    final maxEntries = reader.optionalInt(
      'maxEntries',
      min: 1,
      max: 2000,
      defaultValue: WorkspaceDirectoryBrowser.defaultMaxEntries,
    )!;

    final res = WorkspaceDirectoryBrowser.browse(
      directoryPath: rawPath,
      fallbackCurrentDir: host.activeWorkspaceCwd ?? host.activeAgentHomeDir,
      maxEntries: maxEntries,
    );
    if (!res.ok) {
      throwSyscallRpcError(
        res.error!,
        mapEnoentToInvalidParams: true,
      );
    }

    final val = res.value!;
    return <String, dynamic>{
      ...val.toJson(),
      'isJjRepo': val.currentIsJjRepo,
    };
  }

  /// Dynamically switches the active project `cwd` and/or `agentHomeDir` without restarting
  /// the daemon, preserving running `card:*` sessions and portable chat history ([D-1409], [D-1411]).
  Future<Map<String, dynamic>> onWorkspaceSwitch(
    Map<String, dynamic> params,
  ) async {
    final reader = AcpRpcParams(params);
    final rawCwd = reader.optionalNonEmptyString('cwd');
    final hasAgentHomeKey = params.containsKey('agentHomeDir');
    final rawAgentHome = hasAgentHomeKey
        ? reader.optionalString('agentHomeDir', trim: true)
        : null;
    final explicitDetach = reader.optionalBool(
      'detachBotHome',
      defaultValue: false,
    );
    final detachBotHome = explicitDetach ||
        (hasAgentHomeKey && (rawAgentHome == null || rawAgentHome.isEmpty));
    final initJjIfMissing = reader.optionalBool(
      'initJjIfMissing',
      defaultValue: false,
    );
    final cancelActiveChat = reader.optionalBool(
      'cancelActiveChat',
      defaultValue: true,
    );
    final primarySessionId = reader.optionalNonEmptyString('primarySessionId');
    final targetPersonaId = reader.optionalNonEmptyString('targetPersonaId');

    final String? resolvedHome;
    if (detachBotHome) {
      resolvedHome = null;
    } else if (rawAgentHome != null && rawAgentHome.isNotEmpty) {
      resolvedHome = p.normalize(p.absolute(rawAgentHome));
    } else {
      resolvedHome = host.activeAgentHomeDir;
    }

    final String? resolvedCwd = rawCwd != null
        ? p.normalize(p.absolute(rawCwd))
        : (host.activeWorkspaceCwd ?? resolvedHome);

    if (resolvedCwd == null || resolvedCwd.trim().isEmpty) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'EINVAL: INVALID_WORKSPACE_PATH: cwd or active workspace is required.',
        data: <String, dynamic>{
          'code': 'EINVAL',
          'reason': 'INVALID_WORKSPACE_PATH',
        },
      );
    }

    // 1. Pre-validate Bot Home detach guard (zero side effects on failure).
    final previousHome = host.activeAgentHomeDir;
    var hasActiveBotJobs = false;
    if (detachBotHome && previousHome != null) {
      // Mounted Ring 1 services veto the detach before any state change
      // ([D-2010] §6.3/§6.6); core group-chat / job checks below still apply.
      for (final service in host.mountedServices) {
        if (await service.hasActiveBotHomeJobs(
          previousHome,
          activeWorkspaceCwd: host.activeWorkspaceCwd,
        )) {
          hasActiveBotJobs = true;
          break;
        }
      }
      if (!hasActiveBotJobs &&
          host.groupChatOrchestrator.isDiscussionActive(previousHome)) {
        hasActiveBotJobs = true;
      }
      if (!hasActiveBotJobs) {
        final counts =
            await host.jobScheduler.statusCountsForAgentHome(previousHome);
        if ((counts['running'] ?? 0) > 0 || (counts['pending'] ?? 0) > 0) {
          hasActiveBotJobs = true;
        }
      }
      if (hasActiveBotJobs) {
        throwSyscallRpcError(
          const SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'BOT_JOBS_ACTIVE',
            message:
                'Cannot detach Bot Home while cards, group discussions, or retrospective jobs are active.',
            recoverable: true,
          ),
        );
      }
    }

    // 2. Pre-validate target cwd & optional agentHomeDir BEFORE mutating any state.
    final cwdErr = await _validateAndMaybeInitJjDir(
      resolvedCwd,
      initJjIfMissing: initJjIfMissing,
      notFoundReason: 'WORKSPACE_NOT_FOUND',
      label: 'Workspace',
    );
    if (cwdErr != null) {
      throwSyscallRpcError(cwdErr, mapEnoentToInvalidParams: true);
    }

    if (resolvedHome != null) {
      final homeErr = await _validateAndMaybeInitJjDir(
        resolvedHome,
        initJjIfMissing: false,
        notFoundReason: 'BOT_HOME_NOT_FOUND',
        label: 'Bot Home',
      );
      if (homeErr != null) {
        throwSyscallRpcError(homeErr, mapEnoentToInvalidParams: true);
      }
    }

    // 3. Reload scope ModelPolicy and obtain/update BoardCoordinator & SharedBoardCoordinator.
    host.resolvePolicyForBoardScope(
      agentHomeDir: resolvedHome,
      cwd: resolvedCwd,
    );

    // Mounted Ring 1 services prepare/abort the switch (e.g. Kanban
    // restores its coordinator for the new scope; [D-2010] §6.1/§6.6).
    // A non-null error aborts fail-closed before any session rebind.
    for (final service in host.mountedServices) {
      final switchErr = await service.onBeforeWorkspaceSwitch(
        newCwd: resolvedCwd,
        newAgentHomeDir: resolvedHome,
        detachBotHome: detachBotHome,
      );
      if (switchErr != null) {
        throwSyscallRpcError(switchErr, mapEnoentToInvalidParams: true);
      }
    }

    final sharedCoordinator = resolvedHome != null
        ? host.getOrCreateSharedBoardCoordinator(resolvedHome)
        : null;

    // 4. Rebind chat sessions cleanly while keeping running `card:*` sessions untouched.
    final rebindRes = await host.actorManager.rebindChatSessionsWorkspace(
      newCwd: resolvedCwd,
      newAgentHomeDir: resolvedHome,
      detachBotHome: detachBotHome,
      initJjIfMissing: false,
      cancelActiveChat: cancelActiveChat,
      primarySessionId: primarySessionId,
      targetPersonaId: targetPersonaId,
      newSharedBoardCoordinator: sharedCoordinator,
      hasActiveBotJobsCheck: () => hasActiveBotJobs,
    );
    if (!rebindRes.ok) {
      throwSyscallRpcError(
        rebindRes.error!,
        mapEnoentToInvalidParams: true,
      );
    }
    final rebound = rebindRes.value!;

    // Remove evicted idle non-primary chat entries from AcpServer._sessions so
    // subsequent access lazily opens them under the new workspace scope.
    for (final evictedId in rebound.evictedIdleSessionIds) {
      await host.removeSessionEntry(evictedId);
    }

    // Commit active scope on AcpServer only after rebind succeeds.
    host.setActiveWorkspaceScope(
      cwd: resolvedCwd,
      agentHomeDir: resolvedHome,
      detachBotHome: detachBotHome,
    );

    // 5. Inspect new cwd Jujutsu change/op IDs non-destructively.
    String jjChangeId = '';
    String jjOpId = '';
    final reboundPrimary = rebound.reboundPrimarySession;
    if (reboundPrimary != null) {
      final audit = await reboundPrimary.bootstrap.jjDriver.getAuditInfo();
      jjChangeId = audit.jjChangeId ?? '';
      jjOpId = audit.jjOpId ?? '';
    } else {
      final jjInfo = await _readJjAuditSafe(resolvedCwd);
      jjChangeId = jjInfo.changeId;
      jjOpId = jjInfo.opId;
    }

    final botMode = resolvedHome != null;
    final String mode;
    if (!botMode) {
      mode = 'mode_a';
    } else if (!acpPathsEqual(resolvedCwd, resolvedHome)) {
      mode = 'mode_c';
    } else {
      mode = 'mode_b';
    }
    final needsBootstrap = botMode &&
        !File(p.join(resolvedHome, 'SOUL.md')).existsSync();
    final timestampUtc =
        (host.config.clock ?? DateTime.now)().toUtc().toIso8601String();

    host.emitWorkspaceEventNotification(<String, dynamic>{
      'cwd': resolvedCwd,
      'agentHomeDir': resolvedHome,
      'botMode': botMode,
      'mode': mode,
      'needsBootstrap': needsBootstrap,
      'jjChangeId': jjChangeId,
      'jjOpId': jjOpId,
      'timestampUtc': timestampUtc,
    });

    var activeCardRuns = 0;
    for (final service in host.mountedServices) {
      final boardStatus = service.contributeStatus()['board'];
      if (boardStatus is Map) {
        activeCardRuns += (boardStatus['activeCardRuns'] as num?)?.toInt() ?? 0;
      }
    }
    final activeCardRunsPreserved = activeCardRuns >
            rebound.preservedCardSessionIds.length
        ? activeCardRuns
        : rebound.preservedCardSessionIds.length;

    return <String, dynamic>{
      'ok': true,
      'cwd': resolvedCwd,
      'agentHomeDir': resolvedHome,
      'botMode': botMode,
      'mode': mode,
      'needsBootstrap': needsBootstrap,
      'jjChangeId': jjChangeId,
      'jjOpId': jjOpId,
      'reboundChatSessionCount': reboundPrimary != null ? 1 : 0,
      'evictedIdleSessionCount': rebound.evictedIdleSessionIds.length,
      'purgedCleanPageCount': rebound.purgedCleanPageCount,
      'activeCardRunsPreserved': activeCardRunsPreserved,
    };
  }

  Future<SyscallError?> _validateAndMaybeInitJjDir(
    String normalizedDir, {
    required bool initJjIfMissing,
    required String notFoundReason,
    required String label,
  }) async {
    final entityType = FileSystemEntity.typeSync(normalizedDir);
    if (entityType == FileSystemEntityType.notFound) {
      return SyscallError(
        code: SyscallErrorCode.enoent,
        reason: notFoundReason,
        message: '$label directory "$normalizedDir" does not exist.',
        recoverable: true,
      );
    }
    if (entityType != FileSystemEntityType.directory) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'NOT_A_DIRECTORY',
        message: '$label path "$normalizedDir" is not a directory.',
        recoverable: true,
      );
    }

    final jjDir = Directory(p.join(normalizedDir, '.jj'));
    if (!jjDir.existsSync() && initJjIfMissing) {
      final runner = JjCliRunner(
        jjExecutable: host.config.jjExecutable,
        defaultWorkingDirectory: normalizedDir,
      );
      final initRes = await runner.gitInitColocated(
        workingDirectory: normalizedDir,
      );
      if (!initRes.ok) {
        return SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'JJ_INIT_FAILED',
          message:
              'Failed to initialize colocated jj repository at "$normalizedDir": ${initRes.error?.message}',
          recoverable: true,
        );
      }
    }

    if (!jjDir.existsSync()) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'NOT_A_JJ_REPO',
        message:
            '$label directory "$normalizedDir" is not a Jujutsu (.jj) repository.',
        recoverable: true,
      );
    }
    try {
      const JjRepositoryIdentityResolver().resolve(normalizedDir);
    } on Object catch (e) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'NOT_A_JJ_REPO',
        message:
            '$label directory "$normalizedDir" is not a valid Jujutsu (.jj) repository: $e',
        recoverable: true,
      );
    }
    return null;
  }

  Future<({String changeId, String opId})> _readJjAuditSafe(
    String workspaceDir,
  ) async {
    try {
      final driver = JjDriver.forWorkspace(
        workspaceDir,
        jjExecutable: host.config.jjExecutable,
        lockRegistry: host.repoLockRegistry,
      );
      final audit = await driver.getAuditInfo();
      return (changeId: audit.jjChangeId ?? '', opId: audit.jjOpId ?? '');
    } on Object {
      return (changeId: '', opId: '');
    }
  }
}
