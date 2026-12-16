import 'dart:async';
import 'dart:io';

import 'package:agent_domain/agent_domain.dart';
import 'package:agent_kernel/agent_kernel.dart';

import '../common/async_mutex.dart';
import 'jj_cli_runner.dart';
import 'jj_mainline_merge_ops.dart';
import 'jj_repository_lock_registry.dart';
import 'jj_stacked_merge_ops.dart';
import 'jj_syscalls.dart';
import 'jj_tx_manager.dart';
import 'jj_workspace_manager.dart';
import 'jj_workspace_ops.dart';

export '../common/async_mutex.dart';

/// Jujutsu (`jj 0.46.0+`) CLI driver facade providing serialized, non-destructive reads
/// and CoW transactions over a single FIFO [AsyncMutex] ([D-003], [D-014], [D-015], [D-1307]).
///
/// Delegates lock-free CLI execution to [cliRunner], transaction state transitions
/// to [JjTxManager], workspace lifecycle to [JjWorkspaceManager], multi-parent
/// merge & stacked cascade operations to [JjStackedMergeOps], and syscall/schema
/// definitions to [JjSyscalls].
class JjDriver implements JjSyscallHost {
  JjDriver({
    required this.namespace,
    JjTxContext? txContext,
    this.jjExecutable = 'jj',
    AsyncMutex? sharedMutex,
  })  : txContext = txContext ?? JjTxContext(),
        _mutex = sharedMutex ?? AsyncMutex(),
        cliRunner = JjCliRunner(
          jjExecutable: jjExecutable,
          defaultWorkingDirectory: namespace.workspaceHostRoot,
        ) {
    _stackedOps = JjStackedMergeOps(
      cliRunner: cliRunner,
      txContext: this.txContext,
      workspaceHostRoot: workspaceHostRoot,
    );
    _workspaceManager = JjWorkspaceManager(
      cliRunner: cliRunner,
      txContext: this.txContext,
      workspaceHostRoot: workspaceHostRoot,
    );
    _txManager = JjTxManager(
      cliRunner: cliRunner,
      txContext: this.txContext,
      workspaceHostRoot: workspaceHostRoot,
      stackedOps: _stackedOps,
    );
    _mainlineOps = JjMainlineMergeOps(
      cliRunner: cliRunner,
      workspaceManager: _workspaceManager,
      workspaceHostRoot: workspaceHostRoot,
    );
  }

  factory JjDriver.forWorkspace(
    String workspaceHostRoot, {
    JjTxContext? txContext,
    String jjExecutable = 'jj',
    AsyncMutex? sharedMutex,
    JjRepositoryLockRegistry? lockRegistry,
  }) {
    final resolvedMutex =
        sharedMutex ?? lockRegistry?.mutexForWorkspace(workspaceHostRoot);
    return JjDriver(
      namespace: VfsNamespace(workspaceHostRoot: workspaceHostRoot),
      txContext: txContext,
      jjExecutable: jjExecutable,
      sharedMutex: resolvedMutex,
    );
  }

  final VfsNamespace namespace;
  final JjTxContext txContext;
  final String jjExecutable;
  final AsyncMutex _mutex;

  /// Lock-free CLI runner bound to this repository ([D-1307]).
  ///
  /// Callers executing inside [runSerialized] MUST use [cliRunner] directly
  /// instead of calling high-level [JjDriver] methods so the non-reentrant
  /// [_mutex] is never re-acquired.
  final JjCliRunner cliRunner;

  late final JjStackedMergeOps _stackedOps;
  late final JjWorkspaceManager _workspaceManager;
  late final JjTxManager _txManager;
  late final JjMainlineMergeOps _mainlineOps;

  String get workspaceHostRoot => namespace.workspaceHostRoot!;

  /// Custom JSON Lines `-T` template exposing `conflict` and `empty` omitted by `json(self)` ([D-014]).
  static const String commitJsonTemplate = JjCliRunner.commitJsonTemplate;

  /// Non-interactive environment injected into every `jj` child process ([D-014]).
  static Map<String, String> buildNonInteractiveEnvironment() =>
      JjCliRunner.buildNonInteractiveEnvironment();

  /// Executes [action] on the driver's single FIFO [AsyncMutex].
  Future<T> runSerialized<T>(Future<T> Function() action) =>
      _mutex.synchronized(action);

  /// Determines whether `--ignore-working-copy` must be passed for a read operation ([D-003], [D-014]).
  bool shouldIgnoreWorkingCopy({
    String? rev,
    String? revset,
    String? atOp,
    bool forceIgnoreWorkingCopy = false,
  }) =>
      _txManager.shouldIgnoreWorkingCopy(
        rev: rev,
        revset: revset,
        atOp: atOp,
        forceIgnoreWorkingCopy: forceIgnoreWorkingCopy,
      );

