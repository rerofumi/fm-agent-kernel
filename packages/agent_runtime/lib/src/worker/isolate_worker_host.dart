import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../memory_turn_recorder.dart';
import '../prompts/agent_prompts.dart';
import '../sub_agent_worker.dart';
import 'child_ipc_protocol.dart';
import 'supervised_task_runner.dart';

export 'child_ipc_protocol.dart';
export 'child_process_timers.dart';
export 'supervised_task_runner.dart';

/// Builds CSpace-filtered [SyscallToolSchema] list for a given [ProcessControlBlock] ([D-213] §4.2).
typedef ToolSchemaFilterForPcb = List<SyscallToolSchema> Function(
  ProcessControlBlock pcb,
);

/// Host-side Microkernel IPC Server managing Ring 3 child [Isolate] lifecycle,
/// RPC syscall routing, wall-time/heartbeat enforcement, and [QuotaLedger] settlement ([D-210]..[D-214], [D-1313]).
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
    List<String> additionalExecRuleSummaries = const <String>[],
    Set<ProcessProfileId> subprocessApprovalProfiles =
        const <ProcessProfileId>{},
  })  : additionalExecRuleSummaries =
            List<String>.unmodifiable(additionalExecRuleSummaries),
        subprocessApprovalProfiles =
            Set<ProcessProfileId>.unmodifiable(subprocessApprovalProfiles) {
    _supervisor = SupervisedTaskRunner(
      processTable: processTable,
      syscallGate: syscallGate,
      quotaLedger: quotaLedger,
      isHostDisposed: () => _disposed,
      deriveChildCspace: _deriveChildCspaceForSpec,
      buildTempSettlementPcb: _buildTempSettlementPcb,
      launchAttempt: _launchAttempt,
    );
    _hostPort = ReceivePort();
    _hostPortSub = _hostPort.listen(_onIsolateMessage);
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
  final List<String> additionalExecRuleSummaries;
  final Set<ProcessProfileId> subprocessApprovalProfiles;

  late final SupervisedTaskRunner _supervisor;
  late final ReceivePort _hostPort;
  late final StreamSubscription<dynamic> _hostPortSub;

  final Map<Pid, ManagedChild> _children = <Pid, ManagedChild>{};
  final Map<String, LogicalSupervisedTask> _tasksById =
      <String, LogicalSupervisedTask>{};
  final Map<Pid, LogicalSupervisedTask> _tasksByPid =
      <Pid, LogicalSupervisedTask>{};
  final Set<Future<void>> _inFlightSyscalls = <Future<void>>{};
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
    // explicit sys_spawn value (including "default" -> null) > parent turn inheritance > null.
    final ReasoningEffort? resolvedReasoningEffort =
        spec.hasExplicitReasoningEffort
            ? spec.reasoningEffort
            : parentCurrentReasoningEffortProvider?.call();

    // 4. Derive attenuated child CSpace ([D-213], [D-707]).
    final childHandle = CapHandle('cap_${spec.profile.wireValue}');
    final cspaceRes = _deriveChildCspaceForSpec(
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
        final tempPcb = _buildTempSettlementPcb(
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

    final launchRes = await _launchAttempt(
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

  SyscallResult<CapabilityTable> _deriveChildCspaceForSpec({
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
      effectiveAllowApproval =
          spec.profile.supportsUserApprovalOptIn &&
          subprocessApprovalProfiles.contains(spec.profile) &&
          parent.cspace.hasAnyRight(CapRight.requestApproval);
    }

    return parent.cspace.deriveForProfile(
      spec.profile,
      requestedRights: spec.requestedRights,
      allowUserApproval: effectiveAllowApproval,
      childHandle: childHandle,
    );
  }

  ProcessControlBlock _buildTempSettlementPcb({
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

  Future<SyscallResult<ManagedChild>> _launchAttempt({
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
      final tempPcb = _buildTempSettlementPcb(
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

      // Run offline pub dependency resolution when pubspec.yaml exists in the nested workspace ([D-307], OM-301).
      final pubspecFile = File(p.join(allocatedWs.workspaceRoot, 'pubspec.yaml'));
      if (pubspecFile.existsSync()) {
        try {
          final pubRes = await Process.run(
            'dart',
            const <String>['pub', 'get', '--offline'],
            workingDirectory: allocatedWs.workspaceRoot,
            runInShell: false,
            environment: Win32JobExecDriver.buildSanitizedEnvironment(),
          ).timeout(const Duration(seconds: 60));
          if (pubRes.exitCode != 0) {
            await jjDriver!.cleanupWorkerWorkspace(
              workspaceName: allocatedWs.workspaceName,
              workspaceRoot: allocatedWs.workspaceRoot,
              workingChangeId: allocatedWs.workingChangeId,
              baseChangeId: allocatedWs.baseChangeId,
              abandonChange: true,
            );
            settleFailedSpawnQuota();
            return SyscallResult<ManagedChild>.failure(
              SyscallError(
                code: SyscallErrorCode.eio,
                reason: 'PUB_GET_OFFLINE_FAILED',
                message:
                    'dart pub get --offline failed in ${allocatedWs.workspaceRoot} (exit=${pubRes.exitCode}): ${pubRes.stderr}',
                recoverable: true,
              ),
            );
          }
        } on Object catch (e) {
          await jjDriver!.cleanupWorkerWorkspace(
            workspaceName: allocatedWs.workspaceName,
            workspaceRoot: allocatedWs.workspaceRoot,
            workingChangeId: allocatedWs.workingChangeId,
            baseChangeId: allocatedWs.baseChangeId,
            abandonChange: true,
          );
          settleFailedSpawnQuota();
          return SyscallResult<ManagedChild>.failure(
            SyscallError(
              code: SyscallErrorCode.eio,
              reason: 'PUB_GET_OFFLINE_FAILED',
              message: 'dart pub get --offline threw error: $e',
              recoverable: true,
            ),
          );
        }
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

    // Construct child PCB with CSpace-filtered tool schemas ([D-213] §4.2, [D-711], [D-816]).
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
          instruction: AgentPrompts.buildChildInstruction(
            profile: spec.profile,
            allowedSubpaths: childNamespace.allowedWorkspaceSubpaths,
            additionalExecRuleSummaries: additionalExecRuleSummaries,
            canRequestApproval: canRequestApproval,
          ),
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
          instruction: AgentPrompts.buildChildInstruction(
            profile: spec.profile,
            allowedSubpaths: childNamespace.allowedWorkspaceSubpaths,
            additionalExecRuleSummaries: additionalExecRuleSummaries,
            canRequestApproval: canRequestApproval,
          ),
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
    _children[childPid] = managed;
    _tasksByPid[childPid] = task;
    task.currentChild = managed;
    _spawnedChildrenCount += 1;

    managed.startWallTimer(() => _onChildWallTimeout(managed));
    managed.startHeartbeatTimer(() => _onChildHeartbeatTimeout(managed));

    try {
      final directInvoker = _HostDirectSyscallInvoker(
        host: this,
        child: managed,
      );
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
          hostPort: _hostPort.sendPort,
          directInvoker: directInvoker,
          onWorkerDone: (report) {
            unawaited(_handleWorkerDone(managed, report));
          },
          onWorkerFatal: (error) {
            unawaited(
              _killAndCompleteChild(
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
      await _killAndCompleteChild(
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
      task = _tasksById[logicalTaskId.trim()];
    } else if (pid != null) {
      task = _tasksByPid[pid];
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
            for (final child in _children.values) {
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
            for (final child in _children.values) {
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

    final child = _children[targetPid] ?? _tasksByPid[targetPid]?.currentChild;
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
          onWallTimeout: () => _onChildWallTimeout(child),
          onHeartbeatTimeout: () => _onChildHeartbeatTimeout(child),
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
          onWallTimeout: () => _onChildWallTimeout(child),
          onHeartbeatTimeout: () => _onChildHeartbeatTimeout(child),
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
      final activeTasks = _tasksById.values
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
            await _killAndCompleteChild(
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

    final task = _tasksByPid[targetPid];
    if (task != null) {
      task.killedBySignal = true;
    }
    final child = _children[targetPid] ?? task?.currentChild;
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
    await _killAndCompleteChild(
      child,
      reason: reason,
      errorCode: SyscallErrorCode.ecancelled.codeName,
      exitCode: 137,
      summary: 'Child process terminated by SIGKILL ($reason).',
    );
  }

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
    // Ensure the worker Isolate exits promptly even if it doesn't follow up with worker_done.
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
  ///
  /// Wired to `LeadAgent.onTurnExitCleanup` so zero orphan Isolates remain after any turn.
  Future<void> terminateActiveChildrenForParent(
    Pid parentPid, {
    String reason = 'PARENT_TURN_ENDED',
  }) async {
    final activeTasks = _tasksById.values
        .where((t) => t.parentPid == parentPid && !t.taskCompleter.isCompleted)
        .toList(growable: false);
    for (final task in activeTasks) {
      task.killedBySignal = true;
    }
    final active = _children.values
        .where((c) => c.parentPid == parentPid && !c.isCompleted)
        .toList(growable: false);
    if (active.isEmpty) {
      return;
    }
    await Future.wait<void>(
      active.map((c) {
        c.pcb.suspendController.releaseForTermination();
        return _killAndCompleteChild(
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
    if (_inFlightSyscalls.isNotEmpty) {
      await Future.wait<void>(
        List<Future<void>>.from(_inFlightSyscalls),
      ).timeout(const Duration(seconds: 2), onTimeout: () => <void>[]);
    }
    await _hostPortSub.cancel();
    _hostPort.close();
  }

  void _onIsolateMessage(dynamic message) {
    if (message is! Map) {
      return;
    }
    final type = message['type'];
    final pid = message['pid'];
    if (pid is! int) {
      return;
    }
    final child = _children[pid];
    if (child == null) {
      return;
    }

    switch (type) {
      case ChildIpcProtocol.typeWorkerReady:
        final port = message['controlPort'];
        if (port is SendPort) {
          child.controlSendPort = port;
          if (child.handle != null) {
            attachWorkerControlPort(child.handle!, port);
          } else {
            child.pendingControlPort = port;
          }
        }
        child.recordHeartbeat(() => _onChildHeartbeatTimeout(child));
      case ChildIpcProtocol.typeSyscallReq:
        final reqId = message['reqId'];
        final name = message['name'];
        final rawArgs = message['args'];
        final canonicalCallId = message['canonicalCallId'] as String?;
        if (reqId is! int || name is! String) {
          return;
        }
        final args = rawArgs is Map
            ? deepCopyJsonMap(rawArgs)
            : const <String, dynamic>{};
        late final Future<void> task;
        task = _handleRemoteSyscallReq(
          child: child,
          reqId: reqId,
          name: name,
          args: args,
          canonicalCallId: canonicalCallId,
        ).whenComplete(() => _inFlightSyscalls.remove(task));
        _inFlightSyscalls.add(task);
        unawaited(task);
      case ChildIpcProtocol.typeAbortRemainingToolCalls:
        final rawCalls = message['remainingCalls'];
        final rawErr = message['error'];
        if (rawCalls is List && rawErr is Map) {
          final calls = rawCalls
              .whereType<Map<dynamic, dynamic>>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList(growable: false);
          final err = ChildIpcProtocol.decodeSyscallErrorMap(
            Map<String, dynamic>.from(rawErr),
          );
          turnRecorder.appendAbortedWireToolResults(child.pcb.memory, calls, err);
        }
      case ChildIpcProtocol.typeWorkerDone:
        final report = ChildWorkerExitReport(
          ok: message['ok'] == true,
          exitCode: (message['exitCode'] as int?) ?? 0,
          reason: (message['reason'] as String?) ?? 'EXITED_NORMALLY',
          errorCode: message['errorCode'] as String?,
          summary: (message['summary'] as String?) ?? '',
        );
        unawaited(_handleWorkerDone(child, report));
      case ChildIpcProtocol.typeWorkerFatal:
        final err = (message['error'] as String?) ?? 'Unknown isolate error';
        unawaited(
          _killAndCompleteChild(
            child,
            reason: 'WORKER_CRASHED',
            errorCode: SyscallErrorCode.eio.codeName,
            exitCode: 1,
            summary: 'Child worker crashed with unhandled error: $err',
          ),
        );
    }
  }

  Future<void> _handleRemoteSyscallReq({
    required ManagedChild child,
    required int reqId,
    required String name,
    required Map<String, dynamic> args,
    String? canonicalCallId,
  }) async {
    final res = await _executeChildSyscall(
      child: child,
      name: name,
      args: args,
      canonicalCallId: canonicalCallId,
    );
    final port = child.controlSendPort;
    if (port == null || (child.isCompleted && name != 'sys_exit')) {
      return;
    }
    port.send(
      ChildIpcProtocol.buildSyscallResponse(reqId: reqId, result: res),
    );
  }

  Future<SyscallResult<Map<String, dynamic>>> _executeChildSyscall({
    required ManagedChild child,
    required String name,
    required Map<String, dynamic> args,
    String? canonicalCallId,
  }) async {
    if (child.isCompleted || child.cancelSource.token.isCancelled) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.ecancelled,
          reason: 'CANCELLED',
          message: 'Child process is already terminated or cancelled.',
          recoverable: false,
        ),
      );
    }

    // Host-side ReAct step-boundary suspend & SIGCONT constraint injection hook ([D-312], [D-313], [D-1313]).
    if (name == 'sys_llm_chat') {
      final canContinue = await turnRecorder.awaitSuspendAndInjectConstraints(
        child.pcb,
        isPromptCommitted: child.userTurnCommitted,
        fallbackUserInput: child.taskPrompt,
        cancelToken: child.cancelSource.token,
        isTerminated: () => child.isCompleted,
        onPaused: () => child.updatePauseState(
          sigstopPaused: true,
          onWallTimeout: () => _onChildWallTimeout(child),
          onHeartbeatTimeout: () => _onChildHeartbeatTimeout(child),
        ),
        onResumed: () => child.updatePauseState(
          sigstopPaused: false,
          onWallTimeout: () => _onChildWallTimeout(child),
          onHeartbeatTimeout: () => _onChildHeartbeatTimeout(child),
        ),
      );
      if (!canContinue) {
        return const SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.ecancelled,
            reason: 'CANCELLED',
            message: 'Child process cancelled while suspended.',
            recoverable: true,
          ),
        );
      }

      child.currentStep =
          (args['turnIndex'] as num?)?.toInt() ?? (child.currentStep + 1);
      child.activeSyscall = 'sys_llm_chat';
      child.recordHeartbeat(() => _onChildHeartbeatTimeout(child));
    } else {
      child.activeSyscall = name;
      child.recordHeartbeat(() => _onChildHeartbeatTimeout(child));
    }

    final ctx = SyscallContext(
      pid: child.pid,
      capHandle: child.capHandle,
      sessionId: child.sessionId,
      cancelToken: child.cancelSource.token,
      executionPriority: child.pcb.executionPriority,
    );

    var effectiveArgs = args;
    if (name == 'sys_llm_chat') {
      final rawSessionUuid = args['sessionUuid'];
      if (rawSessionUuid is! String || rawSessionUuid.trim().isEmpty) {
        effectiveArgs = <String, dynamic>{
          ...args,
          'sessionUuid': SubAgentWorker.deriveChildSessionUuid(
            parentSessionId: child.sessionId,
            pid: child.pid,
          ),
        };
      }
    }

    final res = await syscallGate.invoke(
      ctx,
      SyscallRequest(name: name, args: effectiveArgs),
    );

    if (!child.isCompleted || (name == 'sys_exit' && res.ok)) {
      child.totalSyscalls += 1;
      child.activeSyscall = null;
      child.lastSyscall = name;
      if (!res.ok) {
        child.consecutiveErrors += 1;
        child.lastErrorReason = res.error?.reason;
      } else if (name != 'sys_llm_chat') {
        child.consecutiveErrors = 0;
        child.lastErrorReason = null;
      }
      if (!child.isCompleted) {
        child.recordHeartbeat(() => _onChildHeartbeatTimeout(child));
      }
    }

    if (name == 'sys_llm_chat') {
      if (!res.ok) {
        return res;
      }
      final payload = Map<String, dynamic>.from(
        res.value ?? const <String, dynamic>{},
      );
      child.userTurnCommitted = turnRecorder.commitInitialUserPromptIfNeeded(
        child.pcb.memory,
        alreadyCommitted: child.userTurnCommitted,
        fallbackUserInput: child.taskPrompt,
      );

      final recorded = turnRecorder.recordAssistantStep(
        child.pcb.memory,
        payload,
        model: child.model,
        nextCallSeq: () => ++child.canonicalCallSeq,
      );
      payload['toolCalls'] = recorded.wireToolCalls;

      // [D-214] §5.3(3): Enforce post-usage token/cost quota before executing further tool calls.
      if (recorded.canonicalCalls.isNotEmpty) {
        final postQuotaErr = SupervisedTaskRunner.checkPostUsageQuota(child.pcb);
        if (postQuotaErr != null) {
          turnRecorder.appendAbortedToolResults(
            child.pcb.memory,
            recorded.canonicalCalls,
            postQuotaErr,
          );
          payload['postUsageQuotaError'] = postQuotaErr.toJson();
        }
      }

      return SyscallResult<Map<String, dynamic>>.success(payload);
    }

    if (canonicalCallId != null) {
      turnRecorder.recordToolResult(
        child.pcb.memory,
        callId: canonicalCallId,
        toolName: name,
        args: args,
        result: res,
      );
    }

    return res;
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

class _HostDirectSyscallInvoker implements RemoteSyscallInvoker {
  _HostDirectSyscallInvoker({
    required this.host,
    required this.child,
  });

  final IsolateWorkerHost host;
  final ManagedChild child;

  @override
  Future<SyscallResult<Map<String, dynamic>>> invoke(
    String name,
    Map<String, dynamic> args, {
    String? canonicalCallId,
  }) {
    late final Future<SyscallResult<Map<String, dynamic>>> task;
    task = host
        ._executeChildSyscall(
          child: child,
          name: name,
          args: args,
          canonicalCallId: canonicalCallId,
        )
        .whenComplete(() => host._inFlightSyscalls.remove(task));
    host._inFlightSyscalls.add(task);
    return task;
  }

  @override
  Future<void> abortRemainingToolCalls(
    List<Map<String, dynamic>> remainingCalls,
    SyscallError abortError,
  ) async {
    host.turnRecorder.appendAbortedWireToolResults(
      child.pcb.memory,
      remainingCalls,
      abortError,
    );
  }
}
