import 'package:agent_domain/agent_domain.dart';
import 'package:agent_kernel/agent_kernel.dart';

import 'actor_session_manager.dart';

/// Result of dispatching a process signal (`SIGSTOP` / `SIGCONT` / `SIGKILL`) ([D-1311]).
class ProcessSignalDispatchResult {
  ProcessSignalDispatchResult({
    required this.signal,
    required this.targetPid,
    required List<int> affectedPids,
    required this.leadState,
    this.taskId,
  }) : affectedPids = List<int>.unmodifiable(affectedPids);

  final ProcessSignalKind signal;
  final int targetPid;
  final List<int> affectedPids;
  final ProcessState leadState;
  final String? taskId;

  Map<String, dynamic> toTeamEventPayload() {
    return <String, dynamic>{
      'kind': 'signal',
      'signal': signal.wireValue,
      'targetPid': targetPid,
      'affectedPids': affectedPids,
      'leadState': leadState.name,
      if (taskId != null) 'taskId': taskId,
    };
  }

  Map<String, dynamic> toRpcResponse() {
    return <String, dynamic>{
      'ok': true,
      'signal': signal.wireValue,
      'affectedPids': affectedPids,
      'leadState': leadState.name,
    };
  }
}

/// Centralizes `SIGSTOP` / `SIGCONT` / `SIGKILL` state transitions for both root (`pid == 1`)
/// and child (`pid > 1`) processes inside `agent_runtime` ([D-1311]).
class ProcessSignalDispatcher {
  const ProcessSignalDispatcher({required this.actorManager});

  final ActorSessionManager actorManager;

  /// Applies [signal] to [pid] (or [taskId]'s active PID, defaulting to root PID `1`)
  /// and cascades to active child workers when [cascadeChildren] is enabled.
  Future<SyscallResult<ProcessSignalDispatchResult>> dispatch({
    required ManagedActorSession session,
    required ProcessSignalKind signal,
    int? pid,
    String? taskId,
    String? constraintMessage,
    bool cascadeChildren = true,
    String reasonPrefix = 'ACP',
  }) async {
    final bootstrap = session.bootstrap;
    final trimmedConstraint = constraintMessage?.trim();
    final effectiveConstraint =
        (trimmedConstraint != null && trimmedConstraint.isNotEmpty)
            ? trimmedConstraint
            : null;

    final ledger =
        bootstrap.boardCoordinator?.ledger ?? bootstrap.stackedTaskManager?.ledger;
    StackedTaskNode? taskNode;
    if (taskId != null) {
      taskNode = ledger?.getTaskNode(taskId);
    }
    final targetPid = pid ?? taskNode?.activePid ?? 1;

    final workerHost = bootstrap.workerHost;
    final affectedPids = <int>[targetPid];

    if (targetPid == 1) {
      final rootPcb = bootstrap.pcb;
      switch (signal) {
        case ProcessSignalKind.sigstop:
          rootPcb.suspendController.requestStop(reason: '$reasonPrefix SIGSTOP');
          if (rootPcb.state == ProcessState.running ||
              rootPcb.state == ProcessState.waitingSyscall ||
              rootPcb.state == ProcessState.waitingApproval) {
            rootPcb.state = ProcessState.stopped;
          }
          if (taskNode != null && ledger != null) {
            await ledger.updateTaskMetadata(
              taskId: taskNode.taskId,
              explicitBoardState: BoardCardState.paused,
            );
          }
        case ProcessSignalKind.sigcont:
          if (taskNode != null &&
              ledger != null &&
              taskNode.state == StackedTaskState.paused) {
            await ledger.updateTaskMetadata(
              taskId: taskNode.taskId,
              explicitBoardState: BoardCardState.inProgress,
            );
          }
        case ProcessSignalKind.sigkill:
          actorManager.cancelPrompt(session.sessionId, '$reasonPrefix SIGKILL');
          await bootstrap.processRunner
              .killActiveTurnAndTree('$reasonPrefix SIGKILL');
          if (taskNode != null && ledger != null) {
            await ledger.updateTaskMetadata(
              taskId: taskNode.taskId,
              explicitBoardState: BoardCardState.failed,
              clearActivePid: true,
            );
          }
      }
      if (workerHost != null) {
        if (cascadeChildren && signal != ProcessSignalKind.sigkill) {
          for (final proc in workerHost.snapshotProcesses()) {
            final cPid = proc['pid'] as int?;
            final cState = proc['state'] as String?;
            if (cPid != null &&
                cState != 'terminated' &&
                cState != 'failed') {
              affectedPids.add(cPid);
            }
          }
        }
        await workerHost.sendSignal(
          targetPid: 1,
          signal: signal,
          constraintMessage: effectiveConstraint,
          reason: '$reasonPrefix ${signal.wireValue}',
          cascadeChildren: cascadeChildren,
        );
      }
      if (signal == ProcessSignalKind.sigstop &&
          rootPcb.suspendController.isSuspended) {
        rootPcb.state = ProcessState.stopped;
      } else if (signal == ProcessSignalKind.sigcont) {
        rootPcb.suspendController.requestContinue(
          constraintMessage: effectiveConstraint,
        );
        if (rootPcb.state == ProcessState.stopped ||
            rootPcb.state == ProcessState.waitingSyscall) {
          rootPcb.state = ProcessState.running;
        }
      }
    } else {
      if (workerHost == null) {
        return SyscallResult<ProcessSignalDispatchResult>.failure(
          const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'NO_WORKER_HOST',
            message: 'No child worker host available for target pid.',
          ),
        );
      }
      await workerHost.sendSignal(
        targetPid: targetPid,
        signal: signal,
        constraintMessage: effectiveConstraint,
        reason: '$reasonPrefix ${signal.wireValue}',
        cascadeChildren: cascadeChildren,
      );
    }

    return SyscallResult<ProcessSignalDispatchResult>.success(
      ProcessSignalDispatchResult(
        signal: signal,
        targetPid: targetPid,
        affectedPids: affectedPids,
        leadState: bootstrap.pcb.state,
        taskId: taskId,
      ),
    );
  }
}