  /// Serialized `jj diff --stat` helper for runtime hooks & review snapshots ([D-1307]).
  Future<SyscallResult<String>> diffStatSnapshot({
    String? workspaceRoot,
    String? rev,
    String? fromRev,
    String? toRev,
    bool ignoreWorkingCopy = true,
  }) {
    return _mutex.synchronized(
      () => cliRunner.diffStat(
        rev: rev,
        fromRev: fromRev,
        toRev: toRev,
        ignoreWorkingCopy: ignoreWorkingCopy,
        workingDirectory: workspaceRoot ?? workspaceHostRoot,
      ),
    );
  }

  /// Serialized `jj diff --summary` helper for runtime hooks & diff checks ([D-1307]).
  Future<SyscallResult<String>> diffSummarySnapshot({
    String? workspaceRoot,
    String? rev,
    String? fromRev,
    String? toRev,
    bool ignoreWorkingCopy = true,
  }) {
    return _mutex.synchronized(
      () => cliRunner.diffSummary(
        rev: rev,
        fromRev: fromRev,
        toRev: toRev,
        ignoreWorkingCopy: ignoreWorkingCopy,
        workingDirectory: workspaceRoot ?? workspaceHostRoot,
      ),
    );
  }

  /// Non-destructively reads the current `@` `commit_id` using `--ignore-working-copy` ([D-204], [D-208]).
  Future<String?> getCurrentCommitIdNonDestructive({String? repositoryPath}) {
    return _mutex.synchronized(
      () => cliRunner.readCurrentCommitId(repositoryPath: repositoryPath),
    );
  }

  /// Non-destructively reads the current `@` `commit_id` for [pcb] ([D-308]).
  Future<String?> getCurrentCommitIdForPcb(ProcessControlBlock pcb) =>
      getCurrentCommitIdNonDestructive(repositoryPath: pcb.jjWorkspaceRoot);

  /// Non-destructively reads the current `jjChangeId` and `jjOpId` for Stage 8 audit logs ([D-010], [D-014]).
  Future<JjAuditInfo> getAuditInfo() =>
      _mutex.synchronized(_txManager.getAuditInfoLocked);

  /// Non-destructively reads process-specific `jjChangeId` and `jjOpId` for Stage 8 audit logs ([D-305]).
  Future<JjAuditInfo> getAuditInfoForProcess(ProcessControlBlock? pcb) {
    if (pcb == null || !pcb.hasIsolatedJjWorkspace) {
      return getAuditInfo();
    }
    return _mutex.synchronized(
      () => _txManager.getAuditInfoForIsolatedProcessLocked(pcb),
    );
  }

  /// Explicitly triggers a single-workspace working-copy snapshot for [pcb] inside the single [AsyncMutex] ([D-308], [D-1323]).
  Future<SyscallResult<JjAuditInfo>> syncWorkingCopySnapshotForPcb(
    ProcessControlBlock pcb,
  ) {
    return _mutex.synchronized(
      () => _txManager.syncWorkingCopySnapshotForPcbLocked(pcb),
    );
  }

  /// Ensures an isolated transaction for [pcb] ([D-308], [D-905], [D-912]).
  Future<SyscallResult<JjTxContext>> ensureActiveTransactionForPcb(
    ProcessControlBlock pcb, {
    String? description,
  }) {
    if (pcb.hasIsolatedJjWorkspace) {
      return _mutex.synchronized(
        () => _txManager.ensureIsolatedPcbWorkspaceReadyLocked(pcb),
      );
    }
    return ensureActiveTransaction(description: description);
  }

  /// Safely runs `jj workspace update-stale` inside the single [AsyncMutex] ([D-905], [D-912]).
  Future<SyscallResult<String>> updateStaleWorkspace({
    String? repositoryPath,
  }) {
    return _mutex.synchronized(
      () => _workspaceManager.updateStaleWorkspaceLocked(
        repositoryPath: repositoryPath,
      ),
    );
  }

  /// Explicitly triggers a working-copy snapshot and updates [txContext] ([D-003], [D-014]).
  Future<SyscallResult<JjAuditInfo>> syncWorkingCopySnapshot({
    String? repositoryPath,
  }) {
    return _mutex.synchronized(
      () => _txManager.syncWorkingCopySnapshotLocked(
        repositoryPath: repositoryPath,
      ),
    );
  }

