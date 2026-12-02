import 'dart:async';
import 'dart:isolate';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';

import '../sub_agent_worker.dart';
import 'child_process_timers.dart';

/// Logical supervised task spanning an initial child attempt and any automatic
/// Supervisor retry attempts ([D-303], [D-315], [D-1313]).
class LogicalSupervisedTask {
  LogicalSupervisedTask({
    required this.logicalTaskId,
    required this.initialChildPid,
    required this.parentPid,
    required this.sessionId,
    required this.spec,
    required this.policy,
    required this.initialModel,
    this.initialReasoningEffort,
    required this.initialTaskMaxTokens,
    this.initialTaskMaxUncachedPromptTokens,
    required this.initialTaskMaxCostMicroUsd,
    required this.maxTotalSyscalls,
    required this.diagnosticMode,
    required this.totalStopwatch,
  });

  final String logicalTaskId;
  final Pid initialChildPid;
  final Pid parentPid;
  final String sessionId;
  final SpawnSpec spec;
  final SupervisionPolicy policy;
  final ModelIdentifier initialModel;
  final ReasoningEffort? initialReasoningEffort;
  final int? initialTaskMaxTokens;
  final int? initialTaskMaxUncachedPromptTokens;
  final int? initialTaskMaxCostMicroUsd;
  final int? maxTotalSyscalls;
  final String? diagnosticMode;
  final Stopwatch totalStopwatch;
  final Completer<ChildExitStatus> taskCompleter = Completer<ChildExitStatus>();
  final List<SupervisorAttemptRecord> attempts = <SupervisorAttemptRecord>[];

  String? effectiveBaseChangeId;
  ManagedChild? currentChild;
  int cumulativeConsumedTokens = 0;
  int cumulativeConsumedUncachedPromptTokens = 0;
  int cumulativeConsumedCostMicroUsd = 0;
  bool killedBySignal = false;
  bool reapedByWait = false;
}

/// Runtime state for one spawned Ring 3 child attempt ([D-210], [D-1313]).
class ManagedChild {
  ManagedChild({
    required this.pid,
    required this.parentPid,
    required this.capHandle,
    required this.sessionId,
    required this.pcb,
    required this.profile,
    required this.model,
    this.reasoningEffort,
    required this.taskPrompt,
    required Stopwatch stopwatch,
    required this.logicalTask,
    required this.attemptIndex,
    int? remainingWallTimeMs,
    required int maxSteps,
    required int heartbeatTimeoutMs,
  }) : timers = ChildProcessTimers(
          pcb: pcb,
          maxSteps: maxSteps,
          heartbeatTimeoutMs: heartbeatTimeoutMs,
          remainingWallTimeMs: remainingWallTimeMs,
          stopwatch: stopwatch,
        );

  final Pid pid;
  final Pid parentPid;
  final CapHandle capHandle;
  final String sessionId;
  final ProcessControlBlock pcb;
  final ProcessProfileId profile;
  final ModelIdentifier model;
  final ReasoningEffort? reasoningEffort;
  final String taskPrompt;
  final LogicalSupervisedTask logicalTask;
  final int attemptIndex;
  final ChildProcessTimers timers;
  final CancellationTokenSource cancelSource = CancellationTokenSource();
  final Completer<ChildExitStatus> exitCompleter = Completer<ChildExitStatus>();

  ChildWorkerHandle? handle;
  SendPort? controlSendPort;
  SendPort? pendingControlPort;

  int currentStep = 0;
  int totalSyscalls = 0;
  String? activeSyscall;
  String? lastSyscall;
  int consecutiveErrors = 0;
  String? lastErrorReason;
  ChildExitStatus? exitStatus;
  bool userTurnCommitted = false;
  int canonicalCallSeq = 0;
  bool isCompleting = false;
  bool isCompleted = false;
  final List<String> pendingStopConstraints = <String>[];

  Stopwatch get stopwatch => timers.stopwatch;
  int get heartbeatTimeoutMs => timers.heartbeatTimeoutMs;
  bool get isTimerPaused => timers.isTimerPaused;
  bool get isHeartbeatPaused => timers.isHeartbeatPaused;
  bool get isApprovalPaused => timers.isApprovalPaused;

