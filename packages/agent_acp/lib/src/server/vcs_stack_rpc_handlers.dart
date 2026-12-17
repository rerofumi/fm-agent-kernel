import 'package:agent_domain/agent_domain.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_wire/agent_wire.dart';

import 'acp_rpc_params.dart';
import 'acp_rpc_router.dart';

/// Handles VCS transaction (`jj`) and Stacked Changes RPC methods ([D-1311], [D-1314], [D-1921]).
///
/// Covers: `_fm_agent_os/tx_rollback`, `_fm_agent_os/tx_squash`, `_fm_agent_os/jj_diff`,
/// `_fm_agent_os/stack_list`, `_fm_agent_os/stack_create`, `_fm_agent_os/stack_update`,
/// `_fm_agent_os/stack_edit`, and `_fm_agent_os/stack_sync`.
class VcsStackRpcHandlers implements AcpRpcModule {
  const VcsStackRpcHandlers(this.host);

  final AcpServerHost host;

  @override
  void registerRoutes(AcpRpcRouter router) {
    router.registerRequest(AcpMethods.txRollback, onTxRollback);
    router.registerRequest(AcpMethods.txSquash, onTxSquash);
    router.registerRequest(AcpMethods.jjDiff, onJjDiff);
    router.registerRequest(AcpMethods.stackList, onStackList);
    router.registerRequest(AcpMethods.stackCreate, onStackCreate);
    router.registerRequest(AcpMethods.stackUpdate, onStackUpdate);
    router.registerRequest(AcpMethods.stackEdit, onStackEdit);
    router.registerRequest(AcpMethods.stackSync, onStackSync);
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

    final roots = session.bootstrap.executionRoots;
    if (roots.isBotMode && roots.agentHomeDir != null) {
      await host.jobScheduler.onRollbackTriggered(
        agentHomeDir: roots.agentHomeDir,
        personaId: roots.personaId ?? 'default',
        sessionId: session.sessionId,
      );
    }

    final value = res.value!;
    return <String, dynamic>{
      'restoredOpId': value['restoredToOpId'],
      'currentOpId': value['jjOpId'],
      'workingChangeId': value['workingChangeId'],
      'state': value['state'],
    };
  }

  Future<Map<String, dynamic>> onStackList(Map<String, dynamic> params) async {
    final session = host.requireSession(params);
    final boardCoord = session.bootstrap.boardCoordinator;
    if (boardCoord != null && !boardCoord.isRestored) {
      await boardCoord.restoreAndReconcile();
    }
    final stackMgr = host.requireStackedTaskManager(session);
    final res = await stackMgr.listTasks();
    if (!res.ok) {
      throwSyscallRpcError(
        res.error!,
        redactor: session.bootstrap.redactor,
      );
    }
    return res.value!;
  }

  Future<Map<String, dynamic>> onStackCreate(
    Map<String, dynamic> params,
  ) async {
    final session = host.requireSession(params);
    final stackMgr = host.requireStackedTaskManager(session);
    final reader = AcpRpcParams(params);

    final title = reader.requireString('title', trim: false);
    if (title.trim().isEmpty) {
      throw const JsonRpcException(
        JsonRpcErrorCodes.invalidParams,
        'Invalid params: title must be a non-empty string.',
      );
    }
    reader.optionalReasoningEffort(
      'reasoningEffort',
      fieldName: 'reasoningEffort',
    );
    final rawReasoningEffort = reader.optionalString('reasoningEffort');
    final taskId = reader.optionalString('taskId');
    final description = reader.optionalString('description') ?? '';
    final parentTaskId = reader.optionalString('parentTaskId');
    final baseChangeId = reader.optionalString('baseChangeId');
    final model = reader.optionalString('model');

    final res = await stackMgr.createTask(
      taskId: taskId,
      title: title,
      description: description,
      parentTaskId: parentTaskId,
      baseChangeId: baseChangeId,
      model: model,
      reasoningEffort: rawReasoningEffort,
    );
    if (!res.ok) {
      throwSyscallRpcError(
        res.error!,
        redactor: session.bootstrap.redactor,
      );
    }
    if (session.bootstrap.pcb.jjContext.state == TxState.readOnly &&
        stackMgr.jjDriver.txContext.state == TxState.active &&
        acpPathsEqual(
          session.bootstrap.jjDriver.workspaceHostRoot,
          stackMgr.jjDriver.workspaceHostRoot,
        )) {
      session.bootstrap.pcb.jjContext.restoreFromJson(
        stackMgr.jjDriver.txContext.toJson(),
      );
    }
    session.mapper.emitTeamEvent(<String, dynamic>{
      'kind': 'stack_created',
      'task': res.value!['task'],
    });
    return res.value!;
  }

