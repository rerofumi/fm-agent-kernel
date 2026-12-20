import 'dart:async';
import 'dart:isolate';

import 'package:agent_kernel/agent_kernel.dart';

import '../memory_turn_recorder.dart';
import '../services/tool_call_normalizer.dart';
import '../sub_agent_worker.dart';
import 'child_ipc_protocol.dart';
import 'retry_budget_policy.dart';
import 'supervised_task_runner.dart';

/// Routes host <-> child Isolate IPC messages, executes remote syscalls against
/// [SyscallGate], records Segment 1 assistant/tool turns, and updates heartbeats
/// ([D-210]..[D-214], [D-1919]).
class WorkerIpcRouter {
  WorkerIpcRouter({
    required this.syscallGate,
    required this.turnRecorder,
    required this.lookupChild,
    required this.onWallTimeout,
    required this.onHeartbeatTimeout,
    required this.onWorkerDone,
    required this.onKillAndComplete,
    this.toolCallNormalizer,
  });

  final SyscallGate syscallGate;
  final MemoryTurnRecorder turnRecorder;
  final ManagedChild? Function(Pid pid) lookupChild;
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
  final ToolCallNormalizer? toolCallNormalizer;

  final Set<Future<void>> _inFlightSyscalls = <Future<void>>{};

  /// Creates an in-process [RemoteSyscallInvoker] for non-Isolate test backends.
  RemoteSyscallInvoker createDirectInvoker(ManagedChild child) =>
      _HostDirectSyscallInvoker(router: this, child: child);

  /// Waits briefly for any in-flight remote syscalls to finish during host disposal.
  Future<void> drainInFlightSyscalls({
    Duration timeout = const Duration(seconds: 2),
  }) async {
    if (_inFlightSyscalls.isEmpty) {
      return;
    }
    await Future.wait<void>(
      List<Future<void>>.from(_inFlightSyscalls),
    ).timeout(timeout, onTimeout: () => <void>[]);
  }

  /// Dispatches an incoming message received on the host [ReceivePort].
  void onIsolateMessage(dynamic message) {
    if (message is! Map) {
      return;
    }
    final type = message['type'];
    final pid = message['pid'];
    if (pid is! int) {
      return;
    }
    final child = lookupChild(pid);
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
        child.recordHeartbeat(() => onHeartbeatTimeout(child));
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
          turnRecorder.appendAbortedWireToolResults(
            child.pcb.memory,
            calls,
            err,
          );
        }
      case ChildIpcProtocol.typeWorkerDone:
        final report = ChildWorkerExitReport(
          ok: message['ok'] == true,
          exitCode: (message['exitCode'] as int?) ?? 0,
          reason: (message['reason'] as String?) ?? 'EXITED_NORMALLY',
          errorCode: message['errorCode'] as String?,
          summary: (message['summary'] as String?) ?? '',
        );
        unawaited(onWorkerDone(child, report));
      case ChildIpcProtocol.typeWorkerFatal:
        final err = (message['error'] as String?) ?? 'Unknown isolate error';
        unawaited(
          onKillAndComplete(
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
    final res = await executeChildSyscall(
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

  Future<SyscallResult<Map<String, dynamic>>> executeChildSyscall({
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
          onWallTimeout: () => onWallTimeout(child),
          onHeartbeatTimeout: () => onHeartbeatTimeout(child),
        ),
        onResumed: () => child.updatePauseState(
          sigstopPaused: false,
          onWallTimeout: () => onWallTimeout(child),
          onHeartbeatTimeout: () => onHeartbeatTimeout(child),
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
      child.recordHeartbeat(() => onHeartbeatTimeout(child));
    } else {
      child.activeSyscall = name;
      child.recordHeartbeat(() => onHeartbeatTimeout(child));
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

    final syscallReq = (name != 'sys_llm_chat' && toolCallNormalizer != null)
        ? toolCallNormalizer!.normalize(name, effectiveArgs)
        : SyscallRequest(name: name, args: effectiveArgs);
    final res = await syscallGate.invoke(
      ctx,
      syscallReq,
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
        child.recordHeartbeat(() => onHeartbeatTimeout(child));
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
        final postQuotaErr = RetryBudgetPolicy.checkPostUsageQuota(child.pcb);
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
}

class _HostDirectSyscallInvoker implements RemoteSyscallInvoker {
  _HostDirectSyscallInvoker({
    required this.router,
    required this.child,
  });

  final WorkerIpcRouter router;
  final ManagedChild child;

  @override
  Future<SyscallResult<Map<String, dynamic>>> invoke(
    String name,
    Map<String, dynamic> args, {
    String? canonicalCallId,
  }) {
    late final Future<SyscallResult<Map<String, dynamic>>> task;
    task = router
        .executeChildSyscall(
          child: child,
          name: name,
          args: args,
          canonicalCallId: canonicalCallId,
        )
        .whenComplete(() => router._inFlightSyscalls.remove(task));
    router._inFlightSyscalls.add(task);
    return task;
  }

  @override
  Future<void> abortRemainingToolCalls(
    List<Map<String, dynamic>> remainingCalls,
    SyscallError abortError,
  ) async {
    router.turnRecorder.appendAbortedWireToolResults(
      child.pcb.memory,
      remainingCalls,
      abortError,
    );
  }
}
