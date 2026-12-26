import 'dart:async';
import 'dart:isolate';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';

import '../memory_turn_recorder.dart';
import '../services/tool_call_normalizer.dart';
import '../sub_agent_worker.dart';
import 'child_attempt_launcher.dart';
import 'supervised_task_runner.dart';
import 'worker_ipc_router.dart';
import 'worker_signal_controller.dart';

export 'child_ipc_protocol.dart';
export 'child_process_timers.dart';
export 'supervised_task_runner.dart';

/// Builds CSpace-filtered [SyscallToolSchema] list for a given [ProcessControlBlock] ([D-213] §4.2).
typedef ToolSchemaFilterForPcb = List<SyscallToolSchema> Function(
  ProcessControlBlock pcb,
);

/// Host-side Microkernel IPC Server managing Ring 3 child [Isolate] lifecycle,
/// RPC syscall routing, wall-time/heartbeat enforcement, and [QuotaLedger] settlement
/// ([D-210]..[D-214], [D-1313], [D-1919]).
class IsolateWorkerHost {
  IsolateWorkerHost({
    required this.processTable,
    required this.syscallGate,
    required this.quotaLedger,
    required this.toolSchemaProvider,
    required this.parentCurrentModelProvider,
    this.parentCurrentReasoningEffortProvider,
    this.jjDriver,
    this.backend = const IsolateChildWorkerBackend(),
    this.turnRecorder = const MemoryTurnRecorder(),
    this.toolCallNormalizer,
    List<String> additionalExecRuleSummaries = const <String>[],
    Set<ProcessProfileId> subprocessApprovalProfiles =
        const <ProcessProfileId>{},
    this.childServiceCapabilitiesProvider,
    this.childServiceIndexProvider,
  })  : additionalExecRuleSummaries =
            List<String>.unmodifiable(additionalExecRuleSummaries),
        subprocessApprovalProfiles =
            Set<ProcessProfileId>.unmodifiable(subprocessApprovalProfiles) {
    _ipcRouter = WorkerIpcRouter(
      syscallGate: syscallGate,
      turnRecorder: turnRecorder,
      lookupChild: (pid) => _children[pid],
      onWallTimeout: _onChildWallTimeout,
      onHeartbeatTimeout: _onChildHeartbeatTimeout,
      onWorkerDone: _handleWorkerDone,
      onKillAndComplete: _killAndCompleteChild,
      toolCallNormalizer: toolCallNormalizer,
    );
    _launcher = ChildAttemptLauncher(
      processTable: processTable,
      quotaLedger: quotaLedger,
      toolSchemaProvider: toolSchemaProvider,
      jjDriver: jjDriver,
      backend: backend,
      additionalExecRuleSummaries: this.additionalExecRuleSummaries,
      subprocessApprovalProfiles: this.subprocessApprovalProfiles,
      hostSendPortProvider: () => _hostPort.sendPort,
      ipcRouterProvider: () => _ipcRouter,
      registerManagedChild: (managed, task) {
        _children[managed.pid] = managed;
        _tasksByPid[managed.pid] = task;
        task.currentChild = managed;
        _spawnedChildrenCount += 1;
      },
      onWallTimeout: _onChildWallTimeout,
      onHeartbeatTimeout: _onChildHeartbeatTimeout,
      onWorkerDone: _handleWorkerDone,
      onKillAndComplete: _killAndCompleteChild,
      childServiceCapabilitiesProvider: childServiceCapabilitiesProvider,
      childServiceIndexProvider: childServiceIndexProvider,
    );
    _signalController = WorkerSignalController(
      processTable: processTable,
      childrenByPid: _children,
      tasksById: _tasksById,
      tasksByPid: _tasksByPid,
      onWallTimeout: _onChildWallTimeout,
      onHeartbeatTimeout: _onChildHeartbeatTimeout,
      onKillAndComplete: _killAndCompleteChild,
    );
    _supervisor = SupervisedTaskRunner(
      processTable: processTable,
      syscallGate: syscallGate,
      quotaLedger: quotaLedger,
      isHostDisposed: () => _disposed,
      deriveChildCspace: _launcher.deriveChildCspaceForSpec,
      buildTempSettlementPcb: _launcher.buildTempSettlementPcb,
      launchAttempt: _launcher.launchAttempt,
    );
    _hostPort = ReceivePort();
    _hostPortSub = _hostPort.listen(_ipcRouter.onIsolateMessage);
    syscallGate.approvalGate.onApprovalWaitStart = _onApprovalWaitStart;
    syscallGate.approvalGate.onApprovalWaitEnd = _onApprovalWaitEnd;
  }