  void updatePauseState({
    bool? sigstopPaused,
    bool? approvalPaused,
    required void Function() onWallTimeout,
    required void Function() onHeartbeatTimeout,
  }) {
    timers.updatePauseState(
      sigstopPaused: sigstopPaused,
      approvalPaused: approvalPaused,
      isCompleted: isCompleted,
      isCompleting: isCompleting,
      onWallTimeout: onWallTimeout,
      onHeartbeatTimeout: onHeartbeatTimeout,
    );
  }

  void startWallTimer(void Function() onTimeout) =>
      timers.startWallTimer(onTimeout, isCompleted: isCompleted);

  void startHeartbeatTimer(void Function() onTimeout) =>
      timers.startHeartbeatTimer(onTimeout, isCompleted: isCompleted);

  void recordHeartbeat(void Function() onTimeout) =>
      timers.recordHeartbeat(onTimeout, isCompleted: isCompleted);

  ChildHeartbeatSnapshot buildHeartbeatSnapshot() =>
      timers.buildHeartbeatSnapshot(
        isCompleted: isCompleted,
        currentStep: currentStep,
        totalSyscalls: totalSyscalls,
        activeSyscall: activeSyscall,
        lastSyscall: lastSyscall,
        consecutiveErrors: consecutiveErrors,
        lastErrorReason: lastErrorReason,
      );
}

/// Callback launching a fresh Supervisor retry attempt on [IsolateWorkerHost].
typedef SupervisedAttemptLauncher = Future<SyscallResult<ManagedChild>>
    Function({
  required LogicalSupervisedTask task,
  required int attemptIndex,
  required Pid childPid,
  required ProcessControlBlock parent,
  required CapHandle childHandle,
  required CapabilityTable childCspace,
  required QuotaDonation donation,
  required ModelIdentifier model,
});

/// Callback deriving attenuated child CSpace for a [SpawnSpec].
typedef ChildCspaceDeriver = SyscallResult<CapabilityTable> Function({
  required ProcessControlBlock parent,
  required SpawnSpec spec,
  required CapHandle childHandle,
});

/// Callback constructing a temporary PCB for failed-spawn quota settlement.
typedef TempSettlementPcbBuilder = ProcessControlBlock Function({
  required Pid childPid,
  required Pid parentPid,
  required String childName,
  required CapabilityTable childCspace,
  required ResourceQuota childQuota,
  required String sessionId,
  required ProcessProfileId profile,
});

/// Encapsulates Supervisor completion settlement, quota conservation accounting,
/// retry budget verification, `fallbackModel` selection, and process snapshots ([D-303], [D-315], [D-1313]).
class SupervisedTaskRunner {
  const SupervisedTaskRunner({
    required this.processTable,
    required this.syscallGate,
    required this.quotaLedger,
    required this.isHostDisposed,
    required this.deriveChildCspace,
    required this.buildTempSettlementPcb,
    required this.launchAttempt,
  });

  final KernelProcessTable processTable;
  final SyscallGate syscallGate;
  final QuotaLedger quotaLedger;
  final bool Function() isHostDisposed;
  final ChildCspaceDeriver deriveChildCspace;
  final TempSettlementPcbBuilder buildTempSettlementPcb;
  final SupervisedAttemptLauncher launchAttempt;

