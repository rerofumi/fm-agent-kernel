import 'dart:async';

import '../core_deps.dart';
import '../domain/board_card.dart';
import '../domain/stacked_task.dart';
import 'workspace_task_ledger.dart';

/// Thin `sys_task_stack` and legacy `_fm_agent_os/stack_*` facade backed by the
/// single-SSOT [WorkspaceTaskLedger] ([D-311], [D-905], [D-1323]).
///
/// Preserves all Stage 3 public method signatures and JSON response schemas
/// (`task: StackedTaskNode.toJson()`, `cascadedTasks`) while delegating every
/// mutation, persistence step, and topological cascade to [ledger].
class StackedTaskManager {
  StackedTaskManager({
    required this.jjDriver,
    WorkspaceTaskLedger? ledger,
    this.persistWorkspacesOnDispose = false,
    DateTime Function()? clock,
  }) : ledger = ledger ??
            WorkspaceTaskLedger(
              agentHomeDir: null,
              defaultTargetWorkspaceDir: jjDriver.workspaceHostRoot,
              store: InMemoryBoardCardStore(
                targetWorkspaceDir: jjDriver.workspaceHostRoot,
              ),
              repoLockRegistry: JjRepositoryLockRegistry(),
              jjExecutable: jjDriver.jjExecutable,
              clock: clock ?? DateTime.now,
              resolvePubOffline: true,
              onEmitEvent: _noopBoardEvent,
              primaryJjDriver: jjDriver,
              persistWorkspacesOnDispose: persistWorkspacesOnDispose,
            );

  final JjDriver jjDriver;

  /// Single source of truth DAG ledger backing this facade ([D-1323]).
  final WorkspaceTaskLedger ledger;

  /// When `true`, [dispose] preserves incomplete card/task `jj workspace` directories
  /// instead of calling `removeNamedWorkspace` ([D-905] §4.1).
  final bool persistWorkspacesOnDispose;

  static void _noopBoardEvent(BoardEvent _) {}

  /// Looks up a single task projection by [taskId] from [ledger].
  StackedTaskNode? getTask(String taskId) => ledger.getTaskNode(taskId);

  /// All registered tasks projected as [StackedTaskNode]s in insertion order.
  List<StackedTaskNode> get allTasks => ledger.allTaskNodes;

  /// Top-level tasks with no parent task.
  List<StackedTaskNode> get rootTasks => ledger.rootTaskNodes;

  /// All descendants of [taskId] in BFS topological order.
  List<StackedTaskNode> descendantsInTopologicalOrder(String taskId) => ledger
      .descendantsInTopologicalOrder(taskId)
      .map(ledger.toTaskNode)
      .toList(growable: false);