  Future<Map<String, dynamic>> onStackUpdate(
    Map<String, dynamic> params,
  ) async {
    final session = host.requireSession(params);
    final stackMgr = host.requireStackedTaskManager(session);
    final reader = AcpRpcParams(params);

    final taskId = reader.requireString('taskId');
    final node = stackMgr.getTask(taskId);
    if (node == null) {
      throwSyscallRpcError(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'TASK_NOT_FOUND',
          message: 'Task "$taskId" was not found.',
        ),
        redactor: session.bootstrap.redactor,
      );
    }

    final nextModel = reader.optionalModelId(
      'model',
      includeErrorData: false,
      rejectEmpty: true,
    );

    StackedTaskState? nextState;
    if (reader.containsKey('state') && reader.raw['state'] != null) {
      final rawState = reader.optionalString(
        'state',
        trim: true,
        rejectEmpty: true,
      )!;
      final parsedState = StackedTaskState.tryParse(rawState);
      if (parsedState == null) {
        throw JsonRpcException(
          JsonRpcErrorCodes.invalidParams,
          'Invalid params: unknown StackedTaskState "$rawState".',
        );
      }
      nextState = parsedState;
    }

    var shouldUpdateEffort = false;
    ReasoningEffort? nextEffort;
    if (reader.containsKey('reasoningEffort')) {
      final parsed = reader.optionalReasoningEffort(
        'reasoningEffort',
        fieldName: 'reasoningEffort',
      );
      shouldUpdateEffort = true;
      nextEffort = parsed?.effort;
    }

    final rawTitle = reader.optionalString('title');
    final nextTitle =
        (rawTitle != null && rawTitle.trim().isNotEmpty) ? rawTitle.trim() : null;
    final nextDesc = reader.optionalString('description');