  /// Reads `@`, `@-`, changed files summary, and current `opId` (`sys_jj_status`) ([D-014], [D-208]).
  @override
  Future<SyscallResult<Map<String, dynamic>>> status({
    String? atOp,
    bool forceIgnoreWorkingCopy = false,
    String? repositoryPath,
  }) async {
    final opValidation = JjTxManager.validateOptionalAtOp(atOp);
    if (opValidation != null) {
      return SyscallResult<Map<String, dynamic>>.failure(opValidation);
    }

    return _mutex.synchronized(
      () => _txManager.statusLocked(
        atOp: atOp,
        forceIgnoreWorkingCopy: forceIgnoreWorkingCopy,
        repositoryPath: repositoryPath,
      ),
    );
  }

  /// Reads commit history matching [revset] (`sys_jj_log`) ([D-014], [D-208]).
  @override
  Future<SyscallResult<Map<String, dynamic>>> log({
    String revset = '::@ | @-',
    int limit = 20,
    String? atOp,
    bool forceIgnoreWorkingCopy = false,
    String? repositoryPath,
  }) async {
    final trimmedRevset = revset.trim();
    if (trimmedRevset.isEmpty || trimmedRevset.startsWith('-')) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_REVSET',
          message: 'Argument "revset" must be a valid non-flag revset string.',
          recoverable: true,
        ),
      );
    }
    if (limit < 1 || limit > 500) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_LIMIT',
          message: 'Argument "limit" must be between 1 and 500 (got $limit).',
          recoverable: true,
        ),
      );
    }
    final opValidation = JjTxManager.validateOptionalAtOp(atOp);
    if (opValidation != null) {
      return SyscallResult<Map<String, dynamic>>.failure(opValidation);
    }

    return _mutex.synchronized(
      () => _txManager.logLocked(
        trimmedRevset: trimmedRevset,
        limit: limit,
        atOp: atOp,
        forceIgnoreWorkingCopy: forceIgnoreWorkingCopy,
        repositoryPath: repositoryPath,
      ),
    );
  }

  /// Reads unified Git-format diff for [rev] (`sys_jj_diff`) ([D-014], [D-208]).
  @override
  Future<SyscallResult<Map<String, dynamic>>> diff({
    String rev = '@',
    List<String>? paths,
    String? atOp,
    bool forceIgnoreWorkingCopy = false,
    VfsNamespace? namespaceOverride,
    String? repositoryPath,
  }) async {
    final effectiveNamespace = namespaceOverride ?? namespace;
    final trimmedRev = rev.trim();
    if (trimmedRev.isEmpty || trimmedRev.startsWith('-')) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_REVISION',
          message: 'Argument "rev" must be a valid non-flag revision string.',
          recoverable: true,
        ),
      );
    }
    final opValidation = JjTxManager.validateOptionalAtOp(atOp);
    if (opValidation != null) {
      return SyscallResult<Map<String, dynamic>>.failure(opValidation);
    }

    final resolvedRelPaths = <String>[];
    if (paths != null) {
      for (final rawPath in paths) {
        final vfsRes = effectiveNamespace.resolveVirtualPath(
          rawPath,
          allowRoot: true,
          checkProtected: true,
          checkSymlinks: true,
        );
        if (!vfsRes.ok) {
          return SyscallResult<Map<String, dynamic>>.failure(vfsRes.error!);
        }
        final resolved = vfsRes.value!;
        resolvedRelPaths.add(
          resolved.isRoot ? '.' : resolved.relativeSegments.join('/'),
        );
      }
    }

    return _mutex.synchronized(
      () => _txManager.diffLocked(
        trimmedRev: trimmedRev,
        resolvedRelPaths: resolvedRelPaths,
        atOp: atOp,
        forceIgnoreWorkingCopy: forceIgnoreWorkingCopy,
        repositoryPath: repositoryPath,
      ),
    );
  }

  /// Atomically ensures an isolated working-copy transaction (`TxState.active`) ([D-003], [D-015]).
  Future<SyscallResult<JjTxContext>> ensureActiveTransaction({
    String? description,
  }) async {
    final res = await _mutex.synchronized(
      () => _txManager.ensureActiveTransactionLocked(description: description),
    );
    if (!res.ok) {
      return SyscallResult<JjTxContext>.failure(res.error!);
    }
    return SyscallResult<JjTxContext>.success(res.value!.context);
  }

  /// Syscall handler for `sys_tx_begin` ([D-015]).
  @override
  Future<SyscallResult<Map<String, dynamic>>> txBegin({
    String? description,
  }) async {
    final res = await _mutex.synchronized(
      () => _txManager.ensureActiveTransactionLocked(description: description),
    );
    if (!res.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(res.error!);
    }
    final info = res.value!;
    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'state': info.context.state.name,
      'alreadyActive': info.alreadyActive,
      'baseOpId': info.context.baseOpId,
      'parentChangeId': info.context.parentChangeId,
      'workingChangeId': info.context.workingChangeId,
      'currentOpId': info.context.currentOpId,
    });
  }

  /// Allocates an isolated `--no-colocate` `jj workspace` for a Ring 3 worker ([D-307], [D-813]).
  Future<SyscallResult<AllocatedWorkspace>> allocateWorkerWorkspace({
    required Pid pid,
    String? sessionShortId,
    String? baseChangeId,
    String? description,
  }) {
    return _mutex.synchronized(
      () => _workspaceManager.allocateWorkerWorkspaceLocked(
        pid: pid,
        sessionShortId: sessionShortId,
        baseChangeId: baseChangeId,
        description: description,
        ensureActiveTransactionLocked: _txManager.ensureActiveTransactionLocked,
      ),
    );
  }

  /// Cleans up a child worker's `jj workspace` (`forget`, optional `abandon`, and directory deletion) ([D-307]).
  Future<WorkspaceCleanupResult> cleanupWorkerWorkspace({
    required String workspaceName,
    required String workspaceRoot,
    String? workingChangeId,
    String? baseChangeId,
    required bool abandonChange,
  }) async {
    final locked = await _mutex.synchronized(
      () => _workspaceManager.cleanupWorkerWorkspaceLocked(
        workspaceName: workspaceName,
        workspaceRoot: workspaceRoot,
        workingChangeId: workingChangeId,
        baseChangeId: baseChangeId,
        abandonChange: abandonChange,
      ),
    );
    final cleanedUp = await JjWorkspaceManager.deleteDirectoryWithRetry(
      Directory(workspaceRoot),
    );
    return WorkspaceCleanupResult(
      finalChangeId: locked.finalChangeId,
      finalCommitId: locked.finalCommitId,
      cleanedUp: cleanedUp,
    );
  }

  /// Lists registered Jujutsu workspaces non-destructively inside the single mutex ([D-307]).
  Future<SyscallResult<List<Map<String, dynamic>>>> listWorkspaces() =>
      _mutex.synchronized(_workspaceManager.listWorkspacesLocked);

  /// Allocates an isolated `--no-colocate` `jj workspace` for a Stacked Changes task ([D-311]).
  Future<SyscallResult<AllocatedWorkspace>> allocateTaskWorkspace({
    required String taskId,
    String? baseChangeId,
    String? description,
  }) {
    return _mutex.synchronized(
      () => _workspaceManager.allocateTaskWorkspaceLocked(
        taskId: taskId,
        baseChangeId: baseChangeId,
        description: description,
        ensureActiveTransactionLocked: _txManager.ensureActiveTransactionLocked,
      ),
    );
  }

  /// Non-destructively resolves the base `change_id` for new Kanban cards without advancing `@` ([D-905] §4.2).
  Future<SyscallResult<String>> resolveNonDestructiveBaseChangeId() =>
      _mutex.synchronized(
        _workspaceManager.resolveNonDestructiveBaseChangeIdLocked,
      );

  /// Non-destructively resolves the latest committed mainline base `change_id`,
  /// excluding uncommitted single-parent WIP `H` on `@` ([D-1804]).
  Future<SyscallResult<String>> resolveLatestCommittedMainlineBase() =>
      _mutex.synchronized(
        _workspaceManager.resolveLatestCommittedMainlineBaseLocked,
      );

  /// Integrates a completed card change `<W_c>` into mainline `@` under [runSerialized] ([D-1805], [D-1806]).
  Future<SyscallResult<MainlineMergeResult>> integrateCardIntoMainline({
    required String cardId,
    required String cardTitle,
    required String workingChangeId,
    String? cardWorkspaceRoot,
  }) =>
      _mutex.synchronized(
        () => _mainlineOps.integrateCardIntoMainlineLocked(
          cardId: cardId,
          cardTitle: cardTitle,
          workingChangeId: workingChangeId,
          cardWorkspaceRoot: cardWorkspaceRoot,
        ),
      );

  /// Rebases an unstarted, clean root card workspace onto the latest committed mainline base ([D-1807]).
  Future<SyscallResult<RebaseUnstartedCardResult>>
      rebaseUnstartedCardToLatestMainline({
    required String workingChangeId,
    required String currentBaseChangeId,
    required String cardWorkspaceRoot,
  }) =>
      _mutex.synchronized(
        () => _mainlineOps.rebaseUnstartedCardToLatestMainlineLocked(
          workingChangeId: workingChangeId,
          currentBaseChangeId: currentBaseChangeId,
          cardWorkspaceRoot: cardWorkspaceRoot,
        ),
      );

  /// Performs non-destructive safety checks (Guards 1 & 2) and generates preview diff for plan squash ([D-1808]).
  Future<SyscallResult<PlanSquashPreflight>> preflightPlanSquash({
    required List<String> planChangeIds,
  }) =>
      _mutex.synchronized(
        () => _mainlineOps.preflightPlanSquashLocked(
          planChangeIds: planChangeIds,
        ),
      );

  /// Executes non-interactive 1-commit plan squash with stale-state re-validation and rollback ([D-1808]).
  Future<SyscallResult<PlanSquashResult>> executePlanSquash({
    required List<String> planChangeIds,
    required String expectedBaseCommitId,
    required String expectedPlanTipChangeId,
    required String commitMessage,
    String? relStatusMdPath,
    String Function(String currentContent, String squashedChangeId)?
        statusMdUpdater,
  }) =>
      _mutex.synchronized(
        () => _mainlineOps.executePlanSquashLocked(
          planChangeIds: planChangeIds,
          expectedBaseCommitId: expectedBaseCommitId,
          expectedPlanTipChangeId: expectedPlanTipChangeId,
          commitMessage: commitMessage,
          relStatusMdPath: relStatusMdPath,
          statusMdUpdater: statusMdUpdater,
        ),
      );

  /// Allocates an isolated `--no-colocate` `jj workspace` (`ws-card-<cardId>`) for a Kanban card ([D-905] §4.2).
  Future<SyscallResult<AllocatedWorkspace>> allocateCardWorkspace({
    required String cardId,
    String? baseChangeId,
    String? description,
    bool resolvePubOffline = true,
    String dartExecutable = 'dart',
    Map<String, String>? pubGetEnvironment,
  }) async {
    final idErr = BoardCard.validateCardId(cardId);
    if (idErr != null) {
      return SyscallResult<AllocatedWorkspace>.failure(idErr);
    }

    final allocRes = await _mutex.synchronized(
      () => _workspaceManager.allocateCardWorkspaceLocked(
        cardId: cardId,
        baseChangeId: baseChangeId,
        description: description,
      ),
    );

    if (!allocRes.ok || !resolvePubOffline) {
      return allocRes;
    }

    final ws = allocRes.value!;
    final pubRes = await JjWorkspaceOps.runDartPubGetOfflineSafe(
      workspaceRoot: ws.workspaceRoot,
      dartExecutable: dartExecutable,
      environment: pubGetEnvironment,
    );
    if (!pubRes.ok) {
      await removeTaskWorkspace(
        workspaceName: ws.workspaceName,
        workspaceRoot: ws.workspaceRoot,
        workingChangeId: ws.workingChangeId,
        abandonChange: true,
      );
      return SyscallResult<AllocatedWorkspace>.failure(pubRes.error!);
    }

    return allocRes;
  }

  /// Re-attaches a card workspace directory whose host folder was deleted externally ([D-905] §4.3 Case B).
  Future<SyscallResult<AllocatedWorkspace>> reattachCardWorkspace({
    required String workspaceName,
    required String workspaceRoot,
    required String targetChangeId,
  }) {
    final trimmedRev = targetChangeId.trim();
    if (trimmedRev.isEmpty || trimmedRev.startsWith('-')) {
      return Future<SyscallResult<AllocatedWorkspace>>.value(
        const SyscallResult<AllocatedWorkspace>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_REVISION',
            message: 'targetChangeId must be a non-empty non-flag revision.',
            recoverable: true,
          ),
        ),
      );
    }

    return _mutex.synchronized(
      () => _workspaceManager.reattachCardWorkspaceLocked(
        workspaceName: workspaceName,
        workspaceRoot: workspaceRoot,
        trimmedRev: trimmedRev,
      ),
    );
  }

  /// Rebases [sourceRev] (and its descendants) onto [destinationRev] ([D-905] §4.2).
  Future<SyscallResult<String>> rebaseRevision({
    required String sourceRev,
    required String destinationRev,
    String? workspaceRoot,
  }) {
    final trimmedSrc = sourceRev.trim();
    final trimmedDst = destinationRev.trim();
    if (trimmedSrc.isEmpty ||
        trimmedSrc.startsWith('-') ||
        trimmedDst.isEmpty ||
        trimmedDst.startsWith('-')) {
      return Future<SyscallResult<String>>.value(
        const SyscallResult<String>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_REVISION',
            message:
                'sourceRev and destinationRev must be non-empty non-flag revisions.',
            recoverable: true,
          ),
        ),
      );
    }

    return _mutex.synchronized(
      () => _stackedOps.rebaseRevisionLocked(
        sourceRev: trimmedSrc,
        destinationRev: trimmedDst,
        workspaceRoot: workspaceRoot,
      ),
    );
  }

  /// Removes a Stacked Changes task workspace (`forget`, optional `abandon`, and directory deletion) ([D-311]).
  Future<({bool cleanedUp, String opId})> removeTaskWorkspace({
    required String workspaceName,
    required String workspaceRoot,
    String? workingChangeId,
    bool abandonChange = false,
  }) async {
    final opId = await _mutex.synchronized(
      () => _workspaceManager.removeTaskWorkspaceLocked(
        workspaceName: workspaceName,
        workingChangeId: workingChangeId,
        abandonChange: abandonChange,
      ),
    );
    final cleanedUp = await JjWorkspaceManager.deleteDirectoryWithRetry(
      Directory(workspaceRoot),
    );
    return (cleanedUp: cleanedUp, opId: opId);
  }

  /// Snapshots [taskNode]'s workspace and cascades `workspace update-stale` in topological order,
  /// returning immutable [StackedCascadeTaskResult] snapshots without mutating inputs ([D-311], [D-1323]).
  Future<
      SyscallResult<
          ({
            StackedCascadeTaskResult task,
            List<StackedCascadeTaskResult> cascaded,
            String opId,
          })>> syncTaskWorkspaceAndCascade({
    required StackedTaskNode taskNode,
    required List<StackedTaskNode> descendants,
    String? alreadySnapshottedOpId,
  }) {
    return _mutex.synchronized(
      () => _stackedOps.syncTaskNodeAndCascadeLocked(
        taskNode: taskNode,
        descendants: descendants,
        alreadySnapshottedOpId: alreadySnapshottedOpId,
      ),
    );
  }

  /// Integrates one or more worker changes into [taskNode]'s change and cascades `update-stale`,
  /// returning immutable [StackedCascadeTaskResult] snapshots without mutating inputs ([D-311], [D-1323]).
  Future<
      SyscallResult<
          ({
            StackedCascadeTaskResult task,
            List<StackedCascadeTaskResult> cascaded,
            String opId,
          })>> integrateWorkerChangesIntoTask({
    required StackedTaskNode taskNode,
    required List<String> workerChangeIds,
    bool abandonWorkerChanges = true,
    List<StackedTaskNode> descendants = const <StackedTaskNode>[],
  }) {
    if (workerChangeIds.isEmpty) {
      return Future<
          SyscallResult<
              ({
                StackedCascadeTaskResult task,
                List<StackedCascadeTaskResult> cascaded,
                String opId,
              })>>.value(
        const SyscallResult<
            ({
              StackedCascadeTaskResult task,
              List<StackedCascadeTaskResult> cascaded,
              String opId,
            })>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message: 'workerChangeIds must contain at least one Change ID.',
            recoverable: true,
          ),
        ),
      );
    }
    for (final id in workerChangeIds) {
      final trimmed = id.trim();
      if (trimmed.isEmpty || trimmed.startsWith('-')) {
        return Future<
            SyscallResult<
                ({
                  StackedCascadeTaskResult task,
                  List<StackedCascadeTaskResult> cascaded,
                  String opId,
                })>>.value(
          const SyscallResult<
              ({
                StackedCascadeTaskResult task,
                List<StackedCascadeTaskResult> cascaded,
                String opId,
              })>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_REVISION',
              message:
                  'Each entry in workerChangeIds must be a non-empty non-flag revision string.',
              recoverable: true,
            ),
          ),
        );
      }
    }

    return _mutex.synchronized(
      () => _stackedOps.integrateWorkerChangesIntoTaskLocked(
        taskNode: taskNode,
        workerChangeIds: workerChangeIds,
        abandonWorkerChanges: abandonWorkerChanges,
        descendants: descendants,
      ),
    );
  }

  /// Non-destructively inspects [taskNode]'s `commitId`, `hasConflicts`, `conflictedFiles`,
  /// and derived `state` without mutating [taskNode] ([D-311], [D-1323]).
  Future<SyscallResult<StackedCascadeTaskResult>> inspectTaskNodeMetadata({
    required StackedTaskNode taskNode,
  }) {
    return _mutex.synchronized(
      () => _stackedOps.inspectTaskNodeMetadataLocked(taskNode),
    );
  }

  /// Reads non-destructive Git-format diff for [taskNode]'s workspace (`focus`) ([D-311], [D-1805], [D-1808]).
  ///
  /// Falls back to reading historical diff in the main repository when the card
  /// workspace has been archived/deleted or its original change was squashed.
  Future<SyscallResult<String>> diffForTask({
    required StackedTaskNode taskNode,
  }) async {
    final wsRoot = taskNode.workspaceRoot.trim();
    if (wsRoot.isNotEmpty && Directory(wsRoot).existsSync()) {
      final res = await diff(
        rev: '@',
        forceIgnoreWorkingCopy: true,
        repositoryPath: wsRoot,
      );
      if (!res.ok) {
        return SyscallResult<String>.failure(res.error!);
      }
      return SyscallResult<String>.success(
        (res.value!['diff'] as String?) ?? '',
      );
    }

    return _mutex.synchronized(() async {
      final changeId = taskNode.workingChangeId.trim();
      if (JjCliRunner.validJjChangeIdPattern.hasMatch(changeId)) {
        final revset = 'change_id($changeId) ~ root()';
        final checkRes = await cliRunner.logJson(revset: revset, limit: 1);
        if (checkRes.ok && checkRes.value!.isNotEmpty) {
          final diffRes = await _txManager.diffLocked(
            trimmedRev: revset,
            resolvedRelPaths: const <String>[],
            forceIgnoreWorkingCopy: true,
          );
          if (diffRes.ok) {
            return SyscallResult<String>.success(
              (diffRes.value!['diff'] as String?) ?? '',
            );
          }
        }
      }

      final commitId = taskNode.commitId.trim();
      if (commitId.isNotEmpty && !commitId.startsWith('-')) {
        final diffRes = await _txManager.diffLocked(
          trimmedRev: commitId,
          resolvedRelPaths: const <String>[],
          forceIgnoreWorkingCopy: true,
        );
        if (!diffRes.ok) {
          return SyscallResult<String>.failure(diffRes.error!);
        }
        return SyscallResult<String>.success(
          (diffRes.value!['diff'] as String?) ?? '',
        );
      }

      return const SyscallResult<String>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'JJ_TARGET_NOT_FOUND',
          message:
              'Archived task has neither an existing workingChangeId nor a valid commitId.',
          recoverable: true,
        ),
      );
    });
  }

  /// Updates the description of the active isolated working change (`sys_tx_describe`) ([D-015]).
  @override
  Future<SyscallResult<Map<String, dynamic>>> txDescribe({
    required String message,
  }) async {
    if (message.trim().isEmpty) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_ARGS',
          message: 'Argument "message" must be a non-empty string.',
          recoverable: true,
        ),
      );
    }

    return _mutex.synchronized(() => _txManager.txDescribeLocked(message: message));
  }

  /// Non-destructively inspects First-Class Conflicts on [rev] (`sys_jj_conflicts`) ([D-310]).
  @override
  Future<SyscallResult<Map<String, dynamic>>> inspectConflictsNonDestructive({
    String rev = '@',
    VfsNamespace? namespaceOverride,
    String? repositoryPath,
  }) {
    final trimmedRev = rev.trim();
    if (trimmedRev.isEmpty || trimmedRev.startsWith('-')) {
      return Future<SyscallResult<Map<String, dynamic>>>.value(
        const SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message:
                'Argument "rev" must be a non-empty revision expression not starting with "-".',
            recoverable: true,
          ),
        ),
      );
    }
    return _mutex.synchronized(
      () => _stackedOps.inspectConflictsNonDestructiveLocked(
        rev: trimmedRev,
        namespaceOverride: namespaceOverride,
        repositoryPath: repositoryPath,
      ),
    );
  }

  /// Creates a multi-parent merge commit over [changeIds] (`sys_jj_merge`) ([D-309]).
  @override
  Future<SyscallResult<Map<String, dynamic>>> mergeChanges({
    required List<String> changeIds,
    String? message,
    VfsNamespace? namespaceOverride,
  }) {
    final validation = JjSyscalls.validateMergeArgs(<String, dynamic>{
      'changeIds': changeIds,
      'message': ?message,
    });
    if (validation != null) {
      return Future<SyscallResult<Map<String, dynamic>>>.value(
        SyscallResult<Map<String, dynamic>>.failure(validation),
      );
    }

    return _mutex.synchronized(
      () => _stackedOps.mergeChangesLocked(
        changeIds: changeIds,
        message: message,
        namespaceOverride: namespaceOverride,
        ensureActiveTransactionLocked: _txManager.ensureActiveTransactionLocked,
      ),
    );
  }

  /// Flattens a resolved merge (or worker) change onto `W_lead` (`sys_jj_integrate`) ([D-309]).
  @override
  Future<SyscallResult<Map<String, dynamic>>> integrateIntoWorkingChange({
    String sourceRev = '@',
    List<String>? abandonChangeIds,
    Set<String> protectedChangeIds = const <String>{},
    VfsNamespace? namespaceOverride,
  }) {
    final validation = JjSyscalls.validateIntegrateArgs(<String, dynamic>{
      'sourceRev': sourceRev,
      'abandonChangeIds': ?abandonChangeIds,
    });
    if (validation != null) {
      return Future<SyscallResult<Map<String, dynamic>>>.value(
        SyscallResult<Map<String, dynamic>>.failure(validation),
      );
    }
    return _mutex.synchronized(
      () => _stackedOps.integrateIntoWorkingChangeLocked(
        sourceRev: sourceRev.trim(),
        abandonChangeIds: abandonChangeIds,
        protectedChangeIds: protectedChangeIds,
        namespaceOverride: namespaceOverride,
      ),
    );
  }

  /// Builds a strictly non-destructive Stage 4 approval preview for `sys_tx_squash` ([D-015], [D-020], [D-309], RV-001).
  @override
  Future<ApprovalPreview?> buildSquashApprovalPreview(
    SyscallHookContext context,
  ) {
    return _mutex.synchronized(
      () => _txManager.buildSquashApprovalPreviewLocked(context),
    );
  }

  /// Non-interactively squashes `@` into `@-` (`sys_tx_squash`) and resets to [TxState.readOnly] ([D-015], [D-309]).
  @override
  Future<SyscallResult<Map<String, dynamic>>> txSquash({
    String? message,
  }) async {
    if (txContext.state != TxState.active) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'NO_ACTIVE_TRANSACTION',
          message:
              'Cannot squash: no active isolated transaction (TxState != active).',
          recoverable: true,
          hint:
              'Call sys_tx_begin or edit a file in /workspace before calling sys_tx_squash.',
        ),
      );
    }

    return _mutex.synchronized(
      () => _txManager.txSquashLocked(message: message),
    );
  }

  /// Restores the repository to a session-recorded checkpoint `op_id` (`sys_tx_rollback`) ([D-015]).
  @override
  Future<SyscallResult<Map<String, dynamic>>> txRollback({
    String? targetOpId,
  }) async {
    final opValidation = JjTxManager.validateOptionalAtOp(
      targetOpId,
      fieldName: 'targetOpId',
    );
    if (opValidation != null) {
      return SyscallResult<Map<String, dynamic>>.failure(opValidation);
    }

    return _mutex.synchronized(
      () => _txManager.txRollbackLocked(targetOpId: targetOpId),
    );
  }

  /// Registers `sys_jj_status`, `sys_jj_log`, `sys_jj_diff`, and `sys_jj_conflicts` on [gate].
  void registerReadSyscalls(SyscallGate gate) {
    for (final def in buildReadSyscallDefinitions()) {
      gate.registerSyscall(def);
    }
  }

  /// Registers `sys_tx_begin`, `sys_tx_describe`, `sys_tx_squash`, `sys_tx_rollback`, `sys_jj_merge`, and `sys_jj_integrate` on [gate].
  void registerTxSyscalls(SyscallGate gate) {
    for (final def in buildTxSyscallDefinitions()) {
      gate.registerSyscall(def);
    }
  }

  /// Registers both Read-Only and CoW transaction Jujutsu syscalls on [gate].
  void registerAllSyscalls(SyscallGate gate) {
    registerReadSyscalls(gate);
    registerTxSyscalls(gate);
  }

  /// Builds all Read-Only and CoW transaction [SyscallDefinition] entries ([D-014], [D-015]).
  List<SyscallDefinition> buildAllSyscallDefinitions() =>
      JjSyscalls.buildAllSyscallDefinitions(this);

  /// Builds [SyscallDefinition] entries for CoW transaction syscalls ([D-002], [D-003], [D-015], [D-020]).
  List<SyscallDefinition> buildTxSyscallDefinitions() =>
      JjSyscalls.buildTxSyscallDefinitions(this);

  /// Builds [SyscallDefinition] entries for Read-Only Jujutsu syscalls ([D-002], [D-006], [D-014], [D-204]).
  List<SyscallDefinition> buildReadSyscallDefinitions() =>
      JjSyscalls.buildReadSyscallDefinitions(this);

  /// Returns canonical tool schemas for all Read-Only and CoW transaction Jujutsu syscalls ([D-014], [D-015]).
  static List<SyscallToolSchema> allToolSchemas() => JjSyscalls.allToolSchemas();

  /// Returns canonical tool schemas for CoW transaction Jujutsu syscalls ([D-007], [D-015]).
  static List<SyscallToolSchema> txToolSchemas() => JjSyscalls.txToolSchemas();

  /// Returns canonical tool schemas for Read-Only Jujutsu syscalls ([D-007], [D-014], [D-310]).
  static List<SyscallToolSchema> readToolSchemas() =>
      JjSyscalls.readToolSchemas();
}
