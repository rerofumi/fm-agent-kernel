import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../actor_session_manager.dart';
import '../kernel_bootstrap.dart';
import 'turn_trajectory_collector.dart';

/// Maps between live [ManagedActorSession] instances and persistent
/// [SessionSnapshot] records, and validates workspace health on resume ([D-817], [D-1918]).
class SessionSnapshotMapper {
  const SessionSnapshotMapper({
    required this.clock,
  });

  final DateTime Function() clock;

  /// Builds a complete [SessionSnapshot] from [session], unifying normal
  /// turn-boundary persistence and isolated card-bound snapshot capture.
  SessionSnapshot buildSnapshotFromSession(
    ManagedActorSession session, {
    SessionKey? overrideKey,
    ExecutionRoots? overrideExecutionRoots,
    String? overrideWorkspaceName,
    String? overrideWorkspaceRoot,
    JjTxContext? overrideJjTxContext,
    SessionSuspendState? overrideSuspendState,
  }) {
    final b = session.bootstrap;
    final effectiveWsName = overrideWorkspaceName != null
        ? (overrideWorkspaceName.trim().isNotEmpty
            ? overrideWorkspaceName.trim()
            : 'default')
        : (b.pcb.jjWorkspaceName ?? 'default');
    final effectiveWsRoot = overrideWorkspaceRoot != null
        ? p.normalize(p.absolute(overrideWorkspaceRoot))
        : (b.pcb.jjWorkspaceRoot ?? b.workspaceHostRoot);

    final header = SessionSnapshotHeader(
      savedAtUtc: clock().toUtc().toIso8601String(),
      sessionId: session.sessionId,
      sessionUuid: session.sessionUuid,
      sessionKey: overrideKey ?? session.sessionKey,
      modeId: session.modeId,
      executionRoots: overrideExecutionRoots ?? b.executionRoots,
      workspaceBinding: SessionWorkspaceBinding(
        jjWorkspaceName: effectiveWsName,
        jjWorkspaceRoot: effectiveWsRoot,
      ),
      jjTxContext: overrideJjTxContext ?? b.pcb.jjContext,
      counters: SessionSnapshotCounters(
        leadTurnCounter: b.leadAgent.turnCounter,
        canonicalCallSeq: b.leadAgent.canonicalCallSeq,
        memoryCurrentTurnNumber: b.pcb.memory.currentTurnNumber,
        pageNextHistorySeq: b.pcb.memory.pageTable.nextHistorySeq,
        pageNextSwapSeq: b.pcb.memory.pageTable.nextSwapSeq,
        swappedDirtyPagesTotal: b.pcb.memory.pageTable.swappedDirtyPagesTotal,
        syscallGateSeqCounter: b.syscallGate.seqCounter,
      ),
      modelState: SessionModelState(
        sessionSelectedModel: b.modelResolver.sessionSelectedModel,
        cliExplicitModel: b.modelResolver.cliExplicitModel,
        sessionSelectedReasoningEffort:
            b.reasoningEffortResolver.sessionSelectedReasoningEffort?.wireValue,
        cliExplicitReasoningEffort:
            b.reasoningEffortResolver.cliExplicitReasoningEffort?.wireValue,
      ),
      quotaUsage: b.pcb.quotaUsage,
      suspendState: overrideSuspendState ?? session.suspendState,
      pendingGrowthNotices: b.pendingGrowthNotices,
    );

    return SessionSnapshot(
      header: header,
      turns: b.pcb.memory.historySegment.turns,
      pages: b.pcb.memory.pageTable.pages,
    );
  }

