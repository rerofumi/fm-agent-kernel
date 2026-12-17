import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../actor_session_manager.dart';
import '../background_job_scheduler.dart';
import '../board/board_coordinator.dart';
import '../shared_board/shared_board_coordinator.dart';
import '../kernel_bootstrap.dart';
import '../trajectory_distiller.dart';

/// Cleanly re-bootstraps chat sessions for a dynamic `cwd` / `botHome` switch while
/// preserving portable conversation turns (purging stale old-repo `/workspace/...` Clean Pages)
/// and leaving all running `card:*` sessions untouched on their isolated `card.workspaceRoot`
/// ([D-1409], [D-1918]).
class ChatWorkspaceRebindService {
  const ChatWorkspaceRebindService({
    required this.providerQueue,
    required this.repoLockRegistry,
    required this.jobScheduler,
    required this.clock,
    required this.snapshotIdleReloadThreshold,
    required this.jjExecutable,
    this.bootstrapFactory,
  });

  final ProviderExecutionQueue providerQueue;
  final JjRepositoryLockRegistry repoLockRegistry;
  final BackgroundJobScheduler jobScheduler;
  final DateTime Function() clock;
  final Duration snapshotIdleReloadThreshold;
  final String jjExecutable;
  final ActorBootstrapFactory? bootstrapFactory;

