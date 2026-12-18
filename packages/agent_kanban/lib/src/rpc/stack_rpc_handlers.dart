import '../core_deps.dart';
import '../domain/stacked_task.dart';
import '../wire/kanban_rpc_constants.dart';
import 'board_rpc_common.dart';
import 'kanban_rpc_params.dart';

/// Handles Stacked Changes RPC methods ([D-1311], [D-1921], [D-2014]):
/// `_fm_agent_os/stack_list`, `_fm_agent_os/stack_create`,
/// `_fm_agent_os/stack_update`, `_fm_agent_os/stack_edit`, and
/// `_fm_agent_os/stack_sync`.
///
/// Extracted from the former `VcsStackRpcHandlers` in `agent_acp`; the
/// core-side VCS methods (`tx_rollback`, `tx_squash`, `jj_diff`) are
/// deliberately NOT registered here. Registered by
/// `KanbanSystemService.registerRpcRoutes` via
/// `StackRpcHandlers(host: _host, service: this).register(registrar)`.
class StackRpcHandlers {
  const StackRpcHandlers({
    required this.host,
    required this.service,
  });

  /// Daemon host services (session resolution).
  final SystemServiceHost host;

  /// Board/stack-scope resolution provided by `KanbanSystemService` ([D-2014]).
  final KanbanRpcServiceHost service;

  /// Registers all five `stack_*` request routes on [registrar].
  void register(ServiceRpcRegistrar registrar) {
    registrar.registerRequest(KanbanRpcMethods.stackList, onStackList);
    registrar.registerRequest(KanbanRpcMethods.stackCreate, onStackCreate);
    registrar.registerRequest(KanbanRpcMethods.stackUpdate, onStackUpdate);
    registrar.registerRequest(KanbanRpcMethods.stackEdit, onStackEdit);
    registrar.registerRequest(KanbanRpcMethods.stackSync, onStackSync);
  }

  /// Alias matching the pre-extraction `AcpRpcModule.registerRoutes` form
  /// (and [BoardRpcHandlers.registerRoutes]).
  void registerRoutes(ServiceRpcRegistrar registrar) => register(registrar);

  /// Git-format diff for [node] obtained via
  /// `jjDriver.diffTargetWithFallback(...)` ([D-2013] §2.1).
  ///
  /// Not a registered route: `_fm_agent_os/jj_diff` stays core-side; this
  /// helper backs task-scoped diff reads for embedders delegating here.
  Future<SyscallResult<String>> diffForTask({
    required JjDriver jjDriver,
    required StackedTaskNode node,
  }) =>
      jjDriver.diffTargetWithFallback(
        workspaceRoot: node.workspaceRoot,
        workingChangeId: node.workingChangeId,
        commitId: node.commitId,
      );

  Future<Map<String, dynamic>> onStackList(Map<String, dynamic> params) async {
    final session = host.requireActiveSession(params);
    final roots = session.bootstrap.executionRoots;
    final boardCoord = service.getExistingBoardCoordinator(
      agentHomeDir: roots.agentHomeDir,
      targetWorkspaceDir: roots.targetWorkspaceDir,
    );
    if (boardCoord != null && !boardCoord.isRestored) {
      await boardCoord.restoreAndReconcile();
    }
    final stackMgr = service.requireStackedTaskManager(session);
    final res = await stackMgr.listTasks();
    if (!res.ok) {
      throwKanbanSyscallRpcError(
        res.error!,
        redactor: session.bootstrap.redactor,
      );
    }
    return res.value!;
  }

  Future<Map<String, dynamic>> onStackCreate(
    Map<String, dynamic> params,
  ) async {
    final session = host.requireActiveSession(params);
    final stackMgr = service.requireStackedTaskManager(session);
    final reader = WireJsonParamsReader.jsonRpc(params);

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
      throwKanbanSyscallRpcError(
        res.error!,
        redactor: session.bootstrap.redactor,
      );
    }
    if (session.bootstrap.pcb.jjContext.state == TxState.readOnly &&
        stackMgr.jjDriver.txContext.state == TxState.active &&
        kanbanPathsEqual(
          session.bootstrap.jjDriver.workspaceHostRoot,
          stackMgr.jjDriver.workspaceHostRoot,
        )) {
      session.bootstrap.pcb.jjContext.restoreFromJson(
        stackMgr.jjDriver.txContext.toJson(),
      );
    }
    service.emitTeamEventPayload(
      <String, dynamic>{
        'kind': 'stack_created',
        'task': res.value!['task'],
      },
      sessionId: session.sessionId,
    );
    return res.value!;
  }

  Future<Map<String, dynamic>> onStackUpdate(
    Map<String, dynamic> params,
  ) async {
    final session = host.requireActiveSession(params);
    final stackMgr = service.requireStackedTaskManager(session);
    final reader = WireJsonParamsReader.jsonRpc(params);

    final taskId = reader.requireString('taskId');
    final node = stackMgr.getTask(taskId);
    if (node == null) {
      throwKanbanSyscallRpcError(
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
      throwKanbanSyscallRpcError(
        updateRes.error!,
        redactor: session.bootstrap.redactor,
      );
    }
    final updatedNode = updateRes.value!;
    service.emitTeamEventPayload(
      <String, dynamic>{
        'kind': 'stack_updated',
        'task': updatedNode.toJson(),
      },
      sessionId: session.sessionId,
    );
    return <String, dynamic>{'task': updatedNode.toJson()};
  }

  Future<Map<String, dynamic>> onStackEdit(Map<String, dynamic> params) async {
    final session = host.requireActiveSession(params);
    final stackMgr = service.requireStackedTaskManager(session);
    final reader = WireJsonParamsReader.jsonRpc(params);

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
      throwKanbanSyscallRpcError(
        res.error!,
        redactor: session.bootstrap.redactor,
      );
    }

    service.emitTeamEventPayload(
      <String, dynamic>{
        'kind': 'stack_edited',
        'task': res.value!['task'],
        'cascadedTasks': res.value!['cascadedTasks'],
      },
      sessionId: session.sessionId,
    );
    return <String, dynamic>{
      'task': res.value!['task'],
      'cascadedTasks': res.value!['cascadedTasks'],
      'jjOpId': res.value!['jjOpId'],
    };
  }

  Future<Map<String, dynamic>> onStackSync(Map<String, dynamic> params) async {
    final session = host.requireActiveSession(params);
    final stackMgr = service.requireStackedTaskManager(session);
    final reader = WireJsonParamsReader.jsonRpc(params);
    final taskId = reader.optionalString('taskId');

    final res = await stackMgr.syncTasks(taskId: taskId);
    if (!res.ok) {
      throwKanbanSyscallRpcError(
        res.error!,
        redactor: session.bootstrap.redactor,
      );
    }
    service.emitTeamEventPayload(
      <String, dynamic>{
        'kind': 'stack_synced',
        'cascadedTasks': res.value!['cascadedTasks'],
      },
      sessionId: session.sessionId,
    );
    return res.value!;
  }
}