  /// Validates that [workspaceRoot] exists (and is a valid `.jj` repository when
  /// [requireJjWorkspace] is `true`) before resuming or materializing a snapshot.
  SyscallError? validateResumeWorkspace(
    String workspaceRoot, {
    required bool requireJjWorkspace,
  }) {
    final dir = Directory(workspaceRoot);
    if (!dir.existsSync()) {
      return SyscallError(
        code: SyscallErrorCode.enoent,
        reason: 'WORKSPACE_MISSING_ON_RESUME',
        message:
            'Workspace directory "$workspaceRoot" no longer exists on disk.',
        recoverable: false,
      );
    }
    if (requireJjWorkspace) {
      final jjDir = Directory(p.join(workspaceRoot, '.jj'));
      if (!jjDir.existsSync()) {
        return SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'WORKSPACE_MISSING_ON_RESUME',
          message:
              'Workspace "$workspaceRoot" is missing its .jj metadata directory.',
          recoverable: false,
        );
      }
      try {
        const JjRepositoryIdentityResolver().resolve(workspaceRoot);
      } on Object catch (e) {
        return SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'WORKSPACE_MISSING_ON_RESUME',
          message:
              'Workspace "$workspaceRoot" has a corrupted or missing .jj/repo store: $e',
          recoverable: false,
        );
      }
    }
    return null;
  }

  /// Reconstructs a live [ManagedActorSession] from a persisted [SessionSnapshot],
  /// restoring all 7 monotonic counters, `PageTable`, `JjTxContext`, `QuotaConsumption`,
  /// session-selected model/reasoning effort, and pending growth notices ([D-817] §5.3).
  Future<SyscallResult<ManagedActorSession>> materializeFromSnapshot({
    required SessionSnapshot snapshot,
    required bool requireJjWorkspace,
    required JjRepositoryLockRegistry repoLockRegistry,
    required ProviderExecutionQueue providerQueue,
    required Duration snapshotIdleReloadThreshold,
    required String jjExecutable,
    required KernelBootstrapConfig Function(KernelBootstrapConfig baseConfig)
        applyCustomizeConfig,
    ActorBootstrapFactory? bootstrapFactory,
  }) async {
    final header = snapshot.header;
    final wsErr = validateResumeWorkspace(
      header.workspaceBinding.jjWorkspaceRoot,
      requireJjWorkspace: requireJjWorkspace,
    );
    if (wsErr != null) {
      return SyscallResult<ManagedActorSession>.failure(wsErr);
    }

    final collector = TrajectoryCollectorHook();
    final isGroupChat = header.sessionKey.contextId == 'chat:group';
    final baseConfig = KernelBootstrapConfig(
      workspaceHostRoot: header.workspaceBinding.jjWorkspaceRoot,
      agentHomeDir: header.executionRoots.agentHomeDir,
      personaId: header.executionRoots.personaId,
      executionRoots: header.executionRoots,
      sessionId: header.sessionId,
      sessionUuid: header.sessionUuid,
      // Do not restore `header.modelState.cliExplicitModel` into `startupModel`:
      // CLI `--model` is a process-level override for the current launch, not sticky
      // per-session state.
      repoLockRegistry: repoLockRegistry,
      providerExecutionQueue: providerQueue,
      clock: clock,
      contextReloadIdleThreshold: snapshotIdleReloadThreshold,
      hooks: <SyscallHook>[collector],
      jjExecutable: jjExecutable,
      isGroupChatSession: isGroupChat,
      sessionContextIdProvider: () => header.sessionKey.contextId,
    );
    final effectiveConfig = applyCustomizeConfig(baseConfig);
    final effectiveHooks = effectiveConfig.hooks.contains(collector)
        ? effectiveConfig.hooks
        : <SyscallHook>[collector, ...effectiveConfig.hooks];
    final finalConfig = effectiveConfig.copyWith(hooks: effectiveHooks);

    final KernelBootstrap bootstrap;
    try {
      bootstrap = (bootstrapFactory ?? KernelBootstrap.create)(finalConfig);
    } on KernelBootstrapException catch (e) {
      return SyscallResult<ManagedActorSession>.failure(e.error);
    }

    // Restore session-selected model and reasoning effort if any ([D-1007]).
    if (header.modelState.sessionSelectedModel != null) {
      bootstrap.modelResolver.setSessionModel(
        header.modelState.sessionSelectedModel!,
      );
    }
    if (header.modelState.sessionSelectedReasoningEffort != null) {
      bootstrap.reasoningEffortResolver.setSessionReasoningEffort(
        header.modelState.sessionSelectedReasoningEffort!,
      );
    }

    // Restore Segment 1 turns, PageTable entries, and 4 memory/page counters ([D-817] §5.3).
    bootstrap.pcb.memory.restoreFromSnapshot(
      currentTurnNumber: header.counters.memoryCurrentTurnNumber,
      turns: snapshot.turns,
      historyPages: snapshot.pages,
      nextHistorySeq: header.counters.pageNextHistorySeq,
      nextSwapSeq: header.counters.pageNextSwapSeq,
      swappedDirtyPagesTotal: header.counters.swappedDirtyPagesTotal,
    );

    // Restore remaining 3 monotonic counters (`leadTurnCounter`, `canonicalCallSeq`, `syscallGateSeqCounter`).
    bootstrap.leadAgent.restoreCounters(
      turnCounter: header.counters.leadTurnCounter,
      canonicalCallSeq: header.counters.canonicalCallSeq,
    );
    bootstrap.syscallGate.restoreSeqCounter(
      header.counters.syscallGateSeqCounter,
    );

    // Restore workspace binding, JjTxContext, and cumulative QuotaConsumption.
    final restoredWsName = header.workspaceBinding.jjWorkspaceName.trim();
    final hasIsolatedSnapWs =
        restoredWsName.isNotEmpty && restoredWsName != 'default';
    if (hasIsolatedSnapWs) {
      bootstrap.pcb.jjWorkspaceName = restoredWsName;
      bootstrap.pcb.jjWorkspaceRoot =
          p.normalize(p.absolute(header.workspaceBinding.jjWorkspaceRoot));
    } else if (!bootstrap.pcb.hasIsolatedJjWorkspace) {
      bootstrap.pcb.jjWorkspaceName =
          restoredWsName.isEmpty ? null : restoredWsName;
      bootstrap.pcb.jjWorkspaceRoot = null;
    }
    bootstrap.pcb.jjContext.restoreFromJson(header.jjTxContext.toJson());
    bootstrap.pcb.quotaUsage.restoreFromJson(header.quotaUsage.toJson());

    // Restore pending growth notices.
    for (final notice in header.pendingGrowthNotices) {
      bootstrap.markPendingContextUpdates(growthNotice: notice);
    }

    final session = ManagedActorSession(
      sessionId: header.sessionId,
      sessionUuid: header.sessionUuid,
      sessionKey: header.sessionKey,
      bootstrap: bootstrap,
      trajectoryCollector: collector,
      lastActiveAt: clock().toUtc(),
      modeId: header.modeId,
      suspendState: header.suspendState,
    );
    return SyscallResult<ManagedActorSession>.success(session);
  }
}