  /// Builds a live [ChildRunningSnapshot] for a still-active supervised task.
  ChildRunningSnapshot buildRunningTaskSnapshot(LogicalSupervisedTask task) {
    final child = task.currentChild;
    final bool isRetrying = child == null || child.isCompleted;
    final String state = isRetrying ? 'retrying' : child.pcb.state.name;
    final int consumedTokens = task.cumulativeConsumedTokens +
        ((child != null && !child.isCompleted)
            ? child.pcb.quotaUsage.totalTokensUsed
            : 0);
    final int consumedCostMicroUsd = task.cumulativeConsumedCostMicroUsd +
        ((child != null && !child.isCompleted)
            ? child.pcb.quotaUsage.costMicroUsdUsed
            : 0);
    return ChildRunningSnapshot(
      pid: child?.pid ?? task.initialChildPid,
      logicalTaskId: task.logicalTaskId,
      name: child?.pcb.name ?? task.spec.name ?? task.logicalTaskId,
      profile: task.spec.profile,
      state: state,
      model: child?.model.canonicalId ?? task.initialModel.canonicalId,
      reasoningEffort:
          (child?.reasoningEffort ?? task.initialReasoningEffort)?.wireValue,
      attemptIndex: child?.attemptIndex ?? (task.attempts.length + 1),
      maxWallTimeMs: task.spec.maxWallTimeMs,
      workspaceName: child?.pcb.jjWorkspaceName,
      baseChangeId: child?.pcb.jjContext.parentChangeId,
      workingChangeId: child?.pcb.jjContext.workingChangeId,
      consumedTokens: consumedTokens,
      consumedCostMicroUsd: consumedCostMicroUsd,
      heartbeat: child?.buildHeartbeatSnapshot(),
    );
  }

  /// Builds a JSON process-table snapshot entry for `_fm_agent_os/processes`.
  Map<String, dynamic> buildProcessSnapshotEntry(LogicalSupervisedTask task) {
    final child = task.currentChild;
    final completed = child?.exitStatus;
    final consumedTokens = task.cumulativeConsumedTokens +
        ((child != null && !child.isCompleted)
            ? child.pcb.quotaUsage.totalTokensUsed
            : 0);
    final consumedCostMicroUsd = task.cumulativeConsumedCostMicroUsd +
        ((child != null && !child.isCompleted)
            ? child.pcb.quotaUsage.costMicroUsdUsed
            : 0);
    return <String, dynamic>{
      'pid': child?.pid ?? task.initialChildPid,
      'logicalTaskId': task.logicalTaskId,
      'name': child?.pcb.name ?? task.spec.name ?? task.logicalTaskId,
      'profile': task.spec.profile.wireValue,
      'state': child != null
          ? (child.isCompleted
              ? (completed?.ok == true ? 'terminated' : 'failed')
              : child.pcb.state.name)
          : (task.taskCompleter.isCompleted ? 'terminated' : 'pending'),
      'model': child?.model.canonicalId ?? task.initialModel.canonicalId,
      if ((child?.reasoningEffort ?? task.initialReasoningEffort) != null)
        'reasoningEffort':
            (child?.reasoningEffort ?? task.initialReasoningEffort)!.wireValue,
      'maxWallTimeMs': task.spec.maxWallTimeMs,
      'workspaceName': completed?.workspaceName ?? child?.pcb.jjWorkspaceName,
      'baseChangeId':
          completed?.baseChangeId ?? child?.pcb.jjContext.parentChangeId,
      'workingChangeId':
          completed?.workingChangeId ?? child?.pcb.jjContext.workingChangeId,
      'finalCommitId': completed?.finalCommitId,
      'consumedTokens': consumedTokens,
      'consumedCostMicroUsd': consumedCostMicroUsd,
      'heartbeat': child?.buildHeartbeatSnapshot().toJson(),
      'attempts':
          task.attempts.map((a) => a.toJson()).toList(growable: false),
    };
  }

