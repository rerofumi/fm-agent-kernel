import '../core_deps.dart';
import '../domain/board_discussion_and_prompt.dart';
import '../domain/board_enums.dart';
import '../domain/stacked_task.dart';
import '../ledger/board_coordinator.dart';
import '../ledger/stacked_task_manager.dart';

/// Outcome of executing a session turn through [TaskBoundTurnRunner] ([D-1311]).
class TaskBoundTurnResult {
  const TaskBoundTurnResult({
    required this.execution,
    required this.phaseBefore,
    this.boundTask,
    this.cascadedTasks,
  });

  final ActorTurnExecutionResult execution;
  final SessionRunPhase phaseBefore;
  final StackedTaskNode? boundTask;
  final Object? cascadedTasks;
}

/// Coordinates `boundTask` PCB workspace switching, `try`/`finally` restoration,
/// post-turn `syncTasks` + board/task state transitions, and dynamic context composition
/// inside `agent_runtime` ([D-804], [D-906], [D-1311]).
class TaskBoundTurnRunner {
  const TaskBoundTurnRunner({
    required this.actorManager,
    DateTime Function()? clock,
    this.boardCoordinatorProvider,
    this.stackedTaskManagerProvider,
    this.ledgerProvider,
  }) : _clock = clock ?? DateTime.now;

  final ActorSessionManager actorManager;
  final DateTime Function() _clock;

  /// Optional session-scoped kanban coordinator resolver.
  ///
  /// NOTE(WP-2A transitional): `KernelBootstrap.boardCoordinator` /
  /// `stackedTaskManager` are still typed with the old runtime
  /// (`agent_runtime`) classes, whose ledger/nodes/enums are distinct from
  /// the kanban types used throughout this runner. The kanban ledger must
  /// therefore be resolved through these kanban-typed providers (wired by
  /// `KanbanSystemService`) instead of the bootstrap fields. When no
  /// provider resolves a ledger, bound-task lookups report `TASK_NOT_FOUND`
  /// exactly as before when no ledger was attached.
  final BoardCoordinator? Function(ManagedActorSession session)?
      boardCoordinatorProvider;

  /// Optional session-scoped kanban stacked-task manager resolver
  /// (see [boardCoordinatorProvider]).
  final StackedTaskManager? Function(ManagedActorSession session)?
      stackedTaskManagerProvider;

  /// Optional session-scoped kanban ledger resolver (see
  /// [boardCoordinatorProvider]); takes precedence over the coordinator /
  /// manager providers.
  final WorkspaceTaskLedger? Function(ManagedActorSession session)?
      ledgerProvider;

  WorkspaceTaskLedger? _resolveLedger(ManagedActorSession session) =>
      ledgerProvider?.call(session) ??
      boardCoordinatorProvider?.call(session)?.ledger ??
      stackedTaskManagerProvider?.call(session)?.ledger;

  BoardCoordinator? _resolveBoardCoordinator(ManagedActorSession session) =>
      boardCoordinatorProvider?.call(session);

  /// Pure diff primitive rewiring ([D-2013] §2.1, §3.4-3): reads the
  /// Git-format diff for [node] via [JjDriver.diffTargetWithFallback].
  Future<SyscallResult<String>> diffTargetWithFallbackForNode({
    required StackedTaskNode node,
    required JjDriver jjDriver,
  }) {
    return jjDriver.diffTargetWithFallback(
      workspaceRoot: node.workspaceRoot,
      workingChangeId: node.workingChangeId,
      commitId: node.commitId,
    );
  }