    // Apply all mutations atomically via WorkspaceTaskLedger only after all params validate (0 side effects on error; [D-1010], [D-1323]).
    final updateRes = await stackMgr.updateTask(
      taskId: taskId,
      title: nextTitle,
      description: nextDesc,
      assignedModel: nextModel,
      hasReasoningEffort: shouldUpdateEffort,
      assignedReasoningEffort: nextEffort,
      stackedState: nextState,
    );
    if (!updateRes.ok) {
      throwSyscallRpcError(
        updateRes.error!,
        redactor: session.bootstrap.redactor,
      );
    }
    final updatedNode = updateRes.value!;
    session.mapper.emitTeamEvent(<String, dynamic>{
      'kind': 'stack_updated',
      'task': updatedNode.toJson(),
    });
    return <String, dynamic>{'task': updatedNode.toJson()};
  }

  Future<Map<String, dynamic>> onStackEdit(Map<String, dynamic> params) async {
    final session = host.requireSession(params);
    final stackMgr = host.requireStackedTaskManager(session);
    final reader = AcpRpcParams(params);

    const reqMsg =
        'Invalid params: taskId, relativePath, and content are required.';
    final taskId = reader.requireString('taskId', message: reqMsg);
    final relativePath = reader.requireString('relativePath', message: reqMsg);
    final content = reader.requireString(
      'content',
      trim: false,
      allowEmpty: true,
      message: reqMsg,
    );

    var expectedSha256 = reader.optionalString('expectedSha256');
    if (expectedSha256 == null) {
      final node = stackMgr.getTask(taskId);
      if (node != null) {
        final cleanRel = relativePath.replaceAll('\\', '/').trim();
        final virtualPath =
            cleanRel.startsWith('/workspace/') ? cleanRel : '/workspace/$cleanRel';
        final taskNs = VfsNamespace(workspaceHostRoot: node.workspaceRoot);
        final readRes = await session.bootstrap.hostFsDriver.readLines(
          path: virtualPath,
          startLine: 1,
          endLine: 1,
          namespaceOverride: taskNs,
        );
        if (readRes.ok && readRes.value != null) {
          expectedSha256 = readRes.value!['sha256'] as String?;
        }
      }
    }

    final res = await stackMgr.editTaskFile(
      taskId: taskId,
      relativePath: relativePath,
      content: content,
      expectedSha256: expectedSha256,
    );
    if (!res.ok) {
      throwSyscallRpcError(
        res.error!,
        redactor: session.bootstrap.redactor,
      );
    }

    session.mapper.emitTeamEvent(<String, dynamic>{
      'kind': 'stack_edited',
      'task': res.value!['task'],
      'cascadedTasks': res.value!['cascadedTasks'],
    });
    return <String, dynamic>{
      'task': res.value!['task'],
      'cascadedTasks': res.value!['cascadedTasks'],
      'jjOpId': res.value!['jjOpId'],
    };
  }

  Future<Map<String, dynamic>> onStackSync(Map<String, dynamic> params) async {
    final session = host.requireSession(params);
    final stackMgr = host.requireStackedTaskManager(session);
    final reader = AcpRpcParams(params);
    final taskId = reader.optionalString('taskId');

    final res = await stackMgr.syncTasks(taskId: taskId);
    if (!res.ok) {
      throwSyscallRpcError(
        res.error!,
        redactor: session.bootstrap.redactor,
      );
    }
    session.mapper.emitTeamEvent(<String, dynamic>{
      'kind': 'stack_synced',
      'cascadedTasks': res.value!['cascadedTasks'],
    });
    return res.value!;
  }

  Future<Map<String, dynamic>> onJjDiff(Map<String, dynamic> params) async {
    final session = host.requireSession(params);
    final reader = AcpRpcParams(params);
    final taskId = reader.optionalNonEmptyString('taskId');
    final rev = reader.optionalNonEmptyString('rev') ?? '@';

    if (taskId != null) {
      final boardCoord = session.bootstrap.boardCoordinator;
      if (boardCoord != null && !boardCoord.isRestored) {
        await boardCoord.restoreAndReconcile();
      }
      final stackMgr = host.requireStackedTaskManager(session);
      final node = stackMgr.getTask(taskId);
      if (node == null) {
        throwSyscallRpcError(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'TASK_NOT_FOUND',
            message: 'Task "$taskId" was not found.',
          ),
          redactor: session.bootstrap.redactor,
        );
      }
      final card = boardCoord?.getCard(taskId);
      final diffDriver =
          (card != null ? boardCoord?.jjDriverForCard(card) : null) ??
              session.bootstrap.jjDriver;
      final diffRes = await diffDriver.diffForTask(taskNode: node);
      if (!diffRes.ok) {
        throwSyscallRpcError(
          diffRes.error!,
          redactor: session.bootstrap.redactor,
        );
      }
      return <String, dynamic>{
        'rev': node.workingChangeId,
        'diff': diffRes.value!,
        'hasConflicts': node.hasConflicts,
        'conflictedFiles': List<String>.from(node.conflictedFiles),
      };
    }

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

    StackedTaskNode? taskNode;
    if (taskId != null) {
      final stackMgr = host.requireStackedTaskManager(session);
      taskNode = stackMgr.getTask(taskId);
      if (taskNode == null) {
        throwSyscallRpcError(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'TASK_NOT_FOUND',
            message: 'Task "$taskId" was not found.',
          ),
          redactor: session.bootstrap.redactor,
        );
      }
      if (taskNode.hasConflicts) {
        throwSyscallRpcError(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'UNRESOLVED_CONFLICTS',
            message:
                'Task "${taskNode.taskId}" still has unresolved conflicts: ${taskNode.conflictedFiles.join(', ')}.',
          ),
          redactor: session.bootstrap.redactor,
        );
      }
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
    if (taskNode != null) {
      final stackMgr = host.requireStackedTaskManager(session);
      final doneRes = await stackMgr.updateTask(
        taskId: taskNode.taskId,
        explicitBoardState: BoardCardState.done,
      );
      if (doneRes.ok && doneRes.value != null) {
        taskNode = doneRes.value!;
      }
      session.mapper.emitTeamEvent(<String, dynamic>{
        'kind': 'stack_squashed',
        'task': taskNode.toJson(),
      });
    }
    return <String, dynamic>{
      ...res.value!,
      if (taskNode != null) 'task': taskNode.toJson(),
    };
  }
}