  /// Settles a completed child attempt against [quotaLedger], appends its
  /// [SupervisorAttemptRecord], and either completes [task] or launches the next
  /// Supervisor retry attempt with strict quota conservation ([D-303], [D-315]).
  Future<void> completeChildAndEvaluateSupervision(
    ManagedChild child, {
    required bool ok,
    required int exitCode,
    required String reason,
    String? errorCode,
    required String summary,
    WorkspaceCleanupResult? cleanupRes,
  }) async {
    if (child.isCompleted) {
      return;
    }
    child.isCompleted = true;
    child.timers.stopAll();
    child.activeSyscall = null;
    child.pcb.state = ProcessState.terminated;
    syscallGate.approvalGate.clearForPid(child.pid);

    final parent = processTable.getProcess(child.parentPid);
    if (parent != null) {
      quotaLedger.settleChildExit(parent: parent, child: child.pcb);
      parent.mailbox.enqueueControl(
        ControlSignalMessage(
          kind: ControlSignalKind.childExited,
          fromPid: child.pid,
          reason: reason,
          details: <String, dynamic>{
            'childPid': child.pid,
            'logicalTaskId': child.logicalTask.logicalTaskId,
            'attemptIndex': child.attemptIndex,
            'ok': ok,
            'exitCode': exitCode,
            'errorCode': ?errorCode,
          },
        ),
      );
    }

    final workingChangeId =
        cleanupRes?.finalChangeId ?? child.pcb.jjContext.workingChangeId;
    final finalCommitId = cleanupRes?.finalCommitId;
    final workspaceCleanedUp =
        cleanupRes?.cleanedUp ?? !child.pcb.hasIsolatedJjWorkspace;

    final attemptTokens = child.pcb.quotaUsage.totalTokensUsed;
    final attemptUncachedTokens = child.pcb.quotaUsage.uncachedPromptTokensUsed;
    final attemptCost = child.pcb.quotaUsage.costMicroUsdUsed;
    final task = child.logicalTask;
    task.cumulativeConsumedTokens += attemptTokens;
    task.cumulativeConsumedUncachedPromptTokens += attemptUncachedTokens;
    task.cumulativeConsumedCostMicroUsd += attemptCost;

    final attemptRecord = SupervisorAttemptRecord(
      attemptIndex: child.attemptIndex,
      pid: child.pid,
      model: child.model.canonicalId,
      workspaceName: child.pcb.jjWorkspaceName,
      baseChangeId: child.pcb.jjContext.parentChangeId,
      workingChangeId: workingChangeId,
      finalCommitId: finalCommitId,
      ok: ok,
      exitCode: exitCode,
      reason: reason,
      errorCode: errorCode,
      attemptConsumedTokens: attemptTokens,
      cumulativeConsumedTokens: task.cumulativeConsumedTokens,
      attemptConsumedCostMicroUsd: attemptCost,
      cumulativeConsumedCostMicroUsd: task.cumulativeConsumedCostMicroUsd,
      durationMs: child.stopwatch.elapsedMilliseconds,
      workspaceCleanedUp: workspaceCleanedUp,
    );
    task.attempts.add(attemptRecord);

    final attemptStatus = ChildExitStatus(
      pid: child.pid,
      name: child.pcb.name,
      profile: child.profile,
      ok: ok,
      exitCode: exitCode,
      reason: reason,
      errorCode: errorCode,
      summary: summary,
      consumedTokens: attemptTokens,
      consumedCostMicroUsd: attemptCost,
      durationMs: child.stopwatch.elapsedMilliseconds,
      logicalTaskId: task.logicalTaskId,
      workspaceName: child.pcb.jjWorkspaceName,
      baseChangeId: child.pcb.jjContext.parentChangeId,
      workingChangeId: workingChangeId,
      finalCommitId: finalCommitId,
      workspaceCleanedUp: workspaceCleanedUp,
      attempts: List<SupervisorAttemptRecord>.unmodifiable(task.attempts),
    );
    child.exitStatus = attemptStatus;
    if (!child.exitCompleter.isCompleted) {
      child.exitCompleter.complete(attemptStatus);
    }

    if (task.taskCompleter.isCompleted) {
      return;
    }

    void completeTask({
      required bool finalOk,
      required int finalExitCode,
      required String finalReason,
      String? finalErrorCode,
      required String finalSummary,
    }) {
      task.totalStopwatch.stop();
      final finalStatus = ChildExitStatus(
        pid: child.pid,
        name: child.pcb.name,
        profile: child.profile,
        ok: finalOk,
        exitCode: finalExitCode,
        reason: finalReason,
        errorCode: finalErrorCode,
        summary: finalSummary,
        consumedTokens: task.cumulativeConsumedTokens,
        consumedCostMicroUsd: task.cumulativeConsumedCostMicroUsd,
        durationMs: task.totalStopwatch.elapsedMilliseconds,
        logicalTaskId: task.logicalTaskId,
        workspaceName: child.pcb.jjWorkspaceName,
        baseChangeId: child.pcb.jjContext.parentChangeId,
        workingChangeId: workingChangeId,
        finalCommitId: finalCommitId,
        workspaceCleanedUp: workspaceCleanedUp,
        attempts: List<SupervisorAttemptRecord>.unmodifiable(task.attempts),
      );
      if (!task.taskCompleter.isCompleted) {
        task.taskCompleter.complete(finalStatus);
      }
    }

    if (ok) {
      completeTask(
        finalOk: true,
        finalExitCode: exitCode,
        finalReason: reason,
        finalErrorCode: errorCode,
        finalSummary: summary,
      );
      return;
    }

    if (isHostDisposed() ||
        task.killedBySignal ||
        isNonRetryableFailure(reason: reason, errorCode: errorCode)) {
      completeTask(
        finalOk: false,
        finalExitCode: exitCode,
        finalReason: reason,
        finalErrorCode: errorCode,
        finalSummary: summary,
      );
      return;
    }

    final policy = task.policy;
    if (policy.restart != RestartStrategy.onFailure ||
        child.attemptIndex >= 1 + policy.maxRetries) {
      completeTask(
        finalOk: false,
        finalExitCode: exitCode,
        finalReason: reason,
        finalErrorCode: errorCode,
        finalSummary: summary,
      );
      return;
    }

    if (parent == null || parent.state == ProcessState.terminated) {
      completeTask(
        finalOk: false,
        finalExitCode: exitCode,
        finalReason: 'PARENT_TERMINATED',
        finalErrorCode: SyscallErrorCode.eperm.codeName,
        finalSummary: summary,
      );
      return;
    }

    // Check logical task remaining budget and parent remaining budget ([D-315] §4.3, [D-907] §6.2).
    final int? remainingTokens = task.initialTaskMaxTokens != null
        ? (task.initialTaskMaxTokens! - task.cumulativeConsumedTokens)
        : null;
    final int? remainingUncachedTokens =
        task.initialTaskMaxUncachedPromptTokens != null
            ? (task.initialTaskMaxUncachedPromptTokens! -
                task.cumulativeConsumedUncachedPromptTokens)
            : null;
    final int? remainingCost = task.initialTaskMaxCostMicroUsd != null
        ? (task.initialTaskMaxCostMicroUsd! -
            task.cumulativeConsumedCostMicroUsd)
        : null;

    if (remainingTokens != null &&
        remainingTokens < SupervisionPolicy.minRetryTokenReserve) {
      completeTask(
        finalOk: false,
        finalExitCode: 77,
        finalReason: 'RETRY_BUDGET_EXHAUSTED',
        finalErrorCode: SyscallErrorCode.edquot.codeName,
        finalSummary:
            '$summary\n[Supervisor stopped: remaining token budget ($remainingTokens) < ${SupervisionPolicy.minRetryTokenReserve}]',
      );
      return;
    }
    if (remainingUncachedTokens != null && remainingUncachedTokens <= 0) {
      completeTask(
        finalOk: false,
        finalExitCode: 77,
        finalReason: 'UNCACHED_TOKEN_QUOTA_EXCEEDED',
        finalErrorCode: SyscallErrorCode.edquot.codeName,
        finalSummary:
            '$summary\n[Supervisor stopped: remaining uncached prompt token budget exhausted ($remainingUncachedTokens)]',
      );
      return;
    }
    if (remainingCost != null &&
        (remainingCost < 0 ||
            (task.initialTaskMaxCostMicroUsd! > 0 && remainingCost == 0))) {
      completeTask(
        finalOk: false,
        finalExitCode: 77,
        finalReason: 'COST_QUOTA_EXCEEDED',
        finalErrorCode: SyscallErrorCode.edquot.codeName,
        finalSummary:
            '$summary\n[Supervisor stopped: remaining cost budget exhausted ($remainingCost micro-USD)]',
      );
      return;
    }

    final parentAvailTokens = parent.quotaUsage.availableTokens(parent.quota);
    if (parentAvailTokens != null &&
        parentAvailTokens < SupervisionPolicy.minRetryTokenReserve) {
      completeTask(
        finalOk: false,
        finalExitCode: 77,
        finalReason: 'RETRY_BUDGET_EXHAUSTED',
        finalErrorCode: SyscallErrorCode.edquot.codeName,
        finalSummary:
            '$summary\n[Supervisor stopped: parent available tokens ($parentAvailTokens) < ${SupervisionPolicy.minRetryTokenReserve}]',
      );
      return;
    }
    final parentAvailUncached =
        parent.quotaUsage.availableUncachedPromptTokens(parent.quota);
    if (parentAvailUncached != null && parentAvailUncached <= 0) {
      completeTask(
        finalOk: false,
        finalExitCode: 77,
        finalReason: 'UNCACHED_TOKEN_QUOTA_EXCEEDED',
        finalErrorCode: SyscallErrorCode.edquot.codeName,
        finalSummary:
            '$summary\n[Supervisor stopped: parent available uncached prompt token budget exhausted ($parentAvailUncached)]',
      );
      return;
    }
    final parentAvailCost =
        parent.quotaUsage.availableCostMicroUsd(parent.quota);
    if (parentAvailCost != null &&
        parentAvailCost <= 0 &&
        (parent.quota.maxCostMicroUsd ?? 0) > 0) {
      completeTask(
        finalOk: false,
        finalExitCode: 77,
        finalReason: 'COST_QUOTA_EXCEEDED',
        finalErrorCode: SyscallErrorCode.edquot.codeName,
        finalSummary:
            '$summary\n[Supervisor stopped: parent available cost budget exhausted]',
      );
      return;
    }

    final nextAttemptIndex = child.attemptIndex + 1;
    final nextPid = processTable.allocateNextPid();
    final nextModelRaw = (policy.fallbackModel != null &&
            policy.fallbackModel!.trim().isNotEmpty)
        ? policy.fallbackModel!.trim()
        : task.initialModel.canonicalId;
    final nextModelRes = ModelIdentifier.parse(nextModelRaw);
    if (!nextModelRes.ok) {
      completeTask(
        finalOk: false,
        finalExitCode: exitCode,
        finalReason: reason,
        finalErrorCode: errorCode,
        finalSummary: summary,
      );
      return;
    }
    final nextModel = nextModelRes.value!;

    final nextDonationRes = quotaLedger.donateToChild(
      parent: parent,
      childPid: nextPid,
      requestedTokens: remainingTokens,
      requestedUncachedPromptTokens: remainingUncachedTokens,
      requestedCostMicroUsd: remainingCost,
      maxWallTimeMs: task.spec.maxWallTimeMs,
      maxTotalSyscalls: task.maxTotalSyscalls,
      maxSyscallCountPerTurn: task.spec.maxSteps * 8,
    );
    if (!nextDonationRes.ok) {
      completeTask(
        finalOk: false,
        finalExitCode: 77,
        finalReason: nextDonationRes.error!.reason,
        finalErrorCode: nextDonationRes.error!.code.codeName,
        finalSummary:
            '$summary\n[Supervisor retry donation failed: ${nextDonationRes.error!.message}]',
      );
      return;
    }

    final nextHandle = CapHandle('cap_${task.spec.profile.wireValue}');
    final nextCspaceRes = deriveChildCspace(
      parent: parent,
      spec: task.spec,
      childHandle: nextHandle,
    );
    if (!nextCspaceRes.ok) {
      final tempPcb = buildTempSettlementPcb(
        childPid: nextPid,
        parentPid: parent.pid,
        childName: '${task.spec.profile.wireValue}-$nextPid',
        childCspace: CapabilityTable(),
        childQuota: nextDonationRes.value!.childQuota,
        sessionId: task.sessionId,
        profile: task.spec.profile,
      );
      quotaLedger.settleChildExit(parent: parent, child: tempPcb);
      completeTask(
        finalOk: false,
        finalExitCode: exitCode,
        finalReason: nextCspaceRes.error!.reason,
        finalErrorCode: nextCspaceRes.error!.code.codeName,
        finalSummary: summary,
      );
      return;
    }

    final retryLaunchRes = await launchAttempt(
      task: task,
      attemptIndex: nextAttemptIndex,
      childPid: nextPid,
      parent: parent,
      childHandle: nextHandle,
      childCspace: nextCspaceRes.value!,
      donation: nextDonationRes.value!,
      model: nextModel,
    );
    if (!retryLaunchRes.ok) {
      completeTask(
        finalOk: false,
        finalExitCode: 1,
        finalReason: retryLaunchRes.error!.reason,
        finalErrorCode: retryLaunchRes.error!.code.codeName,
        finalSummary:
            '$summary\n[Supervisor retry launch failed: ${retryLaunchRes.error!.message}]',
      );
      return;
    }

    final nextManaged = retryLaunchRes.value!;
    parent.mailbox.enqueueControl(
      ControlSignalMessage(
        kind: ControlSignalKind.sigcont,
        fromPid: nextManaged.pid,
        reason: 'SUPERVISOR_RETRY',
        details: <String, dynamic>{
          'logicalTaskId': task.logicalTaskId,
          'attemptIndex': nextAttemptIndex,
          'failedPid': child.pid,
          'failedChangeId': workingChangeId,
          'nextPid': nextManaged.pid,
          'nextChangeId': nextManaged.pcb.jjContext.workingChangeId,
          'nextModel': nextModel.canonicalId,
          'attemptConsumedTokens': attemptTokens,
          'cumulativeConsumedTokens': task.cumulativeConsumedTokens,
        },
      ),
    );
  }

