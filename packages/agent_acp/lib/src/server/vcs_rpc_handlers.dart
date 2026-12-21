import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_wire/agent_wire.dart';

import 'acp_rpc_params.dart';
import 'acp_rpc_router.dart';

/// Handles core VCS transaction (`jj`) RPC methods ([D-2010] §6.2).
///
/// Covers only `_fm_agent_os/tx_rollback`, `_fm_agent_os/tx_squash`, and
/// `_fm_agent_os/jj_diff`. The five `stack_*` handlers live in the mounted
/// Ring 1 Kanban service (`agent_kanban` `StackRpcHandlers`). When
/// `params['taskId']` is present on `tx_squash` / `jj_diff`, the call is
/// delegated to the mounted `TaskBoundRpcDelegate`; without one it fails
/// closed with `-32602` / `TASK_SERVICE_NOT_MOUNTED` and zero side effects.
class VcsRpcHandlers implements AcpRpcModule {
  const VcsRpcHandlers(this.host);

  final AcpServerHost host;

  @override
  void registerRoutes(AcpRpcRouter router) {
    router.registerRequest(AcpMethods.txRollback, onTxRollback);
    router.registerRequest(AcpMethods.txSquash, onTxSquash);
    router.registerRequest(AcpMethods.jjDiff, onJjDiff);
  }

  Future<Map<String, dynamic>> onTxRollback(Map<String, dynamic> params) async {
    final session = await host.requireOrReloadSession(params);
    final reader = AcpRpcParams(params);
    final trimmedTarget = reader.optionalNonEmptyString('targetOpId');

    final res = await session.bootstrap.syscallGate.invoke(
      SyscallContext(
        pid: session.bootstrap.pcb.pid,
        capHandle: session.bootstrap.capHandle,
        sessionId: session.sessionId,
      ),
      SyscallRequest(
        name: 'sys_tx_rollback',
        args: <String, dynamic>{
          'targetOpId': ?trimmedTarget,
        },
      ),
    );

    if (!res.ok) {
      throwSyscallRpcError(
        res.error!,
        redactor: session.bootstrap.redactor,
      );
    }

    final value = res.value!;
    final roots = session.bootstrap.executionRoots;
    if (roots.isBotMode && roots.agentHomeDir != null) {
      host.systemEventBus.publishKernel(
        'kernel.session.rollback_completed',
        <String, dynamic>{
          'agentHomeDir': roots.agentHomeDir!,
          'personaId': roots.personaId ?? 'default',
          'sessionId': session.sessionId,
          'restoredOpId': value['restoredToOpId'] as String?,
          'currentOpId': value['jjOpId'] as String?,
          'workingChangeId': value['workingChangeId'] as String?,
        },
      );
      await host.backgroundJobEngine.drainTrackedTasks();
    }

    return <String, dynamic>{
      'restoredOpId': value['restoredToOpId'],
      'currentOpId': value['jjOpId'],
      'workingChangeId': value['workingChangeId'],
      'state': value['state'],
    };
  }

  Future<Map<String, dynamic>> onJjDiff(Map<String, dynamic> params) async {
    final session = host.requireSession(params);
    final reader = AcpRpcParams(params);
    final taskId = reader.optionalNonEmptyString('taskId');

    if (taskId != null) {
      final delegate = host.taskBoundRpcDelegate;
      if (delegate == null) {
        throwTaskServiceNotMountedError();
      }
      final res = await delegate.handleTaskDiff(
        session: session.managed,
        taskId: taskId,
      );
      if (!res.ok) {
        throwSyscallRpcError(
          res.error!,
          redactor: session.bootstrap.redactor,
        );
      }
      return res.value!;
    }

    final rev = reader.optionalNonEmptyString('rev') ?? '@';
    final diffRes = await session.bootstrap.jjDriver.diff(rev: rev);
    if (!diffRes.ok) {
      throwSyscallRpcError(
        diffRes.error!,
        redactor: session.bootstrap.redactor,
      );
    }
    final confRes =
        await session.bootstrap.jjDriver.inspectConflictsNonDestructive(
      rev: rev,
    );
    final confMap = confRes.ok ? confRes.value! : const <String, dynamic>{};
    return <String, dynamic>{
      ...diffRes.value!,
      'hasConflicts': confMap['hasConflicts'] ?? false,
      'conflictedFiles': confMap['files'] ?? const <String>[],
    };
  }

  Future<Map<String, dynamic>> onTxSquash(Map<String, dynamic> params) async {
    final session = host.requireSession(params);
    final reader = AcpRpcParams(params);
    final taskId = reader.optionalNonEmptyString('taskId');
    final message = reader.optionalNonEmptyString('message');

    if (taskId != null) {
      final delegate = host.taskBoundRpcDelegate;
      if (delegate == null) {
        throwTaskServiceNotMountedError();
      }
      final res = await delegate.handleTaskSquash(
        session: session.managed,
        taskId: taskId,
        message: message,
        emitSessionTeamEvent: session.mapper.emitTeamEvent,
      );
      if (!res.ok) {
        throwSyscallRpcError(
          res.error!,
          redactor: session.bootstrap.redactor,
        );
      }
      return res.value!;
    }

    final res = await session.bootstrap.syscallGate.invoke(
      SyscallContext(
        pid: session.bootstrap.pcb.pid,
        capHandle: session.bootstrap.capHandle,
        sessionId: session.sessionId,
      ),
      SyscallRequest(
        name: 'sys_tx_squash',
        args: <String, dynamic>{
          'message': ?message,
        },
      ),
    );
    if (!res.ok) {
      throwSyscallRpcError(
        res.error!,
        redactor: session.bootstrap.redactor,
      );
    }
    return res.value!;
  }
}