  /// Session-resolved diff variant for `TaskBoundRpcDelegate.handleTaskDiff`
  /// ([D-2014] §3.4-3) delegation: resolves the kanban ledger/node/driver via
  /// this runner's providers (mirroring [runTurn]'s ledger derivation) and
  /// reads the diff via [JjDriver.diffTargetWithFallback].
  Future<SyscallResult<String>> diffForBoundTask({
    required ManagedActorSession session,
    required String taskId,
  }) async {
    final ledger = _resolveLedger(session);
    final node = ledger?.getTaskNode(taskId);
    if (node == null) {
      return SyscallResult<String>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'TASK_NOT_FOUND',
          message: 'ENOENT: TASK_NOT_FOUND: Task "$taskId" was not found.',
        ),
      );
    }
    final jjDriver = stackedTaskManagerProvider?.call(session)?.jjDriver ??
        ledger!.primaryJjDriver;
    return jjDriver.diffTargetWithFallback(
      workspaceRoot: node.workspaceRoot,
      workingChangeId: node.workingChangeId,
      commitId: node.commitId,
    );
  }

  /// Executes a single user prompt turn on [session], temporarily binding [session]'s root PCB
  /// to [taskId]'s isolated workspace when specified and unconditionally restoring PCB state
  /// upon completion or error.
  Future<SyscallResult<TaskBoundTurnResult>> runTurn({
    required ManagedActorSession session,
    required String userInput,
    List<ImageAttachmentRef> userImages = const <ImageAttachmentRef>[],
    String? taskId,
    String executionMode = 'single',
    ExecutionPriority? explicitPriority,
    String? modelOverride,
    String? reasoningEffortOverride,
    bool hasReasoningEffortOverride = false,
    bool hasExplicitReasoningEffortOverride = false,
    void Function(StackedTaskNode task)? onTaskStarted,
    void Function(StackedTaskNode task, Object? cascadedTasks)? onTaskCompleted,
  }) async {
    final bootstrap = session.bootstrap;
    final ledger = _resolveLedger(session);
    StackedTaskNode? boundTask;
    if (taskId != null) {
      final boardCoord = _resolveBoardCoordinator(session);
      if (boardCoord != null && !boardCoord.isRestored) {
        await boardCoord.restoreAndReconcile();
      }
      boundTask = ledger?.getTaskNode(taskId);
      if (boundTask == null) {
        return SyscallResult<TaskBoundTurnResult>.failure(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'TASK_NOT_FOUND',
            message: 'ENOENT: TASK_NOT_FOUND: Task "$taskId" was not found.',
          ),
        );
      }
    }

    final dynamicContextParts = <String>[];
    final mcpSummary = bootstrap.renderDynamicContextSummary();
    if (mcpSummary.isNotEmpty) {
      dynamicContextParts.add(mcpSummary);
    }
    if (boundTask != null) {
      dynamicContextParts.add(
        '[StackedTask Context] Bound to task "${boundTask.taskId}" '
        '(workspace="${boundTask.workspaceName}", workingChangeId="${boundTask.workingChangeId}"). '
        'Direct file edits apply inside this task workspace. '
        'If you spawn WorkspaceWorker children, integrate their completed Change IDs into this task '
        'using kanban_task_stack(action: "integrate_worker", taskId: "${boundTask.taskId}", workerChangeIds: [...]).',
      );
    }
    if (executionMode == 'parallel_team') {
      dynamicContextParts.add(
        AgentPrompts.buildParallelTeamInstruction(
          customPostWorkerHint: boundTask == null
              ? null
              : 'integrate their changes with kanban_task_stack(action: "integrate_worker", taskId: "${boundTask.taskId}", workerChangeIds: [...])',
        ),
      );
    }
    final dynamicContextSummary = dynamicContextParts.isEmpty
        ? null
        : dynamicContextParts.join('\n');

    final origNamespace = bootstrap.pcb.namespace;
    final origWsName = bootstrap.pcb.jjWorkspaceName;
    final origWsRoot = bootstrap.pcb.jjWorkspaceRoot;
    final origWorkingChangeId = bootstrap.pcb.jjContext.workingChangeId;
    final phaseBefore = bootstrap.runPhase;

    var effectiveModelOverride = modelOverride;
    var effectiveEffortOverride = reasoningEffortOverride;
    var effectiveHasEffortOverride = hasReasoningEffortOverride;

    if (boundTask != null && ledger != null) {
      final startedRes = await ledger.beginBoundTaskTurn(
        taskId: boundTask.taskId,
        activePid: 1,
      );
      if (startedRes.ok && startedRes.value != null) {
        boundTask = startedRes.value!;
      }
      // Preserve multi-layer ACL (`deniedSubpaths`, `readOnlySubpaths`, `allowedWorkspaceSubpaths`) ([D-804]).
      bootstrap.pcb.namespace = origNamespace.withWorkspaceHostRoot(
        boundTask.workspaceRoot,
      );
      bootstrap.pcb.jjWorkspaceName = boundTask.workspaceName;
      bootstrap.pcb.jjWorkspaceRoot = boundTask.workspaceRoot;
      bootstrap.pcb.jjContext.workingChangeId = boundTask.workingChangeId;
      onTaskStarted?.call(boundTask);

      effectiveModelOverride ??= boundTask.assignedModel;
      if (!hasExplicitReasoningEffortOverride &&
          boundTask.assignedReasoningEffort != null) {
        effectiveHasEffortOverride = true;
        effectiveEffortOverride = boundTask.assignedReasoningEffort!.wireValue;
      }
    }

    AgentTurnResult? turnResult;
    SyscallResult<ActorTurnExecutionResult>? execRes;
    Object? cascadedTasks;
    try {
      execRes = await actorManager.runPrompt(
        sessionId: session.sessionId,
        userInput: userInput,
        userImages: userImages,
        explicitPriority: explicitPriority,
        hasBoundTask: boundTask != null,
        modelOverride: effectiveModelOverride,
        reasoningEffortOverride: effectiveEffortOverride,
        hasReasoningEffortOverride: effectiveHasEffortOverride,
        dynamicContextSummary: dynamicContextSummary,
      );
      if (execRes.ok) {
        turnResult = execRes.value!.turnResult;
      }
    } finally {
      if (boundTask != null && ledger != null) {
        final isStepLimitStop = turnResult != null &&
            kTurnStepLimitReasons.contains(turnResult.error?.reason);
        final effectivePersonaId = bootstrap.executionRoots.isBotMode
            ? (bootstrap.executionRoots.personaId ?? 'default')
            : 'mode_a';
        final cardSessionKey = SessionKey(
          personaId: effectivePersonaId,
          contextId: 'card:${boundTask.taskId}',
        );

        // Capture card-bound snapshot BEFORE restoring primary chat PCB so
        // SnapshotWorkspaceBinding preserves the isolated `ws-task-*` root ([D-1507] §2.3, RV-004).
        if (isStepLimitStop) {
          final capturedWorkingChangeId =
              bootstrap.pcb.jjContext.workingChangeId ??
                  boundTask.workingChangeId;
          final snapshotStateRootDir = bootstrap.executionRoots.isBotMode
              ? bootstrap.executionRoots.stateRootDir
              : boundTask.workspaceRoot;
          await actorManager.saveWorkspaceBoundSnapshotFromSession(
            sourceSession: session,
            targetStateRootDir: snapshotStateRootDir,
            targetSessionKey: cardSessionKey,
            workspaceName: boundTask.workspaceName,
            workspaceRoot: boundTask.workspaceRoot,
            workingChangeId: capturedWorkingChangeId,
          );
        }

        bootstrap.pcb.namespace = origNamespace;
        bootstrap.pcb.jjWorkspaceName = origWsName;
        bootstrap.pcb.jjWorkspaceRoot = origWsRoot;
        bootstrap.pcb.jjContext.workingChangeId = origWorkingChangeId;
        actorManager.syncTurnExecutionLimitsForSession(
          session,
          hasBoundTask: false,
        );

        final syncRes = await ledger.syncAndCascade(taskId: boundTask.taskId);
        if (syncRes.ok) {
          cascadedTasks = syncRes.value!.cascaded
              .map((c) => c.toJson())
              .toList(growable: false);
        }
        final syncedNode = ledger.getTaskNode(boundTask.taskId) ?? boundTask;
        final boardCoord = _resolveBoardCoordinator(session);
        if (isStepLimitStop) {
          ledger.clearActivePid(boundTask.taskId);
          await ledger.pauseCardAtStepLimit(
            cardId: boundTask.taskId,
            personaId: effectivePersonaId,
            sessionKey: cardSessionKey.canonicalKey,
            stepLimitError: turnResult.error,
          );
          boundTask = ledger.getTaskNode(boundTask.taskId) ?? syncedNode;
        } else if (boardCoord != null &&
            turnResult != null &&
            turnResult.stopReason == StopReason.needsInput) {
          ledger.clearActivePid(boundTask.taskId);
          final req = turnResult.pendingInput;
          final nowUtc = _clock().toUtc().toIso8601String();
          final pending = PendingInputPrompt(
            question: req?.question ??
                'Input required for task "${boundTask.taskId}".',
            options: req?.options ?? const <String>[],
            contextSummary: req?.contextSummary ?? '',
            sessionKey: session.sessionKey.canonicalKey,
            escalationReason: PendingInputPrompt.reasonUserQuestion,
            requestedAtUtc: req?.requestedAtUtc ?? nowUtc,
          );
          await boardCoord.transitionCard(
            cardId: boundTask.taskId,
            toState: BoardCardState.needsInput,
            actorType: BoardActorType.system,
            actorPersonaId: session.sessionKey.personaId,
            comment: pending.question,
            pendingInput: pending,
          );
          boundTask = ledger.getTaskNode(boundTask.taskId) ?? syncedNode;
        } else {
          BoardCardState? nextBoardState;
          if (bootstrap.pcb.state != ProcessState.stopped) {
            if (turnResult == null || !turnResult.ok) {
              nextBoardState = BoardCardState.failed;
            } else if (syncedNode.hasConflicts) {
              nextBoardState = BoardCardState.conflict;
            } else if (turnResult.stopReason == StopReason.needsInput) {
              nextBoardState = BoardCardState.paused;
            } else {
              nextBoardState = BoardCardState.review;
            }
          }
          final finishedRes = await ledger.finishBoundTaskTurn(
            taskId: boundTask.taskId,
            nextBoardState: nextBoardState,
            actorPersonaId: bootstrap.executionRoots.isBotMode
                ? (bootstrap.executionRoots.personaId ?? 'default')
                : null,
          );
          boundTask = finishedRes.ok && finishedRes.value != null
              ? finishedRes.value!
              : syncedNode;
        }
        onTaskCompleted?.call(boundTask, cascadedTasks);
      }
    }

    if (!execRes.ok) {
      return SyscallResult<TaskBoundTurnResult>.failure(execRes.error!);
    }

    return SyscallResult<TaskBoundTurnResult>.success(
      TaskBoundTurnResult(
        execution: execRes.value!,
        phaseBefore: phaseBefore,
        boundTask: boundTask,
        cascadedTasks: cascadedTasks,
      ),
    );
  }
}