  final KernelProcessTable processTable;
  final SyscallGate syscallGate;
  final QuotaLedger quotaLedger;
  final ToolSchemaFilterForPcb toolSchemaProvider;
  final String Function() parentCurrentModelProvider;
  final ReasoningEffort? Function()? parentCurrentReasoningEffortProvider;
  final JjDriver? jjDriver;
  final ChildWorkerBackend backend;
  final MemoryTurnRecorder turnRecorder;
  final ToolCallNormalizer? toolCallNormalizer;
  final List<String> additionalExecRuleSummaries;
  final Set<ProcessProfileId> subprocessApprovalProfiles;
  final List<CapabilityEntry> Function(
    ProcessControlBlock parent,
    ProcessProfileId profile,
  )? childServiceCapabilitiesProvider;
  final String Function(ProcessControlBlock childPcb)?
      childServiceIndexProvider;

  late final WorkerIpcRouter _ipcRouter;
  late final ChildAttemptLauncher _launcher;
  late final WorkerSignalController _signalController;
  late final SupervisedTaskRunner _supervisor;
  late final ReceivePort _hostPort;
  late final StreamSubscription<dynamic> _hostPortSub;

  final Map<Pid, ManagedChild> _children = <Pid, ManagedChild>{};
  final Map<String, LogicalSupervisedTask> _tasksById =
      <String, LogicalSupervisedTask>{};
  final Map<Pid, LogicalSupervisedTask> _tasksByPid =
      <Pid, LogicalSupervisedTask>{};
  int _spawnedChildrenCount = 0;
  int _taskSeq = 0;
  bool _disposed = false;

  /// Total number of child processes spawned during this host's lifetime ([D-215]).
  int get spawnedChildrenCount => _spawnedChildrenCount;

  /// Number of currently running (non-terminated) child processes.
  int get activeChildCount =>
      _children.values.where((c) => !c.isCompleted).length;