  static bool isNonRetryableFailure({
    required String reason,
    String? errorCode,
  }) {
    const nonRetryableReasons = <String>{
      'KILLED_BY_SIGNAL',
      'CANCELLED',
      'PARENT_TURN_ENDED',
      'HOST_DISPOSED',
      'TOKEN_QUOTA_EXCEEDED',
      'UNCACHED_TOKEN_QUOTA_EXCEEDED',
      'COST_QUOTA_EXCEEDED',
      'RETRY_BUDGET_EXHAUSTED',
    };
    return nonRetryableReasons.contains(reason);
  }

  /// Checks post-inference token/uncached-token/cost quotas before executing child tool calls ([D-214] §5.3(3)).
  static SyscallError? checkPostUsageQuota(ProcessControlBlock pcb) {
    final quota = pcb.quota;
    final usage = pcb.quotaUsage;
    if (quota.maxTotalTokens != null &&
        usage.totalTokensUsed >= quota.maxTotalTokens!) {
      return SyscallError(
        code: SyscallErrorCode.edquot,
        reason: 'TOKEN_QUOTA_EXCEEDED',
        message:
            'Child token quota reached after inference (${usage.totalTokensUsed}/${quota.maxTotalTokens}).',
        recoverable: false,
        details: <String, dynamic>{
          'totalTokensUsed': usage.totalTokensUsed,
          'maxTotalTokens': quota.maxTotalTokens,
        },
      );
    }
    if (quota.maxUncachedPromptTokens != null &&
        usage.uncachedPromptTokensUsed >= quota.maxUncachedPromptTokens!) {
      return SyscallError(
        code: SyscallErrorCode.edquot,
        reason: 'UNCACHED_TOKEN_QUOTA_EXCEEDED',
        message:
            'Child uncached prompt token quota reached after inference (${usage.uncachedPromptTokensUsed}/${quota.maxUncachedPromptTokens}).',
        recoverable: false,
        details: <String, dynamic>{
          'uncachedPromptTokensUsed': usage.uncachedPromptTokensUsed,
          'maxUncachedPromptTokens': quota.maxUncachedPromptTokens,
        },
      );
    }
    if (quota.maxCostMicroUsd != null &&
        usage.costMicroUsdUsed >= quota.maxCostMicroUsd!) {
      return SyscallError(
        code: SyscallErrorCode.edquot,
        reason: 'COST_QUOTA_EXCEEDED',
        message:
            'Child cost quota reached after inference (${usage.costMicroUsdUsed}/${quota.maxCostMicroUsd} micro-USD).',
        recoverable: false,
        details: <String, dynamic>{
          'costMicroUsdUsed': usage.costMicroUsdUsed,
          'maxCostMicroUsd': quota.maxCostMicroUsd,
        },
      );
    }
    return null;
  }
}
