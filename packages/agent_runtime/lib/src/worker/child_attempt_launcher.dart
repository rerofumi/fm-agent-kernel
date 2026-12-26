import 'dart:async';
import 'dart:isolate';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';

import '../prompts/agent_prompts.dart';
import '../sub_agent_worker.dart';
import 'supervised_task_runner.dart';
import 'worker_ipc_router.dart';

/// Launches individual Ring 3 child worker attempts: derives attenuated CSpace
/// and VfsNamespace, allocates isolated `jj workspace` (delegating offline
/// `dart pub get` to [JjWorkspaceOps.runDartPubGetOfflineSafe]), registers the
/// child PCB, starts timers, and invokes [ChildWorkerBackend.spawn] ([D-1919]).
class ChildAttemptLauncher {
  const ChildAttemptLauncher({
    required this.processTable,
    required this.quotaLedger,
    required this.toolSchemaProvider,
    required this.jjDriver,
    required this.backend,
    required this.additionalExecRuleSummaries,
    required this.subprocessApprovalProfiles,
    required this.hostSendPortProvider,
    required this.ipcRouterProvider,
    required this.registerManagedChild,
    required this.onWallTimeout,
    required this.onHeartbeatTimeout,
    required this.onWorkerDone,
    required this.onKillAndComplete,
    this.childServiceCapabilitiesProvider,
    this.childServiceIndexProvider,
  });

  final KernelProcessTable processTable;
  final QuotaLedger quotaLedger;
  final List<SyscallToolSchema> Function(ProcessControlBlock pcb)
      toolSchemaProvider;
  final JjDriver? jjDriver;
  final ChildWorkerBackend backend;
  final List<String> additionalExecRuleSummaries;
  final Set<ProcessProfileId> subprocessApprovalProfiles;
  final SendPort Function() hostSendPortProvider;
  final WorkerIpcRouter Function() ipcRouterProvider;
  final void Function(ManagedChild child, LogicalSupervisedTask task)
      registerManagedChild;
  final void Function(ManagedChild child) onWallTimeout;
  final void Function(ManagedChild child) onHeartbeatTimeout;
  final Future<void> Function(ManagedChild child, ChildWorkerExitReport report)
      onWorkerDone;
  final Future<void> Function(
    ManagedChild child, {
    required String reason,
    String? errorCode,
    required int exitCode,
    required String summary,
  }) onKillAndComplete;
  final List<CapabilityEntry> Function(
    ProcessControlBlock parent,
    ProcessProfileId profile,
  )? childServiceCapabilitiesProvider;
  final String Function(ProcessControlBlock childPcb)?
      childServiceIndexProvider;

  /// Derives attenuated child CSpace for [spec] from [parent].
  SyscallResult<CapabilityTable> deriveChildCspaceForSpec({
    required ProcessControlBlock parent,
    required SpawnSpec spec,
    required CapHandle childHandle,
  }) {
    final bool effectiveAllowApproval;
    if (spec.allowUserApproval != null) {
      effectiveAllowApproval = spec.allowUserApproval!;
    } else if (spec.requestedRights != null) {
      effectiveAllowApproval =
          spec.requestedRights!.contains(CapRight.requestApproval);
    } else {
      effectiveAllowApproval = spec.profile.supportsUserApprovalOptIn &&
          subprocessApprovalProfiles.contains(spec.profile) &&
          parent.cspace.hasAnyRight(CapRight.requestApproval);
    }

    final derivedRes = parent.cspace.deriveForProfile(
      spec.profile,
      requestedRights: spec.requestedRights,
      allowUserApproval: effectiveAllowApproval,
      childHandle: childHandle,
    );
    if (!derivedRes.ok) {
      return derivedRes;
    }
    final childCspace = derivedRes.value!;
    final extraServiceCaps =
        childServiceCapabilitiesProvider?.call(parent, spec.profile) ??
            const <CapabilityEntry>[];
    for (final cap in extraServiceCaps) {
      childCspace.grant(cap);
    }
    return SyscallResult<CapabilityTable>.success(childCspace);
  }