  /// Spawns a new Ring 3 sandboxed child process according to [spec] ([D-211]..[D-214]).
  Future<SyscallResult<Map<String, dynamic>>> spawnChild(
    SyscallExecutionContext exec,
    SpawnSpec spec, {
    int? maxTotalSyscalls,
    String? diagnosticMode,
  }) async {
    if (_disposed) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'HOST_DISPOSED',
          message: 'IsolateWorkerHost has been disposed.',
          recoverable: false,
        ),
      );
    }

    final parent = exec.pcb;

    // 1. Validate Stage 1 lock & concurrent child process limits ([D-211]).
    final spawnLimitErr = processTable.validateSpawnAllowed(parent.pid);
    if (spawnLimitErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(spawnLimitErr);
    }

    // 2. Validate profile-specific constraints.
    if (spec.profile == ProcessProfileId.webResearcher &&
        spec.allowedSubpaths != null) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_ALLOWED_SUBPATHS',
          message:
              'allowedSubpaths is not permitted for sterile web_researcher profile.',
          recoverable: true,
        ),
      );
    }

    // 3. Resolve child model ([D-203] §3.1(1): explicit arg > parent's current turn model).
    final rawModel = (spec.model != null && spec.model!.trim().isNotEmpty)
        ? spec.model!.trim()
        : parentCurrentModelProvider();
    final modelRes = ModelIdentifier.parse(rawModel);
    if (!modelRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(modelRes.error!);
    }
    final resolvedModel = modelRes.value!;

    // 3b. Resolve child reasoning effort ([D-1008]):
    final ReasoningEffort? resolvedReasoningEffort =
        spec.hasExplicitReasoningEffort
            ? spec.reasoningEffort
            : parentCurrentReasoningEffortProvider?.call();

    // 4. Derive attenuated child CSpace ([D-213], [D-707]).
    final childHandle = CapHandle('cap_${spec.profile.wireValue}');
    final cspaceRes = _launcher.deriveChildCspaceForSpec(
      parent: parent,
      spec: spec,
      childHandle: childHandle,
    );
    if (!cspaceRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(cspaceRes.error!);
    }
    final childCspace = cspaceRes.value!;

    // 5. Allocate strictly monotonic PID and donate quota atomically ([D-211], [D-214], [D-907]).
    final childPid = processTable.allocateNextPid();
    final parentAvailUncached =
        parent.quotaUsage.availableUncachedPromptTokens(parent.quota);
    int? requestedUncachedForChild;
    if (parentAvailUncached != null && parentAvailUncached > 1) {
      final defaultCap = parentAvailUncached > QuotaLedger.defaultChildTokenDonation
          ? QuotaLedger.defaultChildTokenDonation
          : (parentAvailUncached - 1);
      if (spec.maxTotalTokens != null && spec.maxTotalTokens! < defaultCap) {
        requestedUncachedForChild = spec.maxTotalTokens!;
      } else {
        requestedUncachedForChild = defaultCap;
      }
    }
    final donationRes = quotaLedger.donateToChild(
      parent: parent,
      childPid: childPid,
      requestedTokens: spec.maxTotalTokens,
      requestedUncachedPromptTokens: requestedUncachedForChild,
      requestedCostMicroUsd: spec.maxCostMicroUsd,
      maxWallTimeMs: spec.maxWallTimeMs,
      maxTotalSyscalls: maxTotalSyscalls,
      maxSyscallCountPerTurn: spec.maxSteps * 8,
    );
    if (!donationRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(donationRes.error!);
    }
    final donation = donationRes.value!;

    final childName = (spec.name != null && spec.name!.trim().isNotEmpty)
        ? spec.name!.trim()
        : '${spec.profile.wireValue}-$childPid';
    var logicalTaskId = (spec.logicalTaskId != null &&
            spec.logicalTaskId!.trim().isNotEmpty)
        ? spec.logicalTaskId!.trim()
        : 'task_${(++_taskSeq).toString().padLeft(4, '0')}';
    while (_tasksById.containsKey(logicalTaskId)) {
      logicalTaskId = 'task_${(++_taskSeq).toString().padLeft(4, '0')}';
    }

    final policy = spec.supervision ?? SupervisionPolicy.none;
    if (policy.fallbackModel != null && policy.fallbackModel!.trim().isNotEmpty) {
      final fallbackRes = ModelIdentifier.parse(policy.fallbackModel!.trim());
      if (!fallbackRes.ok) {
        final tempPcb = _launcher.buildTempSettlementPcb(
          childPid: childPid,
          parentPid: parent.pid,
          childName: childName,
          childCspace: childCspace,
          childQuota: donation.childQuota,
          sessionId: exec.context.sessionId,
          profile: spec.profile,
        );
        quotaLedger.settleChildExit(parent: parent, child: tempPcb);
        return SyscallResult<Map<String, dynamic>>.failure(fallbackRes.error!);
      }
    }

    final task = LogicalSupervisedTask(
      logicalTaskId: logicalTaskId,
      initialChildPid: childPid,
      parentPid: parent.pid,
      sessionId: exec.context.sessionId,
      spec: spec,
      policy: policy,
      initialModel: resolvedModel,
      initialReasoningEffort: resolvedReasoningEffort,
      initialTaskMaxTokens: donation.childQuota.maxTotalTokens,
      initialTaskMaxUncachedPromptTokens:
          donation.childQuota.maxUncachedPromptTokens,
      initialTaskMaxCostMicroUsd: donation.childQuota.maxCostMicroUsd,
      maxTotalSyscalls: maxTotalSyscalls,
      diagnosticMode: diagnosticMode,
      totalStopwatch: Stopwatch()..start(),
    );

    final launchRes = await _launcher.launchAttempt(
      task: task,
      attemptIndex: 1,
      childPid: childPid,
      parent: parent,
      childHandle: childHandle,
      childCspace: childCspace,
      donation: donation,
      model: resolvedModel,
      baseChangeIdOverride: spec.baseChangeId,
    );
    if (!launchRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(launchRes.error!);
    }

    final managed = launchRes.value!;
    task.effectiveBaseChangeId = managed.pcb.jjContext.parentChangeId;
    _tasksById[logicalTaskId] = task;
    _tasksByPid[childPid] = task;

    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'childPid': childPid,
      'logicalTaskId': logicalTaskId,
      'name': managed.pcb.name,
      'profile': spec.profile.wireValue,
      'model': resolvedModel.canonicalId,
      if (resolvedReasoningEffort != null)
        'reasoningEffort': resolvedReasoningEffort.wireValue,
      if (managed.pcb.jjWorkspaceName != null) ...<String, dynamic>{
        'workspaceName': managed.pcb.jjWorkspaceName,
        'baseChangeId': managed.pcb.jjContext.parentChangeId,
        'workingChangeId': managed.pcb.jjContext.workingChangeId,
      },
      'supervision': policy.toJson(),
      'donatedQuota': donation.toJson(),
    });
  }

  /// Waits for specified (or all unreaped) child tasks spawned by [exec.pcb] ([D-211] §2.3(2), [D-315]).
  Future<SyscallResult<Map<String, dynamic>>> waitForChildren(
    SyscallExecutionContext exec, {
    List<Pid>? pids,
    int timeoutMs = 120000,
  }) async {
    final parentPid = exec.pcb.pid;
    final targets = <LogicalSupervisedTask>[];

    if (pids == null) {
      for (final task in _tasksById.values) {
        if (task.parentPid == parentPid && !task.reapedByWait) {
          targets.add(task);
        }
      }
    } else {
      for (final targetPid in pids) {
        if (targetPid == parentPid) {
          return const SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'CANNOT_WAIT_SELF',
              message: 'A process cannot sys_wait on its own PID.',
              recoverable: true,
            ),
          );
        }
        final task = _tasksByPid[targetPid];
        if (task == null) {
          return SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'UNKNOWN_CHILD_PID',
              message: 'Unknown child PID $targetPid.',
              recoverable: true,
            ),
          );
        }
        if (task.parentPid != parentPid) {
          return SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: SyscallErrorCode.eperm,
              reason: 'NOT_YOUR_CHILD',
              message:
                  'PID $targetPid was not spawned by process $parentPid.',
              recoverable: false,
            ),
          );
        }
        if (!targets.contains(task)) {
          targets.add(task);
        }
      }
    }

    if (targets.isEmpty) {
      return const SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
        'children': <Map<String, dynamic>>[],
        'running': <Map<String, dynamic>>[],
        'timedOut': false,
      });
    }

    final cancelToken = exec.context.cancelToken;
    var cancelled = cancelToken?.isCancelled ?? false;

    if (!cancelled) {
      final allDone = Future.wait<ChildExitStatus>(
        targets.map((t) => t.taskCompleter.future),
      );
      final waitDone = Completer<void>();

      Timer? timer;
      timer = Timer(Duration(milliseconds: timeoutMs), () {
        if (!waitDone.isCompleted) {
          waitDone.complete();
        }
      });

      if (cancelToken != null) {
        unawaited(
          cancelToken.onCancel.then((_) {
            cancelled = true;
            if (!waitDone.isCompleted) {
              waitDone.complete();
            }
          }),
        );
      }

      unawaited(
        allDone.then((_) {
          if (!waitDone.isCompleted) {
            waitDone.complete();
          }
        }),
      );

      await waitDone.future;
      timer.cancel();
    }

    if (cancelled) {
      await Future.wait<void>(
        targets.where((t) => !t.taskCompleter.isCompleted).map((t) async {
          t.killedBySignal = true;
          final active = t.currentChild;
          if (active != null && !active.isCompleted) {
            active.pcb.suspendController.releaseForTermination();
            await _killAndCompleteChild(
              active,
              reason: 'CANCELLED',
              errorCode: SyscallErrorCode.ecancelled.codeName,
              exitCode: 130,
              summary: 'Child process terminated due to parent cancellation.',
            );
          }
        }),
      );
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.ecancelled,
          reason: 'CANCELLED',
          message: 'sys_wait cancelled; active child processes terminated.',
          recoverable: true,
        ),
      );
    }

    final children = <Map<String, dynamic>>[];
    final running = <Map<String, dynamic>>[];
    for (final task in targets) {
      if (task.taskCompleter.isCompleted) {
        final status = await task.taskCompleter.future;
        task.reapedByWait = true;
        children.add(status.toJson());
      } else {
        running.add(_supervisor.buildRunningTaskSnapshot(task).toJson());
      }
    }
    final effectiveTimedOut = running.isNotEmpty;

    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'children': children,
      'running': running,
      'timedOut': effectiveTimedOut,
    });
  }

  /// Handles `sys_kill` from a Ring 2 parent targeting one of its child processes ([D-312], [D-314]).
  Future<SyscallResult<Map<String, dynamic>>> handleSysKill(
    SyscallExecutionContext exec, {
    Pid? pid,
    String? logicalTaskId,
    required ProcessSignalKind signal,
    String? constraintMessage,
  }) =>
      _signalController.handleSysKill(
        exec,
        pid: pid,
        logicalTaskId: logicalTaskId,
        signal: signal,
        constraintMessage: constraintMessage,
      );

  /// Sends a [ProcessSignalKind] to [targetPid] (either root `pid=1` or an active child) ([D-312]..[D-314]).
  Future<void> sendSignal({
    required Pid targetPid,
    required ProcessSignalKind signal,
    String? constraintMessage,
    String? reason,
    bool cascadeChildren = true,
  }) =>
      _signalController.sendSignal(
        targetPid: targetPid,
        signal: signal,
        constraintMessage: constraintMessage,
        reason: reason,
        cascadeChildren: cascadeChildren,
      );

  /// Atomically kills [targetPid] (and its entire subtree if [targetPid == 1]),
  /// aborts Win32 Jobs / Isolates, cleans up isolated `jj workspace`s, and suppresses Supervisor retries ([D-314]).
  Future<void> killProcessTree(
    Pid targetPid, {
    String reason = 'KILLED_BY_SIGNAL',
  }) =>
      _signalController.killProcessTree(targetPid, reason: reason);

  /// Returns a JSON-serializable snapshot of all active and completed supervised child tasks ([D-320], [D-504]).
  List<Map<String, dynamic>> snapshotProcesses() {
    return _tasksById.values
        .map(_supervisor.buildProcessSnapshotEntry)
        .toList(growable: false);
  }

  /// Handles `sys_exit` from a Ring 3 child process ([D-211] §2.3(3)).
  Future<SyscallResult<Map<String, dynamic>>> handleChildExit(
    SyscallExecutionContext exec, {
    required int exitCode,
    required String summary,
  }) async {
    if (exec.pcb.pid == 1) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'ROOT_PROCESS_CANNOT_EXIT',
          message: 'Root LeadAgent process (pid=1) cannot invoke sys_exit.',
          recoverable: false,
        ),
      );
    }

    final child = _children[exec.pcb.pid];
    if (child == null) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'UNKNOWN_CHILD_PROCESS',
          message: 'Process ${exec.pcb.pid} is not managed by IsolateWorkerHost.',
          recoverable: false,
        ),
      );
    }

    await _cleanupChildWorkspaceAndComplete(
      child,
      ok: exitCode == 0,
      exitCode: exitCode,
      reason: exitCode == 0 ? 'EXITED_NORMALLY' : 'EXITED_WITH_ERROR',
      summary: summary,
    );
    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 100), () async {
        await child.handle?.killImmediate();
      }),
    );

    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'pid': child.pid,
      'exitCode': exitCode,
      'exited': true,
    });
  }

  /// Force-terminates and settles all still-active child processes of [parentPid] ([D-204], [D-210]).
  Future<void> terminateActiveChildrenForParent(
    Pid parentPid, {
    String reason = 'PARENT_TURN_ENDED',
  }) =>
      _signalController.terminateActiveChildrenForParent(
        parentPid,
        reason: reason,
      );

  /// Disposes the host, terminating all active child workers and closing the host [ReceivePort].
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    if (identical(
      syscallGate.approvalGate.onApprovalWaitStart,
      _onApprovalWaitStart,
    )) {
      syscallGate.approvalGate.onApprovalWaitStart = null;
    }
    if (identical(
      syscallGate.approvalGate.onApprovalWaitEnd,
      _onApprovalWaitEnd,
    )) {
      syscallGate.approvalGate.onApprovalWaitEnd = null;
    }
    for (final task in _tasksById.values) {
      task.killedBySignal = true;
    }
    final allManaged = _children.values.toList(growable: false);
    if (allManaged.isNotEmpty) {
      await Future.wait<void>(
        allManaged.map((c) async {
          c.pcb.suspendController.releaseForTermination();
          if (!c.isCompleted) {
            await _killAndCompleteChild(
              c,
              reason: 'HOST_DISPOSED',
              errorCode: SyscallErrorCode.ecancelled.codeName,
              exitCode: 130,
              summary: 'Child process terminated because host was disposed.',
            );
          } else {
            await c.handle?.killImmediate();
          }
        }),
      );
    }
    await _ipcRouter.drainInFlightSyscalls();
    await _hostPortSub.cancel();
    _hostPort.close();
  }

  void _onChildWallTimeout(ManagedChild child) {
    if (child.isCompleted || child.isCompleting || child.isTimerPaused) {
      return;
    }
    unawaited(
      _killAndCompleteChild(
        child,
        reason: 'WALL_TIME_QUOTA_EXCEEDED',
        errorCode: SyscallErrorCode.edquot.codeName,
        exitCode: 77,
        summary:
            'Child process exceeded maxWallTimeMs (${child.pcb.quota.maxWallTimeMs}ms) and was terminated.',
      ),
    );
  }

  void _onApprovalWaitStart(Pid pid) {
    final child = _children[pid];
    if (child == null || child.isCompleted || child.isCompleting) {
      return;
    }
    child.updatePauseState(
      approvalPaused: true,
      onWallTimeout: () => _onChildWallTimeout(child),
      onHeartbeatTimeout: () => _onChildHeartbeatTimeout(child),
    );
  }

  void _onApprovalWaitEnd(Pid pid) {
    final child = _children[pid];
    if (child == null || child.isCompleted || child.isCompleting) {
      return;
    }
    child.updatePauseState(
      approvalPaused: false,
      onWallTimeout: () => _onChildWallTimeout(child),
      onHeartbeatTimeout: () => _onChildHeartbeatTimeout(child),
    );
  }

  void _onChildHeartbeatTimeout(ManagedChild child) {
    if (child.isCompleted || child.isHeartbeatPaused) {
      return;
    }
    unawaited(
      _killAndCompleteChild(
        child,
        reason: 'HEARTBEAT_TIMEOUT',
        errorCode: SyscallErrorCode.etimedout.codeName,
        exitCode: 124,
        summary:
            'Child process made no progress for ${child.heartbeatTimeoutMs}ms (heartbeat stall timeout) and was terminated.',
      ),
    );
  }

  Future<void> _handleWorkerDone(
    ManagedChild child,
    ChildWorkerExitReport report,
  ) async {
    await child.handle?.killImmediate();
    await _cleanupChildWorkspaceAndComplete(
      child,
      ok: report.ok,
      exitCode: report.exitCode,
      reason: report.reason,
      errorCode: report.errorCode,
      summary: report.summary,
    );
  }

  Future<void> _killAndCompleteChild(
    ManagedChild child, {
    required String reason,
    String? errorCode,
    required int exitCode,
    required String summary,
  }) async {
    child.cancelSource.cancel(reason);
    child.handle?.sendCancel(reason);
    await child.handle?.killImmediate();
    await _cleanupChildWorkspaceAndComplete(
      child,
      ok: false,
      exitCode: exitCode,
      reason: reason,
      errorCode: errorCode,
      summary: summary,
    );
  }

  Future<void> _cleanupChildWorkspaceAndComplete(
    ManagedChild child, {
    required bool ok,
    required int exitCode,
    required String reason,
    String? errorCode,
    required String summary,
  }) async {
    if (child.isCompleted || child.isCompleting) {
      return;
    }
    child.isCompleting = true;
    child.timers.stopAll();
    child.activeSyscall = null;
    child.pcb.memory.ephemeralSegment.clearAllEphemeral();
    syscallGate.approvalGate.clearForPid(child.pid);

    WorkspaceCleanupResult? cleanupRes;
    if (jjDriver != null && child.pcb.hasIsolatedJjWorkspace) {
      cleanupRes = await jjDriver!.cleanupWorkerWorkspace(
        workspaceName: child.pcb.jjWorkspaceName!,
        workspaceRoot: child.pcb.jjWorkspaceRoot!,
        workingChangeId: child.pcb.jjContext.workingChangeId,
        baseChangeId: child.pcb.jjContext.parentChangeId,
        abandonChange: !ok,
      );
    }

    await _supervisor.completeChildAndEvaluateSupervision(
      child,
      ok: ok,
      exitCode: exitCode,
      reason: reason,
      errorCode: errorCode,
      summary: summary,
      cleanupRes: cleanupRes,
    );
  }
}
