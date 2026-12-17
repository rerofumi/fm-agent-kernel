import 'package:agent_kernel/agent_kernel.dart';

import 'supervised_task_runner.dart';

/// Handles process control signals (`SIGSTOP`, `SIGCONT`, `SIGKILL`),
/// `sys_kill` dispatch, process-tree termination, and turn-exit child cleanup
/// for `IsolateWorkerHost` ([D-312]..[D-314], [D-1919]).
class WorkerSignalController {
  const WorkerSignalController({
    required this.processTable,
    required this.childrenByPid,
    required this.tasksById,
    required this.tasksByPid,
    required this.onWallTimeout,
    required this.onHeartbeatTimeout,
    required this.onKillAndComplete,
  });

  final KernelProcessTable processTable;
  final Map<Pid, ManagedChild> childrenByPid;
  final Map<String, LogicalSupervisedTask> tasksById;
  final Map<Pid, LogicalSupervisedTask> tasksByPid;
  final void Function(ManagedChild child) onWallTimeout;
  final void Function(ManagedChild child) onHeartbeatTimeout;
  final Future<void> Function(
    ManagedChild child, {
    required String reason,
    String? errorCode,
    required int exitCode,
    required String summary,
  }) onKillAndComplete;

  /// Handles `sys_kill` from a Ring 2 parent targeting one of its child processes ([D-312], [D-314]).
  Future<SyscallResult<Map<String, dynamic>>> handleSysKill(
    SyscallExecutionContext exec, {
    Pid? pid,
    String? logicalTaskId,
    required ProcessSignalKind signal,
    String? constraintMessage,
  }) async {
    if (pid == exec.pcb.pid || pid == 1) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'CANNOT_SIGNAL_SELF',
          message: 'A process cannot invoke sys_kill on itself (pid=1).',
          recoverable: true,
        ),
      );
    }

    LogicalSupervisedTask? task;
    if (logicalTaskId != null && logicalTaskId.trim().isNotEmpty) {
      task = tasksById[logicalTaskId.trim()];
    } else if (pid != null) {
      task = tasksByPid[pid];
    }

    if (task == null) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'UNKNOWN_CHILD_PROCESS',
          message:
              'Target child process (pid=$pid, logicalTaskId=$logicalTaskId) was not found.',
          recoverable: true,
        ),
      );
    }
    if (task.parentPid != exec.pcb.pid) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'NOT_YOUR_CHILD',
          message:
              'Target task "${task.logicalTaskId}" does not belong to pid=${exec.pcb.pid}.',
          recoverable: false,
        ),
      );
    }
    final activeChild = task.currentChild;
    if (task.taskCompleter.isCompleted ||
        activeChild == null ||
        activeChild.isCompleted) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'PROCESS_TERMINATED',
          message:
              'Target task "${task.logicalTaskId}" has already terminated.',
          recoverable: true,
        ),
      );
    }

    await sendSignal(
      targetPid: activeChild.pid,
      signal: signal,
      constraintMessage: constraintMessage,
      reason: 'SYS_KILL_${signal.wireValue}',
    );

    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'targetPid': activeChild.pid,
      'logicalTaskId': task.logicalTaskId,
      'signal': signal.wireValue,
      'state': activeChild.pcb.state.name,
    });
  }

  /// Sends a [ProcessSignalKind] to [targetPid] (either root `pid=1` or an active child) ([D-312]..[D-314]).
  Future<void> sendSignal({
    required Pid targetPid,
    required ProcessSignalKind signal,
    String? constraintMessage,
    String? reason,
    bool cascadeChildren = true,
  }) async {
    if (targetPid == 1) {
      final rootPcb = processTable.getProcess(1);
      switch (signal) {
        case ProcessSignalKind.sigstop:
          rootPcb?.suspendController.requestStop(reason: reason);
          if (rootPcb != null &&
              (rootPcb.state == ProcessState.running ||
                  rootPcb.state == ProcessState.waitingSyscall ||
                  rootPcb.state == ProcessState.waitingApproval)) {
            rootPcb.state = ProcessState.stopped;
          }
          if (cascadeChildren) {
            for (final child in childrenByPid.values) {
              if (child.parentPid == 1 && !child.isCompleted) {
                await sendSignal(
                  targetPid: child.pid,
                  signal: ProcessSignalKind.sigstop,
                  reason: reason,
                );
              }
            }
          }
        case ProcessSignalKind.sigcont:
          rootPcb?.suspendController.requestContinue(
            constraintMessage: constraintMessage,
          );
          if (rootPcb != null && rootPcb.state == ProcessState.stopped) {
            rootPcb.state = ProcessState.running;
          }
          if (cascadeChildren) {
            for (final child in childrenByPid.values) {
              if (child.parentPid == 1 && !child.isCompleted) {
                await sendSignal(
                  targetPid: child.pid,
                  signal: ProcessSignalKind.sigcont,
                  constraintMessage: constraintMessage,
                  reason: reason,
                );
              }
            }
          }
        case ProcessSignalKind.sigkill:
          await killProcessTree(1, reason: reason ?? 'KILLED_BY_SIGNAL');
      }
      return;
    }

    final child =
        childrenByPid[targetPid] ?? tasksByPid[targetPid]?.currentChild;
    if (child == null || child.isCompleted) {
      return;
    }

    final parent = processTable.getProcess(child.parentPid);
    switch (signal) {
      case ProcessSignalKind.sigstop:
        if (constraintMessage != null && constraintMessage.trim().isNotEmpty) {
          child.pendingStopConstraints.add(constraintMessage.trim());
        }
        child.updatePauseState(
          sigstopPaused: true,
          onWallTimeout: () => onWallTimeout(child),
          onHeartbeatTimeout: () => onHeartbeatTimeout(child),
        );
        child.pcb.suspendController.requestStop(reason: reason);
        child.pcb.state = ProcessState.stopped;
        parent?.mailbox.enqueueControl(
          ControlSignalMessage(
            kind: ControlSignalKind.sigstop,
            fromPid: parent.pid,
            reason: reason ?? 'SIGSTOP',
            details: <String, dynamic>{
              'targetPid': child.pid,
              'logicalTaskId': child.logicalTask.logicalTaskId,
            },
          ),
        );
      case ProcessSignalKind.sigcont:
        if (child.pendingStopConstraints.isNotEmpty) {
          for (final preAttached in child.pendingStopConstraints) {
            child.pcb.suspendController.requestContinue(
              constraintMessage: preAttached,
            );
          }
          child.pendingStopConstraints.clear();
        }
        child.pcb.suspendController.requestContinue(
          constraintMessage: constraintMessage,
        );
        if (child.pcb.state == ProcessState.stopped) {
          child.pcb.state = child.isApprovalPaused
              ? ProcessState.waitingApproval
              : ProcessState.running;
        }
        child.updatePauseState(
          sigstopPaused: false,
          onWallTimeout: () => onWallTimeout(child),
          onHeartbeatTimeout: () => onHeartbeatTimeout(child),
        );
        parent?.mailbox.enqueueControl(
          ControlSignalMessage(
            kind: ControlSignalKind.sigcont,
            fromPid: parent.pid,
            reason: reason ?? 'SIGCONT',
            details: <String, dynamic>{
              'targetPid': child.pid,
              'logicalTaskId': child.logicalTask.logicalTaskId,
            },
          ),
        );
      case ProcessSignalKind.sigkill:
        await killProcessTree(
          child.pid,
          reason: reason ?? 'KILLED_BY_SIGNAL',
        );
    }
  }

  /// Atomically kills [targetPid] (and its entire subtree if [targetPid == 1]),
  /// aborts Win32 Jobs / Isolates, cleans up isolated `jj workspace`s, and suppresses Supervisor retries ([D-314]).
  Future<void> killProcessTree(
    Pid targetPid, {
    String reason = 'KILLED_BY_SIGNAL',
  }) async {
    if (targetPid == 1) {
      final rootPcb = processTable.getProcess(1);
      rootPcb?.suspendController.releaseForTermination();
      final activeTasks = tasksById.values
          .where((t) => !t.taskCompleter.isCompleted)
          .toList(growable: false);
      for (final task in activeTasks) {
        task.killedBySignal = true;
      }
      await Future.wait<void>(
        activeTasks.map((task) async {
          final child = task.currentChild;
          if (child != null && !child.isCompleted) {
            child.pcb.suspendController.releaseForTermination();
            await onKillAndComplete(
              child,
              reason: reason,
              errorCode: SyscallErrorCode.ecancelled.codeName,
              exitCode: 137,
              summary: 'Process tree terminated by SIGKILL ($reason).',
            );
          }
        }),
      );
      return;
    }

    final task = tasksByPid[targetPid];
    if (task != null) {
      task.killedBySignal = true;
    }
    final child = childrenByPid[targetPid] ?? task?.currentChild;
    if (child == null || child.isCompleted) {
      return;
    }
    child.pcb.suspendController.releaseForTermination();
    final parent = processTable.getProcess(child.parentPid);
    parent?.mailbox.enqueueControl(
      ControlSignalMessage(
        kind: ControlSignalKind.sigkill,
        fromPid: parent.pid,
        reason: reason,
        details: <String, dynamic>{
          'targetPid': child.pid,
          'logicalTaskId': child.logicalTask.logicalTaskId,
        },
      ),
    );
    await onKillAndComplete(
      child,
      reason: reason,
      errorCode: SyscallErrorCode.ecancelled.codeName,
      exitCode: 137,
      summary: 'Child process terminated by SIGKILL ($reason).',
    );
  }

  /// Force-terminates and settles all still-active child processes of [parentPid] ([D-204], [D-210]).
  Future<void> terminateActiveChildrenForParent(
    Pid parentPid, {
    String reason = 'PARENT_TURN_ENDED',
  }) async {
    final activeTasks = tasksById.values
        .where((t) => t.parentPid == parentPid && !t.taskCompleter.isCompleted)
        .toList(growable: false);
    for (final task in activeTasks) {
      task.killedBySignal = true;
    }
    final active = childrenByPid.values
        .where((c) => c.parentPid == parentPid && !c.isCompleted)
        .toList(growable: false);
    if (active.isEmpty) {
      return;
    }
    await Future.wait<void>(
      active.map((c) {
        c.pcb.suspendController.releaseForTermination();
        return onKillAndComplete(
          c,
          reason: reason,
          errorCode: SyscallErrorCode.ecancelled.codeName,
          exitCode: 130,
          summary:
              'Child process terminated automatically on parent turn exit ($reason).',
        );
      }),
    );
  }
}