  /// Constructs a terminated placeholder PCB used to settle quota on pre-launch failures.
  ProcessControlBlock buildTempSettlementPcb({
    required Pid childPid,
    required Pid parentPid,
    required String childName,
    required CapabilityTable childCspace,
    required ResourceQuota childQuota,
    required String sessionId,
    required ProcessProfileId profile,
  }) {
    return ProcessControlBlock(
      pid: childPid,
      parentPid: parentPid,
      name: childName,
      ring: ProtectionRing.ring3,
      state: ProcessState.terminated,
      cspace: childCspace,
      quota: childQuota,
      namespace: const VfsNamespace.empty(),
      memory: VirtualContextMemory(
        sessionId: sessionId,
        systemInstruction: PinnedSystemInstruction(
          instruction: '',
          tools: const <SyscallToolSchema>[],
        ),
      ),
      profile: profile,
    );
  }

  /// Launches a single attempt for [task].
  Future<SyscallResult<ManagedChild>> launchAttempt({
    required LogicalSupervisedTask task,
    required int attemptIndex,
    required Pid childPid,
    required ProcessControlBlock parent,
    required CapHandle childHandle,
    required CapabilityTable childCspace,
    required QuotaDonation donation,
    required ModelIdentifier model,
    String? baseChangeIdOverride,
  }) async {
    final spec = task.spec;
    final childName = (spec.name != null && spec.name!.trim().isNotEmpty)
        ? (attemptIndex == 1
            ? spec.name!.trim()
            : '${spec.name!.trim()}-r$attemptIndex')
        : '${spec.profile.wireValue}-$childPid';

    void settleFailedSpawnQuota() {
      final tempPcb = buildTempSettlementPcb(
        childPid: childPid,
        parentPid: parent.pid,
        childName: childName,
        childCspace: childCspace,
        childQuota: donation.childQuota,
        sessionId: task.sessionId,
        profile: spec.profile,
      );
      quotaLedger.settleChildExit(parent: parent, child: tempPcb);
    }

    // Allocate isolated jj workspace (if required) and derive child VfsNamespace ([D-211], [D-213], [D-307]).
    AllocatedWorkspace? allocatedWs;
    final VfsNamespace childNamespace;
    if (spec.profile.requiresIsolatedJjWorkspace && jjDriver != null) {
      final allocRes = await jjDriver!.allocateWorkerWorkspace(
        pid: childPid,
        sessionShortId: JjWorkspaceOps.sessionShortId(task.sessionId),
        baseChangeId: baseChangeIdOverride ??
            task.effectiveBaseChangeId ??
            (parent.hasIsolatedJjWorkspace
                ? parent.jjContext.workingChangeId
                : null),
        description: 'agent-os: $childName',
      );
      if (!allocRes.ok) {
        settleFailedSpawnQuota();
        return SyscallResult<ManagedChild>.failure(allocRes.error!);
      }
      allocatedWs = allocRes.value!;

      // Delegate offline pub dependency resolution to JjWorkspaceOps.runDartPubGetOfflineSafe ([D-307], [D-1919]).
      final pubRes = await JjWorkspaceOps.runDartPubGetOfflineSafe(
        workspaceRoot: allocatedWs.workspaceRoot,
      );
      if (!pubRes.ok) {
        await jjDriver!.cleanupWorkerWorkspace(
          workspaceName: allocatedWs.workspaceName,
          workspaceRoot: allocatedWs.workspaceRoot,
          workingChangeId: allocatedWs.workingChangeId,
          baseChangeId: allocatedWs.baseChangeId,
          abandonChange: true,
        );
        settleFailedSpawnQuota();
        return SyscallResult<ManagedChild>.failure(pubRes.error!);
      }

      final isolatedBaseNs = parent.namespace.withWorkspaceHostRoot(
        allocatedWs.workspaceRoot,
      );
      final nsRes = isolatedBaseNs.deriveForChild(
        allowedSubpaths: spec.allowedSubpaths,
      );
      if (!nsRes.ok) {
        await jjDriver!.cleanupWorkerWorkspace(
          workspaceName: allocatedWs.workspaceName,
          workspaceRoot: allocatedWs.workspaceRoot,
          workingChangeId: allocatedWs.workingChangeId,
          baseChangeId: allocatedWs.baseChangeId,
          abandonChange: true,
        );
        settleFailedSpawnQuota();
        return SyscallResult<ManagedChild>.failure(nsRes.error!);
      }
      childNamespace = nsRes.value!;
    } else if (spec.profile.mountsWorkspace) {
      final nsRes = parent.namespace.deriveForChild(
        allowedSubpaths: spec.allowedSubpaths,
      );
      if (!nsRes.ok) {
        settleFailedSpawnQuota();
        return SyscallResult<ManagedChild>.failure(nsRes.error!);
      }
      childNamespace = nsRes.value!;
    } else {
      childNamespace = const VfsNamespace.empty();
    }

    final childJjContext = allocatedWs != null
        ? JjTxContext(
            state: TxState.active,
            parentChangeId: allocatedWs.baseChangeId,
            workingChangeId: allocatedWs.workingChangeId,
            currentOpId: allocatedWs.currentOpId.isEmpty
                ? null
                : allocatedWs.currentOpId,
          )
        : JjTxContext();

    final canRequestApproval =
        childCspace.hasAnyRight(CapRight.requestApproval);
    // Ring 3 child priority: inherit `low` from low-priority parent, else `normal` ([D-816] §4.1).
    final childPriority = parent.executionPriority == ExecutionPriority.low
        ? ExecutionPriority.low
        : ExecutionPriority.normal;

    final baseInstruction = AgentPrompts.buildChildInstruction(
      profile: spec.profile,
      allowedSubpaths: childNamespace.allowedWorkspaceSubpaths,
      additionalExecRuleSummaries: additionalExecRuleSummaries,
      canRequestApproval: canRequestApproval,
    );

    // Construct child PCB with CSpace-filtered tool schemas ([D-213] §4.2, [D-711], [D-816], [D-3010]).
    final childPcb = ProcessControlBlock(
      pid: childPid,
      parentPid: parent.pid,
      name: childName,
      ring: ProtectionRing.ring3,
      state: ProcessState.ready,
      cspace: childCspace,
      quota: donation.childQuota,
      namespace: childNamespace,
      jjContext: childJjContext,
      memory: VirtualContextMemory(
        sessionId: task.sessionId,
        systemInstruction: PinnedSystemInstruction(
          instruction: baseInstruction,
          tools: const <SyscallToolSchema>[],
        ),
      ),
      profile: spec.profile,
      jjWorkspaceName: allocatedWs?.workspaceName,
      jjWorkspaceRoot: allocatedWs?.workspaceRoot,
      logicalTaskId: task.logicalTaskId,
      executionPriority: childPriority,
    );

    final filteredTools = toolSchemaProvider(childPcb);
    final serviceIndexBlock =
        childServiceIndexProvider?.call(childPcb).trim() ?? '';
    final childInstruction = serviceIndexBlock.isEmpty
        ? baseInstruction
        : '$baseInstruction\n\n$serviceIndexBlock\n';
    final initializedPcb = ProcessControlBlock(
      pid: childPid,
      parentPid: parent.pid,
      name: childName,
      ring: ProtectionRing.ring3,
      state: ProcessState.running,
      cspace: childCspace,
      quota: donation.childQuota,
      quotaUsage: childPcb.quotaUsage,
      namespace: childNamespace,
      jjContext: childPcb.jjContext,
      mailbox: childPcb.mailbox,
      memory: VirtualContextMemory(
        sessionId: task.sessionId,
        systemInstruction: PinnedSystemInstruction(
          instruction: childInstruction,
          tools: filteredTools,
        ),
      ),
      profile: spec.profile,
      jjWorkspaceName: allocatedWs?.workspaceName,
      jjWorkspaceRoot: allocatedWs?.workspaceRoot,
      logicalTaskId: task.logicalTaskId,
      executionPriority: childPriority,
    );

    final regRes = processTable.registerProcess(initializedPcb);
    if (!regRes.ok) {
      initializedPcb.state = ProcessState.terminated;
      if (allocatedWs != null && jjDriver != null) {
        await jjDriver!.cleanupWorkerWorkspace(
          workspaceName: allocatedWs.workspaceName,
          workspaceRoot: allocatedWs.workspaceRoot,
          workingChangeId: allocatedWs.workingChangeId,
          baseChangeId: allocatedWs.baseChangeId,
          abandonChange: true,
        );
      }
      quotaLedger.settleChildExit(parent: parent, child: initializedPcb);
      return SyscallResult<ManagedChild>.failure(regRes.error!);
    }

    initializedPcb.quotaUsage.markStarted();
    initializedPcb.memory.ephemeralSegment.currentUserInput = spec.taskPrompt;

    final managed = ManagedChild(
      pid: childPid,
      parentPid: parent.pid,
      capHandle: childHandle,
      sessionId: task.sessionId,
      pcb: initializedPcb,
      profile: spec.profile,
      model: model,
      reasoningEffort: task.initialReasoningEffort,
      taskPrompt: spec.taskPrompt,
      stopwatch: Stopwatch()..start(),
      logicalTask: task,
      attemptIndex: attemptIndex,
      remainingWallTimeMs: donation.childQuota.maxWallTimeMs,
      maxSteps: spec.maxSteps,
      heartbeatTimeoutMs: spec.heartbeatTimeoutMs,
    );
    registerManagedChild(managed, task);

    managed.startWallTimer(() => onWallTimeout(managed));
    managed.startHeartbeatTimer(() => onHeartbeatTimeout(managed));

    try {
      final directInvoker = ipcRouterProvider().createDirectInvoker(managed);
      final handle = await backend.spawn(
        ChildWorkerLaunchConfig(
          pid: childPid,
          capHandleId: childHandle.id,
          sessionId: task.sessionId,
          profile: spec.profile.wireValue,
          model: model.canonicalId,
          reasoningEffort: task.initialReasoningEffort?.wireValue,
          taskPrompt: spec.taskPrompt,
          maxSteps: spec.maxSteps,
          hostPort: hostSendPortProvider(),
          directInvoker: directInvoker,
          onWorkerDone: (report) {
            unawaited(onWorkerDone(managed, report));
          },
          onWorkerFatal: (error) {
            unawaited(
              onKillAndComplete(
                managed,
                reason: 'WORKER_CRASHED',
                errorCode: SyscallErrorCode.eio.codeName,
                exitCode: 1,
                summary: 'Child worker crashed with unhandled error: $error',
              ),
            );
          },
          diagnosticMode: task.diagnosticMode,
        ),
      );
      managed.handle = handle;
      if (managed.pendingControlPort != null) {
        attachWorkerControlPort(handle, managed.pendingControlPort!);
      }
      if (managed.isCompleted) {
        unawaited(handle.killImmediate());
      }
    } catch (e) {
      await onKillAndComplete(
        managed,
        reason: 'SPAWN_FAILED',
        errorCode: SyscallErrorCode.eio.codeName,
        exitCode: 1,
        summary: 'Failed to launch child worker: $e',
      );
      return SyscallResult<ManagedChild>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'SPAWN_FAILED',
          message: 'Failed to spawn child worker: $e',
          recoverable: true,
        ),
      );
    }

    return SyscallResult<ManagedChild>.success(managed);
  }
}