  /// Creates a new stacked task node and its isolated `--no-colocate` `jj workspace` (`action: "create"`).
  Future<SyscallResult<Map<String, dynamic>>> createTask({
    String? taskId,
    required String title,
    String description = '',
    String? parentTaskId,
    String? baseChangeId,
    String? model,
    String? reasoningEffort,
  }) async {
    final res = await ledger.createTaskOrCard(
      cardId: taskId,
      title: title,
      description: description,
      parentTaskId: parentTaskId,
      baseChangeId: baseChangeId,
      assignedModel: model,
      assignedReasoningEffort: reasoningEffort,
      reasoningEffortFieldName: 'reasoningEffort',
      allocationMode: WorkspaceAllocationMode.legacyTask,
    );
    if (!res.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(res.error!);
    }
    final created = res.value!;
    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'action': 'create',
      'task': ledger.toTaskNode(created.card).toJson(),
      'jjOpId': created.jjOpId,
    });
  }

  /// Lists all registered stacked tasks with non-destructively refreshed commit & conflict metadata (`action: "list"`).
  Future<SyscallResult<Map<String, dynamic>>> listTasks() async {
    final res = await ledger.listTasksRefreshed();
    if (!res.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(res.error!);
    }
    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'action': 'list',
      'tasks': res.value!.map((n) => n.toJson()).toList(growable: false),
    });
  }

  /// Atomically validates and updates stacked task metadata on [ledger] (`_fm_agent_os/stack_update` / `tx_squash`).
  Future<SyscallResult<StackedTaskNode>> updateTask({
    required String taskId,
    String? title,
    String? description,
    String? assignedModel,
    bool hasReasoningEffort = false,
    ReasoningEffort? assignedReasoningEffort,
    StackedTaskState? stackedState,
    BoardCardState? explicitBoardState,
    String? workingChangeId,
  }) async {
    final res = await ledger.updateTaskMetadata(
      taskId: taskId,
      title: title,
      description: description,
      assignedModel: assignedModel,
      hasReasoningEffort: hasReasoningEffort,
      assignedReasoningEffort: assignedReasoningEffort,
      stackedState: stackedState,
      explicitBoardState: explicitBoardState,
      workingChangeId: workingChangeId,
    );
    if (!res.ok) {
      return SyscallResult<StackedTaskNode>.failure(res.error!);
    }
    return SyscallResult<StackedTaskNode>.success(ledger.toTaskNode(res.value!));
  }

  /// Focuses a task, optionally updating `state`, `assignedModel`, or `assignedReasoningEffort`,
  /// and returns its non-destructive diff (`action: "focus"`).
  Future<SyscallResult<Map<String, dynamic>>> focusTask({
    required String taskId,
    String? state,
    String? model,
    String? reasoningEffort,
    bool hasReasoningEffort = false,
  }) async {
    final res = await ledger.focusTask(
      taskId: taskId,
      state: state,
      model: model,
      reasoningEffort: reasoningEffort,
      hasReasoningEffort: hasReasoningEffort,
    );
    if (!res.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(res.error!);
    }
    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'action': 'focus',
      'task': res.value!.task.toJson(),
      'diff': res.value!.diff,
    });
  }

  /// Edits a file inside a task's workspace with VFS boundary + optional CAS check,
  /// then immediately snapshots and cascades `update-stale` to all descendants (`action: "edit"`).
  Future<SyscallResult<Map<String, dynamic>>> editTaskFile({
    required String taskId,
    required String relativePath,
    required String content,
    String? expectedSha256,
    String? actorPersonaId,
  }) async {
    final res = await ledger.editTaskFileAndCascade(
      taskId: taskId,
      relativePath: relativePath,
      content: content,
      expectedSha256: expectedSha256,
      actorPersonaId: actorPersonaId,
    );
    if (!res.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(res.error!);
    }
    final outcome = res.value!;
    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'action': 'edit',
      'task': outcome.task.toJson(),
      'cascadedTasks':
          outcome.cascaded.map((c) => c.toJson()).toList(growable: false),
      'jjOpId': outcome.opId,
    });
  }

  /// Integrates completed worker Change IDs into [taskId]'s change and cascades `update-stale` (`action: "integrate_worker"`).
  Future<SyscallResult<Map<String, dynamic>>> integrateWorker({
    required String taskId,
    required List<String> workerChangeIds,
    bool abandonWorkerChanges = true,
    String? actorPersonaId,
  }) async {
    final res = await ledger.integrateWorkers(
      taskId: taskId,
      workerChangeIds: workerChangeIds,
      abandonWorkerChanges: abandonWorkerChanges,
      actorPersonaId: actorPersonaId,
    );
    if (!res.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(res.error!);
    }
    final outcome = res.value!;
    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'action': 'integrate_worker',
      'task': outcome.task.toJson(),
      'cascadedTasks':
          outcome.cascaded.map((c) => c.toJson()).toList(growable: false),
      'hasConflicts': outcome.task.hasConflicts,
      'conflictedFiles': List<String>.from(outcome.task.conflictedFiles),
      'jjOpId': outcome.opId,
    });
  }

  /// Snapshots [taskId] (or all root tasks when omitted) and cascades `update-stale` (`action: "sync"`).
  Future<SyscallResult<Map<String, dynamic>>> syncTasks({
    String? taskId,
  }) async {
    final res = await ledger.syncAndCascade(taskId: taskId);
    if (!res.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(res.error!);
    }
    final payload = res.value!;
    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'action': 'sync',
      'updatedTask': taskId?.trim(),
      'tasks': payload.tasks.map((n) => n.toJson()).toList(growable: false),
      'cascadedTasks':
          payload.cascaded.map((c) => c.toJson()).toList(growable: false),
      'jjOpId': payload.opId,
    });
  }

  /// Removes a leaf stacked task and cleans up its workspace (`action: "remove"`).
  Future<SyscallResult<Map<String, dynamic>>> removeTask({
    required String taskId,
    bool abandonChange = false,
  }) async {
    final res = await ledger.deleteLeafTask(
      taskId,
      abandonChange: abandonChange,
      useLegacyTaskErrors: true,
    );
    if (!res.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(res.error!);
    }
    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'action': 'remove',
      'removedTaskId': taskId,
      'workspaceCleanedUp': res.value!.cleanedUp,
      'jjOpId': res.value!.opId,
    });
  }

  /// Cleans up registered task workspaces on session disposal unless [persistWorkspacesOnDispose] is `true` ([D-311], [D-905]).
  Future<void> dispose() async {
    if (persistWorkspacesOnDispose) {
      return;
    }
    await ledger.disposeWorkspaces();
  }

  /// Legacy flat syscall alias retained for compatibility (`[D-2214]`).
  static const String kLegacyTaskStackName = 'sys_task_stack';

  /// Canonical single-source `ServiceCommandSpec` for `kanban.task_stack`
  /// (`direct` -> `kanban_task_stack`, `legacyAliases: ['sys_task_stack']`)
  /// ([D-2207], [D-2214]).
  static ServiceCommandSpec buildCommandSpec({
    required StackedTaskManager? Function(
      ServiceCommandBindingContext sessionContext,
    ) managerProvider,
  }) {
    return ServiceCommandSpec(
      name: 'task_stack',
      description:
          'Manage Stacked Changes task trees (create, list, focus, edit, integrate_worker, sync, remove) with automatic rebase and workspace update-stale cascading.',
      inputSchema: _taskStackInputSchema,
      example: const <String, dynamic>{'action': 'list'},
      effect: ServiceCommandEffect.write,
      requiredRight: CapRight.writeCow,
      exposureTier: ServiceExposureTier.direct,
      exposurePolicy: SyscallExposurePolicy(
        minStage: 3,
        allowedInRing3: false,
        allowedInGroupChat: false,
        requiresBotModeTaskPhase: false,
        opensPassGateOnMutation: false,
        customSchemaPredicate: (ctx) =>
            ctx.isStage3Team || ctx.roots.isBotMode,
      ),
      opensPassGateOnMutation: false,
      applyIoCap: true,
      cappedTextFields: const <String>['diff'],
      legacyAliases: const <String>[kLegacyTaskStackName],
      validateArgs: _validateTaskStackArgs,
      evaluatePolicy: (_, _, _) async => RingDecision.allow,
      resultSummaryBuilder: (args, result) {
        if (!result.ok || result.value == null) {
          return null;
        }
        final v = result.value!;
        final taskMap = v['task'];
        final cascaded = v['cascadedTasks'];
        return <String, dynamic>{
          'action': v['action'],
          'taskId': taskMap is Map
              ? taskMap['taskId']
              : (v['removedTaskId'] ?? v['updatedTask'] ?? args['taskId']),
          'workingChangeId':
              taskMap is Map ? taskMap['workingChangeId'] : null,
          'cascadedCount': cascaded is List ? cascaded.length : 0,
        };
      },
      displayKind: 'edit',
      formatDisplayTitle: (args) =>
          'Task stack ${args['action'] ?? ''} ${args['taskId'] ?? ''}'.trim(),
      handler: (sessionContext, exec) async {
        final manager = managerProvider(sessionContext);
        if (manager == null) {
          return const SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: SyscallErrorCode.eio,
              reason: 'STACKED_TASK_MANAGER_UNAVAILABLE',
              message: 'No StackedTaskManager is attached to this session.',
              recoverable: false,
            ),
          );
        }
        final roots = sessionContext.bootstrap.executionRoots;
        final defaultActorPersonaId =
            roots.isBotMode ? (roots.personaId ?? 'default') : null;
        final action = (exec.args['action'] as String).trim();
        switch (action) {
          case 'create':
            return manager.createTask(
              taskId: exec.args['taskId'] as String?,
              title: exec.args['title'] as String,
              description: (exec.args['description'] as String?) ?? '',
              parentTaskId: exec.args['parentTaskId'] as String?,
              baseChangeId: exec.args['baseChangeId'] as String?,
              model: exec.args['model'] as String?,
              reasoningEffort: exec.args['reasoningEffort'] as String?,
            );
          case 'list':
            return manager.listTasks();
          case 'focus':
            return manager.focusTask(
              taskId: (exec.args['taskId'] as String).trim(),
              state: exec.args['state'] as String?,
              model: exec.args['model'] as String?,
              reasoningEffort: exec.args['reasoningEffort'] as String?,
              hasReasoningEffort: exec.args.containsKey('reasoningEffort'),
            );
          case 'edit':
            return manager.editTaskFile(
              taskId: (exec.args['taskId'] as String).trim(),
              relativePath: exec.args['relativePath'] as String,
              content: exec.args['content'] as String,
              expectedSha256: exec.args['expectedSha256'] as String?,
              actorPersonaId: defaultActorPersonaId,
            );
          case 'integrate_worker':
            return manager.integrateWorker(
              taskId: (exec.args['taskId'] as String).trim(),
              workerChangeIds:
                  (exec.args['workerChangeIds'] as List<dynamic>).cast<String>(),
              abandonWorkerChanges:
                  (exec.args['abandonWorkerChanges'] as bool?) ?? true,
              actorPersonaId: defaultActorPersonaId,
            );
          case 'sync':
            return manager.syncTasks(taskId: exec.args['taskId'] as String?);
          case 'remove':
            return manager.removeTask(
              taskId: (exec.args['taskId'] as String).trim(),
              abandonChange: (exec.args['abandonChange'] as bool?) ?? false,
            );
          default:
            return SyscallResult<Map<String, dynamic>>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_STACK_ACTION',
                message: 'Unsupported task_stack action "$action".',
                recoverable: true,
              ),
            );
        }
      },
    );
  }

  static const Map<String, dynamic> _taskStackInputSchema = <String, dynamic>{
    'type': 'object',
    'properties': <String, dynamic>{
      'action': <String, dynamic>{
        'type': 'string',
        'enum': <String>[
          'create',
          'list',
          'focus',
          'edit',
          'integrate_worker',
          'sync',
          'remove',
        ],
        'description': 'Stacked Changes operation to perform.',
      },
      'taskId': <String, dynamic>{
        'type': 'string',
        'description': 'Task identifier ([a-zA-Z0-9_-]{1,48}).',
      },
      'title': <String, dynamic>{
        'type': 'string',
        'description': 'Task title (required for "create").',
      },
      'description': <String, dynamic>{
        'type': 'string',
        'description': 'Optional task description for "create".',
      },
      'parentTaskId': <String, dynamic>{
        'type': 'string',
        'description':
            'Optional parent taskId whose workingChangeId becomes the base for "create".',
      },
      'baseChangeId': <String, dynamic>{
        'type': 'string',
        'description': 'Optional explicit base Change ID for "create".',
      },
      'model': <String, dynamic>{
        'type': 'string',
        'description':
            'Optional "<providerId>/<modelName>" for "create" or "focus".',
      },
      'reasoningEffort': <String, dynamic>{
        'type': 'string',
        'enum': <String>[
          'default',
          'off',
          'minimal',
          'low',
          'medium',
          'high',
          'xhigh',
          'max',
        ],
        'description':
            'Optional reasoning effort for "create" or "focus" ("default" clears to unspecified).',
      },
      'state': <String, dynamic>{
        'type': 'string',
        'enum': <String>[
          'todo',
          'running',
          'paused',
          'conflict',
          'review',
          'done',
          'failed',
        ],
        'description': 'Optional StackedTaskState update for "focus".',
      },
      'relativePath': <String, dynamic>{
        'type': 'string',
        'description': 'Workspace-relative path to write for "edit".',
      },
      'content': <String, dynamic>{
        'type': 'string',
        'description': 'UTF-8 file content to write for "edit".',
      },
      'expectedSha256': <String, dynamic>{
        'type': 'string',
        'description': 'Optional CAS SHA-256 guard for "edit".',
      },
      'workerChangeIds': <String, dynamic>{
        'type': 'array',
        'items': <String, dynamic>{'type': 'string'},
        'description':
            'Worker Change IDs to integrate into taskId for "integrate_worker".',
      },
      'abandonWorkerChanges': <String, dynamic>{
        'type': 'boolean',
        'description':
            'Whether to abandon integrated worker changes (default true).',
      },
      'abandonChange': <String, dynamic>{
        'type': 'boolean',
        'description':
            'Whether to abandon the task change on "remove" (default false).',
      },
    },
    'required': <String>['action'],
  };

  static SyscallError? _validateTaskStackArgs(Map<String, dynamic> args) {
    final rawAction = args['action'];
    if (rawAction is! String || rawAction.trim().isEmpty) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_STACK_ACTION',
        message: 'Argument "action" must be a non-empty string.',
        recoverable: true,
      );
    }
    final action = rawAction.trim();
    const validActions = <String>{
      'create',
      'list',
      'focus',
      'edit',
      'integrate_worker',
      'sync',
      'remove',
    };
    if (!validActions.contains(action)) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_STACK_ACTION',
        message:
            'Unknown task_stack action "$action". Must be one of: ${validActions.join(', ')}.',
        recoverable: true,
      );
    }

    switch (action) {
      case 'create':
        final title = args['title'];
        if (title is! String || title.trim().isEmpty) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message: 'Action "create" requires a non-empty "title" string.',
            recoverable: true,
          );
        }
      case 'focus':
      case 'remove':
        final taskId = args['taskId'];
        if (taskId is! String || taskId.trim().isEmpty) {
          return SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message: 'Action "$action" requires a non-empty "taskId" string.',
            recoverable: true,
          );
        }
      case 'edit':
        final taskId = args['taskId'];
        final relativePath = args['relativePath'];
        final content = args['content'];
        if (taskId is! String ||
            taskId.trim().isEmpty ||
            relativePath is! String ||
            relativePath.trim().isEmpty ||
            content is! String) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message:
                'Action "edit" requires "taskId", "relativePath", and "content" strings.',
            recoverable: true,
          );
        }
      case 'integrate_worker':
        final taskId = args['taskId'];
        final workerChangeIds = args['workerChangeIds'];
        if (taskId is! String ||
            taskId.trim().isEmpty ||
            workerChangeIds is! List ||
            workerChangeIds.isEmpty ||
            workerChangeIds.any((e) => e is! String)) {
          return const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message:
                'Action "integrate_worker" requires "taskId" and non-empty string list "workerChangeIds".',
            recoverable: true,
          );
        }
      case 'list':
      case 'sync':
        break;
    }

    if (args.containsKey('reasoningEffort') &&
        args['reasoningEffort'] != null) {
      final parsedEffort = ReasoningEffort.parseOptional(
        args['reasoningEffort'],
        fieldName: 'reasoningEffort',
      );
      if (!parsedEffort.ok) {
        return parsedEffort.error;
      }
    }
    return null;
  }
}