  Future<SyscallResult<RebindChatWorkspaceResult>> rebind({
    required String newCwd,
    String? newAgentHomeDir,
    bool detachBotHome = false,
    bool initJjIfMissing = false,
    bool cancelActiveChat = false,
    String? primarySessionId,
    String? targetPersonaId,
    BoardCoordinator? newBoardCoordinator,
    SharedBoardCoordinator? newSharedBoardCoordinator,
    bool Function()? hasActiveBotJobsCheck,
    required List<ManagedActorSession> Function() getActiveSessions,
    required ManagedActorSession? Function(String sessionId) getActiveById,
    required bool Function(String sessionId, [String reason]) cancelPrompt,
    required Future<String> Function(ManagedActorSession session)
        saveSessionSnapshot,
    required void Function(ManagedActorSession session) registerActive,
    required void Function(ManagedActorSession session) unregisterActive,
    required void Function(String sessionId, String stateRootDir)
        recordEvictedStateRoot,
    required KernelBootstrapConfig Function(KernelBootstrapConfig baseConfig)
        applyCustomizeConfig,
    ActorSessionMaterializedCallback? onSessionMaterialized,
  }) async {
    // 1. Pre-validate detach guard (zero side effects on failure).
    if (detachBotHome && (hasActiveBotJobsCheck?.call() ?? false)) {
      return const SyscallResult<RebindChatWorkspaceResult>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'BOT_JOBS_ACTIVE',
          message:
              'Cannot detach Bot Home while cards, group discussions, or retrospective jobs are active.',
          recoverable: true,
        ),
      );
    }

    // 2. Validate newCwd directory existence, optional jj init, and .jj repository identity.
    final rawCwd = newCwd.trim();
    if (rawCwd.isEmpty) {
      return const SyscallResult<RebindChatWorkspaceResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_WORKSPACE_PATH',
          message: 'Target workspace path must be non-empty.',
          recoverable: true,
        ),
      );
    }
    final normalizedCwd = p.normalize(p.absolute(rawCwd));
    final cwdType = FileSystemEntity.typeSync(normalizedCwd);
    if (cwdType == FileSystemEntityType.notFound) {
      return SyscallResult<RebindChatWorkspaceResult>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'WORKSPACE_NOT_FOUND',
          message: 'Workspace directory "$normalizedCwd" does not exist.',
          recoverable: true,
        ),
      );
    }
    if (cwdType != FileSystemEntityType.directory) {
      return SyscallResult<RebindChatWorkspaceResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'NOT_A_DIRECTORY',
          message: 'Path "$normalizedCwd" is not a directory.',
          recoverable: true,
        ),
      );
    }

    final jjDir = Directory(p.join(normalizedCwd, '.jj'));
    if (!jjDir.existsSync() && initJjIfMissing) {
      final runner = JjCliRunner(
        jjExecutable: jjExecutable,
        defaultWorkingDirectory: normalizedCwd,
      );
      final initRes = await runner.gitInitColocated(
        workingDirectory: normalizedCwd,
      );
      if (!initRes.ok) {
        return SyscallResult<RebindChatWorkspaceResult>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'JJ_INIT_FAILED',
            message:
                'Failed to initialize colocated jj repository at "$normalizedCwd": ${initRes.error?.message}',
            recoverable: true,
          ),
        );
      }
    }

    if (!jjDir.existsSync()) {
      return SyscallResult<RebindChatWorkspaceResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'NOT_A_JJ_REPO',
          message:
              'Directory "$normalizedCwd" is not a Jujutsu (.jj) repository.',
          recoverable: true,
        ),
      );
    }
    try {
      const JjRepositoryIdentityResolver().resolve(normalizedCwd);
    } on Object catch (e) {
      return SyscallResult<RebindChatWorkspaceResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'NOT_A_JJ_REPO',
          message:
              'Directory "$normalizedCwd" is not a valid Jujutsu (.jj) repository: $e',
          recoverable: true,
        ),
      );
    }

    // 3. Validate optional newAgentHomeDir when not detaching.
    final String? effectiveBotHome;
    if (detachBotHome) {
      effectiveBotHome = null;
    } else if (newAgentHomeDir != null && newAgentHomeDir.trim().isNotEmpty) {
      final normHome = p.normalize(p.absolute(newAgentHomeDir.trim()));
      final homeType = FileSystemEntity.typeSync(normHome);
      if (homeType == FileSystemEntityType.notFound) {
        return SyscallResult<RebindChatWorkspaceResult>.failure(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'BOT_HOME_NOT_FOUND',
            message: 'Bot Home directory "$normHome" does not exist.',
            recoverable: true,
          ),
        );
      }
      if (homeType != FileSystemEntityType.directory) {
        return SyscallResult<RebindChatWorkspaceResult>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'NOT_A_DIRECTORY',
            message: 'Bot Home path "$normHome" is not a directory.',
            recoverable: true,
          ),
        );
      }
      if (!Directory(p.join(normHome, '.jj')).existsSync()) {
        return SyscallResult<RebindChatWorkspaceResult>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'NOT_A_JJ_REPO',
            message: 'Bot Home "$normHome" is not a Jujutsu (.jj) repository.',
            recoverable: true,
          ),
        );
      }
      effectiveBotHome = normHome;
    } else {
      effectiveBotHome = null;
    }

    // 4. Separate preserved sessions (untouched) from chat sessions.
    // Generic criterion ([D-2007]): `lifecyclePolicy.preserveOnWorkspaceSwitch`.
    // Legacy `isCardBoundSession` is retained for migration compatibility
    // (sessions without a resolver policy); removal is WP-3A.
    final cardSessions = <ManagedActorSession>[];
    final chatSessions = <ManagedActorSession>[];
    for (final session in getActiveSessions()) {
      if (session.isCardBoundSession ||
          session.lifecyclePolicy.preserveOnWorkspaceSwitch) {
        cardSessions.add(session);
      } else {
        chatSessions.add(session);
      }
    }

    // 5. Inspect active non-card chat sessions; fail with 409/ECONFLICT or cooperatively cancel.
    final activeChats =
        chatSessions.where((s) => s.isPromptActive).toList(growable: false);
    if (activeChats.isNotEmpty) {
      if (!cancelActiveChat) {
        return const SyscallResult<RebindChatWorkspaceResult>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'CHAT_PROMPT_ACTIVE',
            message:
                'A chat prompt is currently running. Cancel it or pass cancelActiveChat: true before switching workspace.',
            recoverable: true,
          ),
        );
      }
      final waitFutures = <Future<void>>[];
      for (final s in activeChats) {
        final completion = s.activeTurnCompletion;
        cancelPrompt(s.sessionId, 'workspace_switch');
        if (completion != null && !completion.isCompleted) {
          waitFutures.add(completion.future);
        }
      }
      if (waitFutures.isNotEmpty) {
        await Future.wait<void>(waitFutures);
      }
    }

    // 6. Identify primary chat session to carry forward and idle non-primary chat sessions to evict.
    ManagedActorSession? primarySession;
    if (primarySessionId != null && primarySessionId.trim().isNotEmpty) {
      final candidate = getActiveById(primarySessionId.trim());
      if (candidate != null &&
          !candidate.isCardBoundSession &&
          !candidate.lifecyclePolicy.preserveOnWorkspaceSwitch) {
        primarySession = candidate;
      }
    }
    primarySession ??= chatSessions.isNotEmpty ? chatSessions.first : null;

    final evictedIdleIds = <String>[];
    for (final s in chatSessions) {
      if (identical(s, primarySession)) {
        continue;
      }
      if (s.bootstrap.executionRoots.isBotMode || s.isSuspended) {
        try {
          await saveSessionSnapshot(s);
        } catch (_) {
          // Best-effort persistence for idle chat session eviction.
        }
      }
      await jobScheduler.onSessionEndedOrEvicted(s.sessionId);
      unregisterActive(s);
      recordEvictedStateRoot(s.sessionId, s.stateRootDir);
      await s.bootstrap.dispose();
      evictedIdleIds.add(s.sessionId);
    }

    if (primarySession == null) {
      return SyscallResult<RebindChatWorkspaceResult>.success(
        RebindChatWorkspaceResult(
          cwd: normalizedCwd,
          agentHomeDir: effectiveBotHome,
          reboundPrimarySession: null,
          evictedIdleSessionIds: evictedIdleIds,
          purgedCleanPageCount: 0,
          preservedSessionIds:
              cardSessions.map((c) => c.sessionId).toList(growable: false),
        ),
      );
    }

    // 7. Extract portable conversation history (purging old-repo `/workspace/...` Clean Pages),
    //    monotonic counters, and session-selected model/reasoning effort.
    final oldBootstrap = primarySession.bootstrap;
    final portableTurns = List<CanonicalTurn>.from(
      oldBootstrap.pcb.memory.historySegment.turns,
    );

    final keptPages = <ContextPage>[];
    var purgedCleanPages = 0;
    for (final page in oldBootstrap.pcb.memory.pageTable.pages) {
      if (page.segmentIndex == 0) {
        continue;
      }
      final source = page.cleanSource;
      final isOldWorkspaceCleanPage = page.isClean &&
          source != null &&
          (source.sourceKind == CleanSourceKind.workspaceFile ||
              source.sourceKind == CleanSourceKind.vcsSnapshot ||
              (source.virtualPath?.startsWith('/workspace') ?? false));
      if (isOldWorkspaceCleanPage) {
        purgedCleanPages += 1;
        continue;
      }
      keptPages.add(ContextPage.fromJson(page.toJson()));
    }

    final savedTurnCounter = oldBootstrap.leadAgent.turnCounter;
    final savedCanonicalCallSeq = oldBootstrap.leadAgent.canonicalCallSeq;
    final savedMemoryTurnNumber = oldBootstrap.pcb.memory.currentTurnNumber;
    final savedNextHistorySeq = oldBootstrap.pcb.memory.pageTable.nextHistorySeq;
    final savedNextSwapSeq = oldBootstrap.pcb.memory.pageTable.nextSwapSeq;
    final savedSwappedDirtyTotal =
        oldBootstrap.pcb.memory.pageTable.swappedDirtyPagesTotal;
    final savedGateSeqCounter = oldBootstrap.syscallGate.seqCounter;
    final savedSelectedModel = oldBootstrap.modelResolver.sessionSelectedModel;
    final savedSelectedEffort = oldBootstrap
        .reasoningEffortResolver.sessionSelectedReasoningEffort?.wireValue;
    final savedModeId = primarySession.modeId;
    final savedSessionId = primarySession.sessionId;
    final savedSessionUuid = primarySession.sessionUuid;

    final String effectivePersonaId;
    final SessionKey nextSessionKey;
    if (effectiveBotHome != null) {
      final candidatePersona =
          (targetPersonaId != null && targetPersonaId.trim().isNotEmpty)
              ? targetPersonaId.trim()
              : (primarySession.sessionKey.personaId == 'mode_a'
                  ? 'default'
                  : primarySession.sessionKey.personaId);
      effectivePersonaId = candidatePersona;
      final oldCtx = primarySession.sessionKey.contextId;
      final nextCtx = oldCtx == 'chat:direct:mode_a'
          ? 'chat:direct:$effectivePersonaId'
          : oldCtx;
      nextSessionKey = SessionKey(
        personaId: effectivePersonaId,
        contextId: nextCtx,
      );
    } else {
      effectivePersonaId = 'mode_a';
      nextSessionKey = SessionKey(
        personaId: 'mode_a',
        contextId: 'chat:direct:mode_a',
      );
    }

    // Resolve new ExecutionRoots before tearing down old session so invalid roots fail safely.
    final ExecutionRoots nextRoots;
    if (effectiveBotHome != null) {
      final rootsRes = ExecutionRootsResolver.resolve(
        cwd: normalizedCwd,
        agentHomeDir: effectiveBotHome,
        personaId: effectivePersonaId,
      );
      if (!rootsRes.ok) {
        return SyscallResult<RebindChatWorkspaceResult>.failure(
          rootsRes.error!,
        );
      }
      nextRoots = rootsRes.value!;
    } else {
      nextRoots = ExecutionRoots(
        targetWorkspaceDir: normalizedCwd,
        isTargetDerivedFromAgentHome: false,
      );
    }

    // 8. Dispose old KernelBootstrap and unregister old scoped key.
    oldBootstrap.pcb.jjContext.restoreFromJson(JjTxContext().toJson());
    unregisterActive(primarySession);
    await oldBootstrap.dispose();

    // 9. Cleanly construct new KernelBootstrap bound to new ExecutionRoots & coordinators.
    final collector = TrajectoryCollectorHook();
    final isGroupChat = nextSessionKey.contextId == 'chat:group';
    final baseConfig = KernelBootstrapConfig(
      workspaceHostRoot: nextRoots.targetWorkspaceDir,
      agentHomeDir: nextRoots.agentHomeDir,
      personaId: nextRoots.personaId,
      executionRoots: nextRoots,
      sessionId: savedSessionId,
      sessionUuid: savedSessionUuid,
      repoLockRegistry: repoLockRegistry,
      providerExecutionQueue: providerQueue,
      boardCoordinator: newBoardCoordinator,
      sharedBoardCoordinator: newSharedBoardCoordinator,
      clock: clock,
      contextReloadIdleThreshold: snapshotIdleReloadThreshold,
      hooks: <SyscallHook>[collector],
      jjExecutable: jjExecutable,
      isGroupChatSession: isGroupChat,
      sessionContextIdProvider: () => nextSessionKey.contextId,
    );
    final effectiveConfig = applyCustomizeConfig(baseConfig);
    final effectiveHooks = effectiveConfig.hooks.contains(collector)
        ? effectiveConfig.hooks
        : <SyscallHook>[collector, ...effectiveConfig.hooks];
    final finalConfig = effectiveConfig.copyWith(
      workspaceHostRoot: nextRoots.targetWorkspaceDir,
      agentHomeDir: nextRoots.agentHomeDir,
      personaId: nextRoots.personaId,
      executionRoots: nextRoots,
      boardCoordinator: newBoardCoordinator ?? effectiveConfig.boardCoordinator,
      sharedBoardCoordinator:
          newSharedBoardCoordinator ?? effectiveConfig.sharedBoardCoordinator,
      isGroupChatSession: isGroupChat,
      sessionContextIdProvider: () => nextSessionKey.contextId,
      hooks: effectiveHooks,
    );

    final KernelBootstrap nextBootstrap;
    try {
      nextBootstrap = (bootstrapFactory ?? KernelBootstrap.create)(finalConfig);
    } on KernelBootstrapException catch (e) {
      return SyscallResult<RebindChatWorkspaceResult>.failure(e.error);
    }

    // Restore portable turns (with old-repo VfsCleanPages purged) and monotonic counters.
    nextBootstrap.pcb.memory.restoreFromSnapshot(
      currentTurnNumber: savedMemoryTurnNumber,
      turns: portableTurns,
      historyPages: keptPages,
      nextHistorySeq: savedNextHistorySeq,
      nextSwapSeq: savedNextSwapSeq,
      swappedDirtyPagesTotal: savedSwappedDirtyTotal,
    );
    nextBootstrap.leadAgent.restoreCounters(
      turnCounter: savedTurnCounter,
      canonicalCallSeq: savedCanonicalCallSeq,
    );
    nextBootstrap.syscallGate.restoreSeqCounter(savedGateSeqCounter);

    // Restore session-selected model only when permitted by the new scope's ModelPolicy.
    if (savedSelectedModel != null && savedSelectedModel.trim().isNotEmpty) {
      final parsedRes = ModelIdentifier.parse(savedSelectedModel);
      if (parsedRes.ok &&
          nextBootstrap.modelPolicy.validateModel(parsedRes.value!) == null) {
        nextBootstrap.modelResolver.setSessionModel(savedSelectedModel);
      }
    }
    if (savedSelectedEffort != null && savedSelectedEffort.trim().isNotEmpty) {
      nextBootstrap.reasoningEffortResolver.setSessionReasoningEffort(
        savedSelectedEffort,
      );
    }

    final reboundSession = ManagedActorSession(
      sessionId: savedSessionId,
      sessionUuid: savedSessionUuid,
      sessionKey: nextSessionKey,
      bootstrap: nextBootstrap,
      trajectoryCollector: collector,
      lastActiveAt: clock().toUtc(),
      modeId: savedModeId,
      lifecyclePolicy: primarySession.lifecyclePolicy,
    );
    registerActive(reboundSession);
    if (nextBootstrap.executionRoots.isBotMode) {
      await saveSessionSnapshot(reboundSession);
    }
    onSessionMaterialized?.call(reboundSession, restored: true);

    return SyscallResult<RebindChatWorkspaceResult>.success(
      RebindChatWorkspaceResult(
        cwd: normalizedCwd,
        agentHomeDir: effectiveBotHome,
        reboundPrimarySession: reboundSession,
        evictedIdleSessionIds: evictedIdleIds,
        purgedCleanPageCount: purgedCleanPages,
        preservedSessionIds:
            cardSessions.map((c) => c.sessionId).toList(growable: false),
      ),
    );
  }
}
