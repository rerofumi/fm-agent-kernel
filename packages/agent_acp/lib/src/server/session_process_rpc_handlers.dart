import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';

import '../json_rpc_peer.dart';
import 'acp_rpc_params.dart';

/// Handles ACP status, runtime settings, process signal/list RPCs, and `session/cancel` notifications ([D-1921]).
class SessionProcessRpcHandlers {
  const SessionProcessRpcHandlers(this.host);

  final AcpServerHost host;

  Future<Map<String, dynamic>> onStatus(Map<String, dynamic> params) async {
    final queueStatus = <String, dynamic>{
      for (final entry in host.providerQueue.snapshotStatus().entries)
        entry.key: entry.value.toJson(),
    };

    // Daemon-wide diagnostics when `sessionId` is omitted (`TA-02`, [D-816] §4.4).
    if (!params.containsKey('sessionId') || params['sessionId'] == null) {
      var pending = 0;
      var running = 0;
      var conflictPending = 0;
      for (final home in host.knownAgentHomeDirs) {
        final counts =
            await host.backgroundJobEngine.statusCountsForAgentHome(home);
        pending += counts['pending'] ?? 0;
        running += counts['running'] ?? 0;
        conflictPending += counts['conflictPending'] ?? 0;
      }
      final serviceStatus = _mergeServiceStatus(host.mountedServices);
      return <String, dynamic>{
        'daemonPid': pid,
        'activeSessionCount': host.actorManager.activeSessionCount,
        'evictedSessionCount': host.actorManager.evictedSessionCount,
        'providerQueue': queueStatus,
        'mountedServices': host.serviceRegistry.buildMountedServicesReport(),
        ...serviceStatus,
        'runtimeSettings': host.getRuntimeSettingsJson(),
        'backgroundJobs': <String, int>{
          'pending': pending,
          'running': running,
          'conflictPending': conflictPending,
        },
      };
    }

    final session = await host.requireOrReloadSession(params);
    final jjInfo = await session.bootstrap.jjDriver.getAuditInfo();
    final tx = session.bootstrap.pcb.jjContext;
    final effortResolver = session.bootstrap.reasoningEffortResolver;
    final effortDetail = effortResolver.resolveDetailed().value;
    final modelResolver = session.bootstrap.modelResolver;
    final resolvedModel = modelResolver.resolveDetailed();
    final primarySessionModel = <String, dynamic>{
      'effectiveModel': resolvedModel.ok
          ? resolvedModel.value!.model.canonicalId
          : modelResolver.effectiveModelString(),
      'selectedLayer': resolvedModel.ok
          ? resolvedModel.value!.layer.wireValue
          : 'policy_blocked',
      'sessionSelectedModel': modelResolver.sessionSelectedModel,
    };
    return <String, dynamic>{
      'daemonPid': pid,
      'sessionId': session.sessionId,
      'executionRoots': session.bootstrap.executionRoots.toJson(),
      'sessionKey': session.managed.sessionKey.toJson(),
      'runPhase': session.bootstrap.runPhase.wireValue,
      'snapshotGeneration': session.bootstrap.snapshotGeneration,
      'suspended': session.managed.isSuspended,
      'pendingInput': session.managed.pendingInput?.toJson(),
      'blockReport': session.managed.blockReport?.toJson(),
      'model': session.bootstrap.modelResolver.effectiveModelString(),
      'selectedReasoningEffort': effortResolver.sessionSelectedWireValue,
      'reasoningEffort': effortDetail?.effort?.wireValue,
      'reasoningEffortLayer':
          (effortDetail?.layer ?? ReasoningEffortResolutionLayer.unspecified)
              .wireValue,
      'modeId': session.modeId,
      'jjChangeId': jjInfo.jjChangeId,
      'jjOpId': jjInfo.jjOpId,
      'txState': tx.state.name,
      'baseOpId': tx.baseOpId,
      'parentChangeId': tx.parentChangeId,
      'totalTokensUsed': session.bootstrap.pcb.quotaUsage.totalTokensUsed,
      'activeChildProcesses':
          session.bootstrap.pcb.quotaUsage.activeChildProcesses,
      'spawnedChildrenCount':
          session.bootstrap.workerHost?.spawnedChildrenCount ?? 0,
      ...session.mapper.buildTurnSummaryPagingMeta(
        session.bootstrap.pcb.memory,
      ),
      'providerQueue': queueStatus,
      'mountedServices': host.serviceRegistry.buildMountedServicesReport(
        cspace: session.bootstrap.pcb.cspace,
      ),
      ..._mergeServiceStatus(
        host.mountedServices,
        session: session.managed,
      ),
      'runtimeSettings': host.getRuntimeSettingsJson(),
      'primarySessionModel': primarySessionModel,
      'configOptions': session.buildConfigOptions(),
    };
  }

  /// Returns current daemon runtime step limits and startup model settings ([D-1505], [D-1513]).
  Map<String, dynamic> onRuntimeSettingsGet(Map<String, dynamic> params) {
    final reader = AcpRpcParams(params);
    reader.optionalNonEmptyString('sessionId');
    return host.getRuntimeSettingsJson();
  }

  /// Atomically updates chat/kanban ReAct step limits and resynchronizes all resident sessions ([D-1505], [D-1513]).
  Map<String, dynamic> onRuntimeSettingsSet(Map<String, dynamic> params) {
    final reader = AcpRpcParams(params);
    reader.optionalNonEmptyString('sessionId');
    const invalidStepsData = <String, dynamic>{
      'code': 'EINVAL',
      'reason': 'INVALID_MAX_STEPS',
    };
    final chatMaxSteps = reader.optionalInt(
      'chatMaxStepsPerTurn',
      min: LeadAgent.minAllowedStepsPerTurn,
      max: LeadAgent.maxAllowedStepsPerTurn,
      message:
          'EINVAL: INVALID_MAX_STEPS: chatMaxStepsPerTurn must be an integer between ${LeadAgent.minAllowedStepsPerTurn} and ${LeadAgent.maxAllowedStepsPerTurn}.',
      data: invalidStepsData,
    );
    final kanbanMaxSteps = reader.optionalInt(
      'kanbanMaxStepsPerTurn',
      min: LeadAgent.minAllowedStepsPerTurn,
      max: LeadAgent.maxAllowedStepsPerTurn,
      message:
          'EINVAL: INVALID_MAX_STEPS: kanbanMaxStepsPerTurn must be an integer between ${LeadAgent.minAllowedStepsPerTurn} and ${LeadAgent.maxAllowedStepsPerTurn}.',
      data: invalidStepsData,
    );
    if (chatMaxSteps == null && kanbanMaxSteps == null) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'EINVAL: INVALID_MAX_STEPS: At least one of chatMaxStepsPerTurn or kanbanMaxStepsPerTurn must be specified.',
        data: invalidStepsData,
      );
    }
    return host.updateRuntimeSettings(
      chatMaxStepsPerTurn: chatMaxSteps,
      kanbanMaxStepsPerTurn: kanbanMaxSteps,
    );
  }

  Future<Map<String, dynamic>> onSignal(Map<String, dynamic> params) async {
    final session = host.requireSession(params);
    final reader = AcpRpcParams(params);
    final rawSignal = reader.requireString(
      'signal',
      message:
          'Invalid params: signal must be "SIGSTOP", "SIGCONT", or "SIGKILL".',
    );
    final signalKind = ProcessSignalKind.tryParse(rawSignal);
    if (signalKind == null) {
      throw JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: unsupported signal "$rawSignal".',
      );
    }

    final targetPid = reader.optionalInt(
      'pid',
      min: 1,
      message: 'Invalid params: pid must be a positive integer.',
    );
    final taskId = reader.optionalNonEmptyString('taskId');
    final constraintMessage = reader.optionalString(
      'constraintMessage',
      trim: true,
    );
    final cascadeChildren = reader.optionalBool(
      'cascadeChildren',
      defaultValue: true,
    );

    // Fail-closed ([D-2010] §6.3): task-bound signal without a mounted
    // task service is rejected before any dispatch side effect.
    final SyscallResult<ProcessSignalDispatchResult> dispatchRes;
    if (taskId != null) {
      final delegate = host.taskBoundRpcDelegate;
      if (delegate == null) {
        throwTaskServiceNotMountedError();
      }
      dispatchRes = await delegate.handleTaskSignal(
        session: session.managed,
        signal: signalKind,
        taskId: taskId,
        explicitPid: targetPid,
        constraintMessage: constraintMessage,
        cascadeChildren: cascadeChildren,
      );
    } else {
      dispatchRes = await host.processSignalDispatcher.dispatch(
        session: session.managed,
        signal: signalKind,
        pid: targetPid,
        taskId: taskId,
        constraintMessage: constraintMessage,
        cascadeChildren: cascadeChildren,
      );
    }
    if (!dispatchRes.ok) {
      throwSyscallRpcError(
        dispatchRes.error!,
        redactor: session.bootstrap.redactor,
      );
    }

    final outcome = dispatchRes.value!;
    session.mapper.emitTeamEvent(outcome.toTeamEventPayload());
    return outcome.toRpcResponse();
  }

  Future<Map<String, dynamic>> onProcesses(Map<String, dynamic> params) async {
    final session = host.requireSession(params);
    final jjInfo = await session.bootstrap.jjDriver.getAuditInfo();
    final rootPcb = session.bootstrap.pcb;
    final children = session.bootstrap.workerHost?.snapshotProcesses() ??
        const <Map<String, dynamic>>[];

    return <String, dynamic>{
      'lead': <String, dynamic>{
        'pid': rootPcb.pid,
        'state': rootPcb.state.name,
        'isSuspended': rootPcb.suspendController.isSuspended,
        'jjChangeId': jjInfo.jjChangeId,
        'jjOpId': jjInfo.jjOpId,
      },
      'processes': children,
    };
  }

  void onSessionCancel(Map<String, dynamic> params) {
    final sessionId = params['sessionId'];
    if (sessionId is String) {
      host.cancelSessionTurn(sessionId, 'ACP session/cancel');
    }
  }
}

/// Deep-merges `serviceStatus` namespace maps contributed by mounted Ring 1
/// services so independent services never overwrite each other ([D-2409]).
Map<String, dynamic> _mergeServiceStatus(
  List<SystemService> services, {
  ManagedActorSession? session,
}) {
  final merged = <String, dynamic>{};
  final mergedServiceStatus = <String, dynamic>{};
  var hasServiceStatus = false;

  for (final service in services) {
    final contribution = service.contributeStatus(session: session);
    for (final entry in contribution.entries) {
      if (entry.key == 'serviceStatus' && entry.value is Map) {
        hasServiceStatus = true;
        final nested = entry.value as Map;
        for (final nestedEntry in nested.entries) {
          if (nestedEntry.key is String) {
            mergedServiceStatus[nestedEntry.key as String] = nestedEntry.value;
          }
        }
      } else {
        merged[entry.key] = entry.value;
      }
    }
  }

  if (hasServiceStatus) {
    merged['serviceStatus'] = mergedServiceStatus;
  }
  return merged;
}
